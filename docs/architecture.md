# 架构设计

## 1. 总览

App 是单机、离线优先的 iOS 应用。数据单向流入：游戏 UDP → 解码 → 计圈 → 本地存储 → 展示。

```text
UDP datagrams (:5606)
        │  DispatchSource / NWListener（后台队列）
        ▼
TelemetryReceiver          收包、统计频率/丢包/序号
        │  (Data)
        ▼
PacketDecoder              按包长度识别协议并解码（纯函数、无状态）
        │  DecodedPacket（telemetry / strings）
        ▼
LapTracker                 会话状态机：开始/结束场次、切圈、分段快照、有效性
        │  LapEvent / TelemetrySample
        ├──▶ SessionStore（SwiftData）  场次、圈、曲线样本
        └──▶ LiveViewModel              实时页（当前圈时间、上一圈、最佳圈、速度挡位）
```

建议拆成两个 target：

- `TelemetryCore`（Swift Package，无 UIKit/SwiftUI 依赖）：协议布局、解码器、LapTracker、录制文件读写、`.pc2rec` 回放源，全部可在 macOS 上 `swift test`。
- `PC2Telemetry`（iOS App）：接收器、SwiftData 存储、SwiftUI 页面。

目标协议已经确定：**PC2 在 `UDP Protocol Version = Project CARS 1` 下发出的 PC1 兼容格式**（1367 B telemetry @ 60 Hz + 1347 B strings），字段与时序见 [pc2-udp-protocol.md](pc2-udp-protocol.md)，实测依据见 [2026-12-17 抓包记录](captures/2026-12-17-practice-sakitto.md)，Python 参考实现见 `tools/pc2_analyze.py`。

**已实现（2026-12-17）**：`TelemetryCore` 的 `PacketDecoder`、`CaptureFile`、`LapTracker`、`Replay` 与 `pc2replay` CLI 已落地在 `Sources/`，14 个 XCTest 通过；其中 `CaptureReplayTests` 对整段真实抓包回放，结果与 Python 参考实现一致。剩余的是 iOS 侧 `TelemetryReceiver`、`SessionStore` 与 SwiftUI 页面（需 macOS/Xcode）。

## 2. 模块职责

### TelemetryReceiver（Transport 层）

- BSD UDP socket 绑定 `0.0.0.0:5606`，`SO_REUSEADDR`；或 `NWListener(using: .udp, on: 5606)`。两者都能同时收到广播与单播。
- 收包回调只做拷贝 + 投递到解码队列，不在 socket 队列里做解析或写库。
- 记录来源地址，来自 PC 中继（单播）还是游戏（广播）都接受。
- 会话诊断：最近收包时间、包速率、各类型计数、6-bit 序号步进（丢包/重复）。
- 生命周期仅在前台录制时开启；进入后台保存当前圈并停止，恢复前台后需要用户重新点开始。

### PacketDecoder（协议层）

- 以 [pc2-udp-protocol.md](pc2-udp-protocol.md) 的偏移表为唯一事实来源；用显式小端读取（`readU32(at:)` 等），不用结构体内存映射。
- 输入 `Data`，输出 `DecodedPacket` 枚举（`.telemetry` / `.strings` / `.ignored`）；长度不符返回 `.ignored` 并计数，不抛错打断流。
- 按长度识别包：`1367` → telemetry，`1347` → strings，`1028` → strings-additional（>16 人时，先记录/忽略）；其余长度（如 PC2 原生协议的 556/559/1063）单独计数并在诊断页提示"协议版本不匹配"。
- `type = payload[2] & 0x03`，`sequence = payload[2] >> 2`（不要用整个字节当类型）；`gameState = payload[3] & 0x07`，`sessionState = payload[3] >> 4 & 0x07`。
- 字符串包合并：新车/赛道字段为空串时保留上一次非空值；未终止的定长字符串按 `\0` 截断、ASCII 解码。
- 所有字段单位转换成 SI（速度已是 m/s；`throttle/brake/clutch` 保留 0–1；`steering` -1…1）；时间字段 `-1` / `-123` 视为无效（`nil`），不要当 0。

### LapTracker（领域层，核心）

输入按时间顺序的解码包，输出事件：

- `sessionStarted(meta)` / `sessionEnded`
- `lapCompleted(Lap)` / `lapDiscarded`
- `sample(TelemetrySample)`

状态机（按实测 PC1 兼容协议行为）：

