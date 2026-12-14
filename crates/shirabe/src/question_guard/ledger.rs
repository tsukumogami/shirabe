//! niwa's wake ledger: the prompts niwa (or another program) put into the
//! session, so the guard can tell them from a person's typing.
//!
//! Claude Code labels a prompt a program delivers exactly as it labels a
//! person's typing, so a worker that `niwa retask`, a `niwa watch`
//! continuation, `niwa resume` with a prompt or niwa's session observer woke
//! reads, from the record alone, as a person's later turn. niwa records each
//! such prompt in the session's state file just before it sends it, and
//! documents the file and the rule below as a contract for readers outside
//! niwa (niwa's `docs/guides/program-results.md`, "The session-state file"):
//!
//! - The file is `$NIWA_SESSION_STATE_DIR/<session id>.json`. niwa sets the
//!   variable, an absolute path, in every session it dispatches or resumes.
//! - It is created lazily, on the first mode change or ledger entry, so a
//!   missing file, or a missing directory, is an empty ledger.
//! - The variable is stale only when the directory two levels above it, the
//!   workspace root, no longer holds `.niwa/workspace.toml`.
//! - `ledger` is a list of `{"at", "kind"}` entries; `kind` is `retask`,
//!   `watch-continue`, `resume` or `observe`.
//! - Taking the entries oldest first, each claims the first unclaimed
//!   human-labelled turn dated at or after its `at` and no more than
//!   `CLAIM_WINDOW_MS` after it. A claimed turn isn't a person's. Every turn
//!   in a window holding two or more such turns is ambiguous. The session's
//!   opening turn is never claimed.
//!
//! The file is read as niwa reads it: without following a symbolic link or
//! blocking on a FIFO, a regular file owned by the current user with mode
//! 0600, at most `MAX_STATE_BYTES`, of the schema, naming the session it is
//! named for. Any file that is there and fails one of those, and a stale
//! variable, is `Ledger::Unreadable`, which the guard reads as not knowing
//! who typed any turn.

use std::io::Read;
use std::path::{Path, PathBuf};

use serde_json::Value;

use super::parse_timestamp;

/// The variable niwa sets to the session-state directory's absolute path.
pub const STATE_DIR_VAR: &str = "NIWA_SESSION_STATE_DIR";

/// The schema a session-state file carries.
pub const STATE_SCHEMA: &str = "niwa.session-state/v1";

/// The entry kinds niwa writes and reads.
const KINDS: [&str; 4] = ["retask", "watch-continue", "resume", "observe"];

/// The largest state file niwa reads, and so the largest the guard reads.
pub const MAX_STATE_BYTES: u64 = 64 << 10;

/// How long after a ledger entry the turn it claims may be dated.
pub const CLAIM_WINDOW_MS: i64 = 120 * 1000;

/// What the session's state file says about prompts a program delivered.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Ledger {
    /// No variable, or no file (or directory) under a current one: no
    /// program recorded a prompt. Every turn reads as the record labels it.
    Empty,
    /// The `at` of each entry, in milliseconds since the epoch, oldest first.
    Entries(Vec<i64>),
    /// A file is there and can't be trusted, the variable is stale, or the
    /// session can't be named: no turn can be told from a program's.
    Unreadable,
}

/// The session's ledger, from the variable's `value` and the session id the
/// hook input or the harness names.
pub fn read(value: Option<&str>, session_id: Option<&str>) -> Ledger {
    let Some(value) = value.filter(|v| !v.is_empty()) else {
        return Ledger::Empty;
    };
    let dir = Path::new(value);
    if !dir.is_absolute() {
        return Ledger::Unreadable;
    }
    let Some(sid) = session_id.filter(|s| valid_session_id(s)) else {
        return Ledger::Unreadable;
    };
    if stale(dir) {
        return Ledger::Unreadable;
    }
    read_file(&dir.join(format!("{sid}.json")), sid)
}

/// The ledger the running process's environment names for `session_id`.
pub fn from_process(session_id: Option<&str>) -> Ledger {
    read(std::env::var(STATE_DIR_VAR).ok().as_deref(), session_id)
}

