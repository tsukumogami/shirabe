#!/usr/bin/env bash
# A koto stand-in for the `shirabe question` tests. It logs every call to
# $KOTO_STANDIN/log, one line of arguments per call, and answers from files
# under $KOTO_STANDIN, so a test can show which koto commands ran and serve
# the records a case needs without a koto store.
#
# Files a test may write under $KOTO_STANDIN (all optional):
#   version            the version `koto version` reports (default 0.65.0, the minimum)
#   fail               one line per call prefix that fails, e.g.
#                      "decisions content write", optionally followed by
#                      "|<code>|<error>", "|<field>" and "|<reason>"; a
#                      matching call prints a koto-shaped refusal and exits 2; the combined
#                      read (`decisions open --at ... --format v1`) prints
#                      koto's nested shape instead, without the field, and
#                      exits 1
#   fail-exit          the exit every refusal the stand-in prints gives
#                      instead of 2 (koto itself refuses with 4)
#   origin/<session>   the JSON `session origin <session>` prints
#   attempts/<session> the JSON `decisions attempts --in|--at <session>` prints
#   attempts-awaiting/<session> the same with --awaiting-review, when given
#                      (default: an origin of none, for any name but an
#                      anchor's `<name>-closed`, which koto holds only once
#                      the anchor closed: write its origin file; a test
#                      makes a name koto holds nothing for with a `fail`
#                      line of code decision_not_found)
#   status/<session>   the JSON `status <session>` prints (default: a
#                      running session, is_terminal false)
#   session-list.json  the JSON `session list` prints (default: [])
#   no-session         names koto holds no session or anchor for, one per line:
#                      `session reports` and `decisions open --at` refuse one
#                      as koto does
#   hierarchy/<name>   the JSON `session hierarchy --json <name>` prints
#                      (default: <name> alone, running)
#   workflows/<id>     the JSON `session workflows --harness-session <id>`
#                      prints (default: no anchor, no run, read whole)
#   context/<session>/<key> the bytes `context get -- <session> <key>`
#                      prints (default: a refusal, as for a missing key);
#                      `context list -- <session>` lists the keys written
#   context-list/<session> the bytes `context list` prints instead, for a
#                      reply that is not a list of keys
#   chain/<name>       the JSON `session chain --json <name>` prints
#                      (default: one stretch holding only <name>); a
#                      `fail` line makes it fail
#   anchors/<name>     made by `session anchor open`, which prints
#                      anchor=anchor-<harness id> and opened=new, or
#                      opened=continued when the file already exists;
#                      `session cleanup <name>` removes it
#   list/<session>     the JSON `decisions list <session>` prints (default:
#                      no decisions)
#   list-below/<session> the same with --below (default: no decisions)
#   open-person.json   the JSON `decisions open --person owner` prints
#   open-at.json       the JSON `decisions open --at <x>` prints
#   open-at/<x>        the same for one position, ahead of open-at.json
#   open-fleet.json    the JSON the combined read `decisions open --person
#                      owner --at <x> --format v1` prints (default: no
#                      items, no unread parts)
#   open-fleet/<x>     the same for one position, ahead of open-fleet.json
#   history/<key>      the JSON `decisions history <identity>` prints
#   history-after/<key> the same once `decisions answer` has been called
#   content/<key>      the bytes `decisions content read <identity>` prints
#   other-content      the bytes it prints instead, whatever the identity
#   write-unnamed      `decisions content write` answers without `question`
#   answer.json        the JSON `decisions answer` (not a withdrawal) prints
#   answer-refusal.json the JSON `decisions answer` (not a withdrawal) prints
#                      as its refusal instead, whole, exiting 2 or fail-exit
#   precedent.json     the JSON `decisions precedent` prints; with --label,
#                      precedent/<label>.json when it exists (default: none)
#   show-answer.json   the JSON `decisions show` of an answer entry prints
#   show/<session>_<id> the JSON `decisions show <session> <id>` prints, ahead
#                      of the other `show` answers (default: a judgment
#                      of <session>'s with no ground; koto prints an entry
#                      it can't read with status unreadable, no decision
#                      and exit 0)
#   (`decisions settle-on-intent` and `decisions moot` print a closing record
#   numbered from the counter, in the session --in names, with koto's `counts`)
#   counts             what `counts` is in that record instead of true:
#                      "false", with koto's anomaly beside it, or "none" for
#                      a record without the field
#   readdress.json     the JSON `decisions readdress` prints; without it, a
#                      pass-up numbered from the counter
#   trust.json         the JSON `owner trust --list` prints (default: the
#                      machine this-host with an owner key enrolled, so an
#                      answer needs no combined read; a test makes the call
#                      fail with a `fail` line "owner trust")
#   sleep              one line per call prefix that hangs (sleeps 60 seconds),
#                      matched against the call as `log` records it
#   slow               one line per call prefix that answers late,
#                      "<prefix>|<seconds>": the call sleeps that long, then
#                      answers as usual; the first matching line counts
#   blank              one line per call prefix that prints nothing and exits
#                      0, "<prefix>" for every call or "<prefix>|<n>" for its
#                      first <n>, after which it answers as usual;
#                      "<prefix>|after <n>" answers the first <n> as usual
#                      and blanks the rest
#   blanked-<line>     written by the stand-in: how many calls the line matched
#                      before it stopped counting
#   not-found          one line per call prefix refused with
#                      decision_not_found, "<prefix>" for every call or
#                      "<prefix>|<n>" for its first <n>, after which it
#                      answers as usual
#   not-found-<line>   written by the stand-in: how many calls the line matched
#   record-no-session  `decisions record` answers without the session's id
#   meet               one line per call prefix whose calls wait for each
#                      other, "<prefix>|<n>": a call waits until <n> calls of
#                      that prefix are running at once, and from then on every
#                      call of that prefix answers as usual. Calls made one
#                      after another never meet, whatever the machine's speed:
#                      each hangs until its caller stops it, or fails after 60
#                      seconds; the first matching line counts
#   met-<line>         written by the stand-in: the line's calls have met
#   met-<line>-<pid>   written by the stand-in: a call that waits, or did
#   deadline-flag      present: the stand-in offers koto's read deadline
#                      flag (`--deadline-secs <n>`, tsukumogami/koto#855).
#                      `decisions <cmd> --help` lists it, and a call that
#                      carries it and matches `sleep` stops after <n> seconds
#                      instead of hanging, as koto does: exit 4, one JSON
#                      line on stdout with code read_deadline, nothing on
#                      stderr. Absent: the help does not list it.
#   typed-flag         present: `decisions answer --help` lists --typed, the
#                      flag a person's typed reply is recorded with
#   slow-help          seconds every `decisions <cmd> --help` takes to answer
#   words-stdin        written by the stand-in: what `decisions answer
#                      --words-file -` read on standard input
#   context/<s>/<key>  a session's context key; `context add` writes it from
#                      standard input
# <key> is the identity with its "/" replaced by "_". A session's id is
# "sid-<session name>".
#
# shirabe puts options before a `--` and the positionals after it, with
# caller values as `--option=value`. The stand-in records each call exactly
# as given in $KOTO_STANDIN/rawlog, then rewrites it to subcommand words,
# positionals, then options, each `--option=value` split in two, and logs and
# serves that form. $KOTO_STANDIN/storelog has the same calls, each behind the
# store the caller asked koto for (KOTO_SESSION_BACKEND, or "configured").
set -euo pipefail

