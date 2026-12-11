import SwiftUI

/// The storyboard uses the same center crop, reverse master, shades and seam.
struct MatoriOpeningView: View {
    let width: CGFloat
    let height: CGFloat
    let statusInset: CGFloat
    let showsDescription: Bool
    let playbackAllowed: Bool

    var body: some View {
        let signatureWidth = min(244, width * 0.60)
        let inkInset = signatureWidth * 64 / 1083.099616
        ZStack(alignment: .bottomLeading) {
            AuthFilmSurface(playbackAllowed: playbackAllowed)
                .frame(width: width, height: height)
                .accessibilityHidden(true)
            Image("AuthFilmStatusShade")
                .resizable()
                .frame(width: width, height: statusInset + 28)
                .frame(maxHeight: .infinity, alignment: .top)
                .accessibilityHidden(true)
            Image("AuthFilmCaptionShade")
                .resizable()
                .frame(width: width, height: min(height, 180))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Image("AuthLaunchLockup")
                    .resizable()
                    .renderingMode(.original)
                    .scaledToFit()
                    .frame(width: signatureWidth, height: signatureWidth * 328 / 1083.099616)
                    .padding(.leading, 24 - inkInset)
                if showsDescription {
                    Text("Сервис для управления\nклубом и тренировками")
                        .font(.custom("GolosText-Regular", size: 14, relativeTo: .subheadline))
                        .foregroundStyle(TrainingStyle.ivory)
                        .padding(.leading, 24)
                        .padding(.top, -2)
                }
            }
            .padding(.bottom, showsDescription ? 28 : 12)

            Image("AuthFilmSeam")
                .resizable()
                .frame(width: 80, height: 16)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .frame(width: width, height: height, alignment: .bottomLeading)
        .background(TrainingStyle.graphite)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsDescription ? "Matori. Сервис для управления клубом и тренировками" : "Matori")
    }
}
