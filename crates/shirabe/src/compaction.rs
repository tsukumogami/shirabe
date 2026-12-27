//! The `shirabe compaction` subcommand: the two hook commands that let a
//! session compact in place and still find its way back to the skill and the
//! koto run it was in.
//!
//! - `pre-compact` runs as a PreCompact hook. It prints an instruction for the
//!   summary: name the koto session, branch, pull request, note key and the
//!   skills to re-read, and keep owner words, ids and hashes verbatim. When
//!   the note is stale it adds one line saying so; when its freshness can't
//!   be read it adds one line saying that instead.
//! - `re-anchor` runs as a SessionStart hook matched on `compact`. It prints a
//!   SessionStart hook JSON whose `additionalContext` tells the compacted
//!   session to re-read each recorded `SKILL.md`, run `koto status` on its
//!   koto session, and read its compaction note, before doing anything else.
//!   It runs the same freshness read and opens that text with its verdict: the
//!   note is fresh, stale, or its freshness couldn't be checked. A stale note gets a
//!   step, right after reading it, to rewrite it before any other work; one
//!   whose freshness is unknown gets a step to rewrite it if koto shows
//!   the run past it. The verdict reaches the session here even when the
//!   summary doesn't carry pre-compact's line, or pre-compact never ran.
//!
//! Whose compaction it is comes first. A local agent (a subagent) can compact
//! too, and the texts above are about its parent session's run, not its own
//! work. So both read `agent_id` from the hook JSON on stdin, which the
//! harness's hook documentation lists as the id of the subagent a hook fires
//! in. When it is a non-empty string, the command prints nothing and reads
//! nothing else: no ledger, no koto, no git. When it is missing, empty or not
//! a string, the input doesn't say who compacted, and the text goes out behind
//! one line saying it is only for the session itself. That line is left out
//! where it would take the text to 10,000 characters. `agent_type`
//! decides nothing, since a session started with `--agent` has it too.
//! `who_compacted` is the one place this is decided.
//!
//! Both then read `session_id` and look up the ledger entry
//! `scripts/handoff-brief.sh note` wrote for that session:
//! `$XDG_STATE_HOME/shirabe/compaction/<session-id>` (or the same path under
//! `$HOME/.local/state`). The entry is plain `key: value` lines:
//!
//! ```text
//! koto_session: <name>
//! note_key: compaction/note.md
//! branch: <branch>
//! repo: <the repository's top-level directory>
//! pr: <pull request URL, or none>
//! skill: <name> [<arg> ...] <plugin root>/skills/<dir>/SKILL.md
//! ```
//!
//! with one `skill:` line per active skill, outermost first. The `repo:` line
//! is there when `note` ran in a work tree.
//!
//! An entry is used only when the directory is a real 0700 directory (not a
//! link), the entry is a regular 0600 file opened through that directory
//! without following a link, every field passes its grammar, the skills of
//! one plugin share one plugin root, and its koto session equals
//! `KOTO_SESSION` where that is set. With no usable entry for a valid session
//! id, the hooks ask koto for the run the session's anchor holds (`koto
//! session hierarchy anchor-<session id> --json`, a held-by link named by
//! that anchor). Exactly one such run, still in a work tree, gives a pointer
//! like an entry's: the koto session, the directory it runs in, the branch
//! read live there, and the note only when koto lists it. Otherwise
//! `pre-compact` says no note is recorded and names the branch `git` reads in
//! its working directory, and `re-anchor` prints a generic line.
//!
//! The stale flag. The note is stale when the koto session moved on after
//! the note's last write, or the branch has a commit newer than that write.
//! koto's CLI prints no session-wide latest seq, so "moved on" is read
//! through calls that log no read: `koto context history` of the note gives
//! its last write's seq, timestamp and state; `koto status` gives the current
//! state (a transition after the note changes it); the run's event log,
//! `koto-<session>.state.jsonl`, gives every event's seq and type, so any
//! event after the note's write that moved the work on (evidence, a
//! decision, an override, a transition back to the same state) is seen; and
//! `koto context list` plus `koto context history` of each other key gives
//! the latest write seq of every key. In the log, a read (`context_read`),
//! an import (`session_imported`) and a key copied in by a cloud sync
//! (`context_added` by writer `sync`) don't count: none of them is work. The
//! log is read whole through koto's own session reader (`koto-session-reader`,
//! in `koto_store`), from the sessions directory koto's rule names
//! (`$KOTO_SESSIONS_BASE`, else `$KOTO_HOME` or `~/.koto` then `sessions/`),
//! which holds the directory `koto session dir` prints; no koto call names
//! it. The reader refuses a link, a non-regular file and a FIFO without
//! waiting on it. A log over
//! `koto_store`'s size cap, one the reader refuses, or a read that outlasts
//! the hook's time budget leaves the freshness unknown. The branch's
//! tip commit time comes from `git log -1 --format=%ct refs/heads/<branch>`,
//! run in the entry's repository when that is still a work tree, else in the
//! hook's working directory. Every call is bounded in time. A check that
//! can't be read leaves the freshness unknown unless another check already
//! found the note stale.
//!
//! Both commands are fail-open: they always exit 0 and never block a
//! compaction. A session id that fails its grammar, or a hook input that
//! isn't JSON, means no output at all. Neither command ever prints the note's
//! text, a skill's text or any text from the hook input; they print where to
//! read them. Neither makes a `gh` call, and every `git` call runs with
//! `core.fsmonitor`, `core.hooksPath` and `log.showSignature` turned off.

use std::fs;
use std::io::Read;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode, Stdio};
use std::sync::LazyLock;
use std::time::{Duration, Instant};

use clap::{Args, Subcommand};
use regex::Regex;

use shirabe::koto_store::{read_run_log, RunEvent, RunLog};

/// The one key a compaction note lives under in the session's koto session.
pub const NOTE_KEY: &str = "compaction/note.md";

/// SessionStart `additionalContext` is capped at 10,000 characters; the
/// re-anchor stays under it. The harness cuts PreCompact stdout at the same
/// length, so `for_whom` adds its line to either command's text only where the
/// two together stay under it.
const CONTEXT_CAP: usize = 10_000;

/// The most skill lines a ledger entry may carry.
const MAX_SKILLS: usize = 8;

/// The most bytes read from a ledger entry. A real entry is a few hundred.
const MAX_LEDGER_BYTES: u64 = 16 * 1024;

/// The longest one koto or git call may run before it is killed and its
/// answer counted as unreadable.
const CALL_TIMEOUT: Duration = Duration::from_secs(5);

/// The longest the whole freshness read may take. Past it every call left
/// is unreadable, so the freshness is unknown.
const FRESHNESS_BUDGET: Duration = Duration::from_secs(20);

/// The most keys whose history the freshness read asks koto for. A session
/// with more is read up to this many and its freshness is unknown unless
/// one of them already shows the note stale.
const MAX_KEYS_SCANNED: usize = 256;

/// The most bytes read from one tool's stdout.
const MAX_TOOL_OUTPUT: u64 = 4 * 1024 * 1024;

/// The flags every `git` call carries, so a repository's fsmonitor, hooks or
/// signature program (`gpg.program`, run by `git log` when the repository
/// sets `log.showSignature`) never run from a hook.
const GIT_SAFE: [&str; 6] = [
    "-c",
    "core.fsmonitor=false",
    "-c",
    "core.hooksPath=/dev/null",
    "-c",
    "log.showSignature=false",
];

/// The environment every `git` call carries, so a partial clone missing an
/// object never runs the promisor remote's transport
/// (`remote.<name>.uploadpack`, `core.sshCommand` or a remote helper), which
/// the `-c` flags above don't stop. `GIT_NO_LAZY_FETCH` stops the fetch, but
/// only git 2.44 and the May 2024 maintenance releases honour it; an older
/// git ignores it. An empty `GIT_ALLOW_PROTOCOL` allows no transport at all,
/// whatever the repository's `protocol.*.allow` says, so the fetch fails
/// before it runs anything on any git. Both are set: the first keeps the
/// fetch from starting where git honours it, and the second covers a git
/// that doesn't.
const GIT_ENV: [(&str, &str); 2] = [("GIT_NO_LAZY_FETCH", "1"), ("GIT_ALLOW_PROTOCOL", "")];

#[derive(Args)]
pub struct CompactionArgs {
    #[command(subcommand)]
    pub command: CompactionCommands,
}

#[derive(Subcommand)]
pub enum CompactionCommands {
    /// PreCompact hook. Reads the hook JSON on stdin for `session_id` and
    /// prints the summary instruction built from the session's ledger entry,
    /// with a line when the note is stale or its freshness can't be read.
    /// With no usable entry it says no note is recorded and names the branch.
    /// Prints nothing for an invalid session id, or when `agent_id` says a
    /// local agent compacted. Always exits 0.
    PreCompact,
    /// SessionStart hook, matched on `compact`. Reads the hook JSON on stdin
    /// for `session_id` and prints a SessionStart hook JSON whose
    /// `additionalContext` sends the session back to its skills, its koto
    /// session and its note, or a generic line with no usable entry. Prints
    /// nothing for an invalid session id, or when `agent_id` says a local
    /// agent compacted. Always exits 0.
    ReAnchor,
}

/// Entrypoint for `shirabe compaction`. Always returns `ExitCode::SUCCESS`.
pub fn run(command: &CompactionCommands) -> ExitCode {
    let input = read_stdin();
    let out = match command {
        CompactionCommands::PreCompact => pre_compact_output(&input),
        CompactionCommands::ReAnchor => re_anchor_output(&input),
    };
    if let Some(s) = out {
        println!("{s}");
    }
    ExitCode::SUCCESS
}

// --- grammars ----------------------------------------------------------------

static SID_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[A-Za-z0-9-]{1,64}$").unwrap());
static KOTO_SESSION_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$").unwrap());
static BRANCH_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[A-Za-z0-9._/-]{1,200}$").unwrap());
static PR_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^https://github\.com/[A-Za-z0-9][A-Za-z0-9._-]{0,99}/[A-Za-z0-9._-]{1,100}/pull/[0-9]{1,10}$")
        .unwrap()
});
static SKILL_NAME_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[a-z0-9][a-z0-9-]{0,63}(:[a-z0-9][a-z0-9-]{0,63})?$").unwrap());
// `#` is in the set for a dispatched worker's --issue=<owner>/<repo>#<n>;
// scripts/handoff-brief.sh writes the line with the same set.
static SKILL_ARG_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[A-Za-z0-9._/=:@+,#-]{1,200}$").unwrap());
static SKILL_PATH_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^/[A-Za-z0-9._/+@-]+/skills/[A-Za-z0-9._+@-]+/SKILL\.md$").unwrap()
});
/// koto's context key grammar: `/`-separated components, each starting with
/// a letter or digit.
static KOTO_KEY_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)*$").unwrap()
});
static RFC3339_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})$",
    )
    .unwrap()
});

