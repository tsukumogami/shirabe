#!/usr/bin/env bash
# check-fault-reports.sh -- fail when a skill or a script outside /coordinate
# reads an issue or a comment in a place that
# scripts/fault-report/issue-readers.tsv doesn't list, or that the list says
# marks a fault report and doesn't, or when a place that starts work from an
# issue doesn't refuse a report nobody accepted.
#
# A fault report is a stranger's text (scripts/lib/fault-marking.sh). A place
# that hands an issue to a session without marking a report lets the session
# take that text for its task, so each new place has to be decided on.
#
# The list has one row per file and form of reading, tab-separated:
#
#   path      the file, from the repository's root
#   form      issue-view    gh issue view
#             issue-list    gh issue list
#             search-issues gh search issues, gh api search/issues
#             pr-comments   gh pr view with comments or reviews, --comments
#                           included, and gh api on a pull request's
#             api-issues    gh api on issues, a write with -X or --method apart
#             api-comments  gh api on an issue's comments
#             graphql       gh api graphql
#             verb          fault-report.sh issue, which marks
#             verb-work     the same with --for-work, which prints a report
#                           only once it is accepted
#             may-start     a call of fault_may_start, which a script asks
#                           before it starts work from an issue
#   count     how often the form stands in the file, so that one more read in
#             a listed file is decided on too
#   handling  marks         what a session gets of the text is marked: a script
#                           goes through scripts/lib/fault-marking.sh or the
#                           verb; prose names the verb and no raw read
#             none          no session gets any of the text
#             titles        a list that shows titles and no body or comment
#             shared        a script that a file under skills/coordinate/ runs
#                           or sources, which stays as it is; each caller
#                           outside marks what it prints of an issue
#             shared-none   such a script, and no session gets the text
#   callers   for a shared script, every file outside skills/coordinate/ that
#             names it, separated by commas; else `-`. With `shared` each is
#             <path>=marks, or <path>=mentions when it names the script and
#             hands none of its output on
#   work      what becomes of a report nobody accepted:
#             starts        work starts here, so the script asks
#                           fault_may_start and prints fault_refusal
#             starts:<c>    for a shared script, which can't refuse: every
#                           script among its callers, separated by commas, each
#                           refusing as above, or <path>=reads for one that
#                           starts no work
#             for-work      work that runs reads it here, through
#                           fault_for_work, fault_comment_for_work or
#                           --for-work, so such a report isn't handed on
#             reads         it is read, marked, and no work starts from it
#             -             no session gets the text and no work starts here
#   text      `-` when the reads ask for no title, body or comment, which is
#             checked. Else where the text goes and why no session reads it
#             there unmarked; for `marks` what is marked
#
# What is scanned: *.sh, *.py and *.md under skills/ (skills/coordinate/
# apart), scripts/, koto-templates/, references/, hooks/, agents/, commands/
# and .claude/shirabe-extensions/. Tests, their fixtures and evals aren't
# places a session reads from, and a *.local.md is one machine's own file,
# which no commit holds. The crates aren't scanned: what they read of an
# issue is its state, `shirabe fault-report accept` and `turn-down` apart, which
# show a text to whoever decides on it and mark it themselves. Comments in a
# script aren't commands.
#
# What it can't see: a command put together from variables, one that only a
# comment or a template's description in backquotes names, a file without one
# of these endings, a sentence that says to read an issue and names no command,
# whether the text column's reason is true, whether a place listed as only
# reading starts work, and whether a script that uses the marking or the
# refusal uses it on every path. A review reads the reason; the suites of the
# listed scripts plant a report for the paths.
#
# Usage: scripts/check-fault-reports.sh [--root <dir>] [--found]
#   --found  print what the scan finds (path, form, count, whether a title,
#            body or comment is asked for) and check nothing
# Exit codes: 0 the list holds, 1 it doesn't (one line each), 2 usage or a
# list that can't be read. Needs python3.
#
# bash 3.2 floor.

set -uo pipefail

ROOT=$(CDPATH='' cd "$(dirname "$0")/.." && pwd -P) || exit 2
MODE=check
while [ $# -gt 0 ]; do
    case "$1" in
        --root) [ $# -ge 2 ] && [ -d "$2" ] || { echo "check-fault-reports: --root needs a directory" >&2; exit 2; }
            ROOT=$2; shift 2 ;;
        --found) MODE=found; shift ;;
        *) echo "usage: check-fault-reports.sh [--root <dir>] [--found]" >&2; exit 2 ;;
    esac
