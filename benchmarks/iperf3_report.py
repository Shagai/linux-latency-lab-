#!/usr/bin/env python3
"""Normalize one iperf3 JSON result into a compact summary."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, help="Path to raw iperf3 JSON output")
    parser.add_argument("--summary-file", help="Path to write normalized JSON summary")
    return parser.parse_args()


def mbps(bits_per_second: float | int | None) -> float | None:
    if bits_per_second is None:
        return None
    return round(float(bits_per_second) / 1_000_000.0, 3)


def maybe_float(value: Any) -> float | None:
    if value is None:
        return None
    return float(value)


def maybe_int(value: Any) -> int | None:
    if value is None:
        return None
    return int(value)


def main() -> int:
    args = parse_args()
    raw = json.loads(Path(args.input).read_text(encoding="utf-8"))

    start = raw.get("start", {})
    test_start = start.get("test_start", {})
    end = raw.get("end", {})
    cpu = end.get("cpu_utilization_percent", {})
    connected = start.get("connected", [])
    peer = connected[0] if connected else {}

    protocol = test_start.get("protocol")
    reverse = bool(test_start.get("reverse"))
    bidir = bool(test_start.get("bidir"))
    num_streams = maybe_int(test_start.get("num_streams"))

    summary: dict[str, Any] = {
        "protocol": protocol,
        "version": start.get("version"),
        "system_info": start.get("system_info"),
        "host": peer.get("remote_host", start.get("connecting_to", {}).get("host")),
        "port": peer.get("remote_port", start.get("connecting_to", {}).get("port")),
        "local_host": peer.get("local_host"),
        "local_port": peer.get("local_port"),
        "reverse": reverse,
        "bidir": bidir,
        "num_streams": num_streams,
        "omit_seconds": maybe_float(test_start.get("omit")),
        "duration_seconds": maybe_float(test_start.get("duration")),
        "block_size": maybe_int(test_start.get("blksize")),
        "target_bitrate_bps": maybe_int(start.get("target_bitrate")),
        "target_bitrate_mbps": mbps(start.get("target_bitrate")),
        "sender_bps": maybe_float(end.get("sum_sent", {}).get("bits_per_second")),
        "sender_mbps": mbps(end.get("sum_sent", {}).get("bits_per_second")),
        "sender_bytes": maybe_int(end.get("sum_sent", {}).get("bytes")),
        "sender_seconds": maybe_float(end.get("sum_sent", {}).get("seconds")),
        "receiver_bps": maybe_float(end.get("sum_received", {}).get("bits_per_second")),
        "receiver_mbps": mbps(end.get("sum_received", {}).get("bits_per_second")),
        "receiver_bytes": maybe_int(end.get("sum_received", {}).get("bytes")),
        "receiver_seconds": maybe_float(end.get("sum_received", {}).get("seconds")),
        "cpu_utilization_percent": {
            "host_total": maybe_float(cpu.get("host_total")),
            "host_user": maybe_float(cpu.get("host_user")),
            "host_system": maybe_float(cpu.get("host_system")),
            "remote_total": maybe_float(cpu.get("remote_total")),
            "remote_user": maybe_float(cpu.get("remote_user")),
            "remote_system": maybe_float(cpu.get("remote_system")),
        },
    }

    if protocol == "TCP":
        sender = end.get("sum_sent", {})
        summary["tcp"] = {
            "retransmits": maybe_int(sender.get("retransmits")),
            "sender_congestion": end.get("sender_tcp_congestion"),
            "receiver_congestion": end.get("receiver_tcp_congestion"),
        }
    elif protocol == "UDP":
        sent = end.get("sum_sent", {})
        received = end.get("sum_received", {})
        summary["udp"] = {
            "sender_packets": maybe_int(sent.get("packets")),
            "sender_jitter_ms": maybe_float(sent.get("jitter_ms")),
            "receiver_packets": maybe_int(received.get("packets")),
            "receiver_jitter_ms": maybe_float(received.get("jitter_ms")),
            "lost_packets": maybe_int(received.get("lost_packets")),
            "lost_percent": maybe_float(received.get("lost_percent")),
            "out_of_order": maybe_int(received.get("out_of_order")),
        }

    if args.summary_file:
        Path(args.summary_file).write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n", encoding="utf-8")

    parts = [
        f"protocol={summary['protocol']}",
        f"sender={summary['sender_mbps']:.3f}Mbps" if summary["sender_mbps"] is not None else "sender=NA",
        f"receiver={summary['receiver_mbps']:.3f}Mbps" if summary["receiver_mbps"] is not None else "receiver=NA",
    ]

    if protocol == "TCP":
        retransmits = summary["tcp"]["retransmits"]
        parts.append(f"retransmits={retransmits if retransmits is not None else 'NA'}")
    elif protocol == "UDP":
        udp = summary["udp"]
        lost_percent = udp["lost_percent"]
        jitter_ms = udp["receiver_jitter_ms"]
        parts.append(f"jitter={jitter_ms:.3f}ms" if jitter_ms is not None else "jitter=NA")
        parts.append(f"loss={lost_percent:.3f}%" if lost_percent is not None else "loss=NA")

    print("[iperf3-report] " + " ".join(parts), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
