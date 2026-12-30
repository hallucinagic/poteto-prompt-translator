import Foundation
import AppKit
import Speech

enum Selftest {
    struct Case {
        let input: String
        let strategy: String
        let rule: String
        let score: Double
        let expectedOutput: String
        let expectedCitations: [String]
    }

    // Five locked English golden cases for deterministic offline rewrite regression.
    static let cases: [Case] = [
        Case(input: "Make this page look more high-end", strategy: "S1", rule: "S1:ui_visual_polish", score: 4.0,
             expectedOutput: "Elevate the visual hierarchy and polish of this page. Start by defining what the user should notice first and what the next action is. Choose the highest-impact improvements from type scale, spacing, contrast, and interaction feedback, then verify reading order and usability at the actual size against real desktop content.",
             expectedCitations: ["pstack:principle:experience-first", "pstack:skill:in-your-own-words"]),
        Case(input: "This page loads too slowly, the spinner stays forever", strategy: "S2", rule: "S2:perceived_latency", score: 4.5,
             expectedOutput: "Locate the main latency bottleneck behind this request, distinguishing real network wait from perceived latency. Provide a visible first-paint skeleton or optimistic UI first, then list the two smallest changes that reduce waiting friction. Measure time to interactive under real network conditions and prove the improvement with actual data.",
             expectedCitations: ["pstack:skill:reframe", "pstack:principle:prove-it-works"]),
        Case(input: "This bug is fixed, make sure it never again happens", strategy: "S4", rule: "S4:delusional_bug_recurrence", score: 3.8,
             expectedOutput: "Treat this bug as a class of failure rather than a one-off fix: trace where it first went wrong, write down and directly verify the shared premise that triggers it, then turn the fix into an automated regression check so the same failure is caught on the next commit. Run the real flow once more and keep a verifiable record.",
             expectedCitations: ["pstack:principle:encode-lessons-in-structure", "pstack:principle:prove-it-works"]),
        Case(input: "This login API is still broken after three tries", strategy: "S5", rule: "S5:repeated_failure", score: 3.8,
             expectedOutput: "Reproduce the reported error first and record the full status code and request context. Trace each symptom back to the first place the system went wrong and directly verify the shared assumption behind the previous attempts instead of stacking more guesses. Fix the root cause of the invalid state, then rerun the real flow and keep the actual response proving it is resolved.",
             expectedCitations: ["pstack:principle:attack-the-premise", "pstack:principle:fix-root-causes"]),
        Case(input: "Add more features to the homepage to make it richer", strategy: "S3", rule: "S3:subtract_before_add", score: 4.0,
             expectedOutput: "Before adding anything, remove the unused, duplicated, or placeholder modules in the current version, then decide what to add on a simpler baseline. Keep only the one or two capabilities that directly serve the core path, explain who each one helps, and verify reading order and the primary action at the actual size.",
             expectedCitations: ["pstack:principle:subtract-before-you-add", "pstack:principle:experience-first"])
    ]

