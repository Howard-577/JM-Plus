// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI

struct Strip: UIViewRepresentable {
    let chapters: [ChapterData]
    let width: Double
    let gap: Double
    let offline: Bool
    let zoom: Bool
    let target: ReadingPoint?
    let token: Int
    let cursor: ReadingCursor
    let edge: [String]
    let retry: () -> Void
    let tap: () -> Void
    let moved: (ReadingPoint) -> Void

    func makeUIView(context: Context) -> Canvas { Canvas() }
    func updateUIView(_ view: Canvas, context: Context) { view.configure(self) }

    final class Canvas: ReaderCanvas {
        struct Row {
            var point: ReadingPoint
            var frame: CGRect
            var key: String { point.chapter + "/" + point.file }
        }
        private var spec: Strip?
        private var rows = [Row]()
        private var ranges = [String:Range<Int>]()
        private var tiles = [Int:ReaderTile]()
        private var pool = [ReaderTile]()
        private var labels = [UIButton]()
        private var oldSize = CGSize.zero
        private var busy = false
        private var pending: ReadingPoint?
        private var lastKey = ""
        private var draggingChapter: String?
        private var dirty = false
        private var dragValue = 0.0
        private var anchoredChapterEnd: String?
        private var pinching = false
        private var trimNeighbors = false

        override func didWriteZoomFrame() { displayRows() }

        func trimOffscreenPages() {
            // Drop the prefetch margin immediately, but retain the two edges of an
            // active gesture until its last layout. Never allocate extra rows here.
            trimNeighbors = true
            displayRows()
        }

        #if DEBUG
        func tileIdentity(_ row: Int) -> ObjectIdentifier? {
            tiles[row].map { ObjectIdentifier($0) }
        }
        func seedRow(_ index: Int, image: UIImage) {
            tiles[index]?.seed(image)
        }
        func displays(_ index: Int, key: String, image: UIImage) -> Bool {
            guard rows.indices.contains(index), rows[index].key == key, let tile = tiles[index] else { return false }
            return tile.superview === paper && tile.imageView.image === image &&
                !tile.isHidden && !tile.imageView.isHidden && tile.alpha > 0 && tile.imageView.alpha > 0 &&
                tile.frame == rows[index].frame && tile.frame.intersects(paper.convert(bounds, from: self))
        }
        #endif

        private var zoomOrigin: ReadingPoint?
        override func rememberZoomOrigin() {
            zoomOrigin = point(0.25)
        }
        override func forgetZoomOrigin() {
            zoomOrigin = nil
        }
        override func resolvedOrigin() -> CGFloat? {
            guard let p = zoomOrigin, let range = ranges[p.chapter],
                  let i = range.first(where:{ rows[$0].key == p.chapter + "/" + p.file }) else { return nil }
            let frame = rows[i].frame
            return CGFloat(p.offset(y:frame.minY, height:frame.height,
                                    screen:bounds.height, total:paper.bounds.height))
        }

        func configure(_ next: Strip) {
            let jump = spec?.token != next.token
            let changed = spec?.chapters.map(\.id) != next.chapters.map(\.id) ||
                spec?.chapters.map(\.images) != next.chapters.map(\.images) ||
                spec?.width != next.width || spec?.gap != next.gap || spec?.edge != next.edge
            spec = next
            continuous = true
            prepare(zoom:next.zoom)
            tapped = { _ in next.tap() }
            next.cursor.canvas = self
            next.cursor.sample = { [weak self] in self?.point($0) }
            if jump {
                trimNeighbors = false
                cancelZoomTransition()
                pinching = false
                pending = next.target
                anchoredChapterEnd = nil
                lastKey = ""
                draggingChapter = nil
            }
            if changed || jump {
                dirty = true
                if !isZooming || jump { rebuild() }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard !busy, !writingZoomFrame else { return }
            if oldSize != bounds.size || (dirty && !isZooming) { rebuild() }
            else { displayRows() }
        }

        private var scale: CGFloat { max(0.001, zoomScale) }
        private func index(_ y: CGFloat) -> Int {
            ReaderTrack.index(count:rows.count, y:y) { rows[$0].frame.maxY }
        }
        private func point(_ at: Double) -> ReadingPoint? {
            guard !rows.isEmpty else { return nil }
            let y = (contentOffset.y + oldSize.height * at) / scale
            let row = rows[index(y)]
            var p = row.point
            p.fraction = min(1,max(0,(y-row.frame.minY)/row.frame.height))
            p.viewport = at
            return p
        }

        private func track(_ chapter: String) -> ReaderTrack? {
            guard let r = ranges[chapter], !r.isEmpty else { return nil }
            return ReaderTrack(start:rows[r.lowerBound].frame.minY,
                               end:rows[r.upperBound-1].frame.maxY, viewport:bounds.height/scale)
        }

        func scrub(_ value: Double, chapter: String) -> ReadingPoint? {
            guard !pinching, !zoomTransition, let t = track(chapter), t.enabled else { return nil }
            forgetZoomOrigin()
            dragValue = value
            draggingChapter = chapter
            pending = nil
            anchoredChapterEnd = value >= 1 ? chapter : nil
            setContentOffset(CGPoint(x:contentOffset.x,y:t.position(value)*scale),animated:false)
            displayRows()
            return point(0.25)
        }

        func endScrub() -> ReadingPoint? {
            guard let chapter = draggingChapter else { return nil }
            if dirty { rebuild() }
            let anchor = point(0.25)
            draggingChapter = nil
            if dirty { rebuild() } else { displayRows() }
            let result = point(0.25) ?? anchor
            if let result, result.chapter == chapter {
                lastKey = result.chapter + "/" + result.file
                spec?.cursor.point = result
                return result
            }
            return anchor
        }

        @objc func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
            guard let p = point(0.25), let t = track(p.chapter) else { return false }
            pending = nil
            anchoredChapterEnd = nil
            setContentOffset(CGPoint(x:contentOffset.x,y:t.start*scale),animated:false)
            return false
        }

