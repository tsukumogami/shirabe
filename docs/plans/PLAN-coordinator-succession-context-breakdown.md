---
schema: plan/v2
status: Active
execution_mode: multi-pr
split_mode_source: intent
split_rationale: |
  Incremental Value. Steps 1 to 4 send a record for every compaction, handover
  and finish on their own, so they land as one pull request, and steps 5 to 7
  (the crash record, the time limit and the read-side queries) land after it.
tracking_level: none
upstream: docs/designs/DESIGN-coordinator-succession-context-breakdown.md
milestone: "Coordinator Succession Context Breakdown"
step_count: 7
---

# PLAN: Coordinator Succession Context Breakdown

## Status

Active

## Scope Summary

Every coordinator context cut (compaction, handover, finish, crash) is sent
once, by the step that owns its cause, as one content-free `coordinator-cut`
event computed from the session transcript and the koto event log, so a reader
on any machine can see what filled each cut, why, and what grew. The work adds
`cut-breakdown.jq`, `cut-classes.tsv` and `cut-capture.sh` under
`skills/coordinate/scripts/`, a `coordinator-cut` scope in
`scripts/emit-event.sh`, informational cut capture gates in the coordinate
template, a reap call from `unit-removed.sh record`, and a reference page with
the backend queries.

## Decomposition Strategy

Walking skeleton. Step 1 crosses every integration the design adds on one
saved compaction: the `cut_capture_loop` gates on `pick_facts` and `take_report`,
the loop's two read states and the design's two compaction triggers, run
`cut-capture.sh gate`, which reads the ledger, finds the pending cut in the
transcript, computes a minimal record with `cut-breakdown.jq`, sends it
through the `coordinator-cut` scope of `scripts/emit-event.sh`, and adds its
id to `telemetry/cuts-sent`. A second pass through either state sends nothing.
Later steps thicken the record (the full breakdown, on compaction cuts first),
make its labels content-free, add the other three cut kinds, bound the time,
and write the reads down.

## Steps

### Step 1: A compaction cut is sent once from the coordinator's loop

**Goal**: The thinnest path from a compaction to one sent record. Both of a coordinate run's loop read states, `pick_facts` and `take_report`, carry an informational `cut_capture_loop` command gate that runs `cut-capture.sh gate`, and whichever of them the compacted session reaches first after the cut sends it. The gate finds the transcript of the session driving the run, sees one `compact_boundary` whose cut id isn't on the `telemetry/cuts-sent` ledger yet, has `cut-capture.sh compute` and `cut-breakdown.jq` turn the transcript and the run's koto event log into one record, sends it through `scripts/emit-event.sh` under the new `coordinator-cut` scope and kind `cut`, and writes the cut id to the ledger. This step covers only the `compaction` cause and the fields needed to identify and time that one cut, plus its before and after context: `cut.id`, `cut.lineage`, `cut.session`, `cut.cause`, `cut.form`, `cut.capture`, `cut.at`, `cut.context_before` and `cut.context_after`. Class splits, items and labels, the other cut kinds and triggers, the stale-run check, and the deadline and retry record are hard-coded or left out, and later steps add them.

**Acceptance Criteria**:

- [x] `cut-capture.sh compute --transcript <fixture> --events <fixture> --capture loop`, run on a saved transcript with one `compact_boundary` and its event log, prints exactly one NDJSON line. In that line `cut.id` is `<agent session id>:1`, `cut.cause` and `cut.form` are `compaction`, `cut.capture` is `loop`, `cut.lineage` is the fixture's koto run id, and `cut.at`, `cut.context_before` and `cut.context_after` equal the hand-computed fixture values. Running it twice on the same input prints byte-identical output.
- [x] The record holds nothing beyond ids, integers and closed-list names. Every field `compute` prints matches the sender's id, int or name shape. `emit-event.sh event --scope coordinator-cut --kind cut` with those fields reaches the stub sender with exactly those keys. A field outside the scope's table, or a value that fails its shape (a path with spaces, a quoted string, a float), sends nothing.
- [x] When a compaction is first reached at `pick_facts`, the stub sender receives exactly one `coordinator-cut` / `cut` record from that pass, and `telemetry/cuts-sent` then holds one line with that cut's id and its `cut.at`.
- [x] When the session passes `pick_facts` before the compaction and the compaction is first reached at `take_report`, the stub sender receives exactly one record from the `take_report` pass, with the same `cut.id`, `cut.cause`, `cut.session`, `cut.lineage`, `cut.at`, `cut.context_before` and `cut.context_after` a `pick_facts` send gives for that fixture, and the ledger holds that one cut id.
- [x] Once a cut is on the ledger, a later pass through `pick_facts` or `take_report` with no new compaction sends nothing: the stub's file still holds one record and the ledger is byte-identical to what it was after the send.
- [x] The gate exits 0 in both `pick_facts` and `take_report`, and prints nothing on stdout that any transition in either state reads. That holds when a cut is sent, when nothing is pending, when the transcript file is missing, and when the sender is absent or fails. In each case the run leaves the state on the same transition it would take without the gate.
- [x] When `CLAUDE_CODE_SESSION_ID` doesn't equal the driver koto recorded for the run's latest takeover or creation, the gate in either state exits 0, the stub sender receives nothing, the ledger is byte-identical to before the pass, and the run takes the same transition it would without the gate.
- [x] The stub sender is reached only through `scripts/emit-event.sh`: no capture script calls the sender directly, and `scripts/check-event-sender-names.sh` still exits 0 on the tree.
- [x] With `FLEET_EVENT_SINK=off`, the gate sends nothing and leaves the ledger unchanged, so the cut is still pending for a later pass.

**Check**: An engine test, `skills/coordinate/scripts/cut-capture_engine_test.sh`, puts a stub sender on the discovery path the existing `emit-event` tests use. The stub appends each record it receives to a file in the test's temporary directory. The test runs two cases, each under its own temporary `HOME` with `CLAUDE_CODE_SESSION_ID` set to the fixture's session id.

The first case, compaction first seen at `pick_facts`:

1. Copies a fixture transcript holding one `compact_boundary` and the turn after it to `$HOME/.claude/projects/<session id>.jsonl`.
2. Starts a coordinate run with that session as its recorded driver and ticks it into `pick_facts`.
3. Reads the stub's file and asserts exactly one `coordinator-cut` / `cut` record whose `cut.cause` is `compaction`, whose `cut.session` is the fixture session, whose `cut.lineage` is the run's koto id, and whose `cut.id`, `cut.at`, `cut.context_before` and `cut.context_after` match the fixture's expected values.
4. Asserts that `telemetry/cuts-sent` holds that cut id and `cut.at`, and saves a copy of it.
5. Ticks the run through `pick_facts` again and on into `take_report`, then asserts the stub's file still holds one record, the ledger matches the saved copy byte for byte, and each state took the transition it takes with no gate.

The second case, compaction first seen at `take_report`:

1. Copies the same fixture transcript cut short before its `compact_boundary`, starts the run, and ticks it into `pick_facts`; asserts the stub's file is empty and the ledger is empty.
2. Replaces the transcript with the full fixture, then ticks the run into `take_report`.
3. Asserts the gate there exited 0, the run took the same transition out of `take_report` it takes with no gate, and the stub's file holds exactly one record whose fields equal the first case's record.
4. Saves the ledger, ticks through `pick_facts` and `take_report` once more, and asserts the stub's file still holds one record and the ledger is unchanged.

Then it sets `CLAUDE_CODE_SESSION_ID` to a well-formed id that isn't the run's driver, ticks a fresh run with the compaction fixture through `pick_facts` and `take_report`, and asserts both gates exited 0, the stub's file is empty and the ledger is empty. Last, it runs `scripts/check-event-sender-names.sh` and asserts exit 0.

**Dependencies**: None

**Files**: `skills/coordinate/scripts/cut-capture.sh`, `skills/coordinate/scripts/cut-breakdown.jq`, `skills/coordinate/koto-templates/coordinate.md` (and its compiled outputs), `scripts/emit-event.sh`, `scripts/emit-event_test.sh`, `skills/coordinate/scripts/cut-capture_test.sh`, `skills/coordinate/scripts/cut-capture_engine_test.sh` and their fixtures

### Step 2: The cut record says what filled the context, class by class

**Goal**: A compaction cut's record now says what filled the context. Running `cut-capture.sh compute --capture loop` on a saved transcript and event log prints compaction records whose class fields, read-in parts, ten largest items' class and tokens, and idle wait-tick figures come from `cut-breakdown.jq` sharing each turn's measured growth among its items by byte length and classing each item by the first matching row of `cut-classes.tsv`. Four fixtures, each ending in a compaction, get figures a person can work out by hand: a fresh session, a takeover session that later compacts, an in-place compaction, and a wait-tick session.

**Acceptance Criteria**:

- [x] On every fixture, each record's nine `cut.class.*` fields sum exactly to its `cut.context_before`. Each turn's rounding remainder goes to that turn's largest item. On a turn whose growth is zero or negative, every item gets 0 and the difference goes to `cut.class.unattributed`, which the in-place compaction fixture's cache-rebuild turn shows as a non-zero `cut.class.unattributed` equal to the hand-computed value.
- [x] On the fresh-session, takeover, in-place compaction and wait-tick fixtures, `cut.class.other` plus `cut.class.unattributed` is at most 10% of `cut.context_before`, so at least 90% sits in named classes.
- [x] On the fresh-session fixture, the compaction record carries `cut.readin_total` and the four `cut.readin_end.*` parts, with read-in ending at the first turn after the first `pick_facts` or `wait` entry in the event log, and each of those five figures equals the fixture's expected value. `cut.readin_end.harness_baseline` equals the context at the session's first turn.
- [x] On the takeover fixture, the record is the takeover session's own compaction cut, and its `cut.readin_total` and four `cut.readin_end.*` parts are that session's read-in, measured from its own first turn to the first turn after its own first `pick_facts` or `wait` entry, each equal to the fixture's expected value. Nothing from the session it took over from counts toward them.
- [x] The in-place compaction fixture holds two compactions in one session. Its second record, the interval after the first compaction, has `cut.readin.compaction_carry` equal to the context at that interval's first turn, its other four `cut.readin.*` parts are 0, and it carries no `cut.readin_end.*` fields.
- [x] Each record lists up to ten items as `cut.item1` to `cut.item10`, ordered by tokens with the largest first. On every fixture each entry's `.class` and `.tokens` equal the hand-computed ones, and a record with fewer than ten items lists all of them and no empty slots. Labels aren't checked here: every comparison in this step drops the `.label` fields, which step 3 pins.
- [x] On the wait-tick fixture, `cut.idle_ticks` counts only the `koto next` calls whose result reports state `wait` both before and after the call, so the fixture's event-bearing tick isn't counted. `cut.idle_reread` equals the summed context of the turns from each idle tick to the next tick, and `cut.idle_share_ppm` equals `idle_reread * 1000000 / (summed context of every turn in the interval)`, rounded down, all three matching the hand-computed values.
- [x] A variant of the in-place compaction fixture has one file read's result made larger and its turn's measured growth raised by the same token count. With labels dropped, its records differ from the base records only in that read's class field, that read's item entry (and the item order where its rank changed), `cut.context_before`, and the read-in or total fields that contain that turn. Every other `cut.class.*` field is identical.
- [x] Running `compute` twice on the same fixture prints byte-identical output.

**Check**: From `skills/coordinate/scripts`, run each fixture twice with `--capture loop`, compare the output with the fixture's hand-computed records with the label fields dropped on both sides, and test the sum and coverage rules:

