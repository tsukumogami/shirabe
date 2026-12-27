# owed-answer-lib.sh -- shared setup for the owed-answer.sh suites. Sourced by a
# *_test.sh after testdata/test-lib.sh. Not shipped behaviour.
#
# It gives each test a scratch HOME, the question stand-in first on PATH, the
# record's writer with the session's facts from flags, and helpers that build
# the errors and koto readings an owed answer meets.

OA="$HERE/owed-answer.sh"
RS="$HERE/state-stored-set.sh"
export HOME="$T/home"
mkdir -p "$HOME"
PATH="$HERE/testdata/question-stand-in:$PATH"
# check-skill exports SHIRABE_BIN as the tree's build; the retry here must
# reach the stand-in, whatever runs the suite.
export SHIRABE_BIN="$HERE/testdata/question-stand-in/shirabe"
export PATH
unset CLAUDE_CODE_SESSION_ID

SR=coordinate-roadmap-plugin-system-20260926T070000Z
export RS_SESSION=$SR
# The record's writer as a test reaches it: the session's facts from flags.
cat > "$T/stored-set" <<EOF
#!/usr/bin/env bash
args=()
while [ \$# -gt 0 ]; do if [ "\$1" = --session ]; then shift 2; continue; fi; args+=("\$1"); shift; done
exec bash "$RS" "\${args[@]}" --scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks
EOF
chmod +x "$T/stored-set"
export OWED_ANSWER_STORED_SET="$T/stored-set"
D="$KOTO_STORE/decisions"

QA=raiser-a/000000000002
QB=raiser-a/000000000003
hist() { # hist <identity> <open> [outcome] [the answer's text, else the choice err_file names]
    mkdir -p "$D/history"
    jq -nc --arg q "$1" --argjson o "$2" --arg out "${3:-}" --arg x "${4:-yes}" \
        '{identity: $q, open: $o} + (if $out == "" then {} else {answer: {session: "owner-s", id: 4, outcome: $out, text: $x}} end)' \
        > "$D/history/$(printf '%s' "$1" | tr '/' '_').json"
}
err_file() { # err_file <identity> <retry_from> [harness session]: a not_recorded error as #2308 prints it
    jq -nc --arg q "$1" --arg f "$2" --arg h "${3:-}" '{v: 1, error: ({code: "not_recorded", recorded: false, owed: true, identity: $q,
        message: "the answer is not recorded", cause: {code: "koto_timeout", message: "koto did not answer in time"},
        retry: (if $f == "any" then ["shirabe", "question", "settle", $q, "--in", "coordinate-x", "--chosen", "yes", "--reason", "it fits"]
                else ["shirabe", "question", "answer", $q, "--in", "coordinate-x", "--call", "c1", "--position", "1"] end),
        retry_command: "shirabe question ...", retry_from: $f, chosen: "yes"}
        + (if $h == "" then {} else {harness_session: $h, call: "c1", position: 1} end))}' > "$T/err.json"
}
hist_file() { printf '%s/history/%s.json' "$D" "$(printf '%s' "$1" | tr '/' '_')"; }
HOMEISH=/Users
HOMEISH+=/someone/x # a home path, which the record refuses
refusal() { # refusal <field> [extra fields, jq over $q]: the retry exits 1 with this refusal, as shirabe prints one
    local extra=$2
    echo 1 > "$D/retry-exit"
    jq -nc --arg q "$QA" --arg f "$1" '{v: 1, error: ({exit: 1, code: "refused", field: $f, identity: $q, message: ("the refusal for " + $f)} + ('"$extra"'))}' > "$D/retry-out"
}
closed_as() { # closed_as <identity> <fields, jq>: the question closed, koto's reading of it built from them
    mkdir -p "$D/history"
    jq -nc --arg q "$1" '{identity: $q, status: "in-effect", open: false, answer: null, closed_by: null} + ('"$2"')' > "$(hist_file "$1")"
}
owe() { # owe [jq over the error object]: a pick of "yes" made on 2026-09-20 in session h-owner is owed, its question open
    fresh
    err_file "$QA" harness_session h-owner
    jq -c '.error |= (.picked_at = "2026-09-20T10:00:00Z" | '"${1:-.}"')' "$T/err.json" > "$T/owe.json"
    bash "$OA" --session "$SR" --add "$T/owe.json" > /dev/null 2>&1
    hist "$QA" true
}
owner() { CLAUDE_CODE_SESSION_ID=h-owner retry "$@"; }
typed_err() { # typed_err <identity> <--words|--option LABEL>: a not_recorded error for a typed reply
    local q=$1
    shift
    jq -nc --arg q "$q" '{v: 1, error: {code: "not_recorded", recorded: false, owed: true, identity: $q,
        message: "the answer is not recorded", cause: {code: "koto_timeout", message: "koto did not answer in time"},
        retry: (["shirabe", "question", "answer", $q, "--in", "coordinate-x", "--typed"] + $ARGS.positional),
        retry_command: "shirabe question ...", retry_from: "harness_session", harness_session: "h-owner"}}' --args -- "$@" > "$T/err.json"
}
turn_is() { # turn_is <the session's message>: the person then typed something else
    mkdir -p "$D"
    jq -nc --arg a "$1" '{header: "#0123456789a", asked: $a, text: "run the linter too"}' > "$D/typed-turn.json"
}
typed_now() { "$SHIRABE_BIN" question answer "$QA" --in coordinate-x --typed --option Postgres; }
rows() { bash "$T/stored-set" --list | jq -c '[.work[] | select(.kind == "owed-answer") | {item, who}]'; }
next_of() { bash "$T/stored-set" --list | jq -r --arg i "$1" '[.work[] | select(.item == $i) | .next][0] // ""'; }
key() { koto context get "$SR" "coord/owed-answer/$1.json" 2>/dev/null; }
answers() { grep -c '^question \(answer\|settle\)' "$KOTO_STORE/shirabe-calls" 2>/dev/null || true; }
retry() { bash "$OA" --session "$SR" --retry --json "$@" 2> "$T/err"; }
fresh() { db_init; seed_session "$SR" "$(record_json roadmap plugin-system)"; rm -rf "$D" "$HOME/.cache"; : > "$KOTO_STORE/shirabe-calls"; }
gone() { koto context remove "$SR" "coord/owed-answer/$QA.json" > /dev/null 2>&1; }
# save, back: keep the stand-in store as it is now, and put it back, so cases
# that start alike share one start.
save() { rm -rf "$T/saved"; cp -R "$KOTO_STORE" "$T/saved"; }
back() { rm -rf "$KOTO_STORE"; cp -R "$T/saved" "$KOTO_STORE"; }
place() { # place <code> <fields, jq>: the retry exits 4 with koto's refusal of where the asking session runs, as shirabe prints it
    refusal "" "{exit: 4, code: \"$1\", field: null, session: \"asker\", message: \"koto refused: the refusal of $1\"} + ($2)"
    echo 4 > "$D/retry-exit"
}
says() { jq -r '"\(.state) \(.tries)"' <<<"$1"; }
