import Foundation

/// The figures Flimmer itself measures about the project, sent with a question to the Copilot,
/// the AI writer and the dramaturg (the series' shared rules). The
/// server gives them to the model, works out a closed set from them (frames, timecodes and
/// minutes at the project's frame rate, minutes from pages: videoproducer
/// `server/src/services/text/facts.ts`) and checks every figure of the answer against both
/// before the user reads it. A figure the app does not send cannot be backed: the timeline's
/// lengths and starts come from `TimelineLayout`, as the timeline shows them.
///
/// The shape is the server's `appFactsSchema` (closed: an unknown field is refused there).
public struct AssistantFacts: Encodable, Sendable, Equatable {
    public struct Film: Encodable, Sendable, Equatable { public var duration: Double }
    public struct Scene: Encodable, Sendable, Equatable {
        public var name: String
        public var start: Double?
        public var duration: Double?
        public var shots: Int?
    }
    public struct ShotFact: Encodable, Sendable, Equatable {
        public var name: String
        public var scene: String?
        public var start: Double?
        public var duration: Double?
        public var takes: Int?
    }
    public struct Counts: Encodable, Sendable, Equatable {
        public var stories: Int?
        public var scenes: Int?
        public var shots: Int?
        public var takes: Int?
        public var missingFiles: Int?
    }
    public struct Screenplay: Encodable, Sendable, Equatable {
        public var name: String?
        public var pages: Double?
        public var words: Int?
        public init(name: String? = nil, pages: Double? = nil, words: Int? = nil) { self.name = name; self.pages = pages; self.words = words }
    }

    public var fps: Double?
    public var film: Film?
    public var scenes: [Scene]?
    public var shots: [ShotFact]?
    public var counts: Counts?
    public var screenplay: Screenplay?

    /// The server takes at most this many of each (`appFactsSchema`).
    public static let maxScenes = 200
    public static let maxShots = 400
    static let maxName = 300

    public init(fps: Double? = nil, film: Film? = nil, scenes: [Scene]? = nil, shots: [ShotFact]? = nil, counts: Counts? = nil, screenplay: Screenplay? = nil) {
        self.fps = fps; self.film = film; self.scenes = scenes; self.shots = shots; self.counts = counts; self.screenplay = screenplay
    }

    /// The facts of a timeline of `shots` in order (as `TimelineLayout` places them: a shot
    /// without a length is the default length), with the counts and the screenplay.
    /// `sceneName`: a scene's name by id. `missingFiles`: originals the server no longer has.
    public static func make(shots ordered: [Shot], sceneName: (String) -> String, stories: Int? = nil, sceneCount: Int? = nil, rate: FrameRate? = nil,
                            missingFiles: Int? = nil, screenplay: Screenplay? = nil) -> AssistantFacts {
        let layout = TimelineLayout(shots: ordered, tracks: [])
        let name = { (text: String) in String(text.prefix(maxName)) }
        let scenes = layout.scenes.prefix(maxScenes).map { span in
            Scene(name: name(sceneName(span.sceneId)), start: span.start, duration: span.duration, shots: span.shotCount)
        }
        let shots = layout.shots.prefix(maxShots).map { entry in
            ShotFact(name: name(entry.shot.name), scene: name(sceneName(entry.shot.sceneId)), start: entry.start, duration: entry.duration,
                     takes: entry.shot.takes?.count)
        }
        let takes = ordered.compactMap { $0.takes?.count }
        return AssistantFacts(
            fps: rate.map { Double($0.num) / Double($0.den) },
            film: layout.shots.isEmpty ? nil : Film(duration: layout.duration),
            scenes: scenes.isEmpty ? nil : scenes,
            shots: shots.isEmpty ? nil : shots,
            counts: Counts(stories: stories, scenes: sceneCount ?? Set(ordered.map(\.sceneId)).count, shots: ordered.count,
                           takes: takes.isEmpty ? nil : takes.reduce(0, +), missingFiles: missingFiles),
            screenplay: screenplay)
    }
}