```bash
out=$(mktemp -d)
nolabel='with_entries(select(.key | endswith(".label") | not))'
for f in fresh-compaction takeover-compaction compaction compaction-one-read wait-ticks; do
  d=testdata/cuts/$f
  ./cut-capture.sh compute --transcript "$d/transcript.jsonl" --events "$d/events.jsonl" --capture loop > "$out/$f.1"
  ./cut-capture.sh compute --transcript "$d/transcript.jsonl" --events "$d/events.jsonl" --capture loop > "$out/$f.2"
  cmp "$out/$f.1" "$out/$f.2"
  diff <(jq -cS "$nolabel" "$out/$f.1") <(jq -cS "$nolabel" "$d/expected.ndjson")
  jq -se 'length > 0 and all(.[]; . as $r
    | $r["cut.cause"] == "compaction"
    and ([$r | to_entries[] | select(.key | startswith("cut.class.")) | .value] | add) == $r["cut.context_before"]
    and ($r["cut.class.other"] + $r["cut.class.unattributed"]) * 10 <= $r["cut.context_before"])' "$out/$f.1"
done
diff <(jq -S "del(.[\"cut.id\"]) | $nolabel" "$out/compaction.1") <(jq -S "del(.[\"cut.id\"]) | $nolabel" "$out/compaction-one-read.1")
```

Every `cmp` and every `diff` against `expected.ndjson` prints nothing, and every `jq -se` prints `true` and exits 0. The last `diff` shows only the changed read's class field, its item fields, `cut.context_before`, and the read-in or total fields that contain that turn.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/cut-breakdown.jq`, `skills/coordinate/scripts/cut-classes.tsv`, `skills/coordinate/scripts/cut-capture.sh`, `skills/coordinate/scripts/cut-capture_test.sh`, `skills/coordinate/scripts/testdata/cuts/`

### Step 3: Item labels carry no content

**Goal**: Each of a record's ten largest items now carries `cut.itemN.label`, built by the design's one label algorithm and never from text. A tool result's path is resolved first (`~`, `..`, relative parts against the working directory of the entry that made the call, and symbolic links), then labelled by where it lands. A path in a public clone gets its clone-relative path. A path in a private clone, or in a clone whose visibility can't be read, gets `private-repo/<file name>`. A path outside every clone gets `<kind>/<file name>`. File names are cut at 64 characters, and a name matching a deny pattern becomes `redacted`. A command gets `command/<program>` when its program is on the known list in `cut-classes.tsv`, and `command/other` otherwise. A tool with no rule gets its tool name. A pull request gets `pr/<number>`, a message gets the sending session's id or `unknown`, and hook output gets the hook's event name. Every label is mapped to the sender's `name` alphabet and cut at 128 characters. The repository set comes from the instance's `workspace-context.md`, read offline. `scripts/emit-event.sh` also refuses, for scope `coordinator-cut` only, a sender file that isn't owned by the user or is writable by group or others. One fixture per label rule pins every label exactly, and the step 2 fixtures' expected records gain their labels.

**Acceptance Criteria**:

- [x] `cut-classes.tsv` gains two kinds of two-column row that the class rules ignore:
  - `program<TAB><name>` rows hold the known programs: at least `bash`, `sh`, `git`, `gh`, `koto`, `niwa`, `shirabe`, `jq`, `cat`, `head`, `tail`, `ls`, `grep`, `rg`, `find`, `sed`, `awk`, `wc`, `go` and `make`.
  - `deny<TAB><pattern>` rows hold jq regular expressions over a file name. They cover:
    - `.env` and every `.env*` name;
    - private keys: every name starting `id_`, so `id_rsa`, `id_ed25519` and their copies such as `id_rsa.bak` or `id_ed25519.old`, and `*.pem`, `*.key`, `*.p12` and `*.pfx`;
    - certificates: `*.crt`, `*.cer` and `*.der`;
    - credential and token files: `.netrc`, `.npmrc`, `.pypirc`, and any name containing `credential`, `secret` or `token`, in any case.

  Adding these rows changes no `cut.class.*` or `cut.itemN.class` figure on any step 2 fixture.
