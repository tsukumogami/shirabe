//! `shirabe question pending` when the owner has answered many questions:
//! how often it reads a question's history, and what `unseen` and `answered`
//! look like when some answers couldn't be placed. A slow or failed read costs
//! the answers that depend on it and no others, and each of those is named in
//! `unplaced`. Driven against the koto stand-in, whose log says which reads
//! ran.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

/// The variable that sets the limit of one koto call; the listing's shared
/// limit is twice as long.
const CALL_VAR: &str = "SHIRABE_KOTO_CALL_TIMEOUT";

/// The session every listing here is for.
const HERE: &str = "manager";

/// The harness anchor the owner gives most answers in: beside the session
/// that asked, so koto counts them as below nothing.
const BESIDE: &str = "anchor-h";

/// A store in which the owner has answered questions of other sessions.
struct Answers {
    s: Standin,
    rows: Vec<Value>,
}

impl Answers {
    fn new() -> Answers {
        let s = Standin::new();
        s.fleet_koto();
        s.fleet(None, &[], &[]);
        Answers { s, rows: vec![] }
    }

    /// `count` answered questions of `raiser`'s, each with a history koto
    /// holds, answered in `given_in`. Returns their identities.
    fn add(&mut self, raiser: &str, count: usize, given_in: &str, below: bool) -> Vec<String> {
        let mut out = vec![];
        for _ in 0..count {
            let n = self.rows.len() + 1;
            let identity = format!("sid-{raiser}/{n:012}");
            self.s.write(
                &format!("history/sid-{raiser}_{n:012}"),
                json!({
                    "v": 1,
                    "identity": identity,
                    "raiser": {"name": raiser, "id": format!("sid-{raiser}")},
                    "question": {"id": format!("{n:012}"), "text": format!("Question {n}?")},
                    "open": false,
                    "entries": [],
                })
                .to_string(),
            );
            self.rows.push(json!({
                "below": below,
                "cited": false,
                "id": format!("{:012}", n + 500),
                "identity": identity,
                "label": format!("label-{n}"),
                "reading": "verified",
                "session": given_in,
                "text": format!("Answer {n}"),
                "time": "2026-01-02T03:04:05Z",
            }));
            out.push(identity);
        }
        self.s.write(
            "precedent.json",
            json!({"v": 1, "person": "owner", "chain": HERE, "answers": self.rows}).to_string(),
        );
        out
    }

    /// `session` was dispatched by `by`.
    fn dispatched(&self, session: &str, by: &str) {
        self.s.write(
            &format!("origin/{session}"),
            json!({
                "session": session,
                "via": "init",
                "origin": {"state": "dispatched", "dispatcher": by, "dispatcher_kind": "session"},
            })
            .to_string(),
        );
    }

    fn pending(&self) -> Value {
        self.pending_within(None)
    }

    /// The listing, with each koto call held to `call` seconds.
    fn pending_within(&self, call: Option<u32>) -> Value {
        let mut c = self.s.cmd(&["pending", "--in", HERE]);
        if let Some(secs) = call {
            c.env(CALL_VAR, secs.to_string());
        }
        let out = c.assert().success().get_output().clone();
        json(&out.stdout)
    }

    /// `seen` on the owner's answer to `identity`: its exit and what it
    /// printed.
    fn seen(&self, identity: &str) -> (Option<i32>, Value) {
        let row = self
            .rows
            .iter()
            .find(|r| r["identity"] == json!(identity))
            .unwrap();
        let (session, id) = (
            row["session"].as_str().unwrap(),
            row["id"].as_str().unwrap(),
        );
        self.s.write(
            &format!("show/{session}_{id}"),
            json!({
                "v": 1, "id": id, "session": session, "status": "in-effect", "reading": "verified",
                "decision": {
                    "id": id, "kind": "answer", "outcome": "answered",
                    "decider": {"kind": "person", "handle": {"source": "handed", "value": "owner"}, "surface": "terminal"},
                    "subject": {"text": row["text"], "label": row["label"]},
                },
            })
            .to_string(),
        );
        let out = self
            .s
            .cmd(&["seen", &format!("{session}:{id}"), "--in", HERE])
            .output()
            .unwrap();
        (out.status.code(), json(&out.stdout))
    }

    /// `seen` marks the answer to `identity`.
    fn assert_seen(&self, identity: &str) {
        let (code, j) = self.seen(identity);
        assert_eq!(code, Some(0), "{identity}: {j}");
        assert_eq!(j["recorded"], json!(true), "{identity}: {j}");
    }

