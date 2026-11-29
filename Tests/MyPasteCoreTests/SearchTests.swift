import Foundation
import Testing
@testable import MyPasteCore

@Suite struct SearchRankerTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mypaste-search-\(UUID().uuidString)")
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// Inserts texts oldest first, so the store's recency order is the reverse of `texts`.
    private func store(_ texts: [(String, String?)]) throws -> (ClipStore, [ClipItem]) {
        let store = try ClipStore(directory: dir)
        for (i, (text, app)) in texts.enumerated() {
            _ = try store.insert(NewCapture(kind: .text, text: text, sourceBundleID: app.map { "com.example.\($0.lowercased())" },
                                            sourceAppName: app, contentHash: "h\(i)"),
                                 sensitiveTTL: nil, now: t0.addingTimeInterval(Double(i)))
        }
        return (store, try store.allItems())
    }

    private func search(_ store: ClipStore, _ items: [ClipItem], _ query: String) throws -> [String] {
        let terms = SearchRanker.terms(query)
        return SearchRanker.rank(items, terms: terms, textMatches: try store.termMatches(terms)).compactMap(\.text)
    }

    @Test func exactPhraseBeatsLooserMatches() throws {
        // Inserted so the best match is the oldest: ranking, not recency, must put it first.
        let (store, items) = try store([
            ("func odd even(n)", nil),
            ("isOddEven(n)", nil),
            ("ODD EVEN table", nil),
            ("check odd or even here", nil),
            ("odd_even_split", nil),
            ("even before odd", nil),
            ("evens only", nil),
        ])
        #expect(try search(store, items, "odd even") == [
            "func odd even(n)",     // exact, same case
            "ODD EVEN table",       // exact, any case
            "odd_even_split",       // normalized: _ is a word break (newer than isOddEven, so first on a tie)
            "isOddEven(n)",         // normalized: camelCase is a word break
            "check odd or even here", // same line, in order
            "even before odd",      // both words, wrong order
        ])
    }

    @Test func dearTomAndJerry() throws {
        // Inserted so recency would put the weakest matches first.
        let texts = [
            "dear tom and jerry",                  // 0 exact, whole words, same case
            "Dear Tom and Jerry, see you",         // 1 exact phrase, any case
            "dear tom and jerrys",                 // 2 phrase, but the last word runs on
            "Dear Tom, and Jerry",                 // 3 same words, punctuation between
            "dear tom said hi and jerry laughed",  // 4 two-word part: "dear tom"
            "Tom and Jerry, my dear",              // 5 three-word part: "tom and jerry"
            "Tom & Jerry, dear",                   // 6 no "and": still found, below
            "tomorrow candy jerrycan dearest",     // 7 only parts of words
        ]
        let (store, items) = try store(texts.reversed().map { ($0, nil) })
        let hits = try search(store, items, "dear tom and jerry")
        #expect(Array(hits.prefix(4)) == Array(texts.prefix(4)))
        #expect(hits.count == texts.count)
        #expect(hits.firstIndex(of: texts[5])! < hits.firstIndex(of: texts[4])!) // longer part first
        #expect(hits.last == texts[7])                                          // "c-and jerry-can" isn't a part
    }

    @Test func wholePhraseThenPartsThenWordsApart() throws {
        let texts = [
            "so the account opens tomorrow",          // 0 whole phrase
            "check if account opens on time",          // 1 part "account opens", other words here too
            "the account was frozen",                  // 2 part "the account", no "opens"
            "account opens soon",                      // 3 part "account opens", no "the"
            "opens up the shared account",             // 4 every word, apart
            "nothing about it, just an account",       // 5 one word only: not shown
        ]
        let (store, items) = try store(texts.reversed().map { ($0, nil) })
        let hits = try search(store, items, "the account opens")
        #expect(hits.first == texts[0])
        #expect(hits.firstIndex(of: texts[1])! < hits.firstIndex(of: texts[3])!) // all words beat a part alone
        for part in [texts[1], texts[2], texts[3]] { #expect(hits.firstIndex(of: part)! < hits.firstIndex(of: texts[4])!) }
        #expect(hits.last == texts[4])
        #expect(!hits.contains(texts[5]))
    }

    @Test func punctuatedPhraseSitsJustBelowTheCleanOne() throws {
        let (store, items) = try store([("account_opens fast", nil), ("account opens fast", nil), ("account is open", nil)])
        #expect(try search(store, items, "account opens") == ["account opens fast", "account_opens fast"])
    }

    @Test func wholeWordsBeatPartsOfWords() throws {
        let (store, items) = try store([("meeting with Tom", nil), ("tomorrow then", nil), ("atomic", nil)])
        #expect(try search(store, items, "tom") == ["meeting with Tom", "tomorrow then", "atomic"])
    }

    @Test func highlightsFollowTheMatchedPhrase() {
        let text = """
        The PR's goal: open a BankingCircle account for the holder.
        Two rules the goal implies
        Intent-first
        1. Name the owner once, when the account is opened
        """
        let terms = ["the", "account", "open"]
        let lit = SearchRanker.highlights(in: text, terms: terms).map { ($0.strong, String(text[$0.range])) }
        // The longest phrase part is strong; other words are light; a lone "the" is never lit.
        #expect(lit.filter(\.0).map(\.1) == ["the account"])
        #expect(lit.filter { !$0.0 }.map(\.1) == ["open", "account", "open"])
        #expect(!lit.contains { $0.1.lowercased() == "the" })
        // The excerpt starts two lines above the phrase, not at the first lone word.
        #expect(SearchRanker.excerpt(of: text, terms: terms)?.hasPrefix("Two rules the goal implies") == true)
    }

    @Test func wholePhraseIsOneStrongHighlight() {
        let text = "So the account opens today; the account was new."
        let lit = SearchRanker.highlights(in: text, terms: ["the", "account", "opens"])
        #expect(lit.map { String(text[$0.range]) } == ["the account opens", "account"])
        #expect(lit.map(\.strong) == [true, false])
    }

    @Test func connectingWordsHighlightOnlyAsWholeWords() {
        let s = "Tom and candy"
        #expect(SearchRanker.matchRanges(in: s, terms: ["and"]).map { String(s[$0]) } == ["and"])
    }

    @Test func recencyBreaksTies() throws {
        let (store, items) = try store([("alpha one", nil), ("alpha two", nil), ("alpha three", nil)])
        #expect(try search(store, items, "alpha") == ["alpha three", "alpha two", "alpha one"])
    }

    @Test func appNameMatchesAsADetail() throws {
        let (store, items) = try store([
            ("naveen said hi in slack", nil),   // both words in the text, wrong order
            ("ping naveen", "Slack"),           // "slack" from the source app
            ("ping naveen", "Mail"),
            ("lunch?", "Slack"),
        ])
        let hits = try search(store, items, "Slack naveen")
        #expect(hits == ["ping naveen", "naveen said hi in slack"])
        // Details alone still match, below text matches.
        #expect(try search(store, items, "slack") == ["naveen said hi in slack", "lunch?", "ping naveen"])
    }

    @Test func detailsMatchWordStartsOnly() {
        let item = ClipItem(id: 1, uuid: "u", kind: .link, text: "x", title: nil, sourceBundleID: "com.tinyspeck.slackmacgap",
                            sourceAppName: "Slack", createdAt: .now, lastUsedAt: .now, byteSize: 0, imageWidth: 0, imageHeight: 0,
                            isSensitive: false, sensitiveReason: nil, expiresAt: nil, contentHash: "h", hasRTF: false,
                            hasHTML: false, hasImage: false, filePaths: [], ocrText: nil, linkTitle: nil,
                            hasLinkImage: false, hasLinkIcon: false, linkFetched: false)
        #expect(SearchRanker.detailsMatch(item, "sla"))
        #expect(SearchRanker.detailsMatch(item, "Link"))
        #expect(SearchRanker.detailsMatch(item, "tinyspeck"))
        #expect(!SearchRanker.detailsMatch(item, "ack"))
        #expect(!SearchRanker.detailsMatch(item, "s"))
    }

    @Test func normalizedSplitsWords() {
        #expect(SearchRanker.normalized("isOddEven") == "is odd even")
        #expect(SearchRanker.normalized("ODD_or-EVEN.txt") == "odd or even txt")
        #expect(SearchRanker.normalized("  a  b ") == "a b")
    }

    @Test func matchRangesMergeAndIgnoreCase() {
        let s = "Odd or even, odd"
        let r = SearchRanker.matchRanges(in: s, terms: ["odd", "od"]).map { String(s[$0]) }
        #expect(r == ["Odd", "odd"])
    }

    @Test func excerptShowsLinesAroundTheMatch() {
        let code = (1...40).map { "line \($0)" }.joined(separator: "\n") + "\nfunc oddOrEven() {}\n" + "tail"
        let e = SearchRanker.excerpt(of: code, terms: ["oddOrEven"])
        #expect(e?.hasPrefix("line 39\nline 40\nfunc oddOrEven()") == true)
        // Already near the top: no excerpt.
        #expect(SearchRanker.excerpt(of: "func odd() {}\nmore", terms: ["odd"]) == nil)
        #expect(SearchRanker.excerpt(of: "nothing here", terms: ["zzz"]) == nil)
    }

    @Test func excerptCutsLongLinesBeforeTheMatch() {
        let long = String(repeating: "word ", count: 200) + "needle at the end"
        let e = SearchRanker.excerpt(of: long, terms: ["needle"])!
        #expect(e.hasPrefix("…"))
        #expect(e.contains("needle at the end"))
        #expect(e.count < 100)
    }
}

