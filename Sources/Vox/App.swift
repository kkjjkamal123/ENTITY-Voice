import AppKit
import AVFoundation
import ApplicationServices
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private let settings = Settings.shared
    private let listener = Listener()
    private let stream = CommandStream()
    private let fallbackStream = CommandStream()
    private let brain = Brain()
    private lazy var executor = Executor(brain: brain)
    private let hud = HUD()
    private var statusItem: NSStatusItem!
    private var hotkey: Hotkey?
    private var ready = false
    private var pressedAt: TimeInterval = 0
    private var startedByPress = false

    // Hands-free ("Hey Vox") state. The transcript is shared between waiting and commanding;
    // `wakeIndex` is the word where the current command starts.
    private var awake = false
    private var weakWake = false
    private var wakeIndex = 0
    private var lastFinal = "", lastVolatile = ""
    private var screenAsleep = false
    private var settleWork: DispatchWorkItem?
    /// Hands-free restarts after the mic or recognizer failed; backs off so a missing mic costs nothing.
    private var restartWork: DispatchWorkItem?
    private var restartAttempts = 0
    private var handsFreeSince: Date?
    /// The last few commands for the menu's Recent list. Kept in memory only, never written to disk.
    private var recent: [(when: Date, text: String, symbol: String, failed: Bool)] = []

    private var shouldRunHandsFree: Bool { settings.handsFree && ready && !screenAsleep }

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        refreshIcon()

        wire()
        hotkey = Hotkey(down: { [weak self] at in Task { @MainActor in self?.hotkeyDown(at: at) } },
                        up: { [weak self] at in Task { @MainActor in self?.hotkeyUp(at: at) } })

        let ws = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.sessionDidResignActiveNotification, true),
                               (NSWorkspace.screensDidWakeNotification, false), (NSWorkspace.sessionDidBecomeActiveNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screenAsleep = asleep; self?.syncHandsFree() }
            }
        }
        // After the Mac sleeps, the audio engine can come back silently dead; start it fresh.
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartHandsFree() }
        }
        UNUserNotificationCenter.current().delegate = self
        Schedule.shared.restore()
        // A login item registered by an older copy (1.3's /Applications/Vox.app) points at the old path.
        let d = UserDefaults.standard
        if d.string(forKey: "appPath") != Bundle.main.bundlePath {
            if settings.launchAtLogin { settings.launchAtLogin = false; settings.launchAtLogin = true }
            d.set(Bundle.main.bundlePath, forKey: "appPath")
        }

        if !settings.onboarded {
            SettingsWindow.shared.show(.welcome)
            settings.onboarded = true
        } else if !AXIsProcessTrusted() {
            SettingsWindow.shared.show(.permissions)
        }

        prepareSpeech()
    }

    /// Opening the app again (Finder, Spotlight, Launchpad) while it runs in the menu bar shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { SettingsWindow.shared.show(.general) }
        return true
    }

    /// Sets up the recognizer (the first time, that downloads the on-device speech model). If it fails, say so
    /// once, then retry quietly every minute, so a Mac that was offline at first launch recovers by itself.
    private func prepareSpeech(attempt: Int = 0) {
        Task {
            do {
                try await listener.prepare(contextNames: Parser.vocabulary + AppIndex.shared.contextualNames)
                ready = true
                syncHandsFree()
            } catch {
                NSLog("Vox: speech setup failed: \(error)")
                if attempt == 0 {
                    alert("Speech setup failed", "\(error.localizedDescription)\n\nCheck that your language is supported for on-device dictation and that the Mac is online. ENTITY Voice will keep trying.")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 60) { self.prepareSpeech(attempt: attempt + 1) }
            }
        }
    }

    private func wire() {
        listener.voiceProcessing = settings.echoCancellation
        listener.preferBuiltInMic = settings.builtInMic
        settings.onChange = { [weak self] in
            guard let self else { return }
            if listener.voiceProcessing != settings.echoCancellation || listener.preferBuiltInMic != settings.builtInMic {
                listener.voiceProcessing = settings.echoCancellation
                listener.preferBuiltInMic = settings.builtInMic
                restartHandsFree()
            }
            syncHandsFree()
        }
        SettingsWindow.shared.speak = { [weak self] in self?.executor.speak($0) }
        SettingsWindow.shared.talk = { [weak self] in self?.talk() }
        SettingsWindow.shared.connectSpotify = { [weak self] in self?.connectSpotify() }

        executor.onStart = { [weak self] in self?.hud.started($0) }
        executor.onDone = { [weak self] action, outcome in
            guard let self else { return }
            trace("did \(action) → \(outcome)")
            hud.did(action, outcome)
            remember(action, outcome)
            // One command, then back to sleep: a short pause ends the session unless you're dictating
            // or Vox is waiting for a yes/no.
            if case .asking = outcome { return }
            switch action {
            case .beginDictation, .type, .backspace: listener.setTimeout(2.5)
            default: listener.setTimeout(stream.isDictating ? 2.5 : 1.0)
            }
        }
        executor.onPrompt = { [weak self] _ in self?.listenForAnswer() }
        executor.onStopListening = { [weak self] in self?.endCommand() }
        executor.onSpeaking = { [weak self] speaking in
            guard let self else { return }
            if !speaking, executor.awaitingAnswer { listener.grace(9) }      // time to answer, counted from the end of the question
            listener.muted = speaking
            hud.speaking(speaking)
        }

        Schedule.shared.onFire = { [weak self] alarm in
            guard let self else { return }
            let text = alarm.isTimer ? "Your \(alarm.timerName) timer is done." : "It's \(alarm.label). This is your alarm."
            hud.answer(text)
            for i in 0..<3 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.2) { NSSound(named: "Glass")?.play() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) { self.executor.speak(text) }
        }

        hud.onVisibilityChange = { [weak self] in self?.listener.reportsLevel = $0 }
        listener.onLevel = { [weak self] in self?.hud.level($0) }
        stream.emit = { [weak self] action in
            guard let self else { return }
            // A weak wake ("he works…" at the start of a sentence) may be someone else talking: run clear
            // commands, but never answer an open question out loud.
            if weakWake, case .ask = action { hud.note("Say “Hey Vox” to ask a question"); return }
            executor.enqueue(action)
        }
        fallbackStream.emit = { [weak self] in self?.executor.enqueue($0) }
        stream.onUnparsed = { [weak self] in self?.askBrain($0) }
        fallbackStream.onUnparsed = { [weak self] text in
            guard let self else { return }
            hud.note("Didn't understand: \(text)")
            if settings.feedback != .quiet { executor.speak("Sorry, I didn't get that.") }
        }

        listener.onText = { [weak self] in self?.heard(final: $0, volatile: $1) }
        listener.onIdle = { [weak self] in self?.idle() }
        listener.onEnded = { [weak self] in self?.micClosed(final: $0) }
        listener.onConfigChange = { [weak self] in
            guard let self else { return }
            // Hands-free: start again on the new device. A ⌥Space session: end it cleanly rather than
            // leave it listening to a mic that no longer delivers audio.
            if listener.continuous { restartHandsFree() } else { Task { await self.listener.stop() } }
        }
        listener.chooseFinal = { best, alternatives in
            // Keep the recognizer's top guess unless an alternative is clearly more command-like.
            let top = Parser.score(best)
            return alternatives.map { ($0, Parser.score($0)) }.filter { $0.1 > top + 1 }.max { $0.1 < $1.1 }?.0 ?? best
        }
    }

    // MARK: Transcript

    private func heard(final: String, volatile: String) {
        lastFinal = final; lastVolatile = volatile
        if listener.continuous && !awake {
            let words = (final + " " + volatile).split(whereSeparator: \.isWhitespace).map(String.init)
            guard let m = Wake.find(raw: words) else {
                if final.split(whereSeparator: \.isWhitespace).count > 24 { listener.trimTranscript(keepingLast: 4) }
                return
            }
            wake(at: m.next)
            weakWake = !m.strong
            trace("woke (\(m.strong ? "strong" : "weak")) on: \(words.joined(separator: " "))")
        }
        let (f, v) = listener.continuous ? afterWake(final, volatile) : (final, volatile)
        hud.text(final: f, volatile: v)
        stream.update(final: f, volatile: v)
        // The command has begun: the thinking time after "Hey Vox" is over, so a pause now ends it.
        if awake || !listener.continuous, !(f + v).isEmpty { listener.grace(0) }
        if stream.holding { listener.setTimeout(stream.isDictating ? 2 : 1.2) }      // room to think mid-message

        // If the recognizer's guess stays the same for a moment, act on it now rather than waiting for it
        // to commit the words.
        settleWork?.cancel()
        guard !v.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in self?.stream.settle() }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// The part of the transcript after "Hey Vox", split back into its final and volatile parts.
    private func afterWake(_ final: String, _ volatile: String) -> (String, String) {
        let f = final.split(whereSeparator: \.isWhitespace), v = volatile.split(whereSeparator: \.isWhitespace)
        return (f.dropFirst(min(wakeIndex, f.count)).joined(separator: " "),
                v.dropFirst(max(0, wakeIndex - f.count)).joined(separator: " "))
    }

    private func wake(at index: Int, chime: Bool = true) {
        awake = true
        weakWake = false
        wakeIndex = index
        listener.gateBypassed = true
        stream.reset()
        executor.stopSpeaking()
        listener.grace(6)          // give time to think of the command after "Hey Vox"
        hud.show()
        hud.setListening(true)
        if chime, settings.soundEffects { NSSound(named: "Tink")?.play() }
        refreshIcon()
    }

    /// Vox asked a yes/no question: keep (or start) listening for the answer without a wake word.
    private func listenForAnswer() {
        if listener.running && listener.continuous {
            if !awake { wake(at: (lastFinal + " " + lastVolatile).split(whereSeparator: \.isWhitespace).count, chime: false) }
            listener.grace(9)
            listener.setTimeout(3)
        } else if listener.running {
            listener.grace(9)
            listener.setTimeout(3)
        } else {
            startSession(chime: false)
            listener.grace(9)
        }
    }

    /// Continuous mode: speech paused long enough that the command (if any) is over.
    private func idle() {
        if awake { endCommand() } else { clearTranscript() }
    }

    private func endCommand() {
        settleWork?.cancel()
        trace("command over: \(lastFinal) | \(lastVolatile)")
        guard listener.continuous else { Task { await listener.stop() }; return }
        guard awake else { return }
        let (f, v) = afterWake(lastFinal, lastVolatile)
        stream.finish(final: f + " " + v)
        awake = false
        listener.gateBypassed = false
        clearTranscript()
        if settings.soundEffects { NSSound(named: "Pop")?.play() }
        hud.setListening(false)
        hud.hide()
        refreshIcon()
    }

    private func clearTranscript() {
        listener.resetTranscript()
        lastFinal = ""; lastVolatile = ""; wakeIndex = 0
    }

    private func micClosed(final: String) {
        listener.gateBypassed = false
        if awake {
            // The mic closed mid-command (device change, recognizer error): still run what was said.
            let (f, v) = afterWake(lastFinal, lastVolatile)
            stream.finish(final: f + " " + v)
            awake = false
        } else if !listener.continuous {
            stream.finish(final: final)
            if settings.soundEffects { NSSound(named: "Pop")?.play() }
        }
        hud.setListening(false)
        hud.hide()
        clearTranscript()
        refreshIcon()
        // A hotkey session just ended, or hands-free stopped unexpectedly: go back to waiting for "Hey Vox".
        if !listener.continuous { syncHandsFree() } else if shouldRunHandsFree, !listener.running {
            // Only a listener that ran steadily for a while earns a quick restart; one that keeps dying right
            // after starting backs off, so a persistent fault can't keep the mic and recognizer cycling.
            if let t = handsFreeSince, Date().timeIntervalSince(t) > 30 { restartAttempts = 0 }
            scheduleRestart()
        }
    }

    private func askBrain(_ text: String) {
        guard !Parser.normalize(text).isEmpty, !weakWake else { return }
        // One unknown word is a misheard fragment (often left over after a command); don't apologize for it.
        // Likewise a word or two left over after a command that already ran ("restart… my mac").
        let n = text.split(whereSeparator: \.isWhitespace).count
        guard n >= 2, n > 2 || stream.ran == 0 else { hud.note("Didn't catch: \(text)"); return }
        guard brain.isAvailable else {
            hud.note("Didn't understand: \(text)")
            executor.speak("Sorry, I didn't get that.")
            return
        }
        hud.thinking()
        Task {
            let commands = await brain.rewrite(text)
            if commands.isEmpty {
                hud.note("Didn't understand: \(text)")
                if settings.feedback != .quiet { executor.speak("Sorry, I didn't get that.") }
            }
            for c in commands { fallbackStream.runOnce(c) }
        }
    }

    // MARK: Hotkey

    private func hotkeyDown(at time: TimeInterval) {
        pressedAt = time
        if listener.running && listener.continuous {
            if awake { startedByPress = false; endCommand() } else {
                startedByPress = true
                wake(at: (lastFinal + " " + lastVolatile).split(whereSeparator: \.isWhitespace).count)
            }
        } else if listener.running || listener.waiting {
            startedByPress = false
            Task.immediate { await listener.stop() }
        } else {
            startedByPress = true
            startSession()
        }
    }

    /// Held longer than a tap: push-to-talk, so finish on release.
    private func hotkeyUp(at time: TimeInterval) {
        guard startedByPress, Hotkey.held(from: pressedAt, to: time) else { return }
        startedByPress = false
        if listener.waiting || !listener.continuous { Task.immediate { await listener.stop() } } else { endCommand() }
    }

    // MARK: Listener lifecycle

    /// Start or stop the always-on listener to match settings and screen state.
    private func syncHandsFree() {
        refreshIcon()
        if shouldRunHandsFree && !listener.running && !listener.waiting {
            restartWork?.cancel(); restartWork = nil
            Task {
                do {
                    try await listener.start(continuous: true, shouldStart: { shouldRunHandsFree })
                    handsFreeSince = Date()
                } catch is CancellationError {
                } catch {
                    NSLog("Vox: hands-free start failed: \(error)")
                    scheduleRestart()
                }
                refreshIcon()
            }
        } else if !shouldRunHandsFree && listener.running && listener.continuous {
            Task.immediate { await listener.stop() }
        }
    }

    /// Try hands-free again after a failure: 1, 2, 4 … 60 s apart, so a missing mic or a denied permission
    /// costs almost nothing, while a brief glitch (headphones reconnecting) recovers within a second.
    private func scheduleRestart() {
        guard restartWork == nil else { return }
        let delay = min(60, pow(2, Double(restartAttempts)))
        restartAttempts += 1
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            restartWork = nil
            syncHandsFree()
        }
        restartWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func restartHandsFree() {
        guard listener.running && listener.continuous else { syncHandsFree(); return }
        Task {
            await listener.stop()
            try? await Task.sleep(for: .milliseconds(300))
            syncHandsFree()
        }
    }

    private func startSession(chime: Bool = true) {
        if [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio)) {
            flash("Microphone access is off. Allow it in Permissions.", symbol: "mic.slash.fill")
            SettingsWindow.shared.show(.permissions)
            return
        }
        guard ready else { flash("Getting speech recognition ready. One moment…", symbol: "hourglass"); return }
        executor.stopSpeaking()
        // Immediate: a second ⌥Space already in line must find the listener opening, and close it.
        Task.immediate {
            defer { syncHandsFree() }      // a session that never opened hands back to "Hey Vox" too
            var began = false
            do {
                try await listener.start(onStarting: {
                    began = true
                    stream.reset()
                    hud.show(reset: chime)
                    hud.setListening(true)
                    if chime, settings.soundEffects { NSSound(named: "Tink")?.play() }
                })
            } catch is CancellationError {
                // Tapped again while the mic was still opening: just close the popup.
                guard began, !listener.running, !listener.waiting else { return }
                hud.setListening(false)
                hud.hide()
            } catch {
                guard !listener.running, !listener.waiting else { return }
                NSLog("Vox: start failed: \(error)")
                hud.setListening(false)
                hud.note("No microphone is available. Connect one or check Sound settings.", symbol: "mic.slash.fill")
                hud.hide(after: 3)
            }
        }
    }

    /// A short-lived popup for a problem that stops listening before it starts.
    private func flash(_ text: String, symbol: String) {
        hud.show()
        hud.note(text, symbol: symbol)
        hud.hide(after: 3)
    }

    private func remember(_ action: Action, _ outcome: Executor.Outcome) {
        switch action {
        case .type, .backspace, .beginDictation, .stopListening, .confirm: return
        default: break
        }
        var text = action.description, failed = false
        switch outcome {
        case .failed(let t): text += " · " + t; failed = true
        case .info(let t): text += " · " + t
        case .done, .asking: break
        }
        recent.insert((Date(), text, failed ? "exclamationmark.triangle" : action.symbol, failed), at: 0)
        if recent.count > 8 { recent.removeLast() }
    }

    // MARK: Menu

    private var status: VoiceStatus {
        if [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio)) { return .microphoneOff }
        if !ready { return .starting }
        if awake || (listener.running && !listener.continuous) { return .listening }
        if listener.running { return .waiting }
        return settings.handsFree && screenAsleep ? .paused : .pushToTalk
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = status
        menu.addItem(.sectionHeader(title: status.title))
        if status == .microphoneOff { menu.addItem(item("Allow Microphone…", #selector(openPermissions), symbol: "mic.slash")) }
        if hotkey?.registered == false { menu.addItem(info("⌥Space is taken by another app", symbol: "exclamationmark.triangle")) }

        menu.addItem(item("Talk to ENTITY Voice", #selector(talk), " ", [.option], symbol: "mic"))
        let hf = item("Listen for “Hey Vox”", #selector(toggleHandsFree), symbol: "ear")
        hf.state = settings.handsFree ? .on : .off
        menu.addItem(hf)

        let alarms = Schedule.shared.alarms.sorted { $0.fire < $1.fire }
        if !alarms.isEmpty {
            menu.addItem(.sectionHeader(title: "Timers and Alarms"))
            for a in alarms {
                let when = a.isTimer ? "\(a.timerName) timer · ends \(a.fire.formatted(date: .omitted, time: .shortened))"
                    : "Alarm · \(Schedule.spoken(a.fire))"
                let sub = NSMenu()
                let cancel = NSMenuItem(title: "Cancel", action: #selector(cancelAlarm(_:)), keyEquivalent: "")
                cancel.target = self
                cancel.representedObject = a.id
                sub.addItem(cancel)
                let it = info(when, symbol: a.isTimer ? "timer" : "alarm")
                it.isEnabled = true
                it.submenu = sub
                menu.addItem(it)
            }
        }

        if !recent.isEmpty {
            menu.addItem(.sectionHeader(title: "Recent"))
            for r in recent {
                let it = info(r.text.count > 60 ? r.text.prefix(59) + "…" : r.text, symbol: r.symbol, described: r.failed ? "Failed" : nil)
                it.toolTip = r.text + "\n" + r.when.formatted(date: .omitted, time: .shortened)
                menu.addItem(it)
            }
        }

        menu.addItem(.separator())
        menu.addItem(item("What Can I Say?", #selector(openCommands), symbol: "text.bubble"))
        menu.addItem(item(Spotify.Credentials.saved ? "Spotify Connected…" : "Connect Spotify…", #selector(connectSpotify), symbol: "music.note"))
        menu.addItem(item("Settings…", #selector(openSettings), ",", symbol: "gearshape"))
        if !brain.isAvailable { menu.addItem(info("Turn on Apple Intelligence for smarter answers", symbol: "sparkles")) }
        menu.addItem(.separator())
        menu.addItem(item("About ENTITY Voice", #selector(openAbout), symbol: "info.circle"))
        menu.addItem(item("Quit ENTITY Voice", #selector(NSApplication.terminate(_:)), "q"))
    }

    /// A line that only tells something.
    private func info(_ title: String, symbol: String, described: String? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: described)
        i.isEnabled = false
        return i
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command], symbol: String? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        i.keyEquivalentModifierMask = key.isEmpty ? [] : mods
        i.target = action == #selector(NSApplication.terminate(_:)) ? nil : self
        return i
    }

    @objc private func talk() { hotkeyDown(at: 0); startedByPress = false }
    @objc private func toggleHandsFree() { settings.handsFree.toggle() }
    @objc private func openSettings() { SettingsWindow.shared.show(.general) }
    @objc private func openCommands() { SettingsWindow.shared.show(.commands) }
    @objc private func openPermissions() { SettingsWindow.shared.show(.permissions) }
    @objc private func openAbout() { SettingsWindow.shared.show(.about) }
    @objc private func cancelAlarm(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { Schedule.shared.cancel(id) }
    }

    /// Spotify Web API app credentials, used only to look up track IDs for "play …".
    @objc private func connectSpotify() {
        let a = NSAlert()
        a.messageText = "Connect Spotify"
        a.informativeText = """
            Optional: makes “play …” find the exact song every time.
            1. Open developer.spotify.com/dashboard and log in.
            2. Create app → any name, Redirect URI: http://127.0.0.1:8888, tick “Web API”.
            3. Open the app’s Settings and paste its Client ID and Client Secret here.
            They are stored in your Keychain and only used to search.
            """
        let id = NSTextField(frame: NSRect(x: 0, y: 30, width: 300, height: 24))
        id.placeholderString = "Client ID"
        let secret = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        secret.placeholderString = "Client Secret"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 54))
        box.addSubview(id); box.addSubview(secret)
        a.accessoryView = box
        let connected = Spotify.Credentials.saved
        a.addButton(withTitle: "Connect")
        a.addButton(withTitle: "Open Dashboard")
        a.addButton(withTitle: "Cancel")
        if connected {
            a.messageText = "Spotify is connected"
            a.addButton(withTitle: "Disconnect")
        }
        NSApp.activate()
        a.window.initialFirstResponder = id
        switch a.runModal() {
        case .alertFirstButtonReturn:
            // Pasted values often bring a trailing newline along.
            let i = id.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let s = secret.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !i.isEmpty, !s.isEmpty else { alert("Spotify not connected", "Paste both the Client ID and the Client Secret."); return }
            Task {
                if await Spotify.Credentials.verify(id: i, secret: s) {
                    if Spotify.Credentials.save(id: i, secret: s) {
                        alert("Spotify connected", "Say “Hey Vox, play Kesariya”.")
                    } else {
                        alert("Couldn’t save to the Keychain", "Spotify accepted them, but macOS didn’t let ENTITY Voice store them. Try again.")
                    }
                } else {
                    alert("Spotify didn’t accept those", "Check the Client ID and Secret and try again.")
                }
            }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(URL(string: "https://developer.spotify.com/dashboard")!)
        case NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1):
            Spotify.Credentials.remove()
        default: break
        }
    }

    private static let markIdle = EntityMark.menuBarImage(active: false)
    private static let markActive = EntityMark.menuBarImage(active: true)

    /// The ENTITY Voice mark; its capsule fills in while ENTITY Voice is taking a command.
    private func refreshIcon() {
        if SettingsWindow.shared.status != status { SettingsWindow.shared.status = status }
        let active = awake || (listener.running && !listener.continuous)
        statusItem.button?.image = active ? Self.markActive : Self.markIdle
        statusItem.button?.toolTip = active ? "ENTITY Voice · Listening" : listener.running ? "ENTITY Voice · Waiting for “Hey Vox”" : "ENTITY Voice · Hold ⌥Space to talk"
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate()
        a.runModal()
    }

    // Show timer/alarm notifications even though Vox is technically the active app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .sound] }
}

/// Developer trace for live tests: launch with VOX_LOG=/path to record wakes, commands and outcomes.
/// Only in `./build.sh --dev` builds: the trace holds what you said, and in a normal build any process that
/// launches Vox could point it at a file of its choosing.
@MainActor func trace(_ s: String) {
    #if VOX_DEV
    guard let p = ProcessInfo.processInfo.environment["VOX_LOG"] else { return }
    if !FileManager.default.fileExists(atPath: p) { FileManager.default.createFile(atPath: p, contents: nil) }
    guard let h = FileHandle(forWritingAtPath: p) else { return }
    h.seekToEndOfFile()
    h.write(Data((Date().formatted(.dateTime.hour().minute().second()) + "  " + s + "\n").utf8))
    try? h.close()
    #endif
}
