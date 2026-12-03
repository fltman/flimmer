import SwiftUI
import SparkKit

/// Pre-production tools: shooting schedule (+ day-out-of-days), crew and call sheets.
struct ProductionScreen: View {
    enum Tab: String, CaseIterable, Identifiable {
        case schedule, crew, callSheets
        var id: String { rawValue }
        var title: String {
            switch self {
            case .schedule: L("production.tab.schedule")
            case .crew: L("production.tab.crew")
            case .callSheets: L("production.tab.callSheets")
            }
        }
    }

    let session: ProjectSession
    @SceneStorage("productionTab") private var tab: Tab = .schedule
    @State private var model: ProductionModel?

    var body: some View {
        VStack(spacing: 0) {
            // action: chrome.valjFlik
            Picker(L("production.tab.picker"), selection: $tab) {
                ForEach(Tab.allCases) { Text($0.title).tag($0) }
            }
            .sparkSegmented()
            .labelsHidden()
            .fixedSize()
            .padding(10)
            Divider()
            if let model {
                switch tab {
                case .schedule: ScheduleView(session: session, model: model)
                case .crew: CrewView(session: session, model: model)
                case .callSheets: CallSheetsView(session: session, model: model)
                }
                if let error = model.error {
                    HStack {
                        StatusLabel(.error, error)
                        Spacer()
                        // action: chrome.stangUtanAndring
                        Button(L("common.ok")) { model.error = nil }
                    }
                    .padding(8)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            let m = ProductionModel(api: session.api, projectId: session.project.id)
            model = m
            await m.reload()
        }
    }
}

@MainActor
@Observable
final class ProductionModel {
    let api: APIClient
    let projectId: String
    var days: [ShootDay] = []
    var crew: [CrewMember] = []
    var dood = DayOutOfDays()
    var error: String?

    init(api: APIClient, projectId: String) {
        self.api = api
        self.projectId = projectId
    }

    func reload() async {
        do {
            async let d = api.shootDays(projectId: projectId)
            async let c = api.crew(projectId: projectId)
            async let o = api.dayOutOfDays(projectId: projectId)
            (days, crew, dood) = try await (d, c, o)
        } catch { self.error = UserFacingError.message(for: error) }
    }

    /// Runs an API action and reloads; surfaces errors.
    func perform(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action(); await reload() } catch { self.error = UserFacingError.message(for: error) }
        }
    }
}

// MARK: - Schedule

private extension ShootDay {
    /// The day's number as the texts show it, in the user's region.
    var numberText: String { Localization.number(Double(dayNumber)) }
}

