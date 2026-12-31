#!/usr/bin/env bash
# start-check-trial.sh -- does the start check's advice work as printed, on a
# host without tsuku?
#
# Usage: start-check-trial.sh
#
# With a new HOME and a PATH that holds neither tsuku, koto nor shirabe, it
#
#   1. runs scripts/skill-preflight.sh for a skill that needs koto and shirabe,
#      and reads one install command for each from the report;
#   2. runs those commands as they stand, which downloads and runs the two real
#      install scripts, and in the same shell runs the check again: it must
#      have nothing to say;
#   3. runs the check in a new shell, where both must be found off PATH, and
#      runs the lines printed there: again the check must have nothing to say.
#
# The commands are read from the report and never written here, so a report
# that stops giving one fails the trial.
#
# The commands run under `set -o pipefail`. Each pipes a download into bash, and
# without it a failed download could go unseen on a later try, when the env file
# of an earlier one is already there.
#
# It runs in GitHub Actions only, with CI set and GITHUB_ACTIONS=true, since it
# downloads and installs two programs. Elsewhere it skips itself.
# scripts/lib/preflight-report_test.sh holds the same steps with stand-ins for
# curl and the two install scripts.
#
# The commands fetch both install scripts from the main branches, so a change to
# install.sh in the same pull request is not tried here. And a script that is
# broken on koto's main fails this trial although nothing in this repository is
# wrong: when step 2 fails, look at koto's install.sh first.
#
# Exit codes: 0 every step held, 1 one didn't, 87 skipped outside GitHub Actions.
#
# bash 3.2 floor: the check and the printed commands run on /bin/bash with a PATH
# of their own, so on macOS every shell among them is the system's 3.2. The trial
# prints that version and stops on macOS when it is another one. Only this outer
# script runs on the runner's newer bash.

set -u

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd) || exit 1
# shellcheck source=scripts/lib/suite-skip.sh
. "$REPO/scripts/lib/suite-skip.sh" || exit 1

if [ -z "${CI:-}" ] || [ "${GITHUB_ACTIONS:-}" != true ]; then
    suite_skip "it downloads and installs koto and shirabe, so it runs in GitHub Actions only"
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/start-check-trial.XXXXXX") || exit 1
[ -n "$WORK" ] || exit 1
trap 'rm -rf "$WORK"' EXIT

# The folders every host has, and nothing a runner adds to PATH.
CLEANPATH="/usr/bin:/bin:/usr/sbin:/sbin"
BASH_BIN=/bin/bash

stop() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

# show <title> <file>
show() {
    printf -- '--- %s ---\n' "$1"
    cat "$2"
    printf -- '--- end ---\n'
}

# clean_shell <script> -- one new shell on the bare host. GITHUB_TOKEN is there
# for the install scripts, which ask GitHub for the newest release. The check
# gives a program 2 seconds to answer unless told otherwise, and the first start
# of a fresh download can take longer on a busy runner, so it gets 30 here.
clean_shell() {
    env -i HOME="$WORK/home" PATH="$CLEANPATH" SHELL=/bin/bash TMPDIR="$WORK/tmp" \
        GITHUB_TOKEN="${GITHUB_TOKEN:-}" CLAUDE_PLUGIN_ROOT="$WORK/plugin" \
        SHIRABE_PREFLIGHT_BUDGET=30 "$BASH_BIN" "$1"
}

# commands_of <report> -- the lines a report gives to run, without the indent.
commands_of() {
    sed -n 's/^  \([^ ]\)/\1/p' "$1"
}

# A plugin root with the check as committed and one skill that needs the two.
mkdir -p "$WORK/home" "$WORK/tmp" "$WORK/plugin/skills/trial" "$WORK/plugin/scripts" || exit 1
cp -R "$REPO/.claude-plugin" "$WORK/plugin/.claude-plugin" || exit 1
cp "$REPO/scripts/skill-preflight.sh" "$REPO/scripts/assert-koto-floor.sh" "$WORK/plugin/scripts/" || exit 1
cp -R "$REPO/scripts/lib" "$WORK/plugin/scripts/lib" || exit 1
printf '#schema\tskill-requires/v1\nkoto\t-\t-\talways\nshirabe\t-\t-\talways\n' \
    >"$WORK/plugin/skills/trial/requires.tsv" || exit 1

# An empty folder to work in: the check runs no program that lies below the
# folder it is started from, and HOME must not be there.
mkdir "$WORK/cwd" && cd "$WORK/cwd" || exit 1
printf '"%s" "%s/plugin/scripts/skill-preflight.sh" trial\n' "$BASH_BIN" "$WORK" >"$WORK/check.sh"

