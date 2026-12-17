//! `shirabe question raise` with no `--to` from a run carried from an
//! earlier run, against the koto stand-in. The default recipient is the
//! session that dispatched the run's chain: a dispatcher fenced by a
//! confirmed supersede is replaced by the run that took its place, unless
//! that run is in the raiser's own chain, when the walk steps to the fenced
//! run's origin; a cancelled dispatcher is stepped past to its origin; and a
//! takeover with no origin of its own takes the origin of the run it
//! superseded. A walk that stepped past a dead dispatcher and finds no live
//! one is refused with nothing recorded; a takeover chain that never had a
//! dispatcher goes to the owner. The same cases against the real koto run
//! in skills/coordinate/scripts/question-ladder_engine_test.sh.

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

/// `koto session chain` for a stretch of `members`, oldest first, each
/// after the first joined by `join`, as it prints it from any member.
fn chain(s: &Standin, members: &[&str], join: &str) {
    let ms: Vec<Value> = members
        .iter()
        .enumerate()
        .map(|(i, m)| {
            json!({"name": m, "joined_by": if i == 0 { Value::Null } else { json!(join) },
                   "newest": i + 1 == members.len()})
        })
        .collect();
    let c = json!({"v": 1, "store": "local", "stretches": [{"complete": true, "stop": null, "members": ms}]})
        .to_string();
    for m in members {
        s.write(&format!("chain/{m}"), &c);
    }
}

fn refusal(s: &Standin, out: &std::process::Output) -> String {
    assert_eq!(
        out.status.code(),
        Some(1),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("to"), "{j}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    j["error"]["message"].as_str().unwrap().to_string()
}

#[test]
fn a_top_level_run_taken_over_once_still_raises_to_the_owner() {
    // coordinate-open's takeover of a coordinator nothing dispatched: no
    // dispatcher anywhere in the chain, so the owner, as before.
    let s = Standin::new();
    superseded(&s, OLD, NEW);
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("person:owner"));
}

#[test]
fn a_top_level_run_taken_over_twice_still_raises_to_the_owner() {
    let s = Standin::new();
    let first = "coordinate-x-20261207T090000Z";
    chain(&s, &[first, OLD, NEW], "supersede");
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("person:owner"));
}

#[test]
fn a_takeover_whose_predecessor_has_an_unrecorded_origin_goes_to_the_owner() {
    let s = Standin::new();
    s.write(
        &format!("origin/{OLD}"),
        format!(r#"{{"session":"{OLD}","via":null,"origin":{{"state":"unrecorded","named":"x","reason":"unreadable"}}}}"#),
    );
    superseded(&s, OLD, NEW);
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("person:owner"));
}

#[test]
fn a_liveness_read_that_fails_leaves_the_dispatcher_taken_as_live() {
    // A failing chain read, and a failing hierarchy read (as koto gives for
    // a malformed retention setting), say nothing about the dispatcher.
    for prefix in ["session chain", "session hierarchy"] {
        let s = Standin::new();
        origin(&s, NEW, "manager");
        s.write(
            "fail",
            format!("{prefix}|config_error|retention.keep is malformed\n"),
        );
        let out = raise(&s, &[]);
        assert_eq!(recipient(&s, &out), json!("session:manager"), "{prefix}");
    }
}

#[test]
fn a_live_dispatcher_with_no_fence_is_read_once_for_a_cancel() {
    // The common case costs one origin, one chain and one hierarchy read;
    // a fenced dispatcher is never read for a cancel.
    let s = Standin::new();
    origin(&s, NEW, "manager");
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("session:manager"));
    let reads: Vec<String> = s
        .log()
        .into_iter()
        .filter(|l| l.starts_with("session "))
        .take(3)
        .collect();
    assert_eq!(
        reads,
        vec![
            format!("session origin {NEW}"),
            "session chain manager --json".to_string(),
            "session hierarchy manager --json".to_string(),
        ]
    );
    let s = Standin::new();
    origin(&s, "worker", "manager");
    superseded(&s, "manager", "manager2");
    let out = raise_in(&s, "worker");
    assert_eq!(recipient(&s, &out), json!("session:manager2"));
    assert!(
        !s.log()
            .iter()
            .any(|l| l == "session hierarchy manager --json"),
        "{:?}",
        s.log()
    );
}

