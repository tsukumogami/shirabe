//! `shirabe question first`: the first prompt for the person, in the time a
//! person waits for one.
//!
//! It reads this machine's store only, with koto's local lists, and only the
//! questions of the session's own tree. `pending` stays the full listing: it
//! reads the other machines too, and takes the time that takes. So nothing
//! here ever says that nothing waits: `complete` is always false, what wasn't
//! read is named in `unread`, and a question open for the person that this
//! session's tree doesn't hold is counted in `elsewhere`.
//!
//! It writes nothing: the file it names for the full listing is `pending`'s to
//! make. And it always exits 0: a caller goes on with the full
//! listing whatever happened here, and a read that failed is told apart from
//! one that found nothing by its null.

use std::collections::{BTreeMap, BTreeSet};
use std::time::{Duration, Instant};

use serde_json::{json, Map, Value};

use super::content::Body;
use super::koto::{self, History, Refused};
use super::render::{self, Source};
use super::{
    check_name, epoch_seconds, history_if_any, item_of, kept, listing_file, listing_order, name_ok,
    needcheck, now_seconds, read_stored_by, recipient_string, session, untrusted, Failure,
    FirstArgs, HELD_BY, OWNER,
};

/// How long the whole command may take. A safety net for a slow store, not
/// the time to aim for: what it cuts off is named, never dropped. It doesn't
/// grow with the call timeout, since a person is waiting.
const LIMIT: Duration = Duration::from_secs(4);

/// The earlier runs read for questions carried from them, as `pending` reads
/// them.
const EARLIER_RUNS: usize = super::PREDECESSOR_READS;

/// Where the session stands in this machine's store.
struct Place {
    /// The run it drives, or its newest anchor when it drives none.
    name: String,
    /// The anchors and the run, each a tree to read.
    positions: Vec<String>,
    /// The run whose earlier runs are looked up.
    run: Option<String>,
    /// The run's context keys, when its anchors were taken from the links
    /// among them. A link can outlive its anchor.
    keys: Option<Vec<String>>,
}

impl Place {
    /// Whether `at` is only known from a link of the run's.
    fn linked(&self, at: &str) -> bool {
        self.keys.is_some() && self.run.as_deref() != Some(at)
    }
}

/// What came of one question that may be the person's.
enum Seen {
    /// It can go in a prompt.
    Show(Box<Shown>),
    /// It closed since the list was read, or it isn't the person's.
    Drop,
    /// It waits on something the full listing deals with: a question it
    /// depends on, an answer already kept, a step found done.
    Leave,
    /// It waits on the person and can't go in a prompt here: it couldn't be
    /// read, or has no options. It stays in the count.
    Unread(String),
}

struct Shown {
    item: render::Item,
    waiting: usize,
    time: String,
}

/// What the command read, before it is put into words.
#[derive(Default)]
struct Read {
    session: Option<String>,
    prompt: Option<Value>,
    /// How many questions the prompt holds.
    asked: usize,
    /// The person's questions in this session's tree, the ones that couldn't
    /// be read included. `None` when no tree was read.
    found: Option<usize>,
    left_to_listing: usize,
    /// The person's other questions in this machine's store. `None` when the
    /// store wasn't read.
    elsewhere: Option<Vec<Value>>,
    unread: Vec<Value>,
    /// What the full listing left out, when it was given.
    after: Option<After>,
}

/// What this machine's store holds beside a full listing that has come back.
#[derive(Default)]
struct After {
    /// The person's questions in this session's tree that it doesn't list.
    missing: Vec<String>,
    /// The ones of `elsewhere` that it doesn't list. `None` when the store
    /// wasn't read.
    outside: Option<Vec<Value>>,
    /// Whether the file didn't hold a listing, so nothing was left out.
    unreadable: bool,
    /// Whether part of the session's own tree couldn't be read this time.
    tree_unread: bool,
}

/// The lists of `pending`'s output that hold questions waiting on anyone. An
/// entry in one of them is shown to the person only when it is theirs.
const WAITING: [&str; 3] = ["questions", "needs", "held"];

/// The lists the person is told of whoever an entry waits on.
const TOLD: [&str; 4] = ["met", "kept", "incomplete", "unread_questions"];