/// A session id niwa would name a file for: letters, digits, `_` and `-`, at
/// most 128, so no id can name a path outside the directory.
pub fn valid_session_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 128
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// True when the workspace root two levels above `dir` no longer holds
/// `.niwa/workspace.toml`: the workspace moved or was removed.
fn stale(dir: &Path) -> bool {
    let root: Option<PathBuf> = dir.parent().and_then(Path::parent).map(Path::to_path_buf);
    match root {
        Some(r) => !r.join(".niwa").join("workspace.toml").is_file(),
        None => true,
    }
}

fn read_file(path: &Path, sid: &str) -> Ledger {
    use rustix::fs::{Mode, OFlags};
    use std::os::unix::fs::MetadataExt;
    match std::fs::symlink_metadata(path) {
        Ok(_) => {}
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ledger::Empty,
        Err(_) => return Ledger::Unreadable,
    }
    let Ok(fd) = rustix::fs::open(
        path,
        OFlags::RDONLY | OFlags::NONBLOCK | OFlags::NOFOLLOW | OFlags::CLOEXEC,
        Mode::empty(),
    ) else {
        return Ledger::Unreadable;
    };
    let file = std::fs::File::from(fd);
    let Ok(meta) = file.metadata() else {
        return Ledger::Unreadable;
    };
    // SAFETY: getuid takes no arguments, can't fail and touches no memory.
    let uid = unsafe { libc::getuid() };
    if !meta.file_type().is_file()
        || meta.uid() != uid
        || meta.mode() & 0o777 != 0o600
        || meta.len() > MAX_STATE_BYTES
    {
        return Ledger::Unreadable;
    }
    let mut bytes = Vec::new();
    if file
        .take(MAX_STATE_BYTES + 1)
        .read_to_end(&mut bytes)
        .is_err()
        || bytes.len() as u64 > MAX_STATE_BYTES
    {
        return Ledger::Unreadable;
    }
    parse(&bytes, sid)
}

/// The ledger in a state file's bytes, for session `sid`.
pub fn parse(bytes: &[u8], sid: &str) -> Ledger {
    let Ok(v) = serde_json::from_slice::<Value>(bytes) else {
        return Ledger::Unreadable;
    };
    if v.get("schema").and_then(Value::as_str) != Some(STATE_SCHEMA)
        || v.get("session_id").and_then(Value::as_str) != Some(sid)
    {
        return Ledger::Unreadable;
    }
    if !facts_valid(&v) {
        return Ledger::Unreadable;
    }
    let entries = match v.get("ledger") {
        None | Some(Value::Null) => return Ledger::Empty,
        Some(Value::Array(a)) => a,
        Some(_) => return Ledger::Unreadable,
    };
    let mut at = Vec::with_capacity(entries.len());
    for e in entries {
        let kind = e.get("kind").and_then(Value::as_str);
        let when = e
            .get("at")
            .and_then(Value::as_str)
            .and_then(parse_timestamp);
        match (kind, when) {
            (Some(k), Some(t)) if KINDS.contains(&k) && t != ZERO_TIME_MS => at.push(t),
            _ => return Ledger::Unreadable,
        }
    }
    if at.is_empty() {
        return Ledger::Empty;
    }
    at.sort_unstable();
    Ledger::Entries(at)
}

/// Go's zero time, `0001-01-01T00:00:00Z`, in milliseconds since the Unix
/// epoch: niwa reads a fact carrying it as one with no time.
const ZERO_TIME_MS: i64 = -62_135_596_800_000;

/// A time niwa would accept for a fact: present, in the record form, and not
/// Go's zero time.
fn fact_time(v: Option<&Value>) -> bool {
    v.and_then(Value::as_str)
        .and_then(parse_timestamp)
        .is_some_and(|t| t != ZERO_TIME_MS)
}

