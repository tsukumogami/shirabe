# shellcheck shell=bash
# units.sh -- the field rules of the verification map's `coverage`, `tools`
# and `local_ci` sections, as one jq program text.
#
# Sourced, never run. Sourcing it defines one variable and does nothing else.
# scripts/local-ci.sh, which runs the units, and scripts/ci-coverage-lib.sh,
# which compares them with the hosted workflows, both put their own program
# after this text, so the two can't come to accept different maps.
#
#   LCI_UNITS_DEFS_JQ
#       jq definitions, each failing with `error(<message>)` on the first
#       field that breaks a rule. <side> is the words a message starts with,
#       naming which map is being read:
#
#       side_units(<side>)    input a whole map, or null. Output its units,
#                             an array of {id, run, class, paths, setup, tools,
#                             env, container, reason, tree_only, sliced_by} and,
#                             where declared, timeout_secs, max_procs and
#                             every other key the unit holds, as written: a
#                             key the runner does not know is kept so that
#                             unit_changes compares it. A unit may not set
#                             changed, tested_paths or tool_pins, which the
#                             runner adds.
#                             An absent class is "linux-bound", absent paths
#                             null, an absent reason "", an absent tree_only
#                             true, an absent setup []. `setup` is the
#                             commands run before the unit in its clone, each
#                             an argument array whose program is a script of
#                             the tree. [] for null or a map with no `coverage`.
#                             A `paths` glob holding ?, [, ] or ! is refused:
#                             the runner's matcher reads those characters as
#                             themselves and a hosted path filter does not.
#       effective(<env>; <tools>)
#                             input a unit. Output the unit as it runs under
#                             one map: `env` is that map's local_ci.env
#                             (<env>) with the unit's own entries over it,
#                             and `tool_pins` is the {version, probe} (and
#                             sha256 where declared) of each tool it names,
#                             from <tools>. A tool's `provision` is left
#                             out: it is how the local run obtains the pin,
#                             the hosted run never reads it, and the probe
#                             holds the provisioned copy to the pin.
#       unit_changes(<other>) input one side's unit, <other> the other
#                             side's unit of the same id. Output an array of
#                             {field, default_branch, tested_commit}, one
#                             for each key either unit holds whose value
#                             differs, a key one side lacks read as null.
#                             Every key is compared but `reason`, which
#                             changes nothing a unit runs, so the reserved
#                             fields (tree_only, sliced_by) count and a
#                             field added later is compared without being
#                             named here. [] when the two agree.
#       side_tools(<side>)    input a whole map, or null. Output its pins,
#                             an object of name to {version, probe} and,
#                             where declared, sha256 and provision. A probe
#                             whose program is a path inside the tree
#                             (written with a slash and not from the root)
#                             is refused. `provision` (provision_ok) is an
#                             object of routes: per platform key
#                             (linux-x86_64, darwin-arm64, darwin-x86_64) a
#                             download {url, sha256, bin?}, the URL https
#                             (file:// too when LOCAL_CI_PROVISION_FILE_URLS
#                             is 1, for tests), the sha256 64 hex digits and
#                             bin a relative path inside the archive; or
#                             rustup, {"toolchain": <the pinned version>}.
#                             A tool with a download names its probe's
#                             program alone, and its version is fit to name
#                             a directory.
#       tools_pinned(<units>; <tools>)
#                             passes its input through when every tool a
#                             unit names is pinned.
#       local_ci_ok(<side>)   input a `local_ci` section; passes it through
#                             when `env` and `min_free_gb` are well formed.
#       list_ref              input a unit's `run`. Output {file, entry} when
#                             it is one entry of a suite list,
#                             `scripts/run-suites.sh --list <file> --only
#                             <entry>` (a leading `./` on the script or the
#                             file set aside), else null. The form behind
#                             `bash` is not one. The drift check reads the
#                             unit as run by the job that runs <file>, and
#                             scripts/local-ci.sh runs the units of one list
#                             in one tree, as that job does. /work-on matches
#                             the form for itself: unit_entries in
#                             skills/work-on/scripts/run-verification.sh and
#                             vc_compare in verification-changed.sh beside it
#                             have to follow a change to it.
#       need(<cond>; <msg>), is_int, env_shape, plain
#                             the helpers the four are written with. `plain`
#                             is a string with no control character, NUL
#                             included: the rule for an `env` value, an
#                             element of a unit's `run` and an element of a
#                             tool's `probe`, each of which becomes an
#                             argument or a variable of a started program.
#
# The names a map's `env` may not set are not here: they are
# local-ci/env.sh's, checked by lci_env_refused.

# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
LCI_UNITS_DEFS_JQ='
def is_int: type == "number" and . == floor;
def need(cond; msg): if cond then . else error(msg) end;
def plain: type == "string" and (test("[[:cntrl:]]") | not);
def list_ref:
  (if length > 0 then [(.[0] | ltrimstr("./"))] + .[1:] else . end) as $r
  | if ($r | length) == 5 and $r[0] == "scripts/run-suites.sh" and $r[1] == "--list" and $r[3] == "--only"
    then {file: ($r[2] | ltrimstr("./")), entry: $r[4]} else null end;
def env_shape:
  type == "object"
  and (to_entries | all((.key | test("^[A-Za-z_][A-Za-z0-9_]*$"))
                        and (.value | plain)));
def unit_ok($side; $n):
  need(type == "object"; "\($side): coverage entry \($n) is not an object")
  | need((.id | type) == "string" and (.id | test("^[A-Za-z0-9][A-Za-z0-9._-]*$"));
         "\($side): coverage entry \($n): id is not a name of letters, digits, dots, underscores and dashes")
  | .id as $id
  | need((.run | type) == "array" and (.run | length) > 0 and (.run | all(type == "string")) and (.run[0] != "");
         "\($side): unit \($id): run is not a non-empty array of strings")
  | need(.run | all(plain);
         "\($side): unit \($id): run holds a control character; each element is one line of text")
  | need((has("class") | not) or .class == "neutral" or .class == "per-platform" or .class == "linux-bound";
         "\($side): unit \($id): class is not neutral, per-platform or linux-bound")
  # Setup: what the hosted job runs before the unit, each entry one call of a
  # script of the tree, written as a path under the root: with a slash, not
  # from the file system root, and never climbing out with `..`.
  | need((has("setup") | not)
         or ((.setup | type) == "array"
             and (.setup | all(type == "array" and length > 0 and all(plain)
                               and (.[0] | (test("/") and (startswith("/") | not) and (test("(^|/)\\.\\.(/|$)") | not))))));
         "\($side): unit \($id): setup is not an array of argument arrays, each a script of the repository written as a path under its root with its arguments")
  | need((has("paths") | not) or ((.paths | type) == "array" and (.paths | length) > 0 and (.paths | all(type == "string")));
         "\($side): unit \($id): paths is not a non-empty array of globs")
  | need((has("paths") | not) or (.paths | all(test("[?!\\[\\]]") | not));
         "\($side): unit \($id): paths holds \(first(.paths[] | select(test("[?!\\[\\]]"))) | tojson), and the runner reads ?, [, ] and ! as themselves where a hosted path filter reads a wildcard, a set or an exclusion, so the unit could go unselected here while its hosted job runs; write the glob with * and ** only")
  | need((has("timeout_secs") | not) or ((.timeout_secs | is_int) and .timeout_secs >= 1 and .timeout_secs <= 3600);
         "\($side): unit \($id): timeout_secs is not an integer from 1 to 3600")
  | need((has("max_procs") | not) or ((.max_procs | is_int) and .max_procs >= 1);
         "\($side): unit \($id): max_procs is not a positive integer")
  | need((has("reason") | not) or (.reason | type) == "string";
         "\($side): unit \($id): reason is not a string")
  | need((has("tools") | not) or ((.tools | type) == "array" and (.tools | all(type == "string")));
         "\($side): unit \($id): tools is not an array of tool names")
  | need((has("env") | not) or (.env | env_shape);
         "\($side): unit \($id): env is not an object of variable names to one-line strings")
  | need((has("container") | not)
         or ((.container | type) == "string" and (.container | test("^[a-z0-9][a-z0-9._/:-]*@sha256:[0-9a-f]{64}$")));
         "\($side): unit \($id): container is not an image named by digest (<name>@sha256:<64 hex digits>)")
  | need((has("container") and ((.tools // []) | length) > 0) | not;
         "\($side): unit \($id): declares both container and tools; a container unit is pinned by its image digest")
  | need((has("tree_only") | not) or (.tree_only | type) == "boolean";
         "\($side): unit \($id): tree_only is not true or false")
  | need((has("sliced_by") | not) or (.sliced_by | type) == "string";
         "\($side): unit \($id): sliced_by is not a variable name")
  # The three names the runner adds to a unit of its own; a map that set one
  # would have it replaced, and so never compared.
  | need((has("changed") or has("tested_paths") or has("tool_pins")) | not;
         "\($side): unit \($id): sets changed, tested_paths or tool_pins, names the runner keeps for what it works out about a unit")
  # Every key the unit holds is kept. The ones read above are given their
  # defaults; one this runner does not know (a key of a later schema, or a
  # misspelt one) goes through as written, so unit_changes compares it and a
  # commit that adds, edits or removes it has changed the unit.
  | . + {id, run, class: (.class // "linux-bound"), paths: (.paths // null),
     setup: (.setup // []),
     tools: (.tools // []), env: (.env // {}), container: (.container // null),
     reason: (.reason // ""), tree_only: (if has("tree_only") then .tree_only else true end),
     sliced_by: (.sliced_by // null)};
def side_units($side):
  if . == null or (has("coverage") | not) then []
  else need((.coverage | type) == "array"; "\($side): coverage is not an array")
    | (.coverage | to_entries | map(.key as $n | .value | unit_ok($side; $n))) as $u
    | need(($u | map(.id) | unique | length) == ($u | length); "\($side): coverage declares one id twice")
    | $u
  end;
# effective($env; $tools): input a unit as side_units gives it. Output the
# unit as it would run under one map: its `env` is that map`s local_ci.env
# ($env) with the unit`s own entries laid over it, and `tool_pins` holds the
# pin and probe ($tools, as side_tools gives them) of each tool it names, null
# for a tool the map does not pin.
def effective($env; $tools):
  . as $u
  | .env = ($env + $u.env)
  | .tool_pins = (reduce $u.tools[] as $t ({}; .[$t] = ($tools[$t] // null | if . == null then null else del(.provision) end)));
# unit_changes($other): input the unit of one side, $other the unit of the
# same id on the other side. Output every field whose values differ. Every
# key either unit holds is compared but `reason`, which changes nothing a
# unit runs: no list of names is kept here, so a field side_units or
# effective comes to give later is compared without anyone adding it.
def unit_changes($other):
  . as $mine
  | [(reduce ((($mine | keys_unsorted) + ($other | keys_unsorted))[]) as $k
        ([]; if index($k) != null then . else . + [$k] end))[]
     | select(. != "reason") as $f
     | select($mine[$f] != $other[$f])
     | {field: $f, default_branch: $mine[$f], tested_commit: $other[$f]}];
# provision_ok($side; $k): input one tool pin. Passes it through when its
# `provision`, if any, is an object of routes: a download per platform key
# ({url, sha256} and, for an archive, bin) or {"rustup": {"toolchain"}}.
def provision_ok($side; $k):
  if has("provision") | not then .
  else .version as $ver | .probe as $probe
    | need((.provision | type) == "object" and (.provision | length) > 0;
           "\($side): tool \($k): provision is not an object of routes keyed by linux-x86_64, darwin-arm64, darwin-x86_64 or rustup")
    | need(.provision | keys | all(. == "linux-x86_64" or . == "darwin-arm64" or . == "darwin-x86_64" or . == "rustup");
           "\($side): tool \($k): provision has the key \(first(.provision | keys[] | select(. != "linux-x86_64" and . != "darwin-arm64" and . != "darwin-x86_64" and . != "rustup")) | tojson), and a route is keyed by linux-x86_64, darwin-arm64, darwin-x86_64 or rustup")
    | need($ver | test("^[A-Za-z0-9][A-Za-z0-9._+-]*$");
           "\($side): tool \($k): version \($ver | tojson) can not name the directory a provisioned copy is kept in; write it with letters, digits, dots, plus signs, underscores and dashes")
    | reduce (.provision | to_entries[] | select(.key != "rustup")) as $e (.;
        need(($e.value | type) == "object" and (($e.value | keys) - ["url", "sha256", "bin"] | length) == 0;
             "\($side): tool \($k): provision.\($e.key) is not an object of url, sha256 and, for an archive, bin")
        | need(($e.value.url | plain)
               and (($e.value.url | test("^https://[^[:space:]]+$"))
                    or (($ENV.LOCAL_CI_PROVISION_FILE_URLS // "") == "1" and ($e.value.url | test("^file:///[^[:space:]]+$"))));
               "\($side): tool \($k): provision.\($e.key).url is not an https URL")
        | need(($e.value.sha256 | type) == "string" and ($e.value.sha256 | test("^[0-9a-f]{64}$"));
               "\($side): tool \($k): provision.\($e.key).sha256 is not 64 hex digits")
        | need(($e.value | has("bin") | not)
               or (($e.value.bin | type) == "string" and ($e.value.bin | test("^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$"))
                   and ($e.value.bin | split("/") | all(. != "." and . != "..")));
               "\($side): tool \($k): provision.\($e.key).bin is not a relative path inside the archive")
        # The download goes first on the search path, so the probe has to
        # find its program by name there.
        | need($probe[0] | test("/") | not;
               "\($side): tool \($k): provision.\($e.key) puts a directory first on the search path, and the probe names its program as \($probe[0] | tojson), a path no search path changes; name the program alone"))
    | need((.provision | has("rustup") | not)
           or ((.provision.rustup | type) == "object" and (.provision.rustup | keys) == ["toolchain"]
               and .provision.rustup.toolchain == $ver);
           "\($side): tool \($k): provision.rustup is not {\"toolchain\": \($ver | tojson)}, the pinned version")
  end;
def side_tools($side):
  if . == null or (has("tools") | not) then {}
  else need((.tools | type) == "object"; "\($side): tools is not an object")
    | .tools | to_entries
    | map(.key as $k | .value
          | need(($k | test("^[A-Za-z0-9][A-Za-z0-9._-]*$"));
                 "\($side): tools: a name is not letters, digits, dots, underscores and dashes")
          | need(type == "object" and (.version | type) == "string" and .version != "";
                 "\($side): tool \($k): version is not a non-empty string")
          | need((.probe | type) == "array" and (.probe | length) > 0 and (.probe | all(type == "string")) and .probe[0] != "";
                 "\($side): tool \($k): probe is not a non-empty array of strings")
          | need(.probe | all(plain);
                 "\($side): tool \($k): probe holds a control character; each element is one line of text")
          # The program is found on the search path, or named by an absolute
          # path. A path inside the tree would be a script of the tested
          # commit, which could print any version.
          | need((.probe[0] | startswith("/")) or (.probe[0] | test("/") | not);
                 "\($side): tool \($k): probe names its program as \(.probe[0] | tojson), a path inside the tested tree, so a script of the commit would answer for the tool; name a program on the search path, or an absolute path")
          | need((has("sha256") | not) or ((.sha256 | type) == "string" and (.sha256 | test("^[0-9a-f]{64}$")));
                 "\($side): tool \($k): sha256 is not 64 hex digits")
          | provision_ok($side; $k)
          # sha256 is kept beside the pin and the probe, so a commit that
          # adds or edits it changes every unit that names the tool.
          # provision is kept too, for the runner to obtain the pin with;
          # effective leaves it out of what a unit is compared by.
          | {key: $k, value: ({version, probe} + (if has("sha256") then {sha256} else {} end)
                              + (if has("provision") then {provision} else {} end))})
    | from_entries
  end;
# tools_pinned($units; $tools): every tool a unit names is one the tools
# section pins.
def tools_pinned($units; $tools):
  ([$units[] | .id as $i | .tools[] | select(. as $t | $tools | has($t) | not)
    | "unit \($i) names the tool \(.), which the tools section does not pin"] | first // null) as $unpinned
  | need($unpinned == null; $unpinned);
# local_ci_ok($side): the fields of a local_ci section the runner reads.
def local_ci_ok($side):
  need(type == "object"; "\($side): local_ci is not an object")
  | need((has("env") | not) or (.env | env_shape);
         "\($side): local_ci.env is not an object of variable names to one-line strings")
  | need((has("min_free_gb") | not)
         or ((.min_free_gb | is_int) and .min_free_gb >= 0 and .min_free_gb <= 100000);
         "\($side): local_ci.min_free_gb is not a whole number of gigabytes from 0 to 100000")
  # Setup belongs to a unit, which runs it in its own clone. A run-wide list
  # would repeat for every unit or leak from one into the next.
  | need(has("setup") | not;
         "\($side): local_ci.setup is not read: a unit declares its own setup, the commands run in its clone before it");
'
