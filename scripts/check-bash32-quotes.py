#!/usr/bin/env python3
"""The reader behind check-bash32-quotes.sh, whose header has the rules.

It reads a script the way a current bash does (quotes, substitutions, words,
heredocs, comments), then asks of each word where bash 3.2 would split it.

Arguments: --added <base> <head>, or paths.
Prints `path:line: text`. Exit 0 with no site, 10 with one, anything else on
an error: Python's own exit for a crash is 1, so a site can't be that.
"""
import re
import subprocess
import sys

META = " \t\n;&|()<>"
ASSIGN = re.compile(r"[A-Za-z_][A-Za-z0-9_]*(\[[^\]]*\])?\+?=")
# Words after which the next word is still at a command's start.
OPENERS = {"then", "do", "else", "if", "elif", "while", "until", "!", "{", "time"}
SHEBANG = re.compile(r"#!.*\b(ba|da|k)?sh\b")
HUNK = re.compile(r"@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
SEQUENCE = re.compile(r"(-?\d+\.\.-?\d+|[A-Za-z]\.\.[A-Za-z])\Z")


class Reader:
    def __init__(self, text):
        self.t = text
        self.n = len(text)
        self.subs = {}      # start of a $( -> index after its )
        self.words = []     # (start, end) of each word bash brace-expands
        self.ticks = []     # (start, end) of `...`, which every bash splits
        self.dquoted = []   # (start, end) of double-quoted text
        self.heredocs = []  # delimiters whose bodies start at the next newline
        self.commands(0, None)

    def at(self, i, s):
        return self.t.startswith(s, i)

    # commands: past the commands from i to the `)` that closes them, when end
    # is ")", or to the end of the file, when it is None.
    def commands(self, i, end):
        t = self.t
        start = True        # at a command's first word
        test = False        # between [[ and ]]
        redirect = ""       # the redirection whose target is the next word
        cases = []          # word, in, pattern or body, for each open case
        depth = 0           # open subshells
        while i < self.n:
            c = t[i]
            if c == "\\" and self.at(i, "\\\n"):
                i += 2
            elif c in " \t":
                i += 1
            elif c == "\n":
                i = self.bodies(i + 1)
                start = True
            elif c == "#":
                j = t.find("\n", i)
                i = self.n if j < 0 else j
            elif c == ")":
                i += 1
                if cases and cases[-1][0] == "pattern" and cases[-1][1] == depth:
                    cases[-1][0] = "body"
                    start = True
                elif depth:
                    depth -= 1
                    start = False
                elif end == ")":
                    return i
            elif c == "(":
                if cases and cases[-1][0] == "pattern" and cases[-1][1] == depth:
                    i += 1
                elif not start and re.match(r"\([ \t]*\)", t[i:i + 9]):
                    i = t.index(")", i) + 1     # f(), whose body follows
                    start = True
                elif start and self.at(i, "(("):
                    i = self.arithmetic(i + 2)
                else:
                    depth += 1
                    i += 1
                    start = True
            elif c in ";&|":
                if cases and cases[-1] == ["body", depth] and re.match(r";;&?|;&", t[i:i + 3]):
                    cases[-1][0] = "pattern"
                    i += len(re.match(r";;&?|;&", t[i:i + 3]).group())
                else:
                    i += 1
                if not test:
                    start = True
            elif c in "<>" and not self.at(i + 1, "("):
                m = re.match(r"<<<|<<-?|<&|>&|>>|>\||<>|<|>", t[i:i + 3])
                i = m.end() + i
                if m.group() in ("<<", "<<-") and not test:
                    i = self.delimiter(i, m.group() == "<<-")
                else:
                    redirect = "" if test else m.group()
            else:
                j = self.word(i)
                w = t[i:j]
                state = cases[-1][0] if cases else ""
                if redirect:
                    if redirect != "<<<":
                        self.words.append((i, j))
                    redirect = ""
                elif re.fullmatch(r"\d+", w) and j < self.n and t[j] in "<>":
                    pass
                elif state == "word":
                    cases[-1][0] = "in"
                elif state == "in" and w == "in":
                    cases[-1][0] = "pattern"
                elif state == "pattern" and w == "esac":
                    cases.pop()
                    start = False
                elif state == "pattern":
                    pass
                elif test:
                    test = w != "]]"
                elif start and w == "[[":
                    test, start = True, False
                elif start and w == "case":
                    cases.append(["word", depth])
                elif start and w == "esac" and cases:
                    cases.pop()
                    start = False
                elif start and w == "function":
                    j += len(re.match(r"[ \t]*[^\s()]*", t[j:]).group())
                elif start and w in OPENERS:
                    pass
                elif start and ASSIGN.match(w):
                    pass    # bash sets these aside before it expands braces
                else:
                    self.words.append((i, j))
                    start = False
                i = j
        return i

    # word: the index after the word that starts at i.
    def word(self, i):
        t, first = self.t, i
        while i < self.n:
            c = t[i]
            if c == "(" and i > first and t[i - 1] == "=" and ASSIGN.fullmatch(t[first:i]):
                i = self.commands(i + 1, ")")   # a=( ... )
            elif c in "<>" and self.at(i + 1, "(") and i == first:
                i = self.commands(i + 2, ")")
            elif c in META:
                return max(i, first + 1)
            else:
                i = self.piece(i)
        return i

    # piece: past one character of a word, or one quoted or expanded part.
    def piece(self, i):
        t, c = self.t, self.t[i]
        if c == "\\":
            return i + 2
        if self.at(i, "$'"):
            i += 2
            while i < self.n and t[i] != "'":
                i += 2 if t[i] == "\\" else 1
            return i + 1
        if c == "'":
            j = t.find("'", i + 1)
            return self.n if j < 0 else j + 1
        if c == '"':
            return self.string(i)
        return self.expansion(i) or i + 1

    # expansion: past a $(...), $((...)), ${...} or `...` at i, or None.
    def expansion(self, i):
        if self.at(i, "$(("):
            return self.arithmetic(i + 3)
        if self.at(i, "$("):
            self.subs[i] = self.commands(i + 2, ")")
            return self.subs[i]
        if self.at(i, "${"):
            return self.parameter(i + 2)
        if self.t[i] == "`":
            return self.backtick(i + 1)
        return None

    def backtick(self, i):
        # Its own escaping rules make what is inside a different text; skipped.
        first = i
        while i < self.n and self.t[i] != "`":
            i += 2 if self.t[i] == "\\" else 1
        self.ticks.append((first, i))
        return i + 1

    def string(self, i):
        first = i
        i += 1
        while i < self.n and self.t[i] != '"':
            if self.t[i] == "\\":
                i += 2
            else:
                i = self.expansion_in_string(i) or i + 1
        self.dquoted.append((first, i))
        return i + 1

    def expansion_in_string(self, i):
        if self.at(i, "${"):
            return self.parameter(i + 2, quoted=True)
        return self.expansion(i)

    def parameter(self, i, quoted=False):
        while i < self.n and self.t[i] != "}":
            if quoted and self.t[i] == "'":
                i += 1      # a plain character inside "${...}"
            else:
                i = self.piece(i)
        return i + 1

    def arithmetic(self, i):
        depth = 2
        while i < self.n and depth:
            c = self.t[i]
            depth += (c == "(") - (c == ")")
            i = i + 1 if c in "()" else self.piece(i)
        return i

    def delimiter(self, i, tabs):
        while i < self.n and self.t[i] in " \t":
            i += 1
        j = i
        while j < self.n and self.t[j] not in META:
            j = self.piece(j)
        name = re.sub(r"[\\'\"]", "", self.t[i:j])
        self.heredocs.append((name, tabs, name == self.t[i:j]))
        return j

    # bodies: past the heredoc bodies that start at i. A body is text, but one
    # with an unquoted delimiter runs the substitutions in it.
    def bodies(self, i):
        pending, self.heredocs = self.heredocs, []
        for name, tabs, live in pending:
            k = i if live else self.n   # a quoted delimiter: nothing to read
            while i < self.n:
                j = self.t.find("\n", i)
                j = self.n if j < 0 else j
                line, last = self.t[i:j], i
                i = min(j + 1, self.n)
                if (line.lstrip("\t") if tabs else line) == name:
                    break
            else:
                last = i
            while k < last:
                k = k + 2 if self.t[k] == "\\" else self.expansion_in_string(k) or k + 1
        return i

    # -- bash 3.2's own view ------------------------------------------------

    # gobble: bash 3.2's brace_gobble_text. From i, the index of the next
    # `want` ("{" or "}") at this level. It knows quotes but not that a "$("
    # inside a double-quoted string opens a new context, so the next plain "
    # ends the string for it and the text after that reads as unquoted.
    # Two of its rules to keep: a "}" closes a list only once a comma or ".."
    # was seen at its level (`listed`, which a search for "{" doesn't need),
    # and a "{" that stands at a word's start with a blank or "}" after it is
    # a plain character.
    def gobble(self, i, end, want):
        t = self.t
        quoted, level, listed = "", 0, want == "{"
        while i < end:
            c = t[i]
            if c == "\\" and quoted != "'":
                i += 2
                continue
            if c == "$" and self.at(i + 1, "{") and quoted != "'":
                level += not quoted     # its "}" is text inside quotes
                i += 2
                continue
            if quoted:
                quoted = "" if c == quoted else quoted
            elif c in "\"'`":
                quoted = c
            elif self.at(i, "$("):
                i = self.subs.get(i, i + 2)
                continue
            elif c == want and level == 0 and listed:
                blank = want == "{" and t[i + 1:i + 2] in (" ", "\t", "\n", "}") \
                    and (i == 0 or t[i - 1] in " \t\n")
                if not blank:
                    return i
            elif c == "{":
                level += 1
            elif c == "}" and level:
                level -= 1
            elif want == "}" and level == 0 and (c == "," or self.at(i, "..")):
                listed = True
            i += 1
        return None

    def split(self):
        """(word, open, close) of each brace pair only bash 3.2 expands."""
        found = set()
        for first, end in self.words:
            i = first
            end = min(end, self.n)
            while True:
                i = self.gobble(i, end, "{")
                if i is None:
                    break
                j = self.gobble(i + 1, end, "}")
                inner = self.t[i + 1:j] if j is not None else ""
                if ("," in inner or SEQUENCE.match(inner)) and self.in_string(i, first):
                    found.add((first, i, j))
                i += 1
        return sorted(found)

    # in_string: every bash splits a pair outside double quotes, or inside
    # backticks, so only one in a string is 3.2's alone.
    def in_string(self, i, first):
        return any(first <= a < i < b for a, b in self.dquoted) \
            and not any(a <= i < b for a, b in self.ticks)


def sites(text):
    """Each brace list bash 3.2 splits, in order, as three line numbers: where
    its word starts, where it opens and where it closes."""
    return sorted({tuple(text.count("\n", 0, i) + 1 for i in site)
                   for site in Reader(text).split()})


def fail(message):
    print("check-bash32-quotes: " + message, file=sys.stderr)
    sys.exit(2)


def git(*args):
    p = subprocess.run(["git", "-c", "core.quotePath=false", *args], capture_output=True)
    if p.returncode:
        fail("git %s: %s" % (args[0], p.stderr.decode(errors="replace").strip()))
    return p.stdout.decode("utf-8", errors="replace")


def is_shell(path, text):
    return path.endswith(".sh") or bool(SHEBANG.match(text))


def added(base, head):
    """path -> the line numbers head adds to it since its merge base with base."""
    start = git("merge-base", base, head).strip()
    lines = git("diff", "-U0", "-M", "--no-color", "--no-ext-diff", "--diff-filter=d",
                "--src-prefix=a/", "--dst-prefix=b/", start, head).split("\n")
    out, path, i = {}, None, 0
    while i < len(lines):
        m = HUNK.match(lines[i])
        if m:
            old, first, new = (int(x) if x else 1 for x in m.groups())
            out.setdefault(path, set()).update(range(first, first + new))
            i += old + new      # the hunk's own lines are not read as headers
        elif lines[i].startswith('+++ "'):
            fail("can't read a file name git quotes, rename it: " + lines[i][4:])
        elif lines[i].startswith("+++ b/"):
            path = lines[i][6:].rstrip("\t")
        i += 1
    return out


def report(path, text, only=None):
    lines = text.split("\n")
    # From the word's start: a line added there can be what put the list in a
    # substitution.
    hits = sorted({a for word, a, b in sites(text)
                   if only is None or not only.isdisjoint(range(word, b + 1))})
    for a in hits:
        print("%s:%d: %s" % (path, a, lines[a - 1].strip()))
    return len(hits)


def main(argv):
    found = 0
    if argv[:1] == ["--added"]:
        base, head = argv[1:]
        for path, only in sorted(added(base, head).items()):
            text = git("show", "%s:%s" % (head, path))
            if is_shell(path, text):
                found += report(path, text, only)
    else:
        for path in argv:
            try:
                with open(path, encoding="utf-8", errors="replace") as f:
                    text = f.read()
            except OSError as e:
                fail(str(e))
            found += report(path, text)
    return 10 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
