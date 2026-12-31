//! The answers that have arrived for a session and that it hasn't acted on
//! yet: `pending`'s `answered` and `unseen`.
//!
//! koto's precedent read lists the owner's answers in the session's chain, a
//! long-running tree's hundreds included. Which of them reached the session
//! from below takes the raising session's name, which only a question's
//! history holds. One history places every answer to that session's
//! questions, so what grows is one read per session that asked, not one per
//! answer. The exception is a session whose questions koto no longer holds:
//! each answer to one takes a read of its own, eight at a time. `seen` places
//! its one answer the same way ([`Reader::place`]), so it takes what `unseen`
//! lists.
//!
//! A read that is slow or fails costs only the answers that depend on it.
//! `answered` and `unseen` are the whole list or null with an error, since
//! their readers take any list as whole. What was read of a list with some
//! answers missing is in `partly_read`, and `unplaced` names the missing
//! ones.

use std::collections::{BTreeMap, BTreeSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Instant;

use serde_json::{json, Value};

use super::koto::{self, History, Refused};
use super::ladder;
use super::{history_if_any, part_error, set_program, untrusted, Failure};

/// Reads kept by key, each made once. A second asker waits for the first and
/// gets what it got, a failure included.
struct Reads<T>(Mutex<BTreeMap<String, Slot<T>>>);

type Slot<T> = Arc<OnceLock<Arc<Result<T, Refused>>>>;

impl<T> Reads<T> {
    fn new() -> Self {
        Reads(Mutex::new(BTreeMap::new()))
    }

    fn get(
        &self,
        key: &str,
        read: impl FnOnce(&str) -> Result<T, Refused>,
    ) -> Arc<Result<T, Refused>> {
        // The map is held only to find the slot, never during a read.
        let slot = self
            .0
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .entry(key.to_string())
            .or_default()
            .clone();
        slot.get_or_init(|| Arc::new(read(key))).clone()
    }
}

/// The koto reads one listing makes for `answered` and `unseen`, shared by
/// the threads that build them.
pub(super) struct Reader {
    /// By question identity; `None` for a question koto doesn't hold.
    histories: Reads<Option<History>>,
    /// By session name.
    origins: Reads<Value>,
}

/// Why something wasn't read: the code and message a listing prints.
#[derive(Clone)]
struct Why {
    code: String,
    message: String,
}

impl From<&Refused> for Why {
    fn from(r: &Refused) -> Self {
        let f = Failure::from(r.clone());
        Why {
            code: f.code,
            message: f.message,
        }
    }
}

/// Where an owner answer stands for the session the listing is for.
#[derive(Clone)]
enum Place {
    /// It reached the session.
    Reached,
    /// It didn't, or koto no longer holds the question it answers.
    Elsewhere,
    /// The read that would tell failed.
    Unread(Box<Refused>),
}

impl From<bool> for Place {
    fn from(reached: bool) -> Self {
        if reached {
            Place::Reached
        } else {
            Place::Elsewhere
        }
    }
}

/// What one answer's history told.
struct Look {
    /// The place of that answer.
    own: Place,
    /// The place of every answer to a question of the same session, when the
    /// history told who that is.
    all: Option<Place>,
}

impl Reader {
    pub(super) fn new() -> Self {
        Reader {
            histories: Reads::new(),
            origins: Reads::new(),
        }
    }

    fn history(&self, identity: &str) -> Arc<Result<Option<History>, Refused>> {
        self.histories.get(identity, history_if_any)
    }

    fn origin(&self, session: &str) -> Result<Value, Refused> {
        (*self.origins.get(session, ladder::origin_of)).clone()
    }

    fn look(&self, identity: &str, here: &str) -> Look {
        let raiser = match &*self.history(identity) {
            Ok(Some(h)) if !h.raiser().is_empty() => h.raiser(),
            Ok(_) => {
                return Look {
                    own: Place::Elsewhere,
                    all: None,
                }
            }
            Err(r) => {
                return Look {
                    own: Place::Unread(Box::new(r.clone())),
                    all: None,
                }
            }
        };
        let place = match ladder::raised_below(&raiser, here, |s| self.origin(s)) {
            Ok(v) => Place::from(v),
            Err(r) => Place::Unread(Box::new(r)),
        };
        Look {
            own: place.clone(),
            all: Some(place),
        }
    }

    /// The place of each of `rows`, in order. Every raising session's first
    /// history is read before any second one, so a session whose reads hang
    /// takes no time from the others. The questions of the answers placed by
    /// then are read beside the second tries, for the same reason.
    fn places(&self, rows: &[Value], here: &str, deadline: Instant) -> Vec<Place> {
        let mut places: Vec<Option<Place>> = rows
            .iter()
            .map(|r| ladder::settled_by_row(r, here).map(Place::from))
            .collect();
        let mut by_raiser: BTreeMap<&str, Vec<usize>> = BTreeMap::new();
        for (i, row) in rows.iter().enumerate() {
            if places[i].is_none() {
                by_raiser
                    .entry(raising_session(identity(row)))
                    .or_default()
                    .push(i);
            }
        }
        let groups: Vec<Vec<usize>> = by_raiser.into_values().collect();
        let first = koto::pooled(&groups, koto::READ_POOL, |g| {
            self.look(identity(&rows[g[0]]), here)
        });
        let mut again: Vec<Group> = Vec::new();
        for (members, look) in groups.into_iter().zip(first) {
            let group = Group::new(members, look);
            if group.done() {
                group.settle(&mut places);
            } else {
                again.push(group);
            }
        }
        let placed: Vec<&str> = rows
            .iter()
            .zip(&places)
            .filter(|(_, p)| matches!(p, Some(Place::Reached)))
            .map(|(r, _)| identity(r))
            .collect();
        std::thread::scope(|s| {
            s.spawn(|| {
                koto::by(deadline, || {
                    koto::pooled(&placed, koto::READ_POOL, |i| {
                        self.history(i);
                    })
                })
            });
            self.look_on(&mut again, rows, here);
        });
        for group in again {
            group.settle(&mut places);
        }
        places
            .into_iter()
            .map(|p| p.expect("every answer is settled by its row or its group"))
            .collect()
    }

    /// The place of the answer in `row`, one of the `rows` koto lists for
    /// `here`'s chain: the one [`Reader::places`] gives it. Its own history is
    /// read first, and the others of the same session only when that one
    /// doesn't tell who asked. The reads after the first are held to
    /// `deadline`.
    pub(super) fn place(
        &self,
        row: &Value,
        rows: &[Value],
        here: &str,
        deadline: impl FnOnce() -> Instant,
    ) -> Result<bool, Refused> {
        if let Some(reached) = ladder::settled_by_row(row, here) {
            return Ok(reached);
        }
        let own = identity(row);
        let mut of_session: Vec<Value> = vec![row.clone()];
        of_session.extend(
            rows.iter()
                .filter(|r| identity(r) != own)
                .filter(|r| raising_session(identity(r)) == raising_session(own))
                .cloned(),
        );
        let mut group = Group::new((0..of_session.len()).collect(), self.look(own, here));
        // koto's word that it no longer holds the question settles it, so
        // only a read that failed is made up for.
        if !group.done() && matches!(group.looks[0].1.own, Place::Unread(_)) {
            koto::by(deadline(), || {
                self.look_on(std::slice::from_mut(&mut group), &of_session, here)
            });
        }
        let mut places = vec![None; of_session.len()];
        group.settle(&mut places);
        match places.swap_remove(0) {
            Some(Place::Reached) => Ok(true),
            Some(Place::Unread(r)) => Err(*r),
            Some(Place::Elsewhere) | None => Ok(false),
        }
    }

    /// Look at the other answers of `groups` whose first look didn't tell who
    /// asked, on the bounded pool. The sessions take turns, so one with many
    /// answers doesn't keep the rest waiting, and a session's looks stop once
    /// one of them tells. Until then each of its answers takes a read, as when
    /// koto no longer holds any of its questions.
    fn look_on(&self, groups: &mut [Group], rows: &[Value], here: &str) {
        let longest = groups.iter().map(|g| g.rows.len()).max().unwrap_or(0);
        let turns: Vec<(usize, usize)> = (1..longest)
            .flat_map(|n| (0..groups.len()).map(move |g| (g, n)))
            .filter_map(|(g, n)| groups[g].rows.get(n).map(|i| (g, *i)))
            .collect();
        let told: Vec<AtomicBool> = groups.iter().map(|_| AtomicBool::new(false)).collect();
        let looks = koto::pooled(&turns, koto::READ_POOL, |(g, i)| {
            if told[*g].load(Ordering::Relaxed) {
                return None;
            }
            let look = self.look(identity(&rows[*i]), here);
            if look.all.is_some() {
                told[*g].store(true, Ordering::Relaxed);
            }
            Some(look)
        });
        for ((g, i), look) in turns.into_iter().zip(looks) {
            groups[g].looks.extend(look.map(|l| (i, l)));
        }
    }
}

/// The answers to one session's questions, by their index in the rows, and
/// what the looks at some of them told.
struct Group {
    rows: Vec<usize>,
    looks: Vec<(usize, Look)>,
}

impl Group {
    fn new(rows: Vec<usize>, first: Look) -> Self {
        let looks = vec![(rows[0], first)];
        Group { rows, looks }
    }

    /// Whether there is nothing left to look at: a look told who asked, or
    /// every answer had one.
    fn done(&self) -> bool {
        self.looks.len() == self.rows.len() || self.looks.iter().any(|(_, l)| l.all.is_some())
    }

    /// Give each answer its place.
    fn settle(self, places: &mut [Option<Place>]) {
        let all = self.looks.iter().find_map(|(_, l)| l.all.clone());
        for i in &self.rows {
            places[*i] = all.clone();
        }
        for (i, look) in self.looks {
            // Its own history settles it, whatever the others show.
            if all.is_none() || matches!(look.own, Place::Elsewhere) {
                places[i] = Some(look.own);
            }
        }
    }
}

fn identity(row: &Value) -> &str {
    row.get("identity").and_then(Value::as_str).unwrap_or("")
}

/// The raising session's id, the first part of a question's identity.
fn raising_session(identity: &str) -> &str {
    identity.split_once('/').map_or(identity, |(sid, _)| sid)
}

/// An answer, or a question that may have one, that a list lacks.
struct Missing {
    identity: String,
    /// koto's row for the answer; null for a question the session raised,
    /// whose answer only its history would show.
    row: Value,
    why: Why,
}

/// The owner's answers that reached the session.
pub(super) struct Reached {
    /// koto's rows.
    rows: Vec<Value>,
    /// The entries of `unseen`.
    unseen: Vec<Value>,
    missing: Vec<Missing>,
    /// How many answers there were to place.
    of: usize,
}

/// The answers to questions the session raised.
pub(super) struct Listed {
    answers: BTreeMap<String, Value>,
    missing: Vec<Missing>,
    /// How many questions the session raised.
    of: usize,
}

/// koto's owner-precedent read for `here`'s chain, and the answers in it that
/// reached `here` from below and that no decision in its run cites yet. The
/// reads are held to `deadline`. The error is the one both lists carry when
/// koto didn't list the answers at all.
pub(super) fn read_reached(
    here: &str,
    reader: &Reader,
    deadline: Instant,
) -> Result<Reached, Value> {
    let chain_arg = format!("--chain={here}");
    let prec =
        koto::run(&["decisions", "precedent", "--person=owner", &chain_arg]).map_err(|r| {
            part_error(
                &r.code,
                format!(
                    "koto decisions precedent --person owner --chain {here} failed: {}",
                    r.error
                ),
            )
        })?;
    let rows: Vec<Value> = prec
        .get("answers")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[])
        .iter()
        .filter(|a| a.get("cited").and_then(Value::as_bool) == Some(false))
        .filter(|a| a.get("identity").is_some_and(Value::is_string))
        .cloned()
        .collect();
    let places = reader.places(&rows, here, deadline);
    let mut out = Reached {
        of: rows.len(),
        rows: Vec::new(),
        unseen: Vec::new(),
        missing: Vec::new(),
    };
    let mut reached = Vec::new();
    for (row, place) in rows.into_iter().zip(places) {
        match place {
            Place::Reached => reached.push(row),
            Place::Elsewhere => {}
            Place::Unread(r) => out.missing.push(Missing {
                identity: identity(&row).to_string(),
                row,
                why: (&*r).into(),
            }),
        }
    }
    let histories = koto::pooled(&reached, koto::READ_POOL, |r| reader.history(identity(r)));
    for (row, history) in reached.into_iter().zip(histories) {
        // Placed by another answer of the same session, and koto doesn't hold
        // this one's question: `seen` would refuse it, so it isn't listed.
        if matches!(&*history, Ok(None)) && ladder::settled_by_row(&row, here).is_none() {
            continue;
        }
        out.unseen.push(unseen_entry(&row, &history));
        out.rows.push(row);
    }
    Ok(out)
}

