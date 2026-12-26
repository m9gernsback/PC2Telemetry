import SwiftUI

enum DashLayout: String, CaseIterable, Identifiable {
    case hud
    case vehicle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hud: return "驾驶"
        case .vehicle: return "车辆"
        }
    }
}

struct DashContainerView: View {
    @ObservedObject var model: LiveViewModel
    @Binding var layout: DashLayout
    var onClose: () -> Void

    var body: some View {
        ZStack {
            DashTheme.background.ignoresSafeArea()
            VStack(spacing: 10) {
                header
                if let live = model.live {
                    Group {
                        switch layout {
                        case .hud:
                            HudDashView(live: live, sessionBest: model.sessionBest?.time)
                        case .vehicle:
                            VehicleDashView(live: live, sessionBest: model.sessionBest?.time)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(swipeToSwitchLayout)
                } else {
                    waitingState
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 36, height: 36)
                    .background(DashTheme.panel, in: Circle())
            }
            .accessibilityLabel("关闭仪表")

            Picker("仪表", selection: $layout) {
                ForEach(DashLayout.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)

            connectionBadge
        }
        .foregroundStyle(.white)
    }

    private var connectionBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.isStale || model.live == nil ? Color.orange : Color.green)
                .frame(width: 8, height: 8)
            Text(model.live == nil ? "等待" : (model.isStale ? "中断" : "实时"))
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(DashTheme.panel, in: Capsule())
    }

    private var swipeToSwitchLayout: some Gesture {
        DragGesture(minimumDistance: 40)
            .onEnded { value in
                if value.translation.width < -50 {
                    layout = .vehicle
                } else if value.translation.width > 50 {
                    layout = .hud
                }
            }
    }

    private var waitingState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "gauge.with.dots.needle.67percent")
                .font(.system(size: 44))
            Text(model.isListening ? "等待游戏遥测…" : "请先在实时页开始监听")
                .font(.title3.weight(.semibold))
            Text("左右滑动可在驾驶仪表和车辆状态之间切换。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - HUD

private struct HudDashView: View {
    let live: LiveSnapshot
    let sessionBest: TimeInterval?

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            VStack(spacing: landscape ? 10 : 14) {
                ShiftLightsView(fraction: live.rpmFraction)
                timingStrip
                if landscape {
                    landscapeBody
                } else {
                    portraitBody
                }
                aidStrip
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
    }

    private var portraitBody: some View {
        VStack(spacing: 8) {
            speedBlock(size: 84)
            rpmLabel
            Text(LapFormatter.gear(live.gear))
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .foregroundStyle(DashTheme.gear)
                .monospacedDigit()
                .minimumScaleFactor(0.6)
            HStack(alignment: .bottom, spacing: 16) {
                PedalColumn(title: "离合", value: live.clutch, tint: DashTheme.clutch)
                PedalColumn(title: "刹车", value: live.brake, tint: DashTheme.brake)
                PedalColumn(title: "油门", value: live.throttle, tint: DashTheme.throttle)
            }
            .frame(minHeight: 150, maxHeight: 190)
            SteeringBar(value: live.steering)
        }
    }

    private var landscapeBody: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(spacing: 10) {
                speedBlock(size: 76)
                rpmLabel
                SteeringBar(value: live.steering)
            }
            .frame(maxWidth: .infinity)

            Text(LapFormatter.gear(live.gear))
                .font(.system(size: 80, weight: .bold, design: .rounded))
                .foregroundStyle(DashTheme.gear)
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity)

            HStack(alignment: .bottom, spacing: 12) {
                PedalColumn(title: "离合", value: live.clutch, tint: DashTheme.clutch)
                PedalColumn(title: "刹车", value: live.brake, tint: DashTheme.brake)
                PedalColumn(title: "油门", value: live.throttle, tint: DashTheme.throttle)
            }
            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
        }
    }

    private var timingStrip: some View {
        HStack {
            timingCell("当前", LapFormatter.time(live.currentTime), live.isLapInvalidated ? .red : .white)
            timingCell("上一圈", LapFormatter.time(live.lastLapTime), .white)
            timingCell("最佳", LapFormatter.time(sessionBest ?? live.bestLapTime), DashTheme.gear)
        }
    }

    private func timingCell(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
    }

    private var rpmLabel: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(live.rpm)")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text("/ \(live.maxRpm) rpm")
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func speedBlock(size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(format: "%.0f", live.speedKPH))
                .font(.system(size: size, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text("km/h")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var aidStrip: some View {
        HStack(spacing: 10) {
            AidBadge(title: "ABS", active: live.isABSActive, tint: .yellow)
            AidBadge(title: "TCS", active: live.isTCSActive, tint: .orange)
            AidBadge(title: "无效圈", active: live.isLapInvalidated, tint: .red)
            Spacer()
            Text(live.lapNumber > 0 ? "L\(live.lapNumber)  S\(max(live.sector, 1))" : "未计时")
                .font(.headline.monospacedDigit())
            if live.racePosition > 0 {
                Text("P\(live.racePosition)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(DashTheme.gear)
            }
        }
    }
}

// MARK: - Vehicle

private struct VehicleDashView: View {
    let live: LiveSnapshot
    let sessionBest: TimeInterval?

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            VStack(spacing: 10) {
                ShiftLightsView(fraction: live.rpmFraction)
                if landscape {
                    landscapeBody
                } else {
                    portraitBody
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
    }

    private var portraitBody: some View {
        VStack(spacing: 10) {
            driveCluster
            tyreGrid
            fuelAndTemps
            timingFooter
        }
    }

    private var landscapeBody: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 10) {
                driveCluster
                fuelAndTemps
                timingFooter
            }
            .frame(maxWidth: .infinity)
            tyreGrid
                .frame(maxWidth: .infinity)
        }
    }

    private var driveCluster: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%.0f", live.speedKPH))
                    .font(.system(size: 68, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                Text("km/h")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(LapFormatter.gear(live.gear))
                .font(.system(size: 48, weight: .bold, design: .rounded))
                .foregroundStyle(DashTheme.gear)
                .monospacedDigit()
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(live.rpm)")
                    .font(.system(size: 48, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                Text("rpm")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(DashTheme.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .bottom) {
            HStack(spacing: 8) {
                MiniPedal(title: "油门", value: live.throttle, tint: DashTheme.throttle)
                MiniPedal(title: "刹车", value: live.brake, tint: DashTheme.brake)
                MiniPedal(title: "离合", value: live.clutch, tint: DashTheme.clutch)
            }
            .padding(.horizontal, 12)
            .offset(y: 18)
        }
        .padding(.bottom, 22)
    }

    private var tyreGrid: some View {
        VStack(spacing: 8) {
            HStack {
                Text("轮胎 / 刹车")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("气温 \(live.ambientTemperature)°  赛道 \(live.trackTemperature)°")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                TyreCard(corner: "FL", temp: live.tyreTemp[0], pressure: live.tyrePressure[0], wear: live.tyreWear[0], brake: live.brakeTempCelsius[0])
                TyreCard(corner: "FR", temp: live.tyreTemp[1], pressure: live.tyrePressure[1], wear: live.tyreWear[1], brake: live.brakeTempCelsius[1])
            }
            RoundedRectangle(cornerRadius: 10)
                .fill(DashTheme.panel)
                .frame(height: 36)
                .overlay {
                    Text(live.isOnTrack ? "赛道中" : "未在赛道上")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            HStack(spacing: 10) {
                TyreCard(corner: "RL", temp: live.tyreTemp[2], pressure: live.tyrePressure[2], wear: live.tyreWear[2], brake: live.brakeTempCelsius[2])
                TyreCard(corner: "RR", temp: live.tyreTemp[3], pressure: live.tyrePressure[3], wear: live.tyreWear[3], brake: live.brakeTempCelsius[3])
            }
        }
        .padding(12)
        .background(DashTheme.panel.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
    }

    private var fuelAndTemps: some View {
        HStack(spacing: 10) {
            metricCard("燃油", LapFormatter.fuel(litres: live.fuelLitres, capacity: live.fuelCapacity), fraction: live.fuelFraction, tint: .cyan)
            metricCard("油温", "\(live.oilTempCelsius) °C", fraction: tempFraction(live.oilTempCelsius, max: 140), tint: oilTint)
            metricCard("水温", "\(live.waterTempCelsius) °C", fraction: tempFraction(live.waterTempCelsius, max: 130), tint: waterTint)
        }
    }

    private var timingFooter: some View {
        VStack(spacing: 6) {
            HStack {
                labeledTime("当前", live.currentTime)
                labeledTime("上一圈", live.lastLapTime)
                labeledTime("最佳", sessionBest ?? live.bestLapTime)
            }
            ProgressView(value: live.lapProgress)
                .tint(DashTheme.gear)
            HStack {
                Text(live.lapNumber > 0 ? "第 \(live.lapNumber) 圈 · S\(max(live.sector, 1))" : "尚未开始计时")
                Spacer()
                Text(LapFormatter.time(live.currentSectorTime))
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(DashTheme.panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private func labeledTime(_ title: String, _ time: TimeInterval?) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(LapFormatter.time(time)).font(.headline.monospacedDigit())
        }
        .frame(maxWidth: .infinity)
    }

    private func metricCard(_ title: String, _ value: String, fraction: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
            ProgressView(value: fraction).tint(tint)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DashTheme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private func tempFraction(_ value: Int16, max: Double) -> Double {
        min(1, Swift.max(0, Double(value) / max))
    }

    private var oilTint: Color {
        live.oilTempCelsius >= 130 ? .red : (live.oilTempCelsius >= 115 ? .orange : .green)
    }

    private var waterTint: Color {
        live.waterTempCelsius >= 115 ? .red : (live.waterTempCelsius >= 105 ? .orange : .cyan)
    }
}

// MARK: - Shared widgets

private struct ShiftLightsView: View {
    let fraction: Double
    private let count = 15

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { index in
                let threshold = Double(index + 1) / Double(count)
                Capsule()
                    .fill(isLit(threshold) ? color(for: index) : Color.white.opacity(0.12))
                    .frame(height: 14)
                    .shadow(color: isLit(threshold) ? color(for: index).opacity(0.7) : .clear, radius: 4)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityLabel("换挡灯")
    }

    private func isLit(_ threshold: Double) -> Bool {
        fraction >= threshold - 0.001
    }

    private func color(for index: Int) -> Color {
        if index >= 12 { return .red }
        if index >= 8 { return .yellow }
        return .green
    }
}

private struct PedalColumn: View {
    let title: String
    let value: Float
    let tint: Color

    var body: some View {
        VStack(spacing: 6) {
            Text(LapFormatter.percent(value))
                .font(.headline.monospacedDigit())
            GeometryReader { proxy in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.white.opacity(0.16))
                    RoundedRectangle(cornerRadius: 8)
                        .fill(tint)
                        .frame(height: proxy.size.height * CGFloat(min(max(value, 0), 1)))
                }
            }
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct MiniPedal: View {
    let title: String
    let value: Float
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(LapFormatter.percent(value))
                    .monospacedDigit()
            }
            .font(.caption2)
            ProgressView(value: Double(min(max(value, 0), 1)))
                .tint(tint)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SteeringBar: View {
    let value: Float

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let clamped = CGFloat(min(max(value, -1), 1))
                ZStack {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 6, height: 16)
                        .offset(x: clamped * (width / 2 - 8))
                }
            }
            .frame(height: 16)
            Text("转向")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

private struct AidBadge: View {
    let title: String
    let active: Bool
    let tint: Color

    var body: some View {
        Text(title)
            .font(.caption.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(active ? tint.opacity(0.9) : Color.white.opacity(0.08), in: Capsule())
            .foregroundStyle(active ? .black : .secondary)
    }
}

private struct TyreCard: View {
    let corner: String
    let temp: UInt8
    let pressure: UInt16
    let wear: UInt8
    let brake: Int16

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(corner)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(temp)°")
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(tempColor)
            }
            Text("\(pressure) kPa")
                .font(.caption.monospacedDigit())
            Text(String(format: "剩余 %.0f%%", remainingWear))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text("刹车 \(brake)°")
                .font(.caption.monospacedDigit())
                .foregroundStyle(brake >= 500 ? .orange : .secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tempColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(tempColor.opacity(0.7), lineWidth: 1)
        )
    }

    private var remainingWear: Double {
        Double(255 - Int(wear)) / 255 * 100
    }

    private var tempColor: Color {
        switch temp {
        case ..<60: return .blue
        case 60..<90: return .green
        case 90..<105: return .yellow
        default: return .red
        }
    }
}

private enum DashTheme {
    static let background = Color(red: 0.04, green: 0.05, blue: 0.07)
    static let panel = Color.white.opacity(0.08)
    static let gear = Color(red: 1.0, green: 0.84, blue: 0.2)
    static let throttle = Color(red: 0.25, green: 0.86, blue: 0.42)
    static let brake = Color(red: 0.95, green: 0.28, blue: 0.28)
    static let clutch = Color(red: 0.35, green: 0.62, blue: 1.0)
}
