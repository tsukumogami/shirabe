//! `shirabe question first`: the first prompt for the person, from this
//! machine's store alone. `shirabe question pending` stays the full listing.

mod question_support;

use question_support::*;
use serde_json::{json, Value};
use std::time::{Duration, Instant};

const ID: &str = "11111111-2222-4333-8444-555555555555";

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
