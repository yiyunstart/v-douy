import AVFoundation
import Foundation

@MainActor
final class PlayerPool {
    private struct Slot {
        let player: AVPlayer
        var assignedIndex: Int?
        var loadedItemID: String?
        var loadGeneration: Int = 0
        var loopObserver: NSObjectProtocol?
        var statusObservation: NSKeyValueObservation?
        var scopedItemID: String?
        var loopCrossfade = LoopCrossfadeSlotState()
    }

    private var slots: [Slot] = []
    private var items: [MediaItem] = []
    private var currentIndex: Int = 0
    private let resolver = MediaAssetResolver()
    private weak var prewarmPipeline: PrewarmPipeline?
    private let switchCrossfade = SwitchAudioCrossfadeController()

    var onPlaybackEnded: ((Int) -> Void)?

    init(poolSize: Int = FeedScrollTuning.playerPoolSize, prewarmPipeline: PrewarmPipeline? = nil) {
        self.prewarmPipeline = prewarmPipeline
        slots = (0..<poolSize).map { _ in
            let player = AVPlayer()
            player.actionAtItemEnd = .none
            player.automaticallyWaitsToMinimizeStalling = false
            return Slot(player: player, assignedIndex: nil)
        }
    }

    deinit {
        MainActor.assumeIsolated {
            releaseAllScopes()
            removeLoopObservers()
        }
    }

    func prepare(for items: [MediaItem], currentIndex: Int) {
        self.items = items
        self.currentIndex = currentIndex
        assignSlots(around: currentIndex, pauseNonFocused: true)
    }

    func prewarm(around index: Int) {
        guard items.indices.contains(index) else { return }
        currentIndex = index
        assignSlots(around: index, pauseNonFocused: false)
    }

    func playItem(at index: Int, completion: @escaping (Result<Void, Error>) -> Void) {
        currentIndex = index

        guard let slotIndex = slotIndex(for: index) else {
            completion(.failure(PlayerPoolError.noSlot))
            return
        }

        activateSlot(slotIndex: slotIndex, at: index, completion: completion)
    }

    func beginFocusedPlayback(
        at index: Int,
        from previousIndex: Int,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        currentIndex = index
        switchCrossfade.cancel()

        if previousIndex != index,
           items.indices.contains(previousIndex),
           isItemReady(at: previousIndex),
           isItemReady(at: index),
           let outgoing = player(for: previousIndex),
           let incoming = player(for: index),
           let slotIndex = slotIndex(for: index) {
            cancelAllLoopCrossfades()
            pauseAllExceptIndices([previousIndex, index])

            let item = items[index]
            let generation = slots[slotIndex].loadGeneration
            prepareHighlightAlignment(
                for: item,
                player: incoming,
                slotIndex: slotIndex,
                generation: generation
            )

            incoming.play()

            if PlaybackPreferences.switchAudioCrossfadeEnabled {
                switchCrossfade.start(outgoing: outgoing, incoming: incoming) { [weak self] in
                    self?.pauseAllExcept(index)
                }
            } else {
                outgoing.pause()
                pauseAllExcept(index)
            }

            completion(.success(()))
            return
        }

        pauseAllExcept(index)

        guard let slotIndex = slotIndex(for: index) else {
            completion(.failure(PlayerPoolError.noSlot))
            return
        }

        if isItemReady(at: index) {
            let player = slots[slotIndex].player
            guard let playerItem = player.currentItem else {
                completion(.failure(PlayerPoolError.noSlot))
                return
            }
            startFocusedPlayback(
                slotIndex: slotIndex,
                at: index,
                player: player,
                playerItem: playerItem,
                generation: slots[slotIndex].loadGeneration,
                alignmentPolicy: highlightAlignmentPolicy(for: items[index], switching: previousIndex != index),
                completion: completion
            )
            return
        }

        ensureLoaded(slotIndex: slotIndex, at: index, shouldPlay: true, completion: completion)
    }

