import Foundation

// MARK: - Enums

/// `sGameSessionState` low nibble (PC2 shared-memory game state enum).
public enum GameState: UInt8, Sendable {
    case exited = 0
    case frontEnd = 1
    case inGamePlaying = 2
    case inGamePaused = 3
    case inGameInMenuTimeTicking = 4
    case inGameRestarting = 5
    case inGameReplay = 6
    case frontEndReplay = 7
}

/// `sGameSessionState` high nibble.
public enum SessionState: UInt8, Sendable {
    case invalid = 0
    case practice = 1
    case test = 2
    case qualify = 3
    case formationLap = 4
    case race = 5
    case timeAttack = 6
    case unknown = 7
}

/// `sRaceStateFlags` bits 0–2.
public enum RaceState: UInt8, Sendable {
    case invalid = 0
    case notStarted = 1
    case racing = 2
    case finished = 3
    case disqualified = 4
    case retired = 5
    case dnf = 6
    case unknown = 7
}

// MARK: - Participant info

/// One 16-byte `sParticipantInfo` entry inside the telemetry packet
/// (`sParticipantInfo[56]` at offset 464).
public struct ParticipantInfo: Equatable, Sendable {
    /// Truncated world position; the low 2 bits of 1/4 m precision live in
    /// the high bits of `sectorByte`.
    public let worldPosition: SIMD3<Int16>
    /// Current lap distance in whole metres.
    public let currentLapDistance: UInt16
    /// Race position (1-based).
    public let racePosition: Int
    public let isActive: Bool
    public let lapsCompleted: Int
    /// High bit of `sLapsCompleted`: the participant's current lap was invalidated.
    public let isLapInvalidated: Bool
    /// Current lap number, starting at 1.
    public let currentLap: Int
    /// Current sector, 1...3 (low 3 bits of `sSector`).
    public let currentSector: Int
    /// Bit 3 of `sSector`: same class as the viewed participant.
    public let isSameClass: Bool
    /// Time of the most recently completed sector, or `nil` before the first one.
    public let lastSectorTime: TimeInterval?
    /// Raw `sSector` byte: low 3 bits sector, bit 3 same class,
    /// bits 4–5 z quarter-metre precision, bits 6–7 x quarter-metre precision.
    public let sectorByte: UInt8

    init(reader: PacketReader, offset: Int) {
        worldPosition = reader.vec3i16(offset)
        currentLapDistance = reader.u16(offset + 6)
        let positionByte = reader.u8(offset + 8)
        racePosition = Int(positionByte & 0x7F)
        isActive = positionByte & 0x80 != 0
        let completedByte = reader.u8(offset + 9)
        lapsCompleted = Int(completedByte & 0x7F)
        isLapInvalidated = completedByte & 0x80 != 0
        currentLap = Int(reader.u8(offset + 10))
        sectorByte = reader.u8(offset + 11)
        currentSector = Int(sectorByte & 0x07)
        isSameClass = sectorByte & 0x08 != 0
        lastSectorTime = validTime(reader.f32(offset + 12))
    }
}

// MARK: - Telemetry packet (1367 bytes, PC1-compatible format)

/// Decoded `Project CARS 2` telemetry packet in the `Project CARS 1` compatible
/// UDP mode (`UDP Protocol Version = Project CARS 1`).
///
/// Field offsets follow `docs/pc2-udp-protocol.md` §2.2–2.3, verified against
/// a real Practice capture.
public struct TelemetryPacket: Equatable, Sendable {
    // Header
    public let buildVersion: UInt16
    /// `payload[2] & 0x03` (always 0 for telemetry).
    public let packetTypeBits: UInt8
    /// `payload[2] >> 2`, 0...63 rolling counter shared with strings packets.
    public let sequence: UInt8
    public let gameState: GameState
    public let sessionState: SessionState

    // Participants
    public let viewedParticipantIndex: Int8
    public let numParticipants: Int8

    // Unfiltered inputs, normalised (-1...1 for steering, 0...1 otherwise)
    public let unfilteredThrottle: Float
    public let unfilteredBrake: Float
    public let unfilteredSteering: Float
    public let unfilteredClutch: Float

    // Race state flags (offset 10)
    public let raceStateFlags: UInt8
    public let lapsInEvent: UInt8

