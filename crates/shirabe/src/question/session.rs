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
//! A session whose host shows its prompts to a person ([`hosted`]) needs no
//! such turn, for either command.

use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};

use serde_json::{json, Value};

use super::{koto, late, name_ok, run_mode, CauseKind, Failure, RunMode, EXIT_NO_PERSON};
use crate::question_guard;

pub use shirabe::harness_record::{answer_record, harness_id, latest_turn, latest_turn_in};
use shirabe::harness_record::{
    own_record, turn_as_of, turn_in, typed_entry, typed_record, user_entries,
};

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

/// Whether `name` is the anchor of harness session `id`, or a successor of
/// it, and which successor (1 for the anchor itself).
pub(super) fn anchor_rank(name: &str, id: &str) -> Option<u64> {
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

/// Whether `SHIRABE_QUESTION_HOST` names this harness session: the program
/// that hosts it shows its question prompts to a person, whatever started the
/// turn, so `render` prints one and `answer` records it in turns
/// [`person_can_answer`] refuses. The guard lets the prompt open on the same
/// word (`question_guard::names_session`).
pub fn hosted() -> bool {
    question_guard::names_session(
        question_guard::question_host().as_deref(),
        harness_id().as_deref(),
    )
}

/// Why `answer` won't record a pick as a person's.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NotAnswered {
    /// The call sits in a turn [`person_can_answer`] refuses, or in none that
    /// could be read or placed; the kind says which.
    NoPerson(CauseKind),
    /// No record was found, so nothing says when the pick was made.
    NoRecord,
    /// What the record holds after the pick leaves open whether it still
    /// stands, or the record can't place the pick. A pick from the latest turn
    /// gets here too: one that doesn't pass as of now, or whose question was put
    /// again.
    Doubt(late::Doubt),
}

/// What [`judge_pick`] says of a pick.
pub struct Verdict {
    /// The pick counts only as of when it was made or its prompt was opened, and
    /// its turn still runs. One that counts only as of the opening is late too
    /// when the record can't be read to its end after it, whatever was read
    /// before the break, a turn the person typed since included. What koto holds
    /// for the question then counts against it as it does against a pick from an
    /// earlier turn, and a refusal doesn't send the question back to the person.
    /// The refusals `same_text` and `older_pick` don't look at this: they come
    /// first and ask again for every pick, as before (tsukumogami/shirabe#3750).
    ///
    /// Any other pick from an ended turn isn't late. When something is in its
    /// way, it is refused as before: the question is put to the person again.
    /// Nor is a pick late that passes at its own time when
    /// the record can't be read after it: its turn counts as ended, and the
    /// pick's time is the one it is judged by.
    ///
    /// It is never set beside [`NotAnswered::NoPerson`] or
    /// [`NotAnswered::NoRecord`], nor for a pick the record places in no turn
    /// ([`late::Doubt::Place`]): that one can't be shown to be of a turn that
    /// still runs.
    pub late: bool,
    /// What the owner typed since they made it, or why it isn't recorded.
    pub since: Result<Vec<late::Typed>, NotAnswered>,
}

