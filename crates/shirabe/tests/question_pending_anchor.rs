//! `shirabe question pending --in <run>` and `render --person owner --in
//! <run>` read the tree of the anchor the run is held by. A session
//! dispatched from a harness session can hang off its anchor rather than off
//! the run it drives, and only the anchor's tree holds both. Driven against
//! the koto stand-in: `coord` is the run, `anchor-one` its anchor, `viarun`
//! a child linked to the run and `viaanchor` a child linked to the anchor.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

/// koto's hierarchy of `coord`: the run, held by each of `anchors`.
fn held(s: &Standin, anchors: &[&str]) {
    let joined: Vec<Value> = anchors
        .iter()
        .map(|a| json!({"holder": "coord", "target": a, "via": "held-by link"}))
        .collect();
    let mut members =
        vec![json!({"name": "coord", "kind": "koto_session", "alive": true, "joined_by": joined})];
    for a in anchors {
        members.push(json!({
            "name": a, "kind": "anchor", "alive": true,
            "joined_by": [{"holder": "coord", "target": a, "via": "held-by link"}],
        }));
    }
    // A child's own link to its own anchor says nothing of the run's.
    members.push(json!({
        "name": "viarun", "kind": "koto_session", "alive": true,
        "joined_by": [
            {"holder": "viarun", "target": "coord", "via": "dispatched-by link"},
            {"holder": "viarun", "target": "anchor-child", "via": "held-by link"},
        ],
    }));
    members.push(json!({"name": "anchor-child", "kind": "anchor", "alive": true, "joined_by": []}));
    s.write(
        "hierarchy/coord",
        json!({"v": 1, "root": "coord", "members": members}).to_string(),
    );
}

/// An owner question raised in `session`: its identity and combined-read item.
fn asked(s: &Standin, session: &str, id: &str) -> (String, Value) {
    let identity = s.serve(session, id, &stored_of(&good()), "");
    let i = item(&identity, session, "this-host", "person:owner");
    (identity, i)
}

/// The run held by one anchor, with a question in each child: the run's tree
/// holds the first, the anchor's holds both.
fn one_child_each(s: &Standin) -> (String, String) {
    s.fleet_koto();
    held(s, &["anchor-one"]);
    let (via_run, a) = asked(s, "viarun", "000000000001");
    let (via_anchor, b) = asked(s, "viaanchor", "000000000002");
    s.fleet(Some("coord"), std::slice::from_ref(&a), &[]);
    s.fleet(Some("anchor-one"), &[a, b], &[]);
    (via_run, via_anchor)
}

fn run(s: &Standin, args: &[&str]) -> Value {
    json(&s.cmd(args).assert().success().get_output().stdout)
}

fn listed(p: &Value) -> Vec<String> {
    let mut ids: Vec<String> = p["questions"]
        .as_array()
        .unwrap_or_else(|| panic!("no question list: {p}"))
        .iter()
        .map(|q| q["identity"].as_str().unwrap().to_string())
        .collect();
    ids.sort();
    ids
}

fn sorted(ids: &[&String]) -> Vec<String> {
    let mut ids: Vec<String> = ids.iter().map(|s| s.to_string()).collect();
    ids.sort();
    ids
}

/// The positions the combined read was taken from.
fn positions(s: &Standin) -> Vec<String> {
    let mut at: Vec<String> = s
        .rawlog()
        .iter()
        .filter(|l| l.starts_with("decisions open"))
        .filter_map(|l| l.split("--at=").nth(1)?.split(' ').next())
        .map(str::to_string)
        .collect();
    at.sort();
    at
}

#[test]
fn a_listing_at_a_run_holds_what_hangs_off_its_anchor_too() {
    let s = Standin::new();
    let (via_run, via_anchor) = one_child_each(&s);
    let p = run(&s, &["pending", "--in", "coord"]);
    assert_eq!(
        listed(&p),
        sorted(&[&via_run, &via_anchor]),
        "one child hangs off the run and one off its anchor, and a listing at the run doesn't reach it: {p}"
    );
    assert_eq!(p["listing"], json!("complete"), "{p}");
    assert_eq!(p["in"], json!("coord"), "{p}");
    assert_eq!(p["at"], json!("anchor-one"), "{p}");
    assert_eq!(p["anchor"], json!("anchor-one"), "{p}");
    assert_eq!(p["also_at"], Value::Null, "{p}");
    assert_eq!(positions(&s), vec!["anchor-one"], "one combined read");
    assert!(s.writes().is_empty());
}

