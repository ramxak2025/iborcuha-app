import BorcuhaCore
import SwiftUI
import UIKit

struct TournamentPosterAsset: Hashable {
    let originalURL: URL
    let thumbnailURL: URL

    init?(_ event: TournamentEvent) {
        guard let original = event.posterURL else { return nil }
        originalURL = original
        thumbnailURL = event.posterThumbnailURL ?? original
    }

    var cachedThumbnail: CGImage? {
        let preview = TournamentPosterLoader.cachedImage(for: thumbnailURL, variant: .thumbnail)
        guard originalURL != thumbnailURL,
              let fromOriginal = TournamentPosterLoader.cachedImage(for: originalURL, variant: .thumbnail) else { return preview }
        guard let preview else { return fromOriginal }
        return fromOriginal.width >= preview.width && fromOriginal.height >= preview.height ? fromOriginal : preview
    }
}

@MainActor @Observable
final class TournamentPosterPreview {
    private var asset: TournamentPosterAsset?
    private var image: CGImage?
    private var request = UUID()
    private var triedOriginal = false

    func image(for source: TournamentPosterAsset?) -> CGImage? {
        if source == asset, let image { return image }
        return source?.cachedThumbnail
    }

    static func shouldTryOriginal(for asset: TournamentPosterAsset, thumbnail: CGImage, filling pixels: CGSize) -> Bool {
        // A 1080px preview already reads well across even the larger iPhone screens.
        // Fetch the larger source when filling the banner would enlarge the bitmap by over 25%.
        asset.thumbnailURL != asset.originalURL && thumbnail.posterPixelDensity(filling: pixels) < 0.8
    }

    func load(_ source: TournamentPosterAsset?, filling pixels: CGSize) async {
        guard !Task.isCancelled else { return }
        let token = UUID()
        request = token
        if asset != source {
            asset = source
            image = source?.cachedThumbnail
            triedOriginal = false
        }
        guard let source, pixels.width > 0, pixels.height > 0 else { return }
        if image == nil {
            do {
                let preview = try await TournamentPosterLoader.shared.image(for: source.thumbnailURL, variant: .thumbnail)
                guard !Task.isCancelled, request == token else { return }
                image = preview
            } catch {
                guard !Task.isCancelled, request == token, source.thumbnailURL != source.originalURL,
                      (error as? URLError)?.code != .notConnectedToInternet else { return }
            }
        }
        guard !triedOriginal else { return }
        if let image, !Self.shouldTryOriginal(for: source, thumbnail: image, filling: pixels) { return }
        let candidate = try? await TournamentPosterLoader.shared.image(for: source.originalURL, variant: .thumbnail)
        guard !Task.isCancelled, request == token else { return }
        triedOriginal = true
        guard let candidate else { return }
        if candidate.posterPixelDensity(filling: pixels) > (image?.posterPixelDensity(filling: pixels) ?? 0) {
            image = candidate
        }
    }
}

private extension CGImage {
    var posterAspectRatio: CGFloat { CGFloat(width) / CGFloat(height) }
    func posterPixelDensity(filling pixels: CGSize) -> CGFloat {
        guard pixels.width > 0, pixels.height > 0 else { return 1 }
        return min(CGFloat(width) / pixels.width, CGFloat(height) / pixels.height)
    }
}

/// The detail screen and its full-screen cover share the same decoded original and request.
@MainActor @Observable
final class TournamentPosterDocument {
    let asset: TournamentPosterAsset
    let eventID: String
    private(set) var original: CGImage?
    private(set) var thumbnail: CGImage?
    private(set) var aspectRatio: CGFloat?
    private(set) var failed = false
    @ObservationIgnored private var request: Task<Void, Never>?

    init(asset: TournamentPosterAsset, eventID: String) {
        self.asset = asset
        self.eventID = eventID
        let full = TournamentPosterLoader.cachedImage(for: asset.originalURL, variant: .fullSize)
        let preview = full == nil ? asset.cachedThumbnail : nil
        original = full
        thumbnail = preview
        aspectRatio = (full ?? preview)?.posterAspectRatio
    }

    deinit { request?.cancel() }

    var displayed: CGImage? { original ?? thumbnail }
    var failureMessage: String {
        thumbnail == nil ? "Не удалось загрузить афишу." : "Показана миниатюра. Полная афиша не загрузилась."
    }

    func load(refreshingWith model: AppModel? = nil) {
        guard original == nil, request == nil, !failed || model != nil else { return }
        failed = false
        request = Task(priority: .userInitiated) { [weak self, asset, eventID] in
            defer { self?.request = nil }
            do {
                var url = asset.originalURL
                if let model, let owner = model.account?.id {
                    let role = model.role
                    let detail = try? await model.requireClient().tournamentDetail(id: eventID)
                    guard model.account?.id == owner, model.role == role else { throw CancellationError() }
                    if let event = detail?.event, event.id == eventID, let refreshed = TournamentPosterAsset(event) {
                        url = refreshed.originalURL
                    }
                }
                try Task.checkCancellation()
                let result = try await TournamentPosterLoader.shared.image(for: url, variant: .fullSize)
                try Task.checkCancellation()
                self?.receiveOriginal(result)
            } catch {
                if !Task.isCancelled { self?.failed = true }
            }
        }
    }

    func loadThumbnailIfNeeded() async {
        guard displayed == nil, asset.originalURL != asset.thumbnailURL,
              let image = try? await TournamentPosterLoader.shared.image(for: asset.thumbnailURL, variant: .thumbnail),
              !Task.isCancelled, displayed == nil else { return }
        thumbnail = image
        aspectRatio = image.posterAspectRatio
    }

