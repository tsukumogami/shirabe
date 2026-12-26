//! How often `shirabe validate` asks `gh` whether it is signed in, and which
//! account the answer is about.
//!
//! `gh auth status` calls GitHub, so each one spends the account's hourly
//! quota. A run asks at most once however many documents it validates, and
//! not at all when no document needs a GitHub read. The question is about the
//! account `gh` uses, so a stale one beside it changes nothing; a `gh` too old
//! to know `--active` is asked a second time, without it. These tests put a
//! stand-in `gh` first on the PATH that logs the kind of each call.
#![cfg(unix)]

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Output;

use assert_cmd::Command;

const NO_CREDENTIALS: &str = "[FC09] skipped: no GitHub credentials available";

/// A plan with one open issue row, so the reconciliation reads the issue and
/// the pull request body when there is a pull request to compare with.
const PLAN: &str = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    classDef ready fill:#bbdefb\n    class I1 ready\n```\n";

const ROADMAP: &str = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha description._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    classDef ready fill:#bbdefb\n    class I10 ready\n```\n";

/// A scratch directory holding the stand-in, its log and the documents.
struct Sandbox {
    dir: PathBuf,
}

impl Sandbox {
    fn new(name: &str) -> Self {
        let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
            "validate-sign-in-{}-{}",
            name,
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("bin")).unwrap();
        let gh = dir.join("bin/gh");
        fs::write(
            &gh,
            "#!/bin/sh\n\
             printf '%s\\n' \"$1\" >> \"$GH_CALLS\"\n\
             case \"$1 $2\" in\n\
             'auth status')\n\
             if [ \"$3\" != --active ]; then exit \"$GH_ALL_EXIT\"; fi\n\
             if [ -n \"$GH_OLD\" ]; then echo 'unknown flag: --active' >&2; exit 1; fi\n\
             if [ \"$GH_TOKEN\" = made-up ]; then exit 0; fi\n\
             exit \"$GH_ACTIVE_EXIT\" ;;\n\
             'api repos/'*/pulls/*) printf '{\"body\":\"No closing line.\"}' ;;\n\
             'api repos/'*/issues/*) printf '{\"state\":\"open\"}' ;;\n\
             *) exit 64 ;;\n\
             esac\n",
        )
        .unwrap();
        fs::set_permissions(&gh, fs::Permissions::from_mode(0o755)).unwrap();
        fs::write(dir.join("PLAN-a.md"), PLAN).unwrap();
        fs::write(dir.join("PLAN-b.md"), PLAN).unwrap();
        fs::write(dir.join("ROADMAP-c.md"), ROADMAP).unwrap();
        Self { dir }
    }

    /// Validate the three documents with every account of `gh` answering
    /// alike. `pr` sets the pull request context, without which none of them
    /// needs a GitHub read.
    fn validate(&self, auth_exit: &str, pr: bool) -> Output {
        self.validate_as(auth_exit, auth_exit, &[], pr)
    }

    /// The same, with `active` the exit of `gh auth status --active` and `all`
    /// that of plain `gh auth status`, which fails when any stored account
    /// does.
    fn validate_as(&self, active: &str, all: &str, env: &[(&str, &str)], pr: bool) -> Output {
        let path = format!(
            "{}:{}",
            self.dir.join("bin").display(),
            std::env::var("PATH").unwrap_or_default()
        );
        let mut cmd = Command::cargo_bin("shirabe").unwrap();
        cmd.current_dir(&self.dir)
            .args([
                "validate",
                "--visibility=public",
                "PLAN-a.md",
                "PLAN-b.md",
                "ROADMAP-c.md",
            ])
            .env("PATH", path)
            .env("GH_CALLS", self.dir.join("calls"))
            .env("GH_ACTIVE_EXIT", active)
            .env("GH_ALL_EXIT", all)
            .env_remove("GH_OLD")
            .env_remove("GH_TOKEN")
            .env_remove("GITHUB_TOKEN")
            .env_remove("GITHUB_REF")
            .env_remove("GITHUB_EVENT_PATH")
            .env_remove("GITHUB_REPOSITORY")
            .env_remove("SHIRABE_PR_NUMBER");
        if pr {
            cmd.env("GITHUB_REPOSITORY", "tsukumogami/shirabe")
                .env("SHIRABE_PR_NUMBER", "153");
        }
        cmd.envs(env.iter().copied()).output().unwrap()
    }

    /// How many calls of one kind (`auth` or `api`) the stand-in logged.
    fn calls(&self, kind: &str) -> usize {
        fs::read_to_string(self.dir.join("calls"))
            .unwrap_or_default()
            .lines()
            .filter(|l| *l == kind)
            .count()
    }

    fn assert_calls(&self, auth: usize, api: usize) {
        assert_eq!(self.calls("auth"), auth, "calls to `gh auth status`");
        assert_eq!(self.calls("api"), api, "calls to `gh api`");
    }
}

impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.dir);
    }
}

fn text(out: &Output) -> String {
    format!(
        "{}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    )
}

#[test]
fn documents_that_need_no_read_make_no_gh_call() {
    let sb = Sandbox::new("no-read");
    let out = sb.validate("0", false);
    // The reconciliation ran and had nothing to read, rather than being
    // skipped for some other reason.
    assert_eq!(
        text(&out)
            .matches("Sub-check C skipped: no PR context")
            .count(),
        3,
        "{}",
        text(&out)
    );
    sb.assert_calls(0, 0);
}

#[test]
fn several_documents_share_one_sign_in_check() {
    let sb = Sandbox::new("shared");
    let out = sb.validate("0", true);
    assert!(!text(&out).contains(NO_CREDENTIALS), "{}", text(&out));
    // One issue read and one pull request read for each document.
    sb.assert_calls(1, 6);
}

#[test]
fn nobody_signed_in_is_still_reported_for_each_document() {
    let sb = Sandbox::new("signed-out");
    let out = sb.validate("1", true);
    assert_eq!(
        text(&out).matches(NO_CREDENTIALS).count(),
        3,
        "{}",
        text(&out)
    );
    sb.assert_calls(1, 0);
}

#[test]
fn a_stale_account_gh_does_not_use_stops_no_read() {
    let sb = Sandbox::new("stale-inactive");
    let out = sb.validate_as("0", "1", &[], true);
    assert!(!text(&out).contains(NO_CREDENTIALS), "{}", text(&out));
    sb.assert_calls(1, 6);
}

#[test]
fn an_older_gh_without_the_flag_is_asked_the_old_way() {
    let sb = Sandbox::new("old-gh");
    let out = sb.validate_as("0", "0", &[("GH_OLD", "1")], true);
    assert!(!text(&out).contains(NO_CREDENTIALS), "{}", text(&out));
    // The refused flag, then the old check, once for the whole run.
    sb.assert_calls(2, 6);
}

#[test]
fn an_older_gh_with_nobody_signed_in_is_still_reported() {
    let sb = Sandbox::new("old-gh-signed-out");
    let out = sb.validate_as("0", "1", &[("GH_OLD", "1")], true);
    assert_eq!(
        text(&out).matches(NO_CREDENTIALS).count(),
        3,
        "{}",
        text(&out)
    );
    sb.assert_calls(2, 0);
}

#[test]
fn a_token_in_the_environment_counts_as_signed_in() {
    let sb = Sandbox::new("env-token");
    let out = sb.validate_as("1", "1", &[("GH_TOKEN", "made-up")], true);
    assert!(!text(&out).contains(NO_CREDENTIALS), "{}", text(&out));
    sb.assert_calls(1, 6);
}