/// One `unseen` entry: the question the answer answers, its label, the
/// answer's text, the session it was given in and koto's `reading`, as koto
/// prints them. `question` is null when koto no longer holds the question. It
/// is null with a `question_error` beside it when it couldn't be read.
fn unseen_entry(row: &Value, history: &Result<Option<History>, Refused>) -> Value {
    let field = |k: &str| row.get(k).cloned().unwrap_or(Value::Null);
    let question = match history {
        Ok(Some(h)) => h.raw.pointer("/question/text").cloned(),
        _ => None,
    };
    let mut entry = json!({
        "identity": identity(row),
        "question": question,
        "label": field("label"),
        "text": field("text"),
        "session": field("session"),
        "id": field("id"),
        "answer": answer_of(row),
        "reading": field("reading"),
        "time": field("time"),
    });
    if let Err(r) = history {
        let why = Why::from(r);
        entry["question_error"] = part_error(&why.code, why.message);
    }
    set_program(&mut entry, row);
    entry
}

/// The answer as `seen` takes it, `<session>:<id>`.
fn answer_of(row: &Value) -> Value {
    let field = |k: &str| row.get(k).and_then(Value::as_str);
    match (field("session"), field("id")) {
        (Some(s), Some(i)) => json!(format!("{s}:{i}")),
        _ => Value::Null,
    }
}

