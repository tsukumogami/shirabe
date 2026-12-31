#!/usr/bin/env bash
# install_test.sh -- install.sh, the script README.md's `curl | bash` runs.
#
# Every case runs the real install.sh in a throwaway HOME. Stand-ins take the
# place of two programs: `curl`, which serves files from a folder here, writes
# down every address it is asked for and never opens a connection, and `uname`.
# The release programs are small scripts that print a version. So nothing here
# shows that the real addresses answer: scripts/ci/install-trial.sh does that.
#
# install.sh runs under dash, a plain POSIX shell, unless a case says bash.
# bash fills in SHELL by itself when it is unset, and dash doesn't.
#
# Usage: bash scripts/install_test.sh
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
INSTALL="$ROOT/install.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/install-test.XXXXXX") || exit 1
trap 'case "$T" in */install-test.*) rm -rf "$T" ;; esac' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

if ! command -v dash >/dev/null 2>&1; then
    echo "FAIL install_test.sh needs dash and there is none on PATH" >&2
    exit 1
fi

# --- stand-ins ---------------------------------------------------------------

mkdir -p "$T/bin" "$T/site" "$T/tmp" || exit 1
cat > "$T/bin/curl" <<'STANDIN'
#!/bin/sh
# Serves $STANDIN_SITE/<tag>/<file>, and $STANDIN_SITE/latest/<file> for the
# newest release. A file that isn't there is a 404, as curl -f reports it.
out="" url="" fail=""
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out=$2; shift ;;
        -*f*) fail=1 ;;
        https://*) url=$1 ;;
    esac
    shift
done
printf '%s\n' "$url" >> "$STANDIN_LOG"
base=https://github.com/tsukumogami/shirabe/releases
case "$url" in
    https://api.github.com/repos/tsukumogami/shirabe/releases/latest)
        printf '  "tag_name": "v0.86.0",\n'
        exit 0 ;;
    "$base"/latest/download/*) file=$STANDIN_SITE/latest/${url##*/} ;;
    "$base"/download/*/*) file=$STANDIN_SITE/${url#"$base"/download/} ;;
    *) echo "stand-in curl: unexpected address: $url" >&2; exit 99 ;;
esac
if [ ! -f "$file" ]; then
    [ -n "$fail" ] || { echo "Not Found" > "$out"; exit 0; }
    echo "curl: (22) The requested URL returned error: 404" >&2
    exit 22
fi
cat "$file" > "$out"
[ -z "${STANDIN_KILL:-}" ] || kill -s "$STANDIN_KILL" "$PPID"
STANDIN
# dash with INT at its default. A suite started in the background can come with
# INT ignored, and then no shell under it can trap INT.
cat > "$T/bin/dash-default-int" <<'STANDIN'
#!/usr/bin/env perl
$SIG{INT} = 'DEFAULT';
exec 'dash', @ARGV or die "dash can't be started: $!\n";
STANDIN
cat > "$T/bin/uname" <<'STANDIN'
#!/bin/sh
case "${1-}" in
    -m) echo "${STANDIN_ARCH:-x86_64}" ;;
    *) echo "${STANDIN_OS:-Linux}" ;;
esac
STANDIN
chmod 0755 "$T/bin/curl" "$T/bin/uname" "$T/bin/dash-default-int" || exit 1
RUN_PATH="$T/bin:$PATH"

# No case may reach the real curl.
if [ "$(PATH=$RUN_PATH command -v curl)" != "$T/bin/curl" ]; then
    echo "FAIL the stand-in curl isn't the first one on PATH; nothing was run" >&2
    exit 1
fi

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

# checksums <folder>: write checksums.txt for every program in the folder.
checksums() {
    local f
    for f in "$1"/shirabe-*; do
        printf '%s  %s\n' "$(sha256 "$f")" "${f##*/}"
    done > "$1/checksums.txt"
}

