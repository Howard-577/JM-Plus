// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import UIKit

struct DetailView: View {
    var onRead:((ReaderRoute)->Void)? = nil
    private func startReading(_ target:ReaderRoute) {
        if let onRead { onRead(target) } else { readerRoute = target }
    }
    let albumId: String
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var account: AccountStore
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var blockStore: BlockTagStore
    @Environment(\.dismiss) private var dismiss
    @State private var detail: AlbumDetail?
    @State private var loadFailed = false
    @State private var cloudFav: Bool = false
    @State private var favBusy = false
    @State private var favAlert: String?
    @State private var tagsExpanded = false
    @State private var idCopied = false
    /// The reader is presented as a full-screen cover, NOT pushed onto the
    /// navigation stack: on iOS 27.3 pushing it from a deep stack left the
    /// stack's visual order one step behind (the reader ran underneath the
    /// detail/author views and only surfaced after they were popped).
    @State private var readerRoute: ReaderRoute?
    @Namespace private var coverSource
    @State private var showingCover = false
    @State private var originalCover: UIImage?

    private var asComic: Comic? {
        guard let d = detail else { return nil }
        return Comic(id: d.id, name: d.name, author: d.authors.first ?? "",categoryTitle:d.categoryTitle)
    }

    private var isFav: Bool {
        account.isLoggedIn ? cloudFav : (asComic.map { library.isFavorite($0.id) } ?? false)
    }

