import SwiftUI
import SparkKit

extension View {
    /// Every sheet in the app is presented through this, never with `.sheet` directly: it is
    /// SwiftUI's sheet, and while it is open it is in `OpenSheetRegistry` with its own `dismiss`,
    /// so that a confirmed quit can close it the way it closes and then terminate the usual way
    /// (`QuitController`; `endSheet` does not close a SwiftUI sheet).
    func appSheet<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                 @ViewBuilder content: @escaping () -> Content) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) { QuitClosableSheet { content() } }
    }

    /// As above, for a sheet shown while `item` is set.
    func appSheet<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                     @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        sheet(item: item, onDismiss: onDismiss) { value in QuitClosableSheet { content(value) } }
    }
}

/// A sheet's content, registered with its `dismiss` while it is on screen.
private struct QuitClosableSheet<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var id = UUID()

    var body: some View {
        content()
            .onAppear {
                let dismiss = dismiss
                OpenSheetRegistry.shared.opened(id) { dismiss() }
            }
            .onDisappear { OpenSheetRegistry.shared.closed(id) }
    }
}
