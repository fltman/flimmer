import CoreGraphics
import Foundation
import Testing
@testable import SparkKit

private func h(_ t: String) -> ScreenplayBlock { ScreenplayBlock(type: .sceneHeading, text: t) }
private func a(_ t: String) -> ScreenplayBlock { ScreenplayBlock(type: .action, text: t) }
private func c(_ t: String) -> ScreenplayBlock { ScreenplayBlock(type: .character, text: t) }
private func d(_ t: String) -> ScreenplayBlock { ScreenplayBlock(type: .dialogue, text: t) }

private let script: [ScreenplayBlock] = [
    h("int. köket - natt"),
    a("Anna står vid diskbänken. Kniven ligger på bordet."),
    c("anna"), d("Var är du?"),
    c("ERIK (O.S.)"), d("Här."),
    c("ANNA (CONT'D)"), d("Kom hit."),
    h("EXT. GÅRDEN - DAG"),
    a("Erik går över gården. Man hör en hund. MAJA tittar ut."),
    c("ERIK"), d("Hallå?"),
    h("INT. KÖKET - DAG"),
    a("Annas kaffe står kvar. Ingen är här."),
]

private let library: [LibraryEntity] = [
    LibraryEntity(id: "c-anna", name: "Anna Berg", kind: .character),
    LibraryEntity(id: "c-erik", name: "Erik", kind: .character),
    LibraryEntity(id: "l-kok", name: "Köket", kind: .location),
    LibraryEntity(id: "p-kniv", name: "Kniv", kind: .prop),
]

@Suite struct ScreenplayCastTests {
    @Test func scenesAreNumberedHeadings() {
        let cast = ScreenplayCast(blocks: script, library: library)
        #expect(cast.scenes.map(\.number) == [1, 2, 3])
        #expect(cast.scenes.map(\.blockIndex) == [0, 8, 12])
        #expect(cast.scenes[0].heading == "int. köket - natt")
    }

    @Test func cuesAndMentionsMakeAppearancesWithCounts() throws {
        let cast = ScreenplayCast(blocks: script, library: library)
        // "anna" and "ANNA (CONT'D)" are the library's Anna Berg by her unique first name.
        let anna = try #require(cast.characters.first { $0.libraryId == "c-anna" })
        #expect(anna.name == "Anna Berg")
        #expect(anna.appearance(in: 0) == .init(speeches: 2, mentions: 1))
        // Only named in scene 3 ("Annas kaffe"): a genitive counts as a mention.
        #expect(anna.appearance(in: 2) == .init(speeches: 0, mentions: 1))
        #expect(anna.appearance(in: 1) == nil)
        #expect(anna.sceneCount == 2)
        #expect(anna.speeches == 2)

        let erik = try #require(cast.characters.first { $0.libraryId == "c-erik" })
        #expect(erik.appearance(in: 0) == .init(speeches: 1, mentions: 0))
        #expect(erik.appearance(in: 1) == .init(speeches: 1, mentions: 1))
    }

    @Test func scriptOnlyNamesNeedCapitalsInTheAction() {
        let blocks = [h("INT. RUM - DAG"), a("Man ser MAJA. Sedan kommer man in."), c("MAN"), d("Hej."),
                      h("INT. RUM - NATT"), a("En man sover."), h("INT. HALL - DAG"), a("MAN går förbi.")]
        let cast = ScreenplayCast(blocks: blocks)
        let man = cast.characters.first { $0.key == "MAN" }
        // The lower-case "man" in scene 2 is not the character; the capitals in scene 3 are.
        #expect(man?.appearances.keys.sorted() == [0, 2])
        #expect(man?.appearance(in: 0) == .init(speeches: 1, mentions: 0))
        // MAJA has no cue, so is not looked for.
        #expect(cast.characters.contains { $0.key == "MAJA" } == false)
    }

    @Test func charactersAreOrderedByScenesThenSpeeches() {
        let cast = ScreenplayCast(blocks: script, library: library)
        #expect(cast.characters.map(\.name) == ["Anna Berg", "Erik"])
    }

    @Test func placesComeFromHeadingsAndMatchTheLibrary() {
        let cast = ScreenplayCast(blocks: script, library: library)
        #expect(cast.locations.map(\.name) == ["Köket", "GÅRDEN"])
        #expect(cast.locations[0].libraryId == "l-kok")
        #expect(cast.locations[0].appearances.keys.sorted() == [0, 2])
        #expect(cast.locations[1].libraryId == nil)
    }

    @Test func propsMatchDefiniteForms() {
        let cast = ScreenplayCast(blocks: script, library: library)
        #expect(cast.props.map(\.name) == ["Kniv"])
        #expect(cast.props[0].appearance(in: 0)?.mentions == 1)
        // A short name never takes an ending: "Ur" is not "urna".
        #expect(ScreenplayCast.mentionCount(of: "Ur", in: "Han tar urna och ett ur.", rule: .anyCaseDefinite) == 1)
    }

