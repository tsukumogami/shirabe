//! `shirabe question answer` for a prompt that stayed open for hours, against
//! the koto stand-in.
//!
//! The question guard lets a turn no person typed open a prompt while a person
//! typed in the session within the last 30 minutes. `answer` applies the same
//! rule as of the same moment, the one the prompt was opened at: the harness's
//! own record of the prompt's call says when that was. Nothing written after
//! the call counts, whatever time it carries.
//!
//! The record is read where koto reads it, under the account's home, which
//! `KOTO_TEST_ACCOUNT_HOME` points at a directory under the stand-in's root.

mod guard_records;
mod question_support;

use std::process::Output;

use guard_records::{now_ms, queued_command, stamp};
use question_support::{good, header, json, stored_of, Standin};
use serde_json::{json, Value};

const QUESTION: &str = "sid-solo/000000000001";
const HID: &str = "shirabe-long-open-test";
const CALL: &str = "toolu_pick";
const MIN: i64 = 60_000;
const HOUR: i64 = 60 * MIN;
/// `CLAUDE_CODE_SESSION_ATTENDED`: attended, unattended and neither.
const MODES: [Option<&str>; 3] = [Some("1"), Some("0"), None];
/// Whether `answer` runs in the pick's own turn or in a later one.
const TURNS: [bool; 2] = [false, true];

/// An entry that starts turn `turn`, or belongs to it.
fn user(turn: &str, index: u64, at: i64, labels: Value) -> Value {
    let mut e = json!({
        "type": "user", "isSidechain": false, "promptId": turn, "turnPromptId": turn,
        "turnPosition": {"promptIndex": index, "turnIndex": index},
        "timestamp": stamp(at), "uuid": format!("{turn}-{at}"),
        "message": {"role": "user", "content": "text"},
    });
    e.as_object_mut()
        .unwrap()
        .extend(labels.as_object().unwrap().clone());
    e
}

fn typed(turn: &str, index: u64, at: i64) -> Value {
    let labels =
        json!({"turnOrigin": "human", "origin": {"kind": "human"}, "promptSource": "typed"});
    user(turn, index, at, labels)
}

fn peer(turn: &str, index: u64, at: i64) -> Value {
    let labels = json!({"turnOrigin": "peer", "origin": {"kind": "peer"}, "promptSource": "system", "isMeta": true});
    user(turn, index, at, labels)
}

/// The entry a compaction inside a peer's turn adds to it.
fn compacted(turn: &str, index: u64, at: i64) -> Value {
    user(turn, index, at, json!({"turnOrigin": "peer"}))
}

fn notice(turn: &str, index: u64, at: i64) -> Value {
    let labels = json!({"turnOrigin": "task_notification", "origin": {"kind": "task-notification"}, "promptSource": "system"});
    user(turn, index, at, labels)
}

/// A message the person typed while a turn was running.
fn queued(at: i64) -> Value {
    let a = json!({"prompt": "while the prompt is open", "origin": {"kind": "human"}});
    let mut e: Value = serde_json::from_str(&queued_command(a, &stamp(at))).unwrap();
    e["uuid"] = json!(format!("queued-{at}"));
    e
}

fn ask(at: i64) -> Value {
    json!({"type": "assistant", "isSidechain": false, "timestamp": stamp(at),
    "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": CALL, "name": "AskUserQuestion", "input": {"questions": [
            {"header": header(QUESTION), "question": "Which one?", "options": []}
        ]}}
    ]}})
}

/// The prompt's result, holding what the person picked or typed into it.
fn replied(turn: &str, at: i64, reply: &str) -> Value {
    json!({
        "type": "user", "isSidechain": false, "promptId": turn,
        "timestamp": stamp(at), "uuid": "the-reply",
        "message": {"role": "user", "content": [
            {"type": "tool_result", "tool_use_id": CALL, "content": "answered"}
        ]},
        "permissionDecision": {"decision": "accept", "source": "user_temporary"},
        "toolUseResult": {"questions": [], "answers": {"Which one?": reply}},
    })
}

/// A person typed, two messages from other sessions each started a turn, and
/// the second turn was compacted before it opened its prompt at `opened`,
/// `gap` after the person had typed.
fn untyped_turn(opened: i64, gap: i64) -> Vec<Value> {
    let last = opened - gap;
    vec![
        typed("P1", 1, last - 5 * MIN),
        typed("P2", 2, last),
        peer("P3", 3, last + MIN),
        peer("P4", 4, opened - 5 * MIN),
        compacted("P4", 4, opened - 2 * MIN),
        ask(opened),
    ]
}

