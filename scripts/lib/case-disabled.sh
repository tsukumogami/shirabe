# case-disabled.sh -- how a suite turns off one case and says which issue
# owns it.
#
# A case that can't run until an issue is fixed (a race on loaded runners, a
# tool bug upstream) used to be skipped with a line each suite wrote its own
# way, which no launcher could count and nothing tied to the issue. Now the
# suite calls case_disabled, which prints one marker line every launcher
# counts in its `disabled` column (suite_run_disabled in
# scripts/lib/suite-run.sh), and scripts/check-disabled-cases.sh warns in CI
# once the named issue closes, so re-enabling the case is the fix.
#
# Source it; never run it:
#
#     . "$(dirname "$0")/<path to>/scripts/lib/case-disabled.sh" || exit 1
#
# It defines one function and changes no shell option.
#
# case_disabled <case-id> <issue-ref> <reason>
#     Prints exactly one line on stdout,
#         DISABLED <case-id>: <issue-ref> <reason>
#     and returns 0, so a suite can keep the case's body behind it:
#         if case_disabled 15 tsukumogami/shirabe#2546 "races on loaded runners"; then
#             :
#         else
#             ... the case ...
#         fi
#     <case-id> is one word with no blank or colon. <issue-ref> is `#<n>` or
#     `<owner>/<repo>#<n>`: <n> is digits with no leading zero, and owner and
#     repo start with a letter or digit and hold only letters, digits and
#     `. _ -`. Quote a `#<n>` ref, which the shell otherwise reads as a
#     comment. <reason> is the rest of the arguments, and must not be empty;
#     a newline in it becomes a space. Any other call prints why on stderr
#     and exits 1, ending the suite as a failure: a marker the closed-issue
#     check can't read is worse than none.
#
# Pass the ref as a literal. scripts/check-disabled-cases.sh reads each call
# from the source, not from the output, and fails one whose ref is computed.
#
# bash 3.2 floor: nothing here needs more.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    echo "case-disabled.sh is a library: source it from a suite" >&2
    exit 2
fi

# The ref grammar, which scripts/check-disabled-cases.sh holds the source to
# as well. Matched with [[ =~ ]] on the whole value, so a newline never gets
# a second line past it.
CASE_DISABLED_REF_RE='^([A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*)?#[1-9][0-9]*$'

case_disabled() {
    local id=${1-} ref=${2-} reason
    if [ "$#" -lt 3 ]; then
        echo "case_disabled: needs <case-id> <issue-ref> <reason>, got $# argument(s)" >&2
        exit 1
    fi
    shift 2
    reason=$(printf '%s' "$*" | tr '\n\r' '  ')
    case "$id" in
        ""|*[[:space:]:]*)
            echo "case_disabled: bad case id '$id': one word with no blank or colon" >&2
            exit 1 ;;
    esac
    if ! [[ $ref =~ $CASE_DISABLED_REF_RE ]]; then
        echo "case_disabled: bad issue ref '$ref' for case $id: write #<n> or <owner>/<repo>#<n>, <n> with no leading zero" >&2
        exit 1
    fi
    case "$reason" in
        *[![:space:]]*) ;;
        *)
            echo "case_disabled: case $id needs a reason" >&2
            exit 1 ;;
    esac
    printf 'DISABLED %s: %s %s\n' "$id" "$ref" "$reason"
    return 0
}
