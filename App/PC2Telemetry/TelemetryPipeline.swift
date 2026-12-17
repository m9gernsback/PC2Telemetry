import Foundation
import TelemetryCore

/// Values shown on the live page, taken from the latest telemetry packet.
struct LiveSnapshot: Equatable, Sendable {
    var speedKPH: Float = 0
    var gear: Int = 0
    var rpm: UInt16 = 0
    var maxRpm: UInt16 = 0
    var throttle: Float = 0
    var brake: Float = 0
    var currentTime: TimeInterval?
    var lastLapTime: TimeInterval?
    var bestLapTime: TimeInterval?
    var lapNumber: Int = 0
    var sector: Int = 0
    var isLapInvalidated = false
    var isOnTrack = false

    init() {}

    init(packet: TelemetryPacket) {
        speedKPH = packet.speedKPH
        gear = packet.gear
        rpm = packet.rpm
        maxRpm = packet.maxRpm
        throttle = packet.throttle
        brake = packet.brake
        currentTime = packet.currentTime
        lastLapTime = packet.lastLapTime
        bestLapTime = packet.bestLapTime
        let participant = packet.viewedParticipant
        lapNumber = participant?.currentLap ?? 0
        sector = participant?.currentSector ?? 0
        isLapInvalidated = packet.isLapInvalidated || (participant?.isLapInvalidated ?? false)
        isOnTrack = packet.gameState == .inGamePlaying && packet.viewedParticipantIndex >= 0
    }
}

struct ReceiverDiagnostics: Equatable, Sendable {
    var telemetryPackets = 0
    var stringsPackets = 0
    var unsupportedPackets = 0
    var unsupportedSizes: [Int] = []
    var sequenceRepeats = 0
    var sequenceGaps = 0
    var estimatedLostPackets = 0
    var packetsPerSecond = 0.0
    var sourceAddress: String?
    var secondsSinceLastPacket: Double?
    /// Share of lost packets among telemetry packets, 0...1.
    var lossRate: Double {
        let total = telemetryPackets + estimatedLostPackets
        guard total > 0 else { return 0 }
        return Double(estimatedLostPackets) / Double(total)
    }
    /// True when only PC2 native-protocol packets arrived: the game is not in
    /// "Project CARS 1" compatible mode.
    var looksLikeNativeProtocol: Bool {
        telemetryPackets == 0 && !unsupportedSizes.isEmpty
            && unsupportedSizes.allSatisfy(TelemetryPipeline.nativeProtocolSizes.contains)
    }
}

enum PipelineEvent: Sendable {
    case sessionStarted
    case sessionEnded
    case lapCompleted(Lap, LapTrace?)
}

/// Decodes datagrams, feeds LapTracker, buffers the current lap's samples and
/// reports session boundaries. All state is confined to `queue`.
final class TelemetryPipeline {
    struct Output: Sendable {
        var live: LiveSnapshot?
        var metadata: SessionMetadata
        var diagnostics: ReceiverDiagnostics
        var isSessionActive: Bool
        var events: [PipelineEvent]
    }

    /// Live values refresh at 10 Hz; lap and session events are emitted at once.
    private static let emitIntervalNs: UInt64 = 100_000_000
    /// No packet for this long ends the session.
    private static let silenceTimeoutSeconds: Double = 10
    /// Documented PC2 native-protocol packet sizes (see tools/pc2_capture.py).
    static let nativeProtocolSizes: Set<Int> = [24, 308, 556, 559, 1040, 1059, 1063, 1136, 1164, 1452]

    private struct TraceSample {
        let lapTime: TimeInterval
        let distance: Double
        let speedKPH: Double
        let rpm: Double
        let throttle: Double
        let brake: Double
        let steering: Double
        let gear: Int
    }

    private let queue = DispatchQueue(label: "pc2telemetry.pipeline", qos: .userInitiated)
    private let decoder = PacketDecoder()
    private var tracker = LapTracker()
    private var live: LiveSnapshot?
    private var samples: [TraceSample] = []
    private var unsupportedSizes: Set<Int> = []
    private var unsupportedPackets = 0
    private var windowStartNs = DispatchTime.now().uptimeNanoseconds
    private var windowPackets = 0
    private var packetsPerSecond = 0.0
    private var lastEmitNs = DispatchTime.now().uptimeNanoseconds
    private var lastPacketNs: UInt64?
    private var sourceAddress: String?
    private var sessionActive = false
    private var sessionKey: String?
    private var timer: DispatchSourceTimer?

    /// Called on the pipeline queue.
    var onOutput: ((Output) -> Void)?

