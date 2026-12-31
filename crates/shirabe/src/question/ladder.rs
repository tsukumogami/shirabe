//! `shirabe question pass-up`, `settle` and `seen`: what a coordinator does
//! with a question it holds, recorded in koto.
//!
//! - `pass-up` hands a question to the session's own dispatcher or to
//!   `person:owner`. A decision question passes up only on the calling
//!   session's own undecided attempt, in effect, tied to that question: an
//!   attempt by the worker that raised it, an attempt tied to another
//!   question, a reversed or refused attempt and a deciding attempt are each
//!   refused before koto is asked. A need passes with no attempt. koto
//!   records a `readdress` with outcome `passed`; the question keeps its
//!   identity.
//! - `settle` answers a question the calling session holds, as a session:
//!   outcome `answered` when it is the question's current addressee,
//!   `settled` when it raised the question (koto then needs a basis). With
//!   `--owner-note` a relayed claim is recorded as the session's own
//!   decision with the note in its text, never as the owner's answer, and it
//!   is refused for a question waiting on a person. With no identity and
//!   `--what`, it records a `judgment` for a claim that answers no recorded
//!   question. A `--basis` naming an owner answer must be one koto's
//!   precedent read lists in the session's chain, verified or given through
//!   an app; any other basis is only shape-checked. A question whose history holds a ground reserved
//!   for the owner is refused, whoever recorded it. Only a ground koto shows
//!   was recorded above the settling session, by a run still running in its
//!   own place, leaves the settle to koto; when koto can't show that, the
//!   ground holds. Only a ground koto lists can be checked.
//! - `seen` marks an owner's answer given at or below the session as read:
//!   one `judgment` whose basis names the answer. The answer is not changed,
//!   and a second `seen` adds nothing.
//!
//! koto is the authority for every rule it holds: who may answer or pass up
//! a question, the settle basis, the twenty-question limit. Its refusals are
//! passed through as exit 4. What shirabe checks itself it checks before
//! any koto write, exit 1.

use std::collections::BTreeMap;

use serde_json::{json, Map, Value};

use super::attempt::GROUNDS;
use super::content::holds_secret;
use super::koto::{self, History, Refused};
use super::{
    check_identity, check_name, lifecycle, name_ok, parse_recipient, pass_up_recipient,
    read_stored, recipient_string, run_mode, Failure, Stored, OWNER,
};

/// The ground a coordinator may give when a question is merely outside the
/// brief: that question is the coordinator's to settle, not the owner's, so
/// it passes up only to a coordinator.
pub const OUTSIDE_SCOPE: &str = "outside-scope";

fn owner() -> String {
    format!("person:{OWNER}")
}

/// A caller's text: present, not blank, free of control characters and of
/// anything shaped like a secret. The match is never printed.
fn text(field: &str, flag: &str, v: &str) -> Result<(), Failure> {
    if v.trim().is_empty() {
        return Err(Failure::refused(field, format!("{flag} is empty")));
    }
    if v.chars().any(char::is_control) {
        return Err(Failure::refused(
            field,
            format!("{flag} holds a control character"),
        ));
    }
    if holds_secret(v) {
        return Err(Failure::refused(
            field,
            format!("{flag} holds text shaped like a secret (a token, a key or a private key block); remove it"),
        ));
    }
    Ok(())
}

/// A decision id: twelve digits, as koto writes them.
fn decision_id_ok(s: &str) -> bool {
    s.len() == 12 && s.bytes().all(|b| b.is_ascii_digit())
}

/// `<session>:<decision id>`, both in koto's shape.
pub(super) fn parse_ref<'a>(
    field: &str,
    flag: &str,
    s: &'a str,
) -> Result<(&'a str, &'a str), Failure> {
    match s.split_once(':') {
        Some((sess, id)) if name_ok(sess) && decision_id_ok(id) => Ok((sess, id)),
        _ => Err(Failure::refused(
            field,
            format!("{flag} {s:?} is not <session>:<decision id>"),
        )),
    }
}

fn need_of(h: &History) -> String {
    h.raw
        .pointer("/question/need")
        .and_then(Value::as_str)
        .unwrap_or("decision")
        .to_string()
}

fn addressee_of(h: &History) -> String {
    recipient_string(h.raw.get("addressee").unwrap_or(&Value::Null))
        .as_str()
        .unwrap_or("")
        .to_string()
}

fn printed_id(rec: &Value, what: &str) -> Result<String, Failure> {
    rec.get("id")
        .and_then(Value::as_str)
        .map(str::to_string)
        .ok_or_else(|| {
            Failure::new(
                super::EXIT_KOTO_REFUSED,
                "koto_output",
                format!("koto recorded the {what} but printed no id"),
            )
        })
}

fn run_argv(args: &[String]) -> Result<Value, Failure> {
    let argv: Vec<&str> = args.iter().map(String::as_str).collect();
    Ok(koto::run(&argv)?)
}

// ---------------------------------------------------------------------------
// pass-up

pub struct PassUp<'a> {
    pub identity: &'a str,
    pub session: &'a str,
    pub ground: Option<&'a str>,
    pub attempt: Option<&'a str>,
    pub to: Option<&'a str>,
}

