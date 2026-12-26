import Charts
import SwiftData
import SwiftUI

struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \SessionRecord.startedAt, order: .reverse) private var sessions: [SessionRecord]

    @State private var filter = HistoryFilter()
    @State private var mode: HistoryBrowseMode = .sessions
    @State private var lapSort: HistoryLapSort = .fastest
    @State private var compareMode = false
    @State private var selectedLapIDs: [PersistentIdentifier] = []
    @State private var comparison: LapComparison?

    private var trackOptions: [HistoryTrackOption] {
        HistoryQuery.tracks(in: sessions)
    }

    private var carOptions: [HistoryCarOption] {
        HistoryQuery.cars(in: sessions, trackKey: filter.trackKey)
    }

    private var filteredSessions: [SessionRecord] {
        HistoryQuery.sessions(sessions, matching: filter)
    }

    private var filteredLaps: [HistoryLapItem] {
        HistoryQuery.laps(in: sessions, matching: filter, sort: lapSort)
    }

    private var personalBest: HistoryLapItem? {
        HistoryQuery.personalBest(in: filteredLaps)
    }

    var body: some View {
        NavigationStack {
            List {
                if sessions.isEmpty {
                    ContentUnavailableView(
                        "还没有记录",
                        systemImage: "flag.checkered",
                        description: Text("在「实时」页开始监听并跑完一圈后，圈速会保存到这里。")
                    )
                } else {
                    filterSection
                    summarySection
                    if mode == .sessions {
                        sessionSection
                    } else {
                        lapSection
                    }
                }
            }
            .navigationTitle("历史")
            .toolbar { toolbarContent }
            .navigationDestination(item: $comparison) { pair in
                LapDetailView(
                    lap: pair.base,
                    candidates: pair.candidates,
                    initialCompareID: pair.otherID
                )
            }
            .onChange(of: filter.trackKey) { _, _ in
                if let carKey = filter.carKey, !carOptions.contains(where: { $0.key == carKey }) {
                    filter.carKey = nil
                }
                exitCompareMode()
            }
            .onChange(of: filter.carKey) { _, _ in
                exitCompareMode()
            }
            .onChange(of: mode) { _, newMode in
                if newMode != .laps {
                    exitCompareMode()
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if !sessions.isEmpty {
            ToolbarItem(placement: .topBarLeading) {
                if mode == .laps {
                    Button(compareMode ? "完成" : "对比") {
                        if compareMode {
                            exitCompareMode()
                        } else {
                            compareMode = true
                            selectedLapIDs = []
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if filter.isActive {
                    Button("清除筛选") {
                        filter = HistoryFilter()
                    }
                }
            }
        }
    }

    private var filterSection: some View {
        Section {
            Picker("浏览", selection: $mode) {
                ForEach(HistoryBrowseMode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)

            Picker("赛道", selection: $filter.trackKey) {
                Text("全部赛道").tag(String?.none)
                ForEach(trackOptions) { option in
                    Text(option.title).tag(Optional(option.key))
                }
            }

            Picker("车型", selection: $filter.carKey) {
                Text("全部车型").tag(String?.none)
                ForEach(carOptions) { option in
                    Text(option.title).tag(Optional(option.key))
                }
            }

            Toggle("仅有效圈", isOn: $filter.validOnly)

            if mode == .laps {
                Picker("排序", selection: $lapSort) {
                    ForEach(HistoryLapSort.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var summarySection: some View {
        Section("当前范围") {
            LabeledContent("场次", value: "\(filteredSessions.count)")
            LabeledContent("圈数", value: "\(filteredLaps.count)")
            if filter.trackKey != nil, let best = personalBest {
                LabeledContent("最佳圈") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(LapFormatter.time(best.lap.timeSeconds))
                            .monospacedDigit()
                        Text("\(best.session.trackTitle) · \(best.session.carTitle)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if filter.trackKey == nil {
                LabeledContent("最佳圈", value: "选择赛道后显示")
            } else {
                LabeledContent("最佳圈", value: "—")
            }
        }
    }

    @ViewBuilder
    private var sessionSection: some View {
        Section("场次") {
            if filteredSessions.isEmpty {
                Text("没有符合筛选条件的场次")
                    .foregroundStyle(.secondary)
            }
            ForEach(filteredSessions) { session in
                NavigationLink {
                    SessionDetailView(session: session, allSessions: sessions)
                } label: {
                    SessionRow(session: session)
                }
            }
            .onDelete(perform: deleteSessions)
        }
    }

    @ViewBuilder
    private var lapSection: some View {
        Section {
            if compareMode {
                Text(selectedLapIDs.count < 2
                     ? "点选两圈进行对比，仅同赛道圈速可叠加曲线。"
                     : "已选两圈，可开始对比。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("开始对比") {
                    startComparison()
                }
                .disabled(!canStartComparison)
            }

            if filteredLaps.isEmpty {
                Text("没有符合筛选条件的圈速")
                    .foregroundStyle(.secondary)
            }

            ForEach(filteredLaps) { item in
                if compareMode {
                    Button {
                        toggleLapSelection(item)
                    } label: {
                        HistoryLapRow(
                            item: item,
                            personalBest: filter.trackKey == nil ? nil : personalBest?.lap.timeSeconds,
                            isSelected: selectedLapIDs.contains(item.id)
                        )
                    }
                    .foregroundStyle(.primary)
                } else {
                    NavigationLink {
                        LapDetailView(
                            lap: item.lap,
                            candidates: HistoryQuery.comparableLaps(
                                to: item.lap,
                                in: sessions,
                                carKey: filter.carKey
                            )
                        )
                    } label: {
                        HistoryLapRow(
                            item: item,
                            personalBest: filter.trackKey == nil ? nil : personalBest?.lap.timeSeconds,
                            isSelected: false
                        )
                    }
                }
            }
        } header: {
            Text("圈速")
        }
    }

    private var canStartComparison: Bool {
        selectedLaps.count == 2 && selectedLaps[0].session.trackKey == selectedLaps[1].session.trackKey
    }

    private var selectedLaps: [HistoryLapItem] {
        selectedLapIDs.compactMap { id in
            filteredLaps.first { $0.id == id }
        }
    }

    private func toggleLapSelection(_ item: HistoryLapItem) {
        if let index = selectedLapIDs.firstIndex(of: item.id) {
            selectedLapIDs.remove(at: index)
            return
        }
        if selectedLapIDs.count == 2 {
            selectedLapIDs.removeFirst()
        }
        selectedLapIDs.append(item.id)
    }

    private func startComparison() {
        let pair = selectedLaps
        guard pair.count == 2 else { return }
        let base = pair[0].lap.timeSeconds <= pair[1].lap.timeSeconds ? pair[0] : pair[1]
        let other = base.id == pair[0].id ? pair[1] : pair[0]
        comparison = LapComparison(
            base: base.lap,
            otherID: other.lap.persistentModelID,
            candidates: HistoryQuery.comparableLaps(to: base.lap, in: sessions, carKey: filter.carKey)
        )
        exitCompareMode()
    }

    private func exitCompareMode() {
        compareMode = false
        selectedLapIDs = []
    }

    private func deleteSessions(at offsets: IndexSet) {
        for index in offsets {
            let session = filteredSessions[index]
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

private struct LapComparison: Identifiable, Hashable {
    var id: PersistentIdentifier { base.persistentModelID }
    let base: LapRecord
    let otherID: PersistentIdentifier
    let candidates: [LapRecord]

    static func == (lhs: LapComparison, rhs: LapComparison) -> Bool {
        lhs.base.persistentModelID == rhs.base.persistentModelID && lhs.otherID == rhs.otherID
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(base.persistentModelID)
        hasher.combine(otherID)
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

private struct HistoryLapRow: View {
    let item: HistoryLapItem
    let personalBest: TimeInterval?
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.tint)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.session.trackTitle)
                        .font(.headline)
                    if let personalBest, item.lap.isValid, item.lap.timeSeconds == personalBest {
                        Image(systemName: "trophy.fill")
                            .foregroundStyle(.yellow)
                    }
                    Spacer()
                    Text(LapFormatter.time(item.lap.timeSeconds))
                        .monospacedDigit()
                }
                Text("\(item.session.carTitle) · 第 \(item.lap.lapNumber) 圈")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack {
                    Text(item.lap.completedAt.formatted(date: .abbreviated, time: .shortened))
                    Spacer()
                    if let personalBest, item.lap.isValid {
                        Text(LapFormatter.delta(item.lap.timeSeconds - personalBest))
                            .monospacedDigit()
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                Text(item.lap.sectorText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if !item.lap.isValid {
                    Text("无效圈")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
    }
}

struct SessionDetailView: View {
    let session: SessionRecord
    var allSessions: [SessionRecord] = []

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
                        LapDetailView(lap: lap, candidates: compareCandidates(for: lap))
                    } label: {
                        LapRow(lap: lap, isBest: lap.persistentModelID == bestID)
                    }
                }
            }
        }
        .navigationTitle(session.trackTitle)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func compareCandidates(for lap: LapRecord) -> [LapRecord] {
        let pool = allSessions.isEmpty ? [session] : allSessions
        return HistoryQuery.comparableLaps(to: lap, in: pool)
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
    var initialCompareID: PersistentIdentifier? = nil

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
                if let session = lap.session {
                    LabeledContent("赛道", value: session.trackTitle)
                    LabeledContent("车型", value: session.carTitle)
                    LabeledContent("时间", value: lap.completedAt.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent("圈时", value: LapFormatter.time(lap.timeSeconds))
                    .monospacedDigit()
                LabeledContent("分段", value: lap.sectorText)
                LabeledContent("最高速", value: String(format: "%.1f km/h", lap.maxSpeedMS * 3.6))
                LabeledContent("最高转速", value: "\(lap.maxRpm)")
                LabeledContent("有效", value: lap.isValid ? "是" : "否")
                if let compareLap {
                    LabeledContent("对比差距") {
                        Text(LapFormatter.delta(lap.timeSeconds - compareLap.timeSeconds))
                            .monospacedDigit()
                            .foregroundStyle(lap.timeSeconds <= compareLap.timeSeconds ? .green : .orange)
                    }
                    LabeledContent("对比圈", value: compareLap.compareTitle)
                }
            }

            if !otherLaps.isEmpty {
                Section("对比") {
                    Picker("对比圈", selection: $compareID) {
                        Text("不对比").tag(PersistentIdentifier?.none)
                        ForEach(otherLaps) { candidate in
                            Text(candidate.compareTitle)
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
        .onAppear {
            if compareID == nil {
                compareID = initialCompareID
            }
        }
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
            result.append(TraceSeries(id: "main", label: lap.compareTitle, points: trace.points))
        }
        if let compareLap, let trace = compareLap.trace, trace.count > 1 {
            result.append(TraceSeries(id: "compare", label: compareLap.compareTitle, points: trace.points))
        }
        return result
    }
}

private struct TraceSeries: Identifiable {
    let id: String
    let label: String
    let points: [TracePoint]
}
