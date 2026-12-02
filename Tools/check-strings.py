#!/usr/bin/env python3
"""The string catalogs and the code agree, in both languages. Seconds; nothing is built.

    Tools/check-strings.py                    exit 0 = nothing wrong
    Tools/check-strings.py --update-pending   rewrite Tools/i18n-pending.txt (it can only shrink)
    Tools/check-strings.py --update-status    rewrite Tools/status-colours-allowed.txt (it can only shrink)
    Tools/check-strings.py --update-accent    rewrite Tools/accent-colours-allowed.txt (it can only shrink)
    Tools/check-strings.py --root DIR [--baseline FILE | --no-baseline] [--status-baseline FILE] [--accent-baseline FILE]    (the script's own tests)

The one lookup form is L("area.name", count: n, value, …) (docs/DEVELOPMENT.md, "Språk"). Checked:

 1. Every key in a catalog has Swedish and English, translated and not empty; a plural has
    "one" and "other" in both.
 2. The placeholders agree between the languages (and between plural variants) in number, order
    and type. Only %@ and %lld exist, %lld only as the first value. A key is a name
    ("area.name"): a key with a placeholder in it ("… %1$@ …" where the code would look up
    "… %@ …") is never found at run time and fails here, as does any looked-up key that is not
    in the catalog of its own target, in exactly the form the code writes it.
 3. Every L(…) call has a literal key and as many values as the text has placeholders, with
    `count:` exactly when the text has %lld.
 4. Every key in a catalog is used by the code of its target.
 5. No literal user text in the code: a string literal straight in Text(…), Button(…),
    .help(…), Label(…), .accessibilityLabel(…) and the like, in an argument such as title: or
    placeholder:, any literal with å, ä or ö or a common Swedish word (Tools/swedish-words.txt), or a literal
    shaped like a text (a capital letter, words) with a word that is neither in the system's English word list
    (/usr/share/dict/words) nor in Tools/english-words.txt ("Fetstil", "Avsluta Flimmer?"). A line that must keep one says why in a
    comment with "i18n:ok" on that line. Files not moved to the catalog yet are listed in
    Tools/i18n-pending.txt. The list can only shrink: a file that is not in the committed list
    (git HEAD) cannot be added, and a listed file without literal text must be taken out.

 6. No logic compares against a text the user sees: `.hasPrefix`, `.hasSuffix`, `.contains`,
    `==`, `!=` or a `case` against L(…), or against a literal that is a text of the catalog (or
    Swedish text). Such a condition stops holding in the other language ("the status line
    begins with Laddar upp" was never true in English). State is decided by state. Checked in
    every file, also those in Tools/i18n-pending.txt. A line that must compare (it reads the
    server's own English words) says why in a comment with "i18n:ok".
 8. A state has one colour and one symbol (the series' shared rules, "Tillstånd i fönstret"; SparkKit
    `StatusKind`, the app's Support/StatusViews.swift). No loose status colour in the code:
    `.red`, `.orange`, `.yellow`, `.green`, `Color.red`…, `NSColor.systemRed`… fail anywhere but
    in the type's own files, and so does the triangle ("exclamationmark.triangle…") or the
    error square ("xmark.square…", and the octagon it replaced) written as a literal: the triangle is a warning and the square
    an error, and both are reached through the type (StatusLabel, StatusSymbol,
    StatusKind.warningSymbol, StatusKind.errorSymbol). A line where the colour is a category or
    an identity (a person's colour, a revision colour, the playhead) says so in a comment with
    "status:ok" and the reason. Tools/status-colours-allowed.txt has the number of such lines
    per file, and it can only shrink: a count that is higher than in the committed list
    (git HEAD), or a file that is not in it, fails.

 9. Flimmer's accent is the icon's orange (2026-12-01: "no system blue anywhere"),
    and what Flimmer draws asks for it by name (SparkTheme: sparkOrange, sparkAccent,
    sparkAccentFill), because the system's accent is the USER's when they picked one of their
    own, and the system's link colour is blue under every accent. In code (comments and strings
    do not count), outside App/Sources/Support/SparkTheme.swift, these fail: system blue
    (`.blue`, `Color.blue`, `NSColor.systemBlue`, `.systemBlue`), the system's accent and what
    it derives (`Color.accentColor`, `.accentColor`, `controlAccentColor`,
    `selectedContentBackgroundColor`, `keyboardFocusIndicatorColor`,
    `alternateSelectedControlColor`, `selectedControlColor`, `selectedTextBackgroundColor`),
    `linkColor`, `.tint` used as a colour (`AnyShapeStyle(.tint…)`, `.foregroundStyle(.tint)`;
    the `.tint(…)` modifier is fine), and a link drawn in the system's blue: `.buttonStyle(.link)`
    (use `.sparkLinkButton()`) and SwiftUI's `Link(…, destination:)` (use `SparkLink`). A blue
    that is a category or an identity (a revision colour, a co-writer's colour, an act) says so
    on its line with "accent:ok" and the reason (a line already marked status:ok with its
    reason counts too). Tools/accent-colours-allowed.txt has the number of accent:ok lines per
    file and can only shrink, like rule 8's list. The controls' accent is the readable fill
    (sparkAccentFill, option B of that decision); StatusProgress, the series' status blue, is a
    state's colour reached only through StatusKind (rule 8), never a progress indicator's.

 7. The English is American, as Apple's: colour, centre, grey, cancelled, -ise/-isation where
    American has z, behaviour, favourite, licence, catalogue, whilst and the like fail in an
    English text (BRITISH below; AMERICAN_TOO are the words that only look British).

10. An English start shows no Swedish (2026-12-02): an English catalog text has no å, ä or ö
    outside a name listed in Tools/english-words.txt (Jämmer), no word of Tools/swedish-words.txt, and is not
    its Swedish text word for word unless every word is listed in Tools/same-in-both-languages.txt (names,
    units, the trade's words: shot, take, canvas, OK). EnglishStartTests reads the same lists.

It reads source text. A Swedish text outside a view call that has neither å, ä, ö nor a word in SWEDISH_WORDS is not seen.
"""
import json, os, re, subprocess, sys

