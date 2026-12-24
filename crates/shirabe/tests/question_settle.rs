//! `shirabe question settle` against the koto stand-in: the outcome it asks
//! koto for (answered by the addressee, settled by the raiser), the owner
//! note recorded as the session's own decision and refused for a question
//! waiting on a person, the relayed claim with no question, the inputs
//! refused before any koto write, a basis naming an owner answer checked
//! against koto's precedent read, and a ground reserved for the owner in the
//! question's history refusing the settle, and the moot close that ground
//! doesn't stop, which chooses no option. koto's own rules (who may answer, the
//! settle basis, the same-label owner answer) run against the real koto in
//! skills/coordinate/scripts/question-ladder_engine_test.sh.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const Q: &str = "sid-w2/000000000005";

/// A question raised by `w2`, waiting on `addressee`.
fn setup(addressee: &str) -> Standin {
    setup_with(addressee, "")
}

/// As `setup`, with `entries` (JSON objects, comma-separated) as the
/// question's history entries. `w2` is dispatched by `manager`, and
/// `manager` by `director`.
fn setup_with(addressee: &str, entries: &str) -> Standin {
    let s = Standin::new();
    s.write(
        "origin/w2",
        r#"{"session":"w2","via":"init","origin":{"state":"dispatched","dispatcher":"manager","dispatcher_kind":"session"}}"#,
    );
    s.write(
        "origin/manager",
        r#"{"session":"manager","via":"init","origin":{"state":"dispatched","dispatcher":"director","dispatcher_kind":"session"}}"#,
    );
    let (kind, name) = addressee.split_once(':').unwrap();
    let key = if kind == "person" { "handle" } else { "name" };
    s.write(
        "history/sid-w2_000000000005",
        format!(
            r#"{{"v":1,"identity":"{Q}","raiser":{{"name":"w2","id":"sid-w2"}},"question":{{"id":"000000000005","need":"decision","label":"cache"}},"addressee":{{"kind":"{kind}","{key}":"{name}","typed":true}},"open":true,"answer":null,"entries":[{entries}]}}"#
        ),
    );
    s
}

fn settle(s: &Standin, session: &str, rest: &[&str]) -> assert_cmd::Command {
    let mut args = vec!["settle", Q, "--in", session];
    args.extend_from_slice(rest);
    s.cmd(&args)
}

fn the_write(s: &Standin) -> String {
    let w = s.writes();
    assert_eq!(w.len(), 1, "{w:?}");
    w[0].clone()
}

fn refused(out: &std::process::Output, field: &str) -> Value {
    let j = json(&out.stdout);
    assert_eq!(j["error"]["exit"], json!(1), "{j}");
    assert_eq!(j["error"]["field"], json!(field), "{j}");
    j
}

#[test]
fn the_addressee_settles_as_answered_by_a_session_decider() {
    let s = setup("session:manager");
    let out = settle(
        &s,
        "manager",
        &[
            "--chosen",
            "SQLite",
            "--reason",
            "same store as the owner chose",
            "--basis",
            "w1:000000000001",
        ],
    )
    .assert()
    .success()
    .get_output()
    .clone();
    let j = json(&out.stdout);
    assert_eq!(j["outcome"], json!("answered"));
    let r = the_write(&s);
    assert!(r.starts_with("decisions answer w2 000000000005 "), "{r}");
    for part in [
        "--in manager",
        "--outcome answered",
        "--by session",
        "--text SQLite",
        "--basis w1:000000000001",
    ] {
        assert!(r.contains(part), "{part} in {r}");
    }
    assert!(!r.contains("person:"), "{r}");
}

#[test]
fn the_raiser_settles_as_settled() {
    let s = setup("session:manager");
    settle(
        &s,
        "w2",
        &[
            "--chosen",
            "SQLite",
            "--reason",
            "the owner's answer to the same label",
            "--basis",
            "w1:000000000001",
        ],
    )
    .assert()
    .success();
    assert!(the_write(&s).contains("--outcome settled"));
}

#[test]
fn kotos_refusal_of_a_settle_passes_through_as_exit_4() {
    // A raiser settling a need, a settle with no basis koto takes, and a
    // session that is neither addressee nor raiser: koto refuses each.
    let s = setup("session:manager");
    s.write(
        "fail",
        "decisions answer|invalid_decision|a settle of a question waiting on session:manager needs a --basis\n",
    );
    let out = settle(&s, "w2", &["--chosen", "SQLite", "--reason", "r"])
        .assert()
        .code(4)
        .get_output()
        .clone();
    assert_eq!(
        json(&out.stdout)["error"]["code"],
        json!("invalid_decision")
    );
}