private struct ScheduleView: View {
    let session: ProjectSession
    let model: ProductionModel
    @State private var suggestion: (day: ShootDay, result: AutoScheduleSuggestion)?
    @State private var suggesting: String?
    /// The day a dragged scene would land on.
    @State private var dropDay: String?
    @State private var showDood = false
    @State private var pendingDelete: ShootDay?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(L("production.schedule.title")).font(.title2.bold())
                    Spacer()
                    // action: sheets.produktionLasDagarCrewDood
                    Button(L("production.dood.title"), systemImage: "tablecells") { showDood = true }
                    // action: sheets.produktionNyInspelningsdag
                    Button(L("production.day.new"), systemImage: "plus") {
                        let next = (model.days.map(\.dayNumber).max() ?? 0) + 1
                        model.perform { _ = try await model.api.addShootDay(projectId: model.projectId, ShootDayDraft(dayNumber: next, callTime: "07:00")) }
                    }
                    .disabled(!session.canEdit)
                }
                if model.days.isEmpty {
                    ContentUnavailableView {
                        Label(L("production.schedule.empty.title"), systemImage: "calendar")
                    } description: {
                        Text(L("production.schedule.empty.text"))
                    }
                    .frame(maxWidth: .infinity, minHeight: 320)
                }
                // action: sheets.produktionLasDagarCrewDood
                ForEach(model.days) { day in dayCard(day) }
            }
            .padding(20)
        }
        .appSheet(isPresented: $showDood) { DoodView(dood: model.dood) }
        // action: sheets.produktionRaderaDag
        .confirmDelete($pendingDelete, title: { L("production.day.delete.title", $0.numberText) },
                       message: L("production.day.delete.message")) { day in
            model.perform { try await model.api.deleteShootDay(day.id) }
        }
        .appSheet(isPresented: Binding(get: { suggestion != nil }, set: { if !$0 { suggestion = nil } })) {
            if let suggestion { SuggestionSheet(day: suggestion.day, result: suggestion.result) }
        }
    }

    private func dayCard(_ day: ShootDay) -> some View {
        let scheduled = Set(day.scenes.map(\.sceneId))
        let unscheduled = session.store.scenes.filter { !scheduled.contains($0.id) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("production.day.title", day.numberText)).font(.headline)
                if let date = day.date { Text(date, format: .dateTime.weekday(.wide).day().month(.wide).locale(Localization.locale)).foregroundStyle(.secondary) }
                // action: sheets.produktionDagensStatus
                Picker(L("production.field.status"), selection: Binding(get: { day.status }, set: { status in
                    model.perform { _ = try await model.api.updateShootDay(day.id, ShootDayDraft(status: status)) }
                })) { ForEach(ShootDayStatus.allCases) { Text($0.title).tag($0) } }
                    .labelsHidden().fixedSize().disabled(!session.canEdit)
                Spacer()
                Menu {
                    // action: sheets.produktionForeslaScenordning
                    Button(L("production.day.suggestOrder")) { suggest(day) }.disabled(day.scenes.count < 2 || suggesting != nil)
                    Divider()
                    // action: sheets.produktionRaderaDag
                    Button(L("production.day.delete"), role: .destructive) { pendingDelete = day }
                } label: { Label(L("production.day.more.label", day.numberText), systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                    .menuStyle(.button).fixedSize().disabled(!session.canEdit)
                    .help(L("production.day.more.help"))
            }
            HStack(spacing: 12) {
                LabeledField(title: L("production.field.date")) {
                    // action: sheets.produktionDatum
                    DateField(date: day.date, editable: session.canEdit) { date in
                        model.perform { _ = try await model.api.updateShootDay(day.id, ShootDayDraft(date: date)) }
                    }
                }
                LabeledField(title: L("production.field.call")) {
                    // action: sheets.produktionCallOchWrap
                    EditableText(text: day.callTime ?? "", editable: session.canEdit, placeholder: "06:00", accessibilityName: L("production.field.call"), bordered: true) { v in // i18n:ok: a time in the server’s HH:mm form
                        model.perform { _ = try await model.api.updateShootDay(day.id, ShootDayDraft(callTime: v)) }
                    }.frame(width: 70)
                }
                LabeledField(title: L("production.field.wrap")) {
                    // action: sheets.produktionCallOchWrap
                    EditableText(text: day.wrapTime ?? "", editable: session.canEdit, placeholder: "18:00", accessibilityName: L("production.field.wrap"), bordered: true) { v in // i18n:ok: a time in the server’s HH:mm form
                        model.perform { _ = try await model.api.updateShootDay(day.id, ShootDayDraft(wrapTime: v)) }
                    }.frame(width: 70)
                }
                LabeledField(title: L("production.field.location")) {
                    // action: sheets.produktionPlats
                    EditableText(text: day.locationAddress ?? "", editable: session.canEdit, placeholder: L("production.field.address"), accessibilityName: L("production.field.location"), bordered: true) { v in
                        model.perform { _ = try await model.api.updateShootDay(day.id, ShootDayDraft(locationAddress: v)) }
                    }
                }
            }
            LabeledField(title: L("production.field.notes")) {
                // action: sheets.produktionAnteckningar
                EditableText(text: day.notes ?? "", editable: session.canEdit, placeholder: L("production.day.notes.placeholder"),
                             accessibilityName: L("production.day.notes.label", day.numberText), bordered: true) { v in
                    model.perform { _ = try await model.api.updateShootDay(day.id, ShootDayDraft(notes: v)) }
                }
                .accessibilityIdentifier("production.day.notes.\(day.id)")
            }
            if day.scenes.isEmpty {
                Text(session.canEdit ? L("production.day.noScenes.drag") : L("production.day.noScenes"))
                    .foregroundStyle(.secondary).font(.callout)
            }
            ForEach(day.scenes) { item in
                HStack {
                    Image(systemName: "film").foregroundStyle(.secondary)
                    Text(item.scene?.name ?? session.store.sceneName(item.sceneId))
                    if let ie = item.scene?.intExt { Text(ie).font(.caption).foregroundStyle(.secondary) }
                    if let t = item.scene?.timeOfDay { Text(t).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    let others = model.days.filter { $0.id != day.id }
                    if session.canEdit, !others.isEmpty {
                        Menu {
                            ForEach(others) { target in
                                // action: sheets.produktionFlyttaScenTillAnnan
                                Button(L("production.day.title", target.numberText)) { moveScene(item.sceneId, from: day.id, to: target.id) }
                            }
                        } label: { Label(L("production.scene.moveToDay"), systemImage: "arrow.right.circle").labelStyle(.iconOnly) }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .help(L("production.scene.move"))
                            .accessibilityLabel(item.scene.map { L("production.scene.move.named", $0.name) } ?? L("production.scene.move"))
                    }
                    // action: sheets.produktionTaBortScenFran
                    Button { model.perform { try await model.api.unscheduleScene(item.sceneId, from: day.id) } } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless).disabled(!session.canEdit)
                    .accessibilityLabel(item.scene.map { L("production.scene.unschedule.named", $0.name, day.numberText) } ?? L("production.scene.unschedule.label", day.numberText))
                    .help(L("production.scene.unschedule.help"))
                }
                .padding(.vertical, 2)
                .contentShape(.rect)
                // action: sheets.produktionFlyttaScenTillAnnan
                .draggable(item.sceneId)
            }
            if !unscheduled.isEmpty, session.canEdit {
                Menu(L("production.scene.add")) {
                    // Scenes booked on another day are moved, never double-booked.
                    let bookedOn = Dictionary(model.days.flatMap { d in d.scenes.map { ($0.sceneId, d) } }, uniquingKeysWith: { a, _ in a })
                    let free = unscheduled.filter { bookedOn[$0.id] == nil }
                    let elsewhere = unscheduled.filter { bookedOn[$0.id] != nil }
                    Section(free.isEmpty ? L("production.scene.allScheduled") : L("production.scene.notScheduled")) {
                        ForEach(free) { ref in
                            // action: sheets.produktionLaggScenPaDag
                            Button("\(ref.scene.name) (\(ref.story.name))") {
                                model.perform { try await model.api.scheduleScenes([ref.id], on: day.id) }
                            }
                        }
                    }
                    if !elsewhere.isEmpty {
                        Section(L("production.scene.moveHere")) {
                            ForEach(elsewhere) { ref in
                                // action: sheets.produktionFlyttaScenTillAnnan
                                Button(L("production.scene.onDay", ref.scene.name, bookedOn[ref.id]!.numberText)) {
                                    moveScene(ref.id, from: bookedOn[ref.id]!.id, to: day.id)
                                }
                            }
                        }
                    }
                }
                .fixedSize()
            }
            if suggesting == day.id {
                ProgressView(L("production.day.suggesting")).controlSize(.small)
                // The server's own model, whose price the app can't see: unknown, said every time.
                TextPriceLine(.fixed(.unknown), workspaceId: nil)
            }
        }
        .padding(14)
        .background(.background.secondary, in: .rect(cornerRadius: 10))
        .overlay {
            if dropDay == day.id { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.sparkAccent, lineWidth: 2) }
        }
        // Strip board: drag a scheduled scene onto another day to move it there.
        // action: sheets.produktionFlyttaScenTillAnnan
        .dropDestination(for: String.self) { ids, _ in
            dropDay = nil
            guard session.canEdit, let sceneId = ids.first, !day.scenes.contains(where: { $0.sceneId == sceneId }) else { return false }
            let from = model.days.first { $0.scenes.contains { $0.sceneId == sceneId } }?.id
            moveScene(sceneId, from: from, to: day.id)
            return true
        } isTargeted: { dropDay = $0 ? day.id : (dropDay == day.id ? nil : dropDay) }
    }

    /// Moves a scene to another day, so it is never booked on two days at once.
    private func moveScene(_ sceneId: String, from: String?, to: String) {
        model.perform {
            if let from { try await model.api.unscheduleScene(sceneId, from: from) }
            try await model.api.scheduleScenes([sceneId], on: to)
        }
    }

    /// **Paid** (an LLM call on the server): asks first, with the price.
    private func suggest(_ day: ShootDay) {
        session.paid.ask(.sceneOrder(day: day.dayNumber, sceneCount: day.scenes.count)) { runSuggestion(day) }
    }

    private func runSuggestion(_ day: ShootDay) {
        suggesting = day.id
        Task {
            defer { suggesting = nil }
            do { suggestion = (day, try await model.api.autoSchedule(dayId: day.id)) } catch { model.error = UserFacingError.message(for: error) }
        }
    }
}

