import Foundation

/// Functions, closures and switch cases of a `SwiftSource` (AgentCoverageSourceTests' tokenizer),
/// for the source tests of block agentready (AgentUnsureStepsTests, AgentReadyRulesTests). All of
/// it reads the code tokens only: a word in a string or a comment is no code.
extension SwiftSource {
    /// A declared function with a body: its name, the index of its `func` token and its body's
    /// tokens between the braces.
    struct Function {
        let name: String
        let line: Int
        let funcIndex: Int
        let open: Int
        let close: Int
    }

    /// The index of the brace that closes the one at `open`.
    func matching(_ open: Int) -> Int? {
        var depth = 0
        var k = open
        while k < tokens.count {
            let t = tokens[k]
            if t.isCode, t.text == "{" { depth += 1 }
            if t.isCode, t.text == "}" { depth -= 1; if depth == 0 { return k } }
            k += 1
        }
        return nil
    }

    /// Every `func` with a body (protocol requirements without one are left out), `init` too.
    var functions: [Function] {
        var found: [Function] = []
        for (k, t) in tokens.enumerated() where t.isCode && (t.text == "func" || t.text == "init") {
            if t.text == "init", k > 0, tokens[k - 1].text == "." { continue }
            let name = t.text == "init" ? "init" : (k + 1 < tokens.count ? tokens[k + 1].text : "")
            // The body's brace: the first `{` at paren depth 0 before a `}` or another declaration.
            var j = k + 1, parens = 0
            var open: Int?
            while j < tokens.count {
                let x = tokens[j]
                guard x.isCode else { j += 1; continue }
                if x.text == "(" || x.text == "[" { parens += 1 }
                if x.text == ")" || x.text == "]" { parens = max(0, parens - 1) }
                if parens == 0, x.text == "{" { open = j; break }
                // A requirement without a body ends at the next declaration or the type's end.
                if parens == 0, ["}", "func", "var", "case", "init", "subscript", "static"].contains(x.text) { break }
                j += 1
            }
            guard let open, let close = matching(open) else { continue }
            found.append(Function(name: name, line: t.line, funcIndex: k, open: open, close: close))
        }
        return found
    }

    /// The function `name` whose first parameter is called `parameter` (its label or its name).
    func function(_ name: String, firstParameter parameter: String? = nil) -> Function? {
        functions.first { f in
            guard f.name == name else { return false }
            guard let parameter else { return true }
            let head = tokens[f.funcIndex..<f.open].filter(\.isCode).map(\.text)
            guard let paren = head.firstIndex(of: "(") else { return false }
            return head[(paren + 1)...].prefix(3).contains(parameter)
        }
    }

    /// The code tokens of a function's body.
    func body(_ f: Function) -> [Token] { Array(tokens[(f.open + 1)..<f.close]) }

    /// The function a token is in (the innermost).
    func enclosingFunction(of index: Int) -> Function? {
        functions.filter { $0.open < index && index < $0.close }.min { ($0.close - $0.open) < ($1.close - $1.open) }
    }

    /// The cases of the first `switch <parameter>` in the function: each case's labels (the names
    /// after `.`, and `default`) and its tokens up to the next case of the same switch.
    func switchCases(inFunction name: String, firstParameter parameter: String) -> [(labels: [String], body: [Token])]? {
        guard let f = function(name, firstParameter: parameter) else { return nil }
        var k = f.open + 1
        while k < f.close, !(tokens[k].isCode && tokens[k].text == "switch" && tokens[k + 1].text == parameter) { k += 1 }
        guard k < f.close else { return nil }
        while k < f.close, tokens[k].text != "{" { k += 1 }
        guard let end = matching(k) else { return nil }
        var cases: [(labels: [String], body: [Token])] = []
        var depth = 0, j = k + 1
        var labels: [String]?
        var body: [Token] = []
        func flush() { if let labels { cases.append((labels, body)) }; body = [] }
        while j < end {
            let t = tokens[j]
            if t.isCode, t.text == "{" { depth += 1 }
            if t.isCode, t.text == "}" { depth -= 1 }
            if depth == 0, t.isCode, t.text == "case" || t.text == "default" {
                flush()
                var names: [String] = t.text == "default" ? ["default"] : []
                var parens = 0
                j += 1
                while j < end {
                    let x = tokens[j]
                    if x.text == "(" { parens += 1 }
                    if x.text == ")" { parens -= 1 }
                    if parens == 0, x.text == ":" { break }
                    if parens == 0, x.text == ".", j + 1 < end { names.append(tokens[j + 1].text) }
                    j += 1
                }
                labels = names
                j += 1
                continue
            }
            body.append(t)
            j += 1
        }
        flush()
        return cases
    }
}
