import Foundation
import SwiftData
import TelemetryCore
import UIKit

@MainActor
final class LiveViewModel: ObservableObject {
    enum Status: Equatable {
        case stopped
        case listening
        case failed(String)
    }

    @Published private(set) var status: Status = .stopped
    @Published private(set) var live: LiveSnapshot?
    @Published private(set) var sessionLaps: [Lap] = []
    @Published private(set) var metadata = SessionMetadata()
    @Published private(set) var diagnostics = ReceiverDiagnostics()
    @Published private(set) var isSessionActive = false
    @Published private(set) var persistenceError: String?

    var isListening: Bool { status == .listening }

    /// Best valid lap of the current session.
    var sessionBest: Lap? {
        sessionLaps.filter(\.isValid).min { $0.time < $1.time }
    }

    /// True while listening but the stream has been silent for a while.
    var isStale: Bool {
        guard isListening, let seconds = diagnostics.secondsSinceLastPacket else { return false }
        return seconds > 3
    }

    private let receiver = TelemetryReceiver()
    private let pipeline = TelemetryPipeline()
    private var context: ModelContext?
    private var session: SessionRecord?

    init() {
        receiver.onPacket = { [weak self] data, source in
            self?.pipeline.consume(data, source: source)
        }
        pipeline.onOutput = { [weak self] output in
            Task { @MainActor in
                self?.apply(output)
            }
        }
    }

    func attach(_ context: ModelContext) {
        self.context = context
    }

    #if DEBUG
    /// Simulator-only snapshot so dashboards can be previewed without the game.
    func applyDebugPreviewIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-previewDash") else { return }
        status = .listening
        live = .preview
        metadata.trackLocation = "Sakitto"
        metadata.trackVariation = "Grand Prix"
        metadata.carName = "Porsche 911 Carrera S (992)"
        metadata.carClassName = "Road B"
        diagnostics.telemetryPackets = 1
        diagnostics.packetsPerSecond = 30
        isSessionActive = true
    }
    #endif

    func start() {
        guard status != .listening else { return }
        do {
            try receiver.start()
            pipeline.start()
            status = .listening
            // A practice session runs for many minutes; keep the screen on.
            UIApplication.shared.isIdleTimerDisabled = true
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func stop() {
        guard status == .listening else { return }
        receiver.stop()
        pipeline.stop()
        status = .stopped
        live = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func apply(_ output: TelemetryPipeline.Output) {
        // The last output of a stopped pipeline still carries the old snapshot.
        if status == .listening {
            live = output.live
        }
        metadata = output.metadata
        diagnostics = output.diagnostics
        isSessionActive = output.isSessionActive
        for event in output.events {
            handle(event)
        }
        syncSessionMetadata(output.metadata)
    }

    // MARK: Persistence

    private func handle(_ event: PipelineEvent) {
        switch event {
        case .sessionStarted:
            sessionLaps = []
            session = makeSession()
        case .sessionEnded:
            session?.endedAt = Date()
            session = nil
            save()
        case .lapCompleted(let lap, let trace):
            sessionLaps.append(lap)
            guard let session else { return }
            let record = LapRecord(lap: lap, trace: trace)
            record.session = session
            context?.insert(record)
            save()
        }
    }

    private func makeSession() -> SessionRecord? {
        guard let context else { return nil }
        let record = SessionRecord(startedAt: Date(), sourceAddress: diagnostics.sourceAddress ?? "")
        context.insert(record)
        save()
        return record
    }

    /// Strings packets arrive every ~10 s and may fill in track and car after
    /// the session already started.
    private func syncSessionMetadata(_ metadata: SessionMetadata) {
        guard let session else { return }
        var changed = false
        func update(_ keyPath: ReferenceWritableKeyPath<SessionRecord, String>, _ value: String?) {
            guard let value, !value.isEmpty, session[keyPath: keyPath] != value else { return }
            session[keyPath: keyPath] = value
            changed = true
        }
        update(\.trackLocation, metadata.trackLocation)
        update(\.trackVariation, metadata.trackVariation)
        update(\.carName, metadata.carName)
        update(\.carClassName, metadata.carClassName)
        update(\.driverName, metadata.driverNames.first)
        if let length = metadata.trackLengthMeters, length > 0, session.trackLengthMeters != Double(length) {
            session.trackLengthMeters = Double(length)
            changed = true
        }
        if let build = metadata.buildVersion, build > 0, session.buildVersion != Int(build) {
            session.buildVersion = Int(build)
            changed = true
        }
        if changed {
            save()
        }
    }

    private func save() {
        do {
            try context?.save()
            persistenceError = nil
        } catch {
            persistenceError = error.localizedDescription
        }
    }
}
