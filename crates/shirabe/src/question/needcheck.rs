//! Need checks: whether a need put to the owner is still open.
//!
//! A need can clear on its own between the raise and the prompt: the pull
//! request merges, the directory's mode is fixed. A need is re-checked so
//! the owner is never asked for what is already done.
//!
//! The check is never text another session wrote. It is one of a closed set
//! of read-only checks, chosen from the need's own words, which must parse
//! exactly as the coordinate skill's need grammar writes them (the need's
//! `label`): a need whose words don't parse, or whose kind no check covers,
//! has none, and is presented as one nothing re-checks.
//!
//! - `reserved-step merge <pull request>`: met when the pull request is
//!   merged;
//! - `reserved-step close <issue or pull request>`: met when it is closed;
//! - `reserved-step release <release tag link>`: met when the release is
//!   published;
//! - `reserved-step host <absolute path>`: met when neither its group nor
//!   others can write it, the refusal worker teardown names.
//!
//! A pull request or issue is `https://github.com/<o>/<r>/(pull|issues)/<n>`
//! or `<o>/<r>#<n>`; a bare `#<n>` names no repository and has no check.
//! GitHub is read with `gh api` (`GH` names the binary, `gh` else), each
//! check bounded at [`CHECK_TIMEOUT`]; a check that fails or runs past it
//! says so and decides nothing.
//!
//! Each result is stamped on this machine, one file per need under
//! `$XDG_STATE_HOME/shirabe/need-checks/` (the kept answers' rules: a
//! private directory, files written whole), with the time and who checked:
//! the raiser's `recheck` or the owner's `render --need`. `pending` shows the
//! stamp; `render --need` trusts only a recent `open` one and checks again
//! otherwise. Any local process can write the file, so a `met` stamp is
//! never trusted to hide a need: `pending` still lists it, and `render`
//! checks it live before declining to prompt.

use std::io::Read;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use serde_json::{json, Value};

use super::kept;

/// How long one check may run.
pub const CHECK_TIMEOUT: Duration = Duration::from_secs(2);
/// How old an `open` stamp `render --need` takes without checking again.
pub const FRESH_SECS: i64 = 30 * 60;
/// What a need with no check is presented with.
pub const UNCHECKED: &str =
    "nothing re-checks this need: confirm it is still needed before acting on it";

/// One of the closed checks, with the need's validated words.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Check {
    Merged { repo: String, n: u64 },
    Closed { repo: String, n: u64 },
    Published { repo: String, tag: String },
    NotWritable { path: String },
}

/// What a check found.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Outcome {
    Met(String),
    Open(String),
    Failed(String),
}

impl Outcome {
    pub fn result(&self) -> &'static str {
        match self {
            Outcome::Met(_) => "met",
            Outcome::Open(_) => "open",
            Outcome::Failed(_) => "failed",
        }
    }
    pub fn said(&self) -> &str {
        match self {
            Outcome::Met(s) | Outcome::Open(s) | Outcome::Failed(s) => s,
        }
    }
}

fn name_ok(s: &str) -> bool {
    !s.is_empty()
        && s != "."
        && s != ".."
        && s.len() <= 100
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'.' || b == b'-')
}

fn number(s: &str) -> Option<u64> {
    if s.is_empty() || s.starts_with('0') || s.len() > 12 || !s.bytes().all(|b| b.is_ascii_digit())
    {
        return None;
    }
    s.parse().ok()
}

/// `(repo, number, is_pull)` from a pull request or issue link; `is_pull`
/// is None for `<o>/<r>#<n>`, which may name either.
pub(super) fn link(s: &str) -> Option<(String, u64, Option<bool>)> {
    if let Some(rest) = s.strip_prefix("https://github.com/") {
        let p: Vec<&str> = rest.split('/').collect();
        if p.len() != 4 || !name_ok(p[0]) || !name_ok(p[1]) {
            return None;
        }
        let pull = match p[2] {
            "pull" => true,
            "issues" => false,
            _ => return None,
        };
        return Some((format!("{}/{}", p[0], p[1]), number(p[3])?, Some(pull)));
    }
    let (repo, n) = s.split_once('#')?;
    let (o, r) = repo.split_once('/')?;
    if !name_ok(o) || !name_ok(r) {
        return None;
    }
    Some((repo.to_string(), number(n)?, None))
}

