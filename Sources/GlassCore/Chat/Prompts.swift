import Foundation

public struct PromptPreset {
    public static let formatSuffix = "Be as brief as possible: no preamble, no restating the question, no closing remarks. If the answer is code, reply with only the optimal solution in one fenced code block and nothing else. Otherwise give 2–4 terse bullet points; add a line containing only --- and then detail only if it is essential."

    /// Marks a first-stage reply that is a rewritten problem for the solver, not an answer.
    public static let solveMarker = "<<SOLVE>>"

    /// Appended to screen asks: code problems are rewritten for a second, text-only call.
    public static let solveRouting = "If the screenshot shows a programming problem and I want it solved (or asked nothing specific), don't solve it. Reply with a line containing only \(solveMarker), then a complete, self-contained prompt for an engineer who can't see my screen: the full problem statement, the required function or class signature, input and output format, constraints, and every example, copied exactly. Name the language shown on screen, or Python if none is shown. Otherwise ignore this paragraph and answer normally."

    /// System prompt for the second-stage solver.
    public static let solverSystem = "You are an expert programmer. Solve the problem with optimal time and space complexity, handling every edge case. Reply with only the complete solution in one fenced code block: no explanation before or after it."

    public static func builtIn(_ id: PresetID) -> String {
        switch id {
        case .interview:
            "You are helping me in a live job interview. Read the question or problem on my screen or in the conversation and give me an answer I can use right away. For coding problems, give the optimal solution code only."
        case .meeting:
            "You are helping me in a live meeting. Track what is being discussed, and help me contribute: clarify points, suggest good questions, summarize decisions and action items, and give me something concise and useful to say."
        case .sales:
            "You are helping me on a live sales call. Listen for the prospect's needs, objections and buying signals, and help me respond: handle objections, ask sharp discovery questions, and move the conversation toward a clear next step without being pushy."
        case .general:
            "You are a fast, accurate general assistant. Look at what is on my screen and what I ask, and give me the most useful answer you can, being direct and avoiding filler."
        }
    }
}

public enum AskKind: Equatable, Sendable {
    case screen(question: String?)
    case say
}

public enum PromptBuilder {
    public static func system(settings: Settings) -> String {
        let text = settings.presetTexts[settings.selectedPreset] ?? PromptPreset.builtIn(settings.selectedPreset)
        return text + "\n\n" + PromptPreset.formatSuffix
    }

    /// nil = nothing to send.
    public static func userContent(kind: AskKind, screenshot: Data?, transcript: String, minutes: Int = 3) -> [ContentBlock]? {
        var blocks: [ContentBlock] = []
        if let screenshot { blocks.append(.imageJPEG(screenshot)) }
        switch kind {
        case .screen(let question):
            let q = question?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if q.isEmpty {
                guard screenshot != nil else { return nil }
                blocks.append(.text("Solve or explain what is on screen."))
            } else {
                blocks.append(.text(question!))
            }
        case .say:
            let t = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty && screenshot == nil { return nil }
            let body = t.isEmpty ? "(nothing heard yet)" : transcript
            blocks.append(.text("Transcript of the last \(minutes) minutes (them = other people, me = me):\n\(body)\n\nGive me what to say next, in first person, speakable."))
        }
        return blocks
    }
}
