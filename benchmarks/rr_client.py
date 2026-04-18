#!/usr/bin/env python3
"""Request/response latency benchmark for TCP or UDP echo services."""

from __future__ import annotations

import argparse
import json
import math
import socket
import time
from typing import Sequence


CLOCK_ID = getattr(time, "CLOCK_MONOTONIC_RAW", time.CLOCK_MONOTONIC)
CLOCK_NAME = "CLOCK_MONOTONIC_RAW" if hasattr(time, "CLOCK_MONOTONIC_RAW") else "CLOCK_MONOTONIC"


def now_ns() -> int:
    return time.clock_gettime_ns(CLOCK_ID)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--protocol", choices=("tcp", "udp"), required=True)
    parser.add_argument("--host", required=True)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--payload-size", type=int, default=64)
    parser.add_argument("--warmup-seconds", type=float, default=60.0)
    parser.add_argument("--duration-seconds", type=float, default=30.0)
    parser.add_argument("--requests", type=int)
    parser.add_argument("--interval-us", type=int, default=0)
    parser.add_argument("--socket-timeout-seconds", type=float, default=5.0)
    parser.add_argument("--summary-file")
    parser.add_argument("--latencies-file")
    return parser.parse_args()


def percentile(sorted_values: Sequence[int], quantile: float) -> int:
    if not sorted_values:
        raise ValueError("percentile requires at least one sample")

    if len(sorted_values) == 1:
        return int(sorted_values[0])

    index = quantile * (len(sorted_values) - 1)
    lower = math.floor(index)
    upper = math.ceil(index)
    lower_value = sorted_values[lower]
    upper_value = sorted_values[upper]
    if lower == upper:
        return int(lower_value)
    fraction = index - lower
    return int(lower_value + (upper_value - lower_value) * fraction)


def recv_exact(sock: socket.socket, size: int) -> bytes:
    received = bytearray()
    while len(received) < size:
        chunk = sock.recv(size - len(received))
        if not chunk:
            raise ConnectionError("peer closed connection mid-response")
        received.extend(chunk)
    return bytes(received)


class TcpRoundTripClient:
    def __init__(self, host: str, port: int, timeout: float) -> None:
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.sock.settimeout(timeout)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

    def round_trip(self, payload: bytes) -> None:
        self.sock.sendall(payload)
        response = recv_exact(self.sock, len(payload))
        if response != payload:
            raise ConnectionError("TCP echo payload mismatch")

    def close(self) -> None:
        self.sock.close()


class UdpRoundTripClient:
    def __init__(self, host: str, port: int, timeout: float) -> None:
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.settimeout(timeout)
        self.sock.connect((host, port))

    def round_trip(self, payload: bytes) -> None:
        sent = self.sock.send(payload)
        if sent != len(payload):
            raise ConnectionError("short UDP send")
        response = self.sock.recv(len(payload))
        if len(response) != len(payload):
            raise ConnectionError("short UDP response")
        if response != payload:
            raise ConnectionError("UDP echo payload mismatch")

    def close(self) -> None:
        self.sock.close()


def write_latencies(path: str, latencies_ns: Sequence[int]) -> None:
    with open(path, "w", encoding="utf-8") as handle:
        for value in latencies_ns:
            handle.write(f"{value}\n")


def to_us(value_ns: int) -> float:
    return round(value_ns / 1_000.0, 3)


def main() -> int:
    args = parse_args()
    if args.payload_size <= 0:
        raise SystemExit("--payload-size must be > 0")
    if args.duration_seconds <= 0 and not args.requests:
        raise SystemExit("pass --duration-seconds > 0 or --requests")
    if args.requests is not None and args.requests <= 0:
        raise SystemExit("--requests must be > 0")
    if args.interval_us < 0:
        raise SystemExit("--interval-us must be >= 0")

    payload = b"x" * args.payload_size

    if args.protocol == "tcp":
        client = TcpRoundTripClient(args.host, args.port, args.socket_timeout_seconds)
    else:
        client = UdpRoundTripClient(args.host, args.port, args.socket_timeout_seconds)

    latencies_ns: list[int] = []
    sum_ns = 0
    sum_sq = 0

    try:
        warmup_deadline = time.monotonic() + args.warmup_seconds
        while time.monotonic() < warmup_deadline:
            client.round_trip(payload)

        measurement_start_ns = now_ns()
        measurement_deadline = time.monotonic() + args.duration_seconds if args.duration_seconds > 0 else None
        completed = 0

        while True:
            if args.requests is not None and completed >= args.requests:
                break
            if measurement_deadline is not None and time.monotonic() >= measurement_deadline:
                break

            start_ns = now_ns()
            client.round_trip(payload)
            end_ns = now_ns()

            latency_ns = end_ns - start_ns
            latencies_ns.append(latency_ns)
            sum_ns += latency_ns
            sum_sq += latency_ns * latency_ns
            completed += 1

            if args.interval_us:
                time.sleep(args.interval_us / 1_000_000.0)

        elapsed_ns = max(now_ns() - measurement_start_ns, 1)
    finally:
        client.close()

    if not latencies_ns:
        raise SystemExit("no samples collected")

    sorted_latencies = sorted(latencies_ns)
    sample_count = len(sorted_latencies)
    mean_ns = sum_ns / sample_count
    variance = max((sum_sq / sample_count) - (mean_ns * mean_ns), 0.0)
    bytes_transferred = sample_count * args.payload_size * 2
    elapsed_seconds = elapsed_ns / 1_000_000_000.0

    summary = {
        "protocol": args.protocol,
        "host": args.host,
        "port": args.port,
        "payload_size": args.payload_size,
        "clock": CLOCK_NAME,
        "warmup_seconds": args.warmup_seconds,
        "duration_seconds": args.duration_seconds,
        "requested_iterations": args.requests,
        "interval_us": args.interval_us,
        "samples": sample_count,
        "elapsed_seconds": elapsed_seconds,
        "request_rate_rps": sample_count / elapsed_seconds,
        "throughput_mbps": (bytes_transferred * 8) / 1_000_000.0 / elapsed_seconds,
        "bytes_transferred": bytes_transferred,
        "latency_ns": {
            "min": int(sorted_latencies[0]),
            "p50": percentile(sorted_latencies, 0.50),
            "p90": percentile(sorted_latencies, 0.90),
            "p95": percentile(sorted_latencies, 0.95),
            "p99": percentile(sorted_latencies, 0.99),
            "p999": percentile(sorted_latencies, 0.999),
            "max": int(sorted_latencies[-1]),
            "mean": int(mean_ns),
            "stddev": int(math.sqrt(variance)),
        },
    }

    summary["latency_us"] = {
        key: to_us(value) for key, value in summary["latency_ns"].items()
    }

    if args.summary_file:
        with open(args.summary_file, "w", encoding="utf-8") as handle:
            json.dump(summary, handle, indent=2, sort_keys=True)
            handle.write("\n")

    if args.latencies_file:
        write_latencies(args.latencies_file, latencies_ns)

    print(
        f"[rr-client] protocol={args.protocol} samples={sample_count} "
        f"elapsed={elapsed_seconds:.3f}s rps={summary['request_rate_rps']:.1f} "
        f"p50={summary['latency_us']['p50']:.3f}us "
        f"p99={summary['latency_us']['p99']:.3f}us "
        f"p99.9={summary['latency_us']['p999']:.3f}us",
        flush=True,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
