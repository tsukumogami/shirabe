//! `shirabe question pending` and `render --person owner` once a lane is
//! handed over (shirabe#2828): a lane manager `mgr1`, sitting under the lane
//! anchor `lane1` with a worker under it, is superseded by `mgr2`, opened
//! under a new anchor. koto's combined read at `mgr2` covers what `mgr1`
//! held and names the session standing for each raiser and recipient now
//! (`raised_by_now`, `waiting_on_now`); the listing places each question by
//! those, and by `raised_by` and `waiting_on` on a koto that doesn't give
//! them. Driven against the koto stand-in.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

fn run(s: &Standin, args: &[&str]) -> Value {
    let out = s.cmd(args).assert().code(0).get_output().clone();
    json(&out.stdout)
}

fn element<'a>(p: &'a Value, identity: &str) -> &'a Value {
    ["questions", "needs", "held"]
        .iter()
        .flat_map(|l| p[*l].as_array().unwrap())
        .find(|q| q["identity"] == json!(identity))
        .unwrap_or_else(|| panic!("{identity} not listed: {p}"))
}

fn group<'a>(p: &'a Value, name: &str) -> &'a Value {
    p["groups"]
        .as_array()
        .unwrap()
        .iter()
        .find(|g| g["name"] == json!(name))
        .unwrap()
}

struct Lane {
    s: Standin,
    /// `mgr1`'s own question to the owner.
    manager_owner: String,
    /// `mgr1`'s question to its own dispatcher, `top`.
    manager_up: String,
    /// The worker's question to its manager, addressed to the lane anchor.
    worker_up: String,
}

/// The lane after the hand-over, served at every position. With `now`,
/// the items carry koto's `raised_by_now` and `waiting_on_now`, as a koto
/// with the successor read gives them; without, as an older koto does.
fn lane(now: bool) -> Lane {
    let s = Standin::new();
    s.fleet_koto();
    let manager_owner = s.serve("mgr1", "000000000001", &stored_of(&good()), "");
    let manager_up = s.serve("mgr1", "000000000002", &stored_of(&good()), "");
    let worker_up = s.serve("worker", "000000000003", &stored_of(&good()), "");
    let mut a = item(&manager_owner, "mgr1", "this-host", "person:owner");
    let mut b = item(&manager_up, "mgr1", "this-host", "session:top");
    let mut c = item(&worker_up, "worker", "this-host", "anchor:lane1");
    if now {
        a["raised_by_now"] = json!("mgr2");
        a["waiting_on_now"] = json!("person:owner");
        b["raised_by_now"] = json!("mgr2");
        b["waiting_on_now"] = json!("session:top");
        c["raised_by_now"] = json!("worker");
        c["waiting_on_now"] = json!("session:mgr2");
    }
    s.fleet(None, &[a, b, c], &[]);
    Lane {
        s,
        manager_owner,
        manager_up,
        worker_up,
    }
}

#[test]
fn at_the_successor_the_lanes_questions_are_placed_beside_it() {
    let l = lane(true);
    let p = run(&l.s, &["pending", "--in", "mgr2"]);
    // The question mgr1 raised is at the run that took the lane over.
    let q = element(&p, &l.manager_owner);
    assert_eq!(q["relation"], json!("at"), "{q}");
    assert_eq!(q["below"], json!(false), "{q}");
    assert_eq!(q["raised_by_now"], json!("mgr2"), "{q}");
    // What koto recorded stays as it was, for anything written back.
    assert_eq!(q["raised_by"], json!("mgr1"), "{q}");
    assert_eq!(q["session"], json!("mgr1"), "{q}");
    // The worker's question to the lane anchor waits on the successor now:
    // passed up to it, not below it.
    let w = element(&p, &l.worker_up);
    assert_eq!(w["waiting_on"], json!("anchor:lane1"), "{w}");
    assert_eq!(w["waiting_on_now"], json!("session:mgr2"), "{w}");
    assert_eq!(w["relation"], json!("below"), "{w}");
    assert_eq!(group(&p, "passed_up")["items"], json!([l.worker_up]), "{p}");
    assert_eq!(group(&p, "below")["items"], json!([l.manager_up]), "{p}");
    assert_eq!(group(&p, "owner")["items"], json!([l.manager_owner]), "{p}");
}

