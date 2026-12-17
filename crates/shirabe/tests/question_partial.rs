//! `shirabe question pending` and `render --person owner` when a koto read
//! does not come back: what was read is still listed, each part not read is
//! null with its own error, and `listing` says the listing is partial. A
//! combined read stopped at its cap leaves the tree unread; one koto refuses
//! still fails the command. Driven against the koto stand-in, whose `sleep`
//! file stalls a command and whose `slow` file delays one.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const HID: &str = "harness-partial";

/// One question open for the owner, raised in `worker`, served by the
/// combined read for every position, and an anchor for the harness session
/// in koto's session list.
fn owner_question(s: &Standin) -> String {
    let identity = s.serve("worker", "000000000001", &stored_of(&good()), "");
    s.fleet_koto();
    s.fleet(
        None,
        &[item(&identity, "worker", "this-host", "person:owner")],
        &[],
    );
    s.write(
        "session-list.json",
        json!([{"id": format!("anchor-{HID}"), "kind": "anchor", "session_id": "sid-a", "execution_dir": "/x"}])
            .to_string(),
    );
    identity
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
fn pending_fails_when_the_session_read_stalls_and_no_at_is_given() {
    // Without --at the position is the session: unresolved, there is no
    // tree to read.
    let s = Standin::new();
    owner_question(&s);
    s.write("sleep", "session hierarchy\n");
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .code(6)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("koto_timeout"), "{j}");
    assert!(!s.log().iter().any(|l| l.starts_with("decisions open")));
}

#[test]
fn pending_at_a_position_lists_the_tree_when_the_session_read_stalls() {
    let s = Standin::new();
    let identity = owner_question(&s);
    s.write("sleep", "session hierarchy\n");
    let out = s
        .cmd(&["pending", "--at", "manager"])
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
    assert_eq!(p["in"], Value::Null, "{p}");
    assert_eq!(p["at"], json!("manager"), "{p}");
    assert_eq!(p["in_error"]["code"], json!("koto_timeout"), "{p}");
    for part in ["provisional", "answered", "unseen"] {
        assert_eq!(p[part], Value::Null, "{part}: {p}");
        assert!(p[format!("{part}_error")].is_object(), "{part}: {p}");
    }
    let unread: Vec<_> = p["unread"].as_array().unwrap().to_vec();
    assert!(unread.contains(&json!("in")), "{p}");
    assert!(s.writes().is_empty());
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
    for part in ["in", "tree", "provisional", "unseen"] {
        assert_eq!(p[format!("{part}_error")], Value::Null, "{part}: {p}");
    }
    assert_eq!(p["questions"][0]["passed_up"], json!(false), "{p}");
}

#[test]
fn pending_says_complete_when_every_read_comes_back() {
    let s = Standin::new();
    owner_question(&s);
    let p = pending(&s);
    assert_eq!(p["listing"], json!("complete"), "{p}");
    assert_eq!(p["unread"], json!([]), "{p}");
    for part in ["in", "tree", "provisional", "answered", "unseen"] {
        assert_eq!(p[format!("{part}_error")], Value::Null, "{part}: {p}");
    }
    for part in ["provisional", "answered", "unseen"] {
        assert_eq!(p[part], json!([]), "{part}: {p}");
    }
    assert_eq!(p["questions"].as_array().unwrap().len(), 1, "{p}");
}

#[test]
fn pending_with_no_position_fails_naming_in() {
    // No harness session and no --in or --at: nothing scopes the listing.
    let s = Standin::new();
    owner_question(&s);
    let out = s.cmd(&["pending"]).assert().code(1).get_output().clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("in"), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("--in") && msg.contains("--at"), "{msg}");
    assert!(!s.log().iter().any(|l| l.starts_with("decisions open")));
}

/// The variable that sets the combined read's cap.
const CAP_VAR: &str = "SHIRABE_KOTO_READ_TIMEOUT";