D="${KOTO_STANDIN:?KOTO_STANDIN is not set}"
printf '%s\n' "$*" >> "$D/rawlog"
printf '%s %s\n' "${KOTO_SESSION_BACKEND:-configured}" "$*" >> "$D/storelog"

words=()
pos=()
opts=()
after_dash=0
for a in "$@"; do
    if [ "$after_dash" = 1 ]; then pos+=("$a"); continue; fi
    case "$a" in
        --) after_dash=1 ;;
        --*=*) opts+=("${a%%=*}" "${a#*=}") ;;
        -*) opts+=("$a") ;;
        *)
            if [ "${#opts[@]}" -gt 0 ]; then opts+=("$a"); else words+=("$a"); fi
            ;;
    esac
done
set -- ${words[@]+"${words[@]}"} ${pos[@]+"${pos[@]}"} ${opts[@]+"${opts[@]}"}
printf '%s\n' "$*" >> "$D/log"

if [ "${1:-}" = decisions ] && [ "${3:-}" = --help ]; then
    if [ -f "$D/slow-help" ]; then sleep "$(cat "$D/slow-help")"; fi
    printf 'Usage: koto decisions %s [OPTIONS] [-- <ARGS>...]\n\nOptions:\n' "$2"
    if [ -f "$D/deadline-flag" ]; then
        printf '      --deadline-secs <SECS>  Stop the read after SECS seconds\n'
    fi
    if [ "$2" = answer ] && [ -f "$D/typed-flag" ]; then
        printf '      --typed <HARNESS/TURN>  A person typed reply as the evidence\n'
    fi
    printf '  -h, --help  Print help\n'
    exit 0
