// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI

final class ReadingCursor {
    var initialScale: CGFloat = 1
    var initialX: CGFloat = 0
    var point: ReadingPoint?
    var loaded = Set<String>()
    var ratios = [String:CGFloat]()
    var lastMotion = Date()
    var dragged: ((ReadingPoint) -> Void)?
    var sample: ((Double) -> ReadingPoint?)?
    weak var canvas: Strip.Canvas?
    weak var slider: UISlider?
    private(set) var progress = 0.0
    private(set) var enabled = false

    @MainActor func update(_ value: Double, enabled: Bool) {
        progress = value
        self.enabled = enabled
        guard let slider, !slider.isTracking else { return }
        slider.value = Float(value)
        slider.isEnabled = enabled
    }
}

struct ReaderSlider: UIViewRepresentable {
    let cursor: ReadingCursor
    let pageValue: Double?
    let count: Int
    let begin: () -> Void
    let move: (Double) -> Void
    let end: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider()
        slider.accessibilityLabel = "阅读进度"
        slider.isContinuous = true
        slider.setContentCompressionResistancePriority(.defaultLow, for:.horizontal)
        slider.addTarget(context.coordinator,action:#selector(Coordinator.start),for:.touchDown)
        slider.addTarget(context.coordinator,action:#selector(Coordinator.changed(_:)),for:.valueChanged)
        slider.addTarget(context.coordinator,action:#selector(Coordinator.finish),for:[.touchUpInside,.touchUpOutside,.touchCancel])
        return slider
    }
    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.spec = self
        slider.tintColor = UIColor(appAccent)
        cursor.slider = pageValue == nil ? slider : nil
        guard !slider.isTracking else { return }
        slider.value = Float(pageValue ?? cursor.progress)
        slider.isEnabled = pageValue == nil ? cursor.enabled : count > 1
    }
    @MainActor final class Coordinator: NSObject {
        var spec: ReaderSlider
        var editing = false
        init(_ spec: ReaderSlider) { self.spec = spec }
        @objc func start() {
            guard !editing else { return }
            editing = true
            spec.begin()
        }
        @objc func changed(_ sender: UISlider) {
            let discrete = !editing && !sender.isTracking
            start()
            spec.move(Double(sender.value))
            if discrete { finish() }
        }
        @objc func finish() {
            guard editing else { return }
            editing = false
            spec.end()
        }
    }
}

struct ReaderSpread: UIViewRepresentable {
    let chapter: String
    let files: [String]
    let offline: Bool
    let zoom: Bool
    let gap: CGFloat
    let delaying: Bool
    let tap: (Int) -> Void
    let measured: (String, CGFloat) -> Void

    func makeUIView(context: Context) -> Spread { Spread() }
    func updateUIView(_ view: Spread, context: Context) { view.apply(self) }
    static func dismantleUIView(_ view: Spread, coordinator: ()) { view.clear() }

    final class Spread: ReaderCanvas {
        private var keys = [String]()
        private var tiles = [ReaderTile]()
        private var previous = CGSize.zero
        private var gap: CGFloat = 0
        func clear() {
            for tile in tiles { tile.recycle() }
            tiles.removeAll()
            keys.removeAll()
        }
        func apply(_ spec: ReaderSpread) {
            prepare(zoom:spec.zoom)
            tapped = spec.tap
            if spec.gap != gap { gap = spec.gap; previous = .zero }
            let next = spec.files.map { spec.chapter + "/" + $0 }
            if next != keys {
                clear()
                setZoomScale(1,animated:false)
                keys = next
                previous = .zero
                for file in spec.files {
                    let tile = ReaderTile(frame:.zero)
                    tiles.append(tile)
                    paper.addSubview(tile)
                    tile.bind(chapter:spec.chapter,file:file,offline:spec.offline,delaying:spec.delaying) {
                        spec.measured(file,$0)
                    }
                }
            }
            if previous != bounds.size { setNeedsLayout() }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != previous, !tiles.isEmpty, bounds.width > 0 else { return }
            previous = bounds.size
            resizePage(bounds.size)
            let width = max(1,(bounds.width + gap) / CGFloat(tiles.count) - gap)
            for (i,tile) in tiles.enumerated() {
                tile.frame = CGRect(x:CGFloat(i)*(width+gap),y:0,width:width,height:bounds.height)
            }
        }
    }
}