/// The identities `pending`'s output shows the person, from the tree and, when
/// the tree went unread, from the store. A question it shows under a session
/// isn't one of them: it may have been passed up to the person since.
fn listed_in(file: &std::path::Path) -> Option<BTreeSet<String>> {
    let v = listing_file::read(file)?;
    let theirs = |q: &&Value| q.get("for_owner") == Some(&Value::Bool(true));
    let mut ids = BTreeSet::new();
    for lists in [Some(&v), v.get("store")].into_iter().flatten() {
        let of = |k: &&str| lists.get(*k).and_then(Value::as_array);
        let waiting = WAITING.iter().filter_map(of).flatten().filter(theirs);
        let told = TOLD.iter().filter_map(of).flatten();
        for q in waiting.chain(told) {
            ids.extend(q.as_str().or_else(|| identity(q)).map(str::to_string));
        }
    }
    Some(ids)
}

pub(super) fn run(a: &FirstArgs) -> Value {
    let started = Instant::now();
    let listed = a.listing.as_deref().map(listed_in);
    let mut read = koto::by_local(started + LIMIT, || {
        let checked = match &a.in_ {
            Some(s) => check_name("in", "--in", s),
            None => Ok(()),
        };
        match checked.and_then(|_| koto::check_version()) {
            Ok(()) => read(
                a.in_.as_deref(),
                started + LIMIT,
                listed.as_ref().map(|l| l.as_ref()),
            ),
            Err(f) => failed(&f),
        }
    });
    if let Some(l) = &listed {
        // Without it the read stopped before it reached the session's tree.
        let unstarted = || After {
            tree_unread: true,
            ..After::default()
        };
        read.after.get_or_insert_with(unstarted).unreadable = l.is_none();
    }
    printed(read, a.elsewhere)
}

/// The output when the command could not start reading.
pub(super) fn not_started(f: &Failure) -> Value {
    printed(failed(f), false)
}

fn failed(f: &Failure) -> Read {
    let mut r = Read::default();
    r.unread.push(left("this machine's store", &f.message));
    r
}

/// The one gap the full listing reports itself, for the same runs, so the
/// message after it doesn't say it again.
const TOO_FAR_BACK: &str = "only the nearest earlier runs are read";

fn left(part: &str, reason: &str) -> Value {
    json!({"part": part, "reason": reason})
}

