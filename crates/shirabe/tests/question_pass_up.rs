//! `shirabe question pass-up` against the koto stand-in: the attempt a
//! decision question needs (the calling session's own, in effect,
//! undecided, tied to that question), the need's exemption, the grounds and recipients it
//! takes, and koto's refusals passed through. The same rules against the
//! real koto run in skills/coordinate/scripts/question-ladder_engine_test.sh.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const Q: &str = "sid-w1/000000000005";

/// `manager`, dispatched by `director`, holding `q1` raised by `w1`
/// (identity `sid-w1/000000000005`, a decision question, open), with the
/// attempts listed in `manager`'s run given as JSON.
fn setup(attempts: &str, need: &str) -> Standin {
    let s = Standin::new();
    s.write(
        "origin/manager",
        r#"{"session":"manager","via":"init","origin":{"state":"dispatched","dispatcher":"director","dispatcher_kind":"session"}}"#,
    );
    s.write(
        "history/sid-w1_000000000005",
        format!(
            r#"{{"v":1,"identity":"{Q}","raiser":{{"name":"w1","id":"sid-w1"}},"question":{{"id":"000000000005","need":"{need}","label":"cache","packet":null}},"addressee":{{"kind":"session","name":"manager","typed":true}},"open":true,"answer":null,"entries":[]}}"#
        ),
    );
    s.write(
        "attempts/manager",
        format!(r#"{{"v":1,"in":"manager","attempts":[{attempts}],"unreadable":[]}}"#),
    );
    s.write("counter", "10");
    s
}

fn att(id: &str, session: &str, result: &str, question: &str) -> String {
    att_status(id, session, result, question, Some("in-effect"))
}

/// An attempt row as `koto decisions attempts` prints it, with the `status`
/// given (left out with `None`).
fn att_status(
    id: &str,
    session: &str,
    result: &str,
    question: &str,
    status: Option<&str>,
) -> String {
    let status = status
        .map(|st| format!(r#","status":"{st}""#))
        .unwrap_or_default();
    format!(
        r#"{{"id":"{id}","session":"{session}","result":"{result}","what":"cache store","question":"{question}","questions":["{question}"]{status}}}"#
    )
}

fn pass_up(s: &Standin, rest: &[&str]) -> assert_cmd::Command {
    let mut args = vec!["pass-up", Q, "--in", "manager"];
    args.extend_from_slice(rest);
    s.cmd(&args)
}

fn refused(s: &Standin, rest: &[&str], field: &str) -> Value {
    let out = pass_up(s, rest).assert().code(1).get_output().clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!(field), "{rest:?}: {j}");
    assert!(s.writes().is_empty(), "{rest:?}: {:?}", s.writes());
    j
}

#[test]
fn pass_up_without_an_attempt_is_refused_naming_the_attempt() {
    let s = setup("", "decision");
    let j = refused(&s, &["--ground", "changes-scope"], "attempt");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("attempt"), "{msg}");
    assert!(msg.contains("manager"), "{msg}");
    // The command it names gives `--what`, which `attempt` requires.
    assert!(
        msg.contains(r#"(shirabe question attempt --in manager --what "<a few words of your own on what is asked>" --result undecided --basis <raiser>:<question id>)"#),
        "{msg}"
    );
}

#[test]
fn the_raisers_own_attempt_does_not_count_for_the_coordinator() {
    // w1's attempt is not in manager's run, so `attempts --in manager` does
    // not list it; naming it is refused.
    let s = setup("", "decision");
    refused(
        &s,
        &["--ground", "changes-scope", "--attempt", "w1:000000000004"],
        "attempt",
    );
}

#[test]
fn an_attempt_by_the_session_at_another_question_is_refused() {
    let s = setup(
        &att(
            "000000000001",
            "manager",
            "undecided",
            "sid-w2/000000000007",
        ),
        "decision",
    );
    let j = refused(
        &s,
        &["--ground", "changes-scope", "--attempt", "000000000001"],
        "attempt",
    );
    assert!(j["error"]["message"]
        .as_str()
        .unwrap()
        .contains("another question"));
}

#[test]
fn a_deciding_attempt_is_refused_as_settled_not_passed_up() {
    for result in ["decided", "provisional"] {
        let s = setup(&att("000000000001", "manager", result, Q), "decision");
        let j = refused(
            &s,
            &["--ground", "changes-scope", "--attempt", "000000000001"],
            "attempt",
        );
        assert!(
            j["error"]["message"]
                .as_str()
                .unwrap()
                .contains("a decided question is settled, not passed up"),
            "{result}: {j}"
        );
    }
}

#[test]
fn a_missing_or_unknown_ground_is_refused() {
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    refused(&s, &["--attempt", "000000000001"], "ground");
    refused(
        &s,
        &["--ground", "because", "--attempt", "000000000001"],
        "ground",
    );
}

#[test]
fn only_the_dispatcher_and_the_owner_are_taken_as_recipients() {
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    for to in ["person:someone-else", "session:w2", "session:other"] {
        refused(
            &s,
            &[
                "--ground",
                "changes-scope",
                "--attempt",
                "000000000001",
                "--to",
                to,
            ],
            "to",
        );
    }
}

#[test]
fn outside_scope_passes_up_only_to_a_coordinator() {
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    refused(
        &s,
        &[
            "--ground",
            "outside-scope",
            "--attempt",
            "000000000001",
            "--to",
            "person:owner",
        ],
        "ground",
    );
    pass_up(
        &s,
        &["--ground", "outside-scope", "--attempt", "000000000001"],
    )
    .assert()
    .success();
}

#[test]
fn with_its_own_undecided_attempt_the_question_passes_up_to_the_dispatcher() {
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    let out = pass_up(
        &s,
        &["--ground", "changes-scope", "--attempt", "000000000001"],
    )
    .assert()
    .success()
    .get_output()
    .clone();
    let j = json(&out.stdout);
    assert_eq!(j["identity"], json!(Q));
    assert_eq!(j["to"], json!("session:director"));
    assert_eq!(j["attempt"], json!("manager:000000000001"));
    let w = s.writes();
    assert_eq!(w.len(), 1, "{w:?}");
    let r = &w[0];
    assert!(r.starts_with("decisions readdress w1 000000000005 "), "{r}");
    for part in [
        "--in manager",
        "--to session:director",
        "--by session",
        "--basis manager:000000000001",
        "--reason ground: changes-scope",
    ] {
        assert!(r.contains(part), "{part} in {r}");
    }
}

#[test]
fn a_dispatcher_koto_holds_nothing_for_is_refused_naming_it() {
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    s.write(
        "fail",
        "session origin director|decision_not_found|session 'director' does not exist\n",
    );
    let j = refused(
        &s,
        &["--ground", "changes-scope", "--attempt", "000000000001"],
        "to",
    );
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("session:director"), "{msg}");
    assert!(msg.contains("no koto session or anchor"), "{msg}");
    assert!(
        !s.log().iter().any(|l| l.starts_with("decisions readdress")),
        "{:?}",
        s.log()
    );
}

#[test]
fn to_the_owner_with_its_own_attempt() {
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    pass_up(
        &s,
        &[
            "--ground",
            "reserved-step",
            "--attempt",
            "manager:000000000001",
            "--to",
            "person:owner",
        ],
    )
    .assert()
    .success();
    assert!(s.writes()[0].contains("--to person:owner"));
}

/// A stored question whose options don't say what happens next still goes up:
/// the output names those options, and the owner's prompt says it isn't
/// recorded.
#[test]
fn a_stored_question_without_next_passes_up_and_names_what_it_lacks() {
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    let up = |to: &str| {
        let ground = if to == "person:owner" {
            "reserved-step"
        } else {
            "outside-scope"
        };
        let args = [
            "--ground",
            ground,
            "--attempt",
            "manager:000000000001",
            "--to",
            to,
        ];
        let out = pass_up(&s, &args).assert().success().get_output().clone();
        json(&out.stdout)
    };
    s.serve("w1", "000000000005", &stored_without_next(&good()), "");
    let j = up("person:owner");
    let labels: Vec<Value> = good()["options"]
        .as_array()
        .unwrap()
        .iter()
        .map(|o| o["label"].clone())
        .collect();
    assert_eq!(j["without_next"], json!(labels), "{j}");
    assert!(s.writes()[0].contains("--to person:owner"), "{j}");
    let out = s
        .cmd(&["render", Q])
        .assert()
        .success()
        .get_output()
        .clone();
    let message = json(&out.stdout)["prompts"][0]["message"].to_string();
    assert!(
        message.contains("Not recorded: what happens next"),
        "{message}"
    );

    // A session decides without being told, so nothing is said of it there.
    assert!(up("session:director").get("without_next").is_none());
    // One that says it all has nothing to name.
    s.serve("w1", "000000000005", &stored_of(&good()), "");
    let j = up("person:owner");
    assert!(
        j.get("without_next").is_none() && j.get("content_unread").is_none(),
        "{j}"
    );
    // Content that can't be read holds nothing back either.
    s.content_not_found(Q, None);
    let j = up("person:owner");
    assert!(j["content_unread"].is_string(), "{j}");
}

#[test]
fn a_need_passes_with_no_attempt() {
    let s = setup("", "credential");
    pass_up(&s, &["--ground", "reserved-step", "--to", "person:owner"])
        .assert()
        .success();
    let w = s.writes();
    assert_eq!(w.len(), 1, "{w:?}");
    assert!(!w[0].contains("--basis"), "{}", w[0]);
}

#[test]
fn a_need_refuses_an_attempt() {
    let s = setup(
        &att("000000000001", "manager", "undecided", Q),
        "credential",
    );
    refused(
        &s,
        &[
            "--ground",
            "reserved-step",
            "--attempt",
            "000000000001",
            "--to",
            "person:owner",
        ],
        "attempt",
    );
}

#[test]
fn kotos_refusal_passes_through_as_exit_4() {
    // koto refuses a pass-up recorded by a session that is neither the
    // question's addressee nor its raiser, and one past the twenty-question
    // limit; the stand-in plays the refusal.
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    s.write(
        "fail",
        "decisions readdress|invalid_decision|a pass-up is recorded by the question's raiser or by the session or anchor it waits on now\n",
    );
    let out = pass_up(
        &s,
        &["--ground", "changes-scope", "--attempt", "000000000001"],
    )
    .assert()
    .code(4)
    .get_output()
    .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("invalid_decision"));
}