    /// `seen` refuses the answer to `identity` as one that didn't reach the
    /// session, and records nothing.
    fn assert_not_here(&self, identity: &str) {
        let before = self.s.writes();
        let (code, j) = self.seen(identity);
        assert_eq!(code, Some(1), "{identity}: {j}");
        assert_eq!(j["error"]["field"], json!("answer"), "{identity}: {j}");
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(msg.contains("above manager in its chain"), "{msg}");
        assert_eq!(self.s.writes(), before, "{identity}");
    }

    /// The identities whose history was read, one per read, sorted.
    fn histories(&self) -> Vec<String> {
        let mut v: Vec<String> = self
            .s
            .log()
            .iter()
            .filter_map(|l| l.strip_prefix("decisions history "))
            .map(str::to_string)
            .collect();
        v.sort();
        v
    }
}

/// The `identity` of each entry of a list, sorted.
fn identities(list: &Value) -> Vec<String> {
    let mut v: Vec<String> = list
        .as_array()
        .unwrap_or_else(|| panic!("not a list: {list}"))
        .iter()
        .map(|e| e["identity"].as_str().unwrap().to_string())
        .collect();
    v.sort();
    v
}

fn assert_complete(p: &Value) {
    assert_eq!(p["listing"], json!("complete"), "{p}");
    assert_eq!(p["unread"], json!([]), "{p}");
    assert_eq!(p["unseen_error"], Value::Null, "{p}");
    assert_eq!(p["answered_error"], Value::Null, "{p}");
    assert_eq!(p["unplaced"], json!([]), "{p}");
    assert_eq!(p["partly_read"], Value::Null, "{p}");
}

/// The listing misses exactly `missing`, from `unseen` and `answered` both:
/// neither is printed as a list, both have an error, `unplaced` names each
/// missing answer, and `partly_read` has the rest.
fn assert_missing(p: &Value, missing: &[String], read: &[String]) {
    assert_eq!(p["listing"], json!("partial"), "{p}");
    assert_eq!(p["unread"], json!(["answered", "unseen"]), "{p}");
    for part in ["answered", "unseen"] {
        assert_eq!(p[part], Value::Null, "{part}: {p}");
        let msg = p[format!("{part}_error")]["message"].as_str().unwrap();
        assert!(msg.contains("`unplaced`"), "{part}: {msg}");
    }
    let mut missing = missing.to_vec();
    missing.sort();
    let mut read = read.to_vec();
    read.sort();
    assert_eq!(identities(&p["unplaced"]), missing, "{p}");
    for u in p["unplaced"].as_array().unwrap() {
        assert_eq!(u["missing_from"], json!(["answered", "unseen"]), "{u}");
        for k in ["answer", "label", "session", "code", "message"] {
            assert!(u[k].as_str().is_some_and(|v| !v.is_empty()), "{k}: {u}");
        }
    }
    assert_eq!(identities(&p["partly_read"]["unseen"]), read, "{p}");
    assert_eq!(identities(&p["partly_read"]["answered"]), read, "{p}");
}

#[test]
fn answers_that_never_reached_the_session_cost_one_history_read_per_raising_session() {
    let mut a = Answers::new();
    a.add("other-1", 20, BESIDE, false);
    a.add("other-2", 20, BESIDE, false);
    let p = a.pending();
    assert_complete(&p);
    assert_eq!(p["unseen"], json!([]), "{p}");
    assert_eq!(p["answered"], json!([]), "{p}");
    let read = a.histories();
    assert_eq!(read.len(), 2, "{read:?}");
    assert!(read[0].starts_with("sid-other-1/"), "{read:?}");
    assert!(read[1].starts_with("sid-other-2/"), "{read:?}");
}

#[test]
fn no_question_is_read_twice_for_answered_and_unseen_together() {
    // One question the session raised itself, answered in the session: both
    // lists need its history. And answers that reached it from below.
    let mut a = Answers::new();
    a.dispatched("w1", HERE);
    a.add("w1", 3, BESIDE, false);
    a.add("w2", 2, "w2", true);
    let own = a.add(HERE, 1, HERE, false).remove(0);
    a.s.write(
        &format!("list/{HERE}"),
        json!({"v": 1, "decisions": [
            {"id": own.split('/').nth(1), "decision": {"session": {"id": format!("sid-{HERE}"), "name": HERE}}},
        ]})
        .to_string(),
    );
    let p = a.pending();
    assert_complete(&p);
    assert_eq!(p["unseen"].as_array().unwrap().len(), 6, "{p}");
    let read = a.histories();
    let mut once = read.clone();
    once.dedup();
    assert_eq!(read, once, "a history was read twice");
    assert_eq!(read.len(), 6, "{read:?}");
}

