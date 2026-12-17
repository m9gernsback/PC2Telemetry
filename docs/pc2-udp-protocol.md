# Project CARS 2 UDP 遥测协议速查

> **实测结论（2026-12-17，Quick Play → Practice 抓包）**
>
> 游戏内 `UDP Protocol Version` 选 **`Project CARS 1`** 时，PC2 实际发送的是 **PC1 兼容格式**：1367 字节 telemetry 包（约 60 Hz）+ 1347 字节字符串包（约每 10 s 一次），**不是**下面第 5 节的 PC2 原生包。该格式在 Practice 下可稳定提供完整圈速、分段、无效圈标记、车辆/赛道信息和 60 Hz 遥测，因此**当前 App 目标协议 = PC1 兼容格式**。
>
> 详细验证记录见 [captures/2026-12-17-practice-sakitto.md](captures/2026-12-17-practice-sakitto.md)，参考实现见 `tools/pc2_analyze.py`。

## 1. 游戏内设置

`Options → System`：

| 设置 | 推荐值 | 说明 |
| --- | --- | --- |
| Shared Memory | Off / 默认 | 仅 Windows 本机可用，iOS 用不到 |
| UDP Frequency | `1`（60 Hz） | 实测 `1` 时 telemetry 稳定在 60.0 包/秒 |
| UDP Protocol Version | `Project CARS 1` | 已实测可用（RS Dash / SRT 教程同样推荐）；`Project CARS 2` 原生格式未在 PC2 上实测 |

传输特征（实测 + 文档）：

- 固定 UDP 端口 **5606**，只以**全局广播**发出，不能指定目标 IP —— iOS 真机需要 multicast 授权或 PC 单播中继（见 ADR-0001）。
- 小端序、`#pragma pack(1)` 的定长 C 结构体；字符串定长、零填充 ASCII。
- 不保证有序/送达。PC1 兼容格式里包序号只有 6 bit（`packetType >> 2`，0–63 循环），本次 338 s 抓包中 telemetry 序号连续、无丢包。
- 两种协议格式可以按**包长度**直接区分，不会混淆：
  - PC1 兼容模式：`1367`（telemetry）/ `1347`（strings）/ `1028`（strings-additional）
  - PC2 原生模式：`556/559`、`308`、`1136`、`1059/1063`、`24`、`1040`、`1164/1452`

## 2. PC1 兼容模式（已实测，当前目标协议）

参考定义：SMS PC2 的 `projectcar1 UDP.hpp`（PC2 自带 PC1 兼容输出代码）与本次抓包逐字段核对。所有偏移从包首算起。

### 2.1 包分类与包头

| 长度 | 类型 (`payload[2] & 0x03`) | 名称 | 发送频率（实测） |
| ---: | ---: | --- | --- |
| 1367 | 0 | Telemetry | 每个 UDP tick（60 Hz） |
| 1347 | 1 | Participant Info Strings | 约每 10.0 s，菜单切换时也可能发 |
| 1028 | 2 | Additional Participant Strings（>16 人时） | 未出现（单人） |

前 4 字节：

| 偏移 | 类型 | 字段 | 说明 |
| ---: | --- | --- | --- |
| 0 | u16 | `sBuildVersionNumber` | 实测 `1108` |
| 2 | u8 | `sPacketType` | `type | (sequence << 2)`：低 2 位是包类型，高 6 位是 0–63 循环序号。**不能把整个字节当类型用** |
| 3 | u8 | `sGameSessionState` | 低 4 位 gameState，高 4 位 sessionState（见 §2.5） |

> 注意：1347 字节包与 telemetry 共用同一个 `mCount` 序号但不递增它，所以抓包里看到 strings 包与前一帧序号相同是正常的。

### 2.2 Telemetry（1367 字节）

