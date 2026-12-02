import AVFoundation
import Foundation

// MARK: - "Redigera i Jämmer" (the series' shared rules, a linked file)

/// The working copy Jämmer writes back into. Jämmer saves a linked file in place, in the
/// file's own format, sample rate and bit depth, and it writes WAV, AIFF and FLAC back, so the
/// copy is one of those. Flimmer's server keeps WAV uploads as they are and converts other
/// audio to WAV, so a timeline clip is almost always WAV already.
public enum LinkedAudioFormat: String, Sendable, Equatable, CaseIterable {
    case wav, aiff, flac

    public var fileExtension: String {
        switch self {
        case .wav: "wav"
        case .aiff: "aiff"
        case .flac: "flac"
        }
    }

    /// The working copy's format for the audio `data`: WAV, AIFF and FLAC stay as they are;
    /// anything else (MP3, AAC, Ogg…) becomes a WAV. Sniffed from the bytes, not the name.
    public static func workingCopy(for data: Data) -> (format: LinkedAudioFormat, convert: Bool) {
        if let format = sniff(data) { return (format, false) }
        return (.wav, true)
    }

    /// WAV (`RIFF…WAVE`, or `RF64`), AIFF (`FORM…AIFF`/`AIFC`) or FLAC (`fLaC`) by signature.
    public static func sniff(_ data: Data) -> LinkedAudioFormat? {
        let head = [UInt8](data.prefix(12))
        guard head.count >= 4 else { return nil }
        if head.starts(with: Array("fLaC".utf8)) { return .flac }
        guard head.count == 12 else { return nil }
        let kind = Array(head[8..<12])
        if (head.starts(with: Array("RIFF".utf8)) || head.starts(with: Array("RF64".utf8))), kind == Array("WAVE".utf8) { return .wav }
        if head.starts(with: Array("FORM".utf8)), kind == Array("AIFF".utf8) || kind == Array("AIFC".utf8) { return .aiff }
        return nil
    }
}

/// Checks on an audio file another app wrote: is it whole yet?
public enum LinkedAudioFile {
    /// True when `data` (the bytes of `file`) is a whole WAV, AIFF or FLAC: the container's
    /// sizes agree with the file's length (`isConsistent`), and AVAudioFile opens it and reads
    /// its first and last frames. A partial write (truncated, then only part written) fails.
    public static func isComplete(_ data: Data, file: URL) -> Bool {
        guard isConsistent(data) else { return false }
        return decodes(file)
    }

    /// The container check alone. WAV: `RIFF` size + 8 is the file's length (a pad byte
    /// allowed), chunks tile it, and it has `fmt ` and a `data` chunk that fits. AIFF: the same
    /// with `FORM` (big-endian), `COMM` and `SSND`, and an uncompressed SSND holds all the
    /// frames COMM promises. FLAC: STREAMINFO first, the metadata blocks fit, and an audio
    /// frame follows them. (FLAC has no length to check; the decode reads up to its end.)
    public static func isConsistent(_ data: Data) -> Bool {
        switch LinkedAudioFormat.sniff(data) {
        case .wav?: wavIsConsistent([UInt8](data))
        case .aiff?: aiffIsConsistent([UInt8](data))
        case .flac?: flacIsConsistent([UInt8](data))
        case nil: false
        }
    }

