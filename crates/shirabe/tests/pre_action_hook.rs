//! CLI integration tests for `shirabe pre-action-hook`, the plugin's
//! pre-action entry point: the `--rules` handshake, the off switches (PRD
//! R9), the plugin-root registry, and the yield to a settings-wired `shirabe
//! pr-body-hook` (R12), which depends on `HOME`, `CLAUDE_PROJECT_DIR` and
//! `PATH`. Every run gets a scratch `HOME` and a clean environment, so no
//! real settings file is read. The evaluator's own decisions are unit-tested
//! in `src/pre_action/`.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

use assert_cmd::Command;

/// The rule ids the plugin's script passes, the binary's whole table.
const RULES: &str = "pr-body/conventional-title pr-body/one-separator pr-body/no-ai-trailer \
    pr-body/no-heading-in-part1 pr-body/conformance commit/no-ai-trailer";

/// niwa's wiring line.
const NIWA: &str =
    "command -v shirabe >/dev/null 2>&1 || exit 0; shirabe pr-body-hook 2>/dev/null || exit 0";

const BAD_BODY: &str = "gh pr create --title 'feat: x' --body 'Adds x.'";
const FILL: &str = "gh pr create --fill";
const WRAPPED_PUSH: &str = "sudo git push";

/// The repository, a plugin root with the registry and the files it names.
fn plugin_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

/// A scratch host: `home`, `project`, a `bin` holding an executable
/// `shirabe` stub, and `home/.shirabe/bin` holding another.
struct Host {
    root: PathBuf,
}

impl Host {
    fn new() -> Self {
        static N: AtomicUsize = AtomicUsize::new(0);
        let root = std::env::temp_dir().join(format!(
            "shirabe-pre-action-hook-{}-{}",
            std::process::id(),
            N.fetch_add(1, Ordering::SeqCst)
        ));
        let _ = std::fs::remove_dir_all(&root);
        for d in [
            "home/.claude",
            "project/.claude",
            "bin",
            "home/.shirabe/bin",
        ] {
            std::fs::create_dir_all(root.join(d)).unwrap();
        }
        for bin in ["bin/shirabe", "home/.shirabe/bin/shirabe"] {
            let p = root.join(bin);
            std::fs::write(&p, "#!/bin/sh\nexit 0\n").unwrap();
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        Host { root }
    }

    fn dir(&self, rel: &str) -> String {
        self.root.join(rel).to_str().unwrap().to_string()
    }

    fn write(&self, rel: &str, contents: &str) {
        std::fs::write(self.root.join(rel), contents).unwrap();
    }

    /// The environment of a host whose `shirabe` is on `PATH`, with the
    /// project directory set.
    fn env(&self) -> Vec<(String, String)> {
        vec![
            ("HOME".into(), self.dir("home")),
            ("CLAUDE_PROJECT_DIR".into(), self.dir("project")),
            ("PATH".into(), format!("/nonexistent:{}", self.dir("bin"))),
        ]
    }
}

impl Drop for Host {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.root);
    }
}

fn settings(matcher: &str, command: &str) -> String {
    serde_json::json!({ "hooks": { "PreToolUse": [{
        "matcher": matcher,
        "hooks": [{ "type": "command", "command": command, "timeout": 30 }]
    }]}})
    .to_string()
}

/// A PreToolUse input for `command`, run in `cwd`.
fn hook(command: &str, cwd: &str) -> String {
    serde_json::json!({
        "tool_name": "Bash",
        "cwd": cwd,
        "tool_input": { "command": command },
    })
    .to_string()
}

struct Out {
    code: i32,
    stdout: String,
}

/// Run `shirabe <args>` on `input` with only `env` in the environment (a
/// scratch `HOME` unless `env` sets one), in `cwd`.
fn run_in(args: &[&str], input: &str, env: &[(String, String)], cwd: &Path) -> Out {
    let home = Host::new();
    let mut cmd = Command::cargo_bin("shirabe").unwrap();
    cmd.env_clear()
        .env("PATH", "/usr/bin:/bin")
        .env("HOME", home.dir("home"))
        .current_dir(cwd);
    for (k, v) in env {
        cmd.env(k, v);
    }
    let out = cmd.args(args).write_stdin(input).output().unwrap();
    let stdout = String::from_utf8(out.stdout).unwrap();
    if !stdout.is_empty() {
        assert_eq!(stdout.lines().count(), 1, "{stdout}");
        assert!(stdout.starts_with(
            "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"deny\","
        ));
    }
    Out {
        code: out.status.code().unwrap_or(-1),
        stdout,
    }
}

/// The plugin's entry point on `command`; asserts exit 0 and returns the
/// deny reason, empty for no decision.
fn plugin(command: &str, env: &[(String, String)]) -> String {
    let root = plugin_root();
    let out = run_in(
        &[
            "pre-action-hook",
            "--plugin-root",
            root.to_str().unwrap(),
            "--rules",
            RULES,
        ],
        &hook(command, "/"),
        env,
        Path::new("/"),
    );
    assert_eq!(out.code, 0, "{command}");
    reason(&out.stdout)
}

fn legacy(command: &str, env: &[(String, String)]) -> String {
    let out = run_in(&["pr-body-hook"], &hook(command, "/"), env, Path::new("/"));
    assert_eq!(out.code, 0);
    reason(&out.stdout)
}

