//! `shirabe question pending` at a run a `/coordinate` carry opened, against
//! the koto stand-in (shirabe#2803). koto's combined read covers only the
//! position's own tree, and a worker the carried run dispatched sits in the
//! carried run's tree, so the listing also reads the tree of each run the
//! position was carried from: the run its `coord/predecessor` names, when
//! that run's `coord/carried-by` names the position back. The same case
//! against the real koto runs in
//! skills/coordinate/scripts/question-ladder_engine_test.sh.

mod question_support;

use question_support::*;
use serde_json::{json, Map, Value};

fn element(identity: &str, session: &str, addressee: &str) -> Value {
    item(identity, session, "this-host", addressee)
}

/// `to` carried `from`: the keys coordinate-open.sh writes on both runs.
fn carried(s: &Standin, from: &str, to: &str) {
    s.write(&format!("context/{to}/coord/predecessor"), from);
    s.write(&format!("context/{from}/coord/carried-by"), to);
}

/// A stand-in serving a worker's question, raised below `under` and waiting
/// on `waits_on`, in `under`'s tree only; every other position's tree is
/// empty.
fn worker_question(under: &str, waits_on: &str) -> (Standin, String) {
    let s = Standin::new();
    s.fleet_koto();
    let q = s.serve("worker", "000000000001", &stored_of(&good()), "");
    s.fleet(None, &[], &[]);
    s.fleet(Some(under), &[element(&q, "worker", waits_on)], &[]);
    (s, q)
}

fn pending(s: &Standin, at: &str) -> Value {
    let out = s
        .cmd(&["pending", "--in", at])
        .assert()
        .success()
        .get_output()
        .clone();
    json(&out.stdout)
}

fn listed(p: &Value, q: &str) -> usize {
    p["questions"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|i| i["identity"] == json!(q))
        .count()
}

/// Whether the listing made koto's combined read from `position`.
fn read_tree_of(s: &Standin, position: &str) -> bool {
    s.log()
        .iter()
        .any(|l| l.starts_with("decisions open") && l.contains(&format!(" --at {position} ")))
}

#[test]
fn the_run_that_carried_a_coordinator_lists_its_workers_question() {
    let (s, q) = worker_question("manager", "session:manager2");
    carried(&s, "manager", "manager2");
    let p = pending(&s, "manager2");
    assert_eq!(listed(&p, &q), 1, "{p}");
}

#[test]
fn a_chain_of_carries_is_read_back_to_the_first_run() {
    let (s, q) = worker_question("manager", "session:manager3");
    carried(&s, "manager", "manager2");
    carried(&s, "manager2", "manager3");
    let p = pending(&s, "manager3");
    assert_eq!(listed(&p, &q), 1, "{p}");
}

#[test]
fn a_question_for_the_owner_below_a_run_that_was_carried_is_listed() {
    // koto's read at the new run doesn't reach the carried run's tree, so a
    // question there that still waits on the owner is in no other list the
    // new run makes.
    let (s, q) = worker_question("manager", "person:owner");
    carried(&s, "manager", "manager2");
    let p = pending(&s, "manager2");
    assert_eq!(listed(&p, &q), 1, "{p}");
    // One that waits on some other session is still not this run's.
    let (s, q) = worker_question("manager", "session:other");
    carried(&s, "manager", "manager2");
    let p = pending(&s, "manager2");
    assert_eq!(listed(&p, &q), 0, "{p}");
}

#[test]
fn a_question_for_the_owner_below_a_superseded_run_is_not_added() {
    // koto's own chain names this earlier run, so what it lists for the
    // owner is koto's to place: only what waits on the session is added.
    let (s, q) = worker_question("boss", "person:owner");
    superseded(&s, "boss", "boss2");
    let p = pending(&s, "boss2");
    assert_eq!(listed(&p, &q), 0, "{p}");
    assert!(read_tree_of(&s, "boss"), "{:?}", s.log());
}

#[test]
fn a_predecessor_that_does_not_name_the_run_back_is_not_read() {
    // A later run whose coord/predecessor names an earlier one it didn't
    // carry (a run started from a brief naming it): the earlier tree isn't
    // read, so nothing from it is listed.
    let (s, q) = worker_question("manager", "session:manager2");
    s.write("context/manager2/coord/predecessor", "manager");
    let p = pending(&s, "manager2");
    assert_eq!(listed(&p, &q), 0, "{p}");
    assert!(!read_tree_of(&s, "manager"), "{:?}", s.log());
    // Nor when the earlier run names some other run as its carrier.
    let (s, q) = worker_question("manager", "session:manager2");
    s.write("context/manager2/coord/predecessor", "manager");
    s.write("context/manager/coord/carried-by", "manager9");
    let p = pending(&s, "manager2");
    assert_eq!(listed(&p, &q), 0, "{p}");
    assert!(!read_tree_of(&s, "manager"), "{:?}", s.log());
}

