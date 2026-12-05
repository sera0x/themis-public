import AVFoundation
import CoreGraphics
import UIKit

/// A Fluid still as a short video file (1.17dp): the lock screen goes
/// full-screen only through the 3:4 animated-artwork key, which takes a
/// video file -- but the video here is ONE still frame repeated, no
/// motion at all. The user does not want Fluid motion (deleted in
/// 1.17dg); this is the still image delivered through the only key the
/// system honours full-screen. Stored in Application Support (never
/// purged, like the motion cache): the Dec 2 full-screen Fluid broke
/// because the videos lived in Caches/fluid-art/ and iOS cleared them.
enum FluidStillVideo {
    /// Local mp4 for this still, or nil when it cannot be written.
    /// Cached by key (one file per track): re-encoding the same still
    /// on every track start would cost CPU each time, and the still
    /// for a track never changes.
    static func url(for still: UIImage, key: String) async -> URL? {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("fluid-art", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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

    private static func filename(_ key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return "fluid-" + String(hash, radix: 16) + ".mp4"
    }

    /// One still frame repeated for 3s at 10fps, H.264. The file is
    /// tiny (a single keyframe plus near-identical repeats) and the
    /// lock screen shows it as a still image.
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
                    AVVideoAverageBitRateKey: 1_200_000,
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
                let queue = DispatchQueue(label: "themis.fluid-still-video")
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

    /// The still drawn into a BGRA pixel buffer. UIImage.draw applies
    /// the image orientation, so the frame is upright (1.17dn).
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
        UIColor.black.setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
