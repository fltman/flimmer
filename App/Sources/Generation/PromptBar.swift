import SwiftUI
import SparkKit

/// Floating prompt bar at the bottom of the canvas.
///
/// Empty and unfocused it is one slim row, so it doesn't crowd the board; it opens to the
/// full bar (model, format, count, style, cost) when it gets focus (click, or ⌘L) or holds
/// text.
struct PromptBar: View {
    @Bindable var model: PromptBarModel
    let canvas: CanvasModel
    let coordinator: GenerationCoordinator
    let resolveURL: (String) -> URL?
    let submit: () -> Void
    /// Opens the workspace settings (API keys). Nil hides the button in the missing-key notice.
    var openSettings: (() -> Void)?
    @FocusState private var focused: Bool
    /// Flimmer > Inställningar…, for "Lägg in nyckeln…" in local mode.
    @Environment(\.openSettings) private var openAppSettings
    /// The blocked banner, which the user may hide for the block it says (SparkKit).
    @State private var blockedNotice = PromptBlockedNotice()
    /// Stays open from the moment the field gets focus until focus *and* the pointer have left.
    @State private var latch = false
    @State private var hovering = false
    /// The L("promptBar.options") popover; the bar stays open under it.
    @State private var showOptions = false

    init(model: PromptBarModel, canvas: CanvasModel, coordinator: GenerationCoordinator,
         resolveURL: @escaping (String) -> URL?, submit: @escaping () -> Void, openSettings: (() -> Void)? = nil) {
        self.model = model
        self.canvas = canvas
        self.coordinator = coordinator
        self.resolveURL = resolveURL
        self.submit = submit
        self.openSettings = openSettings
    }

    /// Height of the collapsed bar, for the canvas' fit insets.
    static let compactHeight = CanvasChromeLayout.promptCompactHeight

    private var isExpanded: Bool { latch || focused || showOptions || !model.prompt.isEmpty }