/// The answers to questions `session` raised that have arrived and that no
/// decision in its run cites yet, by identity: koto's list of the session's
/// escalations, and the history of each.
pub(super) fn read_listed(session: &str, reader: &Reader) -> Result<Listed, Failure> {
    let listed = koto::run(&[
        "decisions",
        "list",
        "--format=v1",
        "--kind=escalate",
        "--",
        session,
    ])?;
    let identities: Vec<String> = listed
        .get("decisions")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[])
        .iter()
        .filter_map(|d| {
            let sid = d.pointer("/decision/session/id").and_then(Value::as_str)?;
            let id = d.get("id").and_then(Value::as_str)?;
            Some(format!("{sid}/{id}"))
        })
        .collect();
    // Each escalation's history on the bounded pool, in listing order.
    let histories = koto::pooled(&identities, koto::READ_POOL, |i| reader.history(i));
    let mut out = Listed {
        answers: BTreeMap::new(),
        missing: Vec::new(),
        of: identities.len(),
    };
    for (identity, h) in identities.into_iter().zip(histories) {
        let h = match &*h {
            Ok(Some(h)) => h,
            Ok(None) => continue,
            Err(r) => {
                out.missing.push(Missing {
                    identity,
                    row: Value::Null,
                    why: r.into(),
                });
                continue;
            }
        };
        let Some(ans) = h.answer() else { continue };
        if ans.get("outcome").and_then(Value::as_str) != Some("answered") {
            continue;
        }
        let ans_id = ans.get("id").and_then(Value::as_str);
        let ans_session = ans.get("session").and_then(Value::as_str);
        let cited = h.entries().iter().any(|e| {
            e.get("entry").and_then(Value::as_str) == Some("citing")
                && e.get("session").and_then(Value::as_str) == Some(session)
        });
        if cited || ans_id.is_none() || ans_session.is_none() {
            continue;
        }
        let entry = json!({"identity": identity, "answer": ans});
        out.answers.insert(identity, entry);
    }
    Ok(out)
}

