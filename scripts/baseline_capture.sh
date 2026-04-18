#!/usr/bin/env bash
set -uo pipefail

usage() {
  cat <<'EOF'
Usage: baseline_capture.sh [--iface IFACE] [--out-dir DIR]

Captures a repeatable baseline snapshot for the selected interface.
If --iface is omitted, the script uses the default-route interface.
EOF
}

log() {
  printf '[baseline] %s\n' "$*" >&2
}

die() {
  log "$*"
  exit 1
}

default_iface() {
  ip route show default 2>/dev/null | awk '/default/ {print $5; exit}'
}

capture_cmd() {
  local name="$1"
  shift
  local file="$OUT_DIR/$name.txt"

  if [ "$#" -eq 0 ]; then
    die "capture_cmd requires a file name and command"
  fi

  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'Missing command: %s\n' "$1" >"$file"
    return 0
  fi

  {
    printf '$'
    printf ' %q' "$@"
    printf '\n\n'
    "$@"
    local rc=$?
    printf '\n[exit_code]=%s\n' "$rc"
  } >"$file" 2>&1 || true
}

capture_sysctls() {
  local file="$OUT_DIR/sysctls.txt"
  local key

  {
    for key in \
      net.core.netdev_max_backlog \
      net.core.rmem_max \
      net.core.wmem_max \
      net.core.somaxconn \
      net.core.busy_poll \
      net.core.busy_read \
      net.core.bpf_jit_enable \
      vm.nr_hugepages; do
      if command -v sysctl >/dev/null 2>&1; then
        printf '%s=%s\n' "$key" "$(sysctl -n "$key" 2>/dev/null || printf 'UNAVAILABLE')"
      else
        printf 'Missing command: sysctl\n'
        break
      fi
    done
  } >"$file"
}

capture_irq_affinity() {
  local file="$OUT_DIR/irq_affinity.txt"
  local found=0
  local irq

  : >"$file"

  while read -r irq; do
    [ -n "$irq" ] || continue
    found=1
    if [ -r "/proc/irq/$irq/smp_affinity_list" ]; then
      printf '%s\t%s\n' "$irq" "$(tr -d ' \n' <"/proc/irq/$irq/smp_affinity_list")" >>"$file"
    else
      printf '%s\tUNREADABLE\n' "$irq" >>"$file"
    fi
  done < <(awk -v iface="$IFACE" 'index($0, iface) {gsub(":", "", $1); print $1}' /proc/interrupts)

  if [ "$found" -eq 0 ]; then
    printf 'No IRQs matched interface %s\n' "$IFACE" >"$file"
  fi
}

IFACE=""
OUT_DIR=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --iface)
      IFACE="${2:-}"
      shift 2
      ;;
    --out-dir)
      OUT_DIR="${2:-}"
      shift 2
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

IFACE="${IFACE:-$(default_iface)}"
[ -n "$IFACE" ] || die "Could not determine an interface. Pass --iface explicitly."

if [ -z "${OUT_DIR:-}" ]; then
  OUT_DIR="artifacts/baseline-$(date +%Y%m%d-%H%M%S)"
fi

mkdir -p "$OUT_DIR"

printf 'timestamp=%s\n' "$(date -Iseconds)" >"$OUT_DIR/manifest.env"
printf 'iface=%s\n' "$IFACE" >>"$OUT_DIR/manifest.env"
printf 'hostname=%s\n' "$(hostname 2>/dev/null || printf 'unknown')" >>"$OUT_DIR/manifest.env"

log "Capturing baseline for interface $IFACE into $OUT_DIR"

capture_cmd kernel_release uname -r
capture_cmd kernel_full uname -a
capture_cmd cmdline cat /proc/cmdline
capture_cmd route ip route show
capture_cmd link ip link show dev "$IFACE"
capture_cmd link_stats ip -s link show dev "$IFACE"
capture_cmd driver ethtool -i "$IFACE"
capture_cmd offloads ethtool -k "$IFACE"
capture_cmd rings ethtool -g "$IFACE"
capture_cmd channels ethtool -l "$IFACE"
capture_cmd rss ethtool -x "$IFACE"
capture_cmd ntuple ethtool -n "$IFACE"
capture_cmd ethtool_stats ethtool -S "$IFACE"
capture_cmd bpftool_prog bpftool prog show
capture_cmd bpftool_net bpftool net list
capture_cmd interrupts awk -v iface="$IFACE" 'NR == 1 || index($0, iface) {print}' /proc/interrupts
capture_irq_affinity
capture_sysctls
capture_cmd lscpu lscpu
capture_cmd hugetlbfs_mounts awk '$3 == "hugetlbfs" {print}' /proc/mounts

log "Baseline capture complete"
