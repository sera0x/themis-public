import AVFoundation
import CoreGraphics
import UIKit

/// Fluid artwork (from the spoti.pw / taurus mod): when a song has no
/// Apple animated cover, generate motion from its static cover instead
/// of leaving the lock screen still. A slow breathing zoom (and a small
/// drift) rendered into a short looping mp4, cached per album/track so
/// it is built once and reused. The motion returns to its start at the
/// end of the clip, so the loop is seamless.
enum FluidArtwork {
    private static let dir: URL = {
        // Application Support, not Caches: iOS purges Caches when storage
        // is tight, and a purged Fluid video leaves the lockscreen with
        // no tall video -- it falls back to a card. QKReign lost its
        // full-screen lockscreen this way.
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("fluid-art", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// A looping mp4 for this cover, or nil when it cannot be built.
    /// `aspect` is width/height (1.0 square, 0.75 tall 3:4).
    ///
    /// - One render at a time (a serial queue): two renders in parallel
    ///   fought over the one CPU and both came out slow.
    /// - De-duplicated per file: concurrent requests for the same file
    ///   share one in-flight render instead of each rendering it.
    /// - Aborted when a newer track is requested: a render whose
    ///   generation is no longer current stops at the next frame instead
    ///   of burning CPU on art nobody will see.
    /// - A file that FAILED to render is never retried in this session:
    ///   retrying it on every track change just re-burned the CPU.
    ///   (An aborted render is not a failure and is not recorded.)
    static func video(for image: UIImage, aspect: CGFloat, key: String) async -> URL? {
        let safe = key.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let name = "\(safe)-\(aspect == 1 ? "sq" : "tall").mp4"
        let url = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        // Scoped withLock (not lock/unlock): the manual pair warns in
        // async contexts, and this whole function is async. The
        // check-and-insert stays inside ONE withLock so two callers
        // racing the same file cannot both start a render for it: the
        // second finds the first one's task in inFlight and awaits it.
        // (The task body only touches the lock after this block returns
        // -- it suspends on the serial render first -- so creating the
        // task inside the lock cannot deadlock.)
        let task: Task<URL?, Never>? = lock.withLock {
            if failedNames.contains(name) { return nil }
            if let running = inFlight[name] { return running }
            generation += 1
            let myGeneration = generation
            let task = Task<URL?, Never> { [url] in
                let ok = await render(image: image, aspect: aspect, to: url) {
                    // Current while no newer request arrived.
                    lock.withLock { generation == myGeneration }
                }
                // Aborted is not failed: the newer track's render is the
                // one that matters, and this file may still be wanted later.
                let aborted = lock.withLock { generation != myGeneration }
                lock.withLock {
                    inFlight[name] = nil
                    if !ok, !aborted { failedNames.insert(name) }
                }
                return ok ? url : nil
            }
            inFlight[name] = task
            return task
        }
        guard let task else { return nil }
        return await task.value
    }

    private static let lock = NSLock()
    private static var inFlight: [String: Task<URL?, Never>] = [:]
    private static var failedNames = Set<String>()
    private static var generation = 0
    /// One render at a time: the heavy CoreGraphics + H.264 work runs
    /// on this serial queue, so a second render waits instead of
    /// fighting the first for the one CPU.
    private static let serial = DispatchQueue(label: "themis.fluidArtwork.render", qos: .utility)

    private static func render(image: UIImage, aspect: CGFloat, to url: URL,
                               isCurrent: @escaping @Sendable () -> Bool) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            serial.async {
                continuation.resume(returning: renderSync(image: image, aspect: aspect, to: url, isCurrent: isCurrent))
            }
        }
    }

    private static func renderSync(image: UIImage, aspect: CGFloat, to url: URL,
                                   isCurrent: () -> Bool) -> Bool {
        // 640 on the long side, 12 fps, 2.5 seconds (30 frames). A
        // breathing zoom (1.00 -> 1.12 -> 1.00) plus a drift that also
        // returns to zero, so the end frame matches the start frame and
        // the loop has no visible jump. A slow zoom does not need 24
        // fps; halving the frames halves the CoreGraphics + H.264 cost,
        // which is the bulk of the CPU the 07:27 background kill is
        // blamed on. The old 8% zoom over 3s was barely visible and
        // the 72-frame render was slow enough to be abandoned when the
        // user skipped tracks; this is clearly visible and renders
        // ~65% faster than the 24fps version.
        let longSide: CGFloat = 640
        let width = aspect >= 1 ? Int(longSide) : Int(longSide * aspect)
        let height = aspect >= 1 ? Int(longSide / aspect) : Int(longSide)
        let fps = 12
        let seconds = 2.5
        let frameCount = Int(Double(fps) * seconds)
        let bitrate = 1_200_000

        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bitrate],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        guard let cg = image.cgImage else { return false }
        var ok = true
        for frame in 0..<frameCount {
            // A newer track was requested: stop now instead of burning
            // CPU on art nobody will see. The partial file is removed
            // by the guard below, like any failed render.
            guard isCurrent() else { ok = false; break }
            let t = Double(frame) / Double(max(frameCount - 1, 1))
            // Breathing zoom + drift, both back to zero at t == 1.
            let scale = 1.0 + 0.12 * sin(Double.pi * t)
            let drift = 14.0 * sin(2 * Double.pi * t)
            guard let pool = adaptor.pixelBufferPool else { ok = false; break }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                  let buffer else { ok = false; break }
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { ok = false; break }
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            guard let ctx = CGContext(
                data: base, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { ok = false; break }
            // Fill, then draw the cover scaled about the centre with
            // the drift, so the image always covers the frame.
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let imgAspect = CGFloat(cg.width) / CGFloat(cg.height)
            let frameAspect = CGFloat(width) / CGFloat(height)
            var drawW: CGFloat, drawH: CGFloat
            if imgAspect > frameAspect {
                drawH = CGFloat(height) * CGFloat(scale)
                drawW = drawH * imgAspect
            } else {
                drawW = CGFloat(width) * CGFloat(scale)
                drawH = drawW / imgAspect
            }
            let x = (CGFloat(width) - drawW) / 2 + CGFloat(drift)
            let y = (CGFloat(height) - drawH) / 2
            ctx.draw(cg, in: CGRect(x: x, y: y, width: drawW, height: drawH))
            let pts = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
            // The writer can fail mid-render (disk full, codec error):
            // spinning here forever on an input that will never be ready
            // used to wedge the render. Bail out when the writer is no
            // longer writing, and cap the wait at ~10s either way.
            var spins = 0
            while !input.isReadyForMoreMediaData {
                if writer.status != .writing { ok = false; break }
                if spins > 5000 { ok = false; break }
                spins += 1
                Thread.sleep(forTimeInterval: 0.002)
            }
            guard ok else { break }
            if !adaptor.append(buffer, withPresentationTime: pts) { ok = false; break }
        }
        input.markAsFinished()
        let sema = DispatchSemaphore(value: 0)
        writer.finishWriting { sema.signal() }
        sema.wait()
        guard ok, writer.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        return true
    }
}