TARGETS = (  # (name, catalog, source folder)
    ("app", "App/Resources/Localizable.xcstrings", "App/Sources"),
    ("SparkKit", "Packages/SparkKit/Sources/SparkKit/Resources/Localizable.xcstrings", "Packages/SparkKit/Sources/SparkKit"),
)
PENDING = "Tools/i18n-pending.txt"
# Rule 8.
STATUS_ALLOWED = "Tools/status-colours-allowed.txt"
STATUS_OWN_FILES = ("App/Sources/Support/StatusViews.swift", "Packages/SparkKit/Sources/SparkKit/Support/StatusKind.swift")
STATUS_COLOUR = re.compile(
    r"(?<![\w)\]}])\.(?:red|orange|yellow|green)\b(?!\s*:)"          # an implicit member: .red, .orange.opacity(…)
    r"|\b(?:Color|NSColor|UIColor|CGColor)\.(?:red|orange|yellow|green)\b"
    r"|(?:\bNSColor|(?<![\w)\]}]))\.system(?:Red|Orange|Yellow|Green)\b")
# Rule 9.
ACCENT_ALLOWED = "Tools/accent-colours-allowed.txt"
ACCENT_OWN_FILES = ("App/Sources/Support/SparkTheme.swift",)
ACCENT_COLOUR = re.compile(
    r"(?<![\w)\]}])\.blue\b(?!\s*:)"                                   # an implicit member: .blue, .blue.opacity(…)
    r"|\b(?:Color|NSColor|UIColor|CGColor)\.blue\b"
    r"|(?:\bNSColor|(?<![\w)\]}]))\.systemBlue\b"
    r"|\b(?:accentColor|controlAccentColor|selectedContentBackgroundColor|keyboardFocusIndicatorColor"
    r"|alternateSelectedControlColor|selectedControlColor|selectedTextBackgroundColor|linkColor)\b"
    r"|(?<![\w)\]}])\.tint\b(?!\s*\()"                                # .tint as a colour, not the .tint(…) modifier
    r"|\.buttonStyle\(\s*\.link\s*\)"
    r"|(?<![\w.])Link\((?=[^()\n]*(?:\([^()\n]*\))?[^()\n]*destination:)")
ACCENT_MARK = re.compile(r"accent:ok[ \t]+\S")
STATUS_SYMBOL = re.compile(r"exclamationmark\.triangle|xmark\.octagon|xmark\.square")
STATUS_MARK = re.compile(r"status:ok[ \t]+\S")
# A literal as the text of one of the status views is text the user sees.
STATUS_CALL = re.compile(r"(?<![\w.])(?:StatusLabel|StatusChip|StatusBanner)\(\s*[^,()]*,\s*$")
KEY = re.compile(r"^[a-z][A-Za-z0-9]*(\.[A-Za-z0-9]+)+$")
PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?([@a-zA-Z]+|.)?")
# A literal as the first argument of one of these is text the user sees.
UI_CALL = re.compile(
    r"(?:(?<![\w.])(?:Text|Button|Label|Toggle|Picker|Section|Menu|TextField|SecureField|TextEditor|Link|LabeledContent|Tab|"
    r"DisclosureGroup|GroupBox|ProgressView|Stepper|CommandMenu|Window|WindowGroup|NavigationLink|ShareLink|ColorPicker|"
    r"DatePicker|ContentUnavailableView|Gauge|ControlGroup|MenuBarExtra|Settings)"
    r"|\.(?:help|accessibilityLabel|accessibilityHint|accessibilityValue|navigationTitle|navigationSubtitle|alert|"
    r"confirmationDialog|badge|searchable|fileExporter|fileImporter|setActionName))\(\s*$")
UI_ARGUMENT = re.compile(r"(?<![\w.])(?:title|subtitle|message|placeholder|prompt|help|label|header|footer|caption|hint|detail|fallback|"
                         r"tooltip|informativeText|messageText)\s*:\s*$")
LETTERS = re.compile(r"[A-Za-zÅÄÖåäöÉé]{2}")
SWEDISH = re.compile(r"[ÅÄÖåäö]")
WORD = re.compile(r"[A-Za-zÅÄÖåäöé]+")
TOOLS = os.path.dirname(os.path.abspath(__file__))


def word_list(name):
    """The words of one of the lists beside this script (one per line, # starts a comment), in lower case."""
    with open(os.path.join(TOOLS, name), encoding="utf-8") as f:
        return {l.strip().lower() for l in f if l.strip() and not l.lstrip().startswith("#")}


# Swedish words that are not English ones: a literal with one of them is Swedish text also without å, ä or ö,
# and an English catalog text has none of them (rule 10).
SWEDISH_WORDS = word_list("swedish-words.txt")
# Rule 5: a literal shaped like a text ("Fetstil", "Avsluta Flimmer?") whose words are not all English is
# Swedish text too. English is the system's word list (an old Webster) and Tools/english-words.txt.
TEXT_SHAPE = re.compile(r"^[A-ZÅÄÖ][a-zåäöé]+(?:[ -][A-Za-zÅÄÖåäöé]+)*[…?!.:]?$")
ENGLISH_EXTRA = word_list("english-words.txt")
_DICTIONARY = []
# Rule 10: the words an English catalog text may share with its Swedish one.
SAME_IN_BOTH = word_list("same-in-both-languages.txt")
# Rule 6: a comparison against a catalog lookup.
COMPARE_LOOKUP = re.compile(
    r"\.(?:hasPrefix|hasSuffix|contains|localizedCaseInsensitiveContains|localizedStandardContains)\(\s*L\("
    r"|\.starts\(\s*with:\s*L\("
    r"|(?:==|!=|~=)\s*L\("
    r"|(?<![\w.])case\s+L\(")
