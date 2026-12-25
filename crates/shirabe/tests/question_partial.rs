//! `shirabe question pending` and `render --person owner` when a koto read
//! does not come back: what was read is still listed, each part not read is
//! null with its own error, and `listing` says the listing is partial. A
//! combined read stopped at its cap or refused leaves the tree unread, and
//! this machine's store is read for what waits on the owner. Driven against the koto stand-in, whose `sleep`
//! file stalls a command and whose `slow` file delays one.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const HID: &str = "harness-partial";

/// The variable that sets the limit of one koto call.
const CALL_VAR: &str = "SHIRABE_KOTO_CALL_TIMEOUT";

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
/// `cap`-second cap: koto_timeout, the wall time against the cap, how to
/// widen the cap, and, when this machine's store wasn't read either, the
/// plain statement that answers wait on the read.
fn assert_stopped_at_cap(e: &Value, cap: u64, store_read: bool) {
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
    assert!(msg.contains(CAP_VAR), "{msg}");
    // With this machine's store read, some of the owner's answers can be
    // taken all the same, so the message doesn't say they can't.
    assert_eq!(
        msg.contains("the owner's answers can't be taken, until this read succeeds"),
        !store_read,
        "{msg}"
    );
    assert_eq!(
        msg.contains("seconds above 2. What `koto decisions open --person owner` finds"),
        store_read,
        "{msg}"
    );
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
    // The store's read then stops at its own 10.
    assert!(
        t.elapsed() < std::time::Duration::from_secs(22),
        "{:?}",
        t.elapsed()
    );
    let p = json(&out.stdout);
    assert_eq!(p["listing"], json!("partial"), "{p}");
    // Every `decisions open` stalls, this machine's store read with it.
    assert_eq!(p["unread"], json!(["tree", "store"]), "{p}");
    assert_eq!(p["store_error"]["code"], json!("koto_timeout"), "{p}");
    assert_stopped_at_cap(&p["tree_error"], 2, false);
    // What the two reads list is unknown, never empty.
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
    assert_eq!(r["unread"], json!(["tree", "store"]), "{r}");
    assert_eq!(r["store_error"]["code"], json!("koto_timeout"), "{r}");
    assert_stopped_at_cap(&r["tree_error"], 2, false);
    assert_eq!(r["tree_unread_words"], r["tree_error"]["message"], "{r}");
    for part in ["listed", "incomplete", "unread_questions", "tree_unread"] {
        assert_eq!(r[part], Value::Null, "{part}: {r}");
    }
    // Nothing past the two listing reads is asked of koto.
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

// When the combined read is partial, stopped or refused, this machine's
// store (`koto decisions open --person owner`) is read too, and what waits
// on the owner there is listed, marked `store_only` when only that read
// found it: among the tree's lists when the tree was read in part, and under
// `store`, with those lists null, when it wasn't read.

/// The stall that stops the combined read and not the store's.
const TREE_ONLY: &str = "decisions open --person owner --at\n";

/// The message a failed listing assertion prints.
const EXPECTED: &str =
    "expected every question and need in this machine's store that waits on the owner, each once";

/// Serve this machine's store read: the open questions `identities`, each
/// waiting on the owner, in the shape koto prints.
fn store(s: &Standin, identities: &[&str]) {
    let questions: Vec<Value> = identities
        .iter()
        .map(|identity| {
            let (sid, id) = identity.split_once('/').unwrap();
            json!({
                "identity": identity, "id": id, "session": sid.trim_start_matches("sid-"),
                "text": "Which store?", "question": "q", "need": "decision",
                "addressee": {"handle": "owner", "kind": "person", "typed": true},
                "time": "2026-11-27T09:00:00Z",
            })
        })
        .collect();
    s.write(
        "open-person.json",
        json!({"v": 1, "person": "owner", "questions": questions}).to_string(),
    );
}

fn need() -> Value {
    let mut v = good();
    let o = v.as_object_mut().unwrap();
    o.remove("options");
    o.insert("need".into(), json!("credential"));
    o.insert(
        "needed".into(),
        json!("A deploy token for the staging registry."),
    );
    v
}

fn unread_part() -> Value {
    json!({"machine": "host-b", "part": "session leaf-b", "reason": "the subtree's read passed its 10 s deadline"})
}

fn run(s: &Standin, args: &[&str]) -> Value {
    let out = s
        .cmd(args)
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .env(CAP_VAR, "2")
        .assert()
        .success()
        .get_output()
        .clone();
    json(&out.stdout)
}

/// (identity, store_only) of each element of one list, in order.
fn marks(p: &Value, list: &str) -> Vec<(String, bool)> {
    p[list]
        .as_array()
        .unwrap_or_else(|| panic!("{EXPECTED}; `{list}` is not a list: {p}"))
        .iter()
        .map(|q| {
            (
                q["identity"].as_str().unwrap().to_string(),
                q.get("store_only") == Some(&json!(true)),
            )
        })
        .collect()
}

fn store_reads(s: &Standin) -> usize {
    s.log()
        .iter()
        .filter(|l| l.starts_with("decisions open --person") && !l.contains("--at"))
        .count()
}

/// A question the tree read lists, one only the store holds, and a need
/// only the store holds.
fn tree_and_store(s: &Standin) -> (String, String, String) {
    let tree = owner_question(s);
    let far = s.serve("elsewhere", "000000000002", &stored_of(&good()), "");
    let need = s.serve("elsewhere", "000000000003", &stored_of(&need()), "");
    store(s, &[&tree, &far, &need]);
    (tree, far, need)
}

#[test]
fn store_questions_are_listed_once_beside_a_partial_tree() {
    let s = Standin::new();
    let (tree, far, need) = tree_and_store(&s);
    s.fleet(
        None,
        &[item(&tree, "worker", "this-host", "person:owner")],
        &[unread_part()],
    );
    let p = run(&s, &["pending"]);
    let mut qs = marks(&p, "questions");
    qs.sort();
    let mut want = vec![(tree, false), (far.clone(), true)];
    want.sort();
    assert_eq!(qs, want, "{EXPECTED}: {p}");
    assert_eq!(
        marks(&p, "needs"),
        [(need.clone(), true)],
        "{EXPECTED}: {p}"
    );
    // Both wait on the owner, wherever they were raised.
    let owner = p["groups"][0]["items"].as_array().unwrap();
    assert!(
        owner.contains(&json!(far)) && owner.contains(&json!(need)),
        "{p}"
    );
    // The store says nothing of where in the tree a question sits.
    let q = p["questions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|q| q["identity"] == json!(far))
        .unwrap();
    assert_eq!(q["raised_by"], json!("elsewhere"), "{p}");
    assert!(q["age_seconds"].as_i64().unwrap() > 0, "{p}");
    assert_ne!(q["below"], json!(true), "{p}");
    // What the tree's read left out is still unknown.
    assert_eq!(p["listing"], json!("partial"), "{p}");
    assert_eq!(p["unread"], json!(["tree"]), "{p}");
    assert_eq!(p["tree_unread"], json!([unread_part()]), "{p}");
    let msg = p["tree_error"]["message"].as_str().unwrap();
    assert!(
        msg.contains("host-b") && msg.contains("unknown, not none") && msg.contains("store_only"),
        "{msg}"
    );
    assert!(
        p.get("store_error").is_none() && p.get("store").is_none(),
        "{p}"
    );
    assert!(s.writes().is_empty());
}

// koto's store listing prints no key and no links, and /coordinate finds a
// need by its key: both come from the question's own history.
#[test]
fn store_questions_carry_the_key_and_links_their_history_holds() {
    let s = Standin::new();
    let (tree, far, _) = tree_and_store(&s);
    let need = s.serve(AT, "000000000004", &stored_of(&need()), "");
    store(&s, &[&tree, &far, &need]);
    let path = format!("history/{}", need.replace('/', "_"));
    let mut h: Value = serde_json::from_slice(&std::fs::read(s.data.join(&path)).unwrap()).unwrap();
    h["question"]["key"] = json!("need/credential-npm");
    h["question"]["links_to"] = json!(far);
    s.write(&path, h.to_string());
    s.write("sleep", TREE_ONLY);
    let p = run(&s, &["pending"]);
    let n = &p["store"]["needs"][0];
    assert_eq!(n["identity"], json!(need), "{EXPECTED}: {p}");
    assert_eq!(n["key"], json!("need/credential-npm"), "{p}");
    assert_eq!(n["links"], json!([far]), "{p}");
    let q = p["store"]["questions"]
        .as_array()
        .unwrap()
        .iter()
        .find(|q| q["identity"] == json!(far))
        .unwrap();
    assert_eq!((&q["key"], &q["links"]), (&Value::Null, &json!([])), "{p}");
}

/// The position a listing run in the harness session resolves to.
const AT: &str = "anchor-harness-partial";

/// Give a served question `key` in its history.
fn keyed(s: &Standin, identity: &str, key: &str) {
    let path = format!("history/{}", identity.replace('/', "_"));
    let mut h: Value = serde_json::from_slice(&std::fs::read(s.data.join(&path)).unwrap()).unwrap();
    h["question"]["key"] = json!(key);
    s.write(&path, h.to_string());
}

/// Each need's key, by identity.
fn keys(list: &Value) -> std::collections::BTreeMap<String, Value> {
    list.as_array()
        .unwrap_or_else(|| panic!("{EXPECTED}; not a list: {list}"))
        .iter()
        .map(|n| {
            (
                n["identity"].as_str().unwrap().to_string(),
                n["key"].clone(),
            )
        })
        .collect()
}

// Two coordinators that need the same thing raise it under the same key. A
// reader takes the first need with its key, and the other coordinator's sorts
// first here, so one from elsewhere carries no key, whatever else is listed.
#[test]
fn store_questions_from_elsewhere_carry_no_key() {
    const KEY: &str = "need/credential-npm";
    let s = Standin::new();
    owner_question(&s);
    let own = s.serve("worker", "000000000004", &stored_of(&need()), "");
    let same = s.serve("elsewhere", "000000000003", &stored_of(&need()), "");
    let other = s.serve("elsewhere", "000000000005", &stored_of(&need()), "");
    keyed(&s, &same, KEY);
    keyed(&s, &other, "need/another");
    store(&s, &[&same, &other]);
    let mut listed = item(&own, "worker", "this-host", "person:owner");
    listed["key"] = json!(KEY);
    s.fleet(None, &[listed], &[unread_part()]);
    let p = run(&s, &["pending"]);
    let got = keys(&p["needs"]);
    assert_eq!(got[&own], json!(KEY), "{p}");
    assert_eq!(got[&same], Value::Null, "{p}");
    assert_eq!(got[&other], Value::Null, "{p}");
}

// With this tree's own need unread, nothing else listed has its key, and the
// other coordinator's must not stand in for it.
#[test]
fn store_questions_from_elsewhere_carry_no_key_when_the_trees_own_went_unread() {
    const KEY: &str = "need/credential-npm";
    let s = Standin::new();
    owner_question(&s);
    let own = s.serve("worker", "000000000004", &stored_of(&need()), "");
    let same = s.serve("elsewhere", "000000000003", &stored_of(&need()), "");
    keyed(&s, &same, KEY);
    store(&s, &[&same]);
    let mut listed = item(&own, "worker", "this-host", "person:owner");
    listed["key"] = json!(KEY);
    s.fleet(None, &[listed], &[unread_part()]);
    s.write(
        "fail",
        format!("decisions history {own}|store_locked|the store is locked\n"),
    );
    let p = run(&s, &["pending"]);
    assert_eq!(p["unread_questions"][0]["identity"], json!(own), "{p}");
    assert_eq!(marks(&p, "needs"), [(same.clone(), true)], "{p}");
    assert_eq!(keys(&p["needs"])[&same], Value::Null, "{p}");
}

#[test]
fn a_store_question_raised_at_the_position_keeps_its_key_over_one_from_elsewhere() {
    const KEY: &str = "need/credential-npm";
    let s = Standin::new();
    owner_question(&s);
    let same = s.serve("elsewhere", "000000000003", &stored_of(&need()), "");
    let own = s.serve(AT, "000000000004", &stored_of(&need()), "");
    keyed(&s, &same, KEY);
    keyed(&s, &own, KEY);
    store(&s, &[&same, &own]);
    s.write("sleep", TREE_ONLY);
    let p = run(&s, &["pending"]);
    let got = keys(&p["store"]["needs"]);
    assert_eq!(got[&own], json!(KEY), "{p}");
    assert_eq!(got[&same], Value::Null, "{p}");
}

// Another anchor's tree stopped at the cap leaves one part unread. What was
// read is listed and can be answered, so no part's reason says otherwise.
#[test]
fn a_further_anchor_stopped_at_its_cap_does_not_say_answers_must_wait() {
    let s = Standin::new();
    let tree = owner_question(&s);
    let link = |a: &str| json!({"holder": "worker", "target": a, "via": "held-by link"});
    s.write(
        "hierarchy/worker",
        json!({"v": 1, "root": "worker", "members": [
            {"name": "worker", "kind": "koto_session", "alive": true,
             "joined_by": [link(AT), link("anchor-earlier")]},
            {"name": AT, "kind": "anchor", "alive": true, "joined_by": []},
            {"name": "anchor-earlier", "kind": "anchor", "alive": false, "joined_by": []},
        ]})
        .to_string(),
    );
    store(&s, &[&tree]);
    s.write(
        "sleep",
        "decisions open --person owner --at anchor-earlier\n",
    );
    let p = run(&s, &["pending", "--in", "worker"]);
    assert_eq!(marks(&p, "questions"), [(tree, false)], "{p}");
    let reason = p["tree_unread"][0]["reason"].as_str().unwrap();
    assert!(reason.contains("2-second cap"), "{p}");
    assert!(!p.to_string().contains("answers can't be taken"), "{p}");
}

// A run's tree is read from its anchor, but the run is what the listing is
// for: its own question keeps the key, not one raised at the anchor.
#[test]
fn a_store_question_the_listed_run_raised_keeps_its_key_when_the_tree_is_read_from_its_anchor() {
    let s = Standin::new();
    owner_question(&s);
    s.write(
        "hierarchy/worker",
        json!({"v": 1, "root": "worker", "members": [
            {"name": "worker", "kind": "koto_session", "alive": true,
             "joined_by": [{"holder": "worker", "target": AT, "via": "held-by link"}]},
            {"name": AT, "kind": "anchor", "alive": true, "joined_by": []},
        ]})
        .to_string(),
    );
    let own = s.serve("worker", "000000000004", &stored_of(&need()), "");
    let at_anchor = s.serve(AT, "000000000005", &stored_of(&need()), "");
    keyed(&s, &own, "need/credential-npm");
    keyed(&s, &at_anchor, "need/credential-npm");
    store(&s, &[&at_anchor, &own]);
    s.write("sleep", TREE_ONLY);
    let p = run(&s, &["pending", "--in", "worker"]);
    assert_eq!((&p["in"], &p["at"]), (&json!("worker"), &json!(AT)), "{p}");
    let got = keys(&p["store"]["needs"]);
    assert_eq!(got[&own], json!("need/credential-npm"), "{p}");
    assert_eq!(got[&at_anchor], Value::Null, "{p}");
}

#[test]
fn a_refused_tree_read_fails_the_listing_when_the_store_cannot_be_read_either() {
    let s = Standin::new();
    tree_and_store(&s);
    s.write(
        "fail",
        "decisions open --person owner --at|store_locked|the store is locked\n",
    );
    s.write("open-person.json", "not the listing koto prints");
    for args in [&["pending"][..], &["render", "--person", "owner"][..]] {
        let out = s
            .cmd(args)
            .env("CLAUDE_CODE_SESSION_ID", HID)
            .assert()
            .code(4)
            .get_output()
            .clone();
        let j = json(&out.stdout);
        assert_eq!(j["error"]["code"], json!("store_locked"), "{j}");
    }
    assert_eq!(store_reads(&s), 2, "{:?}", s.log());
}

#[test]
fn store_questions_are_listed_when_the_tree_read_times_out() {
    let s = Standin::new();
    let (tree, far, need) = tree_and_store(&s);
    s.write("sleep", TREE_ONLY);
    let p = run(&s, &["pending"]);
    let mut qs = marks(&p["store"], "questions");
    qs.sort();
    let mut want = vec![(tree, true), (far, true)];
    want.sort();
    assert_eq!(qs, want, "{EXPECTED}: {p}");
    assert_eq!(
        marks(&p["store"], "needs"),
        [(need, true)],
        "{EXPECTED}: {p}"
    );
    assert_eq!(p["listing"], json!("partial"), "{p}");
    assert_eq!(p["unread"], json!(["tree"]), "{p}");
    assert_stopped_at_cap(&p["tree_error"], 2, true);
    assert_tree_lists_unknown(&p);
}

/// The tree read is stopped at its cap, and the store read that follows takes
/// 12 seconds. The store read has the whole limit of one call to itself: it
/// finishes at 30, and is stopped at the default 10 and at 2. The runs go at
/// once, so the test takes as long as the slowest.
#[test]
fn the_store_read_after_a_stopped_tree_read_keeps_to_the_call_limit() {
    const COMMANDS: [&[&str]; 2] = [&["pending"], &["render", "--person", "owner"]];
    let runs: Vec<_> = COMMANDS
        .into_iter()
        .flat_map(|args| [Some(30), None, Some(2)].map(|limit| (args, limit)))
        .map(|(args, limit)| {
            std::thread::spawn(move || {
                let s = Standin::new();
                let (_, far, _) = tree_and_store(&s);
                s.write("sleep", TREE_ONLY);
                s.write("slow", "decisions open --person owner|12\n");
                let mut c = s.cmd(args);
                c.env("CLAUDE_CODE_SESSION_ID", HID).env(CAP_VAR, "2");
                if let Some(l) = limit {
                    c.env(CALL_VAR, l.to_string());
                }
                let t = std::time::Instant::now();
                let out = c.assert().success().get_output().clone();
                (args, limit, far, json(&out.stdout), t.elapsed().as_secs())
            })
        })
        .collect();
    for run in runs {
        let (args, limit, far, j, took) = run.join().unwrap();
        let what = format!("{args:?}, limit {limit:?}, {took} seconds: {j}");
        assert_eq!(j["tree_error"]["code"], json!("koto_timeout"), "{what}");
        if limit == Some(30) {
            // The tree's 2 seconds and the store's 12, one after the other.
            assert!(took >= 14, "{what}");
            let list = if args[0] == "pending" {
                "questions"
            } else {
                "listed"
            };
            assert!(marks(&j["store"], list).contains(&(far, true)), "{what}");
            assert_eq!(j["unread"], json!(["tree"]), "{what}");
            continue;
        }
        let secs = limit.unwrap_or(10);
        assert!(took >= 2 + secs, "{what}");
        if secs == 2 {
            assert!(took < 12, "the store read was waited out: {what}");
        }
        assert_eq!(j["unread"], json!(["tree", "store"]), "{what}");
        assert_eq!(j["store"], Value::Null, "{what}");
        assert_eq!(j["store_error"]["code"], json!("koto_timeout"), "{what}");
        let msg = j["store_error"]["message"].as_str().unwrap();
        assert!(
            msg.contains(&format!("within {secs} seconds")) && msg.contains(CALL_VAR),
            "{what}"
        );
    }
}

#[test]
fn store_questions_are_listed_when_koto_refuses_the_tree_read() {
    let s = Standin::new();
    let (_, far, _) = tree_and_store(&s);
    s.write(
        "fail",
        "decisions open --person owner --at|store_locked|the store is locked by another process\n",
    );
    let p = run(&s, &["pending"]);
    assert!(
        marks(&p["store"], "questions").contains(&(far, true)),
        "{p}"
    );
    assert_eq!(p["listing"], json!("partial"), "{p}");
    assert_eq!(p["tree_error"]["code"], json!("store_locked"), "{p}");
    let msg = p["tree_error"]["message"].as_str().unwrap();
    assert!(msg.contains("locked by another process"), "{msg}");
    assert_tree_lists_unknown(&p);
}

/// A script takes a null list for a tree that wasn't read, so every list
/// read from the tree is null, never empty and never the store's.
fn assert_tree_lists_unknown(p: &Value) {
    for part in [
        "groups",
        "questions",
        "needs",
        "met",
        "held",
        "settled_on_intent",
        "incomplete",
        "tree_unread",
        "unread_questions",
    ] {
        assert_eq!(p.get(part), Some(&Value::Null), "{part}: {p}");
    }
}

#[test]
fn render_presents_store_questions_beside_a_partial_or_refused_tree() {
    for refused in [false, true] {
        let s = Standin::new();
        let (tree, far, need) = tree_and_store(&s);
        if refused {
            s.write(
                "fail",
                "decisions open --person owner --at|store_locked|the store is locked\n",
            );
        } else {
            s.fleet(
                None,
                &[item(&tree, "worker", "this-host", "person:owner")],
                &[unread_part()],
            );
        }
        let r = run(&s, &["render", "--person", "owner"]);
        // The store's own field when the tree wasn't read, else the lists.
        let shown = if refused { &r["store"] } else { &r };
        let mut listed = marks(shown, "listed");
        listed.sort();
        let mut want = vec![(tree, refused), (far, true), (need.clone(), true)];
        want.sort();
        assert_eq!(listed, want, "{EXPECTED}: {r}");
        assert!(shown["requests"].to_string().contains(&need), "{r}");
        if refused {
            assert_eq!(
                (&r["prompts"], &r["listed"]),
                (&json!([]), &Value::Null),
                "{r}"
            );
        } else {
            assert!(r.get("store").is_none(), "{r}");
        }
        assert_eq!(r["listing"], json!("partial"), "{r}");
        assert_eq!(r["unread"], json!(["tree"]), "{r}");
        let parts = if refused {
            Value::Null
        } else {
            json!([unread_part()])
        };
        assert_eq!(r["tree_unread"], parts, "{r}");
    }
}

#[test]
fn store_questions_are_not_read_for_a_position_koto_does_not_hold() {
    let s = Standin::new();
    tree_and_store(&s);
    // koto's codes for a missing session and a missing anchor. The code
    // decides, not the words.
    for code in ["unknown_session", "no_anchor"] {
        s.write(
            "fail",
            format!("decisions open --person owner --at|{code}|anything at all\n"),
        );
        for args in [&["pending"][..], &["render", "--person", "owner"][..]] {
            let out = s
                .cmd(args)
                .env("CLAUDE_CODE_SESSION_ID", HID)
                .assert()
                .code(4)
                .get_output()
                .clone();
            let j = json(&out.stdout);
            assert_eq!(j["error"]["code"], json!(code), "{j}");
        }
    }
    assert_eq!(store_reads(&s), 0, "{:?}", s.log());
}

#[test]
fn a_store_read_that_fails_is_named_and_the_tree_is_still_listed() {
    let s = Standin::new();
    let (tree, _, _) = tree_and_store(&s);
    s.fleet(
        None,
        &[item(&tree, "worker", "this-host", "person:owner")],
        &[unread_part()],
    );
    s.write("open-person.json", "not the listing koto prints");
    for args in [&["pending"][..], &["render", "--person", "owner"][..]] {
        let p = run(&s, args);
        assert_eq!(p["listing"], json!("partial"), "{p}");
        assert_eq!(p["unread"], json!(["tree", "store"]), "{p}");
        let msg = p["store_error"]["message"].as_str().unwrap();
        assert!(msg.contains("unknown, not none"), "{msg}");
        let words = p["tree_error"]["message"].as_str().unwrap();
        assert!(!words.contains("store_only"), "{words}");
    }
    let p = run(&s, &["pending"]);
    assert_eq!(marks(&p, "questions"), [(tree, false)], "{p}");
}

#[test]
fn a_store_question_whose_record_is_closed_is_not_listed() {
    let s = Standin::new();
    let (_, far, need) = tree_and_store(&s);
    // Answered between the store's read and the question's own.
    let path = format!("history/{}", far.replace('/', "_"));
    let mut h: Value = serde_json::from_slice(&std::fs::read(s.data.join(&path)).unwrap()).unwrap();
    h["open"] = json!(false);
    s.write(&path, h.to_string());
    s.write("sleep", TREE_ONLY);
    let p = run(&s, &["pending"]);
    assert!(!p.to_string().contains(&far), "{p}");
    assert_eq!(marks(&p["store"], "needs"), [(need, true)], "{p}");
}

#[test]
fn a_closed_store_question_with_no_stored_content_is_not_listed_as_incomplete() {
    let s = Standin::new();
    let (_, far, _) = tree_and_store(&s);
    std::fs::remove_file(s.data.join("content").join(far.replace('/', "_"))).unwrap();
    let path = format!("history/{}", far.replace('/', "_"));
    let mut h: Value = serde_json::from_slice(&std::fs::read(s.data.join(&path)).unwrap()).unwrap();
    h["open"] = json!(false);
    s.write(&path, h.to_string());
    s.write("sleep", TREE_ONLY);
    let p = run(&s, &["pending"]);
    assert!(!p.to_string().contains(&far), "{p}");
}

#[test]
fn a_store_question_with_no_stored_content_is_marked_among_the_incomplete() {
    let s = Standin::new();
    let (_, far, _) = tree_and_store(&s);
    std::fs::remove_file(s.data.join("content").join(far.replace('/', "_"))).unwrap();
    s.write("sleep", TREE_ONLY);
    let p = run(&s, &["pending"]);
    assert_eq!(
        marks(&p["store"], "incomplete"),
        [(far.clone(), true)],
        "{p}"
    );
    let r = run(&s, &["render", "--person", "owner"]);
    assert_eq!(marks(&r["store"], "incomplete"), [(far, true)], "{r}");
}

#[test]
fn a_tree_read_whole_makes_no_store_read() {
    let s = Standin::new();
    let (tree, _, _) = tree_and_store(&s);
    for args in [&["pending"][..], &["render", "--person", "owner"][..]] {
        let p = run(&s, args);
        assert_eq!(p["listing"], json!("complete"), "{p}");
        assert!(!p.to_string().contains("store_"), "{p}");
        assert!(p.get("store").is_none(), "{p}");
        let list = if args[0] == "pending" {
            "questions"
        } else {
            "listed"
        };
        assert_eq!(marks(&p, list), [(tree.clone(), false)], "{p}");
    }
    assert_eq!(store_reads(&s), 0, "{:?}", s.log());
}

#[test]
fn render_presents_store_questions_and_answer_records_the_reply() {
    let s = Standin::new();
    let (tree, far, _) = tree_and_store(&s);
    s.write("sleep", TREE_ONLY);
    let r = run(&s, &["render", "--person", "owner"]);
    let presented: Vec<&Value> = r["store"]["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|p| p["identities"].as_array().unwrap())
        .collect();
    assert!(
        presented.contains(&&json!(tree)) && presented.contains(&&json!(far)),
        "{EXPECTED}: {r}"
    );
    assert!(
        marks(&r["store"], "listed").contains(&(far.clone(), true)),
        "{r}"
    );
    assert_eq!(r["listing"], json!("partial"), "{r}");
    assert_eq!(r["tree_unread"], Value::Null, "{r}");
    assert_eq!(
        (&r["prompts"], &r["listed"]),
        (&json!([]), &Value::Null),
        "{r}"
    );
    assert_eq!(r["tree_unread_words"], r["tree_error"]["message"], "{r}");
    assert_stopped_at_cap(&r["tree_error"], 2, true);
    let words = r["tree_unread_words"].as_str().unwrap();
    assert!(words.contains("store_only"), "{words}");

    s.write(
        "show-answer.json",
        r#"{"v":1,"id":"000000000009","session":"manager","reading":"verified","decision":{"text":"Postgres"}}"#,
    );
    s.picked_in(HID);
    s.cmd(&[
        "answer",
        &far,
        "--in",
        "manager",
        "--call",
        "toolu_1",
        "--position",
        "1",
    ])
    .env("CLAUDE_CODE_SESSION_ID", HID)
    .assert()
    .success();
    let w = s.writes();
    assert!(
        w.len() == 1 && w[0].starts_with("decisions answer elsewhere 000000000002"),
        "{w:?}"
    );
}