/// The session's own undecided attempt for `identity`: in its run, in effect
/// (not reversed or refused), tied to that question, with result
/// `undecided`. Returns `<session>:<id>`.
fn own_attempt(session: &str, identity: &str, attempt: Option<&str>) -> Result<String, Failure> {
    let Some(given) = attempt else {
        return Err(Failure::refused(
            "attempt",
            format!("{session} gave no attempt of its own for {identity}: a decision question is passed up only after the session passing it up tried to decide it and could not. Record that attempt in {session} (shirabe question attempt --in {session} --what \"<a few words of your own on what is asked>\" --result undecided --basis <raiser>:<question id>) and give its id with --attempt; the raiser's own attempt does not count"),
        ));
    };
    let (want_session, want_id) = match given.split_once(':') {
        Some((s, i)) => (Some(s), i),
        None => (None, given),
    };
    if !decision_id_ok(want_id) || want_session.is_some_and(|s| !name_ok(s)) {
        return Err(Failure::refused(
            "attempt",
            format!("--attempt {given:?} is not <decision id> or <session>:<decision id>"),
        ));
    }
    let in_arg = format!("--in={session}");
    let listed = koto::run(&["decisions", "attempts", &in_arg])?;
    let attempts = listed
        .get("attempts")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    let found = attempts.iter().find(|a| {
        a.get("id").and_then(Value::as_str) == Some(want_id)
            && want_session.is_none_or(|s| a.get("session").and_then(Value::as_str) == Some(s))
    });
    let Some(a) = found else {
        return Err(Failure::refused(
            "attempt",
            format!("--attempt {given} names no attempt in {session}'s run; a pass-up rests on {session}'s own attempt, not the raiser's"),
        ));
    };
    // koto prints each attempt's standing as `status`: `in-effect`, or
    // `reversed` once a reversal of it wins, or `refused`. A reversed attempt
    // still reads its old `result`, so the result alone can't be trusted.
    let status = a.get("status").and_then(Value::as_str).unwrap_or("");
    if status != "in-effect" {
        let read = if status.is_empty() {
            "with no status".to_string()
        } else {
            format!("as {status}")
        };
        return Err(Failure::refused(
            "attempt",
            format!("--attempt {given} is not in effect: koto lists it {read}. A reversed or refused attempt is no ground for a pass-up; record a new undecided attempt in {session} and give its id"),
        ));
    }
    let result = a.get("result").and_then(Value::as_str).unwrap_or("");
    if result != "undecided" {
        return Err(Failure::refused(
            "attempt",
            format!("--attempt {given} names a {result} attempt: a decided question is settled, not passed up (shirabe question settle)"),
        ));
    }
    let tied = a
        .get("questions")
        .and_then(Value::as_array)
        .is_some_and(|qs| qs.iter().any(|q| q.as_str() == Some(identity)))
        || a.get("question").and_then(Value::as_str) == Some(identity);
    if !tied {
        return Err(Failure::refused(
            "attempt",
            format!("--attempt {given} is {session}'s attempt at another question, not {identity}: its basis must name the question passed up"),
        ));
    }
    let s = a
        .get("session")
        .and_then(Value::as_str)
        .unwrap_or(session)
        .to_string();
    Ok(format!("{s}:{want_id}"))
}

pub fn pass_up(i: &PassUp) -> Result<Value, Failure> {
    check_name("in", "--in", i.session)?;
    check_identity(i.identity)?;
    koto::check_version()?;
    let ground = i.ground.ok_or_else(|| {
        Failure::refused(
            "ground",
            format!(
                "pass-up needs --ground: why the question is not {}'s to settle, one of {}, or {OUTSIDE_SCOPE} toward a coordinator",
                i.session,
                GROUNDS.join(", ")
            ),
        )
    })?;
    if !GROUNDS.contains(&ground) && ground != OUTSIDE_SCOPE {
        return Err(Failure::refused(
            "ground",
            format!(
                "--ground {ground:?} is not one of {}, {OUTSIDE_SCOPE}",
                GROUNDS.join(", ")
            ),
        ));
    }
    // The session's own dispatcher, which koto holds, or person:owner for a
    // session nothing dispatched. A chain whose dispatcher can't answer, with
    // no live one above it, is refused unless --to names the owner.
    let target = match i.to {
        None => pass_up_recipient(i.session)?,
        Some(t) => {
            let r = parse_recipient(t)?;
            let above = if r == owner() {
                r.clone()
            } else {
                pass_up_recipient(i.session)?
            };
            if r != owner() && r != above {
                return Err(Failure::refused(
                    "to",
                    format!("--to {t}: a question passes up to {}'s own dispatcher ({above}) or to {}, and nowhere else", i.session, owner()),
                ));
            }
            r
        }
    };
    if ground == OUTSIDE_SCOPE && target.starts_with("person:") {
        return Err(Failure::refused(
            "ground",
            format!("--ground {OUTSIDE_SCOPE} passes up only to a coordinator: a question merely outside the brief is the coordinator's to settle, not the owner's"),
        ));
    }
    let h = History::read(i.identity)?;
    if !h.open() {
        return Err(Failure::refused(
            "identity",
            format!(
                "{} is no longer open; a closed question is not passed up",
                i.identity
            ),
        ));
    }
    let need = need_of(&h);
    let basis = if need == "decision" {
        Some(own_attempt(i.session, i.identity, i.attempt)?)
    } else {
        if i.attempt.is_some() {
            return Err(Failure::refused(
                "attempt",
                format!(
                    "{} is a {need} need, which rests on no attempt; leave --attempt out",
                    i.identity
                ),
            ));
        }
        None
    };
    let mut args: Vec<String> = vec![
        "decisions".into(),
        "readdress".into(),
        format!("--in={}", i.session),
        format!("--to={target}"),
        "--by=session".into(),
        format!("--reason=ground: {ground}"),
    ];
    if let Some(b) = &basis {
        args.push(format!("--basis={b}"));
    }
    if let Some(m) = run_mode().as_koto() {
        args.push(format!("--run-mode={m}"));
    }
    args.push("--".into());
    args.push(h.raiser());
    args.push(h.id());
    // Read before the write: what a person won't be told isn't a reason to
    // hold a stored question back, so the output names it and the pass-up
    // goes on, as it does when the content can't be read.
    let unsaid = target
        .starts_with("person:")
        .then(|| not_said(i.identity, &h));
    let rec = run_argv(&args)?;
    let id = printed_id(&rec, "pass-up")?;
    let mut out = Map::new();
    out.insert("v".into(), json!(1));
    out.insert("identity".into(), json!(i.identity));
    out.insert("session".into(), json!(i.session));
    out.insert("id".into(), json!(id));
    out.insert("to".into(), json!(target));
    out.insert("ground".into(), json!(ground));
    out.insert("need".into(), json!(need));
    out.insert("attempt".into(), json!(basis));
    out.insert(
        "addressee".into(),
        rec.get("addressee")
            .map(recipient_string)
            .unwrap_or_else(|| json!(target)),
    );
    out.extend(unsaid.into_iter().flatten());
    Ok(Value::Object(out))
}

/// What the person a stored question goes to won't be told: `without_next`,
/// the options that don't say what happens next, which the prompt shows as
/// not recorded, or `content_unread`, why the content couldn't be read.
/// Nothing when every option says it.
fn not_said(identity: &str, h: &History) -> Option<(String, Value)> {
    let why = match read_stored(identity, h.packet().as_deref()) {
        Ok(Stored::Good(c)) => {
            let labels = c.without_next();
            return (!labels.is_empty()).then(|| ("without_next".into(), json!(labels)));
        }
        Ok(_) => "the question's stored content can't be read".to_string(),
        Err(r) => r.error,
    };
    Some(("content_unread".into(), json!(why)))
}

// ---------------------------------------------------------------------------
// settle

pub struct Settle<'a> {
    pub identity: Option<&'a str>,
    pub session: &'a str,
    pub what: Option<&'a str>,
    pub chosen: Option<&'a str>,
    pub reason: Option<&'a str>,
    pub basis: &'a [String],
    pub owner_note: Option<&'a str>,
    /// Close the question as moot on the person's ruling in `owner_note`,
    /// choosing none of its options.
    pub moot: bool,
}

