import SwiftUI

enum AuthenticationMotion {
    static let entrance = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.28)
    static let feedback = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
}

/// The storyboard and sign-in use the same inset and the same two brand masters.
/// Only the separately cropped upper ribbon moves when the live form appears.
struct MatoriLaunchMasthead: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let width: CGFloat
    let entered: Bool

    var body: some View {
        let logoWidth = min(224, width * 0.62)
        let ribbonWidth = width * 0.74
        let travel: CGFloat = entered || reduceMotion ? 0 : 32
        VStack(alignment: .leading, spacing: 4) {
            Image("BrandLockup")
                .resizable().renderingMode(.original).scaledToFit()
                .frame(width: logoWidth, height: logoWidth * 328 / 1083.099616)
                .padding(.leading, 20 - logoWidth * 64 / 1083.099616)
                .accessibilityLabel("Matori")
            Text("Сервис для управления клубом и тренировками")
                .font(.custom("GolosText-Regular", size: 15, relativeTo: .subheadline))
                .foregroundStyle(TrainingStyle.ivory)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20)
                .padding(.trailing, typeSize.isAccessibilitySize ? 20 : width * 0.36)
        }
        .padding(.top, 5)
        .padding(.bottom, 19)
        .frame(width: width, alignment: .leading)
        .frame(minHeight: 138, alignment: .center)
        .overlay(alignment: .topTrailing) {
            if !typeSize.isAccessibilitySize {
                Image("BrandRibbon")
                    .resizable().renderingMode(.original).scaledToFit()
                    .frame(width: ribbonWidth, height: ribbonWidth * 240 / 448)
                    .offset(x: ribbonWidth - 116 + travel, y: 23 + travel)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, .dark)
        .background(Color("AuthMasthead"))
        .clipped()
        .accessibilityElement(children: .combine)
    }
}