    @MainActor
    @discardableResult
    static func run(corpus: CorpusStore, engine: LocalRuleEngine) -> Bool {
        var failures: [String] = []
        print("=== Poteto Prompt Translator --selftest ===")
        print("[DB] entries=\(corpus.entryCount) expected=302 SHA-256 verified=\(corpus.sha256Verified ? "PASS" : "FAIL") expected=\(corpus.expectedSHA256)")
        if corpus.entryCount != 302 { failures.append("entry_count != 302") }
        if !corpus.sha256Verified { failures.append("corpus sha256 mismatch") }

        func isCleanBody(_ text: String) -> Bool {
            text.range(of: "\\p{Han}", options: .regularExpression) == nil
                && !["\n1. ", "1. ", "[[ref:", "entry_id", "[Goal]"].contains { text.contains($0) }
        }

        func isCoherentBody(_ text: String) -> Bool {
            isCleanBody(text)
                && !["\n1. ", "1. ", "【", "〔", "Goal:", "Requirements:", "Quality:", "Methodology", "Editor's note"].contains { text.contains($0) }
        }

        func citationsReal(_ cits: [Citation]) -> Bool {
            !cits.isEmpty && cits.count <= 5
                && Set(cits.map { $0.id }).count == cits.count
                && cits.allSatisfy { c in
                    guard let e = corpus.entry(id: c.id) else { return false }
                    return e.title == c.title && e.englishQuote == c.englishQuote
                        && e.editorNote == c.editorNote && e.sourceUrl == c.sourceUrl
                        && isCleanBody(c.title) && isCleanBody(c.englishQuote)
                        && isCleanBody(c.editorNote) && isCleanBody(c.displayBadge)
                }
        }

        for (i, c) in cases.enumerated() {
            let r = PerfBridge.measure("selftest_case_\(i + 1)") { engine.translate(c.input) }
            let outOK = r.output == c.expectedOutput
            let stratOK = r.primaryStrategy == c.strategy && r.primaryRuleId == c.rule
            let scoreOK = abs(r.score - c.score) < 0.001
            let cits = r.citations.map { $0.id }
            let citOK = cits == c.expectedCitations
            let realOK = citationsReal(r.citations)
            let pass = outOK && stratOK && scoreOK && citOK && realOK && r.secondaryStrategy == nil && isCleanBody(r.output)
            print("[Case \(i + 1)] \(pass ? "PASS" : "FAIL") | primary=\(r.primaryStrategy) \(r.primaryRuleId) score=\(r.score) | secondary=\(r.secondaryStrategy ?? "none") | citations=\(cits.joined(separator: ", ")) | \(r.latencyMs)ms")
            if !outOK { print("  expected: \(c.expectedOutput)\n  actual:   \(r.output)") }
            if !citOK { print("  expected citations: \(c.expectedCitations.joined(separator: ", "))") }
            if !pass { failures.append("case_\(i + 1)") }
        }

        // Regression: informational questions must be enhanced in place, not bent into an unrelated template.
        let q = "I want to share this with others for testing; what is the installation package?"
        let qr = engine.translate(q)
        let qOK = qr.primaryStrategy == "S1"
            && qr.output.contains("what is the installation package?")
            && qr.output.contains("Please answer this specific question")
            && isCoherentBody(qr.output)
            && citationsReal(qr.citations)
        print("[Original preservation · informational] \(qOK ? "PASS" : "FAIL") | strategy=\(qr.primaryStrategy) output=\(qr.output.prefix(140))")
        if !qOK { failures.append("original_preservation_regression") }

        // Regression: concrete functional requests get focused enhancement, not a generic tail or subtraction template.
        let feat = "The input box should support standard copy and paste shortcuts."
        let fr = engine.translate(feat)
        let fOK = fr.output.contains("input box") && fr.output.contains("copy and paste shortcuts")
            && isCoherentBody(fr.output)
            && !fr.output.hasPrefix(feat)
            && !fr.output.contains("Before adding anything")
            && fr.primaryRuleId != "S3:subtract_before_add"
            && citationsReal(fr.citations)
        print("[Focused enhancement · concrete feature] \(fOK ? "PASS" : "FAIL") | rule=\(fr.primaryRuleId) output=\(fr.output.prefix(140))")
        if !fOK { failures.append("concrete_feature_preservation") }

        // Regression: long multi-requirement input becomes coherent paragraphs with theme-gated actions.
        let trial = "The input box is too transparent, please tune it back. The reference popover should stay fully opaque and sit directly above the reference button, left-aligned with it. After clicking confirm, show the original prompt and the optimized prompt together; the optimized prompt is for both humans and AI, must accurately identify every requirement without collapsing them into generic boilerplate, and must not include any labels or citations."
        let tr = engine.translate(trial)
        let trialParas = tr.output.split(separator: "\n\n").map(String.init)
        let integrationSignals = [
            "Review readability against real desktop content at the actual size",
            "Check readability and alignment against real desktop content at the actual size",
            "Prove the result with verifiable records from a real scenario"
        ]
        let integrationHits = integrationSignals.filter { tr.output.contains($0) }
        let mismatchFree = trialParas.prefix(2).allSatisfy { p in
            !p.contains("optimistic UI") && !p.contains("Please answer this specific question")
        }
        let sentences = tr.output.split(separator: ". ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let noDuplicateSentence = Set(sentences).count == sentences.count
        let trialOK = isCoherentBody(tr.output)
            && tr.output.contains("currently too transparent")
            && tr.output.contains("fully opaque") && tr.output.contains("left-aligned")
            && tr.output.contains("original prompt") && tr.output.contains("optimized prompt")
            && tr.output.contains("boilerplate")
            && !tr.output.hasPrefix(trial) && !tr.output.contains(trial)
            && (2...4).contains(trialParas.count)
            && integrationHits.count >= 2
            && mismatchFree && noDuplicateSentence
            && citationsReal(tr.citations)
        print("[Coherent paragraphs · long multi-requirement] \(trialOK ? "PASS" : "FAIL") | paragraphs=\(trialParas.count) copyClean=\(isCoherentBody(tr.output)) themeGate=\(mismatchFree) noDuplicate=\(noDuplicateSentence) blended=\(integrationHits.count) citations=\(tr.citations.count)")
        if !trialOK { failures.append("trial_coherent_prompt") }

        // Regression: colloquial opacity phrasing is upgraded without repeating the upgrade.
        let colloquial = "The input box is too transparent. Please make it less transparent. The reference popover must not be transparent."
        let cr = engine.translate(colloquial)
        let crOK = isCoherentBody(cr.output)
            && cr.output.contains("currently too transparent")
            && cr.output.contains("stay fully opaque")
            && !cr.output.contains("too transparent, please tune it back")
            && citationsReal(cr.citations)
        print("[Colloquial upgrade · opacity] \(crOK ? "PASS" : "FAIL") | output=\(cr.output.prefix(160))")
        if !crOK { failures.append("colloquial_upgrade") }

        // Verbatim citation check across all 302 English entries.
        let traceOK = citationsReal(tr.citations) && citationsReal(fr.citations) && citationsReal(qr.citations)
            && tr.citations.count >= 2 && isCoherentBody(tr.output) && isCoherentBody(fr.output)
        print("[Enhanced rewrite traceability · 302 entries verbatim] \(traceOK ? "PASS" : "FAIL") | trialCitations=\(tr.citations.count) \(tr.citations.map { $0.id }.joined(separator: ", "))")
        if !traceOK { failures.append("enhanced_rewrite_traceability") }

        let words = ["goal", "first", "user", "experience", "premise"]
        let recall = corpus.tokenRecall(words: words)
        let recallDesc = recall.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        let recallOK = (recall["goal"] ?? 0) > 0 && (recall["first"] ?? 0) > 0
            && (recall["user"] ?? 0) > 0 && (recall["experience"] ?? 0) > 0 && (recall["premise"] ?? 0) > 0
        print("[FTS5 English token recall] \(recallOK ? "PASS" : "FAIL") | \(recallDesc)")
        if !recallOK { failures.append("english_token_recall") }

        // CitationVerifier negative stub: fabricated entry_id must be rejected.
        let whitelist = Dictionary(uniqueKeysWithValues: engine.bundle.methodologyEntriesFakeWhitelist(corpus: corpus).map { ($0.id, $0) })
        let fake = CitationVerifier.verify(
            output: "Optimized prompt body. [[ref:made-up:no-such-entry]]",
            whitelist: whitelist,
            makeCitation: { engine.makeCitation($0) }
        )
        let negOK = fake.allRejected && fake.rejectReasons.contains { $0.hasPrefix("not_found") }
        print("[NEG citation anti-forgery] \(negOK ? "PASS" : "FAIL") | reasons=\(fake.rejectReasons.joined(separator: ","))")
        if !negOK { failures.append("citation_verifier_negative") }

        let all = corpus.allEntries()
        let citRealOK = all.count == 302 && all.allSatisfy {
            !$0.englishQuote.isEmpty && $0.sourceUrl.hasPrefix("https://")
                && isCleanBody($0.title) && isCleanBody($0.englishQuote)
                && isCleanBody($0.editorNote) && isCleanBody($0.displayBadge ?? "")
        }
        print("[302 quotes and first-hand links] \(citRealOK ? "PASS" : "FAIL") | count=\(all.count)")
        if !citRealOK { failures.append("citations_integrity") }

        // Potato IP native interaction: click toggles, drag never toggles, native context menu completeness.
        let v = MascotClickView()
        var leftFired = 0, rightFired = 0, menuActions: [String] = []
        var dragDeltas: [(CGFloat, CGFloat)] = []
        var ptr = NSPoint(x: 100, y: 100)
        v.pointerLocation = { ptr }
        v.onLeftClick = { leftFired += 1 }
        v.onDrag = { dragDeltas.append(($0, $1)) }
        v.onRightClick = { rightFired += 1 }
        v.onMenuAction = { menuActions.append($0) }
        let ev = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                                    timestamp: 0, windowNumber: 0, context: nil,
                                    eventNumber: 0, clickCount: 1, pressure: 0)
        if let ev {
            v.mouseDown(with: ev)
            v.mouseUp(with: ev)
        }
        let clickOK = leftFired == 1
        leftFired = 0
        dragDeltas = []
        if let ev {
            v.mouseDown(with: ev)
            ptr = NSPoint(x: 140, y: 90)
            v.mouseDragged(with: ev)
            ptr = NSPoint(x: 180, y: 80)
            v.mouseDragged(with: ev)
            v.mouseUp(with: ev)
        }
        let dragOK = leftFired == 0 && dragDeltas.count == 2
            && abs(dragDeltas[0].0 - 40) < 0.01 && abs(dragDeltas[0].1 + 10) < 0.01
        let m = v.makeContextMenu()
        let titles = m.items.map { $0.title }
        let ids = m.items.compactMap { $0.identifier?.rawValue }
        for item in m.items where item.target === v {
            item.menu = m
            _ = item.target?.perform(item.action, with: item)
        }
        let statusTitles = AppDelegate.makeStatusMenu(target: AppDelegate()).items.map { $0.title }
        let menuOK = titles == PotetoMenuSpec.mascotTitles
            && statusTitles == PotetoMenuSpec.statusTitles
            && !titles.contains(where: { $0.contains("Attribution") })
            && statusTitles.first == "Show/Hide Panel (⌥Space)"
            && statusTitles.last == PotetoMenuSpec.quit && titles.last == PotetoMenuSpec.quit
        let expectedIDs = ["pin", "hideOnOutsideClick", "settings", "reset", "quit"]
        let uiOK = clickOK && dragOK && rightFired == 0
            && ids == expectedIDs && menuActions == expectedIDs && menuOK
        print("[Potato click / drag / context menu] \(uiOK ? "PASS" : "FAIL") | click=\(clickOK) dragNoToggle=\(dragOK) menu=\(titles.joined(separator: " / ")) status=\(statusTitles.joined(separator: " / "))")
        if !uiOK { failures.append("mascot_interaction") }

        // Menu bar icon: white monochrome template NSImage, eyes punched out.
        let menuIcon = MenuBarPotatoIcon.image(size: 20)
        var transparentCount = 0
        if let tiff = menuIcon.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            for yy in 0..<20 {
                for xx in 0..<20 {
                    if (rep.colorAt(x: xx, y: yy)?.alphaComponent ?? 0) < 0.1 { transparentCount += 1 }
                }
            }
        }
        let eyeHolesOK = MenuBarPotatoIcon.neutralEyePixels.count == 8
            && MenuBarPotatoIcon.neutralEyePixels.allSatisfy { !MenuBarPotatoIcon.drawnPixels.contains($0) }
            && MenuBarPotatoIcon.drawnPixels.contains("10,10")
        let menuIconOK = menuIcon.isTemplate && menuIcon.size.width == 20 && menuIcon.size.height == 20
            && MenuBarPotatoIcon.drawnPixels.count > 200 && eyeHolesOK && transparentCount > 100
        print("[Menu bar white potato template icon] \(menuIconOK ? "PASS" : "FAIL") | template=\(menuIcon.isTemplate) size=20x20 pixels=\(MenuBarPotatoIcon.drawnPixels.count) eyeHoles=8 transparent=\(transparentCount)")
        if !menuIconOK { failures.append("menubar_icon") }

