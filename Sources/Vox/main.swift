import AVFoundation
import AppKit
import SwiftUI
import ApplicationServices
import FoundationModels

// `Vox --simulate "open safari and youtube"` feeds the text word by word, the way live recognition does,
// and prints each action at the moment it would fire. Nothing is executed. With `--wake`, the text must
// contain "hey vox" and only what follows it is treated as a command.
let args = CommandLine.arguments

#if VOX_DEV
// `Vox --snapshots <dir> [--only <text>]`: every popup state and Settings page, light and dark, as PNGs.
if let i = args.firstIndex(of: "--snapshots"), i + 1 < args.count {
    let only = args.firstIndex(of: "--only").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    MainActor.assumeIsolated { Snapshots.run(to: args[i + 1], only: only) }
}
// `Vox --idle-test <seconds>`: CPU with the popup hidden and Settings closed, then with each Settings page open.
if let i = args.firstIndex(of: "--idle-test"), i + 1 < args.count, let secs = Double(args[i + 1]) {
    MainActor.assumeIsolated { Snapshots.idle(seconds: secs) }
}
#endif

// `Vox --hud-test <seconds>`: show the live popup listening to a fake voice, to measure what drawing it costs.
if let i = args.firstIndex(of: "--hud-test"), i + 1 < args.count, let secs = Double(args[i + 1]) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    MainActor.assumeIsolated {
        // `--backdrop`: a plain backdrop under the popup, so screenshots show the glass without other windows.
        if args.contains("--backdrop"), let screen = NSScreen.main {
            let f = NSRect(x: screen.frame.midX - 420, y: screen.visibleFrame.maxY - 300, width: 840, height: 300)
            let w = NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(NSWindow.Level.statusBar.rawValue - 1)
            w.contentView = NSHostingView(rootView: ZStack {
                LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.22), Color(red: 0.30, green: 0.18, blue: 0.40)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(Color(red: 0.2, green: 0.6, blue: 1)).frame(width: 260).blur(radius: 60).offset(x: -250, y: -40)
                Circle().fill(Color(red: 1, green: 0.4, blue: 0.5)).frame(width: 220).blur(radius: 60).offset(x: 260, y: 60)
            })
            w.orderFrontRegardless()
        }
        let hud = HUD()
        hud.show()
        hud.setListening(true)
        hud.text(final: "Open YouTube and play a random", volatile: "LTT video")
        let t0 = Date()
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated { hud.level(Float(0.3 + 0.3 * sin(Date().timeIntervalSince(t0) * 6))) }
        }
        // `--answer`: halfway through, finish the command and speak a reply (for screenshots of every state).
        if args.contains("--answer") {
            DispatchQueue.main.asyncAfter(deadline: .now() + secs / 2) {
                hud.setListening(false)
                hud.speaking(true)
                hud.did(.openURL(URL(string: "https://youtube.com")!, label: "YouTube", browser: nil), .done)
                hud.did(.play("random LTT video", service: .youtube), .info("Playing “Building the Rarest PC”."))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + secs) { exit(0) }
    }
    app.run()
}

