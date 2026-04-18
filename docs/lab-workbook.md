# Lab Workbook

This workbook records the first executed pass of the lab on 2026-04-18. The run intentionally split into two parts:

- real host-state capture on `enp4s0`
- loopback-only benchmark validation on `lo`

That matters. The numbers below are real, but they are not yet canary-quality NIC-tuning results because the only privileged tuning step applied was a sysctl-only apply/revert pass and no second host was involved. Treat this as a harness-validation diary plus a rollback rehearsal with one completed canary stage.

## Host Identity

| Field | Value |
| --- | --- |
| Hostname | `kusanagi` |
| Distro | `Arch Linux` |
| Kernel | `6.18.21-1-lts` |
| CPU | `AMD Ryzen 7 5700U with Radeon Graphics` |
| NIC model | `Intel Ethernet Controller I226-V [8086:125c]` |
| Driver | `igc` |
| Firmware | `2017:888d` |
| Interface | `enp4s0` |
| Benchmark | `baseline capture on enp4s0`, loopback validation on `lo`, `CLOCK_MONOTONIC_RAW` timing in the echo client |

## Run Inventory

| Kind | Location | Purpose |
| --- | --- | --- |
| Baseline capture | `artifacts/diary-baseline-enp4s0` | Capture the real host/NIC state before any changes |
| Sysctl dry-run | `state/diary-sysctls-dryrun` | Show the sysctl-only plan and capture rollback values |
| Full profile dry-run | `state/diary-full-profile-dryrun` | Show the full sysctl + offload plan and rollback values |
| IRQ dry-run | `state/diary-irq-dryrun` | Capture current IRQ affinity and print the pinning plan |
| Hugepages dry-run | `state/diary-hugepages-dryrun` | Capture current hugepage state and print the allocation plan |
| Canary baseline | `artifacts/canary-baseline-enp4s0-20260418` | Fresh baseline before the real sysctl-only canary |
| Sysctl-only canary state | `state/canary-sysctls-01-20260418` | Rollback snapshot for the real applied sysctl-only pass |
| Canary post-apply capture | `artifacts/canary-post-apply-enp4s0-20260418` | Confirm what changed on the real NIC host state after apply |
| Canary smoke suite | `artifacts/canary-sysctls-tcp-loopback-smoke-20260418-152431` | Short health check after apply |
| Canary post-revert capture | `artifacts/canary-post-revert-enp4s0-20260418` | Confirm rollback restored baseline state |
| TCP echo suite | `artifacts/diary-tcp-loopback-20260418-151114` | Validate request/response latency harness on loopback |
| UDP echo suite | `artifacts/diary-udp-loopback-20260418-151222` | Validate UDP request/response latency harness on loopback |
| TCP iperf3 suite | `artifacts/diary-iperf3-tcp-loopback-20260418-151342` | Measure throughput and retransmits on loopback |
| UDP iperf3 suite | `artifacts/diary-iperf3-udp-loopback-20260418-151417` | Measure fixed-rate UDP throughput, jitter, and loss on loopback |

## Experiment 1: Baseline Capture On `enp4s0`

| Field | Value |
| --- | --- |
| Date | `2026-04-18T15:10:35+02:00` |
| State directory | `artifacts/diary-baseline-enp4s0` |
| Change set | Baseline only |
| Hypothesis | A first-pass baseline should capture enough host and NIC state to stage later tuning safely |
| Traffic profile | None |
| Warmup | `N/A` |
| Shards | `N/A` |

### Commands

```bash
./scripts/baseline_capture.sh --iface enp4s0 --out-dir artifacts/diary-baseline-enp4s0
```

### Results

