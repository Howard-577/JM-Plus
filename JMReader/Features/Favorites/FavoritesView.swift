// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import UIKit

struct FavoritesView: View {
    @ObservedObject private var authors=ShelfAuthors.shared
    var profile = false
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var account: AccountStore
    @EnvironmentObject var blockStore: BlockTagStore
    @EnvironmentObject var downloads: DownloadManager
    @State private var showLogin = false
    @State private var selecting = false
    @State private var selectedIds: Set<String> = []
    @State private var processing = false
    @State private var removeBatch = false
    @State private var movingNew = false
    @State private var batchNote = ""
    @State private var favQuery = ""
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var renaming:FavFolder?
    @State private var editName = ""
    @State private var folderToDelete: FavFolder?
    @AppStorage("jm.favSortUpdate") private var sortUpdate = false
    @AppStorage("plus.private") private var noDisk=false
    @State private var metadata=ComicMetadataService.Result()
    @State private var retry=0
    @State private var serverOrder=FavoriteUpdateOrder()
    private final class FolderCache {
        var orders=[[String]:(Date,FavoriteUpdateOrder)]()
        var offsets=[[String]:ScrollMemory]()
        func position(_ scope:[String])->ScrollMemory {
            if let position=offsets[scope] { return position }
            let position=ScrollMemory()
            offsets[scope]=position
            return position
        }
    }
    @State private var folders=FolderCache()
    @State private var refreshOrder=0
    private var scope:[String] { [account.username ?? "",account.cloudFolderId] }
    private var orderKey:[String] {
        guard !profile,sortUpdate,account.isLoggedIn else { return [] }
        return scope+[String(refreshOrder)]
    }
    @State private var frozenCloud:[Comic]?
    @State private var frozenIDs:[String]?
    @State private var frozenLocal:[Comic]?
    private var dates:[String:Double] { metadata.dates }
    @AppStorage("jm.favSortNewest") private var sortNewest = true

    var body: some View {
        NavigationStack {
            pageActions
            .task(id: account.sessionID) {
                guard !profile else { return }
                let epoch = account.sessionID
                await account.ensureCloudCache()
                guard epoch == account.sessionID, !Task.isCancelled else { return }
                if !sortNewest || sortUpdate { await account.loadAllCloud() }
            }
            .task(id:orderKey) { await loadOrder() }
            .task(id:dateKey) { await loadDates() }
            .onChange(of:selecting) { active in
                frozenCloud=active ? shownCloud:nil
                frozenLocal=active ? shownLocal:nil
                frozenIDs=active ? batchIds:nil
            }
            .onChange(of:account.sessionID) { _ in
                processing = false; selecting=false; selectedIds.removeAll(); metadata = .init()
                frozenCloud=nil; frozenLocal=nil; frozenIDs=nil
            }
            .onChange(of:favQuery) { _ in selectedIds.removeAll() }
            .onChange(of:sortUpdate) { active in if active { Task { await account.loadAllCloud() } } }
            .onChange(of: sortNewest) { isNewest in
                if !isNewest { Task { await account.loadAllCloud() } }
            }
            .onChange(of: account.cloudFolderId) { _ in
                if !sortNewest || sortUpdate { Task { await account.loadAllCloud() } }
            }
        }
    }

    @ViewBuilder private var dateProgress:some View {
        if sortUpdate {
            if account.isLoggedIn {
                HStack(spacing:8) {
                    if serverOrder.scope != scope || serverOrder.loading {
                        ProgressView()
                        Text("正在获取账号收藏更新顺序")
                    } else if serverOrder.failed || account.displayedCloud.contains(where:{ serverOrder.ranks[$0.id]==nil }) {
                        Text("账号更新顺序未取全")
                        Button("重试") { refreshOrder+=1 }
                    }
                }.font(.caption).padding(.horizontal,16)
            }
            HStack(spacing:8) {
                if metadata.done<metadata.total {
                    ProgressView()
                    Text("正在获取本地收藏更新时间 \(metadata.done)/\(metadata.total)")
                } else if metadata.failures>0 {
                    Text("\(metadata.failures) 部作品获取失败")
                    Button("重新尝试") { retry+=1 }
                } else if missingDates { Text("未提供更新时间的本地收藏排在末尾") }
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,16)
        }
    }