# … and against a literal: the literal's index is group 1.
COMPARE_LITERAL = (
    re.compile(r'\.(?:hasPrefix|hasSuffix|contains|localizedCaseInsensitiveContains|localizedStandardContains)\(\s*"§(\d+)§"\s*\)'),
    re.compile(r'\.starts\(\s*with:\s*"§(\d+)§"\s*\)'),
    re.compile(r'(?:==|!=|~=)\s*"§(\d+)§"'),
    re.compile(r'"§(\d+)§"\s*(?:==|!=)'),
)
CASE_LINE = re.compile(r'(?<![\w.])case\s+((?:"§\d+§"\s*,\s*)*"§\d+§")\s*:')
LOWER = re.compile(r"[a-zåäöé]")

# Rule 7: British forms an English text must not have, with what American writes.
BRITISH = [(re.compile(pattern, re.IGNORECASE), american) for pattern, american in (
    (r"\bcolour\w*", "color"), (r"\bcentr(?:e|es|ed|ing)\b", "center"), (r"\bgrey\w*", "gray"),
    (r"\bcancell(?:ed|ing)\b", "canceled, canceling"),
    (r"\b\w+isations?\b", "-ization"),
    (r"\b(?:organ|recogn|real|custom|synchron|normal|initial|optim|minim|maxim|summar|author|categor|emphas|final|priorit|standard|"
     r"visual|util|apolog|capital|serial|local|memor|special|stabil|digit|item|harmon|equal|personal|random|anonym|central|critic|"
     r"general|modern|neutral|legal|symbol|color|colour|familiar|formal|global|ideal|immun|industrial|material|mobil|monet|"
     r"national|popular|public|rational|revolution|subsid|sympath|vandal|vapor|vocal|tokenis?|pixel|quant)is(?:e|es|ed|ing|er|ers|able)\b", "-ize"),
    (r"\banalys(?:e|ed|ing|er|ers)\b", "analyze"), (r"\b(?:paralys|catalys)(?:e|ed|ing)\b", "-yze"),
    (r"\b(?:behaviour|favour|honour|labour|neighbour|flavour|humour|rumour|harbour|vapour|armour|endeavour|saviour)\w*", "-or"),
    (r"\blicences?\b", "license"), (r"\bcatalogue[sd]?\b", "catalog"), (r"\bwhilst\b", "while"), (r"\bamongst\b", "among"),
    (r"\bprogramme[sd]?\b", "program"),
    (r"\b(?:travell|labell|modell|levell|fuell|signall|diall|channell|tunnell|marvell|quarrell|counsell|initiall|totall|equall)(?:ed|ing|er|ers)\b", "a single l"),
    (r"\b(?:defence|offence|pretence)\w*", "-se"), (r"\b(?:theatre|metre|litre|fibre|calibre|sombre|lustre|spectre)s?\b", "-er"),
    (r"\bjudgement\w*", "judgment"), (r"\bageing\b", "aging"), (r"\bartefacts?\b", "artifact"), (r"\bcheques?\b", "check"),
    (r"\bcosy\b", "cozy"), (r"\bplough\w*", "plow"), (r"\bsceptic\w*", "skeptic"), (r"\btyres?\b", "tire"),
    (r"\baluminium\b", "aluminum"), (r"\bspeciality\b", "specialty"), (r"\blearnt\b", "learned"), (r"\bspelt\b", "spelled"),
    (r"\bmould\w*", "mold"), (r"\bjewellery\b", "jewelry"), (r"\bmanoeuvr\w*", "maneuver"), (r"\bmaths\b", "math"),
    (r"\benquir(?:y|ies|e|ed|ing)\b", "inquiry"), (r"\bdialogue box\w*", "dialog"), (r"\bkerb\w*", "curb"),
)]
# Words the patterns would take that American writes the same way.
AMERICAN_TOO = set("improvisation improvisations analyses".split())

TOKEN = re.compile(r'//|/\*|(#*)"""|(#*)"')
NESTED_TOKEN = re.compile(r'//|/\*|(#*)"""|(#*)"|[()]')


