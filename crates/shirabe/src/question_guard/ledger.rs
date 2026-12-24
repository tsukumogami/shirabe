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
//! - The schema is `niwa.session-state/v1` or `niwa.session-state/v2`. niwa
//!   writes v2 only while the file holds a fact only v2 has, and a v1 file
//!   holding one is unreadable.
//! - `ledger` is a list of `{"at", "kind"}` entries; `kind` is `retask`,
//!   `watch-continue`, `resume`, `observe` or, v2 only, `outside-resume`,
//!   which niwa's resumed-turn hook writes on every resume of the session.
//! - Taking the entries oldest first, each claims the first unclaimed
//!   human-labelled turn dated at or after its `at` and no more than
//!   `CLAIM_WINDOW_MS` after it. A claimed turn isn't a person's. Every turn
//!   in a window holding two or more such turns is ambiguous. The session's
//!   opening turn is never claimed.
//! - An `outside-resume` entry pairs with the oldest earlier entry of another
//!   kind no more than `CLAIM_WINDOW_MS` before it that no other
//!   `outside-resume` entry has paired with: the hook fired for niwa's own
//!   relaunch, so the pair claims one turn and the hook entry opens no window.
//!   One with nothing to pair with claims as any entry does. The turn either
//!   claims is unattributed in niwa's terms: neither a person's nor niwa's,
//!   and so not a person's here.
//! - `hook_evicted_through` (v2 only) stands for `outside-resume` entries the
//!   hook dropped unproved: every turn no entry claims, dated at or before it
//!   plus `CLAIM_WINDOW_MS`, is unattributed too.
//!
//! The file is read as niwa reads it: without following a symbolic link or
//! blocking on a FIFO, a regular file owned by the current user with mode
//! 0600, at most `MAX_STATE_BYTES`, of a schema it knows, naming the session
//! it is named for, holding no fact its schema can't carry. Any file that is
//! there and fails one of those, and a stale variable, is
//! `Ledger::Unreadable`. The ledger only ever claims turns as a program's, so
//! an unreadable one hides no person: the guard reads every turn as the
//! record labels it, as for an empty ledger.

use std::io::Read;
use std::path::{Path, PathBuf};

use serde_json::Value;

use super::parse_timestamp;

/// The variable niwa sets to the session-state directory's absolute path.
pub const STATE_DIR_VAR: &str = "NIWA_SESSION_STATE_DIR";

/// The schema of a session-state file holding no fact only v2 has.
pub const STATE_SCHEMA: &str = "niwa.session-state/v1";

/// The schema of a session-state file holding a fact only v2 has.
pub const STATE_SCHEMA_V2: &str = "niwa.session-state/v2";

/// The entry kinds a v1 file holds; a v2 file holds these and
/// `OUTSIDE_RESUME`.
const KINDS: [&str; 4] = ["retask", "watch-continue", "resume", "observe"];

/// The entry kind niwa's resumed-turn hook writes, only in a v2 file.
const OUTSIDE_RESUME: &str = "outside-resume";

/// The longest attribution evidence phrase niwa writes, in bytes.
const MAX_EVIDENCE_BYTES: usize = 256;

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
    /// The entries, oldest first (in file order for equal times), with the
    /// file's `hook_evicted_through` as one more.
    Entries(Vec<Send>),
    /// A file is there and can't be trusted, the variable is stale, or the
    /// session can't be named: no program's prompt can be told from the
    /// record, so every turn reads as the record labels it.
    Unreadable,
}

/// One ledger entry, or the file's `hook_evicted_through`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Send {
    /// Milliseconds since the epoch.
    pub at: i64,
    pub kind: SendKind,
}

/// What a [`Send`] stands for.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SendKind {
    /// A prompt niwa (or another program) recorded before sending it.
    Prompt,
    /// An `outside-resume` entry: the session was resumed, by niwa or anyone.
    OutsideResume,
    /// `hook_evicted_through`: the newest `outside-resume` entry the hook
    /// dropped unproved.
    EvictedThrough,
}

