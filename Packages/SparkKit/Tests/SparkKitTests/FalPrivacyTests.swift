import Foundation
import Testing
@testable import SparkKit

/// What the app says about fal.ai and what it lets the user choose for lip sync
/// (`FalPrivacy.swift`). The sentences are checked for what they must say, and for what they
/// must not say in the mode where it would be untrue. No network.
@Suite struct FalPrivacyTests {
    @Test(.swedish) func theAppOffersExactlyTheLipsyncModelsTheServerRuns() {
        // videoproducer `server/src/lib/lipsync-models.ts`
        #expect(LipsyncModels.all == ["fal-ai/sync-lipsync", "fal-ai/sync-lipsync/v2", "fal-ai/latentsync"])
        for id in LipsyncModels.all { #expect(LipsyncModels.isKnown(id)) }
        for id in ["", "fal-ai/flux/dev", "fal-ai/sync-lipsync/v3", "FAL-AI/LATENTSYNC", "luma/agent/ray/v3.2/video-to-video"] {
            #expect(!LipsyncModels.isKnown(id))
        }
        #expect(LipsyncModels.unsupported("luma/x").contains("luma/x"))
        #expect(LipsyncModels.unsupported("luma/x").contains("Inställningar för arbetsytan"))
    }

    @Test(.swedish) func theUploadModeIsReadFromTheSettingsAndIsUnknownOnAnOlderServer() throws {
        func settings(_ json: String) throws -> WorkspaceSettings { try JSONDecoder().decode(WorkspaceSettings.self, from: Data(json.utf8)) }
        #expect(try settings(#"{"falUploadAccess":"restricted"}"#).uploadAccess == .restricted)
        #expect(try settings(#"{"falUploadAccess":"public_expiring"}"#).uploadAccess == .publicExpiring)
        // A server from before the fix says nothing; a value the app does not know is not a mode.
        #expect(try settings("{}").uploadAccess == nil)
        #expect(try settings(#"{"falUploadAccess":"public"}"#).uploadAccess == nil)
        #expect(FalUploadAccess.allCases.map(\.rawValue) == ["restricted", "public_expiring"])
        #expect(FalUploadAccess.restricted.title == "Privat (standard)")
    }

    @Test func theModeIsSentOnlyWhenItChanged() throws {
        func body(_ patch: WorkspaceSettingsPatch) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(patch)) as? [String: Any])
        }
        #expect(try body(WorkspaceSettingsPatch(name: "A"))["falUploadAccess"] == nil)
        #expect(try body(WorkspaceSettingsPatch(falUploadAccess: .publicExpiring))["falUploadAccess"] as? String == "public_expiring")
        #expect(try body(WorkspaceSettingsPatch(falUploadAccess: .restricted))["falUploadAccess"] as? String == "restricted")
    }

    @Test(.swedish) func thePaidDialogSaysWhereTheVideoAndTheSoundGo() {
        let action = PaidAction.lipsync(shotName: "1A", audioName: "Replik.wav", modelId: "fal-ai/latentsync", seconds: 4,
                                        workspaceId: "w", uploadAccess: .restricted)
        let text = action.detail
        #expect(text.contains("laddas upp till fal.ai:s lagring"))
        #expect(text.contains("fal-ai/latentsync"))
        #expect(text.contains("Flimmer ber fal att hålla filerna privata"))
        #expect(text.contains("tar bort dem när jobbet är klart"))
        #expect(text.contains("inget laddas upp publikt i stället"))
        #expect(text.contains("Resultatet ligger hos fal på en publik adress tills det går ut"))
        #expect(text.contains("ett dygn"))
        #expect(text.contains("hämtas till Flimmer direkt"))
        #expect(text.contains("ny take"))
    }

    @Test(.swedish) func inThePublicModeTheDialogDoesNotSayPrivate() {
        let text = PaidAction.lipsync(shotName: "1A", audioName: "Replik.wav", modelId: "fal-ai/latentsync", seconds: 4,
                                      workspaceId: "w", uploadAccess: .publicExpiring).detail
        #expect(!text.contains("privat"))
        #expect(text.contains("publik uppladdning"))
        #expect(text.contains("den som har en fils adress kan hämta den"))
        #expect(text.contains("efter en timme"))
        #expect(text.contains("tar själv bort dem när jobbet är klart"))
        #expect(text.contains("Resultatet ligger hos fal på en publik adress tills det går ut"))
    }

    @Test(.swedish) func theNoteAtFalsKeyFieldSaysWhatWasReadAndLinksToFalsOwnPages() throws {
        let note = try #require(APIProvider.fal.termsNote)
        #expect(note.text == FalPrivacyText.keyNote)
        for phrase in ["publik adress tills det går ut", "ett dygn", "hämtar resultatet till sig direkt", "förfrågningshistorik, 90 dagar som standard"] {
            #expect(note.text.contains(phrase), "saknar: \(phrase)")
        }
        // What lip sync uploads is said: lip sync is offered like everything built (the
        // series' provider rules; until 2026-11-17 it was hidden until tried).
        let withLipsync = note.text
        for phrase in ["Läppsynk laddar upp video och ljud", "hålla dem privata", "om arbetsytan inte har valt publik uppladdning", "tar bort dem efter jobbet"] {
            #expect(withLipsync.contains(phrase), "saknar: \(phrase)")
        }
        #expect(withLipsync.count < 460, "kort")
        #expect(note.accessibilityLabel.hasPrefix("Om fal.ai och ditt material. "))
        #expect(note.accessibilityLabel.hasSuffix(note.text))
        #expect(note.links.map(\.url.absoluteString) == ["https://fal.ai/legal/terms-of-service", "https://fal.ai/legal/privacy-policy"])
        #expect(note.links.map(\.title) == ["fal.ai:s villkor", "fal.ai:s integritetspolicy"])
        for link in note.links { #expect(link.accessibilityLabel.hasSuffix("öppnas i webbläsaren")) }
        // The same note in the app's own key list (local mode) and the workspace's.
        #expect(LocalAIKeys.Provider.fal.apiProvider.termsNote == note)
        // Nothing is said about a provider whose terms have not been read (ElevenLabs', the text
        // services' and Hedra's are said: `ServiceRegistryTests`).
        for provider in APIProvider.allCases where ![.fal, .elevenlabs, .googleAI, .berget, .grunden, .hedra].contains(provider) {
            #expect(provider.termsNote == nil, "\(provider.rawValue)")
        }
    }

    @Test(.swedish) func anOlderServerIsSaidToBeOne() {
        #expect(FalPrivacyText.oldServerNote.contains("Uppdatera servern"))
        #expect(FalPrivacyText.lipsyncNeedsNewerServer.contains("Läppsynk är avstängd mot den här servern"))
        #expect(FalPrivacyText.lipsyncNeedsNewerServer.contains("publika adresser utan utgångstid"))
    }
}
