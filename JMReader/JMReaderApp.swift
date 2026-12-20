import SwiftUI

@main
struct JMReaderApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var library = LibraryStore()
    @StateObject private var history = SearchHistory()
    @StateObject private var account = AccountStore()
    @StateObject private var downloads = DownloadManager()
    @StateObject private var blockStore = BlockTagStore()
    @StateObject private var readingStats = ReadingStatsStore()
    @StateObject private var localBooks = LocalBookStore()
    @AppStorage("plus.profile") var localProfile = "本地"
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--plus-smoke") {
                Text("JMReader Plus").task { await SmokeCheck.run() }
            } else if ProcessInfo.processInfo.arguments.contains("--sweep-test") {
                NavigationStack { TestShelf().withDestinations() }
                    .environmentObject(library).environmentObject(account).environmentObject(downloads)
                    .environmentObject(appState).environmentObject(blockStore).environmentObject(localBooks)
                    .environmentObject(readingStats).environmentObject(history)
            } else { mainTabs }
            #else
            mainTabs
            #endif
        }
    }

    @AppStorage("plus.appearance") private var appearance = -1
    private var tint:Color { .blue }
    private var mainTabs: some View {
        ReaderTabs(tint:tint)
        .tint(tint)
        .preferredColorScheme(appearance == 1 ? .dark : appearance == 0 ? .light : nil)
            .background(PrivacyManager())
            .task { _ = LineManager.shared; OfflineLibrary.shared.resumeAll() }

            .onChange(of:account.username) { _ in
                library.switchUser(Profile.current)
                history.switchUser(Profile.current)
            }
            .onChange(of:localProfile) { _ in
                library.switchUser(Profile.current)
                history.switchUser(Profile.current)
            }
            .task(id: account.username) {
                await AutoCheckIn.runIfNeeded(account: account)
                await LineStore.shared.refreshIfStale()
            }

            .environmentObject(appState)
            .environmentObject(library)
            .environmentObject(history)
            .environmentObject(account)
            .environmentObject(downloads)
            .environmentObject(blockStore)
            .environmentObject(readingStats)
            .environmentObject(localBooks)
    }
}

enum DockKeyboard {
    static func coversBottom(_ frame:CGRect,in bounds:CGRect,safeBottom:CGFloat)->Bool {
        let overlap = frame.intersection(bounds)
        return !overlap.isEmpty && overlap.height > safeBottom &&
            overlap.maxY >= bounds.maxY - 1 && overlap.width >= bounds.width - 1
    }
}

// Remain attached even when the bar is hidden. Convert screen coordinates
// using the receiving window, including iPad split windows.
private struct KeyboardObserver:UIViewRepresentable {
    @Binding var hidden:Bool
    func makeUIView(context:Context)->Observer {
        let observer = Observer()
        observer.change = { hidden = $0 }
        return observer
    }
    func updateUIView(_ view:Observer,context:Context) {}
    final class Observer:UIView {
        var change:((Bool)->Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            for event in [UIResponder.keyboardWillShowNotification,UIResponder.keyboardWillChangeFrameNotification,
                          UIResponder.keyboardDidChangeFrameNotification,UIResponder.keyboardWillHideNotification] {
                NotificationCenter.default.addObserver(self,selector:#selector(receive(_:)),name:event,object:nil)
            }
        }
        @objc private func receive(_ note:Notification) {
            guard let win = window,let screen = win.windowScene?.screen else { return }
            if let origin = note.object as? UIScreen,origin !== screen { return }
            if note.name == UIResponder.keyboardWillHideNotification { change?(false); return }
            guard let rect = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let frame = win.convert(rect,from:screen.coordinateSpace)
            let covered = DockKeyboard.coversBottom(frame,in:win.bounds,safeBottom:win.safeAreaInsets.bottom)
            RotationCheck.sample("\(note.name.rawValue) \(frame)",hidden:covered,tab:-1)
            change?(covered)
        }
    }
}

private struct ReaderTabs: View {
    @EnvironmentObject private var app:AppState
    @Environment(\.accessibilityReduceMotion) private var reduce
    @GestureState private var dragX:CGFloat? = nil
    let tint:Color
    private let order = [2,1,0,3,4]
    private let titles = ["书架","搜索","首页","个人","设置"]
    private let icons = ["books.vertical.fill","magnifyingglass","house.fill","person.fill","gearshape"]
    private var index:Int { order.firstIndex(of:app.selectedTab) ?? 2 }

