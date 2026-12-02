import Foundation
import Testing
@testable import SparkKit

/// What is written in the chat, the Copilot, the screenplay tools, the
/// comments and the pins stays in the field until the receiver has taken it, and outlives the
/// view (a tab switch, another shot, a popover that closes).
@MainActor
@Suite(.swedish) struct DraftBookTests {
    // 1
    @Test func varjeMålHarSittUtkastOchDetLeverLängreÄnVyn() {
        let book = DraftBook()
        book[.teamChat] = "Möte kl 14?"
        book[.comment(targetType: "shot", targetId: "s1")] = "Ljuset är för hårt"
        book[.reply(commentId: "c1")] = "Håller med"
        book[.scriptWriter(scriptId: "m1")] = "Skriv en ny öppning"
        // A tab switch, another shot or a closed popover throws the view away, not the book.
        #expect(book[.teamChat] == "Möte kl 14?")
        #expect(book[.comment(targetType: "shot", targetId: "s1")] == "Ljuset är för hårt")
        #expect(book[.comment(targetType: "shot", targetId: "s2")] == "", "en annan shot har sitt eget utkast")
        #expect(book[.reply(commentId: "c1")] == "Håller med" && book[.reply(commentId: "c2")] == "")
        #expect(book[.scriptWriter(scriptId: "m1")] == "Skriv en ny öppning" && book[.scriptWriter(scriptId: "m2")] == "")
        book.flags[.teamChat] = true
        #expect(book.flags[.teamChat] == true, "larmvalet följer utkastet")
    }

    // 2
    @Test func fältetTömsFörstNärMottagarenHarTagitEmot() throws {
        let book = DraftBook()
        book[.teamChat] = "  Hej alla \n"
        let send = try #require(book.beginSend(.teamChat))
        #expect(send.text == "Hej alla")
        #expect(book[.teamChat] == "  Hej alla \n", "texten står kvar medan den skickas")
        #expect(book.isSending(.teamChat))
        book.confirm(send)
        #expect(book[.teamChat] == "" && !book.isSending(.teamChat))
    }

    // 3
    @Test func ettFelLämnarTextenOchDetSomSkrevsUnderVäntanSkrivsAldrigÖver() async throws {
        struct Down: Error {}
        let book = DraftBook()
        book[.copilot] = "Gör tre varianter"
        let first = try #require(book.beginSend(.copilot))
        book.fail(first, error: Down())
        #expect(book[.copilot] == "Gör tre varianter" && book.error(for: .copilot) != nil)

        let second = try #require(book.beginSend(.copilot))
        book[.copilot] = "Gör tre varianter, i regn"           // written while it was on its way
        book.fail(second, error: Down())
        #expect(book[.copilot] == "Gör tre varianter, i regn", "felet lägger inte tillbaka den gamla texten över den nya")

        let third = try #require(book.beginSend(.copilot))
        book[.copilot] = "Nästa fråga"
        book.confirm(third)
        #expect(book[.copilot] == "Nästa fråga", "ett fält man skrivit i under väntan töms inte när det förra kom fram")

        // The whole round in one call: a refusal keeps the text and says why.
        book[.teamChat] = "Ett meddelande"
        let sent = await book.send(.teamChat) { _ in throw Down() }
        #expect(!sent && book[.teamChat] == "Ett meddelande" && book.error(for: .teamChat) != nil)
        var delivered: String?
        let arrived = await book.send(.teamChat) { delivered = $0 }
        #expect(arrived && delivered == "Ett meddelande")
        #expect(book[.teamChat] == "" && book.error(for: .teamChat) == nil)
    }