    private func receiveOriginal(_ image: CGImage) {
        let ratio = image.posterAspectRatio
        // A rounded thumbnail edge can differ by one source pixel. Keep its reserved space.
        let sameFormat = thumbnail.map { abs(CGFloat($0.width) - CGFloat($0.height) * ratio) <= max(1, ratio) } ?? false
        if !sameFormat { aspectRatio = ratio }
        original = image
        thumbnail = nil
    }
}

struct TournamentDetailArtwork: View {
    let image: CGImage?
    let aspectRatio: CGFloat?
    let failed: Bool

    var body: some View {
        Color.clear
            .aspectRatio(max(1.0 / 3, aspectRatio ?? 1), contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
                } else {
                    TrainingStyle.posterSurface.overlay {
                        if failed { Image(systemName: "photo").foregroundStyle(TrainingStyle.secondaryText) }
                        else { ProgressView() }
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

struct TournamentDetailPoster: View {
    @Environment(AppModel.self) private var model
    @State private var document: TournamentPosterDocument
    let title: String
    let open: (TournamentPosterDocument) -> Void

    init(event: TournamentEvent, asset: TournamentPosterAsset, open: @escaping (TournamentPosterDocument) -> Void) {
        _document = State(initialValue: TournamentPosterDocument(asset: asset, eventID: event.id))
        title = event.title
        self.open = open
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { open(document) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    TournamentDetailArtwork(image: document.displayed, aspectRatio: document.aspectRatio, failed: document.failed)
                        .padding(6)
                    HStack(spacing: 8) {
                        Label("Открыть афишу", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        if document.thumbnail != nil, !document.failed { ProgressView() }
                    }
                    .foregroundStyle(TrainingStyle.action).padding(.horizontal, 12).frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(TournamentCardButtonStyle())
            .accessibilityLabel("Открыть афишу турнира \(title)")
            .accessibilityValue(document.original == nil && !document.failed ? "Загрузка полной афиши" : "")
            .accessibilityHint("Полноэкранный просмотр").accessibilityIdentifier("tournaments.detail.poster")
            if document.failed {
                VStack(alignment: .leading, spacing: 0) {
                    Text(document.failureMessage).font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    PosterRetryButton(identifier: "tournaments.detail.posterRetry") { document.load(refreshingWith: model) }
                }
                .padding(.horizontal, 12)
            }
        }
        .background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear { document.load() }
        .task(priority: .utility) { await document.loadThumbnailIfNeeded() }
    }
}

private struct PosterRetryButton: View {
    let identifier: String
    let retry: () -> Void

    var body: some View {
        Button(action: retry) { Text("Повторить").frame(minWidth: 44, minHeight: 44) }
            .accessibilityLabel("Повторить загрузку полной афиши").accessibilityIdentifier(identifier)
    }
}

struct TournamentPosterPresentation: Identifiable {
    let title: String
    let document: TournamentPosterDocument
    var id: ObjectIdentifier { ObjectIdentifier(document) }
}

struct TournamentPosterViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale
    @State private var zoom = PosterZoomControls()
    let poster: TournamentPosterPresentation
    private var document: TournamentPosterDocument { poster.document }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let displayed = document.displayed {
                    PosterZoomSurface(image: displayed, title: poster.title, preview: document.original == nil,
                                      displayScale: displayScale, reduceMotion: reduceMotion, controls: zoom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("tournaments.poster.image")
                        .overlay(alignment: .bottom) {
                            if document.original == nil {
                                Group {
                                    if document.failed {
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
                } else if document.failed {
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
        .onAppear { document.load() }
        .task(priority: .utility) { await document.loadThumbnailIfNeeded() }
    }

    private func close() {
        var change = Transaction()
        change.disablesAnimations = reduceMotion
        withTransaction(change) { dismiss() }
    }

    private var previewNotice: some View {
        Text(document.failureMessage).font(.subheadline).foregroundStyle(.secondary)
    }

    private var retryButton: some View {
        PosterRetryButton(identifier: "tournaments.poster.retry") { document.load(refreshingWith: model) }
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
    let preview: Bool
    let displayScale: CGFloat
    let reduceMotion: Bool
    let controls: PosterZoomControls

    func makeUIView(context: Context) -> PosterScrollView {
        let view = PosterScrollView(frame: .zero)
        view.controls = controls
        controls.view = view
        return view
    }

    func updateUIView(_ uiView: PosterScrollView, context: Context) {
        uiView.configure(image: image, title: title, preview: preview, displayScale: displayScale, reduceMotion: reduceMotion)
    }
}

@MainActor
final class PosterScrollView: UIScrollView, UIScrollViewDelegate {
    fileprivate weak var controls: PosterZoomControls?
    private let artwork = UIImageView()
    private var pixels: CGImage?
    private var previousSize = CGSize.zero
    private var needsFit = false
    private var fitting = false
    private var reduceMotion = false
    private var displayScale: CGFloat = 1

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
        bouncesZoom = false
        artwork.contentMode = .scaleAspectFit
        artwork.isAccessibilityElement = true
        artwork.accessibilityTraits = [.image]
        artwork.accessibilityIdentifier = "tournaments.poster.artwork"
        addSubview(artwork)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    func configure(image: CGImage, title: String, preview: Bool, displayScale: CGFloat, reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        artwork.accessibilityLabel = preview ? "Миниатюра афиши турнира \(title)" : "Официальная афиша турнира \(title)"
        artwork.accessibilityValue = "\(image.width) на \(image.height) пикселей"
        let screenScale = max(1, displayScale)
        guard pixels !== image || self.displayScale != screenScale else { return }
        self.displayScale = screenScale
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
        // Keep fit available and stop further magnification at one display pixel per source pixel.
        maximumZoomScale = max(1, 1 / (fit * displayScale))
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
