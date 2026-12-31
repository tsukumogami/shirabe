//! `shirabe question first`: the first prompt for the person, from this
//! machine's store alone. `shirabe question pending` stays the full listing.

mod question_support;

use question_support::*;
use serde_json::{json, Value};
use std::time::{Duration, Instant};

const ID: &str = "harness-1";

fn anchor() -> String {
    format!("anchor-{ID}")
}

/// The harness session holds one anchor and drives one live run.
fn driving(s: &Standin, run: &str) {
    s.write(
        &format!("workflows/{ID}"),
        json!({
            "v": 1, "harness_session": ID, "store": "local", "complete": true,
            "stop": null, "refused": 0, "current": run,
            "anchors": [{"name": anchor(), "holds": "recorded"}],
            "workflows": [{"name": run, "anchor": anchor(), "terminal": false,
                "read": "ok", "unreadable": []}],
        })
        .to_string(),
    );
}

/// A question as koto's local lists print it, waiting on the owner.
fn listed(identity: &str, session: &str, relation: &str) -> Value {
    let owner = json!({"kind": "person", "handle": "owner", "typed": true});
    json!({
        "identity": identity, "session": session,
        "id": identity.rsplit_once('/').unwrap().1,
        "need": "decision", "text": "Which store?",
        "addressee": owner, "addressees": [owner],
        "relation": relation, "time": "2026-11-27T09:00:00Z",
    })
}

fn open_at(s: &Standin, position: &str, questions: &[Value]) {
    s.write(
        &format!("open-at/{position}"),
        json!({"v": 1, "at": position, "questions": questions}).to_string(),
    );
}

fn open_for_owner(s: &Standin, questions: &[Value]) {
    s.write(
        "open-person.json",
        json!({"v": 1, "person": "owner", "questions": questions}).to_string(),
    );
}

/// Each list koto prints takes 0.7 seconds here, so the three of them read
/// one after another take longer than the limit.
#[test]
fn the_first_prompt_comes_in_under_two_seconds() {
    let s = Standin::new();
    let q = s.serve("worker", "000000000001", &stored_of(&good()), "");
    driving(&s, "boss");
    open_at(&s, &anchor(), &[listed(&q, "worker", "below")]);
    open_at(&s, "boss", &[listed(&q, "worker", "below")]);
    open_for_owner(&s, &[listed(&q, "worker", "below")]);
    s.write("slow", "decisions open |0.7\n");

    let mut best = Duration::MAX;
    for _ in 0..3 {
        let started = Instant::now();
        let out = s
            .cmd(&["first"])
            .env("CLAUDE_CODE_SESSION_ID", ID)
            .output()
            .unwrap();
        best = best.min(started.elapsed());
        let printed: Value = serde_json::from_slice(&out.stdout).unwrap_or(Value::Null);
        assert!(
            out.status.success() && printed["prompt"]["identities"] == json!([q]),
            "the command prints the first prompt in under 2 seconds: no prompt came: {out:?}"
        );
    }
    assert!(
        best < Duration::from_secs(2),
        "the command prints the first prompt in under 2 seconds: the best of three took {best:?}"
    );
}

/// What every output ends on, whatever was found: only the full listing shows
/// everything that waits.
const REST: &str =
    "I'm reading the full list now, and only that shows everything that waits on you.";

fn first_with(s: &Standin, args: &[&str]) -> Value {
    let mut all = vec!["first"];
    all.extend(args);
    let out = s
        .cmd(&all)
        .env("CLAUDE_CODE_SESSION_ID", ID)
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    let v = json(&out.stdout);
    // Whatever happened, it is never the whole list, and says so.
    assert_eq!(v["complete"], json!(false), "{v}");
    assert_eq!(said(&v).last().map(String::as_str), Some(REST), "{v}");
    v
}

fn first(s: &Standin) -> Value {
    first_with(s, &[])
}

fn said(v: &Value) -> Vec<String> {
    serde_json::from_value(v["say"].clone()).unwrap()
}

/// good.json asking `question`, with `waiting` waiting on it.
fn asking(question: &str, waiting: &[&str]) -> Value {
    let mut v = good();
    v["question"] = json!(question);
    v["waiting"] = json!(waiting);
    v
}

/// The same as a step only the person can take.
fn step(question: &str, waiting: &[&str]) -> Value {
    let mut v = asking(question, waiting);
    v["need"] = json!("credential");
    v["needed"] = json!("A deploy token for the staging account.");
    v
}

