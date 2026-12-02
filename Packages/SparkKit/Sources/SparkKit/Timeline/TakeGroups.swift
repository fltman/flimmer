import Foundation

// COLLAPSED TAKES (videoproducer `server/src/lib/take-groups.ts`, `server.takeGroups`).
//
// The takes of one line (an original and the takes a sibling made of it) can be a TAKE GROUP:
// clips of the project with the same `takeGroupId`, two or more, at most one of them the
// group's ACTIVE take. The group's id is the root original's id when the app makes it, and an
// opaque label after that (the server has no foreign key on it).
//
// ONLY `muted` DECIDES WHAT IS HEARD. Every member that is not active is muted; the active one
// may be muted too, and then the whole group is silent. The render, the exports' sound, the
// preview and the siblings' mix never read `takeActive`. A group whose active take was deleted
// has none ("Ingen aktiv take") and stays silent.
//
// The server writes a whole group at once (`PUT …/take-groups/:id`, `TakeGroupBody`), and its
// answer's `before` is the body that undoes it. The app always sends `ifActiveId`, the active
// take it saw, so an undo after a colleague's change is refused (409 `stale`) instead of
// writing over it. Collapsed or expanded is a view, per user and project (`TakeGroupCollapse`).

/// A member of a take group in a body: the clip and its mute after the write.
public struct TakeGroupMember: Codable, Sendable, Hashable {
    public var id: String
    public var muted: Bool
    public init(id: String, muted: Bool) { self.id = id; self.muted = muted }
}

/// The body of `PUT /api/projects/:projectId/take-groups/:groupId`: the whole group after the
/// write (`members`, empty dissolves it), the clips that leave it with their mute (`released`),
/// and the active take the client saw (`ifActiveId`, nil for none or no group yet).
public struct TakeGroupBody: Codable, Sendable, Equatable {
    public var activeId: String?
    public var members: [TakeGroupMember]
    public var released: [TakeGroupMember]
    public var ifActiveId: String?

    public init(activeId: String?, members: [TakeGroupMember], released: [TakeGroupMember] = [], ifActiveId: String?) {
        self.activeId = activeId
        self.members = members
        self.released = released
        self.ifActiveId = ifActiveId
    }

    enum CodingKeys: String, CodingKey { case activeId, members, released, ifActiveId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activeId = try c.decodeIfPresent(String.self, forKey: .activeId)
        members = try c.decodeIfPresent([TakeGroupMember].self, forKey: .members) ?? []
        released = try c.decodeIfPresent([TakeGroupMember].self, forKey: .released) ?? []
        ifActiveId = try c.decodeIfPresent(String.self, forKey: .ifActiveId)
    }

    /// `activeId` and `ifActiveId` are always sent, `null` when there is none: the app always
    /// says which active take it saw.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(activeId, forKey: .activeId)
        try c.encode(members, forKey: .members)
        try c.encode(released, forKey: .released)
        try c.encode(ifActiveId, forKey: .ifActiveId)
    }

    /// Each named clip's group state after this body is written: in the group (and active or
    /// not) or out of it, with its mute.
    public func states(groupId: String) -> [String: TakeClipState] {
        var out: [String: TakeClipState] = [:]
        for m in members { out[m.id] = TakeClipState(muted: m.muted, takeGroupId: groupId, takeActive: m.id == activeId) }
        for m in released { out[m.id] = TakeClipState(muted: m.muted, takeGroupId: nil, takeActive: false) }
        return out
    }

    /// Every clip the body names.
    public var clipIds: [String] { members.map(\.id) + released.map(\.id) }
}

/// The server's answer: the group as written, and the body that undoes the write.
public struct TakeGroupAnswer: Decodable, Sendable, Equatable {
    public struct Group: Decodable, Sendable, Equatable {
        public var id: String
        public var activeId: String?
        public var members: [TakeGroupMember]
        public init(id: String, activeId: String?, members: [TakeGroupMember]) { self.id = id; self.activeId = activeId; self.members = members }
    }
    public var group: Group
    public var before: TakeGroupBody

    public init(group: Group, before: TakeGroupBody) { self.group = group; self.before = before }
}

/// A clip's mute and group as a write leaves them (for the app's own list before it reads the
/// timeline again).
public struct TakeClipState: Sendable, Equatable {
    public var muted: Bool
    public var takeGroupId: String?
    public var takeActive: Bool
    public init(muted: Bool, takeGroupId: String?, takeActive: Bool) { self.muted = muted; self.takeGroupId = takeGroupId; self.takeActive = takeActive }
}

public extension AudioTrack {
    mutating func apply(_ state: TakeClipState) {
        muted = state.muted
        takeGroupId = state.takeGroupId
        takeActive = state.takeActive
    }
}

