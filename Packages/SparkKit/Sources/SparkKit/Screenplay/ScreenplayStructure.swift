import Foundation

// The script's scene outline (the web's beat board) and dramaturgical structure templates
// (`client/src/lib/screenplay/structure-templates.ts`, here in the app's language).

/// One scene on the beat board: its heading, where it starts and a short excerpt of the
/// action after the heading.
public struct ScreenplayBeat: Sendable, Hashable, Identifiable {
    /// The scene's position among the scenes (0-based).
    public var id: Int
    public var heading: String
    public var blockIndex: Int
    public var excerpt: String
}

public enum ScreenplayBeats {
    /// Scenes that start with a heading (text before the first heading is not a scene here).
    static func headedScenes(in blocks: [ScreenplayBlock]) -> [ScreenplaySceneRange] {
        ScreenplaySceneRange.scenes(in: blocks).filter { blocks[$0.range.lowerBound].element == .sceneHeading }
    }

    /// One beat per scene heading, as on the web: the excerpt is the first action right after
    /// the heading, cut at 120 characters.
    public static func beats(in blocks: [ScreenplayBlock]) -> [ScreenplayBeat] {
        headedScenes(in: blocks).enumerated().map { i, scene in
            let start = scene.range.lowerBound
            var excerpt = ""
            if start + 1 < blocks.count, blocks[start + 1].element == .action {
                let text = blocks[start + 1].text
                excerpt = text.count > 120 ? String(text.prefix(120)) + "…" : text
            }
            return ScreenplayBeat(id: i, heading: scene.heading, blockIndex: start, excerpt: excerpt)
        }
    }

    /// Moves a whole scene (heading to the next heading) to another place among the scenes.
    /// Text before the first heading stays first. Returns the blocks unchanged when an index
    /// is out of range. `to` is the scene's index after the move.
    public static func moveScene(from: Int, to: Int, in blocks: [ScreenplayBlock]) -> [ScreenplayBlock] {
        let scenes = headedScenes(in: blocks)
        guard scenes.indices.contains(from), scenes.indices.contains(to), from != to else { return blocks }
        let pre = Array(blocks[..<scenes[0].range.lowerBound])
        // Empty paragraphs at the very end (the editor keeps one after a final return) belong
        // to the document, not to the last scene: moved with it they would open a gap.
        var end = blocks.count
        while end > scenes[scenes.count - 1].range.lowerBound + 1,
              blocks[end - 1].text.trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
        let tail = Array(blocks[end...])
        var parts = scenes.map { Array(blocks[$0.range.clamped(to: 0..<end)]) }
        let moved = parts.remove(at: from)
        parts.insert(moved, at: to)
        return pre + parts.flatMap { $0 } + tail
    }
}

public struct StructureBeat: Codable, Sendable, Hashable {
    public var label: String
    public var description: String
    /// Approximate position in the script, 0–100.
    public var percentage: Int

    public init(label: String, description: String, percentage: Int) {
        self.label = label
        self.description = description
        self.percentage = percentage
    }
}