/// Whether the pick made at `position` of question-tool call `call` is a
/// person's to record, reading the record koto reads (`None` when it can't
/// be found), and what the owner typed since they made it: empty for a pick
/// from the latest turn that passes as of now, or when they typed nothing.
/// The caller has those messages read before it records the pick.
///
/// The call's turn has to pass [`person_can_answer`], the rule `render`
/// applies before it prints the prompt, at one of these moments, asked in this
/// order:
///
/// - Now, for a call from the latest turn.
/// - The pick, so neither the wait before a retry nor anything typed since
///   changes it.
/// - When the prompt was opened, as the guard judged it then: the turn as the
///   record held it up to the prompt's call, at the time the harness gave that
///   call. So a prompt that was allowed to open stays good however long it
///   waits. That time comes from nowhere else, and a call without one passes
///   here only in a turn whose rule needs no clock. A pick the record places in
///   a turn that began after the call doesn't pass here.
///
/// All three read the harness's record. It is a file of the user's own, so a
/// process running as them can change it; this doesn't guard against that,
/// and neither does koto, which reads the same file.
///
/// For a call from an earlier turn, and for one that doesn't pass as of now,
/// what the record holds after the pick has to leave no [`late::Doubt`]. With
/// no record there is nothing to judge the pick by, and it is refused. A record
/// that holds no result for the call in the session's own conversation holds no
/// pick either: that is refused here in an unattended session, and by koto in
/// any other, which reads the same record, names the check that failed and
/// keeps the owner's pick where there is one (a call a subagent made).
///
/// In a session whose host shows its prompts (`hosted`, from [`hosted`]) the
/// turn doesn't have to pass that rule. An unattended one still needs the
/// record to place the call in a turn, and what the record holds after the
/// pick counts as for any other.
pub fn judge_pick(
    record: Option<&Path>,
    call: &str,
    position: usize,
    mode: RunMode,
    dispatch_mode: question_guard::DispatchMode,
    now_ms: Option<i64>,
    hosted: bool,
) -> Verdict {
    let (pick, whole) = record.map_or((None, false), |path| late::look(path, call, position));
    let pick = record.zip(pick);
    let ((turn, turn_read), now_ms) = match &pick {
        Some((path, p)) if p.ended => (turn_as_of(path, &p.turn, p.end), p.at.or(now_ms)),
        Some((path, p)) => (turn_as_of(path, &p.turn, u64::MAX), now_ms),
        None => ((question_guard::Turn::unknown(), whole), now_ms),
    };
    let placed = pick.as_ref().map(|(_, p)| p).filter(|p| !p.turn.is_empty());
    let shown = hosted && (mode != RunMode::Unattended || placed.is_some());
    let mut all_read = if placed.is_some() { turn_read } else { whole };
    // The rule at an earlier moment: the turn as the record's first `end`
    // bytes hold it, at the time `at`.
    let mut passed_at = |end, at| {
        record.zip(placed).is_some_and(|(path, p)| {
            let (turn, read) = turn_as_of(path, &p.turn, end);
            all_read &= read;
            person_can_answer(&turn, mode, dispatch_mode, at)
        })
    };
    let passes_as_before = shown || person_can_answer(&turn, mode, dispatch_mode, now_ms);
    // Above, a pick whose turn still runs was judged as of now.
    let running = placed.filter(|p| !p.ended && p.at.is_some());
    if !passes_as_before
        && !running.is_some_and(|p| passed_at(p.end, p.at))
        && !placed
            .and_then(|p| p.opened)
            .is_some_and(|(end, at)| passed_at(end, at))
    {
        let unknown = turn.origin == question_guard::Origin::Unknown;
        let kind = if !all_read {
            CauseKind::Unread
        } else if placed.is_none() || unknown {
            CauseKind::Unclear
        } else {
            CauseKind::Refused
        };
        return Verdict {
            late: false,
            since: Err(NotAnswered::NoPerson(kind)),
        };
    }
    let runs = |p: &late::Pick| !p.ended || matches!(p.since, Err(late::Doubt::Record(_)));
    let late = !passes_as_before && placed.is_some_and(runs);
    let since = match pick {
        Some((_, p)) if p.ended || !passes_as_before => p.since.map_err(NotAnswered::Doubt),
        // The same question put again in the pick's own turn.
        Some((_, p)) if p.since == Err(late::Doubt::AskedAgain) => {
            Err(NotAnswered::Doubt(late::Doubt::AskedAgain))
        }
        None if record.is_none() => Err(NotAnswered::NoRecord),
        _ => Ok(Vec::new()),
    };
    Verdict { late, since }
}

/// [`judge_pick`]'s word on the pick alone.
#[cfg(test)]
fn answer_verdict(
    record: Option<&Path>,
    call: &str,
    position: usize,
    mode: RunMode,
    dispatch_mode: question_guard::DispatchMode,
    now_ms: Option<i64>,
    hosted: bool,
) -> Result<Vec<late::Typed>, NotAnswered> {
    judge_pick(record, call, position, mode, dispatch_mode, now_ms, hosted).since
}

