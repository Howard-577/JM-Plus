import SwiftUI

struct ReaderRoute: Hashable, Identifiable {
    var albumId: String
    var albumName: String
    var chapters: [ChapterRef]
    var startChapterId: String
    var startPage: Int
    var offline = false
    var mark:PageMark? = nil
    var single:Bool? = nil
    var id: String { albumId + "|" + startChapterId + "|" + String(startPage) }
}


final class ReadingCursor {
    var point:ReadingPoint?
    var loaded = Set<String>()
    var lastMotion = Date()
    var sample:((Double)->ReadingPoint?)?
}
struct Strip: UIViewRepresentable {
    let chapters:[ChapterData]
    let width:Double
    let gap:Double
    let offline:Bool
    let target:ReadingPoint?
    let token:Int
    let cursor:ReadingCursor
    let edge:[String]
    let retry:()->Void
    let tap:()->Void
    let moved:(ReadingPoint)->Void
    func makeUIView(context:Context)->Canvas { Canvas() }
    func updateUIView(_ view:Canvas,context:Context) { view.configure(self) }

    final class Canvas:UIScrollView,UIScrollViewDelegate {
        struct Row {
            var point:ReadingPoint
            var frame:CGRect
            var key:String { point.chapter+"/"+point.file }
        }
        var spec:Strip?
        var rows = [Row]()
        var ratios = [String:CGFloat]()
        private var hosts = [String:UIHostingController<ReaderPageView>]()
        var labels = [UIButton]()
        var oldSize = CGSize.zero
        var busy = false
        var pending:ReadingPoint?
        var lastKey = ""
        func configure(_ next:Strip) {
            delegate = self
            contentInsetAdjustmentBehavior = .never
            let changed = spec?.chapters.map(\.id) != next.chapters.map(\.id) || spec?.width != next.width || spec?.gap != next.gap || spec?.edge != next.edge
            let jump = spec?.token != next.token
            spec = next
            next.cursor.sample = { [weak self] in self?.point($0) }
            if jump { pending = next.target; lastKey = "" }
            if changed || jump { rebuild() }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            if oldSize != bounds.size { rebuild() }
            else { displayRows() }
        }
        func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
            guard let current = point(0.25),
                  let first = rows.first(where: { $0.point.chapter == current.chapter }) else { return false }
            pending = nil
            let y = max(0, min(first.frame.minY, contentSize.height - bounds.height))
            setContentOffset(CGPoint(x:0,y:y),animated:false)
            return false
        }
        func point(_ at:Double)->ReadingPoint? {
            let y = contentOffset.y + oldSize.height * at
            guard let row = rows.first(where:{ $0.frame.maxY >= y }) ?? rows.last else { return nil }
            var p = row.point
            p.fraction = min(1,max(0,(y-row.frame.minY)/row.frame.height))
            p.viewport = at
            return p
        }
        func rebuild() {
            guard !busy,let spec,bounds.width > 1,bounds.height > 1 else { return }
            busy = true
            let anchor = pending ?? point(0.25)
            oldSize = bounds.size
            let w = max(1,bounds.width * spec.width / 100)
            var y:CGFloat = 0
            rows.removeAll(keepingCapacity:true)
            labels.forEach { $0.removeFromSuperview() }
            labels.removeAll()
            func label(_ text:String) {
                let button = UIButton(type:.system)
                button.frame = CGRect(x:0,y:y,width:bounds.width,height:44)
                button.setTitle(text,for:.normal)
                button.backgroundColor = UIColor.secondarySystemBackground
                button.addAction(UIAction { [weak self] _ in self?.spec?.retry() },for:.touchUpInside)
                button.isUserInteractionEnabled = text.contains("重试")
                labels.append(button)
                addSubview(button)
                y += 44
            }
            label(spec.edge[0])
            for (i,ch) in spec.chapters.enumerated() {
                if i > 0 { label((ch.name.isEmpty ? ch.id : ch.name)+" · "+String(ch.images.count)+" 页") }
                for (j,file) in ch.images.enumerated() {
                    let h = w / max(0.001,ratios[ch.id+"/"+file] ?? 0.72)
                    let rect = CGRect(x:(bounds.width-w)/2,y:y,width:w,height:h)
                    rows.append(Row(point:ReadingPoint(chapter:ch.id,page:j,file:file,fraction:0),frame:rect))
                    y += h + spec.gap
                }
            }
            label(spec.edge[1])
            contentSize = CGSize(width:bounds.width,height:y)
            if let p = anchor,let row = rows.first(where:{$0.point.chapter == p.chapter && $0.point.page == p.page}) {
                contentOffset.y = p.offset(y:row.frame.minY,height:row.frame.height,screen:bounds.height,total:y)
                if ratios[row.key] != nil { pending = nil }
            }
            busy = false
            displayRows()
        }
        func scrollViewWillBeginDragging(_ scrollView:UIScrollView) { pending = nil }
        func scrollViewDidScroll(_ scrollView:UIScrollView) {
            if !busy && (isDragging || isDecelerating) { spec?.cursor.lastMotion = Date() }
            displayRows()
        }
        func displayRows() {
            guard !busy,let spec,oldSize == bounds.size else { return }
            let range = bounds.insetBy(dx:0,dy:-bounds.height*0.65)
            let visible = rows.filter { range.intersects($0.frame) }
            let keep = Set(visible.map(\.key))
            for key in Array(hosts.keys) where !keep.contains(key) {
                hosts.removeValue(forKey:key)?.view.removeFromSuperview()
            }
            for row in visible {
                let key = row.key
                if hosts[key] == nil {
                    let page = ReaderPageView(chapterId:row.point.chapter,file:row.point.file,offline:spec.offline,onWide:{},tap:{ [weak self] _ in self?.spec?.tap() },measured:{ [weak self] ratio in
                        DispatchQueue.main.async {
                            guard let self,self.ratios[key] != ratio else { return }
                            self.spec?.cursor.loaded.insert(key)
                            self.ratios[key] = ratio
                            self.rebuild()
                        }
                    })
                    let host = UIHostingController(rootView:page)
                    host.view.backgroundColor = .clear
                    hosts[key] = host
                    addSubview(host.view)
                }
                hosts[key]?.view.frame = row.frame
            }
            guard let p = pending ?? point(0.25) else { return }
            spec.cursor.point = p
            let key = p.chapter+"/"+p.file
            if lastKey != key {
                lastKey = key
                DispatchQueue.main.async { [weak self] in
                    if self?.lastKey == key { self?.spec?.moved(p) }
                }
            }
        }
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
    @State private var showChrome = false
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
    @State private var didInit = false
    @State private var displayIndex: Int = 0
    @State private var cursor = ReadingCursor()
    @State private var seek:ReadingPoint?
    @State private var serial = 0
    @State private var original:ReadingPoint?
    @State private var editing:PageMark?
    @State private var note = ""
    @State private var line = 0.25
    @State private var failedIDs = Set<String>()
    @State private var retryToken = 0
    @State private var previous = Date.distantPast
    @State private var direction = 1
    @State private var lastRead = ""
    @State private var failedTarget:ReadingPoint?
    @Environment(\.scenePhase) private var phase
    @State private var chapterCache: [String: ChapterData] = [:]
    @State private var preloadTask: Task<Void, Never>?
    @AppStorage("plus.mode") private var readerMode = "scroll"
    @AppStorage("plus.double") private var spread = false
    @AppStorage("plus.width") private var pageWidth = 100.0
    @AppStorage("plus.gap") private var gap = 0.0
    @AppStorage("plus.cover") private var cover = true
    @AppStorage("plus.offset") private var offset = false
    @AppStorage("plus.next") private var nextPages = 6
    @AppStorage("plus.ahead") private var ahead = 3
    @AppStorage("plus.pull") private var pull = true
    @AppStorage("plus.bg") private var bg = 0
    @State private var size = CGSize.zero
    @State private var notice = false
    @State private var wide = Set<Int>()
    private enum Panel { case info, directory, comments, settings, marks }
    @State private var panel:Panel?
    private var panelWidth:CGFloat { sidePanel ? max(310,size.width*0.32) : 0 }
    private func toggle(_ target:Panel) { panel = panel == target ? nil : target }
    @State private var restoring = false
    private var readingWidth:CGFloat { max(1,size.width-panelWidth) }
    private var landscape: Bool { size.width > size.height }
    private var pairs: [[Int]] {
        ReaderLayout.groups(count:pages.count,double:spread && landscape && readingWidth >= 700,
                            cover:cover,offset:offset,wide:wide,rtl:readerRTL)
    }
    @AppStorage("reader.rtl") private var readerRTL = false

