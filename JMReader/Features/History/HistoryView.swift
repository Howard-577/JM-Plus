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

private struct HistorySlide:GeometryEffect {
    var x:CGFloat
    var animatableData:CGFloat {
        get { x }
        set { x=newValue }
    }
    func effectValue(size:CGSize)->ProjectionTransform {
        #if DEBUG
        if abs(x)<21,ProcessInfo.processInfo.arguments.contains("--sweep-test") {
            HistorySlideSample.record()
        }
        #endif
        return ProjectionTransform(CGAffineTransform(translationX:x,y:0))
    }
}
#if DEBUG
private enum HistorySlideSample {
    static let record:()->Void = {
        let path=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("history-motion")
        try? Data("intermediate frame".utf8).write(to:path)
        return {}
    }()
}
#endif

struct HistoryView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dockSpace) private var reserve
    @ObservedObject private var authors=ShelfAuthors.shared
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
        library.visibleHistory.filter { ShelfMatch.matches(query,$0.value.albumName ?? "",$0.key,authors.names[$0.key] ?? "") }
            .map { Row(albumId: $0.key, entry: $0.value) }
            .sorted { $0.entry.updatedAt > $1.entry.updatedAt }
    }

    var body: some View {
        let records=entries
        ShelfPage(query:$query,noResults:records.isEmpty,history:true) {
            ReaderCollection(items:records,key:{ $0.id },columns:1,extra:LayoutMetrics.comicRow,ratio:0,
                             picking:selecting,selected:selected,remove:{ id in
                library.removeHistory([id],erase:false)
            }) { item in
                HStack(spacing:0) {
                PickCircle(picked:selected.contains(item.id))
                    .frame(width:LayoutMetrics.button)
                    .opacity(selecting ? 1:0)
                    .accessibilityHidden(true)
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
                    HStack(spacing: LayoutMetrics.gap) {

                        RemoteImage(path: ImagePipe.coverPath(albumId: item.albumId), targetWidth: 288)
                            .frame(width:LayoutMetrics.cover.width,height:LayoutMetrics.cover.height)
                            .clipped()
                            .cornerRadius(LayoutMetrics.radius)
                        VStack(alignment: .leading, spacing: 3) {
                            Text((item.entry.albumName ?? "").isEmpty ? "未知标题" : item.entry.albumName!)
                                .font(.subheadline).fontWeight(.semibold)
                                .lineLimit(1)
                            HistoryProgress(chapter:HistoryProgress.short(item.entry.chapterName,item.entry.albumName),page:item.entry.page)
                            Text(HistoryProgress.relative(item.entry.updatedAt))
                                .font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).allowsHitTesting(!selecting)
                Button { detailRow = item } label: {
                    Image(systemName:"info.circle").frame(width:LayoutMetrics.button,height:LayoutMetrics.button)
                }.buttonStyle(.borderless).accessibilityLabel("作品详情")
                    .opacity(selecting ? 0:1).accessibilityHidden(selecting).allowsHitTesting(!selecting)
                }
                // Keep the same content width and identity through both transitions.
                .padding(.horizontal,-LayoutMetrics.button/2)
                .modifier(HistorySlide(x:selecting ? LayoutMetrics.button/2 : -LayoutMetrics.button/2))
                .animation(reduceMotion ? nil:.easeInOut(duration:0.22),value:selecting)
                .clipped()
                .padding(.horizontal,LayoutMetrics.margin).frame(height:LayoutMetrics.comicRow)
                .overlay {
                    if selecting {
                        Button {
                            if !selected.insert(item.id).inserted { selected.remove(item.id) }
                        } label:{ Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel(selected.contains(item.id) ? "取消选择":"选择")
                    }
                }
                .accessibilityIdentifier("history-\(item.id)")
            }
        }
        .sweep(records.map(\.id),$selected,mode:$selecting)
        .shelfAuthors(Array(library.visibleHistory.keys).sorted(),query)
        .environment(\.dockSpace,reserve+(selecting ? 68:0))
        .navigationDestination(isPresented:Binding(get:{ detailRow != nil },set:{ if !$0 { detailRow = nil } })) {
            if let item = detailRow { DetailView(albumId:item.albumId) }
        }

        .shelfTitle(shelfMode ? "最近阅读":"观看历史")
        .fullScreenCover(item: $readerRoute) { route in
            ReaderView(route: route)
        }
        .onChange(of:query) { _ in selected.removeAll() }
        .toolbar { ShelfTools(picking:$selecting,selection:$selected) { EmptyView() } }
        .overlay(alignment:.bottom) {
            if selecting {
                PickBar(ids:records.map(\.id),selection:$selected) {
                    Button(role:.destructive) { showClearConfirm = true } label:{ Label("移除",systemImage:"trash") }
                }
            }
        }
        .confirmationDialog("如何处理所选记录？",isPresented:$showClearConfirm,titleVisibility:.visible) {
            Button("仅移除历史，保留阅读进度") { library.removeHistory(selected,erase:false); selected.removeAll() }
            Button("移除历史并清除进度",role:.destructive) { library.removeHistory(selected,erase:true); selected.removeAll() }
        }
        .overlay {
            if records.isEmpty && query.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.largeTitle).foregroundColor(.secondary)
                    Text("还没有观看记录").foregroundColor(.secondary)
                    Text("看过的漫画会自动出现在这里，点开接着看")
                        .font(.caption).foregroundColor(.secondary)
                }.allowsHitTesting(false)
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

