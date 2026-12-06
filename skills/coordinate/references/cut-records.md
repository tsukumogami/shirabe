# Cut records

Every time a coordinator's context is cut, `scripts/cut-capture.sh` sends one
record about it. A cut is a compaction in place, a handover to a successor,
the run finishing, or the session dying. This page is for a maintainer
reading those records back, from any machine, with nothing from the host
that ran the lineage. It lists every field a record can carry and gives four
queries: a lineage's day, one cut's breakdown, read-in by part per role, and
a before-and-after comparison of two cuts. No coordinator loads this page.
`docs/designs/DESIGN-coordinator-succession-context-breakdown.md` is the
design behind the records.

## Where the records are

Each cut is one event under scope `coordinator-cut`, kind `cut`, sent once
through `scripts/emit-event.sh`. Every field is a flat scalar named `cut.*`.
A lineage is every session that drove one coordinator chain, across
compactions and takeovers. Its key, `cut.lineage`, is the koto session id
of the chain's first run, so a lineage's records share it whichever
instance or session sent them.

Three things to know before reading any figure:

- **One record per `cut.id`.** A capture killed in the middle of a send
  can send the same cut again on its next pass. The two records carry one
  `cut.id` and the same figures. Every query below keeps one per id.
- **A missing field is absent, not zero.** A finish or a crash has no
  `cut.context_after`. A crash whose transcript was gone carries only its
  identity, cause, capture, `cut.at` and `cut.breakdown` `false`. Only a
  session's first interval carries `cut.readin_total` and the
  `cut.readin_end.*` parts.
- **Values may arrive as text.** The sender passes every value as
  `key=value`, so a backend can store an integer as a string and
  `cut.breakdown` as the text `true` or `false`. The record-form queries
  convert both.

## The fields

