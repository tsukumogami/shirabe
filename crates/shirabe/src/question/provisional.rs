//! `shirabe question provisional`: the provisional decisions at and below a
//! session, and the question that asks the owner to review one.
//!
//! A provisional decision is a judgment an unattended run recorded with
//! `result` `provisional` (see `attempt.rs`): it stands until a person
//! reviews it. koto lists such judgments with their review, and a question
//! whose basis names one is its review question: when the owner answers it,
//! koto moves the review from `awaiting` to `reviewed`, whatever the answer
//! says. `Overturn` overturns the decision, and an answer in the owner's own
//! words says itself what becomes of it.
//!
//! koto leaves the review `awaiting` when the owner picked in the session that
//! asked and `question answer` closed the question on that pick, since koto
//! checked no answer. This module counts such a review as reviewed on the
//! owner's intent, by the mark that command puts on the close
//! ([`lifecycle::PICK_MARK`]), and calls it no more than that. A close without
//! the mark ends no review, whatever its words say. The module reads both
//! states and never writes them.
//!
//! The review question is laid out from the judgment's stored fields, its
//! session, id, `what` and recorded reason, with two constant options,
//! `Confirm` first and `Overturn`, each saying what happens next. The other text is fixed: the command
//! composes nothing from the decision beyond quoting those fields.

use std::collections::{BTreeMap, BTreeSet};

use serde_json::{json, Map, Value};

use super::{
    content, epoch_seconds, kept, koto, ladder, lifecycle, now_seconds, record_question_with,
    Failure, OWNER,
};

/// The review question's two options, in order: the label, the reason and
/// what happens next.
pub const REVIEW_OPTIONS: [(&str, &str, &str); 2] = [
    (
        "Confirm",
        "The decision stands as recorded.",
        "The decision counts as reviewed and nothing is redone.",
    ),
    (
        "Overturn",
        "The decision is undone. Choose this, or answer in your own words with what to do instead.",
        "The decision reads as overturned, and whoever lists it tells the session that made it, which has to undo it.",
    ),
];

/// The review question's fixed ask.
pub const REVIEW_ASK: &str = "Should this decision stand, or be undone?";

/// Why a session does not settle the review itself: fixed text.
pub const REVIEW_GROUND: &str =
    "A provisional decision stands only until a person reviews it; no session settles its review.";

/// The parts of a provisional judgment's reason, as `attempt` lays it out:
/// `chosen: <c>; undo: <u>: <reason>; ground: <g>`. A reason that does not
/// read in that layout yields none of them; the reason is still printed. A
/// review never shows a ground: `attempt` takes one only with an undecided
/// result, and what is reviewed here was decided.
fn reason_parts(reason: &str) -> (Option<String>, Option<String>) {
    let Some(rest) = reason.strip_prefix("chosen: ") else {
        return (None, None);
    };
    let Some((chosen, rest)) = rest.split_once("; undo: ") else {
        return (None, None);
    };
    let undo = rest
        .rsplit_once("; ground: ")
        .map_or(rest, |(u, _)| u)
        .split_once(": ")
        .map(|(_, r)| r.to_string());
    (Some(chosen.to_string()), undo)
}

/// The review question's context and problem: what was decided first, then what
/// was chosen and what undoing it takes, when the reason is laid out as
/// `attempt` writes it. `attempt` has no field for why it was chosen, so no why
/// is shown then; any other reason is quoted whole. They quote what the session
/// recorded, whatever words it used, so the word check of `raise` isn't asked
/// of them; the sentences around the quotes pass it. No session and no id is named: `label` holds the decision's identity.
fn review_parts(what: &str, reason: &str) -> (String, String) {
    let ended = |s: &str| {
        let s = s.trim();
        if s.ends_with(['.', '!', '?']) {
            s.to_string()
        } else {
            format!("{s}.")
        }
    };
    let mut problem = "The work went on with it before a person had looked at it.".to_string();
    match reason_parts(reason) {
        (Some(chosen), undo) => {
            problem.push_str(&format!(" It chose: {}", ended(&chosen)));
            if let Some(undo) = undo {
                problem.push_str(&format!(" Undoing it: {}", ended(&undo)));
            }
        }
        _ if reason.trim().is_empty() => {}
        _ => problem.push_str(&format!(" Its reason: {}", ended(reason))),
    }
    (
        format!(
            "While nobody was there to ask, a session decided this by itself: {}",
            ended(what)
        ),
        problem,
    )
}