| Check | Observation |
| --- | --- |
| Driver / firmware | `igc`, firmware `2017:888d` |
| Queue layout | `Combined: 4` channels |
| Ring sizes | RX `256`, TX `256`, max RX/TX `4096` |
| Offloads at baseline | `gso=on`, `tso=on`, `gro=on`, `rxvlan=on`, `txvlan=on` |
| Sysctls at baseline | `netdev_max_backlog=1000`, `busy_poll=0`, `busy_read=0`, `bpf_jit_enable=1`, `vm.nr_hugepages=0` |
| IRQ affinity at baseline | IRQs `71-75` all allow `0-15` |
| IRQ activity snapshot | Vector `71` seen on CPU `9`; vectors `72-75` active on CPUs `10-13` |
| Hugepage mount state | `/dev/hugepages` already mounted as `hugetlbfs`, but `vm.nr_hugepages=0` |
| Missing tooling | `bpftool` missing, so BPF inventory could not be captured |

### Counter Review

| Check | Observation |
| --- | --- |
| `ip -s link` delta | Not a traffic run |
| `ethtool -S` delta | Not a traffic run |
| IRQ placement | Baseline distribution is multi-queue and already spread across CPUs `9-13` |
| Softirq behavior | Not captured; `perf` was not available on this host |
| CPU hot cores | Not sampled in this baseline pass |

### Decision

- Keep: the baseline capture script is useful and low-risk; it captured the real NIC identity, queue layout, ring sizes, sysctls, and IRQ state.
- Reject: drawing any performance conclusion from the baseline alone.
- Follow-up: install `perf` and `bpftool` before the first privileged canary so scheduler/IRQ traces and XDP/BPF inventory are not missing.

## Experiment 2: Dry-Run Profile And Rollback Rehearsal

| Field | Value |
| --- | --- |
| Date | `2026-04-18` |
| State directory | `state/diary-sysctls-dryrun`, `state/diary-full-profile-dryrun`, `state/diary-irq-dryrun`, `state/diary-hugepages-dryrun` |
| Change set | Dry-run only, no changes applied |
| Hypothesis | The scripts should capture rollback state first, then print a reversible plan |
| Traffic profile | None |
| Warmup | `N/A` |
| Shards | `N/A` |

### Commands

```bash
./scripts/apply_latency_profile.sh --iface enp4s0 --state-dir state/diary-sysctls-dryrun --skip-offloads
./scripts/apply_latency_profile.sh --iface enp4s0 --state-dir state/diary-full-profile-dryrun
./scripts/pin_irq.sh --iface enp4s0 --cpu 2 --state-dir state/diary-irq-dryrun --stop-irqbalance
./scripts/prepare_hugepages.sh --pages 128 --state-dir state/diary-hugepages-dryrun

./scripts/revert_latency_profile.sh --state-dir state/diary-sysctls-dryrun
./scripts/revert_latency_profile.sh --state-dir state/diary-full-profile-dryrun
./scripts/revert_latency_profile.sh --state-dir state/diary-irq-dryrun
./scripts/revert_latency_profile.sh --state-dir state/diary-hugepages-dryrun
```

### Results

| Stage | Planned action | Captured current value | Dry-run revert target | Notes |
| --- | --- | --- | --- | --- |
| Sysctls | Set backlog to `250000`, `busy_poll=50`, `busy_read=50`, keep buffers at `4194304`, keep `somaxconn=4096`, keep `bpf_jit_enable=1` | `netdev_max_backlog=1000`, `busy_poll=0`, `busy_read=0` | Restore backlog `1000`, `busy_poll=0`, `busy_read=0` | State capture was written before the plan printed |
| Offloads | Disable `gso`, `tso`, `gro`, `rxvlan`, `txvlan` | All five were `on` | Restore all five to `on` | Good rollback symmetry |
| IRQ pinning | Write IRQs `71-75` to CPU `2` | All five affinities were `0-15` | Restore all five to `0-15` | This would collapse a four-queue spread onto one CPU |
| Hugepages | Set `vm.nr_hugepages=128` | `vm.nr_hugepages=0` | Restore `vm.nr_hugepages=0` | `/dev/hugepages` was already mounted; the script would not need to mount it |