# release <folder under the site> <the line the program prints for --version>
release() {
    local dir="$T/site/$1" platform
    mkdir -p "$dir" || exit 1
    for platform in linux-amd64 darwin-arm64; do
        printf '#!/bin/sh\necho "%s"\necho "milestone statuses table version 1"\n' \
            "$2" > "$dir/shirabe-$platform"
    done
    checksums "$dir"
}

release v0.80.0 "shirabe v0.80.0"
release v0.86.0 "shirabe v0.86.0"
release latest "shirabe v0.86.0"

# --- running install.sh ------------------------------------------------------

N=0
OLD="the program that was here before"

# fresh: a new HOME, with a program already installed in it.
fresh() {
    N=$((N + 1))
    CASE_HOME="$T/home-$N"
    BIN="$CASE_HOME/.shirabe/bin"
    LOG="$T/log-$N"
    mkdir -p "$BIN" || exit 1
    printf '%s\n' "$OLD" > "$BIN/shirabe"
    : > "$LOG"
}

# run <shell> <VAR=value or -> [install.sh argument]...
# Sets RC, ERR (stderr), OUT (stdout, then stderr) and ASKED (the addresses
# asked for). SHELL is unset unless the second argument sets it. The script
# comes in on stdin, from $SCRIPT.
SCRIPT=$INSTALL
run() {
    local sh="$1" setting="$2"
    shift 2
    [ "$setting" = - ] && setting="UNUSED="
    OUT=$(env -i PATH="$RUN_PATH" HOME="$CASE_HOME" TMPDIR="$T/tmp" \
        STANDIN_SITE="$T/site" STANDIN_LOG="$LOG" "$setting" \
        "$sh" -s -- "$@" < "$SCRIPT" 2>"$T/err")
    RC=$?
    ERR=$(cat "$T/err")
    OUT="$OUT
$ERR"
    ASKED=$(cat "$LOG")
}

says() { case "$OUT" in *"$1"*) return 0 ;; esac; return 1; }
errs() { case "$ERR" in *"$1"*) return 0 ;; esac; return 1; }
asked_for() { case "$ASKED" in *"$1"*) return 0 ;; esac; return 1; }
installed() { "$BIN/shirabe" --version 2>/dev/null </dev/null | sed -n 1p; }
seen() { printf 'rc=%s asked=[%s] out=[%s]' "$RC" "$ASKED" "$OUT"; }

# files: every path under ~/.shirabe, hidden ones too, on one line.
files() { (cd "$CASE_HOME/.shirabe" && find . | LC_ALL=C sort | tr '\n' ' '); }

# unchanged: the earlier program is as it was, and nothing was added.
unchanged() {
    [ "$(cat "$BIN/shirabe")" = "$OLD" ] && [ "$(files)" = ". ./bin ./bin/shirabe " ]
}

# complete <the first line the program prints>: install.sh ended well, the
# program is in place with its env file, and nothing else was left there.
complete() {
    [ "$RC" = 0 ] && [ "$(installed)" = "$1" ] \
        && [ "$(files)" = ". ./bin ./bin/shirabe ./env " ]
}

# refused <name> <exit code> <text the message on stderr has>
refused() {
    if [ "$RC" = "$2" ] && errs "$3" && unchanged; then
        ok "$1"
    else
        bad "$1" "want rc=$2, [$3] on stderr and the earlier program unchanged; $(seen)"
    fi
}

# --- SHELL -------------------------------------------------------------------

by_hand() {
    if [ "$RC" != 0 ]; then
        bad "$1" "install.sh ends with an error when SHELL isn't set; $(seen)"
    elif says "SHELL isn't set" && says ". \"$CASE_HOME/.shirabe/env\"" \
        && complete "shirabe v0.86.0"; then
        ok "$1"
    else
        bad "$1" "want the program installed and the line to add; $(seen)"
    fi
}

fresh; run dash -
by_hand "SHELL unset: exit 0, and the line to add by hand"

fresh; run dash SHELL=
by_hand "SHELL empty: the same as unset"