    private func cancelAllLoopCrossfades() {
        for index in slots.indices {
            guard slots[index].loopCrossfade.isCrossfading else { continue }
            LoopAudioCrossfade.cancel(state: &slots[index].loopCrossfade, primary: slots[index].player)
        }
    }

    private func pauseAllExceptIndices(_ indices: Set<Int>) {
        for slot in slots {
            guard let assigned = slot.assignedIndex else { continue }
            guard !indices.contains(assigned) else { continue }
            slot.player.pause()
            slot.loopCrossfade.helper?.pause()
        }
    }

    func pauseCurrent() {
        slot(for: currentIndex)?.player.pause()
        if let slotIndex = slotIndex(for: currentIndex) {
            slots[slotIndex].loopCrossfade.helper?.pause()
        }
    }

    func pauseAllExcept(_ index: Int) {
        for (slotIndex, slot) in slots.enumerated() {
            guard slot.assignedIndex != index else { continue }
            slot.player.pause()
            slot.loopCrossfade.helper?.pause()
        }
    }

    func resumeCurrent() {
        slot(for: currentIndex)?.player.play()
        if let slotIndex = slotIndex(for: currentIndex),
           slots[slotIndex].loopCrossfade.isCrossfading {
            slots[slotIndex].loopCrossfade.helper?.play()
        }
    }

    func pauseAll() {
        switchCrossfade.cancel()
        slots.forEach {
            $0.player.pause()
            $0.loopCrossfade.helper?.pause()
        }
    }

    func player(for index: Int) -> AVPlayer? {
        slot(for: index)?.player
    }

    func isItemReady(at index: Int) -> Bool {
        guard let player = player(for: index), let item = player.currentItem else { return false }
        return item.status == .readyToPlay
    }

    func setMuted(_ muted: Bool) {
        for index in slots.indices {
            slots[index].player.isMuted = muted
            slots[index].loopCrossfade.helper?.isMuted = muted
            if muted {
                slots[index].player.volume = 0
                slots[index].loopCrossfade.helper?.volume = 0
            } else if !slots[index].loopCrossfade.isCrossfading {
                slots[index].player.volume = PlaybackVolumeState.shared.targetVolume
            }
        }
    }

    private func assignSlots(around index: Int, pauseNonFocused: Bool) {
        let indices = neighborIndices(around: index, count: items.count, radius: slots.count / 2)
        for slotIndex in slots.indices {
            guard slotIndex < indices.count else {
                releaseScope(forSlotAt: slotIndex)
                slots[slotIndex].assignedIndex = nil
                continue
            }
            let itemIndex = indices[slotIndex]
            slots[slotIndex].assignedIndex = itemIndex
            ensureLoaded(slotIndex: slotIndex, at: itemIndex, shouldPlay: false) { _ in }

            if pauseNonFocused, itemIndex != index {
                slots[slotIndex].player.pause()
            }
        }
    }

    private func activateSlot(
        slotIndex: Int,
        at index: Int,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        pauseAllExcept(index)

        if isItemReady(at: index) {
            let player = slots[slotIndex].player
            guard let playerItem = player.currentItem else {
                completion(.failure(PlayerPoolError.noSlot))
                return
            }
            startFocusedPlayback(
                slotIndex: slotIndex,
                at: index,
                player: player,
                playerItem: playerItem,
                generation: slots[slotIndex].loadGeneration,
                completion: completion
            )
            return
        }

        ensureLoaded(slotIndex: slotIndex, at: index, shouldPlay: true, completion: completion)
    }

    private func startFocusedPlayback(
        slotIndex: Int,
        at index: Int,
        player: AVPlayer,
        playerItem: AVPlayerItem,
        generation: Int,
        alignmentPolicy: HighlightExcerptAlignmentPolicy = .waitForAnalysis,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let item = items[index]

        guard HighlightExcerptPreferences.isEnabled else {
            player.play()
            waitUntilReady(
                playerItem,
                slotIndex: slotIndex,
                generation: generation,
                completion: completion
            )
            return
        }

        if alignmentPolicy == .cacheOnly {
            prepareHighlightAlignment(
                for: item,
                player: player,
                slotIndex: slotIndex,
                generation: generation
            )
            player.play()
            waitUntilReady(
                playerItem,
                slotIndex: slotIndex,
                generation: generation,
                completion: completion
            )
            return
        }

        Task { @MainActor in
            await HighlightExcerptPlaybackAlignment.alignPlayerIfNeeded(
                for: item,
                player: player,
                policy: alignmentPolicy
            )
            guard self.slots.indices.contains(slotIndex),
                  self.slots[slotIndex].loadGeneration == generation else { return }
            player.play()
            self.waitUntilReady(
                playerItem,
                slotIndex: slotIndex,
                generation: generation,
                completion: completion
            )
        }
    }

