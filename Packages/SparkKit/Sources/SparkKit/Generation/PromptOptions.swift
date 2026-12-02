import Foundation

/// The web client's "Camera Bag" (`client/src/components/generation/CameraBag.tsx`): the
/// choice is not a request field, it becomes a suffix on the image prompt.
public struct CameraSettings: Codable, Sendable, Hashable {
    public var cameraType: String
    public var lens: String
    public var aperture: Double
    public var focalLength: Int

    public init(cameraType: String = "35mm Digital", lens: String = "Modern Sharp", aperture: Double = 2.8, focalLength: Int = 50) {
        self.cameraType = cameraType
        self.lens = lens
        self.aperture = aperture
        self.focalLength = focalLength
    }

    public static let builtInCameraTypes = ["35mm Vintage", "35mm Digital", "65mm IMAX", "Super 16", "Medium Format", "Anamorphic"]
    public static let builtInLenses = ["Vintage Lo-Fi", "Modern Sharp", "Tilt-Shift", "Macro", "Fisheye", "Telephoto"]
    public static let apertureRange: ClosedRange<Double> = 1.2...22
    public static let focalLengthRange: ClosedRange<Double> = 14...200

    /// "2.8", "4", "1.2": one decimal at most and a decimal point, as JavaScript prints it.
    public var apertureText: String {
        let tenths = (aperture * 10).rounded()
        return tenths.truncatingRemainder(dividingBy: 10) == 0 ? String(Int(tenths / 10)) : "\(Int(tenths / 10)).\(Int(tenths) % 10)"
    }

    /// ", shot on 35mm Digital camera, Modern Sharp lens, f/2.8, 50mm", exactly as the web
    /// client appends it in `generationStore.generate`.
    public var promptSuffix: String {
        ", shot on \(cameraType) camera, \(lens) lens, f/\(apertureText), \(focalLength)mm"
    }

    /// "35mm Digital, Modern Sharp, f/2.8, 50mm": for tooltips and summaries.
    public var summary: String { "\(cameraType), \(lens), f/\(apertureText), \(focalLength)mm" }
}

public struct CameraPreset: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var settings: CameraSettings

    public init(id: String, name: String, settings: CameraSettings) {
        self.id = id
        self.name = name
        self.settings = settings
    }
}

public enum PromptComposer {
    /// The prompt an image generation is sent with, in the web client's order: the text, the
    /// project's active style reference, the quick style, then the camera.
    public static func imagePrompt(_ text: String, styleFragment: String? = nil, preset: StylePreset? = nil,
                                   camera: CameraSettings? = nil) -> String {
        var prompt = text
        if let styleFragment, !styleFragment.isEmpty { prompt += ", \(styleFragment)" }
        if let preset { prompt += preset.promptSuffix }
        if let camera { prompt += camera.promptSuffix }
        return prompt
    }

    /// The web's "Motion" slider: 0–100 in steps of 5.
    public static func motionAmount(_ value: Double) -> Int {
        Int((min(max(value, 0), 100) / 5).rounded()) * 5
    }

    /// Nil for a blank negative prompt or a model that doesn't take one.
    public static func negativePrompt(_ text: String, model: ImageModel?) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard model?.supportsNegativePrompt == true, !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// The user's own quick styles, camera presets, camera types and lenses.
///
/// The web client keeps these in the browser's `localStorage` (`vp:customStylePresets` and
/// friends in `generationStore.ts`), not on the server, so they are per browser there and per
/// Mac here; the JSON has the same shape under the same keys.
public struct PromptPresetStore: @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private enum Key {
        static let styles = "vp:customStylePresets"
        static let cameraPresets = "vp:customCameraPresets"
        static let cameraTypes = "vp:customCameraTypes"
        static let lenses = "vp:customLenses"
    }

