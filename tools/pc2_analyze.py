#!/usr/bin/env python3
"""Analyze a Project CARS 2 capture file (.pc2rec / .pc2rec.gz) offline.

Usage:
    python tools/pc2_analyze.py captures/practice.pc2rec

Decodes the "Project CARS 1" compatible UDP stream that Project CARS 2 emits
when Options -> System -> UDP Protocol Version is set to "Project CARS 1"
(1367-byte telemetry packets, 1347-byte participant string packets). This is
the format verified against a real Practice capture; see
docs/captures/2026-12-17-practice-sakitto.md and docs/pc2-udp-protocol.md.

Only the Python standard library is used. CLI output is ASCII.
"""

from __future__ import annotations

import argparse
import gzip
import struct
import sys
from dataclasses import dataclass

MAGIC = b"PC2REC01"
RECORD_HEADER = struct.Struct("<IH")

PC1_TELEMETRY_SIZE = 1367
PC1_STRINGS_SIZE = 1347
PC1_STRINGS_ADDITIONAL_SIZE = 1028

FLAG_LAP_INVALIDATED = 1 << 3
FLAG_ANTILOCK_ACTIVE = 1 << 4
FLAG_BOOST_ACTIVE = 1 << 5

GAME_STATE_PLAYING = 2


def _f32(buf: bytes, offset: int) -> float:
    return struct.unpack_from("<f", buf, offset)[0]


def _u16(buf: bytes, offset: int) -> int:
    return struct.unpack_from("<H", buf, offset)[0]


def _i16(buf: bytes, offset: int) -> int:
    return struct.unpack_from("<h", buf, offset)[0]


def _s8(buf: bytes, offset: int) -> int:
    return struct.unpack_from("<b", buf, offset)[0]


def _cstr(buf: bytes, start: int, length: int) -> str:
    raw = buf[start : start + length].split(b"\0", 1)[0]
    return raw.decode("ascii", "replace")


@dataclass
class ParticipantInfo:
    """One 16-byte entry of sParticipantInfo[56] inside the telemetry packet."""

    raw: bytes
    offset: int

    @property
    def world_position(self) -> tuple[int, int, int]:
        return (_i16(self.raw, self.offset), _i16(self.raw, self.offset + 2), _i16(self.raw, self.offset + 4))

    @property
    def lap_distance(self) -> int:
        return _u16(self.raw, self.offset + 6)

    @property
    def race_position(self) -> int:
        return self.raw[self.offset + 8] & 0x7F

    @property
    def is_active(self) -> bool:
        return bool(self.raw[self.offset + 8] & 0x80)

    @property
    def laps_completed(self) -> int:
        return self.raw[self.offset + 9] & 0x7F

    @property
    def lap_invalidated(self) -> bool:
        return bool(self.raw[self.offset + 9] & 0x80)

    @property
    def current_lap(self) -> int:
        return self.raw[self.offset + 10]

    @property
    def sector(self) -> int:
        return self.raw[self.offset + 11] & 0x07

    @property
    def same_class(self) -> bool:
        return bool(self.raw[self.offset + 11] & 0x08)

    @property
    def last_sector_time(self) -> float:
        return _f32(self.raw, self.offset + 12)


@dataclass
class Telemetry:
    """Decoded fields of one 1367-byte PC1-format telemetry packet."""

    raw: bytes
    ts_ms: int
    packet_type_bits: int
    packet_sequence: int
    build_version: int
    game_state: int
    session_state: int
    viewed_index: int
    num_participants: int
    race_state_flags: int
    laps_in_event: int
    best_lap: float
    last_lap: float
    current_time: float
    current_sector1: float
    current_sector2: float
    current_sector3: float
    fastest_sector1: float
    fastest_sector2: float
    fastest_sector3: float
    pit_mode_schedule: int
    brake: int
    throttle: int
    steering: int
    speed: float
    rpm: int
    max_rpm: int
    gear_num_gears: int
    fuel_level: float
    track_length: float

    @property
    def race_state(self) -> int:
        return self.race_state_flags & 0x07

    @property
    def lap_invalidated(self) -> bool:
        return bool(self.race_state_flags & FLAG_LAP_INVALIDATED)

    @property
    def antilock_active(self) -> bool:
        return bool(self.race_state_flags & FLAG_ANTILOCK_ACTIVE)

    @property
    def boost_active(self) -> bool:
        return bool(self.race_state_flags & FLAG_BOOST_ACTIVE)

    @property
    def pit_mode(self) -> int:
        return self.pit_mode_schedule & 0x07

    @property
    def gear_num(self) -> int:
        g = self.gear_num_gears & 0x0F
        return -1 if g == 0x0F else g

    @property
    def num_gears(self) -> int:
        return (self.gear_num_gears >> 4) & 0x0F

    @property
    def viewed_participant(self) -> ParticipantInfo | None:
        if not 0 <= self.viewed_index < 56:
            return None
        return ParticipantInfo(self.raw, 464 + self.viewed_index * 16)

    @property
    def speed_kph(self) -> float:
        return self.speed * 3.6