public struct StructureTemplate: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var author: String
    public var beats: [StructureBeat]

    public init(id: String, name: String, author: String, beats: [StructureBeat]) {
        self.id = id
        self.name = name
        self.author = author
        self.beats = beats
    }

    public var isCustom: Bool { id.hasPrefix("custom-") }

    /// A skeleton script: a heading per beat (`INT. LABEL - DAG`, the time of day in the app's
    /// language: "DAY" in English) and its description as action, as the web's "Apply" builds it.
    public var blocks: [ScreenplayBlock] {
        beats.flatMap { beat -> [ScreenplayBlock] in
            let label = beat.label.trimmingCharacters(in: .whitespaces)
            return [ScreenplayBlock(type: .sceneHeading, text: L("structureTemplate.skeletonHeading", label.uppercased()),
                                    attrs: ["intExt": .string("INT"), "location": .string(label)]),   // i18n:ok "INT" is the screenplay format's word
                    ScreenplayBlock(type: .action, text: beat.description)]
        }
    }

    /// The beat a scene falls on: the last beat whose position is at or before the scene's
    /// share of the script (by scene count).
    public func beat(forScene index: Int, sceneCount: Int) -> StructureBeat? {
        guard sceneCount > 0 else { return nil }
        let percent = Int((Double(index) + 0.5) / Double(sceneCount) * 100)
        return beats.last { $0.percentage <= percent } ?? beats.first
    }

    private static func b(_ l: String, _ d: String, _ p: Int) -> StructureBeat { StructureBeat(label: l, description: d, percentage: p) }

    /// The built-in templates in the app's language (computed: the texts follow `Localization.language`).
    public static var builtIn: [StructureTemplate] {
        [
            StructureTemplate(id: "three-act", name: L("structureTemplate.threeAct.name"), author: "Syd Field", beats: [   // i18n:ok the author's name
                b(L("structureTemplate.threeAct.openingImage.label"), L("structureTemplate.threeAct.openingImage.text"), 1),
                b(L("structureTemplate.threeAct.setup.label"), L("structureTemplate.threeAct.setup.text"), 5),
                b(L("structureTemplate.threeAct.incitingIncident.label"), L("structureTemplate.threeAct.incitingIncident.text"), 12),
                b(L("structureTemplate.threeAct.debate.label"), L("structureTemplate.threeAct.debate.text"), 15),
                b(L("structureTemplate.threeAct.endOfActOne.label"), L("structureTemplate.threeAct.endOfActOne.text"), 25),
                b(L("structureTemplate.threeAct.bStory.label"), L("structureTemplate.threeAct.bStory.text"), 30),
                b(L("structureTemplate.threeAct.promise.label"), L("structureTemplate.threeAct.promise.text"), 40),
                b(L("structureTemplate.threeAct.midpoint.label"), L("structureTemplate.threeAct.midpoint.text"), 50),
                b(L("structureTemplate.threeAct.closingIn.label"), L("structureTemplate.threeAct.closingIn.text"), 60),
                b(L("structureTemplate.threeAct.allIsLost.label"), L("structureTemplate.threeAct.allIsLost.text"), 75),
                b(L("structureTemplate.threeAct.darkNight.label"), L("structureTemplate.threeAct.darkNight.text"), 78),
                b(L("structureTemplate.threeAct.intoActThree.label"), L("structureTemplate.threeAct.intoActThree.text"), 80),
                b(L("structureTemplate.threeAct.climax.label"), L("structureTemplate.threeAct.climax.text"), 90),
                b(L("structureTemplate.threeAct.finalImage.label"), L("structureTemplate.threeAct.finalImage.text"), 99),
            ]),
            StructureTemplate(id: "save-the-cat", name: "Save the Cat!", author: "Blake Snyder", beats: [   // i18n:ok the template's own name and its author
                b(L("structureTemplate.saveTheCat.openingImage.label"), L("structureTemplate.saveTheCat.openingImage.text"), 1),
                b(L("structureTemplate.saveTheCat.themeStated.label"), L("structureTemplate.saveTheCat.themeStated.text"), 5),
                b(L("structureTemplate.saveTheCat.setup.label"), L("structureTemplate.saveTheCat.setup.text"), 10),
                b(L("structureTemplate.saveTheCat.catalyst.label"), L("structureTemplate.saveTheCat.catalyst.text"), 12),
                b(L("structureTemplate.saveTheCat.debate.label"), L("structureTemplate.saveTheCat.debate.text"), 18),
                b(L("structureTemplate.saveTheCat.breakIntoTwo.label"), L("structureTemplate.saveTheCat.breakIntoTwo.text"), 25),
                b(L("structureTemplate.saveTheCat.bStory.label"), L("structureTemplate.saveTheCat.bStory.text"), 30),
                b(L("structureTemplate.saveTheCat.funAndGames.label"), L("structureTemplate.saveTheCat.funAndGames.text"), 37),
                b(L("structureTemplate.saveTheCat.midpoint.label"), L("structureTemplate.saveTheCat.midpoint.text"), 50),
                b(L("structureTemplate.saveTheCat.badGuysCloseIn.label"), L("structureTemplate.saveTheCat.badGuysCloseIn.text"), 60),
                b(L("structureTemplate.saveTheCat.allIsLost.label"), L("structureTemplate.saveTheCat.allIsLost.text"), 75),
                b(L("structureTemplate.saveTheCat.darkNight.label"), L("structureTemplate.saveTheCat.darkNight.text"), 78),
                b(L("structureTemplate.saveTheCat.breakIntoThree.label"), L("structureTemplate.saveTheCat.breakIntoThree.text"), 80),
                b(L("structureTemplate.saveTheCat.finale.label"), L("structureTemplate.saveTheCat.finale.text"), 90),
                b(L("structureTemplate.saveTheCat.finalImage.label"), L("structureTemplate.saveTheCat.finalImage.text"), 99),
            ]),
            StructureTemplate(id: "heros-journey", name: L("structureTemplate.herosJourney.name"), author: "Joseph Campbell / Christopher Vogler", beats: [   // i18n:ok the author's name
                b(L("structureTemplate.herosJourney.ordinaryWorld.label"), L("structureTemplate.herosJourney.ordinaryWorld.text"), 5),
                b(L("structureTemplate.herosJourney.call.label"), L("structureTemplate.herosJourney.call.text"), 12),
                b(L("structureTemplate.herosJourney.refusal.label"), L("structureTemplate.herosJourney.refusal.text"), 15),
                b(L("structureTemplate.herosJourney.mentor.label"), L("structureTemplate.herosJourney.mentor.text"), 20),
                b(L("structureTemplate.herosJourney.threshold.label"), L("structureTemplate.herosJourney.threshold.text"), 25),
                b(L("structureTemplate.herosJourney.tests.label"), L("structureTemplate.herosJourney.tests.text"), 35),
                b(L("structureTemplate.herosJourney.approach.label"), L("structureTemplate.herosJourney.approach.text"), 45),
                b(L("structureTemplate.herosJourney.ordeal.label"), L("structureTemplate.herosJourney.ordeal.text"), 50),
                b(L("structureTemplate.herosJourney.reward.label"), L("structureTemplate.herosJourney.reward.text"), 60),
                b(L("structureTemplate.herosJourney.roadBack.label"), L("structureTemplate.herosJourney.roadBack.text"), 75),
                b(L("structureTemplate.herosJourney.resurrection.label"), L("structureTemplate.herosJourney.resurrection.text"), 85),
                b(L("structureTemplate.herosJourney.elixir.label"), L("structureTemplate.herosJourney.elixir.text"), 95),
            ]),
            StructureTemplate(id: "story-circle", name: L("structureTemplate.storyCircle.name"), author: "Dan Harmon", beats: [   // i18n:ok the author's name
                b(L("structureTemplate.storyCircle.you.label"), L("structureTemplate.storyCircle.you.text"), 5),
                b(L("structureTemplate.storyCircle.need.label"), L("structureTemplate.storyCircle.need.text"), 12),
                b(L("structureTemplate.storyCircle.go.label"), L("structureTemplate.storyCircle.go.text"), 25),
                b(L("structureTemplate.storyCircle.search.label"), L("structureTemplate.storyCircle.search.text"), 37),
                b(L("structureTemplate.storyCircle.find.label"), L("structureTemplate.storyCircle.find.text"), 50),
                b(L("structureTemplate.storyCircle.take.label"), L("structureTemplate.storyCircle.take.text"), 62),
                b(L("structureTemplate.storyCircle.return.label"), L("structureTemplate.storyCircle.return.text"), 75),
                b(L("structureTemplate.storyCircle.change.label"), L("structureTemplate.storyCircle.change.text"), 90),
            ]),
            StructureTemplate(id: "story-clock", name: "Story Clock", author: "Seth Worley", beats: [   // i18n:ok the template's own name and its author
                b(L("structureTemplate.storyClock.thesis.label"), L("structureTemplate.storyClock.thesis.text"), 1),
                b(L("structureTemplate.storyClock.incitingIncident.label"), L("structureTemplate.storyClock.incitingIncident.text"), 12),
                b(L("structureTemplate.storyClock.lockIn.label"), L("structureTemplate.storyClock.lockIn.text"), 25),
                b(L("structureTemplate.storyClock.firstCulmination.label"), L("structureTemplate.storyClock.firstCulmination.text"), 37),
                b(L("structureTemplate.storyClock.midpoint.label"), L("structureTemplate.storyClock.midpoint.text"), 50),
                b(L("structureTemplate.storyClock.mainCulmination.label"), L("structureTemplate.storyClock.mainCulmination.text"), 62),
                b(L("structureTemplate.storyClock.bottom.label"), L("structureTemplate.storyClock.bottom.text"), 75),
                b(L("structureTemplate.storyClock.climax.label"), L("structureTemplate.storyClock.climax.text"), 87),
            ]),
            StructureTemplate(id: "five-act", name: L("structureTemplate.fiveAct.name"), author: "Shakespeare / Freytag", beats: [   // i18n:ok the author's name
                b(L("structureTemplate.fiveAct.exposition.label"), L("structureTemplate.fiveAct.exposition.text"), 10),
                b(L("structureTemplate.fiveAct.risingAction.label"), L("structureTemplate.fiveAct.risingAction.text"), 30),
                b(L("structureTemplate.fiveAct.climax.label"), L("structureTemplate.fiveAct.climax.text"), 50),
                b(L("structureTemplate.fiveAct.fallingAction.label"), L("structureTemplate.fiveAct.fallingAction.text"), 70),
                b(L("structureTemplate.fiveAct.resolution.label"), L("structureTemplate.fiveAct.resolution.text"), 90),
            ]),
        ]
    }
}

/// Templates the user made, kept on this Mac (the web keeps its own in the browser).
public struct CustomStructureTemplates {
    private let defaults: UserDefaults
    private let key = "screenplay.customStructureTemplates"

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var all: [StructureTemplate] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([StructureTemplate].self, from: data)) ?? []
    }

    /// Saves a new template; empty beat labels are dropped and positions kept within 0–100.
    @discardableResult
    public func add(name: String, author: String, beats: [StructureBeat]) -> StructureTemplate? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = beats.filter { !$0.label.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { StructureBeat(label: $0.label, description: $0.description, percentage: min(100, max(0, $0.percentage))) }
            .sorted { $0.percentage < $1.percentage }
        guard !name.isEmpty, !kept.isEmpty else { return nil }
        let author = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = StructureTemplate(id: "custom-\(UUID().uuidString.lowercased())", name: name,
                                         author: author.isEmpty ? L("structureTemplate.customAuthor") : author, beats: kept)
        save(all + [template])
        return template
    }

    public func remove(_ id: String) { save(all.filter { $0.id != id }) }

    private func save(_ list: [StructureTemplate]) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: key) }
    }
}
