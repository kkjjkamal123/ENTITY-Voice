import AppKit
import AVFoundation
import SwiftUI

/// What ENTITY Voice is doing right now: the first line of the menu and the pill in the Settings toolbar.
enum VoiceStatus {
    case microphoneOff, starting, listening, waiting, paused, pushToTalk

    var title: String {
        switch self {
        case .microphoneOff: return "Microphone access is off"
        case .starting: return "Starting…"
        case .listening: return "Listening…"
        case .waiting: return "Waiting for “Hey Vox”"
        case .paused: return "Paused while the screen is off"
        case .pushToTalk: return "Hold ⌥ Space to talk"
        }
    }

    var color: Color {
        switch self {
        case .microphoneOff: return .orange
        case .starting, .paused: return .secondary
        case .listening: return .blue
        case .waiting, .pushToTalk: return .green
        }
    }
}

/// The Settings / welcome window. Vox is a menu-bar app, so the window is created on demand.
@MainActor @Observable
final class SettingsWindow {
    static let shared = SettingsWindow()
    var status = VoiceStatus.starting
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var closeObserver: NSObjectProtocol?
    @ObservationIgnored var speak: (String) -> Void = { _ in }
    /// Starts a command, as ⌥Space does (the "Try It" button at the end of setup).
    @ObservationIgnored var talk: () -> Void = {}
    @ObservationIgnored var connectSpotify: () -> Void = {}

    enum Tab: String, CaseIterable, Identifiable {
        case welcome, permissions, general, voice, commands, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .welcome: return "Welcome"
            case .general: return "General"
            case .voice: return "Voice"
            case .permissions: return "Permissions"
            case .commands: return "What Can I Say?"
            case .about: return "About"
            }
        }
        var symbol: String {
            switch self {
            case .welcome: return "hand.wave.fill"
            case .general: return "gearshape.fill"
            case .voice: return "waveform"
            case .permissions: return "lock.shield.fill"
            case .commands: return "text.bubble.fill"
            case .about: return "info.circle.fill"
            }
        }
        static let groups: [(title: String, tabs: [Tab])] = [("Setup", [.welcome, .permissions]), ("Settings", [.general, .voice]),
                                                             ("Help", [.commands, .about])]
    }

    static let size = NSSize(width: 880, height: 700)

    static func style(_ w: NSWindow) {
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.title = "ENTITY Voice"
        w.isReleasedWhenClosed = false
    }

    func show(_ tab: Tab = .general) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: .titled, backing: .buffered, defer: false)
            Self.style(w)
            w.center()
            window = w
            // Drop the whole window when closed: a closed window kept its SwiftUI page alive, and the Permissions
            // page then went on checking (and redrawing) every 2 seconds.
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.window?.contentView = nil
                    self.window = nil
                    self.closeObserver.map(NotificationCenter.default.removeObserver)
                    self.closeObserver = nil
                }
            }
        }
        window?.contentView = NSHostingView(rootView: SettingsView(initial: tab, speak: speak, tryIt: { [weak self] in
            self?.window?.close()
            self?.talk()
        }))
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @State private var selection: SettingsWindow.Tab
    let speak: (String) -> Void
    let tryIt: () -> Void

    /// `initial` only seeds the page; the window rebuilds this view each time it is shown.
    init(initial: SettingsWindow.Tab, speak: @escaping (String) -> Void, tryIt: @escaping () -> Void) {
        _selection = State(initialValue: initial)
        self.speak = speak
        self.tryIt = tryIt
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Brand().listRowSeparator(.hidden).selectionDisabled()
                ForEach(SettingsWindow.Tab.groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.tabs) { tab in Label(tab.title, systemImage: tab.symbol).tag(tab) }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(210)
        } detail: {
            ScrollView {
                Group {
                    switch selection {
                    case .welcome: WelcomePane(setUp: { selection = .permissions }, tryIt: tryIt)
                    case .general: GeneralPane()
                    case .voice: VoicePane(speak: speak)
                    case .permissions: PermissionsPane(tryIt: tryIt)
                    case .commands: CommandsPane()
                    case .about: AboutPane()
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .id(selection)      // every page opens at its top
            .background { WindowBackdrop().ignoresSafeArea() }
            .navigationTitle(selection.title)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { StatusPill() }
            }
        }
        .frame(minWidth: 820, minHeight: 540)
    }
}

// MARK: Building blocks

/// The system's secondary, green and orange fall to 2–3:1 on light glass; these keep their hue and stay readable in both modes.
extension Color {
    static let quiet = Color.primary.opacity(0.74)
    static let good = Color.green.mix(with: .primary, by: 0.35)
    static let attention = Color.orange.mix(with: .primary, by: 0.2)
}

