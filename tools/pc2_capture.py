#!/usr/bin/env python3
"""Capture (and optionally relay) Project CARS 2 UDP telemetry.

Run on the Windows PC that runs the game (or any PC on the same LAN):

    python tools/pc2_capture.py --out captures/practice.pc2rec
    python tools/pc2_capture.py --duration 600 --out captures/practice.pc2rec.gz --gzip
    python tools/pc2_capture.py --relay 192.168.1.50:5606

The game must have UDP telemetry enabled (Options -> System -> UDP Frequency,
UDP Protocol Version). It always broadcasts to port 5606.

Capture file format (".pc2rec"):

    magic:   8 bytes  b"PC2REC01"
    record*: u32 LE   ts_ms (milliseconds since the first received packet,
                             receiver monotonic clock)
             u16 LE   payload_len
             bytes    payload_len bytes of the unmodified UDP payload

With --gzip the whole stream is gzip-compressed (".pc2rec.gz"); readers should
detect it by the gzip magic bytes 1f 8b.

Only the Python standard library is used. CLI output is ASCII for Windows
console compatibility.
"""

from __future__ import annotations

import argparse
import gzip
import io
import os
import socket
import struct
import sys
import time

MAGIC = b"PC2REC01"
PACKET_HEADER = struct.Struct("<IIBBBB")  # 12 bytes, little-endian, packed
RECORD_HEADER = struct.Struct("<IH")  # ts_ms, payload_len

PACKET_TYPE_NAMES = {
    0: "telemetry",
    1: "race",
    2: "participants",
    3: "timings",
    4: "gamestate",
    5: "weather",
    7: "timestats",
    8: "vehiclenames",
}

# PC2-native packet sizes (see docs/pc2-udp-protocol.md). Used only for a
# warning, never to drop packets.
KNOWN_SIZES = {
    0: {556, 559},
    1: {308},
    2: {1136},
    3: {1059, 1063},
    4: {24},
    7: {1040},
    8: {1164, 1452},
}

# "Project CARS 1" compatible mode (PC2 option UDP Protocol Version =
# "Project CARS 1"): all packets are one of these sizes; byte 2 holds
# packetType | (sequence << 2), byte 3 holds game/session state.
PC1_SIZES = {1367, 1347, 1028}
PC1_TYPE_NAMES = {0: "telemetry", 1: "strings", 2: "strings+"}


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Capture Project CARS 2 UDP telemetry into a .pc2rec file."
    )
    parser.add_argument("--port", type=int, default=5606, help="UDP port to listen on (default: 5606)")
    parser.add_argument("--bind", default="0.0.0.0", help="local address to bind (default: 0.0.0.0)")
    parser.add_argument("--out", metavar="PATH", help="write a .pc2rec file to PATH")
    parser.add_argument("--gzip", action="store_true", help="gzip-compress the capture file")
    parser.add_argument(
        "--duration",
        type=float,
        default=0.0,
        metavar="SECONDS",
        help="stop after SECONDS (0 = run until Ctrl+C)",
    )
    parser.add_argument(
        "--relay",
        metavar="HOST:PORT",
        help="forward every packet unchanged to HOST:PORT (e.g. 192.168.1.50:5606)",
    )
    parser.add_argument("--quiet", action="store_true", help="do not print periodic progress")
    return parser.parse_args(argv)


def parse_host_port(value: str) -> tuple[str, int]:
    host, sep, port_text = value.rpartition(":")
    if not sep or not host or not port_text.isdigit():
        raise argparse.ArgumentTypeError(f"expected HOST:PORT, got {value!r}")
    port = int(port_text)
    if not 1 <= port <= 65535:
        raise argparse.ArgumentTypeError(f"port out of range: {port}")
    return host, port


def open_sink(path: str, use_gzip: bool) -> io.BufferedIOBase:
    parent = os.path.dirname(os.path.abspath(path))
    os.makedirs(parent, exist_ok=True)
    if use_gzip:
        return gzip.open(path, "wb", compresslevel=6)
    return open(path, "wb")


def classify_packet(payload: bytes) -> tuple[str, int, int, str]:
    """Return (format, packet_type, version, name) for summary accounting."""
    size = len(payload)
    if size in PC1_SIZES and size >= 3:
        ptype = payload[2] & 0x03
        build = struct.unpack_from("<H", payload, 0)[0]
        return "pc1", ptype, build, PC1_TYPE_NAMES.get(ptype, "unknown")
    if size >= PACKET_HEADER.size:
        _pn, _cn, _pi, _pt, ptype, pver = PACKET_HEADER.unpack_from(payload, 0)
        return "pc2", ptype, pver, PACKET_TYPE_NAMES.get(ptype, "unknown")
    return "short", -1, 0, "short"