fi

# The deadline flag is logged as given, then taken out, so the call is
# matched and served as one without it.
deadline=""
rest=()
prev=""
for a in "$@"; do
    if [ "$prev" = --deadline-secs ]; then
        deadline="$a"
    elif [ "$a" != --deadline-secs ]; then
        rest+=("$a")
    fi
    prev="$a"
done
set -- ${rest[@]+"${rest[@]}"}
[ -f "$D/deadline-flag" ] || deadline=""

if [ -f "$D/sleep" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        case "$*" in
            "$line"*)
                if [ -n "$deadline" ]; then
                    sleep "$deadline"
                    command="$1 $2"
                    if [ "$2" = content ]; then command="$command ${3:-}"; fi
                    printf '{"error":"koto %s did not finish within %s s: the bucket did not answer for 1 of the 1 sessions it was asked about","code":"read_deadline","command":"%s","deadline_secs":%s,"sessions_asked":1,"sessions_unanswered":1}\n' \
                        "$command" "$deadline" "$command" "$deadline"
                    exit 4
                fi
                exec sleep 60
                ;;
        esac
    done < "$D/sleep"
fi

if [ -f "$D/slow" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        case "$*" in
            "${line%%|*}"*)
                sleep "${line#*|}"
                break
                ;;
        esac
    done < "$D/slow"
fi

if [ -f "$D/blank" ]; then
    n=0
    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        [ -n "$line" ] || continue
        case "$*" in
            "${line%%|*}"*)
                done_before=$(cat "$D/blanked-$n" 2>/dev/null || echo 0)
                case "$line" in
                    *"|after "*)
                        if [ "$done_before" -lt "${line#*|after }" ]; then
                            printf '%s' "$((done_before + 1))" > "$D/blanked-$n"
                            continue
                        fi
                        ;;
                    *"|"*) [ "$done_before" -lt "${line#*|}" ] || continue ;;
                esac
                printf '%s' "$((done_before + 1))" > "$D/blanked-$n"
                exit 0
                ;;
        esac
    done < "$D/blank"
fi

if [ -f "$D/meet" ]; then
    n=0
    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        [ -n "$line" ] || continue
        case "$*" in
            "${line%%|*}"*)
                : > "$D/met-$n-$$"
                for ((i = 0; i < 1200; i++)); do
                    if [ -f "$D/met-$n" ]; then break 2; fi
                    running=0
                    for f in "$D/met-$n-"*; do
                        # A stopped call leaves its file behind; it's not running.
                        if kill -0 "${f##*-}" 2>/dev/null; then running=$((running + 1)); fi
                    done
                    if [ "$running" -ge "${line#*|}" ]; then
                        : > "$D/met-$n"
                        break 2
                    fi
                    sleep 0.05
                done
                echo "koto-standin: no other call met this one: $*" >&2
                exit 1
                ;;
        esac
    done < "$D/meet"