```text
offTrack ──(gameState == INGAME_PLAYING 且 viewedIndex >= 0)──▶ onTrackUntimed
onTrackUntimed（cur == -1，raceState = NOT_STARTED，lapInvalidated 恒置位）
        ├── 一直保持：出场/自由跑不计圈，可长达数分钟
        └──(sCurrentTime > 0，首次越线)──▶ lapInProgress（新圈，从 0 开始计）
lapInProgress
        ├── 每帧：记录样本/最高速/转速/挡位；当前 sSector 对应字段做临时值
        ├── 分段切换：进入 sector 2 的第一帧采 S1（冻结值）；进入 sector 3 的第一帧采 S2
        ├── 任一帧 raceStateFlags & 0x08 或 participant.lapsCompleted & 0x80 → 本圈 invalid
        └──(prev.cur > 3 且 cur < 2 且 cur < prev.cur - 1)──▶ lapCompleted
                                                                ├─ time = 同帧 sLastLapTime
                                                                ├─ S3 = 过线帧 sCurrentSector3Time
                                                                └─ 新圈开始（S2/S3 残留值丢弃）
任意 ──(离开 gameState == 2：菜单/暂停/退出)──▶ 未完成圈丢弃；录像静默 > 10 s → sessionEnded
```

- **官方圈速**在同帧 `sLastLapTime` 给出（实测过线帧即更新），不需要等待/超时兜底。
- **分段**只在进入下一分段的第一帧采冻结值（游戏计时器会多走一帧才冻结），S3 在过线帧取；新圈前几帧的 S2/S3 是上一圈残留，不能采。
- **无效圈**：bit3 (`0x08`，及 participant bit7 `0x80`) 一旦置位整圈保留但 `valid = false`，不参与最佳圈；bit4 (`0x10`) 是 ABS 活动位，直接忽略。
- **出场阶段**（`cur <= 0`）不生成圈；`sCurrentLap` 从 1 开始可用于显示圈号。
- **时间基准**：圈速/分段完全用游戏字段；接收端单调时钟（`ContinuousClock`）只用于超时、静默判定和实时页显示，不用墙钟。
- 全部状态机逻辑写成纯 reducer（输入 `(State, Event)` → `(State, [Effect])`），用 `.pc2rec` 回放测试。
- 同时预留 `LapTracker` 输入抽象，使未来若增加 PC2 原生协议（timings + timeStats）只需新增解码器与适配器。

### SessionStore（持久化）

SwiftData 模型（草案）：

| 模型 | 关键字段 |
| --- | --- |
| `Session` | `id`, `startedAt`, `endedAt`, `trackName`, `trackVariation`, `trackLengthMeters`, `carName`, `carClassName`, `driverName`, `protocolMode`, `source`(live/capture), `notes` |
| `Lap` | `id`, `session`, `lapNumber`, `timeSeconds`, `sector1/2/3`, `valid`, `isOutLap`, `maxSpeedMS`, `avgSpeedMS` |
| `LapSample` | `lap`, `t`(本圈内秒), `speedMS`, `throttle`, `brake`, `steering`, `clutch`, `gear`, `rpm`, `lapDistanceM`, `lateralG`, `longitudinalG` |

- 场次元数据（赛道/车型/车手）来自 1347 B 字符串包，约每 10 s 刷新；在首次收到非空值后补全，场次结束时落定。
- **曲线存储策略**：60 Hz 全量样本不直接进 SwiftData。每圈在内存里保留全量环形缓冲用于实时页；写库时降采样到 ~10 Hz（按时间 100 ms 或按距离每 2–5 m 一个点），60 秒一圈约 600 点、每点 ~40 字节，可接受。原始 60 Hz 只在用户显式开启"保存原始数据"时以 `.pc2rec.gz` 存到 Application Support。
- 最佳圈查询：`Lap` 上冗余保存 `sessionID`、`trackKey`、`carKey`、`timeSeconds`、`valid`，便于按赛道/车型取最小圈速。

### UI（SwiftUI）

- **实时页**：连接状态（收包中/无数据）、当前圈计时、上一圈、本场最佳、速度/挡位/RPM；录制中禁用自动锁屏（`UIApplication.shared.isIdleTimerDisabled = true`）。
- **历史页**：按场次分组，显示赛道、车型、时间、圈数、最佳圈；场次内圈列表（时间、S1/S2/S3、有效/无效标记）。
- **圈详情页**：Swift Charts 画多通道曲线（速度含挡位阶梯、油门/刹车叠加、方向盘、G 值）；两圈叠图对比。
- **设置页**：监听端口（默认 5606）、协议诊断（收到多少 1367/1347 包、最近收包时间、序号丢包）、数据导出/删除。

