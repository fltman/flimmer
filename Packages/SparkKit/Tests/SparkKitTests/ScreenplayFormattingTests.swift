import Foundation
import Testing
@testable import SparkKit

@Suite struct ScreenplayFormattingTests {
    private func block(_ type: ScreenplayElement, _ text: String, _ marks: [ScreenplayMark] = []) -> ScreenplayBlock {
        ScreenplayBlock(type: type, text: text, marks: marks)
    }

    @Test func marksAreNormalizedSoEqualFormattingComparesEqual() {
        let a = block(.action, "Hon springer ut", [ScreenplayMark(.bold, from: 4, to: 8), ScreenplayMark(.bold, from: 8, to: 12), ScreenplayMark(.italic, from: 0, to: 0)])
        let b = block(.action, "Hon springer ut", [ScreenplayMark(.bold, from: 4, to: 12)])
        #expect(a == b)
        #expect(ScreenplayMarks.normalized([ScreenplayMark(.underline, from: -3, to: 99)], length: 5) == [ScreenplayMark(.underline, from: 0, to: 5)])
    }

    @Test func togglingAddsThenRemoves() {
        let r = NSRange(location: 4, length: 8)
        var marks = ScreenplayMarks.toggling(.bold, in: r, of: [], length: 15)
        #expect(marks == [ScreenplayMark(.bold, from: 4, to: 12)])
        #expect(ScreenplayMarks.covers(marks, kind: .bold, range: NSRange(location: 6, length: 2)))
        #expect(!ScreenplayMarks.covers(marks, kind: .bold, range: NSRange(location: 2, length: 4)))
        // Partly bold: ⌘B makes all of it bold first.
        marks = ScreenplayMarks.toggling(.bold, in: NSRange(location: 0, length: 6), of: marks, length: 15)
        #expect(marks == [ScreenplayMark(.bold, from: 0, to: 12)])
        marks = ScreenplayMarks.toggling(.bold, in: NSRange(location: 2, length: 3), of: marks, length: 15)
        #expect(marks == [ScreenplayMark(.bold, from: 0, to: 2), ScreenplayMark(.bold, from: 5, to: 12)])
    }

