import Foundation
import Testing
@testable import SparkKit

/// Collapsed takes without a server (`TakeGroups`): which clips are a group, the chain of takes
/// to its root, the body of each write (collect from old data, switch, ungroup, a new take
/// joining), what a collapsed timeline shows, "take n av m", and the body as it is sent.
@Suite(.swedish) struct TakeGroupTests {
    /// A clip added at second `n` (its createdAt orders the takes).
    static func clip(_ id: String, source: String? = nil, muted: Bool = false, group: String? = nil, active: Bool = false, at n: Int) -> AudioTrack {
        var c = AudioTrack(id: id, duration: 2, trackId: "t1", createdAt: String(format: "2026-11-19T10:00:%02dZ", n))
        c.originalName = id
        c.sourceTrackId = source
        c.muted = muted
        c.takeGroupId = group
        c.takeActive = active
        return c
    }

    /// Old data: the original muted by its first take, and a second take of it heard too.
    static let old: [AudioTrack] = [
        clip("Repliken", muted: true, at: 1),
        clip("Repliken (Jämmer)", source: "Repliken", at: 2),
        clip("Repliken (Jämmer 2)", source: "Repliken", at: 3),
        clip("Annat", at: 4),
    ]

    @Test func theChainGoesToTheRootAndTakesInEveryClipThatReachesIt() {
        // A take of a take: still the same line.
        let clips = Self.old + [Self.clip("Repliken (Jämmer 3)", source: "Repliken (Jämmer 2)", at: 5)]
        let take3 = clips[4]
        #expect(TakeGroups.root(of: take3, in: clips).id == "Repliken")
        #expect(TakeGroups.chain(of: take3, in: clips).map(\.id) == ["Repliken", "Repliken (Jämmer)", "Repliken (Jämmer 2)", "Repliken (Jämmer 3)"])
        #expect(TakeGroups.chain(of: clips[3], in: clips).map(\.id) == ["Annat"])
        #expect(TakeGroups.canCollect(clips[1], in: clips) && !TakeGroups.canCollect(clips[3], in: clips))
    }

    /// The original was deleted (the server set the takes' source to nothing, or the app still
    /// has an id that is gone): each take is its own root, and a take whose source is gone stops there.
    @Test func aRemovedRootLeavesTakesThatStopWhereTheirSourceIsGone() {
        let clips = [Self.clip("Take 1", source: "gone", at: 1), Self.clip("Take 2", source: "Take 1", at: 2), Self.clip("Take 3", source: "gone", at: 3)]
        #expect(TakeGroups.root(of: clips[1], in: clips).id == "Take 1")
        #expect(TakeGroups.chain(of: clips[1], in: clips).map(\.id) == ["Take 1", "Take 2"])
        #expect(TakeGroups.chain(of: clips[2], in: clips).map(\.id) == ["Take 3"])
        // A loop (made-up data) ends too.
        let loop = [Self.clip("a", source: "b", at: 1), Self.clip("b", source: "a", at: 2)]
        #expect(TakeGroups.chain(of: loop[0], in: loop).count >= 1)
    }

