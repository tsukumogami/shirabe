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
//! Whether a person can answer is one rule, [`person_can_answer`], applied
//! to a turn of the harness session's record: by `render` to the latest turn,
//! and by `answer` to the turn its question-tool call's result is recorded
//! in. `answer` reads the record koto reads, under the account's home
//! directory ([`answer_record`]). `render` reads that same record in a
//! session that reads as unattended, and otherwise the one the question
//! guard reads (`crate::question_guard`), under the harness's own directory.

use std::cell::Cell;
use std::fs::File;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};

use serde_json::{json, Value};

use super::{answer, koto, late, name_ok, run_mode, CauseKind, Failure, RunMode, EXIT_NO_PERSON};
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
    /// The anchor a listing's tree is read from: the harness session's, for
    /// a `Driven` resolution, or one the session `--in` names is held by,
    /// once [`for_listing`] looked it up. What waits on the anchor, and what
    /// was dispatched from it, is not at or below the workflow. `None`
    /// otherwise.
    pub anchor: Option<String>,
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

/// Whether the calling harness session holds `name`: its anchor (or a
/// successor of it), or a live workflow session holding a held-by link to
/// it. koto stamps a write's writer from the session `--in` names and can't
/// tell who called, so this is the one check that the caller is the session
/// it names. `None` when no harness session (CLAUDE_CODE_SESSION_ID) is set.
pub fn caller_holds(name: &str) -> Result<Option<bool>, Failure> {
    let Some(id) = harness_id() else {
        return Ok(None);
    };
    if anchor_rank(name, &id).is_some() {
        return Ok(Some(true));
    }
    let Some(anchor) = existing_anchor(&id)? else {
        return Ok(Some(false));
    };
    if anchor == name {
        return Ok(Some(true));
    }
    Ok(Some(driven(&anchor)?.iter().any(|d| d == name)))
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
/// anchor, which is returned even when it is `avoid` itself, since there is
/// nowhere further to fall back to.
pub fn for_write(given: Option<&str>, avoid: Option<&str>) -> Result<Resolved, Failure> {
    if let Some(g) = given {
        return Ok(Resolved {
            name: g.to_string(),
            how: How::Given,
            opened: false,
            anchor: None,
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
                    anchor: Some(anchor.clone()),
                });
            }
        }
    }
    let (name, opened) = open_anchor(&id)?;
    Ok(Resolved {
        name,
        how: How::Anchor,
        opened,
        anchor: None,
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
            anchor: None,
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
            anchor: Some(anchor.clone()),
        }));
    }
    Ok(Some(Resolved {
        name: anchor,
        how: How::Anchor,
        opened: false,
        anchor: None,
    }))
}

/// Where a listing stands: the session it is for, and what else of that
/// session's tree it has to read or say it didn't.
#[derive(Default)]
pub struct Listing {
    pub resolved: Option<Resolved>,
    /// Further anchors the session is held by, whose trees are read beside
    /// the position's.
    pub also: Vec<String>,
    /// What the lookup left unread, as elements of a combined read's
    /// `unread`, so it never reads as nothing waiting.
    pub unread: Vec<Value>,
}

/// Where a listing stands, as [`for_read`] resolves it, with the anchors of
/// the run it is for looked up too, whether `--in` names the run or the
/// harness session drives it: a child hangs off its dispatcher's run or off
/// its anchor, and only the anchor's tree holds both. koto links a run to
/// the anchor of every harness session that ticks it, so there can be
/// several, and what an earlier one dispatched stays below that one. The
/// calling harness session's own comes first. When the lookup fails the
/// listing reads from the anchor it has, else the session itself, and says
/// the rest is unread. A listing that resolved to an anchor is for that
/// anchor, and looks none up.
pub fn for_listing(given: Option<&str>) -> Result<Listing, Failure> {
    let mut l = Listing {
        resolved: for_read(given)?,
        ..Listing::default()
    };
    let Some(r) = l
        .resolved
        .as_mut()
        .filter(|r| matches!(r.how, How::Given | How::Driven))
    else {
        return Ok(l);
    };
    match anchors_of(&r.name) {
        Ok(mut anchors) => {
            if let Some(id) = harness_id() {
                // Stable, so the rest keep their order by name.
                anchors.sort_by_key(|a| std::cmp::Reverse(anchor_rank(a, &id)));
            }
            if r.anchor.is_none() {
                r.anchor = anchors.first().cloned();
            }
            anchors.retain(|a| Some(a) != r.anchor.as_ref());
            l.also = anchors;
        }
        Err(e) => l.unread.push(json!({
            "machine": "this machine",
            "part": match &r.anchor {
                Some(a) => format!("the trees of {}'s anchors other than {a}", r.name),
                None => format!("the tree of {}'s anchor", r.name),
            },
            "reason": format!("its anchors could not be looked up: {}", e.error),
        })),
    }
    Ok(l)
}