private struct Brand: View {
    var body: some View {
        HStack(spacing: 10) {
            MarkTile(size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("ENTITY Voice").font(.system(size: 13, weight: .semibold))
                Text("Version \(AboutPane.version)").font(.system(size: 11)).foregroundStyle(Color.quiet)
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct StatusPill: View {
    var body: some View {
        let status = SettingsWindow.shared.status
        HStack(spacing: 7) {
            Circle().fill(status.color).frame(width: 7, height: 7)
            Text(status.title).font(.system(size: 12, weight: .medium))
        }
        .fixedSize()
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }
}

/// The desktop, blurred, behind the page (the sidebar brings its own), with a wash that keeps text readable.
private struct WindowBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { DesktopBlur().overlay(scheme == .dark ? Color.black.opacity(0.45) : .white.opacity(0.35)) }
}

private struct DesktopBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        v.material = .underWindowBackground
        return v
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// A titled Liquid Glass card; its rows are separated by hairlines.
private struct Card<Content: View>: View {
    var title: String?
    var symbol: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack(spacing: 7) {
                    if let symbol { Image(systemName: symbol).foregroundStyle(.tint).accessibilityHidden(true) }
                    Text(title)
                }
                .font(.headline)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        row.padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                        if row.id != rows.last?.id { Divider().padding(.horizontal, 14) }
                    }
                }
            }
            .modifier(CardGlass())
        }
    }
}

private struct CardGlass: ViewModifier {
    var tint: Color?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(.background.secondary, in: .rect(cornerRadius: 16))
        } else {
            content.glassEffect(tint.map { .regular.tint($0) } ?? .regular, in: .rect(cornerRadius: 16))
        }
    }
}

/// One setting: its name and what it does on the left, its control on the right.
private struct Row<Control: View>: View {
    let title: String
    var help: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let help { Text(help).font(.callout).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control.labelsHidden().fixedSize()
        }
    }
}

private struct SwitchRow: View {
    let title: String
    var help: String?
    @Binding var isOn: Bool

    var body: some View {
        Row(title: title, help: help) { Toggle(title, isOn: $isOn).toggleStyle(.switch).accessibilityHint(help ?? "") }
    }
}

private struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .padding(.horizontal, 8)
            .frame(minWidth: 24, minHeight: 22)
            .background(.primary.opacity(0.08), in: .rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.15)))
    }
}

/// A white symbol on a coloured tile.
private struct SymbolTile: View {
    let symbol: String
    let color: Color
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(color.gradient, in: .rect(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}

// MARK: Pages

private struct WelcomePane: View {
    let setUp: () -> Void
    let tryIt: () -> Void
    private let perms = Permissions.shared

    var body: some View {
        let ready = perms.missing.isEmpty
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 20) {
                MarkTile(size: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Meet ENTITY Voice").font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("A voice assistant that runs on your Mac. Commands start while you're still talking, and your voice stays here.")
                        .font(.title3).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                }
            }
            Card(title: "Three steps to your first command") {
                step(1, "Allow Microphone and Accessibility", "To hear you, and to type, press keys and move windows for you.") {
                    if !perms.checked { EmptyView() }
                    else if ready { AllowedLabel() }
                    else { Button("Set Up Permissions", action: setUp).buttonStyle(.borderedProminent) }
                }
                step(2, "Say “Hey Vox”, or hold the keys and talk", "Join several commands with “and”.") {
                    HStack(spacing: 4) { KeyCap(text: "⌥"); KeyCap(text: "Space") }
                }
                step(3, "Ask “What time is it?”", "The popup shows what it heard, what it does and the answer.") {
                    if ready { Button("Try It", action: tryIt).buttonStyle(.borderedProminent) }
                }
            }
            Card(title: "Good to know") {
                tip("checkmark.shield.fill", "It asks first before sending a message, restarting or shutting down.")
                tip("bolt.fill", "Chain things: “open Safari and YouTube and play a random LTT video”.")
                tip("menubar.rectangle", "ENTITY Voice lives in the menu bar, with your recent commands and these settings.")
            }
        }
        .task { await perms.watch() }
    }

    private func step(_ n: Int, _ title: String, _ help: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 14) {
            Text("\(n)")
                .font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Color.accentColor.gradient, in: .circle)
                .accessibilityLabel("Step \(n)")
            Row(title: title, help: help, control: control)
        }
        .frame(minHeight: 40)
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(.tint).frame(width: 22) }
    }
}