    // Timing (seconds; nil when the game reports a negative sentinel)
    public let bestLapTime: TimeInterval?
    /// Official time of the last completed lap. Updated on the frame the car
    /// crosses the line.
    public let lastLapTime: TimeInterval?
    /// Current lap elapsed time; `nil` until timing starts (out-lap).
    public let currentTime: TimeInterval?
    public let splitTimeAhead: Float
    public let splitTimeBehind: Float
    public let splitTime: Float
    public let eventTimeRemaining: TimeInterval?
    public let personalFastestLapTime: TimeInterval?
    public let worldFastestLapTime: TimeInterval?
    public let currentSector1Time: TimeInterval?
    public let currentSector2Time: TimeInterval?
    public let currentSector3Time: TimeInterval?
    public let fastestSector1Time: TimeInterval?
    public let fastestSector2Time: TimeInterval?
    public let fastestSector3Time: TimeInterval?
    public let personalFastestSector1Time: TimeInterval?
    public let personalFastestSector2Time: TimeInterval?
    public let personalFastestSector3Time: TimeInterval?
    public let worldFastestSector1Time: TimeInterval?
    public let worldFastestSector2Time: TimeInterval?
    public let worldFastestSector3Time: TimeInterval?

    // Flags / pit (raw bytes plus decoded accessors)
    public let joyPad: UInt16
    public let highestFlag: UInt8
    public let pitModeSchedule: UInt8

    // Car state
    public let oilTempCelsius: Int16
    public let oilPressureKPa: UInt16
    public let waterTempCelsius: Int16
    public let waterPressureKPa: UInt16
    public let fuelPressureKPa: UInt16
    public let carFlags: UInt8
    public let fuelCapacity: UInt8
    public let brake: Float
    public let throttle: Float
    public let clutch: Float
    public let steering: Float
    public let fuelLevel: Float
    /// Vehicle speed in metres per second.
    public let speed: Float
    public let rpm: UInt16
    public let maxRpm: UInt16
    /// -1 = reverse, 0 = neutral, 1... = forward gears.
    public let gear: Int
    public let numGears: Int
    public let boostAmount: UInt8
    public let enforcedPitStopLap: Int8
    public let crashState: UInt8
    public let odometerKm: Float

    // Vectors
    public let orientation: SIMD3<Float>
    public let localVelocity: SIMD3<Float>
    public let worldVelocity: SIMD3<Float>
    public let angularVelocity: SIMD3<Float>
    public let localAcceleration: SIMD3<Float>
    public let worldAcceleration: SIMD3<Float>
    public let extentsCentre: SIMD3<Float>

    // Wheels / tyres (index order: front-left, front-right, rear-left, rear-right)
    public let tyreFlags: [UInt8]
    public let terrain: [UInt8]
    public let tyreY: [Float]
    public let tyreRps: [Float]
    public let tyreSlipSpeed: [Float]
    public let tyreTemp: [UInt8]
    public let tyreGrip: [UInt8]
    public let tyreHeightAboveGround: [Float]
    public let tyreLateralStiffness: [Float]
    public let tyreWear: [UInt8]
    public let brakeDamage: [UInt8]
    public let suspensionDamage: [UInt8]
    public let brakeTempCelsius: [Int16]
    public let tyreTreadTemp: [UInt16]
    public let tyreLayerTemp: [UInt16]
    public let tyreCarcassTemp: [UInt16]
    public let tyreRimTemp: [UInt16]
    public let tyreInternalAirTemp: [UInt16]
    public let wheelLocalPositionY: [Float]
    public let rideHeight: [Float]
    public let suspensionTravel: [Float]
    public let suspensionVelocity: [Float]
    public let airPressure: [UInt16]

    // Extras / damage / weather
    public let engineSpeed: Float
    public let engineTorque: Float
    public let aeroDamage: UInt8
    public let engineDamage: UInt8
    public let ambientTemperature: Int8
    public let trackTemperature: Int8
    public let rainDensity: UInt8
    public let windSpeed: Int8
    public let windDirectionX: Int8
    public let windDirectionY: Int8

    /// All 56 participant slots. Unused slots are zero-filled.
    public let participants: [ParticipantInfo]
    public let trackLength: Float
    public let wings: [UInt8]
    public let dPad: UInt8

    // MARK: Derived values

    /// Race state, bits 0–2 of `raceStateFlags`.
    public var raceState: RaceState {
        RaceState(rawValue: raceStateFlags & 0x07) ?? .unknown
    }

    /// Bit 3 of `raceStateFlags` (`0x08`): current lap invalidated.
    public var isLapInvalidated: Bool {
        raceStateFlags & 0x08 != 0
    }

    /// Bit 4 (`0x10`): ABS active. Toggles rapidly under braking — this is
    /// not the lap-invalidated flag.
    public var isAntiLockActive: Bool {
        raceStateFlags & 0x10 != 0
    }

    /// Bit 5 (`0x20`): boost active.
    public var isBoostActive: Bool {
        raceStateFlags & 0x20 != 0
    }

    /// Low 3 bits of `sPitModeSchedule`.
    public var pitMode: UInt8 {
        pitModeSchedule & 0x07
    }