done
command -v python3 >/dev/null || { echo "check-fault-reports: python3 is missing" >&2; exit 2; }

exec python3 - "$ROOT" "$MODE" <<'PY'
import os, re, sys

ROOT, MODE = sys.argv[1], sys.argv[2]
LIST = 'scripts/fault-report/issue-readers.tsv'
SHARED_BY = 'skills/coordinate/'
DIRS = ['skills', 'scripts', 'koto-templates', 'references', 'hooks', 'agents',
        'commands', '.claude/shirabe-extensions']
NOT_READ = {'evals', 'testdata', 'fixtures', 'tests', 'cases', 'node_modules', '__pycache__'}
# This check, the verb itself, the marking, which reads an issue only to compare
# and judge it, and a table that quotes lines of other files.
SELF = {'scripts/check-fault-reports.sh', 'scripts/fault-report.sh', 'scripts/lib/fault-marking.sh',
        'references/tool-diagnostic-discards.md'}
HANDLINGS = ('marks', 'none', 'titles', 'shared', 'shared-none')
FORMS = ('issue-view', 'issue-list', 'search-issues', 'pr-comments',
         'api-issues', 'api-comments', 'graphql', 'verb', 'verb-work', 'may-start')

# Between two words of a command: blanks in a shell, quotes and commas too in
# a Python argument list.
GAP = r'''(?:["']?\s*,\s*["']|\s+)'''
# gh, or one of the wrappers that put gh in front of what they are given.
# gh may be quoted or given with its folder; a path such as docs/gh isn't it.
GH = r'''(?:(?:(?<![\w/.-])|(?<=bin/))gh["']?|\b\w*gh_(?:read|get|call|json|try)(?:\s+(?!(?:issue|pr|api|search)\b)[^\s|;&]+)?)'''
# A word such as `failed` after the command makes it a message about it.
NOT_SAID = r'(?!\s+(?:\(|\S+\s+(?:failed|exited)\b|(?:failed|exited|returned|did|reads?|on|call|calls|and|or)\b))'
# Flags with their values, which gh takes before either word of a command.
# A bare value ends with a quote only before a blank, and none starts with one
# where a quoted value could stand: if a quote could be read in two ways, the
# time would double with each flag on the line.
BARE = r'''[^\s,|;&]*[^\s,|;&"'](?:["']+(?=\s))?'''
FLAGS = (r'''(?:-[\w-]+(?:=(?:''' + BARE + r'''|""|'')|''' + GAP
         + r'''(?!-|(?:issue|pr|search|view|list|ls|status|issues|prs)\b)'''
         + r'''(?:"[^"\n]*"|'[^'\n]*'|(?!["'])''' + BARE + '))?' + GAP + ')*')
CMD = re.compile(GH + GAP + FLAGS + r'(?:(issue)' + GAP + FLAGS + r'(view|list|ls|status)\b|(search)' + GAP + FLAGS
                 + r'(?:issues|prs)\b|(pr)' + GAP + FLAGS + r'(?:view|list|ls)\b)' + NOT_SAID)
# An API read is found by its path, whatever the function that is given it; a
# path that a colon follows stands in a message.
API = re.compile(r'''\bapi\s+(?:-[^|;&\n]*?\s)?graphql\b|(?<![\w.])(?:repos(?:itories)?/[^\s"'`]*?/(?:issues|pulls)\b|search/issues\b)(?:[^\s"'`:]|:(?![\s"'`]))*(?=[\s"'`]|$)''')
VERB = re.compile(r'''fault-report\.sh["']?\s+issue\b''')
TEXT = re.compile(r'\b(?:title|body|bodyText|bodyHTML|titleHTML|comments|reviews|latestReviews)\b')
MAY_START = re.compile(r'\bfault_may_start\b')
FOR_WORK = re.compile(r'\bfault_(?:comment_)?for_work\b')
# Asking whether a text is a report marks nothing yet.
MARKS = re.compile(r'\bfault_(?:mark|show|mark_text)\b|\$\{?FAULT_MARKING\b')


def read(path):
    with open(os.path.join(ROOT, path), encoding='utf-8', errors='replace') as f:
        return f.read()


