# Latency Lab

`Latency Lab` is a small study project for low-latency, high-throughput Linux networking. It turns the runbook you collected into a repeatable lab with:

- baseline capture
- safe dry-run/apply/revert scripts
- experiment sequencing
- measurement guidance
- a lab workbook for recording results

## Project Layout

- `scripts/`: capture, apply, IRQ pinning, hugepages, and revert helpers
- `benchmarks/`: built-in TCP and UDP echo benchmarks
- `benchmarks/`: echo latency tools plus `iperf3` summary helpers
- `docs/`: study plan, measurement discipline, and a workbook template
- `configs/sysctl/99-latency-study.conf`: reference sysctl profile for persistence
- `artifacts/`: benchmark outputs and captures
- `state/`: rollback snapshots written by the scripts

## Safety Model

- Every tuning script defaults to `dry-run`.
- Nothing is changed unless you pass `--apply`.
- State is captured before changes so rollback uses observed values instead of guessed defaults.
- CPU isolation boot arguments and `io_uring` usage stay documented/manual because they are environment-specific and higher risk.

## Quick Start

1. Capture a baseline:

   ```bash
   ./scripts/baseline_capture.sh
   ```

2. Read the study path:

   ```bash
   less docs/study-plan.md
   less docs/measurement.md
   ```

3. Preview the first profile on your main NIC:

   ```bash
   ./scripts/apply_latency_profile.sh --iface eth0 --state-dir state/canary-01 --skip-offloads
   ```

4. Apply it on a canary host:

   ```bash
   sudo ./scripts/apply_latency_profile.sh --iface eth0 --state-dir state/canary-01 --skip-offloads --apply
   ```

5. Add offload changes once the sysctl-only step is measured:

   ```bash
   sudo ./scripts/apply_latency_profile.sh --iface eth0 --state-dir state/canary-02 --apply
   ```

6. Optionally pin NIC IRQs to a dedicated CPU:

   ```bash
   sudo ./scripts/pin_irq.sh --iface eth0 --cpu 2 --state-dir state/canary-01 --stop-irqbalance --apply
   ```

7. Optionally prepare hugepages for AF_XDP work:

   ```bash
   sudo ./scripts/prepare_hugepages.sh --pages 128 --state-dir state/canary-01 --apply
   ```

8. Run the built-in benchmark suite and record results in `docs/lab-workbook.md`.

   ```bash
   python3 benchmarks/echo_server.py --protocol tcp --host 0.0.0.0 --port 9000 --payload-size 64
   ./scripts/run_benchmark_suite.sh --protocol tcp --host 127.0.0.1 --port 9000 --iface eth0 --warmup-seconds 1 --duration-seconds 2 --shards 2 --label tcp-smoke
   ```

9. Revert the host to its captured state:

   ```bash
   sudo ./scripts/revert_latency_profile.sh --state-dir state/canary-01 --apply
   ```

Use `--skip-offloads` or `--skip-sysctls` when you want to isolate one class of changes.

## Make Targets

Use `make help` for shortcuts. The default targets mirror the shell commands above.
Benchmark usage is documented in `docs/benchmarks.md`.
That includes both the request/response latency suite and the `iperf3` throughput suite.

## Suggested Study Order

1. Baseline only
2. Sysctls only
3. Sysctls + NIC offload changes
4. Add IRQ pinning and CPU isolation
5. Add hugepages and AF_XDP
6. Evaluate `io_uring` separately for the I/O path that still remains in kernel/userspace syscall flow

## Requirements

The helpers assume these tools are present on the study host:

- `ip`
- `ethtool`
- `sysctl`
- `awk`
- `perf`
- `bpftool`
- `mount`
- `systemctl` for optional `irqbalance` control

The scripts handle some missing tools gracefully during capture, but apply/revert flows expect the core tools to exist.