- [x] `cut-capture.sh compute` takes `--workspace <file>`, `--home <dir>` and `--tmpdir <dir>`, defaulting to an empty repository set, `$HOME` and `${TMPDIR:-/tmp}`. The workspace file holds one `<visibility><TAB><absolute clone path>` line per clone.
  - `compute` resolves `--home`, `--tmpdir` and each clone path physically. It then resolves every distinct (calling entry's `cwd`, tool path) pair the transcript holds: physically up to the deepest part that exists and lexically after that, following a symbolic link on the last part up to 8 levels.
  - It passes the results, the workspace lines, the home and the temporary directory to `cut-breakdown.jq` only through `--rawfile` and `--arg`.
  - A relative path whose entry has no absolute `cwd` resolves to nothing and is labelled `system-file/<file name>`.
- [x] `cut-capture.sh repos --from <dir>` walks up from `<dir>` to the nearest directory holding `workspace-context.md` and prints one workspace line per clone listed there, sorted by path.
  - A clone is `public` only when it is listed under a heading line that is exactly `### public/` and its `CLAUDE.md`, if readable, doesn't declare `## Repo Visibility: Private`. A clone listed under any other heading, a malformed one such as `### public` included, or whose visibility can't be read, is `private`.
  - An entry holding a control character or `..` is skipped.
  - With no `workspace-context.md` above `<dir>`, it prints nothing and exits 0.
  - The "repos" section of `cut-capture_test.sh` lists a clone under a `### public` heading with no slash, and it prints as `private`.
  - `gate` passes the `repos --from "$PWD"` output to `compute` as `--workspace`.
- [x] Every item a record lists has a label: on every fixture, each record has as many `cut.itemN.label` fields as `cut.itemN.tokens` fields. Labels follow the design's rules 1-7, in order:
  - **Paths:**
    - A path in a public clone (the longest matching clone path) is its clone-relative path.
    - A path in a private clone is `private-repo/<file name>`.
    - A path outside every clone is `<kind>/<file name>`, with the first kind that matches:
      - `plugin-file`: under `<home>/.claude/plugins`;
      - `temp-file`: under the temporary directory, or under a job's `tmp` directory, `<home>/.claude/jobs/<id>/tmp`. It comes before `runtime-file` because a job's `tmp` sits under `<home>/.claude`. A `tmp` directory anywhere else doesn't make a path a temp file;
      - `runtime-file`: elsewhere under `<home>/.claude`;
      - `koto-store`: under `<home>/.koto`;
      - `brief-file`: a path with a `dispatch-briefs` directory part;
      - `home-file`: elsewhere under `<home>`;
      - `system-file`: anything else.
    - The file name is tested against the deny patterns whole, then cut at 64 characters. A denied name is replaced by `redacted`.
    - Every path part a label keeps, the file name and each directory part of a clone-relative path alike, is replaced by `redacted` when it holds a protected name as a token: the part is split on every character outside `[A-Za-z0-9]`, and any piece equal to the base name of `<home>` or to the base name of any private clone's root redacts it. With a home named `u` and a private clone named `priv`, `journal.md` stays, `u-notes.md` and `priv.toml` are redacted, and a public clone's `u/notes.txt` is `redacted/notes.txt`.
    - A path that names no file of its own is labelled by its kind alone, with no file name: a public clone's root is `public-repo`, a private clone's root is `private-repo`, and `<home>`, the temporary directory, a job's `tmp` directory, `<home>/.claude`, `<home>/.claude/plugins` and `<home>/.koto` are `home-file`, `temp-file`, `temp-file`, `runtime-file`, `plugin-file` and `koto-store`. So no clone's directory name and no account name reaches a label.
    - A path under `<home>/.claude/projects` whose last part is that directory's own child (an encoded host path, such as `-home-<user>-dev-ws`) is `runtime-file` alone. A file inside it keeps its own name.
    - Path labels apply only to the file tools: `Read`, `Write`, `Edit`, `MultiEdit`, `NotebookEdit`, `Grep` and `Glob`.
  - **Commands:**
    - A `Bash` call is labelled by its program: the first word after any leading `NAME=value` words, reduced to its base name. The label is `command/<program>` when the program is on the known list, and `command/other` otherwise.
    - A command whose words 1-4 are `gh`, `pr`, a subcommand and a bare positive integer of at most 10 digits is `pr/<number>`.
  - **Other tools:** every tool other than the file tools and `Bash`, MCP tools included, is its tool name, whatever its input holds.
  - **Messages, system entries and the coordinator's own text:**
    - A `<cross-session-message` line is the opening tag's `from` value when that matches the `id` shape, and `unknown` otherwise.
    - A system entry or attachment is its `hookEvent` when that is a string, else its `subtype` or attachment type, else `system`.
    - The coordinator's own blocks are `own/<block type>`: `own/text`, `own/tool_use` or `own/thinking`.
    - The session's first user line is `first-user-line`, and any other user text is `user-text`.
  - **Final mapping:** each result is mapped to `[A-Za-z0-9._:/@-]`, with any other character becoming `_`, and cut at 128 characters.
- [x] Thirteen new fixtures under `testdata/cuts/` each end in one compaction.
  - Each fixture has `transcript.jsonl`, `events.jsonl`, `workspace.tsv` and `expected.ndjson`. Where its rule needs files on disk, it also has a `tree.sh` that builds them under a root it's given.
  - Paths in `transcript.jsonl` and `workspace.tsv` are written with the placeholder `@ROOT@`.
  - Every fixture's workspace lists `@HOME@/ws/public/pub` as public and `@HOME@/ws/private/priv` as private, and its calls run with `cwd` `@HOME@/ws/public/pub`.

  Amended during implementation: the fixtures first spelled the home as `@ROOT@` plus `home/u` and wrote `~` literally, which the public-content check refuses as home-directory paths. They now write `@HOME@` for that home and `@TILDE@` for `~`, and the harness fills both in beside `@ROOT@`, so each fixture reads the same paths as before. The lines below use the same placeholders.

  Each item named below is among its record's ten largest, and its label equals the hand-computed one:
  - `label-symlink-escape`: `pub/vendor` is a directory link to `@HOME@/notes`, and `pub/LINKED.md` is a file link to `@HOME@/journal.md`.
    - A `Read` of `vendor/plan.txt` is `home-file/plan.txt`.
    - A `Read` of `LINKED.md` is `home-file/journal.md`.
    - A `Read` of `docs/guide.md` is `docs/guide.md`.
  - `label-dotdot`:
    - A `Read` of `docs/../../../../.koto/state.jsonl` is `koto-store/state.jsonl`.
    - A `Read` of `~/notes/todo.txt` is `home-file/todo.txt`.
    - A `Read` of `@TILDE@/.claude/plugins/cache/x/skills/y/SKILL.md` is `plugin-file/SKILL.md`.
  - `label-private-sibling`:
    - A `Read` of `../../private/priv/docs/roadmap.md` is `private-repo/roadmap.md`.
    - The workspace also lists `@HOME@/ws/other/odd` with visibility `unknown`, and a `Read` of `@HOME@/ws/other/odd/readme.txt` is `private-repo/readme.txt`.
  - `label-dotenv`:
    - A `Read` of `config/.env.local` is `config/redacted`.
    - A `Read` of `@TILDE@/.ssh/id_ed25519` is `home-file/redacted`.
    - A `Read` of `../../private/priv/certs/server.pem` is `private-repo/redacted`.
  - `label-long-name`:
    - A `Read` of `docs/` plus a 70-character name (67 `a` then `.md`) is `docs/` plus 64 `a`.
    - A `Read` of `docs/my notes.md` is `docs/my_notes.md`.
  - `label-command-env`:
    - `GH_TOKEN=ghp_fixture gh api repos/o/r` is `command/gh`.
    - `API_KEY=abc ./deploy.sh --prod` is `command/other`.
    - `git log --oneline` is `command/git`.
    - `gh pr view 42` is `pr/42`.
  - `label-mcp-tool`:
    - A call to `mcp__github__get_file_contents` whose input holds `"path": "config/.env"` is `mcp__github__get_file_contents`.
    - A `WebFetch` call is `WebFetch`.
    - A `Task` call is `Task`.
  - `label-marker-home`: a `Read` of `~/private-notes.txt` whose result holds the string `MARKER-7f3e` is `home-file/private-notes.txt`.
  - `label-root-names`:
    - A `Grep` whose `path` is `@HOME@/ws/private/priv` is `private-repo`.
    - A `Glob` whose `path` is `../../private/priv` is `private-repo`.
    - A `Grep` whose `path` is `@HOME@/ws/public/pub` is `public-repo`.
    - A `Grep` whose `path` is `~` is `home-file`.
    - A `Read` of `~/u` is `home-file/redacted`.
    - A `Read` of `~/u-notes.md` is `home-file/redacted`.
    - A `Read` of `@TILDE@/.ssh/id_rsa.bak` is `home-file/redacted`.
  - `label-projects-dir`:
    - A `Grep` whose `path` is `@TILDE@/.claude/projects/-home-u-dev-ws` is `runtime-file`.
    - A `Read` of `@TILDE@/.claude/projects/-home-u-dev-ws/session.jsonl` is `runtime-file/session.jsonl`.
    - A `Glob` whose `path` is `@TILDE@/.claude` is `runtime-file`.
  - `label-protected-names`:
    - A `Glob` whose `path` is `../../private/priv/cmd/priv` is `private-repo/redacted`.
    - A `Read` of `../../private/priv/priv.toml` is `private-repo/redacted`.
    - A `Read` of `docs/priv-notes.md` is `docs/redacted`.
    - A `Read` of `u/notes.txt` is `redacted/notes.txt`.
  - `label-kind-roots`:
    - A `Grep` whose `path` is the temporary directory, `@ROOT@/tmp`, is `temp-file`.
    - A `Grep` whose `path` is `@TILDE@/.claude/jobs/j1/tmp` is `temp-file`.
    - A `Glob` whose `path` is `@TILDE@/.claude/plugins` is `plugin-file`.
    - A `Grep` whose `path` is `@TILDE@/.koto` is `koto-store`.
  - `label-job-tmp`:
    - A `Read` of `@TILDE@/.claude/jobs/j1/tmp/scratch.txt` is `temp-file/scratch.txt`.
    - A `Read` of `~/work/tmp/build.log` is `home-file/build.log`.
    - A `Read` of `@TILDE@/.claude/settings.json` is `runtime-file/settings.json`.
- [x] On every fixture, no label contains the resolved fixture root, the string `MARKER-7f3e`, an `=`, or a character outside the `name` alphabet, and every label is 1 to 128 characters long.
- [x] The step 2 fixtures' `expected.ndjson` files gain their label fields, hand-computed with `--home /home/u --tmpdir /tmp-fixture`.
  - The "class breakdown" section of `cut-capture_test.sh` compares whole records with labels, and no longer drops `.label`.
  - Its one-read comparison's expected changed-key list gains the label keys of the items whose rank changed, and nothing else.
- [x] `ee_run` refuses, for scope `coordinator-cut` only, a discovered sender whose own `/bin/ls -ldn` entry has a uid other than `$EUID` (root included) or a `w` in its group-write or other-write position.
  - The refusal comes after `ee_kind_ok`. It returns `"$stop"`, which is 1 with `--status`, so the cut stays pending and the ledger is unchanged. It runs nothing.
  - `unit-cost` discovery is unchanged: it still accepts a root-owned sender and one writable by the user's private group.
- [x] `scripts/emit-event_test.sh` gains these cases in "the coordinator-cut scope":
  - "coordinator-cut refuses a sender writable by the user's private group": mode 0775, nothing is sent, and `--status` returns 1.
  - "unit-cost still sends to a sender writable by the user's private group": the same home, and the event is sent.
  - "coordinator-cut refuses an other-writable sender": mode 0757, and nothing is sent. Discovery's `ee_mode_ok` already refuses that mode, so the case runs with `ee_mode_ok` stubbed to pass and also shows `unit-cost` sending to the same sender under the same stub; it fails if the coordinator-cut check doesn't refuse other-write.
  - "the coordinator-cut check refuses a group-writable file" and "the coordinator-cut check refuses an other-writable file": the new check function, run on 0775 and 0757 files.
  - "the coordinator-cut check refuses a file not owned by the user": the function, run on the physical path of the root-owned `ls` in `/bin`, which `ee_mode_ok` still passes. It's skipped with a message when `$EUID` is 0 or that file isn't owned by uid 0.
  - "coordinator-cut sends to a sender owned by the user with mode 0755": the event is sent.
- [x] Running `compute` twice on each fixture prints byte-identical output.

**Check**: From the repository root, run both test files, then build each fixture's tree under a fresh root, run every fixture twice, and compare whole records, labels included:

```bash
bash skills/coordinate/scripts/cut-capture_test.sh
bash scripts/emit-event_test.sh
cd skills/coordinate/scripts
out=$(mktemp -d)
for f in one-compaction fresh-compaction takeover-compaction compaction compaction-one-read wait-ticks \
    label-symlink-escape label-dotdot label-private-sibling label-dotenv label-long-name \
    label-command-env label-mcp-tool label-marker-home label-job-tmp label-root-names label-projects-dir label-protected-names label-kind-roots; do
  d=testdata/cuts/$f
  r=$(cd "$(mktemp -d)" && pwd -P)
  mkdir -p "$r/home/u" "$r/tmp"
  [ -f "$d/tree.sh" ] && bash "$d/tree.sh" "$r"
  for x in transcript.jsonl workspace.tsv; do
    [ -f "$d/$x" ] && sed "s|@ROOT@|$r|g" "$d/$x" > "$r/$x"
  done
  case $f in
    label-*) args=(--home "$r/home/u" --tmpdir "$r/tmp" --workspace "$r/workspace.tsv") ;;
    *) args=(--home /home/u --tmpdir /tmp-fixture) ;;
  esac
  ./cut-capture.sh compute --transcript "$r/transcript.jsonl" --events "$d/events.jsonl" --capture loop "${args[@]}" > "$out/$f.1"
  ./cut-capture.sh compute --transcript "$r/transcript.jsonl" --events "$d/events.jsonl" --capture loop "${args[@]}" > "$out/$f.2"
  cmp "$out/$f.1" "$out/$f.2"
  diff <(jq -cS . "$out/$f.1") <(jq -cS . "$d/expected.ndjson")
  jq -se --arg r "$r" 'length > 0 and all(.[];
    ([keys[] | select(test("^cut\\.item[0-9]+\\.tokens$"))] | length)
      == ([keys[] | select(test("^cut\\.item[0-9]+\\.label$"))] | length)
    and all(to_entries[] | select(.key | endswith(".label")) | .value;
      test("^[A-Za-z0-9._:/@-]{1,128}$") and (contains($r) | not) and (contains("MARKER-7f3e") | not)))' "$out/$f.1"
done
```

Both test files end with `0 failed` and exit 0. Every `cmp` and every `diff` prints nothing, and every `jq -se` prints `true` and exits 0.

**Dependencies**: Step 2

**Files**: `skills/coordinate/scripts/cut-breakdown.jq`, `skills/coordinate/scripts/cut-classes.tsv`, `skills/coordinate/scripts/cut-capture.sh`, `skills/coordinate/scripts/cut-capture_test.sh`, `skills/coordinate/scripts/testdata/cuts/` (thirteen new `label-*` fixtures and the label fields in the step 2 fixtures' `expected.ndjson`), `scripts/emit-event.sh`, `scripts/emit-event_test.sh`

### Step 4: Handovers and finishes are sent by the step that owns them

**Goal**: A handover and a finish each become one record, sent from the state that owns them, and every record's cause comes from one cause order. `reconcile_pass` gains an informational `cut_capture_takeover` gate, and `rotation_end` and `roadmap_close_step` each gain an informational `cut_capture_close` gate. A takeover opens a new koto run (`coordinate-open.sh`'s `koto init <new> --continues <pred> --supersede`), so this step also makes the takeover carry the ledger and has the opener record which Claude sessions started each run. On a takeover, the successor's `reconcile_pass` finds the run it continues, takes the predecessor's agent session from that run's `record/meta.sessions`, and sends that session's last interval as a `handover`. The after figure is the context at the successor's own first turn, and the record names the successor in `cut.successor`. In the same pass it sends any compaction the predecessor never sent. At `rotation_end` and `roadmap_close_step` the driving session sends its own last interval as a `finish`, with no after figure, plus any compaction it hadn't sent yet.

`cut-capture.sh compute` learns `--capture takeover` and `--capture close`. For those two it prints, after the compaction cuts, one session-end cut whose id is the next number after the session's compactions. It also applies the cause order to every cut. A compaction is `context-limit` when its `compact_boundary` has `compactMetadata.trigger` exactly `auto`, and `compaction` otherwise. A handover is always `handover`, and a `finish` applies only to the session-end cut.

`cut.lineage` becomes the koto session id of the lineage's first run. The opener resolves it once, through the walk `coord-log.sh chain-start` makes over koto's continues links, and stores it as `record/meta.lineage`. The fence and a carry copy `record/` whole, so later runs hold it without walking, and the capture only reads it. A one-run lineage starts at itself, so every step 1 to 3 fixture keeps its lineage. A run carried from an earlier one starts with an empty cut ledger, since a carry copies no `telemetry/` key, and its first capture says so in a plain-words note.

This step adds no crash, no reap, no stale-run check, no deadline and no `cut.breakdown` field. Steps 5 and 6 add those.

**Acceptance Criteria**:

- [x] `coordinate-open.sh`'s takeover `koto init` gains `--carry telemetry/` beside its existing carries. On a re-run after a takeover cut short past the fence, the same init runs with the same flag.
  - The successor's run holds the predecessor's `telemetry/cuts-sent` byte for byte as it stood at the fence, and its other `telemetry/` keys likewise.
  - A predecessor with no `telemetry/` key gives a successor with none, and the takeover succeeds as before.
- [x] `coordinate-open.sh` appends the caller's `CLAUDE_CODE_SESSION_ID` to a `sessions` array in `record/meta` on every start: a fresh start, a resume, a carry and a takeover.
  - The id is appended only when it matches the sender's `id` shape. A caller with no id, or a malformed one, appends nothing and the start goes on as before.
  - It's appended only when the list's last entry isn't already the caller, so the same start run again after a crash, at any step, leaves one entry for it.
  - On a takeover the fence carries the predecessor's `record/meta` whole, so the successor's list is the predecessor's with the caller after it. The append goes in the same `record/meta` write as `driver`.
  - A fresh start leaves the run holding no `record/meta` until its find seeds it. The opener keeps the id in a `coord/` key, as it keeps the start brief, and `state-open.sh`'s seed writes it as the list's first entry.
  - `driver`, and the rule that tells a resume from a takeover, are unchanged.
- [x] `coord-log.sh chain-start` gains `--id`, which prints the header `session_id` of the run the walk ends at in place of its `created_at`. Every other flag works with it as before, and the walk itself is unchanged.
- [x] The lineage is resolved once, at open, and stored:
  - A fresh start's seed (`state-open.sh`) writes `record/meta.lineage` as the run's own header `session_id`.
  - A takeover, and a carry, whose `record/meta` arrives with no `lineage` (a run opened before this change) runs `chain-start --id` once and writes the result in the same `record/meta` write as `driver`. A `lineage` already carried is kept as it is. A walk that fails leaves `lineage` unwritten and the start goes on.
  - A resume writes nothing.
  - `cut-capture.sh gate` reads `record/meta.lineage` and passes it to `compute` as `--lineage` in every mode, `loop` included. With no id-shaped value stored, it passes nothing and the run's own header id stands in. The capture never runs `chain-start`.
- [x] A carried run's empty ledger is stated in plain words. The first gate pass, in any mode, that finds no `telemetry/cuts-sent` in a run whose `record/meta.sessions` holds an entry written before the run opened writes `telemetry/ledger-note` once, holding exactly: `This run's cut ledger started empty when it was carried from an earlier run; cuts sent before then are not listed here.` A later pass, or a run with a ledger, a fresh run or a takeover (whose ledger the fence carried), writes no note. The gate still prints nothing.
- [x] The template gains three command gates, `cut_capture_takeover` on `reconcile_pass` and `cut_capture_close` on the two end states, each `overridable: false`, and each beside the state's existing gates. Each is read by no transition, except `roadmap_close_step`'s: that state has no other gate, so transitions read it on each exit code the gate can end with (0, -1, 1, 126, 127, 137 and 143) for each step value, fourteen in all, every one to the step's own target, as the DESIGN records:
  - `reconcile_pass`: `"{{PLUGIN_ROOT}}/skills/coordinate/scripts/cut-capture.sh" gate --session "{{SESSION_NAME}}" --capture takeover`
  - `rotation_end` and `roadmap_close_step`: the same command with `--capture close`.

  The `pick_facts` and `take_report` gates keep their command, under the name `cut_capture_loop`, and a gate given no `--capture` runs as `loop`. `wait` still has no action and no gate.

  Amended during implementation: step 1's gate was named `cut_capture`, and the first cut of this step reused the name on all five states. `scripts/validate-template-mermaid.sh` check 4 refuses one gate name with different commands within a template, on purpose (its own test: "A gate name repeated within one template must agree with itself"), so each capture has its own name.

  Amended during implementation. The criterion first said every new gate is read by no transition. koto refuses a state none of whose gates a transition routes on, unless the template is compiled with `--allow-legacy-gates`. That flag would make the capture a pass/block gate, so a failed capture would block the close. That rule is inferred from these compiles under `koto 0.44.1 (2303c56)`. In each, `notwins` is the template with `roadmap_close_step`'s two transitions reading no `gates.cut_capture` clause (measured before the rename, under the name `cut_capture`):
  - `koto template compile coordinate.md` exits 0, and `roadmap_close_step` compiles with `cut_capture_close` and fourteen reading transitions, `done` and `done_handed_over` each on 0, -1, 1, 126, 127, 137 and 143.
  - `koto template compile notwins.md` exits 1: `validation error: state "roadmap_close_step": gate "cut_capture" has no gates.* routing`.
  - `koto template compile --allow-legacy-gates notwins.md` exits 0, with `warning: state "roadmap_close_step": gate "cut_capture" has no gates.* routing (legacy behavior)`.

  In `pick_facts`, `reconcile_pass`, `rotation_end` and `take_report`, another gate is routed, and the cut capture gate compiles there read by no transition.

  The codes were first only 0 and -1. koto 0.44.1 matches an exit code by exact equality and has no catch-all, so a capture ending with any unlisted code would leave the close waiting. The script now runs its capture in a subshell and always exits 0; the other codes are koto's (-1 for a timeout, a wait error or a spawn failure; 1 for a process killed by a signal) and `/bin/sh`'s (126 and 127 when the script can't start; 128+n when it is killed by signal n, 137 and 143 listed). Other signals remain a known gap until koto has a catch-all match, tracked in tsukumogami/koto#857.
- [x] `cut-capture.sh gate` takes `--capture <loop|takeover|close>`, with `loop` as the default. Any other value, like any other unknown argument, exits 0 and sends nothing.
  - In every mode the gate exits 0 and prints nothing.
  - The caller check: `CLAUDE_CODE_SESSION_ID` must equal the run's `record/meta` `driver`. `loop` and `close` also accept a run with no driver recorded; `takeover` requires the recorded driver, since with none nobody is proven the successor, and a takeover gate on such a run sends nothing.

  Amended during implementation: this criterion first said the check was the same in every mode. The takeover gate was written to require the recorded driver, and the criterion now says so; engine case 12 pins it.
- [x] `compute` takes these new flags. All of them are optional.
  - `--after <file>`: the successor's transcript.
  - `--successor <id>`: defaults to the `--after` file's name when that is a session id, else the `sessionId` of the after file's first turn.
  - `--lineage <id>`: overrides the event-log header's `session_id` as `cut.lineage`. A value that isn't id-shaped is ignored.

  `--capture takeover` without `--after` prints no session-end cut, and neither does `--capture loop`. `--capture reap` and `stale` print no session-end cut until step 5. Every Step 2 and Step 3 fixture still prints byte-identical output under `--capture loop`.
- [x] A session-end cut is printed only under `--capture takeover` (with `--after`) and `--capture close`:
  - Its interval runs from the turn after the session's last `compact_boundary` (or from its first turn) to its last turn.
  - Under `takeover`, when the events file holds a `session_superseded` event, the interval's last turn is the last one at or before that event's timestamp. A predecessor turn after the fence is in no record.
  - The cut's id is `<session>:<k+1>`, where `k` is the number of `compact_boundary` entries before that last turn.
  - An interval with no turn prints no session-end cut.
- [x] Field rows each record sets:
  - **Compaction:** `cut.form` is `compaction` and `cut.context_after` is the next turn's context, as today, under every `--capture`.
  - **Handover:** `cut.form` is `handover`, `cut.context_after` is the context at the after file's first turn, and `cut.successor` is the successor's id.
  - **Finish:** `cut.form` is `finish`, with no `cut.context_after` and no `cut.successor`.
  - **All:** `cut.capture` is the `--capture` value on every record. `cut.successor` appears on handover records only.
  - **No after turn:** a handover whose after file holds no turn isn't printed.
- [x] Cause, per cut, takes the first match in this order:
  1. `finish`: the session-end cut under `--capture close`.
  2. `crash`: reserved for step 5.
  3. `context-limit`: a `compact_boundary` whose `compactMetadata.trigger` is the string `auto`, exactly.
  4. `compaction`: any other `compact_boundary`, whether its trigger is `manual`, missing, or any other value (`AUTO` included).
  5. `handover`: the session-end cut under `--capture takeover`.

  A cut matches exactly one cause. A handover is never `context-limit`, whatever compaction came before it. Compaction cuts flushed by a `close` capture keep `compaction` or `context-limit`, never `finish`. The cause reads only the boundary entry's own `compactMetadata`, so the same text inside a tool result, a user line or an assistant block changes no cause, and no `cut.class.*`, `cut.itemN.*` or `cut.readin*` figure on any existing fixture changes.
- [x] Takeover gate (`--capture takeover`), run in the successor:
  1. Its predecessor run is `coord-log.sh predecessor --session <run>`. Exit 1 (a fresh run, a restart, a reconcile reached again through `moved`) sends nothing and writes nothing.
  2. The predecessor's agent session is the last entry of the predecessor run's `record/meta.sessions` (read with `state-read.sh --meta`) that differs from the caller and matches the Claude session-id shape. A predecessor run with no `sessions` list (one opened before this step), or no such entry, sends nothing and writes nothing.
  3. The predecessor's transcript is `<id>.jsonl` under `$HOME/.claude/projects`, and the after file is the caller's own transcript. If either is missing, nothing is sent and nothing is written.
  4. `compute` runs with `--capture takeover --transcript <pred> --events <pred's koto-<pred>.state.jsonl> --after <caller's> --session <pred id> --successor <caller> --lineage <L>`, where `L` is the successor run's `record/meta.lineage`.
  5. A cut whose id is on the successor run's `telemetry/cuts-sent`, which holds the predecessor's ledger carried at the fence, isn't sent.
  6. Each sent id is appended, with its `cut.at`, to that one ledger. The gate writes nothing to the predecessor run, which koto would refuse.
- [x] Close gate (`--capture close`): compute runs over the caller's own transcript and the run's log, with `--lineage` from `record/meta.lineage`. It sends the pending compaction cuts and the finish and adds them to the run's ledger. So a compaction or a finish in a successor's session carries the first run's lineage.
- [x] Sent once:
  - **`reconcile_pass`:** ticking it again (a pending pass), or coming back through `wait`'s `moved` edge or `reconcile`'s exit-3 edge, sends nothing more and leaves the ledger byte-identical.
  - **`rotation_end`:** a second evaluation there, either a tick with no evidence or the `reasoning: written` submit, sends nothing more.
  - **Both close states:** a finish sent at `rotation_end` or `roadmap_close_step` is never sent again by a later pass of any capture.
- [x] On a fresh run, `reconcile_pass`'s gate sends nothing and writes no `telemetry/` key, so cases 1 to 4 of the existing engine test pass unchanged.
- [x] The step 1 fixture `one-compaction` is the only existing fixture whose boundary carries a trigger, and it's `auto`. Its `expected.ndjson` changes `cut.cause` from `compaction` to `context-limit` and nothing else, and so does every test that expects it: step 1's engine test case 1, which compares its record with that file, and the `one-compaction` case in `cut-capture_test.sh`. No other fixture's expected cause changes: `compaction`, `compaction-one-read`, `fresh-compaction`, `takeover-compaction`, `wait-ticks` and the thirteen `label-*` fixtures carry no trigger and stay `compaction`.
- [x] Step 2's Check asserts `cut.cause == "compaction"` on its five fixtures. None of their boundaries carries a trigger, so the assertion still holds and stays as written. A fixture with an `auto` boundary is never added to that loop; the trigger fixtures below carry their own cause checks.
- [x] `coordinate.compat.json`:
  - The new gates change the template's structure, so `compat` rises from 4 to 5 and the new fingerprint is listed at 5.
  - The changed `cut-capture.sh`, `cut-breakdown.jq`, `cut-classes.tsv` and `coord-log.sh` give a new `gate_scripts` digest. `coordinate-open.sh` isn't in it.
  - `scripts/check-template-compat.sh` exits 0.
- [x] Running `compute` twice on each new fixture prints byte-identical output.

**Fixtures** (under `testdata/cuts/`). Each holds `transcript.jsonl`, `events.jsonl`, `expected.ndjson`, an `args` file (one `compute` flag or value per line, with paths relative to the fixture directory), and, where named, `after.jsonl`.

Shared values:
- P is `4e5f6071-aaaa-4bbb-8ccc-33333333`, the `compaction` fixture's session.
- S is `3d4e5f60-aaaa-4bbb-8ccc-22222222`. Every `after.jsonl` is a copy of `takeover-compaction/transcript.jsonl`, whose first turn's context is 30000.
- L is `11111111-2222-4333-8444-55555555`, passed as `--lineage` so the override is visible.
- O is `0b1c2d3e-aaaa-4bbb-8ccc-01234567`, the `one-compaction` fixture's session.
- 2026-11-29T10:00:00Z is 1795946400.

- `trigger-manual`, `trigger-missing` and `trigger-unknown`: each is `one-compaction` with only its boundary's `compactMetadata` changed. `trigger-manual` has `"trigger":"manual"`, `trigger-missing` drops the `trigger` key and keeps `preTokens`, and `trigger-unknown` has `"trigger":"AUTO"`. Each `args` file holds `--capture loop`. Each prints one record equal to `one-compaction/expected.ndjson` before this step: `O:1`, cause `compaction`, `cut.at` 1795946700, `cut.context_before` 153005, `cut.context_after` 21003. The boundary entry follows the interval's last turn, so it is in no class or item of that record.
- `handover`:
  - Inputs:
    - The transcript is `compaction/transcript.jsonl` plus one P turn, `msg_i9` at 10:00:40 with context 9000.
    - The events are `compaction/events.jsonl` plus a `session_superseded` event at 10:00:30 whose payload's `actor.claude_session` is S.
    - The `args` file holds `--capture takeover --after after.jsonl --session P --lineage L`.
  - Three records:
    - `P:1` and `P:2` equal `compaction/expected.ndjson`'s two lines, with `cut.capture` set to `takeover` and `cut.lineage` set to L. Their boundaries carry no trigger, so both stay `compaction`.
    - `P:3` has:
      - cause `handover`, form `handover`, `cut.successor` S;
      - `cut.at` 1795946412, `cut.context_before` 6000, `cut.context_after` 30000;
      - `cut.readin.compaction_carry` 6000 and the four other `cut.readin.*` parts 0;
      - `cut.class.read_in` 6000 and every other class 0;
      - no item and no `cut.readin_end.*` fields;
      - the three idle fields 0.

    A record with `cut.context_before` 9000 or `cut.at` 1795946440 means `msg_i9` leaked past the fence.
- `handover-auto`: as `handover`, with the first boundary given `"compactMetadata":{"trigger":"auto"}` and the second `"compactMetadata":{"trigger":"manual"}`. Its three records equal `handover/expected.ndjson` except that `P:1`'s `cut.cause` is `context-limit`. `P:2` stays `compaction`, and `P:3`, the handover after a manual compaction, stays `handover`.
- `finish`:
  - Inputs: the `compaction` transcript and events, with an `args` file holding `--capture close --session P`.
  - Three records:
    - `P:1` and `P:2` equal `compaction/expected.ndjson` with `cut.capture` set to `close`, causes unchanged.
    - `P:3` has cause `finish` and form `finish`, with no `cut.context_after` and no `cut.successor`. The rest is as the `handover` fixture's `P:3`: `cut.at` 1795946412, `cut.context_before` 6000, `cut.class.read_in` and `cut.readin.compaction_carry` 6000, everything else 0.

**Check**: From the repository root, run the unit and engine tests, the compat and sender-name checks and the skill check, then every new or re-expected fixture twice:

```bash
bash skills/coordinate/scripts/cut-capture_test.sh
bash skills/coordinate/scripts/cut-capture_engine_test.sh
bash skills/coordinate/scripts/coordinate-takeover_engine_test.sh
bash skills/coordinate/scripts/coord-log-chain_engine_test.sh
bash scripts/emit-event_test.sh
bash scripts/check-template-compat.sh
bash scripts/check-event-sender-names.sh .
scripts/check-skill.sh --changed coordinate
cd skills/coordinate/scripts
out=$(mktemp -d)
for f in one-compaction trigger-manual trigger-missing trigger-unknown handover handover-auto finish; do
  d=testdata/cuts/$f
  args=()
  if [ -f "$d/args" ]; then
    while IFS= read -r a; do
      case $a in *.jsonl) args+=("$d/$a") ;; *) args+=("$a") ;; esac
    done < "$d/args"
  else
    args=(--capture loop)
  fi
  for n in 1 2; do
    ./cut-capture.sh compute --transcript "$d/transcript.jsonl" --events "$d/events.jsonl" \
      --home /home/u --tmpdir /tmp-fixture "${args[@]}" > "$out/$f.$n"
  done
  cmp "$out/$f.1" "$out/$f.2"
  diff <(jq -cS . "$out/$f.1") <(jq -cS . "$d/expected.ndjson")
  jq -se 'length > 0 and all(.[]; . as $r
    | ([$r | to_entries[] | select(.key | startswith("cut.class.")) | .value] | add) == $r["cut.context_before"]
    and (($r["cut.form"] == "finish") == ($r | has("cut.context_after") | not))
    and (($r["cut.form"] == "handover") == ($r | has("cut.successor")))
    and ($r["cut.cause"] != "finish" or $r["cut.form"] == "finish")
    and ($r["cut.cause"] != "context-limit" or $r["cut.form"] == "compaction")
    and ($r["cut.form"] != "handover" or $r["cut.cause"] == "handover"))' "$out/$f.1"
