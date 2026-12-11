//  The layer AVPlayer's picture is drawn on: two `AVPlayerLayer`s, one for
//  each of `AVEngine`'s two players, the playing one above the other.
//
//  A stream is changed for another by opening the new one in the second
//  player and starting it as the first reaches the same frame (see
//  `AVEngine.handOver`). For that to show nothing, the new picture has to be
//  drawn already when it is wanted — a layer given a player draws its first
//  frame a moment later, not at once — so both players have a layer for the
//  life of the surface, and a hand-over only changes which is in front.

import AVFoundation
import QuartzCore

final class AVPlayerPairLayer: CALayer {
    private let layers: [AVPlayerLayer]
    private var front: Int

    /// The layer of the player that is playing: the one Picture in Picture
    /// lifts out.
    var frontLayer: AVPlayerLayer { layers[front] }
    /// The playing player's layer is another one from now.
    var onFrontChanged: (@MainActor (AVPlayerLayer) -> Void)?
    /// Whether this surface's picture is floating in a Picture in Picture
    /// window, which holds the playing player's layer.
    var isFloating: (@MainActor () -> Bool)?

    var videoGravity: AVLayerVideoGravity {
        get { layers[0].videoGravity }
        set { layers.forEach { $0.videoGravity = newValue } }
    }

    init(players: [AVPlayer], front: Int) {
        layers = players.map { AVPlayerLayer(player: $0) }
        self.front = front
        super.init()
        for (index, layer) in layers.enumerated() {
            layer.zPosition = index == front ? 1 : 0
            addSublayer(layer)
        }
    }

    /// Core Animation's copy, for a presentation layer.
    override init(layer: Any) {
        let other = layer as? AVPlayerPairLayer
        layers = other?.layers ?? []
        front = other?.front ?? 0
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSublayers() {
        super.layoutSublayers()
        // No implicit animation: the picture would slide to its new frame
        // after the view had already turned.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in layers where layer.frame != bounds { layer.frame = bounds }
        CATransaction.commit()
    }

    private var stillWatch: NSKeyValueObservation?
    private var stillLimit: Task<Void, Never>?

    /// Draw `still` under both players' layers until the one in front has a
    /// picture of its own: the frame a stream stopped on, for a change in
    /// which the new stream is put in front before it has anything to show.
    @MainActor
    func hold(still: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contents = still
        switch videoGravity {
        case .resizeAspectFill: contentsGravity = .resizeAspectFill
        case .resize: contentsGravity = .resize
        default: contentsGravity = .resizeAspect
        }
        CATransaction.commit()
        stillWatch = frontLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in self?.dropStill() }
        }
        stillLimit?.cancel()
        stillLimit = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(90))
            if !Task.isCancelled { self?.dropStill() }
        }
    }

    @MainActor
    private func dropStill() {
        stillWatch?.invalidate()
        stillWatch = nil
        stillLimit?.cancel()
        stillLimit = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contents = nil
        CATransaction.commit()
    }

    /// Put `player`'s layer in front, at once.
    @MainActor
    func bring(forward player: AVPlayer) {
        guard let index = layers.firstIndex(where: { $0.player === player }), index != front else { return }
        if contents != nil { dropStill() }
        front = index
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, layer) in layers.enumerated() { layer.zPosition = index == front ? 1 : 0 }
        CATransaction.commit()
        onFrontChanged?(layers[front])
    }
}
