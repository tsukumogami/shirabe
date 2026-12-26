#!/usr/bin/env bash
# check-template-compat_test.sh -- check-template-compat.sh over compiled
# template fixtures, with no koto.
#
# Proves: a table listing the structure at compat with the gate-script digest
# holds; a change to directive, details or description text, or to a
# variable's rebind flag, keeps the structure and holds; a renamed state, a
# changed transition, a new evidence field and a changed gate command each
# move the structure, so the table fails `fingerprint` until it lists it; a
# changed gate script, or a script it sources through $HERE, fails
# `gate-scripts` until the digest is recorded; against a base table a new
# structure at the base's compat fails `structure` and one at a higher compat
# holds, compat going down fails `compat-down`, and a base fingerprint
# renumbered fails `renumbered`; a malformed table and an unreadable compiled
# template can't be decided (exit 2).
# Also: raising compat over a structure the base lists fails
# `raise-needs-structure`, whether it stays listed at the old number or the
# new, and a changed gate invocation listed at the raised number holds; an
# evidence field named description is structure, not text.
# And gate_scripts as a list, one entry per script: it holds when it names
# exactly the scripts --list prints, each with its own checksum; a missing, an
# extra and a changed script each fail `gate-scripts` with every script named;
# a malformed list, one mixed with a digest or one that repeats a name can't be
# decided, in the table and in the base; every base rule gives the same answer
# whichever form the table and the base use; --print-list prints the list as
# the table holds it; and the CI wrapper passes each exit code on.
set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
CHECK="$REPO/scripts/check-template-compat.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/check-template-compat-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
PASS=0 FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "want [$2], got [$3]"; fi; }

SK="$T/skills/demo"
mkdir -p "$SK/koto-templates" "$SK/scripts"
cp "$REPO/skills/coordinate/scripts/template-fingerprint.jq" "$SK/scripts/"
cp "$REPO/skills/coordinate/scripts/template-fingerprint.sh" "$SK/scripts/"
TPL="$SK/koto-templates/demo.md"
TABLE="$SK/koto-templates/demo.compat.json"
echo "# demo template (only its path matters here)" > "$TPL"
cat > "$SK/scripts/gate.sh" <<'EOF'
#!/usr/bin/env bash
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib/common.sh"
exit 0
EOF
mkdir -p "$SK/scripts/lib"
echo 'common() { :; }' > "$SK/scripts/lib/common.sh"
echo 'unreached() { :; }' > "$SK/scripts/unreached.sh"

# The compiled template: two states, a gate running gate.sh, one evidence field.
cat > "$T/c0.json" <<'EOF'
{"format_version":1,"name":"demo","version":"1","description":"A demo.","initial_state":"a",
 "variables":{"PLUGIN_ROOT":{"description":"Root.","required":true}},
 "states":{
  "a":{"directive":"Do a.","details":"Longer.","accepts":{"go":{"type":"enum","values":["yes"],"required":true,"description":"Go?"}},
       "gates":{"g":{"type":"command","command":"\"{{PLUGIN_ROOT}}/skills/demo/scripts/gate.sh\""}},
       "transitions":[{"target":"b","when":{"go":"yes"}}]},
  "b":{"directive":"Done.","terminal":true}}}
EOF
variant() { jq "$1" "$T/c0.json" > "$T/$2.json"; }
variant '.states.a.directive = "Do a, carefully." | .description = "Another demo." | .variables.PLUGIN_ROOT.rebind = true' text
variant '.states = (.states | with_entries(if .key == "b" then .key = "c" else . end)) | .states.a.transitions[0].target = "c"' renamed
variant '.states.a.transitions[0].when.go = "no"' transition
variant '.states.a.accepts.why = {"type":"string"}' field
variant '.states.a.gates.g.command += " --strict"' gate

print() { bash "$CHECK" --template "$TPL" --compiled "$1" --print; }
FP0=$(print "$T/c0.json" | jq -r .fingerprint)
GS0=$(print "$T/c0.json" | jq -r .gate_scripts)
table() { # table <compat> <fingerprints-json> <gate digest>
    jq -n --argjson c "$1" --argjson f "$2" --arg g "$3" '{compat: $c, fingerprints: $f, gate_scripts: $g}' > "$TABLE"
}
run() { bash "$CHECK" --template "$TPL" --compiled "$@" > "$T/out" 2> "$T/err"; echo $?; }

