import AppKit
import Carbon

/// Modifier keys eligible for accessibility-free double-tap global shortcuts.
enum TapModifier: String, CaseIterable, Equatable, Hashable, Sendable {
    case option
    case command

    var leftKeyCode: UInt16 {
        switch self {
        case .option: return 0x3A
        case .command: return 0x37
        }
    }

    var rightKeyCode: UInt16 {
        switch self {
        case .option: return 0x3D
        case .command: return 0x36
        }
    }

    var modifierFlag: NSEvent.ModifierFlags {
        switch self {
        case .option: return .option
        case .command: return .command
        }
    }

    var foreignModifierFlags: NSEvent.ModifierFlags {
        switch self {
        case .option: return [.command, .control, .shift]
        case .command: return [.option, .control, .shift]
        }
    }

    var symbol: String {
        switch self {
        case .option: return "⌥"
        case .command: return "⌘"
        }
    }

    var doubleTapSymbol: String {
        symbol + symbol
    }

    var display: String {
        switch self {
        case .option: return L("Double Option (⌥⌥)")
        case .command: return L("Double Command (⌘⌘)")
        }
    }
}

/// A modifier + ordinary key combination registered via Carbon `RegisterEventHotKey`.
struct HotKeyCombination: Equatable, Hashable, Sendable {
    var keyCode: Int
    var modifiers: NSEvent.ModifierFlags
    /// The key as typed, for menus and badges: "t", " ", "1".
    var key: String

    static let relevantModifierMask: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
    static let modifierKeyCodes: Set<Int> = [0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F]

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.relevantModifierMask)
        self.key = key
    }

    /// From a key press, if it makes a usable global shortcut: it needs
    /// Command, Control or Option, so typing alone never triggers it.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(Self.relevantModifierMask)
        guard !flags.intersection([.command, .control, .option]).isEmpty,
              !Self.modifierKeyCodes.contains(Int(event.keyCode)) else { return nil }
        let baseChars = event.characters(byApplyingModifiers: [])
        let fallbackChars = event.charactersIgnoringModifiers
        let chosen = (baseChars?.isEmpty == false ? baseChars : fallbackChars)?.lowercased()
        guard let key = chosen, !key.isEmpty else { return nil }
        self.init(keyCode: Int(event.keyCode), modifiers: flags, key: key)
    }

    static func == (lhs: HotKeyCombination, rhs: HotKeyCombination) -> Bool {
        lhs.keyCode == rhs.keyCode && lhs.modifiers.rawValue == rhs.modifiers.rawValue && lhs.key == rhs.key
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers.rawValue)
        hasher.combine(key)
    }

    func matchesTrigger(_ other: HotKeyCombination) -> Bool {
        keyCode == other.keyCode && modifiers.rawValue == other.modifiers.rawValue
    }

    var carbonModifiers: Int {
        var carbon = 0
        if modifiers.contains(.command) { carbon |= cmdKey }
        if modifiers.contains(.control) { carbon |= controlKey }
        if modifiers.contains(.option) { carbon |= optionKey }
        if modifiers.contains(.shift) { carbon |= shiftKey }
        return carbon
    }

    var reservedReason: String? {
        if keyCode == kVK_Space && (modifiers == .command || modifiers == .control) {
            return L("This shortcut is reserved by macOS.")
        }
        if keyCode == kVK_Tab && modifiers == .command {
            return L("This shortcut is reserved by macOS.")
        }
        return nil
    }

    var menuKeyEquivalent: (key: String, modifiers: NSEvent.ModifierFlags)? {
        guard key.count == 1 else { return nil }
        return (key, modifiers)
    }

    /// As macOS writes it in menus: ⌃⌥⇧⌘ and the key.
    var display: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + (key == " " ? L("Space") : key.uppercased())
    }
}

/// A global shortcut through the Carbon hot key API. Unlike a global key
/// monitor, it needs no Accessibility permission. It lasts as long as the
/// object.
final class HotKey {
    private var ref: EventHotKeyRef?
    private let id: UInt32
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var handlerInstalled = false

