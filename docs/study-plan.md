# Study Plan

This file started as a generic sequence of experiments. It is now the first executed diary for the project: what was actually run on 2026-04-18, what the scripts proved, what the artifacts say, and what still remains unanswered.

The narrow question has not changed:

> Which Linux networking changes improve p99 and p99.9 latency on the target service without causing unacceptable CPU cost, drops, or rollback risk?

The important update is that the project now has one real baseline pass and one real sysctl-only canary behind it. Those runs validated the automation, proved apply/revert hygiene on the real host, and produced measurements, but they still did not answer the primary tuning question because no physical two-host path was exercised under the applied profile.

## Run Envelope

| Field | Value |
| --- | --- |
| Date | `2026-04-18` |
| Host | `kusanagi` |
| OS | `Arch Linux` |
| Kernel | `6.18.21-1-lts` |
| CPU | `AMD Ryzen 7 5700U`, `16` online CPUs |
| Target NIC | `Intel Ethernet Controller I226-V` on `enp4s0` |
| Driver / firmware | `igc` / `2017:888d` |
| Physical queue layout | `4` combined channels, RX/TX ring size `256` |
| Missing tools | `perf`, `bpftool` |
| What was measured | baseline host state, dry-run tuning plans, one real sysctl-only canary apply/revert, loopback echo latency, loopback `iperf3` throughput |
| What was not measured | real NIC tail latency after applying sysctls, offload changes, IRQ pinning, AF_XDP, or `io_uring` |

## What Was Actually Executed

The session broke down into five layers of evidence.

1. A real baseline capture on `enp4s0`.
2. Dry-run-only application and rollback rehearsal for sysctls, offloads, IRQ pinning, and hugepages.
3. A real sysctl-only canary apply/revert cycle on `enp4s0`.
4. Loopback request/response benchmarks for TCP and UDP.
5. Loopback `iperf3` throughput benchmarks for TCP and UDP.

Artifact and state locations:

- `artifacts/diary-baseline-enp4s0`
- `state/diary-sysctls-dryrun`
- `state/diary-full-profile-dryrun`
- `state/diary-irq-dryrun`
- `state/diary-hugepages-dryrun`
- `artifacts/canary-baseline-enp4s0-20260418`
- `state/canary-sysctls-01-20260418`
- `artifacts/canary-post-apply-enp4s0-20260418`
- `artifacts/canary-sysctls-tcp-loopback-smoke-20260418-152431`
- `artifacts/canary-post-revert-enp4s0-20260418`
- `artifacts/diary-tcp-loopback-20260418-151114`
- `artifacts/diary-udp-loopback-20260418-151222`
- `artifacts/diary-iperf3-tcp-loopback-20260418-151342`
- `artifacts/diary-iperf3-udp-loopback-20260418-151417`

## Diary

### 1. Baseline capture answered the "what host is this?" question

The first useful result was not a latency number. It was a host fingerprint.

- `baseline_capture.sh` confirmed that the target NIC is `enp4s0`, driven by `igc`, with firmware `2017:888d`.
- The NIC exposes `4` combined channels, which matters because the current IRQ spread already uses multiple CPUs.
- The real baseline sysctls are conservative: `netdev_max_backlog=1000`, `busy_poll=0`, `busy_read=0`, `vm.nr_hugepages=0`.
- The study offloads are all enabled at baseline: `gso`, `tso`, `gro`, `rxvlan`, and `txvlan`.
- `/dev/hugepages` already exists as a `hugetlbfs` mount, but it has no hugepages allocated.

That is enough context to stop guessing. The next experiments should target a four-queue Intel I226-V path, not some abstract "Linux NIC."

### 2. The dry-run scripts are doing the right kind of defensive work

The second useful result was procedural rather than performance-related: the scripts snapshot state before proposing changes.

What the dry-run profile would do:

- Raise `net.core.netdev_max_backlog` from `1000` to `250000`.
- Set `net.core.busy_poll=50` and `net.core.busy_read=50`.
- Leave `rmem_max`, `wmem_max`, `somaxconn`, and `bpf_jit_enable` at values already close to the proposed profile.
- Disable `gso`, `tso`, `gro`, `rxvlan`, and `txvlan`.
- Pin IRQs `71-75` to CPU `2`.
- Set `vm.nr_hugepages=128`.

What the dry-run rollback would do:

- Restore `netdev_max_backlog=1000`.
- Restore `busy_poll=0` and `busy_read=0`.
- Restore all five offloads to `on`.
- Restore IRQ affinities to `0-15`.
- Restore `vm.nr_hugepages=0`.

