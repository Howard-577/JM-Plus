import PDFKit
import SwiftUI

struct LocalPdfView: View {
    let url: URL
    let title: String

    var body: some View {
        DocumentSurface(source: url)
            .ignoresSafeArea(.container, edges: .bottom)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }

    private struct DocumentSurface: UIViewRepresentable {
        let source: URL

        func makeUIView(context: Context) -> PDFView {
            let reader = PDFView(frame: .zero)
            reader.backgroundColor = .black
            reader.displayDirection = .vertical
            reader.displayMode = .singlePageContinuous
            reader.autoScales = true
            return reader
        }

        func updateUIView(_ reader: PDFView, context: Context) {
            guard reader.document?.documentURL?.standardizedFileURL != source.standardizedFileURL else { return }
            reader.document = PDFDocument(url: source)
        }
    }
}