/// The anchors `session` holds a held-by link to, by name. Only an anchor
/// koto still lists counts, closed or not: a removed one has no tree to
/// read. The session itself may have ended.
fn anchors_of(session: &str) -> Result<Vec<String>, koto::Refused> {
    let h = koto::run(&["session", "hierarchy", "--json", "--", session])?;
    let members = h
        .get("members")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default();
    let is = |v: &Value, k: &str, want: &str| v.get(k).and_then(Value::as_str) == Some(want);
    let mut out: Vec<String> = members
        .iter()
        .filter(|m| is(m, "name", session))
        .filter_map(|m| m.get("joined_by").and_then(Value::as_array))
        .flatten()
        .filter(|j| is(j, "via", "held-by link") && is(j, "holder", session))
        .filter_map(|j| j.get("target").and_then(Value::as_str))
        .filter(|t| {
            members
                .iter()
                .any(|m| is(m, "name", t) && is(m, "kind", "anchor"))
        })
        .map(str::to_string)
        .collect();
    out.sort();
    out.dedup();
    Ok(out)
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
    let path = answer::newest_record(&dir.join("projects"), &format!("{id}.jsonl"))?;
    question_guard::checked_record_path(path.to_str()?, Some(&dir))
}

/// Give `each` every user entry of a record outside a subagent's sidechain
/// and outside a compaction summary, with the id of the turn it belongs to
/// (its `turnPromptId` or, without one, `promptId`), until it returns true.
/// `None` when the record can't be read to that point.
fn user_entries<R: BufRead>(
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
fn turn_in(path: &Path, prompt_id: &str) -> question_guard::Turn {
    turn_as_of(path, prompt_id, u64::MAX).0
}

/// [`turn_in`], read from the record's first `end` bytes only: the turn as it
/// stood when the entry ending there was written. With it, whether the record
/// could be opened and read.
fn turn_as_of(path: &Path, prompt_id: &str, end: u64) -> (question_guard::Turn, bool) {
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

/// Whether a person can answer a prompt opened in `turn`: the one rule
/// `render` (every form), `answer` and the question guard share, so a prompt
/// is put to a person only where one is there to answer it. Whether koto then
/// records the answer is koto's: it refuses one recorded in the session that
/// raised the question.
///
/// It asks whether a person is attending the session, not what started the
/// turn: it is the guard's own rule (`question_guard::turn_allows_prompt`).
/// A turn a person typed after the session's opening turn counts in every
/// session. So does a turn no person typed (a background-task notice, another
/// session's message, a wake-up, a hook's continuation, or a turn whose skill
/// the agent invoked through the Skill tool) while a person who typed in the
/// session within the guard's patience may still be there. In a session that
/// reads as unattended (`KOTO_RUN_MODE=unattended` or
/// `CLAUDE_CODE_SESSION_ATTENDED=0`, which a background session reads for its
/// whole life, attached or not) only typing after the opening turn starts
/// that clock, so a dispatch brief never does, and a person attached to a
/// background session who typed there counts as attending it. An opening
/// turn counts only where the guard lets it ask (outside an unattended
/// session, or in one niwa marked interactive), and a turn the record can't
/// place counts only outside an unattended session.
///
/// koto checks the answer itself: the reply must be the question tool's
/// result from the person, in this harness session's own conversation.
pub fn person_can_answer(
    turn: &question_guard::Turn,
    mode: RunMode,
    dispatch_mode: question_guard::DispatchMode,
    now_ms: Option<i64>,
) -> bool {
    let mode = match mode {
        RunMode::Unattended => question_guard::RunMode::Unattended,
        RunMode::Attended => question_guard::RunMode::Attended,
        RunMode::Unknown => question_guard::RunMode::Unknown,
    };
    question_guard::turn_allows_prompt(turn, mode, dispatch_mode, now_ms)
}

/// Why `answer` won't record a pick as a person's.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NotAnswered {
    /// The call sits in a turn [`person_can_answer`] refuses, or in none that
    /// could be read or placed; the kind says which.
    NoPerson(CauseKind),
    /// No record was found, so nothing says when the pick was made.
    NoRecord,
    /// The call sits in an earlier turn, and what the record holds after it
    /// leaves open whether the pick still stands.
    Doubt(late::Doubt),
}

/// Whether the pick made at `position` of question-tool call `call` is a
/// person's to record, reading the record koto reads (`None` when it can't
/// be found), and what the owner typed since they made it: empty for a pick
/// from the latest turn, or when they typed nothing. The caller has those
/// messages read before it records the pick.
///
/// The call's turn has to pass [`person_can_answer`], the rule `render`
/// applies before it prints the prompt. For a call from an earlier turn that
/// is judged as of the pick, so neither the wait before a retry nor anything
/// typed since changes it, and what the record holds after the pick has to
/// leave no [`late::Doubt`]. With no record there is nothing to judge the
/// pick by, and it is refused. A record that holds no result for the call in
/// the session's own conversation holds no pick either: that is refused here
/// in an unattended session, and by koto in any other, which reads the same
/// record, names the check that failed and keeps the owner's pick where there
/// is one (a call a subagent made).
pub fn answer_verdict(
    record: Option<&Path>,
    call: &str,
    position: usize,
    mode: RunMode,
    dispatch_mode: question_guard::DispatchMode,
    now_ms: Option<i64>,
) -> Result<Vec<late::Typed>, NotAnswered> {
    let (pick, whole) = record.map_or((None, false), |path| late::look(path, call, position));
    let pick = record.zip(pick);
    let ((turn, turn_read), now_ms) = match &pick {
        Some((path, p)) if p.ended => (turn_as_of(path, &p.turn, p.end), p.at.or(now_ms)),
        Some((path, p)) => (turn_as_of(path, &p.turn, u64::MAX), now_ms),
        None => ((question_guard::Turn::unknown(), whole), now_ms),
    };
    if !person_can_answer(&turn, mode, dispatch_mode, now_ms) {
        let placed = pick.as_ref().map(|(_, p)| p).filter(|p| !p.turn.is_empty());
        // Once the pick's turn ends it is judged as of the pick, so with a
        // person there at the time the same command records it then.
        let there_then = placed.is_some_and(|p| {
            !p.ended && p.at.is_some() && person_can_answer(&turn, mode, dispatch_mode, p.at)
        });
        let read = if placed.is_some() { turn_read } else { whole };
        let unknown = turn.origin == question_guard::Origin::Unknown;
        return Err(NotAnswered::NoPerson(if !read {
            CauseKind::Unread
        } else if placed.is_none() || unknown || there_then {
            CauseKind::Unclear
        } else {
            CauseKind::Refused
        }));
    }
    match pick {
        Some((_, p)) if p.ended => p.since.map_err(NotAnswered::Doubt),
        // The same question put again in the pick's own turn.
        Some((_, p)) if p.since == Err(late::Doubt::AskedAgain) => {
            Err(NotAnswered::Doubt(late::Doubt::AskedAgain))
        }
        None if record.is_none() => Err(NotAnswered::NoRecord),
        _ => Ok(Vec::new()),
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
    answer::account_home().and_then(|home| answer::record_path(&home, &sid))
}

/// Whether `render` may print a prompt, from `record` (`None` when it can't
/// be found): [`person_can_answer`] applied to the record's latest turn, the
/// turn a prompt opened now would be answered in. With no record the turn is
/// unknown, which an unattended session refuses and any other allows.
pub fn render_verdict(
    record: Option<&Path>,
    mode: RunMode,
    dispatch_mode: question_guard::DispatchMode,
    now_ms: Option<i64>,
) -> bool {
    let turn = record
        .map(latest_turn_in)
        .unwrap_or_else(question_guard::Turn::unknown);
    person_can_answer(&turn, mode, dispatch_mode, now_ms)
}

/// Why no prompt may be opened here, or `None` when one may: the negation of
/// [`render_verdict`], with the run mode as `answer` reads it and the
/// dispatch mode as the guard reads it (`NIWA_DISPATCH_MODE`). In a session
/// that reads as unattended it reads the record `answer` reads
/// ([`answer_record`]), so the two commands judge the same turn of the same
/// record, and where `answer` can't find one neither prints nor records.
/// In any other session it reads the record where the guard finds it, and
/// with none it doesn't refuse, leaving the guard as the check at the prompt
/// itself.
pub fn no_person_turn() -> Option<&'static str> {
    let mode = run_mode();
    let record = if mode == RunMode::Unattended {
        answer_record()
    } else {
        own_record()
    };
    (!render_verdict(
        record.as_deref(),
        mode,
        question_guard::DispatchMode::from_process(),
        question_guard::wall_clock_ms(),
    ))
    .then_some("no person has typed in this session recently enough to answer a prompt")
}

/// Whether a turn shows the owner typed it: labelled as typed and placed
/// after the session's opening turn. The opening turn never shows it, since
/// a dispatch brief carries the same label as a typed first prompt, and
/// neither does a turn no person typed, however recently a person typed
/// before it, nor a turn whose origin the record doesn't establish.
pub fn owner_typed(turn: &question_guard::Turn) -> bool {
    turn.origin == question_guard::Origin::TypedLabel && !turn.opening
}

/// Why no write that only the owner makes may be recorded here, or `None`
/// when the latest turn of this harness session's record is one the owner
/// typed ([`owner_typed`]). Stricter than [`no_person_turn`], which lets a
/// prompt open wherever a person may be attending and leaves the rest to the
/// question guard at the prompt: a write such as an adoption has no prompt
/// behind it, so nothing else would check it. It refuses when no harness
/// record can be read (an unattended run reads only the record under the
/// account's home that `answer` reads, never one a variable points at), and
/// when the record's latest turn isn't one the owner typed.
pub fn no_owner_typed_turn() -> Option<&'static str> {
    owner_typed_record().err()
}

