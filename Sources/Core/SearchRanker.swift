import Foundation
import Darwin

/// Full-text search ranking, match highlighting and excerpts for the strip.
///
/// A term matches an item when it is in the item's searchable text (found by ClipStore's FTS index) or
/// starts a word of the item's details (source app, kind). Results are ordered by how well the text
/// matches the whole query, best first; the caller's order (most recent first) breaks ties.
public enum SearchRanker {
    /// Score bands, best first. A phrase match (90–99) always beats a normalized one (80–86), which
    /// always beats words found apart (0–78). Within a band, whole words beat word prefixes beat parts of
    /// words, and nearer, in-order, same-line words beat scattered ones.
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

    /// Filters `items` to those where every term (connecting words aside) matches the text or the details,
    /// ordered by score. `textMatches[i]` holds the ids whose indexed text contains `terms[i]`.
    public static func rank(_ items: [ClipItem], terms: [String], textMatches: [Set<Int64>]) -> [ClipItem] {
        guard !terms.isEmpty, textMatches.count == terms.count else { return items }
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
        for (index, item) in items.enumerated() {
            var textTerms: [String] = []
            var usedDetails = false
            var missing = 0
            var ok = true
            for (i, term) in terms.enumerated() {
                if textMatches[i].contains(item.id) {
                    textTerms.append(term)
                } else if detailsMatches(item)[i] {
                    usedDetails = true
                } else if hasRequired, optional[i] {
                    missing += 1
                } else {
                    ok = false
                    break
                }
            }
            guard ok else { continue }
            var score = textTerms.isEmpty ? detailsOnlyScore : self.score(of: textTerms, bytes: searchableBytes(item))
            if usedDetails { score -= detailsPenalty }
            // A missing connecting word breaks the phrase: cap below the phrase bands.
            if missing > 0 { score = min(score, 78) - 2 * Double(missing) }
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
        score(of: terms, bytes: Array(text.utf8.prefix(scoreScanLimit)))
    }

    static func score(of terms: [String], bytes raw: [UInt8]) -> Double {
        let hay = lowered(raw)
        let phrase = terms.joined(separator: " ")
        let needle = lowered(Array(phrase.utf8))
        if let fit = bestFit(needle, in: hay) {
            return 90 + 6 * fit + (find(Array(phrase.utf8), in: raw, from: 0) != nil ? 1 : 0)
        }
        if terms.count > 1 || needle.contains(where: { !isWordByte($0) && $0 != 0x20 }) {
            let n = normalizedBytes(Array(phrase.utf8))
            if !n.isEmpty, let fit = bestFit(n, in: normalizedBytes(raw)) { return 80 + 6 * fit }
        }
        return 78 * scattered(terms.map { lowered(Array($0.utf8)) }, in: hay)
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

    /// Case-insensitive occurrences of any term in `text`, sorted and merged where they overlap.
    /// Short and connecting words ("to", "and") only count as whole words, so "candy" isn't lit up.
    public static func matchRanges(in text: String, terms: [String], limit: Int = 200) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        for term in terms where !term.isEmpty {
            let wholeOnly = term.count <= 2 || optionalWords.contains(term.lowercased())
            var from = text.startIndex
            while ranges.count < limit, let r = text.range(of: term, options: .caseInsensitive, range: from..<text.endIndex) {
                if !wholeOnly || boundaryFit(r, in: text) == 1 { ranges.append(r) }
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
