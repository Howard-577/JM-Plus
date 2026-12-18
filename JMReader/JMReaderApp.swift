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
    @AppStorage("plus.theme") var theme = 0

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--plus-smoke") {
                Text("JMReader Plus").task { SmokeCheck.run() }
            } else { mainTabs }
            #else
            mainTabs
            #endif
        }
    }

    @AppStorage("plus.appearance") private var appearance = -1
    private var tint: Color { PlusSettings.colors.indices.contains(theme) ? PlusSettings.colors[theme] : .accentColor }
    private var mainTabs: some View {
        ReaderTabs(tint:tint)
        .tint(tint)
        .preferredColorScheme(appearance == 1 || (appearance == -1 && theme == 7) ? .dark : appearance == 0 ? .light : nil)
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

private struct ReaderTabs: View {
    @EnvironmentObject private var app:AppState
    @Environment(\.accessibilityReduceMotion) private var reduce
    @GestureState private var dragX:CGFloat? = nil
    @State private var entrance:CGFloat = 0
    @State private var last = 2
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

    var body:some View {
        TabView(selection:$app.selectedTab) {
            ShelfHub().toolbar(.hidden,for:.tabBar).tag(2)
            SearchView().toolbar(.hidden,for:.tabBar).tag(1)
            HomeView().toolbar(.hidden,for:.tabBar).tag(0)
            FavoritesView(profile:true).toolbar(.hidden,for:.tabBar).tag(3)
            SettingsHub().toolbar(.hidden,for:.tabBar).tag(4)
        }
        .offset(x:entrance).opacity(entrance == 0 ? 1 : 0.8)
        .onChange(of:index) { i in
            defer { last = i }
            guard !reduce else { return }
            entrance = i > last ? 26 : -26
            DispatchQueue.main.async { withAnimation(.easeOut(duration:0.22)) { entrance = 0 } }
        }
        .safeAreaInset(edge:.bottom,spacing:0) { dock }
    }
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
    private let names = ["外观、网络与隐私","漫画阅读","线路设置","存储空间","屏蔽标签与作者","备份与恢复","账号与身份"]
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
                        Text("JMReader Plus · 0.5.0").foregroundStyle(.secondary)
                    }.frame(width:270)
                    Divider()
                    NavigationStack { panel.withDestinations() }.id(choice)
                }
            } else {
                NavigationStack { SettingsView().withDestinations() }
            }
        }
    }
}
