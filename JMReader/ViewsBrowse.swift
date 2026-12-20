import SwiftUI
import UIKit

var accentPink:Color { .blue }
let accentBlue = Color(red: 0.0, green: 0.569, blue: 1.0)

// MARK: - shared bits

struct RemoteImage: View {
    let path: String
    var scrambleNum: Int = 0
    var targetWidth: CGFloat = 0
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(Color.white.opacity(0.07))
                    .overlay(ProgressView().tint(.gray))
            }
        }
        .task(id: path) {
            image = await ImagePipe.shared.load(path: path, scrambleNum: scrambleNum, targetWidth: targetWidth)
        }
    }
}

enum CoverLayout {
    static let gutter:CGFloat = 12
    static let margin:CGFloat = 16
    static let row:CGFloat = 16
    static let radius:CGFloat = 10
    static func distinct(_ items:[Comic]) -> [Comic] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }
}
struct ComicCell: View {
    let comic: Comic
    var columns: Int = 2
    /// Batch-select mode (favorites): shows a check badge on the cover.
    var selecting: Bool = false
    var selected: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    RemoteImage(path: ImagePipe.coverPath(albumId: comic.id), targetWidth: 400)
                        .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius:CoverLayout.radius))
                .overlay(alignment: .topLeading) {
                    if columns <= 3 && !comic.categoryTitle.isEmpty {
                        Text(comic.categoryTitle)
                            .font(.caption2).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.black.opacity(0.55)).foregroundColor(.white)
                            .cornerRadius(5).padding(6)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundColor(selected ? accentPink : .white)
                            .shadow(color: .black.opacity(0.45), radius: 3)
                            .padding(6)
                    }
                }
            Text(comic.name)
                .font(columns >= 4 ? .caption2 : (columns == 3 ? .caption : .subheadline))
                .fontWeight(.semibold)
                .lineLimit(2,reservesSpace:true).frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.top, 6)
            if columns <= 3 {
                Text(comic.author)
                    .font(.caption2).foregroundColor(.secondary)
                    .lineLimit(1,reservesSpace:true).padding(.top, 3)
            }
        }
    }
}

struct ComicGrid: View {
    @AppStorage("plus.autoGrid") private var autoGrid = true
    let items: [Comic]
    var columnsOverride: Int? = nil
    var applyBlockFilter = false
    var onLastAppear: (() -> Void)? = nil
    /// When set, cells get a "管理收藏夹" context menu (cloud favorites only).
    var folders: [FavFolder] = []
    var onMoveToFolder: ((Comic, String) -> Void)? = nil
    /// Batch-select mode: cells toggle selection instead of navigating.
    var selecting: Bool = false
    var selectedIds: Set<String> = []
    var onToggleSelect: ((Comic) -> Void)? = nil
    /// Open details through direct-destination links instead of value
    /// routing. Used by the author page, whose grid sits one level deeper
    /// (inside a directly-pushed view carrying its own destination
    /// registrations); value routing misbehaved there on device.
    var directDetailLinks = false
    var exposed:((String)->Void)? = nil
    var reject:((Comic)->Void)? = nil
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var blockStore: BlockTagStore

    var body: some View {
        let cols = columnsOverride ?? appState.gridColumns
        let layout = columnsOverride == nil && autoGrid
            ? [GridItem(.adaptive(minimum: 145), spacing: CoverLayout.gutter)]
            : Array(repeating: GridItem(.flexible(), spacing: CoverLayout.gutter), count: max(1,cols))
        let shown = applyBlockFilter ? blockStore.visible(items) : items
        LazyVGrid(columns: layout, spacing: CoverLayout.row) {

            ForEach(shown) { comic in
                if selecting {
                    Button { onToggleSelect?(comic) } label: {
                        ComicCell(comic: comic, columns: cols,
                                  selecting: true, selected: selectedIds.contains(comic.id))
                    }
                    .buttonStyle(.plain).sweepCell(comic.id).accessibilityIdentifier("fav-\(comic.id)")
                    .onAppear { if comic.id == shown.last?.id { onLastAppear?() } }
                } else if directDetailLinks {
                    NavigationLink { DetailView(albumId: comic.id) } label: {
                        ComicCell(comic: comic, columns: cols)
                    }
                    .buttonStyle(.plain)
                    .onAppear { if comic.id == shown.last?.id { onLastAppear?() } }
                } else {
                    NavigationLink(value: comic.id) { ComicCell(comic: comic, columns: cols) }
                        .buttonStyle(.plain)
                        .onAppear { if comic.id == shown.last?.id { onLastAppear?() } }
                        .modifier(Exposure(id:comic.id,show:exposed))
                        .contextMenu {
                            if let reject { Button("不感兴趣") { reject(comic) } }
                            if let onMoveToFolder, !folders.isEmpty {
                                Menu("管理收藏夹") {
                                    ForEach(folders.filter { $0.id != "0" && !$0.id.hasPrefix("pending-") }) { f in
                                        Button(f.name) { onMoveToFolder(comic, f.id) }
                                    }
                                }
                            }
                        }
                }
            }
        }
        .padding(.horizontal, CoverLayout.margin)
        .task(id: applyBlockFilter ? items.map(\.id).joined(separator: ",") : "") {
            if applyBlockFilter { blockStore.prefetch(items) }
        }
        .onAppear {
            // A whole page filtered away: keep paging so the grid can fill.
            if applyBlockFilter && shown.isEmpty && !items.isEmpty { onLastAppear?() }
        }
    }
}

struct ColumnButton: View {
    @AppStorage("plus.autoGrid") private var auto = true
    @EnvironmentObject var appState: AppState
    var body: some View {
        Menu {
            Button("自动") { auto = true }
            ForEach(2...4,id:\.self) { n in
                Button("\(n) 列") { auto = false; appState.gridColumns = n }
            }
        } label: {
            Image(systemName:"square.grid.2x2").accessibilityLabel("封面列数")
        }
    }
}

extension View {
    func withDestinations() -> some View {
        self
            .navigationDestination(for: String.self) { DetailView(albumId: $0) }
            .navigationDestination(for: JMCategory.self) { CategoryListView(category: $0) }
    }
}

// MARK: - home (channels)

enum HomeChannel: Identifiable, Equatable {
    case recommend, latest, ai, ranking
    case category(JMCategory)
    var id: String {
        switch self {
        case .recommend: return "recommend"
        case .latest: return "latest"
        case .ai: return "ai"
        case .ranking: return "ranking"
        case .category(let c): return "cat-\(c.slug)"
        }
    }
    var title: String {
        switch self {
        case .recommend: return "推荐"
        case .latest: return "最新"
        case .ai: return "AI生成"
        case .ranking: return "排行榜"
        case .category(let c): return c.name
        }
    }
}

struct HomeControls<Content:View>:View {
    @ViewBuilder var content:() -> Content
    var body:some View { VStack(spacing:CoverLayout.gutter) { content() } }
}

struct HomeView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var account: AccountStore
    @State private var cats: [JMCategory] = []
    @State private var channel: HomeChannel = .recommend
    /// Home content source: "jm" (default) or "wnacg" （紳士漫畫 second source).
    /// Any non-JM value shows the wnacg source.
    @AppStorage("home.source") private var homeSource = "jm"

    @AppStorage("jm.recommendMode") private var mode = "standard"
    private var channels: [HomeChannel] {
        [.recommend, .latest, .ai, .ranking] + cats.map { .category($0) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                HomeControls {
                    sourcePicker
                    if homeSource == "jm" {
                        channelStrip
                        if channel == .recommend {
                            Picker("推荐模式", selection:$mode) {
                                Text("推荐").tag("standard")
                                Text("猜你喜欢").tag("foryou")
                            }
                            .pickerStyle(.segmented)
                            .padding(.horizontal,CoverLayout.margin)
                        }
                    }
                }.padding(.bottom,CoverLayout.gutter)
                if homeSource != "jm" {
                    WnacgHomeView()
                } else {
                Group {
                    switch channel {
                    case .recommend:
                        RecommendView()
                    case .latest:
                        FeedView(source: .latest)
                    case .ai:
                        FeedView(source: .tagSearch("AI生成"))
                    case .ranking:
                        RankingView()
                    case .category(let cat):
                        FeedView(source: .category(cat.slug))
                    }
                }
                .id(channel.id)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .withDestinations()
        }
        .task {
            if cats.isEmpty {
                if let list = try? await JMClient.shared.categories() { cats = list }
            }
        }
    }

    private var sourcePicker: some View {
        Picker("来源", selection: $homeSource) {
            Text("JM").tag("jm")
            Text("紳士").tag("wnacg")
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, CoverLayout.margin)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 0..<5: return "夜深了"
        case 5..<9: return "早上好"
        case 9..<12: return "上午好"
        case 12..<14: return "中午好"
        case 14..<18: return "下午好"
        default: return "晚上好"
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                appState.selectedTab = 3
            } label: {
                Image("AvatarArt")
                    .resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 44, height: 44)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(greeting).font(.headline)
                Text(account.username.flatMap { $0.isEmpty ? nil : "@\($0)" } ?? "点头像登录账号")
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            NavigationLink {
                DownloadsView(embedded: true)
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "arrow.down.circle")
                        .font(.title3)
                        .frame(width:44,height:44).contentShape(Circle())
                        .glassSurface(Circle(), interactive: true)
                    if downloads.jobs.contains(where: { $0.state == .working || $0.state == .queued }) {
                        Circle().fill(accentPink).frame(width: 9, height: 9).offset(x: 1, y: -1)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, CoverLayout.margin).padding(.top, 8).padding(.bottom, 12)
    }

    private var channelStrip: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(channels) { ch in
                        Button {
                            channel = ch
                        } label: {
                            Text(ch.title)
                                .font(.subheadline)
                                .fontWeight(channel == ch ? .bold : .regular)
                                .foregroundColor(channel == ch ? .white : .primary)
                                .padding(.horizontal, 13).frame(minHeight:44)
                                .background {
                                    if channel == ch {
                                        Capsule().fill(accentPink)
                                    }
                                }
                                .glassSurface(Capsule(), interactive: true)
                                .opacity(channel == ch ? 1 : 0.92)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal,CoverLayout.margin)
            }
        }
    }
}

/// Paginated comic feed used by the Latest / Category / AI home channels.
struct FeedView: View {
    enum Source { case latest, category(String), tagSearch(String) }
    let source: Source
    @EnvironmentObject var blockStore: BlockTagStore
    @State private var items: [Comic] = []
    @State private var page = 0
    @State private var total = Int.max
    @State private var loading = false
    @State private var reachedEnd = false

    var body: some View {
        Group {
            if items.isEmpty && loading {
                ProgressView("加载中…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                DockScroll {
                    ComicGrid(items: items, applyBlockFilter: true) { Task { await loadMore() } }
                        .padding(.top, 8)
                    if loading { ProgressView().padding() }
                    if !loading && items.isEmpty {
                        Text("暂时没内容").foregroundColor(.secondary).padding(.top, 40)
                    }
                }
                .tabMinimizeOnScroll()
                .refreshable { page = 0; reachedEnd = false; total = Int.max; await loadMore(reset: true) }
            }
        }
        .task { if items.isEmpty { await loadMore(reset: true) } }
    }

