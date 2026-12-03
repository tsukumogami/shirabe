//! Where a `shirabe question` command records when `--in` is left off, and
//! what the turn it runs in allows.
//!
//! A session no workflow drives needs no koto session of its own: it is a
//! position through the koto anchor of its harness session. So a command run
//! without `--in` records in the one workflow session the harness session
//! drives, and otherwise in that harness session's anchor, opened with
//! `koto session anchor open` when none exists. An explicit `--in` always
//! wins.
//!
//! The harness session is `CLAUDE_CODE_SESSION_ID`. Its anchor is the
//! newest of its anchors (`anchor-<id>`, or a successor `anchor-<id>-s<n>`)
//! that `koto session list` shows; `KOTO_ANCHOR` is not consulted, since a
//! stale value would name a replaced anchor. The workflow sessions it drives are the
//! live koto sessions holding a held-by link to that anchor, as
//! `koto session hierarchy` reports them. A command that only reads opens
//! no anchor: with none, it has no position of its own.
//!
//! The turn a command runs in is read from the harness record the way the
//! question guard reads it (`crate::question_guard`): the record is the
//! harness session's `.jsonl` under the harness's own directory, and the
//! turn is the latest one in it.

use std::fs::File;
use std::io::{BufRead, BufReader, Read};
use std::path::PathBuf;

use serde_json::Value;

use super::{koto, name_ok, run_mode, Failure, RunMode, EXIT_NO_PERSON};
use crate::question_guard;

/// How the recording session was found.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum How {
    /// `--in` named it.
    Given,
    /// The one workflow session the harness session drives.
    Driven,
    /// The harness session's anchor.
    Anchor,
}

impl How {
    pub fn as_str(self) -> &'static str {
        match self {
            How::Given => "given",
            How::Driven => "driven",
            How::Anchor => "anchor",
        }
    }
}

/// A resolved session: its name and how it was found.
#[derive(Debug, Clone)]
pub struct Resolved {
    pub name: String,
    pub how: How,
    /// The anchor was created by this resolution (`opened=new` or
    /// `reopened`): the only anchor a refused write may remove. Another
    /// command in the same harness session can still write to it meanwhile,
    /// which is why [`discard_unused`] checks it holds nothing first.
    pub opened: bool,
}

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

/// Whether `name` is the anchor of harness session `id`, or a successor of
/// it, and which successor (1 for the anchor itself).
fn anchor_rank(name: &str, id: &str) -> Option<u64> {
    let base = format!("anchor-{id}");
    if name == base {
        return Some(1);
    }
    let n = name.strip_prefix(&base)?.strip_prefix("-s")?;
    if n.is_empty() || !n.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    n.parse().ok()
}

/// The harness session's anchor, when one exists: read only. The store's
/// listing decides, taking the highest-ranked anchor of this harness session
/// it lists, so `KOTO_ANCHOR` is not consulted: a stale value (an anchor a
/// successor replaced, or one no longer listed) would otherwise be taken.
fn existing_anchor(id: &str) -> Result<Option<String>, Failure> {
    let listed = koto::run(&["session", "list"])?;
    let mut best: Option<(u64, String)> = None;
    for s in listed.as_array().map(Vec::as_slice).unwrap_or_default() {
        if s.get("kind").and_then(Value::as_str) != Some("anchor") {
            continue;
        }
        let Some(name) = s.get("id").and_then(Value::as_str) else {
            continue;
        };
        if let Some(rank) = anchor_rank(name, id) {
            if best.as_ref().is_none_or(|(r, _)| rank > *r) {
                best = Some((rank, name.to_string()));
            }
        }
    }
    Ok(best.map(|(_, n)| n))
}

/// Open (or continue) the harness session's anchor and return its name, and
/// whether this open created it: koto prints `opened=new` for a first open
/// and `opened=reopened` for one that was removed and is created again.
fn open_anchor(id: &str) -> Result<(String, bool), Failure> {
    let arg = format!("--harness-session={id}");
    let out = koto::run_raw(&["session", "anchor", "open", &arg, "--source=other"])?;
    let text = String::from_utf8_lossy(&out);
    let name = text
        .lines()
        .find_map(|l| l.strip_prefix("anchor="))
        .map(str::trim)
        .filter(|n| name_ok(n))
        .map(str::to_string)
        .ok_or_else(|| {
            Failure::new(
                super::EXIT_KOTO_REFUSED,
                "koto_output",
                "koto session anchor open printed no anchor name",
            )
        })?;
    let created = text
        .lines()
        .find_map(|l| l.strip_prefix("opened="))
        .map(str::trim)
        .is_some_and(|o| o == "new" || o == "reopened");
    Ok((name, created))
}