    private static func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            DispatchQueue.main.async { HotKey.actions[pressed.id]?() }
            return noErr
        }, 1, &spec, nil, nil)
        handlerInstalled = true
    }

    /// Nil when the combination cannot be registered, for example because
    /// another app already took it.
    init?(_ combination: HotKeyCombination, action: @escaping () -> Void) {
        Self.installHandlerIfNeeded()
        id = HotKey.nextID
        HotKey.nextID += 1
        let hotKeyID = EventHotKeyID(signature: OSType(0x5445_4E44), id: id) // "TEND"
        let status = RegisterEventHotKey(UInt32(combination.keyCode), UInt32(combination.carbonModifiers), hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, ref != nil else { return nil }
        HotKey.actions[id] = action
    }

    convenience init?(_ shortcut: Shortcut, action: @escaping () -> Void) {
        guard case .combination(let combination) = shortcut else { return nil }
        self.init(combination, action: action)
    }

    /// Probes whether Carbon allows registering this combination right now, then immediately unregisters it.
    static func probeRegistration(of combination: HotKeyCombination) -> OSStatus {
        installHandlerIfNeeded()
        let probeID = nextID
        nextID += 1
        var probeRef: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x5445_4E44), id: probeID)
        let status = RegisterEventHotKey(UInt32(combination.keyCode), UInt32(combination.carbonModifiers), hotKeyID,
                                         GetApplicationEventTarget(), 0, &probeRef)
        if let probeRef {
            UnregisterEventHotKey(probeRef)
        }
        return status
    }

    /// Unregisters the Carbon hot key immediately and clears its stored callback.
    func invalidate() {
        if let ref {
            UnregisterEventHotKey(ref)
            self.ref = nil
        }
        HotKey.actions[id] = nil
    }

    deinit {
        invalidate()
    }

    static var activeActionCountForTesting: Int { actions.count }

    func triggerActionForTesting() {
        Self.actions[id]?()
    }
}

enum ShortcutSlot: String, CaseIterable, Identifiable, Sendable {
    case show
    case search
    case clear

    var id: String { rawValue }

    var defaultsKey: String {
        switch self {
        case .show: return "shortcut"
        case .search: return "searchShortcut"
        case .clear: return "clearShortcut"
        }
    }

    var defaultValue: Shortcut? {
        switch self {
        case .show: return .standard
        case .search: return .standardSearch
        case .clear: return nil
        }
    }

    var title: String {
        switch self {
        case .show: return L("Show line")
        case .search: return L("Search the line")
        case .clear: return L("Take everything down")
        }
    }

    var subtitle: String {
        switch self {
        case .show: return L("Bring the line down or tuck it away")
        case .search: return L("Lower the line and open the search field")
        case .clear: return L("Clear all current items from the line")
        }
    }
}

enum ShortcutUpdateResult: Equatable, Sendable {
    case applied
    case rejected(String)
}

enum RecordedKeyAction: Equatable, Sendable {
    case cancel
    case clear
    case combination(HotKeyCombination)
    case invalid
}

/// A global shortcut: either a Carbon combination or an accessibility-free modifier double-tap.
enum Shortcut: Equatable, Sendable {
    case combination(HotKeyCombination)
    case doubleTap(TapModifier)

    static let standard = Shortcut(keyCode: kVK_ANSI_T, modifiers: [.control, .option], key: "t")
    static let standardSearch = Shortcut(keyCode: kVK_ANSI_F, modifiers: [.control, .option], key: "f")

    /// ⌘Z, for Put back while the pointer is on the line. A hot key is a key
    /// on the keyboard, not a letter, so it is the key that types Z with
    /// Command held in the layout in use: on AZERTY, where QWERTY has W.
    static var putBack: HotKeyCombination {
        HotKeyCombination(keyCode: keyCode(typing: "z") ?? kVK_ANSI_Z, modifiers: .command, key: "z")
    }

