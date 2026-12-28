import AppKit

/// Reads and replaces the text you've selected in any app, going through the clipboard and restoring
/// whatever was on it before.
@MainActor
enum TextTools {
    enum Operation: Equatable {
        case summarize, explain, read, translate(String), rewrite(String), fixGrammar, reply

        /// Whether the result replaces the selection (vs. being shown and spoken).
        var replaces: Bool {
            switch self { case .rewrite, .fixGrammar: return true; default: return false }
        }

        var instruction: String {
            switch self {
            case .summarize: return "Summarize this in two or three short sentences."
            case .explain: return "Explain this simply in two or three sentences."
            case .read: return ""
            case .translate(let lang): return "Translate this into \(lang). Reply with only the translation."
            case .rewrite(let style): return "Rewrite this to be \(style). Keep the meaning. Reply with only the rewritten text."
            case .fixGrammar: return "Fix the spelling and grammar. Keep the wording otherwise. Reply with only the corrected text."
            case .reply: return "Write a short, friendly reply to this message. Reply with only the reply text."
            }
        }

        var label: String {
            switch self {
            case .summarize: return "Summarize"
            case .explain: return "Explain"
            case .read: return "Read aloud"
            case .translate(let l): return "Translate to \(l)"
            case .rewrite(let s): return "Make it \(s)"
            case .fixGrammar: return "Fix grammar"
            case .reply: return "Draft a reply"
            }
        }
    }

    /// The current selection, or nil if nothing is selected.
    static func selectedText() async -> String? {
        let pb = NSPasteboard.general
        let saved = snapshot(pb)
        let before = pb.changeCount
        Keyboard.press(Key.Combo(key: Key.code["c"]!, mods: .cmd))
        for _ in 0..<12 where pb.changeCount == before { try? await Task.sleep(for: .milliseconds(40)) }
        let text = pb.changeCount != before ? pb.string(forType: .string) : nil
        restore(pb, saved)
        return text?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    /// The whole page or document in the front window (select all + copy).
    static func pageText() async -> String? {
        Keyboard.press(Key.Combo(key: Key.code["escape"]!, mods: []))
        Keyboard.press(Key.Combo(key: Key.code["a"]!, mods: .cmd))
        try? await Task.sleep(for: .milliseconds(80))
        let text = await selectedText()
        // Collapse the selection again.
        Keyboard.press(Key.Combo(key: Key.code["right"]!, mods: []))
        return text
    }

    /// Where the user is: the app in front, the window and text field with the cursor, and what is selected there.
    struct Place: Equatable {
        let app: pid_t
        var window: AXUIElement?, field: AXUIElement?
        var selection: CFRange?

        /// nil if no app is in front.
        static func current() -> Place? {
            guard let app = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
            let e = AXUIElementCreateApplication(app)
            AXUIElementSetMessagingTimeout(e, 0.5)      // an app that doesn't answer must not hold ENTITY Voice up
            func value(_ of: AXUIElement, _ name: String) -> CFTypeRef? {
                var v: CFTypeRef?
                return AXUIElementCopyAttributeValue(of, name as CFString, &v) == .success ? v : nil
            }
            func element(_ name: String) -> AXUIElement? {
                value(e, name).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
            }
            var place = Place(app: app, window: element(kAXFocusedWindowAttribute), field: element(kAXFocusedUIElementAttribute))
            if let field = place.field, let v = value(field, kAXSelectedTextRangeAttribute), CFGetTypeID(v) == AXValueGetTypeID() {
                var range = CFRange()
                if AXValueGetValue(v as! AXValue, .cfRange, &range) { place.selection = range }
            }
            return place
        }

        static func == (a: Place, b: Place) -> Bool {
            a.app == b.app && a.window == b.window && a.field == b.field
                && a.selection?.location == b.selection?.location && a.selection?.length == b.selection?.length
        }
    }

    /// Puts `text` over the selection it was made from. If the user has moved on to another app, window or place in
    /// the text since `start`, nothing is pasted: the text is left on the clipboard. True if it was pasted.
    static func replaceSelection(at start: Place?, with text: String, now: Place? = .current(), on pb: NSPasteboard = .general) async -> Bool {
        guard let start, start == now else {
            pb.clearContents()
            pb.setString(text, forType: .string)
            return false
        }
        let saved = snapshot(pb)
        pb.clearContents()
        pb.setString(text, forType: .string)
        Keyboard.press(Key.Combo(key: Key.code["v"]!, mods: .cmd))
        try? await Task.sleep(for: .milliseconds(250))
        restore(pb, saved)
        return true
    }

    static func clipboard() -> String? { NSPasteboard.general.string(forType: .string)?.nilIfEmpty }

    private static func snapshot(_ pb: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pb.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { t in item.data(forType: t).map { (t, $0) } })
        }
    }

    private static func restore(_ pb: NSPasteboard, _ items: [[NSPasteboard.PasteboardType: Data]]) {
        pb.clearContents()
        guard !items.isEmpty else { return }
        pb.writeObjects(items.map { dict in
            let item = NSPasteboardItem()
            for (t, d) in dict { item.setData(d, forType: t) }
            return item
        })
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