def is_test(path):
    name = os.path.basename(path)
    return (re.search(r'(_test|-test|[-_]testlib|_helpers_test)\.(sh|py)$', name)
            or name.startswith('test_')
            or any(part in NOT_READ for part in path.split('/')[:-1]))


def files():
    out = []
    for d in DIRS:
        for base, dirs, names in os.walk(os.path.join(ROOT, d)):
            dirs.sort()
            for n in sorted(names):
                p = os.path.relpath(os.path.join(base, n), ROOT)
                if n.endswith(('.sh', '.py', '.md')) and not n.endswith('.local.md') and not is_test(p):
                    out.append(p)
    return sorted(set(out))


def lines_of(path):
    """The file's logical lines: continued ones joined, comments left out."""
    text = read(path)
    script = not path.endswith('.md')
    out, held = [], ''
    front = not script and text.startswith('---\n')
    for i, line in enumerate(text.split('\n')):
        if front and i and line.rstrip() == '---':
            front = False
        if not held and (script or front) and line.lstrip().startswith('#'):
            continue
        # In a template's front matter a command in backquotes is described.
        if front:
            line = re.sub(r'`[^`]*`', '', line)
        if line.endswith('\\'):
            held += line[:-1] + ' '
            continue
        out.append(held + line)
        held = ''
    if held:
        out.append(held)
    if path.endswith('.py'):
        return ['\n'.join(out)]
    return out


def command_end(s, start):
    """Where the command that starts here ends: the first ; | & or ) outside
    quotes, or the closing backquote of prose."""
    quote, i = '', start
    while i < len(s):
        c = s[i]
        if quote:
            if c == quote:
                quote = ''
        elif c in '"\'':
            # A quote straight after a word of prose is an apostrophe.
            if not (c == "'" and s[i - 1:i].isalnum()):
                quote = c
        elif c in ';|&)`':
            return i
        i += 1
    # An unclosed quote: the command began inside a string, so take the rest.
    return i


def query_asks(path):
    """Whether a GraphQL query in the file asks for text; yes when none is found."""
    text = '\n'.join(lines_of(path))
    seen = False
    for m in re.finditer(r'\bquery\b\s*\w*\s*[({]', text):
        depth, i, opened = 0, m.end() - 1, False
        while i < len(text):
            if text[i] == '{':
                depth, opened = depth + 1, True
            elif text[i] == '}':
                depth -= 1
                if opened and depth <= 0:
                    break
            i += 1
        seen = True
        if TEXT.search(text[m.start():i]):
            return True
    return not seen


def form_of(cmd, m):
    """The form of the command and whether it asks for text, or None."""
    if m.group(1):
        form = 'issue-view' if m.group(2) == 'view' else 'issue-list'
    elif m.group(3):
        form = 'search-issues'
    else:
        if not re.search(r'\b(?:comments|reviews|latestReviews)\b|\s-c\b', cmd):
            return None
        form = 'pr-comments'
    return form, asks_text(cmd)


def api_form(cmd, path_given, path):
    if 'graphql' in path_given:
        return 'graphql', query_asks(path)
    if re.search(r'(?:-X|--method)[\s=]*["\']?(?:POST|PATCH|PUT|DELETE)\b|\b(?:POST|PATCH|PUT|DELETE)\s+["\']?repos/', cmd):
        return None
    if path_given.startswith('search/'):
        form = 'search-issues'
    elif re.search(r'/pulls\b', path_given):
        if not re.search(r'/(?:comments|reviews)\b', path_given):
            return None
        form = 'pr-comments'
    elif re.search(r'/issues/(?:.*/)?comments\b', path_given):
        form = 'api-comments'
    else:
        form = 'api-issues'
    return form, asks_text(cmd)


def asks_text(cmd):
    # A filter decides what comes out; without one the fields asked for do.
    jq = re.search(r'''(?:--jq|-q)["']?[\s=,]+("(?:[^"\\]|\\.)*"|'[^']*'|\S+)''', cmd)
    js = re.search(r'''--json["']?[\s=,]+["']?([\w,]+)''', cmd)
    if jq and '$' not in jq.group(1):
        flt = jq.group(1).strip('"\'')
        return bool(TEXT.search(flt)) or flt in ('.', '.[]')
    return not js or bool(TEXT.search(js.group(1)))


