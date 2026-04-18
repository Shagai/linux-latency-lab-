#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: run_iperf3_suite.sh [options]

Options:
  --host HOST              iperf3 server address.
  --port PORT              iperf3 server port. Default: 5201
  --iface IFACE            Interface for counter capture. Defaults to the default-route interface.
  --protocol tcp|udp       Protocol. Default: tcp
  --duration-seconds N     Test duration per shard. Default: 10
  --omit-seconds N         Warmup/omit time per shard. Default: 1
  --shards N               Number of shards. Default: 5
  --parallel N             Parallel streams. Default: 1
  --bitrate RATE           UDP bitrate or TCP pacing rate, e.g. 100M
  --length BYTES           Block length passed to iperf3 -l
  --window SIZE            Socket buffer/window passed to iperf3 -w
  --bind-dev DEV           Bind client socket to an interface via SO_BINDTODEVICE
  --affinity SPEC          CPU affinity string passed to iperf3 -A
  --reverse                Run in reverse mode
  --bidir                  Run in bidirectional mode
  --zerocopy               Enable zerocopy sends
  --no-delay               Disable Nagle for TCP
  --get-server-output      Include server text output in JSON
  --label LABEL            Output label. Default: iperf3-<protocol>
  --out-dir DIR            Explicit output directory under artifacts/
  --skip-baseline-capture  Do not run baseline_capture.sh before the suite.
  --help                   Show this help text.
EOF
}

log() {
  printf '[iperf3-suite] %s\n' "$*" >&2
}

die() {
  log "$*"
  exit 1
}

default_iface() {
  ip route show default 2>/dev/null | awk '/default/ {print $5; exit}'
}

capture_output() {
  local file="$1"
  shift

  {
    printf '$'
    printf ' %q' "$@"
    printf '\n\n'
    "$@"
    local rc=$?
    printf '\n[exit_code]=%s\n' "$rc"
  } >"$file" 2>&1 || true
}

require_tool() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required tool: $1"
}

HOST=""
PORT="5201"
IFACE="${IFACE:-}"
PROTOCOL="tcp"
DURATION_SECONDS="10"
OMIT_SECONDS="1"
SHARDS="5"
PARALLEL="1"
BITRATE=""
LENGTH=""
WINDOW=""
BIND_DEV=""
AFFINITY=""
REVERSE=0
BIDIR=0
ZEROCOPY=0
NO_DELAY=0
GET_SERVER_OUTPUT=0
LABEL=""
OUT_DIR=""
SKIP_BASELINE_CAPTURE=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --host)
      HOST="${2:-}"
      shift 2
      ;;
    --port)
      PORT="${2:-}"
      shift 2
      ;;
    --iface)
      IFACE="${2:-}"
      shift 2
      ;;
    --protocol)
      PROTOCOL="${2:-}"
      shift 2
      ;;
    --duration-seconds)
      DURATION_SECONDS="${2:-}"
      shift 2
      ;;
    --omit-seconds)
      OMIT_SECONDS="${2:-}"
      shift 2
      ;;
    --shards)
      SHARDS="${2:-}"
      shift 2
      ;;
    --parallel)
      PARALLEL="${2:-}"
      shift 2
      ;;
    --bitrate)
      BITRATE="${2:-}"
      shift 2
      ;;
    --length)
      LENGTH="${2:-}"
      shift 2
      ;;
    --window)
      WINDOW="${2:-}"
      shift 2
      ;;
    --bind-dev)
      BIND_DEV="${2:-}"
      shift 2
      ;;
    --affinity)
      AFFINITY="${2:-}"
      shift 2
      ;;
    --reverse)
      REVERSE=1
      shift
      ;;
    --bidir)
      BIDIR=1
      shift
      ;;
    --zerocopy)
      ZEROCOPY=1
      shift
      ;;
    --no-delay)
      NO_DELAY=1
      shift
      ;;
    --get-server-output)
      GET_SERVER_OUTPUT=1
      shift
      ;;
    --label)
      LABEL="${2:-}"
      shift 2
      ;;
    --out-dir)
      OUT_DIR="${2:-}"
      shift 2
      ;;
    --skip-baseline-capture)
      SKIP_BASELINE_CAPTURE=1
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

[ -n "$HOST" ] || die "Pass --host with the iperf3 server address"

case "$PROTOCOL" in
  tcp|udp) ;;
  *)
    die "--protocol must be tcp or udp"
    ;;
esac

require_tool python3
require_tool ip
require_tool ethtool
require_tool iperf3

