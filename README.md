# PC2 Telemetry（暂定名）

Project CARS 2 官方服务已停止，Time Trial 无法使用，而 Quick Play → Practice 模式不保存历史圈速。
本项目是一个 **iPhone App**：局域网内接收 Project CARS 2 广播的 UDP 遥测，在本地自动识别并保存每一圈的圈速、分段和遥测曲线，随时回看自己的练习历史。

> 仓库状态：**TelemetryCore 核心完成**（2026-12-17）。已完成：实测验证协议、Swift 解码器（1367 B telemetry / 1347 B strings / 1028 B strings+）、计圈状态机 `LapTracker`、回放 CLI `pc2replay`、14 个单元测试（含整段真实 Practice 抓包回放：1 个有效圈 2:16.020 + 1 个中断无效圈）。iOS App target（SwiftUI / SwiftData / UDP 接收）尚未开始，需在 macOS 上创建 Xcode 工程。

## 目标

- **刷圈不丢数据**：Practice 里跑过的每一圈都自动落盘，按赛道 / 车型 / 场次分组，最佳圈高亮。
- **圈速可信**：以游戏 Time Stats 包中的官方 `sLastLapTime` 为准，同时保留本地推算值作为兜底；无效圈（出界等）按游戏标记单独标识。
- **能回看遥测**：每一圈可查看速度、转速、挡位、油门、刹车、方向盘等曲线，并支持两圈对比。
- **完全离线**：不依赖任何在线账号或服务器，数据只存在 iPhone 上。

## 非目标（当前阶段）

- 不做 RS Dash 那种可编辑仪表盘商店；实时页提供驾驶 HUD 和车辆状态两套固定布局。
- 不直接读取 Windows Shared Memory——iOS 无法访问 PC 的共享内存，只能通过 UDP 或 PC 端转发。
- 不支持 Project CARS 1 / 3、Assetto Corsa 等其他游戏。
- 不做云同步、社区排行榜（官方服务已停，做本地个人记录即可）。

## 关键约束（已调研）

| 约束 | 说明 | 应对 |
| --- | --- | --- |
| iOS 广播接收需要受限权限 | 在真机上**接收 UDP 广播/组播**必须有 `com.apple.developer.networking.multicast` 授权（需向 Apple 申请），同时需要本地网络隐私授权 | 两条路都支持：直连广播（申请授权）或 **PC 端单播转发**（不需要授权，见 ADR-0001） |
| PC2 只发广播 | 游戏的 UDP 遥测固定发往端口 5606 的全局广播地址，不能直接指定手机 IP | 同上；App 始终监听本地 5606，广播和单播一视同仁 |
| 后台录制受限 | iOS 会挂起后台 App，Practice 一场可能十几分钟 | 录制期间保持前台并禁用自动锁屏；后续再评估其他保活方案 |
| 数据量 | 60 Hz 时 telemetry + timings 约 1.6 KB/帧 ≈ 6 MB/分钟 | 原始数据压缩/按需存储；持久化曲线做降采样，见架构文档 |
| 协议有多个版本 | 游戏内 `UDP Protocol Version` 可选 `Project CARS 1`（RS Dash / SRT 教程推荐）或 `Project CARS 2`（原生） | **实测（2026-12-17）：`Project CARS 1` 模式发送 PC1 兼容格式，Practice 下数据完整**，作为当前目标协议；PC2 原生协议留作备选，见 [协议文档](docs/pc2-udp-protocol.md) |

## 系统方案

```text
┌─────────────────────────────┐
│ Project CARS 2 (Windows)    │
│ Options → System → UDP      │
│  Frequency: 1, Protocol: 1  │
└──────────────┬──────────────┘
               │ UDP 广播 :5606
       ┌───────┴────────┐
       ▼                ▼
 直连（需 multicast   PC 端中继/抓包工具
 授权）              （转发为 UDP 单播 → iPhone IP:5606）
       └───────┬────────┘
               ▼
┌───────────────────────────────────────┐
│ iPhone App                            │
│  Receiver → Decoder → LapTracker      │
│      → SessionStore (SwiftData)       │
│      → SwiftUI 历史 / 圈速 / 曲线     │
└───────────────────────────────────────┘
```

