import Foundation
import Testing
@testable import SparkKit

/// The trade's words in the Swedish texts are the owner's (docs/GLOSSARY.md, "Facktermer på
/// svenska", decided 2026-11-17): take, canvas, snapshot and storyboard stay English in Swedish.
/// A Swedish catalog text with "tagning", "ögonblicksbild" or "bildmanus" fails, and so does
/// "arbetsyta" in any form unless the key is listed below: there it is the workspace (the
/// account that shares projects, keys and members), never the board with the nodes. An English
/// word never gets a Swedish verb ending ("takea"); "taken" and "takes" are its definite and
/// plural forms. A new text where "arbetsyta" is the account goes in `workspaceKeys`, and a text
/// where one of the replaced words is meant figuratively (not the app's snapshot) in `figurative`.
@Suite struct GlossaryTermsTests {
    /// Keys whose Swedish says "arbetsyta(n/ns)" and means the workspace.
    static let workspaceKeys: [FolderLanguageTests.Which: Set<String>] = [
        .app: ["wsSettings.autoAnalyzeOwnKey.footer", "wsSettings.autoAnalysis.key.workspace", "activity.target.workspace", "assetVersions.noAsset.text", "browser.new.readerHelp", "command.analytics", "command.workspaceAssets",
               "continuity.run.detail", "dramaturg.confirm.detail", "screenplayCast.analyze.detail",
               "command.workspaceSettings", "commandGroup.workspace", "common.workspace", "login.subtitle.register", "login.invite.subtitle", "invite.sheet.workspace",
               "presence.list.title", "projectPackage.question.new", "projectPackage.readerCannotImport", "promptBar.addKey.help", "promptBar.tryAnyway.help", "promptInfo.analyze.detail", "radioPlaySheet.warning.cost",
               "promptHistory.clear.message", "promptHistory.delete.message", "promptHistory.empty.text", "promptHistory.subtitle", "templates.needEdit",
               "start.reader.note", "wsSettings.nameNeeded", "projectCostSheet.partial", "timeline.lipsync.noModel", "voiceover.paid.detail",
               "workspaceTrash.empty.text", "workspaceTrash.restore.help", "wsSettings.custom.delete.text", "wsSettings.keys.none",
               "wsSettings.keys.remove.question", "wsSettings.quitHold", "wsSettings.title",
               "llmCost.help.noModel", "lookDev.moodboard.analyze.detail", "lookDev.fromScript.analyze.detail"],
        .kit: ["reason.noWorkspace", "skippedMedia.files", "reason.cannotCreateProjects", "autoAnalyze.detail.serverKey", "autoAnalyze.noServerKey", "autoAnalyze.projectLine.workspace", "autoAnalyze.projectLine.none", "audioConsent.allow", "audioConsent.answered.allow", "audioConsent.cannotAllow", "audioConsent.settingsDetail",
               "audioConsent.settingsPlace", "fal.keyNote.lipsync", "fal.lipsync.notice.publicExpiring", "fal.lipsync.unsupported",
               "keyGate.askOwner", "keyGate.detail.text.askOwner", "keyGate.detail.text.canManage", "keyGate.detail.workspace.askOwner", "keyGate.detail.workspace.canManage",
               "keyGate.place.workspace", "palette.assetSearch.subtitle", "paid.copilot.detail", "paid.rewrite.detail", "paid.rewriteChat.detail", "paid.scriptChat.detail",
               "permission.adminOnly", "projectClosed.where.gone", "projectClosed.where.trashed", "projectTrash.back",
               "projectTrash.back.automatic", "projectTrash.back.manual", "provider.usedFor.google", "provider.usedFor.openai",
               "provider.usedFor.openrouter.text", "provider.usedFor.text", "serverError.secretUnreadable", "shareLinks.count",
               "shareLinks.revokeAll.title.workspace", "workspaceSettings.keysFooter"],
    ]

    /// Swedish texts where a replaced word is figurative and stays (decided 2026-11-17): Save the
    /// Cat's opening image is "a snapshot of the hero's problem", a picture in words, not the
    /// app's snapshot (`structureTemplate.saveTheCat.openingImage.text` in SparkKit's catalog).
    static let figurative: [String: Set<String>] = [
        #"(?i)\bögonblicksbild"#: ["En ögonblicksbild av huvudpersonens problem innan äventyret"],
    ]

    /// The owner's words, and what they replace (Swedish forms, any case, at the start of a word).
    static let replaced: [(pattern: String, use: String)] = [
        (#"(?i)\btagning"#, "take (taken, takes)"),
        (#"(?i)\bögonblicksbild"#, "snapshot"),
        (#"(?i)\bbildmanus"#, "storyboard"),
        (#"(?i)\btake(?:a|ar|ade|at|as)\b"#, "the English word without a Swedish verb ending"),
    ]

    static func swedishTexts(_ which: FolderLanguageTests.Which) throws -> [(key: String, text: String)] {
        try FolderLanguageTests.catalog(which).strings.sorted { $0.key < $1.key }.flatMap { key, entry in
            FolderLanguageTests.variants(entry.localizations["sv"]).values.sorted().map { (key, $0) }
        }
    }

    @Test(arguments: [FolderLanguageTests.Which.app, .kit])
    func theTradesWordsAreTheOwners(_ which: FolderLanguageTests.Which) throws {
        for (key, text) in try Self.swedishTexts(which) {
            for rule in Self.replaced where !(Self.figurative[rule.pattern]?.contains(text) ?? false) {
                #expect(text.firstMatch(of: try Regex(rule.pattern)) == nil, "\(which) \(key): “\(text)” – the word is \(rule.use)")
            }
        }
    }

    /// "arbetsytan" about the canvas was the old Swedish ("nod på arbetsytan"): the board is the canvas.
    @Test(arguments: [FolderLanguageTests.Which.app, .kit])
    func arbetsytaIsTheWorkspaceOnly(_ which: FolderLanguageTests.Which) throws {
        let listed = Self.workspaceKeys[which] ?? []
        var found = Set<String>()
        for (key, text) in try Self.swedishTexts(which) where text.firstMatch(of: #/(?i)\barbetsyt/#) != nil {
            found.insert(key)
            #expect(listed.contains(key), "\(which) \(key): “\(text)” – the board with the nodes is ”canvasen”; if this is the workspace, list the key")
        }
        #expect(listed.subtracting(found).isEmpty, "listed but no longer saying arbetsyta: \(listed.subtracting(found).sorted())")
    }

    /// The rule itself: the canvas's own texts say canvas, and the decided words are where the old ones were.
    @Test(.swedish) func theDecidedWordsAreUsed() {
        #expect(L("missingRows.used.canvas", count: 2) == "2 noder på canvasen")
        #expect(L("media.used.takes", count: 2, "1A, 2B") == "2 takes (1A, 2B)")
        #expect(L("siblingRequest.canvas.addNote") == "En lapp lades till på canvasen.")
    }
}
