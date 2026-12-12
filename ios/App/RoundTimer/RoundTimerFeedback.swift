import AVFoundation
import UIKit

enum RoundTimerCue: String {
    case round = "Round"
    case rest = "Rest"
    case finish = "Finish"
    case warning = "Warning"

    var resourceName: String { "RoundTimer" + rawValue }
    var soundFileName: String { resourceName + ".wav" }
}

@MainActor
final class RoundTimerFeedback {
    private var player: AVAudioPlayer?

    func play(_ cue: RoundTimerCue, sound: Bool, haptics: Bool) {
        if haptics {
            switch cue {
            case .round: UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            case .rest: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case .finish: UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .warning: UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
        guard sound, let url = Bundle.main.url(forResource: cue.resourceName, withExtension: "wav") else { return }
        do {
            // Ambient audio respects the Ring/Silent switch and mixes with other apps.
            try AVAudioSession.sharedInstance().setCategory(.ambient)
            let nextPlayer = try AVAudioPlayer(contentsOf: url)
            player = nextPlayer
            nextPlayer.play()
        } catch {
            // An interruption or unavailable route must never affect timing.
        }
    }

    func stop() {
        player?.stop()
        player = nil
    }
}