## 技术选型

- **语言 / UI**：Swift + SwiftUI，最低 iOS 17（SwiftData、Swift Charts）。
- **网络**：BSD UDP socket 或 `NWListener`（.udp）绑定 `0.0.0.0:5606`，收到广播和单播均可。
- **存储**：SwiftData 存场次/圈元数据；遥测曲线按圈存压缩后的样本序列。
- **依赖**：尽量零第三方依赖；核心解码与计圈逻辑放在纯 Swift 的 `TelemetryCore` 包里，便于用录制的 `.pc2rec` 做离线单元测试。
- **开发环境**：App 需 macOS + Xcode 构建；协议解析、抓包与回放工具在 Windows 也能跑。

## 仓库结构

```text
.
├── README.md                             项目总览、路线图
├── Package.swift                         Swift Package：TelemetryCore + pc2replay + 测试
├── Sources/
│   ├── TelemetryCore/                    Swift 核心库（无 UI 依赖，iOS 17+ / macOS 14+）
│   │   ├── ByteReader.swift              小端读取与规范化辅助
│   │   ├── Packets.swift                 枚举、ParticipantInfo、TelemetryPacket、字符串包
│   │   ├── PacketDecoder.swift           按长度识别协议并解码
│   │   ├── CaptureFile.swift             .pc2rec 读取
│   │   ├── LapTracker.swift              场次/计圈/分段/无效圈状态机
│   │   └── Replay.swift                  整段回放与文本报告
│   └── pc2replay/main.swift              回放 CLI（swift run pc2replay <capture>）
├── Tests/TelemetryCoreTests/
│   ├── Fixtures/short_window.pc2rec      81 帧小样本（字符串包 + 1.2 s 遥测，随仓库提交）
│   ├── TestSupport.swift                 合成包构造器
│   ├── DecoderTests.swift                字段偏移/位域/切片/样本回放测试
│   ├── LapTrackerTests.swift             计圈状态机合成场景测试
│   └── CaptureReplayTests.swift          整段真实抓包回放（缺文件时自动 skip）
├── docs/
│   ├── architecture.md                   iOS App 架构、数据模型、计圈状态机
│   ├── pc2-udp-protocol.md               PC2 UDP 协议速查（PC1 兼容格式实测版 + PC2 原生备选）
│   ├── captures/
│   │   └── 2026-12-17-practice-sakitto.md  真实 Practice 抓包的验证记录
│   └── decisions/
│       └── 0001-ios-transport-broadcast-vs-unicast-relay.md
└── tools/
    ├── pc2_capture.py                    Windows 端抓包 / UDP 单播中继（生成 .pc2rec）
    ├── pc2_analyze.py                    .pc2rec 离线分析（Python 参考实现）
    └── swift_env.sh                      Git Bash 下配置 Windows Swift 工具链环境
```

## 路线图

| 里程碑 | 内容 | 产出 |
| --- | --- | --- |
| M0 协议取证 ✅ | 抓取 Quick Play → Practice 真实遥测，确认协议版本、包频率、圈速/分段/无效圈字段 | 已完成：见 [验证记录](docs/captures/2026-12-17-practice-sakitto.md)；剩余补测场景见协议文档 §6 |
| M1 接收与解码 ◐ | `TelemetryCore` 解码器 + LapTracker + 回放 CLI + 单元测试（已完成，Windows Swift 6.4.4 验证）；iPhone 端 UDP 监听、实时状态页（待 macOS/Xcode） | 可显示速度/挡位/圈速的 App 原型 |
| M2 计圈与历史 | 计圈状态机、官方圈速校验、无效圈判定、SwiftData 持久化、历史列表 | 可日常刷圈使用的 MVP |
| M3 遥测回看 | 每圈曲线（速度/油门/刹车/挡位/RPM）、分段、两圈对比 | 圈速分析页 |
| M4 分发 | 申请 multicast 授权或内置 PC 中继、TestFlight | 可安装到真机 |