/// The text recorded for a relayed claim: the choice, then the note, marked
/// as relayed so no reader takes it for the owner's answer.
pub fn relayed_text(chosen: &str, note: &str) -> String {
    format!("{chosen} (relayed, not the owner's answer: {note})")
}

/// The anchor `addressee` names, when the question waits on one: koto names it
/// `anchor:<name>`, or `session:anchor-<id>` when a dispatch link did, since
/// `koto session anchor open` gives every anchor that name.
fn anchor_in(addressee: &str) -> Option<&str> {
    addressee.strip_prefix("anchor:").or_else(|| {
        addressee
            .strip_prefix("session:")
            .filter(|name| name.starts_with("anchor-"))
    })
}

/// What a moot close records as the answer's text: it starts `moot`, names
/// no option, and carries the person's ruling marked as relayed, so no
/// reader takes it for an option the owner picked.
pub const MOOT: &str = "moot: no option chosen";

pub fn moot_text(note: &str) -> String {
    relayed_text(MOOT, note)
}

/// The command a session runs to close `identity` as moot from `session`,
/// named in the refusals that stop a settle the person ruled moot.
fn moot_command(identity: &str, session: &str) -> String {
    format!("shirabe question settle {identity} --in {session} --moot --owner-note \"<the person's ruling, as they gave it>\" --reason <why>")
}

/// The checks a moot close makes once the question's history is read, before
/// anything is written. It is for the session the question waits on: a
/// question waiting on a person is closed by that person's answer or withdrawn
/// by its raiser, and the raiser withdraws its own question rather than
/// answering it.
fn moot_checks(
    identity: &str,
    session: &str,
    addressee: &str,
    raiser: &str,
    note: Option<&str>,
) -> Result<(), Failure> {
    if note.is_none() {
        return Err(Failure::refused(
            "owner_note",
            format!("--moot closes {identity} on the person's ruling: give it as --owner-note, as they gave it. It is recorded as relayed, never as the owner's answer"),
        ));
    }
    if addressee.starts_with("person:") {
        return Err(Failure::refused(
            "moot",
            format!("{identity} waits on {addressee}: only that person's own answer closes it, or a withdrawal by its raiser (shirabe question withdraw {identity} --in {raiser} --reason <the ruling>). Don't withdraw one that offers `go on to` a state on a ruling: leave it open for that person's own answer. A session's moot close is for a question that waits on a session"),
        ));
    }
    if session == raiser {
        return Err(Failure::refused(
            "moot",
            format!("{session} raised {identity}: a raiser closes its own question by withdrawing it (shirabe question withdraw {identity} --in {session} --reason <the ruling>), not with a moot answer"),
        ));
    }
    Ok(())
}

/// The most dispatch links `at_or_below` follows up from a session before it
/// gives up; a real chain is a handful deep, and a loop never ends otherwise.
const MAX_CHAIN: usize = 64;

/// Where a dispatch walk stood: how many origins it read, and the session
/// whose origin it was reading when a koto call failed.
#[derive(Default)]
struct Walked {
    reads: usize,
    at: String,
}

/// Whether `s` is `session` or a session dispatched under it, by following
/// `koto session origin` up from `s`. A session koto does not hold is not
/// below anything; any other koto failure is an error. Every session the
/// walk passes is cached with the verdict, so a later walk that meets one
/// stops there instead of reading the rest of the chain again.
fn at_or_below(
    s: &str,
    session: &str,
    cache: &mut BTreeMap<String, bool>,
) -> Result<bool, Failure> {
    walk_up(s, session, cache, &mut Walked::default(), origin_of).map_err(Failure::from)
}

/// Whether the raising session `raiser` is `session` or below it, on origins
/// from `origin`, which may keep them for other walks.
pub(crate) fn raised_below(
    raiser: &str,
    session: &str,
    origin: impl FnMut(&str) -> Result<Value, koto::Refused>,
) -> Result<bool, koto::Refused> {
    walk_up(
        raiser,
        session,
        &mut BTreeMap::new(),
        &mut Walked::default(),
        origin,
    )
}

/// `koto session origin` for `s`.
pub(crate) fn origin_of(s: &str) -> Result<Value, koto::Refused> {
    koto::run(&["session", "origin", "--", s])
}

fn walk_up(
    s: &str,
    session: &str,
    cache: &mut BTreeMap<String, bool>,
    walked: &mut Walked,
    mut origin: impl FnMut(&str) -> Result<Value, koto::Refused>,
) -> Result<bool, koto::Refused> {
    let mut path: Vec<String> = Vec::new();
    let mut cur = s.to_string();
    let mut verdict: Option<bool> = None;
    for _ in 0..MAX_CHAIN {
        if let Some(v) = cache.get(&cur) {
            verdict = Some(*v);
            break;
        }
        path.push(cur.clone());
        if cur == session {
            verdict = Some(true);
            break;
        }
        if !name_ok(&cur) {
            verdict = Some(false);
            break;
        }
        walked.at = cur.clone();
        let o = match origin(&cur) {
            Ok(o) => o,
            Err(r) if r.not_found() => {
                verdict = Some(false);
                break;
            }
            Err(r) => return Err(r),
        };
        walked.reads += 1;
        if o.pointer("/origin/state").and_then(Value::as_str) != Some("dispatched") {
            verdict = Some(false);
            break;
        }
        match o.pointer("/origin/dispatcher").and_then(Value::as_str) {
            Some(d) if !d.is_empty() => cur = d.to_string(),
            _ => {
                verdict = Some(false);
                break;
            }
        }
    }
    match verdict {
        Some(v) => {
            for p in path {
                cache.insert(p, v);
            }
            Ok(v)
        }
        // Cut off at MAX_CHAIN: only the session asked about is known.
        None => {
            cache.insert(s.to_string(), false);
            Ok(false)
        }
    }
}

/// Whether an owner answer reached `session`, when koto's precedent row tells
/// by itself. `None` when it takes the raiser of the question it answers.
pub(crate) fn settled_by_row(row: &Value, session: &str) -> Option<bool> {
    if row.get("below").and_then(Value::as_bool) == Some(true)
        || row.get("session").and_then(Value::as_str) == Some(session)
    {
        return Some(true);
    }
    match row.get("identity").and_then(Value::as_str) {
        Some(_) => None,
        None => Some(false),
    }
}

