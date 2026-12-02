import AppKit
import AVFoundation
import CoreText
import SparkKit

/// Renders an animatic to a QuickTime movie on this Mac: each shot image held for its
/// duration (H.264, 1280×720), cross-faded where the shot has a dissolve (same timing as the
/// player, `AnimaticSchedule.videoFrames`), with the radio play's lines mixed in at their
/// start times. Entirely local and free. (The server's `POST /projects/:id/render` renders the
/// timeline's shots and takes, not an animatic's stills; see `TimelineRenderSheet`.)
nonisolated enum AnimaticExporter {
    /// The picture for one schedule item (same order as `schedule.items`).
    struct Frame: @unchecked Sendable {   // CGImage is immutable
        var image: CGImage?
        var title: String

        init(image: NSImage?, title: String) {
            self.image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            self.title = title
        }

        init(cgImage: CGImage?, title: String) {
            self.image = cgImage
            self.title = title
        }
    }

    struct AudioClip: Sendable {
        var url: URL
        var start: Double
        var duration: Double
    }

    enum ExportError: Error, LocalizedError {
        case writer(String)
        var errorDescription: String? {
            switch self { case .writer(let s): L("animatic.export.writerFailed", s) }
        }
    }

    static let size = CGSize(width: 1280, height: 720)

    nonisolated static func export(schedule: AnimaticSchedule, frames: [Frame], audio: [AudioClip], fps: Int, to destination: URL,
                                   progress: @escaping @MainActor (Double) -> Void) async throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("spark-animatic-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let videoOnly = work.appendingPathComponent("video.mov")
        let total = try await writeVideo(schedule: schedule, frames: frames, fps: max(1, fps), to: videoOnly) { p in
            await progress(audio.isEmpty ? p : p * 0.6)
        }
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        guard !audio.isEmpty else {
            try FileManager.default.moveItem(at: videoOnly, to: destination)
            await progress(1)
            return
        }

        // Download the lines first; composing remote assets is unreliable.
        var local: [(URL, AudioClip)] = []
        for (i, clip) in audio.enumerated() {
            try Task.checkCancellation()
            let (data, _) = try await SecretSession.media.data(from: clip.url)
            let file = work.appendingPathComponent("a\(i).\(clip.url.pathExtension.isEmpty ? "mp3" : clip.url.pathExtension)")
            try data.write(to: file)
            local.append((file, clip))
            await progress(0.6 + 0.2 * Double(i + 1) / Double(audio.count))
        }

        let composition = AVMutableComposition()
        let timescale: CMTimeScale = 600
        let length = CMTime(seconds: total, preferredTimescale: timescale)
        let videoAsset = AVURLAsset(url: videoOnly)
        guard let sourceVideo = try await videoAsset.loadTracks(withMediaType: .video).first,
              let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw ExportError.writer(L("animatic.export.noTracks")) }
        let videoRange = try await sourceVideo.load(.timeRange)
        try videoTrack.insertTimeRange(videoRange, of: sourceVideo, at: .zero)
        for (file, clip) in local {
            let asset = AVURLAsset(url: file)
            guard let src = try await asset.loadTracks(withMediaType: .audio).first else { continue }
            let start = CMTime(seconds: clip.start, preferredTimescale: timescale)
            guard start < length else { continue }
            let available = try await asset.load(.duration)
            var take = CMTimeMinimum(available, CMTime(seconds: clip.duration > 0 ? clip.duration : available.seconds, preferredTimescale: timescale))
            take = CMTimeMinimum(take, length - start)
            try audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: take), of: src, at: start)
        }
        try Task.checkCancellation()
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw ExportError.writer(L("animatic.export.noSession"))
        }
        await progress(0.85)
        try await session.export(to: destination, as: .mov)
        await progress(1)
    }

    /// Writes the image track; returns the movie length in seconds.
    nonisolated static func writeVideo(schedule: AnimaticSchedule, frames: [Frame], fps: Int, to url: URL,
                                       progress: (Double) async -> Void) async throws -> Double {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            // Few, long frames: no B-frame reordering keeps seeking predictable in other players.
            AVVideoCompressionPropertiesKey: [AVVideoAllowFrameReorderingKey: false],
        ])
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
        try writer.start()
        writer.startSession(atSourceTime: .zero)

        let scale = CMTimeScale(fps)
        let plan = schedule.videoFrames(fps: fps)
        let blank = Frame(cgImage: nil, title: "")
        for (n, step) in plan.frames.enumerated() {
            try Task.checkCancellation()
            let incoming = frames.indices.contains(step.shot) ? frames[step.shot] : blank
            let outgoing = step.previous.map { frames.indices.contains($0) ? frames[$0] : blank }
            guard let buffer = render(incoming, over: outgoing, opacity: step.opacity) else { throw ExportError.writer(L("animatic.export.noBuffer")) }
            try await receiver.append(CVReadOnlyPixelBuffer(unsafeBuffer: buffer), with: CMTime(value: Int64(step.frame), timescale: scale))
            await progress(Double(n + 1) / Double(max(1, plan.frames.count)))
        }
        receiver.finish()
        writer.endSession(atSourceTime: CMTime(value: Int64(plan.totalFrames), timescale: scale))
        await writer.finishWriting()
        if writer.status != .completed { throw ExportError.writer(writer.error?.localizedDescription ?? L("animatic.export.status", String(writer.status.rawValue))) }
        return Double(plan.totalFrames) / Double(fps)
    }

    /// `frame` on its own, or (during a dissolve) drawn at `opacity` over `outgoing`. Both are
    /// full frames (letterbox included), like the player's stacked views.
    nonisolated private static func render(_ frame: Frame, over outgoing: Frame?, opacity: Double) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height), kCVPixelFormatType_32ARGB,
                            [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &pb)
        guard let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Int(size.width), height: Int(size.height),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
        else { return nil }
        guard let outgoing, opacity < 1 else {
            draw(frame, in: ctx)
            return pb
        }
        draw(outgoing, in: ctx)
        if opacity > 0 {
            ctx.saveGState()
            ctx.setAlpha(opacity)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            draw(frame, in: ctx)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        return pb
    }

    /// The image aspect-fit on black, or the shot title when there is no image.
    nonisolated private static func draw(_ frame: Frame, in ctx: CGContext) {
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        if let image = frame.image {
            let w = Double(image.width), h = Double(image.height)
            let s = min(size.width / w, size.height / h)
            let rect = CGRect(x: (size.width - w * s) / 2, y: (size.height - h * s) / 2, width: w * s, height: h * s)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: rect)
        } else {
            let font = CTFontCreateWithName("Helvetica Neue" as CFString, 48, nil)
            let text = NSAttributedString(string: frame.title, attributes: [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 0.7),
            ])
            let line = CTLineCreateWithAttributedString(text)
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            ctx.textPosition = CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2)
            CTLineDraw(line, ctx)
        }
    }
}