/// The recorded reasons of the judgments in `session`, by id, from one
/// `koto decisions list` of the session. A list koto refuses yields none, and
/// each judgment's reason is then read on its own. A list stopped for time
/// is the error: the time it ran out of is the time a `decisions show`
/// would have needed, so the error names the list rather than a show that
/// never started.
fn reasons_in(session: &str) -> Result<BTreeMap<String, String>, koto::Refused> {
    let listed = match koto::run(&[
        "decisions",
        "list",
        "--format=v1",
        "--kind=judgment",
        "--",
        session,
    ]) {
        Ok(listed) => listed,
        Err(r) if r.timed_out() => return Err(r),
        Err(_) => return Ok(BTreeMap::new()),
    };
    Ok(listed
        .get("decisions")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default()
        .iter()
        .filter(|d| d.pointer("/decision/kind").and_then(Value::as_str) == Some("judgment"))
        .filter_map(|d| {
            let id = d.get("id").and_then(Value::as_str)?;
            // A judgment recorded without a reason reads as an empty one,
            // as `decisions show` gives it.
            let reason = d
                .pointer("/decision/reason")
                .and_then(Value::as_str)
                .unwrap_or("");
            Some((id.to_string(), reason.to_string()))
        })
        .collect())
}

/// The state of a review koto still calls `awaiting` that the owner's pick
/// ended.
const ON_INTENT: &str = "reviewed on the owner's intent";

/// The state of a review with two answers of the owner's that differ, when
/// which came last can't be told.
const DISAGREE: &str = "answered twice, order unknown";

/// Said beside an answer when part of the decision's reviews wasn't read.
const LATER_UNREAD: &str = "A later answer can't be ruled out: not every review question of this decision could be read (see `unreadable`).";

/// Said of a decision with no answer found when part of its reviews wasn't
/// read.
const NOT_READ: &str = "Whether the owner answered isn't known: not every review question of this decision could be read (see `unreadable`). Look again.";

/// What an answer in the owner's own words asks of whoever reads it.
const OWN_WORDS_NEXT: &str = "Read the owner's words in `owner_said` first. If they confirm the decision, nothing changes. If they ask something, answer it, and ask again if needed. Otherwise change the decision.";

/// The question of a review koto calls `awaiting`.
fn awaiting_question(a: &Value) -> Option<&str> {
    let review = a.get("review")?;
    (review.get("state").and_then(Value::as_str) == Some("awaiting"))
        .then(|| review.get("question").and_then(Value::as_str))
        .flatten()
}

/// The owner's reply to the review question `h`, when `question answer` closed
/// it on that reply: the close in effect carries the mark, handed to koto by
/// the call itself.
fn picked(h: &koto::History) -> Option<String> {
    let close = h.raw.get("closed_by").filter(|_| !h.open())?;
    let e = h.entries().iter().find(|e| {
        e["kind"] == json!("settled-on-intent")
            && e["counted"] == json!(true)
            && e["session"] == close["session"]
            && e["id"] == close["id"]
    })?;
    let agent = e.pointer("/decider/agent")?;
    (agent["value"] == json!(lifecycle::PICK_MARK) && agent["source"] == json!("handed"))
        .then(|| e["words"].as_str().and_then(kept::reply_in))
        .flatten()
        .map(str::to_string)
}

/// An answer of the owner's own to a review question: a pick `question
/// answer` closed it on, or an answer koto checked. A close on their intent
/// without the mark is neither, however new it is.
#[derive(Debug, Clone, PartialEq)]
struct Own {
    /// The review question it answers.
    question: String,
    /// The session holding it, by name.
    session: String,
    /// The log holding it, by the session's id, when koto gives one. Two
    /// sessions can have had one name.
    log: Option<String>,
    id: String,
    said: String,
    /// Whether koto checked it.
    checked: bool,
}

impl Own {
    /// Whether this answer is known to have been given before `other`: both
    /// stand in one log, whose ids count up. Two logs can be two machines',
    /// whose clocks needn't agree, and koto records no machine for an answer,
    /// so their times are never compared.
    fn before(&self, other: &Own) -> bool {
        let order = |o: &Own| (o.id.len(), o.id.clone());
        self.log.is_some() && self.log == other.log && order(self) < order(other)
    }
}

