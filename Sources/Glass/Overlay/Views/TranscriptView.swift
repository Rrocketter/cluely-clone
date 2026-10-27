import SwiftUI
import GlassCore

/// Live transcript: the last `maxLines` lines (8, or 2 under an answer), newest at the bottom. "them" left/gray, "me" right/blue,
/// volatile text dimmed. Long lines show their tail so the newest words stay in view.
struct TranscriptView: View {
    var listen: ListenController
    var maxLines: Int
    private static let maxCharacters = 280

    var body: some View {
        let lines = TranscriptDisplay.recent(listen.transcript.lines, count: maxLines)
        VStack(alignment: .leading, spacing: 6) {
            if let progress = listen.downloadProgress {
                downloadCard(progress)
            }
            if listen.micOff {
                micBanner
            }
            if lines.isEmpty {
                Text(placeholder)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                row(line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var placeholder: String {
        switch listen.phase {
        case .starting: return listen.downloadProgress == nil ? "Starting to listen…" : "Waiting for the speech model…"
        case .listening: return "Listening…"
        case .stopping: return "Stopping…"
        case .idle: return ""
        }
    }

    private func row(_ line: TranscriptLine) -> some View {
        let me = line.speaker == .me
        return HStack(spacing: 0) {
            if me { Spacer(minLength: 48) }
            Text(TranscriptDisplay.tail(line.text, maxCharacters: Self.maxCharacters))
                .font(.callout)
                .foregroundStyle(.primary)
                .multilineTextAlignment(me ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(me ? Color.blue.opacity(0.45) : Color.gray.opacity(0.28),
                            in: RoundedRectangle(cornerRadius: 8))
                .opacity(line.isFinal ? 1 : 0.55)
            if !me { Spacer(minLength: 48) }
        }
    }

    private func downloadCard(_ progress: Double) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 6) {
                Text("Downloading speech model").font(.headline)
                ProgressView(value: min(max(progress, 0), 1))
                Text("\(Int((progress * 100).rounded()))% · transcription starts when it finishes")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var micBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "mic.slash.fill")
                .foregroundStyle(.orange)
            Text("Mic off — only their side is transcribed")
                .font(.callout)
            Spacer(minLength: 0)
            Button("Open System Settings") { listen.openMicSettings() }
                .controlSize(.small)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}