    // 4
    @Test func ettAndraReturnMedanDetSkickasSkickarInget() async throws {
        let book = DraftBook()
        let target = DraftTarget.comment(targetType: "shot", targetId: "s1")
        book[target] = "En kommentar"
        let first = book.beginSend(target)
        #expect(first != nil)
        #expect(book.beginSend(target) == nil, "två Return ger en kommentar, inte två")
        #expect(await book.send(target) { _ in Issue.record("skickades två gånger") } == false)
        let shots = try await AppSource.load("App/Sources/Shots/ShotViews.swift")
        let comments = try #require(AppSource.body(of: "struct CommentsSection", in: shots))
        #expect(comments.contains("drafts.send("), "varje Return skickar i dag (ShotViews.swift:1523, :1539)")
        let pins = try await AppSource.load("App/Sources/ProductionTools/CommentPinsOverlay.swift")
        #expect(pins.contains("drafts.send("), "Return i nålens fält skickar förbi `sending` (CommentPinsOverlay.swift:296)")
    }

    // 5
    @Test @concurrent nonisolated func panelernaTarUtkastenUrBokenOchTömmerAldrigFöre() async throws {
        let chat = try AppSource.read("App/Sources/Creative/TeamChatPanel.swift")
        #expect(!chat.contains("@State private var draft"), "chattens utkast i vyn (TeamChatPanel.swift:8) försvinner vid byte av flik")
        #expect(!chat.contains("draft = \"\"; alert = false"), "töms före anropet (:151)")
        let shots = try AppSource.read("App/Sources/Shots/ShotViews.swift")
        let comments = try #require(AppSource.body(of: "struct CommentsSection", in: shots))
        #expect(!comments.contains("@State private var draft") && !comments.contains("@State private var replyDraft"),
                "shotkommentaren försvinner vid byte av shot (.id(id), ContextInspector.swift:133)")
        #expect(!comments.contains("replyDraft = \"\""), "Svara på en annan kommentar tömmer det påbörjade svaret")
        let pins = try AppSource.read("App/Sources/ProductionTools/CommentPinsOverlay.swift")
        #expect(!pins.contains("@State private var drafts") && !pins.contains("drafts[pin.id] = \"\""), "svaret töms före anropet (:373)")
        let copilot = try AppSource.read("Packages/SparkKit/Sources/SparkKit/Creative/CopilotModel.swift")   // SparkKit's now
        let send = try #require(AppSource.body(of: "func send(context: CopilotContext", in: copilot))
        #expect(!send.contains("draft = \"\"") && !send.contains("draft = text"), "CopilotPanel.swift:43, :59")
        let asked = try #require(send.range(of: "copilotChatTurn("))   // the call with the turn id
        #expect(!send[..<asked.lowerBound].contains("role: \"user\""), "ingen optimistisk bubbla medan texten står kvar i fältet (CopilotPanel.swift:46)")
        //
        let writer = try AppSource.read("Packages/SparkKit/Sources/SparkKit/ScreenplayTools/ScriptChatModel.swift")
        let stream = try #require(AppSource.body(of: "    public func send()", in: writer))
        #expect(!stream.contains("draft = \"\""), "AI-skribenten tömmer före strömmen (ScriptChatPanel.swift:64)")
        let rewrite = try AppSource.read("App/Sources/ScreenplayTools/ScriptRewritePanel.swift")
        let rewriteSend = try #require(AppSource.body(of: "private func sendChat() async", in: rewrite))
        #expect(!rewriteSend.contains("message = \"\"") && !rewriteSend.contains("message = text"), "ScriptRewritePanel.swift:282, :294")
        #expect(!rewrite.contains("@State private var instruction") && !rewrite.contains("@State private var message"))
    }

    // 6
    @Test func enNyNålkommentarStängsUtanAttFörsvinna() async throws {
        let book = DraftBook()
        #expect(book.dismiss(.newPin) == .closed, "tomt utkast: popovern stängs som förut")
        book[.newPin] = "Byt färg på jackan"
        #expect(book.dismiss(.newPin) == .keptAsDraft)
        #expect(book[.newPin] == "Byt färg på jackan")
        book.discard(.newPin)
        #expect(book[.newPin] == "")
        let pins = try await AppSource.load("App/Sources/ProductionTools/CommentPinsOverlay.swift")
        #expect(!pins.contains("set: { if !$0 { model.composer = nil } }"), "ett klick utanför slänger kommentaren (:221)")
        #expect(pins.contains("commentPins.discard.title"), "Avbryt med text frågar Släng kommentaren?")
    }
}
