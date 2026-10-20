import AppKit
import SwiftUI
import GlassCore

struct CodeBlockView: View {
    var language: String?
    var code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "code")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            ScrollView(.horizontal) {
                Text(Self.highlighted(code, language: language))
                    .font(.system(size: 12, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    static func highlighted(_ code: String, language: String?) -> AttributedString {
        var out = AttributedString()
        var cursor = code.startIndex
        for token in highlight(code, language: language) {
            if cursor < token.range.lowerBound {
                out += AttributedString(String(code[cursor..<token.range.lowerBound]))
            }
            var piece = AttributedString(String(code[token.range]))
            piece.foregroundColor = color(token.kind)
            out += piece
            cursor = token.range.upperBound
        }
        if cursor < code.endIndex { out += AttributedString(String(code[cursor...])) }
        return out
    }

    private static func color(_ kind: TokenKind) -> Color {
        switch kind {
        case .keyword: Color(red: 0.99, green: 0.37, blue: 0.64)
        case .string: Color(red: 0.99, green: 0.55, blue: 0.40)
        case .comment: Color(white: 0.55)
        case .number: Color(red: 0.82, green: 0.75, blue: 0.47)
        case .plain: .primary
        }
    }
}
