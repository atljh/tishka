import Foundation

/// The microphone, as the menu and the mute shortcut see it.
public enum MicState: String, Sendable, Equatable {
    case on, muted
    /// There is no input device, or it has neither a mute switch nor a level that can be set
    /// (AirPods, many USB microphones).
    case unavailable

    /// What to say after a toggle.
    public var line: String {
        switch self {
        case .on: tr("Mic on", "Микрофон включён")
        case .muted: tr("Mic muted", "Микрофон выключен")
        case .unavailable: tr("Can't mute this mic", "Этот микрофон не выключить")
        }
    }

    /// `line` as a nudge for the island. Posted directly, so a focus block does not hold it back.
    public var event: IslandEvent { IslandEvent(session: SessionID.ambient, text: line, icon: .mic) }
}

/// What the default input device says about itself. A control that is missing, or cannot be set, is nil.
public struct MicReading: Sendable, Equatable {
    /// The device's own mute switch.
    public var muted: Bool?
    /// Its input level, 0…1.
    public var level: Double?

    public init(muted: Bool?, level: Double?) { self.muted = muted; self.level = level }

    /// Muted by its switch, or by a level of zero (which is how other apps mute it).
    public var state: MicState {
        if muted == nil, level == nil { return .unavailable }
        return muted == true || level == 0 ? .muted : .on
    }

    /// What to set to flip `state`. A real mute keeps the level; a device without the switch is
    /// turned down to zero and `remember` holds the level to come back to.
    public struct Change: Sendable, Equatable {
        public var muted: Bool?
        public var level: Double?
        public var remember: Double?
    }

    /// - Parameter savedLevel: the level remembered at the last mute by turning down.
    /// - Returns: nil when the device cannot be muted at all.
    public func toggled(savedLevel: Double?) -> Change? {
        switch state {
        case .unavailable:
            return nil
        case .muted:
            // Undo whichever way it was muted; a level of zero comes back to what it was, or to three quarters.
            return Change(muted: muted == true ? false : nil, level: level == 0 ? (savedLevel.flatMap { $0 > 0 ? $0 : nil } ?? 0.75) : nil)
        case .on:
            if muted != nil { return Change(muted: true) }
            return Change(level: 0, remember: level)
        }
    }
}