table 1 "{\"$FP0\": 1}" "$GS0"
eq "a table listing the structure at compat with the digest holds" 0 "$(run "$T/c0.json")"
eq "a change to text and to a variable's rebind flag keeps the structure" 0 "$(run "$T/text.json")"
for v in renamed transition field gate; do
    eq "a $v change moves the structure" 1 "$(run "$T/$v.json")"
    grep -q 'check-template-compat: fingerprint:' "$T/err" && pass "  ... and fails fingerprint" || fail "  ... and fails fingerprint" "$(cat "$T/err")"
done

echo 'common() { echo changed; }' > "$SK/scripts/lib/common.sh"
eq "a script a gate script sources changing fails" 1 "$(run "$T/c0.json")"
grep -q 'check-template-compat: gate-scripts:' "$T/err" && pass "  ... gate-scripts" || fail "  ... gate-scripts" "$(cat "$T/err")"
GS1=$(print "$T/c0.json" | jq -r .gate_scripts)
table 1 "{\"$FP0\": 1}" "$GS1"
eq "  ... and holds once the digest is recorded" 0 "$(run "$T/c0.json")"
echo 'unreached() { echo changed; }' > "$SK/scripts/unreached.sh"
eq "a script no gate reaches changing holds" 0 "$(run "$T/c0.json")"

FPR=$(print "$T/renamed.json" | jq -r .fingerprint)
jq -n --arg f "$FP0" --arg g "$GS1" '{compat: 1, fingerprints: {($f): 1}, gate_scripts: $g}' > "$T/base.json"
table 1 "{\"$FP0\": 1, \"$FPR\": 1}" "$GS1"
eq "against the base, a new structure at the base's compat fails" 1 "$(run "$T/renamed.json" --base-table "$T/base.json")"
grep -q 'check-template-compat: structure:' "$T/err" && pass "  ... structure" || fail "  ... structure" "$(cat "$T/err")"
table 2 "{\"$FP0\": 1, \"$FPR\": 2}" "$GS1"
eq "  ... and holds at a higher compat" 0 "$(run "$T/renamed.json" --base-table "$T/base.json")"
jq -n --arg f "$FP0" --arg g "$GS1" '{compat: 3, fingerprints: {($f): 3}, gate_scripts: $g}' > "$T/base3.json"
table 2 "{\"$FP0\": 2}" "$GS1"
eq "compat going down fails" 1 "$(run "$T/c0.json" --base-table "$T/base3.json")"
grep -q 'check-template-compat: compat-down:' "$T/err" && pass "  ... compat-down" || fail "  ... compat-down" "$(cat "$T/err")"
grep -q 'check-template-compat: renumbered:' "$T/err" && pass "  ... and renumbered" || fail "  ... and renumbered" "$(cat "$T/err")"

# A script's meaning change can't be marked by raising compat alone: the
# base's runs carry the same structure and would still be admitted. The raise
# is refused, and changing how the template invokes the script is the way.
table 2 "{\"$FP0\": 1}" "$GS1"
eq "raising compat over a structure the base lists fails" 1 "$(run "$T/c0.json" --base-table "$T/base.json")"
grep -q 'check-template-compat: raise-needs-structure:' "$T/err" && pass "  ... raise-needs-structure" || fail "  ... raise-needs-structure" "$(cat "$T/err")"
table 2 "{\"$FP0\": 2}" "$GS1"
eq "  ... and relisting that structure at the raised compat fails too" 1 "$(run "$T/c0.json" --base-table "$T/base.json")"
grep -q 'check-template-compat: raise-needs-structure:' "$T/err" && pass "  ... raise-needs-structure" || fail "  ... raise-needs-structure" "$(cat "$T/err")"
FPG=$(print "$T/gate.json" | jq -r .fingerprint)
table 2 "{\"$FP0\": 1, \"$FPG\": 2}" "$GS1"
eq "  ... and a changed invocation listed at the raised compat holds" 0 "$(run "$T/gate.json" --base-table "$T/base.json")"