        private func rebuild() {
            guard !busy, let spec, bounds.width > 1, bounds.height > 1 else { return }
            if oldSize != bounds.size { cancelZoomTransition() }
            else if zoomTransition || pinching { return }
            busy = true
            dirty = false
            let anchor = pending ?? point(0.25)
            // A sample in a chapter label or gap must keep its distance from the next page.
            let gapDelta: CGFloat
            if pending == nil, !rows.isEmpty, oldSize == bounds.size {
                let y = (contentOffset.y + oldSize.height/4)/scale
                let row = rows[index(y)]
                gapDelta = y - min(row.frame.maxY,max(row.frame.minY,y))
            } else { gapDelta = 0 }
            let horizontal = oldSize.width > 0 ? (contentOffset.x + oldSize.width/2)/(oldSize.width*scale) : 0.5
            let initial = oldSize == .zero && spec.cursor.initialScale > 1
            oldSize = bounds.size
            var reusable = [ReadingPoint:ReaderTile]()
            for (i,tile) in tiles { reusable[rows[i].point] = tile }
            tiles.removeAll(keepingCapacity:true)
            ranges.removeAll(keepingCapacity:true)
            rows.removeAll(keepingCapacity:true)
            labels.forEach { $0.removeFromSuperview() }
            labels.removeAll()
            let w = max(1,bounds.width * spec.width / 100)
            var y: CGFloat = 0
            func label(_ text: String) {
                let button = UIButton(type:.system)
                button.frame = CGRect(x:0,y:y,width:bounds.width,height:44)
                button.setTitle(text,for:.normal)
                button.backgroundColor = .secondarySystemBackground
                button.addAction(UIAction { [weak self] _ in self?.spec?.retry() },for:.touchUpInside)
                button.isUserInteractionEnabled = text.contains("重试")
                labels.append(button)
                paper.addSubview(button)
                y += 44
            }
            label(spec.edge[0])
            for (i,ch) in spec.chapters.enumerated() {
                if i > 0 { label((ch.name.isEmpty ? ch.id : ch.name)+" · "+String(ch.images.count)+" 页") }
                let first = rows.count
                for (j,file) in ch.images.enumerated() {
                    let key = ch.id + "/" + file
                    let h = w / max(0.001,spec.cursor.ratios[key] ?? 0.72)
                    let frame = CGRect(x:(bounds.width-w)/2,y:y,width:w,height:h)
                    let page = ReadingPoint(chapter:ch.id,page:j,file:file,fraction:0)
                    if let tile = reusable.removeValue(forKey:page) {
                        tiles[rows.count] = tile
                        tile.frame = frame
                        tile.imageView.isHidden = false
                    }
                    rows.append(Row(point:page,frame:frame))
                    y += h + spec.gap
                }
                ranges[ch.id] = first..<rows.count
            }
            for tile in reusable.values { recycle(tile) }
            label(spec.edge[1])
            sizePaper(CGSize(width:bounds.width,height:y))
            if initial { setZoomScale(spec.cursor.initialScale,animated:false) }
            if let p = anchor, let r = ranges[p.chapter], p.page >= 0, p.page < r.count {
                let row = rows[r.lowerBound + p.page]
                let offset = p.offset(y:row.frame.minY*scale,height:row.frame.height*scale,
                                      screen:bounds.height,total:y*scale)
                let bottom = draggingChapter.flatMap { track($0)?.position(dragValue) }
                    ?? (anchoredChapterEnd == p.chapter ? track(p.chapter)?.position(1) : nil)
                let x = min(max(0,contentSize.width-bounds.width),max(0,contentSize.width*horizontal-bounds.width/2))
                contentOffset = CGPoint(x:initial ? spec.cursor.initialX : x,y:bottom.map { $0 * scale } ?? min(max(0,y*scale-bounds.height),max(0,offset+gapDelta*scale)))
                if spec.cursor.ratios[row.key] != nil { pending = nil }
            }
            busy = false
            displayRows()
        }