    /// High nibble of `sPitModeSchedule`.
    public var pitSchedule: UInt8 {
        (pitModeSchedule >> 4) & 0x0F
    }

    /// Low nibble of `sHighestFlag`: flag colour.
    public var flagColour: UInt8 {
        highestFlag & 0x0F
    }

    /// High nibble of `sHighestFlag`: flag reason.
    public var flagReason: UInt8 {
        (highestFlag >> 4) & 0x0F
    }

    public var speedKPH: Float {
        speed * 3.6
    }

    /// Decoded entry for the currently viewed participant, if the index is valid.
    public var viewedParticipant: ParticipantInfo? {
        let index = Int(viewedParticipantIndex)
        guard index >= 0, index < participants.count else { return nil }
        return participants[index]
    }

    public func participant(at index: Int) -> ParticipantInfo? {
        guard index >= 0, index < participants.count else { return nil }
        return participants[index]
    }

    public var trackLengthMeters: Float {
        trackLength
    }

    init(reader r: PacketReader) {
        buildVersion = r.u16(0)
        let typeByte = r.u8(2)
        packetTypeBits = typeByte & 0x03
        sequence = typeByte >> 2
        let stateByte = r.u8(3)
        gameState = GameState(rawValue: stateByte & 0x07) ?? .exited
        sessionState = SessionState(rawValue: (stateByte >> 4) & 0x07) ?? .unknown

        viewedParticipantIndex = r.i8(4)
        numParticipants = r.i8(5)

        unfilteredThrottle = normalizedByte(r.u8(6))
        unfilteredBrake = normalizedByte(r.u8(7))
        unfilteredSteering = normalizedSteering(r.i8(8))
        unfilteredClutch = normalizedByte(r.u8(9))

        raceStateFlags = r.u8(10)
        lapsInEvent = r.u8(11)

        bestLapTime = validTime(r.f32(12))
        lastLapTime = validTime(r.f32(16))
        currentTime = validTime(r.f32(20))
        splitTimeAhead = r.f32(24)
        splitTimeBehind = r.f32(28)
        splitTime = r.f32(32)
        eventTimeRemaining = validTime(r.f32(36))
        personalFastestLapTime = validTime(r.f32(40))
        worldFastestLapTime = validTime(r.f32(44))
        currentSector1Time = validTime(r.f32(48))
        currentSector2Time = validTime(r.f32(52))
        currentSector3Time = validTime(r.f32(56))
        fastestSector1Time = validTime(r.f32(60))
        fastestSector2Time = validTime(r.f32(64))
        fastestSector3Time = validTime(r.f32(68))
        personalFastestSector1Time = validTime(r.f32(72))
        personalFastestSector2Time = validTime(r.f32(76))
        personalFastestSector3Time = validTime(r.f32(80))
        worldFastestSector1Time = validTime(r.f32(84))
        worldFastestSector2Time = validTime(r.f32(88))
        worldFastestSector3Time = validTime(r.f32(92))

        joyPad = r.u16(96)
        highestFlag = r.u8(98)
        pitModeSchedule = r.u8(99)

        oilTempCelsius = r.i16(100)
        oilPressureKPa = r.u16(102)
        waterTempCelsius = r.i16(104)
        waterPressureKPa = r.u16(106)
        fuelPressureKPa = r.u16(108)
        carFlags = r.u8(110)
        fuelCapacity = r.u8(111)
        brake = normalizedByte(r.u8(112))
        throttle = normalizedByte(r.u8(113))
        clutch = normalizedByte(r.u8(114))
        steering = normalizedSteering(r.i8(115))
        fuelLevel = r.f32(116)
        speed = r.f32(120)
        rpm = r.u16(124)
        maxRpm = r.u16(126)
        let gearByte = r.u8(128)
        let rawGear = gearByte & 0x0F
        gear = rawGear == 0x0F ? -1 : Int(rawGear)
        numGears = Int((gearByte >> 4) & 0x0F)
        boostAmount = r.u8(129)
        enforcedPitStopLap = r.i8(130)
        crashState = r.u8(131)
        odometerKm = r.f32(132)

        orientation = r.vec3(136)
        localVelocity = r.vec3(148)
        worldVelocity = r.vec3(160)
        angularVelocity = r.vec3(172)
        localAcceleration = r.vec3(184)
        worldAcceleration = r.vec3(196)
        extentsCentre = r.vec3(208)

        tyreFlags = r.bytes4(220)
        terrain = r.bytes4(224)
        tyreY = r.floats4(228)
        tyreRps = r.floats4(244)
        tyreSlipSpeed = r.floats4(260)
        tyreTemp = r.bytes4(276)
        tyreGrip = r.bytes4(280)
        tyreHeightAboveGround = r.floats4(284)
        tyreLateralStiffness = r.floats4(300)
        tyreWear = r.bytes4(316)
        brakeDamage = r.bytes4(320)
        suspensionDamage = r.bytes4(324)
        brakeTempCelsius = r.i16s4(328)
        tyreTreadTemp = r.u16s4(336)
        tyreLayerTemp = r.u16s4(344)
        tyreCarcassTemp = r.u16s4(352)
        tyreRimTemp = r.u16s4(360)
        tyreInternalAirTemp = r.u16s4(368)
        wheelLocalPositionY = r.floats4(376)
        rideHeight = r.floats4(392)
        suspensionTravel = r.floats4(408)
        suspensionVelocity = r.floats4(424)
        airPressure = r.u16s4(440)

        engineSpeed = r.f32(448)
        engineTorque = r.f32(452)
        aeroDamage = r.u8(456)
        engineDamage = r.u8(457)
        ambientTemperature = r.i8(458)
        trackTemperature = r.i8(459)
        rainDensity = r.u8(460)
        windSpeed = r.i8(461)
        windDirectionX = r.i8(462)
        windDirectionY = r.i8(463)

        var decodedParticipants: [ParticipantInfo] = []
        decodedParticipants.reserveCapacity(56)
        for index in 0..<56 {
            decodedParticipants.append(ParticipantInfo(reader: r, offset: 464 + index * 16))
        }
        participants = decodedParticipants

        trackLength = r.f32(1360)
        wings = [r.u8(1364), r.u8(1365)]
        dPad = r.u8(1366)
    }
}