/// The owner's own answer in effect on the review question `h`.
fn own(question: &str, h: &koto::History) -> Option<Own> {
    let close = h.closing()?;
    let checked = h.answer().is_some();
    let said = if checked {
        (close.pointer("/decider/kind").and_then(Value::as_str) == Some("person"))
            .then(|| close.get("text").and_then(Value::as_str))
            .flatten()?
            .to_string()
    } else {
        picked(h)?
    };
    let entry = h
        .entries()
        .iter()
        .find(|e| e["session"] == close["session"] && e["id"] == close["id"]);
    let field = |k: &str| close.get(k).and_then(Value::as_str).unwrap_or("");
    Some(Own {
        question: question.to_string(),
        session: field("session").to_string(),
        log: entry
            .and_then(|e| e.get("session_id"))
            .and_then(Value::as_str)
            .map(str::to_string),
        id: field("id").to_string(),
        said,
        checked,
    })
}

/// The answers no other one is known to follow. When they all say the same
/// thing there is nothing to decide between them, and one is left.
fn latest(all: &[Own]) -> Vec<Own> {
    let mut last: Vec<Own> = all
        .iter()
        .filter(|a| !all.iter().any(|b| a.before(b)))
        .cloned()
        .collect();
    if last.windows(2).all(|w| w[0].said == w[1].said) {
        last.truncate(1);
    }
    last
}

/// What the review questions of one decision show, beyond the one koto names.
#[derive(Debug, Default)]
struct Look {
    /// The owner's own answers, the latest alone when the order is known. Left
    /// empty for a review koto calls reviewed whose answer is the one that
    /// holds, or when nobody answered.
    answers: Vec<Own>,
    /// A review question that is still open.
    open: Option<String>,
    /// What couldn't be read, so that a later answer can't be ruled out.
    unread: Vec<Unread>,
}

/// Something a look couldn't read: the session it is in, and why.
#[derive(Debug, Clone)]
struct Unread {
    session: Option<String>,
    reason: String,
    refused: Option<koto::Refused>,
}

impl Unread {
    fn refused(session: Option<&str>, r: &koto::Refused) -> Unread {
        Unread {
            session: session.map(str::to_string),
            reason: r.error.clone(),
            refused: Some(r.clone()),
        }
    }
}

/// A question as `koto decisions list` gives it.
struct Citing {
    identity: String,
    time: String,
    /// The decisions it cites, by session name and id.
    cites: Vec<(String, String)>,
}

/// The questions one `koto decisions list` holds.
#[derive(Default)]
struct Asked {
    /// The questions in effect.
    questions: Vec<Citing>,
    /// The identity of every question listed, in effect or not.
    listed: BTreeSet<String>,
    unread: Vec<Unread>,
}

/// The questions raised in `session`, or with `below` in every session below
/// it, in one koto call however many those are.
fn asked_in(session: &str, below: bool) -> Asked {
    let mut args = vec!["decisions", "list", "--format=v1", "--kind=escalate"];
    if below {
        args.push("--below");
    }
    args.extend(["--", session]);
    let mut out = Asked::default();
    let read = match koto::run(&args) {
        Ok(read) => read,
        Err(r) => {
            out.unread.push(Unread::refused(Some(session), &r));
            return out;
        }
    };
    let Some(entries) = read.get("decisions").and_then(Value::as_array) else {
        out.unread.push(Unread {
            session: Some(session.to_string()),
            reason: "koto decisions list printed no `decisions`".to_string(),
            refused: None,
        });
        return out;
    };
    for e in entries {
        let text = |p: &str| e.pointer(p).and_then(Value::as_str);
        let (Some(sid), Some(id)) = (text("/decision/session/id"), text("/decision/id")) else {
            // An entry koto couldn't read has no decision, and may be one.
            out.unread.push(Unread {
                session: text("/session").map(str::to_string),
                reason: text("/reason")
                    .unwrap_or("koto couldn't read a recorded entry")
                    .to_string(),
                refused: None,
            });
            continue;
        };
        let identity = format!("{sid}/{id}");
        out.listed.insert(identity.clone());
        if text("/status") != Some("in-effect") {
            continue;
        }
        let cites = e
            .pointer("/decision/basis")
            .and_then(Value::as_array)
            .map(Vec::as_slice)
            .unwrap_or_default()
            .iter()
            .filter_map(|b| {
                Some((
                    b.get("session")?.as_str()?.to_string(),
                    b.get("id")?.as_str()?.to_string(),
                ))
            })
            .collect();
        let time = text("/decision/time").unwrap_or("").to_string();
        out.questions.push(Citing {
            identity,
            time,
            cites,
        });
    }
    out
}