    private func read<T: Decodable>(_ key: String) -> [T] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }

    private func write<T: Encodable>(_ value: [T], _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    // MARK: Styles

    public var customStyles: [StylePreset] { read(Key.styles) }

    /// Built-in styles followed by the user's own.
    public var allStyles: [StylePreset] { StylePreset.all + customStyles }

    /// Saves a new style; nil when the name or the keywords are blank. The keywords get the
    /// leading ", " the web client adds, so they can be appended to a prompt as they are.
    @discardableResult
    public func addStyle(name: String, keywords: String, now: Date = .now) -> StylePreset? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let keywords = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !keywords.isEmpty else { return nil }
        var styles = customStyles
        let preset = StylePreset(id: uniqueID("custom", now: now, taken: styles.map(\.id)), name: name,
                                 promptSuffix: keywords.hasPrefix(",") ? keywords : ", \(keywords)")
        styles.append(preset)
        write(styles, Key.styles)
        return preset
    }

    public func removeStyle(_ id: String) { write(customStyles.filter { $0.id != id }, Key.styles) }

    /// Takes a style out as one undo step "Ta bort stil ”Noir”" on `undoManager`; ⌘Z puts it
    /// back in its place. `onChange` runs after the undo and the redo (the prompt bar reloads).
    @MainActor
    public func removeStyle(_ id: String, undoManager: UndoManager?, onChange: @escaping @MainActor () -> Void = {}) {
        removeUndoably(Key.styles, where: { (s: StylePreset) in s.id == id }, name: { L("promptOptions.step.removeStyle", $0.name) },
                       undoManager: undoManager, onChange: onChange)
    }

    // MARK: Camera

    public var cameraPresets: [CameraPreset] { read(Key.cameraPresets) }

    @discardableResult
    public func addCameraPreset(name: String, settings: CameraSettings, now: Date = .now) -> CameraPreset? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        var presets = cameraPresets
        let preset = CameraPreset(id: uniqueID("cam", now: now, taken: presets.map(\.id)), name: name, settings: settings)
        presets.append(preset)
        write(presets, Key.cameraPresets)
        return preset
    }

    public func removeCameraPreset(_ id: String) { write(cameraPresets.filter { $0.id != id }, Key.cameraPresets) }

    /// Takes a camera preset out as one undo step "Ta bort kameraförval ”…”".
    @MainActor
    public func removeCameraPreset(_ id: String, undoManager: UndoManager?, onChange: @escaping @MainActor () -> Void = {}) {
        removeUndoably(Key.cameraPresets, where: { (p: CameraPreset) in p.id == id }, name: { L("promptOptions.step.removeCameraPreset", $0.name) },
                       undoManager: undoManager, onChange: onChange)
    }

    public var customCameraTypes: [String] { read(Key.cameraTypes) }
    public var cameraTypes: [String] { CameraSettings.builtInCameraTypes + customCameraTypes }
    public var customLenses: [String] { read(Key.lenses) }
    public var lenses: [String] { CameraSettings.builtInLenses + customLenses }

    /// False when the name is blank or already offered.
    @discardableResult
    public func addCameraType(_ name: String) -> Bool { add(name, to: Key.cameraTypes, builtIn: CameraSettings.builtInCameraTypes) }
    public func removeCameraType(_ name: String) { write(customCameraTypes.filter { $0 != name }, Key.cameraTypes) }

    /// Takes a camera type out of the list as one undo step "Ta bort kameratyp ”…”".
    @MainActor
    public func removeCameraType(_ name: String, undoManager: UndoManager?, onChange: @escaping @MainActor () -> Void = {}) {
        removeUndoably(Key.cameraTypes, where: { (t: String) in t == name }, name: { L("promptOptions.step.removeCameraType", $0) },
                       undoManager: undoManager, onChange: onChange)
    }

    @discardableResult
    public func addLens(_ name: String) -> Bool { add(name, to: Key.lenses, builtIn: CameraSettings.builtInLenses) }
    public func removeLens(_ name: String) { write(customLenses.filter { $0 != name }, Key.lenses) }

    /// Takes a lens out of the list as one undo step "Ta bort objektiv ”…”".
    @MainActor
    public func removeLens(_ name: String, undoManager: UndoManager?, onChange: @escaping @MainActor () -> Void = {}) {
        removeUndoably(Key.lenses, where: { (l: String) in l == name }, name: { L("promptOptions.step.removeLens", $0) },
                       undoManager: undoManager, onChange: onChange)
    }

    /// The undo steps' target (UndoManager does not keep it, so it lives as long as the app).
    private final class UndoTarget: @unchecked Sendable {}
    nonisolated(unsafe) private static let undoTarget = UndoTarget()

    /// Takes the first item that matches out of the list under `key` as ONE undo step named
    /// after it (`UndoManager.separateStep`); ⌘Z puts it back where it was, ⇧⌘Z takes it again.
    @MainActor
    private func removeUndoably<T: Codable & Equatable>(_ key: String, where matches: (T) -> Bool, name: (T) -> String,
                                                        undoManager: UndoManager?, onChange: @escaping @MainActor () -> Void) {
        var list: [T] = read(key)
        guard let index = list.firstIndex(where: matches) else { return }
        let item = list.remove(at: index)
        write(list, key)
        guard let undoManager else { return }
        register(.put(item, at: index), key: key, name: name(item), on: undoManager, onChange: onChange)
    }

    private enum ListStep<T> { case put(T, at: Int), take(T) }

    @MainActor
    private func register<T: Codable & Equatable>(_ step: ListStep<T>, key: String, name: String, on undoManager: UndoManager,
                                                  onChange: @escaping @MainActor () -> Void) {
        let store = self
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: Self.undoTarget) { _ in
                MainActor.assumeIsolated {
                    var list: [T] = store.read(key)
                    switch step {
                    case .put(let item, let index):
                        if !list.contains(item) { list.insert(item, at: min(index, list.count)) }
                        store.write(list, key)
                        store.register(ListStep.take(item), key: key, name: name, on: undoManager, onChange: onChange)
                    case .take(let item):
                        let index = list.firstIndex(of: item) ?? list.count
                        list.removeAll { $0 == item }
                        store.write(list, key)
                        store.register(ListStep.put(item, at: index), key: key, name: name, on: undoManager, onChange: onChange)
                    }
                    onChange()
                }
            }
            undoManager.setActionName(name)
        }
    }

    private func add(_ name: String, to key: String, builtIn: [String]) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var custom: [String] = read(key)
        guard !name.isEmpty, !custom.contains(name), !builtIn.contains(name) else { return false }
        custom.append(name)
        write(custom, key)
        return true
    }

    /// `custom-<milliseconds>` like the web client's `Date.now()` ids, bumped if taken.
    private func uniqueID(_ prefix: String, now: Date, taken: [String]) -> String {
        var stamp = Int(now.timeIntervalSince1970 * 1000)
        while taken.contains("\(prefix)-\(stamp)") { stamp += 1 }
        return "\(prefix)-\(stamp)"
    }
}
