import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import GlassCore

/// Resume and company notes sent in the system prompt. Edits stay in drafts and are committed on
/// focus loss, tab switch and window close (each commit starts a new chat session).
struct ContextTab: View {
    var model: SettingsModel

    var body: some View {
        Form {
            ContextEditor(model: model, title: "Resume / about me", keyPath: \.resumeContext)
            ContextEditor(model: model, title: "Company & role (job description, what they build, interviewers…)", keyPath: \.companyContext)
            Text("Sent with every question. Changing it starts a new session.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct ContextEditor: View {
    var model: SettingsModel
    let title: String
    let keyPath: WritableKeyPath<GlassCore.Settings, String>
    @State private var draft = ""
    @State private var importFailed = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            TextEditor(text: $draft)
                .font(.body)
                .focused($focused)
                .frame(height: 120)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.4)))
            HStack {
                Text("\(draft.count) characters").font(.caption).foregroundStyle(.secondary)
                if importFailed {
                    Text("Couldn't read that file").font(.caption).foregroundStyle(.red)
                }
                Spacer()
                Button("Import…", action: choose)
                Button("Clear") { draft = ""; importFailed = false; commit() }
                    .disabled(draft.isEmpty)
            }
        }
        .onAppear { draft = model.settings[keyPath: keyPath] }
        .onDisappear { commit() }
        .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in commit() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in commit() }
    }

    private func commit() {
        if draft != model.settings[keyPath: keyPath] { model.update { $0[keyPath: keyPath] = draft } }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .plainText, .text]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            if let text = Self.readText(url) {
                importFailed = false
                draft = text
                commit()
            } else {
                importFailed = true
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(panel.runModal())
        }
    }

    private static func readText(_ url: URL) -> String? {
        let text: String?
        if url.pathExtension.lowercased() == "pdf" {
            text = PDFDocument(url: url)?.string
        } else {
            text = try? String(contentsOf: url, encoding: .utf8)
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
}
