import Foundation

/// Aggregate result of replaying a capture file through the decoder and tracker.
public struct ReplayResult: Sendable {
    public let recordCount: Int
    public let durationMs: Int
    public let telemetryCount: Int
    public let stringsCount: Int
    public let additionalStringsCount: Int
    /// Unsupported payloads keyed by byte length.
    public let unsupportedPacketCounts: [Int: Int]
    public let tracker: LapTracker

    public var unsupportedTotal: Int {
        unsupportedPacketCounts.values.reduce(0, +)
    }
}

/// Decodes every record of a capture in order and feeds telemetry and strings
/// packets into a `LapTracker`.
public func replay(_ capture: CaptureFile, decoder: PacketDecoder = PacketDecoder()) -> ReplayResult {
    var tracker = LapTracker()
    var telemetryCount = 0
    var stringsCount = 0
    var additionalStringsCount = 0
    var unsupported: [Int: Int] = [:]

    for record in capture.records {
        switch decoder.decode(record.payload) {
        case .telemetry(let packet):
            telemetryCount += 1
            tracker.consume(telemetry: packet, timestampMs: record.timestampMs)
        case .participantStrings(let packet):
            stringsCount += 1
            tracker.consume(strings: packet)
        case .additionalParticipantStrings:
            additionalStringsCount += 1
        case .unsupported(let size):
            unsupported[size, default: 0] += 1
        }
    }

    return ReplayResult(
        recordCount: capture.records.count,
        durationMs: capture.durationMs,
        telemetryCount: telemetryCount,
        stringsCount: stringsCount,
        additionalStringsCount: additionalStringsCount,
        unsupportedPacketCounts: unsupported,
        tracker: tracker
    )
}

public extension ReplayResult {
    /// Human-readable summary in the same layout as `tools/pc2_analyze.py`.
    func formattedReport(fileName: String? = nil) -> String {
        var lines: [String] = []
        lines.append("== Packets ==")
        let durationSeconds = Double(durationMs) / 1000.0
        let average = durationSeconds > 0 ? Double(recordCount) / durationSeconds : 0
        let prefix = fileName.map { "file: \($0), " } ?? ""
        lines.append(
            prefix + String(
                format: "records: %d, duration: %.1f s, average: %.1f/s",
                recordCount, durationSeconds, average
            )
        )
        lines.append(String(format: "  PC1 telemetry  %5d B  type 0  x%d", PacketDecoder.telemetryPacketSize, telemetryCount))
        lines.append(String(format: "  PC1 strings    %5d B  type 1  x%d", PacketDecoder.participantStringsPacketSize, stringsCount))
        if additionalStringsCount > 0 {
            lines.append(
                String(
                    format: "  PC1 strings+   %5d B  type 2  x%d",
                    PacketDecoder.additionalParticipantStringsPacketSize, additionalStringsCount
                )
            )
        }
        for (size, count) in unsupportedPacketCounts.sorted(by: { $0.key < $1.key }) {
            lines.append(String(format: "  unsupported    %5d B  x%d", size, count))
        }

        let meta = tracker.metadata
        lines.append("")
        lines.append("== Session ==")
        if let car = meta.carName {
            lines.append("car: \(car) (\(meta.carClassName ?? ""))")
        }
        if let track = meta.trackLocation {
            let length = meta.trackLengthMeters.map { String(format: "%.0f m", $0) } ?? "-"
            lines.append("track: \(track) - \(meta.trackVariation ?? "")  length: \(length)")
        }
        if !meta.driverNames.isEmpty {
            lines.append("driver(s): \(meta.driverNames.joined(separator: ", "))")
        }
        if let build = meta.buildVersion {
            lines.append("build: \(build), participants: \(meta.participantCount ?? 0)")
        }
        lines.append(
            "packet sequence: repeats=\(tracker.sequenceRepeats), gaps=\(tracker.sequenceGaps), lost~\(tracker.estimatedLostPackets)"
        )
        if let enter = tracker.trackEnterTimestampMs {
            let exitText = tracker.trackExitTimestampMs.map { String(format: "%.2f", Double($0) / 1000) } ?? "end"
            lines.append(String(format: "on track: %.2f s -> ", Double(enter) / 1000) + exitText + " s")
        }
        if let started = tracker.timingStartedTimestampMs {
            let outLap = Double(tracker.outLapDurationMs ?? 0) / 1000
            lines.append(
                String(
                    format: "timing started at: %.2f s (after %.1f s untimed)",
                    Double(started) / 1000, outLap
                )
            )
        }

        lines.append("")
        lines.append("== Completed laps ==")
        if tracker.laps.isEmpty {
            lines.append("none")
        }
        for lap in tracker.laps {
            let flag = lap.isValid ? "VALID" : "INVALID"
            let timeText = Self.formatTime(lap.time)
            lines.append(
                "lap \(lap.lapNumber): \(timeText) (" + String(format: "lastLapTime=%.3fs", lap.time) + ") [\(flag)]"
            )
            if let s1 = lap.sector1, let s2 = lap.sector2, let s3 = lap.sector3 {
                lines.append(
                    String(
                        format: "        S1 %.3f | S2 %.3f | S3 %.3f | sum %.3f",
                        s1, s2, s3, (lap.sectorsSum ?? 0)
                    )
                )
            }
            var extra = ""
            if let invalidAt = lap.invalidatedAtMs {
                extra = String(
                    format: ", invalidated at +%.2f s",
                    Double(Int(invalidAt) - Int(lap.startTimestampMs)) / 1000
                )
            }
            lines.append(
                String(
                    format: "        frames %d, vmax %.1f km/h, vmin %.1f km/h, max rpm %d, gears ",
                    lap.frameCount,
                    lap.maxSpeedMS * 3.6,
                    lap.minSpeedMS * 3.6,
                    Int(lap.maxRpm)
                ) + "\(lap.gearsUsed)" + extra
            )
        }
        for incomplete in tracker.incompleteLaps {
            lines.append(
                String(
                    format: "incomplete lap %d: discarded at %.3f s (invalidated=",
                    incomplete.lapNumber,
                    incomplete.elapsedTime
                ) + (incomplete.wasInvalidated ? "true" : "false") + ")"
            )
        }
        if let best = tracker.laps.filter({ $0.isValid }).min(by: { $0.time < $1.time }) {
            lines.append("best valid lap: \(Self.formatTime(best.time))")
        }
        return lines.joined(separator: "\n")
    }

    private static func formatTime(_ value: TimeInterval) -> String {
        guard value > 0 else { return "-" }
        let minutes = Int(value / 60)
        let seconds = value - Double(minutes * 60)
        return minutes > 0
            ? String(format: "%d:%06.3f", minutes, seconds)
            : String(format: "%.3f", value)
    }
}