# An evidence field named like a text key holds an object, not text, and is
# part of the structure.
variant '.states.a.accepts.description = {"type":"string","required":true}' descfield
table 1 "{\"$FP0\": 1}" "$GS1"
eq "an evidence field named description moves the structure" 1 "$(run "$T/descfield.json")"
grep -q 'check-template-compat: fingerprint:' "$T/err" && pass "  ... and fails fingerprint" || fail "  ... and fails fingerprint" "$(cat "$T/err")"

# The fingerprint CI records is the one a resume computes: coord-log.sh hashes
# a run's compiled copy with template-fingerprint.sh, and so does the check.
# The real coordinate template's shipped table must match what that script
# prints for a compiled copy of it.
eq "the check's fingerprint is template-fingerprint.sh's" "$(bash "$REPO/skills/coordinate/scripts/template-fingerprint.sh" "$T/c0.json")" "$FP0"
grep -q 'template-fingerprint.sh' "$REPO/skills/coordinate/scripts/coord-log.sh" \
    && pass "  ... and coord-log.sh fingerprints a run with the same script" || fail "  ... and coord-log.sh fingerprints a run with the same script"

# --list prints the set the digest hashes: the script a gate names and what it
# sources through $HERE, and nothing no gate reaches. It reads no table.
LISTED=$(bash "$CHECK" --template "$TPL" --compiled "$T/c0.json" --list | paste -sd' ' -)
eq "--list prints the files the gate digest covers" "gate.sh lib/common.sh" "$LISTED"

echo '{"compat": 0}' > "$TABLE"
eq "a malformed table can't be decided" 2 "$(run "$T/c0.json")"
eq "an unreadable compiled template can't be decided" 2 "$(run "$T/missing.json")"
eq "no template is usage" 64 "$(bash "$CHECK" > /dev/null 2>&1; echo $?)"

