//! `shirabe question answer` when koto refuses the owner's answer because of
//! where the asking session runs, against the koto stand-in.
//!
//! koto refuses it with `session_elsewhere` when the session runs in another
//! koto home, and with `session_place_unread` when it can't tell. Nothing is
//! recorded either way, and the command says so, passes on what koto printed
//! and says what to do next.

mod guard_records;
mod question_support;

use std::path::Path;
use std::process::Output;

use guard_records::{now_ms, stamp};
use question_support::{good, header, json, stored_of, Standin};
use serde_json::{json, Value};

const QUESTION: &str = "sid-solo/000000000001";
const HID: &str = "shirabe-answer-place-test";
const CALL: &str = "toolu_pick";
const KOTO_SAYS: &str = "koto's own words";
/// The reasons a later look may not meet.
const PASSING: [&str; 3] = ["timeout", "unreachable", "throttled"];
/// The reasons waiting doesn't change, with one no koto prints.
const LASTING: [&str; 4] = ["denied", "unreadable", "copied_home", "a_new_reason"];

/// How the owner gave the answer.
#[derive(Clone, Copy, PartialEq)]
enum Given {
    Picked,
    /// `--typed --option Postgres`
    TypedOption,
    /// `--typed --words`
    TypedWords,
}
use Given::*;

const EVERY_WAY: [Given; 3] = [Picked, TypedOption, TypedWords];

impl Given {
    fn not_recorded(self) -> &'static str {
        match self {
            Picked => "The answer isn't recorded and the question is still open.",
            _ => "The reply isn't recorded, and the question is still open.",
        }
    }
    /// What the owner is told of their own answer: only a pick is repeated.
    fn repeated(self) -> &'static str {
        match self {
            Picked => " You picked: Postgres.",
            _ => "",
        }
    }
}

/// The owner typed, and in the same turn picked `reply` in a prompt.
fn rows(reply: &str) -> Vec<Value> {
    let at = |ago: i64| stamp(now_ms() - ago);
    vec![
        json!({"type": "user", "isSidechain": false, "uuid": "m1", "timestamp": at(3000),
            "promptId": "P1", "turnPromptId": "P1", "turnPosition": {"promptIndex": 1, "turnIndex": 1},
            "turnOrigin": "human", "origin": {"kind": "human"}, "promptSource": "typed",
            "message": {"role": "user", "content": "Postgres"}}),
        json!({"type": "assistant", "isSidechain": false, "uuid": "m2", "timestamp": at(2000),
            "message": {"role": "assistant", "content": [{"type": "tool_use", "id": CALL,
                "name": "AskUserQuestion", "input": {"questions": [
                    {"header": header(QUESTION), "question": "Which one?", "options": []}]}}]}}),
        json!({"type": "user", "isSidechain": false, "uuid": "m3", "timestamp": at(1000),
            "promptId": "P1",
            "toolUseResult": {"questions": [{"question": "Which one?"}], "answers": {"Which one?": reply}},
            "message": {"role": "user", "content": [
                {"type": "tool_result", "tool_use_id": CALL, "content": "answered"}]}}),
    ]
}

/// A session whose owner answered, and a koto that refuses the answer with
/// `refusal`, exiting `exit`.
fn refusing(given: Given, reply: &str, refusal: Value, exit: u8) -> Standin {
    let s = Standin::new();
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write("typed-flag", "");
    s.write("answer-refusal.json", refusal.to_string());
    s.write("fail-exit", exit.to_string());
    let dir = s.root.join("account/.claude/projects/answer-place");
    std::fs::create_dir_all(&dir).unwrap();
    let record = dir.join(format!("{HID}.jsonl"));
    if given == Picked {
        let text: String = rows(reply).iter().map(|r| format!("{r}\n")).collect();
        std::fs::write(record, text).unwrap();
    } else {
        s.write("version", "0.65.0");
        let typed = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../hooks/testdata/question-guard")
            .join("typed-later-turn.record.jsonl");
        guard_records::place_record(&typed, &record);
    }
    s
}

