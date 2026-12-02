import Foundation
import Testing
@testable import SparkKit

/// Block openfile: a `.flimmerproject` opened from Finder (a double-click, Öppna med, the Dock,
/// `open -a`) did nothing since 64d1f9d. The root view's `.onOpenURL` kept only invite links, and
/// with it present SwiftUI handed it every opened URL and the app delegate an empty list, so the
/// package never reached the package inbox. Now one router takes every opened URL from both paths.
@MainActor
@Suite struct OpenedURLRouterTests {
    static let package = URL(fileURLWithPath: "/Users/me/Desktop/Hamnen.flimmerproject")
    static let invite = URL(string: "flimmer-guest://invite?server=http%3A%2F%2F127.0.0.1%3A3998&token=abc")!
    static let movie = URL(fileURLWithPath: "/Users/me/Desktop/take.mov")
    static let web = URL(string: "https://flimmer.example.com/x.flimmerproject")!

    /// A router whose destinations write down what they were given.
    final class Sink {
        var invites: [URL] = []
        var packages: [[URL]] = []
        var refused: [String?] = []
        var senderAsked = 0
        var time = Date(timeIntervalSinceReferenceDate: 1_000)
    }

    static func router(_ sink: Sink, sender: String?, own: SiblingKind = .guest) -> OpenedURLRouter {
        OpenedURLRouter(invite: { sink.invites.append($0) }, packages: { sink.packages.append($0) },
                        refused: { sink.refused.append($0) }, sender: { sink.senderAsked += 1; return sender },
                        own: own, now: { sink.time })
    }

    @Test func aPackageGoesToThePackageInbox() {
        let sink = Sink()
        let routing = Self.router(sink, sender: nil).receive([Self.package])
        #expect(sink.packages == [[Self.package]])
        #expect(sink.invites.isEmpty && sink.refused.isEmpty)
        #expect(routing == .init(packages: [Self.package]))
        // The extension in capitals is still a package; Finder's sender (not a family app) is the user.
        let upper = URL(fileURLWithPath: "/Users/me/Hamnen.FlimmerProject")
        #expect(Self.router(Sink(), sender: "com.apple.finder").receive([upper]).packages == [upper])
    }

    @Test func anInviteLinkGoesToTheInviteInbox() {
        let sink = Sink()
        let routing = Self.router(sink, sender: "com.brattoo.glimmer").receive([Self.invite])
        #expect(sink.invites == [Self.invite])
        #expect(sink.packages.isEmpty && sink.refused.isEmpty)
        #expect(routing == .init(invites: [Self.invite]))
        // Only packages ask who sent the event; an invite link is taken from any sender, as before.
        #expect(sink.senderAsked == 0)
    }

    @Test func anotherFileOrSchemeIsIgnored() {
        let sink = Sink()
        let routing = Self.router(sink, sender: nil).receive([Self.movie, Self.web])
        #expect(routing.ignored == [Self.movie, Self.web])
        #expect(sink.invites.isEmpty && sink.packages.isEmpty && sink.refused.isEmpty && sink.senderAsked == 0)
    }

    @Test func aPackageFromARefusedSenderIsDropped() {
        // A release Glimmer handing a file to a guest Flimmer (the series' shared rules): dropped, and said.
        let sink = Sink()
        let routing = Self.router(sink, sender: "com.brattoo.glimmer", own: .guest).receive([Self.package, Self.invite])
        #expect(routing.refused == [Self.package] && routing.packages.isEmpty)
        #expect(sink.packages.isEmpty)
        #expect(sink.refused == ["com.brattoo.glimmer"])
        #expect(sink.invites == [Self.invite], "the invite link in the same batch still arrives")
        // The same sort is accepted.
        let same = Sink()
        Self.router(same, sender: "com.brattoo.glimmer.debug.guest", own: .guest).receive([Self.package])
        #expect(same.packages == [[Self.package]] && same.refused.isEmpty)
    }