    private func choose(_ i:Int) {
        if order[i] == app.selectedTab {
            if order[i] == 1 { app.goSearch() }
            return
        }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
        app.selectedTab = order[i]
    }

    private var dock:some View {
        GeometryReader { geo in
            let step = max(1,geo.size.width / 5)
            let center = min(geo.size.width-step/2,max(step/2,dragX ?? ((CGFloat(index)+0.5)*step)))
            ZStack(alignment:.leading) {
                Capsule().fill(tint.opacity(0.16))
                    .frame(width:step,height:48)
                    .scaleEffect(dragX != nil && !reduce ? 1.06 : 1)
                    .offset(x:center-step/2)
                    .animation(reduce || dragX != nil ? nil : .spring(response:0.34,dampingFraction:0.76),value:center)
                HStack(spacing:0) {
                    ForEach(0..<5,id:\.self) { i in
                        Button { choose(i) } label: {
                            VStack(spacing:3) {
                                Image(systemName:icons[i]).font(.headline)
                                Text(titles[i]).font(.caption.weight(.medium)).lineLimit(1)
                            }.frame(maxWidth:.infinity,minHeight:48)
                            .foregroundStyle(i == index ? tint : Color.primary)
                            .contentShape(Rectangle())
                        }.buttonStyle(DockPress(reduce:reduce))
                        .accessibilityIdentifier("dock-\(i)")
                        .accessibilityAddTraits(index == i ? .isSelected : [])
                    }
                }
            }.contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance:10)
                .updating($dragX) { value,state,_ in state = value.location.x }
                .onEnded { value in choose(min(4,max(0,Int(value.location.x/step)))) })
        }
        .frame(height:48).padding(5).frame(maxWidth:540)
        .glassSurface(Capsule(),interactive:true)
        .padding(.horizontal,12).padding(.vertical,5)
    }

    @State private var dockHeight:CGFloat = 68
    @State private var typing = false
    @Environment(\.scenePhase) private var scenePhase
    private func record(_ reason:String) {
        RotationCheck.sample(reason,hidden:typing,tab:app.selectedTab)
    }
    var body:some View {
            TabView(selection:$app.selectedTab) {
                ShelfHub().toolbar(.hidden,for:.tabBar).tag(2)
                SearchView().toolbar(.hidden,for:.tabBar).tag(1)
                HomeView().toolbar(.hidden,for:.tabBar).tag(0)
                FavoritesView(profile:true).toolbar(.hidden,for:.tabBar).tag(3)
                SettingsHub().toolbar(.hidden,for:.tabBar).tag(4)
            }
            #if DEBUG
            .task {
                if ProcessInfo.processInfo.arguments.contains("--rotation") {
                    await RotationCheck.run(app)
                }
            }
            .onChange(of:typing) { RotationCheck.log("typing \($0)") }
            #endif
            .background(GeometryReader { proxy in
                Color.clear.task(id:proxy.size) {
                    record("resize")
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--rotation") {
                        let end = CGRect(x:0,y:proxy.size.height,width:proxy.size.width,height:0)
                        for event in [UIResponder.keyboardWillShowNotification,UIResponder.keyboardDidChangeFrameNotification] {
                            NotificationCenter.default.post(name:event,object:nil,userInfo:[UIResponder.keyboardFrameEndUserInfoKey:end])
                        }
                        RotationCheck.log("replay empty frame \(end)")
                    }
                    #endif
                    try? await Task.sleep(nanoseconds:700_000_000)
                    if !Task.isCancelled { record("settled") }
                }
            })
            .onChange(of:scenePhase) { phase in record("scene \(phase)") }
            .onChange(of:typing) { _ in record("visibility") }
            .background(KeyboardObserver(hidden:$typing).allowsHitTesting(false))
            .environment(\.dockSpace,typing ? 0 : dockHeight+16)
            .overlay(alignment:.bottom) {
                if !typing { dock.background(GeometryReader { proxy in
                    DockProbe()
                    Color.clear.onAppear { dockHeight = proxy.size.height }
                        .onChange(of:proxy.size.height) { dockHeight = $0 }
                }) }
            }
    }
}

