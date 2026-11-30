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

fn pending(s: &Standin) -> Value {
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    json(&out.stdout)
}

#[test]
fn pending_lists_the_rest_when_the_answers_read_stalls() {
    let s = Standin::new();
    owner_question(&s);
    s.write("sleep", "decisions list\n");
    let p = pending(&s);
    let anchor = format!("anchor-{HID}");
    assert_eq!(p["in"], json!(anchor), "{p}");
    assert_eq!(p["listing"], json!("partial"), "{p}");
    assert_eq!(p["unread"], json!(["answered"]), "{p}");
    assert_eq!(p["answered"], Value::Null, "{p}");
    assert_eq!(p["answered_error"]["code"], json!("koto_timeout"), "{p}");
    let msg = p["answered_error"]["message"].as_str().unwrap();
    assert!(msg.contains("koto decisions list"), "{msg}");
    // The reads that came back are listed as they are.
    assert_eq!(p["unseen"], json!([]), "{p}");
    assert_eq!(p["provisional"], json!([]), "{p}");
    for part in ["in", "below", "provisional", "unseen"] {
        assert_eq!(p[format!("{part}_error")], Value::Null, "{part}: {p}");
    }
    let q = &p["questions"][0];
    assert_eq!(q["below"], json!(false), "{p}");
    assert_eq!(q["passed_up"], json!(false), "{p}");
}

#[test]
fn pending_says_complete_when_every_read_comes_back() {
    let s = Standin::new();
    owner_question(&s);
    let p = pending(&s);
    assert_eq!(p["listing"], json!("complete"), "{p}");
    assert_eq!(p["unread"], json!([]), "{p}");
    for part in ["in", "below", "provisional", "answered", "unseen"] {
        assert_eq!(p[format!("{part}_error")], Value::Null, "{part}: {p}");
    }
    for part in ["provisional", "answered", "unseen"] {
        assert_eq!(p[part], json!([]), "{part}: {p}");
    }
    assert_eq!(p["questions"].as_array().unwrap().len(), 1, "{p}");
}

#[test]
fn pending_with_no_position_is_complete() {
    // No harness session: no position at all, which is not a failure.
    let s = Standin::new();
    owner_question(&s);
    let out = s.cmd(&["pending"]).assert().success().get_output().clone();
    let p = json(&out.stdout);
    assert_eq!(p["in"], Value::Null, "{p}");
    assert_eq!(p["in_error"], Value::Null, "{p}");
    assert_eq!(p["listing"], json!("complete"), "{p}");
    assert_eq!(p["questions"][0]["below"], json!(false), "{p}");
}

#[test]
fn pending_fails_when_the_owner_read_stalls() {
    let s = Standin::new();
    owner_question(&s);
    s.write("sleep", "decisions open --person\n");
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .code(6)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("koto_timeout"), "{j}");
    assert!(j.get("listing").is_none(), "{j}");
}

#[test]
fn pending_stops_the_reads_past_the_owner_read_at_one_deadline() {
    // The position takes most of the listing's 20 seconds, each read under
    // its own 10-second bound; every read after it stalls for 60. Each one
    // is stopped at the time left, or not started, so the listing comes back
    // well before any one stall would end.
    let s = Standin::new();
    owner_question(&s);
    s.write("slow", "session list|8\nsession hierarchy|8\n");
    s.write(
        "sleep",
        "decisions open --at\ndecisions attempts\ndecisions precedent\ndecisions list\n",
    );
    let t = std::time::Instant::now();
    let p = pending(&s);
    let took = t.elapsed();
    assert!(
        took < std::time::Duration::from_secs(40),
        "pending took {took:?}"
    );
    assert_eq!(p["in"], json!(format!("anchor-{HID}")), "{p}");
    assert_eq!(p["listing"], json!("partial"), "{p}");
    assert_eq!(
        p["unread"],
        json!(["below", "provisional", "answered", "unseen"]),
        "{p}"
    );
    for part in ["below", "provisional", "answered", "unseen"] {
        let e = &p[format!("{part}_error")];
        assert_eq!(e["code"], json!("koto_timeout"), "{part}: {p}");
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("deadline"), "{part}: {msg}");
    }
    assert_eq!(p["questions"].as_array().unwrap().len(), 1, "{p}");
    assert_eq!(p["questions"][0]["below"], Value::Null, "{p}");
}

#[test]
fn render_presents_the_owner_questions_when_the_read_below_stalls() {
    let s = Standin::new();
    let identity = owner_question(&s);
    s.write("sleep", "decisions open --at\n");
    let out = s
        .cmd(&["render", "--person", "owner", "--in", "worker"])
        .assert()
        .success()
        .get_output()
        .clone();
    let r = json(&out.stdout);
    assert_eq!(r["listing"], json!("partial"), "{r}");
    assert_eq!(r["unread"], json!(["below"]), "{r}");
    assert_eq!(r["in_error"], Value::Null, "{r}");
    assert_eq!(r["below_error"]["code"], json!("koto_timeout"), "{r}");
    assert_eq!(r["prompts"][0]["identities"], json!([identity]), "{r}");
    assert!(r.get("provisional_error").is_none(), "{r}");
}