/// Remove the anchor a write opened when the write was refused and the
/// anchor holds no decision, so a refused command leaves no empty anchor
/// behind. Only an anchor this command created is touched, and only when
/// koto lists no decision in it: a write that recorded something before it
/// failed keeps its anchor. Two guards keep an answer from being lost: the
/// empty listing here, and `koto session cleanup` without `--force`, which
/// refuses a session holding a question, its answer or a pass-up even if one
/// lands between the two calls. Returns whether the anchor was removed. A failed
/// read or removal leaves the anchor as it is, open and empty, which the next
/// command in the harness session reuses.
pub fn discard_unused(r: &Resolved) -> bool {
    if !r.opened || r.how != How::Anchor {
        return false;
    }
    let Ok(listed) = koto::run(&["decisions", "list", "--format=v1", "--", &r.name]) else {
        return false;
    };
    let empty = listed
        .get("decisions")
        .and_then(Value::as_array)
        .is_some_and(Vec::is_empty);
    empty && koto::run_raw(&["session", "cleanup", "--", &r.name]).is_ok()
}

/// The live workflow sessions holding a held-by link to `anchor`.
fn driven(anchor: &str) -> Result<Vec<String>, Failure> {
    let h = koto::run(&["session", "hierarchy", "--json", "--", anchor])?;
    let mut out: Vec<String> = Vec::new();
    for m in h
        .get("members")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default()
    {
        let Some(name) = m.get("name").and_then(Value::as_str) else {
            continue;
        };
        if m.get("kind").and_then(Value::as_str) != Some("koto_session")
            || m.get("alive").and_then(Value::as_bool) != Some(true)
        {
            continue;
        }
        let held = m
            .get("joined_by")
            .and_then(Value::as_array)
            .map(Vec::as_slice)
            .unwrap_or_default()
            .iter()
            .any(|j| {
                j.get("via").and_then(Value::as_str) == Some("held-by link")
                    && j.get("holder").and_then(Value::as_str) == Some(name)
                    && j.get("target").and_then(Value::as_str) == Some(anchor)
            });
        if held && !out.iter().any(|o| o == name) {
            out.push(name.to_string());
        }
    }
    out.sort();
    Ok(out)
}

fn no_harness() -> Failure {
    Failure::usage(
        "--in was left off and no harness session (CLAUDE_CODE_SESSION_ID) names one to resolve; give --in <session>",
    )
}

/// Where a command that writes records: `--in` when given, else the one
/// workflow session the harness session drives, else its anchor, opened when
/// none exists. `avoid` names a session the command may not record in (the
/// question's raiser, for an answer): resolving to it falls back to the
/// anchor.
pub fn for_write(given: Option<&str>, avoid: Option<&str>) -> Result<Resolved, Failure> {
    if let Some(g) = given {
        return Ok(Resolved {
            name: g.to_string(),
            how: How::Given,
            opened: false,
        });
    }
    let id = harness_id().ok_or_else(no_harness)?;
    if let Some(anchor) = existing_anchor(&id)? {
        let d = driven(&anchor)?;
        if let [one] = d.as_slice() {
            if Some(one.as_str()) != avoid {
                return Ok(Resolved {
                    name: one.clone(),
                    how: How::Driven,
                    opened: false,
                });
            }
        }
    }
    let (name, opened) = open_anchor(&id)?;
    Ok(Resolved {
        name,
        how: How::Anchor,
        opened,
    })
}

/// Where a write that only an existing session can make records: `--in`
/// when given, else the one workflow session the harness session drives,
/// else its anchor when one exists. `None` when there is neither: it opens
/// nothing, since a new anchor is not the session such a write needs.
pub fn for_write_existing(given: Option<&str>) -> Result<Option<Resolved>, Failure> {
    if given.is_none() && harness_id().is_none() {
        return Err(no_harness());
    }
    for_read(given)
}

/// Where a command that only reads stands: `--in` when given, else the one
/// workflow session the harness session drives, else its anchor when one
/// exists, else nowhere (`None`). It opens nothing.
pub fn for_read(given: Option<&str>) -> Result<Option<Resolved>, Failure> {
    if let Some(g) = given {
        return Ok(Some(Resolved {
            name: g.to_string(),
            how: How::Given,
            opened: false,
        }));
    }
    let Some(id) = harness_id() else {
        return Ok(None);
    };
    let Some(anchor) = existing_anchor(&id)? else {
        return Ok(None);
    };
    let d = driven(&anchor)?;
    if let [one] = d.as_slice() {
        return Ok(Some(Resolved {
            name: one.clone(),
            how: How::Driven,
            opened: false,
        }));
    }
    Ok(Some(Resolved {
        name: anchor,
        how: How::Anchor,
        opened: false,
    }))
}

/// Like [`for_read`], for a read that needs a session: with none to stand
/// in, a usage error rather than an anchor opened for a read.
pub fn for_read_required(given: Option<&str>) -> Result<Resolved, Failure> {
    for_read(given)?.ok_or_else(|| {
        Failure::usage(
            "--in was left off and this harness session has no koto session or anchor to read; give --in <session>",
        )
    })
}

