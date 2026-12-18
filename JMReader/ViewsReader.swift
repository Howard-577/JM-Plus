import SwiftUI

struct ReaderRoute: Hashable, Identifiable {
    var albumId: String
    var albumName: String
    var chapters: [ChapterRef]
    var startChapterId: String
    var startPage: Int
    var offline = false
    var id: String { albumId + "|" + startChapterId + "|" + String(startPage) }
}

private struct PagePositions:PreferenceKey {
    static let defaultValue:[Int:CGFloat] = [:]
    static func reduce(value:inout [Int:CGFloat],nextValue:()->[Int:CGFloat]) {
        value.merge(nextValue(),uniquingKeysWith:{ _,new in new })
    }
}

struct ReaderView: View {
    let route: ReaderRoute
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var readingStats: ReadingStatsStore
    @Environment(\.dismiss) private var dismiss

    @State private var chapterId: String = ""
    @State private var chapterName: String = ""
    @State private var pages: [String] = []
    @State private var seriesFromAPI: [ChapterRef] = []
    @State private var currentPage: Int = 0
    @State private var showChrome = true
    @State private var loading = true
    @State private var loadFailed = false
    @State private var jumpTarget: Int?
    @State private var sliderValue: Double = 0
    /// Slider interaction state: swipeAnywhereBack is a simultaneous
    /// gesture, so a long rightward slider drag also reads as a back
    /// swipe and pops the reader. While the slider is being dragged —
    /// and for a beat after it ends, to cover callback ordering — the
    /// back gesture is suppressed.
    @State private var sliderEditing = false
    @State private var sliderEditEndedAt = Date.distantPast
    @State private var didInit = false
    @State private var displayIndex: Int = 0
    /// Scroll mode pull-to-next-chapter transition: the live overscroll
    /// distance driving the next chapter's preview strip, the cover /
    /// reveal flags for the release transition, the chapter being
    /// transitioned to, its preloaded first-page preview, and the
    /// instant scroll-reset counter.
    @State private var pullOver: CGFloat = 0
    @State private var coverFull = false
    @State private var coverHidden = false
    @State private var transitioning = false
    @State private var transitionTargetId: String?
    @State private var nextPreview: UIImage?
    @State private var resetNonce = 0
    /// Chapters fetched ahead of time (the next-chapter preload fills this),
    /// so stepping to the next chapter doesn't wait on the network.
    @State private var chapterCache: [String: ChapterData] = [:]
    @State private var preloadTask: Task<Void, Never>?
    @AppStorage("plus.mode") private var readerMode = "auto"
    @AppStorage("plus.double") private var spread = false
    @AppStorage("plus.width") private var pageWidth = 100.0
    @AppStorage("plus.gap") private var gap = 0.0
    @AppStorage("plus.cover") private var cover = true
    @AppStorage("plus.offset") private var offset = false
    @AppStorage("plus.hide") private var hide = true
    @AppStorage("plus.next") private var nextPages = 6
    @AppStorage("plus.ahead") private var ahead = 3
    @AppStorage("plus.pull") private var pull = true
    @AppStorage("plus.bg") private var bg = 0
    @State private var size = CGSize.zero
    @State private var notice = false
    @State private var wide = Set<Int>()
    @State private var preferences = false
    @State private var restoring = false
    private var readingWidth:CGFloat { max(1,size.width - ((comments || details) && sidePanel ? 420 : 0)) }
    private var landscape: Bool { size.width > size.height }
    private var pairs: [[Int]] {
        ReaderLayout.groups(count:pages.count,double:spread && landscape && readingWidth >= 700,
                            cover:cover,offset:offset,wide:wide,rtl:readerRTL)
    }
    @AppStorage("reader.rtl") private var readerRTL = false

    private var paged: Bool { readerMode == "page" || (readerMode == "auto" && landscape) }

    private var chapters: [ChapterRef] {
        !route.chapters.isEmpty ? route.chapters : seriesFromAPI
    }
    private var chapterIndex: Int? { chapters.firstIndex { $0.id == chapterId } }