private enum DockSpace:EnvironmentKey { static let defaultValue:CGFloat = 0 }
extension EnvironmentValues {
    var dockSpace:CGFloat {
        get { self[DockSpace.self] }
        set { self[DockSpace.self] = newValue }
    }
}

// The spacer scrolls with the last item. The viewport extends beneath the glass.
struct DockScroll<Content:View>:View {
    @Environment(\.dockSpace) private var reserve
    @ViewBuilder var content:() -> Content
    var body:some View {
        ScrollView {
            content()
            if reserve > 0 {
                Color.clear.frame(height:reserve).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
    }
}

struct DockListTail:View {
    @Environment(\.dockSpace) private var reserve
    var body:some View {
        if reserve > 0 {
            Color.clear.frame(height:reserve)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .listRowSeparator(.hidden).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct DockListMargin:ViewModifier {
    @Environment(\.dockSpace) private var reserve
    @ViewBuilder func body(content:Content) -> some View {
        if reserve == 0 { content }
        else if #available(iOS 17,*) {
            content.contentMargins(.bottom,reserve,for:.scrollContent)
        } else {
            content.safeAreaInset(edge:.bottom,spacing:0) {
                Color.clear.frame(height:reserve).allowsHitTesting(false)
            }
        }
    }
}
struct DockActions:ViewModifier {
    @Environment(\.dockSpace) private var reserve
    func body(content:Content) -> some View { content.padding(.bottom,reserve) }
}

private struct DockPress:ButtonStyle {
    let reduce:Bool
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed && !reduce ? 0.93 : 1)
            .animation(reduce ? nil : .spring(response:0.25,dampingFraction:0.7),value:configuration.isPressed)
    }
}

private struct SettingsHub:View {
    @State private var choice = 0
    @AppStorage("settings.autoCheckIn") private var checkIn = true
    private let names = ["外观、网络与隐私","漫画阅读","线路设置","存储空间","屏蔽标签与作者","备份与恢复","账号信息"]
    @ViewBuilder private var panel:some View {
        switch choice {
        case 1: ReaderPreferences()
        case 2: LineSettingsView()
        case 3: StorageView()
        case 4: BlockedTagsView()
        case 5: BackupRestoreView()
        case 6: AccountTools()
        default: PlusSettings()
        }
    }
    var body:some View {
        GeometryReader { geo in
            if geo.size.width >= 900 && geo.size.width > geo.size.height {
                HStack(spacing:0) {
                    List {
                        Section("设置") {
                            ForEach(names.indices,id:\.self) { i in
                                Button { choice = i } label: {
                                    HStack { Text(names[i]); Spacer(); if choice == i { Image(systemName:"checkmark") } }
                                }.foregroundStyle(choice == i ? accentPink : Color.primary)
                            }
                        }
                        Toggle("自动签到",isOn:$checkIn)
                        Text("JMReader Plus · 0.8.1 (119)").foregroundStyle(.secondary)
                    }.modifier(DockListMargin()).frame(width:270)
                    Divider()
                    NavigationStack { panel.withDestinations() }.id(choice)
                }
            } else {
                NavigationStack { SettingsView().withDestinations() }
            }
        }
    }
}

private struct DockProbe:UIViewRepresentable {
    func makeUIView(context:Context)->UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        RotationCheck.bar = v
        return v
    }
    func updateUIView(_ view:UIView,context:Context) {}
}
@MainActor enum RotationCheck {
    private static var events = [String]()
    static var report:String {
        (["JMReader 0.8.1 (119) iPadOS \(UIDevice.current.systemVersion)"] + events).joined(separator:"\n")
    }
    static func sample(_ reason:String,hidden:Bool,tab:Int) {
        guard let window = bar?.window ?? UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).first(where:{$0.activationState == .foregroundActive})?.windows.first(where:{$0.isKeyWindow}) else { return }
        let frame = bar?.window == nil ? CGRect.zero : bar!.convert(bar!.bounds,to:window)
        var node:UIView? = bar
        var obscured = false
        while let view = node {
            if view.isHidden || view.alpha < 0.01 { obscured = true }
            node = view.superview
        }
        let time = Int(ProcessInfo.processInfo.systemUptime*1000)
        let entry = "\(time) \(reason) tab=\(tab) typing=\(hidden) window=\(window.bounds.size) dock=\(frame) hiddenAncestor=\(obscured) safe=\(window.safeAreaInsets.bottom) guide=\(window.keyboardLayoutGuide.layoutFrame)"
        events.append(entry)
        if events.count > 96 { events.removeFirst(events.count-96) }
    }
    static weak var bar:UIView?
    #if DEBUG
    static let file = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("rotation")
    static func log(_ value:String) {
        guard ProcessInfo.processInfo.arguments.contains("--rotation") else { return }
        let old = (try? String(contentsOf:file,encoding:.utf8)) ?? ""
        try? Data((old+value+"\n").utf8).write(to:file)
    }
    static func run(_ app:AppState) async {
        try? await Task.sleep(nanoseconds:1_000_000_000)
        guard let scene = UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).first,
              let win = scene.windows.first(where:{$0.isKeyWindow}) else { log("no window");return }
        let tokens = [UIResponder.keyboardWillShowNotification,UIResponder.keyboardWillHideNotification,UIResponder.keyboardDidChangeFrameNotification].map { name in
            NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { n in
                let rect = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
                Task { @MainActor in log("\(name.rawValue) \(rect)") }
            }
        }
        defer { tokens.forEach { NotificationCenter.default.removeObserver($0) } }
        var previous = ""
        for _ in 0..<900 {
            try? await Task.sleep(nanoseconds:100_000_000)
            let frame = bar?.window == nil ? CGRect.zero : bar!.convert(bar!.bounds,to:win)
            let current = "tab \(app.selectedTab) window \(win.bounds.size) bar \(frame) keyboard \(win.keyboardLayoutGuide.layoutFrame) bottom \(win.safeAreaInsets.bottom)"
            if current != previous { log(current); previous = current }
        }
        log("finished")
    }
    #endif
}

