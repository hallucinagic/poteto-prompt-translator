import Foundation

// MARK: - Corpus / Rules Models (English Corpus)

struct MethodologyEntry: Codable {
    let id: String
    let sourceRepo: String
    let sourceType: String
    let title: String
    let englishQuote: String
    let editorNote: String
    let sourceUrl: String
    let firstHandPage: String?
    let license: String
    let attribution: String
    let status: String?
    let displayBadge: String?

    enum CodingKeys: String, CodingKey {
        case id, title, license, attribution, status
        case sourceRepo = "source_repo"
        case sourceType = "source_type"
        case englishQuote = "english_quote"
        case editorNote = "editor_note"
        case sourceUrl = "source_url"
        case firstHandPage = "first_hand_page"
        case displayBadge = "display_badge"
    }
}

struct LocalRule: Codable {
    let id: String
    let strategy: String
    let intent: String
    let painTag: String
    let patternRegex: String
    let triggerTerms: [String: Double]
    let expansionTerms: [String: [String]]
    let templateId: String
    let fallbackEntryIds: [String]
    let guardrailIds: [String]
    let priority: Int
    let weight: Double
    let status: String?
    let secondaryEligible: Bool?

    enum CodingKeys: String, CodingKey {
        case id, strategy, intent, priority, weight, status
        case secondaryEligible = "secondary_eligible"
        case painTag = "pain_tag"
        case patternRegex = "pattern_regex"
        case triggerTerms = "trigger_terms"
        case expansionTerms = "expansion_terms"
        case templateId = "template_id"
        case fallbackEntryIds = "fallback_entry_ids"
        case guardrailIds = "guardrail_ids"
    }
}

struct RewriteTemplate: Codable {
    let id: String
    let strategy: String
    let skeleton: String
    let version: Int?
    let status: String?
}

struct Guardrail: Codable {
    let id: String
    let semantics: String
    let status: String?
}

struct ScoringConfig: Codable {
    let baseWeight: [String: Double]
    let domainBonus: [String: DomainBonus]
    let lengthBonus: LengthBonus
    let tieBreak: String?

    struct DomainBonus: Codable {
        let bonus: Double
        let terms: [String]
    }
    struct LengthBonus: Codable {
        let shortMaxChars: Int
        let shortBonus: Double
        let longMinChars: Int
        let longBonus: Double
        enum CodingKeys: String, CodingKey {
            case shortMaxChars = "short_max_chars"
            case shortBonus = "short_bonus"
            case longMinChars = "long_min_chars"
            case longBonus = "long_bonus"
        }
    }
    enum CodingKeys: String, CodingKey {
        case baseWeight = "base_weight"
        case domainBonus = "domain_bonus"
        case lengthBonus = "length_bonus"
        case tieBreak = "tie_break"
    }
}

struct RulesBundle: Codable {
    let scoringConfig: ScoringConfig
    let s1FallbackWhitelist: [String]
    let guardrails: [Guardrail]
    let rewriteTemplates: [RewriteTemplate]
    let localRules: [LocalRule]

    enum CodingKeys: String, CodingKey {
        case scoringConfig = "scoring_config"
        case s1FallbackWhitelist = "s1_fallback_whitelist"
        case guardrails
        case rewriteTemplates = "rewrite_templates"
        case localRules = "local_rules"
    }
}

struct Citation: Identifiable, Equatable, Codable {
    let id: String
    let title: String
    let englishQuote: String
    let editorNote: String
    let sourceUrl: String
    let displayBadge: String
    let mappingNote: String
}

enum EngineMode: String, CaseIterable, Identifiable {
    case local = "Local Quick Rewrite"
    case llm = "LLM Refinement"
    var id: String { rawValue }
}

struct TranslateResult: Identifiable, Equatable {
    let id = UUID()
    let input: String
    let output: String
    let primaryStrategy: String
    let primaryRuleId: String
    let score: Double
    let secondaryStrategy: String?
    let citations: [Citation]
    let noRealHit: Bool
    let engineUsed: String
    let latencyMs: Int
    let warning: String?
    let rejectReasons: [String]
}

struct PerfEvent: Codable {
    let label: String
    let elapsedMs: Double
    let detail: String?
}
