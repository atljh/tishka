import AppKit
import Carbon.HIToolbox
import TishkaCore

/// Global hot keys through Carbon's `RegisterEventHotKey`: the one public way to be given a key
/// in every app, and to keep it from that app, without the Accessibility permission.
///
/// Call `unregisterAll()` before letting go of the object (at quit): keys are not given back by themselves.
@MainActor public final class HotKeys {
    /// What takes a key from the system and gives it back. Tests pass their own, so that no test
    /// ever takes a real key away from whoever is at the keyboard.
    struct System {
        var register: @MainActor (_ key: HotKey, _ id: UInt32, _ exclusive: Bool) -> OpaquePointer?
        var unregister: @MainActor (OpaquePointer) -> Void
        /// macOS does something of its own with the key. It gives it to whoever asks all the same.
        var uses: @MainActor (HotKey) -> Bool = { _ in false }
    }

    private struct Holding {
        var id: UInt32
        var ref: OpaquePointer
    }

    /// Carbon reports a press as a number. A number is never used twice, so a press that was already
    /// on its way when its key was given back finds nobody, instead of the next owner of the number.
    private static var handlers: [UInt32: @MainActor () -> Void] = [:]
    private static var lastID: UInt32 = 0

    private let system: System
    private var held: [HotKey: Holding] = [:]
    /// Counts down to the limit of the confirm keys. nil while nobody holds them.
    private var release: Task<Void, Never>?
    /// The limit took the confirm keys back and nobody has released them since.
    private var limitRanOut = false

    /// Keys the system would not give us. The menu says so (`MenuState.refusedHotKeys`) instead of showing them.
    public private(set) var refused: Set<HotKey> = []

    public init() { system = .carbon }
    init(system: System) { self.system = system }

    /// Takes a key: from now on a press runs `handler` on the main actor and the app in front never sees it.
    /// Registering a key this object holds only replaces its handler.
    /// - Parameter exclusive: other apps that registered the same key stop hearing it while we hold it.
    ///   Without it the key is shared: macOS gives it to every app that asks, and each hears the press.
    /// - Returns: false when the system refuses. It refuses an exclusive key that another app holds
    ///   exclusively, and a key this app has registered already. It does not refuse a shared key that
    ///   another app has too, so that kind of clash cannot be seen from here.
    @discardableResult
    public func register(_ key: HotKey, exclusive: Bool = false, handler: @escaping @MainActor () -> Void) -> Bool {
        if let mine = held[key] {
            HotKeys.handlers[mine.id] = handler
            return true
        }
        HotKeys.lastID += 1
        let id = HotKeys.lastID
        guard let ref = system.register(key, id, exclusive) else {
            refused.insert(key)
            return false
        }
        held[key] = Holding(id: id, ref: ref)
        HotKeys.handlers[id] = handler
        refused.remove(key)
        return true
    }

    /// Takes a key only for as long as macOS has no use for it: call it again when that may have changed.
    public func registerIfFree(_ key: HotKey, handler: @escaping @MainActor () -> Void) {
        guard system.uses(key) else { register(key, handler: handler); return }
        unregister(key)
        refused.insert(key)
    }

    /// Gives a key back. A key that was refused stops being reported.
    public func unregister(_ key: HotKey) {
        refused.remove(key)
        guard let mine = held.removeValue(forKey: key) else { return }
        system.unregister(mine.ref)
        HotKeys.handlers[mine.id] = nil
    }

    /// Gives back every key this object holds. Call it at quit.
    public func unregisterAll() {
        release?.cancel()
        release = nil
        for key in Array(held.keys) + Array(refused) { unregister(key) }
    }