fi

refuse() { # refuse <code> <error> [field] [reason]
    if [ -n "${4:-}" ]; then
        printf '{"code":"%s","command":"standin","error":"%s","field":"%s","reason":"%s"}\n' "$1" "$2" "$3" "$4"
    elif [ -n "${3:-}" ]; then
        printf '{"code":"%s","command":"standin","error":"%s","field":"%s"}\n' "$1" "$2" "$3"
    else
        printf '{"code":"%s","command":"standin","error":"%s","field":null}\n' "$1" "$2"
    fi
    if [ -f "$D/fail-exit" ]; then exit "$(cat "$D/fail-exit")"; fi
    exit 2
}

if [ -f "$D/not-found" ]; then
    n=0
    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        [ -n "$line" ] || continue
        case "$*" in
            "${line%%|*}"*)
                done_before=$(cat "$D/not-found-$n" 2>/dev/null || echo 0)
                case "$line" in
                    *"|"*) [ "$done_before" -lt "${line#*|}" ] || continue ;;
                esac
                printf '%s' "$((done_before + 1))" > "$D/not-found-$n"
                refuse decision_not_found "the stand-in holds nothing for $*"
                ;;
        esac
    done < "$D/not-found"
fi

if [ -f "$D/fail" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        prefix="${line%%|*}"
        code=standin_failure
        error="the stand-in fails $prefix"
        field=""
        reason=""
        case "$line" in
            *"|"*)
                rest="${line#*|}"
                code="${rest%%|*}"
                error="${rest#*|}"
                case "$error" in
                    *"|"*)
                        field="${error#*|}"
                        error="${error%%|*}"
                        case "$field" in
                            *"|"*)
                                reason="${field#*|}"
                                field="${field%%|*}"
                                ;;
                        esac
                        ;;
                esac
                ;;
        esac
        case "$*" in
            "$prefix"*)
                # The combined read's refusal, in the shape koto prints it.
                case "$*" in
                    "decisions open --person owner --at "*)
                        printf '{"error":{"code":"%s","message":"%s"},"v":1}\n' "$code" "$error"
                        if [ -f "$D/fail-exit" ]; then exit "$(cat "$D/fail-exit")"; fi
                        exit 1
                        ;;
                esac
                refuse "$code" "$error" "$field" "$reason"
                ;;
        esac
    done < "$D/fail"
fi

if [ -f "$D/no-session" ]; then
    case "$*" in
        "session reports "*)
            if grep -qxF -- "$3" "$D/no-session"; then
                printf '{"command":"session reports","error":"no such name here","unknown":["%s"]}\n' "$3" >&2
                exit 4
            fi
            ;;
        "decisions open --at "*)
            if grep -qxF -- "$4" "$D/no-session"; then
                refuse invalid_decision "no such name here" at
            fi
            ;;
    esac
fi

# sha256sum is GNU coreutils; macOS ships shasum instead. Either prints the
# same hex digest first, so the header is the same on both.
sha256_of_stdin() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi
}

header_of() {
    printf '#%s' "$(printf '%s' "$1" | sha256_of_stdin | cut -c1-11)"
}

next_id() {
    local n=0
    [ -f "$D/counter" ] && n=$(cat "$D/counter")
    n=$((n + 1))
    printf '%s' "$n" > "$D/counter"
    printf '%012d' "$n"
}

