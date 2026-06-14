import UIKit

enum AppAppearance {
    static func configureTransparentChrome() {
        configureNavigationBar()
        configureTabBar()
    }

    static func configureNavigationBar() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear
        appearance.shadowColor = .clear

        let titleAttributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: UIColor.white,
        ]
        appearance.titleTextAttributes = titleAttributes
        appearance.largeTitleTextAttributes = titleAttributes

        let navBar = UINavigationBar.appearance()
        navBar.isTranslucent = true
        navBar.tintColor = .white
        navBar.standardAppearance = appearance
        navBar.scrollEdgeAppearance = appearance
        navBar.compactAppearance = appearance
        if #available(iOS 15.0, *) {
            navBar.compactScrollEdgeAppearance = appearance
        }
    }

    static func configureTabBar() {
        let appearance = UITabBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear
        appearance.shadowColor = .clear

        let normalColor = UIColor.white.withAlphaComponent(0.55)
        let selectedColor = UIColor.white

        [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance].forEach { item in
            item.normal.iconColor = normalColor
            item.normal.titleTextAttributes = [.foregroundColor: UIColor.clear]
            item.selected.iconColor = selectedColor
            item.selected.titleTextAttributes = [.foregroundColor: UIColor.clear]
        }

        let tabBar = UITabBar.appearance()
        tabBar.isTranslucent = true
        tabBar.tintColor = selectedColor
        tabBar.unselectedItemTintColor = normalColor
        tabBar.standardAppearance = appearance
        if #available(iOS 15.0, *) {
            tabBar.scrollEdgeAppearance = appearance
        }
    }

    /// 设置 / 内容页使用浅色界面时的导航栏样式。
    static func applySettingsNavigationStyle(to navigationItem: UINavigationItem, in navigationBar: UINavigationBar?) {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear
        appearance.shadowColor = .clear
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        navigationBar?.tintColor = .systemBlue
        navigationBar?.standardAppearance = appearance
        navigationBar?.scrollEdgeAppearance = appearance
        navigationBar?.compactAppearance = appearance
    }
}
