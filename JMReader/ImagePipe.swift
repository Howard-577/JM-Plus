// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import UIKit
import Foundation
import ImageIO

/// Image loading with memory + disk cache, multi-host failover, and JM page de-scrambling.
final class ImagePipe {
    static let shared = ImagePipe()

    /// Built-in fallback order; the live pool is managed by LineStore.
    static var imageHosts: [String] { LineStore.builtinIMG }

    static func coverURLString(albumId: String) -> String {
        "https://\(LineStore.shared.imgHosts().first ?? imageHosts[0])/media/albums/\(albumId)_3x4.jpg"
    }
    static func coverPath(albumId: String) -> String { "/media/albums/\(albumId)_3x4.jpg" }
    static func pagePath(chapterId: String, file: String) -> String { "/media/photos/\(chapterId)/\(file)" }

    private let memCache = NSCache<NSString, UIImage>()
    private let covers = NSCache<NSString, UIImage>()
    // A request from a previous account or private session must not refill a new cache.
    private let contextLock = NSLock()
    private var generation = UUID()
    var privacyContext: UUID {
        contextLock.lock()
        defer { contextLock.unlock() }
        return generation
    }
    func resetPrivacyContext() {
        contextLock.lock()
        generation = UUID()
        contextLock.unlock()
        covers.removeAllObjects()
        memCache.removeAllObjects()
        ReaderPageProvider.releaseDecodedPages()
    }
    private let session: URLSession
    private let diskDir: URL
    /// Image hosts in try-order; the last one that served moves to the front
    /// so a slow first host doesn't tax every cover and page.


    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        cfg.timeoutIntervalForRequest = 30
        session = URLSession(configuration: cfg)
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        diskDir = base.appendingPathComponent("JMImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
        memCache.countLimit = 160
        let budget = Int(min(ProcessInfo.processInfo.physicalMemory / 12, 1024 * 1024 * 1024))
        memCache.totalCostLimit = budget*7/8
        covers.totalCostLimit = Int(min(ProcessInfo.processInfo.physicalMemory/32,384*1024*1024))
        covers.countLimit=768
        _ = NotificationCenter.default.addObserver(forName:UIApplication.didReceiveMemoryWarningNotification,object:nil,queue:nil) { [weak self] _ in self?.covers.removeAllObjects(); self?.memCache.removeAllObjects() }
    }

    /// Manual pin first, then last-good order, then any pool hosts not tried yet.
    private func tryOrder() -> [String] {
        LineManager.shared.ranked(LineStore.shared.imgHosts(),pin:LineStore.shared.manualIMGHost)
    }

