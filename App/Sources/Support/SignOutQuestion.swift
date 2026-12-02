import SwiftUI
import SparkKit

/// Signing out never removes what was written in the project windows without asking (
/// SparkKit `SignOutDrafts`): with drafts or tool results saved on this Mac for the user, the
/// question "Det finns osparade utkast i 3 projekt." comes first, with Behåll (the default, and
/// Esc: they stay for the next sign-in of the same user) and Ta bort (destructive: they go, also
/// the paid analyses). Every way of signing out goes through here: Inställningar › Konto, the
/// account menu in the project list, and the invite sheet. Before it, the open projects' canvas
/// question; after it, the same question for the canvas changes kept on this Mac
/// (SparkKit `SignOutCanvasJournals`): "Ändringar på canvasen i 2 projekt har inte
/// sparats på servern." with Behåll (the default, and Esc: sent after the next sign-in of the
/// same user) and Släng (destructive).
///
/// Släng with a canvas save already on its way (SparkKit `CanvasDiscardWait`): what
/// was not sent yet never is, and the save on its way, which cannot be called back, is waited for
/// before the sign-out: past 0.3 s the window says "Väntar på att förra sparningen blir klar…",
/// with no Stopp. If the server took it: "N ändringar hann sparas innan du slängde", with Visa
/// (the default: the sign-out stops, and the project opens with them selected) and Logga ut (Esc:
/// the sign-out goes on). Refused: nothing was written, and the sign-out goes on as before.
@MainActor
@Observable
final class SignOutFlow {
    /// The question is showing, for this many projects.
    var projects: Int?
    /// The canvas journals' question is showing, for this many projects.
    var canvasProjects: Int?
    /// Släng waits for a save already on its way: the line shows in this window.
    var waitsForDiscard = false
    /// What the server took of it: the notice.
    var discardLanded: [CanvasDiscardLanded]?
    @ObservationIgnored private var then: (@MainActor () -> Void)?

    /// Signs out at once when nothing is saved, else asks first. `then` runs after the sign-out.
    ///
    /// One question at a time: first every open project whose canvas changes the
    /// server has not taken (saved now; asked "Ändringarna kunde inte sparas" only if that fails,
    /// in its own window, one project after the other: SparkKit `ProjectCloseGuard`), then this
    /// question about the drafts. Avbryt at a project's question stops the sign-out.
    func start(_ session: AppSession, then: (@MainActor () -> Void)? = nil) {
        ProjectCloseGuard.leave(OpenProjectSessions.shared.leaveGuards, then: { [self] in askAboutDrafts(session, then: then) })
    }

    private func askAboutDrafts(_ session: AppSession, then: (@MainActor () -> Void)?) {
        self.then = then
        if let count = SignOutDrafts.question(.shared, userId: session.user?.id) {
            projects = count
        } else {
            askAboutCanvasJournals(session)
        }
    }

    /// Behåll or Ta bort, then the canvas journals' question, then the sign-out.
    func answer(_ answer: SignOutDrafts.Answer, session: AppSession) {
        SignOutDrafts.answer(answer, store: .shared, userId: session.user?.id)
        projects = nil
        // The next question once this one has gone: the window shows one dialog at a time, and
        // one asked for while the last is still closing would not show.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            askAboutCanvasJournals(session)
        }
    }

    /// One question at a time: this one after the drafts' (written now, also what a project's
    /// question just kept: `SignOutCanvasJournals.question` flushes first).
    private func askAboutCanvasJournals(_ session: AppSession) {
        // The canvas's journals and the screenplays' together: one question.
        Task { @MainActor in
            if let count = await SignOutJournals.question(canvas: .shared, scripts: .shared, userId: session.user?.id) {
                canvasProjects = count
            } else {
                finish(session)
            }
        }
    }

    /// Behåll or Släng, then the sign-out. Släng with a save on its way waits for it first, and
    /// tells what the server took of it.
    func answerCanvas(_ answer: SignOutCanvasJournals.Answer, session: AppSession) {
        // Släng lets the screenplays' journals go too (`discarded`: nothing of them is sent after).
        SignOutJournals.answerScripts(answer, scripts: .shared, userId: session.user?.id)
        SignOutCanvasJournals.answer(answer, journals: .shared, userId: session.user?.id)
        canvasProjects = nil
        let wait = CanvasJournals.shared.discardWait
        // Nothing on its way: at once, as before.
        guard answer == .discard, wait.isWaiting else { finish(session); return }
        waitsForDiscard = true
        Task { @MainActor in
            let landed = await wait.landed()
            waitsForDiscard = false
            guard !landed.isEmpty else { finish(session); return }
            // The notice once the line has gone: the window shows one dialog at a time.
            try? await Task.sleep(for: .milliseconds(350))
            discardLanded = landed
        }
    }

    /// Visa: the sign-out stops here, and the project opens with what was saved selected.
    func showDiscardLanded() {
        let landed = discardLanded ?? []
        discardLanded = nil
        then = nil
        if let shown = CanvasDiscardLanded.shown(landed) { CanvasDiscardReveal.shared.show(shown) }
    }

    /// Logga ut (and Esc): the sign-out goes on, as asked.
    func signOutAfterDiscardLanded(_ session: AppSession) {
        discardLanded = nil
        finish(session)
    }

    private func finish(_ session: AppSession) {
        let then = then
        self.then = nil
        Task {
            await session.signOut()
            then?()
        }
    }
}