    @Test func bridgeJSONRoundTrips() throws {
        let json = #"{"type":"action","attrs":{},"text":"Hon springer ut.","marks":[{"type":"underline","from":0,"to":3},{"type":"bold","from":4,"to":12},{"type":"strike","from":0,"to":1}]}"#
        let b = try JSONDecoder().decode(ScreenplayBlock.self, from: Data(json.utf8))
        #expect(b.marks == [ScreenplayMark(.underline, from: 0, to: 3), ScreenplayMark(.bold, from: 4, to: 12)])
        let plain = try JSONDecoder().decode(ScreenplayBlock.self, from: Data(#"{"type":"action","attrs":{},"text":"x"}"#.utf8))
        #expect(plain.marks.isEmpty)
        let encoded = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        #expect(!encoded.contains("marks"))
    }

    @Test func setOpsAlwaysCarryTheBlocksFormatting() throws {
        func json(_ op: ScreenplayOp) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(op)) as? [String: Any])
        }
        let plain = try json(.set(index: 0, old: "a", block: block(.action, "ab")))
        #expect((plain["marks"] as? [Any])?.isEmpty == true, "an empty list clears formatting on the server")
        let bold = try json(.insert(index: 1, block: block(.action, "ab", [ScreenplayMark(.bold, from: 0, to: 1)])))
        let marks = try #require(bold["marks"] as? [[String: Any]])
        #expect(marks.first?["type"] as? String == "bold" && marks.first?["to"] as? Int == 1)
        #expect(try json(.insert(index: 1, block: block(.action, "ab")))["marks"] == nil)
    }

    @Test func formattingOnlyChangeIsASet() {
        let old = [block(.action, "Hon springer ut.")]
        let new = [block(.action, "Hon springer ut.", [ScreenplayMark(.italic, from: 0, to: 3)])]
        #expect(ScreenplayDiff.ops(from: old, to: new) == [.set(index: 0, old: "Hon springer ut.", block: new[0])])
    }

    @Test func fountainEmphasis() {
        #expect(ScreenplayMarks.fountain("Hon springer ut.", marks: [ScreenplayMark(.bold, from: 4, to: 12)]) == "Hon **springer** ut.")
        #expect(ScreenplayMarks.fountain("ab cd", marks: [ScreenplayMark(.bold, from: 0, to: 5), ScreenplayMark(.italic, from: 3, to: 5)]) == "**ab *cd***")
        #expect(ScreenplayMarks.fountain("ett två", marks: [ScreenplayMark(.underline, from: 0, to: 7), ScreenplayMark(.bold, from: 0, to: 7)]) == "_**ett två**_")
        // Spaces at the edge stay outside; a run does not cross a line break.
        #expect(ScreenplayMarks.fountain("sa hej då", marks: [ScreenplayMark(.italic, from: 2, to: 7)]) == "sa *hej* då")
        #expect(ScreenplayMarks.fountain("ja\nnej", marks: [ScreenplayMark(.bold, from: 0, to: 6)]) == "**ja**\n**nej**")
        // Literal markers are escaped.
        #expect(ScreenplayMarks.fountain("2*3 snake_case", marks: []) == "2\\*3 snake\\_case")
    }

    @Test func fountainEmphasisReadsBack() {
        let cases: [(String, [ScreenplayMark])] = [
            ("Hon springer ut.", [ScreenplayMark(.bold, from: 4, to: 12)]),
            ("ab cd", [ScreenplayMark(.bold, from: 0, to: 5), ScreenplayMark(.italic, from: 3, to: 5)]),
            ("abcdefgh", [ScreenplayMark(.bold, from: 0, to: 5), ScreenplayMark(.italic, from: 2, to: 8)]),
            ("ett tvåtre", [ScreenplayMark(.underline, from: 0, to: 7), ScreenplayMark(.bold, from: 4, to: 10)]),
            ("ja\nnej", [ScreenplayMark(.italic, from: 0, to: 6)]),
            ("2*3 snake_case \\", []),
            ("åäö 😀 ok", [ScreenplayMark(.bold, from: 4, to: 6)]),
        ]
        for (text, marks) in cases {
            let written = ScreenplayMarks.fountain(text, marks: marks)
            let (back, backMarks) = ScreenplayMarks.parsingFountain(written)
            #expect(back == text, "\(written)")
            let expected = ScreenplayMarks.normalized(marks, length: (text as NSString).length)
                .flatMap { m -> [ScreenplayMark] in   // a run is split at line breaks on the way out
                    let ns = text as NSString
                    let nl = ns.range(of: "\n", range: m.range)
                    guard nl.location != NSNotFound else { return [m] }
                    return [ScreenplayMark(m.kind, from: m.from, to: nl.location), ScreenplayMark(m.kind, from: nl.location + 1, to: m.to)]
                }
            #expect(backMarks == ScreenplayMarks.normalized(expected, length: (text as NSString).length), "\(written)")
        }
    }

    @Test func aSpaceWhereOneStyleEndsLosesTheOther() {
        // Fountain markers must touch text, so a space where underline ends and bold goes on
        // is written outside both: the words keep their formatting, that one space does not.
        let written = ScreenplayMarks.fountain("ett två tre", marks: [ScreenplayMark(.underline, from: 0, to: 7), ScreenplayMark(.bold, from: 4, to: 11)])
        #expect(written == "_ett **två**_ **tre**")
        #expect(ScreenplayMarks.parsingFountain(written).marks == [ScreenplayMark(.underline, from: 0, to: 7), ScreenplayMark(.bold, from: 4, to: 7), ScreenplayMark(.bold, from: 8, to: 11)])
    }

    @Test func strayAsterisksStayText() {
        #expect(ScreenplayMarks.parsingFountain("* * *").text == "* * *")
        #expect(ScreenplayMarks.parsingFountain("2 * 3 = 6").text == "2 * 3 = 6")
        #expect(ScreenplayMarks.parsingFountain("_lone").text == "_lone")
        let (t, m) = ScreenplayMarks.parsingFountain("Det är *viktigt* nu")
        #expect(t == "Det är viktigt nu" && m == [ScreenplayMark(.italic, from: 7, to: 14)])
    }

    @Test func fountainFileKeepsFormattingAndElements() {
        let blocks = [
            ScreenplayBlock(type: .sceneHeading, text: "INT. KÖK - NATT", marks: [ScreenplayMark(.underline, from: 0, to: 4)]),
            block(.action, "Hon springer ut i regnet.", [ScreenplayMark(.bold, from: 4, to: 12)]),
            block(.character, "ANNA", [ScreenplayMark(.bold, from: 0, to: 4)]),
            block(.parenthetical, "(tyst)", [ScreenplayMark(.italic, from: 1, to: 5)]),
            block(.dialogue, "Kom *nu*, sa jag.", [ScreenplayMark(.italic, from: 0, to: 3)]),
            block(.transition, "CUT TO:", [ScreenplayMark(.bold, from: 0, to: 7)]),
        ]
        let text = ScreenplayExport.fountain(blocks)
        #expect(text.contains("Hon **springer** ut i regnet."))
        #expect(text.contains("*Kom* \\*nu\\*, sa jag."))
        let back = ScreenplayText.blocks(fromFountain: text)
        #expect(back.map(\.element) == blocks.map(\.element))
        #expect(back.map(\.text) == ["INT. KÖK - NATT", "Hon springer ut i regnet.", "ANNA", "(tyst)", "Kom *nu*, sa jag.", "CUT TO:"])
        #expect(back.map(\.marks) == blocks.map(\.marks))
    }

    @Test func tipTapJSONCarriesMarksBothWays() throws {
        let blocks = [block(.dialogue, "Ja\nnej tack", [ScreenplayMark(.bold, from: 0, to: 2), ScreenplayMark(.italic, from: 3, to: 6)])]
        let doc = ScreenplayJSON.document(from: blocks)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as? [String: Any])
        let content = try #require(((object["content"] as? [[String: Any]])?.first?["content"]) as? [[String: Any]])
        func marks(_ i: Int) -> [String] { (content[i]["marks"] as? [[String: Any]])?.compactMap { $0["type"] as? String } ?? [] }
        #expect(content.count == 4)
        #expect(content[0]["text"] as? String == "Ja" && marks(0) == ["bold"])
        #expect(content[1]["type"] as? String == "hardBreak")
        #expect(content[2]["text"] as? String == "nej" && marks(2) == ["italic"])
        #expect(content[3]["text"] as? String == " tack" && marks(3).isEmpty)
        #expect(ScreenplayJSON.blocks(from: doc) == blocks)
        // The web's comment marks are not formatting.
        let web = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"content":[{"type":"action","content":[{"type":"text","text":"hej","marks":[{"type":"comment","attrs":{"commentId":"c"}},{"type":"underline"}]}]}]}"#.utf8))
        #expect(ScreenplayJSON.blocks(from: web)?.first?.marks == [ScreenplayMark(.underline, from: 0, to: 3)])
    }

    @Test func insertingKeepsTheFormattingAroundIt() {
        let doc = [block(.action, "Hon springer ut.", [ScreenplayMark(.bold, from: 4, to: 12)])]
        let at = ScreenplayTextPosition(block: 0, offset: 8)
        // Inline: "spri" + "*X*" + "nger" — bold on both sides, the inserted text keeps its own.
        let inline = ScreenplayInsertion.insert([block(.action, "XY", [ScreenplayMark(.italic, from: 0, to: 2)])], into: doc,
                                                at: ScreenplaySelection(caret: at))
        #expect(inline.blocks[0].text == "Hon spriXYnger ut.")
        #expect(inline.blocks[0].marks == [ScreenplayMark(.bold, from: 4, to: 8), ScreenplayMark(.italic, from: 8, to: 10), ScreenplayMark(.bold, from: 10, to: 14)])
        // Split: the paragraph's halves keep their bold.
        let split = ScreenplayInsertion.insert([block(.character, "ANNA")], into: doc, at: ScreenplaySelection(caret: at))
        #expect(split.blocks.map(\.text) == ["Hon spri", "ANNA", "nger ut."])
        #expect(split.blocks[0].marks == [ScreenplayMark(.bold, from: 4, to: 8)] && split.blocks[2].marks == [ScreenplayMark(.bold, from: 0, to: 4)])
        // Deleting a selection joins the marks.
        let deleted = ScreenplayInsertion.insert([], into: doc, at: ScreenplaySelection(start: .init(block: 0, offset: 0), end: .init(block: 0, offset: 6)))
        #expect(deleted.blocks[0].text == "ringer ut." && deleted.blocks[0].marks == [ScreenplayMark(.bold, from: 0, to: 6)])
        // The selection as blocks keeps its part of the formatting.
        let picked = ScreenplayInsertion.selectedBlocks(in: doc, selection: ScreenplaySelection(start: .init(block: 0, offset: 8), end: .init(block: 0, offset: 15)))
        #expect(picked == [block(.action, "nger ut", [ScreenplayMark(.bold, from: 0, to: 4)])])
    }

    @Test func finalDraftStylesRuns() {
        let xml = ScreenplayExport.fdx([block(.action, "Hon & han", [ScreenplayMark(.bold, from: 0, to: 3), ScreenplayMark(.italic, from: 0, to: 3)]),
                                        block(.parenthetical, "tyst", [ScreenplayMark(.underline, from: 0, to: 4)])], title: "T")
        #expect(xml.contains("<Text Style=\"Bold+Italic\">Hon</Text>"))
        #expect(xml.contains("<Text> &amp; han</Text>"))
        #expect(xml.contains("<Text>(</Text>\n      <Text Style=\"Underline\">tyst</Text>\n      <Text>)</Text>"))
    }
}