fresh; run dash SHELL=/usr/bin/fish
if [ "$RC" = 0 ] && says "Unknown shell: fish" && says ". \"$CASE_HOME/.shirabe/env\""; then
    ok "an unknown shell: named, and the line to add by hand"
else
    bad "an unknown shell: named, and the line to add by hand" "$(seen)"
fi

fresh; run dash SHELL=/bin/zsh
if [ "$RC" = 0 ] && grep -qF "$CASE_HOME/.shirabe/env" "$CASE_HOME/.zshenv"; then
    ok "zsh: .zshenv loads the env file"
else
    bad "zsh: .zshenv loads the env file" "$(seen)"
fi

# --- the newest release ------------------------------------------------------

fresh; run dash SHELL=/bin/bash
if complete "shirabe v0.86.0" && says "shirabe v0.86.0 installed to $BIN/shirabe"; then
    ok "no version: installs the newest release and prints its version"
else
    bad "no version: installs the newest release and prints its version" "$(seen)"
fi
if [ -n "$ASKED" ] && ! asked_for api.github.com; then
    ok "no version: no request to api.github.com"
else
    bad "no version: no request to api.github.com" "$(seen)"
fi

fresh; run dash GITHUB_TOKEN=not-a-token
if [ "$RC" = 0 ] && ! asked_for api.github.com; then
    ok "GITHUB_TOKEN set: still no request to api.github.com"
else
    bad "GITHUB_TOKEN set: still no request to api.github.com" "$(seen)"
fi

fresh; run "$BASH" SHELL=/bin/bash
if complete "shirabe v0.86.0" \
    && grep -qF "$CASE_HOME/.shirabe/env" "$CASE_HOME/.bash_profile"; then
    ok "piped into bash, as README.md does: installed, and .bash_profile loads the env file"
else
    bad "piped into bash, as README.md does: installed, and .bash_profile loads the env file" "$(seen)"
fi

fresh; run dash SHELL=/bin/bash --no-modify-path
if [ "$RC" = 0 ] && says ". \"$CASE_HOME/.shirabe/env\"" && [ ! -e "$CASE_HOME/.bash_profile" ]; then
    ok "--no-modify-path: no shell file is written, and the line is printed"
else
    bad "--no-modify-path: no shell file is written, and the line is printed" "$(seen)"
fi

N_DARWIN="macOS on arm64: asks for that program"
fresh
OUT=$(env -i PATH="$RUN_PATH" HOME="$CASE_HOME" TMPDIR="$T/tmp" STANDIN_SITE="$T/site" \
    STANDIN_LOG="$LOG" SHELL=/bin/zsh STANDIN_OS=Darwin STANDIN_ARCH=arm64 dash "$INSTALL" 2>&1)
RC=$?
ASKED=$(cat "$LOG")
if [ "$RC" = 0 ] && asked_for /shirabe-darwin-arm64; then
    ok "$N_DARWIN"
else
    bad "$N_DARWIN" "$(seen)"
fi

# --- a named version ---------------------------------------------------------

for version in 0.80.0 v0.80.0; do
    fresh; run dash SHELL=/bin/bash "--version=$version"
    if complete "shirabe v0.80.0" \
        && says "shirabe v0.80.0 installed to $BIN/shirabe" \
        && asked_for "/releases/download/v0.80.0/shirabe-linux-amd64" \
        && asked_for "/releases/download/v0.80.0/checksums.txt"; then
        ok "--version=$version: installs that release"
    else
        bad "--version=$version: installs that release" "$(seen)"
    fi
    if [ -n "$ASKED" ] && ! asked_for latest; then
        ok "--version=$version: no request for the newest release"
    else
        bad "--version=$version: no request for the newest release" "$(seen)"
    fi
done

fresh; run "$BASH" SHELL=/bin/bash --version=0.80.0
if complete "shirabe v0.80.0"; then
    ok "piped into bash with --version=0.80.0: installs that release"
else
    bad "piped into bash with --version=0.80.0: installs that release" "$(seen)"
