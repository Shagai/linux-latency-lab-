#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: pin_irq.sh [options]

Options:
  --iface IFACE          Interface whose IRQs should be pinned.
  --cpu CPUSET           CPU or CPU list to write into smp_affinity_list.
  --irqs LIST            Comma-separated IRQ list. If omitted, IRQs are discovered from /proc/interrupts.
  --state-dir DIR        Directory used to store previous affinities.
  --stop-irqbalance      Stop irqbalance before writing affinities.
  --apply                Perform changes. Without this flag, the script prints the plan only.
  --help                 Show this help text.
EOF
}

log() {
  printf '[irq] %s\n' "$*" >&2
}

die() {
  log "$*"
  exit 1
}

default_iface() {
  ip route show default 2>/dev/null | awk '/default/ {print $5; exit}'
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

irqbalance_available() {
  command -v systemctl >/dev/null 2>&1 && systemctl list-unit-files irqbalance.service >/dev/null 2>&1
}

discover_irqs() {
  awk -v iface="$IFACE" 'index($0, iface) {gsub(":", "", $1); print $1}' /proc/interrupts | sort -u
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

IFACE=""
CPUSET=""
IRQ_LIST=""
STATE_DIR=""
STOP_IRQBALANCE=0
APPLY=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --iface)
      IFACE="${2:-}"
      shift 2
      ;;
    --cpu)
      CPUSET="${2:-}"
      shift 2
      ;;
    --irqs)
      IRQ_LIST="${2:-}"
      shift 2
      ;;
    --state-dir)
      STATE_DIR="${2:-}"
      shift 2
      ;;
    --stop-irqbalance)
      STOP_IRQBALANCE=1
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

[ -n "${CPUSET:-}" ] || die "Pass --cpu with the target CPU or CPU list"

IFACE="${IFACE:-$(default_iface)}"
[ -n "$IFACE" ] || die "Could not determine an interface. Pass --iface explicitly."

if [ -z "${STATE_DIR:-}" ]; then
  STATE_DIR="state/profile-$(date +%Y%m%d-%H%M%S)"
fi

if [ "$APPLY" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
  die "Re-run with sudo or as root when using --apply"
fi

mkdir -p "$STATE_DIR"

if [ -n "$IRQ_LIST" ]; then
  IFS=',' read -r -a IRQS <<<"$IRQ_LIST"
else
  mapfile -t IRQS < <(discover_irqs)
fi

[ "${#IRQS[@]}" -gt 0 ] || die "No IRQs found for interface $IFACE"

: >"$STATE_DIR/irq_affinity.tsv"
for irq in "${IRQS[@]}"; do
  [ -n "$irq" ] || continue
  if [ -r "/proc/irq/$irq/smp_affinity_list" ]; then
    printf '%s\t%s\n' "$irq" "$(tr -d ' \n' <"/proc/irq/$irq/smp_affinity_list")" >>"$STATE_DIR/irq_affinity.tsv"
  else
    printf '%s\tUNREADABLE\n' "$irq" >>"$STATE_DIR/irq_affinity.tsv"
  fi
done

if irqbalance_available; then
  printf '%s\n' "$(systemctl is-active irqbalance 2>/dev/null || printf 'unknown')" >"$STATE_DIR/irqbalance.state"
fi

log "Captured current IRQ affinity into $STATE_DIR/irq_affinity.tsv"

if [ "$STOP_IRQBALANCE" -eq 1 ] && irqbalance_available; then
  run_or_print systemctl stop irqbalance
fi

for irq in "${IRQS[@]}"; do
  [ -n "$irq" ] || continue
  write_affinity "$irq" "$CPUSET"
done

if [ "$APPLY" -eq 0 ]; then
  log "Dry-run only. Pass --apply to perform the changes."
else
  log "IRQ affinity updated"
fi
