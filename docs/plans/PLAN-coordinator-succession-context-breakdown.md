---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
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
`scripts/emit-event.sh`, informational `cut_capture` gates in the coordinate
template, a reap call from `unit-removed.sh record`, and a reference page with
the backend queries.

## Decomposition Strategy

Walking skeleton. Step 1 crosses every integration the design adds on one
saved compaction: the `cut_capture` gates on `pick_facts` and `take_report`,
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

**Goal**: The thinnest path from a compaction to one sent record. Both of a coordinate run's loop read states, `pick_facts` and `take_report`, carry an informational `cut_capture` command gate that runs `cut-capture.sh gate`, and whichever of them the compacted session reaches first after the cut sends it. The gate finds the transcript of the session driving the run, sees one `compact_boundary` whose cut id isn't on the `telemetry/cuts-sent` ledger yet, has `cut-capture.sh compute` and `cut-breakdown.jq` turn the transcript and the run's koto event log into one record, sends it through `scripts/emit-event.sh` under the new `coordinator-cut` scope and kind `cut`, and writes the cut id to the ledger. This step covers only the `compaction` cause and the fields needed to identify and time that one cut, plus its before and after context: `cut.id`, `cut.lineage`, `cut.session`, `cut.cause`, `cut.form`, `cut.capture`, `cut.at`, `cut.context_before` and `cut.context_after`. Class splits, items and labels, the other cut kinds and triggers, the stale-run check, and the deadline and retry record are hard-coded or left out, and later steps add them.

**Acceptance Criteria**:

- [ ] `cut-capture.sh compute --transcript <fixture> --events <fixture> --capture loop`, run on a saved transcript with one `compact_boundary` and its event log, prints exactly one NDJSON line. In that line `cut.id` is `<agent session id>:1`, `cut.cause` and `cut.form` are `compaction`, `cut.capture` is `loop`, `cut.lineage` is the fixture's koto run id, and `cut.at`, `cut.context_before` and `cut.context_after` equal the hand-computed fixture values. Running it twice on the same input prints byte-identical output.
- [ ] The record holds nothing beyond ids, integers and closed-list names. Every field `compute` prints matches the sender's id, int or name shape. `emit-event.sh event --scope coordinator-cut --kind cut` with those fields reaches the stub sender with exactly those keys. A field outside the scope's table, or a value that fails its shape (a path with spaces, a quoted string, a float), sends nothing.
- [ ] When a compaction is first reached at `pick_facts`, the stub sender receives exactly one `coordinator-cut` / `cut` record from that pass, and `telemetry/cuts-sent` then holds one line with that cut's id and its `cut.at`.
- [ ] When the session passes `pick_facts` before the compaction and the compaction is first reached at `take_report`, the stub sender receives exactly one record from the `take_report` pass, with the same `cut.id`, `cut.cause`, `cut.session`, `cut.lineage`, `cut.at`, `cut.context_before` and `cut.context_after` a `pick_facts` send gives for that fixture, and the ledger holds that one cut id.
- [ ] Once a cut is on the ledger, a later pass through `pick_facts` or `take_report` with no new compaction sends nothing: the stub's file still holds one record and the ledger is byte-identical to what it was after the send.
- [ ] The gate exits 0 in both `pick_facts` and `take_report`, and prints nothing on stdout that any transition in either state reads. That holds when a cut is sent, when nothing is pending, when the transcript file is missing, and when the sender is absent or fails. In each case the run leaves the state on the same transition it would take without the gate.
- [ ] When `CLAUDE_CODE_SESSION_ID` doesn't equal the driver koto recorded for the run's latest takeover or creation, the gate in either state exits 0, the stub sender receives nothing, the ledger is byte-identical to before the pass, and the run takes the same transition it would without the gate.
- [ ] The stub sender is reached only through `scripts/emit-event.sh`: no capture script calls the sender directly, and `scripts/check-event-sender-names.sh` still exits 0 on the tree.
- [ ] With `FLEET_EVENT_SINK=off`, the gate sends nothing and leaves the ledger unchanged, so the cut is still pending for a later pass.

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

