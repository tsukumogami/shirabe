# shellcheck shell=bash
# ci-coverage-lib.sh -- read a repository's hosted workflows beside the
# coverage its verification map declares.
#
# Sourced, never run. Sourcing it defines functions and variables, sources
# the three libraries below, and does nothing else: it starts no program and
# prints nothing.
#
# scripts/check-ci-coverage.sh, the drift check, is its first reader. The
# reader answers one question for every job a pull request starts: which
# declared unit, if any, is each of its `run:` steps? It answers by the
# step's script path and argument array and never by a covered job's id or
# name, so a renamed job reads the same and an edited command does not.
#
# The map is loaded by skills/work-on/scripts/verification-lib.sh, the
# library the work-on supervisor and scripts/local-ci.sh load it with, and
# its `coverage`, `tools` and `local_ci` fields are held to
# scripts/local-ci/units.sh and scripts/local-ci/env.sh, the runner's own
# rules. A map the runner would refuse is refused here in the same words.
# Workflows are read with mikefarah yq v4, the yq the other YAML-walking
# checks use and their workflows pin by checksum; nothing here installs it.
#
# What the reader takes a workflow to say:
#
#   - A workflow counts when its `on` names a trigger a pull request is
#     gated by: `pull_request`, `pull_request_target` or `merge_group`. Its
#     path filter is `on.pull_request.paths`, or `on.pull_request_target.paths`
#     when it has no `pull_request` trigger, absent when there is none.
#   - A `run:` step is a single command when it is one line that splits into
#     words as a shell would split them, with nothing left for the shell to
#     do: no pipe, list, redirection, expansion, substitution or glob outside
#     quotes. Its first word is a repository script when it is written with
#     a slash and names a file under the root. Every other `run:` step is
#     inline. A leading `./` is set aside on both sides of a comparison.
#     `bash scripts/x.sh` is inline: its first word is `bash`.
#   - A step that is neither a unit's `run` nor a setup command, and whose
#     text names a unit's script as a word of its own (through `bash` or
#     `sh`, behind a longer path, or with other arguments), is `near` that
#     unit: it is the unit's step, run another way than the unit declares.
#   - A workflow a pull request itself starts has a `pull_request` or
#     `pull_request_target` trigger. One that only `merge_group` starts is
#     read, and its jobs do not count as running a unit.
#   - A job's platforms are read from the text of its `runs-on` and of every
#     matrix value that text names: `linux` when it says ubuntu or linux,
#     `macos` when it says macos. A matrix written as one expression counts
#     for every platform the expression names, whichever event it is for.
#     Its `runners` are every label that text resolves to, and the matrix
#     dimensions `runs-on` does not name. A matrix written as one expression
#     is marked as such: its dimensions and values are not in the file.
#   - A runner label is known when it says ubuntu, linux or macos. The
#     reader also sets aside `self-hosted`, the processor labels `x64`,
#     `arm64` and `arm`, and a `${{ }}` expression, none of which names an
#     operating system. Every other label is unknown. `label_known` is the
#     one place this is decided.
#   - A step's `env` is its workflow's, its job's and its own, a later one
#     replacing an earlier one of the same name, each value as the text a
#     program would see and each entry marked with the level it came from.
#   - A step's shell is its own `shell`, else its job's
#     `defaults.run.shell`, else its workflow's, marked with the level it
#     came from.
#   - A job's container is the image its `container` names, written as a
#     string or as `image:` in a mapping. Its services are the keys of its
#     `services`.
#   - A setup action is a `uses:` step whose action is named `setup-<tool>`;
#     its version is the first `with` key ending `-version`, and its version
#     file the first ending `-version-file`.
#   - Every `uses:` step is read against the list of actions a job that runs
#     a unit may use, before the unit or after it: `actions/checkout` with
#     the keys `fetch-depth`, `persist-credentials` and `show-progress`,
#     `actions/setup-<tool>` with its version key, and, before the unit
#     only, `actions/cache` of paths under `${{ runner.temp }}` with `path`,
#     `key` and `restore-keys`. An action that is not on the list is marked
#     so, and so is each `with` key a listed action is given that the list
#     does not name. `uses_listing` is the one place the list is kept.
#   - A local action is a `uses:` step whose value starts `./`. The steps
#     inside it are not read. `./.github/actions/setup-suites` given no
#     input but `jq`, `yq`, `rust`, `cargo-cache` and `koto` is not counted
#     as one: it is a job's `suites_actions` entry, with `extra` the inputs
#     besides jq and yq it is given (one written `false` left out). With
#     `yq` the version its action.yml installs (YQ_VERSION) and the checksum
#     it verifies the download with (YQ_SHA256) are read from the
#     tree for the check to hold to the map's yq pin, and the channel of
#     rust-toolchain.toml for the check to hold to the rustc pin.
#   - A step runs a suite list when it is `scripts/run-suites.sh --list
#     <file>`, through `bash` or not; with `--report-not-run` after it, it
#     runs no entry. Its kind is `list`. A unit whose `run` is
#     `scripts/run-suites.sh --list <file> --only <entry>` is that entry's
#     unit: no step matches it by its command, and a job runs it when a step
#     of the job runs its list and the list holds the entry. Each list is
#     read with scripts/lib/suite-run.sh, the runner's own reader, so a list
#     the runner would refuse is refused here in its words.
#   - A `hosted_only` entry accounts for a job when its `match` is `{"run":
#     [...]}` and the job has that single command; `{"uses": "<workflow>"}`
#     and the job calls that reusable workflow (a trailing `@<ref>` set
#     aside on both sides); or `{"workflow": "<path>", "job": "<id>"}` and
#     the job is that one. A job accounted for is read no further.
#
#   CCOV_MAP_PATH
#       where a repository keeps its map, relative to its root.
#   CCOV_HOSTED_ONLY_REASONS
#       the fixed reasons a `hosted_only` entry may give, space-separated.
#       This is their one definition.
#
#   ccov_tools_ok
#       Returns 0 when jq and mikefarah yq v4 are on the search path, 2 with
#       a message on stderr otherwise.
#
#   ccov_map_load <map file>
#       Prints the map's coverage as one JSON object:
#         {"declared": <whether it has a coverage section>,
#          "units": [{"id", "run", "class", "reason", "paths", "tools",
#                     "env", "container", "tree_only", "sliced_by",
#                     "list"}...],
#          "tools": {...}, "env": {...},
#          "hosted_only": [{"n", "match", "reason"}...]}
#       A unit with no `class` has "linux-bound", and each unit carries its
#       `setup`, the commands its job runs before it, [] when it declares
#       none, `suites_inputs`, [] when it declares none, `list`, {"file", "entry"} for a unit of a list entry and
#       null for any other, and `list_setup`, [] when it declares none; a
#       `list_setup` on a unit that is no list entry, or not a list of
#       {"run", "env"} steps, refuses the map. Returns 2, with the reason on stderr and nothing on
#       stdout, for a map that is missing, malformed or breaks a field rule.
#
#   ccov_workflows_load <root> <out file> <workflow file>...
#       Writes each workflow to <out file> as one JSON line,
#       {"workflow": <path relative to the root>, "doc": <the YAML>}.
#       Returns 2, with the reason on stderr, for a file that is missing or
#       is not one YAML document.
#
#   ccov_model <root> <map json file> <workflows file>
#       Prints the join as one JSON object, {"map": ..., "jobs": [...],
#       "lists": {"files": {<path>: {"ok", "entries" or "error"}},
#       "protected": [<path>...], "protected_dirs": [<directory>...],
#       "same_skipping": <bool>, "setup_suites": {"ok", "version" and
#       "sha256", or "error"}, "rust_toolchain": {"ok", "channel" or
#       "error"}}}, `protected` being the runner's SUITE_RUN_PROTECTED,
#       `protected_dirs` its SUITE_RUN_PROTECTED_DIRS, both from the runner
#       beside this file, `same_skipping` whether the runner in <root> skips
#       entries by the same rule (ccov_same_skipping),
#       `setup_suites` the yq version the suites setup action installs and
#       the sha256 it checks the download with (null when it has no
#       YQ_SHA256 line), and `rust_toolchain`
#       the channel rust-toolchain.toml names.
#       <map json file> holds what ccov_map_load printed. Each job of a
#       pull-request workflow is
#         {"workflow", "job", "name", "uses", "if", "platforms",
#          "pr_started", "filter", "paths_ignore", "workdir", "hosted_only",
#          "steps", "list_units", "suites_actions",
#          "runners", "container", "services", "setup_actions",
#          "local_actions", "uses_steps"}
#       where `hosted_only` is the entry that accounts for the job or null,
#       `filter` the workflow's path filter or null, `runners` is
#       {"labels": [...], "unknown": [<label the reader can't place>...],
#        "extra": [<matrix dimension>...], "matrix_expr": <whether the
#        matrix is one expression>}, `container` is {"image"} or null,
#       `services` the names of the job's services, each setup action is
#       {"n", "uses", "tool", "version", "version_file"}, each local action
#       {"n", "uses"}, each suites setup action {"n", "uses", "yq", "extra"}, each
#       of `uses_steps` (every `uses:` step of the job) {"n", "uses",
#       "listed", "before_only", "outside", "with_unlisted"}, and each
#       `run:` step is
#         {"n", "name", "if", "kind", "text", "argv", "why",
#          "unit", "setup", "near", "workdir", "list", "raw", "own_env",
#          "shell", "shell_from", "env": [{"name", "value", "from"}...]}
#       `list_units` the list-entry units the job runs, each {"unit", "n"
#       (the step), "file", "entry": {"name", "events", "paths", "flags"}},
#       `list` {"file", "report"} for a step that runs a suite list, `raw`
#       the step's run text as written and `own_env` its own env, which a
#       unit's list_setup is compared with, with `kind` "command", "inline"
#       or "list", `why` saying what makes it inline, `unit` the id of the
#       unit whose `run` equals `argv` or null, `setup` whether `argv` is a
#       setup command of some unit, `near` a unit whose script the step's
#       text names without being its `run`, `pr_started` whether a pull
#       request itself starts the job's workflow, and `shell_from` the level
#       the shell came from, null with no shell. Returns 2, with the
#       reason on stderr, for a workflow whose jobs or steps aren't shaped
#       as a workflow's are.
#
#   ccov_table <model file>
#       Prints the model as tab-separated lines under a header line:
#       workflow, job, platforms, job_if, step, step_if, command, matched,
#       class. One line per `run:` step, and one for a job that has none or
#       is hosted-only. `matched` is a unit's id, `setup`, `list`,
#       `hosted-only:<reason>` or `-`; an empty column is `-`.
#
#   ccov_read <root> <map file> <workflow file>...
#       The three steps above in one call: prints the table. It makes a
#       scratch directory for the files between them and removes it.
#
# Every function fails closed: what it can't read is a non-zero return and a
# message on stderr, never an empty answer.
#
# Written for the bash 3.2 floor, without `set -e`.