#[test]
fn render_for_the_owner_at_a_run_presents_what_hangs_off_its_anchor_too() {
    let s = Standin::new();
    let (via_run, via_anchor) = one_child_each(&s);
    let r = run(&s, &["render", "--person", "owner", "--in", "coord"]);
    let mut ids: Vec<String> = r["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|p| p["identities"].as_array().unwrap())
        .map(|i| i.as_str().unwrap().to_string())
        .collect();
    ids.sort();
    assert_eq!(ids, sorted(&[&via_run, &via_anchor]), "{r}");
    assert_eq!(r["listing"], json!("complete"), "{r}");
}

#[test]
fn a_run_held_by_several_anchors_is_listed_from_each_with_a_question_once() {
    // A second harness session that ticks the run adds a link of its own,
    // and what the first one dispatched stays below the first anchor.
    let s = Standin::new();
    s.fleet_koto();
    held(&s, &["anchor-one", "anchor-two"]);
    let (shared, a) = asked(&s, "viarun", "000000000001");
    let (first, b) = asked(&s, "viaanchor", "000000000002");
    let (second, c) = asked(&s, "later", "000000000003");
    s.fleet(Some("anchor-one"), &[a.clone(), b], &[]);
    s.fleet(Some("anchor-two"), &[a, c], &[]);
    let out = s
        .cmd(&["pending", "--in", "coord"])
        .env("CLAUDE_CODE_SESSION_ID", "two")
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(listed(&p), sorted(&[&shared, &first, &second]), "{p}");
    assert_eq!(p["listing"], json!("complete"), "{p}");
    // The caller's own anchor is the position.
    assert_eq!(p["at"], json!("anchor-two"), "{p}");
    assert_eq!(p["also_at"], json!(["anchor-one"]), "{p}");
    assert_eq!(positions(&s), vec!["anchor-one", "anchor-two"]);
}

#[test]
fn an_anchor_tree_that_is_not_read_leaves_the_listing_partial() {
    let s = Standin::new();
    s.fleet_koto();
    held(&s, &["anchor-one", "anchor-two"]);
    let (shared, a) = asked(&s, "viarun", "000000000001");
    s.fleet(Some("anchor-one"), &[a], &[]);
    s.write("fail", "decisions open --person owner --at anchor-two\n");
    let p = run(&s, &["pending", "--in", "coord"]);
    assert_eq!(listed(&p), vec![shared], "{p}");
    assert_eq!(p["listing"], json!("partial"), "{p}");
    let part = p["tree_unread"][0]["part"].as_str().unwrap();
    assert!(part.contains("anchor-two"), "{p}");
}

#[test]
fn an_anchor_lookup_that_fails_lists_the_run_and_says_partial() {
    for (file, line) in [
        ("fail", "session hierarchy\n"),
        ("sleep", "session hierarchy\n"),
    ] {
        let s = Standin::new();
        let (via_run, _) = one_child_each(&s);
        s.write(file, line);
        let p = run(&s, &["pending", "--in", "coord"]);
        assert_eq!(p["at"], json!("coord"), "{file}: {p}");
        assert_eq!(listed(&p), vec![via_run.clone()], "{file}: {p}");
        assert_eq!(p["listing"], json!("partial"), "{file}: {p}");
        let part = p["tree_unread"][0]["part"].as_str().unwrap();
        assert!(part.contains("coord's anchor"), "{file}: {p}");
    }
}

#[test]
fn an_explicit_at_is_the_position_and_looks_no_anchor_up() {
    let s = Standin::new();
    let (via_run, _) = one_child_each(&s);
    let p = run(&s, &["pending", "--in", "coord", "--at", "coord"]);
    assert_eq!(listed(&p), vec![via_run], "{p}");
    assert_eq!(p["at"], json!("coord"), "{p}");
    assert_eq!(p["listing"], json!("complete"), "{p}");
    assert!(
        !s.log().iter().any(|l| l.starts_with("session hierarchy")),
        "{:?}",
        s.log()
    );
}
