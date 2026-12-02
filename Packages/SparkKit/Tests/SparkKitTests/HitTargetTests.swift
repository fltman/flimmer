import AppKit
import SwiftUI
import Testing
@testable import SparkKit

/// What a pointer presses is at least 24×24 pt (`HitTarget`): measured off-screen for the
/// shared label style and modifier, and by the source for the controls the accessibility pass
/// found too small (the app has no unit-test target).
@Suite @MainActor struct HitTargetTests {
    static func size<V: View>(_ view: V) -> CGSize {
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    @Test func anIconOnlyBorderlessButtonIsAtLeast24PointsEachWay() {
        #expect(HitTarget.minimumSide >= 24)
        for symbol in ["xmark", "chevron.up", "play.fill", "square.and.arrow.down", "info.circle"] {
            for control in [ControlSize.mini, .small, .regular] {
                let plain = Self.size(Button("Stäng", systemImage: symbol) {}.labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(control))
                let sized = Self.size(Button("Stäng", systemImage: symbol) {}.labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).controlSize(control))
                #expect(sized.width >= 24 && sized.height >= 24, "\(symbol) \(control): \(sized)")
                // The test would have caught the fault: the plain form is smaller than 24 pt.
                #expect(plain.width < 24 || plain.height < 24, "\(symbol) \(control): \(plain)")
            }
        }
        let toggle = Self.size(Toggle("Info", systemImage: "info.circle", isOn: .constant(false)).toggleStyle(.button).labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless))
        #expect(toggle.width >= 24 && toggle.height >= 24, "\(toggle)")
    }

    @Test func aSmallLabelGetsTheRoomAndALargeOneIsLeftAlone() {
        let small = Self.size(Button {} label: { Image(systemName: "play.fill").minimumHitTarget() }.buttonStyle(.borderless))
        #expect(small.width >= 24 && small.height >= 24, "\(small)")
        let word = Self.size(Button {} label: { Text("Lös").font(.caption).minimumHitTarget() }.buttonStyle(.link))
        #expect(word.width >= 24 && word.height >= 24, "\(word)")
        let large = Self.size(Button {} label: { Color.clear.frame(width: 80, height: 40).minimumHitTarget() }.buttonStyle(.plain))
        #expect(large == CGSize(width: 80, height: 40))
    }

    @Test func aDrawnButtonsFrameGrowsAboutItsCentre() {
        let small = HitTarget.expanded(CGRect(x: 100, y: 50, width: 10, height: 6))
        #expect(small == CGRect(x: 93, y: 41, width: 24, height: 24))
        let large = CGRect(x: 0, y: 0, width: 36, height: 30)
        #expect(HitTarget.expanded(large) == large)
        let mixed = HitTarget.expanded(CGRect(x: 0, y: 0, width: 40, height: 12))
        #expect(mixed == CGRect(x: 0, y: -6, width: 40, height: 24))
    }

    nonisolated static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    nonisolated static func source(_ path: String) throws -> String { AppSource.defaultKeysSpelledOut(try SourceCorpus.text("App/Sources/\(path)")) }
    /// `source`, off the main actor: for a test that stays on it for the rest of its work.
    @concurrent nonisolated static func load(_ path: String) async throws -> String { try source(path) }
    /// The lines of the view chain that ends with `identifier` (from the nearest `Button`,
    /// `Toggle`, `Menu`, `Picker`, `TextField`, `SecureField` or `Link` above it).
    nonisolated static func chain(endingAt identifier: String, in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let at = lines.firstIndex(where: { $0.contains(".accessibilityIdentifier(\"\(identifier)") }) else { return nil }
        var start = at
        while start > 0, !["Button", "Toggle", "Menu", "Picker", "TextField", "SecureField", "Link"].contains(where: { lines[start].trimmingCharacters(in: .whitespaces).hasPrefix($0) }) { start -= 1 }
        return lines[start...at].joined(separator: "\n")
    }

    /// The controls the pass measured under 24 pt each have the room now, by one of the two
    /// shared forms.
    @Test @concurrent nonisolated func theControlsThePassFoundTooSmallHaveTheRoom() async throws {
        let lightbox = try Self.source("Canvas/Lightbox.swift")
        // The bar's buttons share one label style: close, save, info, compare.
        #expect(lightbox.contains(".labelStyle(.iconOnlyHitTarget)") && !lightbox.contains(".labelStyle(.iconOnly)"))
        let timeline = try Self.source("Timeline/TimelineScreen.swift")
        for id in ["timeline.play", "timeline.toStart", "timeline.split", "timeline.addAudio", "timeline.videoAudio", "timeline.snap", "timeline.follow", "timeline.track.lock."] {
            let chain = try #require(Self.chain(endingAt: id, in: timeline), "\(id)")
            #expect(chain.contains(".minimumHitTarget()"), "\(id): \(chain)")
        }
        let toggle = try #require(timeline.range(of: "private func trackToggle("))
        #expect(timeline[toggle.lowerBound...].prefix(800).contains(".minimumHitTarget()"), "timeline.track.mute/solo")
        let shots = try Self.source("Shots/ShotViews.swift")
        let header = try #require(shots.range(of: "private func headerActions("))
        let headerText = shots[header.lowerBound...].prefix(1800)
        #expect(headerText.contains("inspector.shot.previous") && headerText.contains("inspector.shot.next"))
        #expect(headerText.contains(".labelStyle(.iconOnlyHitTarget)") && !headerText.contains(".labelStyle(.iconOnly)"))
        for id in ["comment.reply\")", "comment.resolve\")"] {
            let chain = try #require(Self.chain(endingAt: id, in: shots), "\(id)")
            #expect(chain.contains(".minimumHitTarget()"), "\(id)")
        }
        let browser = try Self.source("Projects/ProjectBrowserView.swift")
        let missing = try #require(Self.chain(endingAt: "project.missingMedia.", in: browser))
        #expect(missing.contains(".minimumHitTarget()"))
        // The play button drawn on a canvas sound: the frame VoiceOver gets and the pointer's.
        let accessibility = try Self.source("Canvas/CanvasAccessibility.swift")
        #expect(accessibility.contains("HitTarget.expanded(viewRect(fromWorld: world))"))
        let canvas = try Self.source("Canvas/CanvasNSView.swift")
        #expect(canvas.contains("HitTarget.expanded(viewRect(fromWorld: button))"))
    }

    /// No symbol-only borderless button is left at the symbol's own size, anywhere in the app.
    @Test @concurrent nonisolated func noIconOnlyBorderlessButtonIsLeftAtTheSymbolsSize() async throws {
        let files = SourceCorpus.urls(under: "App/Sources")
        #expect(files.count > 100)
        for file in files {
            let text = try SourceCorpus.text(at: file)
            for (index, line) in text.components(separatedBy: "\n").enumerated() where line.contains(".labelStyle(.iconOnly)") {
                #expect(!line.contains(".buttonStyle(.borderless)") && !line.contains(".buttonStyle(.plain)"), "\(file.lastPathComponent):\(index + 1)")
            }
        }
    }

    // MARK: Identifiers on the controls of sheets

    /// Controls in `text` (a Button, a field, a picker, a toggle, a link) whose own chain has no
    /// `.accessibilityIdentifier(`. A chain is the control's line and what follows it deeper, or
    /// at the same depth as a modifier or a closing brace. Controls drawn by the system (the
    /// buttons of an alert or a confirmation, the items of a menu) cannot carry one and are
    /// left out, as is a `Button` that is a view's whole body behind a custom view's identifier.
    nonisolated static func controlsWithoutIdentifier(in text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        func indent(_ line: String) -> Int { line.prefix { $0 == " " }.count }
        func trimmed(_ line: String) -> String { line.trimmingCharacters(in: .whitespaces) }
        let controls = ["Button(", "Button {", "TextField(", "SecureField(", "Picker(", "Toggle(", "Link(", "FormTextField("]
        let systemDrawn = [".confirmationDialog(", ".alert(", "Menu(", "Menu {", ".contextMenu", ".confirmDelete(", "Picker("]
        var found: [String] = []
        for (index, line) in lines.enumerated() {
            let text = trimmed(line)
            guard controls.contains(where: { text.hasPrefix($0) }) else { continue }
            let level = indent(line)
            // Inside something the system draws?
            var inside = false, at = index - 1, depth = level
            while at >= 0, depth > 0 {
                let other = lines[at]
                if !trimmed(other).isEmpty, indent(other) < depth {
                    depth = indent(other)
                    if systemDrawn.contains(where: { trimmed(other).hasPrefix($0) || (trimmed(other).hasPrefix(".") && trimmed(other).contains($0)) }) { inside = true; break }
                }
                at -= 1
            }
            if inside { continue }
            var end = index + 1
            while end < lines.count {
                let other = lines[end], otherText = trimmed(other)
                if otherText.isEmpty { end += 1; continue }
                if indent(other) > level || (indent(other) == level && (otherText.hasPrefix(".") || otherText.hasPrefix("}") || otherText.hasPrefix(")"))) { end += 1 } else { break }
            }
            if !lines[index..<end].contains(where: { $0.contains(".accessibilityIdentifier(") || $0.contains("identifier: \"") }) { found.append("line \(index + 1): \(text.prefix(60))") }
        }
        return found
    }

    nonisolated static func part(of text: String, from start: String, to end: String) throws -> String {
        let from = try #require(text.range(of: start), "\(start)")
        let to = try #require(text.range(of: end, range: from.upperBound..<text.endIndex), "\(end)")
        return String(text[from.lowerBound..<to.lowerBound])
    }

    /// Every control of these sheets and panels has an identifier of its own (the pass found
    /// them by role and title, which change when a text is improved): the name sheet (new
    /// project, rename, new story, new scene), the project's members, and a
    /// shot's comments.
    @Test @concurrent nonisolated func theControlsOfTheSheetsHaveIdentifiers() async throws {
        let browser = try Self.source("Projects/ProjectBrowserView.swift")
        let name = Self.controlsWithoutIdentifier(in: try Self.part(of: browser, from: "struct NameSheet: View", to: "private struct NewProjectSheet"))
        #expect(name.isEmpty, "the name sheet: \(name)")
        let settings = try Self.source("Settings/WorkspaceSettingsSheet.swift")
        let members = Self.controlsWithoutIdentifier(in: try Self.part(of: settings, from: "struct ProjectMembersSheet", to: "private func roleTitle"))
        #expect(members.isEmpty, "the project members sheet: \(members)")
        let shots = try Self.source("Shots/ShotViews.swift")
        let comments = Self.controlsWithoutIdentifier(in: try Self.part(of: shots, from: "struct CommentsSection: View", to: "struct ModeOptionsBar"))
        #expect(comments.isEmpty, "a shot's comments: \(comments)")
        for id in ["newScene", "newStory"] { #expect(shots.contains("identifier: \"\(id)\""), "\(id)") }
        #expect(!shots.contains(".alert(\"Ny scen\"") && !shots.contains(".alert(\"Ny story\""))
        for id in ["storyboard.newShot.", "shotList.layout.table", "shotList.layout.board", "comment.field", "comment.send", "scenePicker"] {
            #expect(shots.contains(".accessibilityIdentifier(\"\(id)"), "\(id)")
        }
    }

    /// The rule catches what it is for.
    @Test func theIdentifierRuleFindsABareControl() {
        let bare = """
        HStack {
            TextField("E-post", text: $email)
                .labelsHidden()
            Button("Lägg till") { add() }
                .disabled(email.isEmpty)
                .accessibilityIdentifier("members.add")
        }
        .confirmationDialog("Ta bort?", item: $removing) { member in
            Button("Ta bort", role: .destructive) { remove(member) }
        }
        """
        #expect(Self.controlsWithoutIdentifier(in: bare) == ["line 2: TextField(\"E-post\", text: $email)"])
    }
}