| 偏移 | 类型 | 字段 | 说明 |
| ---: | --- | --- | --- |
| 0–3 | — | 见 §2.1 包头 | |
| 4 | s8 | `sViewedParticipantIndex` | 本地玩家在 participant 数组的索引；菜单里为 -1 |
| 5 | s8 | `sNumParticipants` | 参与者数量；菜单里为 -1 |
| 6 / 7 / 8 / 9 | u8 / u8 / s8 / u8 | `sUnfilteredThrottle` / `Brake` / `Steering` / `Clutch` | 原始输入 |
| 10 | u8 | `sRaceStateFlags` | 见 §2.5 |
| 11 | u8 | `sLapsInEvent` | 实测 Practice 恒为 0 |
| 12 | f32 | `sBestLapTime` | 本场最佳圈（秒）；无效为 `-1.0` |
| 16 | f32 | `sLastLapTime` | **上一圈官方时间**（秒）；无效为 `-1.0` |
| 20 | f32 | `sCurrentTime` | **当前圈已用时间**（秒）；计时未开始时为 `-1.0` |
| 24 / 28 / 32 | f32 | `sSplitTimeAhead` / `Behind` / `SplitTime` | 差距 |
| 36 | f32 | `sEventTimeRemaining` | 实测恒为 `-1.0` |
| 40 / 44 | f32 | `sPersonalFastestLapTime` / `sWorldFastestLapTime` | 实测恒为 `-1.0`（Practice 离线） |
| 48 / 52 / 56 | f32 | `sCurrentSector1/2/3Time` | 当前圈各分段：进行中的分段递增，已完成的冻结；**过线后的新圈里 S2/S3 残留上一圈值**，直到本圈该分段开始 |
| 60 / 64 / 68 | f32 | `sFastestSector1/2/3Time` | 过线后才更新为上一圈分段（实测过线帧变为 44.228 / 55.982 / 35.811） |
| 72–92 | f32×6 | `sPersonalFastestSector*` / `sWorldFastestSector*` | 实测 `-1.0` |
| 96 | u16 | `sJoyPad` | 手柄位掩码 |
| 98 | u8 | `sHighestFlag` | 旗语：`colour | (reason << 4)`，实测 0 |
| 99 | u8 | `sPitModeSchedule` | `pitMode | (pitSchedule << 4)`（低 3 位 pit mode：3=出站，4=在车库） |
| 100 / 102 / 104 / 106 / 108 | s16 / u16 / s16 / u16 / u16 | 油温水温油压等 | |
| 110 | u8 | `sCarFlags` | bit0 大灯，bit1 引擎，bit2 警告，bit3 限速器，bit4 ABS，bit5 手刹，bit6 TCS，bit7 SCS |
| 111 | u8 | `sFuelCapacity` | |
| 112 / 113 / 114 / 115 | u8 / u8 / u8 / s8 | `sBrake` / `sThrottle` / `sClutch` / `sSteering` | 0–255 / 0–255 / 0–255 / -128–127 |
| 116 | f32 | `sFuelLevel` | 升 |
| 120 | f32 | `sSpeed` | **m/s**（×3.6 = km/h） |
| 124 / 126 | u16 | `sRpm` / `sMaxRpm` | 实测最高 7996 |
| 128 | u8 | `sGearNumGears` | 低 4 位 = 挡位（`0x0F` = 倒挡），高 4 位 = 挡位数；实测 `0x84` = 4 挡 / 8 速 |
| 129 | u8 | `sBoostAmount` | |
| 130 | s8 | `sEnforcedPitStopLap` | |
| 131 | u8 | `sCrashState` | |
| 132 | f32 | `sOdometerKM` | |
| 136 / 148 / 160 / 172 | f32×3 | `sOrientation` / `sLocalVelocity` / `sWorldVelocity` / `sAngularVelocity` | |
| 184 / 196 | f32×3 | `sLocalAcceleration` / `sWorldAcceleration` | 局部加速度可推 G 值 |
| 208 | f32×3 | `sExtentsCentre` | |
| 220 / 224 | u8×4 | `sTyreFlags[4]` / `sTerrain[4]` | |
| 228 / 244 / 260 | f32×4 | `sTyreY` / `sTyreRPS` / `sTyreSlipSpeed` | |
| 276 / 280 | u8×4 | `sTyreTemp` / `sTyreGrip` | |
| 284 / 300 | f32×4 | `sTyreHeightAboveGround` / `sTyreLateralStiffness` | |
| 316 / 320 / 324 | u8×4 | `sTyreWear` / `sBrakeDamage` / `sSuspensionDamage` | 0–255 |
| 328 | s16×4 | `sBrakeTempCelsius` | |
| 336 / 344 / 352 / 360 / 368 | u16×4 | `sTyreTreadTemp` / `LayerTemp` / `CarcassTemp` / `RimTemp` / `InternalAirTemp` | |
| 376 / 392 / 408 / 424 | f32×4 | `sWheelLocalPositionY` / `sRideHeight` / `sSuspensionTravel` / `sSuspensionVelocity` | |
| 440 | u16×4 | `sAirPressure` | |
| 448 / 452 | f32 | `sEngineSpeed` / `sEngineTorque` | |
| 456 / 457 | u8 | `sAeroDamage` / `sEngineDamage` | 0–255 |
| 458 / 459 | s8 | `sAmbientTemperature` / `sTrackTemperature` | ℃ |
| 460 | u8 | `sRainDensity` | 0–255 |
| 461 / 462 / 463 | s8 | `sWindSpeed` / `sWindDirectionX` / `sWindDirectionY` | |
| 464 | — | `sParticipantInfo[56]` | 每个 16 字节，见 §2.3 |
| 1360 | f32 | `sTrackLength` | 米；实测 5384.438 |
| 1364 / 1366 | u8×2 / u8 | `sWings` / `sDPad` | |

