// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import Foundation
import SwiftUI
import Combine
import UIKit

// MARK: - minimal PDF writer (one image per page, streamed page by page)

enum PdfWriter {
    /// Entries are (label, JPEG file on disk) in reading order.
    /// A failed page aborts the export instead of silently producing a partial PDF.
    static func write(entries: [(name: String, file: URL)], to url: URL) throws {
        guard let first = entries.first,
              let firstImg = UIImage(contentsOfFile: first.file.path) else {
            throw NSError(domain: "PdfWriter", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "没有可写入的页面"])
        }

        let fm = FileManager.default
        let tempURL = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        var failedPages: [String] = []
        UIGraphicsBeginPDFContextToFile(tempURL.path,
                                        CGRect(origin: .zero, size: firstImg.size), nil)

        for e in entries {
            autoreleasepool {
                guard let img = UIImage(contentsOfFile: e.file.path) else {
                    failedPages.append(e.name)
                    return
                }
                UIGraphicsBeginPDFPageWithInfo(CGRect(origin: .zero, size: img.size), nil)
                img.draw(in: CGRect(origin: .zero, size: img.size))
            }
        }
        UIGraphicsEndPDFContext()

        if !failedPages.isEmpty {
            try? fm.removeItem(at: tempURL)
            let names = failedPages.prefix(8).joined(separator: ", ")
            let suffix = failedPages.count > 8 ? " 等 \(failedPages.count) 页" : ""
            throw NSError(domain: "PdfWriter", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "PDF 生成失败，无法读取页面：\(names)\(suffix)"])
        }

        // Publish only a complete PDF; an interrupted export cannot leave a
        // seemingly valid partial file at the final path.
        try Task.checkCancellation()
        try fm.setAttributes([.protectionKey:FileProtectionType.completeUntilFirstUserAuthentication],ofItemAtPath:tempURL.path)
        try fm.moveItem(at: tempURL, to: url)
    }
}

// MARK: - completed downloads store

struct DownloadedRecord: Codable, Identifiable {
    var albumId: String
    var title: String
    var chapters: Int
    var pages: Int
    var bytes: Int64
    var fileName: String
    var date: Double
    var id: String { albumId }
    var fileURL: URL { DownloadedStore.documents.appendingPathComponent(fileName) }
}

final class DownloadedStore: ObservableObject {
    @Published private(set) var records: [DownloadedRecord] = []
    private let storeURL: URL
    /// JM category per downloaded album, kept OUT of downloads.json so old
    /// libraries decode untouched; filled at download time ("" = 未分类).
    private(set) var categoryMap: [String: String] = [:]
    private let categoryKey = "jm.dlCategories.v1"
    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    private(set) var readable = true
    init() {
        storeURL = Self.documents.appendingPathComponent("downloads.json")
        do { records = try JSONDecoder().decode([DownloadedRecord].self, from: Data(contentsOf: storeURL)) }
        catch CocoaError.fileReadNoSuchFile { records = [] }
        catch { readable = false }
        if let data = UserDefaults.standard.data(forKey: categoryKey),
           let map = try? JSONDecoder().decode([String: String].self, from: data) {
            categoryMap = map
        }
    }

    func category(for albumId: String) -> String { categoryMap[albumId] ?? "" }

    func setCategory(_ category: String, for albumId: String) {
        guard !category.isEmpty, categoryMap[albumId] != category else { return }
        categoryMap[albumId] = category
        if let d = try? JSONEncoder().encode(categoryMap) {
            UserDefaults.standard.set(d, forKey: categoryKey)
        }
        objectWillChange.send()
    }

    func record(for albumId: String) -> DownloadedRecord? { records.first { $0.albumId == albumId } }

    func add(_ r: DownloadedRecord) throws {
        try persist([r] + records.filter { $0.albumId != r.albumId })
    }

    @discardableResult func delete(_ r: DownloadedRecord) -> Bool {
        guard readable, r.fileName == r.fileURL.lastPathComponent, r.fileURL.pathExtension.lowercased() == "pdf",
              record(for:r.albumId)?.fileName == r.fileName else { return false }
        let old = records
        do {
            try persist(records.filter { $0.albumId != r.albumId })
            if FileManager.default.fileExists(atPath:r.fileURL.path) {
                do { try FileManager.default.removeItem(at:r.fileURL) }
                catch { try persist(old); return false }
            }
        } catch { return false }
        if categoryMap[r.albumId] != nil {
            categoryMap[r.albumId] = nil
            if let d = try? JSONEncoder().encode(categoryMap) {
                UserDefaults.standard.set(d, forKey: categoryKey)
            }
        }
        return true
    }