### Counter Review

| Check | Observation |
| --- | --- |
| `ip -s link` delta | Not a traffic run |
| `ethtool -S` delta | Not a traffic run |
| IRQ placement | The proposed IRQ pinning is intentionally simple, but it is too blunt to be trusted without a queue-aware canary |
| Softirq behavior | Not captured |
| CPU hot cores | Not captured |

### Decision

- Keep: the scripts behave defensively; they snapshot state before showing the plan.
- Reject: applying the IRQ dry-run plan unchanged on this host without measuring per-queue traffic first.
- Follow-up: when moving past dry-run, apply one class of changes at a time, starting with sysctls only.

## Experiment 2A: Real Sysctl-Only Canary On `enp4s0`

| Field | Value |
| --- | --- |
| Date | `2026-04-18 15:21-15:26` |
| State directory | `state/canary-sysctls-01-20260418` |
| Change set | Sysctls only, real apply and real revert |
| Hypothesis | The sysctl-only stage should apply cleanly, leave offloads untouched, survive a short smoke test, and revert back to baseline exactly |
| Traffic profile | Short loopback TCP smoke only; no physical `enp4s0` traffic was possible from this host alone |
| Warmup | `1s` in the smoke suite |
| Shards | `2` in the smoke suite |

### Commands

```bash
./scripts/baseline_capture.sh --iface enp4s0 --out-dir artifacts/canary-baseline-enp4s0-20260418

sudo ./scripts/apply_latency_profile.sh \
  --iface enp4s0 \
  --state-dir state/canary-sysctls-01-20260418 \
  --skip-offloads \
  --apply

./scripts/baseline_capture.sh --iface enp4s0 --out-dir artifacts/canary-post-apply-enp4s0-20260418

python3 benchmarks/echo_server.py --protocol tcp --host 127.0.0.1 --port 9010 --payload-size 64

./scripts/run_benchmark_suite.sh \
  --protocol tcp \
  --host 127.0.0.1 \
  --port 9010 \
  --iface lo \
  --payload-size 64 \
  --warmup-seconds 1 \
  --duration-seconds 2 \
  --shards 2 \
  --label canary-sysctls-tcp-loopback-smoke

sudo ./scripts/revert_latency_profile.sh \
  --state-dir state/canary-sysctls-01-20260418 \
  --apply

./scripts/baseline_capture.sh --iface enp4s0 --out-dir artifacts/canary-post-revert-enp4s0-20260418
```

### Results

| Check | Observation |
| --- | --- |
| Applied values | `netdev_max_backlog=250000`, `busy_poll=50`, `busy_read=50`, `rmem_max=4194304`, `wmem_max=4194304`, `somaxconn=4096`, `bpf_jit_enable=1` |
| Captured rollback values | `netdev_max_backlog=1000`, `busy_poll=0`, `busy_read=0`, unchanged buffer/sysctl values |
| Post-apply diff vs baseline | Only the intended sysctls changed: backlog `1000 -> 250000`, `busy_poll 0 -> 50`, `busy_read 0 -> 50` |
| Offload diff vs baseline | No change |
| Post-revert diff vs baseline | No difference in `sysctls.txt` or `offloads.txt` |
| Smoke result | Aggregate `p50 25.702 us`, `p99 31.917 us`, `p99.9 38.552 us`, `139,738` samples, `35.772 Mbps` |
| Physical-path status | Still unmeasured; this host routes its own `192.168.1.155` address locally via `lo`, so a self-client cannot exercise `enp4s0` honestly |

### Counter Review

| Check | Observation |
| --- | --- |
| `ip -s link` delta | The smoke suite was loopback-only; `enp4s0` counters were not stressed |
| `ethtool -S` delta | Baseline and post-apply captures were taken, but no real `enp4s0` traffic means no tuning conclusion |
| IRQ placement | Unchanged in this sysctl-only pass |
| Softirq behavior | Not captured; `perf` still unavailable |
| CPU hot cores | Not sampled on the real NIC path |

