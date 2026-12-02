import SwiftUI
import Charts
import SparkKit

/// Workspace analytics: totals, usage per model and per person, and the activity log.
struct AnalyticsView: View {
    let workspace: Workspace
    @Environment(AppSession.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var overview: AnalyticsOverview?
    @State private var models: [ModelUsage] = []
    @State private var users: [UserUsage] = []
    @State private var activity: [ActivityEntry] = []
    @State private var page = 1
    @State private var totalPages = 1
    @State private var error: String?
    @State private var metric: Metric = .count
    @State private var credits: WorkspaceCredits?
    @State private var costs: UserCostBreakdown?
    /// Exact action name to filter the log on; nil = all.
    @State private var actionFilter: String?

    /// The web client's activity filters (the server matches the action exactly).
    private static var actionFilters: [(String?, String)] { [
        (nil, L("analytics.filter.all")), ("create", L("analytics.filter.created")), ("update", L("analytics.filter.changed")), ("delete", L("analytics.filter.deleted")),
        ("upload", L("analytics.filter.uploaded")), ("generate", L("analytics.filter.generated")),
    ] }

    enum Metric: String, CaseIterable, Identifiable {
        case count, cost
        var id: String { rawValue }
        var title: String { self == .count ? L("analytics.metric.count") : L("analytics.metric.cost") }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let error { StatusLabel(.error, error) }
                tiles
                // What "högst" beside a cost means, when one is shown.
                if hasUpperBound {
                    Text(LoggedCost.atMostNote).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("analytics.atMostNote")
                }
                if let credits { creditsSection(credits) }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("analytics.perModel")).font(.headline)
                        Spacer()
                        // action: sheets.lasAnalysOchHandelser
                        Picker(L("analytics.metric"), selection: $metric) { ForEach(Metric.allCases) { Text($0.title).tag($0) } }
                            .sparkSegmented().fixedSize()
                    }
                    if models.isEmpty {
                        Text(L("analytics.noGenerations")).foregroundStyle(.secondary)
                    } else {
                        Chart(models.prefix(10)) { m in
                            BarMark(x: .value(metric.title, metric == .count ? Double(m.count) : m.totalCost),
                                    y: .value(L("analytics.model"), m.model))
                                .annotation(position: .trailing) {
                                    Text(metric == .count ? "\(m.count)" : LoggedCost.text(CostEstimate.format(m.totalCost, fractionDigits: 2), bound: m.costBound))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                        }
                        .chartXAxisLabel(metric == .count ? L("start.stat.generations") : "USD") // i18n:ok USD is the currency code
                        .frame(height: CGFloat(min(models.count, 10)) * 32 + 40)
                    }
                }
                if perPerson { VStack(alignment: .leading, spacing: 8) {
                    Text(L("analytics.perPerson")).font(.headline)
                    ForEach(users) { u in
                        let breakdown = costs?.users.first { $0.userId == u.id }
                        DisclosureGroup {
                            if let models = breakdown?.models, !models.isEmpty {
                                ForEach(models) { m in
                                    HStack {
                                        Text(m.model).font(.callout)
                                        if let provider = m.provider { Text(provider).font(.caption).foregroundStyle(.secondary) }
                                        Spacer()
                                        Text(L("analytics.count", count: m.count)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                                        Text(LoggedCost.text(CostEstimate.format(m.cost, fractionDigits: 2), bound: m.costBound))
                                            .font(.callout).monospacedDigit().frame(minWidth: 80, alignment: .trailing)
                                    }
                                }
                            } else {
                                Text(L("analytics.noBreakdown")).font(.callout).foregroundStyle(.secondary)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(MemberName.display(name: u.name, email: u.email))
                                    if let email = u.email, u.name?.isEmpty == false { Text(email).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                Text(L("analytics.count", count: u.count)).monospacedDigit()
                                Text(LoggedCost.text(CostEstimate.format(u.totalCost, fractionDigits: 2), bound: u.costBound))
                                    .monospacedDigit().frame(minWidth: 80, alignment: .trailing)
                            }
                        }
                        .accessibilityIdentifier("analytics.person")
                        Divider()
                    }
                    if users.isEmpty { Text(L("analytics.noActivity")).foregroundStyle(.secondary) }
                } }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("analytics.activity")).font(.headline)
                        Spacer()
                        // action: sheets.lasAnalysOchHandelser
                        Picker(L("analytics.event"), selection: $actionFilter) {
                            ForEach(Self.actionFilters, id: \.1) { Text($0.1).tag($0.0) }
                        }
                        .fixedSize()
                        .accessibilityIdentifier("analytics.actionFilter")
                    }
                    ForEach(activity) { a in
                        HStack(alignment: .firstTextBaseline) {
                            Text(a.userName).bold()
                            Text(Self.describe(a)).foregroundStyle(.secondary)
                            Spacer()
                            Text(a.createdAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if activity.isEmpty { Text(L("analytics.noActivityLogged")).foregroundStyle(.secondary) }
                    if page < totalPages {
                        // action: sheets.lasAnalysOchHandelser
                        Button(L("common.showMore")) { Task { await loadActivity(page: page + 1) } }
                    }
                }
            }
            .padding(24)
        }
        .toolSheet(L("analytics.title"), subtitle: workspace.name, size: .medium)
        .task { await load() }
        .onChange(of: actionFilter) { Task { await loadActivity(page: 1) } }
    }

    private func creditsSection(_ credits: WorkspaceCredits) -> some View {
        let week = credits.week()
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("analytics.credits")).font(.headline)
            HStack(spacing: 12) {
                tile(L("analytics.credits.granted"), CostEstimate.format(credits.balance, fractionDigits: 2), "creditcard")
                tile(L("analytics.credits.used"), LoggedCost.text(CostEstimate.format(credits.used, fractionDigits: 2), bound: credits.costBound), "arrow.down.circle")
                tile(L("analytics.credits.left"), CostEstimate.format(credits.remaining, fractionDigits: 2), "banknote")
            }
            Chart(week) { day in
                BarMark(x: .value(L("analytics.day"), Self.dayLabel(day.date)), y: .value("USD", day.cost))
                    .foregroundStyle(Color.sparkAccent)
                    .annotation(position: .top) {
                        if day.count > 0 { Text("\(day.count)").font(.caption2).foregroundStyle(.secondary) }
                    }
            }
            .chartYAxisLabel("USD")
            .frame(height: 160)
            .accessibilityLabel(L("analytics.chart.spoken"))
            Text(L("analytics.chart.footer"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// "2026-11-14" → "fre 14/11" (falls back to the raw date).
    static func dayLabel(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return key }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.defaultDigits))
    }

    /// Whether any cost shown is, or holds, Flimmer's upper bound.
    private var hasUpperBound: Bool {
        LoggedCost.bound([overview?.costBound, credits?.costBound, costs?.totalBound] + models.map(\.costBound) + users.map(\.costBound)) != nil
    }

    private var tiles: some View {
        HStack(spacing: 12) {
            tile(L("start.stat.generations"), overview.map { "\($0.totalGenerations)" }, "sparkles")
            tile(L("start.stat.week"), overview.map { "\($0.generationsThisWeek)" }, "calendar")
            // The known cost, and beside it how many generations have none (they are in no sum).
            // A sum with a cost that is Flimmer's upper bound in it says "högst" (`LoggedCost`).
            tile(L("analytics.knownCost"), overview.map { AnalyticsOverview.costText(known: LoggedCost.text(CostEstimate.format($0.totalCost, fractionDigits: 2), bound: $0.costBound), unpriced: $0.unpricedGenerations) }, "dollarsign.circle")
            tile(L("start.stat.assets"), overview.map { "\($0.totalAssets)" }, "photo.stack")
        }
    }

    private func tile(_ title: String, _ value: String?, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "–").font(.title.bold()).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.background.secondary, in: .rect(cornerRadius: 10))
    }

    /// False for a reader of the workspace (`WorkspaceAccess`).
    private var perPerson: Bool { WorkspaceAccess.seesPerPersonNumbers(role: workspace.role) }

    private func load() async {
        let api = app.api
        do {
            async let o = api.analyticsOverview(workspaceId: workspace.id)
            async let m = api.modelUsage(workspaceId: workspace.id)
            (overview, models) = try await (o, m)
            // Not every server/role has these; the rest of the page works without them.
            async let c = try? api.credits(workspaceId: workspace.id)
            credits = await c
            // The numbers per person are not for a reader: the server refuses them, so they
            // are not asked for (`WorkspaceAccess.seesPerPersonNumbers`).
            if perPerson {
                async let u = try? api.userUsage(workspaceId: workspace.id)
                async let pu = try? api.costsPerUser(workspaceId: workspace.id)
                let (people, perUser) = await (u, pu)
                users = people ?? []
                costs = perUser
            }
            await loadActivity(page: 1)
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func loadActivity(page: Int) async {
        do {
            let result = try await app.api.activity(workspaceId: workspace.id, page: page, action: actionFilter)
            activity = page == 1 ? result.data : activity + result.data
            self.page = result.pagination.page
            totalPages = result.pagination.totalPages
        } catch { self.error = UserFacingError.message(for: error) }
    }

    static func describe(_ a: ActivityEntry) -> String { ActivityFormatter.describe(a) }
}

/// Turns activity rows (”created” + ”shot”, ”shot.created”, ”generate_image” …) into the
/// user's language (”skapade en shot”, ”created a shot”). Unknown words are passed through, so nothing is hidden.
enum ActivityFormatter {
    static func describe(_ entry: ActivityEntry) -> String {
        let name = ["name", "title", "targetName", "shotName", "sceneName", "projectName"]
            .lazy.compactMap { entry.metadata?[$0]?.stringValue }.first { !$0.isEmpty }
        return describe(action: entry.action, targetType: entry.targetType, name: name)
    }

    static func describe(action: String, targetType: String?, name: String? = nil) -> String {
        // Invite links: who made, used and revoked one; never the link itself.
        switch action {
        case "invite.created": return L("activity.invite.created")
        case "invite.used": return L("activity.invite.used")
        case "invite.revoked": return L("activity.invite.revoked")
        default: break
        }
        var tokens = words(action)
        var verb: String?
        if let i = tokens.firstIndex(where: { verbs[$0] != nil }) {
            verb = verbs[tokens[i]]
            tokens.remove(at: i)
        }
        // The target is `targetType` when given, else whatever is left of the action.
        let targetWords = targetType.map(words) ?? tokens
        let targetKey = targetWords.joined(separator: " ")
        let target = targetKey.isEmpty ? nil
            : targets[targetKey] ?? targets[targetWords.last ?? ""] ?? targetKey
        var text: String
        switch (verb, target) {
        case let (v?, t?): text = L("activity.verbTarget", v, t)
        case let (v?, nil): text = v
        case let (nil, t?): text = tokens.isEmpty || targetType == nil ? t : "\(tokens.joined(separator: " ")) · \(t)"
        case (nil, nil): text = action
        }
        if let name { text = L("activity.named", text, name) }
        return text
    }

    private static func words(_ raw: String) -> [String] {
        // "shotCreated", "shot.created", "generate_image" → lowercase words.
        var spaced = ""
        for ch in raw {
            if ch.isUppercase, let last = spaced.last, last.isLowercase { spaced.append(" ") }
            spaced.append(ch)
        }
        return spaced.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    private static var verbs: [String: String] { [
        "create": L("activity.verb.create"), "created": L("activity.verb.create"), "add": L("activity.verb.add"), "added": L("activity.verb.add"),
        "update": L("activity.verb.update"), "updated": L("activity.verb.update"), "edit": L("activity.verb.update"), "edited": L("activity.verb.update"), "change": L("activity.verb.update"), "changed": L("activity.verb.update"),
        "rename": L("activity.verb.rename"), "renamed": L("activity.verb.rename"),
        "delete": L("activity.verb.delete"), "deleted": L("activity.verb.delete"), "remove": L("activity.verb.delete"), "removed": L("activity.verb.delete"),
        "generate": L("activity.verb.generate"), "generated": L("activity.verb.generate"),
        "upload": L("activity.verb.upload"), "uploaded": L("activity.verb.upload"),
        "download": L("activity.verb.download"), "downloaded": L("activity.verb.download"),
        "export": L("activity.verb.export"), "exported": L("activity.verb.export"), "import": L("activity.verb.import"), "imported": L("activity.verb.import"),
        "approve": L("activity.verb.approve"), "approved": L("activity.verb.approve"), "reject": L("activity.verb.reject"), "rejected": L("activity.verb.reject"),
        "comment": L("activity.verb.comment"), "commented": L("activity.verb.comment"), "resolve": L("activity.verb.resolve"), "resolved": L("activity.verb.resolve"),
        "invite": L("activity.verb.invite"), "invited": L("activity.verb.invite"), "join": L("activity.verb.join"), "joined": L("activity.verb.join"), "leave": L("activity.verb.leave"), "left": L("activity.verb.leave"),
        "share": L("activity.verb.share"), "shared": L("activity.verb.share"), "publish": L("activity.verb.publish"), "published": L("activity.verb.publish"),
        "restore": L("activity.verb.restore"), "restored": L("activity.verb.restore"), "move": L("activity.verb.move"), "moved": L("activity.verb.move"),
        "duplicate": L("activity.verb.duplicate"), "duplicated": L("activity.verb.duplicate"), "select": L("activity.verb.select"), "selected": L("activity.verb.select"),
        "login": L("activity.verb.login"), "logout": L("activity.verb.logout"), "upscale": L("activity.verb.upscale"), "upscaled": L("activity.verb.upscale"),
        "analyze": L("activity.verb.analyze"), "analyzed": L("activity.verb.analyze"), "apply": L("activity.verb.apply"), "applied": L("activity.verb.apply"),
    ] }

    private static var targets: [String: String] { [
        "shot": L("activity.target.shot"), "shots": L("activity.target.shots"), "scene": L("activity.target.scene"), "scenes": L("activity.target.scenes"), "story": L("activity.target.story"),
        "project": L("activity.target.project"), "workspace": L("activity.target.workspace"), "asset": L("activity.target.asset"), "assets": L("activity.target.assets"),
        "image": L("activity.target.image"), "images": L("activity.target.images"), "video": L("activity.target.video"), "audio": L("activity.target.audio"), "audio track": L("activity.target.audio"),
        "take": L("activity.target.take"), "clip": L("activity.target.clip"), "script": L("activity.target.script"), "screenplay": L("activity.target.script"),
        "comment": L("activity.target.comment"), "member": L("activity.target.member"), "invite": L("activity.target.invite"), "invitation": L("activity.target.invite"),
        "character": L("activity.target.character"), "location": L("activity.target.location"), "prop": L("activity.target.prop"), "entity": L("activity.target.entity"),
        "palette": L("activity.target.palette"), "color palette": L("activity.target.palette"), "moodboard": L("activity.target.moodboard"), "mood board": L("activity.target.moodboard"),
        "style reference": L("activity.target.styleReference"), "snapshot": L("activity.target.snapshot"), "version": L("activity.target.version"),
        "template": L("activity.target.template"), "prompt": L("activity.target.prompt"), "prompt template": L("activity.target.promptTemplate"),
        "crew": L("activity.target.crew"), "crew member": L("activity.target.crew"), "shoot day": L("activity.target.shootDay"), "call sheet": L("activity.target.callSheet"),
        "share link": L("activity.target.shareLink"), "share": L("activity.target.shareLink"), "feedback": L("activity.target.feedback"), "voiceover": L("activity.target.voiceover"),
        "radio play": L("activity.target.radioPlay"), "animatic": L("activity.target.animatic"), "canvas": L("activity.target.canvas"), "node": L("activity.target.node"),
        "api key": L("activity.target.apiKey"), "settings": L("activity.target.settings"), "model": L("activity.target.model"), "generation": L("activity.target.generation"),
        "scout": L("activity.target.scout"), "world": L("activity.target.world"), "breakdown": L("activity.target.breakdown"), "export": L("activity.target.export"),
    ] }
}