/// Shows a date in words (”2 dec. 2026”, never ISO) and edits it in a calendar popover.
private struct DateField: View {
    let date: Date?
    var editable = true
    let commit: (Date) -> Void
    @State private var open = false
    @State private var draft = Date.now

    var body: some View {
        // action: sheets.produktionDatum
        Button {
            draft = date ?? .now
            open = true
        } label: {
            Label(date.map { $0.formatted(.dateTime.day().month(.abbreviated).year().locale(Localization.locale)) } ?? L("production.date.choose"), systemImage: "calendar")
        }
        .disabled(!editable)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .trailing, spacing: 8) {
                // action: sheets.produktionDatum
                DatePicker(L("production.field.date"), selection: $draft, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                // action: sheets.produktionDatum
                Button(L("production.date.confirm")) { commit(draft); open = false }
                    .sparkDefaultAction()
            }
            .padding(12)
        }
    }
}

private struct LabeledField<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content
        }
    }
}

private struct SuggestionSheet: View {
    let day: ShootDay
    let result: AutoScheduleSuggestion
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            if result.suggestedOrder.isEmpty {
                Text(result.notes ?? L("production.suggestion.none")).foregroundStyle(.secondary)
            }
            ForEach(Array(result.suggestedOrder.enumerated()), id: \.offset) { i, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(i + 1). \(item.sceneName ?? item.sceneId)").font(.headline)
                    if let reason = item.reason { Text(reason).font(.callout).foregroundStyle(.secondary) }
                }
            }
            if let notes = result.notes, !result.suggestedOrder.isEmpty { Text(notes).font(.callout) }
            Text(L("production.suggestion.notSaved"))
                .font(.caption).foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(20)
        }
        .toolSheet(L("production.suggestion.title"), subtitle: L("production.day.title", day.numberText), size: .small)
    }
}

