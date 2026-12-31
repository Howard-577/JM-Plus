// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import SQLite3
import PDFKit

struct OfflineChapter: Codable,Identifiable {
    var album:String
    var title:String
    var id:String
    var name:String
    var sort:Int
    var pages:[String] = []
    var count = 0
    var state = "排队"
    var bytes:Int64 = 0
    var date:Double?
    var cleared:Bool?
    var category:String?
    var total:Int?
    var single:Bool?
    var key:String { JMCrypto.md5Hex("JM/\(album)/\(id)") }
    func url(_ file:String) -> URL {
        let base = OfflineLibrary.root.appendingPathComponent(key).appendingPathComponent(JMCrypto.md5Hex(file))
        let png = base.appendingPathExtension("png")
        let old = base.appendingPathExtension("jpg")
        if !FileManager.default.fileExists(atPath:png.path), FileManager.default.fileExists(atPath:old.path) { return old }
        return png
    }
}

@MainActor
final class OfflineLibrary:ObservableObject {
    static let shared = OfflineLibrary()
    nonisolated static let root = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Offline")
    @Published private(set) var rows = [OfflineChapter]()
    @Published var message = ""
    private var db:OpaquePointer?
    private var runner:Task<Void,Never>?
    private var active:String?
    private let fm = FileManager.default
    private init(database:URL = OfflineLibrary.root.appendingPathComponent("library.sqlite")) {
        try? fm.createDirectory(at:database.deletingLastPathComponent(),withIntermediateDirectories:true)
        guard sqlite3_open(database.path,&db) == SQLITE_OK,
              sqlite3_exec(db,"CREATE TABLE IF NOT EXISTS jobs(k TEXT PRIMARY KEY, data BLOB NOT NULL)",nil,nil,nil) == SQLITE_OK else {
            message = "离线库无法打开"; return
        }
        var q:OpaquePointer?
        defer { sqlite3_finalize(q) }
        guard sqlite3_prepare_v2(db,"SELECT data FROM jobs",-1,&q,nil) == SQLITE_OK else { return }
        while sqlite3_step(q) == SQLITE_ROW {
            guard let data = sqlite3_column_blob(q,0),
                  var row = try? JSONDecoder().decode(OfflineChapter.self,from:Data(bytes:data,count:Int(sqlite3_column_bytes(q,0)))) else { continue }
            if row.state == "下载中" { row.state = "排队" }
            if row.state == "完成" && row.pages.contains(where:{ !fm.fileExists(atPath:row.url($0).path) }) { row.state = "缺页" }
            rows.append(row)
        }
    }
    deinit { if let db { sqlite3_close(db) } }
    #if DEBUG
    func installReaderFixture() {
        let row = OfflineChapter(album:"927",title:"Fixture",id:"927",name:"Sample",sort:1,
                                 pages:["a.png","b.png","c.png"],count:3,state:"完成")
        try! fm.createDirectory(at:row.url("a.png").deletingLastPathComponent(),withIntermediateDirectories:true)
        for (i,file) in row.pages.enumerated() {
            let size = CGSize(width:240,height:i == 1 ? 960 : 360)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size:size,format:format).image { context in
                UIColor.systemBlue.setFill()
                context.fill(CGRect(origin:.zero,size:size))
                UIColor.white.setFill()
                context.fill(CGRect(x:0,y:90,width:240,height:4))
            }
            try! image.pngData()!.write(to:row.url(file))
        }
        precondition(save(row))
    }

    static func test117(_ data:Data) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:temp) }
        let url = temp.appendingPathComponent("library.sqlite")
        let row = try JSONDecoder().decode(OfflineChapter.self,from:data)
        let one = OfflineLibrary(database:url)
        let blob = data.map { String(format:"%02x",$0) }.joined()
        precondition(sqlite3_exec(one.db,"INSERT INTO jobs VALUES ('\(row.key)',X'\(blob)')",nil,nil,nil) == SQLITE_OK)
        let two = OfflineLibrary(database:url)
        precondition(two.rows.first?.state == "缺页")
        precondition(two.rows.first?.pages == row.pages)
        var saved = row
        saved.state = "暂停"
        precondition(two.save(saved))
        let three = OfflineLibrary(database:url)
        precondition(three.rows.first?.state == "暂停")
        saved.state = "完成"
        precondition(three.save(saved))
        three.clearRecord(saved)
        precondition(three.rows.count == 1 && three.rows.first?.cleared == true)
        let four = OfflineLibrary(database:url)
        precondition(four.rows.first?.cleared == true && four.rows.first?.key == row.key)
    }
    #endif
    @discardableResult private func save(_ row:OfflineChapter) -> Bool {
        var q:OpaquePointer?
        defer { sqlite3_finalize(q) }
        guard let db, let data = try? JSONEncoder().encode(row),
              sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO jobs VALUES ('\(row.key)',?)",-1,&q,nil) == SQLITE_OK else { message = "无法写入任务"; return false }
        let status = data.withUnsafeBytes { ptr -> Int32 in
            sqlite3_bind_blob(q,1,ptr.baseAddress,Int32(ptr.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self))
            return sqlite3_step(q)
        }
        guard status == SQLITE_DONE else { message = "离线库写入失败"; return false }
        if let i = rows.firstIndex(where:{$0.key == row.key}) { rows[i] = row } else { rows.append(row) }
        return true
    }
    func enqueue(_ album:AlbumDetail,_ chapters:[ChapterRef]) {
        for ch in chapters where !rows.contains(where:{$0.album == album.id && $0.id == ch.id}) {
            save(OfflineChapter(album:album.id,title:album.name,id:ch.id,name:ch.name,sort:ch.sort,date:Date().timeIntervalSince1970,category:album.categoryTitle,total:max(1,album.chapters.count),single:album.chapters.isEmpty ? album.single:false))
        }
        resumeAll()
    }
    private func markInterrupted(_ row: OfflineChapter) {
        guard let i = rows.firstIndex(where: { $0.key == row.key && $0.state == "下载中" }) else { return }
        var item = rows[i]
        item.state = "失败"
        if !save(item) { rows[i] = item }
    }

    func change(_ row:OfflineChapter,_ status:String) {
        guard var item = rows.first(where: { $0.key == row.key && $0.date == row.date && $0.state == row.state }) else { return }
        item.cleared = false
        item.state = status
        guard save(item) else { return }
        if active == row.key { runner?.cancel() }
        resumeAll()
    }
    func clearRecord(_ row:OfflineChapter) {
        guard var item = rows.first(where:{$0.key == row.key}), item.state == "完成" else { return }
        item.cleared = true
        save(item)
    }
    func remove(_ row:OfflineChapter) {
        guard let db, rows.contains(where: { $0.key == row.key && $0.state == row.state && $0.date == row.date })
        else { message = "任务已变化，请重新选择"; return }
        guard sqlite3_exec(db,"DELETE FROM jobs WHERE k='\(row.key)'",nil,nil,nil) == SQLITE_OK,
              sqlite3_changes(db) == 1 else { message = "删除失败"; return }
        if active == row.key { runner?.cancel() }
        rows.removeAll { $0.key == row.key }
        ReaderPageProvider.releaseDecodedPages()
        let dir = Self.root.appendingPathComponent(row.key)
        if fm.fileExists(atPath:dir.path) {
            do { try fm.removeItem(at:dir) } catch { message = "清理章节文件失败" }
        }
    }
    func resumeAll() {
        guard runner == nil else { return }
        runner = Task {
            defer {
                active = nil
                runner = nil
                if Task.isCancelled { Task.detached { await OfflineLibrary.shared.resumeAll() } }
            }
            while !Task.isCancelled, var row = rows.first(where:{$0.state == "排队"}) {
                active = row.key
                row.state = "下载中"
                guard save(row) else { break }
                do {
                    try check(row)
                    if row.pages.isEmpty {
                        let ch = try await JMClient.shared.chapter(id:row.id)
                        row.pages = ch.images
                        guard !row.pages.isEmpty else { throw JMError.badResponse }
                    }
                    try Task.checkCancellation()
                    try fm.createDirectory(at:Self.root.appendingPathComponent(row.key),withIntermediateDirectories:true)
                    row.bytes = 0
                    row.count = 0
                    for file in row.pages {
                        try check(row)
                        var dest = row.url(file)
                        if UIImage(contentsOfFile:dest.path) == nil {
                            let stem = (file as NSString).deletingPathExtension
                            dest = dest.deletingPathExtension().appendingPathExtension("png")
                            guard let data = await ImagePipe.shared.loadPNG(path:ImagePipe.pagePath(chapterId:row.id,file:file),
                                scrambleNum:ImagePipe.splitNum(chapterId:row.id,stem:stem)) else { throw JMError.badResponse }
                            try check(row)
                            try data.write(to:dest,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
                        }
                        row.count += 1
                        row.bytes += Int64(try dest.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
                    guard save(row) else { markInterrupted(row); return }
                        await Task.yield()
                    }
                    try Task.checkCancellation()
                    row.state = "完成"
                    let id = row.album
                    Task { _ = await AlbumArtwork.load(id) }
                } catch {
                    if Task.isCancelled { return }
                    row.state = (error as? OfflineError)?.rawValue ?? "失败"
                }
                guard save(row) else { markInterrupted(row); return }
            }
        }
    }
    enum OfflineError:String,Error { case wifi = "等待 Wi-Fi", space = "空间不足" }
    private func check(_ row:OfflineChapter) throws {
        try Task.checkCancellation()
        if UserDefaults.standard.object(forKey:"plus.wifi") as? Bool != false && !LineManager.shared.wifi { throw OfflineError.wifi }
        if let size = try Self.root.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity, size < 52428800 { throw OfflineError.space }
    }
    func onWifi() {
        NotificationCenter.default.post(name:Notification.Name("JMNetworkReady"),object:nil)
        for row in rows where row.state == "等待 Wi-Fi" { change(row,"排队") }
    }
    func chapter(_ id:String) -> ChapterData? {
        guard let row = rows.first(where:{$0.id == id && $0.state == "完成"}) else { return nil }
        return ChapterData(dict:["id":id,"name":row.name,"images":row.pages])
    }
    func export(_ album:String, pdf:Bool, keys:Set<String>? = nil) async {
        let group = rows.filter { (keys?.contains($0.key) ?? true) && $0.album == album && $0.state == "完成" }.sorted { $0.sort < $1.sort }
        let files = group.flatMap { item in item.pages.map { item.url($0) } }
        let dest = fm.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("JM-\(album.filter(\.isNumber))-\(UUID().uuidString.prefix(6))." + (pdf ? "pdf":"cbz"))
        do {
            try await Task.detached {
                if pdf {
                    try PdfWriter.write(entries:files.enumerated().map { (String($0.offset),$0.element) },to:dest)
                } else { try CBZ.write(files,to:dest) }
            }.value
            message = "已导出至文件 App · \(dest.lastPathComponent)"
        } catch { message = "导出失败，请检查空间及页面完整性" }
    }
}

enum ReaderPageProvider {
    private static let originals: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = Int(min(ProcessInfo.processInfo.physicalMemory/48,256*1024*1024))
        cache.countLimit = 32
        return cache
    }()
    static func releaseDecodedPages() { originals.removeAllObjects() }

    private static func read(_ url: URL) async -> UIImage? {
        let context = ImagePipe.shared.privacyContext
        if !PrivateMode.enabled, let cached = originals.object(forKey:url as NSURL) { return cached }
        return await ImagePipeline.shared.load("offline/" + context.uuidString + url.path,priority:0) {
            guard let image = UIImage(contentsOfFile:url.path) else { return nil }
            let prepared = image.preparingForDisplay() ?? image
            let cost = prepared.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
            if context == ImagePipe.shared.privacyContext && !PrivateMode.enabled {
                originals.setObject(prepared,forKey:url as NSURL,cost:cost)
            }
            return prepared
        }
    }

    static func image(chapter:String,file:String,stem:String,offline:Bool) async -> UIImage? {
        let row = await MainActor.run {
            OfflineLibrary.shared.rows.first { $0.id == chapter && $0.state == "完成" }
        }
        guard !Task.isCancelled else { return nil }
        let local = row?.url(file)
        if let url = local, offline || url.pathExtension == "png",
           let image = await read(url) { return image }
        guard !offline, !Task.isCancelled else { return nil }
        if let image = await ImagePipe.shared.load(path:ImagePipe.pagePath(chapterId:chapter,file:file),
              scrambleNum:ImagePipe.splitNum(chapterId:chapter,stem:stem)) { return image }
        guard !Task.isCancelled, let local, local.pathExtension != "png" else { return nil }
        return await read(local)
    }
}

