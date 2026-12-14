//! The question lifecycle commands against the koto stand-in, where real
//! koto can't show the case cheaply: a koto older than shirabe's minimum, and
//! the duplicate-key check of `raise --key` failing closed when one of its
//! reads fails. The cases real koto shows are in
//! skills/pending/scripts/question-lifecycle_engine_test.sh.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

/// The calls that write: a raise's record and content, and an adoption's
/// link.
fn writes(s: &Standin) -> Vec<String> {
    s.log()
        .into_iter()
        .filter(|l| {
            l.starts_with("decisions record")
                || l.starts_with("decisions content write")
                || l.starts_with("session link")
        })
        .collect()
}

fn raise_key(s: &Standin) -> assert_cmd::Command {
    undecided_attempt(s, "solo");
    let path = s.file("content.json", serde_json::to_vec(&good()).unwrap());
    s.cmd(&[
        "raise",
        "--in",
        "solo",
        "--content",
        &path,
        "--attempt",
        "000000000001",
        "--key",
        "unit-9/store",
    ])
}

fn failed(c: &mut assert_cmd::Command, code: i32) -> Value {
    let out = c.assert().code(code).get_output().clone();
    json(&out.stdout)
}

#[test]
fn an_older_koto_is_refused_naming_the_version_for_raise_key_and_adopt() {
    let s = Standin::new();
    s.write("version", "0.47.0");
    let j = failed(&mut raise_key(&s), 3);
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("0.47.0") && msg.contains("0.48.0"), "{msg}");

    let j = failed(&mut s.cmd(&["adopt", "stray", "--under", "top"]), 3);
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("0.47.0") && msg.contains("0.48.0"), "{msg}");

    // `koto version` is the only call either made.
    assert!(
        s.log().iter().all(|l| l.starts_with("version")),
        "{:?}",
        s.log()
    );
}

#[test]
fn an_older_koto_is_refused_naming_the_version_for_moot_on_intent_and_a_cross_machine_answer() {
    let s = Standin::new();
    s.write("version", "0.47.0");
    let cases: [&[&str]; 3] = [
        &[
            "withdraw",
            "sid-solo/000000000001",
            "--in",
            "solo",
            "--moot",
            "--reason",
            "the work moved",
        ],
        &[
            "settle",
            "sid-solo/000000000001",
            "--in",
            "solo",
            "--on-intent",
            "--words",
            "go with the store",
            "--source-link",
            "https://example.invalid/said",
        ],
        &["answer", "sid-solo/000000000001", "--in", "solo"],
    ];
    for args in cases {
        let j = failed(&mut s.cmd(args), 3);
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(
            msg.contains("0.47.0") && msg.contains("0.48.0"),
            "{args:?}: {msg}"
        );
    }
    // `koto version` is the only call any of them made: nothing was read
    // past it and nothing was written.
    assert!(
        s.log().iter().all(|l| l.starts_with("version")),
        "{:?}",
        s.log()
    );
    assert!(writes(&s).is_empty(), "{:?}", writes(&s));
}

#[test]
fn raise_key_is_refused_when_the_combined_read_fails() {
    let s = Standin::new();
    s.fleet_koto();
    s.write(
        "fail",
        "decisions open --person|store_locked|the store is locked by another process\n",
    );
    let j = failed(&mut raise_key(&s), 1);
    assert_eq!(j["error"]["field"], json!("key"), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(
        msg.contains("combined read at solo") && msg.contains("store is locked"),
        "{msg}"
    );
    assert!(msg.contains("nothing was recorded"), "{msg}");
    assert!(writes(&s).is_empty(), "{:?}", writes(&s));
}

#[test]
fn raise_key_is_refused_when_the_combined_read_leaves_part_of_the_tree_unread() {
    let s = Standin::new();
    s.fleet_koto();
    s.write(
        "open-fleet.json",
        json!({"v": 1, "items": [], "unread": ["host-b/anchor-far"]}).to_string(),
    );
    let j = failed(&mut raise_key(&s), 1);
    assert_eq!(j["error"]["field"], json!("key"), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("couldn't reach host-b/anchor-far"), "{msg}");
    assert!(msg.contains("nothing was recorded"), "{msg}");
    assert!(writes(&s).is_empty(), "{:?}", writes(&s));
}

#[test]
fn raise_key_is_refused_when_a_history_read_in_the_check_fails() {
    let s = Standin::new();
    s.fleet_koto();
    // The local listing at the root names one open question, whose history
    // koto won't give.
    s.write(
        "open-at/solo",
        json!({"v": 1, "items": [{"identity": "sid-peer/000000000007"}]}).to_string(),
    );
    s.write(
        "fail",
        "decisions history sid-peer/000000000007|store_locked|the store is locked by another process\n",
    );
    let j = failed(&mut raise_key(&s), 1);
    assert_eq!(j["error"]["field"], json!("key"), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(
        msg.contains("the history of sid-peer/000000000007") && msg.contains("store is locked"),
        "{msg}"
    );
    assert!(writes(&s).is_empty(), "{:?}", writes(&s));
}

#[test]
fn raise_key_records_when_every_read_of_the_check_answers() {
    let s = Standin::new();
    s.fleet_koto();
    let out = raise_key(&s).assert().success().get_output().clone();
    assert!(json(&out.stdout)["identity"].is_string());
    assert!(
        s.rawlog()
            .iter()
            .any(|l| l.starts_with("decisions record") && l.contains("--subject=key=unit-9/store")),
        "{:?}",
        s.rawlog()
    );
}