fn valid_sid(sid: &str) -> bool {
    SID_RE.is_match(sid)
}

fn valid_branch(b: &str) -> bool {
    BRANCH_RE.is_match(b) && !b.contains("..") && !b.starts_with('-') && !b.starts_with('/')
}

/// A `SKILL.md` path: absolute, at most 512 bytes, no `..` component, and in
/// a plugin's layout, `<plugin root>/skills/<dir>/SKILL.md`.
fn valid_skill_path(p: &str) -> bool {
    p.len() <= 512 && SKILL_PATH_RE.is_match(p) && !p.split('/').any(|seg| seg == "..")
}

/// The plugin root of a valid `SKILL.md` path: everything before
/// `/skills/<dir>/SKILL.md`.
fn plugin_root(p: &str) -> Option<&str> {
    let rest = p.strip_suffix("/SKILL.md")?;
    let (rest, _dir) = rest.rsplit_once('/')?;
    let root = rest.strip_suffix("/skills")?;
    if root.is_empty() {
        None
    } else {
        Some(root)
    }
}

/// A character `has_bad_chars` in scripts/handoff-brief.sh refuses: a
/// control character (C0, DEL, C1), or a format character that hides or
/// reorders text (U+00AD, U+061C, U+200B-U+200F, U+2028-U+202E,
/// U+2060-U+2064, U+2066-U+2069, U+FEFF).
fn bad_char(c: char) -> bool {
    c.is_control()
        || matches!(
            c,
            '\u{ad}'
                | '\u{61c}'
                | '\u{200b}'..='\u{200f}'
                | '\u{2028}'..='\u{202e}'
                | '\u{2060}'..='\u{2064}'
                | '\u{2066}'..='\u{2069}'
                | '\u{feff}'
        )
}

/// A repository top-level: absolute, at most 512 bytes, and no control or
/// format character. `note` applies the same rule before it writes one.
fn valid_repo_path(p: &str) -> bool {
    p.starts_with('/') && p.len() <= 512 && !p.chars().any(bad_char)
}

fn valid_koto_key(k: &str) -> bool {
    k.len() <= 512 && KOTO_KEY_RE.is_match(k)
}

// --- the ledger entry ----------------------------------------------------------

/// One active skill: its name, the arguments it was invoked with, and the
/// path of its `SKILL.md`.
#[derive(Debug, Clone, PartialEq)]
pub struct Skill {
    pub name: String,
    pub args: Vec<String>,
    pub path: String,
}

/// A parsed, grammar-checked ledger entry, or the pointer the hooks derive
/// from koto when the session has none.
#[derive(Debug, Clone, PartialEq)]
pub struct Entry {
    pub koto_session: String,
    /// The note's key. A ledger entry always names one; a derived pointer
    /// names it only when koto lists the key for the run, and `None` means
    /// the run has no note to point at.
    pub note_key: Option<String>,
    pub branch: String,
    /// The repository top-level `note` ran in, when its line passed its
    /// grammar. A line that fails it is dropped here, not the entry: the
    /// branch is then read in the hook's working directory.
    pub repo: Option<String>,
    pub pr: Option<String>,
    pub skills: Vec<Skill>,
}

fn parse_skill(v: &str) -> Option<Skill> {
    let toks: Vec<&str> = v.split(' ').collect();
    if toks.len() < 2 || toks.iter().any(|t| t.is_empty()) {
        return None;
    }
    let name = toks[0];
    let path = toks[toks.len() - 1];
    let args = &toks[1..toks.len() - 1];
    if !SKILL_NAME_RE.is_match(name) || !valid_skill_path(path) {
        return None;
    }
    if !args.iter().all(|a| SKILL_ARG_RE.is_match(a)) {
        return None;
    }
    Some(Skill {
        name: name.to_string(),
        args: args.iter().map(|a| a.to_string()).collect(),
        path: path.to_string(),
    })
}

/// True when every skill of one plugin (the `<plugin>:` part of its name)
/// sits under one plugin root. A skill named without a plugin is checked for
/// its layout only.
fn one_root_per_plugin(skills: &[Skill]) -> bool {
    let mut seen: Vec<(&str, &str)> = Vec::new();
    for sk in skills {
        let root = match plugin_root(&sk.path) {
            Some(r) => r,
            None => return false,
        };
        let plugin = match sk.name.split_once(':') {
            Some((p, _)) => p,
            None => continue,
        };
        match seen.iter().find(|(p, _)| *p == plugin) {
            Some((_, r)) if *r != root => return false,
            Some(_) => {}
            None => seen.push((plugin, root)),
        }
    }
    true
}

/// Parse a ledger entry. Every field must pass its grammar, each of the four
/// single fields must appear exactly once, and the skills of one plugin must
/// share one plugin root; anything else is `None`. The `repo` line may appear
/// at most once; a value failing its grammar leaves `repo` empty and the
/// entry otherwise usable.
pub fn parse_entry(text: &str) -> Option<Entry> {
    let mut koto_session = None;
    let mut note_key = None;
    let mut branch = None;
    let mut repo_seen = false;
    let mut repo = None;
    let mut pr: Option<Option<String>> = None;
    let mut skills = Vec::new();
    for line in text.lines() {
        if line.is_empty() {
            continue;
        }
        let (k, v) = line.split_once(": ")?;
        match k {
            "koto_session" => {
                if koto_session.is_some() || !KOTO_SESSION_RE.is_match(v) {
                    return None;
                }
                koto_session = Some(v.to_string());
            }
            "note_key" => {
                if note_key.is_some() || v != NOTE_KEY {
                    return None;
                }
                note_key = Some(v.to_string());
            }
            "branch" => {
                if branch.is_some() || !valid_branch(v) {
                    return None;
                }
                branch = Some(v.to_string());
            }
            "repo" => {
                if repo_seen {
                    return None;
                }
                repo_seen = true;
                if valid_repo_path(v) {
                    repo = Some(v.to_string());
                }
            }
            "pr" => {
                if pr.is_some() {
                    return None;
                }
                if v == "none" {
                    pr = Some(None);
                } else if PR_RE.is_match(v) {
                    pr = Some(Some(v.to_string()));
                } else {
                    return None;
                }
            }
            "skill" => {
                if skills.len() >= MAX_SKILLS {
                    return None;
                }
                skills.push(parse_skill(v)?);
            }
            _ => return None,
        }
    }
    if !one_root_per_plugin(&skills) {
        return None;
    }
    Some(Entry {
        koto_session: koto_session?,
        note_key: Some(note_key?),
        branch: branch?,
        repo,
        pr: pr?,
        skills,
    })
}

/// The ledger directory: `$XDG_STATE_HOME/shirabe/compaction`, else
/// `$HOME/.local/state/shirabe/compaction`.
fn ledger_dir() -> Option<PathBuf> {
    let base = match std::env::var("XDG_STATE_HOME") {
        Ok(s) if !s.is_empty() => PathBuf::from(s),
        _ => {
            let home = std::env::var("HOME").ok().filter(|h| !h.is_empty())?;
            PathBuf::from(home).join(".local/state")
        }
    };
    Some(base.join("shirabe").join("compaction"))
}

/// Read the text of the entry `sid` in the ledger directory `dir`. The
/// directory is opened without following a link and must be a directory of
/// mode 0700; the entry is opened through that open directory, without
/// following a link and without waiting on a FIFO, and must be a regular file
/// of mode 0600. Anything else is `None`. The caller checks `sid` first, so
/// no name outside the directory is ever opened.
fn read_ledger_file(dir: &Path, sid: &str) -> Option<String> {
    use rustix::fs::{open, openat, Mode, OFlags};
    let dfd = open(
        dir,
        OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC,
        Mode::empty(),
    )
    .ok()?;
    let dfile = fs::File::from(dfd);
    let dmeta = dfile.metadata().ok()?;
    if !dmeta.is_dir() || dmeta.permissions().mode() & 0o7777 != 0o700 {
        return None;
    }
    // O_NONBLOCK keeps the open from waiting on a FIFO at the entry path; the
    // regular-file check after the open then refuses it. Reads from a regular
    // file are unaffected.
    let fd = openat(
        &dfile,
        sid,
        OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC,
        Mode::empty(),
    )
    .ok()?;
    let file = fs::File::from(fd);
    let meta = file.metadata().ok()?;
    if !meta.is_file() || meta.permissions().mode() & 0o7777 != 0o600 {
        return None;
    }
    let mut text = String::new();
    file.take(MAX_LEDGER_BYTES).read_to_string(&mut text).ok()?;
    Some(text)
}

/// Trust: where `KOTO_SESSION` is set, the entry must name that session.
fn trusted(entry: &Entry, koto_session_env: Option<&str>) -> bool {
    match koto_session_env {
        Some(ks) if !ks.is_empty() => ks == entry.koto_session,
        _ => true,
    }
}

/// The session's usable ledger entry, or `None`.
fn read_entry(sid: &str) -> Option<Entry> {
    if !valid_sid(sid) {
        return None;
    }
    let dir = ledger_dir()?;
    let entry = parse_entry(&read_ledger_file(&dir, sid)?)?;
    let ks = std::env::var("KOTO_SESSION").ok();
    if !trusted(&entry, ks.as_deref()) {
        return None;
    }
    Some(entry)
}

fn read_stdin() -> String {
    let mut s = String::new();
    let _ = std::io::stdin().take(1024 * 1024).read_to_string(&mut s);
    s
}

fn hook_sid(input: &str) -> Option<String> {
    let v: serde_json::Value = serde_json::from_str(input).ok()?;
    let sid = v.get("session_id")?.as_str()?;
    if valid_sid(sid) {
        Some(sid.to_string())
    } else {
        None
    }
}

/// Whose conversation a hook input says was compacted.
#[derive(Debug, PartialEq, Eq)]
enum Compacted {
    /// A local agent's: the text about the session's run isn't for it.
    Agent,
    /// The input doesn't say.
    Unsaid,
}

/// Reads who compacted from the hook input's `agent_id`. The harness's hook
/// documentation doesn't say that these two hooks get the field in an agent,
/// so an input without it isn't taken to mean the session.
fn who_compacted(input: &str) -> Compacted {
    let v: serde_json::Value = serde_json::from_str(input).unwrap_or_default();
    match v.get("agent_id") {
        Some(serde_json::Value::String(id)) if !id.is_empty() => Compacted::Agent,
        // Once recorded input shows that an agent's compaction carries the
        // id, `None` can mean the session, whose text needs no line.
        None => Compacted::Unsaid,
        Some(_) => Compacted::Unsaid,
    }
}

