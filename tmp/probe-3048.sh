#!/bin/bash
# Throwaway evidence script, never merged.
# probe-3048.sh checks <base>      the six checks, old and new, unchanged and mutated
# probe-3048.sh tar <seconds>      a time-limited loop over the old tar pipe, then the new form
# probe-3048.sh suites <suite>...  the named suites side by side, bash meaning /bin/bash
set -uo pipefail
ROOT=$(pwd -P)
W=$(mktemp -d "${TMPDIR:-/tmp}/probe.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT
mkdir "$W/shim" && ln -s /bin/bash "$W/shim/bash"
export PATH="$W/shim:$PATH"
echo "bash: $(bash -c 'echo $BASH_VERSION') tar: $(tar --version 2>&1 | head -1)"

PET=skills/coordinate/scripts/panel-evidence_test.sh
PE=skills/coordinate/scripts/panel-evidence.sh
XT=skills/execute/scripts/print-exit_test.sh
X=skills/execute/scripts/print-exit.sh

# mutate <file> <from> <to> <count>: replace exactly <count> occurrences.
mutate() {
    python3 - "$@" <<'EOF'
import sys
path, a, b, n = sys.argv[1:]
s = open(path).read()
if s.count(a) != int(n):
    sys.exit("mutate: %s holds %d of [%s], want %s" % (path, s.count(a), a, n))
open(path, "w").write(s.replace(a, b))
EOF
}

# tree <old|new>: a fresh copy of the two script folders' tree in $W/tree.
tree() {
    rm -rf "$W/tree"
    mkdir "$W/tree"
    git archive -o "$W/a.tar" HEAD skills scripts || exit 1
    tar -xf "$W/a.tar" -C "$W/tree" || exit 1
    if [ "$1" = old ]; then
        git show "$BASE:$PET" > "$W/tree/$PET" || exit 1
        git show "$BASE:$XT" > "$W/tree/$XT" || exit 1
    fi
}

# show <label> <suite>: run it; print the totals and each failing check's name.
show() {
    (cd "$W/tree" && bash "$2") > "$W/log" 2>&1
    echo "[$1] exit $? -- $(tail -1 "$W/log")"
    grep '^FAIL' "$W/log" | sed 's/^/      /'
}

checks() {
    BASE=$1
    local v
    for v in old new; do
        echo "== $v tests =="
        tree $v
        show "$v, unchanged: panel-evidence" $PET
        show "$v, unchanged: print-exit" $XT

        tree $v
        mutate "$W/tree/$PET" 'array: shape" "malformed shape 0"' 'array: shape" "malformed CHANGED 0"' 2 || exit 1
        mutate "$W/tree/$PET" 'not a string: shape" "malformed shape 0"' 'not a string: shape" "malformed CHANGED 0"' 1 || exit 1
        show "$v, expected answer changed: panel-evidence" $PET
        mutate "$W/tree/$XT" 'pr=$URL2 waiting=predecessor"
done' 'pr=$URL2 waiting=CHANGED"
done' 1 || exit 1
        show "$v, expected answer changed: print-exit" $XT

        tree $v
        mutate "$W/tree/$PE" '       or ($o.seats | type) != "array"
' '' 1 || exit 1
        show "$v, seats-array rule removed: panel-evidence" $PET
        tree $v
        mutate "$W/tree/$PE" '([.seat, .model, .run, .verdict] | map(type == "string") | all)' 'true' 1 || exit 1
        show "$v, string-field rule removed: panel-evidence" $PET
        tree $v
        grep -n '^RE_RESUME=' "$W/tree/$X"
        sed "s|^RE_RESUME=.*|RE_RESUME='^.*\$'|" "$W/tree/$X" > "$W/x" && cat "$W/x" > "$W/tree/$X"
        grep -n '^RE_RESUME=' "$W/tree/$X"
        show "$v, resume pattern removed: print-exit" $XT
    done
}

# old_pipe <pathspec>: the copy as it was written, from the tree to $W/c.
old_pipe() {
    (cd "$ROOT" && git ls-files -co --exclude-standard -z -- "$1" | tar -cf - --null -T -) \
        | tar -xf - -C "$W/c"
}
new_file() {
    (cd "$ROOT" && git ls-files -co --exclude-standard -z -- "$1" | tar -cf - --null -T -) > "$W/c.tar" \
        && tar -xf "$W/c.tar" -C "$W/c"
}
loop() { # loop <label> <function> <pathspec> <seconds>
    local n=0 bad=0 end=$((SECONDS + $4))
    while [ $SECONDS -lt $end ]; do
        rm -rf "$W/c"
        mkdir "$W/c"
        "$2" "$3" 2>> "$W/tar.err" || bad=$((bad + 1))
        n=$((n + 1))
    done
    echo "tar loop, $1 on [$3]: $n rounds, $bad failed"
}

case "$1" in
    checks) checks "$2" ;;
    tar)
        : > "$W/tar.err"
        loop "old pipe" old_pipe skills/coordinate "$2"
        loop "old pipe" old_pipe . "$2"
        echo "stderr:"; sort "$W/tar.err" | uniq -c
        : > "$W/tar.err"
        loop "archive file" new_file skills/coordinate 15
        echo "stderr:"; sort "$W/tar.err" | uniq -c
        ;;
    suites)
        shift
        i=0
        for s in "$@"; do
            i=$((i + 1))
            (t=$SECONDS; bash "$s" > "$W/$i.log" 2>&1 < /dev/null; echo "$? $((SECONDS - t))" > "$W/$i.rc") &
        done
        wait
        i=0 rc=0
        for s in "$@"; do
            i=$((i + 1))
            read -r r secs < "$W/$i.rc"
            echo "SUITE $s: exit $r, ${secs}s -- $(tail -1 "$W/$i.log")"
            [ "$r" = 0 ] || { rc=1; grep -A6 '^FAIL' "$W/$i.log" | head -80; tail -20 "$W/$i.log"; }
        done
        exit $rc
        ;;
esac