fn tag_ok(s: &str) -> bool {
    s.len() <= 100
        && s.bytes().next().is_some_and(|b| b.is_ascii_alphanumeric())
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b'+' | b'-'))
        && !s.contains("..")
}

fn path_ok(s: &str) -> bool {
    s.starts_with('/')
        && s.len() <= 256
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b'+' | b'/' | b'-'))
        && !s.split('/').any(|c| c == "." || c == "..")
}

/// The check a need's words name, or None when they name none.
pub fn check_for(words: &str) -> Option<Check> {
    if words.contains(['\n', '\r']) {
        return None;
    }
    let w: Vec<&str> = words.split_whitespace().collect();
    if w.len() != 3 || w[0] != "reserved-step" {
        return None;
    }
    let target = w[2];
    match w[1] {
        "merge" => {
            let (repo, n, pull) = link(target)?;
            (pull != Some(false)).then_some(Check::Merged { repo, n })
        }
        "close" => {
            let (repo, n, _) = link(target)?;
            Some(Check::Closed { repo, n })
        }
        "release" => {
            let rest = target.strip_prefix("https://github.com/")?;
            let p: Vec<&str> = rest.split('/').collect();
            if p.len() != 5 || p[2] != "releases" || p[3] != "tag" {
                return None;
            }
            if !name_ok(p[0]) || !name_ok(p[1]) || !tag_ok(p[4]) {
                return None;
            }
            Some(Check::Published {
                repo: format!("{}/{}", p[0], p[1]),
                tag: p[4].to_string(),
            })
        }
        "host" => path_ok(target).then(|| Check::NotWritable {
            path: target.to_string(),
        }),
        _ => None,
    }
}

impl Check {
    /// The check's name, as `pending` and `render` show it.
    pub fn name(&self) -> &'static str {
        match self {
            Check::Merged { .. } => "pull-request-merged",
            Check::Closed { .. } => "closed",
            Check::Published { .. } => "release-published",
            Check::NotWritable { .. } => "path-not-writable-by-others",
        }
    }

    /// What the check asks, in words.
    pub fn describe(&self) -> String {
        match self {
            Check::Merged { repo, n } => format!("whether {repo}#{n} is merged"),
            Check::Closed { repo, n } => format!("whether {repo}#{n} is closed"),
            Check::Published { repo, tag } => {
                format!("whether the {repo} release {tag} is published")
            }
            Check::NotWritable { path } => {
                format!("whether {path} is no longer writable by its group or others")
            }
        }
    }

    /// Run the check, bounded at [`CHECK_TIMEOUT`]. Read-only.
    pub fn run(&self) -> Outcome {
        match self {
            Check::Merged { repo, n } => {
                match gh(&[&format!("repos/{repo}/pulls/{n}"), "--jq", ".merged"]) {
                    Ok(s) if s == "true" => Outcome::Met(format!("{repo}#{n} is merged")),
                    Ok(s) if s == "false" => Outcome::Open(format!("{repo}#{n} is not merged")),
                    Ok(s) => Outcome::Failed(format!("GitHub answered {s:?} for {repo}#{n}")),
                    Err(e) => Outcome::Failed(e),
                }
            }
            Check::Closed { repo, n } => {
                match gh(&[&format!("repos/{repo}/issues/{n}"), "--jq", ".state"]) {
                    Ok(s) if s == "closed" => Outcome::Met(format!("{repo}#{n} is closed")),
                    Ok(s) if s == "open" => Outcome::Open(format!("{repo}#{n} is open")),
                    Ok(s) => Outcome::Failed(format!("GitHub answered {s:?} for {repo}#{n}")),
                    Err(e) => Outcome::Failed(e),
                }
            }
            Check::Published { repo, tag } => {
                match gh(&[
                    &format!("repos/{repo}/releases/tags/{tag}"),
                    "--jq",
                    ".draft",
                ]) {
                    Ok(s) if s == "false" => {
                        Outcome::Met(format!("the {repo} release {tag} is published"))
                    }
                    Ok(s) if s == "true" => {
                        Outcome::Open(format!("the {repo} release {tag} is a draft"))
                    }
                    Ok(s) => Outcome::Failed(format!("GitHub answered {s:?} for {repo} {tag}")),
                    Err(e) if e.contains("HTTP 404") => {
                        Outcome::Open(format!("{repo} has no published release {tag}"))
                    }
                    Err(e) => Outcome::Failed(e),
                }
            }
            Check::NotWritable { path } => not_writable(path),
        }
    }
}