/// [`untyped_turn`], then `while_open`, then `reply` a minute ago.
fn long_open(opened: i64, gap: i64, while_open: &[Value], reply: &str) -> Vec<Value> {
    let mut rows = untyped_turn(opened, gap);
    rows.extend_from_slice(while_open);
    rows.push(replied("P4", now_ms() - MIN, reply));
    rows
}

/// The question served, and this harness session's record holding `rows`; with
/// `later`, a notice has started another turn since.
fn session(rows: &[Value], later: bool) -> Standin {
    let s = Standin::new();
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write(
        "show-answer.json",
        r#"{"v":1,"id":"000000000009","session":"manager","reading":"verified","decision":{"text":"Postgres"}}"#,
    );
    // A pick from an earlier turn needs koto to say it left nothing unread.
    const PRINTED: &str = "history/sid-solo_000000000001";
    let mut h = json(&std::fs::read(s.data.join(PRINTED)).unwrap());
    h["unread"] = json!([]);
    s.write(PRINTED, h.to_string());
    let mut rows = rows.to_vec();
    if later {
        rows.push(notice("P9", 9, now_ms()));
    }
    write_rows(&s, &rows);
    s
}

fn write_rows(s: &Standin, rows: &[Value]) {
    let dir = s.root.join("account/.claude/projects/long-open");
    std::fs::create_dir_all(&dir).unwrap();
    let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
    std::fs::write(dir.join(format!("{HID}.jsonl")), text).unwrap();
}

fn answer(s: &Standin, attended: Option<&str>, call: &str, more: &[&str]) -> Output {
    let mut args = vec!["answer", QUESTION, "--in", "manager"];
    args.extend(["--call", call, "--position", "1"]);
    args.extend_from_slice(more);
    let mut c = s.cmd(&args);
    c.env("SHIRABE_PRE_ACTION_HOOK", "off")
        .env("CLAUDE_CODE_SESSION_ID", HID);
    if let Some(v) = attended {
        c.env("CLAUDE_CODE_SESSION_ATTENDED", v);
    }
    c.output().unwrap()
}

fn answers(s: &Standin) -> usize {
    s.log()
        .iter()
        .filter(|l| l.starts_with("decisions answer") && !l.contains("--help"))
        .count()
}

/// `answer` recorded the reply in every run mode, in the reply's own turn and
/// in a later one.
#[track_caller]
fn recorded_everywhere(what: &str, rows: &[Value]) {
    for later in TURNS {
        for mode in MODES {
            let s = session(rows, later);
            let out = answer(&s, mode, CALL, &[]);
            let said = String::from_utf8_lossy(&out.stdout);
            let case = format!("{what}, later turn: {later}, attended: {mode:?}");
            assert_eq!(
                out.status.code(),
                Some(0),
                "{case}: the pick was refused: {said}"
            );
            assert_eq!(answers(&s), 1, "{case}");
        }
    }
}

/// `answer` refused the reply everywhere for want of a person when the prompt
/// was opened, and left nothing behind.
#[track_caller]
fn refused_everywhere(what: &str, rows: &[Value]) {
    for later in TURNS {
        for mode in MODES {
            let s = session(rows, later);
            let case = format!("{what}, later turn: {later}, attended: {mode:?}");
            no_person(&s, &answer(&s, mode, CALL, &[]), &case);
        }
    }
}

/// The refusal for want of a person: its error. Nothing was written, and the
/// reply isn't kept.
#[track_caller]
fn no_person(s: &Standin, out: &Output, case: &str) -> Value {
    let said = String::from_utf8_lossy(&out.stdout);
    assert_eq!(out.status.code(), Some(9), "{case}: {said}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["code"], json!("no_person_turn"), "{case}: {e}");
    assert!(s.writes().is_empty(), "{case}: {:?}", s.writes());
    assert!(!s.data.join("context/manager").exists(), "{case}");
    assert!(
        !s.root.join("state/shirabe/kept-answers").exists(),
        "{case}"
    );
    e
}

#[test]
fn a_pick_hours_after_the_prompt_opened_is_recorded() {
    let rows = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "Postgres");
    recorded_everywhere("picked", &rows);
}

#[test]
fn words_typed_into_the_prompt_hours_after_it_opened_are_recorded() {
    let rows = long_open(
        now_ms() - 9 * HOUR,
        12 * MIN,
        &[],
        "neither, keep it in a file",
    );
    recorded_everywhere("typed into the prompt", &rows);
}

#[test]
fn a_message_queued_while_the_prompt_was_open_changes_nothing() {
    let opened = now_ms() - 9 * HOUR;
    let rows = long_open(opened, 12 * MIN, &[queued(opened + 4 * HOUR)], "Postgres");
    recorded_everywhere("queued while open", &rows);
}

