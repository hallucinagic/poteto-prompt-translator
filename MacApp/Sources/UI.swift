import SwiftUI
import AppKit
import Combine

@MainActor
final class AppState: ObservableObject {
    let corpus: CorpusStore
    let engine: LocalRuleEngine
    @Published var input: String = ""
    @Published var result: TranslateResult?
    @Published var engineMode: EngineMode = .local
    @Published var llmKind: LLMProviderKind = .anthropic
    @Published var isBusy = false
    @Published var notice: String = ""
    @Published var showSettings = false
    @Published var showOnboarding = false
    @Published var isAlwaysOnTop = UserDefaults.standard.bool(forKey: "poteto.alwaysOnTop") {
        didSet { UserDefaults.standard.set(isAlwaysOnTop, forKey: "poteto.alwaysOnTop") }
    }
    /// Collapse the input box on outside clicks; persisted in UserDefaults.
    @Published var hideOnOutsideClick: Bool = UserDefaults.standard.object(forKey: "poteto.hideOnOutsideClick") as? Bool ?? true {
        didSet { UserDefaults.standard.set(hideOnOutsideClick, forKey: "poteto.hideOnOutsideClick") }
    }
    /// Non-persisted: briefly suppress outside-click collapse after "Try Another" to avoid async-height races.
    var suppressOutsideClickUntil: Date = Date()
    @Published var voice = VoiceInput()

    // Progressive UI state (three states plus collapse/expand and context menu)
    /// Stop recording automatically when the input box collapses.
    @Published var isCollapsed = false {
        didSet { if isCollapsed { stopVoiceIfRecording() } }
    }
    @Published var isClosed = false
    @Published var isRefOpen = false
    @Published var isMenuOpen = false
    @Published var copyDone = false
    @Published var warnMessage = ""
    @Published var flashExpression: PotatoExpression?
    /// "Try Another" select-all is driven by a monotonic token rather than a one-shot notification.
    @Published var selectAllToken = 0
    private var flashTimer: Timer?
    private var warnTimer: Timer?
    private var voiceLastTranscript = ""
    /// Temporary tail of the current dictation segment: may be revised by the system, never touches earlier text.
    private var voicePendingPartial = ""
    /// Trailing comma added on a speaking pause; removed before submission so it never enters the prompt.
    private var voiceTrailingCommaAdded = false

    var expression: PotatoExpression {
        if isMenuOpen { return .angry }
        if isRefOpen { return .surprised }
        if isCollapsed { return .neutral }
        return flashExpression ?? .happy
    }

