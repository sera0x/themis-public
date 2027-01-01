import SwiftUI
import UIKit
import ImageIO

/// Small memory + disk cache for cover art. Covers are the heaviest thing the
/// app draws and the server already renders them square and cached, so a miss
/// costs one request and a hit costs nothing.
///
/// (10WH) Decode buckets + byte cap. A 44pt row used to decode the whole
/// 480x360 hqdefault (0.66 MiB) to show 132px of it (0.07 MiB), and the
/// memory cache was count-capped only (220 entries, no byte cap, no cost
/// passed to NSCache): 220 row covers alone were ~145 MiB resident, which
/// on a small-RAM phone is a jetsam waiting for a long Liked Songs scroll.
/// Now a caller that knows its display size asks for a bucket: the image
/// is decoded by ImageIO at thumbnail size (never a full-size bitmap),
/// bar-trimmed, centre-cropped to the display aspect -- the same pixels
/// scaledToFill would have shown, without storing the off-frame rest --
/// and cached under url+bucket+aspect with its real byte cost, under a
/// totalCostLimit. Callers that need the real pixels (lockscreen,
/// animated-art poster, share card) pass no bucket and get exactly the
/// old full-size image. The disk cache still holds one full copy per
/// URL, so a row load primes the hero and a bucket change never
/// re-downloads; bucketed loads never overwrite that full copy with a
/// small one.
final class ImageStore: @unchecked Sendable {
    static let shared = ImageStore()

    /// Long-side pixel buckets, fine at row sizes where most covers live,
    /// coarse at hero sizes where one image is on screen. A display size
    /// rounds UP to the next bucket, so a bucket is never upscaled.
    static let buckets = [96, 128, 144, 192, 256, 320, 384, 480, 640, 768, 1024, 1280]

    /// 32 MiB on <=3 GiB phones, 48 MiB above that. NSCache also purges
    /// itself under memory pressure; the cap is what stops a 1,000-like
    /// scroll from growing the cache to jetsam size before that.
    static var byteCap: Int {
        let mib = ProcessInfo.processInfo.physicalMemory <= 3 << 30 ? 32 : 48
        return mib * 1024 * 1024
    }

    /// The bucket for a view of `size` points on a `scale` display.
    static func bucket(forDisplaySize size: CGSize, scale: CGFloat) -> Int {
        let needed = Int((max(size.width, size.height) * scale).rounded(.up))
        return buckets.first { $0 >= needed } ?? buckets[buckets.count - 1]
    }

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession
    private let directory: URL

