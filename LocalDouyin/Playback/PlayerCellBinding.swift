import AVFoundation
import UIKit

final class PlayerCellBinding {
    private weak var layerHost: UIView?
    private var attachedLayer: AVPlayerLayer?

    func attach(_ layer: AVPlayerLayer?, to hostView: UIView) {
        detach()
        guard let layer else { return }

        layer.frame = hostView.bounds
        hostView.layer.addSublayer(layer)
        attachedLayer = layer
        layerHost = hostView
    }

    func detach() {
        attachedLayer?.removeFromSuperlayer()
        attachedLayer = nil
        layerHost = nil
    }

    func layoutIfNeeded() {
        guard let host = layerHost else { return }
        attachedLayer?.frame = host.bounds
    }
}