/// Read this machine's store. `listed` is given once the full listing has come
/// back: what it lists, or `None` within when it couldn't be read. No prompt
/// is made then.
fn read(given: Option<&str>, deadline: Instant, listed: Option<Option<&BTreeSet<String>>>) -> Read {
    let is_listed = |i: &str| listed.flatten().is_some_and(|l| l.contains(i));
    let mut r = Read::default();
    let mut tree: BTreeMap<String, Value> = BTreeMap::new();
    let mut read_any = false;
    let (store, mut earlier) = std::thread::scope(|s| {
        // The whole store's list doesn't need the session's place, so it runs
        // beside the look-up as well as beside the trees.
        let store = s.spawn(move || {
            koto::by_local(deadline, || {
                questions(&["decisions", "open", "--person=owner"]).map_err(|r| r.error)
            })
        });
        let mut before = Vec::new();
        match place(given) {
            Ok(None) => {}
            Ok(Some((p, unread))) => {
                r.unread.extend(unread);
                let (run, keys) = (p.run.clone(), p.keys.clone());
                let earlier = s.spawn(move || {
                    koto::by_local(deadline, || {
                        run.map(|run| earlier_trees(&run, keys.as_deref()))
                    })
                });
                let trees = koto::pooled(&p.positions, koto::READ_POOL, |at| match open_at(at) {
                    // A removed anchor has no tree to miss.
                    Err(_) if p.linked(at) && koto::holds_none(at) => Ok(None),
                    read => read.map(Some),
                });
                for (at, t) in p.positions.iter().zip(trees) {
                    match t {
                        Ok(None) => {}
                        Ok(Some(qs)) => {
                            read_any = true;
                            keep(&mut tree, qs);
                        }
                        Err(why) => r.unread.push(left(&format!("the tree of {at}"), &why)),
                    }
                }
                if let Some((qs, unread)) = joined(earlier) {
                    before = qs;
                    r.unread.extend(unread);
                }
                r.session = Some(p.name);
            }
            Err(why) => r.unread.push(left("which session this is", &why)),
        }
        (joined(store), before)
    });
    // The lists are read side by side, so a question passed up to the person
    // between the reads can still name a session in the tree's. The store's
    // entry counts then. It can also be the older of the two, for a question
    // sent back to a session: `look` settles that from the history.
    if let Ok(all) = &store {
        let theirs: BTreeMap<_, _> = all
            .iter()
            .filter(|q| waits_on_owner(q))
            .filter_map(|q| Some((identity(q)?, q)))
            .collect();
        for q in tree.values_mut().chain(&mut earlier) {
            if let Some(in_store) = identity(q).and_then(|i| theirs.get(i)) {
                if !waits_on_owner(q) {
                    *q = (*in_store).clone();
                }
            }
        }
    }
    // A question an earlier run's tree holds is this session's only where it
    // still is the person's. That is judged only now: before the store's entry
    // replaced it, a question just passed up would have been left out here.
    earlier.retain(may_be_owners);
    keep(&mut tree, earlier);
    let tree_unread = r
        .unread
        .iter()
        .any(|u| u["reason"].as_str() != Some(TOO_FAR_BACK));
    match store {
        Ok(all) => {
            r.elsewhere = Some(
                all.into_iter()
                    .filter(|q| identity(q).is_some_and(|i| !tree.contains_key(i)))
                    .collect(),
            )
        }
        Err(why) => r.unread.push(left("this machine's whole store", &why)),
    }
    if listed.is_some() {
        tree.retain(|i, _| !is_listed(i));
        let outside = r.elsewhere.as_ref().map(|qs| {
            let left_out = |q: &&Value| identity(q).is_some_and(|i| !is_listed(i));
            qs.iter().filter(left_out).cloned().collect()
        });
        r.after = Some(After {
            missing: still_open(tree),
            outside,
            unreadable: false,
            tree_unread,
        });
        return r;
    }
    // An earlier run's tree may be all that was read: what it holds is no
    // longer in `elsewhere`, so it has to be asked or counted here.
    if read_any || !tree.is_empty() {
        ask(&mut r, tree);
    }
    r
}

/// The questions of the tree that are open for the person, whatever keeps one
/// out of a prompt.
fn still_open(tree: BTreeMap<String, Value>) -> Vec<String> {
    let candidates = candidates(tree);
    let seen = looked_at(&candidates);
    let open = candidates.into_iter().zip(seen);
    open.filter(|(_, s)| !matches!(s, Seen::Drop))
        .map(|((i, _), _)| i)
        .collect()
}

/// The questions of the tree that may be the person's, each with whether
/// koto's list has it waiting on them now.
fn candidates(tree: BTreeMap<String, Value>) -> Vec<(String, bool)> {
    tree.into_iter()
        .filter(|(_, q)| may_be_owners(q))
        .map(|(i, q)| (i, waits_on_owner(&q)))
        .collect()
}

fn looked_at(candidates: &[(String, bool)]) -> Vec<Seen> {
    koto::pooled(candidates, koto::READ_POOL, |(i, listed)| {
        look(i, *listed).unwrap_or_else(|f| Seen::Unread(f.message))
    })
}

fn joined<T>(h: std::thread::ScopedJoinHandle<'_, T>) -> T {
    h.join().unwrap_or_else(|e| std::panic::resume_unwind(e))
}

fn identity(q: &Value) -> Option<&str> {
    q.get("identity").and_then(Value::as_str)
}

/// Add a list's questions to the tree. Lists read side by side can disagree on
/// who a question waits on, so an entry that names the person counts over one
/// that doesn't, in either order. Otherwise the first one stays.
fn keep(tree: &mut BTreeMap<String, Value>, questions: Vec<Value>) {
    for q in questions {
        let Some(i) = identity(&q).map(str::to_string) else {
            continue;
        };
        match tree.get(&i) {
            Some(kept) if waits_on_owner(kept) || !waits_on_owner(&q) => {}
            _ => {
                tree.insert(i, q);
            }
        }
    }
}