#[cfg(test)]
impl Send {
    /// A prompt entry at `at`.
    pub fn prompt(at: i64) -> Self {
        Send {
            at,
            kind: SendKind::Prompt,
        }
    }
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
    let v2 = match v.get("schema").and_then(Value::as_str) {
        Some(STATE_SCHEMA) => false,
        Some(STATE_SCHEMA_V2) => true,
        _ => return Ledger::Unreadable,
    };
    if v.get("session_id").and_then(Value::as_str) != Some(sid) {
        return Ledger::Unreadable;
    }
    if !facts_valid(&v, v2) {
        return Ledger::Unreadable;
    }
    let entries: &[Value] = match v.get("ledger") {
        None | Some(Value::Null) => &[],
        Some(Value::Array(a)) => a,
        Some(_) => return Ledger::Unreadable,
    };
    let mut sends = Vec::with_capacity(entries.len() + 1);
    for e in entries {
        let kind = match e.get("kind").and_then(Value::as_str) {
            Some(k) if KINDS.contains(&k) => SendKind::Prompt,
            Some(OUTSIDE_RESUME) if v2 => SendKind::OutsideResume,
            _ => return Ledger::Unreadable,
        };
        let Some(at) = fact_ms(e.get("at")) else {
            return Ledger::Unreadable;
        };
        sends.push(Send { at, kind });
    }
    // niwa reads hook_evicted_through as one more entry, after the ledger's.
    match v.get("hook_evicted_through") {
        None | Some(Value::Null) => {}
        x => match fact_ms(x) {
            Some(at) if v2 => sends.push(Send {
                at,
                kind: SendKind::EvictedThrough,
            }),
            _ => return Ledger::Unreadable,
        },
    }
    if sends.is_empty() {
        return Ledger::Empty;
    }
    // Stable, as niwa sorts them: equal times keep that order.
    sends.sort_by_key(|s| s.at);
    Ledger::Entries(sends)
}

/// Go's zero time, `0001-01-01T00:00:00Z`, in milliseconds since the Unix
/// epoch: niwa reads a fact carrying it as one with no time.
const ZERO_TIME_MS: i64 = -62_135_596_800_000;

/// A time niwa would accept for a fact: present, in the record form, and not
/// Go's zero time.
fn fact_time(v: Option<&Value>) -> bool {
    fact_ms(v).is_some()
}

/// The time of a fact niwa would accept, in milliseconds since the epoch.
fn fact_ms(v: Option<&Value>) -> Option<i64> {
    v.and_then(Value::as_str)
        .and_then(parse_timestamp)
        .filter(|&t| t != ZERO_TIME_MS)
}

/// A time niwa's v2 adds, present only in a v2 file and then a valid time.
fn v2_time_ok(v: Option<&Value>, v2: bool) -> bool {
    match v {
        None | Some(Value::Null) => true,
        x => v2 && fact_time(x),
    }
}

/// A mode's `attribution`, checked as niwa checks it: v2 only, of the kind
/// `set_by` names, a session only on an agent's and then a lowercase UUID,
/// and a short printable evidence phrase.
fn attribution_ok(a: &Value, set_by: &str, v2: bool) -> bool {
    if !v2 {
        return false;
    }
    let kind = a.get("kind").and_then(Value::as_str);
    let session = match a.get("session") {
        None | Some(Value::Null) => Some(""),
        Some(x) => x.as_str(),
    };
    let session_ok = match (kind, session) {
        (Some("person"), Some("")) => true,
        (Some("agent"), Some(s)) => s.is_empty() || is_lowercase_uuid(s),
        _ => false,
    };
    // niwa takes Go's unicode.IsPrint: the plain space and no other space or
    // control character. Rust has no test for Go's other non-printing
    // categories, so a format character passes here where niwa refuses it.
    let evidence_ok = a.get("evidence").and_then(Value::as_str).is_some_and(|e| {
        !e.is_empty()
            && e.len() <= MAX_EVIDENCE_BYTES
            && e.chars()
                .all(|c| c == ' ' || !(c.is_control() || c.is_whitespace()))
    });
    kind == Some(set_by) && session_ok && evidence_ok
}