/// What couldn't be read of the session that raised `q`, whose history is `h`,
/// from the lists of such sessions, by name.
fn missed_above(
    q: &str,
    h: &Result<koto::History, koto::Refused>,
    above: &BTreeMap<String, Asked>,
) -> Vec<Unread> {
    let raiser = match h {
        Ok(h) => h.raiser(),
        Err(r) => return vec![Unread::refused(None, r)],
    };
    match above.get(&raiser) {
        Some(l) if l.listed.contains(q) || !l.unread.is_empty() => l.unread.clone(),
        // The name can have gone to a newer session since.
        _ => vec![Unread {
            reason: format!("{raiser} no longer lists {q}, which it raised"),
            session: Some(raiser),
            refused: None,
        }],
    }
}

/// What the review questions of `attempts` show, one [`Look`] each.
///
/// koto names one question of a review: the earliest still open, else the
/// earliest. The owner's answer can be on another one, so the others are looked
/// for here: the questions citing the decision that were
/// raised in `at`, in a session below it, or in the session that raised the
/// one koto names. One raised in any other session isn't found. The
/// `questions` koto lists with an attempt don't serve: it leaves out those
/// another session raised.
///
/// A read that fails is never taken for nothing there: it is in `unread`.
fn looks(at: &str, attempts: &[&Value]) -> Vec<Look> {
    let named = |a: &Value| {
        a.pointer("/review/question")
            .and_then(Value::as_str)
            .map(str::to_string)
    };
    let mut looks: Vec<Look> = attempts.iter().map(|_| Look::default()).collect();
    let mut read: BTreeMap<String, Result<koto::History, koto::Refused>> = BTreeMap::new();
    let histories = |of: Vec<String>, read: &mut BTreeMap<String, _>| {
        let got = koto::pooled(&of, koto::READ_POOL, |q| koto::History::read(q));
        read.extend(of.into_iter().zip(got));
    };
    let first: BTreeSet<String> = attempts
        .iter()
        .filter_map(|a| awaiting_question(a))
        .map(str::to_string)
        .collect();
    histories(first.into_iter().collect(), &mut read);
    // The decisions another question can say more about: those koto calls
    // reviewed or awaiting, an open question of theirs included, since koto
    // names an open one before one the owner has answered.
    let mut more: Vec<(usize, String)> = Vec::new();
    for (i, a) in attempts.iter().enumerate() {
        let state = a.pointer("/review/state").and_then(Value::as_str);
        let Some(q) = named(a) else { continue };
        match (state, read.get(&q)) {
            (Some("reviewed"), _) => more.push((i, q)),
            (Some("awaiting"), Some(Ok(_))) => more.push((i, q)),
            (Some("awaiting"), Some(Err(r))) => looks[i].unread.push(Unread::refused(None, r)),
            _ => {}
        }
    }
    if more.is_empty() {
        return looks;
    }
    let near = koto::pooled(&[false, true], koto::READ_POOL, |below| {
        asked_in(at, *below)
    });
    // A question of another session's, above this one say: its history names
    // the session that raised it.
    let elsewhere: BTreeSet<String> = more
        .iter()
        .map(|(_, q)| q.clone())
        .filter(|q| !near.iter().any(|l| l.listed.contains(q)))
        .collect();
    let unknown = elsewhere.iter().filter(|q| !read.contains_key(*q));
    histories(unknown.cloned().collect(), &mut read);
    let raisers: Vec<String> = elsewhere
        .iter()
        .filter_map(|q| Some(read.get(q)?.as_ref().ok()?.raiser()))
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    let lists = koto::pooled(&raisers, koto::READ_POOL, |s| asked_in(s, false));
    let above: BTreeMap<String, Asked> = raisers.into_iter().zip(lists).collect();
    // Every question citing each decision, the one koto names first.
    let mut citing: Vec<(usize, Vec<String>)> = Vec::new();
    for (i, q) in more {
        let field = |k: &str| attempts[i].get(k).and_then(Value::as_str).unwrap_or("");
        let decision = (field("session").to_string(), field("id").to_string());
        let mut all = vec![q.clone()];
        for c in near.iter().chain(above.values()).flat_map(|l| &l.questions) {
            // A basis names a session, and a name can have been another
            // session's before: a question raised before the decision cites
            // that one's.
            if c.cites.contains(&decision)
                && c.time.as_str() >= field("time")
                && !all.contains(&c.identity)
            {
                all.push(c.identity.clone());
            }
        }
        let unread = near.iter().flat_map(|l| l.unread.clone());
        looks[i].unread.extend(unread);
        if elsewhere.contains(&q) {
            looks[i].unread.extend(missed_above(&q, &read[&q], &above));
        }
        citing.push((i, all));
    }
    let reviewed =
        |i: usize| attempts[i].pointer("/review/state").and_then(Value::as_str) == Some("reviewed");
    // koto's own reading stands for a reviewed decision with one question.
    citing.retain(|(i, all)| all.len() > 1 || !reviewed(*i));
    let unknown: BTreeSet<String> = citing
        .iter()
        .flat_map(|(_, all)| all)
        .filter(|q| !read.contains_key(*q))
        .cloned()
        .collect();
    histories(unknown.into_iter().collect(), &mut read);
    for (i, all) in citing {
        let mut answers = Vec::new();
        for q in all {
            match read.get(&q) {
                Some(Ok(h)) => {
                    if h.open() && looks[i].open.is_none() {
                        looks[i].open = Some(q.clone());
                    }
                    answers.extend(own(&q, h));
                }
                Some(Err(r)) => looks[i].unread.push(Unread::refused(None, r)),
                None => {}
            }
        }
        looks[i].answers = latest(&answers);
    }
    looks
}