/// Day-out-of-days grid, as in the web view: columns are the day numbers present.
private struct DoodView: View {
    let dood: DayOutOfDays
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
          VStack(alignment: .leading, spacing: 12) {
            if !dood.characters.isEmpty {
                Grid(alignment: .center, horizontalSpacing: 4, verticalSpacing: 4) {
                    GridRow {
                        Text(L("production.dood.character")).bold().gridColumnAlignment(.leading)
                        ForEach(dood.dayNumbers, id: \.self) { Text(verbatim: "D" + Localization.number(Double($0))).bold() } // i18n:ok: D for the day (dag, day) is the grid's column heading in both languages
                        Text(L("production.dood.total")).bold()
                    }
                    ForEach(dood.characters) { c in
                        GridRow {
                            Text(c.name)
                            ForEach(dood.dayNumbers, id: \.self) { n in
                                let status = c.days.first { $0.dayNumber == n }?.status
                                Text(status?.rawValue ?? "–")
                                    .font(.caption.bold().monospaced())
                                    .frame(width: 34, height: 22)
                                    .background(color(status).opacity(status == nil ? 0 : 0.3), in: .rect(cornerRadius: 4))
                            }
                            Text("\(DayOutOfDays.workDays(c))").monospacedDigit()
                        }
                    }
                }
                HStack(spacing: 14) {
                    ForEach([("SW", L("production.dood.legend.start"), Color.blue), ("W", L("production.dood.legend.work"), .green), ("WF", L("production.dood.legend.finish"), .purple), ("H", L("production.dood.legend.hold"), .gray)], id: \.0) { code, label, color in // status:ok category: day-out-of-days codes (WF is not orange: that is the accent); i18n:ok: SW, W, WF and H are the industry’s codes in both languages
                        Label { Text("\(code) \(label)") } icon: { RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.4)).frame(width: 12, height: 12) }
                    }
                }
                .font(.caption)
            }
          }
          .padding(20)
        }
        .overlay {
            if dood.characters.isEmpty {
                ContentUnavailableView(L("production.dood.empty.title"), systemImage: "tablecells",
                                       description: Text(L("production.dood.empty.text")))
            }
        }
        .toolSheet(L("production.dood.title"), subtitle: L("production.dood.subtitle"), size: .medium)
    }

    private func color(_ s: DayOutOfDays.Status?) -> Color {
        switch s {
        case .work: .green // status:ok category: day-out-of-days codes
        case .startWork: .blue // accent:ok category: day-out-of-days codes (SW)
        case .workFinish: .purple   // not orange: that is the accent
        case .hold: .gray
        case nil: .clear
        }
    }
}