    /// Holds ⌘↩ (and Enter on the number pad) and ⌘⎋ while a "May I?" can be answered, or gives them back.
    /// `answer` gets true for Allow and false for Cancel. They are held exclusively: a press that means
    /// "allow" must reach nobody else. Returns false when a key could not be had; the card's buttons still work.
    /// - Parameter limit: the keys go back by themselves after this long, whatever became of the question,
    ///   so that ⌘↩ can never stay taken from every app. A little more than a question may last.
    ///   One hold has one limit, counted from the first `true`: holding again while they are held only
    ///   replaces `answer`, and once the limit has taken them back they are refused until a `false`.
    ///   So let go between two questions, or the second gets only what is left of the first one's time.
    @discardableResult
    public func holdConfirmKeys(_ on: Bool, limit: TimeInterval = 125, answer: @escaping @MainActor (Bool) -> Void = { _ in }) -> Bool {
        guard on else {
            limitRanOut = false
            giveBackConfirmKeys()
            return true
        }
        // Whoever still says "hold" after the limit has lost track of its question: it gets the keys back only by letting go first.
        guard !limitRanOut else { return false }
        let taken = [
            register(.allow, exclusive: true) { answer(true) },
            register(.allowKeypad, exclusive: true) { answer(true) },
            register(.cancel, exclusive: true) { answer(false) },
        ]
        if release == nil {
            release = Task { [weak self] in
                try? await Task.sleep(for: .seconds(limit))
                guard !Task.isCancelled, let self else { return }
                self.giveBackConfirmKeys()
                self.limitRanOut = true
            }
        }
        return !taken.contains(false)
    }

    private func giveBackConfirmKeys() {
        release?.cancel()
        release = nil
        for key in [HotKey.allow, .allowKeypad, .cancel] { unregister(key) }
    }

    /// A key we hold was pressed.
    static func fire(_ id: UInt32) { handlers[id]?() }
}

extension HotKeys.System {
    /// Marks a hot key as ours among whatever else reports presses to this process.
    static let signature: OSType = 0x5453_484B   // "TSHK"

    /// The real one. Its one callback is installed on first use and stays: it costs nothing until a key we hold is pressed.
    @MainActor static let carbon: HotKeys.System = {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == HotKeys.System.signature else { return OSStatus(eventNotHandledErr) }
            let id = key.id
            Task { @MainActor in HotKeys.fire(id) }
            return noErr
        }, 1, &pressed, nil, nil)

        return HotKeys.System(
            register: { key, id, exclusive in
                var ref: EventHotKeyRef?
                let status = RegisterEventHotKey(key.keyCode, key.carbonModifiers, EventHotKeyID(signature: signature, id: id),
                                                 GetEventDispatcherTarget(), exclusive ? OptionBits(kEventHotKeyExclusive) : 0, &ref)
                return status == noErr ? ref : nil
            },
            unregister: { UnregisterEventHotKey($0) },
            uses: { key in
                var list: Unmanaged<CFArray>?
                guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else { return false }
                return all.contains {
                    $0[kHISymbolicHotKeyEnabled as String] as? Bool == true && $0[kHISymbolicHotKeyCode as String] as? Int == Int(key.keyCode)
                        && $0[kHISymbolicHotKeyModifiers as String] as? Int == Int(key.carbonModifiers)
                }
            })
    }()
}

extension HotKey {
    /// Where the key sits on the keyboard, as Carbon numbers it.
    var keyCode: UInt32 {
        switch key {
        case .space: return UInt32(kVK_Space)
        case .m: return UInt32(kVK_ANSI_M)
        case .q: return UInt32(kVK_ANSI_Q)
        case .return: return UInt32(kVK_Return)
        case .keypadEnter: return UInt32(kVK_ANSI_KeypadEnter)
        case .escape: return UInt32(kVK_Escape)
        }
    }

    var carbonModifiers: UInt32 {
        var mask = 0
        if modifiers.contains(.control) { mask |= controlKey }
        if modifiers.contains(.option) { mask |= optionKey }
        if modifiers.contains(.shift) { mask |= shiftKey }
        if modifiers.contains(.command) { mask |= cmdKey }
        return UInt32(mask)
    }

    /// The same combination, as a menu row shows it.
    var menuKey: String {
        switch key {
        case .space: return " "
        case .m: return "m"
        case .q: return "q"
        case .return: return "\r"
        case .keypadEnter: return "\u{3}"
        case .escape: return "\u{1B}"
        }
    }

    var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.command) { flags.insert(.command) }
        return flags
    }
}