/// Serve `content` as raised by `session` and return its identity.
fn raised(s: &Standin, session: &str, id: usize, content: &Value) -> String {
    s.serve(session, &format!("{id:012}"), &stored_of(content), "")
}

/// A driven session whose tree and whose store hold `ids`, all waiting on
/// the owner.
fn waiting_in_the_tree(s: &Standin, ids: &[&String]) {
    let all: Vec<Value> = ids.iter().map(|q| listed(q, "worker", "below")).collect();
    driving(s, "boss");
    open_at(s, &anchor(), &all);
    open_at(s, "boss", &all);
    open_for_owner(s, &all);
}

fn identities(v: &Value) -> Vec<String> {
    serde_json::from_value(v["prompt"]["identities"].clone()).unwrap_or_default()
}

#[test]
fn steps_come_first_in_a_prompt_of_their_own_in_the_listings_order() {
    let s = Standin::new();
    let decision = raised(&s, "worker", 1, &asking("Which store?", &["a", "b", "c"]));
    let little = raised(&s, "worker", 2, &step("Will you add the token?", &["a"]));
    let much = raised(&s, "worker", 3, &step("Will you add the key?", &["a", "b"]));
    waiting_in_the_tree(&s, &[&decision, &little, &much]);
    let v = first(&s);
    assert_eq!(identities(&v), [much, little], "{v}");
    assert_eq!(v["found"], json!(3), "{v}");
    assert_eq!(
        said(&v),
        [
            "Besides these, one more waits on you in this session.",
            REST
        ],
        "{v}"
    );
}

/// The prompt has the short form, the message beside it the rest, and the
/// only code in the message is on its last line, the reference.
#[test]
fn the_message_holds_every_part_and_one_code_on_its_last_line() {
    let s = Standin::new();
    let q = raised(&s, "worker", 1, &good());
    waiting_in_the_tree(&s, &[&q]);
    let v = first(&s);
    let p = &v["prompt"];
    let asked = p["questions"][0]["question"].as_str().unwrap();
    for part in ["context", "problem", "question"] {
        assert!(asked.contains(good()[part].as_str().unwrap()), "{part}");
    }
    let options = p["questions"][0]["options"].as_array().unwrap();
    assert_eq!(options.len(), 3);
    assert!(
        options[0]["description"]
            .as_str()
            .unwrap()
            .contains("ecommend"),
        "{options:?}"
    );
    let message = p["message"].as_str().unwrap();
    let (body, last) = message.rsplit_once('\n').unwrap();
    assert_eq!(last, format!("Reference: {}", header(&q)));
    for code in [q.as_str(), "worker", "boss", "sid-", "#", "anchor-"] {
        assert!(!body.contains(code), "`{code}` in {body}");
        assert!(!said(&v).join(" ").contains(code), "`{code}` in {v}");
    }
}

#[test]
fn a_question_outside_the_tree_is_counted_and_never_shown() {
    let s = Standin::new();
    let here = raised(&s, "worker", 1, &good());
    waiting_in_the_tree(&s, &[&here]);
    let far = "sid-stranger/000000000009";
    open_for_owner(
        &s,
        &[
            listed(&here, "worker", "below"),
            listed(far, "stranger", "raised"),
        ],
    );
    let v = first(&s);
    assert_eq!(identities(&v), [here], "{v}");
    assert_eq!(v["elsewhere"], json!(1), "{v}");
    assert_eq!(
        said(&v)[0],
        "One more waits on you that I haven't found under this session."
    );
    assert!(!v.to_string().contains("stranger"), "{v}");
    // Asked for, it is listed with who asked and since when, and no text.
    let v = first_with(&s, &["--elsewhere"]);
    let e = &v["elsewhere_questions"][0];
    assert_eq!(
        (e["identity"].as_str(), e["session"].as_str()),
        (Some(far), Some("stranger")),
        "{v}"
    );
    assert!(e["age_seconds"].is_i64(), "{v}");
    assert!(!e.to_string().contains("Which store?"), "{v}");
}

