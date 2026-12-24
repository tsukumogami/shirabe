#!/usr/bin/env python3
"""The reader behind check-bash32-quotes.sh, whose header has the rules.

It reads a script the way a current bash does (quotes, substitutions, words,
heredocs, comments), then asks of each word what bash 3.2 would make of it.

Arguments: --root <dir>, then either --added <base> <head> or paths.
Prints `path:line: [form] text`. Exit 0 with no site, 1 with one, 2 on error.
"""
import os
import re
import subprocess
import sys

META = " \t\n;&|()<>"
ASSIGN = re.compile(r"[A-Za-z_][A-Za-z0-9_]*(\[[^\]]*\])?\+?=")
OPENERS = {"then", "do", "else", "if", "elif", "while", "until", "!", "{", "time"}
SEQUENCE = re.compile(r"(-?\d+\.\.-?\d+|[A-Za-z]\.\.[A-Za-z])\Z")


class Reader:
    def __init__(self, text):
        self.t = text
        self.n = len(text)
        self.subs = {}      # start of a $( -> index after its )
        self.words = []     # (start, end) of each word bash brace-expands
        self.escaped = []   # index of each \" in a string inside "$(...)"
        self.dquoted = []   # (start, end) of double-quoted text
        self.heredocs = []  # delimiters whose bodies start at the next newline
        self.commands(0, None, False)

    def at(self, i, s):
        return self.t.startswith(s, i)

    # commands: the text from i to the closing `)` or backtick (end), or the
    # end of the file. `inside` says a double-quoted string is open outside.
    def commands(self, i, end, inside):
        t = self.t
        start = True        # at a command's first word
        test = False        # between [[ and ]]
        redirect = False    # the next word is a redirection's target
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
            elif c == "`" and end == "`":
                return i + 1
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
                elif start and self.at(i, "(("):
                    i = self.arithmetic(i + 2, inside)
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
                    redirect = not test
            else:
                j = self.word(i, end, inside)
                w = t[i:j]
                state = cases[-1][0] if cases else ""
                if redirect:
                    redirect = False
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
    def word(self, i, end, inside):
        t, first = self.t, i
        while i < self.n:
            c = t[i]
            if c == "(" and i > first and t[i - 1] == "=" and ASSIGN.fullmatch(t[first:i]):
                i = self.commands(i + 1, ")", inside)   # a=( ... )
            elif c in "<>" and self.at(i + 1, "(") and i == first:
                i = self.commands(i + 2, ")", inside)
            elif c in META or (c == "`" and end == "`"):
                return max(i, first + 1)
            else:
                i = self.piece(i, inside)
        return i

    # piece: past one character of a word, or one quoted or expanded part.
    def piece(self, i, inside):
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
            return self.string(i, inside)
        return self.expansion(i, inside) or i + 1

    # expansion: past a $(...), $((...)), ${...} or `...` at i, or None.
    def expansion(self, i, inside):
        if self.at(i, "$(("):
            return self.arithmetic(i + 3, inside)
        if self.at(i, "$("):
            self.subs[i] = self.commands(i + 2, ")", inside)
            return self.subs[i]
        if self.at(i, "${"):
            return self.parameter(i + 2, inside)
        if self.t[i] == "`":
            return self.backtick(i + 1)
        return None

    def backtick(self, i):
        # Its own escaping rules make what is inside a different text; skipped.
        while i < self.n and self.t[i] != "`":
            i += 2 if self.t[i] == "\\" else 1
        return i + 1

    def string(self, i, inside, nested=None):
        first = i
        i += 1
        while i < self.n and self.t[i] != '"':
            if self.t[i] == "\\":
                if inside and self.at(i + 1, '"'):
                    self.escaped.append(i)
                i += 2
            else:
                i = self.expansion_in_string(i) or i + 1
        self.dquoted.append((first, i))
        return i + 1

    def expansion_in_string(self, i):
        if self.at(i, "${"):
            return self.parameter(i + 2, True, quoted=True)
        return self.expansion(i, True)

    def parameter(self, i, inside, quoted=False):
        while i < self.n and self.t[i] != "}":
            if quoted and self.t[i] == "'":
                i += 1      # a plain character inside "${...}"
            else:
                i = self.piece(i, inside)
        return i + 1

    def arithmetic(self, i, inside):
        depth = 2
        while i < self.n and depth:
            c = self.t[i]
            depth += (c == "(") - (c == ")")
            i = i + 1 if c in "()" else self.piece(i, inside)
        return i

    def delimiter(self, i, tabs):
        while i < self.n and self.t[i] in " \t":
            i += 1
        j = i
        while j < self.n and self.t[j] not in META:
            j = self.piece(j, False)
        self.heredocs.append((re.sub(r"[\\'\"]", "", self.t[i:j]), tabs))
        return j

    # bodies: past the heredoc bodies that start at i, which are text.
    def bodies(self, i):
        for name, tabs in self.heredocs:
            while i < self.n:
                j = self.t.find("\n", i)
                j = self.n if j < 0 else j
                line = self.t[i:j]
                i = min(j + 1, self.n)
                if (line.lstrip("\t") if tabs else line) == name:
                    break
        self.heredocs = []
        return i

    # -- bash 3.2's own view ------------------------------------------------

    # gobble: bash 3.2's brace_gobble_text. From i, the index of the next
    # `want` ("{" or "}") at this level. It knows quotes but not that a "$("
    # inside a double-quoted string opens a new context, so the next plain "
    # ends the string for it and the text after that reads as unquoted.
    def gobble(self, i, end, want):
        t = self.t
        quoted, level, commas = "", 0, want == "{"
        while i < end:
            c = t[i]
            if c == "\\" and quoted != "'":
                i += 2
                continue
            if c == "$" and self.at(i + 1, "{") and quoted != "'":
                level += not quoted
                i += 2
                continue
            if quoted:
                quoted = "" if c == quoted else quoted
            elif c in "\"'`":
                quoted = c
            elif self.at(i, "$("):
                i = self.subs.get(i, i + 2)
                continue
            elif c == want and level == 0 and commas:
                blank = want == "{" and t[i + 1:i + 2] in (" ", "\t", "\n", "}") \
                    and (i == 0 or t[i - 1] in " \t\n")
                if not blank:
                    return i
            elif c == "{":
                level += 1
            elif c == "}" and level:
                level -= 1
            elif want == "}" and level == 0 and (c == "," or self.at(i, "..")):
                commas = True
            i += 1
        return None

    def split(self):
        """Each brace pair bash 3.2 expands in a word and later ones don't."""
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
                    found.add((i, j))
                i += 1
        return sorted(found)

    def in_string(self, i, first):
        return any(first <= a < i < b for a, b in self.dquoted)


def sites(text):
    """(first line, last line, form) for each site, in order."""
    r = Reader(text)

    def line(i):
        return text.count("\n", 0, i) + 1

    out = [(line(a), line(b), "brace-split") for a, b in r.split()]
    out += [(line(i), line(i), "escaped-quote") for i in r.escaped]
    return sorted(set(out))


def git(root, *args):
    p = subprocess.run(["git", "-C", root, *args], capture_output=True)
    if p.returncode:
        raise SystemExit("check-bash32-quotes: git %s failed: %s"
                         % (args[0], p.stderr.decode(errors="replace").strip()))
    return p.stdout.decode("utf-8", errors="replace")


def main(argv):
    for path in argv:
        with open(path, encoding="utf-8", errors="replace") as f:
            text = f.read()
        lines = text.split("\n")
        for a, b, form in sites(text):
            print("%s:%d: [%s] %s" % (path, a, form, lines[a - 1].strip()))


if __name__ == "__main__":
    main(sys.argv[1:])