The lesson from the rehearsal is not "apply everything." It is the opposite: the automation is trustworthy enough to let us apply one class of changes at a time.

### 3. The sysctl-only stage now has real apply/revert evidence

The canary sequence was carried out for real on `enp4s0`.

- A fresh baseline was captured before apply.
- The sysctl-only profile was applied with rollback state stored in `state/canary-sysctls-01-20260418`.
- Live verification showed the intended values in force: `netdev_max_backlog=250000`, `busy_poll=50`, and `busy_read=50`.
- A post-apply baseline confirmed that only those sysctl values changed; NIC offloads did not change.
- The revert path was then executed for real.
- A post-revert baseline matched the original baseline again for both `sysctls.txt` and `offloads.txt`.

That is an important upgrade in confidence. We no longer have only a dry-run story for step 1. We have proof that the host can enter and leave the sysctl-only profile cleanly.

What we still do not have is a valid latency result on the physical NIC path. This machine routes traffic to its own `192.168.1.155` address locally via `lo`, so a self-client cannot honestly exercise `enp4s0`.

### 4. The current IRQ plan is too blunt to promote without queue-aware validation

The baseline interrupt snapshot is one of the most valuable pieces of evidence in the whole run.

- IRQ `71` was seen on CPU `9`.
- IRQs `72-75` were active on CPUs `10-13`.
- The saved affinity mask for all five vectors was `0-15`.

That means the NIC is already operating as a spread, multi-queue device. The stock dry-run pinning example writes every vector to CPU `2`. That is acceptable as a simple script demonstration, but it is not yet a defensible production experiment design. It would collapse an existing four-queue spread onto one CPU and risk turning a queue-isolation study into a self-inflicted hotspot.

The next IRQ experiment should therefore not be "pin everything to CPU 2 because the script allows it." It should be "decide on a queue-aware affinity map and verify it with traffic."

### 5. The echo benchmark harness is working, but only on loopback

The TCP and UDP echo suites both ran successfully against local servers on `127.0.0.1` using `CLOCK_MONOTONIC_RAW`.

TCP loopback aggregate:

- `672,270` samples across `5` shards
- `p50 32.895 us`
- `p99 41.207 us`
- `p99.9 49.657 us`
- `27.536 Mbps` payload throughput
- zero `ip -s link` drops on `lo`

UDP loopback aggregate:

- `817,796` samples across `5` shards
- `p50 27.588 us`
- `p99 34.502 us`
- `p99.9 41.416 us`
- `33.497 Mbps` payload throughput
- zero `ip -s link` drops on `lo`

What this proves:

- the request/response client and aggregation scripts work
- shard-to-shard stability is good enough to trust the harness
- UDP loopback on this host is tighter than TCP loopback at the same payload size

What this does not prove:

- anything about `enp4s0` offloads
- anything about real IRQ distribution under traffic
- anything about physical-NIC queue pressure
- anything about AF_XDP or `io_uring`

The correct interpretation is "the harness is healthy," not "the NIC study is complete."

### 6. Loopback also exposed a useful measurement limitation

On loopback, some capture steps degrade gracefully but stop being informative:

- `ethtool -i lo` returns "Operation not supported"
- `ethtool -S lo` returns "no stats available"
- the interrupt capture for `lo` contains only the CPU header row, not interface-specific vectors

That is a good sign for script robustness, but it is a bad sign for overconfidence. A clean loopback workbook entry should never be mistaken for a clean physical-NIC workbook entry.

### 7. `iperf3` complements the echo suite, but it answers a different question

TCP `iperf3` aggregate:

- average sender throughput `32703.717 Mbps`
- average receiver throughput `32720.637 Mbps`
- `0` retransmits total
- average host CPU `100.999%`
- congestion control stayed `cubic`

UDP `iperf3` aggregate at `1G` offered load:

- average sender throughput `999.949 Mbps`
- average receiver throughput `999.153 Mbps`
- average receiver jitter `0.007 ms`
- `76` lost packets total
- max loss `0.262%`
- average host CPU `8.503%`

The interesting detail is the UDP loss pattern. Link counters on `lo` stayed clean, but the receiver still reported bursty application-visible loss in the last two shards. That is a useful reminder that "no kernel link drops" and "no benchmark loss" are different claims.

## What The First Pass Actually Answered

### Questions answered

1. Does the automation work end-to-end?

