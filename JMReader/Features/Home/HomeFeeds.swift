// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI

struct WeekIssue:Identifiable,Hashable {
    let id:String
    let label:String
}
enum FeedOrder:String,CaseIterable {
    case latest="new",liked="tf",all="mv",month="mv_m"
    var title:String {
        switch self {
        case .latest:return "最新"
        case .liked:return "最多爱心"
        case .all:return "总排名"
        case .month:return "月排名"
        }
    }
}

enum FeedKey:Hashable {
    case latest,category(String,FeedOrder),ai(FeedOrder),issue(String,String)
    func fetch(_ page:Int) async throws -> (Int,[Comic]) {
        let client=JMClient.shared
        switch self {
        case .latest:return (Int.max,try await client.latest(page:page-1))
        case let .category(slug,order):
            let res=try await client.categoryFilter(slug:slug,page:page,order:order.rawValue)
            return (res.total,res.items)
        case .ai(let order):
            let res=try await client.search(query:"AI生成",page:page,order:order == .latest ? "mr":order.rawValue)
            return (res.total,res.items)
        case let .issue(id,kind):
            let res=try await client.issue(id,kind:kind,page:page)
            return (res.total,res.items)
        }
    }
}

@MainActor final class FeedCache:ObservableObject {
    private var pages=[FeedKey:FeedPage]()
    func page(_ key:FeedKey)->FeedPage {
        if let page=pages[key] { return page }
        let page=FeedPage(key)
        pages[key]=page
        return page
    }
    func trim(keeping current:FeedKey?) {
        pages=pages.filter { $0.key==current || $0.value.loading }
    }
}

@MainActor final class FeedPage:ObservableObject {
    let key:FeedKey
    let position=ScrollMemory()
    @Published private(set) var items=[Comic]()
    @Published private(set) var failed=false
    @Published private(set) var loading=false
    private var page=0
    private var consumed=0
    private var ended=false
    private var refreshed=Date.distantPast
    init(_ key:FeedKey) { self.key=key }

    func appear(_ blocks:BlockTagStore) async {
        if Date().timeIntervalSince(refreshed)>600 {
            await load(blocks,reset:page==0 || items.isEmpty,checking:page>0 && !items.isEmpty)
        }
    }
    func load(_ blocks:BlockTagStore,reset:Bool=false,checking:Bool=false) async {
        guard !loading,reset || checking || !ended else { return }
        loading=true
        failed=false
        defer { loading=false }
        do {
            var p=reset || checking ? 0:page
            var count=reset || checking ? 0:consumed
            for _ in 0..<10 {
                let (total,raw)=try await key.fetch(p+1)
                if checking {
                    guard !raw.isEmpty else { failed=true; return }
                    let fresh=await blocks.gatedVisible(raw)
                    if fresh != Array(items.prefix(fresh.count)) {
                        items=CoverLayout.distinct(fresh+items)
                    }
                    refreshed=Date()
                    return
                }
                if raw.isEmpty {
                    if p==0 && !items.isEmpty { failed=true; return }
                    ended=true; refreshed=Date()
                    return
                }
                let gated=await blocks.gatedVisible(raw)
                let combined=CoverLayout.distinct((reset ? []:items)+gated)
                p+=1; count+=raw.count
                page=p; consumed=count
                ended=(total>0 && count>=total) || (!reset && !gated.isEmpty && combined.count==items.count)
                refreshed=Date()
                if items != combined { items=combined }
                if ended || !gated.isEmpty { return }
            }
            failed=true
        } catch { failed=true }
    }
}

// Track only offsets for detached screens. No hidden collection views are retained.
final class ScrollMemory {
    var offset:CGFloat=0
}
struct OffsetProbe:UIViewRepresentable {
    let memory:ScrollMemory
    final class Marker:UIView {
        var memory:ScrollMemory?
        weak var scroll:UIScrollView?
        var observation:NSKeyValueObservation?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            observation=nil
            guard window != nil else { return }
            var parent=superview
            while let view=parent,!(view is UIScrollView) { parent=view.superview }
            guard let scroll=parent as? UIScrollView,let memory else { return }
            self.scroll=scroll
            DispatchQueue.main.async { [weak self,weak scroll] in
                guard let self,let scroll,self.window != nil,self.scroll===scroll else { return }
                scroll.layoutIfNeeded()
                let top=scroll.adjustedContentInset.top
                let end=max(-top,scroll.contentSize.height-scroll.bounds.height+scroll.adjustedContentInset.bottom)
                if !scroll.isDragging { scroll.contentOffset.y=min(end,memory.offset-top) }
                self.observation=scroll.observe(\.contentOffset,options:[.new]) { view,_ in
                    MainActor.assumeIsolated {
                        if view.window != nil { memory.offset=max(0,view.contentOffset.y+view.adjustedContentInset.top) }
                    }
                }
            }
        }
    }
    func makeUIView(context:Context)->Marker { let v=Marker();v.memory=memory;v.isUserInteractionEnabled=false;return v }
    func updateUIView(_ view:Marker,context:Context) {}
}

struct FeedView:View {
    @ObservedObject var feed:FeedPage
    @EnvironmentObject var blocks:BlockTagStore
    var refreshIssues:() async ->Void
    var body:some View {
        DockScroll {
            VStack(spacing:0) {
                ComicGrid(items:feed.items,applyBlockFilter:true) {
                    if !feed.failed { Task { await feed.load(blocks) } }
                }.padding(.top,8)
                if feed.loading && feed.items.isEmpty { ProgressView().padding() }
                if !feed.loading && (feed.failed || feed.items.isEmpty) {
                    Button(feed.failed ? "加载失败，点此重试":"暂无内容，点此刷新") {
                        Task { await refreshIssues(); await feed.load(blocks,reset:feed.items.isEmpty) }
                    }.padding()
                }
            }.background(OffsetProbe(memory:feed.position))
        }
        .refreshable { await refreshIssues(); await feed.load(blocks,reset:true) }
        .onAppear { Task { await feed.appear(blocks) } }
    }
}
