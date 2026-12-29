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

    /// The current selection as it is, with any blank space around it, or nil if nothing is selected.
    static func selectedText() async -> String? {
        let pb = NSPasteboard.general
        let saved = snapshot(pb)
        let before = pb.changeCount
        Keyboard.press(Key.Combo(key: Key.code["c"]!, mods: .cmd))
        for _ in 0..<12 where pb.changeCount == before { try? await Task.sleep(for: .milliseconds(40)) }
        guard pb.changeCount != before else { return nil }
        let text = pb.string(forType: .string)
        restore(pb, saved)
        return text?.contains { !$0.isWhitespace } == true ? text : nil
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

        /// Copying can make an app expose more of its accessibility tree.
        func matchesKnownLocation(_ current: Place?) -> Bool {
            guard let current, app == current.app, window == nil || window == current.window else { return false }
            guard let selection else { return true }
            return field == current.field && selection.location == current.selection?.location
                && selection.length == current.selection?.length
        }
    }

    /// `text` with the blank space `original` had around it: a selected paragraph often ends in a line break, and
    /// losing that would join it to the next one.
    static func spaced(_ text: String, like original: String) -> String {
        original.prefix(while: \.isWhitespace) + text + String(original.reversed().prefix(while: \.isWhitespace).reversed())
    }

    enum Replacement { case pasted, copied, clipboardUnavailable }

    /// Puts `text` over the selection it was made from (`original`), or leaves it on the clipboard if the selection changed.
    static func replaceSelection(_ original: String, at start: Place?, with text: String,
                                 current: () -> Place? = Place.current, copy: () async -> String? = selectedText,
                                 paste: () -> Void = { Keyboard.press(Key.Combo(key: Key.code["v"]!, mods: .cmd)) },
                                 on pb: NSPasteboard = .general) async -> Replacement {
        var stayed = start != nil && start == current()
        // A matching range can contain new text. Some apps expose no range at all.
        if stayed { stayed = await copy() == original && start == current() }
        let replacement = spaced(text, like: original)
        let saved = snapshot(pb)
        pb.clearContents()
        guard pb.setString(replacement, forType: .string) else {
            restore(pb, saved)
            return .clipboardUnavailable
        }
        guard stayed else { return .copied }
        let written = pb.changeCount
        paste()
        try? await Task.sleep(for: .milliseconds(250))
        if pb.changeCount == written { restore(pb, saved) }
        return .pasted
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