### Decision

- Keep: the sysctl-only stage can be applied and reverted cleanly on this host, and the rollback snapshot is trustworthy.
- Reject: treating the smoke suite as evidence that `enp4s0` tail latency improved.
- Follow-up: the next valid comparison is a two-host `enp4s0` run with the same sysctl-only state applied on the server under real traffic.

## Experiment 3: TCP Loopback Echo Suite

| Field | Value |
| --- | --- |
| Date | `2026-04-18 15:11` |
| State directory | `artifacts/diary-tcp-loopback-20260418-151114` |
| Change set | Baseline only, loopback harness validation |
| Hypothesis | The TCP request/response harness should produce stable sub-50 us tails on loopback and show zero interface drops |
| Traffic profile | TCP echo, `64B` payload, max-rate request/response against `127.0.0.1:9000` |
| Warmup | `5s` per shard |
| Shards | `5` |

### Commands

```bash
python3 benchmarks/echo_server.py --protocol tcp --host 127.0.0.1 --port 9000 --payload-size 64

./scripts/run_benchmark_suite.sh \
  --protocol tcp \
  --host 127.0.0.1 \
  --port 9000 \
  --iface lo \
  --payload-size 64 \
  --warmup-seconds 5 \
  --duration-seconds 5 \
  --shards 5 \
  --label diary-tcp-loopback
```

### Results

| Shard | p50 (us) | p99 (us) | p99.9 (us) | Throughput (Mbps) | Drops | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 34.572 | 41.956 | 51.790 | 26.978 | 0 | Highest max outlier: `610.902 us` |
| 2 | 32.895 | 41.416 | 49.517 | 27.358 | 0 | Stable middle run |
| 3 | 32.476 | 39.880 | 46.444 | 28.508 | 0 | Best p99.9 |
| 4 | 32.476 | 39.949 | 47.631 | 28.508 | 0 | Nearly tied with shard 3 |
| 5 | 36.736 | 42.603 | 50.285 | 26.328 | 0 | Slowest shard |
| Aggregate | 32.895 | 41.207 | 49.657 | 27.536 | 0 | `672,270` samples over `25.000s` |

### Counter Review

| Check | Observation |
| --- | --- |
| `ip -s link` delta | `lo` RX/TX packet deltas per shard: `568,044`, `564,194`, `585,430`, `584,946`, `562,120`; no drops |
| `ethtool -S` delta | `ethtool -S lo` returned `no stats available` with exit code `94` |
| IRQ placement | `lo` has no interface-specific IRQ lines in the baseline capture, so this run says nothing about NIC IRQ routing |
| Softirq behavior | Not captured; `perf` unavailable |
| CPU hot cores | Not captured; suite output only exposed latency and throughput |

### Decision

- Keep: the TCP harness, artifact layout, and percentile aggregation all worked end-to-end.
- Reject: using these numbers as evidence for `enp4s0` tuning decisions.
- Follow-up: rerun the exact same suite across two hosts on `enp4s0` with `60s` warmup before any promotion decision.

## Experiment 4: UDP Loopback Echo Suite

| Field | Value |
| --- | --- |
| Date | `2026-04-18 15:12` |
| State directory | `artifacts/diary-udp-loopback-20260418-151222` |
| Change set | Baseline only, loopback harness validation |
| Hypothesis | UDP loopback should show tighter p50 and p99 than TCP on the same payload size |
| Traffic profile | UDP echo, `64B` payload, max-rate request/response against `127.0.0.1:9001` |
| Warmup | `5s` per shard |
| Shards | `5` |

### Commands