## 3. iOS 平台约束与策略

| 问题 | 结论 | 设计影响 |
| --- | --- | --- |
| 接收 UDP 广播 | 真机需 `com.apple.developer.networking.multicast`（Apple 审批）+ 本地网络权限 `NSLocalNetworkUsageDescription` | 首次启动引导申请本地网络权限；页面说明"无数据"时的两种方案（申请授权/用 PC 中继） |
| 单播转发 | 单播接收不需要 multicast 授权，也不触发 broadcast 限制（仍需本地网络权限） | App 不区分来源地址；PC 中继只需把包发到 `iPhoneIP:5606` |
| 后台 | 普通 App 进入后台约 30 秒内被挂起，无通用长时后台网络权限 | 录制时保持前台 + 禁自动锁屏；切后台自动结束当前圈并保存；不尝试用音频/定位等无关后台模式 |
| 本地网络权限被拒 | 收不到任何包且无报错 | 诊断页引导去 设置 → 隐私与安全性 → 本地网络 重新开启 |
| 网络环境 | Wi-Fi 客户端隔离 / AP 隔离会阻断 PC→手机流量 | 诊断页给出排查提示 |
| 无 Xcode 环境 | 本仓库在 Windows 上初始化 | 文档和纯 Swift 包代码先落盘，Xcode 工程在 Mac 上生成并提交 |

## 4. 测试策略（已落地）

- **协议偏移单测**（`DecoderTests`）：合成 1367 B / 1347 B 包逐字段断言，覆盖序号编码（`type | seq<<2`）、位域（ABS/无效圈/名次活跃位/倒挡/分段）、负值无效时间、`Data` 切片、类型位不匹配的包。
- **短样本回放**（`DecoderTests.testShortFixtureReplay`）：`Tests/TelemetryCoreTests/Fixtures/short_window.pc2rec`（81 条记录：1 个 strings 包 + 80 帧遥测）随仓库提交，离线验证字段解码与元数据合并。
- **整段真实抓包回放**（`CaptureReplayTests`）：读取 `captures/practice.pc2rec`（或 `PC2_CAPTURE`），断言 20,013 条记录 / 19,976 telemetry / 37 strings / 0 unsupported、序号无丢包、上赛道 9.657 s、开始计时 175.742 s、出站圈 166.081 s、1 个有效圈 136.020 s（S1 44.2276 / S2 55.9817 / S3 35.8107，8154 帧，最高 255.15 km/h，7996 rpm）、第 2 圈 17.843 s 被丢弃且 invalidated、ABS 帧 > 0 但第 1 圈无任何无效标记、2 个空 strings 包不覆盖元数据。文件缺失时自动 skip。
- **状态机单测**（`LapTrackerTests`）：出场阶段 → 有效圈、中途置位无效、participant 无效位、回菜单丢弃未完成圈、连续两圈、序号回绕/跳号丢包、空字符串包不擦除元数据。
- **Python 交叉验证**：`tools/pc2_analyze.py` 与 Swift `pc2replay` 输出逐行对齐（圈速/分段/帧数/最高速/挡位一致），算法改动时两边一起跑。
- **Windows 本地执行**：`source tools/swift_env.sh` 配置工具链（Swift 6.4.4），`--scratch-path` 指向 `%TEMP%`（见 README）。

## 5. 待定问题

1. ~~PC2 原生协议 vs `Project CARS 1` 兼容协议~~ → 已定：采用实测可用的 PC1 兼容格式；原生协议暂不实现。
2. 曲线存储：降采样进库 vs 每圈存独立二进制文件 + 索引。M2 先用降采样，若对比精度不够再改。
3. PC 中继形态：Python 单文件脚本 / 带托盘的小工具；MVP 只需 UDP 中继（收广播 → 单播给手机）。
4. App 正式名称与 Bundle ID。
5. iOS App target 需在 macOS + Xcode 上创建；`TelemetryCore` 已按 iOS 17 / macOS 14 平台声明，可直接作为本地 Swift Package 依赖接入。

## 6. 相关文档

- [PC2 UDP 协议速查](pc2-udp-protocol.md)
- [2026-12-17 Practice 抓包验证记录](captures/2026-12-17-practice-sakitto.md)
- [ADR-0001：iOS 传输方案](decisions/0001-ios-transport-broadcast-vs-unicast-relay.md)
