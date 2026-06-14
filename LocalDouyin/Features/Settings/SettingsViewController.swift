import SwiftUI
import UIKit

final class SettingsViewController: UIHostingController<SettingsView> {
    init(catalog: ContentCatalog) {
        super.init(rootView: SettingsView(catalog: catalog))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let navigationBar = navigationController?.navigationBar {
            AppAppearance.applySettingsNavigationStyle(to: navigationItem, in: navigationBar)
        }
    }
}
