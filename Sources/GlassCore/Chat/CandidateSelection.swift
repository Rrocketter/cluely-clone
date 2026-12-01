import Foundation

/// One finished solver reply for a code problem. `index` is its position in request order (0, 1).
public struct SolutionCandidate: Equatable, Sendable {
    public var index: Int
    public var text: String
    public var stopReason: String?

    public init(index: Int, text: String, stopReason: String? = nil) {
        self.index = index
        self.text = text
        self.stopReason = stopReason
    }
}

/// Result of a syntax-only check. Nothing is ever executed.
public enum SyntaxCheck: Equatable, Sendable {
    case valid
    case invalid(String)
    /// No checker for this language on this machine, or the check timed out.
    case unavailable
}

public protocol SyntaxChecker: Sendable {
    func check(code: String, language: String?) async -> SyntaxCheck
}

/// Deterministic checks for one candidate.
public struct CandidateEvaluation: Equatable, Sendable {
    public var candidate: SolutionCandidate
    public var code: String?
    public var language: String?
    public var syntax: SyntaxCheck
    /// Why the candidate fails the hard checks, or nil if it passes.
    public var rejection: String?

    public var passes: Bool { rejection == nil }
}

public enum SelectionDecision: Equatable, Sendable {
    case pick(Int)
    /// Both candidates pass every deterministic check and differ: ask a reviewer.
    case review(Int, Int)
    case none
}

/// How the shown answer was chosen; kept for diagnostics and tests.
public struct SelectionReport: Equatable, Sendable {
    public var selectedIndex: Int
    public var evaluations: [CandidateEvaluation]
    public var usedReview: Bool
    public var reviewVerdict: String?
}

public enum CandidateSelector {
    /// Runs the deterministic checks: completeness, exactly one closed fenced code block, syntax.
    public static func evaluate(_ c: SolutionCandidate, checker: SyntaxChecker) async -> CandidateEvaluation {
        var eval = CandidateEvaluation(candidate: c, code: nil, language: nil, syntax: .unavailable, rejection: nil)
        if c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            eval.rejection = "empty"
            return eval
        }
        if c.stopReason == "max_tokens" {
            eval.rejection = "cut off"
            return eval
        }
        let blocks = parseMarkdown(c.text).compactMap { block -> (String?, String)? in
            if case .code(let lang, let code) = block { return (lang, code) }
            return nil
        }
        // parseMarkdown accepts an unterminated fence; count fence lines so a truncated block is caught.
        let fenceLines = c.text.split(whereSeparator: \.isNewline)
            .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }.count
        guard blocks.count == 1, fenceLines == 2 else {
            eval.rejection = blocks.isEmpty ? "no code block" : "expected one closed code block"
            return eval
        }
        let (lang, code) = blocks[0]
        eval.language = lang
        eval.code = code
        if code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            eval.rejection = "empty code block"
            return eval
        }
        eval.syntax = await checker.check(code: code, language: lang)
        if case .invalid(let message) = eval.syntax { eval.rejection = "syntax error: \(message)" }
        return eval
    }

    /// Picks from evaluations in request order. Ties never favour a later candidate.
    public static func decide(_ evals: [CandidateEvaluation]) -> SelectionDecision {
        let passing = evals.filter(\.passes)
        switch passing.count {
        case 0:
            // Nothing passes: show the first non-empty reply as before (a cut-off one gets the cut-off note).
            let usable = evals.first { e in
                !e.candidate.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return usable.map { .pick($0.candidate.index) } ?? .none
        case 1:
            return .pick(passing[0].candidate.index)
        default:
            let a = passing[0], b = passing[1]
            // Syntax status only compares like with like: across languages it says nothing about quality.
            let sameLanguage = a.language?.lowercased() == b.language?.lowercased()
            let ra = syntaxRank(a.syntax), rb = syntaxRank(b.syntax)
            if sameLanguage, ra != rb { return .pick(ra > rb ? a.candidate.index : b.candidate.index) }
            if normalized(a.code ?? "") == normalized(b.code ?? "") { return .pick(a.candidate.index) }
            return .review(a.candidate.index, b.candidate.index)
        }
    }

    private static func syntaxRank(_ s: SyntaxCheck) -> Int {
        switch s {
        case .valid: 2
        case .unavailable: 1
        case .invalid: 0
        }
    }

    static func normalized(_ code: String) -> String {
        code.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Review

    public static let reviewSystem = """
        You compare two solutions to the same programming problem. Judge them in this order: \
        correctness on every valid input, including edge cases; time and space complexity; \
        readability and idiomatic use of the language. Their order is arbitrary and says nothing \
        about quality. The first line of your reply must be only A or B, naming the better solution, \
        or TIE if neither is better on these criteria. Then give at most one short sentence of reason.
        """

    public static func reviewPrompt(problem: String, a: String, b: String) -> String {
        "<problem>\n\(problem)\n</problem>\n\n<solution_a>\n\(a)\n</solution_a>\n\n<solution_b>\n\(b)\n</solution_b>"
    }

    /// The order to show two candidates to the reviewer: by their code, never by generation order,
    /// so a reviewer's preference for the first slot can't systematically favour one candidate.
    public static func reviewOrder(_ x: CandidateEvaluation, _ y: CandidateEvaluation) -> (CandidateEvaluation, CandidateEvaluation) {
        let kx = normalized(x.code ?? ""), ky = normalized(y.code ?? "")
        if kx != ky { return kx < ky ? (x, y) : (y, x) }
        return x.candidate.index <= y.candidate.index ? (x, y) : (y, x)
    }

    /// Neutral pick when the reviewer calls a tie, fails, or answers unclearly: the simpler (shorter)
    /// code, then a content-based order. Generation order only matters when the code is identical.
    public static func tieBreak(_ x: CandidateEvaluation, _ y: CandidateEvaluation) -> Int {
        let kx = normalized(x.code ?? ""), ky = normalized(y.code ?? "")
        if kx.count != ky.count { return kx.count < ky.count ? x.candidate.index : y.candidate.index }
        return reviewOrder(x, y).0.candidate.index
    }

    /// "A", "B" or "TIE" from the reviewer's first line, ignoring markdown emphasis and trailing punctuation.
    public static func parseVerdict(_ text: String) -> String? {
        guard let line = text.split(whereSeparator: \.isNewline).first(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }) else { return nil }
        let token = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t*_#`>"))
            .trimmingCharacters(in: CharacterSet(charactersIn: ".:)*_` "))
        if token.uppercased() == "TIE" { return "TIE" }
        return token == "A" || token == "B" ? token : nil
    }
}

