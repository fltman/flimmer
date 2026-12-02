import SparkKit

/// Values the canvas's texts put in, in the user's region (docs/DEVELOPMENT.md, "Språk").
enum CanvasText {
    /// A zoom level in whole percent: 100 → "100 %" in Swedish, "100%" in English.
    static func percent(_ value: Int) -> String { SpokenValue.percent(Double(value) / 100) }
}
