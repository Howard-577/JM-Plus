// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import UIKit

// A page keeps one vertical scroll owner (refresh, large title and dock).
// Only the intersection of this section and its viewport hosts live cells.
struct ReaderCollection<Item,Content:View>: UIViewRepresentable {
    let items:[Item]
    let key:(Item)->String
    var columns:Int = 0
    var minimum:CGFloat = 145
    var extra:CGFloat = 67
    var ratio:CGFloat = 4/3
    var horizontal:CGFloat? = nil
    var picking = false
    var selected = Set<String>()
    var remove:((String)->Void)?
    var tail:(()->Void)? = nil
    var exposure:((Item)->Void)? = nil
    var prefetch:((Item,CGFloat) async -> Void)? = nil
    @ViewBuilder var content:(Item)->Content
    @Environment(\.sweep) private var sweep
    @ScaledMetric private var scale:CGFloat = 1
    @Environment(\.colorScheme) private var scheme

    init(items:[Item],key:@escaping(Item)->String,columns:Int = 0,minimum:CGFloat = 145,
         extra:CGFloat = 67,ratio:CGFloat = 4/3,horizontal:CGFloat? = nil,
         picking:Bool = false,selected:Set<String> = [],remove:((String)->Void)? = nil,tail:(()->Void)? = nil,
         exposure:((Item)->Void)? = nil,prefetch:((Item,CGFloat) async -> Void)? = nil,
         @ViewBuilder content:@escaping(Item)->Content) {
        self.items=items; self.key=key; self.columns=columns; self.minimum=minimum
        self.extra=extra; self.ratio=ratio; self.horizontal=horizontal
        self.picking=picking; self.selected=selected; self.tail=tail; self.remove=remove
        self.exposure=exposure; self.prefetch=prefetch; self.content=content
    }
    func makeUIView(context:Context)->CollectionSection { CollectionSection() }
    func updateUIView(_ view:CollectionSection,context:Context) {
        view.owner = sweep
        view.remove=remove
        view.configure(metrics:GridMetrics(columns:columns,minimum:minimum,extra:columns==1 && ratio==0 ? extra:extra*scale,ratio:ratio,rail:horizontal),
                       keys:items.map(key),picking:picking,selected:selected,tail:tail,
                       expose:{ exposure?(items[$0]) },
                       warm:prefetch.map { action in { index,width in await action(items[index],width) } }) { i in
            AnyView(content(items[i]).environment(\.colorScheme,scheme))
        }
    }
    func sizeThatFits(_ proposal:ProposedViewSize,uiView:CollectionSection,context:Context)->CGSize? {
        guard let w=proposal.width,w.isFinite,w>0 else { return nil }
        let metrics=GridMetrics(columns:columns,minimum:minimum,extra:columns==1 && ratio==0 ? extra:extra*scale,ratio:ratio,rail:horizontal)
        return CGSize(width:w,height:metrics.height(w,items.count))
    }
}

struct GridMetrics:Equatable {
    var columns:Int
    var minimum,extra,ratio:CGFloat
    var rail:CGFloat?
    var gap:CGFloat { ratio == 0 ? 8:12 }
    var spacing:CGFloat { ratio == 0 ? (columns==1 ? 0:8):16 }
    func count(_ w:CGFloat)->Int { columns>0 ? columns:max(1,Int((w+gap)/(minimum+gap))) }
    func size(_ w:CGFloat)->CGSize {
        let n=CGFloat(count(w))
        let width=rail ?? max(1,floor((w-gap*(n-1))/n))
        return CGSize(width:width,height:ceil(width*ratio+extra))
    }
    func height(_ w:CGFloat,_ total:Int)->CGFloat {
        guard total>0 else { return 0 }
        let rows=rail == nil ? (total-1)/count(w)+1:1
        return CGFloat(rows)*(size(w).height+spacing)-spacing
    }
}

