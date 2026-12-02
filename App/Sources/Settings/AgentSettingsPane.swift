import SwiftUI
import AppKit
import SparkKit

/// Inställningar › Agenter: where the local agent API answers, and the folders an agent may
/// read and write project packages in (`project.exportPackage`, `project.importPackage`).
/// Nothing outside these folders is ever opened or written for an agent (`AgentFolderAccess`).
struct AgentSettingsPane: View {
    private let agent = AgentController.shared
    private let folders = AgentFolderStore.shared
    @State private var error: String?
    /// The folder whose approval is being asked about (as a key on this Mac asks).
    @State private var removing: URL?

    var body: some View {
        Form {
            Section {
                if let guide = agent.guideURL {
                    LabeledContent(L("settings.agents.address")) {
                        Text(verbatim: guide).textSelection(.enabled).font(.body.monospaced())
                    }
                    .accessibilityIdentifier("settings.agents.address")
                } else {
                    StatusLabel(.info, L("settings.agents.notRunning"), prominent: false)
                        .accessibilityIdentifier("settings.agents.notRunning")
                }
            }
            Section {
                if folders.folders.isEmpty {
                    Text(L("settings.agents.folders.none"))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.agents.folders.none")
                }
                ForEach(folders.folders, id: \.self) { folder in
                    HStack {
                        Label {
                            Text(verbatim: folder.path).lineLimit(1).truncationMode(.middle).help(folder.path)
                        } icon: {
                            Image(systemName: "folder")
                        }
                        Spacer()
                        Button(L("common.remove")) { removing = folder }
                            .accessibilityLabel(L("settings.agents.folders.remove.spoken", folder.lastPathComponent))
                            .accessibilityIdentifier("settings.agents.folders.remove.\(folder.lastPathComponent)")
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("settings.agents.folder.\(folder.lastPathComponent)")
                }
                Button(L("settings.agents.folders.add"), systemImage: "folder.badge.plus") { add() }
                    .accessibilityIdentifier("settings.agents.folders.add")
                if let error {
                    StatusLabel(.error, error)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.agents.folders.error")
                }
            } header: {
                Text(L("settings.agents.folders"))
            } footer: {
                Text(L("settings.agents.folders.footer"))
            }
        }
        .formStyle(.grouped)
        // Agents lose the folder until it is chosen again: asked first, Avbryt the default.
        .confirmDestructive(L("settings.agents.folders.remove.question", removing?.lastPathComponent ?? ""),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            message: L("settings.agents.folders.remove.message"), actionTitle: L("common.remove")) {
            if let folder = removing { folders.remove(folder) }
            removing = nil
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = L("settings.agents.folders.panel.message")
        panel.prompt = L("settings.agents.folders.panel.prompt")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try folders.add(url)
            error = nil
        } catch {
            self.error = L("settings.agents.folders.failed", error.localizedDescription)
        }
    }
}
