//! The harness's own record of a session: where it lies, and how its entries
//! are read. The commands on questions and those on fault reports read it
//! through here, so both look at the same file in the same way.

use std::cell::Cell;
use std::ffi::CStr;
use std::fs::File;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};

use serde_json::Value;

use crate::question_guard;

/// The harness session id, when it is one koto takes as an anchor's key:
/// letters, digits, `_` and `-`, at most 128.
pub fn harness_id() -> Option<String> {
    let id = std::env::var("CLAUDE_CODE_SESSION_ID").ok()?;
    let ok = !id.is_empty()
        && id.len() <= 128
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-');
    ok.then_some(id)
}

/// The account's home directory from the user database, never from `$HOME`,
/// as koto finds it.
///
/// A debug build reads `KOTO_TEST_ACCOUNT_HOME` first, the variable a debug
/// koto reads, so the two read the same place. It exists so the test suites
/// put the harness records they make in a temporary directory instead of the
/// real `~/.claude/projects`, which other tools read. It counts only when it
/// names an existing absolute directory, and is ignored otherwise; nothing
/// falls back to `$HOME`. Release builds compile it out, so an installed
/// shirabe trusts only the user database. No other code reads the variable.
pub fn account_home() -> Option<PathBuf> {
    #[cfg(debug_assertions)]
    if let Some(dir) = std::env::var_os("KOTO_TEST_ACCOUNT_HOME").map(PathBuf::from) {
        if dir.is_absolute() && std::fs::metadata(&dir).is_ok_and(|m| m.is_dir()) {
            return Some(dir);
        }
    }
    // SAFETY: getpwuid_r writes into the buffers we own; the returned pointer
    // aliases `pwd`, which outlives the read.
    unsafe {
        let uid = libc::getuid();
        let mut pwd: libc::passwd = std::mem::zeroed();
        let mut buf = vec![0 as libc::c_char; 16 * 1024];
        let mut result: *mut libc::passwd = std::ptr::null_mut();
        let rc = libc::getpwuid_r(uid, &mut pwd, buf.as_mut_ptr(), buf.len(), &mut result);
        if rc != 0 || result.is_null() || pwd.pw_dir.is_null() {
            return None;
        }
        let dir = CStr::from_ptr(pwd.pw_dir).to_str().ok()?;
        if dir.is_empty() {
            return None;
        }
        Some(PathBuf::from(dir))
    }
}

/// The harness record of session `sid`: `<home>/.claude/projects/*/<sid>.jsonl`.
pub fn record_path(home: &std::path::Path, sid: &str) -> Option<PathBuf> {
    if sid.is_empty() || sid.contains('/') || sid.contains("..") {
        return None;
    }
    newest_record(
        &home.join(".claude").join("projects"),
        &format!("{sid}.jsonl"),
    )
}

/// The record of harness session `sid` exactly as koto finds it for a
/// typed reply: the one regular file `<home>/.claude/projects/<dir>/<sid>.jsonl`,
/// with `<dir>` a real directory. `None` when there is none or more than
/// one, where koto refuses too.
pub fn single_record(home: &std::path::Path, sid: &str) -> Option<PathBuf> {
    if sid.is_empty() || sid.contains('/') || sid.contains("..") {
        return None;
    }
    let root = std::fs::canonicalize(home.join(".claude").join("projects")).ok()?;
    let name = format!("{sid}.jsonl");
    let mut found = std::fs::read_dir(&root)
        .ok()?
        .flatten()
        .map(|e| e.path())
        .filter(|d| std::fs::symlink_metadata(d).is_ok_and(|m| m.is_dir()))
        .map(|d| d.join(&name))
        .filter(|c| std::fs::symlink_metadata(c).is_ok_and(|m| m.is_file()));
    let one = found.next()?;
    found.next().is_none().then_some(one)
}

/// The newest `<projects>/*/<name>` by modification time. A session's record
/// can sit under more than one project directory (a resume from another
/// working directory leaves an older copy behind), and the copy the harness
/// is writing now is the one last modified, whatever its directory is named.
/// Equal times fall back to the path, so the choice is stable.
pub fn newest_record(projects: &std::path::Path, name: &str) -> Option<PathBuf> {
    std::fs::read_dir(projects)
        .ok()?
        .filter_map(Result::ok)
        .map(|e| e.path().join(name))
        .filter_map(|p| {
            let m = std::fs::metadata(&p).ok()?;
            m.is_file().then(|| (m.modified().ok(), p))
        })
        .max()
        .map(|(_, p)| p)
}

/// The longest record line read when looking for the latest turn.
const MAX_LINE: u64 = question_guard::MAX_LINE as u64;

