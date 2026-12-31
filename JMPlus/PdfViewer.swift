// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import PDFKit

/// In-app viewer for downloaded PDF files (system PDFKit, vertical continuous scroll).
struct LocalPdfView: View {
    let url: URL
    let title: String

    var body: some View {
        PdfKitView(url: url)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PdfKitView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .black
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        // Preserve the page and zoom during ordinary SwiftUI updates.
        guard uiView.document?.documentURL?.standardizedFileURL != url.standardizedFileURL else { return }
        uiView.document = PDFDocument(url: url)
    }
}