def scan():
    """{(path, form): [count, asks for text, a body or a comment is asked for]}"""
    found = {}

    def add(path, form, asks, body):
        e = found.setdefault((path, form), [0, False, False])
        e[0] += 1
        e[1] = e[1] or asks
        e[2] = e[2] or body

    for path in FILES:
        if path.startswith(SHARED_BY) or path in SELF:
            continue
        for line in lines_of(path):
            for m in CMD.finditer(line):
                cmd = line[m.start():command_end(line, m.start())]
                got = form_of(cmd, m)
                if got:
                    add(path, got[0], got[1], bool(re.search(r'\b(?:body|comments)\b', cmd)))
            for m in API.finditer(line):
                before = max([0] + [x.end() for x in re.finditer(r'\$\(|[;|&]\s|\b(?:if|then|!)\s', line[:m.start()])])
                got = api_form(line[before:command_end(line, m.end())], m.group(0), path)
                if got:
                    add(path, got[0], got[1], True)
            for m in VERB.finditer(line):
                cmd = line[m.start():command_end(line, m.end())]
                add(path, 'verb-work' if re.search(r'\s--for-work\b', cmd) else 'verb', True, True)
            if not path.endswith('.md'):
                for _ in MAY_START.finditer(line):
                    add(path, 'may-start', False, False)
    return found


def names(path, script):
    """Whether the file names the script, comments in a script apart."""
    return any(re.search(r'(?<![\w.-])' + re.escape(os.path.basename(script)) + r'(?![\w.-])', l)
               for l in lines_of(path))


def run_by_coordinate(script):
    pat = re.compile(r'''/["']?''' + re.escape(os.path.basename(script)) + r'(?![\w.-])')
    return any(p.startswith(SHARED_BY) and any(pat.search(l) for l in lines_of(p))
               for p in FILES)


def marks(path, form='verb'):
    """Whether the file marks. A script that reads by itself has to use the
    library: naming the verb elsewhere marks nothing of what it read."""
    text = '\n'.join(lines_of(path))
    if form in ('verb', 'verb-work') and VERB.search(text):
        return True
    return (not path.endswith('.md') and 'lib/fault-marking.sh' in text
            and bool(MARKS.search(text)))


def uses_library(path, *calls):
    text = '\n'.join(lines_of(path))
    return not path.endswith('.md') and 'lib/fault-marking.sh' in text and all(c.search(text) for c in calls)


def refuses(path):
    return uses_library(path, MAY_START, re.compile(r'\bfault_refusal\b'))


FILES = files()
found = scan()
if MODE == 'found':
    for (path, form), (n, asks, _) in sorted(found.items()):
        print('%s\t%s\t%d\t%s' % (path, form, n, 'text' if asks else 'no-text'))
    sys.exit(0)

bad = []


def fail(where, what):
    bad.append('%s: %s' % (where, what))


rows = {}
try:
    raw = read(LIST).split('\n')
except OSError as e:
    print('check-fault-reports: %s' % e, file=sys.stderr)
    sys.exit(2)
for n, line in enumerate(raw, 1):
    if not line or line.startswith('#') or line.startswith('path\t'):
        continue
    f = line.split('\t')
    where = '%s:%d' % (LIST, n)
    if len(f) != 7 or not all(f) or not f[2].isdigit() or f[1] not in FORMS or f[3] not in HANDLINGS:
        print('check-fault-reports: %s: not a row of path, form, count, handling, callers, work and text'
              % where, file=sys.stderr)
        sys.exit(2)
    if (f[0], f[1]) in rows:
        fail(where, '%s has two rows for %s' % (f[0], f[1]))
    rows[(f[0], f[1])] = (where, int(f[2]), f[3], f[4], f[5], f[6])

for key in sorted(found):
    if key not in rows:
        fail(key[0], 'reads an issue or a comment (%s, %d found) and has no row in %s: mark what it '
             'hands to a session, through scripts/lib/fault-marking.sh or `fault-report.sh issue`, '
             'and add the row' % (key[1], found[key][0], LIST))

for key in sorted(found):
    if key in rows and key[1] == 'may-start' and rows[key][4] != 'starts':
        fail(rows[key][0], '%s asks before it starts work, so its row says starts' % key[0])