/// A step the reads of the tree don't list, though it is the person's: the
/// count and the first sentence both hold it, with no prompt to hide behind.
#[test]
fn a_step_the_tree_read_misses_is_the_first_thing_said() {
    let s = Standin::new();
    waiting_in_the_tree(&s, &[]);
    let mut missed = listed("sid-worker/000000000004", "worker", "raised");
    missed["need"] = json!("reserved-step");
    open_for_owner(&s, &[missed.clone()]);
    let v = first(&s);
    assert!(v["prompt"].is_null(), "{v}");
    assert_eq!((&v["found"], &v["elsewhere"]), (&json!(0), &json!(1)));
    assert_eq!(
        said(&v)[0],
        "One question waits on you that I haven't found under this session."
    );
    missed["identity"] = json!("sid-worker/000000000005");
    let other = listed("sid-worker/000000000004", "worker", "raised");
    open_for_owner(&s, &[missed, other]);
    assert_eq!(
        said(&first(&s))[0],
        "Two questions wait on you that I haven't found under this session."
    );
}

/// koto's number of calls: a fixed part, and two for each question that may
/// be the person's. Neither the questions of other sessions nor those that
/// wait on a session add to it.
#[test]
fn the_calls_are_a_fixed_part_and_two_for_each_question() {
    const FIXED: usize = 6;
    const EACH: usize = 2;
    let calls = |asked: usize, others: usize| {
        let s = Standin::new();
        let stored = stored_of(&good());
        let ids: Vec<String> = (1..=asked)
            .map(|i| s.serve("worker", &format!("{i:012}"), &stored, ""))
            .collect();
        waiting_in_the_tree(&s, &ids.iter().collect::<Vec<_>>());
        let mut tree: Vec<Value> = ids.iter().map(|q| listed(q, "worker", "below")).collect();
        let mut store = tree.clone();
        for i in 0..others {
            store.push(listed(&format!("sid-far/{i:012}"), "far", "raised"));
            let mut theirs = listed(&format!("sid-near/{i:012}"), "near", "below");
            theirs["addressee"] = json!({"kind": "session", "name": "boss"});
            theirs["addressees"] = json!([theirs["addressee"]]);
            tree.push(theirs);
        }
        open_at(&s, "boss", &tree);
        open_for_owner(&s, &store);
        let v = first(&s);
        assert_eq!(v["found"], json!(asked), "{v}");
        s.log().len()
    };
    assert_eq!(calls(0, 0), FIXED);
    assert_eq!(calls(3, 0), FIXED + 3 * EACH);
    assert_eq!(calls(3, 40), FIXED + 3 * EACH);
}

#[test]
fn twenty_five_waiting_questions_stay_under_two_seconds() {
    let s = Standin::new();
    let stored = stored_of(&good());
    let ids: Vec<String> = (1..=25)
        .map(|i| s.serve("worker", &format!("{i:012}"), &stored, ""))
        .collect();
    waiting_in_the_tree(&s, &ids.iter().collect::<Vec<_>>());
    // One after another, the fifty reads alone would take five seconds.
    s.write("slow", "decisions history |0.1\ndecisions content |0.1\n");
    let mut best = Duration::MAX;
    for _ in 0..3 {
        let started = Instant::now();
        let v = first(&s);
        best = best.min(started.elapsed());
        assert_eq!(v["found"], json!(25), "{v}");
        assert!(!v["prompt"].is_null(), "{v}");
    }
    assert!(
        best < Duration::from_secs(2),
        "the best of three took {best:?}"
    );
}

/// What the limit cuts off is still counted, is named as unread, and leaves
/// the rest standing.
#[test]
fn what_the_time_limit_cuts_off_is_counted_and_named() {
    let s = Standin::new();
    let quick = raised(&s, "worker", 1, &good());
    let stuck = raised(&s, "worker", 2, &asking("Which queue?", &["a"]));
    waiting_in_the_tree(&s, &[&quick, &stuck]);
    s.write("slow", format!("decisions history {stuck}|30\n"));
    let started = Instant::now();
    let v = first(&s);
    assert!(started.elapsed() < Duration::from_secs(8), "{v}");
    assert_eq!(identities(&v), [quick], "{v}");
    assert_eq!(v["found"], json!(2), "{v}");
    assert!(v["unread"].to_string().contains(&stuck), "{v}");
    assert_eq!(
        said(&v)[0],
        "Besides these, one more waits on you in this session."
    );
}

