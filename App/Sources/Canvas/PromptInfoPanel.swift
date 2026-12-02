import SwiftUI
import AppKit
import SparkKit

/// Everything known about how a canvas picture or video was made: prompt, negative prompt,
/// model, provider, seed, size, cost, who made it and when (Detaljer), the steps from
/// references to result (Arbetsflöde) and its lineage from the server (Ursprung).
///
/// Self-contained, for the lightbox's side panel and the inspector. Reading is free: the
/// stored AI description and the lineage are plain reads. Only L("promptInfo.analyze") costs, and asks first.
struct PromptInfoPanel: View {
    let session: ProjectSession
    let node: CanvasNode
    let close: () -> Void

    typealias Tab = PromptInfo.Tab

    @State private var tab = Tab.details
    @State private var analysis: AssetAnalysis?
    /// The asset lookup answered 404: the file isn't in the library (e.g. an external URL).
    @State private var notInLibrary = false
    @State private var chain: ProvenanceChain?
    @State private var chainError: String?
    @State private var loadingChain = false
    @State private var paid = PaidActionPresenter()
    @State private var analyzing = false
    /// The node is an HDR film (`CanvasNode.hdrKind`, else read from the file once).
    @State private var hdr: HDRKind?
    @Environment(AppSession.self) private var app
    @State private var message: String?
    @State private var copied: String?

    private var info: PromptInfo { PromptInfo(node: node) }
    /// An upload has only Detaljer (`PromptInfo.tabs`): no empty prompt, model or workflow.
    private var tabs: [Tab] { info.tabs }

