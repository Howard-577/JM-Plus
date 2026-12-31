// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI

struct DetailCover: View {
    let albumID: String
    let source: Namespace.ID
    @Binding var showing: Bool
    let expanded: Bool
    @Binding var image: UIImage?
    @State private var failed = false
    @State private var retry = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var thumbnail: some View {
        Button { showing = true } label: {
            ZStack {
                Rectangle().fill(Color.white.opacity(0.07))
                if let image {
                    Image(uiImage:image).resizable().scaledToFill()
                } else if !failed {
                    ProgressView()
                }
            }
            .frame(width:96,height:128)
            .clipShape(RoundedRectangle(cornerRadius:10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("放大查看封面")
    }

    var body: some View {
        Group {
            if expanded {
                if #available(iOS 18.0, *), !reduce {
                    preview.navigationTransition(.zoom(sourceID:albumID,in:source))
                } else { preview }
            } else if #available(iOS 18.0, *), !reduce {
                thumbnail.matchedTransitionSource(id:albumID,in:source)
            } else { thumbnail }
        }
        .task(id:retry) { await load() }
    }

    private func load() async {
        guard image == nil else { return }
        #if DEBUG
        if albumID == "90000" && ProcessInfo.processInfo.arguments.contains("--sweep-test") {
            image = UIImage(systemName:"book.fill")
            return
        }
        #endif
        failed = false
        let original = await ImagePipe.shared.load(path:ImagePipe.coverPath(albumId:albumID),targetWidth:0)
        guard !Task.isCancelled else { return }
        image = original
        failed = original == nil
    }

    private var preview: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                CoverCanvas(image:image) { showing = false }.ignoresSafeArea()
            } else if failed {
                Button("封面加载失败，点此重试") { retry += 1 }
            } else {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment:.topTrailing) {
            Button { showing = false } label: {
                Image(systemName:"xmark").font(.headline).foregroundStyle(.white)
                    .frame(width:44,height:44).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassSurface(Circle(),interactive:true)
            .accessibilityLabel("关闭封面")
            .padding(16)
        }
        .interactiveDismissDisabled()
        .statusBarHidden()
    }
}

private struct CoverCanvas: UIViewRepresentable {
    let image: UIImage
    let close: () -> Void

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.prepare(zoom:true,preview:true)
        view.paper.addSubview(view.picture)
        return view
    }
    func updateUIView(_ view: Surface, context: Context) {
        view.dismissPreview = close
        view.picture.image = image
        view.setNeedsLayout()
    }

    final class Surface: ReaderCanvas {
        let picture = UIImageView()
        private var previous = CGSize.zero
        override func layoutSubviews() {
            super.layoutSubviews()
            guard previous != bounds.size, bounds.width > 0, bounds.height > 0 else { return }
            previous = bounds.size
            resizePage(previous)
            picture.frame = paper.bounds
            picture.contentMode = .scaleAspectFit
        }
    }
}