/// Whether `render` may print a prompt, from `record` (`None` when it can't
/// be found): [`person_can_answer`] applied to the record's latest turn, the
/// turn a prompt opened now would be answered in. With no record the turn is
/// unknown, which an unattended session refuses and any other allows.
///
/// In a session whose host shows its prompts (`hosted`, from [`hosted`]) any
/// turn does. An unattended one still needs a record whose latest turn has an
/// id, without which `answer` would refuse the pick.
pub fn render_verdict(
    record: Option<&Path>,
    mode: RunMode,
    dispatch_mode: question_guard::DispatchMode,
    now_ms: Option<i64>,
    hosted: bool,
) -> bool {
    if hosted && (mode != RunMode::Unattended || record.is_some_and(latest_turn_has_id)) {
        return true;
    }
    let turn = record
        .map(latest_turn_in)
        .unwrap_or_else(question_guard::Turn::unknown);
    person_can_answer(&turn, mode, dispatch_mode, now_ms)
}

/// Whether the record at `path` can be read and its latest turn has an id:
/// after the last entry naming a turn, none starts one without.
fn latest_turn_has_id(path: &Path) -> bool {
    let mut has = false;
    let read = File::open(path).ok().and_then(|f| {
        user_entries(BufReader::with_capacity(1 << 16, f), |pid, e| {
            if pid.is_some_and(|p| !p.is_empty()) {
                has = true;
            } else if question_guard::classify_entry(e).is_some() {
                has = false;
            }
            false
        })
    });
    read.is_some() && has
}

/// Why no person is known to be attending this session, or `None` when one is.
///
/// It takes no account of `SHIRABE_QUESTION_HOST`: the variable says that a
/// question can be shown to a person, not that a person ran a command. The
/// fault report commands ask for the second, so they keep this rule.
/// [`require_person_turn`] asks for the first.
pub fn no_person_turn() -> Option<&'static str> {
    no_prompt(false)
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
fn no_prompt(hosted: bool) -> Option<&'static str> {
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
        hosted,
    ))
    .then_some("no person has typed in this session recently enough to answer a prompt")
}

/// Whether a turn shows the owner typed it: labelled as typed, or stated by
/// the session's host to be a person's, and placed after the session's opening
/// turn. The opening turn never shows it, since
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

