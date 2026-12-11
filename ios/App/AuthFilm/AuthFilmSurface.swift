import AVFoundation
import SwiftUI

struct AuthFilmSurface: View {
    var playbackAllowed = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.scenePhase) private var scenePhase
    @State private var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        AuthFilmPlayer(shouldPlay: playbackAllowed && !reduceMotion && !voiceOverEnabled && !lowPowerMode && scenePhase == .active)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .receive(on: DispatchQueue.main)) { _ in
                lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }
}

private struct AuthFilmPlayer: UIViewRepresentable {
    let shouldPlay: Bool

    func makeUIView(context: Context) -> PlaybackView { PlaybackView() }

    func updateUIView(_ view: PlaybackView, context: Context) {
        view.shouldPlay = shouldPlay
    }

    static func dismantleUIView(_ view: PlaybackView, coordinator: ()) {
        view.detachPlayer()
    }
}

private final class PlaybackView: UIView {
    // Login, logout, and view reconstruction share the one playback per process.
    private static var didStartFilm = false
    private static let filmURL = Bundle.main.url(forResource: "matori-intro", withExtension: "mp4")

    private let poster = UIImageView(image: UIImage(named: "AuthFilmPoster"))
    private var readyObservation: NSKeyValueObservation?
    private var statusObservation: NSKeyValueObservation?

    var shouldPlay = false {
        didSet { updatePlayback() }
    }

    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true
        playerLayer.videoGravity = .resizeAspectFill
        poster.contentMode = .scaleAspectFill
        poster.frame = bounds
        poster.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(poster)
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { detachPlayer() } else { updatePlayback() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updatePlayback()
    }

    func detachPlayer() {
        pausePlayback()
        playerLayer.player = nil
        poster.isHidden = false
    }

    private func updatePlayback() {
        guard window != nil else { return }
        guard shouldPlay else {
            pausePlayback()
            return
        }
        guard !bounds.isEmpty, !Self.didStartFilm, let url = Self.filmURL else { return }
        Self.didStartFilm = true

        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .pause
        playerLayer.player = player

        readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.showFirstFrameIfReady() }
        }
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.detachFailedPlayer() }
        }
        player.play()
    }

    private func showFirstFrameIfReady() {
        guard shouldPlay, window != nil, playerLayer.player != nil, playerLayer.isReadyForDisplay else { return }
        poster.isHidden = true
        readyObservation = nil
    }

    private func detachFailedPlayer() {
        guard playerLayer.player?.currentItem?.status == .failed else { return }
        detachPlayer()
    }

    private func pausePlayback() {
        readyObservation = nil
        statusObservation = nil
        playerLayer.player?.pause()
        // A visible frame stays on screen when the form becomes active or playback ends.
        if !poster.isHidden { playerLayer.player = nil }
    }
}
