//! The coordinate skill's shell suites read a listing written by hand,
//! `testdata/handover-unseen/partly.json`, in place of `shirabe question
//! pending`. This holds that file to what the program prints when some answers
//! couldn't be read: an answer's place is one text in `unseen` and `unplaced`,
//! and an object in `answered`, and a hand-written listing that had them
//! otherwise would let the scripts pass against a form nobody prints.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

/// The run the file's listing is for.
const HERE: &str = "coordinate-roadmap-plugin-system-20260926T070000Z";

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

/// A listing in which one answer was read, one wasn't, and the history of a
/// question the session raised itself wasn't either.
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
    s.write(
        &format!("list/{HERE}"),
        json!({"v": 1, "decisions": [
            {"id": "000000000099", "decision": {"session": {"id": format!("sid-{HERE}"), "name": HERE}}},
        ]})
        .to_string(),
    );
    s.write(
        "sleep",
        format!("decisions history sid-w2/\ndecisions history sid-{HERE}/\n"),
    );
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
        "unplaced",
    ] {
        assert_eq!(form(&file[field]), form(&printed[field]), "{field}");
    }
    // The errors are the program's word for word, with the file's own two
    // questions in them.
    let printed: Value = serde_json::from_str(
        &printed
            .to_string()
            .replace("sid-w2/000000000002", "8c41d0aa-w/3")
            .replace(&format!("sid-{HERE}/000000000099"), "dfff1914-r/9"),
    )
    .unwrap();
    assert_eq!(file["in"], json!(HERE));
    for error in ["answered_error", "unseen_error"] {
        assert_eq!(file[error], printed[error], "{error}");
    }
    for n in [0, 1] {
        for field in ["identity", "code", "message", "missing_from"] {
            assert_eq!(
                file["unplaced"][n][field], printed["unplaced"][n][field],
                "unplaced {n} {field}"
            );
        }
    }
    for key in file.as_object().unwrap().keys() {
        assert!(printed.get(key).is_some(), "the program prints no `{key}`");
    }
}
