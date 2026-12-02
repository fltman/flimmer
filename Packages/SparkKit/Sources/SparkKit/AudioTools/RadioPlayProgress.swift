import Foundation

// A RADIO PLAY THAT IS BEING GENERATED (the server's side is videoproducer
// lib/radio-play-runs.ts).
//
// The server saves each line as it is made, so the play's own row says how far a run has come.
// While a play is `generating`, the sheet reads it again (`RadioPlayFollow.follow`: after 2, 4 and
// 8 s, then every 15 s) and shows "Repliker klara: 2 av 5." under Generera, which is off meanwhile.
// A play a stopped helper left `generating` goes back to `draft` on the server, and the next read
// shows it so; Generera then makes only the lines that are missing (`RadioPlay.linesToGenerate`),
// and its paid question names only those and their price (`RadioPlayGenerateCost`).
//
// Avbryt is offered only by a server that has it (`APIClient.serverResumesRadioPlays`). It is sent
// from a task of its own (`RadioPlayFollow.cancel`): an URLSession call made in a task that is
// cancelled throws at once and never reaches the server (the Stop rule), and the sheet's task may
// be the one being cancelled when the user presses Avbryt and closes the sheet.

public enum RadioPlayFollow {
    /// How long Avbryt's request may take: the server waits up to 30 s for the line on its way
    /// to be saved before it answers (videoproducer `CANCEL_WAIT_MS`), so the request's own limit
    /// is longer than that, and never the session's default.
    public static let cancelTimeout: TimeInterval = 45
    /// The server's wait, for the test that keeps the two apart.
    static let serverCancelWait: TimeInterval = 30

    /// The wait before read `n` (0 is the first): 2, 4 and 8 s, then every 15 s.
    public static func delay(read n: Int) -> Duration {
        switch n {
        case 0: .seconds(2)
        case 1: .seconds(4)
        case 2: .seconds(8)
        default: .seconds(15)
        }
    }

    /// "Repliker klara: 2 av 5." (the spoken lines whose sound is there and current).
    public static func progress(_ play: RadioPlay, model: String? = nil) -> String {
        L("radioPlay.progress", Localization.number(Double(play.linesDone(model: model))), Localization.number(Double(play.spokenLines)))
    }

    /// Reads the play again while it is `generating` (`delay(read:)` between the reads) and hands
    /// each read to `update`. Returns the first read that is not `generating`, or nil when the
    /// task was cancelled first (the sheet closed). A read that fails is tried again at the next turn.
    @MainActor
    public static func follow(_ id: String, api: APIClient,
                              sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                              update: (RadioPlay) -> Void) async -> RadioPlay? {
        var read = 0
        while !Task.isCancelled {
            do { try await sleep(delay(read: read)) } catch { return nil }
            read += 1
            guard !Task.isCancelled else { return nil }
            guard let play = try? await api.radioPlay(id) else { continue }
            update(play)
            if play.status != .generating { return play }
        }
        return nil
    }

    /// Avbryt: `POST /radio-plays/:id/cancel` in a task of its own, never in the caller's (which
    /// may be cancelled). The answer is the play: `draft`, with the line that was on its way saved.
    @discardableResult
    public static func cancel(_ id: String, api: APIClient) -> Task<RadioPlay, Error> {
        Task.detached(priority: .userInitiated) { try await api.cancelRadioPlay(id) }
    }
}

/// What Generera would make and cost now (a design decision): only the lines that are missing
/// or no longer current, and the price of just those, in the model that will be used.
public struct RadioPlayGenerateCost: Sendable, Equatable {
    /// The lines that will be made.
    public var lines: Int
    /// Their characters: what ElevenLabs bills.
    public var characters: Int
    /// The lines that already have current sound and are kept (not billed again).
    public var kept: Int

    /// `chosen`: the voice model picked in the sheet (sent only when the server offers a choice);
    /// `catalog`: the server's model lists (nil: a server from before them).
    public init(_ play: RadioPlay, chosen: String?, catalog: ModelCatalog?) {
        let used = VoiceModels.usedId(VoiceModels.offered(catalog) == nil ? nil : chosen, in: catalog)
        let todo = play.linesToGenerate(model: used)
        lines = todo.count
        characters = todo.reduce(0) { $0 + play.segments[$1].line.count }
        kept = play.spokenLines - todo.count
    }
}