    /// On-disk footprint of the downloaded PDFs, for the storage page.
    static func diskUsage() -> (bytes: Int64, files: Int) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: documents, includingPropertiesForKeys: [.fileSizeKey]) else {
            return (0, 0)
        }
        var bytes: Int64 = 0
        var files = 0
        for url in entries where url.pathExtension.lowercased() == "pdf" {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                bytes += Int64(size)
                files += 1
            }
        }
        return (bytes, files)
    }

    private func persist(_ candidate: [DownloadedRecord]) throws {
        guard readable else { throw JMError.badResponse }
        try JSONEncoder().encode(candidate).write(to: storeURL, options: [.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        records = candidate
    }
}

// MARK: - download jobs

final class DownloadJob: ObservableObject, Identifiable {
    let id = UUID()
    let albumId: String
    let title: String
    var category: String = ""
    enum State:String,Codable { case queued, working, done, failed, cancelled, paused, waiting }
    @Published var state: State = .queued
    @Published var totalPages = 0
    @Published var donePages = 0
    @Published var bytes: Int64 = 0
    @Published var speedBps: Double = 0
    @Published var phase: String = "排队中"

    init(albumId: String, title: String) {
        self.albumId = albumId
        self.title = title
    }

    var fraction: Double { totalPages > 0 ? Double(donePages) / Double(totalPages) : 0 }
}

@MainActor
final class DownloadManager: ObservableObject {
    @Published var jobs: [DownloadJob] = []
    let store = DownloadedStore()
    private var running = false
    private var currentTask: Task<Void, Never>?
    private var currentJobId: UUID?
    private var cancellables = Set<AnyCancellable>()

    struct Ticket:Codable {
        var album:String
        var title:String
        var category:String
        var state:DownloadJob.State
    }
    private let ticketKey = "jm.pdf.queue.v1"
    private func persist() {
        let items = jobs.filter { $0.state != .cancelled && $0.state != .done }.map {
            Ticket(album:$0.albumId,title:$0.title,category:$0.category,state:$0.state)
        }
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data,forKey:ticketKey) }
        objectWillChange.send()
    }
    init() {
        if let data = UserDefaults.standard.data(forKey:ticketKey), let items = try? JSONDecoder().decode([Ticket].self,from:data) {
            for item in items where store.record(for:item.album) == nil {
                let j = DownloadJob(albumId:item.album,title:item.title)
                j.category = item.category
                if item.state == .paused { j.state = .paused; j.phase = "已暂停" }
                if item.state == .failed { j.state = .failed; j.phase = "下载失败" }
                jobs.append(j)
            }
        }
        NotificationCenter.default.publisher(for:Notification.Name("JMNetworkReady")).receive(on:RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            for j in self.jobs where j.state == .waiting { self.resume(j) }
        }.store(in:&cancellables)
        pump()
        store.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func job(for albumId: String) -> DownloadJob? {
        jobs.first { $0.albumId == albumId && ($0.state == .queued || $0.state == .working) }
    }

    func enqueue(albumId: String, title: String, category: String = "") {
        guard store.record(for:albumId) == nil, job(for:albumId) == nil else { return }
        jobs.removeAll { $0.albumId == albumId && $0.state != .done }
        let j = DownloadJob(albumId: albumId, title: title)
        j.category = category
        jobs.append(j)
        persist()
        pump()
    }

    private func folder(_ job:DownloadJob)->URL {
        OfflineLibrary.root.appendingPathComponent("pdf-"+JMCrypto.md5Hex(job.albumId))
    }
    func pause(_ j:DownloadJob) {
        guard [.queued,.working,.waiting].contains(j.state) else { return }
        j.state = .paused; j.phase = "已暂停"
        if j.id == currentJobId { currentTask?.cancel() }
        persist()
    }
    func resume(_ j:DownloadJob) {
        guard [.paused,.failed,.waiting].contains(j.state) else { return }
        j.state = .queued; j.phase = "排队中"; persist(); pump()
    }
    func discard(_ j:DownloadJob) {
        if j.id == currentJobId { currentTask?.cancel() }
        j.state = .cancelled
        jobs.removeAll { $0.id == j.id }
        try? FileManager.default.removeItem(at:folder(j))
        persist()
    }
    private func checkNetwork() throws {
        try Task.checkCancellation()
        if UserDefaults.standard.object(forKey:"plus.wifi") as? Bool != false && !LineManager.shared.wifi {
            throw OfflineLibrary.OfflineError.wifi
        }
    }

    private func pump() {
        guard !running, let next = jobs.first(where: { $0.state == .queued }) else { return }
        running = true
        currentJobId = next.id
        currentTask = Task { [weak self] in
            await self?.run(next)
            self?.running = false
            self?.currentJobId = nil
            self?.pump()
        }
    }

    private static func sanitize(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = s.components(separatedBy: bad).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(60)).isEmpty ? "comic" : String(cleaned.prefix(60))
    }

    private func run(_ job: DownloadJob) async {
        let fm = FileManager.default
        guard job.state == .queued, !Task.isCancelled else { return }
        let tmp = folder(job)
        job.bytes = 0; job.donePages = 0
        defer { persist() }
        job.state = .working
        job.phase = "获取章节列表…"
        do {
            try checkNetwork()
            let album = try await JMClient.shared.album(id: job.albumId)
            if job.category.isEmpty { job.category = album.categoryTitle }
            let chapters: [ChapterRef] = album.chapters.isEmpty
                ? [ChapterRef(id: album.id, name: album.name, sort: 1)]
                : album.chapters
            var plan: [(chapter: ChapterRef, images: [String])] = []
            for ch in chapters {
                if Task.isCancelled { throw CancellationError() }
                try checkNetwork()
                let cd = try await JMClient.shared.chapter(id: ch.id)
                guard !cd.images.isEmpty else { throw JMError.badResponse }
                plan.append((ch, cd.images))
            }
            job.totalPages = plan.reduce(0) { $0 + $1.images.count }
            guard job.totalPages > 0 else {
                job.state = .failed
                job.phase = "没有可下载的页面"
                return
            }
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)


            var entries: [(name: String, file: URL)] = []
            var samples: [(Date, Int64)] = [(Date(), 0)]
            let multi = plan.count > 1

            for (ci, item) in plan.enumerated() {
                job.phase = multi ? "下载 \(item.chapter.name)（\(ci + 1)/\(plan.count)）" : "下载中…"
                let files = item.images
                var idx = 0
                while idx < files.count {
                    if Task.isCancelled { throw CancellationError() }
                    try checkNetwork()
                    let batch = Array(files[idx..<min(idx + 3, files.count)])
                    let base = idx
                    let chapId = item.chapter.id
                    let results: [(Int, URL?)] = await withTaskGroup(of: (Int, URL?).self) { group in
                        for (off, file) in batch.enumerated() {
                            let pageIndex = base + off
                            group.addTask {
                                let dest = tmp.appendingPathComponent(JMCrypto.md5Hex(chapId+"/"+file)+".png")
                                if UIImage(contentsOfFile:dest.path) != nil { return (pageIndex,dest) }
                                let stem = (file as NSString).deletingPathExtension
                                let num = ImagePipe.splitNum(chapterId: chapId, stem: stem)
                                guard let data = await ImagePipe.shared.loadPNG(
                                    path: ImagePipe.pagePath(chapterId: chapId, file: file),
                                    scrambleNum: num) else { return (pageIndex, nil) }
                                do { try Task.checkCancellation(); try data.write(to:dest,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication]); return (pageIndex,dest) }
                                catch { return (pageIndex, nil) }
                            }
                        }
                        var collected: [(Int, URL?)] = []
                        for await r in group { collected.append(r) }
                        return collected
                    }
                    try checkNetwork()
                    guard results.allSatisfy({ $0.1 != nil }) else { throw JMError.badResponse }
                    for (pageIndex, fileURL) in results.sorted(by: { $0.0 < $1.0 }) {
                        job.donePages += 1
                        if let fileURL {
                            let size = (try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
                            job.bytes += size
                            let name = multi
                                ? String(format: "%03d-%@/%05d.png", ci + 1, Self.sanitize(item.chapter.name), pageIndex + 1)
                                : String(format: "%05d.png", pageIndex + 1)
                            entries.append((name, fileURL))
                        }
                        let now = Date()
                        samples.append((now, job.bytes))
                        samples.removeAll { now.timeIntervalSince($0.0) > 8 }
                        if let first = samples.first, samples.count > 1 {
                            let dt = now.timeIntervalSince(first.0)
                            if dt > 0.5 { job.speedBps = Double(job.bytes - first.1) / dt }
                        }
                    }
                    idx += batch.count
                    objectWillChange.send()
                }
            }

            if Task.isCancelled { throw CancellationError() }
            job.phase = "打包中…"
            job.speedBps = 0
            let fileName = "\(Self.sanitize(job.albumId)) - \(Self.sanitize(job.title)).pdf"
            let target = DownloadedStore.documents.appendingPathComponent(fileName)
            let dest = fm.fileExists(atPath:target.path) ? DownloadedStore.documents.appendingPathComponent(UUID().uuidString+".pdf") : target
            let pages = entries
            let writer = Task.detached { try PdfWriter.write(entries:pages,to:dest) }
            try await withTaskCancellationHandler(operation:{ try await writer.value },onCancel:{ writer.cancel() })
            if Task.isCancelled { try? fm.removeItem(at:dest); return }
            let totalBytes = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? 0
            do { try store.add(DownloadedRecord(albumId: job.albumId, title: job.title,
                                        chapters: plan.count, pages: entries.count,
                                        bytes: totalBytes, fileName: dest.lastPathComponent,
                                        date: Date().timeIntervalSince1970))
            } catch { try? fm.removeItem(at: dest); throw error }
            store.setCategory(job.category, for: job.albumId)
            try? fm.removeItem(at:tmp)
            Task { _ = await AlbumArtwork.load(job.albumId) }
            job.state = .done
            job.phase = "完成"
        } catch {
            if Task.isCancelled { return }
            if error is OfflineLibrary.OfflineError {
                job.state = .waiting; job.phase = "等待 Wi-Fi"
            } else {
                job.state = .failed; job.phase = "下载失败，检查网络或空间后重试"
            }
        }
    }
}
