#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: prepare_hugepages.sh [options]

Options:
  --pages COUNT          Number of hugepages to request. Default: 128
  --mountpoint DIR       hugetlbfs mountpoint. Default: /dev/hugepages
  --state-dir DIR        Directory used to store previous hugepage state.
  --apply                Perform changes. Without this flag, the script prints the plan only.
  --help                 Show this help text.
EOF
}

log() {
  printf '[hugepages] %s\n' "$*" >&2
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

is_hugetlbfs_mounted() {
  awk -v mountpoint="$MOUNTPOINT" '$2 == mountpoint && $3 == "hugetlbfs" {found = 1} END {exit found ? 0 : 1}' /proc/mounts
}

PAGES=128
MOUNTPOINT="/dev/hugepages"
STATE_DIR=""
APPLY=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --pages)
      PAGES="${2:-}"
      shift 2
      ;;
    --mountpoint)
      MOUNTPOINT="${2:-}"
      shift 2
      ;;
    --state-dir)
      STATE_DIR="${2:-}"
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

if [ -z "${STATE_DIR:-}" ]; then
  STATE_DIR="state/profile-$(date +%Y%m%d-%H%M%S)"
fi

if [ "$APPLY" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
  die "Re-run with sudo or as root when using --apply"
fi

mkdir -p "$STATE_DIR"

ORIGINAL_NR_HUGEPAGES="$(sysctl -n vm.nr_hugepages 2>/dev/null || printf 'UNAVAILABLE')"
DIR_CREATED_BY_SCRIPT=0
MOUNTED_BY_SCRIPT=0
WAS_MOUNTED=0

{
  printf 'MOUNTPOINT=%s\n' "$MOUNTPOINT"
  printf 'ORIGINAL_NR_HUGEPAGES=%s\n' "$ORIGINAL_NR_HUGEPAGES"
  printf 'DIR_CREATED_BY_SCRIPT=%s\n' "$DIR_CREATED_BY_SCRIPT"
  printf 'MOUNTED_BY_SCRIPT=%s\n' "$MOUNTED_BY_SCRIPT"
} >"$STATE_DIR/hugepages.env"

if is_hugetlbfs_mounted; then
  WAS_MOUNTED=1
  log "$MOUNTPOINT is already mounted as hugetlbfs"
else
  if [ ! -d "$MOUNTPOINT" ]; then
    run_or_print mkdir -p "$MOUNTPOINT"
    if [ "$APPLY" -eq 1 ]; then
      DIR_CREATED_BY_SCRIPT=1
    fi
  fi
  run_or_print mount -t hugetlbfs none "$MOUNTPOINT"
  if [ "$APPLY" -eq 1 ]; then
    MOUNTED_BY_SCRIPT=1
  fi
fi

run_or_print sysctl -w "vm.nr_hugepages=$PAGES"

{
  printf 'MOUNTPOINT=%s\n' "$MOUNTPOINT"
  printf 'ORIGINAL_NR_HUGEPAGES=%s\n' "$ORIGINAL_NR_HUGEPAGES"
  printf 'DIR_CREATED_BY_SCRIPT=%s\n' "$DIR_CREATED_BY_SCRIPT"
  printf 'MOUNTED_BY_SCRIPT=%s\n' "$MOUNTED_BY_SCRIPT"
} >"$STATE_DIR/hugepages.env"

if [ "$APPLY" -eq 0 ]; then
  log "Dry-run only. Pass --apply to perform the changes."
else
  log "Hugepages prepared"
fi