    func flash(_ expr: PotatoExpression, _ seconds: Double) {
        flashTimer?.invalidate()
        flashExpression = expr
        flashTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.flashExpression = nil }
        }
    }

    func noteTyping() {
        warnMessage = ""
        flash(.neutral, 1.4)
    }

    func warn(_ message: String) {
        warnMessage = message
        flash(.confused, 2.2)
        warnTimer?.invalidate()
        warnTimer = Timer.scheduledTimer(withTimeInterval: 2.2, repeats: false) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.warnMessage = "" }
        }
    }

    func shouldIgnoreOutsideClick(at date: Date = Date()) -> Bool {
        date < suppressOutsideClickUntil || !hideOnOutsideClick
    }

    func stopVoiceIfRecording(reason: VoiceInput.StopReason = .hide) {
        if voice.isRecording { voice.stop(reason: reason) }
    }

    func backToInput() {
        suppressOutsideClickUntil = Date().addingTimeInterval(0.25)
        if isCollapsed { isCollapsed = false }
        result = nil
        notice = ""
        warnMessage = ""
        isRefOpen = false
        copyDone = false
        selectAllToken += 1
        flash(.happy, 0.8)
        NotificationCenter.default.post(name: .potetoSelectAllInput, object: nil)
    }

    /// Clears the input and residual voice transcript without changing collapse/result/popover state.
    func clearInput() {
        stopVoiceIfRecording()
        voiceLastTranscript = ""
        voicePendingPartial = ""
        voiceTrailingCommaAdded = false
        input = ""
        notice = ""
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .potetoFocusInput, object: nil)
        }
    }

    func resetAll() {
        stopVoiceIfRecording()
        voiceLastTranscript = ""
        voicePendingPartial = ""
        voiceTrailingCommaAdded = false
        input = ""
        result = nil
        notice = ""
        warnMessage = ""
        isRefOpen = false
        isCollapsed = false
        isClosed = false
        copyDone = false
        flash(.happy, 1.2)
    }

    func restore() {
        isClosed = false
        isCollapsed = false
    }

    init(corpus: CorpusStore, engine: LocalRuleEngine) {
        self.corpus = corpus
        self.engine = engine
        CitationVerifier.configure(corpus: corpus)
        let seen = UserDefaults.standard.bool(forKey: "poteto.onboarding.seen")
        self.showOnboarding = !seen
    }

    func translate() {
        // Return stops recording and folds in the unconfirmed tail so no trailing audio is lost.
        stopVoiceIfRecording(reason: .submit)
        stripVoiceTrailingComma()
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { warn("Type a plain-language request first, or dictate it using the microphone"); return }
        notice = ""
        warnMessage = ""
        copyDone = false
        isRefOpen = false
        let local = PerfBridge.measure("translate", detail: "local_rules") { engine.translate(text) }
        result = local
        flash(.surprised, 0.95)
        if engineMode == .llm {
            Task { await refine(local: local) }
        }
    }

    func refine(local: TranslateResult) async {
        isBusy = true
        defer { isBusy = false }
        let provider = LLMProvider(kind: llmKind)
        let entries = corpus.search(query: local.input, limit: 8).map { $0.0 }
        let whitelist = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        do {
            let llm = try await provider.refine(input: local.input, localResult: local, whitelist: entries)
            let verified = CitationVerifier.verify(output: llm.output, whitelist: whitelist) { self.engine.makeCitation($0) }
            if verified.allRejected {
                result = TranslateResult(
                    input: local.input, output: local.output,
                    primaryStrategy: local.primaryStrategy, primaryRuleId: local.primaryRuleId,
                    score: local.score, secondaryStrategy: local.secondaryStrategy,
                    citations: local.citations, noRealHit: local.noRealHit,
                    engineUsed: "Local Quick Rewrite (refinement citations rejected; reverted to local)",
                    latencyMs: local.latencyMs, warning: "Refinement citations did not pass whitelist verification, so the local quick rewrite was kept",
                    rejectReasons: verified.rejectReasons
                )
                notice = "Using Local Quick Rewrite. You can retry refinement, keep the quick rewrite, or change your API key in Settings."
                return
            }
            let cits = verified.citations.isEmpty ? local.citations : verified.citations
            result = TranslateResult(
                input: local.input, output: verified.body,
                primaryStrategy: local.primaryStrategy, primaryRuleId: local.primaryRuleId,
                score: local.score, secondaryStrategy: local.secondaryStrategy,
                citations: cits, noRealHit: cits.isEmpty,
                engineUsed: "LLM Refinement · \(llmKind.rawValue)",
                latencyMs: Int(Date().timeIntervalSince(localResultStartDate) * 1000),
                warning: nil, rejectReasons: verified.rejectReasons
            )
            notice = ""
        } catch {
            result = TranslateResult(
                input: local.input, output: local.output,
                primaryStrategy: local.primaryStrategy, primaryRuleId: local.primaryRuleId,
                score: local.score, secondaryStrategy: local.secondaryStrategy,
                citations: local.citations, noRealHit: local.noRealHit,
                engineUsed: "Local Quick Rewrite (refinement unavailable; reverted to local)",
                latencyMs: local.latencyMs, warning: error.localizedDescription,
                rejectReasons: []
            )
            notice = "\(error.localizedDescription): retry refinement / keep quick rewrite / change the Key in Settings"
        }
    }

    private var localResultStartDate = Date()
    func refineCurrent() {
        guard let r = result else { return }
        localResultStartDate = Date()
        Task { await refine(local: r) }
    }

    func copyResult() {
        guard let r = result else { return }
        let start = Date()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(r.output, forType: .string)
        PerfBridge.emit("copy", elapsedMs: Date().timeIntervalSince(start), detail: "NSPasteboard")
        notice = ""
        copyDone = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in self?.copyDone = false }
    }

    /// Trailing comma added when a speaking pause finalizes a segment; removed before submission.
    nonisolated static let voicePauseCommaMark = ", "

    /// Joiner between typed text and a dictation segment; no extra space after a pause comma.
    nonisolated static func voiceAppendJoiner(for text: String) -> String {
        if text.isEmpty || text.hasSuffix(" ") || text.hasSuffix("\n")
            || text.hasSuffix(voicePauseCommaMark) || text.hasSuffix(",") { return "" }
        return " "
    }

    /// Pause-finalized segments get ", " unless the recognizer already ended with punctuation.
    nonisolated static func voicePauseComma(for text: String) -> String {
        guard let last = text.last else { return "" }
        if ",.!?;:".contains(last) { return "" }
        return voicePauseCommaMark
    }

    /// Replace only the temporary tail of the current segment; earlier typed text and segments stay intact.
    nonisolated static func voiceTextByReplacingPending(_ candidate: String, in current: String, pending: String) -> String {
        var base = current
        if !pending.isEmpty, base.hasSuffix(pending) {
            base.removeLast(pending.count)
        }
        let t = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return base }
        return base + voiceAppendJoiner(for: base) + t
    }

    /// Compatible incremental merge helper for legacy selftest expectations.
    nonisolated static func mergeVoiceTranscript(_ transcript: String, into current: String, previous: String) -> String {
        let t = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return current }
        let prev = previous.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prev.isEmpty, let range = current.range(of: prev, options: .backwards) {
            var merged = current
            merged.replaceSubrange(range, with: t)
            return merged
        }
        return current.isEmpty ? t : current + t
    }

    private func stripVoicePending() {
        guard !voicePendingPartial.isEmpty, input.hasSuffix(voicePendingPartial) else {
            voicePendingPartial = ""
            return
        }
        input.removeLast(voicePendingPartial.count)
        voicePendingPartial = ""
    }

    func showVoicePartial(_ text: String) {
        stripVoicePending()
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        voicePendingPartial = Self.voiceAppendJoiner(for: input) + t
        input += voicePendingPartial
        NotificationCenter.default.post(name: .potetoVoiceCaretToEnd, object: nil)
    }

    func commitVoiceFinal(_ text: String, reason: VoiceInput.StopReason) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        stripVoicePending()
        guard !t.isEmpty else { return }
        input += Self.voiceAppendJoiner(for: input) + t
        if reason == .pause {
            let comma = Self.voicePauseComma(for: input)
            if !comma.isEmpty {
                input += comma
                voiceTrailingCommaAdded = true
            } else {
                voiceTrailingCommaAdded = false
            }
        } else {
            voiceTrailingCommaAdded = false
        }
        NotificationCenter.default.post(name: .potetoVoiceCaretToEnd, object: nil)
    }

    /// Removes the automatic pause comma before submission so it does not enter the original prompt.
    func stripVoiceTrailingComma() {
        guard voiceTrailingCommaAdded, input.hasSuffix(Self.voicePauseCommaMark) else {
            voiceTrailingCommaAdded = false
            return
        }
        input.removeLast(Self.voicePauseCommaMark.count)
        voiceTrailingCommaAdded = false
    }

    func toggleVoice() {
        if voice.isRecording {
            // Manual stop only ends capture without adding a pause comma; existing text is kept.
            voice.stop(reason: .manual)
            voicePendingPartial = ""
            voiceLastTranscript = ""
            notice = ""
            return
        }
        Task {
            let ok = await voice.requestPermission()
            if !ok {
                notice = VoiceInput.VoiceError.permissionDenied("Microphone or Speech Recognition").localizedDescription
                return
            }
            voiceLastTranscript = ""
            do {
                try voice.start(
                    baseText: input,
                    onPartial: { [weak self] text in
                        self?.showVoicePartial(text)
                    },
                    onFinal: { [weak self] text, reason in
                        self?.commitVoiceFinal(text, reason: reason)
                    }
                )
            } catch {
                notice = error.localizedDescription
            }
        }
    }
}