/// The state file's `mode` and `checkpoint` facts, checked as niwa's own
/// reader checks them: a file niwa would set aside is not read here either.
fn facts_valid(v: &Value) -> bool {
    let mode_ok = match v.get("mode") {
        None | Some(Value::Null) => true,
        Some(m) => {
            let value = m.get("value").and_then(Value::as_str);
            let via = match m.get("via") {
                None | Some(Value::Null) => Some(""),
                Some(x) => x.as_str(),
            };
            let set_by_ok = match m.get("set_by").and_then(Value::as_str) {
                Some("person") => matches!(via, Some("outside" | "in-session-turn")),
                Some("agent") => via == Some(""),
                _ => false,
            };
            matches!(value, Some("interactive" | "auto")) && set_by_ok && fact_time(m.get("set_at"))
        }
    };
    let checkpoint_ok = match v.get("checkpoint") {
        None | Some(Value::Null) => true,
        Some(c) => {
            let size_ok = match c.get("scanned_size") {
                None | Some(Value::Null) => true,
                Some(n) => n.as_i64().is_some_and(|n| n >= 0),
            };
            let last_ok = match c.get("last_person_at") {
                None | Some(Value::Null) => true,
                x => fact_time(x),
            };
            size_ok && last_ok && fact_time(c.get("at"))
        }
    };
    mode_ok && checkpoint_ok
}

/// Applies the claiming rule to `turns`, the times of the candidate turns in
/// time order. Returns, for each, whether an entry claimed it and whether it
/// sits in a window holding two or more candidates.
pub fn claim(turns: &[i64], sends: &[i64]) -> (Vec<bool>, Vec<bool>) {
    let mut claimed = vec![false; turns.len()];
    let mut ambiguous = vec![false; turns.len()];
    for &s in sends {
        let end = s + CLAIM_WINDOW_MS;
        let inside: Vec<usize> = (0..turns.len())
            .filter(|&i| turns[i] >= s && turns[i] <= end)
            .collect();
        if let Some(&i) = inside.iter().find(|&&i| !claimed[i]) {
            claimed[i] = true;
        }
        if inside.len() >= 2 {
            for &i in &inside {
                ambiguous[i] = true;
            }
        }
    }
    (claimed, ambiguous)
}

#[cfg(test)]
mod tests {
    use super::*;

    const T: i64 = 1_800_000_000_000;

    #[test]
    fn each_entry_claims_the_first_unclaimed_turn_in_its_window() {
        let (c, a) = claim(&[T + 1_000, T + 300_000], &[T, T + 299_000]);
        assert_eq!(c, vec![true, true]);
        assert_eq!(a, vec![false, false]);
    }

    #[test]
    fn the_window_is_closed_at_both_ends() {
        let (c, _) = claim(&[T], &[T]);
        assert_eq!(c, vec![true]);
        let (c, _) = claim(&[T + CLAIM_WINDOW_MS], &[T]);
        assert_eq!(c, vec![true]);
        let (c, _) = claim(&[T + CLAIM_WINDOW_MS + 1], &[T]);
        assert_eq!(c, vec![false]);
        let (c, _) = claim(&[T - 1], &[T]);
        assert_eq!(c, vec![false]);
    }

    #[test]
    fn a_window_with_two_turns_is_ambiguous() {
        let (c, a) = claim(&[T + 1_000, T + 2_000, T + 500_000], &[T]);
        assert_eq!(c, vec![true, false, false]);
        assert_eq!(a, vec![true, true, false]);
    }

    #[test]
    fn an_entry_whose_window_passed_claims_nothing_later() {
        let (c, _) = claim(&[T + 200_000], &[T]);
        assert_eq!(c, vec![false]);
    }

