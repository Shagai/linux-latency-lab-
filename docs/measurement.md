# Measurement Discipline

The goal is to trust the numbers. Low-latency tuning produces many false positives if the benchmark setup is noisy.

## Timing Rules

- Prefer `CLOCK_MONOTONIC_RAW` for elapsed time.
- Cross-check with `RDTSCP` only if invariant TSC is known-good on the host.
- Warm up for at least `60s`.
- Run `5` identical shards per experiment.
- Compare p50, p99, and p99.9 together. A better p50 with a worse p99.9 is not automatically a win.

## Minimum Artifact Set Per Run

- benchmark command line
- kernel version
- NIC driver and firmware
- sysctl snapshot
- NIC offload snapshot
- `ip -s link` before and after
- `ethtool -S` before and after
- `perf` trace for scheduler and IRQ activity
- HDR histogram output

Store each run in its own timestamped directory under `artifacts/`.

## Example Command Set

```bash
./scripts/baseline_capture.sh --iface eth0 --out-dir artifacts/baseline-eth0

<your_bench> --warmup 60 --hdr-file artifacts/run-01/hdr.csv

perf record -e sched:sched_switch,irq:irq_handler_entry -a -- <your_bench>

ip -s link show dev eth0 > artifacts/run-01/ip-link-after.txt
ethtool -S eth0 > artifacts/run-01/ethtool-after.txt
```

## Review Checklist

1. Did packet drops change?
2. Did IRQ time move to the CPUs you expected?
3. Did CPU utilization rise faster than tail latency improved?
4. Did the benchmark environment stay identical between runs?
5. Did the result repeat across all shards?

## Common Measurement Mistakes

- mixing kernel or firmware changes into the same comparison
- using a single benchmark run and calling it a result
- judging success by throughput only
- forgetting to record NIC counters before and after the run
- testing IRQ isolation without confirming actual affinity changes

## What To Aggregate

For each experiment step, record:

- p50
- p99
- p99.9
- packets per second
- drops
- CPU utilization by core
- notable scheduler or IRQ anomalies

Use the workbook in `docs/lab-workbook.md` to keep the runs comparable.
