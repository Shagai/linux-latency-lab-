#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: apply_latency_profile.sh [options]

Options:
  --iface IFACE          Interface to tune. Defaults to the default-route interface.
  --state-dir DIR        Directory used to store rollback state.
  --skip-sysctls         Do not apply the sysctl portion of the profile.
  --skip-offloads        Do not apply the NIC offload portion of the profile.
  --apply                Perform changes. Without this flag, the script prints the plan only.
  --help                 Show this help text.
EOF
}

log() {
  printf '[apply] %s\n' "$*" >&2
}

die() {
  log "$*"
  exit 1
}

default_iface() {
  ip route show default 2>/dev/null | awk '/default/ {print $5; exit}'
}

require_tool() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required tool: $1"
}

run_or_print() {
  printf '+'
  printf ' %q' "$@"
  printf '\n'
  if [ "$APPLY" -eq 1 ]; then
    "$@"
  fi
  return 0
}

feature_label() {
  case "$1" in
    gso) printf 'generic-segmentation-offload' ;;
    tso) printf 'tcp-segmentation-offload' ;;
    gro) printf 'generic-receive-offload' ;;
    rxvlan) printf 'rx-vlan-offload' ;;
    txvlan) printf 'tx-vlan-offload' ;;
    *) return 1 ;;
  esac
}

feature_state() {
  local label
  label="$(feature_label "$1")"

  ethtool -k "$IFACE" 2>/dev/null | awk -F': ' -v label="$label" '
    $1 == label {
      split($2, parts, " ")
      print parts[1]
      found = 1
      exit
    }
    END {
      if (!found) {
        exit 1
      }
    }
  '
}

snapshot_metadata() {
  {
    printf 'IFACE=%s\n' "$IFACE"
    printf 'CREATED_AT=%s\n' "$(date -Iseconds)"
  } >"$STATE_DIR/latency_profile.env"
}

snapshot_sysctls() {
  local file="$STATE_DIR/sysctls.tsv"
  local key

  : >"$file"
  for key in "${SYSCTL_KEYS[@]}"; do
    printf '%s=%s\n' "$key" "$(sysctl -n "$key" 2>/dev/null || printf 'UNAVAILABLE')" >>"$file"
  done
}

snapshot_offloads() {
  local file="$STATE_DIR/offloads.tsv"
  local feature
  local current

  : >"$file"
  for feature in "${FEATURES[@]}"; do
    current="$(feature_state "$feature" 2>/dev/null || printf 'UNKNOWN')"
    printf '%s=%s\n' "$feature" "$current" >>"$file"
  done
}

IFACE=""
STATE_DIR=""
APPLY=0
SKIP_SYSCTLS=0
SKIP_OFFLOADS=0

SYSCTL_KEYS=(
  net.core.netdev_max_backlog
  net.core.rmem_max
  net.core.wmem_max
  net.core.somaxconn
  net.core.busy_poll
  net.core.busy_read
  net.core.bpf_jit_enable
)

SYSCTL_VALUES=(
  250000
  4194304
  4194304
  4096
  50
  50
  1
)

FEATURES=(gso tso gro rxvlan txvlan)

while [ "$#" -gt 0 ]; do
  case "$1" in
    --iface)
      IFACE="${2:-}"
      shift 2
      ;;
    --state-dir)
      STATE_DIR="${2:-}"
      shift 2
      ;;
    --skip-sysctls)
      SKIP_SYSCTLS=1
      shift
      ;;
    --skip-offloads)
      SKIP_OFFLOADS=1
      shift
      ;;
    --apply)
      APPLY=1
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      die "Unknown argument: $1"
      ;;
  esac
done

[ "$SKIP_SYSCTLS" -eq 0 ] || [ "$SKIP_OFFLOADS" -eq 0 ] || die "Nothing to do. Remove one of the skip flags."

require_tool ip
if [ "$SKIP_SYSCTLS" -eq 0 ]; then
  require_tool sysctl
fi
if [ "$SKIP_OFFLOADS" -eq 0 ]; then
  require_tool ethtool
fi

IFACE="${IFACE:-$(default_iface)}"
[ -n "$IFACE" ] || die "Could not determine an interface. Pass --iface explicitly."

if [ -z "${STATE_DIR:-}" ]; then
  STATE_DIR="state/profile-$(date +%Y%m%d-%H%M%S)"
fi

if [ "$APPLY" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
  die "Re-run with sudo or as root when using --apply"
fi

mkdir -p "$STATE_DIR"
snapshot_metadata
if [ "$SKIP_SYSCTLS" -eq 0 ]; then
  snapshot_sysctls
fi
if [ "$SKIP_OFFLOADS" -eq 0 ]; then
  snapshot_offloads
fi

log "Saved current state to $STATE_DIR"
log "Target interface: $IFACE"

if [ "$SKIP_SYSCTLS" -eq 0 ]; then
  for i in "${!SYSCTL_KEYS[@]}"; do
    run_or_print sysctl -w "${SYSCTL_KEYS[$i]}=${SYSCTL_VALUES[$i]}"
  done
fi

if [ "$SKIP_OFFLOADS" -eq 0 ]; then
  run_or_print ethtool -K "$IFACE" gso off tso off gro off rxvlan off txvlan off
fi

if [ "$APPLY" -eq 0 ]; then
  log "Dry-run only. Pass --apply to perform the changes."
else
  log "Latency profile applied"
fi
