//! `shirabe question pending` and `answer` against the koto stand-in: the
//! listing's merge and order, that it only reads, and what `answer` takes and
//! refuses. The answers koto verifies against a harness record run in
//! scripts/question-commands_test.sh against the real koto.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

/// The combined read lists `identity`, raised by `session`, waiting on
/// `addressee`: served for every position.
fn element(identity: &str, session: &str, addressee: &str) -> Value {
    item(identity, session, "this-host", addressee)
}

/// A stand-in giving the combined read, serving `items` for every position.
fn fleet_with(items: &[Value]) -> Standin {
    let s = Standin::new();
    s.fleet_koto();
    s.fleet(None, items, &[]);
    s
}

#[test]
fn pending_with_neither_flag_lists_the_tree_with_one_open_call() {
    let s = Standin::new();
    s.fleet_koto();
    let a = s.serve("worker", "000000000001", &stored_of(&good()), "");
    let mut v = good();
    v["standing"] = json!(true);
    let b = s.serve("manager", "000000000001", &stored_of(&v), "");
    // `a` was raised in worker below manager and waits on the owner.
    s.fleet(
        None,
        &[
            element(&a, "worker", "person:owner"),
            element(&b, "manager", "session:manager"),
        ],
        &[],
    );
    let out = s
        .cmd(&["pending", "--in", "manager"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    let qs = p["questions"].as_array().unwrap();
    assert_eq!(qs.len(), 2);
    let qa = qs.iter().find(|q| q["identity"] == json!(a)).unwrap();
    assert_eq!(qa["relation"], json!("below"));
    assert_eq!(qa["below"], json!(true));
    assert_eq!(qa["addressee"], json!("person:owner"));
    assert_eq!(qa["for_owner"], json!(true));
    assert_eq!(qa["waiting"], json!(2));
    assert_eq!(qa["label"], json!("build cache store"));
    assert_eq!(
        qa["question"],
        json!("Which store should the build cache use?")
    );
    for k in [
        "session",
        "need",
        "age_seconds",
        "recipient",
        "standing",
        "unlinked",
        "depends_on",
    ] {
        assert!(qa.get(k).is_some(), "{k}");
    }
    let qb = qs.iter().find(|q| q["identity"] == json!(b)).unwrap();
    assert_eq!(qb["standing"], json!(true));

    let log = s.log();
    assert_eq!(
        log.iter()
            .filter(|l| l.starts_with("decisions open"))
            .collect::<Vec<_>>(),
        vec!["decisions open --person owner --at manager --format v1"]
    );
    assert!(s.writes().is_empty(), "pending wrote: {:?}", s.writes());
}

#[test]
fn pending_flags_a_question_addressed_to_another_person() {
    let s = fleet_with(&[element("sid-x/000000000001", "x", "person:alex")]);
    s.write("history/sid-x_000000000001", r#"{"v":1,"raiser":{"name":"x","id":"sid-x"},"question":{"id":"000000000001","label":"other"},"open":true,"answer":null,"entries":[]}"#);
    let out = s
        .cmd(&["pending", "--in", "x", "--at", "x"])
        .assert()
        .success()
        .get_output()
        .clone();
    let q = &json(&out.stdout)["questions"][0];
    assert_eq!(q["other_person"], json!(true));
    assert_eq!(q["stored"], json!(false));
}

#[test]
fn pending_refuses_a_person_other_than_owner() {
    let s = Standin::new();
    s.cmd(&["pending", "--in", "x", "--person", "alex"])
        .assert()
        .code(1);
}

#[test]
fn pending_reads_the_owner_precedent_once_and_marks_no_error() {
    let s = fleet_with(&[]);
    let out = s
        .cmd(&["pending", "--in", "manager"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["unseen"], json!([]));
    assert_eq!(p["unseen_error"], Value::Null);
    assert_eq!(
        s.log()
            .iter()
            .filter(|l| l.starts_with("decisions precedent"))
            .count(),
        1
    );
}

#[test]
fn pending_lists_an_answer_given_through_an_app_as_unseen_and_says_which() {
    let s = fleet_with(&[]);
    s.write(
        "precedent.json",
        r#"{"v":1,"person":"owner","chain":"manager","answers":[{"below":true,"cited":false,"id":"000000000003","identity":"sid-w3/000000000002","label":"cache","reading":"program","program":"desk-app","settled_by":"person-program","session":"w1","text":"SQLite"}]}"#,
    );
    let out = s
        .cmd(&["pending", "--in", "manager"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    let u = &p["unseen"][0];
    assert_eq!(u["reading"], json!("program"), "{p}");
    assert_eq!(u["program"], json!("desk-app"), "{p}");
    assert_eq!(u["answer"], json!("w1:000000000003"), "{p}");
}

#[test]
fn an_apps_name_goes_through_the_text_check_wherever_pending_prints_it() {
    let s = fleet_with(&[]);
    s.write(
        "precedent.json",
        r#"{"v":1,"person":"owner","chain":"manager","answers":[{"below":true,"cited":false,"decider":{"kind":"person","handle":"owner","program":"desk*app"},"id":"000000000003","identity":"sid-w3/000000000002","label":"cache","reading":"program","program":"desk*app","settled_by":"person-program","session":"w1","text":"SQLite"}]}"#,
    );
    let out = s
        .cmd(&["pending", "--in", "manager"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    let a = &p["answered"][0]["answer"];
    assert_eq!(a["program"], json!("desk\\*app"), "{p}");
    assert_eq!(a["decider"]["program"], json!("desk\\*app"), "{p}");
    assert_eq!(p["unseen"][0]["program"], json!("desk\\*app"), "{p}");
}

#[test]
fn pending_degrades_with_a_marker_when_the_precedent_read_fails() {
    // The open questions still list; unseen is null, not an empty list, and
    // unseen_error carries koto's code. answered is null too, with the same
    // error: without the owner's answers it would read as complete.
    let s = fleet_with(&[element("sid-x/000000000001", "x", "session:x")]);
    s.write("history/sid-x_000000000001", r#"{"v":1,"raiser":{"name":"x","id":"sid-x"},"question":{"id":"000000000001","label":"other"},"open":true,"answer":null,"entries":[]}"#);
    s.write(
        "fail",
        "decisions precedent|koto_failed|the precedent read failed\n",
    );
    let out = s
        .cmd(&["pending", "--in", "x", "--at", "x"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["questions"].as_array().unwrap().len(), 1, "{p}");
    assert_eq!(p["unseen"], Value::Null, "{p}");
    assert_eq!(p["unseen_error"]["code"], json!("koto_failed"), "{p}");
    let msg = p["unseen_error"]["message"].as_str().unwrap();
    assert!(msg.contains("the precedent read failed"), "{msg}");
    assert_eq!(p["answered"], Value::Null, "{p}");
    assert_eq!(p["answered_error"], p["unseen_error"], "{p}");
    assert_eq!(p["listing"], json!("partial"), "{p}");
    assert_eq!(p["unread"], json!(["answered", "unseen"]), "{p}");
}

#[test]
fn pending_degrades_with_a_marker_when_the_provisional_read_fails() {
    // The open questions still list; provisional is null, not an empty
    // list, and provisional_error carries koto's code.
    let s = fleet_with(&[element("sid-x/000000000001", "x", "session:x")]);
    s.write("history/sid-x_000000000001", r#"{"v":1,"raiser":{"name":"x","id":"sid-x"},"question":{"id":"000000000001","label":"other"},"open":true,"answer":null,"entries":[]}"#);
    s.write(
        "fail",
        "decisions attempts|koto_failed|the attempts read failed\n",
    );
    let out = s
        .cmd(&["pending", "--in", "x", "--at", "x"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["questions"].as_array().unwrap().len(), 1, "{p}");
    assert_eq!(p["provisional"], Value::Null, "{p}");
    assert_eq!(p["provisional_error"]["code"], json!("koto_failed"), "{p}");
    let msg = p["provisional_error"]["message"].as_str().unwrap();
    assert!(msg.contains("the attempts read failed"), "{msg}");
    assert_eq!(p["unseen_error"], Value::Null, "{p}");
    assert_eq!(p["unread"], json!(["provisional"]), "{p}");
}

#[test]
fn question_usage_errors_exit_2() {
    let s = Standin::new();
    s.cmd(&["raise"]).assert().code(2);
    // `pending` alone is valid now that --in may be left off; an unknown flag
    // is still a usage error.
    s.cmd(&["pending", "--frobnicate"]).assert().code(2);
    s.cmd(&["frobnicate"]).assert().code(2);
    assert!(s.log().is_empty());
}

#[test]
fn answer_takes_no_answer_text() {
    let s = Standin::new();
    for flag in ["--text", "--answer"] {
        s.cmd(&[
            "answer",
            "sid-solo/000000000001",
            "--in",
            "manager",
            flag,
            "B",
        ])
        .assert()
        .code(2);
    }
    s.cmd(&[
        "answer",
        "sid-solo/000000000001",
        "--in",
        "manager",
        "--by",
        "person:alex",
    ])
    .assert()
    .code(2);
    s.cmd(&["answer", "sid-solo/000000000001", "--in", "manager"])
        .write_stdin("B\n")
        .assert()
        .code(2);
    assert!(s.writes().is_empty());
}

#[test]
fn answer_help_holds_no_option_for_text() {
    let s = Standin::new();
    let out = s
        .cmd(&["answer", "--help"])
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    let help = String::from_utf8(out).unwrap();
    let options: Vec<&str> = help
        .lines()
        .map(str::trim_start)
        .filter(|l| l.starts_with("--") || l.starts_with("-h"))
        .collect();
    let names: Vec<&str> = options
        .iter()
        .map(|l| l.split_whitespace().next().unwrap().trim_end_matches(','))
        .collect();
    // --option takes one of the question's labels and --words takes no
    // value: the owner's words are read from the turn they typed, never
    // given on the command line.
    assert_eq!(
        names,
        vec![
            "--in",
            "--call",
            "--position",
            "--unrelated-through",
            "--relayed",
            "--typed",
            "--option",
            "--words",
            "--typed-turn",
            "--read-timeout",
            "--call-timeout",
            "-h"
        ],
        "{help}"
    );
    // --read-timeout takes only a number of seconds.
    assert!(help.contains("--read-timeout <SECONDS>"), "{help}");
    assert!(help.contains("--option <LABEL>"), "{help}");
    assert!(
        help.lines()
            .any(|l| l.trim_start() == "--words" || l.trim_start().starts_with("--words ")),
        "{help}"
    );
}

#[test]
fn answer_in_an_unattended_session_records_nothing_and_calls_only_koto_version() {
    for (var, val) in [
        ("KOTO_RUN_MODE", "unattended"),
        ("CLAUDE_CODE_SESSION_ATTENDED", "0"),
    ] {
        // With no record to read, no person can be shown attending: the
        // same exit 9 and code `render` gives.
        let s = Standin::new();
        let out = s
            .cmd(&["answer", "sid-solo/000000000001", "--in", "solo"])
            .env(var, val)
            .assert()
            .code(9)
            .get_output()
            .clone();
        assert_eq!(json(&out.stdout)["error"]["code"], json!("no_person_turn"));
        assert_eq!(s.log(), vec!["version".to_string()], "{var}");
    }
    // A run mode koto reads as unknown goes on to koto's checks.
    let s = Standin::new();
    s.cmd(&["answer", "sid-solo/000000000001", "--in", "solo"])
        .env("KOTO_RUN_MODE", "unknown")
        .assert()
        .code(4);
    assert!(!s.log().is_empty());
}

#[test]
fn answer_with_a_non_default_config_dir_says_the_answer_cannot_be_verified() {
    let s = Standin::new();
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    let out = s
        .cmd(&["answer", "sid-solo/000000000001", "--in", "manager"])
        .env("CLAUDE_CONFIG_DIR", "/nonexistent")
        .env("CLAUDE_CODE_SESSION_ID", "harness-1")
        .assert()
        .code(4)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["check"], json!("record"));
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("cannot be verified") && msg.contains("still open"));
    assert!(s.writes().is_empty());
}

/// tsukumogami/shirabe#2601: naming the call used to skip these checks, and
/// the pick was stored with nothing to say when it was made or what the owner
/// typed since.
#[test]
fn a_named_call_with_no_record_to_place_it_is_refused() {
    let refused = |s: &Standin, sid: &str, config: Option<&str>, check: &str, why: &str| {
        let mut c = answer_cmd(s);
        c.env("CLAUDE_CODE_SESSION_ID", sid);
        if let Some(dir) = config {
            c.env("CLAUDE_CONFIG_DIR", dir);
        }
        let out = c.assert().code(4).get_output().clone();
        let j = json(&out.stdout);
        assert_eq!(j["error"]["code"], json!("prompt_unverified"), "{j}");
        assert_eq!(j["error"]["check"], json!(check), "{j}");
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(msg.contains("still open") && msg.contains(why), "{msg}");
        assert!(s.writes().is_empty(), "{:?}", s.writes());
    };
    let s = Standin::new();
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    refused(
        &s,
        "harness-1",
        Some("/nonexistent"),
        "record",
        "CLAUDE_CONFIG_DIR is set",
    );
    refused(&s, "", None, "call", "No harness session id");
    refused(
        &s,
        "no-such-harness-session-for-test",
        None,
        "record",
        "No record of this harness session",
    );
}

#[test]
fn answer_with_no_matching_call_exits_4_check_call_with_the_relayed_claim_message() {
    let s = Standin::new();
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    let out = s
        .cmd(&["answer", "sid-solo/000000000001", "--in", "manager"])
        .env("CLAUDE_CODE_SESSION_ID", "no-such-harness-session-for-test")
        .assert()
        .code(4)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["check"], json!("call"));
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(
        msg.contains("shirabe question settle")
            && msg.contains("closes no question")
            && msg.contains("grants nothing")
    );
    assert!(s.writes().is_empty());
}

#[test]
fn answer_passes_kotos_refusal_through_with_its_check() {
    let s = Standin::new();
    s.picked_in("harness-1");
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write(
        "fail",
        "decisions answer|prompt_unverified|the prompt pointer fails the 'question-text' check: the call's question differs\n",
    );
    let out = s
        .cmd(&[
            "answer",
            "sid-solo/000000000001",
            "--in",
            "manager",
            "--call",
            "toolu_1",
            "--position",
            "1",
        ])
        .env("CLAUDE_CODE_SESSION_ID", "harness-1")
        .assert()
        .code(4)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("prompt_unverified"));
    assert_eq!(j["error"]["check"], json!("question-text"));
    let call = s
        .log()
        .into_iter()
        .find(|l| l.starts_with("decisions answer"))
        .unwrap();
    assert_eq!(call, "decisions answer solo 000000000001 --in manager --by person:owner --prompt harness-1/toolu_1/1");
}

#[test]
fn answer_that_does_not_read_verified_exits_5_with_kotos_reading() {
    let s = Standin::new();
    s.picked_in("harness-1");
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write("show-answer.json", r#"{"v":1,"id":"000000000009","session":"manager","reading":"a remote session's answer","decision":{"text":"Postgres"}}"#);
    let out = s
        .cmd(&[
            "answer",
            "sid-solo/000000000001",
            "--in",
            "manager",
            "--call",
            "toolu_1",
            "--position",
            "2",
        ])
        .env("CLAUDE_CODE_SESSION_ID", "harness-1")
        .assert()
        .code(5)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["reading"], json!("a remote session's answer"));
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("remote session's answer") && msg.contains("no authority"));
    assert!(!msg.contains("owner's answer"));
}

#[test]
fn a_verified_answer_prints_kotos_reading() {
    let s = Standin::new();
    s.picked_in("harness-1");
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write("show-answer.json", r#"{"v":1,"id":"000000000009","session":"manager","reading":"verified","decision":{"text":"Postgres"}}"#);
    let out = s
        .cmd(&[
            "answer",
            "sid-solo/000000000001",
            "--in",
            "manager",
            "--call",
            "toolu_1",
            "--position",
            "1",
        ])
        .env("CLAUDE_CODE_SESSION_ID", "harness-1")
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["reading"], json!("verified"));
    assert_eq!(j["text"], json!("Postgres"));
}

#[test]
fn answer_to_an_identity_koto_does_not_hold_passes_decision_not_found() {
    let s = Standin::new();
    let out = s
        .cmd(&[
            "answer",
            "sid-none/000000000001",
            "--in",
            "manager",
            "--call",
            "c",
            "--position",
            "1",
        ])
        .assert()
        .code(4)
        .get_output()
        .clone();
    assert_eq!(
        json(&out.stdout)["error"]["code"],
        json!("decision_not_found")
    );
}

#[test]
fn a_reply_koto_refuses_leaves_the_question_open_and_names_kotos_code() {
    let s = Standin::new();
    let identity = s.serve("solo", "000000000001", &stored_of(&good()), "");
    let key = format!("history/{}", identity.replace('/', "_"));
    let before = std::fs::read(s.data.join(&key)).unwrap();
    s.write(
        "fail",
        "decisions answer|prompt_unverified|the question-prompt evidence fails the 'options' check\n",
    );
    let out = answer_cmd(&s).assert().code(4).get_output().clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("prompt_unverified"), "{j}");
    assert!(
        j["error"]["message"]
            .as_str()
            .unwrap()
            .contains("'options' check"),
        "{j}"
    );
    assert_eq!(std::fs::read(s.data.join(&key)).unwrap(), before);
    let h: Value = serde_json::from_slice(&before).unwrap();
    assert_eq!(h["open"], json!(true));
}

fn answer_cmd(s: &Standin) -> assert_cmd::Command {
    s.picked_in("harness-1");
    let mut c = s.cmd(&[
        "answer",
        "sid-solo/000000000001",
        "--in",
        "manager",
        "--call",
        "toolu_1",
        "--position",
        "1",
    ]);
    c.env("CLAUDE_CODE_SESSION_ID", "harness-1");
    c
}

#[test]
fn answer_checks_the_koto_minimum_before_the_run_mode() {
    for v in ["0.59.1", "0.64.0", "0.65.0-rc1"] {
        let s = Standin::new();
        s.write("version", v);
        let out = s
            .cmd(&["answer", "sid-solo/000000000001", "--in", "solo"])
            .env("KOTO_RUN_MODE", "unattended")
            .output()
            .unwrap();
        assert_eq!(out.status.code(), Some(3), "{v}");
        // Both versions, so the owner of an older koto knows what to install.
        let e = &json(&out.stdout)["error"];
        assert_eq!(e["code"], "koto_minimum", "{v}: {e}");
        let msg = e["message"].as_str().unwrap();
        let installed = v.trim_end_matches("-rc1");
        assert!(
            msg.contains(&format!("koto {installed}"))
                && msg.contains("needs koto 0.65.0 or later"),
            "{v}: {msg}"
        );
        assert!(s.writes().is_empty(), "{v}");
    }
    // A pre-release past the minimum meets it, and with nobody attending the
    // answer is then refused.
    let s = Standin::new();
    s.write("version", "0.65.1-rc1");
    s.cmd(&["answer", "sid-solo/000000000001", "--in", "solo"])
        .env("KOTO_RUN_MODE", "unattended")
        .assert()
        .code(9);
}

#[test]
fn an_answer_koto_recorded_but_that_does_not_read_back_exits_7_with_the_entry() {
    let s = Standin::new();
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write(
        "answer.json",
        r#"{"v":1,"id":"000000000009","session":"manager","status":"in-effect"}"#,
    );
    s.write(
        "fail",
        "decisions show manager 000000000009|store_busy|the store is busy\n",
    );
    let out = answer_cmd(&s).assert().code(7).get_output().clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("answer_unconfirmed"));
    assert_eq!(j["error"]["entry"], json!("manager:000000000009"));
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("do not answer again"), "{msg}");
    assert!(msg.contains("store_busy"), "{msg}");
    assert_eq!(
        s.writes()
            .iter()
            .filter(|l| l.starts_with("decisions answer"))
            .count(),
        1
    );
}

#[test]
fn answer_not_verified_names_the_reading_koto_gives() {
    let s = Standin::new();
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write("show-answer.json", r#"{"v":1,"id":"000000000009","session":"manager","reading":"unverified-local","decision":{"text":"Postgres"}}"#);
    let out = answer_cmd(&s).assert().code(5).get_output().clone();
    let msg = json(&out.stdout)["error"]["message"]
        .as_str()
        .unwrap()
        .to_string();
    assert!(msg.contains("koto reads it as unverified-local"), "{msg}");
    assert!(!msg.contains("remote session"), "{msg}");
}

#[test]
fn a_value_beginning_with_a_dash_never_reaches_koto() {
    let s = Standin::new();
    for args in [
        vec!["raise", "--in=--help", "--content", "-"],
        vec!["pending", "--in=--help"],
        vec!["pending", "--in", "x", "--at=-x"],
        vec!["render", "--in=--help", "sid-solo/000000000001"],
        vec!["render", "--", "-sid/000000000001"],
        vec!["answer", "sid-solo/000000000001", "--in=--help"],
        vec!["answer", "--in", "x", "--", "-sid/000000000001"],
    ] {
        let code = s
            .cmd(&args)
            .write_stdin("{}")
            .output()
            .unwrap()
            .status
            .code();
        assert!(matches!(code, Some(1) | Some(2)), "{args:?}: {code:?}");
    }
    let calls: Vec<String> = s.log().into_iter().filter(|l| l != "version").collect();
    assert!(calls.is_empty(), "koto was called with: {calls:?}");
}

#[test]
fn raise_passes_every_positional_after_a_double_dash() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let file = s.file("c.json", good().to_string());
    s.cmd(&[
        "raise",
        "--in",
        "solo",
        "--content",
        &file,
        "--attempt",
        "000000000001",
    ])
    .assert()
    .success();
    let raw = s.rawlog();
    for prefix in [
        "session origin --",
        "decisions record --",
        "decisions content write --",
        "decisions content read --",
    ] {
        let line = raw
            .iter()
            .find(|l| l.starts_with(prefix))
            .unwrap_or_else(|| panic!("no `{prefix}` call: {raw:?}"));
        let (opts, _) = line.split_once(" -- ").expect("a -- separator");
        assert!(
            !opts.contains(" solo") && !opts.contains(" sid-solo"),
            "a positional before --: {line}"
        );
    }
    let a = raw
        .iter()
        .find(|l| l.starts_with("decisions attempts"))
        .unwrap();
    assert_eq!(a, "decisions attempts --in=solo");
}

#[test]
fn raise_to_a_name_koto_holds_nothing_for_is_refused_and_records_nothing() {
    for to in ["session:ghost", "anchor:ghost"] {
        let s = Standin::new();
        undecided_attempt(&s, "solo");
        s.write(
            "fail",
            "session origin ghost|decision_not_found|session 'ghost' does not exist\n",
        );
        let file = s.file("c.json", good().to_string());
        let out = s
            .cmd(&[
                "raise",
                "--in",
                "solo",
                "--content",
                &file,
                "--attempt",
                "000000000001",
                "--to",
                to,
            ])
            .output()
            .unwrap();
        assert_eq!(
            out.status.code(),
            Some(1),
            "raising to {to}, a name that resolves to no koto session or anchor, must exit non-zero; koto saw: {:?}",
            s.writes()
        );
        let j = json(&out.stdout);
        assert_eq!(j["error"]["field"], json!("to"), "{to}: {j}");
        assert_eq!(j["error"]["recipient"], json!(to), "{to}: {j}");
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(msg.contains(to), "{msg}");
        assert!(msg.contains("no koto session or anchor"), "{msg}");
        assert!(msg.contains("nothing was recorded"), "{msg}");
        assert!(s.writes().is_empty(), "{to}: {:?}", s.writes());
    }
}

#[test]
fn raise_to_a_session_koto_holds_records_it() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let file = s.file("c.json", good().to_string());
    s.cmd(&[
        "raise",
        "--in",
        "solo",
        "--content",
        &file,
        "--attempt",
        "000000000001",
        "--to",
        "session:coord",
    ])
    .assert()
    .success();
    assert!(s.log().iter().any(|l| l == "session origin coord"));
    assert!(s
        .writes()
        .iter()
        .any(|w| w.starts_with("decisions record") && w.contains("recipient=session:coord")));
}

#[test]
fn pending_marks_a_question_waiting_on_a_closed_anchor_as_stopped() {
    let s = Standin::new();
    for (id, label) in [
        ("000000000001", "a"),
        ("000000000002", "b"),
        ("000000000003", "c"),
        ("000000000004", "d"),
    ] {
        s.write(
            &format!("history/sid-x_{id}"),
            format!(r#"{{"v":1,"raiser":{{"name":"x","id":"sid-x"}},"question":{{"id":"{id}","label":"{label}"}},"open":true,"answer":null,"entries":[]}}"#),
        );
    }
    // anchor-gone has closed; anchor-up has not; ghost is held by nobody;
    // done is a koto session at its terminal state.
    s.write(
        "origin/anchor-gone-closed",
        r#"{"session":"anchor-gone-closed","via":null,"origin":{"state":"none"}}"#,
    );
    s.write(
        "fail",
        "session origin ghost|decision_not_found|session 'ghost' does not exist\n",
    );
    s.write(
        "status/done",
        r#"{"name":"done","current_state":"done","is_terminal":true}"#,
    );
    s.fleet_koto();
    s.fleet(
        None,
        &[
            element("sid-x/000000000001", "x", "anchor:anchor-gone"),
            element("sid-x/000000000002", "x", "anchor:anchor-up"),
            element("sid-x/000000000003", "x", "session:ghost"),
            element("sid-x/000000000004", "x", "session:done"),
        ],
        &[],
    );
    let out = s
        .cmd(&["pending", "--in", "x", "--at", "x"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    let standing = |id: &str| {
        p["questions"]
            .as_array()
            .unwrap()
            .iter()
            .find(|q| q["identity"] == json!(id))
            .unwrap_or_else(|| panic!("{id} not listed: {p}"))["addressee_standing"]
            .clone()
    };
    assert_eq!(standing("sid-x/000000000001"), json!("stopped"));
    assert_eq!(standing("sid-x/000000000002"), json!("live"));
    assert_eq!(standing("sid-x/000000000003"), json!("missing"));
    assert_eq!(standing("sid-x/000000000004"), json!("stopped"));
    assert!(s.writes().is_empty(), "pending wrote: {:?}", s.writes());
}

/// koto's origin of `anchor`, an anchor: `via` is its own name.
fn anchor_origin(s: &Standin, anchor: &str) {
    s.write(
        &format!("origin/{anchor}"),
        json!({"session": anchor, "via": anchor, "origin": {"state": "none"}}).to_string(),
    );
}

/// `worker`, dispatched by `anchor-up`, raises a question with no --to. koto
/// names the dispatcher of a dispatch link as a workflow, so the raise records
/// the anchor as a session. Returns the stand-in listing that question and one
/// that names the same anchor by its kind.
fn waiting_on_an_anchor_both_ways() -> Standin {
    let s = Standin::new();
    s.write(
        "origin/worker",
        r#"{"session":"worker","via":null,"origin":{"state":"dispatched","dispatcher":"anchor-up","dispatcher_kind":"workflow"}}"#,
    );
    anchor_origin(&s, "anchor-up");
    undecided_attempt(&s, "worker");
    let file = s.file("c.json", good().to_string());
    let out = s
        .cmd(&[
            "raise",
            "--in",
            "worker",
            "--content",
            &file,
            "--attempt",
            "000000000001",
        ])
        .assert()
        .success()
        .get_output()
        .clone();
    let recipient = json(&out.stdout)["recipient"].as_str().unwrap().to_string();
    assert_eq!(recipient, "session:anchor-up");

    let mut items = Vec::new();
    for (id, addressee) in [
        ("000000000101", recipient.as_str()),
        ("000000000102", "anchor:anchor-up"),
    ] {
        let identity = s.serve("worker", id, &stored_of(&good()), "");
        items.push(element(&identity, "worker", addressee));
    }
    s.fleet_koto();
    s.fleet(None, &items, &[]);
    s
}

/// The addressee and its standing of each question `pending` lists, with the
/// whole listing.
fn standings(s: &Standin) -> (Vec<(String, Value)>, Value) {
    let out = s
        .cmd(&["pending", "--in", "worker", "--at", "worker"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    let mut listed: Vec<(String, Value)> = p["questions"]
        .as_array()
        .unwrap()
        .iter()
        .map(|q| {
            (
                q["addressee"].as_str().unwrap().to_string(),
                q["addressee_standing"].clone(),
            )
        })
        .collect();
    listed.sort_by(|a, b| a.0.cmp(&b.0));
    (listed, p)
}

/// Both forms of anchor-up's name, each with `standing`.
fn both(standing: Value) -> Vec<(String, Value)> {
    ["anchor:anchor-up", "session:anchor-up"]
        .map(|a| (a.to_string(), standing.clone()))
        .to_vec()
}

#[test]
fn an_anchor_reads_stopped_once_closed_however_the_question_names_it() {
    let s = waiting_on_an_anchor_both_ways();
    assert_eq!(standings(&s).0, both(json!("live")));
    s.write(
        "origin/anchor-up-closed",
        r#"{"session":"anchor-up-closed","via":null,"origin":{"state":"none"}}"#,
    );
    assert_eq!(standings(&s).0, both(json!("stopped")));
}

#[test]
fn a_failed_read_of_an_anchor_or_its_close_record_leaves_both_forms_unread() {
    let s = waiting_on_an_anchor_both_ways();
    for read in ["anchor-up-closed", "anchor-up"] {
        s.write(
            "fail",
            format!("session origin {read}|io_error|the read failed\n"),
        );
        let (listed, p) = standings(&s);
        assert_eq!(listed, both(Value::Null), "{read}: {p}");
        assert_eq!(p["unread"], json!(["standing"]), "{read}: {p}");
    }
}

#[test]
fn a_session_named_like_an_anchor_that_is_none_is_read_by_its_status() {
    // koto gives a session it doesn't hold as an anchor no `via` of its own
    // name, so only its state says whether it can still answer.
    let s = fleet_with(&[
        element("sid-x/000000000001", "worker", "session:anchor-plain"),
        element("sid-x/000000000002", "worker", "session:anchor-over"),
    ]);
    for id in ["000000000001", "000000000002"] {
        s.write(
            &format!("history/sid-x_{id}"),
            format!(r#"{{"v":1,"raiser":{{"name":"worker","id":"sid-x"}},"question":{{"id":"{id}","label":"l{id}"}},"open":true,"answer":null,"entries":[]}}"#),
        );
    }
    s.write(
        "origin/anchor-plain-closed",
        r#"{"session":"anchor-plain-closed","via":null,"origin":{"state":"none"}}"#,
    );
    s.write(
        "status/anchor-over",
        r#"{"name":"anchor-over","current_state":"done","is_terminal":true}"#,
    );
    assert_eq!(
        standings(&s).0,
        vec![
            ("session:anchor-over".to_string(), json!("stopped")),
            ("session:anchor-plain".to_string(), json!("live")),
        ]
    );
}

#[test]
fn pending_gives_a_person_addressee_no_standing() {
    let s = fleet_with(&[element("sid-x/000000000001", "x", "person:owner")]);
    s.write("history/sid-x_000000000001", r#"{"v":1,"raiser":{"name":"x","id":"sid-x"},"question":{"id":"000000000001","label":"o"},"open":true,"answer":null,"entries":[]}"#);
    let out = s
        .cmd(&["pending", "--in", "x", "--at", "x"])
        .assert()
        .success()
        .get_output()
        .clone();
    let q = &json(&out.stdout)["questions"][0];
    assert_eq!(q["addressee_standing"], Value::Null);
    assert!(!s.log().iter().any(|l| l.starts_with("status ")));
}

#[test]
fn a_combined_read_that_hangs_is_stopped_at_the_default_cap() {
    let s = fleet_with(&[]);
    s.write("sleep", "decisions open\n");
    let t = std::time::Instant::now();
    let out = s
        .cmd(&["pending", "--in", "manager"])
        .assert()
        .success()
        .get_output()
        .clone();
    // The combined read is held past koto's own 20-second bound, to 25 by
    // default, and the listing goes on with the tree unread.
    let took = t.elapsed();
    assert!(took >= std::time::Duration::from_secs(25), "{took:?}");
    assert!(took < std::time::Duration::from_secs(40), "{took:?}");
    let j = json(&out.stdout);
    assert_eq!(j["listing"], json!("partial"), "{j}");
    assert_eq!(j["tree_error"]["code"], json!("koto_timeout"), "{j}");
    let msg = j["tree_error"]["message"].as_str().unwrap();
    assert!(msg.contains("koto decisions open"), "{msg}");
    assert!(msg.contains("25-second cap"), "{msg}");
    assert!(s.writes().is_empty());
}

#[test]
fn a_content_write_that_hangs_withdraws_the_escalate() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    s.write("sleep", "decisions content write\n");
    let file = s.file("c.json", good().to_string());
    let out = s
        .cmd(&[
            "raise",
            "--in",
            "solo",
            "--content",
            &file,
            "--attempt",
            "000000000001",
        ])
        .assert()
        .code(6)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("koto_timeout"));
    assert_eq!(j["error"]["withdrawn"], json!(true));
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("koto decisions content write"), "{msg}");
    let writes = s.writes();
    assert!(
        writes
            .iter()
            .any(|l| l.starts_with("decisions answer") && l.contains("--outcome withdrawn")),
        "{writes:?}"
    );
}

#[test]
fn pending_names_a_failed_succession_chain_read_in_tree_unread() {
    // koto's chain read failing for any reason but a koto too old to have
    // the command is named, not taken as a run nothing replaced: a question
    // carried in from an earlier run would otherwise drop out unsaid.
    let s = fleet_with(&[element("sid-x/000000000001", "x", "session:x")]);
    s.write("history/sid-x_000000000001", r#"{"v":1,"raiser":{"name":"x","id":"sid-x"},"question":{"id":"000000000001","label":"other"},"open":true,"answer":null,"entries":[]}"#);
    s.write("fail", "session chain|koto_failed|the chain read failed\n");
    let out = s
        .cmd(&["pending", "--in", "x", "--at", "x"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    let parts: Vec<&Value> = p["tree_unread"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|u| u["part"] == json!("the succession chain of x"))
        .collect();
    assert_eq!(parts.len(), 1, "{p}");
    assert!(
        parts[0]["reason"]
            .as_str()
            .unwrap()
            .contains("the chain read failed"),
        "{p}"
    );
}