### 2.3 `sParticipantInfo`（16 字节 × 56，偏移 464 起）

| 相对偏移 | 类型 | 字段 | 说明 |
| ---: | --- | --- | --- |
| 0 | s16×3 | `sWorldPosition[3]` | 世界坐标截断为整数（高 2 位精度在 `sSector` 高位） |
| 6 | u16 | `sCurrentLapDistance` | 当前圈距离（整米，实测 0–5384） |
| 8 | u8 | `sRacePosition` | 低 7 位名次；bit7 = 是否活跃 |
| 9 | u8 | `sLapsCompleted` | 低 7 位已完成圈数；**bit7 = 该圈无效** |
| 10 | u8 | `sCurrentLap` | 当前圈号，从 1 开始（实测首圈=1，过线后=2） |
| 11 | u8 | `sSector` | 低 3 位 = 当前分段（1/2/3）；bit3 = 同组；bits4-5 = z 的 1/4 m 精度；bits6-7 = x 的 1/4 m 精度 |
| 12 | f32 | `sLastSectorTime` | 最近完成分段的用时（秒）；未完成过分段时为 `-123.0`，新分段开始时更新为上一分段官方值 |

### 2.4 字符串包

**Participant Info Strings（1347 字节，type 1）**

| 偏移 | 类型 | 字段 |
| ---: | --- | --- |
| 0–2 | — | build u16 + packetType u8（`1 | seq<<2`） |
| 3 | char[64] | `sCarName`（实测 `Porsche 911 Carrera S (992)`） |
| 67 | char[64] | `sCarClassName`（实测 `Road B`） |
| 131 | char[64] | `sTrackLocation`（实测 `Sakitto`） |
| 195 | char[64] | `sTrackVariation`（实测 `Grand Prix`） |
| 259 | char[16][64] | `sName`（第 0 项为本地玩家名，实测 `cailum`） |
| 1283 | f32[16] | `sFastestLapTime` |

- 实测约每 10.0 s 发一次（37 次 / 338 s）。**菜单切换时会发出车辆/赛道字段为空的包**（本次 2 个），解码时应保留最近一次非空值。
- 没有 translated 名称字段。

