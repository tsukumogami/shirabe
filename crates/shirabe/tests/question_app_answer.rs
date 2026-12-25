//! An answer the owner gave through an app, in the exact form the koto release
//! with koto#1286 prints it: `reading` and `settled_by` name the app's way in,
//! the chosen option's label is the `text` (and `option`), and there is no
//! `meaning`. The commands take it as the owner's where koto counts it, and
//! show its label from `text`, never from `koto decisions raised`, which
//! prints neither. The answer that closes a question a pick arrives late for is
//! in question_late_pick.rs. Against the real koto, scripts/question-commands_test.sh.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const IDENTITY: &str = "sid-w3/000000000002";

/// The answer as `koto decisions precedent` lists it.
fn listed() -> Value {
    json!({"v": 1, "person": "owner", "chain": "manager", "answers": [{
        "below": true, "cited": false, "id": "000000000004", "identity": IDENTITY,
        "label": "cache", "reading": "program", "settled_by": "person-program",
        "program": "desk-app", "session": "w1", "text": "SQLite", "option": "SQLite",
        "time": "2026-12-10T11:00:00.000Z",
    }]})
}

/// The answer as `koto decisions show` prints it, the shared fixture.
fn shown(counted: Option<bool>) -> Value {
    let mut v: Value =
        serde_json::from_str(include_str!("../../../scripts/fixtures/app-answer/show.json"))
            .unwrap();
    v["session"] = json!("w1");
    match counted {
        Some(c) => v["counted"] = json!(c),
        None => {
            v.as_object_mut().unwrap().remove("counted");
        }
    }
    v
}

fn never_asks_raised(s: &Standin) {
    assert!(
        !s.log().iter().any(|l| l.starts_with("decisions raised")),
        "{:?}",
        s.log()
    );
}

#[test]
fn an_app_answer_with_no_meaning_is_the_owners_where_koto_counts_it() {
    // precedent lists what koto counts.
    let s = Standin::new();
    s.write("precedent.json", listed().to_string());
    let out = s
        .cmd(&["precedent", "--in", "manager"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["answers"][0]["reading"], json!("program"), "{p}");
    assert_eq!(p["answers"][0]["basis"], json!("w1:000000000004"), "{p}");
    // seen reads the answer itself, which koto shows counted or not.
    for (counted, code) in [(Some(true), 0), (Some(false), 1), (None, 1)] {
        let s = Standin::new();
        s.write("show/w1_000000000004", shown(counted).to_string());
        s.write("precedent.json", listed().to_string());
        s.cmd(&["seen", "w1:000000000004", "--in", "manager"])
            .assert()
            .code(code);
        assert_eq!(s.writes().is_empty(), code != 0, "{:?}", s.writes());
    }
}

#[test]
fn an_app_answers_label_is_read_from_its_text() {
    let s = Standin::new();
    s.fleet_koto();
    s.fleet(None, &[], &[]);
    s.write("precedent.json", listed().to_string());
    let run = |args: &[&str]| json(&s.cmd(args).assert().success().get_output().stdout);
    let p = run(&["precedent", "--in", "manager"]);
    assert_eq!(p["answers"][0]["text"], json!("SQLite"), "{p}");
    let p = run(&["pending", "--in", "manager"]);
    assert_eq!(p["unseen"][0]["text"], json!("SQLite"), "{p}");
    never_asks_raised(&s);

    // A provisional decision the owner reviewed through an app.
    for (label, overturned) in [("Confirm", false), ("Overturn", true)] {
        let s = Standin::new();
        s.write(
            "attempts/manager",
            json!({"v": 1, "at": "manager", "unreadable": [], "attempts": [{
                "id": "000000000001", "session": "worker", "identity": "sid-worker/000000000001",
                "result": "provisional", "what": "table name", "time": "2026-12-10T08:00:00Z",
                "relation": "below", "question": null, "questions": [], "status": "in-effect",
                "review": {"state": "reviewed", "question": "sid-manager/000000000007", "answer": {
                    "text": label, "option": label, "reading": "program", "counted": true,
                    "settled_by": "person-program", "program": "desk-app",
                    "decider": {"kind": "person", "handle": "owner"},
                }},
            }]})
            .to_string(),
        );
        s.write(
            "show/worker_000000000001",
            json!({"v": 1, "id": "000000000001", "session": "worker", "decision": {
                "id": "000000000001", "kind": "judgment", "outcome": "settled", "reason": "it fits",
                "subject": {"what": "table name", "result": "provisional"},
            }})
            .to_string(),
        );
        let out = s
            .cmd(&["provisional", "--in", "manager"])
            .assert()
            .success()
            .get_output()
            .clone();
        let d = json(&out.stdout)["decisions"][0].clone();
        assert_eq!(d["review"]["answer"]["text"], json!(label), "{d}");
        assert_eq!(d["overturned"], json!(overturned), "{d}");
        never_asks_raised(&s);
    }
}
