IFACE ?= $(shell ip route show default 2>/dev/null | awk '/default/ {print $$5; exit}')
STATE_DIR ?= state/canary-01
CPU ?= 2
HUGEPAGES ?= 128
MOUNTPOINT ?= /dev/hugepages
HOST ?= 127.0.0.1
PORT ?= 9000
PAYLOAD ?= 64
WARMUP ?= 60
DURATION ?= 30
SHARDS ?= 5
IPERF_DURATION ?= 10
IPERF_OMIT ?= 1
IPERF_PARALLEL ?= 1
IPERF_BITRATE ?= 100M

.PHONY: help baseline apply-sysctls-dry apply-sysctls apply-dry apply irq-pin-dry irq-pin hugepages-dry hugepages revert-dry revert tcp-echo-server udp-echo-server tcp-bench udp-bench iperf3-server iperf3-server-oneoff iperf3-tcp-bench iperf3-udp-bench

help:
	@echo "Targets:"
	@echo "  make baseline IFACE=eth0"
	@echo "  make apply-sysctls-dry IFACE=eth0 STATE_DIR=state/canary-01"
	@echo "  make apply-sysctls IFACE=eth0 STATE_DIR=state/canary-01"
	@echo "  make apply-dry IFACE=eth0 STATE_DIR=state/canary-01"
	@echo "  make apply IFACE=eth0 STATE_DIR=state/canary-01"
	@echo "  make irq-pin-dry IFACE=eth0 CPU=2 STATE_DIR=state/canary-01"
	@echo "  make irq-pin IFACE=eth0 CPU=2 STATE_DIR=state/canary-01"
	@echo "  make hugepages-dry HUGEPAGES=128 MOUNTPOINT=/dev/hugepages STATE_DIR=state/canary-01"
	@echo "  make hugepages HUGEPAGES=128 MOUNTPOINT=/dev/hugepages STATE_DIR=state/canary-01"
	@echo "  make revert-dry STATE_DIR=state/canary-01"
	@echo "  make revert STATE_DIR=state/canary-01"
	@echo "  make tcp-echo-server HOST=0.0.0.0 PORT=9000 PAYLOAD=64"
	@echo "  make udp-echo-server HOST=0.0.0.0 PORT=9000 PAYLOAD=64"
	@echo "  make tcp-bench HOST=127.0.0.1 PORT=9000 IFACE=$(IFACE) PAYLOAD=64 WARMUP=60 DURATION=30 SHARDS=5"
	@echo "  make udp-bench HOST=127.0.0.1 PORT=9000 IFACE=$(IFACE) PAYLOAD=64 WARMUP=60 DURATION=30 SHARDS=5"
	@echo "  make iperf3-server PORT=5201"
	@echo "  make iperf3-server-oneoff PORT=5201"
	@echo "  make iperf3-tcp-bench HOST=127.0.0.1 PORT=5201 IFACE=$(IFACE) IPERF_DURATION=10 IPERF_OMIT=1 IPERF_PARALLEL=1 SHARDS=5"
	@echo "  make iperf3-udp-bench HOST=127.0.0.1 PORT=5201 IFACE=$(IFACE) IPERF_DURATION=10 IPERF_OMIT=1 IPERF_BITRATE=100M SHARDS=5"

baseline:
	./scripts/baseline_capture.sh --iface $(IFACE)

apply-sysctls-dry:
	./scripts/apply_latency_profile.sh --iface $(IFACE) --state-dir $(STATE_DIR) --skip-offloads

apply-sysctls:
	sudo ./scripts/apply_latency_profile.sh --iface $(IFACE) --state-dir $(STATE_DIR) --skip-offloads --apply

apply-dry:
	./scripts/apply_latency_profile.sh --iface $(IFACE) --state-dir $(STATE_DIR)

apply:
	sudo ./scripts/apply_latency_profile.sh --iface $(IFACE) --state-dir $(STATE_DIR) --apply

irq-pin-dry:
	./scripts/pin_irq.sh --iface $(IFACE) --cpu $(CPU) --state-dir $(STATE_DIR) --stop-irqbalance

irq-pin:
	sudo ./scripts/pin_irq.sh --iface $(IFACE) --cpu $(CPU) --state-dir $(STATE_DIR) --stop-irqbalance --apply

hugepages-dry:
	./scripts/prepare_hugepages.sh --pages $(HUGEPAGES) --mountpoint $(MOUNTPOINT) --state-dir $(STATE_DIR)

hugepages:
	sudo ./scripts/prepare_hugepages.sh --pages $(HUGEPAGES) --mountpoint $(MOUNTPOINT) --state-dir $(STATE_DIR) --apply

revert-dry:
	./scripts/revert_latency_profile.sh --state-dir $(STATE_DIR)

revert:
	sudo ./scripts/revert_latency_profile.sh --state-dir $(STATE_DIR) --apply

tcp-echo-server:
	python3 benchmarks/echo_server.py --protocol tcp --host $(HOST) --port $(PORT) --payload-size $(PAYLOAD)

udp-echo-server:
	python3 benchmarks/echo_server.py --protocol udp --host $(HOST) --port $(PORT) --payload-size $(PAYLOAD)

tcp-bench:
	./scripts/run_benchmark_suite.sh --protocol tcp --host $(HOST) --port $(PORT) --iface $(IFACE) --payload-size $(PAYLOAD) --warmup-seconds $(WARMUP) --duration-seconds $(DURATION) --shards $(SHARDS) --label tcp-bench

udp-bench:
	./scripts/run_benchmark_suite.sh --protocol udp --host $(HOST) --port $(PORT) --iface $(IFACE) --payload-size $(PAYLOAD) --warmup-seconds $(WARMUP) --duration-seconds $(DURATION) --shards $(SHARDS) --label udp-bench

iperf3-server:
	iperf3 -s -p $(PORT)

iperf3-server-oneoff:
	iperf3 -s -1 -p $(PORT)

iperf3-tcp-bench:
	./scripts/run_iperf3_suite.sh --host $(HOST) --port $(PORT) --iface $(IFACE) --protocol tcp --duration-seconds $(IPERF_DURATION) --omit-seconds $(IPERF_OMIT) --parallel $(IPERF_PARALLEL) --shards $(SHARDS) --label iperf3-tcp

iperf3-udp-bench:
	./scripts/run_iperf3_suite.sh --host $(HOST) --port $(PORT) --iface $(IFACE) --protocol udp --bitrate $(IPERF_BITRATE) --duration-seconds $(IPERF_DURATION) --omit-seconds $(IPERF_OMIT) --parallel $(IPERF_PARALLEL) --shards $(SHARDS) --label iperf3-udp