/// The latest turn of this session when the owner typed it: its id and the
/// text they typed. The same test as [`no_owner_typed_turn`], applied to the
/// record koto reads ([`typed_record`]), so shirabe never hands koto a turn
/// from a record koto can't find; koto then checks the turn again. In a run
/// that reads unattended only a turn its host states a person sent counts
/// (`question_guard::Turn::stated`), and koto takes no other there either: a
/// prompt another program delivers into such a run is labelled as typed too.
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
    /// The session reads as unattended and its host doesn't state that a
    /// person sent the latest turn, whatever else it is.
    Unattended,
    /// The session reads as unattended, and its host states that a person sent
    /// the latest turn, which is the session's opening one.
    UnattendedOpening,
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
                "this session runs unattended, and nothing states that the owner sent its latest turn"
            }
            NoTypedTurn::UnattendedOpening => {
                "this session runs unattended, and its latest turn is the one that opened it, or can't be told from it, which never counts as typed by the owner, whoever its host says sent it"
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
    let unattended = run_mode() == RunMode::Unattended;
    let path = typed_record().ok_or(NoTypedTurn::NoRecord)?;
    let open = || {
        File::open(&path)
            .ok()
            .map(|f| BufReader::with_capacity(1 << 16, f))
    };
    let record = open().ok_or(NoTypedTurn::NoRecord)?;
    let turn = latest_turn(record).ok_or(if unattended {
        NoTypedTurn::Unattended
    } else {
        NoTypedTurn::Other
    })?;
    let read = turn_in(&path, &turn);
    if unattended && !(owner_typed(&read) && read.stated) {
        let typed = read.origin == question_guard::Origin::TypedLabel;
        return Err(if typed && read.stated {
            NoTypedTurn::UnattendedOpening
        } else {
            NoTypedTurn::Unattended
        });
    }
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

/// The refusal of `render`, and of a typed reply, where no person is
/// attending: exit 9, code `no_person_turn`. [`unattended_pick`] has the same
/// two, so a caller reads one code whichever refused. `why` says what was
/// read, `what` what came of it.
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

/// What koto says of the question a refused pick was made for.
#[derive(Clone, Copy)]
pub enum Asked {
    Open,
    Closed,
    /// koto wasn't asked.
    Unknown,
}

/// What a session does with a pick it is told to pass on when nobody could look
/// at the reply's shape.
pub const IF_A_SECRET: &str =
    "If the pick is a password, a token or a key, say only that and don't repeat it";

/// How a refusal of a pick starts when the session's record couldn't be read.
/// The reason follows it.
pub const RUN_AGAIN: &str = "Run the same command once more: ";

/// The refusal of a pick made in a prompt. The person has given their reply,
/// so the next step passes it on and doesn't ask them again; `say` is the
/// sentence for them. `why` says what was read and what came of it, and
/// `question` what is known of the question. With `kind`
/// [`CauseKind::Unread`] another run may record the pick, so the message starts
/// with that and `why` follows its colon: a session that reads only the start
/// does the right thing. The reply's shape may not have been looked at then, so
/// the words say what to do with a secret; for the other kinds the caller adds
/// that where it's needed.
pub fn unattended_pick(why: &str, question: Asked, kind: CauseKind) -> Failure {
    let (first, tell, secret) = if kind == CauseKind::Unread {
        (
            RUN_AGAIN,
            "If it's refused again, tell the person what `say` holds and, in this same turn, bring",
            format!(" {IF_A_SECRET}."),
        )
    } else {
        (
            "",
            "Tell the person what `say` holds. In this same turn, bring",
            String::new(),
        )
    };
    Failure::new(
        EXIT_NO_PERSON,
        "no_person_turn",
        format!(
            "{first}{why}. {tell} their pick, word for word, to whoever dispatched this session; \
if nobody did, repeat the pick in your reply.{secret} Don't put the question to them again."
        ),
    )
    .with(
        "say",
        json!(match question {
            Asked::Open => "This answer isn't recorded, and the question is still open.",
            Asked::Closed => "This answer isn't recorded, and the question was closed already.",
            Asked::Unknown => "This answer isn't recorded.",
        }),
    )
    .cause_kind(kind)
}

/// Refuse prompt input when no person can answer it now.
pub fn require_person_turn() -> Result<(), Failure> {
    match no_prompt(hosted()) {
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

    /// The two verdicts in a session whose host says nothing of its prompts.
    fn render_verdict(
        record: Option<&Path>,
        mode: RunMode,
        dispatch: DispatchMode,
        now_ms: Option<i64>,
    ) -> bool {
        super::render_verdict(record, mode, dispatch, now_ms, false)
    }

    fn answer_verdict(
        record: Option<&Path>,
        call: &str,
        position: usize,
        mode: RunMode,
        dispatch: DispatchMode,
        now_ms: Option<i64>,
    ) -> Result<Vec<late::Typed>, NotAnswered> {
        super::answer_verdict(record, call, position, mode, dispatch, now_ms, false)
    }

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

    /// A message its host passed in without saying who sent it.
    fn passed_in(pid: &str, index: u64) -> String {
        entry(
            pid,
            index,
            json!({"turnOrigin": "sdk", "promptSource": "sdk"}),
        )
    }

    /// (render's verdict, answer's verdict) in an unattended session whose
    /// host shows its prompts.
    fn hosted_verdicts(rows: &[String], call: &str) -> (bool, bool) {
        let path = scratch(rows);
        let mode = RunMode::Unattended;
        let none = DispatchMode::Unmarked;
        let v = (
            super::render_verdict(Some(&path), mode, none, now(), true),
            super::answer_verdict(Some(&path), call, 1, mode, none, now(), true).is_ok(),
        );
        std::fs::remove_file(&path).unwrap();
        v
    }

    #[test]
    fn a_session_whose_host_shows_its_prompts_asks_and_records_in_any_turn() {
        for (what, rows, turn) in [
            ("first", vec![passed_in("P1", 1)], "P1"),
            ("later", vec![passed_in("P1", 1), passed_in("P2", 2)], "P2"),
            (
                "notice",
                vec![passed_in("P1", 1), notification("P2", 2)],
                "P2",
            ),
        ] {
            let rows = with_call(rows, turn, "c");
            assert_eq!(hosted_verdicts(&rows, "c"), (true, true), "{what}");
            // Nothing else about the turn lets it.
            assert_eq!(
                verdicts(&rows, "c", RunMode::Unattended, DispatchMode::Unmarked),
                (false, false),
                "{what}"
            );
        }
    }

    #[test]
    fn a_hosted_unattended_session_still_needs_a_record_that_names_the_turn() {
        let mode = RunMode::Unattended;
        let none = DispatchMode::Unmarked;
        assert!(!super::render_verdict(None, mode, none, now(), true));
        assert!(super::answer_verdict(None, "c", 1, mode, none, now(), true).is_err());
        // The latest turn has no id, and neither has the call's result.
        let bare = |row: String| {
            let mut e: Value = serde_json::from_str(&row).unwrap();
            let e = e.as_object_mut().unwrap();
            e.remove("promptId");
            e.remove("turnPromptId");
            json!(e).to_string()
        };
        let mut rows = vec![passed_in("P1", 1), bare(passed_in("P2", 2))];
        rows.extend(asks("P2", "c").into_iter().map(bare));
        assert_eq!(hosted_verdicts(&rows, "c"), (false, false));
        // A person there needs neither, as before.
        assert!(super::render_verdict(
            None,
            RunMode::Attended,
            none,
            now(),
            true
        ));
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
        // turn still the latest, nobody is known to be attending; the pick is
        // judged as of the time it was made, as it is once the turn ends.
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
        assert_eq!(verdict(&rows), Ok(vec![]));
        rows.push(notification("P4", 4));
        assert_eq!(verdict(&rows), Ok(vec![]));
    }

    /// `answer`'s verdict, in an unattended session five hours after the
    /// person typed, on the call `c` made in turn `pid` at `opened` and picked
    /// a minute ago; `open` came while the prompt waited.
    fn waited(
        mut rows: Vec<String>,
        pid: &str,
        opened: Option<&str>,
        open: &[String],
    ) -> Result<Vec<late::Typed>, NotAnswered> {
        let mut ask = asks(pid, "c").into_iter().map(|row| {
            let e: Value = serde_json::from_str(&row).unwrap();
            e
        });
        let (mut call, mut result) = (ask.next().unwrap(), ask.next().unwrap());
        if let Some(at) = opened {
            call["timestamp"] = json!(at);
        }
        result["timestamp"] = json!("2026-12-03T16:59:00.000Z");
        rows.push(call.to_string());
        rows.extend_from_slice(open);
        rows.push(result.to_string());
        let path = scratch(&rows);
        let got = answer_verdict(
            Some(&path),
            "c",
            1,
            RunMode::Unattended,
            DispatchMode::Unmarked,
            question_guard::parse_timestamp("2026-12-03T17:00:00.000Z"),
        );
        std::fs::remove_file(&path).unwrap();
        got
    }

    const NOBODY: Result<Vec<late::Typed>, NotAnswered> =
        Err(NotAnswered::NoPerson(CauseKind::Refused));

    #[test]
    fn a_prompt_is_judged_by_the_guards_patience_to_the_millisecond() {
        for (opened, want) in [
            ("2026-12-03T12:30:00.000Z", Ok(vec![])),
            ("2026-12-03T12:30:00.001Z", NOBODY),
        ] {
            let first = vec![typed("P1", 1), typed("P2", 2), notification("P3", 3)];
            assert_eq!(waited(first, "P3", Some(opened), &[]), want, "{opened}");
        }
    }

    #[test]
    fn the_opening_is_judged_by_what_the_record_held_before_the_call() {
        // `queued_typed` carries the time AT, before the opening, but comes
        // after the call.
        let opened = Some("2026-12-03T12:05:00.000Z");
        let first = |typing| vec![typing, notification("P2", 2), notification("P3", 3)];
        // Only the brief came before the call: nobody was there.
        let open = [queued_typed()];
        assert_eq!(waited(first(typed("P1", 1)), "P3", opened, &open), NOBODY);
        assert_eq!(
            waited(first(typed("P1", 2)), "P3", opened, &open),
            Ok(vec![])
        );
    }

    #[test]
    fn a_call_without_a_time_has_no_opening_to_pass_at_in_an_untyped_turn() {
        let mut first = vec![typed("P1", 1), typed("P2", 2)];
        // A typed turn passes as of now, whatever the call says of its time.
        assert_eq!(waited(first.clone(), "P2", None, &[]), Ok(vec![]));
        // The guard's patience needs a clock, and nothing says when this
        // prompt was opened. With a time the same pick passes.
        first.push(notification("P3", 3));
        assert_eq!(waited(first.clone(), "P3", None, &[]), NOBODY);
        let opened = Some("2026-12-03T12:05:00.000Z");
        assert_eq!(waited(first, "P3", opened, &[]), Ok(vec![]));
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
