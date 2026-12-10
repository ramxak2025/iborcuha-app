import SwiftUI

/// The launch storyboard uses the same asset coordinates, including each
/// master's original optical margins. Both resolve the system appearance.
struct MatoriLaunchMasthead: View {
    var body: some View {
        GeometryReader { geometry in
            let logoWidth = min(232, geometry.size.width * 0.58)
            let logoHeight = logoWidth * 328 / 1083.099616
            ZStack(alignment: .topLeading) {
                Image("BrandLockup")
                    .resizable().renderingMode(.original).scaledToFit()
                    .frame(width: logoWidth, height: logoHeight)
                    .offset(x: 10, y: 12)
                Image("BrandRibbon")
                    .resizable().renderingMode(.original).scaledToFit()
                    .frame(width: 204, height: 204 * 240 / 448)
                    .offset(x: geometry.size.width - 116, y: 18)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
        }
        .frame(height: 128)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Matori")
        .accessibilityAddTraits(.isImage)
    }
}

struct MatoriSessionRecoveryView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: SessionRestorationState
    let activeTimer: Bool
    let openTimer: () -> Void
    let retry: () -> Void
    let signIn: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MatoriLaunchMasthead()
                VStack(alignment: .leading, spacing: 12) {
                    switch state {
                    case .idle, .restoring, .slow:
                        Text("Открываем профиль")
                            .font(TrainingStyle.display(.title))
                            .accessibilityAddTraits(.isHeader)
                        if state == .slow {
                            Text("Ждём ответа сервера. Таймер доступен на этом iPhone.")
                                .font(.body)
                                .foregroundStyle(TrainingStyle.secondaryText)
                                .transition(.opacity)
                        }
                    case .failed(let reason):
                        Text("Не удалось открыть профиль")
                            .font(TrainingStyle.display(.title))
                            .accessibilityAddTraits(.isHeader)
                        Text(reason).foregroundStyle(TrainingStyle.secondaryText)
                        Button("Повторить", action: retry)
                            .buttonStyle(SportPrimaryButtonStyle())
                            .padding(.top, 6)
                    }
                    if activeTimer || state == .slow || failed {
                        Button(action: openTimer) {
                            Label(activeTimer ? "Вернуться к таймеру" : "Таймер без входа", systemImage: "timer")
                        }
                        .buttonStyle(TrainingTextButtonStyle())
                    }
                    if failed {
                        Button("Войти в другой аккаунт", action: signIn)
                            .buttonStyle(TrainingTextButtonStyle())
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 24)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(TrainingStyle.posterInk)
        .background(Color("LaunchCanvas").ignoresSafeArea())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state == .slow)
    }

    private var failed: Bool {
        if case .failed = state { return true }
        return false
    }
}
