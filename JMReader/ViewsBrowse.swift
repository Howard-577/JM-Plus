import SwiftUI
import UIKit

var accentPink:Color { .blue }
let accentBlue = Color(red: 0.0, green: 0.569, blue: 1.0)

// MARK: - shared bits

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
                ComicGrid(items:shown,columnsOverride:3,rail:102)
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
    @State private var destination:JMCategory?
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
                    ReaderList(ids:cats.map(\.id),reload:{ await load() }) { i in
                        let cat=cats[i]
                        Button { destination=cat } label:{
                            HStack {
                                Text(cat.name).font(.headline)
                                Spacer()
                                Text("\(cat.totalAlbums) 本").font(.caption).foregroundColor(.secondary)
                            }
                            .frame(minHeight:44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }.navigationDestination(isPresented:Binding(get:{ destination != nil },set:{ if !$0 { destination=nil } })) {
                        if let destination { CategoryListView(category:destination) }
                    }.tabMinimizeOnScroll()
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
struct RecentStrip:View {
    @EnvironmentObject var library:LibraryStore
    @State private var route:ReaderRoute?
    @State private var detail = ""
    var body:some View {
        let recent = library.visibleHistory.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(10)
        ReaderCollection(items:Array(recent),key:{ $0.key },extra:58,horizontal:114) { item in
                    let pos = item.value
                    Button {
                        route = ReaderRoute(albumId:item.key,albumName:pos.albumName ?? item.key,chapters:[],startChapterId:pos.chapterId,startPage:pos.page)
                    } label: {
                        VStack(alignment:.leading,spacing:5) {
                            RemoteImage(path:ImagePipe.coverPath(albumId:item.key),targetWidth:320)
                                .frame(width:114,height:152).clipped().cornerRadius(9)
                            Text(pos.albumName ?? item.key).font(.subheadline.bold()).lineLimit(1)
                            Text("\(pos.chapterName) · \(pos.page+1)页").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(width:114,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).contextMenu { Button("作品详情") { detail = item.key } }
        }.padding(.horizontal,16).padding(.bottom,14)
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