fn skill_label(s: &Skill) -> String {
    if s.args.is_empty() {
        s.name.clone()
    } else {
        format!("{} {}", s.name, s.args.join(" "))
    }
}

// --- running koto and git --------------------------------------------------------

/// A deadline shared by every call of one freshness read.
struct Budget {
    deadline: Instant,
}

impl Budget {
    fn new(total: Duration) -> Budget {
        Budget {
            deadline: Instant::now() + total,
        }
    }

    /// Run `prog` (found on `PATH`) with `args`, stdin closed and stderr
    /// dropped, and return its stdout when it exits 0 within its time.
    /// Anything else (it can't start, fails, runs too long, prints too much
    /// or prints something that isn't UTF-8) is `None`.
    fn run(&self, prog: &str, args: &[&str]) -> Option<String> {
        let left = self.deadline.checked_duration_since(Instant::now())?;
        run_tool(prog, args, left.min(CALL_TIMEOUT))
    }

    /// The time left before the deadline, zero once it has passed.
    fn remaining(&self) -> Duration {
        self.deadline.saturating_duration_since(Instant::now())
    }
}

fn run_tool(prog: &str, args: &[&str], timeout: Duration) -> Option<String> {
    let mut cmd = Command::new(prog);
    if prog == "git" {
        cmd.envs(GIT_ENV);
    }
    let mut child = cmd
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    let out = child.stdout.take()?;
    // A reader thread, so a child that fills the pipe never stalls the wait.
    // Its result comes back over a channel and the thread is never joined: a
    // grandchild that inherited the pipe can hold it open after the child
    // exits, and the call still ends by its deadline.
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let mut buf = Vec::new();
        let ok = out.take(MAX_TOOL_OUTPUT + 1).read_to_end(&mut buf).is_ok();
        let _ = tx.send((ok, buf));
    });
    let deadline = Instant::now() + timeout;
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) if Instant::now() < deadline => {
                std::thread::sleep(Duration::from_millis(5));
            }
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return None;
            }
        }
    };
    // The child has exited; its stdout is read to the end only if that
    // happens before the deadline.
    let left = deadline.saturating_duration_since(Instant::now());
    let (ok, buf) = rx.recv_timeout(left).ok()?;
    if !ok || !status.success() || buf.len() as u64 > MAX_TOOL_OUTPUT {
        return None;
    }
    String::from_utf8(buf).ok()
}

/// The current branch `git` reads in the working directory, when it passes
/// the branch grammar.
fn cwd_branch(budget: &Budget) -> Option<String> {
    branch_in(None, budget)
}

/// The current branch `git` reads in `dir` (`git -C <dir>`), or in the
/// working directory when `dir` is `None`, when it passes the branch
/// grammar.
fn branch_in(dir: Option<&str>, budget: &Budget) -> Option<String> {
    let mut args: Vec<&str> = GIT_SAFE.to_vec();
    if let Some(d) = dir {
        args.extend(["-C", d]);
    }
    args.extend(["symbolic-ref", "--quiet", "--short", "HEAD"]);
    let out = budget.run("git", &args)?;
    let b = out.trim_end_matches('\n');
    if valid_branch(b) {
        Some(b.to_string())
    } else {
        None
    }
}

/// The entry's repository, when it is still one: not a link, a directory,
/// and inside a git work tree by git's own answer. `None` when the entry
/// records none or it fails a check; the branch is then read in the hook's
/// working directory.
fn entry_repo<'a>(e: &'a Entry, budget: &Budget) -> Option<&'a str> {
    work_tree(e.repo.as_deref()?, budget)
}

/// `repo`, when it is a directory that is not a link and is inside a git
/// work tree by git's own answer.
fn work_tree<'a>(repo: &'a str, budget: &Budget) -> Option<&'a str> {
    let meta = fs::symlink_metadata(repo).ok()?;
    if meta.file_type().is_symlink() || !meta.is_dir() {
        return None;
    }
    let mut args: Vec<&str> = GIT_SAFE.to_vec();
    args.extend(["-C", repo, "rev-parse", "--is-inside-work-tree"]);
    let out = budget.run("git", &args)?;
    if out.trim_end_matches('\n') == "true" {
        Some(repo)
    } else {
        None
    }
}

/// The commit time, in seconds since the epoch, of the tip of
/// `refs/heads/<branch>` in `repo`, or in the working directory's repository
/// when `repo` is `None`.
fn branch_commit_secs(branch: &str, repo: Option<&str>, budget: &Budget) -> Option<i64> {
    if !valid_branch(branch) {
        return None;
    }
    let refname = format!("refs/heads/{branch}");
    let mut args: Vec<&str> = GIT_SAFE.to_vec();
    if let Some(r) = repo {
        args.extend(["-C", r]);
    }
    args.extend([
        "log",
        "-1",
        "--no-show-signature",
        "--format=%ct",
        &refname,
        "--",
    ]);
    let out = budget.run("git", &args)?;
    out.trim().parse::<i64>().ok()
}

// --- the run the session's anchor holds ---------------------------------------------

/// The koto sessions a `koto session hierarchy <anchor> --json` answer shows
/// alive and held by `anchor`, in the order it lists them: members of kind
/// `koto_session`, with `alive` true and a `joined_by` element whose `via`
/// is `held-by link`, whose `holder` is the member itself and whose `named`
/// is the anchor. The hierarchy spans every session joined to the anchor
/// by any route, so each condition matters: another anchor, a session held
/// by another anchor, or a link this one didn't make is not this session's
/// run. Each name must pass koto's session grammar. `None` when the answer
/// isn't JSON with a `members` array.
pub fn parse_hierarchy(json: &str, anchor: &str) -> Option<Vec<String>> {
    let v: serde_json::Value = serde_json::from_str(json).ok()?;
    let mut runs: Vec<String> = Vec::new();
    for m in v.get("members")?.as_array()? {
        let field = |k: &str| m.get(k).and_then(|x| x.as_str());
        let Some(name) = field("name") else {
            continue;
        };
        if field("kind") != Some("koto_session")
            || m.get("alive").and_then(|a| a.as_bool()) != Some(true)
            || !KOTO_SESSION_RE.is_match(name)
        {
            continue;
        }
        let held = m
            .get("joined_by")
            .and_then(|j| j.as_array())
            .is_some_and(|links| {
                links.iter().any(|l| {
                    let link = |k: &str| l.get(k).and_then(|x| x.as_str());
                    link("via") == Some("held-by link")
                        && link("holder") == Some(name)
                        && link("named") == Some(anchor)
                })
            });
        if held && !runs.iter().any(|r| r == name) {
            runs.push(name.to_string());
        }
    }
    Some(runs)
}

/// The one koto run the session's anchor, `anchor-<session id>`, holds.
/// None, several, or an answer that can't be read is `None`: the hooks
/// never pick between runs, so a wrong one is never named.
fn anchored_run(sid: &str, budget: &Budget) -> Option<String> {
    let anchor = format!("anchor-{sid}");
    let out = budget.run("koto", &["session", "hierarchy", &anchor, "--json"])?;
    match parse_hierarchy(&out, &anchor)?.as_slice() {
        [one] => Some(one.clone()),
        _ => None,
    }
}

/// The `to` of the latest directory change (`execution_dir_changed`, or
/// `execution_anchor_rebound` in an older log) in a run's log. Only those
/// events carry one.
fn rebound_to(log: &RunLog) -> Option<String> {
    log.events.iter().rev().find_map(|e| e.rebound_to.clone())
}

/// The directory a run's log says it executes in: the latest directory change when
/// there is one, else the header's `execution_dir`.
fn log_dir(log: &RunLog) -> Option<String> {
    rebound_to(log).or_else(|| log.execution_dir.clone())
}

/// The directory koto session `ks` runs in: the latest directory change in its event
/// log when there is one, else the header's `execution_dir`. It must pass
/// the repository path grammar and still be a work tree.
fn run_dir(ks: &str, budget: &Budget) -> Option<String> {
    let log = read_run_log(ks, budget.remaining())?;
    let dir = log_dir(&log)?;
    if !valid_repo_path(&dir) {
        return None;
    }
    work_tree(&dir, budget).map(str::to_string)
}

/// The pointer for a session with no usable ledger entry, derived from koto
/// alone: the one run its anchor holds, the directory that run executes in,
/// the branch read live there, and the run's compaction note only when koto
/// lists the key. It reads koto and git and nothing else, so it is the same
/// whether the ledger has no entry or an entry it refused. `None`, and so
/// the generic text, when any of it can't be read, or `KOTO_SESSION` is set
/// to another session.
fn derived_entry(sid: &str, budget: &Budget) -> Option<Entry> {
    let ks = anchored_run(sid, budget)?;
    if let Ok(env) = std::env::var("KOTO_SESSION") {
        if !env.is_empty() && env != ks {
            return None;
        }
    }
    let dir = run_dir(&ks, budget)?;
    let branch = branch_in(Some(&dir), budget)?;
    let has_note = budget
        .run("koto", &["context", "list", &ks])
        .and_then(|j| parse_key_list(&j))
        .is_some_and(|keys| keys.iter().any(|k| k == NOTE_KEY));
    Some(Entry {
        koto_session: ks,
        note_key: has_note.then(|| NOTE_KEY.to_string()),
        branch,
        repo: Some(dir),
        pr: None,
        skills: Vec::new(),
    })
}

// --- the stale flag ----------------------------------------------------------------

/// Whether the compaction note is behind the work.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Freshness {
    /// Nothing happened in the koto session after the note's last write, and
    /// the branch has no newer commit.
    Fresh,
    /// The koto session moved on after the note's last write, or the branch
    /// has a newer commit.
    Stale,
    /// A check couldn't be read, and no other check found the note stale.
    Unknown,
}

/// One write of a key, as `koto context history` prints it.
#[derive(Debug, Clone, PartialEq)]
struct KeyWrite {
    seq: u64,
    secs: i64,
    state: Option<String>,
}

