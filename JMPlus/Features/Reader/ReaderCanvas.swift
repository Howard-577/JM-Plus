// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import UIKit

/// The only zoom target. Children always use unscaled coordinates.
class ReaderCanvas: UIScrollView, UIScrollViewDelegate {
    let paper = UIView()
    var tapped: ((Int) -> Void)?
    var dismissPreview: (() -> Void)?
    var continuous = false
    private lazy var doubleTap = UITapGestureRecognizer(target:self, action:#selector(magnify(_:)))
    private lazy var swipe = UISwipeGestureRecognizer(target:self, action:#selector(closePreview))
    private var initialized = false
    var returnOffset: CGFloat?
    func rememberZoomOrigin() { returnOffset = contentOffset.y }
    func resolvedOrigin() -> CGFloat? { returnOffset }
    private(set) var zoomTransition = false

    func forgetZoomOrigin() { returnOffset = nil }

    #if DEBUG
    var frameProbe: (() -> Void)?
    #endif
    private var link: CADisplayLink?
    private var render: ((CGFloat) -> Void)?
    private var startTime: CFTimeInterval?
    private var pinchPan = false
    func zoomStarted() {}
    private(set) var writingZoomFrame = false
    func didWriteZoomFrame() {}

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelZoomTransition() }
    }

    private func stopFrames() {
        link?.invalidate()
        link = nil
        render = nil
        startTime = nil
    }

    func cancelZoomTransition() {
        stopFrames()
        zoomTransition = false
        forgetZoomOrigin()
    }

