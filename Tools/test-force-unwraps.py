#!/usr/bin/env python3
"""Force unwraps in the tests: counted by a Swift tokenizer, held to a ratchet that only shrinks.

    Tools/test-force-unwraps.py                 # the check (Tools/test-scripts.sh, Tools/check.sh)
    Tools/test-force-unwraps.py --list [file…]  # every one counted, file:line:column and kind
    Tools/test-force-unwraps.py --write         # the ratchet file from what is counted now

A force unwrap of a value from the code under test crashes the whole test process when it is
nil, and every other result goes with it (QuitCleanupTests, 2026-11-26). Tests use
`try #require(…)` instead, and `try` for `try!`.

What is counted: `try!`, `as!`, and a postfix `!`, a `!` right after an identifier, `)` or `]`
with no space before it, that is not `!=` or `!==`. Not counted: anything inside a string
literal ("…", multi-line \"\"\"…\"\"\", raw #"…"# with any number of #), a comment (// and
nested /* */), `!=`, `!==` and a prefix `!x`. An interpolation in a string, `\\(…)`, is code
and is read as code. A `!` on a literal or fixed value is not counted either (the whitelist):
  - `URL(string: "…")!` and `URL(fileURLWithPath: "…")!`, whatever the string holds;
  - `"…".data(using: .utf8)!`;
  - `Data(base64Encoded: "…")!`, `UTType(filenameExtension: "…")!`, `UUID(uuidString: "…")!`;
  - `.allCases.firstIndex(of: .x)!`, `.allCases.first!`, `.allCases.last!`.

The ratchet, Tools/test-force-unwraps.txt: one line `<count> <path>` per file that has any.
The check fails, naming file and line of every one in the file, when a file has more than its
line allows (or has no line), and asks for the line to be lowered when it has fewer, so the
number can only go down. When git has the file at HEAD, a line raised above HEAD's (or a file
added) fails as well.

Options for its own tests: --root <dir> (the folder whose paths the ratchet names, default the
repo), --ratchet <file>, --dirs <dir,…> (default Packages/SparkKit/Tests/SparkKitTests,UITests).
"""
import os
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_DIRS = ["Packages/SparkKit/Tests/SparkKitTests", "UITests"]
IDENT_START = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_$")
IDENT = IDENT_START | set("0123456789")


class Token:
    __slots__ = ("kind", "text", "line", "col")

    def __init__(self, kind, text, line, col):
        self.kind, self.text, self.line, self.col = kind, text, line, col

    def __repr__(self):
        return f"{self.kind}:{self.text}@{self.line}"