private struct GeneralPane: View {
    @Bindable private var settings = Settings.shared
    @State private var login = Settings.shared.launchAtLogin
    @State private var spotify = Spotify.Credentials.saved

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Card(title: "Listening") {
                SwitchRow(title: "Listen for “Hey Vox”", help: "Hands-free. Talk at any time without touching the Mac.", isOn: $settings.handsFree)
                Row(title: "Push to talk", help: "Hold the keys while you talk, or tap to start and tap again to stop.") {
                    HStack(spacing: 4) { KeyCap(text: "⌥"); KeyCap(text: "Space") }
                }
                SwitchRow(title: "Hear me over music", help: "Cancels the echo from your speakers. Uses more battery while it listens.",
                          isOn: $settings.echoCancellation)
                SwitchRow(title: "Prefer the Mac’s microphone",
                          help: "With Bluetooth headphones connected, music stays clear and your first words are heard.", isOn: $settings.builtInMic)
            }
            Card(title: "Replies") {
                Row(title: "Spoken replies", help: "What ENTITY Voice says out loud.") {
                    Picker("Spoken replies", selection: $settings.feedback) {
                        ForEach(Settings.Feedback.allCases) { Text($0.title).tag($0) }
                    }
                }
                SwitchRow(title: "Sound effects", help: "Short sounds when listening starts and ends, and when a command needs attention.",
                          isOn: $settings.soundEffects)
            }
            Card(title: "Music") {
                Row(title: "Play music with", help: "Automatic uses Spotify if it is installed, otherwise YouTube.") {
                    Picker("Play music with", selection: $settings.musicService) {
                        ForEach(Settings.MusicService.allCases) { Text($0.title).tag($0) }
                    }
                }
                Row(title: "Spotify song matching", help: spotify ? "Connected. Songs are matched with Spotify’s own search."
                    : "Works without setup. Connect a free Spotify developer app for the most accurate matches.") {
                    Button(spotify ? "Manage…" : "Connect…") { SettingsWindow.shared.connectSpotify() }
                }
            }
            Card(title: "Privacy") {
                SwitchRow(title: "Look up answers on the web",
                          help: "Sends just your question to DuckDuckGo. Off: the on-device model answers alone.", isOn: $settings.webAnswers)
                Label("Speech is always recognized on this Mac. Weather, rates and songs use the web when you ask.",
                      systemImage: "lock.fill")
                    .font(.callout).foregroundStyle(Color.quiet)
            }
            Card(title: "Startup") {
                SwitchRow(title: "Open at login", help: "ENTITY Voice starts quietly in the menu bar.", isOn: $login)
                    .onChange(of: login) { _, v in Settings.shared.launchAtLogin = v; login = Settings.shared.launchAtLogin }
            }
        }
        // The Connect Spotify dialog has closed.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in spotify = Spotify.Credentials.saved }
    }
}

private struct VoicePane: View {
    @Bindable private var settings = Settings.shared
    let speak: (String) -> Void
    private let voices = Settings.americanVoices

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Card(title: "Speaking voice") {
                Row(title: "Voice", help: "American English voices installed on this Mac.") {
                    Picker("Voice", selection: $settings.voiceID) {
                        Text("Best available").tag("")
                        ForEach(voices, id: \.identifier) { v in
                            Text(v.name + (v.quality == .premium ? " (Premium)" : v.quality == .enhanced ? " (Enhanced)" : "")).tag(v.identifier)
                        }
                    }
                }
                Row(title: "Speed") {
                    Slider(value: $settings.speechRate, in: 0.4...0.62) { Text("Speed") } minimumValueLabel: {
                        Image(systemName: "tortoise.fill").foregroundStyle(Color.quiet).accessibilityLabel("Slower")
                    } maximumValueLabel: {
                        Image(systemName: "hare.fill").foregroundStyle(Color.quiet).accessibilityLabel("Faster")
                    }
                    .frame(width: 260)
                }
                Row(title: "Hear it", help: "Says a short greeting with this voice and speed.") {
                    Button("Test Voice", systemImage: "play.fill") {
                        speak("Hi, I'm ENTITY Voice. It's \(Date().formatted(date: .omitted, time: .shortened)), and I'm ready when you are.")
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            if !voices.contains(where: { $0.quality != .default }) {
                Card(title: "Get a natural-sounding voice", symbol: "sparkles") {
                    Row(title: "Premium voices are free", help: "They sound far more natural, such as Ava and Zoe.") {
                        Button("Open Read & Speak") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent")!)
                        }
                    }
                    path(1, "In Read & Speak, open System Voice, then Manage Voices.")
                    path(2, "Choose English (United States) and download “Ava (Premium)” or “Zoe (Premium)”.")
                    path(3, "Come back here and pick it as the voice.")
                }
            }
        }
    }

