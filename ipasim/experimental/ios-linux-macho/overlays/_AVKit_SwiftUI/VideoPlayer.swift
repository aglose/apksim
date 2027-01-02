// VideoPlayer: AVKit's player as a view, with what the app shows over the video and under its controls.
@_exported import AVKit
import SwiftUI
import UIKit

@MainActor @preconcurrency public struct VideoPlayer<VideoOverlay: View>: View {
    private let player: AVPlayer?, overlay: VideoOverlay
    public init(player: AVPlayer?, @ViewBuilder videoOverlay: () -> VideoOverlay) { self.player = player; overlay = videoOverlay() }
    public var body: some View { Player(player: player, overlay: overlay) }
}
extension VideoPlayer where VideoOverlay == EmptyView {
    public init(player: AVPlayer?) { self.init(player: player) { EmptyView() } }
}

private struct Player<Overlay: View>: UIViewControllerRepresentable {
    let player: AVPlayer?, overlay: Overlay
    @MainActor final class Coordinator { var host: UIHostingController<Overlay>? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let c = AVPlayerViewController()
        c.player = player
        guard Overlay.self != EmptyView.self, let under = c.contentOverlayView else { return c }
        let host = UIHostingController(rootView: overlay)
        host.view.backgroundColor = .clear
        host.view.frame = under.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        c.addChild(host); under.addSubview(host.view); host.didMove(toParent: c)
        context.coordinator.host = host
        return c
    }
    func updateUIViewController(_ c: AVPlayerViewController, context: Context) {
        if c.player !== player { c.player = player }
        context.coordinator.host?.rootView = overlay
    }
    static func dismantleUIViewController(_ c: AVPlayerViewController, coordinator: Coordinator) { c.player = nil }
}
