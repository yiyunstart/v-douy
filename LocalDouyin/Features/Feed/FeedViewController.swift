import AVFoundation
import Combine
import SwiftUI
import UIKit

enum FavoriteButtonMode {
    case hidden
    case toggle
    case removeFromFavorites
}

final class FeedViewController: UIViewController {
    private let viewModel: FeedViewModel
    private let favoriteButtonMode: FavoriteButtonMode
    private let metadataProvider: VideoDisplayMetadataProviding
    private let focusController = FocusIndexController()
    private let thumbnailPipeline = ThumbnailPipeline.shared
    private let playerHost = FullscreenPlayerHostView()
    private lazy var danmakuOverlay: DanmakuOverlayView = {
        let view = DanmakuOverlayView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    private lazy var contentSafetyOverlay: ContentSafetyOverlayView = {
        let view = ContentSafetyOverlayView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    private lazy var visionLabOverlay: VisionLabOverlayView = {
        let view = VisionLabOverlayView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    private lazy var visionLabHUD: VisionLabHUDView = {
        let view = VisionLabHUDView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    private lazy var audioReactiveOverlay: AudioReactiveOverlayView = {
        let view = AudioReactiveOverlayView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    private lazy var rhythmTapOverlay: RhythmTapOverlayView = {
        let view = RhythmTapOverlayView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    private lazy var playbackCoordinator = FeedPlaybackCoordinator(
        playerHost: playerHost,
        metadataProvider: metadataProvider
    )
    private let personStore = PersonLibraryStore.shared
    private lazy var confirmedPersonAvatarStack: PersonAvatarStackView = {
        let view = PersonAvatarStackView(layout: .confirmedBesideFavorite, style: .confirmed)
        return view
    }()

    private var cancellables = Set<AnyCancellable>()
    private var coverLoadTasks: [Int: Task<Void, Never>] = [:]
    private var focusedItemID: String?
    private var pendingPersonFilterSeekTimestamp: TimeInterval?
    private var personAvatarRefreshToken = UUID()
    private var currentPersonEntries: [(id: UUID, image: UIImage?, name: String)] = []
    private var danmakuSessionKey: String?
    private var danmakuStreamContext: PersonDanmakuContext?
    private var danmakuAvatarImage: UIImage?
    private var isFocusedVideoPlaying = false
    private var mountedPlayerIndex: Int?
    private var pendingPlayerMountIndex: Int?

    private lazy var personFilterBanner: UIVisualEffectView = {
        let effect = UIBlurEffect(style: .systemThinMaterialDark)
        let view = UIVisualEffectView(effect: effect)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.layer.cornerRadius = 12
        view.clipsToBounds = true
        view.isHidden = true
        return view
    }()

    private lazy var personFilterLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var clearPersonFilterButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = "清除"
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(clearPersonFilter), for: .touchUpInside)
        return button
    }()

    private lazy var favoriteButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.image = UIImage(systemName: "heart")
        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(toggleFavorite), for: .touchUpInside)
        button.accessibilityLabel = "收藏"
        return button
    }()

    private lazy var deleteButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.image = UIImage(systemName: "trash")
        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(deleteCurrentVideo), for: .touchUpInside)
        button.accessibilityLabel = "删除"
        return button
    }()