fn reason(stdout: &str) -> String {
    if stdout.is_empty() {
        return String::new();
    }
    let v: serde_json::Value = serde_json::from_str(stdout).unwrap();
    v["hookSpecificOutput"]["permissionDecisionReason"]
        .as_str()
        .unwrap()
        .to_string()
}

fn with(env: &[(&str, &str)]) -> Vec<(String, String)> {
    env.iter()
        .map(|(k, v)| (k.to_string(), v.to_string()))
        .collect()
}

#[test]
fn rules_naming_a_rule_the_binary_doesnt_check_exit_3() {
    let root = plugin_root();
    for rules in [
        format!("{RULES} commit/new-rule"),
        "pr-body/one-separator x".to_string(),
    ] {
        let out = run_in(
            &[
                "pre-action-hook",
                "--plugin-root",
                root.to_str().unwrap(),
                "--rules",
                &rules,
            ],
            &hook("ls", "/"),
            &[],
            Path::new("/"),
        );
        assert_eq!(out.code, 3, "{rules}");
        assert_eq!(out.stdout, "");
    }
}

#[test]
fn rules_equal_to_the_table_run_the_evaluator_on_the_plugin_registry() {
    let r = plugin(BAD_BODY, &[]);
    assert!(r.contains("\n\npr-body/one-separator: "), "{r}");
    let canon = std::fs::canonicalize(plugin_root()).unwrap();
    assert!(
        r.contains(&format!(
            "\n  full text: {}/references/pr-body-conformance.md lines ",
            canon.display()
        )),
        "{r}"
    );
    let r = plugin(WRAPPED_PUSH, &[]);
    assert!(r.contains("commit/no-ai-trailer"), "{r}");
    assert_eq!(plugin("ls", &[]), "");
}

#[test]
fn the_off_switch_is_exactly_off() {
    let off = with(&[("SHIRABE_PRE_ACTION_HOOK", "off")]);
    for cmd in [BAD_BODY, FILL, WRAPPED_PUSH, "gh pr create --title 'oops"] {
        assert_eq!(plugin(cmd, &off), "", "{cmd}");
    }
    for v in ["on", "OFF", "off ", "0", ""] {
        let env = with(&[("SHIRABE_PRE_ACTION_HOOK", v)]);
        assert_ne!(plugin(BAD_BODY, &env), "", "{v:?} leaves the hook on");
        assert_ne!(plugin(WRAPPED_PUSH, &env), "", "{v:?}");
    }
}

#[test]
fn pr_body_hook_disable_leaves_the_push_check_on() {
    for v in ["1", "yes"] {
        let env = with(&[("PR_BODY_HOOK_DISABLE", v)]);
        assert_eq!(plugin(BAD_BODY, &env), "", "{v}");
        assert_eq!(plugin(FILL, &env), "", "{v}");
        assert!(plugin(WRAPPED_PUSH, &env).contains("commit/no-ai-trailer"));
    }
    for v in ["", "0", "false"] {
        let env = with(&[("PR_BODY_HOOK_DISABLE", v)]);
        assert_ne!(plugin(BAD_BODY, &env), "", "{v:?} leaves the rules on");
    }
}

#[test]
fn niwas_wiring_in_each_settings_file_yields_the_pull_request() {
    for rel in [
        "home/.claude/settings.json",
        "project/.claude/settings.json",
        "project/.claude/settings.local.json",
    ] {
        let h = Host::new();
        let env = h.env();
        assert_ne!(plugin(BAD_BODY, &env), "", "unwired");
        assert_ne!(plugin(FILL, &env), "", "unwired");
        h.write(rel, &settings("Bash", NIWA));
        assert_eq!(plugin(BAD_BODY, &env), "", "{rel}");
        assert_eq!(plugin(FILL, &env), "", "{rel}");
        let r = plugin(WRAPPED_PUSH, &env);
        assert!(r.contains("commit/no-ai-trailer"), "{rel}: {r}");
    }
}

#[test]
fn the_not_wired_cases_still_deny_the_bad_body() {
    let cases: Vec<(&str, Box<dyn Fn(&Host)>)> = vec![
        (
            "unparsable",
            Box::new(|h| h.write("home/.claude/settings.json", "{ not json")),
        ),
        (
            "echo",
            Box::new(|h| {
                h.write(
                    "home/.claude/settings.json",
                    &settings("Bash", "echo shirabe pr-body-hook"),
                )
            }),
        ),
        (
            "matcher Edit",
            Box::new(|h| h.write("home/.claude/settings.json", &settings("Edit", NIWA))),
        ),
        (
            "disableAllHooks",
            Box::new(|h| {
                let mut v: serde_json::Value =
                    serde_json::from_str(&settings("Bash", NIWA)).unwrap();
                v["disableAllHooks"] = true.into();
                h.write("home/.claude/settings.json", &v.to_string())
            }),
        ),
    ];
    for (name, setup) in cases {
        let h = Host::new();
        setup(&h);
        assert!(
            plugin(BAD_BODY, &h.env()).contains("pr-body/one-separator"),
            "{name}"
        );
    }
}

