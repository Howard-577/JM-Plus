// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import UIKit

enum HistoryCapacity {
    static func rows(height:CGFloat,count:Int)->Int {
        let full=max(1,Int(height/LayoutMetrics.textRow))
        if full>=count { return count }
        return max(1,Int((height-LayoutMetrics.button)/LayoutMetrics.textRow))
    }
}
private struct HistoryStart:PreferenceKey {
    static var defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value=max(value,nextValue()) }
}

struct SearchView: View {
    @Environment(\.dockSpace) private var dock
    @State private var historyTop:CGFloat=0
    @State private var expanded=false
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var history: SearchHistory
    @EnvironmentObject var blockStore: BlockTagStore
    @State private var tags=UserDefaults.standard.stringArray(forKey:"jm.hotTags") ?? []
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
    @State private var submittedScope = 0
    @State private var focused=false

    var body: some View {
        NavigationStack(path:$path) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                        QueryField(text:$query,focused:$focused) { runSearch($0,manual:true) }
                            .frame(height:30)
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .glassSurface(Capsule())
                    Button("搜索") { runSearch(query,manual:true) }.fontWeight(.semibold)
                }
                .padding(.horizontal,CoverLayout.margin).padding(.vertical,CoverLayout.gutter)

                VStack(spacing: CoverLayout.gutter) {
                    chipRow(label: "类型",
                            options: [(0, "全部"), (1, "作品"), (2, "作者"), (3, "标签"), (4, "人物")],
                            selection: $searchMainTag)
                    chipRow(label: "排序",
                            options: [("mr", "最新"), ("mv", "最多观看"), ("tf", "最多爱心"), ("mp", "最多图片")],
                            selection: $searchOrder)
                }
                .padding(.horizontal,CoverLayout.margin).padding(.vertical,CoverLayout.gutter)