struct OfflinePicker:View {
    let album:AlbumDetail
    @State private var selected = Set<String>()
    @ObservedObject private var store = OfflineLibrary.shared
    @Environment(\.dismiss) var dismiss
    var chapters:[ChapterRef] { album.chapters.isEmpty ? [ChapterRef(id:album.id,name:album.name,sort:1)] : album.chapters }
    var body:some View {
        let existing = Set(store.rows.filter { $0.album == album.id }.map(\.id))
        let available = Set(chapters.map(\.id)).subtracting(existing)
        let picks = Binding<Set<String>>(get:{ selected.intersection(available) },set:{ selected = $0.intersection(available) })
        VStack {
            HStack(spacing:20) {
                Button("全选未下载") { selected = available }
                Button("反选") { selected = available.subtracting(selected) }
                NavigationLink("任务") { DownloadsView(embedded:true) }
            }.buttonStyle(.borderless)
            ChapterDirectory(chapters:chapters,current:nil,selected:picks.wrappedValue,picks:picks,blocked:existing) { ch in
                if !selected.insert(ch.id).inserted { selected.remove(ch.id) }
            }
        }.navigationTitle("选择章节").navigationBarTitleDisplayMode(.inline).toolbar {
            ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement:.confirmationAction) {
                Button("下载 \(picks.wrappedValue.count)") {
                    store.enqueue(album,chapters.filter { picks.wrappedValue.contains($0.id) })
                    dismiss()
                }.disabled(picks.wrappedValue.isEmpty).accessibilityIdentifier("download-\(picks.wrappedValue.count)")
            }
        }
    }
}