    @State private var comments = false
    @State private var directory = false
    @State private var details = false
    @State private var jump = false
    @State private var entered = ""
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var solid
    private var info:some View {
        NavigationStack {
            DetailView(onRead:{ target in
                details = false
                if target.startChapterId != chapterId {
                    Task { await openChapter(id:target.startChapterId,page:target.startPage) }
                }
            },albumId:route.albumId)
            .withDestinations()
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { details = false } } }
        }
    }
    private var sidePanel:Bool { size.width > size.height && size.width >= 960 }
    private var discussion:some View {
        NavigationStack {
            CommentsView(albumId:route.albumId)
                .toolbar { Button("关闭") { comments = false } }
        }
    }
    var body: some View {
        ZStack {
            [Color.black,Color(white:0.16),Color(red:0.96,green:0.93,blue:0.85)][bg].ignoresSafeArea()
            HStack(spacing:0) {
                ZStack {
                    content
                    if showChrome { chromeOverlay }
                }.animation(reduce ? nil : .easeOut(duration:0.19),value:showChrome)
                .frame(maxWidth:.infinity)
                if comments && sidePanel {
                    discussion.frame(width:420)
                } else if details && sidePanel {
                    info.frame(width:420)
                }
            }
            if pullOver > 0 || coverFull { pullOverlay }
            if loading { ProgressView().tint(.white) }
            if loadFailed {
                Button("章节加载失败，重试") {
                    Task { await openChapter(id:chapterId.isEmpty ? route.startChapterId : chapterId,page:currentPage) }
                }.buttonStyle(.borderedProminent)
            }
        }
        .background(GeometryReader { g in
            Color.clear.onAppear { size = g.size }.onChange(of:g.size) { newSize in
                let anchor = currentPage
                restoring = true
                size = newSize
                DispatchQueue.main.async {
                    displayIndex = displayIndex(forLogical:anchor)
                    jumpTarget = anchor
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { restoring = false }
                }
            }
        })
        .sheet(isPresented:Binding(get:{ comments && !sidePanel },set:{ if !$0 && !sidePanel { comments = false } })) {
            discussion.presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
        }
        .sheet(isPresented:Binding(get:{ details && !sidePanel },set:{ if !$0 && !sidePanel { details = false } })) {
            info.presentationDetents([.large])
        }
        .alert("跳转至第 1–\(pages.count) 页",isPresented:$jump) {
            TextField("页码",text:$entered).keyboardType(.numberPad)
            Button("跳转") {
                guard let n = Int(entered), n > 0, n <= pages.count else { return }
                currentPage = n-1
                sliderValue = Double(n-1)
                jumpTarget = n-1
                saveProgress()
            }.disabled((Int(entered) ?? 0) <= 0 || (Int(entered) ?? 0) > pages.count)
            Button("取消",role:.cancel) {}
        }
        .sheet(isPresented:$directory) {
            NavigationStack {
                ChapterDirectory(chapters:chapters,current:chapterId) { ch in
                    directory = false
                    if ch.id != chapterId { Task { await openChapter(id:ch.id,page:0) } }
                }.navigationTitle("目录").toolbar { Button("关闭") { directory = false } }
            }
        }
        .sheet(isPresented:$preferences) { NavigationStack { ReaderPreferences().toolbar {
            Button("完成") { preferences = false }
        } } }
        .task(id:showChrome && hide && !preferences && !sliderEditing && !jump && !directory && !comments && !details) {
            guard showChrome && hide && !preferences && !sliderEditing && !jump && !directory && !comments && !details else { return }
            try? await Task.sleep(nanoseconds:3_000_000_000)
            if !Task.isCancelled { showChrome = false }
        }
        .onChange(of:details) { _ in jumpTarget = currentPage }
        .onChange(of:comments) { _ in
            jumpTarget = currentPage
        }
        .onChange(of:pairs) { groups in
            displayIndex = groups.firstIndex { $0.contains(currentPage) } ?? 0
        }
        .toolbar(.hidden, for: .navigationBar)
        .restoreSwipeBack()
        .swipeAnywhereBack(enabled: !sliderEditing && !paged) {
            if details || comments { return }
            if Date().timeIntervalSince(sliderEditEndedAt) > 0.35 { dismiss() }
        }
        .onChange(of: readerRTL) { _ in
            if paged { displayIndex = displayIndex(forLogical: currentPage) }
        }
        .onChange(of: readerMode) { _ in
            jumpTarget = currentPage
        }
        .onChange(of: currentPage) { newPage in
            // Reading stats: count pages as they are actually reached, in
            // both scroll and paged modes (both funnel through currentPage).
            readingStats.recordPage(episodeId: chapterId, pageIndex: newPage, chapterPages: pages.count)
        }
        .onChange(of: chapterId) { _ in pullOver = 0 }
        .onReceive(NotificationCenter.default.publisher(for:.plusFallback)) { _ in
            notice = true
        }
        .overlay(alignment:.top) {
            if notice {
                Text("指定线路暂不可用，已使用备用线路").padding().background(.regularMaterial,in:Capsule())
                    .task { try? await Task.sleep(nanoseconds:2_500_000_000); notice = false }
            }
        }
        .task(id: chapterId) { await loadNextPreview() }
                        .task {
            if !didInit {
                didInit = true
                await openChapter(id: route.startChapterId, page: route.startPage)
            }
        }
        .task {
            // Reading-time statistics: accrue 10 s at a time while the
            // reader is on screen; the task dies with the view.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if Task.isCancelled { break }
                readingStats.addSeconds(10)
            }
        }
        .onDisappear {
            preloadTask?.cancel()
            // Final progress save (per-page saves are silent now), then one
            // refresh signal so the detail view's resume label is current.
            saveProgress()
            library.noteProgressChanged()
            // Stats were recorded silently while reading; publish them now
            // that the reader is gone (publishing mid-push popped it back).
            readingStats.flushPublishes()
        }
    }

    private var content: some View {
        ScrollViewReader { proxy in
            Group {
                if paged {
                    pagedContent
                } else {
                    scrollContent
                }
            }
            .onChange(of: jumpTarget) { target in
                if let target {
                    if paged {
                        displayIndex = displayIndex(forLogical: target)
                    } else {
                        withAnimation { proxy.scrollTo(target, anchor: .top) }
                    }
                    jumpTarget = nil
                }
            }
            .onChange(of: resetNonce) { _ in
                // Chapter switches land on the first page instantly; the
                // animated jumpTarget path stays for slider scrubs.
                proxy.scrollTo(0, anchor: .top)
            }
        }
    }

    private var scrollContent: some View {
        ScrollView {
            LazyVStack(spacing: gap) {
                ForEach(Array(pages.enumerated()), id: \.offset) { idx, file in
                    pageImage(idx)
                        .frame(width:max(1,readingWidth * pageWidth / 100))
                        .id(idx)
                        .background(GeometryReader { geo in
                            Color.clear.preference(key:PagePositions.self,
                                value:[idx:geo.frame(in:.named("readerScroll")).minY])
                        })
                }
                if loadFailed {
                    Text("这一话加载失败，下拉或重进试试").foregroundColor(.gray)
                        .padding(.vertical, 60)
                } else if !pages.isEmpty {
                    Button("查看作品评论") { details = false; comments = true }.buttonStyle(.bordered)
                    Text("— 本话完 —")
                        .foregroundColor(.gray).font(.footnote)
                        .padding(.vertical, 34)
                }
            }
            .background {
                ScrollViewTracker(onDragging: { dragging in
                    handleDragState(dragging)
                }) { off, total, vp in
                    handleScrollOffset(off, total: total, viewport: vp)
                }
            }
        }
        .coordinateSpace(name:"readerScroll")
        .onPreferenceChange(PagePositions.self) { positions in
            guard !restoring, !sliderEditing, !loading, !paged, !positions.isEmpty else { return }
            let anchor = size.height * 0.35
            guard let idx = positions.filter({ $0.value <= anchor }).keys.max() ?? positions.keys.min(),
                  pages.indices.contains(idx), idx != currentPage else { return }
            currentPage = idx
            sliderValue = Double(idx)
            saveProgress()
            prefetch(after:idx)
        }
    }

    // MARK: - paged (horizontal) mode

    private func displayIndex(forLogical page: Int) -> Int {
        pairs.firstIndex { $0.contains(page) } ?? 0
    }
    private func pageImage(_ index:Int) -> some View {
        ReaderPageView(chapterId:chapterId,file:pages[index], offline:route.offline) {
            wide.insert(index)
        } tap: { side in
            if paged && side != 0 { stepPage(displayDelta:side) }
            else { showChrome.toggle() }
        }
    }
    private var pagedContent: some View {
        let groups = pairs
        return TabView(selection:$displayIndex) {
            ForEach(groups.indices,id:\.self) { i in
                HStack(spacing:gap) {
                    ForEach(groups[i],id:\.self) { page in
                        pageImage(page).frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }
                .frame(width:max(1,readingWidth * pageWidth / 100))
                .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode:.never))
        .onChange(of:displayIndex) { i in
            guard !restoring, groups.indices.contains(i), !groups[i].contains(currentPage),
                  let page = groups[i].min() else { return }
            currentPage = page
            sliderValue = Double(page)
            saveProgress()
            prefetch(after:page)
        }
    }
    private func tapZone(action: @escaping () -> Void) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onTapGesture { action() }
    }

    private func stepPage(displayDelta: Int) {
        let next = displayIndex + displayDelta
        guard pairs.indices.contains(next) else { return }
        withAnimation { displayIndex = next }
    }

    private func toggleDetails() {
        saveProgress()
        comments = false
        details.toggle()
    }
    private var chromeOverlay: some View {
        VStack {
            HStack(spacing:0) {
                Button { dismiss() } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }
                    .accessibilityLabel("返回")
                Button { toggleDetails() } label: {
                    Text(chapterName.isEmpty ? route.albumName : chapterName).font(.subheadline.weight(.medium)).lineLimit(1)
                }
                Spacer(minLength:0)
                Button { toggleDetails() } label: { Image(systemName:"info.circle").frame(width:44,height:44) }
                    .accessibilityLabel("作品详情")
                Button { directory = true } label: { Image(systemName:"list.bullet").frame(width:44,height:44) }
                    .accessibilityLabel("目录")
                Button { details = false; comments.toggle() } label: { Image(systemName:"text.bubble").frame(width:44,height:44) }
                    .accessibilityLabel("作品评论")
                Button { preferences = true } label: { Image(systemName:"gearshape").frame(width:44,height:44) }
                    .accessibilityLabel("阅读设置")
            }
            .padding(.horizontal,6).padding(.vertical,3)
            .background(Color(uiColor:.systemBackground).opacity(solid ? 1 : 0.84),in:Capsule())
            .glassSurface(Capsule()).padding(.horizontal,10)
            Spacer()
            HStack(spacing:8) {
                Button("上一话") { stepChapter(-1) }
                    .disabled(chapterIndex == nil || chapterIndex == 0)
                if !pages.isEmpty {
                    Button { entered = ""; jump = true } label: {
                        Text("\(Int(sliderValue)+1) / \(pages.count)").monospacedDigit().fixedSize().frame(minHeight:44)
                    }
                    Slider(value: $sliderValue, in: 0...Double(max(pages.count - 1, 1)), step: 1) { editing in
                        sliderEditing = editing
                        if !editing {
                            sliderEditEndedAt = Date()
                            let target = min(pages.count - 1, Int(sliderValue))
                            currentPage = max(0,target)
                            saveProgress()
                            jumpTarget = currentPage
                        }
                    }
                    .tint(accentPink)
                }
                Button("下一话") { stepChapter(1) }
                    .disabled(chapterIndex == nil || chapterIndex == chapters.count - 1)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal,16).padding(.vertical,3)
            .background(Color(uiColor:.systemBackground).opacity(solid ? 1 : 0.84),in:Capsule())
            .glassSurface(RoundedRectangle(cornerRadius: 30))
            .padding(.horizontal, 10).padding(.bottom, 8)
        }
        .buttonStyle(.plain).foregroundStyle(.primary)
        .transition(.opacity)
    }

    // MARK: - actions

    private func openChapter(id: String, page: Int) async {
        if let cached = chapterCache[id] {
            applyChapter(cached, id: id, page: page)
            return
        }
        loading = true
        loadFailed = false
        do {
            let ch: ChapterData
            if route.offline {
                guard let saved = OfflineLibrary.shared.chapter(id) else { throw JMError.badResponse }
                ch = saved
            } else { ch = try await JMClient.shared.chapter(id:id) }
            chapterCache[id] = ch
            applyChapter(ch, id: id, page: page)
        } catch {
            loading = false
            loadFailed = true
        }
    }

    private func applyChapter(_ ch: ChapterData, id: String, page: Int) {
        chapterId = id
        chapterName = ch.name
        wide.removeAll()
        pages = ch.images
        if !ch.series.isEmpty { seriesFromAPI = ch.series }
        currentPage = 0
        sliderValue = 0
        displayIndex = displayIndex(forLogical: 0)
        loading = false
        loadFailed = false
        readingStats.recordChapter(albumId: route.albumId, episodeId: id)
        readingStats.recordPage(episodeId: id, pageIndex: page, chapterPages: ch.images.count)
        if page > 0 && page < ch.images.count {
            // give layout a beat, then jump
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                guard chapterId == id else { return }
                currentPage = page
                sliderValue = Double(page)
                jumpTarget = page
            }
        }
        if !ch.images.isEmpty { prefetch(after: max(0,min(page,ch.images.count-1))) }
        preloadNextChapter()
    }

    /// Fetch the next chapter's data and warm the image cache for its first
    /// pages while the user reads the current one, so "下一话" opens
    /// instantly. Only the first pages, loaded one at a time: warming the
    /// whole chapter at once flooded the network and the image cache and
    /// made the current chapter stutter (v2.18 build 40; throttled in 41).
    private func preloadNextChapter() {
        guard !route.offline, nextPages > 0, !LineManager.shared.constrained, let idx = chapterIndex else { return }
        let nextIdx = idx + 1
        guard chapters.indices.contains(nextIdx) else { return }
        let nextId = chapters[nextIdx].id
        guard chapterCache[nextId] == nil else { return }
        preloadTask?.cancel()
        preloadTask = Task {
            guard let ch = try? await JMClient.shared.chapter(id: nextId) else { return }
            chapterCache[nextId] = ch
            for file in ch.images.prefix(nextPages) {
                if Task.isCancelled { return }
                let stem = (file as NSString).deletingPathExtension
                _ = await ImagePipe.shared.load(path: ImagePipe.pagePath(chapterId: nextId, file: file),
                                                scrambleNum: ImagePipe.splitNum(chapterId: nextId, stem: stem),priority:2)
            }
        }
    }

    private func stepChapter(_ delta: Int) {
        guard let idx = chapterIndex else { return }
        let next = idx + delta
        guard chapters.indices.contains(next) else { return }
        let target = chapters[next]
        Task {
            await openChapter(id: target.id, page: 0)
            resetNonce += 1
        }
    }

    private var hasNextChapter: Bool {
        guard let idx = chapterIndex else { return false }
        return idx < chapters.count - 1
    }

    private var nextChapterRef: ChapterRef? {
        guard let idx = chapterIndex, chapters.indices.contains(idx + 1) else { return nil }
        return chapters[idx + 1]
    }

    /// The pull-transition overlay: the next chapter's first page rises
    /// from the bottom edge in step with the overscroll pull; on a
    /// committed release it expands to cover the screen, the chapter
    /// swaps underneath, and the cover crossfades away — the overlay's
    /// page and the new chapter's first page are the same image in the
    /// same layout, so the reveal is seamless.
    private var pullOverlay: some View {
        GeometryReader { geo in
            let h = coverFull ? geo.size.height : min(pullOver, 340)
            ZStack(alignment: .top) {
                Color.black
                if let nextPreview {
                    Image(uiImage: nextPreview)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: geo.size.width, alignment: .top)
                }
                if let next = nextChapterRef, h > 60 || coverFull {
                    Text("下一话 · \(next.name)")
                        .font(.footnote).foregroundColor(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .glassSurface(RoundedRectangle(cornerRadius: 10))
                        .padding(.top, coverFull ? 54 : 10)
                }
                if coverFull, let target = transitionTargetId, chapterId != target {
                    ProgressView().tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: geo.size.width, height: h)
            .clipped()
            .opacity(coverHidden ? 0 : 1)
            .offset(y: geo.size.height - h)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    /// Loads the next chapter's first page as the pull preview. Waits
    /// for the next-chapter preload to land the chapter data in
    /// chapterCache instead of fetching it a second time; the image
    /// itself comes through ImagePipe, which the preload also warms.
    private func loadNextPreview() async {
        nextPreview = nil
        guard !route.offline, let next = nextChapterRef else { return }
        var data = chapterCache[next.id]
        for _ in 0..<40 where data == nil {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            data = chapterCache[next.id]
        }
        guard let data, let file = data.images.first else { return }
        let stem = (file as NSString).deletingPathExtension
        nextPreview = await ImagePipe.shared.load(
            path: ImagePipe.pagePath(chapterId: next.id, file: file),
            scrambleNum: ImagePipe.splitNum(chapterId: next.id, stem: stem))
    }

    /// Scroll mode: publish the live overscroll distance so the pull
    /// overlay follows the finger. Quantized — the tracker reports
    /// every offset tick, and only visible changes should re-render.
    /// Short chapters (content barely taller than the viewport) are
    /// excluded so a pull can't start on a chapter that doesn't scroll.
    private func handleScrollOffset(_ off: CGFloat, total: CGFloat, viewport: CGFloat) {
        guard !transitioning else { return }
        guard pull, !paged, !pages.isEmpty, viewport > 0, total > viewport + 50, hasNextChapter else {
            if pullOver != 0 { pullOver = 0 }
            return
        }
        let over = off - (total - viewport)
        let v = over > 0 ? over : 0
        if abs(v - pullOver) >= 2 || (v == 0) != (pullOver == 0) { pullOver = v }
    }

    /// On release past the pull threshold, run the cover transition:
    /// the preview expands to full screen, the chapter swaps underneath
    /// (invisible), then the cover crossfades away onto the new
    /// chapter's first page. Below the threshold nothing happens — the
    /// rubber band pulls the preview back down on its own.
    private func handleDragState(_ dragging: Bool) {
        guard !dragging, !paged, !transitioning, pullOver >= 70,
              let target = nextChapterRef else { return }
        transitioning = true
        transitionTargetId = target.id
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.22)) { coverFull = true }
        Task {
            try? await Task.sleep(nanoseconds: 230_000_000)
            await openChapter(id: target.id, page: 0)
            resetNonce += 1
            withAnimation(.easeInOut(duration: 0.25)) { coverHidden = true }
            try? await Task.sleep(nanoseconds: 260_000_000)
            coverFull = false
            coverHidden = false
            transitionTargetId = nil
            transitioning = false
            pullOver = 0
        }
    }

    private func saveProgress() {
        guard !chapterId.isEmpty else { return }
        library.saveProgress(albumId: route.albumId, chapterId: chapterId,
                             chapterName: chapterName, page: currentPage,
                             albumName: route.albumName)
    }

    private func prefetch(after idx: Int) {
        guard !route.offline, ahead > 0 else { return }
        for j in (idx + 1)..<(idx + 1 + ahead) {
            guard pages.indices.contains(j) else { return }
            let file = pages[j]
            let stem = (file as NSString).deletingPathExtension
            ImagePipe.shared.preload(path: ImagePipe.pagePath(chapterId: chapterId, file: file),
                                     scrambleNum: ImagePipe.splitNum(chapterId: chapterId, stem: stem))
        }
    }
}