## 快速开始（当前可用）

没有游戏环境也可以先验证抓包链路：

```bash
# PC 上抓包（与游戏同一台机器或同一局域网；需在游戏里开启 UDP）
python tools/pc2_capture.py --port 5606 --out captures/practice.pc2rec

# 离线分析抓包：会话信息、每圈圈速/分段/有效性
python tools/pc2_analyze.py captures/practice.pc2rec

# 仅做 PC → iPhone 单播中继（路径 B，不需要 multicast 授权）
python tools/pc2_capture.py --relay 192.168.1.50:5606
```

游戏内设置：`Options → System`

- `UDP Frequency`：`1`（60 Hz，数据最全；抓包分析也可用 `5` 即 20 Hz）
- `UDP Protocol Version`：**`Project CARS 1`**（已实测：PC1 兼容格式，1367 B telemetry @ 60 Hz；RS Dash / SRT 也使用该选项）
- `Shared Memory`：Off（仅 PC 本机用）

抓到的文件不要提交到仓库（已在 `.gitignore` 中忽略），验证完成后挑选一段脱敏样本放入测试夹具。

### Swift 核心库：测试与回放

```bash
# macOS / Linux
swift test
swift run pc2replay captures/practice.pc2rec
```

```bash
# 本机 Windows（Git Bash）：先配置 Swift 6.4.4 工具链，scratch 目录放 %TEMP%
source tools/swift_env.sh
swift test --scratch-path "$(cygpath -m "$TEMP")/pc2telemetry-swift-build"
swift run --scratch-path "$(cygpath -m "$TEMP")/pc2telemetry-swift-build" pc2replay captures/practice.pc2rec
```

- `CaptureReplayTests` 读取仓库根目录的 `captures/practice.pc2rec`（或用环境变量 `PC2_CAPTURE` 指定路径），文件不存在时自动 skip。
- `pc2replay` 的输出与 `tools/pc2_analyze.py` 对齐：`lap 1: 2:16.020 [VALID]`、`S1 44.228 | S2 55.982 | S3 35.811`、`incomplete lap 2: discarded at 17.843 s (invalidated=true)`。
- Windows 下 `swift test` 若因环境问题不显示用例输出，可直接运行已构建的 `TelemetryCoreTests-test-runner.exe --testing-library xctest`（PATH 需包含 `tools/swift_env.sh` 设置的目录）。

## 参考资料

- PC2 自带 PC1 兼容输出参考代码 `projectcar1 UDP.hpp`（SMS）— 当前目标协议的直接依据
- Slightly Mad Studios, `SMS_UDP_Definitions.hpp`（v2 Patch 5）— PC2 原生协议（备选）
- PC2 自带 PC1 兼容输出参考代码 `projectcar1 UDP.hpp`（SMS）— PC1 格式偏移与位域的直接依据
- 协议偏移交叉核对：[ams2-telemetry protocol/layouts.ts](https://github.com/chris-r-uol/ams2-telemetry/blob/main/src/shared/protocol/layouts.ts)（AMS2 与 PC2 共用该协议，AMS2 额外追加了 tickCount）
- RS Dash PC2 设置说明（推荐 `Project CARS 1` 协议版本、端口 5606 仅支持广播）：<https://www.rsdash.com/rs-dash-pcars2>
- SRT PC2 设置说明（UDP 频率表、协议版本选择）：<https://srt-app.com/games/PCARS2/>
- Apple TN3179《了解本地网络隐私》与 `com.apple.developer.networking.multicast` 文档