| Field | Shape | Meaning |
|---|---|---|
| `cut.id` | id | `<agent session id>:<n>`, the cut's count key |
| `cut.lineage` | id | the koto session id of the lineage's first run |
| `cut.role` | name | `director` or `manager`. Not sent yet (#2556) |
| `cut.session` | id | the agent session the cut ends |
| `cut.successor` | id | the successor's agent session, on a handover |
| `cut.cause` | name | `finish`, `crash`, `context-limit` (an automatic compaction), `compaction` or `handover` |
| `cut.form` | name | `compaction`, `handover`, `finish` or `end`: what the cut was, whatever its cause |
| `cut.capture` | name | the step that sent it: `loop`, `takeover`, `close`, `reap` or `stale` |
| `cut.at` | int | Unix seconds of the interval's last turn |
| `cut.started_at` | int | Unix seconds of the interval's first turn. Not sent yet (#2593) |
| `cut.wall_s` | int | seconds from the interval's start to its last turn. Not sent yet (#2593) |
| `cut.ticks` | int | `koto next` calls in the interval. Not sent yet (#2593) |
| `cut.turns` | int | turns in the interval. Not sent yet (#2593) |
| `cut.context_before` | int | context at the interval's last turn, in tokens |
| `cut.context_after` | int | context at the first turn after the cut; absent for a finish or a crash |
| `cut.readin_total` | int | context at read-in end, on a session's first interval |
| `cut.readin.harness_baseline`, `.skill_file`, `.brief_and_rules`, `.record_copy`, `.compaction_carry` | int | the `read-in` class's parts at the interval's last turn |
| `cut.readin_end.harness_baseline`, `.skill_file`, `.brief_and_rules`, `.record_copy` | int | the same parts at read-in end |
| `cut.class.read_in`, `.koto_directive`, `.peer_message`, `.record_read`, `.pr_and_doc_read`, `.hook_and_system`, `.own_writing`, `.other` | int | the classes, which sum with `.unattributed` to `cut.context_before` |
| `cut.class.unattributed` | signed int | the growth of turns whose growth was zero or negative; below zero after a cache rebuild |
| `cut.item1.class` to `cut.item10.class` | name | each of the largest items' class |
| `cut.item1.label` to `cut.item10.label` | name | its content-free label |
| `cut.item1.tokens` to `cut.item10.tokens` | int | its share of the context, in tokens |
| `cut.idle_ticks` | int | idle wait ticks in the interval |
| `cut.idle_reread` | int | tokens re-read on idle wait ticks |
| `cut.idle_share_ppm` | int | that re-read's share of the interval's total, in parts per million |
| `cut.breakdown` | name | `false` when the transcript was gone and only timing and cause were sent |

`scripts/emit-event.sh` accepts exactly these fields for the scope and drops
any other. The DESIGN's Key Interfaces section defines each one, and
`scripts/cut-classes.tsv` holds the rules that put an item in a class. The
five fields marked "not sent yet" are accepted by the sender, but no step
computes them, so no record carries them until the issues named beside them
land. Until `cut.role` is sent, the read-in query below puts every record
under the role `none`.

## Running the queries

Each query comes in two forms that read the same fields:

- **The backend form** runs in the backend's log analytics: a search filter
  that picks the events, then SQL over them as the table `logs`, in the same
  way as the query in `docs/guides/offload-live-canary.md`. Declare every
  `@cut.*` column the SQL names as an extra column: `varchar` for an id or a
  name, `bigint` for an integer. A block's first line, `-- filter:`, is the
  search filter to set; a block with more than one statement runs one
  statement at a time, under the same filter. Integer division rounds a
  share toward zero, and the record form rounds the same way.
- **The record form** is a jq program over records in the shape the capture
  sends, one flat JSON object per line. Run it with `jq -nc` on an export of
  the same events, after the flattening line below, or on any
  `expected.ndjson` under `scripts/testdata/cuts/`. A record form takes no
  time window: the window is the time range of the export. A record form
  given a cut id it can't find prints nothing.

Neither the backend form nor the attribute names have been run against live
records yet. No released shirabe sent a cut when this page was written, so
the backend had no events to read. The backend form assumes each `cut.x`
field arrives as the attribute `@cut.x`. The first maintainer to run these
on live records should fix any name that differs, and replace this
paragraph with the date of that run. `scripts/cut-records_test.sh` runs
every record form on the fixtures. It also checks that both forms of a query
name the same fields, and that every field they name is one the sender
accepts.

### Flattening an export

An exported event holds the record's fields as nested attributes (`cut`,
then `class`, then `read_in`). This turns one exported event per line back
into the flat record:

<!-- cut-query: flatten jq -->
```jq
first(.. | objects | select(has("cut")) | .cut)
| [paths(type != "object" and type != "array") as $p | {key: (["cut"] + ($p | map(tostring)) | join(".")), value: getpath($p)}]
| from_entries
```

Run it as `jq -c -f flatten.jq export.ndjson > records.ndjson`.

## A lineage's day

For one lineage over the window you choose: every cut in order, the count
of cuts by cause, the median minutes between cuts, and each class beside the
previous cut's. Records carry no interval timing yet (#2593), so the time
between two cuts is the difference of their `cut.at` values.

<!-- cut-query: lineage-day sql -->
```sql
-- filter: @cut.lineage:<lineage>
-- The cuts, one row each, with the seconds since the previous one.
WITH one AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY "@cut.id" ORDER BY timestamp) AS copy FROM logs),
cuts AS (SELECT * FROM one WHERE copy = 1)
SELECT "@cut.id" AS id, "@cut.session" AS session, "@cut.cause" AS cause,
       "@cut.form" AS form, "@cut.capture" AS capture, "@cut.at" AS at,
       "@cut.at" - LAG("@cut.at") OVER (ORDER BY "@cut.at", "@cut.id") AS gap_s,
       "@cut.context_before" AS context_before, "@cut.context_after" AS context_after,
       "@cut.breakdown" AS breakdown, "@cut.idle_share_ppm" AS idle_share_ppm
FROM cuts ORDER BY at, id;

-- The count of cuts by cause.
WITH one AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY "@cut.id" ORDER BY timestamp) AS copy FROM logs)
SELECT "@cut.cause" AS cause, COUNT(*) AS cuts FROM one WHERE copy = 1 GROUP BY cause;

-- The median minutes between consecutive cuts.
WITH one AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY "@cut.id" ORDER BY timestamp) AS copy FROM logs),
gaps AS (
  SELECT "@cut.at" - LAG("@cut.at") OVER (ORDER BY "@cut.at", "@cut.id") AS gap_s
  FROM one WHERE copy = 1)
SELECT PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY gap_s) / 60.0 AS median_minutes
FROM gaps WHERE gap_s IS NOT NULL;

-- Each class at each cut beside the previous cut's.
WITH one AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY "@cut.id" ORDER BY timestamp) AS copy FROM logs),
cuts AS (SELECT * FROM one WHERE copy = 1)
SELECT "@cut.id" AS id, LAG("@cut.id") OVER w AS previous,
       "@cut.class.read_in" AS read_in, LAG("@cut.class.read_in") OVER w AS read_in_prev,
       "@cut.class.koto_directive" AS koto_directive, LAG("@cut.class.koto_directive") OVER w AS koto_directive_prev,
       "@cut.class.peer_message" AS peer_message, LAG("@cut.class.peer_message") OVER w AS peer_message_prev,
       "@cut.class.record_read" AS record_read, LAG("@cut.class.record_read") OVER w AS record_read_prev,
       "@cut.class.pr_and_doc_read" AS pr_and_doc_read, LAG("@cut.class.pr_and_doc_read") OVER w AS pr_and_doc_read_prev,
       "@cut.class.hook_and_system" AS hook_and_system, LAG("@cut.class.hook_and_system") OVER w AS hook_and_system_prev,
       "@cut.class.own_writing" AS own_writing, LAG("@cut.class.own_writing") OVER w AS own_writing_prev,
       "@cut.class.other" AS other, LAG("@cut.class.other") OVER w AS other_prev,
       "@cut.class.unattributed" AS unattributed, LAG("@cut.class.unattributed") OVER w AS unattributed_prev
FROM cuts WINDOW w AS (ORDER BY "@cut.at", "@cut.id")
ORDER BY "@cut.at", "@cut.id";
```

<!-- cut-query: lineage-day jq -->
```jq
# jq -nc --arg lineage <lineage> -f lineage-day.jq records.ndjson
def num: if . == null then null else tonumber end;
def median: sort | length as $n
  | if $n == 0 then null elif $n % 2 == 1 then .[($n - 1) / 2]
    else (.[$n / 2 - 1] + .[$n / 2]) / 2 end;
def classes: ["cut.class.read_in", "cut.class.koto_directive", "cut.class.peer_message",
  "cut.class.record_read", "cut.class.pr_and_doc_read", "cut.class.hook_and_system",
  "cut.class.own_writing", "cut.class.other", "cut.class.unattributed"];
[inputs | select(."cut.lineage" == $lineage)]
| group_by(."cut.id") | map(.[0])
| sort_by((."cut.at" | num), ."cut.id") as $cuts
| [range(0; $cuts | length) as $i | $cuts[$i] as $c | {
    row: "cut", id: $c."cut.id", session: $c."cut.session", cause: $c."cut.cause",
    form: $c."cut.form", capture: $c."cut.capture", at: ($c."cut.at" | num),
    gap_s: (if $i == 0 then null else ($c."cut.at" | num) - ($cuts[$i - 1]."cut.at" | num) end),
    context_before: ($c."cut.context_before" | num),
    context_after: ($c."cut.context_after" | num),
    breakdown: ($c."cut.breakdown" | if . == null then null else tostring end),
    idle_share_ppm: ($c."cut.idle_share_ppm" | num)}] as $rows
| $rows[],
  {row: "by_cause",
   cuts: ($cuts | group_by(."cut.cause") | map({key: .[0]."cut.cause", value: length}) | from_entries)},
  {row: "median_minutes_between_cuts",
   value: ([$rows[].gap_s | select(. != null)] | median | if . == null then null else . / 60 end)},
  (range(1; $cuts | length) as $i | {row: "classes", id: $cuts[$i]."cut.id",
     previous: $cuts[$i - 1]."cut.id",
     classes: [classes[] as $k | {field: $k, tokens: ($cuts[$i][$k] | num),
                                  previous: ($cuts[$i - 1][$k] | num)}]})
```

A cut whose `breakdown` is `false` has no classes, so its class row shows
null for each.

## One cut's breakdown

For one `cut.id`: each class with its tokens and its share of the context
in parts per million, whether the classes sum to `cut.context_before`, the
`read-in` parts, and the largest items in rank order. The classes, with
`unattributed`, always sum to the context, so a `false` there means the
record was cut short or misread. A record with no breakdown has no classes,
and the check is null in both forms.

<!-- cut-query: cut-breakdown sql -->
```sql
-- filter: @cut.id:"<cut id>"
-- The classes and the sum check.
WITH c AS (
  SELECT *, ROW_NUMBER() OVER (ORDER BY timestamp) AS copy FROM logs)
SELECT "@cut.context_before" AS context_before,
       "@cut.class.read_in" AS read_in, "@cut.class.koto_directive" AS koto_directive,
       "@cut.class.peer_message" AS peer_message, "@cut.class.record_read" AS record_read,
       "@cut.class.pr_and_doc_read" AS pr_and_doc_read, "@cut.class.hook_and_system" AS hook_and_system,
       "@cut.class.own_writing" AS own_writing, "@cut.class.other" AS other,
       "@cut.class.unattributed" AS unattributed,
       ("@cut.class.read_in" + "@cut.class.koto_directive" + "@cut.class.peer_message"
        + "@cut.class.record_read" + "@cut.class.pr_and_doc_read" + "@cut.class.hook_and_system"
        + "@cut.class.own_writing" + "@cut.class.other" + "@cut.class.unattributed")
         = "@cut.context_before" AS sums_to_context,
       "@cut.class.read_in" * 1000000 / NULLIF("@cut.context_before", 0) AS read_in_ppm,
       "@cut.class.koto_directive" * 1000000 / NULLIF("@cut.context_before", 0) AS koto_directive_ppm,
       "@cut.class.peer_message" * 1000000 / NULLIF("@cut.context_before", 0) AS peer_message_ppm,
       "@cut.class.record_read" * 1000000 / NULLIF("@cut.context_before", 0) AS record_read_ppm,
       "@cut.class.pr_and_doc_read" * 1000000 / NULLIF("@cut.context_before", 0) AS pr_and_doc_read_ppm,
       "@cut.class.hook_and_system" * 1000000 / NULLIF("@cut.context_before", 0) AS hook_and_system_ppm,
       "@cut.class.own_writing" * 1000000 / NULLIF("@cut.context_before", 0) AS own_writing_ppm,
       "@cut.class.other" * 1000000 / NULLIF("@cut.context_before", 0) AS other_ppm,
       "@cut.class.unattributed" * 1000000 / NULLIF("@cut.context_before", 0) AS unattributed_ppm,
       "@cut.readin.harness_baseline" AS harness_baseline, "@cut.readin.skill_file" AS skill_file,
       "@cut.readin.brief_and_rules" AS brief_and_rules, "@cut.readin.record_copy" AS record_copy,
       "@cut.readin.compaction_carry" AS compaction_carry
FROM c WHERE copy = 1;

-- The largest items, one row each.
WITH c AS (
  SELECT *, ROW_NUMBER() OVER (ORDER BY timestamp) AS copy FROM logs),
r AS (SELECT * FROM c WHERE copy = 1)
SELECT * FROM (
  SELECT 1 AS item, "@cut.item1.class" AS class, "@cut.item1.label" AS label, "@cut.item1.tokens" AS tokens FROM r
  UNION ALL SELECT 2, "@cut.item2.class", "@cut.item2.label", "@cut.item2.tokens" FROM r
  UNION ALL SELECT 3, "@cut.item3.class", "@cut.item3.label", "@cut.item3.tokens" FROM r
  UNION ALL SELECT 4, "@cut.item4.class", "@cut.item4.label", "@cut.item4.tokens" FROM r
  UNION ALL SELECT 5, "@cut.item5.class", "@cut.item5.label", "@cut.item5.tokens" FROM r
  UNION ALL SELECT 6, "@cut.item6.class", "@cut.item6.label", "@cut.item6.tokens" FROM r
  UNION ALL SELECT 7, "@cut.item7.class", "@cut.item7.label", "@cut.item7.tokens" FROM r
  UNION ALL SELECT 8, "@cut.item8.class", "@cut.item8.label", "@cut.item8.tokens" FROM r
  UNION ALL SELECT 9, "@cut.item9.class", "@cut.item9.label", "@cut.item9.tokens" FROM r
  UNION ALL SELECT 10, "@cut.item10.class", "@cut.item10.label", "@cut.item10.tokens" FROM r) items
WHERE label IS NOT NULL ORDER BY item;
```

<!-- cut-query: cut-breakdown jq -->
```jq
# jq -nc --arg id <cut id> -f cut-breakdown.jq records.ndjson
def num: if . == null then null else tonumber end;
def classes: ["cut.class.read_in", "cut.class.koto_directive", "cut.class.peer_message",
  "cut.class.record_read", "cut.class.pr_and_doc_read", "cut.class.hook_and_system",
  "cut.class.own_writing", "cut.class.other", "cut.class.unattributed"];
def parts: ["cut.readin.harness_baseline", "cut.readin.skill_file", "cut.readin.brief_and_rules",
  "cut.readin.record_copy", "cut.readin.compaction_carry"];
def items: [
  ["cut.item1.class", "cut.item1.label", "cut.item1.tokens"],
  ["cut.item2.class", "cut.item2.label", "cut.item2.tokens"],
  ["cut.item3.class", "cut.item3.label", "cut.item3.tokens"],
  ["cut.item4.class", "cut.item4.label", "cut.item4.tokens"],
  ["cut.item5.class", "cut.item5.label", "cut.item5.tokens"],
  ["cut.item6.class", "cut.item6.label", "cut.item6.tokens"],
  ["cut.item7.class", "cut.item7.label", "cut.item7.tokens"],
  ["cut.item8.class", "cut.item8.label", "cut.item8.tokens"],
  ["cut.item9.class", "cut.item9.label", "cut.item9.tokens"],
  ["cut.item10.class", "cut.item10.label", "cut.item10.tokens"]];
first(inputs | select(."cut.id" == $id)) as $c
| ($c."cut.context_before" | num) as $ctx
| {row: "classes", id: $id, context_before: $ctx,
   classes: [classes[] as $k | ($c[$k] | num) as $t
             | {field: $k, tokens: $t,
                share_ppm: (if $t == null or $ctx == null or $ctx == 0 then null
                            else ($t * 1000000 / $ctx | if . < 0 then ceil else floor end) end)}],
   sums_to_context: ([classes[] as $k | $c[$k] | num] as $v
                     | if $ctx == null or any($v[]; . == null) then null else ($v | add) == $ctx end)},
  {row: "readin", parts: [parts[] as $k | {field: $k, tokens: ($c[$k] | num)}]},
  (range(0; 10) as $i | items[$i] as $f | select($c[$f[1]] != null)
   | {row: "item", rank: ($i + 1), class: $c[$f[0]], label: $c[$f[1]], tokens: ($c[$f[2]] | num)})
```

## Read-in by part per role

Over the window you choose, for each record that starts a session (one that
carries `cut.readin_total`), the median context at read-in end and the
median of each of its four parts, per role, with the count of records
behind each median. Set a role's row beside the hand-measured read-in
figures it is meant to replace. Records carry no role yet (#2556), so for
now every record falls under `none`.

<!-- cut-query: readin-by-role sql -->
```sql
-- filter: @cut.readin_total:*
WITH one AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY "@cut.id" ORDER BY timestamp) AS copy FROM logs)
SELECT COALESCE("@cut.role", 'none') AS role, COUNT(*) AS records,
       PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY "@cut.readin_total") AS readin_total,
       PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY "@cut.readin_end.harness_baseline") AS harness_baseline,
       PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY "@cut.readin_end.skill_file") AS skill_file,
       PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY "@cut.readin_end.brief_and_rules") AS brief_and_rules,
       PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY "@cut.readin_end.record_copy") AS record_copy
FROM one WHERE copy = 1
GROUP BY role ORDER BY role;
```

<!-- cut-query: readin-by-role jq -->
```jq
# jq -nc -f readin-by-role.jq records.ndjson
def num: if . == null then null else tonumber end;
def median: sort | length as $n
  | if $n == 0 then null elif $n % 2 == 1 then .[($n - 1) / 2]
    else (.[$n / 2 - 1] + .[$n / 2]) / 2 end;
def parts: ["cut.readin_total", "cut.readin_end.harness_baseline", "cut.readin_end.skill_file",
  "cut.readin_end.brief_and_rules", "cut.readin_end.record_copy"];
[inputs | select(."cut.readin_total" != null)]
| group_by(."cut.id") | map(.[0])
| group_by(."cut.role" // "none")[]
| . as $group
| {role: ($group[0]."cut.role" // "none"), records: ($group | length),
   medians: [parts[] as $k | {field: $k, tokens: ([$group[][$k] | num | select(. != null)] | median)}]}
```

## Before and after

For two cuts, one from a run before a change and one from a run after it,
each class's tokens in both, the change, and the change as parts per million
of the before figure, with the context itself as the last row. A change
that shortened or replaced one read should move that read's class and the
context by about the same amount, and leave every other class close to
where it was. Pick two cuts at the same point of comparable runs: the same
cut number of a session doing the same work.

<!-- cut-query: before-after sql -->
```sql
-- filter: @cut.id:("<before cut id>" OR "<after cut id>")
-- One row per class, the two cuts side by side.
WITH one AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY "@cut.id" ORDER BY timestamp) AS copy FROM logs),
b AS (SELECT * FROM one WHERE copy = 1 AND "@cut.id" = '<before cut id>'),
a AS (SELECT * FROM one WHERE copy = 1 AND "@cut.id" = '<after cut id>'),
t AS (
  SELECT 'read_in' AS class, b."@cut.class.read_in" AS before, a."@cut.class.read_in" AS after FROM b, a
  UNION ALL SELECT 'koto_directive', b."@cut.class.koto_directive", a."@cut.class.koto_directive" FROM b, a
  UNION ALL SELECT 'peer_message', b."@cut.class.peer_message", a."@cut.class.peer_message" FROM b, a
  UNION ALL SELECT 'record_read', b."@cut.class.record_read", a."@cut.class.record_read" FROM b, a
  UNION ALL SELECT 'pr_and_doc_read', b."@cut.class.pr_and_doc_read", a."@cut.class.pr_and_doc_read" FROM b, a
  UNION ALL SELECT 'hook_and_system', b."@cut.class.hook_and_system", a."@cut.class.hook_and_system" FROM b, a
  UNION ALL SELECT 'own_writing', b."@cut.class.own_writing", a."@cut.class.own_writing" FROM b, a
  UNION ALL SELECT 'other', b."@cut.class.other", a."@cut.class.other" FROM b, a
  UNION ALL SELECT 'unattributed', b."@cut.class.unattributed", a."@cut.class.unattributed" FROM b, a
  UNION ALL SELECT 'context_before', b."@cut.context_before", a."@cut.context_before" FROM b, a)
SELECT class, before, after, after - before AS change,
       CASE WHEN before = 0 THEN NULL ELSE (after - before) * 1000000 / before END AS change_ppm
FROM t;
```

<!-- cut-query: before-after jq -->
```jq
# jq -nc --arg before <before cut id> --arg after <after cut id> -f before-after.jq records.ndjson
def num: if . == null then null else tonumber end;
def fields: ["cut.class.read_in", "cut.class.koto_directive", "cut.class.peer_message",
  "cut.class.record_read", "cut.class.pr_and_doc_read", "cut.class.hook_and_system",
  "cut.class.own_writing", "cut.class.other", "cut.class.unattributed", "cut.context_before"];
[inputs] as $all
| first($all[] | select(."cut.id" == $before)) as $b
| first($all[] | select(."cut.id" == $after)) as $a
| fields[] as $k
| ($b[$k] | num) as $x | ($a[$k] | num) as $y
| {field: $k, before: $x, after: $y,
   change: (if $x == null or $y == null then null else $y - $x end),
   change_ppm: (if $x == null or $y == null or $x == 0 then null
                else (($y - $x) * 1000000 / $x | if . < 0 then ceil else floor end) end)}
```
