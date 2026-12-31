// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ImageIO

// MARK: - local image loading (downsampled, file-backed)

enum LocalImageLoader {
    static func thumbnail(_ url: URL, maxPixel: Int) -> UIImage? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return UIImage(contentsOfFile: url.path)
        }
        return UIImage(cgImage: cg)
    }
}

private struct LocalThumbView: View {
    let url: URL?
    var maxPixel: Int = 480
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(Color.secondary.opacity(0.15))
            }
        }
        .task(id: url?.path) {
            guard let url else { return }
            let loaded = await Task.detached(priority: .utility) {
                LocalImageLoader.thumbnail(url, maxPixel: maxPixel)
            }.value
            if let loaded { image = loaded }
        }
    }
}

// MARK: - bookshelf: the books on THIS device
//
// Two independent axes, both requested by the owner:
//  - source: 全部 / JM下载 / 本地导入 (segmented control)
//  - type:   全部 / 漫画 / 小说 (chips) — imports are auto-classified by
//    format at import time (CBZ/ZIP/PDF -> 漫画, EPUB/TXT -> 小说);
//    JM downloads are always 漫画.
// ShelfHub hosts the cloud and local favorites view.

private enum ShelfItem: Identifiable {
    case download(DownloadedRecord)
    case local(LocalBook)
    var id: String {
        switch self {
        case .download(let r): return "dl-" + r.albumId
        case .local(let b): return "local-" + b.id
        }
    }
    var title: String {
        switch self {
        case .download(let r): return r.title
        case .local(let b): return b.title
        }
    }
    var isNovel: Bool {
        switch self {
        case .download: return false
        case .local(let b): return b.kind == .novel
        }
    }
}

/// Scroll-linked shrink/fade for the 最近阅读 rail cells (iOS 17+;
/// older systems just get the plain rail).
private struct RailCellEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.scrollTransition { cell, phase in
                cell.scaleEffect(phase.isIdentity ? 1 : 0.9)
                    .opacity(phase.isIdentity ? 1 : 0.45)
            }
        } else {
            content
        }
    }
}

private struct TargetLayoutIfAvailable: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.scrollTargetLayout()
        } else {
            content
        }
    }
}

/// UIKit document picker (delegate-based), presented as a sheet.
/// Replaces SwiftUI's `.fileImporter`, whose completion never fired on
/// the owner's device (builds 61/62/64: picked a file, tapped Open,
/// zero reaction — no status line, no result alert, no log entry, and
/// the LocalBooks folder stayed empty, so the chain died before
/// `importFiles` was ever called). `asCopy: true` makes the system hand
/// us a plain copy inside the app container, so the import chain no
/// longer depends on security-scoped URLs at all.
private struct DocumentPickerView: UIViewControllerRepresentable {
    var onPick: ([URL]) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.data], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPickerView
        init(parent: DocumentPickerView) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

struct BookshelfView: View {
    @State private var importTask: Task<Void,Never>?
    @State private var query=""
    @State private var pdfInfo=[String:String]()
    @EnvironmentObject var shelf: LocalBookStore
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var library: LibraryStore
    @State private var readerRoute: ReaderRoute?
    let segment:Int        // 0 全部 1 下载 2 导入
    @State private var typeFilter = 0     // 0 全部 1 漫画 2 小说 (全部/导入 segments)
    @State private var dlCategory = "__all__"   // downloads segment: JM category filter
    @State private var showImporter = false
    @State private var toast = ""
    @State private var note: String?
    @State private var pendingDelete: LocalBook?
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var showBatchConfirm = false

    @State private var targetBook:ShelfItem?

    private var visibleLocals: [LocalBook] {
        shelf.books.filter { b in
            guard ShelfMatch.matches(query,b.title,"",[b.sourceName,b.searchMetadata ?? "",pdfInfo[b.id] ?? ""].joined(separator:" ")) else { return false }
            switch typeFilter {
            case 1: return b.kind != .novel
            case 2: return b.kind == .novel
            default: return true
            }
        }
    }

    private var visibleDownloads: [DownloadedRecord] {
        if segment == 1 {
            switch dlCategory {
            case "__all__": return downloads.store.records
            case "__none__": return downloads.store.records.filter { downloads.store.category(for: $0.albumId).isEmpty }
            default: return downloads.store.records.filter { downloads.store.category(for: $0.albumId) == dlCategory }
            }
        }
        return typeFilter == 2 ? [] : downloads.store.records
    }

    private var downloadCategories: [String] {
        Array(Set(downloads.store.records.map { downloads.store.category(for: $0.albumId) }.filter { !$0.isEmpty })).sorted()
    }

    private var hasUncategorizedDownloads: Bool {
        downloads.store.records.contains { downloads.store.category(for: $0.albumId).isEmpty }
    }

    private var allItems: [ShelfItem] {
        let d = visibleDownloads.map(ShelfItem.download)
        let l = visibleLocals.map(ShelfItem.local)
        switch segment {
        case 1: return d
        case 2: return l
        default:
            return (d + l).sorted { activity($0) > activity($1) }
        }
    }

    private func activity(_ item: ShelfItem) -> Double {
        switch item {
        case .download(let r): return r.date
        case .local(let b): return shelf.lastActivity(b)
        }
    }

    private func toggleSelection(_ item: ShelfItem) {
        if selection.contains(item.id) { selection.remove(item.id) }
        else { selection.insert(item.id) }
    }