    static func le32(_ b: [UInt8], _ i: Int) -> Int {
        Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
    }
    static func be32(_ b: [UInt8], _ i: Int) -> Int {
        Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
    }
    static func be16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }

    static func wavIsConsistent(_ b: [UInt8]) -> Bool {
        guard b.count >= 44 else { return false }
        // RF64 keeps its sizes in a ds64 chunk; the decode check alone has to do.
        if b.starts(with: Array("RF64".utf8)) { return true }
        let riff = le32(b, 4)
        guard riff >= 4, b.count == riff + 8 || b.count == riff + 9 else { return false }
        let end = riff + 8
        var i = 12, fmt = false, data = false
        while i + 8 <= end {
            let id = String(decoding: b[i..<(i + 4)], as: UTF8.self)
            let size = le32(b, i + 4)
            let next = i + 8 + size + (size & 1)
            // The last chunk may end without its pad byte.
            guard i + 8 + size <= end else { return false }
            if id == "fmt " { fmt = size >= 16 }
            if id == "data" { data = size > 0 }
            i = next
        }
        return fmt && data && i >= end - 1
    }

    static func aiffIsConsistent(_ b: [UInt8]) -> Bool {
        guard b.count >= 54 else { return false }
        let form = be32(b, 4)
        guard form >= 4, b.count == form + 8 || b.count == form + 9 else { return false }
        let end = form + 8
        let compressed = String(decoding: b[8..<12], as: UTF8.self) == "AIFC"
        var i = 12
        var frames: Int?, channels = 0, bits = 0, codec = "NONE"
        var sound: Int?
        while i + 8 <= end {
            let id = String(decoding: b[i..<(i + 4)], as: UTF8.self)
            let size = be32(b, i + 4)
            guard i + 8 + size <= end else { return false }
            if id == "COMM", size >= 18 {
                channels = be16(b, i + 8)
                frames = be32(b, i + 10)
                bits = be16(b, i + 14)
                if compressed, size >= 22 { codec = String(decoding: b[(i + 26)..<(i + 30)], as: UTF8.self) }
            }
            if id == "SSND", size >= 8 { sound = size - 8 }
            i += 8 + size + (size & 1)
        }
        guard let frames, let sound, channels > 0 else { return false }
        // Uncompressed: every frame COMM promises is there.
        if ["NONE", "none", "sowt", "twos", "raw ", "in24", "in32", "fl32", "FL32", "fl64", "FL64"].contains(codec) {
            let bytes = codec.lowercased() == "fl64" ? 8 : codec.lowercased() == "fl32" ? 4 : (bits + 7) / 8
            return sound >= frames * channels * bytes
        }
        return true
    }

    static func flacIsConsistent(_ b: [UInt8]) -> Bool {
        guard b.count > 4 + 4 + 34, b[4] & 0x7F == 0 else { return false }   // STREAMINFO first
        var i = 4
        while true {
            guard i + 4 <= b.count else { return false }
            let last = b[i] & 0x80 != 0
            let length = Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            i += 4 + length
            guard i <= b.count else { return false }
            if last { break }
        }
        // The first frame's sync code (14 bits 1…1, then 0).
        return i + 2 <= b.count && b[i] == 0xFF && b[i + 1] & 0xFE == 0xF8
    }

    /// AVAudioFile opens the file and reads a stretch at its start and at its end.
    public static func decodes(_ file: URL) -> Bool {
        guard let audio = try? AVAudioFile(forReading: file), audio.length > 0 else { return false }
        let chunk: AVAudioFrameCount = 4096
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: chunk) else { return false }
        func read(at position: AVAudioFramePosition) -> Bool {
            let want = AVAudioFrameCount(min(Int64(chunk), audio.length - position))
            audio.framePosition = position
            do { try audio.read(into: buffer, frameCount: want) } catch { return false }
            return buffer.frameLength == want
        }
        return read(at: 0) && read(at: max(0, audio.length - AVAudioFramePosition(chunk)))
    }
}

public enum JammerEdit {
    /// Jämmer's id in this build (`com.brattoo.jammer.debug` from a debug Flimmer).
    public static var bundleIdentifier: String { Sibling.jammer.bundleIdentifier }
    /// Wait for a pause this long before a save is picked up.
    public static let debounce: DispatchTimeInterval = .milliseconds(500)

    /// Where working copies live: Flimmer's own `Application Support` (inside its sandbox
    /// container; `LinkedEditStore`), which Flimmer can always write and the system never
    /// empties. Jämmer gets access to exactly the one file through the LaunchServices open,
    /// which hands it a sandbox extension for that file.
    public static var defaultBaseDirectory: URL { LinkedEditStore.standard.baseDirectory(for: .jammer) }

