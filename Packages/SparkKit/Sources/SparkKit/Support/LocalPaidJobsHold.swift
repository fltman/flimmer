import Foundation

// QUITTING ASKS WHILE THE HELPER HAS PAID WORK IN FLIGHT.
//
// In Work on This Mac the paid jobs (a radio play, a voice-over, a picture, a film, a run of the
// text model …) run in the helper, and quitting stops the helper (`QuitCleanup.stopLocalHelper`):
// it waits a few seconds for requests in flight and then ends them. Before, nobody was asked. The
// helper tells the app every time the number changes (`LocalServer.paidJobsRunning`); while it is
// above 0 the app session holds quit with `LocalPaidJobsHold.id` (the jobs belong to no window),
// and the quit question is the usual one (`QuitPolicy.message`: Avbryt is the default and Esc,
// "Avsluta ändå" is destructive). What the jobs are is read from `/local/status` when the number
// changes, waiting at most `kindsWithin`; when it does not answer, only the number is said.
// Switching to a server stops the helper too, and asks the same way.

public enum LocalPaidJobsHold {
    /// The hold's id in the quit question (`QuitHold`).
    public static let id = "localHelper.paidJobs"
    /// How long `/local/status` is waited for when the kinds are read.
    public static let kindsWithin: TimeInterval = 1

    /// What stops the helper.
    public enum Stop: Sendable { case quit, switchMode }

    /// The hold while `running` paid jobs are in flight; nil for none.
    public static func hold(running: Int, kinds: LocalPaidJobs? = nil) -> QuitHold? {
        guard running > 0 else { return nil }
        return QuitHold(id: id, summary: summary(running: running, kinds: kinds, for: .quit))
    }

    /// "2 betalda jobb pågår på den här Macen: 1 hörspel och 1 bild. Avslutar du nu avbryts de,
    /// och det som redan är betalt kan gå förlorat." Only the number when the kinds are not known.
    public static func summary(running: Int, kinds: LocalPaidJobs?, for stop: Stop) -> String {
        let known = (kinds?.kinds ?? [:]).filter { $0.value > 0 }
        let count = known.isEmpty ? max(1, running) : known.values.reduce(0, +)
        let what = known.isEmpty
            ? L("localPaidJobs.summary", count: count)
            : L("localPaidJobs.summary.kinds", count: count, Localization.list(order(known).map { kindText($0.kind, $0.count) }))
        return [what, consequence(count, stop)].joined(separator: " ")
    }

    /// What stopping the helper does to them.
    static func consequence(_ count: Int, _ stop: Stop) -> String {
        switch (stop, count == 1) {
        case (.quit, true): L("localPaidJobs.quit.one")
        case (.quit, false): L("localPaidJobs.quit.many")
        case (.switchMode, true): L("localPaidJobs.switch.one")
        case (.switchMode, false): L("localPaidJobs.switch.many")
        }
    }

    /// The question before a switch of mode stops the helper, and its button ("Byt ändå").
    public static var switchTitle: String { L("localPaidJobs.switch.title") }
    public static var switchAnyway: String { L("localPaidJobs.switch.anyway") }

    /// The helper's kinds (videoproducer `services/paid-jobs.ts`) in a fixed order, an unknown one last.
    static let kindOrder = ["radio-play", "voice", "image", "video", "lipsync", "portrait", "upscale", "workflow", "text", "vision"]

    static func order(_ kinds: [String: Int]) -> [(kind: String, count: Int)] {
        var listed: [(kind: String, count: Int)] = kindOrder.compactMap { kind in kinds[kind].map { (kind, $0) } }
        let others = kinds.filter { !kindOrder.contains($0.key) }.values.reduce(0, +)
        if others > 0 { listed.append(("other", others)) }
        return listed
    }

    static func kindText(_ kind: String, _ count: Int) -> String {
        switch kind {
        case "radio-play": L("localPaidJobs.kind.radioPlay", count: count)
        case "voice": L("localPaidJobs.kind.voice", count: count)
        case "image": L("localPaidJobs.kind.image", count: count)
        case "video": L("localPaidJobs.kind.video", count: count)
        case "lipsync": L("localPaidJobs.kind.lipsync", count: count)
        case "portrait": L("localPaidJobs.kind.portrait", count: count)
        case "upscale": L("localPaidJobs.kind.upscale", count: count)
        case "workflow": L("localPaidJobs.kind.workflow", count: count)
        case "text": L("localPaidJobs.kind.text", count: count)
        case "vision": L("localPaidJobs.kind.vision", count: count)
        default: L("localPaidJobs.kind.other", count: count)
        }
    }
}