@Suite struct CompleterTests {
    private func item(_ id: Int64, _ text: String, app: String? = nil, tags: [String] = [], sensitive: String? = nil) -> ClipItem {
        var i = ClipItem(id: id, uuid: "u\(id)", kind: .text, text: text, title: nil, sourceBundleID: nil, sourceAppName: app,
                         createdAt: .now, lastUsedAt: .now, byteSize: 0, imageWidth: 0, imageHeight: 0,
                         isSensitive: sensitive != nil, sensitiveReason: sensitive, expiresAt: nil, contentHash: "h\(id)",
                         hasRTF: false, hasHTML: false, hasImage: false, filePaths: [], ocrText: nil, linkTitle: nil,
                         hasLinkImage: false, hasLinkIcon: false, linkFetched: false)
        i.tags = tags
        return i
    }

    @Test func completesWordsFromHistory() {
        // Newest first: "navigate" is newer but "Naveen" appears in more items.
        let c = Completer(items: [
            item(1, "navigate to settings"),
            item(2, "ping Naveen"),
            item(3, "Naveen's PR"),
            item(4, "thanks Naveen"),
        ])
        #expect(c.suffix(for: "nav") == "een")       // typed casing kept, rest from history
        #expect(c.suffix(for: "hello navi") == "gate")
        #expect(c.suffix(for: "naveen") == nil)      // already complete
        #expect(c.suffix(for: "n") == nil)           // too short
        #expect(c.suffix(for: "nav ") == nil)        // caret after a space
        #expect(c.suffix(for: "zzz") == nil)
    }

    @Test func recencyWinsWhenFrequencyTies() {
        let c = Completer(items: [item(1, "deploy"), item(2, "depot")])
        #expect(c.suffix(for: "dep") == "loy")
    }

    @Test func sensitiveItemsNeverSuggest() {
        let c = Completer(items: [item(1, "hunter2Secret!", sensitive: "password")])
        #expect(c.suffix(for: "hun") == nil)
    }

    @Test func completesKindsAppsAndTags() {
        let c = Completer(items: [item(1, "x", app: "Slack", tags: ["work"]), item(2, "y", app: "Google Chrome")])
        #expect(c.suffix(for: "/im") == "age")
        #expect(c.suffix(for: "/image") == nil)
        #expect(c.suffix(for: "/sec") == "ret")
        #expect(c.suffix(for: "@sl") == "ack")
        #expect(c.suffix(for: "@goo") == "gle")
        #expect(c.suffix(for: "#wo") == "rk")
        #expect(c.suffix(for: "/") == nil)
    }
}