/// Both answers, for the reader who has to be told that neither is picked.
fn both(answers: &[Own]) -> String {
    answers
        .iter()
        .map(|a| format!("\"{}\" in {}", a.said, a.session))
        .collect::<Vec<_>>()
        .join(" and ")
}

/// One listed decision, from an element of `koto decisions attempts` and the
/// judgment's own reason: from `reasons` (`session` to id to reason) when it
/// is there, else read with `koto decisions show`. `look` is what the review
/// questions beyond the one koto names show.
fn element(
    a: &Value,
    now: i64,
    look: &Look,
    reasons: &BTreeMap<String, BTreeMap<String, String>>,
) -> Result<Option<(String, Value)>, Failure> {
    let s = |k: &str| a.get(k).and_then(Value::as_str);
    let (Some(session), Some(id)) = (s("session"), s("id")) else {
        return Ok(None);
    };
    let time = s("time").unwrap_or("");
    let reason = match reasons.get(session).and_then(|r| r.get(id)) {
        Some(r) => r.clone(),
        None => koto::run(&["decisions", "show", "--", session, id])?
            .pointer("/decision/reason")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string(),
    };
    let (chosen, undo_reason) = reason_parts(&reason);
    let review = a.get("review").cloned().unwrap_or(Value::Null);
    let state = review.get("state").and_then(Value::as_str).unwrap_or("");
    let mut e = Map::new();
    e.insert("entry".into(), json!(format!("{session}:{id}")));
    e.insert("session".into(), json!(session));
    e.insert("id".into(), json!(id));
    e.insert(
        "identity".into(),
        a.get("identity").cloned().unwrap_or(Value::Null),
    );
    e.insert("what".into(), a.get("what").cloned().unwrap_or(Value::Null));
    e.insert("chosen".into(), json!(chosen));
    e.insert("undo_reason".into(), json!(undo_reason));
    e.insert("reason".into(), json!(reason));
    e.insert("time".into(), json!(time));
    e.insert(
        "age_seconds".into(),
        json!(epoch_seconds(time).map(|t| (now - t).max(0))),
    );
    e.insert(
        "below".into(),
        json!(a.get("relation").and_then(Value::as_str) == Some("below")),
    );
    // koto moves a review it checked an answer for to `reviewed` whatever the
    // answer says, so what the owner said decides the outcome here. A
    // `reversed` review, the judgment reversed on koto's side, overturns the
    // decision too. koto doesn't report any of it to the session that decided
    // (it raised no question), so the output names it.
    let (answer, disagree) = match look.answers.as_slice() {
        [one] => (Some(one), false),
        [] => (None, false),
        _ => (None, true),
    };
    let said = match answer {
        _ if disagree => None,
        Some(o) => Some(o.said.as_str()),
        None if state == "reviewed" => review.pointer("/answer/text").and_then(Value::as_str),
        None => None,
    };
    let [(confirm, ..), (overturn, ..)] = REVIEW_OPTIONS;
    let (outcome, next) = match said {
        _ if state == "reversed" => (
            Some("overturned"),
            Some(format!(
                "This decision was reversed: {session} has to undo it."
            )),
        ),
        _ if disagree => (
            Some("can't be told"),
            Some(format!(
                "The owner answered twice, {}, and which answer came last can't be told. The decision stays as it is until the owner says in {session} which one holds.",
                both(&look.answers)
            )),
        ),
        Some(t) if t == confirm => (Some("stands"), None),
        Some(t) if t == overturn => (
            Some("overturned"),
            Some(format!(
                "The owner overturned this decision: {session} has to undo it."
            )),
        ),
        Some(_) => (
            Some("answered in the owner's words"),
            Some(OWN_WORDS_NEXT.to_string()),
        ),
        None => (None, None),
    };
    // Part of the reviews wasn't read: what was found stands with that said,
    // and nothing found is not the same as no answer.
    let next = match (look.unread.is_empty(), said.is_some() || disagree) {
        (true, _) => next,
        (false, true) => Some(match next {
            Some(n) => format!("{n} {LATER_UNREAD}"),
            None => LATER_UNREAD.to_string(),
        }),
        (false, false) => next.or_else(|| Some(NOT_READ.to_string())),
    };
    let state = match answer {
        _ if disagree => DISAGREE,
        Some(o) if !o.checked => ON_INTENT,
        Some(_) => "reviewed",
        None => state,
    };
    e.insert("review_state".into(), json!(state));
    e.insert("outcome".into(), json!(outcome));
    e.insert("overturned".into(), json!(outcome == Some("overturned")));
    e.insert("owner_said".into(), json!(said));
    e.insert("next".into(), json!(next));
    if disagree {
        let answers: Vec<Value> = look
            .answers
            .iter()
            .map(|o| json!({"question": o.question, "session": o.session, "id": o.id, "said": o.said}))
            .collect();
        e.insert("answers".into(), json!(answers));
    }
    if let Some(q) = look.open.as_ref().filter(|_| !look.answers.is_empty()) {
        e.insert("still_open".into(), json!(q));
    }
    let mut review = review;
    super::untrusted::programs(&mut review);
    e.insert("review".into(), review);
    Ok(Some((time.to_string(), Value::Object(e))))
}