def tokenize(src):
    """Tokens of Swift source: 'id', 'str' (a whole literal, its interpolations tokenized into
    the same list between 'interp(' and ')'), 'num', 'op' (one character), with line and column.
    Comments and whitespace give no token, but whitespace is remembered: an 'op' token '!' gets
    kind 'bang' when nothing separates it from the token before."""
    out = []
    i, n, line, col = 0, len(src), 1, 1

    def advance(k):
        nonlocal i, line, col
        for _ in range(k):
            if i < n and src[i] == "\n":
                line += 1
                col = 1
            else:
                col += 1
            i += 1

    def lex(stop_at_paren):
        """Tokens until the end, or, inside an interpolation, until its closing parenthesis."""
        depth = 0
        prev_space = True
        while i < n:
            c = src[i]
            if c in " \t\r\n":
                advance(1)
                prev_space = True
                continue
            if src.startswith("//", i):
                while i < n and src[i] != "\n":
                    advance(1)
                prev_space = True
                continue
            if src.startswith("/*", i):
                nest = 0
                while i < n:
                    if src.startswith("/*", i):
                        nest += 1
                        advance(2)
                    elif src.startswith("*/", i):
                        nest -= 1
                        advance(2)
                        if nest == 0:
                            break
                    else:
                        advance(1)
                prev_space = True
                continue
            if c == "#" or c == '"':
                j = i
                while j < n and src[j] == "#":
                    j += 1
                if j < n and src[j] == '"':
                    string(j - i)
                    prev_space = False
                    continue
            if c == "/" or (c == "#" and src.startswith("#/", i)):
                hashes = 0
                while i + hashes < n and src[i + hashes] == "#":
                    hashes += 1
                after = src[i + hashes + 1] if i + hashes + 1 < n else " "
                before = out[-1] if out else None
                opens = before is None or (before.kind == "op" and before.text in "(,:=[{!&|?;") or \
                    (before.kind == "id" and before.text in ("return", "of", "in", "case"))
                if src[i + hashes] == "/" and opens and after not in " \t\n/*":
                    end = regex_end(i + hashes + 1, hashes)
                    if end > 0:
                        out.append(Token("str", "", line, col))
                        advance(end - i)
                        prev_space = False
                        continue
            if c in IDENT_START:
                start_line, start_col, j = line, col, i
                while j < n and src[j] in IDENT:
                    j += 1
                out.append(Token("id", src[i:j], start_line, start_col))
                advance(j - i)
                prev_space = False
                continue
            if c == "`":
                j = src.find("`", i + 1)
                j = n if j < 0 else j + 1
                out.append(Token("id", src[i + 1:j - 1], line, col))
                advance(j - i)
                prev_space = False
                continue
            if c.isdigit():
                start_line, start_col, j = line, col, i
                while j < n and (src[j].isalnum() or src[j] in "._"):
                    j += 1
                out.append(Token("num", src[i:j], start_line, start_col))
                advance(j - i)
                prev_space = False
                continue
            if stop_at_paren:
                if c == "(":
                    depth += 1
                elif c == ")":
                    if depth == 0:
                        advance(1)
                        return
                    depth -= 1
            kind = "bang" if c == "!" and not prev_space else "op"
            out.append(Token(kind, c, line, col))
            advance(1)
            prev_space = False

    def regex_end(j, hashes):
        """The index after a regex literal's closing / (and its #), or -1: none on this line."""
        in_class = False
        while j < n and src[j] != "\n":
            ch = src[j]
            if ch == "\\":
                j += 2
                continue
            if ch == "[":
                in_class = True
            elif ch == "]":
                in_class = False
            elif ch == "/" and not in_class and src.startswith("#" * hashes, j + 1):
                return j + 1 + hashes
            j += 1
        return -1

    def string(hashes):
        """A string literal at i (after `hashes` #): skipped, its interpolations lexed as code."""
        start_line, start_col = line, col
        advance(hashes)
        multi = src.startswith('"""', i)
        quote = '"""' if multi else '"'
        advance(len(quote))
        close = quote + "#" * hashes
        escape = "\\" + "#" * hashes
        out.append(Token("str", "", start_line, start_col))
        while i < n:
            if src.startswith(close, i):
                advance(len(close))
                return
            if src.startswith(escape, i):
                advance(len(escape))
                if i < n and src[i] == "(":
                    advance(1)
                    out.append(Token("interp(", "", line, col))
                    lex(True)
                    out.append(Token("op", ")", line, col))
                else:
                    advance(1)
                continue
            if not multi and src[i] == "\n":
                return   # an unterminated literal ends at the line
            advance(1)

    lex(False)
    return out


WHITELIST_CALLS = {
    ("URL", "string"), ("URL", "fileURLWithPath"), ("Data", "base64Encoded"),
    ("UTType", "filenameExtension"), ("UUID", "uuidString"),
}


def matching_open(tokens, close):
    depth = 0
    for k in range(close, -1, -1):
        t = tokens[k]
        if t.kind == "op" and t.text == ")":
            depth += 1
        elif (t.kind == "op" and t.text == "(") or t.kind == "interp(":
            depth -= 1
            if depth == 0:
                return k
    return -1


