import SwiftUI
import SparkKit

/// The script's scenes as a beat board beside it: click a scene to go to it, drag (or use the
/// arrows) to move a whole scene. A structure template shows which beat each scene falls on,
/// and can be laid into the script as a skeleton of headings.
struct ScriptStructurePanel: View {
    let api: APIClient
    let scriptId: String
    let session: ScreenplaySession
    let cursor: ScreenplayEditorCursor

    @AppStorage("screenplay.structureTemplate") private var templateId = ""
    @State private var custom: [StructureTemplate] = CustomStructureTemplates().all
    @State private var proposal: ScriptChangeProposal?
    @State private var showNewTemplate = false
    @State private var deletingTemplate: StructureTemplate?
    @State private var error: String?

    private var templates: [StructureTemplate] { StructureTemplate.builtIn + custom }
    private var template: StructureTemplate? { templates.first { $0.id == templateId } }
    private var beats: [ScreenplayBeat] { ScreenplayBeats.beats(in: session.blocks) }

    var body: some View {
        VStack(spacing: 0) {
            templateBar.padding(10)
            Divider()
            List {
                Section {
                    ForEach(beats) { beat in row(beat) }
                        // action: script.flyttaScenUppNedEller
                        .onMove { from, to in
                            guard let first = from.first else { return }
                            move(first, to: to > first ? to - 1 : to)
                        }
                } header: {
                    Text(beats.isEmpty ? "" : L("scriptStructure.scenes", count: beats.count))
                }
            }
            .overlay {
                if beats.isEmpty {
                    ContentUnavailableView(L("scriptStructure.empty.title"), systemImage: "rectangle.split.3x1",
                                           description: Text(L("scriptStructure.empty.text")))
                }
            }
            ToolError(message: error).padding(error == nil ? 0 : 6)
        }
        .appSheet(item: $proposal) { ApplyScriptChangeSheet(api: api, scriptId: scriptId, session: session, proposal: $0) }
        .appSheet(isPresented: $showNewTemplate) {
            NewStructureTemplateSheet { name, author, beats in
                if let t = CustomStructureTemplates().add(name: name, author: author, beats: beats) {
                    custom = CustomStructureTemplates().all
                    templateId = t.id
                }
            }
        }
        .confirmDelete($deletingTemplate, title: { ConfirmText.delete($0.name, fallback: L("confirm.delete.thing.template")) }) { t in
            CustomStructureTemplates().remove(t.id)
            custom = CustomStructureTemplates().all
            if templateId == t.id { templateId = "" }
        }
    }

    // MARK: Template

