import Foundation
import Darwin

/// Full-text search ranking, match highlighting and excerpts for the strip.
///
/// A term matches an item when it is in the item's searchable text (found by ClipStore's FTS index) or
/// starts a word of the item's details (source app, kind). For "the account opens", results come in bands:
///
/// - Whole phrase, 84–97: "the account opens"; punctuation or `_`/camelCase between the words just below.
/// - Part of the phrase, 52–82: two or more of the words side by side in the typed order ("the account",
///   "account opens"), longer parts first. Shown even when the other words are missing.
/// - Words apart, 0–50: every word present (connecting words may be missing), closer and in order first.
///
/// Within a band, whole words beat parts of words; the caller's order (most recent first) breaks ties.
public enum SearchRanker {
    static let detailsPenalty = 5.0
    static let detailsOnlyScore = 5.0
    /// Scoring looks at this much of an item's text; the FTS index still finds matches beyond it.
    static let scoreScanLimit = 200_000
    /// Word positions are collected from this much text, and at most this many hits per term.
    static let proximityScanLimit = 20_000
    static let maxHitsPerTerm = 16

    /// Connecting words that may be missing from a clip: "dear tom and jerry" still finds "Tom & Jerry, dear".
    static let optionalWords: Set<String> = ["a", "an", "and", "the", "of", "or", "to", "in", "on", "for", "with", "is", "at", "by"]