```bash
python3 benchmarks/echo_server.py --protocol udp --host 127.0.0.1 --port 9001 --payload-size 64

./scripts/run_benchmark_suite.sh \
  --protocol udp \
  --host 127.0.0.1 \
  --port 9001 \
  --iface lo \
  --payload-size 64 \
  --warmup-seconds 5 \
  --duration-seconds 5 \
  --shards 5 \
  --label diary-udp-loopback
```

### Results

| Shard | p50 (us) | p99 (us) | p99.9 (us) | Throughput (Mbps) | Drops | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 27.588 | 34.292 | 40.089 | 33.472 | 0 | Tightest first shard |
| 2 | 27.587 | 34.991 | 41.765 | 33.591 | 0 | Slightly wider p99 |
| 3 | 27.587 | 34.292 | 39.574 | 33.662 | 0 | Best p99.9 |
| 4 | 27.588 | 34.362 | 40.920 | 33.605 | 0 | Similar to shard 3 |
| 5 | 27.657 | 34.781 | 43.232 | 33.154 | 0 | Noticeably wider p90 and p95 |
| Aggregate | 27.588 | 34.502 | 41.416 | 33.497 | 0 | `817,796` samples over `25.000s` |

### Counter Review

| Check | Observation |
| --- | --- |
| `ip -s link` delta | `lo` RX/TX packet deltas per shard: `689,384`, `676,476`, `684,952`, `691,182`, `674,364`; no drops |
| `ethtool -S` delta | `ethtool -S lo` returned `no stats available` with exit code `94` |
| IRQ placement | Not observable on loopback |
| Softirq behavior | Not captured |
| CPU hot cores | Not captured |

### Decision

- Keep: UDP belongs in the study because it exercises a different kernel path and showed a meaningfully tighter latency band than TCP on loopback.
- Reject: comparing UDP and TCP as if one is "better" without tying the result to the real workload protocol.
- Follow-up: carry both TCP and UDP into the physical-NIC phase, but never mix their tables.

## Experiment 5: TCP `iperf3` Throughput Companion

| Field | Value |
| --- | --- |
| Date | `2026-04-18 15:13` |
| State directory | `artifacts/diary-iperf3-tcp-loopback-20260418-151342` |
| Change set | Baseline only, loopback throughput validation |
| Hypothesis | TCP loopback should saturate one local CPU before showing retransmits |
| Traffic profile | `iperf3` TCP against `127.0.0.1:5201`, single stream, `5s` test, `1s` omit |
| Warmup | `1s` omit |
| Shards | `5` |

### Commands

```bash
iperf3 -s -p 5201

./scripts/run_iperf3_suite.sh \
  --host 127.0.0.1 \
  --port 5201 \
  --iface lo \
  --protocol tcp \
  --duration-seconds 5 \
  --omit-seconds 1 \
  --shards 5 \
  --label diary-iperf3-tcp-loopback
```

### Results

| Shard | Sender (Mbps) | Receiver (Mbps) | Host CPU (%) | Retransmits | Notes |
| --- | --- | --- | --- | --- | --- |
| 1 | 28692.497 | 28789.027 | 100.881 | 0 | Coldest run |
| 2 | 33477.453 | 33499.776 | 101.422 | 0 | Recovered after first shard |
| 3 | 33818.325 | 33816.874 | 100.377 | 0 | Stable high-throughput run |
| 4 | 34193.898 | 34163.700 | 100.841 | 0 | Best shard |
| 5 | 33336.412 | 33333.806 | 101.474 | 0 | Slight drop from peak |
| Aggregate | 32703.717 avg | 32720.637 avg | 100.999 avg | 0 total | Congestion control stayed `cubic` |

### Counter Review

| Check | Observation |
| --- | --- |
| `ip -s link` delta | `lo` RX/TX packet deltas per shard: `689,491`, `799,311`, `895,392`, `797,614`, `769,203`; no drops |
| `ethtool -S` delta | Unsupported on `lo` |
| IRQ placement | Not observable on loopback |
| Softirq behavior | Not captured |
| CPU hot cores | Host total CPU averaged about one fully busy CPU, which matches the throughput plateau |

