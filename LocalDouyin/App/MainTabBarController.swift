import UIKit

final class MainTabBarController: UITabBarController {
    private let catalog = ContentCatalog.shared

    override func viewDidLoad() {
        super.viewDidLoad()

        let feedVM = FeedViewModel(catalog: catalog, scope: .all, receivesFolderAlerts: true)
        let feedVC = FeedViewController(viewModel: feedVM)
        feedVC.tabBarItem = iconTabBarItem(
            systemName: "play.rectangle.fill",
            accessibilityLabel: "播放",
            tag: 0
        )

        let favoritesVM = FeedViewModel(catalog: catalog, scope: .favorites)
        let favoritesVC = FeedViewController(
            viewModel: favoritesVM,
            favoriteButtonMode: .removeFromFavorites,
            emptyMessage: "暂无收藏\n在播放页点击爱心收藏视频"
        )
        favoritesVC.tabBarItem = iconTabBarItem(
            systemName: "heart.fill",
            accessibilityLabel: "收藏",
            tag: 1
        )

        let settingsVC = SettingsViewController(catalog: catalog)
        settingsVC.tabBarItem = iconTabBarItem(
            systemName: "gearshape.fill",
            accessibilityLabel: "设置",
            tag: 2
        )

        viewControllers = [
            UINavigationController(rootViewController: feedVC),
            UINavigationController(rootViewController: favoritesVC),
            UINavigationController(rootViewController: settingsVC),
        ]

        AppAppearance.configureTransparentChrome()
        tabBar.isTranslucent = true
        delegate = self

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(personFeedFilterDidActivate),
            name: .personFeedFilterDidActivate,
            object: nil
        )

        if let nav = viewControllers?.first as? UINavigationController {
            updateChromeStyle(dark: true, navigationBar: nav.navigationBar)
        }
        updateTabBarStyle(dark: true)
    }

    @objc private func personFeedFilterDidActivate() {
        selectedIndex = 0
    }

    private func iconTabBarItem(systemName: String, accessibilityLabel: String, tag: Int) -> UITabBarItem {
        let item = UITabBarItem(
            title: "",
            image: UIImage(systemName: systemName),
            tag: tag
        )
        item.accessibilityLabel = accessibilityLabel
        return item
    }
}

extension MainTabBarController: UITabBarControllerDelegate {
    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        guard let nav = viewController as? UINavigationController,
              let top = nav.topViewController else { return }

        let isDarkChrome = top is FeedViewController
        updateChromeStyle(dark: isDarkChrome, navigationBar: nav.navigationBar)
        updateTabBarStyle(dark: isDarkChrome)
    }

    private func updateTabBarStyle(dark: Bool) {
        let appearance = UITabBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear
        appearance.shadowColor = .clear

        let normalColor = dark ? UIColor.white.withAlphaComponent(0.55) : UIColor.secondaryLabel
        let selectedColor = dark ? UIColor.white : UIColor.label

        [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance].forEach { item in
            item.normal.iconColor = normalColor
            item.normal.titleTextAttributes = [.foregroundColor: UIColor.clear]
            item.selected.iconColor = selectedColor
            item.selected.titleTextAttributes = [.foregroundColor: UIColor.clear]
        }

        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
        tabBar.tintColor = selectedColor
        tabBar.unselectedItemTintColor = normalColor
    }

    private func updateChromeStyle(dark: Bool, navigationBar: UINavigationBar) {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear
        appearance.shadowColor = .clear

        if dark {
            appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
            navigationBar.tintColor = .white
        } else {
            appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
            navigationBar.tintColor = .systemBlue
        }

        navigationBar.standardAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
        navigationBar.compactAppearance = appearance
    }
}