fi

fresh; run dash - --version=0.99.0
refused "a release that doesn't exist: an error that names the version" 1 "of shirabe v0.99.0"

# --- failed and wrong downloads ----------------------------------------------

release v1.0.1 "shirabe v1.0.1"
rm "$T/site/v1.0.1/checksums.txt"
fresh; run dash - --version=1.0.1
refused "checksums.txt can't be downloaded: an error that names it" 1 "could not download checksums.txt"

release v1.0.2 "shirabe v1.0.2"
printf '# changed after the checksum was taken\n' >> "$T/site/v1.0.2/shirabe-linux-amd64"
fresh; run dash - --version=1.0.2
refused "a wrong checksum: refused" 1 "doesn't match"

release v1.0.3 "shirabe v1.0.3"
printf '%s  shirabe-other-platform\n' 0000 > "$T/site/v1.0.3/checksums.txt"
fresh; run dash - --version=1.0.3
refused "no checksum listed for the program: refused" 1 "could not find checksum"

mv "$T/site/latest" "$T/site/latest-away" || exit 1
cp -R "$T/site/v1.0.2" "$T/site/latest" || exit 1
fresh; run dash -
refused "a wrong checksum, no version named: says to run it again" 1 "Run the script again"
rm -r "$T/site/latest" || exit 1

# stopped <name> <exit code>
stopped() {
    if [ "$RC" = "$2" ] && unchanged; then
        ok "$1"
    else
        bad "$1" "want rc=$2 and nothing changed; $(files) $(seen)"
    fi
}

fresh; run dash STANDIN_KILL=TERM --version=0.80.0
stopped "ended by a signal during the download: nothing is changed or left" 143

fresh; run dash-default-int STANDIN_KILL=INT --version=0.80.0
stopped "Ctrl-C during the download: nothing is changed or left" 130

fresh; run dash -
refused "the newest release can't be downloaded: an error that says so" 1 "newest release"
mv "$T/site/latest-away" "$T/site/latest" || exit 1

# --- the version the program reports -----------------------------------------

release v1.1.0 "shirabe v1.1.1"
fresh; run dash - --version=1.1.0
refused "the program reports another version: an error that names both" 1 "v1.1.1"
if errs "asked for shirabe v1.1.0"; then
    ok "the program reports another version: the one asked for is named too"
else
    bad "the program reports another version: the one asked for is named too" "$(seen)"
fi

release v1.2.0 "unused"
printf '#!/no/such/interpreter\n' > "$T/site/v1.2.0/shirabe-linux-amd64"
checksums "$T/site/v1.2.0"
fresh; run dash - --version=1.2.0
refused "the program can't start: refused" 1 "can't run"

# What a Linux program does where the system's C library is too old for it.
printf '#!/bin/sh\necho "libc.so.6: version not found" >&2\nexit 1\n' > "$T/site/v1.2.0/shirabe-linux-amd64"
checksums "$T/site/v1.2.0"
fresh; run dash - --version=1.2.0
refused "the program stops with exit 1 and no version: refused" 1 "can't run"
if errs "libc.so.6: version not found"; then
    ok "the program stops with exit 1 and no version: its own error is shown"
else
    bad "the program stops with exit 1 and no version: its own error is shown" "$(seen)"
fi

release v1.3.0 "something else"
fresh; run dash - --version=1.3.0
if complete "something else" && says "Installed shirabe v1.3.0 to $BIN/shirabe, but its version couldn't be read"; then
    ok "no readable version, one named: installed, and the output says so"
else
    bad "no readable version, one named: installed, and the output says so" "$(seen)"
fi

release v1.4.0 "shirabe v1.4.0"
printf 'exit 3\n' >> "$T/site/v1.4.0/shirabe-linux-amd64"
checksums "$T/site/v1.4.0"
fresh; run dash - --version=1.4.0
if complete "shirabe v1.4.0" && says "its version couldn't be read"; then
    ok "a version with exit 3: installed, and the version isn't trusted"