    /// Disk usage of the image cache (Caches/JMImages), for the storage page.
    func diskCacheUsage() -> (bytes: Int64, files: Int) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: diskDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return (0, 0)
        }
        var bytes: Int64 = 0
        var files = 0
        for url in entries {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                bytes += Int64(size)
                files += 1
            }
        }
        return (bytes, files)
    }

    /// Drop every cached image, on disk and in memory.
    func clearDiskCache() {
        let fm = FileManager.default
        if let entries = try? fm.contentsOfDirectory(at: diskDir, includingPropertiesForKeys: nil) {
            for url in entries { try? fm.removeItem(at: url) }
        }
        covers.removeAllObjects()
        memCache.removeAllObjects()
    }

    /// Load an image by path (e.g. /media/albums/123_3x4.jpg).
    /// If `scrambleNum` > 0 the downloaded page is de-scrambled before caching/returning.
    /// All heavy work (disk IO, decode, de-scramble) runs off the main thread;
    /// `targetWidth` > 0 decodes a downsampled thumbnail (covers / small thumbs).
    static func decodeWidth(_ path:String,_ scramble:Int,_ requested:CGFloat)->CGFloat {
        scramble>0 || path.hasPrefix("/media/photos/") ? 0:requested
    }
    func cachedPage(chapter:String, file:String) -> UIImage? {
        let path = Self.pagePath(chapterId:chapter,file:file)
        let split = Self.splitNum(chapterId:chapter,stem:(file as NSString).deletingPathExtension)
        return memCache.object(forKey:"\(privacyContext)#\(path)#\(split)#0" as NSString)
    }
    func cachedCover(_ path:String,_ scramble:Int,_ width:CGFloat)->UIImage? {
        guard Self.decodeWidth(path,scramble,width)>0 else { return nil }
        return covers.object(forKey:"\(privacyContext)#\(path)#\(scramble)#\(Int(width))" as NSString)
    }
    func load(path:String,scrambleNum:Int = 0,targetWidth:CGFloat = 0,priority:Int = 0) async -> UIImage? {
        // All reader requests share the original pixel grid, including prefetch.
        guard !Task.isCancelled else { return nil }
        let targetWidth=Self.decodeWidth(path,scrambleNum,targetWidth)
        let context = privacyContext
        let allowDisk = !PrivateMode.enabled
        let memKey = "\(context)#\(path)#\(scrambleNum)#\(Int(targetWidth))" as NSString
        let cache=targetWidth>0 ? covers:memCache
        if let hit = cache.object(forKey: memKey) { return hit }
        let result = await ImagePipeline.shared.load((memKey as String) + String(allowDisk),priority:path.contains("/albums/") ? max(3,priority) : priority) { [self] in
            await loadOffMain(path:path,scrambleNum:scrambleNum,targetWidth:targetWidth,allowDisk:allowDisk,context:context)
        }
        if let result, context == privacyContext {
            let cost = Int(result.size.width * result.scale) * Int(result.size.height * result.scale) * 4
            cache.setObject(result, forKey: memKey, cost: cost)
        }
        return result
    }

    private func loadOffMain(path:String,scrambleNum:Int,targetWidth:CGFloat,allowDisk:Bool,context:UUID) async -> UIImage? {
        var raw: UIImage?
        let fileKey = JMCrypto.md5Hex(path)
        let fileURL = diskDir.appendingPathComponent(fileKey)
        if let data = try? Data(contentsOf: fileURL), let img = Self.decode(data, targetWidth: targetWidth) {
            raw = img
            if allowDisk && context == privacyContext && !PrivateMode.enabled { try? FileManager.default.setAttributes([.modificationDate:Date()],ofItemAtPath:fileURL.path) }
        } else {
            for host in tryOrder().prefix(3) {
                let start = Date()
                guard let url = URL(string: "https://\(host)\(path)") else { continue }
                var req = URLRequest(url: url)
                req.timeoutInterval = 15
                req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
                if let (data, resp) = try? await session.data(for: req),
                   (resp as? HTTPURLResponse)?.statusCode == 200,
                   let img = Self.decode(data, targetWidth: targetWidth) {
                    if let pin = LineStore.shared.manualIMGHost, host != pin { LineManager.shared.fallback() }
                    LineManager.shared.note(host,Int(Date().timeIntervalSince(start)*1000))
                    if allowDisk && context == privacyContext && !PrivateMode.enabled {
                        try? data.write(to:fileURL,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
                        DiskBudget.trim(diskDir)
                    }
                    raw = img
                    break
                } else { LineManager.shared.note(host,nil) }
            }
        }
        guard let downloaded = raw else { return nil }
        if scrambleNum > 0 { return Self.descramble(downloaded, num:scrambleNum) }
        if targetWidth == 0 { return downloaded.preparingForDisplay() ?? downloaded }
        return downloaded
    }

    /// Decode with optional ImageIO thumbnail downsampling (much cheaper than full-size decode).
    private static func decode(_ data: Data, targetWidth: CGFloat) -> UIImage? {
        guard targetWidth > 0,
              let src = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(targetWidth),
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }

    func preload(path: String, scrambleNum: Int = 0) {
        Task.detached(priority:.utility) { _ = await self.load(path:path,scrambleNum:scrambleNum,priority:1) }
    }

    // MARK: - de-scrambling (verified against the live site, 2026-11-01)

    /// Number of horizontal bands a page was shuffled into. `stem` is the file name without extension.
    static func splitNum(chapterId: String, stem: String) -> Int {
        let aid = Int(chapterId) ?? 0
        if aid < 220980 { return 0 }
        if aid < 268850 { return 10 }
        let x = aid < 421926 ? 10 : 8
        let hex = JMCrypto.md5Hex("\(aid)\(stem)")
        guard let last = hex.last, let scalar = last.unicodeScalars.first else { return 0 }
        return (Int(scalar.value) % x) * 2 + 2
    }

    func loadPNG(path:String, scrambleNum:Int) async -> Data? {
        guard let image = await load(path:path, scrambleNum:scrambleNum, priority:4) else { return nil }
        return image.pngData()
    }

    static func descramble(_ image: UIImage, num: Int) -> UIImage? {
        guard num > 1 else { return image }
        guard let cg = image.cgImage, cg.height >= num else { return nil }
        let w = cg.width, h = cg.height
        // Reorder whole scanlines including row padding. Never filter across seams.
        guard let bytes = cg.dataProvider?.data, let src = CFDataGetBytePtr(bytes),
              cg.bytesPerRow > 0, CFDataGetLength(bytes) / cg.bytesPerRow >= h,
              let space = cg.colorSpace else { return nil }
        defer { withExtendedLifetime(bytes) {} }
        let stride = cg.bytesPerRow
        var output = Data(count:stride * h)
        output.withUnsafeMutableBytes { (buffer:UnsafeMutableRawBufferPointer) in
            let dest = buffer.baseAddress!
            for band in ReaderLayout.bands(height:h, count:num) {
                dest.advanced(by:band.to * stride).copyMemory(
                    from:src.advanced(by:band.from * stride), byteCount:band.rows * stride)
            }
        }
        guard let provider = CGDataProvider(data:output as CFData),
              let restored = CGImage(width:w,height:h,bitsPerComponent:cg.bitsPerComponent,
                bitsPerPixel:cg.bitsPerPixel,bytesPerRow:stride,space:space,
                bitmapInfo:cg.bitmapInfo,provider:provider,decode:nil,
                shouldInterpolate:true,intent:cg.renderingIntent) else { return nil }
        return UIImage(cgImage:restored,scale:image.scale,orientation:image.imageOrientation)
    }
}