#[test]
fn a_carry_key_read_that_fails_drops_only_that_earlier_tree() {
    // The listing still succeeds and lists what the run's own tree holds.
    let s = Standin::new();
    s.fleet_koto();
    let own = s.serve("crew", "000000000001", &stored_of(&good()), "");
    let below = s.serve("worker", "000000000001", &stored_of(&good()), "");
    s.fleet(None, &[], &[]);
    s.fleet(
        Some("manager2"),
        &[element(&own, "crew", "session:manager2")],
        &[],
    );
    s.fleet(
        Some("manager"),
        &[element(&below, "worker", "session:manager2")],
        &[],
    );
    carried(&s, "manager", "manager2");
    s.write("fail", "context get|io_error|disk read failed\n");
    let p = pending(&s, "manager2");
    assert_eq!(listed(&p, &own), 1, "{p}");
    assert_eq!(listed(&p, &below), 0, "{p}");
}

#[test]
fn a_run_nothing_carried_costs_one_list_of_its_keys() {
    // The list, not the key: koto notes each read of a key in the run's own
    // folder, and a listing leaves no trace in a run that was never carried.
    let (s, _) = worker_question("manager", "session:manager");
    let _ = pending(&s, "manager");
    let reads: Vec<String> = s
        .log()
        .into_iter()
        .filter(|l| l.starts_with("context "))
        .collect();
    assert_eq!(reads, vec!["context list manager".to_string()]);
}

#[test]
fn a_cycle_of_carry_keys_ends_the_collection() {
    // manager2 and manager each name the other as both predecessor and
    // carrier: manager is read once, and the listing ends.
    let (s, q) = worker_question("manager", "session:manager2");
    carried(&s, "manager", "manager2");
    carried(&s, "manager2", "manager");
    let p = pending(&s, "manager2");
    assert_eq!(listed(&p, &q), 1, "{p}");
    let reads = s
        .log()
        .iter()
        .filter(|l| l.starts_with("decisions open") && l.contains(" --at manager "))
        .count();
    assert_eq!(reads, 1, "{:?}", s.log());
}