    private lazy var highlightExcerptButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.image = UIImage(systemName: "bolt.fill")
        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(toggleHighlightExcerpt), for: .touchUpInside)
        button.accessibilityLabel = "高能节选"
        return button
    }()

    private lazy var collectionView: UICollectionView = {
        let layout = FeedLayout()
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .black
        collectionView.isPagingEnabled = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.decelerationRate = .fast
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.register(FeedCell.self, forCellWithReuseIdentifier: FeedCell.reuseIdentifier)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        return collectionView
    }()

    private lazy var emptyLabel: UILabel = {
        let label = UILabel()
        label.text = emptyMessage
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 16)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.isHidden = true
        return label
    }()

    private let emptyMessage: String

    private var showsFavoriteButton: Bool {
        favoriteButtonMode != .hidden
    }

    init(
        viewModel: FeedViewModel,
        favoriteButtonMode: FavoriteButtonMode = .toggle,
        metadataProvider: VideoDisplayMetadataProviding = VideoDisplayMetadataProvider(),
        emptyMessage: String = "暂无本地视频\n请前往「设置 → 内容来源」添加相册或文件夹"
    ) {
        self.viewModel = viewModel
        self.favoriteButtonMode = favoriteButtonMode
        self.metadataProvider = metadataProvider
        self.emptyMessage = emptyMessage
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        extendedLayoutIncludesOpaqueBars = true
        edgesForExtendedLayout = [.top, .bottom]

        view.addSubview(collectionView)
        view.addSubview(contentSafetyOverlay)
        view.addSubview(visionLabOverlay)
        view.addSubview(visionLabHUD)
        view.addSubview(audioReactiveOverlay)
        view.addSubview(danmakuOverlay)
        view.addSubview(rhythmTapOverlay)
        view.addSubview(highlightExcerptButton)
        if showsFavoriteButton {
            view.addSubview(favoriteButton)
            view.addSubview(deleteButton)
        }
        view.addSubview(confirmedPersonAvatarStack)
        view.addSubview(personFilterBanner)
        personFilterBanner.contentView.addSubview(personFilterLabel)
        personFilterBanner.contentView.addSubview(clearPersonFilterButton)
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentSafetyOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            contentSafetyOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentSafetyOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentSafetyOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            visionLabOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            visionLabOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            visionLabOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            visionLabOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            visionLabHUD.topAnchor.constraint(equalTo: view.topAnchor),
            visionLabHUD.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            visionLabHUD.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            visionLabHUD.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            audioReactiveOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            audioReactiveOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            audioReactiveOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            audioReactiveOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            danmakuOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            danmakuOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            danmakuOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            danmakuOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            rhythmTapOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            rhythmTapOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            rhythmTapOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rhythmTapOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])

        if showsFavoriteButton {
            NSLayoutConstraint.activate([
                favoriteButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
                favoriteButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),

                deleteButton.trailingAnchor.constraint(equalTo: favoriteButton.trailingAnchor),
                deleteButton.topAnchor.constraint(equalTo: favoriteButton.bottomAnchor, constant: 12),

                confirmedPersonAvatarStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
                confirmedPersonAvatarStack.bottomAnchor.constraint(equalTo: favoriteButton.topAnchor, constant: -10),
            ])
        } else {
            NSLayoutConstraint.activate([
                confirmedPersonAvatarStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
                confirmedPersonAvatarStack.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -40),
            ])
        }

        NSLayoutConstraint.activate([
            personFilterBanner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            personFilterBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            personFilterBanner.trailingAnchor.constraint(lessThanOrEqualTo: confirmedPersonAvatarStack.leadingAnchor, constant: -12),

            personFilterLabel.topAnchor.constraint(equalTo: personFilterBanner.contentView.topAnchor, constant: 8),
            personFilterLabel.leadingAnchor.constraint(equalTo: personFilterBanner.contentView.leadingAnchor, constant: 12),
            personFilterLabel.bottomAnchor.constraint(equalTo: personFilterBanner.contentView.bottomAnchor, constant: -8),

            clearPersonFilterButton.centerYAnchor.constraint(equalTo: personFilterLabel.centerYAnchor),
            clearPersonFilterButton.leadingAnchor.constraint(equalTo: personFilterLabel.trailingAnchor, constant: 8),
            clearPersonFilterButton.trailingAnchor.constraint(equalTo: personFilterBanner.contentView.trailingAnchor, constant: -8),

            highlightExcerptButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            highlightExcerptButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
        ])

        confirmedPersonAvatarStack.onPersonTapped = { [weak self] personID in
            self?.presentPersonAction(for: personID)
        }

        playbackCoordinator.delegate = self
        focusController.delegate = self
        focusController.itemCountProvider = { [weak self] in
            self?.viewModel.items.count ?? 0
        }

        bindViewModel()
        bindPersonLibrary()
        bindAudioAnalysis()
        bindHighlightExcerpt()
        updateHighlightExcerptButton()
        ContentSafetyEngine.shared.bind(overlay: contentSafetyOverlay)
        VisionLabEngine.shared.bind(overlay: visionLabOverlay, hud: visionLabHUD)
        AudioAnalysisEngine.shared.bind(
            overlay: audioReactiveOverlay,
            rhythmOverlay: rhythmTapOverlay
        )

        if viewModel.shouldLoadCatalogOnStart {
            viewModel.loadContent()
        } else {
            updateEmptyState()
            collectionView.reloadData()
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        collectionView.addGestureRecognizer(tap)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        if viewModel.isFavoritesScope {
            viewModel.refreshFromCurrentPlaylist()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let nextIsFeed = (tabBarController?.selectedViewController as? UINavigationController)?
            .topViewController is FeedViewController
        if !nextIsFeed {
            navigationController?.setNavigationBarHidden(false, animated: animated)
        }
        viewModel.setFeedVisible(false)
        playbackCoordinator.isFeedVisible = false
        unmountPlayerHost()
        playbackCoordinator.suspend(showCoverAt: focusController.focusedIndex)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        viewModel.setFeedVisible(true)
        playbackCoordinator.isFeedVisible = true
        resumePlaybackIfNeeded()
        refreshPersonAvatars()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            let size = collectionView.bounds.size
            if layout.itemSize != size, size.height > 0 {
                layout.itemSize = size
                layout.invalidateLayout()
            }
        }
        reloadCoversForVisibleCells()
        bringPlaybackOverlaySubviewsToFront()
    }

    private func bringPlaybackOverlaySubviewsToFront() {
        view.bringSubviewToFront(visionLabOverlay)
        view.bringSubviewToFront(visionLabHUD)
        view.bringSubviewToFront(audioReactiveOverlay)
        view.bringSubviewToFront(danmakuOverlay)
        view.bringSubviewToFront(rhythmTapOverlay)
        view.bringSubviewToFront(highlightExcerptButton)
        view.bringSubviewToFront(confirmedPersonAvatarStack)
        view.bringSubviewToFront(personFilterBanner)
        if showsFavoriteButton {
            view.bringSubviewToFront(favoriteButton)
            view.bringSubviewToFront(deleteButton)
        }
        view.bringSubviewToFront(emptyLabel)
    }

    deinit {
        coverLoadTasks.values.forEach { $0.cancel() }
        NotificationCenter.default.removeObserver(self)
    }

    private func bindAudioAnalysis() {
        audioReactiveOverlay.onSeek = { [weak self] time in
            self?.playbackCoordinator.seekCurrentVideo(to: time)
        }

        AudioAnalysisEngine.shared.onSnapshotUpdated = { [weak self] snapshot in
            guard let self else { return }
            if VisionLabPreferences.beatSyncEnabled {
                VisionLabEngine.shared.applyBeatPulse(snapshot.beatPulse)
            }
            if AudioAnalysisPreferences.danmakuEnergySyncEnabled {
                self.danmakuOverlay.updateEnergyLevel(snapshot.energy)
            }
        }
    }

    private func bindHighlightExcerpt() {
        HighlightExcerptPreferences.preferencesDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.updateHighlightExcerptButton()
                if HighlightExcerptPreferences.isEnabled {
                    self.playbackCoordinator.restartHighlightExcerptIfNeeded()
                    HighlightExcerptAnalysisPrewarm.shared.schedule(
                        items: self.viewModel.items,
                        focusIndex: self.focusController.focusedIndex
                    )
                } else {
                    self.playbackCoordinator.stopHighlightExcerpt()
                }
            }
            .store(in: &cancellables)
    }

    private func updateHighlightExcerptButton() {
        let enabled = HighlightExcerptPreferences.isEnabled
        highlightExcerptButton.configuration?.baseForegroundColor = enabled ? .systemYellow : .white
        highlightExcerptButton.accessibilityLabel = enabled ? "关闭高能节选" : "开启高能节选"
        highlightExcerptButton.accessibilityValue = enabled ? "已开启" : "已关闭"
    }

    @objc private func toggleHighlightExcerpt() {
        HighlightExcerptPreferences.isEnabled.toggle()
        updateHighlightExcerptButton()
        if HighlightExcerptPreferences.isEnabled {
            playbackCoordinator.restartHighlightExcerptIfNeeded()
            HighlightExcerptAnalysisPrewarm.shared.schedule(
                items: viewModel.items,
                focusIndex: focusController.focusedIndex
            )
        } else {
            playbackCoordinator.stopHighlightExcerpt()
        }
    }

    private func bindPersonLibrary() {
        personStore.storeDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshPersonAvatars()
            }
            .store(in: &cancellables)

        PersonLibraryPreferences.preferencesDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshPersonAvatars()
                self?.applyDanmakuPreferenceChange()
            }
            .store(in: &cancellables)

        PersonFeedFilter.shared.filterDidChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.updatePersonFilterBanner()
            }
            .store(in: &cancellables)
    }

    private func updatePersonFilterBanner() {
        guard !viewModel.isFavoritesScope, let name = viewModel.activePersonFilterName else {
            personFilterBanner.isHidden = true
            return
        }
        personFilterLabel.text = "正在看：\(name)"
        personFilterBanner.isHidden = false
    }

    @objc private func clearPersonFilter() {
        PersonFeedFilter.shared.clear()
    }

    private func presentPersonAction(for personID: UUID) {
        guard currentPersonEntries.contains(where: { $0.id == personID }) else { return }

        let sheet = PersonFeedProfileSheet(
            personID: personID,
            onPlayVideo: { [weak self] mediaItemID in
                self?.dismiss(animated: true) {
                    self?.startPersonFilteredPlayback(personID: personID, mediaItemID: mediaItemID)
                }
            },
            onCorrectionComplete: { [weak self] in
                self?.refreshPersonAvatars()
            },
            onPersonRemoved: { [weak self] in
                self?.dismiss(animated: true) {
                    self?.refreshPersonAvatars()
                }
            }
        )
        let hosting = UIHostingController(rootView: sheet)
        hosting.modalPresentationStyle = .pageSheet
        present(hosting, animated: true)
    }

    private func startPersonFilteredPlayback(personID: UUID, mediaItemID: String) {
        let personName: String
        if let person = try? personStore.allPersons().first(where: { $0.id == personID }) {
            personName = personStore.displayName(for: person)
        } else {
            personName = "TA"
        }
        let seekTimestamp = try? personStore.bestTimestamp(forPersonID: personID, mediaItemID: mediaItemID)
        PersonFeedFilter.shared.apply(
            personID: personID,
            personName: personName,
            startAt: mediaItemID,
            seekTo: seekTimestamp
        )
    }

    private func refreshPersonAvatars(for index: Int? = nil) {
        guard PersonLibraryPreferences.isEnabled, !viewModel.isEmpty else {
            confirmedPersonAvatarStack.isHidden = true
            return
        }

        let targetIndex = index ?? focusController.focusedIndex
        guard viewModel.items.indices.contains(targetIndex) else {
            confirmedPersonAvatarStack.isHidden = true
            return
        }

        let mediaItem = viewModel.items[targetIndex]
        let token = UUID()
        personAvatarRefreshToken = token

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let entries: [PersonLibraryStore.FeedPersonAvatarEntry]
            do {
                entries = try self.personStore.feedPersonAvatarEntries(for: mediaItem.id)
            } catch {
                entries = []
            }

            let avatarEntries = entries.map { ($0.id, $0.image, $0.name) }

            DispatchQueue.main.async { [weak self] in
                guard let self, self.personAvatarRefreshToken == token else { return }
                guard self.viewModel.items.indices.contains(self.focusController.focusedIndex),
                      self.viewModel.items[self.focusController.focusedIndex].id == mediaItem.id else {
                    return
                }
                self.currentPersonEntries = avatarEntries
                self.confirmedPersonAvatarStack.configure(with: avatarEntries)
                if self.isFocusedVideoPlaying {
                    self.startPersonDanmakuStream(for: mediaItem)
                }
            }
        }
    }

    private func applyDanmakuPreferenceChange() {
        guard isFocusedVideoPlaying,
              viewModel.items.indices.contains(focusController.focusedIndex) else {
            stopPersonDanmaku()
            return
        }
        if PersonLibraryPreferences.isEnabled, PersonLibraryPreferences.danmakuEnabled {
            startPersonDanmakuStream(for: viewModel.items[focusController.focusedIndex])
        } else {
            stopPersonDanmaku()
        }
    }

    private func stopPersonDanmaku() {
        danmakuSessionKey = nil
        danmakuStreamContext = nil
        danmakuAvatarImage = nil
        danmakuOverlay.stopContinuousStream()
    }

    private struct DanmakuSubject {
        let id: UUID
        let name: String
    }

    private func resolveDanmakuSubject(for mediaItemID: String) -> DanmakuSubject? {
        if let cached = currentPersonEntries.first(where: { $0.image != nil }) {
            return DanmakuSubject(id: cached.id, name: cached.name)
        }
        guard let entries = try? personStore.feedPersonAvatarEntries(for: mediaItemID) else {
            return nil
        }
        if let entry = entries.first(where: { $0.image != nil }) {
            return DanmakuSubject(id: entry.id, name: entry.name)
        }
        if let entry = entries.first {
            return DanmakuSubject(id: entry.id, name: entry.name)
        }
        return nil
    }

    private func startPersonDanmakuStream(for mediaItem: MediaItem) {
        guard PersonLibraryPreferences.isEnabled, PersonLibraryPreferences.danmakuEnabled else { return }
        guard isFocusedVideoPlaying else { return }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            guard let subject = self.resolveDanmakuSubject(for: mediaItem.id) else { return }

            let streamKey = "\(mediaItem.id)-\(subject.id.uuidString)"
            let person = self.personStore.person(id: subject.id)
            let bio = person.flatMap { self.personStore.bio(for: $0) }
            let context = PersonDanmakuContext(
                personID: subject.id,
                personName: subject.name,
                mediaItemID: mediaItem.id,
                bio: bio
            )

            DispatchQueue.main.async { [weak self] in
                self?.beginPersonDanmakuStream(
                    context: context,
                    streamKey: streamKey,
                    mediaItemID: mediaItem.id,
                    person: person
                )
            }
        }
    }

    private func resolveDanmakuAvatar(personID: UUID, mediaItemID: String, person: Person?) -> UIImage? {
        if let cached = currentPersonEntries.first(where: { $0.id == personID })?.image {
            return cached
        }
        if let person {
            return personStore.feedPortraitImage(for: person)
        }
        return nil
    }

    private func beginPersonDanmakuStream(
        context: PersonDanmakuContext,
        streamKey: String,
        mediaItemID: String,
        person: Person?
    ) {
        let avatarImage = resolveDanmakuAvatar(
            personID: context.personID,
            mediaItemID: mediaItemID,
            person: person
        )
        guard PersonLibraryPreferences.isEnabled,
              PersonLibraryPreferences.danmakuEnabled,
              isFocusedVideoPlaying else {
            return
        }
        guard focusController.focusedIndex < viewModel.items.count,
              viewModel.items[focusController.focusedIndex].id == mediaItemID else {
            return
        }
        guard danmakuSessionKey != streamKey else { return }

        bringPlaybackOverlaySubviewsToFront()
        danmakuOverlay.layoutIfNeeded()

        guard danmakuOverlay.bounds.width > 0, danmakuOverlay.bounds.height > 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.beginPersonDanmakuStream(
                    context: context,
                    streamKey: streamKey,
                    mediaItemID: mediaItemID,
                    person: person
                )
            }
            return
        }

        danmakuSessionKey = streamKey
        danmakuStreamContext = context
        danmakuAvatarImage = avatarImage
        danmakuOverlay.startContinuousStream(
            messageProvider: { [weak self] in
                guard let context = self?.danmakuStreamContext else { return nil }
                let preferSpeech = AudioAnalysisPreferences.speechDanmakuEnabled
                    && AudioAnalysisEngine.shared.isSpeechAtCurrentTime()
                return PersonDanmakuService.randomLine(context: context, preferSpeech: preferSpeech)
            },
            avatarImage: avatarImage
        )
    }

    private func bindViewModel() {
        viewModel.onItemsUpdated = { [weak self] resetToStart in
            guard let self else { return }
            self.applyItemsToUI(resetToStart: resetToStart)
        }

        viewModel.onError = { [weak self] error in
            self?.presentError(error)
        }

        viewModel.onDeleteError = { [weak self] error in
            self?.presentDeleteError(error)
        }

        viewModel.onFolderAccessLost = { [weak self] names in
            guard let self, !names.isEmpty else { return }
            let list = names.joined(separator: "、")
            let alert = UIAlertController(
                title: "文件夹授权已失效",
                message: "「\(list)」无法访问，可能因重新安装了 App。请到「设置 → 内容来源」重新选择该文件夹。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "知道了", style: .default))
            self.present(alert, animated: true)
        }
    }

    private func applyItemsToUI(resetToStart: Bool) {
        let wasEmpty = viewModel.isEmpty || collectionView.numberOfItems(inSection: 0) == 0
        let pendingFocus = PersonFeedFilter.shared.consumePendingPlaybackFocus()
        let anchorID = pendingFocus.mediaItemID
            ?? focusedItemID
            ?? PlaybackCacheStore.shared.restoreSessionAnchorID()
            ?? currentFocusedItemID()
        let pendingSeekTimestamp = pendingFocus.seekTimestamp
        pendingPersonFilterSeekTimestamp = pendingSeekTimestamp
        let previousIndex = focusController.focusedIndex

        updateEmptyState()
        updatePersonFilterBanner()
        cancelAllCoverLoads()
        unmountPlayerHost()
        playerHost.detach(clearCover: true)
        stopPersonDanmaku()
        isFocusedVideoPlaying = false
        playbackCoordinator.stopHighlightExcerpt()
        playbackCoordinator.updateItems(viewModel.items)
        collectionView.reloadData()
        view.layoutIfNeeded()

        guard !viewModel.items.isEmpty else {
            playbackCoordinator.suspend(showCoverAt: nil)
            return
        }

        let targetIndex = FeedFocusResolver.targetIndex(
            previousFocusedID: resetToStart || wasEmpty ? nil : anchorID,
            previousIndex: previousIndex,
            items: viewModel.items,
            resetToStart: resetToStart || wasEmpty
        )
        focusController.reset(to: targetIndex)
        scrollToPage(targetIndex, animated: false)
        rememberFocusedItem(at: targetIndex)

        guard isFeedVisible else { return }

        playbackCoordinator.activate(focusIndex: targetIndex)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadCoversForVisibleCells()
            self.focusController.commitFocus(from: self.collectionView, force: true)
            self.applyPendingPersonFilterSeekIfNeeded()
        }
    }

    private func updateEmptyState() {
        emptyLabel.isHidden = !viewModel.isEmpty
        collectionView.isHidden = viewModel.isEmpty
        highlightExcerptButton.isHidden = viewModel.isEmpty
        if showsFavoriteButton {
            favoriteButton.isHidden = viewModel.isEmpty
            deleteButton.isHidden = viewModel.isEmpty
        }
        if viewModel.isEmpty || !PersonLibraryPreferences.isEnabled {
            confirmedPersonAvatarStack.isHidden = true
        }
    }

    private var isFeedVisible: Bool {
        isViewLoaded && view.window != nil
    }

    private func resumePlaybackIfNeeded() {
        guard isFeedVisible, !viewModel.items.isEmpty else { return }
        let index = focusController.focusedIndex
        guard viewModel.items.indices.contains(index) else { return }
        playbackCoordinator.activate(focusIndex: index)
        updateFavoriteButton(for: index)
        DispatchQueue.main.async { [weak self] in
            self?.applyPendingPersonFilterSeekIfNeeded()
        }
    }

    private func applyPendingPersonFilterSeekIfNeeded() {
        guard let timestamp = pendingPersonFilterSeekTimestamp else { return }
        pendingPersonFilterSeekTimestamp = nil
        playbackCoordinator.seekCurrentVideo(to: timestamp)
    }

    private func currentFocusedItemID() -> String? {
        let index = focusController.focusedIndex
        guard viewModel.items.indices.contains(index) else { return nil }
        return viewModel.items[index].id
    }

    private func rememberFocusedItem(at index: Int) {
        guard viewModel.items.indices.contains(index) else {
            focusedItemID = nil
            return
        }
        focusedItemID = viewModel.items[index].id
        PlaybackCacheStore.shared.scheduleSessionSave(focusItemID: focusedItemID)
    }

    private func scrollToPage(_ index: Int, animated: Bool) {
        let pageHeight = max(collectionView.bounds.height, 1)
        collectionView.setContentOffset(CGPoint(x: 0, y: CGFloat(index) * pageHeight), animated: animated)
    }

    private func updateFavoriteButton(for index: Int) {
        guard showsFavoriteButton, viewModel.items.indices.contains(index) else { return }
        let item = viewModel.items[index]

        switch favoriteButtonMode {
        case .hidden:
            break
        case .toggle:
            let filled = FavoriteStore.shared.isFavorite(item)
            favoriteButton.configuration?.image = UIImage(systemName: filled ? "heart.fill" : "heart")
            favoriteButton.configuration?.baseForegroundColor = filled ? .systemPink : .white
            favoriteButton.accessibilityLabel = filled ? "取消收藏" : "收藏"
        case .removeFromFavorites:
            favoriteButton.configuration?.image = UIImage(systemName: "heart.fill")
            favoriteButton.configuration?.baseForegroundColor = .systemPink
            favoriteButton.accessibilityLabel = "取消收藏"
        }
    }

    @objc private func toggleFavorite() {
        let index = focusController.focusedIndex
        guard viewModel.items.indices.contains(index) else { return }
        FavoriteStore.shared.toggle(viewModel.items[index])

        switch favoriteButtonMode {
        case .toggle:
            updateFavoriteButton(for: index)
        case .removeFromFavorites, .hidden:
            break
        }
    }

    @objc private func deleteCurrentVideo() {
        let index = focusController.focusedIndex
        guard viewModel.items.indices.contains(index) else { return }
        let item = viewModel.items[index]
        let title = item.displayName ?? "该视频"
        let message: String
        switch item.source {
        case .photoLibrary:
            message = "将从相册中永久删除「\(title)」，此操作不可撤销。"
        case .fileSystem:
            message = "将删除文件「\(title)」，此操作不可撤销。"
        }

        let alert = UIAlertController(title: "删除视频", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            self?.viewModel.deleteMediaItem(at: index)
        })
        present(alert, animated: true)
    }

    private func advanceToNextVideo(animated: Bool) {
        let next = focusController.focusedIndex + 1
        guard next < viewModel.items.count else { return }
        scrollToPage(next, animated: animated)
        if !animated {
            focusController.commitFocus(to: next)
        }
    }

    private func thumbnailSize() -> CGSize {
        let size = collectionView.bounds.size
        if size.width > 0, size.height > 0 { return size }
        return view.bounds.size
    }

    private func reloadCoversForVisibleCells() {
        let size = thumbnailSize()
        guard size.width > 0, size.height > 0 else { return }

        for visibleCell in collectionView.visibleCells {
            guard let cell = visibleCell as? FeedCell,
                  let indexPath = collectionView.indexPath(for: cell) else { continue }
            let item = viewModel.items[indexPath.item]
            loadCover(for: item, index: indexPath.item, into: cell, size: size)
        }
    }

    private func loadCover(for item: MediaItem, index: Int, into cell: FeedCell, size: CGSize? = nil) {
        let targetSize = size ?? thumbnailSize()
        guard targetSize.width > 0, targetSize.height > 0 else { return }
        let metadata = metadataProvider.metadata(for: item)

        coverLoadTasks[index]?.cancel()
        cell.coverLoadToken = index

        coverLoadTasks[index] = Task { [weak self, weak cell] in
            guard let self else { return }
            let image = await self.thumbnailPipeline.loadThumbnail(
                for: item,
                size: targetSize,
                displayMetadata: metadata
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let cell, cell.coverLoadToken == index else { return }
                cell.applyDisplayMetadata(metadata)
                cell.setCover(image)
            }
        }
    }

    private func cancelAllCoverLoads() {
        coverLoadTasks.values.forEach { $0.cancel() }
        coverLoadTasks.removeAll()
    }

    private func cell(at index: Int) -> FeedCell? {
        guard viewModel.items.indices.contains(index) else { return nil }
        return collectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? FeedCell
    }

    private func mountPlayerHost(at index: Int) {
        guard viewModel.items.indices.contains(index) else { return }
        collectionView.layoutIfNeeded()

        guard let cell = cell(at: index) else {
            pendingPlayerMountIndex = index
            return
        }

        pendingPlayerMountIndex = nil
        if mountedPlayerIndex == index, playerHost.superview === cell.playerSlotView {
            return
        }

        cell.showCover()
        cell.mountPlayerHost(playerHost)
        mountedPlayerIndex = index
    }

    private func unmountPlayerHost() {
        playerHost.removeFromSuperview()
        mountedPlayerIndex = nil
        pendingPlayerMountIndex = nil
    }

    private func showCoverOnPreviousCell(before index: Int) {
        guard let mounted = mountedPlayerIndex, mounted != index else { return }
        cell(at: mounted)?.showCover()
    }

    private func applyDisplayLayout(at index: Int, reloadCover: Bool) {
        guard viewModel.items.indices.contains(index) else { return }
        let metadata = metadataProvider.metadata(for: viewModel.items[index])
        if index == focusController.focusedIndex, isFocusedVideoPlaying {
            VisionLabEngine.shared.updateDisplayMetadata(metadata)
            ContentSafetyEngine.shared.updateDisplayMetadata(metadata)
        }
        if let cell = cell(at: index) {
            cell.applyDisplayMetadata(metadata)
            if reloadCover {
                loadCover(for: viewModel.items[index], index: index, into: cell)
            }
        }
    }

    private func finalizeScrollFocus(_ scrollView: UIScrollView) {
        focusController.commitFocus(from: scrollView)
    }

    @objc private func handleTap() {
        playbackCoordinator.togglePlayPause()
    }

    @objc private func appWillResignActive() {
        playbackCoordinator.handleAppWillResignActive()
    }

    private func presentError(_ error: Error) {
        let alert = UIAlertController(title: "加载失败", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "重试", style: .default) { [weak self] _ in
            self?.viewModel.loadContent()
        })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(alert, animated: true)
    }

    private func presentDeleteError(_ error: Error) {
        let alert = UIAlertController(title: "删除失败", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        present(alert, animated: true)
    }
}

