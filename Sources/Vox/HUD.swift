import AppKit
import SwiftUI

/// Liquid Glass overlay that drops in under the menu bar. From top to bottom: what was heard (beside an orb that
/// follows your voice), a row for each action (running, done, failed), and the answer.
///
/// It never takes focus (typing keeps going to the app you're dictating into), and it only renders while
/// visible: the panel is ordered out when hidden, so it costs nothing idle.
@MainActor
final class HUD {
    private let model = HUDModel()
    private let panel: NSPanel
    private var hideWork: DispatchWorkItem?
    static let size = NSSize(width: 720, height: 440)

    var onVisibilityChange: (Bool) -> Void = { _ in }

    init() {
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = NSHostingView(rootView: HUDView(model: model))
        host.sizingOptions = []
        panel.contentView = host
    }

    func show(reset: Bool = true) {
        if reset { model.clear() }
        reveal()
    }

    private func reveal() {
        hideWork?.cancel()
        if let screen = NSScreen.main {
            let top = screen.visibleFrame.maxY
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - Self.size.width / 2, y: top - Self.size.height - 4))
        }
        panel.orderFrontRegardless()
        onVisibilityChange(true)
        // Next runloop turn so SwiftUI sees the change and runs the entrance transition.
        DispatchQueue.main.async { self.model.visible = true }
    }

    func text(final: String, volatile: String) {
        // More words after an answer: the orb goes back to listening.
        if model.listening, model.phase == .done, model.final + model.volatile != final + volatile { model.phase = .listening }
        if model.final != final { model.final = final }
        if model.volatile != volatile { model.volatile = volatile }
    }

    func level(_ v: Float) {
        model.level = model.level * 0.55 + CGFloat(v) * 0.45
    }

    func thinking() { model.phase = .thinking }

    /// An action has begun: show it as running until `did` reports how it went.
    func started(_ action: Action) { model.started(action) }

    func did(_ action: Action, _ outcome: Executor.Outcome) {
        guard !HUDModel.quiet(action) else { return }
        model.did(action, outcome)
        // The popup may have closed (or be fading out) while a slow command ran: bring it back as it was, with the result.
        if !model.visible { reveal() }
        if case .asking = outcome { hideWork?.cancel() } else if !model.listening { hide() }
    }

    func note(_ s: String, symbol: String = "questionmark.bubble") {
        model.note(s, symbol: symbol)
        if panel.isVisible, !model.listening { hide(after: 3) }
    }

    /// ENTITY Voice is talking: the orb breathes with the reply instead of following the mic.
    func speaking(_ on: Bool) { model.speaking = on }

    /// Whether the mic is taking a command right now (the HUD stays up while it is).
    func setListening(_ on: Bool) { model.listening = on }

    /// A spoken answer or result: show it and keep the HUD up long enough to read.
    func answer(_ text: String) {
        if !model.visible { show() }
        model.answer = text
        model.hint = nil
        model.phase = .done
        hide()
    }

    func hide(after seconds: Double = 0.9) {
        hideWork?.cancel()
        model.settle()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            model.visible = false
            onVisibilityChange(false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if !self.model.visible { self.panel.orderOut(nil) }
            }
        }
        hideWork = w
        // Long enough to read the answer, or to see how a step that is still running turns out.
        let reading = model.answer.map { max(3.5, min(14, Double($0.count) / 15)) } ?? 0
        let busy: Double = model.phase == .thinking ? 8 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + max(seconds, reading, busy), execute: w)
    }
}

/// One action in the popup.
struct Step: Identifiable {
    enum State { case running, done, asking, stopped, failed, offline }
    let id = UUID()
    let text: String
    let symbol: String
    var icon: NSImage?
    var state = State.running
    /// The action whose result this step is waiting for ("Yes" once a question has been answered).
    var action = ""

    var failed: Bool { state == .failed || state == .offline }
}

@MainActor @Observable
final class HUDModel {
    enum Phase { case listening, thinking, done }
    var visible = false
    var phase: Phase = .listening
    var final = ""
    var volatile = ""
    var answer: String?
    var hint: String?
    var listening = false
    var speaking = false
    var steps: [Step] = []
    var level: CGFloat = 0

    func clear() {
        final = ""; volatile = ""; answer = nil; hint = nil
        steps = []
        phase = .listening
        level = 0
    }

    /// Dictation shows up in the app being typed into, and "stop listening" in the popup closing.
    static func quiet(_ action: Action) -> Bool {
        switch action { case .type, .backspace, .beginDictation, .stopListening: return true; default: return false }
    }