#[test]
fn a_prompt_opened_after_the_window_stays_refused() {
    let rows = long_open(now_ms() - 9 * HOUR, 2 * HOUR, &[], "Postgres");
    refused_everywhere("opened two hours after the typing", &rows);
}

/// Typing into the session makes no prompt valid that was opened with nobody
/// there. The message comes after the call in the record, so it doesn't count
/// either when its time lies before the call's.
#[test]
fn typing_before_the_pick_does_not_make_up_for_nobody_at_the_opening() {
    let opened = now_ms() - 4 * MIN;
    for (what, at) in [
        ("typed two minutes before the pick", opened + MIN),
        ("typed after the call, stamped before it", opened - MIN),
    ] {
        let rows = long_open(opened, 2 * HOUR, &[queued(at)], "Postgres");
        refused_everywhere(what, &rows);
    }
}

/// No clock applies in a turn a person typed, so a call without a time is
/// recorded there too.
#[test]
fn a_prompt_in_a_typed_turn_is_recorded_however_long_it_stays_open() {
    let opened = now_ms() - 9 * HOUR;
    let mut rows = vec![
        typed("P1", 1, opened - 2 * HOUR),
        typed("P2", 2, opened - HOUR),
        ask(opened),
        replied("P2", now_ms() - MIN, "Postgres"),
    ];
    recorded_everywhere("a typed turn", &rows);
    rows[2].as_object_mut().unwrap().remove("timestamp");
    recorded_everywhere("a typed turn, call without a time", &rows);
}

/// Without the call's own time nothing says when the prompt was opened, and
/// no other time stands in for it.
#[test]
fn a_call_without_a_time_in_an_untyped_turn_is_refused() {
    let mut rows = long_open(now_ms() - 5 * MIN, 12 * MIN, &[], "Postgres");
    let call = rows.iter().position(|r| r["type"] == "assistant").unwrap();
    rows[call].as_object_mut().unwrap().remove("timestamp");
    refused_everywhere("a call without a time", &rows);
}

/// The opening time is read from the harness's record of the call and nowhere
/// else: the command takes none, and a call the record doesn't hold has none.
#[test]
fn no_opening_time_can_be_handed_in() {
    let rows = long_open(now_ms() - 9 * HOUR, 2 * HOUR, &[], "Postgres");
    let s = session(&rows, false);
    let recent = stamp(now_ms() - 2 * HOUR);
    for flag in ["--asked-at", "--opened-at", "--at"] {
        let out = answer(&s, Some("1"), CALL, &[flag, &recent]);
        assert_eq!(out.status.code(), Some(2), "{flag}");
    }
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    no_person(
        &s,
        &answer(&s, Some("0"), "toolu_other", &[]),
        "a call the record doesn't hold",
    );
}

/// The question guard's word on a prompt opened now in the turn `rows` ends in.
fn guard_allows(s: &Standin, rows: &[Value], attended: Option<&str>) -> bool {
    write_rows(s, rows);
    let home = s.root.join("account");
    let record = home.join(format!(".claude/projects/long-open/{HID}.jsonl"));
    let input = json!({"tool_name": "AskUserQuestion", "session_id": HID,
        "prompt_id": "P4", "transcript_path": record});
    let mut c = assert_cmd::Command::cargo_bin("shirabe").unwrap();
    c.env_clear()
        .env("HOME", home)
        .args(["hook", "question-guard"])
        .write_stdin(input.to_string());
    if let Some(v) = attended {
        c.env("CLAUDE_CODE_SESSION_ATTENDED", v);
    }
    let out = c.output().unwrap();
    assert!(out.status.success());
    out.stdout.is_empty()
}

/// For one record and one opening time, `answer` records what the guard let
/// open. The guard judges the record as it stands when the prompt opens;
/// `answer` judges the same turns nine hours later.
#[test]
fn answer_records_what_the_guard_let_open_and_nothing_else() {
    for (gap, there) in [(29 * MIN, true), (31 * MIN, false)] {
        for mode in MODES {
            let mut before = untyped_turn(now_ms(), gap);
            before.pop();
            let s = Standin::new();
            assert_eq!(guard_allows(&s, &before, mode), there, "{gap} {mode:?}");
        }
        let rows = long_open(now_ms() - 9 * HOUR, gap, &[], "Postgres");
        if there {
            recorded_everywhere("just inside the window", &rows);
        } else {
            refused_everywhere("just outside the window", &rows);
        }
    }
}