def lex(source):
    """→ (code with each string literal replaced by "§n§", literals [(line, text, interpolated)], lines marked i18n:ok,
    the code inside string interpolations, in the same form). In a literal's text an interpolation is \\x00; a
    literal inside an interpolation is a literal of its own."""
    literals, marked, out, inner, i, n = [], set(), [], [], 0, len(source)

    def line_of(pos): return source.count("\n", 0, pos) + 1

    def string(start, hashes, multi):
        # `start` is just after the opening quote(s). Returns the index just after the closing ones.
        close = ('"""' if multi else '"') + "#" * hashes
        escape = "\\" + "#" * hashes
        text, interpolated, j = [], False, start
        while j < n:
            if source.startswith(close, j):
                literals.append((line_of(start), "".join(text), interpolated))
                return j + len(close)
            if source.startswith(escape, j):
                k = j + len(escape)
                if source.startswith("(", k):
                    interpolated = True
                    text.append("\x00")
                    j = code(k + 1, True)
                    continue
                text.append({"n": "\n", "t": "\t"}.get(source[k:k + 1], source[k:k + 1]))
                j = k + 1
                continue
            if not multi and source[j] == "\n":      # an unterminated literal: give up on it
                literals.append((line_of(start), "".join(text), interpolated))
                return j
            text.append(source[j]); j += 1
        literals.append((line_of(start), "".join(text), interpolated))
        return n

    def code(start, nested):
        # Scans code from `start`; when `nested`, returns just after the ")" that closes the interpolation.
        j, depth = start, 0
        while j < n:
            m = (NESTED_TOKEN if nested else TOKEN).search(source, j)
            if not m:
                (inner if nested else out).append(source[j:])
                return n
            (inner if nested else out).append(source[j:m.start()])
            tok = m.group(0)
            if tok == "(":
                inner.append("("); depth += 1; j = m.end()
            elif tok == ")":
                if depth == 0:
                    inner.append(";\n"); return m.end()
                inner.append(")"); depth -= 1; j = m.end()
            elif tok == "//":
                end = source.find("\n", m.end())
                end = n if end < 0 else end
                if "i18n:ok" in source[m.end():end]: marked.add(line_of(m.start()))
                j = end
            elif tok == "/*":
                level, k = 1, m.end()
                while k < n and level:
                    a, b = source.find("/*", k), source.find("*/", k)
                    if b < 0: k = n; break
                    if 0 <= a < b: level += 1; k = a + 2
                    else: level -= 1; k = b + 2
                if "i18n:ok" in source[m.end():k]: marked.add(line_of(m.start()))
                j = k
            else:
                multi = tok.endswith('"""')
                hashes = len(tok) - (3 if multi else 1)
                end = string(m.end(), hashes, multi)
                # The literal just closed is the last one appended that started here; nested ones came before it.
                (inner if nested else out).append('"§%d§"' % (len(literals) - 1))
                j = end
        return n

    code(0, False)
    return "".join(out), literals, marked, "".join(inner)


def swedish(text):
    """Whether a literal reads as Swedish text: å, ä or ö, or a Swedish word (in lower case or Capitalised, not an ACRONYM)."""
    if SWEDISH.search(text): return True
    return any(w.lower() in SWEDISH_WORDS and (w == w.lower() or w == w.capitalize()) for w in WORD.findall(text))


def dictionary():
    """The system's English word list, in lower case (read once)."""
    if not _DICTIONARY:
        with open("/usr/share/dict/words", encoding="utf-8", errors="replace") as f:
            _DICTIONARY.append({l.strip().lower() for l in f if l.strip()})
    return _DICTIONARY[0]


def english_word(word):
    """Whether a word is English (or an acronym, or too short to tell): the system's word list with plain
    endings taken off, or Tools/english-words.txt."""
    if word.isupper() or len(word) < 3: return True
    low = word.lower()
    forms = {low}
    for ending, stems in (("s", ("",)), ("es", ("",)), ("ed", ("", "e")), ("ing", ("", "e")), ("er", ("", "e")), ("ly", ("",))):
        if low.endswith(ending): forms |= {low[:-len(ending)] + stem for stem in stems}
    return bool(forms & ENGLISH_EXTRA) or bool(forms & dictionary())


def foreign_text(text):
    """Rule 5: a literal shaped like a text (a capital letter, words, maybe an ending mark) with a word that is
    not English: Swedish without å, ä or ö ("Fetstil", "Inledning", "Avsluta Flimmer?")."""
    return bool(TEXT_SHAPE.match(text)) and not all(english_word(w) for w in WORD.findall(text))


def swedish_in_english(text):
    """Rule 10: what in an English catalog text is Swedish → [reason]. A name listed in Tools/english-words.txt may
    have å, ä or ö (Jämmer)."""
    words = WORD.findall(re.sub(r"\\[nt]", " ", text))
    found = ["\"%s\" has å, ä or ö" % w for w in words if SWEDISH.search(w) and w.lower() not in ENGLISH_EXTRA]
    found += ["\"%s\" is a Swedish word" % w for w in words if w.lower() in SWEDISH_WORDS and (w == w.lower() or w == w.capitalize())]
    return found


def same_words_allowed(text):
    """Rule 10: an English text that is its Swedish text word for word passes only when every word is listed in
    Tools/same-in-both-languages.txt (names, units, the trade's words); one without words has nothing to translate."""
    words = re.findall(r"[0-9A-Za-zÅÄÖåäöé]+", re.sub(r"%(?:\d+\$)?(?:@|lld)|\\[nt]", " ", text))
    return all(w.lower() in SAME_IN_BOTH or w.isdigit() for w in words)


def placeholders(value):
    """→ ({position: type}, problems) for one text."""
    found, problems, numbered, plain, position = {}, [], False, False, 0
    for m in PLACEHOLDER.finditer(value):
        number, spec = m.group(1), m.group(2)
        if spec == "%" and not number: continue
        if spec not in ("@", "lld"):
            problems.append("placeholder %s (only %%@ and %%lld; a literal percent sign is %%%% in a text with values)" % m.group(0))
            continue
        if number: numbered = True; position = int(number)
        else: plain = True; position += 1
        if found.get(position, spec) != spec: problems.append("position %d has two types" % position)
        found[position] = spec
    if numbered and plain: problems.append("numbered (%1$@) and plain (%@) placeholders in one text")
    return found, problems