    @Test func aMixedBatchIsSortedAndAnEmptyOneDoesNothing() {
        let sink = Sink()
        let router = Self.router(sink, sender: nil)
        router.receive([])
        #expect(sink.senderAsked == 0 && sink.packages.isEmpty && sink.invites.isEmpty)
        let other = URL(fileURLWithPath: "/Users/me/Other.flimmerproject")
        let routing = router.receive([Self.movie, Self.package, Self.invite, other])
        #expect(routing == .init(invites: [Self.invite], packages: [Self.package, other], ignored: [Self.movie]))
        #expect(sink.packages == [[Self.package, other]])
        #expect(sink.senderAsked == 1)
    }

    /// Both paths for one open event (SwiftUI's handler, then the delegate): the package is asked
    /// about once. Opened again later, it is asked about again.
    @Test func thePackageDeliveredByBothPathsIsRoutedOnce() {
        let sink = Sink()
        let router = Self.router(sink, sender: nil)
        router.receive([Self.package])
        router.receive([Self.package])
        router.receive([URL(fileURLWithPath: "/Users/me/Desktop/./Hamnen.flimmerproject")])
        #expect(sink.packages == [[Self.package]])
        sink.time = sink.time.addingTimeInterval(OpenedURLRouter.repeatWindow + 0.1)
        router.receive([Self.package])
        #expect(sink.packages == [[Self.package], [Self.package]])
    }
}

/// The app's two entry points for opened URLs both go through the router, and no `.onOpenURL`
/// keeps only invite links (the bug). Read off the main thread (`SourceCorpus`).
@Suite struct OpenedURLRouterSourceTests {
    @Test func bothEntryPointsGoThroughTheRouter() throws {
        let app = try AppSource.read("App/Sources/SparkApp.swift")
        let open = try #require(AppSource.body(of: "func application(_ application: NSApplication, open urls: [URL])", in: app))
        #expect(open.contains("OpenedURLRouter.shared.receive(urls)"), "the delegate hands every URL to the router")
        for direct in ["ProjectPackageInbox", "InviteLinkInbox", "filter", "guard"] {
            #expect(!open.contains(direct), "the delegate decides nothing itself: \(direct)")
        }
        // The shared router is the only thing that fills the two inboxes from an open event, and it
        // asks the open event's sender (the delegate's own check, HandoverSender, is in the router).
        let shared = try #require(AppSource.body(of: "extension OpenedURLRouter", in: app))
        #expect(shared.contains("ProjectPackageInbox.shared.receive($0)") && shared.contains("InviteLinkInbox.shared.receive($0)"))
        #expect(shared.contains("SparkAppDelegate.openEventSender()"))
        let sender = try #require(AppSource.body(of: "static func openEventSender()", in: app))
        #expect(sender.contains("NSAppleEventManager.shared().currentAppleEvent") && sender.contains("keySenderPIDAttr"))

        var handlers = 0
        for file in AppSource.swiftFiles(under: "App/Sources") {
            let text = try AppSource.read(file)
            if file != "App/Sources/SparkApp.swift" {
                #expect(!text.contains("ProjectPackageInbox.shared.receive("), "\(file): only the router fills the package inbox")
            }
            var rest = text[...]
            while let hit = rest.range(of: ".onOpenURL") {
                defer { rest = rest[hit.upperBound...] }
                // A handler, not a mention in a comment (`.onOpenURL`): a closure or an argument follows.
                guard let next = rest[hit.upperBound...].first(where: { $0 != " " }), next == "{" || next == "(" else { continue }
                handlers += 1
                let closure = try #require(AppSource.body(of: ".onOpenURL", in: String(rest[hit.lowerBound...])))
                #expect(closure.contains("OpenedURLRouter.shared.receive([url])"), "\(file): \(closure)")
                for filter in ["isInviteScheme", "isInviteURL", "isPackage", "if ", "guard"] {
                    #expect(!closure.contains(filter), "\(file): an .onOpenURL never filters (\(filter)): \(closure)")
                }
            }
        }
        #expect(handlers == 1, "the root view's one handler (InviteLinkFlow)")
    }
}