enum SweepSelection {
    static func range(_ ids:[String], _ original:Set<String>, _ first:String, _ last:String) -> Set<String> {
        guard let a = ids.firstIndex(of:first), let b = ids.firstIndex(of:last) else { return original }
        let span = ids[min(a,b)...max(a,b)]
        return original.contains(first) ? original.subtracting(span) : original.union(span)
    }
}
private struct SweepKey:EnvironmentKey { static let defaultValue:SweepController? = nil }
private extension EnvironmentValues {
    var sweep:SweepController? {
        get { self[SweepKey.self] }
        set { self[SweepKey.self] = newValue }
    }
}
@MainActor private final class SweepController:NSObject,ObservableObject,UIGestureRecognizerDelegate {
    var ids:[String] = []
    var selection:Binding<Set<String>>?
    let cells = NSMapTable<UIView,NSString>.weakToStrongObjects()
    private var original = Set<String>()
    private var first = ""
    private var last = ""
    private var link:CADisplayLink?
    private lazy var press:UIPanGestureRecognizer = {
        let p = UIPanGestureRecognizer(target:self,action:#selector(handle))
        p.maximumNumberOfTouches = 2
        p.delegate = self
        return p
    }()
    func install(_ cell:UIView) {
        var view = cell.superview
        while let v = view {
            if let scroll = v as? UIScrollView {
                if press.view !== scroll {
                    stop()
                    scroll.addGestureRecognizer(press)
                    scroll.panGestureRecognizer.require(toFail:press)
                }
                return
            }
            view = v.superview
        }
    }
    func restore() {
        for case let v as UIView in cells.keyEnumerator() where v.window != nil { install(v); return }
    }
    func stop() {
        link?.invalidate(); link = nil
        press.view?.removeGestureRecognizer(press)
    }
    private func hit(_ point:CGPoint) -> String? {
        guard let host = press.view else { return nil }
        for case let v as UIView in cells.keyEnumerator() where v.window != nil && v.isDescendant(of:host) {
            if v.convert(v.bounds,to:host).contains(point), let key = cells.object(forKey:v) { return key as String }
        }
        return nil
    }
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer)->Bool {
        other !== (press.view as? UIScrollView)?.panGestureRecognizer
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer:UIGestureRecognizer) -> Bool {
        guard let host = press.view, let selection else { return false }
        let delta = press.translation(in:host)
        let now = press.location(in:host)
        let origin = CGPoint(x:now.x-delta.x,y:now.y-delta.y)
        guard let key = hit(origin), ids.contains(key) else { return false }
        if press.numberOfTouches == 1 {
            let list = host is UICollectionView || host is UITableView
            if list {
                guard let marker = cells.keyEnumerator().allObjects.compactMap({ $0 as? UIView }).first(where:{ cells.object(forKey:$0) as String? == key }),
                      origin.x < marker.convert(marker.bounds,to:host).minX + 55 else { return false }
            } else if abs(delta.x) <= abs(delta.y) { return false }
        }
        first = key; last = ""
        original = selection.wrappedValue
        return true
    }
    @objc private func handle() {
        switch press.state {
        case .began:
            selection?.wrappedValue = SweepSelection.range(ids,original,first,first)
            link = CADisplayLink(target:self,selector:#selector(step))
            link?.preferredFramesPerSecond = 60
            link?.add(to:.main,forMode:.common)
            step()
        case .changed: update(false)
        default:
            if press.state == .ended { update(false) }
            link?.invalidate(); link = nil
        }
    }
    @objc private func step() { update(true) }
    private func update(_ advance:Bool) {
        guard let scroll = press.view as? UIScrollView, let selection else { return }
        var p = press.location(in:scroll)
        let lo = -scroll.adjustedContentInset.top
        let hi = scroll.contentSize.height-scroll.bounds.height+scroll.adjustedContentInset.bottom
        let top = scroll.bounds.minY + scroll.adjustedContentInset.top
        let bottom = scroll.bounds.maxY - scroll.adjustedContentInset.bottom
        let delta:CGFloat = p.y < top+44 ? -6 : p.y > bottom-44 ? 6 : 0
        if advance && delta != 0 {
            scroll.contentOffset.y = max(lo,min(hi,scroll.contentOffset.y+delta))
            p.y = max(top+12,min(bottom-12,press.location(in:scroll).y))
        }
        guard let end = hit(p), end != last else { return }
        last = end
        let next = SweepSelection.range(ids,original,first,end)
        if next != selection.wrappedValue { selection.wrappedValue = next }
    }
}
private struct SweepCell:UIViewRepresentable {
    @Environment(\.sweep) private var controller
    let id:String
    final class Marker:UIView {
        weak var owner:SweepController?
        override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { owner?.install(self) } }
        override func layoutSubviews() {
            super.layoutSubviews()
            if window != nil { owner?.install(self) }
        }
    }
    func makeUIView(context:Context) -> Marker { let v = Marker(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v:Marker,context:Context) {
        v.owner?.cells.removeObject(forKey:v)
        v.owner = controller
        controller?.cells.setObject(id as NSString,forKey:v)
        if v.window != nil { controller?.install(v) }
    }
    static func dismantleUIView(_ v:Marker,coordinator:()) { v.owner?.cells.removeObject(forKey:v) }
}
private struct SweepModifier:ViewModifier {
    @StateObject private var controller = SweepController()
    let ids:[String]
    let selection:Binding<Set<String>>
    func body(content:Content) -> some View {
        let _ = configure()
        return content.environment(\.sweep,ids.isEmpty ? nil:controller)
            .onChange(of:ids.isEmpty) { if $0 { controller.stop() } }
            .onDisappear { controller.stop() }
            .onAppear { controller.restore() }
    }
    private func configure() { controller.ids = ids; controller.selection = selection }
}
extension View {
    func sweepCell(_ id:String) -> some View {
        overlay(GeometryReader { geo in
            SweepCell(id:id).frame(width:geo.size.width,height:geo.size.height).allowsHitTesting(false)
        }).id(id)
    }
    func sweep(_ ids:[String],_ selection:Binding<Set<String>>) -> some View {
        modifier(SweepModifier(ids:ids,selection:selection))
    }
    func shelfTitle(_ title:String) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.large)
    }
}
struct PickButton:View {
    @Binding var active:Bool
    @Binding var selection:Set<String>
    var body:some View {
        Button { withAnimation(.easeInOut(duration:0.22)) { selection.removeAll(); active.toggle() } } label:{
            Label(active ? "完成":"选择",systemImage:active ? "checkmark.circle.fill":"checkmark.circle")
        }.labelStyle(.iconOnly).accessibilityIdentifier("pick-mode")
    }
}
struct PickCircle:View {
    let picked:Bool
    var body:some View {
        Image(systemName:picked ? "checkmark.circle.fill":"circle").font(.title2)
            .foregroundStyle(picked ? accentPink:Color.secondary).background(.background,in:Circle()).allowsHitTesting(false)
    }
}
struct PickBar<Actions:View>:View {
    let ids:[String]
    @Binding var selection:Set<String>
    @ViewBuilder let actions:()->Actions
    var body:some View {
        HStack(spacing:16) {
            Menu("已选 \(selection.count)") {
                Button("全选") { selection = Set(ids) }
                Button("反选") { selection = Set(ids).subtracting(selection) }
                Button("取消选择") { selection.removeAll() }
            }
            .accessibilityIdentifier("picked-\(selection.count)")
            Spacer()
            Group { actions() }.disabled(selection.isEmpty).labelStyle(.iconOnly)
        }.padding(.horizontal,20).frame(minHeight:52).glassSurface(Capsule()).padding(8).modifier(DockActions())
    }
}