    private var templateBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                // action: script.valjaStrukturmall
                Picker(L("scriptStructure.template"), selection: $templateId) {
                    Text(L("scriptStructure.noTemplate")).tag("")
                    Section(L("scriptStructure.builtIn")) {
                        ForEach(StructureTemplate.builtIn) { Text($0.name).tag($0.id) }
                    }
                    if !custom.isEmpty {
                        Section(L("scriptStructure.custom")) {
                            ForEach(custom) { Text($0.name).tag($0.id) }
                        }
                    }
                }
                .accessibilityIdentifier("screenplay.structure.template")
                Menu {
                    // action: script.laggInMallenIManuset
                    Button(L("scriptStructure.insert"), systemImage: "text.insert") {
                        if let template {
                            proposal = ScriptChangeProposal(title: L("scriptStructure.proposal.title", template.name), blocks: template.blocks,
                                                            defaultPlacement: session.blocks.allSatisfy { $0.text.isEmpty } ? .wholeScript : .append)
                        }
                    }
                    .disabled(template == nil || !session.canEdit)
                    Divider()
                    // action: script.nyEgenMall
                    Button(L("scriptStructure.newTemplate"), systemImage: "plus") { showNewTemplate = true }
                    if let template, template.isCustom {
                        // action: script.raderaEgenMall
                        Button(L("scriptStructure.deleteTemplate"), systemImage: "trash", role: .destructive) { deletingTemplate = template }
                    }
                } label: {
                    Label(L("scriptStructure.templateActions"), systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel(L("scriptStructure.templateActions"))
                .accessibilityIdentifier("screenplay.structure.menu")
            }
            if let template {
                Text(L("scriptStructure.templateInfo", count: template.beats.count, template.author))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: A scene

    private func row(_ beat: ScreenplayBeat) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(color(beat.id)).frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                if let step = template?.beat(forScene: beat.id, sceneCount: beats.count) {
                    Text(step.label).font(.caption2.bold()).foregroundStyle(Color.sparkAccent).lineLimit(1)
                }
                Text(beat.heading.isEmpty ? L("scriptStructure.emptyHeading") : beat.heading.uppercased())
                    .font(.system(.callout, design: .monospaced).bold()).lineLimit(2)
                if !beat.excerpt.isEmpty {
                    Text(beat.excerpt).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            // action: script.gaTillScen
            .onTapGesture { cursor.reveal(block: beat.blockIndex, range: NSRange(location: 0, length: 0)) }
            VStack(spacing: 2) {
                // action: script.flyttaScenUppNedEller
                Button(L("scriptStructure.moveUp"), systemImage: "chevron.up") { move(beat.id, to: beat.id - 1) }
                    .disabled(beat.id == 0 || !session.canEdit)
                // action: script.flyttaScenUppNedEller
                Button(L("scriptStructure.moveDown"), systemImage: "chevron.down") { move(beat.id, to: beat.id + 1) }
                    .disabled(beat.id == beats.count - 1 || !session.canEdit)
            }
            .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).controlSize(.small)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        // action: script.gaTillScen
        .accessibilityAction(named: L("scriptStructure.goToScene")) { cursor.reveal(block: beat.blockIndex, range: NSRange(location: 0, length: 0)) }
        .accessibilityIdentifier("screenplay.structure.scene")
    }

    private func color(_ index: Int) -> Color {
        let palette: [Color] = [.blue, .pink, .green, .yellow, .indigo, .red, .purple, .teal] // status:ok category: one colour per part of the structure
        return palette[index % palette.count]
    }

    private func move(_ from: Int, to: Int) {
        guard session.canEdit, to >= 0, to < beats.count, from != to else { return }
        // Through the editor, so the move can be undone with ⌘Z like typing.
        let moved = ScreenplayBeats.moveScene(from: from, to: to, in: cursor.isAvailable ? cursor.blocks : session.blocks)
        if !cursor.replaceDocument(with: moved, actionName: L("screenplay.step.moveScene")) {
            error = L("scriptStructure.cannotEdit")
        } else {
            error = nil
        }
    }
}

/// A structure template of one's own: name, author and the steps with their position.
private struct NewStructureTemplateSheet: View {
    let save: (String, String, [StructureBeat]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var author = ""
    @State private var steps: [Step] = [Step(label: L("scriptStructure.newTemplate.firstStep"), percentage: 5)]

    struct Step: Identifiable {
        let id = UUID()
        var label = ""
        var description = ""
        var percentage = 0
    }

    var body: some View {
        Form {
            Section {
                TextField(L("common.name"), text: $name).followsAccessibilityValue($name)
                TextField(L("scriptStructure.newTemplate.author"), text: $author, prompt: Text(L("scriptStructure.newTemplate.authorPrompt"))).followsAccessibilityValue($author)
            }
            Section(L("scriptStructure.newTemplate.steps")) {
                ForEach($steps) { $step in
                    VStack(alignment: .leading) {
                        HStack {
                            TextField(L("scriptStructure.newTemplate.step"), text: $step.label, prompt: Text(L("scriptStructure.newTemplate.stepPrompt"))).followsAccessibilityValue($step.label)
                            // action: script.nyEgenMall
                            Stepper((Double(step.percentage) / 100).formatted(.percent.locale(Localization.locale)), value: $step.percentage, in: 0...100, step: 5).fixedSize()
                            // action: script.nyEgenMall
                            Button(L("scriptStructure.newTemplate.deleteStep"), systemImage: "minus.circle") { steps.removeAll { $0.id == step.id } }
                                .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                        }
                        TextField(L("scriptStructure.newTemplate.description"), text: $step.description, prompt: Text(L("scriptStructure.newTemplate.descriptionPrompt")))
                            .followsAccessibilityValue($step.description)
                            .font(.callout)
                    }
                }
                // action: script.nyEgenMall
                Button(L("scriptStructure.newTemplate.addStep"), systemImage: "plus") {
                    steps.append(Step(percentage: min((steps.last?.percentage ?? 0) + 10, 99)))
                }
            }
            Text(L("scriptStructure.newTemplate.note")).font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .toolSheetForm(L("scriptStructure.newTemplate.title"), size: .medium) {
            // action: script.nyEgenMall
            ToolSheetFormActions(confirmTitle: L("scriptStructure.newTemplate.save"),
                                 isDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty
                                    || !steps.contains { !$0.label.trimmingCharacters(in: .whitespaces).isEmpty }) {
                save(name, author, steps.map { StructureBeat(label: $0.label, description: $0.description, percentage: $0.percentage) })
                dismiss()
            }
        }
    }
}
