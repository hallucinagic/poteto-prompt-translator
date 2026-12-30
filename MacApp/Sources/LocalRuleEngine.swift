import Foundation

// MARK: - Local English rewrite engine
// Offline, deterministic, zero-cost prompt enhancement. Every input produces English output:
// intent scoring -> theme-bucketed coherent paragraphs -> theme-gated real methodology actions ->
// guardrails -> verifiable citations from the bundled 302 English entries.

final class LocalRuleEngine {
    let bundle: RulesBundle
    let corpus: CorpusStore
    private let specificity: [String: Int] = ["S5": 5, "S4": 4, "S3": 3, "S2": 2, "S1": 1]

    init(bundle: RulesBundle, corpus: CorpusStore) {
        self.bundle = bundle
        self.corpus = corpus
    }

    static func load(url: URL, corpus: CorpusStore) throws -> LocalRuleEngine {
        var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        if var scoring = obj["scoring_config"] as? [String: Any],
           var domain = scoring["domain_bonus"] as? [String: Any] {
            domain.removeValue(forKey: "cap")
            scoring["domain_bonus"] = domain
            obj["scoring_config"] = scoring
        }
        let data = try JSONSerialization.data(withJSONObject: obj)
        let bundle = try JSONDecoder().decode(RulesBundle.self, from: data)
        return LocalRuleEngine(bundle: bundle, corpus: corpus)
    }

    struct Selection {
        let rule: LocalRule
        let score: Double
        let secondary: LocalRule?
        let secondaryScore: Double?
    }

    enum Theme: String {
        case visual, interaction, result, promptQuality, fault, general
    }

    private struct MethodologyAction {
        let ids: [String]
        let keys: [String]
        let allowedThemes: [Theme]
        let instruction: String
    }