    func started(_ action: Action) {
        guard !Self.quiet(action) else { return }
        switch action {
        case .confirm, .send:
            // The answer to a question carries on the step that asked it.
            if let i = steps.lastIndex(where: { $0.state == .asking }) {
                steps[i].state = .running
                steps[i].action = action.description
                return
            }
        default: break
        }
        var icon: NSImage?
        if case .openApp(let app) = action { icon = NSWorkspace.shared.icon(forFile: app.url.path) }
        add(Step(text: action.description, symbol: action.symbol, icon: icon, action: action.description))
    }

    func did(_ action: Action, _ outcome: Executor.Outcome) {
        // Not there when the popup was cleared for a new command while this one ran.
        if !steps.contains(where: { $0.state == .running && $0.action == action.description }) { started(action) }
        guard let i = steps.firstIndex(where: { $0.state == .running && $0.action == action.description }) else { return }
        switch outcome {
        case .done:
            steps[i].state = .done
            phase = listening ? .listening : .done
        case .info(let text):
            steps[i].state = .done
            say(text)
        case .failed(let text):
            steps[i].state = text == Executor.offlineText ? .offline : .failed
            say(text)
        case .asking(let q):
            steps[i].state = .asking
            answer = q
            hint = "Say “yes” or “no”"
            phase = .listening
        }
        if case .confirm(false) = action { steps[i].state = .stopped }
    }

    /// Something to know that isn't an action's result ("Didn't catch …", "Microphone access is off").
    func note(_ s: String, symbol: String) {
        add(Step(text: s, symbol: symbol, state: .failed))
        phase = listening ? .listening : .done
    }

    /// Nothing more to hear: the orb turns into the result, or keeps moving while a step is still running.
    func settle() {
        if steps.contains(where: { $0.state == .running }) { phase = .thinking }
        else if !steps.isEmpty, phase != .thinking { phase = .done }
    }

    private func say(_ text: String) {
        answer = text
        hint = nil
        phase = .done
    }

    private func add(_ step: Step) {
        steps.append(step)
        if steps.count > 4 { steps.removeFirst() }
    }

    /// The end of what was heard, cut between words, so two lines always hold it and the newest words show.
    static func tail(_ s: String, limit: Int = 88) -> String {
        guard s.count > limit else { return s }
        let end = s.suffix(limit)
        return "… " + (end.firstIndex(of: " ").map { end[end.index(after: $0)...] } ?? end)
    }
}

struct HUDView: View {
    let model: HUDModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack {
            if model.visible {
                HUDCard(model: model)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .scale(scale: 0.6, anchor: .top).combined(with: .opacity).combined(with: .offset(y: -18)),
                        removal: .scale(scale: 0.85, anchor: .top).combined(with: .opacity).combined(with: .offset(y: -10))))
            }
            Spacer(minLength: 0)
        }
        .frame(width: HUD.size.width, height: HUD.size.height, alignment: .top)
        .animation(.spring(response: 0.45, dampingFraction: 0.72), value: model.visible)
    }
}

private struct HUDCard: View {
    let model: HUDModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                HUDOrb(model: model)
                // Two lines tall from the start, so the popup keeps its size while words come in.
                HeardText(model: model).frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .leading)
            }
            if !model.steps.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.steps) { step in StepRow(step: step).transition(.opacity) }
                }
                .padding(.vertical, 4)
                .background(Wash(), in: .rect(cornerRadius: 14))
            }
            if let answer = model.answer {
                AnswerText(answer: answer, hint: model.hint).transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: 560, alignment: .leading)
        .modifier(PopupGlass())
        .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
        .padding(.top, 6)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: model.steps.count)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: model.answer)
    }
}

/// Reads the mic level by itself, so ten level updates a second redraw only the orb.
private struct HUDOrb: View {
    let model: HUDModel

    var body: some View {
        Group {
            if model.speaking { LiveOrb(level: 0, mode: .speaking).transition(.scale.combined(with: .opacity)) }
            else if model.phase == .done { ResultBadge(state: model.steps.last?.state ?? .done) }
            else { LiveOrb(level: model.level, mode: model.phase == .thinking ? .thinking : .listening).transition(.scale.combined(with: .opacity)) }
        }
        .frame(width: 42, height: 42)
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: model.speaking)
        .animation(.spring(response: 0.4, dampingFraction: 0.6), value: model.phase == .done)
        .accessibilityLabel(model.speaking ? "Speaking" : model.phase == .thinking ? "Working" : model.phase == .done ? "Finished" : "Listening")
    }
}