/// The tree part's error when the combined read was stopped at a
/// `cap`-second cap: koto_timeout, the wall time against the cap, the plain
/// statement that answers wait on the read, and how to widen the cap.
fn assert_stopped_at_cap(e: &Value, cap: u64) {
    assert_eq!(e["code"], json!("koto_timeout"), "{e}");
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("koto decisions open"), "{msg}");
    // The whole command, since the message asks for it to be run by hand.
    assert!(
        msg.contains("--at=anchor-harness-partial --format=v1`"),
        "{msg}"
    );
    assert!(!msg.contains(" ...`"), "{msg}");
    assert!(msg.contains("seconds of wall time"), "{msg}");
    assert!(msg.contains(&format!("{cap}-second cap")), "{msg}");
    // shirabe can't see why koto was slow, so it names no cause.
    assert!(msg.contains("shirabe can't tell why"), "{msg}");
    assert!(!msg.contains("aimed index"), "{msg}");
    assert!(
        msg.contains("the owner's answers can't be taken, until this read succeeds"),
        "{msg}"
    );
    assert!(msg.contains(CAP_VAR), "{msg}");
}

#[test]
fn pending_lists_the_rest_when_the_combined_read_stalls() {
    let s = Standin::new();
    owner_question(&s);
    s.write("sleep", "decisions open\n");
    let t = std::time::Instant::now();
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .env(CAP_VAR, "2")
        .assert()
        .success()
        .get_output()
        .clone();
    // The cap set is the one kept: stopped at 2 seconds, not the default 25.
    assert!(
        t.elapsed() < std::time::Duration::from_secs(15),
        "{:?}",
        t.elapsed()
    );
    let p = json(&out.stdout);
    assert_eq!(p["listing"], json!("partial"), "{p}");
    assert_eq!(p["unread"], json!(["tree"]), "{p}");
    assert_stopped_at_cap(&p["tree_error"], 2);
    // What the combined read lists is unknown, never empty.
    for part in [
        "groups",
        "questions",
        "needs",
        "held",
        "settled_on_intent",
        "incomplete",
        "tree_unread",
    ] {
        assert_eq!(p[part], Value::Null, "{part}: {p}");
    }
    // The session's own reads are still listed.
    assert_eq!(p["in"], json!(format!("anchor-{HID}")), "{p}");
    for part in ["provisional", "answered", "unseen"] {
        assert_eq!(p[part], json!([]), "{part}: {p}");
        assert_eq!(p[format!("{part}_error")], Value::Null, "{part}: {p}");
    }
    assert!(s.writes().is_empty());
}