struct FloatingPanelView: View {
    @ObservedObject var state: AppState
    @ObservedObject var layout: PanelLayout
    @Environment(\.openURL) private var openURL

    var body: some View {
        // Settings lives in its own centered, non-modal NSWindow rather than a modal sheet.
        ProgressivePanelView(state: state, layout: layout, openURL: openURL)
    }
}

/// Centered, non-modal settings window: the floating panel and menu bar stay usable while it is open.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let state: AppState
    private var cancellable: AnyCancellable?

    init(state: AppState) {
        self.state = state
        super.init()
        cancellable = state.$showSettings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] show in
                if show { self?.show() } else { self?.orderOut() }
            }
    }

    private func show() {
        if let w = window, w.isVisible {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hosting = NSHostingView(rootView: SettingsView(
            state: state,
            onClose: { [weak self] in self?.state.showSettings = false }
        ))
        let size = hosting.fittingSize
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "Settings"
        w.level = .normal
        w.delegate = self
        w.isReleasedWhenClosed = false
        w.contentView = hosting
        let frame = NSRect(x: round((NSScreen.main?.visibleFrame.midX ?? 0) - size.width / 2),
                           y: round((NSScreen.main?.visibleFrame.midY ?? 0) - size.height / 2),
                           width: size.width, height: size.height)
        w.setFrame(frame, display: true)
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if CommandLine.arguments.contains("--preview-settings") {
            let vis = NSScreen.main?.visibleFrame ?? .zero
            try? "window=\(frame) visible=\(vis) center=(\(frame.midX),\(frame.midY)) visibleCenter=(\(vis.midX),\(vis.midY))\n"
                .write(toFile: "/tmp/poteto-settings-frame.txt", atomically: true, encoding: .utf8)
        }
    }

    private func orderOut() {
        window?.orderOut(nil)
    }

    func windowWillClose(_ notification: Notification) {
        state.showSettings = false
    }
}

