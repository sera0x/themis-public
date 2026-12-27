import SwiftUI
import UIKit
import ImageIO

/// Small memory + disk cache for cover art. Covers are the heaviest thing the
/// app draws and the server already renders them square and cached, so a miss
/// costs one request and a hit costs nothing.
final class ImageStore: @unchecked Sendable {
    static let shared = ImageStore()

    private let memory = NSCache<NSURL, UIImage>()
    private let session: URLSession
    private let directory: URL

    private init() {
        // Bundle 182: count alone was no cap at all -- 220
        // decoded 1280px covers is ~1.4GB of bitmaps on a 4GB
        // iPhone 11, and no cost was ever passed to NSCache.
        // 48MB decoded + 120 entries; disk copies stay, so a
        // shed/eviction costs a disk read, not a download.
        memory.countLimit = 120
        memory.totalCostLimit = 48 * 1024 * 1024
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

    /// The image already on the device for this URL, if any. Checks
    /// memory then disk and never touches the network, so it is safe to
    /// call on the tap path: a miss returns nil instead of a download.
    func cachedImage(for url: URL?) -> UIImage? {
        guard let url else { return nil }
        if let cached = memory.object(forKey: url as NSURL) { return cached }
        let file = directory.appendingPathComponent(Self.key(url))
        guard let data = try? Data(contentsOf: file),
              let image = Self.downsampled(data) else { return nil }
        store(image, for: url)
        return image
    }

    /// Bundle 182: decoded-bitmap cost accounting + shed.
    private func store(_ image: UIImage, for url: URL) {
        let px = image.cgImage.map { $0.width * $0.height * 4 }
            ?? Int(image.size.width * image.size.height * 4)
        memory.setObject(image, forKey: url as NSURL, cost: px)
    }

    /// Drop every decoded cover (background / memory warning).
    /// Disk cache is untouched; next display re-reads from disk.
    func shed() { memory.removeAllObjects() }

    /// Decode capped at 1024px on the long side via ImageIO
    /// thumbnailing, so a 1280/3000px source never materialises
    /// a full-size bitmap (barTrimmed then copies it again).
    /// 1280 covers the fullscreen lockscreen crop (bundle 186:
    /// 1024 square -> 768-wide 3:4 crop was visibly soft)
    /// and the lock-screen preview; rows ask for 160-480.
    nonisolated static func downsampled(_ data: Data,
                                        maxPixel: Int = 1280) -> UIImage? {
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, opts) else {
            return UIImage(data: data)
        }
        let thumbOpts = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts)
        else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }

    /// Fetch a URL into the cache in the background, for a screen that is
    /// about to need it (the lyrics picker warming the cover while the
    /// user picks lines). Fire and forget.
    func warm(_ url: URL?) {
        guard let url else { return }
        Task { _ = await self.image(for: url) }
    }

    /// Prefetch a list's covers before the rows scroll into view.
    /// Bounded to 6 concurrent fetches: an unbounded storm of
    /// /artwork requests against the 1-CPU origin is what left
    /// shelves blank. Cached covers cost nothing and are skipped.
    func prefetch(_ urls: [URL?]) {
        let todo = urls.compactMap { $0 }.filter { cachedImage(for: $0) == nil }
        guard !todo.isEmpty else { return }
        Task(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                var next = 0
                func add() {
                    guard next < todo.count else { return }
                    let url = todo[next]; next += 1
                    group.addTask { _ = await self.image(for: url) }
                }
                for _ in 0..<min(6, todo.count) { add() }
                for await _ in group { add() }
            }
        }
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
        // Flat band: every sample near-identical (coloured side bands
        // on Topic uploads, e.g. brown/green) -- not just black/white.
        func flat(_ offsets: [Int]) -> Bool {
            let o0 = offsets[0]
            // Build 162: grey side bars baked into square covers
            // (Excel flagged) are near-grey with JPEG noise/gradient,
            // so the old <=14 flat test let them through and the
            // player showed grey bars. A band whose samples are all
            // near-grey (r~g~b) within a wider spread is a bar, not
            // art. Coloured flat bands keep the tight test.
            let greyBar = offsets.allSatisfy { o in
                let r = Int(bytes[o]), g = Int(bytes[o + 1]), b = Int(bytes[o + 2])
                return abs(r - g) <= 12 && abs(g - b) <= 12 && abs(r - b) <= 12
            } && offsets.allSatisfy { o in
                abs(Int(bytes[o]) - Int(bytes[o0])) <= 36
            }
            if greyBar { return true }
            return offsets.allSatisfy { o in
                abs(Int(bytes[o]) - Int(bytes[o0])) <= 14 &&
                abs(Int(bytes[o + 1]) - Int(bytes[o0 + 1])) <= 14 &&
                abs(Int(bytes[o + 2]) - Int(bytes[o0 + 2])) <= 14
            }
        }
        func rowHasContent(_ y: Int) -> Bool {
            let offs = (0..<samples).map { (y * w + min(w - 1, $0 * w / samples)) * 4 }
            if flat(offs) { return false }
            return offs.contains { isContent($0) }
        }
        func colHasContent(_ x: Int) -> Bool {
            let offs = (0..<samples).map { (min(h - 1, $0 * h / samples) * w + x) * 4 }
            if flat(offs) { return false }
            return offs.contains { isContent($0) }
        }
        var top = 0
        while top < h * 45 / 100 && !rowHasContent(top) { top += 1 }
        var bottom = h - 1
        while bottom > h * 55 / 100 && !rowHasContent(bottom) { bottom -= 1 }
        var left = 0
        while left < w * 45 / 100 && !colHasContent(left) { left += 1 }
        var right = w - 1
        while right > w * 55 / 100 && !colHasContent(right) { right -= 1 }
        // Nothing but black: leave it alone rather than cropping to nothing.
        guard bottom > top, right > left else { return image }
        // (du/155) Trim the bars only — do NOT force a square. The old
        // code took min(w,h) and cut a centered square, so a wide cover
        // lost its edges (the "still art is cropped" report). Keep the
        // natural aspect; the player letterboxes with scaledToFit.
        var cw = right - left + 1, ch = bottom - top + 1
        // Covers are square: a still-wide frame (Vevo/video still)
        // centre-crops to square so no bars survive in square cards.
        if Double(cw) > Double(ch) * 1.15 { left += (cw - ch) / 2; cw = ch }
        if Double(ch) > Double(cw) * 1.15 { top += (ch - cw) / 2; ch = cw }
        guard cw != w || ch != h || left != 0 || top != 0,
              let cropped = cg.cropping(to: CGRect(x: left, y: top, width: cw, height: ch)) else {
            return image
        }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }

    // In-flight coalescing: the same cover appears in several shelves
    // at once; without this each copy downloads separately and the
    // bulk request storm is what left cards blank.
    private var inflight: [URL: Task<UIImage?, Never>] = [:]
    private let inflightLock = NSLock()

    func image(for url: URL?) async -> UIImage? {
        guard let url else { return nil }
        if let cached = memory.object(forKey: url as NSURL) { return cached }
        inflightLock.lock()
        if let existing = inflight[url] {
            inflightLock.unlock()
            return await existing.value
        }
        let task = Task { await self.fetchImage(for: url) }
        inflight[url] = task
        inflightLock.unlock()
        let result = await task.value
        inflightLock.lock(); inflight[url] = nil; inflightLock.unlock()
        return result
    }

    /// Like image(for:), but gives up after `deadline` seconds so
    /// the caller can try its next candidate instead of sitting
    /// blank behind a slow primary (20s request timeout + retry
    /// meant up to ~40s of blank cover before any fallback was
    /// even tried). The fetch itself keeps running and lands in
    /// cache, so the next visit is instant.
    func image(for url: URL?, deadline: Double) async -> UIImage? {
        guard let url else { return nil }
        if let cached = cachedImage(for: url) { return cached }
        return await withTaskGroup(of: UIImage?.self) { group in
            group.addTask { await self.image(for: url) }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(deadline * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// First success among candidates, raced in parallel.
    /// Sequential candidates each sat behind a 4s deadline, so a
    /// slow primary left the player cover blank grey for 4s+
    /// before a fast fallback was even tried (IGWAGBD blank for
    /// its whole 3.6s on screen, 2026-12-21). Cached candidates
    /// win instantly; the rest race and the first real cover
    /// shows. Losers keep fetching into cache.
    func firstImage(candidates: [URL?], deadline: Double = 4) async -> UIImage? {
        let urls = candidates.compactMap { $0 }
        for u in urls {
            if let hit = cachedImage(for: u) { return hit }
        }
        guard !urls.isEmpty else { return nil }
        return await withTaskGroup(of: UIImage?.self) { group in
            for u in urls {
                group.addTask { await self.image(for: u, deadline: deadline) }
            }
            for await result in group {
                if let result {
                    group.cancelAll()
                    return result
                }
            }
            return nil
        }
    }

    private func fetchImage(for url: URL) async -> UIImage? {
        if let cached = memory.object(forKey: url as NSURL) { return cached }
        let file = directory.appendingPathComponent(Self.key(url))
        if let data = try? Data(contentsOf: file), let raw = Self.downsampled(data), !Self.isFlatPlaceholder(raw) {
            // An old disk copy may be the raw letterboxed thumbnail: repair
            // it once and re-save the bar-trimmed copy.
            let image = Self.barTrimmed(raw)
            store(image, for: url)
            if image !== raw, let fixed = image.jpegData(compressionQuality: 0.92) {
                try? fixed.write(to: file, options: .atomic)
            }
            return image
        }
        // (du/155) maxresdefault.jpg 404s for some videos (Limerence);
        // hqdefault.jpg usually exists for the same video. Retry once
        // with hqdefault before giving up, so the art isn't a grey square.
        var fetchURL = url
        var fetched: (Data, URLResponse)? = try? await session.data(from: fetchURL)
        if fetched == nil {
            // One retry: a single dropped request on mobile data used
            // to leave the card blank for the whole visit.
            try? await Task.sleep(nanoseconds: 600_000_000)
            fetched = try? await session.data(from: fetchURL)
        }
        if fetched == nil || !((fetched!.1 as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true) {
            let abs = url.absoluteString
            if abs.contains("/maxresdefault.jpg"),
               let hq = URL(string: abs.replacingOccurrences(of: "/maxresdefault.jpg", with: "/hqdefault.jpg")) {
                fetchURL = hq
                fetched = try? await session.data(from: fetchURL)
            }
        }
        // Bundle 185: cover art on the primary host falls back
        // to the dkit host once (same /artwork route), so a
        // playthemis outage does not blank every shelf. The
        // image still caches under the original URL.
        if fetched == nil || !((fetched!.1 as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true),
           url.host == API.base.host,
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.host = API.fallbackBase.host
            if let fallback = components.url {
                fetchURL = fallback
                fetched = try? await session.data(from: fetchURL)
            }
        }
        guard let (data, response) = fetched,
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let raw = Self.downsampled(data) else { return nil }
        // A near-solid image is a placeholder, not a cover (the flat
        // red squares on profile history/top artists). Reject it so
        // the caller falls through to the next candidate / real art
        // instead of caching the placeholder forever.
        if Self.isFlatPlaceholder(raw) { return nil }
        let image = Self.barTrimmed(raw)
        // Cold /artwork misses redirect to a small CDN frame while
        // the square hi-res fills in the background. Caching that
        // frame under the hi-res URL froze Discover art blurry
        // forever. Show it, but do not persist an undersized copy:
        // the next load gets the processed hi-res sleeve.
        let want = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "size" })?.value
            .flatMap(Int.init) ?? 0
        let undersized = want > 0 && min(image.size.width, image.size.height) < CGFloat(want) * 0.75
        if !undersized {
            store(image, for: url)
            if let fixed = image.jpegData(compressionQuality: 0.92) {
                try? fixed.write(to: file, options: .atomic)
            } else {
                try? data.write(to: file, options: .atomic)
            }
        }
        return image
    }

    /// True when (almost) every sampled pixel is the same colour:
    /// a generated placeholder, not artwork. Real covers, even
    /// minimal ones, vary across the frame.
    nonisolated static func isFlatPlaceholder(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage, cg.width > 8, cg.height > 8 else { return false }
        let w = 16, h = 16
        guard let ctx = CGContext(data: nil, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = ctx.data else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var lo = [255, 255, 255], hi = [0, 0, 0]
        for i in 0..<(w * h) {
            for c in 0..<3 {
                let v = Int(bytes[i * 4 + c])
                lo[c] = min(lo[c], v); hi[c] = max(hi[c], v)
            }
        }
        return (0..<3).allSatisfy { hi[$0] - lo[$0] <= 12 }
    }

    private static func key(_ url: URL) -> String {
        // (du/155) v2: pre-v2 entries were saved square-cropped by
        // squareTrimmed, and the cropped edges are unrecoverable from the
        // file. Bump the version so they re-download full-frame once.
        // Bundle 185: THEMIS-host covers key by path+query only,
        // so the playthemis switch does not orphan the whole
        // disk cache and re-download every cover on mobile data.
        let themisHosts = ["playthemis.xyz", "themis.dkit.name.ng"]
        let raw: String
        if let host = url.host, themisHosts.contains(host) {
            raw = "v5:themis:" + url.path
                + (url.query.map { "?" + $0 } ?? "")
        } else {
            raw = "v5:" + url.absoluteString // v5 (build 162): grey-bar trim widened; re-trim cached covers once
        }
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
struct Artwork: View {
    let url: URL?
    /// Tried in order when `url` fails: the server's /artwork 404s for some
    /// videos, which left a flat black square instead of the cover.
    var fallbacks: [URL?] = []
    /// Shown when every candidate fails: a letter, never a blank disc.
    var placeholderInitial: String? = nil
    /// Letter-tile glyph size; rows keep 22, big cards pass more.
    var placeholderSize: CGFloat = 22
    @State private var image: UIImage?

    /// Synchronous cache hit, checked during render: a cover
    /// already on disk must never flash the letter tile while
    /// the async task starts (Excel Dec 24: letter placeholder
    /// showing instead of art that was already cached).
    private var displayImage: UIImage? {
        if let image { return image }
        for candidate in [url] + fallbacks {
            if let hit = ImageStore.shared.cachedImage(for: candidate) { return hit }
        }
        return nil
    }

    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if displayImage == nil, let placeholderInitial,
               let letter = placeholderInitial.trimmingCharacters(in: .whitespaces).first {
                Text(String(letter).uppercased())
                    .font(.system(size: placeholderSize, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            if let image = displayImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .clipped()
        // Keyed on url AND fallbacks, and the old image is cleared
        // the moment the candidate set changes: @State survives
        // row reuse / track changes, so without the reset the
        // previous song's (or artist's) cover stayed on screen
        // while the new one loaded -- and forever when every
        // candidate failed, because the old task only assigned
        // on completion. Wrong art is worse than a placeholder.
        .task(id: ([url] + fallbacks).map { $0?.absoluteString ?? "" }.joined(separator: "|")) {
            image = nil
            let loaded = await ImageStore.shared.firstImage(candidates: [url] + fallbacks)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.26)) { image = loaded } }
        }
    }
}