/// The host check, bounded like the others: `stat` on a hung mount can block
/// for good, so it runs on a thread left behind past the deadline.
fn not_writable(path: &str) -> Outcome {
    let (tx, rx) = std::sync::mpsc::channel();
    let p = path.to_string();
    std::thread::spawn(move || {
        let _ = tx.send(mode_of(&p));
    });
    match rx.recv_timeout(CHECK_TIMEOUT) {
        Ok(o) => o,
        Err(_) => Outcome::Failed(format!(
            "reading {path} took longer than {}s",
            CHECK_TIMEOUT.as_secs()
        )),
    }
}

fn mode_of(path: &str) -> Outcome {
    use std::os::unix::fs::PermissionsExt;
    match std::fs::metadata(path) {
        Ok(m) => {
            let mode = m.permissions().mode() & 0o7777;
            if mode & 0o022 == 0 {
                Outcome::Met(format!(
                    "{path} is mode {mode:o}: neither its group nor others can write it"
                ))
            } else {
                Outcome::Open(format!(
                    "{path} is mode {mode:o}: writable by its group or others"
                ))
            }
        }
        Err(e) => Outcome::Failed(format!("{path} can't be read: {e}")),
    }
}

/// `gh api <args>`: its trimmed stdout when it exits 0, else why not.
fn gh(args: &[&str]) -> Result<String, String> {
    let out = run_gh(args, CHECK_TIMEOUT)?;
    if out.ok {
        Ok(out.stdout.trim().to_string())
    } else {
        let why: String = out.stderr.trim().chars().take(200).collect();
        Err(format!("the GitHub read failed: {why}"))
    }
}

/// What one `gh api` call printed, and whether it exited 0.
pub(super) struct GhOut {
    pub ok: bool,
    pub stdout: String,
    pub stderr: String,
}

/// `gh api <args>`, stopped at `bound`. An error is a call that didn't run or
/// didn't finish; one that finished is returned whatever its exit status.
pub(super) fn run_gh(args: &[&str], bound: Duration) -> Result<GhOut, String> {
    let bin = std::env::var("GH")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "gh".into());
    let mut child = Command::new(&bin)
        .arg("api")
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("gh could not be run: {e}"))?;
    let mut out = child.stdout.take().expect("stdout is piped");
    let mut err = child.stderr.take().expect("stderr is piped");
    // Read on threads, never joined past the deadline: a child left holding
    // a pipe can't keep the check past its bound.
    let (otx, orx) = std::sync::mpsc::channel();
    let (etx, erx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let mut s = String::new();
        let _ = out.read_to_string(&mut s);
        let _ = otx.send(s);
    });
    std::thread::spawn(move || {
        let mut s = String::new();
        let _ = err.read_to_string(&mut s);
        let _ = etx.send(s);
    });
    let deadline = Instant::now() + bound;
    let late = || {
        format!(
            "the GitHub read ran past {}s and was stopped",
            bound.as_secs().max(1)
        )
    };
    let status = loop {
        match child.try_wait() {
            Ok(Some(s)) => break s,
            Ok(None) if Instant::now() < deadline => std::thread::sleep(Duration::from_millis(10)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(late());
            }
        }
    };
    let left = deadline.saturating_duration_since(Instant::now()) + Duration::from_millis(100);
    let stdout = orx.recv_timeout(left).map_err(|_| late())?;
    let stderr = erx.recv_timeout(left).unwrap_or_default();
    Ok(GhOut {
        ok: status.success(),
        stdout,
        stderr,
    })
}

// ---------------------------------------------------------------------------
// Stamps

fn dir() -> Option<PathBuf> {
    kept::state_dir("need-checks")
}