def literal_ends_at(tokens, k):
    """A string literal ends at token k: the literal itself, or the ')' of its last interpolation."""
    if k < 0:
        return False
    if tokens[k].kind == "str":
        return True
    if tokens[k].kind == "op" and tokens[k].text == ")":
        m = matching_open(tokens, k)
        return m > 0 and tokens[m].kind == "interp(" and literal_ends_at(tokens, m - 1)
    return False


def literal_args(tokens, open_, close):
    """The call's arguments are one `label: "literal"` (interpolations inside the literal allowed)."""
    inner = tokens[open_ + 1:close]
    if len(inner) < 3 or inner[0].kind != "id" or inner[1].text != ":" or inner[2].kind != "str":
        return None
    k = 3
    while k < len(inner) and inner[k].kind == "interp(":   # skip the literal's interpolations
        depth, k = 1, k + 1
        while k < len(inner) and depth:
            if inner[k].kind == "interp(" or (inner[k].kind == "op" and inner[k].text == "("):
                depth += 1
            elif inner[k].kind == "op" and inner[k].text == ")":
                depth -= 1
            k += 1
    return inner[0].text if k == len(inner) else None


def whitelisted(tokens, bang):
    prev = tokens[bang - 1]
    if prev.kind == "op" and prev.text == ")":
        open_ = matching_open(tokens, bang - 1)
        if open_ <= 0:
            return False
        callee = tokens[open_ - 1]
        label = literal_args(tokens, open_, bang - 1)
        if callee.kind == "id" and label and (callee.text, label) in WHITELIST_CALLS:
            return True
        # "…".data(using: .utf8)!
        if callee.kind == "id" and callee.text == "data" and open_ >= 3 and tokens[open_ - 2].text == "." \
                and [t.text for t in tokens[open_ + 1:bang - 1]] == ["using", ":", ".", "utf8"]:
            return literal_ends_at(tokens, open_ - 3)
        # X.allCases.firstIndex(of: .y)!
        if callee.kind == "id" and callee.text == "firstIndex" and open_ >= 3 and tokens[open_ - 3].text == "allCases":
            inner = [t.text for t in tokens[open_ + 1:bang - 1]]
            return len(inner) == 4 and inner[:3] == ["of", ":", "."]
        return False
    # .allCases.first! / .last!
    if prev.kind == "id" and prev.text in ("first", "last") and bang >= 3 and tokens[bang - 3].text == "allCases":
        return True
    return False


def unwraps(src):
    """(line, column, kind) of every force unwrap that counts."""
    tokens = tokenize(src)
    found = []
    for k, t in enumerate(tokens):
        if t.kind != "bang" or k == 0:
            continue
        nxt = tokens[k + 1] if k + 1 < len(tokens) else None
        if nxt is not None and nxt.kind == "op" and nxt.text == "=" and nxt.line == t.line and nxt.col == t.col + 1:
            continue   # != and !==
        prev = tokens[k - 1]
        if prev.kind == "id" and prev.text == "try":
            found.append((t.line, t.col, "try!"))
        elif prev.kind == "id" and prev.text == "as":
            found.append((t.line, t.col, "as!"))
        elif prev.kind == "id" or (prev.kind == "op" and prev.text in ")]"):
            if not whitelisted(tokens, k):
                found.append((t.line, t.col, "!"))
    return found


def swift_files(root, dirs):
    files = []
    for d in dirs:
        base = os.path.join(root, d)
        for folder, _, names in os.walk(base):
            for name in names:
                if name.endswith(".swift"):
                    files.append(os.path.relpath(os.path.join(folder, name), root))
    return sorted(files)


def counts(root, dirs):
    result = {}
    for rel in swift_files(root, dirs):
        with open(os.path.join(root, rel), encoding="utf-8") as f:
            found = unwraps(f.read())
        if found:
            result[rel] = found
    return result


def read_ratchet(text):
    allowed = {}
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        number, _, rel = line.partition(" ")
        allowed[rel.strip()] = int(number)
    return allowed