    @Test func collectingOldDataWithTwoTakesHeardMakesTheNewestActiveAndSaysSo() throws {
        let collect = try #require(TakeGroups.collect(Self.old[0], in: Self.old))
        #expect(collect.groupId == "Repliken", "the root's id")
        #expect(collect.active.id == "Repliken (Jämmer 2)")
        #expect(collect.body == TakeGroupBody(activeId: "Repliken (Jämmer 2)", members: [
            .init(id: "Repliken", muted: true), .init(id: "Repliken (Jämmer)", muted: true), .init(id: "Repliken (Jämmer 2)", muted: false),
        ], ifActiveId: nil))
        #expect(collect.heardAtOnce.map(\.id) == ["Repliken (Jämmer)", "Repliken (Jämmer 2)"])
        #expect(TakeGroups.heardAtOnceNotice(collect) == "2 takes hördes samtidigt. Nu hörs bara Repliken (Jämmer 2).")
    }

    @Test func collectingWithOneHeardKeepsItAndWithNoneHeardTheNewestStaysMuted() throws {
        var one = Self.old
        one[2].muted = true
        let a = try #require(TakeGroups.collect(one[1], in: one))
        #expect(a.active.id == "Repliken (Jämmer)" && a.heardAtOnce.isEmpty && TakeGroups.heardAtOnceNotice(a) == nil)
        #expect(a.body.members.map(\.muted) == [true, false, true])
        var none = one
        none[1].muted = true
        let b = try #require(TakeGroups.collect(none[0], in: none))
        #expect(b.active.id == "Repliken (Jämmer 2)")
        #expect(b.body.members.allSatisfy { $0.muted }, "nothing starts to sound")
    }

    /// The group as the server keeps it: one active take, every other one muted.
    static let grouped: [AudioTrack] = [
        clip("Repliken", muted: true, group: "Repliken", at: 1),
        clip("Repliken (Jämmer)", source: "Repliken", muted: true, group: "Repliken", at: 2),
        clip("Repliken (Jämmer 2)", source: "Repliken", group: "Repliken", active: true, at: 3),
        clip("Repliken (Jämmer 3)", source: "Repliken", muted: true, group: "Repliken", at: 4),
        clip("Annat", at: 5),
        // A lone clip left with a group id is no group.
        clip("Ensam", group: "kvar", at: 6),
    ]

    @Test func groupsTakeNOfMAndTheirWrites() throws {
        let groups = TakeGroups.groups(in: Self.grouped)
        #expect(groups.map(\.id) == ["Repliken"])
        let g = try #require(groups.first)
        #expect(g.count == 4 && g.activeId == "Repliken (Jämmer 2)" && g.shown.id == "Repliken (Jämmer 2)")
        #expect(g.label(for: g.shown, collapsed: true) == "Repliken (Jämmer 2) · take 3 av 4")
        #expect(g.spoken(g.shown) == "Repliken (Jämmer 2), take 3 av 4, aktiv")
        #expect(g.spoken(g.members[0]) == "Repliken, take 1 av 4, inte aktiv")
        #expect(TakeGroups.canCollect(Self.grouped[1], in: Self.grouped) == false, "already in a group")

        // Switch: one write, the new one heard, the rest muted, the active take seen as ifActiveId.
        #expect(g.activating("Repliken (Jämmer 3)") == TakeGroupBody(activeId: "Repliken (Jämmer 3)", members: [
            .init(id: "Repliken", muted: true), .init(id: "Repliken (Jämmer)", muted: true),
            .init(id: "Repliken (Jämmer 2)", muted: true), .init(id: "Repliken (Jämmer 3)", muted: false),
        ], ifActiveId: "Repliken (Jämmer 2)"))
        #expect(g.activating("Repliken (Jämmer 2)") == nil && g.activating("Annat") == nil)
        #expect(g.neighbour(1)?.id == "Repliken (Jämmer 3)" && g.neighbour(-1)?.id == "Repliken (Jämmer)")
        let last = TakeGroup(id: g.id, members: Self.grouped.prefix(4).map { var c = $0; c.takeActive = c.id == "Repliken (Jämmer 3)"; return c })
        #expect(last.neighbour(1) == nil && last.neighbour(-1)?.id == "Repliken (Jämmer 2)", "no take after the last")
        // Ungroup: every clip leaves with its mute.
        #expect(g.ungrouping == TakeGroupBody(activeId: nil, members: [], released: [
            .init(id: "Repliken", muted: true), .init(id: "Repliken (Jämmer)", muted: true),
            .init(id: "Repliken (Jämmer 2)", muted: false), .init(id: "Repliken (Jämmer 3)", muted: true),
        ], ifActiveId: "Repliken (Jämmer 2)"))
    }

    @Test func aGroupWithoutAnActiveTakeShowsItsNewestMutedAndSaysSo() throws {
        var clips = Self.grouped
        clips.remove(at: 2)   // the active take was deleted
        let g = try #require(TakeGroups.groups(in: clips).first)
        #expect(g.active == nil && g.shown.id == "Repliken (Jämmer 3)" && g.shown.isMutedForAll)
        #expect(g.label(for: g.shown, collapsed: true) == "Repliken (Jämmer 3) · Ingen aktiv take")
        #expect(g.spoken(g.shown) == "Repliken (Jämmer 3), take 3 av 3, ingen aktiv take")
        // Choosing a take makes it heard; nothing else starts to sound.
        #expect(g.activating("Repliken")?.members.map(\.muted) == [false, true, true])
    }

    @Test func aCollapsedGroupShowsOnlyItsShownTake() {
        let groups = TakeGroups.groups(in: Self.grouped)
        let open = TakeGroups.visible(Self.grouped, collapsed: [], groups: groups)
        #expect(open.count == Self.grouped.count)
        let shut = TakeGroups.visible(Self.grouped, collapsed: ["Repliken"], groups: groups)
        #expect(shut.map(\.id) == ["Repliken (Jämmer 2)", "Annat", "Ensam"])
        // The room checks use all clips: a layout of all of them still has every member.
        #expect(TimelineLayout(shots: [], tracks: Self.grouped).audio.count == Self.grouped.count)
    }

    @Test func aNewTakeJoinsItsLinesGroupAsTheActiveTakeAndTheHeardOnesAreNamed() throws {
        // Old data: the whole chain is collected, both heard takes muted.
        let new = Self.clip("Repliken (Jämmer 3)", source: "Repliken", at: 9)
        let a = try #require(TakeGroups.joining(newTake: new.id, original: "Repliken", in: Self.old + [new]))
        #expect(a.groupId == "Repliken")
        #expect(a.body == TakeGroupBody(activeId: new.id, members: [
            .init(id: "Repliken", muted: true), .init(id: "Repliken (Jämmer)", muted: true), .init(id: "Repliken (Jämmer 2)", muted: true),
            .init(id: new.id, muted: false),
        ], ifActiveId: nil))
        #expect(a.silenced.map(\.id) == ["Repliken (Jämmer)", "Repliken (Jämmer 2)"])
        #expect(TakeGroups.silencedNotice(a.silenced.map(\.originalName)) == "2 takes tystades: Repliken (Jämmer) och Repliken (Jämmer 2).")
        // A group: a take of any member joins it, the active take seen is its active one.
        let four = Self.clip("Repliken (Jämmer 4)", source: "Repliken (Jämmer)", at: 10)
        let b = try #require(TakeGroups.joining(newTake: four.id, original: "Repliken (Jämmer)", in: Self.grouped))
        #expect(b.groupId == "Repliken" && b.body.ifActiveId == "Repliken (Jämmer 2)")
        #expect(b.body.members.map(\.id) == ["Repliken", "Repliken (Jämmer)", "Repliken (Jämmer 2)", "Repliken (Jämmer 3)", four.id])
        #expect(b.silenced.map(\.id) == ["Repliken (Jämmer 2)"])
        #expect(TakeGroups.silencedNotice(["Repliken (Jämmer 2)"]) == "Repliken (Jämmer 2) tystades.")
        #expect(TakeGroups.joining(newTake: "x", original: "nowhere", in: Self.grouped) == nil)
    }

    @Test func theBodyIsSentWithItsNullsAndAnAnswerIsRead() throws {
        let body = TakeGroupBody(activeId: nil, members: [], released: [.init(id: "a", muted: true)], ifActiveId: nil)
        let json = try #require(String(data: try JSONEncoder().encode(body), encoding: .utf8))
        #expect(json.contains(#""activeId":null"#) && json.contains(#""ifActiveId":null"#) && json.contains(#""released":[{"#))
        let answer = try JSONDecoder().decode(TakeGroupAnswer.self, from: Data("""
            {"group":{"id":"g","activeId":"b","members":[{"id":"a","muted":true},{"id":"b","muted":false}]},
             "before":{"activeId":null,"members":[],"released":[{"id":"a","muted":true},{"id":"b","muted":false}],"ifActiveId":"b"}}
            """.utf8))
        #expect(answer.group.activeId == "b" && answer.before.ifActiveId == "b" && answer.before.released.count == 2)
        #expect(body.states(groupId: "g")["a"] == TakeClipState(muted: true, takeGroupId: nil, takeActive: false))
        let staleAnswer = APIError.server(status: 409, message: "stale", answer: ServerAnswer(code: "stale"))
        #expect(staleAnswer.isTakeGroupStale && !APIError.server(status: 409, message: "x", answer: ServerAnswer(code: "in_other_group")).isTakeGroupStale)
    }

    /// A clip from the server with the group fields, and one from an older server without them.
    @Test func theClipsJSONHasTheGroupFieldsWhenTheServerSendsThem() throws {
        let new = try JSONDecoder().decode(AudioTrack.self, from: Data(#"{"id":"a","projectId":"p","url":"/a.wav","takeGroupId":"g","takeActive":true}"#.utf8))
        #expect(new.takeGroupId == "g" && new.takeActive == true)
        let older = try JSONDecoder().decode(AudioTrack.self, from: Data(#"{"id":"a","projectId":"p","url":"/a.wav"}"#.utf8))
        #expect(older.takeGroupId == nil && older.takeActive == nil)
        #expect(TakeGroups.groups(in: [older, older]).isEmpty)
        let info = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"takeGroups":true}"#.utf8))
        #expect(info.takeGroups == true)
    }

    @Test func collapsedGroupsAreKeptPerUserAndProject() {
        let defaults = UserDefaults(suiteName: "TakeGroupTests-\(UUID().uuidString)")!
        TakeGroupCollapse.save(["g1", "g2"], userId: "u1", projectId: "p1", defaults: defaults)
        #expect(TakeGroupCollapse.load(userId: "u1", projectId: "p1", defaults: defaults) == ["g1", "g2"])
        #expect(TakeGroupCollapse.load(userId: "u2", projectId: "p1", defaults: defaults).isEmpty)
        #expect(TakeGroupCollapse.load(userId: "u1", projectId: "p2", defaults: defaults).isEmpty)
        TakeGroupCollapse.save([], userId: "u1", projectId: "p1", defaults: defaults)
        #expect(defaults.object(forKey: TakeGroupCollapse.key(userId: "u1", projectId: "p1")) == nil)
    }

    /// A deleted take put back by ⌘Z goes back in its group (the upload put it in none).
    @Test func anUndoneDeleteRejoinsItsGroup() throws {
        var clips = Self.grouped.filter { $0.id != "Repliken (Jämmer 2)" }
        let deleted = DeletedAudioClip(Self.grouped[2], name: "Repliken (Jämmer 2).wav")
        var back = Self.clip("Repliken (Jämmer 2)", source: "Repliken", at: 3)   // as the upload made it: in no group
        back.muted = false
        clips.append(back)
        let writes = DeletedAudioRestore.rejoining([(clip: deleted, id: back.id)], in: clips)
        let write = try #require(writes.first)
        #expect(writes.count == 1 && write.groupId == "Repliken")
        #expect(write.body.activeId == "Repliken (Jämmer 2)" && write.body.ifActiveId == nil, "it was active and the group has none now")
        #expect(write.body.members.map(\.id) == ["Repliken", "Repliken (Jämmer)", "Repliken (Jämmer 3)", "Repliken (Jämmer 2)"])
        #expect(write.body.members.map(\.muted) == [true, true, true, false])
        // Another take was made active meanwhile: the one put back is muted, not active.
        clips[1].takeActive = true
        clips[1].muted = false
        let again = try #require(DeletedAudioRestore.rejoining([(clip: deleted, id: back.id)], in: clips).first)
        #expect(again.body.activeId == "Repliken (Jämmer)" && again.body.members.last == .init(id: back.id, muted: true))
    }
}