fn file_for(identity: &str) -> Option<PathBuf> {
    super::check_identity(identity).ok()?;
    let (raiser, id) = identity.split_once('/')?;
    Some(dir()?.join(format!("{raiser}+{id}.json")))
}

/// Stamp what a check found for `identity`; `by` is `raiser` or `render`.
/// A failed check is never stamped. False when nothing was written.
pub fn stamp(identity: &str, check: &Check, outcome: &Outcome, by: &str) -> bool {
    if matches!(outcome, Outcome::Failed(_)) {
        return false;
    }
    let (Some(path), Some(d)) = (file_for(identity), dir()) else {
        return false;
    };
    let v = json!({
        "v": 1,
        "identity": identity,
        "check": check.name(),
        "result": outcome.result(),
        "said": outcome.said(),
        "at": kept::now_rfc3339(),
        "by": by,
    });
    kept::write_private(&d, &path, &v)
}

/// The last stamp for `identity`, with `age_seconds` added, if any.
pub fn last(identity: &str) -> Option<Value> {
    let mut v = kept::read_private(&file_for(identity)?)?;
    if v.get("v").and_then(Value::as_u64) != Some(1)
        || v.get("identity").and_then(Value::as_str) != Some(identity)
        || !matches!(
            v.get("result").and_then(Value::as_str),
            Some("open" | "met")
        )
    {
        return None;
    }
    let at = v
        .get("at")
        .and_then(Value::as_str)
        .and_then(super::epoch_seconds)?;
    v["age_seconds"] = json!((super::now_seconds() - at).max(0));
    Some(v)
}

/// Remove the stamp once the need is closed.
pub fn remove(identity: &str) {
    if let Some(p) = file_for(identity) {
        let _ = std::fs::remove_file(p);
    }
}

/// What `pending` lists for a need: its check (null when it has none) and
/// its last stamp (null when never checked).
pub fn listed(words: &str, identity: &str) -> Value {
    match check_for(words) {
        None => json!({"check": null, "confirmed": null, "note": UNCHECKED}),
        Some(c) => json!({
            "check": c.name(),
            "asks": c.describe(),
            "confirmed": last(identity),
        }),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_grammars_words_name_a_check() {
        assert_eq!(
            check_for("reserved-step merge https://github.com/o/r/pull/12"),
            Some(Check::Merged {
                repo: "o/r".into(),
                n: 12
            })
        );
        assert_eq!(
            check_for("reserved-step  close   o/r#3"),
            Some(Check::Closed {
                repo: "o/r".into(),
                n: 3
            })
        );
        assert_eq!(
            check_for("reserved-step release https://github.com/o/r/releases/tag/v1.2.0"),
            Some(Check::Published {
                repo: "o/r".into(),
                tag: "v1.2.0".into()
            })
        );
        assert_eq!(
            check_for("reserved-step host /srv/work/a"),
            Some(Check::NotWritable {
                path: "/srv/work/a".into()
            })
        );
        for none in [
            "reserved-step merge #12",
            "reserved-step merge https://github.com/o/r/issues/12",
            "reserved-step release https://github.com/o/r/releases",
            "reserved-step teardown o/r#1",
            "reserved-step transition s1",
            "reserved-step host /srv/../etc",
            "reserved-step host relative/path",
            "reserved-step host /a;rm",
            "reserved-step host /a $(x)",
            "credential TOKEN",
            "access o/r",
            "run chmod 755 /srv",
            "reserved-step close ../r#1",
        ] {
            assert_eq!(check_for(none), None, "{none}");
        }
    }

    #[test]
    fn a_host_path_is_met_once_no_one_else_can_write_it() {
        use std::os::unix::fs::PermissionsExt;
        let d = std::env::temp_dir().join(format!("needcheck-{}", std::process::id()));
        std::fs::create_dir_all(&d).unwrap();
        let p = d.to_str().unwrap().to_string();
        std::fs::set_permissions(&d, std::fs::Permissions::from_mode(0o775)).unwrap();
        assert_eq!(not_writable(&p).result(), "open");
        std::fs::set_permissions(&d, std::fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(not_writable(&p).result(), "met");
        std::fs::remove_dir_all(&d).unwrap();
        assert_eq!(not_writable(&p).result(), "failed");
    }
}
