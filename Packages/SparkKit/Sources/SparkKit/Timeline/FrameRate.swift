import Foundation

/// A frame rate as an exact rational: `num/den` frames per second. 23.976 is 24000/1001 and
/// 29.97 is 30000/1001; neither is ever held as a decimal, because a film counted with 23.976
/// (or, worse, 23.98) drifts away from its frames. Times on the timeline are seconds; a frame
/// number is `seconds × num / den` and a frame's time is `frame × den / num`.
///
/// The same rates and the same math as the server's `lib/frame-rate.ts`.
public struct FrameRate: Hashable, Sendable, Codable, Identifiable {
    public var num: Int
    public var den: Int

    public init(num: Int, den: Int = 1) {
        self.num = max(1, num)
        self.den = max(1, den)
    }

    public var id: String { "\(num)/\(den)" }

    public static let fps24 = FrameRate(num: 24)

    /// The rates a project can have, slowest first.
    public static let all: [FrameRate] = [
        FrameRate(num: 24000, den: 1001), .fps24, FrameRate(num: 25), FrameRate(num: 30000, den: 1001),
        FrameRate(num: 30), FrameRate(num: 50), FrameRate(num: 60),
    ]

    /// The frames counted per second of timecode: 24 at 23.976, 30 at 29.97.
    public var timebase: Int { Int((Double(num) / Double(den)).rounded()) }

    /// An NTSC rate (…/1001).
    public var isNTSC: Bool { den == 1001 }

    /// `24`, `23,976`, `29,97`: the rate's name, with the region's decimal mark.
    public var label: String {
        if den == 1 { return String(num) }
        let value = Double(num) / Double(den)
        // 23.976 has three decimals by convention, 29.97 and 59.94 two.
        let digits = num == 24000 && den == 1001 ? 3 : 2
        return Localization.number(value, fractionDigits: digits...digits)
    }

    /// "23,976 bilder/s" ("23.976 fps").
    public var title: String { L("frameRate.title", label) }

    /// The rate read out: "23,976 bilder per sekund".
    public var spoken: String { L("frameRate.spoken", label) }

    // MARK: Frame math

    /// The frame `seconds` falls in (a hair of tolerance, so 0.5 s at 24 is frame 12 and the
    /// time of frame k is in frame k).
    public func frameIndex(_ seconds: Double) -> Int {
        Int((max(0, seconds) * Double(num) / Double(den) + 1e-6).rounded(.down))
    }

    /// The frame nearest `seconds`.
    public func nearestFrame(_ seconds: Double) -> Int {
        Int((max(0, seconds) * Double(num) / Double(den)).rounded())
    }

    /// The time of frame `frame`, in seconds.
    public func seconds(ofFrame frame: Int) -> Double {
        Double(frame) * Double(den) / Double(num)
    }

    /// One frame, in seconds.
    public var frameDuration: Double { Double(den) / Double(num) }

    /// `seconds` on the nearest frame boundary (a shot's length is whole frames).
    public func snapped(_ seconds: Double) -> Double {
        self.seconds(ofFrame: nearestFrame(seconds))
    }
}

/// A frame size in pixels.
public struct FrameSize: Hashable, Sendable, Identifiable {
    public var title: String
    public var width: Int
    public var height: Int
    public var id: String { "\(width)x\(height)" }

    public init(title: String? = nil, width: Int, height: Int) {
        self.title = title ?? "\(width)×\(height)"
        self.width = width
        self.height = height
    }

    /// The sizes a project can have: the render sheet's four, and vertical 1080×1920.
    public static var all: [FrameSize] { [
        FrameSize(title: "720p", width: 1280, height: 720),
        FrameSize(title: "1080p", width: 1920, height: 1080),
        FrameSize(title: "2K", width: 2560, height: 1440),
        FrameSize(title: "4K", width: 3840, height: 2160),
        FrameSize(title: L("frameSize.vertical1080p"), width: 1080, height: 1920),
    ] }

    public static var hd: FrameSize { all[1] }