**Additional Participant Strings（1028 字节，type 2）**（>16 人时使用，本次未出现）：build u16 @0，packetType @2（`2 | seq<<2`），`sOffset` @3（按 16 递增，首个包为 16），`sName[16][64]` @4。

### 2.5 位域与枚举

- **`sGameSessionState`（offset 3）**：`gameState = byte & 0x07`，`sessionState = (byte >> 4) & 0x07`
  - gameState：0 EXITED、1 FRONT_END、2 INGAME_PLAYING、3 INGAME_PAUSED、4 INGAME_INMENU_TIME_TICKING、5 INGAME_RESTARTING、6 INGAME_REPLAY、7 FRONT_END_REPLAY
  - sessionState：0 INVALID、1 PRACTICE、2 TEST、3 QUALIFY、4 FORMATION_LAP、5 RACE、6 TIME_ATTACK
  - 实测：`0x01` = 菜单（FRONT_END / INVALID）；`0x12` = 在赛道上练习（INGAME_PLAYING / PRACTICE）；`0x11` 在进入/退出赛道时有 12 帧过渡
- **`sRaceStateFlags`（offset 10）**（来自 PC2 输出代码）：

  | 位 | 含义 |
  | --- | --- |
  | bits 0–2 | raceState：0 INVALID、1 NOT_STARTED、2 RACING、3 FINISHED、4 DISQUALIFIED、5 RETIRED、6 DNF |
  | bit 3 (`0x08`) | **本圈无效**（lapInvalidated，整圈保持） |
  | bit 4 (`0x10`) | ABS 工作中（antiLockActive，会随刹车高频切换，**不要当成无效圈**） |
  | bit 5 (`0x20`) | boostActive |

- **`sGearNumGears`（offset 128）**：低 4 位挡位（`0x0F` 倒挡），高 4 位挡位数。
- **`sRacePosition` / `sLapsCompleted` / `sSector`**：见 §2.3。

## 3. 计圈逻辑（按实测行为）

1. **上赛道判定**：`gameState == 2` 且 `sViewedParticipantIndex >= 0` 且 `sNumParticipants > 0`。
2. **计时开始前的出场阶段**：`sCurrentTime == -1.0`、`raceState == 1 (NOT_STARTED)`、lapInvalidated 置位，持续到第一次越过起跑线。本次 9.66 s 上赛道，175.74 s 才越线开始计时（166 s 出场/自由跑不计圈）。**不要为 `sCurrentTime <= 0` 的帧生成圈记录**。
3. **圈边界**：`sCurrentTime` 从上一帧的完整圈值（>3 s）骤降到接近 0（<2 s 且比上一帧小 1 s 以上）。本次过线帧：`136.018 → 0.025`。
4. **官方圈速**：`sLastLapTime` 在**过线同一帧**更新（本次由 `-1.0` 变为 `136.020`）；同时 `sBestLapTime` 更新。用 `sLastLapTime` 作为该圈圈速，不要用 `sCurrentTime` 峰值（136.018 有约 2 ms 误差）。
5. **分段**（关键时序）：
   - 游戏的分段计时器会**多走一帧**才冻结：S1 最后一帧为 44.236，进入 S2 的第一帧 `sCurrentSector1Time` 才定格为官方值 44.228，同时 `sCurrentSector2Time` 从 ~0.01 开始计时。
   - 所以 S1 在进入 sector 2 的第一帧采样，S2 在进入 sector 3 的第一帧采样；S3 用过线帧的 `sCurrentSector3Time`（35.811）。
   - 过线后的新圈里 `sCurrentSector2Time` / `sCurrentSector3Time` 仍是上一圈的残留值（55.982 / 35.811），只有 `sCurrentSector1Time` 归零重计；**只采当前 `sSector` 对应的那个计时字段**，避免把残留值写进新圈。
   - 本次 S1+S2+S3 = 44.228 + 55.982 + 35.811 = 136.021，官方圈速 136.020（分段精度 0.001，允许 ±0.002 的舍入差）。
