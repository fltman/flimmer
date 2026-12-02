import Foundation

// MARK: - Location scouts (§8)

public struct GPSCoordinates: Codable, Sendable, Hashable {
    public var lat: Double
    public var lng: Double
    public init(lat: Double, lng: Double) { self.lat = lat; self.lng = lng }
}

public struct ScoutReport: Decodable, Sendable, Identifiable, Hashable {
    public enum Status: String, Codable, Sendable, CaseIterable {
        case draft, submitted, approved, rejected

        public var title: String {
            switch self {
            case .draft: L("scoutStatus.draft")
            case .submitted: L("scoutStatus.submitted")
            case .approved: L("scoutStatus.approved")
            case .rejected: L("scoutStatus.rejected")
            }
        }
    }

    public var id: String
    public var locationId: String
    public var projectId: String
    public var status: Status
    public var visitDate: Date?
    public var address: String?
    public var gpsCoordinates: GPSCoordinates?
    public var photoAssetIds: [String]?
    public var parkingNotes: String?
    public var powerNotes: String?
    public var soundNotes: String?
    public var lightNotes: String?
    public var permitRequired: Bool?
    public var permitNotes: String?
    public var estimatedCost: Double?
    public var pros: String?
    public var cons: String?
    public var overallRating: Int?
    public var notes: String?
    public var approvedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date?

    public var photos: [String] { photoAssetIds ?? [] }
}

/// Editable fields of a scout report. Empty strings are sent as `""` (the server's Zod
/// schema rejects `null`), `nil` values are left out.
public struct ScoutReportDraft: Encodable, Sendable, Hashable {
    public var visitDate: Date?
    public var address: String
    public var gpsCoordinates: GPSCoordinates?
    public var photoAssetIds: [String]
    public var parkingNotes: String
    public var powerNotes: String
    public var soundNotes: String
    public var lightNotes: String
    public var permitRequired: Bool
    public var permitNotes: String
    public var estimatedCost: Double?
    public var pros: String
    public var cons: String
    /// 1–5; 0 means "not rated" and is not sent.
    public var overallRating: Int
    public var notes: String

    public init(visitDate: Date? = nil, address: String = "", gpsCoordinates: GPSCoordinates? = nil,
                photoAssetIds: [String] = [], parkingNotes: String = "", powerNotes: String = "",
                soundNotes: String = "", lightNotes: String = "", permitRequired: Bool = false,
                permitNotes: String = "", estimatedCost: Double? = nil, pros: String = "", cons: String = "",
                overallRating: Int = 0, notes: String = "") {
        self.visitDate = visitDate; self.address = address; self.gpsCoordinates = gpsCoordinates
        self.photoAssetIds = photoAssetIds; self.parkingNotes = parkingNotes; self.powerNotes = powerNotes
        self.soundNotes = soundNotes; self.lightNotes = lightNotes; self.permitRequired = permitRequired
        self.permitNotes = permitNotes; self.estimatedCost = estimatedCost; self.pros = pros; self.cons = cons
        self.overallRating = overallRating; self.notes = notes
    }

    public init(_ r: ScoutReport) {
        self.init(visitDate: r.visitDate, address: r.address ?? "", gpsCoordinates: r.gpsCoordinates,
                  photoAssetIds: r.photos, parkingNotes: r.parkingNotes ?? "", powerNotes: r.powerNotes ?? "",
                  soundNotes: r.soundNotes ?? "", lightNotes: r.lightNotes ?? "", permitRequired: r.permitRequired ?? false,
                  permitNotes: r.permitNotes ?? "", estimatedCost: r.estimatedCost, pros: r.pros ?? "", cons: r.cons ?? "",
                  overallRating: r.overallRating ?? 0, notes: r.notes ?? "")
    }

    enum CodingKeys: String, CodingKey {
        case visitDate, address, gpsCoordinates, photoAssetIds, parkingNotes, powerNotes, soundNotes, lightNotes
        case permitRequired, permitNotes, estimatedCost, pros, cons, overallRating, notes
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        // Zod's `datetime()` wants UTC with a `Z`, which `.iso8601` produces.
        if let visitDate { try c.encode(visitDate.ISO8601Format(), forKey: .visitDate) }
        try c.encode(address, forKey: .address)
        try c.encodeIfPresent(gpsCoordinates, forKey: .gpsCoordinates)
        try c.encode(photoAssetIds, forKey: .photoAssetIds)
        try c.encode(parkingNotes, forKey: .parkingNotes)
        try c.encode(powerNotes, forKey: .powerNotes)
        try c.encode(soundNotes, forKey: .soundNotes)
        try c.encode(lightNotes, forKey: .lightNotes)
        try c.encode(permitRequired, forKey: .permitRequired)
        try c.encode(permitNotes, forKey: .permitNotes)
        try c.encodeIfPresent(estimatedCost, forKey: .estimatedCost)
        try c.encode(pros, forKey: .pros)
        try c.encode(cons, forKey: .cons)
        if (1...5).contains(overallRating) { try c.encode(overallRating, forKey: .overallRating) }
        try c.encode(notes, forKey: .notes)
    }
}

public extension APIClient {
    /// Newest first.
    func scoutReports(locationId: String) async throws -> [ScoutReport] {
        try await get("/api/locations/\(locationId)/scouts")
    }

    func createScoutReport(locationId: String, projectId: String, _ draft: ScoutReportDraft) async throws -> ScoutReport {
        struct Body: Encodable {
            let projectId: String; let draft: ScoutReportDraft
            func encode(to encoder: Encoder) throws {
                try draft.encode(to: encoder)
                enum K: String, CodingKey { case projectId }
                var c = encoder.container(keyedBy: K.self)
                try c.encode(projectId, forKey: .projectId)
            }
        }
        return try await post("/api/locations/\(locationId)/scouts", Body(projectId: projectId, draft: draft))
    }

    func updateScoutReport(_ id: String, _ draft: ScoutReportDraft) async throws -> ScoutReport {
        try await patch("/api/scout-reports/\(id)", draft)
    }

    func setScoutReportStatus(_ id: String, _ status: ScoutReport.Status) async throws -> ScoutReport {
        switch status {
        case .approved: return try await post("/api/scout-reports/\(id)/approve")
        case .rejected: return try await post("/api/scout-reports/\(id)/reject")
        case .draft, .submitted:
            struct Body: Encodable { let status: ScoutReport.Status }
            return try await patch("/api/scout-reports/\(id)", Body(status: status))
        }
    }

    func deleteScoutReport(_ id: String) async throws { try await delete("/api/scout-reports/\(id)") }
}
