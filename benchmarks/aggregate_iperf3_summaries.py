#!/usr/bin/env python3
"""Aggregate normalized iperf3 summaries across shards."""

from __future__ import annotations

import argparse
import glob
import json
from pathlib import Path
from typing import Any


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--summary-glob", required=True)
    parser.add_argument("--summary-file")
    return parser.parse_args()


def avg(values: list[float]) -> float | None:
    if not values:
        return None
    return round(sum(values) / len(values), 3)


def min_or_none(values: list[float]) -> float | None:
    if not values:
        return None
    return round(min(values), 3)


def max_or_none(values: list[float]) -> float | None:
    if not values:
        return None
    return round(max(values), 3)


def main() -> int:
    args = parse_args()
    paths = sorted(glob.glob(args.summary_glob))
    if not paths:
        raise SystemExit(f"no summary files matched {args.summary_glob}")

    summaries: list[dict[str, Any]] = [
        json.loads(Path(path).read_text(encoding="utf-8")) for path in paths
    ]

    protocol = summaries[0].get("protocol")
    sender_mbps = [item["sender_mbps"] for item in summaries if item.get("sender_mbps") is not None]
    receiver_mbps = [item["receiver_mbps"] for item in summaries if item.get("receiver_mbps") is not None]
    host_cpu = [
        item.get("cpu_utilization_percent", {}).get("host_total")
        for item in summaries
        if item.get("cpu_utilization_percent", {}).get("host_total") is not None
    ]
    remote_cpu = [
        item.get("cpu_utilization_percent", {}).get("remote_total")
        for item in summaries
        if item.get("cpu_utilization_percent", {}).get("remote_total") is not None
    ]

    aggregate: dict[str, Any] = {
        "protocol": protocol,
        "shard_count": len(paths),
        "source_summaries": paths,
        "sender_mbps": {
            "avg": avg(sender_mbps),
            "min": min_or_none(sender_mbps),
            "max": max_or_none(sender_mbps),
        },
        "receiver_mbps": {
            "avg": avg(receiver_mbps),
            "min": min_or_none(receiver_mbps),
            "max": max_or_none(receiver_mbps),
        },
        "cpu_utilization_percent": {
            "host_total_avg": avg(host_cpu),
            "remote_total_avg": avg(remote_cpu),
        },
    }

    if protocol == "TCP":
        retransmits = [
            item.get("tcp", {}).get("retransmits")
            for item in summaries
            if item.get("tcp", {}).get("retransmits") is not None
        ]
        aggregate["tcp"] = {
            "retransmits_total": int(sum(retransmits)) if retransmits else None,
            "retransmits_avg": avg([float(value) for value in retransmits]) if retransmits else None,
            "sender_congestion": summaries[0].get("tcp", {}).get("sender_congestion"),
            "receiver_congestion": summaries[0].get("tcp", {}).get("receiver_congestion"),
        }
    elif protocol == "UDP":
        jitter_ms = [
            item.get("udp", {}).get("receiver_jitter_ms")
            for item in summaries
            if item.get("udp", {}).get("receiver_jitter_ms") is not None
        ]
        lost_percent = [
            item.get("udp", {}).get("lost_percent")
            for item in summaries
            if item.get("udp", {}).get("lost_percent") is not None
        ]
        lost_packets = [
            item.get("udp", {}).get("lost_packets")
            for item in summaries
            if item.get("udp", {}).get("lost_packets") is not None
        ]
        aggregate["udp"] = {
            "receiver_jitter_ms_avg": avg(jitter_ms),
            "receiver_jitter_ms_max": max_or_none(jitter_ms),
            "lost_percent_avg": avg(lost_percent),
            "lost_percent_max": max_or_none(lost_percent),
            "lost_packets_total": int(sum(lost_packets)) if lost_packets else None,
        }

    if args.summary_file:
        Path(args.summary_file).write_text(json.dumps(aggregate, indent=2, sort_keys=True) + "\n", encoding="utf-8")

    parts = [
        f"protocol={protocol}",
        f"sender_avg={aggregate['sender_mbps']['avg']:.3f}Mbps" if aggregate["sender_mbps"]["avg"] is not None else "sender_avg=NA",
        f"receiver_avg={aggregate['receiver_mbps']['avg']:.3f}Mbps" if aggregate["receiver_mbps"]["avg"] is not None else "receiver_avg=NA",
    ]
    if protocol == "TCP":
        retransmits = aggregate["tcp"]["retransmits_total"]
        parts.append(f"retransmits_total={retransmits if retransmits is not None else 'NA'}")
    elif protocol == "UDP":
        loss = aggregate["udp"]["lost_percent_max"]
        jitter = aggregate["udp"]["receiver_jitter_ms_max"]
        parts.append(f"loss_max={loss:.3f}%" if loss is not None else "loss_max=NA")
        parts.append(f"jitter_max={jitter:.3f}ms" if jitter is not None else "jitter_max=NA")

    print("[iperf3-aggregate] " + " ".join(parts), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