#[test]
fn more_unseen_answers_than_the_limit_allows_one_by_one_are_listed_or_named() {
    // Forty reads of 0.6 seconds, one after another, pass the listing's 20
    // seconds. Whatever the machine's speed, no answer goes missing unsaid.
    let mut a = Answers::new();
    a.dispatched("w1", HERE);
    let all = a.add("w1", 40, BESIDE, false);
    a.s.write("slow", "decisions history |0.6\n");
    let p = a.pending();
    if p["listing"] == json!("complete") {
        assert_complete(&p);
        assert_eq!(identities(&p["unseen"]), all, "{p}");
        assert_eq!(identities(&p["answered"]), all, "{p}");
    } else {
        assert!(
            p["unplaced"].is_array(),
            "the listing came back `partial`, with `answered` and `unseen` both null, and names nothing it left out: {p}"
        );
        // A machine too slow for the first read places none of them: they
        // all wait on the one session.
        assert_missing(&p, &all, &[]);
    }
}

#[test]
fn a_failed_history_read_costs_only_the_answers_of_that_session() {
    let mut a = Answers::new();
    a.dispatched("w1", HERE);
    a.dispatched("w2", HERE);
    let read = a.add("w1", 2, BESIDE, false);
    let lost = a.add("w2", 2, BESIDE, false);
    a.s.write(
        "fail",
        "decisions history sid-w2/|koto_failed|the log could not be read\n",
    );
    let p = a.pending();
    assert_missing(&p, &lost, &read);
    let e = &p["unseen_error"];
    assert_eq!(e["code"], json!("koto_failed"), "{p}");
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("2 of the 4"), "{msg}");
    assert!(msg.contains("the log could not be read"), "{msg}");
    for u in p["unplaced"].as_array().unwrap() {
        assert_eq!(u["code"], json!("koto_failed"), "{u}");
        let why = u["message"].as_str().unwrap();
        assert!(why.contains("the log could not be read"), "{u}");
    }
    assert_eq!(p["unplaced"][0]["session"], json!(BESIDE), "{p}");
    assert_eq!(
        p["unplaced"][0]["answer"],
        json!(format!("{BESIDE}:000000000503")),
        "{p}"
    );
    // Nothing places them for `seen` either: it says why, and marks nothing.
    for identity in &lost {
        let (code, j) = a.seen(identity);
        assert_eq!(code, Some(4), "{identity}: {j}");
        assert_eq!(j["error"]["code"], json!("koto_failed"), "{j}");
        let why = j["error"]["message"].as_str().unwrap();
        assert!(why.contains("the log could not be read"), "{why}");
    }
    assert!(a.s.writes().is_empty(), "{:?}", a.s.writes());
}

#[test]
fn a_failed_read_is_made_up_for_by_the_sessions_next_answer() {
    let mut a = Answers::new();
    a.dispatched("w1", HERE);
    let all = a.add("w1", 3, BESIDE, false);
    a.s.write(
        "fail",
        format!("decisions history {}|koto_failed|unreadable\n", all[0]),
    );
    let p = a.pending();
    // The session is known from the second answer, so the first is placed
    // too; only its question's text is missing.
    assert_complete(&p);
    assert_eq!(identities(&p["unseen"]), all, "{p}");
    let first = &p["unseen"][0];
    assert_eq!(first["question"], Value::Null, "{first}");
    assert_eq!(
        first["question_error"]["code"],
        json!("koto_failed"),
        "{first}"
    );
    // `seen` takes what `unseen` lists, that answer included.
    for identity in &all {
        a.assert_seen(identity);
    }
}

#[test]
fn a_failed_read_doesnt_let_seen_take_an_answer_of_a_session_elsewhere() {
    let mut a = Answers::new();
    let all = a.add("other", 3, BESIDE, false);
    a.s.write(
        "fail",
        format!("decisions history {}|koto_failed|unreadable\n", all[0]),
    );
    let p = a.pending();
    assert_complete(&p);
    assert_eq!(p["unseen"], json!([]), "{p}");
    for identity in &all {
        a.assert_not_here(identity);
    }
}

