import Foundation
import SQLite3
import CryptoKit

// MARK: - Read-only bundled English corpus: SQLite3 C API + file: URI mode=ro + SHA-256 + FTS5 BM25.

final class CorpusStore {
    private var db: OpaquePointer?
    let path: String
    private(set) var entryCount: Int = 0
    private(set) var sha256Verified: Bool = false
    private(set) var expectedSHA256: String = ""

    init?(resourceURL: URL, manifestURL: URL? = nil) {
        self.path = resourceURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            fputs("[Poteto] corpus.sqlite missing; refusing to create an empty database\n", stderr)
            return nil
        }
        if let manifestURL = manifestURL,
           let data = try? Data(contentsOf: manifestURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let sha = (obj["sha256"] as? String) ?? ((obj["corpus"] as? [String: Any])?["sha256"] as? String) {
            expectedSHA256 = sha
            guard let dbData = try? Data(contentsOf: resourceURL) else { return nil }
            let actual = SHA256.hash(data: dbData)
                .map { String(format: "%02x", $0) }.joined()
            sha256Verified = (actual.lowercased() == sha.lowercased())
            if !sha256Verified {
                fputs("[Poteto] library_corrupt: corpus.sqlite SHA-256 differs from manifest (expected \(sha), actual \(actual)); refusing to launch\n", stderr)
                sqlite3_close(db); db = nil
                return nil
            }
        }
        let uri = "file:\(path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)?mode=ro"
        if sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) != SQLITE_OK {
            fputs("[Poteto] failed to open corpus.sqlite read-only\n", stderr)
            sqlite3_close(db); db = nil
            return nil
        }
        sqlite3_busy_timeout(db, 2000)
        entryCount = scalarInt("SELECT count(*) FROM methodology_entries WHERE status='active' AND deleted_at IS NULL") ?? 0
    }

    deinit { if let db = db { sqlite3_close(db) } }

    private func scalarInt(_ sql: String) -> Int? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : nil
    }

    private let selectColumns = "id, source_repo, source_type, title, english_quote, editor_note, source_url, first_hand_page, license, attribution, status, display_badge"

    func entry(id: String) -> MethodologyEntry? {
        let sql = "SELECT \(selectColumns) FROM methodology_entries WHERE id=? AND status='active' AND deleted_at IS NULL LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readEntry(stmt)
    }

    private func col(_ stmt: OpaquePointer?, _ i: Int32) -> String? {
        guard let p = sqlite3_column_text(stmt, i) else { return nil }
        return String(cString: p)
    }

    private func readEntry(_ stmt: OpaquePointer?) -> MethodologyEntry {
        MethodologyEntry(
            id: col(stmt, 0) ?? "",
            sourceRepo: col(stmt, 1) ?? "",
            sourceType: col(stmt, 2) ?? "",
            title: col(stmt, 3) ?? "",
            englishQuote: col(stmt, 4) ?? "",
            editorNote: col(stmt, 5) ?? "",
            sourceUrl: col(stmt, 6) ?? "",
            firstHandPage: col(stmt, 7),
            license: col(stmt, 8) ?? "UNDECLARED",
            attribution: col(stmt, 9) ?? "",
            status: col(stmt, 10),
            displayBadge: col(stmt, 11)
        )
    }

    /// English word tokens, prefixes and adjacent-word bigrams matching the bundled search_tokens.
    static func searchTokens(for text: String) -> String {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        var tokens: [String] = []
        for w in words where w.count >= 2 {
            tokens.append(w)
            for n in 3...5 where w.count > n { tokens.append(String(w.prefix(n))) }
        }
        for (a, b) in zip(words, words.dropFirst()) { tokens.append("\(a)_\(b)") }
        return tokens.joined(separator: " ")
    }

    /// FTS5 BM25 recall over English tokens; query becomes an OR expression.
    func search(query: String, limit: Int = 8) -> [(MethodologyEntry, Double)] {
        let tokens = Self.searchTokens(for: query)
            .split(separator: " ").map { "\"\(String($0))\"" }
        guard !tokens.isEmpty else { return [] }
        let match = tokens.prefix(60).joined(separator: " OR ")
        let sql = """
        SELECT m.\(selectColumns.replacingOccurrences(of: ", ", with: ", m.")), bm25(entry_fts) AS rank
        FROM entry_fts JOIN methodology_entries m ON m.rowid = entry_fts.rowid
        WHERE entry_fts MATCH ? AND m.status='active' AND m.deleted_at IS NULL
        ORDER BY rank LIMIT ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            if let c = sqlite3_errmsg(db) { fputs("[Poteto] FTS5: \(String(cString: c))\n", stderr) }
            return []
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, match, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_int(stmt, 2, Int32(limit))
        var out: [(MethodologyEntry, Double)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let e = readEntry(stmt)
            let score = -sqlite3_column_double(stmt, 12)
            out.append((e, score))
        }
        return out
    }

    func allEntries() -> [MethodologyEntry] {
        let sql = "SELECT \(selectColumns) FROM methodology_entries WHERE status='active' AND deleted_at IS NULL"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [(MethodologyEntry)] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(readEntry(stmt)) }
        return out
    }

    /// English token recall self-check.
    func tokenRecall(words: [String]) -> [String: Int] {
        var res: [String: Int] = [:]
        for w in words {
            let sql = "SELECT count(*) FROM entry_fts WHERE entry_fts MATCH ?"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, "\"\(w)\"", -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                res[w] = sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
                sqlite3_finalize(stmt)
            } else { res[w] = 0 }
        }
        return res
    }
}