#if DEBUG
private struct TestShelf:View {
    @EnvironmentObject var library:LibraryStore
    @EnvironmentObject var downloads:DownloadManager
    var body:some View {
        let series = (1...24).map { ["id":String(91000+$0),"name":"Episode \($0)","sort":String($0)] }
        let album = AlbumDetail(dict:["id":"90000","name":"Sample","series":series])
        List {
            NavigationLink("history-test") { HistoryView(shelfMode:true) }
            NavigationLink("chapter-test") { OfflinePicker(album:album) }
            NavigationLink("favorites-test") { FavoritesView() }
            NavigationLink("tasks-test") { DownloadsView(embedded:true) }
        }.onAppear {
            for i in 1...24 {
                let id = String(90000+i)
                if i <= 8 && !downloads.jobs.contains(where:{$0.albumId == id}) {
                    let job = DownloadJob(albumId:id,title:"Task "+id)
                    job.state = .paused; job.phase = "暂停"
                    downloads.jobs.append(job)
                }
                library.saveProgress(albumId:id,chapterId:id,chapterName:"Episode",page:i,albumName:"History \(i)")
                let c = Comic(id:id,name:"Favorite \(i)",author:"Example")
                if !library.isFavorite(id) { library.toggleFavorite(c) }
            }
        }
    }
}
#endif