/// Read each question of the tree that may be the person's, put them in the
/// listing's order and fill the prompt: the steps only the person can take
/// first, and the questions to decide in a prompt of their own once no step
/// is left.
fn ask(r: &mut Read, tree: BTreeMap<String, Value>) {
    let candidates = candidates(tree);
    let seen = looked_at(&candidates);
    let mut shown = Vec::new();
    let mut found = 0;
    for ((i, _), s) in candidates.iter().zip(seen) {
        match s {
            Seen::Show(q) => {
                found += 1;
                shown.push(*q);
            }
            Seen::Drop => {}
            Seen::Leave => r.left_to_listing += 1,
            Seen::Unread(why) => {
                found += 1;
                r.unread.push(left(&format!("the question {i}"), &why));
            }
        }
    }
    shown.sort_by(|a, b| {
        listing_order(
            (false, a.waiting, &a.time, &a.item.identity),
            (false, b.waiting, &b.time, &b.item.identity),
        )
    });
    let (steps, decisions): (Vec<_>, Vec<_>) = shown
        .into_iter()
        .map(|s| s.item)
        .partition(|i| matches!(i.content.body, Body::Need { .. }));
    let next = if steps.is_empty() { &decisions } else { &steps };
    r.found = Some(found);
    if let Some(prompt) = render::first_prompt(next, Source::Untrusted) {
        r.asked = prompt["identities"].as_array().map_or(0, Vec::len);
        r.prompt = Some(prompt);
    }
}

fn is_owner(v: &Value) -> bool {
    recipient_string(v).as_str() == Some("person:owner")
}

/// Whether a list has the question waiting on the person now.
fn waits_on_owner(q: &Value) -> bool {
    q.get("addressee").is_some_and(is_owner)
}

/// Whether a listed question waits on the person, or did before it was moved:
/// a carry readdresses the question to a session, and it stays the person's.
/// [`look`] settles either case from the question's history.
fn may_be_owners(q: &Value) -> bool {
    waits_on_owner(q)
        || q.get("addressees")
            .and_then(Value::as_array)
            .is_some_and(|a| a.iter().any(is_owner))
}

/// Read one question. `listed` says that koto's list has it waiting on the
/// person, which counts where its history doesn't name who it waits on.
fn look(identity: &str, listed: bool) -> Result<Seen, Failure> {
    // An answer kept for it is recorded by the full pass, not asked again.
    if kept::blocking(identity, &mut Vec::new()).is_some() {
        return Ok(Seen::Leave);
    }
    let h = History::read(identity)?;
    // The history is read after the lists, so its word on who the question
    // waits on now is the newer one: it may have been sent back to a session.
    // A history that names nobody says nothing on that, so the list's word
    // stands rather than losing a question of the person's.
    let now = h.raw.get("addressee").filter(|a| !a.is_null());
    let theirs = now.map_or(listed, is_owner);
    if !h.open() || !(theirs || h.carried_from_person(&format!("person:{OWNER}"))) {
        return Ok(Seen::Drop);
    }
    let stored = read_stored_by(identity, h.packet().as_deref(), koto::read_raw)?;
    let item = item_of(identity, &h, stored, || Ok(koto::derived_header(identity)))?;
    if let Some(d) = &item.content.depends_on {
        if history_if_any(d)?.is_some_and(|d| d.open()) {
            return Ok(Seen::Leave);
        }
    }
    let done = || {
        needcheck::last(identity)
            .is_some_and(|l| l.get("result").and_then(Value::as_str) == Some("met"))
    };
    if matches!(item.content.body, Body::Need { .. }) {
        if done() {
            return Ok(Seen::Leave);
        }
        if item.content.need_without_options() {
            return Ok(Seen::Unread("it has no options to prompt with".into()));
        }
    }
    Ok(Seen::Show(Box::new(Shown {
        waiting: item.content.waiting.len(),
        time: h
            .raw
            .pointer("/question/time")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string(),
        item,
    })))
}

/// The questions one of koto's local lists prints.
fn questions(args: &[&str]) -> Result<Vec<Value>, Refused> {
    let v = koto::read(args)?;
    match v.get("questions").and_then(Value::as_array) {
        Some(q) => Ok(q.clone()),
        None => Err(koto::not_a_list(args)),
    }
}