def head_ratchet(root, ratchet):
    """The ratchet file as git has it at HEAD, or None (no git, not tracked, another root).

    Only root's own repository counts: a root inside another repository's tree (the script
    tests' throwaway repo under build/ before its `git init`) would otherwise read the outer
    repository's ratchet at the same relative path, and every file the outer one does not name
    would be "raised above HEAD's" (2026-11-26, the first check on main after aa643ed)."""
    try:
        top = subprocess.run(["git", "-C", root, "rev-parse", "--show-toplevel"], capture_output=True, text=True)
        if top.returncode != 0 or os.path.realpath(top.stdout.strip()) != os.path.realpath(root):
            return None
        rel = os.path.relpath(ratchet, root)
        out = subprocess.run(["git", "-C", root, "show", f"HEAD:{rel}"], capture_output=True, text=True)
        return read_ratchet(out.stdout) if out.returncode == 0 else None
    except OSError:
        return None


def main(argv):
    root, ratchet, dirs, mode, files = REPO, None, DEFAULT_DIRS, "check", []
    k = 0
    while k < len(argv):
        a = argv[k]
        if a == "--root":
            root = os.path.abspath(argv[k + 1]); k += 2; continue
        if a == "--ratchet":
            ratchet = os.path.abspath(argv[k + 1]); k += 2; continue
        if a == "--dirs":
            dirs = argv[k + 1].split(","); k += 2; continue
        if a in ("--list", "--write"):
            mode = a[2:]; k += 1; continue
        if a in ("-h", "--help"):
            print(__doc__); return 0
        if a.startswith("--"):
            print(f"test-force-unwraps: unknown option {a}", file=sys.stderr); return 64
        files.append(a); k += 1
    ratchet = ratchet or os.path.join(root, "Tools", "test-force-unwraps.txt")

    if mode == "list":
        targets = files or [os.path.join(root, f) for f in swift_files(root, dirs)]
        for path in targets:
            with open(path, encoding="utf-8") as f:
                for line, col, kind in unwraps(f.read()):
                    print(f"{os.path.relpath(path, root) if not files else path}:{line}:{col}: {kind}")
        return 0

    now = counts(root, dirs)
    if mode == "write":
        with open(ratchet, "w", encoding="utf-8") as f:
            f.write("# Force unwraps left in the tests, per file (Tools/test-force-unwraps.py). Only ever lowered.\n")
            for rel in sorted(now):
                f.write(f"{len(now[rel])} {rel}\n")
        print(f"test-force-unwraps: wrote {ratchet}: {sum(len(v) for v in now.values())} in {len(now)} files")
        return 0

    try:
        with open(ratchet, encoding="utf-8") as f:
            allowed = read_ratchet(f.read())
    except FileNotFoundError:
        allowed = {}
    problems = []
    for rel in sorted(set(now) | set(allowed)):
        have, may = len(now.get(rel, [])), allowed.get(rel, 0)
        if have > may:
            where = ", ".join(f"{line}" for line, _, _ in now[rel])
            problems.append(f"{rel}: {have} force unwraps, {may} allowed (Tools/test-force-unwraps.txt). "
                            f"Use try #require(…) (and try for try!). Lines: {where}")
            for line, col, kind in now[rel]:
                problems.append(f"  {rel}:{line}:{col}: {kind}")
        elif have < may:
            problems.append(f"{rel}: {have} force unwraps, the ratchet still allows {may}: lower its line to {have}"
                            + (" (or remove it)" if have == 0 else "") + " in Tools/test-force-unwraps.txt.")
    head = head_ratchet(root, ratchet)
    if head is not None:
        for rel, may in sorted(allowed.items()):
            if may > head.get(rel, 0):
                problems.append(f"{rel}: the ratchet allows {may}, HEAD allowed {head.get(rel, 0)}: it may only go down.")
    if problems:
        print("test-force-unwraps: FAIL", file=sys.stderr)
        for p in problems:
            print(p, file=sys.stderr)
        return 1
    print(f"test-force-unwraps: {sum(len(v) for v in now.values())} left in {len(now)} files, none above the ratchet")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