/// Seconds since the epoch for an RFC 3339 UTC-or-offset timestamp, as koto
/// writes them (`2026-01-01T00:00:02.123Z`). Fractions are dropped.
fn rfc3339_secs(s: &str) -> Option<i64> {
    let c = RFC3339_RE.captures(s)?;
    let n = |i: usize| c.get(i).unwrap().as_str().parse::<i64>().ok();
    let (y, mo, d, h, mi, se) = (n(1)?, n(2)?, n(3)?, n(4)?, n(5)?, n(6)?);
    if !(1..=12).contains(&mo) || !(1..=31).contains(&d) || h > 23 || mi > 59 || se > 60 {
        return None;
    }
    // Days from the civil date (Howard Hinnant's algorithm).
    let yy = if mo <= 2 { y - 1 } else { y };
    let era = (if yy >= 0 { yy } else { yy - 399 }) / 400;
    let yoe = yy - era * 400;
    let mp = (mo + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    let mut secs = days * 86_400 + h * 3_600 + mi * 60 + se;
    let tz = c.get(8).unwrap().as_str();
    if tz != "Z" {
        let sign = if tz.starts_with('-') { -1 } else { 1 };
        let oh = tz[1..3].parse::<i64>().ok()?;
        let om = tz[4..6].parse::<i64>().ok()?;
        secs -= sign * (oh * 3_600 + om * 60);
    }
    Some(secs)
}

/// Every write in a `koto context history` answer, oldest first. `None` when
/// the answer isn't a JSON array of writes each with a seq and a timestamp.
fn parse_history(json: &str) -> Option<Vec<KeyWrite>> {
    let v: serde_json::Value = serde_json::from_str(json).ok()?;
    let mut writes = Vec::new();
    for w in v.as_array()? {
        writes.push(KeyWrite {
            seq: w.get("seq")?.as_u64()?,
            secs: rfc3339_secs(w.get("timestamp")?.as_str()?)?,
            state: w.get("state").and_then(|s| s.as_str()).map(str::to_string),
        });
    }
    Some(writes)
}

/// The latest write in a history: the one with the highest seq.
fn latest(writes: &[KeyWrite]) -> Option<&KeyWrite> {
    writes.iter().max_by_key(|w| w.seq)
}

fn parse_current_state(json: &str) -> Option<String> {
    let v: serde_json::Value = serde_json::from_str(json).ok()?;
    v.get("current_state")?.as_str().map(str::to_string)
}

fn parse_key_list(json: &str) -> Option<Vec<String>> {
    let v: serde_json::Value = serde_json::from_str(json).ok()?;
    v.as_array()?
        .iter()
        .map(|k| k.as_str().map(str::to_string))
        .collect()
}

/// Whether an event moved the work on. A read, an import and a key a cloud
/// sync copied in are not work; every other event is.
fn moves_work_on(event: &RunEvent) -> bool {
    match event.kind.as_str() {
        "context_read" | "session_imported" => false,
        "context_added" => event.writer.as_deref() != Some("sync"),
        _ => true,
    }
}

/// What a run's log says about a note last written at `note_seq`:
/// `Some(true)` when an event after it moved the work on, `Some(false)` when
/// the log holds events and none after the note did, and `None` when it
/// holds no event at all.
fn moved_on_after(log: &RunLog, note_seq: u64) -> Option<bool> {
    if log.events.is_empty() {
        return None;
    }
    let after_note = |e: &RunEvent| e.seq > note_seq && moves_work_on(e);
    Some(log.events.iter().any(after_note))
}

/// Judge the entry's note against its koto session and its branch. An entry
/// with no note has nothing to judge, so its freshness is unknown; callers
/// don't ask for one.
fn note_freshness(e: &Entry, budget: &Budget) -> Freshness {
    let ks = e.koto_session.as_str();
    let Some(note_key) = e.note_key.as_deref() else {
        return Freshness::Unknown;
    };
    let note = match budget
        .run("koto", &["context", "history", ks, note_key])
        .and_then(|j| parse_history(&j))
    {
        Some(h) => match latest(&h) {
            Some(w) => w.clone(),
            None => return Freshness::Unknown,
        },
        None => return Freshness::Unknown,
    };
    let mut unknown = false;

    // A transition after the note leaves the run in another state.
    if let Some(at_note) = &note.state {
        match budget
            .run("koto", &["status", ks])
            .and_then(|j| parse_current_state(&j))
        {
            Some(now) if &now != at_note => return Freshness::Stale,
            Some(_) => {}
            None => unknown = true,
        }
    }

    // A commit on the branch newer than the note's write, in the entry's
    // repository when it still is one.
    let repo = entry_repo(e, budget);
    match branch_commit_secs(&e.branch, repo, budget) {
        Some(ct) if ct > note.secs => return Freshness::Stale,
        Some(_) => {}
        None => unknown = true,
    }

    // Any event after the note that moved the work on, whatever its kind.
    let log = read_run_log(ks, budget.remaining());
    match log.as_ref().and_then(|l| moved_on_after(l, note.seq)) {
        Some(true) => return Freshness::Stale,
        Some(false) => {}
        None => unknown = true,
    }

    // A key written after the note.
    match budget
        .run("koto", &["context", "list", ks])
        .and_then(|j| parse_key_list(&j))
    {
        Some(keys) => {
            if keys.len() > MAX_KEYS_SCANNED {
                unknown = true;
            }
            for k in keys.iter().take(MAX_KEYS_SCANNED) {
                if k == note_key {
                    continue;
                }
                if !valid_koto_key(k) {
                    unknown = true;
                    continue;
                }
                match budget
                    .run("koto", &["context", "history", ks, k])
                    .and_then(|j| parse_history(&j))
                {
                    Some(h) => {
                        if latest(&h).is_some_and(|w| w.seq > note.seq) {
                            return Freshness::Stale;
                        }
                    }
                    None => unknown = true,
                }
            }
        }
        None => unknown = true,
    }

    if unknown {
        Freshness::Unknown
    } else {
        Freshness::Fresh
    }
}

/// The line the summary instruction gains for a stale note or one whose
/// freshness can't be read; none for a fresh note. It calls nothing the first
/// step: the re-anchor's step 1 is that.
pub fn freshness_line(f: Freshness) -> Option<&'static str> {
    match f {
        Freshness::Fresh => None,
        Freshness::Stale => Some(
            "The compaction note is stale: the koto session or the branch moved on after it was last written. After the compaction, the session rewrites the note once it has read it; say so in the summary.",
        ),
        Freshness::Unknown => Some(
            "Whether the compaction note is current could not be checked (koto or git could not be read). After the compaction, read the note and rewrite it if it is behind the work; say so in the summary.",
        ),
    }
}

/// The verdict the re-anchor opens with, for every freshness: the session
/// after a compaction hears it whichever it is.
pub fn re_anchor_verdict(f: Freshness) -> &'static str {
    match f {
        Freshness::Fresh => {
            "The compaction note is fresh: nothing in the koto session or on the branch came after its last write."
        }
        Freshness::Stale => {
            "The compaction note is stale: the koto session or the branch moved on after it was last written, so it is behind the work."
        }
        Freshness::Unknown => {
            "Whether the compaction note is current could not be checked (koto or git could not be read), so it may be behind the work."
        }
    }
}

/// The re-anchor step after reading the note, for a note that is stale or
/// may be; none for a fresh one.
pub fn re_anchor_rewrite_step(f: Freshness) -> Option<&'static str> {
    match f {
        Freshness::Fresh => None,
        Freshness::Stale => Some(
            "Rewrite the compaction note before any other work, with `handoff-brief.sh note` (scripts/handoff-brief.sh in the shirabe plugin), from where koto says the run stands.",
        ),
        Freshness::Unknown => Some(
            "If koto shows the run past what the note says, rewrite the note before any other work, with `handoff-brief.sh note` (scripts/handoff-brief.sh in the shirabe plugin).",
        ),
    }
}

// --- the outputs ---------------------------------------------------------------------

/// The summary instruction PreCompact prints, from a valid entry.
pub fn summary_instruction(e: &Entry) -> String {
    summary_with(e, None)
}

/// The summary instruction PreCompact prints from the pointer derived from
/// koto: the entry's lines, behind one saying where the run was found, with
/// the run's worktree among them.
pub fn derived_summary(e: &Entry) -> String {
    summary_with(e, Some(e.repo.as_deref().unwrap_or_default()))
}

fn summary_with(e: &Entry, worktree: Option<&str>) -> String {
    let mut s = String::new();
    s.push_str("When you write the summary of this session, carry the way back to its work.\n");
    if worktree.is_some() {
        s.push_str("No compaction ledger entry is recorded for this session; koto's held-by link from the session's anchor names the run below.\n");
    }
    s.push_str("Name each of these in the summary, exactly as written here:\n");
    s.push_str(&format!("- koto session: {}\n", e.koto_session));
    if let Some(w) = worktree {
        s.push_str(&format!("- worktree: {w}\n"));
    }
    s.push_str(&format!("- branch: {}\n", e.branch));
    s.push_str(&format!(
        "- pull request: {}\n",
        e.pr.as_deref().unwrap_or("none recorded")
    ));
    match &e.note_key {
        Some(k) => s.push_str(&format!(
            "- compaction note: key {} in koto session {}\n",
            k, e.koto_session
        )),
        None => s.push_str(&format!(
            "- compaction note: none recorded in koto session {}\n",
            e.koto_session
        )),
    }
    if !e.skills.is_empty() {
        s.push_str("- skills to re-read by path after the compaction, outermost first:\n");
        for sk in &e.skills {
            s.push_str(&format!("  - {} ({})\n", sk.path, skill_label(sk)));
        }
    }
    s.push_str("Keep verbatim any words the owner typed, and any ids and hashes still in play.");
    s
}

/// The summary instruction PreCompact prints when the session has no usable
/// ledger entry: no note is recorded, and the branch `git` read in the
/// hook's working directory, or a line saying it couldn't be read.
pub fn no_note_summary(branch: Option<&str>) -> String {
    let mut s = String::new();
    s.push_str("When you write the summary of this session, carry the way back to its work.\n");
    s.push_str("No compaction note is recorded for this session, so there is no recorded koto session, pull request or skill to name.\n");
    match branch {
        Some(b) => s.push_str(&format!(
            "Name this in the summary, exactly as written here:\n- branch: {b}\n"
        )),
        None => s.push_str(
            "The branch could not be read from git in this session's working directory.\n",
        ),
    }
    s.push_str("If the session was running a skill and a koto session, name both as the session knows them.\n");
    s.push_str("Keep verbatim any words the owner typed, and any ids and hashes still in play.");
    s
}

