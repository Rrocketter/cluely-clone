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

/// A superseded answer's partial text: dimmed, collapsed to one line with a disclosure.
struct InterruptedAnswerView: View {
    var text: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                    Badge(text: "interrupted", color: .orange)
                    if !expanded {
                        Text(text.split(whereSeparator: \.isNewline).joined(separator: " "))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Collapse" : "Show the interrupted answer")
            if expanded {
                MarkdownView(blocks: parseMarkdown(text))
                    .textSelection(.enabled)
            }
        }
        .opacity(0.55)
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
