import Foundation

// MARK: - Crew

public enum CrewDepartment: String, Codable, Sendable, CaseIterable, Identifiable {
    case production, direction, camera, lighting, sound, art, costume, makeup, props, locations, vfx, editing,
         music, stunts, transport, catering
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .production: L("production.department.production")
        case .direction: L("production.department.direction")
        case .camera: L("production.department.camera")
        case .lighting: L("production.department.lighting")
        case .sound: L("production.department.sound")
        case .art: L("production.department.art")
        case .costume: L("production.department.costume")
        case .makeup: L("production.department.makeup")
        case .props: L("production.department.props")
        case .locations: L("production.department.locations")
        case .vfx: L("production.department.vfx")
        case .editing: L("production.department.editing")
        case .music: L("production.department.music")
        case .stunts: L("production.department.stunts")
        case .transport: L("production.department.transport")
        case .catering: L("production.department.catering")
        }
    }
}

public enum CrewRole: String, Codable, Sendable, CaseIterable, Identifiable {
    case producer, executiveProducer = "executive_producer", lineProducer = "line_producer", director
    case ad1st = "ad_1st", ad2nd = "ad_2nd", dp, cameraOp = "camera_op", steadicamOp = "steadicam_op"
    case focusPuller = "focus_puller", dit, gaffer, bestBoyElectric = "best_boy_electric", keyGrip = "key_grip"
    case bestBoyGrip = "best_boy_grip", soundMixer = "sound_mixer", boomOp = "boom_op"
    case productionDesigner = "production_designer", artDirector = "art_director", setDecorator = "set_decorator"
    case costumeDesigner = "costume_designer", wardrobeSupervisor = "wardrobe_supervisor", makeupHead = "makeup_head"
    case hairStylist = "hair_stylist", sfxMakeup = "sfx_makeup", propMaster = "prop_master", propBuyer = "prop_buyer"
    case locationManager = "location_manager", locationScout = "location_scout", vfxSupervisor = "vfx_supervisor"
    case editor, colorist, composer, stuntCoordinator = "stunt_coordinator", transportCaptain = "transport_captain"
    case craftServices = "craft_services", scriptSupervisor = "script_supervisor", pa, other
    public var id: String { rawValue }

    /// Industry titles (as in the web client), kept in English like on real call sheets.
    public var title: String {
        switch self {
        case .producer: "Producer"
        case .executiveProducer: "Executive Producer"
        case .lineProducer: "Line Producer"
        case .director: "Director"
        case .ad1st: "1st AD"
        case .ad2nd: "2nd AD"
        case .dp: "DP"
        case .cameraOp: "Camera Operator"
        case .steadicamOp: "Steadicam Operator"
        case .focusPuller: "Focus Puller"
        case .dit: "DIT"
        case .gaffer: "Gaffer"
        case .bestBoyElectric: "Best Boy Electric"
        case .keyGrip: "Key Grip"
        case .bestBoyGrip: "Best Boy Grip"
        case .soundMixer: "Sound Mixer"
        case .boomOp: "Boom Operator"
        case .productionDesigner: "Production Designer"
        case .artDirector: "Art Director"
        case .setDecorator: "Set Decorator"
        case .costumeDesigner: "Costume Designer"
        case .wardrobeSupervisor: "Wardrobe Supervisor"
        case .makeupHead: "Head of Makeup"
        case .hairStylist: "Hair Stylist"
        case .sfxMakeup: "SFX Makeup"
        case .propMaster: "Prop Master"
        case .propBuyer: "Prop Buyer"
        case .locationManager: "Location Manager"
        case .locationScout: "Location Scout"
        case .vfxSupervisor: "VFX Supervisor"
        case .editor: "Editor"
        case .colorist: "Colorist"
        case .composer: "Composer"
        case .stuntCoordinator: "Stunt Coordinator"
        case .transportCaptain: "Transport Captain"
        case .craftServices: "Craft Services"
        case .scriptSupervisor: "Script Supervisor"
        case .pa: "PA"
        case .other: L("production.role.other")
        }
    }
}

public struct CrewMember: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var projectId: String
    public var name: String
    public var email: String?
    public var phone: String?
    public var department: CrewDepartment
    public var role: CrewRole
    public var customRoleTitle: String?
    public var dailyRate: Double?
    public var notes: String?

    public var roleTitle: String { customRoleTitle?.isEmpty == false ? customRoleTitle! : role.title }
}

public struct CrewDraft: Encodable, Sendable {
    public var name: String
    public var department: CrewDepartment
    public var role: CrewRole
    public var email: String?
    public var phone: String?
    public var customRoleTitle: String?
    public var dailyRate: Double?
    public var notes: String?

    public init(name: String, department: CrewDepartment, role: CrewRole, email: String? = nil, phone: String? = nil,
                customRoleTitle: String? = nil, dailyRate: Double? = nil, notes: String? = nil) {
        self.name = name
        self.department = department
        self.role = role
        self.email = email
        self.phone = phone
        self.customRoleTitle = customRoleTitle
        self.dailyRate = dailyRate
        self.notes = notes
    }

