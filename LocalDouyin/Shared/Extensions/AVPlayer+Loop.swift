import AVFoundation

extension AVPlayer {
    func enableLooping() {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: currentItem,
            queue: .main
        ) { [weak self] _ in
            self?.seek(to: .zero)
            self?.play()
        }
    }
}