    /// Downloads the clip's audio (`url`, the server's media URL; free) to
    /// `<base>/<clipId>/<name>.wav|aiff|flac`: the source's own bytes when it is WAV, AIFF or
    /// FLAC, else converted to a 16-bit WAV at its sample rate (what the server keeps). `name`:
    /// the file's name without extension (the clip's own; Jämmer shows it), else the URL's.
    /// `comment`: a WAV working copy gets it as its LIST/INFO comment (a clip made with a cloned
    /// voice: `ClonedVoiceMark.note`, Jämmer's own line; rule 9).
    public static func prepareWorkingCopy(clipId: String, from url: URL, name: String? = nil, comment: String? = nil,
                                          baseDirectory: URL? = nil, session: URLSession = SecretSession.media) async throws -> URL {
        let (data, _) = try await ExternalEditLink.download(url, session: session)
        let choice = LinkedAudioFormat.workingCopy(for: data)
        let base = baseDirectory ?? defaultBaseDirectory
        let file = try ExternalEditLink.workingCopyLocation(nodeId: clipId, source: url, fileExtension: choice.format.fileExtension,
                                                            base: base, name: name.map(APIClient.safeFileName))
        // A copy from an earlier hand-off of the same clip stays where it is (Jämmer's bookmark
        // and watcher point at that file): the new bytes are made and checked beside it first,
        // and then the copy is left alone (same content) or written in place.
        let existed = FileManager.default.fileExists(atPath: file.path)
        let folder = file.deletingLastPathComponent()
        var scratch: [URL] = []
        defer { for item in scratch { try? FileManager.default.removeItem(at: item) } }
        do {
            var bytes = data
            if choice.convert {
                // Named with the source's extension: the decoder may need it to tell MP3 from AAC.
                let source = folder.appendingPathComponent("source-\(UUID().uuidString)")
                    .appendingPathExtension(url.pathExtension.isEmpty ? "mp3" : url.pathExtension)
                scratch.append(source)
                try data.write(to: source)
                bytes = try ClipAudio.wav(source: source, bitDepth: 16).data
            }
            if let comment, choice.format == .wav, ClipAudio.comment(of: bytes) != comment {
                bytes = ClipAudio.withComment(bytes, comment: comment)
            }
            if existed {
                let check = folder.appendingPathComponent("check-\(UUID().uuidString)").appendingPathExtension(choice.format.fileExtension)
                scratch.append(check)
                try bytes.write(to: check)
                guard LinkedAudioFile.decodes(check) else { throw ClipAudio.Failure.unreadable(L("jammerEdit.unreadable")) }
                try ExternalEditLink.writeWorkingCopy(bytes, to: file)
            } else {
                try bytes.write(to: file)
                guard LinkedAudioFile.decodes(file) else { throw ClipAudio.Failure.unreadable(L("jammerEdit.unreadable")) }
            }
        } catch {
            // Only what this call made is taken away: never a copy that was there before.
            if !existed { try? FileManager.default.removeItem(at: folder) }
            throw error
        }
        return file
    }

    /// The take's file name (the working copy's format): "Repliken (Jämmer).wav" for the
    /// link's first save, "Repliken (Jämmer 2).wav" for the second (`SiblingRoundTrip.marked`).
    public static func takeFileName(for clip: AudioTrack, fileExtension ext: String, save: Int = 1) -> String {
        APIClient.safeFileName(SiblingRoundTrip.marked(SiblingRoundTrip.clipName(clip), by: Sibling.jammer.displayName, save: save)) + ".\(ext)"
    }
}

// MARK: - The takes of one link

/// The takes one "Redigera i Jämmer" link puts on the timeline.
///
/// Each checked save becomes a new take next to the original, placed as the sibling round
/// trip places one (`SiblingTake`: the free audio upload with `sourceTrackId`, the original's
/// offset, shot link, clip-relative offset, fades and volume, its trim, the server's track
/// rules), and the original is muted (volume 0) as there.
///
/// **EVERY SAVE IS A NEW TAKE, NEVER AN OVERWRITE** (the series' shared rules point 5 and §6
/// point 4). A second ⌘S from the same link does not replace the first take: the first stays
/// on the timeline, where it is, MUTED (volume 0, like the original under it), and the new
/// take is placed like the original and is the one that sounds. So three saves give three
/// takes from Jämmer beside the original, the newest audible, and any of them can be chosen
/// again by unmuting it. Nothing is deleted from the server by a save. (Until 2026-11-17 a
/// save deleted the link's previous take: the second ⌘S of a pass left two clips, not three.)
///
/// Each save is ONE undo step (`UndoManager.separateStep`): ⌘Z takes the new take off the
/// timeline and gives the previous take (or, for the first save, the original) its volume
/// back; redo puts the take on again (uploaded again from the kept bytes) and mutes the
/// previous one again. A save after the user deleted the previous take by hand just adds a
/// new one.
///
/// All server calls (saves, undos, redos) run one after another in the order they were made.
@MainActor
public final class LinkedAudioTakes {
    /// What changed on the timeline, for the app's clip list.
    public struct Update: Sendable, Equatable {
        public var removed: AudioTrack?
        public var added: AudioTrack?
        public var originalId: String
        /// The original's volume now (0 while a take of this link is live).
        public var originalVolume: Double
        /// Earlier takes of this link whose volume changed: muted (0) under a newer take, or
        /// given their volume back when the newer take was undone. By clip id.
        public var volumes: [String: Double] = [:]
        /// The server mutes with the clip's own flag: a 0 above means muted (the clip keeps its
        /// volume), any other value means not muted.
        public var mutedWithFlag = false
        /// With take groups: each clip's mute and group as the save (or its undo) left them;
        /// these win over `originalVolume` and `volumes`.
        public var groupStates: [String: TakeClipState] = [:]
        /// The takes the save's group write muted (heard until now), by name, for the notice.
        public var silenced: [String] = []