        // Settings page: exactly two English privacy lines, no attribution list or community links.
        let privacy = SettingsView.privacyLines.joined(separator: "\n")
        let forbiddenPrivacy = ["poteto.fyi", "MIT License", "Attribution &"]
        let privacyOK = SettingsView.privacyLines.count == 2
            && privacy.contains("Lauren Tan (@poteto)") && privacy.contains("302")
            && privacy.contains("no account, no telemetry, zero outbound traffic")
            && privacy.contains("Unofficial tool")
            && isCleanBody(privacy)
            && !forbiddenPrivacy.contains(where: { privacy.contains($0) })
        print("[Settings privacy lines] \(privacyOK ? "PASS" : "FAIL") | lines=\(SettingsView.privacyLines.count)")
        if !privacyOK { failures.append("settings_privacy") }

        // Four-corner collision detection: IP, card and reference popover stay inside screen and window.
        let geo = PanelGeometry()
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let h: CGFloat = 260
        var collisionOK = true
        var popoverOK = true
        for (name, center) in [
            ("top-right", NSPoint(x: 1402, y: 868)),
            ("bottom-right", NSPoint(x: 1402, y: 57)),
            ("top-left", NSPoint(x: 38, y: 868)),
            ("bottom-left", NSPoint(x: 38, y: 57)),
            ("center", NSPoint(x: 720, y: 462))
        ] {
            let target = geo.clampedTarget(center, visible: visible)
            let s = geo.solve(mascotTarget: target, visible: visible, cardHeight: h)
            let win = CGRect(origin: s.contentOrigin,
                             size: CGSize(width: geo.panelWidth, height: geo.panelHeight))
            let cardRect = geo.cardScreenRect(origin: s.contentOrigin,
                                              cardAbove: s.cardAbove, cardHeight: h)
            let mascotRect = geo.mascotScreenRect(origin: s.contentOrigin,
                                                  cardAbove: s.cardAbove, align: s.mascotAlign)
            let insideScreen = cardRect.minX >= visible.minX + geo.margin - 0.01
                && cardRect.maxX <= visible.maxX - geo.margin + 0.01
                && cardRect.minY >= visible.minY + geo.margin - 0.01
                && cardRect.maxY <= visible.maxY - geo.margin + 0.01
            let insideWindow = cardRect.minY >= win.minY - 0.01 && cardRect.maxY <= win.maxY + 0.01
            let mascotOK = abs(mascotRect.midX - target.x) <= 30 && abs(mascotRect.midY - target.y) <= 30
            let pop = geo.popoverScreenRect(origin: s.contentOrigin, cardAbove: s.cardAbove,
                                            cardHeight: h, popoverBelow: s.popoverBelow,
                                            popoverShiftY: s.popoverShiftY, height: s.popoverHeight)
            let leftMargin = pop.minX - cardRect.minX
            let rightMargin = cardRect.maxX - pop.maxX
            let anchorOK = !s.popoverBelow && abs(s.popoverShiftY + 4) < 0.01
                && abs(pop.minX - (s.contentOrigin.x + geo.cardLeft + 8)) < 0.01
                && abs(pop.width - 340) < 0.01
                && abs(leftMargin - 8) < 0.01 && abs(rightMargin - 8) < 0.01
            let popIn = pop.maxY <= win.maxY + 0.01 && pop.minY >= win.minY - 0.01
                && pop.maxY <= visible.maxY + 0.01 && pop.minY >= visible.minY - 0.01
                && anchorOK
            if !insideScreen || !insideWindow || !mascotOK { collisionOK = false }
            if !popIn { popoverOK = false }
            print("  [Edge avoidance \(name)] card=\(insideScreen && insideWindow ? "PASS" : "FAIL") IP=\(mascotOK ? "PASS" : "FAIL") popover=\(popIn ? "PASS" : "FAIL") hugTop=\(anchorOK ? "PASS" : "FAIL") flip=\(s.cardAbove ? "cardAbove" : "normal") align=\(s.mascotAlign.rawValue)")
        }
        print("[Four-corner collision detection] \(collisionOK && popoverOK ? "PASS" : "FAIL")")
        if !(collisionOK && popoverOK) { failures.append("edge_collision") }