#[test]
fn wiring_under_cwd_without_a_project_dir_is_not_read() {
    let h = Host::new();
    h.write("project/.claude/settings.json", &settings("Bash", NIWA));
    let env: Vec<(String, String)> = h
        .env()
        .into_iter()
        .filter(|(k, _)| k != "CLAUDE_PROJECT_DIR")
        .collect();
    let root = plugin_root();
    let project = h.root.join("project");
    let out = run_in(
        &[
            "pre-action-hook",
            "--plugin-root",
            root.to_str().unwrap(),
            "--rules",
            RULES,
        ],
        &hook(BAD_BODY, project.to_str().unwrap()),
        &env,
        &project,
    );
    assert_eq!(out.code, 0);
    assert!(reason(&out.stdout).contains("pr-body/one-separator"));
}

#[test]
fn wiring_with_shirabe_only_at_dot_shirabe_bin_is_not_wiring() {
    let h = Host::new();
    h.write("home/.claude/settings.json", &settings("Bash", NIWA));
    let mut env = h.env();
    assert_eq!(plugin(BAD_BODY, &env), "", "on PATH: wired");
    env.retain(|(k, _)| k != "PATH");
    env.push(("PATH".into(), "/nonexistent".into()));
    assert!(plugin(BAD_BODY, &env).contains("pr-body/one-separator"));
}

#[test]
fn the_two_entry_points_report_each_broken_rule_once() {
    let h = Host::new();
    h.write("home/.claude/settings.json", &settings("", NIWA));
    let env = h.env();
    let cmd = "gh pr create --title 'Add x' --body 'Adds x.' && sudo git push";
    let l = legacy(cmd, &env);
    let p = plugin(cmd, &env);
    let both = format!("{l}\n{p}");
    for id in ["pr-body/conventional-title:", "pr-body/one-separator:"] {
        assert_eq!(both.matches(id).count(), 1, "{both}");
    }
    assert!(
        l.contains("pr-body/one-separator:"),
        "the legacy reports it"
    );
    assert!(
        p.contains("commit/no-ai-trailer"),
        "the plugin keeps the push"
    );
    assert!(!p.contains("pr-body/"), "{p}");
}

// --- the push check through the binary --------------------------------------

const TRAILER: &str = "feat: add x\n\nCo-Authored-By: Claude <noreply@anthropic.com>\n";

/// A scratch `origin.git` and `work`, whose `main` holds one pushed commit
/// and one unpushed trailer commit.
fn trailer_repo(h: &Host) -> String {
    repo(h, "work", "origin.git", TRAILER)
}

/// A scratch repository `dir` with the bare `remote` as its `origin`: its
/// `main` holds one pushed commit and one unpushed commit, `unpushed`.
fn repo(h: &Host, dir: &str, remote: &str, unpushed: &str) -> String {
    let git = |dir: &str, args: &[&str]| {
        let out = std::process::Command::new("git")
            .current_dir(h.dir(dir))
            .env_clear()
            .env("PATH", std::env::var_os("PATH").unwrap_or_default())
            .env("HOME", h.dir("home"))
            .env("GIT_CONFIG_NOSYSTEM", "1")
            .args(["-c", "user.name=t", "-c", "user.email=t@example.com"])
            .args(["-c", "commit.gpgSign=false"])
            .args(args)
            .output()
            .unwrap();
        assert!(out.status.success(), "git {args:?}");
    };
    git("", &["init", "-q", "--bare", "-b", "main", remote]);
    git("", &["init", "-q", "-b", "main", dir]);
    git(dir, &["remote", "add", "origin", &h.dir(remote)]);
    git(dir, &["commit", "-q", "--allow-empty", "-m", "chore: base"]);
    git(dir, &["push", "-q", "origin", "main"]);
    git(dir, &["commit", "-q", "--allow-empty", "-m", unpushed]);
    h.dir(dir)
}

/// The plugin's entry point on `command` run in `cwd`.
fn plugin_in(command: &str, cwd: &str, env: &[(String, String)]) -> String {
    let root = plugin_root();
    let out = run_in(
        &[
            "pre-action-hook",
            "--plugin-root",
            root.to_str().unwrap(),
            "--rules",
            RULES,
        ],
        &hook(command, cwd),
        env,
        Path::new("/"),
    );
    assert_eq!(out.code, 0, "{command}");
    reason(&out.stdout)
}

/// Looking at the remote branch just before pushing to it, in one command, is
/// allowed (#3699), and the push is still checked.
#[test]
fn a_look_at_the_remote_branch_may_come_before_the_push() {
    let h = Host::new();
    let work = trailer_repo(&h);
    let sha = |rev: &str| {
        let out = std::process::Command::new("git")
            .args(["-C", &work, "rev-parse", rev])
            .output()
            .unwrap();
        assert!(out.status.success(), "git rev-parse {rev}");
        String::from_utf8(out.stdout).unwrap().trim().to_string()
    };
    let look_then_push = |rev: &str| {
        format!(
            "git ls-remote origin refs/heads/topic; git push origin {}:refs/heads/topic",
            sha(rev)
        )
    };
    let r = plugin_in(&look_then_push("main~1"), &work, &[]);
    assert!(r.is_empty(), "a push that sends no trailer: {r}");
    let r = plugin_in(&look_then_push("main"), &work, &[]);
    assert!(r.contains("commit/no-ai-trailer: "), "{r}");
    assert!(r.contains(" subject: feat: add x\n"), "{r}");
}