    private func prepareHighlightAlignment(
        for item: MediaItem,
        player: AVPlayer,
        slotIndex: Int,
        generation: Int
    ) {
        Task { @MainActor in
            await HighlightExcerptPlaybackAlignment.alignPlayerIfNeeded(
                for: item,
                player: player,
                policy: .cacheOnly
            )
            guard self.slots.indices.contains(slotIndex),
                  self.slots[slotIndex].loadGeneration == generation else { return }
        }
    }

    private func ensureLoaded(
        slotIndex: Int,
        at index: Int,
        shouldPlay: Bool,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard items.indices.contains(index), slots.indices.contains(slotIndex) else {
            completion(.failure(PlayerPoolError.missingURL))
            return
        }

        let item = items[index]
        let player = slots[slotIndex].player

        if slots[slotIndex].loadedItemID == item.id,
           let currentItem = player.currentItem {
            if shouldPlay {
                startFocusedPlayback(
                    slotIndex: slotIndex,
                    at: index,
                    player: player,
                    playerItem: currentItem,
                    generation: slots[slotIndex].loadGeneration,
                    alignmentPolicy: .cacheOnly,
                    completion: completion
                )
            } else {
                prepareHighlightAlignment(
                    for: item,
                    player: player,
                    slotIndex: slotIndex,
                    generation: slots[slotIndex].loadGeneration
                )
                completion(.success(()))
            }
            return
        }

        slots[slotIndex].statusObservation?.invalidate()
        slots[slotIndex].statusObservation = nil
        slots[slotIndex].loadGeneration += 1
        let generation = slots[slotIndex].loadGeneration

        if let prepared = prewarmPipeline?.consumePreparedItem(for: item) {
            applyPlayerItem(
                prepared,
                slotIndex: slotIndex,
                item: item,
                player: player,
                shouldPlay: shouldPlay,
                generation: generation,
                completion: completion
            )
            return
        }

        Task { @MainActor in
            do {
                let playerItem = try await resolver.resolvePlayerItem(for: item)
                guard self.slots.indices.contains(slotIndex),
                      self.slots[slotIndex].loadGeneration == generation else {
                    return
                }
                self.applyPlayerItem(
                    playerItem,
                    slotIndex: slotIndex,
                    item: item,
                    player: player,
                    shouldPlay: shouldPlay,
                    generation: generation,
                    completion: completion
                )
            } catch {
                guard self.slots[slotIndex].loadGeneration == generation else { return }
                completion(.failure(error))
            }
        }
    }

    private func applyPlayerItem(
        _ playerItem: AVPlayerItem,
        slotIndex: Int,
        item: MediaItem,
        player: AVPlayer,
        shouldPlay: Bool,
        generation: Int,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        updateScope(forSlotAt: slotIndex, item: item)
        LoopAudioCrossfade.teardown(state: &slots[slotIndex].loopCrossfade)
        player.replaceCurrentItem(with: playerItem)
        slots[slotIndex].loadedItemID = item.id
        attachLoopHandlers(slotIndex: slotIndex, player: player, item: playerItem)

        Task {
            await VideoMetadataProbe.storeProbedMetadata(for: item, playerItem: playerItem)
            MediaProxyCache.shared.scheduleExportIfNeeded(for: item, asset: playerItem.asset)
        }

        guard let index = items.firstIndex(where: { $0.id == item.id }) else {
            completion(.failure(PlayerPoolError.missingURL))
            return
        }

        if shouldPlay {
            startFocusedPlayback(
                slotIndex: slotIndex,
                at: index,
                player: player,
                playerItem: playerItem,
                generation: generation,
                completion: completion
            )
        } else {
            prepareHighlightAlignment(
                for: item,
                player: player,
                slotIndex: slotIndex,
                generation: generation
            )
            completion(.success(()))
        }
    }

