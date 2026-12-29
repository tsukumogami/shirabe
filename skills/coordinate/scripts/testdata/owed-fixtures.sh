# owed-fixtures.sh -- the acme/owed misbehavior findings, one per owed step,
# for /coordinate's script tests. Sourced after test-lib.sh. Not shipped
# behaviour.
#
# of_build builds them with scripts/misbehavior_test.sh --keep (the fixtures
# its read --owed case lists: 701 closable, 702 stopgap-live, 703 settled,
# 704/706/707 ask-expired, 705 ask-pending, 708/709/719 ask-owed,
# 710/711/716/718 person-owed, 712/713/717 fix-pending, 714 settled, 715
# closable, 720 skipped as edited, 721 another opener's), then re-keys every
# one but 721 so the coordinator session OF_SESSION opened it: the record's
# opener becomes the first 16 hex of the sha256 of OF_SESSION, each audit
# comment's body digest is recomputed, and an edited issue stays edited. Read
# by OF_SESSION, 710 and 711 are then judge-owed: the run recorded them, so its
# own judgment comes before a person's.
#
# It puts a gh, a koto and an `owed` first on PATH:
#   gh    `gh api <path>` and `gh api graphql` (misbehavior.sh's reads) from the
#         fixtures, and every other call to testdata/gh, the DB stand-in
#   koto  `decisions history` and `decisions show` (a person's answers) from
#         the fixtures' stand-in, and every other call to testdata/koto
#   owed  prints a running version of 1.0.0, which v1.0.0 releases 702's fix
#         and not 703's
# OF_SESSION is a found roadmap run on acme/owed (docs/roadmaps/ROADMAP-owed.md,
# every milestone Done on the default branch) whose record holds the Run rows
# the handover gate asks for and one Standing rule row, s1, the rule 702's
# and 703's stopgaps name. Its koto id is its own name. The clock is
# MISBEHAVIOR_NOW=2026-12-10T12:00Z.
#
# of_only <numbers...>: both searches find only those issues, so a test reads
# a chosen set; of_only with no number lists them all again.

OF_SESSION=coord-owed
OF_REPO=acme/owed
OF_DIR="$T/of"
OF_ALL="701 702 703 704 705 706 707 708 709 710 711 712 713 714 715 716 717 718 719 720 721"
OF_OLD=71d0aa93c2e5b6f4
OF_RULE='Run the check as its own command, read its exit, and tick only on a pass.'
OF_ROADMAP=docs/roadmaps/ROADMAP-owed.md

of_key() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }
of_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

# of_rekey <num>: the issue and its audit comments with the new opener.
of_rekey() {
    local f c n i d
    f="$OF_DIR/fx/$(of_key "repos/$OF_REPO/issues/$1")"
    c="$OF_DIR/fx/$(of_key "repos/$OF_REPO/issues/$1/comments?per_page=100&page=1")"
    jq --arg o "$OF_OLD" --arg r "$OF_REF" '.body |= gsub($o; $r)' "$f" > "$f.new" && mv "$f.new" "$f" || return 1
    n=$(jq length "$c") || return 1
    i=0
    while [ "$i" -lt "$n" ]; do
        jq --argjson i "$i" --arg r "$OF_REF" \
            '.[$i].body | capture("```json\n(?<j>[\\s\\S]*)\n```").j | fromjson | .finding.opener = $r' "$c" > "$OF_DIR/audit.json" || return 1
        d=$(jq -j '.finding | "Misbehavior finding \(.id)\n\n\(.observed)\n\n```json\n\(tojson)\n```\n"' "$OF_DIR/audit.json" | of_sha)
        jq --argjson i "$i" --slurpfile a "$OF_DIR/audit.json" --arg d "sha256:$d" \
            '.[$i].body = ("<!-- misbehavior/1 audit -->\n\n```json\n" + ($a[0] | .body = $d | tojson) + "\n```\n")' \
            "$c" > "$c.new" && mv "$c.new" "$c" || return 1
        i=$((i + 1))
    done
}