    /// The stored description: the node's own (the web writes it there), else the asset's.
    private var description: String { info.aiDescription.isEmpty ? (analysis?.aiDescription ?? "") : info.aiDescription }
    private var keywords: [String] { info.aiKeywords.isEmpty ? (analysis?.aiKeywords ?? []) : info.aiKeywords }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("canvas.menu.promptInfo")).font(.headline)
                Spacer()
                // action: canvasPanels.stangaPanelen
                Button(L("common.close"), systemImage: "xmark", action: close)
                    .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    .help(L("promptInfo.close.help"))
                    .accessibilityIdentifier("promptInfo.close")
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            if tabs.count > 1 {
                // action: canvasPanels.flikarnaDetaljerArbetsflodeHarkomst
                Picker(L("promptInfo.tab"), selection: $tab) {
                    ForEach(tabs) { Text($0.title).tag($0) }
                }
                .sparkSegmented().labelsHidden()
                .padding(.horizontal, 14).padding(.bottom, 10)
                .accessibilityIdentifier("promptInfo.tabs")
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch tab {
                    // action: canvasPanels.lasaPromptNegativPromptStil
                    case .details: details
                    case .workflow: workflow
                    // action: canvasPanels.harkomstKedjaOchKostnad
                    case .provenance: provenance
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ToolMessage(text: message)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: node.url) { await loadAnalysis() }
        .task(id: node.url) {
            hdr = node.hdrKind(resolveURL: session.api.resolveMediaURL)
            if hdr == nil, let path = node.url, APIClient.isFilmFile(path), let url = session.api.resolveMediaURL(path) { hdr = await HDRVideo.kind(of: url) }
        }
        .task(id: info.generationId) { await loadChain() }
        .onChange(of: node.id) {
            if !tabs.contains(tab) { tab = .details }
            message = nil
        }
        .paidConfirmation(paid)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("promptInfo")
    }

    // MARK: Detaljer

    @ViewBuilder private var details: some View {
        let info = info
        if let url = node.url.flatMap(session.api.resolveMediaURL) {
            MediaThumb(url: url, size: 220, wide: true)
        }
        if !info.hasGenerationData {
            // An upload says so, and shows no prompt or model it never had.
            Text(info.filename.isEmpty ? L("promptInfo.none") : L("promptInfo.uploaded", info.filename))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("promptInfo.uploaded")
        } else {
            generation(info)
        }
        analysisSection
        VStack(alignment: .leading, spacing: 8) {
            if let date = info.createdAt { field(L("promptInfo.created"), date.formatted(date: .abbreviated, time: .shortened)) }
            if !info.generatedByName.isEmpty { field(L("promptInfo.createdBy"), info.generatedByName) }
            field(L("common.type"), info.isVideo ? L("assets.type.video") : L("wsSettings.models.image"))
            // An HDR film: shown and rendered in SDR, the render's way (`HDRVideo`).
            if hdr != nil {
                StatusLabel(.info, HDRVideo.notice(serverToneMaps: app.serverInfo?.hdrToSdr), prominent: false)
                    .font(.caption)
                    .accessibilityIdentifier("promptInfo.hdr")
            }
            if let d = info.duration { field(L("promptInfo.length"), "\(d.formatted(.number.precision(.fractionLength(0...1)))) s") }
            if let w = analysis?.width, let h = analysis?.height, w > 0, h > 0 {
                field(L("promptInfo.size"), "\(Int(w)) × \(Int(h)) px")
            } else {
                field(L("promptInfo.canvasSize"), "\(Int(node.width.rounded())) × \(Int(node.height.rounded()))")
            }
            if let comparison = node.upscaleComparison {
                field(L("promptInfo.upscaled"), comparison.scale.map { "\($0)×" } ?? L("promptInfo.yes"))
            }
            if info.hasGenerationData { field(L("promptInfo.model"), info.model.isEmpty ? L("promptInfo.unknown") : info.model) }
            if !info.provider.isEmpty { field(L("promptInfo.provider"), info.provider) }
            if let seed = info.seed { field(L("promptInfo.seed"), seed, copy: seed, id: "Seed") }
            if let cost = chain?.current?.cost { field(L("promptInfo.cost"), LoggedCost.text(Self.dollars(cost), bound: chain?.current?.costBound)) }
            if let id = info.generationId { field(L("promptInfo.generationId"), String(id.prefix(8)) + "…", copy: id, id: "Generations-id") }
        }
    }

    /// What made the picture: its prompt, negative prompt, style and references (not for an upload).
    @ViewBuilder private func generation(_ info: PromptInfo) -> some View {
        section(L("promptInfo.prompt")) {
            HStack(spacing: 4) {
                copyButton(info.prompt, id: "prompt")
                // action: canvasPanels.ateranvandPrompt
                Button(L("promptInfo.reuse"), systemImage: "sparkles") {
                    session.prompt.offer(info.prompt, mode: info.isVideo ? .video : .image, from: .promptInfo)
                    message = L("promptInfo.reused")
                }
                .disabled(info.prompt.isEmpty)
                .help(L("promptInfo.reuse.help"))
                .accessibilityIdentifier("promptInfo.reuse")
            }
        } content: {
            box(info.prompt.isEmpty ? L("promptInfo.noPromptSaved") : info.prompt, dimmed: info.prompt.isEmpty)
        }
        if !info.negativePrompt.isEmpty {
            section(L("promptInfo.negative")) { copyButton(info.negativePrompt, id: "negative") } content: {
                box(info.negativePrompt, dimmed: true)
            }
        }
        if let style = info.stylePresetName(custom: PromptPresetStore().customStyles) {
            section(L("promptInfo.style")) { EmptyView() } content: { Text(style) }
        }
        if !info.referenceImageUrls.isEmpty {
            section(L("promptInfo.referenceImages")) { EmptyView() } content: { references(info.referenceImageUrls) }
        }
    }

    @ViewBuilder private var analysisSection: some View {
        if !description.isEmpty || !keywords.isEmpty {
            section(L("promptInfo.description")) { if !description.isEmpty { copyButton(description, id: "description") } } content: {
                VStack(alignment: .leading, spacing: 6) {
                    if !description.isEmpty { box(description) }
                    if !keywords.isEmpty { keywordList(keywords) }
                }
            }
        } else if analysis != nil, !info.isVideo, !GLTFFile.isModel(node.url ?? "") {
            section(L("promptInfo.description")) { EmptyView() } content: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        // action: canvasPanels.analyseraBildBetalt
                        Button(analyzing ? L("promptInfo.analyzing") : L("promptInfo.analyze"), systemImage: "eye") {
                            paid.ask(.imageAnalysis(title: L("promptInfo.analyze.title"),
                                                    detail: L("promptInfo.analyze.detail"), pictures: .selected,
                                                    workspaceId: session.project.workspaceId)) { Task { await analyze() } }
                        }
                            // Writes the description to the file in the library: not for viewers.
                            .disabled(analyzing || !session.canEdit)
                            .accessibilityIdentifier("promptInfo.analyze")
                        if analyzing { ProgressView().controlSize(.small) }
                    }
                    PaidNote(text: L("promptInfo.analyze.note"))
                    TextPriceLine(.vision(images: 1, outputCharacters: 0), workspaceId: session.project.workspaceId)
                }
            }
        }
    }

    // MARK: Workflow

    @ViewBuilder private var workflow: some View {
        let info = info
        VStack(spacing: 0) {
            if !info.referenceImageUrls.isEmpty {
                step(L("promptInfo.referenceImages"), tint: .cyan) {
                    VStack(alignment: .leading, spacing: 4) {
                        references(info.referenceImageUrls)
                        Text(L("promptInfo.references", count: info.referenceImageUrls.count))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                arrow
            }
            step(L("promptInfo.prompt"), tint: .blue) { // accent:ok category: the steps of the prompt information
                Text(info.prompt.isEmpty ? L("promptInfo.noPrompt") : info.prompt).lineLimit(4)
            }
            arrow
            if !info.stylePreset.isEmpty || !info.negativePrompt.isEmpty {
                step(L("promptInfo.modifiers"), tint: .purple) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let style = info.stylePresetName(custom: PromptPresetStore().customStyles) {
                            Text(style).font(.caption)
                                .padding(.horizontal, 8).padding(.vertical, 2)
                                .background(Color.purple.opacity(0.18), in: .capsule)
                        }
                        if !info.negativePrompt.isEmpty {
                            Text(L("promptInfo.avoid", info.negativePrompt)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
                arrow
            }
            step(L("promptInfo.model"), tint: .indigo) { // not orange: that is the accent
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.model.isEmpty ? L("promptInfo.unknown") : info.model).fontWeight(.medium)
                    if !info.provider.isEmpty { Text(L("promptInfo.via", info.provider)).font(.caption).foregroundStyle(.secondary) }
                    if let seed = info.seed { Text(L("promptInfo.seed.value", seed)).font(.caption).foregroundStyle(.secondary) }
                }
            }
            arrow
            step(L("promptInfo.result"), tint: .green) { /* status:ok category: the steps of the prompt information */
                HStack(spacing: 10) {
                    if let url = node.url.flatMap(session.api.resolveMediaURL) { MediaThumb(url: url, size: 64) }
                    VStack(alignment: .leading, spacing: 2) {
                        if let date = info.createdAt {
                            Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                        StatusLabel(.success, L("common.done")).font(.caption)
                    }
                }
            }
        }
    }

    // MARK: Provenance

    @ViewBuilder private var provenance: some View {
        if loadingChain {
            HStack { ProgressView().controlSize(.small); Text(L("promptInfo.loadingProvenance")).foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity).padding(.vertical, 30)
        } else if let chain, let current = chain.current {
            VStack(spacing: 0) {
                ForEach(chain.ancestors) { parent in
                    step(L("promptInfo.previousGeneration"), tint: .cyan) { lineageRow(parent, thumb: 48) }
                    arrow
                }
                step(L("promptInfo.thisGeneration"), tint: .green) { /* status:ok category: the steps of the prompt information */ lineageRow(current, thumb: 64, full: true) }
                ForEach(chain.upscales) { up in
                    arrow
                    step(L("promptInfo.upscaled"), tint: .teal) { lineageRow(up, thumb: 48) }
                }
                if let total = chain.totalCost {
                    Divider().padding(.vertical, 10)
                    HStack {
                        Text(L("promptInfo.totalCost")).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(LoggedCost.text(Self.dollars(total), bound: chain.totalBound)).fontWeight(.medium).monospacedDigit()
                    }
                    Text(L("promptInfo.loggedPrice")).font(.caption2).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if chain.totalBound == .atMost {
                        Text(LoggedCost.atMostNote).font(.caption2).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } else {
            ContentUnavailableView(L("promptInfo.noProvenance"), systemImage: "point.3.connected.trianglepath.dotted",
                                   description: Text(chainError ?? L("promptInfo.noProvenance.text")))
        }
    }

    private func lineageRow(_ item: ProvenanceNode, thumb: CGFloat, full: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let url = item.imageUrl.flatMap(session.api.resolveMediaURL) { MediaThumb(url: url, size: thumb) }
            VStack(alignment: .leading, spacing: 3) {
                if item.type != .upscale {
                    Text(item.prompt.flatMap { $0.isEmpty ? nil : $0 } ?? L("promptInfo.noPrompt")).lineLimit(full ? 4 : 2)
                }
                Text([item.model, item.provider.map { L("promptInfo.via", $0) }, full ? item.seed.map { L("promptInfo.seed.inline", $0) } : nil,
                      item.cost.map { LoggedCost.text(Self.dollars($0), bound: item.costBound) }].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if let date = item.createdAt {
                    Text(full ? date.formatted(date: .abbreviated, time: .shortened) : date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Pieces

    private func section<Accessory: View, Content: View>(_ title: String, @ViewBuilder accessory: () -> Accessory,
                                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                accessory().buttonStyle(.borderless).controlSize(.small)
            }
            content()
        }
    }

    private func box(_ text: String, dimmed: Bool = false) -> some View {
        Text(text)
            .foregroundStyle(dimmed ? .secondary : .primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
    }

    /// `id` names the copy button for scripts (`promptInfo.copy.<id>`): the same in every language.
    private func field(_ label: String, _ value: String, copy: String? = nil, id: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 118, alignment: .leading)
            Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            if let copy { copyButton(copy, id: id ?? label).buttonStyle(.borderless).controlSize(.small) }
        }
    }

    private func copyButton(_ text: String, id: String) -> some View {
        // action: canvasPanels.kopieraPromptNegativBeskrivningSeed
        Button(copied == id ? L("share.copied") : L("common.copy"), systemImage: copied == id ? "checkmark" : "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = id
            Task { try? await Task.sleep(for: .seconds(1.5)); if copied == id { copied = nil } }
        }
        .labelStyle(.iconOnly)
        .disabled(text.isEmpty)
        .help(L("common.copy"))
        .accessibilityIdentifier("promptInfo.copy.\(id)")
    }

    private func keywordList(_ words: [String]) -> some View {
        // A wrapping row of tags.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { ForEach(words, id: \.self) { tagView($0) } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 4, alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(words, id: \.self) { tagView($0) }
            }
        }
    }

    private func tagView(_ word: String) -> some View {
        Text(word).font(.caption).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(.quaternary, in: .capsule)
    }

    private func references(_ urls: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(Array(urls.enumerated()), id: \.offset) { i, path in
                if let url = session.api.resolveMediaURL(path) {
                    MediaThumb(url: url, size: 52).accessibilityLabel(L("promptInfo.reference.spoken", Localization.number(Double(i + 1))))
                }
            }
        }
    }

    private func step<Content: View>(_ title: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.caption2.weight(.bold)).tracking(1).foregroundStyle(tint)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tint.opacity(0.07), in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.4), lineWidth: 1))
    }

    private var arrow: some View {
        Image(systemName: "arrow.down").font(.caption).foregroundStyle(.tertiary).padding(.vertical, 4)
    }

    static func dollars(_ value: Double) -> String {
        CostEstimate.format(value, fractionDigits: value < 0.01 && value > 0 ? 4 : 2)
    }

    // MARK: Loading

    /// The stored size and description (free). Never starts an analysis.
    private func loadAnalysis() async {
        analysis = nil
        notInLibrary = false
        guard let url = node.url else { return }
        do {
            analysis = try await session.api.assetAnalysis(url: url)
        } catch APIError.server(status: 404, _, _) {
            notInLibrary = true
        } catch {}
    }

    private func loadChain() async {
        chain = nil
        chainError = nil
        guard let id = info.generationId else { return }
        loadingChain = true
        defer { loadingChain = false }
        do {
            chain = try await session.api.provenance(generationId: id)
        } catch is CancellationError {
        } catch {
            chainError = UserFacingError.message(for: error)
        }
    }

    /// The paid analysis, after the user confirmed it. The server runs it in the background,
    /// so the stored description is read again until it shows up.
    private func analyze() async {
        guard let url = node.url, !analyzing else { return }
        analyzing = true
        message = nil
        defer { analyzing = false }
        do {
            _ = try await session.api.assetAnalysis(url: url, startAnalysis: true)
            for _ in 0..<12 {
                try await Task.sleep(for: .seconds(3))
                let fresh = try await session.api.assetAnalysis(url: url)
                if fresh.hasDescription { analysis = fresh; return }
            }
            message = L("promptInfo.analysisPending")
        } catch is CancellationError {
        } catch {
            message = UserFacingError.message(for: error)
        }
    }
}

/// A small picture of a canvas image or video (a frame from a video), fitted in a square.
struct MediaThumb: View {
    let url: URL
    let size: CGFloat
    /// Fills the available width (at `size` high) instead of a `size` square.
    var wide = false
    @State private var image: CGImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: wide ? nil : size, height: size)
        .frame(maxWidth: wide ? .infinity : nil)
        .clipShape(.rect(cornerRadius: 6))
        .task(id: url) { image = await ImagePipeline.shared.image(for: url, maxPixel: size * max(scale, 1)) }
    }
}

extension PromptInfo.Tab {
    var title: String {
        switch self {
        case .details: L("promptInfo.tab.details")
        case .workflow: L("promptInfo.tab.workflow")
        case .provenance: L("promptInfo.tab.provenance")
        }
    }
}
