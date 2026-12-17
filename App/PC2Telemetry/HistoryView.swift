import Charts
import SwiftData
import SwiftUI

struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \SessionRecord.startedAt, order: .reverse) private var sessions: [SessionRecord]

    var body: some View {
        NavigationStack {
            List {
                if sessions.isEmpty {
                    ContentUnavailableView(
                        "还没有记录",
                        systemImage: "flag.checkered",
                        description: Text("在「实时」页开始监听并跑完一圈后，圈速会保存到这里。")
                    )
                }
                ForEach(sessions) { session in
                    NavigationLink {
                        SessionDetailView(session: session)
                    } label: {
                        SessionRow(session: session)
                    }
                }
                .onDelete(perform: delete)
            }
            .navigationTitle("历史")
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            let session = sessions[index]
            // Delete the laps explicitly: the cascade rule on the relationship
            // does not remove them on their own.
            for lap in session.laps {
                context.delete(lap)
            }
            context.delete(session)
        }
        try? context.save()
    }
}

private struct SessionRow: View {
    let session: SessionRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.trackTitle)
                .font(.headline)
            Text(session.carTitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack {
                Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                Spacer()
                Text("\(session.laps.count) 圈")
                if let best = session.bestLap {
                    Text(LapFormatter.time(best.timeSeconds))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

struct SessionDetailView: View {
    let session: SessionRecord

    private var laps: [LapRecord] {
        session.laps.sorted { $0.lapNumber < $1.lapNumber }
    }

    private var bestID: PersistentIdentifier? {
        session.bestLap?.persistentModelID
    }

    var body: some View {
        List {
            Section("场次") {
                LabeledContent("赛道", value: session.trackTitle)
                LabeledContent("车型", value: session.carTitle)
                if !session.driverName.isEmpty {
                    LabeledContent("车手", value: session.driverName)
                }
                if session.trackLengthMeters > 0 {
                    LabeledContent("赛道长度", value: String(format: "%.0f m", session.trackLengthMeters))
                }
                LabeledContent("开始", value: session.startedAt.formatted(date: .abbreviated, time: .shortened))
                if let endedAt = session.endedAt {
                    LabeledContent("结束", value: endedAt.formatted(date: .abbreviated, time: .shortened))
                }
                if !session.sourceAddress.isEmpty {
                    LabeledContent("来源", value: session.sourceAddress)
                }
            }

            Section("圈速") {
                if laps.isEmpty {
                    Text("这一场没有完成的圈")
                        .foregroundStyle(.secondary)
                }
                ForEach(laps) { lap in
                    NavigationLink {
                        LapDetailView(lap: lap, candidates: laps)
                    } label: {
                        LapRow(lap: lap, isBest: lap.persistentModelID == bestID)
                    }
                }
            }
        }
        .navigationTitle(session.trackTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LapRow: View {
    let lap: LapRecord
    let isBest: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("第 \(lap.lapNumber) 圈")
                if isBest {
                    Image(systemName: "trophy.fill")
                        .foregroundStyle(.yellow)
                }
                Spacer()
                Text(LapFormatter.time(lap.timeSeconds))
                    .monospacedDigit()
            }
            Text(lap.sectorText)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if !lap.isValid {
                Text("无效圈")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }
}

struct LapDetailView: View {
    let lap: LapRecord
    let candidates: [LapRecord]

    @State private var compareID: PersistentIdentifier?

    private var compareLap: LapRecord? {
        candidates.first { $0.persistentModelID == compareID }
    }

    private var otherLaps: [LapRecord] {
        candidates.filter { $0.persistentModelID != lap.persistentModelID }
    }

    var body: some View {
        List {
            Section("圈速") {
                LabeledContent("圈时", value: LapFormatter.time(lap.timeSeconds))
                    .monospacedDigit()
                LabeledContent("分段", value: lap.sectorText)
                LabeledContent("最高速", value: String(format: "%.1f km/h", lap.maxSpeedMS * 3.6))
                LabeledContent("最高转速", value: "\(lap.maxRpm)")
                LabeledContent("有效", value: lap.isValid ? "是" : "否")
            }

            if !otherLaps.isEmpty {
                Section("对比") {
                    Picker("对比圈", selection: $compareID) {
                        Text("不对比").tag(PersistentIdentifier?.none)
                        ForEach(otherLaps) { candidate in
                            Text("第 \(candidate.lapNumber) 圈 · \(LapFormatter.time(candidate.timeSeconds))")
                                .tag(Optional(candidate.persistentModelID))
                        }
                    }
                }
            }

            if let trace = lap.trace, trace.count > 1 {
                Section("速度 (km/h)") {
                    chart { Double($0.speedKPH) }
                }
                Section("转速") {
                    chart { Double($0.rpm) }
                }
                Section("油门 / 刹车") {
                    chart { Double($0.throttle) }
                    chart { Double($0.brake) }
                }
                Section("挡位") {
                    chart(stepped: true) { Double($0.gear) }
                }
                Section("方向盘") {
                    chart { $0.steering }
                }
            } else {
                Section {
                    Text("这一圈没有保存曲线数据")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("第 \(lap.lapNumber) 圈")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func chart(stepped: Bool = false, value: @escaping (TracePoint) -> Double) -> some View {
        Chart {
            ForEach(series(value)) { item in
                ForEach(item.points) { point in
                    LineMark(
                        x: .value("距离 (m)", point.distance),
                        y: .value("数值", value(point))
                    )
                    .foregroundStyle(by: .value("圈", item.label))
                    .interpolationMethod(stepped ? .stepEnd : .monotone)
                }
            }
        }
        .frame(height: 180)
    }

    private func series(_ value: (TracePoint) -> Double) -> [TraceSeries] {
        var result: [TraceSeries] = []
        if let trace = lap.trace, trace.count > 1 {
            result.append(TraceSeries(id: "main", label: "第 \(lap.lapNumber) 圈", points: trace.points))
        }
        if let compareLap, let trace = compareLap.trace, trace.count > 1 {
            result.append(TraceSeries(id: "compare", label: "第 \(compareLap.lapNumber) 圈", points: trace.points))
        }
        return result
    }
}

private struct TraceSeries: Identifiable {
    let id: String
    let label: String
    let points: [TracePoint]
}