/// One take group as the timeline shows it.
public struct TakeGroup: Sendable, Equatable, Identifiable {
    public let id: String
    /// Oldest first: the original is take 1.
    public let members: [AudioTrack]

    public init(id: String, members: [AudioTrack]) {
        self.id = id
        self.members = TakeGroups.ordered(members)
    }

    public var count: Int { members.count }
    public var active: AudioTrack? { members.first { $0.takeActive == true } }
    public var activeId: String? { active?.id }
    /// What a collapsed group shows: its active take, or the newest when it has none.
    public var shown: AudioTrack { active ?? members[members.count - 1] }
    /// 1 for the oldest (the original).
    public func number(of id: String) -> Int? { members.firstIndex { $0.id == id }.map { $0 + 1 } }
    public func contains(_ id: String) -> Bool { members.contains { $0.id == id } }

    /// The take before or after the active one (or the shown one) in the group's order; nil at
    /// either end.
    public func neighbour(_ step: Int) -> AudioTrack? {
        guard let at = members.firstIndex(where: { $0.id == shown.id }) else { return nil }
        let to = at + step
        return members.indices.contains(to) ? members[to] : nil
    }

    /// The body as the group is now (for a write that changes only a part of it).
    var current: [TakeGroupMember] { members.map { TakeGroupMember(id: $0.id, muted: $0.isMutedForAll) } }

    /// Switching the active take to `id`: it is heard (unless the whole group was silent with
    /// its active take muted), every other member muted. Nil when `id` is active already or
    /// not a member.
    public func activating(_ id: String) -> TakeGroupBody? {
        guard contains(id), activeId != id else { return nil }
        let silent = active?.isMutedForAll == true
        return TakeGroupBody(activeId: id, members: members.map { TakeGroupMember(id: $0.id, muted: $0.id == id ? silent : true) },
                             ifActiveId: activeId)
    }

    /// "Dela upp takes": every clip leaves the group with its mute, so nothing starts to sound.
    public var ungrouping: TakeGroupBody { TakeGroupBody(activeId: nil, members: [], released: current, ifActiveId: activeId) }

    /// "Take 3 av 4" after the clip's name; "Ingen aktiv take" for a collapsed group without one.
    public func label(for clip: AudioTrack, collapsed: Bool) -> String {
        if collapsed, active == nil { return L("takeGroups.label.noActive", clip.originalName) }
        return L("takeGroups.label", clip.originalName, Localization.number(Double(number(of: clip.id) ?? 1)),
                 Localization.number(Double(count)))
    }

    /// What VoiceOver says for a member: "Repliken (Jämmer 2), take 3 av 4, aktiv".
    public func spoken(_ clip: AudioTrack) -> String {
        let n = Localization.number(Double(number(of: clip.id) ?? 1)), m = Localization.number(Double(count))
        if active == nil { return L("takeGroups.spoken.noActive", clip.originalName, n, m) }
        return clip.id == activeId ? L("takeGroups.spoken.active", clip.originalName, n, m) : L("takeGroups.spoken.inactive", clip.originalName, n, m)
    }
}

/// The rules of take groups, without the server: which clips are a group, the chain of takes
/// to its root, and the body of each write.
public enum TakeGroups {
    /// Oldest first (by when they were added, then as given).
    static func ordered(_ clips: [AudioTrack]) -> [AudioTrack] {
        clips.enumerated().sorted { a, b in (a.element.createdAt ?? "", a.offset) < (b.element.createdAt ?? "", b.offset) }.map(\.element)
    }

    /// The project's groups: clips with the same `takeGroupId`, two or more (a lone clip left
    /// with a group id is a plain clip).
    public static func groups(in clips: [AudioTrack]) -> [TakeGroup] {
        var order: [String] = []
        var byGroup: [String: [AudioTrack]] = [:]
        for clip in clips {
            guard let g = clip.takeGroupId else { continue }
            if byGroup[g] == nil { order.append(g) }
            byGroup[g, default: []].append(clip)
        }
        return order.compactMap { g in byGroup[g].flatMap { $0.count >= 2 ? TakeGroup(id: g, members: $0) : nil } }
    }

    /// The group a clip is in (two or more members).
    public static func group(of id: String, in clips: [AudioTrack]) -> TakeGroup? {
        guard let g = clips.first(where: { $0.id == id })?.takeGroupId else { return nil }
        let members = clips.filter { $0.takeGroupId == g }
        return members.count >= 2 ? TakeGroup(id: g, members: members) : nil
    }

