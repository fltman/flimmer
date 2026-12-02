import SwiftUI
import SparkKit

/// The three sizes a tool sheet can have. All are resizable between `min` and `max`; the
/// ideal heights are chosen so that even the large class fits inside a 1100×700 window.
enum ToolSheetSize {
    /// ≈ 480×420 – confirmations, short forms, single lists.
    case small
    /// ≈ 720×560 – a list with detail, a longer form.
    case medium
    /// ≈ 960×620 – split views and editors.
    case large

    var ideal: CGSize {
        switch self {
        case .small: CGSize(width: 480, height: 420)
        case .medium: CGSize(width: 720, height: 560)
        case .large: CGSize(width: 960, height: 620)
        }
    }

    var min: CGSize {
        switch self {
        case .small: CGSize(width: 400, height: 300)
        case .medium: CGSize(width: 600, height: 420)
        case .large: CGSize(width: 800, height: 500)
        }
    }

    var max: CGSize {
        switch self {
        case .small: CGSize(width: 640, height: 620)
        case .medium: CGSize(width: 980, height: 760)
        case .large: CGSize(width: 1400, height: 900)
        }
    }
}

/// The one chrome for every tool sheet: a compact header with title, optional subtitle and an
/// accessory slot (cost note, picker, refresh button), the content, and one close convention.
///
/// - Browsing/tool sheets (no `footer`): a single ”Klar” in the header (the confirming action; Esc also closes).
/// - Real edit forms: pass a `footer`, normally `ToolSheetFormActions`, which gives
///   Avbryt (Esc) and Spara/Skapa (Return) in a compact bar at the bottom.
///
/// Usually applied through `.toolSheet("Titel", size: .medium)` on the sheet's root view.
struct ToolSheet<Content: View, Accessory: View, Footer: View>: View {
    let title: String
    var subtitle: String?
    var size: ToolSheetSize
    let accessory: Accessory
    let footer: Footer
    let content: Content
    /// What Klar and Esc check first: with something unsaved they ask "Spara ändringarna i
    /// ”…”?" (Spara, Släng, Avbryt) instead of closing (the animatic).
    var closeGuard: ToolSheetCloseGuard?
    @Environment(\.dismiss) private var dismiss

    init(_ title: String, subtitle: String? = nil, size: ToolSheetSize = .medium, closeGuard: ToolSheetCloseGuard? = nil,
         @ViewBuilder accessory: () -> Accessory,
         @ViewBuilder footer: () -> Footer,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.size = size
        self.closeGuard = closeGuard
        self.accessory = accessory()
        self.footer = footer()
        self.content = content()
    }

    private var hasFooter: Bool { Footer.self != EmptyView.self }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 12)
                accessory
                if !hasFooter {
                    // Esc closes. Return is deliberately left free: tool sheets are full of text
                    // fields and inner default buttons (Skapa, Spara, Generera) that must keep it.
                    // An AppKit button: its text is its accessibility title, so a script or a
                    // UI test finds "the button titled Klar" (see `TitledButton`).
                    // A field with changed text has Esc first (`FieldEditing.shared`): its Esc gives back
                    // what was there, and the next Esc is Klar's.
                    TitledButton(L("common.done"), kind: .prominent, key: FieldEditing.shared.active ? .none : .cancelAction,
                                 identifier: "toolSheet.done", dismisses: true) { close() }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if hasFooter {
                Divider()
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
        // The same limits as a frame with a minimum, an ideal and a maximum, but the content is
        // never laid out wider than the sheet really is (SparkKit `SqueezableFrame`): a frame
        // with a minimum hands its content that minimum also when the sheet got less, and the
        // overflow is clipped on both sides (the prompt history's search field and last button).
        .squeezableFrame(minimum: size.min, ideal: size.ideal, maximum: size.max)
        .presentationSizing(.fitted)
        // Nothing unsaved goes without the question.
        .interactiveDismissDisabled(closeGuard?.isDirty == true)
        .modifier(ToolSheetUnsavedQuestion(closeGuard: closeGuard))
    }

    /// Klar and Esc: close, or first ask when something is unsaved (`closeGuard`).
    private func close() {
        if let closeGuard { closeGuard.attempt { dismiss() } } else { dismiss() }
    }
}