    private func updateScope(forSlotAt slotIndex: Int, item: MediaItem) {
        if let previousID = slots[slotIndex].scopedItemID,
           previousID != item.id,
           let previousItem = items.first(where: { $0.id == previousID }) {
            resolver.releaseScope(for: previousItem)
        }

        slots[slotIndex].scopedItemID = item.source == .fileSystem ? item.id : nil
    }

    private func releaseScope(forSlotAt slotIndex: Int) {
        guard let scopedID = slots[slotIndex].scopedItemID,
              let item = items.first(where: { $0.id == scopedID }) else {
            slots[slotIndex].scopedItemID = nil
            slots[slotIndex].loadedItemID = nil
            return
        }
        resolver.releaseScope(for: item)
        slots[slotIndex].scopedItemID = nil
        slots[slotIndex].loadedItemID = nil
    }

    private func releaseAllScopes() {
        for index in slots.indices {
            releaseScope(forSlotAt: index)
        }
    }

    private func waitUntilReady(
        _ item: AVPlayerItem,
        slotIndex: Int,
        generation: Int,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        slots[slotIndex].statusObservation?.invalidate()
        slots[slotIndex].statusObservation = nil

        switch item.status {
        case .readyToPlay:
            completion(.success(()))
            return
        case .failed:
            completion(.failure(item.error ?? PlayerPoolError.missingURL))
            return
        default:
            break
        }

        slots[slotIndex].statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard let self, self.slots.indices.contains(slotIndex),
                  self.slots[slotIndex].loadGeneration == generation else { return }

            DispatchQueue.main.async {
                switch item.status {
                case .readyToPlay:
                    self.slots[slotIndex].statusObservation?.invalidate()
                    self.slots[slotIndex].statusObservation = nil
                    completion(.success(()))
                case .failed:
                    self.slots[slotIndex].statusObservation?.invalidate()
                    self.slots[slotIndex].statusObservation = nil
                    completion(.failure(item.error ?? PlayerPoolError.missingURL))
                default:
                    break
                }
            }
        }
    }

    private func attachLoopHandlers(slotIndex: Int, player: AVPlayer, item: AVPlayerItem) {
        LoopAudioCrossfade.teardown(state: &slots[slotIndex].loopCrossfade)
        slots[slotIndex].loopCrossfade.primaryPlayer = player

        if let observer = slots[slotIndex].loopObserver {
            NotificationCenter.default.removeObserver(observer)
        }

        slots[slotIndex].loopObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak player] _ in
            guard let self, let player, let index = self.slots[slotIndex].assignedIndex else { return }

            if HighlightExcerptPreferences.isEnabled {
                return
            }

            if PlaybackPreferences.endBehavior == .autoPlayNext {
                self.onPlaybackEnded?(index)
            } else if PlaybackPreferences.loopAudioCrossfadeEnabled,
                      self.slots[slotIndex].loopCrossfade.isCrossfading {
                LoopAudioCrossfade.finish(
                    state: &self.slots[slotIndex].loopCrossfade,
                    primary: player
                )
            } else {
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                player.volume = PlaybackVolumeState.shared.effectiveVolume(
                    primaryScale: 1,
                    muted: PlaybackPreferences.isMuted
                )
                player.play()
            }
        }

        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        slots[slotIndex].loopCrossfade.timeObserver = player.addPeriodicTimeObserver(
            forInterval: interval,
            queue: .main
        ) { [weak self, weak player] time in
            guard let self, let player else { return }
            self.handleLoopCrossfadeTick(slotIndex: slotIndex, player: player, item: item, time: time)
        }
    }

    private func handleLoopCrossfadeTick(
        slotIndex: Int,
        player: AVPlayer,
        item: AVPlayerItem,
        time: CMTime
    ) {
        if HighlightExcerptPreferences.isEnabled {
            if slots[slotIndex].loopCrossfade.isCrossfading {
                LoopAudioCrossfade.cancel(state: &slots[slotIndex].loopCrossfade, primary: player)
            }
            return
        }

        guard PlaybackPreferences.endBehavior == .repeatCurrent else {
            if slots[slotIndex].loopCrossfade.isCrossfading {
                LoopAudioCrossfade.cancel(state: &slots[slotIndex].loopCrossfade, primary: player)
            }
            return
        }

        let seconds = CMTimeGetSeconds(time)
        let duration = CMTimeGetSeconds(item.duration)
        guard seconds.isFinite, duration.isFinite, duration > 0 else { return }

        guard LoopAudioCrossfade.shouldCrossfade(duration: duration) else {
            if slots[slotIndex].loopCrossfade.isCrossfading {
                LoopAudioCrossfade.cancel(state: &slots[slotIndex].loopCrossfade, primary: player)
            }
            return
        }

        let fadeDuration = LoopAudioCrossfade.crossfadeDuration
        let fadeStart = duration - fadeDuration

        if seconds >= fadeStart {
            if !slots[slotIndex].loopCrossfade.isCrossfading {
                LoopAudioCrossfade.begin(
                    state: &slots[slotIndex].loopCrossfade,
                    primary: player,
                    item: item
                )
            }
            let progress = Float((seconds - fadeStart) / fadeDuration)
            if let helper = slots[slotIndex].loopCrossfade.helper {
                LoopAudioCrossfade.applyProgress(
                    progress,
                    state: &slots[slotIndex].loopCrossfade,
                    primary: player,
                    helper: helper
                )
            }
        } else if slots[slotIndex].loopCrossfade.isCrossfading {
            LoopAudioCrossfade.cancel(state: &slots[slotIndex].loopCrossfade, primary: player)
        }
    }

    private func attachLoopObserver(slotIndex: Int, player: AVPlayer, item: AVPlayerItem) {
        attachLoopHandlers(slotIndex: slotIndex, player: player, item: item)
    }

    private func removeLoopObservers() {
        switchCrossfade.cancel()
        for index in slots.indices {
            LoopAudioCrossfade.teardown(state: &slots[index].loopCrossfade)
            if let observer = slots[index].loopObserver {
                NotificationCenter.default.removeObserver(observer)
                slots[index].loopObserver = nil
            }
            slots[index].statusObservation?.invalidate()
            slots[index].statusObservation = nil
        }
    }

    private func slot(for index: Int) -> Slot? {
        guard let slotIndex = slotIndex(for: index) else { return nil }
        return slots[slotIndex]
    }

    private func slotIndex(for index: Int) -> Int? {
        slots.firstIndex { $0.assignedIndex == index }
    }

    private func neighborIndices(around center: Int, count: Int, radius: Int) -> [Int] {
        guard count > 0 else { return [] }
        var indices: [Int] = []
        for offset in -radius...radius {
            let index = min(max(center + offset, 0), count - 1)
            if !indices.contains(index) {
                indices.append(index)
            }
        }
        return indices
    }
    private func highlightAlignmentPolicy(for item: MediaItem, switching: Bool) -> HighlightExcerptAlignmentPolicy {
        guard HighlightExcerptPreferences.isEnabled else { return .waitForAnalysis }
        if let hint = PlaybackCacheStore.shared.hint(for: item.id), hint.highlightStart != nil {
            return .cacheOnly
        }
        if AudioAnalysisCache.shared.load(mediaItemID: item.id, item: item) != nil {
            return switching ? .briefWait : .cacheOnly
        }
        return switching ? .briefWait : .waitForAnalysis
    }
}

enum PlayerPoolError: LocalizedError {
    case noSlot
    case missingURL

    var errorDescription: String? {
        switch self {
        case .noSlot: return "播放器池暂无可用槽位。"
        case .missingURL: return "找不到本地视频文件。"
        }
    }
}
