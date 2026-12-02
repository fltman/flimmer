import Foundation
import Testing
@testable import SparkKit

@Suite struct CommandPaletteScoreTests {
    @Test func matchKindsAreOrdered() throws {
        let exact = try #require(CommandPalette.score("canvas", in: "Canvas"))
        let prefix = try #require(CommandPalette.score("can", in: "Canvas"))
        let wordPrefix = try #require(CommandPalette.score("list", in: "Shot list"))
        let substring = try #require(CommandPalette.score("anva", in: "Canvas"))
        let fuzzy = try #require(CommandPalette.score("cvs", in: "Canvas"))
        #expect(exact > prefix && prefix > wordPrefix && wordPrefix > substring && substring > fuzzy)
        #expect(CommandPalette.score("xyz", in: "Canvas") == nil)
        #expect(CommandPalette.score("canvasen", in: "Canvas") == nil, "query longer than the candidate")
    }

    @Test func ignoresCaseAndDiacritics() {
        #expect(CommandPalette.score("horspel", in: "Hörspel…") != nil)
        #expect(CommandPalette.score("VARLD", in: "3D-världar…") != nil)
        #expect(CommandPalette.score("rattighet", in: "Rättighetskedja…") != nil)
    }

    @Test func fuzzyPrefersWordStarts() throws {
        // "sl" hits S·hot L·ist at two word starts, but only scattered letters in "Tidslinje".
        let initials = try #require(CommandPalette.score("sl", in: "Shot list"))
        let buried = try #require(CommandPalette.score("sl", in: "Tidslinje"))
        #expect(buried > initials, "a contiguous substring still beats initials")
        let ph = try #require(CommandPalette.score("ph", in: "Prompthistorik"))
        let pk = try #require(CommandPalette.score("pk", in: "Prompthistorik"))
        #expect(ph > pk, "substring beats scattered letters")
        let voiceOver = try #require(CommandPalette.score("vo", in: "Voice-over…"))
        let comments = try #require(CommandPalette.score("vo", in: "Visa kommentarer på canvasen"))
        #expect(voiceOver > comments)
    }

    @Test func keywordsAndSeveralWords() throws {
        let item = PaletteItem(id: "tool.voiceover", title: "Voice-over…", subtitle: "Ljud och animatic",
                               keywords: ["berättarröst", "speaker", "tts"])
        let title = try #require(CommandPalette.score("voice", item: item))
        let keyword = try #require(CommandPalette.score("speaker", item: item))
        let subtitle = try #require(CommandPalette.score("ljud", item: item))
        #expect(title > keyword && keyword > subtitle)
        #expect(CommandPalette.score("voice tts", item: item) != nil, "each word may match a different field")
        #expect(CommandPalette.score("voice export", item: item) == nil, "every word must match")
        #expect(CommandPalette.score("   ", item: item) == 0)
        // Long keyword texts (a shot's description) match as substrings only, never letter by letter.
        let shot = PaletteItem(id: "shot.1", kind: .shot, title: "Shot 4", subtitle: "Scen 2",
                               keywords: ["Anna kliver ut i staden för första gången"])
        #expect(CommandPalette.score("staden", item: shot) != nil)
        #expect(CommandPalette.score("akus", item: shot) == nil)
    }
}

@Suite struct CommandPaletteRankTests {
    let items = [
        PaletteItem(id: "mode.canvas", title: "Canvas", keywords: ["vy"], shortcut: "⌘1"),
        PaletteItem(id: "mode.shotList", title: "Shot list", keywords: ["vy", "shotlista"], shortcut: "⌘3"),
        PaletteItem(id: "mode.timeline", title: "Tidslinje", keywords: ["vy", "timeline"], shortcut: "⌘4"),
        PaletteItem(id: "tool.share", title: "Dela med kund…", keywords: ["share", "länk"]),
        PaletteItem(id: "tool.changes", title: "Ändringsspridning…", keywords: ["changes"]),
        PaletteItem(id: "scene.s1", kind: .scene, title: "Canvasbutiken", subtitle: "Story 1"),
        PaletteItem(id: "shot.a", kind: .shot, title: "Shot 1", subtitle: "Canvasbutiken"),
    ]

    @Test func emptyQueryPutsRecentsFirst() {
        let r = CommandPalette.rank(items, query: "", recents: ["tool.share", "gone", "mode.timeline"])
        #expect(r.recentCount == 2)
        #expect(r.items.prefix(3).map(\.id) == ["tool.share", "mode.timeline", "mode.canvas"])
        #expect(r.items.count == items.count, "nothing duplicated, no asset search row")
        #expect(CommandPalette.rank(items, query: "  ").recentCount == 0)
    }

