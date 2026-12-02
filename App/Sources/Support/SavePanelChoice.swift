import AppKit
import SparkKit
#if DEBUG
import os
#endif

extension NSSavePanel {
    /// Shows the panel and gives the place the user chose, nil when they canceled. Every save and
    /// open panel in the app asks through this, so that a Debug build started with
    /// `-debugSaveName <name>` (an open panel: `-debugOpenName <name>`) uses
    /// `<container>/Data/tmp/debug-save/<name>` instead of showing the panel (`DebugFileNames`;
    /// docs/DEVELOPMENT.md, "Spara och öppna utan panel"). Everything after the panel is as
    /// usual. In a Release build the switch is not compiled at all.
    @MainActor func chosenURL() -> URL? {
        #if DEBUG
        if let choice = DebugFilePanel.choice(open: self is NSOpenPanel, folder: (self as? NSOpenPanel)?.canChooseDirectories == true && (self as? NSOpenPanel)?.canChooseFiles == false) {
            return choice
        }
        #endif
        guard runModal() == .OK else { return nil }
        return url
    }
}

#if DEBUG
/// The Debug-only side of `chosenURL`: the flags read from the launch arguments.
enum DebugFilePanel {
    private static let log = Logger(subsystem: "com.brattoo.flimmer", category: "debug-save")

    /// nil: no flag, the panel is shown. `.some(nil)`: the flag's name was refused (logged), as
    /// if the user had canceled. `.some(url)`: the place to use.
    @MainActor static func choice(open: Bool, folder: Bool = false) -> URL?? {
        // A panel that picks a folder to save in (several files at once) takes the save flag.
        let key = open && !folder ? DebugFileNames.openArgument : DebugFileNames.saveArgument
        guard let name = DebugFileNames.argument(key) else { return nil }
        do {
            let url = folder ? try DebugFileNames.saveFolderURL(name) : open ? try DebugFileNames.openURL(name) : try DebugFileNames.saveURL(name)
            log.notice("-\(key, privacy: .public): \(url.path, privacy: .public) instead of the panel")
            return .some(url)
        } catch {
            log.error("-\(key, privacy: .public) refused: \(String(describing: error), privacy: .public)")
            return .some(nil)
        }
    }
}
#endif