    private func loadMore(reset: Bool = false) async {
        guard !loading, !reachedEnd else { return }
        if !items.isEmpty && items.count >= total { reachedEnd = true; return }
        loading = true
        defer { loading = false }
        // Every fetched page passes the block gate BEFORE it is
        // published (see BlockTagStore.gatedVisible). A page the gate
        // empties entirely must not dead-end the feed, so keep paging
        // within this call — bounded, like AuthorWorksView's loop.
        // A reset replaces the list only once a page actually lands,
        // so a failed refresh keeps the old list (pre-gate behavior).
        var hops = 0
        var replaced: [Comic]? = nil
        while hops < 10 && !reachedEnd {
            hops += 1
            do {
                let res: (total: Int, items: [Comic], redirectAid: String?)
                switch source {
                case .latest:
                    let list = try await JMClient.shared.latest(page: page + 1)
                    res = (Int.max, list, nil)
                case .category(let slug):
                    let cf = try await JMClient.shared.categoryFilter(slug: slug, page: page + 1)
                    res = (cf.total, cf.items, nil)
                case .tagSearch(let q):
                    res = try await JMClient.shared.search(query: q, page: page + 1)
                }
                total = res.total
                if res.items.isEmpty { reachedEnd = true; return }
                page += 1
                let gated = await blockStore.gatedVisible(res.items)
                if reset {
                    replaced = (replaced ?? []) + gated
                    items = replaced!
                } else {
                    items += gated
                }
                if !gated.isEmpty { return }
                if !items.isEmpty && items.count >= total { reachedEnd = true; return }
            } catch {
                reachedEnd = true
                return
            }
        }
    }
}

/// Recommend channel: curated shelves from `promote` + a random-recommend grid.
struct RecommendView: View {
    @State private var resume:ReaderRoute?

    @EnvironmentObject var app:AppState
    @EnvironmentObject var library:LibraryStore
    @EnvironmentObject var blockStore: BlockTagStore
    @State private var sections: [PromoSection] = []
    @State private var randoms: [Comic] = []
    @State private var loading = false
    @State private var rerolling = false
    @AppStorage("jm.recommendMode") private var mode = "standard"

    var body: some View {
        VStack(spacing: 0) {
            if mode == "foryou" {
                ForYouView()
            } else {
                standardBody
            }
        }
        .task { if sections.isEmpty { await load() } }
    }

    private var standardBody: some View {
        Group {
            if sections.isEmpty && loading {
                ProgressView("加载中…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                DockScroll {
                    VStack(alignment: .leading, spacing: 4) {
                        if let last = library.visibleHistory.max(by:{ $0.value.updatedAt < $1.value.updatedAt }) {
                            let pos = last.value
                            Button {
                                resume = ReaderRoute(albumId:last.key,albumName:pos.albumName ?? last.key,chapters:[],
                                    startChapterId:pos.chapterId,startPage:pos.page)
                            } label: {
                                HStack {
                                    RemoteImage(path:ImagePipe.coverPath(albumId:last.key),targetWidth:180)
                                        .frame(width:46,height:62).clipShape(RoundedRectangle(cornerRadius:7))
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(pos.albumName ?? last.key).font(.headline).lineLimit(1)
                                        Text("继续阅读 · \(pos.chapterName) 第\(pos.page+1)页").font(.subheadline)
                                    }
                                    Spacer()
                                    Image(systemName:"play.fill")
                                }.padding(12).background(accentPink.opacity(0.09),in:RoundedRectangle(cornerRadius:18))
                            }.padding(.horizontal)
                            .fullScreenCover(item:$resume) { ReaderView(route:$0) }
                        }
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack {
                            ForEach(["冒险","奇幻","科幻","日常","悬疑","喜剧"],id:\.self) { tag in
                                Button(tag) { app.requestSearch(tag) }.buttonStyle(.bordered)
                            }
                        }.padding(.horizontal)
                    }
                    ForEach(sections) { sec in
                            ShelfRow(section: sec)
                        }
                        if !randoms.isEmpty {
                            HStack {
                                Text("随机推荐").font(.headline)
                                Spacer()
                                Button {
                                    Task { await rerollRandoms() }
                                } label: {
                                    if rerolling {
                                        ProgressView()
                                    } else {
                                        Text("换一批").font(.subheadline).foregroundColor(accentPink)
                                    }
                                }
                                .disabled(rerolling)
                            }
                            .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, CoverLayout.gutter)
                            ComicGrid(items: randoms, columnsOverride: 2, applyBlockFilter: true)
                        }
                        if sections.isEmpty && randoms.isEmpty && !loading {
                            Text("暂时没内容").foregroundColor(.secondary).padding(30)
                        }
                    }
                    .padding(.bottom, 12)
                }
                .tabMinimizeOnScroll()
                .refreshable { await load() }
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let all = (try? await JMClient.shared.promote()) ?? sections
        let kept = all.filter { !$0.title.contains("連載更新") && !$0.title.contains("连载更新") }
        // Gate each shelf before publishing it (see
        // BlockTagStore.gatedVisible); ShelfRow's render-time filter
        // stays as the safety net for gate-timeout stragglers.
        var gatedSections: [PromoSection] = []
        for var sec in kept {
            sec.items = await blockStore.gatedVisible(sec.items)
            gatedSections.append(sec)
        }
        sections = gatedSections
        let fresh = await loadRandoms()
        if !fresh.isEmpty { randoms = await blockStore.gatedVisible(fresh) }
    }

    /// Manual re-roll for the 随机推荐 grid (the header's 换一批 button).
    /// Exists because pull-to-refresh on this page proved unreliable at
    /// re-rolling the randoms on device (iOS 27 beta): a plain button
    /// action has no gesture/task-cancellation ambiguity.
    private func rerollRandoms() async {
        if rerolling { return }
        rerolling = true
        defer { rerolling = false }
        let fresh = await loadRandoms()
        if !fresh.isEmpty { randoms = await blockStore.gatedVisible(fresh) }
    }

    /// The server's `random_recommend` returns the same ~30 newest albums
    /// shuffled on every call (verified live 2026-11-14: three calls, one
    /// identical id set), so refreshing never surfaced anything new. Build
    /// our own pool instead: a random window of the latest feed (80 per
    /// page), deduped and shuffled; each load picks a fresh window, so
    /// pull-to-refresh actually re-rolls. Falls back to the server list
    /// when the feed cannot be read at all.
    private func loadRandoms() async -> [Comic] {
        let start = Int.random(in: 1...24)
        var pool: [Comic] = []
        var seen = Set<String>()
        for page in start..<(start + 3) {
            // One retry per page and never abandon the whole draw over a
            // single failed page; an empty result means "keep the old
            // list" to the caller — crucially there is NO silent fallback
            // to the server's fixed random_recommend set anymore.
            var items: [Comic] = []
            for _ in 0..<2 where items.isEmpty {
                if let got = try? await JMClient.shared.latest(page: page) { items = got }
            }
            for c in items where seen.insert(c.id).inserted { pool.append(c) }
        }
        guard !pool.isEmpty else { return [] }
        // Prefer albums that are not already on screen, so a re-roll is
        // unmistakably a new batch.
        let current = Set(randoms.map(\.id))
        let fresh = pool.filter { !current.contains($0.id) }
        return Array((fresh.count >= 12 ? fresh : pool).shuffled().prefix(36))
    }
}

struct ShelfRow: View {
    let section: PromoSection
    @EnvironmentObject var blockStore: BlockTagStore
    var body: some View {
        let shown = CoverLayout.distinct(blockStore.visible(section.items))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink {
                    PromoGrid(title:section.title,section:String(section.id.prefix(while:{$0 != "-"})),initial:shown)
                } label: {
                    HStack { Text(section.title).font(.headline); Spacer(); Text("查看更多").font(.subheadline); Image(systemName:"chevron.forward").font(.caption.weight(.semibold)) }
                }
                    .padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: CoverLayout.gutter) {
                        ForEach(shown) { comic in
                            NavigationLink(value: comic.id) {
                                ComicCell(comic: comic, columns: 3)
                                    .frame(width: 102)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 20)
            .task(id: section.items.map(\.id).joined(separator: ",")) {
                blockStore.prefetch(section.items)
            }
        }
    }
}

// MARK: - categories

struct CategoriesView: View {
    @EnvironmentObject var appState: AppState
    @State private var cats: [JMCategory] = []
    @State private var loading = false
    @State private var loadFailed = false

    var body: some View {
        NavigationStack {
            Group {
                if cats.isEmpty && loading {
                    ProgressView("加载中…")
                } else if loadFailed && cats.isEmpty {
                    VStack(spacing: 12) {
                        Text("分类加载失败").font(.headline)
                        Button("重试") { Task { await load() } }
                    }
                } else {
                    List(cats) { cat in
                        NavigationLink(value: cat) {
                            HStack {
                                Text(cat.name).font(.headline)
                                Spacer()
                                Text("\(cat.totalAlbums) 本").font(.caption).foregroundColor(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }.modifier(DockListMargin())
                    .listStyle(.plain)
                    .tabMinimizeOnScroll()
                    .refreshable { await load() }
                }
            }
            .navigationTitle("分类")
                                    .withDestinations()
        }
        .task { if cats.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do { cats = try await JMClient.shared.categories(); loadFailed = false }
        catch { loadFailed = true }
    }
}

struct CategoryListView: View {
    let category: JMCategory
    @EnvironmentObject var blockStore: BlockTagStore
    @State private var items: [Comic] = []
    @State private var page = 0
    @State private var loading = false
    @State private var reachedEnd = false

    var body: some View {
        Group {
            if items.isEmpty && loading {
                ProgressView("加载中…")
            } else {
                DockScroll {
                    ComicGrid(items: items, applyBlockFilter: true) { Task { await loadMore() } }
                        .padding(.top, 10)
                    if loading { ProgressView().padding() }
                    if !loading && items.isEmpty {
                        Text("这个分类暂时没内容").foregroundColor(.secondary).padding(.top, 40)
                    }
                }
                .tabMinimizeOnScroll()
                .refreshable { page = 0; reachedEnd = false; await loadMore(reset: true) }
            }
        }
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ColumnButton() } }
        .task { if items.isEmpty { await loadMore(reset: true) } }
    }

    private func loadMore(reset: Bool = false) async {
        guard !loading, !reachedEnd else { return }
        loading = true
        defer { loading = false }
        // Pages pass the block gate before publishing (see FeedView);
        // a fully-gated page keeps this call paging, bounded.
        var hops = 0
        var replaced: [Comic]? = nil
        while hops < 10 && !reachedEnd {
            hops += 1
            do {
                let res = try await JMClient.shared.categoryFilter(slug: category.slug, page: page + 1)
                if res.items.isEmpty { reachedEnd = true; return }
                page += 1
                let gated = await blockStore.gatedVisible(res.items)
                if reset {
                    replaced = (replaced ?? []) + gated
                    items = replaced!
                } else {
                    items += gated
                }
                if !gated.isEmpty { return }
            } catch { reachedEnd = true; return }
        }
    }
}

// MARK: - search

struct SearchView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var history: SearchHistory
    @EnvironmentObject var blockStore: BlockTagStore
    @AppStorage("home.source") private var source = "jm"
    @State private var submitted = ""
    @State private var generation = 0
    @State private var path = NavigationPath()
    @State private var confirmClear = false
    @State private var failed = false
    @State private var query: String = ""
    @State private var items: [Comic] = []
    @State private var page = 0
    @State private var total = 0
    @State private var loading = false
    @State private var searched = false
    @State private var doujinItems: [Comic] = []
    @State private var doujinLoading = false
    @State private var searchOrder = "mr"
    @State private var searchMainTag = 0
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack(path:$path) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                        TextField("搜漫画名、作者、标签", text: $query)
                            .focused($focused)
                            .submitLabel(.search)
                            .onSubmit { runSearch(query,manual:true) }
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .glassSurface(Capsule())
                    Button("搜索") { runSearch(query,manual:true) }.fontWeight(.semibold)
                }
                .padding(.horizontal,CoverLayout.margin).padding(.vertical,CoverLayout.gutter)