        public init(removed: AudioTrack?, added: AudioTrack?, originalId: String, originalVolume: Double, volumes: [String: Double] = [:],
                    mutedWithFlag: Bool = false, groupStates: [String: TakeClipState] = [:], silenced: [String] = []) {
            self.removed = removed; self.added = added; self.originalId = originalId; self.originalVolume = originalVolume; self.volumes = volumes
            self.mutedWithFlag = mutedWithFlag
            self.groupStates = groupStates
            self.silenced = silenced
        }
    }

    /// A take as it changes id (uploaded again on undo or redo).
    public final class TakeRef {
        public var take: SiblingTake
        init(_ take: SiblingTake) { self.take = take }
    }

    /// One save: the take it put on, and the take that sounded before it and was MUTED under
    /// it (nil for the link's first save). `previousVolume`: that take's volume before.
    public final class Swap {
        public let previous: TakeRef?
        public let previousVolume: Double
        public let next: TakeRef
        init(previous: TakeRef?, previousVolume: Double, next: TakeRef) { self.previous = previous; self.previousVolume = previousVolume; self.next = next }
    }

    public let originalId: String
    public let projectId: String
    /// The original's volume before the link's first take muted it.
    public let originalVolume: Double
    /// The link's take that sounds now: the newest save's. The earlier ones are still on the
    /// timeline, muted (`swaps` has them all).
    public private(set) var live: TakeRef?
    /// Every swap, in order (UndoManager does not retain its targets).
    public private(set) var swaps: [Swap] = []
    /// The original as the timeline has it now (it may have moved since the link began); nil
    /// falls back to the clip as it was linked.
    public var currentOriginal: () -> AudioTrack? = { nil }
    /// Whether a clip is still on the timeline (a take the user deleted is not muted or brought back).
    public var isOnTimeline: (String) -> Bool = { _ in true }
    /// The names of the clips on the timeline now, for the save's number: a take is never
    /// given a name another clip of the same original already has. Empty: the link counts alone.
    public var namesOnTimeline: () -> [String] = { [] }
    /// The highest save number this link has given (an undone save's number is not given again).
    public private(set) var savesNamed = 0
    public var onUpdate: (Update) -> Void = { _ in }
    public var onError: (String) -> Void = { _ in }
    public weak var undoManager: UndoManager?
    public static var actionName: String { L("jammerEdit.actionName") }

    private let editing: any AudioTakeEditing
    private let linked: AudioTrack
    private var tail: Task<Void, Never>?

    public init(original: AudioTrack, projectId: String, editing: any AudioTakeEditing, undoManager: UndoManager?) {
        self.linked = original
        self.originalId = original.id
        self.projectId = projectId
        self.editing = editing
        self.undoManager = undoManager
        let volume = original.volume ?? 1
        // An original already silent (muted under an earlier take) still gives an audible take.
        self.originalVolume = volume > 0 ? volume : 1
    }

    /// Runs `work` after everything queued before it (queued at once, so `idle()` sees it).
    @discardableResult
    private func schedule<T: Sendable>(_ work: @escaping @MainActor () async throws -> T) -> Task<T, any Error> {
        let previous = tail
        let task = Task { @MainActor () throws -> T in
            await previous?.value
            return try await work()
        }
        tail = Task { _ = try? await task.value }
        return task
    }

    /// Waits until every queued call has finished.
    public func idle() async {
        while let current = tail {
            await current.value
            if tail == current { return }
        }
    }

