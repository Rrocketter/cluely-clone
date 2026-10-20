import SwiftUI
import GlassCore

struct AnswerView: View {
    var text: String
    var auto: Bool
    var interrupted: Bool
    var streaming: Bool
    @Binding var moreExpanded: Bool

    var body: some View {
        let parts = splitAtFirstRule(parseMarkdown(text))
        VStack(alignment: .leading, spacing: 10) {
            if auto || interrupted {
                HStack(spacing: 6) {
                    if auto { Badge(text: "auto", color: .blue) }
                    if interrupted { Badge(text: "interrupted", color: .orange) }
                }
            }
            if parts.summary.isEmpty && parts.detail.isEmpty && streaming {
                ProgressView().controlSize(.small)
            }
            MarkdownView(blocks: parts.summary)
            if !parts.detail.isEmpty {
                Button(moreExpanded ? "Less ▴" : "More ▾") { moreExpanded.toggle() }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                if moreExpanded {
                    MarkdownView(blocks: parts.detail)
                }
            }
        }
        .textSelection(.enabled)
    }
}

struct Badge: View {
    var text: String
    var color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.25), in: Capsule())
            .foregroundStyle(color)
    }
}
