import AVFoundation
import CoreGraphics
import UIKit

/// The real cover as a short still video, for the lock screen's
/// full-screen presentation (build 167, Excel 2026-12-23: "What
/// happened to full screen art?").
///
/// The lock screen goes full-screen only through the 3:4
/// animated-artwork key, which takes a video file. Tracks with a
/// real Apple animated cover already fill it. Every other track
/// used to fill it through the experimental Fluid still layer;
/// removing that layer in build 165 (Excel's order) also removed
/// full-screen art for those tracks, leaving the small square
/// card. This restores full-screen with NO generated art: the
/// track's own cover, centre crop-filled to 3:4 (and 1:1 for the
/// square key), encoded on the phone as one still frame repeated.
/// Nothing moves, nothing is downloaded, so Low Data / Data saver
/// / Moving-covers-off do not block it -- it is a static image
/// delivered through the only key the system honours full-screen.
///
/// Stored in Application Support (never purged, like the motion
/// cache): Caches files get cleared by iOS and the lock screen is
/// left pointing at a missing file.
enum CoverStillVideo {
    /// Local mp4 for this cover still, or nil when it cannot be
    /// written. Cached by key (one file per track and shape): the
    /// cover for a track never changes, so re-encoding on every
    /// play would only cost CPU.
    static func url(for still: UIImage, key: String) async -> URL? {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("cover-still", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Re-downloadable media must not ride in iCloud Backup.
        var backupValues = URLResourceValues()
        backupValues.isExcludedFromBackup = true
        var mutableDir = dir
        try? mutableDir.setResourceValues(backupValues)
        let dest = dir.appendingPathComponent(Self.filename(key))
        if FileManager.default.fileExists(atPath: dest.path),
           await AnimatedArtworkCache.playableVideo(dest) {
            return dest
        }
        try? FileManager.default.removeItem(at: dest)
        guard await Self.encode(still: still, to: dest),
              await AnimatedArtworkCache.playableVideo(dest) else {
            try? FileManager.default.removeItem(at: dest)
            return nil
        }
        return dest
    }

    /// The cover centre crop-filled to `aspect` (width/height:
    /// 1.0 square, 0.75 tall 3:4), rendered once in memory.
    /// Orientation-aware UIImage draw, so the still is upright
    /// exactly as the in-app cover shows it.
    static func still(for image: UIImage, aspect: CGFloat) -> UIImage? {
        let longSide: CGFloat = 1080
        let width = aspect >= 1 ? Int(longSide) : Int(longSide * aspect)
        let height = aspect >= 1 ? Int(longSide / aspect) : Int(longSide)
        guard image.cgImage != nil, width > 0, height > 0 else { return nil }
        let imgAspect = image.size.width / max(image.size.height, 1)
        let frameAspect = CGFloat(width) / CGFloat(height)
        var drawW: CGFloat, drawH: CGFloat
        if imgAspect > frameAspect {
            drawH = CGFloat(height)
            drawW = drawH * imgAspect
        } else {
            drawW = CGFloat(width)
            drawH = drawW / imgAspect
        }
        let x = (CGFloat(width) - drawW) / 2
        let y = (CGFloat(height) - drawH) / 2
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            image.draw(in: CGRect(x: x, y: y, width: drawW, height: drawH))
        }
    }

    private static func filename(_ key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return "cover-" + String(hash, radix: 16) + ".mp4"
    }

    /// One still frame repeated for 3s at 10fps, H.264. The file
    /// is tiny (a single keyframe plus near-identical repeats)
    /// and the lock screen shows it as a still image.
    private static func encode(still: UIImage, to dest: URL) async -> Bool {
        let width = Int(still.size.width)
        let height = Int(still.size.height)
        guard width > 0, height > 0 else { return false }
        return await Task.detached(priority: .utility) {
            guard let writer = try? AVAssetWriter(outputURL: dest, fileType: .mp4) else { return false }
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    // bundle 186: 1.2Mbps softened the still
                    AVVideoAverageBitRateKey: 2_500_000,
                    AVVideoMaxKeyFrameIntervalKey: 30,
                ],
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: width,
                    kCVPixelBufferHeightKey as String: height,
                ])
            guard writer.canAdd(input) else { return false }
            writer.add(input)
            guard writer.startWriting() else { return false }
            writer.startSession(atSourceTime: .zero)
            guard let buffer = Self.pixelBuffer(for: still, width: width, height: height) else { return false }
            let frames = 30
            let done: Bool = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                let queue = DispatchQueue(label: "themis.cover-still-video")
                var frame = 0
                var finished = false
                input.requestMediaDataWhenReady(on: queue) {
                    guard !finished else { return }
                    while input.isReadyForMoreMediaData, frame < frames {
                        let t = CMTime(value: CMTimeValue(frame), timescale: 10)
                        adaptor.append(buffer, withPresentationTime: t)
                        frame += 1
                    }
                    if frame >= frames {
                        finished = true
                        input.markAsFinished()
                        writer.finishWriting {
                            cont.resume(returning: writer.status == .completed)
                        }
                    }
                }
            }
            return done
        }.value
    }

    /// The still drawn into a BGRA pixel buffer. The still comes
    /// from `still(for:aspect:)` above (UIGraphicsImageRenderer),
    /// so it is upright and orientation-baked: draw its cgImage
    /// straight into the CGContext. UIKit drawing calls
    /// (UIColor.setFill / UIImage.draw) draw into UIKit's current
    /// context, which does not exist on this background thread --
    /// that mistake once produced solid-black lock-screen frames.
    private static func pixelBuffer(for image: UIImage, width: Int, height: Int) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                  kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let buffer = pb else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        guard let cg = image.cgImage else { return nil }
        ctx.setFillColor(UIColor.black.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
