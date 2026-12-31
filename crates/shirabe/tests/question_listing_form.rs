//! The coordinate skill's shell suites read a listing written by hand,
//! `testdata/handover-unseen/partly.json`, in place of `shirabe question
//! pending`. This holds that file to the form the program prints when some
//! answers couldn't be placed: an answer's place is one text in `unseen` and
//! `unplaced`, and an object in `answered`, and a hand-written listing that had
//! them otherwise would let the scripts pass against a form nobody prints.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const HERE: &str = "manager";

/// The value with every text, number and truth value replaced by its kind.
fn form(v: &Value) -> Value {
    match v {
        Value::Object(m) => m.iter().map(|(k, v)| (k.clone(), form(v))).collect(),
        Value::Array(a) => a.iter().map(form).collect(),
        Value::String(_) => json!("text"),
        Value::Number(_) => json!("number"),
        Value::Bool(_) => json!("bool"),
        Value::Null => Value::Null,
    }
}

/// A listing in which one answer was read and one wasn't.
fn printed() -> Value {
    let s = Standin::new();
    s.fleet_koto();
    s.fleet(None, &[], &[]);
    let mut rows = vec![];
    for (n, raiser) in ["w1", "w2"].iter().enumerate() {
        let id = format!("{:012}", n + 1);
        let identity = format!("sid-{raiser}/{id}");
        s.write(
            &format!("origin/{raiser}"),
            json!({
                "session": raiser,
                "via": "init",
                "origin": {"state": "dispatched", "dispatcher": HERE, "dispatcher_kind": "session"},
            })
            .to_string(),
        );
        s.write(
            &format!("history/sid-{raiser}_{id}"),
            json!({
                "v": 1,
                "identity": identity,
                "raiser": {"name": raiser, "id": format!("sid-{raiser}")},
                "question": {"id": id, "text": "Which one?"},
                "open": false,
                "entries": [],
            })
            .to_string(),
        );
        rows.push(json!({
            "below": false,
            "cited": false,
            "id": format!("{:012}", n + 501),
            "identity": identity,
            "label": "pick",
            "reading": "verified",
            "session": "anchor-h",
            "text": "The first.",
            "time": "2026-01-02T03:04:05Z",
        }));
    }
    s.write(
        "precedent.json",
        json!({"v": 1, "person": "owner", "chain": HERE, "answers": rows}).to_string(),
    );
    s.write("sleep", "decisions history sid-w2/\n");
    let out = s
        .cmd(&["pending", "--in", HERE])
        .env("SHIRABE_KOTO_CALL_TIMEOUT", "4")
        .assert()
        .success()
        .get_output()
        .clone();
    json(&out.stdout)
}

#[test]
fn the_shell_suites_partial_listing_has_the_programs_form() {
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../skills/coordinate/scripts/testdata/handover-unseen/partly.json");
    let file: Value = serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap();
    let printed = printed();
    for field in [
        "listing",
        "answered",
        "answered_error",
        "unseen",
        "unseen_error",
        "partly_read",
    ] {
        assert_eq!(form(&file[field]), form(&printed[field]), "{field}");
    }
    // The file's second missing answer is one whose place wasn't read either.
    assert_eq!(
        form(&file["unplaced"][0]),
        form(&printed["unplaced"][0]),
        "unplaced"
    );
    for key in file.as_object().unwrap().keys() {
        assert!(printed.get(key).is_some(), "the program prints no `{key}`");
    }
}