// ---------------------------------------------------------------------------
// The turn

/// The longest record line read when looking for the latest turn.
const MAX_LINE: u64 = question_guard::MAX_LINE as u64;

/// The harness record of the running session, when it can be found under
/// the harness's own directory (as the guard finds it).
fn own_record() -> Option<PathBuf> {
    let id = harness_id()?;
    let dir = question_guard::Env::from_process().harness_dir?;
    let projects = dir.join("projects");
    let name = format!("{id}.jsonl");
    let mut found: Vec<PathBuf> = std::fs::read_dir(&projects)
        .ok()?
        .filter_map(Result::ok)
        .map(|e| e.path().join(&name))
        .filter(|p| p.is_file())
        .collect();
    found.sort();
    let path = found.pop()?;
    question_guard::checked_record_path(path.to_str()?, Some(&dir))
}

/// The id of the latest turn in a record: the `turnPromptId` (or, without
/// one, `promptId`) of its last user entry outside a subagent's sidechain
/// and outside a compaction summary.
pub fn latest_turn<R: BufRead>(mut reader: R) -> Option<String> {
    let mut latest = None;
    let mut line = Vec::new();
    loop {
        line.clear();
        let n = (&mut reader)
            .take(MAX_LINE + 1)
            .read_until(b'\n', &mut line)
            .ok()?;
        if n == 0 {
            break;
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
        if let Some(p) = pid.filter(|p| !p.is_empty()) {
            latest = Some(p.to_string());
        }
    }
    latest
}

/// The latest turn of this session's own record, as the guard reads it; an
/// unknown turn when the record or its latest turn can't be found.
fn own_latest_turn() -> question_guard::Turn {
    let read = || {
        let path = own_record()?;
        let pid = latest_turn(BufReader::with_capacity(1 << 16, File::open(&path).ok()?))?;
        Some(question_guard::turn_from_record(
            BufReader::with_capacity(1 << 16, File::open(&path).ok()?),
            &pid,
        ))
    };
    read().unwrap_or_else(question_guard::Turn::unknown)
}

/// Why no prompt may be opened here, or `None` when one may. It applies the
/// guard's own rule (`question_guard::turn_allows_prompt`) to the latest turn
/// of this session's record, with the run mode as `answer` reads it and the
/// dispatch mode as the guard reads it (`NIWA_DISPATCH_MODE`), so render and
/// the guard agree: a person's later turn, or a turn no person typed soon
/// after one, allows a prompt in any session; a typed opening turn, a
/// dispatch brief among them, is allowed when niwa marked the dispatch
/// interactive; and any other turn the record can't place follows the run
/// mode.
pub fn no_person_turn() -> Option<&'static str> {
    let mode = match run_mode() {
        RunMode::Unattended => question_guard::RunMode::Unattended,
        RunMode::Attended => question_guard::RunMode::Attended,
        RunMode::Unknown => question_guard::RunMode::Unknown,
    };
    let turn = own_latest_turn();
    (!question_guard::turn_allows_prompt(
        &turn,
        mode,
        question_guard::DispatchMode::from_process(),
        question_guard::wall_clock_ms(),
    ))
    .then_some("no person has typed in this session recently enough to answer a prompt")
}

/// Refuse prompt input when no person can answer it now.
pub fn require_person_turn() -> Result<(), Failure> {
    match no_person_turn() {
        None => Ok(()),
        Some(why) => Err(Failure::new(
            EXIT_NO_PERSON,
            "no_person_turn",
            format!(
                "{why}, so no prompt input is printed: the questions wait on the record. \
List them with `shirabe question pending`, and present them when a person types /shirabe:pending."
            ),
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn anchors_and_successors() {
        assert_eq!(anchor_rank("anchor-abc", "abc"), Some(1));
        assert_eq!(anchor_rank("anchor-abc-s3", "abc"), Some(3));
        assert_eq!(anchor_rank("anchor-abc-closed", "abc"), None);
        assert_eq!(anchor_rank("anchor-abcd", "abc"), None);
        assert_eq!(anchor_rank("anchor-abc-s", "abc"), None);
        assert_eq!(anchor_rank("worker", "abc"), None);
    }

    #[test]
    fn the_latest_turn_skips_sidechains_and_summaries() {
        let rows = [
            r#"{"type":"user","promptId":"P1","turnPromptId":"P1"}"#,
            r#"{"type":"assistant","promptId":"P9"}"#,
            r#"{"type":"user","promptId":"P2"}"#,
            r#"{"type":"user","promptId":"P3","isSidechain":true}"#,
            r#"{"type":"user","promptId":"P4","isCompactSummary":true}"#,
        ]
        .join("\n");
        assert_eq!(latest_turn(rows.as_bytes()).as_deref(), Some("P2"));
        assert_eq!(latest_turn(&b""[..]), None);
    }
}
