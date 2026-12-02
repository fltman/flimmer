import SparkKit
import SwiftUI

/// The text for a key in the app's string catalog (App/Resources/Localizable.xcstrings).
/// The one lookup form in the app; see docs/DEVELOPMENT.md, "Språk".
///
///     Text(L("login.title"))
///     L("projects.deleted", count: n, name)     // "%lld … %@": the count picks the plural variant
nonisolated func L(_ key: String, count: Int? = nil, _ values: String...) -> String {
    Localization.string(key, count: count, values, bundle: .main)
}