/// The record [`no_owner_typed_turn`] reads, when its latest turn is one the
/// owner typed; otherwise why not.
fn owner_typed_record() -> Result<PathBuf, &'static str> {
    let mode = run_mode();
    let record = if mode == RunMode::Unattended {
        answer_record()
    } else {
        own_record().or_else(answer_record)
    };
    let Some(path) = record else {
        return Err("no harness record of this session can be read to show a turn the owner typed");
    };
    if !owner_typed(&latest_turn_in(&path)) {
        return Err(NOT_OWNER_TYPED);
    }
    Ok(path)
}

const NOT_OWNER_TYPED: &str = "the latest turn of this session is not one the owner typed";

/// The record koto checks a typed reply against: this harness session's one
/// record under the account's home ([`answer::single_record`]). `None` with
/// no harness session id, or with `CLAUDE_CONFIG_DIR` set, since the harness
/// then keeps its record where koto doesn't read it.
fn typed_record() -> Option<PathBuf> {
    let sid = std::env::var("CLAUDE_CODE_SESSION_ID").unwrap_or_default();
    if sid.is_empty() || std::env::var_os("CLAUDE_CONFIG_DIR").is_some() {
        return None;
    }
    answer::account_home().and_then(|home| answer::single_record(&home, &sid))
}

