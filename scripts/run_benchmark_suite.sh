#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: run_benchmark_suite.sh [options]

Options:
  --protocol tcp|udp       Benchmark protocol. Default: tcp
  --host HOST              Server address. Default: 127.0.0.1
  --port PORT              Server port. Default: 9000
  --iface IFACE            Interface for counter capture. Defaults to the default-route interface.
  --payload-size BYTES     Request and response payload size. Default: 64
  --warmup-seconds N       Warmup time per shard. Default: 60
  --duration-seconds N     Measurement time per shard. Default: 30
  --requests N             Optional measured-request cap. Use --duration-seconds 0 for request-count-only runs.
  --interval-us N          Sleep this many microseconds between requests. Default: 0
  --shards N               Number of benchmark shards. Default: 5
  --label LABEL            Output label. Default: <protocol>-rr
  --out-dir DIR            Explicit output directory under artifacts/
  --skip-baseline-capture  Do not run baseline_capture.sh before the suite.
  --perf-record            Wrap each shard in perf record for scheduler/IRQ traces.
  --help                   Show this help text.
EOF
}

log() {
  printf '[suite] %s\n' "$*" >&2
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

PROTOCOL="tcp"
HOST="127.0.0.1"
PORT="9000"
IFACE="${IFACE:-}"
PAYLOAD_SIZE="64"
WARMUP_SECONDS="60"
DURATION_SECONDS="30"
REQUESTS=""
INTERVAL_US="0"
SHARDS="5"
LABEL=""
OUT_DIR=""
SKIP_BASELINE_CAPTURE=0
PERF_RECORD=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --protocol)
      PROTOCOL="${2:-}"
      shift 2
      ;;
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
    --payload-size)
      PAYLOAD_SIZE="${2:-}"
      shift 2
      ;;
    --warmup-seconds)
      WARMUP_SECONDS="${2:-}"
      shift 2
      ;;
    --duration-seconds)
      DURATION_SECONDS="${2:-}"
      shift 2
      ;;
    --requests)
      REQUESTS="${2:-}"
      shift 2
      ;;
    --interval-us)
      INTERVAL_US="${2:-}"
      shift 2
      ;;
    --shards)
      SHARDS="${2:-}"
      shift 2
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
    --perf-record)
      PERF_RECORD=1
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

case "$PROTOCOL" in
  tcp|udp) ;;
  *)
    die "--protocol must be tcp or udp"
    ;;
esac

require_tool python3
require_tool ip

if [ "$PERF_RECORD" -eq 1 ]; then
  require_tool perf
fi

if [ -z "${IFACE:-}" ]; then
  IFACE="$(default_iface)"
fi

LABEL="${LABEL:-$PROTOCOL-rr}"
OUT_DIR="${OUT_DIR:-artifacts/${LABEL}-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT_DIR"

{
  printf 'protocol=%s\n' "$PROTOCOL"
  printf 'host=%s\n' "$HOST"
  printf 'port=%s\n' "$PORT"
  printf 'iface=%s\n' "$IFACE"
  printf 'payload_size=%s\n' "$PAYLOAD_SIZE"
  printf 'warmup_seconds=%s\n' "$WARMUP_SECONDS"
  printf 'duration_seconds=%s\n' "$DURATION_SECONDS"
  printf 'requests=%s\n' "$REQUESTS"
  printf 'interval_us=%s\n' "$INTERVAL_US"
  printf 'shards=%s\n' "$SHARDS"
  printf 'perf_record=%s\n' "$PERF_RECORD"
} >"$OUT_DIR/manifest.env"

if [ "$SKIP_BASELINE_CAPTURE" -eq 0 ] && [ -n "$IFACE" ]; then
  log "Capturing baseline into $OUT_DIR/baseline"
  ./scripts/baseline_capture.sh --iface "$IFACE" --out-dir "$OUT_DIR/baseline"
fi

for shard in $(seq 1 "$SHARDS"); do
  shard_dir="$(printf '%s/shard-%02d' "$OUT_DIR" "$shard")"
  mkdir -p "$shard_dir"

  if [ -n "$IFACE" ]; then
    capture_output "$shard_dir/ip_link_before.txt" ip -s link show dev "$IFACE"
    capture_output "$shard_dir/ethtool_before.txt" ethtool -S "$IFACE"
  fi

  cmd=(
    python3 benchmarks/rr_client.py
    --protocol "$PROTOCOL"
    --host "$HOST"
    --port "$PORT"
    --payload-size "$PAYLOAD_SIZE"
    --warmup-seconds "$WARMUP_SECONDS"
    --duration-seconds "$DURATION_SECONDS"
    --interval-us "$INTERVAL_US"
    --summary-file "$shard_dir/summary.json"
    --latencies-file "$shard_dir/latencies_ns.txt"
  )

  if [ -n "$REQUESTS" ]; then
    cmd+=(--requests "$REQUESTS")
  fi

  if [ "$PERF_RECORD" -eq 1 ]; then
    log "Running shard $shard/$SHARDS with perf"
    perf record -e sched:sched_switch,irq:irq_handler_entry -a -o "$shard_dir/perf.data" -- "${cmd[@]}" \
      >"$shard_dir/client.log" 2>&1
  else
    log "Running shard $shard/$SHARDS"
    "${cmd[@]}" >"$shard_dir/client.log" 2>&1
  fi

  if [ -n "$IFACE" ]; then
    capture_output "$shard_dir/ip_link_after.txt" ip -s link show dev "$IFACE"
    capture_output "$shard_dir/ethtool_after.txt" ethtool -S "$IFACE"
  fi
done

python3 benchmarks/aggregate_results.py \
  --latency-glob "$OUT_DIR/shard-*/latencies_ns.txt" \
  --summary-glob "$OUT_DIR/shard-*/summary.json" \
  --summary-file "$OUT_DIR/aggregate-summary.json" \
  >"$OUT_DIR/aggregate.log" 2>&1

log "Suite complete: $OUT_DIR"
log "Aggregate summary: $OUT_DIR/aggregate-summary.json"
