import SwiftUI
import SparkKit

/// "Nytt från mall": pick a built-in structure, preview it, name the project and create it.
struct TemplateGallerySheet: View {
    let api: APIClient
    let workspaceId: String
    let onCreated: (Project) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var templates: [ProjectTemplateSummary] = []
    @State private var selectedId: String?
    @State private var detail: ProjectTemplate?
    @State private var name = ""
    @State private var busy = false
    @State private var message: String?
    /// nil = every category.
    @State private var category: String?

    /// Computed, so the titles follow the app's language (never a `static let`).
    private static var categoryTitles: [String: String] { [
        "commercial": L("templates.category.commercial"), "music": L("templates.category.music"), "narrative": L("templates.category.narrative"), "film": L("templates.category.film"),
        "documentary": L("templates.category.documentary"), "animation": L("templates.category.animation"), "general": L("templates.category.general"),
    ] }
    private var categories: [String] {
        Array(Set(templates.compactMap(\.category))).sorted { (Self.categoryTitles[$0] ?? $0) < (Self.categoryTitles[$1] ?? $1) }
    }
    private var shown: [ProjectTemplateSummary] {
        category.map { c in templates.filter { $0.category == c } } ?? templates
    }

    init(api: APIClient, workspaceId: String, onCreated: @escaping (Project) -> Void) {
        self.api = api
        self.workspaceId = workspaceId
        self.onCreated = onCreated
    }

