# Benchmarks

This project now includes a built-in request/response benchmark suite. It is intentionally simple and dependency-light so you can start measuring immediately without `iperf3`, `sockperf`, or a custom harness.

## What It Measures

- TCP round-trip latency against an echo server
- UDP round-trip latency against an echo server
- request rate
- payload throughput
- per-shard and aggregated p50, p99, and p99.9 latency

This is not a full replacement for production traffic replay. It is a controlled microbenchmark so you can compare kernel and NIC tuning steps consistently.

## Components

- `benchmarks/echo_server.py`: TCP or UDP echo server
- `benchmarks/rr_client.py`: request/response benchmark client
- `benchmarks/aggregate_results.py`: aggregate shard latencies
- `scripts/run_benchmark_suite.sh`: orchestrates shards and artifact capture

## iperf3 Throughput Benchmarks

Now that `iperf3` is available, the project also supports throughput-oriented TCP and UDP runs:

- `benchmarks/iperf3_report.py`: normalize one `iperf3 --json` result
- `benchmarks/aggregate_iperf3_summaries.py`: aggregate multiple `iperf3` shards
- `scripts/run_iperf3_suite.sh`: orchestrates repeated `iperf3` runs with counter capture

Use this path when you want:

- TCP throughput and retransmit trends
- UDP offered rate, receive rate, jitter, and loss trends
- a complement to the echo latency microbenchmark

Do not use `iperf3` as a substitute for p99 latency measurement. It answers a different question.

## Local Smoke Test

Start a TCP echo server:

```bash
python3 benchmarks/echo_server.py --protocol tcp --host 127.0.0.1 --port 9000 --payload-size 64
```

In another terminal, run a short suite:

```bash
./scripts/run_benchmark_suite.sh \
  --protocol tcp \
  --host 127.0.0.1 \
  --port 9000 \
  --iface enp4s0 \
  --payload-size 64 \
  --warmup-seconds 1 \
  --duration-seconds 2 \
  --shards 2 \
  --label tcp-loopback-smoke
```

## Two-Host Study Flow

On the server host:

```bash
python3 benchmarks/echo_server.py --protocol tcp --host 0.0.0.0 --port 9000 --payload-size 64
```

On the client host:

```bash
./scripts/run_benchmark_suite.sh \
  --protocol tcp \
  --host 192.0.2.10 \
  --port 9000 \
  --iface enp4s0 \
  --payload-size 64 \
  --warmup-seconds 60 \
  --duration-seconds 30 \
  --shards 5 \
  --label tcp-baseline
```

Repeat the same suite after each tuning step:

1. baseline only
2. sysctls only
3. sysctls plus offload changes
4. add IRQ pinning
5. add hugepages and AF_XDP where relevant

## iperf3 Two-Host Flow

On the server host:

```bash
iperf3 -s -p 5201
```

On the client host, TCP example:

```bash
./scripts/run_iperf3_suite.sh \
  --host 192.0.2.10 \
  --port 5201 \
  --iface enp4s0 \
  --protocol tcp \
  --duration-seconds 10 \
  --omit-seconds 1 \
  --parallel 1 \
  --shards 5 \
  --label iperf3-tcp-baseline
```

UDP example at a fixed offered rate:

```bash
./scripts/run_iperf3_suite.sh \
  --host 192.0.2.10 \
  --port 5201 \
  --iface enp4s0 \
  --protocol udp \
  --bitrate 100M \
  --duration-seconds 10 \
  --omit-seconds 1 \
  --shards 5 \
  --label iperf3-udp-100m
```

## Output Layout

Each suite run writes into a timestamped directory under `artifacts/`:

- `manifest.env`: suite configuration
- `baseline/`: one full host snapshot before the suite
- `shard-XX/summary.json`: shard-level percentile and throughput summary
- `shard-XX/latencies_ns.txt`: raw measured latencies in nanoseconds
- `shard-XX/ip_link_before.txt` and `ip_link_after.txt`
- `shard-XX/ethtool_before.txt` and `ethtool_after.txt`
- `aggregate-summary.json`: combined percentile view across all shards

For `iperf3` runs the layout is similar, but each shard contains:

- `iperf3.json`: raw `iperf3 --json` output
- `summary.json`: normalized sender/receiver throughput summary
- `summary.log`: human-readable one-line summary

## Notes On Interpretation

- Loopback numbers are useful for validating the harness, not for judging NIC tuning.
- TCP and UDP exercise different kernel paths. Keep them separate in the workbook.
- If you need fixed offered load instead of maximum request rate, set `--interval-us`.
- If you want a fixed sample count, set `--requests N --duration-seconds 0`.
- The benchmark reports payload throughput only. It does not attempt to estimate full Ethernet wire rate.
- Use `iperf3` when you want bandwidth, retransmits, and UDP loss/jitter; use the echo suite when you want request/response latency percentiles.

## Perf Integration

Add `--perf-record` to wrap each shard in:

```bash
perf record -e sched:sched_switch,irq:irq_handler_entry -a ...
```

This is useful when p99.9 moves and you need scheduler or IRQ context alongside the latency data.
