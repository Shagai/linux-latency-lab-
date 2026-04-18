# Lab Workbook

Use this file as a living run log. Duplicate the experiment sections as needed rather than overwriting old results.

## Host Identity

| Field | Value |
| --- | --- |
| Hostname | |
| Distro | |
| Kernel | |
| NIC model | |
| Driver | |
| Firmware | |
| Interface | |
| Benchmark | |

## Experiment Template

### Experiment Name

| Field | Value |
| --- | --- |
| Date | |
| State directory | |
| Change set | |
| Hypothesis | |
| Traffic profile | |
| Warmup | |
| Shards | |

### Commands

```bash
# Paste the exact commands used for this run.
```

### Results

| Shard | p50 | p99 | p99.9 | Throughput | Drops | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | | | | | | |
| 2 | | | | | | |
| 3 | | | | | | |
| 4 | | | | | | |
| 5 | | | | | | |

### Counter Review

| Check | Observation |
| --- | --- |
| `ip -s link` delta | |
| `ethtool -S` delta | |
| IRQ placement | |
| Softirq behavior | |
| CPU hot cores | |

### Decision

- Keep:
- Reject:
- Follow-up:

## Suggested Baseline Series

1. Baseline only
2. Sysctls only
3. Sysctls + offload changes
4. Sysctls + offloads + IRQ pinning
5. Hugepages prepared for AF_XDP
6. AF_XDP validation
7. `io_uring` validation