#[test]
fn a_session_whose_questions_are_all_gone_has_them_looked_for_at_once() {
    // koto holds none of gone's nine questions, so each answer takes a look
    // of its own. After the first, the other eight wait in the stand-in until
    // all of them run: made one after another, they would never meet.
    let mut a = Answers::new();
    a.dispatched("w1", HERE);
    let read = a.add("w1", 8, BESIDE, false);
    let gone = a.add("gone", 9, BESIDE, false);
    a.s.write("not-found", "decisions history sid-gone/\n");
    a.s.write("meet", "decisions history sid-gone/00000000001|8\n");
    let p = a.pending_within(Some(30));
    assert_complete(&p);
    assert_eq!(identities(&p["unseen"]), read, "{p}");
    let looked: Vec<String> = a
        .histories()
        .into_iter()
        .filter(|i| i.starts_with("sid-gone/"))
        .collect();
    assert_eq!(looked, gone, "each is looked for once");
}

#[test]
fn a_second_try_isnt_kept_waiting_by_a_session_whose_reads_hang() {
    // Eight seconds for the listing, four for one call. Every read of w1's
    // histories hangs, and it has more answers than the pool has places. w2's
    // first history fails and its second doesn't.
    let mut a = Answers::new();
    a.dispatched("w1", HERE);
    a.dispatched("w2", HERE);
    let lost = a.add("w1", 12, BESIDE, false);
    let read = a.add("w2", 2, BESIDE, false);
    a.s.write("sleep", "decisions history sid-w1/\n");
    a.s.write(
        "fail",
        format!("decisions history {}|koto_failed|unreadable\n", read[0]),
    );
    let p = a.pending_within(Some(4));
    assert_missing(&p, &lost, &read);
}

#[test]
fn a_question_koto_no_longer_holds_settles_only_its_own_answer() {
    let mut a = Answers::new();
    a.dispatched("w1", HERE);
    let all = a.add("w1", 3, BESIDE, false);
    a.s.write("not-found", format!("decisions history {}\n", all[0]));
    let p = a.pending();
    assert_complete(&p);
    assert_eq!(identities(&p["unseen"]), all[1..], "{p}");
    assert_eq!(identities(&p["answered"]), all[1..], "{p}");
    a.assert_not_here(&all[0]);
    a.assert_seen(&all[1]);
}

#[test]
fn a_failed_origin_leaves_every_answer_below_it_unplaced_with_its_reason() {
    // w3 and w4 were dispatched by w2, whose origin can't be read; w1 is
    // elsewhere in the tree.
    let mut a = Answers::new();
    a.dispatched("w1", HERE);
    a.dispatched("w3", "w2");
    a.dispatched("w4", "w2");
    let read = a.add("w1", 1, BESIDE, false);
    let mut lost = a.add("w2", 1, BESIDE, false);
    lost.extend(a.add("w3", 2, BESIDE, false));
    lost.extend(a.add("w4", 1, BESIDE, false));
    a.s.write(
        "fail",
        "session origin w2|session_lookup_failed|the store could not be reached\n",
    );
    let p = a.pending();
    assert_missing(&p, &lost, &read);
    for u in p["unplaced"].as_array().unwrap() {
        assert_eq!(u["code"], json!("session_lookup_failed"), "{u}");
        let why = u["message"].as_str().unwrap();
        assert!(why.contains("the store could not be reached"), "{u}");
    }
    let origins =
        a.s.log()
            .iter()
            .filter(|l| *l == "session origin w2")
            .count();
    assert_eq!(origins, 1, "the failed origin was read again");
}

#[test]
fn a_session_whose_reads_hang_costs_only_its_own_answers() {
    // Eight seconds for the listing, four for one call. Every read of w2's
    // histories hangs, and it has more answers than the pool has places.
    let mut a = Answers::new();
    a.dispatched("w1", HERE);
    a.dispatched("w2", HERE);
    let lost = a.add("w2", 12, BESIDE, false);
    let read = a.add("w1", 3, BESIDE, false);
    a.s.write("sleep", "decisions history sid-w2/\n");
    let p = a.pending_within(Some(4));
    assert_missing(&p, &lost, &read);
    assert_eq!(p["unseen_error"]["code"], json!("koto_timeout"), "{p}");
    for e in p["partly_read"]["unseen"].as_array().unwrap() {
        assert!(e["question"].is_string(), "{e}");
        assert_eq!(e.get("question_error"), None, "{e}");
    }
    assert_eq!(p["provisional_error"], Value::Null, "{p}");
}

