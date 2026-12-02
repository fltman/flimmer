import SwiftUI
import SparkKit

/// Location scout reports: per location, with photos, practical notes, rating and approval.
struct ScoutsSheet: View {
    let session: ProjectSession
    @State private var locationId: String?
    @State private var reports: [ScoutReport] = []
    @State private var reportId: String?
    @State private var draft = ScoutReportDraft()
    @State private var photoURLs: [String: String] = [:]
    @State private var message: String?
    @State private var busy = false
    @State private var confirmDelete = false
    @State private var photoToRemove: String?

    init(session: ProjectSession) { self.session = session }

    private var locations: [LibraryEntity] { session.library.entities(of: .location) }
    private var current: ScoutReport? { reports.first { $0.id == reportId } }
    private var dirty: Bool { current.map { ScoutReportDraft($0) != draft } ?? false }

    var body: some View {
        Group {
            if locations.isEmpty {
                ContentUnavailableView(L("scouts.noLocations"), systemImage: "mappin.slash",
                                       description: Text(L("scouts.noLocations.text")))
            } else {
                panes
            }
        }
        .toolSheet(L("scouts.title"), subtitle: L("scouts.subtitle"), size: .large)
        .task {
            if session.library.entities.isEmpty { await session.library.load() }
            if locationId == nil { locationId = locations.first?.id }
        }
        .task(id: locationId) { await loadReports() }
        .onChange(of: reportId) { draft = current.map(ScoutReportDraft.init) ?? ScoutReportDraft() }
        .confirmDestructive(L("scouts.delete.title"), isPresented: $confirmDelete) { Task { await deleteCurrent() } }
        .confirmDelete($photoToRemove, title: { _ in L("scouts.removePhoto.title") },
                       message: L("scouts.removePhoto.message")) { id in
            draft.photoAssetIds.removeAll { $0 == id }
        }
    }

    private var panes: some View {
        HSplitView {
            List(selection: $locationId) {
                Section(L("scouts.locations")) {
                    ForEach(locations) { loc in
                        Label(loc.name, systemImage: "mappin.and.ellipse").tag(loc.id)
                    }
                }
            }
            .frame(minWidth: 170, idealWidth: 200, maxWidth: 260)

            List(selection: $reportId) {
                ForEach(reports) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(r.visitDate?.formatted(date: .abbreviated, time: .omitted) ?? r.createdAt.formatted(date: .abbreviated, time: .omitted))
                            Spacer()
                            statusBadge(r.status)
                        }
                        if let a = r.address, !a.isEmpty { Text(a).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        if let rating = r.overallRating {
                            Text(String(repeating: "★", count: rating)).font(.caption).foregroundStyle(.yellow) // status:ok category: rating stars
                                .accessibilityLabel(L("scouts.rating.spoken", Localization.number(Double(rating))))
                        }
                    }
                    .tag(r.id)
                }
            }
            .safeAreaInset(edge: .bottom) {
                // action: sheets.rekognoseringNyRapport
                Button(L("scouts.newReport"), systemImage: "plus") { Task { await create() } }
                    .buttonStyle(.borderless).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(locationId == nil || !session.canEdit || busy)
            }
            // After the inset, so the whole pane (list and its bottom button) has the width limit.
            .frame(minWidth: 200, idealWidth: 230, maxWidth: 300)

            editor.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func statusBadge(_ s: ScoutReport.Status) -> some View {
        let kind: StatusKind? = switch s {
        case .draft: nil
        case .submitted: .progress
        case .approved: .success
        case .rejected: .error
        }
        return StatusChip(kind, s.title)
    }

