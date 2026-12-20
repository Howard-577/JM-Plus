import SwiftUI
import UIKit

enum SweepSelection {
    static func range(_ ids:[String], _ original:Set<String>, _ first:String, _ last:String) -> Set<String> {
        guard let a = ids.firstIndex(of:first), let b = ids.firstIndex(of:last) else { return original }
        let span = ids[min(a,b)...max(a,b)]
        return original.contains(first) ? original.subtracting(span) : original.union(span)
    }
}
private struct SweepKey:EnvironmentKey { static let defaultValue:SweepController? = nil }
extension EnvironmentValues {
    var sweep:SweepController? {
        get { self[SweepKey.self] }
        set { self[SweepKey.self] = newValue }
    }
}
@MainActor final class SweepController:NSObject,ObservableObject,UIGestureRecognizerDelegate {
    var ids:[String] = [] {
        didSet {
            guard ids != oldValue else { return }
            positions=Dictionary(ids.enumerated().map { ($1,$0) },uniquingKeysWith:{ a,_ in a })
            last=""
        }
    }
    private var positions=[String:Int]()
    private var onHandle=false
    var selection:Binding<Set<String>>?
    let cells = NSMapTable<UIView,NSString>.weakToStrongObjects()
    private var original = Set<String>()
    private var first = ""
    private var last = ""
    private var link:CADisplayLink?
    private lazy var press:UIPanGestureRecognizer = {
        let p = UIPanGestureRecognizer(target:self,action:#selector(handle))
        p.maximumNumberOfTouches = 2
        p.delegate = self
        return p
    }()
    func install(_ cell:UIView) {
        var view = cell.superview
        while let v = view {
            if let scroll = v as? UIScrollView {
                if press.view !== scroll {
                    stop()
                    scroll.addGestureRecognizer(press)
                    scroll.panGestureRecognizer.require(toFail:press)
                }
                return
            }
            view = v.superview
        }
    }
    func restore() {
        for case let v as UIView in cells.keyEnumerator() where v.window != nil { install(v); return }
    }
    func stop() {
        link?.invalidate(); link = nil
        press.view?.removeGestureRecognizer(press)
    }
    private func hit(_ point:CGPoint) -> String? {
        guard let host = press.view else { return nil }
        onHandle=false
        var node=host.hitTest(point,with:nil)
        while let current=node,current !== host {
            if let section=current as? CollectionSection,section.owner === self,
               let result=section.hit(point,from:host) {
                onHandle=result.1
                return result.0
            }
            node=current.superview
        }
        for case let v as UIView in cells.keyEnumerator() where v.window != nil && v.isDescendant(of:host) {
            if v.convert(v.bounds,to:host).contains(point), let key = cells.object(forKey:v) { return key as String }
        }
        return nil
    }
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer)->Bool {
        other !== (press.view as? UIScrollView)?.panGestureRecognizer
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer:UIGestureRecognizer) -> Bool {
        guard let host = press.view, let selection else { return false }
        let delta = press.translation(in:host)
        let now = press.location(in:host)
        let origin = CGPoint(x:now.x-delta.x,y:now.y-delta.y)
        guard let key = hit(origin), positions[key] != nil else { return false }
        if press.numberOfTouches == 1 {
            let list = host is UICollectionView || host is UITableView
            if list {
                guard let marker = cells.keyEnumerator().allObjects.compactMap({ $0 as? UIView }).first(where:{ cells.object(forKey:$0) as String? == key }),
                      origin.x < marker.convert(marker.bounds,to:host).minX + 55 else { return false }
            } else if !onHandle && abs(delta.x) <= abs(delta.y) { return false }
        }
        first = key; last = ""
        original = selection.wrappedValue
        return true
    }
    @objc private func handle() {
        switch press.state {
        case .began:
            if let selection { var next=original; if !next.insert(first).inserted { next.remove(first) }; selection.wrappedValue=next; last=first }
            update(false)
        case .changed: update(false)
        default:
            if press.state == .ended { update(false) }
            link?.invalidate(); link = nil
        }
    }
    @objc private func step() { update(true) }
    private func update(_ advance:Bool) {
        guard let scroll = press.view as? UIScrollView, let selection else { return }
        var p = press.location(in:scroll)
        let lo = -scroll.adjustedContentInset.top
        let hi = scroll.contentSize.height-scroll.bounds.height+scroll.adjustedContentInset.bottom
        let top = scroll.bounds.minY + scroll.adjustedContentInset.top
        let bottom = scroll.bounds.maxY - scroll.adjustedContentInset.bottom
        let delta:CGFloat = p.y < top+44 ? -6 : p.y > bottom-44 ? 6 : 0
        if delta == 0 { link?.invalidate(); link=nil }
        else if link == nil {
            link=CADisplayLink(target:self,selector:#selector(step))
            link?.add(to:.main,forMode:.common)
        }
        if advance && delta != 0 {
            scroll.contentOffset.y = max(lo,min(hi,scroll.contentOffset.y+delta*CGFloat((link?.duration ?? 1/60)*60)))
            p.y = max(top+12,min(bottom-12,press.location(in:scroll).y))
        }
        guard let end=hit(p),end != last,let a=positions[first],let b=positions[end] else { return }
        let old=positions[last] ?? a
        let before=min(a,old)...max(a,old)
        let after=min(a,b)...max(a,b)
        var next=selection.wrappedValue
        for index in min(old,b)...max(old,b) where after.contains(index) != before.contains(index) || (last.isEmpty && index==a) {
            let key=ids[index]
            let include=after.contains(index) ? !original.contains(first):original.contains(key)
            if include { next.insert(key) } else { next.remove(key) }
        }
        last=end
        if next != selection.wrappedValue { selection.wrappedValue=next }
    }
}
private struct SweepCell:UIViewRepresentable {
    @Environment(\.sweep) private var controller
    let id:String
    final class Marker:UIView {
        weak var owner:SweepController?
        override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { owner?.install(self) } }
        override func layoutSubviews() {
            super.layoutSubviews()
            if window != nil { owner?.install(self) }
        }
    }
    func makeUIView(context:Context) -> Marker { let v = Marker(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v:Marker,context:Context) {
        v.owner?.cells.removeObject(forKey:v)
        v.owner = controller
        controller?.cells.setObject(id as NSString,forKey:v)
        if v.window != nil { controller?.install(v) }
    }
    static func dismantleUIView(_ v:Marker,coordinator:()) { v.owner?.cells.removeObject(forKey:v) }
}
private struct SweepModifier:ViewModifier {
    @StateObject private var controller = SweepController()
    let ids:[String]
    let selection:Binding<Set<String>>
    func body(content:Content) -> some View {
        let _ = configure()
        return content.environment(\.sweep,ids.isEmpty ? nil:controller)
            .onChange(of:ids.isEmpty) { if $0 { controller.stop() } }
            .onDisappear { controller.stop() }
            .onAppear { controller.restore() }
    }
    private func configure() { controller.ids = ids; controller.selection = selection }
}
extension View {
    func sweepCell(_ id:String) -> some View {
        overlay(GeometryReader { geo in
            SweepCell(id:id).frame(width:geo.size.width,height:geo.size.height).allowsHitTesting(false)
        }).id(id)
    }
    func sweep(_ ids:[String],_ selection:Binding<Set<String>>) -> some View {
        modifier(SweepModifier(ids:ids,selection:selection))
    }
    func shelfTitle(_ title:String) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.large)
    }
}
struct PickButton:View {
    @Binding var active:Bool
    @Binding var selection:Set<String>
    var body:some View {
        Button { withAnimation(.easeInOut(duration:0.22)) { selection.removeAll(); active.toggle() } } label:{
            Label(active ? "完成":"选择",systemImage:active ? "checkmark.circle.fill":"checkmark.circle")
        }.labelStyle(.iconOnly).accessibilityIdentifier("pick-mode")
    }
}
struct PickCircle:View {
    let picked:Bool
    var body:some View {
        Image(systemName:picked ? "checkmark.circle.fill":"circle").font(.title2)
            .foregroundStyle(picked ? accentPink:Color.secondary).background(.background,in:Circle()).allowsHitTesting(false)
    }
}
struct PickBar<Actions:View>:View {
    let ids:[String]
    @Binding var selection:Set<String>
    @ViewBuilder let actions:()->Actions
    var body:some View {
        HStack(spacing:16) {
            Menu("已选 \(selection.count)") {
                Button("全选") { selection = Set(ids) }
                Button("反选") { selection = Set(ids).subtracting(selection) }
                Button("取消选择") { selection.removeAll() }
            }
            .accessibilityIdentifier("picked-\(selection.count)")
            Spacer()
            Group { actions() }.disabled(selection.isEmpty).labelStyle(.iconOnly)
        }.padding(.horizontal,20).frame(minHeight:52).glassSurface(Capsule()).padding(8).modifier(DockActions())
    }
}