/// From the folder above the repository, so the push is checked only if the
/// `cd` is followed and the fetch doesn't hide it.
#[test]
fn a_push_after_a_cd_and_a_fetch_is_checked_in_that_repository() {
    let h = Host::new();
    trailer_repo(&h);
    let above = h.dir("");
    let push = |refspec: &str| {
        let cmd = format!("cd work && git fetch origin main && git push origin {refspec}");
        plugin_in(&cmd, &above, &[])
    };
    let r = push("main~1:refs/heads/topic");
    assert!(r.is_empty(), "a push that sends no trailer: {r}");
    let r = push("main:refs/heads/topic");
    assert!(r.contains("commit/no-ai-trailer: "), "{r}");
    assert!(r.contains(" subject: feat: add x\n"), "{r}");
}

/// A repository `outer` and a repository `outer/inner` inside it, each with a
/// `body.md`. The one named `broken` has a trailer commit to push and a body
/// without a separator; the other's commit and body keep every rule. Returns
/// the path of `outer`.
fn outer_and_inner(h: &Host, broken: &str) -> String {
    for (dir, remote) in [("outer", "outer.git"), ("outer/inner", "inner.git")] {
        let (commit, body) = if dir == broken {
            (TRAILER, "Adds x.\n")
        } else {
            (
                "feat: add y\n",
                "Adds x.\n\n---\n\nThe tests hold it.\n\nFixes #1\n",
            )
        };
        repo(h, dir, remote, commit);
        h.write(&format!("{dir}/body.md"), body);
    }
    h.dir("outer")
}

const PR_FROM_FILE: &str = "gh pr create --title 'feat: x' --body-file";

/// Each command runs in `outer`, once with `outer` broken and once with
/// `inner`, so the answer tells which of the two was checked.
#[test]
fn a_push_and_a_body_file_are_checked_in_the_directory_the_command_is_in() {
    for broken in ["outer", "outer/inner"] {
        let h = Host::new();
        let outer = outer_and_inner(&h, broken);
        let check = |cmd: &str, dir: &str, fault: &str| {
            let r = plugin_in(cmd, &outer, &[]);
            if dir == broken {
                assert!(r.contains(fault), "{broken} is broken, {cmd:?}: {r}");
            } else {
                assert!(r.is_empty(), "{broken} is broken, {cmd:?}: {r}");
            }
        };
        for (cd, dir) in [
            ("", "outer"),
            ("cd inner; ", "outer/inner"),
            ("cd inner && ", "outer/inner"),
            ("CDPATH=/v cd inner; ", "outer/inner"),
            ("HOME=/v cd inner; ", "outer/inner"),
        ] {
            check(
                &format!("{cd}git push origin main"),
                dir,
                " subject: feat: add x\n",
            );
            check(
                &format!("{cd}{PR_FROM_FILE} body.md"),
                dir,
                "pr-body/one-separator: ",
            );
        }
        check(
            "git -C inner push origin main",
            "outer/inner",
            " subject: feat: add x\n",
        );
    }
}

/// The hook reads before the command runs, so a body file an earlier part
/// names isn't judged, whatever it holds now. A push after it still is.
#[test]
fn a_body_file_an_earlier_part_names_with_a_slash_at_its_end_is_refused() {
    for broken in ["outer", "outer/inner"] {
        let h = Host::new();
        let outer = outer_and_inner(&h, broken);
        for (cmd, dir) in [
            (
                format!("cp new inner/body.md/; {PR_FROM_FILE} inner/body.md"),
                "outer",
            ),
            (
                format!("cd inner; cp new body.md/; {PR_FROM_FILE} body.md"),
                "outer/inner",
            ),
            (
                format!(
                    "CDPATH=/v cd inner; cp new body.md/; {PR_FROM_FILE} {outer}/inner/body.md"
                ),
                "outer/inner",
            ),
        ] {
            let r = plugin_in(&cmd, &outer, &[]);
            assert!(r.contains(SAME_COMMAND), "{cmd:?}: {r}");
            assert!(!r.contains("pr-body/one-separator: "), "{cmd:?}: {r}");

            let cmd = format!("{cmd}; git push origin main");
            let r = plugin_in(&cmd, &outer, &[]);
            assert!(r.contains(SAME_COMMAND), "{cmd:?}: {r}");
            assert_eq!(
                r.contains(" subject: feat: add x\n"),
                dir == broken,
                "{broken} is broken, {cmd:?}: {r}"
            );
        }
    }
}

/// The rows of `rows` whose deny reason, for a command run in `/`, fails
/// `want`, each with that reason. A push checked there is denied for its work
/// tree, so an empty reason means that no push was checked.
fn rows_failing(rows: &[&str], want: impl Fn(&str) -> bool) -> Vec<String> {
    rows.iter()
        .map(|cmd| (cmd, plugin(cmd, &[])))
        .filter(|(_, r)| !want(r))
        .map(|(cmd, r)| format!("{cmd:?}: {r:?}"))
        .collect()
}

