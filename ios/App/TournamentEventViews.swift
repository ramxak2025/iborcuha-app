import BorcuhaCore
import SwiftUI

private let tournamentBannerRatio: CGFloat = 2.95

/// The ACBJJ World Open artwork is a wide banner. Its space comes from the card width,
/// so receiving a thumbnail never changes the proposed size of the card or its neighbours.
private struct TournamentArtworkSlot<Content: View>: View {
    var ratio: CGFloat = tournamentBannerRatio
    var maximumHeight: CGFloat = 162
    @ViewBuilder let content: Content

    var body: some View {
        Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: ratio * maximumHeight)
            .frame(maxWidth: .infinity)
            .overlay { content }
            .clipped()
    }
}

/// SwiftUI rounds individual strings and SF Symbols to the pixel grid. Measure each row
/// with the same font sample, then place the real content into that space.
private struct TournamentTextSlot<Content: View>: View {
    let font: Font
    let lines: Int
    @ViewBuilder let content: Content

    var body: some View {
        Text(verbatim: "Аа").font(font).lineLimit(lines, reservesSpace: true)
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                content.font(font).lineLimit(lines).fixedSize(horizontal: false, vertical: true)
            }
    }
}

struct TournamentEventCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var poster = TournamentPosterPreview()
    let event: TournamentEvent

    private var asset: TournamentPosterAsset? { TournamentPosterAsset(event) }
    private var date: String { CompetitionDates.range(from: event.startsOn, to: event.endsOn) }
    private var sports: String { event.sports.map(CompetitionDates.sport).joined(separator: " · ") }
    private var dateInBanner: Bool { asset == nil && !typeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            banner.padding(6)
            VStack(alignment: .leading, spacing: 6) {
                metadata
                TournamentTextSlot(font: TrainingStyle.display(.title3), lines: typeSize.isAccessibilitySize ? 3 : 2) {
                    Text(verbatim: event.title).foregroundStyle(.primary)
                }
                location
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .background(TrainingStyle.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: asset) { await poster.load(asset) }
    }

    private var banner: some View {
        let image = poster.image(for: asset)
        return TournamentArtworkSlot {
            ZStack {
                TrainingStyle.posterSurface
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable().interpolation(.high).scaledToFit()
                        .transition(.opacity)
                } else {
                    HStack(spacing: 12) {
                        if asset == nil {
                            Text(verbatim: dateInBanner ? date : event.sourceName)
                                .font(typeSize.isAccessibilitySize ? .subheadline.weight(.semibold) : TrainingStyle.display(.title2))
                                .foregroundStyle(TrainingStyle.posterInk).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        if !typeSize.isAccessibilitySize {
                            Image("BrandRibbon").resizable().renderingMode(.original).scaledToFit()
                                .frame(width: 40, height: 22)
                        }
                    }
                    .padding(.horizontal, 14)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: image != nil)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var metadata: some View {
        let primary = dateInBanner ? event.sourceName : date
        let primaryFont = Font.subheadline.weight(.semibold).monospacedDigit()
        let sportFont = Font.caption.weight(.semibold)
        let primaryLabel = Text(verbatim: primary).font(primaryFont).foregroundStyle(.primary)
        let sportLabel = Text(verbatim: sports).font(sportFont).foregroundStyle(TrainingStyle.action)
        if typeSize >= .xxLarge {
            VStack(alignment: .leading, spacing: 2) {
                TournamentTextSlot(font: primaryFont, lines: typeSize.isAccessibilitySize ? 2 : 1) { primaryLabel }
                TournamentTextSlot(font: sportFont, lines: 1) { sportLabel }
            }
        } else {
            TournamentTextSlot(font: primaryFont, lines: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { primaryLabel; sportLabel.layoutPriority(1) }
            }
        }
    }

    private var location: some View {
        let place = event.location?.optionalValue
        let text = place ?? (asset == nil ? "" : event.sourceName)
        return TournamentTextSlot(font: .subheadline, lines: typeSize.isAccessibilitySize ? 2 : 1) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if place != nil { Image(systemName: "mappin").accessibilityHidden(true) }
                Text(verbatim: text)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
            }
            .foregroundStyle(TrainingStyle.secondaryText)
        }
    }
}

struct TournamentCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.overlay {
            if configuration.isPressed {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(TrainingStyle.action, lineWidth: 2).allowsHitTesting(false)
            }
        }
    }
}

struct TournamentDetailScreen: View {
    private enum Status { case loading, available, missing, failed(String) }
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var details: TournamentDetail?
    @State private var poster = TournamentPosterPreview()
    @State private var presentedPoster: TournamentPosterPresentation?
    @State private var status = Status.loading
    @State private var generation = UUID()
    @State private var refreshOnActivation = true
    @State private var artworkRatio: CGFloat
    let event: TournamentEvent

    init(event: TournamentEvent) {
        self.event = event
        let image = TournamentPosterAsset(event)?.cachedThumbnail
        // A cached poster has a known orientation before the navigation transition starts.
        // A cold or replaced thumbnail stays inside the viewport chosen on entry.
        _artworkRatio = State(initialValue: image.map { CGFloat($0.width) / CGFloat($0.height) } ?? tournamentBannerRatio)
    }

    private var current: TournamentEvent { details?.event ?? event }
    private var asset: TournamentPosterAsset? { TournamentPosterAsset(current) }
    private var sports: String { current.sports.map(CompetitionDates.sport).joined(separator: " · ") }
    private var readableFacts: [TournamentFact] {
        (details?.facts ?? []).filter { !$0.label.trimmed.isEmpty && !$0.value.trimmed.isEmpty }
    }
    private var registration: URL? {
        if case .available = status { return details?.registrationURL }
        return nil
    }