extension View {
    /// The question of `flow` (`SignOutFlow`), shown on this view.
    func signOutDraftsQuestion(_ flow: SignOutFlow, session: AppSession) -> some View {
        confirmationDialog(SignOutDrafts.title(count: flow.projects ?? 0),
                          isPresented: Binding(get: { flow.projects != nil }, set: { if !$0 { flow.projects = nil } })) {
            Button(SignOutDrafts.remove, role: .destructive) { flow.answer(.remove, session: session) }
                .accessibilityIdentifier("signOut.drafts.remove")
            // Behåll destroys nothing: it is the default, and Esc.
            Button(SignOutDrafts.keep, role: .cancel) { flow.answer(SignOutDrafts.escapeAnswer, session: session) }
                .sparkDefaultAction()
                .accessibilityIdentifier("signOut.drafts.keep")
        } message: {
            Text(SignOutDrafts.message)
        }
        .confirmationDialog(SignOutJournals.title(count: flow.canvasProjects ?? 0),
                            isPresented: Binding(get: { flow.canvasProjects != nil }, set: { if !$0 { flow.canvasProjects = nil } })) {
            Button(SignOutCanvasJournals.discard, role: .destructive) { flow.answerCanvas(.discard, session: session) }
                .accessibilityIdentifier("signOut.canvasJournals.discard")
            // Behåll destroys nothing: it is the default, and Esc.
            Button(SignOutCanvasJournals.keep, role: .cancel) { flow.answerCanvas(SignOutCanvasJournals.escapeAnswer, session: session) }
                .sparkDefaultAction()
                .accessibilityIdentifier("signOut.canvasJournals.keep")
        } message: {
            Text(SignOutJournals.message)
        }
        // Släng with a save already on its way: the same line as a project opened
        // again, past 0.3 s. No Stopp: the save cannot be called back, and the wait ends when the
        // server answers it or the request times out.
        .appSheet(isPresented: Binding(get: { flow.waitsForDiscard && CanvasJournals.shared.discardWait.isShown }, set: { _ in })) {
            VStack(spacing: 12) {
                ProgressView()
                Text(PreviousCanvasSaveWait.message)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .interactiveDismissDisabled()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("signOut.canvasJournals.discardWait")
        }
        // The server took it: said plainly. Visa destroys nothing (the default); Esc signs out.
        .alert(CanvasDiscardLanded.title(flow.discardLanded ?? []), isPresented: Binding(get: { flow.discardLanded != nil }, set: { _ in })) {
            Button(CanvasDiscardLanded.showTitle) { flow.showDiscardLanded() }
                .sparkDefaultAction()
                .help(CanvasDiscardLanded.showHelp)
                .accessibilityHint(CanvasDiscardLanded.showHelp)
                .accessibilityIdentifier("signOut.canvasJournals.landed.show")
            Button(CanvasDiscardLanded.signOutTitle, role: .cancel) { flow.signOutAfterDiscardLanded(session) }
                .accessibilityIdentifier("signOut.canvasJournals.landed.signOut")
        } message: {
            Text(CanvasDiscardLanded.message(flow.discardLanded ?? []))
        }
    }
}