/// On a day when every list is slower than the limit, nothing was found out,
/// and the output says that rather than a number or an error.
#[test]
fn a_store_slower_than_the_limit_still_gets_an_honest_answer() {
    let s = Standin::new();
    let q = raised(&s, "worker", 1, &good());
    waiting_in_the_tree(&s, &[&q]);
    s.write("slow", "decisions open |30\n");
    let started = Instant::now();
    let v = first(&s);
    let took = started.elapsed();
    assert!(took >= Duration::from_secs(4), "the limit cut it: {took:?}");
    assert!(took < Duration::from_secs(8), "{took:?}");
    assert_eq!(
        (&v["found"], &v["elsewhere"], &v["prompt"]),
        (&json!(null), &json!(null), &json!(null)),
        "{v}"
    );
    assert_eq!(
        said(&v),
        ["This machine's questions couldn't be read.", REST],
        "{v}"
    );
    // Both trees and the whole store are named.
    assert_eq!(v["unread"].as_array().unwrap().len(), 3, "{v}");
}

/// Each koto `first` starts is told to read this machine's store, whichever
/// part of the command starts it; `pending`'s are told nothing, so they read
/// the store koto is configured with.
#[test]
fn every_call_reads_this_machines_store_and_pending_keeps_its_own() {
    let s = Standin::new();
    let plain = raised(&s, "worker", 1, &good());
    let behind = stored_with(
        &stored_of(&asking("Which queue?", &["a"])),
        &[("depends_on", &format!("\"{plain}\""))],
    );
    let behind = s.serve("worker", "000000000002", &behind, "");
    let need = raised(&s, "worker", 3, &step("Will you add the token?", &["a"]));
    waiting_in_the_tree(&s, &[&plain, &behind, &need]);
    s.write("context/boss/coord/predecessor", "older");
    s.write("context/older/coord/carried-by", "boss");
    // A run of another session: its links name its anchors, one of them gone.
    open_at(&s, "far", &[listed(&plain, "worker", "below")]);
    s.write("context/far/koto/links/held-by/anchor-gone", "{}");
    s.write("no-session", "anchor-gone\n");

    let v = first(&s);
    assert_eq!(v["left_to_listing"], json!(1), "{v}");
    first_with(&s, &["--in", "far", "--elsewhere"]);
    let calls = s.stores();
    for part in [
        "version",
        "session workflows",
        "session reports",
        "decisions open --person",
        "decisions open --at",
        "decisions history",
        "decisions content read",
        "context list",
        "context get",
    ] {
        assert!(
            calls.iter().any(|c| c.contains(part)),
            "no {part} in {calls:#?}"
        );
    }
    let others: Vec<_> = calls.iter().filter(|c| !c.starts_with("local ")).collect();
    assert!(others.is_empty(), "not told which store: {others:#?}");

    // Whatever the caller's own setting is, `first` alone overrides it.
    for (set, seen) in [(None, "configured "), (Some("cloud"), "cloud ")] {
        s.write("storelog", "");
        let mut c = s.cmd(&["pending", "--in", "boss"]);
        if let Some(set) = set {
            c.env("KOTO_SESSION_BACKEND", set);
        }
        c.output().unwrap();
        let calls = s.stores();
        assert!(calls.len() > 3, "{calls:#?}");
        assert!(calls.iter().all(|c| c.starts_with(seen)), "{calls:#?}");
    }
}

/// `far` is a run of another session, held by the anchors its links name.
fn held_by(s: &Standin, anchors: &[&str]) {
    driving(s, "boss");
    for a in anchors {
        s.write(&format!("context/far/koto/links/held-by/{a}"), "{}");
    }
}

#[test]
fn a_run_given_by_name_brings_the_trees_of_every_anchor_holding_it() {
    let s = Standin::new();
    let own = raised(&s, "worker", 1, &good());
    let one = raised(&s, "worker", 2, &asking("Which queue?", &["a"]));
    let two = raised(&s, "worker", 3, &asking("Which cache?", &["a"]));
    held_by(&s, &["anchor-one", "anchor-two"]);
    open_at(&s, "far", &[listed(&own, "worker", "below")]);
    open_at(&s, "anchor-one", &[listed(&one, "worker", "below")]);
    open_at(&s, "anchor-two", &[listed(&two, "worker", "below")]);
    let v = first_with(&s, &["--in", "far"]);
    assert_eq!(v["found"], json!(3), "{v}");
    assert_eq!(v["unread"], json!([]), "{v}");
    let log = s.log();
    let count = |p: &str| log.iter().filter(|l| l.starts_with(p)).count();
    assert_eq!(count("context list far"), 1, "one list for both: {log:#?}");
    assert_eq!(count("session hierarchy"), 0, "{log:#?}");
}