    @ViewBuilder private var editor: some View {
        if let report = current {
            VStack(spacing: 0) {
                Form {
                    Section {
                        HStack {
                            statusBadge(report.status)
                            if let at = report.approvedAt, report.status == .approved {
                                Text(L("scouts.approvedAt", at.formatted(date: .abbreviated, time: .shortened))).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if report.status == .draft {
                                // action: sheets.rekognoseringSkickaIn
                                Button(L("scouts.submit")) { Task { await setStatus(.submitted) } }
                            }
                            // action: sheets.rekognoseringAvvisa
                            Button(L("scouts.reject")) { Task { await setStatus(.rejected) } }.disabled(report.status == .rejected)
                            // action: sheets.rekognoseringGodkann
                            Button(L("scouts.approve")) { Task { await setStatus(.approved) } }
                                .sparkProminentButton().disabled(report.status == .approved)
                        }
                        .disabled(!session.canEdit || busy || dirty)
                        .help(dirty ? L("scouts.saveFirst") : "")
                    }
                    Section(L("scouts.visit")) {
                        // action: sheets.rekognoseringSparaFalt
                        Toggle(L("scouts.visitDate"), isOn: Binding(get: { draft.visitDate != nil },
                                                            set: { draft.visitDate = $0 ? (draft.visitDate ?? Date()) : nil }))
                        if draft.visitDate != nil {
                            // action: sheets.rekognoseringSparaFalt
                            DatePicker(L("scouts.date"), selection: Binding(get: { draft.visitDate ?? Date() }, set: { draft.visitDate = $0 }))
                        }
                        FormTextField(L("comfyUI.address"), text: $draft.address, prompt: L("scouts.address.prompt"), width: nil)
                        FormNumberField(L("scouts.latitude"), value: coordinate(\.lat), format: .number.precision(.fractionLength(0...6)), width: 120)
                        FormNumberField(L("scouts.longitude"), value: coordinate(\.lng), format: .number.precision(.fractionLength(0...6)), width: 120)
                        // action: sheets.rekognoseringSparaFalt
                        Picker(L("scouts.overallRating"), selection: $draft.overallRating) {
                            Text(L("scouts.noRating")).tag(0)
                            ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag($0) }
                        }
                        FormNumberField(L("scouts.estimatedCost"), value: $draft.estimatedCost, format: .number, unit: "kr", width: 110)
                    }
                    Section(L("scouts.photos")) {
                        photos(report)
                    }
                    Section(L("scouts.practical")) {
                        FormTextArea(L("scouts.parking"), text: $draft.parkingNotes, lines: 1...4)
                        FormTextArea(L("scouts.power"), text: $draft.powerNotes, lines: 1...4)
                        FormTextArea(L("render.audio"), text: $draft.soundNotes, lines: 1...4)
                        FormTextArea(L("scouts.light"), text: $draft.lightNotes, lines: 1...4)
                        // action: sheets.rekognoseringSparaFalt
                        Toggle(L("scouts.permitRequired"), isOn: $draft.permitRequired)
                        if draft.permitRequired {
                            FormTextArea(L("scouts.permitNotes"), text: $draft.permitNotes, lines: 1...4)
                        }
                    }
                    Section(L("scouts.assessment")) {
                        FormTextArea(L("scouts.pros"), text: $draft.pros, lines: 2...6)
                        FormTextArea(L("scouts.cons"), text: $draft.cons, lines: 2...6)
                        FormTextArea(L("scouts.notes"), text: $draft.notes, lines: 2...8)
                    }
                }
                .formStyle(.grouped)
                .disabled(!session.canEdit)
                HStack {
                    // action: sheets.rekognoseringRaderaRapport
                    Button(L("assetVersions.delete"), role: .destructive) { confirmDelete = true }.disabled(!session.canEdit || busy)
                    ToolMessage(text: message)
                    Spacer()
                    // action: sheets.rekognoseringSparaFalt
                    Button(L("common.restore")) { draft = ScoutReportDraft(report) }.disabled(!dirty)
                    // action: sheets.rekognoseringSparaFalt
                    Button(L("common.save")) { Task { await save() } }
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(!dirty || busy || !session.canEdit)
                }
                .padding(10)
            }
        } else {
            if locationId == nil {
                ContentUnavailableView(L("scouts.chooseLocation"), systemImage: "mappin.and.ellipse",
                                       description: Text(L("scouts.chooseLocation.text")))
            } else if reports.isEmpty {
                ContentUnavailableView {
                    Label(L("scouts.noReports"), systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text(L("scouts.noReports.text"))
                } actions: {
                    // action: sheets.rekognoseringNyRapport
                    Button(L("scouts.newReport")) { Task { await create() } }.disabled(!session.canEdit || busy)
                }
            } else {
                ContentUnavailableView(L("scouts.chooseReport"), systemImage: "doc.text.magnifyingglass")
            }
        }
    }

    private func coordinate(_ key: WritableKeyPath<GPSCoordinates, Double>) -> Binding<Double?> {
        Binding(get: { draft.gpsCoordinates?[keyPath: key] },
                set: { value in
                    var c = draft.gpsCoordinates ?? GPSCoordinates(lat: 0, lng: 0)
                    if let value { c[keyPath: key] = value; draft.gpsCoordinates = c }
                    else if draft.gpsCoordinates != nil { draft.gpsCoordinates = nil }
                })
    }

    @ViewBuilder
    private func photos(_ report: ScoutReport) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(draft.photoAssetIds, id: \.self) { id in
                    MediaThumbnail(api: session.api, path: photoURLs[id], availability: session.missingMedia.availability(assetId: id, url: photoURLs[id]), size: CGSize(width: 120, height: 80))
                        .contextMenu {
                            // action: sheets.rekognoseringTaBortFoto
                            Button(L("scouts.removeFromReport"), role: .destructive) { photoToRemove = id }
                        }
                }
            }
        }
        .task(id: draft.photoAssetIds) { await resolvePhotos() }
        let selection = session.canvas.selectedImages.filter { $0.type == .image }
        // action: sheets.rekognoseringLaggTillMarkeradeFoton
        Button(selection.isEmpty ? L("scouts.selectOnCanvas") : L("scouts.addSelected", count: selection.count),
               systemImage: "photo.badge.plus") {
            Task { await addSelectedPhotos(selection) }
        }
        .disabled(selection.isEmpty || !session.canEdit)
    }

    // MARK: Actions

    private func loadReports() async {
        guard let locationId else { reports = []; return }
        do {
            reports = try await session.api.scoutReports(locationId: locationId)
            if reportId == nil || !reports.contains(where: { $0.id == reportId }) { reportId = reports.first?.id }
            draft = current.map(ScoutReportDraft.init) ?? ScoutReportDraft()
            message = nil
        } catch { message = UserFacingError.message(for: error) }
    }

    private func resolvePhotos() async {
        let missing = draft.photoAssetIds.filter { photoURLs[$0] == nil }
        for id in missing {
            if let url = await session.library.urls(for: [id]).first { photoURLs[id] = url }
        }
    }

    private func addSelectedPhotos(_ nodes: [CanvasNode]) async {
        var added = 0
        for node in nodes {
            guard let id = await session.api.assetId(for: node), !draft.photoAssetIds.contains(id) else { continue }
            draft.photoAssetIds.append(id)
            if let url = node.url { photoURLs[id] = url }
            added += 1
        }
        message = added == 0 ? L("scouts.noneAdded") : nil
    }

    private func create() async {
        guard let locationId else { return }
        busy = true; defer { busy = false }
        do {
            let r = try await session.api.createScoutReport(locationId: locationId, projectId: session.project.id, ScoutReportDraft(visitDate: Date()))
            reports.insert(r, at: 0)
            reportId = r.id
            draft = ScoutReportDraft(r)
        } catch { message = UserFacingError.message(for: error) }
    }

    private func save() async {
        guard let id = reportId else { return }
        busy = true; defer { busy = false }
        do {
            let r = try await session.api.updateScoutReport(id, draft)
            replace(r)
            draft = ScoutReportDraft(r)
            message = L("scouts.saved")
        } catch { message = UserFacingError.message(for: error) }
    }

    private func setStatus(_ status: ScoutReport.Status) async {
        guard let id = reportId else { return }
        busy = true; defer { busy = false }
        do { replace(try await session.api.setScoutReportStatus(id, status)); message = nil }
        catch { message = UserFacingError.message(for: error) }
    }

    private func deleteCurrent() async {
        guard let id = reportId else { return }
        do {
            try await session.api.deleteScoutReport(id)
            reports.removeAll { $0.id == id }
            reportId = reports.first?.id
        } catch { message = UserFacingError.message(for: error) }
    }

    private func replace(_ r: ScoutReport) {
        if let i = reports.firstIndex(where: { $0.id == r.id }) { reports[i] = r }
    }
}
