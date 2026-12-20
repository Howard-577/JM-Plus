import SwiftUI
import UIKit

struct HistoryProgress:View {
    let chapter:String
    let page:Int

    static func short(_ raw:String,_ album:String?) -> String {
        let name = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let title = (album ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty, name != title else { return "单话" }
        let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let base = title.trimmingCharacters(in:trim)
        if !base.isEmpty, name.hasPrefix(base) {
            let suffix = String(name.dropFirst(base.count)).trimmingCharacters(in:trim)
            if let number = Int(suffix),number > 0 { return "第 \(number) 话" }
            if suffix.isEmpty { return "单话" }
            if suffix.hasPrefix("第") { return suffix }
        }
        return name
    }

    static func relative(_ ts:Double,now:Date = Date()) -> String {
        if now.timeIntervalSince1970-ts < 60 { return "刚刚" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier:"zh_Hans_CN")
        f.dateTimeStyle = .numeric
        f.unitsStyle = .full
        return f.localizedString(for:Date(timeIntervalSince1970:ts),relativeTo:now)
    }

    var body:some View {
        let progress = Text("看到第 \(page+1) 页").monospacedDigit()
        ViewThatFits(in:.horizontal) {
            HStack(spacing:4) {
                Text(chapter).lineLimit(1).truncationMode(.middle)
                Text("·")
                progress.fixedSize().layoutPriority(1)
            }
            VStack(alignment:.leading,spacing:2) {
                Text(chapter).lineLimit(1)
                progress.fixedSize(horizontal:false,vertical:true)
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}

struct HistoryView: View {
    var shelfMode = false
    @State private var detailRow:Row?
    @EnvironmentObject var library: LibraryStore
    @State private var showClearConfirm = false
    @State private var selecting = false
    @State private var query = ""
    @State private var selected = Set<String>()
    @State private var readerRoute: ReaderRoute?

    private struct Row: Identifiable {
        let albumId: String
        let entry: LibraryStore.ProgressEntry
        var id: String { albumId }
    }

    private var entries: [Row] {
        library.visibleHistory.filter { query.isEmpty || ($0.value.albumName ?? "").localizedCaseInsensitiveContains(query) || $0.key.contains(query) }
            .map { Row(albumId: $0.key, entry: $0.value) }
            .sorted { $0.entry.updatedAt > $1.entry.updatedAt }
    }

    var body: some View {
        Group {
            List(selection:selecting ? $selected:nil) {
            ForEach(entries) { item in
                HStack {
                Button {
                    if selecting {
                        if !selected.insert(item.id).inserted { selected.remove(item.id) }
                        return
                    }
                    readerRoute = ReaderRoute(
                        albumId: item.albumId,
                        albumName: item.entry.albumName ?? "",
                        chapters: [],
                        startChapterId: item.entry.chapterId,
                        startPage: item.entry.page
                    )
                } label: {
                    HStack(spacing: 12) {

                        RemoteImage(path: ImagePipe.coverPath(albumId: item.albumId), targetWidth: 200)
                            .frame(width: 46, height: 61)
                            .clipped()
                            .cornerRadius(6)
                        VStack(alignment: .leading, spacing: 3) {
                            Text((item.entry.albumName ?? "").isEmpty ? "未知标题" : item.entry.albumName!)
                                .font(.subheadline).fontWeight(.semibold)
                                .lineLimit(1)
                            HistoryProgress(chapter:HistoryProgress.short(item.entry.chapterName,item.entry.albumName),page:item.entry.page)
                            Text(HistoryProgress.relative(item.entry.updatedAt))
                                .font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 2).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).allowsHitTesting(!selecting)
                if !selecting { Button { detailRow = item } label: {
                    Image(systemName:"info.circle").frame(width:44,height:44)
                }.buttonStyle(.borderless).accessibilityLabel("作品详情") }
                }.tag(item.id).accessibilityIdentifier("history-\(item.id)")
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        if !selecting { library.removeHistory([item.id],erase:false) }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
            DockListTail()
        }.environment(\.editMode,.constant(selecting ? .active:.inactive))
        .animation(.easeInOut(duration:0.22),value:selecting)
        .navigationDestination(isPresented:Binding(get:{ detailRow != nil },set:{ if !$0 { detailRow = nil } })) {
            if let item = detailRow { DetailView(albumId:item.albumId) }
        }
        }

        .shelfTitle(shelfMode ? "最近阅读":"观看历史")
        .fullScreenCover(item: $readerRoute) { route in
            ReaderView(route: route)
        }
        .searchable(text:$query,prompt:"搜索作品名称或编号")
        .onChange(of:query) { _ in selected.removeAll() }
        .toolbar {
            ToolbarItem(placement:.topBarTrailing) {
                PickButton(active:$selecting,selection:$selected)
            }
        }
        .safeAreaInset(edge:.bottom) {
            if selecting {
                PickBar(ids:entries.map(\.id),selection:$selected) {
                    Button(role:.destructive) { showClearConfirm = true } label:{ Label("移除",systemImage:"trash") }
                }
            }
        }
        .confirmationDialog("如何处理所选记录？",isPresented:$showClearConfirm,titleVisibility:.visible) {
            Button("仅移除历史，保留阅读进度") { library.removeHistory(selected,erase:false); selected.removeAll() }
            Button("移除历史并清除进度",role:.destructive) { library.removeHistory(selected,erase:true); selected.removeAll() }
        }
        .overlay {
            if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.largeTitle).foregroundColor(.secondary)
                    Text("还没有观看记录").foregroundColor(.secondary)
                    Text("看过的漫画会自动出现在这里，点开接着看")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .task {
            // 老记录没有存标题的，逐个回填
            for item in entries where (item.entry.albumName ?? "").isEmpty {
                if let d = try? await JMClient.shared.album(id: item.albumId) {
                    library.backfillProgressName(albumId: item.albumId, name: d.name)
                }
            }
        }
    }
}

