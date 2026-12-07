import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon flags
    var key: String       // lowercase key, for showing in menus ("" for special keys)
    var display: String

    static let newNote = Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(cmdKey | shiftKey), key: "n", display: "⇧⌘N")
    static let toggleAll = Shortcut(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(cmdKey | shiftKey), key: "h", display: "⇧⌘H")

    init(keyCode: UInt32, modifiers: UInt32, key: String, display: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
        self.display = display
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags.contains(.command) || flags.contains(.control) || flags.contains(.option) else { return nil }
        var mods: UInt32 = 0
        var symbols = ""
        if flags.contains(.control) { mods |= UInt32(controlKey); symbols += "⌃" }
        if flags.contains(.option) { mods |= UInt32(optionKey); symbols += "⌥" }
        if flags.contains(.shift) { mods |= UInt32(shiftKey); symbols += "⇧" }
        if flags.contains(.command) { mods |= UInt32(cmdKey); symbols += "⌘" }
        let name = Shortcut.keyName(event)
        guard !name.isEmpty else { return nil }
        keyCode = UInt32(event.keyCode)
        modifiers = mods
        key = name.count == 1 ? name.lowercased() : ""
        display = symbols + name
    }

    var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        return flags
    }

    private static let special: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    private static func keyName(_ event: NSEvent) -> String {
        if let name = special[event.keyCode] { return name }
        let chars = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? ""
        return chars.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}

/// System-wide shortcuts through Carbon's hot key API (no Accessibility permission needed).
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var specs: [UInt32: Shortcut] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var handlerInstalled = false
    private var suspended = false

    func register(id: UInt32, shortcut: Shortcut?, action: @escaping () -> Void) {
        installHandler()
        unregisterRef(id)
        handlers[id] = action
        specs[id] = shortcut
        if !suspended, let shortcut { registerRef(id, shortcut) }
    }

    /// While a shortcut is being recorded, existing ones are switched off so they can be typed.
    func suspend() {
        suspended = true
        for id in Array(refs.keys) { unregisterRef(id) }
    }

    func resume() {
        suspended = false
        for (id, shortcut) in specs where refs[id] == nil { registerRef(id, shortcut) }
    }

    fileprivate func fire(_ id: UInt32) { handlers[id]?() }

    private func registerRef(_ id: UInt32, _ shortcut: Shortcut) {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4253_544B), id: id) // "BSTK"
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            refs[id] = ref
        } else {
            NSLog("Better Sticky: shortcut \(shortcut.display) is taken (\(status))")
        }
    }

    private func unregisterRef(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let id = hotKeyID.id
            DispatchQueue.main.async { HotKeyCenter.shared.fire(id) }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
