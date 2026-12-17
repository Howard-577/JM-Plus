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

    private var mainTabs: some View {
            TabView(selection: $appState.selectedTab) {
                HomeView()
                    .tabItem { Label("首页", systemImage: "house.fill") }
                    .tag(0)
                BookshelfView()
                    .tabItem { Label("书架", systemImage: "books.vertical.fill") }
                    .tag(2)
                FavoritesView()
                    .tabItem { Label("个人", systemImage: "person.fill") }
                    .tag(3)
                SearchView()
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                    .tag(1)
            }
            .tint(PlusSettings.colors[theme])
            .preferredColorScheme(theme == 7 ? .dark : nil)
            .background(PrivacyManager())
            .task { _ = LineManager.shared; OfflineLibrary.shared.resumeAll() }
            .tabMinimizeOnScroll()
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
