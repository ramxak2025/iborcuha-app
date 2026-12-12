import BorcuhaCore
import SwiftUI
import UIKit

struct TournamentPosterAsset: Hashable {
    let originalURL: URL
    let thumbnailURL: URL

    init?(_ event: TournamentEvent) {
        guard let original = event.posterURL ?? event.posterThumbnailURL else { return nil }
        originalURL = original
        thumbnailURL = event.posterThumbnailURL ?? original
    }

    var cachedThumbnail: CGImage? {
        if let image = TournamentPosterLoader.cachedImage(for: thumbnailURL, variant: .thumbnail) { return image }
        guard originalURL != thumbnailURL else { return nil }
        return TournamentPosterLoader.cachedImage(for: originalURL, variant: .thumbnail)
    }
}

@MainActor @Observable
final class TournamentPosterPreview {
    private var asset: TournamentPosterAsset?
    private var image: CGImage?
    private var request = UUID()
    private(set) var failed = false

    func image(for source: TournamentPosterAsset?) -> CGImage? {
        if source == asset, let image { return image }
        return source?.cachedThumbnail
    }

    private func release() {
        request = UUID()
        asset = nil
        image = nil
        failed = false
    }

    func load(_ source: TournamentPosterAsset?) async {
        guard !Task.isCancelled else { return }
        if source == asset, image != nil { return }
        release()
        guard let source else { return }
        asset = source
        if let cached = source.cachedThumbnail {
            image = cached
            return
        }
        let token = request
        do {
            let result: CGImage
            do {
                result = try await TournamentPosterLoader.shared.image(for: source.thumbnailURL, variant: .thumbnail)
            } catch {
                try Task.checkCancellation()
                guard request == token, source.thumbnailURL != source.originalURL,
                      (error as? URLError)?.code != .notConnectedToInternet else { throw error }
                result = try await TournamentPosterLoader.shared.image(for: source.originalURL, variant: .thumbnail)
            }
            guard !Task.isCancelled, request == token else { return }
            image = result
        } catch {
            guard !Task.isCancelled, request == token else { return }
            failed = true
        }
    }
}

struct TournamentPosterPresentation: Identifiable {
    let eventID: String
    let asset: TournamentPosterAsset
    let title: String
    let thumbnail: CGImage?
    var id: URL { asset.originalURL }
}

