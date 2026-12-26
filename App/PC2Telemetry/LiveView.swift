import SwiftUI
import TelemetryCore

struct LiveView: View {
    @StateObject private var model = LiveViewModel()
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var showDash = false
    @State private var dashLayout: DashLayout = .hud

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 320), spacing: 16)],
                    spacing: 16
                ) {
                    connectionCard
                    dashEntryCard
                    if let live = model.live {
                        dashboardCard(live)
                        timingCard(live)
                    }
                    sessionLapsCard
                    diagnosticsCard
                }
                .padding()
            }
            .navigationTitle("实时")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(model.isListening ? "停止" : "开始") {
                        model.isListening ? model.stop() : model.start()
                    }
                }
            }
            .task {
                model.attach(context)
                #if DEBUG
                model.applyDebugPreviewIfRequested()
                applyDebugDashLaunch()
                #endif
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-previewDash") {
                        return
                    }
                    #endif
                    model.stop()
                    showDash = false
                }
            }
            .fullScreenCover(isPresented: $showDash) {
                DashContainerView(model: model, layout: $dashLayout) {
                    showDash = false
                }
            }
        }
    }

    #if DEBUG
    private func applyDebugDashLaunch() {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-previewDash") else { return }
        if arguments.contains("vehicle") {
            dashLayout = .vehicle
        } else {
            dashLayout = .hud
        }
        showDash = true
    }
    #endif

    // MARK: Cards

    private var connectionCard: some View {
        Card(title: "连接") {
            switch model.status {
            case .stopped:
                LabeledContent("监听", value: "已停止")
            case .listening:
                LabeledContent("监听", value: "0.0.0.0:\(TelemetryReceiver.port)")
            case .failed(let message):
                LabeledContent("监听", value: message)
                    .foregroundStyle(.red)
            }
            LabeledContent("来源", value: model.diagnostics.sourceAddress ?? "—")
            LabeledContent("包速率", value: String(format: "%.1f /s", model.diagnostics.packetsPerSecond))
            LabeledContent("赛道", value: trackName)
            LabeledContent("车型", value: carName)

            if let seconds = model.diagnostics.secondsSinceLastPacket, model.isListening {
                LabeledContent("最近收包", value: String(format: "%.1f 秒前", seconds))
            }
            if model.isStale, let seconds = model.diagnostics.secondsSinceLastPacket {
                Label("已经 \(Int(seconds)) 秒没有收到数据", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if model.isListening, !hasReceivedAnything {
                Text("还没有收到任何数据包。请确认：游戏已开启 UDP（Frequency 1、Protocol Version 选 Project CARS 1）；手机和 PC 在同一 Wi-Fi 且没有 AP 隔离；已允许本 App 的本地网络权限；没有 multicast 授权时在 PC 上运行 python tools/pc2_capture.py --relay <iPhone IP>:5606。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if model.diagnostics.looksLikeNativeProtocol {
                Label("收到的是 PC2 原生协议包，请把游戏 Options → System → UDP Protocol Version 改为 Project CARS 1。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if let error = model.persistenceError {
                Label("保存失败：\(error)", systemImage: "externaldrive.badge.xmark")
                    .foregroundStyle(.red)
            }
        }
    }

    private var dashEntryCard: some View {
        Card(title: "全屏仪表") {
            Text("驾驶页突出挡位、时速和踏板，车辆页显示轮胎、燃油和温度。打开后可左右滑动切换。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button {
                    dashLayout = .hud
                    showDash = true
                } label: {
                    Label("驾驶", systemImage: "gauge.with.dots.needle.67percent")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    dashLayout = .vehicle
                    showDash = true
                } label: {
                    Label("车辆", systemImage: "car.side")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func dashboardCard(_ live: LiveSnapshot) -> some View {
        Card(title: "仪表") {
            ShiftLightsInline(fraction: live.rpmFraction)
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.0f", live.speedKPH))
                    .font(.system(size: 72, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("km/h")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(LapFormatter.gear(live.gear))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
            }
            HStack(alignment: .firstTextBaseline) {
                Text("\(live.rpm)")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("/ \(live.maxRpm) rpm")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
            }
            bar("转速", value: Double(live.rpm), total: Double(max(live.maxRpm, 1)), text: "\(live.rpm) / \(live.maxRpm)")
            bar("油门", value: Double(live.throttle), total: 1, text: String(format: "%.0f %%", live.throttle * 100))
            bar("刹车", value: Double(live.brake), total: 1, text: String(format: "%.0f %%", live.brake * 100))
            bar("离合", value: Double(live.clutch), total: 1, text: String(format: "%.0f %%", live.clutch * 100))
        }
    }

    private func timingCard(_ live: LiveSnapshot) -> some View {
        Card(title: "计时") {
            LabeledContent("当前圈", value: LapFormatter.time(live.currentTime))
                .monospacedDigit()
            LabeledContent("上一圈", value: LapFormatter.time(live.lastLapTime))
                .monospacedDigit()
            LabeledContent("本场最佳", value: LapFormatter.time(model.sessionBest?.time))
                .monospacedDigit()
            LabeledContent("圈号 / 分段", value: "\(live.lapNumber) / S\(live.sector)")
            if live.isLapInvalidated {
                Label("本圈已判无效", systemImage: "xmark.octagon")
                    .foregroundStyle(.red)
            }
            if !live.isOnTrack {
                Label("未在赛道上", systemImage: "pause.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var sessionLapsCard: some View {
        Card(title: "本场圈速") {
            if model.sessionLaps.isEmpty {
                Text(model.isSessionActive ? "还没有完成的圈" : "开始监听并跑完一圈后，圈速会出现在这里，并自动保存到「历史」。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(model.sessionLaps.enumerated().reversed()), id: \.offset) { _, lap in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("第 \(lap.lapNumber) 圈")
                            if lap.isValid, lap.time == model.sessionBest?.time {
                                Image(systemName: "trophy.fill")
                                    .foregroundStyle(.yellow)
                            }
                            Spacer()
                            Text(LapFormatter.time(lap.time))
                                .monospacedDigit()
                        }
                        Text(sectorText(lap))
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
        }
    }

    private var diagnosticsCard: some View {
        Card(title: "诊断") {
            LabeledContent("遥测包", value: "\(model.diagnostics.telemetryPackets)")
            LabeledContent("字符串包", value: "\(model.diagnostics.stringsPackets)")
            LabeledContent("无法识别", value: "\(model.diagnostics.unsupportedPackets)")
            if !model.diagnostics.unsupportedSizes.isEmpty {
                LabeledContent("无法识别的长度", value: model.diagnostics.unsupportedSizes.map(String.init).joined(separator: ", "))
            }
            LabeledContent("序号重复", value: "\(model.diagnostics.sequenceRepeats)")
            LabeledContent("序号跳变", value: "\(model.diagnostics.sequenceGaps)")
            LabeledContent("估算丢包", value: "\(model.diagnostics.estimatedLostPackets)")
            LabeledContent("丢包率", value: String(format: "%.2f %%", model.diagnostics.lossRate * 100))
        }
    }

    // MARK: Helpers

    private func bar(_ title: String, value: Double, total: Double, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                Spacer()
                Text(text)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: min(max(value, 0), total), total: total)
        }
    }

    private var hasReceivedAnything: Bool {
        model.diagnostics.telemetryPackets > 0
            || model.diagnostics.stringsPackets > 0
            || model.diagnostics.unsupportedPackets > 0
    }

    private var trackName: String {
        let parts = [model.metadata.trackLocation, model.metadata.trackVariation].compactMap { $0 }
        let name = parts.filter { !$0.isEmpty }.joined(separator: " · ")
        return name.isEmpty ? "—" : name
    }

    private var carName: String {
        let parts = [model.metadata.carName, model.metadata.carClassName].compactMap { $0 }
        let name = parts.filter { !$0.isEmpty }.joined(separator: " · ")
        return name.isEmpty ? "—" : name
    }

    private func sectorText(_ lap: Lap) -> String {
        "S1 \(LapFormatter.sector(lap.sector1)) | S2 \(LapFormatter.sector(lap.sector2)) | S3 \(LapFormatter.sector(lap.sector3))"
    }
}

private struct ShiftLightsInline: View {
    let fraction: Double

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<12, id: \.self) { index in
                let lit = fraction >= Double(index + 1) / 12
                Capsule()
                    .fill(lit ? (index >= 9 ? Color.red : (index >= 6 ? Color.yellow : Color.green)) : Color.secondary.opacity(0.2))
                    .frame(height: 8)
            }
        }
    }
}

private struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
    }
}
