//! The question lifecycle commands against the koto stand-in, where real
//! koto can't show the case cheaply: a koto older than shirabe's minimum, a
//! close whose reply doesn't say whether it counts, and the duplicate-key
//! check of `raise --key` when one of its reads is partial or fails. The
//! cases real koto shows are in
//! skills/pending/scripts/question-lifecycle_engine_test.sh, and a close it
//! stores without counting in the `kept` group of pending_test.sh beside it.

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
fn an_older_koto_is_refused_naming_the_version_for_raise_key() {
    // adopt's version refusal is in question_session.rs, which can give it
    // the owner-typed turn it needs before it reads anything.
    let s = Standin::new();
    s.write("version", "0.47.0");
    let j = failed(&mut raise_key(&s), 3);
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("0.47.0") && msg.contains("0.65.0"), "{msg}");

    // `koto version` is the only call it made.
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
            msg.contains("0.47.0") && msg.contains("0.65.0"),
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

/// koto stores a close it doesn't count, so exit 0 from koto alone doesn't
/// close the question: `counts` in its reply says whether it did.
#[test]
fn a_close_is_done_only_when_koto_counts_it() {
    let settle = [
        "settle",
        "sid-solo/000000000001",
        "--in",
        "solo",
        "--on-intent",
        "--words",
        "go with the store",
        "--source-link",
        "https://example.invalid/said",
    ];
    let moot = [
        "withdraw",
        "sid-solo/000000000001",
        "--in",
        "solo",
        "--moot",
        "--reason",
        "the work moved",
    ];
    // Whose close koto takes, and what the caller can do about it.
    let cases = [
        (
            &settle[..],
            "settled-on-intent",
            [
                "the root of the question's tree as it was",
                "the owner answers it themselves",
            ],
        ),
        (
            &moot[..],
            "moot",
            [
                "one of its dispatchers as they were",
                "Withdraw it from one of those",
            ],
        ),
    ];
    for (args, outcome, says) in cases {
        let s = Standin::new();
        s.serve("solo", "000000000001", &stored_of(&good()), "");
        let out = s.cmd(args).assert().success().get_output().clone();
        assert_eq!(json(&out.stdout)["outcome"], json!(outcome));

        s.write("counts", "false");
        let j = failed(&mut s.cmd(args), 5);
        assert!(j.get("outcome").is_none(), "{outcome}: {j}");
        let e = &j["error"];
        assert_eq!(e["code"], json!("not_counted"), "{outcome}: {j}");
        assert_eq!(e["reason"], json!("writer_not_allowed"), "{outcome}: {j}");
        assert_eq!(e["identity"], json!("sid-solo/000000000001"), "{j}");
        let msg = e["message"].as_str().unwrap();
        for part in ["still open", "writer_not_allowed"].iter().chain(&says) {
            assert!(msg.contains(part), "{outcome}: {part}: {msg}");
        }
        assert!(
            e["entry"].as_str().is_some_and(|e| e.starts_with("solo:")),
            "{outcome}: {j}"
        );

        s.write("counts", "none");
        let j = failed(&mut s.cmd(args), 7);
        assert!(j.get("outcome").is_none(), "{outcome}: {j}");
        assert_eq!(j["error"]["code"], json!("count_unread"), "{outcome}: {j}");
    }
}

/// This machine's open questions at the root, as koto prints them
/// (`questions`), one of them holding the key being raised.
fn key_open_here(s: &Standin) -> String {
    let identity = s.serve("peer", "000000000007", &stored_of(&good()), "");
    let path = format!("history/{}", identity.replace('/', "_"));
    let mut h: Value = serde_json::from_slice(&std::fs::read(s.data.join(&path)).unwrap()).unwrap();
    h["question"]["key"] = json!("unit-9/store");
    s.write(&path, h.to_string());
    s.write(
        "open-at/solo",
        json!({"v": 1, "at": "solo", "questions": [{"identity": identity}]}).to_string(),
    );
    identity
}

/// Leave the combined read partial, refused or stopped at its cap.
const TREE_UNREAD: [&str; 3] = ["partial", "refused", "stopped"];