/// The provisional decisions at and below `at`, most recent last; with
/// `awaiting`, only those still awaiting review. Reads only.
pub fn list(at: &str, awaiting: bool) -> Result<Value, Failure> {
    super::check_name("in", "--in", at)?;
    koto::check_version()?;
    let at_arg = format!("--at={at}");
    let mut args = vec![
        "decisions",
        "attempts",
        at_arg.as_str(),
        "--result=provisional",
    ];
    if awaiting {
        args.push("--awaiting-review");
    }
    let listed = koto::run(&args)?;
    let now = now_seconds();
    let provisional: Vec<&Value> = listed
        .get("attempts")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default()
        .iter()
        .filter(|a| a.get("result").and_then(Value::as_str) == Some("provisional"))
        .collect();
    let looks = looks(at, &provisional);
    // koto's awaiting filter keeps the reviews the owner's own answer ended.
    let provisional: Vec<(&Value, Look)> = provisional
        .into_iter()
        .zip(looks)
        .filter(|(_, l)| !awaiting || l.answers.is_empty())
        .collect();
    // koto's own unreadable entries, then what a look missed, under the
    // decision it was missed for.
    let mut unreadable = listed
        .get("unreadable")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    for (a, l) in &provisional {
        for u in &l.unread {
            unreadable.push(json!({
                "session": u.session,
                "id": Value::Null,
                "status": "unreadable",
                "reason": u.reason,
                "decision": format!(
                    "{}:{}",
                    a.get("session").and_then(Value::as_str).unwrap_or(""),
                    a.get("id").and_then(Value::as_str).unwrap_or("")
                ),
            }));
        }
    }
    // Each judgment's reason comes from one list of its session, the
    // sessions read on the bounded pool, rather than from one `decisions
    // show` per judgment, one after another.
    let sessions: Vec<String> = provisional
        .iter()
        .filter_map(|(a, _)| a.get("session").and_then(Value::as_str))
        .map(str::to_string)
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    let mut reasons: BTreeMap<String, BTreeMap<String, String>> = BTreeMap::new();
    for (session, read) in sessions
        .iter()
        .zip(koto::pooled(&sessions, koto::READ_POOL, |s| reasons_in(s)))
    {
        reasons.insert(session.clone(), read?);
    }
    let mut rows: Vec<(String, String, Value)> = Vec::new();
    for (a, look) in provisional {
        if let Some((time, e)) = element(a, now, &look, &reasons)? {
            let key = e
                .get("entry")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            rows.push((time, key, e));
        }
    }
    // Oldest first, so the most recent is last; ties by entry, for output
    // that is the same from run to run.
    rows.sort_by(|x, y| {
        super::epoch_order(&x.0)
            .cmp(&super::epoch_order(&y.0))
            .then_with(|| x.1.cmp(&y.1))
    });
    Ok(json!({
        "v": 1,
        "at": at,
        "awaiting_review": awaiting,
        "decisions": rows.into_iter().map(|r| r.2).collect::<Vec<_>>(),
        "unreadable": unreadable,
    }))
}

