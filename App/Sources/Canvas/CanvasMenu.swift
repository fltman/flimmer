import AppKit
import SparkKit

/// A context-menu entry for the canvas. Actions receive the clicked world point.
///
/// `cost` marks an item that calls a paid service: it gets the same estimate the rest of the
/// app shows in a `CostBadge` ("≈ 0,42 kr", or "Kostar" when the price is unknown). Free
/// items leave it nil.
enum CanvasMenuItem {
    case action(String, image: String? = nil, enabled: Bool = true, cost: CostEstimate? = nil,
                destructive: Bool = false, run: @MainActor (CGPoint) -> Void)
    case submenu(String, image: String? = nil, cost: CostEstimate? = nil, children: [CanvasMenuItem])
    /// A section title above a group of items.
    case header(String)
    case separator
}

/// Builds an `NSMenu` whose items call back into Swift closures.
@MainActor
enum CanvasMenuBuilder {
    private final class Handler: NSObject {
        let run: @MainActor (CGPoint) -> Void
        let point: CGPoint
        init(run: @escaping @MainActor (CGPoint) -> Void, point: CGPoint) {
            self.run = run
            self.point = point
        }
        @objc func fire(_ sender: Any?) { run(point) }
    }

    static func menu(_ items: [CanvasMenuItem], at point: CGPoint) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in items {
            switch item {
            case .separator:
                // Never two in a row, and never first.
                if let last = menu.items.last, !last.isSeparatorItem { menu.addItem(.separator()) }
            case .header(let title):
                menu.addItem(.sectionHeader(title: title))
            case .action(let title, let image, let enabled, let cost, let destructive, let run):
                let handler = Handler(run: run, point: point)
                let mi = NSMenuItem(title: title, action: #selector(Handler.fire(_:)), keyEquivalent: "")
                mi.target = handler
                mi.representedObject = handler // keeps the handler alive with the item
                mi.isEnabled = enabled
                if let image { mi.image = symbol(image, destructive: destructive && enabled) }
                if destructive, enabled {
                    mi.attributedTitle = NSAttributedString(string: title, attributes: [
                        .foregroundColor: NSColor.systemRed, .font: NSFont.menuFont(ofSize: 0)]) // status:ok destructive menu item
                }
                mark(mi, cost: cost)
                menu.addItem(mi)
            case .submenu(let title, let image, let cost, let children):
                let mi = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                if let image { mi.image = symbol(image, destructive: false) }
                mi.submenu = Self.menu(children, at: point)
                mark(mi, cost: cost)
                menu.addItem(mi)
            }
        }
        if let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
        return menu
    }

    private static func symbol(_ name: String, destructive: Bool) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        guard destructive else { return image }
        return image?.withSymbolConfiguration(.init(paletteColors: [.systemRed])) // status:ok destructive menu item
    }

    /// The one way a paid menu item is marked: a trailing badge with the estimate.
    /// In US dollars, as the cost badge and the paid-action sheet show it.
    private static func mark(_ item: NSMenuItem, cost: CostEstimate?) {
        guard let cost, let badge = cost.menuBadge() else { return }
        item.badge = NSMenuItemBadge(string: badge)
        item.toolTip = L("canvas.menu.paid.help", cost.spokenLabel())
        item.setAccessibilityLabel("\(item.title), \(cost.spokenLabel())")
    }
}

// MARK: - New things on the board

extension CanvasModel {
    /// A world origin for a new node of `size`, centred on `point` or on the middle of the
    /// free canvas area, nudged so it never lands exactly on an existing node.
    private func origin(for size: CGSize, at point: CGPoint?) -> CGPoint {
        let centre = point ?? placementCenter
        var origin = point ?? CGPoint(x: centre.x - size.width / 2, y: centre.y - size.height / 2)
        while visibleNodes.contains(where: { abs($0.x - origin.x) < 1 && abs($0.y - origin.y) < 1 }) {
            origin.x += 24
            origin.y += 24
        }
        return origin
    }

    /// Adds `node` and selects it.
    private func place(_ node: CanvasNode) {
        add(node)
        selection = [node.id]
    }

