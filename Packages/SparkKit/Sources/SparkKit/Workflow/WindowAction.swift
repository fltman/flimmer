import Foundation

/// What a person can do in a Flimmer window that is not a command of the registry: the context
/// menus, the inspectors, the panels and the sheets. One row per
/// control the agent could not reach when the list was written, and since then one per control
/// that list left out, with where it is (`place`, documentation
/// only: the file:line each view's `// action: <id>` line stood above when the views were linked),
/// whether it changes something that exists, and what the agent API has for it: the same three
/// ways as a command. Only data: it changes nothing in the app. AgentCoverageTests goes through it
/// with the registry; the operations still missing are counted in `knownGaps`, which only shrinks.
/// AgentCoverageSourceTests holds it to the views: every control names a row, every row is named.
public struct WindowAction: Hashable, Sendable, Identifiable {
    public let id: String
    public let place: String
    public let changesExisting: Bool
    public let agent: CommandSpec.Agent

    init(_ id: String, _ place: String, _ changesExisting: Bool, _ agent: CommandSpec.Agent) {
        self.id = id
        self.place = place
        self.changesExisting = changesExisting
        self.agent = agent
    }

    /// The operations still missing, each with the window actions it will close.
    public static var knownGaps: [String: Set<String>] {
        var gaps: [String: Set<String>] = [:]
        for action in all {
            if case .none(.pending(let op)) = action.agent { gaps[op, default: []].insert(action.id) }
        }
        return gaps
    }