struct OfflineBook:Identifiable {
    let id:String
    let rows:[OfflineChapter]
    let pdf:DownloadedRecord?
    var title:String { rows.first?.title ?? pdf?.title ?? id }
    var bytes:Int64 { rows.reduce(pdf?.bytes ?? 0) { $0 + $1.bytes } }
    var date:Double { max(pdf?.date ?? 0,rows.compactMap(\.date).max() ?? 0) }
    var summary:String {
        let count = rows.compactMap(\.total).max().map { "/\($0)" } ?? ""
        return (rows.isEmpty ? "" : "\(rows.count)\(count) 话") + (pdf == nil ? "" : rows.isEmpty ? "整本 PDF":" + PDF")
    }
    static func merge(_ rows:[OfflineChapter],_ records:[DownloadedRecord])->[OfflineBook] {
        let groups = Dictionary(grouping:rows.filter { $0.state == "完成" },by:\.album)
        let pdfs = Dictionary(grouping:records,by:\.albumId)
        return Set(groups.keys).union(pdfs.keys).sorted().map { id in
            OfflineBook(id:id,rows:(groups[id] ?? []).sorted { $0.sort < $1.sort },pdf:pdfs[id]?.first)
        }
    }
}
private func diskLabel(_ bytes:Int64)->String { ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) }