private struct HeardText: View {
    let model: HUDModel

    var body: some View {
        let volatile = HUDModel.tail(model.volatile)
        let final = volatile.count >= 88 ? "" : HUDModel.tail(model.final, limit: 88 - volatile.count)
        let heard = (final + " " + volatile).trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 2) {
            if heard.isEmpty {
                Text(title)
                if model.phase == .listening, model.answer == nil {
                    Text("Try “open Safari” or “set a timer for 10 minutes”")
                        .font(.system(size: 13, design: .rounded)).foregroundStyle(Color.quiet)
                }
            } else {
                Text("\(Text(final)) \(Text(volatile).foregroundStyle(.primary.opacity(0.6)))")
            }
        }
        // Once there is an answer it leads, and what was heard steps back.
        .font(.system(size: model.answer == nil || heard.isEmpty ? 17 : 14.5, weight: .semibold, design: .rounded))
        .foregroundStyle(.primary.opacity(model.answer == nil ? 1 : 0.72))
        .lineLimit(2)
        .contentTransition(.interpolate)
        .animation(.smooth(duration: 0.18), value: heard)
    }

    private var title: String {
        switch model.phase {
        case .listening: return "Listening…"
        case .thinking: return "Thinking…"
        case .done: return model.steps.last?.failed == true ? "Not listening" : "ENTITY Voice"
        }
    }
}

private struct StepRow: View {
    let step: Step

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon = step.icon { Image(nsImage: icon).resizable() }
                else { Image(systemName: step.symbol).font(.system(size: 12, weight: .semibold)) }
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
            Text(step.text).font(.system(size: 13, weight: .medium, design: .rounded))
                // A problem is read to its end ("Didn't understand: …"); an action is named in one line.
                .lineLimit(step.failed ? 2 : 1).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Group {
                switch step.state {
                case .running: ProgressView().controlSize(.mini).accessibilityLabel("Running")
                case .done: Image(systemName: "checkmark").foregroundStyle(Color.good).accessibilityLabel("Done")
                case .asking: Image(systemName: "questionmark").accessibilityLabel("Waiting for your answer")
                case .stopped: Image(systemName: "xmark").accessibilityLabel("Cancelled")
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.attention).accessibilityLabel("Needs attention")
                case .offline: Image(systemName: "wifi.slash").foregroundStyle(Color.attention).accessibilityLabel("Offline")
                }
            }
            .font(.system(size: 12, weight: .bold))
            .frame(width: 18, height: 18)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .frame(minHeight: 26)
        .accessibilityElement(children: .combine)
    }
}

private struct AnswerText: View {
    let answer: String
    let hint: String?

    var body: some View {
        // A short answer is the headline; a long one is something to read.
        let short = answer.count <= 110
        VStack(alignment: .leading, spacing: 8) {
            Text(answer)
                .font(.system(size: short ? 17 : 14, weight: short ? .semibold : .regular, design: .rounded))
                .lineSpacing(short ? 0 : 1.5)
                .lineLimit(9)
                .fixedSize(horizontal: false, vertical: true)
            if let hint {
                Label(hint, systemImage: "mic.fill")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Wash(), in: .capsule)
            }
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
    }
}

/// The fill of a group on the popup. Plain black or white: glass thins `.primary` out until the group can't be seen.
private struct Wash: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        (environment.colorScheme == .dark ? Color.white : .black).opacity(0.08)
    }
}

/// Liquid Glass with a wash of the window colour under the text, so it stays readable over any wallpaper.
private struct PopupGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(.background, in: shape).overlay(shape.stroke(.primary.opacity(0.2)))
        } else {
            content.glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.5)), in: shape)
        }
    }
}

/// What the orb turns into when a command is over.
private struct ResultBadge: View {
    let state: Step.State

    var body: some View {
        let (symbol, colors): (String, [Color]) = switch state {
            case .failed, .offline: ("exclamationmark.circle.fill", [.orange, .red])
            case .asking: ("questionmark.circle.fill", [.blue, .indigo])
            case .stopped: ("xmark.circle.fill", [.gray, .secondary])
            case .running, .done: ("checkmark.circle.fill", [.green, .mint])
        }
        Image(systemName: symbol)
            .font(.system(size: 34, weight: .semibold))
            .foregroundStyle(.white, LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            .transition(.scale(scale: 0.3).combined(with: .opacity))
    }
}

/// The orb, two counter-rotating aurora gradients that swell with your voice, drawn by Core Animation: the
/// gradients spin inside the window server, so Vox itself does no work per frame (redrawing them cost ~5% CPU).
/// Only the voice level changes from here, at the mic's 10 updates a second.
private struct LiveOrb: NSViewRepresentable {
    let level: CGFloat
    let mode: OrbLayerView.Mode