    /// "1080p (1920×1080)".
    public var menuTitle: String { "\(title) (\(width)×\(height))" }
    public var spoken: String { L("frameSize.spoken", title, Localization.number(Double(width)), Localization.number(Double(height))) }

    public static func == (a: FrameSize, b: FrameSize) -> Bool { a.width == b.width && a.height == b.height }
    public func hash(into hasher: inout Hasher) { hasher.combine(width); hasher.combine(height) }
}

/// A project's format: the frame rate and frame size its timecode, frame stepping, render and
/// exports use. A project that has never set one (and every project on a server from before
/// the setting) is 24 fps, 1920×1080.
public struct ProjectFormat: Hashable, Sendable {
    public var rate: FrameRate
    public var size: FrameSize

    public init(rate: FrameRate = .fps24, size: FrameSize = .hd) {
        self.rate = rate
        self.size = size
    }

    public static let standard = ProjectFormat()

    /// From the server's columns; missing or impossible values are the defaults. A size the
    /// app does not list keeps its numbers (and is shown as "1234×567").
    public init(fpsNum: Int?, fpsDen: Int?, frameWidth: Int?, frameHeight: Int?) {
        if let fpsNum, let fpsDen, fpsNum > 0, fpsDen > 0 {
            rate = FrameRate(num: fpsNum, den: fpsDen)
        } else {
            rate = .fps24
        }
        if let frameWidth, let frameHeight, frameWidth > 0, frameHeight > 0 {
            size = FrameSize.all.first { $0.width == frameWidth && $0.height == frameHeight }
                ?? FrameSize(width: frameWidth, height: frameHeight)
        } else {
            size = .hd
        }
    }

    /// The rates to offer: the supported ones, and the project's own if it is another.
    public var rateChoices: [FrameRate] { FrameRate.all.contains(rate) ? FrameRate.all : FrameRate.all + [rate] }
    public var sizeChoices: [FrameSize] { FrameSize.all.contains(size) ? FrameSize.all : FrameSize.all + [size] }

    /// "23,976 bilder/s · 1080p (1920×1080)".
    public var summary: String { "\(rate.title) · \(size.menuTitle)" }

    /// For the agent API (`status.get`, `projects.list`, `projects.open`): `frameRate` as an
    /// exact rational with its name, and `resolution`. Read-only there.
    public var agentFields: [String: JSONValue] {
        [
            "frameRate": .object(["num": .number(Double(rate.num)), "den": .number(Double(rate.den)),
                                  "label": .string(rate.label.replacingOccurrences(of: ",", with: "."))]),
            "resolution": .object(["width": .number(Double(size.width)), "height": .number(Double(size.height))]),
        ]
    }
}

/// `PATCH /api/projects/:id` with the format (the rate and the size are each sent as a pair).
public struct ProjectFormatPatch: Encodable, Sendable, Equatable {
    public var fpsNum: Int
    public var fpsDen: Int
    public var frameWidth: Int
    public var frameHeight: Int

    public init(_ format: ProjectFormat) {
        fpsNum = format.rate.num
        fpsDen = format.rate.den
        frameWidth = format.size.width
        frameHeight = format.size.height
    }
}

public extension Project {
    var format: ProjectFormat { ProjectFormat(fpsNum: fpsNum, fpsDen: fpsDen, frameWidth: frameWidth, frameHeight: frameHeight) }
}

public extension ProjectDetail {
    var format: ProjectFormat {
        get { ProjectFormat(fpsNum: fpsNum, fpsDen: fpsDen, frameWidth: frameWidth, frameHeight: frameHeight) }
        set {
            fpsNum = newValue.rate.num
            fpsDen = newValue.rate.den
            frameWidth = newValue.size.width
            frameHeight = newValue.size.height
        }
    }
}

public extension APIClient {
    /// Saves the project's frame rate and frame size (owners and editors). The server tells
    /// the project's other clients (`project:updated`).
    @discardableResult
    func setProjectFormat(_ format: ProjectFormat, projectId: String) async throws -> Project {
        try await patch("/api/projects/\(projectId)", ProjectFormatPatch(format))
    }
}
