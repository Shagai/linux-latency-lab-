#!/usr/bin/env python3
"""Aggregate latency samples from multiple benchmark shards."""

from __future__ import annotations

import argparse
import glob
import json
import math
from pathlib import Path
from typing import Sequence


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--latency-glob", required=True)
    parser.add_argument("--summary-glob")
    parser.add_argument("--summary-file")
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


def to_us(value_ns: int) -> float:
    return round(value_ns / 1_000.0, 3)


def load_latencies(pattern: str) -> tuple[list[int], list[str]]:
    files = sorted(glob.glob(pattern))
    if not files:
        raise SystemExit(f"no latency files matched {pattern}")

    values: list[int] = []
    for path in files:
        with open(path, "r", encoding="utf-8") as handle:
            for line in handle:
                stripped = line.strip()
                if stripped:
                    values.append(int(stripped))
    return values, files


def load_summaries(pattern: str | None) -> list[dict]:
    if not pattern:
        return []
    return [
        json.loads(Path(path).read_text(encoding="utf-8"))
        for path in sorted(glob.glob(pattern))
    ]


def main() -> int:
    args = parse_args()
    latencies, files = load_latencies(args.latency_glob)
    sorted_latencies = sorted(latencies)
    summaries = load_summaries(args.summary_glob)
    sample_count = len(sorted_latencies)
    total_elapsed = sum(item.get("elapsed_seconds", 0.0) for item in summaries)
    total_bytes = sum(item.get("bytes_transferred", 0) for item in summaries)
    protocol = summaries[0].get("protocol") if summaries else None
    payload_size = summaries[0].get("payload_size") if summaries else None

    aggregate = {
        "shard_count": len(files),
        "source_latency_files": files,
        "protocol": protocol,
        "payload_size": payload_size,
        "samples": sample_count,
        "elapsed_seconds": total_elapsed,
        "request_rate_rps": (sample_count / total_elapsed) if total_elapsed else None,
        "throughput_mbps": ((total_bytes * 8) / 1_000_000.0 / total_elapsed) if total_elapsed else None,
        "latency_ns": {
            "min": int(sorted_latencies[0]),
            "p50": percentile(sorted_latencies, 0.50),
            "p90": percentile(sorted_latencies, 0.90),
            "p95": percentile(sorted_latencies, 0.95),
            "p99": percentile(sorted_latencies, 0.99),
            "p999": percentile(sorted_latencies, 0.999),
            "max": int(sorted_latencies[-1]),
        },
    }
    aggregate["latency_us"] = {
        key: to_us(value) for key, value in aggregate["latency_ns"].items()
    }

    if args.summary_file:
        Path(args.summary_file).write_text(json.dumps(aggregate, indent=2, sort_keys=True) + "\n", encoding="utf-8")

    print(
        f"[aggregate] shards={aggregate['shard_count']} samples={aggregate['samples']} "
        f"p50={aggregate['latency_us']['p50']:.3f}us "
        f"p99={aggregate['latency_us']['p99']:.3f}us "
        f"p99.9={aggregate['latency_us']['p999']:.3f}us",
        flush=True,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
