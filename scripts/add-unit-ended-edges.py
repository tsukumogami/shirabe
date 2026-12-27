#!/usr/bin/env python3
"""Give every non-terminal state of a worker template an edge to unit_ended.

Run it after adding a state to one of them, or after a merge brought states in;
scripts/unit-ended-edges_test.sh names a state that has no edge.

usage: python3 scripts/add-unit-ended-edges.py <template.md>...

Rewrites each file in place, and a rerun changes nothing. Export the template's
diagram afterwards.
"""
import re
import sys

DESC = """  UNIT_ENDED:
    description: >-
      Never set. The edge every state has to `unit_ended` asks for it, and every
      other conditional edge asks for its absence, so no run takes that edge by
      itself. Only a directed transition does (scripts/end-unit-run.sh). The
      pattern refuses any value but the empty one.
    pattern: '^$'
    default: ""
"""

# koto warns that no edge into this terminal writes `failure_reason`. The result
# carries its reason itself, so there is nothing for an edge to write.
TERMINAL = """
  # The unit this run was working on is over, landed another way or dropped, and
  # the run was still open. Every state above has an edge here that only
  # `koto next <run> --no-cleanup --to unit_ended` takes (scripts/end-unit-run.sh). It's a
  # failure, so a parent never takes the run for finished work.
  unit_ended:
    terminal: true
    failure: true
    result:
      outcome: unit-ended
      step: unit_ended
      reason: "the unit this run was working on is over"
"""

SECTION = """
## unit_ended

The unit this run was working on is over, so the run was ended where it stood.
Nothing is left to do here: the branch, the pull request and this session's
record stay as they are.
"""

SET = "          vars.UNIT_ENDED:\n            is_set: true\n"
UNSET = "          vars.UNIT_ENDED:\n            is_set: false\n"
EDGE = "      - target: unit_ended\n        when:\n" + SET


def indent(line):
    return len(line) - len(line.lstrip(" "))


def blank(line):
    s = line.strip()
    return not s or s.startswith("#")


def block_end(lines, start, depth, stop):
    """First index after start whose content is indented less than depth,
    with trailing blank and comment lines left to what follows."""
    end = start
    for i in range(start, stop):
        if blank(lines[i]):
            continue
        if indent(lines[i]) < depth:
            break
        end = i + 1
    return end


def past_comments(lines, i, depth, stop):
    """i moved past comments indented at least depth, which belong to the block
    that ends there."""
    while i < stop and lines[i].strip().startswith("#") and indent(lines[i]) >= depth:
        i += 1
    return i


def do_state(name, body):
    """body: the lines of one state, its key line first."""
    if any(re.match(r"    terminal: true\b", l) for l in body):
        return body
    at = [i for i, l in enumerate(body) if l.rstrip() == "    transitions:"]
    if len(at) != 1:
        sys.exit(f"{name}: expected one transitions: block, found {len(at)}")
    start = at[0] + 1
    end = block_end(body, start, 6, len(body))
    marks = [i for i in range(start, end) if re.match(r"      - ", body[i])]
    for i in marks:
        if not re.match(r"      - target: \w+\s*$", body[i]):
            sys.exit(f"{name}: unreadable edge {body[i]!r}")
    items = [(a, b) for a, b in zip(marks, marks[1:] + [end])]

    def when(a, b):
        w = [i for i in range(a, b) if body[i].rstrip() == "        when:"]
        return w[0] if w else None

    if any(body[a].strip() == "- target: unit_ended" for a, _ in items):
        others = [it for it in items if body[it[0]].strip() != "- target: unit_ended"]
        has_edge = True
    else:
        others, has_edge = items, False
    conditional = [it for it in others if when(*it) is not None]
    insert = []  # (index, text)
    for a, b in others:
        w = when(a, b)
        if w is None:
            # A state's only edge takes the condition. A fallback beside
            # conditional edges stays as it is.
            if not conditional:
                insert.append((a + 1, "        when:\n" + UNSET))
            continue
        e = block_end(body, w + 1, 10, b)
        if not any("vars.UNIT_ENDED:" in l for l in body[w:e]):
            insert.append((e, UNSET))
    if not has_edge:
        # The new edge goes last, above a fallback and the comment on it.
        falls = [a for a, b in others if when(a, b) is None] if conditional else []
        if falls:
            spot = falls[0]
            while body[spot - 1].strip().startswith("#") and indent(body[spot - 1]) < 8:
                spot -= 1
        else:
            spot = past_comments(body, end, 8, len(body))
        insert.append((spot, EDGE))
    # Stable by index: an edge's own condition is listed before the new edge.
    out, last = [], 0
    for i, text in sorted(insert, key=lambda p: p[0]):
        out += body[last:i]
        out += text.splitlines(True)
        last = i
    return out + body[last:]


def do_file(path):
    lines = open(path, encoding="utf-8").read().splitlines(True)
    fences = [i for i, l in enumerate(lines) if l.rstrip() == "---"]
    close = fences[1]
    states = next(i for i in range(close) if lines[i].rstrip() == "states:")
    variables = next(i for i in range(close) if lines[i].rstrip() == "variables:")
    head, mid, tail = lines[:states], lines[states + 1:close], lines[close:]

    if not any(l.rstrip() == "  UNIT_ENDED:" for l in head):
        e = block_end(head, variables + 1, 2, len(head))
        head[e:e] = DESC.splitlines(True)

    keys = [i for i, l in enumerate(mid) if re.match(r"  [a-z_][a-z_0-9]*:\s*$", l)]
    out = mid[: keys[0]]
    n = 0
    for a, b in zip(keys, keys[1:] + [len(mid)]):
        got = do_state(mid[a].strip(" :\n"), mid[a:b])
        n += got != mid[a:b]
        out += got
    if not any(l.rstrip() == "  unit_ended:" for l in out):
        while out and not out[-1].strip():
            out.pop()
        out += TERMINAL.splitlines(True)
    if not any(l.rstrip() == "## unit_ended" for l in tail):
        if not tail[-1].endswith("\n"):
            tail[-1] += "\n"
        tail += SECTION.splitlines(True)
    open(path, "w", encoding="utf-8").write("".join(head + ["states:\n"] + out + tail))
    print(f"{path}: {n} states changed")


if len(sys.argv) < 2:
    sys.exit("usage: python3 scripts/add-unit-ended-edges.py <template.md>...")
for p in sys.argv[1:]:
    do_file(p)