def texts_of(entry, language):
    """→ ({variant: text}, problem) for one language of a catalog entry; variant "" is a plain text."""
    loc = (entry.get("localizations") or {}).get(language)
    if not loc: return None, "no %s" % language
    if "stringUnit" in loc:
        unit = loc["stringUnit"]
        if unit.get("state") != "translated": return None, "%s is not marked translated" % language
        if not unit.get("value", "").strip(): return None, "%s is empty" % language
        return {"": unit["value"]}, None
    plural = (loc.get("variations") or {}).get("plural")
    if not plural or set(loc["variations"]) != {"plural"}: return None, "%s has neither a text nor plural variants" % language
    if set(plural) != {"one", "other"}: return None, "%s plural needs exactly \"one\" and \"other\"" % language
    result = {}
    for name, variant in plural.items():
        unit = variant.get("stringUnit") or {}
        if unit.get("state") != "translated" or not unit.get("value", "").strip():
            return None, "%s plural \"%s\" is empty or not translated" % (language, name)
        result[name] = unit["value"]
    return result, None


def british(text):
    """→ [(word, the American form)] for every British form in an English text."""
    found = []
    for pattern, american in BRITISH:
        for m in pattern.finditer(text):
            if m.group(0).lower() not in AMERICAN_TOO: found.append((m.group(0), american))
    return found


def catalog_texts(path):
    """Every text of a catalog, both languages, with the values taken out: the parts between placeholders."""
    try: catalog = json.load(open(path, encoding="utf-8"))
    except (OSError, ValueError): return set()
    texts = set()
    for entry in catalog.get("strings", {}).values():
        for language in ("sv", "en"):
            found, _ = texts_of(entry, language)
            for text in (found or {}).values():
                texts.add(text.strip())
                for part in re.split(r"%(?:\d+\$)?(?:@|lld)", text):
                    if part.strip(): texts.add(part.strip())
    return texts


def user_text(plain, texts):
    """Whether a literal that logic compares against is a text the user sees: Swedish, or (part of) a text of the catalog."""
    text = plain.strip()
    if len(text) < 3 or not LOWER.search(text): return False
    if swedish(text): return True
    # The shape of a text, not of a value: it begins with a capital letter or has several words
    # ("image", "done" and "fal-ai/flux" are values; "Film" and "Laddar upp" are texts).
    if not (text[:1].isupper() or " " in text): return False
    if text in texts: return True
    if len(text) < 4: return False
    # The head, the tail or a whole word run of a catalog text ("Laddar upp" of "Laddar upp %@…").
    edge = re.compile(r"(?<![\wÅÄÖåäö])" + re.escape(text) + r"(?![\wÅÄÖåäö])")
    return any(edge.search(t) and (t.startswith(text) or t.endswith(text) or " " in text) for t in texts)


def check_comparisons(relative, code, literals, marked, texts, problems):
    """Rule 6: no comparison against a catalog lookup or a literal user text."""
    def line_after(pos):
        # The line of the first literal after `pos` (a lookup's key): the code has every literal
        # on one line, so counting its own line breaks would be wrong after a multi-line text.
        key = re.compile(r'"§(\d+)§"').search(code, pos)
        return literals[int(key.group(1))][0] if key else code.count("\n", 0, pos) + 1
    reported = set()
    def report(line, what):
        if line in marked or (line, what) in reported: return
        reported.add((line, what))
        problems.append("%s:%d: logic compares against %s. A condition on a text the user sees stops holding in the other "
                        "language: decide on the state (an enum, a flag, the server's code), not on the words" % (relative, line, what))
    for m in COMPARE_LOOKUP.finditer(code):
        report(line_after(m.start()), "a catalog text (L(…))")
    hits = []
    for pattern in COMPARE_LITERAL:
        hits += [(m.start(), int(m.group(1))) for m in pattern.finditer(code)]
    for m in CASE_LINE.finditer(code):
        hits += [(m.start(), int(i)) for i in re.findall(r"§(\d+)§", m.group(1))]
    for position, index in hits:
        line, text, interpolated = literals[index]
        plain = text.replace("\x00", "")
        if not interpolated and user_text(plain, texts): report(line, "the user text \"%s\"" % plain)