fn elsewhere(machine: Value) -> Value {
    json!({"code": "session_elsewhere", "command": "decisions answer", "error": KOTO_SAYS,
           "field": null, "session": "solo", "machine": machine})
}

fn unread(reason: Value) -> Value {
    json!({"code": "session_place_unread", "command": "decisions answer", "error": KOTO_SAYS,
           "field": null, "session": "solo", "reason": reason})
}

fn answer(s: &Standin, given: Given) -> Output {
    let mut args = vec!["answer", QUESTION, "--in", "manager"];
    args.extend_from_slice(match given {
        Picked => &["--call", CALL, "--position", "1"],
        TypedOption => &["--typed", "--option", "Postgres"],
        TypedWords => &["--typed", "--words"],
    });
    s.cmd(&args)
        .env("SHIRABE_PRE_ACTION_HOOK", "off")
        .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .output()
        .unwrap()
}

/// How often koto was asked to record the answer.
fn tries(s: &Standin) -> usize {
    s.log()
        .iter()
        .filter(|l| l.starts_with("decisions answer") && !l.contains("--help"))
        .count()
}

fn holds_kept_answers(dir: &Path) -> bool {
    std::fs::read_dir(dir).unwrap().flatten().any(|e| {
        e.file_name() == "kept-answers" || (e.path().is_dir() && holds_kept_answers(&e.path()))
    })
}