struct TournamentPosterViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var original: CGImage?
    @State private var failed = false
    @State private var attempt = 0
    @State private var zoom = PosterZoomControls()
    let poster: TournamentPosterPresentation
    private var displayed: CGImage? { original ?? poster.thumbnail }

    init(poster: TournamentPosterPresentation) {
        self.poster = poster
        _original = State(initialValue: TournamentPosterLoader.cachedImage(for: poster.asset.originalURL, variant: .fullSize))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let displayed {
                    PosterZoomSurface(image: displayed, title: poster.title, reduceMotion: reduceMotion, controls: zoom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("tournaments.poster.image")
                        .overlay(alignment: .bottom) {
                            if original == nil {
                                Group {
                                    if failed {
                                        ViewThatFits(in: .horizontal) {
                                            HStack(spacing: 8) { previewNotice; retryButton }
                                            VStack(alignment: .leading, spacing: 0) { previewNotice; retryButton }
                                        }
                                    } else {
                                        ProgressView("Загрузка полного изображения…").font(.subheadline)
                                    }
                                }
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    controls
                } else if failed {
                    ContentUnavailableView {
                        Label("Не удалось загрузить афишу", systemImage: "photo")
                    } description: { Text("Проверьте соединение и повторите загрузку.") } actions: { retryButton }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView("Загрузка афиши…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color.black.ignoresSafeArea()).foregroundStyle(.white)
            .navigationTitle("Афиша").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.black, for: .navigationBar).toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: close) { Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Закрыть афишу").accessibilityIdentifier("tournaments.poster.close").keyboardShortcut(.cancelAction)
                }
            }
            .accessibilityAction(.escape) { close() }
        }
        .preferredColorScheme(.dark)
        .tint(TrainingStyle.lightViolet)
        .task(id: attempt) {
            if attempt == 0, original != nil { return }
            failed = false
            do {
                var url = poster.asset.originalURL
                if attempt > 0, let current = try? await model.requireClient().tournamentDetail(id: poster.eventID),
                   current.event.id == poster.eventID, let source = TournamentPosterAsset(current.event) {
                    url = source.originalURL
                }
                try Task.checkCancellation()
                let result = try await TournamentPosterLoader.shared.image(for: url, variant: .fullSize)
                guard !Task.isCancelled else { return }
                original = result
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }

    private func close() {
        var change = Transaction()
        change.disablesAnimations = reduceMotion
        withTransaction(change) { dismiss() }
    }

    private var previewNotice: some View {
        Text("Полная афиша не загрузилась.").font(.subheadline).foregroundStyle(.secondary)
    }

    private var retryButton: some View {
        Button("Повторить") { attempt += 1 }
            .frame(minHeight: 44).accessibilityIdentifier("tournaments.poster.retry")
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button("Вписать") { zoom.reset() }
                .frame(minWidth: 44, minHeight: 44).disabled(!zoom.canShrink)
                .accessibilityLabel("Вписать афишу в экран").accessibilityIdentifier("tournaments.poster.fit")
            Spacer(minLength: 4)
            Button { zoom.shrink() } label: { Image(systemName: "minus.magnifyingglass").frame(width: 44, height: 44) }
                .disabled(!zoom.canShrink).accessibilityLabel("Уменьшить афишу").accessibilityIdentifier("tournaments.poster.zoomOut")
            Button { zoom.enlarge() } label: { Image(systemName: "plus.magnifyingglass").frame(width: 44, height: 44) }
                .disabled(!zoom.canEnlarge).accessibilityLabel("Увеличить афишу").accessibilityIdentifier("tournaments.poster.zoomIn")
        }
        .font(typeSize.isAccessibilitySize ? .subheadline : .body).padding(.horizontal, 18)
    }
}

@MainActor @Observable
private final class PosterZoomControls {
    @ObservationIgnored weak var view: PosterScrollView?
    private(set) var canShrink = false
    private(set) var canEnlarge = false

    func reset() { view?.change(scale: 1) }
    func enlarge() { if let view { view.change(scale: view.zoomScale * 2) } }
    func shrink() { if let view { view.change(scale: view.zoomScale / 2) } }

    func synchronize(_ sender: PosterScrollView) {
        // UIKit may lay out a new image during SwiftUI's representable update.
        Task { @MainActor [weak self, weak sender] in
            guard let self, let sender, self.view === sender else { return }
            let shrink = sender.zoomScale > sender.minimumZoomScale + 0.01
            let enlarge = sender.zoomScale < sender.maximumZoomScale - 0.01
            if canShrink != shrink { canShrink = shrink }
            if canEnlarge != enlarge { canEnlarge = enlarge }
        }
    }
}

private struct PosterZoomSurface: UIViewRepresentable {
    let image: CGImage
    let title: String
    let reduceMotion: Bool
    let controls: PosterZoomControls

    func makeUIView(context: Context) -> PosterScrollView {
        let view = PosterScrollView(frame: .zero)
        view.controls = controls
        controls.view = view
        return view
    }

    func updateUIView(_ uiView: PosterScrollView, context: Context) {
        uiView.configure(image: image, title: title, reduceMotion: reduceMotion)
    }
}

@MainActor
private final class PosterScrollView: UIScrollView, UIScrollViewDelegate {
    weak var controls: PosterZoomControls?
    private let artwork = UIImageView()
    private var pixels: CGImage?
    private var previousSize = CGSize.zero
    private var needsFit = false
    private var fitting = false
    private var reduceMotion = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        backgroundColor = .black
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        bouncesZoom = true
        artwork.contentMode = .scaleAspectFit
        artwork.isAccessibilityElement = true
        artwork.accessibilityTraits = [.image]
        artwork.accessibilityIdentifier = "tournaments.poster.artwork"
        addSubview(artwork)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    func configure(image: CGImage, title: String, reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        bouncesZoom = !reduceMotion
        artwork.accessibilityLabel = "Официальная афиша турнира \(title)"
        guard pixels !== image else { return }
        pixels = image
        artwork.image = UIImage(cgImage: image)
        needsFit = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !fitting, let pixels, bounds.width > 0, bounds.height > 0,
              needsFit || previousSize != bounds.size else { return }
        fitting = true
        defer { fitting = false }
        let oldZoom = zoomScale
        let center = artwork.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: self)
        let anchor = artwork.bounds.isEmpty ? CGPoint(x: 0.5, y: 0.5) : CGPoint(
            x: max(0, min(1, center.x / artwork.bounds.width)),
            y: max(0, min(1, center.y / artwork.bounds.height)))
        let width = CGFloat(pixels.width), height = CGFloat(pixels.height)
        let fit = min(bounds.width / width, bounds.height / height)
        let fitted = CGSize(width: width * fit, height: height * fit)
        previousSize = bounds.size
        needsFit = false
        setZoomScale(1, animated: false)
        artwork.frame = CGRect(origin: .zero, size: fitted)
        contentSize = fitted
        minimumZoomScale = 1
        maximumZoomScale = min(8, max(3, 1 / fit))
        setZoomScale(min(oldZoom, maximumZoomScale), animated: false)
        centerImage()
        let left = anchor.x * artwork.frame.width - bounds.width / 2
        let top = anchor.y * artwork.frame.height - bounds.height / 2
        contentOffset = CGPoint(
            x: max(-contentInset.left, min(left, contentSize.width + contentInset.right - bounds.width)),
            y: max(-contentInset.top, min(top, contentSize.height + contentInset.bottom - bounds.height)))
        controls?.synchronize(self)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { artwork }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard !fitting else { return }
        centerImage()
        controls?.synchronize(self)
    }

    private func centerImage() {
        let vertical = max(0, (bounds.height - artwork.frame.height) / 2)
        let horizontal = max(0, (bounds.width - artwork.frame.width) / 2)
        let inset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        if contentInset != inset { contentInset = inset }
    }

    @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
        change(scale: zoomScale > minimumZoomScale + 0.01 ? minimumZoomScale : 2.5, point: gesture.location(in: artwork))
    }

    func change(scale: CGFloat, point: CGPoint? = nil) {
        let target = max(minimumZoomScale, min(scale, maximumZoomScale))
        if target <= minimumZoomScale + 0.01 { setZoomScale(minimumZoomScale, animated: !reduceMotion); return }
        let center = point ?? artwork.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: self)
        let size = CGSize(width: bounds.width / target, height: bounds.height / target)
        zoom(to: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                        width: size.width, height: size.height), animated: !reduceMotion)
    }
}