                if !searched && items.isEmpty {
                    GeometryReader { proxy in
                    DockScroll {
                        VStack(alignment: .leading, spacing: 0) {
                            hotTopics
                            historyView(height:proxy.size.height-dock-historyTop)
                            if !doujinItems.isEmpty {
                                HStack {
                                    Text("同人推荐").font(.headline)
                                    Spacer()
                                    Button {
                                        Task { await loadDoujin(reroll: true) }
                                    } label: {
                                        if doujinLoading {
                                            ProgressView()
                                        } else {
                                            Text("换一批").font(.subheadline).foregroundColor(appAccent)
                                        }
                                    }
                                    .disabled(doujinLoading)
                                }
                                .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 6)
                                ComicGrid(items: doujinItems, applyBlockFilter: true, openDetail:openDetail)
                            }
                        }
                        .padding(.bottom, 20)
                        .coordinateSpace(name:"search-top")
                        .onPreferenceChange(HistoryStart.self) { historyTop=$0 }
                    }
                    .tabMinimizeOnScroll()
                    .refreshable { await loadDoujin(reroll: true) }
                    .task { await loadDoujin() }
                    }.ignoresSafeArea(.keyboard,edges:.bottom)
                    .onChange(of:history.items.isEmpty) { if $0 { expanded=false } }
                } else {
                    DockScroll {
                        if searched && !loading {
                            Text("共 \(total) 本").font(.caption).foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                        }
                        ComicGrid(items: items, applyBlockFilter: true,
                                  onLastAppear:{ Task { await loadMore() } }, openDetail:openDetail)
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
        .task {
            let defaults=UserDefaults.standard
            if tags.isEmpty || Date().timeIntervalSince1970-defaults.double(forKey:"jm.hotTime")>3600 {
                if let fresh=try? await JMClient.shared.hotTags(),!fresh.isEmpty {
                    tags=fresh
                    if !PrivateMode.enabled {
                        defaults.set(fresh,forKey:"jm.hotTags")
                        defaults.set(Date().timeIntervalSince1970,forKey:"jm.hotTime")
                    }
                }
            }
        }
        .onChange(of:query) { if $0.isEmpty { resetSearch() } }
        .confirmationDialog("清空搜索历史？",isPresented:$confirmClear) {
            Button("清空",role:.destructive) { history.clear() }
        }
        .onChange(of: searchOrder) { _ in if searched { runSearch(query) } }
        .onChange(of: searchMainTag) { scope in
            if searched && scope != submittedScope { runSearch(query) }
        }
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
    private func openDetail(_ id:String) {
        path.append(id)
    }

    private func activate() {
        path = NavigationPath()
        if let pending = appState.pendingSearch {
            appState.pendingSearch = nil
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

    private var topics:[String] {
        var seen=Set<String>()
        return (tags+["冒险","奇幻","科幻","日常","悬疑","喜剧"]).map {
            $0.trimmingCharacters(in:.whitespacesAndNewlines)
        }.filter { word in
            let key=word.applyingTransform(StringTransform(rawValue:"Traditional-Simplified"),reverse:false)?.lowercased() ?? word.lowercased()
            return !word.isEmpty && seen.insert(key).inserted && !blockStore.blockedTags.contains(where:{ word.localizedCaseInsensitiveContains($0) || key.localizedCaseInsensitiveContains($0) })
        }
    }
    @ViewBuilder private var hotTopics:some View {
        if !topics.isEmpty {
            VStack(alignment:.leading,spacing:8) {
                Text("热门主题").font(.subheadline).foregroundStyle(.secondary)
                TopicLayout {
                    ForEach(topics,id:\.self) { tag in
                        Button(tag) {
                            if focused && (query.hasSuffix(" +") || query.hasSuffix(" -") || query.hasSuffix(" ")) {
                                query+=tag
                            } else { runSearch(tag,manual:true) }
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule).lineLimit(1).fixedSize()
                    }
                }
            }.padding(LayoutMetrics.margin)
        }
    }

    private func historyView(height:CGFloat)->some View {
        let limit=HistoryCapacity.rows(height:height,count:history.items.count)
        let words=expanded ? history.items:Array(history.items.prefix(limit))
        return VStack(alignment: .leading, spacing: 0) {
            if !history.items.isEmpty {
                HStack {
                    Text("搜索历史").font(.subheadline).foregroundColor(.secondary)
                    Spacer()
                    Button("清空") { confirmClear = true }.font(.caption)
                }
                .padding(.bottom,6)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key:HistoryStart.self,value:proxy.frame(in:.named("search-top")).maxY)
                })
                ReaderCollection(items:words,key:{ $0 },columns:1,extra:LayoutMetrics.textRow,ratio:0) { word in
                    VStack(spacing:0) {
                    HStack {
                        Button { runSearch(word,manual:true) } label: {
                            HStack {
                                Image(systemName:"clock").foregroundStyle(.secondary)
                                Text(word).lineLimit(1)
                                Spacer()
                            }.frame(height:LayoutMetrics.textRow).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button { history.remove(word) } label: {
                            Image(systemName:"xmark").foregroundStyle(.secondary).frame(width:44,height:44)
                        }.accessibilityLabel("删除 \(word)")
                    }
                    }.overlay(alignment:.bottom) { Divider() }
                }
                if limit<history.items.count {
                    Button { expanded.toggle() } label:{
                        HStack(spacing:5) {
                            Text(expanded ? "收起":"查看全部")
                            Image(systemName:expanded ? "chevron.up":"chevron.down")
                        }.font(.subheadline).frame(maxWidth:.infinity,minHeight:LayoutMetrics.button)
                    }.accessibilityIdentifier("history-expand")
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
        if manual { history.learn(q) }
        history.add(q)
        query = q
        resetSearch()
        searched = true
        submitted = q
        submittedScope = searchMainTag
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
                    openDetail(id)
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
                                .background(selection.wrappedValue == opt.0 ? appAccent : Color.white.opacity(0.08))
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