/// The harness record of the running session, when it can be found under
/// the harness's own directory (as the guard finds it).
pub fn own_record() -> Option<PathBuf> {
    let id = harness_id()?;
    let dir = question_guard::Env::from_process().harness_dir?;
    let path = newest_record(&dir.join("projects"), &format!("{id}.jsonl"))?;
    question_guard::checked_record_path(path.to_str()?, Some(&dir))
}

/// Give `each` every user entry of a record outside a subagent's sidechain
/// and outside a compaction summary, with the id of the turn it belongs to
/// (its `turnPromptId` or, without one, `promptId`), until it returns true.
/// `None` when the record can't be read to that point.
pub fn user_entries<R: BufRead>(
    mut reader: R,
    mut each: impl FnMut(Option<&str>, &Value) -> bool,
) -> Option<()> {
    let mut line = Vec::new();
    loop {
        line.clear();
        let n = (&mut reader)
            .take(MAX_LINE + 1)
            .read_until(b'\n', &mut line)
            .ok()?;
        if n == 0 {
            return Some(());
        }
        if n as u64 > MAX_LINE && line.last() != Some(&b'\n') {
            // An over-long line: skip the rest of it.
            let mut sink = Vec::new();
            reader.read_until(b'\n', &mut sink).ok()?;
            continue;
        }
        let Ok(e) = serde_json::from_slice::<Value>(&line) else {
            continue;
        };
        if e.get("type").and_then(Value::as_str) != Some("user")
            || e.get("isSidechain") == Some(&Value::Bool(true))
            || e.get("isCompactSummary") == Some(&Value::Bool(true))
        {
            continue;
        }
        let pid = e
            .get("turnPromptId")
            .and_then(Value::as_str)
            .or_else(|| e.get("promptId").and_then(Value::as_str));
        if each(pid, &e) {
            return Some(());
        }
    }
}

/// The id of the latest turn in a record: the turn of its last user entry
/// ([`user_entries`]) that names one.
pub fn latest_turn<R: BufRead>(reader: R) -> Option<String> {
    let mut latest = None;
    user_entries(reader, |pid, _| {
        if let Some(p) = pid.filter(|p| !p.is_empty()) {
            latest = Some(p.to_string());
        }
        false
    })?;
    latest
}

/// The turn `prompt_id` names in the record at `path`, as the guard reads it,
/// with niwa's ledger for this harness session applied, so a prompt niwa put
/// into the session is no more a person's turn here than at the guard; an
/// unknown turn when the record can't be opened.
pub fn turn_in(path: &Path, prompt_id: &str) -> question_guard::Turn {
    turn_as_of(path, prompt_id, u64::MAX).0
}

/// [`turn_in`], read from the record's first `end` bytes only: the turn as it
/// stood when the entry ending there was written. With it, whether the record
/// could be opened and read.
pub fn turn_as_of(path: &Path, prompt_id: &str, end: u64) -> (question_guard::Turn, bool) {
    let ledger = question_guard::ledger::from_process(harness_id().as_deref());
    let Ok(f) = File::open(path) else {
        return (question_guard::Turn::unknown(), false);
    };
    let failed = Cell::new(false);
    let turn = question_guard::turn_from_record_with(
        BufReader::with_capacity(1 << 16, Watched(f.take(end), &failed)),
        prompt_id,
        &ledger,
    );
    (turn, !failed.get())
}

/// A reader that notes a failed read, which the turn the guard makes of the
/// rest doesn't show.
struct Watched<'a, R>(R, &'a Cell<bool>);

impl<R: Read> Read for Watched<'_, R> {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        let n = self.0.read(buf);
        if matches!(&n, Err(e) if e.kind() != std::io::ErrorKind::Interrupted) {
            self.1.set(true);
        }
        n
    }
}

/// The latest turn of the record at `path`: the turn `render` asks about.
/// An unknown turn when the record or its latest turn can't be read.
pub fn latest_turn_in(path: &Path) -> question_guard::Turn {
    let pid = File::open(path)
        .ok()
        .and_then(|f| latest_turn(BufReader::with_capacity(1 << 16, f)));
    match pid {
        Some(p) => turn_in(path, &p),
        None => question_guard::Turn::unknown(),
    }
}

/// The record `answer` reads: this harness session's record under the
/// account's home directory, found from the user database rather than from
/// any variable a process can set, where koto reads the prompt from. `None`
/// with no harness session id, or with `CLAUDE_CONFIG_DIR` set, since the
/// harness then keeps its record where koto doesn't read it.
pub fn answer_record() -> Option<PathBuf> {
    let sid = std::env::var("CLAUDE_CODE_SESSION_ID").unwrap_or_default();
    if sid.is_empty() || std::env::var_os("CLAUDE_CONFIG_DIR").is_some() {
        return None;
    }
    account_home().and_then(|home| record_path(&home, &sid))
}