done
jq -e '.["cut.cause"] == "context-limit"' testdata/cuts/one-compaction/expected.ndjson
for f in trigger-manual trigger-missing trigger-unknown; do
  diff <(jq -cS 'del(.["cut.cause"])' testdata/cuts/$f/expected.ndjson) \
       <(jq -cS 'del(.["cut.cause"])' testdata/cuts/one-compaction/expected.ndjson)
  jq -e '.["cut.cause"] == "compaction"' testdata/cuts/$f/expected.ndjson
done
```

Every test file ends with `0 failed` and exits 0, and both checks exit 0. Every `cmp` and `diff` prints nothing, and every `jq -e` and `jq -se` prints `true`.

`cut-capture_engine_test.sh` gains four cases:

5. **A handover sent at the successor's `reconcile_pass`:**
   1. With `CLAUDE_CODE_SESSION_ID=P`, open run A through `coordinate-open.sh`, so A's `record/meta.sessions` is `[P]`. Put the `handover` fixture's transcript at `$HOME/.claude/projects/P.jsonl` and `after.jsonl` at `S.jsonl`.
   2. Unset the caller and tick A to `wait`. Write A's `telemetry/cuts-sent` holding `P:1`, as if A's loop had sent it, and save a copy.
   3. Set `CLAUDE_CODE_SESSION_ID=S` and run the opener for the same scope. It takes A over through its fence into run B. Assert B's ledger equals the saved copy and B's `record/meta.sessions` is `[P, S]`.
   4. Tick B to `reconcile`. Assert that the stub received exactly `P:2` and `P:3`, with these values:
      - `P:3`'s cause is `handover`, its `cut.successor` S, its `cut.context_after` 30000;
      - both records' `cut.lineage` is A's header `session_id`, the chain start, and B's `record/meta.lineage` holds that same id, carried from A.
   5. Assert that B's ledger holds `P:1`, `P:2` and `P:3`, and A's ledger is byte-identical to the saved copy.
   6. Send `moved` from `wait` back through `reconcile_pass`, tick to `reconcile` again, and assert nothing more was sent and B's ledger is unchanged.
   7. Last, a fresh run with no predecessor, ticked through `reconcile_pass` with the caller set, sends nothing and writes no `telemetry/` key.

6. **A run opened before the session list and the stored lineage:** as case 5, but with `sessions` removed from A's `record/meta` before the takeover. B's `reconcile_pass` sends nothing, and B's ledger stays the carried copy.

7. **A finish sent at `rotation_end`:**
   1. Take a discipline-scope run with driver P and the `compaction` transcript at `P.jsonl`, `CLAUDE_CODE_SESSION_ID=P`. Bring it to `wait`, which sends `P:1` and `P:2` through its loop.
   2. The `end` event takes it to `rotation_end`. Assert the stub then received one more record, `P:3`, with cause `finish`, form `finish`, capture `close`, and no `cut.context_after`. The transition taken out of `wait` is the one taken with no gate.
   3. A tick with no evidence at `rotation_end` sends nothing more.
   4. For `roadmap_close_step`, assert that the compiled template's `cut_capture_close` gate command there equals `rotation_end`'s.

8. **A carried run's empty ledger:** carry a run with driver P, whose ledger holds `P:1`, into run C through the opener's carry, with `CLAUDE_CODE_SESSION_ID=Q`. Assert that C holds no `telemetry/cuts-sent`, that its `record/meta.lineage` equals the first run's, and that C's first pass through `pick_facts` writes `telemetry/ledger-note` with exactly the sentence above. A second pass leaves the note byte-identical. A fresh run's first pass, and case 5's run B, write no note.

`coordinate-takeover_engine_test.sh` gains these assertions:

- In its continued case, the successor holds the predecessor's `telemetry/cuts-sent` byte for byte, a predecessor with no `telemetry/` key gives a successor with none, and the successor's `record/meta.sessions` ends with the caller, once.
- In its crash re-run case, after the opener finishes the takeover on the second run, the successor's `sessions` list holds the caller exactly once.
- A resume from the same session leaves `sessions` unchanged, and a start by a caller with no `CLAUDE_CODE_SESSION_ID` appends nothing.
- The successor's `record/meta.lineage` equals the predecessor's, and a predecessor with none gives a successor whose `lineage` is the predecessor's header `session_id`.

`state-open_test.sh` gains a case: a fresh seed writes `record/meta.lineage` as the run's own header `session_id` and `sessions` as the caller's id.

`coord-log-chain_engine_test.sh` gains a case: on a two-run chain, `chain-start --id` from the successor prints the first run's header `session_id`, and from the first run prints its own.

**Choices the design leaves open**:

- **Where the predecessor's interval ends.** Recommended: its last turn at or before `session_superseded`. That keeps the record independent of when the gate runs and keeps turns refused after the fence out of it.
- **Which cuts `finish` and `crash` apply to.** Recommended: only the session-end cut. A compaction flushed by the same capture keeps its own cause.
- **Whether the takeover also sends the predecessor's unsent compactions.** Recommended: yes, with capture `takeover`, since "every cut not yet on the ledger" is the design's rule and nothing else would ever send them.
- **A missing predecessor transcript.** Recommended: send nothing in this step. Its id can't be computed without the boundary count, and `cut.breakdown` belongs to step 5.
- **A finish's last turn.** Recommended: the last turn when the gate first runs. Later turns in the same state (writing the reasoning, submitting) aren't in the record, and a second evaluation sends nothing.
- **How the gate knows its state.** Recommended: an explicit `--capture` flag in the template rather than reading the current state from the log. An older `cut-capture.sh` under a rebound `PLUGIN_ROOT` ignores the flag and exits 0.
- **How the walk yields the first run's id.** Recommended: a `--id` flag on `chain-start`, so the opener and a reader agree on one walk, restarts included; the opener runs it once and stores the result, and the capture never walks. Repeating `coord-log.sh predecessor` hop by hop would skip the restart links `chain-start` follows.

The `context-limit` rule rests on the shape of `compact_boundary` entries as sampled read-only on 2026-12-01 across 479 local transcripts (209 boundaries: `auto` 206, `manual` 3). The runtime doesn't document that field and may change it; a new or missing value falls to `compaction`.

**Dependencies**: Step 3

**Files**: `skills/coordinate/scripts/cut-capture.sh`, `skills/coordinate/scripts/cut-breakdown.jq`, `skills/coordinate/scripts/coordinate-open.sh`, `skills/coordinate/scripts/state-open.sh` (the fresh-start seed of `sessions` and `lineage`), `skills/coordinate/scripts/coord-log.sh` (`chain-start --id`), `skills/coordinate/koto-templates/coordinate.md` (and its compiled outputs), `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/scripts/cut-capture_test.sh`, `skills/coordinate/scripts/cut-capture_engine_test.sh`, `skills/coordinate/scripts/coordinate-takeover_engine_test.sh`, `skills/coordinate/scripts/coord-log-chain_engine_test.sh`, `skills/coordinate/scripts/state-open_test.sh`, `skills/coordinate/evals/evals.json`, `skills/coordinate/scripts/testdata/cuts/` (six new fixtures and `one-compaction/expected.ndjson`)

### Step 5: A session that dies still gets its record

**Goal**: A coordinator session that dies without a finish or a handover still gets one record for its last interval, cause `crash`. Two paths send it. `cut-capture.sh reap`, run by `unit-removed.sh record` when niwa removes the session, sends it at once. A stale-run check, run by any live coordinator's loop capture at most once every ten minutes, sends it for a session that nothing removed. Either path also sends any compaction cut the dead session hadn't sent, and writes the dead run's ledger, so the two paths and a later pass never send a cut twice. When the session's transcript is gone, the crash record holds its id, timing and cause with `cut.breakdown` false.

This step adds no deadline, no process group and no `telemetry/cut-retries`. Step 6 adds those. It changes no template state or gate, so the template's structure and its `compat` stay as they are.

Amended from the DESIGN: the DESIGN puts the stale-run check in `pick_facts`'s gate alone. `pick_facts` and `take_report` run the same `cut_capture_loop` command, so the script can't tell them apart without a template change. The check runs in the loop capture of both, under the same ten-minute limit per run, which keeps its rate and needs no new gate.

Amended from the DESIGN, four more points the DESIGN leaves open or doesn't cover:

- **Staleness without a transcript.** The DESIGN defines a stale run by its driver's transcript alone. A run whose transcript is gone is judged by the age of its log's newest event instead; otherwise a session whose transcript was cleaned up could never be found stale and would never get its crash.
- **The time of a transcript-less crash.** The DESIGN's `cut.at` is the interval's last turn. With no transcript there is no turn, so the run's last logged event stands in: it's the only clock left, and a record with no time tells a reader nothing about when the session died.
- **The workspace root.** The DESIGN says the check looks only inside the checking coordinator's own workspace root, without saying how that root is found. It's the directory holding the nearest `workspace-context.md` at or above the caller's `$PWD`, the file niwa writes at every instance's root and the one `cut-capture.sh repos` already finds.
- **A crash marker on the ledger.** A reap leaves the run live, so it stays a candidate for later reaps and stale checks, and a transcript-less crash takes its number from the ledger. Without a marker, every later pass would send one more crash. A crash's ledger line therefore ends in ` crash`: `<id> <cut.at> crash`. The marker lives inside the ledger key, so the check still writes no key beyond its own and the ledger, as the DESIGN requires. Every other line keeps the `<id> <cut.at>` shape, so every step 1 to 4 ledger stays byte-identical.

**Acceptance Criteria**:

- [ ] Every record `compute` prints carries `cut.breakdown`: `true` when it was computed from a transcript, `false` only on the transcript-less crash below. Each existing `expected.ndjson` gains `"cut.breakdown":true` and changes in nothing else, and so does every test that compares a record with one of them.
- [ ] `compute --capture reap` and `--capture stale` print a session-end cut, over the same interval rules as a finish: from the turn after the session's last `compact_boundary` (or its first turn) to its last turn, id `<session>:<k+1>` with `k` the number of boundaries before that turn, and none when the interval has no turn.
  - Its cause is `crash`, its form `end`, and it has no `cut.context_after` and no `cut.successor`.
  - Compaction cuts printed under `reap` or `stale` keep `compaction` or `context-limit`, never `crash`.
  - The cause order becomes `finish`, `crash`, `context-limit`, `compaction`, `handover`, with `crash` matching exactly the session-end cut under `reap` or `stale`.
  - Every step 1 to 4 fixture prints byte-identical output under its own `args`, apart from the added `cut.breakdown`.
- [ ] `compute --capture <reap|stale> --events <file> --session <id> --no-transcript [--ledger <file>] [--lineage <id>]` prints one crash record with no transcript:
  - `cut.id` is `<id>:<n+1>`, where `n` is the largest `<n>` among the `--ledger` file's ids for that session that match the ledger line shape, or 0 with no such line or no `--ledger`.
  - `cut.at` is the Unix seconds of the events file's last event that carries a timestamp. An events file with none prints nothing.
  - It carries `cut.id`, `cut.session`, `cut.lineage` (as in every mode), `cut.cause` `crash`, `cut.form` `end`, `cut.capture`, `cut.at` and `cut.breakdown` `false`, and no other field.
  - `--no-transcript` with `--transcript`, or with a `--capture` other than `reap` or `stale`, is a usage error, exit 64.
  - It prints nothing when the `--ledger` file holds a line for that session ending in ` crash`.
- [ ] A crash is sent at most once per session. The send appends a sent crash's ledger line as `<id> <cut.at> crash`, and a crash cut whose session already has a ` crash` line on the ledger isn't sent, whatever its id. So a no-transcript crash already on the ledger is never sent again by a later `reap` or stale check, and neither is a transcript-computed one. A ledger line of any other shape is ignored, as before.
- [ ] `coord-log.sh live-runs` prints every live coordinate run in the local koto store, one session name per line, sorted. It uses `live-session`'s rules unchanged: a root session named `coordinate-<slug>-<UTC stamp>`, not terminal, no `workflow_cancelled`, no `session_superseded`, and not migrated away. None prints nothing and exits 1. `live-session` keeps its output and exit codes.
- [ ] `cut-capture.sh reap` reads `NIWA_SESSION_ID` and `NIWA_INSTANCE_PATH` from the environment, always exits 0, and prints nothing on stdout or stderr.
  - It does nothing unless `NIWA_SESSION_ID` matches the Claude session-id shape and `NIWA_INSTANCE_PATH` is an absolute plain path.
  - Its run is the one live run from `live-runs` whose `record/meta.driver` equals `NIWA_SESSION_ID` and whose log header's `execution_dir` is `NIWA_INSTANCE_PATH` or under it. No such run, or more than one, sends nothing and writes nothing.
  - With the driver's transcript present, `compute` runs with `--capture reap --transcript <file> --events <the run's log> --session <id> --lineage <record/meta.lineage>`. With it absent, the `--no-transcript` form runs, given the run's ledger.
  - It sends each cut not on the run's `telemetry/cuts-sent` and appends each sent id with its `cut.at` to that ledger, through the gate's existing send path.