6. **有效圈判定**：整圈任一帧 `sRaceStateFlags & 0x08` 或 participant `sLapsCompleted & 0x80` 置位 → 无效。本次：
   - 出场阶段一直无效（raceState=1 + bit3）；
   - 第 1 圈有效（中途 `0x02 ↔ 0x12` 只是 ABS 位 bit4 在变化）；
   - 第 2 圈在 +12.28 s 处 flags 变为 `0x0A`（RACING + invalidated），随后 331.70 s 回到菜单，圈未完成 → 丢弃。
7. **会话结束/中断**：离开 `gameState == 2`（回菜单、暂停）时，未完成圈记录为 discarded，不写入圈列表。

其他实测细节：

- `sCurrentLap`（participant offset 10）从 1 开始，每次过线 +1；可作为圈号显示，但边界检测仍以 `sCurrentTime` 骤降为准。
- `sLastSectorTime` 初始为 `-123.0`（不是 -1）。
- 计时字段无效值统一为 `-1.0`。
- 抓包时间戳有 3–4 ms 成对、再间隔 ~29 ms 的抖动（Windows 收包调度），实际包率 60.0 Hz；圈速/分段以游戏字段为准，不用接收时间戳计算。

## 4. 本地抓包格式 `.pc2rec`

`tools/pc2_capture.py` 产出，`tools/pc2_analyze.py` 离线分析：

```text
magic:   8 bytes  "PC2REC01"
record*: u32 LE   ts_ms     从首个包起的毫秒数（接收端单调时钟）
         u16 LE   payload_len
         bytes    payload_len 字节的原始 UDP 负载（未改动）
```

- 可选 gzip 压缩（`.pc2rec.gz`），读取端按 gzip 魔数 `1f 8b` 自动识别。
- 只存原始负载，解码逻辑全部放在解码器/`TelemetryCore` 中，保证回放与实时走同一条解析路径。

## 5. PC2 原生协议（备选，未在 PC2 上实测）

当 `UDP Protocol Version = Project CARS 2` 时发送，定义来自 `SMS_UDP_Definitions_v2_Patch5` 与 ams2-telemetry 的布局表。如果以后要切到原生协议（更多包类型、显式 localParticipantIndex 等），先按 M0 同样方式抓包验证 `timings` / `timeStats` 在 Practice 下的行为。

包长度：type 0 = 556/559，1 = 308，2 = 1136，3 = 1059/1063，4 = 24，7 = 1040，8 = 1164/1452。12 字节包头：`mPacketNumber u32, mCategoryPacketNumber u32, mPartialPacketIndex u8, mPartialPacketNumber u8, mPacketType u8, mPacketVersion u8`。

### 5.1 Timings（type 3，1059 / 1063 字节）

| 偏移 | 类型 | 字段 |
| ---: | --- | --- |
| 12 | i8 | `sNumParticipants` |
| 13 | u32 | `sParticipantsChangedTimestamp` |
| 17 | f32 | `sEventTimeRemaining` |
| 21 / 25 / 29 | f32 | `sSplitTimeAhead` / `sSplitTimeBehind` / `sSplitTime` |
| 33 | sParticipantInfo[32] | 每项 32 字节 |
| 1057 | u16 | `sLocalParticipantIndex` |
| 1059 | u32 | `sTickCount`（仅 1063 长度有） |

`sParticipantInfo`（32 字节）：`sWorldPosition i16@0`、`sOrientation i16@6`、`sCurrentLapDistance u16@12`、`sRacePosition u8@14`（`&0x7F` 名次，bit7 活跃）、`sSector u8@15`（`&0x07` 分段，高位为 x/z 1/4 m 精度）、`sHighestFlag u8@16`、`sPitModeSchedule u8@17`、`sCarIndex u16@18`、`sRaceState u8@20`（`&0x7F` 状态，bit7 圈无效）、`sCurrentLap u8@21`、`sCurrentTime f32@22`、`sCurrentSectorTime f32@26`、`sMPParticipantIndex u16@30`。

### 5.2 Time Stats（type 7，1040 字节）

