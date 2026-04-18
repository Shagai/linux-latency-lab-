#!/usr/bin/env python3
"""Minimal TCP/UDP echo server for request/response latency testing."""

from __future__ import annotations

import argparse
import signal
import socket
import threading
from typing import Optional


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--protocol", choices=("tcp", "udp"), required=True)
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=9000)
    parser.add_argument("--payload-size", type=int, default=64)
    parser.add_argument("--backlog", type=int, default=128)
    return parser.parse_args()


def recv_exact(conn: socket.socket, size: int) -> Optional[bytes]:
    chunks = bytearray()
    while len(chunks) < size:
        data = conn.recv(size - len(chunks))
        if not data:
            if not chunks:
                return None
            raise ConnectionError("peer closed connection mid-request")
        chunks.extend(data)
    return bytes(chunks)


def handle_tcp_client(conn: socket.socket, payload_size: int, stop_event: threading.Event) -> None:
    with conn:
        conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        while not stop_event.is_set():
            request = recv_exact(conn, payload_size)
            if request is None:
                return
            conn.sendall(request)


def serve_tcp(args: argparse.Namespace, stop_event: threading.Event) -> None:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as server:
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        server.bind((args.host, args.port))
        server.listen(args.backlog)
        server.settimeout(1.0)
        print(
            f"[echo-server] TCP listening on {args.host}:{args.port} "
            f"payload_size={args.payload_size}",
            flush=True,
        )

        while not stop_event.is_set():
            try:
                conn, _addr = server.accept()
            except TimeoutError:
                continue
            except OSError:
                if stop_event.is_set():
                    break
                raise

            worker = threading.Thread(
                target=handle_tcp_client,
                args=(conn, args.payload_size, stop_event),
                daemon=True,
            )
            worker.start()


def serve_udp(args: argparse.Namespace, stop_event: threading.Event) -> None:
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as server:
        server.bind((args.host, args.port))
        server.settimeout(1.0)
        max_size = max(args.payload_size, 65535)
        print(
            f"[echo-server] UDP listening on {args.host}:{args.port} "
            f"payload_size={args.payload_size}",
            flush=True,
        )

        while not stop_event.is_set():
            try:
                data, addr = server.recvfrom(max_size)
            except TimeoutError:
                continue
            except OSError:
                if stop_event.is_set():
                    break
                raise
            server.sendto(data, addr)


def main() -> int:
    args = parse_args()
    if args.payload_size <= 0:
        raise SystemExit("--payload-size must be > 0")

    stop_event = threading.Event()

    def stop_handler(_signum: int, _frame: object) -> None:
        stop_event.set()

    signal.signal(signal.SIGINT, stop_handler)
    signal.signal(signal.SIGTERM, stop_handler)

    if args.protocol == "tcp":
        serve_tcp(args, stop_event)
    else:
        serve_udp(args, stop_event)

    print("[echo-server] Stopped", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