        // Popover adaptive height + 8/8 symmetric margins.
        let centerTarget = geo.clampedTarget(NSPoint(x: 720, y: 462), visible: visible)
        let s1 = geo.solve(mascotTarget: centerTarget, visible: visible, cardHeight: h, popoverContentHeight: 210)
        let s3 = geo.solve(mascotTarget: centerTarget, visible: visible, cardHeight: h, popoverContentHeight: 440)
        let p1 = geo.popoverScreenRect(origin: s1.contentOrigin, cardAbove: s1.cardAbove,
                                       cardHeight: h, popoverBelow: s1.popoverBelow,
                                       popoverShiftY: s1.popoverShiftY, height: s1.popoverHeight)
        let p3 = geo.popoverScreenRect(origin: s3.contentOrigin, cardAbove: s3.cardAbove,
                                       cardHeight: h, popoverBelow: s3.popoverBelow,
                                       popoverShiftY: s3.popoverShiftY, height: s3.popoverHeight)
        let c1 = geo.cardScreenRect(origin: s1.contentOrigin, cardAbove: s1.cardAbove, cardHeight: h)
        let c3 = geo.cardScreenRect(origin: s3.contentOrigin, cardAbove: s3.cardAbove, cardHeight: h)
        let win1 = CGRect(origin: s1.contentOrigin, size: CGSize(width: geo.panelWidth, height: geo.panelHeight))
        let adaptiveOK = s1.popoverHeight < 340 && s3.popoverHeight > s1.popoverHeight
            && p1.minY >= visible.minY - 0.01 && p3.minY >= visible.minY - 0.01
            && p3.maxY <= visible.maxY + 0.01 && p3.maxY <= win1.maxY + 0.01
            && abs(p1.width - 340) < 0.01 && abs(p3.width - 340) < 0.01
            && abs((p1.minX - c1.minX) - 8) < 0.01 && abs((c1.maxX - p1.maxX) - 8) < 0.01
            && abs((p3.minX - c3.minX) - 8) < 0.01 && abs((c3.maxX - p3.maxX) - 8) < 0.01
        print("[Popover adaptive height and 8/8 symmetry] \(adaptiveOK ? "PASS" : "FAIL") | 1ref=\(Int(s1.popoverHeight)) 3refs=\(Int(s3.popoverHeight)) width=340 margins=8/8")
        if !adaptiveOK { failures.append("popover_adaptive_symmetry") }

        // Unified input box: voice merges incrementally without overwriting typed text.
        let v1 = AppState.mergeVoiceTranscript("yes yes", into: "I want to type", previous: "")
        let v2 = AppState.mergeVoiceTranscript("yes yes and more words", into: v1, previous: "yes yes")
        let keptOnEmpty = AppState.mergeVoiceTranscript("", into: v2, previous: "yes yes and more words")
        let firstOnly = AppState.mergeVoiceTranscript("first dictation", into: "", previous: "")
        let voiceOK = v2 == "I want to typeyes yes and more words"
            && keptOnEmpty == v2 && firstOnly == "first dictation"
            && !v2.contains("\n\n")
        print("[Unified input · voice merge] \(voiceOK ? "PASS" : "FAIL") | \(v2)")
        if !voiceOK { failures.append("unified_voice_merge") }