#[test]
fn render_person_owner_presents_nothing_and_says_why_when_the_combined_read_stalls() {
    let s = Standin::new();
    owner_question(&s);
    s.write("sleep", "decisions open\n");
    let out = s
        .cmd(&["render", "--person", "owner"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .env(CAP_VAR, "2")
        .assert()
        .success()
        .get_output()
        .clone();
    let r = json(&out.stdout);
    assert_eq!(r["prompts"], json!([]), "{r}");
    assert_eq!(r["listing"], json!("partial"), "{r}");
    assert_eq!(r["unread"], json!(["tree"]), "{r}");
    assert_stopped_at_cap(&r["tree_error"], 2);
    assert_eq!(r["tree_unread_words"], r["tree_error"]["message"], "{r}");
    for part in ["listed", "incomplete", "unread_questions", "tree_unread"] {
        assert_eq!(r[part], Value::Null, "{part}: {r}");
    }
    // Nothing past the combined read is asked of koto.
    assert!(
        !s.log()
            .iter()
            .any(|l| l.starts_with("decisions content read")),
        "{:?}",
        s.log()
    );
}

#[test]
fn a_cap_set_wider_lets_a_slow_combined_read_finish() {
    let s = Standin::new();
    let identity = owner_question(&s);
    s.write("slow", "decisions open|3\n");
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .env(CAP_VAR, "10")
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["listing"], json!("complete"), "{p}");
    assert_eq!(p["questions"][0]["identity"], json!(identity), "{p}");
}

#[test]
fn a_cap_that_is_not_whole_seconds_above_zero_is_refused_before_any_read() {
    for bad in ["0", "-3", "abc", "2.5", "", "3601", "18446744073709551615"] {
        for cmd in [&["pending"][..], &["render", "--person", "owner"][..]] {
            let s = Standin::new();
            owner_question(&s);
            let out = s
                .cmd(cmd)
                .env("CLAUDE_CODE_SESSION_ID", HID)
                .env(CAP_VAR, bad)
                .assert()
                .code(2)
                .get_output()
                .clone();
            let j = json(&out.stdout);
            assert_eq!(j["error"]["code"], json!("usage"), "{bad:?} {cmd:?}: {j}");
            let msg = j["error"]["message"].as_str().unwrap();
            assert!(msg.contains(CAP_VAR), "{msg}");
            assert!(msg.contains("whole number of seconds above zero"), "{msg}");
            assert!(msg.contains("at most 3600"), "{msg}");
            assert!(
                !s.log().iter().any(|l| l.starts_with("decisions open")),
                "{bad:?} {cmd:?}"
            );
        }
    }
}

#[test]
fn a_cap_that_is_not_valid_utf8_is_refused_rather_than_defaulted() {
    use std::os::unix::ffi::OsStrExt;
    let s = Standin::new();
    owner_question(&s);
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .env(CAP_VAR, std::ffi::OsStr::from_bytes(b"3\xff0"))
        .assert()
        .code(2)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("usage"), "{j}");
    assert!(
        j["error"]["message"].as_str().unwrap().contains(CAP_VAR),
        "{j}"
    );
    assert!(!s.log().iter().any(|l| l.starts_with("decisions open")));
}

// A combined read slower than the shared 20-second budget, but inside its
// cap, leaves the reads after it their own time: the budget starts again
// once it returns.

#[test]
fn pending_reads_past_a_slow_combined_read_within_their_own_budget() {
    let s = Standin::new();
    owner_question(&s);
    s.write("slow", "decisions open|21\n");
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["listing"], json!("complete"), "{p}");
    assert_eq!(p["unread"], json!([]), "{p}");
    assert_eq!(p["questions"].as_array().unwrap().len(), 1, "{p}");
}

#[test]
fn render_person_owner_reads_past_a_slow_combined_read_within_its_own_budget() {
    let s = Standin::new();
    let identity = owner_question(&s);
    s.write("slow", "decisions open|21\n");
    let out = s
        .cmd(&["render", "--person", "owner"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    let r = json(&out.stdout);
    assert_eq!(r["listing"], json!("complete"), "{r}");
    assert_eq!(r["unread_questions"], json!([]), "{r}");
    assert_eq!(r["prompts"][0]["identities"], json!([identity]), "{r}");
}

#[test]
fn pending_stops_the_reads_past_the_combined_read_at_one_deadline() {
    // The position takes most of the listing's 20 seconds, each read under
    // its own 10-second bound; every optional read after it stalls for 60.
    // Each one is stopped at the time left, or not started, so the listing
    // comes back well before any one stall would end.
    let s = Standin::new();
    owner_question(&s);
    s.write("slow", "session list|8\nsession hierarchy|8\n");
    s.write(
        "sleep",
        "decisions attempts\ndecisions precedent\ndecisions list\n",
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
        json!(["provisional", "answered", "unseen"]),
        "{p}"
    );
    for part in ["provisional", "answered", "unseen"] {
        let e = &p[format!("{part}_error")];
        assert_eq!(e["code"], json!("koto_timeout"), "{part}: {p}");
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("deadline"), "{part}: {msg}");
    }
    assert_eq!(p["questions"].as_array().unwrap().len(), 1, "{p}");
}