# ---- gate_scripts as a list ----------------------------------------------------
# expect <case> <exit code> <a fixed string stderr must hold, or ''> <run args>
expect() {
    local name=$1 want=$2 text=$3 got; shift 3
    got=$(run "$@")
    if [ "$got" != "$want" ]; then fail "$name" "want exit $want, got $got: $(cat "$T/err")"
    elif [ -n "$text" ] && ! grep -qF -- "$text" "$T/err"; then fail "$name" "stderr lacks [$text]: $(cat "$T/err")"
    else pass "$name"; fi
}
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum < "$1"; else shasum -a 256 < "$1"; fi | cut -d' ' -f1; }
# The fixture reaches gate.sh and lib/common.sh. Their checksums are taken
# here, not from the check, so the check can't vouch for itself.
SG=$(sha "$SK/scripts/gate.sh") SC=$(sha "$SK/scripts/lib/common.sh")
BAD=$(printf '0%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16)
BAD=$BAD$BAD$BAD$BAD
LIST1="{\"gate.sh\": [\"$SG\"], \"lib/common.sh\": [\"$SC\"]}"
# list_table <gate_scripts value as raw JSON>: the text goes in as written, so
# a repeated name stays in the file.
list_table() { printf '{"compat": 1, "fingerprints": {"%s": 1}, "gate_scripts": %s}\n' "$FP0" "$1" > "$TABLE"; }

list_table "$LIST1"
expect "a list naming every reached script with its checksum holds" 0 "" "$T/c0.json"
echo 'unreached() { echo again; }' > "$SK/scripts/unreached.sh"
expect "  ... and a script no gate reaches changing holds" 0 "" "$T/c0.json"
expect "  ... and a changed structure still fails fingerprint" 1 'check-template-compat: fingerprint:' "$T/renamed.json"

MISSING="check-template-compat: gate-scripts: not in the list, but a gate or action of the template reaches it:"
EXTRA="check-template-compat: gate-scripts: in the list, but no gate or action of the template reaches it:"
CHANGED="check-template-compat: gate-scripts: changed since its checksum was recorded:"
list_table "{\"gate.sh\": [\"$SG\"]}"
expect "a missing entry fails, naming the script" 1 "$MISSING lib/common.sh;" "$T/c0.json"
list_table "{\"other.sh\": [\"$SG\"]}"
expect "two missing entries are both named" 1 "$MISSING gate.sh, lib/common.sh;" "$T/c0.json"
list_table "{\"gate.sh\": [\"$SG\"], \"lib/common.sh\": [\"$SC\"], \"unreached.sh\": [\"$BAD\"]}"
expect "an extra entry fails, naming the script" 1 "$EXTRA unreached.sh;" "$T/c0.json"
list_table "{\"gate.sh\": [\"$BAD\"], \"lib/common.sh\": [\"$SC\"]}"
expect "a wrong checksum fails, naming the script" 1 "$CHANGED gate.sh;" "$T/c0.json"
eq "  ... and only that is reported" 1 "$(grep -c . "$T/err")"
list_table "{\"gate.sh\": [\"$SC\"], \"lib/common.sh\": [\"$SG\"]}"
expect "two checksums swapped are both named" 1 "$CHANGED gate.sh, lib/common.sh;" "$T/c0.json"
list_table "{\"gate.sh\": [\"$BAD\"], \"gone.sh\": [\"$SG\"], \"gone-too.sh\": [\"$SG\"]}"
expect "three kinds at once: the missing script is named" 1 "$MISSING lib/common.sh;" "$T/c0.json"
expect "  ... and both extra ones" 1 "$EXTRA gone-too.sh, gone.sh;" "$T/c0.json"
expect "  ... and the changed one" 1 "$CHANGED gate.sh;" "$T/c0.json"
list_table "{\"skills/demo/scripts/gate.sh\": [\"$SG\"], \"lib/common.sh\": [\"$SC\"]}"
expect "a path from the repository's root isn't the path --list prints" 1 "$MISSING gate.sh;" "$T/c0.json"
list_table "$LIST1"
cp "$SK/scripts/lib/common.sh" "$T/common.keep"
echo 'common() { echo changed again; }' > "$SK/scripts/lib/common.sh"
expect "a script a gate script sources changing fails the list too" 1 "$CHANGED lib/common.sh;" "$T/c0.json"
cp "$T/common.keep" "$SK/scripts/lib/common.sh"

# What a list can get wrong in its form, and what the message says about it.
# Each is refused in the table and, with a sound table, in the base.
malformed() { # <case> <gate_scripts as raw JSON> <what the message says>
    list_table "$2"
    expect "$1 can't be decided" 2 "$TABLE is malformed: $3" "$T/c0.json"
    mv "$TABLE" "$T/badbase.json"
    list_table "$LIST1"
    expect "  ... nor in the base table" 2 "$T/badbase.json is malformed: $3" "$T/c0.json" --base-table "$T/badbase.json"
}
malformed "an empty list" '{}' "it is empty"
malformed "an array in place of the list" "[\"$SG\"]" "it is an array, not an object"
malformed "an empty array in place of the list" '[]' "it is an array, not an object"
malformed "a plain string among the entries" "{\"gate.sh\": \"$SG\", \"lib/common.sh\": [\"$SC\"]}" "gate.sh has a plain value"
malformed "a list with the digest among its entries" "{\"gate.sh\": [\"$SG\"], \"lib/common.sh\": [\"$SC\"], \"digest\": \"$GS1\"}" "digest has a plain value"
malformed "an array with no value" "{\"gate.sh\": [], \"lib/common.sh\": [\"$SC\"]}" "gate.sh has an empty array"
malformed "an array with two values" "{\"gate.sh\": [\"$SG\"], \"lib/common.sh\": [\"$SC\", \"$SC\"]}" "lib/common.sh has 2 values in its array"
malformed "a value that isn't a sha256" "{\"gate.sh\": [\"abc\"], \"lib/common.sh\": [\"$SC\"]}" "the value of gate.sh is not a sha256"
malformed "a checksum with a line before it" "{\"gate.sh\": [\"x\\n$SG\"], \"lib/common.sh\": [\"$SC\"]}" "the value of gate.sh is not a sha256"
malformed "a checksum with a newline after it" "{\"gate.sh\": [\"$SG\\n\"], \"lib/common.sh\": [\"$SC\"]}" "the value of gate.sh is not a sha256"
malformed "a checksum that is a number" "{\"gate.sh\": [7], \"lib/common.sh\": [\"$SC\"]}" "the value of gate.sh is not a sha256"
malformed "an object in place of the array" "{\"gate.sh\": {\"sha256\": \"$SG\"}, \"lib/common.sh\": [\"$SC\"]}" "gate.sh has something other than one checksum"
malformed "two faulty entries" "{\"gate.sh\": [], \"lib/common.sh\": \"$SC\"}" "gate.sh has an empty array, with no checksum; lib/common.sh has a plain value"
# jq reads the last of two equal names, and each of these ends in a sound one.
malformed "a script listed twice" "{\"gate.sh\": [\"$BAD\"], \"gate.sh\": [\"$SG\"], \"lib/common.sh\": [\"$SC\"]}" "gate.sh is listed more than once"
malformed "a digest followed by a list" "\"$GS1\", \"gate_scripts\": $LIST1" "gate_scripts is given 2 times"
malformed "a list followed by a digest" "$LIST1, \"gate_scripts\": \"$GS1\"" "gate_scripts is given 2 times"
malformed "an empty list followed by a digest" "{}, \"gate_scripts\": \"$GS1\"" "gate_scripts is given 2 times"
malformed "a list followed by another" "{\"gone.sh\": [\"$SG\"]}, \"gate_scripts\": $LIST1" "gate_scripts is given 2 times"
# The refusals above are about lists. A file that holds only digests is read
# as it always was, by its last one.
list_table "\"$BAD\", \"gate_scripts\": \"$GS1\""
expect "a digest given twice is read as before" 0 "" "$T/c0.json"
list_table "\"$GS1\", \"gate_scripts\": \"$BAD\""
expect "  ... by the last of the two" 1 "check-template-compat: gate-scripts: a script the template's gates or actions reach changed (digest $GS1); record the digest" "$T/c0.json"
list_table "\"abc\""
expect "a digest that isn't a sha256 can't be decided, as before" 2 "$TABLE isn't a compat table" "$T/c0.json"

# Every rule about the base, with the table and the base each in either form.
DIGEST1="\"$GS1\""
form() { if [ "$1" = list ]; then printf '%s' "$LIST1"; else printf '%s' "$DIGEST1"; fi; }
write() { # write <file> <compat> <fingerprints> <form>
    printf '{"compat": %s, "fingerprints": %s, "gate_scripts": %s}\n' "$2" "$3" "$(form "$4")" > "$1"
}
for tf in digest list; do for bf in digest list; do
    on="a $tf table on a $bf base"
    B1="$T/b1.json" B3="$T/b3.json"
    write "$B1" 1 "{\"$FP0\": 1}" "$bf"
    write "$B3" 3 "{\"$FP0\": 3}" "$bf"
    write "$TABLE" 1 "{\"$FP0\": 1}" "$tf"
    expect "$on: an unchanged structure holds" 0 "" "$T/c0.json" --base-table "$B1"
    write "$TABLE" 1 "{\"$FP0\": 1, \"$FPR\": 1}" "$tf"
    expect "$on: a new structure at the base's compat fails" 1 "check-template-compat: structure:" "$T/renamed.json" --base-table "$B1"
    write "$TABLE" 2 "{\"$FP0\": 1, \"$FPR\": 2}" "$tf"
    expect "$on: a new structure at a raised compat holds" 0 "" "$T/renamed.json" --base-table "$B1"
    write "$TABLE" 2 "{\"$FP0\": 1, \"$FPR\": 2}" "$tf"
    expect "$on: compat going down fails" 1 "check-template-compat: compat-down:" "$T/renamed.json" --base-table "$B3"
    write "$TABLE" 3 "{\"$FP0\": 2, \"$FPR\": 3}" "$tf"
    expect "$on: a renumbered structure fails" 1 "check-template-compat: renumbered:" "$T/renamed.json" --base-table "$B3"
    write "$TABLE" 2 "{\"$FP0\": 2}" "$tf"
    expect "$on: raising compat over the base's structure fails" 1 "check-template-compat: raise-needs-structure:" "$T/c0.json" --base-table "$B1"
done; done

# --print-list prints what the table takes, three lines per script, at the
# table's own indentation. --print keeps the digest.
bash "$CHECK" --template "$TPL" --compiled "$T/c0.json" --print-list > "$T/printed"
cat > "$T/want" <<EOF
{
  "fingerprint": "$FP0",
  "gate_scripts": {
    "gate.sh": [
      "$SG"
    ],
    "lib/common.sh": [
      "$SC"
    ]
  }
}
EOF
if diff "$T/want" "$T/printed" > "$T/diff"; then pass "--print-list prints three lines per script"; else fail "--print-list prints three lines per script" "$(cat "$T/diff")"; fi
{ printf '{\n  "compat": 1,\n  "fingerprints": {\n    "%s": 1\n  },\n' "$FP0"; sed '1,2d' "$T/printed"; } > "$TABLE"
expect "  ... and its lines pasted into a table hold" 0 "" "$T/c0.json"
eq "--print prints the digest, on one line" "{\"fingerprint\":\"$FP0\",\"gate_scripts\":\"$GS1\"}" "$(print "$T/c0.json")"

# scripts/ci/template-compat-table.sh in a repository of its own, whose
# origin/main holds this check and a digest table: each of the check's exit
# codes is the wrapper's. koto is a stand-in that hands back the fixture.
R="$T/repo"
mkdir -p "$R/scripts/ci" "$R/skills"
cp "$CHECK" "$R/scripts/"
cp "$REPO/scripts/ci/template-compat-table.sh" "$R/scripts/ci/"
cp -R "$SK" "$R/skills/coordinate"
RT="$R/skills/coordinate/koto-templates"
rm "$RT/demo.compat.json"
mv "$RT/demo.md" "$RT/coordinate.md"
jq '.states.a.gates.g.command |= sub("/demo/"; "/coordinate/")' "$T/c0.json" > "$T/wrapped.json"
printf '#!/bin/sh\necho "%s"\n' "$T/wrapped.json" > "$T/koto-stub"
chmod +x "$T/koto-stub"
FPW=$(print "$T/wrapped.json" | jq -r .fingerprint)
wrapped() { printf '{"compat": 1, "fingerprints": {"%s": 1}, "gate_scripts": %s}\n' "$FPW" "$1" > "$RT/coordinate.compat.json"; }
wrapped "$DIGEST1"
(cd "$R" && git init -q . && git add . \
    && git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm base \
    && git update-ref refs/remotes/origin/main HEAD) > "$T/git.out" 2>&1 || fail "the wrapper's fixture repository" "$(cat "$T/git.out")"
wrap() { (cd "$R" && env -u CI_BASE_REF -u CI_BASE_SHA KOTO_BIN="$T/koto-stub" bash scripts/ci/template-compat-table.sh) > "$T/out" 2> "$T/err"; echo $?; }
eq "the CI wrapper passes a digest table on a digest base" 0 "$(wrap)"
wrapped "$LIST1"
eq "the CI wrapper passes a list table on a digest base" 0 "$(wrap)"
wrapped "{\"gate.sh\": [\"$BAD\"], \"lib/common.sh\": [\"$SC\"]}"
eq "the CI wrapper fails a wrong checksum with the check's 1" 1 "$(wrap)"
grep -qF "$CHANGED gate.sh;" "$T/err" && pass "  ... for that reason" || fail "  ... for that reason" "$(cat "$T/err")"
wrapped '{}'
eq "the CI wrapper fails a malformed list with the check's 2" 2 "$(wrap)"
grep -qF "coordinate.compat.json is malformed: it is empty" "$T/err" && pass "  ... for that reason" || fail "  ... for that reason" "$(cat "$T/err")"

echo; echo "check-template-compat: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