    /// A yellow sticky note, at `point` (its top-left corner), or, when nobody said where (Ny
    /// lapp, and the agent API's note without a position), at the free spot nearest the middle
    /// of the view: it covers no node that is already there (`CanvasPlacement`). A frame is not
    /// in the way: a note may lie in one. One undo step; returns the note as added.
    @discardableResult
    func addStickyNote(at point: CGPoint? = nil, text: String = "") -> CanvasNode {
        let size = CGSize(width: 200, height: 150)
        var o = origin(for: size, at: point)
        if point == nil {
            o = CanvasPlacement.freeOrigin(for: size, preferred: o, occupied: visibleNodes.filter { $0.type != .group }.map(\.frame))
        }
        let node = CanvasNode(type: .stickyNote, x: o.x, y: o.y, width: 200, height: 150, data: ["text": .string(text), "color": "yellow"])
        place(node)
        return nodesByID[node.id] ?? node
    }

    func addTextLabel(at point: CGPoint? = nil) {
        let o = origin(for: CGSize(width: 240, height: 40), at: point)
        place(CanvasNode(type: .textLabel, x: o.x, y: o.y, width: 240, height: 40, data: ["text": .string(L("canvas.default.text"))]))
    }

    /// A frame (group) placed behind everything else, so it never covers what it surrounds.
    func addFrame(at point: CGPoint? = nil) {
        let o = origin(for: CGSize(width: 480, height: 320), at: point)
        let lowest = (allNodes.map(\.zIndex).min() ?? 0) - 1
        place(CanvasNode(type: .group, x: o.x, y: o.y, width: 480, height: 320,
                         zIndex: lowest == 0 ? -1 : lowest, data: ["label": .string(L("canvas.default.frame"))]))
    }
}

// MARK: - The canvas context menu

/// Everything in the canvas right-click menu, grouped: timeline, paid AI tools, library,
/// tools, arrange, and (apart, in red) delete.
@MainActor
struct CanvasContextMenu {
    let session: ProjectSession
    var define: (DefineEntityRequest) -> Void = { _ in }
    var showVersions: (CanvasNode) -> Void = { _ in }
    /// Prompt information and provenance for an image or video, in the inspector.
    var showInfo: (CanvasNode) -> Void = { _ in }
    /// Before/after view of an upscaled image.
    var compare: (CanvasNode) -> Void = { _ in }
    /// The item's history (generations, versions, edits), in the inspector.
    var showHistory: (CanvasNode) -> Void = { _ in }

