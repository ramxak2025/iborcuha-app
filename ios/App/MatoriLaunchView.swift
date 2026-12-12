import SwiftUI

/// The storyboard uses the same photographic crop, wordmark and status-bar treatment.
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