    /// The key that types this letter with Command held, in a keyboard
    /// layout, by default the one in use.
    static func keyCode(typing letter: String,
                        in source: TISInputSource? = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()) -> Int? {
        guard let source, let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layout = Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue() as Data
        return layout.withUnsafeBytes { bytes -> Int? in
            guard let keys = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            let command = UInt32((cmdKey >> 8) & 0xFF)
            for code in 0..<128 {
                var dead: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(keys, UInt16(code), UInt16(kUCKeyActionDown), command,
                                            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                            &dead, chars.count, &length, &chars)
                if status == noErr, String(utf16CodeUnits: chars, count: length).lowercased() == letter { return code }
            }
            return nil
        }
    }

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags, key: String) {
        self = .combination(HotKeyCombination(keyCode: keyCode, modifiers: modifiers, key: key))
    }

    init?(event: NSEvent) {
        guard let combo = HotKeyCombination(event: event) else { return nil }
        self = .combination(combo)
    }

    static func classifyRecordedKey(event: NSEvent) -> RecordedKeyAction? {
        guard !event.isARepeat else { return nil }
        let flags = event.modifierFlags.intersection(HotKeyCombination.relevantModifierMask)
        if Int(event.keyCode) == kVK_Escape && flags.isEmpty {
            return .cancel
        }
        if (Int(event.keyCode) == kVK_Delete || Int(event.keyCode) == kVK_ForwardDelete) && flags.isEmpty {
            return .clear
        }
        if let combo = HotKeyCombination(event: event) {
            return .combination(combo)
        }
        return .invalid
    }

    var combination: HotKeyCombination? {
        if case .combination(let combo) = self { return combo }
        return nil
    }

    var tapModifier: TapModifier? {
        if case .doubleTap(let tap) = self { return tap }
        return nil
    }

    var menuKeyEquivalent: (key: String, modifiers: NSEvent.ModifierFlags)? {
        combination?.menuKeyEquivalent
    }

    var display: String {
        switch self {
        case .combination(let combo): return combo.display
        case .doubleTap(let tap): return tap.display
        }
    }

    func conflicts(with other: Shortcut) -> Bool {
        switch (self, other) {
        case (.combination(let lhs), .combination(let rhs)):
            return lhs.matchesTrigger(rhs)
        case (.doubleTap(let lhs), .doubleTap(let rhs)):
            return lhs == rhs
        case (.combination, .doubleTap), (.doubleTap, .combination):
            return false
        }
    }

    /// The user's choice for showing the line. Nil means no shortcut at all.
    static var current: Shortcut? {
        get { shortcut(for: .show) }
        set { set(newValue, for: .show) }
    }

    /// The user's choice for searching the line. Nil means no shortcut at all.
    static var search: Shortcut? {
        get { shortcut(for: .search) }
        set { set(newValue, for: .search) }
    }

    /// The user's choice for taking everything down. None until chosen, so
    /// no one empties the line with keys they never picked.
    static var clear: Shortcut? {
        get { shortcut(for: .clear) }
        set { set(newValue, for: .clear) }
    }

    static func shortcut(for slot: ShortcutSlot, defaults: UserDefaults = .standard) -> Shortcut? {
        if let explicit = saved(slot.defaultsKey, defaults: defaults) {
            return explicit
        }
        return slot.defaultValue
    }

    static func set(_ shortcut: Shortcut?, for slot: ShortcutSlot, defaults: UserDefaults = .standard) {
        save(shortcut, slot.defaultsKey, defaults: defaults)
    }

    static func conflictingSlot(
        for candidate: Shortcut?,
        assigningTo targetSlot: ShortcutSlot,
        defaults: UserDefaults = .standard
    ) -> ShortcutSlot? {
        guard let candidate else { return nil }
        for slot in ShortcutSlot.allCases where slot != targetSlot {
            if let existing = shortcut(for: slot, defaults: defaults), existing.conflicts(with: candidate) {
                return slot
            }
        }
        return nil
    }

    /// Nil when never changed, so the slot default applies; `.some(nil)` when removed.
    static func saved(_ defaultsKey: String, defaults: UserDefaults = .standard) -> Shortcut?? {
        guard let saved = defaults.dictionary(forKey: defaultsKey) else { return nil }
        if saved.isEmpty {
            return .some(nil)
        }
        if let kind = saved["kind"] as? String {
            switch kind {
            case "doubleTap":
                guard let rawTap = saved["tap"] as? String,
                      let tap = TapModifier(rawValue: rawTap) else { return .some(nil) }
                return .some(.doubleTap(tap))
            case "combination":
                break
            default:
                return .some(nil)
            }
        }
        guard let code = (saved["keyCode"] as? NSNumber)?.intValue,
              let flags = (saved["modifiers"] as? NSNumber)?.uintValue,
              let key = saved["key"] as? String else { return .some(nil) }
        return .some(.combination(HotKeyCombination(
            keyCode: code,
            modifiers: NSEvent.ModifierFlags(rawValue: flags),
            key: key
        )))
    }

    private static func save(_ shortcut: Shortcut?, _ defaultsKey: String, defaults: UserDefaults = .standard) {
        let payload: [String: Any]
        switch shortcut {
        case .none:
            payload = [:]
        case .some(.combination(let combo)):
            payload = [
                "kind": "combination",
                "keyCode": combo.keyCode,
                "modifiers": combo.modifiers.rawValue,
                "key": combo.key,
            ]
        case .some(.doubleTap(let tap)):
            payload = [
                "kind": "doubleTap",
                "tap": tap.rawValue,
            ]
        }
        defaults.set(payload, forKey: defaultsKey)
    }
}