/// What every form of the re-anchor says right before its first step. A line
/// beside the summary can tell the session to resume its task directly, so
/// this says which comes first. The session can't see where the compaction was,
/// and calls made before it can stand after the summary, so this says that too.
/// Step 1 of every form is a call the session can make at once, since this names
/// it as the first one.
macro_rules! steps_first {
    () => {
        "Before doing anything else, do the steps below, in this order: step 1 is your first tool call. They come before the task the summary names, even if another line says to resume it directly or not to stop. Answering a waiting message is work too, so it comes after them. Calls already shown after the summary may have been made before the compaction: don't repeat that work, and don't count it as doing these steps. Do them without announcing them.\n"
    };
}

/// The re-anchor text the SessionStart hook carries, from a valid entry and
/// its note's freshness.
pub fn re_anchor_text(e: &Entry, f: Freshness) -> String {
    let mut s = format!(
        "This session was just compacted. {} {}",
        re_anchor_verdict(f),
        steps_first!()
    );
    let mut n = 1;
    for sk in &e.skills {
        s.push_str(&format!(
            "{n}. Read {} again: it is the instructions of the skill you were running ({}).\n",
            sk.path,
            skill_label(sk)
        ));
        n += 1;
    }
    s.push_str(&format!(
        "{n}. Run `koto status {}` to see where that run stands.\n",
        e.koto_session
    ));
    re_anchor_tail(&mut s, e, Some(f), n + 1);
    s
}

/// The re-anchor text from the pointer derived from koto, with the note's
/// freshness when the run has a note (`None` when it has none). It names
/// the run, its worktree and the branch read there, and no skill: koto
/// records none, so the session works the skill out from the run.
pub fn derived_re_anchor_text(e: &Entry, f: Option<Freshness>) -> String {
    let mut s = format!(
        "This session was just compacted. No compaction ledger entry is recorded for it; koto's held-by link from the session's anchor names its run, koto session {}, in worktree {}. {} {}",
        e.koto_session,
        e.repo.as_deref().unwrap_or_default(),
        match f {
            Some(f) => re_anchor_verdict(f),
            None => "That run has no compaction note recorded.",
        },
        steps_first!()
    );
    s.push_str(&format!(
        "1. In that worktree, run `koto status {}` to see where the run stands.\n",
        e.koto_session
    ));
    s.push_str("2. Work out the skill that run belongs to from its directive and its session name's prefix (`deliver-` is shirabe:deliver, `scope-` is shirabe:scope, `coordinate-` is shirabe:coordinate), and read that skill's SKILL.md again.\n");
    re_anchor_tail(&mut s, e, f, 3);
    s
}

/// The steps from the note on, numbered from `n`, and the closing line.
fn re_anchor_tail(s: &mut String, e: &Entry, f: Option<Freshness>, mut n: usize) {
    if let Some(k) = &e.note_key {
        s.push_str(&format!(
            "{n}. Read your compaction note, key {}, with `handoff-brief.sh read --note --session {}` (scripts/handoff-brief.sh in the shirabe plugin), which prints it as data.\n",
            k, e.koto_session
        ));
        if let Some(step) = f.and_then(re_anchor_rewrite_step) {
            n += 1;
            s.push_str(&format!("{n}. {step}\n"));
        }
    }
    s.push_str(&format!(
        "Then carry on from where koto says the run stands, on branch {}",
        e.branch
    ));
    if let Some(pr) = &e.pr {
        s.push_str(&format!(" (pull request {pr})"));
    }
    s.push('.');
}

/// The three steps both fixed re-anchor texts give: they name nothing read
/// from anywhere.
macro_rules! generic_steps {
    () => {
        "1. In your worktree, run `koto status` on your koto session to see where the run stands. `koto workflows` lists the sessions there: with several, take the one the summary names; with none, go on to the skill you were running, if any.\n\
2. Work out the skill you were running from that koto session's name prefix (`deliver-` is shirabe:deliver, `scope-` is shirabe:scope, `coordinate-` is shirabe:coordinate), and read that skill's SKILL.md again.\n\
3. Read your compaction note with `handoff-brief.sh read --note --session <koto session>` (scripts/handoff-brief.sh in the shirabe plugin), which prints it as data.\n"
    };
}

/// The line the fixed re-anchor texts end on.
macro_rules! generic_carry_on {
    () => {
        "Then carry on from where koto says the run stands."
    };
}

/// The opening of the re-anchor for an entry too long to show.
macro_rules! over_cap_head {
    () => {
        "This session was just compacted. Its compaction ledger entry is recorded but too long to show here."
    };
}

/// The re-anchor text for a session with no usable ledger entry. Fixed text:
/// it names nothing read from anywhere.
pub const GENERIC_RE_ANCHOR: &str = concat!(
    "This session was just compacted, and no compaction note is recorded for it. ",
    steps_first!(),
    generic_steps!(),
    generic_carry_on!()
);

/// The re-anchor text for a usable entry whose block would reach the cap,
/// with no freshness verdict: the generic steps behind a line saying the
/// entry was too long. Fixed text; `over_cap_re_anchor` adds the verdict.
pub const OVER_CAP_RE_ANCHOR: &str = concat!(
    over_cap_head!(),
    " ",
    steps_first!(),
    generic_steps!(),
    generic_carry_on!()
);

/// The re-anchor text for a usable entry whose block would reach the cap:
/// the generic steps behind a line saying the entry was too long, with the
/// note's freshness verdict and, for a note that is stale or may be, the
/// rewrite step. It names nothing read from the entry.
pub fn over_cap_re_anchor(f: Freshness) -> String {
    let mut s = format!(
        "{} {} {}{}",
        over_cap_head!(),
        re_anchor_verdict(f),
        steps_first!(),
        generic_steps!()
    );
    if let Some(step) = re_anchor_rewrite_step(f) {
        s.push_str(&format!("4. {step}\n"));
    }
    s.push_str(generic_carry_on!());
    s
}

/// The line in front of `pre-compact`'s text when the input doesn't say who
/// compacted.
const PRE_COMPACT_FOR: &str =
    "This instruction is only for the session itself, the one that holds \
the koto run if there is one. If the conversation being summarized is a local agent's (a \
subagent's), ignore everything below: name none of it in the summary, and run no koto command \
because of it.\n";

/// The line in front of `re-anchor`'s text when the input doesn't say who
/// compacted.
const RE_ANCHOR_FOR: &str =
    "This text is only for the session itself, the one that holds the koto \
run if there is one. If you are a local agent (a subagent), ignore everything below, even where it \
says to come first: run no koto command because of it, and go on with your own task.\n";

/// `text` behind `line`, or `text` alone where the two together would reach
/// the cap. The harness cuts what is over it, so the line would cost the
/// session the end of its text for the sake of a warning to an agent. A
/// `pre-compact` text that is over the cap by itself is cut either way; it
/// gets no line, so that the cut takes no more of it.
fn for_whom(line: &str, text: String) -> String {
    if line.chars().count() + text.chars().count() >= CONTEXT_CAP {
        return text;
    }
    format!("{line}{text}")
}

/// `pre-compact`'s stdout for a hook input, or `None` for no output.
pub fn pre_compact_output(input: &str) -> Option<String> {
    match who_compacted(input) {
        Compacted::Agent => None,
        Compacted::Unsaid => Some(for_whom(PRE_COMPACT_FOR, pre_compact_text(input)?)),
    }
}

/// `re-anchor`'s stdout for a hook input, or `None` for no output.
pub fn re_anchor_output(input: &str) -> Option<String> {
    match who_compacted(input) {
        Compacted::Agent => None,
        Compacted::Unsaid => context_json(&for_whom(RE_ANCHOR_FOR, re_anchor_context(input)?)),
    }
}

/// `pre-compact`'s text for the session a hook input names, or `None` when
/// it names none.
fn pre_compact_text(input: &str) -> Option<String> {
    let sid = hook_sid(input)?;
    let budget = Budget::new(FRESHNESS_BUDGET);
    match read_entry(&sid) {
        Some(e) => {
            let mut s = summary_instruction(&e);
            if let Some(line) = freshness_line(note_freshness(&e, &budget)) {
                s.push('\n');
                s.push_str(line);
            }
            Some(s)
        }
        None => match derived_entry(&sid, &budget) {
            Some(e) => {
                let mut s = derived_summary(&e);
                if e.note_key.is_some() {
                    if let Some(line) = freshness_line(note_freshness(&e, &budget)) {
                        s.push('\n');
                        s.push_str(line);
                    }
                }
                Some(s)
            }
            None => Some(no_note_summary(cwd_branch(&budget).as_deref())),
        },
    }
}

/// `re-anchor`'s text for the session a hook input names, always under the
/// cap, or `None` when it names none. With an entry it judges the note's
/// freshness, under the same time budget as `pre-compact`, and carries the
/// verdict. An entry whose block would reach the cap gets the generic steps
/// behind a line saying so, still with the verdict. With no usable entry it
/// looks for the run the session's anchor holds, under the same budget, and
/// names it; failing that, the generic line.
fn re_anchor_context(input: &str) -> Option<String> {
    let sid = hook_sid(input)?;
    let budget = Budget::new(FRESHNESS_BUDGET);
    match read_entry(&sid) {
        Some(e) => {
            let f = note_freshness(&e, &budget);
            under_cap(re_anchor_text(&e, f))
                .or_else(|| under_cap(over_cap_re_anchor(f)))
                .or_else(|| under_cap(OVER_CAP_RE_ANCHOR.to_string()))
        }
        None => match derived_entry(&sid, &budget) {
            Some(e) => {
                let f = e.note_key.is_some().then(|| note_freshness(&e, &budget));
                under_cap(derived_re_anchor_text(&e, f))
                    .or_else(|| under_cap(GENERIC_RE_ANCHOR.to_string()))
            }
            None => under_cap(GENERIC_RE_ANCHOR.to_string()),
        },
    }
}

/// `text`, withheld (`None`) rather than truncated when it would reach the
/// 10,000-character cap.
fn under_cap(text: String) -> Option<String> {
    (text.chars().count() < CONTEXT_CAP).then_some(text)
}