    private init() {
        memory.countLimit = 220
        memory.totalCostLimit = Self.byteCap
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
        // Caches/ is purged by iOS when storage is tight, so covers
        // kept re-downloading on every app launch. Application Support
        // is not purged: once a cover is saved it stays saved.
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("art", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Memory-cache key. The same URL at row size and hero size is two
    /// entries with two costs; the full-size entry is bucket 0.
    private static func memoryKey(_ url: URL, bucket: Int?, aspect: CGFloat?) -> NSString {
        let aspectKey = aspect.map { Int(($0 * 20).rounded()) } ?? 0
        return "\(url.absoluteString)|\(bucket ?? 0)|\(aspectKey)" as NSString
    }

    /// Resident bytes of a decoded image, for NSCache cost. Without a
    /// cost NSCache treats every entry as free and totalCostLimit
    /// never binds -- that was the old bug.
    private static func cost(of image: UIImage) -> Int {
        if let cg = image.cgImage {
            return cg.bytesPerRow * cg.height
        }
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        return Int(pixels) * 4
    }

    private func store(_ image: UIImage, for url: URL, bucket: Int?, aspect: CGFloat?) {
        memory.setObject(image, forKey: Self.memoryKey(url, bucket: bucket, aspect: aspect),
                         cost: Self.cost(of: image))
    }

    /// The image already on the device for this URL, if any. Checks
    /// memory then disk and never touches the network, so it is safe to
    /// call on the tap path: a miss returns nil instead of a download.
    /// A bucketed call decodes only the bucket from the disk copy.
    func cachedImage(for url: URL?, bucket: Int? = nil, aspect: CGFloat? = nil) -> UIImage? {
        guard let url else { return nil }
        if let cached = memory.object(forKey: Self.memoryKey(url, bucket: bucket, aspect: aspect)) {
            return cached
        }
        let file = directory.appendingPathComponent(Self.key(url))
        guard let data = try? Data(contentsOf: file),
              let image = Self.decode(data, bucket: bucket, aspect: aspect).image else { return nil }
        store(image, for: url, bucket: bucket, aspect: aspect)
        return image
    }

    /// Fetch a URL into the cache in the background, for a screen that is
    /// about to need it (the lyrics picker warming the cover while the
    /// user picks lines). Fire and forget.
    func warm(_ url: URL?, bucket: Int? = nil, aspect: CGFloat? = nil) {
        guard let url else { return }
        Task { _ = await self.image(for: url, bucket: bucket, aspect: aspect) }
    }

    /// Trim near-black borders (the letterbox bars baked into YouTube
    /// thumbnails) and center-crop to square. A cover that is already
    /// square with no black border comes back unchanged.
    nonisolated static func barTrimmed(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return image }
        guard let ctx = CGContext(data: nil, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = ctx.data else { return image }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)
        // A pixel is "content" when it is neither near-black nor
        // near-white. Sample across each row/column: a letterbox bar or
        // a white frame is one flat colour across its whole span, so
        // trimming both colours removes black bars and white frames.
        // Real artwork has non-border pixels in every row/column, so
        // it is never trimmed away.
        let samples = 16
        func isContent(_ o: Int) -> Bool {
            let r = bytes[o], g = bytes[o + 1], b = bytes[o + 2]
            let nearBlack = r <= 24 && g <= 24 && b <= 24
            let nearWhite = r >= 231 && g >= 231 && b >= 231
            return !nearBlack && !nearWhite
        }
        func rowHasContent(_ y: Int) -> Bool {
            for i in 0..<samples {
                let x = min(w - 1, i * w / samples)
                if isContent((y * w + x) * 4) { return true }
            }
            return false
        }
        func colHasContent(_ x: Int) -> Bool {
            for i in 0..<samples {
                let y = min(h - 1, i * h / samples)
                if isContent((y * w + x) * 4) { return true }
            }
            return false
        }
        var top = 0
        while top < h && !rowHasContent(top) { top += 1 }
        var bottom = h - 1
        while bottom > top && !rowHasContent(bottom) { bottom -= 1 }
        var left = 0
        while left < w && !colHasContent(left) { left += 1 }
        var right = w - 1
        while right > left && !colHasContent(right) { right -= 1 }
        // Nothing but black: leave it alone rather than cropping to nothing.
        guard bottom > top, right > left else { return image }
        // (du/155) Trim the bars only — do NOT force a square. The old
        // code took min(w,h) and cut a centered square, so a wide cover
        // lost its edges (the "still art is cropped" report). Keep the
        // natural aspect; the player letterboxes with scaledToFit.
        let cw = right - left + 1, ch = bottom - top + 1
        guard cw != w || ch != h || left != 0 || top != 0,
              let cropped = cg.cropping(to: CGRect(x: left, y: top, width: cw, height: ch)) else {
            return image
        }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }

    // MARK: - Decode

    /// What a decode may write back to the one-full-copy disk cache.
    private enum Persist {
        /// Disk read at bucket size: never touch the full copy.
        case none
        /// Disk read at full size: re-save the bar-trimmed repair.
        case repairIfTrimmed
        /// Network fetch at bucket size: save the original bytes only
        /// when no full copy exists yet, so the hero still gets full
        /// pixels later (its full-size read trims the bars then).
        /// `overwrite` is for a disk copy that failed to decode:
        /// without it that corrupt file would force a re-download on
        /// every load, forever.
        case originalIfAbsent(overwrite: Bool)
        /// Network fetch at full size: the old behaviour, trimmed JPEG.
        case trimmedOrOriginal
    }

    /// Decode `data` at `bucket` (nil = full size, the old path) and
    /// apply the disk-write rule. Runs off the main thread: a row
    /// scrolling into view must not decode on the scroll thread.
    nonisolated private static func decodeAndPersist(_ data: Data, file: URL,
                                                     bucket: Int?, aspect: CGFloat?,
                                                     persist: Persist) -> UIImage? {
        let decoded = decode(data, bucket: bucket, aspect: aspect)
        guard let image = decoded.image else { return nil }
        switch persist {
        case .none:
            break
        case .repairIfTrimmed:
            if decoded.trimmed, let fixed = image.jpegData(compressionQuality: 0.92) {
                try? fixed.write(to: file, options: .atomic)
            }
        case .originalIfAbsent(let overwrite):
            if overwrite || !FileManager.default.fileExists(atPath: file.path) {
                try? data.write(to: file, options: .atomic)
            }
        case .trimmedOrOriginal:
            if let fixed = image.jpegData(compressionQuality: 0.92) {
                try? fixed.write(to: file, options: .atomic)
            } else {
                try? data.write(to: file, options: .atomic)
            }
        }
        return image
    }

    /// `trimmed` says barTrimmed actually cut something (the disk
    /// repair signal the full-size path has always used).
    nonisolated private static func decode(_ data: Data, bucket: Int?,
                                           aspect: CGFloat?) -> (image: UIImage?, trimmed: Bool) {
        guard let bucket else {
            guard let raw = UIImage(data: data) else { return (nil, false) }
            let image = barTrimmed(raw)
            return (image, image !== raw)
        }
        if let thumb = thumbnail(data, bucket: bucket, aspect: aspect) {
            let trimmed = barTrimmed(thumb)
            return (croppedAndResized(trimmed, bucket: bucket, aspect: aspect), trimmed !== thumb)
        }
        // ImageIO could not thumbnail it (odd format): fall back to a
        // full decode, then crop/resize down to the bucket. Same
        // picture, just a transient full bitmap for that one cover.
        guard let raw = UIImage(data: data) else { return (nil, false) }
        let trimmed = barTrimmed(raw)
        return (croppedAndResized(trimmed, bucket: bucket, aspect: aspect), trimmed !== raw)
    }

    /// ImageIO thumbnail decode: the decoder itself downsamples, so no
    /// full-size bitmap ever exists for a bucketed cover. The
    /// intermediate size is sized so that after bar-trim and the
    /// aspect crop, at least `bucket` pixels remain on the long side
    /// (hqdefault's letterbox bars eat a quarter of its height, hence
    /// the 4/3 allowance on near-4:3 sources) -- then croppedAndResized
    /// takes it to exactly the bucket.
    nonisolated private static func thumbnail(_ data: Data, bucket: Int, aspect: CGFloat?) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var intermediate = bucket * 2
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?,
           let width = (props[kCGImagePropertyPixelWidth as String] as? NSNumber)?.doubleValue,
           let height = (props[kCGImagePropertyPixelHeight as String] as? NSNumber)?.doubleValue,
           width > 0, height > 0 {
            let targetAspect = Double(clampedAspect(aspect) ?? CGFloat(width / height))
            // Long side of the aspect crop, in source pixels.
            let cropLong = width / height > targetAspect
                ? height * max(targetAspect, 1)
                : width * max(1 / targetAspect, 1)
            var needed = Double(bucket) * max(width, height) / cropLong
            if width / height < 1.5 { needed *= 4.0 / 3.0 }
            intermediate = Int(min(max(needed.rounded(.up), Double(bucket)), 1600))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: intermediate,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    nonisolated private static func clampedAspect(_ aspect: CGFloat?) -> CGFloat? {
        guard let aspect, aspect.isFinite, aspect > 0 else { return nil }
        return min(max(aspect, 0.2), 5)
    }

    /// Centre-crop to the display aspect (what scaledToFill shows) and
    /// resize down to the bucket. Never upscales: a source smaller
    /// than the bucket stays its own size, as it did before.
    nonisolated private static func croppedAndResized(_ image: UIImage, bucket: Int,
                                                      aspect: CGFloat?) -> UIImage {
        var result = image
        if let aspect = clampedAspect(aspect), let cg = result.cgImage {
            let w = CGFloat(cg.width), h = CGFloat(cg.height)
            if abs(w / h - aspect) / aspect > 0.01 {
                let cropW = min(w, h * aspect)
                let cropH = min(h, w / aspect)
                let rect = CGRect(x: (w - cropW) / 2, y: (h - cropH) / 2,
                                  width: cropW.rounded(.down), height: cropH.rounded(.down))
                if rect.width >= 1, rect.height >= 1, let cropped = cg.cropping(to: rect) {
                    result = UIImage(cgImage: cropped, scale: result.scale,
                                     orientation: result.imageOrientation)
                }
            }
        }
        guard let cg = result.cgImage else { return result }
        let longSide = max(cg.width, cg.height)
        guard longSide > bucket else { return result }
        let factor = CGFloat(bucket) / CGFloat(longSide)
        let newW = max(1, Int((CGFloat(cg.width) * factor).rounded()))
        let newH = max(1, Int((CGFloat(cg.height) * factor).rounded()))
        guard let ctx = CGContext(data: nil, width: newW, height: newH,
                                  bitsPerComponent: 8, bytesPerRow: newW * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return result
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        guard let resized = ctx.makeImage() else { return result }
        return UIImage(cgImage: resized, scale: result.scale, orientation: result.imageOrientation)
    }

    func image(for url: URL?, bucket: Int? = nil, aspect: CGFloat? = nil) async -> UIImage? {
        guard let url else { return nil }
        if let cached = memory.object(forKey: Self.memoryKey(url, bucket: bucket, aspect: aspect)) {
            return cached
        }
        let file = directory.appendingPathComponent(Self.key(url))
        var diskCorrupt = false
        if let data = try? Data(contentsOf: file) {
            // Decode off the caller's thread (rows call this from the
            // scroll thread). A corrupt disk copy falls through to the
            // network, as before.
            let persist: Persist = bucket == nil ? .repairIfTrimmed : .none
            let loaded = await Task.detached(priority: .userInitiated) {
                Self.decodeAndPersist(data, file: file, bucket: bucket,
                                      aspect: aspect, persist: persist)
            }.value
            if let loaded {
                store(loaded, for: url, bucket: bucket, aspect: aspect)
                return loaded
            }
            diskCorrupt = true
        }
        // (du/155) maxresdefault.jpg 404s for some videos (Limerence);
        // hqdefault.jpg usually exists for the same video. Retry once
        // with hqdefault before giving up, so the art isn't a grey square.
        var fetchURL = url
        var fetched: (Data, URLResponse)? = try? await session.data(from: fetchURL)
        if fetched == nil || !((fetched!.1 as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true) {
            let abs = url.absoluteString
            if abs.contains("/maxresdefault.jpg"),
               let hq = URL(string: abs.replacingOccurrences(of: "/maxresdefault.jpg", with: "/hqdefault.jpg")) {
                fetchURL = hq
                fetched = try? await session.data(from: fetchURL)
            }
        }
        guard let (data, response) = fetched,
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
        else { return nil }
        let persist: Persist = bucket == nil ? .trimmedOrOriginal
                                             : .originalIfAbsent(overwrite: diskCorrupt)
        let loaded = await Task.detached(priority: .userInitiated) {
            Self.decodeAndPersist(data, file: file, bucket: bucket,
                                  aspect: aspect, persist: persist)
        }.value
        guard let loaded else { return nil }
        store(loaded, for: url, bucket: bucket, aspect: aspect)
        return loaded
    }

    private static func key(_ url: URL) -> String {
        // (du/155) v2: pre-v2 entries were saved square-cropped by
        // squareTrimmed, and the cropped edges are unrecoverable from the
        // file. Bump the version so they re-download full-frame once.
        let raw = "v2:" + url.absoluteString
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in raw.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}

/// Cover image with a flat placeholder, so a shelf never reflows while art
/// arrives and never shows a spinner over a track.
///
/// (10WH) The view measures its own laid-out size and asks ImageStore
/// for that decode bucket, so every caller -- 44pt rows, 148pt cards,
/// the artist banner -- gets pixels for its frame and no more, with no
/// call-site changes. The fallback chain is untouched: candidates are
/// still tried in order, each at the same bucket.
struct Artwork: View {
    let url: URL?
    /// Tried in order when `url` fails: the server's /artwork 404s for some
    /// videos, which left a flat black square instead of the cover.
    var fallbacks: [URL?] = []
    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    private struct LoadID: Equatable {
        let url: URL?
        let fallbacks: [URL?]
        let bucket: Int
        let aspectKey: Int
    }

    var body: some View {
        GeometryReader { geo in
            let bucket = ImageStore.bucket(forDisplaySize: geo.size, scale: displayScale)
            let aspect = geo.size.height > 0 ? geo.size.width / geo.size.height : 1
            ZStack {
                Color.clear
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: LoadID(url: url, fallbacks: fallbacks, bucket: bucket,
                             aspectKey: Int((aspect * 20).rounded()))) {
                // No frame yet: wait for layout to give a real size
                // rather than decoding full-size for a zero frame.
                guard geo.size.width >= 1, geo.size.height >= 1 else { return }
                var loaded: UIImage?
                for candidate in [url] + fallbacks {
                    if Task.isCancelled { return }
                    if let found = await ImageStore.shared.image(for: candidate,
                                                                 bucket: bucket,
                                                                 aspect: aspect) {
                        loaded = found
                        break
                    }
                }
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.26)) { image = loaded } }
            }
        }
    }
}