- [ ] On every fixture, each record's nine `cut.class.*` fields sum exactly to its `cut.context_before`. Each turn's rounding remainder goes to that turn's largest item. On a turn whose growth is zero or negative, every item gets 0 and the difference goes to `cut.class.unattributed`, which the in-place compaction fixture's cache-rebuild turn shows as a non-zero `cut.class.unattributed` equal to the hand-computed value.
- [ ] On the fresh-session, takeover, in-place compaction and wait-tick fixtures, `cut.class.other` plus `cut.class.unattributed` is at most 10% of `cut.context_before`, so at least 90% sits in named classes.
- [ ] On the fresh-session fixture, the compaction record carries `cut.readin_total` and the four `cut.readin_end.*` parts, with read-in ending at the first turn after the first `pick_facts` or `wait` entry in the event log, and each of those five figures equals the fixture's expected value. `cut.readin_end.harness_baseline` equals the context at the session's first turn.
- [ ] On the takeover fixture, the record is the takeover session's own compaction cut, and its `cut.readin_total` and four `cut.readin_end.*` parts are that session's read-in, measured from its own first turn to the first turn after its own first `pick_facts` or `wait` entry, each equal to the fixture's expected value. Nothing from the session it took over from counts toward them.
- [ ] The in-place compaction fixture holds two compactions in one session. Its second record, the interval after the first compaction, has `cut.readin.compaction_carry` equal to the context at that interval's first turn, its other four `cut.readin.*` parts are 0, and it carries no `cut.readin_end.*` fields.
- [ ] Each record lists up to ten items as `cut.item1` to `cut.item10`, ordered by tokens with the largest first. On every fixture each entry's `.class` and `.tokens` equal the hand-computed ones, and a record with fewer than ten items lists all of them and no empty slots. Labels aren't checked here: every comparison in this step drops the `.label` fields, which step 3 pins.
- [ ] On the wait-tick fixture, `cut.idle_ticks` counts only the `koto next` calls whose result reports state `wait` both before and after the call, so the fixture's event-bearing tick isn't counted. `cut.idle_reread` equals the summed context of the turns from each idle tick to the next tick, and `cut.idle_share_ppm` equals `idle_reread * 1000000 / (summed context of every turn in the interval)`, rounded down, all three matching the hand-computed values.
- [ ] A variant of the in-place compaction fixture has one file read's result made larger and its turn's measured growth raised by the same token count. With labels dropped, its records differ from the base records only in that read's class field, that read's item entry (and the item order where its rank changed), `cut.context_before`, and the read-in or total fields that contain that turn. Every other `cut.class.*` field is identical.
- [ ] Running `compute` twice on the same fixture prints byte-identical output.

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

- [ ] `cut-classes.tsv` gains two kinds of two-column row that the class rules ignore:
  - `program<TAB><name>` rows hold the known programs: at least `bash`, `sh`, `git`, `gh`, `koto`, `niwa`, `shirabe`, `jq`, `cat`, `head`, `tail`, `ls`, `grep`, `rg`, `find`, `sed`, `awk`, `wc`, `go` and `make`.
  - `deny<TAB><pattern>` rows hold jq regular expressions over a file name. They cover:
    - `.env` and every `.env*` name;
    - private keys: every name starting `id_`, so `id_rsa`, `id_ed25519` and their copies such as `id_rsa.bak` or `id_ed25519.old`, and `*.pem`, `*.key`, `*.p12` and `*.pfx`;
    - certificates: `*.crt`, `*.cer` and `*.der`;
    - credential and token files: `.netrc`, `.npmrc`, `.pypirc`, and any name containing `credential`, `secret` or `token`, in any case.

  Adding these rows changes no `cut.class.*` or `cut.itemN.class` figure on any step 2 fixture.