/// What a tool sheet's Klar and Esc check before it closes, and what a choice inside it that
/// leaves the edited thing checks (another animatic in the list): an editor sets `isDirty`,
/// the name and how to save (`AnimaticEditor`). `attempt` runs what was asked for at once when
/// nothing is unsaved, else after the question's Spara (once saved) or Släng.
@MainActor
@Observable
final class ToolSheetCloseGuard {
    /// Something is unsaved.
    var isDirty = false
    /// The name in the question: "Spara ändringarna i ”Probe K1”?".
    var name = ""
    /// The question's text instead of the usual one, e.g. which parts are unsaved.
    var detail: String?
    /// Saves; true when it was saved (a failure is shown by the editor, and the sheet stays).
    @ObservationIgnored var save: (@MainActor () async -> Bool)?
    /// Leaves the changes (nothing is sent).
    @ObservationIgnored var discard: (@MainActor () -> Void)?
    /// The question is showing.
    var asking = false
    @ObservationIgnored private var then: (@MainActor () -> Void)?

    /// Runs `action` now, or after the question when something is unsaved.
    func attempt(_ action: @escaping @MainActor () -> Void) {
        guard isDirty else { action(); return }
        then = action
        asking = true
    }

    func answerSave() {
        let action = then
        then = nil
        Task {
            if await save?() ?? false { action?() }
        }
    }

    func answerDiscard() {
        let action = then
        then = nil
        discard?()
        isDirty = false
        action?()
    }

    func answerCancel() { then = nil }

    /// The editor went away: nothing is guarded any more.
    func clear() {
        isDirty = false
        name = ""
        detail = nil
        save = nil
        discard = nil
    }
}

/// "Spara ändringarna i ”…”?" with Spara (the default button: it costs nothing and destroys
/// nothing), Släng and Avbryt (Esc).
private struct ToolSheetUnsavedQuestion: ViewModifier {
    let closeGuard: ToolSheetCloseGuard?

    func body(content: Content) -> some View {
        if let closeGuard {
            content.alert(L("toolSheet.unsaved.title", closeGuard.name), isPresented: Binding(
                get: { closeGuard.asking }, set: { if !$0 { closeGuard.asking = false } })) {
                Button(L("common.save")) { closeGuard.answerSave() }
                    .sparkDefaultAction()
                    .accessibilityIdentifier("toolSheet.unsaved.save")
                Button(L("toolSheet.unsaved.discard"), role: .destructive) { closeGuard.answerDiscard() }
                    .accessibilityIdentifier("toolSheet.unsaved.discard")
                Button(L("common.cancel"), role: .cancel) { closeGuard.answerCancel() }
                    .accessibilityIdentifier("toolSheet.unsaved.cancel")
            } message: {
                Text(closeGuard.detail ?? L("toolSheet.unsaved.message"))
            }
        } else {
            content
        }
    }
}

extension ToolSheet where Accessory == EmptyView, Footer == EmptyView {
    init(_ title: String, subtitle: String? = nil, size: ToolSheetSize = .medium, closeGuard: ToolSheetCloseGuard? = nil,
         @ViewBuilder content: () -> Content) {
        self.init(title, subtitle: subtitle, size: size, closeGuard: closeGuard, accessory: { EmptyView() }, footer: { EmptyView() },
                  content: content)
    }
}

extension ToolSheet where Footer == EmptyView {
    init(_ title: String, subtitle: String? = nil, size: ToolSheetSize = .medium, closeGuard: ToolSheetCloseGuard? = nil,
         @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.init(title, subtitle: subtitle, size: size, closeGuard: closeGuard, accessory: accessory, footer: { EmptyView() }, content: content)
    }
}

extension ToolSheet where Accessory == EmptyView {
    init(_ title: String, subtitle: String? = nil, size: ToolSheetSize = .medium,
         @ViewBuilder footer: () -> Footer, @ViewBuilder content: () -> Content) {
        self.init(title, subtitle: subtitle, size: size, accessory: { EmptyView() }, footer: footer, content: content)
    }
}