#[test]
fn answers_of_one_session_get_the_place_a_read_of_each_would_give() {
    // The listing reads one history for both; `seen` reads each answer's own.
    let mut a = Answers::new();
    a.dispatched("w1", HERE);
    let here = a.add("w1", 2, BESIDE, false);
    let elsewhere = a.add("other", 2, BESIDE, false);
    let p = a.pending();
    assert_eq!(identities(&p["unseen"]), here, "{p}");
    for identity in &here {
        a.assert_seen(identity);
    }
    for identity in &elsewhere {
        a.assert_not_here(identity);
    }
}

#[test]
fn an_answer_whose_question_text_was_not_read_is_listed_with_the_reason() {
    let mut a = Answers::new();
    let all = a.add("w1", 2, "w1", true);
    a.s.write(
        "fail",
        format!("decisions history {}|koto_failed|unreadable\n", all[0]),
    );
    let p = a.pending();
    assert_complete(&p);
    assert_eq!(identities(&p["unseen"]), all, "{p}");
    let (without, with) = (&p["unseen"][0], &p["unseen"][1]);
    assert_eq!(without["question"], Value::Null, "{without}");
    assert_eq!(without["text"], json!("Answer 1"), "{without}");
    assert_eq!(
        without["question_error"]["code"],
        json!("koto_failed"),
        "{without}"
    );
    let msg = without["question_error"]["message"].as_str().unwrap();
    assert!(msg.contains("unreadable"), "{msg}");
    assert_eq!(with["question"], json!("Question 2?"), "{with}");
    assert_eq!(with.get("question_error"), None, "{with}");
}

#[test]
fn an_answer_whose_question_koto_no_longer_holds_has_no_question_error() {
    let mut a = Answers::new();
    let all = a.add("w1", 1, "w1", true);
    a.s.write("not-found", format!("decisions history {}\n", all[0]));
    let p = a.pending();
    assert_complete(&p);
    assert_eq!(identities(&p["unseen"]), all, "{p}");
    assert_eq!(p["unseen"][0]["question"], Value::Null, "{p}");
    assert_eq!(p["unseen"][0].get("question_error"), None, "{p}");
}

#[test]
fn a_question_the_session_raised_whose_history_fails_is_missing_from_answered_alone() {
    let mut a = Answers::new();
    let read = a.add("w1", 1, "w1", true);
    a.s.write(
        &format!("list/{HERE}"),
        json!({"v": 1, "decisions": [
            {"id": "000000000099", "decision": {"session": {"id": format!("sid-{HERE}"), "name": HERE}}},
        ]})
        .to_string(),
    );
    a.s.write(
        "fail",
        format!("decisions history sid-{HERE}/|koto_failed|unreadable\n"),
    );
    let p = a.pending();
    assert_eq!(p["listing"], json!("partial"), "{p}");
    assert_eq!(p["unread"], json!(["answered"]), "{p}");
    assert_eq!(p["answered"], Value::Null, "{p}");
    assert_eq!(p["answered_error"]["code"], json!("koto_failed"), "{p}");
    assert_eq!(identities(&p["unseen"]), read, "{p}");
    assert_eq!(p["unseen_error"], Value::Null, "{p}");
    let unplaced = p["unplaced"].as_array().unwrap();
    assert_eq!(unplaced.len(), 1, "{p}");
    assert_eq!(
        unplaced[0]["identity"],
        json!(format!("sid-{HERE}/000000000099")),
        "{p}"
    );
    assert_eq!(unplaced[0]["missing_from"], json!(["answered"]), "{p}");
    assert_eq!(identities(&p["partly_read"]["answered"]), read, "{p}");
    assert_eq!(p["partly_read"]["unseen"], Value::Null, "{p}");
}

#[test]
fn a_failed_precedent_read_leaves_the_missing_answers_unknown() {
    let mut a = Answers::new();
    a.add("w1", 1, "w1", true);
    a.s.write(
        "fail",
        "decisions precedent|koto_failed|the precedent read failed\n",
    );
    let p = a.pending();
    assert_eq!(p["unread"], json!(["answered", "unseen"]), "{p}");
    // Which answers there are isn't known, so neither is which are missing.
    assert_eq!(p["unplaced"], Value::Null, "{p}");
    assert_eq!(p["partly_read"], Value::Null, "{p}");
}