    private var batchConfirmText: String {
        let sel = allItems.filter { selection.contains($0.id) }
        let locals = sel.filter { if case .local = $0 { return true } else { return false } }.count
        let dls = sel.count - locals
        if locals > 0 && dls > 0 {
            return "包含 \(locals) 本导入书（文件删除后无法恢复）和 \(dls) 本下载（可重新下载）。"
        } else if locals > 0 {
            return "\(locals) 本导入书的文件将被删除，无法恢复。"
        }
        return "\(dls) 本下载将被删除，可重新下载。"
    }

    private func performBatchDelete() {
        for item in allItems where selection.contains(item.id) {
            switch item {
            case .download(let r): if !downloads.store.delete(r) { note = "下载记录删除失败" }
            case .local(let b): do { try shelf.delete(b) } catch { note = shelf.storageIssue ?? "删除失败，请检查书架" }
            }
        }
        selection.removeAll()
        selecting = false
    }

    private var batchBar: some View {
        PickBar(ids:allItems.map(\.id),selection:$selection) {
            Button(role:.destructive) { showBatchConfirm = true } label:{ Label("删除",systemImage:"trash") }
        }
    }

    /// Runs the import for files chosen in the document picker. The
    /// result note is set after a short delay on purpose: presenting
    /// the alert in the same moment the picker sheet dismisses can get
    /// the presentation dropped on iOS 27.
    private func handlePickedFiles(_ urls: [URL]) {
        guard !urls.isEmpty else {
            shelf.noteImport("选择器返回：空结果")
            return
        }
        shelf.noteImport("选择器返回成功：\(urls.count) 个文件")
        importTask = Task {
            let r = await shelf.importFiles(urls)
            var parts: [String] = []
            if !r.added.isEmpty { parts.append("已导入 \(r.added.count) 本") }
            if !r.failed.isEmpty { parts.append("失败：\n\(r.failed.joined(separator: "\n"))") }
            try? await Task.sleep(nanoseconds: 350_000_000)
            if r.failed.isEmpty && !r.added.isEmpty { toast = parts.joined(); return }
            note = parts.isEmpty ? "没有导入任何文件" : parts.joined(separator: "\n")
        }
    }

    /// 最近阅读 = the online reading history (LibraryStore.progress),
    /// most recent first. This is what the owner asked for on the shelf:
    /// it must show up from his actual reading, not only after imports.
    private var recentReads: [(albumId: String, entry: LibraryStore.ProgressEntry)] {
        _ = library.progressTick   // refresh after a reader closes
        return library.visibleHistory
            .map { (albumId: $0.key, entry: $0.value) }
            .sorted { $0.entry.updatedAt > $1.entry.updatedAt }
            .prefix(10).map { $0 }
    }