Yes. Baseline capture, dry-run state snapshots, echo latency suites, and `iperf3` aggregation all executed successfully.

2. Do the scripts preserve rollback information before changes?

Yes. The dry-run state directories show the exact pre-change values that the revert script would restore.

3. Is the harness stable enough to compare repeated shards?

Yes, for loopback validation. TCP and UDP shard variance stayed narrow enough to trust the measurement path.

4. Has any tuning step been applied and reverted successfully on the real host?

Yes. The sysctl-only stage was applied on `enp4s0`, verified live, and reverted back to the baseline values cleanly.

5. Do we already know which tuning step improves `enp4s0` tail latency?

No. The sysctl-only stage was applied on the real host, but no tuning step has yet been benchmarked on the real `enp4s0` traffic path.

### Questions still open

1. Do the proposed sysctls improve p99 or p99.9 on the real workload?
2. Do disabled offloads help latency consistency more than they hurt CPU?
3. How should IRQs be pinned on a four-queue I226-V without collapsing throughput?
4. Does fixed-rate UDP loss begin in the NIC, in the kernel receive path, or only in user-space receive handling?
5. Is AF_XDP or `io_uring` even relevant before the simpler steps are exhausted?

## Updated Experiment Sequence

The original study order still makes sense, but it now needs sharper entry criteria.

| Step | Change Set | Status After This Run | Why It Is Next | Watch Closely |
| --- | --- | --- | --- | --- |
| 0 | Baseline only on physical NIC | Not yet completed with traffic | The host baseline exists, but not the two-host traffic baseline | tails, real NIC counters, IRQ spread |
| 1 | Sysctls only | Applied and reverted once; physical-path benchmark still pending | Lowest-risk first applied change | CPU burn, backlog pressure, wakeup path |
| 2 | Sysctls + offload disable | Staged, not applied | Only after step 1 is repeated cleanly | CPU increase, retransmits, rate ceiling |
| 3 | Queue-aware IRQ pinning | Needs redesign | Current example is intentionally too simple | per-queue hotspots, migration, softirq time |
| 4 | Hugepages + AF_XDP | Not ready | Hugepages are easy to stage, AF_XDP is not yet instrumented here | queue steering, UMEM placement, XDP mode |
| 5 | `io_uring` validation | Not started | Only useful once the remaining bottleneck is clearly in syscall-heavy I/O | thread placement, CPU spin, jitter |

## Hard Requirements Before The Next Real Run

1. Install `perf` so scheduler and IRQ traces can be captured when p99.9 moves.
2. Install `bpftool` so the host can prove whether XDP or other BPF programs are attached.
3. Use a real client/server path on `enp4s0`; do not rely on `lo`, and do not target this host's own LAN IP from itself because it routes locally.
4. Restore the measurement discipline target of `60s` warmup and `5` shards for promoted comparisons.
5. Apply only one class of changes at a time and capture a fresh state directory for every applied step.

## Practical Conclusions

- The project is no longer hypothetical. The scripts were executed and the artifact layout is now proven.
- The first pass was a tooling-validation pass plus a real sysctl-only apply/revert canary, not a tuning-win pass.
- The most important operational insight so far is that rollback hygiene is good and the IRQ pinning example needs more nuance before use.
- The most important measurement insight so far is that loopback is good for proving the harness, but bad for proving NIC tuning outcomes.

## Next Commands To Run On A Real Canary

Start with the next smallest meaningful change: keep the sysctl-only stage, but run it across a real client/server path.

```bash
./scripts/baseline_capture.sh --iface enp4s0 --out-dir artifacts/canary-baseline-enp4s0-next

sudo ./scripts/apply_latency_profile.sh \
  --iface enp4s0 \
  --state-dir state/canary-sysctls-02 \
  --skip-offloads \
  --apply

python3 benchmarks/echo_server.py --protocol tcp --host 0.0.0.0 --port 9000 --payload-size 64

./scripts/run_benchmark_suite.sh \
  --protocol tcp \
  --host <server-ip> \
  --port 9000 \
  --iface enp4s0 \
  --payload-size 64 \
  --warmup-seconds 60 \
  --duration-seconds 30 \
  --shards 5 \
  --label canary-tcp-sysctls-02

sudo ./scripts/revert_latency_profile.sh --state-dir state/canary-sysctls-02 --apply
```

Do not move to offload changes, IRQ pinning, hugepages, AF_XDP, or `io_uring` until that step is repeated cleanly.