/// Raise, in `in_`, the question asking the owner to review the provisional
/// judgment `target` (`<session>:<decision id>`), or return the one already
/// raised. Refused (exit 1, nothing written) when `target` is not a
/// provisional judgment, is already reviewed, or is not at or below `in_`.
pub fn review(in_: &str, target: &str) -> Result<Value, Failure> {
    super::check_name("in", "--in", in_)?;
    koto::check_version()?;
    let (session, id) = ladder::parse_ref("review", "--review", target)?;
    let refuse = |why: String| Failure::refused("review", why).with("entry", json!(target));
    let at_arg = format!("--at={in_}");
    let listed = koto::run(&["decisions", "attempts", &at_arg, "--result=provisional"])?;
    let found = listed
        .get("attempts")
        .and_then(Value::as_array)
        .and_then(|v| {
            v.iter().find(|a| {
                a.get("session").and_then(Value::as_str) == Some(session)
                    && a.get("id").and_then(Value::as_str) == Some(id)
            })
        })
        .cloned();
    let Some(attempt) = found else {
        // Say which refusal it is: no such entry, not provisional, or
        // provisional but outside this session's position.
        return Err(match koto::run(&["decisions", "show", "--", session, id]) {
            Err(r) if r.not_found() => refuse(format!("{target} names no recorded entry")),
            Err(r) => Failure::koto(&r),
            Ok(shown) => {
                let provisional = shown.pointer("/decision/kind").and_then(Value::as_str)
                    == Some("judgment")
                    && shown
                        .pointer("/decision/subject/result")
                        .and_then(Value::as_str)
                        == Some("provisional");
                if provisional {
                    refuse(format!(
                        "{target} is not at or below {in_}; a review question is raised by a session whose position holds the decision"
                    ))
                } else {
                    refuse(format!("{target} is not a provisional judgment"))
                }
            }
        });
    };
    let review = attempt.get("review").cloned().unwrap_or(Value::Null);
    let state = review.get("state").and_then(Value::as_str).unwrap_or("");
    if state != "awaiting" {
        return Err(refuse(format!(
            "{target} is already reviewed (its review reads {state:?}); nothing was raised"
        )));
    }
    // The lookup the listing uses. The owner's own answer on any review
    // question ends the review, and they aren't asked again; one still open is
    // returned. With neither, a new question is raised: a session withdrew the
    // last one, or closed it on the owner's intent, and koto then goes on
    // naming the earliest, also once the new one is closed. When part couldn't
    // be read, the owner may have answered already, so nothing is raised.
    let look = looks(in_, &[&attempt]).pop().unwrap_or_default();
    let open = look
        .open
        .as_ref()
        .map(|q| format!(". The review question {q} is still open"))
        .unwrap_or_default();
    match look.answers.as_slice() {
        [] => {}
        [o] => {
            let how = if o.checked {
                "reviewed, by the owner's answer to".to_string()
            } else {
                format!("{ON_INTENT}, by the pick that closed")
            };
            return Err(refuse(format!(
                "{target} is already {how} {}; nothing was raised. `shirabe question provisional` prints what they said{open}",
                o.question
            )));
        }
        several => {
            return Err(refuse(format!(
                "the owner answered the review of {target} twice, {}, and which answer came last can't be told; nothing was raised{open}",
                both(several)
            )))
        }
    }
    if let Some(q) = look.open {
        return Ok(json!({
            "v": 1,
            "identity": q,
            "entry": target,
            "raised": false,
        }));
    }
    if let Some(u) = look.unread.first() {
        let f = match &u.refused {
            Some(r) => Failure::koto(r),
            None => Failure::new(super::EXIT_KOTO_REFUSED, "koto_output", u.reason.clone()),
        };
        return Err(f
            .with("entry", json!(target))
            .with("unread", json!({"session": u.session, "reason": u.reason})));
    }
    let what = attempt.get("what").and_then(Value::as_str).unwrap_or("");
    let shown = koto::run(&["decisions", "show", "--", session, id])?;
    let reason = shown
        .pointer("/decision/reason")
        .and_then(Value::as_str)
        .unwrap_or("");
    let label = format!(
        "provisional review {}",
        attempt
            .get("identity")
            .and_then(Value::as_str)
            .unwrap_or(target)
    );
    let (context, problem) = review_parts(what, reason);
    let input = json!({
        "context": context,
        "problem": problem,
        "question": REVIEW_ASK,
        "options": REVIEW_OPTIONS
            .iter()
            .map(|(label, reason, next)| json!({"label": label, "reason": reason, "next": next}))
            .collect::<Vec<_>>(),
        "ground": REVIEW_GROUND,
        "waiting": [],
        "label": label,
    });
    let bytes = serde_json::to_vec(&input).expect("JSON serializes");
    let content = content::parse_input(&bytes)?;
    let owner = format!("person:{OWNER}");
    // The question cites the judgment, which makes it the judgment's review,
    // and this session's own undecided attempt, which koto 0.55.0 and later
    // require of a question reaching a person. No session settles a review,
    // so the attempt's ground is a step reserved to the owner.
    let attempt = super::attempt::record_undecided(
        in_,
        &format!("review of provisional decision {target}"),
        "reserved-step",
    )?;
    let raised = record_question_with(
        in_,
        &content,
        &owner,
        false,
        Some(&attempt),
        None,
        &[format!("--basis={target}")],
    );
    // A refused question (the limit on open needs, say) leaves the attempt
    // behind with nothing citing it; reverse it so each retry doesn't add one.
    // The question's own failure is what's reported, with the reversal's
    // refusal beside it when koto refuses that too.
    let mut out = match raised {
        Ok(out) => out,
        // The question is open and rests on the attempt, which stays.
        Err(f) if f.exit == super::EXIT_RAISED_UNCONFIRMED => {
            return Err(f
                .with("entry", json!(target))
                .with("attempt", json!(attempt)));
        }
        Err(mut f) => {
            if let Err(r) =
                super::attempt::reverse_undecided(&attempt, "the review question was not raised")
            {
                f.extra.insert(
                    "attempt_left".into(),
                    json!({"attempt": attempt, "reverse_error": r.message}),
                );
            }
            return Err(f);
        }
    };
    if let Some(o) = out.as_object_mut() {
        o.insert("entry".into(), json!(target));
        o.insert("raised".into(), json!(true));
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_reason_reads_back_in_attempt_layout() {
        let (c, u) = reason_parts("chosen: cache_entries; undo: cheap: a rename; ground: ");
        assert_eq!(c.as_deref(), Some("cache_entries"));
        assert_eq!(u.as_deref(), Some("a rename"));
        assert_eq!(reason_parts("free text"), (None, None));
    }

    /// A review skips the word check for what it quotes, so its own sentences
    /// are held to it here.
    #[test]
    fn the_reviews_own_sentences_hold_no_word_a_person_cannot_look_up() {
        for reason in [
            "chosen: a new table; undo: cheap: a rename; ground: ",
            "free text",
            "",
        ] {
            let (context, problem) = review_parts("Which table holds it?", reason);
            let mut parts = vec![context.as_str(), &problem, REVIEW_ASK, REVIEW_GROUND];
            for (label, reason, next) in &REVIEW_OPTIONS {
                parts.extend([label, reason, next]);
            }
            let found = super::super::words::check(parts.iter().map(|p| (String::new(), *p)));
            assert_eq!(found, []);
        }
    }

    #[test]
    fn a_review_says_what_was_chosen_and_leaves_out_what_was_not_recorded() {
        let (context, problem) = review_parts(
            "table name",
            "chosen: cache_entries; undo: cheap: a rename touches one migration; ground: ",
        );
        assert_eq!(
            context,
            "While nobody was there to ask, a session decided this by itself: table name."
        );
        assert_eq!(
            problem,
            "The work went on with it before a person had looked at it. It chose: cache_entries. Undoing it: a rename touches one migration."
        );
        let (_, problem) = review_parts("table name", " ");
        assert_eq!(
            problem,
            "The work went on with it before a person had looked at it."
        );
    }
}
