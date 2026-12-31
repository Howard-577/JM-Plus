// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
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
    @AppStorage("plus.zoom") private var allowZoom = true
    @State private var sliderEditing = false
    @State private var didInit = false
    @State private var displayIndex: Int = 0
    @State private var cursor = ReadingCursor()
    @State private var seek:ReadingPoint?
    @State private var serial = 0
    @State private var original:ReadingPoint?
    @State private var editing:PageMark?
    @State private var editCursor = ReadingCursor()
    @State private var editChapter = ""
    @State private var editPoint: ReadingPoint?
    @State private var editToken = 0
    @State private var editFailed = false
    @State private var editRetry = 0
    @State private var priorPanel: Panel?
    @State private var priorChrome = false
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
    @State private var lastPanel:Panel?
    @State private var sheetReady = false
    @State private var transferringPanel = false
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
                switch panel ?? lastPanel {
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
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--gesture-test") {
                    Text("Canvas").foregroundColor(.clear)
                        .frame(width:360,height:360)
                        .accessibilityElement(children:.ignore)
                        .accessibilityIdentifier("gesture-region")
                        .accessibilityValue(liveProbe)
                        .allowsHitTesting(false)
                        .task {
                            while !Task.isCancelled {
                                if let view = cursor.canvas {
                                    let sample = String(describing:view.contentOffset.y) + "/" + String(describing:view.zoomScale) + "/"
                                    if sample != liveProbe { liveProbe = sample }
                                }
                                try? await Task.sleep(nanoseconds:50_000_000)
                            }
                        }
                }
                #endif
                if original != nil {
                    editSurface.transition(.identity)
                    marker.transition(reduce ? .identity : .move(edge:.top)).zIndex(1)
                } else { chromeOverlay }
            }
            .frame(width:readingWidth)
            .offset(x:panel == nil ? 0 : -panelWidth/2)
            .animation(reduce ? nil : .easeInOut(duration:0.2),value:panel != nil)
            .animation(reduce ? nil : .easeInOut(duration:0.25),value:showChrome)
            if sidePanel && panel != nil {
                tools.environment(\.dockSpace,0).frame(width:panelWidth).frame(maxWidth:.infinity,alignment:.trailing)
                    .transition(reduce ? .identity : .move(edge:.trailing)).zIndex(2)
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
        // The editor is pinned to the top. Keyboard insets must not resize the paper or ruler.
        .ignoresSafeArea(.keyboard, edges:.bottom)
        .onChange(of:panel) { selection in
            if let selection { lastPanel = selection }
            else { sheetReady = false; transferringPanel = false }
        }
        .onChange(of:sidePanel) { wide in
            sheetReady = false
            transferringPanel = !wide && panel != nil
        }
        // Cancel stale requests when the window changes again during rotation.
        .task(id:"\(size)/\(String(describing:panel))/\(transferringPanel)") {
            guard !sidePanel, panel != nil, !sheetReady else { return }
            if transferringPanel { try? await Task.sleep(nanoseconds:400_000_000) }
            guard !Task.isCancelled else { return }
            sheetReady = true
            transferringPanel = false
        }
        .sheet(isPresented:Binding(get:{ sheetReady && panel != nil && !sidePanel },set:{
            if !$0 && !sidePanel && sheetReady { sheetReady = false; panel = nil }
        })) {
            tools.environment(\.dockSpace,0).presentationDetents([.large])
        }
        .alert("跳转至第 1–\(pages.count) 页",isPresented:$jump) {
            TextField("页码",text:$entered).keyboardType(.numberPad)
            Button("跳转") {
                guard let n = Int(entered), n > 0, n <= pages.count else { return }
                position(ReadingPoint(chapter:chapterId,page:n-1,file:pages[n-1],fraction:0,viewport:0))
                saveProgress()
            }.disabled((Int(entered) ?? 0) <= 0 || (Int(entered) ?? 0) > pages.count)
            Button("取消",role:.cancel) {}
        }
        .onChange(of:paged ? pairs : []) { groups in
            displayIndex = groups.firstIndex { $0.contains(currentPage) } ?? 0
        }
        .toolbar(.hidden, for: .navigationBar)
        .interactiveDismissDisabled(true)
        .onChange(of: readerRTL) { _ in
            if paged { displayIndex = displayIndex(forLogical: currentPage) }
        }
        .onChange(of: readerMode) { _ in
            if pages.indices.contains(currentPage) {
                let saved = cursor.point
                let same = saved?.chapter == chapterId && saved?.page == currentPage
                let target = ReadingPoint(chapter:chapterId,page:currentPage,file:pages[currentPage],fraction:0,viewport:0)
                position(same ? (saved ?? target) : target)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)) { _ in
            preloadTask?.cancel()
            cursor.canvas?.trimOffscreenPages()
            editCursor.canvas?.trimOffscreenPages()
            ReaderPageProvider.releaseDecodedPages()
            let keep = Set(stripData.map(\.id)).union([original?.chapter ?? "", editChapter])
            chapterCache = chapterCache.filter { keep.contains($0.key) }
        }
        .onChange(of:phase) { value in
            if value != .active { if sliderEditing { finishScrubbing() } else { saveProgress() } }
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
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--editor-test") &&
               !ProcessInfo.processInfo.arguments.contains("--gesture-test") { begin(nil) }
            #endif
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
            if sliderEditing { finishScrubbing() }
            ReaderPageProvider.releaseDecodedPages()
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
    private func edge(_ delta:Int, at id:String? = nil)->String {
        guard pull,let i = chapters.firstIndex(where:{ $0.id == (id ?? chapterId) }),chapters.indices.contains(i+delta) else {
            return delta < 0 ? "已到开头":"已到末尾"
        }
        return failedIDs.contains(chapters[i+delta].id) ? "加载失败，点击重试":"继续滑动阅读"
    }
    private var content:some View {
        Group {
            if paged { pagedContent }
            else if !pages.isEmpty {
                Strip(chapters:stripData,width:pageWidth,gap:gap,offline:route.offline,zoom:allowZoom,target:seek,token:serial,cursor:cursor,
                      edge:[edge(-1),edge(1)],retry:{ retryToken += 1 },tap:{ showChrome.toggle() },moved:follow)
            }
        }
    }
    private var editSurface: some View {
        ZStack {
            [Color.black,Color(white:0.16),Color(red:0.96,green:0.93,blue:0.85)][bg].ignoresSafeArea()
            if let target = editPoint, let chapter = chapterCache[editChapter] {
                let index = chapters.firstIndex { $0.id == editChapter }
                let data = index.map { i in
                    chapters[max(0,i-1)...min(chapters.count-1,i+1)].compactMap { chapterCache[$0.id] }
                } ?? []
                Strip(chapters:pull && !data.isEmpty ? data : [chapter],width:pageWidth,gap:gap,
                      offline:route.offline,zoom:allowZoom,target:target,token:editToken,cursor:editCursor,
                      edge:[edge(-1,at:editChapter),edge(1,at:editChapter)],retry:{ editRetry += 1 },tap:{},moved:{ p in
                    guard original != nil, editCursor.point?.chapter == p.chapter else { return }
                    editChapter = p.chapter
                })
            } else if editFailed {
                Button("章节加载失败，重试") { editToken += 1 }
            } else { ProgressView() }
        }
        .task(id:editToken) {
            let token = editToken
            guard var point = editing?.point ?? original else { return }
            editFailed = false
            do {
                let ch = try await fetch(point.chapter)
                guard !Task.isCancelled, token == editToken, original != nil else { return }
                point.page = point.resolve(ch.images)
                point.file = ch.images[point.page]
                editChapter = point.chapter
                editPoint = point
            } catch {
                if !Task.isCancelled && token == editToken { editFailed = true }
            }
        }
        .task(id:"\(editChapter)/\(editRetry)") {
            guard pull,let i = chapters.firstIndex(where:{ $0.id == editChapter }) else { return }
            for j in [i-1,i+1] where chapters.indices.contains(j) && !Task.isCancelled {
                let id = chapters[j].id
                do {
                    _ = try await fetch(id)
                    if !Task.isCancelled { failedIDs.remove(id) }
                } catch {
                    if !Task.isCancelled { failedIDs.insert(id) }
                }
            }
        }
    }

    private var marker:some View {
        GeometryReader { geo in
            VStack {
                HStack {
                    Button("取消") { finish(false) }
                    TextField("书签备注（可选）",text:$note).textFieldStyle(.roundedBorder).accessibilityIdentifier("bookmark-note")
                    Button("保存") { finish(true) }.disabled(editPoint == nil || editFailed)
                }.padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))
                Spacer()
            }.padding(8)
            Rectangle().fill(appAccent).frame(height:3)
                .overlay(alignment:.trailing) { Image(systemName:"arrow.up.and.down").padding(10).foregroundColor(.white).background(appAccent,in:Circle()) }
                .frame(height:44).contentShape(Rectangle())
                .accessibilityElement(children:.ignore).accessibilityLabel("书签标线")
                .accessibilityIdentifier("bookmark-line")
                #if DEBUG
                 .accessibilityValue(liveProbe)
                .task {
                    guard ProcessInfo.processInfo.arguments.contains("--editor-test") else { return }
                    while !Task.isCancelled {
                        let sample = editorProbe
                        if sample != liveProbe { liveProbe = sample }
                        try? await Task.sleep(nanoseconds:50_000_000)
                    }
                }
                #endif
                .position(x:geo.size.width/2,y:geo.size.height * line)
                .gesture(DragGesture(coordinateSpace:.named("marker")).onChanged { value in
                    line = min(0.96,max(0.12,value.location.y/max(1,geo.size.height)))
                })
        }.coordinateSpace(name:"marker")
    }
    #if DEBUG
    @State private var liveProbe = "loading"
    private var editorProbe: String {
        guard let view = editCursor.canvas, let p = editCursor.sample?(line),
              editCursor.loaded.contains(p.chapter + "/" + p.file) else { return "loading" }
        return "\(p.file)/\(Int(p.fraction*10000))/\(view.zoomScale)/\(view.bounds.height)"
    }
    #endif
    private func begin(_ mark:PageMark?) {
        guard original == nil, let here else { return }
        let editor = ReadingCursor()
        editor.ratios = cursor.ratios
        if !paged && mark == nil, let canvas = cursor.canvas {
            editor.initialScale = canvas.zoomScale
            editor.initialX = canvas.contentOffset.x
        }
        priorPanel = panel
        priorChrome = showChrome
        editCursor = editor
        editToken += 1
        editFailed = false
        editPoint = nil
        editChapter = ""
        editing = mark
        note = mark?.note ?? ""
        line = 0.25
        withAnimation(reduce ? nil : .easeInOut(duration:0.2)) {
            panel = nil
            original = here
        }
    }
    private func finish(_ save:Bool) {
        guard original != nil else { return }
        if save {
            guard var p = editCursor.sample?(line),let ch = chapterCache[p.chapter] else { return }
            p.viewport = 0.25
            var m = PageMark(album:route.albumId,title:route.albumName,chapterName:ch.name,order:chapters.firstIndex(where:{$0.id == p.chapter}) ?? 0,point:p,note:note,offline:route.offline)
            m.episode=episode(for:p.chapter)
            if let editing { m.id = editing.id; m.created = editing.created }
            library.updateJournal { j in j.marks.removeAll { $0.id == m.id }; j.marks.append(m) }
        }
        editToken += 1
        withAnimation(reduce ? nil : .easeInOut(duration:0.2)) {
            original = nil
            showChrome = priorChrome
            panel = priorPanel
        }
        editing = nil
    }
    private func displayIndex(forLogical page: Int) -> Int {
        pairs.firstIndex { $0.contains(page) } ?? 0
    }
    private func spreadView(_ group: [Int]) -> some View {
        let id = chapterId
        let files = group.map { pages[$0] }
        return ReaderSpread(chapter:id,files:files,offline:route.offline,zoom:allowZoom,
                            gap:gap,delaying:sliderEditing,tap:{ side in
            if side != 0 { stepPage(displayDelta:side) }
            else { showChrome.toggle() }
        },measured:{ file,ratio in
            guard id == chapterId, let page = pages.firstIndex(of:file) else { return }
            cursor.loaded.insert(id+"/"+file)
            cursor.ratios[id+"/"+file] = ratio
            if ratio > 1 && !wide.contains(page) { wide.insert(page) }
        })
    }
    private var pagedContent: some View {
        let groups = pairs
        return TabView(selection:$displayIndex) {
            ForEach(groups.indices,id:\.self) { i in
                spreadView(groups[i])
                .frame(width:max(1,readingWidth * pageWidth / 100))
                .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode:.never))
        .onChange(of:displayIndex) { i in
            guard !restoring, !sliderEditing, groups.indices.contains(i), !groups[i].contains(currentPage),
                  let page = groups[i].min() else { return }
            cursor.lastMotion = Date()
            direction = page < currentPage ? -1 : 1
            currentPage = page
            saveProgress()
            prefetch(after:page)
        }
    }
    private func scrub(_ value: Double) {
        guard !pages.isEmpty else { return }
        let page: Int
        if paged {
            page = Int((value * Double(pages.count-1)).rounded())
        } else {
            guard let p = cursor.canvas?.scrub(value,chapter:chapterId), p.chapter == chapterId else { return }
            page = p.page
        }
        guard pages.indices.contains(page), currentPage != page else { return }
        direction = page < currentPage ? -1 : 1
        currentPage = page
        if paged { displayIndex = displayIndex(forLogical:page) }
    }

    private func finishScrubbing() {
        guard sliderEditing else { return }
        if !paged, let p = cursor.canvas?.endScrub(), p.chapter == chapterId {
            currentPage = p.page
            seek = p
        }
        cursor.dragged = nil
        sliderEditing = false
        cursor.lastMotion = Date()
        saveProgress()
        prefetch(after:currentPage)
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
                        Text("\(currentPage+1) / \(pages.count)").monospacedDigit().fixedSize().frame(minHeight:44)
                    }
                    ReaderSlider(cursor:cursor,
                                 pageValue:paged ? Double(currentPage)/Double(max(1,pages.count-1)) : nil,
                                 count:pages.count,begin:{
                        sliderEditing = true
                        cursor.dragged = { p in
                            if sliderEditing && chapterId == p.chapter { currentPage = p.page }
                        }
                        preloadTask?.cancel()
                        cursor.lastMotion = Date()
                    },move:scrub,end:finishScrubbing)
                    .frame(height:44)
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
        if paged { displayIndex = displayIndex(forLogical:dest.page) }
    }
    private func follow(_ p:ReadingPoint) {
        guard !sliderEditing,!loading,let ch = chapterCache[p.chapter] else { return }
        let changed = chapterId != p.chapter || p.page != currentPage
        if chapterId != p.chapter {
            direction = (chapters.firstIndex(where:{$0.id == p.chapter}) ?? 0) < (chapterIndex ?? 0) ? -1 : 1
            chapterId = p.chapter
            chapterName = ch.name
            pages = ch.images
            wide.removeAll()
            if !ch.series.isEmpty { seriesFromAPI = ch.series }
        } else if p.page != currentPage { direction = p.page < currentPage ? -1 : 1 }
        currentPage = p.page
        if changed { prefetch(after:p.page) }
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
        guard cursor.canvas?.zoomTransition != true, !sliderEditing,original == nil,!loading,!loadFailed,let point = here else { return }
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