    var body: some View {
        SportPage {
            if let asset {
                VStack(alignment: .leading, spacing: 10) {
                    posterButton(asset)
                    heading
                }
            } else { heading }
            publication
            participation
            links
        }
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .task(id: scenePhase) {
            guard scenePhase == .active else { refreshOnActivation = true; return }
            guard refreshOnActivation else { return }
            await load()
            if !Task.isCancelled { refreshOnActivation = false }
        }
        .task(id: asset) { await poster.load(asset) }
        .fullScreenCover(item: $presentedPoster) { TournamentPosterViewer(poster: $0) }
        .refreshable { await load() }
        .onDisappear { generation = UUID() }
    }

    private func posterButton(_ asset: TournamentPosterAsset) -> some View {
        let image = poster.image(for: asset)
        return Button {
            var change = Transaction()
            change.disablesAnimations = reduceMotion
            withTransaction(change) {
                presentedPoster = TournamentPosterPresentation(eventID: current.id, asset: asset, title: current.title, thumbnail: image)
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                TournamentArtworkSlot(ratio: artworkRatio, maximumHeight: 285) {
                    if let image {
                        Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
                    } else {
                        TrainingStyle.posterSurface
                            .overlay {
                                if poster.failed {
                                    Text("Миниатюра не загрузилась").font(.caption)
                                        .foregroundStyle(TrainingStyle.secondaryText).padding(8)
                                }
                            }
                    }
                }
                .padding(6).accessibilityHidden(true)
                HStack(spacing: 8) {
                    Label("Открыть афишу", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(TrainingStyle.action)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(TournamentCardButtonStyle())
        .accessibilityLabel("Открыть афишу турнира \(current.title)")
        .accessibilityHint("Полноэкранный просмотр с увеличением").accessibilityIdentifier("tournaments.detail.poster")
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if !sports.isEmpty { Text(sports).font(.subheadline.weight(.semibold)).foregroundStyle(TrainingStyle.action) }
                Spacer(minLength: 0)
                if asset == nil && !typeSize.isAccessibilitySize {
                    Image("BrandRibbon").resizable().renderingMode(.original).scaledToFit()
                        .frame(width: 45, height: 24).accessibilityHidden(true)
                }
            }
            Text(current.title)
                .font(TrainingStyle.display(.title)).foregroundStyle(TrainingStyle.posterInk)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("tournaments.detail.title")
            VStack(alignment: .leading, spacing: 7) {
                Label(CompetitionDates.fullRange(from: current.startsOn, to: current.endsOn), systemImage: "calendar")
                    .font(.headline).accessibilityIdentifier("tournaments.detail.date")
                if let location = current.location?.optionalValue {
                    Label(location, systemImage: "mappin").font(.body)
                        .textSelection(.enabled).accessibilityIdentifier("tournaments.detail.location")
                }
            }
            .foregroundStyle(TrainingStyle.posterInk)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(TrainingStyle.posterSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var publication: some View {
        VStack(alignment: .leading, spacing: 12) {
            let organizer = current.organizer?.optionalValue
            if let organizer, organizer.caseInsensitiveCompare(current.sourceName) != .orderedSame {
                fact("Организатор", organizer)
            }
            let same = organizer?.caseInsensitiveCompare(current.sourceName) == .orderedSame
            fact(same ? "Организатор и источник" : "Источник", current.sourceName)
                .accessibilityIdentifier("tournaments.detail.source")
        }
    }

    @ViewBuilder private var participation: some View {
        let facts = readableFacts
        if !facts.isEmpty {
            VStack(alignment: .leading, spacing: 13) {
                SportSectionHeader("Подробности")
                ForEach(Array(facts.enumerated()), id: \.offset) { index, item in
                    fact(item.label, item.value).accessibilityIdentifier("tournaments.detail.fact.\(index)")
                    if index + 1 < facts.count { Divider() }
                }
            }
        }
        switch status {
        case .loading:
            ProgressView("Загрузка подробностей…").font(.subheadline)
        case .missing:
            Text("Турнир больше не отображается в актуальном календаре.")
                .font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
        case .failed(let reason):
            ProblemRow(message: "Не удалось обновить подробности. " + reason) { Task { await load() } }
        case .available: EmptyView()
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(TrainingStyle.secondaryText)
            Text(value).font(.body).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private var links: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let registration, registration != current.sourceURL {
                Link(destination: registration) { Label("Перейти к регистрации", systemImage: "arrow.up.right.square") }
                    .buttonStyle(SportPrimaryButtonStyle()).accessibilityIdentifier("tournaments.detail.registration")
            }
            Link(destination: current.sourceURL) {
                Label(registration == current.sourceURL ? "Официальная страница и регистрация" : "Официальная страница турнира", systemImage: "arrow.up.right.square")
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(TrainingTextButtonStyle()).accessibilityIdentifier("tournaments.detail.official")
        }
    }

    private func load() async {
        guard !Task.isCancelled, let owner = model.account?.id else { return }
        let token = UUID()
        let role = model.role
        generation = token
        do {
            let received = try await model.requireClient().tournamentDetail(id: event.id)
            guard !Task.isCancelled, token == generation, owner == model.account?.id, role == model.role else { return }
            guard received.event.id == event.id else { throw BorcuhaError.invalidResponse }
            if details != received { details = received }
            status = .available
        } catch {
            guard !Task.isCancelled, token == generation, owner == model.account?.id, role == model.role else { return }
            if let apiError = error as? BorcuhaError, case .server(404, _, _) = apiError {
                details = nil
                status = .missing
            } else { status = .failed(readableError(error)) }
        }
    }
}