                Picker("搜索来源",selection:$source) {
                    Text("JM").tag("jm")
                    Text("紳士").tag("wnacg")
                }.pickerStyle(.segmented).padding(.horizontal,CoverLayout.margin)
                if source == "jm" {
                VStack(spacing: CoverLayout.gutter) {
                    chipRow(label: "类型",
                            options: [(0, "全部"), (1, "作品"), (2, "作者"), (3, "标签"), (4, "人物")],
                            selection: $searchMainTag)
                    chipRow(label: "排序",
                            options: [("mr", "最新"), ("mv", "最多观看"), ("tf", "最多爱心"), ("mp", "最多图片")],
                            selection: $searchOrder)
                }
                .padding(.horizontal,CoverLayout.margin).padding(.vertical,CoverLayout.gutter)

                }
                if source != "jm" && searched {
                    WnacgSearchView(keyword:submitted).id(submitted)
                } else if !searched && items.isEmpty {
                    DockScroll {
                        VStack(alignment: .leading, spacing: 0) {
                            historyView
                            if source == "jm" && !doujinItems.isEmpty {
                                HStack {
                                    Text("同人推荐").font(.headline)
                                    Spacer()
                                    Button {
                                        Task { await loadDoujin(reroll: true) }
                                    } label: {
                                        if doujinLoading {
                                            ProgressView()
                                        } else {
                                            Text("换一批").font(.subheadline).foregroundColor(accentPink)
                                        }
                                    }
                                    .disabled(doujinLoading)
                                }
                                .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 6)
                                ComicGrid(items: doujinItems, applyBlockFilter: true)
                            }
                        }
                        .padding(.bottom, 20)
                    }
                    .tabMinimizeOnScroll()
                    .refreshable { await loadDoujin(reroll: true) }
                    .task { await loadDoujin() }
                } else {
                    DockScroll {
                        if searched && !loading {
                            Text("共 \(total) 本").font(.caption).foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                        }
                        ComicGrid(items: items, applyBlockFilter: true) { Task { await loadMore() } }
                            .padding(.top, 4)
                        if loading { ProgressView().padding() }
                        if failed { Button("加载失败，重试") { Task { await loadMore() } } }
                        if searched && !failed && !loading && items.isEmpty {
                            Text("没搜到，换个词试试").foregroundColor(.secondary).padding(.top, 40)
                        }
                    }
                    .tabMinimizeOnScroll()
                }
            }
            .navigationTitle("搜索")
                                    .toolbar { ToolbarItem(placement: .topBarTrailing) { ColumnButton() } }
                        .withDestinations()
        }
        .onChange(of: appState.searchFocusToken) { _ in activate() }
        .onChange(of:source) { _ in
            if searched { runSearch(query) }
        }
        .onChange(of:query) { if $0.isEmpty { resetSearch() } }
        .confirmationDialog("清空搜索历史？",isPresented:$confirmClear) {
            Button("清空",role:.destructive) { history.clear() }
        }
        .onChange(of: searchOrder) { _ in if searched { runSearch(query) } }
        .onChange(of: searchMainTag) { _ in if searched { runSearch(query) } }
        .onAppear {
            if appState.pendingSearch != nil { activate() }

        }
    }

    private var directID:String? {
        let raw = query.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        let id = raw.hasPrefix("jm") ? String(raw.dropFirst(2)) : raw
        if !id.isEmpty && id.allSatisfy({ $0.isASCII && $0.isNumber }) { return id }
        let parts = URLComponents(string:raw)?.path.split(separator:"/") ?? []
        if let i = parts.firstIndex(of:"album"), i+1 < parts.count,
           parts[i+1].allSatisfy({ $0.isASCII && $0.isNumber }) { return String(parts[i+1]) }
        return nil
    }

    private func resetSearch() {
        generation += 1
        items = []
        page = 0
        total = 0
        searched = false
        loading = false
        failed = false
    }
    private func activate() {
        path = NavigationPath()
        if let pending = appState.pendingSearch {
            appState.pendingSearch = nil
            source = "jm"
            searchMainTag = appState.pendingScope
            runSearch(pending)
        } else {
            query = ""
            resetSearch()
            focused = false
        }
    }

    private func loadDoujin(reroll: Bool = false) async {
        // The recommendations used to vanish intermittently: a single failed
        // (or .task-cancelled) fetch left doujinItems empty with no retry.
        // Retry with backoff and only assign on success.
        // They also never changed: the fetch was pinned to page 1 and ran
        // once per view lifetime. Each load now draws a random page of the
        // doujin category (80 per page, thousands of pages), and the search
        // page's pull-to-refresh re-rolls it. A failed re-roll keeps the
        // previous list.
        guard source == "jm" else { return }
        if doujinLoading { return }
        if !reroll && !doujinItems.isEmpty { return }
        doujinLoading = true
        defer { doujinLoading = false }
        let page = Int.random(in: 1...60)
        for attempt in 0..<3 {
            if Task.isCancelled { return }
            if let res = try? await JMClient.shared.categoryFilter(slug: "doujin", page: page),
               !res.items.isEmpty {
                doujinItems = await blockStore.gatedVisible(res.items)
                return
            }
            try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_500_000_000)
        }
    }

    private var historyView: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !history.items.isEmpty {
                HStack {
                    Text("搜索历史").font(.subheadline).foregroundColor(.secondary)
                    Spacer()
                    Button("清空") { confirmClear = true }.font(.caption)
                }
                .padding(.bottom,6)
                ForEach(history.items,id:\.self) { word in
                    HStack {
                        Button { runSearch(word,manual:true) } label: {
                            HStack {
                                Image(systemName:"clock").foregroundStyle(.secondary)
                                Text(word).multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                                Spacer()
                            }.frame(minHeight:46).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button { history.remove(word) } label: {
                            Image(systemName:"xmark").foregroundStyle(.secondary).frame(width:44,height:44)
                        }.accessibilityLabel("删除 \(word)")
                    }
                    Divider()
                }
            } else {
                Text("输入关键词开始搜索").foregroundColor(.secondary).padding(.top, 30)
            }
        }
        .padding(.horizontal, 16).padding(.top, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func runSearch(_ q: String,manual:Bool = false) {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        focused = false
        if manual && source == "jm" { history.learn(q) }
        history.add(q)
        query = q
        resetSearch()
        searched = true
        submitted = q
        guard source == "jm" else { return }
        if manual, searchMainTag <= 1, let id = directID {
            let ticket = generation
            loading = true
            Task {
                let result = try? await JMClient.shared.album(id:id)
                guard ticket == generation else { return }
                loading = false
                if let result, result.id == id, !result.name.isEmpty {
                    items = [Comic(id:id,name:result.name,author:result.authors.first ?? "")]
                    total = 1; page = 1
                    path.append(id)
                } else { await loadMore() }
            }
            return
        }
        Task { await loadMore() }
    }

    private func loadMore() async {
        guard searched && !loading else { return }
        if !items.isEmpty && items.count >= total && total > 0 { return }
        loading = true
        let ticket = generation
        failed = false
        defer { if generation == ticket { loading = false } }
        // Pages pass the block gate before publishing (see FeedView);
        // a fully-gated page keeps this call paging while the server
        // total says more exists — bounded like the other feeds.
        var hops = 0
        while hops < 10 {
            hops += 1
            do {
                let res = try await JMClient.shared.search(query: submitted, page: page + 1,
                                                           order: searchOrder, mainTag: searchMainTag)
                guard ticket == generation else { return }
                total = res.total
                page += 1
                if page == 1, let aid = res.redirectAid,
                   let detail = try? await JMClient.shared.album(id: aid) {
                    // JM id ("车牌号") search: the API points straight at one album.
                    guard ticket == generation else { return }
                    items = [Comic(id: detail.id, name: detail.name,
                                   author: detail.authors.first ?? "")]
                    total = 1
                    return
                }
                let gated = await blockStore.gatedVisible(res.items)
                guard ticket == generation else { return }
                items += gated
                if !gated.isEmpty { return }
                if res.items.isEmpty || items.count >= total { return }
            } catch { if ticket == generation { failed = true }; return }
        }
    }

    private func chipRow<V: Hashable>(label: String, options: [(V, String)],
                                      selection: Binding<V>) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.caption).foregroundColor(.secondary)
                .frame(width: 28, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(options.indices, id: \.self) { i in
                        let opt = options[i]
                        Button {
                            selection.wrappedValue = opt.0
                        } label: {
                            Text(opt.1)
                                .font(.caption.weight(selection.wrappedValue == opt.0 ? .bold : .regular))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(selection.wrappedValue == opt.0 ? accentPink : Color.white.opacity(0.08))
                                .foregroundColor(selection.wrappedValue == opt.0 ? .white : .primary)
                                .cornerRadius(13)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct FlowChips: View {
    let items: [String]
    var actionTitle: String? = nil
    var onAction: ((String) -> Void)? = nil
    var onTap: (String) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.self) { s in
                Button { onTap(s) } label: {
                    Text(s).font(.subheadline).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.white.opacity(0.08)).cornerRadius(16)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if let actionTitle, let onAction {
                        Button(role: .destructive) { onAction(s) } label: {
                            Label(actionTitle, systemImage: "eye.slash")
                        }
                    }
                }
            }
        }
    }
}

// MARK: - blocked tags management

struct BlockedTagsView: View {
    @EnvironmentObject var blockStore: BlockTagStore
    @State private var newTag = ""
    @State private var newAuthor = ""

    var body: some View {
        DockScroll {
            VStack(alignment: .leading, spacing: 14) {
                Text("作者").font(.headline)
                HStack(spacing: 8) {
                    TextField("输入要屏蔽的作者", text: $newAuthor)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Color.white.opacity(0.08)).cornerRadius(10)
                        .onSubmit { addNewAuthor() }
                    Button("添加") { addNewAuthor() }
                        .fontWeight(.semibold)
                        .disabled(newAuthor.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if blockStore.blockedAuthors.isEmpty {
                    Text("还没有屏蔽任何作者。在漫画详情页长按作者也可以快速屏蔽。")
                        .foregroundColor(.secondary)
                } else {
                    Text("长按可取消屏蔽").font(.caption).foregroundColor(.secondary)
                    FlowChips(items: blockStore.blockedAuthors,
                              actionTitle: "取消屏蔽",
                              onAction: { blockStore.removeAuthor($0) }) { _ in }
                }
                Text("标签").font(.headline).padding(.top, 8)
                HStack(spacing: 8) {
                    TextField("输入要屏蔽的标签", text: $newTag)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Color.white.opacity(0.08)).cornerRadius(10)
                        .onSubmit { addNew() }
                    Button("添加") { addNew() }
                        .fontWeight(.semibold)
                        .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if blockStore.blockedTags.isEmpty {
                    Text("还没有屏蔽任何标签。在漫画详情页长按标签也可以快速屏蔽。")
                        .foregroundColor(.secondary)
                } else {
                    Text("长按标签可取消屏蔽").font(.caption).foregroundColor(.secondary)
                    FlowChips(items: blockStore.blockedTags,
                              actionTitle: "取消屏蔽",
                              onAction: { blockStore.remove($0) }) { _ in }
                }
                Text("在首页、分类、搜索等列表中，作者命中屏蔽名单、或标题/作者/真实标签含屏蔽词的作品会直接隐藏；作品的作者与标签会随着浏览自动记录。收藏与历史不受影响。")
                    .font(.caption).foregroundColor(.secondary)
                    .padding(.top, 6)
            }
            .padding(16)
        }
        .tabMinimizeOnScroll()
        .navigationTitle("屏蔽标签与作者")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func addNew() {
        blockStore.add(newTag)
        newTag = ""
    }

    private func addNewAuthor() {
        blockStore.addAuthor(newAuthor)
        newAuthor = ""
    }
}

// MARK: - login

struct LoginView: View {
    @EnvironmentObject var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var password: String = ""
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("用户名", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $password)
                }
                if let errorText {
                    Section { Text(errorText).foregroundColor(.red).font(.subheadline) }
                }
                Section {
                    Button {
                        Task { await doLogin() }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView() } else { Text("登录").fontWeight(.semibold) }
                            Spacer()
                        }
                    }
                    .disabled(busy || name.isEmpty || password.isEmpty)
                }
                Section {
                    Text("登录后可同步账号收藏。密码只保存在这台手机的钥匙串里，不经过任何服务器中转。")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .navigationTitle("账号登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func doLogin() async {
        busy = true
        errorText = nil
        do {
            try await account.signIn(username: name.trimmingCharacters(in: .whitespaces),
                                     password: password)
            dismiss()
        } catch let e as JMError {
            if case .server(let msg) = e { errorText = msg }
            else { errorText = "登录失败，检查网络后再试" }
        } catch {
            errorText = "登录失败，检查网络后再试"
        }
        busy = false
    }
}

