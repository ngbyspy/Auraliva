import Combine
import Foundation

/// Only the settings section observes slider movement. The rest of the app
/// needs an update only when the playback path description changes.
@MainActor
final class AppVolume: ObservableObject {
    private static let enabledKey = "appVolumeEnabled"
    private static let percentKey = "appVolumePercent"
    private let defaults: UserDefaults
    var onGainChange: ((Float) -> Void)?

    @Published var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: Self.enabledKey)
            onGainChange?(gain)
        }
    }
    @Published private(set) var percent: Int
    var gain: Float { isEnabled ? Float(percent) / 100 : 1 }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        // A saved zero means mute. Only a missing setting defaults to 100%.
        let saved = defaults.object(forKey: Self.percentKey) as? Int ?? 100
        percent = min(100, max(0, saved))
    }

    func setPercent(_ value: Int) {
        let next = min(100, max(0, value))
        guard isEnabled, next != percent else { return }
        percent = next
        defaults.set(next, forKey: Self.percentKey)
        onGainChange?(gain)
    }
}