    fn doc(ledger: &str) -> String {
        format!(r#"{{"schema":"{STATE_SCHEMA}","session_id":"s-1"{ledger}}}"#)
    }

    #[test]
    fn parse_reads_entries_and_their_absence() {
        assert_eq!(parse(doc("").as_bytes(), "s-1"), Ledger::Empty);
        assert_eq!(
            parse(doc(r#","ledger":[]"#).as_bytes(), "s-1"),
            Ledger::Empty
        );
        let two = doc(
            r#","ledger":[{"at":"2026-12-14T14:30:00.123456789Z","kind":"retask"},{"at":"2026-12-14T14:27:59Z","kind":"observe","by":{"armed_by_user":"u"}}]"#,
        );
        let got = parse(two.as_bytes(), "s-1");
        let a = parse_timestamp("2026-12-14T14:27:59Z").unwrap();
        let b = parse_timestamp("2026-12-14T14:30:00.123Z").unwrap();
        assert_eq!(got, Ledger::Entries(vec![a, b]));
    }

    #[test]
    fn mode_and_checkpoint_are_checked_as_niwa_checks_them() {
        let t = "2026-12-14T14:00:00Z";
        let entry = r#","ledger":[{"at":"2026-12-14T14:27:59Z","kind":"resume"}]"#;
        let with = |facts: &str| doc(&format!("{facts}{entry}"));
        let ok = [
            String::new(),
            r#","mode":null,"checkpoint":null"#.to_string(),
            format!(r#","mode":{{"value":"auto","set_by":"agent","set_at":"{t}"}}"#),
            format!(
                r#","mode":{{"value":"interactive","set_by":"person","via":"outside","set_at":"{t}"}}"#
            ),
            format!(
                r#","mode":{{"value":"auto","set_by":"person","via":"in-session-turn","set_at":"{t}"}}"#
            ),
            format!(r#","checkpoint":{{"scanned_size":0,"at":"{t}"}}"#),
            format!(r#","checkpoint":{{"scanned_size":9,"at":"{t}","last_person_at":"{t}"}}"#),
        ];
        for facts in ok {
            assert!(
                matches!(parse(with(&facts).as_bytes(), "s-1"), Ledger::Entries(_)),
                "{facts}"
            );
        }
        let zero = "0001-01-01T00:00:00Z";
        assert_eq!(parse_timestamp(zero), Some(ZERO_TIME_MS));
        let bad = [
            format!(r#","mode":{{"value":"Auto","set_by":"agent","set_at":"{t}"}}"#),
            format!(r#","mode":{{"value":"auto","set_by":"dispatch","set_at":"{t}"}}"#),
            format!(r#","mode":{{"value":"auto","set_by":"person","set_at":"{t}"}}"#),
            format!(
                r#","mode":{{"value":"auto","set_by":"agent","via":"outside","set_at":"{t}"}}"#
            ),
            r#","mode":{"value":"auto","set_by":"agent"}"#.to_string(),
            format!(r#","mode":{{"value":"auto","set_by":"agent","set_at":"{zero}"}}"#),
            format!(r#","checkpoint":{{"scanned_size":-1,"at":"{t}"}}"#),
            format!(r#","checkpoint":{{"scanned_size":1.5,"at":"{t}"}}"#),
            r#","checkpoint":{"scanned_size":1}"#.to_string(),
            format!(r#","checkpoint":{{"scanned_size":1,"at":"{t}","last_person_at":"{zero}"}}"#),
            format!(r#","checkpoint":{{"scanned_size":1,"at":"{t}","last_person_at":"soon"}}"#),
        ];
        for facts in bad {
            assert_eq!(
                parse(with(&facts).as_bytes(), "s-1"),
                Ledger::Unreadable,
                "{facts}"
            );
        }
        let zero_entry = doc(&format!(r#","ledger":[{{"at":"{zero}","kind":"resume"}}]"#));
        assert_eq!(parse(zero_entry.as_bytes(), "s-1"), Ledger::Unreadable);
    }

    #[test]
    fn parse_refuses_what_niwa_would_set_aside() {
        for bad in [
            "not json".to_string(),
            r#"{"schema":"niwa.session-state/v2","session_id":"s-1"}"#.to_string(),
            doc(r#","ledger":{}"#),
            doc(r#","ledger":[{"at":"2026-12-14T14:27:59Z","kind":"nudge"}]"#),
            doc(r#","ledger":[{"kind":"observe"}]"#),
            doc(r#","ledger":[{"at":"yesterday","kind":"observe"}]"#),
        ] {
            assert_eq!(parse(bad.as_bytes(), "s-1"), Ledger::Unreadable, "{bad}");
        }
        assert_eq!(parse(doc("").as_bytes(), "s-2"), Ledger::Unreadable);
    }

    #[test]
    fn no_variable_is_an_empty_ledger_and_a_relative_one_is_not() {
        assert_eq!(read(None, Some("s-1")), Ledger::Empty);
        assert_eq!(read(Some(""), Some("s-1")), Ledger::Empty);
        assert_eq!(read(Some("relative/dir"), Some("s-1")), Ledger::Unreadable);
    }

    #[test]
    fn session_ids_that_could_name_another_path_are_refused() {
        for bad in ["", "../x", "a/b", "a.b", &"x".repeat(129)] {
            assert!(!valid_session_id(bad), "{bad}");
        }
        assert!(valid_session_id("0b5c-41_aF"));
    }
}