/// What the listing prints of the answers that arrived. A null list has its
/// error.
pub(super) struct Arrived {
    pub(super) answered: Value,
    pub(super) unseen: Value,
    pub(super) unplaced: Value,
    pub(super) partly_read: Value,
    pub(super) answered_error: Option<Value>,
    pub(super) unseen_error: Option<Value>,
}

/// Both lists for `here`, from the owner's answers that reached it and the
/// answers to questions it raised.
pub(super) fn arrived(
    here: &str,
    reached: Result<Reached, Value>,
    listed: Result<Listed, Failure>,
) -> Arrived {
    // One precedent read serves both lists: an `answered` without the owner's
    // answers would read as complete.
    let reached = match reached {
        Ok(r) => r,
        Err(e) => {
            return Arrived {
                answered: Value::Null,
                unseen: Value::Null,
                unplaced: Value::Null,
                partly_read: Value::Null,
                answered_error: Some(e.clone()),
                unseen_error: Some(e),
            }
        }
    };
    let mut unplaced: Vec<Value> = reached
        .missing
        .iter()
        .map(|m| unplaced_entry(m, &["answered", "unseen"]))
        .collect();
    let unseen_error = left_out(
        &reached.missing,
        &format!(
            "of the {} owner answers that may have reached {here}",
            reached.of
        ),
        "placed",
    );
    let (answered, answered_error, answered_read) = match listed {
        Err(f) => (
            Value::Null,
            Some(part_error(
                &f.code,
                format!(
                    "the answers to questions {here} raised were not read: {}",
                    f.message
                ),
            )),
            Value::Null,
        ),
        Ok(mut listed) => {
            // The owner's answers already hold, or already name, some of the
            // session's own questions.
            let known: BTreeSet<&str> = reached
                .rows
                .iter()
                .map(identity)
                .chain(reached.missing.iter().map(|m| m.identity.as_str()))
                .collect();
            listed
                .missing
                .retain(|m| !known.contains(m.identity.as_str()));
            unplaced.extend(
                listed
                    .missing
                    .iter()
                    .map(|m| unplaced_entry(m, &["answered"])),
            );
            let own_error = left_out(
                &listed.missing,
                &format!("of the {} questions {here} raised", listed.of),
                "read",
            );
            let list = json!(answered(listed.answers, &reached.rows));
            match both(unseen_error.clone(), own_error) {
                None => (list, None, Value::Null),
                Some(e) => (Value::Null, Some(e), list),
            }
        }
    };
    let (unseen, unseen_read) = if unseen_error.is_none() {
        (json!(reached.unseen), Value::Null)
    } else {
        (Value::Null, json!(reached.unseen))
    };
    let partly_read = if answered_read.is_null() && unseen_read.is_null() {
        Value::Null
    } else {
        json!({"answered": answered_read, "unseen": unseen_read})
    };
    Arrived {
        answered,
        unseen,
        unplaced: json!(unplaced),
        partly_read,
        answered_error,
        unseen_error,
    }
}

