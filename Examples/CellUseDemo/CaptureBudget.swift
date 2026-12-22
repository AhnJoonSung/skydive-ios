import Foundation

// Delay after a completed screenshot, not a frame-rate guarantee. Only
// amplitude and time affect scheduling. This never gates the microphone.
struct CaptureBudget {
    enum Decision: Equatable {
        case wait(UInt32)
        case end
    }

    private var activeUntil = -Double.infinity
    private var hotSince: Double?
    private var previous: UInt64 = 0

    mutating func wake(at now: Double) {
        activeUntil = max(activeUntil, now + 2.5)
    }

    static func tooHot(_ state: ProcessInfo.ThermalState) -> Bool {
        state == .serious || state == .critical
    }

    mutating func update(now: Double, heat: ProcessInfo.ThermalState, lowPower: Bool,
                         paused: Bool, interaction: Bool, levels: UInt64) -> Decision {
        if heat == .critical { return .end }
        if heat == .serious {
            if let hotSince, now - hotSince >= 15 { return .end }
            if hotSince == nil { hotSince = now }
        } else { hotSince = nil }
        guard !paused else { return .wait(0) }

        // Recent 20 ms bins from the existing audio device. A missed quiet
        // utterance still reaches WebRTC and the command channel wakes capture.
        if previous != levels {
            previous = levels
            if (0..<5).contains(where: { (levels >> (4 * $0)) & 15 >= 4 }) {
                activeUntil = max(activeUntil, now + 1.6)
            }
        }
        let busy = interaction || now < activeUntil
        if heat == .serious { return .wait(busy ? 300 : 950) }
        if heat == .fair || lowPower { return .wait(busy ? 115 : 800) }
        return .wait(busy ? 65 : 650)
    }
}
