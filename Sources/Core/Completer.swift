import Foundation

/// Inline completion for the search field: finishes the word being typed from words in your history,
/// `/kind` aliases, `@app` names and `#tags`. Sensitive items never contribute words.
public struct Completer: Sendable {
    /// Lowercased word → (form to show, score). Score favours words in many items and in recent ones.
    private let words: [String: (display: String, score: Double)]
    private let sortedKeys: [String]
    private let apps: [String: Double]
    private let tags: [String: Double]

    static let minPrefix = 2
    static let wordLength = 3...32
    /// Words are taken from this much of each item's text.
    static let scanLimit = 2000

    public init(items: [ClipItem]) {
        var words: [String: (display: String, score: Double)] = [:]
        var apps: [String: Double] = [:]
        var tags: [String: Double] = [:]
        // `items` is newest first; weight decays with age so recent words win ties in frequency.
        for (rank, item) in items.enumerated() {
            let weight = 1 + 1 / (1 + Double(rank) / 100)
            if let app = item.sourceAppName?.split(separator: " ").first.map({ $0.lowercased() }), app.count >= Self.minPrefix {
                apps[app, default: 0] += weight
            }
            for tag in item.tags { tags[tag.lowercased(), default: 0] += weight }
            guard !item.isSensitive else { continue }
            var seen = Set<String>()
            let fields = [item.title, item.linkTitle, item.text.map { String($0.prefix(Self.scanLimit)) }, item.ocrText.map { String($0.prefix(Self.scanLimit)) }]
            for field in fields.compactMap({ $0 }) {
                for token in field.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }) {
                    guard Self.wordLength.contains(token.count), token.contains(where: \.isLetter) else { continue }
                    let key = token.lowercased()
                    guard seen.insert(key).inserted else { continue }
                    if let existing = words[key] {
                        words[key] = (existing.display, existing.score + weight)
                    } else {
                        words[key] = (String(token), weight) // first seen is the newest spelling
                    }
                }
            }
        }
        self.words = words
        self.sortedKeys = words.keys.sorted()
        self.apps = apps
        self.tags = tags
    }

    /// The text to append to `query` to finish its last token, or nil when there's nothing to suggest.
    public func suffix(for query: String) -> String? {
        guard let last = query.last, !last.isWhitespace else { return nil }
        let token = query.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
        let body = String(token.dropFirst())
        switch token.first {
        case "/":
            guard body.count >= 1 else { return nil }
            let lower = body.lowercased()
            let aliases = SearchQuery.kindAliases.flatMap(\.1) + ["secret", "sensitive"]
            guard let alias = aliases.first(where: { $0.hasPrefix(lower) && $0 != lower }) else { return nil }
            return String(alias.dropFirst(lower.count))
        case "@": return best(in: apps, prefix: body)
        case "#": return best(in: tags, prefix: body)
        default: return completeWord(token)
        }
    }

    private func best(in scores: [String: Double], prefix: String) -> String? {
        let lower = prefix.lowercased()
        guard !lower.isEmpty else { return nil }
        let hit = scores.filter { $0.key.hasPrefix(lower) && $0.key != lower }.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }
        return hit.map { String($0.key.dropFirst(lower.count)) }
    }

    private func completeWord(_ token: String) -> String? {
        let lower = token.lowercased()
        guard lower.count >= Self.minPrefix else { return nil }
        // Binary search for the first key with this prefix, then take the best-scoring one in that run.
        var lo = 0, hi = sortedKeys.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sortedKeys[mid] < lower { lo = mid + 1 } else { hi = mid }
        }
        var best: (key: String, score: Double)?
        var i = lo
        while i < sortedKeys.count, sortedKeys[i].hasPrefix(lower) {
            let key = sortedKeys[i]
            if key != lower, let w = words[key], w.score > (best?.score ?? 0) { best = (key, w.score) }
            i += 1
        }
        guard let best, let display = words[best.key]?.display else { return nil }
        return String(display.dropFirst(token.count))
    }
}