    @ViewBuilder private var cloudSection:some View {
        if account.isLoggedIn {
            folderChips.disabled(selecting)
            if favQuery.isEmpty || !shownCloud.isEmpty { sectionTitle("账号收藏") }
            if account.cloudBulkLoading || account.cloudLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在加载收藏 \(account.displayedCloud.count)/\(account.displayedCloudTotal)")
                        .font(.subheadline).foregroundColor(.secondary)
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
            } else if !sortNewest || sortUpdate, account.displayedCloudTotal > 0, !account.displayedCloudFullyLoaded {
                HStack(spacing: 8) {
                    Text("已加载 \(account.displayedCloud.count)/\(account.displayedCloudTotal)，部分页面加载失败")
                        .font(.caption).foregroundColor(.secondary)
                    Button("继续补全") {
                        Task { await account.loadAllCloud() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(appAccent)
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
            if shownCloud.isEmpty {
                if favQuery.isEmpty && !account.cloudLoading && !account.cloudBulkLoading {
                    Text("这个收藏夹还没有收藏").foregroundColor(.secondary).padding(.horizontal,16)
                }
            } else {
                ComicGrid(items: shownCloud,
                          onLastAppear:{ if !selecting { Task { await account.loadCloudPage() } } },
                          folders: account.displayFolders,
                          onMoveToFolder: { comic, fid in
                              Task { await account.moveFavorite(aid: comic.id, toFolder: fid) }
                          },
                          selecting: selecting,
                          selectedIds: selectedIds,
                          onToggleSelect:{ toggle("cloud/"+$0.id) },namespace:"cloud/")
            }
        }
    }

    @ViewBuilder private var localSection:some View {
        if !shownLocal.isEmpty {
            sectionTitle(account.isLoggedIn ? "本地收藏" : "收藏")
            ComicGrid(items: shownLocal,selecting:selecting,selectedIds:selectedIds,
                      onToggleSelect:{ toggle("local/"+$0.id) },namespace:"local/")
        } else if !account.isLoggedIn && favQuery.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "star").font(.largeTitle).foregroundColor(.secondary)
                Text("还没有收藏").foregroundColor(.secondary)
                Text("在作品详情页点击收藏").font(.caption).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 50)
        }
    }

    @ViewBuilder private var pageScroll:some View {
        ShelfPage(query:$favQuery,embeddedSearch:true,
                  noResults:!profile && !favQuery.isEmpty && ShelfEmptyState.noFavorites(
                    local:!shownLocal.isEmpty,cloud:account.isLoggedIn && !shownCloud.isEmpty,
                    loading:account.isLoggedIn && (account.cloudLoading || account.cloudBulkLoading))) {
            VStack(alignment: .leading, spacing: 0) {
                if profile {
                accountHeader
                ProfileStatsCard()
                CheckinCard()
                ReadingStatsCard()
                historyEntry
                RecentStrip()
                if account.isLoggedIn { ServiceTabs().id(Profile.current) }
                } else {
                if !account.isLoggedIn { accountHeader }
                favControls.disabled(selecting)
                dateProgress
                cloudSection
                localSection
                }
            }
            .padding(.bottom, 20)
            .background {
                if !profile { OffsetProbe(memory:folders.position(scope)).id(scope) }
            }
        }
    }

    @ViewBuilder private var pageContent:some View {
        pageScroll
        .safeAreaInset(edge: .bottom) {
            if selecting { batchBar }
        }
        .sweep(profile || processing ? []:batchIds,$selectedIds,mode:$selecting)
        .refreshable { if !profile && account.isLoggedIn && !processing { await account.refreshCurrentFolder(); refreshOrder+=1 } }
        .disabled(processing)
        .overlay { if processing { ProgressView().padding().glassSurface(Circle()) } }
    }