#[test]
fn an_empty_chosen_or_reason_is_refused_before_koto() {
    let s = setup("session:manager");
    let out = settle(&s, "manager", &["--chosen", " ", "--reason", "r"])
        .assert()
        .code(1)
        .get_output()
        .clone();
    refused(&out, "chosen");
    let out = settle(&s, "manager", &["--chosen", "B", "--reason", ""])
        .assert()
        .code(1)
        .get_output()
        .clone();
    refused(&out, "reason");
    let out = settle(&s, "manager", &["--chosen", "B"])
        .assert()
        .code(1)
        .get_output()
        .clone();
    refused(&out, "reason");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn content_shaped_like_a_secret_is_refused_without_printing_it() {
    let s = setup("session:manager");
    let tok = format!("ghp_{}", "b".repeat(30));
    let out = settle(&s, "manager", &["--chosen", "B", "--reason", &tok])
        .assert()
        .code(1)
        .get_output()
        .clone();
    refused(&out, "reason");
    let printed = format!(
        "{}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(!printed.contains(&tok), "{printed}");
    assert!(s.writes().is_empty());
}

#[test]
fn an_owner_note_is_the_sessions_own_decision_with_the_note_in_its_text() {
    let s = setup("session:manager");
    let out = settle(
        &s,
        "manager",
        &[
            "--chosen",
            "B",
            "--reason",
            "the owner's word, relayed",
            "--owner-note",
            "the owner said B in a message",
        ],
    )
    .assert()
    .success()
    .get_output()
    .clone();
    let j = json(&out.stdout);
    let text = j["text"].as_str().unwrap();
    assert!(text.contains("the owner said B in a message"), "{text}");
    assert!(text.contains("relayed, not the owner's answer"), "{text}");
    let r = the_write(&s);
    assert!(r.contains("--by session"), "{r}");
    assert!(!r.contains("person:owner"), "{r}");
}

#[test]
fn an_owner_note_on_a_question_waiting_on_the_owner_is_refused() {
    let s = setup("person:owner");
    let out = settle(
        &s,
        "manager",
        &[
            "--chosen",
            "B",
            "--reason",
            "r",
            "--owner-note",
            "the owner said B",
        ],
    )
    .assert()
    .code(1)
    .get_output()
    .clone();
    let j = refused(&out, "owner_note");
    assert!(j["error"]["message"]
        .as_str()
        .unwrap()
        .contains("stays open"));
    assert!(s.writes().is_empty());
}

#[test]
fn a_claim_with_no_question_records_a_judgment_by_the_session() {
    let s = Standin::new();
    let out = s
        .cmd(&[
            "settle",
            "--in",
            "manager",
            "--what",
            "licence for the package",
            "--chosen",
            "MIT",
            "--owner-note",
            "the owner said MIT in the channel",
        ])
        .assert()
        .success()
        .get_output()
        .clone();
    assert_eq!(json(&out.stdout)["kind"], json!("judgment"));
    let r = the_write(&s);
    assert!(r.starts_with("decisions record manager "), "{r}");
    for part in [
        "--kind judgment",
        "--by session",
        "--subject what=licence for the package",
    ] {
        assert!(r.contains(part), "{part} in {r}");
    }
    assert!(r.contains("the owner said MIT in the channel"), "{r}");
}

#[test]
fn a_claim_with_no_question_needs_what_and_owner_note() {
    let s = Standin::new();
    let out = s
        .cmd(&["settle", "--in", "manager", "--chosen", "MIT"])
        .assert()
        .code(1)
        .get_output()
        .clone();
    refused(&out, "what");
    let out = s
        .cmd(&[
            "settle", "--in", "manager", "--what", "licence", "--chosen", "MIT",
        ])
        .assert()
        .code(1)
        .get_output()
        .clone();
    refused(&out, "owner_note");
    assert!(s.writes().is_empty());
}

#[test]
fn a_malformed_basis_is_refused() {
    let s = setup("session:manager");
    let out = settle(
        &s,
        "manager",
        &["--chosen", "B", "--reason", "r", "--basis", "w1"],
    )
    .assert()
    .code(1)
    .get_output()
    .clone();
    refused(&out, "basis");
}

// ---------------------------------------------------------------------------
// A basis naming an owner answer

const OWNER_DECIDER: &str =
    r#"{"kind":"person","handle":{"source":"handed","value":"owner"},"surface":"terminal"}"#;

/// `koto decisions show w1 000000000003`: an answer by `decider`.
fn show_answer(s: &Standin, decider: &str) {
    s.write(
        "show/w1_000000000003",
        format!(
            r#"{{"v":1,"id":"000000000003","session":"w1","status":"in-effect","reading":"verified","decision":{{"id":"000000000003","kind":"answer","outcome":"answered","decider":{decider},"subject":{{"id":"000000000002","session":"w3","text":"SQLite","label":"cache"}}}}}}"#
        ),
    );
}

fn precedent_row(s: &Standin, reading: &str) {
    s.write(
        "precedent.json",
        format!(
            r#"{{"v":1,"person":"owner","chain":"manager","answers":[{{"below":true,"cited":false,"id":"000000000003","identity":"sid-w3/000000000002","label":"cache","reading":"{reading}","session":"w1","text":"SQLite"}}]}}"#
        ),
    );
}

fn settle_on_owner_answer(s: &Standin) -> assert_cmd::Command {
    settle(
        s,
        "manager",
        &[
            "--chosen",
            "SQLite",
            "--reason",
            "the owner chose SQLite for the cache",
            "--basis",
            "w1:000000000003",
        ],
    )
}

#[test]
fn a_basis_naming_an_owner_answer_in_effect_in_the_chain_is_taken() {
    let s = setup("session:manager");
    show_answer(&s, OWNER_DECIDER);
    precedent_row(&s, "verified");
    settle_on_owner_answer(&s).assert().success();
    assert!(
        s.log()
            .iter()
            .any(|l| l.starts_with("decisions precedent") && l.contains("--chain manager")),
        "{:?}",
        s.log()
    );
    assert!(the_write(&s).contains("--basis w1:000000000003"));
}

#[test]
fn a_basis_naming_an_owner_answer_not_in_effect_in_the_chain_is_refused() {
    let s = setup("session:manager");
    show_answer(&s, OWNER_DECIDER);
    s.write("precedent.json", r#"{"v":1,"person":"owner","answers":[]}"#);
    let out = settle_on_owner_answer(&s)
        .assert()
        .code(1)
        .get_output()
        .clone();
    let j = refused(&out, "basis");
    assert!(
        j["error"]["message"]
            .as_str()
            .unwrap()
            .contains("not in effect in manager's chain"),
        "{j}"
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_basis_naming_an_owner_answer_that_does_not_read_verified_is_refused() {
    let s = setup("session:manager");
    show_answer(&s, OWNER_DECIDER);
    precedent_row(&s, "a remote session's answer");
    let out = settle_on_owner_answer(&s)
        .assert()
        .code(1)
        .get_output()
        .clone();
    let j = refused(&out, "basis");
    assert_eq!(j["error"]["reading"], json!("a remote session's answer"));
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_basis_naming_a_sessions_decision_is_only_shape_checked() {
    let s = setup("session:manager");
    show_answer(
        &s,
        r#"{"kind":"session","session":{"source":"observed","value":"w1"}}"#,
    );
    settle_on_owner_answer(&s).assert().success();
    assert!(
        !s.log().iter().any(|l| l.starts_with("decisions precedent")),
        "{:?}",
        s.log()
    );
}

// ---------------------------------------------------------------------------
// A ground reserved for the owner

/// A history entry by `session`: an attempt in effect, a reversed attempt,
/// or a counted pass-up.
fn entry(kind: &str, session: &str, id: &str) -> String {
    match kind {
        "attempt" => format!(
            r#"{{"entry":"attempt","session":"{session}","session_id":"sid-{session}","id":"{id}","kind":"judgment","result":"undecided","status":"in-effect"}}"#
        ),
        "reversed-attempt" => format!(
            r#"{{"entry":"attempt","session":"{session}","session_id":"sid-{session}","id":"{id}","kind":"judgment","result":"undecided","status":"reversed"}}"#
        ),
        _ => format!(
            r#"{{"entry":"pass-up","session":"{session}","session_id":"sid-{session}","id":"{id}","kind":"readdress","outcome":"passed","counted":true}}"#
        ),
    }
}

/// `koto decisions show <session> <id>` for an entry whose reason is `reason`.
fn show_reason(s: &Standin, session: &str, id: &str, reason: &str) {
    s.write(
        &format!("show/{session}_{id}"),
        format!(
            r#"{{"v":1,"id":"{id}","session":"{session}","status":"in-effect","decision":{{"id":"{id}","session":{{"name":"{session}","id":"sid-{session}"}},"kind":"judgment","outcome":"settled","reason":"{reason}"}}}}"#
        ),
    );
}

fn plain_settle(s: &Standin) -> assert_cmd::Command {
    settle(
        s,
        "manager",
        &[
            "--chosen",
            "SQLite",
            "--reason",
            "r",
            "--basis",
            "manager:000000000001",
        ],
    )
}

#[test]
fn a_reserved_ground_recorded_below_refuses_the_settle_and_says_pass_it_up() {
    // w2, dispatched by manager, recorded its attempt with ground
    // changes-scope: the question is the owner's, so manager passes it up.
    let s = setup_with("session:manager", &entry("attempt", "w2", "000000000004"));
    show_reason(&s, "w2", "000000000004", "ground: changes-scope");
    let out = plain_settle(&s).assert().code(1).get_output().clone();
    let j = refused(&out, "ground");
    assert_eq!(j["error"]["ground"], json!("changes-scope"));
    assert_eq!(j["error"]["recorded_by"], json!("w2:000000000004"));
    // Only an entry whose run was moved is read under another name.
    assert!(j["error"].get("readable_as").is_none(), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("shirabe question pass-up"), "{msg}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_reserved_ground_in_the_sessions_own_pass_up_refuses_the_settle() {
    let s = setup_with(
        "session:manager",
        &entry("pass-up", "manager", "000000000006"),
    );
    show_reason(&s, "manager", "000000000006", "ground: reserved-step");
    let out = plain_settle(&s).assert().code(1).get_output().clone();
    let j = refused(&out, "ground");
    assert_eq!(j["error"]["ground"], json!("reserved-step"));
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_ground_after_other_reason_parts_is_read() {
    let s = setup_with("session:manager", &entry("attempt", "w2", "000000000004"));
    show_reason(
        &s,
        "w2",
        "000000000004",
        "chosen: SQLite; undo: costly: a server to keep; ground: outward-facing",
    );
    let out = plain_settle(&s).assert().code(1).get_output().clone();
    assert_eq!(
        refused(&out, "ground")["error"]["ground"],
        json!("outward-facing")
    );
}

#[test]
fn grounds_that_do_not_reserve_the_question_leave_the_settle_to_koto() {
    // Each case settles: a ground recorded above the session (director), an
    // outside-scope ground (a coordinator's to settle), a reversed attempt,
    // and an attempt with no ground at all.
    let cases: [(&str, &str, &str, &str); 4] = [
        (
            "pass-up",
            "director",
            "000000000007",
            "ground: changes-scope",
        ),
        (
            "pass-up",
            "manager",
            "000000000006",
            "ground: outside-scope",
        ),
        (
            "reversed-attempt",
            "w2",
            "000000000004",
            "ground: changes-scope",
        ),
        ("attempt", "w2", "000000000004", "chosen: SQLite"),
    ];
    for (kind, session, id, reason) in cases {
        let s = setup_with("session:manager", &entry(kind, session, id));
        show_reason(&s, session, id, reason);
        plain_settle(&s).assert().success();
        assert_eq!(
            s.writes().len(),
            1,
            "{kind} {session} {reason}: {:?}",
            s.writes()
        );
    }
}

/// `koto session origin` for `name`, dispatched by `by`.
fn dispatched(s: &Standin, name: &str, by: &str) {
    s.write(
        &format!("origin/{name}"),
        format!(r#"{{"session":"{name}","via":"init","origin":{{"state":"dispatched","dispatcher":"{by}","dispatcher_kind":"session"}}}}"#),
    );
}

#[test]
fn a_ground_in_a_pass_up_by_a_holder_off_the_raisers_chain_is_found() {
    // w2 raised the question straight to `side`, another worker under
    // manager, and `side` passed it up to manager with a reserved ground.
    // side is on neither the raiser's chain nor the addressee's, but its
    // pass-up is how the question reached manager.
    let s = setup_with("session:manager", &entry("pass-up", "side", "000000000008"));
    dispatched(&s, "side", "manager");
    show_reason(&s, "side", "000000000008", "ground: changes-scope");
    let out = plain_settle(&s).assert().code(1).get_output().clone();
    let j = refused(&out, "ground");
    assert_eq!(j["error"]["recorded_by"], json!("side:000000000008"));
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn the_ground_refusal_names_the_moot_close() {
    let s = setup_with("session:manager", &entry("attempt", "w2", "000000000004"));
    show_reason(&s, "w2", "000000000004", "ground: changes-scope");
    let out = plain_settle(&s).assert().code(1).get_output().clone();
    let j = refused(&out, "ground");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("ruled the question moot"), "{msg}");
    let cmd = j["error"]["moot_command"].as_str().unwrap();
    assert!(
        cmd.starts_with(&format!(
            "shirabe question settle {Q} --in manager --moot --owner-note "
        )),
        "{cmd}"
    );
    assert!(msg.contains(cmd), "{msg}");
}

// ---------------------------------------------------------------------------
// A moot close

fn moot(s: &Standin, session: &str, rest: &[&str]) -> assert_cmd::Command {
    let mut args = vec!["--moot"];
    args.extend_from_slice(rest);
    settle(s, session, &args)
}

const RULING: &str = "the owner said this one is moot now that the cache landed";

#[test]
fn a_moot_close_past_a_reserved_ground_records_no_option_and_the_ruling_as_relayed() {
    let s = setup_with("session:manager", &entry("attempt", "w2", "000000000004"));
    show_reason(&s, "w2", "000000000004", "ground: changes-scope");
    let out = moot(
        &s,
        "manager",
        &[
            "--owner-note",
            RULING,
            "--reason",
            "the owner ruled it moot",
        ],
    )
    .assert()
    .success()
    .get_output()
    .clone();
    let j = json(&out.stdout);
    assert_eq!(j["outcome"], json!("answered"));
    assert_eq!(j["moot"], json!(true));
    let text = j["text"].as_str().unwrap();
    assert!(text.starts_with("moot: no option chosen "), "{text}");
    assert!(text.contains("relayed, not the owner's answer"), "{text}");
    assert!(text.contains(RULING), "{text}");
    assert!(!text.contains("SQLite"), "{text}");
    let r = the_write(&s);
    assert!(r.starts_with("decisions answer w2 000000000005 "), "{r}");
    for part in [
        "--in manager",
        "--outcome answered",
        "--by session",
        "--text moot: no option chosen ",
        "--reason the owner ruled it moot",
    ] {
        assert!(r.contains(part), "{part} in {r}");
    }
    assert!(!r.contains("person:"), "{r}");
}

#[test]
fn a_moot_close_carries_a_basis_naming_the_owners_answer() {
    let s = setup("session:manager");
    show_answer(&s, OWNER_DECIDER);
    precedent_row(&s, "verified");
    moot(
        &s,
        "manager",
        &[
            "--owner-note",
            RULING,
            "--reason",
            "r",
            "--basis",
            "w1:000000000003",
        ],
    )
    .assert()
    .success();
    assert!(the_write(&s).contains("--basis w1:000000000003"));
}

#[test]
fn a_moot_close_with_no_ruling_is_refused_before_koto() {
    let s = setup("session:manager");
    let out = moot(&s, "manager", &["--reason", "r"])
        .assert()
        .code(1)
        .get_output()
        .clone();
    refused(&out, "owner_note");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

// ---------------------------------------------------------------------------
// A ground the settling session's chain doesn't reach

/// The chain koto prints for `manager` and `manager2`, which superseded it.
const TAKEN_OVER: &str = r#"{"stretches":[{"complete":true,"stop":null,"members":[{"name":"manager"},{"name":"manager2","joined_by":"supersede"}]}]}"#;

/// `setup_with` after `manager2` took `manager`'s place through koto's fence:
/// `w2`'s origin still names `manager`, and `manager2` has none of its own.
fn taken_over(addressee: &str, entries: &str) -> Standin {
    let s = setup_with(addressee, entries);
    s.write("chain/manager", TAKEN_OVER);
    s.write("chain/manager2", TAKEN_OVER);
    s
}

fn settle_in(s: &Standin, session: &str) -> assert_cmd::Command {
    settle(s, session, &["--chosen", "SQLite", "--reason", "r"])
}

fn origins(s: &Standin) -> Vec<String> {
    s.log()
        .into_iter()
        .filter(|l| l.starts_with("session origin"))
        .collect()
}

#[test]
fn after_a_takeover_each_reserved_ground_refuses_the_new_coordinator_as_it_did_the_old() {
    // The question waits on manager2 (raised after the takeover) or on
    // manager (raised before it).
    for addressee in ["session:manager2", "session:manager"] {
        for ground in [
            "contradicts-answer",
            "changes-scope",
            "outward-facing",
            "reserved-step",
        ] {
            let s = taken_over(addressee, &entry("attempt", "w2", "000000000004"));
            show_reason(&s, "w2", "000000000004", &format!("ground: {ground}"));
            let of = |session: &str| {
                let out = settle_in(&s, session).output().unwrap();
                (out.status.code() == Some(1)).then(|| refused(&out, "ground")["error"].clone())
            };
            let old = of("manager").expect("settle refuses the old coordinator");
            let new = of("manager2").unwrap_or_else(|| {
                panic!("settle no longer refuses the new coordinator on {ground}, {addressee}")
            });
            for e in [&old, &new] {
                assert_eq!(e["ground"], json!(ground), "{e}");
                assert_eq!(e["recorded_by"], json!("w2:000000000004"), "{e}");
            }
            assert_eq!(old["code"], new["code"]);
            assert_eq!(
                old["moot_command"]
                    .as_str()
                    .unwrap()
                    .replace("manager", "manager2"),
                new["moot_command"].as_str().unwrap()
            );
            let msg = new["message"].as_str().unwrap();
            assert!(msg.contains("w2:000000000004"), "{msg}");
            assert!(
                msg.contains(&format!("shirabe question pass-up {Q} --in manager2")),
                "{msg}"
            );
            assert!(s.writes().is_empty(), "{:?}", s.writes());
        }
    }
}

#[test]
fn after_a_takeover_the_old_coordinators_own_ground_refuses_the_new_one() {
    let s = taken_over(
        "session:manager2",
        &entry("attempt", "manager", "000000000006"),
    );
    show_reason(&s, "manager", "000000000006", "ground: reserved-step");
    let out = settle_in(&s, "manager2")
        .assert()
        .code(1)
        .get_output()
        .clone();
    assert_eq!(
        refused(&out, "ground")["error"]["recorded_by"],
        json!("manager:000000000006")
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn after_a_takeover_a_question_with_no_reserved_ground_is_settled() {
    for (kind, session, reason) in [
        ("attempt", "w2", "undo: cheap: one file"),
        ("pass-up", "manager", "ground: outside-scope"),
        ("reversed-attempt", "w2", "ground: changes-scope"),
    ] {
        let s = taken_over("session:manager2", &entry(kind, session, "000000000004"));
        show_reason(&s, session, "000000000004", reason);
        settle_in(&s, "manager2").assert().success();
        assert!(
            the_write(&s).contains("--in manager2 --outcome answered"),
            "{:?}",
            s.writes()
        );
    }
}

#[test]
fn after_a_takeover_a_moot_close_reads_no_ground() {
    let s = taken_over("session:manager2", &entry("attempt", "w2", "000000000004"));
    show_reason(&s, "w2", "000000000004", "ground: changes-scope");
    moot(
        &s,
        "manager2",
        &[
            "--owner-note",
            RULING,
            "--reason",
            "the owner ruled it moot",
        ],
    )
    .assert()
    .success();
    assert!(the_write(&s).contains("--text moot: no option chosen "));
    assert!(!s.log().iter().any(|l| l.starts_with("decisions show")));
}

#[test]
fn a_reserved_ground_by_a_session_off_the_question_chains_refuses_the_settle() {
    // `sibling` never raised, held or passed up the question, so no chain
    // that is walked ties it to manager. Its ground still holds.
    let s = setup_with(
        "session:manager",
        &entry("attempt", "sibling", "000000000009"),
    );
    show_reason(&s, "sibling", "000000000009", "ground: changes-scope");
    let out = plain_settle(&s).assert().code(1).get_output().clone();
    let j = refused(&out, "ground");
    assert_eq!(j["error"]["ground"], json!("changes-scope"));
    assert_eq!(j["error"]["recorded_by"], json!("sibling:000000000009"));
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(
        msg.contains("doesn't show above manager and still running"),
        "{msg}"
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_session_off_the_question_chains_with_no_reserved_ground_is_read_and_never_walked() {
    let s = setup_with(
        "session:manager",
        &entry("attempt", "sibling", "000000000009"),
    );
    show_reason(&s, "sibling", "000000000009", "undo: cheap: one file");
    plain_settle(&s).assert().success();
    assert!(s
        .log()
        .iter()
        .any(|l| l.starts_with("decisions show sibling")));
    assert_eq!(origins(&s), vec!["session origin w2"]);
    assert_eq!(s.writes().len(), 1, "{:?}", s.writes());
}

#[test]
fn a_ground_above_the_session_refuses_once_the_session_that_recorded_it_was_replaced() {
    // director recorded the ground and manager's origin names it, so while
    // director stands there it is above manager and doesn't stop the settle
    // (grounds_that_do_not_reserve_the_question_leave_the_settle_to_koto).
    // A run another run took over from, or a cancelled one, may be the
    // settling session's own predecessor, so its ground holds.
    let cases = [
        (
            "superseded",
            "chain/director",
            r#"{"stretches":[{"complete":true,"stop":null,"members":[{"name":"director"},{"name":"manager","joined_by":"supersede"}]}]}"#,
        ),
        (
            "continued",
            "chain/director",
            r#"{"stretches":[{"complete":true,"stop":null,"members":[{"name":"director"},{"name":"director2","joined_by":"continues"}]}]}"#,
        ),
        (
            "cancelled",
            "hierarchy/director",
            r#"{"v":1,"root":"director","members":[{"name":"director","close_kind":"cancelled"}]}"#,
        ),
    ];
    for (case, file, served) in cases {
        let s = setup_with(
            "session:manager",
            &entry("attempt", "director", "000000000007"),
        );
        show_reason(&s, "director", "000000000007", "ground: changes-scope");
        plain_settle(&s).assert().success();
        s.write(file, served);
        let before = s.writes().len();
        let out = plain_settle(&s).assert().code(1).get_output().clone();
        assert_eq!(
            refused(&out, "ground")["error"]["recorded_by"],
            json!("director:000000000007"),
            "{case}"
        );
        assert_eq!(s.writes().len(), before, "{case}: {:?}", s.writes());
    }
}

#[test]
fn a_ground_counts_as_above_only_when_every_read_shows_it() {
    // As above, director's ground lets manager settle while koto shows
    // director above manager and in place. A link that is missing, a listing
    // that leaves director out and a read that fails each leave the ground
    // standing, named.
    let fail = |prefix: &str| {
        (
            "fail",
            format!("{prefix}|bucket_unreachable|the bucket could not be reached\n"),
        )
    };
    // koto prints a chain it couldn't follow to its end with exit 0, director
    // last in it and the run that replaced it left out.
    let cut = |stop: &str| {
        (
            "chain/director",
            format!(
                r#"{{"stretches":[{{"complete":false,"stop":"{stop}","members":[{{"name":"director"}}]}}]}}"#
            ),
        )
    };
    let listed = |unreadable: &str, member: &str| {
        (
            "hierarchy/director",
            format!(
                r#"{{"v":1,"root":"director","unreadable":[{unreadable}],"members":[{{"name":"director"{member}}}]}}"#
            ),
        )
    };
    let cases: [(&str, (&str, String)); 20] = [
        ("the chain is cut at a broken hop", cut("broken_hop")),
        (
            "the chain may miss an older successor",
            cut("pointers_predate_record"),
        ),
        ("the chain read ran out of budget", cut("request_budget")),
        (
            "the chain doesn't say it is complete",
            (
                "chain/director",
                r#"{"stretches":[{"members":[{"name":"director"}]}]}"#.to_string(),
            ),
        ),
        ("the origin read fails", fail("session origin manager")),
        (
            "manager has no recorded dispatcher",
            (
                "origin/manager",
                r#"{"session":"manager","via":"init","origin":{"state":"none"}}"#.to_string(),
            ),
        ),
        (
            "the origin names no dispatcher",
            (
                "origin/manager",
                r#"{"session":"manager","via":"init","origin":{"state":"dispatched"}}"#.to_string(),
            ),
        ),
        ("the chain read fails", fail("session chain")),
        (
            "the chain doesn't hold director",
            ("chain/director", r#"{"stretches":[]}"#.to_string()),
        ),
        ("the hierarchy read fails", fail("session hierarchy")),
        (
            "the hierarchy doesn't list director",
            (
                "hierarchy/director",
                r#"{"v":1,"root":"director","members":[]}"#.to_string(),
            ),
        ),
        (
            "the hierarchy doesn't say whether director was closed",
            listed("", r#","alive":true"#),
        ),
        (
            "koto can't read director's log, and prints it as alive",
            listed(
                r#"{"name":"director","reason":"its log can't be read"}"#,
                r#","alive":true,"close_kind":null"#,
            ),
        ),
        (
            "koto doesn't hold director, and prints no close kind",
            listed("", r#","alive":false,"close_kind":null,"absent":true"#),
        ),
        (
            "the hierarchy doesn't say whether director is alive",
            listed("", r#","close_kind":null"#),
        ),
        (
            "the hierarchy doesn't say what it couldn't read",
            (
                "hierarchy/director",
                r#"{"v":1,"root":"director","members":[{"name":"director","alive":true,"close_kind":null}]}"#.to_string(),
            ),
        ),
        (
            "director finished",
            listed("", r#","alive":false,"close_kind":"terminal""#),
        ),
        (
            "the hierarchy's close kind isn't one koto prints",
            listed("", r#","alive":true,"close_kind":7"#),
        ),
        ("the key listing fails", fail("context list")),
        (
            "a carry names the run that took director over",
            ("context/director/coord/carried-by", "manager".to_string()),
        ),
    ];
    for (case, (file, served)) in cases {
        let s = setup_with(
            "session:manager",
            &entry("attempt", "director", "000000000007"),
        );
        show_reason(&s, "director", "000000000007", "ground: changes-scope");
        plain_settle(&s).assert().success();
        s.write(file, served);
        let before = s.writes().len();
        let out = plain_settle(&s).output().unwrap();
        assert_eq!(out.status.code(), Some(1), "{case}");
        let e = refused(&out, "ground")["error"].clone();
        assert_eq!(e["recorded_by"], json!("director:000000000007"), "{case}");
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("director:000000000007"), "{case}: {msg}");
        assert_eq!(
            msg.contains("a read failed: ") && msg.contains("the bucket could not be reached"),
            case.ends_with(" fails"),
            "{case}: {msg}"
        );
        assert_eq!(s.writes().len(), before, "{case}: {:?}", s.writes());
    }
}

#[test]
fn a_raiser_closes_its_question_on_an_owner_answer_past_its_dispatchers_ground() {
    // What the exemption is for: manager passed w2's question up on a
    // ground, and w2 then finds the owner's answer that covers it. w2 chooses
    // nothing itself, and koto checks the basis.
    let s = setup_with("person:owner", &entry("pass-up", "manager", "000000000006"));
    show_reason(&s, "manager", "000000000006", "ground: changes-scope");
    settle(
        &s,
        "w2",
        &[
            "--chosen",
            "SQLite",
            "--reason",
            "the owner's answer to the same label",
            "--basis",
            "w1:000000000001",
        ],
    )
    .assert()
    .success();
    assert!(the_write(&s).contains("--outcome settled"));
}

#[test]
fn a_raiser_refused_on_a_ground_is_told_to_leave_a_question_that_moved_up() {
    // The session a question waits on is the one to pass it on, so its
    // raiser is told where it waits; a raiser still holding it passes it up. Nobody is told to pass up a question already waiting on a person,
    // and nobody is given a moot close that settle would refuse.
    for (session, addressee, holds) in [
        ("w2", "person:owner", false),
        ("manager", "person:owner", false),
        ("w2", "session:manager", false),
        ("w2", "session:w2", true),
        ("w2", "anchor:w2", true),
    ] {
        let s = setup_with(addressee, &entry("attempt", "w2", "000000000004"));
        show_reason(&s, "w2", "000000000004", "ground: changes-scope");
        let out = settle_in(&s, session).output().unwrap();
        let j = refused(&out, "ground");
        let msg = j["error"]["message"].as_str().unwrap();
        assert_eq!(msg.contains("pass-up"), holds, "{addressee}: {msg}");
        assert_eq!(
            msg.contains(&format!("already waits on {addressee}")),
            !holds,
            "{addressee}: {msg}"
        );
        assert!(
            msg.contains(&format!("question withdraw {Q} --in w2")),
            "{addressee}: {msg}"
        );
        assert!(!msg.contains("--moot"), "{addressee}: {msg}");
        assert!(j["error"].get("moot_command").is_none(), "{addressee}: {j}");
        assert!(s.writes().is_empty(), "{:?}", s.writes());
    }
}

#[test]
fn a_session_the_question_waits_on_is_told_to_pass_it_up_by_name_or_as_an_anchor() {
    for addressee in ["session:manager", "anchor:manager"] {
        let s = setup_with(addressee, &entry("attempt", "w2", "000000000004"));
        show_reason(&s, "w2", "000000000004", "ground: changes-scope");
        let out = plain_settle(&s).output().unwrap();
        let j = refused(&out, "ground");
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(msg.contains("Pass it up"), "{addressee}: {msg}");
        assert!(!msg.contains("leave it there"), "{addressee}: {msg}");
        assert!(j["error"]["moot_command"].is_string(), "{addressee}: {j}");
    }
}

#[test]
fn a_binding_ground_after_an_exempt_one_still_refuses_the_settle() {
    // director stands above manager and is running, so its ground alone
    // leaves the settle to koto. The raiser's, listed after it, does not.
    let s = setup_with(
        "session:manager",
        &[
            entry("attempt", "director", "000000000007"),
            entry("attempt", "w2", "000000000004"),
        ]
        .join(","),
    );
    show_reason(&s, "director", "000000000007", "ground: changes-scope");
    plain_settle(&s).assert().success();
    let before = s.writes().len();
    show_reason(&s, "w2", "000000000004", "ground: outward-facing");
    let out = plain_settle(&s).output().unwrap();
    let e = refused(&out, "ground")["error"].clone();
    assert_eq!(e["recorded_by"], json!("w2:000000000004"), "{e}");
    assert_eq!(s.writes().len(), before, "{:?}", s.writes());
}

#[test]
fn a_session_neither_holding_nor_raising_is_told_who_the_commands_are_for() {
    let s = setup_with("session:director", &entry("attempt", "w2", "000000000004"));
    show_reason(&s, "w2", "000000000004", "ground: changes-scope");
    let out = plain_settle(&s).output().unwrap();
    let j = refused(&out, "ground");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("It waits on session:director"), "{msg}");
    assert!(msg.contains("otherwise leave it there"), "{msg}");
}

/// A question waiting on the anchor `anchor-h1`, `w2`'s ground on it, and the
/// refusal `session`'s settle gets. koto names an anchor either way: as an
/// anchor when it was raised to one, as a session when a dispatch link names it.
fn refused_on_an_anchor(kind: &str, session: &str) -> (String, Value) {
    let s = setup_with(
        &format!("{kind}:anchor-h1"),
        &entry("attempt", "w2", "000000000004"),
    );
    show_reason(&s, "w2", "000000000004", "ground: changes-scope");
    let out = settle_in(&s, session).output().unwrap();
    let e = refused(&out, "ground")["error"].clone();
    assert_eq!(e["ground"], json!("changes-scope"), "{e}");
    assert_eq!(e["recorded_by"], json!("w2:000000000004"), "{e}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    (e["message"].as_str().unwrap().to_string(), e)
}

#[test]
fn a_session_that_took_over_an_anchor_is_told_to_act_as_the_anchor() {
    // koto always takes a pass-up in the name of the anchor the question waits
    // on, and only sometimes in the name of the run that took it over, so each
    // command has to name the anchor.
    for kind in ["anchor", "session"] {
        let (msg, e) = refused_on_an_anchor(kind, "manager2");
        assert!(
            msg.contains(&format!(
                "shirabe question pass-up {Q} --in anchor-h1 --ground changes-scope"
            )),
            "the refusal doesn't say how: {msg}"
        );
        // The moot close names a session that resumed the anchor too, so this
        // pins the sentence that introduces the pass-up.
        assert!(
            msg.contains("so what follows is only for a session that resumed or took over that anchor, or for the run that anchor drives"),
            "{msg}"
        );
        assert!(
            msg.contains("recorded with --in anchor-h1 --basis w2:000000000005"),
            "{msg}"
        );
        assert!(
            msg.contains(&format!(
                "shirabe question settle {Q} --in anchor-h1 --moot "
            )),
            "{msg}"
        );
        assert!(!msg.contains("--in manager2"), "{msg}");
        assert!(e.get("moot_command").is_none(), "{e}");
    }
}

#[test]
fn an_unrelated_session_is_told_to_leave_a_question_that_waits_on_an_anchor() {
    // It reads the same refusal, so that has to say who the commands are for
    // before it gives them, and give none in the unrelated session's name.
    for kind in ["anchor", "session"] {
        let (msg, _) = refused_on_an_anchor(kind, "unrelated");
        let leave = msg
            .find(". Any other session leaves it there. ")
            .unwrap_or_else(|| panic!("an unrelated session isn't told to leave it: {msg}"));
        assert!(leave < msg.find("pass-up").unwrap(), "{msg}");
        assert!(!msg.contains("--in unrelated"), "{msg}");
    }
}

#[test]
fn an_unrelated_session_is_handed_no_moot_close_without_its_condition() {
    // koto takes the anchor's name from any caller, so a command that names
    // the anchor never stands alone: no field carries it, and the message
    // says who may run it in the sentence that gives it.
    for kind in ["anchor", "session"] {
        let (msg, e) = refused_on_an_anchor(kind, "unrelated");
        for (field, value) in e.as_object().unwrap() {
            assert!(
                field == "message" || !value.to_string().contains("shirabe question"),
                "{field} hands over a command: {e}"
            );
        }
        let close = msg.split(". ").find(|s| s.contains("--moot")).unwrap();
        assert!(
            close.contains(
                "a session that resumed or took over anchor-h1 or the run it drives, and no other,"
            ),
            "{close}"
        );
    }
}

#[test]
fn a_refusal_on_an_anchor_says_the_raiser_acts_once_it_stopped_with_no_takeover() {
    // Nobody is left to act in a stopped anchor's name, so every caller but
    // the anchor is told that the raiser withdraws the question, and that a
    // question raised again names its recipient with --to.
    let acts = format!(
        "If anchor-h1 has stopped, with no session still running that resumed it or took it over (docs/guides/question-commands.md, under settle, says how to check each), nobody there will answer it: its raiser w2 withdraws it (shirabe question withdraw {Q} --in w2 --reason <why>), or a session that continues w2 does with its own name, and, if it still needs an answer, raises it again on an undecided attempt that gives --ground changes-scope too, with --to session:<name> or anchor:<name> for whatever dispatched anchor-h1 (koto session origin anchor-h1) when that still runs, or person:owner when nothing did. "
    );
    for kind in ["anchor", "session"] {
        for session in ["w2", "manager2", "unrelated"] {
            let (msg, _) = refused_on_an_anchor(kind, session);
            assert!(
                msg.contains(&acts),
                "the refusal doesn't say who acts, so nobody is left to act; {kind} {session}: {msg}"
            );
        }
        let (msg, _) = refused_on_an_anchor(kind, "anchor-h1");
        assert!(!msg.contains("has stopped"), "{kind}: {msg}");
    }
}

#[test]
fn a_question_on_an_anchor_is_passed_up_by_the_anchor_and_left_by_its_raiser() {
    for kind in ["anchor", "session"] {
        let (msg, e) = refused_on_an_anchor(kind, "anchor-h1");
        assert!(msg.contains("Pass it up"), "{msg}");
        assert!(!msg.contains("leaves it there"), "{msg}");
        let moot = e["moot_command"].as_str().unwrap();
        assert!(
            moot.starts_with(&format!(
                "shirabe question settle {Q} --in anchor-h1 --moot "
            )),
            "{moot}"
        );
        assert!(msg.contains(moot), "{msg}");
        let (msg, e) = refused_on_an_anchor(kind, "w2");
        assert!(msg.contains("leave it there until it is answered"), "{msg}");
        assert!(!msg.contains("pass-up"), "{msg}");
        assert!(e.get("moot_command").is_none(), "{e}");
    }
}

#[test]
fn an_anchor_that_raised_the_question_it_holds_is_given_no_moot_close() {
    // A moot close is refused for a raiser, so acting as this anchor can only
    // pass the question up or withdraw it.
    let s = setup("session:anchor-h1");
    s.write(
        "history/sid-w2_000000000005",
        format!(
            r#"{{"v":1,"identity":"{Q}","raiser":{{"name":"anchor-h1","id":"sid-w2"}},"question":{{"id":"000000000005","need":"decision","label":"cache"}},"addressee":{{"kind":"session","name":"anchor-h1","typed":true}},"open":true,"answer":null,"entries":[{}]}}"#,
            entry("attempt", "w2", "000000000004")
        ),
    );
    show_reason(&s, "w2", "000000000004", "ground: changes-scope");
    let out = settle_in(&s, "manager2").output().unwrap();
    let e = refused(&out, "ground")["error"].clone();
    let msg = e["message"].as_str().unwrap();
    assert!(e.get("moot_command").is_none(), "{e}");
    assert!(!msg.contains("--moot"), "{msg}");
    // Nor is anyone told that a stopped anchor withdraws its own question.
    assert!(!msg.contains("has stopped"), "{msg}");
    assert!(
        msg.contains("--in anchor-h1 --ground changes-scope"),
        "{msg}"
    );
    assert!(
        msg.contains(&format!("shirabe question withdraw {Q} --in anchor-h1")),
        "{msg}"
    );
}

#[test]
fn a_history_with_no_session_id_or_no_entries_stops_the_settle() {
    let bare = r#"{"entry":"attempt","session":"w2","id":"000000000004","kind":"judgment","result":"undecided","status":"in-effect"}"#;
    let s = setup_with("session:manager", bare);
    let out = plain_settle(&s).output().unwrap();
    let e = refused(&out, "ground")["error"].clone();
    assert_eq!(e["entry"], json!("w2:000000000004"), "{e}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());

    let s = setup("session:manager");
    let file = "history/sid-w2_000000000005";
    let with = std::fs::read_to_string(s.data.join(file)).unwrap();
    for entries in ["", r#","entries":null"#] {
        s.write(file, with.replace(r#","entries":[]"#, entries));
        let out = plain_settle(&s).output().unwrap();
        let msg = refused(&out, "ground")["error"]["message"].to_string();
        assert!(msg.contains("no list of entries"), "{entries}: {msg}");
        assert!(msg.contains(UNREAD_NEXT), "{entries}: {msg}");
        assert!(s.writes().is_empty(), "{:?}", s.writes());
    }
}

#[test]
fn a_history_entry_with_a_malformed_id_stops_the_settle_and_is_named() {
    let s = setup_with("session:manager", &entry("attempt", "w2", "not-an-id"));
    let out = plain_settle(&s).output().unwrap();
    let j = refused(&out, "ground");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("not-an-id"), "{msg}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn after_a_second_takeover_the_newest_coordinator_is_refused_the_same_way() {
    // By koto's fence: manager3 superseded manager2, which superseded
    // manager, and none of them has an origin that leads to another.
    let fenced = |addressee: &str, entries: &str| {
        let s = setup_with(addressee, entries);
        for m in ["manager", "manager2", "manager3"] {
            s.write(
                &format!("chain/{m}"),
                r#"{"stretches":[{"complete":true,"stop":null,"members":[{"name":"manager"},{"name":"manager2","joined_by":"supersede"},{"name":"manager3","joined_by":"supersede"}]}]}"#,
            );
        }
        s
    };
    // By a carry: each new run is dispatched by the run it took over from,
    // which is cancelled, so every replaced run is above manager3.
    let carried = |addressee: &str, entries: &str| {
        let s = setup_with(addressee, entries);
        dispatched(&s, "manager2", "manager");
        dispatched(&s, "manager3", "manager2");
        for (old, new) in [("manager", "manager2"), ("manager2", "manager3")] {
            s.write(
                &format!("hierarchy/{old}"),
                format!(r#"{{"v":1,"root":"{old}","members":[{{"name":"{old}","close_kind":"cancelled"}}]}}"#),
            );
            s.write(&format!("context/{old}/coord/carried-by"), new);
        }
        s
    };
    type Taken<'a> = &'a dyn Fn(&str, &str) -> Standin;
    for (how, taken) in [("fence", &fenced as Taken), ("carry", &carried as Taken)] {
        for addressee in ["session:manager", "session:manager2", "session:manager3"] {
            for by in ["w2", "manager", "manager2"] {
                let case = format!("{how}, waiting on {addressee}, recorded by {by}");
                let s = taken(addressee, &entry("attempt", by, "000000000004"));
                show_reason(&s, by, "000000000004", "ground: reserved-step");
                let out = settle_in(&s, "manager3").output().unwrap();
                assert_eq!(out.status.code(), Some(1), "{case}");
                assert_eq!(
                    refused(&out, "ground")["error"]["recorded_by"],
                    json!(format!("{by}:000000000004")),
                    "{case}"
                );
                assert!(s.writes().is_empty(), "{case}: {:?}", s.writes());
            }
            let s = taken(addressee, &entry("attempt", "w2", "000000000004"));
            show_reason(&s, "w2", "000000000004", "undo: cheap: one file");
            settle_in(&s, "manager3").assert().success();
            assert_eq!(s.writes().len(), 1, "{how}, {addressee}");
        }
    }
}

#[test]
fn an_entry_koto_answers_for_without_its_decision_stops_the_settle_and_is_named() {
    // koto exits 0 for an entry it can't read, and prints no decision. An
    // answer that holds another session's decision, or another id's, says
    // nothing about this one either.
    let shown = [
        (
            "unreadable",
            r#"{"v":1,"session":"w2","id":"000000000004","status":"unreadable","reason":"integrity","detail":"the bucket listing failed"}"#,
        ),
        (
            "no decision",
            r#"{"v":1,"session":"w2","id":"000000000004","status":"in-effect"}"#,
        ),
        (
            "not an object",
            r#"{"v":1,"decision":"ground: changes-scope"}"#,
        ),
        (
            "another session's",
            r#"{"v":1,"decision":{"id":"000000000004","session":{"name":"w9","id":"sid-w9"},"kind":"judgment","reason":"r"}}"#,
        ),
        (
            "a later session's of the same name",
            r#"{"v":1,"decision":{"id":"000000000004","session":{"name":"w2","id":"sid-w2-later"},"kind":"judgment","reason":"r"}}"#,
        ),
        (
            "one that names no session id",
            r#"{"v":1,"decision":{"id":"000000000004","session":{"name":"w2"},"kind":"judgment","reason":"r"}}"#,
        ),
        (
            "another id's",
            r#"{"v":1,"decision":{"id":"000000000005","session":{"name":"w2","id":"sid-w2"},"kind":"judgment","reason":"r"}}"#,
        ),
    ];
    for kind in ["attempt", "pass-up"] {
        for (case, body) in shown {
            let s = setup_with("session:manager", &entry(kind, "w2", "000000000004"));
            plain_settle(&s).assert().success();
            let before = s.writes().len();
            s.write("show/w2_000000000004", body);
            let out = plain_settle(&s).output().unwrap();
            assert_eq!(out.status.code(), Some(1), "{kind}, {case}");
            let e = refused(&out, "ground")["error"].clone();
            assert_eq!(e["entry"], json!("w2:000000000004"), "{kind}, {case}");
            let msg = e["message"].as_str().unwrap();
            assert!(msg.contains("w2:000000000004"), "{kind}, {case}: {msg}");
            assert_eq!(s.writes().len(), before, "{kind}, {case}");
        }
    }
}

#[test]
fn an_entry_that_cannot_be_read_for_a_ground_stops_the_settle_and_is_named() {
    // koto refuses the read of the entry.
    let s = setup_with(
        "session:manager",
        &entry("attempt", "sibling", "000000000009"),
    );
    s.write(
        "fail",
        "decisions show sibling|decision_not_found|no such decision\n",
    );
    let out = plain_settle(&s).assert().code(4).get_output().clone();
    let j = json(&out.stdout);
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("sibling:000000000009"), "{msg}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());

    // The entry names no session koto could be asked about.
    let s = setup_with(
        "session:manager",
        &entry("attempt", "-sibling", "000000000009"),
    );
    let out = plain_settle(&s).assert().code(1).get_output().clone();
    let msg = refused(&out, "ground")["error"]["message"].to_string();
    assert!(msg.contains("-sibling"), "{msg}");
    assert!(msg.contains(UNREAD_NEXT), "{msg}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

// ---------------------------------------------------------------------------
// An entry of a run whose name passed to a new one

/// The id of the entry `lead` left in the question's history.
const LEFT: &str = "000000000004";

/// `koto decisions show <name> LEFT` answering with the decision `lead`
/// recorded as session `sid`. koto prints a moved run's decision under the
/// name it was recorded in, not the one it was read by.
fn show_lead(s: &Standin, name: &str, sid: &str, reason: &str) {
    s.write(
        &format!("show/{name}_{LEFT}"),
        format!(
            r#"{{"v":1,"id":"{LEFT}","session":"lead","status":"in-effect","decision":{{"id":"{LEFT}","session":{{"name":"lead","id":"{sid}"}},"kind":"judgment","outcome":"settled","reason":"{reason}"}}}}"#
        ),
    );
}

/// What `koto session list` prints for `rows`, each a name and a session id.
fn sessions(rows: &[(&str, &str)]) -> String {
    let rows: Vec<Value> = rows
        .iter()
        .map(|(name, sid)| json!({"id": name, "session_id": sid}))
        .collect();
    json!(rows).to_string()
}

/// `w2`'s question, with an entry `lead` left in its history before `koto
/// init lead --replace-terminal` moved it to `lead_r1`. The new `lead` holds
/// a decision of its own with the same id, and the old one's reason is
/// `reason`.
fn reused(kind: &str, reason: &str) -> Standin {
    let s = setup_with("session:manager", &entry(kind, "lead", LEFT));
    show_lead(&s, "lead", "sid-lead-later", "r");
    show_lead(&s, "lead_r1", "sid-lead", reason);
    s.write(
        "session-list.json",
        sessions(&[("lead", "sid-lead-later"), ("lead_r1", "sid-lead")]),
    );
    s
}

/// The new `lead` holds no decision with the entry's id, so koto refuses the
/// read by its name.
const NOT_HELD: &str =
    "decisions show lead 000000000004|decision_not_found|'lead' holds no decision 000000000004\n";

/// How a refusal over an entry koto can't show ends.
const UNREAD_NEXT: &str = "The question stays open. The session it waits on, or one that continues it, passes it up (shirabe question pass-up), not on outside-scope, which reserves nothing. When it waits on an anchor, the session that resumed or took over that anchor, or the run the anchor drives, does so, with --in <anchor>; when the anchor has stopped, with no session still running that resumed it or took it over, the raiser, or a session that continues the raiser, withdraws it. Any other session leaves it there";

fn listings(s: &Standin) -> usize {
    s.log()
        .iter()
        .filter(|l| l.starts_with("session list"))
        .count()
}

#[test]
fn a_reused_name_whose_run_recorded_no_reserved_ground_is_settled() {
    for kind in ["attempt", "pass-up"] {
        for reason in ["r", "undo: cheap; ground: outside-scope"] {
            for new_run_holds_the_id in [true, false] {
                let s = reused(kind, reason);
                if !new_run_holds_the_id {
                    s.write("fail", NOT_HELD);
                }
                plain_settle(&s).assert().success();
                assert_eq!(s.writes().len(), 1, "{:?}", s.writes());
            }
        }
    }
}

#[test]
fn a_reused_name_is_looked_up_when_the_run_that_took_it_is_gone_too() {
    // koto answers a read by a name nothing holds with no code.
    for (reason, settles) in [("r", true), ("ground: outward-facing", false)] {
        let s = reused("attempt", reason);
        s.write(
            "fail",
            "decisions show lead 000000000004|koto_failed|no state file found for workflow 'lead'\n",
        );
        s.write("session-list.json", sessions(&[("lead_r1", "sid-lead")]));
        let out = plain_settle(&s).output().unwrap();
        if settles {
            assert_eq!(out.status.code(), Some(0), "{:?}", json(&out.stdout));
        } else {
            let e = refused(&out, "ground")["error"].clone();
            assert_eq!(e["ground"], json!("outward-facing"), "{e}");
        }
        assert_eq!(s.writes().len(), usize::from(settles), "{:?}", s.writes());
    }
}

#[test]
fn a_reused_name_whose_run_recorded_a_reserved_ground_refuses_the_settle() {
    for kind in ["attempt", "pass-up"] {
        for new_run_holds_the_id in [true, false] {
            let s = reused(kind, "undo: cheap; ground: outward-facing");
            if !new_run_holds_the_id {
                s.write("fail", NOT_HELD);
            }
            let out = plain_settle(&s).output().unwrap();
            assert_eq!(out.status.code(), Some(1));
            let e = refused(&out, "ground")["error"].clone();
            assert_eq!(e["ground"], json!("outward-facing"), "{e}");
            assert_eq!(e["recorded_by"], json!("lead:000000000004"), "{e}");
            let msg = e["message"].as_str().unwrap();
            // The recorded name shows the new run's decision, so the refusal
            // gives the one that shows this entry too.
            assert_eq!(e["readable_as"], json!("lead_r1:000000000004"), "{e}");
            assert!(
                msg.contains("recorded by lead:000000000004 (its run has another name now, so read the entry with koto decisions show lead_r1 000000000004) in a session koto doesn't show above manager and still running in its own place: that ground reserves the question for the owner"),
                "{msg}"
            );
            assert!(s.writes().is_empty(), "{:?}", s.writes());
        }
    }
}

#[test]
fn a_name_reused_twice_is_read_from_the_run_with_the_entrys_session_id() {
    // lead_r1 is the older run, and the entry is its. lead_r2 and the newest
    // lead each hold a decision with the same id. Only the older one's
    // ground counts, whichever way round the listing puts them.
    for newest_first in [true, false] {
        for (older, newer, settles) in [
            ("r", "ground: outward-facing", true),
            ("ground: outward-facing", "r", false),
        ] {
            let s = reused("attempt", older);
            show_lead(&s, "lead_r2", "sid-lead-second", newer);
            let mut rows = vec![
                ("lead", "sid-lead-later"),
                ("lead_r1", "sid-lead"),
                ("lead_r2", "sid-lead-second"),
            ];
            if newest_first {
                rows.reverse();
            }
            s.write("session-list.json", sessions(&rows));
            let out = plain_settle(&s).output().unwrap();
            if settles {
                assert_eq!(out.status.code(), Some(0), "{:?}", json(&out.stdout));
                assert_eq!(s.writes().len(), 1, "{:?}", s.writes());
            } else {
                let e = refused(&out, "ground")["error"].clone();
                assert_eq!(e["recorded_by"], json!("lead:000000000004"), "{e}");
                assert!(s.writes().is_empty(), "{:?}", s.writes());
            }
        }
    }
}

#[test]
fn a_reused_names_ground_gets_no_exception_from_the_run_that_holds_the_name_now() {
    // director stands above manager, so a ground it recorded leaves the
    // settle to koto. The ground here is an earlier director's, and the new
    // one's place says nothing about it.
    let s = setup_with(
        "session:manager",
        &entry("attempt", "director", "000000000007"),
    );
    show_reason(&s, "director", "000000000007", "ground: changes-scope");
    plain_settle(&s).assert().success();
    let before = s.writes().len();
    let shown = std::fs::read_to_string(s.data.join("show/director_000000000007")).unwrap();
    s.write("show/director_r1_000000000007", &shown);
    s.write(
        "show/director_000000000007",
        shown
            .replace("sid-director", "sid-director-later")
            .replace("ground: changes-scope", "r"),
    );
    s.write(
        "session-list.json",
        sessions(&[
            ("director", "sid-director-later"),
            ("director_r1", "sid-director"),
        ]),
    );
    let out = plain_settle(&s).output().unwrap();
    assert_eq!(out.status.code(), Some(1));
    let e = refused(&out, "ground")["error"].clone();
    assert_eq!(e["recorded_by"], json!("director:000000000007"), "{e}");
    assert_eq!(s.writes().len(), before, "{:?}", s.writes());
}

#[test]
fn a_reused_name_whose_entry_cannot_be_read_refuses_the_settle_and_says_why() {
    // Each case spoils one thing in a history that settles without it.
    let listed = |rows: &[(&str, &str)]| ("session-list.json", sessions(rows));
    let moved = "show/lead_r1_000000000004";
    let cases = [
        (
            "the old run was removed",
            listed(&[("lead", "sid-lead-later")]),
            "lists no run with the session id sid-lead",
        ),
        (
            "the old run is only on another machine, so koto lists no id for it",
            (
                "session-list.json",
                r#"[{"id":"lead","session_id":"sid-lead-later"},{"id":"lead_r1","session_id":null}]"#
                    .to_string(),
            ),
            "another machine",
        ),
        (
            "two runs have the id",
            listed(&[("lead_r1", "sid-lead"), ("lead_r2", "sid-lead")]),
            "lists 2 runs with the session id sid-lead",
        ),
        (
            "the name isn't one koto can be asked about",
            listed(&[("-lead", "sid-lead")]),
            "can't be asked about",
        ),
        (
            "the listing fails",
            (
                "fail",
                "session list|bucket_unreachable|the bucket could not be reached\n".to_string(),
            ),
            "the bucket could not be reached",
        ),
        (
            "the listing is cut short",
            (
                "session-list.json",
                r#"[{"id":"lead_r1","session_id":"sid-lead"},{"id":"#.to_string(),
            ),
            "not JSON",
        ),
        (
            "the listing isn't a list",
            ("session-list.json", r#"{"sessions":[]}"#.to_string()),
            "not a list",
        ),
        (
            "the read under the new name fails",
            (
                "fail",
                "decisions show lead_r1|bucket_unreachable|the bucket could not be reached\n"
                    .to_string(),
            ),
            "the bucket could not be reached",
        ),
        (
            "koto can't read the entry under the new name",
            (
                moved,
                r#"{"v":1,"session":"lead","id":"000000000004","status":"unreadable","detail":"its file is damaged"}"#
                    .to_string(),
            ),
            "its file is damaged",
        ),
        (
            "the new name shows another session's decision",
            (
                moved,
                r#"{"v":1,"decision":{"id":"000000000004","session":{"name":"lead","id":"sid-other"},"reason":"r"}}"#
                    .to_string(),
            ),
            "lead_r1 now, and doesn't show the decision there either: what it shows is another decision",
        ),
        (
            "the new name shows another decision",
            (
                moved,
                r#"{"v":1,"decision":{"id":"000000000005","session":{"name":"lead","id":"sid-lead"},"reason":"r"}}"#
                    .to_string(),
            ),
            "lead_r1 now, and doesn't show the decision there either: what it shows is another decision",
        ),
    ];
    for (case, (file, served), says) in cases {
        let s = reused("attempt", "r");
        plain_settle(&s).assert().success();
        let before = s.writes().len();
        s.write(file, served);
        let out = plain_settle(&s).output().unwrap();
        assert_eq!(out.status.code(), Some(1), "{case}");
        let e = refused(&out, "ground")["error"].clone();
        assert_eq!(e["entry"], json!("lead:000000000004"), "{case}: {e}");
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("lead:000000000004"), "{case}: {msg}");
        assert!(msg.contains(says), "{case}: {msg}");
        assert!(msg.ends_with(UNREAD_NEXT), "{case}: {msg}");
        assert_eq!(s.writes().len(), before, "{case}: {:?}", s.writes());
    }
}

#[test]
fn an_entry_koto_will_not_show_keeps_its_refusal_when_the_lookup_finds_no_other_name() {
    // The read by name is refused and the run still holds its name, or is
    // gone: koto's refusal stands, with its code and exit.
    for (rows, says) in [
        // The lookup adds nothing to what koto said.
        (
            vec![("lead", "sid-lead")],
            "'lead' holds no decision 000000000004 (reading lead:000000000004, an entry of the question's history that may hold a ground reserved for the owner). ",
        ),
        (vec![], "lists no run with the session id sid-lead"),
    ] {
        let s = reused("attempt", "r");
        s.write("fail", NOT_HELD);
        s.write("session-list.json", sessions(&rows));
        let out = plain_settle(&s).output().unwrap();
        assert_eq!(out.status.code(), Some(4));
        let e = json(&out.stdout)["error"].clone();
        assert_eq!(e["code"], json!("decision_not_found"), "{e}");
        let msg = e["message"].as_str().unwrap();
        assert!(
            msg.contains("lead:000000000004") && msg.contains(says),
            "{msg}"
        );
        assert!(msg.ends_with(UNREAD_NEXT), "{msg}");
        assert!(s.writes().is_empty(), "{:?}", s.writes());
    }
}

#[test]
fn the_session_listing_is_read_once_and_only_when_an_entry_is_not_shown() {
    // Every entry shown: no listing, whatever they hold.
    let s = setup_with(
        "session:manager",
        &[
            entry("attempt", "w2", "000000000003"),
            entry("pass-up", "lead", LEFT),
        ]
        .join(","),
    );
    plain_settle(&s).assert().success();
    assert_eq!(listings(&s), 0, "{:?}", s.log());

    // Two entries of the moved run, one listing.
    let s = reused("attempt", "r");
    let file = "history/sid-w2_000000000005";
    let one = std::fs::read_to_string(s.data.join(file)).unwrap();
    let left = entry("attempt", "lead", LEFT);
    let both = format!("{left},{}", entry("pass-up", "lead", LEFT));
    s.write(file, one.replace(&left, &both));
    plain_settle(&s).assert().success();
    assert_eq!(listings(&s), 1, "{:?}", s.log());
}

#[test]
fn a_moot_close_of_a_question_waiting_on_a_person_is_refused() {
    let s = setup("person:owner");
    let out = moot(&s, "manager", &["--owner-note", RULING, "--reason", "r"])
        .assert()
        .code(1)
        .get_output()
        .clone();
    let j = refused(&out, "moot");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("shirabe question withdraw"), "{msg}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn the_raiser_withdraws_rather_than_closing_its_own_question_as_moot() {
    let s = setup("session:manager");
    let out = moot(&s, "w2", &["--owner-note", RULING, "--reason", "r"])
        .assert()
        .code(1)
        .get_output()
        .clone();
    let j = refused(&out, "moot");
    assert!(j["error"]["message"]
        .as_str()
        .unwrap()
        .contains("shirabe question withdraw"));
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn moot_with_chosen_or_without_an_identity_is_a_usage_error() {
    let s = setup("session:manager");
    moot(
        &s,
        "manager",
        &[
            "--chosen",
            "SQLite",
            "--owner-note",
            RULING,
            "--reason",
            "r",
        ],
    )
    .assert()
    .code(2);
    s.cmd(&[
        "settle",
        "--in",
        "manager",
        "--moot",
        "--what",
        "which store",
        "--owner-note",
        RULING,
    ])
    .assert()
    .code(2);
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_question_that_says_what_it_asks_for_is_settled_as_any_other() {
    let chosen = ["--chosen", "SQLite", "--reason", "one file, no server"];
    let moot = ["--moot", "--owner-note", RULING, "--reason", "ruled moot"];
    // The session it waits on, the raiser, and a moot close.
    for (session, rest) in [
        ("manager", &chosen[..]),
        ("w2", &chosen[..]),
        ("manager", &moot[..]),
    ] {
        same_with_declared_keys(|stored| {
            let s = setup("session:manager");
            s.attach_content(Q, stored);
            let mut rest = rest.to_vec();
            if session == "w2" {
                rest.extend(["--basis", "w1:000000000001"]);
            }
            let out = settle(&s, session, &rest).output().unwrap();
            (out, s.writes())
        });
    }
}