    func prepare(zoom: Bool, preview: Bool = false) {
        if !initialized {
            initialized = true
            delegate = self
            bouncesZoom = !continuous
            contentInsetAdjustmentBehavior = .never
            backgroundColor = .clear
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            addSubview(paper)
            doubleTap.numberOfTapsRequired = 2
            addGestureRecognizer(doubleTap)
            let single = UITapGestureRecognizer(target:self, action:#selector(selectArea(_:)))
            single.require(toFail:doubleTap)
            single.cancelsTouchesInView = false
            addGestureRecognizer(single)
            if preview {
                swipe.direction = .down
                addGestureRecognizer(swipe)
            }
        }
        if doubleTap.isEnabled == zoom && maximumZoomScale == (zoom ? 5 : 1) { return }
        doubleTap.isEnabled = zoom
        if !zoom { cancelZoomTransition() }
        if !zoom && zoomScale != 1 { setZoomScale(1, animated:false) }
        maximumZoomScale = zoom ? 5 : 1
        pinchGestureRecognizer?.isEnabled = zoom
    }

    func sizePaper(_ size: CGSize) {
        // Setting frame on a transformed view is undefined.
        paper.bounds = CGRect(origin:.zero, size:size)
        let scaled = CGSize(width:size.width * zoomScale, height:size.height * zoomScale)
        paper.center = CGPoint(x:scaled.width / 2, y:scaled.height / 2)
        contentSize = scaled
    }

    /// Preserve the same relative center when rotating a spread or a full-screen cover.
    func resizePage(_ size: CGSize) {
        let old = paper.bounds.size
        if old != size { cancelZoomTransition() }
        let x = old.width > 0 ? (contentOffset.x + old.width/2) / (old.width * zoomScale) : 0.5
        let y = old.height > 0 ? (contentOffset.y + old.height/2) / (old.height * zoomScale) : 0.5
        sizePaper(size)
        contentOffset = CGPoint(x:min(max(0,contentSize.width-size.width),max(0,x*contentSize.width-size.width/2)),
                                y:min(max(0,contentSize.height-size.height),max(0,y*contentSize.height-size.height/2)))
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { paper }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer is UITapGestureRecognizer,
           hitTest(recognizer.location(in:self),with:nil) is UIControl { return false }
        if recognizer === panGestureRecognizer && !continuous && zoomScale <= 1.001 &&
            recognizer.numberOfTouches < 2 { return false }
        if recognizer === swipe && zoomScale > 1.001 { return false }
        return super.gestureRecognizerShouldBegin(recognizer)
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard !zoomTransition else { return }
        if scale <= 1.001 { forgetZoomOrigin() }
        if dismissPreview != nil { swipe.isEnabled = scale <= 1.001 }
    }

    @objc private func closePreview() {
        if zoomScale <= 1.001 { dismissPreview?() }
    }

    @objc private func selectArea(_ gesture: UITapGestureRecognizer) {
        if let dismissPreview {
            if zoomScale <= 1.001 { dismissPreview() }
            return
        }
        let x = (gesture.location(in:self).x - bounds.minX) / max(1,bounds.width)
        tapped?(zoomScale > 1.001 ? 0 : (x < 0.28 ? -1 : x > 0.72 ? 1 : 0))
    }

    @objc private func magnify(_ gesture: UITapGestureRecognizer) {
        toggleZoom(at:gesture.location(in:paper), animated:!UIAccessibility.isReduceMotionEnabled)
    }

    func toggleZoom(at center: CGPoint, animated: Bool) {
        guard maximumZoomScale > 1, !zoomTransition, !isZooming else { return }
        let rect: CGRect
        if zoomScale > 1.001 {
            let y: CGFloat = resolvedOrigin() ?? CGFloat(ReaderLayout.unzoom(offset:contentOffset.y, scale:zoomScale,
                                                         viewport:bounds.height, length:paper.bounds.height))
            rect = CGRect(x:0, y:y, width:bounds.width, height:bounds.height)
            forgetZoomOrigin()
        } else {
            rememberZoomOrigin()
            rect = CGRect(x:center.x - bounds.width/4, y:center.y - bounds.height/4,
                          width:bounds.width/2, height:bounds.height/2)
        }
        zoomStarted()
        zoomTransition = true
        let from = zoomScale
        let origin = contentOffset
        let target = bounds.width / max(1,rect.width)
        let end = CGPoint(x:min(max(0,rect.minX * target),max(0,paper.bounds.width*target-bounds.width)),
                          y:min(max(0,rect.minY * target),max(0,paper.bounds.height*target-bounds.height)))
        // One clock for scale and translation, including the last frame.
        render = { [weak self] progress in
            guard let self else { return }
            let t = progress * progress * (3 - 2 * progress)
            UIView.performWithoutAnimation {
                // UIKit may call both delegates synchronously between these writes.
                self.writingZoomFrame = true
                self.setZoomScale(from + (target-from)*t,animated:false)
                self.setContentOffset(CGPoint(x:origin.x+(end.x-origin.x)*t,
                                              y:origin.y+(end.y-origin.y)*t),animated:false)
                self.writingZoomFrame = false
                self.didWriteZoomFrame()
            }
        }
        if animated {
            let clock = CADisplayLink(target:self,selector:#selector(step(_:)))
            link = clock
            clock.add(to:.main,forMode:.common)
        } else { applyFrame(1) }
    }

    @objc private func step(_ clock: CADisplayLink) {
        if startTime == nil { startTime = clock.timestamp }
        guard let startTime else { return }
        applyFrame(min(1,max(0,(clock.targetTimestamp-startTime)/0.24)))
    }

    private func applyFrame(_ progress: CGFloat) {
        render?(progress)
        #if DEBUG
        frameProbe?()
        #endif
        if progress == 1 {
            stopFrames()
            zoomTransition = false
            scrollViewDidEndZooming(self,with:paper,atScale:zoomScale)
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        pinchPan = isZooming || panGestureRecognizer.numberOfTouches >= 2
        cancelZoomTransition()
        zoomStarted()
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        guard pinchGestureRecognizer?.state == .began || pinchGestureRecognizer?.state == .changed else { return }
        cancelZoomTransition()
        pinchPan = true
        zoomStarted()
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
        if pinchPan { target.pointee = contentOffset }
        pinchPan = false
    }
}

/// Recycle the view, never the previous request or its decoded image.
final class ReaderTile: UIView {
    let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style:.medium)
    private let retry = UIButton(type:.system)
    private var task: Task<Void,Never>?
    private var generation = 0
    private var request: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame:frame)
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        addSubview(spinner)
        retry.setTitle("图片加载失败，点此重试", for:.normal)
        retry.addAction(UIAction { [weak self] _ in self?.request?() }, for:.touchUpInside)
        addSubview(retry)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds
        spinner.center = CGPoint(x:bounds.midX,y:bounds.midY)
        retry.frame = CGRect(x:0,y:bounds.midY-24,width:bounds.width,height:48)
    }
    #if DEBUG
    func seed(_ image: UIImage) {
        generation &+= 1
        task?.cancel()
        spinner.stopAnimating()
        retry.isHidden = true
        imageView.image = image
    }
    #endif
    func recycle() {
        generation &+= 1
        task?.cancel()
        request = nil
        imageView.image = nil
        spinner.stopAnimating()
        removeFromSuperview()
    }
    deinit { task?.cancel() }

    func bind(chapter: String, file: String, offline: Bool, delaying: Bool,
              measured: @escaping (CGFloat) -> Void) {
        request = { [weak self] in
            guard let self else { return }
            self.generation &+= 1
            let ticket = self.generation
            self.imageView.image = nil
            self.task?.cancel()
            self.retry.isHidden = true
            self.spinner.startAnimating()
            self.task = Task { [weak self] in
                if delaying && (offline || ImagePipe.shared.cachedPage(chapter:chapter,file:file) == nil) {
                    try? await Task.sleep(nanoseconds:65_000_000)
                }
                guard !Task.isCancelled else { return }
                let image = await ReaderPageProvider.image(chapter:chapter, file:file,
                    stem:(file as NSString).deletingPathExtension, offline:offline)
                guard !Task.isCancelled, let self, self.generation == ticket else { return }
                self.spinner.stopAnimating()
                self.retry.isHidden = image != nil
                if let image {
                    measured(image.size.width / max(1,image.size.height))
                    guard self.generation == ticket else { return }
                    self.imageView.image = image
                }
            }
        }
        request?()
    }
}
