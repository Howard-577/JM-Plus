import SwiftUI
import SQLite3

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
    private init() {
        try? fm.createDirectory(at:Self.root,withIntermediateDirectories:true)
        guard sqlite3_open(Self.root.appendingPathComponent("library.sqlite").path,&db) == SQLITE_OK,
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
            save(OfflineChapter(album:album.id,title:album.name,id:ch.id,name:ch.name,sort:ch.sort))
        }
        resumeAll()
    }
    func change(_ row:OfflineChapter,_ status:String) {
        guard var item = rows.first(where:{$0.key == row.key}) else { return }
        if active == row.key { runner?.cancel() }
        item.state = status
        save(item)
        resumeAll()
    }
    func remove(_ row:OfflineChapter) {
        if active == row.key { runner?.cancel() }
        guard sqlite3_exec(db,"DELETE FROM jobs WHERE k='\(row.key)'",nil,nil,nil) == SQLITE_OK else { message = "删除失败"; return }
        rows.removeAll { $0.key == row.key }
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
                            try data.write(to:dest,options:.atomic)
                        }
                        row.count += 1
                        row.bytes += Int64(try dest.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
                        guard save(row) else { return }
                        await Task.yield()
                    }
                    try Task.checkCancellation()
                    row.state = "完成"
                } catch {
                    if Task.isCancelled { return }
                    row.state = (error as? OfflineError)?.rawValue ?? "失败"
                }
                guard save(row) else { return }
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
        for row in rows where row.state == "等待 Wi-Fi" { change(row,"排队") }
    }
    func chapter(_ id:String) -> ChapterData? {
        guard let row = rows.first(where:{$0.id == id && $0.state == "完成"}) else { return nil }
        return ChapterData(dict:["id":id,"name":row.name,"images":row.pages])
    }
    func export(_ album:String, pdf:Bool) async {
        let group = rows.filter { $0.album == album && $0.state == "完成" }.sorted { $0.sort < $1.sort }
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
    @MainActor static func image(chapter:String,file:String,stem:String,offline:Bool) async -> UIImage? {
        if chapter.hasPrefix("wn:") { return await SecondaryPages.image(chapter,file) }
        let local = OfflineLibrary.shared.rows.first { $0.id == chapter && $0.state == "完成" }?.url(file)
        if let url = local, offline || url.pathExtension == "png",
           let image = UIImage(contentsOfFile:url.path) { return image }
        guard !offline else { return nil }
        if let image = await ImagePipe.shared.load(path:ImagePipe.pagePath(chapterId:chapter,file:file),
              scrambleNum:ImagePipe.splitNum(chapterId:chapter,stem:stem)) { return image }
        return local.flatMap { UIImage(contentsOfFile:$0.path) }

    }
}

struct OfflinePicker:View {
    let album:AlbumDetail
    @State private var selected = Set<String>()
    @Environment(\.dismiss) var dismiss
    var chapters:[ChapterRef] { album.chapters.isEmpty ? [ChapterRef(id:album.id,name:album.name,sort:1)] : album.chapters }
    var body:some View {
        VStack {
            HStack {
                Button("全选") { selected = Set(chapters.map(\.id)) }
                Button("反选") { selected = Set(chapters.map(\.id)).subtracting(selected) }
                Button("未下载") {
                    selected = Set(chapters.map(\.id)).subtracting(OfflineLibrary.shared.rows.filter { $0.state == "完成" }.map(\.id))
                }
                NavigationLink("任务") { OfflineView() }
            }.buttonStyle(.borderless)
            ChapterDirectory(chapters:chapters,current:nil,selected:selected) { ch in
                if !selected.insert(ch.id).inserted { selected.remove(ch.id) }
            }
        }.navigationTitle("选择章节").toolbar {
            Button("保存 \(selected.count)") {
                OfflineLibrary.shared.enqueue(album,chapters.filter { selected.contains($0.id) })
                dismiss()
            }.disabled(selected.isEmpty)
        }
    }
}

struct OfflineView:View {
    @ObservedObject var store = OfflineLibrary.shared
    @EnvironmentObject var library:LibraryStore
    @State private var filter = "全部"
    @State private var pending:OfflineChapter?
    private var visible:[OfflineChapter] {
        store.rows.filter { row in
            switch filter {
            case "下载中": return ["下载中","排队"].contains(row.state)
            case "已完成": return row.state == "完成"
            case "等待": return ["等待 Wi-Fi","暂停"].contains(row.state)
            case "异常": return ["失败","空间不足","缺页"].contains(row.state)
            default: return true
            }
        }
    }
    @State private var route:ReaderRoute?
    var body:some View {
        List {
            Picker("状态",selection:$filter) {
                ForEach(["全部","下载中","已完成","等待","异常"],id:\.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
            if !store.message.isEmpty { Text(store.message) }
            if store.rows.isEmpty { Text("在漫画详情中选择章节保存") }
            ForEach(Array(Set(visible.map(\.album))).sorted(),id:\.self) { album in
                let rows = visible.filter { $0.album == album }.sorted { $0.sort < $1.sort }
                Section(rows.first?.title ?? album) {
                    ForEach(rows) { row in
                        VStack(alignment:.leading) {
                            Text(row.name)
                            Text("\(row.state) · \(row.count)/\(row.pages.count) · \(ByteCountFormatter.string(fromByteCount:row.bytes,countStyle:.file))").font(.caption)
                            HStack {
                                if row.state == "完成" {
                                    Button("阅读") {
                                        let chapters = rows.filter { $0.state == "完成" }.map { ChapterRef(id:$0.id,name:$0.name,sort:$0.sort) }
                                        let pos = library.progressFor(albumId:album)
                                        route = ReaderRoute(albumId:album,albumName:row.title,chapters:chapters,startChapterId:row.id,startPage:pos?.chapterId == row.id ? pos?.page ?? 0 : 0,offline:true)
                                    }
                                }
                                let running = ["排队","下载中"].contains(row.state)
                                Button(running ? "暂停" : row.state == "完成" ? "校验补全" : "继续") { store.change(row,running ? "暂停":"排队") }
                            }.buttonStyle(.borderless)
                        }.swipeActions { Button("删除",role:.destructive) { pending = row } }
                    }
                    if rows.contains(where:{$0.state == "完成"}) {
                        Menu("导出已完成章节") {
                            Button("PDF") { Task { await store.export(album,pdf:true) } }
                            Button("CBZ") { Task { await store.export(album,pdf:false) } }
                        }
                    }
                }
            }
        }.modifier(DockListMargin()).confirmationDialog("删除此章节及其本地文件？",isPresented:Binding(get:{pending != nil},set:{if !$0 { pending = nil }}),presenting:pending) { row in
            Button("删除本地文件",role:.destructive) { store.remove(row) }
        }.navigationTitle("离线漫画库").fullScreenCover(item:$route) { r in NavigationStack { ReaderView(route:r) } }
    }
}