fn open_at(position: &str) -> Result<Vec<Value>, String> {
    questions(&["decisions", "open", &format!("--at={position}")]).map_err(|r| r.error)
}

/// What the trees of the runs `run` was carried from hold, and what of them
/// wasn't read. Only a run named by the two keys a carry leaves is read here:
/// the tree of the session's anchor holds the others. `keys` are `run`'s, when
/// they were listed already.
fn earlier_trees(run: &str, mut keys: Option<&[String]>) -> (Vec<Value>, Vec<Value>) {
    let mut held = Vec::new();
    let mut unread = Vec::new();
    let mut met = BTreeSet::from([run.to_string()]);
    let mut at = run.to_string();
    loop {
        match koto::carried_from_read(&at, keys.take()) {
            Ok(None) => break,
            Ok(Some(p)) if !met.insert(p.clone()) => break,
            Ok(Some(p)) if met.len() > EARLIER_RUNS + 1 => {
                unread.push(left(
                    &format!("the runs before {at}, from {p} back"),
                    TOO_FAR_BACK,
                ));
                break;
            }
            Ok(Some(p)) => {
                match open_at(&p) {
                    Ok(qs) => held.extend(qs),
                    Err(why) => {
                        unread.push(left(&format!("the tree of {p}, an earlier run"), &why))
                    }
                }
                at = p;
            }
            Err(r) => {
                unread.push(left(&format!("the run {at} was carried from"), &r.error));
                break;
            }
        }
    }
    (held, unread)
}

/// Where the session stands, and what of the look-up koto left unread.
/// `None` when there is no session to stand in.
fn place(given: Option<&str>) -> Result<Option<(Place, Vec<Value>)>, String> {
    let mut unread = Vec::new();
    let mut anchors: Vec<String> = Vec::new();
    let mut live: Vec<String> = Vec::new();
    let mut known: BTreeSet<String> = BTreeSet::new();
    if let Some(id) = session::harness_id() {
        let read = koto::read(&["session", "workflows", "--harness-session", &id, "--json"]);
        match read {
            Ok(v) => {
                let list = |k: &str| {
                    v.get(k)
                        .and_then(Value::as_array)
                        .cloned()
                        .unwrap_or_default()
                };
                let name = |e: &Value| e.get("name").and_then(Value::as_str).map(str::to_string);
                anchors = list("anchors").iter().filter_map(name).collect();
                anchors.sort_by_key(|a| std::cmp::Reverse(session::anchor_rank(a, &id)));
                let runs = list("workflows");
                known = runs.iter().filter_map(name).collect();
                live = runs
                    .iter()
                    .filter(|w| w.get("terminal").and_then(Value::as_bool) == Some(false))
                    .filter_map(name)
                    .collect();
                if !whole(&v, &runs) {
                    unread.push(left(
                        "the runs this session drives",
                        "koto couldn't read all of them",
                    ));
                }
            }
            Err(r) if given.is_none() => return Err(r.error),
            Err(r) => unread.push(left("the runs this session drives", &r.error)),
        }
    }
    let mut keys = None;
    let run = match given {
        Some(g) if anchors.iter().any(|a| a == g) => None,
        Some(g) => {
            if !known.contains(g) {
                anchors.clear();
                // Not `session::anchors_of`: it reads the whole hierarchy,
                // more than a second in a large tree.
                match koto::context_keys(g) {
                    Ok(of) => {
                        let links = of.iter().filter_map(|k| k.strip_prefix(HELD_BY));
                        anchors = links.filter(|a| name_ok(a)).map(str::to_string).collect();
                        keys = Some(of);
                    }
                    Err(r) => unread.push(left(&format!("the tree of {g}'s anchor"), &r.error)),
                }
            }
            Some(g.to_string())
        }
        None => match live.as_slice() {
            [one] => Some(one.clone()),
            _ => None,
        },
    };
    let name = given
        .map(str::to_string)
        .or_else(|| run.clone())
        .or_else(|| anchors.first().cloned());
    let Some(name) = name else {
        return Ok(None);
    };
    let mut positions = anchors;
    if let Some(run) = &run {
        if !positions.contains(run) {
            positions.push(run.clone());
        }
    }
    Ok(Some((
        Place {
            name,
            positions,
            run,
            keys,
        },
        unread,
    )))
}