    var body: some View {
        NavigationStack {
            ShelfPage(query:$query,noResults:!query.isEmpty && allItems.isEmpty) {
                controls
                content
            }
            .task(id:shelf.books.map { $0.id }) {
                var found=[String:String]()
                for book in shelf.books where book.kind == .pdf && pdfInfo[book.id]==nil {
                    guard !Task.isCancelled else { return }
                    let url=shelf.fileURL(book,book.sourceName)
                    let value=await Task.detached(priority:.utility) {
                        let attrs=PDFDocument(url:url)?.documentAttributes
                        return [PDFDocumentAttribute.titleAttribute, .authorAttribute, .subjectAttribute].compactMap { attrs?[$0] as? String }.joined(separator:" ")
                    }.value
                    found[book.id]=value
                }
                if !found.isEmpty { pdfInfo.merge(found) { _,new in new } }
            }
            .shelfTitle(segment == 1 ? "离线漫画":"本地导入")
            .sweep(allItems.map(\.id),$selection,mode:$selecting)
            .onChange(of:allItems.map(\.id)) { selection.formIntersection($0) }
            .overlay(alignment:.top) {
                if !toast.isEmpty { Text(toast).padding().glassSurface(Capsule()).task(id:toast) {
                    do { try await Task.sleep(nanoseconds:2_000_000_000); toast = "" } catch {}
                } }
            }
            .fullScreenCover(item: $readerRoute) { route in
                ReaderView(route: route)
            }
            .toolbar {
                ShelfTools(picking:$selecting,selection:$selection,enabled:!allItems.isEmpty) {
                    if segment == 2 && !selecting { Button { showImporter = true } label: { Label("导入", systemImage: "plus") } }
                }
            }
            .overlay {
                if shelf.isImporting {
                    ZStack {
                        Color.black.opacity(0.25).ignoresSafeArea()
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("导入中…").font(.subheadline)
                            Button("取消导入",role:.cancel) { importTask?.cancel() }
                        }
                        .padding(22)
                        .glassSurface(RoundedRectangle(cornerRadius: 16))
                    }
                }
            }
            .safeAreaInset(edge:.bottom,spacing:0) {
                if selecting { batchBar }
            }
            .onAppear {
                if let issue = shelf.storageIssue { note = issue }
                else if !downloads.store.readable { note = "下载记录无法读取，已暂停写入" }
            }
            .alert("删除所选书籍？", isPresented: $showBatchConfirm) {
                Button("取消", role: .cancel) { }
                Button("删除", role: .destructive) { performBatchDelete() }
            } message: {
                Text(batchConfirmText)
            }
            .onChange(of: segment) { _ in selection.removeAll() }
            .onChange(of: typeFilter) { _ in selection.removeAll() }
            .onChange(of: dlCategory) { _ in selection.removeAll() }
            .sheet(isPresented: $showImporter) {
                DocumentPickerView { urls in
                    handlePickedFiles(urls)
                } onCancel: {
                    shelf.noteImport("选择器已取消")
                }
            }
            .alert("书架提示", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
                Button("好", role: .cancel) { note = nil }
            } message: {
                Text(note ?? "")
            }
            .confirmationDialog(
                pendingDelete.map { "删除《\($0.title)》？" } ?? "",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除文件", role: .destructive) {
                    if let b = pendingDelete { do { try shelf.delete(b) } catch { note = shelf.storageIssue ?? "删除失败，请检查书架" } }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("导入的文件删除后无法恢复。")
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .fontWeight(selected ? .bold : .regular)
                .foregroundColor(selected ? .white : .primary)
                .padding(.horizontal, 13).padding(.vertical, 6)
                .background { if selected { Capsule().fill(appAccent) } }
                .glassSurface(Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if segment == 1 {
                        chip("全部", selected: dlCategory == "__all__") { dlCategory = "__all__" }
                        ForEach(downloadCategories, id: \.self) { cat in
                            chip(cat, selected: dlCategory == cat) { dlCategory = cat }
                        }
                        if hasUncategorizedDownloads {
                            chip("未分类", selected: dlCategory == "__none__") { dlCategory = "__none__" }
                        }
                    } else {
                        chip("全部", selected: typeFilter == 0) { typeFilter = 0 }
                        chip("漫画", selected: typeFilter == 1) { typeFilter = 1 }
                        chip("小说", selected: typeFilter == 2) { typeFilter = 2 }
                    }
                }
            }
        }
        .padding(.horizontal, CoverLayout.margin).padding(.top, 6).padding(.bottom, 8)
    }

    @ViewBuilder
    private var content: some View {
        let items = allItems
        let reads = (segment == 0 && typeFilter == 0) ? recentReads : []
        if items.isEmpty && reads.isEmpty && query.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "books.vertical")
                    .font(.system(size: 44)).foregroundColor(.secondary)
                Text(emptyTitle).font(.headline)
                Text(emptyHint)
                    .font(.subheadline).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                    if !reads.isEmpty {
                        Text("最近阅读").font(.headline)
                            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(reads, id: \.albumId) { read in
                                    Button {
                                        readerRoute = ReaderRoute(
                                            albumId: read.albumId,
                                            albumName: read.entry.albumName ?? "",
                                            chapters: [],
                                            startChapterId: read.entry.chapterId,
                                            startPage: read.entry.page)
                                    } label: {
                                        recentReadCell(read)
                                    }
                                    .buttonStyle(.plain)
                                    .modifier(RailCellEffect())
                                }
                            }
                            .padding(.horizontal, 16)
                            .modifier(TargetLayoutIfAvailable())
                        }
                        .padding(.bottom, 10)
                    }
                    if items.isEmpty && query.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "tray.and.arrow.down")
                                .font(.system(size: 26)).foregroundColor(appAccent)
                            Text("书架上还没有本地的书").font(.subheadline).fontWeight(.semibold)
                            Text("下载的漫画会出现在这里\n也可以导入自己的漫画和小说文件")
                                .font(.caption).foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            Button { showImporter = true } label: {
                                Text("导入文件")
                                    .font(.subheadline).fontWeight(.semibold)
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 18).padding(.vertical, 8)
                                    .background(Capsule().fill(appAccent))
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 22).padding(.horizontal, 18)
                        .glassSurface(RoundedRectangle(cornerRadius: 16))
                        .padding(.horizontal, 16).padding(.top, 24)
                    }
                    ReaderCollection(items:items,key:{ $0.id },columns:3,picking:selecting,selected:selection) { item in
                        CardAction {
                            if selecting { toggleSelection(item) } else { targetBook=item }
                        } content:{
                            cell(item).environmentObject(shelf)
                                .overlay(alignment:.topTrailing) {
                                    if selecting { CoverSelection(picked:selection.contains(item.id)) }
                                }
                        }.contextMenu {
                            if !selecting {
                                switch item {
                                case .download(let r):
                                    Button("删除下载",role:.destructive) { if !downloads.store.delete(r) { note = "下载记录删除失败" } }
                                case .local(let b):
                                    Button("删除文件",role:.destructive) { pendingDelete=b }
                                }
                            }
                        }
                    }
                    .navigationDestination(isPresented:Binding(get:{ targetBook != nil },set:{ if !$0 { targetBook=nil } })) {
                        if let targetBook { destination(for:targetBook) }
                    }
                    .padding(.horizontal, CoverLayout.margin).padding(.top, 12).padding(.bottom, 16)
            }
        }
    }

    private var emptyTitle: String {
        switch segment {
        case 1: return "暂无整本 PDF"
        case 2: return "还没有导入的书"
        default: return "书架还是空的"
        }
    }

    private var emptyHint: String {
        switch segment {
        case 1: return "整本下载将显示在这里，分话下载按作品归组"
        case 2: return "点右上角导入自己的漫画或小说\n支持 CBZ / ZIP / PDF / EPUB / TXT"
        default: return "下载的书和导入的漫画、小说都会放在这里"
        }
    }

    @ViewBuilder
    private func destination(for item: ShelfItem) -> some View {
        switch item {
        case .download(let r):
            LocalPdfView(url: r.fileURL, title: r.title)
        case .local(let b):
            localDestination(b)
        }
    }

    @ViewBuilder
    private func localDestination(_ book: LocalBook) -> some View {
        switch book.kind {
        case .comic: LocalComicReaderView(book: book)
        case .pdf: LocalPdfView(url: shelf.fileURL(book, book.sourceName), title: book.title)
        case .novel: NovelReaderView(book: book)
        }
    }

    @ViewBuilder
    private func cell(_ item: ShelfItem) -> some View {
        switch item {
        case .download(let r): DownloadCell(record: r)
        case .local(let b): LocalBookCell(book: b)
        }
    }

    private func recentReadCell(_ read: (albumId: String, entry: LibraryStore.ProgressEntry)) -> some View {
        RemoteImage(path: ImagePipe.coverPath(albumId: read.albumId))
            .aspectRatio(3 / 4, contentMode: .fill)
            .frame(width: 96, height: 128)
            .clipped()
            .cornerRadius(10)
            .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
    }

    @ViewBuilder
    private func cover(_ item: ShelfItem) -> some View {
        switch item {
        case .download(let r):
            RemoteImage(path: ImagePipe.coverPath(albumId: r.albumId))
        case .local(let b):
            if let rel = b.coverRel {
                LocalThumbView(url: shelf.fileURL(b, rel))
            } else {
                ZStack {
                    Rectangle().fill(LinearGradient(colors: [appAccent.opacity(0.75), accentBlue.opacity(0.75)],
                                                    startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: b.kind == .novel ? "text.book.closed" : "photo")
                        .foregroundColor(.white)
                }
            }
        }
    }
}