/// Whether an owner answer koto's precedent read lists for `session`'s chain
/// reached `session` from below: koto marks it `below`, it was given in
/// `session`, or the question it answers was raised at or below `session`.
/// The last is an answer the person gave beside the raiser, in a harness
/// session's anchor, which koto does not count as below anything. `pending`'s
/// `unseen` (`arrived`) applies the same rule through [`settled_by_row`] and
/// [`raised_below`], so `seen` takes what `unseen` lists.
fn reached_from_below(
    row: &Value,
    session: &str,
    cache: &mut BTreeMap<String, bool>,
) -> Result<bool, Failure> {
    if let Some(reached) = settled_by_row(row, session) {
        return Ok(reached);
    }
    let identity = row.get("identity").and_then(Value::as_str).unwrap_or("");
    let raiser = match History::read(identity) {
        Ok(h) => h.raiser(),
        Err(r) if r.not_found() => return Ok(false),
        Err(r) => return Err(r.into()),
    };
    if raiser.is_empty() {
        return Ok(false);
    }
    at_or_below(&raiser, session, cache)
}

/// Which sessions on `h`'s question's chains are at or below `session`
/// (`true`): the session itself and those on the dispatch chains of the
/// question's raiser, its addressee and each session that passed it up, read
/// up to `session`. The answer settles where an entry stands, never whether
/// it matters: a session missing here, or `false`, can still have recorded a
/// reserved ground, as the raiser of a question a takeover left behind can.
/// `reserved_ground` uses it to refuse a ground at or below `session`
/// outright, with no look at the one exception it makes, and to say in the
/// refusal where the ground was recorded.
///
/// Only those chains are walked, never the chain of every session that left
/// an entry in the history; a long-running run holds many of those, and one
/// walk per entry did not finish within the read budget.
///
/// A koto call that fails stops the walk, and a timeout comes back carrying
/// where: the session it was reading, how many origins it had read, and how
/// many of its chains, the one it stopped in included, were left to walk.
fn on_question_chains(h: &History, session: &str) -> Result<BTreeMap<String, bool>, Failure> {
    let raiser = h.raiser();
    let addressee = addressee_of(h);
    let addressee = addressee
        .strip_prefix("session:")
        .or_else(|| addressee.strip_prefix("anchor:"))
        .unwrap_or("");
    let passed_by = h.entries().iter().filter_map(|e| {
        (e.get("entry").and_then(Value::as_str) == Some("pass-up"))
            .then(|| e.get("session").and_then(Value::as_str))
            .flatten()
    });
    let mut starts: Vec<&str> = Vec::new();
    for s in [raiser.as_str(), addressee].into_iter().chain(passed_by) {
        if !s.is_empty() && s != session && !starts.contains(&s) {
            starts.push(s);
        }
    }
    let mut cache = BTreeMap::new();
    cache.insert(session.to_string(), true);
    let mut walked = Walked::default();
    for (n, s) in starts.iter().enumerate() {
        if let Err(r) = walk_up(s, session, &mut cache, &mut walked, origin_of) {
            if !r.timed_out() {
                return Err(r.into());
            }
            let left = starts.len() - n;
            let mut f = Failure::from(r);
            let cause = f.message.trim_end_matches('.');
            f.message = format!(
                "{cause}. The addressee check walks only the dispatch chains of the question's raiser, addressee and pass-ups up to {session}; it read {} origins and stopped on {}, with {left} of its {} chains left to walk, that one included.",
                walked.reads,
                walked.at,
                starts.len()
            );
            return Err(f.with(
                "walk",
                json!({
                    "stopped_on": walked.at,
                    "walked": walked.reads,
                    "left": left,
                    "chains": starts.len(),
                }),
            ));
        }
    }
    Ok(cache)
}

/// A ground that reserves a question for the owner, as an entry of its
/// history records it.
struct Reserved {
    ground: String,
    /// The entry as the history lists it, `<session>:<id>`.
    by: String,
    /// The entry under the name its session has now, `<name>:<id>`, when it
    /// was read there: `by` then shows another run's decision, or none.
    readable_as: Option<String>,
    /// Whether the entry's session is the settling one or below it on the
    /// question's chains. Never for one read under another name.
    below: bool,
    /// The koto failure that kept the check of whether its session stands
    /// above the settling one from finishing.
    unread: Option<String>,
}

/// The reserved ground in a decision's reason, its `ground: <g>` part, from
/// what `koto decisions show` printed.
fn ground_in(shown: &Value) -> Option<&str> {
    shown
        .pointer("/decision/reason")
        .and_then(Value::as_str)
        .unwrap_or("")
        .split("; ")
        .filter_map(|part| part.strip_prefix("ground: "))
        .find(|g| GROUNDS.contains(g))
}

/// Whether `shown`, what `koto decisions show <session> <id>` printed, holds
/// that decision, recorded by the session whose id is `session_id`. For an
/// entry koto can't read it exits 0 all the same and prints `status`
/// `unreadable` with no `decision`. And a name can pass to a new session:
/// `koto init --replace-terminal` moves a finished one it has to keep aside,
/// and the new one counts its decisions from the same first id, so the name
/// and the id alone can show another decision. The moved run's decisions keep
/// the name they were recorded under, so `session` is that name whichever one
/// the read used.
fn shows_decision(shown: &Value, session: &str, session_id: &str, id: &str) -> bool {
    let is = |at: &str, want: &str| shown.pointer(at).and_then(Value::as_str) == Some(want);
    !session_id.is_empty()
        && is("/decision/id", id)
        && is("/decision/session/name", session)
        && is("/decision/session/id", session_id)
}

/// A counted entry of a question's history: the name of the session that
/// recorded it, that session's id, and the decision's id.
type Entry<'a> = (&'a str, &'a str, &'a str);

/// Why koto doesn't show an entry, from a read `shows_decision` turned down.
fn not_shown(shown: &Value) -> &str {
    if shown.get("decision").is_some_and(Value::is_object) {
        "what it shows isn't the decision the history lists: another session may hold that name now"
    } else {
        shown
            .get("detail")
            .or_else(|| shown.get("status"))
            .and_then(Value::as_str)
            .unwrap_or("no decision printed")
    }
}

/// What `read_moved` found for one entry.
enum Moved {
    /// Not looked up, or its session still has the name it was read by: the
    /// read by name stands.
    Same,
    /// The name the entry's session has now, and the entry's decision as read
    /// under it.
    Shown(String, Value),
    /// A read of the lookup ran out of time, so the settle can be retried.
    Stopped(Refused),
    /// Not found, and why.
    Lost(String),
}