/// A SessionStart hook JSON carrying `text` as `additionalContext`.
fn context_json(text: &str) -> Option<String> {
    let value = serde_json::json!({
        "hookSpecificOutput": {
            "hookEventName": "SessionStart",
            "additionalContext": text,
        }
    });
    serde_json::to_string(&value).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    const GOOD: &str = "koto_session: probe-run\n\
note_key: compaction/note.md\n\
branch: session/abc123\n\
pr: https://github.com/acme/widgets/pull/42\n\
skill: shirabe:deliver handoff-brief --no-merge /opt/plugins/shirabe/0.50.0/skills/deliver/SKILL.md\n\
skill: shirabe:scope handoff-brief /opt/plugins/shirabe/0.50.0/skills/scope/SKILL.md\n";

    #[test]
    fn parses_a_good_entry() {
        let e = parse_entry(GOOD).expect("parses");
        assert_eq!(e.koto_session, "probe-run");
        assert_eq!(
            e.pr.as_deref(),
            Some("https://github.com/acme/widgets/pull/42")
        );
        assert_eq!(e.skills.len(), 2);
        assert_eq!(e.skills[0].name, "shirabe:deliver");
        assert_eq!(e.skills[0].args, vec!["handoff-brief", "--no-merge"]);
        assert!(e.skills[1].path.ends_with("/scope/SKILL.md"));
    }

    #[test]
    fn reads_a_dispatched_workers_issue_argument() {
        // The line a coordinator's /deliver worker records: its topic, the
        // fleet id and the held issue, as dispatch-worker.sh writes them.
        let t = GOOD.replace(
            "shirabe:deliver handoff-brief --no-merge",
            "shirabe:deliver milestone-12 --fleet=0123456789abcdef0123456789abcdef --issue=acme/widgets#12",
        );
        let e = parse_entry(&t).expect("parses");
        assert_eq!(
            e.skills[0].args,
            vec![
                "milestone-12",
                "--fleet=0123456789abcdef0123456789abcdef",
                "--issue=acme/widgets#12"
            ]
        );
        let bad = GOOD.replace("--no-merge", "--issue=acme/widgets#12;id");
        assert!(parse_entry(&bad).is_none());
    }

    #[test]
    fn pr_none_is_accepted() {
        let t = GOOD.replace("pr: https://github.com/acme/widgets/pull/42", "pr: none");
        assert_eq!(parse_entry(&t).unwrap().pr, None);
    }

    #[test]
    fn refuses_bad_fields() {
        for (from, to) in [
            ("koto_session: probe-run", "koto_session: ../x"),
            ("note_key: compaction/note.md", "note_key: brief/x.md"),
            ("branch: session/abc123", "branch: a..b"),
            (
                "pr: https://github.com/acme/widgets/pull/42",
                "pr: http://evil/pull/1",
            ),
            (
                "/opt/plugins/shirabe/0.50.0/skills/scope/SKILL.md",
                "/opt/../etc/SKILL.md",
            ),
            (
                "/opt/plugins/shirabe/0.50.0/skills/scope/SKILL.md",
                "relative/SKILL.md",
            ),
            ("shirabe:scope handoff-brief", "shirabe:scope $(id)"),
        ] {
            let t = GOOD.replace(from, to);
            assert!(parse_entry(&t).is_none(), "accepted {to}");
        }
    }

    #[test]
    fn refuses_duplicate_and_unknown_keys() {
        assert!(parse_entry(&format!("{GOOD}branch: other\n")).is_none());
        assert!(parse_entry(&format!("{GOOD}extra: x\n")).is_none());
        assert!(parse_entry("koto_session: a\n").is_none());
    }

    #[test]
    fn skill_path_length_is_capped_at_512() {
        let at = format!("/{}/skills/x/SKILL.md", "p".repeat(512 - 19));
        assert_eq!(at.len(), 512);
        assert!(valid_skill_path(&at));
        let over = format!("/{}/skills/x/SKILL.md", "p".repeat(512 - 18));
        assert!(!valid_skill_path(&over));
    }

    #[test]
    fn sid_grammar() {
        assert!(valid_sid("4f08fec0-0720-4fdd-ab29-5f0583eb2031"));
        for bad in ["", "a/b", "..", "a\nb", "a.b", &"x".repeat(65)] {
            assert!(!valid_sid(bad), "accepted {bad:?}");
        }
    }

    #[test]
    fn summary_names_everything_and_inlines_nothing() {
        let e = parse_entry(GOOD).unwrap();
        let s = summary_instruction(&e);
        for want in [
            "probe-run",
            "session/abc123",
            "https://github.com/acme/widgets/pull/42",
            "compaction/note.md",
            "/opt/plugins/shirabe/0.50.0/skills/deliver/SKILL.md",
            "verbatim",
        ] {
            assert!(s.contains(want), "missing {want}");
        }
    }

    #[test]
    fn re_anchor_orders_skills_then_status_then_note() {
        let e = parse_entry(GOOD).unwrap();
        for f in [Freshness::Fresh, Freshness::Stale, Freshness::Unknown] {
            let t = re_anchor_text(&e, f);
            let deliver = t.find("skills/deliver/SKILL.md").unwrap();
            let scope = t.find("skills/scope/SKILL.md").unwrap();
            let status = t.find("koto status probe-run").unwrap();
            let note = t
                .find("handoff-brief.sh read --note --session probe-run")
                .unwrap();
            assert!(deliver < scope && scope < status && status < note);
            assert!(t.chars().count() < CONTEXT_CAP);
        }
    }

    #[test]
    fn re_anchor_opens_with_the_verdict_and_puts_a_rewrite_after_the_note() {
        let e = parse_entry(GOOD).unwrap();
        for f in [Freshness::Fresh, Freshness::Stale, Freshness::Unknown] {
            let t = re_anchor_text(&e, f);
            let verdict = re_anchor_verdict(f);
            assert!(t.starts_with(&format!(
                "This session was just compacted. {verdict} Before"
            )));
            let note = t.find("handoff-brief.sh read --note").unwrap();
            let carry_on = t.find("Then carry on").unwrap();
            match re_anchor_rewrite_step(f) {
                Some(step) => {
                    // Numbered after the note's step: two skills, status,
                    // note, then the rewrite.
                    let at = t.find(&format!("5. {step}\n")).expect("rewrite step");
                    assert!(note < at && at < carry_on);
                }
                None => assert!(!t.contains("handoff-brief.sh note")),
            }
        }
    }

    #[test]
    fn the_re_anchor_verdicts() {
        let fresh = re_anchor_verdict(Freshness::Fresh);
        let stale = re_anchor_verdict(Freshness::Stale);
        let unknown = re_anchor_verdict(Freshness::Unknown);
        assert!(fresh.contains("is fresh") && !fresh.contains("stale"));
        assert!(stale.contains("is stale") && !stale.contains("fresh"));
        assert!(unknown.contains("could not be checked"));
        assert!(!unknown.contains("is fresh") && !unknown.contains("is stale"));
        for v in [fresh, stale, unknown] {
            assert!(!v.contains('\n'));
        }
        assert_eq!(re_anchor_rewrite_step(Freshness::Fresh), None);
        let stale_step = re_anchor_rewrite_step(Freshness::Stale).unwrap();
        assert!(stale_step.starts_with("Rewrite the compaction note before any other work"));
        let unknown_step = re_anchor_rewrite_step(Freshness::Unknown).unwrap();
        assert!(unknown_step.contains("before any other work"));
        for s in [stale_step, unknown_step] {
            assert!(s.contains("`handoff-brief.sh note`") && !s.contains('\n'));
        }
    }

    #[test]
    fn the_over_cap_re_anchor_carries_the_verdict() {
        for f in [Freshness::Fresh, Freshness::Stale, Freshness::Unknown] {
            let t = over_cap_re_anchor(f);
            assert!(t.contains("too long to show"));
            assert!(t.contains(re_anchor_verdict(f)));
            assert!(t.contains("handoff-brief.sh read --note --session"));
            assert!(!t.contains("no compaction note is recorded"));
            assert!(t.ends_with("Then carry on from where koto says the run stands."));
            assert_eq!(
                t.contains("4. "),
                re_anchor_rewrite_step(f).is_some(),
                "{t}"
            );
            assert!(t.chars().count() < CONTEXT_CAP);
        }
    }

    /// One event of a run's log, with no writer and no rebind.
    fn run_event(seq: u64, kind: &str) -> RunEvent {
        RunEvent {
            seq,
            kind: kind.to_string(),
            writer: None,
            rebound_to: None,
        }
    }

    /// A `context_added` event by `writer`.
    fn added_by(seq: u64, writer: &str) -> RunEvent {
        RunEvent {
            writer: Some(writer.to_string()),
            ..run_event(seq, "context_added")
        }
    }

    /// A run's log holding `events`, with no `execution_dir`.
    fn log_of(events: &[RunEvent]) -> RunLog {
        RunLog {
            execution_dir: None,
            events: events.to_vec(),
        }
    }

    #[test]
    fn a_run_log_sees_an_event_that_moved_the_work_on() {
        let note = run_event(5, "context_added");
        let evidence = run_event(6, "evidence_submitted");
        let read = run_event(6, "context_read");
        let import = run_event(7, "session_imported");
        let sync = added_by(8, "sync");
        let agent = added_by(8, "agent");
        let unrecorded = run_event(8, "context_added");
        assert_eq!(
            moved_on_after(&log_of(std::slice::from_ref(&note)), 5),
            Some(false)
        );
        assert_eq!(
            moved_on_after(&log_of(&[note.clone(), evidence.clone()]), 5),
            Some(true)
        );
        assert_eq!(
            moved_on_after(&log_of(&[note.clone(), read.clone(), import, sync]), 5),
            Some(false)
        );
        assert_eq!(
            moved_on_after(&log_of(&[note.clone(), read.clone(), agent]), 5),
            Some(true)
        );
        // A key whose writer the log doesn't record is work.
        assert_eq!(
            moved_on_after(&log_of(&[note, read, unrecorded]), 5),
            Some(true)
        );
        // An event at the note's own seq or before it never counts.
        assert_eq!(moved_on_after(&log_of(&[evidence]), 6), Some(false));
        // No event at all can't tell.
        assert_eq!(moved_on_after(&log_of(&[]), 5), None);
    }

    #[test]
    fn the_whole_log_is_read_however_far_past_the_note_it_runs() {
        let mut events = vec![run_event(5, "context_added")];
        events.extend((6..=4000).map(|seq| run_event(seq, "context_read")));
        // Reads long after the note leave it current: every event is there,
        // so nothing between is missed.
        assert_eq!(moved_on_after(&log_of(&events), 5), Some(false));
        // Work anywhere after the note is enough.
        events.push(run_event(4001, "decision_recorded"));
        assert_eq!(moved_on_after(&log_of(&events), 5), Some(true));
    }

    fn entry_with(skills: usize, arg_len: usize, args: usize) -> Entry {
        let path = format!("/{}/skills/n/SKILL.md", "p".repeat(470));
        let argv = vec!["a".repeat(arg_len); args].join(" ");
        let mut t =
            String::from("koto_session: k\nnote_key: compaction/note.md\nbranch: b\npr: none\n");
        for _ in 0..skills {
            t.push_str(&format!("skill: n {argv} {path}\n"));
        }
        parse_entry(&t).unwrap()
    }

    #[test]
    fn who_compacted_is_an_agent_only_on_a_non_empty_id() {
        // Made-up inputs, as in tests/compaction.rs.
        for (input, who) in [
            (r#"{"agent_id":"a1b2c3d4"}"#, Compacted::Agent),
            (r#"{"session_id":"abc-1"}"#, Compacted::Unsaid),
            (r#"{"agent_id":""}"#, Compacted::Unsaid),
            (r#"{"agent_id":7}"#, Compacted::Unsaid),
            (r#"{"agent_type":"reviewer"}"#, Compacted::Unsaid),
            ("not json", Compacted::Unsaid),
        ] {
            assert_eq!(who_compacted(input), who, "{input}");
        }
    }

    #[test]
    fn re_anchor_json_is_hook_shaped() {
        let e = parse_entry(GOOD).unwrap();
        let j: serde_json::Value =
            serde_json::from_str(&context_json(&re_anchor_text(&e, Freshness::Fresh)).unwrap())
                .unwrap();
        assert_eq!(j["hookSpecificOutput"]["hookEventName"], "SessionStart");
        assert!(j["hookSpecificOutput"]["additionalContext"]
            .as_str()
            .unwrap()
            .contains("koto status probe-run"));
    }

    /// `t` says once that its steps come first, right before step 1.
    fn assert_steps_first(t: &str) {
        assert_eq!(
            t.matches(concat!(steps_first!(), "1. ")).count(),
            1,
            "the steps don't come first: {t}"
        );
    }

    #[test]
    fn every_re_anchor_form_says_its_steps_come_first() {
        let e = parse_entry(GOOD).unwrap();
        assert_steps_first(GENERIC_RE_ANCHOR);
        assert_steps_first(OVER_CAP_RE_ANCHOR);
        assert_steps_first(&derived_re_anchor_text(&e, None));
        for f in [Freshness::Fresh, Freshness::Stale, Freshness::Unknown] {
            assert_steps_first(&re_anchor_text(&e, f));
            assert_steps_first(&derived_re_anchor_text(&e, Some(f)));
            assert_steps_first(&over_cap_re_anchor(f));
        }
    }

    /// `MAX_ENTRY_BYTES` in scripts/handoff-brief.sh: the largest entry `note`
    /// writes.
    const WRITER_MAX_ENTRY_BYTES: usize = 8192;

    #[test]
    fn the_largest_entry_the_writer_allows_fits_the_cap() {
        // What the text adds to an entry is largest with every skill line in
        // use, the longest koto session name (the text gives it twice) and a
        // pull request.
        let head = format!(
            "koto_session: {}\nnote_key: compaction/note.md\nbranch: b\npr: https://github.com/o/r/pull/1\n",
            "k".repeat(128)
        );
        let short = head + &"skill: n /p/skills/n/SKILL.md\n".repeat(MAX_SKILLS);
        // One long argument list fills the entry to the writer's limit.
        let mut args = "a".repeat(WRITER_MAX_ENTRY_BYTES - short.len() - 1);
        for i in (100..args.len() - 1).step_by(100) {
            args.replace_range(i..=i, " ");
        }
        let entry = short.replacen("skill: n ", &format!("skill: n {args} "), 1);
        assert_eq!(entry.len(), WRITER_MAX_ENTRY_BYTES);
        let e = parse_entry(&entry).unwrap();
        let longest = [Freshness::Fresh, Freshness::Stale, Freshness::Unknown]
            .into_iter()
            .map(|f| re_anchor_text(&e, f).chars().count())
            .max()
            .unwrap();
        assert!(longest < CONTEXT_CAP, "{longest}");
        // Longer wording is fine while the text stays under the cap: change
        // the number, so the room it takes is seen.
        assert_eq!(longest, 9_855);
    }

    #[test]
    fn re_anchor_is_withheld_at_the_cap_not_truncated() {
        // Eight skills with long paths and short arguments fit.
        for f in [Freshness::Fresh, Freshness::Stale, Freshness::Unknown] {
            let fits = entry_with(MAX_SKILLS, 20, 3);
            assert!(under_cap(re_anchor_text(&fits, f)).is_some());
            // Eight skills each carrying 4,000 characters of arguments don't.
            let over = entry_with(MAX_SKILLS, 200, 20);
            assert!(re_anchor_text(&over, f).chars().count() >= CONTEXT_CAP);
            assert!(under_cap(re_anchor_text(&over, f)).is_none());
        }
    }

    #[test]
    fn more_than_max_skills_is_refused() {
        let mut t =
            String::from("koto_session: k\nnote_key: compaction/note.md\nbranch: b\npr: none\n");
        for _ in 0..=MAX_SKILLS {
            t.push_str("skill: n /a/skills/n/SKILL.md\n");
        }
        assert!(parse_entry(&t).is_none());
    }

    #[test]
    fn bad_hook_input_gives_no_sid() {
        assert!(hook_sid("not json").is_none());
        assert!(hook_sid(r#"{"session_id":"../../etc"}"#).is_none());
        assert!(hook_sid(r#"{"session_id":"a\nb"}"#).is_none());
        assert_eq!(
            hook_sid(r#"{"session_id":"abc-1"}"#).as_deref(),
            Some("abc-1")
        );
    }

    #[test]
    fn max_skills_exactly_is_accepted() {
        let mut t =
            String::from("koto_session: k\nnote_key: compaction/note.md\nbranch: b\npr: none\n");
        for _ in 0..MAX_SKILLS {
            t.push_str("skill: n /a/skills/n/SKILL.md\n");
        }
        assert_eq!(parse_entry(&t).unwrap().skills.len(), MAX_SKILLS);
    }

    #[test]
    fn a_skill_path_outside_a_plugin_root_is_refused() {
        // Not in a plugin's layout: no skills/<dir>/ above SKILL.md.
        for bad in [
            "/opt/plugins/shirabe/0.50.0/deliver/SKILL.md",
            "/skills/deliver/SKILL.md",
            "/opt/plugins/shirabe/0.50.0/skills/SKILL.md",
        ] {
            let t = GOOD.replace("/opt/plugins/shirabe/0.50.0/skills/deliver/SKILL.md", bad);
            assert!(parse_entry(&t).is_none(), "accepted {bad}");
        }
        // Two skills of one plugin under two roots.
        let t = GOOD.replace(
            "/opt/plugins/shirabe/0.50.0/skills/scope/SKILL.md",
            "/tmp/elsewhere/skills/scope/SKILL.md",
        );
        assert!(parse_entry(&t).is_none());
    }

    #[test]
    fn skills_of_different_plugins_may_have_different_roots() {
        let t = GOOD.replace(
            "skill: shirabe:scope handoff-brief /opt/plugins/shirabe/0.50.0/skills/scope/SKILL.md",
            "skill: other:tool /opt/plugins/other/1.0.0/skills/tool/SKILL.md\nskill: bare /home/u/.claude/skills/bare/SKILL.md",
        );
        let e = parse_entry(&t).expect("parses");
        assert_eq!(e.skills.len(), 3);
        assert_eq!(
            plugin_root(&e.skills[1].path),
            Some("/opt/plugins/other/1.0.0")
        );
    }

    #[test]
    fn a_branch_with_a_control_character_is_refused() {
        for bad in ["session/a\u{7}b", "session/a\tb", "session/a\u{1b}[0m"] {
            let t = GOOD.replace("branch: session/abc123", &format!("branch: {bad}"));
            assert!(parse_entry(&t).is_none(), "accepted {bad:?}");
        }
    }

    #[test]
    fn koto_session_must_match_where_set() {
        let e = parse_entry(GOOD).unwrap();
        assert!(trusted(&e, None));
        assert!(trusted(&e, Some("")));
        assert!(trusted(&e, Some("probe-run")));
        assert!(!trusted(&e, Some("someone-else")));
    }

    #[test]
    fn rfc3339_to_epoch_seconds() {
        assert_eq!(rfc3339_secs("1970-01-01T00:00:00Z"), Some(0));
        assert_eq!(rfc3339_secs("2026-01-01T00:00:02Z"), Some(1_767_225_602));
        assert_eq!(
            rfc3339_secs("2026-01-01T00:00:02.999Z"),
            Some(1_767_225_602)
        );
        assert_eq!(rfc3339_secs("2024-02-29T12:00:00Z"), Some(1_709_208_000));
        assert_eq!(
            rfc3339_secs("2026-01-01T02:00:02+02:00"),
            Some(1_767_225_602)
        );
        assert_eq!(
            rfc3339_secs("2025-12-31T23:00:02-01:00"),
            Some(1_767_225_602)
        );
        for bad in [
            "",
            "2026-01-01",
            "2026-13-01T00:00:00Z",
            "2026-01-01T24:00:00Z",
            "2026-01-01 00:00:00Z",
            "2026-01-01T00:00:00",
        ] {
            assert_eq!(rfc3339_secs(bad), None, "parsed {bad:?}");
        }
    }

    #[test]
    fn history_parses_and_the_latest_is_the_highest_seq() {
        let h = parse_history(
            r#"[{"seq":3,"timestamp":"2026-01-01T00:00:02.000Z","writer":"agent","hash":"h","size":1,"state":"work"},
                {"seq":9,"timestamp":"2026-01-01T00:01:00.000Z","writer":"agent","hash":"h","size":1,"state":null}]"#,
        )
        .unwrap();
        let w = latest(&h).unwrap();
        assert_eq!(w.seq, 9);
        assert_eq!(w.secs, 1_767_225_660);
        assert_eq!(w.state, None);
        assert_eq!(h[0].state.as_deref(), Some("work"));
        assert!(latest(&parse_history("[]").unwrap()).is_none());
        for bad in [
            "",
            "{}",
            r#"[{"seq":"x","timestamp":"2026-01-01T00:00:02Z"}]"#,
            r#"[{"seq":1}]"#,
            r#"[{"seq":1,"timestamp":"yesterday"}]"#,
        ] {
            assert!(parse_history(bad).is_none(), "parsed {bad:?}");
        }
    }

    #[test]
    fn status_and_list_parse() {
        assert_eq!(
            parse_current_state(r#"{"current_state":"work","is_terminal":false}"#).as_deref(),
            Some("work")
        );
        assert!(parse_current_state(r#"{"current_state":null}"#).is_none());
        assert!(parse_current_state("not json").is_none());
        assert_eq!(
            parse_key_list(r#"["a","b/c"]"#).unwrap(),
            vec!["a".to_string(), "b/c".to_string()]
        );
        assert!(parse_key_list(r#"["a",1]"#).is_none());
    }

    #[test]
    fn the_hierarchy_keeps_only_live_runs_the_anchor_holds() {
        let a = "anchor-s1";
        let held = |h: &str, n: &str| serde_json::json!([{"holder": h, "named": n, "target": n, "via": "held-by link"}]);
        let m = |kind: &str, name: &str, alive: bool, links: serde_json::Value| serde_json::json!({"kind": kind, "name": name, "alive": alive, "joined_by": links});
        let json = serde_json::json!({"session": a, "members": [
            m("anchor", a, true, serde_json::json!([])),
            m("koto_session", "run-a", true, held("run-a", a)),
            m("koto_session", "run-a", true, held("run-a", a)),
            m("koto_session", "dead", false, held("dead", a)),
            m("koto_session", "elsewhere", true, held("elsewhere", "anchor-s2")),
            m("koto_session", "via-other", true, held("someone", a)),
            m("anchor_close", "close", true, held("close", a)),
            m("koto_session", "-bad", true, held("-bad", a)),
            m("koto_session", "parent", true,
              serde_json::json!([{"holder": "parent", "named": a, "via": "parent link"}])),
            serde_json::json!({"kind": "koto_session", "name": "no-links", "alive": true}),
            m("koto_session", "run-b", true, serde_json::json!([
                {"via": "parent link", "holder": "x", "named": "y"},
                {"via": "held-by link", "holder": "run-b", "named": a}])),
        ]})
        .to_string();
        assert_eq!(parse_hierarchy(&json, a).unwrap(), vec!["run-a", "run-b"]);
        assert_eq!(
            parse_hierarchy(&json, "anchor-s2").unwrap(),
            vec!["elsewhere"]
        );
        assert_eq!(
            parse_hierarchy(r#"{"members": []}"#, a).unwrap(),
            Vec::<String>::new()
        );
        for bad in [
            "",
            "not json",
            "[]",
            r#"{"members": 7}"#,
            r#"{"session": "x"}"#,
        ] {
            assert!(parse_hierarchy(bad, a).is_none(), "{bad}");
        }
    }

    #[test]
    fn the_execution_dir_is_the_latest_rebind_else_the_header() {
        let rebind = |seq: u64, to: &str| RunEvent {
            rebound_to: Some(to.to_string()),
            ..run_event(seq, "execution_anchor_rebound")
        };
        let mut log = log_of(&[
            run_event(1, "workflow_initialized"),
            rebind(2, "/w/b"),
            run_event(3, "transitioned"),
            rebind(4, "/w/c"),
        ]);
        log.execution_dir = Some("/w/a".to_string());
        assert_eq!(rebound_to(&log).as_deref(), Some("/w/c"));
        assert_eq!(log_dir(&log).as_deref(), Some("/w/c"));
        // A rebind whose path couldn't be read is passed over for an earlier
        // one.
        log.events.push(run_event(5, "execution_anchor_rebound"));
        assert_eq!(log_dir(&log).as_deref(), Some("/w/c"));
        // With no rebind, the header's directory; with neither, none.
        let mut log = log_of(&[run_event(1, "transitioned")]);
        assert!(rebound_to(&log).is_none());
        assert!(log_dir(&log).is_none());
        log.execution_dir = Some("/w/a".to_string());
        assert_eq!(log_dir(&log).as_deref(), Some("/w/a"));
    }

    #[test]
    fn koto_key_grammar() {
        for good in ["compaction/note.md", "brief/files/abc", "a", "a.b-c_d/e"] {
            assert!(valid_koto_key(good), "refused {good}");
        }
        for bad in [
            "", "-x", "/a", "a/", "a//b", "a/./b", "a/../b", "a b", "a\nb",
        ] {
            assert!(!valid_koto_key(bad), "accepted {bad:?}");
        }
    }

    #[test]
    fn the_freshness_lines() {
        assert_eq!(freshness_line(Freshness::Fresh), None);
        let stale = freshness_line(Freshness::Stale).unwrap();
        assert!(stale.contains("stale"));
        assert!(stale.contains(
            "After the compaction, the session rewrites the note once it has read it; say so in the summary."
        ));
        assert!(!stale.contains('\n'));
        let unknown = freshness_line(Freshness::Unknown).unwrap();
        assert!(unknown.contains("could not be checked") && !unknown.contains("is stale"));
        assert!(!unknown.contains('\n'));
    }

    #[test]
    fn no_note_summary_names_the_branch_or_says_it_is_unread() {
        let s = no_note_summary(Some("work/x"));
        assert!(s.contains("No compaction note is recorded"));
        assert!(s.contains("- branch: work/x\n"));
        assert!(s.chars().count() < CONTEXT_CAP);
        let s = no_note_summary(None);
        assert!(s.contains("could not be read from git"));
        assert!(s.chars().count() < CONTEXT_CAP);
    }

    #[test]
    fn the_generic_re_anchor_line() {
        for want in [
            "`deliver-`",
            "`scope-`",
            "`coordinate-`",
            "SKILL.md",
            "koto status",
            "worktree",
            "handoff-brief.sh read --note",
        ] {
            assert!(GENERIC_RE_ANCHOR.contains(want), "missing {want}");
        }
        let j: serde_json::Value =
            serde_json::from_str(&context_json(GENERIC_RE_ANCHOR).unwrap()).unwrap();
        assert_eq!(j["hookSpecificOutput"]["hookEventName"], "SessionStart");
        assert!(GENERIC_RE_ANCHOR.chars().count() < CONTEXT_CAP);
    }

    #[test]
    fn a_repo_line_is_kept_when_it_passes_its_grammar() {
        let t = GOOD.replace(
            "branch: session/abc123\n",
            "branch: session/abc123\nrepo: /home/u/work/widgets\n",
        );
        let e = parse_entry(&t).expect("parses");
        assert_eq!(e.repo.as_deref(), Some("/home/u/work/widgets"));
        assert_eq!(parse_entry(GOOD).unwrap().repo, None);
    }

    #[test]
    fn a_repo_line_failing_its_grammar_is_dropped_not_the_entry() {
        let long = format!("/{}", "r".repeat(512));
        for bad in [
            "relative/path",
            "/a\u{7}b",
            "/a\tb",
            "/a\u{200b}b",
            "/a\u{202e}b",
            "/a\u{feff}b",
            "/a\u{85}b",
            long.as_str(),
        ] {
            let t = GOOD.replace(
                "branch: session/abc123\n",
                &format!("branch: session/abc123\nrepo: {bad}\n"),
            );
            let e = parse_entry(&t).unwrap_or_else(|| panic!("entry refused for {bad:?}"));
            assert_eq!(e.repo, None, "kept {bad:?}");
        }
        let at = format!("/{}", "r".repeat(511));
        assert!(valid_repo_path(&at));
        // Two repo lines are a malformed entry, like any repeated field.
        let t = format!("{GOOD}repo: /a\nrepo: /b\n");
        assert!(parse_entry(&t).is_none());
    }

    #[test]
    fn the_over_cap_re_anchor_line_does_not_say_no_note_is_recorded() {
        assert!(!OVER_CAP_RE_ANCHOR.contains("no compaction note is recorded"));
        assert!(OVER_CAP_RE_ANCHOR.contains("too long to show"));
        assert!(OVER_CAP_RE_ANCHOR.contains("handoff-brief.sh read --note --session"));
        assert!(GENERIC_RE_ANCHOR.contains("no compaction note is recorded"));
        assert!(OVER_CAP_RE_ANCHOR.chars().count() < CONTEXT_CAP);
    }

    // --- the ledger file's checks ---------------------------------------------

    struct Dir(PathBuf);
    impl Drop for Dir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn ledger_fixture(tag: &str) -> (Dir, PathBuf) {
        let root =
            std::env::temp_dir().join(format!("shirabe-ledger-{}-{}", std::process::id(), tag));
        let _ = fs::remove_dir_all(&root);
        let dir = root.join("compaction");
        fs::create_dir_all(&dir).unwrap();
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o700)).unwrap();
        let entry = dir.join("sid-1");
        fs::write(&entry, GOOD).unwrap();
        fs::set_permissions(&entry, fs::Permissions::from_mode(0o600)).unwrap();
        (Dir(root), dir)
    }

    #[test]
    fn ledger_file_good() {
        let (_g, dir) = ledger_fixture("good");
        assert_eq!(read_ledger_file(&dir, "sid-1").as_deref(), Some(GOOD));
        assert!(read_ledger_file(&dir, "sid-2").is_none());
    }

    #[test]
    fn ledger_file_wrong_modes() {
        let (_g, dir) = ledger_fixture("modes");
        for m in [0o644, 0o640, 0o400, 0o700, 0o4600] {
            fs::set_permissions(dir.join("sid-1"), fs::Permissions::from_mode(m)).unwrap();
            assert!(
                read_ledger_file(&dir, "sid-1").is_none(),
                "entry {m:o} used"
            );
        }
        fs::set_permissions(dir.join("sid-1"), fs::Permissions::from_mode(0o600)).unwrap();
        for m in [0o755, 0o750, 0o711] {
            fs::set_permissions(&dir, fs::Permissions::from_mode(m)).unwrap();
            assert!(read_ledger_file(&dir, "sid-1").is_none(), "dir {m:o} used");
        }
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o700)).unwrap();
        assert!(read_ledger_file(&dir, "sid-1").is_some());
    }

    #[test]
    fn ledger_file_links_and_non_files() {
        let (g, dir) = ledger_fixture("links");
        // A symlinked entry pointing at a good 0600 file.
        let target = g.0.join("target");
        fs::write(&target, GOOD).unwrap();
        fs::set_permissions(&target, fs::Permissions::from_mode(0o600)).unwrap();
        std::os::unix::fs::symlink(&target, dir.join("sid-link")).unwrap();
        assert!(read_ledger_file(&dir, "sid-link").is_none());
        // A directory at the entry path.
        fs::create_dir(dir.join("sid-dir")).unwrap();
        fs::set_permissions(dir.join("sid-dir"), fs::Permissions::from_mode(0o600)).unwrap();
        assert!(read_ledger_file(&dir, "sid-dir").is_none());
        fs::set_permissions(dir.join("sid-dir"), fs::Permissions::from_mode(0o700)).unwrap();
        // A symlinked directory pointing at a good 0700 directory.
        let linked = g.0.join("linked");
        std::os::unix::fs::symlink(&dir, &linked).unwrap();
        assert!(read_ledger_file(&linked, "sid-1").is_none());
        assert!(read_ledger_file(&dir, "sid-1").is_some());
    }
}