    // 17 real-entry -> English action mappings, gated by paragraph theme to avoid cross-topic blending.
    private let methodologyActions: [MethodologyAction] = [
        MethodologyAction(
            ids: ["pstack:principle:experience-first"],
            keys: ["experience-first", "experience first"],
            allowedThemes: [.visual, .interaction],
            instruction: "Review readability against real desktop content at the actual size, judging by what the user notices first and what the next action is rather than only checking whether a parameter changed"),
        MethodologyAction(
            ids: ["pstack:principle:prove-it-works"],
            keys: ["prove-it-works", "prove it works"],
            allowedThemes: [.visual, .interaction],
            instruction: "Check readability and alignment against real desktop content at the actual size, and confirm the result with a verifiable screenshot"),
        MethodologyAction(
            ids: ["pstack:principle:prove-it-works"],
            keys: ["prove-it-works", "prove it works"],
            allowedThemes: [.result, .general],
            instruction: "Prove the result with verifiable records from a real scenario, checking that every requested item is fully addressed and that the actual behavior matches the stated requirement"),
        MethodologyAction(
            ids: ["pstack:principle:minimize-reader-load"],
            keys: ["minimize-reader-load", "minimize reader load"],
            allowedThemes: [.visual, .interaction],
            instruction: "Cut visual noise and reading load so the prompt never distracts from the current content or what the user looks at first"),
        MethodologyAction(
            ids: ["pstack:principle:minimize-reader-load"],
            keys: ["minimize-reader-load", "minimize reader load"],
            allowedThemes: [.promptQuality],
            instruction: "Cut filler words so the instruction stays concise and actionable"),
        MethodologyAction(
            ids: ["pstack:principle:outcome-oriented-execution", "pstack:principle:encode-lessons-in-structure"],
            keys: ["outcome-oriented-execution", "outcome-oriented execution", "encode-lessons-in-structure", "encode lessons"],
            allowedThemes: [.visual],
            instruction: "State the goal as a verifiable outcome and give the shortest path to validate it"),
        MethodologyAction(
            ids: ["pstack:principle:test-behavior-not-implementation"],
            keys: ["test-behavior-not-implementation", "test behavior"],
            allowedThemes: [.interaction],
            instruction: "Use observable hover, expand, dismiss, and alignment behavior as the acceptance criteria rather than checking parameters alone"),
        MethodologyAction(
            ids: ["pstack:principle:test-behavior-not-implementation"],
            keys: ["test-behavior-not-implementation", "test behavior"],
            allowedThemes: [.fault],
            instruction: "Use observable behavior, not internal implementation, as the acceptance criteria, and prove it with real-scenario records"),
        MethodologyAction(
            ids: ["poteto/distilled:reference:harness-and-management"],
            keys: ["harness-and-management", "close the loop"],
            allowedThemes: [.result],
            instruction: "Define the deliverable for each requirement, then close the loop by confirming every item has a concrete place in the result with real-scenario records"),
        MethodologyAction(
            ids: ["poteto/distilled:reference:prompt-patterns", "poteto/distilled:reference:x-voice-playbook"],
            keys: ["prompt-patterns", "x-voice-playbook"],
            allowedThemes: [.result],
            instruction: "State the deliverable in one sentence, then check every requirement against an explicit checklist so nothing is missed"),
        MethodologyAction(
            ids: ["pstack:skill:in-your-own-words", "poteto.fyi:prompt:the-catch-up-prompt-after-running-16-projects-in-parallel"],
            keys: ["in-your-own-words", "in your own words", "the-catch-up-prompt"],
            allowedThemes: [.promptQuality],
            instruction: "Restate the real intent, target object, and deliverable in one sentence to confirm there is no ambiguity before you start"),
        MethodologyAction(
            ids: ["pstack:skill:sharpen", "pstack:skill:reframe", "poteto.fyi:prompt:reframe-when-you-know-what-you-want-but-cant-say-it"],
            keys: ["pstack:skill:sharpen", "pstack:skill:reframe", "reframe-when-you-know"],
            allowedThemes: [.promptQuality],
            instruction: "Turn vague experience judgments into observable, measurable criteria, cut filler words, and check one original requirement against the output to show it has a concrete landing point"),
        MethodologyAction(
            ids: ["pstack:principle:subtract-before-you-add"],
            keys: ["subtract-before-you-add", "subtract before you add"],
            allowedThemes: [.promptQuality],
            instruction: "Before adding anything new, inspect and remove redundant, duplicated, or placeholder parts"),
        MethodologyAction(
            ids: ["pstack:principle:subtract-before-you-add"],
            keys: ["subtract-before-you-add", "subtract before you add"],
            allowedThemes: [.visual],
            instruction: "First strip away redundant decoration that hurts readability, then fine-tune presentation details such as opacity"),
        MethodologyAction(
            ids: ["pstack:principle:encode-lessons-in-structure", "poteto.fyi:prompt:quick-fixes-considered-harmful"],
            keys: ["encode-lessons-in-structure", "quick-fixes-considered-harmful"],
            allowedThemes: [.promptQuality, .fault],
            instruction: "Turn this requirement into a repeatable check so this class of issue cannot recur"),
        MethodologyAction(
            ids: ["pstack:principle:fix-root-causes", "pstack:principle:attack-the-premise",
                  "pstack:principle:redesign-from-first-principles"],
            keys: ["fix-root-causes", "attack-the-premise", "redesign-from-first-principles"],
            allowedThemes: [.fault],
            instruction: "Reproduce the issue and find where it first went wrong, verify the underlying premise directly, and only then apply targeted fixes"),
        MethodologyAction(
            ids: ["poteto.fyi:playbook:timid-output"],
            keys: ["timid-output"],
            allowedThemes: [.promptQuality],
            instruction: "Do not stop at surface wording tweaks; carry every requirement through to a verifiable outcome so nothing gets collapsed into generic boilerplate")
    ]

    private var strategyKeywords: [String: [String]] {
        [
            "S1": ["polish", "visual", "design", "look", "beautiful", "premium", "layout", "color", "transparent", "opacity", "clean", "aesthetic"],
            "S2": ["slow", "latency", "lag", "loading", "spinner", "freeze", "performance", "wait"],
            "S3": ["add", "more", "feature", "expand", "simplify", "reduce", "minimal", "compact"],
            "S4": ["bug", "recur", "again", "regression", "repeat", "prevent", "lessons"],
            "S5": ["error", "broken", "failed", "root cause", "reproduce", "still wrong"]
        ]
    }