/// The push itself was looked at: `/`, where these tests run, is no work tree.
fn checked(r: &str) -> bool {
    r.contains("`git push` (work tree: ") && r.contains("commit/no-ai-trailer")
}

const SAME_COMMAND: &str = "(same command: ";

/// A push was checked, and nothing before it was refused.
fn passes(r: &str) -> bool {
    checked(r) && !r.contains(SAME_COMMAND)
}

/// The requirements' words for a remote that may come before a push.
const REMOTE_NAME: &str = "a name of ASCII letters, digits, `.`, `_` and `-` \
    that starts with neither `.` nor `-`";
const RUN_IT_FIRST: &str = "Fix: run the earlier part as a command of its own first, \
    then run this one by itself.\n";
/// The same advice after a form that passes.
const OR_RUN_IT_FIRST: &str = "Or run the earlier part as a command of its own first, \
    then run this one by itself.\n";

#[test]
fn a_plain_fetch_may_come_before_a_push() {
    let failing = rows_failing(
        &[
            "git fetch; git push",
            "git fetch origin && git push",
            "git fetch origin main && git push",
            "git fetch origin main topic/a refs/heads/b; git push",
            "git fetch -q origin main; git push",
            "git fetch origin --prune; git push",
            "git fetch -q --prune --tags; git push",
            "git fetch --quiet -p origin; git push",
            "git fetch --all && git push",
            "git fetch -f origin main; git push",
            "git fetch --force origin main; git push",
            "git fetch -v origin; git push",
            "git fetch --verbose origin; git push",
            "git fetch --no-tags origin; git push",
            "git fetch --prune --prune-tags origin; git push",
            "git fetch \"origin\"; git push",
            "git fetch 'origin' main; git push",
            "git fetch \"origin\" \"topic\" && git push",
            "git -C sub fetch origin; git push",
            "echo $(git fetch origin); git push",
            "git --no-pager fetch origin; git push",
            "git -P fetch origin; git push",
            "git fetch origin || true; git push",
            "git fetch origin || exit 1; git push",
            "git fetch origin || git fetch upstream; git push",
            "git fetch origin || git push",
            "make && git fetch origin; git push",
            "make || git fetch origin; git push",
            "make &&\ngit fetch origin; git push",
            "make ||\ngit fetch origin; git push",
            "echo $(git fetch origin || true); git push",
        ],
        passes,
    );
    assert!(failing.is_empty(), "{failing:#?}");
}

#[test]
fn a_refused_fetch_names_the_form_that_passes() {
    let failing = rows_failing(
        &[
            "git fetch --upload-pack=x origin; git push",
            "git fetch --depth 1 origin; git push",
            "git fetch /srv/r.git; git push",
            "git fetch ../r; git push",
            "git fetch https://example.com/r.git; git push",
            "git fetch origin a:refs/heads/b; git push",
            "git fetch origin +a; git push",
            "git fetch $REMOTE; git push",
            "git fetch origin \"$B\"; git push",
            "git fetch \"\"; git push",
            "git fetch \"a b\"; git push",
            "git fetch '\"origin\"'; git push",
            "git fetch \"origin;x\"; git push",
            "git -c a.b=x fetch origin; git push",
            "git --config-env=a.b=X fetch origin; git push",
            "git -C /a/b fetch --depth 1 origin; git push",
            "echo $(git fetch --depth=1); git push",
            "git fetch --depth=1 || true; git push",
            "git fetch origin | cat; git push",
            "make |\ngit fetch origin; git push",
            "git fetch origin & git push",
            "(git fetch origin); git push",
            "if git fetch origin; then git push; fi",
            "git fetch origin # update\ngit push",
            "git fetch origin >/dev/null; git push",
            "git fetch origin feature@2; git push",
            "git fetch team/fork; git push",
            "git fetch a+b; git push",
            "git fetch origin \u{e9}; git push",
            "(ls; git fetch origin; ls); git push",
            "echo `ls; git fetch origin; ls`; git push",
            "ls; \\\ngit fetch origin; git push",
        ],
        |r| {
            r.contains(SAME_COMMAND)
                && r.contains("write the earlier part as `git fetch [<remote> [<branch>...]]` with no options but `-q`, `--quiet`, `-v`, `--verbose`, `-p`, `--prune`, `--prune-tags`, `--tags`, `--no-tags`, `--all`, `-f` and `--force`")
                && r.contains("in ASCII letters, digits, spaces and `/._+-` only")
                && r.contains(REMOTE_NAME)
                && r.contains("no `<branch>` starting with `+`")
                && r.contains("only `;`, `&&`, `||` or a newline directly before or after it")
                && r.contains("no newline in front that continues a `|` or follows a backslash")
                && r.contains("no parentheses or backquotes around it")
                && r.contains("a `-C <path>` in the same characters may stand between `git` and `fetch`")
                && r.contains(OR_RUN_IT_FIRST)
        },
    );
    assert!(failing.is_empty(), "{failing:#?}");
    let failing = rows_failing(&["git fetch origin || git checkout other; git push"], |r| {
        r.contains(SAME_COMMAND) && r.contains("`git checkout`")
    });
    assert!(failing.is_empty(), "{failing:#?}");
}