        override func zoomStarted() {
            // A memory warning trims immediately. The next gesture resumes normal retention.
            if trimNeighbors {
                trimNeighbors = false
                displayRows()
            }
            pending = nil
            anchoredChapterEnd = nil
        }
        override func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            super.scrollViewWillBeginZooming(scrollView,with:view)
            if !zoomTransition && (pinchGestureRecognizer?.state == .began || pinchGestureRecognizer?.state == .changed) { pinching = true }
        }
        override func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            guard !zoomTransition else { return }
            super.scrollViewDidEndZooming(scrollView,with:view,atScale:scale)
            pinching = false
            if dirty && draggingChapter == nil { rebuild() }
            displayRows()
        }
        @objc func scrollViewDidZoom(_ scrollView: UIScrollView) { displayRows() }
        @objc func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if !busy && isDragging && !pinching && !isZooming { trimNeighbors = false }
            if !busy && (isDragging || isDecelerating) {
                spec?.cursor.lastMotion = Date()
                if draggingChapter == nil { anchoredChapterEnd = nil }
            }
            displayRows()
        }

        private func recycle(_ tile: ReaderTile) {
            tile.recycle()
            if pool.count < 12 { pool.append(tile) }
        }
        func measured(_ ratio: CGFloat, key: String) {
            guard let cursor = spec?.cursor else { return }
            cursor.loaded.insert(key)
            guard cursor.ratios[key] != ratio else { return }
            cursor.ratios[key] = ratio
            dirty = true
            // Coalesce measurements into UIKit's next layout pass before display.
            setNeedsLayout()
        }
        private func displayRows() {
            guard !busy, !writingZoomFrame, let spec, oldSize == bounds.size, !rows.isEmpty else { return }
            let margin = draggingChapter == nil && !trimNeighbors ? bounds.height * 0.65 : 0
            let visible = index((bounds.minY-margin)/scale)...index((bounds.maxY+margin)/scale)
            // Allow an existing boundary tile to survive a transient pinch offset.
            // Never fetch extra pages solely to fill the retention band.
            let hold = draggingChapter == nil &&
                (pinching || isZooming || zoomTransition || (!trimNeighbors && scale > 1.001))
            let retained = ReaderLayout.retainedRows(visible, count:rows.count, zoomed:hold)
            for i in Array(tiles.keys) where !retained.contains(i) {
                if let tile = tiles.removeValue(forKey:i) { recycle(tile) }
            }
            for i in visible where tiles[i] == nil {
                let row = rows[i]
                let tile = pool.popLast() ?? ReaderTile(frame:.zero)
                tiles[i] = tile
                tile.frame = row.frame
                tile.imageView.isHidden = false
                paper.addSubview(tile)
                tile.bind(chapter:row.point.chapter,file:row.point.file,offline:spec.offline,
                          delaying:draggingChapter != nil) { [weak self, weak tile] ratio in
                    guard let self, let tile, self.tiles.values.contains(where:{ $0 === tile }),
                          ratio.isFinite, ratio > 0 else { return }
                    // A reflow is deferred during a gesture. Keep the original visible
                    // with scaleAspectFit until the measured frame can be applied.
                    let deferred = self.zoomTransition || self.pinching || self.isZooming
                    tile.imageView.isHidden = !deferred && self.spec?.cursor.ratios[row.key] != ratio
                    self.measured(ratio,key:row.key)
                }
            }
            guard !pinching, !isZooming, !zoomTransition, let p = pending ?? point(0.25) else { return }
            spec.cursor.point = p
            if draggingChapter != nil {
                let key = p.chapter + "/" + p.file
                if key != lastKey {
                    lastKey = key
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.draggingChapter == p.chapter, self.lastKey == key else { return }
                        self.spec?.cursor.dragged?(p)
                    }
                }
                return
            }
            if let t = track(p.chapter) {
                spec.cursor.update(t.progress(contentOffset.y/scale), enabled:t.enabled)
            }
            let key = p.chapter + "/" + p.file
            if lastKey != key {
                lastKey = key
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.lastKey == key, self.draggingChapter == nil,
                          let latest = self.spec?.cursor.point, latest.chapter + "/" + latest.file == key else { return }
                    self.spec?.moved(latest)
                }
            }
        }
    }
}
