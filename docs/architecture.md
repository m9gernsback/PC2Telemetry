# 架构设计

## 1. 总览

App 是单机、离线优先的 iOS 应用。数据单向流入：游戏 UDP → 解码 → 计圈 → 本地存储 → 展示。

```text
UDP datagrams (:5606)
        │  DispatchSource / NWListener（后台队列）
        ▼
TelemetryReceiver          收包、按来源去重、统计丢包/频率
        │  (Data)
        ▼
PacketDecoder              按 packetType + 长度解码（纯函数、无状态）
        │  DecodedPacket（telemetry / timings / race / timeStats / gameState / ...）
        ▼
LapTracker                 会话状态机：开始/结束场次、切圈、官方圈速配对、有效性
        │  LapEvent / TelemetrySample
        ├──▶ SessionStore（SwiftData）  场次、圈、曲线样本
        └──▶ LiveViewModel              实时页（当前圈时间、上一圈、最佳圈、速度挡位）
```

建议拆成两个 target：

- `TelemetryCore`（Swift Package，无 UIKit/SwiftUI 依赖）：协议布局、解码器、LapTracker、录制文件读写、`.pc2rec` 回放源，全部可在 macOS 上 `swift test`。
- `PC2Telemetry`（iOS App）：接收器、SwiftData 存储、SwiftUI 页面。

## 2. 模块职责

### TelemetryReceiver（Transport 层）

- BSD UDP socket 绑定 `0.0.0.0:5606`，`SO_REUSEADDR`；或 `NWListener(using: .udp, on: 5606)`。两者都能同时收到广播与单播。
- 收包回调只做拷贝 + 投递到解码队列，不在 socket 队列里做解析或写库。
- 记录来源地址，来自 PC 中继（单播）还是游戏（广播）都接受。
- 会话诊断：最近收包时间、包速率、各 type 计数、`packetNumber` 跳变统计（丢包率）。
- 生命周期仅在前台录制时开启；进入后台保存当前圈并停止，恢复前台后需要用户重新点开始。

### PacketDecoder（协议层）

- 以 [pc2-udp-protocol.md](pc2-udp-protocol.md) 的偏移表为唯一事实来源；用显式小端读取（`readU32(at:)` 等），不用结构体内存映射。
- 输入 `Data`，输出 `DecodedPacket` 枚举；长度不符、分片不完整返回 `nil` 并计数，不抛错打断流。
- 兼容 556/559、1059/1063 长度；`packetVersion` 不匹配时只记日志。
- 类型 8 分片重组（小缓冲，按 `partialPacketIndex` 拼装）。
- 所有字段单位转换成 SI（速度 m/s → 内部 m/s，展示层再转 km/h）。

### LapTracker（领域层，核心）

输入按时间顺序的解码包，输出事件：

- `sessionStarted(meta)` / `sessionEnded`
- `lapCompleted(Lap)` / `lapInvalidated` / `lapDiscarded`
- `sample(TelemetrySample)`

状态机（PC2 原生协议）：

```text
idle ──(收到 timings + 本地玩家在赛道上)──▶ outLap
outLap ──(sCurrentTime 回落 / sCurrentLap 递增)──▶ lapInProgress(等待官方时间)
lapInProgress ──(timeStats.sLastLapTime 变化，匹配本地玩家)──▶ lapCompleted(.official)
lapInProgress ──(超时未等到官方时间)──▶ lapCompleted(.estimated)
任意 ──(gameState 离开比赛 / 超时 3s 无 timings)──▶ sessionPaused → 超时 30s 结束场次
```

- **权威圈速**来自 type 7；`sCurrentTime` 只用于实时显示和兜底。
- **分段**在 `sSector` 变化时从 `sCurrentTime` 抓取；S3 由官方圈速倒推并做非负校验。
- **无效圈**按 `sRaceState` bit7 累计；一旦无效整圈保留但 `valid = false`。
- **出场圈/回场圈**：会话首圈、pit mode 离开后的首圈标记 `isOutLap`；`isOutLap` 和 `valid == false` 的圈不参与 best。
- **时间基准**：用接收端单调时钟（`ContinuousClock`）做超时和兜底计时，不用墙钟（墙钟可能被 NTP 调整）。
- 全部状态机逻辑写成纯函数式 reducer（输入 `(State, Event, Time)` → `(State, [Effect])`），用录制的 `.pc2rec` 做回放测试。

### SessionStore（持久化）

SwiftData 模型（草案）：