    public static func terms(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Filters and orders `items` for the query (see the bands above).
    /// `textMatches[i]` holds the ids whose indexed text contains `terms[i]`.
    public static func rank(_ items: [ClipItem], terms: [String], textMatches: [Set<Int64>]) -> [ClipItem] {
        guard !terms.isEmpty, textMatches.count == terms.count else { return items }
        let n = terms.count
        let optional = terms.map { optionalWords.contains($0.lowercased()) }
        let hasRequired = optional.contains(false)
        // Few distinct app/kind combinations exist, so match each against the terms once.
        var detailsHits: [DetailsKey: [Bool]] = [:]
        func detailsMatches(_ item: ClipItem) -> [Bool] {
            let key = DetailsKey(app: item.sourceAppName, bundle: item.sourceBundleID, kind: item.kind)
            if let hit = detailsHits[key] { return hit }
            let flags = terms.map { detailsMatch(item, $0) }
            detailsHits[key] = flags
            return flags
        }
        var scored: [(score: Double, index: Int, item: ClipItem)] = []
        var inText = [Bool](repeating: false, count: n)
        var byDetails = [Bool](repeating: false, count: n)
        for (index, item) in items.enumerated() {
            var allPresent = true
            var missing = 0
            for i in 0..<n {
                inText[i] = textMatches[i].contains(item.id)
                byDetails[i] = !inText[i] && detailsMatches(item)[i]
                if inText[i] || byDetails[i] { continue }
                if hasRequired, optional[i] { missing += 1 } else { allPresent = false }
            }
            // Without every word, only a part of the phrase can qualify: two neighbouring words in the text.
            let hasPair = n >= 2 && (0..<(n - 1)).contains { inText[$0] && inText[$0 + 1] }
            guard allPresent || hasPair else { continue }
            // Words the text has to supply, in typed order; words matched by the app or kind drop out.
            let wanted = (0..<n).filter { !byDetails[$0] }
            var score: Double
            if wanted.isEmpty {
                score = detailsOnlyScore
            } else {
                guard let s = self.score(of: wanted.map { terms[$0] }, present: wanted.map { inText[$0] },
                                         bytes: searchableBytes(item), allPresent: allPresent, missing: missing) else { continue }
                score = s
            }
            if byDetails.contains(true) { score -= detailsPenalty }
            scored.append((score, index, item))
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
        return scored.map(\.item)
    }

    // MARK: Details

    private struct DetailsKey: Hashable {
        let app: String?
        let bundle: String?
        let kind: ContentKind
    }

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
    /// UTF-8 bytes of those fields, one per line, without building intermediate Strings.
    static func searchableBytes(_ item: ClipItem) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(min(item.text?.utf8.count ?? 0, scoreScanLimit) + 64)
        func add<S: Sequence>(_ s: S) where S.Element == UInt8 {
            if !out.isEmpty { out.append(0x0A) }
            out.append(contentsOf: s)
        }
        if let s = item.title { add(s.utf8) }
        if let s = item.text { add(s.utf8.prefix(scoreScanLimit)) }
        if let s = item.ocrText { add(s.utf8.prefix(scoreScanLimit)) }
        if let s = item.linkTitle { add(s.utf8) }
        if let label = item.sensitiveReason.flatMap(SensitiveDetector.Reason.init(rawValue:))?.label { add(label.utf8) }
        for path in item.filePaths { add(((path as NSString).lastPathComponent).utf8) }
        for tag in item.tags { add(("#" + tag).utf8) }
        return out
    }

    /// How well `terms` match `text`, 0–99. See the bands above.
    /// Works on lowercased UTF-8 bytes with memmem: String searches with case folding were ~30x slower.
    public static func score(of terms: [String], in text: String) -> Double {
        score(of: terms, present: terms.map { _ in true }, bytes: Array(text.utf8.prefix(scoreScanLimit)),
              allPresent: true, missing: 0) ?? 0
    }

    /// Score in the bands above, or nil when the text has neither a part of the phrase nor every word.
    /// `present[i]` says whether `terms[i]` is in the text at all; `missing` counts absent connecting words.
    static func score(of terms: [String], present: [Bool], bytes raw: [UInt8], allPresent: Bool, missing: Int) -> Double? {
        let n = terms.count
        let hay = lowered(raw)
        var normHay: [UInt8]?
        func normalizedHay() -> [UInt8] {
            if let normHay { return normHay }
            let built = normalizedBytes(raw)
            normHay = built
            return built
        }
        func phraseFit(_ words: ArraySlice<String>) -> (fit: Double, clean: Bool)? {
            let phrase = words.joined(separator: " ")
            if let fit = bestFit(lowered(Array(phrase.utf8)), in: hay) { return (fit, true) }
            let norm = normalizedBytes(Array(phrase.utf8))
            if !norm.isEmpty, words.count > 1 || phrase.contains(where: { !$0.isLetter && !$0.isNumber }),
               let fit = bestFit(norm, in: normalizedHay()) { return (fit, false) }
            return nil
        }

        // Whole phrase.
        if allPresent, missing == 0, let m = phraseFit(terms[...]) {
            if m.clean {
                let phrase = terms.joined(separator: " ")
                return 90 + 6 * m.fit + (find(Array(phrase.utf8), in: raw, from: 0) != nil ? 1 : 0)
            }
            return 84 + 5 * m.fit
        }

        // Part of the phrase: the longest run of neighbouring words, at least two, that touches a word boundary.
        if n >= 2 {
            for k in stride(from: n - 1, through: 2, by: -1) {
                var best: (fit: Double, clean: Bool)?
                for start in 0...(n - k) where present[start..<(start + k)].allSatisfy({ $0 }) {
                    guard let m = phraseFit(terms[start..<(start + k)]), m.fit > 0 else { continue }
                    if best == nil || (m.clean && !best!.clean) || (m.clean == best!.clean && m.fit > best!.fit) { best = m }
                }
                if let best {
                    let length = n > 3 ? 24 * Double(k - 2) / Double(n - 3) : 0
                    let rest = allPresent && missing == 0 ? 2.0 : 0 // the other words are in the clip too
                    return 52 + length + 4 * best.fit + rest - (best.clean ? 0 : 2)
                }
            }
        }

        // Words apart.
        guard allPresent else { return nil }
        let found = zip(terms, present).filter(\.1).map { lowered(Array($0.0.utf8)) }
        guard !found.isEmpty else { return nil }
        return 50 * scattered(found, in: hay) - 2 * Double(missing)
    }

    // MARK: Byte helpers

    /// ASCII lowercase; other bytes (UTF-8 multibyte sequences) pass through unchanged.
    static func lowered(_ b: [UInt8]) -> [UInt8] { b.map { (0x41...0x5A).contains($0) ? $0 | 0x20 : $0 } }

    /// Letters, digits, `_`, and any non-ASCII byte (part of a non-English letter, as far as we can tell).
    static func isWordByte(_ c: UInt8) -> Bool {
        (0x61...0x7A).contains(c) || (0x41...0x5A).contains(c) || (0x30...0x39).contains(c) || c == 0x5F || c >= 0x80
    }

    static func find(_ needle: [UInt8], in hay: [UInt8], from: Int) -> Int? {
        guard !needle.isEmpty, from < hay.count, needle.count <= hay.count - from else { return nil }
        return hay.withUnsafeBytes { h in
            needle.withUnsafeBytes { n in
                memmem(h.baseAddress! + from, hay.count - from, n.baseAddress!, needle.count)
                    .map { UnsafeRawPointer($0) - h.baseAddress! }
            }
        }
    }

    /// 1 whole word(s), 0.6 starts a word, 0.3 ends one, 0 inside one.
    static func fit(at start: Int, length: Int, in hay: [UInt8]) -> Double {
        let starts = start == 0 || !isWordByte(hay[start - 1])
        let end = start + length
        let ends = end == hay.count || !isWordByte(hay[end])
        switch (starts, ends) {
        case (true, true): return 1
        case (true, false): return 0.6
        case (false, true): return 0.3
        default: return 0
        }
    }

    /// Best word-boundary fit among the first `maxHitsPerTerm` occurrences; nil when `needle` doesn't occur.
    static func bestFit(_ needle: [UInt8], in hay: [UInt8]) -> Double? {
        var best: Double?
        var from = 0
        for _ in 0..<maxHitsPerTerm {
            guard let at = find(needle, in: hay, from: from) else { break }
            let f = fit(at: at, length: needle.count, in: hay)
            best = max(best ?? 0, f)
            if f == 1 { break }
            from = at + 1
        }
        return best
    }

    /// The String form of `fit`, for highlight ranges.
    static func boundaryFit<S: StringProtocol>(_ r: Range<S.Index>, in text: S) -> Double {
        func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        let starts = r.lowerBound == text.startIndex || !isWordChar(text[text.index(before: r.lowerBound)])
        let ends = r.upperBound == text.endIndex || !isWordChar(text[r.upperBound])
        switch (starts, ends) {
        case (true, true): return 1
        case (true, false): return 0.6
        case (false, true): return 0.3
        default: return 0
        }
    }

    /// For words found apart: 0–1 from how well each word fits (whole word vs part of one), how close
    /// together they are, whether they're in the typed order and on one line. `terms` and `hay` are lowered bytes.
    static func scattered(_ terms: [[UInt8]], in hay: [UInt8]) -> Double {
        let scan = hay.count > proximityScanLimit ? Array(hay.prefix(proximityScanLimit)) : hay
        var hits: [(start: Int, end: Int, term: Int)] = []
        var fits = [Double](repeating: 0, count: terms.count)
        for (t, term) in terms.enumerated() {
            var from = 0
            for _ in 0..<maxHitsPerTerm {
                guard let at = find(term, in: scan, from: from) else { break }
                hits.append((at, at + term.count, t))
                fits[t] = max(fits[t], fit(at: at, length: term.count, in: scan))
                from = at + 1
            }
        }
        // Parts of words count for something: "jerr" while you're still typing "jerry".
        let coverage = fits.map { 0.35 + 0.65 * $0 }.reduce(0, +) / Double(terms.count)
        guard terms.count > 1 else { return coverage }

        // Smallest window holding one hit of every term (sliding window over hits sorted by start).
        hits.sort { $0.start < $1.start }
        var counts = [Int](repeating: 0, count: terms.count)
        var covered = 0, lo = 0
        var best: (span: Int, lo: Int, hi: Int)?
        for hi in hits.indices {
            if counts[hits[hi].term] == 0 { covered += 1 }
            counts[hits[hi].term] += 1
            while covered == terms.count {
                let span = max(hits[hi].end, hits[lo].end) - hits[lo].start
                if span < (best?.span ?? .max) { best = (span, lo, hi) }
                counts[hits[lo].term] -= 1
                if counts[hits[lo].term] == 0 { covered -= 1 }
                lo += 1
            }
        }
        guard let best else { return coverage * 0.5 } // a term only matched past the scan limit
        let ideal = terms.reduce(0) { $0 + $1.count } + terms.count - 1
        let proximity = min(1, Double(ideal) / Double(max(best.span, 1)))
        var firstOf = [Int](repeating: -1, count: terms.count)
        for h in hits[best.lo...best.hi] where firstOf[h.term] < 0 { firstOf[h.term] = h.start }
        let inOrder = zip(firstOf, firstOf.dropFirst()).allSatisfy { $0 < $1 }
        let start = hits[best.lo].start
        let sameLine = !scan[start..<min(scan.count, start + best.span)].contains(0x0A)
        return 0.5 * coverage + 0.3 * proximity + 0.1 * (inOrder ? 1 : 0) + 0.1 * (sameLine ? 1 : 0)
    }

    /// Lowercase words separated by single spaces; camelCase and `_ - . /` count as word breaks.
    public static func normalized(_ s: String) -> String {
        String(decoding: normalizedBytes(Array(s.utf8)), as: UTF8.self)
    }

    static func normalizedBytes(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var prevLower = false
        var pendingSpace = false
        for c in b {
            let upper = (0x41...0x5A).contains(c)
            let wordish = (0x61...0x7A).contains(c) || upper || (0x30...0x39).contains(c) || c >= 0x80
            if wordish {
                if prevLower, upper { pendingSpace = true }
                if pendingSpace, !out.isEmpty { out.append(0x20) }
                pendingSpace = false
                out.append(upper ? c | 0x20 : c)
                prevLower = (0x61...0x7A).contains(c)
            } else {
                pendingSpace = true
                prevLower = false
            }
        }
        return out
    }

    // MARK: Highlighting

    public struct Highlight: Equatable, Sendable {
        public let range: Range<String.Index>
        /// The phrase (or the longest part of it) that made the clip match, as opposed to a lone word.
        public let strong: Bool
    }

    /// What to light up on a card, in text order. Occurrences of the whole phrase, or else of its longest
    /// part (two or more neighbouring words on a word boundary), are strong; the query's other words are
    /// light. Connecting words ("the", "and") are only lit inside a phrase, unless the query has nothing else.
    public static func highlights(in text: String, terms: [String], limit: Int = 200) -> [Highlight] {
        let words = terms.filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        let strong = phraseOccurrences(in: text, terms: words, limit: limit)
        let onlyConnecting = words.allSatisfy { optionalWords.contains($0.lowercased()) }
        var light: [Range<String.Index>] = []
        for term in words where words.count > 1 && (onlyConnecting || !optionalWords.contains(term.lowercased())) {
            let wholeOnly = term.count <= 2 || optionalWords.contains(term.lowercased())
            var from = text.startIndex
            while light.count < limit, let r = text.range(of: term, options: .caseInsensitive, range: from..<text.endIndex) {
                if (!wholeOnly || boundaryFit(r, in: text) == 1), !strong.contains(where: { $0.overlaps(r) }) { light.append(r) }
                from = r.upperBound
            }
        }
        let all = strong.map { Highlight(range: $0, strong: true) } + light.map { Highlight(range: $0, strong: false) }
        return merged(all.sorted { $0.range.lowerBound < $1.range.lowerBound })
    }

    /// Ranges of `highlights`, strong and light alike.
    public static func matchRanges(in text: String, terms: [String], limit: Int = 200) -> [Range<String.Index>] {
        highlights(in: text, terms: terms, limit: limit).map(\.range)
    }

    /// Occurrences of the longest run of neighbouring query words found in `text`: the whole phrase if it's
    /// there, else every part of the longest length that is. Runs must touch a word boundary ("c-and jerry-can"
    /// doesn't count). A one-word query is its own phrase; short words then only count whole.
    static func phraseOccurrences(in text: String, terms: [String], limit: Int) -> [Range<String.Index>] {
        let n = terms.count
        for k in stride(from: n, through: n == 1 ? 1 : 2, by: -1) {
            var found: [Range<String.Index>] = []
            for start in 0...(n - k) {
                let phrase = terms[start..<(start + k)].joined(separator: " ")
                let wholeOnly = k == 1 && (phrase.count <= 2 || optionalWords.contains(phrase.lowercased()))
                var from = text.startIndex
                while found.count < limit, let r = text.range(of: phrase, options: .caseInsensitive, range: from..<text.endIndex) {
                    let fit = boundaryFit(r, in: text)
                    if wholeOnly ? fit == 1 : (k == 1 || fit > 0), !found.contains(where: { $0.overlaps(r) }) { found.append(r) }
                    from = r.upperBound
                }
            }
            if !found.isEmpty { return found.sorted { $0.lowerBound < $1.lowerBound } }
        }
        return []
    }

    /// Joins overlapping or touching highlights; a join is strong if either side was.
    static func merged(_ sorted: [Highlight]) -> [Highlight] {
        var out: [Highlight] = []
        for h in sorted {
            if let last = out.last, h.range.lowerBound <= last.range.upperBound {
                out[out.count - 1] = Highlight(range: last.range.lowerBound..<max(last.range.upperBound, h.range.upperBound),
                                               strong: last.strong || h.strong)
            } else {
                out.append(h)
            }
        }
        return out
    }

    /// The part of `text` worth showing for a search: from `contextBefore` lines above the best match (the
    /// phrase, or else the first lit word), and on a long line from just before it ("…" marks the cut).
    /// nil when the match is already within the first `visibleChars` characters, so the text shows as is.
    public static func excerpt(of text: String, terms: [String], contextBefore: Int = 2, visibleChars: Int = 300) -> String? {
        let lit = highlights(in: text, terms: terms)
        guard let anchor = (lit.first(where: \.strong) ?? lit.first)?.range else { return nil }
        // Start of the anchor's line, then back `contextBefore` more lines.
        var lineStart = text[..<anchor.lowerBound].lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
        var start = lineStart
        for _ in 0..<contextBefore where start > text.startIndex {
            let before = text.index(before: start) // the newline ending the previous line
            start = text[..<before].lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
        }
        if text.distance(from: start, to: anchor.lowerBound) <= visibleChars {
            return start > text.startIndex ? String(text[start...]) : nil
        }
        // Long line: cut to a word boundary about 60 characters before the match.
        var cut = text.index(anchor.lowerBound, offsetBy: -60, limitedBy: lineStart) ?? lineStart
        if cut > lineStart, let space = text[cut..<anchor.lowerBound].firstIndex(where: \.isWhitespace) { cut = text.index(after: space) }
        lineStart = cut
        return (cut > text.startIndex && text[text.index(before: cut)] != "\n" ? "…" : "") + text[lineStart...]
    }
}