case "${1:-} ${2:-}" in
    "version "*)
        printf 'koto %s (standin)\n' "$(cat "$D/version" 2>/dev/null || echo 0.65.0)"
        ;;
    "session origin")
        if [ -f "$D/origin/$3" ]; then cat "$D/origin/$3"
        else
            # koto holds `<anchor>-closed` only once the anchor has closed.
            case "$3" in *-closed) refuse decision_not_found "session '$3' does not exist" ;; esac
            printf '{"session":"%s","via":null,"origin":{"state":"none"}}\n' "$3"
        fi
        ;;
    "session reports")
        printf '{"v":1,"store":"local","session":"%s","reports":[]}\n' "$3"
        ;;
    "status "*)
        if [ -f "$D/status/$2" ]; then cat "$D/status/$2"; else
            printf '{"name":"%s","current_state":"work","is_terminal":false}\n' "$2"
        fi
        ;;
    "session list")
        cat "$D/session-list.json" 2>/dev/null || echo '[]'
        ;;
    "session chain")
        # `session chain --json -- <name>`: chain/<name> when written, else
        # a run no other run replaced or was replaced by, the one stretch
        # holding only it.
        if [ -f "$D/chain/$3" ]; then cat "$D/chain/$3"; else
            printf '{"stretches":[{"complete":true,"stop":null,"members":[{"name":"%s"}]}]}\n' "$3"
        fi
        ;;
    "session hierarchy")
        if [ -f "$D/hierarchy/$3" ]; then cat "$D/hierarchy/$3"; else
            printf '{"v":1,"root":"%s","unreadable":[],"members":[{"name":"%s","alive":true,"close_kind":null}]}\n' "$3" "$3"
        fi
        ;;
    "session workflows")
        # `session workflows --harness-session <id> --json`
        if [ -f "$D/workflows/$4" ]; then cat "$D/workflows/$4"; else
            printf '{"v":1,"harness_session":"%s","store":"local","complete":true,"stop":null,"refused":0,"current":null,"anchors":[],"workflows":[]}\n' "$4"
        fi
        ;;
    "session anchor")
        # `session anchor open --harness-session <id> --source other`: the
        # name koto gives, and whether it was new or continued.
        hid=""
        while [ "$#" -gt 0 ]; do
            case "$1" in --harness-session) hid="$2"; shift ;; esac
            shift
        done
        mkdir -p "$D/anchors"
        if [ -f "$D/anchors/anchor-$hid" ]; then opened=continued; else opened=new; : > "$D/anchors/anchor-$hid"; fi
        printf 'anchor=anchor-%s\nopened=%s\nobserved=\norigin=other\n' "$hid" "$opened"
        ;;
    "decisions attempts")
        awaiting=0
        case " $* " in *" --awaiting-review "*) awaiting=1 ;; esac
        if [ "$awaiting" = 1 ] && [ -f "$D/attempts-awaiting/$4" ]; then
            cat "$D/attempts-awaiting/$4"
        elif [ -f "$D/attempts/$4" ]; then cat "$D/attempts/$4"; else
            printf '{"v":1,"in":"%s","attempts":[],"unreadable":[]}\n' "$4"
        fi
        ;;
    "decisions record")
        session="$3"
        shift 3
        packet=""
        while [ "$#" -gt 0 ]; do
            case "$1" in
                --subject) case "$2" in packet=*) packet="${2#packet=}" ;; esac; shift ;;
            esac
            shift
        done
        id=$(next_id)
        key="sid-${session}_${id}"
        mkdir -p "$D/raised"
        printf '%s\n%s\n' "$session" "$packet" > "$D/raised/$key"
        if [ -f "$D/record-no-session" ]; then
            printf '{"v":1,"id":"%s","session":"%s","status":"in-effect","decision":{"id":"%s"}}\n' "$id" "$session" "$id"
            exit 0
        fi
        printf '{"v":1,"id":"%s","session":"%s","status":"in-effect","decision":{"id":"%s","session":{"id":"sid-%s","name":"%s"}}}\n' \
            "$id" "$session" "$id" "$session" "$session"
        ;;
    "decisions content")
        case "$3" in
            write)
                session="$4" id="$5" file="$7"
                identity="sid-$session/$id"
                mkdir -p "$D/content"
                cp "$file" "$D/content/${identity/\//_}"
                if [ -f "$D/write-unnamed" ]; then echo '{"v":1}'; exit 0; fi
                printf '{"v":1,"session":"%s","id":"%s","question":"%s","packet":"x","bytes":%s,"prompt_header":"%s"}\n' \
                    "$session" "$id" "$identity" "$(wc -c < "$file" | tr -d ' ')" "$(header_of "$identity")"
                ;;
            read)
                [ ! -f "$D/other-content" ] || { cat "$D/other-content"; exit 0; }
                key="${4/\//_}"
                [ -f "$D/content/$key" ] || refuse decision_not_found "no content for $4"
                cat "$D/content/$key"
                ;;
        esac
        ;;
    "owner trust")
        if [ -f "$D/trust.json" ]; then cat "$D/trust.json"; else
            echo '{"v":1,"machine":"this-host","own":{"fingerprint":"standin"},"trusted":[],"removed":[]}'
        fi
        ;;
    "decisions history")
        key="${3/\//_}"
        if [ -f "$D/history-after/$key" ] && grep -q '^decisions answer ' "$D/log"; then
            cat "$D/history-after/$key"; exit 0
        fi
        if [ -f "$D/history/$key" ]; then cat "$D/history/$key"; exit 0; fi
        [ -f "$D/raised/$key" ] || refuse decision_not_found "no question $3"
        { read -r session; read -r packet; } < "$D/raised/$key"
        id="${3#*/}"
        printf '{"v":1,"identity":"%s","raiser":{"name":"%s","id":"sid-%s"},"question":{"id":"%s","packet":"%s","content_stored":true},"open":true,"answer":null,"entries":[]}\n' \
            "$3" "$session" "$session" "$id" "$packet"
        ;;
    "decisions show")
        if [ -f "$D/show/${3}_$4" ]; then cat "$D/show/${3}_$4"; exit 0; fi
        if [ -f "$D/show-answer.json" ] && [ -f "$D/answered" ]; then cat "$D/show-answer.json"; exit 0; fi
        printf '{"v":1,"id":"%s","session":"%s","status":"in-effect","prompt_header":"%s","decision":{"id":"%s","session":{"name":"%s","id":"sid-%s"},"kind":"judgment","outcome":"settled","reason":"r"}}\n' \
            "$4" "$3" "$(header_of "sid-$3/$4")" "$4" "$3" "$3"
        ;;
    "decisions open")
        # The combined read: --person, --at and --format v1 together.
        if [ "$3" = --person ] && [ "${5:-}" = --at ]; then
            cat "$D/open-fleet/$6" 2>/dev/null || cat "$D/open-fleet.json" 2>/dev/null \
                || echo '{"v":1,"items":[],"unread":[]}'
            exit 0
        fi
        case "$3" in
            --person) cat "$D/open-person.json" 2>/dev/null || echo '{"v":1,"person":"owner","questions":[]}' ;;
            --at) cat "$D/open-at/$4" 2>/dev/null || cat "$D/open-at.json" 2>/dev/null || printf '{"v":1,"at":"%s","questions":[]}\n' "$4" ;;
        esac
        ;;
    "decisions answer")
        case " $* " in
            *" --outcome withdrawn "*) printf '{"v":1,"id":"w1","session":"%s","status":"in-effect"}\n' "$3" ;;
            *)
                if [ -f "$D/answer-refusal.json" ]; then
                    cat "$D/answer-refusal.json"
                    if [ -f "$D/fail-exit" ]; then exit "$(cat "$D/fail-exit")"; fi
                    exit 2
                fi
                : > "$D/answered"
                # The owner's words, when given on standard input.
                case " $* " in
                    *" --words-file - "*) cat > "$D/words-stdin" ;;
                esac
                cat "$D/answer.json" 2>/dev/null || printf '{"v":1,"id":"000000000009","session":"%s","status":"in-effect"}\n' "$6"
                ;;
        esac
        ;;
    "decisions settle-on-intent" | "decisions moot")
        # `decisions settle-on-intent <raiser> <id> --in <x> ...`: the
        # closing record, at the counter's next id. koto stores it and exits
        # 0 whether or not it counts it.
        id=$(next_id)
        kind=settled-on-intent
        [ "$2" = moot ] && kind=moot
        in=""
        rest=("$@")
        for ((i = 0; i < ${#rest[@]}; i++)); do
            [ "${rest[$i]}" = --in ] && in="${rest[$((i + 1))]}"
        done
        counts=',"counts":true'
        case "$(cat "$D/counts" 2>/dev/null)" in
            false) counts=',"counts":false,"anomaly":{"writer":"'"$in"'","kind":"'"$kind"'","reason":"writer_not_allowed"}' ;;
            none) counts="" ;;
        esac
        printf '{"v":1,"id":"%s","session":"%s","question":"sid-%s/%s","status":"in-effect","outcome":"%s"%s}\n' \
            "$id" "$in" "$3" "$4" "$kind" "$counts"
        ;;
    "decisions list")
        from="$D/list/$3"
        case " $* " in *" --below "*) from="$D/list-below/$3" ;; esac
        if [ -f "$from" ]; then cat "$from"; else
            printf '{"v":1,"session":"%s","decisions":[]}\n' "$3"
        fi
        ;;
    "session cleanup")
        rm -f "$D/anchors/$3"
        printf '{"children":[],"cleaned_up":true,"live_members":[],"name":"%s"}\n' "$3"
        ;;
    "decisions precedent")
        label=""
        while [ "$#" -gt 0 ]; do
            case "$1" in --label) label="$2"; shift ;; esac
            shift
        done
        if [ -n "$label" ] && [ -f "$D/precedent/$label.json" ]; then cat "$D/precedent/$label.json"
        elif [ -f "$D/precedent.json" ]; then cat "$D/precedent.json"
        else echo '{"v":1,"person":"owner","answers":[]}'
        fi
        ;;
    "decisions readdress")
        if [ -f "$D/readdress.json" ]; then cat "$D/readdress.json"; exit 0; fi
        raiser="$3" qid="$4"
        shift 4
        in="" to=""
        while [ "$#" -gt 0 ]; do
            case "$1" in
                --in) in="$2"; shift ;;
                --to) to="$2"; shift ;;
            esac
            shift
        done
        id=$(next_id)
        printf '{"v":1,"id":"%s","session":"%s","question":"sid-%s/%s","status":"in-effect","addressee":"%s"}\n' \
            "$id" "$in" "$raiser" "$qid" "$to"
        ;;
    "context list")
        # `context list -- <session>`: the keys under context/<session>/, a
        # JSON array of their names.
        [ -f "$D/context-list/$3" ] && { cat "$D/context-list/$3"; exit 0; }
        keys=""
        if [ -d "$D/context/$3" ]; then
            keys=$(cd "$D/context/$3" && find . -type f | sed 's|^\./||; s|.*|"&"|' | sort | paste -s -d, -)
        fi
        printf '[%s]\n' "$keys"
        ;;
    "context add")
        # `context add -- <session> <key>`: the content on standard input.
        mkdir -p "$(dirname "$D/context/$3/$4")"
        cat > "$D/context/$3/$4"
        ;;
    "context get")
        # `context get -- <session> <key>`: context/<session>/<key> when
        # written, else a missing key, which koto refuses.
        if [ -f "$D/context/$3/$4" ]; then cat "$D/context/$3/$4"; else
            refuse context_missing "failed to read context key '$4' for session '$3'"
        fi
        ;;
    *)
        refuse standin_unknown "the stand-in does not serve: $*"
        ;;
esac