else
    bad "a version with exit 3: installed, and the version isn't trusted" "$(seen)"
fi

release v1.6.0 "shirabe v1.6.0"
printf 'kill -s KILL $$\n' >> "$T/site/v1.6.0/shirabe-linux-amd64"
checksums "$T/site/v1.6.0"
fresh; run dash - --version=1.6.0
refused "the right version, then ended by a signal: refused" 1 "can't run"

# A program that inherited stdin would eat whatever follows the script there.
release v1.5.0 "unused"
printf '#!/bin/sh\ncat >/dev/null\necho "shirabe v1.5.0"\n' > "$T/site/v1.5.0/shirabe-linux-amd64"
checksums "$T/site/v1.5.0"
SCRIPT="$T/install-and-more"
{ cat "$INSTALL"; echo 'echo "the line after the script ran"'; } > "$SCRIPT"
fresh; run "$BASH" - --version=1.5.0
if complete "shirabe v1.5.0" && says "the line after the script ran"; then
    ok "a program that reads all of stdin: installed, and it gets none of the script's"
else
    bad "a program that reads all of stdin: installed, and it gets none of the script's" "$(seen)"
fi
SCRIPT=$INSTALL

mv "$T/site/latest" "$T/site/latest-away" || exit 1
release latest "something else"
fresh; run dash -
if complete "something else" && says "its version couldn't be read"; then
    ok "no readable version, none named: installed, and the output says so"
else
    bad "no readable version, none named: installed, and the output says so" "$(seen)"
fi
rm -r "$T/site/latest" || exit 1
mv "$T/site/latest-away" "$T/site/latest" || exit 1

# --- where it installs, and files it can't write ------------------------------

fresh; run dash "INSTALL_DIR=$CASE_HOME/my tools/bin" --no-modify-path
if [ "$RC" = 0 ] && [ -x "$CASE_HOME/my tools/bin/shirabe" ] \
    && [ "$(sh -c '. "$1" && command -v shirabe' sh "$CASE_HOME/my tools/env")" = "$CASE_HOME/my tools/bin/shirabe" ]; then
    ok "INSTALL_DIR with a space: installed there, and its env file finds the program"
else
    bad "INSTALL_DIR with a space: installed there, and its env file finds the program" "$(seen)"
fi

fresh
mkdir "$BIN/../env" || exit 1
run dash SHELL=/bin/zsh
if [ "$RC" = 0 ] && [ "$(installed)" = "shirabe v0.86.0" ] && says "export PATH=\"$BIN:\$PATH\""; then
    ok "the env file can't be written: exit 0, and the PATH line to add"
else
    bad "the env file can't be written: exit 0, and the PATH line to add" "$(seen)"
fi

fresh
mkdir "$CASE_HOME/.zshenv" || exit 1
run dash SHELL=/bin/zsh
if complete "shirabe v0.86.0" && says "Could not write $CASE_HOME/.zshenv"; then
    ok "the shell config can't be written: exit 0, and the line to add"
else
    bad "the shell config can't be written: exit 0, and the line to add" "$(seen)"
fi

# --- arguments that are refused ----------------------------------------------

# argument <the text the message has> <argument>...
argument() {
    local want="$1"
    shift
    fresh; run dash - "$@"
    refused "[$*]: refused by name" 2 "$want"
    if [ -z "$ASKED" ]; then
        ok "[$*]: nothing is requested"
    else
        bad "[$*]: nothing is requested" "$(seen)"
    fi
}

argument "--verison=0.80.0" --verison=0.80.0
argument "0.80.0" 0.80.0
argument "--no-modify-paths" --no-modify-path --no-modify-paths
argument "--version=0.80.0" --version 0.80.0
argument "--version=0.80.0" --version
argument "--version=0.80.0" --version=
argument "latest" --version=latest
argument "0.80.0/../x" --version=0.80.0/../x
argument "vv0.80.0" --version=vv0.80.0

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