if [ -z "${IFACE:-}" ]; then
  IFACE="$(default_iface)"
fi

LABEL="${LABEL:-iperf3-$PROTOCOL}"
OUT_DIR="${OUT_DIR:-artifacts/${LABEL}-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT_DIR"

{
  printf 'host=%s\n' "$HOST"
  printf 'port=%s\n' "$PORT"
  printf 'iface=%s\n' "$IFACE"
  printf 'protocol=%s\n' "$PROTOCOL"
  printf 'duration_seconds=%s\n' "$DURATION_SECONDS"
  printf 'omit_seconds=%s\n' "$OMIT_SECONDS"
  printf 'shards=%s\n' "$SHARDS"
  printf 'parallel=%s\n' "$PARALLEL"
  printf 'bitrate=%s\n' "$BITRATE"
  printf 'length=%s\n' "$LENGTH"
  printf 'window=%s\n' "$WINDOW"
  printf 'bind_dev=%s\n' "$BIND_DEV"
  printf 'affinity=%s\n' "$AFFINITY"
  printf 'reverse=%s\n' "$REVERSE"
  printf 'bidir=%s\n' "$BIDIR"
  printf 'zerocopy=%s\n' "$ZEROCOPY"
  printf 'no_delay=%s\n' "$NO_DELAY"
  printf 'get_server_output=%s\n' "$GET_SERVER_OUTPUT"
} >"$OUT_DIR/manifest.env"

if [ "$SKIP_BASELINE_CAPTURE" -eq 0 ] && [ -n "$IFACE" ]; then
  log "Capturing baseline into $OUT_DIR/baseline"
  ./scripts/baseline_capture.sh --iface "$IFACE" --out-dir "$OUT_DIR/baseline"
fi

for shard in $(seq 1 "$SHARDS"); do
  shard_dir="$(printf '%s/shard-%02d' "$OUT_DIR" "$shard")"
  mkdir -p "$shard_dir"

  capture_output "$shard_dir/ip_link_before.txt" ip -s link show dev "$IFACE"
  capture_output "$shard_dir/ethtool_before.txt" ethtool -S "$IFACE"

  cmd=(
    iperf3
    -c "$HOST"
    -p "$PORT"
    -J
    -t "$DURATION_SECONDS"
    -O "$OMIT_SECONDS"
    -P "$PARALLEL"
  )

  if [ "$PROTOCOL" = "udp" ]; then
    cmd+=(-u)
  fi
  if [ -n "$BITRATE" ]; then
    cmd+=(-b "$BITRATE")
  fi
  if [ -n "$LENGTH" ]; then
    cmd+=(-l "$LENGTH")
  fi
  if [ -n "$WINDOW" ]; then
    cmd+=(-w "$WINDOW")
  fi
  if [ -n "$BIND_DEV" ]; then
    cmd+=(--bind-dev "$BIND_DEV")
  fi
  if [ -n "$AFFINITY" ]; then
    cmd+=(-A "$AFFINITY")
  fi
  if [ "$REVERSE" -eq 1 ]; then
    cmd+=(-R)
  fi
  if [ "$BIDIR" -eq 1 ]; then
    cmd+=(--bidir)
  fi
  if [ "$ZEROCOPY" -eq 1 ]; then
    cmd+=(-Z)
  fi
  if [ "$NO_DELAY" -eq 1 ]; then
    cmd+=(-N)
  fi
  if [ "$GET_SERVER_OUTPUT" -eq 1 ]; then
    cmd+=(--get-server-output)
  fi

  log "Running shard $shard/$SHARDS"
  "${cmd[@]}" >"$shard_dir/iperf3.json" 2>"$shard_dir/iperf3.stderr"

  python3 benchmarks/iperf3_report.py \
    --input "$shard_dir/iperf3.json" \
    --summary-file "$shard_dir/summary.json" \
    >"$shard_dir/summary.log" 2>&1

  capture_output "$shard_dir/ip_link_after.txt" ip -s link show dev "$IFACE"
  capture_output "$shard_dir/ethtool_after.txt" ethtool -S "$IFACE"
done

python3 benchmarks/aggregate_iperf3_summaries.py \
  --summary-glob "$OUT_DIR/shard-*/summary.json" \
  --summary-file "$OUT_DIR/aggregate-summary.json" \
  >"$OUT_DIR/aggregate.log" 2>&1

log "Suite complete: $OUT_DIR"
log "Aggregate summary: $OUT_DIR/aggregate-summary.json"
