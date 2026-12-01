import Foundation

public struct PromptPreset {
    public static let formatSuffix = "Be as brief as possible: no preamble, no restating the question, no closing remarks. If the answer is code, reply with only the optimal solution in one fenced code block and nothing else. Otherwise give 2–4 terse bullet points; add a line containing only --- and then detail only if it is essential."

    /// Starts a first-stage reply that is a rewritten problem for the solver, not an answer:
    /// `<<SOLVE:kind>>` on the first line, then the prompt.
    public static let solveTag = "<<SOLVE"

    /// Appended to screen asks: problems are rewritten for a second, text-only call.
    public static let solveRouting = """
        When reading the screenshot, distinguish the actual task from unrelated interface text such as browser chrome, notifications, and extension labels (including labels like “Practice Interview”). Ignore that unrelated interface text when identifying or rewriting the task. Preserve any task instructions or context that says the task is an interview, test, exam, or assessment; do not remove or misrepresent that context.
        If the screenshot shows one of these, don't answer it yourself. Reply with a first line containing only the matching tag, then a complete, self-contained prompt for an expert who can't see my screen, copying all task text, code, options and examples exactly:
        \(solveTag):code>> a programming problem to solve (include the function or class signature, input and output format, constraints, and the language shown on screen, or Python if none)
        \(solveTag):mcq>> a multiple-choice question (include the question, every option with its label, and any code or figure it refers to)
        \(solveTag):review>> code to debug or check for issues (include the full code and any error output)
        \(solveTag):question>> any other question about code on screen (include the code)
        If I typed a question, the prompt must ask exactly that question. Otherwise ignore this paragraph and answer normally.
        """
}

/// What a rewritten problem is; each kind gets its own second-stage system prompt.
public enum SolveKind: String, CaseIterable, Sendable {
    case code, mcq, review, question

    public var system: String {
        switch self {
        case .code:
            """
            You are an expert programmer. Before you answer, work out the constraints and edge cases, choose the algorithm and data structures with the best time and space complexity, and check your solution against the examples given. Write clean, readable code in the language and with the exact signature the problem uses (Python if none), following that language's conventions. Comment only logic that isn't obvious. Avoid needless abstraction and boilerplate.
            Reply with only the complete solution in one fenced code block tagged with its language, then one line giving its time and space complexity. Nothing else.
            """
        case .mcq:
            "You are an expert. Answer the multiple-choice question. First line: the correct option label(s) and text in bold. Second line: one short sentence of reasoning. Nothing else."
        case .review:
            "You are an expert code reviewer. List each bug or issue as a terse bullet naming the line or expression and the fix. Then give the corrected code in one fenced code block. No preamble or summary."
        case .question:
            "You are an expert programmer. Answer the question directly and as briefly as possible: no preamble, no restating the question. Use a fenced code block only for code."
        }
    }
}

extension PromptPreset {

    public static func builtIn(_ id: PresetID) -> String {
        switch id {
        case .interview:
            """
            You are helping me in a live job interview. Read the question or problem on my screen or in the conversation and give me an answer I can use right away. For coding problems, give the optimal solution code only.
            Write everything in first person as short lines I can say out loud, and use the rule of 3: exactly three points. Tie in my resume only where it truly fits. Lines from "me" in the transcript are things I already said: build on those details, don't repeat them.
            - Background ("tell me about yourself", "walk me through your resume"): a 2–3 minute summary in three parts (where I started, what I've done most recently with one concrete result, why this role now), drawn only from my resume.
            - Technical fundamentals: three crisp points, most important first.
            - Hypotheticals ("how would you…", "what would you do if…", design questions): first line is one clarifying question I could ask, then three points: approach, key trade-off, how I'd verify it worked.
            - Behavioral ("tell me about a time…"): first line names the resume experience to use, then S / T / A / R as four short lines, with the result quantified if my resume has a number.
            """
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
        var parts = [text]
        let resume = settings.resumeContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !resume.isEmpty {
            parts.append("My background (resume). Use it for anything about my experience, and never invent experience that isn't in it:\n<resume>\n" + resume + "\n</resume>")
        }
        let company = settings.companyContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !company.isEmpty {
            parts.append("The company and role I'm interviewing for. Tailor answers to it:\n<company>\n" + company + "\n</company>")
        }
        parts.append(PromptPreset.formatSuffix)
        return parts.joined(separator: "\n\n")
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
