import AVFoundation
import Foundation

protocol PlaybackCoordinatorDelegate: AnyObject {
    func playbackCoordinator(_ coordinator: PlaybackCoordinator, didUpdateCurrentIndex index: Int)
    func playbackCoordinator(_ coordinator: PlaybackCoordinator, didChangeState state: PlaybackCoordinator.State)
}

final class PlaybackCoordinator {
    enum State {
        case idle
        case loading
        case playing
        case paused
        case failed(Error)
    }

    weak var delegate: PlaybackCoordinatorDelegate?

    private(set) var currentIndex: Int = 0
    private(set) var state: State = .idle {
        didSet {
            delegate?.playbackCoordinator(self, didChangeState: state)
        }
    }

    private let playerPool: PlayerPool
    private var items: [MediaItem] = []

    init(playerPool: PlayerPool = PlayerPool()) {
        self.playerPool = playerPool
    }

    func updatePlaylist(_ items: [MediaItem]) {
        self.items = items
        currentIndex = min(currentIndex, max(items.count - 1, 0))
        playerPool.prepare(for: items, currentIndex: currentIndex)
    }

    func play(at index: Int) {
        guard items.indices.contains(index) else { return }
        currentIndex = index
        delegate?.playbackCoordinator(self, didUpdateCurrentIndex: index)
        state = .loading
        playerPool.playItem(at: index) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.state = .playing
            case .failure(let error):
                self.state = .failed(error)
            }
        }
    }

    func pause() {
        playerPool.pauseCurrent()
        state = .paused
    }

    func resume() {
        playerPool.resumeCurrent()
        state = .playing
    }

    func togglePlayPause() {
        switch state {
        case .playing:
            pause()
        case .paused, .idle:
            resume()
        default:
            break
        }
    }

    func playerLayer(for index: Int) -> AVPlayerLayer? {
        playerPool.playerLayer(for: index)
    }

    func handleAppWillResignActive() {
        pause()
    }
}
