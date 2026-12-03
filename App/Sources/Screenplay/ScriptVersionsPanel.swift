import SwiftUI
import SparkKit

/// Script versions: save, compare with the current text or another version (line diff), read a
/// version as it was, and restore through the live session, so every connected editor sees it.
struct ScriptVersionsPanel: View {
    let api: APIClient
    let scriptId: String
    let session: ScreenplaySession
    @State private var versions: [ScriptVersion] = []
    @State private var selected: ScriptVersion.ID?
    @State private var content: [String: ScriptVersionContent] = [:]
    @State private var label = ""
    @State private var error: String?
    /// Spara version waits for the live document to be stored (2,5 s) and then for the server:
    /// it shows that, and takes no second click meanwhile.
    @State private var work = InFlight<String>()
    @State private var confirmRestore = false
    /// What the selected version is compared with: `nil` is the script as it is now.
    @State private var compareWith: ScriptVersion.ID?
    @State private var showText = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField(L("scriptVersions.label.spoken"), text: $label, prompt: Text(L("scriptVersions.label.placeholder"))).followsAccessibilityValue($label).labelsHidden()
                    .textFieldStyle(.roundedBorder).onSubmit { Task { await save() } }
                // action: script.sparaVersion
                Button(L("scriptVersions.save")) { Task { await save() } }.disabled(!session.canEdit || work.isWorking("save"))
                    .accessibilityIdentifier("scriptVersions.save")
            }
            .padding(8)
            if work.isWorking("save") {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("scriptVersions.saving")).foregroundStyle(.secondary)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("scriptVersions.saving")
            }
            // action: script.valjaJamforaOchVisaVersion
            List(versions, selection: $selected) { v in
                HStack {
                    if let color = v.revisionColor { Circle().fill(revisionColor(color)).frame(width: 8, height: 8) }
                    VStack(alignment: .leading) {
                        Text(v.label ?? L("scriptVersions.unnamed")).lineLimit(1)
                        Text(v.wordCount.map { L("scriptVersions.meta.words", count: $0, v.createdAt.formatted(date: .abbreviated, time: .shortened)) }
                             ?? v.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tag(v.id)
            }
            .frame(minHeight: 140)
            .overlay {
                if versions.isEmpty {
                    ContentUnavailableView(L("scriptVersions.empty.title"), systemImage: "clock.arrow.circlepath",
                                           description: Text(L("scriptVersions.empty.text")))
                }
            }
            if !versions.isEmpty { Divider() }
            if let id = selected, let version = content[id] {
                let other = otherBlocks
                HStack {
                    // action: script.valjaJamforaOchVisaVersion
                    Picker(L("scriptVersions.compareWith"), selection: $compareWith) {
                        Text(L("scriptVersions.current")).tag(ScriptVersion.ID?.none)
                        ForEach(versions.filter { $0.id != id }) { v in
                            Text(title(v)).tag(Optional(v.id))
                        }
                    }
                    .accessibilityIdentifier("screenplay.versions.compareWith")
                    Spacer(minLength: 4)
                    // The picker gives way, the button keeps its whole title.
                    // action: script.valjaJamforaOchVisaVersion
                    Toggle(L("scriptVersions.showText"), isOn: $showText).toggleStyle(.button).fixedSize()
                        .help(L("scriptVersions.showText.help"))
                        .accessibilityIdentifier("screenplay.versions.preview")
                }
                .padding(.horizontal, 8).padding(.top, 6)
                if showText {
                    ScrollView {
                        Text(ScreenplayText.plainText(from: version.blocks))
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                } else if let other {
                    let diff = diff(selected: id, blocks: version.blocks, other: other)
                    HStack {
                        Text("+\(diff.added) −\(diff.removed)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    LineDiffView(diff: diff)
                } else {
                    Text(L("scriptVersions.loading")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack {
                    Spacer()
                    // action: script.aterstallVersion
                    Button(L("scriptVersions.restore")) { confirmRestore = true }.disabled(!session.canEdit)
                }
                .padding(8)
            } else if !versions.isEmpty {
                Text(selected == nil ? L("scriptVersions.choose") : L("scriptVersions.loading"))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ToolError(message: error).padding(error == nil ? 0 : 6)
        }
        .task { await load() }
        .task(id: selected) { await fetch(selected) }
        .task(id: compareWith) { await fetch(compareWith) }
        .onChange(of: selected) { if compareWith == selected { compareWith = nil } }
        .confirmationDialog(L("scriptVersions.restore.title"), isPresented: $confirmRestore) {
            // action: script.aterstallVersion
            Button(L("common.restore")) { Task { await restore() } }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
        } message: {
            Text(L("scriptVersions.restore.message"))
        }
    }

    private func fetch(_ id: ScriptVersion.ID?) async {
        guard let id, content[id] == nil else { return }
        do { content[id] = try await api.scriptVersionContent(scriptId: scriptId, versionId: id) }
        catch is CancellationError {}
        catch { self.error = UserFacingError.message(for: error) }
    }

    private func version(_ id: ScriptVersion.ID) -> ScriptVersion? { versions.first { $0.id == id } }

    /// What the selected version is compared with; `nil` while that version loads.
    private var otherBlocks: [ScreenplayBlock]? {
        guard let compareWith else { return session.blocks }
        return content[compareWith]?.blocks
    }

    /// The older text on the − side: the selected version against now, or the older of two versions.
    private func diff(selected: ScriptVersion.ID, blocks: [ScreenplayBlock], other: [ScreenplayBlock]) -> ScriptLineDiff {
        var selectedIsOlder = true
        if let compareWith, let a = version(selected), let b = version(compareWith) { selectedIsOlder = a.createdAt <= b.createdAt }
        let mine = ScriptLineDiff.lines(blocks), theirs = ScriptLineDiff.lines(other)
        return selectedIsOlder ? ScriptLineDiff(old: mine, new: theirs) : ScriptLineDiff(old: theirs, new: mine)
    }

    private func title(_ v: ScriptVersion) -> String {
        "\(v.label ?? L("scriptVersions.unnamed")) – \(v.createdAt.formatted(date: .abbreviated, time: .shortened))"
    }

    /// A script without versions gets an empty list and the "Inga versioner" state. The load is
    /// cancelled when the panel goes away (another tool, another script); that is not an error,
    /// and a load that succeeds clears an earlier error.
    private func load() async {
        do {
            versions = try await api.scriptVersions(scriptId: scriptId)
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }

    private func save() async {
        // One version per click: a second click or Return while this one waits does nothing.
        await work.run("save") {
            let typed = label
            await session.flushNow()
            // Hocuspocus stores the live document after a short debounce; versions copy the stored text.
            try? await Task.sleep(for: .seconds(2.5))
            let l = typed.trimmingCharacters(in: .whitespaces)
            do {
                try await api.saveScriptVersion(scriptId: scriptId, label: l.isEmpty ? nil : l)
                // Emptied only if it reads as when Spara was pressed: a new label typed meanwhile stays.
                if label == typed { label = "" }
                await load()
            } catch { self.error = UserFacingError.message(for: error) }
        }
    }

    private func restore() async {
        guard let id = selected, let version = content[id] else { return }
        await session.flushNow()
        try? await Task.sleep(for: .seconds(2.5))
        do {
            try await api.saveScriptVersion(scriptId: scriptId, label: L("scriptVersions.beforeRestore"))
            session.replaceAll(with: version.blocks, name: L("screenplay.step.restoreVersion"))
            await session.flushNow()
            await load()
        } catch { self.error = UserFacingError.message(for: error) }
    }

    /// The goldenrod revision as a muted khaki (#BDB76B): a paper colour of its own beside the
    /// yellow revision, and not the saturated orange it was, which is the app's accent.
    private static let goldenrod = Color(red: 0.74, green: 0.72, blue: 0.42)

    private func revisionColor(_ name: String) -> Color {
        switch name {
        case "blue": .blue; case "pink": .pink; case "yellow": .yellow; case "green": .green // status:ok category: revision colours
        case "goldenrod": Self.goldenrod; case "salmon": .red.opacity(0.7); case "lavender": .purple.opacity(0.6) // status:ok category: revision colours
        default: .brown.opacity(0.5)
        }
    }
}