    public init(_ m: CrewMember) {
        self.init(name: m.name, department: m.department, role: m.role, email: m.email, phone: m.phone,
                  customRoleTitle: m.customRoleTitle, dailyRate: m.dailyRate, notes: m.notes)
    }

    // Empty optional strings are sent as absent (the server validates email format).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(department, forKey: .department)
        try c.encode(role, forKey: .role)
        func opt(_ v: String?, _ k: CodingKeys) throws { if let v, !v.trimmingCharacters(in: .whitespaces).isEmpty { try c.encode(v, forKey: k) } }
        try opt(email, .email); try opt(phone, .phone); try opt(customRoleTitle, .customRoleTitle); try opt(notes, .notes)
        if let dailyRate { try c.encode(dailyRate, forKey: .dailyRate) }
    }
    private enum CodingKeys: String, CodingKey { case name, department, role, email, phone, customRoleTitle, dailyRate, notes }
}

// MARK: - Schedule

public enum ShootDayStatus: String, Codable, Sendable, CaseIterable, Identifiable {
    case planned, confirmed, completed, cancelled
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .planned: L("production.day.planned")
        case .confirmed: L("production.day.confirmed")
        case .completed: L("production.day.completed")
        case .cancelled: L("production.cancelled")
        }
    }
}

public struct ScheduledScene: Codable, Sendable, Identifiable, Hashable {
    public struct SceneInfo: Codable, Sendable, Hashable {
        public var id: String
        public var name: String
        public var description: String?
        public var intExt: String?
        public var timeOfDay: String?
        public var estimatedDuration: Double?
    }
    public var id: String
    public var shootDayId: String
    public var sceneId: String
    public var estimatedMinutes: Int?
    public var sortOrder: Int
    public var scene: SceneInfo?
}

public struct ShootDay: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var projectId: String
    public var date: Date?
    public var dayNumber: Int
    public var unit: String?
    public var callTime: String?
    public var wrapTime: String?
    public var locationAddress: String?
    public var weather: String?
    public var notes: String?
    public var status: ShootDayStatus
    public var sortOrder: Int?
    public var shootDayScenes: [ScheduledScene]?

    public var scenes: [ScheduledScene] { (shootDayScenes ?? []).sorted { $0.sortOrder < $1.sortOrder } }
}

/// Fields for creating/updating a shoot day. `nil` = leave unchanged (update) / omit (create).
public struct ShootDayDraft: Encodable, Sendable {
    public var dayNumber: Int?
    public var date: Date?
    public var callTime: String?
    public var wrapTime: String?
    public var locationAddress: String?
    public var weather: String?
    public var notes: String?
    public var status: ShootDayStatus?

    public init(dayNumber: Int? = nil, date: Date? = nil, callTime: String? = nil, wrapTime: String? = nil,
                locationAddress: String? = nil, weather: String? = nil, notes: String? = nil, status: ShootDayStatus? = nil) {
        self.dayNumber = dayNumber
        self.date = date
        self.callTime = callTime
        self.wrapTime = wrapTime
        self.locationAddress = locationAddress
        self.weather = weather
        self.notes = notes
        self.status = status
    }
}

public struct AutoScheduleSuggestion: Decodable, Sendable {
    public struct Item: Decodable, Sendable, Hashable { public var sceneId: String; public var sceneName: String?; public var reason: String? }
    public var suggestedOrder: [Item]
    public var notes: String?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // LLM output: tolerate missing/malformed items.
        suggestedOrder = (try? c.decodeIfPresent([Item].self, forKey: .suggestedOrder)) ?? []
        notes = try? c.decodeIfPresent(String.self, forKey: .notes)
    }
    private enum CodingKeys: String, CodingKey { case suggestedOrder, notes }
}

public struct DayOutOfDays: Decodable, Sendable {
    public enum Status: String, Decodable, Sendable { case work = "W", startWork = "SW", workFinish = "WF", hold = "H" }
    public struct Day: Decodable, Sendable, Hashable { public var shootDayId: String; public var dayNumber: Int; public var status: Status }
    public struct Character: Decodable, Sendable, Identifiable { public var id: String; public var name: String; public var days: [Day] }
    public var characters: [Character]

    public init(characters: [Character] = []) { self.characters = characters }

    /// Column day numbers: union of the days present, sorted (as the web DOOD view).
    public var dayNumbers: [Int] { Array(Set(characters.flatMap { $0.days.map(\.dayNumber) })).sorted() }

    /// Days a character works (W, SW, WF; holds excluded).
    public static func workDays(_ c: Character) -> Int { c.days.filter { $0.status != .hold }.count }
}

// MARK: - Call sheets