    /// A checked save from Jämmer (`file`, a stable copy): uploaded as a NEW take beside the
    /// link's earlier ones, which stay where they are; the one that sounded until now is muted.
    /// Registered as one undo step. Returns the new take.
    @discardableResult
    public func save(_ file: URL) async throws -> SiblingTake {
        let bytes = try Data(contentsOf: file)
        let ext = file.pathExtension.isEmpty ? "wav" : file.pathExtension.lowercased()
        return try await schedule { [self] in
            var original = currentOriginal() ?? linked
            original.volume = originalVolume
            // Which save it is, in the name: "tone (Jämmer)", "tone (Jämmer 2)", "tone (Jämmer 3)".
            let number = SiblingRoundTrip.nextSave(of: SiblingRoundTrip.clipName(original), by: Sibling.jammer.displayName,
                                                   among: namesOnTimeline(), given: savesNamed)
            let fileName = JammerEdit.takeFileName(for: original, fileExtension: ext, save: number)
            let previous = live.flatMap { isOnTimeline($0.take.newTrack.id) ? $0 : nil }
            // Nothing is taken off the timeline first: if the upload fails, nothing has changed.
            let next = try await SiblingTake(original: original, newTrack: original, previousVolume: originalVolume, wav: bytes,
                                             fileName: fileName, projectId: projectId, keepsTrim: true).apply(editing)
            // The take that sounded until now stays, muted under the new one (with take groups the
            // group's write muted it, and every other take of the line, already).
            let previousVolume = previous.map { volume(of: $0) } ?? originalVolume
            if let previous, next.group == nil {
                do { try await mute(previous) } catch {
                    // Two takes would sound at once: the new one goes again, and the save failed.
                    try? await removeIgnoringMissing(next.newTrack.id)
                    throw error
                }
            }
            savesNamed = number
            let swap = Swap(previous: previous, previousVolume: previousVolume, next: TakeRef(next))
            swaps.append(swap)
            live = swap.next
            if next.group != nil, let previous { previous.take.newTrack.muted = true }
            onUpdate(Update(removed: nil, added: next.newTrack, originalId: originalId, originalVolume: 0,
                            volumes: previous.map { [$0.take.newTrack.id: 0] } ?? [:], mutedWithFlag: next.mutedWithFlag,
                            groupStates: next.groupStates(after: true), silenced: next.group?.silenced.map(\.originalName) ?? []))
            register(swap, undo: true)
            return next
        }.value
    }

    /// A take's volume as placed (the original's own volume, unless it was changed since).
    private func volume(of take: TakeRef) -> Double {
        let volume = take.take.newTrack.volume ?? originalVolume
        return volume > 0 ? volume : originalVolume
    }

    private func mute(_ take: TakeRef) async throws {
        let flag = await editing.supportsClipMute()
        do { try await editing.setMuted(take.take.newTrack.id, projectId: projectId, true, flag: flag, volume: 0) }
        catch let APIError.server(status, _, _) where status == 404 {}
        if flag { take.take.newTrack.muted = true } else { take.take.newTrack.volume = 0 }
    }

    /// Gives an earlier take its volume back; false when it is no longer on the timeline.
    private func unmute(_ take: TakeRef, to volume: Double) async throws -> Bool {
        guard isOnTimeline(take.take.newTrack.id) else { return false }
        let flag = await editing.supportsClipMute()
        do { try await editing.setMuted(take.take.newTrack.id, projectId: projectId, false, flag: flag, volume: volume) }
        catch let APIError.server(status, _, _) where status == 404 { return false }
        if flag { take.take.newTrack.muted = false } else { take.take.newTrack.volume = volume }
        return true
    }

    private func removeIgnoringMissing(_ id: String) async throws {
        do { try await editing.deleteAudio(id, projectId: projectId) }
        catch let APIError.server(status, _, _) where status == 404 {}
    }

