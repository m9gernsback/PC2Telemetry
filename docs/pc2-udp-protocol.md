# Project CARS 2 UDP 遥测协议速查

> 依据：SMS `SMS_UDP_Definitions.hpp`（v2 Patch 5）+ [ams2-telemetry layouts.ts](https://github.com/chris-r-uol/ams2-telemetry/blob/main/src/shared/protocol/layouts.ts) 交叉核对。
> 标注 **待实测** 的条目需要在 M0 阶段用真实抓包确认，不要直接写死进解码器。

## 1. 游戏内设置

`Options → System`：

| 设置 | 取值 | 说明 |
| --- | --- | --- |
| Shared Memory | `Project CARS 2` / Off | 仅 Windows 本机可用，iOS 用不到 |
| UDP Frequency | `1` = 60 Hz，`2` = 50 Hz，`3` = 40 Hz，`4` = 30 Hz，`5` = 20 Hz … `9` = 1 Hz，`Off` | 每个 UDP tick 发送 telemetry + timings |
| UDP Protocol Version | `Project CARS 2`（原生）/ `Project CARS 1`（兼容格式） | 本仓库首选原生；RS Dash 教程选 PC1，见 §7 |

传输特征：

- 固定端口 **5606**，只以**全局网络广播**方式发出，不能指定目标 IP（这也是 iOS 真机需要 multicast 授权或 PC 中继的原因）。
- 所有包都是小端序、`#pragma pack(1)` 的定长 C 结构体，字符串为定长、零填充的 ASCII。
- 某些包会分片（`partialPacketIndex` / `partialPacketNumber`），`partialPacketNumber` 等于总分片数，最后一帧为 `total - 1`（待实测确认类型 8）。
- 不保证有序、不保证送达；`packetNumber`（u32，按 tick 递增）可用于丢包统计和去重。

## 2. 包头（所有包，12 字节）

| 偏移 | 类型 | 字段 | 说明 |
| ---: | --- | --- | --- |
| 0 | u32 | `mPacketNumber` | 全局包序号，每个 tick 递增 |
| 4 | u32 | `mCategoryPacketNumber` | 同一 `packetType` 内的序号 |
| 8 | u8 | `mPartialPacketIndex` | 分片索引 |
| 9 | u8 | `mPartialPacketNumber` | 分片总数 |
| 10 | u8 | `mPacketType` | 包类型 |
| 11 | u8 | `mPacketVersion` | 该类型包的版本号 |

## 3. 包类型（PC2 原生协议）

| type | 名称 | 长度 (bytes) | 发送时机 | 用途 |
| ---: | --- | ---: | --- | --- |
| 0 | Telemetry | 556 或 559（带 `sTickCount`） | 每个 UDP tick | 当前视角车辆物理/输入 |
| 1 | Race Definition | 308 | 变化时 | 赛道名、长度、个人/世界纪录 |
| 2 | Participants | 1136 | 变化时 | 参与者名字（16 人/包） |
| 3 | Timings | 1059 或 1063（带 `sTickCount`） | 每个 UDP tick | 每人圈号、当前圈时间、分段、圈无效位 |
| 4 | Game State | 24 | 菜单 5 s / 比赛中 10 s / 状态切换 | 游戏状态、会话类型、天气 |
| 5 | Weather State | — | 不单独发送（并入 type 4） | — |
| 7 | Time Stats | 1040 | 进出比赛时、每次有人过分段 | 每人最快圈、**上一圈官方时间**、各分段 |
| 8 | Vehicle Names / Class Names | 1164 / 1452 | 变化时 | 车型名称、组别名称（分片发送） |

长度差异：PC2 Patch 5 的 telemetry 末尾有 `sTickCount`（559），timings 末尾有 `sTickCount`（1063）；部分实现/早期版本为 556 / 1059。**解码器按实际长度兼容两种。**

## 4. 计圈关键包字节偏移

偏移均从包首（含 12 字节头）算起，结构体 `#pragma pack(1)`，直接按偏移读取，不要依赖 Swift 结构体内存布局。

### 4.1 Timings（type 3，1059 / 1063 字节）——每 tick 实时圈速

| 偏移 | 类型 | 字段 | 说明 |
| ---: | --- | --- | --- |
| 12 | i8 | `sNumParticipants` | 参与者数量 |
| 13 | u32 | `sParticipantsChangedTimestamp` | 参与者变化时间戳 |
| 17 | f32 | `sEventTimeRemaining` | 剩余时间；-1 无效；圈数赛为 `-1 - 剩余圈数` |
| 21 | f32 | `sSplitTimeAhead` | 与前车差距 |
| 25 | f32 | `sSplitTimeBehind` | 与后车差距 |
| 29 | f32 | `sSplitTime` | — |
| 33 | — | `sParticipantInfo[32]` | 每个 32 字节，见下表 |
| 1057 | u16 | `sLocalParticipantIndex` | 本地玩家对应的 participant 数组下标 |
| 1059 | u32 | `sTickCount`（可选，仅 1063 长度有） | 游戏 tick |

`sParticipantInfo`（32 字节，相对偏移）：

| 相对偏移 | 类型 | 字段 | 说明 |
| ---: | --- | --- | --- |
| 0 | i16 | `sWorldPosition` | 世界坐标（部分） |
| 6 | i16 | `sOrientation` | 量化朝向 |
| 12 | u16 | `sCurrentLapDistance` | 当前圈距离（整米） |
| 14 | u8 | `sRacePosition` | `& 0x7F` 名次；bit7 = 是否活跃 |
| 15 | u8 | `sSector` | `& 0x07` 分段；高位（bit4-7）是 x/z 的 1/4 m 精度扩展 |
| 16 | u8 | `sHighestFlag` | 最高旗语：颜色 `>> 2`，原因 `& 0x03` |
| 17 | u8 | `sPitModeSchedule` | pit mode `& 0x07`，schedule `>> 3` |
| 18 | u16 | `sCarIndex` | `& 0x7FFF` 车辆索引；bit15 = 是否人类车手 |
| 20 | u8 | `sRaceState` | `& 0x7F` 比赛状态；**bit7 = 本圈已无效** |
| 21 | u8 | `sCurrentLap` | 当前圈号（0/1 起始语义 **待实测**） |
| 22 | f32 | `sCurrentTime` | 当前圈已用时间（秒），过线时归零 |
| 26 | f32 | `sCurrentSectorTime` | 当前分段已用时间（秒） |
| 30 | u16 | `sMPParticipantIndex` | 关联 type 2 的 `sIndex` |

### 4.2 Time Stats（type 7，1040 字节）——官方圈速来源

| 偏移 | 类型 | 字段 | 说明 |
| ---: | --- | --- | --- |
| 12 | u32 | `sParticipantsChangedTimestamp` | — |
| 16 | — | `sParticipantStatsInfo[32]` | 每个 32 字节，见下 |

`sParticipantStatsInfo`（32 字节，相对偏移）：

| 相对偏移 | 类型 | 字段 | 说明 |
| ---: | --- | --- | --- |
| 0 | f32 | `sFastestLapTime` | 该参与者最快圈 |
| 4 | f32 | `sLastLapTime` | 该参与者**上一圈官方时间**（秒） |
| 8 | f32 | `sLastSectorTime` | 最近一个分段用时 |
| 12 | f32 | `sFastestSector1Time` | 最快 S1 |
| 16 | f32 | `sFastestSector2Time` | 最快 S2 |
| 20 | f32 | `sFastestSector3Time` | 最快 S3 |
| 24 | u32 | `sParticipantOnlineRep` | — |
| 28 | u16 | `sMPParticipantIndex` | 关联 type 2 的 `sIndex` |

- 只有值变化时才重发；同一圈过线后等待该包给出新的 `sLastLapTime`，作为这一圈的**权威圈速**。
- 数组下标是否等于 timings 的 `sLocalParticipantIndex`（还是必须靠 `sMPParticipantIndex` 匹配）**待实测**。
- 无效值（未完成过圈）可能是 `0`、`-1` 或很大的哨兵值，**待实测**。

### 4.3 Race Definition（type 1，308 字节）——赛道与纪录

| 偏移 | 类型 | 字段 |
| ---: | --- | --- |
| 12 | f32 | `sWorldFastestLapTime` |
| 16 | f32 | `sPersonalFastestLapTime` |
| 20 / 24 / 28 | f32 | 个人最快 S1 / S2 / S3 |
| 32 / 36 / 40 | f32 | 世界最快 S1 / S2 / S3 |
| 44 | f32 | `sTrackLength`（米） |
| 48 | char[64] | `sTrackLocation` |
| 112 | char[64] | `sTrackVariation` |
| 176 | char[64] | `sTranslatedTrackLocation` |
| 240 | char[64] | `sTranslatedTrackVariation` |
| 304 | u16 | `sLapsTimeInEvent`（bit15 = 计时赛，值为圈数或 ×5 分钟） |
| 306 | i8 | `sEnforcedPitStopLap` |

### 4.4 Game State（type 4，24 字节）

| 偏移 | 类型 | 字段 | 说明 |
| ---: | --- | --- | --- |
| 12 | u16 | `mBuildVersionNumber` | — |
| 14 | u8 | `mGameState` | `& 0x07` 游戏状态；`>> 4` 会话状态（菜单/练习/比赛等） |
| 15 | i8 | `sAmbientTemperature` | 环境温度 ℃ |
| 16 | i8 | `sTrackTemperature` | 赛道温度 ℃ |
| 17 | u8 | `sRainDensity` | 降雨 |
| 18 | u8 | `sSnowDensity` | 降雪 |
| 19 | i8 | `sWindSpeed` | — |
| 20 / 21 | i8 | `sWindDirectionX` / `sWindDirectionY` | — |

### 4.5 Telemetry（type 0，556 / 559 字节）——回看曲线用字段

| 偏移 | 类型 | 字段 | 换算 |
| ---: | --- | --- | --- |
| 12 | i8 | `sViewedParticipantIndex` | 当前视角参与者下标 |
| 29 / 30 / 31 | u8 | `sBrake` / `sThrottle` / `sClutch` | 0–255 |
| 32 | f32 | `sFuelLevel` | 升 |
| 36 | f32 | `sSpeed` | **m/s**（×3.6 = km/h） |
| 40 / 42 | u16 | `sRpm` / `sMaxRpm` | rpm |
| 44 | i8 | `sSteering` | -128…127 |
| 45 | u8 | `sGearNumGears` | 低 4 位 = 挡位（`0xF` 倒挡），高 4 位 = 挡位数 |
| 100 | f32×3 | `sLocalAcceleration` | 局部坐标加速度，可推 G 值 |
| 176 | u8×4 | `sTyreTemp` | 四轮轮胎温度 |
| 360 / 364 | f32 | `sEngineSpeed` / `sEngineTorque` | — |
| 555 | u32 | `sTickCount`（仅 559 长度有） | — |

其余字段（悬挂、轮胎磨损、油温等）完整偏移见 layouts.ts；M3 做曲线时按需补表。

## 5. 计圈逻辑要点

1. **圈边界**：每 tick 读本地玩家的 timings 条目，`sCurrentTime` 显著回落（过线归零）且 `sCurrentLapDistance` 回到 0 附近、或 `sCurrentLap` 递增时，判定完成一圈。不要只看 `sCurrentLap` 变化（起始圈/进站/回放时可能不按预期递增）。
2. **官方圈速**：过线后监视 type 7 本地玩家条目，`sLastLapTime` 变成新的正值即与该圈配对；配对成功标记 `source = .official`。若超时（例如 2 s）没等到，用两次边界的单调时钟差值兜底，标记 `source = .estimated`。
3. **分段**：在 timings 里 `sSector` 变化瞬间记录 `sCurrentTime` 得到 S1/S2；S3 = 官方圈速 − S1 − S2（或用过线帧的 `sCurrentSectorTime`）。
4. **无效圈**：过线前任意一帧 `sRaceState` bit7 置位，则该圈 `invalid = true`；不计入最佳圈，但保留记录。
5. **出场圈 / 回场圈**：会话开始后的第一圈、从 pit 出来的第一圈标记为 out-lap，不参与最佳圈；通过 `sPitModeSchedule` 辅助判断。
6. **回放 / 暂停**：`mGameState` 非比赛态或 `sCurrentTime` 长时间不变时暂停计圈状态机，避免产生垃圾圈。

## 6. 本地抓包格式 `.pc2rec`（`tools/pc2_capture.py` 产出）

```text
magic:   8 bytes  "PC2REC01"
record*: u32 LE   ts_ms     从首个包起的毫秒数（接收端单调时钟）
         u16 LE   payload_len
         bytes    payload_len 字节的原始 UDP 负载（未改动）
```

- 可选 gzip 压缩（`.pc2rec.gz`），读取端按 gzip 魔数 `1f 8b` 自动识别。
- 只存原始负载，解码逻辑全部放在 App/`TelemetryCore` 中，保证回放与实时走同一条解析路径。

## 7. `Project CARS 1` 协议版本（备选）

- 游戏内 `UDP Protocol Version = Project CARS 1` 发的是 PC1 世代的包格式，和本文的 PC2 原生包**完全不同**，需要另一套解码器。
- 但它被 RS Dash、SRT 等 App 长期验证可用，且这些教程明确要求选 `Project CARS 1`；SRT 还提到该模式下游戏"只在计时圈中才发送有用数据"。
- 因此 M0 的结论决定实现顺序：
  - 若 PC2 原生协议在 Quick Play → Practice 下能稳定拿到完整圈速和遥测 → 只做原生协议。
  - 若原生协议在 Practice 下缺数据或圈速不更新 → 增加 PC1 兼容解码器（或提示用户切到 PC2 原生再对比抓包）。

## 8. 待实测清单（M0）

- [ ] Quick Play → Practice 中 `UDP Protocol Version = Project CARS 2` 是否持续发送 type 0 / 3 / 7，圈速是否更新。
- [ ] 实际包长度：telemetry 556 还是 559，timings 1059 还是 1063。
- [ ] `sCurrentLap` 起始值（0 还是 1）、过线时 `sCurrentTime` / `sCurrentLapDistance` 的精确行为。
- [ ] type 7 中本地玩家条目的定位方式与 `sLastLapTime` 的更新时间差。
- [ ] 无效圈时 `sRaceState` bit7 的出现时机与重置时机。
- [ ] 出场圈 / 回场圈 / 暂停 / 回放时各字段表现。
- [ ] 类型 8（车名/组别）分片顺序与内容。

## 9. 来源

- SMS `SMS_UDP_Definitions.hpp`（v2 Patch 5）— 字段与偏移的原始定义
- [ams2-telemetry — protocol.md / layouts.ts](https://github.com/chris-r-uol/ams2-telemetry/blob/main/docs/protocol.md) — PC2/AMS2 共用协议的偏移表、位域解码与注意事项
- [MacManley/project-cars-2-udp](https://github.com/MacManley/project-cars-2-udp) — 包结构可读版本（部分偏移与 Patch 5 有出入，以 Patch 5 为准）
- [RS Dash Project CARS 2 设置](https://www.rsdash.com/rs-dash-pcars2)、[SRT Project CARS 2](https://srt-app.com/games/PCARS2/)