/// The latest turn of this session when the owner typed it: its id and the
/// text they typed. The same test as [`no_owner_typed_turn`], applied to the
/// record koto reads ([`typed_record`]), so shirabe never hands koto a turn
/// from a record koto can't find; koto then checks the turn again. A run
/// that reads unattended has no owner there to type, and koto refuses it
/// too.
pub struct TypedTurn {
    pub turn: String,
    pub text: String,
    /// When `text` was typed, in milliseconds since the epoch; `None` when
    /// its entry carries no time that can be read. A message queued into the
    /// turn later doesn't move it.
    pub at: Option<i64>,
}

/// Why this session's latest turn gives no [`TypedTurn`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NoTypedTurn {
    Unattended,
    NoRecord,
    /// The turn holds a message another session sent.
    Peer,
    /// A schedule started the turn, or niwa's ledger says a program sent it.
    WakeUp,
    /// The turn is labelled as typed and is the session's opening one.
    Opening,
    /// Any other turn the record doesn't show the owner typed.
    Other,
    /// The owner typed the turn and its text can't be read.
    NoText,
}

impl NoTypedTurn {
    /// The reason in words; which kind of turn it was isn't told apart.
    pub fn why(self) -> &'static str {
        match self {
            NoTypedTurn::Unattended => {
                "this session runs unattended, so no turn in it is a reply the owner typed"
            }
            NoTypedTurn::NoRecord => "this session's record can't be read where koto reads it (one record for this harness session under the account's home, with CLAUDE_CONFIG_DIR unset)",
            NoTypedTurn::Peer
            | NoTypedTurn::WakeUp
            | NoTypedTurn::Opening
            | NoTypedTurn::Other => NOT_OWNER_TYPED,
            NoTypedTurn::NoText => {
                "the text of the latest turn the owner typed can't be read from this session's record"
            }
        }
    }
}

/// [`TypedTurn`] for this session's latest turn, or why there is none.
pub fn owner_typed_turn() -> Result<TypedTurn, NoTypedTurn> {
    if run_mode() == RunMode::Unattended {
        return Err(NoTypedTurn::Unattended);
    }
    let path = typed_record().ok_or(NoTypedTurn::NoRecord)?;
    let open = || {
        File::open(&path)
            .ok()
            .map(|f| BufReader::with_capacity(1 << 16, f))
    };
    let turn = open().and_then(latest_turn).ok_or(NoTypedTurn::Other)?;
    let read = turn_in(&path, &turn);
    if !owner_typed(&read) {
        return Err(open().map_or(NoTypedTurn::Other, |r| not_owner_typed(r, &turn, &read)));
    }
    let (text, at) = open()
        .and_then(|r| typed_entry(r, &turn))
        .ok_or(NoTypedTurn::NoText)?;
    Ok(TypedTurn { turn, text, at })
}

/// Which kind of turn `turn` is, once [`owner_typed`] has refused what the
/// guard `read` of it. This only names the refusal; it decides nothing.
fn not_owner_typed<R: BufRead>(reader: R, turn: &str, read: &question_guard::Turn) -> NoTypedTurn {
    use question_guard::Origin;
    let (mut peer, mut scheduled, mut labels, mut typed) = (false, false, 0, 0);
    let whole = user_entries(reader, |pid, e| {
        if pid == Some(turn) {
            let by = e.get("turnOrigin").and_then(Value::as_str);
            let kind = e.pointer("/origin/kind").and_then(Value::as_str);
            peer |= by == Some("peer") || kind == Some("peer");
            scheduled |= by == Some("scheduled");
            if let Some(origin) = question_guard::classify_entry(e) {
                labels += 1;
                typed += usize::from(origin == Origin::TypedLabel);
            }
        }
        false
    });
    // Every label says typed and the guard still reads it as not typed: niwa's
    // ledger claims the turn for a program.
    let claimed =
        whole.is_some() && labels > 0 && labels == typed && read.origin == Origin::NotTyped;
    if peer {
        NoTypedTurn::Peer
    } else if scheduled || claimed {
        NoTypedTurn::WakeUp
    } else if read.origin == Origin::TypedLabel && read.opening {
        NoTypedTurn::Opening
    } else {
        NoTypedTurn::Other
    }
}