#[test]
fn at_an_ancestor_the_lane_managers_question_names_the_successor() {
    let l = lane(true);
    let p = run(&l.s, &["pending", "--in", "top"]);
    let q = element(&p, &l.manager_owner);
    assert_eq!(q["relation"], json!("below"), "{q}");
    assert_eq!(q["raised_by_now"], json!("mgr2"), "{q}");
    // mgr1's question to top is passed up to top; the worker's question to
    // its manager waits on mgr2, below top.
    assert_eq!(
        group(&p, "passed_up")["items"],
        json!([l.manager_up]),
        "{p}"
    );
    let w = element(&p, &l.worker_up);
    assert_eq!(w["waiting_on_now"], json!("session:mgr2"), "{w}");
    assert!(group(&p, "below")["items"]
        .as_array()
        .unwrap()
        .contains(&json!(l.worker_up)));
}

#[test]
fn render_presents_what_the_predecessor_sent_up_from_the_successor() {
    let l = lane(true);
    let r = run(&l.s, &["render", "--person", "owner", "--in", "mgr2"]);
    let presented: Vec<&str> = r["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|p| p["identities"].as_array().unwrap())
        .map(|v| v.as_str().unwrap())
        .collect();
    // mgr1's question to top went up from the lane, and mgr2 stands for
    // mgr1 now. The worker's question waits on mgr2 itself: mgr2 settles or
    // passes it up, so it isn't put to the owner from here.
    assert!(presented.contains(&l.manager_up.as_str()), "{r}");
    assert!(presented.contains(&l.manager_owner.as_str()), "{r}");
    assert!(!presented.contains(&l.worker_up.as_str()), "{r}");
    let listed = r["listed"]
        .as_array()
        .unwrap()
        .iter()
        .find(|e| e["identity"] == json!(l.manager_up))
        .unwrap();
    assert_eq!(listed["raised_by_now"], json!("mgr2"), "{listed}");
    for f in ["raised_by_now", "waiting_on_now"] {
        assert!(
            listed["untrusted"].as_array().unwrap().contains(&json!(f)),
            "{f}: {listed}"
        );
    }
}

#[test]
fn the_new_fields_are_named_untrusted_and_made_safe_to_print() {
    let s = Standin::new();
    s.fleet_koto();
    let q = s.serve("mgr1", "000000000001", &stored_of(&good()), "");
    let mut i = item(&q, "mgr1", "this-host", "anchor:lane1");
    i["raised_by_now"] = json!("mgr\u{1b}[2J2");
    i["waiting_on_now"] = json!("session:<b>mgr2</b>");
    s.fleet(None, &[i], &[]);
    let p = run(&s, &["pending", "--in", "top"]);
    let text = serde_json::to_string(&p).unwrap();
    assert!(!text.contains('\u{1b}'), "{text}");
    let e = element(&p, &q);
    assert!(
        e["waiting_on_now"].as_str().unwrap().contains("\\<b\\>"),
        "{e}"
    );
    for f in ["raised_by_now", "waiting_on_now"] {
        assert!(
            e["untrusted"].as_array().unwrap().contains(&json!(f)),
            "{f}: {e}"
        );
    }
}

#[test]
fn a_koto_without_the_successor_fields_places_by_raiser_and_recipient() {
    let l = lane(false);
    let p = run(&l.s, &["pending", "--in", "mgr2"]);
    let q = element(&p, &l.manager_owner);
    assert_eq!(q["relation"], json!("below"), "{q}");
    assert_eq!(q["raised_by_now"], json!("mgr1"), "{q}");
    let w = element(&p, &l.worker_up);
    assert_eq!(w["waiting_on_now"], json!("anchor:lane1"), "{w}");
    assert_eq!(group(&p, "passed_up")["empty"], json!(true), "{p}");
    let r = run(&l.s, &["render", "--person", "owner", "--in", "mgr2"]);
    let presented: Vec<&str> = r["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|p| p["identities"].as_array().unwrap())
        .map(|v| v.as_str().unwrap())
        .collect();
    assert!(!presented.contains(&l.manager_up.as_str()), "{r}");
}