    private var themeSpecs: [(theme: Theme, keywords: [String], bonusKeywords: [String])] {
        [
            (.visual, ["transparent", "transparency", "opacity", "color", "size", "compact", "width",
                       "contrast", "readable", "readability", "visual", "layout", "shadow", "blur",
                       "aesthetic", "polish", "desktop"], ["transparent", "opacity"]),
            (.interaction, ["reference", "popover", "bubble", "button", "hover", "tooltip", "align",
                            "alignment", "drag", "click", "blank", "menu", "panel", "shortcut",
                            "paste", "input box"], ["reference", "popover", "button"]),
            (.result, ["show", "display", "original", "optimized", "prompt", "truncate", "copy",
                       "result", "collapse", "fold", "generic", "boilerplate", "loss", "lost",
                       "accurately", "identify", "human", "ai", "language", "output", "label"],
                       ["display", "original", "optimized"]),
            (.fault, ["error", "bug", "crash", "broken", "fail", "reproduce", "root cause",
                      "regression", "fix"], ["error", "bug", "root cause"])
        ]
    }

    private var termUpgrades: [(String, String)] {
        let readableRange = "currently too transparent — dial it back to a range where the desktop subtly shows through without hurting text readability"
        return [
            ("too transparent, please tune it back", readableRange),
            ("too transparent, adjust it a bit", readableRange),
            ("too transparent", readableRange),
            ("don't be transparent", "stay fully opaque"),
            ("must not be transparent", "stay fully opaque"),
            ("not be transparent", "stay fully opaque"),
            ("not transparent", "stay fully opaque"),
            ("click ok", "click confirm")
        ]
    }

    private func normalizeInput(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r", with: "")
    }

