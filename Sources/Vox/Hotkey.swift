import Carbon

/// System-wide hotkey through Carbon, which needs no extra permission and costs nothing while idle
/// (no event tap, no key monitoring). Reports both press and release so it can do push-to-talk.
@MainActor
final class Hotkey {
    private var ref: EventHotKeyRef?
    private static var handlers: (down: (TimeInterval) -> Void, up: (TimeInterval) -> Void)?
    /// False if another app already owns the shortcut (macOS then never delivers it to Vox).
    private(set) var registered = false

    /// Whether the key was held (push-to-talk) rather than tapped (toggle).
    static func held(from down: TimeInterval, to up: TimeInterval) -> Bool { up - down > 0.4 }

    init(keyCode: Int = kVK_Space, modifiers: Int = optionKey, down: @escaping (TimeInterval) -> Void, up: @escaping (TimeInterval) -> Void) {
        Hotkey.handlers = (down, up)
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            // Carbon delivers application-target events on the main thread.
            // When the key moved, not when this runs: opening a Bluetooth headset's mic can hold up the main thread
            // for a second, and the release of a quick tap, handled after that, must not look like a long hold.
            // (GetEventTime is the time of delivery; only the underlying CGEvent has the key's own time.)
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let time = CopyEventCGEvent(event).map { Double($0.takeRetainedValue().timestamp) / 1e9 } ?? ProcessInfo.processInfo.systemUptime
            MainActor.assumeIsolated { if pressed { Hotkey.handlers?.down(time) } else { Hotkey.handlers?.up(time) } }
            return noErr
        }, 2, &types, nil, nil)
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: OSType(0x564F5821), id: 1),
                                         GetApplicationEventTarget(), 0, &ref)
        registered = status == noErr
        if !registered { NSLog("Vox: couldn't register the ⌥Space hotkey (error \(status)); another app may be using it") }
    }
}