/// A Claude session id as niwa checks an attribution's: a lowercase UUID.
fn is_lowercase_uuid(s: &str) -> bool {
    let b = s.as_bytes();
    b.len() == 36
        && b.iter().enumerate().all(|(i, &c)| match i {
            8 | 13 | 18 | 23 => c == b'-',
            _ => c.is_ascii_digit() || (b'a'..=b'f').contains(&c),
        })
}

/// The state file's `mode` and `checkpoint` facts, checked as niwa's own
/// reader checks them, each against the schema the file names: a file niwa
/// would set aside is not read here either.
fn facts_valid(v: &Value, v2: bool) -> bool {
    let mode_ok = match v.get("mode") {
        None | Some(Value::Null) => true,
        Some(m) => {
            let value = m.get("value").and_then(Value::as_str);
            let via = match m.get("via") {
                None | Some(Value::Null) => Some(""),
                Some(x) => x.as_str(),
            };
            let set_by = m.get("set_by").and_then(Value::as_str);
            let set_by_ok = match set_by {
                Some("person") => matches!(via, Some("outside" | "in-session-turn")),
                Some("agent") => via == Some("") || (v2 && via == Some("in-session-turn")),
                _ => false,
            };
            let attribution_ok = match m.get("attribution") {
                None | Some(Value::Null) => true,
                Some(a) => attribution_ok(a, set_by.unwrap_or_default(), v2),
            };
            matches!(value, Some("interactive" | "auto"))
                && set_by_ok
                && attribution_ok
                && fact_time(m.get("set_at"))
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
            size_ok
                && last_ok
                && v2_time_ok(c.get("last_unattributed_at"), v2)
                && fact_time(c.get("at"))
        }
    };
    mode_ok && checkpoint_ok
}

/// Applies niwa's claiming rule to `turns`, the times of the candidate turns
/// in time order, with `sends` oldest first as `parse` gives them. Returns,
/// for each turn, the entry that claims it and whether it sits in a window
/// holding two or more candidates. Only an entry of kind [`SendKind::Prompt`]
/// says a program started the turn. One claimed by another kind (a lone
/// `outside-resume`, or `hook_evicted_through`) is, in niwa's terms,
/// unattributed.
pub fn claimers(turns: &[i64], sends: &[Send]) -> (Vec<Option<Send>>, Vec<bool>) {
    let mut claimed: Vec<Option<Send>> = vec![None; turns.len()];
    let mut ambiguous = vec![false; turns.len()];
    // The niwa entries an outside-resume entry has already paired with.
    let mut paired = vec![false; sends.len()];
    for (k, s) in sends.iter().enumerate() {
        match s.kind {
            SendKind::EvictedThrough => continue,
            SendKind::OutsideResume => {
                if let Some(p) = partner(sends, &paired, k) {
                    // The hook fired for its partner's prompt: the partner's
                    // claim stands for both, and this entry opens no window.
                    paired[p] = true;
                    continue;
                }
            }
            SendKind::Prompt => {}
        }
        let end = s.at + CLAIM_WINDOW_MS;
        let inside: Vec<usize> = (0..turns.len())
            .filter(|&i| turns[i] >= s.at && turns[i] <= end)
            .collect();
        if let Some(&i) = inside.iter().find(|&&i| claimed[i].is_none()) {
            claimed[i] = Some(*s);
        }
        if inside.len() >= 2 {
            for &i in &inside {
                ambiguous[i] = true;
            }
        }
    }
    // What the dropped outside-resume entries could have claimed: every turn
    // still unclaimed up to the newest one's window's end.
    for s in sends.iter().filter(|s| s.kind == SendKind::EvictedThrough) {
        let end = s.at + CLAIM_WINDOW_MS;
        for i in 0..turns.len() {
            if turns[i] <= end && claimed[i].is_none() {
                claimed[i] = Some(*s);
            }
        }
    }
    (claimed, ambiguous)
}