    private let columns = [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 12)]

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                if categories.count > 1 {
                    // Segmented when every category fits; in a narrow sheet a pop-up menu, so
                    // nothing (least of all L("changes.all")) is clipped.
                    ViewThatFits(in: .horizontal) {
                        categoryPicker.sparkSegmented().fixedSize()
                        categoryPicker.pickerStyle(.menu).fixedSize()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .top], 16)
                }
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(shown) { t in card(t) }
                    }
                    .padding(16)
                }
            }
            .frame(minWidth: 420, idealWidth: 560)
            .overlay { if templates.isEmpty, message == nil { ProgressView() } }

            preview.frame(minWidth: 300, idealWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolSheetForm(L("templates.title"), subtitle: L("templates.subtitle"), size: .large) {
            // action: sheets.skapaProjektFranMall
            ToolSheetFormActions(confirmTitle: L("templates.create"),
                                 isDisabled: selectedId == nil || projectName.isEmpty,
                                 isWorking: busy) {
                Task { await create() }
            }
        }
        .task {
            do { templates = try await api.projectTemplates() } catch { message = UserFacingError.message(for: error) }
        }
        .task(id: selectedId) {
            detail = nil
            guard let selectedId else { return }
            detail = try? await api.projectTemplate(selectedId)
        }
    }

    private var categoryPicker: some View {
        // action: chrome.visaEllerDolj
        Picker(L("templates.category"), selection: $category) {
            Text(L("changes.all")).tag(String?.none)
            ForEach(categories, id: \.self) { Text(Self.categoryTitles[$0] ?? $0.capitalized).tag(Optional($0)) }
        }
        .labelsHidden()
        .accessibilityIdentifier("templates.category")
    }

    /// The chosen template's name: the placeholder of the name field, and the project's name
    /// when nothing is typed.
    private var suggestedName: String? {
        templates.first { $0.id == selectedId }.map { Self.localized($0).name }
    }

    private var projectName: String {
        ProjectTemplate.projectName(typed: name, suggested: suggestedName ?? "")
    }

    private func card(_ t: ProjectTemplateSummary) -> some View {
        let selected = t.id == selectedId
        let text = Self.localized(t)
        // action: sheets.skapaProjektFranMall
        return Button {
            // The name is only suggested (the field's placeholder), so typing never appends to it.
            selectedId = t.id
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: t.icon).font(.title2).foregroundStyle(Color.sparkAccent).accessibilityHidden(true)
                Text(text.name).font(.headline).lineLimit(2)
                if let d = text.description { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                Spacer(minLength: 0)
                Text(summary(t)).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.sparkAccent : Color(nsColor: .separatorColor),
                                                                      lineWidth: selected ? 2 : 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func summary(_ t: ProjectTemplateSummary) -> String {
        var parts: [String] = []
        if let s = t.sceneCount { parts.append(L("templates.scenes", count: s)) }
        if let s = t.shotCount { parts.append(L("templates.shots", count: s)) }
        if let d = t.estimatedDuration, d > 0 {
            parts.append(d >= 60 ? L("templates.minutes", Localization.number(Double(Int(d / 60)))) : "\(Int(d)) s")
        }
        return parts.joined(separator: " · ")
    }

    /// Names and descriptions in the app's language for the server's built-in templates, looked up by id
    /// (and by the English name, since ids differ between server versions). Unknown ones are shown as is.
    static func localized(_ t: ProjectTemplateSummary) -> (name: String, description: String?) {
        let key = t.id.lowercased()
        let name = t.name.lowercased()
        func has(_ needles: String...) -> Bool { needles.contains { key == $0 || name == $0 } }
        if has("commercial-30s", "commercial-30", "commercial", "30-second commercial") { // i18n:ok the server's own English names
            return (L("templates.commercial.name"), L("templates.commercial.text"))
        }
        if has("music-video", "music_video", "musicvideo", "music video") { // i18n:ok the server's own English names
            return (L("templates.musicVideo.name"), L("templates.musicVideo.text"))
        }
        if has("short-film", "short-film-5min", "short_film", "shortfilm", "short film (5 min)") { // i18n:ok the server's own English names
            return (L("templates.shortFilm.name"), L("templates.shortFilm.text"))
        }
        if has("documentary", "documentary-segment", "documentary_segment", "documentary segment") { // i18n:ok the server's own English names
            return (L("templates.documentary.name"), L("templates.documentary.text"))
        }
        if has("animation", "animation-project", "animation_project", "animation project") { // i18n:ok the server's own English names
            return (L("templates.animation.name"), L("templates.animation.text"))
        }
        if has("blank", "blank-project", "blank_project", "blank project") { // i18n:ok the server's own English names
            return (L("templates.blank.name"), L("templates.blank.text"))
        }
        return (t.name, t.description)
    }

    /// Shot types in templates are free text from the server (`close-up`, `wide`, `various`…).
    static func shotTypeTitle(_ raw: String) -> String {
        switch raw.lowercased().replacingOccurrences(of: "_", with: "-") {
        case "wide", "wide-shot": L("templates.shotType.wide")
        case "full", "full-shot": L("templates.shotType.full")
        case "medium", "medium-shot": L("templates.shotType.medium")
        case "close-up", "closeup", "close": L("templates.shotType.closeUp")
        case "extreme-close-up", "extreme-closeup": L("templates.shotType.extremeCloseUp")
        case "over-shoulder", "over-the-shoulder": L("templates.shotType.overShoulder")
        case "aerial", "drone": L("templates.shotType.aerial")
        case "pov": L("templates.shotType.pov")
        case "two-shot": L("templates.shotType.twoShot")
        case "establishing": L("templates.shotType.establishing")
        case "insert": L("templates.shotType.insert")
        case "various": L("templates.shotType.various")
        default: raw
        }
    }

    @ViewBuilder private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    FormTextField(L("templates.projectName"), text: $name, prompt: suggestedName ?? L("templates.projectName.prompt"), width: nil)
                }
                if let detail {
                    ForEach(Array(detail.stories.enumerated()), id: \.offset) { _, story in
                        Section(story.name) {
                            ForEach(Array(story.scenes.enumerated()), id: \.offset) { _, scene in
                                DisclosureGroup {
                                    ForEach(Array(scene.shots.enumerated()), id: \.offset) { i, shot in
                                        VStack(alignment: .leading) {
                                            Text([L("templates.shot", Localization.number(Double(i + 1))), shot.shotType.map(Self.shotTypeTitle),
                                                  shot.duration.map { "\(Int($0)) s" }].compactMap { $0 }.joined(separator: " · "))
                                                .font(.caption.bold())
                                            if let d = shot.description { Text(d).font(.caption).foregroundStyle(.secondary) }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(scene.name)
                                        Text(L("templates.shots", count: scene.shots.count)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } else if selectedId != nil {
                    ProgressView()
                } else {
                    Text(L("templates.choose")).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            ToolMessage(text: message)
        }
    }

    private func create() async {
        guard let selectedId else { return }
        busy = true; defer { busy = false }
        do {
            let project = try await api.applyTemplate(selectedId, workspaceId: workspaceId,
                                                      projectName: projectName)
            onCreated(project)
            dismiss()
        } catch {
            if case APIError.server(403, _, _) = error { message = L("templates.needEdit") }
            else { message = UserFacingError.message(for: error) }
        }
    }
}
