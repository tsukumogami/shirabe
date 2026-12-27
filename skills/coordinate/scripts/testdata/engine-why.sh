# engine-why.sh -- why a tick left a run where it did, for the engine suites that
# set up their own run and don't source coordinate-engine-lib.sh, which builds a
# whole harness of its own on load. Its run_why starts at the run's last step, so
# an action that ran before a refused dispatch went back to wait is outside it;
# tick_why starts at the last evidence instead. Not shipped behaviour.
#
# Source it after test-lib.sh, with the real koto on PATH, $T the suite's
# scratch directory and $WD the directory its ticks run in. A suite's tick
# writes koto's stderr to $T/tick.err; one that also keeps koto's answer keeps it
# in $T/tick.out. engine_koto is how tick_why runs koto, as in engine-tick.sh: a suite whose
# runs live on a stand-in host defines it again after sourcing this file.
#
#   why_on_fail <function>
#       Makes the suite's own report of a failed check, bad or fail, end with
#       tick_why of the session last ticked, or with nothing before the first
#       tick. One line in a suite, after the function is defined; a check that
#       passes prints what it printed before.
#
#   why_note <session> [koto's answer]
#       Keeps the session as the last one ticked, and the answer for tick_why,
#       koto's stderr in it or not. pass_next (engine-tick.sh) and why_next call
#       it. The tick often runs in a subshell, so both go into files,
#       $T/why.session and $T/why.answer.
#
#   why_next <session> [koto next's other arguments]
#       One `koto next`, for a suite that doesn't tick through pass_next:
#       prints koto's answer, returns koto's status, writes koto's stderr to
#       $T/tick.err and keeps both for tick_why.
#
#   tick_why <session>
#       At most 20 indented lines: koto's stderr, the error in koto's answer if
#       one was kept, the state the run is at, then the steps,
#       actions and failed gates koto logged since the run last took evidence,
#       the last 14 of them. A tick without evidence, or one koto refused, still
#       shows the earlier tick's lines. An action's line has its exit code, how
#       long it took, why koto ended it (`timed_out` past koto's limit) and the
#       end of its stderr. Only koto's log has all four, and it goes with the
#       scratch directory, so call this when the check fails, not at the end of
#       the suite.
#
#   stored_verdict <session> <key> [jq program]
#       What the program (default .verdict) reads from the stored JSON. A key
#       that isn't there, or that holds no verdict, is said in words: `koto
#       context get` answers a missing key with an error object on stdout, which
#       jq reads as a null verdict.
#
# What koto or jq itself says on stderr while they look goes into the report,
# through $T/why.err where the call's stdout is being read.

declare -F engine_koto > /dev/null || engine_koto() { koto "$@"; }

why_note() { printf '%s\n' "$1" > "$T/why.session"; printf '%s\n' "${2-}" > "$T/why.answer"; }

why_next() {
    local out rc
    out=$(engine_koto next "$@" 2> "$T/tick.err"); rc=$?
    why_note "$1" "$out"
    [ -z "$out" ] || printf '%s\n' "$out"
    return "$rc"
}

why_on_fail() {
    eval "why_plain_$(declare -f "$1")"
    eval "$1() { why_plain_$1 \"\$@\"; [ ! -s \"\$T/why.session\" ] || tick_why \"\$(cat \"\$T/why.session\")\"; }"
}

tick_why() {
    local s=$1 log answer="$T/tick.out"
    [ "$(cat "$T/why.session" 2>/dev/null)" != "$s" ] || answer="$T/why.answer"
    log="$(engine_koto session dir "$s" 2> "$T/why.err")/koto-$s.state.jsonl"
    {
        [ ! -s "$T/tick.err" ] || tail -n 4 "$T/tick.err" | cut -c1-300 | sed 's/^/koto stderr: /'
        # A line of the answer's file that isn't JSON is koto's stderr.
        [ ! -s "$answer" ] || jq -rR '. as $l | (try fromjson catch null)
            | if type == "object" then select(.error != null) | "koto error: \(.error | tojson | .[0:300])"
              else "koto stderr: \($l | .[0:300])" end' "$answer" | tail -n 4
        printf '%s is at [%s]; since it last took evidence:\n' "$s" "$(engine_koto status "$s" | jq -r '.current_state // .state // empty')"
        if [ -f "$log" ]; then
            # The log's first line is a header with no type. A line koto was
            # still writing doesn't parse and is left out.
            jq -rRn '
                def ending: (. // "") | sub("\\s+$"; "") | split("\n") | .[-4:] | join(" | ")
                    | if length > 400 then "..." + .[-400:] else . end;
                def field($name): ending | if . == "" then "" else "; \($name): \(.)" end;
                def ended: "exit \(.exit_code // .output.exit_code // "unknown") after \(.duration_ms // "?") ms"
                    + (if (.reason // "no_finding") == "no_finding" then "" else ", \(.reason)" end);
                [inputs | fromjson?]
                | (map((.type // "") == "evidence_submitted") | rindex(true) // -1) as $in
                | .[$in + 1:][]
                | .payload as $p
                | if .type == "transitioned" or .type == "directed_transition" then "step: \($p.from) -> \($p.to)"
                  elif .type == "default_action_executed" then
                      $p | "action of \(.state): \(ended)\(.stdout | field("stdout"))\(.stderr | field("stderr"))"
                  elif .type == "gate_evaluated" and $p.outcome != "passed" then
                      $p | "gate \(.gate) of \(.state): \(.outcome), \(ended)\(.stderr | field("stderr"))"
                  else empty end' "$log" | tail -n 14
        else
            printf 'koto has no log for it\n'; cat "$T/why.err"
        fi
    } 2>&1 | head -n 20 | sed 's/^/     /'
}

stored_verdict() {
    local s=$1 key=$2 prog=${3:-.verdict} j v e
    if ! j=$(cd "$WD" && koto context get "$s" "$key" 2> "$T/why.err"); then
        if (cd "$WD" && koto context exists "$s" "$key" > "$T/why.err" 2>&1); then
            printf "koto can't read %s: %s\n" "$key" "$(printf '%s' "$j" | cut -c1-300)"
        else
            printf 'no %s in the session\n' "$key"
        fi
        return
    fi
    v=$(printf '%s' "$j" | jq -r '.verdict // empty' 2> "$T/why.err")
    if [ -z "$v" ]; then
        e=$(cat "$T/why.err")
        printf '%s holds no verdict%s\n' "$key" "${e:+: $e}"
    else
        printf '%s' "$j" | jq -r "$prog" 2> "$T/why.err" || printf 'verdict %s: %s\n' "$v" "$(cat "$T/why.err")"
    fi
}