def check_catalog(path, problems):
    """→ {key: signature} where the signature is {position: type}; with "plural": True for a plural."""
    try:
        catalog = json.load(open(path, encoding="utf-8"))
    except (OSError, ValueError) as error:
        problems.append("%s: cannot be read (%s)" % (path, error)); return {}
    if catalog.get("sourceLanguage") != "sv": problems.append("%s: the source language must be sv" % path)
    signatures = {}
    for key, entry in sorted(catalog.get("strings", {}).items()):
        where = "%s: %s" % (os.path.basename(os.path.dirname(os.path.dirname(path))) or path, key)
        if not KEY.match(key):
            if "%" in key:
                problems.append("%s: a key with a placeholder in it is never found at run time (the code looks up names; "
                                "numbered and plain placeholders are different keys). Name the key and put the placeholders in the texts." % where)
            else:
                problems.append("%s: a key is a name like area.name (letters, digits and dots)" % where)
            continue
        per_language, plural = {}, False
        for language in ("sv", "en"):
            texts, problem = texts_of(entry, language)
            if problem: problems.append("%s: %s" % (where, problem)); continue
            union = {}
            for variant, text in texts.items():
                found, bad = placeholders(text)
                for b in bad: problems.append("%s: %s%s: %s" % (where, language, " " + variant if variant else "", b))
                if variant: plural = True
                for position, spec in found.items():
                    if union.get(position, spec) != spec: problems.append("%s: %s: position %d has two types between plural variants" % (where, language, position))
                    union[position] = spec
            per_language[language] = (union, texts)
            if language == "en":
                for variant, text in texts.items():
                    for word, american in british(text):
                        problems.append("%s: en%s: \"%s\" is British spelling; the English is American (%s)"
                                        % (where, " " + variant if variant else "", word, american))
                    for reason in swedish_in_english(text):
                        problems.append("%s: en%s: %s; an English start would show Swedish (rule 10)"
                                        % (where, " " + variant if variant else "", reason))
                    swedish_text = per_language.get("sv", (None, {}))[1].get(variant)
                    if swedish_text == text and not same_words_allowed(text):
                        problems.append("%s: en%s: the English text is the Swedish one (\"%s\"). Translate it; a word that is the same in "
                                        "both languages (a name, a unit, the trade's word) goes in Tools/same-in-both-languages.txt (rule 10)"
                                        % (where, " " + variant if variant else "", text))
        if len(per_language) < 2: continue
        sv, en = per_language["sv"][0], per_language["en"][0]
        if sv != en:
            problems.append("%s: the placeholders differ between Swedish %s and English %s" % (where, describe(sv), describe(en)))
            continue
        if sorted(sv) != list(range(1, len(sv) + 1)):
            problems.append("%s: placeholder positions must be 1…n without gaps, found %s" % (where, describe(sv)))
            continue
        if any(spec == "lld" and position != 1 for position, spec in sv.items()):
            problems.append("%s: %%lld is the count and must be the first value" % where)
        if plural and sv.get(1) != "lld":
            problems.append("%s: a plural needs the count (%%lld) as its first value" % where)
        # A plural variant may leave out the count ("Ett klipp"), nothing else, and its other placeholders are then numbered.
        for language in ("sv", "en"):
            union, texts = per_language[language]
            for variant, text in texts.items():
                found, _ = placeholders(text)
                left_out = set(union) - set(found)
                if left_out - ({1} if variant else set()):
                    problems.append("%s: %s%s leaves out a value the other texts have" % (where, language, " " + variant if variant else ""))
                elif left_out and len(union) > 1 and not re.search(r"%\d+\$", text):
                    problems.append("%s: %s %s leaves out the count; its other placeholders must then be numbered (%%2$@)" % (where, language, variant))
        if ("" in per_language["sv"][1]) != ("" in per_language["en"][1]):
            problems.append("%s: plural variants in one language but not in the other" % where)
        signatures[key] = dict(sv)
    return signatures


def describe(signature):
    return "(" + ", ".join("%%%d$%s" % (p, s) for p, s in sorted(signature.items())) + ")" if signature else "(none)"


def split_arguments(code, start):
    """The top-level arguments of the call whose "(" is at `start` → list of argument texts, or None."""
    depth, parts, last = 0, [], start + 1
    for j in range(start, len(code)):
        c = code[j]
        if c in "([{": depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                parts.append(code[last:j]); return parts
        elif c == "," and depth == 1:
            parts.append(code[last:j]); last = j + 1
    return None


def blank_strings_and_comments(source):
    """The source with every comment and string literal blanked out, line for line (rule 8 reads colours in code only)."""
    out, i, n = [], 0, len(source)
    while i < n:
        if source.startswith("//", i):
            j = source.find("\n", i); j = n if j < 0 else j
            i = j
        elif source.startswith("/*", i):
            j = source.find("*/", i + 2); j = n if j < 0 else j + 2
            out.append("".join(c if c == "\n" else " " for c in source[i:j])); i = j
        elif source[i] == '"':
            multi = source.startswith('"""', i)
            close = '"""' if multi else '"'
            j = i + len(close)
            while j < n and not source.startswith(close, j):
                if source[j] == "\\": j += 1
                elif not multi and source[j] == "\n": break
                j += 1
            j = min(n, j + len(close))
            out.append("".join(c if c == "\n" else " " for c in source[i:j])); i = j
        else:
            out.append(source[i]); i += 1
    return "".join(out)


def check_status(relative, source, literals, problems):
    """Rule 8 for one file → the number of lines marked status:ok."""
    lines = source.split("\n")
    marked = {n + 1 for n, line in enumerate(lines) if STATUS_MARK.search(line)}
    for n, line in enumerate(lines):
        if "status:ok" in line and n + 1 not in marked:
            problems.append("%s:%d: status:ok needs its reason on the same line (status:ok category: …)" % (relative, n + 1))
    if relative.replace(os.sep, "/") in STATUS_OWN_FILES: return len(marked)
    for n, line in enumerate(blank_strings_and_comments(source).split("\n")):
        m = STATUS_COLOUR.search(line)
        if m and n + 1 not in marked:
            problems.append("%s:%d: a loose status colour (%s). A state's colour is StatusKind's (StatusLabel, StatusSymbol, "
                            "StatusChip, StatusBanner, StatusKind.….color); a category or an identity says so with status:ok and the reason"
                            % (relative, n + 1, m.group(0).strip()))
    for line, text, _ in literals:
        m = STATUS_SYMBOL.search(text)
        if m and line not in marked:
            what = "the triangle is a warning: StatusLabel(.warning, …), StatusSymbol(.warning) or StatusKind.warningSymbol" \
                if m.group(0).startswith("exclamation") else "the error symbol (a cross in a square) is reached through the type: StatusLabel(.error, …), StatusSymbol(.error) or StatusKind.errorSymbol"
            problems.append("%s:%d: \"%s\" written as a literal; %s" % (relative, line, text.replace("\x00", "\\(…)"), what))
    return len(marked)


