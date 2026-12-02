import Foundation

/// A project the window does not open because it belongs to the other side.
///
/// The project list was read from one side, a server or the helper on this Mac
/// (`WorkflowNavigation.projectsListedOn`). After a switch of mode the window waits for the new
/// account (`SignedInAccountWait`, B2); when it has come, the app works on the other side, and a
/// project from the old list is not there. Before, the window tried anyway and ended in the
/// generic "Projektet kunde inte öppnas". Now it opens nothing: the project closes, and the list
/// says where it is, "Projektet finns på servern, inte på den här Macen.", with one way forward,
/// "Byt tillbaka till servern" (the app's own switch of mode, `AppSession.switchMode`).
///
/// The button is left out when the app knows the server would not take the user back: it did
/// not answer the list (the list was the offline copy), it had a problem (`ServerCheck`), or the
/// user was not signed in there. Only what the app already knows: no request is made for this.
///
/// The reverse, a project from this Mac while switching to a server, is not reached today: that
/// switch leaves the signed-in phase at once (`.restoring`), so the browser and its project go,
/// and the server's browser reads its own list. The same check covers it should that change, with
/// "Projektet finns på den här Macen, inte på servern." and "Byt tillbaka till den här Macen".
public struct ProjectElsewhere: Sendable, Equatable, Identifiable {
    public var projectId: String
    public var projectName: String
    /// Where the project is: the side its list was read from.
    public var side: AppMode
    /// "Byt tillbaka …" is offered.
    public var offersSwitchBack: Bool
    public var id: String { projectId }

    public init(projectId: String, projectName: String, side: AppMode, offersSwitchBack: Bool) {
        self.projectId = projectId
        self.projectName = projectName
        self.side = side
        self.offersSwitchBack = offersSwitchBack
    }

    /// When the account has come: nil, open it (it was listed on the side the app works on now,
    /// or where it was listed is not known); otherwise the window opens nothing and the list says
    /// this. `serverReachable` and `serverSignedIn`: what the app knows of the server it left.
    public static func check(projectId: String, projectName: String, listedOn: AppMode?, workingOn: AppMode,
                             serverReachable: Bool, serverSignedIn: Bool) -> ProjectElsewhere? {
        guard let listedOn, listedOn != workingOn else { return nil }
        // This Mac's helper is always there to go back to; the server only when it is known to be.
        let back = listedOn == .local || (serverReachable && serverSignedIn)
        return ProjectElsewhere(projectId: projectId, projectName: projectName, side: listedOn, offersSwitchBack: back)
    }

    /// "Projektet finns på servern, inte på den här Macen."
    public var message: String {
        side == .server ? L("projectElsewhere.onServer") : L("projectElsewhere.onThisMac")
    }

    /// "Byt tillbaka till servern"
    public var switchBackTitle: String {
        side == .server ? L("projectElsewhere.backToServer") : L("projectElsewhere.backToThisMac")
    }

    /// `projects.open` for such a project: 409 `not_available`, reason `project_on_server` (or
    /// `project_on_this_mac`), and nothing is opened.
    public var agentError: AgentAPIError {
        switch side {
        case .server:
            AgentAPIError(.notAvailable, "The project was not opened: it is on the server, and Flimmer works on this Mac now. Ask the user; the project list offers to switch back to the server when that can work.",
                          reason: "project_on_server")
        case .local:
            AgentAPIError(.notAvailable, "The project was not opened: it is on this Mac, and Flimmer works with a server now. Ask the user; the project list offers to switch back to this Mac.",
                          reason: "project_on_this_mac")
        }
    }
}