/// koto says that one linked anchor doesn't exist and fails on the other for
/// a reason of its own: the first has nothing to read, the second went unread.
#[test]
fn a_removed_anchor_is_left_out_and_a_failing_one_is_unread() {
    let s = Standin::new();
    let own = raised(&s, "worker", 1, &good());
    held_by(&s, &["anchor-gone", "anchor-stuck"]);
    open_at(&s, "far", &[listed(&own, "worker", "below")]);
    s.write("no-session", "anchor-gone\n");
    // The same code and field, and words that say it is gone: only koto's
    // own list of unknown names counts.
    s.write(
        "fail",
        "decisions open --at anchor-stuck|invalid_decision|no session or anchor named 'anchor-stuck' in the local store|at\n",
    );
    let v = first_with(&s, &["--in", "far"]);
    assert_eq!(identities(&v), [own], "{v}");
    let unread = v["unread"].as_array().unwrap();
    assert_eq!(unread.len(), 1, "{v}");
    assert_eq!(unread[0]["part"], json!("the tree of anchor-stuck"), "{v}");
}

#[test]
fn a_run_whose_only_anchor_was_removed_is_read_from_its_own_tree() {
    let s = Standin::new();
    let own = raised(&s, "worker", 1, &good());
    held_by(&s, &["anchor-gone"]);
    open_at(&s, "far", &[listed(&own, "worker", "below")]);
    s.write("no-session", "anchor-gone\n");
    let v = first_with(&s, &["--in", "far"]);
    assert_eq!(identities(&v), [own], "{v}");
    assert_eq!(v["found"], json!(1), "{v}");
    assert_eq!(v["unread"], json!([]), "{v}");

    // With nothing in that tree it is still a read that found none.
    open_at(&s, "far", &[]);
    let v = first_with(&s, &["--in", "far"]);
    assert_eq!(v["found"], json!(0), "{v}");
    assert_eq!(v["unread"], json!([]), "{v}");
}

/// A read that failed is null, never a zero, and never ends in an error.
#[test]
fn a_failed_read_never_looks_like_nothing_found() {
    let unread = "This machine's questions couldn't be read.";
    let s = Standin::new();
    waiting_in_the_tree(&s, &[]);
    s.write("fail", "decisions open |session_lookup_failed|no\n");
    let v = first(&s);
    assert_eq!((&v["found"], &v["elsewhere"]), (&json!(null), &json!(null)));
    assert_eq!(said(&v)[0], unread, "{v}");
    assert_ne!(v["unread"], json!([]), "{v}");

    // Only the whole store's list fails: the tree's questions still come.
    let s = Standin::new();
    let q = raised(&s, "worker", 1, &good());
    waiting_in_the_tree(&s, &[&q]);
    s.write("fail", "decisions open --person|session_lookup_failed|no\n");
    let v = first(&s);
    assert_eq!(identities(&v), [q], "{v}");
    assert_eq!(v["elsewhere"], json!(null), "{v}");
    assert!(
        said(&v)[0].starts_with("This machine's other sessions"),
        "{v}"
    );

    // No koto, a session name koto can't have, and a limit that is no number.
    let out = s.cmd_without_koto(&["first"]).output().unwrap();
    assert!(out.status.success(), "{out:?}");
    assert_eq!(said(&json(&out.stdout))[0], unread);
    assert_eq!(said(&first_with(&s, &["--in", "a b;c"]))[0], unread);
    let out = s
        .cmd(&["first"])
        .env("SHIRABE_KOTO_CALL_TIMEOUT", "soon")
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    assert_eq!(said(&json(&out.stdout))[0], unread);
}

/// The history of a question carried to `boss`, first sent to `from`.
fn carried_history(from: Value) -> String {
    format!(
        ",\"entries\":[{}]",
        json!({"entry": "carried", "counted": true, "from": from,
            "to": {"kind": "session", "name": "boss"}})
    )
}