enum AlbumArtwork {
    static func load(_ id:String) async -> UIImage? {
        let dir = OfflineLibrary.root.appendingPathComponent("Covers")
        let url = dir.appendingPathComponent(JMCrypto.md5Hex(id)+".png")
        if let local = UIImage(contentsOfFile:url.path) { return local }
        let context = ImagePipe.shared.privacyContext
        let persist = !PrivateMode.enabled
        guard let image = await ImagePipe.shared.load(path:ImagePipe.coverPath(albumId:id)) else { return nil }
        guard persist, context == ImagePipe.shared.privacyContext, !PrivateMode.enabled else { return image }
        try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        try? image.pngData()?.write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        return image
    }
}
private struct OfflineCover:View {
    let book:OfflineBook
    @State private var thumb:UIImage?
    var body:some View {
        Color.secondary.opacity(0.08).aspectRatio(0.75,contentMode:.fit).overlay {
            if let thumb { Image(uiImage:thumb).resizable().scaledToFill() }
            else { Image(systemName:"book.closed").foregroundStyle(.secondary) }
        }.clipped().cornerRadius(CoverLayout.radius).task(id:book.id) {
            thumb = await AlbumArtwork.load(book.id)
        }
    }
}

struct OfflineShelf:View {
    @ObservedObject private var authors=ShelfAuthors.shared
    @AppStorage("plus.autoGrid") private var autoGrid = true
    @EnvironmentObject private var appState:AppState
    @ObservedObject private var store = OfflineLibrary.shared
    @EnvironmentObject private var downloads:DownloadManager
    @EnvironmentObject private var library:LibraryStore
    @State private var query = ""
    @State private var category = ""
    @AppStorage("offline.order") private var order = "下载时间"
    @State private var picking = false
    @State private var chosen = Set<String>()
    @State private var deleting = [OfflineBook]()
    @State private var directory:OfflineBook?
    @State private var pdf:DownloadedRecord?
    @State private var reader:ReaderRoute?
    @State private var detail = ""
    private func group(_ b:OfflineBook)->String {
        let c = b.rows.first?.category ?? downloads.store.category(for:b.id)
        return c.isEmpty ? "未分类":c
    }
    private func read(_ b:OfflineBook,_ row:OfflineChapter? = nil) {
        let pos = library.progressFor(albumId:b.id)
        if b.rows.isEmpty { pdf = b.pdf; return }
        guard let start = row ?? b.rows.first(where:{ $0.id == pos?.chapterId }) ?? (pos == nil ? b.rows.first:nil) else {
            directory = b; return
        }
        reader = ReaderRoute(albumId:b.id,albumName:b.title,chapters:b.rows.map { ChapterRef(id:$0.id,name:$0.name,sort:$0.sort) },
            startChapterId:start.id,startPage:pos?.chapterId == start.id ? pos?.page ?? 0 : 0,offline:true)
    }
    private func ordered(_ books:[OfflineBook])->[OfflineBook] {
        books.filter { (category.isEmpty || group($0) == category) && ShelfMatch.matches(query,$0.title,$0.id,authors.names[$0.id] ?? "") }.sorted { a,b in
            switch order {
            case "书名": return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case "占用空间": return a.bytes > b.bytes
            case "最近阅读": return (library.progressFor(albumId:a.id)?.updatedAt ?? 0) > (library.progressFor(albumId:b.id)?.updatedAt ?? 0)
            default: return a.date > b.date
            }
        }
    }
    private func card(_ b:OfflineBook)->some View {
        Button {
            if picking { if !chosen.insert(b.id).inserted { chosen.remove(b.id) } }
            else { read(b) }
        } label:{
            VStack(alignment:.leading,spacing:5) {
                OfflineCover(book:b).overlay(alignment:.topTrailing) { if picking { CoverSelection(picked:chosen.contains(b.id)) } }
                Text(b.title).font(.subheadline.bold()).lineLimit(2,reservesSpace:true)
                Text(b.summary+" · "+diskLabel(b.bytes)).font(.caption).foregroundStyle(.secondary)
                if let p = library.progressFor(albumId:b.id) { Text(p.progressLabel).font(.caption) }
            }
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).contentShape(Rectangle())
        }.buttonStyle(.plain).contextMenu {
            if !picking {
                Button("继续阅读") { read(b) }
                Button("章节与文件") { directory = b }
                Button("简介与补下章节") { detail = b.id }
                if let file = b.pdf { Button("打开整本 PDF") { pdf = file }; ShareLink(item:file.fileURL) }
                if !b.rows.isEmpty {
                    Button("校验补全") { for r in b.rows { store.change(r,"排队") } }
                    Button("导出 PDF") { Task { await store.export(b.id,pdf:true) } }
                    Button("导出 CBZ") { Task { await store.export(b.id,pdf:false) } }
                }
                Button("删除离线文件",role:.destructive) { deleting = [b] }
            }
        }
    }
    var body:some View {
        let books = OfflineBook.merge(store.rows,downloads.store.records)
        let shown = ordered(books)
        let ids = shown.map(\.id)
        NavigationStack {
            ShelfPage(query:$query,noResults:shown.isEmpty) {
                if !store.message.isEmpty { Text(store.message).padding() }
                if shown.isEmpty && query.isEmpty {
                    VStack(spacing:16) {
                        Image(systemName:"books.vertical").font(.largeTitle)
                        Text(books.isEmpty ? "暂无离线漫画":"未找到作品")
                        NavigationLink("查看下载任务") { DownloadsView(embedded:true) }
                    }.frame(maxWidth:.infinity).padding(.top,90)
                }
                ReaderCollection(items:shown,key:{ $0.id },columns:autoGrid ? 0:appState.gridColumns,extra:96,picking:picking,selected:chosen) { book in
                    card(book)
                }.padding(CoverLayout.margin)
            }.sweep(ids,$chosen,mode:$picking)
            .shelfTitle("离线漫画").shelfAuthors(books.map(\.id),query)
            .onChange(of:ids) { chosen.formIntersection($0) }
            .toolbar {
                ShelfTools(picking:$picking,selection:$chosen) {
                    Menu {
                        Picker("排序",selection:$order) { ForEach(["下载时间","最近阅读","书名","占用空间"],id:\.self) { Text($0) } }
                        Picker("分类",selection:$category) {
                            Text("全部").tag("")
                            ForEach(Set(books.map(group)).union([category]).filter { !$0.isEmpty }.sorted(),id:\.self) { Text($0) }
                        }
                    } label:{ Label("排序和分类",systemImage:"line.3.horizontal.decrease.circle") }
                    NavigationLink { DownloadsView(embedded:true) } label:{ Label("下载任务",systemImage:"arrow.down.circle") }
                }
            }
            .safeAreaInset(edge:.bottom) {
                if picking {
                    PickBar(ids:ids,selection:$chosen) {
                        Button(role:.destructive) { deleting = shown.filter { chosen.contains($0.id) } } label:{ Label("删除离线文件",systemImage:"trash") }
                    }
                }
            }
            .navigationDestination(isPresented:Binding(get:{directory != nil},set:{if !$0 { directory = nil }})) {
                if let b = directory { OfflineFiles(album:b.id,title:b.title,read:{ read($0,$1) },open:{ pdf = $0 }) }
            }
            .navigationDestination(isPresented:Binding(get:{!detail.isEmpty},set:{if !$0 { detail = "" }})) { DetailView(albumId:detail) }
            .withDestinations()
            .sheet(item:$pdf) { file in NavigationStack { LocalPdfView(url:file.fileURL,title:file.title).toolbar { Button("完成") { pdf = nil } } } }
            .fullScreenCover(item:$reader) { r in NavigationStack { ReaderView(route:r) } }
            .confirmationDialog("删除 \(deleting.count) 部作品的离线文件，共 \(diskLabel(deleting.reduce(0){$0+$1.bytes}))？",isPresented:Binding(get:{!deleting.isEmpty},set:{if !$0 { deleting = [] }}),titleVisibility:.visible,presenting:deleting) { list in
                Button("删除本地文件",role:.destructive) {
                    for b in list { for row in b.rows { store.remove(row) }; if let file = b.pdf { if !downloads.store.delete(file) { store.message = "下载记录删除失败" } } }
                    chosen.removeAll(); picking = false
                }
            }
        }
    }
}

