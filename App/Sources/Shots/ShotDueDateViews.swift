import SwiftUI
import SparkKit

/// A shot's deadline as a small label: the day, red with a warning icon once it has passed
/// (unless the shot is approved or done).
struct ShotDueDateLabel: View {
    let shot: Shot
    var font: Font = .caption2

    var body: some View {
        if let due = shot.dueDate {
            let overdue = ShotDueDate.isOverdue(due, status: shot.status)
            let text = ShotDueDate.label(due)
            // Overdue is a warning: the triangle in the warning's colour, the date in the label colour.
            Label {
                Text(verbatim: text).foregroundStyle(overdue ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            } icon: {
                if overdue { StatusSymbol(.warning) } else { Image(systemName: "calendar").foregroundStyle(.secondary) }
            }
                .font(font)
                .lineLimit(1)
                .help(overdue ? L("dueDate.passed.named", text) : L("dueDate.named", text))
                .accessibilityLabel(overdue ? L("dueDate.late.spoken", text) : L("dueDate.named", text))
                .accessibilityIdentifier("shot.dueDate")
        }
    }
}

/// The inspector's deadline row: a toggle that adds or clears the date, and the date picker.
struct ShotDueDateField: View {
    @Binding var shot: Shot

    var body: some View {
        let hasDate = Binding(
            get: { shot.dueDate != nil },
            set: { on in
                if on {
                    if shot.dueDate == nil { shot.dueDate = Self.stored(Calendar.current.startOfDay(for: .now)) }
                } else {
                    shot.dueDate = nil
                }
            })
        let day = Binding(
            get: { shot.dueDate.map { ShotDueDate.localDate(fromStored: $0) } ?? .now },
            set: { shot.dueDate = Self.stored($0) })
        LabeledContent(L("dueDate.label")) {
            HStack(spacing: 8) {
                if shot.dueDate != nil {
                    // action: shotInspector.valjaDatum
                    DatePicker(L("dueDate.label"), selection: day, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .accessibilityIdentifier("inspector.shot.dueDate")
                    if ShotDueDate.isOverdue(shot.dueDate, status: shot.status) {
                        StatusSymbol(.warning, label: L("dueDate.passed"))
                    }
                }
                // The hidden title is the switch's spoken name.
                // action: shotInspector.deadlinePaAv
                Toggle(shot.dueDate == nil ? L("dueDate.set") : L("dueDate.remove"), isOn: hasDate)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help(shot.dueDate == nil ? L("dueDate.set.help") : L("dueDate.remove"))
                    .accessibilityIdentifier("inspector.shot.hasDueDate")
            }
        }
    }

    /// A picked day the way the server stores it (12:00 UTC).
    static func stored(_ day: Date) -> Date {
        ISO8601DateFormatter().date(from: "\(ShotDueDate.dayString(day))T12:00:00Z") ?? day
    }
}
