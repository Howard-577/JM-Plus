import SwiftUI
import UIKit
import ImageIO

private enum Illustration {
    static let decoded = NSCache<NSString, UIImage>()

    static func load(_ file: URL, pixels: CGFloat) -> UIImage? {
        let limit = max(1, Int(pixels.rounded(.up)))
        let id = "\(limit):\(file.absoluteString)" as NSString
        if let ready = decoded.object(forKey: id) { return ready }
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true
        ]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let value = UIImage(cgImage: bitmap)
        decoded.setObject(value, forKey: id, cost: bitmap.bytesPerRow * bitmap.height)
        return value
    }
}

struct NovelBlockImage: View {
    let url: URL
    @State private var picture: UIImage?

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture).resizable().aspectRatio(contentMode: .fit)
            } else {
                Color.secondary.opacity(0.08).aspectRatio(1.4, contentMode: .fit)
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: url) {
            let file = url
            picture = nil
            let value = await Task.detached(priority: .userInitiated) {
                Illustration.load(file, pixels: 1242)
            }.value
            if !Task.isCancelled { picture = value }
        }
    }
}

final class NovelScrollMetrics: ObservableObject {
    var offset: CGFloat = 0
    var contentHeight: CGFloat = 0
    @Published private(set) var label = "1 / 1"

    func update(viewport: CGFloat) {
        guard viewport > 0, contentHeight > 0 else { return }
        let count = Int((contentHeight / viewport).rounded(.up))
        let position = min(count, 1 + Int(max(0, offset) / viewport))
        let value = "\(position) / \(count)"
        if value != label { label = value }
    }
}

struct NovelPageBadge: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.secondary).font(.caption2)
            .padding(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
            .background(.ultraThinMaterial, in: Capsule())
    }
}

struct NovelScrollIndicator: View {
    @ObservedObject var metrics: NovelScrollMetrics
    var body: some View { NovelPageBadge(text: metrics.label) }
}

struct ScrollViewTracker: UIViewRepresentable {
    let report: (CGFloat, CGFloat, CGFloat) -> Void

    final class Sensor: UIView {
        var report: ((CGFloat, CGFloat, CGFloat) -> Void)?
        private weak var owner: UIScrollView?
        private var subscriptions: [NSKeyValueObservation] = []
        private var scheduled = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            connect()
        }

        func connect() {
            var node = superview
            while let current = node, !(current is UIScrollView) { node = current.superview }
            let scroll: UIScrollView? = window == nil ? nil : (node as? UIScrollView)
            guard owner !== scroll else { return }
            subscriptions.removeAll()
            owner = scroll
            guard let scroll else { return }
            subscriptions = [
                scroll.observe(\.bounds) { [weak self] _, _ in self?.schedule() },
                scroll.observe(\.contentOffset) { [weak self] _, _ in self?.schedule() },
                scroll.observe(\.contentSize) { [weak self] _, _ in self?.schedule() }
            ]
            schedule()
        }

        private func schedule() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.scheduled = false
                guard let view = self?.owner else { return }
                self?.report?(view.contentOffset.y, view.contentSize.height, view.bounds.height)
            }
        }
    }

    func makeUIView(context: Context) -> Sensor {
        let sensor = Sensor(frame: .zero)
        sensor.isUserInteractionEnabled = false
        return sensor
    }

    func updateUIView(_ sensor: Sensor, context: Context) {
        sensor.report = report
        sensor.connect()
    }
}

// Keep the same paragraph boundaries and attachment positions for UTF-16 anchors.
private struct Typesetting {
    let size: CGFloat
    let sheet: CGSize
    let root: URL

    func compose(_ chapter: NovelChapter) -> NSAttributedString {
        let contents = NSMutableAttributedString(string: "")
        let regular = UIFont.systemFont(ofSize: size)
        let heading = NSMutableParagraphStyle()
        heading.paragraphSpacing = 0.9 * size
        heading.lineSpacing = 4
        let body = NSMutableParagraphStyle()
        body.firstLineHeadIndent = 2 * size
        body.paragraphSpacing = 0.3 * size
        body.lineSpacing = 0.45 * size

        func line(_ string: String, _ font: UIFont, _ style: NSParagraphStyle?) {
            var attributes: [NSAttributedString.Key: Any] = [.font: font]
            if let style {
                attributes[.paragraphStyle] = style
                attributes[.foregroundColor] = UIColor.label
            }
            contents.append(NSAttributedString(string: string + "\n", attributes: attributes))
        }

        line(chapter.title, .boldSystemFont(ofSize: 5 + size), heading)
        for part in chapter.contentBlocks {
            if part.kind == "image", let path = part.file {
                if let attachment = illustration(path) { contents.append(attachment) }
            } else if let text = part.text {
                for paragraph in text.components(separatedBy: "\n") {
                    let trimmed = paragraph.trimmingCharacters(in: .whitespaces)
                    line(trimmed, regular, trimmed.isEmpty ? nil : body)
                }
            }
        }
        return contents
    }