private struct DownloadCell: View {
    let record: DownloadedRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.aspectRatio(3 / 4, contentMode:.fit)
                .overlay(RemoteImage(path:ImagePipe.coverPath(albumId:record.albumId),targetWidth:400))
                .clipShape(RoundedRectangle(cornerRadius:CoverLayout.radius))
            Text(record.title).font(.caption).fontWeight(.medium).lineLimit(2,reservesSpace:true)
            Text(record.chapters > 1 ? "下载 · \(record.chapters) 章" : "下载 · \(record.pages) 页")
                .font(.caption2).foregroundColor(.secondary).lineLimit(1)
        }
    }
}

private struct LocalBookCell: View {
    let book: LocalBook
    @EnvironmentObject var shelf: LocalBookStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                if let rel = book.coverRel {
                    LocalThumbView(url: shelf.fileURL(book, rel))
                } else {
                    ZStack {
                        Rectangle().fill(LinearGradient(colors: [appAccent.opacity(0.75), accentBlue.opacity(0.75)],
                                                        startPoint: .topLeading, endPoint: .bottomTrailing))
                        VStack(spacing: 6) {
                            Image(systemName: book.kind == .novel ? "text.book.closed" : "photo")
                                .font(.system(size: 22)).foregroundColor(.white)
                            Text(book.title).font(.caption2).foregroundColor(.white)
                                .lineLimit(3).multilineTextAlignment(.center).padding(.horizontal, 6)
                        }
                    }
                }
                Text(formatBadge)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .padding(5)
            }
            .aspectRatio(3 / 4, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(book.title).font(.caption).fontWeight(.medium).lineLimit(2)
            Text(subtitle).font(.caption2).foregroundColor(.secondary).lineLimit(1)
        }
    }

    private var formatBadge: String {
        let ext = (book.sourceName as NSString).pathExtension.uppercased()
        if !ext.isEmpty { return ext }
        switch book.kind {
        case .comic: return "CBZ"
        case .pdf: return "PDF"
        case .novel: return "TXT"
        }
    }

    private var subtitle: String {
        _ = shelf.progressTick   // refresh progress text when a reader closes
        switch book.kind {
        case .comic:
            let p = shelf.lastPage(book)
            return p > 0 ? "看到第 \(p + 1) / \(book.pageFiles.count) 页" : "漫画 · \(book.pageFiles.count) 页"
        case .pdf:
            return book.pageCount > 0 ? "PDF · \(book.pageCount) 页" : "PDF"
        case .novel:
            let c = shelf.lastChapter(book)
            return c > 0 ? "看到第 \(c + 1) / \(book.chapterTitles.count) 章" : "小说 · \(book.chapterTitles.count) 章"
        }
    }
}

// MARK: - local comic reader (vertical continuous scroll over extracted pages)

struct LocalComicReaderView: View {
    let book: LocalBook
    @EnvironmentObject var shelf: LocalBookStore
    @State private var current = 0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(book.pageFiles.enumerated()), id: \.offset) { idx, name in
                        LocalPageView(url: shelf.fileURL(book, "pages/\(name)"))
                            .readingRow(idx).id(idx)
                    }
                }
            }
            .modifier(ReadingViewport(proxy: proxy, count: book.pageFiles.count,
                saved: shelf.lastPage(book), current: $current) { page in
                shelf.saveProgress(bookId: book.id, page: page)
            })
            .overlay(alignment: .bottom) {
                if !book.pageFiles.isEmpty {
                    Text("\(current + 1) / \(book.pageFiles.count)")
                        .font(.caption).fontWeight(.medium)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .glassSurface(Capsule())
                        .padding(.bottom, 10)
                }
            }
        }
        .background(Color.black)
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { shelf.noteReaderClosed() }
    }
}