def check_accent(relative, source, problems):
    """Rule 9 for one file → the number of lines marked accent:ok."""
    lines = source.split("\n")
    marked = {n + 1 for n, line in enumerate(lines) if ACCENT_MARK.search(line)}
    for n, line in enumerate(lines):
        if "accent:ok" in line and n + 1 not in marked:
            problems.append("%s:%d: accent:ok needs its reason on the same line (accent:ok category: …)" % (relative, n + 1))
    if relative.replace(os.sep, "/") in ACCENT_OWN_FILES: return len(marked)
    justified = marked | {n + 1 for n, line in enumerate(lines) if STATUS_MARK.search(line)}
    for n, line in enumerate(blank_strings_and_comments(source).split("\n")):
        m = ACCENT_COLOUR.search(line)
        if m and n + 1 not in justified:
            hit = m.group(0).strip()
            fix = ("use .sparkLinkButton(): .buttonStyle(.link) is the system's blue" if hit.startswith(".buttonStyle") else
                   "use SparkLink(title, destination:): SwiftUI's Link is the system's blue" if hit.startswith("Link(") else
                   "ask for Flimmer's orange by name (Color.sparkOrange, .sparkAccent, .sparkAccentFill; NSColor.sparkAccent): "
                   "the system's accent is the user's when they picked one, and its link colour is blue; "
                   "a blue that is a category or an identity says so with accent:ok and the reason")
            problems.append("%s:%d: system blue or the system's accent (%s); %s" % (relative, n + 1, hit, fix))
    return len(marked)


def check_sources(root, name, folder, signatures, problems, texts=frozenset(), status_marks=None, accent_marks=None):
    """→ (keys used, files with literal user text)."""
    used, literal_files = set(), {}
    base = os.path.join(root, folder)
    for directory, _, files in sorted(os.walk(base)):
        for file in sorted(files):
            if not file.endswith(".swift"): continue
            path = os.path.join(directory, file)
            relative = os.path.relpath(path, root)
            source = open(path, encoding="utf-8").read()
            outer, literals, marked, inner = lex(source)
            count = check_status(relative, source, literals, problems)
            if count and status_marks is not None: status_marks[relative.replace(os.sep, "/")] = count
            count = check_accent(relative, source, problems)
            if count and accent_marks is not None: accent_marks[relative.replace(os.sep, "/")] = count
            # L(…) is looked for in the code and in the code inside interpolations ("… \(L("key")) …").
            code = outer + "\n" + inner
            lookups = set()
            for m in re.finditer(r"(?<![\w.])L\(", code):
                if re.search(r"func\s+$", code[max(0, m.start() - 12):m.start()]): continue
                line = None
                arguments = split_arguments(code, m.end() - 1)
                first = re.match(r'\s*"§(\d+)§"\s*$', arguments[0]) if arguments else None
                if not first:
                    line = code.count("\n", 0, m.start()) + 1
                    problems.append("%s: about line %d: L(…) needs a literal key (a name the check can read), not a value" % (relative, line))
                    continue
                index = int(first.group(1)); lookups.add(index)
                line, key, interpolated = literals[index]
                if interpolated or not KEY.match(key):
                    problems.append("%s:%d: L(\"%s\"): the key must be a plain name like area.name, without values in it" % (relative, line, key.replace("\x00", "\\(…)")))
                    continue
                used.add(key)
                if key not in signatures:
                    problems.append("%s:%d: the key %s is not in the %s catalog" % (relative, line, key, name)); continue
                rest = arguments[1:]
                counted = bool(rest) and re.match(r"\s*count\s*:", rest[0]) is not None
                values = len(rest) - (1 if counted else 0)
                signature = signatures[key]
                wants_count = signature.get(1) == "lld"
                wants_values = len(signature) - (1 if wants_count else 0)
                if counted != wants_count:
                    problems.append("%s:%d: %s: %s" % (relative, line, key, "the text has %lld, so the call needs count:" if wants_count else "the call has count: but the text has no %lld"))
                elif values != wants_values:
                    problems.append("%s:%d: %s: the call gives %d value(s), the text has %d placeholder(s) for them" % (relative, line, key, values, wants_values))
            hits = []
            code = outer
            check_comparisons(relative, code, literals, marked, texts, problems)
            for m in re.finditer(r'"§(\d+)§"', code):
                index = int(m.group(1))
                if index in lookups: continue
                line, text, _ = literals[index]
                if line in marked: continue
                plain = text.replace("\x00", "")
                before = code[max(0, m.start() - 60):m.start()]
                if (UI_CALL.search(before) or STATUS_CALL.search(before)) and LETTERS.search(plain): hits.append(line)
                elif UI_ARGUMENT.search(before) and LETTERS.search(plain) and (" " in plain.strip() or plain[:1].isupper()): hits.append(line)
                elif swedish(plain) or foreign_text(plain.strip()): hits.append(line)
            # Literals inside interpolations are not in `code`; a Swedish letter in one still counts.
            seen = {int(i) for i in re.findall(r'"§(\d+)§"', code)}
            for index, (line, text, _) in enumerate(literals):
                if index not in seen and index not in lookups and line not in marked and swedish(text.replace("\x00", " ")): hits.append(line)
            if hits: literal_files[relative] = sorted(set(hits))
    return used, literal_files