- [ ] `unit-removed.sh record` runs `cut-capture.sh reap` after its existing checks pass and before it reports the retired sweep. Its stdout, stderr and exit code are unchanged, and the reap's own output and status are discarded.
  - Each existing refusal (no reap key, a malformed id, a bad instance path) still exits before the reap runs, and runs no reap.
  - `cut-capture.sh`, `cut-breakdown.jq` and `cut-classes.tsv` join the files `record` checks for write by group or others. One writable by others refuses with exit 3 and names it, as the existing files do, and runs no reap.
- [ ] The stale-run check runs inside the `loop` capture of `cut-capture.sh gate`, after the caller check passes, whether or not the loop capture itself has anything to send:
  - It runs when the caller's run holds no `telemetry/stale-check`, or one whose value is a Unix time at least 600 seconds before now. It writes the current Unix time to that key before it looks at any run, so a check that fails partway isn't retried on the next pass. A key that isn't an integer counts as absent.
  - The workspace root is the directory holding the nearest `workspace-context.md` at or above the caller's `$PWD`. None found runs no check and writes no key.
  - A candidate is a `live-runs` run other than the caller's own, whose log header's `execution_dir` is under that root, and whose recorded driver matches the Claude session-id shape and isn't the caller.
  - A candidate is stale when its driver's transcript has no user or assistant entry with a `timestamp` in the last 6000 seconds, or, when that transcript is missing, when the newest event in its log is more than 6000 seconds old.
  - Each stale run is sent for as `reap` sends, with `--capture stale`, and its own ledger is the one read and written. The caller's ledger is never written for another run's cuts.
  - The check writes no key but the caller's `telemetry/stale-check` and each stale run's `telemetry/cuts-sent`.
