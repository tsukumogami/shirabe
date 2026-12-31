#!/usr/bin/env bash
# install-trial_test.sh -- the verdicts of scripts/ci/install-trial.sh.
#
# Runs the trial with the real install.sh and stand-ins for `curl` and `gh`, so
# nothing is downloaded. The release programs are small scripts that print a
# version.
#
# Usage: bash scripts/ci/install-trial_test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd) || exit 1
TRIAL="$HERE/install-trial.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/trial-test.XXXXXX") || exit 1
trap 'case "$T" in */trial-test.*) rm -rf "$T" ;; esac' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

if ! command -v dash >/dev/null 2>&1; then
    echo "FAIL install-trial_test.sh needs dash and there is none on PATH" >&2
    exit 1
fi

mkdir -p "$T/bin" "$T/tmp" || exit 1

# gh: the n-th call prints line n of $STANDIN_NEWEST, the last line once they
# run out. A line `fail` is a failed read.
cat > "$T/bin/gh" <<'STANDIN'
#!/bin/sh
echo x >> "$STANDIN_CALLS"
n=$(wc -l < "$STANDIN_CALLS")
line=$(sed -n "$((n))p" "$STANDIN_NEWEST")
[ -n "$line" ] || line=$(sed -n '$p' "$STANDIN_NEWEST")
if [ "$line" = fail ]; then
    echo "gh: the release couldn't be read" >&2
    exit 1
fi
[ "$line" = none ] || echo "$line"
STANDIN

# curl: serves $STANDIN_SITE/<tag>/<file>; latest/ is the newest release.
cat > "$T/bin/curl" <<'STANDIN'
#!/bin/sh
out="" url=""
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out=$2; shift ;;
        https://*) url=$1 ;;
    esac
    shift
done
base=https://github.com/tsukumogami/shirabe/releases
case "$url" in
    "$base"/latest/download/*) file=$STANDIN_SITE/latest/${url##*/} ;;
    "$base"/download/*/*) file=$STANDIN_SITE/${url#"$base"/download/} ;;
    *) echo "stand-in curl: unexpected address: $url" >&2; exit 99 ;;
esac
if [ ! -f "$file" ]; then
    echo "curl: (22) The requested URL returned error: 404" >&2
    exit 22
fi
cat "$file" > "$out"
STANDIN
chmod 0755 "$T/bin/gh" "$T/bin/curl" || exit 1
RUN_PATH="$T/bin:$PATH"

# No case may reach the real programs.
if [ "$(PATH=$RUN_PATH command -v curl)" != "$T/bin/curl" ] \
    || [ "$(PATH=$RUN_PATH command -v gh)" != "$T/bin/gh" ]; then
    echo "FAIL a stand-in isn't the first one on PATH; nothing was run" >&2
    exit 1
fi

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

# release <site> <folder> <the line the program prints for --version>
release() {
    local dir="$T/$1/$2" platform
    mkdir -p "$dir" || exit 1
    for platform in linux-amd64 linux-arm64 darwin-amd64 darwin-arm64; do
        printf '#!/bin/sh\necho "%s"\necho "milestone statuses table version 1"\n' \
            "$3" > "$dir/shirabe-$platform"
        printf '%s  %s\n' "$(sha256 "$dir/shirabe-$platform")" "shirabe-$platform"
    done > "$dir/checksums.txt"
}

N=0
# run <site> <what gh prints, one word per call>...: sets RC and OUT.
run() {
    local site="$1"
    shift
    N=$((N + 1))
    printf '%s\n' "$@" > "$T/newest-$N"
    : > "$T/calls-$N"
    OUT=$(env -i PATH="$RUN_PATH" HOME="$T/no-home" TMPDIR="$T/tmp" GITHUB_ACTIONS=true \
        STANDIN_SITE="$T/$site" STANDIN_NEWEST="$T/newest-$N" STANDIN_CALLS="$T/calls-$N" \
        "$BASH" "$TRIAL" 2>&1)
    RC=$?
}

# expect <name> <exit code> <text>...: every text is in the output.
expect() {
    local name="$1" rc="$2" text
    shift 2
    if [ "$RC" != "$rc" ]; then
        bad "$name" "want rc=$rc; rc=$RC out=[$OUT]"
        return
    fi
    for text in "$@"; do
        case "$OUT" in
            *"$text"*) ;;
            *) bad "$name" "want [$text]; out=[$OUT]"; return ;;
        esac
    done
    ok "$name"
}

release good v0.80.0 "shirabe v0.80.0"
release good latest "shirabe v0.86.0"

run good v0.86.0
expect "both versions as asked for: passes and prints both pairs" 0 \
    "asked for v0.80.0, and the installed program reports v0.80.0" \
    "asked for v0.86.0, and the installed program reports v0.86.0"

release wrong v0.80.0 "shirabe v0.86.0"
release wrong latest "shirabe v0.86.0"
run wrong v0.86.0
expect "the named release gives another version: install.sh refuses it, and the trial fails" 1 \
    "asked for shirabe v0.80.0, but the program reports v0.86.0" \
    "FAILED: a named release: install.sh stopped with exit 1"

run good v0.87.0
expect "the newest install gives an older version: fails and names both" 1 \
    "asked for v0.87.0, and the installed program reports v0.86.0"

release silent v0.80.0 "shirabe v0.80.0"
release silent latest "something else"
run silent v0.86.0
expect "the installed program's version can't be read: fails" 1 \
    "the installed program's version couldn't be read"

run good fail
expect "the newest release can't be read: fails and names the read" 1 "gh release view failed"

run good none
expect "the read names no release: fails" 1 "named no newest release"

release gone v0.80.0 "shirabe v0.80.0"
run gone v0.86.0
expect "the newest download fails: fails, and no version is compared" 1 \
    "no version named: install.sh stopped with exit 1" "no version was compared"

release only-new latest "shirabe v0.86.0"
run only-new v0.86.0
expect "the named download fails: fails, and no version is compared" 1 \
    "a named release: install.sh stopped with exit 1" "no version was compared"

run good v0.85.0 v0.86.0 v0.86.0 v0.86.0
expect "a release comes out during the first try: tries again and passes" 0 \
    "v0.86.0 came out during try 1" "asked for v0.86.0, and the installed program reports v0.86.0"

run good v0.84.0 v0.85.0 v0.85.0 v0.86.0
expect "a release comes out during both tries: fails" 1 "during both tries"

OUT=$(env -i PATH="$RUN_PATH" HOME="$T/no-home" TMPDIR="$T/tmp" "$BASH" "$TRIAL" 2>&1)
RC=$?
expect "outside GitHub Actions: refuses to run" 2 "nothing was installed"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
