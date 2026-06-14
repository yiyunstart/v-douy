import SwiftUI

struct SourceSelectionView: UIViewControllerRepresentable {
    let catalog: ContentCatalog

    func makeUIViewController(context: Context) -> SourceSelectionViewController {
        SourceSelectionViewController(catalog: catalog)
    }

    func updateUIViewController(_ uiViewController: SourceSelectionViewController, context: Context) {}
}
