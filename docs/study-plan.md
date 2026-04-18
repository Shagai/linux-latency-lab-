# Study Plan

This project is meant to answer a narrow question: which Linux networking changes improve p99 and p99.9 latency on your workload without causing unacceptable CPU cost, drops, or operational risk?

## Primary Questions

1. Which changes reduce tail latency on the target service?
2. Which changes only improve throughput while hurting jitter?
3. Which settings interact well together, and which ones stack poorly?
4. What is the rollback trigger for each step?

## Variables To Hold Constant

- same kernel build
- same NIC firmware and driver
- same benchmark binary
- same traffic mix and payload size
- same CPU frequency governor and power profile
- same host placement and network path

If any of those changes, start a new study branch instead of mixing results.

## Recommended Experiment Sequence

| Step | Change Set | Why | Watch Closely |
| --- | --- | --- | --- |
| 0 | Baseline only | Establish honest p50/p99/p99.9, drops, and CPU | tails, IRQ bursts, softirq time |
| 1 | Sysctls only | Test queue/buffer pressure and busy-poll effects | CPU burn, backlog drops |
| 2 | Sysctls + offload disable | Favor predictability over batching | CPU increase, packet rate ceiling |
| 3 | Add IRQ pinning | Separate hot-path IRQ work from noisy cores | IRQ migration, isolated core usage |
| 4 | Add hugepages + AF_XDP | Reduce kernel overhead on RX path | queue steering, UMEM allocation |
| 5 | Evaluate `io_uring` in the remaining I/O path | Reduce syscall overhead where kernel bypass is not used | ring thread placement, busy spin |

## Rollout Discipline

1. Change one class of settings at a time.
2. Capture state before each step.
3. Run the same benchmark shard layout each time.
4. Revert immediately if you see packet drops, CPU starvation, or service errors.
5. Promote only settings that survive repeated runs, not one lucky run.

## Practical Notes

### Sysctls

The sysctl profile in this project mirrors the runbook. Treat it as a test profile, not a production default.

### NIC Offloads

Disabling `gso`, `tso`, and `gro` often improves latency consistency, but it usually shifts cost back to CPU. The right answer depends on packet size and packet rate.

### IRQ Pinning

Pinning every IRQ for the interface to one CPU is a simple study setup, not necessarily the final production layout. Multi-queue NICs often need queue-aware pinning once you understand the traffic distribution.

### Hugepages And AF_XDP

The project prepares hugepages, but it does not build an AF_XDP harness for you. Use this after you already have a benchmark plan and queue-steering strategy.

### Boot Parameters

`isolcpus`, `nohz_full`, and `rcu_nocbs` are intentionally left out of automation. They affect host-wide scheduling and should be changed through your bootloader workflow with a maintenance window.

## Failure Patterns To Investigate

- p99.9 grows while average latency looks better: check IRQ concentration, backlog pressure, and softirq starvation.
- throughput improves but drops rise: inspect ring sizes, queue steering, and NIC counters.
- AF_XDP looks idle: verify XDP attachment mode, queue selection, and flow steering.
- `busy_poll` helps little and burns CPU: your wakeup path may not be the limiting factor.
