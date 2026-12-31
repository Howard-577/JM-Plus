// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI

enum AppBrand {
    private static func value(_ key:String)->String { Bundle.main.object(forInfoDictionaryKey:key) as? String ?? "" }
    static let name=value("CFBundleDisplayName")
    static let version=name+" · "+value("CFBundleShortVersionString")
    static let build=version+" ("+value("CFBundleVersion")+")"
}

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
            if ProcessInfo.processInfo.arguments.contains("--verify-upgrade") {
                Text(AppBrand.name).task {
                    var failures = [String]()
                    if !(AppBrand.build=="JM+ · 0.12.0 (129)") { failures.append("version") }
                    if !(library.progressFor(albumId:"90011")?.page==11) { failures.append("progress") }
                    if !(library.isFavorite("90011") && library.journal.marks.count==500) { failures.append("favorites-marks") }
                    if !(UserDefaults.standard.integer(forKey:"plus.appearance")==1) { failures.append("appearance") }
                    if ProcessInfo.processInfo.arguments.contains("from-126") || ProcessInfo.processInfo.arguments.contains("from-127") {
                        if !(library.favorites.first { $0.id == "90011" }?.categoryTitle == "fixture-category") { failures.append("category") }
                        if !(library.journal.marks.allSatisfy { $0.note == "fixture-note" }) { failures.append("note") }
                        if !(OfflineLibrary.shared.rows.contains { $0.id == "90011" && $0.pages == ["a.png"] }) { failures.append("offline") }
                    }
                    let file=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("upgrade-result")
                    let result = failures.isEmpty ? "OK" : failures.joined(separator:",")
                    try! Data(result.utf8).write(to:file,options:.atomic)
                }
            } else if ProcessInfo.processInfo.arguments.contains("--plus-smoke") {
                Text(AppBrand.name).task { await SmokeCheck.run() }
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
    private var tint:Color { appAccent }
    private var mainTabs: some View {
        ReaderTabs(tint:tint)
        .tint(tint)
        .preferredColorScheme(appearance == 1 ? .dark : appearance == 0 ? .light : nil)
            .background(PrivacyManager())
            .task { _ = LineManager.shared; OfflineLibrary.shared.resumeAll() }

            .onChange(of:account.sessionID) { _ in
                blockStore.discardPrivateFilters()
                ImagePipe.shared.resetPrivacyContext()
            }
            .onChange(of:account.username) { _ in
                library.switchUser(Profile.current)
                history.switchUser(Profile.current)
            }
            .onChange(of:localProfile) { _ in
                blockStore.discardPrivateFilters()
                ImagePipe.shared.resetPrivacyContext()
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
            .background(GeometryReader { proxy in
                Color.clear.task(id:proxy.size) {
                    if ProcessInfo.processInfo.arguments.contains("--rotation") {
                        let end = CGRect(x:0,y:proxy.size.height,width:proxy.size.width,height:0)
                        for event in [UIResponder.keyboardWillShowNotification,UIResponder.keyboardDidChangeFrameNotification] {
                            NotificationCenter.default.post(name:event,object:nil,userInfo:[UIResponder.keyboardFrameEndUserInfoKey:end])
                        }
                        RotationCheck.log("replay empty frame \(end)")
                    }
                }
            })
            #endif
            .background(KeyboardObserver(hidden:$typing).allowsHitTesting(false))
            .environment(\.dockSpace,typing ? 0 : dockHeight+16)
            .overlay(alignment:.bottom) {
                if !typing { dock.background(GeometryReader { proxy in
                    #if DEBUG
                    DockProbe()
                    #endif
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
                                }.foregroundStyle(choice == i ? appAccent : Color.primary)
                            }
                        }
                        Toggle("自动签到",isOn:$checkIn)
                        Text(AppBrand.build).foregroundStyle(.secondary)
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

 #if DEBUG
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
    static weak var bar:UIView?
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
}
#endif

#if DEBUG
private struct TestShelf:View {
    @EnvironmentObject var library:LibraryStore
    @EnvironmentObject var downloads:DownloadManager
    var body:some View {
        List {
            if ProcessInfo.processInfo.arguments.contains("--editor-test") {
                NavigationLink("reader-test") {
                    ReaderView(route:ReaderRoute(albumId:"927",albumName:"Fixture",chapters:[],
                                                 startChapterId:"927",startPage:0,offline:true))
                }
            }
            NavigationLink("offline-test") { OfflineShelf() }
            NavigationLink("local-test") { BookshelfView(segment:2) }
            NavigationLink("bookmark-test") { BookmarkCenter() }
            NavigationLink("history-test") { HistoryView(shelfMode:true) }
            NavigationLink("chapter-test") { DetailView(albumId:"90000") }
            NavigationLink("favorites-test") { FavoritesView() }
            NavigationLink("marks-test") { MarkList(album:"90001") { _ in } }
            NavigationLink("tasks-test") { DownloadsView(embedded:true) }
        }.onAppear {
            if ProcessInfo.processInfo.arguments.contains("--editor-test") { OfflineLibrary.shared.installReaderFixture() }
            if library.journal.marks.isEmpty {
                library.updateJournal { journal in
                    journal.marks=(0..<500).map { i in
                        let point=ReadingPoint(chapter:"90001",page:i,file:"\(i).jpg",fraction:0.25)
                        return PageMark(album:"90001",title:"Test",chapterName:"Test",order:0,point:point,offline:true)
                    }
                }
            }
            for i in 1...24 {
                let id = String(90000+i)
                if i <= 8 && !downloads.jobs.contains(where:{$0.albumId == id}) {
                    let job = DownloadJob(albumId:id,title:"Task "+id)
                    job.state = .paused; job.phase = "暂停"
                    downloads.jobs.append(job)
                }
                let title="History \(i)"
                let episode=Episode(number:1,count:12,single:false,name:title)
                library.saveProgress(albumId:id,chapterId:id,chapterName:title,page:i,albumName:title,episode:episode)
                let c = Comic(id:id,name:"Favorite \(i)",author:"Example")
                if !library.isFavorite(id) { library.toggleFavorite(c) }
            }
        }
    }
}
#endif
