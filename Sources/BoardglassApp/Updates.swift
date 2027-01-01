import BoardglassKit
import Sparkle
import SwiftUI

/// Keeps the downloaded app up to date. A copy you built yourself has no feed in its Info.plist, so it has no updater and never goes online.
/// Sparkle asks before it looks for the first time, and sends nothing about the Mac.
@MainActor @Observable
final class Updates: NSObject {
    static let shared = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") == nil ? nil : Updates()

    private(set) var canCheck = false
    var automatic: Bool { didSet { controller.updater.automaticallyChecksForUpdates = automatic } }
    @ObservationIgnored private var controller: SPUStandardUpdaterController!
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []
    @ObservationIgnored private let guardian = Guardian()

    private override init() {
        automatic = false
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: guardian, userDriverDelegate: nil)
        let updater = controller.updater
        automatic = updater.automaticallyChecksForUpdates
        watches = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.canCheck = updater.canCheckForUpdates }
            },
            updater.observe(\.automaticallyChecksForUpdates) { [weak self] updater, _ in      // the answer to Sparkle's own question
                MainActor.assumeIsolated { if self?.automatic != updater.automaticallyChecksForUpdates { self?.automatic = updater.automaticallyChecksForUpdates } }
            },
        ]
    }

    func check() { controller.checkForUpdates(nil) }

    /// An update waits while an agent is flashing a board: the app has to be there when the board comes back.
    private final class Guardian: NSObject, SPUUpdaterDelegate {
        func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock install: @escaping () -> Void) -> Bool {
            MainActor.assumeIsolated {
                guard Self.flashing else { return false }
                Task { @MainActor in
                    let patience = ContinuousClock.now + .seconds(600)      // a port somebody let go of and forgot
                    var quiet = 0      // the board coming back isn't the end: the flash call still has its log lines to answer with
                    while quiet < 20, ContinuousClock.now < patience {
                        try? await Task.sleep(for: .seconds(1))
                        quiet = Self.flashing ? 0 : quiet + 1
                    }
                    install()
                }
                return true
            }
        }

        @MainActor private static var flashing: Bool {
            Model.shared.hub.devices.contains { if case .released = $0.state { true } else { false } }
        }
    }
}

struct UpdateCommands: View {
    @Bindable var updates: Updates
    var body: some View {
        Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
        Toggle("Check Automatically", isOn: $updates.automatic)
    }
}