/// Look again for each entry whose read by name didn't show it, under the
/// name koto gives its session now. `koto init --replace-terminal` moves a
/// finished run to a new name with its id and its decisions unchanged, so
/// `koto session list` finds it by the id the history holds.
///
/// One result per entry, in order. A read by name that ran out of time isn't
/// looked into: the budget is spent, and that failure already offers a retry.
/// Any other failed read is, since the run that took the name can be gone too,
/// which koto reports with no code to tell it by. Only the ids say
/// whose decision a read shows: the name comes from the listing, and what is
/// read under it is held to `shows_decision` as the first read was. The
/// listing is read once, and not at all when every entry was shown.
fn read_moved(due: &[Entry], shown: &[Result<Value, Refused>]) -> Vec<Moved> {
    let missed = |(es, sid, id): &Entry, read: &Result<Value, Refused>| {
        !sid.is_empty()
            && match read {
                Ok(v) => !shows_decision(v, es, sid, id),
                Err(r) => !r.timed_out(),
            }
    };
    let missed: Vec<bool> = due.iter().zip(shown).map(|(e, r)| missed(e, r)).collect();
    if !missed.contains(&true) {
        return due.iter().map(|_| Moved::Same).collect();
    }
    let listed = koto::session_ids();
    let entries: Vec<(Entry, bool)> = due.iter().copied().zip(missed).collect();
    koto::pooled(&entries, koto::READ_POOL, |&((es, sid, id), missed)| {
        if !missed {
            return Moved::Same;
        }
        let failed = |r: &Refused, what: String| {
            if r.timed_out() {
                Moved::Stopped(r.clone())
            } else {
                Moved::Lost(format!("{what} failed: {}", r.error.trim_end()))
            }
        };
        let rows = match &listed {
            Ok(rows) => rows,
            Err(r) => return failed(r, "looking for the run by its session id".into()),
        };
        let names: Vec<&str> = rows
            .iter()
            .filter(|(_, listed)| listed == sid)
            .map(|(name, _)| name.as_str())
            .collect();
        let name = match names[..] {
            [name] if name == es => return Moved::Same,
            [name] if name_ok(name) => name,
            [name] => {
                return Moved::Lost(format!(
                    "koto lists the run with the session id {sid} as {name:?}, a name it can't be asked about"
                ))
            }
            [] => {
                return Moved::Lost(format!(
                    "koto lists no run with the session id {sid} here: it may have been removed, or be on another machine"
                ))
            }
            _ => {
                return Moved::Lost(format!(
                    "koto lists {} runs with the session id {sid}: {}",
                    names.len(),
                    names.join(", ")
                ))
            }
        };
        match koto::run(&["decisions", "show", "--", name, id]) {
            Ok(v) if shows_decision(&v, es, sid, id) => Moved::Shown(name.to_string(), v),
            Ok(v) => Moved::Lost(format!(
                "koto lists its run as {name} now, and doesn't show the decision there either: {}",
                match v.get("decision") {
                    Some(d) if d.is_object() => "what it shows is another decision",
                    _ => not_shown(&v),
                }
            )),
            Err(r) => failed(
                &r,
                format!("koto lists its run as {name} now, and reading the decision there"),
            ),
        }
    })
}

/// What a refusal over an entry koto can't show says to do. It never offers
/// another settle, even when what failed may pass: koto stops listing the
/// entries of a run that was removed, so a second one could go past a ground.
/// Only a read that ran out of time leaves it out, since it has its own retry.
const UNREAD_NEXT: &str = "The question stays open. The session it waits on, or one that continues it, passes it up (shirabe question pass-up), not on outside-scope, which reserves nothing. When it waits on an anchor, the run that took the anchor over or that it drives does so, with --in <anchor>. Any other session leaves it there";

/// A ground that reserves `h`'s question for the owner: the `ground: <g>`
/// part of the reason of an attempt tied to the question or of a pass-up of
/// it, read with `koto decisions show`. An attempt koto lists as reversed or
/// refused, and a pass-up it does not count, are skipped; one whose standing
/// koto does not print counts.
///
/// The ground holds whoever recorded it. A session the walk of the
/// question's chains (`on_question_chains`) doesn't tie to `session` is no
/// exception: after a takeover the raiser's origin still names the run that
/// was taken over, so the raiser's own ground is one of those. The one
/// exception is a ground recorded by a session above `session`
/// (`lifecycle::dispatch_chain`) still in its own place (`koto::in_place`),
/// which leaves the settle to koto, whichever session below it is settling:
/// a raiser, say, may close its own question on an owner answer it already
/// has, though its dispatcher passed the question up on a ground. A replaced
/// run gets no exception, since it may be `session`'s own predecessor: a run
/// can be dispatched by the one it takes over from.
/// Whatever koto can't show leaves the ground standing: a failed read, or a
/// succession chain koto doesn't call complete. koto calls none complete in
/// the cloud backend's mirror, in a store that never recorded a successor, or
/// for a session older than the first successor its store recorded.
///
/// Every counted entry costs one read, at most [`koto::READ_POOL`] at a time,
/// and none costs a walk: the settling session's own chain is walked once,
/// and only when a ground was found that isn't at or below it on the
/// question's chains. Each session above whose ground was found then costs
/// `koto::in_place`'s reads, at most three, once.
///
/// An entry its session's name no longer shows is looked for by session id
/// (`read_moved`), since the run may have been moved to another name. A
/// ground found that way always holds: the exception reads the place of the
/// run that has the name now, which says nothing about the one that recorded
/// it. An entry that still can't be read stops the settle, named, since it
/// may hold a ground.
fn reserved_ground(h: &History, session: &str) -> Result<Option<Reserved>, Failure> {
    if !h.raw.get("entries").is_some_and(Value::is_array) {
        return Err(Failure::refused(
            "ground",
            format!("koto printed the question's history with no list of entries: one may hold a ground that reserves the question for the owner, so {session} does not settle it. {UNREAD_NEXT}"),
        ));
    }
    let chains = on_question_chains(h, session)?;
    let mut due: Vec<Entry> = Vec::new();
    for e in h.entries() {
        let entry = e.get("entry").and_then(Value::as_str);
        let counts = match entry {
            Some("attempt") => e
                .get("status")
                .and_then(Value::as_str)
                .is_none_or(|st| st == "in-effect"),
            Some("pass-up") => e.get("counted").and_then(Value::as_bool) != Some(false),
            _ => false,
        };
        if !counts {
            continue;
        }
        let of = |f: &str| e.get(f).and_then(Value::as_str).unwrap_or("");
        let (es, id) = (of("session"), of("id"));
        if !name_ok(es) || !decision_id_ok(id) {
            return Err(Failure::refused(
                "ground",
                format!("the question's history holds an entry koto can't be asked about, session {es:?} id {id:?}: it may hold a ground that reserves the question for the owner, so {session} does not settle it. {UNREAD_NEXT}"),
            ));
        }
        due.push((es, of("session_id"), id));
    }
    let shown = koto::pooled(&due, koto::READ_POOL, |(es, _, id)| {
        koto::run(&["decisions", "show", "--", es, id])
    });
    let moved = read_moved(&due, &shown);
    let mut above: Option<Vec<String>> = None;
    let mut in_place: BTreeMap<&str, bool> = BTreeMap::new();
    let mut unread: Option<String> = None;
    for (((es, sid, id), shown), moved) in due.into_iter().zip(shown).zip(moved) {
        let (shown, moved, lost) = match moved {
            Moved::Same => (shown, None, String::new()),
            Moved::Shown(name, v) => (Ok(v), Some(name), String::new()),
            Moved::Stopped(r) => (Err(r), None, String::new()),
            Moved::Lost(why) => (shown, None, format!("; {why}")),
        };
        let shown = shown.map_err(|r| {
            // One that ran out of time comes with its own command to retry.
            let next = if r.timed_out() {
                String::new()
            } else {
                format!(". {UNREAD_NEXT}")
            };
            let mut f = Failure::from(r);
            f.message = format!(
                "{} (reading {es}:{id}, an entry of the question's history that may hold a ground reserved for the owner{lost}){next}",
                f.message
            );
            f
        })?;
        if !shows_decision(&shown, es, sid, id) {
            let why = not_shown(&shown);
            return Err(Failure::refused(
                "ground",
                format!("koto doesn't show the decision {es}:{id}, an entry of the question's history ({why}{lost}): it may hold a ground that reserves the question for the owner, so {session} does not settle it. {UNREAD_NEXT}"),
            )
            .with("entry", json!(format!("{es}:{id}"))));
        }
        let Some(ground) = ground_in(&shown) else {
            continue;
        };
        // `dispatch_chain` lists `session` itself first, so this guard is what
        // keeps a ground `session` recorded away from the exception: the walk
        // of the question's chains always holds `session` as below.
        // The chains are walked by name, so they place the run that has the
        // name now, not one that was moved.
        let below = moved.is_none() && chains.get(es) == Some(&true);
        if !below && moved.is_none() {
            // A read that fails shows nothing, so the ground stands, and the
            // refusal says what failed.
            let above = above.get_or_insert_with(|| {
                lifecycle::dispatch_chain(session).unwrap_or_else(|f| {
                    unread = Some(f.message);
                    Vec::new()
                })
            });
            if above.iter().any(|a| a == es)
                && *in_place.entry(es).or_insert_with(|| {
                    koto::in_place(es).unwrap_or_else(|r| {
                        unread = Some(r.error);
                        false
                    })
                })
            {
                continue;
            }
        }
        return Ok(Some(Reserved {
            ground: ground.to_string(),
            by: format!("{es}:{id}"),
            readable_as: moved.map(|name| format!("{name}:{id}")),
            below,
            unread,
        }));
    }
    Ok(None)
}

