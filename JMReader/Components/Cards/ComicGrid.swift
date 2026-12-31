// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import UIKit

struct RemoteImage: View {
    let path: String
    var scrambleNum: Int = 0
    var targetWidth: CGFloat = 0
    @State private var image: UIImage?
    @State private var loadedKey=""
    private var key:String { "\(path)#\(scrambleNum)#\(targetWidth)" }

    var body: some View {
        ZStack {
            if let image=(loadedKey==key ? image:nil) ?? ImagePipe.shared.cachedCover(path,scrambleNum,targetWidth) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(Color.white.opacity(0.07))
                    .overlay(ProgressView().tint(.gray))
            }
        }
        .task(id:key) {
            let loaded = await ImagePipe.shared.load(path:path,scrambleNum:scrambleNum,targetWidth:targetWidth)
            if !Task.isCancelled { loadedKey=key; image=loaded }
        }
    }
}

enum CoverLayout {
    static let gutter:CGFloat = LayoutMetrics.gap
    static let margin:CGFloat = LayoutMetrics.margin
    static let row:CGFloat = 16
    static let radius:CGFloat = 10
    static func distinct(_ items:[Comic]) -> [Comic] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }
}
struct AdaptiveCover:View {
    let id:String
    @Environment(\.displayScale) var scale
    static func pixels(_ width:CGFloat,_ scale:CGFloat)->CGFloat { max(128,ceil(width*scale*4/3/128)*128) }
    var body:some View {
        GeometryReader { proxy in
            RemoteImage(path:ImagePipe.coverPath(albumId:id),targetWidth:Self.pixels(proxy.size.width,scale))
                .frame(width:proxy.size.width,height:proxy.size.height).clipped()
        }.allowsHitTesting(false)
    }
}

struct CardAction<Content:View>:View {
    var action:()->Void
    @ViewBuilder var content:()->Content
    var body:some View {
        Button(action:action) {
            content().frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct ComicCell: View {
    let comic: Comic
    var columns: Int = 2
    /// Batch-select mode (favorites): shows a check badge on the cover.
    var selecting: Bool = false
    var selected: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    AdaptiveCover(id:comic.id)
                        .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius:CoverLayout.radius))
                .overlay(alignment: .topLeading) {
                    if !comic.categoryTitle.isEmpty {
                        Text(comic.categoryTitle)
                            .lineLimit(1)
                            .font(.caption2).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.black.opacity(0.55)).foregroundColor(.white)
                            .cornerRadius(5).padding(6)
                            .padding(.trailing, selecting ? 32 : 0)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        CoverSelection(picked:selected)
                    }
                }
            Text(comic.name)
                .font(columns >= 4 ? .caption2 : (columns == 3 ? .caption : .subheadline))
                .fontWeight(.semibold)
                .lineLimit(2,reservesSpace:true).frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.top, 6)
            if columns <= 3 {
                Text(comic.author)
                    .font(.caption2).foregroundColor(.secondary)
                    .lineLimit(1,reservesSpace:true).padding(.top, 3)
            }
        }
    }
}

struct ComicGrid: View {
    @AppStorage("plus.autoGrid") private var autoGrid = true
    let items: [Comic]
    var columnsOverride: Int? = nil
    var applyBlockFilter = false
    var onLastAppear: (() -> Void)? = nil
    var openDetail: ((String) -> Void)? = nil
    /// When set, cells get a "管理收藏夹" context menu (cloud favorites only).
    var folders: [FavFolder] = []
    var onMoveToFolder: ((Comic, String) -> Void)? = nil
    /// Batch-select mode: cells toggle selection instead of navigating.
    var selecting: Bool = false
    var selectedIds: Set<String> = []
    var onToggleSelect: ((Comic) -> Void)? = nil
    var exposed:((String)->Void)? = nil
    var reject:((Comic)->Void)? = nil
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var blockStore: BlockTagStore

    @State private var destination:String?
    @Environment(\.displayScale) private var scale
    var namespace = ""
    var rail:CGFloat? = nil
    var body: some View {
        let cols=columnsOverride ?? appState.gridColumns
        let shown=applyBlockFilter ? blockStore.visible(items):items
        ReaderCollection(items:shown,key:{ namespace+$0.id },columns:columnsOverride == nil && autoGrid ? 0:cols,
                         extra:cols>=4 ? 46:72,horizontal:rail,picking:selecting,selected:selectedIds,
                         tail:onLastAppear,exposure:{ exposed?($0.id) },prefetch:{ comic,w in
            _ = await ImagePipe.shared.load(path:ImagePipe.coverPath(albumId:comic.id),targetWidth:AdaptiveCover.pixels(w,scale),priority:5)
        }) { comic in
            CardAction {
                if selecting { onToggleSelect?(comic) }
                else if let openDetail { openDetail(comic.id) }
                else { destination=comic.id }
            } content:{
                ComicCell(comic:comic,columns:cols,selecting:selecting,selected:selectedIds.contains(namespace+comic.id))
            }
            .accessibilityIdentifier("fav-\(comic.id)")
            .contextMenu {
                if !selecting {
                    if let reject { Button("不感兴趣") { reject(comic) } }
                    if let onMoveToFolder,!folders.isEmpty {
                        Menu("管理收藏夹") {
                            ForEach(folders.filter { $0.id != "0" && !$0.id.hasPrefix("pending-") }) { f in
                                Button(f.name) { onMoveToFolder(comic,f.id) }
                            }
                        }
                    }
                }
            }
        }.padding(.horizontal,CoverLayout.margin)
        .navigationDestination(isPresented:Binding(get:{ destination != nil },set:{ if !$0 { destination=nil } })) {
            if let destination { DetailView(albumId:destination) }
        }
        .task(id: applyBlockFilter ? items.map(\.id).joined(separator: ",") : "") {
            if applyBlockFilter { blockStore.prefetch(items) }
        }
        .onAppear {
            // A whole page filtered away: keep paging so the grid can fill.
            if applyBlockFilter && shown.isEmpty && !items.isEmpty { onLastAppear?() }
        }
    }
}

