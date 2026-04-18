#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: revert_latency_profile.sh --state-dir DIR [--iface IFACE] [--apply]

Reverts settings captured by the study scripts.
Without --apply, the script prints the plan only.
EOF
}

log() {
  printf '[revert] %s\n' "$*" >&2
}

die() {
  log "$*"
  exit 1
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

write_affinity() {
  local irq="$1"
  local cpuset="$2"
  local target="/proc/irq/$irq/smp_affinity_list"

  printf '+ echo %q > %q\n' "$cpuset" "$target"
  if [ "$APPLY" -eq 1 ]; then
    printf '%s' "$cpuset" >"$target"
  fi
  return 0
}

is_hugetlbfs_mounted() {
  awk -v mountpoint="$1" '$2 == mountpoint && $3 == "hugetlbfs" {found = 1} END {exit found ? 0 : 1}' /proc/mounts
}

STATE_DIR=""
USER_IFACE=""
APPLY=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --state-dir)
      STATE_DIR="${2:-}"
      shift 2
      ;;
    --iface)
      USER_IFACE="${2:-}"
      shift 2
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

[ -n "${STATE_DIR:-}" ] || die "Pass --state-dir"
[ -d "$STATE_DIR" ] || die "State directory not found: $STATE_DIR"

if [ "$APPLY" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
  die "Re-run with sudo or as root when using --apply"
fi

HAVE_WORK=0
IFACE=""

if [ -f "$STATE_DIR/latency_profile.env" ]; then
  # shellcheck disable=SC1090
  source "$STATE_DIR/latency_profile.env"
fi

IFACE="${USER_IFACE:-${IFACE:-}}"

if [ -f "$STATE_DIR/sysctls.tsv" ]; then
  HAVE_WORK=1
  while IFS='=' read -r key value; do
    [ -n "$key" ] || continue
    [ "$value" != "UNAVAILABLE" ] || continue
    run_or_print sysctl -w "$key=$value"
  done <"$STATE_DIR/sysctls.tsv"
fi

if [ -f "$STATE_DIR/offloads.tsv" ]; then
  HAVE_WORK=1
  [ -n "${IFACE:-}" ] || die "Offload snapshot found but interface is unknown. Pass --iface."
  while IFS='=' read -r feature value; do
    [ -n "$feature" ] || continue
    case "$value" in
      on|off)
        run_or_print ethtool -K "$IFACE" "$feature" "$value"
        ;;
      *)
        log "Skipping offload restore for $feature=$value"
        ;;
    esac
  done <"$STATE_DIR/offloads.tsv"
fi

if [ -f "$STATE_DIR/irq_affinity.tsv" ]; then
  HAVE_WORK=1
  while IFS=$'\t' read -r irq affinity; do
    [ -n "$irq" ] || continue
    case "$affinity" in
      UNREADABLE|"")
        log "Skipping IRQ $irq because the original affinity was unavailable"
        ;;
      *)
        write_affinity "$irq" "$affinity"
        ;;
    esac
  done <"$STATE_DIR/irq_affinity.tsv"
fi

if [ -f "$STATE_DIR/irqbalance.state" ]; then
  HAVE_WORK=1
  IRQBALANCE_STATE="$(tr -d ' \n' <"$STATE_DIR/irqbalance.state")"
  if [ "$IRQBALANCE_STATE" = "active" ]; then
    run_or_print systemctl start irqbalance
  fi
fi

if [ -f "$STATE_DIR/hugepages.env" ]; then
  HAVE_WORK=1
  # shellcheck disable=SC1090
  source "$STATE_DIR/hugepages.env"

  if [ "${MOUNTED_BY_SCRIPT:-0}" = "1" ] && is_hugetlbfs_mounted "$MOUNTPOINT"; then
    run_or_print umount "$MOUNTPOINT"
  fi

  if [ -n "${ORIGINAL_NR_HUGEPAGES:-}" ] && [ "$ORIGINAL_NR_HUGEPAGES" != "UNAVAILABLE" ]; then
    run_or_print sysctl -w "vm.nr_hugepages=$ORIGINAL_NR_HUGEPAGES"
  fi

  if [ "${DIR_CREATED_BY_SCRIPT:-0}" = "1" ] && [ -d "$MOUNTPOINT" ]; then
    printf '+ rmdir %q\n' "$MOUNTPOINT"
    if [ "$APPLY" -eq 1 ]; then
      rmdir "$MOUNTPOINT" 2>/dev/null || true
    fi
  fi
fi

[ "$HAVE_WORK" -eq 1 ] || die "No snapshot files found in $STATE_DIR"

if [ "$APPLY" -eq 0 ]; then
  log "Dry-run only. Pass --apply to perform the changes."
else
  log "Revert completed"
fi