/// The niwa entry the `outside-resume` entry at `k` pairs with: the oldest
/// earlier prompt entry no more than `CLAIM_WINDOW_MS` before it that no
/// other `outside-resume` entry has paired with.
fn partner(sends: &[Send], paired: &[bool], k: usize) -> Option<usize> {
    let from = sends[k].at - CLAIM_WINDOW_MS;
    (0..k).find(|&j| sends[j].kind == SendKind::Prompt && !paired[j] && sends[j].at >= from)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// [`claimers`], saying only whether each turn is claimed.
    fn claim(turns: &[i64], sends: &[Send]) -> (Vec<bool>, Vec<bool>) {
        let (claimers, ambiguous) = claimers(turns, sends);
        (claimers.iter().map(Option::is_some).collect(), ambiguous)
    }

    const T: i64 = 1_800_000_000_000;

    #[test]
    fn each_entry_claims_the_first_unclaimed_turn_in_its_window() {
        let (c, a) = claim(&[T + 1_000, T + 300_000], &prompts(&[T, T + 299_000]));
        assert_eq!(c, vec![true, true]);
        assert_eq!(a, vec![false, false]);
    }

    #[test]
    fn the_window_is_closed_at_both_ends() {
        let (c, _) = claim(&[T], &prompts(&[T]));
        assert_eq!(c, vec![true]);
        let (c, _) = claim(&[T + CLAIM_WINDOW_MS], &prompts(&[T]));
        assert_eq!(c, vec![true]);
        let (c, _) = claim(&[T + CLAIM_WINDOW_MS + 1], &prompts(&[T]));
        assert_eq!(c, vec![false]);
        let (c, _) = claim(&[T - 1], &prompts(&[T]));
        assert_eq!(c, vec![false]);
    }

    #[test]
    fn a_window_with_two_turns_is_ambiguous() {
        let (c, a) = claim(&[T + 1_000, T + 2_000, T + 500_000], &prompts(&[T]));
        assert_eq!(c, vec![true, false, false]);
        assert_eq!(a, vec![true, true, false]);
    }

    #[test]
    fn an_entry_whose_window_passed_claims_nothing_later() {
        let (c, _) = claim(&[T + 200_000], &prompts(&[T]));
        assert_eq!(c, vec![false]);
    }

    fn prompts(at: &[i64]) -> Vec<Send> {
        at.iter().map(|&t| Send::prompt(t)).collect()
    }

    fn outside(at: i64) -> Send {
        Send {
            at,
            kind: SendKind::OutsideResume,
        }
    }

    fn evicted(at: i64) -> Send {
        Send {
            at,
            kind: SendKind::EvictedThrough,
        }
    }

    #[test]
    fn an_outside_resume_pairs_with_the_niwa_entry_before_it() {
        // niwa's own resume fires the hook: the pair claims one turn, and a
        // later turn only the hook entry's own window would reach stays a
        // person's.
        let turns = [T + 1_000, T + CLAIM_WINDOW_MS + 200];
        let (c, a) = claim(&turns, &[Send::prompt(T), outside(T + 500)]);
        assert_eq!(c, vec![true, false]);
        assert_eq!(a, vec![false, false]);
        // A niwa entry more than the window before it is no partner.
        let (c, _) = claim(
            &[T + CLAIM_WINDOW_MS + 2_000],
            &[Send::prompt(T), outside(T + CLAIM_WINDOW_MS + 1_000)],
        );
        assert_eq!(c, vec![true]);
    }

    #[test]
    fn an_outside_resume_alone_claims_the_turn_after_it() {
        let (c, a) = claim(&[T - 1_000, T + 1_000], &[outside(T)]);
        assert_eq!(c, vec![false, true]);
        assert_eq!(a, vec![false, false]);
    }

    #[test]
    fn a_niwa_entry_pairs_once_and_outside_resumes_never_pair_together() {
        // The second hook entry finds the niwa entry taken and the first hook
        // entry no partner, so it claims a turn of its own.
        let (c, _) = claim(
            &[T + 1_000, T + 2_000],
            &[Send::prompt(T), outside(T + 100), outside(T + 200)],
        );
        assert_eq!(c, vec![true, true]);
        let (c, _) = claim(&[T + 1_000, T + 2_000], &[outside(T), outside(T + 100)]);
        assert_eq!(c, vec![true, true]);
    }

    #[test]
    fn hook_evicted_through_covers_every_unclaimed_turn_up_to_its_window() {
        let (c, _) = claim(
            &[T - 50_000, T + CLAIM_WINDOW_MS, T + CLAIM_WINDOW_MS + 1],
            &[evicted(T)],
        );
        assert_eq!(c, vec![true, true, false]);
    }

    fn doc(ledger: &str) -> String {
        format!(r#"{{"schema":"{STATE_SCHEMA}","session_id":"s-1"{ledger}}}"#)
    }

    fn doc_v2(rest: &str) -> String {
        format!(r#"{{"schema":"{STATE_SCHEMA_V2}","session_id":"s-1"{rest}}}"#)
    }

    /// A state file as niwa writes it today (niwa's `docs/guides/
    /// program-results.md`, "The session-state file"): v2, with every fact
    /// only v2 carries, and a field this reader doesn't know.
    #[test]
    fn a_state_file_in_niwas_current_shape_is_read() {
        let sid = "6b1f2a40-5c3e-4d1a-9e2b-0c4d5e6f7a8b";
        let file = format!(
            r#"{{
  "schema": "niwa.session-state/v2",
  "session_id": "{sid}",
  "mode": {{
    "value": "auto",
    "set_by": "agent",
    "via": "in-session-turn",
    "set_at": "2026-12-17T19:30:00.5Z",
    "attribution": {{
      "kind": "agent",
      "session": "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d",
      "evidence": "caller key named an agent session"
    }}
  }},
  "ledger": [
    {{"at": "2026-12-17T19:39:46.976052904Z", "kind": "outside-resume"}},
    {{"at": "2026-12-17T19:38:00Z", "kind": "retask"}},
    {{"at": "2026-12-17T19:20:00Z", "kind": "observe", "by": {{"armed_by_user": "u"}}}}
  ],
  "checkpoint": {{
    "last_person_at": "2026-12-17T19:10:00Z",
    "last_unattributed_at": "2026-12-17T19:39:50Z",
    "scanned_size": 4096,
    "at": "2026-12-17T19:40:00Z"
  }},
  "hook_evicted_through": "2026-12-17T19:00:00Z",
  "a_field_a_later_niwa_adds": {{"x": 1}}
}}"#
        );
        let at = |s: &str| parse_timestamp(s).unwrap();
        assert_eq!(
            parse(file.as_bytes(), sid),
            Ledger::Entries(vec![
                evicted(at("2026-12-17T19:00:00Z")),
                Send::prompt(at("2026-12-17T19:20:00Z")),
                Send::prompt(at("2026-12-17T19:38:00Z")),
                outside(at("2026-12-17T19:39:46.976Z")),
            ])
        );
        // The file the guard refused every prompt over.
        let minimal = format!(
            r#"{{"schema":"niwa.session-state/v2","session_id":"{sid}","ledger":[{{"at":"2026-12-17T19:39:46.976052904Z","kind":"outside-resume"}}]}}"#
        );
        assert_eq!(
            parse(minimal.as_bytes(), sid),
            Ledger::Entries(vec![outside(at("2026-12-17T19:39:46.976Z"))])
        );
    }

    #[test]
    fn a_v1_file_holding_a_v2_fact_is_unreadable_as_niwa_reads_it() {
        let t = "2026-12-14T14:00:00Z";
        let attr = r#""attribution":{"kind":"person","evidence":"a terminal"}"#;
        let v2_facts = [
            format!(r#","ledger":[{{"at":"{t}","kind":"outside-resume"}}]"#),
            format!(r#","hook_evicted_through":"{t}""#),
            format!(
                r#","checkpoint":{{"scanned_size":1,"at":"{t}","last_unattributed_at":"{t}"}}"#
            ),
            format!(
                r#","mode":{{"value":"auto","set_by":"agent","via":"in-session-turn","set_at":"{t}"}}"#
            ),
            format!(
                r#","mode":{{"value":"auto","set_by":"person","via":"outside","set_at":"{t}",{attr}}}"#
            ),
        ];
        for facts in v2_facts {
            assert_eq!(
                parse(doc(&facts).as_bytes(), "s-1"),
                Ledger::Unreadable,
                "{facts}"
            );
            assert_ne!(
                parse(doc_v2(&facts).as_bytes(), "s-1"),
                Ledger::Unreadable,
                "{facts}"
            );
        }
    }

    #[test]
    fn a_v2_files_own_facts_are_checked_as_niwa_checks_them() {
        let t = "2026-12-14T14:00:00Z";
        let zero = "0001-01-01T00:00:00Z";
        let mode = |set_by: &str, attr: &str| {
            format!(
                r#","mode":{{"value":"auto","set_by":"{set_by}","via":"in-session-turn","set_at":"{t}","attribution":{attr}}}"#
            )
        };
        let ok = [
            mode("person", r#"{"kind":"person","evidence":"a terminal"}"#),
            mode(
                "agent",
                r#"{"kind":"agent","evidence":"an agent ancestor"}"#,
            ),
            mode(
                "agent",
                r#"{"kind":"agent","session":"0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d","evidence":"k"}"#,
            ),
        ];
        for facts in ok {
            assert_eq!(
                parse(doc_v2(&facts).as_bytes(), "s-1"),
                Ledger::Empty,
                "{facts}"
            );
        }
        let long = "e".repeat(MAX_EVIDENCE_BYTES + 1);
        let bad = [
            mode("person", r#"{"kind":"agent","evidence":"x"}"#),
            mode("person", r#"{"kind":"unknown","evidence":"x"}"#),
            mode(
                "person",
                r#"{"kind":"person","session":"0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d","evidence":"x"}"#,
            ),
            mode(
                "agent",
                r#"{"kind":"agent","session":"S-1","evidence":"x"}"#,
            ),
            mode("agent", r#"{"kind":"agent"}"#),
            mode("agent", r#"{"kind":"agent","evidence":""}"#),
            mode("agent", r#"{"kind":"agent","evidence":"a\nb"}"#),
            mode(
                "agent",
                &format!(r#"{{"kind":"agent","evidence":"{long}"}}"#),
            ),
            format!(
                r#","mode":{{"value":"auto","set_by":"agent","via":"outside","set_at":"{t}"}}"#
            ),
            format!(r#","hook_evicted_through":"{zero}""#),
            r#","hook_evicted_through":"soon""#.to_string(),
            format!(
                r#","checkpoint":{{"scanned_size":1,"at":"{t}","last_unattributed_at":"{zero}"}}"#
            ),
            format!(r#","ledger":[{{"at":"{zero}","kind":"outside-resume"}}]"#),
            format!(r#","ledger":[{{"at":"{t}","kind":"nudge"}}]"#),
        ];
        for facts in bad {
            assert_eq!(
                parse(doc_v2(&facts).as_bytes(), "s-1"),
                Ledger::Unreadable,
                "{facts}"
            );
        }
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
        assert_eq!(got, Ledger::Entries(prompts(&[a, b])));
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
            // A schema newer than this reader knows.
            r#"{"schema":"niwa.session-state/v3","session_id":"s-1"}"#.to_string(),
            r#"{"session_id":"s-1"}"#.to_string(),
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