/// A fetch with a variable, a pipe or an `if` is refused before a push, and
/// passes as the refusal says: as a command of its own, then the push alone.
#[test]
fn a_refused_fetch_and_its_push_pass_as_commands_of_their_own() {
    for (fetch, together) in [
        (
            "git fetch origin \"$B\"",
            "git fetch origin \"$B\" && git push",
        ),
        (
            "git fetch origin 2>&1 | tail -3",
            "git fetch origin 2>&1 | tail -3; git push",
        ),
        ("git fetch origin", "if git fetch origin; then git push; fi"),
    ] {
        let r = plugin(together, &[]);
        assert!(r.contains(SAME_COMMAND), "{together:?}: {r}");
        assert!(r.contains(OR_RUN_IT_FIRST), "{together:?}: {r}");
        let r = plugin(fetch, &[]);
        assert!(r.is_empty(), "{fetch:?}: {r}");
    }
    let r = plugin("git push", &[]);
    assert!(passes(&r), "{r}");
}

#[test]
fn a_refused_ls_remote_names_the_form_that_passes() {
    let failing = rows_failing(
        &[
            "git ls-remote --heads origin topic; git push",
            "git ls-remote; git push",
            "git ls-remote https://example.com/r.git; git push",
            "echo $(git ls-remote --heads origin); git push",
            "git ls-remote origin topic || true; git push",
            "git ls-remote origin | cat; git push",
            "make &&\ngit ls-remote origin; git push",
            "git ls-remote \"origin\"; git push",
            "git ls-remote origin refs/heads/v1.*; git push",
            "git ls-remote origin feature@2; git push",
            "git ls-remote team/fork; git push",
            "git ls-remote origin refs/heads/\u{e9}; git push",
            "(ls; git ls-remote origin; ls); git push",
            "make ||\ngit ls-remote origin; git push",
            "make |\ngit ls-remote origin; git push",
            "ls; \\\ngit ls-remote origin; git push",
        ],
        |r| {
            r.contains(SAME_COMMAND)
                && r.contains("`git ls-remote <remote> [<pattern>...]` without options, in ASCII letters, digits, spaces and `/._+-` only")
                && r.contains(REMOTE_NAME)
                && r.contains("only `;`, `&&` or a newline directly before or after it")
                && r.contains("no newline in front that continues a `|`, `&&` or `||` or follows a backslash")
                && r.contains("no parentheses or backquotes around it")
                && !r.contains("only `;`, `&&`, `||`")
        },
    );
    assert!(failing.is_empty(), "{failing:#?}");
}

#[test]
fn a_refusal_with_no_passing_form_keeps_the_general_advice() {
    let failing = rows_failing(
        &[
            "git commit -m x; git push",
            "git checkout other && git push",
            "sudo ls; git push",
            "gh pr checkout 3; git push",
            "echo $(git commit -m x); git push",
        ],
        |r| r.contains(SAME_COMMAND) && r.contains(RUN_IT_FIRST),
    );
    assert!(failing.is_empty(), "{failing:#?}");
}

/// What a refusal advises, written that way, passes.
#[test]
fn the_form_a_refusal_names_passes_as_written() {
    for (refused, named, advised) in [
        (
            "git fetch origin 2>&1 | tail -3; git push",
            "`git fetch [<remote> [<branch>...]]`",
            &[
                "git fetch; git push",
                "git fetch origin && git push",
                "git fetch origin main topic || git push",
                "git fetch my_fork-2.x refs/heads/a+b_1.0; git push",
                "git fetch -q --quiet -v --verbose -p --prune --prune-tags origin main\ngit push",
                "git fetch --tags --no-tags --all -f --force; git push",
                "git fetch _A.z-9; git push",
                "git fetch 9 a/._+-Z9; git push",
                "git -C /a/b fetch origin main; git push",
                "ls &&\ngit fetch origin; git push",
                "ls ||\ngit fetch origin; git push",
                "ls; git fetch origin; git push",
                "ls && git fetch origin; git push",
                "ls || git fetch origin; git push",
                "ls\ngit fetch origin; git push",
            ][..],
        ),
        (
            "git ls-remote --heads origin; git push",
            "`git ls-remote <remote> [<pattern>...]`",
            &[
                "git ls-remote origin; git push",
                "git ls-remote origin topic main && git push",
                "git ls-remote _A.z-9; git push",
                "git ls-remote 9 a/._+-Z9 +b /c .d; git push",
                "git ls-remote my_fork-2.x refs/heads/a+b_1.0; git push",
                "git ls-remote origin topic\ngit push",
                "ls; git ls-remote origin; git push",
                "ls && git ls-remote origin; git push",
                "ls\ngit ls-remote origin; git push",
            ][..],
        ),
    ] {
        let r = plugin(refused, &[]);
        assert!(
            r.contains(&format!("Fix: write the earlier part as {named}")),
            "{refused:?}: {r}"
        );
        let failing = rows_failing(advised, passes);
        assert!(failing.is_empty(), "{named}: {failing:#?}");
    }
}