private struct ReadingRows: PreferenceKey {
    static var defaultValue: [Int: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    func readingRow(_ index: Int) -> some View {
        anchorPreference(key: ReadingRows.self, value: .bounds) { [index: $0] }
    }
}

private struct ReadingViewport: ViewModifier {
    let proxy: ScrollViewProxy
    let count: Int
    let saved: Int
    @Binding var current: Int
    let save: (Int) -> Void
    @State private var positioned = false
    @State private var pending: Int?

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(ReadingRows.self) { rows in
            GeometryReader { geo in
                let viewport = CGRect(origin: .zero, size: geo.size)
                let visible = rows.compactMap { index, anchor -> Int? in
                    geo[anchor].intersects(viewport) ? index : nil
                }.sorted()
                Color.clear
                    .onChange(of: pending) { _ in observe(visible) }
                    .onChange(of: visible) { observe($0) }
            }.allowsHitTesting(false)
        }
        .task(id: count) {
            pending = nil
            positioned = false
            guard count > 0 else { return }
            current = min(max(saved, 0), count - 1)
            await Task.yield()
            guard !Task.isCancelled else { return }
            proxy.scrollTo(current, anchor: .top)
            pending = current
        }
    }

    // Lazy stacks create offscreen rows. Keep the restored row until it actually leaves.
    private func observe(_ visible: [Int]) {
        if let pending, visible.contains(pending) {
            self.pending = nil
            positioned = true
        }
        guard positioned, let first = visible.first, !visible.contains(current) else { return }
        current = first
        save(first)
    }
}

private struct LocalPageView: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(Color(white: 0.12))
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .overlay(ProgressView().tint(.gray))
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: url.path) {
            let loaded = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile:url.path)
            }.value
            if let loaded { image = loaded }
        }
    }
}

// MARK: - novel reader (scroll / paged modes, build 68)

struct NovelReaderView: View {
    let book: LocalBook
    @EnvironmentObject var shelf: LocalBookStore
    @State private var chapters: [NovelChapter] = []
    // paged mode
    @State private var layouts: [NovelChapterLayout] = []
    @State private var pages: [(chapter: Int, page: Int)] = []
    @State private var chapterStarts: [Int] = []
    @State private var current = 0
    @State private var generation = 0
    @State private var rebuildTask: Task<Void, Never>?
    // scroll mode
    @State private var scrollChapter = 0
    @State private var jumpChapter: Int? = nil
    @State private var jumpNonce = 0
    @StateObject private var metrics = NovelScrollMetrics()
    @State private var showToc = false
    @State private var chromeHidden = false
    @AppStorage("jm.novelFontSize") private var fontSize: Double = 18
    @AppStorage("jm.novelMode") private var mode: String = "scroll"

    private var isPaged: Bool { mode == "paged" }
    private var curChapter: Int {
        isPaged ? (pages.indices.contains(current) ? pages[current].chapter : 0) : scrollChapter
    }
    private var curPageInChapter: Int { pages.indices.contains(current) ? pages[current].page : 0 }
    private var curChapterPages: Int {
        layouts.indices.contains(curChapter) ? layouts[curChapter].ranges.count : 0
    }
    private var indicatorText: String {
        if isPaged {
            return "第 \(curChapter + 1) 章 · \(curPageInChapter + 1)/\(max(1, curChapterPages)) 页"
        }
        return "第 \(curChapter + 1) / \(max(1, chapters.count)) 章"
    }