/// Each `--basis` that names an answer by `person:owner` must be an owner
/// answer in effect in `session`'s chain that counts here: one `koto
/// decisions precedent --person owner --chain <session>` lists with a
/// `reading` of `verified` or `program`. koto leaves out of it an answer that
/// doesn't count on this host. A basis that names any other decision is left to
/// koto, which checks only that it exists.
fn check_owner_basis(session: &str, basis: &[String]) -> Result<(), Failure> {
    let mut prec: Option<Value> = None;
    for b in basis {
        let (s, id) = parse_ref("basis", "--basis", b)?;
        let shown = koto::run(&["decisions", "show", "--", s, id])?;
        let d = shown.get("decision").cloned().unwrap_or(Value::Null);
        let owners = d.get("kind").and_then(Value::as_str) == Some("answer")
            && d.pointer("/decider/kind").and_then(Value::as_str) == Some("person")
            && d.pointer("/decider/handle/value").and_then(Value::as_str) == Some(OWNER);
        if !owners {
            continue;
        }
        if prec.is_none() {
            let chain_arg = format!("--chain={session}");
            prec = Some(koto::run(&[
                "decisions",
                "precedent",
                "--person=owner",
                &chain_arg,
            ])?);
        }
        let row = prec
            .as_ref()
            .and_then(|p| p.get("answers"))
            .and_then(Value::as_array)
            .and_then(|rows| {
                rows.iter().find(|r| {
                    r.get("session").and_then(Value::as_str) == Some(s)
                        && r.get("id").and_then(Value::as_str) == Some(id)
                })
            });
        let Some(row) = row else {
            return Err(Failure::refused(
                "basis",
                format!("--basis {b} names an owner answer that is not in effect in {session}'s chain: koto decisions precedent --person owner --chain {session} does not list it. Rest the settle on an owner answer in effect, or on the session's own decision"),
            ));
        };
        let reading = row.get("reading").and_then(Value::as_str).unwrap_or("");
        if !super::owners_reading(reading) {
            return Err(Failure::refused(
                "basis",
                format!(
                    "--basis {b} names an owner answer that does not read as verified here, or as given through an app on this machine (koto reads it as {}); a settle rests only on an owner answer that counts here",
                    if reading.is_empty() { "nothing" } else { reading }
                ),
            )
            .with("reading", json!(reading)));
        }
    }
    Ok(())
}

