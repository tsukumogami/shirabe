//! `shirabe question raise` with no `--to` from a run carried from an
//! earlier run, against the koto stand-in. The default recipient is the
//! session that dispatched the run's chain: a dispatcher that is cancelled
//! or fenced by a confirmed supersede is stepped past to its own origin, and
//! a takeover with no origin of its own takes the origin of the run it
//! superseded. A walk that finds no live dispatcher is refused with nothing
//! recorded. The same cases against the real koto run in
//! skills/coordinate/scripts/question-carried-recipient_engine_test.sh.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const OLD: &str = "coordinate-x-20261207T130024Z";
const NEW: &str = "coordinate-x-20261207T172505Z";

fn origin(s: &Standin, session: &str, dispatcher: &str) {
    s.write(
        &format!("origin/{session}"),
        format!(r#"{{"session":"{session}","via":null,"origin":{{"state":"dispatched","dispatcher":"{dispatcher}","dispatcher_kind":"workflow"}}}}"#),
    );
}

fn cancelled(s: &Standin, session: &str) {
    s.write(
        &format!("hierarchy/{session}"),
        json!({"v": 1, "members": [
            {"name": session, "kind": "koto_session", "alive": false, "close_kind": "cancelled"}
        ]})
        .to_string(),
    );
}

/// `new` superseded `old` through koto's fence, as `koto session chain`
/// prints it from either member.
fn superseded(s: &Standin, old: &str, new: &str) {
    let chain = json!({"v": 1, "store": "local", "stretches": [{"complete": true, "stop": null, "members": [
        {"name": old, "joined_by": null, "newest": false},
        {"name": new, "joined_by": "supersede", "newest": true}
    ]}]})
    .to_string();
    s.write(&format!("chain/{old}"), &chain);
    s.write(&format!("chain/{new}"), &chain);
}

fn raise(s: &Standin, extra: &[&str]) -> std::process::Output {
    undecided_attempt(s, NEW);
    let file = s.file("c.json", good().to_string());
    let mut args = vec![
        "raise",
        "--in",
        NEW,
        "--content",
        &file,
        "--attempt",
        "000000000001",
    ];
    args.extend_from_slice(extra);
    s.cmd(&args).output().unwrap()
}

fn recipient(s: &Standin, out: &std::process::Output) -> Value {
    assert!(
        out.status.success(),
        "raise failed: {} {}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    let j = json(&out.stdout);
    let r = j["recipient"].clone();
    assert!(
        s.writes().iter().any(|w| w.starts_with("decisions record")
            && w.contains(&format!("recipient={}", r.as_str().unwrap()))),
        "{:?}",
        s.writes()
    );
    r
}

#[test]
fn a_carry_linked_to_its_cancelled_predecessor_raises_to_the_predecessors_dispatcher() {
    // The link a carry wrote before the coordinate opener kept routes apart:
    // the new run names the run it carried as its dispatcher.
    let s = Standin::new();
    origin(&s, NEW, OLD);
    origin(&s, OLD, "manager");
    cancelled(&s, OLD);
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("session:manager"));
}

#[test]
fn a_dispatcher_fenced_by_a_confirmed_supersede_is_stepped_past() {
    let s = Standin::new();
    origin(&s, NEW, OLD);
    origin(&s, OLD, "manager");
    superseded(&s, OLD, NEW);
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("session:manager"));
}

#[test]
fn a_takeover_with_no_link_of_its_own_raises_to_the_superseded_runs_dispatcher() {
    // koto init --continues --supersede with no route link: no origin of its
    // own. Before, the question went to the owner.
    let s = Standin::new();
    origin(&s, OLD, "manager");
    superseded(&s, OLD, NEW);
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("session:manager"));
}

#[test]
fn a_live_dispatcher_is_still_the_recipient() {
    let s = Standin::new();
    origin(&s, NEW, "manager");
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("session:manager"));
}

#[test]
fn a_run_nothing_dispatched_still_raises_to_the_owner() {
    let s = Standin::new();
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("person:owner"));
}

#[test]
fn a_chain_with_no_live_dispatcher_is_refused_with_nothing_recorded() {
    for top in ["none", "cancelled"] {
        let s = Standin::new();
        origin(&s, NEW, OLD);
        cancelled(&s, OLD);
        if top == "cancelled" {
            // The predecessor's own dispatcher is cancelled too, and
            // nothing dispatched that one.
            origin(&s, OLD, "manager");
            cancelled(&s, "manager");
        }
        let out = raise(&s, &[]);
        assert_eq!(
            out.status.code(),
            Some(1),
            "{top}: {}",
            String::from_utf8_lossy(&out.stdout)
        );
        let j = json(&out.stdout);
        assert_eq!(j["error"]["field"], json!("to"), "{top}: {j}");
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(msg.contains("--to"), "{msg}");
        assert!(msg.contains(OLD), "{msg}");
        assert!(msg.contains("nothing was recorded"), "{msg}");
        assert!(s.writes().is_empty(), "{top}: {:?}", s.writes());
    }
}

#[test]
fn an_explicit_to_is_unchanged_on_a_carried_run() {
    let s = Standin::new();
    origin(&s, NEW, OLD);
    cancelled(&s, OLD);
    let out = raise(&s, &["--to", "session:director"]);
    assert_eq!(recipient(&s, &out), json!("session:director"));
}

fn raise_in(s: &Standin, session: &str) -> std::process::Output {
    undecided_attempt(s, session);
    let file = s.file("c.json", good().to_string());
    s.cmd(&[
        "raise",
        "--in",
        session,
        "--content",
        &file,
        "--attempt",
        "000000000001",
    ])
    .output()
    .unwrap()
}

#[test]
fn a_worker_whose_manager_was_taken_over_raises_to_the_new_manager() {
    let s = Standin::new();
    origin(&s, "worker", "manager");
    origin(&s, "manager", "director");
    superseded(&s, "manager", "manager2");
    let out = raise_in(&s, "worker");
    assert_eq!(recipient(&s, &out), json!("session:manager2"));
}

#[test]
fn a_cancelled_successor_is_judged_the_same_way() {
    // manager2 took over manager, holds no link of its own, and was then
    // cancelled: the walk goes on from the run it superseded, to director.
    let s = Standin::new();
    origin(&s, "worker", "manager");
    origin(&s, "manager", "director");
    superseded(&s, "manager", "manager2");
    cancelled(&s, "manager2");
    let out = raise_in(&s, "worker");
    assert_eq!(recipient(&s, &out), json!("session:director"));
}