- [ ] `cut-capture.sh compute` takes `--workspace <file>`, `--home <dir>` and `--tmpdir <dir>`, defaulting to an empty repository set, `$HOME` and `${TMPDIR:-/tmp}`. The workspace file holds one `<visibility><TAB><absolute clone path>` line per clone.
  - `compute` resolves `--home`, `--tmpdir` and each clone path physically. It then resolves every distinct (calling entry's `cwd`, tool path) pair the transcript holds: physically up to the deepest part that exists and lexically after that, following a symbolic link on the last part up to 8 levels.
  - It passes the results, the workspace lines, the home and the temporary directory to `cut-breakdown.jq` only through `--rawfile` and `--arg`.
  - A relative path whose entry has no absolute `cwd` resolves to nothing and is labelled `system-file/<file name>`.
- [ ] `cut-capture.sh repos --from <dir>` walks up from `<dir>` to the nearest directory holding `workspace-context.md` and prints one workspace line per clone listed there, sorted by path.
  - A clone is `public` only when it is listed under a heading line that is exactly `### public/` and its `CLAUDE.md`, if readable, doesn't declare `## Repo Visibility: Private`. A clone listed under any other heading, a malformed one such as `### public` included, or whose visibility can't be read, is `private`.
  - An entry holding a control character or `..` is skipped.
  - With no `workspace-context.md` above `<dir>`, it prints nothing and exits 0.
  - The "repos" section of `cut-capture_test.sh` lists a clone under a `### public` heading with no slash, and it prints as `private`.
  - `gate` passes the `repos --from "$PWD"` output to `compute` as `--workspace`.
- [ ] Every item a record lists has a label: on every fixture, each record has as many `cut.itemN.label` fields as `cut.itemN.tokens` fields. Labels follow the design's rules 1-7, in order:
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
- [ ] Thirteen new fixtures under `testdata/cuts/` each end in one compaction.
  - Each fixture has `transcript.jsonl`, `events.jsonl`, `workspace.tsv` and `expected.ndjson`. Where its rule needs files on disk, it also has a `tree.sh` that builds them under a root it's given.
  - Paths in `transcript.jsonl` and `workspace.tsv` are written with the placeholder `@ROOT@`.
  - Every fixture's workspace lists `@ROOT@/home/u/ws/public/pub` as public and `@ROOT@/home/u/ws/private/priv` as private, and its calls run with `cwd` `@ROOT@/home/u/ws/public/pub`.

  Each item named below is among its record's ten largest, and its label equals the hand-computed one:
  - `label-symlink-escape`: `pub/vendor` is a directory link to `@ROOT@/home/u/notes`, and `pub/LINKED.md` is a file link to `@ROOT@/home/u/journal.md`.
    - A `Read` of `vendor/plan.txt` is `home-file/plan.txt`.
    - A `Read` of `LINKED.md` is `home-file/journal.md`.
    - A `Read` of `docs/guide.md` is `docs/guide.md`.
  - `label-dotdot`:
    - A `Read` of `docs/../../../../.koto/state.jsonl` is `koto-store/state.jsonl`.
    - A `Read` of `~/notes/todo.txt` is `home-file/todo.txt`.
    - A `Read` of `~/.claude/plugins/cache/x/skills/y/SKILL.md` is `plugin-file/SKILL.md`.
  - `label-private-sibling`:
    - A `Read` of `../../private/priv/docs/roadmap.md` is `private-repo/roadmap.md`.
    - The workspace also lists `@ROOT@/home/u/ws/other/odd` with visibility `unknown`, and a `Read` of `@ROOT@/home/u/ws/other/odd/readme.txt` is `private-repo/readme.txt`.
  - `label-dotenv`:
    - A `Read` of `config/.env.local` is `config/redacted`.
    - A `Read` of `~/.ssh/id_ed25519` is `home-file/redacted`.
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
    - A `Grep` whose `path` is `@ROOT@/home/u/ws/private/priv` is `private-repo`.
    - A `Glob` whose `path` is `../../private/priv` is `private-repo`.
    - A `Grep` whose `path` is `@ROOT@/home/u/ws/public/pub` is `public-repo`.
    - A `Grep` whose `path` is `~` is `home-file`.
    - A `Read` of `~/u` is `home-file/redacted`.
    - A `Read` of `~/u-notes.md` is `home-file/redacted`.
    - A `Read` of `~/.ssh/id_rsa.bak` is `home-file/redacted`.
  - `label-projects-dir`:
    - A `Grep` whose `path` is `~/.claude/projects/-home-u-dev-ws` is `runtime-file`.
    - A `Read` of `~/.claude/projects/-home-u-dev-ws/session.jsonl` is `runtime-file/session.jsonl`.
    - A `Glob` whose `path` is `~/.claude` is `runtime-file`.
  - `label-protected-names`:
    - A `Glob` whose `path` is `../../private/priv/cmd/priv` is `private-repo/redacted`.
    - A `Read` of `../../private/priv/priv.toml` is `private-repo/redacted`.
    - A `Read` of `docs/priv-notes.md` is `docs/redacted`.
    - A `Read` of `u/notes.txt` is `redacted/notes.txt`.
  - `label-kind-roots`:
    - A `Grep` whose `path` is the temporary directory, `@ROOT@/tmp`, is `temp-file`.
    - A `Grep` whose `path` is `~/.claude/jobs/j1/tmp` is `temp-file`.
    - A `Glob` whose `path` is `~/.claude/plugins` is `plugin-file`.
    - A `Grep` whose `path` is `~/.koto` is `koto-store`.
  - `label-job-tmp`:
    - A `Read` of `~/.claude/jobs/j1/tmp/scratch.txt` is `temp-file/scratch.txt`.
    - A `Read` of `~/work/tmp/build.log` is `home-file/build.log`.
    - A `Read` of `~/.claude/settings.json` is `runtime-file/settings.json`.
- [ ] On every fixture, no label contains the resolved fixture root, the string `MARKER-7f3e`, an `=`, or a character outside the `name` alphabet, and every label is 1 to 128 characters long.
- [ ] The step 2 fixtures' `expected.ndjson` files gain their label fields, hand-computed with `--home /home/u --tmpdir /tmp-fixture`.
  - The "class breakdown" section of `cut-capture_test.sh` compares whole records with labels, and no longer drops `.label`.
  - Its one-read comparison's expected changed-key list gains the label keys of the items whose rank changed, and nothing else.
- [ ] `ee_run` refuses, for scope `coordinator-cut` only, a discovered sender whose own `/bin/ls -ldn` entry has a uid other than `$EUID` (root included) or a `w` in its group-write or other-write position.
  - The refusal comes after `ee_kind_ok`. It returns `"$stop"`, which is 1 with `--status`, so the cut stays pending and the ledger is unchanged. It runs nothing.
  - `unit-cost` discovery is unchanged: it still accepts a root-owned sender and one writable by the user's private group.
- [ ] `scripts/emit-event_test.sh` gains these cases in "the coordinator-cut scope":
  - "coordinator-cut refuses a sender writable by the user's private group": mode 0775, nothing is sent, and `--status` returns 1.
  - "unit-cost still sends to a sender writable by the user's private group": the same home, and the event is sent.
  - "coordinator-cut refuses an other-writable sender": mode 0757, and nothing is sent. Discovery's `ee_mode_ok` already refuses that mode, so the case runs with `ee_mode_ok` stubbed to pass and also shows `unit-cost` sending to the same sender under the same stub; it fails if the coordinator-cut check doesn't refuse other-write.
  - "the coordinator-cut check refuses a group-writable file" and "the coordinator-cut check refuses an other-writable file": the new check function, run on 0775 and 0757 files.
  - "the coordinator-cut check refuses a file not owned by the user": the function, run on the physical path of the root-owned `ls` in `/bin`, which `ee_mode_ok` still passes. It's skipped with a message when `$EUID` is 0 or that file isn't owned by uid 0.
  - "coordinator-cut sends to a sender owned by the user with mode 0755": the event is sent.
- [ ] Running `compute` twice on each fixture prints byte-identical output.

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

The successor's reconcile_pass sends the predecessor's handover with its own first context as the after figure, rotation_end and roadmap_close_step send the finish, and the cause order, context-limit included, decides each record's cause.

### Step 5: A session that dies still gets its record

unit-removed.sh record runs cut-capture.sh reap and pick_facts runs the ten-minute stale-run check, so a killed session's last interval is sent as a crash, with breakdown false when its transcript is gone.

### Step 6: A capture never costs more than five seconds

Every capture runs under one deadline in a process group of its own, sends nothing and leaves the ledger unchanged when it overruns, and retries the cut through telemetry/cut-retries until it has had three tries.

### Step 7: A maintainer on another machine can read a lineage

A reference page under skills/coordinate/references/ holds, beside the field table, the backend queries for a lineage's day, one cut's breakdown, read-in by part per role, and the before-and-after comparison that shows one changed read moving only its own source.

## Implementation Sequence

The steps run in order in one pull request. Steps 3 and 4 both need only
step 2 and touch different files, so either can go first; step 5 needs step
4's cause order, step 6 wraps every capture path step 5 completes, and step 7
checks its queries against records from all of them.