// MARK: - favorites (local + account)

struct FavoritesView: View {
    var profile = false
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var account: AccountStore
    @EnvironmentObject var blockStore: BlockTagStore
    @EnvironmentObject var downloads: DownloadManager
    @State private var showLogin = false
    @State private var selecting = false
    @State private var selectedIds: Set<String> = []
    @State private var processing = false
    @State private var removeBatch = false
    @State private var movingNew = false
    @State private var batchNote = ""
    @State private var favQuery = ""
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var renaming:FavFolder?
    @State private var editName = ""
    @State private var folderToDelete: FavFolder?
    // Render window for the cloud grid: the whole favorites list lives in
    // memory, but building all ~1000 cells the moment the profile page
    // opens (nested grid inside a VStack scroll view can go eager, and a
    // cold start is already busy with the home feed) froze the page on
    // entry. Only the first window of cells is built; scrolling grows it.
    @State private var cloudRenderLimit = 60
    @AppStorage("jm.favSortUpdate") private var sortUpdate = false
    @State private var dates = [String:Double]()
    @State private var attempted = Set<String>()
    @State private var fetchingDates = false
    @AppStorage("jm.favSortNewest") private var sortNewest = true

    var body: some View {
        NavigationStack {
            DockScroll {
                VStack(alignment: .leading, spacing: 0) {
                    if profile {
                    accountHeader
                    ProfileStatsCard()
                    CheckinCard()
                    ReadingStatsCard()
                    historyEntry
                    RecentStrip()
                    if account.isLoggedIn { ServiceTabs().id(Profile.current) }
                    } else {
                    if !account.isLoggedIn { accountHeader }
                    favControls
                    if sortUpdate && fetchingDates { ProgressView("正在补齐更新时间") }
                    else if sortUpdate && missingDates { Text("未提供更新时间的作品排在末尾").font(.caption).foregroundStyle(.secondary) }
                    if account.isLoggedIn {
                        folderChips
                        sectionTitle("账号收藏")
                        if account.cloudBulkLoading || account.cloudLoading {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在加载收藏 \(account.displayedCloud.count)/\(account.displayedCloudTotal)")
                                    .font(.subheadline).foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 16).padding(.bottom, 8)
                        } else if !sortNewest || sortUpdate, account.displayedCloudTotal > 0, !account.displayedCloudFullyLoaded {
                            HStack(spacing: 8) {
                                Text("已加载 \(account.displayedCloud.count)/\(account.displayedCloudTotal)，部分页面加载失败")
                                    .font(.caption).foregroundColor(.secondary)
                                Button("继续补全") {
                                    Task { await account.loadAllCloud() }
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundColor(accentPink)
                            }
                            .padding(.horizontal, 16).padding(.bottom, 8)
                        }
                        if shownCloud.isEmpty && !account.cloudLoading && !account.cloudBulkLoading {
                            Text(favQuery.isEmpty ? "这个收藏夹还没有收藏" : "没有匹配的收藏").foregroundColor(.secondary)
                                .padding(.horizontal, 16)
                        } else {
                            ComicGrid(items: shownCloudWindow,
                                      onLastAppear: {
                                          if cloudRenderLimit < shownCloud.count {
                                              cloudRenderLimit += 60
                                          } else {
                                              Task { await account.loadCloudPage() }
                                          }
                                      },
                                      folders: account.displayFolders,
                                      onMoveToFolder: { comic, fid in
                                          Task { await account.moveFavorite(aid: comic.id, toFolder: fid) }
                                      },
                                      selecting: selecting,
                                      selectedIds: selectedIds,
                                      onToggleSelect: { comic in
                                          if selectedIds.contains(comic.id) {
                                              selectedIds.remove(comic.id)
                                          } else {
                                              selectedIds.insert(comic.id)
                                          }
                                      })
                        }
                    }
                    if !shownLocal.isEmpty {
                        sectionTitle(account.isLoggedIn ? "本地收藏" : "收藏")
                        ComicGrid(items: shownLocal,selecting:selecting,selectedIds:selectedIds,onToggleSelect:{ comic in
                            if !selectedIds.insert(comic.id).inserted { selectedIds.remove(comic.id) }
                        })
                    } else if !favQuery.isEmpty {
                        Text("没有匹配的收藏").foregroundColor(.secondary)
                            .padding(.horizontal, 16).padding(.top, 10)
                    } else if !account.isLoggedIn {
                        VStack(spacing: 10) {
                            Image(systemName: "star").font(.largeTitle).foregroundColor(.secondary)
                            Text("还没有收藏").foregroundColor(.secondary)
                            Text("在作品详情页点击收藏").font(.caption).foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 50)
                    }
                    }
                }
                .padding(.bottom, 20)
            }
            .safeAreaInset(edge: .bottom) {
                if selecting { batchBar }
            }
            .sweep(selecting && !processing ? batchIds:[],$selectedIds)
            .refreshable { if !profile && account.isLoggedIn && !processing { await account.refreshCurrentFolder() } }
            .disabled(processing)
            .overlay { if processing { ProgressView().padding().glassSurface(Circle()) } }
            .confirmationDialog("取消所选作品的收藏？",isPresented:$removeBatch,titleVisibility:.visible) {
                Button("取消收藏",role:.destructive) { Task { await updateFavorites(nil) } }
            }
            .alert("批量操作",isPresented:Binding(get:{!batchNote.isEmpty},set:{ if !$0 { batchNote = "" } })) { Button("好") {} } message:{ Text(batchNote) }
            .alert("重命名收藏夹",isPresented:Binding(get:{renaming != nil},set:{if !$0 { renaming = nil }}),presenting:renaming) { item in
                TextField("收藏夹名称",text:$editName)
                Button("保存") { Task { await account.rename(item.id,name:editName) } }
                Button("取消",role:.cancel) {}
            }
            .alert("收藏夹",isPresented:Binding(get:{!account.folderNotice.isEmpty},set:{if !$0 { account.folderNotice = "" }})) {
                Button("好") {}
            } message:{ Text(account.folderNotice) }
            .onChange(of:account.cloudFolderId) { _ in selectedIds.removeAll() }
            .tabMinimizeOnScroll()
            .shelfTitle(profile ? "个人":"我的收藏")
            .toolbar { ToolbarItem(placement:.topBarTrailing) { if !profile { PickButton(active:$selecting,selection:$selectedIds) } } }
            .withDestinations()
            .sheet(isPresented: $showLogin) { LoginView() }
            .task(id: account.username) {
                guard !profile else { return }
                await account.ensureCloudCache()
                if !sortNewest || sortUpdate { await account.loadAllCloud() }
            }
            .task(id:dateKey) {
                guard !profile,sortUpdate else { return }
                await account.loadAllCloud()
                guard !Task.isCancelled else { return }
                fetchingDates = true
                defer { fetchingDates = false }
                for c in account.displayedCloud + library.favorites where c.updateStamp == nil && !attempted.contains(c.id) {
                    if Task.isCancelled { return }
                    let date = try? await JMClient.shared.album(id:c.id).updateStamp
                    if Task.isCancelled { return }
                    dates[c.id] = date
                    attempted.insert(c.id)
                }
            }
            .onChange(of: favQuery) { _ in cloudRenderLimit = 60; selectedIds.removeAll() }
            .onChange(of: sortNewest) { isNewest in
                cloudRenderLimit = 60
                if !isNewest { Task { await account.loadAllCloud() } }
            }
            .onChange(of: account.cloudFolderId) { _ in
                cloudRenderLimit = 60
                if !sortNewest || sortUpdate { Task { await account.loadAllCloud() } }
            }
        }
    }