#[test]
fn a_question_carried_while_it_waited_on_the_person_is_still_asked() {
    let owner = json!({"kind": "person", "handle": "owner"});
    let boss = json!({"kind": "session", "name": "boss"});
    let s = Standin::new();
    let stored = stored_of(&good());
    let mut all = Vec::new();
    // The list has the person among the addressees of both; only the first
    // one's history says it was theirs when it was carried.
    for (id, from) in [("000000000001", &owner), ("000000000002", &boss)] {
        let q = s.serve("worker", id, &stored, &carried_history(from.clone()));
        let mut l = listed(&q, "worker", "below");
        l["addressee"] = boss.clone();
        l["addressees"] = json!([owner, boss]);
        all.push(l);
    }
    driving(&s, "boss");
    open_at(&s, &anchor(), &[]);
    open_at(&s, "boss", &all);
    open_for_owner(&s, &[]);
    let v = first(&s);
    assert_eq!(identities(&v), ["sid-worker/000000000001"], "{v}");
    assert_eq!(v["found"], json!(1), "{v}");
}

/// A run known only from the keys a carry leaves on both runs isn't in the
/// tree of the session, so its tree is read too.
#[test]
fn an_earlier_runs_question_for_the_person_is_asked() {
    let s = Standin::new();
    let q = raised(&s, "worker", 1, &good());
    driving(&s, "boss2");
    open_at(&s, &anchor(), &[]);
    open_at(&s, "boss2", &[]);
    open_at(&s, "boss", &[listed(&q, "worker", "below")]);
    open_for_owner(&s, &[listed(&q, "worker", "below")]);
    s.write("context/boss2/coord/predecessor", "boss");
    let v = first(&s);
    assert!(v["prompt"].is_null(), "not carried, so not its own: {v}");
    assert_eq!(v["elsewhere"], json!(1), "{v}");
    s.write("context/boss/coord/carried-by", "boss2");
    let v = first(&s);
    assert_eq!(identities(&v), [q], "{v}");
    assert_eq!(v["elsewhere"], json!(0), "{v}");
}

/// The earlier run's tree is all that was read: its question is no longer
/// among those not found here, so it has to be asked.
#[test]
fn an_earlier_runs_question_is_asked_when_the_other_trees_fail() {
    let s = Standin::new();
    let q = raised(&s, "worker", 1, &good());
    driving(&s, "boss2");
    open_at(&s, "boss", &[listed(&q, "worker", "below")]);
    open_for_owner(&s, &[listed(&q, "worker", "below")]);
    s.write("context/boss2/coord/predecessor", "boss");
    s.write("context/boss/coord/carried-by", "boss2");
    s.write(
        "fail",
        format!(
            "decisions open --at {}|session_lookup_failed|no\ndecisions open --at boss2|session_lookup_failed|no\n",
            anchor()
        ),
    );
    let v = first(&s);
    assert_eq!(identities(&v), [q], "{v}");
    assert_eq!(v["unread"].as_array().unwrap().len(), 2, "{v}");
}

/// `q` as the tree's list has it when that list was read before a session
/// passed the question up to the person.
fn still_with_boss(q: &str) -> Value {
    let mut l = listed(q, "worker", "below");
    l["addressee"] = json!({"kind": "session", "name": "boss"});
    l["addressees"] = json!([l["addressee"]]);
    l
}

const WITH_THE_PERSON: &str = r#","addressee":{"kind":"person","handle":"owner"}"#;
const WITH_BOSS: &str = r#","addressee":{"kind":"session","name":"boss"}"#;
const CLOSED: &str = r#","open":false"#;

/// The tree's list was read before a pass-up and the store's after it, so the
/// two name different addressees. The store's entry counts, and the question's
/// history, read last, says whether that still holds.
#[test]
fn a_question_passed_up_between_the_two_reads_is_in_the_first_prompt() {
    let s = Standin::new();
    let stored = stored_of(&good());
    let serve = |id: usize, h: &str| s.serve("worker", &format!("{id:012}"), &stored, h);
    let passed_up = serve(1, WITH_THE_PERSON);
    let up_and_closed = serve(2, CLOSED);
    let up_and_sent_back = serve(3, WITH_BOSS);
    // These two were the person's when the tree was read, and no longer when
    // the store was.
    let closed_since = serve(4, CLOSED);
    let sent_back_since = serve(5, WITH_BOSS);

    driving(&s, "boss");
    let tree = [
        still_with_boss(&passed_up),
        still_with_boss(&up_and_closed),
        still_with_boss(&up_and_sent_back),
        listed(&closed_since, "worker", "below"),
        listed(&sent_back_since, "worker", "below"),
    ];
    open_at(&s, &anchor(), &tree);
    open_at(&s, "boss", &tree);
    let store = [&passed_up, &up_and_closed, &up_and_sent_back];
    open_for_owner(&s, &store.map(|q| listed(q, "worker", "below")));

    let v = first(&s);
    assert_eq!(
        identities(&v),
        [passed_up],
        "a question passed up between the two reads is shown in the first prompt, alone: {v}"
    );
    assert_eq!(
        (&v["found"], &v["elsewhere"]),
        (&json!(1), &json!(0)),
        "{v}"
    );
    assert_eq!(said(&v), [REST], "{v}");
}

