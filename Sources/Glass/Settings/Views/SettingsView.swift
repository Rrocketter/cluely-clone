import SwiftUI
import GlassCore

struct SettingsView: View {
    var model: SettingsModel
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            GeneralTab(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(0)
            ContextTab(model: model)
                .tabItem { Label("Context", systemImage: "person.text.rectangle") }
                .tag(3)
            HotkeysTab(model: model)
                .tabItem { Label("Hotkeys", systemImage: "keyboard") }
                .tag(1)
            ListenTab(model: model)
                .tabItem { Label("Listen", systemImage: "waveform") }
                .tag(2)
        }
        .frame(width: 480, height: 380)
        .onChange(of: tab) { _, _ in model.stopRecording() }
    }
}

private struct GeneralTab: View {
    var model: SettingsModel
    @State private var keyDraft = ""
    @State private var modelDraft = ""
    @FocusState private var keyFocused: Bool
    @FocusState private var modelFocused: Bool
    @State private var workspaceDraft = ""
    @FocusState private var workspaceFocused: Bool

    var body: some View {
        Form {
            Picker("Backend", selection: Binding(
                get: { model.settings.backend },
                set: { v in model.update { $0.backend = v } }
            )) {
                Text("Claude API").tag(BackendKind.api)
                Text("Claude CLI (claude -p) (coming soon)").tag(BackendKind.cli).disabled(true)
            }

            VStack(alignment: .leading, spacing: 4) {
                if model.hasKey {
                    HStack {
                        Text("API key")
                        Spacer()
                        Text("Key stored").foregroundStyle(.secondary)
                        Button("Remove key") { model.removeKey() }
                    }
                }
                SecureField(model.hasKey ? "Replace key" : "API key", text: $keyDraft)
                    .textFieldStyle(.roundedBorder)
                    .focused($keyFocused)
                    .onSubmit(commitKey)
                    .onChange(of: keyFocused) { _, focused in if !focused { commitKey() } }
                if let msg = model.keyMessage {
                    Text(msg).font(.caption).foregroundStyle(msg.hasPrefix("Couldn't") ? .red : .secondary)
                }
            }

            TextField("Workspace ID (only for keys not tied to a workspace)", text: $workspaceDraft)
                .focused($workspaceFocused)
                .onSubmit(commitWorkspace)
                .onChange(of: workspaceFocused) { _, focused in if !focused { commitWorkspace() } }

            TextField("Model", text: $modelDraft)
                .focused($modelFocused)
                .onSubmit(commitModel)
                .onChange(of: modelFocused) { _, focused in if !focused { commitModel() } }

            Picker("Effort", selection: Binding(
                get: { model.settings.effort },
                set: { v in model.update { $0.effort = v } }
            )) {
                ForEach(Effort.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }

            HStack {
                Text("Opacity")
                Slider(value: Binding(
                    get: { model.settings.overlayOpacity },
                    set: { v in model.update { $0.overlayOpacity = v } }
                ), in: 0.4...1.0)
                Text("\(Int((model.settings.overlayOpacity * 100).rounded()))%")
                    .monospacedDigit().frame(width: 44, alignment: .trailing)
            }

            Toggle("Launch at login (coming soon)", isOn: .constant(false))
                .disabled(true)
        }
        .formStyle(.grouped)
        .onAppear { modelDraft = model.settings.model; workspaceDraft = model.settings.workspaceID }
        .onChange(of: model.settings.model) { _, v in if !modelFocused { modelDraft = v } }
    }

    private func commitKey() {
        guard !keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if model.saveKey(keyDraft) { keyDraft = "" }
    }

    private func commitWorkspace() {
        let value = workspaceDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        workspaceDraft = value
        if value != model.settings.workspaceID { model.update { $0.workspaceID = value } }
    }

    private func commitModel() {
        let trimmed = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? GlassCore.Settings().model : trimmed
        modelDraft = value
        if value != model.settings.model { model.update { $0.model = value } }
    }
}

private struct HotkeysTab: View {
    var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ForEach(HotkeyAction.allCases, id: \.self) { action in
                    HotkeyRecorderView(model: model, action: action)
                }
            } footer: {
                Text("Click a shortcut, then press the new combination. It must include ⌘, ⌃ or ⌥.")
            }
            Section {
                Button("Restore defaults") { model.restoreDefaultHotkeys() }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ListenTab: View {
    var model: SettingsModel

    var body: some View {
        Form {
            Stepper(value: Binding(
                get: { model.settings.transcriptMinutes },
                set: { v in model.update { $0.transcriptMinutes = v } }
            ), in: 1...10) {
                Text("Transcript window: \(model.settings.transcriptMinutes) min")
            }
            Toggle("Include screenshot in \"What should I say\"", isOn: Binding(
                get: { model.settings.includeScreenshotInSay },
                set: { v in model.update { $0.includeScreenshotInSay = v } }
            ))
            Toggle("Auto mode", isOn: Binding(
                get: { model.settings.autoMode },
                set: { v in model.update { $0.autoMode = v } }
            ))
        }
        .formStyle(.grouped)
    }
}
