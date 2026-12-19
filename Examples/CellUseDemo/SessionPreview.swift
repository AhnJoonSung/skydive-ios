import Foundation

/// The PiP stream only receives this bounded, privacy-filtered description.
struct SessionPreview: Equatable {
    let title: String
    let detail: String

    init(paused: Bool, ready: Bool, quiet: Bool, issue: ControlIssue?, note: SessionNote?, hidden: Bool, compact: Bool = false) {
        if paused {
            title = "Paused"
            detail = compact ? "Resume in app" : "Open Skydive to resume"
        } else if let issue {
            title = "Skydive"
            detail = issue.title
        } else if let note {
            title = switch note.kind {
            case .reply: "Reply"
            case .help: "Needs help"
            case .progress: "Working"
            case .done: "Done"
            }
            detail = hidden ? (compact ? "Read in app" : "Open Skydive to read") : note.preview.text
        } else {
            title = "Skydive"
            detail = quiet ? "No sound detected" : ready ? "Listening" : "Connecting…"
        }
    }
}

/// An explicit restore hands control back to Skydive. Other dismissals
/// after a successful start must not leave capture running unseen.
enum PicturePhase {
    case inline, starting, floating, restoring, unavailable

    var visible: Bool { self == .floating || self == .restoring }
    var endsSessionOnDismissal: Bool { self == .floating }
}