    func makeNSView(context: Context) -> OrbLayerView { OrbLayerView() }
    func updateNSView(_ v: OrbLayerView, context: Context) { v.update(level: level, mode: mode) }
}

final class OrbLayerView: NSView {
    enum Mode { case listening, thinking, speaking }
    private let outer = CAGradientLayer(), inner = CAGradientLayer(), core = CAGradientLayer()
    private var mode: Mode?

    private static let colors: [CGColor] = [
        NSColor(red: 0.25, green: 0.85, blue: 1.0, alpha: 1), NSColor(red: 0.35, green: 0.35, blue: 1.0, alpha: 1),
        NSColor(red: 0.78, green: 0.3, blue: 1.0, alpha: 1), NSColor(red: 1.0, green: 0.35, blue: 0.62, alpha: 1),
        NSColor(red: 1.0, green: 0.62, blue: 0.3, alpha: 1), NSColor(red: 0.25, green: 0.85, blue: 1.0, alpha: 1),
    ].map(\.cgColor)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Edge softness matches the old blurs: 7 pt on the outer ring, 2.5 pt on the inner one (42 pt orb).
        for (l, colors, solid) in [(outer, Self.colors, 0.6), (inner, Self.colors.reversed(), 0.85)] {
            l.type = .conic
            l.colors = colors
            l.startPoint = CGPoint(x: 0.5, y: 0.5)
            l.endPoint = CGPoint(x: 0.5, y: 0)
            l.mask = Self.softDisc(solidTo: solid)
            layer?.addSublayer(l)
        }
        outer.opacity = 0.9
        core.type = .radial
        core.colors = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        core.startPoint = CGPoint(x: 0.5, y: 0.5)
        core.endPoint = CGPoint(x: 0.79, y: 0.79)      // 12 pt glow on a 42 pt orb, as before
        layer?.addSublayer(core)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A disc that fades out at the rim, standing in for a blur (which would need an offscreen pass).
    /// (A radial gradient's end point sets its radius: (1, 1) reaches the edge of the inscribed circle.)
    private static func softDisc(solidTo: Double) -> CAGradientLayer {
        let m = CAGradientLayer()
        m.type = .radial
        m.colors = [NSColor.white.cgColor, NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        m.locations = [0, NSNumber(value: solidTo), 1]
        m.startPoint = CGPoint(x: 0.5, y: 0.5)
        m.endPoint = CGPoint(x: 1, y: 1)
        return m
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in [outer, inner, core] {
            l.bounds = bounds
            l.position = CGPoint(x: bounds.midX, y: bounds.midY)
            l.mask?.frame = bounds
        }
        CATransaction.commit()
    }

    func update(level: CGFloat, mode: Mode) {
        if self.mode != mode {
            self.mode = mode
            // Reduce Motion: a still orb that only swells with the voice.
            let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            // 80°/s and -130°/s while listening, 2.4x faster while thinking, slower and breathing while speaking.
            let k = mode == .thinking ? 2.4 : mode == .speaking ? 0.6 : 1
            for (l, degreesPerSecond) in [(outer, 80.0), (inner, -130.0)] {
                l.removeAnimation(forKey: "spin")
                guard !still else { continue }
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.byValue = degreesPerSecond > 0 ? Double.pi * 2 : -Double.pi * 2
                spin.duration = 360 / abs(degreesPerSecond) / k
                spin.repeatCount = .infinity
                l.add(spin, forKey: "spin")
            }
            for (l, from, to, duration) in [(core, 0.6, 1.3, 0.42), (outer, 0.8, 1.02, 0.84)] {
                l.removeAnimation(forKey: "breathe")
                guard mode == .speaking, !still else { continue }
                let breathe = CABasicAnimation(keyPath: "transform.scale")
                breathe.fromValue = from
                breathe.toValue = to
                breathe.duration = duration
                breathe.autoreverses = true
                breathe.repeatCount = .infinity
                breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                l.add(breathe, forKey: "breathe")
            }
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.1)
        outer.setValue(0.82 + level * 0.45, forKeyPath: "transform.scale")
        inner.setValue(0.62 + level * 0.3, forKeyPath: "transform.scale")
        core.setValue(0.7 + level * 0.8, forKeyPath: "transform.scale")
        CATransaction.commit()
    }
}
