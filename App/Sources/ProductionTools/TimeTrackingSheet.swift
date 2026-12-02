import SwiftUI
import SparkKit

/// Active time per person in the project: today and in total.
struct TimeTrackingSheet: View {
    let session: ProjectSession
    /// The running tracker, to show this session's unsent/reported time (optional).
    var tracker: TimeTracker?
    @State private var rows: [TimeSummaryRow] = []
    @State private var message: String?
    @State private var loaded = false

    init(session: ProjectSession, tracker: TimeTracker? = nil) {
        self.session = session
        self.tracker = tracker
    }

    /// "Den här sessionen: 12 min", and what could not be sent, as one sentence.
    static func sessionLine(_ time: String, unsent: String?) -> String {
        unsent.map { L("timeTracking.session.unsent", time, $0) } ?? L("timeTracking.session", time)
    }

    var body: some View {
        VStack(spacing: 0) {
            if rows.isEmpty {
                Group {
                    if loaded {
                        ContentUnavailableView(L("timeTracking.empty"), systemImage: "clock",
                                               description: Text(L("timeTracking.empty.text")))
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(rows) {
                    TableColumn(L("timeTracking.person")) { row in
                        HStack {
                            Image(systemName: "person.crop.circle").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(row.userName ?? L("comments.unknownAuthor"))
                            if row.userId == session.userId { Text(L("timeTracking.you")).foregroundStyle(.secondary) }
                        }
                    }
                    .width(min: 180, ideal: 240)
                    TableColumn(L("timeTracking.today")) { Text(TimeSummaryRow.format($0.todaySeconds)).monospacedDigit() }
                        .width(min: 60, ideal: 80)
                    TableColumn(L("timeTracking.total")) { Text(TimeSummaryRow.format($0.totalSeconds)).monospacedDigit() }
                        .width(min: 60, ideal: 80)
                }
                .alternatingRowBackgrounds(.disabled)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    let total = rows.reduce(0) { $0 + $1.totalSeconds }, today = rows.reduce(0) { $0 + $1.todaySeconds }
                    if !rows.isEmpty {
                        Text(L("timeTracking.team", TimeSummaryRow.format(today), TimeSummaryRow.format(total))).font(.callout)
                    }
                    Text(L("timeTracking.note"))
                        .font(.caption).foregroundStyle(.secondary)
                    if let tracker {
                        Text(Self.sessionLine(TimeSummaryRow.format(tracker.reportedSeconds + Int(tracker.pendingSeconds)),
                                              unsent: tracker.lastError.map { UserFacingError.message(for: $0) }))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ToolMessage(text: message)
                }
                Spacer()
            }
            .padding(12)
        }
        .toolSheet(L("timeTracking.title"), subtitle: L("timeTracking.subtitle"), size: .small) {
            // action: sheets.tidrapportVisaOchUppdatera
            Button(L("changes.refresh"), systemImage: "arrow.clockwise") { Task { await load() } }
                .labelStyle(.iconOnly)
                .help(L("changes.refresh"))
        }
        .task { await load() }
    }

    private func load() async {
        await tracker?.flush()
        do { rows = try await session.api.timeSummary(projectId: session.project.id); message = nil }
        catch { message = UserFacingError.message(for: error) }
        loaded = true
    }
}