// MARK: - Strings packets

/// `Participant Info Strings` packet (1347 bytes, packet type 1).
/// Sent roughly every 10 seconds; car/track fields may be empty when the game
/// is in the front-end menu.
public struct ParticipantStringsPacket: Equatable, Sendable {
    public let buildVersion: UInt16
    public let packetTypeBits: UInt8
    public let sequence: UInt8
    public let carName: String
    public let carClassName: String
    public let trackLocation: String
    public let trackVariation: String
    public let driverNames: [String]
    public let fastestLapTimes: [Float]

    public var isEmpty: Bool {
        carName.isEmpty && carClassName.isEmpty && trackLocation.isEmpty && trackVariation.isEmpty && driverNames.isEmpty
    }

    init(reader r: PacketReader) {
        buildVersion = r.u16(0)
        let typeByte = r.u8(2)
        packetTypeBits = typeByte & 0x03
        sequence = typeByte >> 2
        carName = r.fixedString(3, length: 64)
        carClassName = r.fixedString(67, length: 64)
        trackLocation = r.fixedString(131, length: 64)
        trackVariation = r.fixedString(195, length: 64)
        driverNames = (0..<16)
            .map { r.fixedString(259 + $0 * 64, length: 64) }
            .filter { !$0.isEmpty }
        fastestLapTimes = (0..<16).map { r.f32(1283 + $0 * 4) }
    }
}

/// `Additional Participant Strings` packet (1028 bytes, packet type 2),
/// only sent when more than 16 participants are present.
public struct AdditionalParticipantStringsPacket: Equatable, Sendable {
    public let buildVersion: UInt16
    public let packetTypeBits: UInt8
    public let sequence: UInt8
    /// Offset in participant slots (16, 32, ...).
    public let offset: UInt8
    public let names: [String]

    init(reader r: PacketReader) {
        buildVersion = r.u16(0)
        let typeByte = r.u8(2)
        packetTypeBits = typeByte & 0x03
        sequence = typeByte >> 2
        offset = r.u8(3)
        names = (0..<16)
            .map { r.fixedString(4 + $0 * 64, length: 64) }
            .filter { !$0.isEmpty }
    }
}

// MARK: - Decoded packet

/// Result of decoding one UDP payload.
public enum DecodedPacket: Equatable, Sendable {
    case telemetry(TelemetryPacket)
    case participantStrings(ParticipantStringsPacket)
    case additionalParticipantStrings(AdditionalParticipantStringsPacket)
    /// Unknown length or mismatched type bits (e.g. PC2 native-protocol packets
    /// when the game is not in `Project CARS 1` compatible mode).
    case unsupported(size: Int)
}

// MARK: - Small array helpers

private extension PacketReader {
    func bytes4(_ offset: Int) -> [UInt8] {
        (0..<4).map { u8(offset + $0) }
    }

    func floats4(_ offset: Int) -> [Float] {
        (0..<4).map { f32(offset + $0 * 4) }
    }

    func i16s4(_ offset: Int) -> [Int16] {
        (0..<4).map { i16(offset + $0 * 2) }
    }

    func u16s4(_ offset: Int) -> [UInt16] {
        (0..<4).map { u16(offset + $0 * 2) }
    }
}