    var body: some View {
        Group {
            if isPaged { pagedBody } else { scrollBody }
        }
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar(chromeHidden ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(chromeHidden)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showToc = true } label: { Label("目录", systemImage: "list.bullet") }
                    Divider()
                    Picker("阅读模式", selection: $mode) {
                        Text("上下滚动").tag("scroll")
                        Text("左右翻页").tag("paged")
                    }
                    Divider()
                    Button { fontSize = max(14, fontSize - 1) } label: { Label("减小字号", systemImage: "textformat.size.smaller") }
                    Button { fontSize = min(26, fontSize + 1) } label: { Label("增大字号", systemImage: "textformat.size.larger") }
                } label: {
                    Image(systemName: "textformat.size")
                }
            }
        }
        .sheet(isPresented: $showToc) { tocSheet }
        .onDisappear { shelf.noteReaderClosed() }
    }

    private func toggleChrome() {
        withAnimation(.easeInOut(duration: 0.22)) { chromeHidden.toggle() }
    }

    // MARK: paged mode (UIPageViewController, build 67)

    private var pagedBody: some View {
        GeometryReader { geo in
            let pageSize = CGSize(width: min(760,max(80, geo.size.width - 40)),
                                  height: max(80, geo.size.height - 84))
            ZStack(alignment: .top) {
                if layouts.isEmpty {
                    ProgressView("加载中…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    NovelPageHost(layouts: layouts, pages: pages,
                                  generation: generation, current: $current,
                                  onCenterTap: { toggleChrome() })
                        .frame(width: pageSize.width, height: pageSize.height)
                        .padding(.top, 10)
                }
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        if !pages.isEmpty {
                            NovelPageBadge(text: "\(current + 1) / \(pages.count)")
                        }
                    }
                }
                .padding(.trailing, 14)
                .padding(.bottom, 12)
            }
            .onAppear {
                if chapters.isEmpty { chapters = shelf.novelChapters(book) }
                scheduleRebuild(pageSize: pageSize)
            }
            .onChange(of: geo.size) { _ in scheduleRebuild(pageSize: pageSize) }
            .onChange(of: fontSize) { _ in scheduleRebuild(pageSize: pageSize) }
            .onChange(of: chapters.count) { _ in scheduleRebuild(pageSize: pageSize) }
        }
        .onChange(of: current) { _ in saveProgress() }
        .onDisappear {
            rebuildTask?.cancel()
            layouts = []
            pages = []
            chapterStarts = []
        }
    }

    // MARK: scroll mode (continuous, whole book)

    private var scrollBody: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(chapters.indices, id: \.self) { ci in
                            chapterSection(ci).readingRow(ci).id(ci)
                        }
                        Color.clear.frame(height: 48)
                    }
                    .frame(maxWidth:760)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .background {
                        ScrollViewTracker { off, total, vp in
                            metrics.offset = off
                            metrics.contentHeight = total
                            metrics.update(viewport: vp)
                        }
                    }
                }
                .modifier(ReadingViewport(proxy: proxy, count: chapters.count,
                    saved: shelf.lastChapter(book), current: $scrollChapter) { chapter in
                    shelf.saveProgress(bookId: book.id, chapter: chapter)
                })
                NovelScrollIndicator(metrics: metrics)
                    .padding(.trailing, 14)
                    .padding(.bottom, 12)
            }
            .onTapGesture { toggleChrome() }
            .onAppear {
                if chapters.isEmpty { chapters = shelf.novelChapters(book) }
            }
            .onChange(of: jumpNonce) { _ in
                guard let t = jumpChapter, chapters.indices.contains(t) else { return }
                scrollChapter = t
                proxy.scrollTo(t, anchor: .top)
                shelf.saveProgress(bookId: book.id, chapter: t)
            }
        }
    }

    private func chapterSection(_ ci: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(chapters[ci].title)
                .font(.system(size: fontSize + 5, weight: .bold))
                .padding(.top, ci == 0 ? 4 : 26)
            ForEach(chapters[ci].contentBlocks.indices, id: \.self) { bi in
                blockView(chapters[ci].contentBlocks[bi])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: NovelBlock) -> some View {
        if block.kind == "image", let rel = block.file {
            NovelBlockImage(url: shelf.dir(of: book).appendingPathComponent(rel))
                .padding(.vertical, 6)
        } else if let text = block.text {
            VStack(alignment: .leading, spacing: fontSize * 0.3) {
                ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                    let p = line.trimmingCharacters(in: .whitespaces)
                    if p.isEmpty {
                        Spacer().frame(height: fontSize * 0.4)
                    } else {
                        Text("　　" + p)
                            .font(.system(size: fontSize))
                            .lineSpacing(fontSize * 0.45)
                    }
                }
            }
        }
    }

    // MARK: shared chrome

    private var tocSheet: some View {
        NavigationStack {
            ReaderList(ids:chapters.indices.map { String($0) }) { i in
                let ch=chapters[i]
                Button {
                    goChapter(i)
                    showToc = false
                } label: {
                    HStack {
                        Text(ch.title).lineLimit(1)
                        Spacer()
                        if i == curChapter { Image(systemName: "checkmark").foregroundColor(appAccent) }
                    }.frame(minHeight:44).contentShape(Rectangle())
                }
                .foregroundColor(.primary)
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }

    private func goChapter(_ ch: Int) {
        guard ch >= 0, ch < chapters.count else { return }
        if isPaged {
            guard chapterStarts.indices.contains(ch) else { return }
            current = chapterStarts[ch]
        } else {
            jumpChapter = ch
            jumpNonce += 1
        }
    }

    private func saveProgress() {
        guard pages.indices.contains(current) else { return }
        shelf.saveProgress(bookId: book.id, chapter: pages[current].chapter,
                           novelPage: pages[current].page)
    }

    /// (Re)paginates the whole book for the current page size and
    /// font size (paged mode). The reading position is preserved by
    /// character offset; the first build restores the saved
    /// chapter/page.
    private func scheduleRebuild(pageSize: CGSize) {
        let chs = chapters
        guard !chs.isEmpty else { return }
        let initial = layouts.isEmpty
        var targetChapter = shelf.lastChapter(book)
        var targetOffset: Int? = nil
        let targetPage = max(0, shelf.lastNovelPage(book))
        if !initial, pages.indices.contains(current), layouts.indices.contains(pages[current].chapter) {
            targetChapter = pages[current].chapter
            let lay = layouts[targetChapter]
            let pic = pages[current].page
            if lay.ranges.indices.contains(pic) { targetOffset = lay.ranges[pic].location }
        }
        let dir = shelf.dir(of: book)
        let fs = CGFloat(fontSize)
        rebuildTask?.cancel()
        rebuildTask = Task {
            try? await Task.sleep(nanoseconds: 120_000_000)
            if Task.isCancelled { return }
            let built = await Task.detached(priority: .userInitiated) {
                NovelPager.buildAll(chapters: chs, bookDir: dir, fontSize: fs, pageSize: pageSize)
            }.value
            if Task.isCancelled { return }
            guard !built.pages.isEmpty else { return }
            layouts = built.layouts
            pages = built.pages
            chapterStarts = built.chapterStarts
            let ch = min(max(targetChapter, 0), max(0, built.layouts.count - 1))
            var flat = built.chapterStarts.indices.contains(ch) ? built.chapterStarts[ch] : 0
            if built.layouts.indices.contains(ch) {
                let ranges = built.layouts[ch].ranges
                if let off = targetOffset,
                   let pi = ranges.firstIndex(where: { off < $0.location + $0.length }) {
                    flat += pi
                } else if !ranges.isEmpty {
                    flat += min(targetPage, ranges.count - 1)
                }
            }
        current = min(flat, max(0, pages.count - 1))
            generation += 1
        }
    }
}

struct ShelfHub:View {
    @AppStorage("shelf.section.v2") private var selection = ShelfHub.previous
    private static var previous:Int {
        let old = UserDefaults.standard.integer(forKey:"shelf.section")
        return old >= 2 ? old+1 : old
    }
    @ObservedObject private var offline = OfflineLibrary.shared
    @EnvironmentObject private var downloads:DownloadManager
    private let names = ["最近阅读","我的收藏","我的书签","离线漫画","本地导入"]
    private let icons = ["clock","star","bookmark","books.vertical","folder"]
    private var count:Int {
        offline.rows.filter { ["排队","下载中"].contains($0.state) }.count +
        downloads.jobs.filter { $0.state == .working || $0.state == .queued }.count
    }
    @State private var visited = Set<Int>()
    @ViewBuilder private func page(_ index:Int) -> some View {
        switch index {
        case 1: FavoritesView()
        case 2: BookmarkCenter()
        case 3: OfflineShelf()
        case 4: BookshelfView(segment:2)

        default: NavigationStack { HistoryView(shelfMode:true).withDestinations() }
        }
    }
    private func sections(_ wide:Bool) -> some View {
        ForEach(names.indices,id:\.self) { i in
            Button { selection = i } label: {
                HStack(spacing:6) {
                    if wide { Image(systemName:icons[i]).frame(width:24) }
                    Text(names[i]).font(.subheadline.weight(.medium)).fixedSize()
                    if wide { Spacer() }
                    if i == 3 && count > 0 { Text("\(count)").font(.caption.bold()) }
                }.padding(.horizontal,12).frame(minHeight:44)
                .background(selection == i ? appAccent.opacity(0.15) : Color.clear,in:RoundedRectangle(cornerRadius:14))
                .foregroundStyle(selection == i ? appAccent : Color.primary)
            }.buttonStyle(.plain)
        }
    }
    var body:some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height && geo.size.width >= 900
            let layout = wide ? AnyLayout(HStackLayout(spacing:0)) : AnyLayout(VStackLayout(spacing:0))
            layout {
                if wide {
                    VStack(alignment:.leading,spacing:6) {
                        Text("书架").font(.title.bold()).padding()
                        sections(true)
                        Spacer()
                    }.padding(12).frame(width:206)
                } else {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:8) { sections(false) }.padding(.horizontal,CoverLayout.margin)
                            .frame(minWidth:geo.size.width)
                    }.frame(height:52)
                }
                Divider()
                ZStack {
                    ForEach(names.indices,id:\.self) { i in
                        if visited.contains(i) || i == selection {
                            page(i).opacity(i == selection ? 1:0)
                                .allowsHitTesting(i == selection).accessibilityHidden(i != selection)
                        }
                    }
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .onAppear { if !names.indices.contains(selection) { selection = 3 }; visited.insert(selection) }
                .onChange(of:selection) { index in
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
                    visited.insert(index)
                }
            }
        }
    }
}