    private func path(_ n: Int, _ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: "\(n).circle.fill").foregroundStyle(.tint) }
    }
}

private struct AllowedLabel: View {
    var body: some View {
        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.good).labelStyle(.titleAndIcon)
    }
}

private struct PermissionsPane: View {
    let tryIt: () -> Void
    private let perms = Permissions.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            next
            Card(title: "Required") { ForEach(Permissions.Kind.allCases.filter(\.required)) { row($0) } }
            Card(title: "Optional, for more commands") { ForEach(Permissions.Kind.allCases.filter { !$0.required }) { row($0) } }
            Label("Your voice stays on this Mac. Only the lookups you ask for go to the web.",
                  systemImage: "lock.fill")
                .font(.callout).foregroundStyle(Color.quiet).padding(.horizontal, 4)
        }
        .animation(.smooth(duration: 0.3), value: perms.states)
        .task { await perms.watch() }
    }

    /// The one thing to do now.
    private var next: some View {
        let step = perms.missing.first
        return HStack(spacing: 14) {
            Image(systemName: !perms.checked ? "ellipsis.circle.fill" : step == nil ? "checkmark.seal.fill" : "arrow.right.circle.fill")
                .font(.system(size: 28)).foregroundStyle(!perms.checked ? .secondary : step == nil ? Color.green : .accentColor)
                .accessibilityHidden(true)
            if !perms.checked {
                Text("Checking permissions…").font(.headline)
                Spacer()
            } else if let step {
                Row(title: "Next: allow \(step.title)", help: step == .microphone ? "ENTITY Voice listens only for “Hey Vox” and your commands."
                    : "Turn on ENTITY Voice in the list that opens.") {
                    Button(perms.button(step)) { Task { await perms.request(step) } }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            } else {
                Row(title: "You're all set", help: "Hold ⌥ Space and say “What time is it?”") {
                    Button("Try It", action: tryIt).buttonStyle(.borderedProminent).controlSize(.large)
                }
            }
        }
        .padding(14)
        .frame(minHeight: 64)
        .modifier(CardGlass(tint: perms.checked ? (step == nil ? Color.green : .accentColor).opacity(0.14) : nil))
    }

    private func row(_ kind: Permissions.Kind) -> some View {
        HStack(spacing: 14) {
            SymbolTile(symbol: kind.symbol, color: kind.required ? .accentColor : .gray)
            Row(title: kind.title, help: kind.why) {
                switch perms.states[kind] {
                case nil: Text("Checking…").foregroundStyle(Color.quiet)
                case .granted: AllowedLabel()
                default: Button(perms.button(kind)) { Task { await perms.request(kind) } }.accessibilityLabel("\(perms.button(kind)): \(kind.title)")
                }
            }
        }
    }
}

struct CommandsPane: View {
    @State private var query: String

    /// `query` only seeds the search field.
    init(query: String = "") { _query = State(initialValue: query) }