for key, (where, count, handling, callers, work, text) in sorted(rows.items()):
    path, form = key
    shared = handling.startswith('shared')
    if work == 'starts' and path in FILES and not refuses(path):
        fail(where, '%s starts work from an issue and doesn\'t refuse a report nobody accepted: ask '
             'fault_may_start first and print fault_refusal' % path)
        continue
    if key not in found:
        fail(where, '%s has no %s now: remove the row' % (path, form))
        continue
    if work.startswith('starts:') != shared and (shared or work.startswith('starts:')):
        if not shared:
            fail(where, 'only a shared script leaves the refusal to its callers')
        elif work != '-':
            fail(where, '%s is shared and can\'t refuse: its row says starts:<callers>, or - when no '
                 'script calls it' % path)
    elif not shared and work not in (('for-work', 'reads') if handling == 'marks' else ('starts', '-')):
        fail(where, '%s: a row that %s says %s' % (
            path, 'marks' if handling == 'marks' else 'marks nothing',
            'for-work or reads' if handling == 'marks' else 'starts or -'))
    if handling == 'marks' and (form == 'verb-work') != (work == 'for-work') and form in ('verb', 'verb-work'):
        fail(where, '%s: fault-report.sh issue is for work with --for-work and only then' % path)
    elif work == 'for-work' and form != 'verb-work' and not uses_library(path, FOR_WORK):
        fail(where, '%s is listed as handing a report to work only once it is accepted and doesn\'t' % path)
    n, asks, body = found[key]
    if n != count:
        fail(where, '%s has %s %d times and the row says %d: decide on what changed, then correct the count'
             % (path, form, n, count))
    if not shared and callers != '-':
        fail(where, 'only a shared script names callers')
    if form in ('verb', 'verb-work') and handling != 'marks':
        fail(where, 'fault-report.sh issue marks, so its row says marks')
    if handling == 'marks':
        if text == '-':
            fail(where, 'a place that marks says what it marks')
        if path.endswith('.md') and form not in ('verb', 'verb-work'):
            fail(where, '%s tells a session to read with %s, which marks nothing: name '
                 '`fault-report.sh issue` instead' % (path, form))
        elif not marks(path, form):
            fail(where, '%s is listed as marking and doesn\'t' % path)
        continue
    if asks and text == '-':
        fail(where, '%s asks for a title, a body or comments (%s): the row has to say where they go '
             'and why no session reads them there' % (path, form))
    if handling == 'titles' and (body or form not in ('issue-list', 'search-issues')):
        fail(where, '%s shows more than titles (%s)' % (path, form))
    if not shared:
        continue
    if not run_by_coordinate(path):
        fail(where, 'no file under %s runs or sources %s, so it isn\'t shared: it marks what it hands on itself'
             % (SHARED_BY, path))
    named = {}
    for c in ([] if callers == '-' else callers.split(',')):
        p, _, how = c.partition('=')
        named[p] = how
        if how not in (('marks', 'mentions') if handling == 'shared' else ('',)):
            fail(where, 'caller %s: a caller of a %s script is written %s' % (
                p, handling, '<path>=marks or <path>=mentions' if handling == 'shared' else '<path>'))
    real = [p for p in FILES if not p.startswith(SHARED_BY) and p != path and p not in SELF and names(p, path)]
    for p in real:
        if p not in named:
            fail(where, '%s names %s and isn\'t among the row\'s callers' % (p, path))
    for p, how in sorted(named.items()):
        if p not in real:
            fail(where, 'caller %s doesn\'t name %s' % (p, path))
        elif how == 'marks' and not marks(p):
            fail(where, 'caller %s hands on what %s prints and doesn\'t mark it' % (p, path))
    said = {}
    for c in (work[len('starts:'):].split(',') if work.startswith('starts:') else []):
        p, _, how = c.partition('=')
        said[p] = how
        if how not in ('', 'reads'):
            fail(where, 'caller %s: in the work column a caller is written <path> or <path>=reads' % p)
        if p not in real:
            fail(where, 'the work column names %s, which doesn\'t name %s' % (p, path))
        elif not how and not refuses(p):
            fail(where, 'caller %s starts work from an issue and doesn\'t refuse a report nobody accepted: '
                 'ask fault_may_start first and print fault_refusal' % p)
    for p in real:
        if not p.endswith('.md') and p not in said:
            fail(where, 'the work column doesn\'t say whether caller %s starts work' % p)

if bad:
    for b in bad:
        print('check-fault-reports: ' + b)
    sys.exit(1)
print('check-fault-reports: %d places in %d files, each listed' % (sum(v[0] for v in found.values()),
                                                                 len({k[0] for k in found})))
PY
