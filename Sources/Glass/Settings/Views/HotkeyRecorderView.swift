import SwiftUI
import GlassCore

/// One row: action name, the current combo (click to record), and any inline error.
struct HotkeyRecorderView: View {
    var model: SettingsModel
    var action: HotkeyAction

    private var isRecording: Bool { model.recording == action }
    private var error: String? { model.inputErrors[action] ?? model.registrationErrors[action] }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(action.displayName)
                Spacer()
                Button(isRecording ? "Press shortcut… (Esc cancels)" : (model.settings.hotkeys.map[action]?.display ?? "Not set")) {
                    model.toggleRecording(action)
                }
                .buttonStyle(.bordered)
                .tint(isRecording ? .accentColor : nil)
                .frame(minWidth: 190, alignment: .trailing)
            }
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
}