/// After a `cd` the hook can't follow, `git -C` passes with an absolute path,
/// as the refusal says, and not with a relative one; the refusal names the
/// part that lost the directory.
#[test]
fn the_directory_refusal_names_a_path_that_passes() {
    const ADVICE: &str = "Fix: run the push from the repository's directory, \
        or with `git -C <path>` and an absolute literal path.\n";
    let h = Host::new();
    let work = trailer_repo(&h);
    let r = plugin_in(
        &format!("cd \"$X\"; git -C {work} push origin main"),
        "/",
        &[],
    );
    assert!(r.contains(" subject: feat: add x\n"), "{r}");
    assert!(!r.contains("(directory: "), "{r}");
    for (cmd, cause) in [
        ("cd \"$X\"; git push", "(directory: an earlier `cd $X` "),
        (
            "cd \"$X\"; git -C sub push",
            "(directory: an earlier `cd $X` ",
        ),
        (
            "cd \"$X\"; cd sub; git push",
            "(directory: an earlier `cd $X` ",
        ),
        (
            "git -C \"$X\" push",
            "(directory: `git -C $X` isn't a literal path)",
        ),
    ] {
        let r = plugin(cmd, &[]);
        assert!(r.contains(cause), "{cmd:?}: {r}");
        assert!(r.contains(ADVICE), "{cmd:?}: {r}");
    }
}

/// The first executable `git` on this process's `PATH`.
fn real_git() -> PathBuf {
    use std::os::unix::fs::PermissionsExt;
    std::env::split_paths(&std::env::var_os("PATH").unwrap_or_default())
        .map(|d| d.join("git"))
        .find(|p| {
            std::fs::metadata(p).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
        })
        .expect("git on PATH")
}

/// A stub `git` in `h`'s `stub` directory running `body`; the directory.
fn stub_git(h: &Host, body: &str) -> String {
    use std::os::unix::fs::PermissionsExt;
    std::fs::create_dir_all(h.root.join("stub")).unwrap();
    let p = h.root.join("stub/git");
    std::fs::write(&p, format!("#!/bin/sh\n{body}\n")).unwrap();
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o755)).unwrap();
    h.dir("stub")
}

#[test]
fn a_trailer_push_is_denied_and_only_the_off_switch_turns_it_off() {
    let h = Host::new();
    let work = trailer_repo(&h);
    let r = plugin_in("git push", &work, &[]);
    assert!(
        r.starts_with("shirabe denied this `git push` before it ran.\n\ncommit/no-ai-trailer: "),
        "{r}"
    );
    assert!(r.contains(" subject: feat: add x\n"), "{r}");
    let off = with(&[("SHIRABE_PRE_ACTION_HOOK", "off")]);
    assert_eq!(plugin_in("git push", &work, &off), "");
    // PR_BODY_HOOK_DISABLE leaves the push on.
    let r = plugin_in("git push", &work, &with(&[("PR_BODY_HOOK_DISABLE", "1")]));
    assert!(r.contains("commit/no-ai-trailer: "), "{r}");
    // So does the legacy wiring, and the legacy entry point checks no push:
    // each rule is reported once between the two.
    h.write("home/.claude/settings.json", &settings("Bash", NIWA));
    let mut env = h.env();
    env.retain(|(k, _)| k != "PATH");
    env.push(("PATH".into(), format!("{}:/usr/bin:/bin", h.dir("bin"))));
    let cmd = "gh pr create --title 'Add x' --body 'Adds x.' && git push";
    let p = plugin_in(cmd, &work, &env);
    assert!(p.contains("commit/no-ai-trailer: "), "{p}");
    assert!(!p.contains("pr-body/"), "{p}");
    let out = run_in(&["pr-body-hook"], &hook(cmd, &work), &env, Path::new("/"));
    let l = reason(&out.stdout);
    assert!(l.contains("pr-body/one-separator: "), "{l}");
    assert!(!l.contains("commit/no-ai-trailer"), "{l}");
}

#[test]
fn a_git_past_the_shortened_budget_is_denied_naming_git_in_time() {
    let h = Host::new();
    let work = trailer_repo(&h);
    let stub = stub_git(&h, "exec sleep 5");
    let env = with(&[
        ("SHIRABE_PRE_ACTION_GIT_TIMEOUT", "1"),
        ("PATH", &format!("{stub}:/usr/bin:/bin")),
    ]);
    let start = std::time::Instant::now();
    let r = plugin_in("git push", &work, &env);
    assert!(
        start.elapsed() < std::time::Duration::from_secs(3),
        "{:?}",
        start.elapsed()
    );
    assert!(
        r.contains("(git: `git rev-parse` ran past the push check's 1-second budget)"),
        "{r}"
    );
    assert!(r.contains("ask the user"), "{r}");
}

