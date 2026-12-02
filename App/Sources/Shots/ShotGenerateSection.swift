import SwiftUI
import SparkKit

extension ProjectSession {
    /// Fills the canvas prompt bar from a shot (the web's "Generate" in the shot detail): the
    /// shot's prompt, the model that made its picture when the workspace still offers it, and
    /// image or video after the selected take. Nothing is generated: the user sends from the
    /// prompt bar, which shows the price, as for any other generation.
    ///
    /// The canvas selection is cleared, since the prompt bar sends selected pictures as
    /// references. Returns a note for the user, or nil when there is nothing to add.
    func prefillGeneration(from shot: Shot) async -> String? {
        var source = GenerationSource.onCanvas(for: shot, nodes: canvas.allNodes)
        if source == nil {
            // The library knows how its generated files were made (free read).
            for url in GenerationSource.candidateURLs(for: shot) {
                if let asset = try? await api.assetDetails(url: url) {
                    let found = GenerationSource(asset)
                    if !found.isEmpty { source = found; break }
                }
            }
        }
        let fill = ShotGenerationPrefill(shot: shot, source: source)
        prompt.offer(fill.prompt, mode: fill.mode == .video ? .video : .image, from: .shot)
        if fill.mode == .image { prompt.negativePrompt = fill.negativePrompt ?? "" }
        var note: String?
        // The model that made the shot's media is selected when the workspace offers it. One
        // that is gone, or hidden until tried, is named, and the bar keeps its own model.
        switch fill.modelChoice(in: prompt.catalog) {
        case .select(let id): if fill.mode == .image { prompt.imageModelID = id } else { prompt.videoModelID = id }
        case .keep(let why): note = why
        case .none: break
        }
        canvas.selection = []
        prompt.requestFocus()
        if fill.prompt.isEmpty { note = L("shotGenerate.noDescription") }
        return note
    }
}

/// L("shotGenerate.button") in the shot inspector. Opens the canvas prompt bar filled in
/// from the shot; the paid request is only sent from there, with its price on the send button.
struct ShotGenerateSection: View {
    let session: ProjectSession
    let shot: Shot
    /// Shows the canvas, where the prompt bar is.
    let openCanvas: () -> Void
    @State private var note: String?
    @State private var busy = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                // action: shotInspector.genereraFranShotFyllerPromptraden
                Button(L("shotGenerate.button"), systemImage: "sparkles") {
                    busy = true
                    Task {
                        defer { busy = false }
                        note = await session.prefillGeneration(from: shot)
                        openCanvas()
                    }
                }
                .disabled(!session.canEdit || busy)
                .help(L("shotGenerate.help"))
                .accessibilityIdentifier("inspector.shot.generate")
                PaidNote(text: L("shotGenerate.note"))
                if let note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("inspector.shot.generateNote")
                }
            }
        }
        .onChange(of: shot.id) { note = nil }
    }
}
