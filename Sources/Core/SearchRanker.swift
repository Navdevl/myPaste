import Foundation

/// Full-text search ranking, match highlighting and excerpts for the strip.
///
/// A term matches an item when it is in the item's searchable text (found by ClipStore's FTS index) or
/// starts a word of the item's details (source app, kind). Results are ordered by how well the text
/// matches the whole query, best first; the caller's order (most recent first) breaks ties.
public enum SearchRanker {
    /// Match quality, best first. Raw values are scores; a term satisfied only by the item's details
    /// costs `detailsPenalty`, so such items sit just below pure text matches of the same tier.
    public enum Tier: Int, Comparable, Sendable {
        case exactCase = 50      // "odd even" as typed
        case exact = 40          // "ODD Even"
        case normalized = 30     // "odd_even", "oddEven", "odd-even"
        case sameLine = 20       // "odd or even" on one line, in order
        case anywhere = 10       // every term somewhere
        case detailsOnly = 5     // every term matched the item's details, none its text

        public static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
    }

    static let detailsPenalty = 5
    /// Scoring looks at this much of an item's text; the FTS index still finds matches beyond it.
    static let scoreScanLimit = 200_000

    public static func terms(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Filters `items` to those where every term matches the text or the details, ordered by score.
    /// `textMatches[i]` holds the ids whose indexed text contains `terms[i]`.
    public static func rank(_ items: [ClipItem], terms: [String], textMatches: [Set<Int64>]) -> [ClipItem] {
        guard !terms.isEmpty, textMatches.count == terms.count else { return items }
        var scored: [(score: Int, index: Int, item: ClipItem)] = []
        for (index, item) in items.enumerated() {
            var textTerms: [String] = []
            var usedDetails = false
            var ok = true
            for (i, term) in terms.enumerated() {
                if textMatches[i].contains(item.id) {
                    textTerms.append(term)
                } else if detailsMatch(item, term) {
                    usedDetails = true
                } else {
                    ok = false
                    break
                }
            }
            guard ok else { continue }
            let tier = textTerms.isEmpty ? .detailsOnly : self.tier(of: textTerms, in: searchableText(item))
            scored.append((tier.rawValue - (usedDetails ? detailsPenalty : 0), index, item))
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
        return scored.map(\.item)
    }

    // MARK: Details

    /// Words describing the item rather than its content: source app (name and bundle id) and kind.
    public static func details(_ item: ClipItem) -> [String] {
        let raw = [item.sourceAppName, item.sourceBundleID, item.kind.label, item.kind.rawValue].compactMap { $0 }
        return raw.flatMap { $0.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    }

    /// A details match needs 2+ characters and must start a word, so "ack" doesn't match Slack.
    static func detailsMatch(_ item: ClipItem, _ term: String) -> Bool {
        let t = term.lowercased()
        guard t.count >= 2 else { return false }
        return details(item).contains { $0.hasPrefix(t) }
    }

    // MARK: Scoring

    /// The same fields ClipStore indexes for full-text search.
    public static func searchableText(_ item: ClipItem) -> String {
        let label = item.sensitiveReason.flatMap(SensitiveDetector.Reason.init(rawValue:))?.label
        let files = item.filePaths.map { ($0 as NSString).lastPathComponent }
        let fields = [item.title, item.text.map { String($0.prefix(scoreScanLimit)) }, item.ocrText, item.linkTitle, label]
        return (fields.compactMap { $0 } + files + item.tags.map { "#" + $0 }).joined(separator: "\n")
    }

    public static func tier(of terms: [String], in text: String) -> Tier {
        let phrase = terms.joined(separator: " ")
        if text.contains(phrase) { return .exactCase }
        if text.range(of: phrase, options: .caseInsensitive) != nil { return .exact }
        if terms.count > 1 || phrase.contains(where: { !$0.isLetter && !$0.isNumber }) {
            let n = normalized(phrase)
            if !n.isEmpty, normalized(text).contains(n) { return .normalized }
        }
        if terms.count > 1, text.split(separator: "\n", omittingEmptySubsequences: true).contains(where: { inOrder(terms, in: $0) }) {
            return .sameLine
        }
        return .anywhere
    }

    /// Lowercase words separated by single spaces; camelCase and `_ - . /` count as word breaks.
    public static func normalized(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        var prev: Character?
        var pendingSpace = false
        for c in s {
            if c.isLetter || c.isNumber {
                if let p = prev, p.isLowercase, c.isUppercase { pendingSpace = true }
                if pendingSpace, !out.isEmpty { out.append(" ") }
                pendingSpace = false
                out.append(contentsOf: c.lowercased())
            } else {
                pendingSpace = true
            }
            prev = c
        }
        return out
    }

    static func inOrder<S: StringProtocol>(_ terms: [String], in line: S) -> Bool {
        var from = line.startIndex
        for term in terms {
            guard let r = line.range(of: term, options: .caseInsensitive, range: from..<line.endIndex) else { return false }
            from = r.upperBound
        }
        return true
    }

    // MARK: Highlighting

    /// Case-insensitive occurrences of any term in `text`, sorted and merged where they overlap.
    public static func matchRanges(in text: String, terms: [String], limit: Int = 200) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        for term in terms where !term.isEmpty {
            var from = text.startIndex
            while ranges.count < limit, let r = text.range(of: term, options: .caseInsensitive, range: from..<text.endIndex) {
                ranges.append(r)
                from = r.upperBound
            }
        }
        ranges.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<String.Index>] = []
        for r in ranges {
            if let last = merged.last, r.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                merged.append(r)
            }
        }
        return merged
    }

    /// The part of `text` worth showing for a search: from `contextBefore` lines above the line matching
    /// the most terms, and on a long line from just before the match ("…" marks the cut). nil when the
    /// match is already within the first `visibleChars` characters, so the card can show the text as is.
    public static func excerpt(of text: String, terms: [String], contextBefore: Int = 2, visibleChars: Int = 300) -> String? {
        guard !terms.isEmpty else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var best: (line: Int, hits: Int)?
        for (i, line) in lines.enumerated() {
            let hits = terms.reduce(0) { $0 + (line.range(of: $1, options: .caseInsensitive) != nil ? 1 : 0) }
            if hits > (best?.hits ?? 0) { best = (i, hits) }
            if hits == terms.count { break }
        }
        guard let best else { return nil }
        let start = max(0, best.line - contextBefore)
        let out = lines[start...].joined(separator: "\n")
        // Where the matching line begins inside `out`, then the first term on it.
        let lineOffset = lines[start..<best.line].reduce(0) { $0 + $1.count + 1 }
        let lineStart = out.index(out.startIndex, offsetBy: lineOffset)
        let match = terms.compactMap { out.range(of: $0, options: .caseInsensitive, range: lineStart..<out.endIndex) }
            .min { $0.lowerBound < $1.lowerBound }
        guard let match else { return start > 0 ? out : nil }
        if out.distance(from: out.startIndex, to: match.lowerBound) <= visibleChars { return start > 0 ? out : nil }
        // Long line: cut to a word boundary about 60 characters before the match.
        var cut = out.index(match.lowerBound, offsetBy: -60, limitedBy: lineStart) ?? lineStart
        if cut > lineStart, let space = out[cut..<match.lowerBound].firstIndex(where: \.isWhitespace) { cut = out.index(after: space) }
        return (cut > lineStart ? "…" : "") + out[cut...]
    }
}