    var body: some View {
        let expanded = isExpanded
        VStack(alignment: .leading, spacing: 10) {
            // action: prompt.forslagPilarTabKlick
            if !model.mentionSuggestions.isEmpty {
                MentionSuggestions(suggestions: model.mentionSuggestions, selected: model.mentionIndex) {
                    model.completeMention($0)
                    focused = true
                }
            }
            // action: prompt.referensbilderOchStartbildMarkeradeCanvasbilder
            if expanded {
                references(compact: false)
                if let style = model.activeStyle, model.mode == .image {
                    // action: prompt.projektetsStilreferensPaAv
                    Toggle(isOn: Binding(get: { model.useStyle }, set: { model.useStyle = $0 })) {
                        Label(L("promptBar.styleReference.named", style.name), systemImage: "paintbrush.pointed")
                            .font(.callout)
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help(style.promptFragment)
                }
            }
            // The banner can be hidden: the key button beside Skicka shows it again.
            if model.isBlocked, blockedNotice.isShown { keyNotice }
            HStack(spacing: 10) {
                if !expanded {
                    Image(systemName: model.mode == .image ? "sparkles" : "film")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                // action: prompt.skrivaPromptOchSkicka, prompt.skrivaEttUtkastUtanAtt
                }
                TextField(model.mode == .image ? L("promptBar.placeholder.image")
                                               : L("promptBar.placeholder.video"),
                          text: $model.prompt, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(expanded ? .title3 : .body)
                    .lineLimit(1...6)
                    .focused($focused)
                    .accessibilityLabel(model.mode == .image ? L("promptBar.prompt.image") : L("promptBar.prompt.video"))
                    .accessibilityIdentifier("promptBar.prompt")
                    // A text that Voice Control or another assistive app sets as the field's
                    // AXValue reaches the prompt too, so send follows it (SparkKit `AXValueFollower`).
                    .followsAccessibilityValue($model.prompt)
                    // action: prompt.forslagPilarTabKlick
                    // With the @-list open: ↑/↓ move in it, ⏎/Tab insert, Esc closes it.
                    .onKeyPress(.upArrow) { model.moveMentionSelection(by: -1) ? .handled : .ignored }
                    .onKeyPress(.downArrow) { model.moveMentionSelection(by: 1) ? .handled : .ignored }
                    .onKeyPress(.escape) { model.dismissMentions() ? .handled : .ignored }
                    // action: prompt.genereraBetalt
                    .onKeyPress(.tab) { model.acceptMention() ? .handled : .ignored }
                    .onKeyPress(.return, phases: .down) { press in
                        // ⏎ submits, ⇧⏎ inserts a newline.
                        if press.modifiers.contains(.shift) { return .ignored }
                        if model.acceptMention() { return .handled }
                        submit()
                        return .handled
                    }
                if !expanded {
                    references(compact: true)
                    // "Bild · GPT Image 1": the model menu itself, drawn as the summary, so the
                    // model can be read and chosen (VoiceOver, AX) also while the bar is slim.
                    compactModelMenu
                    sendButton
                }
            }
            if let back = model.takeBack, back.isValid(forCurrent: model.prompt) {
                // Something else replaced what was typed: the way back, until the bar is edited or sent.
                HStack(spacing: 8) {
                    StatusLabel(.info, back.line, prominent: false)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("promptBar.takeBack.line")
                    // action: prompt.skrivaEttUtkastUtanAtt
                    Button(L("promptBar.takeBack")) { model.takeBackPrompt() }
                        .sparkLinkButton()
                        .help(L("promptBar.takeBack.help"))
                        .accessibilityIdentifier("promptBar.takeBack")
                }
                .font(.callout)
            }
            if expanded { controls }
            if let note = model.pictureNote {
                StatusLabel(.info, note)
                    .font(.callout)
                    .accessibilityIdentifier("prompt.pictureNote")
            }
            if let error = model.submitError ?? model.loadError {
                StatusLabel(.error, error)
                    .font(.callout)
            }
        }
        .padding(.horizontal, 14)
        // action: prompt.fokusOchExpanderaFaltet
        .padding(.vertical, expanded ? 14 : 10)
        .frame(maxWidth: expanded ? 760 : 620)
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .glassEffect(in: .rect(cornerRadius: expanded ? 20 : 26))
        .shadow(color: .black.opacity(0.25), radius: expanded ? 20 : 10, y: expanded ? 6 : 3)
        .animation(.snappy(duration: 0.2), value: expanded)
        .onHover { inside in
            hovering = inside
            if !inside, !focused { latch = false }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused { latch = true } else if !hovering { latch = false }
        }
        .onChange(of: model.focusRequest) { if model.takeFocusRequest() { focused = true } }
        .onChange(of: noticeBlock, initial: true) { _, block in blockedNotice.update(block) }
        .onAppear { if model.takeFocusRequest() { focused = true }; model.selectedPictures = canvas.selectedImages.count }
        .onChange(of: canvas.selectedImages.count) { _, count in model.selectedPictures = count }
        // A job typed here that failed gives back what was typed, when the bar is empty (with
        // text, its card has Lägg tillbaka prompten). Without focus: nobody asked for it.
        .onChange(of: failedJobIds) { old, new in
            for id in new where !old.contains(id) {
                guard let job = coordinator.jobs.first(where: { $0.id == id }),
                      let typed = PromptPlacement.refill(after: job, current: model.prompt) else { continue }
                model.offer(typed, mode: job.kind == .video ? .video : .image, from: .failedJob, focus: false)
            }
        }
    }

    private var failedJobIds: [UUID] {
        coordinator.jobs.filter { if case .failed = $0.status { true } else { false } }.map(\.id)
    }

    /// "Bild · GPT Image 1": what the collapsed bar would generate with.
    private var compactSummary: String {
        let name = model.mode == .image ? model.imageModel?.name : model.videoModel?.name
        return [model.mode.title, name].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Missing key

    /// What blocks the bar now, for the banner that can be hidden.
    private var noticeBlock: PromptBlockedNotice.Block? {
        if let missing = model.localMissingKey { return .missingKey(missing) }
        return model.isBlocked ? .availability(model.availability) : nil
    }

    /// Shown instead of a live-looking send button when the workspace can't generate.
    private var keyNotice: some View {
        // A warning's band (`StatusBanner`): the key symbol in the warning's colour, the words in
        // the label colour, and a tint the filled accent buttons keep 3:1 against in both
        // appearances (2.77:1 on the orange wash it had).
        StatusBanner(.warning, model.blockedMessage ?? "", cornerRadius: 10, subjectSymbol: "key.slash", textIdentifier: "prompt.keyNotice") {
            if let missing = model.localMissingKey {
                // On this Mac the keys are Flimmer's own, so the missing one is known for
                // certain: no L("promptBar.tryAnyway"), and the button goes to that key's row.
                // action: prompt.laggInNyckelnPaMacen
                Button(MissingProviderKey.buttonTitle) { MissingKeySheet.openKeySettings(for: missing, openAppSettings) }
                    .sparkProminentButton()
                    .help(L("promptBar.opens", MissingProviderKey.localPlace))
                    .accessibilityIdentifier("prompt.addKey")
            } else if model.availability != .noModels {
                // action: prompt.forsokAndaVidSaknadNyckel
                Button(L("promptBar.tryAnyway")) { model.ignoreMissingKey = true }
                    .buttonStyle(.borderless)
                    .help(L("promptBar.tryAnyway.help"))
            }
            if model.localMissingKey == nil, let openSettings {
                // action: prompt.laggInNyckelServer
                Button(L("promptBar.addKey"), action: openSettings)
                    .sparkProminentButton()
                    .help(L("promptBar.addKey.help"))
            }
            // action: chrome.visaEllerDolj
            Button(L("promptBar.notice.hide"), systemImage: "xmark") { blockedNotice.hide() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help(L("promptBar.notice.hide.help"))
                .accessibilityIdentifier("prompt.keyNotice.hide")
        }
        .controlSize(.small)
        // The notice stands above the field for as long as the bar cannot send: the canvas
        // counts its height (and the spacing under it) when it fits, see `CanvasChromeLayout`.
        .background { GeometryReader { Color.clear.preference(key: PromptBarRestingExtra.self, value: $0.size.height + 10) } }
        .accessibilityElement(children: .contain)
    }

    // MARK: References

    @ViewBuilder
    private func references(compact: Bool) -> some View {
        let images = canvas.selectedImages
        if !images.isEmpty {
            let text = model.mode == .image
                ? L("promptBar.referenceImages", count: images.count)
                : L("promptBar.startImage")
            let side: CGFloat = compact ? 24 : 36
            HStack(spacing: compact ? -8 : 6) {
                ForEach(images.prefix(model.mode == .image ? (compact ? 3 : 8) : 1)) { node in
                    // A selected picture whose file is gone: the sign on it here too (the words are its help).
                    PanelThumbnail(availability: canvas.mediaAvailability(of: node), shown: node.thumbnailUrl ?? node.url, resolveURL: resolveURL) {
                        Color.secondary.opacity(0.2)
                    }
                    .frame(width: side, height: side)
                    .clipShape(.rect(cornerRadius: compact ? 5 : 6))
                    .overlay { RoundedRectangle(cornerRadius: compact ? 5 : 6).strokeBorder(.white.opacity(0.5), lineWidth: compact ? 1 : 0) }
                }
                if !compact {
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .help(text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
        }
    }

    // MARK: Controls

    private enum Density { case titles, optionIcons, icons }

    /// Titles on every picker when there's room; icons (with tooltips and labels) as the
    /// canvas gets narrower.
    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            controlRow(.titles)
            controlRow(.optionIcons)
            controlRow(.icons)
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }

    private func controlRow(_ density: Density) -> some View {
        HStack(spacing: 8) {
            // action: prompt.lageBildVideo
            Picker(L("promptBar.mode"), selection: $model.mode) {
                ForEach(PromptBarModel.Mode.allCases) { Text($0.title).tag($0) }
            }
            .sparkSegmented()
            .labelsHidden()
            .fixedSize()
            .help(L("promptBar.mode.help"))

            modelMenu
                .labelStyle(DynamicLabelStyle(iconOnly: density == .icons))
                .fixedSize()

            options(iconOnly: density != .titles)

            Spacer(minLength: 4)

            // No price for an empty prompt: nothing would be sent.
            if model.hasPrompt, !model.isBlocked {
                CostBadge(model.shownCostEstimate, icon: true, note: model.priceNote)
            }
            if model.isBlocked, !blockedNotice.isShown {
                // The hidden banner's way back.
                // action: chrome.visaEllerDolj
                Button(L("promptBar.notice.show"), systemImage: "key.slash") { blockedNotice.show() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(model.blockedMessage ?? L("promptBar.notice.show"))
                    .accessibilityIdentifier("prompt.keyNotice.show")
            }
            sendButton
        }
    }

    /// Clearly off when it can't send (grey outline), solid accent colour when it can.
    private var sendButton: some View {
        let enabled = model.canSubmit
        let cost = model.shownCostEstimate.spokenLabel()
        // action: prompt.genereraBetalt
        return Button(action: submit) {
            Image(systemName: "arrow.up")
                .font(.headline)
                .frame(width: 30, height: 30)
                .foregroundStyle(enabled ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                .background(enabled ? AnyShapeStyle(Color.sparkAccentFill) : AnyShapeStyle(.clear), in: .circle)
                .overlay { if !enabled { Circle().strokeBorder(.tertiary, lineWidth: 1.5) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!enabled)
        .help(enabled ? L("promptBar.generate.help", cost) : (model.disabledReason ?? L("promptBar.generate")))
        .accessibilityLabel(enabled ? L("promptBar.generate.spoken", cost) : L("promptBar.generate"))
        .accessibilityHint(model.disabledReason ?? "")
    }

    private func options(iconOnly: Bool) -> some View {
        HStack(spacing: 8) {
            Menu {
                // action: prompt.formatOchUpplosning
                Picker(L("promptBar.format"), selection: $model.dimension) {
                    ForEach(model.dimensions, id: \.self) { d in
                        Text("\(d.label)  ·  \(d.width)×\(d.height)").tag(Optional(d))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Label(model.dimension.map { L("promptBar.format.named", $0.label) } ?? L("promptBar.format"), systemImage: "aspectratio")
            }
            .help(model.dimension.map { L("promptBar.format.help", $0.label, "\($0.width)×\($0.height)") } ?? L("promptBar.format.choose"))
            .accessibilityLabel(L("promptBar.format"))
            .accessibilityValue(model.dimension?.label ?? L("promptBar.format.none"))

            if model.mode == .image {
                Menu {
                    // action: prompt.antalBilder14
                    Picker(L("promptBar.count"), selection: $model.numImages) {
                        ForEach(1...4, id: \.self) { Text(countTitle($0)).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Label(countTitle(model.numImages), systemImage: "square.stack")
                }
                .help(L("promptBar.count.help", count: model.numImages))
                .accessibilityLabel(L("promptBar.count.label"))
                .accessibilityValue("\(model.numImages)")

                let preset = model.selectedStyle
                Menu {
                    // action: prompt.stil
                    Picker(L("promptBar.style"), selection: $model.stylePresetID) {
                        Text(L("promptBar.style.none")).tag(String?.none)
                        ForEach(StylePreset.all) { Text($0.name).tag(Optional($0.id)) }
                        if !model.customStyles.isEmpty {
                            Section(L("promptBar.style.custom")) {
                                ForEach(model.customStyles) { Text($0.name).tag(Optional($0.id)) }
                            }
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    Divider()
                    // action: prompt.oppnaStangaFlerAlternativ
                    Button(L("promptBar.style.customize"), systemImage: "plus") { showOptions = true }
                } label: {
                    Label(preset?.name ?? L("promptBar.style"), systemImage: "paintpalette")
                }
                .help(preset.map { L("promptBar.style.named", $0.name) } ?? L("promptBar.style.none.help"))
                .accessibilityLabel(L("promptBar.style"))
                .accessibilityValue(preset?.name ?? L("promptBar.style.none.spoken"))
            } else {
                // The lengths the model takes (the register's), stepped through one by one; a
                // model whose length cannot be chosen has no picker.
                if model.videoModel?.offeredLengths.isEmpty == true {
                    Text(L("promptBar.length.fixed"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    // action: prompt.videolangd
                    Stepper(L("promptBar.length.value", count: Int(model.askedLength)), onIncrement: { model.stepLength(up: true) },
                            onDecrement: { model.stepLength(up: false) })
                        .help(L("promptBar.length.help"))
                        .accessibilityLabel(L("promptBar.length.label"))
                        .accessibilityValue(L("promptBar.length.spoken", count: Int(model.askedLength)))
                }
                // Sound on or off for a model with the choice (Veo 3); the price on the send button follows it.
                if model.videoModel?.audioChoice == true {
                    // action: prompt.medLjud
                    Toggle(L("promptBar.audio"), isOn: $model.generateAudio)
                        .toggleStyle(.checkbox)
                        .help(L("promptBar.audio.help"))
                        .accessibilityIdentifier("promptBar.audio")
                }
            }

            moreOptions
        }
        .labelStyle(DynamicLabelStyle(iconOnly: iconOnly))
        .fixedSize()
    }

    /// Negative prompt, own styles and the camera bag (image), motion (video): everything that
    /// is set once in a while lives in a popover, so the bar itself stays one row of controls.
    private var moreOptions: some View {
        let active = model.activeOptionCount
        // action: prompt.oppnaStangaFlerAlternativ
        return Button { showOptions.toggle() } label: {
            Label(L("promptBar.options"), systemImage: active > 0 ? "slider.horizontal.3" : "ellipsis")
                .labelStyle(.iconOnly)
                .foregroundStyle(active > 0 ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.primary))
        }
        .help(model.mode == .image ? L("promptBar.options.help.image")
                                   : L("promptBar.options.help.video"))
        .accessibilityLabel(L("promptBar.options"))
        .accessibilityValue(active > 0 ? L("promptBar.options.active", count: active) : L("promptBar.options.noneActive"))
        .accessibilityIdentifier("promptBar.moreOptions")
        .popover(isPresented: $showOptions, arrowEdge: .top) {
            PromptOptionsPopover(model: model)
        }
    }

    private func countTitle(_ n: Int) -> String { L("promptBar.imageCount", count: n) }

    /// Models grouped by provider (shown by its real name), each row with its price.
    /// "Bildmodell"/"Image Model" (or the video one) to VoiceOver, with the chosen model as its
    /// value, and the identifier `promptBar.model` (part 4: not found by AX).
    private var modelMenu: some View {
        // action: prompt.valjaModell
        Menu { modelPicker } label: {
            Label(currentModelName ?? L("promptBar.model.choose"), systemImage: model.mode == .image ? "cpu" : "film")
                .lineLimit(1)
        }
        .modifier(ModelMenuAccessibility(mode: model.mode, current: currentModel, identifier: "promptBar.model"))
    }

    /// The slim bar's summary ("Bild · GPT Image 1") as the same menu: drawn as before (secondary
    /// text, no border, no arrow), read and opened as the model picker.
    private var compactModelMenu: some View {
        // action: prompt.valjaModell
        Menu { modelPicker } label: {
            Text(compactSummary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(-1)
        .modifier(ModelMenuAccessibility(mode: model.mode, current: currentModel, identifier: "promptBar.model.compact"))
    }

    private var currentModel: (name: String, provider: String)? {
        switch model.mode {
        case .image: model.imageModel.map { ($0.name, $0.provider) }
        case .video: model.videoModel.map { ($0.name, $0.provider) }
        }
    }
    private var currentModelName: String? { currentModel?.name }

    @ViewBuilder
    // action: prompt.lasaModellkatalogenIdPrisLjudval
    private var modelPicker: some View {
        switch model.mode {
        case .image:
            // action: prompt.valjaModell
            Picker(L("promptBar.model"), selection: $model.imageModelID) {
                ForEach(distinct(model.catalog.models.map(\.provider)), id: \.self) { provider in
                    Section(sectionTitle(provider)) {
                        ForEach(model.catalog.models.filter { $0.provider == provider }) { m in
                            Text(rowTitle(m.name, price: model.menuEstimate(m), unit: L("promptBar.unit.image"))).tag(Optional(m.id))
                        }
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        case .video:
            // action: prompt.valjaModell
            Picker(L("promptBar.model"), selection: $model.videoModelID) {
                ForEach(distinct(model.catalog.videoModels.map(\.provider)), id: \.self) { provider in
                    Section(sectionTitle(provider)) {
                        ForEach(model.catalog.videoModels.filter { $0.provider == provider }) { m in
                            // A model billed by length shows its price per second; the send button has the whole clip's.
                            // (As the window shows it: a price without a real source and date is unknown.)
                            let row = model.menuEstimate(m)
                            Text(rowTitle(m.name, price: row.0, unit: row.perSecond ? L("promptBar.unit.second") : L("promptBar.unit.clip"))).tag(Optional(m.id))
                        }
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    // (`GenerationCoordinator.Status.isFailure` is below, at the end of the file.)

    /// "OpenAI", or "OpenAI – API-nyckel saknas" ("OpenAI – API key missing") when the workspace has no key for it.
    private func sectionTitle(_ provider: String) -> String {
        let name = ProviderName.display(provider)
        let usable = GenerationAvailability.evaluate(modelProvider: provider, hasModels: true, apiKeys: model.knownKeys,
                                                     catalogInjected: GenerationAvailability.catalogIsInjected).isReady
        return usable ? name : L("promptBar.provider.noKey", name)
    }

    /// "GPT Image 1 – ≈ 0,42 kr/bild"; just the name when the price is unknown.
    private func rowTitle(_ name: String, price: CostEstimate, unit: String) -> String {
        guard let label = price.unitLabel(per: unit) else { return name }
        return "\(name) – \(label)"
    }

    private func distinct(_ providers: [String]) -> [String] {
        var seen: [String] = []
        for p in providers where !seen.contains(p) { seen.append(p) }
        return seen
    }
}

/// The model menu's help, and what VoiceOver and AX read: "Bildmodell" (or "Videomodell") with
/// the chosen model, or "ingen", as its value. One for the bar's two forms.
private struct ModelMenuAccessibility: ViewModifier {
    let mode: PromptBarModel.Mode
    let current: (name: String, provider: String)?
    let identifier: String

    func body(content: Content) -> some View {
        let image = mode == .image
        let help: String = if let current {
            image ? L("promptBar.imageModel.help", current.name, ProviderName.display(current.provider))
                  : L("promptBar.videoModel.help", current.name, ProviderName.display(current.provider))
        } else {
            image ? L("promptBar.imageModel.choose") : L("promptBar.videoModel.choose")
        }
        content
            .help(help)
            .accessibilityLabel(image ? L("promptBar.imageModel") : L("promptBar.videoModel"))
            .accessibilityValue(current?.name ?? L("promptBar.model.none"))
            .accessibilityIdentifier(identifier)
    }
}

private struct DynamicLabelStyle: LabelStyle {
    let iconOnly: Bool
    func makeBody(configuration: Configuration) -> some View {
        if iconOnly { Label(configuration).labelStyle(.iconOnly) } else { Label(configuration) }
    }
}

/// At most five @-mention candidates on an opaque panel, so the canvas doesn't show through.
private struct MentionSuggestions: View {
    let suggestions: [Mentions.Candidate]
    /// The row the arrow keys have highlighted.
    let selected: Int
    let pick: (Mentions.Candidate) -> Void
    private static let maxRows = 5

    var body: some View {
        // The window of rows follows the highlighted one, so every suggestion can be reached.
        let range = Mentions.visibleRange(selected: selected, count: suggestions.count, maxRows: Self.maxRows)
        let hidden = suggestions.count - range.count
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(zip(range, suggestions[range])), id: \.1.id) { index, s in
                // action: prompt.forslagPilarTabKlick
                Button { pick(s) } label: {
                    Label(s.name, systemImage: icon(s.kind))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 8)
                        .background(index == selected ? AnyShapeStyle(Color.sparkAccentFill.opacity(0.18)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(s.name), \(kindTitle(s.kind))")
                .accessibilityAddTraits(index == selected ? .isSelected : [])
            }
            Text(hidden > 0 ? L("promptBar.mentions.hint.more", count: hidden) : L("promptBar.mentions.hint"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 2)
        }
        .padding(6)
        .frame(maxWidth: 360, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("promptBar.mentions")
    }

    private func icon(_ kind: LibraryEntity.Kind) -> String {
        switch kind {
        case .character: "person.fill"
        case .location: "mappin.and.ellipse"
        case .prop: "cube.fill"
        }
    }

    private func kindTitle(_ kind: LibraryEntity.Kind) -> String {
        switch kind {
        case .character: L("promptBar.mention.character")
        case .location: L("promptBar.mention.location")
        case .prop: L("promptBar.mention.prop")
        }
    }
}

/// Chips for running/failed generations, shown above the prompt bar.
struct GenerationJobsStrip: View {
    let coordinator: GenerationCoordinator
    /// The prompt bar, for a failed job's Lägg tillbaka prompten (nil: no such button).
    var prompt: PromptBarModel?

    var body: some View {
        let visible = coordinator.jobs.filter { $0.status != .completed }.prefix(5)
        // (A cancelled job stays until it is dismissed, so that what it may have cost is seen.)
        // Stays while paused, so the way back is never hidden.
        if !visible.isEmpty || coordinator.queuePaused {
            HStack(spacing: 8) {
                queueControl
                ForEach(Array(visible)) { job in
                    HStack(spacing: 6) {
                        switch job.status {
                        case .queued:
                            Image(systemName: "clock").foregroundStyle(.secondary)
                                .accessibilityLabel(L("generation.queued"))
                        case .submitting:
                            ProgressView().controlSize(.small)
                        case .processing(let progress, _):
                            if let progress, progress > 0 {
                                ProgressView(value: min(progress > 1 ? progress / 100 : progress, 1))
                                    .progressViewStyle(.circular).controlSize(.small)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        case .failed:
                            StatusSymbol(.error, label: L("generation.failed"))
                        case .canceled:
                            EmptyView()
                        case .completed:
                            EmptyView()
                        }
                        // A failure says why, in a whole sentence: it wraps (up to four lines, and
                        // wider) instead of being cut after a few words. The rest stay one line.
                        Text(label(job))
                            .lineLimit(job.status.isFailure ? 4 : 1)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: job.status.isFailure ? 520 : 260, alignment: .leading)
                            .help(job.status.isFailure ? label(job) : "")
                            .accessibilityIdentifier(job.status.isFailure ? "generation.failure.text" : "generation.job.text")
                        if case .canceled(let charged) = job.status {
                            // What it may have cost, said as an upplysning (never as a price), and
                            // that a result the service still delivers is not fetched (the series' shared rules)
                            // Two sentences: it wraps, as a failure's text does, instead of being cut.
                            StatusLabel(.info, charged ? L("generation.canceled.mayHaveBeenCharged") : L("generation.canceled.notCharged"))
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: 420, alignment: .leading)
                                .accessibilityIdentifier("generation.canceled.text")
                            // action: prompt.jobbremsanStangAvbrutetTaBort
                            Button { coordinator.dismiss(job.id) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain)
                                .help(L("generation.dismissCanceled"))
                                .accessibilityLabel(L("generation.dismissCanceled"))
                        } else if case .failed = job.status {
                            if let prompt, job.typedPrompt != nil {
                                // Only fills the bar (with Ta tillbaka when it has text): no new paid path.
                                // action: prompt.skrivaEttUtkastUtanAtt
                                Button(L("promptBar.putBack")) { prompt.putPromptBack(job) }
                                    .sparkLinkButton()
                                    .help(L("promptBar.putBack.help"))
                                    .accessibilityIdentifier("generation.putPromptBack")
                            }
                            // action: prompt.jobbremsanStangAvbrutetTaBort
                            Button { coordinator.dismiss(job.id) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain)
                                .help(L("generation.dismissError"))
                                .accessibilityLabel(L("generation.dismissError"))
                        } else if job.status != .queued, coordinator.canCancel(job) {
                            // action: prompt.avbrytaAnvandarensPagaendeGenerering
                            Button { Task { await coordinator.cancel(job.id) } } label: { Image(systemName: "stop.circle") }
                                .buttonStyle(.plain)
                                .help(L("generation.cancelRunning.help"))
                                .accessibilityLabel(L("generation.cancelRunning"))
                                .accessibilityIdentifier("generation.cancelRunning")
                        } else if job.status == .queued {
                            // action: prompt.jobbremsanStangAvbrutetTaBort
                            Button { coordinator.dismiss(job.id) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain)
                                .help(L("generation.removeQueued.help"))
                                .accessibilityLabel(L("generation.removeQueued"))
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        // Why the last cancel did not go through.
                        if let problem = job.cancelProblem, !job.status.isFinished {
                            StatusLabel(.warning, problem, prominent: false)
                                .font(.caption)
                                .fixedSize()
                                .offset(y: 22)
                        }
                    }
                    .font(.callout)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .glassEffect(in: .capsule)
                    .help({ if case .failed(let e) = job.status { return L("generation.failure.help", e, job.prompt) }; return job.prompt }())
                }
            }
        }
    }

    /// Pause/resume for the queue, like the web client's: shown while something is queued or
    /// running (or while paused). Pausing holds back what hasn't been sent yet; generations
    /// already with the server run to the end.
    @ViewBuilder
    private var queueControl: some View {
        let queued = coordinator.queuedCount
        let running = coordinator.activeCount - queued
        if coordinator.queuePaused || queued > 0 || running > 0 {
            let paused = coordinator.queuePaused
            let summary: String = switch (queued > 0, paused) {
            case (false, false): L("queue.summary.active", "\(running)")
            case (false, true): L("queue.summary.active.paused", "\(running)")
            case (true, false): L("queue.summary.activeAndQueued", "\(running)", "\(queued)")
            case (true, true): L("queue.summary.activeAndQueued.paused", "\(running)", "\(queued)")
            }
            HStack(spacing: 6) {
                // action: prompt.pausaAterupptaKon
                Button {
                    if paused { coordinator.resumeQueue() } else { coordinator.pauseQueue() }
                } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .foregroundStyle(paused ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.secondary))
                }
                .buttonStyle(.plain)
                .help(paused ? L("generation.queue.resume.help")
                             : L("generation.queue.pause.help"))
                .accessibilityLabel(paused ? L("generation.queue.resume") : L("generation.queue.pause"))
                .accessibilityIdentifier("generationQueue.pauseResume")
                if paused || queued > 0 {
                    Text(summary).foregroundStyle(paused ? .primary : .secondary)
                }
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassEffect(in: .capsule)
            .accessibilityElement(children: .contain)
            .accessibilityValue(summary)
        }
    }

    private func label(_ job: GenerationCoordinator.Job) -> String {
        switch job.status {
        case .failed(let error): error
        case .processing(_, let message?) where !message.isEmpty: message
        default:
            switch job.kind {
            case .video: "🎬 " + job.prompt
            case .workflow: "✨ " + job.prompt
            case .upscale: "⤢ " + job.prompt
            case .lipsync: "👄 " + job.prompt
            case .image: job.prompt
            }
        }
    }
}

/// The height of what the prompt bar shows above its field while at rest (its notice when it
/// cannot send, with the spacing under it); 0 when there is nothing.
struct PromptBarRestingExtra: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension GenerationCoordinator.Status {
    /// A failed job: its row says why, in a whole sentence, and may wrap.
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