struct BookmarkCenter:View {
    @State private var query=""
    @ObservedObject private var authors=ShelfAuthors.shared
    @State private var picking = false
    @State private var chosen = Set<String>()
    @State private var confirm = false
    @EnvironmentObject var library:LibraryStore
    @State private var route:ReaderRoute?
    @State private var targetAlbum:String?
    var body:some View {
        let marks = library.journal.marks.filter { ShelfMatch.matches(query,$0.title,$0.album,authors.names[$0.album] ?? "") }.sorted { $0.created > $1.created }
        let groups = Dictionary(grouping:marks,by:\.album)
        let ids = marks.filter { groups[$0.album]?.first?.id == $0.id }.map(\.album)
        NavigationStack {
            ShelfPage(query:$query,noResults:marks.isEmpty) {
                if marks.isEmpty && query.isEmpty { Text("阅读时点顶部书签按钮即可添加").padding().foregroundStyle(.secondary) }
                ReaderCollection(items:marks.filter { groups[$0.album]?.first?.id == $0.id },key:{ $0.album },
                                 extra:80,picking:picking,selected:chosen) { m in
                    CardAction {
                        if picking { if !chosen.insert(m.album).inserted { chosen.remove(m.album) } }
                        else { targetAlbum=m.album }
                    } content:{
                            VStack(alignment:.leading) {
                                Group {
                                    Color.clear.aspectRatio(0.75,contentMode:.fit)
                                        .overlay(AdaptiveCover(id:m.album))
                                        .clipped().cornerRadius(10)
                                }
                                Text(m.title).font(.subheadline.weight(.semibold)).lineLimit(2,reservesSpace:true)
                                Text("\(groups[m.album]?.count ?? 0) 个书签").font(.caption).foregroundStyle(.secondary)
                            }
                            .overlay(alignment:.topTrailing) { if picking { CoverSelection(picked:chosen.contains(m.album)) } }
                    }
                }.padding()
                .navigationDestination(isPresented:Binding(get:{ targetAlbum != nil },set:{ if !$0 { targetAlbum=nil } })) {
                    if let targetAlbum,let m=groups[targetAlbum]?.first {
                            MarkList(album:m.album) { mark in
                                let local = OfflineLibrary.shared.chapter(mark.point.chapter) != nil && mark.offline
                                let refs = OfflineLibrary.shared.rows.filter { $0.album == mark.album && $0.state == "完成" }
                                    .sorted { $0.sort < $1.sort }.map { ChapterRef(id:$0.id,name:$0.name,sort:$0.sort) }
                                route = ReaderRoute(albumId:mark.album,albumName:mark.title,chapters:local ? refs : [],
                                    startChapterId:mark.point.chapter,startPage:mark.point.page,offline:local,mark:mark)
                            }.navigationTitle(m.title).navigationBarTitleDisplayMode(.inline)
                    }
                }
            }.sweep(ids,$chosen,mode:$picking).shelfTitle("我的书签")
            .shelfAuthors(library.journal.marks.map(\.album),query)
            .onChange(of:ids) { chosen.formIntersection($0) }
            .toolbar { ShelfTools(picking:$picking,selection:$chosen) { EmptyView() } }
            .safeAreaInset(edge:.bottom) {
                if picking { PickBar(ids:ids,selection:$chosen) {
                    Button(role:.destructive) { confirm = true } label:{ Label("删除书签",systemImage:"trash") }
                } }
            }.confirmationDialog("移除所选作品的全部书签？",isPresented:$confirm,titleVisibility:.visible) {
                Button("移除书签",role:.destructive) {
                    library.updateJournal { j in j.marks.removeAll { chosen.contains($0.album) } }
                    chosen.removeAll(); picking = false
                }
            }
        }.fullScreenCover(item:$route) { ReaderView(route:$0) }
    }
}