pub fn settle(i: &Settle) -> Result<Value, Failure> {
    check_name("in", "--in", i.session)?;
    if let Some(id) = i.identity {
        check_identity(id)?;
    }
    for b in i.basis {
        parse_ref("basis", "--basis", b)?;
    }
    if i.moot && (i.chosen.is_some() || i.what.is_some() || i.identity.is_none()) {
        return Err(Failure::usage(
            "--moot closes a recorded question choosing no option: give its identity, and leave --chosen and --what out",
        ));
    }
    let chosen = i.chosen.unwrap_or("");
    if !i.moot {
        text("chosen", "--chosen", chosen)?;
    }
    if let Some(r) = i.reason {
        text("reason", "--reason", r)?;
    }
    if let Some(n) = i.owner_note {
        text("owner_note", "--owner-note", n)?;
    }
    if let Some(w) = i.what {
        text("what", "--what", w)?;
    }
    let Some(identity) = i.identity else {
        // A claim that answers no recorded question.
        let what = i.what.ok_or_else(|| {
            Failure::refused(
                "what",
                "settle with no question identity records a relayed claim: give --what, --chosen and --owner-note",
            )
        })?;
        let note = i.owner_note.ok_or_else(|| {
            Failure::refused(
                "owner_note",
                "settle with no question identity records a relayed claim: give --owner-note with what was relayed",
            )
        })?;
        koto::check_version()?;
        check_owner_basis(i.session, i.basis)?;
        let mut reason = relayed_text(chosen, note);
        if let Some(r) = i.reason {
            reason = format!("{reason}; {r}");
        }
        let mut args: Vec<String> = vec![
            "decisions".into(),
            "record".into(),
            "--kind=judgment".into(),
            "--outcome=settled".into(),
            format!("--subject=what={what}"),
            format!("--reason={reason}"),
        ];
        for b in i.basis {
            args.push(format!("--basis={b}"));
        }
        if let Some(m) = run_mode().as_koto() {
            args.push(format!("--run-mode={m}"));
        }
        args.push("--by=session".into());
        args.push("--".into());
        args.push(i.session.to_string());
        let rec = koto::write(|| run_argv(&args))?;
        let id = printed_id(&rec, "judgment")?;
        return Ok(json!({
            "v": 1,
            "identity": Value::Null,
            "session": i.session,
            "id": id,
            "kind": "judgment",
            "what": what,
            "text": reason,
            "basis": i.basis,
        }));
    };
    if i.what.is_some() {
        return Err(Failure::refused(
            "what",
            "--what is for a claim that answers no recorded question; with a question identity, leave it out",
        ));
    }
    let reason = i.reason.ok_or_else(|| {
        Failure::refused(
            "reason",
            "settle needs --reason: why the session chose as it did",
        )
    })?;
    koto::check_version()?;
    let h = History::read(identity)?;
    let addressee = addressee_of(&h);
    let raiser = h.raiser();
    // A question carried while it waited on the owner is still the owner's,
    // though koto now lists it waiting on the session that holds it: that
    // session presents it to the owner, or the tree's root closes it on the
    // owner's intent; it never settles it as its own, and never closes it
    // moot on a relayed ruling either, as it couldn't before the carry.
    let owner = format!("person:{}", super::OWNER);
    let carried_owner = addressee != owner && h.carried_from_person(&owner);
    if i.moot {
        let waits_on = if carried_owner { &owner } else { &addressee };
        moot_checks(identity, i.session, waits_on, &raiser, i.owner_note)?;
    }
    if !i.moot && carried_owner {
        return Err(Failure::refused(
            "identity",
            format!("{identity} was carried to {addressee} while it waited on {owner}, and a carry moves only where a question is listed: it is still the owner's to answer, so {} does not settle it. Present it to the owner (shirabe question render --person owner), or, at the root of its tree, close it on the owner's stated intent with settle --on-intent. Don't close one that offers `go on to` a state that way: only the owner's own answer to it moves the stuck run on", i.session),
        )
        .with("carried_from", json!(owner)));
    }
    if i.owner_note.is_some() && addressee.starts_with("person:") {
        return Err(Failure::refused(
            "owner_note",
            format!("{identity} waits on {addressee}: a relayed claim is not the owner's answer and does not close it. The question stays open; present it to the owner, or record the claim as this session's own with settle --what"),
        ));
    }
    // A ground reserves the choice for the owner. A moot close makes no
    // choice, so it is not stopped by one.
    if !i.moot {
        if let Some(Reserved {
            ground,
            by,
            readable_as,
            below,
            unread,
        }) = reserved_ground(&h, i.session)?
        {
            let place = match unread {
                _ if below => format!("at or below {}", i.session),
                None => format!(
                    "in a session koto doesn't show above {} and still running in its own place",
                    i.session
                ),
                Some(e) => format!(
                    "in a session koto doesn't show above {} and still running in its own place (a read failed: {})",
                    i.session,
                    e.trim_end()
                ),
            };
            let now = readable_as.as_ref().map_or(String::new(), |at| {
                format!(
                    " (its run has another name now, so read the entry with koto decisions show {})",
                    at.replacen(':', " ", 1)
                )
            });
            // Two kinds of caller are told to leave the question. When it
            // waits on a person, it is where the ground sends it, and a
            // pass-up could move it back down. When it waits on another
            // session, its raiser leaves it for that session to pass on,
            // though koto would take a pass-up from the raiser.
            //
            // Every other caller is given the pass-up and the moot close.
            // koto takes both from the session the question waits on, by name
            // or as an anchor, and from a run continuing that one. When it
            // waits on an anchor, koto takes the name of a run that took the
            // anchor over in some cases only, never when the recipient is
            // typed as a session. It takes the anchor's own name every time,
            // so the commands give that one. A moot close is refused for a
            // raiser (`moot_checks`), so none is given one.
            //
            // koto takes the anchor's name from any caller, so nothing but
            // the message keeps an unrelated session from acting on it. The
            // `moot_command` field carries no condition, so it is left out
            // there, and the message says who may run the close.
            let waits_on_it = addressee == format!("session:{}", i.session)
                || addressee == format!("anchor:{}", i.session);
            let leave = addressee.starts_with("person:") || (i.session == raiser && !waits_on_it);
            let anchor = anchor_in(&addressee).filter(|_| !waits_on_it);
            let acts_as = anchor.unwrap_or(i.session);
            let next = if leave {
                format!("It already waits on {addressee}: leave it there until it is answered")
            } else {
                let holds = match anchor {
                    _ if waits_on_it => String::new(),
                    Some(a) => format!("It waits on the anchor {a}, so what follows is only for a session that took over that anchor, or for the run that anchor drives, and either one acts in the anchor's name with --in {a}. Any other session leaves it there. "),
                    None => format!("It waits on {addressee}, so what follows is only for a session that continues that one; otherwise leave it there. "),
                };
                let attempt = match anchor {
                    // `pass-up` takes only an attempt whose basis names the
                    // question, and the anchor has none until the reader
                    // records it, so the basis is given here.
                    Some(a) => {
                        let id = identity.split_once('/').map_or(identity, |(_, id)| id);
                        format!("<the anchor's own undecided attempt, recorded with --in {a} --basis {raiser}:{id}>")
                    }
                    None => "<its own undecided attempt>".to_string(),
                };
                format!("{holds}Pass it up (shirabe question pass-up {identity} --in {acts_as} --ground {ground} --attempt {attempt})")
            };
            let moot = (!leave && acts_as != raiser).then(|| moot_command(identity, acts_as));
            let close = match (&moot, anchor) {
                (Some(m), Some(a)) => format!("If the person ruled the question moot, a session that took over {a} or the run it drives, and no other, closes it choosing no option: {m}"),
                (Some(m), None) => format!("If the person ruled the question moot, close it choosing no option: {m}"),
                (None, _) => format!("If it no longer needs an answer, its raiser withdraws it: shirabe question withdraw {identity} --in {raiser} --reason <why>"),
            };
            let f = Failure::refused(
                "ground",
                format!("{identity} carries the ground {ground}, recorded by {by}{now} {place}: that ground reserves the question for the owner, so {} does not settle it. {next}. {close}", i.session),
            )
            .with("ground", json!(ground))
            .with("recorded_by", json!(by));
            let f = match readable_as {
                Some(at) => f.with("readable_as", json!(at)),
                None => f,
            };
            return Err(match moot.filter(|_| anchor.is_none()) {
                Some(m) => f.with("moot_command", json!(m)),
                None => f,
            });
        }
    }
    check_owner_basis(i.session, i.basis)?;
    let outcome = if i.session == raiser {
        "settled"
    } else {
        "answered"
    };
    let recorded_text = match (i.moot, i.owner_note) {
        (true, Some(n)) => moot_text(n),
        (false, Some(n)) => relayed_text(chosen, n),
        (_, None) => chosen.to_string(),
    };
    let mut args: Vec<String> = vec![
        "decisions".into(),
        "answer".into(),
        format!("--in={}", i.session),
        format!("--outcome={outcome}"),
        "--by=session".into(),
        format!("--text={recorded_text}"),
        format!("--reason={reason}"),
    ];
    for b in i.basis {
        args.push(format!("--basis={b}"));
    }
    if let Some(m) = run_mode().as_koto() {
        args.push(format!("--run-mode={m}"));
    }
    args.push("--".into());
    args.push(raiser);
    args.push(h.id());
    let rec = koto::write(|| run_argv(&args))?;
    let id = printed_id(&rec, "answer")?;
    Ok(json!({
        "v": 1,
        "identity": identity,
        "session": i.session,
        "id": id,
        "kind": "answer",
        "outcome": outcome,
        "moot": i.moot,
        "text": recorded_text,
        "basis": i.basis,
    }))
}

