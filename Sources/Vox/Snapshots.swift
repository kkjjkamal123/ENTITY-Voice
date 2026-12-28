#if VOX_DEV
import AppKit
import SwiftUI

/// Pictures of every popup state and Settings page, for checking the design without speaking to it. Nothing is
/// executed and no microphone is opened. The windows open behind all others and never take focus.
///
/// Run it from an app bundle with its own identifier, so it has its own settings and leaves the installed app's alone.
@MainActor
enum Snapshots {
    static func run(to dir: String, only: String?) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        SettingsWindow.shared.status = .waiting
        Task { @MainActor in
            for dark in [false, true] {
                let mode = dark ? "dark" : "light"
                @MainActor func snap(_ name: String, _ view: some View, size: NSSize, style: Bool = false) async {
                    guard only.map(name.contains) ?? true else { return }
                    await capture(view, size: size, style: style, dark: dark, to: "\(dir)/\(name)-\(mode).png")
                }
                for (name, model) in popups() {
                    for wallpaper in Wallpaper.allCases where wallpaper == .stripes || name == "long" || name == "asking" {
                        await snap("popup-\(name)-\(wallpaper)", ZStack(alignment: .top) { wallpaper; HUDView(model: model).padding(.top, 10) },
                                   size: NSSize(width: 760, height: 450))
                    }
                }
                await snap("readme-hud", ZStack(alignment: .top) { Wallpaper.sunset; HUDView(model: readme()).padding(.top, 22) }
                    .frame(width: 640, height: 230, alignment: .top).clipped(), size: NSSize(width: 640, height: 230))
                for tab in SettingsWindow.Tab.allCases {
                    await snap("settings-\(tab.rawValue)", SettingsView(initial: tab, speak: { _ in }, tryIt: {}), size: SettingsWindow.size, style: true)
                }
                // Whole pages, and the search with and without a match.
                for tab in [SettingsWindow.Tab.general, .commands] {
                    await snap("page-\(tab.rawValue)", SettingsView(initial: tab, speak: { _ in }, tryIt: {}), size: NSSize(width: 880, height: 1000), style: true)
                }
                for query in ["song", "make coffee"] {
                    await snap("search-\(query.prefix(4))", ScrollView { CommandsPane(query: query).padding(24) }, size: NSSize(width: 720, height: 460), style: true)
                }
                // Setup before anything is allowed. (Pages refresh from the real permissions, so this is a picture of a fixed state.)
                Permissions.shared.frozen = [.microphone: .granted, .accessibility: .denied, .automation: .unknown, .calendars: .unknown,
                                             .reminders: .denied, .contacts: .unknown, .location: .unknown, .notifications: .granted]
                for tab in [SettingsWindow.Tab.welcome, .permissions] {
                    await snap("setup-\(tab.rawValue)", SettingsView(initial: tab, speak: { _ in }, tryIt: {}), size: SettingsWindow.size, style: true)
                }
                Permissions.shared.frozen = nil
            }
            let menu = NSMenu()
            AppDelegate().menuNeedsUpdate(menu)      // never launched: no hotkey, no microphone
            print(menu.items.map { $0.isSeparatorItem ? "—" : ($0.isSectionHeader ? "[\($0.title)]" : $0.title) }.joined(separator: "\n"))
            exit(0)
        }
        app.run()
    }

    /// CPU time and wakeups of this process while it rests.
    static func idle(seconds: Double) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        func usage() -> (cpu: Double, wakeups: UInt64) {
            var r = rusage_info_v4()
            _ = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
            var tb = mach_timebase_info_data_t()
            mach_timebase_info(&tb)
            return (Double(r.ri_user_time + r.ri_system_time) * Double(tb.numer) / Double(tb.denom) / 1e9, r.ri_pkg_idle_wkups + r.ri_interrupt_wkups)
        }
        func measure(_ name: String) async {
            try? await Task.sleep(for: .seconds(3))
            let a = usage()
            try? await Task.sleep(for: .seconds(seconds))
            let b = usage()
            print(String(format: "%@: %.2f%% CPU, %.1f wakeups/s", name, (b.cpu - a.cpu) / seconds * 100, Double(b.wakeups - a.wakeups) / seconds))
        }
        Task { @MainActor in
            let hud = HUD()
            hud.show()
            hud.setListening(true)
            hud.started(.setVolume(40))      // leaves a spinner running, the worst case to hide
            await measure("popup open, one step running")
            hud.setListening(false)
            hud.did(.setVolume(40), .done)
            await measure("popup hidden")
            for tab in [SettingsWindow.Tab.general, .permissions, .commands] {
                let w = window(size: SettingsWindow.size, style: true, dark: true)
                w.contentView = NSHostingView(rootView: SettingsView(initial: tab, speak: { _ in }, tryIt: {}))
                w.orderBack(nil)
                await measure("Settings open on \(tab.title)")
                w.contentView = nil
                w.orderOut(nil)
            }
            await measure("Settings closed")
            exit(0)
        }
        app.run()
    }

    /// Drawn as the active window without being it.
    private final class SnapshotWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        @objc func hasKeyAppearance() -> Bool { true }
        @objc func hasMainAppearance() -> Bool { true }
        @objc func _hasKeyAppearance() -> Bool { true }
        @objc func _hasMainAppearance() -> Bool { true }
        @objc func _hasActiveAppearance() -> Bool { true }
        @objc func _hasActiveControls() -> Bool { true }
        @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    }

    private static func window(size: NSSize, style: Bool, dark: Bool) -> NSWindow {
        let w = SnapshotWindow(contentRect: NSRect(origin: NSPoint(x: 120, y: 120), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        if style { SettingsWindow.style(w) }
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        return w
    }

    private static func capture(_ view: some View, size: NSSize, style: Bool, dark: Bool, to path: String) async {
        let w = window(size: size, style: style, dark: dark)
        w.contentView = NSHostingView(rootView: view.environment(\.appearsActive, true).environment(\.controlActiveState, .key))
        w.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(1400))      // entrance animations, the first permission check
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-l\(w.windowNumber)", "-o", "-x", path]
        guard (try? p.run()) != nil else { return }
        while p.isRunning { try? await Task.sleep(for: .milliseconds(30)) }
        w.contentView = nil
        w.orderOut(nil)
    }

    private static let youTube = Action.openURL(URL(string: "https://youtube.com")!, label: "YouTube", browser: nil)
    private static let video = Action.play("random LTT video", service: .youtube)

    private static func popup(_ heard: String, _ set: (HUDModel) -> Void) -> HUDModel {
        let m = HUDModel()
        m.visible = true
        m.final = heard
        set(m)
        return m
    }

    /// The picture at the top of the README.
    private static func readme() -> HUDModel {
        popup("Open YouTube and play a random LTT video") {
            $0.did(youTube, .done); $0.did(video, .info("Playing “Building the Rarest PC”.")); $0.speaking = true
        }
    }

    private static func popups() -> [(String, HUDModel)] {
        let message = Action.message(to: "Rahul", body: "I'm on my way", via: .iMessage)
        return [
            ("listening", popup("") { $0.listening = true }),
            ("partial", popup("Open YouTube and play a random") { $0.listening = true; $0.volatile = "LTT video"; $0.level = 0.6 }),
            ("running", popup("Open YouTube, play a random LTT video") {
                $0.listening = true; $0.volatile = "and set the volume to 40"; $0.did(youTube, .done); $0.started(video)
            }),
            ("thinking", popup("Put on something calm for studying") { $0.phase = .thinking }),
            ("asking", popup("Message Rahul saying I'm on my way") { $0.listening = true; $0.did(message, .asking("Send “I'm on my way” to Rahul?")) }),
            ("cancelled", popup("Message Rahul saying I'm on my way no") { $0.did(message, .asking("Send “I'm on my way” to Rahul?")); $0.did(.confirm(false), .info("OK, I won't.")) }),
            ("speaking", popup("What's the weather tomorrow") {
                $0.did(.weather(place: nil, dayOffset: 1, rain: false), .info("Tomorrow in Chennai: light rain, high of 29, low of 23.")); $0.speaking = true
            }),
            ("success", popup("Open YouTube and play a random LTT video and set the volume to 40 and turn on dark mode") {
                $0.did(youTube, .done); $0.did(.setVolume(40), .done); $0.did(.appleScript("", label: "Dark mode"), .done); $0.did(video, .info("Playing “Building the Rarest PC”."))
            }),
            ("failure", popup("Open file budget") { $0.did(.openFile("budget"), .failed("I couldn't find a file called budget.")) }),
            ("offline", popup("What's the weather") { $0.did(.weather(place: nil, dayOffset: 0, rain: false), .failed(Executor.offlineText)) }),
            ("no-microphone", popup("") { $0.note("No microphone is available. Connect one or check Sound settings.", symbol: "mic.slash.fill") }),
            ("timer", popup("") { $0.answer = "⏰ Your 10 minutes timer is done."; $0.phase = .done }),
            ("long", popup("Open Notes and then summarize this page and remind me to send the summary to the whole team tomorrow at nine in the morning before the weekly review call") {
                $0.did(.reminder("send the summary to the whole team tomorrow at nine in the morning before the weekly review call", inSeconds: nil), .done)
                $0.did(.text(.summarize, source: .page), .info("""
                    Sales grew 18 percent in the third quarter, led by the new online store. Costs rose more slowly than income, so profit is up for \
                    the third quarter in a row. The team plans to open two more warehouses next year, hire forty people in support and delivery, and \
                    move billing to a new provider before March. Two risks stand out: a late supplier for the packaging line, and a price rise in \
                    shipping that starts in April. The authors suggest signing a second supplier now and reviewing prices in February, before the next \
                    round of orders goes out to partners across the country. A second report with the full numbers follows in the first week of January.
                    """))
                $0.speaking = true
            }),
        ]
    }

    /// Backgrounds that are hard to read over.
    private enum Wallpaper: String, CaseIterable, View {
        case stripes, white, black, sunset
        var body: some View {
            switch self {
            case .white: Color.white
            case .black: Color.black
            case .stripes:
                ZStack {
                    LinearGradient(colors: [Color(red: 0.98, green: 0.85, blue: 0.4), .white, Color(red: 0.2, green: 0.5, blue: 0.9), Color(red: 0.05, green: 0.05, blue: 0.12)],
                                   startPoint: .leading, endPoint: .trailing)
                    VStack(spacing: 14) { ForEach(0..<20, id: \.self) { Rectangle().fill($0 % 2 == 0 ? .black : .white).frame(height: 6).opacity(0.55) } }
                }
            case .sunset:
                ZStack {
                    LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.22), Color(red: 0.30, green: 0.18, blue: 0.40)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle().fill(Color(red: 0.2, green: 0.6, blue: 1)).frame(width: 260).blur(radius: 60).offset(x: -250, y: -40)
                    Circle().fill(Color(red: 1, green: 0.4, blue: 0.5)).frame(width: 220).blur(radius: 60).offset(x: 260, y: 60)
                }
            }
        }
    }
}
#endif