/// The text of the first entry of turn `turn` that is labelled as typed, as
/// koto reads it: `message.content` when it is a string, else the `text` of
/// each text item joined by newlines. Entries [`user_entries`] leaves out are
/// passed over. An entry is labelled as typed as koto and the guard read it
/// ([`typed_label`]). With it, that same entry's time.
fn typed_entry<R: BufRead>(reader: R, turn: &str) -> Option<(String, Option<i64>)> {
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
fn typed_label(e: &Value) -> bool {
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

/// The refusal every command gives where no person is attending: exit 9,
/// code `no_person_turn`, the same from `render` and `answer`, so a caller
/// reads one code whichever refused. `why` says what was read, `what` what
/// came of it.
pub fn no_person_failure(why: &str, what: &str) -> Failure {
    Failure::new(
        EXIT_NO_PERSON,
        "no_person_turn",
        format!(
            "{why}, so {what}: the questions wait on the record. \
List them with `shirabe question pending`, and present them when a person types /shirabe:pending."
        ),
    )
}

/// Refuse prompt input when no person can answer it now.
pub fn require_person_turn() -> Result<(), Failure> {
    match no_person_turn() {
        None => Ok(()),
        Some(why) => Err(no_person_failure(why, "no prompt input is printed")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn typed_text(record: &[u8], turn: &str) -> Option<String> {
        typed_entry(record, turn).map(|(text, _)| text)
    }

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

    #[test]
    fn the_typed_text_is_read_from_the_entry_koto_reads_as_typed() {
        let typed = |source: &str| {
            let source = match source {
                "" => String::new(),
                s => format!(r#","promptSource":"{s}""#),
            };
            [
                r#"{"type":"user","promptId":"P2","isSidechain":false,"message":{"content":[{"type":"tool_result","content":"no"}]}}"#.to_string(),
                format!(
                    r#"{{"type":"user","promptId":"P2","turnPromptId":"P2","isSidechain":false,"turnOrigin":"human","origin":{{"kind":"human"}}{source},"message":{{"content":"go"}}}}"#
                ),
            ]
            .join("\n")
        };
        for source in ["typed", "queued", "suggestion_accepted", ""] {
            assert_eq!(
                typed_text(typed(source).as_bytes(), "P2").as_deref(),
                Some("go"),
                "{source}"
            );
        }
        for source in ["system", "notification"] {
            assert_eq!(typed_text(typed(source).as_bytes(), "P2"), None, "{source}");
        }
        let hook = r#"{"type":"user","promptId":"P2","isSidechain":false,"turnOrigin":"human","promptSource":"typed","rowSource":"hook","message":{"content":"go"}}"#;
        assert_eq!(typed_text(hook.as_bytes(), "P2"), None);
        let peer = r#"{"type":"user","promptId":"P2","isSidechain":false,"turnOrigin":"human","origin":{"kind":"peer"},"message":{"content":"go"}}"#;
        assert_eq!(typed_text(peer.as_bytes(), "P2"), None);
    }

    // -----------------------------------------------------------------------
    // render and answer agree: the same record gives `render` (the latest
    // turn, before the prompt opens) and `answer` (the turn the call sits in,
    // after the person picked) the same verdict, because both apply
    // `person_can_answer`.

    use question_guard::DispatchMode;
    use serde_json::json;

    /// When the person typed, and the clock both verdicts read: five
    /// minutes later, well inside the guard's patience.
    const AT: &str = "2026-12-03T12:00:00.000Z";

    fn now() -> Option<i64> {
        question_guard::parse_timestamp(AT).map(|t| t + 5 * 60 * 1000)
    }

    /// A user entry starting turn `pid` at `index`, with `labels` merged in.
    fn entry(pid: &str, index: u64, labels: Value) -> String {
        let mut e = json!({
            "type": "user",
            "isSidechain": false,
            "promptId": pid,
            "turnPromptId": pid,
            "turnPosition": {"promptIndex": index, "turnIndex": index},
            "timestamp": AT,
            "message": {"role": "user", "content": "text"},
        });
        for (k, v) in labels.as_object().unwrap() {
            e[k] = v.clone();
        }
        e.to_string()
    }

    /// A turn a person typed (a dispatch brief at index 1 carries the same
    /// label).
    fn typed(pid: &str, index: u64) -> String {
        entry(
            pid,
            index,
            json!({"turnOrigin": "human", "origin": {"kind": "human"}, "promptSource": "typed"}),
        )
    }

    fn notification(pid: &str, index: u64) -> String {
        entry(
            pid,
            index,
            json!({"turnOrigin": "task_notification", "origin": {"kind": "task-notification"}, "promptSource": "system"}),
        )
    }

    fn peer(pid: &str, index: u64) -> String {
        entry(
            pid,
            index,
            json!({"turnOrigin": "peer", "origin": {"kind": "peer"}, "promptSource": "system"}),
        )
    }

    fn wake_up(pid: &str, index: u64) -> String {
        entry(
            pid,
            index,
            json!({"turnOrigin": "scheduled", "promptSource": "system"}),
        )
    }

    fn hook(pid: &str, index: u64) -> String {
        entry(
            pid,
            index,
            json!({"rowSource": "hook", "turnOrigin": "human"}),
        )
    }

    /// A message a person typed while a turn was running.
    fn queued_typed() -> String {
        json!({
            "type": "attachment",
            "timestamp": AT,
            "attachment": {"type": "queued_command", "origin": {"kind": "human"}, "prompt": "text"},
        })
        .to_string()
    }

    /// The question-tool call `call` made in turn `pid`, and its result.
    fn asks(pid: &str, call: &str) -> Vec<String> {
        vec![
            json!({"type": "assistant", "message": {"role": "assistant", "content": [
                {"type": "tool_use", "id": call, "name": question_guard::QUESTION_TOOL, "input": {}}
            ]}})
            .to_string(),
            json!({"type": "user", "isSidechain": false, "promptId": pid, "message": {"role": "user", "content": [
                {"type": "tool_result", "tool_use_id": call, "content": "answered"}
            ]}, "toolUseResult": {"questions": [], "answers": {}}})
            .to_string(),
        ]
    }

    fn scratch(rows: &[String]) -> PathBuf {
        let mut rnd = [0u8; 8];
        getrandom::getrandom(&mut rnd).unwrap();
        let hex: String = rnd.iter().map(|b| format!("{b:02x}")).collect();
        let path = std::env::temp_dir().join(format!("shirabe-turns-{hex}.jsonl"));
        std::fs::write(&path, rows.join("\n")).unwrap();
        path
    }

    /// (render's verdict, answer's verdict) for a record whose latest turn
    /// holds question-tool call `call`.
    fn verdicts(
        rows: &[String],
        call: &str,
        mode: RunMode,
        dispatch: DispatchMode,
    ) -> (bool, bool) {
        let path = scratch(rows);
        let render = render_verdict(Some(&path), mode, dispatch, now());
        let answer = answer_verdict(Some(&path), call, 1, mode, dispatch, now()).is_ok();
        let _ = std::fs::remove_file(&path);
        (render, answer)
    }

    fn with_call(mut rows: Vec<String>, pid: &str, call: &str) -> Vec<String> {
        rows.extend(asks(pid, call));
        rows
    }

    #[test]
    fn the_call_turn_is_the_turn_of_its_result_entry() {
        let mut rows = vec![typed("P1", 1)];
        rows.extend(asks("P1", "call1"));
        rows.push(notification("P2", 2));
        rows.extend(asks("P2", "call2"));
        let path = scratch(&rows);
        let turn = |call: &str| {
            let p = late::read(&path, call, 1);
            p.map(|p| p.turn)
        };
        assert_eq!(turn("call1").as_deref(), Some("P1"));
        assert_eq!(turn("call2").as_deref(), Some("P2"));
        assert_eq!(turn("call3"), None);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn a_foreground_attended_session_lets_its_person_answer() {
        for rows in [
            with_call(vec![typed("P1", 1)], "P1", "c"),
            with_call(vec![typed("P1", 1), typed("P2", 2)], "P2", "c"),
        ] {
            assert_eq!(
                verdicts(&rows, "c", RunMode::Attended, DispatchMode::Unmarked),
                (true, true)
            );
        }
    }

    #[test]
    fn an_unattended_session_with_nobody_attached_asks_and_records_nothing() {
        // Its only turn is the dispatch brief, with no interactive mark.
        let rows = with_call(vec![typed("P1", 1)], "P1", "c");
        assert_eq!(
            verdicts(&rows, "c", RunMode::Unattended, DispatchMode::Unmarked),
            (false, false)
        );
        // Nor does a turn the brief's own work started: nobody has typed
        // since the brief, so nobody is attending.
        let rows = with_call(vec![typed("P1", 1), notification("P2", 2)], "P2", "c");
        for dispatch in [DispatchMode::Unmarked, DispatchMode::Interactive] {
            assert_eq!(
                verdicts(&rows, "c", RunMode::Unattended, dispatch),
                (false, false),
                "{dispatch:?}"
            );
        }
    }

    #[test]
    fn a_session_dispatched_for_a_person_asks_in_its_opening_turn_and_records() {
        // The guard lets niwa's interactive dispatch ask in its opening
        // turn, so render and answer agree with it there.
        let rows = with_call(vec![typed("P1", 1)], "P1", "c");
        assert_eq!(
            verdicts(&rows, "c", RunMode::Unattended, DispatchMode::Interactive),
            (true, true)
        );
    }

    #[test]
    fn an_attached_background_session_lets_a_person_answer_in_a_turn_they_typed() {
        let rows = with_call(vec![typed("P1", 1), typed("P2", 2)], "P2", "c");
        for dispatch in [DispatchMode::Unmarked, DispatchMode::Interactive] {
            assert_eq!(
                verdicts(&rows, "c", RunMode::Unattended, dispatch),
                (true, true),
                "{dispatch:?}"
            );
        }
    }

    #[test]
    fn a_turn_a_notice_began_after_the_person_asked_asks_and_records() {
        // The person typed five minutes ago in a background session they
        // are attached to, asking for their questions; the turn that opens
        // the prompt began with a notice, another session's message, a
        // wake-up or a hook's continuation. The person is attending: render
        // prints and answer records, in every run mode.
        let cases = [
            ("notification", notification("P3", 3)),
            ("peer message", peer("P3", 3)),
            ("wake-up", wake_up("P3", 3)),
            ("hook continuation", hook("P3", 3)),
        ];
        for (what, turn) in cases {
            let rows = with_call(vec![typed("P1", 1), typed("P2", 2), turn], "P3", "c");
            for mode in [RunMode::Unattended, RunMode::Attended, RunMode::Unknown] {
                assert_eq!(
                    verdicts(&rows, "c", mode, DispatchMode::Unmarked),
                    (true, true),
                    "{what} {mode:?}"
                );
            }
        }
    }

    #[test]
    fn a_skill_the_agent_invoked_in_a_notice_turn_asks_and_records() {
        // The agent invokes /shirabe:pending through the Skill tool in a
        // turn a notice began, as the person asked a moment before: the
        // skill's text is a meta entry inside that turn, which starts no
        // turn of its own.
        let skill = json!({
            "type": "user", "isSidechain": false, "promptId": "P3", "isMeta": true,
            "sourceToolUseID": "toolu_skill", "timestamp": AT,
            "message": {"role": "user", "content": [{"type": "text", "text": "Base directory for this skill"}]},
        })
        .to_string();
        let rows = with_call(
            vec![typed("P1", 1), typed("P2", 2), notification("P3", 3), skill],
            "P3",
            "c",
        );
        for mode in [RunMode::Unattended, RunMode::Attended] {
            assert_eq!(
                verdicts(&rows, "c", mode, DispatchMode::Unmarked),
                (true, true),
                "{mode:?}"
            );
        }
    }

    #[test]
    fn a_notice_long_after_the_person_last_typed_asks_nothing_and_records_nothing() {
        // The person typed 40 minutes before the clock: past the guard's
        // patience, nobody is known to be attending.
        let late = || question_guard::parse_timestamp(AT).map(|t| t + 40 * 60 * 1000);
        let rows = with_call(
            vec![typed("P1", 1), typed("P2", 2), notification("P3", 3)],
            "P3",
            "c",
        );
        let path = scratch(&rows);
        for mode in [RunMode::Unattended, RunMode::Attended, RunMode::Unknown] {
            assert!(
                !render_verdict(Some(&path), mode, DispatchMode::Unmarked, late()),
                "{mode:?}"
            );
            assert_eq!(
                answer_verdict(Some(&path), "c", 1, mode, DispatchMode::Unmarked, late()),
                Err(NotAnswered::NoPerson(CauseKind::Refused)),
                "{mode:?}"
            );
        }
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn a_message_typed_mid_turn_shows_the_person_attending() {
        // The person typed while the brief's notice turn was running: they
        // are there, so a prompt in that turn is answered by them.
        let rows = with_call(
            vec![typed("P1", 1), notification("P2", 2), queued_typed()],
            "P2",
            "c",
        );
        assert_eq!(
            verdicts(&rows, "c", RunMode::Unattended, DispatchMode::Unmarked),
            (true, true)
        );
    }

    #[test]
    fn a_turn_the_record_cannot_place_records_nothing_unattended() {
        // No result entry for the call, and no record at all.
        let rows = vec![typed("P1", 1), typed("P2", 2)];
        let path = scratch(&rows);
        let verdict = |record: &Path| {
            answer_verdict(
                Some(record),
                "c",
                1,
                RunMode::Unattended,
                DispatchMode::Interactive,
                now(),
            )
        };
        assert_eq!(
            verdict(&path),
            Err(NotAnswered::NoPerson(CauseKind::Unclear))
        );
        let _ = std::fs::remove_file(&path);
        let unread = Err(NotAnswered::NoPerson(CauseKind::Unread));
        let missing = path.with_extension("missing");
        assert_eq!(verdict(&missing), unread);
        // A directory opens, and every read of it fails.
        let dir = path.with_extension("dir");
        std::fs::create_dir(&dir).unwrap();
        let got = verdict(&dir);
        let turn = turn_as_of(&dir, "P1", u64::MAX);
        std::fs::remove_dir(&dir).unwrap();
        assert_eq!(got, unread);
        assert_eq!(turn, (question_guard::Turn::unknown(), false));
        assert!(!person_can_answer(
            &latest_turn_in(&missing),
            RunMode::Unattended,
            DispatchMode::Interactive,
            now()
        ));
        assert_eq!(
            answer_verdict(
                None,
                "c",
                1,
                RunMode::Unattended,
                DispatchMode::Interactive,
                now()
            ),
            unread
        );
        // Render, finding no record `answer` reads, asks nothing either.
        assert!(!render_verdict(
            None,
            RunMode::Unattended,
            DispatchMode::Interactive,
            now()
        ));
        // Outside an unattended session, a pick nothing can place is refused
        // too, and render leaves it to the guard.
        assert_eq!(
            answer_verdict(
                None,
                "c",
                1,
                RunMode::Attended,
                DispatchMode::Unmarked,
                now()
            ),
            Err(NotAnswered::NoRecord)
        );
        assert!(render_verdict(
            None,
            RunMode::Attended,
            DispatchMode::Unmarked,
            now()
        ));
    }

    #[test]
    fn what_the_person_typed_after_an_earlier_pick_comes_back_with_it() {
        // The person picked in turn P2, then typed again in P3 and picked
        // there. P3's pick is from the latest turn; P2's may have been taken
        // back, so what P3 says goes to the caller.
        let mut rows = vec![typed("P1", 1), typed("P2", 2)];
        rows.extend(asks("P2", "old"));
        let mut later: Value = serde_json::from_str(&typed("P3", 3)).unwrap();
        later["uuid"] = json!("m3");
        later["message"] = json!({"role": "user", "content": "carry on"});
        rows.push(later.to_string());
        rows.extend(asks("P3", "new"));
        let path = scratch(&rows);
        for mode in [RunMode::Unattended, RunMode::Attended, RunMode::Unknown] {
            let verdict =
                |call| answer_verdict(Some(&path), call, 1, mode, DispatchMode::Unmarked, now());
            let old = verdict("old").expect("the pick can still be recorded");
            assert_eq!(old.len(), 1, "{mode:?} {old:?}");
            assert_eq!(
                (old[0].id.as_str(), old[0].text.as_str()),
                ("m3", "carry on")
            );
            assert_eq!(verdict("new"), Ok(vec![]), "{mode:?}");
        }
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn attendance_is_judged_when_the_pick_was_made() {
        // A notice ended the pick's turn, and the retry comes hours later:
        // the person was there when they picked.
        let hours_later = question_guard::parse_timestamp(AT).map(|t| t + 5 * 3600 * 1000);
        let with_pick = |first: Vec<String>| {
            let mut rows = first;
            let mut ask = asks("P2", "c");
            let mut result: Value = serde_json::from_str(&ask[1]).unwrap();
            result["timestamp"] = json!(AT);
            ask[1] = result.to_string();
            rows.extend(ask);
            rows.push(notification("P3", 3));
            scratch(&rows)
        };
        let there = with_pick(vec![typed("P1", 1), typed("P2", 2)]);
        // Nobody typed before this pick, and typing afterwards doesn't make
        // someone there when it was made.
        let nobody = with_pick(vec![notification("P1", 1), notification("P2", 2)]);
        let verdict = |path: &Path| {
            answer_verdict(
                Some(path),
                "c",
                1,
                RunMode::Unattended,
                DispatchMode::Unmarked,
                hours_later,
            )
        };
        assert_eq!(verdict(&there), Ok(vec![]));
        assert_eq!(
            verdict(&nobody),
            Err(NotAnswered::NoPerson(CauseKind::Refused))
        );
        let _ = std::fs::remove_file(&there);
        let _ = std::fs::remove_file(&nobody);
    }

    #[test]
    fn a_pick_a_person_was_there_for_isnt_refused_for_good_while_its_turn_lasts() {
        // The person picked in a turn a notice began. Hours later, with that
        // turn still the latest, nobody is known to be attending; once it
        // ends, the same command is judged as of the pick.
        let hours_later = question_guard::parse_timestamp(AT).map(|t| t + 5 * 3600 * 1000);
        let mut ask = asks("P3", "c");
        let mut result: Value = serde_json::from_str(&ask[1]).unwrap();
        result["timestamp"] = json!(AT);
        ask[1] = result.to_string();
        let mut rows = vec![typed("P1", 1), typed("P2", 2), notification("P3", 3)];
        rows.extend(ask);
        let verdict = |rows: &[String]| {
            let path = scratch(rows);
            let got = answer_verdict(
                Some(&path),
                "c",
                1,
                RunMode::Unattended,
                DispatchMode::Unmarked,
                hours_later,
            );
            let _ = std::fs::remove_file(&path);
            got
        };
        assert_eq!(
            verdict(&rows),
            Err(NotAnswered::NoPerson(CauseKind::Unclear))
        );
        rows.push(notification("P4", 4));
        assert_eq!(verdict(&rows), Ok(vec![]));
    }

    #[test]
    fn a_call_the_record_cant_place_is_left_to_koto_outside_an_unattended_session() {
        // No result for "gone", and "sub"'s result is in a subagent's
        // sidechain: neither is placed in a turn. Outside an unattended
        // session koto's own checks refuse them by name ('call',
        // 'sidechain'), so answer doesn't call them an earlier turn; in an
        // unattended session an unplaced turn is still refused.
        let mut rows = vec![typed("P1", 1), typed("P2", 2)];
        let mut sub = asks("P2", "sub");
        sub[1] = sub[1].replace(r#""isSidechain":false"#, r#""isSidechain":true"#);
        rows.extend(sub);
        let path = scratch(&rows);
        for call in ["gone", "sub"] {
            for mode in [RunMode::Attended, RunMode::Unknown] {
                assert_eq!(
                    answer_verdict(Some(&path), call, 1, mode, DispatchMode::Unmarked, now()),
                    Ok(vec![]),
                    "{call} {mode:?}"
                );
            }
            assert_eq!(
                answer_verdict(
                    Some(&path),
                    call,
                    1,
                    RunMode::Unattended,
                    DispatchMode::Unmarked,
                    now()
                ),
                Err(NotAnswered::NoPerson(CauseKind::Unclear)),
                "{call}"
            );
        }
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn outside_an_unattended_session_the_guards_rule_holds() {
        // A turn no person typed soon after one did: allowed attended, as
        // the guard allows it, by both.
        let rows = with_call(
            vec![typed("P1", 1), typed("P2", 2), notification("P3", 3)],
            "P3",
            "c",
        );
        for mode in [RunMode::Attended, RunMode::Unknown] {
            assert_eq!(
                verdicts(&rows, "c", mode, DispatchMode::Unmarked),
                (true, true),
                "{mode:?}"
            );
        }
    }
}