    @Test func mentionsAreWholeWords() {
        #expect(ScreenplayCast.mentionCount(of: "Erik", in: "Fredrik och Erik, Eriks bror. ERIK!", rule: .capitalised) == 3)
        #expect(ScreenplayCast.mentionCount(of: "Erik", in: "erik", rule: .capitalised) == 0)
        #expect(ScreenplayCast.mentionCount(of: "ERIK", in: "Erik och ERIK", rule: .capitals) == 1)
        #expect(ScreenplayCast.mentionCount(of: "Anna Berg", in: "Anna  Berg kommer.", rule: .capitalised) == 0)
        #expect(ScreenplayCast.mentionCount(of: "Anna Berg", in: "Anna Berg kommer.", rule: .capitalised) == 1)
    }

    @Test func cueKeysDropExtensions() {
        #expect(ScreenplayCast.cueKey("anna (v.o.)") == "ANNA")
        #expect(ScreenplayCast.cueKey("ERIK CONT'D") == "ERIK")
        #expect(ScreenplayCast.cueKey("  dr.  holm ") == "DR. HOLM")
    }

    @Test(.swedish) func textBeforeTheFirstHeadingIsASceneOnlyWithSomeoneInIt() {
        #expect(ScreenplayCast(blocks: [a("FADE IN:"), h("INT. RUM - DAG")]).scenes.map(\.number) == [1])
        let cast = ScreenplayCast(blocks: [c("ANNA"), d("Hej."), h("INT. RUM - DAG")])
        #expect(cast.scenes.map(\.number) == [nil, 1])
        #expect(cast.scenes[0].heading == "Inledning")
        #expect(cast.characters.first?.appearances.keys.sorted() == [0])
    }
}

@Suite struct ScreenplayEntityGraphTests {
    @Test func linksAreSharedScenes() throws {
        let graph = ScreenplayEntityGraph(cast: ScreenplayCast(blocks: script, library: library))
        let anna = "character:ANNA BERG", erik = "character:ERIK", kitchen = "location:KÖKET", yard = "location:GÅRDEN"
        #expect(Set(graph.nodes.map(\.id)) == [anna, erik, kitchen, yard, "prop:KNIV"])
        let annaErik = try #require(graph.edges.first { $0.id == "\(anna)|\(erik)" })
        #expect(annaErik.scenes == [0])
        let annaKitchen = try #require(graph.edges.first { $0.id == "\(anna)|\(kitchen)" })
        #expect(annaKitchen.weight == 2)
        // Two places are never in one scene.
        #expect(!graph.edges.contains { $0.source.hasPrefix("location") && $0.target.hasPrefix("location") })
        #expect(graph.edges(of: yard).map(\.id) == ["\(erik)|\(yard)"])
        // Every edge is stored once, ids sorted.
        #expect(graph.edges.allSatisfy { $0.source < $0.target })
    }

    @Test func kindsAndMinimumFilter() {
        let cast = ScreenplayCast(blocks: script, library: library)
        let characters = ScreenplayEntityGraph(cast: cast, kinds: [.character])
        #expect(characters.nodes.count == 2)
        #expect(characters.edges.count == 1)
        let strong = ScreenplayEntityGraph(cast: cast, minimumSharedScenes: 2)
        #expect(strong.edges.map(\.id) == ["character:ANNA BERG|location:KÖKET"])
    }

    @Test func dramaturgRelationsAreLaidOnTop() throws {
        var graph = ScreenplayEntityGraph(cast: ScreenplayCast(blocks: script, library: library), kinds: [.character])
        let json = #"{"characters":["Anna","Erik","Maja"],"relationships":[{"from":"Erik","to":"Anna","type":"Family","description":"Syskon"},{"from":"Maja","to":"Anna","type":"friend","description":""},{"from":"Anna","to":"Anna","type":"ally","description":""}]}"#
        let analysis = try APIClient.decoder.decode(RelationshipAnalysis.self, from: Data(json.utf8))
        graph.apply(analysis, library: library)
        let family = try #require(graph.edges.first { $0.id == "character:ANNA BERG|character:ERIK" })
        #expect(family.relation == .init(type: "family", description: "Syskon"))
        #expect(family.scenes == [0])
        // Maja is not in the script: she gets a node, and the pair a link without scenes.
        #expect(graph.node("character:MAJA")?.sceneCount == 0)
        let friend = try #require(graph.edges.first { $0.id == "character:ANNA BERG|character:MAJA" })
        #expect(friend.scenes.isEmpty)
        #expect(friend.relation?.type == "friend")
        #expect(graph.edges.count == 2)
    }
}