struct SettingsView: View {
    static let privacyLines: [String] = [
        "Local attribution: methodology credited to Lauren Tan (@poteto), with 302 entries curated locally; no account, no telemetry, zero outbound traffic.",
        "Unofficial tool: an unofficial learning tool, not authorized, affiliated with, or endorsed by the creator."
    ]

    @ObservedObject var state: AppState
    let onClose: () -> Void
    @State private var apiKey = ""
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings").font(.title2.weight(.semibold))
            GroupBox("LLM Refinement (Optional · Key stays in local Keychain only)") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Provider", selection: $state.llmKind) {
                        ForEach(LLMProviderKind.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    SecureField("Your API Key", text: $apiKey)
                    HStack {
                        Button("Save to Keychain") {
                            status = KeychainStore.set(apiKey, for: state.llmKind) ? "Saved to Keychain" : "Save failed"
                            apiKey = ""
                        }
                        Button("Delete Key") {
                            status = KeychainStore.delete(for: state.llmKind) ? "Deleted" : "No key stored"
                        }
                        if KeychainStore.get(for: state.llmKind) != nil {
                            Text("API key configured").font(.caption).foregroundColor(.green)
                        }
                    }
                    Text("Connects directly to your provider with no relay server. Your key is never saved to files, logs, or history.")
                        .font(.caption2).foregroundColor(.secondary)
                    if !status.isEmpty { Text(status).font(.caption).foregroundColor(.accentColor) }
                }.padding(8)
            }
            GroupBox("Window") {
                Toggle("Always on top (keep the panel above other windows)", isOn: $state.isAlwaysOnTop)
                    .padding(8)
            }
            GroupBox("Speech Recognition") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Prefer on-device recognition (audio is never saved)", isOn: $state.voice.onDeviceOnly)
                    Text("English (en-US) by default. When on-device English assets are unavailable, recognition automatically falls back to Apple cloud; microphone audio stays in memory only.")
                        .font(.caption2).foregroundColor(.secondary)
                }.padding(8)
            }
            GroupBox("Privacy & Attribution") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Self.privacyLines, id: \.self) { line in
                        Text(line).font(.caption).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(8)
            }
            HStack {
                Spacer()
                Button("Done", action: onClose).buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 520)
    }
}

struct PermissionOnboarding: View {
    let onDismiss: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("First Use").font(.headline)
            Text("The global hotkey defaults to Option+Space and needs no Accessibility permission. Voice input requires microphone and speech recognition authorization; audio is processed in memory only and never written to disk. Every methodology entry links to a first-hand source. This is an unofficial learning tool.")
                .font(.caption).foregroundColor(.secondary)
            Button("Got it", action: onDismiss).buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.08))
        .cornerRadius(8)
    }
}