    public static let all: [WindowAction] = [
        A("canvas.zoomknapparnaOchAnpassa", "CanvasChrome.swift:187, :214", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvas.verktygetMarkeraV", "CanvasChrome.swift:294, CanvasNSView.swift:845", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvas.verktygetPanoreraH", "CanvasChrome.swift:294, CanvasNSView.swift:847", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvas.pennanPFrihand", "CanvasChrome.swift:269, CanvasNSView.swift:543, :865, CanvasNavigation.swift:205", false, .none(.pointer)),  // i18n:ok: an id and its place, never shown
        A("canvas.pilRektangelEllipsLinjeA", "CanvasChrome.swift:269, CanvasNSView.swift:543, :865, CanvasNavigation.swift:205", false, .none(.pending(operation: "canvas.addShape"))),  // i18n:ok: an id and its place, never shown
        A("canvas.fargOchLinjebreddForRitverktygen", "CanvasChrome.swift:283, CanvasNavigation.swift:224, :241", false, .none(.pending(operation: "canvas.addShape"))),  // i18n:ok: an id and its place, never shown
        A("canvas.nyLappN", "CanvasChrome.swift:310, CanvasNSView.swift:879", false, .operation("canvas.addNote")),  // i18n:ok: an id and its place, never shown
        A("canvas.nyTextT", "CanvasChrome.swift:310, CanvasNSView.swift:881", false, .none(.pending(operation: "canvas.addText"))),  // i18n:ok: an id and its place, never shown
        A("canvas.nyRam", "CanvasChrome.swift:310", false, .none(.pending(operation: "canvas.addFrame"))),  // i18n:ok: an id and its place, never shown
        A("canvas.nyPortalW", "CanvasChrome.swift:310, CanvasNSView.swift:883", false, .none(.pending(operation: "canvas.addPortal"))),  // i18n:ok: an id and its place, never shown
        A("canvas.notisenKopieraOsparadText", "CanvasChrome.swift:339", false, .none(.pending(operation: "canvas.unsavedText"))),  // i18n:ok: an id and its place, never shown
        A("canvas.notisenStang", "CanvasChrome.swift:347", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvas.bakat", "CanvasNSView.swift:802", true, .none(.pending(operation: "canvas.order"))),  // i18n:ok: an id and its place, never shown
        A("canvas.framat", "CanvasNSView.swift:804", true, .none(.pending(operation: "canvas.order"))),  // i18n:ok: an id and its place, never shown
        A("canvas.kortkommandon", "CanvasNSView.swift:806", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvas.utUrDelcanvas", "CanvasNSView.swift:818", false, .none(.pending(operation: "canvas.enter"))),  // i18n:ok: an id and its place, never shown
        A("canvas.escAvmarkerar", "CanvasNSView.swift:822", false, .none(.pending(operation: "canvas.select"))),  // i18n:ok: an id and its place, never shown
        A("canvas.mellanslagOchDraPanorerar", "CanvasNSView.swift:538, :827", false, .none(.pointer)),  // i18n:ok: an id and its place, never shown
        A("canvas.raderarMarkerade", "CanvasNSView.swift:830", true, .operation("canvas.deleteNode")),  // i18n:ok: an id and its place, never shown
        A("canvas.returnRedigerarLappensText", "CanvasNSView.swift:834", true, .operation("canvas.updateNode")),  // i18n:ok: an id and its place, never shown
        A("canvas.returnOppnarBildVideoI", "CanvasNSView.swift:834", false, .none(.audience)),  // i18n:ok: an id and its place, never shown
        A("canvas.0OchFAnpassar", "CanvasNSView.swift:849, :877", false, .command),  // i18n:ok: an id and its place, never shown
        A("canvas.action", "CanvasNSView.swift:852, :855", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvas.gRutnat", "CanvasNSView.swift:873", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvas.mMinikarta", "CanvasNSView.swift:875", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvas.aMarkeraAlla", "CanvasNSView.swift:894", false, .none(.pending(operation: "canvas.select"))),  // i18n:ok: an id and its place, never shown
        A("canvas.dubbelklickRedigeraTextPaPlats", "CanvasNSView.swift:563, :746", true, .operation("canvas.updateNode")),  // i18n:ok: an id and its place, never shown
        A("canvas.draNoder", "CanvasNSView.swift:587", true, .operation("canvas.updateNode")),  // i18n:ok: an id and its place, never shown
        A("canvas.andraStorlekIHornet", "CanvasNSView.swift:529", true, .none(.pending(operation: "canvas.updateNode+fields"))),  // i18n:ok: an id and its place, never shown
        A("canvas.markeraMedKlickEllerRuta", "CanvasNSView.swift:579", false, .none(.pending(operation: "canvas.select"))),  // i18n:ok: an id and its place, never shown
        A("canvas.slappFilerFranFinderPa", "CanvasNSView.swift:788, CanvasView.swift:40", false, .none(.pending(operation: "uploads.*"))),  // i18n:ok: an id and its place, never shown
        A("canvas.slappEttBiblioteksobjektPaCanvasen", "CanvasAudio.swift:105, CanvasNSView.swift:781, CanvasView.swift:53", false, .none(.pending(operation: "canvas.placeLibraryItem"))),  // i18n:ok: an id and its place, never shown
        A("canvas.draCanvasbilderTillTidslinjen", "CanvasView.swift:43, ProjectScreen.swift:470", false, .none(.pending(operation: "shots.fromNodes"))),  // i18n:ok: an id and its place, never shown
        A("canvas.visaKommentarsnalarOchLosta", "CommentPinsOverlay.swift:492, :494", false, .none(.view)),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.nyLappHar", "CanvasMenu.swift:158", false, .operation("canvas.addNote")),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.nyTextHar", "CanvasMenu.swift:160", false, .none(.pending(operation: "canvas.addText"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.nyRamHar", "CanvasMenu.swift:162", false, .none(.pending(operation: "canvas.addFrame"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.nyPortalHar", "CanvasMenu.swift:164", false, .none(.pending(operation: "canvas.addPortal"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.ordnaAutomatisktTomYta", "CanvasMenu.swift:383", true, .none(.pending(operation: "canvas.layout"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.markeraAlla", "CanvasMenu.swift:170", false, .none(.pending(operation: "canvas.select"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.zoomaForAttVisaAllt", "CanvasMenu.swift:174", false, .command),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.zoomaTill100", "CanvasMenu.swift:177", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.tillbakaTill", "CanvasMenu.swift:180, CanvasNavigation.swift:22, :44", false, .none(.pending(operation: "canvas.enter"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.gaInIPortalen", "CanvasMenu.swift:191, CanvasNavigation.swift:33, :49", false, .none(.pending(operation: "canvas.enter"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.spelaPausaLjudnoden", "CanvasMenu.swift:199", false, .none(.audience)),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.skapaShotsAvMarkerade", "CanvasMenu.swift:208", false, .none(.pending(operation: "shots.fromNodes"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.laggTillSomTakeShot", "CanvasMenu.swift:215", false, .none(.pending(operation: "takes.add"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.snabbatgarderTypBetalt", "CanvasMenu.swift:236", false, .none(.pending(operation: "ai.quickAction"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.uppskala24Betalt", "CanvasMenu.swift:244", false, .none(.pending(operation: "ai.upscale"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.3dVarldAvBilden", "CanvasMenu.swift:249", false, .none(.pending(operation: "ai.world3D"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.promptinfo", "CanvasMenu.swift:257", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.jamforUppskalning", "CanvasMenu.swift:260", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.avbrytUppskalning", "CanvasMenu.swift:266", true, .none(.pending(operation: "jobs.cancel+fields"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.avbryt3dVarld", "CanvasMenu.swift:272, ProjectScreen.swift:371", true, .none(.pending(operation: "ai.world3D"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.anvandSomProjektbild", "CanvasMenu.swift:276", true, .none(.pending(operation: "project.setImage"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.definieraSomRollfigurPlatsRekvisita", "CanvasMenu.swift:288", false, .none(.pending(operation: "library.create"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.laggTillSomReferensEntitet", "CanvasMenu.swift:299", true, .none(.pending(operation: "library.addReference"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.historik", "CanvasMenu.swift:311", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.kommenteraHar", "ProductionToolsSupport.swift:84", false, .none(.pending(operation: "comments.add"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.versionerOppnaArket", "ProductionToolsSupport.swift:92", false, .none(.pending(operation: "assetVersions.list"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.kopplaLossFranPhotoshop", "ProductionToolsSupport.swift:96", true, .none(.pending(operation: "linkedEdit.unlink"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.redigeraIPhotoshop", "ProductionToolsSupport.swift:99", true, .none(.pending(operation: "linkedEdit.photoshop"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.redigeraIGlimmer", "ProductionToolsSupport.swift:111", true, .none(.pending(operation: "audio.applySiblingPlan+fields"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.slutaRedigeraIGlimmer", "ProductionToolsSupport.swift:116", true, .none(.pending(operation: "linkedEdit.unlink"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.skickaTillComfyuiStandardEller", "ProductionToolsSupport.swift:128, :134", false, .none(.pending(operation: "comfyui.send"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.duplicera", "CanvasMenu.swift:319", false, .none(.pending(operation: "canvas.duplicate"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.gruppera", "CanvasMenu.swift:322", true, .none(.pending(operation: "canvas.group"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.delaUppGruppTaUt", "CanvasMenu.swift:326", true, .none(.pending(operation: "canvas.ungroup"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.fallIhopUt", "CanvasMenu.swift:331", true, .none(.pending(operation: "canvas.updateNode+fields"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.ordningFyraVal", "CanvasMenu.swift:337, :339, :341, :343", true, .none(.pending(operation: "canvas.order"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.ordnaAutomatisktMarkerade", "CanvasMenu.swift:383, CanvasNavigation.swift:294", true, .none(.pending(operation: "canvas.layout"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.lasLasUpp", "CanvasMenu.swift:349", true, .none(.pending(operation: "canvas.updateNode+fields"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.portalAvMarkering", "CanvasMenu.swift:354", true, .none(.pending(operation: "canvas.portalFromNodes"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.flyttaTillCanvas", "CanvasMenu.swift:363, CanvasNavigation.swift:320, :324", true, .none(.pending(operation: "canvas.moveToCanvas"))),  // i18n:ok: an id and its place, never shown
        A("canvasMenu.radera", "CanvasMenu.swift:374", true, .operation("canvas.deleteNode")),  // i18n:ok: an id and its place, never shown
        A("timeline.klippmenynDelaVidSpelhuvudet", "TimelineScreen.swift:1323", true, .none(.pending(operation: "audio.split"))),  // i18n:ok: an id and its place, never shown
        A("timeline.klippmenynTystaBaraForhandslyssning", "TimelineScreen.swift:1326", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.klippmenynMixaOppnarMixern", "TimelineScreen.swift:1328", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("timeline.klippmenynRedigeraIJammer", "TimelineScreen.swift:1742, :1747", true, .operation("audio.applySiblingPlan")),  // i18n:ok: an id and its place, never shown
        A("timeline.klippmenynSlutaRedigeraIJammer", "TimelineScreen.swift:1747", true, .none(.pending(operation: "linkedEdit.unlink"))),  // i18n:ok: an id and its place, never shown
        A("timeline.takesValjAktivTake", "TimelineScreen.swift:1411", true, .none(.pending(operation: "takeGroups.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.fallIhopFallUtTakes", "TimelineScreen.swift:1423", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("timeline.delaUppTakes", "TimelineScreen.swift:1426", true, .none(.pending(operation: "takeGroups.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.samlaTakes", "TimelineScreen.swift:1430", true, .none(.pending(operation: "takeGroups.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.kopplaLossFranShot", "TimelineScreen.swift:1333", true, .operation("audio.move")),  // i18n:ok: an id and its place, never shown
        A("timeline.kopplaTillShotX", "TimelineScreen.swift:1337", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.flyttaTillSpar", "TimelineScreen.swift:1344", true, .operation("audio.move")),  // i18n:ok: an id and its place, never shown
        A("timeline.raderaLjudklipp", "TimelineScreen.swift:1352", true, .none(.pending(operation: "audio.delete"))),  // i18n:ok: an id and its place, never shown
        A("timeline.sparmenynBytNamn", "TimelineScreen.swift:743", true, .operation("tracks.update")),  // i18n:ok: an id and its place, never shown
        A("timeline.sparmenynFlyttaUpp", "TimelineScreen.swift:746", true, .operation("tracks.update")),  // i18n:ok: an id and its place, never shown
        A("timeline.sparmenynFlyttaNed", "TimelineScreen.swift:749", true, .operation("tracks.update")),  // i18n:ok: an id and its place, never shown
        A("timeline.sparmenynLaggTillSpar", "TimelineScreen.swift:753", false, .operation("tracks.add")),  // i18n:ok: an id and its place, never shown
        A("timeline.sparmenynTaBortSpar", "TimelineScreen.swift:757", true, .operation("tracks.delete")),  // i18n:ok: an id and its place, never shown
        A("timeline.taBortSparOchFlytta", "TimelineScreen.swift:307", true, .operation("tracks.delete")),  // i18n:ok: an id and its place, never shown
        A("timeline.klickPaTomtSparAvmarkera", "TimelineScreen.swift:553", false, .none(.pending(operation: "timeline.seek+fields"))),  // i18n:ok: an id and its place, never shown
        A("timeline.draILinjalenSpola", "TimelineScreen.swift:792", false, .none(.pending(operation: "timeline.seek+fields"))),  // i18n:ok: an id and its place, never shown
        A("timeline.shotmenynVisaDetaljer", "TimelineScreen.swift:1199", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("timeline.shotmenynDelaShotVidSpelhuvudet", "TimelineScreen.swift:1202", true, .none(.pending(operation: "shots.split"))),  // i18n:ok: an id and its place, never shown
        A("timeline.shotmenynLaggTillKlipp", "TimelineScreen.swift:1205", true, .none(.pending(operation: "clips.add"))),  // i18n:ok: an id and its place, never shown
        A("timeline.shotmenynTaBortKlipp", "TimelineScreen.swift:1212", true, .none(.pending(operation: "clips.delete"))),  // i18n:ok: an id and its place, never shown
        A("timeline.shotmenynDuplicera", "TimelineScreen.swift:1219", false, .none(.pending(operation: "shots.duplicate"))),  // i18n:ok: an id and its place, never shown
        A("timeline.shotmenynLappsynkLjudBetalt", "TimelineScreen.swift:1783", false, .none(.pending(operation: "ai.lipsync"))),  // i18n:ok: an id and its place, never shown
        A("timeline.shotmenynTalandePortrattLjudBetalt", "TimelineScreen.swift:1839", false, .none(.pending(operation: "ai.talkingPortrait"))),  // i18n:ok: an id and its place, never shown
        A("timeline.shotmenynRaderaShot", "TimelineScreen.swift:1225", true, .operation("shots.delete")),  // i18n:ok: an id and its place, never shown
        A("timeline.spelaPausaMellanslag", "TimelineScreen.swift:404", false, .none(.audience)),  // i18n:ok: an id and its place, never shown
        A("timeline.tillBorjan", "TimelineScreen.swift:413", false, .none(.pending(operation: "timeline.seek+fields"))),  // i18n:ok: an id and its place, never shown
        A("timeline.delaBKlippEllerShot", "TimelineScreen.swift:437", true, .none(.pending(operation: "audio.split"))),  // i18n:ok: an id and its place, never shown
        A("timeline.laggTillLjudFilvaljaren", "TimelineScreen.swift:318, :452", false, .operation("audio.applySiblingPlan")),  // i18n:ok: an id and its place, never shown
        A("timeline.slappLjudfilerPaSparen", "TimelineScreen.swift:217", false, .operation("audio.applySiblingPlan")),  // i18n:ok: an id and its place, never shown
        A("timeline.videoljudAvPaForhandslyssning", "TimelineScreen.swift:458", true, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("timeline.fastSnap", "TimelineScreen.swift:466", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("timeline.foljSpelhuvudet", "TimelineScreen.swift:472", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("timeline.zoomReglageOchScroll", "TimelineScreen.swift:479, :2804", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("timeline.knappenLaggTillSpar", "TimelineScreen.swift:593", false, .operation("tracks.add")),  // i18n:ok: an id and its place, never shown
        A("timeline.enBildruta", "TimelineScreen.swift:2826", false, .none(.pending(operation: "timeline.seek+fields"))),  // i18n:ok: an id and its place, never shown
        A("timeline.enSekund", "TimelineScreen.swift:2829", false, .none(.pending(operation: "timeline.seek+fields"))),  // i18n:ok: an id and its place, never shown
        A("timeline.homeEnd", "TimelineScreen.swift:2832", false, .none(.pending(operation: "timeline.seek+fields"))),  // i18n:ok: an id and its place, never shown
        A("timeline.raderarMarkeradeKlipp", "TimelineScreen.swift:2835", true, .none(.pending(operation: "audio.delete"))),  // i18n:ok: an id and its place, never shown
        A("timeline.escAvmarkerar", "TimelineScreen.swift:2839", false, .none(.pending(operation: "audio.select"))),  // i18n:ok: an id and its place, never shown
        A("timeline.foregaendeNastaTake", "TimelineScreen.swift:2843", true, .none(.pending(operation: "takeGroups.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.tFallIhopUtTakes", "TimelineScreen.swift:2848", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("timeline.klickLaggerTillIMarkeringen", "TimelineScreen.swift:1930", false, .none(.pending(operation: "audio.select"))),  // i18n:ok: an id and its place, never shown
        A("timeline.underDragStangerAvFastningen", "Shortcuts.swift:69", false, .none(.pointer)),  // i18n:ok: an id and its place, never shown
        A("timeline.takesValjarenRadioknapparKlar", "TimelineScreen.swift:1443, :1457", true, .none(.pending(operation: "takeGroups.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.voiceoverAtgarderPaTakesGor", "TimelineScreen.swift:1364, :2974", true, .none(.pending(operation: "takeGroups.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.renderaVideo", "TimelineRenderSheet.swift:152, TimelineScreen.swift:228", false, .none(.pending(operation: "timeline.render"))),  // i18n:ok: an id and its place, never shown
        A("timeline.renderingensKodekBithastighetLjudVideoljud", "TimelineRenderSheet.swift:103, :108, :117, :120, :123", false, .none(.pending(operation: "timeline.render"))),  // i18n:ok: an id and its place, never shown
        A("timeline.projektetsFormatBildfrekvensUpplosning", "TimelineRenderSheet.swift:95", true, .none(.pending(operation: "project.setFormat"))),  // i18n:ok: an id and its place, never shown
        A("timeline.sparaDenRenderadeFilen", "TimelineRenderSheet.swift:180", false, .none(.pending(operation: "timeline.render"))),  // i18n:ok: an id and its place, never shown
        A("timeline.exporteraFcpxmlEdlDavinciResolve", "TimelineScreen.swift:233", false, .none(.pending(operation: "timeline.export"))),  // i18n:ok: an id and its place, never shown
        A("timeline.exporteraFinalCutPaket", "TimelineScreen.swift:238", false, .none(.pending(operation: "timeline.export"))),  // i18n:ok: an id and its place, never shown
        A("timeline.berattelsensUndertexterSrtVtt", "TimelineScreen.swift:245, :248", false, .none(.pending(operation: "subtitles.get"))),  // i18n:ok: an id and its place, never shown
        A("timeline.klippetsUndertexterSrtVtt", "TranscriptSection.swift:94", false, .none(.pending(operation: "subtitles.get"))),  // i18n:ok: an id and its place, never shown
        A("timeline.avbrytPaketexporten", "PackageExportJob.swift:101", false, .none(.pending(operation: "jobs.cancel+fields"))),  // i18n:ok: an id and its place, never shown
        A("timeline.visaIFinder", "PackageExportJob.swift:111", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("timeline.draKlippITidOch", "TimelineScreen.swift:1306", true, .operation("audio.move")),  // i18n:ok: an id and its place, never shown
        A("timeline.klickMarkerarEttKlipp", "TimelineScreen.swift:1312", false, .none(.pending(operation: "audio.select"))),  // i18n:ok: an id and its place, never shown
        A("timeline.dubbelklickOppnarMixern", "TimelineScreen.swift:1310, :1362", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("timeline.trimhandtagen", "TimelineScreen.swift:1661", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.fadehandtagen", "TimelineScreen.swift:1628", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.mixernTystaLokalt", "TimelineAudioEditor.swift:52", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.mixernTystaForAlla", "TimelineAudioEditor.swift:57", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.mixernVolym", "TimelineAudioEditor.swift:65", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.mixernFadeInFadeUt", "TimelineAudioEditor.swift:76, :78, :146", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.mixernTrimStartTrimSlut", "TimelineAudioEditor.swift:86, :88, :163", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.mixernAterstallTrim", "TimelineAudioEditor.swift:90", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.mixernFoljerShot", "TimelineAudioEditor.swift:102", true, .none(.pending(operation: "audio.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.mixernJammerKnappen", "TimelineAudioEditor.swift:114", true, .operation("audio.applySiblingPlan")),  // i18n:ok: an id and its place, never shown
        A("timeline.mixernRadera", "TimelineAudioEditor.swift:122", true, .none(.pending(operation: "audio.delete"))),  // i18n:ok: an id and its place, never shown
        A("timeline.sokITranskriptet", "TranscriptSection.swift:104", false, .operation("audio.getTranscript")),  // i18n:ok: an id and its place, never shown
        A("timeline.rattaEttOrd", "TranscriptSection.swift:117, :124", true, .operation("audio.setTranscript")),  // i18n:ok: an id and its place, never shown
        A("timeline.bildsparetLangdhandtaget", "TimelineScreen.swift:1010", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("timeline.bildsparetGransenMellanKlippI", "TimelineScreen.swift:1135", true, .none(.pending(operation: "clips.setDurations"))),  // i18n:ok: an id and its place, never shown
        A("timeline.bildsparetDraSlip", "TimelineScreen.swift:1032, :1114", true, .none(.pending(operation: "clips.update"))),  // i18n:ok: an id and its place, never shown
        A("timeline.draShotOcksaTillEn", "TimelineScreen.swift:1035, :1072", true, .operation("shots.move")),  // i18n:ok: an id and its place, never shown
        A("timeline.klickPaShotSpolaOch", "TimelineScreen.swift:1043, :1050", false, .none(.pending(operation: "timeline.seek+fields"))),  // i18n:ok: an id and its place, never shown
        A("timeline.dubbelklickPaShotInspektoren", "TimelineScreen.swift:1041, :1052", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("timeline.draScen", "TimelineScreen.swift:819", true, .operation("scenes.reorder")),  // i18n:ok: an id and its place, never shown
        A("timeline.klickPaScenMarkeraOch", "TimelineScreen.swift:827, :834", false, .none(.pending(operation: "scenes.select"))),  // i18n:ok: an id and its place, never shown
        A("timeline.klickPaTomScenMarkera", "TimelineScreen.swift:863", false, .none(.pending(operation: "scenes.select"))),  // i18n:ok: an id and its place, never shown
        A("timeline.sparhuvudetDraIGreppet", "TimelineScreen.swift:621", true, .operation("tracks.update")),  // i18n:ok: an id and its place, never shown
        A("timeline.sparhuvudetNamnfaltet", "TimelineScreen.swift:634, :653", true, .operation("tracks.update")),  // i18n:ok: an id and its place, never shown
        A("timeline.sparhuvudetM", "TimelineScreen.swift:664, :723", true, .operation("tracks.update")),  // i18n:ok: an id and its place, never shown
        A("timeline.sparhuvudetSSoloLokalt", "TimelineScreen.swift:671, :723", true, .none(.pending(operation: "tracks.update+fields"))),  // i18n:ok: an id and its place, never shown
        A("timeline.sparhuvudetLas", "TimelineScreen.swift:677", true, .operation("tracks.update")),  // i18n:ok: an id and its place, never shown
        A("timeline.sparhuvudetVolym", "TimelineScreen.swift:690", true, .operation("tracks.update")),  // i18n:ok: an id and its place, never shown
        A("prompt.skrivaPromptOchSkicka", "PromptBar.swift:76", false, .operation("generate.queue")),  // i18n:ok: an id and its place, never shown
        A("prompt.skrivaEttUtkastUtanAtt", "PromptBar.swift:76, :118, :688", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.forslagPilarTabKlick", "PromptBar.swift:48, :91, :583", false, .operation("generate.queue")),  // i18n:ok: an id and its place, never shown
        A("prompt.lageBildVideo", "PromptBar.swift:277", false, .operation("generate.queue")),  // i18n:ok: an id and its place, never shown
        A("prompt.valjaModell", "PromptBar.swift:446, :457, :485, :498", false, .operation("generate.queue")),  // i18n:ok: an id and its place, never shown
        A("prompt.lasaModellkatalogenIdPrisLjudval", "PromptBar.swift:481", false, .none(.pending(operation: "models.list"))),  // i18n:ok: an id and its place, never shown
        A("prompt.formatOchUpplosning", "PromptBar.swift:336", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.antalBilder14", "PromptBar.swift:353", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.stil", "PromptBar.swift:368", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.projektetsStilreferensPaAv", "PromptBar.swift:59", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.videolangd", "PromptBar.swift:397", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.medLjud", "PromptBar.swift:406", false, .operation("generate.queue")),  // i18n:ok: an id and its place, never shown
        A("prompt.genereraBetalt", "PromptBar.swift:95, :315", false, .none(.paid(operation: "generate.queue"))),  // i18n:ok: an id and its place, never shown
        A("prompt.referensbilderOchStartbildMarkeradeCanvasbilder", "PromptBar.swift:55", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.placeringVarResultatetLandar", "PromptBarModel.swift:539", true, .none(.pending(operation: "generate.queue+fields"))),  // i18n:ok: an id and its place, never shown
        A("prompt.oppnaStangaFlerAlternativ", "PromptBar.swift:381, :424", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.fokusOchExpanderaFaltet", "PromptBar.swift:138", false, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.forsokAndaVidSaknadNyckel", "PromptBar.swift:201", true, .none(.pending(operation: "generate.queue+fields"))),  // i18n:ok: an id and its place, never shown
        A("prompt.laggInNyckelServer", "PromptBar.swift:207", false, .command),  // i18n:ok: an id and its place, never shown
        A("prompt.laggInNyckelnPaMacen", "PromptBar.swift:195", false, .none(.keys)),  // i18n:ok: an id and its place, never shown
        A("prompt.jobbremsanStangAvbrutetTaBort", "PromptBar.swift:680, :694, :707", true, .none(.pending(operation: "jobs.dismiss"))),  // i18n:ok: an id and its place, never shown
        A("prompt.avbrytaAnvandarensPagaendeGenerering", "PromptBar.swift:700", true, .none(.pending(operation: "jobs.cancel+fields"))),  // i18n:ok: an id and its place, never shown
        A("prompt.pausaAterupptaKon", "PromptBar.swift:749", true, .none(.pending(operation: "jobs.pauseQueue"))),  // i18n:ok: an id and its place, never shown
        A("prompt.negativPrompt", "PromptOptionsPopover.swift:67", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.valjaEllerAvmarkeraEgenStil", "PromptOptionsPopover.swift:111", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.sparaNyEgenStil", "PromptOptionsPopover.swift:150", false, .none(.pending(operation: "promptOptions.addStyle"))),  // i18n:ok: an id and its place, never shown
        A("prompt.taBortEgenStil", "PromptOptionsPopover.swift:134", true, .none(.pending(operation: "promptOptions.remove"))),  // i18n:ok: an id and its place, never shown
        A("prompt.kameraPaAv", "PromptOptionsPopover.swift:180", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.anvandaKameraforval", "PromptOptionsPopover.swift:194", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.taBortKameraforval", "PromptOptionsPopover.swift:203", true, .none(.pending(operation: "promptOptions.remove"))),  // i18n:ok: an id and its place, never shown
        A("prompt.sparaKameraforval", "PromptOptionsPopover.swift:267", false, .none(.pending(operation: "promptOptions.addCameraPreset"))),  // i18n:ok: an id and its place, never shown
        A("prompt.valjaKameratyp", "PromptOptionsPopover.swift:213, :289", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.laggaTillKameratyp", "PromptOptionsPopover.swift:213, :307", false, .none(.pending(operation: "promptOptions.addCameraType"))),  // i18n:ok: an id and its place, never shown
        A("prompt.taBortKameratyp", "PromptOptionsPopover.swift:213, :295", true, .none(.pending(operation: "promptOptions.remove"))),  // i18n:ok: an id and its place, never shown
        A("prompt.valjaObjektiv", "PromptOptionsPopover.swift:219, :289", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.laggaTillObjektiv", "PromptOptionsPopover.swift:219, :307", false, .none(.pending(operation: "promptOptions.addLens"))),  // i18n:ok: an id and its place, never shown
        A("prompt.taBortObjektiv", "PromptOptionsPopover.swift:219, :295", true, .none(.pending(operation: "promptOptions.remove"))),  // i18n:ok: an id and its place, never shown
        A("prompt.blandare", "PromptOptionsPopover.swift:229", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.brannvidd", "PromptOptionsPopover.swift:245", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.rorelseVideo", "PromptOptionsPopover.swift:327", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("prompt.aterstallRorelsenTill50", "PromptOptionsPopover.swift:343", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.valjaScenIScenmenyn", "ShotViews.swift:69", false, .none(.pending(operation: "scenes.select"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.nyScenIEnBerattelse", "ProjectBrowserView.swift:835", false, .none(.pending(operation: "scenes.create"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.nyBerattelseMedForstaScen", "ProjectBrowserView.swift:835", false, .none(.pending(operation: "stories.create"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.raderaValdScen", "ShotBoardView.swift:273, ShotViews.swift:90", true, .none(.pending(operation: "scenes.delete"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.raderaBerattelse", "ShotBoardView.swift:273, ShotViews.swift:103", true, .none(.pending(operation: "stories.delete"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.fallaIhopUtFilmremsan", "ShotViews.swift:169", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.klickPaScennamnValjerScen", "ShotViews.swift:277", false, .none(.pending(operation: "scenes.select"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.filmremsanKlickDubbelklickVisaDetaljer", "ShotViews.swift:380, :383, :386, :389", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.filmremsanDraShot", "ShotViews.swift:306, :308", true, .operation("shots.move")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.filmremsanSlappSistIScenen", "ShotViews.swift:329", true, .operation("shots.move")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.filmremsanStatus", "ShotViews.swift:393", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.filmremsanDuplicera", "ShotBoardView.swift:188, ShotViews.swift:402", false, .none(.pending(operation: "shots.duplicate"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.filmremsanLaggTillMarkeradBild", "ShotViews.swift:405", true, .none(.pending(operation: "takes.add"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.filmremsanRadera", "ShotBoardView.swift:208, ShotViews.swift:412", true, .operation("shots.delete")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.storyboardensScenrubrikRaderaScen", "ShotBoardView.swift:235, :273, ShotViews.swift:497", true, .none(.pending(operation: "scenes.delete"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.storyboardSkapaForstaScen", "ShotViews.swift:521", false, .none(.pending(operation: "scenes.create"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.storyboardAntalKolumner", "ShotViews.swift:537", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.storyboardkortKlickVisaDetaljer", "ShotViews.swift:619, :625, :629", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.storyboardkortStatus", "ShotViews.swift:633", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.storyboardkortDuplicera", "ShotBoardView.swift:188, ShotViews.swift:641", false, .none(.pending(operation: "shots.duplicate"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.storyboardkortRadera", "ShotBoardView.swift:208, ShotViews.swift:644", true, .operation("shots.delete")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanTabellEllerTavla", "ShotViews.swift:742", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanBaraValdScen", "ShotViews.swift:755", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanSorteraPaKolumn", "ShotViews.swift:916", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanMarkeraRader", "ShotViews.swift:854, :960, :993", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanOppnaDetalj", "ShotViews.swift:860, :958, :970, :995", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanDuplicera", "ShotBoardView.swift:188, ShotViews.swift:972", false, .none(.pending(operation: "shots.duplicate"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanStatusForFleraRader", "ShotViews.swift:978", true, .operation("batch.run")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanRadera", "ShotBoardView.swift:208, ShotViews.swift:986", true, .operation("shots.delete")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistansScenrubrikRaderaScen", "ShotBoardView.swift:235, :273, ShotViews.swift:842", true, .none(.pending(operation: "scenes.delete"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanNamn", "ShotViews.swift:1022", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanShottyp", "ShotViews.swift:1029", true, .none(.pending(operation: "shots.update+fields"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanStatus", "ShotViews.swift:1039", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanLangd", "ShotViews.swift:1057", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanBeskrivning", "ShotViews.swift:1071", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.shotlistanRepliker", "ShotViews.swift:1078", true, .none(.pending(operation: "shots.update+fields"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.tavlanDraKortTillEn", "ShotBoardView.swift:83, :136", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.tavlanKlickVisaDetaljer", "ShotBoardView.swift:140, :143", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.tavlanStatus", "ShotBoardView.swift:148", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.tavlanPrioritet", "ShotBoardView.swift:159", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotMenu.tavlanDuplicera", "ShotBoardView.swift:167, :188", false, .none(.pending(operation: "shots.duplicate"))),  // i18n:ok: an id and its place, never shown
        A("shotMenu.tavlanRadera", "ShotBoardView.swift:170, :208", true, .operation("shots.delete")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.namn", "ShotViews.swift:1216", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.status", "ShotViews.swift:1218", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.prioritet", "ShotViews.swift:1222", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.ansvarig", "ShotViews.swift:1228, :1407", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.lasaProjektetsMedlemmarForAnsvarig", "ShotViews.swift:1285", false, .none(.pending(operation: "members.list"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.deadlinePaAv", "ShotDueDateViews.swift:60", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.valjaDatum", "ShotDueDateViews.swift:50", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.shottyp", "ShotViews.swift:1231", true, .none(.pending(operation: "shots.update+fields"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.langd", "ShotViews.swift:1237", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.anpassaLangdenTillVideon", "ShotViews.swift:1239, :1386", true, .none(.pending(operation: "shots.fitToMedia"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.kamerarorelse", "ShotViews.swift:1244", true, .none(.pending(operation: "shots.update+fields"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.beskrivning", "ShotViews.swift:1249", true, .operation("shots.update")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.repliker", "ShotViews.swift:1254", true, .none(.pending(operation: "shots.update+fields"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.foregaendeNastaShot", "ShotViews.swift:1309, :1314", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.duplicera", "ShotViews.swift:1320", false, .none(.pending(operation: "shots.duplicate"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.stangaInspektorenKnappEsc", "ContextInspector.swift:93, :109", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.spelaValdTakeMedLjud", "ShotViews.swift:1360", false, .none(.audience)),  // i18n:ok: an id and its place, never shown
        A("shotInspector.genereraFranShotFyllerPromptraden", "ShotGenerateSection.swift:55", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.lasaEnShotsTakesOch", "ShotInspectorParts.swift:69, ShotViews.swift:1459", false, .none(.pending(operation: "shots.list+fields"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.valjaTake", "ShotViews.swift:1528, :1561", true, .none(.pending(operation: "takes.select"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.laggTillMarkeradCanvasbildSom", "ShotViews.swift:1471", true, .none(.pending(operation: "takes.add"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.slappaFilerFranFinderSom", "ShotViews.swift:1489", true, .none(.pending(operation: "uploads.*"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.anvandTakeSomReferensbild", "ShotViews.swift:1566", false, .none(.pending(operation: "takes.useOnCanvas"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.anvandTakeSomVideokalla", "ShotViews.swift:1569", false, .none(.pending(operation: "takes.useOnCanvas"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.kopieraTakensAdress", "ShotViews.swift:1572", false, .none(.pending(operation: "shots.list+fields"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.raderaTake", "ShotViews.swift:1579, :1586", true, .none(.pending(operation: "takes.delete"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.nyttKlipp", "ShotInspectorParts.swift:74", true, .none(.pending(operation: "clips.add"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.valjaKlippVarsTakesVisas", "ShotInspectorParts.swift:101", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.klipplangd", "ShotInspectorParts.swift:119", true, .none(.pending(operation: "clips.update"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.anpassaKlippTillVideon", "ShotInspectorParts.swift:133", true, .none(.pending(operation: "clips.update"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.raderaKlipp", "ShotInspectorParts.swift:144", true, .none(.pending(operation: "clips.delete"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.filmensTranskriptLasaRattaRadera", "ShotViews.swift:1264", true, .operation("assets.getTranscript")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.lasaKommentarstradarna", "CommentPinsOverlay.swift:496, ShotViews.swift:1696", false, .none(.pending(operation: "comments.list"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.skickaKommentar", "ShotViews.swift:1674, :1685", false, .none(.pending(operation: "comments.add"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.svaraPaKommentar", "ShotViews.swift:1703, :1712, :1753", false, .none(.pending(operation: "comments.add"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.markeraSomLost", "ShotViews.swift:1758", true, .none(.pending(operation: "comments.resolve"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.redigeraEgenKommentar", "ShotViews.swift:1765", true, .none(.pending(operation: "comments.edit"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.raderaEgenKommentar", "ShotViews.swift:1767", true, .none(.pending(operation: "comments.delete"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.visaLosta", "ShotViews.swift:1729", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.lasaPapperskorgen", "ProjectTrashSheet.swift:20, :101", false, .operation("trash.list")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.aterstallaBerattelseScenEllerShot", "ProjectTrashSheet.swift:78", true, .operation("stories.restore")),  // i18n:ok: an id and its place, never shown
        A("shotInspector.lasaOchStangaTogsBort", "StructureTrashNotice.swift:19", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("shotInspector.stangaNotisenOmEttOverhoppat", "StructureTrashNotice.swift:43", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.flikarnaDetaljerArbetsflodeHarkomst", "PromptInfoPanel.swift:63", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.lasaPromptNegativPromptStil", "PromptInfoPanel.swift:74", false, .none(.pending(operation: "canvas.getInfo"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.kopieraPromptNegativBeskrivningSeed", "PromptInfoPanel.swift:344", false, .none(.pending(operation: "canvas.getInfo"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.ateranvandPrompt", "PromptInfoPanel.swift:116", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.analyseraBildBetalt", "PromptInfoPanel.swift:179", false, .none(.pending(operation: "ai.analyzeImage"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.harkomstKedjaOchKostnad", "PromptInfoPanel.swift:77", false, .none(.pending(operation: "canvas.getInfo"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.stangaPanelen", "PromptInfoPanel.swift:56", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.lasaEttObjektsHistorik", "NodeHistoryPanel.swift:55", false, .none(.pending(operation: "canvas.history"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.aterstallaVersionTillstandEllerBild", "NodeHistoryPanel.swift:118", true, .none(.pending(operation: "canvas.restoreVersion"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.visaRelateradMarkeraCentreraGa", "CanvasJournalViews.swift:105, NodeHistoryPanel.swift:138", false, .none(.pending(operation: "canvas.select"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.stangaHistoriken", "NodeHistoryPanel.swift:39", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.oppnaUppskalningsjamforelsen", "Lightbox.swift:165", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.jamforelsensLage", "UpscaleCompareView.swift:106", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.opacitet", "UpscaleCompareView.swift:113", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.draDelaren", "UpscaleCompareView.swift:163", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.zoomaIJamforelsen", "UpscaleCompareView.swift:81, :121", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.stangaJamforelsen", "UpscaleCompareView.swift:79, :123", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.ljusladanForegaendeNasta", "Lightbox.swift:95, :97, :216", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.ljusladanInfoI", "Lightbox.swift:101, :171", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.ljusladanZooma", "Lightbox.swift:101, :179", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.ljusladanSparaOriginalet", "Lightbox.swift:182", false, .operation("media.get")),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.ljusladanStanga", "Lightbox.swift:49, :99, :188", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.ljusladanSpelaVideoMedLjud", "Lightbox.swift:123", false, .none(.audience)),  // i18n:ok: an id and its place, never shown
        A("canvasPanels.ljusladanVridaEn3dModell", "Lightbox.swift:117", false, .none(.pointer)),  // i18n:ok: an id and its place, never shown
        A("library.lasaEntiteterNamnBeskrivningReferenser", "LibraryViews.swift:83", false, .none(.pending(operation: "library.list"))),  // i18n:ok: an id and its place, never shown
        A("library.flikarnaRollfigurerPlatserRekvisita", "LibraryViews.swift:62", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("library.nyEntitet", "LibraryViews.swift:68, :225, :246", false, .none(.pending(operation: "library.create"))),  // i18n:ok: an id and its place, never shown
        A("library.redigeraNamnOchBeskrivning", "EntityDetailView.swift:45, LibraryViews.swift:90, :199, :286", true, .none(.pending(operation: "library.update"))),  // i18n:ok: an id and its place, never shown
        A("library.raderaEntitetGarInteAtt", "LibraryViews.swift:102", true, .none(.pending(operation: "library.delete"))),  // i18n:ok: an id and its place, never shown
        A("library.infogaNamnIPrompten", "LibraryViews.swift:92, :105", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("library.laggTillMarkeradBildSom", "EntityDetailView.swift:114, LibraryViews.swift:95", true, .none(.pending(operation: "library.addReference"))),  // i18n:ok: an id and its place, never shown
        A("library.draEntitetTillCanvasen", "LibraryViews.swift:107", false, .none(.pending(operation: "canvas.placeLibraryItem"))),  // i18n:ok: an id and its place, never shown
        A("library.visaDetaljOchGaTillbaka", "EntityDetailView.swift:34, LibraryViews.swift:88, :162, :193", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("library.taBortReferensbild", "EntityDetailView.swift:203, :217, LibraryViews.swift:199", true, .none(.pending(operation: "library.removeReference"))),  // i18n:ok: an id and its place, never shown
        A("library.nyttTillstand", "EntityDetailView.swift:137, :248, :268", true, .none(.pending(operation: "library.addState"))),  // i18n:ok: an id and its place, never shown
        A("library.redigeraTillstand", "EntityDetailView.swift:153, :268", true, .none(.pending(operation: "library.updateState"))),  // i18n:ok: an id and its place, never shown
        A("library.laggMarkeradBildTillEtt", "EntityDetailView.swift:156", true, .none(.pending(operation: "library.addReference"))),  // i18n:ok: an id and its place, never shown
        A("library.raderaTillstand", "EntityDetailView.swift:162", true, .none(.pending(operation: "library.deleteState"))),  // i18n:ok: an id and its place, never shown
        A("library.taBortTillstandetsReferensbild", "EntityDetailView.swift:203, :217", true, .none(.pending(operation: "library.removeReference"))),  // i18n:ok: an id and its place, never shown
        A("script.nyttManus", "ScreenplayScreen.swift:44, :118, :164", false, .none(.pending(operation: "scripts.create"))),  // i18n:ok: an id and its place, never shown
        A("script.bytNamnPaManus", "ScreenplayScreen.swift:52, :132", true, .none(.pending(operation: "scripts.update"))),  // i18n:ok: an id and its place, never shown
        A("script.knytManusTillBerattelse", "ScreenplayScreen.swift:135", true, .none(.pending(operation: "scripts.update"))),  // i18n:ok: an id and its place, never shown
        A("script.raderaManus", "ScreenplayScreen.swift:142", true, .none(.pending(operation: "scripts.delete"))),  // i18n:ok: an id and its place, never shown
        A("script.aterstallBerattelsenUrPapperskorgen", "ScreenplayScreen.swift:91, :101", true, .operation("stories.restore")),  // i18n:ok: an id and its place, never shown
        A("script.valjaVilketManusSomVisas", "ScreenplayScreen.swift:74", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("script.skrivaOchAndraTextInt", "ScreenplayEditor.swift:183, :494", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.godtaNamnforslag", "ScreenplayEditor.swift:276, :512, ScreenplayScreen.swift:427", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.bytaElementtypTab16", "ScreenplayEditor.swift:512, :547, :565, ScreenplayScreen.swift:284", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.sidbrytningarSkrivmaskinslageFokuslage", "ScreenplayScreen.swift:323, :325, :328, :356", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("script.linsernaRelationerOchForekomster", "ScreenplayScreen.swift:374, ScreenplayCastViews.swift:73", false, .command),  // i18n:ok: an id and its place, never shown
        A("script.tillbakaFranLinsTillManus", "ScreenplayCastViews.swift:85", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("script.oppnaKontinuitet", "ScreenplayScreen.swift:380", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("script.manusTillAnimatic", "ScreenplayScreen.swift:383", false, .none(.pending(operation: "pipeline.scriptToAnimatic"))),  // i18n:ok: an id and its place, never shown
        A("script.fetKursivUnderstrukenPaMarkeringen", "ScreenplayFormatting.swift:105", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.exporteraFountain", "ScreenplayScreen.swift:312", false, .operation("scripts.get")),  // i18n:ok: an id and its place, never shown
        A("script.exporteraFdx", "ScreenplayScreen.swift:312", false, .none(.pending(operation: "scripts.get+fields"))),  // i18n:ok: an id and its place, never shown
        A("script.exporteraPdf", "ScreenplayScreen.swift:312", false, .none(.pending(operation: "scripts.exportPdf"))),  // i18n:ok: an id and its place, never shown
        A("script.importeraFountainTxtFdx", "ScriptBreakdownPane.swift:91", true, .none(.pending(operation: "scripts.import"))),  // i18n:ok: an id and its place, never shown
        A("script.synkaScenrubrikerTillScenerMed", "SceneSyncSheet.swift:32, :72, ScreenplayScreen.swift:318", true, .none(.pending(operation: "scenes.syncFromScript"))),  // i18n:ok: an id and its place, never shown
        A("script.nyKommentarPaEttCiterat", "ScriptCommentsPanel.swift:72", false, .none(.pending(operation: "scriptComments.add"))),  // i18n:ok: an id and its place, never shown
        A("script.svaraITrad", "ScriptCommentsPanel.swift:121", false, .none(.pending(operation: "scriptComments.add"))),  // i18n:ok: an id and its place, never shown
        A("script.raderaKommentarEllerSvar", "ScriptCommentsPanel.swift:138", true, .none(.pending(operation: "scriptComments.delete"))),  // i18n:ok: an id and its place, never shown
        A("script.visaStalletITexten", "ScriptCommentsPanel.swift:93", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("script.sparaVersion", "ScriptVersionsPanel.swift:29", false, .none(.pending(operation: "scriptVersions.create"))),  // i18n:ok: an id and its place, never shown
        A("script.valjaJamforaOchVisaVersion", "ScriptVersionsPanel.swift:43, :67, :77", false, .none(.pending(operation: "scriptVersions.list"))),  // i18n:ok: an id and its place, never shown
        A("script.aterstallVersion", "ScriptVersionsPanel.swift:104, :119", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.nyGren", "ScriptBranchesPanel.swift:96", false, .none(.pending(operation: "branches.create"))),  // i18n:ok: an id and its place, never shown
        A("script.sparaTillAktivGren", "ScriptBranchesPanel.swift:106", true, .none(.pending(operation: "branches.update"))),  // i18n:ok: an id and its place, never shown
        A("script.skrivOverGrenMedNuvarande", "ScriptBranchesPanel.swift:158, :214", true, .none(.pending(operation: "branches.update"))),  // i18n:ok: an id and its place, never shown
        A("script.bytTillGren", "ScriptBranchesPanel.swift:150, :212", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.tillbakaTillHuvudmanus", "ScriptBranchesPanel.swift:152, :199", true, .none(.pending(operation: "branches.switch"))),  // i18n:ok: an id and its place, never shown
        A("script.slaIhopGren", "ScriptBranchesPanel.swift:154, :216", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.raderaGren", "ScriptBranchesPanel.swift:156, :219", true, .none(.pending(operation: "branches.delete"))),  // i18n:ok: an id and its place, never shown
        A("script.kopieraScenTillGomman", "ScriptBranchesPanel.swift:441", false, .none(.pending(operation: "stash.add"))),  // i18n:ok: an id and its place, never shown
        A("script.klippUtScenTillGomman", "ScriptBranchesPanel.swift:443", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.kopieraMarkeringTillGomman", "ScriptBranchesPanel.swift:452", false, .none(.pending(operation: "stash.add"))),  // i18n:ok: an id and its place, never shown
        A("script.klippUtMarkeringTillGomman", "ScriptBranchesPanel.swift:454", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.anteckningIGomman", "ScriptBranchesPanel.swift:375, :381", false, .none(.pending(operation: "stash.add"))),  // i18n:ok: an id and its place, never shown
        A("script.infogaGommepostVidMarkoren", "ScriptBranchesPanel.swift:398", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.infogaGommepostIScenEller", "ScriptBranchesPanel.swift:402, :405", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.kopieraGommepost", "ScriptBranchesPanel.swift:407", false, .none(.pending(operation: "stash.list"))),  // i18n:ok: an id and its place, never shown
        A("script.raderaGommepost", "ScriptBranchesPanel.swift:413", true, .none(.pending(operation: "stash.delete"))),  // i18n:ok: an id and its place, never shown
        A("script.nyRevisionFarg", "ScriptBranchesPanel.swift:560", false, .none(.pending(operation: "revisions.create"))),  // i18n:ok: an id and its place, never shown
        A("script.korKontinuitetskontrollBetaltSpararArenden", "ContinuityPane.swift:61", false, .none(.pending(operation: "continuity.check"))),  // i18n:ok: an id and its place, never shown
        A("script.losIgnoreraOppnaArendeIgen", "ContinuityPane.swift:104, :106, :110", true, .none(.pending(operation: "continuity.updateIssue"))),  // i18n:ok: an id and its place, never shown
        A("script.kopplaRollfigurPlatsEllerRekvisita", "ContinuityPane.swift:287", false, .none(.pending(operation: "continuity.link"))),  // i18n:ok: an id and its place, never shown
        A("script.valjaTillstand", "ContinuityPane.swift:304", true, .none(.pending(operation: "continuity.update"))),  // i18n:ok: an id and its place, never shown
        A("script.kostymSminkAnteckningRollfigur", "ContinuityPane.swift:318, :322, :326", true, .none(.pending(operation: "continuity.update"))),  // i18n:ok: an id and its place, never shown
        A("script.scenografiAnteckningPlats", "ContinuityPane.swift:352, :356", true, .none(.pending(operation: "continuity.update"))),  // i18n:ok: an id and its place, never shown
        A("script.antalRekvisitaStepper", "ContinuityPane.swift:377", true, .none(.pending(operation: "continuity.update"))),  // i18n:ok: an id and its place, never shown
        A("script.anteckningRekvisita", "ContinuityPane.swift:384", true, .none(.pending(operation: "continuity.update"))),  // i18n:ok: an id and its place, never shown
        A("script.taBortKoppling", "ContinuityPane.swift:399", true, .none(.pending(operation: "continuity.unlink"))),  // i18n:ok: an id and its place, never shown
        A("script.rollfigurensScener", "ContinuityPane.swift:337", false, .none(.pending(operation: "continuity.appearances"))),  // i18n:ok: an id and its place, never shown
        A("script.dramaturgensAttaAnalyser", "DramaturgPanel.swift:79, :136", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("script.analyseraBerattelseklockanBetaltSparas", "StoryClockPane.swift:34, :44", false, .none(.pending(operation: "storyClock.analyze"))),  // i18n:ok: an id and its place, never shown
        A("script.knytScenTillTakt", "StoryClockPane.swift:106", true, .none(.pending(operation: "storyClock.assign"))),  // i18n:ok: an id and its place, never shown
        A("script.relationstyperIGrafen", "ScreenplayCastViews.swift:199", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("script.doljRelationstyper", "ScreenplayCastViews.swift:210", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("script.skrivOmScenEllerMarkering", "ScriptRewritePanel.swift:116, :123, :133", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("script.ersattMarkeringenMedForslaget", "ScriptRewritePanel.swift:150", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.forhandsvisaOchErsattScen", "ScriptRewritePanel.swift:181", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.omskrivningschattenSkicka", "ScriptRewritePanel.swift:267", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("script.forhandsvisaChattensForslag", "ScriptRewritePanel.swift:304", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.kopieraForslag", "ScriptRewritePanel.swift:154, :188, :310", false, .none(.pending(operation: "clipboard.read"))),  // i18n:ok: an id and its place, never shown
        A("script.rensaOmskrivningschatten", "ScriptRewritePanel.swift:273", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("script.aiSkribentenSkickaBetaldVerktygsloop", "ScriptChatPanel.swift:205, :248, :253, :460, :462", true, .none(.pending(operation: "scriptChat.send"))),  // i18n:ok: an id and its place, never shown
        A("script.aiSkribentenGorDetLat", "ScriptChatPanel.swift:320, :325", true, .none(.pending(operation: "scriptChat.decide"))),  // i18n:ok: an id and its place, never shown
        A("script.aiSkribentenForhandsvisaManusforslag", "ScriptChatPanel.swift:282", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.aiSkribentenRensaHistoriken", "ScriptChatPanel.swift:65, :94", true, .none(.pending(operation: "scriptChat.clear"))),  // i18n:ok: an id and its place, never shown
        A("script.aiSkribentenBifogaFilText", "ScriptChatPanel.swift:231, :373", false, .none(.pending(operation: "scriptChat.attach"))),  // i18n:ok: an id and its place, never shown
        A("script.aiSkribentenTaBortBilaga", "ScriptChatPanel.swift:357", true, .none(.pending(operation: "scriptChat.detach"))),  // i18n:ok: an id and its place, never shown
        A("script.tillampaForslagSammaBladFor", "ScreenplayTools.swift:184, :205", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.gaTillScen", "ScriptStructurePanel.swift:130, :144", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("script.flyttaScenUppNedEller", "ScriptStructurePanel.swift:32, :133, :136", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.valjaStrukturmall", "ScriptStructurePanel.swift:70", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("script.laggInMallenIManuset", "ScriptStructurePanel.swift:84", true, .none(.pending(operation: "scripts.write"))),  // i18n:ok: an id and its place, never shown
        A("script.nyEgenMall", "ScriptStructurePanel.swift:93, :192, :194, :202, :211", false, .none(.pending(operation: "structureTemplates.add"))),  // i18n:ok: an id and its place, never shown
        A("script.raderaEgenMall", "ScriptStructurePanel.swift:96", true, .none(.pending(operation: "structureTemplates.remove"))),  // i18n:ok: an id and its place, never shown
        A("script.nyUppdelningBetaldSparas", "ScriptBreakdownPane.swift:80", false, .none(.pending(operation: "breakdown.generate"))),  // i18n:ok: an id and its place, never shown
        A("script.tillampaUppdelning", "ScriptBreakdownPane.swift:50, :185, :206, :225, :233", true, .none(.pending(operation: "breakdown.apply"))),  // i18n:ok: an id and its place, never shown
        A("script.redigeraUppdelning", "ScriptBreakdownPane.swift:272, :277, :285, :292, :461, :504", true, .none(.pending(operation: "breakdown.update"))),  // i18n:ok: an id and its place, never shown
        A("script.glomUppdelning", "ScriptBreakdownPane.swift:105", true, .none(.pending(operation: "breakdown.forget"))),  // i18n:ok: an id and its place, never shown
        A("script.grafensOchMatrisensFilter", "ScreenplayCastViews.swift:185, :187, :191, :534", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("script.ordnaOmGrafenDraEn", "ScreenplayCastViews.swift:216, :314", false, .none(.pointer)),  // i18n:ok: an id and its place, never shown
        A("script.oppnaScenEllerEntitetFran", "ScreenplayCastViews.swift:323, :363, :431, :568, :609, :625", false, .none(.pending(operation: "inspector.show"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotSkickaFraga", "CopilotPanel.swift:103, :153", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotRensaHistoriken", "CopilotPanel.swift:39", true, .none(.pending(operation: "copilot.clear"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotLatBliAvfardaForslag", "CopilotPanel.swift:442, :677", true, .none(.pending(operation: "copilot.dismiss"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotGorDetSkapaScen", "CopilotPanel.swift:644, :672", false, .none(.pending(operation: "scenes.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotGorDetSkapaShot", "CopilotPanel.swift:644, :672", false, .none(.pending(operation: "shots.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotGorDetLapp", "CopilotPanel.swift:644, :672", false, .operation("canvas.addNote")),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotGorDetBytVy", "CopilotPanel.swift:644, :672", false, .operation("mode.set")),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotGorDetOppnaPanel", "CopilotPanel.swift:644, :672", false, .command),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotGorDetBildVideo", "CopilotPanel.swift:644, :672", false, .none(.paid(operation: "generate.queue"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotGorDetExtraheraPalett", "CopilotPanel.swift:644, :672", false, .none(.pending(operation: "palettes.extract"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotKorIJammerEller", "CopilotPanel.swift:433", true, .none(.pending(operation: "audio.applySiblingPlan+fields"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotAvbrytSyskonrundturen", "CopilotPanel.swift:305", false, .none(.pending(operation: "siblings.cancel"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotStartaJammerEllerGlimmer", "CopilotPanel.swift:327", false, .none(.pending(operation: "siblings.launch"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotAnvandOmslagetSomProjektbild", "CopilotPanel.swift:450", true, .none(.pending(operation: "project.setImage"))),  // i18n:ok: an id and its place, never shown
        A("sheets.copilotTillatInteNuFor", "CopilotPanel.swift:485, :489", true, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.teamchattSkickaMeddelandeMed", "TeamChatPanel.swift:90, :118, :132", false, .none(.pending(operation: "chat.send"))),  // i18n:ok: an id and its place, never shown
        A("sheets.teamchattSkickaSomLarm", "TeamChatPanel.swift:109", false, .none(.pending(operation: "chat.send"))),  // i18n:ok: an id and its place, never shown
        A("sheets.teamchattVisaAldre", "TeamChatPanel.swift:51", false, .none(.pending(operation: "chat.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.exporteraStoryboardPdf", "TeamChatPanel.swift:210, :212, :214, :218, :231", false, .none(.pending(operation: "storyboard.exportPdf"))),  // i18n:ok: an id and its place, never shown
        A("sheets.visaPdfEnIFinder", "TeamChatPanel.swift:224", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.referenstavlanNyAnteckningEllerLank", "TeamChatPanel.swift:339", false, .none(.pending(operation: "references.add"))),  // i18n:ok: an id and its place, never shown
        A("sheets.referenstavlanMarkeradeBilder", "TeamChatPanel.swift:341", false, .none(.pending(operation: "references.add"))),  // i18n:ok: an id and its place, never shown
        A("sheets.referenstavlanRedigera", "TeamChatPanel.swift:309, :412, :416", true, .none(.pending(operation: "references.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.referenstavlanTaBort", "TeamChatPanel.swift:315", true, .none(.pending(operation: "references.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.referenstavlanOrdnaOm", "TeamChatPanel.swift:321", true, .none(.pending(operation: "references.reorder"))),  // i18n:ok: an id and its place, never shown
        A("sheets.referenstavlanLasaOchOppnaEn", "TeamChatPanel.swift:280, :292", false, .none(.pending(operation: "references.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.redigeraEgenKommentar", "CommentEditing.swift:33, :65", true, .none(.pending(operation: "comments.edit"))),  // i18n:ok: an id and its place, never shown
        A("sheets.sparaSnapshot", "HistorySheet.swift:39", false, .none(.pending(operation: "snapshots.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.intervallForAutomatiskSnapshot", "HistorySheet.swift:42", true, .none(.pending(operation: "snapshots.setInterval"))),  // i18n:ok: an id and its place, never shown
        A("sheets.aterstallSnapshot", "HistorySheet.swift:62, :80", true, .none(.pending(operation: "snapshots.restore"))),  // i18n:ok: an id and its place, never shown
        A("sheets.raderaSnapshot", "HistorySheet.swift:64", true, .none(.pending(operation: "snapshots.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.sparaCanvasversion", "HistorySheet.swift:154", false, .none(.pending(operation: "canvasVersions.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.aterstallCanvasversion", "HistorySheet.swift:172, :187", true, .none(.pending(operation: "canvasVersions.restore"))),  // i18n:ok: an id and its place, never shown
        A("sheets.raderaCanvasversion", "HistorySheet.swift:174", true, .none(.pending(operation: "canvasVersions.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.nyMoodboardAvMarkeradeBilder", "LookDevSheet.swift:60", false, .none(.pending(operation: "moodboards.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.moodboardFranManus", "LookDevSheet.swift:64, :553, :575", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("sheets.taBortBildFranMoodboard", "LookDevSheet.swift:108", true, .none(.pending(operation: "moodboards.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.laggTillMarkeradeBilder", "LookDevSheet.swift:113", true, .none(.pending(operation: "moodboards.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.sparaBeskrivning", "LookDevSheet.swift:124", true, .none(.pending(operation: "moodboards.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.analyseraMoodboard", "LookDevSheet.swift:128", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("sheets.gorStilreferensGratis", "LookDevSheet.swift:138", false, .none(.pending(operation: "styleReferences.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.tillPromptfaltet", "LookDevSheet.swift:153", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.raderaMoodboard", "LookDevSheet.swift:168", true, .none(.pending(operation: "moodboards.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.stilreferensAktivAv", "LookDevSheet.swift:286", true, .none(.pending(operation: "styleReferences.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.sparaPromptfragment", "LookDevSheet.swift:299", true, .none(.pending(operation: "styleReferences.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.raderaStilreferens", "LookDevSheet.swift:290", true, .none(.pending(operation: "styleReferences.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.sparaEgenPalett", "LookDevSheet.swift:364, :368, :374, :380, :385", false, .none(.pending(operation: "palettes.save"))),  // i18n:ok: an id and its place, never shown
        A("sheets.extraheraPalettUrBild", "LookDevSheet.swift:406, :412", false, .none(.pending(operation: "palettes.extract"))),  // i18n:ok: an id and its place, never shown
        A("sheets.sparaExtraheradPalett", "LookDevSheet.swift:417", false, .none(.pending(operation: "palettes.save"))),  // i18n:ok: an id and its place, never shown
        A("sheets.foreslaPaletterEfterStamning", "LookDevSheet.swift:432", false, .none(.pending(operation: "palettes.suggest"))),  // i18n:ok: an id and its place, never shown
        A("sheets.sparaForeslagenPalett", "LookDevSheet.swift:442", false, .none(.pending(operation: "palettes.save"))),  // i18n:ok: an id and its place, never shown
        A("sheets.raderaPalett", "LookDevSheet.swift:455", true, .none(.pending(operation: "palettes.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.kopieraHex", "LookDevSheet.swift:519", false, .none(.pending(operation: "palettes.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.sokTillgangarTextTypDatum", "SearchSheet.swift:56, :64, :69, :72, :86, :105", false, .none(.pending(operation: "assets.search"))),  // i18n:ok: an id and its place, never shown
        A("sheets.sokIDetSomSags", "SearchSheet.swift:210", false, .none(.pending(operation: "transcripts.search"))),  // i18n:ok: an id and its place, never shown
        A("sheets.hoppaTillStalletITidslinjen", "SearchSheet.swift:213", false, .none(.pending(operation: "timeline.seek+fields"))),  // i18n:ok: an id and its place, never shown
        A("sheets.taggaMarkerade", "SearchSheet.swift:129, :134", true, .none(.pending(operation: "assets.tag"))),  // i18n:ok: an id and its place, never shown
        A("sheets.taBortTagg", "SearchSheet.swift:184", true, .none(.pending(operation: "assets.untag"))),  // i18n:ok: an id and its place, never shown
        A("sheets.laggTillgangenPaCanvasen", "SearchSheet.swift:143, :193", false, .none(.pending(operation: "canvas.addMedia"))),  // i18n:ok: an id and its place, never shown
        A("sheets.notiserMarkeraAllaLasta", "SearchSheet.swift:338", true, .none(.pending(operation: "notifications.markRead"))),  // i18n:ok: an id and its place, never shown
        A("sheets.notiserMarkeraEnLast", "SearchSheet.swift:357", true, .none(.pending(operation: "notifications.markRead"))),  // i18n:ok: an id and its place, never shown
        A("sheets.nyNalkommentar", "CommentPinsOverlay.swift:260, :342, :354, ProductionToolsSupport.swift:84", false, .none(.pending(operation: "comments.add"))),  // i18n:ok: an id and its place, never shown
        A("sheets.svara", "CommentPinsOverlay.swift:407, :415", false, .none(.pending(operation: "comments.add"))),  // i18n:ok: an id and its place, never shown
        A("sheets.losEllerOppnaIgen", "CommentPinsOverlay.swift:463", true, .none(.pending(operation: "comments.resolve"))),  // i18n:ok: an id and its place, never shown
        A("sheets.redigera", "CommentPinsOverlay.swift:471", true, .none(.pending(operation: "comments.edit"))),  // i18n:ok: an id and its place, never shown
        A("sheets.raderaTradEllerSvar", "CommentPinsOverlay.swift:438, :473", true, .none(.pending(operation: "comments.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.oppnaEttKlusterAvNalar", "CommentPinsOverlay.swift:250", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.comfyuiUppdateraStatusOchArbetsfloden", "ComfyUIPanel.swift:270", false, .none(.pending(operation: "comfyui.status"))),  // i18n:ok: an id and its place, never shown
        A("sheets.comfyuiAnslut", "ComfyUIPanel.swift:285", true, .none(.pending(operation: "comfyui.connect"))),  // i18n:ok: an id and its place, never shown
        A("sheets.comfyuiKopplaFran", "ComfyUIPanel.swift:280", true, .none(.pending(operation: "comfyui.disconnect"))),  // i18n:ok: an id and its place, never shown
        A("sheets.comfyuiSkickaMarkeradBild", "ComfyUIPanel.swift:294, :299", false, .none(.pending(operation: "comfyui.send"))),  // i18n:ok: an id and its place, never shown
        A("sheets.comfyuiKoaUtanBild", "ComfyUIPanel.swift:328", false, .none(.pending(operation: "comfyui.queue"))),  // i18n:ok: an id and its place, never shown
        A("sheets.comfyuiNyttEllerRedigeratArbetsflode", "ComfyUIPanel.swift:326, :338, :446", true, .none(.pending(operation: "comfyui.saveWorkflow"))),  // i18n:ok: an id and its place, never shown
        A("sheets.comfyuiRaderaArbetsflode", "ComfyUIPanel.swift:331", true, .none(.pending(operation: "comfyui.deleteWorkflow"))),  // i18n:ok: an id and its place, never shown
        A("sheets.comfyuiImporteraResultat", "ComfyUIPanel.swift:394", false, .none(.pending(operation: "comfyui.import"))),  // i18n:ok: an id and its place, never shown
        A("sheets.comfyuiTaBortJobbUr", "ComfyUIPanel.swift:397, :405", true, .none(.pending(operation: "comfyui.removeJob"))),  // i18n:ok: an id and its place, never shown
        A("sheets.nyExportforinstallning", "ExportPresetsSheet.swift:63, :152, :166, :175, :187, :189, :192, :197, :207, :211, :213, :222", false, .none(.pending(operation: "exportPresets.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.redigeraForinstallning", "ExportPresetsSheet.swift:137, :152, :166, :175, :187, :189, :192, :197, :207, :211, :213, :222", true, .none(.pending(operation: "exportPresets.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.dupliceraForinstallning", "ExportPresetsSheet.swift:140", false, .none(.pending(operation: "exportPresets.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.raderaForinstallning", "ExportPresetsSheet.swift:135", true, .none(.pending(operation: "exportPresets.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.exporteraScener", "ExportPresetsSheet.swift:278, :280, :285, :297", false, .none(.pending(operation: "exportPresets.run"))),  // i18n:ok: an id and its place, never shown
        A("sheets.sparaAllaEllerEnFil", "ExportPresetsSheet.swift:307, :327", false, .none(.pending(operation: "assets.saveToFolder"))),  // i18n:ok: an id and its place, never shown
        A("sheets.prompthistorikSokFiltreraVisaFler", "PromptHistorySheet.swift:83, :86, :108, :115, :123, :130, :136", false, .none(.pending(operation: "promptHistory.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.prompthistorikBetyg", "ProductionToolsSupport.swift:170, PromptHistorySheet.swift:166", true, .none(.pending(operation: "promptHistory.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.prompthistorikFavorit", "PromptHistorySheet.swift:168", true, .none(.pending(operation: "promptHistory.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.prompthistorikAteranvand", "PromptHistorySheet.swift:178, :191", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.prompthistorikRadera", "PromptHistorySheet.swift:181", true, .none(.pending(operation: "promptHistory.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.prompthistorikRensaAlltSomInte", "PromptHistorySheet.swift:140", true, .none(.pending(operation: "promptHistory.clear"))),  // i18n:ok: an id and its place, never shown
        A("sheets.prompthistorikKopieraPrompt", "PromptHistorySheet.swift:193", false, .none(.pending(operation: "promptHistory.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.mallarAnvandMall", "PromptHistorySheet.swift:212", true, .none(.pending(operation: "templates.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.panelenSokSorteraUppdateraFler", "PromptHistoryPanel.swift:33, :37, :42, :55, :83", false, .none(.pending(operation: "promptHistory.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.panelenFavorit", "PromptHistoryPanel.swift:112", true, .none(.pending(operation: "promptHistory.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.panelenAteranvand", "PromptHistoryPanel.swift:119, :128, :132", true, .none(.pending(operation: "prompt.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.panelenKopieraPrompt", "PromptHistoryPanel.swift:134", false, .none(.pending(operation: "promptHistory.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.panelenAnvandMall", "PromptHistoryPanel.swift:145", true, .none(.pending(operation: "templates.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.panelenKopieraMall", "PromptHistoryPanel.swift:154", false, .none(.pending(operation: "templates.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.panelenHantera", "PromptHistoryPanel.swift:57", false, .command),  // i18n:ok: an id and its place, never shown
        A("sheets.rekognoseringNyRapport", "ScoutsSheet.swift:76, :186", false, .none(.pending(operation: "scouts.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.rekognoseringSparaFalt", "ScoutsSheet.swift:123, :127, :133, :148, :167, :169", true, .none(.pending(operation: "scouts.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.rekognoseringSkickaIn", "ScoutsSheet.swift:110", true, .none(.pending(operation: "scouts.setStatus"))),  // i18n:ok: an id and its place, never shown
        A("sheets.rekognoseringGodkann", "ScoutsSheet.swift:115", true, .none(.pending(operation: "scouts.setStatus"))),  // i18n:ok: an id and its place, never shown
        A("sheets.rekognoseringAvvisa", "ScoutsSheet.swift:113", true, .none(.pending(operation: "scouts.setStatus"))),  // i18n:ok: an id and its place, never shown
        A("sheets.rekognoseringLaggTillMarkeradeFoton", "ScoutsSheet.swift:219", true, .none(.pending(operation: "scouts.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.rekognoseringTaBortFoto", "ScoutsSheet.swift:211", true, .none(.pending(operation: "scouts.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.rekognoseringRaderaRapport", "ScoutsSheet.swift:163", true, .none(.pending(operation: "scouts.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.tidrapportVisaOchUppdatera", "TimeTrackingSheet.swift:74", false, .none(.pending(operation: "time.summary"))),  // i18n:ok: an id and its place, never shown
        A("sheets.ejAterlamnadeHamtaIn", "UnreturnedEdits.swift:263, :273", true, .none(.pending(operation: "unreturned.fetch"))),  // i18n:ok: an id and its place, never shown
        A("sheets.ejAterlamnadeSparaSom", "UnreturnedEdits.swift:281", false, .none(.pending(operation: "unreturned.saveAs"))),  // i18n:ok: an id and its place, never shown
        A("sheets.ejAterlamnadeVisaIFinder", "UnreturnedEdits.swift:287", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.ejAterlamnadeSlang", "UnreturnedEdits.swift:251, :293", true, .none(.pending(operation: "unreturned.discard"))),  // i18n:ok: an id and its place, never shown
        A("sheets.ejAterlamnadeVisaAlla", "UnreturnedEdits.swift:331", false, .command),  // i18n:ok: an id and its place, never shown
        A("sheets.ejAterlamnadeDoljNotisen", "UnreturnedEdits.swift:342", true, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.versionerSparaAktuellBildSom", "AssetVersionsSheet.swift:54", false, .none(.pending(operation: "assetVersions.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.versionerAterstallTillNoden", "AssetVersionsSheet.swift:116", true, .none(.pending(operation: "assetVersions.restore"))),  // i18n:ok: an id and its place, never shown
        A("sheets.versionerBefordra", "AssetVersionsSheet.swift:120", true, .none(.pending(operation: "assetVersions.promote"))),  // i18n:ok: an id and its place, never shown
        A("sheets.versionerArkivera", "AssetVersionsSheet.swift:122", true, .none(.pending(operation: "assetVersions.archive"))),  // i18n:ok: an id and its place, never shown
        A("sheets.versionerRadera", "AssetVersionsSheet.swift:125", true, .none(.pending(operation: "assetVersions.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.versionerJamforTva", "AssetVersionsSheet.swift:58, :160", false, .none(.pending(operation: "assetVersions.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.rattighetskedjaLas", "ChainOfTitleSheet.swift:33, :96", false, .none(.pending(operation: "chainOfTitle.get"))),  // i18n:ok: an id and its place, never shown
        A("sheets.rattighetskedjaExporteraJson", "ChainOfTitleSheet.swift:39", false, .none(.pending(operation: "chainOfTitle.export"))),  // i18n:ok: an id and its place, never shown
        A("sheets.rattighetsskanning", "ChainOfTitleSheet.swift:42", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("sheets.andringarLas", "ChangesSheet.swift:83, :108", false, .none(.pending(operation: "changes.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.andringarAnalyseraSpridning", "ChangesSheet.swift:42, :48, :64", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("sheets.andringarMarkeraSomAtgardad", "ChangesSheet.swift:165", true, .none(.pending(operation: "changes.markApplied"))),  // i18n:ok: an id and its place, never shown
        A("sheets.andringarAvfarda", "ChangesSheet.swift:163", true, .none(.pending(operation: "changes.dismiss"))),  // i18n:ok: an id and its place, never shown
        A("sheets.shotforslagAnalysera", "ShotSuggestionsSheet.swift:30, :36", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("sheets.shotforslagLaggTillForeslagenShot", "ShotSuggestionsSheet.swift:116", false, .none(.pending(operation: "shots.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.shotforslagAvfarda", "ShotSuggestionsSheet.swift:120", true, .none(.pending(operation: "suggestions.dismiss"))),  // i18n:ok: an id and its place, never shown
        A("sheets.shotforslagAvfardaAlla", "ShotSuggestionsSheet.swift:78", true, .none(.pending(operation: "suggestions.dismiss"))),  // i18n:ok: an id and its place, never shown
        A("sheets.skapaProjektFranMall", "TemplateGallerySheet.swift:66, :106", false, .none(.pending(operation: "projects.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.redigeraIPhotoshop", "PhotoshopLinkController.swift:51", true, .none(.pending(operation: "linkedEdit.photoshop"))),  // i18n:ok: an id and its place, never shown
        A("sheets.photoshopKopplaLoss", "PhotoshopLinkController.swift:131", true, .none(.pending(operation: "linkedEdit.unlink"))),  // i18n:ok: an id and its place, never shown
        A("sheets.redigeraIGlimmer", "SiblingEditController.swift:113", true, .none(.pending(operation: "linkedEdit.glimmer"))),  // i18n:ok: an id and its place, never shown
        A("sheets.glimmerKopplaLoss", "SiblingEditController.swift:227", true, .none(.pending(operation: "linkedEdit.unlink"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticsListaOchUppdatera", "AnimaticScreen.swift:26, :50", false, .none(.pending(operation: "animatics.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.nyAnimatic", "AnimaticScreen.swift:46, :130, :133, :157", false, .none(.pending(operation: "animatics.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticBytNamn", "AnimaticScreen.swift:311", true, .none(.pending(operation: "animatics.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticBildfrekvens", "AnimaticScreen.swift:316", true, .none(.pending(operation: "animatics.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticHorspelSomLjud", "AnimaticScreen.swift:325", true, .none(.pending(operation: "animatics.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticLaggTillShotEller", "AnimaticScreen.swift:406, :409", true, .none(.pending(operation: "animatics.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticFlyttaRad", "AnimaticScreen.swift:367", true, .none(.pending(operation: "animatics.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticTaBortRad", "AnimaticScreen.swift:369, :377, :668", true, .none(.pending(operation: "animatics.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticOvergang", "AnimaticScreen.swift:640", true, .none(.pending(operation: "animatics.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticLangd", "AnimaticScreen.swift:648, :655", true, .none(.pending(operation: "animatics.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticHamtaBildernaIgen", "AnimaticScreen.swift:417", true, .none(.pending(operation: "animatics.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticSpara", "AnimaticScreen.swift:453", true, .none(.pending(operation: "animatics.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticMarkeraKlar", "AnimaticScreen.swift:439", true, .none(.pending(operation: "animatics.complete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticRadera", "AnimaticScreen.swift:442", true, .none(.pending(operation: "animatics.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticExporteraMov", "AnimaticScreen.swift:429", false, .none(.pending(operation: "animatics.export"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticAvbrytExporten", "AnimaticScreen.swift:426", false, .none(.pending(operation: "jobs.cancel+fields"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticSpelaPausa", "AnimaticScreen.swift:283", false, .none(.audience)),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticTillBorjanSkrubba", "AnimaticScreen.swift:287, :290", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticVisaRadenISpelaren", "AnimaticScreen.swift:374", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.voiceOverLista", "VoiceoverSheet.swift:71, :118", false, .none(.pending(operation: "voiceovers.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.voiceOverGenereraRostBetalt", "VoiceoverSheet.swift:83, :132, :134, :149, :155, :162, :170, :190, :208", false, .none(.pending(operation: "voiceovers.generate"))),  // i18n:ok: an id and its place, never shown
        A("sheets.voiceOverLyssnaForhandslyssna", "VoiceoverSheet.swift:79, :137, :294", false, .none(.audience)),  // i18n:ok: an id and its place, never shown
        A("sheets.voiceOverLaggPaTidslinjen", "VoiceoverSheet.swift:101", false, .none(.pending(operation: "voiceovers.place"))),  // i18n:ok: an id and its place, never shown
        A("sheets.voiceOverRadera", "VoiceoverSheet.swift:86, :112", true, .none(.pending(operation: "voiceovers.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.horspelLista", "RadioPlaySheet.swift:28, :77", false, .none(.pending(operation: "radioPlays.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.horspelNytt", "RadioPlaySheet.swift:46, :185, :203", false, .none(.pending(operation: "radioPlays.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.horspelBytNamn", "RadioPlaySheet.swift:272", true, .none(.pending(operation: "radioPlays.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.horspelSparaRollbesattning", "RadioPlaySheet.swift:105, :305, :319", true, .none(.pending(operation: "radioPlays.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.horspelRadera", "RadioPlaySheet.swift:291", true, .none(.pending(operation: "radioPlays.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.horspelLaggAllaReplikerPa", "RadioPlaySheet.swift:344", false, .none(.pending(operation: "radioPlays.place"))),  // i18n:ok: an id and its place, never shown
        A("sheets.horspelGenereraRosterBetalt", "RadioPlaySheet.swift:302, :360", false, .none(.pending(operation: "radioPlays.generate"))),  // i18n:ok: an id and its place, never shown
        A("sheets.horspelSpelaReplikEllerAlla", "RadioPlaySheet.swift:338, :546", false, .none(.audience)),  // i18n:ok: an id and its place, never shown
        A("sheets.franManusTillAnimaticSkapa", "ScriptToAnimaticSheet.swift:111, :144, :149, :152, :157, :159, :192, :194, :247", false, .none(.pending(operation: "pipeline.scriptToAnimatic"))),  // i18n:ok: an id and its place, never shown
        A("sheets.franManusTillAnimaticAvbryt", "ScriptToAnimaticSheet.swift:120", false, .none(.pending(operation: "pipeline.scriptToAnimatic"))),  // i18n:ok: an id and its place, never shown
        A("sheets.franManusTillAnimaticForsok", "ScriptToAnimaticSheet.swift:126", false, .none(.pending(operation: "pipeline.scriptToAnimatic"))),  // i18n:ok: an id and its place, never shown
        A("sheets.oppnaHorspeletEllerAnimaticen", "ScriptToAnimaticSheet.swift:355, :359", false, .command),  // i18n:ok: an id and its place, never shown
        A("sheets.projektkostnaderLas", "ProjectCostSheet.swift:93, :125", false, .none(.pending(operation: "cost.get"))),  // i18n:ok: an id and its place, never shown
        A("sheets.oppnaProjekt", "ProjectBrowserView.swift:84, :99, :510", false, .operation("projects.open")),  // i18n:ok: an id and its place, never shown
        A("sheets.filtreraForsokIgen", "ProjectBrowserView.swift:109, :219", false, .operation("projects.list")),  // i18n:ok: an id and its place, never shown
        A("sheets.bytArbetsyta", "ProjectBrowserView.swift:116", true, .none(.system)),  // i18n:ok: an id and its place, never shown
        A("sheets.nyttProjekt", "ProjectBrowserView.swift:174, :184, :835", false, .none(.pending(operation: "projects.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.nyttProjektFranMall", "ProjectBrowserView.swift:186", false, .none(.pending(operation: "projects.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.arbetsytansInstallningarAnalysTillgangar", "ProjectBrowserView.swift:259, :265, :271", false, .command),  // i18n:ok: an id and its place, never shown
        A("sheets.loggaUt", "ProjectBrowserView.swift:284", true, .none(.system)),  // i18n:ok: an id and its place, never shown
        A("sheets.papperskorgen", "ProjectBrowserView.swift:470", false, .operation("trash.list")),  // i18n:ok: an id and its place, never shown
        A("sheets.saknadeFiler", "ProjectBrowserView.swift:489, :523", false, .operation("media.missing")),  // i18n:ok: an id and its place, never shown
        A("sheets.bytNamnPaProjekt", "ProjectBrowserView.swift:512, :835", true, .none(.pending(operation: "projects.rename"))),  // i18n:ok: an id and its place, never shown
        A("sheets.exporteraProjektpaket", "ProjectBrowserView.swift:516", false, .operation("project.exportPackage")),  // i18n:ok: an id and its place, never shown
        A("sheets.laggProjektetIPapperskorgen", "ProjectBrowserView.swift:530, ProjectScreen.swift:561", true, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.startsidanNyttProjekt", "StartPage.swift:65, :177, :259", false, .none(.pending(operation: "projects.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.startsidanFranMall", "StartPage.swift:69, :182, :259", false, .none(.pending(operation: "projects.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.startsidanOppna", "StartPage.swift:293, :329", false, .operation("projects.open")),  // i18n:ok: an id and its place, never shown
        A("sheets.startsidanBytNamn", "StartPage.swift:331", true, .none(.pending(operation: "projects.rename"))),  // i18n:ok: an id and its place, never shown
        A("sheets.startsidanApiNycklar", "StartPage.swift:232", false, .command),  // i18n:ok: an id and its place, never shown
        A("sheets.projektetsBildfrekvensOchUpplosning", "ProjectSettingsSheet.swift:18, :33", true, .none(.pending(operation: "project.setFormat"))),  // i18n:ok: an id and its place, never shown
        A("sheets.laggProjektIPapperskorgen", "WorkspaceTrashViews.swift:61", true, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.aterstallProjekt", "ProjectBrowserView.swift:728, WorkspaceTrashViews.swift:138", true, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.exporteraPaket", "ProjectPackageViews.swift:100", false, .operation("project.exportPackage")),  // i18n:ok: an id and its place, never shown
        A("sheets.importeraPaket", "ProjectPackageViews.swift:122, :217", false, .operation("project.importPackage")),  // i18n:ok: an id and its place, never shown
        A("sheets.avbrytOverforingen", "ProjectPackageViews.swift:269", false, .operation("jobs.cancel")),  // i18n:ok: an id and its place, never shown
        A("sheets.visaIFinder", "ProjectPackageViews.swift:279", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.oppnaDetImporteradeProjektet", "ProjectPackageViews.swift:297", false, .operation("projects.open")),  // i18n:ok: an id and its place, never shown
        A("sheets.arbetsytansNamn", "WorkspaceSettingsSheet.swift:344, :438", true, .none(.pending(operation: "workspace.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.standardmodeller", "WorkspaceSettingsSheet.swift:291, :351, :360, :375, :438", true, .none(.pending(operation: "workspace.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.falAtkomst", "WorkspaceSettingsSheet.swift:396, :438", true, .none(.pending(operation: "workspace.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.ljudTillMolnmodellSamtycke", "WorkspaceSettingsSheet.swift:492", true, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.automatiskAnalysMedEgenNyckel", "WorkspaceSettingsSheet.swift:535", true, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.draInAllaDelningslankarI", "WorkspaceSettingsSheet.swift:1402", true, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.sparaEllerErsattApiNyckel", "WorkspaceSettingsSheet.swift:645, :652", true, .none(.keys)),  // i18n:ok: an id and its place, never shown
        A("sheets.taBortApiNyckel", "WorkspaceSettingsSheet.swift:657, :683", true, .none(.pending(operation: "keys.remove"))),  // i18n:ok: an id and its place, never shown
        A("sheets.slaPaEllerAvModeller", "WorkspaceSettingsSheet.swift:781", true, .none(.pending(operation: "models.setEnabled"))),  // i18n:ok: an id and its place, never shown
        A("sheets.bytMedlemsroll", "WorkspaceSettingsSheet.swift:891", true, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.laggTillMedlem", "WorkspaceSettingsSheet.swift:913, :919, :925", false, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.skapaInbjudningslank", "WorkspaceSettingsSheet.swift:1002, :1089, :1094, :1116", false, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.kopieraInbjudningslank", "WorkspaceSettingsSheet.swift:1080", false, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.draInInbjudan", "WorkspaceSettingsSheet.swift:994, :1020", true, .none(.pending(operation: "invites.revoke"))),  // i18n:ok: an id and its place, never shown
        A("sheets.laggTillEgenModellMed", "WorkspaceSettingsSheet.swift:1217, :1234", false, .none(.keys)),  // i18n:ok: an id and its place, never shown
        A("sheets.taBortEgenModell", "WorkspaceSettingsSheet.swift:1206, :1249", true, .none(.pending(operation: "customModels.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.laggTillProjektmedlem", "WorkspaceSettingsSheet.swift:1314, :1319, :1323", false, .none(.consentSafety)),  // i18n:ok: an id and its place, never shown
        A("sheets.taBortProjektmedlem", "WorkspaceSettingsSheet.swift:1301, :1344", true, .none(.pending(operation: "members.remove"))),  // i18n:ok: an id and its place, never shown
        A("sheets.paMacenSakerhetskopieraNu", "ModeSettingsPane.swift:104", false, .none(.pending(operation: "local.backup"))),  // i18n:ok: an id and its place, never shown
        A("sheets.paMacenAterstallSaknadeFiler", "ModeSettingsPane.swift:145", true, .none(.pending(operation: "local.restoreMissing"))),  // i18n:ok: an id and its place, never shown
        A("sheets.paMacenVisaMappen", "ModeSettingsPane.swift:86, :114", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.paMacenSparaNyckel", "ModeSettingsPane.swift:342", true, .none(.keys)),  // i18n:ok: an id and its place, never shown
        A("sheets.paMacenRaderaNyckel", "ModeSettingsPane.swift:347", true, .none(.pending(operation: "keys.remove"))),  // i18n:ok: an id and its place, never shown
        A("sheets.lasAnalysOchHandelser", "AnalyticsView.swift:52, :111, :128", false, .none(.pending(operation: "analytics.get"))),  // i18n:ok: an id and its place, never shown
        A("sheets.tillgangarSokFiltreraFler", "WorkspaceAssetsView.swift:67, :72, :111, :116, :123", false, .none(.pending(operation: "assets.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.tillgangarLaggIPapperskorgen", "WorkspaceAssetsView.swift:188", true, .operation("assets.delete")),  // i18n:ok: an id and its place, never shown
        A("sheets.tillgangarAterstall", "WorkspaceAssetsView.swift:213, :232", true, .operation("assets.restore")),  // i18n:ok: an id and its place, never shown
        A("sheets.tillgangarVisaPapperskorgen", "WorkspaceAssetsView.swift:93, :132", false, .none(.pending(operation: "assets.trash"))),  // i18n:ok: an id and its place, never shown
        A("sheets.tillgangarFlyttaTillProjekt", "WorkspaceAssetsView.swift:179", true, .none(.pending(operation: "assets.move"))),  // i18n:ok: an id and its place, never shown
        A("sheets.tillgangarOppnaProjektet", "WorkspaceAssetsView.swift:281", false, .operation("projects.open")),  // i18n:ok: an id and its place, never shown
        A("sheets.seVilkaSomArInne", "PresenceList.swift:15", false, .none(.pending(operation: "presence.get"))),  // i18n:ok: an id and its place, never shown
        A("sheets.gaDit", "PresenceList.swift:41", false, .operation("projects.open")),  // i18n:ok: an id and its place, never shown
        A("sheets.inkorgenLas", "WorkspaceActivity.swift:72, :97", false, .none(.pending(operation: "notifications.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.inkorgenMarkeraAllaLasta", "WorkspaceActivity.swift:87", true, .none(.pending(operation: "notifications.markRead"))),  // i18n:ok: an id and its place, never shown
        A("sheets.inkorgenMarkeraLast", "WorkspaceActivity.swift:147", true, .none(.pending(operation: "notifications.markRead"))),  // i18n:ok: an id and its place, never shown
        A("sheets.inkorgenRaderaNotis", "WorkspaceActivity.swift:132, :135, :149", true, .none(.pending(operation: "notifications.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.inkorgenOppnaStallet", "WorkspaceActivity.swift:130, :144", false, .operation("projects.open")),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionLasDagarCrewDood", "ProductionScreen.swift:111, :128", false, .none(.pending(operation: "production.get"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionNyInspelningsdag", "ProductionScreen.swift:113", false, .none(.pending(operation: "shootDays.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionRaderaDag", "ProductionScreen.swift:134, :161", true, .none(.pending(operation: "shootDays.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionDagensStatus", "ProductionScreen.swift:151", true, .none(.pending(operation: "shootDays.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionDatum", "ProductionScreen.swift:169, :317, :327, :331", true, .none(.pending(operation: "shootDays.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionCallOchWrap", "ProductionScreen.swift:175, :181", true, .none(.pending(operation: "shootDays.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionPlats", "ProductionScreen.swift:187", true, .none(.pending(operation: "shootDays.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionAnteckningar", "ProductionScreen.swift:194", true, .none(.pending(operation: "shootDays.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionForeslaScenordning", "ProductionScreen.swift:158", false, .none(.paid(operation: nil))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionLaggScenPaDag", "ProductionScreen.swift:245", true, .none(.pending(operation: "shootDays.schedule"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionFlyttaScenTillAnnan", "ProductionScreen.swift:216, :234, :254, :276", true, .none(.pending(operation: "shootDays.moveScene"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionTaBortScenFran", "ProductionScreen.swift:224", true, .none(.pending(operation: "shootDays.unschedule"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionLaggTillPerson", "ProductionScreen.swift:502, :531, :533, :560", false, .none(.pending(operation: "crew.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionRedigeraPerson", "ProductionScreen.swift:471, :480, :483, :531, :533, :560", true, .none(.pending(operation: "crew.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionTaBortPerson", "ProductionScreen.swift:474, :486", true, .none(.pending(operation: "crew.delete"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionSkapaCallSheet", "ProductionScreen.swift:666", false, .none(.pending(operation: "callSheets.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionPubliceraCallSheetNar", "ProductionScreen.swift:693", true, .none(.pending(operation: "callSheets.publish"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionCrewCall", "ProductionScreen.swift:707", true, .none(.pending(operation: "callSheets.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionAllmannaAnteckningar", "ProductionScreen.swift:714", true, .none(.pending(operation: "callSheets.update"))),  // i18n:ok: an id and its place, never shown
        A("sheets.produktionRadMedCallPa", "ProductionScreen.swift:727, :732, :738", true, .none(.pending(operation: "callSheets.updateEntry"))),  // i18n:ok: an id and its place, never shown
        A("sheets.3dListaModeller", "World3DViews.swift:168", false, .none(.pending(operation: "world3d.list"))),  // i18n:ok: an id and its place, never shown
        A("sheets.3dLaddaUpp", "World3DViews.swift:209", false, .none(.pending(operation: "world3d.upload"))),  // i18n:ok: an id and its place, never shown
        A("sheets.3dOppnaOchVisa", "World3DViews.swift:192", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.3dBrannviddIVisningen", "World3DViews.swift:99", false, .none(.pending(operation: "view.set"))),  // i18n:ok: an id and its place, never shown
        A("sheets.3dFangaBildTillCanvasen", "World3DViews.swift:106", false, .none(.pending(operation: "world3d.capture"))),  // i18n:ok: an id and its place, never shown
        A("sheets.3dLaggGltfPaCanvasen", "World3DViews.swift:183", false, .none(.pending(operation: "canvas.addMedia"))),  // i18n:ok: an id and its place, never shown
        // Block export, after the report: the close and quit questions' Exportera ändringarna… (a
        // file the user picks in a save panel; an agent is told 422 `unsaved_canvas` while the
        // question is up), and B3's way back after a switch of mode (like Byt arbetsyta: the side
        // the window works with is the user's).
        A("sheets.stangfraganExporteraAndringarna", "ProjectScreen.swift:218", false, .none(.panelFiles)),  // i18n:ok: an id and its place, never shown
        A("sheets.avslutsfraganExporteraAndringarna", "QuitController.swift:142", false, .none(.panelFiles)),  // i18n:ok: an id and its place, never shown
        A("sheets.projektlistanBytTillbaka", "CanvasJournalViews.swift:170, ProjectBrowserView.swift:152", true, .none(.system)),  // i18n:ok: an id and its place, never shown
        A("sheets.nalkommentarSlangUtkastet", "CommentPinsOverlay.swift:369", false, .none(.discardsChanges)),  // i18n:ok: an id and its place, never shown
        A("sheets.journalenTaServerns", "CanvasJournalViews.swift:41, :74", true, .none(.discardsChanges)),  // i18n:ok: an id and its place, never shown
        A("sheets.journalenBehallMina", "CanvasJournalViews.swift:53, :77", true, .none(.pending(operation: "canvas.journalResolve"))),  // i18n:ok: an id and its place, never shown
        A("sheets.raddningExportera", "CanvasJournalViews.swift:220", false, .none(.panelFiles)),  // i18n:ok: an id and its place, never shown
        // Block 403→404: the notice of a project closed because the user lost access to it keeps
        // what was not saved: the canvas's changes and unsent screenplay text, in a file the user
        // picks (an agent is told `closed.exportOffered`, never writes the file itself).
        A("sheets.atkomstenExporteraAndringarna", "ProjectBrowserView.swift:740", false, .none(.panelFiles)),  // i18n:ok: an id and its place, never shown
        A("sheets.atkomstenExporteraManuset", "ProjectBrowserView.swift:747", false, .none(.panelFiles)),  // i18n:ok: an id and its place, never shown
        // Manus's band when screenplay text waits on this Mac: the text as
        // a Fountain file the user picks; it stays in the journal.
        A("sheets.manusjournalenExportera", "ScriptJournalViews.swift:41, :103, :212, :289", false, .none(.panelFiles)),  // i18n:ok: an id and its place, never shown
        // Block sjsheets: the sheets "Din text och serverns" and "Manuset finns inte längre". The two
        // choices that keep the user's text are operations (read back before the text goes); the
        // ones that let one side of a collision go, or the user's text, are the user's alone
        // (`discardsChanges`, plan 9: the agent never chooses between the two texts).
        A("sheets.manustextBehallMin", "ScriptJournalViews.swift:253", true, .none(.discardsChanges)),  // i18n:ok: an id and its place, never shown
        A("sheets.manustextBehallServerns", "ScriptJournalViews.swift:250", true, .none(.discardsChanges)),  // i18n:ok: an id and its place, never shown
        A("sheets.manustextSparaSomGren", "ScriptJournalViews.swift:191", false, .operation("scripts.saveAsBranch")),  // i18n:ok: an id and its place, never shown
        A("sheets.manustextLaggInMinTextIgen", "ScriptJournalViews.swift:201", true, .none(.discardsChanges)),  // i18n:ok: an id and its place, never shown
        A("sheets.manustextSlangMinText", "ScriptJournalViews.swift:205, :230", true, .none(.discardsChanges)),  // i18n:ok: an id and its place, never shown
        A("sheets.manusetBorttagetSparaSomNyttManus", "ScriptJournalViews.swift:300", false, .operation("scripts.saveAsNewScript")),  // i18n:ok: an id and its place, never shown
        A("sheets.raddningSparaSomNyttProjekt", "CanvasJournalViews.swift:229", false, .none(.pending(operation: "projects.create"))),  // i18n:ok: an id and its place, never shown
        A("sheets.stangfraganForsokIgen", "ProjectScreen.swift:209", false, .none(.pending(operation: "canvas.save"))),  // i18n:ok: an id and its place, never shown
        A("sheets.stangfraganStangAnda", "ProjectScreen.swift:213", true, .none(.discardsChanges)),  // i18n:ok: an id and its place, never shown
        A("sheets.sidopanelensFlikar", "ProjectScreen.swift:271", false, .command),  // i18n:ok: an id and its place, never shown
        A("sheets.slutaVantaPaForraSparningen", "ProjectScreen.swift:413", false, .none(.view)),  // i18n:ok: an id and its place, never shown
        A("sheets.visaEllerDoljSidopanelen", "ProjectScreen.swift:573", false, .command),  // i18n:ok: an id and its place, never shown
        A("sheets.bytLageIVerktygsfaltet", "ProjectScreen.swift:889", false, .operation("mode.set")),  // i18n:ok: an id and its place, never shown
        A("sheets.lasUppSparetOchAndra", "ProjectScreen.swift:929, :958", true, .operation("tracks.update")),  // i18n:ok: an id and its place, never shown
        A("sheets.bytLageServerEllerMacen", "ModeSettingsPane.swift:24, :52", true, .none(.system)),  // i18n:ok: an id and its place, never shown
        A("sheets.avslutsfraganGaVidare", "QuitController.swift:137", true, .none(.system)),  // i18n:ok: an id and its place, never shown
        A("sheets.avslutaFlimmer", "QuitController.swift:295", false, .none(.system)),  // i18n:ok: an id and its place, never shown
        A("sheets.arbetsytansInstallningarAterstall", "WorkspaceSettingsSheet.swift:435", false, .none(.discardsChanges)),  // i18n:ok: an id and its place, never shown
        A("sheets.animaticAterga", "AnimaticScreen.swift:449", false, .none(.discardsChanges)),  // i18n:ok: an id and its place, never shown
        A("sheets.horspelSlangRollbesattningen", "RadioPlaySheet.swift:109", false, .none(.discardsChanges)),  // i18n:ok: an id and its place, never shown
        A("sheets.horspelAvbrytGenereringen", "RadioPlaySheet.swift:354", true, .none(.pending(operation: "jobs.cancel+fields"))),  // i18n:ok: an id and its place, never shown
        // What every sheet and panel has, and changes nothing (Cancel, Close, OK, a tab,
        // showing or hiding): one row each, named by every such control.
        A("chrome.stangUtanAndring", "every sheet's, popover's, alert's and notice's Cancel, Close, Done and OK (the views' // action: lines)", false, .none(.view)),  // i18n:ok: an id and its place, never shown
        A("chrome.valjFlik", "the sheets' and panels' tab pickers (the views' // action: lines)", false, .none(.view)),  // i18n:ok: an id and its place, never shown
        A("chrome.visaEllerDolj", "the sheets' and panels' show, hide, filter and sort (the views' // action: lines)", false, .none(.view)),  // i18n:ok: an id and its place, never shown
    ]
}

private typealias A = WindowAction
