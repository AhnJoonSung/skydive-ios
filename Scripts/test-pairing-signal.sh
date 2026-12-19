#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Exercise the actual observer against a throwaway, unrelated Bonjour type.
sed 's/_remotepairing-pairable-host\._tcp/_sdcheck._tcp/g' Examples/CellUseDemo/PairingSignal.swift > "$tmp/Signal.swift"
cat > "$tmp/Test.swift" <<'SWIFT'
import Foundation
import Network
@main struct Test {
    @MainActor static func main() async throws {
        let signal = PairingSignal()
        let id = UUID()
        let listener = try NWListener(using: .tcp)
        listener.service = .init(name: id.uuidString, type: "_sdcheck._tcp", domain: "local.")
        listener.newConnectionHandler = { $0.cancel() }
        listener.start(queue: .main)
        defer { listener.cancel(); signal.stop() }
        signal.observe(id)
        for _ in 0..<80 where signal.state != .visible { try await Task.sleep(for:.milliseconds(100)) }
        guard signal.state == .visible else { throw Failure.visibility }
        signal.observe(UUID())
        try await Task.sleep(for: .milliseconds(4300))
        guard signal.state == .missing else { throw Failure.unrelated }
        signal.observe(id)
        signal.stop()
        try await Task.sleep(for: .milliseconds(250))
        guard signal.state == .searching else { throw Failure.lateEvent }
        print("Bonjour visibility, unrelated service isolation and cancellation passed")
    }
    enum Failure: Error { case visibility, unrelated, lateEvent }
}
SWIFT
swiftc -swift-version 6 "$tmp/Signal.swift" "$tmp/Test.swift" -o "$tmp/check"
"$tmp/check"