    @ViewBuilder private var pageActions:some View {
        pageContent
        .confirmationDialog("取消所选作品的收藏？",isPresented:$removeBatch,titleVisibility:.visible) {
            Button("取消收藏",role:.destructive) { Task { await updateFavorites(nil) } }
        }
        .alert("批量操作",isPresented:Binding(get:{!batchNote.isEmpty},set:{ if !$0 { batchNote = "" } })) { Button("好") {} } message:{ Text(batchNote) }
        .alert("重命名收藏夹",isPresented:Binding(get:{renaming != nil},set:{if !$0 { renaming = nil }}),presenting:renaming) { item in
            TextField("收藏夹名称",text:$editName)
            Button("保存") { Task { await account.rename(item.id,name:editName) } }
            Button("取消",role:.cancel) {}
        }
        .alert("收藏夹",isPresented:Binding(get:{!account.folderNotice.isEmpty},set:{if !$0 { account.folderNotice = "" }})) {
            Button("好") {}
        } message:{ Text(account.folderNotice) }
        .onChange(of:account.cloudFolderId) { _ in selectedIds.removeAll() }
        .tabMinimizeOnScroll()
        .shelfTitle(profile ? "个人":"我的收藏")
        .toolbar { if !profile { ShelfTools(picking:$selecting,selection:$selectedIds) { EmptyView() } } }
        .shelfAuthors(profile ? []:(account.displayedCloud+library.favorites).filter { $0.author.isEmpty }.map { $0.id },favQuery)
        .withDestinations()
        .sheet(isPresented: $showLogin) { LoginView() }
    }

    @MainActor private func loadOrder() async {
        guard !orderKey.isEmpty else { serverOrder = .init(); return }
        let key=orderKey
        let owner=scope
        let epoch = account.sessionID
        let folder=account.cloudFolderId
        if let (date,order)=folders.orders[key],Date().timeIntervalSince(date)<300 {
            serverOrder=order
            return
        }
        folders.orders=folders.orders.filter { Date().timeIntervalSince($0.value.0)<300 && $0.key.last==key.last }
        serverOrder=FavoriteUpdateOrder(scope:owner,loading:true)
        do {
            let order=try await FavoriteUpdateOrder.fetch(scope:owner) { page in
                let result=try await JMClient.shared.favorites(page:page,folderId:folder,preferSingleHost:true,order:.updated)
                return (result.total,result.items)
            }
            if epoch == account.sessionID && !Task.isCancelled && orderKey==key { folders.orders[key]=(Date(),order); serverOrder=order }
        } catch {
            if epoch == account.sessionID && !Task.isCancelled && orderKey==key { serverOrder=FavoriteUpdateOrder(scope:owner,failed:true) }
        }
    }

    @MainActor private func loadDates() async {
        guard sortUpdate,!profile,!selecting else { return }
        let scope=Profile.current
        let items=library.favorites
        let ids=CoverLayout.distinct(items.filter { $0.updateStamp==nil }).map(\.id)
        await ComicMetadataService.shared.resolve(ids,scope:scope,disk:!noDisk) { result in
            if !Task.isCancelled && !selecting { metadata=result }
        }
    }