def decode_telemetry(payload: bytes, ts_ms: int) -> Telemetry:
    if len(payload) != PC1_TELEMETRY_SIZE:
        raise ValueError(f"not a PC1 telemetry packet: {len(payload)} bytes")
    b2, b3 = payload[2], payload[3]
    return Telemetry(
        raw=payload,
        ts_ms=ts_ms,
        packet_type_bits=b2 & 0x03,
        packet_sequence=b2 >> 2,
        build_version=_u16(payload, 0),
        game_state=b3 & 0x07,
        session_state=(b3 >> 4) & 0x07,
        viewed_index=_s8(payload, 4),
        num_participants=_s8(payload, 5),
        race_state_flags=payload[10],
        laps_in_event=payload[11],
        best_lap=_f32(payload, 12),
        last_lap=_f32(payload, 16),
        current_time=_f32(payload, 20),
        current_sector1=_f32(payload, 48),
        current_sector2=_f32(payload, 52),
        current_sector3=_f32(payload, 56),
        fastest_sector1=_f32(payload, 60),
        fastest_sector2=_f32(payload, 64),
        fastest_sector3=_f32(payload, 68),
        pit_mode_schedule=payload[99],
        brake=payload[112],
        throttle=payload[113],
        steering=_s8(payload, 115),
        fuel_level=_f32(payload, 116),
        speed=_f32(payload, 120),
        rpm=_u16(payload, 124),
        max_rpm=_u16(payload, 126),
        gear_num_gears=payload[128],
        track_length=_f32(payload, 1360),
    )


def decode_strings(payload: bytes) -> dict[str, object]:
    """Decode the 1347-byte participant info strings packet (packet type 1)."""
    return {
        "build_version": _u16(payload, 0),
        "car_name": _cstr(payload, 3, 64),
        "car_class": _cstr(payload, 67, 64),
        "track_location": _cstr(payload, 131, 64),
        "track_variation": _cstr(payload, 195, 64),
        "driver_names": [n for n in (_cstr(payload, 259 + i * 64, 64) for i in range(16)) if n],
    }


def read_records(path: str) -> list[tuple[int, bytes]]:
    with open(path, "rb") as fh:
        data = fh.read()
    if data[:2] == b"\x1f\x8b":
        data = gzip.decompress(data)
    if data[:8] != MAGIC:
        raise ValueError("not a .pc2rec capture (bad magic)")
    records: list[tuple[int, bytes]] = []
    offset = 8
    while offset < len(data):
        if offset + RECORD_HEADER.size > len(data):
            raise ValueError("truncated record header")
        ts_ms, length = RECORD_HEADER.unpack_from(data, offset)
        offset += RECORD_HEADER.size
        payload = data[offset : offset + length]
        if len(payload) != length:
            raise ValueError("truncated record payload")
        offset += length
        records.append((ts_ms, payload))
    return records


