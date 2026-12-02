import Foundation
import Testing
@testable import SparkKit

/// `X-Flimmer-Track-Name` (decided 2026-11-17): the server takes only a pattern with exactly one
/// `{n}`, at most 40 characters, no control characters and something besides the number, and
/// refuses anything else with `invalid_track_name`; without the header it names tracks "Audio n".
/// The app's own pattern, in both languages, is one it takes. It is the app's header alone: the
/// agent API neither sends it nor takes it.
@Suite struct TrackNameRuleTests {
    /// The server's rule (videoproducer `server/src/lib/track-names.ts`, `checkTrackName`).
    static func serverTakes(_ header: String) -> Bool {
        guard let pattern = header.removingPercentEncoding?.trimmingCharacters(in: .whitespaces) else { return false }
        guard !pattern.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        guard pattern.components(separatedBy: "{n}").count == 2, pattern.count <= 40 else { return false }
        return !pattern.replacingOccurrences(of: "{n}", with: "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    @Test func theAppsPatternIsOneTheServerTakesInBothLanguages() {
        let both = bothLanguages { TimelineTrack.nameHeaderValue }
        #expect(both.sv == "Ljud%20%7Bn%7D" && both.en == "Audio%20%7Bn%7D")
        #expect(Self.serverTakes(both.sv) && Self.serverTakes(both.en))
        // The rule itself, as the server has it.
        #expect(!Self.serverTakes("Spår") && !Self.serverTakes("%7Bn%7D%20%7Bn%7D") && !Self.serverTakes(String(repeating: "A", count: 38) + "%7Bn%7D"))
    }

    @Test func theServersRefusalHasATextInBothLanguages() {
        let texts = bothLanguages { ServerErrorText.text(for: ServerAnswer(code: "invalid_track_name"), error: "x") ?? "" }
        #expect(!texts.sv.isEmpty && texts.sv != texts.en)
    }

    /// An agent's request with the header: the header is not a parameter, and no operation
    /// mentions it (an agent that makes a track names it, or gets the default).
    @Test func theAgentAPINeitherSendsNorTakesIt() async {
        actor Seen { var params: [[String: JSONValue]] = []; func add(_ p: [String: JSONValue]) { params.append(p) } }
        let seen = Seen()
        let api = AgentAPI(port: 9002, perform: { _, params in await seen.add(params); return .object([:]) })
        let request = AgentHTTPRequest(method: "POST", target: "/api/v1/timeline/tracks", path: "/api/v1/timeline/tracks",
                                       headers: ["Host": "127.0.0.1:9002", "X-Flimmer-Agent": "1", "X-Flimmer-Track-Name": "Sp%C3%A5r%20%7Bn%7D"])
        #expect(await api.handle(request).status == 200)
        #expect(await seen.params == [[:]], "the header reached the operation")
        for op in AgentOperations.all {
            #expect(!op.summary.contains("X-Flimmer-Track-Name") && !op.params.contains { $0.description.contains("X-Flimmer-Track-Name") }, "\(op.name)")
        }
    }
}
