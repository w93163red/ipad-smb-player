import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// Adjusts system volume (via a hidden MPVolumeView slider) and screen
/// brightness for the player's edge gestures.
@MainActor
final class SystemVolumeBrightness {
    static let shared = SystemVolumeBrightness()

    private var volumeView: MPVolumeView?
    private var volumeSlider: UISlider?

    var volume: Float {
        get { volumeSlider?.value ?? AVAudioSession.sharedInstance().outputVolume }
        set {
            ensureVolumeSlider()
            volumeSlider?.setValue(min(max(newValue, 0), 1), animated: false)
        }
    }

    var brightness: Double {
        get { Double(screen?.brightness ?? 0.5) }
        set { screen?.brightness = CGFloat(min(max(newValue, 0), 1)) }
    }

    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first?.screen
    }

    private func ensureVolumeSlider() {
        guard volumeSlider == nil, let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) ?? UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first else { return }
        let view = MPVolumeView(frame: CGRect(x: -4000, y: -4000, width: 1, height: 1))
        view.alpha = 0.01
        window.addSubview(view)
        volumeView = view
        volumeSlider = view.subviews.compactMap { $0 as? UISlider }.first
        if volumeSlider == nil {
            DispatchQueue.main.async { [weak self, weak view] in
                self?.volumeSlider = view?.subviews.compactMap { $0 as? UISlider }.first
            }
        }
    }
}