// MARK: - Crew

private struct CrewView: View {
    let session: ProjectSession
    let model: ProductionModel
    @State private var editing: CrewEditTarget?
    @State private var pendingDelete: CrewMember?

    struct CrewEditTarget: Identifiable, Equatable { let id = UUID(); var member: CrewMember? }

    var body: some View {
        // Reading `editing` here makes the body depend on it. Without it the sheet below was
        // not presented until something else redrew the view (seen on macOS 27: Redigera and
        // Lägg till person did nothing until another control was used).
        let _ = editing?.id
        List {
            ForEach(CrewDepartment.allCases) { dept in
                let members = model.crew.filter { $0.department == dept }
                if !members.isEmpty {
                    Section(dept.title) {
                        ForEach(members) { m in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(m.name).font(.headline)
                                    Text(m.localizedRoleTitle).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let email = m.email { Text(email).font(.caption).foregroundStyle(.secondary) }
                                if let phone = m.phone { Text(phone).font(.caption).foregroundStyle(.secondary) }
                                if let rate = m.dailyRate {
                                    Text(CrewRate.format(rate)).font(.caption.monospacedDigit())
                                }
                                if session.canEdit {
                                    // action: sheets.produktionRedigeraPerson
                                    Button(L("production.crew.edit.named", m.name), systemImage: "pencil") { editing = CrewEditTarget(member: m) }
                                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).help(L("production.crew.edit.help"))
                                    // action: sheets.produktionTaBortPerson
                                    Button(L("production.crew.remove.named", m.name), systemImage: "trash", role: .destructive) { pendingDelete = m }
                                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).help(L("common.remove"))
                                }
                            }
                            .contentShape(.rect)
                            // action: sheets.produktionRedigeraPerson
                            .onTapGesture(count: 2) { if session.canEdit { editing = CrewEditTarget(member: m) } }
                            .contextMenu {
                                // action: sheets.produktionRedigeraPerson
                                Button(L("production.crew.edit")) { editing = CrewEditTarget(member: m) }
                                    .disabled(!session.canEdit)
                                // action: sheets.produktionTaBortPerson
                                Button(L("production.crew.remove"), role: .destructive) { pendingDelete = m }
                                    .disabled(!session.canEdit)
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if model.crew.isEmpty {
                ContentUnavailableView(L("production.crew.empty.title"), systemImage: "person.3", description: Text(L("production.crew.empty.text")))
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                // action: sheets.produktionLaggTillPerson
                Button(L("production.crew.add"), systemImage: "plus") { editing = CrewEditTarget(member: nil) }.disabled(!session.canEdit)
                Spacer()
                let total = model.crew.compactMap(\.dailyRate).reduce(0, +)
                if total > 0 {
                    Text(L("production.crew.dailyCost", CrewRate.format(total))).foregroundStyle(.secondary)
                }
            }
            .padding(10)
        }
        .confirmDelete($pendingDelete, title: { ConfirmText.delete($0.name, fallback: L("confirm.delete.thing.person")) },
                       message: L("production.crew.delete.message")) { m in
            model.perform { try await model.api.deleteCrew(m.id) }
        }
        .appSheet(item: $editing) { target in CrewForm(model: model, member: target.member) }
    }
}

private struct CrewForm: View {
    let model: ProductionModel
    let member: CrewMember?
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CrewDraft(name: "", department: .production, role: .pa)
    @State private var rate = ""

    var body: some View {
        Form {
            Section {
                FormTextField(L("common.name"), text: $draft.name, width: nil)
                // action: sheets.produktionLaggTillPerson, sheets.produktionRedigeraPerson
                Picker(L("production.crew.department"), selection: $draft.department) { ForEach(CrewDepartment.allCases) { Text($0.title).tag($0) } }
                // action: sheets.produktionLaggTillPerson, sheets.produktionRedigeraPerson
                Picker(L("production.crew.role"), selection: $draft.role) { ForEach(CrewRole.allCases) { Text($0.localizedTitle).tag($0) } }
                FormTextField(L("production.crew.customTitle"), text: Binding(get: { draft.customRoleTitle ?? "" }, set: { draft.customRoleTitle = $0 }),
                              prompt: L("production.crew.customTitle.prompt"), width: nil)
            }
            Section(L("production.crew.contact")) {
                FormTextField(L("production.crew.email"), text: Binding(get: { draft.email ?? "" }, set: { draft.email = $0 }),
                              prompt: L("production.crew.email.prompt"), width: nil)
                FormTextField(L("production.crew.phone"), text: Binding(get: { draft.phone ?? "" }, set: { draft.phone = $0 }),
                              prompt: L("production.crew.phone.prompt"), width: 180)
            }
            Section {
                LabeledContent(L("production.crew.dailyRate")) {
                    // The region's currency, on the side the region writes it ("$ 1500", "1500 kr").
                    HStack(spacing: 6) {
                        let symbol = CrewRate.symbol()
                        if let symbol, CrewRate.symbolLeads() { Text(verbatim: symbol).foregroundStyle(.secondary) }
                        TextField(L("production.crew.dailyRate"), text: $rate, prompt: Text(verbatim: "0"))
                            .followsAccessibilityValue($rate)
                            .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 100)
                        if let symbol, !CrewRate.symbolLeads() { Text(verbatim: symbol).foregroundStyle(.secondary) }
                    }
                }
                FormTextArea(L("production.field.notes"), text: Binding(get: { draft.notes ?? "" }, set: { draft.notes = $0 }), lines: 2...5)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if let member { draft = CrewDraft(member); rate = member.dailyRate.map { String(Int($0)) } ?? "" }
        }
        .toolSheetForm(member == nil ? L("production.crew.add") : L("production.crew.editTitle"), size: .small) {
            // action: sheets.produktionLaggTillPerson, sheets.produktionRedigeraPerson
            ToolSheetFormActions(confirmTitle: member == nil ? L("common.add") : L("common.save"),
                                 isDisabled: draft.name.trimmingCharacters(in: .whitespaces).isEmpty) {
                var d = draft
                // The region's decimal mark ("1 500,50" in Swedish, "1,500.50" in English); other marks are grouping.
                let decimal: Character = Localization.locale.decimalSeparator?.first ?? "."
                d.dailyRate = Double(String(rate.compactMap { (c: Character) -> Character? in c == decimal ? "." : (c.isASCII && c.isNumber ? c : nil) }))
                model.perform {
                    if let member { _ = try await model.api.updateCrew(member.id, d) }
                    else { _ = try await model.api.addCrew(projectId: model.projectId, d) }
                }
                dismiss()
            }
        }
    }
}

// MARK: Role titles in the app's language

extension CrewRole {
    /// Display titles in the app's language: Swedish film titles, or the English industry titles
    /// (SparkKit keeps the English industry titles used on the web and in the agent API).
    var localizedTitle: String {
        switch self {
        case .producer: L("production.crewRole.producer")
        case .executiveProducer: L("production.crewRole.executiveProducer")
        case .lineProducer: L("production.crewRole.lineProducer")
        case .director: L("production.crewRole.director")
        case .ad1st: L("production.crewRole.ad1st")
        case .ad2nd: L("production.crewRole.ad2nd")
        case .dp: L("production.crewRole.dp")
        case .cameraOp: L("production.crewRole.cameraOp")
        case .steadicamOp: L("production.crewRole.steadicamOp")
        case .focusPuller: L("production.crewRole.focusPuller")
        case .dit: "DIT" // i18n:ok: the trade's abbreviation (digital imaging technician) in both languages
        case .gaffer: L("production.crewRole.gaffer")
        case .bestBoyElectric: L("production.crewRole.bestBoyElectric")
        case .keyGrip: L("production.crewRole.keyGrip")
        case .bestBoyGrip: L("production.crewRole.bestBoyGrip")
        case .soundMixer: L("production.crewRole.soundMixer")
        case .boomOp: L("production.crewRole.boomOp")
        case .productionDesigner: L("production.crewRole.productionDesigner")
        case .artDirector: L("production.crewRole.artDirector")
        case .setDecorator: L("production.crewRole.setDecorator")
        case .costumeDesigner: L("production.crewRole.costumeDesigner")
        case .wardrobeSupervisor: L("production.crewRole.wardrobeSupervisor")
        case .makeupHead: L("production.crewRole.makeupHead")
        case .hairStylist: L("production.crewRole.hairStylist")
        case .sfxMakeup: L("production.crewRole.sfxMakeup")
        case .propMaster: L("production.crewRole.propMaster")
        case .propBuyer: L("production.crewRole.propBuyer")
        case .locationManager: L("production.crewRole.locationManager")
        case .locationScout: L("production.crewRole.locationScout")
        case .vfxSupervisor: L("production.crewRole.vfxSupervisor")
        case .editor: L("production.crewRole.editor")
        case .colorist: L("production.crewRole.colorist")
        case .composer: L("production.crewRole.composer")
        case .stuntCoordinator: L("production.crewRole.stuntCoordinator")
        case .transportCaptain: L("production.crewRole.transportCaptain")
        case .craftServices: L("production.crewRole.craftServices")
        case .scriptSupervisor: L("production.crewRole.scriptSupervisor")
        case .pa: L("production.crewRole.pa")
        case .other: L("production.crewRole.other")
        }
    }
}

extension CrewMember {
    var localizedRoleTitle: String { customRoleTitle?.isEmpty == false ? customRoleTitle! : role.localizedTitle }
}

extension CallSheetEntry {
    var localizedSubtitle: String {
        if let c = crewMember { return "\(c.department.title) · \(c.localizedRoleTitle)" }
        return subtitle
    }
}

// MARK: - Call sheets

private struct CallSheetsView: View {
    let session: ProjectSession
    let model: ProductionModel
    @State private var dayId: String?
    @State private var sheet: CallSheet?
    @State private var loading = false

    var body: some View {
        HSplitView {
            List(model.days, selection: $dayId) { day in
                VStack(alignment: .leading) {
                    Text(L("production.day.title", day.numberText)).font(.headline)
                    if let date = day.date {
                        Text(date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(Localization.locale)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tag(day.id)
            }
            .frame(minWidth: 140, idealWidth: 170, maxWidth: 220)
            Group {
                if let day = model.days.first(where: { $0.id == dayId }) {
                    if loading { ProgressView() }
                    else if let sheet { sheetView(sheet, day: day) }
                    else {
                        ContentUnavailableView {
                            Label(L("production.callSheet.empty.title"), systemImage: "doc.text")
                        } description: {
                            Text(L("production.callSheet.empty.text"))
                        } actions: {
                            // action: sheets.produktionSkapaCallSheet
                            Button(L("production.callSheet.create")) { generate(day) }.disabled(!session.canEdit)
                        }
                    }
                } else {
                    ContentUnavailableView(L("production.callSheet.chooseDay"), systemImage: "calendar")
                }
            }
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: dayId) { await load() }
        .onAppear { if dayId == nil { dayId = model.days.first?.id } }
        // Days may arrive after the view appears.
        .onChange(of: model.days.map(\.id)) { _, ids in
            if dayId == nil || !ids.contains(dayId!) { dayId = ids.first }
        }
    }

    private func sheetView(_ sheet: CallSheet, day: ShootDay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("production.callSheet.title", day.numberText)).font(.title3.bold())
                Text(sheet.isPublished ? L("production.callSheet.published") : L("production.callSheet.draft"))
                    .font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(sheet.isPublished ? StatusKind.success.wash : Color.secondary.opacity(StatusKind.chipAlpha), in: .capsule)
                Spacer()
                if !sheet.isPublished {
                    // action: sheets.produktionPubliceraCallSheetNar
                    Button(L("production.callSheet.publish"), systemImage: "paperplane.fill") {
                        Task {
                            do { try await model.api.publishCallSheet(sheet.id) } catch { model.error = UserFacingError.message(for: error) }
                            await load()
                        }
                    }
                    .sparkProminentButton()
                    .disabled(!session.canEdit)
                    .help(L("production.callSheet.publish.help"))
                }
            }
            HStack(spacing: 16) {
                LabeledField(title: L("production.callSheet.crewCall")) {
                    // action: sheets.produktionCrewCall
                    EditableText(text: sheet.crewCall ?? "", editable: session.canEdit, placeholder: "06:00", accessibilityName: L("production.callSheet.crewCall"), bordered: true) { v in // i18n:ok: a time in the server’s HH:mm form
                        Task { try? await model.api.updateCallSheet(sheet.id, generalNotes: nil, crewCall: v); await load() }
                    }.frame(width: 70)
                }
                LabeledField(title: L("production.field.location")) { Text(day.locationAddress ?? "–") }
                LabeledField(title: L("production.callSheet.generalNotes")) {
                    // action: sheets.produktionAllmannaAnteckningar
                    EditableText(text: sheet.generalNotes ?? "", editable: session.canEdit, placeholder: L("production.callSheet.generalNotes.placeholder"), accessibilityName: L("production.callSheet.generalNotes"), bordered: true) { v in
                        Task { try? await model.api.updateCallSheet(sheet.id, generalNotes: v, crewCall: nil); await load() }
                    }
                }
            }
            Table(sheet.entries ?? []) {
                TableColumn(L("common.name")) { e in
                    VStack(alignment: .leading) {
                        Text(e.displayName).font(.headline)
                        Text(e.localizedSubtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                // action: sheets.produktionRadMedCallPa
                TableColumn(L("production.field.call")) { e in timeCell(e, \.callTime) { CallSheetEntryPatch(callTime: $0) } }.width(60)
                TableColumn(L("production.callSheet.onSet")) { e in timeCell(e, \.onSetTime) { CallSheetEntryPatch(onSetTime: $0) } }.width(70)
                TableColumn(L("production.field.wrap")) { e in timeCell(e, \.wrapTime) { CallSheetEntryPatch(wrapTime: $0) } }.width(60)
                TableColumn(L("production.field.status")) { e in
                    // action: sheets.produktionRadMedCallPa
                    Picker(L("production.field.status"), selection: Binding(get: { e.status }, set: { s in update(e, CallSheetEntryPatch(status: s)) })) {
                        ForEach(CallStatus.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().disabled(!session.canEdit)
                }.width(110)
                TableColumn(L("production.callSheet.note")) { e in
                    // action: sheets.produktionRadMedCallPa
                    EditableText(text: e.notes ?? "", editable: session.canEdit) { update(e, CallSheetEntryPatch(notes: $0)) }
                }
            }
            // The rows (two-line name, pop-up, fields) are taller than the table's standard row,
            // and the stripes below the last entry keep the standard height, so they went out of
            // step with the rows. Without stripes there is nothing to misalign.
            .alternatingRowBackgrounds(.disabled)
        }
        .padding(16)
    }

    private func timeCell(_ e: CallSheetEntry, _ key: KeyPath<CallSheetEntry, String?>, _ patch: @escaping (String) -> CallSheetEntryPatch) -> some View {
        EditableText(text: e[keyPath: key] ?? "", editable: session.canEdit, placeholder: "–") { update(e, patch($0)) }
            .monospacedDigit()
    }

    private func update(_ e: CallSheetEntry, _ patch: CallSheetEntryPatch) {
        Task {
            do { _ = try await model.api.updateCallEntry(e.id, patch); await load() } catch { model.error = UserFacingError.message(for: error) }
        }
    }

    private func load() async {
        guard let dayId else { sheet = nil; return }
        loading = sheet?.shootDayId != dayId
        defer { loading = false }
        do { sheet = try await model.api.callSheet(dayId: dayId) } catch { model.error = UserFacingError.message(for: error) }
    }

    private func generate(_ day: ShootDay) {
        Task {
            do { sheet = try await model.api.generateCallSheet(dayId: day.id) } catch { model.error = UserFacingError.message(for: error) }
        }
    }
}