### Decision

- Keep: `iperf3` TCP is useful as a throughput companion and as a retransmit smoke test.
- Reject: using `iperf3` TCP as a substitute for p99 or p99.9 request/response latency.
- Follow-up: on a real link, compare TCP `iperf3` after each tuning step to see whether lower tail latency is simply being bought with lower packet-rate ceiling.

## Experiment 6: UDP `iperf3` Throughput Companion

| Field | Value |
| --- | --- |
| Date | `2026-04-18 15:14` |
| State directory | `artifacts/diary-iperf3-udp-loopback-20260418-151417` |
| Change set | Baseline only, fixed-rate UDP validation |
| Hypothesis | A fixed-rate `1G` UDP run on loopback should hold line rate with low jitter, but it may still show receive-side loss bursts |
| Traffic profile | `iperf3` UDP against `127.0.0.1:5201`, target bitrate `1G`, `5s` test, `1s` omit |
| Warmup | `1s` omit |
| Shards | `5` |

### Commands

```bash
iperf3 -s -p 5201

./scripts/run_iperf3_suite.sh \
  --host 127.0.0.1 \
  --port 5201 \
  --iface lo \
  --protocol udp \
  --bitrate 1G \
  --duration-seconds 5 \
  --omit-seconds 1 \
  --shards 5 \
  --label diary-iperf3-udp-loopback
```

### Results

| Shard | Sender (Mbps) | Receiver (Mbps) | Jitter (ms) | Loss (%) | Notes |
| --- | --- | --- | --- | --- | --- |
| 1 | 999.966 | 999.992 | 0.002 | 0.000 | Clean line-rate run |
| 2 | 999.876 | 999.905 | 0.002 | 0.000 | Clean line-rate run |
| 3 | 999.961 | 999.919 | 0.003 | 0.000 | Clean line-rate run |
| 4 | 999.988 | 998.617 | 0.007 | 0.136 | First receive-side loss burst |
| 5 | 999.956 | 997.330 | 0.019 | 0.262 | Worst receive-side loss burst |
| Aggregate | 999.949 avg | 999.153 avg | 0.007 avg | 0.080 avg | `76` lost packets total, `0.262%` max loss |

### Counter Review

| Check | Observation |
| --- | --- |
| `ip -s link` delta | `lo` RX/TX packet deltas per shard: `22,923`, `22,923`, `22,922`, `22,921`, `22,924`; `ip -s link` still showed zero drops |
| `ethtool -S` delta | Unsupported on `lo` |
| IRQ placement | Not observable on loopback |
| Softirq behavior | Not captured |
| CPU hot cores | Host total CPU averaged `8.503%`, far below the TCP `iperf3` case |

### Decision

- Keep: UDP `iperf3` is useful because it exposed receive-side loss bursts even when kernel link counters stayed clean.
- Reject: assuming zero `ip -s link` drops means zero application-visible loss.
- Follow-up: repeat this exact fixed-rate UDP run on the physical NIC after each tuning step and inspect whether loss begins in the NIC, in the socket path, or only in the benchmark receiver.

## Overall Decision

- Keep: the lab automation is functional. Baseline capture, dry-run staging, loopback latency suites, and `iperf3` aggregation all worked and produced useful artifacts.
- Keep: the sysctl-only canary was applied and reverted successfully on `enp4s0`, and post-revert state matched the original baseline.
- Reject: any claim that the sysctl-only profile already improved `enp4s0` latency. The applied pass never saw real `enp4s0` traffic.
- Follow-up: move next to a two-host `enp4s0` run with `60s` warmup, `5` shards, and installed `perf`/`bpftool`, keeping sysctls as the only changed variable before touching offloads, IRQ affinity, hugepages, AF_XDP, or `io_uring`.
