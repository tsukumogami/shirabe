# engine-why.sh -- why a tick left a run where it did, for the engine suites that
# set up their own run and don't source coordinate-engine-lib.sh, which builds a
# whole harness of its own on load. Its run_why starts at the run's last step, so
# an action that ran before a refused dispatch went back to wait is outside it;
# tick_why starts at the last evidence instead. Not shipped behaviour.
#
# Source it after test-lib.sh, with the real koto on PATH, $T the suite's
# scratch directory and $WD the directory its ticks run in. A suite's tick
# writes koto's stderr to $T/tick.err; one that also keeps koto's answer keeps it
# in $T/tick.out.
#
#   tick_why <session>
#       At most 20 indented lines: koto's stderr, the error in koto's answer if
#       $T/tick.out holds one, the state the run is at, then the steps,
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

tick_why() {
    local s=$1 log
    log="$(koto session dir "$s" 2>/dev/null)/koto-$s.state.jsonl"
    {
        [ ! -s "$T/tick.err" ] || tail -n 4 "$T/tick.err" | cut -c1-300 | sed 's/^/koto stderr: /'
        [ ! -s "$T/tick.out" ] || jq -r 'select(.error != null) | "koto error: \(.error | tojson | .[0:300])"' "$T/tick.out" 2>/dev/null
        printf '%s is at [%s]; since it last took evidence:\n' "$s" "$(koto status "$s" 2>/dev/null | jq -r '.current_state // .state // empty')"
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
                  else empty end' "$log" 2>&1 | tail -n 14
        else
            printf 'koto has no log for it\n'
        fi
    } | head -n 20 | sed 's/^/     /'
}

stored_verdict() {
    local s=$1 key=$2 prog=${3:-.verdict} j v
    if ! j=$(cd "$WD" && koto context get "$s" "$key" 2>/dev/null); then
        if (cd "$WD" && koto context exists "$s" "$key" > /dev/null 2>&1); then
            printf "koto can't read %s: %s\n" "$key" "$(printf '%s' "$j" | cut -c1-300)"
        else
            printf 'no %s in the session\n' "$key"
        fi
        return
    fi
    v=$(printf '%s' "$j" | jq -r '.verdict // empty' 2>/dev/null)
    if [ -z "$v" ]; then
        printf '%s holds no verdict\n' "$key"
    else
        printf '%s' "$j" | jq -r "$prog" 2>/dev/null || printf 'verdict %s\n' "$v"
    fi
}