private struct OfflineFiles:View {
    let album:String
    let title:String
    let read:(OfflineBook,OfflineChapter)->Void
    let open:(DownloadedRecord)->Void
    @ObservedObject private var store = OfflineLibrary.shared
    @EnvironmentObject private var downloads:DownloadManager
    @State private var picking = false
    @State private var chosen = Set<String>()
    @State private var confirm = false
    var body:some View {
        let b = OfflineBook(id:album,rows:store.rows.filter { $0.album == album && $0.state == "完成" }.sorted { $0.sort < $1.sort },pdf:downloads.store.record(for:album))
        let ids = (b.pdf == nil ? []:["pdf"]) + b.rows.map(\.key)
        let rows = b.rows.filter { chosen.contains($0.key) }
        let size = rows.reduce(chosen.contains("pdf") ? b.pdf?.bytes ?? 0:0){$0+$1.bytes}
        VStack {
            if !store.message.isEmpty { Text(store.message) }
            ReaderList(ids:ids,mode:$picking,selection:$chosen) { index in
                if index==0,let pdf=b.pdf {
                    Button { open(pdf) } label:{
                        Text("整本 PDF · "+diskLabel(pdf.bytes)).frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else {
                    let row=b.rows[index-(b.pdf==nil ? 0:1)]
                    Button { read(b,row) } label:{
                        HStack { Text(row.name); Spacer(); Text(diskLabel(row.bytes)).font(.caption) }
                            .frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar { PickButton(active:$picking,selection:$chosen) }
        .safeAreaInset(edge:.bottom) {
            if picking {
                PickBar(ids:ids,selection:$chosen) {
                    Menu {
                        Button("导出 PDF") { Task { await store.export(album,pdf:true,keys:chosen) } }
                        Button("导出 CBZ") { Task { await store.export(album,pdf:false,keys:chosen) } }
                        Button("校验补全") { for r in rows { store.change(r,"排队") }; chosen.removeAll() }
                    } label:{ Label("导出或校验所选章节",systemImage:"square.and.arrow.up") }.disabled(rows.isEmpty)
                    Button(role:.destructive) { confirm = true } label:{ Label("删除",systemImage:"trash") }
                }
            }
        }.confirmationDialog("删除 \(chosen.count) 项离线文件，共 \(diskLabel(size))？",isPresented:$confirm,titleVisibility:.visible) {
            Button("删除本地文件",role:.destructive) {
                for r in rows { store.remove(r) }
                if chosen.contains("pdf"),let file = b.pdf { if !downloads.store.delete(file) { store.message = "下载记录删除失败" } }
                chosen.removeAll(); picking = false
            }
        }
    }
    func toggle(_ key:String) { if !chosen.insert(key).inserted { chosen.remove(key) } }
}

private struct Transfer:Identifiable {
    let id:String
    let album:String
    let title:String
    let name:String
    let status:String
    let detail:String
    let progress:Double
    var row:OfflineChapter?
    var job:DownloadJob?
    var active:Bool { ["下载中","排队"].contains(status) }
    var finished:Bool { status == "完成" }
    var filter:String { active ? "进行中":finished ? "完成":["暂停","等待 Wi-Fi"].contains(status) ? "等待":"异常" }
    init(_ r:OfflineChapter) {
        id = r.key; album = r.album; title = r.title; name = r.name; status = r.state; row = r
        detail = "\(r.state) · \(r.count)/\(r.pages.count) 页 · "+diskLabel(r.bytes)
        progress = Double(r.count)/Double(max(1,r.pages.count))
    }
    init(_ j:DownloadJob) {
        id = j.id.uuidString; album = j.albumId; title = j.title; name = "整本 PDF"; job = j
        switch j.state {
        case .working: status = "下载中"
        case .queued: status = "排队"
        case .paused: status = "暂停"
        case .waiting: status = "等待 Wi-Fi"
        case .done: status = "完成"
        default: status = "失败"
        }
        detail = "\(j.phase) · \(j.donePages)/\(j.totalPages) 页 · "+diskLabel(j.bytes)
        progress = j.fraction
    }
}
struct DownloadsView:View {
    var embedded = false
    @ObservedObject private var store = OfflineLibrary.shared
    @EnvironmentObject private var downloads:DownloadManager
    @State private var filter = "全部"
    @State private var collapsed = Set<String>()
    @State private var picking = false
    @State private var chosen = Set<String>()
    @State private var confirm = false
    private func change(_ t:Transfer,_ pause:Bool) {
        guard !t.finished else { return }
        if let row = t.row { store.change(row,pause ? "暂停":"排队") }
        if let job = t.job { if pause { downloads.pause(job) } else { downloads.resume(job) } }
    }
    private func forget(_ t:Transfer) {
        if let row = t.row { if t.finished { store.clearRecord(row) } else { store.remove(row) } }
        if let job = t.job { downloads.discard(job) }
    }
    private func cell(_ t:Transfer)->some View {
        HStack {

            VStack(alignment:.leading,spacing:5) {
                Text(t.name).lineLimit(2)
                Text(t.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if t.finished { Image(systemName:"checkmark.circle.fill").foregroundStyle(.green) }
            else if !picking {
                Button { change(t,t.active) } label:{
                    ZStack {
                        Circle().stroke(Color.secondary.opacity(0.25),lineWidth:3)
                        Circle().trim(from:0,to:CGFloat(min(1,t.progress))).stroke(appAccent,lineWidth:3).rotationEffect(.degrees(-90))
                        Image(systemName:t.active ? "pause.fill":t.filter == "异常" ? "arrow.clockwise":"play.fill")
                    }.frame(width:34,height:34).frame(width:44,height:44)
                }.buttonStyle(.borderless).accessibilityLabel(t.active ? "暂停":"继续或重试")
            }
        }.frame(minHeight:48).contentShape(Rectangle())
    }
    var body:some View {
        let all = downloads.jobs.map(Transfer.init) + store.rows.filter { $0.cleared != true || $0.state != "完成" }.sorted { $0.sort < $1.sort }.map(Transfer.init)
        let groups = Dictionary(grouping:all.filter { filter == "全部" || $0.filter == filter },by:\.album)
        let albums = groups.keys.sorted()
        let visible = albums.filter { !collapsed.contains($0) }.flatMap { groups[$0] ?? [] }
        let ids = visible.map(\.id)
        let picks = visible.filter { chosen.contains($0.id) }
        let display:[(String,Transfer?)]=albums.flatMap { album -> [(String,Transfer?)] in
            let header: [(String,Transfer?)]=[("header/"+album,nil)]
            if collapsed.contains(album) { return header }
            return header + (groups[album] ?? []).map { ($0.id,Optional($0)) }
        }
        VStack {
            Picker("筛选",selection:$filter) {
                ForEach(["全部","进行中","等待","异常","完成"],id:\.self) { Text($0) }
            }.pickerStyle(.segmented)
            if groups.isEmpty { Text("当前没有任务").foregroundStyle(.secondary) }
            if !store.message.isEmpty { Text(store.message) }
            ReaderList(ids:display.map { $0.0 },mode:$picking,selection:$chosen,
                       excluded:Set(albums.map { "header/"+$0 })) { i in
                if let t=display[i].1 {
                    cell(t).accessibilityIdentifier("job-"+t.album)
                } else {
                    let album=String(display[i].0.dropFirst(7))
                    let list=groups[album] ?? []
                    Button { if !collapsed.insert(album).inserted { collapsed.remove(album) } } label:{
                        HStack {
                            Text(list.first?.title ?? album); Spacer(); Text("\(list.count)")
                            Image(systemName:collapsed.contains(album) ? "chevron.right":"chevron.down")
                        }.frame(minHeight:44).contentShape(Rectangle())
                    }
                }
            }
        }.navigationTitle("下载任务").navigationBarTitleDisplayMode(.inline)
        .onChange(of:ids) { chosen.formIntersection($0) }
        .toolbar {
            ToolbarItemGroup(placement:.topBarTrailing) {
                Menu {
                    Button("清除记录") { for t in all where t.finished { forget(t) } }
                    Button("全部暂停") { for t in all where t.active { change(t,true) } }
                    Button("全部继续") { for t in all where t.filter == "等待" { change(t,false) } }
                } label:{ Label("管理",systemImage:"ellipsis.circle") }
                PickButton(active:$picking,selection:$chosen)
            }
        }.safeAreaInset(edge:.bottom) {
            if picking {
                PickBar(ids:ids,selection:$chosen) {
                    Button { for t in picks where t.active { change(t,true) } } label:{ Label("暂停",systemImage:"pause.fill") }
                    Button { for t in picks where !t.active { change(t,false) } } label:{ Label("继续",systemImage:"play.fill") }
                    Button(role:.destructive) { confirm = true } label:{ Label("移除任务",systemImage:"trash") }
                }
            }
        }.confirmationDialog("移除 \(picks.count) 项任务？未完成的临时页面将删除，已完成的漫画保留。",isPresented:$confirm,titleVisibility:.visible) {
            Button("移除任务",role:.destructive) { for t in picks { forget(t) }; chosen.removeAll(); picking = false }
        }
    }
}