    func start() {
        queue.async { [weak self] in
            guard let self, self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in
                self?.checkSilence()
            }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.timer?.cancel()
            self.timer = nil
            var events: [PipelineEvent] = []
            if self.sessionActive {
                self.sessionActive = false
                events.append(.sessionEnded)
            }
            if !events.isEmpty {
                self.emit(events: events)
            }
            self.tracker = LapTracker()
            self.live = nil
            self.samples.removeAll()
            self.unsupportedSizes.removeAll()
            self.unsupportedPackets = 0
            self.windowPackets = 0
            self.windowStartNs = DispatchTime.now().uptimeNanoseconds
            self.lastPacketNs = nil
            self.sessionKey = nil
        }
    }

    func consume(_ data: Data, source: String) {
        queue.async { [weak self] in
            self?.process(data, source: source)
        }
    }

    // MARK: Packet handling

    private func process(_ data: Data, source: String) {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        lastPacketNs = nowNs
        sourceAddress = source
        var events: [PipelineEvent] = []

        switch decoder.decode(data) {
        case .telemetry(let packet):
            let lapsBefore = tracker.laps.count
            let incompleteBefore = tracker.incompleteLaps.count
            tracker.consume(telemetry: packet, timestampMs: UInt32(truncatingIfNeeded: nowNs / 1_000_000))
            live = LiveSnapshot(packet: packet)

            if tracker.incompleteLaps.count > incompleteBefore {
                samples.removeAll(keepingCapacity: true)
            }
            if tracker.laps.count > lapsBefore, let lap = tracker.laps.last {
                events.append(.lapCompleted(lap, Self.makeTrace(from: samples)))
                samples.removeAll(keepingCapacity: true)
            }

            if tracker.isOnTrack, !sessionActive {
                sessionActive = true
                sessionKey = currentSessionKey
                events.append(.sessionStarted)
            } else if tracker.isOnTrack, sessionActive, let key = currentSessionKey {
                if sessionKey == nil {
                    // Strings packets arrive every ~10 s: adopt the identity once
                    // it is known instead of splitting the session.
                    sessionKey = key
                } else if key != sessionKey {
                    // Track or car changed: close the old session and open a new one.
                    events.append(.sessionEnded)
                    events.append(.sessionStarted)
                    sessionKey = key
                }
            }

            if tracker.isOnTrack, let lapTime = packet.currentTime, lapTime > 0 {
                let participant = packet.viewedParticipant
                samples.append(
                    TraceSample(
                        lapTime: lapTime,
                        distance: Double(participant?.currentLapDistance ?? 0),
                        speedKPH: Double(packet.speedKPH),
                        rpm: Double(packet.rpm),
                        throttle: Double(packet.throttle),
                        brake: Double(packet.brake),
                        steering: Double(packet.steering),
                        gear: packet.gear
                    )
                )
            } else if !tracker.isOnTrack {
                samples.removeAll(keepingCapacity: true)
            }

        case .participantStrings(let packet):
            tracker.consume(strings: packet)

        case .additionalParticipantStrings:
            break

        case .unsupported(let size):
            unsupportedPackets += 1
            unsupportedSizes.insert(size)
        }

        windowPackets += 1
        let windowNs = nowNs - windowStartNs
        if windowNs >= 1_000_000_000 {
            packetsPerSecond = Double(windowPackets) * 1_000_000_000 / Double(windowNs)
            windowPackets = 0
            windowStartNs = nowNs
        }

        let hasEvents = !events.isEmpty
        guard hasEvents || nowNs - lastEmitNs >= Self.emitIntervalNs else { return }
        emit(events: events)
    }

    private func checkSilence() {
        guard let lastPacketNs else { return }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let silentSeconds = Double(nowNs - lastPacketNs) / 1_000_000_000
        var events: [PipelineEvent] = []
        if sessionActive, silentSeconds > Self.silenceTimeoutSeconds {
            sessionActive = false
            sessionKey = nil
            samples.removeAll(keepingCapacity: true)
            events.append(.sessionEnded)
        }
        // Keep refreshing so the UI can show how long the stream has been silent.
        emit(events: events)
    }

    private func emit(events: [PipelineEvent]) {
        lastEmitNs = DispatchTime.now().uptimeNanoseconds
        let nowNs = lastEmitNs
        onOutput?(
            Output(
                live: live,
                metadata: tracker.metadata,
                diagnostics: ReceiverDiagnostics(
                    telemetryPackets: tracker.telemetryPacketCount,
                    stringsPackets: tracker.stringsPacketCount,
                    unsupportedPackets: unsupportedPackets,
                    unsupportedSizes: unsupportedSizes.sorted(),
                    sequenceRepeats: tracker.sequenceRepeats,
                    sequenceGaps: tracker.sequenceGaps,
                    estimatedLostPackets: tracker.estimatedLostPackets,
                    packetsPerSecond: packetsPerSecond,
                    sourceAddress: sourceAddress,
                    secondsSinceLastPacket: lastPacketNs.map { Double(nowNs - $0) / 1_000_000_000 }
                ),
                isSessionActive: sessionActive,
                events: events
            )
        )
    }

    private var currentSessionKey: String? {
        let metadata = tracker.metadata
        guard let track = metadata.trackLocation, !track.isEmpty else { return nil }
        return "\(track)|\(metadata.trackVariation ?? "")|\(metadata.carName ?? "")"
    }

    // MARK: Downsampling

    /// Averages the 60 Hz samples into 100 ms buckets (~10 Hz).
    private static func makeTrace(from samples: [TraceSample]) -> LapTrace? {
        guard samples.count >= 2 else { return nil }
        let bucketSeconds = 0.1

        var trace = LapTrace()
        var bucket = Int(samples[0].lapTime / bucketSeconds)
        var count = 0.0
        var distance = 0.0
        var speed = 0.0
        var rpm = 0.0
        var throttle = 0.0
        var brake = 0.0
        var steering = 0.0
        var gear = 0

        func flush() {
            guard count > 0 else { return }
            trace.distance.append(distance)
            trace.speed.append(speed / count)
            trace.rpm.append(rpm / count)
            trace.throttle.append(throttle / count)
            trace.brake.append(brake / count)
            trace.steering.append(steering / count)
            trace.gear.append(gear)
        }

        for sample in samples {
            let index = Int(sample.lapTime / bucketSeconds)
            if index != bucket {
                flush()
                bucket = index
                count = 0
                speed = 0
                rpm = 0
                throttle = 0
                brake = 0
                steering = 0
            }
            count += 1
            distance = sample.distance
            speed += sample.speedKPH
            rpm += sample.rpm
            throttle += sample.throttle
            brake += sample.brake
            steering += sample.steering
            gear = sample.gear
        }
        flush()

        return trace.count >= 2 ? trace : nil
    }
}