struct MarkList:View {
    let album:String
    @State private var picking = false
    @State private var selected = Set<String>()
    @State private var remove = false
    var create:(()->Void)? = nil
    var adjust:((PageMark)->Void)? = nil
    let jump:(PageMark)->Void
    @EnvironmentObject var library:LibraryStore
    @State private var editing:UUID?
    @State private var note = ""
    var body:some View {
        let progress=library.progressFor(albumId:album)
        let marks = library.journal.marks.filter { $0.album == album }.sorted {
            ($0.order,$0.point.page,$0.point.fraction) < ($1.order,$1.point.page,$1.point.fraction)
        }
        VStack {
            if let create { Button(action:create) { Label("新建书签",systemImage:"plus") } }
            if marks.isEmpty { Text("本作暂无书签").foregroundStyle(.secondary) }
            ReaderList(ids:marks.map { $0.id.uuidString },mode:$picking,selection:$selected,remove:{ i in
                library.updateJournal { j in j.marks.removeAll { $0.id == marks[i].id } }
            }) { i in
                let mark=marks[i]
                Button { jump(mark) } label: {
                    HStack {
                        MarkPreview(mark:mark)
                        VStack(alignment:.leading,spacing:5) {
                            let saved=progress?.chapterId==mark.point.chapter ? progress?.episode:nil
                            let label=(saved ?? mark.episode ?? Episode()).label(mark.chapterName,mark.title)
                            Text((label.isEmpty ? "":label+" · ")+"第 \(mark.point.page+1) 页").font(.headline)
                            if !mark.note.isEmpty { Text(mark.note).lineLimit(3) }
                            Text(mark.created.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain).allowsHitTesting(!picking).tag(mark.id.uuidString)
                .contextMenu {
                    Button("编辑备注") { editing = mark.id; note = mark.note }
                    if let adjust { Button("调整位置") { adjust(mark) } }
                }
            }
        }.navigationTitle("书签")
        .toolbar { PickButton(active:$picking,selection:$selected) }
        .safeAreaInset(edge:.bottom) {
            if picking { PickBar(ids:marks.map { $0.id.uuidString },selection:$selected) {
                Button(role:.destructive) { remove = true } label:{ Label("删除书签",systemImage:"trash") }
            } }
        }.confirmationDialog("删除所选书签？",isPresented:$remove,titleVisibility:.visible) {
            Button("删除",role:.destructive) {
                library.updateJournal { j in j.marks.removeAll { selected.contains($0.id.uuidString) } }
                selected.removeAll(); picking = false
            }
        }
        .alert("编辑备注",isPresented:Binding(get:{ editing != nil },set:{ if !$0 { editing = nil } })) {
            TextField("备注",text:$note)
            Button("保存") {
                library.updateJournal { j in
                    if let i = j.marks.firstIndex(where:{$0.id == editing}) { j.marks[i].note = note }
                }
            }
            Button("取消",role:.cancel) {}
        }
    }
}

private struct MarkPreview:View {
    let mark:PageMark
    @State private var crop:UIImage?
    var body:some View {
        Group {
            if let crop { Image(uiImage:crop).resizable().scaledToFill() }
            else { Image(systemName:"bookmark") }
        }.frame(width:88,height:66).clipped().cornerRadius(8)
        .task(id:mark.point) {
            let p = mark.point
            let stem = (p.file as NSString).deletingPathExtension
            guard let image = await ReaderPageProvider.image(chapter:p.chapter,file:p.file,stem:stem,offline:mark.offline),
                  let cg = image.cgImage,!Task.isCancelled else { return }
            let w = CGFloat(cg.width),h = CGFloat(cg.height)
            let height = min(h,w*0.75)
            let rect = CGRect(x:0,y:min(h-height,max(0,h*p.fraction-height/2)),width:w,height:height)
            if let piece = cg.cropping(to:rect) {
                crop = await UIImage(cgImage:piece).byPreparingThumbnail(ofSize:CGSize(width:220,height:165))
            }
        }
    }
}
