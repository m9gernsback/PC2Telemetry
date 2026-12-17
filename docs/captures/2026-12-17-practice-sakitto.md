# 抓包验证记录：2026-12-17 Practice @ Sakitto GP

- 文件：`captures/practice.pc2rec`（27,477,117 字节，未提交到仓库）
- 分析工具：`python tools/pc2_analyze.py captures/practice.pc2rec`
- 游戏内协议设置：`UDP Protocol Version = Project CARS 1`（PC1 兼容格式，**不是** PC2 原生包）
- 结论：**PC1 兼容格式在 Quick Play → Practice 下可用**，60 Hz 遥测、官方圈速、分段、无效圈标记、车型/赛道/玩家名全部能从单一 telemetry 流得到；App 解码器按此格式实现。

## 1. 抓包概览

| 项目 | 值 |
| --- | --- |
| 时长 | 338.425 s（5:38.43） |
| datagram 总数 | 20,013（平均 59.1/s） |
| PC1 telemetry（1367 B，type 0） | 19,976，稳定 60.0 包/秒 |
| PC1 strings（1347 B，type 1） | 37，约每 10.01 s 一次（含菜单切换时的 2 个空字段包） |
| 字符串附加包（1028 B，type 2） | 0 |
| 序号连续性 | telemetry 的 6-bit 序号（`payload[2] >> 2`）连续递增，无丢包/乱序 |
| build | 1108 |
| 车辆 / 组别 | Porsche 911 Carrera S (992) / Road B |
| 赛道 / 布局 / 长度 | Sakitto / Grand Prix / 5384.438 m |
| 车手 | cailum（单人，`sNumParticipants = 1`） |

收包时间戳分布有 Windows 调度造成的抖动（约 3–4 ms 成对到达、再间隔 ~29 ms），但按 10 s 窗口统计包率均为 60.0/s；圈速和分段一律使用游戏字段，不用接收时间戳计时。

## 2. 时间线

| 时间 | 事件 |
| --- | --- |
| 0.00 – 9.54 s | 主菜单：`0x01`（FRONT_END / INVALID），`sViewedParticipantIndex = -1` |
| 9.57 – 9.66 s | 进入练习：`0x11` 过渡，`pitMode = 4`（在车库） |
| 9.66 – 175.74 s | 在赛道上，**计时未开始**：`sCurrentTime = -1.0`、`raceState = 1 (NOT_STARTED)`、lapInvalidated 置位；期间离开车库（pit 4→3→0）。共 166.1 s 不计圈 |
| 175.74 s | 第一次越过起跑线：`sCurrentTime` 从 `-1.0` 变为 `0.033`，`raceState = 2 (RACING)`，lapInvalidated 清零 |
| 175.74 – 311.76 s | **计时第 1 圈**，完整有效 |
| 311.76 s | 过线：`sCurrentTime` `136.018 → 0.025`，同一帧 `sLastLapTime = 136.020`、`sBestLapTime = 136.020` |
| 311.76 – 331.70 s | 第 2 圈进行中；324.03 s（本圈 +12.28 s）`sRaceStateFlags = 0x0A` → lapInvalidated 置位 |
| 331.70 – 332.05 s | 回菜单（`0x11` 过渡 → `0x01`），第 2 圈在 17.843 s 处中断 → 丢弃 |
| 332.05 – 338.43 s | 主菜单 |

## 3. 圈速结果

| 圈 | 状态 | 官方圈速 (`sLastLapTime`) | S1 | S2 | S3 | 分段和 | 帧数 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 有效 | **2:16.020** | 44.228 | 55.982 | 35.811 | 136.021 | 8,154 |
| 2 | 无效 + 未完成 | — | — | — | — | — | 丢弃于 17.843 s |

第 1 圈遥测统计：最高速度 255.2 km/h，最低 55.9 km/h，最高转速 7996 rpm，用到的挡位 0–5（2–5 挡为主）。

说明：S1+S2+S3 比官方圈速大 1 ms，三个分段各保留 1 ms 精度，属正常舍入差。

## 4. 已验证的字段行为（解码/计圈实现依据）