    @Test func bestMatchFirstThenKindOrder() {
        let r = CommandPalette.rank(items, query: "canvas")
        #expect(r.items.map(\.id) == ["mode.canvas", "scene.s1", "shot.a", CommandPalette.assetSearchID])
        #expect(r.recentCount == 0)
        // "shot" is a prefix of both the command and the shot; the command gets a head start.
        #expect(CommandPalette.rank(items, query: "shot").items.prefix(2).map(\.id) == ["mode.shotList", "shot.a"])
    }

    @Test func recentsBreakNearTies() {
        // Both answer to the keyword "vy" equally well; the recently used one wins.
        let plain = CommandPalette.rank(items, query: "vy").items.prefix(3).map(\.id)
        #expect(plain == ["mode.canvas", "mode.shotList", "mode.timeline"])
        let boosted = CommandPalette.rank(items, query: "vy", recents: ["mode.timeline"]).items.first?.id
        #expect(boosted == "mode.timeline")
        // …but a recent weak match does not outrank an exact one.
        #expect(CommandPalette.rank(items, query: "canvas", recents: ["shot.a"]).items.first?.id == "mode.canvas")
    }

    @Test(.swedish) func assetSearchFallback() {
        let none = CommandPalette.rank(items, query: "regnig gata")
        #expect(none.items.map(\.id) == [CommandPalette.assetSearchID])
        #expect(none.items[0].title == "Sök i tillgångar: ”regnig gata”" && none.items[0].kind == .assetSearch)
        #expect(CommandPalette.rank(items, query: "regnig gata", assetSearchFallback: false).items.isEmpty)
    }

    @Test func limitKeepsTheFallbackRow() {
        let many = (0..<100).map { PaletteItem(id: "shot.\($0)", kind: .shot, title: "Shot \($0)") }
        let r = CommandPalette.rank(many, query: "shot", limit: 10)
        #expect(r.items.count == 11 && r.items.last?.id == CommandPalette.assetSearchID)
        #expect(CommandPalette.rank(many, query: "", limit: 10).items.count == 10)
    }

    // 15 (post 33)
    @Test func anUnavailableCommandStaysInThePaletteWithItsReason() {
        let on = PaletteItem(id: "command.group", title: "Gruppera", shortcut: "⌥⌘G")
        var off = PaletteItem(id: "command.ungroup", title: "Dela upp grupp", shortcut: "⌥⇧⌘G")
        off.unavailable = "Markera en grupp först."
        let ranked = CommandPalette.rank([off, on], query: "grupp").items
        #expect(ranked.prefix(2).map(\.id) == ["command.group", "command.ungroup"], "the unavailable row stays, after the available one")
        #expect(ranked[1].unavailable == "Markera en grupp först.")
        // With the same score, what can run comes first; and so with nothing typed.
        var twin = PaletteItem(id: "command.b", title: "Gruppera")
        twin.unavailable = "Du har bara läsrätt i projektet."
        let a = PaletteItem(id: "command.a", title: "Gruppera")
        #expect(CommandPalette.rank([twin, a], query: "gruppera").items.prefix(2).map(\.id) == ["command.a", "command.b"])
        #expect(CommandPalette.rank([twin, a], query: "").items.map(\.id) == ["command.a", "command.b"])
    }
}

@Suite struct RecentListTests {
    @Test func recordMovesToFrontAndCaps() {
        var list = RecentList(capacity: 3)
        for id in ["a", "b", "c", "a", "d"] { list.record(id) }
        #expect(list.ids == ["d", "a", "c"])
        list.record("")
        list.record("x\ny")
        #expect(list.ids == ["d", "a", "c"], "ids that cannot be stored are ignored")
    }

    @Test func roundTripsThroughOneString() {
        var list = RecentList(capacity: 4)
        ["p1", "p2", "p3"].forEach { list.record($0) }
        #expect(RecentList(encoded: list.encoded, capacity: 4) == list)
        #expect(RecentList(encoded: "").ids.isEmpty)
        #expect(RecentList(encoded: "a\na\n\nb\nc", capacity: 2).ids == ["a", "b"], "deduplicated and capped")
    }

    @Test func reopensTheLatestProjectThatStillExists() {
        let list = RecentList(ids: ["deleted", "p2", "p1"])
        #expect(list.first(in: ["p1", "p2", "p3"]) == "p2")
        #expect(list.first(in: ["p9"]) == nil)
    }

    @Test func partitionsRecentAndRest() {
        struct P: Identifiable, Equatable { let id: String }
        let all = ["a", "b", "c", "d", "e"].map(P.init)
        let (recent, rest) = RecentList(ids: ["d", "zz", "b", "a", "e"]).partition(all, limit: 3)
        #expect(recent.map(\.id) == ["d", "b", "a"])
        #expect(rest.map(\.id) == ["c", "e"])
        #expect(RecentList().partition(all).rest == all)
    }
}