def fmt_time(value: float) -> str:
    if value <= 0:
        return "-"
    minutes = int(value // 60)
    seconds = value - minutes * 60
    return f"{minutes}:{seconds:06.3f}" if minutes else f"{value:.3f}"


@dataclass
class LapRecord:
    lap_number: int
    start_ts_ms: int
    end_ts_ms: int
    time_s: float
    official_last_lap: float
    s1: float
    s2: float
    s3: float
    valid: bool
    invalidated_at_ms: int | None
    frames: int
    max_speed_kph: float
    min_speed_kph: float
    max_rpm: int
    gears_used: list[int]

    @property
    def sectors_sum(self) -> float:
        return self.s1 + self.s2 + self.s3


class SessionAnalyzer:
    """Turns a telemetry stream into a session summary and completed laps.

    Verified behavior of the PC2 PC1-compatible stream (see capture report):
      * sCurrentTime is -1 while timing has not started (out-lap / pit exit).
      * Running state comes from sGameSessionState: low nibble = game state
        (2 = INGAME_PLAYING), high nibble = session state (1 = PRACTICE).
      * Lap boundary = sCurrentTime collapses from a lap-sized value to ~0.
      * sLastLapTime / sBestLapTime update on the same frame as the boundary.
      * sRaceStateFlags bit 3 (0x08) = current lap invalidated (sticky).
        Bit 4 (0x10) is ABS activity and toggles rapidly; do not confuse it.
      * Active sector comes from sParticipantInfo.sSector & 0x07 (1-based).
        The current-sector timing fields freeze once the next sector begins,
        and the new lap initially carries the previous lap's stale S2/S3
        values, so only the active sector's field is sampled each frame.
    """

    def __init__(self) -> None:
        self.strings: dict[str, object] | None = None
        self.first_ts: int | None = None
        self.last_ts: int | None = None
        self.track_length = 0.0
        self.participant_count = 0
        self.build_version = 0

        self.on_track = False
        self.track_enter_ts: int | None = None
        self.track_exit_ts: int | None = None
        self.timed_start_ts: int | None = None

        self.laps: list[LapRecord] = []
        self.incomplete_laps: list[dict[str, object]] = []
        self.out_lap_ms = 0

        self._prev: Telemetry | None = None
        self._lap_active = False
        self._lap_start_ts: int | None = None
        self._lap_number = 0
        self._lap_frames = 0
        self._lap_invalid_seen = False
        self._lap_invalid_at: int | None = None
        self._lap_s1: float | None = None
        self._lap_s2: float | None = None
        self._lap_s3: float | None = None
        self._prov_s1: float | None = None
        self._prov_s2: float | None = None
        self._prov_s3: float | None = None
        self._max_speed = 0.0
        self._min_speed = float("inf")
        self._max_rpm = 0
        self._gears: set[int] = set()

        self._last_sequence: int | None = None
        self.sequence_repeats = 0
        self.sequence_gaps = 0
        self.lost_packets = 0

    # -- feeding --------------------------------------------------------
    def feed_strings(self, payload: bytes) -> None:
        # The game also sends strings packets with empty car/track fields
        # around menu transitions; keep the last non-empty values.
        new = decode_strings(payload)
        old = self.strings or {}
        merged = dict(old)
        for key, value in new.items():
            if value not in ("", [], None):
                merged[key] = value
        self.strings = merged

    def _begin_lap(self, t: Telemetry) -> None:
        p = t.viewed_participant
        self._lap_active = True
        self._lap_start_ts = t.ts_ms
        self._lap_number = p.current_lap if p is not None else 0
        self._lap_frames = 0
        self._lap_invalid_seen = False
        self._lap_invalid_at = None
        self._lap_s1 = None
        self._lap_s2 = None
        self._lap_s3 = None
        self._prov_s1 = None
        self._prov_s2 = None
        self._prov_s3 = None
        self._max_speed = 0.0
        self._min_speed = float("inf")
        self._max_rpm = 0
        self._gears = set()

    def _accumulate(self, t: Telemetry) -> None:
        p = t.viewed_participant
        self._lap_frames += 1
        self._max_speed = max(self._max_speed, t.speed_kph)
        self._min_speed = min(self._min_speed, t.speed_kph)
        self._max_rpm = max(self._max_rpm, t.rpm)
        gear = t.gear_num
        if gear >= 0:
            self._gears.add(gear)

        invalid = t.lap_invalidated or (p is not None and p.lap_invalidated)
        if invalid and not self._lap_invalid_seen:
            self._lap_invalid_at = t.ts_ms
        self._lap_invalid_seen = self._lap_invalid_seen or invalid

        # The game's current-sector timers keep counting one frame into the
        # next sector; the frozen (official) value shows up on the first frame
        # of the next sector. Sample S1 when sector 2 begins, S2 when sector 3
        # begins, and S3 at the lap boundary. Provisional values from the
        # running sector are kept as a fallback.
        sector = p.sector if p is not None else 0
        if sector == 1:
            if t.current_sector1 > 0:
                self._prov_s1 = t.current_sector1
        elif sector == 2:
            if self._lap_s1 is None:
                if t.current_sector1 > 0:
                    self._lap_s1 = t.current_sector1
                elif self._prov_s1 is not None:
                    self._lap_s1 = self._prov_s1
            if t.current_sector2 > 0:
                self._prov_s2 = t.current_sector2
        elif sector == 3:
            if self._lap_s2 is None:
                if t.current_sector2 > 0:
                    self._lap_s2 = t.current_sector2
                elif self._prov_s2 is not None:
                    self._lap_s2 = self._prov_s2
            if t.current_sector3 > 0:
                self._prov_s3 = t.current_sector3

    def _finish_lap(self, prev: Telemetry, t: Telemetry) -> None:
        official = t.last_lap if t.last_lap > 0 else prev.current_time
        s1 = self._lap_s1 if self._lap_s1 is not None else (self._prov_s1 or -1.0)
        s2 = self._lap_s2 if self._lap_s2 is not None else (self._prov_s2 or -1.0)
        s3_candidates = [v for v in (self._prov_s3, t.current_sector3) if v is not None and v > 0]
        s3 = max(s3_candidates) if s3_candidates else -1.0
        self.laps.append(
            LapRecord(
                lap_number=self._lap_number,
                start_ts_ms=self._lap_start_ts or t.ts_ms,
                end_ts_ms=t.ts_ms,
                time_s=official,
                official_last_lap=t.last_lap,
                s1=s1,
                s2=s2,
                s3=s3,
                valid=not self._lap_invalid_seen,
                invalidated_at_ms=self._lap_invalid_at,
                frames=self._lap_frames,
                max_speed_kph=self._max_speed,
                min_speed_kph=self._min_speed if self._min_speed != float("inf") else 0.0,
                max_rpm=self._max_rpm,
                gears_used=sorted(self._gears),
            )
        )
        self._lap_active = False

    def _abandon_lap(self, t: Telemetry, ts_ms: int) -> None:
        if not self._lap_active or self._prev is None:
            self._lap_active = False
            return
        self.incomplete_laps.append(
            {
                "lap_number": self._lap_number,
                "current_time": self._prev.current_time,
                "invalidated": self._lap_invalid_seen,
                "end_ts_ms": ts_ms,
            }
        )
        self._lap_active = False

    def feed_telemetry(self, t: Telemetry) -> None:
        ts_ms = t.ts_ms
        if self.first_ts is None:
            self.first_ts = ts_ms
        self.last_ts = ts_ms

        if self._last_sequence is not None:
            delta = (t.packet_sequence - self._last_sequence) % 64
            if delta == 0:
                self.sequence_repeats += 1
            elif delta != 1:
                self.sequence_gaps += 1
                self.lost_packets += delta - 1
        self._last_sequence = t.packet_sequence

        if t.build_version:
            self.build_version = t.build_version
        if t.track_length > 0:
            self.track_length = t.track_length
        if t.num_participants > 0:
            self.participant_count = t.num_participants

        playing = t.game_state == GAME_STATE_PLAYING and t.viewed_index >= 0 and t.num_participants > 0
        if playing and not self.on_track:
            self.on_track = True
            self.track_enter_ts = ts_ms
            self.on_track = True
            self._prev = None
        elif not playing and self.on_track:
            self.on_track = False
            self.track_exit_ts = ts_ms
            self._abandon_lap(t, ts_ms)
            self._prev = None
            return

        if not playing:
            self._prev = None
            return

        cur = t.current_time
        if cur <= 0:
            # Before the first start-line crossing: timing not started.
            if self._prev is None or self._prev.current_time <= 0:
                self._abandon_lap(t, ts_ms)
            if self.track_enter_ts is not None:
                self.out_lap_ms = ts_ms - self.track_enter_ts
            self._prev = t
            return

        if self.timed_start_ts is None:
            self.timed_start_ts = ts_ms

        # Lap boundary: current time collapsed from a lap-sized value to ~0.
        if (
            self._lap_active
            and self._prev is not None
            and self._prev.current_time > 3.0
            and cur < 2.0
            and cur < self._prev.current_time - 1.0
        ):
            self._finish_lap(self._prev, t)
            self._begin_lap(t)

        if not self._lap_active:
            self._begin_lap(t)

        self._accumulate(t)
        self._prev = t

    # -- reporting ------------------------------------------------------
    def report(self) -> str:
        lines: list[str] = []
        strs = self.strings or {}
        first = self.first_ts or 0
        last = self.last_ts or 0
        duration = (last - first) / 1000.0
        lines.append("== Session ==")
        lines.append(f"duration: {duration:.1f} s ({int(duration // 60)}:{duration % 60:05.2f})")
        if strs:
            lines.append(f"car: {strs.get('car_name')} ({strs.get('car_class')})")
            lines.append(
                f"track: {strs.get('track_location')} - {strs.get('track_variation')}  length: {self.track_length:.0f} m"
            )
            lines.append(f"driver(s): {', '.join(strs.get('driver_names') or [])}")
        lines.append(f"build: {self.build_version}, participants: {self.participant_count}")
        lines.append(
            f"packet sequence: repeats={self.sequence_repeats}, gaps={self.sequence_gaps}, lost~{self.lost_packets}"
        )
        if self.track_enter_ts is not None:
            enter = (self.track_enter_ts - first) / 1000
            exit_s = f"{(self.track_exit_ts - first) / 1000:.2f}" if self.track_exit_ts is not None else "end"
            lines.append(f"on track: {enter:.2f} s -> {exit_s} s")
        if self.timed_start_ts is not None:
            lines.append(
                f"timing started at: {(self.timed_start_ts - first) / 1000:.2f} s "
                f"(after {self.out_lap_ms / 1000:.1f} s untimed)"
            )
        lines.append("")
        lines.append("== Completed laps ==")
        if not self.laps:
            lines.append("none")
        for lap in self.laps:
            flag = "VALID" if lap.valid else "INVALID"
            lines.append(
                f"lap {lap.lap_number}: {fmt_time(lap.time_s)} "
                f"(lastLapTime={lap.official_last_lap:.3f}s) [{flag}]"
            )
            lines.append(
                f"        S1 {lap.s1:.3f} | S2 {lap.s2:.3f} | S3 {lap.s3:.3f} | sum {lap.sectors_sum:.3f}"
            )
            extra = ""
            if lap.invalidated_at_ms is not None:
                extra = f", invalidated at +{(lap.invalidated_at_ms - lap.start_ts_ms) / 1000:.2f} s"
            lines.append(
                f"        frames {lap.frames}, vmax {lap.max_speed_kph:.1f} km/h, "
                f"vmin {lap.min_speed_kph:.1f} km/h, max rpm {lap.max_rpm}, gears {lap.gears_used}{extra}"
            )
        for inc in self.incomplete_laps:
            lines.append(
                f"incomplete lap {inc['lap_number']}: discarded at {inc['current_time']:.3f} s "
                f"(invalidated={inc['invalidated']})"
            )
        valid = [lap for lap in self.laps if lap.valid]
        if valid:
            best = min(valid, key=lambda lap: lap.time_s)
            lines.append(f"best valid lap: {fmt_time(best.time_s)}")
        return "\n".join(lines)


def analyze(path: str) -> int:
    records = read_records(path)
    if not records:
        print("empty capture")
        return 1

    counts: dict[tuple[int, int, int], int] = {}
    for _ts, payload in records:
        if len(payload) == PC1_TELEMETRY_SIZE:
            key = (0, len(payload), payload[2] & 0x03)
        elif len(payload) == PC1_STRINGS_SIZE:
            key = (1, len(payload), payload[2] & 0x03)
        elif len(payload) == PC1_STRINGS_ADDITIONAL_SIZE:
            key = (2, len(payload), payload[2] & 0x03)
        else:
            key = (9, len(payload), 0)
        counts[key] = counts.get(key, 0) + 1

    duration = (records[-1][0] - records[0][0]) / 1000.0
    print("== Packets ==")
    print(
        f"file: {path}, records: {len(records)}, duration: {duration:.1f} s, "
        f"average: {len(records) / max(duration, 1e-6):.1f}/s"
    )
    labels = {0: "PC1 telemetry", 1: "PC1 strings  ", 2: "PC1 strings+ "}
    for (fmt, size, ptype), count in sorted(counts.items(), key=lambda kv: (-kv[1], kv[0])):
        if fmt == 9:
            print(f"  unhandled size {size:>5} B  x{count}")
        else:
            print(f"  {labels.get(fmt, 'PC1 ?')} {size:>5} B  type {ptype}  x{count}")
    print()

    analyzer = SessionAnalyzer()
    for ts_ms, payload in records:
        if len(payload) == PC1_TELEMETRY_SIZE:
            analyzer.feed_telemetry(decode_telemetry(payload, ts_ms))
        elif len(payload) == PC1_STRINGS_SIZE:
            analyzer.feed_strings(payload)
    print(analyzer.report())
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Analyze a .pc2rec capture (PC2 'Project CARS 1' compatible format).")
    parser.add_argument("capture", help="path to .pc2rec or .pc2rec.gz")
    args = parser.parse_args(argv)
    try:
        return analyze(args.capture)
    except (OSError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
