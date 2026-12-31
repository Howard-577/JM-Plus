// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import UIKit

// Native, self-sizing collection list. Only visible rows create SwiftUI content.
// Navigation and sheet bindings remain on the containing page.
struct ReaderList<Row:View>:UIViewRepresentable {
    let ids:[String]
    var mode:Binding<Bool>?=nil
    private var picking:Bool { mode?.wrappedValue == true }
    var selection:Binding<Set<String>>?=nil
    var excluded=Set<String>()
    var removeTitle="删除"
    var remove:((Int)->Void)?=nil
    var reload:(() async->Void)?=nil
    var padding:CGFloat=LayoutMetrics.margin
    var rowHeight:CGFloat?=nil
    @ViewBuilder var row:(Int)->Row
    @Environment(\.dockSpace) var dock
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    func makeUIView(context:Context)->NativeRows { NativeRows() }
    func updateUIView(_ view:NativeRows,context:Context) {
        view.contentInset.bottom=dock
        view.verticalScrollIndicatorInsets.bottom=dock
        view.install(ids:ids,mode:mode,selection:selection,excluded:excluded,
                     removeTitle:removeTitle,remove:remove,reload:reload) { i in
            let id=ids[i]
            let enabled=picking && !excluded.contains(id)
            let checked=selection?.wrappedValue.contains(id) == true
            return AnyView(HStack(spacing:0) {
                if enabled {
                    PickCircle(picked:checked).frame(width:44)
                        .transition(.move(edge:.leading).combined(with:.opacity))
                }
                row(i).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                    .allowsHitTesting(!enabled)
            }
            .padding(.horizontal,padding).padding(.vertical,rowHeight != nil || padding==0 ? 0:6)
            .frame(height:rowHeight)
            .contentShape(Rectangle())
            .overlay {
                if enabled,let selection {
                    Button {
                        var next=selection.wrappedValue
                        if !next.insert(id).inserted { next.remove(id) }
                        selection.wrappedValue=next
                    } label:{ Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel(checked ? "取消选择":"选择")
                }
            }
            .animation(reduceMotion ? nil:.easeInOut(duration:0.22),value:enabled)
            .environment(\.colorScheme,scheme))
        }
    }
    static func dismantleUIView(_ view:NativeRows,coordinator:()) { view.disconnect() }
}

@MainActor final class NativeRows:UICollectionView,UICollectionViewDelegate {
    private let sweep=SweepController()
    private var render:((Int)->AnyView)?
    private var refreshAction:(() async ->Void)?
    private var refreshTask:Task<Void,Never>?
    private var deleteRow:((Int)->Void)?
    private var deleteTitle=""
    private var keys=[String]()
    private var rows=[String:Int]()
    private var blocked=Set<String>()
    private var active=false
    private var chosen=Set<String>()
    private lazy var registration=UICollectionView.CellRegistration<UICollectionViewListCell,String> { [weak self] cell,_,key in
        self?.bind(cell,key)
    }
    private lazy var data=UICollectionViewDiffableDataSource<Int,String>(collectionView:self) { [weak self] collection,path,key in
        guard let self else { return nil }
        return collection.dequeueConfiguredReusableCell(using:self.registration,for:path,item:key)
    }
    init() {
        super.init(frame:.zero,collectionViewLayout:UICollectionViewFlowLayout())
        var config=UICollectionLayoutListConfiguration(appearance:.plain)
        config.backgroundColor = .clear
        config.trailingSwipeActionsConfigurationProvider={ [weak self] path in
            guard let self,!self.active,self.deleteRow != nil,
                  let id=self.data.itemIdentifier(for:path),!self.blocked.contains(id) else { return nil }
            let action=UIContextualAction(style:.destructive,title:self.deleteTitle) { [weak self] _,_,done in
                guard let self,!self.active,let i=self.rows[id] else { done(false); return }
                self.deleteRow?(i)
                done(true)
            }
            let actions=UISwipeActionsConfiguration(actions:[action])
            actions.performsFirstActionWithFullSwipe=self.deleteTitle=="删除"
            return actions
        }
        collectionViewLayout=UICollectionViewCompositionalLayout.list(using:config)
        backgroundColor = .clear
        alwaysBounceVertical=true
        allowsSelection=false
        delegate=self
        _ = registration
        _ = data
    }
    required init?(coder:NSCoder) { fatalError() }
    private func bind(_ cell:UICollectionViewListCell,_ key:String) {
        guard let i=rows[key],let body=render?(i) else { return }
        cell.backgroundConfiguration = .clear()
        cell.contentConfiguration=UIHostingConfiguration { body.id(key) }.margins(.all,0)
    }
    func install(ids:[String],mode:Binding<Bool>?,selection:Binding<Set<String>>?,excluded:Set<String>,
                 removeTitle:String,remove:((Int)->Void)?,reload:(() async ->Void)?,
                 render:@escaping(Int)->AnyView) {
        let picking=mode?.wrappedValue == true
        self.render=render
        deleteRow=remove; deleteTitle=removeTitle
        refreshAction=reload
        if reload != nil && refreshControl==nil {
            let control=UIRefreshControl()
            control.addTarget(self,action:#selector(pull),for:.valueChanged)
            refreshControl=control
        }
        let changed=keys != ids
        let current=selection?.wrappedValue ?? []
        let onlySelection = !changed && active==picking && current != chosen && blocked==excluded
        let delta=chosen.symmetricDifference(current)
        chosen=current; active=picking; blocked=excluded
        if changed {
            keys=ids
            var snapshot=NSDiffableDataSourceSnapshot<Int,String>()
            snapshot.appendSections([0])
            rows.removeAll(keepingCapacity:true)
            for (i,id) in ids.enumerated() where rows[id]==nil {
                rows[id]=i
            }
            snapshot.appendItems(ids.enumerated().compactMap { rows[$0.element]==$0.offset ? $0.element:nil })
            data.apply(snapshot,animatingDifferences:false)
        }
        if let mode,let selection {
            sweep.mode=mode
            sweep.selection=selection
            sweep.ids=ids.filter { !excluded.contains($0) }
            sweep.installScroll(self)
        } else { sweep.stop() }
        for path in indexPathsForVisibleItems {
            guard let id=data.itemIdentifier(for:path),!onlySelection || delta.contains(id),
                  let cell=cellForItem(at:path) as? UICollectionViewListCell else { continue }
            bind(cell,id)
        }
    }
    // Prefetched cells can remain configured across a mode change.
    func collectionView(_ collectionView:UICollectionView,willDisplay cell:UICollectionViewCell,forItemAt path:IndexPath) {
        guard let id=data.itemIdentifier(for:path),let row=cell as? UICollectionViewListCell else { return }
        UIView.performWithoutAnimation { bind(row,id) }
    }
    func key(at point:CGPoint)->String? {
        guard let path=indexPathForItem(at:point) else { return nil }
        return data.itemIdentifier(for:path)
    }
    @objc private func pull() {
        refreshTask?.cancel()
        refreshTask=Task { [weak self] in
            await self?.refreshAction?()
            self?.refreshControl?.endRefreshing()
        }
    }
    func disconnect() {
        sweep.stop(); refreshTask?.cancel(); render=nil; refreshAction=nil; deleteRow=nil
    }
}