    @State private var section = 1
    @State private var downloadOptions = false
    private func overview(_ d:AlbumDetail) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.center,spacing:0) {
                header(d)
                VStack(alignment:.leading,spacing:2) {
                        Text(d.name).font(.title3).fontWeight(.bold)
                            .padding(.horizontal, 16).padding(.top, 12)
                        if !d.authors.isEmpty {
                            authorRow(d)
                        }
                        HStack(spacing: 5) {
                            Button {
                                UIPasteboard.general.string = d.id
                                withAnimation { idCopied = true }
                                Task {
                                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                                    withAnimation { idCopied = false }
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text("ID \(d.id)")
                                    Image(systemName: idCopied ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 9))
                                    if idCopied { Text("已复制") }
                                }
                                .font(.caption).foregroundColor(appAccent)
                            }
                            .buttonStyle(.plain)
                            Text("· \(metaLine(d))").font(.caption).foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 16).padding(.top, 5)
                }
            }.padding(.leading,16)
            if onRead == nil { readButton(d).padding(.bottom,6) }
            HStack {
                if account.isLoggedIn { TrackingButton(id:d.id) }
                Spacer()
                Button { downloadOptions = true } label: { Label("下载",systemImage:"arrow.down.circle") }.accessibilityIdentifier("detail-download")
            }.font(.subheadline.weight(.medium)).padding(14)
            .glassSurface(Capsule()).padding(.horizontal)
        }.padding(.vertical,12)
        .fullScreenCover(isPresented:$downloadOptions) {
            NavigationStack {
                VStack {
                    downloadButton(d)
                    OfflinePicker(album:d)
                        .interactiveDismissDisabled(true)
                }
            }
        }
    }

    private func sections(_ d:AlbumDetail) -> some View {
        VStack(spacing:12) {
            if onRead == nil {
            Picker("作品信息",selection:$section) {
                Text("简介").tag(0)
                Text("目录").tag(1)
                Text("评论").tag(2)
            }.pickerStyle(.segmented).padding(.horizontal,CoverLayout.margin)
            }
            if section == 0 || onRead != nil {
                DockScroll {
                    VStack(alignment:.leading) {
                        if !d.tags.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                FlowChips(items: tagsExpanded ? d.tags : Array(d.tags.prefix(8)),
                                          actionTitle: "屏蔽此标签",
                                          onAction: { blockStore.add($0) }) { appState.requestSearch($0,scope:3) }
                                if d.tags.count > 8 {
                                    Button { withAnimation { tagsExpanded.toggle() } } label: {
                                        Text(tagsExpanded ? "收起标签" : "展开全部 \(d.tags.count) 个标签")
                                            .font(.caption.weight(.semibold)).foregroundColor(appAccent)
                                    }
                                }
                            }
                            .padding(.horizontal, 16).padding(.top, 12)
                        }
                        Text(d.description.isEmpty ? "暂无简介" : d.description).padding()
                    }
                }
            } else if section == 1 {
                ChapterDirectory(chapters:d.chapters,current:library.progressFor(albumId:d.id)?.chapterId,single:d.single) { ch in
                    let pos = library.progressFor(albumId:d.id)
                    startReading(ReaderRoute(albumId:d.id,albumName:d.name,chapters:d.chapters,startChapterId:ch.id,
                        startPage:pos?.chapterId == ch.id ? pos?.page ?? 0 : 0))
                }
            } else {
                CommentsView(albumId:d.id,chapterIDs:d.chapters.map(\.id))
            }
        }
    }

    var body: some View {
        Group {
            if let d = detail {
                GeometryReader { g in
                    if g.size.width > 900 && g.size.width > g.size.height {
                        HStack(alignment:.top) {
                            DockScroll { overview(d) }.frame(width:max(370,g.size.width*0.36))
                            Divider()
                            sections(d)
                        }
                    } else {
                        VStack(spacing:16) {
                            ScrollView { overview(d) }.frame(height:min(onRead == nil ? 330 : 225,g.size.height*0.52))
                            sections(d)
                        }
                    }
                }
            } else if loadFailed {
                VStack(spacing: 12) {
                    Text("加载失败").font(.headline)
                    Button("重试") { Task { await load() } }
                }
            } else {
                ProgressView("加载中…")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if asComic != nil {
                    Button {
                        if isFav && account.isLoggedIn { justAdded = false; manage = true }
                        else { Task { await toggleFav() } }
                    } label:{ Label(isFav ? "管理收藏":"收藏",systemImage:isFav ? "star.fill":"star") }
                    .disabled(favBusy).popover(isPresented:$manage) { folderPanel }
                }
            }
            ToolbarItem(placement:.topBarTrailing) {
                if let d = detail { ShareLink(item:"JM" + d.id) }
            }
        }
        .swipeAnywhereBack { dismiss() }
        .fullScreenCover(isPresented:$showingCover) {
            if let d = detail {
                DetailCover(albumID:d.id,source:coverSource,showing:$showingCover,expanded:true,image:$originalCover)
            }
        }
        .fullScreenCover(item: $readerRoute) { route in
            ReaderView(route: route)
        }
        .alert("提示", isPresented: Binding(
            get: { favAlert != nil },
            set: { if !$0 { favAlert = nil } })) {
            Button("好", role: .cancel) { favAlert = nil }
        } message: {
            Text(favAlert ?? "")
        }
        .task { if detail == nil { await load() } }
            }

    /// Favorite failure wording: an expired login (401 / 「請先登入會員」)
    /// gets its own message so the user knows to sign in again instead
    /// of tapping a star that silently does nothing.
    private func favErrorMessage(_ error: Error) -> String {
        if let e = error as? JMError {
            switch e {
            case .http(401):
                return "登录已失效，请重新登录"
            case .server(let msg) where msg.contains("登") || msg.contains("會員") || msg.contains("会员"):
                return "登录已失效，请重新登录"
            default:
                break
            }
        }
        return "收藏失败，请重试"
    }

    @State private var manage = false
    @State private var justAdded = false
    @State private var memberships = Set<String>()
    @State private var checked = Set<String>()
    @State private var newFolder = ""
    @State private var creating = false
    @State private var issue = ""
    private var folderPanel:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(justAdded ? "已加入默认收藏":"管理收藏").font(.headline)
            Divider()
            ScrollView {
                VStack(alignment:.leading) {
                    ForEach(account.displayFolders.filter { $0.id != "0" && !$0.id.hasPrefix("pending-") }) { folder in
                        Button { Task { await assign(folder.id) } } label:{
                            HStack {
                                Label(folder.name,systemImage:"folder"); Spacer()
                                if memberships.contains(folder.id) { Image(systemName:"checkmark") }
                                else if !checked.contains(folder.id) { ProgressView() }
                            }.frame(minHeight:44)
                        }.disabled(memberships.contains(folder.id))
                    }
                    Button { newFolder = ""; creating = true } label:{ Label("新建收藏夹",systemImage:"plus").frame(minHeight:44) }
                }
            }.frame(maxHeight:250)
            if !issue.isEmpty { Text(issue).font(.caption) }
            Divider()
            Button(role:.destructive) { Task { await toggleFav() } } label:{ Label("取消收藏",systemImage:"star.slash").frame(minHeight:44) }
        }.padding().frame(width:310).disabled(favBusy)
        .alert("新建收藏夹",isPresented:$creating) {
            TextField("名称",text:$newFolder)
            Button("创建并归类") { Task {
                let name = newFolder.trimmingCharacters(in:.whitespacesAndNewlines)
                let prior = Set(account.displayFolders.map(\.id))
                await account.createFolder(name:name)
                if let f = account.displayFolders.first(where:{ $0.name == name && !prior.contains($0.id) && !$0.id.hasPrefix("pending-") }) { await assign(f.id) }
                else { issue = "暂未确认新收藏夹" }
            } }
            Button("取消",role:.cancel) {}
        }.task {
            memberships = []; checked = []; issue = ""
            await account.refreshFolderList()
            for folder in account.displayFolders where folder.id != "0" && !folder.id.hasPrefix("pending-") {
                guard !Task.isCancelled else { return }
                do { if try await account.membership(albumId,in:folder.id) { memberships.insert(folder.id) } }
                catch { issue = "部分归属暂未确认" }
                checked.insert(folder.id)
            }
        }
    }
    private func assign(_ id:String) async {
        guard !favBusy else { return }
        favBusy = true; defer { favBusy = false }
        do { try await account.assign(albumId,to:id); manage = false }
        catch { issue = "暂未确认归类结果，请刷新" }
    }
    private func toggleFav() async {
        guard let comic = asComic,!favBusy else { return }
        guard account.isLoggedIn else { library.toggleFavorite(comic); return }
        favBusy = true; defer { favBusy = false }
        let desired = !cloudFav
        do {
            try await account.setFavorite(comic,desired)
            cloudFav = desired
            justAdded = desired
            manage = desired
        } catch {
            if manage { issue = "暂未确认收藏状态" }
            else { favAlert = favErrorMessage(error) }
        }
    }

    private func header(_ d: AlbumDetail) -> some View {
        DetailCover(albumID:d.id,source:coverSource,showing:$showingCover,expanded:false,image:$originalCover).id(d.id)
    }

    private func authorRow(_ d: AlbumDetail) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text("作者").font(.caption).foregroundColor(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(d.authors, id: \.self) { a in
                        Button {
                            appState.requestSearch(a,scope:2)
                        } label: {
                            Text(a)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(appAccent)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(appAccent.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) { blockStore.addAuthor(a) } label: {
                                Label("屏蔽该作者", systemImage: "eye.slash")
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 7)
    }

    private func metaLine(_ d: AlbumDetail) -> String {
        var parts: [String] = []
        if !d.totalViews.isEmpty { parts.append("浏览 \(d.totalViews)") }
        if !d.likes.isEmpty { parts.append("点赞 \(d.likes)") }
        if d.chapters.isEmpty { parts.append("共 \(d.totalPhotos) 页") }
        else { parts.append("共 \(d.chapters.count) 话") }
        return parts.joined(separator: " · ")
    }

    private func readButton(_ d: AlbumDetail) -> some View {
        let prog = library.progressFor(albumId: d.id)
        let targetChapter = prog?.chapterId ?? d.firstChapterId
        let targetPage = (prog != nil && prog!.chapterId == targetChapter) ? prog!.page : 0
        let route = ReaderRoute(albumId: d.id, albumName: d.name, chapters: d.chapters,
                                startChapterId: targetChapter, startPage: targetPage,single:d.single)
        return Button { startReading(route) } label: {
            Text(prog.map { "继续阅读 · "+$0.progressLabel } ?? "开始阅读")
                .font(.headline).foregroundColor(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 13)
                .background(appAccent).cornerRadius(12)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.top, 16)
    }

    @ViewBuilder
    private func downloadButton(_ d: AlbumDetail) -> some View {
        if downloads.store.record(for: d.id) != nil {
            Label("已下载，可在「文件」App 里打开", systemImage: "checkmark.circle.fill")
                .font(.subheadline).foregroundColor(.green)
                .padding(.horizontal, 16).padding(.top, 12)
        } else if let job = downloads.job(for: d.id) {
            DownloadProgressStrip(job: job)
                .padding(.horizontal, 16).padding(.top, 14)
        } else {
            Button {
                downloads.enqueue(albumId: d.id, title: d.name, category: d.categoryTitle)
            } label: {
                Label("下载整本 PDF", systemImage: "arrow.down.circle")
                    .font(.headline).foregroundColor(appAccent)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(Color.white.opacity(0.08)).cornerRadius(12)
            }
            .padding(.horizontal, 16).padding(.top, 10)
        }
    }

    private func load() async {
        loadFailed = false
        #if DEBUG
        if albumId.hasPrefix("900") && ProcessInfo.processInfo.arguments.contains("--sweep-test") {
            let series=(1...24).map { ["id":String(91000+$0),"name":"Episode \($0)","sort":String($0)] }
            detail=AlbumDetail(dict:["id":albumId,"name":"Sample","series":series])
            return
        }
        #endif
        do {
            // Overall cap: if the album call has not answered in 20 s (a dead
            // or stalled line can otherwise spin on the loading view for
            // minutes), surface the failure state with its retry button.
            let profile=library.activeProfile
            let context = ImagePipe.shared.privacyContext
            let persist = !PrivateMode.enabled
            let d = try await withThrowingTaskGroup(of: AlbumDetail.self) { group in
                group.addTask { try await JMClient.shared.album(id: albumId) }
                group.addTask {
                    try await Task.sleep(nanoseconds: 20_000_000_000)
                    throw JMError.badResponse
                }
                let first = try await group.next()!
                group.cancelAll()
                return first
            }
            guard profile == library.activeProfile, !Task.isCancelled else { return }
            detail = d
            cloudFav = d.isFavorite
            guard persist, !PrivateMode.enabled, context == ImagePipe.shared.privacyContext else { return }
            if let comic=asComic,!comic.categoryTitle.isEmpty {
                library.fillFavoriteCategory(comic)
                account.fillFavoriteCategories([comic])
            }
            if let entry=library.progressFor(albumId:d.id) {
                library.enrich(d.id,chapter:entry.chapterId,profile:profile,title:d.name,
                               episode:.directory(d.chapters,id:entry.chapterId,flag:d.single))
            }
            blockStore.remember(albumId: d.id, tags: d.tags, authors: d.authors)
            if d.isFavorite { account.clearRemovedFav(d.id) }
        } catch { loadFailed = true }
    }
}