def format_summary(
    counts: dict[tuple[str, int, int, int], int], total_packets: int, total_bytes: int, elapsed: float
) -> str:
    lines = []
    rate = total_packets / elapsed if elapsed > 0 else 0.0
    lines.append(f"duration: {elapsed:.1f} s, packets: {total_packets} ({rate:.1f}/s), bytes: {total_bytes}")
    for (fmt, ptype, pver, size), count in sorted(counts.items()):
        if fmt == "pc1":
            name = PC1_TYPE_NAMES.get(ptype, "unknown")
            lines.append(f"  {fmt} type {ptype:>2} {name:<13} build {pver} {size:>5} B  x{count}")
        elif fmt == "pc2":
            name = PACKET_TYPE_NAMES.get(ptype, "unknown")
            lines.append(f"  {fmt} type {ptype:>2} {name:<13} v{pver} {size:>5} B  x{count}")
        else:
            lines.append(f"  {fmt} {size:>5} B  x{count}")
    return "\n".join(lines)


def main(argv: list[str]) -> int:
    args = parse_args(argv)

    relay_target = parse_host_port(args.relay) if args.relay else None
    relay_sock = None
    if relay_target is not None:
        relay_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        relay_sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)

    sink = None
    if args.out:
        sink = open_sink(args.out, args.gzip)
        sink.write(MAGIC)

    recv_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    recv_sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    recv_sock.settimeout(0.25)
    try:
        recv_sock.bind((args.bind, args.port))
    except OSError as exc:
        print(f"error: cannot bind {args.bind}:{args.port}: {exc}", file=sys.stderr)
        if sink is not None:
            sink.close()
        return 1

    print(f"listening on udp {args.bind}:{args.port}")
    if args.out:
        print(f"capture -> {args.out}")
    if relay_target:
        print(f"relay   -> {relay_target[0]}:{relay_target[1]}")
    print("waiting for packets (Ctrl+C to stop)")

    start_time = None
    start_wall = time.monotonic()
    first_ts = None
    counts: dict[tuple[str, int, int, int], int] = {}
    total_packets = 0
    total_bytes = 0
    short_packets = 0
    unknown_sizes: dict[tuple[str, int, int], int] = {}
    relay_errors = 0
    last_report = start_wall

    try:
        while True:
            now = time.monotonic()
            if args.duration > 0 and now - start_wall >= args.duration:
                break
            try:
                payload, addr = recv_sock.recvfrom(65535)
            except socket.timeout:
                continue
            except OSError as exc:
                # On Windows a UDP socket can report connection reset after an
                # ICMP error from a previous send; keep listening.
                print(f"warning: recvfrom: {exc}", file=sys.stderr)
                continue

            if start_time is None:
                start_time = time.monotonic()
            now = time.monotonic()
            ts_ms = 0 if first_ts is None else int((now - first_ts) * 1000)
            if first_ts is None:
                first_ts = now

            if sink is not None:
                sink.write(RECORD_HEADER.pack(ts_ms & 0xFFFFFFFF, len(payload)))
                sink.write(payload)

            if relay_sock is not None and relay_target is not None:
                try:
                    relay_sock.sendto(payload, relay_target)
                except OSError:
                    relay_errors += 1

            total_packets += 1
            total_bytes += len(payload)
            fmt, ptype, pver, _name = classify_packet(payload)
            if fmt == "short":
                short_packets += 1
            else:
                key = (fmt, ptype, pver, len(payload))
                counts[key] = counts.get(key, 0) + 1
                if fmt == "pc2":
                    expected = KNOWN_SIZES.get(ptype)
                    if expected is not None and len(payload) not in expected:
                        bad = ("pc2", ptype, len(payload))
                        unknown_sizes[bad] = unknown_sizes.get(bad, 0) + 1
                elif fmt == "pc1" and len(payload) not in PC1_SIZES:
                    bad = ("pc1", ptype, len(payload))
                    unknown_sizes[bad] = unknown_sizes.get(bad, 0) + 1

            if not args.quiet and now - last_report >= 5.0:
                last_report = now
                elapsed = max(now - start_wall, 0.001)
                print(f"[{elapsed:6.1f}s] packets={total_packets} rate={total_packets / elapsed:.1f}/s bytes={total_bytes}")
    except KeyboardInterrupt:
        print("stopping (Ctrl+C)")
    finally:
        recv_sock.close()
        if relay_sock is not None:
            relay_sock.close()
        if sink is not None:
            sink.close()

    elapsed = time.monotonic() - start_wall
    print(format_summary(counts, total_packets, total_bytes, elapsed))
    if short_packets:
        print(f"warning: {short_packets} packet(s) shorter than the 12-byte header")
    if unknown_sizes:
        detail = ", ".join(f"{fmt} type {pt} size {sz} x{n}" for (fmt, pt, sz), n in sorted(unknown_sizes.items()))
        print(f"note: sizes outside documented sets: {detail}")
    if relay_errors:
        print(f"warning: {relay_errors} relay send error(s)")
    if args.out:
        print(f"saved capture to {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