#[test]
fn every_git_child_runs_plumbing_only_from_the_fixed_environment() {
    let h = Host::new();
    let work = trailer_repo(&h);
    let calls = h.root.join("calls");
    let envs = h.root.join("envs");
    let stub = stub_git(
        &h,
        &format!(
            "for a in \"$@\"; do printf '%s\\n' \"$a\" >> '{c}'; done\n\
             printf '%s\\n' '--end--' >> '{c}'\n\
             env >> '{e}'\n\
             printf '%s\\n' '--end--' >> '{e}'\n\
             exec '{g}' \"$@\"",
            c = calls.display(),
            e = envs.display(),
            g = real_git().display()
        ),
    );
    let xdg = format!("{}/.config", h.dir("home"));
    let global = format!("{}/gitconfig", h.dir("home"));
    let env = with(&[
        ("PATH", &format!("relative/bin:{stub}:/usr/bin:/bin")),
        ("HOME", &h.dir("home")),
        ("XDG_CONFIG_HOME", &xdg),
        ("GIT_CONFIG_GLOBAL", &global),
        ("LANG", "C"),
        ("LC_ALL", "C"),
        ("GIT_DIR", "/nonexistent"),
        ("GIT_CONFIG_PARAMETERS", "'core.fsmonitor'='/x'"),
        ("LEAK", "1"),
    ]);
    let r = plugin_in("git push", &work, &env);
    assert!(r.contains("commit/no-ai-trailer: "), "{r}");

    let calls = std::fs::read_to_string(&calls).unwrap();
    let mut subs = Vec::new();
    for call in calls.split("--end--\n").filter(|c| !c.is_empty()) {
        let args: Vec<&str> = call.lines().collect();
        assert_eq!(
            &args[..11],
            &[
                "-C",
                work.as_str(),
                "--no-pager",
                "-c",
                "core.fsmonitor=false",
                "-c",
                "core.hooksPath=/dev/null",
                "-c",
                "log.showSignature=false",
                "-c",
                "core.pager=cat"
            ],
            "{call}"
        );
        subs.push(args[11].to_string());
    }
    // Local plumbing only: no `fetch`, `ls-remote` or `remote`.
    for sub in &subs {
        assert!(
            [
                "rev-parse",
                "config",
                "symbolic-ref",
                "for-each-ref",
                "rev-list",
                "cat-file"
            ]
            .contains(&sub.as_str()),
            "{subs:?}"
        );
    }
    assert!(subs.iter().any(|s| s == "cat-file"), "{subs:?}");

    let envs = std::fs::read_to_string(&envs).unwrap();
    for e in envs.split("--end--\n").filter(|c| !c.is_empty()) {
        let mut vars: Vec<&str> = e
            .lines()
            .filter(|l| l.contains('='))
            // Set by the stub's own shell.
            .filter(|l| {
                !["PWD=", "OLDPWD=", "SHLVL=", "_="]
                    .iter()
                    .any(|p| l.starts_with(p))
            })
            .collect();
        vars.sort();
        let home = format!("HOME={}", h.dir("home"));
        let path = format!("PATH={stub}:/usr/bin:/bin");
        let xdg = format!("XDG_CONFIG_HOME={xdg}");
        let global = format!("GIT_CONFIG_GLOBAL={global}");
        let mut want = vec![
            xdg.as_str(),
            global.as_str(),
            "GIT_CONFIG_NOSYSTEM=1",
            "GIT_NO_LAZY_FETCH=1",
            "GIT_NO_REPLACE_OBJECTS=1",
            "GIT_OPTIONAL_LOCKS=0",
            "GIT_PAGER=cat",
            "GIT_TERMINAL_PROMPT=0",
            home.as_str(),
            "LANG=C",
            "LC_ALL=C",
            path.as_str(),
        ];
        want.sort();
        assert_eq!(vars, want, "{e}");
    }
}

#[test]
fn a_push_check_in_an_empty_home_and_tmpdir_writes_nothing() {
    let h = Host::new();
    let work = trailer_repo(&h);
    for d in ["empty-home", "empty-tmp"] {
        std::fs::create_dir_all(h.root.join(d)).unwrap();
    }
    let env = with(&[
        ("HOME", &h.dir("empty-home")),
        ("TMPDIR", &h.dir("empty-tmp")),
    ]);
    let r = plugin_in("git push", &work, &env);
    assert!(r.contains("commit/no-ai-trailer: "), "{r}");
    for d in ["empty-home", "empty-tmp"] {
        let n = std::fs::read_dir(h.root.join(d)).unwrap().count();
        assert_eq!(n, 0, "{d}");
    }
}

/// The hook has a deadline of its own, under the harness's 30 seconds. The
/// setting that gives the question commands' koto calls longer is not one it
/// reads, whatever its value, and it runs no koto.
#[test]
fn the_question_commands_koto_limit_does_not_lengthen_the_hook() {
    use std::os::unix::fs::PermissionsExt;
    let h = Host::new();
    let work = trailer_repo(&h);
    let stub = stub_git(&h, "exec sleep 5");
    let ran = h.root.join("koto-ran");
    let koto = h.root.join("stub/koto");
    std::fs::write(&koto, format!("#!/bin/sh\n: > '{}'\n", ran.display())).unwrap();
    std::fs::set_permissions(&koto, std::fs::Permissions::from_mode(0o755)).unwrap();
    for value in ["3600", "not a number"] {
        let env = with(&[
            ("SHIRABE_PRE_ACTION_GIT_TIMEOUT", "1"),
            ("SHIRABE_KOTO_CALL_TIMEOUT", value),
            ("PATH", &format!("{stub}:/usr/bin:/bin")),
        ]);
        let start = std::time::Instant::now();
        let r = plugin_in("git push", &work, &env);
        let took = start.elapsed();
        assert!(
            took < std::time::Duration::from_secs(3),
            "{value}: {took:?}"
        );
        assert!(r.contains("1-second budget"), "{value}: {r}");
        assert!(!ran.exists(), "{value}: the hook ran koto");
    }
}