/// The same for a question that only an earlier run's tree holds.
#[test]
fn a_question_of_an_earlier_run_passed_up_between_the_reads_is_asked() {
    let s = Standin::new();
    let q = raised(&s, "worker", 1, &good());
    let theirs = raised(&s, "worker", 2, &good());
    driving(&s, "boss2");
    open_at(&s, &anchor(), &[]);
    open_at(&s, "boss2", &[]);
    open_at(&s, "boss", &[still_with_boss(&q), still_with_boss(&theirs)]);
    open_for_owner(&s, &[listed(&q, "worker", "below")]);
    s.write("context/boss2/coord/predecessor", "boss");
    s.write("context/boss/coord/carried-by", "boss2");
    let v = first(&s);
    assert_eq!(identities(&v), [q], "{v}");
    assert_eq!(
        (&v["found"], &v["elsewhere"]),
        (&json!(1), &json!(0)),
        "{v}"
    );
}

/// The store's list and one of the session's two trees were read before the
/// pass-up, and the other tree after it. The entry that names the person
/// counts, whichever tree comes first, and the history still has the last word.
#[test]
fn a_question_only_one_of_the_two_trees_has_under_the_person_is_asked() {
    for person_in in ["the anchor's tree", "the run's tree"] {
        let s = Standin::new();
        let stored = stored_of(&good());
        let serve = |id: usize, h: &str| s.serve("worker", &format!("{id:012}"), &stored, h);
        let passed_up = serve(1, WITH_THE_PERSON);
        let up_and_closed = serve(2, CLOSED);
        let up_and_sent_back = serve(3, WITH_BOSS);
        let all = [&passed_up, &up_and_closed, &up_and_sent_back];
        let before = all.map(|q| still_with_boss(q));
        let after = all.map(|q| listed(q, "worker", "below"));
        driving(&s, "boss");
        let (anchors, runs) = if person_in == "the anchor's tree" {
            (&after, &before)
        } else {
            (&before, &after)
        };
        open_at(&s, &anchor(), anchors);
        open_at(&s, "boss", runs);
        open_for_owner(&s, &[]);
        let v = first(&s);
        assert_eq!(identities(&v), [passed_up], "only {person_in} has it: {v}");
        assert_eq!(
            (&v["found"], &v["elsewhere"]),
            (&json!(1), &json!(0)),
            "{v}"
        );
    }
}

/// The same where the later list is an earlier run's tree.
#[test]
fn a_question_only_an_earlier_runs_tree_has_under_the_person_is_asked() {
    let s = Standin::new();
    let q = raised(&s, "worker", 1, &good());
    driving(&s, "boss2");
    open_at(&s, &anchor(), &[]);
    open_at(&s, "boss2", &[still_with_boss(&q)]);
    open_at(&s, "boss", &[listed(&q, "worker", "below")]);
    open_for_owner(&s, &[]);
    s.write("context/boss2/coord/predecessor", "boss");
    s.write("context/boss/coord/carried-by", "boss2");
    let v = first(&s);
    assert_eq!(identities(&v), [q], "{v}");
    assert_eq!(v["found"], json!(1), "{v}");
}