of_only() {
    local q nums=("$@")
    [ $# -gt 0 ] || read -r -a nums <<<"$OF_ALL"
    for q in "repo:$OF_REPO label:misbehavior-finding is:issue" "repo:$OF_REPO \"misbehavior/1\" in:body is:issue"; do
        jq -n --arg r "$OF_REPO" '$ARGS.positional | map(tonumber)
            | {total_count: length, incomplete_results: false,
               items: map({number: ., repository_url: "https://api.github.com/repos/\($r)"})}' --args "${nums[@]}" \
            > "$OF_DIR/fx/$(of_key "search/issues?q=$(jq -rn --arg q "$q" '$q | @uri')&per_page=100&page=1")" || return 1
    done
}

# of_db: the DB's acme/owed and its roadmap, every milestone Done; again after
# a db_init.
of_db() {
    db '.repos["acme/owed"] = {private: false, default_branch: "main"}
        | .files["acme/owed"]["main:" + $p] = $t' --arg p "$OF_ROADMAP" \
        --arg t "$(printf -- '---\nstatus: Active\n---\n\n# ROADMAP: owed\n\n## Features\n\n### Feature 1: Loader\n**Dependencies:** None\n**Status:** Done\n')"
}

of_build() {
    local n
    # Built without test-lib.sh's stand-ins on PATH: the builder's own guard
    # probes the koto it finds, which must not be testdata/koto.
    PATH=${PATH#"$HERE/testdata:"} bash "$PLUGIN_ROOT_REAL/scripts/misbehavior_test.sh" --keep "$OF_DIR" > "$T/of.log" 2>&1
    [ -s "$OF_DIR/fx/$(of_key "repos/$OF_REPO/issues/721")" ] && [ -x "$OF_DIR/bin/gh" ] && [ -x "$OF_DIR/fakekoto/koto" ] \
        || { echo "owed-fixtures: misbehavior_test.sh --keep built no acme/owed fixtures" >&2; tail -20 "$T/of.log" >&2; return 1; }
    printf '%s' "$OF_SESSION" > "$OF_DIR/session.in"
    OF_REF=$(of_sha < "$OF_DIR/session.in" | cut -c1-16)
    for n in $OF_ALL; do
        [ "$n" = 721 ] || of_rekey "$n" || { echo "owed-fixtures: cannot re-key #$n" >&2; return 1; }
    done

    mkdir -p "$T/ofbin"
    cat > "$T/ofbin/gh" <<EOF
#!/usr/bin/env bash
if [ "\${1-}" = api ] && { [ \$# -eq 2 ] || [ "\${2-}" = graphql ]; }; then exec "$OF_DIR/bin/gh" "\$@"; fi
exec "$HERE/testdata/gh" "\$@"
EOF
    cat > "$T/ofbin/koto" <<EOF
#!/usr/bin/env bash
case "\${1-} \${2-}" in "decisions history"|"decisions show") exec "$OF_DIR/fakekoto/koto" "\$@" ;; esac
exec "$HERE/testdata/koto" "\$@"
EOF
    printf '#!/bin/sh\necho "owed 1.0.0"\n' > "$T/ofbin/owed"
    chmod +x "$T/ofbin/gh" "$T/ofbin/koto" "$T/ofbin/owed"
    PATH="$T/ofbin:$PATH"
    KOTO_FX="$OF_DIR/kotofx" MISBEHAVIOR_NOW=2026-12-10T12:00Z
    export PATH KOTO_FX MISBEHAVIOR_NOW

    db_init
    of_db
    found_session "$OF_SESSION" "$(jq -nc --arg p "$PLUGIN_ROOT_REAL" --arg r "$OF_ROADMAP" \
        '{SCOPE: "roadmap", ROADMAP: $r, DISCIPLINE: "", HOST_REPO: "acme/owed", PLUGIN_ROOT: $p}')"
    printf '%s' "$OF_SESSION" > "$KOTO_STORE/sessions/$OF_SESSION/.session_id"
    seed_session "$OF_SESSION" "$(record_json roadmap owed | jq -c --arg w "$OF_RULE" \
        '.run = ([{key: "arguments", value: "--roadmap docs/roadmaps/ROADMAP-owed.md"}, {key: "cap", value: "2"},
                 {key: "reports-to", value: "the human"}, {key: "coordinator", value: "coord-owed"},
                 {key: "role", value: "manager"}]
                | map(. + {set_by: "the human", set: "2026-12-01T09:00Z"}))
        | .standing = [{standing: "s1", kind: "rule", on: "", until: "", what: $w, owner: "", relayed_by: "",
                       set: "2026-12-01T09:00Z",
                       source: "skill acme/owed skills/demo/SKILL.md 0123456789abcdef0123456789abcdef01234567"}]')"
}