    private var historyEntry: some View {
        NavigationLink {
            HistoryView()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundColor(appAccent)
                Text("观看历史").foregroundColor(.primary)
                Spacer()
                if !library.visibleHistory.isEmpty {
                    Text("\(library.visibleHistory.count) 本")
                        .font(.subheadline).foregroundColor(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func matchesQuery(_ c: Comic) -> Bool {
        ShelfMatch.matches(favQuery,c.name,c.id,c.author.isEmpty ? (authors.names[c.id] ?? ""):c.author)
    }

    private var dateKey:[String] {
        guard sortUpdate,!profile,!selecting else { return [] }
        return [account.cloudFolderId,account.username ?? "",String(retry),String(noDisk)] +
            library.favorites.compactMap { $0.updateStamp==nil ? $0.id:nil }
    }
    private var missingDates:Bool {
        library.favorites.contains { $0.updateStamp == nil && dates[$0.id] == nil }
    }
    private var shownCloud: [Comic] {
        if selecting,let frozenCloud { return frozenCloud }
        var r = account.displayedCloud.filter(matchesQuery)
        // Earliest-first always reverses what is loaded: the bulk
        // loader fetches tail-first and publishes per wave, so the
        // head of the reversed partial list is genuinely the earliest
        // favorites. Waiting for full load before reversing showed
        // newest-first under the earliest label and read as scrambled
        // (2026-12-15 report); the progress banner covers the rest.
        if sortUpdate {
            if serverOrder.scope==scope && !serverOrder.ranks.isEmpty {
                return serverOrder.ordered(r,newest:sortNewest)
            }
            return Comic.byUpdate(r,dates:[:],descending:sortNewest)
        }
        if !sortNewest { r.reverse() }
        return r
    }

    private var shownLocal: [Comic] {
        if selecting,let frozenLocal { return frozenLocal }
        if sortUpdate { return Comic.byUpdate(library.favorites.filter(matchesQuery),dates:dates,descending:sortNewest) }
        return library.favorites.filter(matchesQuery).sorted {
            sortNewest ? library.favDate(for: $0) > library.favDate(for: $1)
                       : library.favDate(for: $0) < library.favDate(for: $1)
        }
    }

    private var favControls: some View {
        VStack(spacing:8) {
            ShelfSearch(query:$favQuery)
            HStack(spacing:8) {
            ForEach([false,true],id:\.self) { update in
                Button {
                    if sortUpdate == update { sortNewest.toggle() }
                    else { sortNewest = true; sortUpdate = update }
                } label: {
                    HStack(spacing:2) {
                        Text(update ? "更新时间":"收藏时间")
                        if update == sortUpdate { Image(systemName:sortNewest ? "arrow.down":"arrow.up") }
                    }.font(.caption.weight(.semibold)).fixedSize()
                        .foregroundStyle(update == sortUpdate ? appAccent : Color.secondary)
                        .padding(.horizontal,8).frame(minHeight:44).glassSurface(Capsule(),interactive:true)
                }
            }
            Spacer(minLength:0)
            ColumnButton()
            }
        }
        .padding(.horizontal, 16).padding(.top, 14)
    }

    private func toggle(_ id:String) {
        if !selectedIds.insert(id).inserted { selectedIds.remove(id) }
    }
    private var batchItems:[(String,Comic)] {
        (account.isLoggedIn ? shownCloud:[]).map { ("cloud/"+$0.id,$0) } + shownLocal.map { ("local/"+$0.id,$0) }
    }
    private var batchIds:[String] {
        if selecting,let frozenIDs { return frozenIDs }
        return batchItems.map { $0.0 }
    }
    private var batchBar:some View {
        PickBar(ids:batchIds,selection:$selectedIds) {
            if account.isLoggedIn {
                Menu {
                    ForEach(account.displayFolders.filter { $0.id != "0" },id:\.id) { folder in
                        Button(folder.name) { Task { await updateFavorites(folder.id) } }
                            .disabled(folder.id == account.cloudFolderId || folder.id.hasPrefix("pending-"))
                    }
                    Button("新建并移入") { newFolderName = ""; movingNew = true; showNewFolder = true }
                } label:{ Label("管理收藏夹",systemImage:"folder") }
            }
            Button(action:downloadSelected) { Label("下载",systemImage:"arrow.down.circle") }
            Button(role:.destructive) { removeBatch = true } label:{ Label("取消收藏",systemImage:"star.slash") }
        }
    }
    private func updateFavorites(_ folder:String?) async {
        guard !processing else { return }
        processing = true
        let epoch = account.sessionID
        defer { if epoch == account.sessionID { processing = false } }
        let user = account.username
        for (key,comic) in batchItems where selectedIds.contains(key) {
            guard epoch == account.sessionID, user == account.username else { return }
            do {
                if key.hasPrefix("cloud/") {
                    if let folder {
                        try await account.assign(comic.id,to:folder)
                    } else {
                        try await account.setFavorite(comic,false)

                    }
                } else {
                    guard folder == nil, library.isFavorite(comic.id) else { continue }
                    library.toggleFavorite(comic)
                }
                guard epoch == account.sessionID else { return }
                selectedIds.remove(key)
            } catch { continue }
        }
        guard epoch == account.sessionID else { return }
        frozenCloud=nil; frozenLocal=nil; frozenIDs=nil
        if selectedIds.isEmpty { selecting = false }
        else { batchNote = "未处理 \(selectedIds.count) 本，已保留选择。仅账号收藏可移动，请检查网络或收藏状态。" }
    }

    private func downloadSelected() {
        var seen=Set<String>()
        for (key,comic) in batchItems where selectedIds.contains(key) && seen.insert(comic.id).inserted {
            downloads.enqueue(albumId: comic.id, title: comic.name, category: comic.categoryTitle)
        }
        selecting = false
        selectedIds.removeAll()
    }

    private var folderChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(account.displayFolders) { folder in
                    Button {
                        Task { await account.switchFolder(folder.id) }
                    } label: {
                        Text(folder.name)
                            .font(.subheadline.weight(account.cloudFolderId == folder.id ? .bold : .regular))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(account.cloudFolderId == folder.id ? appAccent : Color.white.opacity(0.08))
                            .foregroundColor(account.cloudFolderId == folder.id ? .white : .primary)
                            .cornerRadius(16)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if folder.id != "0" {
                            Button("重命名") { editName = folder.name; renaming = folder }
                            Button(role: .destructive) { folderToDelete = folder } label: {
                                Label("删除收藏夹", systemImage: "trash")
                            }
                        }
                    }
                }
                Button {
                    movingNew = false
                    newFolderName = ""
                    showNewFolder = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.caption.weight(.bold))
                        Text("新建").font(.subheadline)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.white.opacity(0.08))
                    .foregroundColor(appAccent)
                    .cornerRadius(16)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 12)
        .alert("新建收藏夹", isPresented: $showNewFolder) {
            TextField("收藏夹名称", text: $newFolderName)
            Button("创建") { Task {
                let name = newFolderName.trimmingCharacters(in:.whitespacesAndNewlines)
                let before = Set(account.displayFolders.map(\.id))
                await account.createFolder(name:name)
                if movingNew {
                    if let folder = account.displayFolders.first(where:{ $0.name == name && !before.contains($0.id) && !$0.id.hasPrefix("pending-") }) {
                        await updateFavorites(folder.id)
                    } else { batchNote = "暂未确认新收藏夹，未移动作品" }
                }
            } }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("删除收藏夹「\(folderToDelete?.name ?? "")」？",
                            isPresented: Binding(get: { folderToDelete != nil },
                                                 set: { if !$0 { folderToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let f = folderToDelete { Task { await account.deleteFolder(id: f.id) } }
                folderToDelete = nil
            }
            Button("取消", role: .cancel) { folderToDelete = nil }
        }
    }

    private var accountHeader: some View {
        HStack(spacing: 10) {
            NavigationLink { AccountTools() } label: {
                MemberPortrait(filename: account.portrait,
                               fallback: account.isLoggedIn ? "person.circle.fill" : "person.circle",
                               diameter: 22)
                    .foregroundColor(account.isLoggedIn ? appAccent : .secondary)
            }.accessibilityLabel("账号信息")
            if account.isLoggedIn {
                Text(account.username ?? "").font(.headline)
                Spacer()
                Button("注销") { account.signOut() }.font(.subheadline)
            } else {
                Text("未登录").font(.headline)
                Spacer()
                Button("登录同步收藏") { showLogin = true }
                    .font(.subheadline).fontWeight(.semibold)
                    .foregroundColor(appAccent)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06))
        .cornerRadius(12)
        .padding(.horizontal, CoverLayout.margin).padding(.top, 12)
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.headline)
            .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, CoverLayout.gutter)
    }

}

// MARK: - detail