#[test]
fn a_dispatcher_that_finished_normally_is_still_the_recipient() {
    let s = Standin::new();
    origin(&s, NEW, "manager");
    s.write(
        "hierarchy/manager",
        json!({"v": 1, "members": [
            {"name": "manager", "kind": "koto_session", "alive": false, "close_kind": "terminal"}
        ]})
        .to_string(),
    );
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("session:manager"));
}

#[test]
fn a_continues_join_without_the_fence_is_not_followed() {
    let s = Standin::new();
    origin(&s, "worker", "manager");
    chain(&s, &["manager", "manager2"], "continues");
    let out = raise_in(&s, "worker");
    assert_eq!(recipient(&s, &out), json!("session:manager"));
}

#[test]
fn a_cycle_of_dead_dispatchers_is_refused() {
    let s = Standin::new();
    origin(&s, NEW, "a");
    origin(&s, "a", "b");
    origin(&s, "b", "a");
    cancelled(&s, "a");
    cancelled(&s, "b");
    let msg = refusal(&s, &raise(&s, &[]));
    assert!(msg.contains("a, b"), "{msg}");
}

#[test]
fn a_chain_past_the_hop_bound_is_refused() {
    let s = Standin::new();
    origin(&s, NEW, "d0");
    for i in 0..40 {
        origin(&s, &format!("d{i}"), &format!("d{}", i + 1));
        cancelled(&s, &format!("d{i}"));
    }
    let msg = refusal(&s, &raise(&s, &[]));
    assert!(msg.contains("d0"), "{msg}");
    assert!(!msg.contains("d39"), "{msg}");
    assert!(
        !s.log().iter().any(|l| l.starts_with("session origin d39")),
        "the walk went past its bound"
    );
}

#[test]
fn the_refusal_names_only_dead_dispatchers() {
    // NEW took over OLD; OLD's dispatcher is cancelled with nothing above
    // it. OLD is the raiser's predecessor, not a dispatcher, so the
    // refusal names only the cancelled manager.
    let s = Standin::new();
    superseded(&s, OLD, NEW);
    origin(&s, OLD, "manager");
    cancelled(&s, "manager");
    let msg = refusal(&s, &raise(&s, &[]));
    assert!(msg.contains("manager"), "{msg}");
    assert!(!msg.contains(OLD), "{msg}");
    assert!(!msg.contains("()") && !msg.contains("past )"), "{msg}");
}

/// `carrier` carried `run`: the forward pointer a `/coordinate` carry writes
/// in the run it carried (shirabe#2803).
/// The opener's two keys for a carry of `run` into `carrier`: the forward
/// pointer in `run` and the predecessor link in `carrier`.
fn carried(s: &Standin, run: &str, carrier: &str) {
    s.write(&format!("context/{run}/coord/carried-by"), carrier);
    s.write(&format!("context/{carrier}/coord/predecessor"), run);
}

#[test]
fn a_carry_pointer_the_run_it_names_does_not_answer_is_stepped_past() {
    // manager names manager2 as its carrier, but manager2's predecessor is
    // another run (or it has none): the pointer is stale, and the walk goes
    // on to manager's dispatcher, as pending would not read manager's tree
    // at manager2 either.
    for pred in [Some("manager7"), None] {
        let s = Standin::new();
        origin(&s, "worker", "manager");
        origin(&s, "manager", "director");
        origin(&s, "manager2", "director");
        cancelled(&s, "manager");
        s.write("context/manager/coord/carried-by", "manager2");
        if let Some(p) = pred {
            s.write("context/manager2/coord/predecessor", p);
        }
        let out = raise_in(&s, "worker");
        assert_eq!(recipient(&s, &out), json!("session:director"), "{pred:?}");
    }
}

#[test]
fn a_worker_whose_manager_was_carried_raises_to_the_run_that_carried_it() {
    // The opener carried manager into manager2: manager2 holds a route to
    // director of its own, manager is cancelled and names manager2. The
    // worker manager dispatched before the carry still names manager.
    let s = Standin::new();
    origin(&s, "worker", "manager");
    origin(&s, "manager", "director");
    origin(&s, "manager2", "director");
    cancelled(&s, "manager");
    carried(&s, "manager", "manager2");
    let out = raise_in(&s, "worker");
    assert_eq!(recipient(&s, &out), json!("session:manager2"));
}

