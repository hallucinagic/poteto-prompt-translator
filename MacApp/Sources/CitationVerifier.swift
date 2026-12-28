import Foundation

/// Refinement output citation verification: only whitelisted [[ref:entry_id]] references are accepted,
/// with verbatim English quotes and first-hand source links.
enum CitationVerifier {
    enum RejectReason: String {
        case notInWhitelist = "not_in_whitelist"
        case notFound = "not_found"
        case notActive = "not_active"
        case urlInvalid = "url_invalid"
        case quoteMismatch = "quote_mismatch"
    }

    struct Verified {
        let body: String
        let citations: [Citation]
        let rejectReasons: [String]
        let allRejected: Bool
    }

    static func verify(
        output: String,
        whitelist: [String: MethodologyEntry],
        makeCitation: (MethodologyEntry) -> Citation
    ) -> Verified {
        let pattern = try! NSRegularExpression(pattern: "\\[\\[ref:([^\\]]+)\\]\\]")
        let ns = output as NSString
        let matches = pattern.matches(in: output, range: NSRange(location: 0, length: ns.length))
        var valid: [Citation] = []
        var reasons: [String] = []
        var seen = Set<String>()
        var cleaned = output
        for match in matches.reversed() {
            let id = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            cleaned = (cleaned as NSString).replacingCharacters(in: match.range, with: "") as String
            guard seen.insert(id).inserted else { continue }
            guard let entry = whitelist[id] ?? loadFromCorpus(id) else {
                reasons.append("\(RejectReason.notFound.rawValue):\(id)"); continue
            }
            guard whitelist[id] != nil else {
                reasons.append("\(RejectReason.notInWhitelist.rawValue):\(id)"); continue
            }
            guard entry.status == "active" else {
                reasons.append("\(RejectReason.notActive.rawValue):\(id)"); continue
            }
            guard entry.sourceUrl.hasPrefix("https://") else {
                reasons.append("\(RejectReason.urlInvalid.rawValue):\(id)"); continue
            }
            if let first = valid.first, first.englishQuote != entry.englishQuote {
                reasons.append("\(RejectReason.quoteMismatch.rawValue):\(id)")
            }
            valid.append(makeCitation(entry))
        }
        return Verified(
            body: cleaned.trimmingCharacters(in: .whitespacesAndNewlines),
            citations: Array(valid.prefix(3)),
            rejectReasons: reasons,
            allRejected: !matches.isEmpty && valid.isEmpty
        )
    }

    /// Development-time corpus lookup; production passes an explicit per-turn whitelist.
    private static var sharedCorpus: CorpusStore?
    static func configure(corpus: CorpusStore) { sharedCorpus = corpus }
    private static func loadFromCorpus(_ id: String) -> MethodologyEntry? { sharedCorpus?.entry(id: id) }
}