/// Whether koto read every run it was asked for.
fn whole(v: &Value, runs: &[Value]) -> bool {
    let is_empty = |v: Option<&Value>| v.and_then(Value::as_array).is_none_or(Vec::is_empty);
    v.get("complete").and_then(Value::as_bool) == Some(true)
        && v.get("stop").is_none_or(Value::is_null)
        && v.get("refused").and_then(Value::as_u64).unwrap_or(0) == 0
        && runs.iter().all(|w| {
            w.get("read").and_then(Value::as_str) == Some("ok") && is_empty(w.get("unreadable"))
        })
}

// ---------------------------------------------------------------------------
// In words

fn printed(r: Read, with_entries: bool) -> Value {
    let elsewhere = r.elsewhere.as_ref().map(Vec::len);
    let mut out = Map::new();
    out.insert("v".into(), json!(1));
    out.insert("session".into(), json!(r.session));
    out.insert("say".into(), json!(sentences(&r)));
    out.insert("prompt".into(), json!(r.prompt));
    out.insert("found".into(), json!(r.found));
    out.insert("left_to_listing".into(), json!(r.left_to_listing));
    out.insert("elsewhere".into(), json!(elsewhere));
    if let Some(after) = &r.after {
        out.insert("missing_here".into(), json!(after.missing));
        let not_listed = after.outside.as_ref().map(Vec::len);
        out.insert("not_listed".into(), json!(not_listed));
    } else {
        // Where the listing that follows this read can go.
        out.insert("listing_file".into(), json!(listing_file::new_place()));
    }
    if with_entries {
        let entries: Option<Vec<Value>> = r
            .elsewhere
            .as_ref()
            .map(|qs| qs.iter().map(entry).collect());
        out.insert("elsewhere_questions".into(), json!(entries));
        out.insert("untrusted".into(), json!(["elsewhere_questions[].session"]));
    }
    out.insert("unread".into(), json!(r.unread));
    out.insert("complete".into(), json!(false));
    Value::Object(out)
}

/// A question this session's tree doesn't hold: who asked and how long ago,
/// never what it says, since it is another session's.
fn entry(q: &Value) -> Value {
    json!({
        "identity": q.get("identity"),
        "session": q.get("session").and_then(Value::as_str).map(untrusted::text),
        "age_seconds": age(q),
        "asked_on_this_machine": q.get("raised_in_this_home").and_then(Value::as_bool),
    })
}

/// How many seconds ago a listed question was asked.
fn age(q: &Value) -> Option<i64> {
    q.get("time")
        .and_then(Value::as_str)
        .and_then(epoch_seconds)
        .map(|t| (now_seconds() - t).max(0))
}

fn age_words(seconds: i64) -> String {
    let (n, unit) = match seconds {
        s if s < 60 => return "less than a minute old".into(),
        s if s < 3600 => (s / 60, "minute"),
        s if s < 86400 => (s / 3600, "hour"),
        s => (s / 86400, "day"),
    };
    format!("{n} {unit}{} old", if n == 1 { "" } else { "s" })
}

/// The machine a listed question was asked on, when its record says so in a
/// name that can stand in a sentence: it is another session's text.
fn machine(q: &Value) -> Option<&str> {
    q.pointer("/raised_in/machine")
        .and_then(Value::as_str)
        .filter(|m| name_ok(m))
}