- [ ] Sent once:
  - A crash sent by `reap` is never sent again by a later `reap`, a stale check or a loop capture, and the same holds for one a stale check sent.
  - A second `reap` for the same session, or a second stale check in the same ten minutes, sends nothing more and leaves every ledger byte-identical.
  - A finish or handover already on the ledger stops nothing: a run that got a finish is terminal, and one that was taken over is fenced, so neither is a `live-runs` run and neither gets a crash.
- [ ] The gate still exits 0 and prints nothing in every mode, with the stale check included. Engine cases 1 to 12 pass unchanged apart from `cut.breakdown`.
- [ ] `coordinate.compat.json`: the template's structure is unchanged, so `compat` stays 5 and its fingerprint list is unchanged. The changed `cut-capture.sh`, `cut-breakdown.jq` and `coord-log.sh` give a new `gate_scripts` digest. `scripts/check-template-compat.sh` exits 0.
- [ ] Running `compute` twice on each new fixture prints byte-identical output.

**Fixtures** (under `testdata/cuts/`, shaped as step 4's). P, L and 1795946400 (2026-11-29T10:00:00Z) are step 4's.

- `crash-reap`: the `compaction` transcript and events, with an `args` file holding `--capture reap --session P --lineage L`. Three records:
  - `P:1` and `P:2` equal `compaction/expected.ndjson`'s two lines with `cut.capture` `reap`, `cut.lineage` L and `cut.breakdown` true, causes unchanged.
  - `P:3` has cause `crash`, form `end`, `cut.at` 1795946412, `cut.context_before` 6000, `cut.class.read_in` and `cut.readin.compaction_carry` 6000, every other class and part 0, no `cut.context_after`, no `cut.successor`, and `cut.breakdown` true.
- `crash-stale`: as `crash-reap` with `--capture stale`. Its records equal `crash-reap/expected.ndjson` with `cut.capture` `stale`.
- `crash-auto`: as `crash-reap`, with the first boundary given `"compactMetadata":{"trigger":"auto"}`. Its records equal `crash-reap`'s except that `P:1`'s cause is `context-limit`. `P:3` stays `crash`.
- `crash-no-transcript`: the `compaction` events, a `ledger` file holding `P:1 1795946403` and `P:2 1795946409`, and an `args` file holding `--capture reap --no-transcript --session P --ledger ledger --lineage L`. One record: `cut.id` `P:3`, `cut.session` P, `cut.lineage` L, cause `crash`, form `end`, `cut.capture` `reap`, `cut.at` 1795946401 (the events file's last timestamp, 10:00:01.200, floored), `cut.breakdown` false, and no other key. That `cut.at` is earlier than `P:2`'s: with no transcript, the run's log is the only clock, and its last event can precede the session's last turn.
- `crash-no-transcript-empty-ledger`: as `crash-no-transcript` with an empty `ledger`. One record, `cut.id` `P:1`, otherwise equal.

**Engine cases** (added to `cut-capture_engine_test.sh`, each on a real koto store under the test's own `HOME`):

13. Reap: run A, driver P, ledger `P:1`, its transcript the `compaction` fixture's, execution directory under the test instance. `NIWA_SESSION_ID=P` with that instance path runs `reap`: the stub sender gets `P:2` and the crash `P:3`, with `cut.capture` `reap`. A's ledger then holds `P:1`, `P:2` and `P:3`. A second `reap` sends nothing and leaves the ledger byte-identical.
14. Reap with the transcript gone: as 13, with P's transcript removed. The sender gets one record, `P:2`, `cut.breakdown` false, and the ledger gains the one line `P:2 <cut.at> crash`.
14b. After case 14, a second `reap`, and then a stale check from another run with its `telemetry/stale-check` moved back past 600 seconds and A more than 6000 seconds quiet, each send nothing and leave A's ledger byte-identical.
15. Reap that matches nothing: a session id no run records as driver, a run whose execution directory is outside the instance path, a terminal run, and a taken-over run each send nothing and write no key. So do two live runs that both record P as driver, and a run whose `execution_dir` is `/x/inst2` when the instance path is `/x/inst`: a path matches only at a component boundary.
16. `unit-removed.sh record`, with valid niwa variables for A's driver, runs the reap: the sender gets case 13's records, and `record`'s own output and exit code equal what they are without a coordinate run. A `record` refused for a bad reap key sends nothing.
17. Stale check: run B is live with driver Q, B's transcript's last turn 7000 seconds old, under the same root as the caller's run C. A loop gate pass in C sends B's crash with `cut.capture` `stale`, writes B's ledger, writes C's `telemetry/stale-check`, and adds nothing to C's ledger. A second pass within ten minutes sends nothing. Moving `telemetry/stale-check` back past 600 seconds runs the check again, which sends nothing new.
18. Not stale: B's last turn 5000 seconds old, B outside the root, B with no driver, B whose driver is the caller, and C itself each send nothing for B. So does a B whose `execution_dir` is `<root>2`, a sibling whose name only starts with the root's: a path matches only at a component boundary.
19. A reap and a stale check on the same run: whichever runs second sends nothing, and the ledger holds each id once.

**Check**: From the repository root:

```bash
bash skills/coordinate/scripts/cut-capture_test.sh
bash skills/coordinate/scripts/cut-capture_engine_test.sh
bash skills/coordinate/scripts/unit-removed_test.sh
bash skills/coordinate/scripts/coord-log_test.sh
bash scripts/emit-event_test.sh
bash scripts/check-template-compat.sh
bash scripts/check-event-sender-names.sh .
scripts/check-skill.sh --changed coordinate
```

Then, from `skills/coordinate/scripts`, run `compute` twice on each new fixture with its `args` and compare the two outputs and `expected.ndjson` byte for byte.

**Dependencies**: Step 4

**Files**: `skills/coordinate/scripts/cut-capture.sh`, `skills/coordinate/scripts/cut-breakdown.jq`, `skills/coordinate/scripts/coord-log.sh` (`live-runs`), `skills/coordinate/scripts/unit-removed.sh`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/scripts/cut-capture_test.sh`, `skills/coordinate/scripts/cut-capture_engine_test.sh`, `skills/coordinate/scripts/unit-removed_test.sh`, `skills/coordinate/scripts/coord-log_test.sh`, `skills/coordinate/evals/evals.json`, `skills/coordinate/scripts/testdata/cuts/` (five new fixtures, and `cut.breakdown` added to every existing `expected.ndjson`)

### Step 6: Every capture makes progress, inside a hard cap

**Goal**: Every capture call (the gate in each of its modes, and `reap`) sends a cut or counts a try toward that cut's give-up, however slow the host, and returns within a 20-second hard cap, inside koto's 30-second gate limit, whatever the transcript's size. On a normal host a pass still returns within about five seconds, and a long-running coordinator still gets every cut it can. Three tasks, each with its own checks:

- **Task A, the window.** A pass computes one cut at a time, oldest first, and reads only that cut's interval of the transcript, found with a line scan before jq parses anything, instead of the whole file.
- **Task B, the hot spot.** `cut-breakdown.jq`'s cost grows in step with the interval it reads, not faster.
- **Task C, the deadline.** The capture runs in a process group of its own under a 20-second hard cap. A 5-second deadline decides only whether a compute after the pass's first starts; the first always starts. A cut whose compute overruns is sent nothing, leaves the ledger as it was, and is retried through `telemetry/cut-retries` until it has had three tries.

Why all three. Before this step a pass computes the whole transcript, and its cost grows faster than the file does. `compute --capture close`, run offline on local transcripts, took 1.3 s at 7.5 MB, 11.8 s at 32 MB and 195 s at 100 MB, holding 610 MB. The largest transcripts belong to long-running coordinators, the sessions this work is for. A gate is killed at koto's default of 30 s, which sends nothing and is repeated on every pass. A deadline alone would make every such cut overrun and be given up, so the window and the hot spot have to land with it. Parsing alone took 0.76 s of the 32 MB run, and path resolution under 2 s of any run; the rest is the breakdown.

This step changes no template state or gate, so it doesn't move `compat`. It changes `cut-capture.sh` and `cut-breakdown.jq`, so the `gate_scripts` digest changes.

Amended from the DESIGN, four points:

- **One cut per compute, oldest first.** The DESIGN has one capture call compute what is pending and send it. A backlog (a run's first pass after an upgrade, or after a long outage of the sender) then costs the whole file at once. Here a pass computes the pending cuts one at a time, oldest first, each over its own interval, and sends each as it's computed. It stops starting new ones when the deadline is near. The rest wait for the next pass, which is how the DESIGN already treats a cut the sender didn't run for.
- **The window's start.** The DESIGN says the breakdown reads from the ledger's newest `cut.at` on. A time can't be found in the file without parsing it, but a boundary can, so the window starts at a boundary line, not at a time.
- **The deadline's shape.** The DESIGN's one deadline becomes two limits. A watcher kills the capture's whole process group at a hard cap of 20 seconds, as `scripts/emit-event.sh`'s `ee_bounded` does, so a hung step can't outlast koto's gate limit. The 5-second deadline only stops computes after the pass's first from starting. Killing the pass at 5 seconds, as first built, let a slow host spend the whole deadline before the first compute (reading the ledger and scanning the transcript for boundaries) and end every pass with nothing started, so the capture never progressed. Each cut's compute has its own 3-second bound, and that bound is the overrun a retry counts. The pass's first compute always gets the full bound, so a cut too slow for the host is tried three times and given up, and the window moves on. A later compute's bound is cut short to what the deadline leaves after a second kept for the send, whose own bound is the sender's 3 seconds, and for the ledger write. A kill during a send or a ledger write isn't a try. The cut stays pending, and if the sender had already delivered it, it can be sent twice (a residual risk, stated below).
- **A cut given up stays on the retry record.** The DESIGN drops a cut from the retries after three tries. Dropped, it would be pending again and tried forever. Its line stays at `<id> 3`, which marks it given up: it isn't computed again, and the window moves past it to the next cut.

**Acceptance Criteria**:

Task A, the window:

- [ ] `compute` takes `--cut <n>`, with `n` a positive integer. It prints only the record whose id ends `:<n>`, or nothing when there's no such cut, and reads only the transcript lines it needs:
  - for a compaction cut, from the line after boundary `n-1` (the file's first line when `n` is 1) through the first turn after boundary `n`;
  - for the session-end cut (`n` = boundaries + 1), from the line after the last boundary to the end of the file.
  The lines are cut out with a line tool before jq parses anything. A boundary line is a line holding `"compact_boundary"` that parses to an entry with `type` `system` and `subtype` `compact_boundary`, so a line that only mentions the word isn't one.
- [ ] Equal records. For every fixture under `testdata/cuts/` with a transcript, and every `n` from 1 to the number of records it prints, `compute --cut <n>` with the fixture's `args` prints byte for byte the line of `expected.ndjson` whose id ends `:<n>`. The other fields come from outside the window:
  - the boundary number of the cut, from counting boundary lines before the window;
  - the state of the last `koto next` tick before the window, which a window's first idle tick needs, from parsing only the lines that a fixed-string scan for `koto next` finds before the window;
  - for `n` = 1 only, the read-in end and the first user line, which lie in the first interval anyway.
- [ ] `compute` without `--cut` prints what it prints today, byte for byte, on every fixture.
- [ ] `--after` (a takeover's successor transcript) is read only up to its first turn.
- [ ] The gate, `reap` and the stale check find the pending cuts before computing any:
  - from the boundary lines and whether a turn follows the last one;
  - compared with the run's ledger and retry record.
  - Each pending cut is then computed with `--cut`, oldest first.
  - The path pairs that `cc_pairs` resolves come from the same window.
- [ ] Sent once still holds. A pass that sends cuts 1 and 2 of a session leaves the same ledger, and sends the same records, as one compute of both did before this step. Engine cases 1 to 19 pass with their expected records unchanged.

Task B, the hot spot:

- [ ] `cut-breakdown.jq` matches items to turns, and ticks to the turns that issued them, in one ordered pass, or by binary search over positions, not by scanning every item for every turn. `turns_of` builds its list without copying it on each append.
- [ ] A timing test, `cut-capture_perf_test.sh`, generates a synthetic transcript with `testdata/cuts/gen-large.sh <MB> <boundaries>`. The generator is deterministic and writes to the test's own temporary directory, never the repository. The transcript has tool uses with results, file reads, `koto next` ticks and compaction boundaries. The test runs `compute --cut <last>` over one 16 MB interval, and then over one 32 MB interval. The second takes at most 2.6 times as long as the first, best of three runs each. The 2.6 limit leaves room for noise, and growth twice as fast as the interval fails it: the pre-step program grows about 3 to 5 times per doubling. The test runs in the pull request's checks. If it fails even once on hosted CI for a reason other than the change, the wall-time ratio is replaced, not loosened: the test then counts the breakdown's operations instead of timing them (the comparisons its matching makes over each interval, from a counter the program reports in a test-only mode) and requires the 32 MB count to be at most 2.6 times the 16 MB count, which no runner's load can move.
- [ ] Every record the fixtures print is unchanged by the rewrite: the Task A criteria hold with and without `--cut`.

Task C, the deadline:

- [ ] `cmd_gate` and `cmd_reap` run their capture in a process group of its own (job control, as `ee_bounded`), under a watcher that kills the whole group at the 20-second hard cap, one constant. Each exits 0 and prints nothing when it fires, as on every other path. No process the capture started is still running after the call returns.
- [ ] Each cut's compute runs under its own 3-second bound.
  - When it fires, nothing is sent for that cut and the ledger is unchanged.
  - `telemetry/cut-retries` gains one try for the cut's id, as one line `<cut id> <tries>`, the file rewritten whole with `koto context add`.
  - The pass's first compute always starts, whatever time is left, under the full bound, and its overrun counts a try. So every pass sends a cut or counts a try toward that cut's give-up, however slow the host.
  - A later compute's bound is cut short to what the 5-second deadline leaves after one second kept for the send, and with less than 2 seconds left it doesn't start. A later compute killed under a shortened bound gets no try; it and the cuts not started stay pending. A reap runs once, so a rule that kept 4 seconds for every compute after the first would leave a dead session's later cuts unsent.
- [ ] A cut with `<id> 3` on the retry record isn't computed again by any pass, and the window passes over it to the next cut, so later cuts of that session are still sent. A retry line for a cut that's later sent is removed with the send's ledger write. A line that isn't `<id> <1-3>` is ignored.
- [ ] Order within one gate pass. The caller's own capture runs first. The stale check runs after it: when the caller computed a cut, only with 2 seconds of the deadline left; when the caller computed nothing, always, so its first compute is the pass's. The stale check's time stamp is still written before it reads another run. An overrun while sending for a stale run is a try on that run's own retry record, never the caller's.
- [ ] The deadline and the per-cut bound read `CUT_CAPTURE_DEADLINE` and `CUT_CAPTURE_BOUND`, in whole seconds. A value is used only when it's an integer up to the default, from 0 for the deadline and from 1 for the bound, so a test can shorten them and nothing can lengthen them. A deadline of 0 has passed before the pass begins. The hard cap reads no environment.
- [ ] Large-fixture gate test, in `cut-capture_engine_test.sh` as case 20. A gate pass runs on a real koto store under the test's `HOME`, with the stub sender, over a synthetic transcript of at least 100 MB from `gen-large.sh`. The transcript has ten compaction boundaries of about 10 MB each and an empty ledger.
  - Every assertion holds at any host speed. A pass's wall time is printed, and asserted only against the hard cap and two seconds.
  - The first pass sends cut 1 or counts a try for it, and the ledger holds every cut that was sent.
  - Each repeated pass sends a cut or counts a try, until every compaction cut is sent exactly once, in order, or given up; one more pass sends nothing.
- [ ] Overrun cases, in `cut-capture_engine_test.sh`:
  - 21. With `CUT_CAPTURE_BOUND=1`, a cut whose interval takes longer than a second to compute is sent nothing. The ledger is byte-identical, `telemetry/cut-retries` holds `<id> 1`, and no child of the capture is still running when the gate returns.
  - 22. Three such passes leave `<id> 3`. A fourth computes nothing for that cut and sends the session's next cut.
  - 23. A retried cut that later computes in time is sent, and its retry line is removed.
  - 24. With `CUT_CAPTURE_DEADLINE=1`, the caller's own cut is the pass's first compute and the stale check doesn't start. With the caller's ledger full and `CUT_CAPTURE_DEADLINE=3`, the slow stale run's compute is the pass's first: it starts, overruns its full bound and counts one try.
  - 25. `reap` on a run whose cut overruns sends nothing for that cut, writes the try to the dead run's retry record, and exits 0 with no output.
  - 26. A compute after the pass's first, killed under a bound the deadline cut short, or not started, counts no try, and later passes send its cuts.
  - 27. With `CUT_CAPTURE_DEADLINE=0`, each pass sends exactly the next cut, in order, until none is left.
  - 28. With `CUT_CAPTURE_DEADLINE=0`, a cut whose compute always outlasts its bound counts one try a pass, is given up at the third, and the next pass sends the cut after it.
  - 29. Two stale runs whose computes stall, with the caller computing nothing and `CUT_CAPTURE_DEADLINE=3`: the first stale run's compute is the pass's first and counts a try; the other isn't started past the deadline and counts none. The stale check runs each run's capture in a subshell, so whether a compute happened is carried back to it.
  - Cases 13, 17 and 19 assert a capture's sends over repeated passes, so they hold on a host where a pass stops after its first cut.
- [ ] `coordinate.compat.json`: this step leaves `compat` and its fingerprint list unchanged, with a new `gate_scripts` digest. `scripts/check-template-compat.sh` exits 0.
- [ ] `scripts/check-tool-diagnostic-discards.sh` passes, with every new discard of a koto or jq diagnostic enumerated in `references/tool-diagnostic-discards.md` in a commit of its own.

**Fixtures** (under `testdata/cuts/`):

- `wait-ticks-across`: `wait-ticks` with a compaction boundary between two `wait` ticks. Its `expected.ndjson` counts the idle tick after the boundary as the full program does. `--cut 2` must match it, which only holds when the tick state from before the window is carried in.
- `boundary-mention`: a transcript in which a tool result and a user line contain the text `compact_boundary`, and one real boundary. One compaction cut and its session-end cut, which shows that a line naming the word isn't taken for a boundary.
- `gen-large.sh <MB> <boundaries>`: the generator, deterministic for its arguments. It isn't a fixture of its own and is never run with output into the repository.

**Residual risks** this step accepts:

- A kill during a send or a ledger write can send a cut twice, when the sender had delivered it before the kill. The window is the sender's 3-second bound inside the 2 seconds the deadline keeps for it, and the next pass sends it again. A duplicate is identifiable downstream: every sent record already carries its `cut.id` (`<session>:<n>`) as a field, and `cc_send` sends no record without a valid one, so two records with one `cut.id` are one cut sent twice.
- An interval that alone takes more than three seconds to compute is given up after three tries. That's the DESIGN's own residual risk, now per interval, not per file.

**Check**: From the repository root:

```bash
bash skills/coordinate/scripts/cut-capture_test.sh
bash skills/coordinate/scripts/cut-capture_perf_test.sh
bash skills/coordinate/scripts/cut-capture_engine_test.sh
bash skills/coordinate/scripts/unit-removed_test.sh
bash scripts/emit-event_test.sh
bash scripts/check-template-compat.sh
bash scripts/check-tool-diagnostic-discards.sh
scripts/check-skill.sh --changed coordinate
```

Then, from `skills/coordinate/scripts`, run `compute` twice on each new fixture with its `args`, and compare the two outputs and `expected.ndjson` byte for byte. Do the same with `--cut <n>` for each `n`.

**Dependencies**: Step 5

**Files**: `skills/coordinate/scripts/cut-capture.sh`, `skills/coordinate/scripts/cut-breakdown.jq`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/scripts/cut-capture_test.sh`, `skills/coordinate/scripts/cut-capture_perf_test.sh` (new), `skills/coordinate/scripts/cut-capture_engine_test.sh`, `skills/coordinate/scripts/testdata/cuts/gen-large.sh` (new), `skills/coordinate/scripts/testdata/cuts/` (two new fixtures), `skills/coordinate/evals/evals.json`, `references/tool-diagnostic-discards.md`

### Step 7: A maintainer on another machine can read a lineage

**Goal**: A reference page, `skills/coordinate/references/cut-records.md`, lets a maintainer on any machine read a lineage's cut records. It holds the DESIGN's field table and four queries: a lineage's day, one cut's breakdown, read-in by part per role, and the before-and-after comparison that shows one changed read moving only its own source. A test runs every query on the cut fixtures' records, so a query that misreads the record's shape fails the build.

Each query appears in two forms that name the same fields:

- **The backend form**: a log search filter on `@cut.lineage` (or `@cut.id`) and a SQL query over the matching events in the backend's log analytics, written in the same way as the query in `docs/guides/offload-live-canary.md`.
- **The record form**: a jq program over records as the capture sends them, one flat JSON object per line (the shape of every `expected.ndjson`). It runs on any machine, on records exported from the backend or on the fixtures. The page gives one jq line that turns an exported event's nested `cut` attributes back into that flat shape.

The record form is the one the test runs. Nothing can run the backend form yet: no released shirabe sends a cut, so the backend holds no records to run it against. The test does check that both forms of each query name the same set of `cut.*` fields, and that every field they name is in `scripts/emit-event.sh`'s `coordinator-cut` table. A wrong field name or a form that drifts from the other fails the build either way. The page says the backend form hasn't been run against live records yet. Once a released shirabe sends cuts, the first maintainer to run each query updates that line.

Every query keeps one record per `cut.id`. Step 6 leaves one residual risk: a kill during a send can send a cut twice, and the two records carry one `cut.id`.

Amended from the DESIGN: five of the DESIGN's fields aren't sent yet. `compute` doesn't write `cut.role`, or the interval timing fields `cut.started_at`, `cut.wall_s`, `cut.ticks` and `cut.turns`. Each is in the sender's table, but no step computes it. The read-in query still groups by `cut.role`, so records without it fall under the group `none`. The lineage's day lists timing from `cut.at` alone: the interval between consecutive cuts, and the median of those intervals. The page's field table marks the five fields "not sent yet", and the queries don't read the four timing fields. Adding them means changing `cut-capture.sh` and `cut-breakdown.jq`, which is outside this step: #2556 tracks `cut.role` and #2593 the four timing fields.

This step changes nothing that runs. No coordinator loads the page: its row in `reference-files.tsv` says so, and that file needs a row for every reference.

**Acceptance Criteria**:

- [ ] `skills/coordinate/references/cut-records.md` exists, with the DESIGN's field table (every field `scripts/emit-event.sh` accepts for scope `coordinator-cut`, kind `cut`, each with its shape and meaning). The five fields no step computes are marked "not sent yet", citing #2556 and #2593.
- [ ] The page holds four queries, each with a backend form (a search filter plus SQL) and a record form (jq over one record per line):
  - **A lineage's day**: for one `cut.lineage` and a time window, one row per cut in `cut.at` order with its id, session, cause, form, capture, `cut.at`, the seconds since the previous cut, `cut.context_before`, `cut.context_after` (absent shows as null), `cut.breakdown` and `cut.idle_share_ppm`. Then the count of cuts by cause and the median minutes between consecutive cuts. Then each class's tokens at each cut beside the previous cut's.
  - **One cut's breakdown**: for one `cut.id`, each class with its tokens and its share of `cut.context_before`, a check that the classes and `cut.class.unattributed` sum to `cut.context_before`, the `read-in` parts, and the items in rank order with class, label and tokens.
  - **Read-in by part per role**: over a time window, for each record that carries `cut.readin_total`, the median of `cut.readin_total` and of each `cut.readin_end.*` part, grouped by `cut.role` (`none` when absent), with the record count per group.
  - **Before and after**: for two cut ids, one before a change and one after, each class's tokens in both, the difference, and the difference as a share of the before figure, plus the same for `cut.context_before`.
- [ ] Every query keeps one record per `cut.id`.
- [ ] Each form carries a machine-readable name, one HTML comment `<!-- cut-query: <name> <form> -->` on the line above its fence, where the name is one of `lineage-day`, `cut-breakdown`, `readin-by-role` or `before-after`, and the form is `sql` or `jq`. The flattening line carries `<!-- cut-query: flatten jq -->`.
- [ ] `skills/coordinate/scripts/cut-records_test.sh` reads the page and, for each query:
  - fails when either form is missing, or when the two forms name different sets of `cut.*` fields;
  - fails when a named field isn't in `ee_shape_cut`'s table (it sources `scripts/emit-event.sh` and asks `ee_shape coordinator-cut <field>`);
  - runs the record form on the records below and compares its output byte for byte with the expected output.
- [ ] Record-form checks on the fixtures' records:
  - `lineage-day` on `crash-reap/expected.ndjson` with each line repeated twice (a duplicate sent) prints three cuts, `:1`, `:2` and `:3`, with causes `compaction`, `compaction` and `crash`, gaps null, 6 and 3 seconds, counts `compaction` 2 and `crash` 1, and median minutes 0.075. Its class rows show `:2` and `:3` beside `:1` and `:2`.
  - `cut-breakdown` on `compaction/expected.ndjson`'s `:1` prints classes summing to 26400 with the sum check true, and its four items in rank order.
  - `readin-by-role` over every fixture's records prints one group, `none`, whose count is the number of distinct `cut.id`s that carry `cut.readin_total`, with medians equal to a hand computation over those records. The test computes that figure from the fixtures and doesn't hard-code it.
  - `before-after` with `compaction/expected.ndjson`'s `:2` as before and `compaction-one-read/expected.ndjson`'s `:2` as after prints `pr_and_doc_read` 4320 to 10320 (+6000) and `context_before` 20000 to 26000 (+6000), and a difference of 0 for every other class.
  - `flatten` on a nested copy of `compaction/expected.ndjson` (each dotted key split into nested objects under an exported event's `attributes`) prints the original lines.
- [ ] `skills/coordinate/references/reference-files.tsv` has a row for the page with `when` "never: a maintainer reads it off the host", and `scripts/rule-files_test.sh` passes.
- [ ] `skills/coordinate/check-skill.tsv` has a `cost` row for the new suite.
- [ ] The page names no host, account, instance or person, and its queries name only `cut.*` fields and the backend's standard columns.

**Check**: From the repository root:

```bash
bash skills/coordinate/scripts/cut-records_test.sh
bash skills/coordinate/scripts/rule-files_test.sh
scripts/check-skill.sh --changed coordinate
```

**Dependencies**: Step 5

**Files**: `skills/coordinate/references/cut-records.md` (new), `skills/coordinate/scripts/cut-records_test.sh` (new), `skills/coordinate/references/reference-files.tsv`, `skills/coordinate/check-skill.tsv`

## Implementation Sequence

The steps run in order, in two pull requests. Steps 1 to 4 landed together
in tsukumogami/shirabe#2276, and steps 5 to 7 are the next unit, built through
`/work-on`. Step 4 depends on step 3: both
edit `cut-capture.sh`, `cut-breakdown.jq` and `cut-classes.tsv`, and step
3's labels are in every record step 4 expects. Step 5 needs step 4's cause
order, step 6 wraps every capture path step 5 completes, and step 7 checks
its queries against records from all of them. Step 4's `context-limit` rule
reads a field whose shape was sampled on 2026-12-01 and may change.