/// The answers that have arrived for the session, by identity: `listed`, to
/// questions it raised, and `reached`, the owner's that reached it from below.
fn answered(mut listed: BTreeMap<String, Value>, reached: &[Value]) -> Vec<Value> {
    for a in reached {
        let identity = identity(a);
        listed
            .entry(identity.to_string())
            .or_insert_with(|| json!({"identity": identity, "answer": a}));
    }
    let mut out: Vec<Value> = listed.into_values().collect();
    out.iter_mut().for_each(untrusted::programs);
    out
}

fn unplaced_entry(m: &Missing, missing_from: &[&str]) -> Value {
    let field = |k: &str| m.row.get(k).cloned().unwrap_or(Value::Null);
    json!({
        "identity": m.identity,
        "answer": answer_of(&m.row),
        "label": field("label"),
        "session": field("session"),
        "code": m.why.code,
        "message": m.why.message,
        "missing_from": missing_from,
    })
}

/// The error of a list some answers are missing from: the first one's code,
/// how many there are `among` how many, what couldn't be done with them and
/// where the rest is.
fn left_out(missing: &[Missing], among: &str, verb: &str) -> Option<Value> {
    let first = missing.first()?;
    Some(part_error(
        &first.why.code,
        format!(
            "{} {among} could not be {verb} just now, so the list is not whole and is not printed as one: `unplaced` names what is missing and `partly_read` has the rest. The first: {}",
            missing.len(),
            first.why.message
        ),
    ))
}

/// Two reasons for one list's error, as one: the first's code and both
/// messages.
fn both(a: Option<Value>, b: Option<Value>) -> Option<Value> {
    match (a, b) {
        (Some(a), Some(b)) => {
            let text = |e: &Value| e["message"].as_str().unwrap_or("").to_string();
            Some(part_error(
                a["code"].as_str().unwrap_or("koto_failed"),
                format!("{} Also, {}", text(&a), text(&b)),
            ))
        }
        (a, b) => a.or(b),
    }
}
