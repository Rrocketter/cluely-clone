import Foundation

public enum TokenKind: Sendable { case keyword, string, comment, number, plain }

private struct Syntax {
    var keywords: Set<String>
    var slashComments: Bool
    var hashComments: Bool
    var singleQuotes = true
}

private func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

private func syntax(for language: String?) -> Syntax {
    switch language?.lowercased() {
    case "swift":
        return Syntax(keywords: words("let var func class struct enum protocol extension import return if else guard switch case default for while in do try catch throw throws async await actor init self super nil true false static private public internal final override where as is"), slashComments: true, hashComments: false, singleQuotes: false)
    case "py", "python":
        return Syntax(keywords: words("def class import from return if elif else for while in not and or is None True False try except finally raise with as lambda pass break continue yield global async await"), slashComments: false, hashComments: true)
    case "js", "javascript", "ts", "typescript":
        return Syntax(keywords: words("function const let var return if else for while do switch case default break continue class extends new this import export from async await try catch finally throw typeof instanceof null undefined true false interface type enum"), slashComments: true, hashComments: false)
    case "java":
        return Syntax(keywords: words("public private protected class interface enum extends implements static final void int long double float boolean char byte short return if else for while do switch case default break continue new this super import package try catch finally throw throws null true false"), slashComments: true, hashComments: false)
    case "c", "cpp", "c++":
        return Syntax(keywords: words("int long double float char short unsigned signed void const static struct union enum typedef return if else for while do switch case default break continue sizeof class public private protected namespace template typename new delete this nullptr true false auto using include"), slashComments: true, hashComments: false)
    case "go", "golang":
        return Syntax(keywords: words("func package import var const type struct interface map chan return if else for range switch case default break continue go defer select fallthrough nil true false"), slashComments: true, hashComments: false)
    default:
        // Unknown/nil language: no keywords; strings, numbers, and BOTH `//` and `#`
        // line comments (plus `/* */`) are marked. `'` is not a delimiter (prose apostrophes).
        return Syntax(keywords: [], slashComments: true, hashComments: true, singleQuotes: false)
    }
}

private func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }

/// Returns sorted, non-overlapping ranges of non-plain tokens.
public func highlight(_ code: String, language: String?) -> [(range: Range<String.Index>, kind: TokenKind)] {
    let syn = syntax(for: language)
    var out: [(range: Range<String.Index>, kind: TokenKind)] = []
    var i = code.startIndex

    while i < code.endIndex {
        let c = code[i]
        let rest = code[i...]

        if syn.slashComments && rest.hasPrefix("//") || syn.hashComments && c == "#" {
            let end = code[i...].firstIndex(where: \.isNewline) ?? code.endIndex
            out.append((i..<end, .comment))
            i = end
        } else if syn.slashComments && rest.hasPrefix("/*") {
            let body = code.index(i, offsetBy: 2)
            let end = code[body...].range(of: "*/")?.upperBound ?? code.endIndex
            out.append((i..<end, .comment))
            i = end
        } else if c == "\"" || (c == "'" && syn.singleQuotes) {
            var j = code.index(after: i)
            // Character.isNewline also covers "\r\n" (a single Character).
            while j < code.endIndex, code[j] != c, !code[j].isNewline {
                if code[j] == "\\", code.index(after: j) < code.endIndex, !code[code.index(after: j)].isNewline {
                    j = code.index(after: j)
                }
                j = code.index(after: j)
            }
            if j < code.endIndex, code[j] == c { j = code.index(after: j) }
            out.append((i..<j, .string))
            i = j
        } else if isWordChar(c) {
            var j = i
            while j < code.endIndex, isWordChar(code[j]) { j = code.index(after: j) }
            if c.isASCII && c.isNumber {
                // Allow a decimal fraction like 3.14.
                if j < code.endIndex, code[j] == ".",
                   case let n = code.index(after: j), n < code.endIndex, code[n].isASCII, code[n].isNumber {
                    j = n
                    while j < code.endIndex, isWordChar(code[j]) { j = code.index(after: j) }
                }
                out.append((i..<j, .number))
            } else if syn.keywords.contains(String(code[i..<j])) {
                out.append((i..<j, .keyword))
            }
            i = j
        } else {
            i = code.index(after: i)
        }
    }
    return out
}