    var body: some View {
        let groups = CommandGroup.matching(query)
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Start with “Hey Vox”, or hold ⌥ Space. Join commands with “and”. These are examples: use your own words, and the on-device model works out the rest.")
                    .foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.quiet).accessibilityHidden(true)
                    TextField("Search commands", text: $query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { query = "" }
                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color.quiet)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .glassEffect(.regular, in: .capsule)
            }
            if groups.isEmpty {
                ContentUnavailableView {
                    Label("No example with “\(query)”", systemImage: "text.magnifyingglass")
                } description: {
                    Text("Say it anyway: ENTITY Voice understands far more than these examples.")
                }
                .frame(maxWidth: .infinity, minHeight: 260)
            }
            ForEach(groups) { group in
                Card(title: group.title, symbol: group.symbol) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 9) {
                        ForEach(group.phrases, id: \.self) { Text("“\($0)”").lineLimit(1).textSelection(.enabled) }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

/// What the "What Can I Say?" page shows. `Vox --self-test` checks that every phrase is a command.
struct CommandGroup: Identifiable {
    let title: String, symbol: String
    var phrases: [String]
    var id: String { title }

    static let all = [
        CommandGroup(title: "Apps and web", symbol: "square.grid.2x2.fill", phrases: [
            "Open Safari and YouTube", "Quit Spotify", "Switch to Notes", "Go to github.com", "Search best laptops under 1 lakh",
            "Search cats on YouTube", "New tab", "Close tab", "Go back", "Scroll down"]),
        CommandGroup(title: "Music and video", symbol: "music.note", phrases: [
            "Play Kesariya", "Play Arijit Singh on Spotify", "Play a random LTT video", "Watch the latest MKBHD video",
            "Play lofi beats on Apple Music", "Pause", "Next song", "What's playing?"]),
        CommandGroup(title: "Typing and text", symbol: "character.cursor.ibeam", phrases: [
            "Type hello world, stop typing", "Fix grammar", "Make this more formal", "Translate this to Hindi", "Summarize this",
            "Summarize this page", "Read my clipboard"]),
        CommandGroup(title: "Messages", symbol: "message.fill", phrases: [
            "Message Rahul saying I'm on my way", "WhatsApp Mom that I reached", "Email Priya saying it's done", "Send it"]),
        CommandGroup(title: "Time and plans", symbol: "calendar", phrases: [
            "Set a timer for 10 minutes", "Set an alarm for 7 AM", "How much time is left?", "Remind me to call Mom tomorrow at 9",
            "What's on my calendar today?", "Add meeting with Rahul at 5", "Make a note buy milk"]),
        CommandGroup(title: "Answers", symbol: "sparkles", phrases: [
            "What's the weather?", "Will it rain tomorrow?", "What's 18 percent of 2400?", "Convert 100 dollars to rupees",
            "Who won the 2011 World Cup?", "Directions to the airport", "Coffee shops near me", "Flip a coin"]),
        CommandGroup(title: "Your Mac", symbol: "desktopcomputer", phrases: [
            "Set volume to 40", "Set brightness to 70", "Turn off Wi-Fi", "Dark mode", "Take a screenshot", "Maximize", "Tile left",
            "Open downloads", "Open file resume", "Run shortcut Good Morning", "Lock screen", "Restart"]),
    ]

    /// Groups whose name matches, whole; otherwise only the phrases that match.
    static func matching(_ query: String) -> [CommandGroup] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.compactMap { group in
            if group.title.localizedCaseInsensitiveContains(q) { return group }
            var hit = group
            hit.phrases = group.phrases.filter { $0.localizedCaseInsensitiveContains(q) }
            return hit.phrases.isEmpty ? nil : hit
        }
    }
}

private struct AboutPane: View {
    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                MarkTile(size: 112).padding(.bottom, 6)
                Text("ENTITY Voice").font(.system(size: 28, weight: .bold, design: .rounded))
                Text("Version \(Self.version)").foregroundStyle(Color.quiet).textSelection(.enabled)
                Text("On-device voice control for your Mac.").font(.title3).foregroundStyle(Color.quiet)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            Card {
                fact("waveform", "Speech", "Recognized on this Mac by Apple SpeechAnalyzer. Your voice stays here.")
                fact("sparkles", "Understanding", "Clear commands run by rule. Anything else goes to the Apple Intelligence model on this Mac.")
                fact("globe", "Web", "Only what you ask for: answers (DuckDuckGo), weather, songs and exchange rates.")
            }
            HStack(spacing: 10) {
                Link(destination: URL(string: "https://github.com/kkjjkamal123/ENTITY-Voice")!) {
                    Label("Website", systemImage: "globe")
                }
                Link(destination: URL(string: "https://github.com/kkjjkamal123/ENTITY-Voice/blob/main/CHANGELOG.md")!) {
                    Label("What's New", systemImage: "sparkles")
                }
            }
            .buttonStyle(.glass)
            Text("© 2026 ENTITY").font(.caption).foregroundStyle(Color.quiet)
        }
    }

    private func fact(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            SymbolTile(symbol: symbol, color: .accentColor)
            Row(title: title, help: text) { EmptyView() }
        }
    }
}

/// The ENTITY Voice mark on its black tile, as in the app icon. It settles in with a spring when shown.
struct MarkTile: View {
    let size: CGFloat
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.02)], startPoint: .top, endPoint: .bottom))
            .overlay {
                EntityMarkShape()
                    .fill(.white)
                    .padding(size * 0.2)
                    .shadow(color: .white.opacity(0.35), radius: size * 0.03)
            }
            .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(.white.opacity(0.14)))
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.25), radius: size * 0.08, y: size * 0.04)
            .scaleEffect(shown || reduceMotion ? 1 : 0.85)
            .opacity(shown ? 1 : 0)
            .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { shown = true } }
            .accessibilityLabel("ENTITY Voice")
    }
}