    /// The root of a clip's chain: up `sourceTrackId` to a clip without a source, or whose
    /// source is gone (its original was deleted).
    public static func root(of clip: AudioTrack, in clips: [AudioTrack]) -> AudioTrack {
        let byId = Dictionary(clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var current = clip
        var seen: Set<String> = [clip.id]
        while let source = current.sourceTrackId, let up = byId[source], seen.insert(up.id).inserted { current = up }
        return current
    }

    /// Every clip whose chain reaches the same root as `clip` (the root included), oldest first.
    public static func chain(of clip: AudioTrack, in clips: [AudioTrack]) -> [AudioTrack] {
        let top = root(of: clip, in: clips).id
        return ordered(clips.filter { root(of: $0, in: clips).id == top })
    }

    /// The clips a write for `clip`'s line takes in, and the group's id: the group the clip is
    /// in, or one a clip of its chain is in, or a new one named after the root; with every clip
    /// of the chain that is in no group (older takes too), never a clip of another group.
    public static func family(of clip: AudioTrack, in clips: [AudioTrack]) -> (groupId: String, members: [AudioTrack]) {
        let line = chain(of: clip, in: clips)
        let groupId = clip.takeGroupId ?? line.lazy.compactMap(\.takeGroupId).first ?? root(of: clip, in: clips).id
        let inGroup = clips.filter { $0.takeGroupId == groupId }
        let free = line.filter { $0.takeGroupId == nil && !inGroup.contains($0) }
        return (groupId, ordered(inGroup + free))
    }

    /// The group's active take now (nil: none, or no group yet).
    public static func activeId(of groupId: String, in clips: [AudioTrack]) -> String? {
        clips.first { $0.takeGroupId == groupId && $0.takeActive == true }?.id
    }

    /// Whether "Samla takes" is offered for the clip: it is in no group (of two or more) and
    /// its chain has another clip that is in none either.
    public static func canCollect(_ clip: AudioTrack, in clips: [AudioTrack]) -> Bool {
        guard group(of: clip.id, in: clips) == nil else { return false }
        return family(of: clip, in: clips).members.count >= 2
    }

    /// "Samla takes": the chain to the root as one group. From old data (the original and its
    /// takes muted and heard as they were): exactly one heard becomes the active take; several
    /// heard: the newest of them, and `heardAtOnce` names them for the notice; none heard: the
    /// newest, which stays muted.
    public struct Collect: Sendable, Equatable {
        public var groupId: String
        public var body: TakeGroupBody
        public var active: AudioTrack
        /// The takes that were heard at the same time before (two or more), else empty.
        public var heardAtOnce: [AudioTrack]
    }

    public static func collect(_ clip: AudioTrack, in clips: [AudioTrack]) -> Collect? {
        guard canCollect(clip, in: clips) else { return nil }
        let (groupId, members) = family(of: clip, in: clips)
        let heard = members.filter { !$0.isMutedForAll }
        let active = heard.last ?? members[members.count - 1]
        let body = TakeGroupBody(activeId: active.id,
                                 members: members.map { TakeGroupMember(id: $0.id, muted: $0.id == active.id ? $0.isMutedForAll : true) },
                                 ifActiveId: activeId(of: groupId, in: clips))
        return Collect(groupId: groupId, body: body, active: active, heardAtOnce: heard.count >= 2 ? heard : [])
    }

    /// A new take of `originalId` joins its line's group (a plan, the round trip, "Redigera i
    /// Jämmer"): the whole chain to the root is collected, the new take is the active one and
    /// heard, every other member muted. `silenced` are the members that were heard and are
    /// muted now (for the notice). `clips` may hold the new take already.
    public struct Joining: Sendable, Equatable {
        public var groupId: String
        public var body: TakeGroupBody
        public var silenced: [AudioTrack]
    }

    public static func joining(newTake: String, original originalId: String, in clips: [AudioTrack]) -> Joining? {
        let others = clips.filter { $0.id != newTake }
        guard let original = others.first(where: { $0.id == originalId }) else { return nil }
        let (groupId, members) = family(of: original, in: others)
        let body = TakeGroupBody(activeId: newTake,
                                 members: members.map { TakeGroupMember(id: $0.id, muted: true) } + [TakeGroupMember(id: newTake, muted: false)],
                                 ifActiveId: activeId(of: groupId, in: others))
        return Joining(groupId: groupId, body: body, silenced: members.filter { !$0.isMutedForAll })
    }

    /// What choosing `chosen` in Takes ▸ (the inline picker bound to the active take) does: the
    /// take to make active, or nil when nothing is chosen, it is active already or it is not a member.
    public static func menuChoice(_ chosen: String?, in group: TakeGroup) -> String? {
        guard let chosen, group.contains(chosen), chosen != group.activeId else { return nil }
        return chosen
    }

    /// The clips a timeline shows: of each collapsed group only the shown member (the active
    /// take, or the newest), every other clip as it is. Checks for room use all clips.
    public static func visible(_ clips: [AudioTrack], collapsed: Set<String>, groups: [TakeGroup]) -> [AudioTrack] {
        let hidden = Set(groups.filter { collapsed.contains($0.id) }.flatMap { g in g.members.filter { $0.id != g.shown.id }.map(\.id) })
        return hidden.isEmpty ? clips : clips.filter { !hidden.contains($0.id) }
    }

    /// The notice after a new take joined: which takes were muted.
    public static func silencedNotice(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        return L("takeGroups.notice.silenced", count: names.count, Localization.list(names))
    }

    /// The notice when an undo or redo of `step` found the group changed by someone else
    /// (409 `stale`): nothing was written and the step left the history.
    public static func staleNotice(_ step: String) -> String { L("takeGroups.stale", step) }

    /// The notice after "Samla takes" found several takes heard at once.
    public static func heardAtOnceNotice(_ collect: Collect) -> String? {
        guard !collect.heardAtOnce.isEmpty else { return nil }
        return L("takeGroups.notice.heardAtOnce", count: collect.heardAtOnce.count, collect.active.originalName)
    }
}

/// Which take groups are collapsed: per user and project on this Mac (as solo), never sent to
/// the server and no undo step.
public enum TakeGroupCollapse {
    public static func key(userId: String, projectId: String) -> String { "timelineCollapsedTakes.\(userId).\(projectId)" }

