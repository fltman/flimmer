import SwiftUI
import SparkKit

/// The command palette (⌘K): one field over every command, the project's scenes, shots
/// and scripts, other projects, and the asset search as the last row. Shown as an overlay
/// (not a sheet) so a chosen command can open its own sheet right away.
struct CommandPaletteView: View {
    let items: [PaletteItem]
    @Binding var isPresented: Bool
    /// Called after the palette has closed, with the chosen row and the typed query.
    let run: (PaletteItem, String) -> Void

    @AppStorage("commandPaletteRecents") private var recentsRaw = ""
    @State private var query = ""
    @State private var highlighted = 0
    /// A row that cannot run, chosen: it stays, and its reason is said louder.
    @State private var refused: String?
    @FocusState private var focused: Bool

    private static let recentCapacity = 8

    private var result: PaletteResult {
        CommandPalette.rank(items, query: query, recents: RecentList(encoded: recentsRaw, capacity: Self.recentCapacity).ids)
    }

    var body: some View {
        let result = result
        ZStack(alignment: .top) {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture { close() }
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "command").foregroundStyle(.secondary)
                    TextField(L("palette.search"), text: $query)
                        .followsAccessibilityValue($query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($focused)
                        .onSubmit { choose(result.items, at: highlighted) }
                        .onKeyPress(.downArrow) { move(1, count: result.items.count); return .handled }
                        .onKeyPress(.upArrow) { move(-1, count: result.items.count); return .handled }
                        .onKeyPress(.escape) { close(); return .handled }
                        .accessibilityLabel(L("palette.search.spoken"))
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(result.items.enumerated()), id: \.element.id) { index, item in
                                if query.isEmpty, result.recentCount > 0, index == 0 { header(L("palette.recent")) }
                                if query.isEmpty, result.recentCount > 0, index == result.recentCount { header(L("palette.all")) }
                                row(item, selected: index == highlighted)
                                    .id(item.id)
                                    .onTapGesture { choose(result.items, at: index) }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 380)
                    .onChange(of: highlighted) { _, new in
                        if result.items.indices.contains(new) { proxy.scrollTo(result.items[new].id) }
                    }
                }
                Divider()
                HStack(spacing: 14) {
                    Text(L("palette.hint.choose"))
                    Text(L("palette.hint.run"))
                    Text(L("palette.hint.close"))
                    Spacer()
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 16).padding(.vertical, 7)
            }
            .frame(width: 580)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
            .padding(.top, 70)
            .onExitCommand { close() }
        }
        .onAppear { focused = true }
        .onChange(of: query) { highlighted = 0 }
        .transition(.opacity)
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 2)
    }

    private func row(_ item: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.icon)
                .frame(width: 20)
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 10) {
                    Text(item.title).lineLimit(1)
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.callout).lineLimit(1)
                            .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                    }
                }
                // Why the command cannot run now (the registry's reason): the row stays.
                if let reason = item.unavailable {
                    Text(reason).font(refused == item.id ? .caption.weight(.semibold) : .caption).lineLimit(2)
                        .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                }
            }
            .opacity(item.unavailable == nil ? 1 : 0.6)
            Spacer(minLength: 12)
            Text(item.shortcut ?? (item.kind == .action ? "" : item.kind.label))
                .font(item.shortcut == nil ? .caption : .callout)
                .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .background(selected ? AnyShapeStyle(Color.sparkAccentFill) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .help(item.unavailable ?? "")
    }

    private func move(_ delta: Int, count: Int) {
        guard count > 0 else { return }
        highlighted = (highlighted + delta + count) % count
    }

    private func choose(_ list: [PaletteItem], at index: Int) {
        guard list.indices.contains(index) else { return }
        let item = list[index], typed = query.trimmingCharacters(in: .whitespaces)
        // Off: the palette stays, with the system's sound and the reason on the row.
        guard item.unavailable == nil else {
            refused = item.id
            highlighted = index
            PlaybackMute.alert()
            return
        }
        if item.id != CommandPalette.assetSearchID {
            var recents = RecentList(encoded: recentsRaw, capacity: Self.recentCapacity)
            recents.record(item.id)
            recentsRaw = recents.encoded
        }
        close()
        run(item, typed)
    }

    private func close() { isPresented = false }
}
