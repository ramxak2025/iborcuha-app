import BorcuhaCore
import SwiftUI

/// The route carries only an ID. A fresh scoped response supplies both the title and the playable URL.
struct MaterialPlayerScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var checked: TrainingMaterial?
    @State private var verifiedOwner: String?
    @State private var issue: String?
    @State private var providerState: ProviderVideoState = .loading
    @State private var attempt = UUID()
    let materialID: String
    let role: Role

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let issue {
                    ContentUnavailableView {
                        Label("Видео недоступно", systemImage: "play.slash")
                    } description: { Text(issue) } actions: {
                        Button("Повторить", action: retry).buttonStyle(.bordered)
                    }
                } else if let checked, verifiedOwner == model.account?.id, role == model.role,
                          scenePhase == .active, let link = MaterialVideoLink(checked.url) {
                    if case .failed(let reason) = providerState {
                        ContentUnavailableView {
                            Label("Не удалось воспроизвести видео", systemImage: "play.slash")
                        } description: { Text(reason.message) } actions: {
                            Button("Повторить", action: retry).buttonStyle(.bordered)
                        }
                    } else {
                        let current = attempt
                        Color.black
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .frame(minHeight: 200)
                            .overlay {
                                ProviderVideoWebView(link: link) { state in
                                    guard current == attempt, verifiedOwner == model.account?.id,
                                          model.role == role, scenePhase == .active else { return }
                                    providerState = state
                                }
                            }
                            .id(current)
                        if case .loading = providerState {
                            ProgressView("Загрузка плеера…").font(.subheadline)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(checked.title).font(TrainingStyle.display(.title)).accessibilityAddTraits(.isHeader)
                        Text([checked.coachName, link.provider == .youtube ? "YouTube" : "VK Видео"].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
                    }
                } else {
                    ProgressView("Проверка доступа…").frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
        .background(TrainingStyle.canvas)
        .navigationTitle("Просмотр видео")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .accessibilityIdentifier("material.player")
        .task(id: attempt) {
            guard scenePhase == .active, model.role == role, let owner = model.account?.id else { return }
            let current = attempt
            do {
                let item = try await model.requireClient().material(id: materialID, role: role)
                guard !Task.isCancelled, current == attempt, scenePhase == .active,
                      owner == model.account?.id, model.role == role else { return }
                guard item.id == materialID, MaterialVideoLink(item.url) != nil else {
                    issue = "Эта ссылка не ведёт на поддерживаемое видео YouTube или VK."
                    return
                }
                verifiedOwner = owner
                checked = item
            } catch {
                guard !Task.isCancelled, current == attempt, scenePhase == .active,
                      owner == model.account?.id, model.role == role else { return }
                issue = materialReadError(error)
            }
        }
        .onChange(of: scenePhase) { retry() }
        .onChange(of: model.account?.id) { retry() }
        .onChange(of: model.role) { retry() }
        .onDisappear { retry() }
    }

    private func retry() {
        verifiedOwner = nil
        checked = nil
        issue = nil
        providerState = .loading
        attempt = UUID()
    }
}

func materialReadError(_ error: Error) -> String {
    if let apiError = error as? BorcuhaError,
       case .server(let status, _, _) = apiError, [403, 404].contains(status) {
        return "Видео удалено или у вашего аккаунта больше нет доступа."
    }
    return readableError(error)
}

private extension ProviderVideoFailure {
    var message: String {
        switch self {
        case .embeddingDisabled: "Автор разрешил просмотр только на площадке."
        case .unavailable: "Владелец мог закрыть видео или удалить его с площадки."
        case .identity: "Площадка не приняла запрос плеера Matori."
        case .network: "Не удалось подключиться к видеоплощадке. Проверьте соединение."
        case .playback: "Площадка не смогла воспроизвести это видео."
        }
    }
}