#[test]
fn a_chain_of_carries_resolves_to_the_newest_live_run() {
    let s = Standin::new();
    origin(&s, "worker", "manager");
    origin(&s, "manager", "director");
    origin(&s, "manager2", "director");
    origin(&s, "manager3", "director");
    cancelled(&s, "manager");
    cancelled(&s, "manager2");
    carried(&s, "manager", "manager2");
    carried(&s, "manager2", "manager3");
    let out = raise_in(&s, "worker");
    assert_eq!(recipient(&s, &out), json!("session:manager3"));
}

#[test]
fn a_cancelled_carrier_with_nothing_further_goes_on_to_its_dispatcher() {
    let s = Standin::new();
    origin(&s, "worker", "manager");
    origin(&s, "manager", "director");
    origin(&s, "manager2", "director");
    cancelled(&s, "manager");
    cancelled(&s, "manager2");
    carried(&s, "manager", "manager2");
    let out = raise_in(&s, "worker");
    assert_eq!(recipient(&s, &out), json!("session:director"));
}

#[test]
fn a_carry_pointer_naming_the_raiser_or_a_passed_run_is_no_successor() {
    // The raiser itself: a carry linked to its predecessor (before 0.67.0)
    // whose predecessor also names it as its carrier.
    let s = Standin::new();
    origin(&s, NEW, OLD);
    origin(&s, OLD, "manager");
    cancelled(&s, OLD);
    carried(&s, OLD, NEW);
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("session:manager"));
    // Two cancelled runs naming each other: the walk goes on from the
    // second's own origin.
    let s = Standin::new();
    origin(&s, "worker", "a");
    origin(&s, "b", "director");
    cancelled(&s, "a");
    cancelled(&s, "b");
    carried(&s, "a", "b");
    carried(&s, "b", "a");
    let out = raise_in(&s, "worker");
    assert_eq!(recipient(&s, &out), json!("session:director"));
}

#[test]
fn a_chain_of_carries_past_the_hop_bound_is_refused() {
    let s = Standin::new();
    origin(&s, "worker", "c0");
    for i in 0..40 {
        cancelled(&s, &format!("c{i}"));
        carried(&s, &format!("c{i}"), &format!("c{}", i + 1));
    }
    let msg = refusal(&s, &raise_in(&s, "worker"));
    assert!(msg.contains("c0"), "{msg}");
    assert!(
        !s.log().iter().any(|l| l.starts_with("context get c39")),
        "the walk went past its bound: {:?}",
        s.log()
    );
}

#[test]
fn a_carry_pointer_that_fails_to_read_is_stepped_past_as_before() {
    let s = Standin::new();
    origin(&s, "worker", "manager");
    origin(&s, "manager", "director");
    cancelled(&s, "manager");
    carried(&s, "manager", "manager2");
    s.write("fail", "context get|io_error|disk read failed\n");
    let out = raise_in(&s, "worker");
    assert_eq!(recipient(&s, &out), json!("session:director"));
}

#[test]
fn a_raise_to_a_live_dispatcher_makes_the_same_koto_calls_as_before() {
    // Every koto call a raise to a live dispatcher makes, in order: the
    // carry pointer is read only for a cancelled dispatcher, so it adds none.
    let s = Standin::new();
    origin(&s, NEW, "manager");
    carried(&s, "manager", "manager2");
    let out = raise(&s, &[]);
    assert_eq!(recipient(&s, &out), json!("session:manager"));
    let log = s.log();
    assert!(!log.iter().any(|l| l.starts_with("context ")), "{log:?}");
    // The whole call list, the content file's scratch path left out: the
    // same eleven calls main makes.
    let calls: Vec<String> = log
        .iter()
        .map(|l| match l.find(" --file ") {
            Some(i) => l[..i].to_string(),
            None => l.clone(),
        })
        .map(|l| match l.find(" --subject packet=") {
            Some(i) => l[..i].to_string(),
            None => l,
        })
        .collect();
    assert_eq!(
        calls,
        vec![
            "version".to_string(),
            "version".to_string(),
            format!("session origin {NEW}"),
            "session chain manager --json".to_string(),
            "session hierarchy manager --json".to_string(),
            "session origin manager".to_string(),
            format!("decisions attempts --in {NEW}"),
            format!("decisions record {NEW} --kind escalate --outcome escalated --subject question=q --subject text=Which store should the build cache use? --subject recipient=session:manager --subject label=build cache store --subject need=decision"),
            format!("decisions content write {NEW} 000000000003"),
            "decisions show --help".to_string(),
            format!("decisions content read sid-{NEW}/000000000003"),
        ],
    );
}