// `Vox --self-test`: checks of helpers the phrase suites can't reach (no permissions, nothing executed).
// Prints one line per failure, then "N/M passed"; test.sh adds these to its count.
if args.contains("--self-test") {
    MainActor.assumeIsolated {
        var total = 0, failed = 0
        func check(_ name: String, _ got: String?, _ want: String?) {
            total += 1
            if got != want { failed += 1; print("✗ \(name)\n    got:  \(got ?? "nil")\n    want: \(want ?? "nil")") }
        }
        check("spoken email", Messaging.spokenEmail("john at gmail dot com"), "john@gmail.com")
        check("spoken email, dotted name", Messaging.spokenEmail("priya dot k at outlook dot co dot in"), "priya.k@outlook.co.in")
        check("typed email", Messaging.spokenEmail("priya.k@outlook.com"), "priya.k@outlook.com")
        check("a name is not an email", Messaging.spokenEmail("rahul sharma"), nil)
        check("'at' alone is not an email", Messaging.spokenEmail("mom at home"), nil)
        check("youtube title escapes", YouTube.decodeJSONString(#"Tom \u0026 Jerry \"Live\" caf\u00e9"#), "Tom & Jerry \"Live\" café")
        check("youtube title, broken escape kept", YouTube.decodeJSONString(#"bad \x"#), #"bad \x"#)
        let shot = Executor.screenshotPath(now: Date(timeIntervalSince1970: 0))
        check("screenshot name", shot.hasSuffix(".png") && shot.contains("/ENTITY Voice Screenshot 19") ? "ok" : shot, "ok")
        check("screenshot names differ", Executor.screenshotPath() != Executor.screenshotPath(now: Date().addingTimeInterval(1)) ? "ok" : "same", "ok")
        check("percent", Calc.evaluate("15 percent of 2400").map(Calc.format), "360")
        check("power", Calc.evaluate("2 to the power of 10").map(Calc.format), "1024")
        check("not math", Calc.evaluate("open safari").map(Calc.format), nil)
        check("same song", Spotify.sameSong("Kesariya — Pritam, Arijit Singh", "kesariya by arijit") ? "yes" : "no", "yes")
        check("different song", Spotify.sameSong("Tum Hi Ho — Arijit Singh", "kesariya") ? "yes" : "no", "no")
        check("unasked service dropped", Brain.keepService("play arijit on youtube", said: "put on some arijit"), "play arijit")
        check("mark rows even", Set(EntityMark.rows.map(\.count)).count == 1 ? "ok" : "ragged", "ok")
        let eCells = EntityMark.rows.enumerated().map { y, row in
            row.enumerated().filter { $0.element == "#" && EntityMark.insideCapsule(x: $0.offset, y: y) }.count
        }.reduce(0, +)
        check("mark E core is the ENTITY E (136 cells)", "\(eCells)", "136")

        // Lengths of time: a wrong one sets a wrong timer, and a huge one used to crash.
        for (said, want) in [("10 minutes", 600), ("1 hour 30 minutes", 5400), ("an hour and a half", 5400), ("half an hour", 1800), ("2 and a half minutes", 150),
                             ("1.5 hours", 5400), ("twenty five minutes", 1500), ("1 hour 30", 5400), ("5", 300), ("10 minutes to 5", 600)] {
            check("duration: \(said)", Parser.duration(said.split(separator: " ").map(String.init)).map(String.init), String(want))
        }
        for said in ["99999999999999999 hours", "2 stores"] {
            check("not a duration: \(said)", Parser.duration(said.split(separator: " ").map(String.init)).map(String.init), nil)
        }

        for (label, want) in [("10 minutes", "10-minute"), ("1 hour", "1-hour"), ("1 hour 30 minutes", "1 hour 30 minutes")] {
            check("timer name: \(label)", Schedule.Alarm(id: UUID(), fire: Date(), label: label, isTimer: true).timerName, want)
        }

        // The text of a message stays in it, even if the recognizer commits every word as it is heard.
        @MainActor func actions(_ said: String) -> [Action] {
            let stream = CommandStream()
            var out: [Action] = []
            stream.emit = { out.append($0) }
            stream.onUnparsed = { out.append(.say("unparsed: " + $0)) }
            var heard: [String] = []
            for w in said.split(separator: " ") { heard.append(String(w)); stream.update(final: heard.joined(separator: " "), volatile: ""); stream.settle() }
            stream.finish(final: said)
            return out
        }
        for (said, want) in [("message rahul saying hi, I'm on my way. How are you?", "hi, I'm on my way. How are you"),
                             ("message rahul saying lock the door and restart my mac", "lock the door and restart my mac"),
                             ("message rahul saying what are you up to", "what are you up to")] {
            let got = actions(said)
            if got.count == 1, case .message(_, let body, _) = got[0] { check("message body", body, want) } else { check("message body", "\(got)", want) }
        }
        let reminder = Parser.parse("remind me in 10 minutes to call mom".split(separator: " ").map(String.init), lastVerb: nil)?.actions.first
        if case .reminder(let what, let secs) = reminder { check("reminder, time first", "\(what) in \(secs ?? 0)", "call mom in 600") }
        else { check("reminder, time first", "\(String(describing: reminder))", "call mom in 600") }

        // A question is spoken, not cut off by the mic opening for the answer, and its time to answer starts when it has been read.
        final class SilentSpeech: AVSpeechSynthesizer {
            var current: AVSpeechUtterance?
            override func speak(_ u: AVSpeechUtterance) { current = u }
            override func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool { current = nil; return true }
        }
        let voice = SilentSpeech(), exec = Executor(brain: Brain(), speech: voice, findContact: {
            Messaging.Person(name: $0, phones: [], emails: [])
        })
        exec.onPrompt = { [unowned exec] _ in exec.stopSpeaking() }      // what opening the mic does in the app
        exec.report(.emptyTrash, exec.confirm("Really?") { .done })
        check("question is spoken", voice.current?.speechString, "Really?")
        exec.pending?.expires = .distantPast                             // reading it took longer than the time to answer
        if let u = voice.current { exec.finished(ObjectIdentifier(u)) }
        check("time to answer starts after the question", "\(exec.awaitingAnswer)", "true")
        exec.pending?.expires = .distantPast                             // nobody answered
        exec.speak("Something else.")
        if let u = voice.current { exec.finished(ObjectIdentifier(u)) }
        check("later speech doesn't revive an old question", "\(exec.awaitingAnswer)", "false")

        /// Runs asynchronous work to its end from here.
        @MainActor func wait(_ work: @escaping @MainActor () async -> Void) {
            var done = false
            Task { @MainActor in await work(); done = true }
            let deadline = Date().addingTimeInterval(5)
            while !done, Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
            if !done { print("✗ helper check timed out"); exit(1) }
        }
        var returns = 0, sent = false
        wait { _ = await exec.perform(.send, pressReturn: { returns += 1 }) }
        check("send it presses Return", "\(returns)", "1")
        _ = exec.confirm("Send the draft?") { sent = true; return .done }
        let split = actions("Don't. Send it")
        check("the recognizer split the request", split.map(\.description).joined(separator: ", "), "No, Send")
        wait {
            for action in split {
                _ = await exec.perform(action, pressReturn: { returns += 1 })
            }
        }
        check("split negation never presses Return or sends the draft", "\(returns) \(sent) \(exec.awaitingAnswer)", "1 false false")
        _ = exec.confirm("Send a fresh draft?") { sent = true; return .done }
        wait { _ = await exec.perform(.send, pressReturn: { returns += 1 }) }
        check("send it can answer a fresh confirmation", "\(returns) \(sent) \(exec.awaitingAnswer)", "1 true false")
        _ = exec.confirm("Send the first one?") { .done }
        wait { _ = await exec.perform(.message(to: "Test Contact", body: "hi", via: .iMessage)) }
        check("a new message drops the old question", "\(exec.awaitingAnswer)", "false")

        // ⌥Space (or a question) and then silence: the wait ends by itself, once, instead of keeping the mic open.
        let listener = Listener(), now = CFAbsoluteTimeGetCurrent()      // never started: no microphone is opened
        listener.grace(6)
        check("still waiting for a command", "\(listener.isOver(at: now + 5, continuous: true, silenceTimeout: 2))", "false")
        check("silence ends the wait", "\((0..<2).map { _ in listener.isOver(at: now + 7, continuous: true, silenceTimeout: 2) })", "[true, false]")

        // "Fix grammar" pastes only into the place the text came from; anywhere else the text stays on the clipboard.
        let here = TextTools.Place(app: 1, window: AXUIElementCreateApplication(1), field: AXUIElementCreateApplication(2), selection: CFRange(location: 5, length: 9))
        var otherApp = here, otherWindow = here, otherField = here, movedCursor = here
        otherApp = TextTools.Place(app: 7, window: here.window, field: here.field, selection: here.selection)
        otherWindow.window = AXUIElementCreateApplication(3)
        otherField.field = AXUIElementCreateApplication(3)
        movedCursor.selection = CFRange(location: 6, length: 0)
        var same = here
        same.field = AXUIElementCreateApplication(2)      // a second look at the same field is a new reference
        check("same place", "\(same == here)", "true")
        let board = NSPasteboard(name: .init("vox.self-test"))      // never the user's clipboard, and nothing is typed
        for (name, now) in [("another app", otherApp), ("another window", otherWindow), ("another field", otherField), ("the cursor moved", movedCursor), ("no app in front", nil)] {
            board.clearContents()
            var result = TextTools.Replacement.pasted
            wait { result = await TextTools.replaceSelection("Fixd text", at: here, with: "Fixed text", current: { now }, copy: { "Fixd text" }, paste: {}, on: board) }
            check("fix grammar, then \(name)", "\(result) \(board.string(forType: .string) ?? "")", "copied Fixed text")
        }
        // A web page that doesn't say what is selected: copying again shows that the user clicked somewhere else.
        var unseen = here
        unseen.field = nil; unseen.selection = nil
        var beforeCopy = unseen
        beforeCopy.field = here.window
        check("copy can reveal the same window's text field", "\(beforeCopy.matchesKnownLocation(here))", "true")
        check("copy cannot move to a different known window or selection", "\(here.matchesKnownLocation(otherWindow) || here.matchesKnownLocation(movedCursor))", "false")
        for copied in [nil, "Other text"] {
            var result = TextTools.Replacement.pasted
            wait { result = await TextTools.replaceSelection("Fixd text", at: unseen, with: "Fixed text", current: { unseen }, copy: { copied }, paste: {}, on: board) }
            check("selection not described, then \(copied ?? "nothing") selected", "\(result) \(board.string(forType: .string) ?? "")", "copied Fixed text")
        }
        var current = unseen, pastedText: String?, result = TextTools.Replacement.clipboardUnavailable
        let original = "\n\tFixd text \n\n", replacement = "\n\tFixed text \n\n"
        check("grammar replacement preserves surrounding whitespace", TextTools.spaced("Fixed text", like: original), replacement)
        wait {
            result = await TextTools.replaceSelection(original, at: unseen, with: "Fixed text", current: { current },
                copy: { current = otherApp; return original }, paste: { pastedText = board.string(forType: .string) }, on: board)
        }
        check("focus changed during copy, so nothing was pasted", "\(result) \(pastedText == nil) \(board.string(forType: .string) == replacement)", "copied true true")
        board.clearContents()
        board.setString("Previous clipboard", forType: .string)
        wait {
            result = await TextTools.replaceSelection(original, at: unseen, with: "Fixed text", current: { unseen },
                copy: { original }, paste: { pastedText = board.string(forType: .string) }, on: board)
        }
        check("the same unseen selection is replaced with its whitespace", result == .pasted ? pastedText : nil, replacement)
        check("paste restores the clipboard", board.string(forType: .string), "Previous clipboard")
        board.releaseGlobally()

        // Every example in "What Can I Say?" is a command the rules know.
        let unknown = CommandGroup.all.flatMap(\.phrases).filter { phrase in
            let stream = CommandStream()
            var ran = 0, missed = false
            stream.emit = { _ in ran += 1 }
            stream.onUnparsed = { _ in missed = true }
            stream.runOnce(phrase)
            return missed || ran == 0
        }
        check("examples are commands", unknown.joined(separator: ", "), "")
        check("search finds a phrase", CommandGroup.matching("wi-fi").flatMap(\.phrases).joined(), "Turn off Wi-Fi")
        check("search finds a group", "\(CommandGroup.matching("music and").first?.phrases.count ?? 0)", "8")

        // The popup: a step runs, then shows how it went; the answer to a question carries on the step that asked.
        let popup = HUDModel()
        @MainActor func steps() -> String { popup.steps.map { "\($0.text): \($0.state)" }.joined(separator: ", ") }
        popup.started(.setVolume(40))
        popup.settle()
        check("popup: running", steps() + " \(popup.phase)", "Volume 40%: running thinking")
        popup.did(.setVolume(40), .done)
        popup.did(.weather(place: nil, dayOffset: 0, rain: false), .failed(Executor.offlineText))
        check("popup: done and offline", steps() + " \(popup.phase)", "Volume 40%: done, Weather: offline done")
        popup.clear()
        popup.did(.emptyTrash, .asking("Really?"))
        popup.started(.confirm(true))
        popup.did(.confirm(true), .info("Trash emptied."))
        check("popup: yes", steps() + " " + (popup.answer ?? ""), "Empty Trash: done Trash emptied.")
        popup.clear()
        popup.did(.emptyTrash, .asking("Really?"))
        popup.did(.confirm(false), .info("OK, I won't."))
        check("popup: no", steps(), "Empty Trash: stopped")
        check("popup: long text keeps whole words", HUDModel.tail("remind me to send the summary to everyone", limit: 20), "… summary to everyone")

        // Control exactly when opening and closing complete, without the speech model or an audio device.
        final class SlowMicrophone: Microphone, @unchecked Sendable {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
            var onError: () -> Void = {}
            var opening: CheckedContinuation<Void, Never>?, closing: CheckedContinuation<Void, Never>?
            var isRunning = false
            @MainActor func start() async { await withCheckedContinuation { opening = $0 } }
            @MainActor func stop() async {
                await withCheckedContinuation { closing = $0 }
                isRunning = false
            }
        }
        let listenerUnderTest = Listener(), first = SlowMicrophone(), second = SlowMicrophone()
        listenerUnderTest.testMicrophone = first
        wait {
            let start = Task.immediate { @MainActor () -> String in
                do { try await listenerUnderTest.start(); return "listening" }
                catch is CancellationError { return "cancelled" }
                catch { return error.localizedDescription }
            }
            check("tap starts opening the microphone", "\(first.opening != nil)", "true")
            let stop = Task.immediate { @MainActor in await listenerUnderTest.stop() }
            while first.closing == nil { await Task.yield() }
            listenerUnderTest.testMicrophone = second
            let again = Task.immediate { @MainActor () -> String in
                do { try await listenerUnderTest.start(); return "listening" }
                catch is CancellationError { return "cancelled" }
                catch { return error.localizedDescription }
            }
            check("tap waits for the previous microphone to close", "\(listenerUnderTest.waiting) \(second.opening == nil)", "true true")
            let cancel = Task.immediate { @MainActor in await listenerUnderTest.stop() }
            check("another tap clears the pending start immediately", "\(listenerUnderTest.waiting)", "false")
            first.isRunning = true
            first.opening?.resume()
            var enabled = true
            let disabled = Task.immediate { @MainActor in
                do { try await listenerUnderTest.start(continuous: true, shouldStart: { enabled }); return false }
                catch { return error is CancellationError }
            }
            enabled = false
            let resumeHandsFree = Task.immediate { @MainActor in try await listenerUnderTest.start(continuous: true) }
            first.closing?.resume()
            await stop.value
            await cancel.value
            check("double tap while the mic opens", await start.value, "cancelled")
            check("closed while waiting for the last session", await again.value, "cancelled")
            check("the first microphone is closed", "\(first.isRunning)", "false")

            while second.opening == nil { await Task.yield() }
            second.isRunning = true
            second.opening?.resume()
            check("a queued Hey Vox start can be disabled during shutdown", "\(await disabled.value)", "true")
            check("Hey Vox resumes after a cancelled waiting start", "\((try? await resumeHandsFree.value) != nil && listenerUnderTest.running && listenerUnderTest.continuous)", "true")
            let close = Task.immediate { @MainActor in await listenerUnderTest.stop() }
            while second.closing == nil { await Task.yield() }
            second.closing?.resume()
            await close.value
            check("stop releases the restarted microphone", "\(listenerUnderTest.running || second.isRunning)", "false")

            // While the last session closes, ⌥Space goes before "Hey Vox"; a mic that won't open is an error, and is let go.
            let third = SlowMicrophone(), broken = SlowMicrophone()
            listenerUnderTest.testMicrophone = third
            let opened = Task.immediate { @MainActor in try? await listenerUnderTest.start() }
            third.isRunning = true
            third.opening?.resume()
            await opened.value
            do {
                try await listenerUnderTest.start(continuous: true)
                check("Hey Vox defers to an active hotkey session", "started", "cancelled")
            } catch {
                check("Hey Vox defers to an active hotkey session", error is CancellationError ? "cancelled" : error.localizedDescription, "cancelled")
            }
            let closeThird = Task.immediate { @MainActor in await listenerUnderTest.stop() }
            while third.closing == nil { await Task.yield() }
            listenerUnderTest.testMicrophone = broken
            let handsFree = Task.immediate { @MainActor () -> String in
                do { try await listenerUnderTest.start(continuous: true); return "listening" }
                catch is CancellationError { return "gave way" }
                catch { return error.localizedDescription }
            }
            let pressed = Task.immediate { @MainActor () -> String in
                do { try await listenerUnderTest.start(); return "listening" } catch { return error.localizedDescription }
            }
            third.closing?.resume()
            await closeThird.value
            check("Hey Vox gives way to ⌥Space", await handsFree.value, "gave way")
            while broken.opening == nil { await Task.yield() }
            broken.opening?.resume()
            while broken.closing == nil { await Task.yield() }
            broken.closing?.resume()
            check("a microphone that doesn't open is reported", await pressed.value, "The microphone didn't start")
            check("and let go", "\(listenerUnderTest.running || listenerUnderTest.waiting)", "false")
        }
        check("a tap is not a hold", "\([0.08, 0.39, 0.41, 2].map { Hotkey.held(from: 100, to: 100 + $0) })", "[false, false, true, true]")

        print("\(total - failed)/\(total) passed")
        exit(failed == 0 ? 0 : 1)
    }
}

if let i = args.firstIndex(of: "--simulate"), i + 1 < args.count {
    MainActor.assumeIsolated {
        let s = CommandStream()
        var step = ""
        s.emit = { print("   \(step)  →  \($0)") }
        s.onUnparsed = { print("   \(step)  →  [to on-device model] \"\($0)\"") }
        var words = args[i + 1].split(separator: " ").map(String.init)
        if args.contains("--wake") {
            guard let m = Wake.find(raw: words.filter { $0 != "--" }) else { print("   (no wake word — ignored)"); return }
            print("   woke at \"\(words[..<m.next].joined(separator: " "))\"\(m.strong ? "" : " (weak: rules only)")")
            words = Array(words[m.next...])
        }
        guard !words.isEmpty else { return }
        // "--" marks a pause: the recognizer commits the words so far and the settle timer fires, as happens
        // when someone stops to think mid-sentence ("quit -- spotify").
        var final: [String] = [], volatile: [String] = []
        for w in words {
            if w == "--" {
                final += volatile; volatile = []
                step = "pause after \"\(final.joined(separator: " "))\""
                s.update(final: final.joined(separator: " "), volatile: "")
                s.settle()
                continue
            }
            volatile.append(w)
            step = "heard \"\((final + volatile).joined(separator: " "))\""
            s.update(final: final.joined(separator: " "), volatile: volatile.joined(separator: " "))
            s.update(final: final.joined(separator: " "), volatile: volatile.joined(separator: " "))   // a second, unchanged partial
        }
        step = "final"
        s.finish(final: (final + volatile).joined(separator: " "))
    }
    exit(0)
}

// `Vox --brain "<utterance>"`: show what the on-device model does with a phrase the rules don't know.
if let i = args.firstIndex(of: "--brain"), i + 1 < args.count {
    _ = MainActor.assumeIsolated {
        Task { @MainActor in
            let brain = Brain()
            var t = Date()
            let cmds = await brain.rewrite(args[i + 1])
            print("rewrite (\(Int(Date().timeIntervalSince(t) * 1000)) ms): \(cmds)")
            if let q = cmds.first(where: { $0.hasPrefix("ask ") }) {
                t = Date()
                let a = await brain.answer(String(q.dropFirst(4)))
                print("answer (\(Int(Date().timeIntervalSince(t) * 1000)) ms): \(a)")
            }
            exit(0)
        }
    }
    RunLoop.main.run()
}

// `Vox --model-status`: whether the on-device language model can run (test.sh skips model cases otherwise).
// "available" only if the model really answers: it can report ready while its safety check fails.
if args.contains("--model-status") {
    Task { @MainActor in
        var status = Brain.status
        if status == "available" {
            do { _ = try await LanguageModelSession().respond(to: "Say OK.") } catch { status = "unavailable: \(error.localizedDescription)" }
        }
        print(status)
        exit(0)
    }
    RunLoop.main.run()
}

// Developer modes that drive the microphone, keystrokes or other apps exist only in `./build.sh --dev` builds.
// In a normal build any process could otherwise borrow Vox's Microphone, Accessibility and Automation
// permissions just by launching it with these arguments (e.g. record and transcribe the room to a file).
#if VOX_DEV
// `Vox --listen-test <seconds> <logfile> [--no-vp]`: listen once and log every transcript update with its
// time, for checking recognition quality and latency. Launch via `open -n` so it has Vox's mic permission.
if let i = args.firstIndex(of: "--listen-test"), i + 2 < args.count, let secs = Double(args[i + 1]) {
    let path = args[i + 2]
    MainActor.assumeIsolated {
        let l = Listener()
        l.voiceProcessing = !args.contains("--no-vp")
        l.preferBuiltInMic = !args.contains("--default-mic")
        if let e = args.firstIndex(of: "--engine"), e + 1 < args.count, let kind = Listener.Engine(rawValue: args[e + 1]) { l.engine = kind }
        l.silenceTimeout = secs; l.initialTimeout = secs
        l.chooseFinal = { best, alts in
            let top = Parser.score(best)
            return alts.map { ($0, Parser.score($0)) }.filter { $0.1 > top + 1 }.max { $0.1 < $1.1 }?.0 ?? best
        }
        let t0 = Date()
        var lines = ["vp=\(l.voiceProcessing) engine=\(l.engine)"]
        func flush() { try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8) }
        l.onText = { f, v in lines.append(String(format: "%5.2fs  final=[%@]  volatile=[%@]", Date().timeIntervalSince(t0), f, v)) }
        var peak: Float = 0
        l.reportsLevel = true
        l.onLevel = { peak = max(peak, $0) }
        l.onEnded = { f in lines.append("peak level: \(peak)"); lines.append("ended: \(f)"); flush(); exit(0) }
        Task { @MainActor in
            do {
                try await l.prepare(contextNames: Parser.vocabulary + AppIndex.shared.contextualNames)
                let t1 = Date()
                try await l.start(continuous: args.contains("--continuous"))
                lines.append(String(format: "%5.2fs  listening (start took %.0f ms)", Date().timeIntervalSince(t0), Date().timeIntervalSince(t1) * 1000))
                lines.append(l.diagnostics)
                if let d = AudioDevices.defaultInput() { lines.append("io buffer after start: \(AudioDevices.bufferFrames(d)) frames") }
                flush()
                try? await Task.sleep(for: .seconds(secs))
                lines.append("peak level: \(peak), mic auth: \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue), \(l.gateStats)")
                flush()
                await l.stop()
            } catch { lines.append("error: \(error)"); flush(); exit(1) }
        }
    }
    RunLoop.main.run()
}

#endif

// `Vox --permissions <logfile>`: Apple Events permission for each app Vox scripts (launch via `open -n`).
if let i = args.firstIndex(of: "--permissions"), i + 1 < args.count {
    let path = args[i + 1]
    Task {
        var lines: [String] = []
        for id in ["com.spotify.client", "com.apple.Music", "com.apple.systemevents", "com.apple.Notes", "com.apple.MobileSMS", "com.apple.finder"] {
            let s = await Script.automation(id, wait: 3)
            lines.append("\(id): \(s.map { "\($0)" } ?? "no answer (a permission question is pending)")")
        }
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        exit(0)
    }
    RunLoop.main.run()
}

#if VOX_DEV
// `Vox --lifecycle-test <logfile>`: start and stop the listener rapidly (overlapping, mid-start) and check it
// never hangs, never ends up half-open, and closes the mic at the end.
if let i = args.firstIndex(of: "--lifecycle-test"), i + 1 < args.count {
    let path = args[i + 1]
    MainActor.assumeIsolated {
        let l = Listener()
        var lines: [String] = []
        var ended = 0
        l.onEnded = { _ in ended += 1 }
        func flush() { try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { lines.append("HUNG"); flush(); exit(1) }
        Task { @MainActor in
            let t0 = Date()
            try? await l.prepare(contextNames: [])
            var failures = 0
            for n in 0..<30 {
                let continuous = n % 2 == 0
                switch n % 3 {
                case 0:   // normal start, then stop
                    do { try await l.start(continuous: continuous) } catch { failures += 1 }
                    try? await Task.sleep(for: .milliseconds(150))
                    await l.stop()
                case 1:   // stop while start is still in progress
                    let s = Task { @MainActor in try? await l.start(continuous: continuous) }
                    try? await Task.sleep(for: .milliseconds(20))
                    await l.stop()
                    await s.value
                    await l.stop()
                default:  // start again before the previous stop finished
                    try? await l.start(continuous: continuous)
                    let stop = Task.immediate { @MainActor in await l.stop() }
                    do { try await l.start(continuous: !continuous) } catch { failures += 1 }
                    await stop.value
                    await l.stop()
                }
                if l.running { lines.append("cycle \(n): still running after stop") }
            }
            lines.append(String(format: "30 cycles in %.1fs, start errors: %d, onEnded calls: %d, running at end: %@",
                                Date().timeIntervalSince(t0), failures, ended, l.running ? "YES" : "no"))
            flush(); exit(0)
        }
    }
    RunLoop.main.run()
}

#endif

// `Vox --song "<misheard title>"`: what the song-title correction makes of it.
if let i = args.firstIndex(of: "--song"), i + 1 < args.count {
    _ = MainActor.assumeIsolated {
        Task { @MainActor in
            let t = Date()
            let fixed = await Brain().correctSong(args[i + 1])
            print("\(args[i + 1]) -> \(fixed)  (\(Int(Date().timeIntervalSince(t) * 1000)) ms)")
            exit(0)
        }
    }
    RunLoop.main.run()
}

#if VOX_DEV
// `Vox --exec "<command>" <logfile>`: run one spoken command through the real parser and executor and log
// every action and outcome. It really executes. Launch via `open -n` so it has Vox's permissions.
if let i = args.firstIndex(of: "--exec"), i + 2 < args.count {
    let path = args[i + 2]
    _ = Executor.busy()
    MainActor.assumeIsolated {
        let brain = Brain()
        let exec = Executor(brain: brain)
        let stream = CommandStream()
        var lines: [String] = []
        var pending = 0
        func flush() { try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8) }
        let t0 = Date()
        exec.onDone = { a, o in
            lines.append(String(format: "%5.2fs  %@  →  %@", Date().timeIntervalSince(t0), a.description, "\(o)"))
            pending -= 1
            flush()
            // Linger so background follow-ups (e.g. making sure a video starts) can finish.
            if pending <= 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(0) } }
        }
        stream.emit = { pending += 1; exec.enqueue($0) }
        stream.onUnparsed = { text in
            lines.append("unparsed: \(text)")
            pending += 1
            Task { @MainActor in
                let cmds = await brain.rewrite(text)
                lines.append("model: \(cmds)")
                pending -= 1
                let s2 = CommandStream()
                s2.emit = { pending += 1; exec.enqueue($0) }
                for c in cmds { s2.runOnce(c) }
                flush()
                if pending <= 0 { exit(0) }
            }
        }
        stream.runOnce(args[i + 1])
        flush()
        if pending == 0 { exit(0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) { lines.append("timeout"); flush(); exit(1) }
    }
    // The real app's event loop: AppleScript sets up the process as an app, after which a bare run loop
    // stops serving the main queue and the command never finishes.
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}

// `Vox --test-spotify "<query>" <logfile>`: run the Spotify player once and log what it saw. Launch it with
// `open -n build/Vox.app --args ...` so it runs with Vox's own Accessibility permission.
if let i = args.firstIndex(of: "--test-spotify"), i + 2 < args.count {
    let logURL = URL(fileURLWithPath: args[i + 2])
    MainActor.assumeIsolated {
        var lines = ["trusted: \(AXIsProcessTrusted())"]
        Task { @MainActor in
            let played = await Spotify.play(args[i + 1]) { lines.append($0) }
            lines.append("played: \(played ?? "nothing found")")
            try? lines.joined(separator: "\n").write(to: logURL, atomically: true, encoding: .utf8)
            exit(0)
        }
    }
    RunLoop.main.run()
}

#else
for flag in ["--snapshots", "--idle-test", "--exec", "--listen-test", "--lifecycle-test", "--test-spotify"] where args.contains(flag) {
    FileHandle.standardError.write(Data("\(flag) is only available in developer builds (./build.sh --dev).\n".utf8))
    exit(64)
}
#endif

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
