import Foundation
import Network
import Observation

/// Observe only this app's own advertised service. Seeing it in Bonjour is
/// useful diagnostic information, not proof that Settings lists it.
@MainActor @Observable
final class PairingSignal {
    enum State {
        case searching, visible, missing, unavailable

        var message: String {
            switch self {
            case .searching: "Checking local visibility…"
            case .visible: "Visible on this iPhone. Switch to Developer Mode now."
            case .missing: "Host not visible locally. Check Wi-Fi and Local Network, then restart pairing."
            case .unavailable: "Local visibility check unavailable. Check Local Network permission."
            }
        }
        var icon: String { self == .visible ? "checkmark.circle" : "antenna.radiowaves.left.and.right" }
    }

    private(set) var state = State.searching
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var timeout: Task<Void, Never>?

    func observe(_ id: UUID) {
        stop()
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let watcher = NWBrowser(for: .bonjour(type: "_remotepairing-pairable-host._tcp", domain: "local."), using: parameters)
        browser = watcher
        watcher.browseResultsChangedHandler = { [weak self, weak watcher] results, _ in
            let found = results.contains { result in
                guard case .service(let name, _, _, _) = result.endpoint else { return false }
                return UUID(uuidString: name) == id
            }
            Task { @MainActor in
                guard let self, let watcher, self.browser === watcher else { return }
                if found {
                    self.state = .visible
                } else if self.state == .visible {
                    self.state = .missing
                }
            }
        }
        watcher.stateUpdateHandler = { [weak self, weak watcher] status in
            guard case .failed = status else { return }
            Task { @MainActor in
                guard let self, let watcher, self.browser === watcher else { return }
                self.state = .unavailable
            }
        }
        watcher.start(queue: .main)
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            if self?.state == .searching { self?.state = .missing }
        }
    }

    func stop() {
        timeout?.cancel()
        timeout = nil
        browser?.cancel()
        browser = nil
        state = .searching
    }
}