extension FeedViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        viewModel.items.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: FeedCell.reuseIdentifier,
            for: indexPath
        ) as? FeedCell else {
            return UICollectionViewCell()
        }

        let item = viewModel.items[indexPath.item]
        let metadata = metadataProvider.metadata(for: item)
        cell.configure(with: item, index: indexPath.item, displayMetadata: metadata)
        loadCover(for: item, index: indexPath.item, into: cell)
        return cell
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if let pending = pendingPlayerMountIndex {
            mountPlayerHost(at: pending)
        }

        guard scrollView.isDragging || scrollView.isDecelerating else { return }

        let prewarmIndex = focusController.settledIndex(for: scrollView)
        PlaybackEngine.shared.scheduler.prewarm(around: prewarmIndex)

        let focusIndex = focusController.dominantIndex(for: scrollView)
        if focusIndex != focusController.focusedIndex {
            focusController.commitFocus(to: focusIndex)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        finalizeScrollFocus(scrollView)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            finalizeScrollFocus(scrollView)
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        finalizeScrollFocus(scrollView)
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let feedCell = cell as? FeedCell else { return }

        if pendingPlayerMountIndex == indexPath.item {
            mountPlayerHost(at: indexPath.item)
        }

        let size = thumbnailSize()
        if size.width > 0, size.height > 0 {
            thumbnailPipeline.prefetch(
                items: viewModel.items,
                around: indexPath.item,
                size: size,
                metadataProvider: metadataProvider
            )
            loadCover(for: viewModel.items[indexPath.item], index: indexPath.item, into: feedCell, size: size)
        }
    }
}

