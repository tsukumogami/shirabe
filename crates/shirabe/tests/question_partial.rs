//! `shirabe question pending` when a koto read other than the owner's does
//! not come back: the owner's questions are still listed, each part not read
//! is null with its own error, and `listing` says the listing is partial.
//! Driven against the koto stand-in, whose `sleep` file stalls a command.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const HID: &str = "harness-partial";

/// One question open for the owner, raised in `worker`, and an anchor for
/// the harness session in koto's session list.
fn owner_question(s: &Standin) -> String {
    let identity = s.serve("worker", "000000000001", &stored_of(&good()), "");
    s.write(
        "open-person.json",
        json!({"v": 1, "questions": [{
            "identity": identity, "session": "worker", "id": "000000000001",
            "question": "q", "text": "t", "need": "decision", "time": "2026-11-27T09:00:00Z",
            "recipient": {"kind": "person", "handle": "owner", "typed": true},
            "addressee": {"kind": "person", "handle": "owner", "typed": true},
            "addressees": []
        }]})
        .to_string(),
    );
    s.write(
        "session-list.json",
        json!([{"id": format!("anchor-{HID}"), "kind": "anchor", "session_id": "sid-a", "execution_dir": "/x"}])
            .to_string(),
    );
    identity
}

#[test]
fn pending_lists_the_owner_questions_when_the_hierarchy_read_stalls() {
    let s = Standin::new();
    let identity = owner_question(&s);
    s.write("sleep", "session hierarchy\n");
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["listing"], json!("partial"), "{p}");
    let qs = p["questions"].as_array().unwrap();
    assert_eq!(qs.len(), 1, "{p}");
    assert_eq!(qs[0]["identity"], json!(identity));
    assert_eq!(qs[0]["relation"], Value::Null, "{p}");
    assert_eq!(qs[0]["below"], Value::Null, "{p}");
    assert_eq!(p["in"], Value::Null, "{p}");
    assert_eq!(p["in_error"]["code"], json!("koto_timeout"), "{p}");
    for part in ["provisional", "answered", "unseen"] {
        assert_eq!(p[part], Value::Null, "{part}: {p}");
        assert!(p[format!("{part}_error")].is_object(), "{part}: {p}");
    }
    assert!(p["below_error"].is_object(), "{p}");
    let unread: Vec<_> = p["unread"].as_array().unwrap().iter().cloned().collect();
    assert!(unread.contains(&json!("in")), "{p}");
    assert!(s.writes().is_empty());
}