#[test]
fn a_long_chain_of_carries_names_the_runs_it_did_not_read() {
    let (s, _) = worker_question("m0", "session:m5");
    for i in 0..5 {
        carried(&s, &format!("m{i}"), &format!("m{}", i + 1));
    }
    let p = pending(&s, "m5");
    assert!(
        p["tree_unread"]
            .as_array()
            .unwrap()
            .iter()
            .any(|u| u["part"] == json!("earlier runs of m5 from m1 back, past the nearest 3")),
        "{p}"
    );
    assert!(!read_tree_of(&s, "m1"), "{:?}", s.log());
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

#[test]
fn a_takeover_of_a_carried_run_reads_the_nearest_three_and_names_the_rest() {
    // boss2 took over boss through koto's fence; boss was carried from c1,
    // c1 from c0, c0 from cz. The nearest three earlier runs are boss, c1
    // and c0, nearest first; cz is left out and named. A worker's question
    // sits in each tree: the three read are listed, cz's is not.
    let s = Standin::new();
    s.fleet_koto();
    s.fleet(None, &[], &[]);
    let mut q = Vec::new();
    for (i, run) in ["boss", "c1", "c0", "cz"].iter().enumerate() {
        let w = format!("worker{i}");
        let id = s.serve(&w, "000000000001", &stored_of(&good()), "");
        s.fleet(Some(run), &[element(&id, &w, "session:boss2")], &[]);
        q.push(id);
    }
    superseded(&s, "boss", "boss2");
    carried(&s, "c1", "boss");
    carried(&s, "c0", "c1");
    carried(&s, "cz", "c0");
    let p = pending(&s, "boss2");
    for id in &q[..3] {
        assert_eq!(listed(&p, id), 1, "{p}");
    }
    assert_eq!(listed(&p, &q[3]), 0, "{p}");
    let reads: Vec<String> = s
        .log()
        .iter()
        .filter(|l| l.starts_with("decisions open"))
        .filter_map(|l| {
            l.split(" --at ")
                .nth(1)?
                .split(' ')
                .next()
                .map(str::to_string)
        })
        .collect();
    assert_eq!(reads, ["boss2", "boss", "c1", "c0"], "{:?}", s.log());
    assert!(
        p["tree_unread"]
            .as_array()
            .unwrap()
            .iter()
            .any(|u| u["part"] == json!("earlier runs of boss2 from cz back, past the nearest 3")),
        "{p}"
    );
}

/// `stored`, raised by `worker` and waiting on `waits_on`, as `pending` lists
/// it at `manager`: its groups, the group it is in, and its element.
fn listed_with(stored: &[u8], waits_on: &str, group: &str) -> (Value, Map<String, Value>) {
    let s = Standin::new();
    s.fleet_koto();
    let q = s.serve("worker", "000000000001", stored, "");
    s.fleet(None, &[element(&q, "worker", waits_on)], &[]);
    let p = pending(&s, "manager");
    (
        p["groups"].clone(),
        p[group][0].as_object().expect(group).clone(),
    )
}

/// List `plain` with all four declared keys and with each alone, and require
/// the element of `plain` with nothing but `declares` and its names in
/// `untrusted` added.
fn declares_and_nothing_else(plain: &[u8], waits_on: &str, group: &str) {
    let (groups, bare) = listed_with(plain, waits_on, group);
    assert!(!bare.contains_key("declares"), "{bare:?}");
    let mut cases: Vec<Vec<(&str, &str)>> = vec![DECLARED_KEYS.to_vec()];
    cases.extend(DECLARED_KEYS.iter().map(|k| vec![*k]));
    for keys in cases {
        let (g, mut entry) = listed_with(&stored_with(plain, &keys), waits_on, group);
        assert_eq!(g, groups);
        let mut want = Map::new();
        let mut named: Vec<Value> = Vec::new();
        for (key, value) in &keys {
            let mut value: Value = serde_json::from_str(value).unwrap();
            // Free text is made safe to print and named as data, by its path;
            // a value from a closed list isn't.
            if *key == "matter" {
                value["states"] = json!("The \\*host\\* refused the merge.");
                value["refusal"] = json!("merge denied: \\*owner\\* only");
                named.push(json!("declares.matter.states"));
                named.push(json!("declares.matter.refusal"));
            }
            if *key == "unit" {
                named.push(json!("declares.unit"));
            }
            want.insert(key.to_string(), value);
        }
        assert_eq!(entry.remove("declares"), Some(Value::Object(want)));
        let mut untrusted = entry.remove("untrusted").unwrap();
        let untrusted = untrusted.as_array_mut().unwrap();
        let before = bare["untrusted"].as_array().unwrap();
        assert!(before.iter().all(|f| untrusted.contains(f)));
        untrusted.retain(|f| !before.contains(f));
        assert_eq!(*untrusted, named);
        // Nothing else differs.
        let mut rest = bare.clone();
        rest.remove("untrusted");
        assert_eq!(entry, rest);
    }
}

#[test]
fn a_question_that_says_what_it_asks_for_is_listed_in_the_same_group_with_its_keys() {
    let plain = stored_of(&good());
    for waits_on in ["person:owner", "session:manager", "session:other"] {
        declares_and_nothing_else(&plain, waits_on, "questions");
    }
}

/// Two needs of one kind can ask the same question, so the listing gives what
/// each asks for, made safe to print and named as another session's text.
#[test]
fn a_need_is_listed_with_what_it_needs_and_a_question_without() {
    let names = |e: &Map<String, Value>| e["untrusted"].as_array().unwrap().clone();
    let (_, question) = listed_with(&stored_of(&good()), "person:owner", "questions");
    assert!(!question.contains_key("needed"), "{question:?}");
    assert!(!names(&question).contains(&json!("needed")));

    let mut need = good();
    let o = need.as_object_mut().unwrap();
    o.insert("need".into(), json!("reserved-step"));
    o.insert("needed".into(), json!("host /srv/ws/instance-9, *now*"));
    let (_, need) = listed_with(&stored_of(&need), "person:owner", "needs");
    assert_eq!(need["needed"], json!(r"host /srv/ws/instance-9, \*now\*"));
    assert!(names(&need).contains(&json!("needed")), "{need:?}");
}

/// A need that names a check has an `asks` of its own, what the check looks
/// at, which the declared one neither replaces nor stands in for.
#[test]
fn a_need_that_says_what_it_asks_for_keeps_what_its_check_looks_at() {
    let mut need = good();
    let o = need.as_object_mut().unwrap();
    o.insert("need".into(), json!("reserved-step"));
    o.insert("needed".into(), json!("Merge it."));
    o.insert(
        "label".into(),
        json!("reserved-step merge https://github.com/o/r/pull/12"),
    );
    let plain = stored_of(&need);
    let (_, bare) = listed_with(&plain, "person:owner", "needs");
    assert_eq!(bare["check"], json!("pull-request-merged"));
    assert_eq!(bare["asks"], json!("whether o/r#12 is merged"));
    declares_and_nothing_else(&plain, "person:owner", "needs");
}