/// The record koto checks a typed reply against: this harness session's one
/// record under the account's home ([`single_record`]). `None` with
/// no harness session id, or with `CLAUDE_CONFIG_DIR` set, since the harness
/// then keeps its record where koto doesn't read it.
pub fn typed_record() -> Option<PathBuf> {
    let sid = std::env::var("CLAUDE_CODE_SESSION_ID").unwrap_or_default();
    if sid.is_empty() || std::env::var_os("CLAUDE_CONFIG_DIR").is_some() {
        return None;
    }
    account_home().and_then(|home| single_record(&home, &sid))
}

/// The text of the first entry of turn `turn` that is labelled as typed, as
/// koto reads it: `message.content` when it is a string, else the `text` of
/// each text item joined by newlines. Entries [`user_entries`] leaves out are
/// passed over. An entry is labelled as typed as koto and the guard read it
/// ([`typed_label`]). With it, that same entry's time.
pub fn typed_entry<R: BufRead>(reader: R, turn: &str) -> Option<(String, Option<i64>)> {
    let mut found = None;
    user_entries(reader, |pid, e| {
        if pid == Some(turn) && typed_label(e) {
            let text = match e.get("message").and_then(|m| m.get("content")) {
                Some(Value::String(s)) => Some(s.clone()),
                Some(Value::Array(items)) => {
                    let texts: Vec<&str> = items
                        .iter()
                        .filter(|i| i.get("type").and_then(Value::as_str) == Some("text"))
                        .filter_map(|i| i.get("text").and_then(Value::as_str))
                        .collect();
                    (!texts.is_empty()).then(|| texts.join("\n"))
                }
                _ => None,
            };
            let at = e.get("timestamp").and_then(Value::as_str);
            found = text.map(|t| (t, at.and_then(question_guard::parse_timestamp)));
        }
        found.is_some()
    })?;
    found
}

/// The prompt sources a record shows on text a person entered: typed, typed
/// while a turn ran, and an accepted suggestion; koto and the guard accept
/// the same three, and an entry with no `promptSource`.
const TYPED_SOURCES: [&str; 3] = ["typed", "queued", "suggestion_accepted"];

/// Whether entry `e` is labelled as typed by a person, as koto reads it: a
/// `turnOrigin` of `human`, an `origin.kind` of `human` or none, and a
/// `promptSource` among [`TYPED_SOURCES`] or none, on an entry that is
/// neither a hook's row nor a meta entry.
pub fn typed_label(e: &Value) -> bool {
    let is_true = |k: &str| e.get(k) == Some(&Value::Bool(true));
    if e.get("rowSource").and_then(Value::as_str) == Some("hook")
        || is_true("hookText")
        || is_true("isMeta")
    {
        return false;
    }
    let origin = e.get("origin").filter(|v| !v.is_null());
    let kind_human = origin.is_none_or(|o| o.get("kind").and_then(Value::as_str) == Some("human"));
    let source_typed = match e.get("promptSource").filter(|v| !v.is_null()) {
        None => true,
        Some(s) => s.as_str().is_some_and(|s| TYPED_SOURCES.contains(&s)),
    };
    e.get("turnOrigin").and_then(Value::as_str) == Some("human") && kind_human && source_typed
}

#[cfg(test)]
mod newest_record_tests {
    use super::newest_record;
    use std::time::{Duration, SystemTime};

    #[test]
    fn the_newest_copy_wins_over_the_last_by_name() {
        let base = std::env::temp_dir().join(format!("shirabe-newest-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        let (older, newer) = (base.join("z-project"), base.join("a-project"));
        std::fs::create_dir_all(&older).unwrap();
        std::fs::create_dir_all(&newer).unwrap();
        let (o, n) = (older.join("sid.jsonl"), newer.join("sid.jsonl"));
        std::fs::write(&o, "old\n").unwrap();
        std::fs::write(&n, "new\n").unwrap();
        let now = SystemTime::now();
        std::fs::File::options()
            .write(true)
            .open(&o)
            .unwrap()
            .set_modified(now - Duration::from_secs(3600))
            .unwrap();
        std::fs::File::options()
            .write(true)
            .open(&n)
            .unwrap()
            .set_modified(now)
            .unwrap();
        let got = newest_record(&base, "sid.jsonl");
        std::fs::remove_dir_all(&base).unwrap();
        assert_eq!(got, Some(n));
    }
}
