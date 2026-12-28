import Foundation
import Security

enum LLMProviderKind: String, CaseIterable, Identifiable {
    case anthropic = "Claude (Anthropic)"
    case openAICompatible = "OpenAI Compatible"
    var id: String { rawValue }
}

/// Keychain only: kSecAttrAccessibleWhenUnlockedThisDeviceOnly; never written to UserDefaults, logs or URLs.
enum KeychainStore {
    private static let service = "com.poteto.prompt-translator-en"

    static func set(_ key: String, for provider: LLMProviderKind) -> Bool {
        _ = delete(for: provider)
        guard let data = key.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func get(for provider: LLMProviderKind) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(for provider: LLMProviderKind) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

struct LLMResult {
    let output: String
    let citedIds: [String]
}

enum LLMError: Error, LocalizedError {
    case noKey
    case badStatus(Int)
    case timeout
    var errorDescription: String? {
        switch self {
        case .noKey: return "Enter your API key first"
        case .badStatus(let c): return "Model service responded with HTTP \(c)"
        case .timeout: return "Request timed out (15s)"
        }
    }
}

/// Direct device-to-provider HTTPS connection, no relay; the system prompt strictly restricts
/// citations to the whitelisted entry IDs and always requires English output.
final class LLMProvider {
    let kind: LLMProviderKind
    let baseURL: String
    let model: String
    private let timeout: TimeInterval = 15

    init(kind: LLMProviderKind, baseURL: String? = nil, model: String? = nil) {
        self.kind = kind
        switch kind {
        case .anthropic:
            self.baseURL = baseURL ?? "https://api.anthropic.com/v1/messages"
            self.model = model ?? "claude-sonnet-4-20250514"
        case .openAICompatible:
            self.baseURL = baseURL ?? "https://api.openai.com/v1/chat/completions"
            self.model = model ?? "gpt-4o-mini"
        }
    }

    func refine(input: String, localResult: TranslateResult, whitelist: [MethodologyEntry]) async throws -> LLMResult {
        guard let key = KeychainStore.get(for: kind), !key.isEmpty else { throw LLMError.noKey }
        let entryLines = whitelist.prefix(8).enumerated().map { i, e in
            "[\(i + 1)] id=\(e.id) | \(e.title) | \(e.englishQuote) | \(e.sourceUrl)"
        }.joined(separator: "\n")
        let system = """
        You are Poteto Prompt Translator. Turn the user's colloquial request into a sharp, executable, verifiable AI prompt written entirely in English.
        Available methodology entries (cite only these entry_ids; never fabricate a source or quote):
        \(entryLines)
        Rules:
        1) Always write the entire output in English, regardless of the language of the user's input. Never translate or mix languages. **Enhance the user's original request**: preserve the target object, actions and real problem, and only add professional specificity, executability and verification guardrails. Never replace it with an unrelated prompt.
        1b) If the user is asking for information (for example, "what is the installation package"), clarify the original question and add the deliverable format, steps and verification method. Do not apply templates such as "go deeper" or "subtract before adding".
        1c) Never force the original sentence into a semantically unrelated template slot, and never turn an additive feature request into a deletion or refactor task. Every enhancement must revolve around the original object and action.
        1d) Perform an "enhanced rewrite", not "original sentence plus generic tail", and not a mechanical requirement split: output one complete prompt organized into 2 to 4 coherent paragraphs separated by blank lines. No numbered lists, no paragraph headings, no meta-field labels such as [Goal], no mention of "methodology", and no citation labels in the body. Identify every requirement accurately and address all of them without collapsing them into generic boilerplate.
        1e) Weave the substantive actions of matched methodology entries (questioning style, execution steps, verification method) naturally into the paragraph flow with no labels or citation notes; provide sources only through [[ref:entry_id]] markers at the end.
        2) Output structure: the enhanced prompt body only.
        3) At the end, mark the entries actually used with [[ref:entry_id]], at most 3.
        4) Never alter an English quote, and never invent a book, post or URL.
        5) If the retrieved entries are irrelevant to the user's question, cite none.
        Use the local quick-rewrite baseline below as a reference. You may enrich it, but keep the professional judgment and verification guardrails: \(localResult.output)
        """
        var request = URLRequest(url: URL(string: baseURL)!)
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any]
        switch kind {
        case .anthropic:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = ["model": model, "max_tokens": 900, "system": system,
                    "messages": [["role": "user", "content": input]]]
        case .openAICompatible:
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            body = ["model": model, "temperature": 0.3,
                    "messages": [["role": "system", "content": system],
                                 ["role": "user", "content": input]]]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw LLMError.badStatus(status) }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let text: String
        switch kind {
        case .anthropic:
            let content = json["content"] as? [[String: Any]] ?? []
            text = content.compactMap { $0["text"] as? String }.joined(separator: "\n")
        case .openAICompatible:
            let choices = json["choices"] as? [[String: Any]] ?? []
            text = ((choices.first?["message"] as? [String: Any])?["content"] as? String) ?? ""
        }
        guard !text.isEmpty else { throw LLMError.badStatus(0) }
        let pattern = try! NSRegularExpression(pattern: "\\[\\[ref:([^\\]]+)\\]\\]")
        let ns = text as NSString
        let ids = pattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
        return LLMResult(output: text, citedIds: ids)
    }
}