        // Geometry-driven reference hover: real screen rects, narrow bridge, instant dismiss, click suppression.
        let geoHover = PanelGeometry()
        let visHover = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let solHover = geoHover.solve(mascotTarget: NSPoint(x: 720, y: 462), visible: visHover, cardHeight: 260)
        let btnRect = geoHover.referenceButtonScreenRect(
            origin: solHover.contentOrigin, cardAbove: solHover.cardAbove, cardHeight: 260,
            popoverBelow: solHover.popoverBelow, popoverShiftY: solHover.popoverShiftY,
            height: solHover.popoverHeight, buttonWidth: 96)
        let popRect = geoHover.popoverScreenRect(
            origin: solHover.contentOrigin, cardAbove: solHover.cardAbove, cardHeight: 260,
            popoverBelow: solHover.popoverBelow, popoverShiftY: solHover.popoverShiftY,
            height: solHover.popoverHeight)
        let btnPopAligned = abs(btnRect.minX - (solHover.contentOrigin.x + geoHover.cardLeft + 16)) < 0.01
            && abs(popRect.minX - (solHover.contentOrigin.x + geoHover.cardLeft + 8)) < 0.01
            && abs(popRect.width - 340) < 0.01 && btnRect.width == 96 && btnRect.height == 28
            && (abs(popRect.minY - (btnRect.maxY + 4)) < 0.01
                || abs(popRect.maxY - (btnRect.minY - 4)) < 0.01)
        let defaultOpenDelayOK = RefHoverController().openDelay >= 0.12 && RefHoverController().openDelay <= 0.14
        let hover = RefHoverController()
        hover.openDelay = 999
        hover.rectProvider = { (btnRect, popRect) }
        var pointer = NSPoint(x: btnRect.midX, y: btnRect.midY)
        hover.pointerLocation = { pointer }
        hover.pointerInBridge = { [weak hover] in
            guard let rects = hover?.rectProvider?() else { return false }
            let p = hover?.pointerLocation?() ?? NSEvent.mouseLocation
            let bridge = rects.button.union(rects.popover).insetBy(dx: -6, dy: -6)
            return bridge.contains(p) && !rects.button.contains(p) && !rects.popover.contains(p)
        }
        // Pointer already on the button when the panel first appears: syncPointer still arms openDelay.
        hover.syncPointer()
        let refDelayOK = !hover.isOpen
        hover.evaluateOpen()
        let refOpenOK = hover.isOpen
        let openDelayOK = defaultOpenDelayOK
        let closeDelayOK = hover.closeDelay >= 0.10 && hover.closeDelay <= 0.15
        hover.setButtonHover(false)
        let refGraceOK = hover.isOpen
        hover.evaluateClose()
        let refImmediateCloseOK = !hover.isOpen
        hover.setButtonHover(true); hover.evaluateOpen()
        hover.setButtonHover(false)
        hover.setPopoverHover(true); hover.evaluateClose()
        let refHandoffOK = hover.isOpen
        hover.setButtonHover(false); hover.evaluateClose()
        let refPopoverHoldOK = hover.isOpen
        hover.setPopoverHover(false); hover.evaluateClose()
        let refPopoverCloseOK = !hover.isOpen
        pointer = NSPoint(x: popRect.minX - 3, y: popRect.maxY + 3)
        hover.forceClose()
        hover.setButtonHover(true); hover.evaluateOpen()
        hover.setButtonHover(false); hover.setPopoverHover(false); hover.syncPointer()
        let refBridgeOK = hover.isOpen
        pointer = NSPoint(x: visHover.minX + 10, y: visHover.minY + 10)
        hover.syncPointer()
        let refBridgeExitOK = !hover.isOpen
        pointer = NSPoint(x: btnRect.midX, y: btnRect.midY)
        hover.setButtonHover(true); hover.evaluateOpen()
        hover.clickButton()
        let refClickCloseOK = !hover.isOpen
        hover.syncPointer()
        let refNoReopenOK = !hover.isOpen
        pointer = NSPoint(x: visHover.minX + 10, y: visHover.minY + 10)
        hover.syncPointer()
        pointer = NSPoint(x: btnRect.midX, y: btnRect.midY)
        hover.syncPointer()
        hover.evaluateOpen()
        let refReopenOK = hover.isOpen
        hover.forceClose()
        let refHoverOK = btnPopAligned && refDelayOK && refOpenOK && openDelayOK && closeDelayOK
            && refGraceOK && refImmediateCloseOK && refHandoffOK && refPopoverHoldOK
            && refPopoverCloseOK && refBridgeOK && refBridgeExitOK
            && refClickCloseOK && refNoReopenOK && refReopenOK
        print("[Reference geometry hover / handoff / dismiss] \(refHoverOK ? "PASS" : "FAIL") | aligned=\(btnPopAligned) openDelay=\(String(format: "%.2f", hover.openDelay))s closeDelay=\(String(format: "%.2f", hover.closeDelay))s bridge=\(refBridgeOK) dismiss=\(refImmediateCloseOK && refPopoverCloseOK && refBridgeExitOK) clickNoReopen=\(refNoReopenOK && refReopenOK)")
        if !refHoverOK { failures.append("ref_hover_state") }

        // Outside-click hit test: card and IP are hits, empty desktop is not.
        let g = PanelGeometry()
        let visClick = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let sc = g.solve(mascotTarget: NSPoint(x: 720, y: 462), visible: visClick, cardHeight: 260)
        let cRect = g.cardScreenRect(origin: sc.contentOrigin, cardAbove: sc.cardAbove, cardHeight: 260)
        let mRect = g.mascotScreenRect(origin: sc.contentOrigin, cardAbove: sc.cardAbove, align: sc.mascotAlign)
        let empty = NSPoint(x: visClick.minX + 2, y: visClick.minY + 2)
        let outsideOK = cRect.contains(NSPoint(x: cRect.midX, y: cRect.midY))
            && mRect.contains(NSPoint(x: mRect.midX, y: mRect.midY))
            && !cRect.contains(empty) && !mRect.contains(empty)
        print("[Outside-click collapse · hit test] \(outsideOK ? "PASS" : "FAIL") | cardWidth=\(Int(cRect.width))")
        if !outsideOK { failures.append("outside_click_hit_test") }