    func items(for node: CanvasNode?, at point: CGPoint) -> [CanvasMenuItem] {
        let canvas = session.canvas
        let editable = session.canEdit
        let tools = ProductionToolsMenu.canvasItems(session: session, node: node, point: point, showVersions: showVersions)

        guard let node else {
            return [
                .header(L("common.add")),
                // action: canvasMenu.nyLappHar
                .action(L("canvas.menu.newNoteHere"), image: "note.text.badge.plus", enabled: editable) { canvas.addStickyNote(at: $0) },
                // action: canvasMenu.nyTextHar
                .action(L("canvas.menu.newTextHere"), image: "textformat", enabled: editable) { canvas.addTextLabel(at: $0) },
                // action: canvasMenu.nyRamHar
                .action(L("canvas.menu.newFrameHere"), image: "rectangle.dashed", enabled: editable) { canvas.addFrame(at: $0) },
                // action: canvasMenu.nyPortalHar
                .action(L("canvas.menu.newPortalHere"), image: "circle.circle", enabled: editable) { canvas.addWormhole(centredAt: $0) },
                .separator,
            ] + tools + [
                .separator,
                .submenu(L("canvas.arrangeAutomatically"), image: "wand.and.rays", children: layoutItems(enabled: editable)),
                // action: canvasMenu.markeraAlla
                .action(L("canvas.selectAll"), image: "checkmark.circle", enabled: !canvas.visibleNodes.isEmpty) { _ in
                    canvas.selection = Set(canvas.visibleNodes.map(\.id))
                },
                // action: canvasMenu.zoomaForAttVisaAllt
                .action(L("canvas.zoomToFit"), image: "arrow.up.left.and.arrow.down.right",
                        enabled: canvas.contentBounds != nil) { _ in canvas.zoomToFit() },
                // action: canvasMenu.zoomaTill100
                .action(L("canvas.menu.zoomTo", CanvasText.percent(100)), image: "1.magnifyingglass") { _ in canvas.resetZoom() },
            ] + (canvas.currentCanvasId == nil ? [] : [
                // action: canvasMenu.tillbakaTill
                .action(L("canvas.menu.backTo", canvas.canvasLabel(canvas.canvasStack.last?.canvasId)), image: "chevron.up") { _ in
                    canvas.navigateBack()
                },
            ])
        }

        let media = canvas.selectedImages
        let store = session.store
        var items: [CanvasMenuItem] = []
        if node.type == .wormhole, let target = node.targetCanvasId {
            // action: canvasMenu.gaInIPortalen
            items.append(.action(L("canvas.menu.enter", canvas.canvasLabel(target)), image: "arrow.down.right.circle") { _ in
                canvas.enterCanvas(target)
            })
            items.append(.separator)
        }
        if node.type == .audio {
            let audio = CanvasAudioPlayer.of(session)
            // action: canvasMenu.spelaPausaLjudnoden
            items.append(.action(audio.playingNodeId == node.id ? L("canvas.menu.pause") : L("canvas.menu.play"), image: audio.playingNodeId == node.id ? "pause" : "play") { _ in
                audio.toggle(node, session: session)
            })
            items.append(.separator)
        }
        if !media.isEmpty {
            items.append(.header(L("command.modeTimeline")))
            let scene = store.selectedSceneId.map(store.sceneName) ?? L("canvas.menu.newScene")
            // action: canvasMenu.skapaShotsAvMarkerade
            items.append(.action(L("canvas.menu.createShots", count: media.count, scene),
                                 image: "film.stack", enabled: editable) { _ in session.createShotsFromSelection() })
            let sceneShots = store.selectedSceneId.map(store.shots(in:)) ?? []
            if media.count == 1, !sceneShots.isEmpty {
                items.append(.submenu(L("canvas.menu.addAsTake"), image: "rectangle.stack.badge.plus",
                                      children: sceneShots.map { shot in
                                          // action: canvasMenu.laggTillSomTakeShot
                                          .action(shot.name, image: "rectangle.on.rectangle", enabled: editable) { _ in
                                              Task { await store.addTake(from: media[0], to: shot.id) }
                                          }
                                      }))
            }
            // Image tools are for pictures: never offered (and never paid for) on a video or 3D model.
            if media.count == 1, media[0].type == .image, let url = media[0].url, !ImagePipeline.isVideo(URL(fileURLWithPath: url)),
               !GLTFFile.isModel(url) {
                let source = media[0]
                let workspaceId = session.project.workspaceId
                // Every one asks first, with its price (`PaidActionConfirmation`). The menu badge
                // shows the same estimate once the workspace's prices are loaded.
                let book = PriceBookStore.of(workspaceId: workspaceId).book
                func cost(_ action: PaidAction) -> CostEstimate { action.price.estimate(book: book) ?? .unknown }
                let quick = WorkflowType.allCases.map { PaidAction.quickAction($0, modelId: session.prompt.imageModelID, workspaceId: workspaceId,
                                                                                modelProvider: session.prompt.imageModel?.provider) }
                items.append(.separator)
                items.append(.header(L("canvas.menu.aiTools")))
                items.append(.submenu(L("canvas.menu.quickActions"), image: "wand.and.stars", cost: quick.first.map(cost) ?? .unknown,
                                      children: zip(WorkflowType.allCases, quick).map { type, action in
                                          // action: canvasMenu.snabbatgarderTypBetalt
                                          .action(type.title, image: type.icon, enabled: editable, cost: cost(action)) { _ in
                                              session.paid.ask(action) { session.runWorkflow(type, on: source) }
                                          }
                                      }))
                let upscale = PaidAction.upscale(scale: 2, workspaceId: workspaceId)
                items.append(.submenu(L("canvas.menu.upscale"), image: "arrow.up.backward.and.arrow.down.forward.square", cost: cost(upscale),
                                      children: [2, 4].map { scale in
                                          // action: canvasMenu.uppskala24Betalt
                                          .action("\(scale)×", image: "\(scale).square", enabled: editable, cost: cost(upscale)) { _ in
                                              session.paid.ask(.upscale(scale: scale, workspaceId: workspaceId)) { session.upscale(source, scale: scale) }
                                          }
                                      }))
                // Free: the server (or the helper on this Mac) builds the point cloud itself and sends
                // nothing anywhere, so there is no cost badge and no price question (World3DCostTests).
                // action: canvasMenu.3dVarldAvBilden
                items.append(.action(L("canvas.menu.world3D"), image: "cube.transparent", enabled: editable) { _ in
                    session.generateWorld(from: source)
                })
            }
            if media.count == 1 {
                let item = media[0]
                items.append(.separator)
                // action: canvasMenu.promptinfo
                items.append(.action(L("canvas.menu.promptInfo"), image: "info.circle") { _ in showInfo(item) })
                if item.upscaleComparison != nil {
                    // action: canvasMenu.jamforUppskalning
                    items.append(.action(L("canvas.menu.compare"), image: "rectangle.split.2x1") { _ in compare(item) })
                }
                // A job running on this node: cancelled the same way as from the prompt bar's strip.
                if let upscale = session.generation.runningUpscale(of: item.id), session.generation.canCancel(upscale) {
                    let job = upscale.id
                    // action: canvasMenu.avbrytUppskalning
                    items.append(.action(L("canvas.menu.cancelUpscale"), image: "stop.circle") { _ in
                        Task { await session.generation.cancel(job) }
                    })
                }
                if session.world3dJob?.nodeId == item.id {
                    // action: canvasMenu.avbryt3dVarld
                    items.append(.action(L("canvas.menu.cancelWorld3D"), image: "stop.circle") { _ in session.cancelWorld() })
                }
                if item.type == .image, let url = item.url, !ImagePipeline.isVideo(URL(fileURLWithPath: url)), !GLTFFile.isModel(url) {
                    // action: canvasMenu.anvandSomProjektbild
                    items.append(.action(L("canvas.menu.projectImage"), image: "photo.on.rectangle", enabled: editable) { _ in
                        session.setProjectImage(item)
                    })
                }
            }
            if media.count == 1, let url = media[0].url, !GLTFFile.isModel(url) {
                let library = session.library
                items.append(.separator)
                items.append(.header(L("command.panelLibrary")))
                items.append(.submenu(L("canvas.menu.defineAs"), image: "person.crop.rectangle.badge.plus",
                                      children: LibraryEntity.Kind.allCases.map { kind in
                                          // action: canvasMenu.definieraSomRollfigurPlatsRekvisita
                                          .action("\(kind.title)…", image: kind.icon, enabled: editable) { _ in
                                              define(DefineEntityRequest(kind: kind, referenceURL: url, suggestedName: ""))
                                          }
                                      }))
                if !library.entities.isEmpty {
                    items.append(.submenu(L("canvas.menu.addAsReference"), image: "photo.badge.plus",
                                          children: LibraryEntity.Kind.allCases.flatMap { kind -> [CanvasMenuItem] in
                                              library.entities(of: kind).map { e in
                                                  // Says what it did (or that it was already there), and takes no
                                                  // second press while it is on its way.
                                                  // action: canvasMenu.laggTillSomReferensEntitet
                                                  .action(e.name, image: kind.icon, enabled: editable && !session.libraryEditor.isWorking(e.id)) { _ in
                                                      Task { await session.libraryEditor.addReference(url: url, to: e.id, undoManager: session.undo.production) }
                                                  }
                                              }
                                          }))
                }
            }
            items.append(.separator)
        }

        items.append(.header(L("commandGroup.tools")))
        // action: canvasMenu.historik
        items.append(.action(L("canvas.menu.history"), image: "clock.arrow.circlepath") { _ in showHistory(node) })
        items += tools
        items.append(.separator)

        let targets = canvas.selection.isEmpty ? [node.id] : canvas.selection
        let groups = canvas.selectedGroups
        items.append(.header(L("menu.arrange")))
        // action: canvasMenu.duplicera
        items.append(.action(L("canvas.duplicate"), image: "plus.square.on.square", enabled: editable) { _ in canvas.duplicate(targets) })
        if canvas.canGroupSelection, !(targets.count == 1 && node.type == .group) {
            // action: canvasMenu.gruppera
            items.append(.action(L("canvas.group"), image: "rectangle.dashed", enabled: editable) { _ in canvas.groupSelection() })
        }
        if !groups.isEmpty || node.groupId != nil {
            // action: canvasMenu.delaUppGruppTaUt
            items.append(.action(node.type == .group ? L("canvas.ungroup") : L("canvas.menu.leaveGroup"), image: "rectangle.dashed.badge.record",
                                 enabled: editable) { _ in canvas.ungroupSelection() })
        }
        if node.type == .group {
            // action: canvasMenu.fallIhopUt
            items.append(.action(node.isCollapsed ? L("canvas.menu.expand") : L("canvas.menu.collapse"), image: "rectangle.compress.vertical", enabled: editable) { _ in
                canvas.toggleCollapse(node.id)
            })
        }
        items.append(.submenu(L("canvas.menu.order"), image: "square.3.layers.3d", children: [
            // action: canvasMenu.ordningFyraVal
            .action(L("canvas.bringToFront"), image: "square.3.layers.3d.top.filled", enabled: editable) { _ in canvas.bringToFront(targets) },
            // action: canvasMenu.ordningFyraVal
            .action(L("canvas.bringForward"), image: "square.2.layers.3d.top.filled", enabled: editable) { _ in canvas.bringForward(targets) },
            // action: canvasMenu.ordningFyraVal
            .action(L("canvas.sendBackward"), image: "square.2.layers.3d.bottom.filled", enabled: editable) { _ in canvas.sendBackward(targets) },
            // action: canvasMenu.ordningFyraVal
            .action(L("canvas.sendToBack"), image: "square.3.layers.3d.bottom.filled", enabled: editable) { _ in canvas.sendToBack(targets) },
        ]))
        if targets.count >= 2 {
            items.append(.submenu(L("canvas.arrangeAutomatically"), image: "wand.and.rays", children: layoutItems(enabled: editable)))
        }
        // action: canvasMenu.lasLasUpp
        items.append(.action(node.locked ? L("canvas.unlock") : L("canvas.lock"), image: node.locked ? "lock.open" : "lock", enabled: editable) { _ in
            canvas.toggleLock(targets)
        })
        if node.type != .wormhole {
            // action: canvasMenu.portalAvMarkering
            items.append(.action(L("canvas.portalFromSelection"), image: "circle.circle.fill", enabled: editable && !node.locked) { _ in
                canvas.createWormhole(from: targets)
            })
        }
        let destinations: [CanvasModel.Crumb] = (canvas.currentCanvasId == nil ? [] : [CanvasModel.Crumb(canvasId: nil, label: L("canvas.root"))])
            + canvas.subCanvases.filter { $0.canvasId != canvas.currentCanvasId && $0.canvasId != node.targetCanvasId }
        if !destinations.isEmpty {
            items.append(.submenu(L("canvas.moveToCanvas"), image: "arrow.right.circle", children: destinations.map { dest in
                // action: canvasMenu.flyttaTillCanvas
                .action(dest.label, image: dest.canvasId == nil ? "rectangle.3.group" : "circle.circle", enabled: editable) { _ in
                    canvas.moveNodes(targets, toCanvas: dest.canvasId)
                }
            }))
        }
        // Apart from the rest and in red. No confirmation: ⌘Z brings the nodes back.
        items.append(.separator)
        // The same rule as ⌫ and Redigera › Radera (`CanvasModel.deletion`): a locked node never goes.
        let deletion = canvas.deletion(of: targets)
        let count = deletion.removesNothing ? targets.count : deletion.removable.count
        // action: canvasMenu.radera
        items.append(.action(L("canvas.menu.delete", count: count), image: "trash",
                             enabled: editable && canvas.canDelete(targets), destructive: true) { _ in canvas.deleteNodes(targets) })
        return items
    }

    private func layoutItems(enabled: Bool) -> [CanvasMenuItem] {
        let canvas = session.canvas
        return CanvasLayout.allCases.map { layout in
            // action: canvasMenu.ordnaAutomatisktTomYta, canvasMenu.ordnaAutomatisktMarkerade
            .action(layout.title, image: layout.icon, enabled: enabled && !canvas.layoutCandidates.isEmpty) { _ in
                canvas.applyLayout(layout)
            }
        }
    }
}