/// The answer was refused after one try, with exit 4, and nothing on this
/// machine holds it: the error printed.
#[track_caller]
fn refused(s: &Standin, given: Given, code: &str) -> Value {
    let out = answer(s, given);
    let said = String::from_utf8_lossy(&out.stdout);
    assert_eq!(out.status.code(), Some(4), "{said}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["code"], json!(code), "{e}");
    assert_eq!(e["session"], json!("solo"), "{e}");
    assert_eq!(tries(s), 1, "{:?}", s.log());
    for field in ["kept", "relay_command", "root"] {
        assert!(e.get(field).is_none(), "{field}: {e}");
    }
    assert!(!holds_kept_answers(&s.root), "the answer was kept");
    let message = e["message"].as_str().unwrap();
    assert!(message.contains(KOTO_SAYS), "{e}");
    assert!(message.contains(given.not_recorded()), "{e}");
    e
}

#[test]
fn an_answer_for_a_session_elsewhere_names_the_machine_to_give_it_on() {
    for given in EVERY_WAY {
        let s = refusing(given, "Postgres", elsewhere(json!("desk")), 2);
        let e = refused(&s, given, "session_elsewhere");
        assert_eq!(e["machine"], json!("desk"), "{e}");
        assert_eq!(e["cause_kind"], json!("refused"), "{e}");
        assert_eq!(
            e["next"],
            json!(format!(
                "{}{} Give that answer on machine 'desk', where the asking session runs.",
                given.not_recorded(),
                given.repeated()
            ))
        );
        assert!(e.get("retry").is_none(), "{e}");
        assert!(e.get("retry_command").is_none(), "{e}");
    }
}

#[test]
fn a_machine_koto_doesnt_know_is_said_to_be_unknown() {
    for given in EVERY_WAY {
        let s = refusing(given, "Postgres", elsewhere(Value::Null), 2);
        let e = refused(&s, given, "session_elsewhere");
        assert_eq!(e.get("machine"), Some(&Value::Null), "{e}");
        assert_eq!(
            e["next"],
            json!(format!(
                "{}{} Give that answer on the machine where the asking session runs; koto doesn't know its name.",
                given.not_recorded(),
                given.repeated()
            ))
        );
    }
}

#[test]
fn a_passing_reason_carries_the_command_to_run_once_more() {
    for given in EVERY_WAY {
        for reason in PASSING {
            let s = refusing(given, "Postgres", unread(json!(reason)), 3);
            let e = refused(&s, given, "session_place_unread");
            assert_eq!(e["reason"], json!(reason), "{e}");
            // A typed reply's refusal carries no other `cause_kind` than
            // `refused`.
            let cause = (given == Picked).then(|| json!("unread"));
            assert_eq!(e.get("cause_kind"), cause.as_ref(), "{e}");
            let command = e["retry_command"].as_str().unwrap();
            let next = e["next"].as_str().unwrap();
            assert!(
                next.contains(&format!(
                    "koto couldn't tell where the asking session runs ({reason}). Run this command once more in this turn: {command}."
                )),
                "{e}"
            );
            assert!(next.starts_with(given.not_recorded()), "{e}");

            // The command runs as printed, and records the answer once koto
            // can tell.
            std::fs::remove_file(s.data.join("answer-refusal.json")).unwrap();
            std::fs::remove_file(s.data.join("fail-exit")).unwrap();
            s.write(
                "show-answer.json",
                r#"{"v":1,"id":"000000000009","session":"manager","reading":"verified","decision":{"text":"Postgres"}}"#,
            );
            let argv: Vec<&str> = e["retry"]
                .as_array()
                .unwrap()
                .iter()
                .map(|w| w.as_str().unwrap())
                .collect();
            assert_eq!(argv[..3], ["shirabe", "question", "answer"]);
            let out = s
                .cmd(&argv[2..])
                .env("SHIRABE_PRE_ACTION_HOOK", "off")
                .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
                .env("CLAUDE_CODE_SESSION_ID", HID)
                .output()
                .unwrap();
            let said = String::from_utf8_lossy(&out.stdout);
            assert_eq!(out.status.code(), Some(0), "{said}");
        }
    }
}

#[test]
fn any_other_reason_passes_on_kotos_message_and_offers_no_retry() {
    for given in EVERY_WAY {
        let reasons = LASTING.iter().map(|r| json!(r)).chain([Value::Null]);
        for reason in reasons {
            let s = refusing(given, "Postgres", unread(reason.clone()), 3);
            let e = refused(&s, given, "session_place_unread");
            assert_eq!(e.get("reason"), Some(&reason), "{e}");
            assert_eq!(e["cause_kind"], json!("refused"), "{e}");
            assert!(e.get("retry").is_none(), "{e}");
            assert!(e.get("retry_command").is_none(), "{e}");
            assert_eq!(
                e["next"],
                json!(format!(
                    "{}{} koto says: {KOTO_SAYS}",
                    given.not_recorded(),
                    given.repeated()
                ))
            );
        }
    }
}

#[test]
fn a_pick_shaped_like_a_secret_is_refused_before_koto_is_asked() {
    let secret = format!("ghp_{}", "a1B2".repeat(9));
    let s = refusing(Picked, &secret, elsewhere(json!("desk")), 2);
    let out = answer(&s, Picked);
    let said = String::from_utf8_lossy(&out.stdout);
    assert_eq!(out.status.code(), Some(1), "{said}");
    assert!(said.contains("has the shape of a secret"), "{said}");
    assert!(!said.contains(&secret), "{said}");
    assert_eq!(tries(&s), 0, "{:?}", s.log());
    assert!(!holds_kept_answers(&s.root), "the answer was kept");
}

#[test]
fn a_machine_name_is_printed_as_plain_text() {
    let s = refusing(
        Picked,
        "Postgres",
        elsewhere(json!("desk\u{1b}[2J\n`x`")),
        2,
    );
    let e = refused(&s, Picked, "session_elsewhere");
    for field in ["machine", "next"] {
        let text = e[field].as_str().unwrap();
        assert!(!text.contains(['\u{1b}', '\n']), "{e}");
        assert!(text.contains("\\`x\\`"), "{e}");
    }
}