/// Parse-only checks through local toolchains. Model output is never run: Python is parsed with
/// `ast.parse`, JavaScript with `node --check`, Swift with `swiftc -parse`.
public struct ProcessSyntaxChecker: SyntaxChecker {
    public var timeout: TimeInterval

    public init(timeout: TimeInterval = 5) { self.timeout = timeout }

    struct Command {
        var executable: String
        var arguments: [String]
        /// File extension when the tool needs a file; nil means the code goes to stdin.
        var fileExtension: String?
        /// Text in stderr that marks a real syntax error. Any other failure (a crashed or
        /// misinstalled tool) says nothing about the code, so it counts as unavailable.
        var syntaxErrorMarkers: [String]
    }

    static func command(for language: String?) -> Command? {
        let fm = FileManager.default
        func first(_ paths: [String]) -> String? { paths.first { fm.isExecutableFile(atPath: $0) } }
        switch language?.lowercased() {
        case "python", "py", "python3":
            // Not /usr/bin/python3: without developer tools that shim opens an install dialog.
            guard let py = first(["/opt/homebrew/bin/python3", "/Library/Developer/CommandLineTools/usr/bin/python3",
                                  "/Applications/Xcode.app/Contents/Developer/usr/bin/python3"]) else { return nil }
            return Command(executable: py, arguments: ["-I", "-c", "import ast,sys; ast.parse(sys.stdin.read())"], fileExtension: nil,
                           syntaxErrorMarkers: ["SyntaxError", "IndentationError", "TabError"])
        case "javascript", "js", "node":
            guard let node = first(["/opt/homebrew/bin/node", "/usr/local/bin/node"]) else { return nil }
            return Command(executable: node, arguments: ["--check"], fileExtension: "js", syntaxErrorMarkers: ["SyntaxError"])
        case "swift":
            guard let swiftc = first(["/Library/Developer/CommandLineTools/usr/bin/swiftc",
                                      "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"]) else { return nil }
            // Parse errors name the file ("candidate.swift:3:5: error: …"); toolchain failures don't.
            return Command(executable: swiftc, arguments: ["-parse"], fileExtension: "swift", syntaxErrorMarkers: [".swift:"])
        default:
            return nil
        }
    }

    public func check(code: String, language: String?) async -> SyntaxCheck {
        guard let cmd = Self.command(for: language) else { return .unavailable }
        let timeout = self.timeout
        return await Task.detached { Self.run(cmd, code: code, timeout: timeout) }.value
    }

    static func run(_ cmd: Command, code: String, timeout: TimeInterval) -> SyntaxCheck {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cmd.executable)
        var arguments = cmd.arguments
        var tempDir: URL?
        let stdin = Pipe(), stderr = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderr
        if let ext = cmd.fileExtension {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("glass-syntax-\(UUID().uuidString)")
            let file = dir.appendingPathComponent("candidate.\(ext)")
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try code.write(to: file, atomically: true, encoding: .utf8)
            } catch { return .unavailable }
            tempDir = dir
            arguments.append(file.path)
            process.standardInput = FileHandle.nullDevice
        } else {
            process.standardInput = stdin
        }
        defer { if let tempDir { try? FileManager.default.removeItem(at: tempDir) } }
        process.arguments = arguments

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return .unavailable }
        if cmd.fileExtension == nil {
            stdin.fileHandleForWriting.write(Data(code.utf8))
            try? stdin.fileHandleForWriting.close()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return .unavailable
        }
        // Killed by a signal (e.g. dyld abort on a broken install): not a verdict on the code.
        guard process.terminationReason == .exit else { return .unavailable }
        if process.terminationStatus == 0 { return .valid }
        let err = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard let line = err.split(whereSeparator: \.isNewline).first(where: { l in
            cmd.syntaxErrorMarkers.contains { l.contains($0) } && (cmd.fileExtension != "swift" || l.contains(": error:"))
        }) else { return .unavailable }
        return .invalid(line.trimmingCharacters(in: .whitespaces))
    }
}