        // AppIcon.icns bundled with all sizes and referenced by Info.plist.
        var iconOK = false
        var iconTypes: [String] = []
        if let iconURL = Bundle.main.resourceURL?.appendingPathComponent("AppIcon.icns"),
           let data = try? Data(contentsOf: iconURL), data.count > 1024,
           String(data: data.prefix(4), encoding: .ascii) == "icns" {
            var pos = 8
            while pos + 8 <= data.count {
                let type = String(data: data[pos..<(pos + 4)], encoding: .ascii) ?? ""
                let len = (Int(data[pos + 4]) << 24)
                    | (Int(data[pos + 5]) << 16)
                    | (Int(data[pos + 6]) << 8)
                    | Int(data[pos + 7])
                if len < 8 || pos + len > data.count { break }
                iconTypes.append(type)
                pos += len
            }
            let iconFile = Bundle.main.infoDictionary?["CFBundleIconFile"] as? String
            iconOK = iconTypes.count >= 7 && iconTypes.contains("ic10") && iconFile == "AppIcon"
        }
        print("[AppIcon.icns multi-size bundled] \(iconOK ? "PASS" : "FAIL") | chunks=\(iconTypes.count) types=\(iconTypes.joined(separator: ","))")
        if !iconOK { failures.append("app_icon_missing") }

        // Clear button aligns with the text area; prompt heights adapt to real content.
        let clearAlignOK = ProgressivePanelView.clearButtonLeading
            == ProgressivePanelView.voiceButtonWidth + ProgressivePanelView.inputRowSpacing
            && ProgressivePanelView.clearButtonLeading == 46
        let shortH = ProgressivePanelView.adaptiveHeight(80, max: ProgressivePanelView.optimizedPromptMaxHeight)
        let longH = ProgressivePanelView.adaptiveHeight(900, max: ProgressivePanelView.optimizedPromptMaxHeight)
        let shortOriginalH = ProgressivePanelView.adaptiveHeight(30, max: ProgressivePanelView.originalPromptMaxHeight)
        let longOriginalH = ProgressivePanelView.adaptiveHeight(600, max: ProgressivePanelView.originalPromptMaxHeight)
        let promptHeightAdaptiveOK = clearAlignOK && ProgressivePanelView.optimizedPromptMaxHeight == 420
            && ProgressivePanelView.originalPromptMaxHeight == 140
            && shortH == 80 && longH == 420 && shortOriginalH == 30 && longOriginalH == 140
        print("[Clear alignment and adaptive prompt height] \(promptHeightAdaptiveOK ? "PASS" : "FAIL") | leading=\(Int(ProgressivePanelView.clearButtonLeading))pt short=\(Int(shortH)) long=\(Int(longH))")
        if !promptHeightAdaptiveOK { failures.append("clear_alignment_and_height") }

        // Concise professional placeholder and select-all / voice-caret notifications.
        let copyOK = ProgressivePanelView.placeholderText == "Enter a prompt, press Return to optimize"
            && Notification.Name.potetoSelectAllInput.rawValue == "poteto.selectAllInput"
            && Notification.Name.potetoFocusInput.rawValue == "poteto.focusInput"
            && Notification.Name.potetoVoiceCaretToEnd.rawValue == "poteto.voiceCaretToEnd"
        print("[Placeholder and select-all / caret notifications] \(copyOK ? "PASS" : "FAIL") | placeholder=\(ProgressivePanelView.placeholderText)")
        if !copyOK { failures.append("professional_copy_and_select_all") }

        // Auto-hide input switch: outside clicks collapse only when enabled; IP click always toggles.
        let clickState = AppState(corpus: corpus, engine: engine)
        clickState.hideOnOutsideClick = true
        let hideOn = !clickState.shouldIgnoreOutsideClick()
        let blankHit = !cRect.contains(empty) && !mRect.contains(empty)
        clickState.hideOnOutsideClick = false
        let hideOff = clickState.shouldIgnoreOutsideClick()
        let hideSwitchOK = hideOn && blankHit && hideOff
        print("[Auto-hide input switch] \(hideSwitchOK ? "PASS" : "FAIL") | on=\(hideOn && !hideOff) blankHit=\(blankHit)")
        if !hideSwitchOK { failures.append("hide_on_outside_click_switch") }

