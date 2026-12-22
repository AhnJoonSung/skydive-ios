#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation
var policy = CaptureBudget()
@MainActor func check(_ t: Double, _ expected: CaptureBudget.Decision, heat: ProcessInfo.ThermalState = .nominal,
           low: Bool = false, paused: Bool = false, input: Bool = false, sound: UInt64 = 0) {
    precondition(policy.update(now: t, heat: heat, lowPower: low, paused: paused,
                               interaction: input, levels: sound) == expected)
}
policy.wake(at: 0)
check(0, .wait(65))
check(2.5, .wait(650))
check(3, .wait(65), sound: 0x40000)
check(5, .wait(650), sound: 0x40000)
check(6, .wait(65), input: true)
check(7, .wait(0), paused: true, input: true, sound: 0x88888)
check(8, .wait(800), low: true)
check(9, .wait(115), heat: .fair, input: true)
check(10, .wait(300), heat: .serious, input: true)
check(24, .wait(950), heat: .serious)
check(25, .wait(650))
check(26, .wait(950), heat: .serious)
check(41, .end, heat: .serious)
check(42, .end, heat: .critical, paused: true)
precondition(CaptureBudget.tooHot(.serious) && !CaptureBudget.tooHot(.fair))
print("Capture wake, silence, pause, low power, cooling recovery and thermal stop passed")
SWIFT
swiftc -swift-version 6 Examples/CellUseDemo/CaptureBudget.swift "$tmp/main.swift" -o "$tmp/check"
"$tmp/check"