    private var historyEntry: some View {
        NavigationLink {
            HistoryView()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundColor(accentPink)
                Text("观看历史").foregroundColor(.primary)
                Spacer()
                if !library.visibleHistory.isEmpty {
                    Text("\(library.visibleHistory.count) 本")
                        .font(.subheadline).foregroundColor(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func matchesQuery(_ c: Comic) -> Bool {
        favQuery.isEmpty
            || c.name.localizedCaseInsensitiveContains(favQuery)
            || c.author.localizedCaseInsensitiveContains(favQuery)
    }

    private var dateKey:String {
        "\(sortUpdate)/\(account.cloudFolderId)/\(account.username ?? "")/\(account.displayedCloud.count)/\(library.favorites.count)"
    }
    private var missingDates:Bool {
        (account.displayedCloud + library.favorites).contains { $0.updateStamp == nil && dates[$0.id] == nil }
    }
    private var shownCloud: [Comic] {
        var r = account.displayedCloud.filter(matchesQuery)
        // Earliest-first always reverses what is loaded: the bulk
        // loader fetches tail-first and publishes per wave, so the
        // head of the reversed partial list is genuinely the earliest
        // favorites. Waiting for full load before reversing showed
        // newest-first under the earliest label and read as scrambled
        // (2026-12-15 report); the progress banner covers the rest.
        if sortUpdate { return Comic.byUpdate(r,dates:dates,descending:sortNewest) }
        if !sortNewest { r.reverse() }
        return r
    }

    private var shownCloudWindow: [Comic] {
        Array(shownCloud.prefix(cloudRenderLimit))
    }

    private var shownLocal: [Comic] {
        if sortUpdate { return Comic.byUpdate(library.favorites.filter(matchesQuery),dates:dates,descending:sortNewest) }
        return library.favorites.filter(matchesQuery).sorted {
            sortNewest ? library.favDate(for: $0) > library.favDate(for: $1)
                       : library.favDate(for: $0) < library.favDate(for: $1)
        }
    }

    private var favControls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.caption).foregroundColor(.secondary)
                TextField("搜收藏（标题/作者）", text: $favQuery).font(.subheadline)
                if !favQuery.isEmpty {
                    Button { favQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .glassSurface(Capsule(), interactive: true)
            ForEach([false,true],id:\.self) { update in
                Button {
                    if sortUpdate == update { sortNewest.toggle() }
                    else { sortNewest = true; sortUpdate = update; cloudRenderLimit = 60 }
                } label: {
                    HStack(spacing:2) {
                        Text(update ? "更新时间":"收藏时间")
                        if update == sortUpdate { Image(systemName:sortNewest ? "arrow.down":"arrow.up") }
                    }.font(.caption.weight(.semibold)).fixedSize()
                        .foregroundStyle(update == sortUpdate ? accentPink : Color.secondary)
                        .padding(.horizontal,8).frame(minHeight:44).glassSurface(Capsule(),interactive:true)
                }
            }
            ColumnButton()
        }
        .padding(.horizontal, 16).padding(.top, 14)
    }

    private var batchItems:[Comic] {
        CoverLayout.distinct((account.isLoggedIn ? shownCloud:[]) + shownLocal)
    }
    private var batchIds:[String] { batchItems.map(\.id) }
    private var batchBar:some View {
        PickBar(ids:batchIds,selection:$selectedIds) {
            if account.isLoggedIn {
                Menu {
                    ForEach(account.displayFolders.filter { $0.id != "0" },id:\.id) { folder in
                        Button(folder.name) { Task { await updateFavorites(folder.id) } }
                            .disabled(folder.id == account.cloudFolderId || folder.id.hasPrefix("pending-"))
                    }
                    Button("新建并移入") { newFolderName = ""; movingNew = true; showNewFolder = true }
                } label:{ Label("管理收藏夹",systemImage:"folder") }
            }
            Button(action:downloadSelected) { Label("下载",systemImage:"arrow.down.circle") }
            Button(role:.destructive) { removeBatch = true } label:{ Label("取消收藏",systemImage:"star.slash") }
        }
    }
    private func updateFavorites(_ folder:String?) async {
        guard !processing else { return }
        processing = true
        defer { processing = false }
        let cloud = Set(account.isLoggedIn ? shownCloud.map(\.id):[])
        let user = account.username
        for comic in batchItems where selectedIds.contains(comic.id) {
            guard user == account.username else { break }
            do {
                if cloud.contains(comic.id) {
                    if let folder {
                        try await account.assign(comic.id,to:folder)
                    } else {
                        try await account.setFavorite(comic,false)

                    }
                } else {
                    guard folder == nil, library.isFavorite(comic.id) else { continue }
                    library.toggleFavorite(comic)
                }
                selectedIds.remove(comic.id)
            } catch { continue }
        }
        if selectedIds.isEmpty { selecting = false }
        else { batchNote = "未处理 \(selectedIds.count) 本，已保留选择。仅账号收藏可移动，请检查网络或收藏状态。" }
    }

    private func downloadSelected() {
        for comic in batchItems where selectedIds.contains(comic.id) {
            downloads.enqueue(albumId: comic.id, title: comic.name, category: comic.categoryTitle)
        }
        selecting = false
        selectedIds.removeAll()
    }

    private var folderChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(account.displayFolders) { folder in
                    Button {
                        Task { await account.switchFolder(folder.id) }
                    } label: {
                        Text(folder.name)
                            .font(.subheadline.weight(account.cloudFolderId == folder.id ? .bold : .regular))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(account.cloudFolderId == folder.id ? accentPink : Color.white.opacity(0.08))
                            .foregroundColor(account.cloudFolderId == folder.id ? .white : .primary)
                            .cornerRadius(16)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if folder.id != "0" {
                            Button("重命名") { editName = folder.name; renaming = folder }
                            Button(role: .destructive) { folderToDelete = folder } label: {
                                Label("删除收藏夹", systemImage: "trash")
                            }
                        }
                    }
                }
                Button {
                    movingNew = false
                    newFolderName = ""
                    showNewFolder = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.caption.weight(.bold))
                        Text("新建").font(.subheadline)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.white.opacity(0.08))
                    .foregroundColor(accentPink)
                    .cornerRadius(16)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 12)
        .alert("新建收藏夹", isPresented: $showNewFolder) {
            TextField("收藏夹名称", text: $newFolderName)
            Button("创建") { Task {
                let name = newFolderName.trimmingCharacters(in:.whitespacesAndNewlines)
                let before = Set(account.displayFolders.map(\.id))
                await account.createFolder(name:name)
                if movingNew {
                    if let folder = account.displayFolders.first(where:{ $0.name == name && !before.contains($0.id) && !$0.id.hasPrefix("pending-") }) {
                        await updateFavorites(folder.id)
                    } else { batchNote = "暂未确认新收藏夹，未移动作品" }
                }
            } }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("删除收藏夹「\(folderToDelete?.name ?? "")」？",
                            isPresented: Binding(get: { folderToDelete != nil },
                                                 set: { if !$0 { folderToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let f = folderToDelete { Task { await account.deleteFolder(id: f.id) } }
                folderToDelete = nil
            }
            Button("取消", role: .cancel) { folderToDelete = nil }
        }
    }

    private var accountHeader: some View {
        HStack(spacing: 10) {
            NavigationLink { AccountTools() } label: {
            Image(systemName: account.isLoggedIn ? "person.circle.fill" : "person.circle")
                .font(.title2).foregroundColor(account.isLoggedIn ? accentPink : .secondary)
            }.accessibilityLabel("账号信息")
            if account.isLoggedIn {
                Text(account.username ?? "").font(.headline)
                Spacer()
                Button("注销") { account.signOut() }.font(.subheadline)
            } else {
                Text("未登录").font(.headline)
                Spacer()
                Button("登录同步收藏") { showLogin = true }
                    .font(.subheadline).fontWeight(.semibold)
                    .foregroundColor(accentPink)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06))
        .cornerRadius(12)
        .padding(.horizontal, CoverLayout.margin).padding(.top, 12)
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.headline)
            .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, CoverLayout.gutter)
    }

}

// MARK: - detail

struct DetailView: View {
    var onRead:((ReaderRoute)->Void)? = nil
    private func startReading(_ target:ReaderRoute) {
        if let onRead { onRead(target) } else { readerRoute = target }
    }
    let albumId: String
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var account: AccountStore
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var blockStore: BlockTagStore
    @Environment(\.dismiss) private var dismiss
    @State private var detail: AlbumDetail?
    @State private var loadFailed = false
    @State private var cloudFav: Bool = false
    @State private var favBusy = false
    @State private var favAlert: String?
    @State private var tagsExpanded = false
    @State private var idCopied = false
    /// The reader is presented as a full-screen cover, NOT pushed onto the
    /// navigation stack: on iOS 27.3 pushing it from a deep stack left the
    /// stack's visual order one step behind (the reader ran underneath the
    /// detail/author views and only surfaced after they were popped).
    @State private var readerRoute: ReaderRoute?

    private var asComic: Comic? {
        guard let d = detail else { return nil }
        return Comic(id: d.id, name: d.name, author: d.authors.first ?? "")
    }

    private var isFav: Bool {
        account.isLoggedIn ? cloudFav : (asComic.map { library.isFavorite($0.id) } ?? false)
    }

    @State private var section = 1
    @State private var downloadOptions = false
    private func overview(_ d:AlbumDetail) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.center,spacing:0) {
                header(d)
                VStack(alignment:.leading,spacing:2) {
                        Text(d.name).font(.title3).fontWeight(.bold)
                            .padding(.horizontal, 16).padding(.top, 12)
                        if !d.authors.isEmpty {
                            authorRow(d)
                        }
                        HStack(spacing: 5) {
                            Button {
                                UIPasteboard.general.string = d.id
                                withAnimation { idCopied = true }
                                Task {
                                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                                    withAnimation { idCopied = false }
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text("ID \(d.id)")
                                    Image(systemName: idCopied ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 9))
                                    if idCopied { Text("已复制") }
                                }
                                .font(.caption).foregroundColor(accentPink)
                            }
                            .buttonStyle(.plain)
                            Text("· \(metaLine(d))").font(.caption).foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 16).padding(.top, 5)
                }
            }.padding(.leading,16)
            if onRead == nil { readButton(d).padding(.bottom,6) }
            HStack {
                if account.isLoggedIn { TrackingButton(id:d.id) }
                Spacer()
                Button { downloadOptions = true } label: { Label("下载",systemImage:"arrow.down.circle") }
            }.font(.subheadline.weight(.medium)).padding(14)
            .glassSurface(Capsule()).padding(.horizontal)
        }.padding(.vertical,12)
        .sheet(isPresented:$downloadOptions) {
            NavigationStack {
                VStack {
                    downloadButton(d)
                    OfflinePicker(album:d)
                }
            }
        }
    }

    private func sections(_ d:AlbumDetail) -> some View {
        VStack(spacing:12) {
            if onRead == nil {
            Picker("作品信息",selection:$section) {
                Text("简介").tag(0)
                Text("目录").tag(1)
                Text("评论").tag(2)
            }.pickerStyle(.segmented).padding(.horizontal,CoverLayout.margin)
            }
            if section == 0 || onRead != nil {
                DockScroll {
                    VStack(alignment:.leading) {
                        if !d.tags.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                FlowChips(items: tagsExpanded ? d.tags : Array(d.tags.prefix(8)),
                                          actionTitle: "屏蔽此标签",
                                          onAction: { blockStore.add($0) }) { appState.requestSearch($0,scope:3) }
                                if d.tags.count > 8 {
                                    Button { withAnimation { tagsExpanded.toggle() } } label: {
                                        Text(tagsExpanded ? "收起标签" : "展开全部 \(d.tags.count) 个标签")
                                            .font(.caption.weight(.semibold)).foregroundColor(accentPink)
                                    }
                                }
                            }
                            .padding(.horizontal, 16).padding(.top, 12)
                        }
                        Text(d.description.isEmpty ? "暂无简介" : d.description).padding()
                    }
                }
            } else if section == 1 {
                ChapterDirectory(chapters:d.chapters,current:library.progressFor(albumId:d.id)?.chapterId) { ch in
                    let pos = library.progressFor(albumId:d.id)
                    startReading(ReaderRoute(albumId:d.id,albumName:d.name,chapters:d.chapters,startChapterId:ch.id,
                        startPage:pos?.chapterId == ch.id ? pos?.page ?? 0 : 0))
                }
            } else {
                CommentsView(albumId:d.id,chapterIDs:d.chapters.map(\.id))
            }
        }
    }

    var body: some View {
        Group {
            if let d = detail {
                GeometryReader { g in
                    if g.size.width > 900 && g.size.width > g.size.height {
                        HStack(alignment:.top) {
                            DockScroll { overview(d) }.frame(width:max(370,g.size.width*0.36))
                            Divider()
                            sections(d)
                        }
                    } else {
                        VStack(spacing:16) {
                            ScrollView { overview(d) }.frame(height:min(onRead == nil ? 330 : 225,g.size.height*0.52))
                            sections(d)
                        }
                    }
                }
            } else if loadFailed {
                VStack(spacing: 12) {
                    Text("加载失败").font(.headline)
                    Button("重试") { Task { await load() } }
                }
            } else {
                ProgressView("加载中…")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if asComic != nil {
                    Button {
                        if isFav && account.isLoggedIn { justAdded = false; manage = true }
                        else { Task { await toggleFav() } }
                    } label:{ Label(isFav ? "管理收藏":"收藏",systemImage:isFav ? "star.fill":"star") }
                    .disabled(favBusy).popover(isPresented:$manage) { folderPanel }
                }
            }
            ToolbarItem(placement:.topBarTrailing) {
                if let d = detail { ShareLink(item:"JM" + d.id) }
            }
        }
        .swipeAnywhereBack { dismiss() }
        .fullScreenCover(item: $readerRoute) { route in
            ReaderView(route: route)
        }
        .alert("提示", isPresented: Binding(
            get: { favAlert != nil },
            set: { if !$0 { favAlert = nil } })) {
            Button("好", role: .cancel) { favAlert = nil }
        } message: {
            Text(favAlert ?? "")
        }
        .task { if detail == nil { await load() } }
            }

    /// Favorite failure wording: an expired login (401 / 「請先登入會員」)
    /// gets its own message so the user knows to sign in again instead
    /// of tapping a star that silently does nothing.
    private func favErrorMessage(_ error: Error) -> String {
        if let e = error as? JMError {
            switch e {
            case .http(401):
                return "登录已失效，请重新登录"
            case .server(let msg) where msg.contains("登") || msg.contains("會員") || msg.contains("会员"):
                return "登录已失效，请重新登录"
            default:
                break
            }
        }
        return "收藏失败，请重试"
    }

    @State private var manage = false
    @State private var justAdded = false
    @State private var memberships = Set<String>()
    @State private var checked = Set<String>()
    @State private var newFolder = ""
    @State private var creating = false
    @State private var issue = ""
    private var folderPanel:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(justAdded ? "已加入默认收藏":"管理收藏").font(.headline)
            Divider()
            ScrollView {
                VStack(alignment:.leading) {
                    ForEach(account.displayFolders.filter { $0.id != "0" && !$0.id.hasPrefix("pending-") }) { folder in
                        Button { Task { await assign(folder.id) } } label:{
                            HStack {
                                Label(folder.name,systemImage:"folder"); Spacer()
                                if memberships.contains(folder.id) { Image(systemName:"checkmark") }
                                else if !checked.contains(folder.id) { ProgressView() }
                            }.frame(minHeight:44)
                        }.disabled(memberships.contains(folder.id))
                    }
                    Button { newFolder = ""; creating = true } label:{ Label("新建收藏夹",systemImage:"plus").frame(minHeight:44) }
                }
            }.frame(maxHeight:250)
            if !issue.isEmpty { Text(issue).font(.caption) }
            Divider()
            Button(role:.destructive) { Task { await toggleFav() } } label:{ Label("取消收藏",systemImage:"star.slash").frame(minHeight:44) }
        }.padding().frame(width:310).disabled(favBusy)
        .alert("新建收藏夹",isPresented:$creating) {
            TextField("名称",text:$newFolder)
            Button("创建并归类") { Task {
                let name = newFolder.trimmingCharacters(in:.whitespacesAndNewlines)
                let prior = Set(account.displayFolders.map(\.id))
                await account.createFolder(name:name)
                if let f = account.displayFolders.first(where:{ $0.name == name && !prior.contains($0.id) && !$0.id.hasPrefix("pending-") }) { await assign(f.id) }
                else { issue = "暂未确认新收藏夹" }
            } }
            Button("取消",role:.cancel) {}
        }.task {
            memberships = []; checked = []; issue = ""
            await account.refreshFolderList()
            for folder in account.displayFolders where folder.id != "0" && !folder.id.hasPrefix("pending-") {
                guard !Task.isCancelled else { return }
                do { if try await account.membership(albumId,in:folder.id) { memberships.insert(folder.id) } }
                catch { issue = "部分归属暂未确认" }
                checked.insert(folder.id)
            }
        }
    }
    private func assign(_ id:String) async {
        guard !favBusy else { return }
        favBusy = true; defer { favBusy = false }
        do { try await account.assign(albumId,to:id); manage = false }
        catch { issue = "暂未确认归类结果，请刷新" }
    }
    private func toggleFav() async {
        guard let comic = asComic,!favBusy else { return }
        guard account.isLoggedIn else { library.toggleFavorite(comic); return }
        favBusy = true; defer { favBusy = false }
        let desired = !cloudFav
        do {
            try await account.setFavorite(comic,desired)
            cloudFav = desired
            justAdded = desired
            manage = desired
        } catch {
            if manage { issue = "暂未确认收藏状态" }
            else { favAlert = favErrorMessage(error) }
        }
    }

    private func header(_ d: AlbumDetail) -> some View {
        RemoteImage(path:ImagePipe.coverPath(albumId:d.id))
            .frame(width:96,height:128).clipped().cornerRadius(10)
    }

    private func authorRow(_ d: AlbumDetail) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text("作者").font(.caption).foregroundColor(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(d.authors, id: \.self) { a in
                        Button {
                            appState.requestSearch(a,scope:2)
                        } label: {
                            Text(a)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(accentPink)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(accentPink.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) { blockStore.addAuthor(a) } label: {
                                Label("屏蔽该作者", systemImage: "eye.slash")
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 7)
    }

    private func metaLine(_ d: AlbumDetail) -> String {
        var parts: [String] = []
        if !d.totalViews.isEmpty { parts.append("浏览 \(d.totalViews)") }
        if !d.likes.isEmpty { parts.append("点赞 \(d.likes)") }
        if d.chapters.isEmpty { parts.append("共 \(d.totalPhotos) 页") }
        else { parts.append("共 \(d.chapters.count) 话") }
        return parts.joined(separator: " · ")
    }

    private func readButton(_ d: AlbumDetail) -> some View {
        let prog = library.progressFor(albumId: d.id)
        let targetChapter = prog?.chapterId ?? d.firstChapterId
        let targetPage = (prog != nil && prog!.chapterId == targetChapter) ? prog!.page : 0
        let route = ReaderRoute(albumId: d.id, albumName: d.name, chapters: d.chapters,
                                startChapterId: targetChapter, startPage: targetPage)
        return Button { startReading(route) } label: {
            Text(prog == nil ? "开始阅读" : "继续阅读 · \(prog!.chapterName) 第\(prog!.page + 1)页")
                .font(.headline).foregroundColor(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 13)
                .background(accentPink).cornerRadius(12)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.top, 16)
    }

    @ViewBuilder
    private func downloadButton(_ d: AlbumDetail) -> some View {
        if downloads.store.record(for: d.id) != nil {
            Label("已下载，可在「文件」App 里打开", systemImage: "checkmark.circle.fill")
                .font(.subheadline).foregroundColor(.green)
                .padding(.horizontal, 16).padding(.top, 12)
        } else if let job = downloads.job(for: d.id) {
            DownloadProgressStrip(job: job)
                .padding(.horizontal, 16).padding(.top, 14)
        } else {
            Button {
                downloads.enqueue(albumId: d.id, title: d.name, category: d.categoryTitle)
            } label: {
                Label("下载整本 PDF", systemImage: "arrow.down.circle")
                    .font(.headline).foregroundColor(accentPink)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(Color.white.opacity(0.08)).cornerRadius(12)
            }
            .padding(.horizontal, 16).padding(.top, 10)
        }
    }

    private func load() async {
        loadFailed = false
        do {
            // Overall cap: if the album call has not answered in 20 s (a dead
            // or stalled line can otherwise spin on the loading view for
            // minutes), surface the failure state with its retry button.
            let d = try await withThrowingTaskGroup(of: AlbumDetail.self) { group in
                group.addTask { try await JMClient.shared.album(id: albumId) }
                group.addTask {
                    try await Task.sleep(nanoseconds: 20_000_000_000)
                    throw JMError.badResponse
                }
                let first = try await group.next()!
                group.cancelAll()
                return first
            }
            detail = d
            blockStore.remember(albumId: d.id, tags: d.tags, authors: d.authors)
            cloudFav = d.isFavorite
            if d.isFavorite { account.clearRemovedFav(d.id) }
        } catch { loadFailed = true }
    }
}

struct DownloadProgressStrip: View {
    @ObservedObject var job: DownloadJob
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(job.phase).font(.caption).foregroundColor(.secondary).lineLimit(1)
                Spacer()
                Text("\(job.donePages)/\(job.totalPages) 页").font(.caption).foregroundColor(.secondary)
            }
            ProgressView(value: job.fraction).tint(accentPink)
        }
    }
}


