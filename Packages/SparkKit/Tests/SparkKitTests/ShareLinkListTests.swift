import Foundation
import Testing
@testable import SparkKit

/// "Dela med kund": the server's list of links is the truth, and who may revoke which.
@Suite struct ShareLinkListTests {
    static let day: TimeInterval = 86_400
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static func link(_ token: String, age days: Double, mine: Bool = true, by name: String? = nil, password: Bool = false, expires: Date? = nil) -> ProjectShareLink {
        ProjectShareLink(token: token, url: "/shared/\(token)", createdAt: start.addingTimeInterval(-days * day), expiresAt: expires,
                         expired: false, hasPassword: password, createdByName: name, mine: mine)
    }
    static func remembered(_ token: String, age days: Double) -> ShareLinkList.Remembered {
        .init(token: token, path: "/shared/\(token)", expiresAt: nil, hasPassword: false, createdAt: start.addingTimeInterval(-days * day))
    }

    @Test func theServersListIsShownNewestFirstAndTheOwnerMayRevokeEveryLink() {
        let server = [Self.link("aaaaaaaa-1", age: 3), Self.link("bbbbbbbb-2", age: 1, mine: false, by: "Anna", password: true)]
        let (rows, forget) = ShareLinkList.rows(server: server, remembered: [Self.remembered("aaaaaaaa-1", age: 3)], isOwner: true)
        #expect(rows.map(\.token) == ["bbbbbbbb-2", "aaaaaaaa-1"])
        #expect(rows.map(\.revocable) == [true, true])
        #expect(rows.map(\.madeBy) == ["Anna", nil])
        #expect(rows[0].hasPassword && rows[0].path == "/shared/bbbbbbbb-2")
        #expect(forget.isEmpty)
    }

    @Test func anEditorMayRevokeOnlyTheirOwn() {
        // The server gives an editor only their own links; were another's ever listed, it is not revocable.
        let server = [Self.link("mine0000-1", age: 1), Self.link("other000-2", age: 2, mine: false, by: nil)]
        let rows = ShareLinkList.rows(server: server, remembered: [], isOwner: false).rows
        #expect(rows.map(\.revocable) == [true, false])
        #expect(rows[1].madeBy == L("shareLinks.someoneElse"))
    }

    @Test func aRememberedLinkTheServerNoLongerHasIsForgotten() {
        let (rows, forget) = ShareLinkList.rows(server: [Self.link("kept0000-1", age: 1)],
                                                remembered: [Self.remembered("kept0000-1", age: 1), Self.remembered("gone0000-2", age: 5)], isOwner: false)
        #expect(rows.map(\.token) == ["kept0000-1"])
        #expect(forget == ["gone0000-2"])
    }

    @Test func aServerThatCannotListShowsWhatThisMacRemembersAndOffersNoRevoke() {
        let (rows, forget) = ShareLinkList.rows(server: nil, remembered: [Self.remembered("old00000-1", age: 9), Self.remembered("new00000-2", age: 1)], isOwner: true)
        #expect(rows.map(\.token) == ["new00000-2", "old00000-1"])
        #expect(rows.allSatisfy { !$0.revocable })
        #expect(forget.isEmpty)
    }

    @Test func aRowIsFoundByTheStartOfItsTokenAndSaysWhenItHasRunOut() {
        let row = ShareLinkList.rows(server: [Self.link("6ce110e9-4bc9-4e7e-a583-5c786221c90a", age: 8, expires: Self.start.addingTimeInterval(-Self.day))],
                                     remembered: [], isOwner: true).rows[0]
        #expect(row.identifier == "6ce110e9")
        #expect(row.isExpired(now: Self.start))
        #expect(!row.isExpired(now: Self.start.addingTimeInterval(-2 * Self.day)))
    }

    @Test func theQuestionSaysThatItCannotBeUndoneAndWhoseLinkItIs() {
        let rows = ShareLinkList.rows(server: [Self.link("aaaaaaaa-1", age: 1), Self.link("bbbbbbbb-2", age: 2, mine: false, by: "Anna")], remembered: [], isOwner: true).rows
        #expect(ShareLinkList.revokeMessage(rows[0]) == L("shareLinks.revoke.message"))
        #expect(ShareLinkList.revokeMessage(rows[1]) == L("shareLinks.revoke.message.by", "Anna"))
    }

    @Test func theServersAnswerDecodes() throws {
        let json = #"[{"token":"6ce110e9","url":"/shared/6ce110e9","createdAt":"2026-11-16T19:17:02.000Z","expiresAt":null,"expired":false,"hasPassword":true,"createdById":"u1","createdByName":"Anna","mine":false}]"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.date(from: text) ?? Date(timeIntervalSince1970: 0)
        }
        let links = try decoder.decode([ProjectShareLink].self, from: Data(json.utf8))
        #expect(links.count == 1 && links[0].hasPassword && !links[0].mine && links[0].createdByName == "Anna" && links[0].expiresAt == nil)
    }

    /// A client link opened the discontinued web client's shared page (the web app's address
    /// plus the link's `/shared/<token>` path), which nobody hosts any more (the
    /// owner's decision). No view builds that address, makes
    /// a link, offers to copy or open one, or asks for the web app's address: the sheet
    /// "Dela med kund…", its command and the setting are gone. What stays is taking old links
    /// back (the workspace's settings, and `share.list` / `share.revoke` for agents).
    @Test func noViewBuildsAClientLinksAddress() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = root.appendingPathComponent("App/Sources")
        let files = try #require(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" })
        #expect(files.count > 100, "the app's sources were read")
        #expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent("Workspace/ShareSheet.swift").path))
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            for needle in ["webAppURL", "createShareLink(", "/shared/", "settings.webApp", "share.create", "share.open", "ShareSheet("] {
                #expect(!code.contains(needle), "\(file.lastPathComponent) has \(needle)")
            }
        }
        // Nothing in the menus, the toolbar's Verktyg or ⌘K opens it: there is no such command.
        #expect(!CommandID.allCases.map(\.rawValue).contains("share"))
    }
}