    public static func load(userId: String, projectId: String, defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key(userId: userId, projectId: projectId)) ?? [])
    }

    public static func save(_ collapsed: Set<String>, userId: String, projectId: String, defaults: UserDefaults = .standard) {
        if collapsed.isEmpty { defaults.removeObject(forKey: key(userId: userId, projectId: projectId)) }
        else { defaults.set(collapsed.sorted(), forKey: key(userId: userId, projectId: projectId)) }
    }
}

/// Why a take group could not be written by this app.
public enum TakeGroupError: Error, LocalizedError, Sendable {
    /// The server has no take groups (`ServerInfo.takeGroups`).
    case unsupported
    /// The original a new take joins is no longer among the project's clips.
    case originalGone
    public var errorDescription: String? {
        switch self {
        case .unsupported: L("takeGroups.error.unsupported")
        case .originalGone: L("takeGroups.error.originalGone")
        }
    }
}

public extension Error {
    /// The server refused a take group's write because the group changed since the client read
    /// it (409 `stale`).
    var isTakeGroupStale: Bool {
        if case APIError.server(let status, _, let answer)? = self as? APIError, status == 409, answer?.code == "stale" { return true }
        return false
    }
}

public extension APIClient {
    /// Writes a whole take group (`PUT …/take-groups/:groupId`, servers with `ServerInfo.takeGroups`).
    func putTakeGroup(_ groupId: String, projectId: String, _ body: TakeGroupBody) async throws -> TakeGroupAnswer {
        try await put("/api/projects/\(projectId)/take-groups/\(groupId)", body)
    }

    /// Several take groups in ONE transaction (`PUT …/take-groups`, `ServerInfo.takeGroupBatch`):
    /// one group refused (409 `stale` among them, with `groupId` and `index`) and none is written.
    /// The answers in the order of `writes`.
    func putTakeGroups(_ writes: [TakeGroupWrite], projectId: String) async throws -> [TakeGroupAnswer] {
        let answer: TakeGroupBatchAnswer = try await put("/api/projects/\(projectId)/take-groups", TakeGroupBatchBody(groups: writes))
        return answer.groups
    }
}

/// One group of a batch write: its id and its body.
public struct TakeGroupWrite: Sendable, Equatable, Encodable {
    public var groupId: String
    public var body: TakeGroupBody
    public init(groupId: String, body: TakeGroupBody) { self.groupId = groupId; self.body = body }

    enum CodingKeys: String, CodingKey { case id, activeId, members, released, ifActiveId }
    /// `{"id", "activeId", "members", "released", "ifActiveId"}`: the single write's body with its group's id.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(groupId, forKey: .id)
        try c.encode(body.activeId, forKey: .activeId)
        try c.encode(body.members, forKey: .members)
        try c.encode(body.released, forKey: .released)
        try c.encode(body.ifActiveId, forKey: .ifActiveId)
    }
}

struct TakeGroupBatchBody: Encodable { let groups: [TakeGroupWrite] }
struct TakeGroupBatchAnswer: Decodable { let groups: [TakeGroupAnswer] }