/// koto's history names the session a question was carried to. The question
/// stays the person's, whether the lists were read before the carry or after.
#[test]
fn a_carried_question_whose_history_names_the_session_is_still_asked() {
    let owner = json!({"kind": "person", "handle": "owner"});
    let boss = json!({"kind": "session", "name": "boss"});
    let s = Standin::new();
    let history = format!("{}{WITH_BOSS}", carried_history(owner.clone()));
    let q = s.serve("worker", "000000000001", &stored_of(&good()), &history);
    let before = listed(&q, "worker", "below");
    let mut after = before.clone();
    after["addressee"] = boss.clone();
    after["addressees"] = json!([owner, boss]);
    driving(&s, "boss");
    for l in [before, after] {
        open_at(&s, &anchor(), &[l.clone()]);
        open_at(&s, "boss", &[l]);
        open_for_owner(&s, &[]);
        let v = first(&s);
        assert_eq!(identities(&v), [q.as_str()], "{v}");
        assert_eq!(v["found"], json!(1), "{v}");
    }
}

/// A question passed up between the reads costs its own two calls, and a pass
/// in which nothing was passed up costs what it did.
#[test]
fn a_passed_up_question_costs_its_own_two_calls_and_no_other_pass_more() {
    let calls = |passed_up: bool| {
        let s = Standin::new();
        let own = raised(&s, "worker", 1, &good());
        let other = raised(&s, "worker", 2, &good());
        driving(&s, "boss");
        let tree = [listed(&own, "worker", "below"), still_with_boss(&other)];
        open_at(&s, &anchor(), &tree);
        open_at(&s, "boss", &tree);
        let mut store = vec![listed(&own, "worker", "below")];
        if passed_up {
            store.push(listed(&other, "worker", "below"));
        }
        open_for_owner(&s, &store);
        let v = first(&s);
        assert_eq!(v["found"], json!(store.len()), "{v}");
        s.log().len()
    };
    let (without, with) = (calls(false), calls(true));
    println!("koto calls: {without} with nothing passed up, {with} with one question passed up");
    // Six for the lists and where the session stands, two for `own`.
    assert_eq!((without, with), (8, 10));
}

/// A step stored without options can't be a prompt. It is counted and said.
#[test]
fn a_step_without_options_is_counted_and_said() {
    let s = Standin::new();
    let stored = stored_of(&step("Will you add the token?", &["a"]));
    let mut v: Value = serde_json::from_slice(&stored).unwrap();
    v.as_object_mut().unwrap().remove("options");
    let q = s.serve(
        "worker",
        "000000000001",
        &serde_json::to_vec(&v).unwrap(),
        "",
    );
    waiting_in_the_tree(&s, &[&q]);
    let v = first(&s);
    assert!(v["prompt"].is_null(), "{v}");
    assert_eq!(v["found"], json!(1), "{v}");
    assert_eq!(
        said(&v)[0],
        "One question in this session waits on you, and the full list shows it.",
        "{v}"
    );
}

#[test]
fn a_question_held_behind_an_open_one_is_left_to_the_listing() {
    let s = Standin::new();
    let before = raised(&s, "worker", 1, &good());
    let stored = stored_with(
        &stored_of(&asking("Which queue?", &["a"])),
        &[("depends_on", &format!("\"{before}\""))],
    );
    let held = s.serve("worker", "000000000002", &stored, "");
    waiting_in_the_tree(&s, &[&before, &held]);
    let v = first(&s);
    assert_eq!(identities(&v), [before], "{v}");
    assert_eq!(v["left_to_listing"], json!(1), "{v}");
}

/// Every file under the stand-in's folder but the ones it logs its calls to.
fn files(s: &Standin) -> Vec<(std::path::PathBuf, Vec<u8>)> {
    let mut out = Vec::new();
    let mut dirs = vec![s.root.clone()];
    while let Some(d) = dirs.pop() {
        for e in std::fs::read_dir(d).unwrap() {
            let p = e.unwrap().path();
            let name = p.file_name().unwrap().to_string_lossy().to_string();
            if p.is_dir() {
                dirs.push(p);
            } else if !name.contains("log") && name != "counts" {
                out.push((p.clone(), std::fs::read(&p).unwrap()));
            }
        }
    }
    out.sort();
    out
}

#[test]
fn it_writes_nothing() {
    let s = Standin::new();
    let q = raised(&s, "worker", 1, &good());
    let n = raised(&s, "worker", 2, &step("Will you add the token?", &["a"]));
    waiting_in_the_tree(&s, &[&q, &n]);
    s.write("context/boss/coord/predecessor", "older");
    let before = files(&s);
    first_with(&s, &["--elsewhere"]);
    assert_eq!(s.writes(), Vec::<String>::new());
    assert!(before == files(&s), "a file changed");
}