| 模型 | 关键字段 |
| --- | --- |
| `Session` | `id`, `startedAt`, `endedAt`, `trackName`, `trackVariation`, `trackLengthMeters`, `carName`, `carClassName`, `protocolMode`, `source`(live/capture), `notes` |
| `Lap` | `id`, `session`, `lapNumber`, `timeSeconds`, `sector1/2/3`, `valid`, `isOutLap`, `source`(official/estimated), `maxSpeedMS`, `avgSpeedMS` |
| `LapSample` | `lap`, `t`(本圈内秒), `speedMS`, `throttle`, `brake`, `steering`, `clutch`, `gear`, `rpm`, `lapDistanceM`, `lateralG`, `longitudinalG` |

- 场次元数据（赛道/车型）在收到 type 1 / type 2 / type 8 后补全；未收到时显示占位并在场次结束时落定。
- **曲线存储策略**：60 Hz 全量样本不直接进 SwiftData。每圈在内存里保留全量环形缓冲用于实时页；写库时降采样到 ~10 Hz（按距离每 2–5 m 一个点，或按时间 100 ms），60 秒一圈约 600 点、每点 ~40 字节，可接受。原始 60 Hz 只在用户显式开启"保存原始数据"时以 `.pc2rec.gz` 文件存到 Application Support。
- 最佳圈查询：`Lap` 上冗余保存 `sessionID`、`trackKey`、`carKey`、`timeSeconds`、`valid`，便于按赛道/车型取最小圈速。

### UI（SwiftUI）

- **实时页**：连接状态（收包中/无数据）、当前圈计时、上一圈、本场最佳、速度/挡位/RPM；录制中禁用自动锁屏（`UIApplication.shared.isIdleTimerDisabled = true`）。
- **历史页**：按场次分组，显示赛道、车型、时间、圈数、最佳圈；场次内圈列表（时间、S1/S2/S3、有效/出场圈标记）。
- **圈详情页**：Swift Charts 画多通道曲线（速度含挡位阶梯、油门/刹车叠加、方向盘、G 值）；两圈叠图对比。
- **设置页**：监听端口（默认 5606）、是否直连广播提示与诊断、数据导出/删除。

## 3. iOS 平台约束与策略

| 问题 | 结论 | 设计影响 |
| --- | --- | --- |
| 接收 UDP 广播 | 真机需 `com.apple.developer.networking.multicast`（Apple 审批）+ 本地网络权限 `NSLocalNetworkUsageDescription` | 首次启动引导申请本地网络权限；页面说明"无数据"时的两种方案（申请授权/用 PC 中继） |
| 单播转发 | 单播接收不需要 multicast 授权，也不触发 broadcast 限制（仍需本地网络权限） | App 不区分来源地址；PC 中继只需把包发到 `iPhoneIP:5606` |
| 后台 | 普通 App 进入后台约 30 秒内被挂起，无通用长时后台网络权限 | 录制时保持前台 + 禁自动锁屏；切后台自动结束当前圈并保存；不尝试用音频/定位等无关后台模式 |
| 本地网络权限被拒 | 收不到任何包且无报错 | 诊断页引导去 设置 → 隐私与安全性 → 本地网络 重新开启 |
| 网络环境 | Wi-Fi 客户端隔离 / AP 隔离会阻断 PC→手机流量 | 诊断页给出排查提示 |
| 无 Xcode 环境 | 本仓库在 Windows 上初始化 | 文档和纯 Swift 包代码先落盘，Xcode 工程在 Mac 上生成并提交 |

## 4. 测试策略

- **协议偏移单测**：手工构造最小包（各类型），断言每个字段解出的值；边界长度 556/559/1059/1063。
- **回放测试**：`tools/pc2_capture.py` 录制的 `.pc2rec` 放入 `Tests/Fixtures/`（脱敏、短片段），整段回放断言场次数、圈数、圈速、有效性。
- **状态机单测**：使用合成包序列覆盖：正常连续圈、无效圈、出场圈、回场圈、暂停/恢复、丢包、乱序、过线后 Time Stats 延迟、Time Stats 缺失走兜底、会话超时结束。
- **曼彻斯特式夹具更新**：算法调整导致期望变化时，在 PR 中明确说明原因。

## 5. 待定问题

1. PC2 原生协议 vs `Project CARS 1` 兼容协议：由 M0 抓包结论决定（见协议文档 §7）。
2. 曲线存储：降采样进库 vs 每圈存独立二进制文件 + 索引。M2 先用降采样，若对比精度不够再改。
3. PC 中继形态：Python 单文件脚本 / 带托盘的小工具；是否需要同时读 Shared Memory 兜底。MVP 只需 UDP 中继（收广播 → 单播给手机）。
4. App 正式名称与 Bundle ID。

## 6. 相关文档

- [PC2 UDP 协议速查](pc2-udp-protocol.md)
- [ADR-0001：iOS 传输方案](decisions/0001-ios-transport-broadcast-vs-unicast-relay.md)