CCOV_LIB_DIR=${BASH_SOURCE[0]%/*}
[ "$CCOV_LIB_DIR" != "${BASH_SOURCE[0]}" ] || CCOV_LIB_DIR=.

# shellcheck source=../skills/work-on/scripts/verification-lib.sh
. "$CCOV_LIB_DIR/../skills/work-on/scripts/verification-lib.sh" || return 2
# shellcheck source=local-ci/units.sh
. "$CCOV_LIB_DIR/local-ci/units.sh" || return 2
# shellcheck source=local-ci/env.sh
. "$CCOV_LIB_DIR/local-ci/env.sh" || return 2

# shellcheck disable=SC2034 # read by check-ci-coverage.sh and by a caller
CCOV_MAP_PATH=.claude/shirabe-extensions/verification-map.json
CCOV_HOSTED_ONLY_REASONS="pr-state secret write-token runner-timing clean-install required-check"
# The variables scripts/run-suites.sh reads for itself and starts no entry's
# command with (scripts/lib/suite-run.sh, "The runner environment"): a list
# step's env may set them without a list-entry unit declaring them.
CCOV_RUNNER_VARS="SUITE_JOBS SUITE_BASE SUITE_EVENT SUITE_READY SUITE_SLICE SUITE_SLICE_COSTS GITHUB_STEP_SUMMARY"

# The map's part: the runner's field rules, then the two sections only the
# reader reads.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
CCOV_MAP_JQ='
def cmd_shape: type == "array" and length > 0 and all(type == "string") and .[0] != "";
def text_shape: type == "string" and . != "";
# list_ref (local-ci/units.sh): a unit`s run as {file, entry} when it is one
# entry of a suite list, else null.
def hosted_only_ok:
  if has("hosted_only") | not then []
  else need((.hosted_only | type) == "array"; "the map: hosted_only is not an array")
    | .hosted_only | to_entries
    | map(.key as $n | .value
          | need(type == "object" and (.match | type) == "object";
                 "the map: hosted_only entry \($n): match is not an object")
          | need((.reason | type) == "string";
                 "the map: hosted_only entry \($n): reason is not a string")
          | (.match | keys) as $k
          | need(($k == ["run"] and (.match.run | cmd_shape))
                 or ($k == ["uses"] and (.match.uses | text_shape))
                 or ($k == ["job", "workflow"] and (.match.job | text_shape) and (.match.workflow | text_shape));
                 "the map: hosted_only entry \($n): match is not {\"run\": [<argument>...]}, {\"uses\": \"<workflow>\"} or {\"workflow\": \"<path>\", \"job\": \"<id>\"}")
          | {n: $n, match, reason})
  end;
try (
  . as $map
  | side_units("the map") as $units
  | side_tools("the map") as $tools
  | tools_pinned($units; $tools)
  | ((if has("local_ci") then .local_ci else {} end) | local_ci_ok("the map")) as $lc
  # list_setup: the steps a list`s job runs before the list for the runner
  # (inline steps no unit setup can be), each {run, env} as the step is
  # written. Only a list-entry unit has one; the local run runs none.
  | ($units | map(. as $u | (.run | list_ref) as $l
      | need(($u | has("list_setup") | not) or $l != null;
             "the map: unit \($u.id): list_setup is only for a unit of a suite-list entry")
      | need(($u | has("list_setup") | not)
             or (($u.list_setup | type) == "array"
                 and ($u.list_setup | all(type == "object" and (.run | type) == "string" and .run != ""
                      and ((keys - ["run", "env"]) | length) == 0
                      and ((has("env") | not) or ((.env | type) == "object" and all(.env[]; type == "string"))))));
             "the map: unit \($u.id): list_setup is not a list of steps, each {\"run\": <text>} with an optional \"env\" of strings")
      | . + {list: $l, list_setup: (.list_setup // [])})) as $units
  # suites_inputs: the inputs of the suites setup action, besides jq and yq,
  # the unit says its job may give it, each one the check allows. rust needs
  # the unit to name the rustc pin, which is the toolchain the tree selects.
  | ($units | map(. as $u
      | need(($u | has("suites_inputs") | not)
             or (($u.suites_inputs | type) == "array"
                 and ($u.suites_inputs | all(. == "rust" or . == "cargo-cache" or . == "koto")));
             "the map: unit \($u.id): suites_inputs is not a list of rust, cargo-cache and koto, the inputs of the suites setup action a unit may declare")
      | need((($u.suites_inputs // []) | index("rust")) == null or ($u.tools | index("rustc")) != null;
             "the map: unit \($u.id): suites_inputs names rust and the unit names no rustc tool; the pin of rustc is the toolchain its job builds with")
      | . + {suites_inputs: (.suites_inputs // [])})) as $units
  | {declared: has("coverage"), units: $units,
     tools: $tools, env: ($lc.env // {}),
     hosted_only: hosted_only_ok}
) catch {error: (if type == "string" then . else tostring end)}
'

# The join. $map is [<what ccov_map_load printed>], $wfs the workflow lines,
# and $scripts either [null], which asks for the first words to look for
# under the root, or [[<path>...]], the ones that were found there.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
CCOV_MODEL_JQ='
def need(cond; msg): if cond then . else error(msg) end;
def squash: gsub("[\\t\\r\\n]+"; " ");
def trimmed: sub("^[ \\t\\r\\n]+"; "") | sub("[ \\t\\r\\n]+$"; "");
def norm: if length > 0 then [(.[0] | ltrimstr("./"))] + .[1:] else . end;
def uses_name: sub("@[^@]*$"; "");

# words: one line, split as a shell splits a simple command. {argv} when
# the shell would do nothing more than split it, {why} otherwise.
def words:
  reduce (explode[] | [.] | implode) as $c
    ({mode: "plain", esc: null, cur: null, out: [], why: null};
     if .why != null then .
     elif .esc == "plain" then .cur = ((.cur // "") + $c) | .esc = null
     elif .esc == "dq" then
       .cur += (if $c == "\"" or $c == "\\" or $c == "$" or $c == "`" then $c else "\\" + $c end) | .esc = null
     elif .mode == "sq" then
       if $c == "\u0027" then .mode = "plain" else .cur += $c end
     elif .mode == "dq" then
       if $c == "\"" then .mode = "plain"
       elif $c == "\\" then .esc = "dq"
       elif $c == "$" or $c == "`" then .why = "an expansion (\($c)) the shell would make"
       else .cur += $c end
     elif $c == " " or $c == "\t" then
       if .cur != null then .out += [.cur] | .cur = null else . end
     elif $c == "\u0027" then .mode = "sq" | .cur = (.cur // "")
     elif $c == "\"" then .mode = "dq" | .cur = (.cur // "")
     elif $c == "\\" then .esc = "plain"
     elif ($c | test("[|&;<>()$`*?{}\\[\\]]")) then .why = "\($c), which the shell would act on"
     elif ($c == "#" or $c == "~") and .cur == null then .why = "\($c), which the shell would act on"
     else .cur = ((.cur // "") + $c)
     end)
  | if .why != null then {why}
    elif .mode != "plain" or .esc != null then {why: "a quote that is never closed"}
    else (if .cur != null then .out + [.cur] else .out end) as $argv
      | if ($argv | length) == 0 then {why: "no command"} else {argv: $argv} end
    end;

# step_cmd: a step with `run`, as {kind: "command", text, argv} or
# {kind: "inline", text, why}, before the first word is looked for.
def step_cmd:
  (.run | if type == "string" then . else tojson end | trimmed) as $text
  | if ($text | test("\n")) then {kind: "inline", text: ($text | squash), why: "a multi-line run block"}
    else ($text | words) as $w
      | if $w.why != null then {kind: "inline", text: $text, why: $w.why}
        else {kind: "command", text: $text, argv: ($w.argv | norm), first: $w.argv[0]}
        end
    end;
# A first word that could name a file under the root: written with a slash,
# not from the file system root, and never climbing out with `..`.
def script_shaped: test("/") and (startswith("/") | not) and (test("(^|/)\\.\\.(/|$)") | not);
# list_cmd: input what step_cmd gave. {file, report} for a step that runs a
# suite list, `scripts/run-suites.sh --list <file>`, through `bash` or not,
# with `report` true for the same with `--report-not-run`, which runs no
# entry. null for any other step.
def list_cmd:
  if .kind != "command" then null
  else (.argv | if .[0] == "bash" then .[1:] | norm else . end) as $a
    | if ($a | length) >= 3 and $a[0] == "scripts/run-suites.sh" and $a[1] == "--list" then
        if ($a | length) == 3 then {file: ($a[2] | ltrimstr("./")), report: false}
        elif ($a | length) == 4 and $a[3] == "--report-not-run" then {file: ($a[2] | ltrimstr("./")), report: true}
        else null end
      else null end
  end;

def cond: if . == null then null elif type == "string" then squash else tojson end;
# The triggers that gate a pull request: the run on the pull request itself,
# the one in the base repository, and the merge queue.
def pr_triggers: ["pull_request", "pull_request_target", "merge_group"];
# `.["true"]` covers a YAML 1.1 reader, which turns the key `on` into `true`.
def on_any($names):
  (.on // .["true"] // null) as $on
  | if ($on | type) == "string" then ($names | index($on)) != null
    elif ($on | type) == "array" then any($names[]; . as $t | ($on | index($t)) != null)
    elif ($on | type) == "object" then any($names[]; . as $t | $on | has($t))
    else false end;
def pr_trigger: on_any(pr_triggers);
# pr_started: whether a pull request itself starts the workflow. The merge
# queue starts its run after the checks of the pull request have passed, so
# a unit only a merge_group workflow runs is run by no job of a pull request.
def pr_started: on_any(["pull_request", "pull_request_target"]);
# names_unit($units): input the text of a step. Output the id of the first
# unit whose script the text names as a word of its own: bare, behind `./`
# or a longer path, after a shell (`bash scripts/x.sh`), with any arguments.
# The words are the runs of characters a path is written with. null when it
# names none. A unit whose first word has no slash (a program on the search
# path) is named by no step this way.
def names_unit($units):
  [splits("[^A-Za-z0-9_./@%+-]+") | select(length > 0) | ltrimstr("./")] as $words
  | first($units[] | (.run | norm)[0] as $script
          | select(($script | test("/")) and any($words[]; . == $script or endswith("/" + $script)))
          | .id) // null;
# The path filter is that of the pull_request trigger, or of
# pull_request_target when the workflow has no pull_request trigger. The
# merge queue has none.
def pr_section:
  (.on // .["true"] // null) as $on
  | if ($on | type) != "object" then {}
    elif ($on.pull_request | type) == "object" then $on.pull_request
    elif ($on | has("pull_request") | not) and ($on.pull_request_target | type) == "object" then $on.pull_request_target
    else {} end;
def has_workdir: (.["working-directory"]? // null) != null;
# env_of($from): an `env` mapping as [{name, value, from}], values as the
# text a program would see. An `env` that is not a mapping (one expression,
# say) is one entry no unit can declare.
def env_text: if type == "string" then . elif . == null then "" else tojson end;
def env_of($from):
  if . == null then []
  elif type == "object" then [to_entries[] | {name: .key, value: (.value | env_text), from: $from}]
  else [{name: "(the whole env)", value: (tojson), from: $from}] end;
# env_merged: a list of entries with a later one replacing an earlier one of
# the same name, as the env of a step replaces that of its job, and the env
# of a job that of its workflow.
def env_merged: reduce .[] as $e ([]; map(select(.name != $e.name)) + [$e]);
# run_shell: the `defaults.run.shell` of a workflow or of a job, or null.
def run_shell:
  (.defaults.run? // null)
  | if type == "object" then (.shell? // null) else null end
  | if . == null then null else env_text end;
# job_container: the `container` of a job as {image}, whether it is written
# `container: <image>` or `container: {image: <image>}`, or null.
def job_container:
  (.container? // null)
  | if . == null then null
    elif type == "object" then {image: (.image? // null | if . == null then null else env_text end)}
    else {image: env_text} end;
# job_services: the names of the `services` of a job. A `services` that is
# not a mapping (one expression, say) is one name the check can print.
def job_services:
  (.services? // null)
  | if . == null then [] elif type == "object" then keys else ["(not a mapping: \(tojson))"] end;
# The two platforms the classes cover, as a runner label or any text that
# holds one names them. These two tests are the one place a platform is
# recognised: `platforms` and `label_known` both read through them.
def says_linux: test("ubuntu|linux"; "i");
def says_macos: test("macos"; "i");
# label_known: whether a runner label is one the reader can place. A label
# that names Linux or macOS is known. Three kinds of label name neither and
# are still no finding:
#   self-hosted          says who operates the machine, not what it runs;
#                        the label beside it names the operating system
#   x64, arm64, arm      name a processor; the classes are about the
#                        operating system, and a unit has no leg per processor
#   a ${{ }} expression  has a value that is not in the file. Where it names
#                        a matrix value, the values are read in its place;
#                        where it names nothing readable the job has no
#                        platform, which is a finding of its own
def label_known:
  says_linux or says_macos
  or (. as $l | ["self-hosted", "x64", "arm64", "arm"] | index($l)) != null
  or test("\\$\\{\\{");
# runners: what a job says about the machines it runs on.
#   labels       every runner label the job can resolve to: the text of
#                runs-on, or, where runs-on names matrix values, those values
#   unknown      the labels among them that label_known does not place
#   extra        the matrix dimensions runs-on does not name: each multiplies
#                the job by something other than the runner
#   matrix_expr  whether the matrix is written as one expression, so that
#                neither its dimensions nor its values are in the file
def runners:
  (.["runs-on"] // null) as $ro
  | ($ro | tojson) as $r
  | ([$r | match("matrix\\.([A-Za-z0-9_-]+)"; "g") | .captures[0].string] | unique) as $keys
  | (.strategy.matrix? // null) as $m
  | (if ($m | type) == "object" then [$m | keys[] | select(. != "include" and . != "exclude")] else [] end) as $dims
  | (if ($m | type) == "object" and ($m.include? | type) == "array"
     then [$m.include[] | select(type == "object") | keys[]] | unique else [] end) as $included
  | {extra: ([($dims + $included)[] | select(. as $k | ($keys | index($k)) == null)] | unique),
     matrix_expr: ($m != null and ($m | type) != "object"),
     labels: ((if ($keys | length) == 0 then [$ro | .. | strings]
               elif ($m | type) == "object" then
                 [$keys[] as $k
                  | ($m[$k]? // empty),
                    (($m.include? // []) | if type == "array" then .[] else empty end
                     | select(type == "object") | .[$k]? // empty)
                  | .. | strings]
               else [] end) | unique)}
  | . + {unknown: [.labels[] | select(label_known | not)]};
# setup_action: a `uses:` step that installs a tool, as {uses, tool, version,
# version_file} or null. Such an action is named setup-<tool>, takes the
# version in a `with` key ending -version, and may be told to read it from a
# file with a key ending -version-file, which is then the name of that key.
def setup_action:
  if (.uses? | type) != "string" or (.uses | startswith("./")) then null
  else (.uses | sub("@[^@]*$"; "") | split("/") | last) as $last
    | if ($last | startswith("setup-") | not) or ($last | length) <= 6 then null
      else ((.with? // {}) | if type == "object" then to_entries else [] end) as $with
        | {uses: .uses, tool: $last[6:],
           version: (first($with[] | select(.key | endswith("-version")) | .value | env_text) // null),
           version_file: (first($with[] | select(.key | endswith("-version-file")) | .key) // null)}
      end
  end;
# uses_listing: a `uses:` step read against the list of actions a job that
# runs a unit may use before the unit, as {listed, with_unlisted}. The list
# is short on purpose. A unit starts from a fresh clone of the merge commit
# with the pinned tools, and each entry is an action the local run has an
# equal of:
#   actions/checkout         the clone. It may be given fetch-depth,
#                            persist-credentials and show-progress, which
#                            change no file of the tree. Any other key
#                            (ref, repository, path, submodules, lfs,
#                            sparse-checkout and the rest) gives the hosted
#                            unit another tree than the local one.
#   actions/setup-<tool>     a tool the map pins. It may be given the key
#                            that names the version (`*-version`);
#                            setup_action below holds that version to the
#                            pin. A `*-version-file` key is let through here
#                            only because setup_action reports it itself:
#                            the version is then in a file the check does
#                            not read.
#   actions/cache            before a unit only, given `path` and `key` and
#                            optionally `restore-keys`, every path line
#                            under ${{ runner.temp }}: a cache there holds
#                            tools, never content of the tree. `outside`
#                            holds each path line that is not.
# Every other action is not listed, whatever it does: one that installs a
# tool under another name, one that generates code, one that restores a
# cache into the tree. `with_unlisted` holds the keys a listed action was
# given that the list does not name, and `before_only` marks an action
# allowed before a unit and not after it. This is the one place the list is
# kept, with suites_ok below for the one local action it allows;
# skills/work-on/references/verification-map.md states it for a reader.
def uses_listing:
  (.uses | uses_name) as $a
  | ((.with? // {}) | if type == "object" then keys else ["(a with that is not a mapping)"] end) as $keys
  | if $a == "actions/checkout" then
      {listed: true, before_only: false, outside: [],
       with_unlisted: [$keys[] | select(. as $k | ["fetch-depth", "persist-credentials", "show-progress"] | index($k) == null)]}
    elif ($a | test("^actions/setup-[A-Za-z0-9_.-]+$")) then
      {listed: true, before_only: false, outside: [],
       with_unlisted: [$keys[] | select((endswith("-version") or endswith("-version-file")) | not)]}
    elif $a == "actions/cache" then
      {listed: true, before_only: true,
       with_unlisted: [$keys[] | select(. as $k | ["path", "key", "restore-keys"] | index($k) == null)],
       outside: [((.with? // {}) | if type == "object" then (.path? // "") else "" end | env_text
                  | split("\n")[] | trimmed | select(length > 0))
                 | select((test("^\\$\\{\\{ *runner\\.temp *\\}\\}(/|$)") and (test("(^|/)\\.\\.(/|$)") | not)) | not)]}
    else {listed: false, before_only: false, outside: [], with_unlisted: []} end;
# suites_ok: whether a `uses:` step is .github/actions/setup-suites given
# no input but `jq`, `yq`, `rust`, `cargo-cache` and `koto`. That local
# action installs jq from the runner image or apt and yq at the version its
# action.yml pins, which the check holds to the map`s yq pin. The other three
# are allowed for a unit that declares them in its suites_inputs, and rust
# only with the map`s rustc pin at the channel of rust-toolchain.toml (the
# findings hold both). With any other input (`shirabe`, `tsuku`) it installs
# what no pin stands for, and it is a local action like any other.
def suites_ok:
  (.uses? | type) == "string" and (.uses | uses_name) == "./.github/actions/setup-suites"
  and ((.with? // {}) | type) == "object"
  and ((((.with? // {}) | keys) - ["jq", "yq", "rust", "cargo-cache", "koto"]) | length) == 0;
# local_action: whether a step calls an action kept in the repository.
def local_action: (.uses? | type) == "string" and (.uses | startswith("./"));
def platforms:
  ((.["runs-on"] // null) | tojson) as $r
  | ([$r | match("matrix\\.([A-Za-z0-9_-]+)"; "g") | .captures[0].string] | unique) as $keys
  | (.strategy.matrix? // null) as $m
  | ($r + " "
     + (if ($m | type) == "object" then
          [$keys[] as $k
           | ($m[$k]? // null),
             (($m.include? // null) | if type == "array" then map(if type == "object" then (.[$k]? // null) else . end) else . end)]
          | tojson
        elif $m == null then ""
        else ($m | tojson) end)) as $text
  | [(if ($text | says_linux) then "linux" else empty end),
     (if ($text | says_macos) then "macos" else empty end)];

def shaped($wf):
  need((.doc | type) == "object"; "\($wf): the workflow is not a mapping")
  | need((.doc.jobs | type) == "object"; "\($wf): jobs is not a mapping")
  | need(.doc.jobs | all(type == "object"); "\($wf): a job is not a mapping")
  | need(.doc.jobs | all((has("steps") | not) or ((.steps | type) == "array" and (.steps | all(type == "object"))));
         "\($wf): a job has steps that are not a list of mappings")
  | need(.doc.jobs | all(has("steps") or has("uses"));
         "\($wf): a job has neither steps nor uses");

($map[0]) as $cov
| ($scripts[0]) as $found
# The suite lists the first pass named, as the runner reads them: {files:
# {<path>: {ok, entries, error}}, protected: [...], ...}; {} in the first pass.
| ($lists[0] // {}) as $lists
# The units a step can run by its own command: every unit but those of a
# list entry, which only a step that runs their list runs.
| [$cov.units[] | select(.list == null)] as $plain
| try (
    [$wfs[] | select((.doc | type) != "object" or (.doc | pr_trigger))
     | .workflow as $wf
     | shaped($wf)
     | .doc as $doc
     | ($doc | pr_section) as $pr
     | (($doc.defaults.run? // null) | if type == "object" then has_workdir else false end) as $wf_workdir
     | $doc.jobs | to_entries[]
     | .key as $id | .value as $job
     | (($job.defaults.run? // null) | if type == "object" then has_workdir else false end) as $job_workdir
     | ($doc | run_shell) as $wf_shell
     | ($job | run_shell) as $job_shell
     | [($job.steps // []) | to_entries[] | select(.value | has("run"))
        | .key as $i | .value as $step
        | ($step.shell? // null | if . == null then null else env_text end) as $step_shell
        | ($step | step_cmd) as $c
        | ($c | list_cmd) as $lc
        | (if $lc != null then $c + {kind: "list"}
           elif $c.kind == "command" and $found != null
              and (($c.first | script_shaped | not) or (($found | index($c.argv[0])) == null))
           then {kind: "inline", text: $c.text, why: "its first word, \($c.first), is not a repository script"}
           else $c end) as $c
        | {n: ($i + 1), name: ($step.name // null | if . == null then null else tostring end),
           if: ($step.if // null | cond), kind: $c.kind, text: $c.text,
           argv: ($c.argv // null), first: ($c.first // null), why: ($c.why // null),
           workdir: ($step | has_workdir), list: $lc,
           # The step as written, for a list_setup entry to be compared with:
           # its run text unsquashed and its own env.
           raw: ($step.run | if type == "string" then . else tojson end | trimmed),
           own_env: (($step.env? // {}) | if type == "object" then map_values(env_text) else {"(the whole env)": tojson} end),
           env: ((($doc.env? // null) | env_of("workflow env"))
                 + (($job.env? // null) | env_of("job env"))
                 + (($step.env? // null) | env_of("step env")) | env_merged),
           # The shell a step runs under is its own, else the default of its
           # job, else the default of its workflow.
           shell: ($step_shell // $job_shell // $wf_shell),
           shell_from: (if $step_shell != null then "the step"
                        elif $job_shell != null then "the defaults.run.shell of the job"
                        elif $wf_shell != null then "the defaults.run.shell of the workflow"
                        else null end)}
        | . as $s
        | (if .kind == "command" then
             . + {unit: (first($plain[] | select((.run | norm) == $s.argv) | .id) // null),
                  setup: any($cov.units[].setup[]; norm == $s.argv)}
           else . + {unit: null, setup: false} end)
        # A step that is no unit and no setup command, and whose text names
        # the script of a unit, is still the step of that unit, command or
        # inline. The step that runs a list is the list`s.
        | . + {near: (if .unit == null and (.setup | not) and .kind != "list" then ($s.text | names_unit($plain)) else null end)}] as $steps
     # The list-entry units this job runs: each unit that names an entry of a
     # list one of its steps runs, with that step and the entry as the
     # runner read it.
     | [$steps[] | select(.kind == "list" and (.list.report | not)) | . as $st
        | (($lists.files // {})[$st.list.file] // {ok: false}) as $l
        | select($l.ok)
        | $l.entries[] as $e
        | $cov.units[] | select(.list != null and .list.file == $st.list.file and .list.entry == $e.name)
        | {unit: .id, n: $st.n, file: $st.list.file, entry: $e}] as $list_units
     | ([$steps[] | select(.kind == "command") | .argv]) as $cmds
     | (first($cov.hosted_only[]
              | select(if (.match | has("run")) then (.match.run | norm) as $r | any($cmds[]; . == $r)
                       elif (.match | has("uses")) then
                         (($job.uses // null) | type) == "string" and (($job.uses | uses_name) == (.match.uses | uses_name))
                       else .match.workflow == $wf and .match.job == $id end)
              | {n, reason}) // null) as $hosted
     | {workflow: $wf, job: $id, name: ($job.name // null | if . == null then null else tostring end),
        uses: ($job.uses // null | if . == null then null else tostring end),
        if: ($job.if // null | cond), platforms: ($job | platforms),
        pr_started: ($doc | pr_started),
        filter: (if ($pr.paths | type) == "array" then $pr.paths else null end),
        paths_ignore: ($pr | has("paths-ignore")),
        workdir: ($wf_workdir or $job_workdir), hosted_only: $hosted, steps: $steps,
        list_units: $list_units,
        runners: ($job | runners),
        container: ($job | job_container), services: ($job | job_services),
        setup_actions: [($job.steps // []) | to_entries[]
                        | .key as $i | (.value | setup_action) | select(. != null) | . + {n: ($i + 1)}],
        local_actions: [($job.steps // []) | to_entries[]
                        | select((.value | local_action) and (.value | suites_ok | not)) | {n: (.key + 1), uses: .value.uses}],
        suites_actions: [($job.steps // []) | to_entries[]
                         | select(.value | suites_ok)
                         | {n: (.key + 1), uses: .value.uses,
                            yq: (((.value.with.yq? // false) | tostring) == "true"),
                            # The inputs besides jq and yq it is given; one
                            # written `false` installs nothing.
                            extra: [(.value.with? // {}) | to_entries[]
                                    | select(.key != "jq" and .key != "yq" and ((.value | tostring) != "false"))
                                    | .key]}],
        uses_steps: [($job.steps // []) | to_entries[]
                     | select((.value.uses? | type) == "string")
                     | {n: (.key + 1), uses: .value.uses} + (.value | uses_listing)]}]
    | if $found == null then
        {candidates: ([.[].steps[] | select(.kind == "command" and (.first | script_shaped)) | .argv[0]] | unique),
         lists: ([(.[].steps[] | select(.list != null) | .list.file), ($cov.units[] | .list | select(. != null) | .file)] | unique)}
      else {map: $cov, jobs: ., lists: $lists} end
  ) catch {error: (if type == "string" then . else tostring end)}
'

# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
CCOV_TABLE_JQ='
def col: if . == null or . == "" then "-" else (tostring | gsub("[\\t\\r\\n]+"; " ")) end;
($m[0]) as $model
| (["workflow", "job", "platforms", "job_if", "step", "step_if", "command", "matched", "class"] | join("\t")),
  ($model.jobs[]
   | . as $j
   | [$j.workflow, $j.job, ($j.platforms | join(","))] as $head
   | if $j.hosted_only != null then
       $head + [$j.if, null, null, (if $j.uses != null then "uses " + $j.uses else null end),
                "hosted-only:" + $j.hosted_only.reason, null]
     elif ($j.steps | length) == 0 then
       $head + [$j.if, null, null, (if $j.uses != null then "uses " + $j.uses else null end), null, null]
     else
       $j.steps[]
       | . as $s
       | $head + [$j.if, ($s.name // "#\($s.n)"), $s.if, $s.text,
                  (if $s.unit != null then $s.unit elif $s.setup then "setup" elif $s.kind == "list" then "list" else null end),
                  (if $s.unit != null then ($model.map.units[] | select(.id == $s.unit) | .class) else null end)]
     end
   | map(col) | join("\t"))
'

ccov_tools_ok() {
    local out
    command -v jq >/dev/null 2>&1 || { echo "ci-coverage: jq is not on PATH" >&2; return 2; }
    command -v yq >/dev/null 2>&1 || { echo "ci-coverage: yq (mikefarah v4) is not on PATH" >&2; return 2; }
    out=$(yq --version 2>&1) || { echo "ci-coverage: yq --version failed: $out" >&2; return 2; }
    case "$out" in
        *mikefarah*" v4."*|*mikefarah*" 4."*) return 0 ;;
    esac
    echo "ci-coverage: the yq on PATH is not mikefarah yq v4 ($out); another yq reads a workflow differently" >&2
    return 2
}

ccov_map_load() {
    local raw out err name row
    if ! raw=$(verification_map_load "$1" 2>&1); then
        echo "ci-coverage: no usable map: ${raw#verification-lib: }" >&2
        return 2
    fi
    if ! out=$(jq -c "$LCI_UNITS_DEFS_JQ$CCOV_MAP_JQ" <<<"$raw"); then
        echo "ci-coverage: could not read the map's coverage" >&2
        return 2
    fi
    err=$(jq -r '.error // empty' <<<"$out")
    if [ -n "$err" ]; then
        echo "ci-coverage: no usable map: $err" >&2
        return 2
    fi
    # The names a map may not set are the runner's own list. Its check
    # answers 0 for a reserved name, 1 for none and anything else when it
    # could not read the names, which refuses the map too.
    name=$(lci_env_refused "$(jq -c '.env' <<<"$out")")
    case $? in
        0)
            echo "ci-coverage: no usable map: local_ci.env sets $name, which a map may not set" >&2
            return 2 ;;
        1) ;;
        *)
            echo "ci-coverage: no usable map: the names local_ci.env sets could not be read" >&2
            return 2 ;;
    esac
    while IFS= read -r row; do
        [ -n "$row" ] || continue
        name=$(lci_env_refused "$(jq -c '.env' <<<"$row")")
        case $? in
            0)
                echo "ci-coverage: no usable map: the env of unit $(jq -r '.id' <<<"$row") sets $name, which a map may not set" >&2
                return 2 ;;
            1) ;;
            *)
                echo "ci-coverage: no usable map: the names the env of unit $(jq -r '.id' <<<"$row") sets could not be read" >&2
                return 2 ;;
        esac
    done <<EOF
$(jq -c '.units[] | select(.env != {}) | {id, env}' <<<"$out")
EOF
    printf '%s\n' "$out"
}

ccov_workflows_load() {
    local root out wf dir abs rel json line
    root=$(CDPATH='' cd "$1" 2>/dev/null && pwd -P) || { echo "ci-coverage: no such root: $1" >&2; return 2; }
    out=$2
    shift 2
    : > "$out" || { echo "ci-coverage: could not write $out" >&2; return 2; }
    for wf in "$@"; do
        if [ ! -f "$wf" ]; then
            echo "ci-coverage: no such workflow: $wf" >&2
            return 2
        fi
        dir=$(CDPATH='' cd "$(dirname "$wf")" 2>/dev/null && pwd -P) || { echo "ci-coverage: could not enter the directory of $wf" >&2; return 2; }
        abs="$dir/$(basename "$wf")"
        rel=${abs#"$root"/}
        if ! json=$(yq -o=json '.' "$wf" 2>&1); then
            echo "ci-coverage: could not read $rel: $json" >&2
            return 2
        fi
        if ! line=$(printf '%s\n' "$json" | jq -cs --arg w "$rel" \
                'if length == 1 then {workflow: $w, doc: .[0]} else error("not one document") end' 2>/dev/null); then
            echo "ci-coverage: could not read $rel: it is not one YAML document" >&2
            return 2
        fi
        printf '%s\n' "$line" >> "$out" || { echo "ci-coverage: could not write $out" >&2; return 2; }
    done
    return 0
}

# ccov_list_read <root> <list path from the root>: the list as the runner
# reads it, through scripts/lib/suite-run.sh beside this file, as one JSON
# line: {"file", "ok": true, "entries": [{"name", "events": [...], "paths",
# "flags"}...]}, or {"file", "ok": false, "error"} for a list the runner
# would refuse, with the runner's own words. A path that climbs out of the
# root is refused without being read.
ccov_list_read() {
    local root=$1 file=$2 lib out
    case "$file" in
        /*|..|../*|*/..|*/../*)
            jq -cn --arg f "$file" '{file: $f, ok: false, error: "the path is outside the repository"}'
            return 0 ;;
    esac
    lib="$(CDPATH='' cd "$CCOV_LIB_DIR" && pwd)/lib/suite-run.sh" || return 2
    # shellcheck disable=SC2016 # the script is bash -c's, run with its own $1 and $2
    if out=$(CDPATH='' cd "$root" && bash -c '
            . "$1" || exit 3
            SUITE_RUN_LABEL=run-suites
            suite_run_load_list "$2" 2>&1 >/dev/null || exit 2
            i=0
            while [ "$i" -lt "$SR_COUNT" ]; do
                printf "%s\t%s\t%s\t%s\n" "${SR_NAME[$i]}" "${SR_EVENTS[$i]}" "${SR_PATHS[$i]}" "${SR_FLAGS[$i]}"
                i=$((i + 1))
            done' _ "$lib" "$file"); then
        printf '%s' "$out" | jq -Rsc --arg f "$file" '
            {file: $f, ok: true,
             entries: [split("\n")[] | select(length > 0) | split("\t")
                       | {name: .[0], events: (.[1] | split(",")), paths: .[2], flags: .[3]}]}'
    elif [ "$?" -eq 2 ]; then
        jq -cn --arg f "$file" --arg e "$out" '{file: $f, ok: false, error: ($e | sub("\n+$"; "") | gsub("\n"; "; "))}'
    else
        echo "ci-coverage: could not read the suite list $file with $lib" >&2
        return 2
    fi
}

# ccov_same_skipping <root>: the suite runner in <root> skips entries by the
# rule of the runner beside this file. The two texts between the path skipping
# marks of scripts/lib/suite-run.sh are compared, and nothing in <root> is run.
# A file that is missing or has no marks is not the same.
ccov_same_skipping() {
    local ours theirs marks='/^# --- path skipping: begin ---$/,/^# --- path skipping: end ---$/p'
    ours=$(sed -n "$marks" "$CCOV_LIB_DIR/lib/suite-run.sh" 2>/dev/null)
    theirs=$(sed -n "$marks" "$1/scripts/lib/suite-run.sh" 2>/dev/null)
    [ -n "$ours" ] && [ "$ours" = "$theirs" ]
}

# ccov_lists <root> <first pass file> <out file>: the lists the first pass
# named, read as the runner reads them, the paths a change to which makes the
# runner skip no entry, and whether <root>'s runner skips by the same rule
# (same_skipping), written to <out file> as one JSON object.
ccov_lists() {
    local root=$1 first=$2 out=$3 file lib protected dirs same=false rows rest suites yqv yqsha suites_err toolchain channel channel_err
    lib="$(CDPATH='' cd "$CCOV_LIB_DIR" && pwd)/lib/suite-run.sh" || return 2
    # shellcheck disable=SC2016 # the script is bash -c's, run with its own $1
    protected=$(bash -c '. "$1" || exit 3; printf "%s\n" $SUITE_RUN_PROTECTED' _ "$lib") || {
        echo "ci-coverage: could not read the runner's protected paths from $lib" >&2
        return 2
    }
    # shellcheck disable=SC2016 # as above
    dirs=$(bash -c '. "$1" || exit 3; printf "%s\n" $SUITE_RUN_PROTECTED_DIRS' _ "$lib") || {
        echo "ci-coverage: could not read the runner's protected directories from $lib" >&2
        return 2
    }
    ccov_same_skipping "$root" && same=true
    # The paths are split in this shell and not read from a here-document:
    # before 5.1 bash writes one to a temporary file and skips the loop when
    # the file can't be made, which would read no list at all.
    rest=$(jq -r '.lists[]?' "$first") || {
        echo "ci-coverage: could not read the suite lists the workflows name" >&2
        return 2
    }
    rest="$rest"$'\n'
    rows=""
    while [ -n "$rest" ]; do
        file=${rest%%$'\n'*}
        rest=${rest#*$'\n'}
        [ -n "$file" ] || continue
        rows="$rows$(ccov_list_read "$root" "$file")"$'\n' || return 2
    done
    # The yq version .github/actions/setup-suites installs, from its
    # YQ_VERSION line in the tree under check, without a leading v.
    suites="$root/.github/actions/setup-suites/action.yml"
    yqv=""
    yqsha=""
    suites_err=""
    if [ -f "$suites" ] && [ -r "$suites" ]; then
        yqv=$(sed -n 's/^[[:space:]]*YQ_VERSION:[[:space:]]*//p' "$suites" | sed -n '1p')
        yqv=${yqv%%[[:space:]#]*}
        yqv=${yqv#[\"\']}
        yqv=${yqv%[\"\']}
        yqv=${yqv#v}
        [ -n "$yqv" ] || suites_err="it has no YQ_VERSION line"
        # The checksum the action verifies its download with, from its
        # YQ_SHA256 line, held to the map's linux-x86_64 download of yq.
        yqsha=$(sed -n 's/^[[:space:]]*YQ_SHA256:[[:space:]]*//p' "$suites" | sed -n '1p')
        yqsha=${yqsha%%[[:space:]#]*}
        yqsha=${yqsha#[\"\']}
        yqsha=${yqsha%[\"\']}
    else
        suites_err="the file is not there or can't be read"
    fi
    # The channel rust-toolchain.toml names, which rustup switches to in the
    # tree whatever toolchain the suites setup action installed: its first
    # `channel =` line, the quotes and a trailing comment dropped.
    toolchain="$root/rust-toolchain.toml"
    channel=""
    channel_err=""
    if [ -f "$toolchain" ] && [ -r "$toolchain" ]; then
        channel=$(sed -n 's/^[[:space:]]*channel[[:space:]]*=[[:space:]]*//p' "$toolchain" | sed -n '1p')
        channel=${channel%%#*}
        channel=${channel%"${channel##*[![:space:]]}"}
        channel=${channel#[\"\']}
        channel=${channel%[\"\']}
        [ -n "$channel" ] || channel_err="rust-toolchain.toml has no channel line"
    else
        channel_err="the tree has no rust-toolchain.toml"
    fi
    printf '%s' "$rows" | jq -sc --arg p "$protected" --arg d "$dirs" --argjson same "$same" --arg v "$yqv" --arg sha "$yqsha" --arg e "$suites_err" \
        --arg c "$channel" --arg ce "$channel_err" \
        '{files: (map({(.file): .}) | add // {}), protected: ($p | split("\n") | map(select(length > 0))),
          protected_dirs: ($d | split("\n") | map(select(length > 0))), same_skipping: $same,
          setup_suites: (if $e == "" then {ok: true, version: $v, sha256: (if $sha == "" then null else $sha end)} else {ok: false, error: $e} end),
          rust_toolchain: (if $ce == "" then {ok: true, channel: $c} else {ok: false, error: $ce} end)}' > "$out" || {
        echo "ci-coverage: could not write the suite lists" >&2
        return 2
    }
}

# ccov_model_pass <map json file> <workflows file> <scripts file> <lists
# file>: one run of the join; prints its answer or returns 2 with the reason.
ccov_model_pass() {
    local out err
    if ! out=$(jq -cn --slurpfile map "$1" --slurpfile wfs "$2" --slurpfile scripts "$3" --slurpfile lists "$4" "$CCOV_MODEL_JQ"); then
        echo "ci-coverage: could not read the workflows" >&2
        return 2
    fi
    err=$(jq -r '.error // empty' <<<"$out")
    if [ -n "$err" ]; then
        echo "ci-coverage: could not read the workflows: $err" >&2
        return 2
    fi
    printf '%s\n' "$out"
}

ccov_model() {
    local root map=$2 wfs=$3 tmp first found word rc=0
    root=$(CDPATH='' cd "$1" 2>/dev/null && pwd -P) || { echo "ci-coverage: no such root: $1" >&2; return 2; }
    tmp=$(mktemp "${TMPDIR:-/tmp}/ci-coverage-scripts.XXXXXX") || { echo "ci-coverage: mktemp failed" >&2; return 2; }
    # jq can't look at the file system, so the join runs twice: once to list
    # the first words that could be scripts and the suite lists steps and
    # units name, and again knowing which are scripts and what each list
    # holds.
    echo null > "$tmp"
    if ! echo null > "$tmp.lists" || ! first=$(ccov_model_pass "$map" "$wfs" "$tmp" "$tmp.lists"); then
        rm -f "$tmp" "$tmp.lists"
        return 2
    fi
    if ! printf '%s\n' "$first" > "$tmp.first" || ! ccov_lists "$root" "$tmp.first" "$tmp.lists"; then
        rm -f "$tmp" "$tmp.lists" "$tmp.first"
        return 2
    fi
    found=""
    while IFS= read -r word; do
        [ -n "$word" ] || continue
        [ -f "$root/$word" ] && found="$found$word"$'\n'
    done <<EOF
$(jq -r '.candidates[]' <<<"$first")
EOF
    printf '%s' "$found" | jq -Rsc 'split("\n") | map(select(length > 0))' > "$tmp" || rc=2
    if [ "$rc" -eq 0 ]; then
        ccov_model_pass "$map" "$wfs" "$tmp" "$tmp.lists" || rc=2
    fi
    rm -f "$tmp" "$tmp.lists" "$tmp.first"
    return "$rc"
}

ccov_table() {
    jq -rn --slurpfile m "$1" "$CCOV_TABLE_JQ" || { echo "ci-coverage: could not print the table" >&2; return 2; }
}

ccov_read() {
    local root=$1 map=$2 dir rc=0
    shift 2
    ccov_tools_ok || return 2
    dir=$(mktemp -d "${TMPDIR:-/tmp}/ci-coverage.XXXXXX") || { echo "ci-coverage: mktemp failed" >&2; return 2; }
    ccov_map_load "$map" > "$dir/map.json" \
        && ccov_workflows_load "$root" "$dir/wfs.jsonl" "$@" \
        && ccov_model "$root" "$dir/map.json" "$dir/wfs.jsonl" > "$dir/model.json" \
        && ccov_table "$dir/model.json" \
        || rc=2
    rm -rf "$dir"
    return "$rc"
}