@MainActor final class CollectionSection:UIView,UICollectionViewDelegate,UICollectionViewDataSourcePrefetching {
    struct Key:Hashable { let id:String; let occurrence:Int }
    weak var owner:SweepController? { didSet { attach() } }
    var remove:((String)->Void)?
    private lazy var listCell=UICollectionView.CellRegistration<UICollectionViewListCell,Key> { [weak self] cell,_,key in
        cell.backgroundConfiguration = .clear()
        self?.bind(cell,key)
    }
    private weak var outer:UIScrollView?
    private var watch:NSKeyValueObservation?
    private let grid=UICollectionView(frame:.zero,collectionViewLayout:UICollectionViewFlowLayout())
    private var metrics=GridMetrics(columns:1,minimum:145,extra:67,ratio:4/3)
    private var width:CGFloat = -1
    private var ids=[String]()
    private var positions=[Key:Int]()
    private var picking=false
    private var selected=Set<String>()
    private var tail:(()->Void)?
    private var expose:((Int)->Void)?
    private var warm:((Int,CGFloat) async ->Void)?
    private var tasks=[IndexPath:Task<Void,Never>]()
    private var render:((Int)->AnyView)?
    private lazy var registration=UICollectionView.CellRegistration<UICollectionViewCell,Key> { [weak self] cell,_,key in
        self?.bind(cell,key)
    }
    private lazy var source=UICollectionViewDiffableDataSource<Int,Key>(collectionView:grid) { [weak self] view,path,key in
        guard let self else { return nil }
        if self.remove != nil { return view.dequeueConfiguredReusableCell(using:self.listCell,for:path,item:key) }
        return view.dequeueConfiguredReusableCell(using:self.registration,for:path,item:key)
    }
    override init(frame:CGRect) {
        super.init(frame:frame)
        grid.isScrollEnabled=false
        grid.backgroundColor = .clear
        grid.contentInsetAdjustmentBehavior = .never
        grid.showsHorizontalScrollIndicator=false
        grid.delegate=self
        grid.prefetchDataSource=self
        grid.allowsSelection=false
        _ = listCell
        _ = registration
        _ = source
        addSubview(grid)
    }
    required init?(coder:NSCoder) { fatalError() }
    private func bind(_ cell:UICollectionViewCell,_ key:Key) {
        guard let i=positions[key],let body=render?(i) else { return }
        cell.contentConfiguration=UIHostingConfiguration {
            body.id(key).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }.margins(.all,0)
    }
    func configure(metrics:GridMetrics,keys:[String],picking:Bool,selected:Set<String>,tail:(()->Void)?,
                   expose:@escaping(Int)->Void,warm:((Int,CGFloat) async ->Void)?,render:@escaping(Int)->AnyView) {
        let resized=self.metrics != metrics
        let changed=keys != ids
        let selectionOnly=self.picking == picking && self.selected != selected && !resized && !changed
        let delta=self.selected.symmetricDifference(selected)
        self.metrics=metrics; self.picking=picking; self.selected=selected
        self.tail=tail; self.expose=expose; self.warm=warm; self.render=render
        if resized { width = -1 }
        if changed {
            cancelWarm()
            ids=keys
            var seen=[String:Int]()
            let values=keys.map { id in
                let n=seen[id,default:0]; seen[id]=n+1
                return Key(id:id,occurrence:n)
            }
            positions=Dictionary(uniqueKeysWithValues:values.enumerated().map { ($1,$0) })
            var snapshot=NSDiffableDataSourceSnapshot<Int,Key>()
            snapshot.appendSections([0]); snapshot.appendItems(values)
            source.apply(snapshot,animatingDifferences:false)
        }
        for path in grid.indexPathsForVisibleItems {
            if let key=source.itemIdentifier(for:path), !selectionOnly || delta.contains(key.id),
               let cell=grid.cellForItem(at:path) { bind(cell,key) }
        }
        setNeedsLayout()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { watch=nil; outer=nil; cancelWarm() }
        else { attach() }
    }
    private func attach() {
        guard window != nil else { return }
        var v=superview
        while let current=v, !(current is UIScrollView) { v=current.superview }
        if let scroll=v as? UIScrollView {
            owner?.install(self)
            if outer !== scroll {
                outer=scroll
                watch=scroll.observe(\.bounds,options:[.new]) { [weak self] _,_ in
                    MainActor.assumeIsolated { self?.sync() }
                }
            }
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if outer == nil { attach() }
        let w=bounds.width
        guard w>0 else { return }
        if width != w {
            width=w
            let size=metrics.size(w)
            let rail=metrics.rail != nil
            let dim=NSCollectionLayoutSize(widthDimension:.absolute(size.width),heightDimension:.absolute(size.height))
            let item=NSCollectionLayoutItem(layoutSize:dim)
            let groupSize=NSCollectionLayoutSize(widthDimension:rail ? .absolute(size.width):.fractionalWidth(1),heightDimension:.absolute(size.height))
            let group=NSCollectionLayoutGroup.horizontal(layoutSize:groupSize,repeatingSubitem:item,count:rail ? 1:metrics.count(w))
            group.interItemSpacing = .fixed(metrics.gap)
            let section=NSCollectionLayoutSection(group:group)
            section.interGroupSpacing=rail ? metrics.gap:metrics.spacing
            let config=UICollectionViewCompositionalLayoutConfiguration()
            config.scrollDirection=rail ? .horizontal:.vertical
            config.contentInsetsReference = .none
            grid.isScrollEnabled=rail
            if remove != nil {
                var list=UICollectionLayoutListConfiguration(appearance:.plain)
                list.backgroundColor = .clear
                list.trailingSwipeActionsConfigurationProvider={ [weak self] path in
                    guard let self,!self.picking,let key=self.source.itemIdentifier(for:path) else { return nil }
                    let action=UIContextualAction(style:.destructive,title:"删除") { [weak self] _,_,done in
                        guard let self,!self.picking,self.positions[key] != nil else { done(false); return }
                        self.remove?(key.id)
                        done(true)
                    }
                    return UISwipeActionsConfiguration(actions:[action])
                }
                grid.setCollectionViewLayout(UICollectionViewCompositionalLayout.list(using:list),animated:false)
            } else {
                grid.setCollectionViewLayout(UICollectionViewCompositionalLayout(section:section,configuration:config),animated:false)
            }
        }
        sync()
    }
    private func sync() {
        guard metrics.rail == nil,let outer else { grid.frame=bounds; return }
        let visible=convert(outer.bounds,from:outer).intersection(bounds)
        guard !visible.isNull,visible.height>0 else { grid.isHidden=true; return }
        grid.isHidden=false
        let y=min(max(0,visible.minY),max(0,bounds.height-outer.bounds.height))
        let height=min(bounds.height,outer.bounds.height)
        let rect=CGRect(x:0,y:y,width:bounds.width,height:height)
        if grid.frame != rect { grid.frame=rect }
        if grid.contentOffset.y != y { grid.contentOffset=CGPoint(x:0,y:y) }
    }
    func hit(_ p:CGPoint,from host:UIView)->(String,Bool)? {
        let point=grid.convert(p,from:host)
        guard let path=grid.indexPathForItem(at:point),ids.indices.contains(path.item),
              let frame=grid.layoutAttributesForItem(at:path)?.frame else { return nil }
        let handle=metrics.ratio == 0 ? point.x-frame.minX<66 : frame.maxX-point.x<50 && point.y-frame.minY<50
        return (ids[path.item],handle)
    }
    func collectionView(_ collectionView:UICollectionView,willDisplay cell:UICollectionViewCell,forItemAt path:IndexPath) {
        guard ids.indices.contains(path.item) else { return }
        if let key=source.itemIdentifier(for:path) {
            UIView.performWithoutAnimation { bind(cell,key) }
        }
        let i=path.item,id=ids[i]
        DispatchQueue.main.async { [weak self] in
            guard let self,self.ids.indices.contains(i),self.ids[i]==id else { return }
            self.expose?(i)
            if i==self.ids.count-1 { self.tail?() }
        }
    }
    func collectionView(_ collectionView:UICollectionView,prefetchItemsAt paths:[IndexPath]) {
        guard let warm else { return }
        let w=metrics.size(bounds.width).width
        for p in paths where ids.indices.contains(p.item) && tasks[p]==nil {
            tasks[p]=Task { [weak self] in
                if !Task.isCancelled { await warm(p.item,w) }
                self?.tasks[p]=nil
            }
        }
    }
    func collectionView(_ collectionView:UICollectionView,cancelPrefetchingForItemsAt paths:[IndexPath]) {
        for p in paths { tasks.removeValue(forKey:p)?.cancel() }
    }
    private func cancelWarm() { tasks.values.forEach { $0.cancel() }; tasks.removeAll() }
}
