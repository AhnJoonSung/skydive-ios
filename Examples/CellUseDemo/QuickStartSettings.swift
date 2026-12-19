import Accessibility
import AppIntents
import SwiftUI

struct QuickStartSettings: View {
    @AppStorage("picture.compact") private var compact = true
    @State private var settingsUnavailable = false

    var body: some View {
        Form {
            Section("Small window") {
                Toggle("Compact preview", isOn: $compact)
                Text("Pinch the window smaller or slide it off either edge to hide it. Sharing continues while hidden. Closing it ends sharing.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Start Skydive") {
                Text("In Shortcuts, save a shortcut with the Start Skydive action. Then choose a way to launch it below.")
                ShortcutsLink()
                Text("Starting a session shares your screen and microphone with OpenAI. Unlock and confirmation preferences still apply.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Floating button") {
                Button {
                    Task {
                        do { try await AccessibilitySettings.openSettings(for: .assistiveTouch) }
                        catch { settingsUnavailable = true }
                    }
                } label: {
                    Label("Open AssistiveTouch", systemImage: "circle.circle")
                }
                if settingsUnavailable {
                    Text("Go to Settings → Accessibility → Touch → AssistiveTouch.")
                }
                Text("Turn on AssistiveTouch, choose Double Tap and select your saved shortcut. This button opens Skydive without a video window.")
            }
            Section("Back Tap") {
                Text("Settings → Accessibility → Touch → Back Tap → Double Tap or Triple Tap → your saved shortcut.")
            }
            Section("Action Button · supported models only") {
                Text("Settings → Action Button → Shortcut → Choose a Shortcut → Start Skydive. Press and hold the button to start.")
            }
        }
        .navigationTitle("Quick start")
        .navigationBarTitleDisplayMode(.inline)
    }
}