    private var paged: Bool { readerMode == "page" }

    private var chapters: [ChapterRef] {
        !route.chapters.isEmpty ? route.chapters : seriesFromAPI
    }
    private var chapterIndex: Int? { chapters.firstIndex { $0.id == chapterId } }

    @State private var jump = false
    @State private var entered = ""
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var sidePanel:Bool { landscape && size.width >= 800 }
    private var tools:some View {
        NavigationStack {
            Group {
                switch panel {
                case .info:
                    DetailView(onRead:{ target in
                        panel = nil
                        if target.startChapterId != chapterId {
                            Task { await openChapter(id:target.startChapterId,page:target.startPage) }
                        }
                    },albumId:route.albumId)
                case .directory:
                    ChapterDirectory(chapters:chapters,current:chapterId,single:episode(for:chapterId).single) { ch in
                        panel = nil
                        if ch.id != chapterId { Task { await openChapter(id:ch.id,page:0) } }
                    }.navigationTitle("目录")
                case .comments:
                    if !chapterId.isEmpty {
                        CommentsView(albumId:chapterId,chapterLabel:currentLabel)
                            .id(chapterId)
                    } else { ProgressView() }
                case .marks:
                    MarkList(album:route.albumId,create:{ begin(nil) },adjust:{ begin($0) }) { m in
                        panel = nil
                        Task { await navigate(m.point) }
                    }
                case .settings: ReaderPreferences()
                case nil: EmptyView()
                }
            }.navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { panel = nil } } }
        }
    }
    var body: some View {
        ZStack {
            [Color.black,Color(white:0.16),Color(red:0.96,green:0.93,blue:0.85)][bg].ignoresSafeArea()
            ZStack {
                content
                if original != nil { marker } else { chromeOverlay }
            }
            .frame(width:readingWidth)
            .offset(x:panel == nil ? 0 : -panelWidth/2)
            .animation(reduce ? nil : .easeInOut(duration:0.2),value:panel != nil)
            .animation(reduce ? nil : .easeInOut(duration:0.25),value:showChrome)
            if sidePanel && panel != nil {
                tools.environment(\.dockSpace,0).frame(width:panelWidth).frame(maxWidth:.infinity,alignment:.trailing)
                    .transition(.move(edge:.trailing))
            }

            if pages.isEmpty && !showChrome {
                Button { dismiss() } label: {
                    Image(systemName:"chevron.backward").frame(width:44,height:44)
                }.glassSurface(Circle()).accessibilityLabel("返回")
                    .padding(12).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
            if loading { ProgressView().tint(.white) }
            if loadFailed {
                Button("章节加载失败，重试") {
                    if let p = failedTarget { Task { await navigate(p) } }
                }.buttonStyle(.borderedProminent)
            }
        }
        .animation(reduce ? nil : .easeInOut(duration:0.2),value:panel != nil)
        .background(GeometryReader { g in
            Color.clear.onAppear { size = g.size }.onChange(of:g.size) { newSize in
                let anchor = currentPage
                restoring = true
                size = newSize
                DispatchQueue.main.async {
                    displayIndex = displayIndex(forLogical:anchor)

                    DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { restoring = false }
                }
            }
        })
        .sheet(isPresented:Binding(get:{ panel != nil && !sidePanel },set:{ if !$0 && !sidePanel { panel = nil } })) {
            tools.environment(\.dockSpace,0).presentationDetents([.large])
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
        .onChange(of:pairs) { groups in
            displayIndex = groups.firstIndex { $0.contains(currentPage) } ?? 0
        }
        .toolbar(.hidden, for: .navigationBar)
        .interactiveDismissDisabled(true)
        .onChange(of: readerRTL) { _ in
            if paged { displayIndex = displayIndex(forLogical: currentPage) }
        }
        .onChange(of: readerMode) { _ in
            jumpTarget = currentPage
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)) { _ in
            preloadTask?.cancel()
            let keep = Set(stripData.map(\.id)).union([original?.chapter ?? ""])
            chapterCache = chapterCache.filter { keep.contains($0.key) }
        }
        .onChange(of:phase) { value in
            if value != .active { saveProgress() }
            else { cursor.lastMotion = Date() }
        }
        .task(id:"\(chapterId)/\(retryToken)/\(pull)/\(paged)") { await neighbours() }
        .onReceive(NotificationCenter.default.publisher(for:.plusFallback)) { _ in
            notice = true
        }
        .overlay(alignment:.top) {
            if notice {
                Text("指定线路暂不可用，已使用备用线路").padding().background(.regularMaterial,in:Capsule())
                    .task { try? await Task.sleep(nanoseconds:2_500_000_000); notice = false }
            }
        }
        .task {
            if !didInit {
                didInit = true
                let saved = library.progressFor(albumId:route.albumId)
                let resume = saved?.chapterId == route.startChapterId && saved?.page == route.startPage
                let p = route.mark?.point ?? (resume ? saved?.point : nil)
                await navigate(p ?? ReadingPoint(chapter:route.startChapterId,page:route.startPage,file:"",fraction:0,viewport:0))
            }
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:1_000_000_000)
                if Task.isCancelled { break }
                guard active, Date().timeIntervalSince(cursor.lastMotion) < 90 else { ticks = 0; continue }
                ticks += 1
                if ticks == 5 { record(5); ticks = 0; saveProgress() }
            }
        }
        .task(id:"\(chapterId)/\(currentPage)/\(original != nil)/\(panel != nil)/\(phase)") {
            try? await Task.sleep(nanoseconds:650_000_000)
            while !Task.isCancelled && !active { try? await Task.sleep(nanoseconds:300_000_000) }
            if !Task.isCancelled { record(0); saveProgress() }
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

    private var stripData:[ChapterData] {
        guard let idx = chapterIndex,pull else { return [chapterCache[chapterId]].compactMap{$0} }
        return chapters[max(0,idx-1)...min(chapters.count-1,idx+1)].compactMap { chapterCache[$0.id] }
    }
    private func edge(_ delta:Int)->String {
        guard pull,let i = chapterIndex,chapters.indices.contains(i+delta) else {
            return delta < 0 ? "已到开头":"已到末尾"
        }
        return failedIDs.contains(chapters[i+delta].id) ? "加载失败，点击重试":"继续滑动阅读"
    }
    private var content:some View {
        Group {
            if paged && original == nil { pagedContent }
            else if !pages.isEmpty {
                Strip(chapters:stripData,width:pageWidth,gap:gap,offline:route.offline,target:seek,token:serial,cursor:cursor,
                      edge:[edge(-1),edge(1)],retry:{ retryToken += 1 },tap:{ showChrome.toggle() },moved:follow)
            }
        }
        .onChange(of:jumpTarget) { page in
            if let page,pages.indices.contains(page) {
                position(ReadingPoint(chapter:chapterId,page:page,file:pages[page],fraction:0,viewport:0))
                jumpTarget = nil
            }
        }
    }
    private var marker:some View {
        GeometryReader { geo in
            VStack {
                HStack {
                    Button("取消") { finish(false) }
                    TextField("书签备注（可选）",text:$note).textFieldStyle(.roundedBorder)
                    Button("保存") { finish(true) }.disabled(loading || loadFailed)
                }.padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))
                Spacer()
            }.padding(8)
            Rectangle().fill(appAccent).frame(height:3)
                .overlay(alignment:.trailing) { Image(systemName:"arrow.up.and.down").padding(10).foregroundColor(.white).background(appAccent,in:Circle()) }
                .frame(height:44).contentShape(Rectangle())
                .position(x:geo.size.width/2,y:geo.size.height * line)
                .gesture(DragGesture(coordinateSpace:.named("marker")).onChanged { value in
                    line = min(0.96,max(0.12,value.location.y/max(1,geo.size.height)))
                })
        }.coordinateSpace(name:"marker")
    }
    private func begin(_ mark:PageMark?) {
        guard let here = here else { return }
        panel = nil
        original = here
        editing = mark
        note = mark?.note ?? ""
        line = 0.25
        if let mark { Task { await navigate(mark.point) } }
        else { position(here) }
    }
    private func finish(_ save:Bool) {
        guard let old = original else { return }
        if save {
            guard var p = cursor.sample?(line),let ch = chapterCache[p.chapter] else { return }
            p.viewport = 0.25
            var m = PageMark(album:route.albumId,title:route.albumName,chapterName:ch.name,order:chapters.firstIndex(where:{$0.id == p.chapter}) ?? 0,point:p,note:note,offline:route.offline)
            m.episode=episode(for:p.chapter)
            if let editing { m.id = editing.id; m.created = editing.created }
            library.updateJournal { j in j.marks.removeAll { $0.id == m.id }; j.marks.append(m) }
        }
        original = nil
        editing = nil
        loadFailed = false
        position(old)
    }
    private func displayIndex(forLogical page: Int) -> Int {
        pairs.firstIndex { $0.contains(page) } ?? 0
    }
    private func pageImage(_ index:Int) -> some View {
        let key = chapterId+"/"+pages[index]
        return ReaderPageView(chapterId:chapterId,file:pages[index],offline:route.offline,onWide:{ wide.insert(index) },tap:{ side in
            if paged && side != 0 { stepPage(displayDelta:side) }
            else { showChrome.toggle() }
        },measured:{ _ in cursor.loaded.insert(key) })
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
            cursor.lastMotion = Date()
            direction = page < currentPage ? -1 : 1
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
        toggle(.info)
    }
    private func tool(_ symbol:String,_ name:String,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel(Text(name))
    }
    private var chromeOverlay: some View {
        VStack {
            HStack(spacing:8) {
                Button { dismiss() } label: {
                    Image(systemName:"chevron.backward").font(.title3.weight(.semibold))
                        .frame(width:44,height:44).contentShape(Circle())
                }.accessibilityLabel("返回")
                Text(chapterName.isEmpty ? route.albumName : chapterName)
                    .font(.headline).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth:readingWidth/2,alignment:.leading)
                    .padding(.horizontal,10).frame(height:44)
                    .allowsHitTesting(false)
                Spacer(minLength:0)
                HStack(spacing:4) {
                    Group {
                        tool("info.circle","作品详情") { toggleDetails() }
                        tool("list.bullet","目录") { toggle(.directory) }
                        if readingWidth >= 520 { tool("text.bubble","本话评论") { toggle(.comments) } }
                    }
                    tool("bookmark","书签") { toggle(.marks) }
                    if readingWidth < 520 {
                        Menu {
                            Button("本话评论") { toggle(.comments) }
                            Button("阅读设置") { toggle(.settings) }
                        } label: {
                            Image(systemName:"ellipsis").frame(width:44,height:44).contentShape(Rectangle())
                        }.accessibilityLabel("更多")
                    } else { tool("gearshape","阅读设置") { toggle(.settings) } }
                }.font(.title3).fixedSize()
            }
            .padding(.horizontal,6).padding(.vertical,3)
            .glassSurface(Capsule()).padding(.horizontal,10)
            .offset(y:showChrome || reduce ? 0 : -14)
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
                            let target = min(pages.count - 1, Int(sliderValue))
                            currentPage = max(0,target)
                            saveProgress()
                            jumpTarget = currentPage
                        }
                    }
                    .tint(appAccent)
                }
                Button("下一话") { stepChapter(1) }
                    .disabled(chapterIndex == nil || chapterIndex == chapters.count - 1)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal,16).padding(.vertical,3)
            .glassSurface(Capsule())
            .offset(y:showChrome || reduce ? 0 : 14)
            .padding(.horizontal, 10).padding(.bottom, 8)
        }
        .buttonStyle(.plain).foregroundStyle(.primary)
        .opacity(showChrome ? 1 : 0)
        .allowsHitTesting(showChrome)
        .accessibilityHidden(!showChrome)
    }

    // MARK: - actions

    private var here:ReadingPoint? {
        guard pages.indices.contains(currentPage) else { return nil }
        if (!paged || original != nil),let p = cursor.point,p.chapter == chapterId,p.page == currentPage { return p }
        return ReadingPoint(chapter:chapterId,page:currentPage,file:pages[currentPage],fraction:0,viewport:0)
    }
    private var active:Bool {
        guard phase == .active,original == nil,panel == nil,!loading,!loadFailed,!PrivateMode.enabled,
              !sliderEditing,!jump,let p = here else { return false }
        return cursor.loaded.contains(p.chapter+"/"+p.file)
    }
    private func record(_ seconds:Int) {
        guard active,let p = here else { return }
        let key = chapterId+"/"+p.file
        if key == lastRead && seconds == 0 { return }
        if key != lastRead {
            readingStats.recordChapter(albumId:route.albumId,episodeId:chapterId)
            readingStats.recordPage(episodeId:chapterId,pageIndex:currentPage,chapterPages:pages.count)
        }
        if seconds > 0 { readingStats.addSeconds(seconds) }
        library.updateJournal { j in
            if key != lastRead { j.read.insert(chapterId) }
            var a = j.activity[route.albumId] ?? ReadingActivity()
            a.last = Date()
            a.seconds += seconds
            a.pages.insert(key)
            a.chapters.insert(chapterId)
            if !route.offline && (chapters.isEmpty || chapterIndex == chapters.count-1) &&
                currentPage == pages.count-1 && a.chapters.count >= chapters.count &&
                pages.allSatisfy({a.pages.contains(chapterId+"/"+$0)}) &&
                (paged || p.fraction > 0.6 || (cursor.sample?(0.99)?.fraction ?? 0) > 0.95) { a.finished = true }
            j.activity[route.albumId] = a
        }
        lastRead = key
    }
    private func openChapter(id:String,page:Int) async {
        await navigate(ReadingPoint(chapter:id,page:page,file:"",fraction:0,viewport:0))
    }
    private func fetch(_ id:String) async throws -> ChapterData {
        if let ch = chapterCache[id] { return ch }
        var ch:ChapterData
        if route.offline {
            guard let saved = OfflineLibrary.shared.chapter(id) else { throw JMError.badResponse }
            ch = saved
        } else { ch = try await JMClient.shared.chapter(id:id) }
        guard !ch.images.isEmpty else { throw JMError.badResponse }
        ch.id = id
        chapterCache[id] = ch
        return ch
    }
    private func navigate(_ p:ReadingPoint) async {
        failedTarget = p
        loading = true
        loadFailed = false
        do {
            _ = try await fetch(p.chapter)
            guard failedTarget == p else { return }
            position(p)
        } catch {
            if failedTarget == p { loading = false; loadFailed = true }
        }
    }
    private func position(_ p:ReadingPoint) {
        guard let ch = chapterCache[p.chapter] else { return }
        failedTarget = nil
        loading = false
        loadFailed = false
        var dest = p
        dest.page = p.resolve(ch.images)
        dest.file = ch.images[dest.page]
        seek = dest
        serial += 1
        cursor.lastMotion = Date()
        cursor.point = dest
        follow(dest)
        displayIndex = displayIndex(forLogical:dest.page)
    }
    private func follow(_ p:ReadingPoint) {
        guard !loading,let ch = chapterCache[p.chapter] else { return }
        if chapterId != p.chapter {
            direction = (chapters.firstIndex(where:{$0.id == p.chapter}) ?? 0) < (chapterIndex ?? 0) ? -1 : 1
            chapterId = p.chapter
            chapterName = ch.name
            pages = ch.images
            wide.removeAll()
            if !ch.series.isEmpty { seriesFromAPI = ch.series }
        } else if p.page != currentPage { direction = p.page < currentPage ? -1 : 1 }
        currentPage = p.page
        if !sliderEditing { sliderValue = Double(p.page) }
        prefetch(after:p.page)
    }
    private func neighbours() async {
        guard let idx = chapterIndex else { return }
        let forward = direction
        var warm:[(String,String)] = []
        for delta in [forward,-forward] where chapters.indices.contains(idx+delta) {
            if !pull && nextPages == 0 { return }
            let id = chapters[idx+delta].id
            do {
                let ch = try await fetch(id)
                if Task.isCancelled { return }
                failedIDs.remove(id)
                if !route.offline && !LineManager.shared.constrained {
                    let files = delta > 0 ? ch.images : Array(ch.images.reversed())
                    warm += files.prefix(delta == forward ? nextPages : min(2,nextPages)).map { (id,$0) }
                }
            } catch { if !Task.isCancelled { failedIDs.insert(id) } }
        }
        for (id,file) in warm {
            if Task.isCancelled { return }
            _ = await ImagePipe.shared.load(path:ImagePipe.pagePath(chapterId:id,file:file),
                scrambleNum:ImagePipe.splitNum(chapterId:id,stem:(file as NSString).deletingPathExtension),priority:2)
        }
    }
    private func stepChapter(_ delta:Int) {
        guard let idx = chapterIndex,chapters.indices.contains(idx+delta) else { return }
        let id = chapters[idx+delta].id
        Task { await openChapter(id:id,page:0) }
    }
    private func episode(for id:String)->Episode {
        if route.offline {
            if let row=OfflineLibrary.shared.rows.first(where:{ $0.album==route.albumId && $0.id==id }) {
                return Episode.offline(row)
            }
            return Episode()
        }
        let data=chapterCache[id]
        let series=data?.series ?? []
        let directory=series.contains(where:{ $0.id==id }) ? series:route.chapters
        let flag=route.single==false || data?.single==false ? false:(data?.single ?? route.single)
        return Episode.directory(directory,id:id,flag:flag)
    }
    private var currentLabel:String {
        let label=episode(for:chapterId).label(chapterName,route.albumName)
        return label.isEmpty ? (chapterName.isEmpty ? route.albumName:chapterName):label
    }
    private func saveProgress() {
        guard original == nil,!loading,!loadFailed,let point = here else { return }
        library.saveProgress(albumId:route.albumId,chapterId:chapterId,chapterName:chapterName,
            page:currentPage,albumName:route.albumName,point:point,episode:episode(for:chapterId))
    }
    private func prefetch(after idx:Int) {
        guard !route.offline,ahead > 0 else { return }
        let fast = Date().timeIntervalSince(previous) < 0.65
        previous = Date()
        let limit = LineManager.shared.constrained ? 1 : min(24,ahead * (fast ? 2 : 1))
        let files = (1...limit).compactMap { step -> String? in
            let j = idx + step * direction
            return pages.indices.contains(j) ? pages[j] : nil
        }
        let id = chapterId
        preloadTask?.cancel()
        preloadTask = Task {
            let parallel=LineManager.shared.wifi && !LineManager.shared.constrained && ProcessInfo.processInfo.physicalMemory>=8*1024*1024*1024 ? 2:1
            for start in stride(from:0,to:files.count,by:parallel) {
                if Task.isCancelled { return }
                await withTaskGroup(of:Void.self) { group in
                    for file in files[start..<min(start+parallel,files.count)] {
                        group.addTask {
                            guard !Task.isCancelled else { return }
                            _ = await ImagePipe.shared.load(path:ImagePipe.pagePath(chapterId:id,file:file),
                                scrambleNum:ImagePipe.splitNum(chapterId:id,stem:(file as NSString).deletingPathExtension),priority:2)
                        }
                    }
                }
            }
        }
    }
}

private struct ReaderPageView: View {
    let chapterId:String
    let file:String
    let offline:Bool
    let onWide:()->Void
    let tap:(Int)->Void
    var measured:((CGFloat)->Void)? = nil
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
                ZStack {
                    Color.clear.contentShape(Rectangle()).onTapGesture { tap(0) }
                    Button("图片加载失败，点此重试") { retry += 1 }.padding(40)
                }
            } else {
                Color.gray.opacity(0.1).aspectRatio(ratio,contentMode:.fit).overlay(ProgressView()).onTapGesture { tap(0) }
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
            if let result { ratio = result.size.width / max(1,result.size.height); measured?(ratio) }
            image = result
            failed = result == nil
            if let result, result.size.width > result.size.height { onWide() }
        }
    }
}
