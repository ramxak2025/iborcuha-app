import SwiftUI

private struct MatoriLaunchFrame: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        let frame = UIStoryboard(name: "LaunchScreen", bundle: .main).instantiateViewController(withIdentifier: "LaunchFrame")
        // The window can adopt the user's in-app theme while this last frame dissolves.
        frame.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        return frame
    }

    func updateUIViewController(_ viewController: UIViewController, context: Context) {}
}

struct MatoriSessionOpeningView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var systemScheme
    @State private var openingScheme: ColorScheme?
    @State private var showsStatus = false
    let error: String?
    let retry: () -> Void
    let signIn: () -> Void

    private var needsHelp: Bool { showsStatus || error != nil }

    var body: some View {
        ZStack {
            Color("LaunchCanvas").ignoresSafeArea()
            MatoriLaunchFrame().ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Matori").accessibilityValue("Проверяем вход")
                .accessibilityAddTraits(.isImage).accessibilityIdentifier("startup.restoring")
                .accessibilityHidden(needsHelp)
            if needsHelp {
                GeometryReader { area in
                    let screenCenter = (area.size.height + area.safeAreaInsets.bottom - area.safeAreaInsets.top) / 2
                    recoveryControls.padding(.top, screenCenter + 44)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, openingScheme ?? systemScheme)
        .onAppear { openingScheme = systemScheme }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: needsHelp)
        .onChange(of: error, initial: true) { _, message in
            if message != nil { showsStatus = true }
        }
        .task {
            // This changes only the help on screen. The session can finish at any time.
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            showsStatus = true
        }
    }

    private var recoveryControls: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    Text(error == nil ? "Проверяем вход" : "Не удалось восстановить вход")
                        .font(TrainingStyle.display(.title2))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(error == nil ? "startup.waiting" : "startup.error")
                    if let error {
                        Text(verbatim: error).font(.body).foregroundStyle(TrainingStyle.secondaryText)
                    }
                }
                .multilineTextAlignment(.center)
                if error != nil {
                    Button("Повторить", action: retry)
                        .buttonStyle(SportPrimaryButtonStyle()).accessibilityIdentifier("startup.retry")
                }
                Button("Перейти ко входу", action: signIn)
                    .buttonStyle(TrainingTextButtonStyle()).accessibilityIdentifier("startup.signIn")
            }
            .frame(maxWidth: 380).padding(.horizontal, 24).padding(.bottom, 16).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The photographic opening belongs to the interactive sign-in form.
struct MatoriOpeningView: View {
    let width: CGFloat
    let height: CGFloat
    let statusInset: CGFloat
    let playbackAllowed: Bool

    var body: some View {
        let signatureWidth = min(182, width * 0.47)
        let opticalInset = signatureWidth * 64 / 1083.099616
        let imageCenter = statusInset + (height - statusInset - 30) / 2
        ZStack(alignment: .topLeading) {
            TrainingStyle.graphite
            AuthFilmSurface(playbackAllowed: playbackAllowed)
                .frame(width: width * 1.14, height: height)
                .offset(x: width * 0.08)
            Image("AuthFilmCaptionShade")
                .resizable()
                .frame(width: width, height: height)
            Image("AuthFilmStatusShade")
                .resizable()
                .frame(width: width, height: statusInset + 28)
            Image("AuthLaunchLockup")
                .resizable()
                .renderingMode(.original)
                .scaledToFit()
                .frame(width: signatureWidth, height: signatureWidth * 328 / 1083.099616)
                .position(x: 24 - opticalInset + signatureWidth / 2, y: imageCenter)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Matori")
    }
}