// ---------------------------------------------------------------------------
// seen

pub struct Seen<'a> {
    pub answer: &'a str,
    pub session: &'a str,
}

pub fn seen(i: &Seen) -> Result<Value, Failure> {
    check_name("in", "--in", i.session)?;
    let (s, id) = match i.answer.split_once(':') {
        Some((s, id)) if name_ok(s) && decision_id_ok(id) => (s, id),
        _ => {
            return Err(Failure::usage(format!(
                "{:?} is not an answer, <session>:<answer id>",
                i.answer
            )))
        }
    };
    koto::check_version()?;
    let shown = koto::run(&["decisions", "show", "--", s, id])?;
    let d = shown.get("decision").cloned().unwrap_or(Value::Null);
    let kind = d.get("kind").and_then(Value::as_str).unwrap_or("");
    let decider = d.pointer("/decider/kind").and_then(Value::as_str);
    let handle = d.pointer("/decider/handle/value").and_then(Value::as_str);
    let outcome = d.get("outcome").and_then(Value::as_str);
    if kind != "answer"
        || decider != Some("person")
        || handle != Some(OWNER)
        || outcome != Some("answered")
    {
        return Err(Failure::refused(
            "answer",
            format!(
                "{} is not an answer the owner gave: koto shows a {} by {}{}",
                i.answer,
                if kind.is_empty() { "decision" } else { kind },
                decider.unwrap_or("an unknown decider"),
                handle.map(|h| format!(":{h}")).unwrap_or_default()
            ),
        ));
    }
    let reading = shown
        .get("reading")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    if !super::counted_reading(&shown) {
        let why = if reading == "program" {
            "it was given through an app, and koto counts such an answer only on the machine that recorded it, which isn't this one".to_string()
        } else if reading.contains("remote") {
            "it reads as a remote session's answer, whose prompt this host did not check"
                .to_string()
        } else if reading.is_empty() {
            "koto gives it no reading".to_string()
        } else {
            format!("koto reads it as {reading}")
        };
        return Err(Failure::refused(
            "answer",
            format!("{} does not read as verified here: {why}", i.answer),
        )
        .with("reading", json!(reading)));
    }
    let chain_arg = format!("--chain={}", i.session);
    let prec = koto::run(&["decisions", "precedent", "--person=owner", &chain_arg])?;
    let row = prec
        .get("answers")
        .and_then(Value::as_array)
        .and_then(|rows| {
            rows.iter()
                .find(|r| {
                    r.get("session").and_then(Value::as_str) == Some(s)
                        && r.get("id").and_then(Value::as_str) == Some(id)
                })
                .cloned()
        });
    let Some(row) = row else {
        return Err(Failure::refused(
            "answer",
            format!("{} is not an owner answer in effect in {}'s chain: only an answer given at or below the session is marked seen there", i.answer, i.session),
        ));
    };
    // The same answers `pending`'s `unseen` lists: given in the session or
    // below it, or to a question raised there. One given above reached the
    // session as precedent, not as something it was waiting to read.
    if !reached_from_below(&row, i.session, &mut BTreeMap::new())? {
        return Err(Failure::refused(
            "answer",
            format!("{} was given in {s}, above {} in its chain: seen marks only an answer given at or below the session, the ones its unseen listing holds. It is listed unseen in {s} and the sessions above it, and is marked seen there", i.answer, i.session),
        ));
    }
    let identity = row
        .get("identity")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    if row.get("cited").and_then(Value::as_bool) == Some(true) {
        return Ok(json!({
            "v": 1,
            "answer": i.answer,
            "identity": identity,
            "session": i.session,
            "id": Value::Null,
            "recorded": false,
        }));
    }
    let mut args: Vec<String> = vec![
        "decisions".into(),
        "record".into(),
        "--kind=judgment".into(),
        "--outcome=settled".into(),
        format!("--subject=what=seen: the owner's answer to {identity}"),
        format!("--basis={s}:{id}"),
        "--reason=marked seen; the answer was already in effect, and this changes nothing".into(),
    ];
    if let Some(m) = run_mode().as_koto() {
        args.push(format!("--run-mode={m}"));
    }
    args.push("--by=session".into());
    args.push("--".into());
    args.push(i.session.to_string());
    let rec = run_argv(&args)?;
    let new_id = printed_id(&rec, "judgment")?;
    Ok(json!({
        "v": 1,
        "answer": i.answer,
        "identity": identity,
        "session": i.session,
        "id": new_id,
        "recorded": true,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn refs_are_session_and_id() {
        assert!(parse_ref("basis", "--basis", "w1:000000000001").is_ok());
        for bad in ["w1", ":000000000001", "w1:", "w1:abc", "-x:000000000001"] {
            assert!(parse_ref("basis", "--basis", bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn relayed_text_names_the_note_as_relayed() {
        let t = relayed_text("B", "the owner said B in a message");
        assert!(t.starts_with("B "));
        assert!(t.contains("relayed, not the owner's answer"));
    }

    #[test]
    fn text_refuses_a_secret_without_echoing_it() {
        let tok = format!("ghp_{}", "a".repeat(30));
        let f = text("chosen", "--chosen", &tok).unwrap_err();
        assert_eq!(f.exit, super::super::EXIT_REFUSED);
        assert!(!f.message.contains(&tok));
    }
}