        // Voice: system may revise the current segment, but earlier typed text and segments stay untouched.
        func applyVoicePartial(_ text: String, into current: inout String, pending: inout String) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = AppState.voiceTextByReplacingPending("", in: current, pending: pending)
            pending = t.isEmpty ? "" : AppState.voiceAppendJoiner(for: base) + t
            current = base + pending
        }
        func applyVoiceFinal(_ text: String, into current: inout String, pending: inout String) {
            current = AppState.voiceTextByReplacingPending(text, in: current, pending: pending)
            pending = ""
        }
        var shown = "Already typed"
        var pending = ""
        applyVoicePartial("I want", into: &shown, pending: &pending)
        applyVoicePartial("I want to make", into: &shown, pending: &pending)
        applyVoicePartial("I want to design", into: &shown, pending: &pending)
        applyVoiceFinal("I want to build an app", into: &shown, pending: &pending)
        let firstSessionOK = shown == "Already typed I want to build an app"
            && shown.hasPrefix("Already typed") && !shown.contains("I want to design")
        applyVoicePartial("a second", into: &shown, pending: &pending)
        applyVoiceFinal("a second segment", into: &shown, pending: &pending)
        let caret = MultilineInputView.caretAtEndRange(for: shown)
        let voiceRevisionOK = firstSessionOK
            && shown == "Already typed I want to build an app a second segment"
            && caret.location == shown.utf16.count && caret.length == 0
        print("[Voice allows revision · preserves existing text] \(voiceRevisionOK ? "PASS" : "FAIL") | text=\(shown) caret=\(caret.location)")
        if !voiceRevisionOK { failures.append("voice_revision_scoped_to_current_segment") }

        // Pause finalizes a segment and adds ", "; manual/submit/hide do not; Return removes the auto comma.
        func simulateVoiceSegment(_ state: AppState, partial: String, final: String, reason: VoiceInput.StopReason) {
            let v = VoiceInput()
            v.onPartialHandler = { t in state.showVoicePartial(t) }
            v.onFinalHandler = { t, r in state.commitVoiceFinal(t, reason: r) }
            v.isRecording = true
            if !partial.isEmpty { v.onPartialHandler?(partial) }
            v.onFinalHandler?(final, reason)
            _ = v.commitFinalSegment(final)
            v.stop(reason: reason)
        }
        let commaState = AppState(corpus: corpus, engine: engine)
        simulateVoiceSegment(commaState, partial: "first", final: "first requirement", reason: .pause)
        let firstCommaOK = commaState.input == "first requirement, "
        simulateVoiceSegment(commaState, partial: "second", final: "second requirement", reason: .pause)
        let secondCommaOK = commaState.input == "first requirement, second requirement, "
        let shownAfterTwo = commaState.input
        commaState.translate()
        let submitNoCommaOK = commaState.result?.input == "first requirement, second requirement"
        let punctState = AppState(corpus: corpus, engine: engine)
        simulateVoiceSegment(punctState, partial: "", final: "Already punctuated.", reason: .pause)
        let noDoublePunctOK = punctState.input == "Already punctuated."
        let hideState = AppState(corpus: corpus, engine: engine)
        hideState.voice.isRecording = true
        hideState.isCollapsed = true
        let hideNoCommaOK = !hideState.input.hasSuffix(AppState.voicePauseCommaMark)
        let reasonState = VoiceInput()
        var observedReason: VoiceInput.StopReason?
        var observedTail = ""
        reasonState.onFinalHandler = { t, r in observedTail = t; observedReason = r }
        reasonState.isRecording = true
        reasonState.sessionPartial = "paused segment"
        reasonState.stop(reason: .pause)
        let stopReasonOK = observedReason == .pause && observedTail == "paused segment"
        let pauseCommaOK = firstCommaOK && secondCommaOK && submitNoCommaOK
            && noDoublePunctOK && hideNoCommaOK && stopReasonOK
        print("[Voice pause comma and auto-stop] \(pauseCommaOK ? "PASS" : "FAIL") | shown=\(shownAfterTwo) submit=\(commaState.result?.input ?? "") noDoublePunct=\(noDoublePunctOK) hideNoComma=\(hideNoCommaOK) reason=\(stopReasonOK)")
        if !pauseCommaOK { failures.append("voice_pause_comma") }

        // On-device en-US assets may be missing; fall back to Apple cloud recognition instead of failing.
        let fallbackOK = VoiceInput.shouldUseOnDeviceRecognition(preferOnDevice: true, supportsOnDevice: true)
            && !VoiceInput.shouldUseOnDeviceRecognition(preferOnDevice: true, supportsOnDevice: false)
            && !VoiceInput.shouldUseOnDeviceRecognition(preferOnDevice: false, supportsOnDevice: true)
            && !VoiceInput.shouldUseOnDeviceRecognition(preferOnDevice: false, supportsOnDevice: false)
        let enUSOnDevice = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))?.supportsOnDeviceRecognition ?? false
        print("[Voice on-device fallback] \(fallbackOK ? "PASS" : "FAIL") | en-US on-device assets=\(enUSOnDevice) autoFallback=\(!enUSOnDevice)")
        if !fallbackOK { failures.append("voice_on_device_fallback") }

        // Rapid "Ask another..." clicks: monotonic token drives reliable select-all.
        let rapidState = AppState(corpus: corpus, engine: engine)
        let token0 = rapidState.selectAllToken
        for _ in 0..<5 { rapidState.backToInput() }
        let rapidSelectOK = rapidState.selectAllToken == token0 + 5
            && !rapidState.isCollapsed && rapidState.result == nil
            && rapidState.shouldIgnoreOutsideClick()
        print("[Rapid Ask another select-all token] \(rapidSelectOK ? "PASS" : "FAIL") | token=\(rapidState.selectAllToken)")
        if !rapidSelectOK { failures.append("rapid_back_to_input_select_all") }

        // Cold launch auto-show: production shows the panel at bottom right on every launch;
        // the build-fingerprint marker is kept for compatibility and migration checks.
        let suite = "poteto.selftest.firstLaunch.\(UUID().uuidString)"
        let freshSuite = "poteto.selftest.firstLaunch.\(UUID().uuidString)"
        if let fd = UserDefaults(suiteName: suite), let fFresh = UserDefaults(suiteName: freshSuite) {
            fd.set(true, forKey: "poteto.didShowPanelOnFirstLaunch")
            fd.set(true, forKey: "poteto.didShowPanelOnFirstLaunch.v2")
            fd.set(true, forKey: "poteto.didShowPanelOnFirstLaunch.v3")
            let firstOK = AppDelegate.shouldAutoShowPanelOnFirstLaunch(defaults: fd, isPreview: false, buildID: "build-A")
            let secondOK = !AppDelegate.shouldAutoShowPanelOnFirstLaunch(defaults: fd, isPreview: false, buildID: "build-A")
            let reinstallOK = AppDelegate.shouldAutoShowPanelOnFirstLaunch(defaults: fd, isPreview: false, buildID: "build-B")
            let secondReinstallOK = !AppDelegate.shouldAutoShowPanelOnFirstLaunch(defaults: fd, isPreview: false, buildID: "build-B")
            let previewOK = !AppDelegate.shouldAutoShowPanelOnFirstLaunch(defaults: fFresh, isPreview: true, buildID: "build-C")
            let previewNotConsumedOK = AppDelegate.shouldAutoShowPanelOnFirstLaunch(defaults: fFresh, isPreview: false, buildID: "build-C")
            let buildIDOK = AppDelegate.currentBuildID().count == 64
            let gFirst = PanelGeometry()
            let visFirst = CGRect(x: 0, y: 25, width: 1440, height: 875)
            let brTarget = NSPoint(x: visFirst.maxX - gFirst.mascotSize.width / 2 - 12,
                                   y: visFirst.minY + gFirst.mascotSize.height / 2 + 12)
            let brSol = gFirst.solve(mascotTarget: brTarget, visible: visFirst, cardHeight: 260)
            let brRect = gFirst.mascotScreenRect(origin: brSol.contentOrigin,
                                                 cardAbove: brSol.cardAbove, align: brSol.mascotAlign)
            let bottomRightOK = brSol.cardAbove && brSol.mascotAlign == .trailing
                && abs(brRect.maxX - (visFirst.maxX - 12)) <= gFirst.mascotSize.width / 2 + 1
                && brRect.minY >= visFirst.minY - 0.01
            let firstLaunchOK = firstOK && secondOK && reinstallOK && secondReinstallOK
                && previewOK && previewNotConsumedOK && buildIDOK && bottomRightOK
                && fd.bool(forKey: AppDelegate.firstLaunchDefaultsKey)
            print("[First launch auto-show · build fingerprint · bottom right] \(firstLaunchOK ? "PASS" : "FAIL") | new=\(firstOK) restart=\(!secondOK) reinstall=\(reinstallOK) previewFree=\(previewOK && previewNotConsumedOK) fingerprint=\(buildIDOK) bottomRight=\(bottomRightOK)")
            if !firstLaunchOK { failures.append("first_launch_auto_show") }
        }
        UserDefaults.standard.removePersistentDomain(forName: suite)
        UserDefaults.standard.removePersistentDomain(forName: freshSuite)

        // Constraint / invariant requests must be turned into verifiable conditions and per-scenario checks.
        let constraintInput = "During voice input, ensure that already recognized and displayed text is never automatically deleted or overwritten, including continued dictation, pauses, recognition corrections, and system re-recognition, while preserving the original intent and existing functionality."
        let constraintOut = engine.translate(constraintInput)
        let constraintOK = constraintOut.output != constraintInput
            && constraintOut.output.count > constraintInput.count + 100
            && constraintOut.output.contains("continued dictation")
            && constraintOut.output.contains("hard acceptance condition")
            && isCoherentBody(constraintOut.output)
            && citationsReal(constraintOut.citations)
        print("[Constraint single-intent · substantive enhancement] \(constraintOK ? "PASS" : "FAIL") | length=\(constraintInput.count)→\(constraintOut.output.count) citations=\(constraintOut.citations.count)")
        if !constraintOK { failures.append("constraint_substantive_enhancement") }

        // Numbered multi-item lists must enhance every item, not append one tail sentence from a global keyword.
        let listInput = "1. When petting the cat, allow touching its little paw and show the emoji too\n2. On iOS, importing a cat from the photo album cannot open the album picker\n3. Touching the cat's ear gives no response; make touching the head or ear turn or run away\n4. Rename it to \"Look at Your Cat\""
        let listOut = engine.translate(listInput)
        let listBody = listOut.output
        let listOK = listBody.contains("When petting the cat, allow touching its little paw")
            && listBody.contains("On iOS, importing a cat from the photo album")
            && listBody.contains("Touching the cat's ear gives no response")
            && listBody.contains("Look at Your Cat")
            && listBody.contains("Reproduce the reported failure")
            && listBody.contains("trigger area, timing, visible feedback")
            && listBody.contains("exact scope and placement of \"Look at Your Cat\"")
            && listBody.contains("Verify every item above")
            && listBody.contains("\n\n") && !listBody.contains("\n1.") && !listBody.contains("【")
            && listBody.count > listInput.count + 180
            && isCoherentBody(listBody) && citationsReal(listOut.citations)
        print("[Numbered list · per-item enhancement] \(listOK ? "PASS" : "FAIL") | length=\(listInput.count)→\(listBody.count) paragraphs=\(listBody.components(separatedBy: "\n\n").count) citations=\(listOut.citations.count)")
        if !listOK { failures.append("multi_item_per_item_enhancement") }

        // Cmd+C on a selected range in the result area copies plain text; standard Edit menu has Copy.
        let copyRoot = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let copyTV = NSTextView(frame: copyRoot.bounds)
        copyTV.isSelectable = true
        copyTV.string = "Original prompt and optimized prompt"
        copyRoot.addSubview(copyTV)
        copyTV.selectedRange = NSRange(location: 9, length: 8)
        let previousPasteboard = NSPasteboard.general.string(forType: .string)
        let copiedSelection = PanelSelectionCopy.copySelectedText(in: copyRoot)
        let pasteboardOK = copiedSelection == "prompt a"
            && NSPasteboard.general.string(forType: .string) == "prompt a"
        copyTV.selectedRange = NSRange(location: 0, length: 0)
        let emptySelectionOK = PanelSelectionCopy.copySelectedText(in: copyRoot) == nil
        AppDelegate.setupMainMenu()
        let copyItem = NSApp.mainMenu?.items.first?.submenu?.items.first(where: { $0.keyEquivalent == "c" })
        let menuCopyOK = copyItem?.action == #selector(NSTextView.copy(_:))
        let nativeTV = SelectablePromptTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        nativeTV.string = "Original prompt and optimized prompt"
        nativeTV.selectedRange = NSRange(location: 9, length: 8)
        let cmdCEvent = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                         timestamp: 0, windowNumber: 0, context: nil,
                                         characters: "c", charactersIgnoringModifiers: "c",
                                         isARepeat: false, keyCode: 8)
        let nativeShortcutOK = cmdCEvent.map { nativeTV.performKeyEquivalent(with: $0) } ?? false
            && NSPasteboard.general.string(forType: .string) == "prompt a"
        let selectionCopyOK = pasteboardOK && emptySelectionOK && menuCopyOK && nativeShortcutOK
        if let previousPasteboard {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(previousPasteboard, forType: .string)
        }
        print("[Result selection Cmd+C copy] \(selectionCopyOK ? "PASS" : "FAIL") | selection=\(copiedSelection ?? "nil") empty_no_overwrite=\(emptySelectionOK) edit_menu=\(menuCopyOK)")
        if !selectionCopyOK { failures.append("result_selection_copy_shortcut") }

        let ok = failures.isEmpty
        print(ok ? "=== SELFTEST ALL PASS ===" : "=== SELFTEST FAILED: \(failures.joined(separator: ", ")) ===")
        return ok
    }
}

extension RulesBundle {
    func methodologyEntriesFakeWhitelist(corpus: CorpusStore) -> [MethodologyEntry] {
        s1FallbackWhitelist.compactMap { corpus.entry(id: $0) }
    }
}