/// The one line for the questions that neither this session's tree nor the
/// full listing holds, however many there are: how many, how old, on which
/// machines, and what the person can do. It names no session, since which one
/// to open can't be told from here.
fn outside(qs: &[Value]) -> String {
    let one = qs.len() == 1;
    let mut line = if one {
        "One question".to_string()
    } else {
        format!("{} questions", number(qs.len()))
    };
    if let Some(oldest) = qs.iter().filter_map(age).max() {
        line.push_str(if one { ", " } else { ", the oldest " });
        line.push_str(&age_words(oldest));
    }
    let machines: BTreeSet<&str> = qs.iter().filter_map(machine).collect();
    let machines: Vec<&str> = machines.into_iter().collect();
    if let Some((last, others)) = machines.split_last() {
        line.push_str(", asked on ");
        if !others.is_empty() {
            line.push_str(&format!("{} and ", others.join(", ")));
        }
        line.push_str(last);
    }
    let unknown = qs.iter().filter(|q| machine(q).is_none()).count();
    if !one && unknown == qs.len() {
        line.push_str("; I don't know on which machines they were asked");
    } else if !one && unknown > 0 {
        line.push_str(&format!(
            "; for {} of them I don't know the machine",
            number(unknown).to_lowercase()
        ));
    }
    let place = match machines.len() {
        _ if unknown > 0 => "",
        1 => " on that machine",
        _ => " on those machines",
    };
    format!(
        "{line}. I can't tell which session{} to open. Type /shirabe:pending in the sessions you have open{place}.",
        if one { "" } else { "s" }
    )
}

/// What the person is told once the full listing is back, beside what it
/// shows. Empty when this machine's store holds nothing it left out.
fn sentences_after(after: &After) -> Vec<String> {
    let mut say = Vec::new();
    if after.unreadable {
        say.push(
            "The full list couldn't be read, so this is only what this machine knows of.".into(),
        );
    }
    // The listing may show one of them, but under a session it waited on then.
    let (one, them) = match after.missing.len() {
        1 => ("One question in this session waits".to_string(), "it"),
        n => (
            format!("{} questions in this session wait", number(n)),
            "them",
        ),
    };
    match after.missing.len() {
        0 => {}
        _ if after.unreadable => say.push(format!("{one} on you.")),
        _ => say.push(format!(
            "{one} on you, and the full list doesn't show {them} as waiting on you."
        )),
    }
    if after.tree_unread {
        say.push(
            "Part of this session couldn't be read just now, so more may wait on you here.".into(),
        );
    }
    match after.outside.as_deref() {
        Some([]) => {}
        Some(qs) => say.push(outside(qs)),
        None => say.push(
            "This machine's other sessions couldn't be read, so more may wait on you there.".into(),
        ),
    }
    say
}

/// What the person is told, in order. None of it names a session or an
/// identity, and none of it says that nothing waits.
fn sentences(r: &Read) -> Vec<String> {
    if let Some(after) = &r.after {
        return sentences_after(after);
    }
    let mut say = Vec::new();
    let asked = r.prompt.is_some();
    match r.elsewhere.as_ref().map(Vec::len) {
        Some(0) => {}
        Some(n) => say.push(format!(
            "{} on you that I haven't found under this session.",
            match (n, asked) {
                (1, true) => "One more waits".to_string(),
                (1, false) => "One question waits".to_string(),
                (n, true) => format!("{} more wait", number(n)),
                (n, false) => format!("{} questions wait", number(n)),
            }
        )),
        None if r.found.is_none() => {
            say.push("This machine's questions couldn't be read.".to_string())
        }
        None => say.push(
            "This machine's other sessions couldn't be read, so more may wait on you there."
                .to_string(),
        ),
    }
    match r.found.unwrap_or(0).saturating_sub(r.asked) {
        0 => {}
        1 if asked => say.push("Besides these, one more waits on you in this session.".into()),
        1 => say
            .push("One question in this session waits on you, and the full list shows it.".into()),
        n if asked => say.push(format!(
            "Besides these, {} more wait on you in this session.",
            number(n).to_lowercase()
        )),
        n => say.push(format!(
            "{} questions in this session wait on you, and the full list shows them.",
            number(n)
        )),
    }
    if !r.unread.is_empty() && (r.found.is_some() || r.elsewhere.is_some()) {
        say.push("The quick read didn't get through everything on this machine.".into());
    }
    say.push(
        "I'm reading the full list now, and only that shows everything that waits on you.".into(),
    );
    say
}

fn number(n: usize) -> String {
    const WORDS: [&str; 13] = [
        "Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten",
        "Eleven", "Twelve",
    ];
    WORDS.get(n).map_or(n.to_string(), |w| w.to_string())
}