fn leave_tree_unread(s: &Standin, how: &str) {
    match how {
        "partial" => s.fleet(
            None,
            &[],
            &[json!({"machine": "host-b", "part": "session leaf-b", "reason": "timed out"})],
        ),
        "refused" => s.write(
            "fail",
            "decisions open --person|store_locked|the store is locked by another process\n",
        ),
        _ => s.write("sleep", "decisions open --person\n"),
    }
}

fn raise_key_capped(s: &Standin) -> assert_cmd::Command {
    let mut c = raise_key(s);
    c.env("SHIRABE_KOTO_READ_TIMEOUT", "2");
    c
}

fn assert_key_open(j: &Value, identity: &str) {
    assert_eq!(j["error"]["field"], json!("key"), "{j}");
    assert_eq!(j["error"]["open"], json!(identity), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("already open in this tree"), "{msg}");
}

#[test]
fn raise_key_is_refused_when_only_the_local_listing_holds_the_key() {
    let s = Standin::new();
    s.fleet_koto();
    let identity = key_open_here(&s);
    assert_key_open(&failed(&mut raise_key(&s), 1), &identity);
    assert!(writes(&s).is_empty(), "{:?}", writes(&s));
}

#[test]
fn raise_key_with_the_tree_unread_is_refused_when_this_machine_holds_the_key() {
    for how in TREE_UNREAD {
        let s = Standin::new();
        s.fleet_koto();
        let identity = key_open_here(&s);
        leave_tree_unread(&s, how);
        assert_key_open(&failed(&mut raise_key_capped(&s), 1), &identity);
        assert!(writes(&s).is_empty(), "{how}: {:?}", writes(&s));
    }
}

#[test]
fn raise_key_with_the_tree_unread_records_and_says_what_it_could_not_check() {
    for (how, why) in TREE_UNREAD
        .into_iter()
        .zip(["host-b", "store is locked", "2-second cap"])
    {
        let s = Standin::new();
        s.fleet_koto();
        leave_tree_unread(&s, how);
        let out = raise_key_capped(&s).assert().success().get_output().clone();
        let j = json(&out.stdout);
        let words = j["key_unchecked"].as_str().unwrap_or_default();
        assert!(
            words.contains("unit-9/store") && words.contains(why),
            "{how}: {j}"
        );
        // The question was recorded, so nothing says answers must wait, or
        // to run a command again that would now be refused.
        assert!(!words.contains("answers can't be taken"), "{how}: {j}");
        assert!(!words.contains("run the command again"), "{how}: {j}");
        assert!(
            writes(&s).iter().any(|l| l.starts_with("decisions record")),
            "{how}: {:?}",
            writes(&s)
        );
    }
}

#[test]
fn raise_key_is_refused_when_the_local_listing_fails() {
    for how in [None, Some("partial")] {
        let s = Standin::new();
        s.fleet_koto();
        if let Some(how) = how {
            leave_tree_unread(&s, how);
        }
        s.write(
            "fail",
            "decisions open --at|store_locked|the store is locked by another process\n",
        );
        let j = failed(&mut raise_key(&s), 1);
        assert_eq!(j["error"]["field"], json!("key"), "{j}");
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(
            msg.contains("the open questions at solo") && msg.contains("nothing was recorded"),
            "{msg}"
        );
        assert!(writes(&s).is_empty(), "{:?}", writes(&s));
    }
}

// A listing in a form this check doesn't know says nothing about the key.
#[test]
fn raise_key_is_refused_when_the_local_listing_has_no_questions_list() {
    let s = Standin::new();
    s.fleet_koto();
    s.write(
        "open-at/solo",
        json!({"v": 1, "at": "solo", "items": []}).to_string(),
    );
    let j = failed(&mut raise_key(&s), 1);
    assert_eq!(j["error"]["field"], json!("key"), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("no `questions` list"), "{msg}");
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
        json!({"v": 1, "at": "solo", "questions": [{"identity": "sid-peer/000000000007"}]})
            .to_string(),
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
    let j = json(&out.stdout);
    assert!(j["identity"].is_string(), "{j}");
    assert!(j.get("key_unchecked").is_none(), "{j}");
    assert!(
        s.rawlog()
            .iter()
            .any(|l| l.starts_with("decisions record") && l.contains("--subject=key=unit-9/store")),
        "{:?}",
        s.rawlog()
    );
}