/// Avbryt + a confirming button for sheets that really edit something.
struct ToolSheetFormActions: View {
    var confirmTitle = L("common.save")
    var cancelTitle = L("common.cancel")
    var isDisabled = false
    var isWorking = false
    /// False where the confirming button starts something that costs money (a text request runs
    /// without a dialog once its notice is shown): Return in the sheet's fields then does nothing.
    var returnConfirms = true
    /// Defaults to dismissing the sheet.
    var onCancel: (() -> Void)?
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if isWorking { ProgressView().controlSize(.small) }
        Button(cancelTitle, role: .cancel) { if let onCancel { onCancel() } else { dismiss() } }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("toolSheet.cancel")
        Button(confirmTitle, action: onConfirm)
            // The default button is filled with white text: the readable fill then (SparkTheme).
            .keyboardShortcut(returnConfirms ? .defaultAction : nil).tint(returnConfirms ? Color.sparkAccentFill : Color.sparkAccent)
            .accessibilityIdentifier("toolSheet.confirm")
            .disabled(isDisabled || isWorking)
    }
}

extension View {
    /// Wraps a sheet's root view in the shared chrome with a ”Klar” button.
    /// `closeGuard`: Klar and Esc ask first when something is unsaved.
    func toolSheet(_ title: String, subtitle: String? = nil, size: ToolSheetSize = .medium,
                   closeGuard: ToolSheetCloseGuard? = nil) -> some View {
        ToolSheet(title, subtitle: subtitle, size: size, closeGuard: closeGuard) { self }
    }

    /// As above, with an accessory (cost note, picker, refresh…) left of ”Klar”.
    func toolSheet<Accessory: View>(_ title: String, subtitle: String? = nil, size: ToolSheetSize = .medium,
                                    closeGuard: ToolSheetCloseGuard? = nil,
                                    @ViewBuilder accessory: () -> Accessory) -> some View {
        ToolSheet(title, subtitle: subtitle, size: size, closeGuard: closeGuard, accessory: accessory) { self }
    }

    /// Chrome for an edit form: no ”Klar”, the footer holds Avbryt/Spara (see `ToolSheetFormActions`).
    func toolSheetForm<Footer: View>(_ title: String, subtitle: String? = nil, size: ToolSheetSize = .small,
                                     @ViewBuilder footer: () -> Footer) -> some View {
        ToolSheet(title, subtitle: subtitle, size: size, footer: footer) { self }
    }
}

// MARK: - Destructive confirmations

extension View {
    /// The one wording for destructive confirmations: ”Ta bort ”X”?” / ”Det går inte att ångra.”
    /// Set `item` to ask; the destructive button runs `perform` with it. Avbryt is the default
    /// button: Return never deletes, and Esc cancels too.
    func confirmDelete<Item>(_ item: Binding<Item?>,
                             title: @escaping (Item) -> String,
                             message: String = L("common.cannotUndo"),
                             actionTitle: String = L("common.delete"),
                             perform: @escaping (Item) -> Void) -> some View {
        confirmationDialog(item.wrappedValue.map(title) ?? "",
                           isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
                           titleVisibility: .visible,
                           presenting: item.wrappedValue) { value in
            Button(actionTitle, role: .destructive) { perform(value) }
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: { _ in
            Text(message)
        }
    }

    /// Boolean variant for actions without a specific item (”Rensa historiken?”).
    func confirmDestructive(_ title: String, isPresented: Binding<Bool>,
                            message: String = L("common.cannotUndo"),
                            actionTitle: String = L("common.delete"),
                            perform: @escaping () -> Void) -> some View {
        confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible) {
            Button(actionTitle, role: .destructive, action: perform)
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: {
            Text(message)
        }
    }
}

/// A question with Avbryt and one destructive action, as a sheet of the app's own: its text
/// and buttons have identifiers (`<identifier>.title`, `.message`, `.cancel`, `.confirm`),
/// which a system dialog's cannot. Esc cancels; Return does NOT confirm.
struct ConfirmSheet: View {
    let title: String
    let message: String
    var actionTitle = L("common.delete")
    let identifier: String
    let perform: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("\(identifier).title")
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(identifier).message")
            HStack {
                Spacer()
                Button(L("common.cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("\(identifier).cancel")
                Button(actionTitle, role: .destructive) { dismiss(); perform() }
                    .accessibilityIdentifier("\(identifier).confirm")
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

enum ConfirmText {
    /// ”Ta bort ”Namn”?” – or ”Ta bort <fallback>?” when the name is empty.
    static func delete(_ name: String?, fallback: String = L("confirm.delete.thing.item")) -> String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L("confirm.delete.unnamed", fallback) : L("confirm.delete.named", trimmed)
    }
}