printf 'for tool in tsuku koto shirabe; do command -v "$tool"; done\ntrue\n' >"$WORK/bare.sh"
clean_shell "$WORK/bare.sh" >"$WORK/bare.txt" 2>&1 || stop "the bare shell did not start"
[ ! -s "$WORK/bare.txt" ] || stop "this host already has one of the tools: $(cat "$WORK/bare.txt")"

# Two shells matter: the one that runs the check, and the `bash` that a printed
# command pipes an install script into.
printf 'echo "$BASH_VERSION"\nbash -c '\''echo "$BASH_VERSION"'\''\n' >"$WORK/version.sh"
versions=$(clean_shell "$WORK/version.sh") || stop "the shell did not give its version"
check_bash=$(printf '%s\n' "$versions" | sed -n 1p)
piped_bash=$(printf '%s\n' "$versions" | sed -n 2p)
printf 'the check runs on bash %s, and "| bash" starts bash %s\n' "$check_bash" "$piped_bash"
if [ "$(uname -s)" = Darwin ]; then
    for version in "$check_bash" "$piped_bash"; do
        case "$version" in
            3.2.*) ;;
            *) stop "on macOS the trial has to run on bash 3.2, and a shell here is bash $version" ;;
        esac
    done
fi

# 1. Both missing.
clean_shell "$WORK/check.sh" >"$WORK/missing.txt" 2>&1
show "the report with both missing" "$WORK/missing.txt"
commands_of "$WORK/missing.txt" >"$WORK/install.txt"
[ "$(grep -c . "$WORK/install.txt")" = "2" ] ||
    stop "the report does not give one command for each of the two programs"
for tool in koto shirabe; do
    [ "$(grep -c "/$tool/" "$WORK/install.txt")" = "1" ] ||
        stop "no command in the report names $tool"
done

# then_check <commands> <report> <mark> -- a script that runs each printed
# command, writes the mark once all of them succeeded, and then runs the check in
# the same shell. A missing mark means a command failed; with the mark there, a
# failure is the check's own. pipefail makes a failed download fail its command.
then_check() {
    printf 'set -o pipefail\n'
    sed 's/$/ || exit 1/' "$1"
    printf ': >"%s" || exit 1\n' "$3"
    printf 'exec >"%s" 2>&1\n' "$2"
    cat "$WORK/check.sh"
}

# 2. The commands as printed, and the check in the same shell.
then_check "$WORK/install.txt" "$WORK/after.txt" "$WORK/installed" >"$WORK/install.sh"
# A download can fail for a moment, so the commands get three tries. The check
# gets one.
for try in 1 2 3; do
    clean_shell "$WORK/install.sh"
    rc=$?
    [ ! -e "$WORK/installed" ] || break
    printf 'try %s: a printed command failed\n' "$try" >&2
    [ "$try" = 3 ] || sleep 10
done
# Names only: they show whether an install script wrote a shell startup file.
ls -A "$WORK/home" >"$WORK/home.txt"
show "what is in HOME after the printed commands" "$WORK/home.txt"
[ -e "$WORK/installed" ] || stop "a printed command failed three times"
if [ "$rc" -ne 0 ]; then
    show "the check after the printed commands" "$WORK/after.txt"
    stop "the printed commands succeeded, but the check after them ended with exit $rc"
fi
if [ -s "$WORK/after.txt" ]; then
    show "the check after the printed commands" "$WORK/after.txt"
    stop "after the printed commands, the check still has something to say"
fi

# 3. A new shell: both there, neither on PATH.
clean_shell "$WORK/check.sh" >"$WORK/offpath.txt" 2>&1
show "the report in a new shell" "$WORK/offpath.txt"
commands_of "$WORK/offpath.txt" >"$WORK/remedy.txt"
[ "$(grep -c . "$WORK/remedy.txt")" = "2" ] ||
    stop "the new shell's report does not give one line for each of the two programs"
for tool in koto shirabe; do
    grep -qF "\$HOME/.$tool/env" "$WORK/remedy.txt" ||
        stop "the new shell's report does not name $tool's own env file"
done
then_check "$WORK/remedy.txt" "$WORK/loaded.txt" "$WORK/lines-ran" >"$WORK/load.sh"
clean_shell "$WORK/load.sh"
rc=$?
[ -e "$WORK/lines-ran" ] || stop "a line printed in the new shell failed"
if [ "$rc" -ne 0 ]; then
    show "the check after those lines" "$WORK/loaded.txt"
    stop "the lines printed in the new shell succeeded, but the check after them ended with exit $rc"
fi
if [ -s "$WORK/loaded.txt" ]; then
    show "the check after those lines" "$WORK/loaded.txt"
    stop "after the lines printed in the new shell, the check still has something to say"
fi

echo "PASS: the printed commands install koto and shirabe without tsuku, and the check finds both"