    /// The swap as one step of its own: the save comes long after any event.
    private func register(_ swap: Swap, undo: Bool) {
        guard let undoManager else { return }
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: swap) { [weak self] swap in
                MainActor.assumeIsolated { undo ? self?.undo(swap) : self?.redo(swap) }
            }
            undoManager.setActionName(Self.actionName)
        }
    }

    /// ⌘Z: the save's take off the timeline; the take that sounded before it (or, for the
    /// link's first save, the original) gets its volume back.
    func undo(_ swap: Swap) {
        register(swap, undo: false)
        schedule { [self] in
            do {
                // A take group: the group as it was before the save, then the take goes; when
                // someone changed the group since, nothing is written and the step goes.
                if swap.next.take.group != nil {
                    do { try await swap.next.take.undo(editing) } catch let e where e.isTakeGroupStale {
                        undoManager?.removeAllActions(withTarget: swap)
                        UndoMenu.stepRegistered()
                        onError(L("takeGroups.stale", Self.actionName))
                        return
                    }
                    let states = swap.next.take.groupStates(after: false)
                    let previous = swap.previous.flatMap { isOnTimeline($0.take.newTrack.id) ? $0 : nil }
                    if let previous, let state = states[previous.take.newTrack.id] { previous.take.newTrack.muted = state.muted }
                    live = previous
                    onUpdate(Update(removed: swap.next.take.newTrack, added: nil, originalId: originalId,
                                    originalVolume: states[originalId]?.muted == false ? originalVolume : 0,
                                    mutedWithFlag: true, groupStates: states.filter { $0.key != swap.next.take.newTrack.id }))
                    return
                }
                try await removeIgnoringMissing(swap.next.take.newTrack.id)
                let flag = swap.next.take.mutedWithFlag
                if let previous = swap.previous, try await unmute(previous, to: swap.previousVolume) {
                    live = previous
                    onUpdate(Update(removed: swap.next.take.newTrack, added: nil, originalId: originalId, originalVolume: 0,
                                    volumes: [previous.take.newTrack.id: swap.previousVolume], mutedWithFlag: flag))
                } else {
                    // The first save, or the earlier take was deleted by hand: the original sounds again.
                    try await editing.setMuted(originalId, projectId: projectId, false, flag: flag, volume: originalVolume)
                    live = nil
                    onUpdate(Update(removed: swap.next.take.newTrack, added: nil, originalId: originalId, originalVolume: originalVolume,
                                    mutedWithFlag: flag))
                }
            } catch { onError(L("jammerEdit.undoFailed", error.localizedDescription)) }
        }
    }

    /// Redo: the save's take back on the timeline (uploaded again), the earlier one muted again.
    func redo(_ swap: Swap) {
        register(swap, undo: true)
        schedule { [self] in
            do {
                let again = try await swap.next.take.redo(editing)
                swap.next.take = again
                var volumes: [String: Double] = [:]
                if let previous = swap.previous, isOnTimeline(previous.take.newTrack.id) {
                    if again.group == nil { try await mute(previous) } else { previous.take.newTrack.muted = true }
                    volumes[previous.take.newTrack.id] = 0
                }
                live = swap.next
                onUpdate(Update(removed: nil, added: again.newTrack, originalId: originalId, originalVolume: 0, volumes: volumes,
                                mutedWithFlag: again.mutedWithFlag, groupStates: again.groupStates(after: true)))
            } catch { onError(L("jammerEdit.redoFailed", error.localizedDescription)) }
        }
    }

    /// Takes this link's steps out of the undo history (the project closes).
    public func forgetUndo() {
        for swap in swaps { undoManager?.removeAllActions(withTarget: swap) }
    }
}

// MARK: - One link: the watched working copy and its takes

/// A timeline clip open in Jämmer in linked mode: the working copy is watched
/// (`ExternalEditLink`: a pause of about 0.5 s, then the complete-file check), and each save
/// that passes becomes a take (`LinkedAudioTakes`). `unlink()` stops watching and deletes the
/// working copy; the takes and their undo steps stay.
@MainActor
public final class LinkedAudioEdit {
    public let clipId: String
    public let file: URL
    public let takes: LinkedAudioTakes
    public let link: ExternalEditLink
    public private(set) var isLinked = true

    /// `events`: the raw file-event source (tests script one); `onEvent`: the link's events.
    public init(clip: AudioTrack, file: URL, projectId: String, editing: any AudioTakeEditing, undoManager: UndoManager?,
                events: (@Sendable (URL) -> FileEventSource)? = nil,
                onEvent: @escaping @Sendable (ExternalEditLink.Event) async -> Void = { _ in }) {
        clipId = clip.id
        self.file = file
        let takes = LinkedAudioTakes(original: clip, projectId: projectId, editing: editing, undoManager: undoManager)
        self.takes = takes
        link = ExternalEditLink(nodeId: clip.id, file: file, checks: .wholeAudio, events: events, upload: { copy in
            try await takes.save(copy).newTrack.id
        }, onEvent: onEvent)
    }

    public func start(debounce: DispatchTimeInterval = JammerEdit.debounce) async throws {
        try await link.start(debounce: debounce)
    }

    /// Whether `id` is this link's original or one of its takes (the one that sounds, or an earlier, muted one).
    public func covers(_ id: String) -> Bool { id == clipId || takes.swaps.contains { $0.next.take.newTrack.id == id } }

    /// Stops watching and deletes the working copy (Jämmer may still have it open; its next
    /// ⌘S then fails there instead of coming back). Returns true when the copy was kept
    /// instead: it holds a save that never became a take (`ExternalEditLink.unlink`).
    @discardableResult
    public func unlink() async -> Bool {
        isLinked = false
        return await link.unlink()
    }
}