private struct ReaderPageView: View {
    let chapterId:String
    let file:String
    let offline:Bool
    let onWide:()->Void
    let tap:(Int)->Void
    @State private var image:UIImage?
    @State private var failed = false
    @State private var ratio:CGFloat = 0.72
    @State private var retry = 0
    @State private var zoom:CGFloat = 1
    @State private var origin = CGSize.zero
    @GestureState private var pinch:CGFloat = 1
    @GestureState private var pan = CGSize.zero
    @AppStorage("plus.zoom") private var allowZoom = true

    private var key:String { "\(chapterId)/\(file)/\(retry)/\(offline)" }
    var body: some View {
        Group {
            if let image {
                Image(uiImage:image).resizable().scaledToFit()
                    .scaleEffect(max(1,min(5,zoom*pinch)))
                    .offset(x:origin.width+pan.width,y:origin.height+pan.height)
                    .overlay(GeometryReader { geo in
                        Color.clear.contentShape(Rectangle())
                            .gesture(SpatialTapGesture(count:2).exclusively(before:SpatialTapGesture()).onEnded { event in
                                switch event {
                                case .first:
                                    if allowZoom { zoom = zoom == 1 ? 2 : 1; origin = .zero }
                                case .second(let value):
                                    let x = value.location.x / max(geo.size.width,1)
                                    tap(x < 0.28 ? -1 : x > 0.72 ? 1 : 0)
                                }
                            })
                    })
                    .simultaneousGesture(MagnificationGesture().updating($pinch) { v,s,_ in s = v }
                        .onEnded { zoom = min(5,max(1,zoom * $0)); if zoom == 1 { origin = .zero } })
                    .gesture(DragGesture().updating($pan) { v,s,_ in s = v.translation }
                        .onEnded { v in
                            origin.width += v.translation.width
                            origin.height += v.translation.height
                        },including:zoom > 1 ? .all : .subviews)
                    .clipped()
            } else if failed {
                Button("图片加载失败，点此重试") { retry += 1 }.padding(40)
            } else {
                Color.gray.opacity(0.1).aspectRatio(ratio,contentMode:.fit).overlay(ProgressView())
            }
        }
        .onDisappear { image = nil }
        .task(id:key) {
            zoom = 1
            origin = .zero
            image = nil
            failed = false
            let stem = (file as NSString).deletingPathExtension
            let result = await ReaderPageProvider.image(chapter:chapterId,file:file,stem:stem,offline:offline)
            guard !Task.isCancelled else { return }
            if let result { ratio = result.size.width / max(1,result.size.height) }
            image = result
            failed = result == nil
            if let result, result.size.width > result.size.height { onWide() }
        }
    }
}
