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
    private func tab(_ id:Int,_ title:String,_ icon:String) -> some View {
        let active = appState.selectedTab == id
        return Button {
            if id == 1 { appState.goSearch() } else { appState.selectedTab = id }
        } label: {
            VStack(spacing:3) {
                Image(systemName:icon).font(.headline)
                Text(title).font(.caption.weight(.medium))
            }
            .frame(maxWidth:.infinity,minHeight:48)
            .foregroundStyle(active ? tint : Color.primary)
            .background(active ? tint.opacity(0.15) : Color.clear,in:Capsule())
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private var mainTabs: some View {
        TabView(selection:$appState.selectedTab) {
            HomeView().toolbar(.hidden,for:.tabBar).tag(0)
            BookshelfView().toolbar(.hidden,for:.tabBar).tag(2)
            FavoritesView().toolbar(.hidden,for:.tabBar).tag(3)
            SearchView().toolbar(.hidden,for:.tabBar).tag(1)
        }
        .safeAreaInset(edge:.bottom,spacing:0) {
            HStack(spacing:2) {
                tab(0,"首页","house.fill")
                tab(2,"书架","books.vertical.fill")
                tab(3,"个人","person.fill")
                tab(1,"搜索","magnifyingglass")
            }
            .padding(5).frame(maxWidth:480).glassSurface(Capsule())
            .padding(.horizontal,12).padding(.vertical,5)
        }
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