public enum CallStatus: String, Codable, Sendable, CaseIterable, Identifiable {
    case expected, `in`, wrapped, cancelled
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .expected: L("production.call.expected")
        case .in: L("production.call.in")
        case .wrapped: L("production.call.wrapped")
        case .cancelled: L("production.cancelled")
        }
    }
}

public struct CallSheetEntry: Codable, Sendable, Identifiable, Hashable {
    public struct CharacterRef: Codable, Sendable, Hashable { public var id: String; public var name: String }
    public var id: String
    public var callSheetId: String
    public var crewMemberId: String?
    public var characterId: String?
    public var callTime: String?
    public var onSetTime: String?
    public var wrapTime: String?
    public var notes: String?
    public var status: CallStatus
    public var sortOrder: Int
    public var crewMember: CrewMember?
    public var character: CharacterRef?

    public var displayName: String { crewMember?.name ?? character?.name ?? "–" }
    public var subtitle: String {
        if let c = crewMember { return "\(c.department.title) · \(c.roleTitle)" }
        return character != nil ? L("production.call.character") : ""
    }
    public var isCast: Bool { characterId != nil }
}

public struct CallSheet: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var shootDayId: String
    public var projectId: String
    public var status: String
    public var generalNotes: String?
    public var crewCall: String?
    public var publishedAt: Date?
    public var entries: [CallSheetEntry]?

    public var isPublished: Bool { status == "published" }
}

public struct CallSheetEntryPatch: Encodable, Sendable {
    public var callTime: String?
    public var onSetTime: String?
    public var wrapTime: String?
    public var notes: String?
    public var status: CallStatus?
    public init(callTime: String? = nil, onSetTime: String? = nil, wrapTime: String? = nil, notes: String? = nil, status: CallStatus? = nil) {
        self.callTime = callTime
        self.onSetTime = onSetTime
        self.wrapTime = wrapTime
        self.notes = notes
        self.status = status
    }
}

// MARK: - API

public extension APIClient {
    func crew(projectId: String) async throws -> [CrewMember] { try await get("/api/projects/\(projectId)/crew") }
    func addCrew(projectId: String, _ draft: CrewDraft) async throws -> CrewMember { try await post("/api/projects/\(projectId)/crew", draft) }
    func updateCrew(_ id: String, _ draft: CrewDraft) async throws -> CrewMember { try await patch("/api/crew/\(id)", draft) }
    func deleteCrew(_ id: String) async throws { try await delete("/api/crew/\(id)") }

    func shootDays(projectId: String) async throws -> [ShootDay] { try await get("/api/projects/\(projectId)/shoot-days") }
    func addShootDay(projectId: String, _ draft: ShootDayDraft) async throws -> ShootDay { try await post("/api/projects/\(projectId)/shoot-days", draft) }
    func updateShootDay(_ id: String, _ draft: ShootDayDraft) async throws -> ShootDay { try await patch("/api/shoot-days/\(id)", draft) }
    func deleteShootDay(_ id: String) async throws { try await delete("/api/shoot-days/\(id)") }
    func scheduleScenes(_ sceneIds: [String], on dayId: String) async throws {
        struct Body: Encodable { let sceneIds: [String] }
        let _: JSONValue = try await post("/api/shoot-days/\(dayId)/scenes", Body(sceneIds: sceneIds))
    }
    func unscheduleScene(_ sceneId: String, from dayId: String) async throws {
        try await delete("/api/shoot-days/\(dayId)/scenes/\(sceneId)")
    }
    func autoSchedule(dayId: String) async throws -> AutoScheduleSuggestion {
        struct Empty: Encodable {}
        return try await post("/api/shoot-days/\(dayId)/auto-schedule", Empty())
    }
    func dayOutOfDays(projectId: String) async throws -> DayOutOfDays { try await get("/api/projects/\(projectId)/dood") }

    /// The day's call sheet, or nil if none has been generated yet.
    func callSheet(dayId: String) async throws -> CallSheet? {
        do { return try await get("/api/shoot-days/\(dayId)/call-sheet") } catch APIError.server(404, _, _) { return nil }
    }
    func generateCallSheet(dayId: String) async throws -> CallSheet {
        struct Empty: Encodable {}
        return try await post("/api/shoot-days/\(dayId)/call-sheet", Empty())
    }
    func updateCallSheet(_ id: String, generalNotes: String?, crewCall: String?) async throws {
        struct Body: Encodable { let generalNotes: String?; let crewCall: String? }
        let _: JSONValue = try await patch("/api/call-sheets/\(id)", Body(generalNotes: generalNotes, crewCall: crewCall))
    }
    func publishCallSheet(_ id: String) async throws {
        struct Empty: Encodable {}
        let _: JSONValue = try await post("/api/call-sheets/\(id)/publish", Empty())
    }
    func updateCallEntry(_ id: String, _ patch: CallSheetEntryPatch) async throws -> CallSheetEntry {
        try await self.patch("/api/call-sheet-entries/\(id)", patch)
    }
}