// MARK: - storage page (个人 page)

struct StorageView: View {
    @State private var imgBytes: Int64 = 0
    @State private var imgFiles: Int = 0
    @State private var dlBytes: Int64 = 0
    @State private var dlFiles: Int = 0
    @State private var confirmClear = false
    @State private var justCleared = false

    private func fmt(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }

    var body: some View {
        DockScroll {
            VStack(spacing: 14) {
                VStack(spacing: 6) {
                    Text("总占用").font(.caption).foregroundColor(.secondary)
                    Text(fmt(imgBytes + dlBytes))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .foregroundColor(accentPink)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))

                VStack(spacing: 0) {
                    row(icon: "photo.stack", title: "图片缓存",
                        sub: "\(imgFiles) 张封面与漫画页", value: fmt(imgBytes))
                    Divider().padding(.leading, 46)
                    row(icon: "arrow.down.doc", title: "已下载漫画",
                        sub: "\(dlFiles) 本（PDF，在下载页左滑删除）", value: fmt(dlBytes))
                }
                .padding(.vertical, 6)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))

                Button {
                    confirmClear = true
                } label: {
                    HStack {
                        Spacer()
                        if justCleared {
                            Label("已清理", systemImage: "checkmark.circle.fill")
                        } else {
                            Text("清理图片缓存")
                        }
                        Spacer()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(justCleared ? .secondary : accentPink)
                }
                .disabled(imgBytes == 0 || justCleared)
                .padding(.vertical, 13)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))

                Text("图片缓存是看过的封面和漫画页，清掉不影响收藏与已下载漫画，下次打开会重新下载。")
                    .font(.caption).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .confirmationDialog("清理图片缓存？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清理", role: .destructive) { Task { await clear() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清掉 \(fmt(imgBytes)) 图片缓存，已下载的漫画不受影响。")
        }
    }

    private func row(icon: String, title: String, sub: String, value: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundColor(accentPink)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline)
                Text(sub).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Text(value)
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
        }
        .padding(.horizontal, CoverLayout.margin)
        .padding(.vertical, 10)
    }

    private func reload() async {
        let usage = await Task.detached {
            (ImagePipe.shared.diskCacheUsage(), DownloadedStore.diskUsage())
        }.value
        imgBytes = usage.0.bytes
        imgFiles = usage.0.files
        dlBytes = usage.1.bytes
        dlFiles = usage.1.files
    }

    private func clear() async {
        await Task.detached { ImagePipe.shared.clearDiskCache() }.value
        justCleared = true
        await reload()
    }
}

// MARK: - reading stats card (个人 page)

struct ReadingStatsCard: View {
    @EnvironmentObject var stats: ReadingStatsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("阅读统计").font(.subheadline.weight(.semibold))
            if stats.albumCount == 0 {
                Text("开始阅读后，这里会统计你读过的漫画、章节和时长")
                    .font(.caption).foregroundColor(.secondary)
            } else {
                HStack(spacing: 0) {
                    stat("读过", "\(stats.albumCount) 本")
                    stat("章节", "\(stats.chapterCount) 话")
                    stat("页数", "\(stats.pagesRead) 页")
                    stat("时长", durationText)
                }
            }
        }
        .padding(.vertical, 13).padding(.horizontal, CoverLayout.margin)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 14)
        // Totals are recorded silently while reading (publishing mid-push
        // popped the reader); refresh the display values when this card
        // appears.
        .onAppear { stats.flushPublishes() }
    }

    private var durationText: String {
        let m = stats.secondsRead / 60
        if m < 60 { return "\(m) 分钟" }
        return "\(m / 60) 小时 \(m % 60) 分"
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(label).font(.caption).foregroundColor(.secondary)
            Text(value)
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .foregroundColor(accentPink)
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - profile stats strip (个人 page)

struct ProfileStatsCard: View {
    @EnvironmentObject var account: AccountStore
    @State private var showLogin = false

    var body: some View {
        if account.isLoggedIn {
            Group {
                if let s = account.stats {
                    statsCard(s)
                } else {
                    syncPrompt
                }
            }
            .sheet(isPresented: $showLogin) { LoginView() }
        }
    }

    /// exp / level / coin only arrive with the login response; a session that
    /// has been alive since before the stats strip shipped has none cached.
    private var syncPrompt: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("账号数据未同步").font(.subheadline.weight(.semibold))
                Text("经验、等级、金币在登录时同步，重新登录一次即可显示")
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Button("重新登录") { showLogin = true }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(accentPink)
        }
        .padding(.vertical, 13).padding(.horizontal, CoverLayout.margin)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private func statsCard(_ s: AccountStore.MemberStats) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("LV \(s.level)")
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .foregroundColor(accentPink)
                ProgressView(value: Double(s.exp), total: Double(max(s.nextLevelExp, 1)))
                    .tint(accentPink)
                Text("\(s.exp)/\(s.nextLevelExp)")
                    .font(.caption).foregroundColor(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 0) {
                stat("经验值", "\(s.exp)")
                stat("J Coins", "\(s.coin)")
                stat("可收藏数量", "\(s.favoritesCount)/\(s.favoritesMax)")
            }
        }
        .padding(.vertical, 13).padding(.horizontal, CoverLayout.margin)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(label).font(.caption).foregroundColor(.secondary)
            Text(value)
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .foregroundColor(accentPink)
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - settings (个人 page, gear at top right)

struct SettingsView: View {
    @EnvironmentObject var blockStore: BlockTagStore

    @AppStorage("settings.autoCheckIn") private var autoCheckIn = true
    @State private var storageBytes: Int64?
    @State private var apiModeText = "自动"

