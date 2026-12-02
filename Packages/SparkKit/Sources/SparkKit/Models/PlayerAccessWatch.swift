import AVFoundation
import Foundation

/// A player that stops on one of the server's own files (block 403→404, plan 3.7): `/uploads`
/// asks the roles at every request, so after the user was taken out of the project the next
/// Range request of a film is 404 and AVPlayer fails or stops (it cannot recover from it). In
/// almost every case another signal has closed the window already; when none came (only looking,
/// no save, the channels down), the item's failure is reported once (`report`, the window's
/// `ProjectAccess.Signal.mediaNotFound`, which probes the project). A file of another host is
/// never reported.
@MainActor
public final class PlayerAccessWatch {
    private var observation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var told = false
    /// Reported or cancelled: nothing more comes from it.
    public var isDone: Bool { told }
    private let report: @MainActor () -> Void

    /// `server`: the Flimmer server the window works with (`APIClient.baseURL`).
    public init(item: AVPlayerItem, url: URL, server: URL?, report: @escaping @MainActor () -> Void) {
        self.report = report
        guard Self.isOwn(url, server: server) else { return }
        observation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor [weak self] in self?.failed() }
        }
        // AVFoundation posts it on a thread of its own: to the main actor, in the order posted.
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item,
                                                             queue: nil) { [weak self] _ in
            Task { @MainActor [weak self] in self?.failed() }
        }
    }

    isolated deinit { cancel() }

    /// The file is on the window's own server: the same scheme, host and port.
    public nonisolated static func isOwn(_ url: URL, server: URL?) -> Bool {
        guard let server, let host = url.host(), !url.isFileURL else { return false }
        return host.lowercased() == server.host()?.lowercased() && url.scheme == server.scheme
            && (url.port ?? Self.defaultPort(url.scheme)) == (server.port ?? Self.defaultPort(server.scheme))
    }

    private nonisolated static func defaultPort(_ scheme: String?) -> Int? {
        switch scheme { case "http": 80; case "https": 443; default: nil }
    }

    /// Once: the item stays failed, and nothing more is to be said about it.
    private func failed() {
        guard !told else { return }
        cancel()
        report()
    }

    /// The player went away: nothing is reported after this.
    public func cancel() {
        told = true
        observation?.invalidate()
        observation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
    }
}