    private func illustration(_ relative: String) -> NSAttributedString? {
        let file = root.appendingPathComponent(relative)
        guard let bitmap = Illustration.load(file, pixels: 2 * sheet.width) else { return nil }
        let fit = min(1, sheet.width / bitmap.size.width, 0.92 * sheet.height / bitmap.size.height)
        let object = NSTextAttachment()
        object.bounds = CGRect(origin: .zero, size: CGSize(width: fit * bitmap.size.width,
                                                           height: fit * bitmap.size.height))
        object.image = bitmap
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.paragraphSpacing = 0.4 * size
        style.paragraphSpacingBefore = style.paragraphSpacing
        let separator = NSAttributedString(string: "\n", attributes: [
            .paragraphStyle: style, .font: UIFont.systemFont(ofSize: size)
        ])
        let fragment = NSMutableAttributedString(attributedString: separator)
        fragment.append(NSAttributedString(attachment: object))
        fragment.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 1, length: 1))
        fragment.append(separator)
        return fragment
    }
}

final class NovelChapterLayout {
    private let text: NSTextStorage
    private let engine = NSLayoutManager()
    private(set) var ranges: [NSRange] = []

    init(_ content: NSAttributedString, sheet: CGSize) {
        text = NSTextStorage(attributedString: content)
        text.addLayoutManager(engine)
        var next = 0
        repeat {
            let page = NSTextContainer(size: sheet)
            page.lineFragmentPadding = 0
            engine.addTextContainer(page)
            func span() -> NSRange {
                engine.ensureLayout(for: page)
                return engine.characterRange(forGlyphRange: engine.glyphRange(for: page), actualGlyphRange: nil)
            }
            var range = span()
            if NSMaxRange(range) <= next {
                page.size = CGSize(width: sheet.width, height: max(200_000, sheet.height))
                range = span()
            }
            ranges.append(range)
            guard NSMaxRange(range) > next else { break }
            next = NSMaxRange(range)
        } while next < text.length
    }

    func container(_ index: Int) -> NSTextContainer { engine.textContainers[index] }
}

enum NovelPager {
    static func buildAll(chapters: [NovelChapter], bookDir: URL, fontSize: CGFloat, pageSize: CGSize)
        -> (layouts: [NovelChapterLayout], pages: [(chapter: Int, page: Int)], chapterStarts: [Int]) {
        let format = Typesetting(size: fontSize, sheet: pageSize, root: bookDir)
        let book = chapters.map { NovelChapterLayout(format.compose($0), sheet: pageSize) }
        var index: [(Int, Int)] = []
        let starts = book.indices.map { chapter -> Int in
            let first = index.count
            index.append(contentsOf: book[chapter].ranges.indices.map { (chapter, $0) })
            return first
        }
        return (book, index, starts)
    }
}

struct NovelPageHost: UIViewControllerRepresentable {
    let layouts: [NovelChapterLayout]
    let pages: [(chapter: Int, page: Int)]
    let generation: Int
    @Binding var current: Int
    let onCenterTap: () -> Void

    func makeCoordinator() -> Navigator { Navigator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let reader = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: nil)
        let control = context.coordinator
        reader.delegate = control
        reader.dataSource = control
        let gesture = UITapGestureRecognizer(target: control, action: #selector(Navigator.tap(_:)))
        gesture.cancelsTouchesInView = false
        reader.view.addGestureRecognizer(gesture)
        control.sync(self, reader)
        return reader
    }

    func updateUIViewController(_ reader: UIPageViewController, context: Context) {
        context.coordinator.sync(self, reader)
    }

    final class Leaf: UIViewController {
        var number = 0
        var edition = 0
        var chapter: NovelChapterLayout?
    }

    final class Navigator: NSObject, UIPageViewControllerDelegate, UIPageViewControllerDataSource {
        private var model: NovelPageHost
        init(_ value: NovelPageHost) { model = value }

        func sync(_ value: NovelPageHost, _ reader: UIPageViewController) {
            model = value
            let visible = reader.viewControllers?.first as? Leaf
            let same = visible?.edition == model.generation
            if same && visible?.number == model.current { return }
            guard let leaf = page(model.current) else { return }
            let forward = (visible?.number ?? -1) < model.current
            reader.setViewControllers([leaf], direction: forward ? .forward : .reverse, animated: same)
        }

        private func page(_ position: Int) -> Leaf? {
            guard model.pages.indices.contains(position) else { return nil }
            let entry = model.pages[position]
            let chapter = model.layouts[entry.chapter]
            let leaf = Leaf()
            leaf.number = position
            leaf.edition = model.generation
            leaf.chapter = chapter
            let surface = UITextView(frame: .zero, textContainer: chapter.container(entry.page))
            surface.textContainerInset = .zero
            surface.backgroundColor = .clear
            surface.isEditable = false
            surface.isSelectable = false
            surface.isScrollEnabled = false
            leaf.view = surface
            return leaf
        }

        @objc func tap(_ event: UITapGestureRecognizer) {
            guard let host = event.view, host.bounds.width > 0 else { return }
            let fraction = event.location(in: host).x / host.bounds.width
            if fraction >= 0.32 && fraction <= 0.68 {
                model.onCenterTap()
                return
            }
            let next = model.current + (fraction < 0.32 ? -1 : 1)
            if model.pages.indices.contains(next) { model.current = next }
        }

        func pageViewController(_ reader: UIPageViewController, viewControllerBefore current: UIViewController) -> UIViewController? {
            guard let leaf = current as? Leaf else { return nil }
            return page(leaf.number - 1)
        }

        func pageViewController(_ reader: UIPageViewController, viewControllerAfter current: UIViewController) -> UIViewController? {
            guard let leaf = current as? Leaf else { return nil }
            return page(leaf.number + 1)
        }

        func pageViewController(_ reader: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            if completed, let leaf = reader.viewControllers?.first as? Leaf, leaf.edition == model.generation {
                model.current = leaf.number
            }
        }
    }
}