    var body: some View {
        DockScroll {
            VStack(spacing: 14) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Image(systemName: "calendar.badge.checkmark")
                            .foregroundColor(accentPink)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动签到").foregroundColor(.primary)
                            Text("每天第一次打开 App 时自动签到")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $autoCheckIn)
                            .labelsHidden()
                            .tint(accentPink)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    Divider().padding(.leading, 52)
                    navRow(icon: "network", title: "线路设置", value: apiModeText) {
                        LineSettingsView()
                    }
                    Divider().padding(.leading, 52)
                    navRow(icon: "internaldrive", title: "存储空间",
                           value: storageBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }) {
                        StorageView()
                    }
                    Divider().padding(.leading, 52)
                    navRow(icon: "eye.slash", title: "屏蔽标签与作者",
                           value: (blockStore.blockedTags.count + blockStore.blockedAuthors.count) == 0
                               ? nil : "\(blockStore.blockedTags.count + blockStore.blockedAuthors.count) 项") {
                        BlockedTagsView()
                    }
                    Divider().padding(.leading, 52)
                    navRow(icon:"book", title:"漫画阅读", value:nil) { ReaderPreferences() }
                    navRow(icon: "externaldrive", title: "备份与恢复", value: nil) {
                        BackupRestoreView()
                    }
                    Divider().padding(.leading, 52)
                    navRow(icon: "slider.horizontal.3", title: "外观、网络与隐私", value: nil) {
                        PlusSettings()
                    }
                    Text("JMReader Plus · " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                        .font(.caption).foregroundStyle(.secondary).padding()
                }
                .padding(.vertical, 6)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))



                Text("线路名单来自 JM 官方域名分发，只包含官方域名，不使用任何第三方镜像。")
                    .font(.caption).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let manual = LineStore.shared.manualAPIHost,
               let line = LineStore.shared.apiLines().first(where: { $0.host == manual }) {
                apiModeText = line.name.isEmpty ? manual : line.name
            } else {
                apiModeText = "自动"
            }
            storageBytes = await Task.detached {
                ImagePipe.shared.diskCacheUsage().bytes + DownloadedStore.diskUsage().bytes
            }.value
        }
    }

    private func navRow<Dest: View>(icon: String, title: String, value: String?,
                                    @ViewBuilder dest: () -> Dest) -> some View {
        NavigationLink {
            dest()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundColor(accentPink)
                    .frame(width: 24)
                Text(title).foregroundColor(.primary)
                Spacer()
                if let value {
                    Text(value).font(.subheadline).foregroundColor(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - line (domain) settings

struct LineSettingsView: View {
    @State private var apiLines: [APILine] = []
    @State private var imgHosts: [String] = []
    @State private var manualAPI: String?
    @State private var manualIMG: String?
    @State private var apiMs: [String: Int] = [:]
    @State private var imgMs: [String: Int] = [:]
    @State private var apiFailed: Set<String> = []
    @State private var imgFailed: Set<String> = []
    @State private var testing = false
    @State private var refreshing = false
    @State private var refreshedText = ""

    var body: some View {
        DockScroll {
            VStack(spacing: 14) {
                sectionCard(
                    title: "API 线路",
                    subtitle: "接口域名，决定搜索、详情、收藏等请求走哪条线"
                ) {
                    autoRow(isManual: manualAPI == nil) {
                        LineStore.shared.manualAPIHost = nil
                        manualAPI = nil
                    }
                    ForEach(apiLines, id: \.host) { line in
                        Divider().padding(.leading, 52)
                        lineRow(
                            title: line.name.isEmpty ? line.host : line.name,
                            sub: line.name.isEmpty ? nil : line.host,
                            ms: apiMs[line.host],
                            failed: apiFailed.contains(line.host),
                            selected: manualAPI == line.host,
                            fastest: apiMs.values.min() == apiMs[line.host] && apiMs[line.host] != nil
                        ) {
                            LineStore.shared.manualAPIHost = line.host
                            manualAPI = line.host
                        }
                    }
                }

                sectionCard(
                    title: "图片线路",
                    subtitle: "封面与漫画页的图片 CDN，决定图片加载速度"
                ) {
                    autoRow(isManual: manualIMG == nil) {
                        LineStore.shared.manualIMGHost = nil
                        manualIMG = nil
                    }
                    ForEach(imgHosts, id: \.self) { host in
                        Divider().padding(.leading, 52)
                        lineRow(
                            title: host,
                            sub: nil,
                            ms: imgMs[host],
                            failed: imgFailed.contains(host),
                            selected: manualIMG == host,
                            fastest: imgMs.values.min() == imgMs[host] && imgMs[host] != nil
                        ) {
                            LineStore.shared.manualIMGHost = host
                            manualIMG = host
                        }
                    }
                }

                Button {
                    Task { await testAll() }
                } label: {
                    HStack {
                        Spacer()
                        if testing { ProgressView() }
                        else { Text("全部测速") }
                        Spacer()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(accentPink)
                }
                .disabled(testing)
                .padding(.vertical, 13)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))

                HStack(spacing: 8) {
                    Text(refreshedText)
                        .font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button {
                        Task { await refreshList() }
                    } label: {
                        if refreshing { ProgressView() }
                        else { Text("刷新线路名单").font(.caption.weight(.semibold)) }
                    }
                    .disabled(refreshing)
                    .tint(accentPink)
                }
                .padding(.horizontal, 4)

                Text("自动模式下所有线路同时竞速，用最快的那条；手动指定后优先走选中的线路，挂了会自动回退到其他线路。测速结果只用来参考，延迟低不等于一定更稳。")
                    .font(.caption).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .navigationTitle("线路设置")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            reload()
            await LineStore.shared.refreshIfStale()
            reload()
        }
    }

    private func sectionCard<Content: View>(title: String, subtitle: String,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) { content() }
                .padding(.vertical, 6)
                .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func autoRow(isManual: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "bolt.fill")
                    .foregroundColor(accentPink)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动").foregroundColor(.primary)
                    Text("全部线路竞速，用最快的")
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                if isManual {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(accentPink)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func lineRow(title: String, sub: String?, ms: Int?, failed: Bool,
                         selected: Bool, fastest: Bool,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundColor(.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundColor(.primary)
                        .lineLimit(1)
                    if let sub {
                        Text(sub).font(.caption).foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if testing && ms == nil && !failed {
                    ProgressView()
                } else if let ms {
                    Text("\(ms) ms")
                        .font(.subheadline.weight(fastest ? .bold : .regular))
                        .foregroundColor(fastest ? accentPink : .secondary)
                } else if failed {
                    Text("超时").font(.subheadline).foregroundColor(.red)
                } else {
                    Text("未测").font(.subheadline).foregroundColor(.secondary)
                }
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(accentPink)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func reload() {
        apiLines = LineStore.shared.apiLines()
        imgHosts = LineStore.shared.imgHosts()
        manualAPI = LineStore.shared.manualAPIHost
        manualIMG = LineStore.shared.manualIMGHost
        if let date = LineStore.shared.refreshedAt() {
            let f = DateFormatter()
            f.dateFormat = "MM-dd HH:mm"
            refreshedText = "名单更新于 \(f.string(from: date))"
        } else {
            refreshedText = "名单尚未联网更新（使用内置官方域名）"
        }
    }

    private func refreshList() async {
        refreshing = true
        defer { refreshing = false }
        await LineStore.shared.refreshIfStale(force: true)
        reload()
    }

    private func testAll() async {
        testing = true
        defer { testing = false }
        apiMs = [:]; imgMs = [:]; apiFailed = []; imgFailed = []
        let lines = apiLines
        let hosts = imgHosts
        await withTaskGroup(of: Void.self) { group in
            for line in lines {
                group.addTask {
                    let ms = await LineStore.measureAPI(host: line.host)
                    LineManager.shared.note(line.host,ms)
                    await MainActor.run {
                        if let ms { apiMs[line.host] = ms } else { apiFailed.insert(line.host) }
                    }
                }
            }
            for host in hosts {
                group.addTask {
                    let ms = await LineStore.measureIMG(host: host)
                    LineManager.shared.note(host,ms)
                    await MainActor.run {
                        if let ms { imgMs[host] = ms } else { imgFailed.insert(host) }
                    }
                }
            }
        }
    }
}

// MARK: - auto daily check-in

enum AutoCheckIn {
    private static var todayKey: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    static var todayNotice: String? {
        let d = UserDefaults.standard
        guard d.string(forKey: "autoCheckin.noticeDay") == todayKey else { return nil }
        return d.string(forKey: "autoCheckin.notice")
    }

    /// Runs once per day on launch / login change: if today's check-in is
    /// still open, sign it and remember the reward for the profile card.
    /// A failed attempt leaves the day unset so the next launch retries.
    @MainActor
    static func runIfNeeded(account: AccountStore) async {
        let d = UserDefaults.standard
        let enabled = d.object(forKey: "settings.autoCheckIn") as? Bool ?? true
        guard enabled, account.isLoggedIn, let uid = AccountStore.currentUserId else { return }
        guard d.string(forKey: "autoCheckin.day") != todayKey else { return }
        guard let info = try? await JMClient.shared.dailyInfo(userId: uid) else { return }
        if info.todaySigned {
            d.set(todayKey, forKey: "autoCheckin.day")
            return
        }
        do {
            let reward = try await JMClient.shared.dailyCheck(userId: uid, dailyId: info.dailyId)
            account.applyCheckinReward(reward)
            d.set(todayKey, forKey: "autoCheckin.day")
            d.set("今日已自动签到\(reward.isEmpty ? "" : "：\(reward)")", forKey: "autoCheckin.notice")
            d.set(todayKey, forKey: "autoCheckin.noticeDay")
        } catch {
            // leave the day unset; next launch retries
        }
    }
}

// MARK: - daily check-in card (个人 page)

struct CheckinCard: View {
    @EnvironmentObject var account: AccountStore
    @State private var info: DailyInfo?
    @State private var loading = false
    @State private var checking = false
    @State private var notice: String?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "calendar.badge.checkmark")
                    .foregroundColor(accentPink)
                Text("每日签到").font(.headline)
                Spacer()
                if let info {
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 3) {
                            Text("本月已签 \(info.signedCount) 天 · \(info.eventName)")
                                .font(.caption).foregroundColor(.secondary)
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold)).foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if !account.isLoggedIn {
                Text("登录后每天签到，领金币和经验奖励").font(.subheadline).foregroundColor(.secondary)
            } else if let info {
                calendar(info)
                HStack(alignment: .center, spacing: 10) {
                    Text("连签3天 +\(info.threeCoin) 金币 · 连签7天 +\(info.sevenCoin) 金币 · 补签 \(info.makeupUsed)/\(info.makeupLimit)")
                        .font(.caption2).foregroundColor(.secondary)
                    Spacer()
                    if info.todaySigned {
                        Label("今日已签", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.secondary)
                    } else {
                        Button {
                            Task { await checkIn() }
                        } label: {
                            if checking { ProgressView() }
                            else { Text("立即签到").font(.subheadline.weight(.bold)) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accentPink)
                        .disabled(checking)
                    }
                }
                if let notice {
                    Text(notice).font(.caption).foregroundColor(accentPink)
                } else if info.todaySigned, let auto = AutoCheckIn.todayNotice {
                    Text(auto).font(.caption).foregroundColor(.secondary)
                }
            } else if loading {
                HStack { Spacer(); ProgressView(); Spacer() }
            } else {
                Text("签到信息没加载出来，进页面会自动重试").font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(14)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .task(id: account.username) { await load() }
    }

    /// Collapsed (default) shows only the week containing today; tapping
    /// the header expands to the full month.
    private func calendar(_ info: DailyInfo) -> some View {
        Group {
            if expanded {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                    ForEach(info.weeks.flatMap { $0 }) { day in
                        dayCell(day, today: day.date == info.todayString)
                    }
                }
            } else {
                let week = info.weeks.first { $0.contains { $0.date == info.todayString } }
                    ?? info.weeks.first ?? []
                HStack(spacing: 6) {
                    ForEach(week) { day in
                        dayCell(day, today: day.date == info.todayString, size: 40)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func dayCell(_ day: DailyDay, today: Bool, size: CGFloat? = nil) -> some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                Circle()
                    .fill(day.signed == true ? accentPink : (today ? accentPink.opacity(0.15) : Color.secondary.opacity(0.10)))
                if today && day.signed != true {
                    Circle().strokeBorder(accentPink, lineWidth: 1.5)
                }
                if day.signed == true {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                } else {
                    Text(day.date)
                        .font(.system(size: 10).weight(today ? .bold : .regular))
                        .foregroundColor(day.signed == false && !today ? .secondary : .primary)
                }
            }
            if day.bonus {
                Image(systemName: "star.fill")
                    .font(.system(size: 6))
                    .foregroundColor(.yellow)
                    .offset(x: 2, y: -2)
            }
        }
        .frame(width: size, height: size)
        .frame(maxWidth: size == nil ? .infinity : nil)
        .aspectRatio(1, contentMode: .fit)
    }

    private func load() async {
        guard account.isLoggedIn, let uid = AccountStore.currentUserId else { return }
        loading = true
        defer { loading = false }
        info = try? await JMClient.shared.dailyInfo(userId: uid)
    }

    private func checkIn() async {
        guard let uid = AccountStore.currentUserId else { return }
        checking = true
        defer { checking = false }
        do {
            let reward = try await JMClient.shared.dailyCheck(userId: uid, dailyId: info?.dailyId ?? 0)
            account.applyCheckinReward(reward)
            info = try? await JMClient.shared.dailyInfo(userId: uid)
            notice = info?.todaySigned == true ? "签到成功\(reward.isEmpty ? "" : "：\(reward)")" : "已提交，请稍后刷新看看"
        } catch {
            notice = "签到失败：\(error.localizedDescription)"
        }
    }
}


// MARK: - author works page

struct AuthorWorksView: View {
    let author: String
    @EnvironmentObject var blockStore: BlockTagStore
    @State private var items: [Comic] = []
    @State private var page = 0
    @State private var fetched = 0
    @State private var total = 0
    @State private var loading = false
    @State private var done = false

    var body: some View {
        DockScroll {
            if !items.isEmpty {
                ComicGrid(items: items, applyBlockFilter: true,
                          onLastAppear: { Task { await loadMore() } },
                          directDetailLinks: true)
                    .padding(.top, 6)
            }
            if loading {
                ProgressView().padding()
            } else if done && items.isEmpty {
                Text("没找到这位作者的作品").foregroundColor(.secondary).padding(.top, 40)
            }
        }
        .tabMinimizeOnScroll()
        .navigationTitle(author)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ColumnButton() } }
        .withDestinations()
        .task { if page == 0 { await loadMore() } }
    }

    private func loadMore() async {
        guard !loading, !done else { return }
        loading = true
        defer { loading = false }
        // Keep paging until this call turns up at least one credited work (or
        // the results run out). The old code stopped after a single page, so
        // when that page's broad matches were all filtered out the view was
        // left blank with no grid to trigger another load. mainTag 2 asks the
        // API for author matches specifically instead of searching everything.
        var added = 0
        var hops = 0
        while !done && added == 0 && hops < 10 {
            hops += 1
            let next = page + 1
            guard let r = try? await JMClient.shared.search(query: author, page: next, mainTag: 2)
            else { done = true; break }
            total = r.total
            page = next
            fetched += r.items.count
            // search can still stray; keep only works actually credited to this author
            let credited = r.items.filter { $0.author.contains(author) }
            // Gate before publishing (see BlockTagStore.gatedVisible);
            // a page that gates to nothing simply doesn't raise
            // `added`, so the loop keeps paging as before.
            let gated = await blockStore.gatedVisible(credited)
            for c in gated where !items.contains(where: { $0.id == c.id }) {
                items.append(c)
                added += 1
            }
            if r.items.isEmpty || fetched >= total { done = true }
        }
    }
}


// MARK: - 观看历史（数据来自 LibraryStore.progress：阅读器一直在记录的续读进度）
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
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain).allowsHitTesting(!selecting)
                Spacer()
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

struct ChapterDirectory:View {
    @EnvironmentObject private var history:LibraryStore
    let chapters:[ChapterRef]
    let current:String?
    var selected:Set<String>? = nil
    var picks:Binding<Set<String>>? = nil
    var blocked:Set<String> = []
    private var dragIDs:[String] {
        guard picks != nil else { return [] }
        let visible = chapters.indices.filter { chapters.count <= 10 || opened.contains($0/10*10) }.map { chapters[$0].id }
        return descending ? Array(visible.reversed()):visible
    }
    let choose:(ChapterRef)->Void
    @ObservedObject private var library = OfflineLibrary.shared
    @State private var opened = Set<Int>()
    @State private var descending = false
    @State private var number = ""
    private var jumpIndex:Int { max(0,Int(number) ?? 0) - 1 }
    private var starts:[Int] {
        let positions = ReaderLayout.chapterStarts(chapters.count)
        return descending ? Array(positions.reversed()) : positions
    }
    private func locate(_ index:Int, _ proxy:ScrollViewProxy) {
        guard chapters.indices.contains(index) else { return }
        opened.insert(index/10*10)
        let id = chapters[index].id
        DispatchQueue.main.async { proxy.scrollTo(id,anchor:.center) }
    }
    private func group(_ start:Int) -> some View {
        let end = min(start+10,chapters.count)
        let indices = Array(start..<end)
        return VStack(alignment:.leading,spacing:8) {
            if chapters.count > 10 {
                Button {
                    if !opened.insert(start).inserted { opened.remove(start) }
                } label: {
                    HStack {
                        Text("第 \(start+1)–\(end) 话").bold()
                        Text("已读 \(indices.filter { history.journal.read.contains(chapters[$0].id) }.count)/\(indices.count)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName:opened.contains(start) ? "chevron.up":"chevron.down")
                    }.frame(minHeight:44).contentShape(Rectangle())
                }
            }
            if let picks, opened.contains(start) {
                let keys = Set(indices.map { chapters[$0].id }).subtracting(blocked)
                Button(keys.isSubset(of:picks.wrappedValue) ? "取消本组":"选择本组") {
                    picks.wrappedValue = keys.isSubset(of:picks.wrappedValue) ? picks.wrappedValue.subtracting(keys):picks.wrappedValue.union(keys)
                }.disabled(keys.isEmpty)
            }
            if opened.contains(start) || chapters.count <= 10 {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:155))],alignment:.leading) {
                    ForEach(descending ? Array(indices.reversed()) : indices,id:\.self) { i in
                        cell(chapters[i]).disabled(blocked.contains(chapters[i].id)).sweepCell(chapters[i].id).accessibilityIdentifier("chapter-\(i)")
                    }
                }
            }
        }
    }
    private func cell(_ ch:ChapterRef) -> some View {
        let seen = history.journal.read.contains(ch.id)
        let marked = selected?.contains(ch.id) ?? (ch.id == current)
        return Button { choose(ch) } label: {
            HStack {
                if selected != nil { Image(systemName:marked ? "checkmark.circle.fill":"circle") }
                Text(ch.name).multilineTextAlignment(.leading)
                Spacer()
                if current == ch.id { Image(systemName:"book.fill") }
                if library.rows.contains(where:{$0.id == ch.id && $0.state == "完成"}) {
                    Image(systemName:"arrow.down.circle.fill").foregroundStyle(.green)
                }
            }.padding(.horizontal,10).frame(minHeight:46)
            .foregroundStyle((selected == nil ? seen : marked) ? accentPink : Color.primary)
            .background(marked ? accentPink.opacity(0.15) : Color.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
        }.buttonStyle(.plain)
        .contextMenu {
            if picks == nil { Button(seen ? "标为未读":"标为已读") {
                history.updateJournal { if seen { $0.read.remove(ch.id) } else { $0.read.insert(ch.id) } }
            } }
        }
    }
    var body:some View {
        ScrollViewReader { proxy in
            VStack {
                HStack {
                    Button(descending ? "倒序":"正序") { descending.toggle() }
                    if let i = chapters.firstIndex(where:{$0.id == current}) {
                        Button("定位当前") { locate(i,proxy) }
                    }
                    Spacer()
                    TextField("话数",text:$number).keyboardType(.numberPad).textFieldStyle(.roundedBorder).frame(width:66)
                    Button("跳转") { locate(jumpIndex,proxy) }
                        .disabled(!chapters.indices.contains(jumpIndex))
                }
                DockScroll {
                    VStack(spacing:6) {
                        if chapters.isEmpty { Text("单话作品，点击开始阅读").foregroundStyle(.secondary) }
                        ForEach(starts,id:\.self) { start in
                            group(start)
                            Divider()
                        }
                    }
                }.sweep(dragIDs,picks ?? .constant([]))
            }.padding(.horizontal)
            .onAppear { locate(chapters.firstIndex(where:{$0.id == current}) ?? 0,proxy) }
            .onChange(of:current) { id in locate(chapters.firstIndex(where:{$0.id == id}) ?? 0,proxy) }
        }
    }
}

private struct RecentStrip:View {
    @EnvironmentObject var library:LibraryStore
    @State private var route:ReaderRoute?
    @State private var detail = ""
    var body:some View {
        let recent = library.visibleHistory.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(10)
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(alignment:.top,spacing:12) {
                ForEach(Array(recent),id:\.key) { item in
                    let pos = item.value
                    Button {
                        route = ReaderRoute(albumId:item.key,albumName:pos.albumName ?? item.key,chapters:[],startChapterId:pos.chapterId,startPage:pos.page)
                    } label: {
                        VStack(alignment:.leading,spacing:5) {
                            RemoteImage(path:ImagePipe.coverPath(albumId:item.key),targetWidth:320)
                                .frame(width:114,height:152).clipped().cornerRadius(9)
                            Text(pos.albumName ?? item.key).font(.subheadline.bold()).lineLimit(1)
                            Text("\(pos.chapterName) · \(pos.page+1)页").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(width:114,alignment:.leading)
                    }.buttonStyle(.plain).contextMenu { Button("作品详情") { detail = item.key } }
                }
            }.padding(.horizontal,16)
        }.padding(.bottom,14)
        .fullScreenCover(item:$route) { ReaderView(route:$0) }
        .navigationDestination(isPresented:Binding(get:{ !detail.isEmpty },set:{ if !$0 { detail = "" } })) { DetailView(albumId:detail) }
    }
}

private struct PromoGrid:View {
    let title:String
    let section:String
    let initial:[Comic]
    @EnvironmentObject var blocks:BlockTagStore
    @State private var items = [Comic]()
    @State private var page = 1
    @State private var ended = false
    @State private var busy = false
    @State private var failure = false
    var body:some View {
        DockScroll {
            ComicGrid(items:items,applyBlockFilter:true,onLastAppear:{ Task { await next() } },directDetailLinks:true)
            if busy { ProgressView() }
            else if !ended { Button(failure ? "加载失败，重试":"加载更多") { Task { await next() } }.padding() }
        }.navigationTitle(title).toolbar { ColumnButton() }
        .task { if page == 1 { items = initial; await next() } }
    }
    private func next() async {
        guard !busy,!ended else { return }
        busy = true
        defer { busy = false }
        do {
            let rows = try await JMClient.shared.plusRows("promote_list",page:page,id:section)
            var ids = Set(items.map(\.id))
            let additions = rows.filter { !$0.id.isEmpty && ids.insert($0.id).inserted }.map { Comic(id:$0.id,name:$0.title,author:$0.body) }
            items += await blocks.gatedVisible(additions)
            ended = rows.isEmpty || (page > 1 && additions.isEmpty)
            page += 1
            failure = false
        } catch { failure = true }
    }
}

private struct Exposure:ViewModifier {
    let id:String
    let show:((String)->Void)?
    @ViewBuilder func body(content:Content)->some View {
        if let show {
            if #available(iOS 18.0,*) {
                content.onScrollVisibilityChange(threshold:0.1) { if $0 { show(id) } }
            } else { content.onAppear { show(id) } }
        } else { content }
    }
}