@Suite struct GraphLayoutTests {
    private let nodes = ["a", "b", "c", "d", "e", "f"]
    private let links = [GraphLayout.Link(source: "a", target: "b", weight: 5), GraphLayout.Link(source: "b", target: "c", weight: 1),
                         GraphLayout.Link(source: "d", target: "e", weight: 3)]

    private func distance(_ p: CGPoint, _ q: CGPoint) -> Double { Double(hypot(p.x - q.x, p.y - q.y)) }

    @Test func isDeterministicAndInside() throws {
        let one = GraphLayout.positions(nodes: nodes, links: links)
        let two = GraphLayout.positions(nodes: nodes, links: links)
        #expect(one == two)
        #expect(one.count == nodes.count)
        for p in one.values {
            #expect(p.x >= 0.06 - 1e-9 && p.x <= 0.94 + 1e-9)
            #expect(p.y >= 0.06 - 1e-9 && p.y <= 0.94 + 1e-9)
        }
        // No two nodes on top of each other.
        for i in nodes.indices {
            for j in nodes.indices where j > i {
                let pi = try #require(one[nodes[i]]), pj = try #require(one[nodes[j]])
                #expect(distance(pi, pj) > 0.05)
            }
        }
    }

    @Test func linkedNodesEndUpCloser() throws {
        let p = GraphLayout.positions(nodes: nodes, links: links)
        let a = try #require(p["a"]), b = try #require(p["b"]), d = try #require(p["d"])
        let e = try #require(p["e"]), f = try #require(p["f"])
        #expect(distance(a, b) < distance(a, f))
        #expect(distance(d, e) < distance(d, a))
    }

    @Test func fixedNodesStay() throws {
        let pin = CGPoint(x: 0.1, y: 0.9)
        let p = GraphLayout.positions(nodes: nodes, links: links, fixed: ["a": pin])
        #expect(p["a"] == pin)
        let b = try #require(p["b"]), f = try #require(p["f"])
        #expect(distance(b, pin) < distance(f, pin))
    }

    @Test func smallGraphs() {
        #expect(GraphLayout.positions(nodes: [], links: []).isEmpty)
        #expect(GraphLayout.positions(nodes: ["x"], links: []) == ["x": CGPoint(x: 0.5, y: 0.5)])
    }
}

@Suite struct ScreenplayCapitalsTests {
    @Test func headingsCuesAndTransitionsAreShownInCapitals() {
        #expect(ScreenplayElement.allCases.filter(ScreenplayCapitals.displaysInCapitals) == [.sceneHeading, .character, .transition])
    }

    @Test func capitalsKeepTheLength() {
        func cap(_ s: String) -> String? { ScreenplayCapitals.capital(of: s.utf16.first!).map { String(utf16CodeUnits: [$0], count: 1) } }
        #expect(cap("a") == "A")
        #expect(cap("ö") == "Ö")
        #expect(cap("é") == "É")
        #expect(cap("A") == nil)
        #expect(cap(".") == nil)
        // ß has no one-letter capital; it is drawn as it is.
        #expect(cap("ß") == nil)
    }

    @Test func displayAgreesWithExportAndDiff() {
        let blocks = [h("int. köket - natt"), c("anna"), d("hej"), ScreenplayBlock(type: .transition, text: "cut to:")]
        let shown = blocks.map { b in
            ScreenplayCapitals.displaysInCapitals(b.element)
                ? String(utf16CodeUnits: b.text.utf16.map { ScreenplayCapitals.capital(of: $0) ?? $0 }, count: b.text.utf16.count) : b.text
        }
        #expect(shown == ["INT. KÖKET - NATT", "ANNA", "hej", "CUT TO:"])
        #expect(ScriptLineDiff.lines(blocks).prefix(2) == ["INT. KÖKET - NATT", "ANNA"])
        #expect(ScreenplayText.plainText(from: blocks).hasPrefix("INT. KÖKET - NATT\n\nANNA\nhej"))
    }
}

@Suite(.swedish) struct SpaceLensChartTests {
    @Test func barsAreScenesWithEnergyClamped() throws {
        let json = #"{"scenes":[{"sceneName":"INT. KÖK","proximity":"Intimate","spatialEnergy":"7"},{"sceneName":"","proximity":"isolated"},{"sceneName":"","proximity":"distant","spatialEnergy":14}]}"#
        let a = try APIClient.decoder.decode(SpaceLensAnalysis.self, from: Data(json.utf8))
        #expect(a.energyBars == [.init(id: 0, label: "INT. KÖK", energy: 7, proximity: "intimate"),
                                 .init(id: 2, label: "Scen 3", energy: 10, proximity: "distant")])
        #expect(SpaceLensAnalysis.proximities.map(SpaceLensAnalysis.proximityTitle)
                == ["Klaustrofobisk", "Intim", "Neutral", "Avlägsen", "Isolerad"])
        #expect(SpaceLensAnalysis.proximityTitle("odd") == "odd")
    }
}