    private func contentTokens(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init).filter { $0.count >= 3 }
    }

    private func preservesOriginal(_ output: String, _ input: String) -> Bool {
        let src = Set(contentTokens(input))
        let dst = Set(contentTokens(output))
        guard !src.isEmpty else { return true }
        return src.subtracting(dst).count <= max(1, src.count / 4)
    }

    private func isConcreteSpecification(_ text: String) -> Bool {
        let lower = text.lowercased()
        let concrete = ["shortcut", "⌘", "button", "click", "hover", "export", "paste", "copy",
                        "opacity", "width", "height", "px", "align", "drag", "menu", "input box"]
        return concrete.contains { lower.contains($0) }
    }

    private func isMultiClauseOrLong(_ text: String) -> Bool {
        let s = normalizeInput(text)
        let separators = s.filter { ".!?;\n,".contains($0) }.count
        let sentences = s.split(whereSeparator: { ".!?\n".contains($0) }).count
        // The length threshold is tuned for word-based input.
        return s.count > 110 || separators >= 2 || sentences >= 2
    }

    private func upgradeTerms(_ text: String) -> String {
        let chars = Array(text)
        let lower = text.lowercased()
        var out = ""
        var i = 0
        while i < chars.count {
            var matched = false
            let start = lower.index(lower.startIndex, offsetBy: i)
            for (from, to) in termUpgrades where lower[start...].hasPrefix(from) {
                out += to
                i += from.count
                matched = true
                break
            }
            if !matched {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    private func splitSentences(_ text: String) -> [String] {
        text.split(whereSeparator: { ".!?;\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func compatibleAction(for entry: MethodologyEntry, theme: Theme) -> (MethodologyEntry, String)? {
        let haystack = "\(entry.id) \(entry.title) \(entry.englishQuote) \(entry.editorNote)".lowercased()
        for action in methodologyActions
            where action.allowedThemes.contains(theme)
                && action.keys.contains(where: { haystack.contains($0.lowercased()) }) {
            return (entry, action.instruction)
        }
        return nil
    }

    private func fallbackActions(for theme: Theme) -> [(MethodologyEntry, String)] {
        var out: [(MethodologyEntry, String)] = []
        for action in methodologyActions where action.allowedThemes.contains(theme) {
            for id in action.ids {
                if let entry = corpus.entry(id: id) {
                    out.append((entry, action.instruction))
                    break
                }
            }
        }
        return out
    }

    private func clauseMethodology(_ clause: String, rule: LocalRule) -> MethodologyEntry? {
        if let hit = corpus.search(query: clause, limit: 1).first?.0 { return hit }
        for id in rule.fallbackEntryIds {
            if let e = corpus.entry(id: id) { return e }
        }
        for id in bundle.s1FallbackWhitelist {
            if let e = corpus.entry(id: id) { return e }
        }
        return nil
    }

    func isInformational(_ text: String) -> Bool {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = s.lowercased()
        guard s.count <= 110 else { return false }
        let q = ["what ", "how ", "which ", "where ", "when ", "why ", "who ",
                 "can you", "could you", "is it", "are there", "does ", "do you"]
        guard lower.hasSuffix("?") || q.contains(where: { lower.contains($0) }) else { return false }
        let separators = s.filter { ".!?;\n,".contains($0) }.count
        guard separators <= 2 else { return false }
        let commands = ["fix ", "rewrite ", "improve ", "make it", "add ", "change ",
                        "adjust ", "optimize ", "polish ", "update "]
        return !commands.contains(where: { lower.contains($0) })
    }

    private func renderInformational(_ input: String) -> String {
        var core = normalizeInput(input).trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = core.last, ".!?;".contains(last) {
            core = String(core.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        core += "?"
        return "\(core) Please answer this specific question with actionable steps: clarify the exact object, deliverable format, applicable scope and prerequisites, give concrete steps and key boundaries, and include one verification method that can be checked in a real scenario so the answer is executable rather than guesswork."
    }

    func select(_ text: String) -> Selection {
        let lower = text.lowercased()
        let spec = ["S5": 5, "S4": 4, "S3": 3, "S2": 2, "S1": 1]
        var scored: [(LocalRule, Double)] = bundle.localRules
            .filter { $0.status != "deprecated" && $0.id != "S1:generic_intent_align" }
            .map { rule in
                let base = bundle.scoringConfig.baseWeight[rule.strategy] ?? 1.0
                let triggerHits = rule.triggerTerms.keys.filter { lower.contains($0.lowercased()) }
                let best = triggerHits.map { rule.triggerTerms[$0] ?? 0 }.max() ?? 0
                var domain = 0.0
                for (_, bonus) in bundle.scoringConfig.domainBonus where bonus.terms.contains(where: { lower.contains($0.lowercased()) }) {
                    domain += bonus.bonus
                }
                domain = min(domain, 1.0)
                return (rule, base + best + domain)
            }
        scored.sort { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            let sa = spec[a.0.strategy] ?? 0, sb = spec[b.0.strategy] ?? 0
            if sa != sb { return sa > sb }
            if a.0.priority != b.0.priority { return a.0.priority < b.0.priority }
            return a.0.weight > b.0.weight
        }
        guard let (primary, pScore) = scored.first else {
            let fallback = bundle.localRules.first { $0.id == "S1:generic_intent_align" }!
            return Selection(rule: fallback, score: 1.0, secondary: nil, secondaryScore: nil)
        }
        let secondary = scored.dropFirst().first { r, s in
            s >= pScore * 0.60 && r.templateId != primary.templateId && r.secondaryEligible != false
        }
        return Selection(rule: primary, score: pScore, secondary: secondary?.0, secondaryScore: secondary?.1)
    }

    private func methodologyLens(_ strategy: String, concreteSpec: Bool, hasRealEntry: Bool) -> String {
        if hasRealEntry {
            return "Specify the exact target, deliverable, key boundaries, and exception paths"
        }
        if concreteSpec {
            return "Turn the colloquial request into explicit interaction specifications, boundaries, exception paths, and verifiable acceptance criteria"
        }
        switch strategy {
        case "S1": return "Align the real intent first, then state the target object, deliverable and acceptance criteria"
        case "S2": return "Break the experience judgment into observable, measurable dimensions and point out the highest-impact levers"
        case "S3": return "Subtract before adding, keeping only actions that directly serve the core path"
        case "S4": return "Turn a one-off expectation into a reusable mechanism and regression guard"
        case "S5": return "Reproduce and locate the root cause first, then prove the fix with real-scenario records"
        default: return "Make implicit professional judgment explicit before implementation"
        }
    }

    private func extractObject(_ input: String) -> String {
        var s = normalizeInput(input).lowercased()
        for prefix in ["please ", "help me ", "can you ", "could you ", "make ", "make the ",
                       "i want to ", "i need to ", "give me ", "build me "] {
            if s.hasPrefix(prefix) { s = String(s.dropFirst(prefix.count)); break }
        }
        for stop in [" look ", " feel ", " so ", " that ", " with ", " more ", " to make "] {
            if let range = s.range(of: stop) { s = String(s[..<range.lowerBound]); break }
        }
        s = s.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        return s.isEmpty ? "this request" : String(s.prefix(48))
    }

    /// Recognize numbered or bulleted lists so every item gets its own substantive enhancement
    /// instead of letting one keyword from the whole list append a single tail sentence.
    private func extractListedItems(_ input: String) -> [String]? {
        let lines = input.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else { return nil }
        let marker = #"^(?:\(?\d{1,2}[).:)]|[•·\-*])\s+"#
        var items: [String] = []
        var markedCount = 0
        for line in lines {
            if let range = line.range(of: marker, options: .regularExpression) {
                let body = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard body.count >= 2 else { return nil }
                items.append(body)
                markedCount += 1
            } else if !items.isEmpty {
                items[items.count - 1] += " " + line
            } else {
                return nil
            }
        }
        return markedCount >= 2 ? items : nil
    }

    /// Per-item enhancement driven only by that item's own words, never by a keyword elsewhere in the list.
    private func multiItemInstructions(for item: String) -> [String] {
        let lower = item.lowercased()
        let failureMarkers = ["cannot", "can't", "unable", "no response", "doesn't", "does not",
                              "not working", "failed", "broken", "won't"]
        let namingMarkers = ["rename", "name", "call it", "title", "label"]
        let feedbackMarkers = ["emoji", "tap", "touch", "react", "reaction", "animation", "effect", "gesture"]
        let hasFailure = failureMarkers.contains(where: { lower.contains($0) })
        let hasFeedback = feedbackMarkers.contains(where: { lower.contains($0) })
        if hasFailure {
            var out = ["Reproduce the reported failure, record the exact trigger and current feedback, state the expected visible result, and define a pass/fail criterion that proves the issue is resolved"]
            if hasFeedback {
                out.append("Specify the trigger area, expected animation and visible feedback so the intended reaction is verified rather than assumed")
            }
            return out
        }
        if namingMarkers.contains(where: { lower.contains($0) }) {
            let quoted = item.range(of: #"["“]([^"”]{1,40})["”]"#, options: .regularExpression)
                .map { String(item[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”")) }
            let target = quoted.map { "\"\($0)\"" } ?? "the new name"
            return ["Define the exact scope and placement of \(target), check its tone, length and readability against the stated intent, and screen for ambiguity or duplicates"]
        }
        if hasFeedback {
            return ["Specify the trigger area, timing, visible feedback and expected states, and confirm consistent behavior across the target devices and input methods"]
        }
        let constraints = substantiveConstraintInstructions(for: item)
        if !constraints.isEmpty { return [constraints[0]] }
        return ["Turn this item into an explicit specification with its trigger, input, expected output and boundary conditions, then confirm it in a real usage path with reproducible steps"]
    }

    private func renderMultiItemPrompt(items: [String], input: String) -> (String, [MethodologyEntry]) {
        var enriched: [String] = []
        var usedInstructions: Set<String> = []
        for item in items {
            var clause = upgradeTerms(item.trimmingCharacters(in: .whitespacesAndNewlines))
            while let last = clause.last, ".!?;,".contains(last) {
                clause = String(clause.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let instructions = multiItemInstructions(for: item)
                .filter { !usedInstructions.contains($0) }
            if !instructions.isEmpty {
                clause += ". " + instructions.joined(separator: " ") + "."
                for ins in instructions { usedInstructions.insert(ins) }
            } else {
                clause += "."
            }
            enriched.append(clause)
        }
        let paragraphCount = min(3, max(2, Int(ceil(Double(enriched.count) / 2.0))))
        let per = Int(ceil(Double(enriched.count) / Double(paragraphCount)))
        var chunks: [[String]] = []
        var idx = 0
        while idx < enriched.count {
            let end = min(enriched.count, idx + per)
            chunks.append(Array(enriched[idx..<end]))
            idx = end
        }
        var paragraphs = chunks.map { $0.joined(separator: " ") }
        paragraphs.append("Verify every item above in a real usage path with reproducible steps, the expected visible or behavioral result, and a pass/fail criterion; treat any missing, unresponsive, or mismatched item as a failed run.")
        var used: [MethodologyEntry] = []
        var chosen: (MethodologyEntry, String)?
        for (entry, _) in corpus.search(query: input, limit: 6) {
            if let cand = compatibleAction(for: entry, theme: .result),
               !usedInstructions.contains(cand.1) {
                chosen = cand
                break
            }
        }
        if chosen == nil { chosen = fallbackActions(for: .result).first }
        if let (entry, sentence) = chosen {
            paragraphs[paragraphs.count - 1] += " " + sentence + "."
            usedInstructions.insert(sentence)
            used.append(entry)
        }
        return (paragraphs.joined(separator: "\n\n"), used)
    }

    private func renderBody(rule: LocalRule, input: String) -> (String, [MethodologyEntry]) {
        if isInformational(input) { return (renderInformational(input), []) }
        if let items = extractListedItems(input) {
            return renderMultiItemPrompt(items: items, input: input)
        }
        let obj = extractObject(input)
        let lower = input.lowercased()
        let hitTrigger = rule.triggerTerms.keys.contains { lower.contains($0.lowercased()) }
            || (strategyKeywords[rule.strategy] ?? []).contains { lower.contains($0) }
        if hitTrigger && !isMultiClauseOrLong(input) {
            switch rule.id {
            case "S1:ui_visual_polish":
                return ("Elevate the visual hierarchy and polish of \(obj). Start by defining what the user should notice first and what the next action is. Choose the highest-impact improvements from type scale, spacing, contrast, and interaction feedback, then verify reading order and usability at the actual size against real desktop content.", [])
            case "S2:perceived_latency":
                return ("Locate the main latency bottleneck behind this request, distinguishing real network wait from perceived latency. Provide a visible first-paint skeleton or optimistic UI first, then list the two smallest changes that reduce waiting friction. Measure time to interactive under real network conditions and prove the improvement with actual data.", [])
            case "S4:delusional_bug_recurrence":
                return ("Treat this bug as a class of failure rather than a one-off fix: trace where it first went wrong, write down and directly verify the shared premise that triggers it, then turn the fix into an automated regression check so the same failure is caught on the next commit. Run the real flow once more and keep a verifiable record.", [])
            case "S5:repeated_failure", "S5:fix_root_causes":
                return ("Reproduce the reported error first and record the full status code and request context. Trace each symptom back to the first place the system went wrong and directly verify the shared assumption behind the previous attempts instead of stacking more guesses. Fix the root cause of the invalid state, then rerun the real flow and keep the actual response proving it is resolved.", [])
            case "S3:subtract_before_add":
                if !isConcreteSpecification(input) {
                    return ("Before adding anything, remove the unused, duplicated, or placeholder modules in the current version, then decide what to add on a simpler baseline. Keep only the one or two capabilities that directly serve the core path, explain who each one helps, and verify reading order and the primary action at the actual size.", [])
                }
            default: break
            }
        }
        return isMultiClauseOrLong(input)
            ? renderCoherentPrompt(rule: rule, input: input)
            : buildFocusedRewrite(rule: rule, input: input)
    }

    /// Extract scenario phrases listed after "including" / "such as" so every named case is covered.
    private func extractScenarioPhrases(_ text: String) -> [String] {
        let marker = text.range(of: "including ") ?? text.range(of: "such as ")
        guard let range = marker else { return [] }
        var tail = String(text[range.upperBound...])
        for stop: Character in [";", ".", ":", ","] {
            if let idx = tail.firstIndex(of: stop) { tail = String(tail[..<idx]); break }
        }
        return tail.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 && $0.count <= 40 }
            .prefix(6)
            .map { String($0) }
    }

    /// Constraint/invariant requests must become verifiable conditions and per-scenario checks,
    /// never the original sentence echoed back or a generic tail.
    private func substantiveConstraintInstructions(for input: String) -> [String] {
        let lower = input.lowercased()
        let markers = ["ensure", "never", "must not", "cannot", "do not ", "don't ",
                       "preserve", "without overwriting", "without deleting", "guarantee", "keep "]
        guard markers.contains(where: { lower.contains($0) }) else { return [] }
        let scenarios = extractScenarioPhrases(input)
        let scenarioClause = scenarios.isEmpty
            ? "each trigger scenario named in the original request"
            : "each scenario named in the original request (\(scenarios.joined(separator: ", ")))"
        return [
            "Turn this constraint into a verifiable hard acceptance condition: specify exactly which existing content counts as protected, which parts may change, and the concrete evidence that proves nothing was deleted or overwritten",
            "For \(scenarioClause), give reproducible steps, the expected visible result, and a pass/fail criterion that proves the constraint holds without sacrificing the original intent or existing functionality; treat any single violation as a failed run"
        ]
    }

    private func renderCoherentPrompt(rule: LocalRule, input: String) -> (String, [MethodologyEntry]) {
        let normalized = normalizeInput(input)
        let sentences = splitSentences(normalized)
        var buckets: [[String]] = Array(repeating: [], count: themeSpecs.count + 1)
        for raw in sentences {
            let piece = upgradeTerms(raw)
            let low = piece.lowercased()
            var best = themeSpecs.count
            var bestScore = 0
            for (i, spec) in themeSpecs.enumerated() {
                var score = spec.keywords.filter { low.contains($0) }.count
                score += spec.bonusKeywords.filter { low.contains($0) }.count * 2
                if score > bestScore { bestScore = score; best = i }
            }
            buckets[best].append(piece)
        }
        var paragraphs: [String] = []
        var used: [MethodologyEntry] = []
        var usedInstructions: Set<String> = []
        for (i, pieces) in buckets.enumerated() where !pieces.isEmpty {
            let theme = i < themeSpecs.count ? themeSpecs[i].theme : .general
            let joined = pieces.map { p -> String in
                var s = p.trimmingCharacters(in: .whitespacesAndNewlines)
                while let last = s.last, ".!?;,".contains(last) {
                    s = String(s.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return s
            }.joined(separator: "; ")
            var paragraph = joined + "."
            var chosen: (MethodologyEntry, String)?
            for (entry, _) in corpus.search(query: paragraph, limit: 5) {
                if let cand = compatibleAction(for: entry, theme: theme),
                   !usedInstructions.contains(cand.1) {
                    chosen = cand
                    break
                }
            }
            if chosen == nil {
                for cand in fallbackActions(for: theme) where !usedInstructions.contains(cand.1) {
                    chosen = cand
                    break
                }
            }
            if let (entry, sentence) = chosen {
                paragraph += " " + sentence + "."
                usedInstructions.insert(sentence)
                if !used.contains(where: { $0.id == entry.id }) { used.append(entry) }
            }
            paragraphs.append(paragraph)
        }
        if paragraphs.isEmpty { paragraphs.append(upgradeTerms(normalized) + ".") }
        let constraintInstructions = substantiveConstraintInstructions(for: input)
        let last = paragraphs[paragraphs.count - 1]
        if !constraintInstructions.isEmpty {
            paragraphs[paragraphs.count - 1] += " " + constraintInstructions.joined(separator: " ")
        } else if !last.contains("Check every requirement above") && !last.contains("Prove the result") {
            paragraphs[paragraphs.count - 1] += " Check every requirement above in a real scenario, and confirm each requested item is addressed while existing behavior stays intact."
        }
        return (paragraphs.joined(separator: "\n\n"), used)
    }

    private func buildFocusedRewrite(rule: LocalRule, input: String) -> (String, [MethodologyEntry]) {
        var stripped = upgradeTerms(normalizeInput(input))
        while let last = stripped.last, ".!?;,".contains(last) {
            stripped = String(stripped.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let core = stripped
        let concrete = isConcreteSpecification(input)
        let theme: Theme = concrete ? .result : .promptQuality
        let hit = clauseMethodology(core, rule: rule)
        var used: [MethodologyEntry] = []
        var instruction = "Check each requirement in a real scenario and confirm the result with concrete evidence"
        if let hit, let cand = compatibleAction(for: hit, theme: theme)
            ?? compatibleAction(for: hit, theme: .general) {
            instruction = cand.1
            used.append(cand.0)
        } else if let cand = fallbackActions(for: theme).first {
            instruction = cand.1
            used.append(cand.0)
        }
        let lens = methodologyLens(rule.strategy, concreteSpec: concrete, hasRealEntry: !used.isEmpty)
        let constraintInstructions = substantiveConstraintInstructions(for: input)
        if !constraintInstructions.isEmpty {
            let body = "Turn the following requirement into an explicit, executable specification: \(core). \(lens); \(constraintInstructions.joined(separator: " "))"
            return (body, used)
        }
        let body = "Turn the following requirement into an explicit, executable specification: \(core). \(lens); confirm the current state and existing behavior that must stay unchanged, then break down the smallest executable steps and key boundaries. \(instruction). Check every requirement above in a real scenario, and confirm each requested item is addressed while existing behavior stays intact."
        return (body, used)
    }

    func resolveCitations(rule: LocalRule, input: String, preferred: [MethodologyEntry] = [], max maxCount: Int = 2) -> ([Citation], Bool) {
        var chosen: [MethodologyEntry] = []
        var note: String? = nil
        if !preferred.isEmpty {
            chosen = preferred
            note = "Methodology action woven into the prompt body"
        } else {
            for id in rule.fallbackEntryIds {
                if let e = corpus.entry(id: id), !chosen.contains(where: { $0.id == e.id }) { chosen.append(e) }
            }
            for (e, _) in corpus.search(query: input, limit: 5) {
                if chosen.count >= Swift.max(4, maxCount) { break }
                if !chosen.contains(where: { $0.id == e.id }) { chosen.append(e) }
            }
            if chosen.isEmpty {
                for id in bundle.s1FallbackWhitelist {
                    if let e = corpus.entry(id: id), !chosen.contains(where: { $0.id == e.id }) { chosen.append(e) }
                }
            }
        }
        let limit = preferred.isEmpty ? Swift.min(4, Swift.max(2, maxCount)) : Swift.min(5, Swift.max(4, maxCount))
        let finalEntries = Array(chosen.prefix(limit))
        return (finalEntries.map { makeCitation($0, mappingNote: note) }, finalEntries.isEmpty)
    }

    func makeCitation(_ e: MethodologyEntry, mappingNote: String? = nil) -> Citation {
        Citation(id: e.id,
                 title: e.title,
                 englishQuote: e.englishQuote,
                 editorNote: e.editorNote,
                 sourceUrl: e.sourceUrl,
                 displayBadge: e.displayBadge ?? "Local Methodology",
                 mappingNote: mappingNote ?? "Editor's note, not an original quote.")
    }

    func checkGuardrails(_ body: String, ruleIds: [String]) -> Bool {
        let lowers = body.lowercased()
        let hasVerifiable = ["verify", "check", "confirm", "prove", "measure", "test", "record"].contains { lowers.contains($0) }
        let hasAction = ["then", "first", "start", "step", "before", "after"].contains { lowers.contains($0) }
        return hasVerifiable && hasAction && !ruleIds.isEmpty
    }

    func translate(_ input: String, engineUsed: String = "local", startedAt: Date = Date()) -> TranslateResult {
        let trimmed = normalizeInput(input)
        guard !trimmed.isEmpty else {
            return TranslateResult(input: input, output: "", primaryStrategy: "S1", primaryRuleId: "S1:generic_intent_align",
                                   score: 0, secondaryStrategy: nil, citations: [], noRealHit: true,
                                   engineUsed: engineUsed, latencyMs: Int(Date().timeIntervalSince(startedAt) * 1000),
                                   warning: nil, rejectReasons: [])
        }
        let informational = isInformational(trimmed)
        let sel: Selection
        if informational {
            let rule = bundle.localRules.first { $0.id == "S1:generic_intent_align" }!
            sel = Selection(rule: rule, score: 1.0, secondary: nil, secondaryScore: nil)
        } else {
            sel = select(trimmed)
        }
        var (body, used) = informational
            ? (renderInformational(trimmed), [MethodologyEntry]())
            : renderBody(rule: sel.rule, input: trimmed)
        if !checkGuardrails(body, ruleIds: sel.rule.guardrailIds) {
            body += " Confirm the change with verifiable evidence from a real scenario."
        }
        let (cits, noRealHit) = resolveCitations(rule: sel.rule, input: trimmed, preferred: used)
        return TranslateResult(
            input: input,
            output: body,
            primaryStrategy: sel.rule.strategy,
            primaryRuleId: sel.rule.id,
            score: sel.score,
            secondaryStrategy: sel.secondary?.strategy,
            citations: cits,
            noRealHit: noRealHit,
            engineUsed: engineUsed,
            latencyMs: Int(Date().timeIntervalSince(startedAt) * 1000),
            warning: nil,
            rejectReasons: []
        )
    }
}