`参与者变化时间戳 u32@12`，`sParticipantStatsInfo[32]` 从 16 开始，每项 32 字节：`sFastestLapTime f32@0`、`sLastLapTime f32@4`、`sLastSectorTime f32@8`、`sFastestSector1/2/3Time f32@12/16/20`、`sParticipantOnlineRep u32@24`、`sMPParticipantIndex u16@28`。

### 5.3 Race Definition（type 1，308 字节）

`f32`：世界最快圈@12、个人最快圈@16、个人最快 S1/S2/S3@20/24/28、世界最快 S1/S2/S3@32/36/40、`sTrackLength@44`；`char[64]`：`sTrackLocation@48`、`sTrackVariation@112`、`sTranslatedTrackLocation@176`、`sTranslatedTrackVariation@240`；`u16 sLapsTimeInEvent@304`（bit15 = 计时赛）；`i8 sEnforcedPitStopLap@306`。

### 5.4 Game State（type 4，24 字节）

`mBuildVersionNumber u16@12`、`mGameState u8@14`（`&0x07` 游戏状态，`>>4` 会话状态）、`sAmbientTemperature i8@15`、`sTrackTemperature i8@16`、`sRainDensity u8@17`、`sSnowDensity u8@18`、`sWindSpeed i8@19`、`sWindDirectionX/Y i8@20/21`。

### 5.5 Telemetry（type 0，556 / 559 字节）关键偏移

`viewedParticipantIndex i8@12`、`brake u8@29`、`throttle u8@30`、`clutch u8@31`、`fuelLevel f32@32`、`speed f32@36`（m/s）、`rpm u16@40`、`maxRpm u16@42`、`steering i8@44`、`gearNumGears u8@45`（低 4 位挡位，`0xF` 倒挡；高 4 位挡位数）、`localAcceleration f32×3@100`、`tyreTemp u8×4@176`、`engineSpeed f32@360`、`engineTorque f32@364`、`tickCount u32@555`（仅 559 长度有）。

## 6. 待实测清单

PC1 兼容模式已确认：

- [x] Quick Play → Practice 下 60 Hz 遥测持续发送，圈速/分段/无效标记可用
- [x] 包长度与类型识别（1367 / 1347）
- [x] `sCurrentTime` 过线骤降行为、`sLastLapTime` 同帧更新
- [x] 分段冻结时序与新圈残留值
- [x] 无效圈时 `sRaceStateFlags` bit3 / `sLapsCompleted` bit7 的行为
- [x] 出场圈：计时未开始时 `sCurrentTime = -1`

仍需补充抓包验证：

- [ ] 连续多个**有效**圈：`sBestLapTime` 何时刷新、是否出现连续无效圈后再次有效
- [ ] 进站 / 回场圈（pit mode 3/4 变化）对计时和圈号的影响
- [ ] 暂停、回放、退出再进入会话时的字段行为与会话切分
- [ ] 多人 / AI 对手时 participant 数组与 strings-additional（1028）包
- [ ] 若切换到 `Project CARS 2` 原生协议：Practice 下 type 3 / 7 是否同样及时更新（决定是否需要第二套解码器）

## 7. 来源

- PC2 自带 PC1 兼容输出参考代码 `projectcar1 UDP.hpp`（SMS，经 bobbythehuman/Project-Cars-2-Telemetry 镜像）— PC1 格式偏移与位域的直接依据
- 本次真实抓包 `captures/practice.pc2rec` 与 [验证记录](captures/2026-12-17-practice-sakitto.md) — PC1 行为与时序依据
- SMS `SMS_UDP_Definitions.hpp`（v2 Patch 5）+ [ams2-telemetry protocol.md / layouts.ts](https://github.com/chris-r-uol/ams2-telemetry/blob/main/docs/protocol.md) — PC2 原生格式
- [RS Dash Project CARS 2 设置](https://www.rsdash.com/rs-dash-pcars2)、[SRT Project CARS 2](https://srt-app.com/games/PCARS2/)