1. **协议是 PC1 兼容格式**：全部 1367 B（telemetry）+ 1347 B（strings），没有 12 字节 PC2 原生包头，也没有独立的 timings/timeStats 包；圈速、分段、无效标记都在 1367 B telemetry 内。
2. **`payload[2]` 不是纯类型**：`type = byte & 0x03`，`sequence = byte >> 2`（实测 1367 B 包低 2 位全为 0，1347 B 包全为 1，序号 0–63 循环）。strings 包不递增序号，所以相邻 strings/telemetry 序号相同属正常。
3. **`payload[3]` = gameState | sessionState << 4**：实测 `0x01` 菜单、`0x11` 过渡、`0x12` = INGAME_PLAYING(2) / PRACTICE(1)。
4. **`sCurrentTime` 在计时开始前为 `-1.0`**，首次过线后才从 0 开始计时；`sLastLapTime` / `sBestLapTime` 在过线同一帧更新，时间精确到毫秒。
5. **分段冻结晚一帧**：S1 最后一帧 44.236，进入 sector 2 的第一帧才定格为 44.228；S2 同理（最后一帧 55.987 → 定格 55.982）。进入新圈后 `sCurrentSector2Time` / `sCurrentSector3Time` 残留上一圈值，只有 `sCurrentSector1Time` 归零。
6. **无效圈位**：`sRaceStateFlags` bit3 (`0x08`)，同时 participant `sLapsCompleted` bit7 (`0x80`) 置位（第 2 圈 324.03 s 后两者同时出现，331.7 s 看到 `sLapsCompleted = 0x81`）。bit4 (`0x10`) 是 ABS 工作位，整圈随刹车高频切换（`0x02 ↔ 0x12`），**不是**无效圈。
7. **出场阶段一直是无效态**：`raceState = 1`、`lapInvalidated = 1`，直到首次过线。
8. **participant 数组**（`sViewedParticipantIndex = 0`）：`sCurrentLap` 1→2（从 1 起），`sSector` 低 3 位 1→2→3（高位是 x/z 精度和同组位），`sCurrentLapDistance` 0→5384，`sLastSectorTime` 在进入下一分段时更新为官方分段值（初始 `-123.0`）。
9. **字符串包**：偏移 3/67/131/195 分别是车名/组别/赛道/布局，259 起是 16×64 车手名；菜单切换时会发 2 个只含车手名、其余为空串的包，解码器需保留最近一次非空值。

## 5. 尚未覆盖的场景（下次抓包补充）

- 连续 2 个以上有效圈（观察 `sBestLapTime` 刷新、圈号递增、每圈分段残留）。
- 有效圈 → 无效圈 → 再有效圈的交替（验证无效位在过线帧清零）。
- 进站 / 回场圈（pit mode 3/4）与 `sCurrentTime` 的关系。
- 暂停、回放、重新开始会话、跳出赛道等情况下的字段行为。
- 多人 / AI 对手（participant 数组多人、strings-additional 1028 B 包）。
- （可选）`UDP Protocol Version = Project CARS 2` 原生协议抓包：确认 Practice 下是否同样及时，再决定要不要支持第二套解码器。

## 6. 复现命令

```bash
python tools/pc2_analyze.py captures/practice.pc2rec
# 预期输出：car Porsche 911 Carrera S (992) (Road B) / track Sakitto - Grand Prix
# lap 1: 2:16.020 [VALID], S1 44.228 | S2 55.982 | S3 35.811
# incomplete lap 2: discarded at 17.843 s (invalidated=True)
```

## 7. Swift `TelemetryCore` 交叉验证（2026-12-17）

- 实现：`Sources/TelemetryCore`（`PacketDecoder` / `LapTracker` / `CaptureFile` / `Replay`）+ `Sources/pc2replay` CLI。
- 命令：`swift run pc2replay captures/practice.pc2rec`（Windows 上先 `source tools/swift_env.sh`，并加 `--scratch-path` 指向 `%TEMP%`）。
- 输出与 `tools/pc2_analyze.py` 一致：19,976 telemetry + 37 strings；lap 1 = 2:16.020 `[VALID]`，S1 44.228 / S2 55.982 / S3 35.811，8154 帧，vmax 255.2 km/h，max rpm 7996，gears [0,1,2,3,4,5]；incomplete lap 2 = 17.843 s `(invalidated=true)`。
- 测试：`swift test` 14 个用例通过（含整段抓包回放 `CaptureReplayTests.testPracticeCaptureReplay`）。
