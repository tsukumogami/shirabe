# app-answer.sh -- a person's answer given through an app, in a real koto, for
# the engine suites. Not shipped behaviour.
#
# Sourced after scripts/lib/koto-test-guard.sh, with T (the suite's scratch
# directory) set and the real koto first on PATH.
#
#   app_have                whether this koto records such an answer
#   app_ask <session> <question> <option> <option>
#                           raise a question for the owner with two options in
#                           koto's own record; its id in AQ and its identity
#                           in AQI
#   app_give <session> <option>
#                           answer AQ through the app desk-app; its id in AA
#   app_uncount <session>   move koto's note of the answers this machine
#                           recorded aside, so koto still reads the answer
#                           `program` and doesn't count it here
#   app_recount             put the note back
#
# Each returns non-zero on a failed step, with what failed in APP_WHY.
#
# app_forms makes two folders holding a `koto`, one of which goes first on
# PATH. Both run the real koto and serve $T/app-content.json, when it exists,
# for `decisions content read`, since a question recorded with koto directly
# has no content of its own.
#
#   $T/app-released   prints what the real koto prints
#   $T/app-coming     prints it in the form of the koto release with koto#1286:
#                     no `meaning` anywhere, and the chosen option's label as
#                     `option` (scripts/fixtures/app-answer/show.json holds
#                     that form for the suites with no real koto)

APP_KOTO=$(command -v koto)
APP_WHY=

app_have() { case "$("$APP_KOTO" decisions answer --help 2>&1)" in *--program*) return 0 ;; *) return 1 ;; esac; }

app_ask() {
    local s=$1 text=$2 a
    jq -n --arg a "$3" --arg b "$4" '{need_kind: "ask", context: "A choice only the owner makes.",
        problem: "Two ways on fit.", options: [
            {label: $a, meaning: "confirmed", description: "The first.", reason: "It goes on."},
            {label: $b, meaning: "declined", description: "The second.", reason: "It stays."}]}' > "$T/app-need.json"
    AQ='' AQI=''
    a=$("$APP_KOTO" decisions record "$s" --kind judgment --outcome settled --subject what="which way on" \
        --subject result=undecided --by session 2> "$T/app.err" | jq -r '.id // .decision.id // empty')
    [ -n "$a" ] || { APP_WHY="no attempt in $s: $(cat "$T/app.err")"; return 1; }
    "$APP_KOTO" decisions record "$s" --kind escalate --outcome escalated --subject question=way-on \
        --subject text="$text" --subject label="way on" --subject recipient=person:owner --subject need=decision \
        --basis "$s:$a" --need-file "$T/app-need.json" --by session > "$T/app.out" 2> "$T/app.err"
    AQ=$(jq -r '.id // empty' "$T/app.out")
    AQI=$(jq -r 'select(.id) | "\(.decision.session.id)/\(.id)"' "$T/app.out")
    [ -n "$AQ" ] || { APP_WHY="no question in $s: $(cat "$T/app.out" "$T/app.err")"; return 1; }
}

# The app is no agent session, so it answers with neither variable set.
app_give() {
    AA=$(env -u CLAUDE_CODE_SESSION_ID -u KOTO_ANCHOR "$APP_KOTO" decisions answer "$1" "$AQ" \
        --by person:owner --program desk-app --option "$2" 2> "$T/app.err" | jq -r '.decision.id // .id // empty')
    [ -n "$AA" ] || { APP_WHY="koto took no answer through an app: $(cat "$T/app.err")"; return 1; }
}

app_uncount() {
    APP_NOTE="$("$APP_KOTO" session dir "$1")/koto-verified-here"
    mv "$APP_NOTE" "$T/app-note" || { APP_WHY="$1 holds no koto-verified-here"; return 1; }
    "$APP_KOTO" decisions show "$1" "$AA" | jq -e '.reading == "program" and .counted == false' > /dev/null \
        || { APP_WHY="koto still counts $1:$AA with its note gone"; return 1; }
    "$APP_KOTO" decisions history "$AQI" | jq -e '.open == true' > /dev/null \
        || { APP_WHY="koto shows $AQI closed by an answer it doesn't count"; return 1; }
}
app_recount() { mv "$T/app-note" "$APP_NOTE" || { APP_WHY="could not put $APP_NOTE back"; return 1; }; }

app_forms() {
    local f
    for f in released coming; do
        mkdir -p "$T/app-$f" || return 1
        {
            printf '#!/usr/bin/env bash\nREAL=%q\nCONTENT=%q\nFORM=%q\n' "$APP_KOTO" "$T/app-content.json" "$f"
            cat <<'SH'
if [ "${1-} ${2-} ${3-}" = "decisions content read" ] && [ -f "$CONTENT" ]; then cat "$CONTENT"; exit 0; fi
case "$FORM ${1-} ${2-}" in
    "coming decisions show" | "coming decisions history" | "coming decisions list") ;;
    *) exec "$REAL" "$@" ;;
esac
out=$("$REAL" "$@") || { rc=$?; printf '%s\n' "$out"; exit "$rc"; }
printf '%s\n' "$out" | jq -c 'def with_option:
        if .reading != "program" then .
        elif (.decision | type) == "object" then .option = .decision.subject.text | .decision.subject.option = .decision.subject.text
        elif has("text") then .option = .text
        else . end;
    walk(if type == "object" then del(.meaning) | with_option else . end)'
SH
        } > "$T/app-$f/koto"
        chmod +x "$T/app-$f/koto" || return 1
    done
}