def main(argv):
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
    baseline, update = "git", False
    status_baseline, update_status = None, False
    accent_baseline, update_accent = None, False
    arguments = argv[1:]
    while arguments:
        a = arguments.pop(0)
        if a == "--root": root = arguments.pop(0)
        elif a == "--baseline": baseline = arguments.pop(0)
        elif a == "--no-baseline": baseline = None
        elif a == "--update-pending": update = True
        elif a == "--update-status": update_status = True
        elif a == "--status-baseline": status_baseline = arguments.pop(0)
        elif a == "--update-accent": update_accent = True
        elif a == "--accent-baseline": accent_baseline = arguments.pop(0)
        elif a in ("-h", "--help"): print(__doc__); return 0
        else: print("unknown argument: %s" % a, file=sys.stderr); return 64
    root = os.path.abspath(root)
    problems, total, literal_files, status_marks, accent_marks = [], [], {}, {}, {}
    texts = set()
    for _, catalog, _ in TARGETS: texts |= catalog_texts(os.path.join(root, catalog))
    for name, catalog, folder in TARGETS:
        signatures = check_catalog(os.path.join(root, catalog), problems)
        used, files = check_sources(root, name, folder, signatures, problems, texts, status_marks, accent_marks)
        literal_files.update(files)
        for key in sorted(set(signatures) - used):
            problems.append("%s catalog: %s is not used by the code (remove it, or the code looks it up in another form)" % (name, key))
        total.append("%s %d" % (name, len(signatures)))

    pending_path = os.path.join(root, PENDING)
    listed = []
    if os.path.exists(pending_path):
        listed = [l.strip() for l in open(pending_path, encoding="utf-8") if l.strip() and not l.startswith("#")]
    before = None
    if baseline == "git":
        got = subprocess.run(["git", "-C", root, "show", "HEAD:" + PENDING], capture_output=True, text=True)
        if got.returncode == 0: before = got.stdout
    elif baseline:
        before = open(baseline, encoding="utf-8").read()
    allowed = None if before is None else {l.strip() for l in before.splitlines() if l.strip() and not l.startswith("#")}

    if update:
        keep = sorted(f for f in literal_files if allowed is None or f in allowed)
        with open(pending_path, "w", encoding="utf-8") as out:
            out.write("# Files that still have literal user text in the code (Tools/check-strings.py, rule 5).\n"
                      "# The list can only shrink: take a file out when its texts are in the catalog. Never add one.\n")
            out.write("".join(f + "\n" for f in keep))
        listed = keep
        print("%s: %d file(s)" % (PENDING, len(keep)))

    listed_set = set(listed)
    if listed != sorted(listed_set): problems.append("%s: must be sorted, one file per line, none twice" % PENDING)
    for file in sorted(listed_set - set(literal_files)):
        problems.append("%s: %s has no literal user text any more (or is gone): take it out of the list" % (PENDING, file))
    if allowed is not None:
        for file in sorted(listed_set - allowed):
            problems.append("%s: %s was added. The list can only shrink: move the file's texts to the catalog instead" % (PENDING, file))
    for file in sorted(set(literal_files) - listed_set):
        lines = literal_files[file]
        problems.append("%s: literal user text in the code (line %s%s). Put it in the catalog and look it up with L(\"area.name\")"
                        % (file, ", ".join(map(str, lines[:6])), " …" if len(lines) > 6 else ""))

    # Rules 8 and 9: the marked lines, per file, against their list; the list against the committed one.
    ratchet(root, baseline, STATUS_ALLOWED, status_baseline, update_status, status_marks, "status:ok", "--update-status",
            "# Lines marked status:ok per file: a colour that is a category or an identity, not a state\n"
            "# (Tools/check-strings.py, rule 8). The list can only shrink: never add a file, never raise a number.\n",
            "give the state its StatusKind instead of marking the line", problems)
    ratchet(root, baseline, ACCENT_ALLOWED, accent_baseline, update_accent, accent_marks, "accent:ok", "--update-accent",
            "# Lines marked accent:ok per file: a blue that is a category or an identity, not an accent\n"
            "# (Tools/check-strings.py, rule 9). The list can only shrink: never add a file, never raise a number.\n",
            "ask for Flimmer's orange by name instead of marking the line", problems)

    for line in problems: print("✘", line)
    print("%d problem(s)." % len(problems) if problems else
          "String catalogs: %s keys, Swedish and English; %d file(s) still have literal text (%s); "
          "%d line(s) in %d file(s) keep a category colour (%s); %d blue line(s) in %d file(s) are a category (%s)."
          % (", ".join(total), len(listed), PENDING, sum(status_marks.values()), len(status_marks), STATUS_ALLOWED,
             sum(accent_marks.values()), len(accent_marks), ACCENT_ALLOWED))
    return 1 if problems else 0


def ratchet(root, baseline, list_name, list_baseline, update, marks, marker, update_flag, header, instead, problems):
    """A list of marked lines per file that can only shrink (rules 8 and 9)."""
    def read(text):
        counts = {}
        for l in text.splitlines():
            l = l.strip()
            if not l or l.startswith("#"): continue
            file, _, number = l.rpartition(" ")
            counts[file] = int(number) if number.isdigit() else -1
        return counts
    path = os.path.join(root, list_name)
    before = None
    if list_baseline: before = open(list_baseline, encoding="utf-8").read()
    elif baseline == "git":
        got = subprocess.run(["git", "-C", root, "show", "HEAD:" + list_name], capture_output=True, text=True)
        if got.returncode == 0: before = got.stdout
    allowed = None if before is None else read(before)
    if update:
        with open(path, "w", encoding="utf-8") as out:
            out.write(header)
            out.write("".join("%s %d\n" % (f, marks[f]) for f in sorted(marks)))
        print("%s: %d line(s) in %d file(s)" % (list_name, sum(marks.values()), len(marks)))
    listed = read(open(path, encoding="utf-8").read()) if os.path.exists(path) else {}
    for file in sorted(set(marks) | set(listed)):
        have, listed_count = marks.get(file, 0), listed.get(file, 0)
        if have != listed_count:
            problems.append("%s: %s has %d line(s) marked %s, the list says %d%s" % (list_name, file, have, marker, listed_count,
                            ": take the number down (%s)" % update_flag if have < listed_count else
                            ". The list can only shrink: " + instead))
    if allowed is not None:
        for file in sorted(listed):
            if listed[file] > allowed.get(file, 0):
                problems.append("%s: %s went from %d to %d. The list can only shrink" % (list_name, file, allowed.get(file, 0), listed[file]))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