extension FeedViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let size = thumbnailSize()
        guard size.width > 0, size.height > 0 else { return }

        let indices = indexPaths.map(\.item)
        thumbnailPipeline.prefetch(
            items: viewModel.items,
            indices: indices,
            size: size,
            metadataProvider: metadataProvider
        )
    }
}

extension FeedViewController: FocusIndexControllerDelegate {
    func focusIndexController(_ controller: FocusIndexController, didFocusOn index: Int) {
        showCoverOnPreviousCell(before: index)
        cell(at: index)?.showCover()
        mountPlayerHost(at: index)

        rememberFocusedItem(at: index)
        updateFavoriteButton(for: index)
        stopPersonDanmaku()
        isFocusedVideoPlaying = false
        playbackCoordinator.focus(on: index)
        refreshPersonAvatars(for: index)
    }

    private func applyVideoTeaser(at index: Int) {
        guard viewModel.items.indices.contains(index) else { return }
        cell(at: index)?.applyVideoTeaser(nil)
    }
}

extension FeedViewController: FeedPlaybackCoordinatorDelegate {
    func playbackCoordinator(_ coordinator: FeedPlaybackCoordinator, mountPlayerHostAt index: Int) {
        mountPlayerHost(at: index)
    }

    func playbackCoordinator(_ coordinator: FeedPlaybackCoordinator, applyDisplayLayoutAt index: Int, reloadCover: Bool) {
        applyDisplayLayout(at: index, reloadCover: reloadCover)
    }

    func playbackCoordinator(_ coordinator: FeedPlaybackCoordinator, showCoverAt index: Int) {
        isFocusedVideoPlaying = false
        stopPersonDanmaku()
        VisionLabEngine.shared.detachPlayback()
        cell(at: index)?.showCover()
        applyDisplayLayout(at: index, reloadCover: false)
    }

    func playbackCoordinator(_ coordinator: FeedPlaybackCoordinator, crossfadeCoverOutAt index: Int) {
        guard index == focusController.focusedIndex else { return }
        isFocusedVideoPlaying = true
        cell(at: index)?.crossfadeCoverOut()
        if viewModel.items.indices.contains(index) {
            startPersonDanmakuStream(for: viewModel.items[index])
        }
    }

    func playbackCoordinatorThumbnailSize(_ coordinator: FeedPlaybackCoordinator) -> CGSize {
        thumbnailSize()
    }

    func playbackCoordinator(_ coordinator: FeedPlaybackCoordinator, advanceToNextFrom index: Int) {
        guard isFeedVisible, index == focusController.focusedIndex else { return }
        advanceToNextVideo(animated: true)
    }
}
