import BorcuhaCore
import SwiftUI

struct TournamentEventCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var stampWidth: CGFloat = 88
    @State private var poster = TournamentPosterPreview()
    let event: TournamentEvent
    private var asset: TournamentPosterAsset? { TournamentPosterAsset(event) }

    private var sports: String {
        event.sports.map { $0 == "bjj" ? "BJJ" : CompetitionDates.sport($0) }.joined(separator: " · ")
    }

    var body: some View {
        Group {
            if let image = poster.image(for: asset) { posterCard(image) }
            else { dateCard }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TrainingStyle.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: asset) { await poster.load(asset) }
    }

    @ViewBuilder private func posterCard(_ image: CGImage) -> some View {
        let portrait = image.height > image.width
        if portrait && typeSize < .xxLarge {
            HStack(alignment: .center, spacing: 0) {
                TournamentPosterArtwork(image: image, maximumHeight: 168)
                    .frame(width: 124)
                summary(includesDate: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                TournamentPosterArtwork(image: image, maximumHeight: 182)
                summary(includesDate: true)
            }
        }
    }

    @ViewBuilder private var dateCard: some View {
        if typeSize >= .xxLarge {
            VStack(alignment: .leading, spacing: 0) {
                Text(CompetitionDates.range(from: event.startsOn, to: event.endsOn))
                    .font(.headline.monospacedDigit()).foregroundStyle(TrainingStyle.posterInk)
                    .padding(.horizontal, 15).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading).background(TrainingStyle.posterSurface)
                summary(includesDate: false)
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                dateStamp
                    .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 25)
                    .frame(width: stampWidth, alignment: .topLeading)
                summary(includesDate: false)
            }
            .background(alignment: .leading) {
                TrainingStyle.posterSurface.frame(width: stampWidth)
                    .overlay(alignment: .bottomTrailing) {
                        Image("BrandRibbon").resizable().renderingMode(.original).scaledToFit()
                            .frame(width: 32, height: 18).offset(x: 4).accessibilityHidden(true)
                    }
                    .clipped()
            }
        }
    }

    @ViewBuilder private var dateStamp: some View {
        if let first = CompetitionDates.parse(event.startsOn) {
            let last = event.endsOn.flatMap { CompetitionDates.parse($0) }
            let spansDays = event.endsOn != nil && event.endsOn != event.startsOn
            let sameMonth = last.map { CompetitionDates.calendar.isDate(first, equalTo: $0, toGranularity: .month) } ?? false
            let firstDay = CompetitionDates.calendar.component(.day, from: first)
            VStack(alignment: .leading, spacing: 1) {
                if spansDays, sameMonth, let last {
                    Text(verbatim: "\(firstDay)–\(CompetitionDates.calendar.component(.day, from: last))")
                        .font(TrainingStyle.display(size: 20, relativeTo: .title3).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .allowsTightening(true)
                        .frame(width: stampWidth - 20, alignment: .leading)
                } else {
                    Text(String(firstDay)).font(TrainingStyle.display(.largeTitle).monospacedDigit())
                }
                Text(CompetitionDates.shortMonth(first)).font(.subheadline.weight(.medium))
                if spansDays, !sameMonth, let last {
                    Text("до \(CompetitionDates.shortDay(last))").font(.caption.weight(.medium)).padding(.top, 3)
                }
            }
            .foregroundStyle(TrainingStyle.posterInk)
        } else {
            Text(event.startsOn).font(.subheadline.weight(.semibold)).foregroundStyle(TrainingStyle.posterInk)
        }
    }

    private func summary(includesDate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if includesDate {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { dateLabel; sportLabel }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 2) { dateLabel; sportLabel }
                }
            } else { sportLabel }
            Text(event.title)
                .font(TrainingStyle.display(.title3)).foregroundStyle(.primary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 3).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let location = event.location?.optionalValue {
                    Label(location, systemImage: "mappin")
                } else if !event.sourceName.isEmpty { Text(event.sourceName) }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
            }
            .font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
        }
        .multilineTextAlignment(.leading).padding(14).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dateLabel: some View {
        Text(CompetitionDates.range(from: event.startsOn, to: event.endsOn))
            .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(.primary)
    }

    @ViewBuilder private var sportLabel: some View {
        if !sports.isEmpty { Text(sports).font(.caption.weight(.semibold)).foregroundStyle(TrainingStyle.action) }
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
    let event: TournamentEvent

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
        .task(id: scenePhase) { if scenePhase == .active { await load() } }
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
                if let image { TournamentPosterArtwork(image: image, maximumHeight: 285) }
                HStack(spacing: 8) {
                    if image == nil, !poster.failed { ProgressView().accessibilityHidden(true) }
                    Label("Открыть афишу", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(TrainingStyle.action)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                if image == nil, poster.failed {
                    Text("Миниатюра не загрузилась. Можно открыть оригинал.")
                        .font(.caption).foregroundStyle(TrainingStyle.secondaryText).padding([.horizontal, .bottom], 12)
                }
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
            ProgressView(details == nil ? "Загрузка подробностей…" : "Обновление подробностей…").font(.subheadline)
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
        status = .loading
        do {
            let received = try await model.requireClient().tournamentDetail(id: event.id)
            guard !Task.isCancelled, token == generation, owner == model.account?.id, role == model.role else { return }
            guard received.event.id == event.id else { throw BorcuhaError.invalidResponse }
            details = received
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