#[test]
fn an_identity_koto_does_not_hold_exits_4_decision_not_found() {
    let s = setup("", "decision");
    let out = s
        .cmd(&[
            "pass-up",
            "sid-w9/000000000001",
            "--in",
            "manager",
            "--ground",
            "changes-scope",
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
fn a_closed_question_is_not_passed_up() {
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    s.write(
        "history/sid-w1_000000000005",
        format!(
            r#"{{"v":1,"identity":"{Q}","raiser":{{"name":"w1","id":"sid-w1"}},"question":{{"id":"000000000005","need":"decision"}},"open":false,"answer":{{"outcome":"answered"}},"entries":[]}}"#
        ),
    );
    refused(
        &s,
        &["--ground", "changes-scope", "--attempt", "000000000001"],
        "identity",
    );
}

#[test]
fn an_attempt_that_is_not_in_effect_is_refused() {
    // koto lists a reversed attempt with its old result, so `undecided`
    // alone would pass; its `status` is what says it no longer counts.
    for status in [Some("reversed"), Some("refused"), None] {
        let s = setup(
            &att_status("000000000001", "manager", "undecided", Q, status),
            "decision",
        );
        let j = refused(
            &s,
            &["--ground", "changes-scope", "--attempt", "000000000001"],
            "attempt",
        );
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(msg.contains("not in effect"), "{status:?}: {msg}");
    }
}

#[test]
fn the_limit_of_twenty_passes_through_as_exit_4_with_kotos_code() {
    // A pass-up to the owner when the raiser's run already holds twenty open
    // questions waiting on a person: koto refuses the readdress with
    // invalid_decision on field `to` (its check_person_limit), and shirabe
    // passes code, field and message through.
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    s.write(
        "fail",
        "decisions readdress|invalid_decision|the run of 'w1' holds 20 open questions waiting on a person, and the limit of twenty (20) is reached: one has to be answered, settled or withdrawn before another waits on a person|to\n",
    );
    let out = pass_up(
        &s,
        &[
            "--ground",
            "changes-scope",
            "--attempt",
            "000000000001",
            "--to",
            "person:owner",
        ],
    )
    .assert()
    .code(4)
    .get_output()
    .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["exit"], json!(4), "{j}");
    assert_eq!(j["error"]["code"], json!("invalid_decision"), "{j}");
    assert_eq!(j["error"]["field"], json!("to"), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.starts_with("koto refused: "), "{msg}");
    assert!(msg.contains("the limit of twenty (20) is reached"), "{msg}");
    // The readdress was tried once and nothing else was written.
    let w = s.writes();
    assert_eq!(w.len(), 1, "{w:?}");
    assert!(w[0].starts_with("decisions readdress"), "{w:?}");
}

#[test]
fn a_question_passes_up_to_the_run_that_took_over_the_dispatcher() {
    // director was superseded by director2 through koto's fence: the
    // question passes up to director2, not to the fenced director.
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    let chain = json!({"v": 1, "stretches": [{"members": [
        {"name": "director", "joined_by": null},
        {"name": "director2", "joined_by": "supersede"}
    ]}]})
    .to_string();
    s.write("chain/director", &chain);
    s.write("chain/director2", &chain);
    let out = pass_up(
        &s,
        &["--ground", "changes-scope", "--attempt", "000000000001"],
    )
    .assert()
    .success()
    .get_output()
    .clone();
    let j = json(&out.stdout);
    assert_eq!(j["to"], json!("session:director2"));
    let w = s.writes();
    assert!(
        w.iter()
            .any(|r| r.starts_with("decisions readdress") && r.contains("--to session:director2")),
        "{w:?}"
    );
}

#[test]
fn a_pass_up_with_no_live_dispatcher_is_refused_and_goes_to_the_owner_when_asked() {
    // director was cancelled and nothing dispatched it: no dispatcher can
    // take the question, so the refusal names the owner as the way on, and
    // --to person:owner takes it there.
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    s.write(
        "hierarchy/director",
        json!({"v": 1, "members": [
            {"name": "director", "kind": "koto_session", "alive": false, "close_kind": "cancelled"}
        ]})
        .to_string(),
    );
    let j = refused(
        &s,
        &["--ground", "changes-scope", "--attempt", "000000000001"],
        "to",
    );
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("director"), "{msg}");
    assert!(msg.contains("--to person:owner"), "{msg}");
    assert!(!msg.contains("session:<name>"), "{msg}");
    let out = pass_up(
        &s,
        &[
            "--ground",
            "changes-scope",
            "--attempt",
            "000000000001",
            "--to",
            "person:owner",
        ],
    )
    .assert()
    .success()
    .get_output()
    .clone();
    assert_eq!(json(&out.stdout)["to"], json!("person:owner"));
}

// ---------------------------------------------------------------------------
// A run linked by hand to a name koto holds nothing for (#3019)

/// The name `manager`'s own link gives, which koto holds nothing for.
const SEAT: &str = "director_lead-1a2b3c4d";
/// The anchor holding `manager`, and the one it was dispatched from.
const HELD_IN: &str = "anchor-manager";
const ABOVE: &str = "anchor-director";

fn koto_fails(s: &Standin, call: &str, code: &str, error: &str) {
    let path = s.data.join("fail");
    let mut all = std::fs::read_to_string(&path).unwrap_or_default();
    all.push_str(&format!("{call}|{code}|{error}\n"));
    std::fs::write(path, all).unwrap();
}

fn not_held(s: &Standin, name: &str) {
    koto_fails(
        s,
        &format!("session origin {name}"),
        "session_not_found",
        "the session does not exist",
    );
}

/// A link of `manager`'s, as koto keeps it in the run's context.
fn link(s: &Standin, kind: &str, peer: &str, at: &str) {
    s.write(
        &format!("context/manager/koto/links/{kind}/{peer}"),
        json!({"v": 1, "session": peer, "at": at}).to_string(),
    );
}

fn run_origin(s: &Standin, dispatcher: &str) {
    s.write(
        "origin/manager",
        json!({"session": "manager", "via": null, "origin": {
            "state": "dispatched", "dispatcher": dispatcher, "dispatcher_kind": "workflow"}})
        .to_string(),
    );
}

fn anchor_origin(s: &Standin, origin: Value) {
    s.write(
        &format!("origin/{HELD_IN}"),
        json!({"session": HELD_IN, "via": HELD_IN, "origin": origin}).to_string(),
    );
}

/// `manager`, linked by hand to SEAT, held by an anchor that was dispatched
/// from ABOVE.
fn linked_to_a_seat() -> Standin {
    let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
    run_origin(&s, SEAT);
    not_held(&s, SEAT);
    link(&s, "dispatched-by", SEAT, "2026-12-20T10:00:05Z");
    link(&s, "held-by", HELD_IN, "2026-12-20T10:00:00Z");
    anchor_origin(
        &s,
        json!({"state": "dispatched", "dispatcher": ABOVE, "dispatcher_kind": "anchor"}),
    );
    s
}

const WITH_ATTEMPT: [&str; 4] = ["--ground", "changes-scope", "--attempt", "000000000001"];

/// Pass up with no `--to`; the recipient printed, which is the one recorded.
fn goes_to(s: &Standin) -> String {
    let out = pass_up(s, &WITH_ATTEMPT).output().unwrap();
    assert!(
        out.status.success(),
        "pass-up failed: {}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    let to = json(&out.stdout)["to"].as_str().unwrap().to_string();
    let w = s.writes();
    assert_eq!(w.len(), 1, "{w:?}");
    assert!(w[0].starts_with("decisions readdress"), "{w:?}");
    assert!(w[0].contains(&format!("--to {to}")), "{w:?}");
    to
}

/// Pass up with no `--to` is refused with `exit` and nothing recorded, and
/// `--to person:owner` still goes through. Returns the refusal's message.
fn stops(s: &Standin, exit: i32) -> String {
    let out = pass_up(s, &WITH_ATTEMPT).output().unwrap();
    let text = String::from_utf8_lossy(&out.stdout).into_owned();
    assert_eq!(out.status.code(), Some(exit), "{text}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    let mut owner = WITH_ATTEMPT.to_vec();
    owner.extend(["--to", "person:owner"]);
    pass_up(s, &owner).assert().success();
    text
}

#[test]
fn a_link_to_a_name_koto_does_not_hold_passes_up_to_the_holding_anchors_dispatcher() {
    let s = linked_to_a_seat();
    assert_eq!(goes_to(&s), format!("anchor:{ABOVE}"));
}

#[test]
fn past_such_a_link_to_takes_that_dispatcher_and_no_other_session() {
    let s = linked_to_a_seat();
    for to in [
        format!("session:{SEAT}"),
        format!("anchor:{HELD_IN}"),
        "session:w2".to_string(),
        "anchor:anchor-other".to_string(),
    ] {
        let mut args = WITH_ATTEMPT.to_vec();
        args.extend(["--to", to.as_str()]);
        let j = refused(&s, &args, "to");
        // The refusal names what is taken instead.
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(msg.contains(&format!("anchor:{ABOVE}")), "{to}: {msg}");
    }
    let to = format!("anchor:{ABOVE}");
    let mut args = WITH_ATTEMPT.to_vec();
    args.extend(["--to", to.as_str()]);
    pass_up(&s, &args).assert().success();
}

#[test]
fn with_the_wrong_link_first_the_question_goes_to_the_dispatcher_koto_holds() {
    let s = linked_to_a_seat();
    link(&s, "dispatched-by", "director", "2026-12-20T10:00:09Z");
    assert_eq!(goes_to(&s), "session:director");
}

#[test]
fn with_the_right_link_first_the_question_goes_to_it_and_no_link_is_read() {
    let s = linked_to_a_seat();
    run_origin(&s, "director");
    link(&s, "dispatched-by", "director", "2026-12-20T10:00:01Z");
    assert_eq!(goes_to(&s), "session:director");
    let log = s.log();
    assert!(!log.iter().any(|l| l.starts_with("context ")), "{log:?}");
}

#[test]
fn two_other_links_koto_holds_are_refused_whichever_was_written_first() {
    for (first, second) in [("a-run", "z-run"), ("z-run", "a-run")] {
        let s = linked_to_a_seat();
        link(&s, "dispatched-by", first, "2026-12-20T10:00:08Z");
        link(&s, "dispatched-by", second, "2026-12-20T10:00:09Z");
        let text = stops(&s, 1);
        assert!(text.contains("a-run") && text.contains("z-run"), "{text}");
    }
    // Neither is taken with --to either: koto's origin names neither.
    let s = linked_to_a_seat();
    link(&s, "dispatched-by", "a-run", "2026-12-20T10:00:08Z");
    link(&s, "dispatched-by", "z-run", "2026-12-20T10:00:09Z");
    for to in ["session:a-run", "session:z-run"] {
        let mut args = WITH_ATTEMPT.to_vec();
        args.extend(["--to", to]);
        refused(&s, &args, "to");
    }
}

#[test]
fn a_cancelled_dispatcher_found_past_the_link_is_stepped_past_as_any_other() {
    let s = linked_to_a_cancelled_run_too();
    assert_eq!(goes_to(&s), "session:director");
}

#[test]
fn a_read_that_fails_never_goes_past_the_link() {
    // Whether koto holds the linked name, the run's links, whether it holds
    // another link's name, the anchor's origin, and whether it holds the
    // anchor's dispatcher.
    for call in [
        format!("session origin {SEAT}"),
        "context list manager".to_string(),
        "session origin other-run".to_string(),
        format!("session origin {HELD_IN}"),
        format!("session origin {ABOVE}"),
    ] {
        let s = linked_to_a_seat();
        // Not `director`: a failure is matched by prefix, and SEAT starts so.
        if call.ends_with(" other-run") {
            link(&s, "dispatched-by", "other-run", "2026-12-20T10:00:09Z");
        }
        // The first matching line answers, so this one goes on top.
        let rest = std::fs::read_to_string(s.data.join("fail")).unwrap();
        s.write(
            "fail",
            format!("{call}|session_lookup_failed|the store could not be reached\n{rest}"),
        );
        let text = stops(&s, 4);
        assert!(text.contains("could not be reached"), "{call}: {text}");
    }
}

/// `linked_to_a_seat`, with a second link to `old`, a run koto holds as
/// cancelled, itself dispatched by `director`.
fn linked_to_a_cancelled_run_too() -> Standin {
    let s = linked_to_a_seat();
    link(&s, "dispatched-by", "old", "2026-12-20T10:00:09Z");
    s.write(
        "hierarchy/old",
        json!({"v": 1, "unreadable": [], "members": [
            {"name": "old", "kind": "koto_session", "alive": false, "close_kind": "cancelled"}
        ]})
        .to_string(),
    );
    s.write(
        "origin/old",
        json!({"session": "old", "via": null, "origin": {
            "state": "dispatched", "dispatcher": "director", "dispatcher_kind": "workflow"}})
        .to_string(),
    );
    s
}

#[test]
fn a_liveness_read_that_fails_never_goes_past_the_link() {
    // `newer` names no predecessor back, so the carry isn't one, and with
    // every read answered the walk goes on to `director`.
    let carried = || {
        let s = linked_to_a_cancelled_run_too();
        s.write("context/old/coord/carried-by", "newer\n");
        s.write("context/newer/other", "");
        s
    };
    assert_eq!(goes_to(&carried()), "session:director");
    for call in [
        "session chain old",
        "session hierarchy old",
        "context list old",
        "context get old coord/carried-by",
        "context list newer",
        "session chain director",
    ] {
        let s = carried();
        koto_fails(
            &s,
            call,
            "session_lookup_failed",
            "the store could not be reached",
        );
        let text = stops(&s, 4);
        assert!(text.contains("could not be reached"), "{call}: {text}");
    }
}

#[test]
fn a_liveness_read_that_times_out_never_goes_past_the_link() {
    let s = linked_to_a_cancelled_run_too();
    s.write("sleep", "session hierarchy old\n");
    let text = stops(&s, 6);
    assert!(text.contains("koto_timeout"), "{text}");
}

#[test]
fn an_incomplete_liveness_read_never_goes_past_the_link() {
    for (file, body) in [
        ("chain/old", r#"{"stretches":[]}"#),
        (
            "chain/old",
            r#"{"stretches":[{"complete":false,"members":[{"name":"old"}]}]}"#,
        ),
        ("hierarchy/old", "{}"),
        (
            "hierarchy/old",
            r#"{"unreadable":[{"name":"old"}],"members":[{"name":"old","alive":true,"close_kind":null}]}"#,
        ),
        (
            "hierarchy/old",
            r#"{"members":[{"name":"old","alive":true,"close_kind":null}]}"#,
        ),
        (
            "hierarchy/old",
            r#"{"unreadable":[],"members":[{"name":"old","alive":true}]}"#,
        ),
        ("origin/director", "{}"),
    ] {
        let s = linked_to_a_cancelled_run_too();
        s.write(file, body);
        let text = stops(&s, 1);
        assert!(text.contains("came back incomplete"), "{file}: {text}");
    }
}

/// `koto session chain` for `members`, oldest first, each superseding the one
/// before it, as koto prints it from any of `from`.
fn superseded(s: &Standin, members: &[&str], from: &[&str]) {
    let ms: Vec<Value> = members
        .iter()
        .enumerate()
        .map(|(i, m)| {
            json!({"name": m, "joined_by": if i == 0 { Value::Null } else { json!("supersede") },
                   "newest": i + 1 == members.len()})
        })
        .collect();
    let c = json!({"v": 1, "stretches": [{"complete": true, "stop": null, "members": ms}]});
    for m in from {
        s.write(&format!("chain/{m}"), c.to_string());
    }
}

const NO_CHAIN: &str = r#"{"stretches":[{"complete":false,"members":[]}]}"#;

#[test]
fn past_the_link_a_superseded_dispatcher_needs_the_runs_own_chain_read() {
    // `newer` took over from `old`, which the run also links to. Whether
    // `newer` is the run's dispatcher or one of its own successors is in the
    // run's own chain.
    let taken_over = || {
        let s = linked_to_a_seat();
        link(&s, "dispatched-by", "old", "2026-12-20T10:00:09Z");
        superseded(&s, &["old", "newer"], &["old", "newer"]);
        s
    };
    assert_eq!(goes_to(&taken_over()), "session:newer");

    let s = taken_over();
    koto_fails(
        &s,
        "session chain manager",
        "session_lookup_failed",
        "the store could not be reached",
    );
    assert!(stops(&s, 4).contains("could not be reached"));

    let s = taken_over();
    s.write("chain/manager", NO_CHAIN);
    let text = stops(&s, 1);
    assert!(
        text.contains("succession chain for manager came back incomplete"),
        "{text}"
    );
}

#[test]
fn past_the_link_a_takeover_with_no_dispatcher_needs_its_chain_read() {
    // `old` is cancelled and took over from `before`; neither has an origin,
    // so the walk asks what `before` took over from.
    let taken_over = || {
        let s = linked_to_a_cancelled_run_too();
        s.write(
            "origin/old",
            r#"{"session":"old","via":null,"origin":{"state":"none"}}"#,
        );
        superseded(&s, &["before", "old"], &["old"]);
        s
    };
    assert!(stops(&taken_over(), 1).contains("no live dispatcher was found"));

    let s = taken_over();
    koto_fails(
        &s,
        "session chain before",
        "session_lookup_failed",
        "the store could not be reached",
    );
    assert!(stops(&s, 4).contains("could not be reached"));

    let s = taken_over();
    s.write("chain/before", NO_CHAIN);
    let text = stops(&s, 1);
    assert!(
        text.contains("succession chain for before came back incomplete"),
        "{text}"
    );
}

#[test]
fn a_carry_list_that_is_not_a_list_of_keys_never_goes_past_the_link() {
    for name in ["old", "newer"] {
        for body in [r#"{"keys": []}"#, "[1]"] {
            let s = linked_to_a_cancelled_run_too();
            s.write("context/old/coord/carried-by", "newer\n");
            s.write("context/newer/other", "");
            s.write(&format!("context-list/{name}"), body);
            let text = stops(&s, 4);
            assert!(text.contains("printed no list of keys"), "{name}: {text}");
        }
    }
}

#[test]
fn a_dispatcher_kotos_origin_names_is_still_taken_when_its_liveness_is_unread() {
    let s = linked_to_a_seat();
    run_origin(&s, "worker");
    koto_fails(&s, "session chain worker", "koto_error", "no answer");
    koto_fails(&s, "session hierarchy worker", "koto_error", "no answer");
    assert_eq!(goes_to(&s), "session:worker");
}

#[test]
fn a_link_of_the_runs_to_itself_is_no_dispatcher() {
    let s = linked_to_a_seat();
    link(&s, "dispatched-by", "manager", "2026-12-20T10:00:09Z");
    assert_eq!(goes_to(&s), format!("anchor:{ABOVE}"));
}

#[test]
fn a_read_that_times_out_never_goes_past_the_link() {
    let s = linked_to_a_seat();
    s.write("sleep", format!("session origin {HELD_IN}\n"));
    let text = stops(&s, 6);
    assert!(text.contains("koto_timeout"), "{text}");
}

#[test]
fn an_incomplete_read_never_goes_past_the_link() {
    // The anchor's origin with no origin in it.
    let s = linked_to_a_seat();
    s.write(&format!("origin/{HELD_IN}"), "{}");
    assert!(stops(&s, 1).contains(SEAT));
}

#[test]
fn a_link_list_that_is_not_a_list_of_keys_never_goes_past_the_link() {
    let s = linked_to_a_seat();
    s.write("context-list/manager", r#"{"keys": []}"#);
    assert!(stops(&s, 1).contains("links could not be read"));
}

#[test]
fn the_refusals_advice_holds_for_an_outside_scope_question() {
    let s = linked_to_a_seat();
    anchor_origin(&s, json!({"state": "none"}));
    let outside = ["--ground", "outside-scope", "--attempt", "000000000001"];
    let j = refused(&s, &outside, "to");
    // The owner takes no outside-scope question, so the message says to
    // change the ground too, and doing both goes through.
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(
        msg.contains("--to person:owner, with a --ground other than outside-scope"),
        "{msg}"
    );
    stops(&s, 1);
}

#[test]
fn two_holding_anchors_are_taken_only_when_they_name_one_dispatcher() {
    for (second, to) in [
        (ABOVE, Some(format!("anchor:{ABOVE}"))),
        ("anchor-elsewhere", None),
    ] {
        let s = linked_to_a_seat();
        link(&s, "held-by", "anchor-a-later", "2026-12-20T11:00:00Z");
        s.write(
            "origin/anchor-a-later",
            json!({"session": "anchor-a-later", "via": "anchor-a-later", "origin": {
                "state": "dispatched", "dispatcher": second, "dispatcher_kind": "anchor"}})
            .to_string(),
        );
        match to {
            Some(to) => assert_eq!(goes_to(&s), to),
            None => assert!(stops(&s, 1).contains("anchor-elsewhere")),
        }
    }
}

#[test]
fn a_holding_anchor_that_names_no_dispatcher_koto_holds_is_refused() {
    let gone = json!({"state": "dispatched", "dispatcher": ABOVE, "dispatcher_kind": "anchor"});
    for (origin, unheld) in [
        (json!({"state": "none"}), None),
        (
            json!({"state": "unrecorded", "named": ABOVE, "reason": "link not found"}),
            None,
        ),
        (gone.clone(), Some(ABOVE)),
        (gone.clone(), Some(HELD_IN)),
    ] {
        let s = linked_to_a_seat();
        anchor_origin(&s, origin.clone());
        if let Some(n) = unheld {
            not_held(&s, n);
        }
        let text = stops(&s, 1);
        assert!(text.contains(SEAT), "{origin}: {text}");
        assert!(text.contains("--to person:owner"), "{origin}: {text}");
        // It asks for no name the --to check would refuse.
        assert!(!text.contains("Give the koto session"), "{text}");
    }
}

#[test]
fn a_run_no_anchor_holds_is_refused() {
    let s = linked_to_a_seat();
    std::fs::remove_dir_all(s.data.join("context/manager/koto/links/held-by")).unwrap();
    assert!(stops(&s, 1).contains(SEAT));
    // A held-by link to a session that is no anchor holds nothing either.
    let s = linked_to_a_seat();
    s.write(
        &format!("origin/{HELD_IN}"),
        json!({"session": HELD_IN, "via": null, "origin": {
            "state": "dispatched", "dispatcher": "director", "dispatcher_kind": "workflow"}})
        .to_string(),
    );
    assert!(stops(&s, 1).contains(SEAT));
}

#[test]
fn an_unheld_name_that_is_not_the_runs_own_link_is_refused() {
    // The name came from the anchor holding the run, so there is no bad link
    // of the run's own to go past.
    let s = linked_to_a_seat();
    std::fs::remove_dir_all(s.data.join("context/manager/koto/links/dispatched-by")).unwrap();
    link(&s, "dispatched-by", "director", "2026-12-20T10:00:09Z");
    assert!(stops(&s, 1).contains(SEAT));
}

#[test]
fn a_raise_still_refuses_a_dispatcher_koto_does_not_hold() {
    let s = linked_to_a_seat();
    undecided_attempt(&s, "manager");
    let file = s.file("c.json", good().to_string());
    let out = s
        .cmd(&[
            "raise",
            "--in",
            "manager",
            "--content",
            &file,
            "--attempt",
            "000000000001",
        ])
        .output()
        .unwrap();
    assert_eq!(out.status.code(), Some(1));
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_question_that_says_what_it_asks_for_passes_up_as_any_other() {
    for to in [&[][..], &["--to", "person:owner"][..]] {
        same_with_declared_keys(|stored| {
            let s = setup(&att("000000000001", "manager", "undecided", Q), "decision");
            s.attach_content(Q, stored);
            let mut args = vec!["--ground", "changes-scope", "--attempt", "000000000001"];
            args.extend_from_slice(to);
            let out = pass_up(&s, &args).output().unwrap();
            (out, s.writes())
        });
    }
}
