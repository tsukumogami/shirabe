//! `shirabe question answer` for a prompt that stayed open for hours, against
//! the koto stand-in.
//!
//! The question guard lets a turn no person typed open a prompt while a person
//! typed in the session within the last 30 minutes. `answer` records the reply
//! when that rule passes as of the same moment, the one the prompt was opened
//! at: the harness's own record of the prompt's call says when that was. It
//! records it too when the rule passes at the pick, so a person who typed
//! shortly before picking counts whatever the opening was like.
//!
//! The record is read where koto reads it, under the account's home, which
//! `KOTO_TEST_ACCOUNT_HOME` points at a directory under the stand-in's root.

mod guard_records;
mod question_support;

use std::os::unix::fs::PermissionsExt;
use std::path::Path;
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
        "toolUseResult": {
            "questions": [{"header": header(QUESTION), "question": "Which one?", "options": []}],
            "answers": {"Which one?": reply},
        },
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

/// A prompt opened nine hours ago with nobody there. The person typed an hour
/// later, picked `after` that, and typed again at each of `then` after the pick.
fn typed_while_open(after: i64, then: &[i64]) -> Vec<Value> {
    let opened = now_ms() - 9 * HOUR;
    let mut rows = untyped_turn(opened, 2 * HOUR);
    rows.push(queued(opened + HOUR));
    let picked = opened + HOUR + after;
    rows.push(replied("P4", picked, "Postgres"));
    rows.extend(then.iter().map(|t| queued(picked + t)));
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
    answer_command(s, attended, call, more).output().unwrap()
}

fn answer_command(
    s: &Standin,
    attended: Option<&str>,
    call: &str,
    more: &[&str],
) -> assert_cmd::Command {
    let mut args = vec!["answer", QUESTION, "--in", "manager"];
    args.extend(["--call", call, "--position", "1"]);
    args.extend_from_slice(more);
    let mut c = s.cmd(&args);
    // What the command writes to a temporary file or under the home directory
    // lands where `copies` looks.
    let [tmp, home] = ["tmp", "home"].map(|d| s.root.join(d));
    for dir in [&tmp, &home] {
        std::fs::create_dir_all(dir).unwrap();
    }
    c.env("SHIRABE_PRE_ACTION_HOOK", "off")
        .env("TMPDIR", tmp)
        .env("HOME", home)
        .env("CLAUDE_CODE_SESSION_ID", HID);
    if let Some(v) = attended {
        c.env("CLAUDE_CODE_SESSION_ATTENDED", v);
    }
    c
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

/// `answer` refused the reply everywhere for want of a person, both when the
/// prompt was opened and at the pick, and left nothing behind.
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

/// A person who typed shortly before the pick was there for it, also when
/// nobody was as the prompt opened.
#[test]
fn typing_shortly_before_the_pick_is_enough() {
    let opened = now_ms() - 4 * MIN;
    let rows = long_open(opened, 2 * HOUR, &[queued(opened + MIN)], "Postgres");
    recorded_everywhere("typed two minutes before the pick", &rows);
}

/// Typing long before the pick, while the prompt was open, shows nobody there
/// at either moment.
#[test]
fn typing_long_before_the_pick_is_not_enough() {
    let opened = now_ms() - 9 * HOUR;
    let rows = long_open(opened, 2 * HOUR, &[queued(opened + HOUR)], "Postgres");
    refused_everywhere("typed hours before the pick", &rows);
}

/// The pick is judged by its own time in the record, so the hours before the
/// command runs don't count against it, in the pick's own turn either.
#[test]
fn a_pick_soon_after_typing_is_recorded_however_late_the_command_runs() {
    recorded_everywhere("picked ten minutes on", &typed_while_open(10 * MIN, &[]));
    refused_everywhere("picked an hour on", &typed_while_open(HOUR, &[]));
}

/// What the person typed after such a pick is given back to be read, in the
/// pick's own turn as in a later one, and nothing is recorded. When it touches
/// the question, the pick goes to whoever dispatched the session while its own
/// turn runs.
#[test]
fn what_was_typed_after_a_late_recorded_pick_is_given_back() {
    let rows = typed_while_open(10 * MIN, &[5 * MIN]);
    for later in TURNS {
        for mode in MODES {
            let s = session(&rows, later);
            let out = answer(&s, mode, CALL, &[]);
            let case = format!("later turn: {later}, attended: {mode:?}");
            assert_eq!(out.status.code(), Some(1), "{case}: {out:?}");
            let e = json(&out.stdout)["error"].clone();
            assert_eq!(e["field"], json!("turn"), "{case}: {e}");
            let typed = e["typed_since"].as_array().unwrap();
            assert_eq!(typed.len(), 1, "{case}: {e}");
            assert_eq!(typed[0]["text"], json!("while the prompt is open"));
            assert!(s.writes().is_empty(), "{case}: {:?}", s.writes());
            let message = e["message"].as_str().unwrap();
            let end = if later {
                "If one touches it or leaves any doubt, don't: put the question to the owner again"
            } else {
                "If one touches it or leaves any doubt, don't: tell the person that their pick isn't recorded and, in this same turn, bring their pick and what they typed since, word for word, to whoever dispatched this session; if nobody did, repeat both in your reply. Don't put the question to them again"
            };
            assert!(message.ends_with(end), "{case}: {message}");
        }
    }
}

/// A message queued while the prompt was open may be written after the pick. It
/// counts as typed since, so it is given back, and the pick is recorded once it
/// was read.
#[test]
fn a_queued_message_written_after_the_pick_is_given_back() {
    let opened = now_ms() - 9 * HOUR;
    let mut rows = long_open(opened, 12 * MIN, &[], "Postgres");
    let message = queued(opened + 4 * HOUR);
    rows.push(message.clone());
    for later in TURNS {
        for mode in MODES {
            let s = session(&rows, later);
            let case = format!("later turn: {later}, attended: {mode:?}");
            let e = held_back(&s, &answer(&s, mode, CALL, &[]), "turn", &case);
            assert_eq!(e["typed_since"].as_array().unwrap().len(), 1, "{case}: {e}");
            assert_eq!(
                e["typed_since"][0]["text"],
                json!("while the prompt is open")
            );
            let read = message["uuid"].as_str().unwrap();
            let out = answer(&s, mode, CALL, &["--unrelated-through", read]);
            assert_eq!(out.status.code(), Some(0), "{case}: {out:?}");
        }
    }
}

/// What the record holds after a pick that passes at the prompt's opening alone
/// leaves a doubt. The refusal says whom to bring the pick to while the pick's
/// turn runs, or may still run because the record can't be read to its end.
#[test]
fn a_doubt_after_a_late_pick_doesnt_send_the_question_back() {
    let opened = now_ms() - 9 * HOUR;
    let mut rows = untyped_turn(opened, 12 * MIN);
    rows.push(replied("P4", opened + 2 * HOUR, "Postgres"));
    let mut secret = queued(opened + 3 * HOUR);
    secret["attachment"]["prompt"] = json!(format!("AKIA{}", "ABCDEFGHIJKLMNOP"));
    let mut again = ask(opened + 3 * HOUR);
    again["message"]["content"][0]["id"] = json!("toolu_again");
    let general = format!(
        "The pick is not recorded, no flag changes that, and the question stays open. T{HAND_OVER}"
    );
    let cases = [
        ("a secret's shape", format!("{secret}\n"), general.clone(), "refused"),
        ("a line that can't be read", "{cut\n".to_string(), general, "refused"),
        (
            "a line still being written",
            "{\"type\": \"us".to_string(),
            format!("The pick is not recorded and the question stays open. If it's refused again, t{HAND_OVER}"),
            "unread",
        ),
        (
            "the question put again",
            format!("{again}\n"),
            "Record what they answered in the later prompt. If they gave no answer there, tell the person that their earlier pick isn't recorded and, in this same turn, bring it, word for word, to whoever dispatched this session; if nobody did, repeat it in your reply. Don't put the question to them again".to_string(),
            "refused",
        ),
    ];
    for (what, after, end, kind) in &cases {
        for mode in MODES {
            let s = session(&rows, false);
            let record = s
                .root
                .join(format!("account/.claude/projects/long-open/{HID}.jsonl"));
            let held = std::fs::read_to_string(&record).unwrap();
            std::fs::write(&record, format!("{held}{after}")).unwrap();
            let case = format!("{what}, attended: {mode:?}");
            let e = held_back(&s, &answer(&s, mode, CALL, &[]), "turn", &case);
            assert_eq!(e["cause_kind"], json!(kind), "{case}: {e}");
            let message = e["message"].as_str().unwrap();
            assert!(message.ends_with(end.as_str()), "{case}: {message}");
            let again = message.starts_with(&format!("{RUN_AGAIN}the prompt for "));
            assert_eq!(again, *kind == "unread", "{case}: {message}");
        }
    }
}

/// In a later turn the same doubt puts the question to the owner again.
#[test]
fn a_doubt_in_a_later_turn_puts_the_question_again() {
    let mut rows = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "Postgres");
    let mut secret = queued(now_ms() - MIN / 2);
    secret["attachment"]["prompt"] = json!(format!("AKIA{}", "ABCDEFGHIJKLMNOP"));
    rows.push(secret);
    for mode in MODES {
        let s = session(&rows, true);
        let case = format!("attended: {mode:?}");
        let e = held_back(&s, &answer(&s, mode, CALL, &[]), "turn", &case);
        let message = e["message"].as_str().unwrap();
        assert!(
            message.ends_with("and the question stays open: put it to the owner again"),
            "{case}: {message}"
        );
    }
}

/// A pick in its own turn that passes at the pick alone, and one that passes at
/// the prompt's opening alone.
fn passing_late() -> [(&'static str, Vec<Value>); 2] {
    let opening = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "Postgres");
    [
        ("at the pick", typed_while_open(10 * MIN, &[])),
        ("at the opening", opening),
    ]
}

/// Change what koto prints for the question.
fn holds(s: &Standin, change: impl FnOnce(&mut Value)) {
    const PRINTED: &str = "history/sid-solo_000000000001";
    let mut h = json(&std::fs::read(s.data.join(PRINTED)).unwrap());
    change(&mut h);
    s.write(PRINTED, h.to_string());
}

/// The command refused the pick over `field` and wrote nothing: its error.
#[track_caller]
fn held_back(s: &Standin, out: &Output, field: &str, case: &str) -> Value {
    assert_eq!(out.status.code(), Some(1), "{case}: {out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["field"], json!(field), "{case}: {e}");
    assert!(s.writes().is_empty(), "{case}: {:?}", s.writes());
    e
}

/// How a refusal starts when the session's record couldn't be read: another run
/// may record the pick, so that comes before the reason.
const RUN_AGAIN: &str = "Run the same command once more: ";

/// What a refusal over koto's records tells the session to do with the pick.
const HAND_OVER: &str = "ell the person that their pick isn't recorded and, in this same turn, bring their pick, word for word, to whoever dispatched this session; if nobody did, repeat the pick in your reply. Don't put the question to them again";

/// A pick that doesn't pass as of now needs koto to have read all of the
/// question's records, in its own turn as in a later one. The same command
/// records it once koto can.
#[test]
fn a_pick_that_passes_late_isnt_recorded_past_an_unread_part() {
    let part = json!({"machine": "machine not known", "part": "answer 7", "reason": "cut short"});
    for (way, rows) in passing_late() {
        for mode in MODES {
            let s = session(&rows, false);
            holds(&s, |h| h["unread"] = json!([part]));
            let case = format!("{way}, attended: {mode:?}");
            let e = held_back(&s, &answer(&s, mode, CALL, &[]), "records", &case);
            assert_eq!(e["unread"], json!([part]), "{case}: {e}");
            assert_eq!(e["cause_kind"], json!("unread"), "{case}: {e}");
            let expected = format!("This pick counts only as of when it was made or its prompt was opened, and a pick like that is stored only when koto reports no part of the question's records that it couldn't read. koto named the parts printed in unread. Nothing was recorded, no flag changes that, and the question stays open. Run the same command once more, since a part may be readable then. If it's refused again, t{HAND_OVER}");
            assert_eq!(e["message"], json!(expected), "{case}");

            holds(&s, |h| h["unread"] = json!([]));
            let out = answer(&s, mode, CALL, &[]);
            assert_eq!(out.status.code(), Some(0), "{case}: {out:?}");
            assert!(!s.writes().is_empty(), "{case}");
        }
    }
}

/// Another entry that could be an answer stays there, so a second run isn't
/// asked for.
#[test]
fn a_pick_that_passes_late_isnt_recorded_past_another_entry() {
    for (way, rows) in passing_late() {
        for mode in MODES {
            let s = session(&rows, false);
            holds(&s, |h| {
                h["entries"].as_array_mut().unwrap().push(json!({
                    "entry": "answer", "session": "elsewhere", "id": "000000000007",
                    "counted": false, "why": "unverified", "text": "SQLite",
                    "time": stamp(now_ms() - 20 * HOUR),
                }));
            });
            let case = format!("{way}, attended: {mode:?}");
            let e = held_back(&s, &answer(&s, mode, CALL, &[]), "records", &case);
            assert_eq!(e["cause_kind"], json!("refused"), "{case}: {e}");
            let message = e["message"].as_str().unwrap();
            let end = format!("and the question stays open. T{HAND_OVER}");
            assert!(message.ends_with(&end), "{case}: {message}");
            assert!(!message.contains("once more"), "{case}: {message}");
        }
    }
}

/// The ways a question is closed elsewhere at `closed_at`, each with the field
/// koto prints it in: answered by the owner as `text`, settled on their words,
/// no longer needed, and settled by a session as `text`.
fn closes(closed_at: &str, text: &str) -> [(&'static str, Value); 4] {
    let answered = json!({
        "session": "elsewhere", "id": "000000000007", "outcome": "answered", "text": text,
        "decider": {"kind": "person", "handle": "owner"}, "run_mode": "attended",
        "time": closed_at, "settled_by": "person", "reading": "verified",
    });
    let mut settled = answered.clone();
    settled["outcome"] = json!("settled");
    settled["decider"] = json!({"kind": "session"});
    settled["settled_by"] = json!("session");
    let quoted = |kind: &str| {
        json!({
            "kind": kind, "session": "elsewhere", "id": "000000000007",
            "written_by": "session", "time": closed_at, "words": "use SQLite",
        })
    };
    [
        ("answer", answered),
        ("closed_by", quoted("settled-on-intent")),
        ("closed_by", quoted("moot")),
        ("answer", settled),
    ]
}

/// koto reads the question as closed by `close`, one of [`closes`].
fn closed_by(s: &Standin, (key, close): &(&str, Value), options: bool) {
    holds(s, |h| {
        h["open"] = json!(false);
        h[*key] = close.clone();
        if options {
            h["question"]["options"] = json!([{"label": "Postgres"}, {"label": "SQLite"}]);
        }
    });
}

/// Why a pick that passes late replaces no close.
const COUNTS_EARLIER: &str = "and this pick counts only as of when it was made or its prompt was opened, so it doesn't replace it and nothing was recorded.";
/// Why a refused pick replaces none.
const NOBODY_THEN: &str = "and nothing that counts for this pick shows that a person was there when its prompt was opened, or that they typed here shortly before the pick, so this pick doesn't replace it and nothing was recorded.";

/// The sentence for the owner on a pick that replaces no close. Only a question
/// settled with options of its own takes no other pick.
#[track_caller]
fn says_what_stands(s: &Standin, e: &Value, case: &str) {
    let h = json(&std::fs::read(s.data.join("history/sid-solo_000000000001")).unwrap());
    let options = h["question"]["options"]
        .as_array()
        .is_some_and(|o| !o.is_empty());
    let close = [&h["answer"], &h["closed_by"]]
        .into_iter()
        .find(|c| c.is_object())
        .unwrap();
    let before = match (close["kind"].as_str(), close["outcome"].as_str()) {
        (Some("moot"), _) => {
            let say = "Nobody is waiting for this any more: it was closed as no longer needed. Your answer wasn't recorded.";
            assert_eq!(e["earlier_close"]["say"], json!(say), "{case}: {e}");
            return;
        }
        (Some(_), _) => {
            "This had been decided in your name as use SQLite, from something you said earlier"
        }
        (None, Some("settled")) => "A session had already settled this as SQLite",
        _ => "You had already answered this with SQLite",
    };
    let after = if options {
        "That can't be changed here, so your new answer wasn't recorded."
    } else {
        "Your answer wasn't recorded, so that stands."
    };
    assert_eq!(
        e["earlier_close"]["say"],
        json!(format!("{before}. {after}")),
        "{case}: {e}"
    );
}

/// The refusal of a pick on a closed question: it prints the close, says `why`
/// the pick doesn't replace it, and sends the pick to whoever dispatched the
/// session. Nothing was written or kept.
#[track_caller]
fn stays_closed(s: &Standin, out: &Output, closed_at: &str, why: &str, case: &str) {
    let e = held_back(s, out, "answered", case);
    assert_eq!(e["closed_by"]["time"], json!(closed_at), "{case}: {e}");
    assert_eq!(
        e["closed_by"]["entry"],
        json!("elsewhere:000000000007"),
        "{case}: {e}"
    );
    says_what_stands(s, &e, case);
    let message = e["message"].as_str().unwrap();
    assert!(message.contains("is already closed"), "{case}: {message}");
    assert!(message.contains(why), "{case}: {message}");
    assert!(
        message.ends_with("The question stays closed. Tell the person what closed it. In this same turn, bring their pick, word for word, to whoever dispatched this session; if nobody did, repeat the pick in your reply. Don't put the question to them again"),
        "{case}: {message}"
    );
    assert!(!message.contains("new prompt"), "{case}: {message}");
    assert!(
        !message.contains("raise a new question"),
        "{case}: {message}"
    );
    assert!(!s.data.join("context/manager").exists(), "{case}");
    assert!(
        !s.root.join("state/shirabe/kept-answers").exists(),
        "{case}"
    );
}

/// A question closed elsewhere before the pick stays as it was closed, whoever
/// closed it and whether or not it has options of its own.
#[test]
fn a_pick_that_passes_late_replaces_no_close() {
    let closed_at = stamp(now_ms() - 8 * HOUR + MIN);
    for (way, rows) in passing_late() {
        for close in &closes(&closed_at, "SQLite") {
            for options in [false, true] {
                for mode in MODES {
                    let s = session(&rows, false);
                    closed_by(&s, close, options);
                    let case = format!(
                        "{way}, {}, options: {options}, attended: {mode:?}",
                        close.1["kind"]
                    );
                    let out = answer(&s, mode, CALL, &[]);
                    stays_closed(&s, &out, &closed_at, COUNTS_EARLIER, &case);
                }
            }
        }
    }
}

/// The person has typed a turn since, and the last line is still being written:
/// the pick passes only at the opening, and the refusal doesn't say that nobody
/// is here.
#[test]
fn a_record_that_breaks_off_after_a_typed_turn_doesnt_say_that_nobody_is_here() {
    let closed_at = stamp(now_ms() - 8 * HOUR);
    let mut rows = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "Postgres");
    rows.push(typed("P8", 8, now_ms() - MIN / 2));
    for close in &closes(&closed_at, "SQLite") {
        for options in [false, true] {
            for mode in MODES {
                let s = session(&rows, false);
                closed_by(&s, close, options);
                let record = s
                    .root
                    .join(format!("account/.claude/projects/long-open/{HID}.jsonl"));
                let mut text = std::fs::read_to_string(&record).unwrap();
                text.push_str("{\"type\": \"assis");
                std::fs::write(&record, text).unwrap();
                let case = format!("{}, options: {options}, attended: {mode:?}", close.1);
                let out = answer(&s, mode, CALL, &[]);
                stays_closed(&s, &out, &closed_at, COUNTS_EARLIER, &case);
                let said = String::from_utf8_lossy(&out.stdout);
                assert!(!said.contains("is here now"), "{case}: {said}");
            }
        }
    }
}

/// The person typed the turn the prompt opened in, and the record places the
/// pick in a turn begun since. The refusal speaks of what counts for the pick, on an
/// open question and on a closed one. No record from the harness is known to
/// look like this.
#[test]
fn a_person_at_the_opening_in_another_turn_isnt_denied() {
    let opened = now_ms() - 9 * HOUR;
    let rows = [
        typed("P1", 1, opened - MIN),
        ask(opened),
        notice("P5", 5, opened + HOUR),
        replied("P5", now_ms() - MIN, "Postgres"),
    ];
    let closed_at = stamp(now_ms() - 8 * HOUR);
    for later in TURNS {
        for mode in MODES {
            let case = format!("later turn: {later}, attended: {mode:?}");
            let s = session(&rows, later);
            let e = no_person(&s, &answer(&s, mode, CALL, &[]), &case);
            let message = e["message"].as_str().unwrap();
            assert!(
                message.starts_with("nothing that counts for this pick shows that a person was there when the prompt for sid-solo/000000000001 was opened, or that they typed here shortly before the pick, so"),
                "{case}: {message}"
            );
            for close in &closes(&closed_at, "SQLite") {
                let s = session(&rows, later);
                closed_by(&s, close, false);
                let case = format!("{case}, {}", close.1);
                let out = answer(&s, mode, CALL, &[]);
                stays_closed(&s, &out, &closed_at, NOBODY_THEN, &case);
            }
        }
    }
}

/// A prompt nobody was there for, at its opening or at the pick.
fn nobody_there() -> Vec<Value> {
    long_open(now_ms() - 9 * HOUR, 2 * HOUR, &[], "Postgres")
}

/// koto keeps the asking session's own withdrawal as an answer entry. A pick
/// that replaces no close says that the question was withdrawn, not that the
/// close stands.
#[test]
fn a_pick_on_a_question_its_asker_withdrew_says_nobody_is_waiting() {
    let closed_at = stamp(now_ms() - 8 * HOUR);
    let [(key, mut close), ..] = closes(&closed_at, "no longer needed");
    close["session"] = json!("solo");
    close["outcome"] = json!("withdrawn");
    close["decider"] = json!({"kind": "session"});
    let withdrawn = (key, close);
    let [at_the_pick, at_the_opening] = passing_late();
    for (way, rows) in [at_the_pick, at_the_opening, ("refused", nobody_there())] {
        for mode in MODES {
            let s = session(&rows, false);
            closed_by(&s, &withdrawn, false);
            let case = format!("{way}, attended: {mode:?}");
            let e = held_back(&s, &answer(&s, mode, CALL, &[]), "answered", &case);
            assert_eq!(
                e["earlier_close"]["kind"],
                json!("withdrawn"),
                "{case}: {e}"
            );
            assert_eq!(
                e["earlier_close"]["say"],
                json!("Nobody is waiting for this any more: the session that asked withdrew it. Your answer wasn't recorded."),
                "{case}: {e}"
            );
        }
    }
}

/// A pick refused for want of a person, on a question closed meanwhile, exits 1
/// and prints the close. It doesn't say that the question is still open.
#[test]
fn a_refused_pick_on_a_closed_question_prints_what_closed_it() {
    let closed_at = stamp(now_ms() - 8 * HOUR);
    for close in &closes(&closed_at, "SQLite") {
        for options in [false, true] {
            for later in TURNS {
                for mode in MODES {
                    let s = session(&nobody_there(), later);
                    closed_by(&s, close, options);
                    let case = format!(
                        "{}, options: {options}, later turn: {later}, attended: {mode:?}",
                        close.1["kind"]
                    );
                    let out = answer(&s, mode, CALL, &[]);
                    stays_closed(&s, &out, &closed_at, NOBODY_THEN, &case);
                }
            }
        }
    }
}

/// The person may be back by the time the command runs, in a turn they typed.
/// The refusal speaks of the pick's own time then, not of now.
#[test]
fn a_refused_pick_on_a_closed_question_doesnt_say_that_nobody_is_here_now() {
    let closed_at = stamp(now_ms() - 8 * HOUR);
    let mut rows = nobody_there();
    rows.push(typed("P8", 8, now_ms() - MIN / 2));
    for close in &closes(&closed_at, "SQLite") {
        for mode in MODES {
            let s = session(&rows, false);
            closed_by(&s, close, false);
            let case = format!("{}, attended: {mode:?}", close.1["kind"]);
            let out = answer(&s, mode, CALL, &[]);
            stays_closed(&s, &out, &closed_at, NOBODY_THEN, &case);
            let said = String::from_utf8_lossy(&out.stdout);
            assert!(!said.contains("is here now"), "{case}: {said}");
        }
    }
}

/// When the refused pick is the owner's answer in effect, there is nothing to
/// record or to pass on: exit 0 with `already_recorded`, and nothing is written.
#[test]
fn a_refused_pick_that_is_the_answer_already_is_no_failure() {
    let [answered, ..] = closes(&stamp(now_ms() - 8 * HOUR), "Postgres");
    let rows = replying(nobody_there(), "Postgres");
    for options in [false, true] {
        for later in TURNS {
            for mode in MODES {
                let s = session(&rows, later);
                closed_by(&s, &answered, options);
                let out = answer(&s, mode, CALL, &[]);
                let case = format!("options: {options}, later turn: {later}, attended: {mode:?}");
                assert_eq!(out.status.code(), Some(0), "{case}: {out:?}");
                let said = json(&out.stdout);
                assert_eq!(said["already_recorded"], json!(true), "{case}: {said}");
                assert!(s.writes().is_empty(), "{case}: {:?}", s.writes());
            }
        }
    }
}

/// Prompts the person dismissed a minute ago without an answer: one that was
/// allowed to open, and one nobody was there for.
fn dismissed() -> [(&'static str, Vec<Value>); 2] {
    let opened = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "");
    [
        ("passes at the opening", opened),
        ("nobody there", nobody_there()),
    ]
    .map(|(way, mut rows)| {
        rows.last_mut().unwrap()["toolUseResult"]["answers"] = json!({});
        (way, rows)
    })
}

/// The refusal of a dismissed prompt on a question koto reads as closed. It
/// speaks of no pick, and doesn't send the question back to the person.
#[track_caller]
fn dismissed_and_closed(s: &Standin, out: &Output, case: &str) -> Value {
    let e = held_back(s, out, "card", case);
    let message = e["message"].as_str().unwrap();
    assert!(message.starts_with("No reply to"), "{case}: {message}");
    assert!(
        message
            .ends_with(". The question was closed already, so don't put it to the person again."),
        "{case}: {message}"
    );
    assert!(!message.contains("pick"), "{case}: {message}");
    assert!(!message.contains("still open"), "{case}: {message}");
    assert!(e.get("earlier_close").is_none(), "{case}: {e}");
    e
}

/// A prompt dismissed without an answer holds no pick to hold against what
/// closed the question, or to pass on. It's refused in its own words whoever
/// was there, whatever closed the question and whichever came first, and prints
/// the close.
#[test]
fn a_dismissed_prompt_on_a_closed_question_has_no_pick_to_bring() {
    for (way, rows) in dismissed() {
        for (when, closed_at) in [
            ("before the dismissal", stamp(now_ms() - 8 * HOUR)),
            ("after the dismissal", stamp(now_ms() - MIN / 2)),
        ] {
            for close in &closes(&closed_at, "SQLite") {
                for options in [false, true] {
                    for later in TURNS {
                        for mode in MODES {
                            let s = session(&rows, later);
                            closed_by(&s, close, options);
                            let case = format!(
                                "{way}, {} {when}, options: {options}, later turn: {later}, attended: {mode:?}",
                                close.1["kind"]
                            );
                            let out = answer(&s, mode, CALL, &[]);
                            let e = dismissed_and_closed(&s, &out, &case);
                            let by = &e["closed_by"];
                            assert_eq!(by["entry"], json!("elsewhere:000000000007"), "{case}: {e}");
                            assert_eq!(by["time"], json!(closed_at), "{case}: {e}");
                            assert!(
                                by["text"].as_str().unwrap().contains("SQLite"),
                                "{case}: {e}"
                            );
                        }
                    }
                }
            }
        }
    }
}

/// With nothing named that closed the question, the same refusal has nothing to
/// print.
#[test]
fn a_dismissed_prompt_on_a_question_closed_by_nothing_named_prints_no_close() {
    for (way, rows) in dismissed() {
        for later in TURNS {
            for mode in MODES {
                let s = session(&rows, later);
                holds(&s, |h| h["open"] = json!(false));
                let case = format!("{way}, later turn: {later}, attended: {mode:?}");
                let e = dismissed_and_closed(&s, &answer(&s, mode, CALL, &[]), &case);
                assert!(e.get("closed_by").is_none(), "{case}: {e}");
            }
        }
    }
}

/// A close whose text has the shape of a secret is printed without the text, for
/// a pick and for a dismissed prompt.
#[test]
fn a_secret_in_what_closed_the_question_is_never_printed() {
    let secret = format!("AKIA{}", "ABCDEFGHIJKLMNOP");
    let [answered, ..] = closes(&stamp(now_ms() - 8 * HOUR), &secret);
    let [(_, unanswered), _] = dismissed();
    for (field, rows) in [("answered", nobody_there()), ("card", unanswered)] {
        let s = session(&rows, false);
        closed_by(&s, &answered, false);
        let out = answer(&s, Some("0"), CALL, &[]);
        let e = held_back(&s, &out, field, field);
        assert_eq!(
            e["closed_by"]["entry"],
            json!("elsewhere:000000000007"),
            "{field}: {e}"
        );
        assert!(e["closed_by"]["text"].is_null(), "{field}: {e}");
        let said = String::from_utf8_lossy(&out.stdout);
        assert!(!said.contains(&secret), "{field}");
    }
}

/// `rows` with `reply` as what the person picked or typed into the prompt.
fn replying(mut rows: Vec<Value>, reply: &str) -> Vec<Value> {
    let result = rows.iter_mut().find(|r| r["uuid"] == "the-reply").unwrap();
    result["toolUseResult"]["answers"]["Which one?"] = json!(reply);
    rows
}

/// A reply with the shape of a secret.
fn secret_reply() -> String {
    format!("use AKIA{}", "ABCDEFGHIJKLMNOP")
}

/// `after` written past the last entry of the session's record.
fn append(s: &Standin, after: &str) {
    let record = s
        .root
        .join(format!("account/.claude/projects/long-open/{HID}.jsonl"));
    let held = std::fs::read_to_string(&record).unwrap();
    std::fs::write(&record, format!("{held}{after}")).unwrap();
}

/// The harness's record of the session. The prompt's result is in it, written
/// there by the harness (here by the test) before the command runs.
const RECORD: &str = "account/.claude/projects/long-open/shirabe-long-open-test.jsonl";

/// What koto prints for the question. It holds the reply only where the test
/// makes the reply the answer koto has already.
const HISTORY: &str = "koto/history/sid-solo_000000000001";

/// Every file under the stand-in's root that holds [`secret_reply`], whole or
/// its secret alone, by its path from there, and every koto call given it, a
/// read or a write. The root has shirabe's state, its temporary files, its
/// home directory and all the stand-in stores. The paths come sorted, then the
/// calls.
fn copies(s: &Standin) -> Vec<String> {
    let reply = secret_reply();
    let secret = reply.split(' ').next_back().unwrap();
    let holds_it = |text: &str| text.contains(&reply) || text.contains(secret);
    let mut found = Vec::new();
    let mut dirs = vec![s.root.clone()];
    while let Some(dir) = dirs.pop() {
        for entry in std::fs::read_dir(&dir).unwrap() {
            let entry = entry.unwrap();
            let path = entry.path();
            if entry.file_type().unwrap().is_dir() {
                dirs.push(path);
                continue;
            }
            let held = std::fs::read(&path).unwrap();
            if holds_it(&String::from_utf8_lossy(&held)) {
                let name = path.strip_prefix(&s.root).unwrap();
                found.push(name.to_string_lossy().into_owned());
            }
        }
    }
    found.sort();
    let calls = s.rawlog();
    assert!(!calls.is_empty(), "no koto call was logged");
    found.extend(calls.into_iter().filter(|c| holds_it(c)));
    found
}

/// [`copies`] finds the reply in a file nobody expects it in and in the
/// arguments of a koto call that only reads.
#[test]
fn a_copy_of_the_reply_is_found_in_a_file_and_in_a_koto_call() {
    let reply = secret_reply();
    let s = session(&replying(nobody_there(), &reply), false);
    answer(&s, Some("1"), CALL, &[]);
    assert_eq!(copies(&s), [RECORD]);

    let kept = "state/shirabe/kept-answers/one.json";
    let secret = reply.split(' ').next_back().unwrap();
    for text in [&reply, secret] {
        std::fs::create_dir_all(s.root.join(kept).parent().unwrap()).unwrap();
        std::fs::write(s.root.join(kept), json!({"text": text}).to_string()).unwrap();
        assert_eq!(copies(&s), [RECORD, kept]);
    }
    std::fs::remove_file(s.root.join(kept)).unwrap();

    let read = ["decisions", "show", "manager", &reply];
    std::process::Command::new(s.root.join("bin/koto"))
        .args(read)
        .env("KOTO_STANDIN", &s.data)
        .output()
        .unwrap();
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    let found = copies(&s);
    assert!(found.contains(&read.join(" ")), "{found:?}");
}

/// A prompt answered with [`secret_reply`] is refused over the reply in every
/// run mode and both turns, whatever else `change` puts in the pick's way.
/// Nothing is written or kept, the reply is printed nowhere and copied nowhere,
/// and the message doesn't have it repeated or passed on.
#[track_caller]
fn never_passed_on(what: &str, rows: &[Value], change: impl Fn(&Standin)) {
    let rows = replying(rows.to_vec(), &secret_reply());
    for later in TURNS {
        for mode in MODES {
            let s = session(&rows, later);
            change(&s);
            let case = format!("{what}, later turn: {later}, attended: {mode:?}");
            let out = answer(&s, mode, CALL, &[]);
            let e = held_back(&s, &out, "reply", &case);
            assert_eq!(e["cause_kind"], json!("refused"), "{case}: {e}");
            assert_eq!(e["identity"], json!(QUESTION), "{case}: {e}");
            let h = json(&std::fs::read(s.data.join("history/sid-solo_000000000001")).unwrap());
            let stands = if h["open"] == json!(false) {
                "the question was closed already"
            } else {
                "the question stays open"
            };
            let expected = format!("the reply to {QUESTION} has the shape of a secret, so it is not recorded and {stands}; a credential is supplied outside the prompt, and the prompt records only whether it was provided. Don't repeat the reply or pass it on");
            assert_eq!(e["message"], json!(expected), "{case}");
            let named = ["answer", "closed_by"].iter().any(|k| h[k].is_object());
            assert_eq!(e["closed_by"].is_object(), named, "{case}: {e}");
            let said = [out.stdout, out.stderr].concat();
            let said = String::from_utf8_lossy(&said);
            for never in ["AKIA", "word for word", "repeat the pick", "retry"] {
                assert!(!said.contains(never), "{case}: {never}: {said}");
            }
            assert!(!s.data.join("context/manager").exists(), "{case}");
            assert!(
                !s.root.join("state/shirabe/kept-answers").exists(),
                "{case}"
            );
            // Only where the harness put it.
            assert_eq!(copies(&s), [RECORD], "{case}");
        }
    }
}

#[test]
fn a_secret_in_a_reply_nobody_was_there_for_is_never_passed_on() {
    never_passed_on("nobody there", &nobody_there(), |_| {});
}

/// The reply can be read although the record breaks off after it.
#[test]
fn a_secret_in_a_reply_is_never_passed_on_when_the_record_breaks_off() {
    let cut = |s: &Standin| append(s, "{\"type\": \"us");
    never_passed_on("nobody there", &nobody_there(), cut);
    for (way, rows) in passing_late() {
        never_passed_on(way, &rows, cut);
    }
}

#[test]
fn a_secret_in_a_reply_is_never_passed_on_over_a_doubt() {
    let mut again = ask(now_ms() - MIN / 2);
    again["message"]["content"][0]["id"] = json!("toolu_again");
    let mut hidden = queued(now_ms() - MIN / 2);
    hidden["attachment"]["prompt"] = json!(format!("AKIA{}", "ABCDEFGHIJKLMNOP"));
    for (way, rows) in passing_late() {
        for (doubt, after) in [
            ("put again", format!("{again}\n")),
            ("a secret typed since", format!("{hidden}\n")),
            ("a line that can't be read", "{cut\n".to_string()),
        ] {
            never_passed_on(&format!("{way}, {doubt}"), &rows, |s| append(s, &after));
        }
    }
}

#[test]
fn a_secret_in_a_reply_to_a_closed_question_is_never_passed_on() {
    let closed_at = stamp(now_ms() - 8 * HOUR);
    let just_typed = [queued(now_ms() - 2 * MIN)];
    let as_of_now = long_open(now_ms() - 9 * HOUR, 2 * HOUR, &just_typed, "Postgres");
    let [at_the_pick, at_the_opening] = passing_late();
    for (way, rows) in [
        at_the_pick,
        at_the_opening,
        ("nobody there", nobody_there()),
        ("as of now", as_of_now),
    ] {
        for close in &closes(&closed_at, "SQLite") {
            for options in [false, true] {
                let what = format!("{way}, {}, options: {options}", close.1);
                never_passed_on(&what, &rows, |s| closed_by(s, close, options));
            }
        }
        never_passed_on(&format!("{way}, closed by nothing named"), &rows, |s| {
            holds(s, |h| h["open"] = json!(false));
        });
    }
}

#[test]
fn a_secret_in_a_reply_is_never_passed_on_over_kotos_records() {
    let part = json!({"machine": "machine not known", "part": "answer 7", "reason": "cut short"});
    let entry = json!({
        "entry": "answer", "session": "elsewhere", "id": "000000000007",
        "counted": false, "why": "unverified", "text": "SQLite",
        "time": stamp(now_ms() - 20 * HOUR),
    });
    for (way, rows) in passing_late() {
        never_passed_on(&format!("{way}, an unread part"), &rows, |s| {
            holds(s, |h| h["unread"] = json!([part]));
        });
        never_passed_on(&format!("{way}, another entry"), &rows, |s| {
            holds(s, |h| {
                h["entries"].as_array_mut().unwrap().push(entry.clone());
            });
        });
    }
}

#[test]
fn a_secret_in_a_reply_is_never_passed_on_over_what_was_typed_since() {
    never_passed_on(
        "typed since",
        &typed_while_open(10 * MIN, &[5 * MIN]),
        |_| {},
    );
}

/// Where the reply itself can't be read, nobody can tell whether it is a
/// secret. A refusal that has the pick passed on says what to do with one, and
/// says nothing of it where the reply was read.
#[test]
fn a_reply_that_cant_be_read_is_passed_on_with_a_word_about_secrets() {
    const CARE: &str =
        "If the pick is a password, a token or a key, say only that and don't repeat it";
    let nameless = |mut rows: Vec<Value>| {
        let result = rows.iter_mut().find(|r| r["uuid"] == "the-reply").unwrap();
        result["toolUseResult"]["questions"] = json!([]);
        rows
    };
    let [answered, ..] = closes(&stamp(now_ms() - 8 * HOUR), "SQLite");
    let part = json!({"machine": "machine not known", "part": "answer 7", "reason": "cut short"});
    type Change<'a> = Box<dyn Fn(&Standin) + 'a>;
    let changes: [(&str, Change); 3] = [
        ("closed", Box::new(|s| closed_by(s, &answered, false))),
        (
            "an unread part",
            Box::new(|s| holds(s, |h| h["unread"] = json!([part]))),
        ),
        (
            "a line that can't be read",
            Box::new(|s| append(s, "{cut\n")),
        ),
    ];
    let mut cases = Vec::new();
    for (way, rows) in passing_late() {
        for (what, change) in &changes {
            // Such a line hides whether the pick's turn still runs, so a pick
            // that passes at its own time is judged as one from an ended turn:
            // the question is put again, and nothing is passed on.
            if way == "at the pick" && what.starts_with("a line") {
                continue;
            }
            cases.push((format!("{way}, {what}"), rows.clone(), Some(change)));
        }
    }
    let typed_since = typed_while_open(10 * MIN, &[5 * MIN]);
    cases.push(("typed since".into(), typed_since, None));
    cases.push(("nobody there".into(), nobody_there(), None));
    cases.push((
        "nobody there, closed".into(),
        nobody_there(),
        Some(&changes[0].1),
    ));
    for (case, rows, change) in cases {
        for (rows, care) in [(rows.clone(), false), (nameless(rows), true)] {
            let s = session(&rows, false);
            if let Some(change) = change {
                change(&s);
            }
            let out = answer(&s, Some("1"), CALL, &[]);
            let case = format!("{case}, the reply can't be read: {care}");
            let e = json(&out.stdout)["error"].clone();
            let message = e["message"].as_str().unwrap_or_default();
            assert!(message.contains("word for word"), "{case}: {e}");
            assert_eq!(message.contains(CARE), care, "{case}: {message}");
            assert!(!message.contains(".."), "{case}: {message}");
            assert!(s.writes().is_empty(), "{case}: {:?}", s.writes());
        }
    }
}

/// The same with a line in the record longer than koto reads, which keeps the
/// whole reply from being read.
#[test]
fn a_reply_before_a_line_too_long_to_read_is_passed_on_with_a_word_about_secrets() {
    let long = format!("{{\"type\": \"{}\"}}\n", "x".repeat(16 << 20));
    let [_, at_the_opening] = passing_late();
    for (way, rows) in [at_the_opening, ("nobody there", nobody_there())] {
        let rows = replying(rows, &secret_reply());
        let s = session(&rows, false);
        append(&s, &long);
        let out = answer(&s, Some("1"), CALL, &[]);
        let e = json(&out.stdout)["error"].clone();
        let message = e["message"].as_str().unwrap();
        assert!(message.contains("word for word"), "{way}: {message}");
        assert!(
            message.contains("If the pick is a password, a token or a key, say only that"),
            "{way}: {message}"
        );
        // The refusal for an unread record has the sentence whatever the reply.
        assert_ne!(e["cause_kind"], json!("unread"), "{way}: {e}");
        let said = [out.stdout, out.stderr].concat();
        assert!(!String::from_utf8_lossy(&said).contains("AKIA"), "{way}");
        assert!(s.writes().is_empty(), "{way}: {:?}", s.writes());
    }
}

/// The refused reply can be the owner's answer in effect, recorded elsewhere
/// before anything looked at its shape. That stays exit 0, and the text isn't
/// printed or copied.
#[test]
fn a_secret_in_the_answer_already_there_is_not_printed() {
    let reply = secret_reply();
    let [answered, ..] = closes(&stamp(now_ms() - 8 * HOUR), &reply);
    let [at_the_pick, at_the_opening] = passing_late();
    for (way, rows) in [
        at_the_pick,
        at_the_opening,
        ("nobody there", nobody_there()),
    ] {
        let rows = replying(rows, &reply);
        for later in TURNS {
            for mode in MODES {
                let s = session(&rows, later);
                closed_by(&s, &answered, false);
                let out = answer(&s, mode, CALL, &[]);
                let case = format!("{way}, later turn: {later}, attended: {mode:?}");
                assert_eq!(out.status.code(), Some(0), "{case}");
                let v = json(&out.stdout);
                assert_eq!(v["already_recorded"], json!(true), "{case}");
                assert!(s.writes().is_empty(), "{case}: {:?}", s.writes());
                let said = [out.stdout, out.stderr].concat();
                assert!(
                    !String::from_utf8_lossy(&said).contains("AKIA"),
                    "{case}: the text is printed"
                );
                assert!(v.get("text").is_some_and(Value::is_null), "{case}: {v}");
                assert_eq!(v["text_hidden"], json!(true), "{case}: {v}");
                // Only where the harness put it, and where koto had it before.
                assert_eq!(copies(&s), [RECORD, HISTORY], "{case}");
            }
        }
    }
}

/// A pick that passes late and is the owner's answer in effect is no failure
/// either.
#[test]
fn a_late_pick_that_is_the_answer_already_is_no_failure() {
    let [answered, ..] = closes(&stamp(now_ms() - 8 * HOUR), "Postgres");
    for (way, rows) in passing_late() {
        let rows = replying(rows, "Postgres");
        for options in [false, true] {
            for mode in MODES {
                let s = session(&rows, false);
                closed_by(&s, &answered, options);
                let out = answer(&s, mode, CALL, &[]);
                let case = format!("{way}, options: {options}, attended: {mode:?}");
                assert_eq!(out.status.code(), Some(0), "{case}: {out:?}");
                let v = json(&out.stdout);
                assert_eq!(v["already_recorded"], json!(true), "{case}: {v}");
                assert_eq!(v["text"], json!("Postgres"), "{case}: {v}");
                assert!(v.get("text_hidden").is_none(), "{case}: {v}");
                assert!(s.writes().is_empty(), "{case}: {:?}", s.writes());
            }
        }
    }
}

/// A koto that doesn't say whether it read everything stops a pick that passes
/// late. A second run wouldn't change that, so none is asked for.
#[test]
fn a_pick_that_passes_late_isnt_recorded_when_koto_reports_no_unread_parts() {
    for (way, rows) in passing_late() {
        for mode in MODES {
            let s = session(&rows, false);
            holds(&s, |h| {
                h.as_object_mut().unwrap().remove("unread");
            });
            let case = format!("{way}, attended: {mode:?}");
            let e = held_back(&s, &answer(&s, mode, CALL, &[]), "records", &case);
            assert_eq!(e["cause_kind"], json!("unclear"), "{case}: {e}");
            let expected = format!("This pick counts only as of when it was made or its prompt was opened, and a pick like that is stored only when koto reports no part of the question's records that it couldn't read. The koto here doesn't report it. Nothing was recorded, no flag changes that, and the question stays open. T{HAND_OVER}");
            assert_eq!(e["message"], json!(expected), "{case}");
        }
    }
}

/// On an open question the same refusal says how to record a reply typed now.
#[test]
fn a_dismissed_prompt_on_an_open_question_says_how_to_record_a_typed_reply() {
    let mut rows = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "");
    rows.last_mut().unwrap()["toolUseResult"]["answers"] = json!({});
    for mode in MODES {
        let s = session(&rows, false);
        let case = format!("attended: {mode:?}");
        let e = held_back(&s, &answer(&s, mode, CALL, &[]), "card", &case);
        let message = e["message"].as_str().unwrap();
        assert!(
            message.ends_with(". The question is still open. If the owner types their reply now, record it with `shirabe question answer sid-solo/000000000001 --typed` and --option <label> or --words, in the turn they type it."),
            "{case}: {message}"
        );
    }
}

/// The refusal for want of a person on a question koto reads as closed: it says
/// so to the session and to the person.
#[track_caller]
fn says_closed(e: &Value, case: &str) {
    assert_eq!(
        e["say"],
        json!("This answer isn't recorded, and the question was closed already."),
        "{case}: {e}"
    );
    let message = e["message"].as_str().unwrap();
    assert!(
        message.contains("the question was closed already. "),
        "{case}: {message}"
    );
    assert!(!message.contains("stays open"), "{case}: {message}");
}

/// koto can read a question as closed and name nothing that closed it, so there
/// is nothing to print.
#[test]
fn a_refused_pick_on_a_question_closed_by_nothing_named_says_it_was_closed() {
    for later in TURNS {
        for mode in MODES {
            let s = session(&nobody_there(), later);
            holds(&s, |h| h["open"] = json!(false));
            let case = format!("later turn: {later}, attended: {mode:?}");
            let e = no_person(&s, &answer(&s, mode, CALL, &[]), &case);
            assert_eq!(e["cause_kind"], json!("refused"), "{case}: {e}");
            says_closed(&e, &case);
        }
    }
}

/// A pick that passes late on such a question is held back too, and its refusal
/// doesn't say that the question is still open: neither the one over koto's
/// records nor the one over a doubt in the session's own.
#[test]
fn a_late_pick_on_a_question_closed_by_nothing_named_isnt_told_its_open() {
    // Typed long before now: soon after it, the pick would pass as of now.
    let opened = now_ms() - 9 * HOUR;
    let mut secret = queued(opened + 3 * HOUR);
    secret["attachment"]["prompt"] = json!(format!("AKIA{}", "ABCDEFGHIJKLMNOP"));
    let mut opening = untyped_turn(opened, 12 * MIN);
    opening.push(replied("P4", opened + 2 * HOUR, "Postgres"));
    let picks = [
        ("at the pick", typed_while_open(10 * MIN, &[])),
        ("at the opening", opening),
    ];
    let doubts = [
        (
            format!("{secret}\n"),
            format!("The pick is not recorded, no flag changes that, and the question was closed already. T{HAND_OVER}"),
        ),
        (
            "{\"type\": \"us".to_string(),
            format!("The pick is not recorded and the question was closed already. If it's refused again, t{HAND_OVER}"),
        ),
    ];
    for (way, rows) in picks {
        for mode in MODES {
            let s = session(&rows, false);
            holds(&s, |h| h["open"] = json!(false));
            let case = format!("{way}, attended: {mode:?}");
            let e = held_back(&s, &answer(&s, mode, CALL, &[]), "records", &case);
            let message = e["message"].as_str().unwrap();
            assert!(
                message.contains("Nothing was recorded, and no flag changes that. "),
                "{case}: {message}"
            );
            assert!(!message.contains("stays open"), "{case}: {message}");
        }
        for (after, end) in &doubts {
            // A line that can't be read may have started a turn, so a pick made
            // soon after typing is judged as one whose turn has ended, not late.
            if way == "at the pick" && !after.ends_with('\n') {
                continue;
            }
            for mode in MODES {
                let s = session(&rows, false);
                holds(&s, |h| h["open"] = json!(false));
                let record = s
                    .root
                    .join(format!("account/.claude/projects/long-open/{HID}.jsonl"));
                let held = std::fs::read_to_string(&record).unwrap();
                std::fs::write(&record, format!("{held}{after}")).unwrap();
                let case = format!("{way}, {after:?}, attended: {mode:?}");
                let e = held_back(&s, &answer(&s, mode, CALL, &[]), "turn", &case);
                let message = e["message"].as_str().unwrap();
                assert!(message.ends_with(end.as_str()), "{case}: {message}");
                let again = message.starts_with(&format!("{RUN_AGAIN}the prompt for "));
                assert_eq!(again, e["cause_kind"] == "unread", "{case}: {message}");
            }
        }
    }
}

/// The pick's time is the one the harness gave the result's entry. A time the
/// session hands in, that would pass, changes nothing: not as an argument, in
/// the environment, in the prompt's call or in the answer's own content.
#[test]
fn no_pick_time_can_be_handed_in() {
    let rows = typed_while_open(HOUR, &[]);
    let passing = now_ms() - 8 * HOUR + 10 * MIN;
    let at = stamp(passing);
    const NAMES: [&str; 5] = ["timestamp", "at", "time", "picked_at", "answeredAt"];

    let s = session(&rows, false);
    for flag in ["--picked-at", "--at", "--time", "--now"] {
        let out = answer(&s, Some("0"), CALL, &[flag, &at]);
        assert_eq!(out.status.code(), Some(2), "{flag}");
    }
    assert!(s.writes().is_empty(), "{:?}", s.writes());

    for later in TURNS {
        let s = session(&rows, later);
        let mut c = answer_command(&s, Some("0"), CALL, &[]);
        for name in [
            "SHIRABE_PICKED_AT",
            "SHIRABE_NOW",
            "SHIRABE_CLOCK",
            "KOTO_NOW",
            "CLAUDE_CODE_NOW",
        ] {
            c.env(name, &at);
        }
        c.env("SOURCE_DATE_EPOCH", (passing / 1000).to_string());
        no_person(&s, &c.output().unwrap(), "a time in the environment");
    }

    let mut told = rows;
    for r in &mut told {
        let holders: &[&str] = match r["type"].as_str() {
            Some("assistant") => &["/message/content/0/input", "/message/content/0"],
            _ if r["uuid"] == "the-reply" => &["/toolUseResult", "/message/content/0"],
            _ => continue,
        };
        for holder in holders {
            for name in NAMES {
                r.pointer_mut(holder).unwrap()[name] = json!(at);
            }
        }
        if r["uuid"] == "the-reply" {
            r["toolUseResult"]["answers"]["Which one?"] =
                json!(format!("Postgres, picked at {at}"));
            r["message"]["content"][0]["content"] = json!(format!("answered at {at}"));
        }
    }
    refused_everywhere("a time in the call and in the answer", &told);
}

/// No clock applies in a turn a person typed, so the pick passes as of now, also
/// when its call has no time. Where a call without one passes only at the
/// opening is `a_turn_the_guard_couldnt_read_at_the_opening_is_judged_as_the_guard_did`.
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
/// no other time stands in for it: the pick then rests on who was there when
/// it was made.
#[test]
fn a_call_without_a_time_in_an_untyped_turn_rests_on_the_pick() {
    let without = |opened: i64| {
        let mut rows = long_open(opened, 12 * MIN, &[], "Postgres");
        let call = rows.iter().position(|r| r["type"] == "assistant").unwrap();
        rows[call].as_object_mut().unwrap().remove("timestamp");
        rows
    };
    recorded_everywhere(
        "no time, picked soon after the typing",
        &without(now_ms() - 5 * MIN),
    );
    refused_everywhere("no time, picked hours later", &without(now_ms() - 9 * HOUR));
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

    // Two hours before this the person had typed; at it, ten minutes before.
    let passing = now_ms() - 11 * HOUR + 10 * MIN;
    let at = stamp(passing);
    for later in TURNS {
        let s = session(&rows, later);
        let mut c = answer_command(&s, Some("0"), CALL, &[]);
        for name in [
            "SHIRABE_ASKED_AT",
            "SHIRABE_OPENED_AT",
            "SHIRABE_NOW",
            "KOTO_NOW",
            "CLAUDE_CODE_NOW",
        ] {
            c.env(name, &at);
        }
        c.env("SOURCE_DATE_EPOCH", (passing / 1000).to_string());
        no_person(
            &s,
            &c.output().unwrap(),
            "an opening time in the environment",
        );
    }

    let mut told = rows;
    let call = told.iter_mut().find(|r| r["type"] == "assistant").unwrap();
    for holder in [
        "/message/content/0/input/questions/0",
        "/message/content/0/input",
        "/message/content/0",
        "/message",
    ] {
        for name in ["timestamp", "at", "time", "asked_at", "opened_at"] {
            call.pointer_mut(holder).unwrap()[name] = json!(at);
        }
    }
    refused_everywhere("an opening time in the call's input", &told);
}

/// The refusal holds a sentence for the person and says where their pick goes.
/// It doesn't send the session back to them with the same question.
#[test]
fn the_refusal_says_what_to_tell_the_person_and_where_the_pick_goes() {
    let rows = long_open(now_ms() - 9 * HOUR, 2 * HOUR, &[], "Postgres");
    for later in TURNS {
        for mode in MODES {
            let s = session(&rows, later);
            let case = format!("later turn: {later}, attended: {mode:?}");
            let e = no_person(&s, &answer(&s, mode, CALL, &[]), &case);
            assert_eq!(
                e["say"],
                json!("This answer isn't recorded, and the question is still open."),
                "{case}"
            );
            assert_eq!(e["identity"], json!(QUESTION), "{case}");
            let message = e["message"].as_str().unwrap();
            for part in [
                "or that they typed here shortly before the pick",
                "Tell the person what `say` holds. In this same turn, bring their pick, word for word, to whoever dispatched this session; if nobody did, repeat the pick in your reply.",
                "Don't put the question to them again.",
            ] {
                assert!(message.contains(part), "{case}: {part}: {message}");
            }
            assert!(!message.contains("/shirabe:pending"), "{case}: {message}");
        }
    }
}

/// An answer the prompt's own record doesn't show to be the person's is
/// refused however long the prompt was open.
#[test]
fn a_prompt_nobody_answered_is_refused_after_hours_too() {
    type Change = fn(&mut Value);
    let cases: [(&str, Change); 2] = [
        ("closed by itself", |r| {
            r["toolUseResult"]["answers"] = json!({});
        }),
        ("no person's word on the prompt", |r| {
            r["permissionDecision"] = json!({"decision": "accept", "source": "config"});
        }),
    ];
    for (what, change) in cases {
        for mode in MODES {
            let mut rows = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "Postgres");
            change(rows.last_mut().unwrap());
            let s = session(&rows, false);
            let out = answer(&s, mode, CALL, &[]);
            let case = format!("{what}, attended: {mode:?}");
            held_back(&s, &out, "card", &case);
        }
    }
}

/// A prompt a subagent opened isn't in the session's own conversation, so
/// nothing places it in a turn. An attended session leaves it to koto, which
/// refuses it.
#[test]
fn a_subagents_prompt_is_refused_after_hours_too() {
    let mut rows = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "Postgres");
    for r in &mut rows {
        if r["type"] == "assistant" || r["uuid"] == "the-reply" {
            r["isSidechain"] = json!(true);
        }
    }
    let s = session(&rows, false);
    let out = answer(&s, Some("0"), CALL, &[]);
    no_person(&s, &out, "a subagent's prompt");
}

/// Whether `record` opens although it was made unreadable, which it does for a
/// user no permission holds back. `case` can't run then, and a line says so.
fn can_still_read(record: &Path, case: &str) -> bool {
    let opens = std::fs::File::open(record).is_ok();
    if opens {
        eprintln!("not run: {case}: this user can read every file");
    }
    opens
}

/// `answer` in an unattended session whose record `hide` keeps from being
/// read, and again once `show` has brought it back: refused with a message that
/// starts with the same command, which then records the pick. `why` is how the
/// reason after it starts, and `say` the sentence for the person.
#[track_caller]
fn unread_then_recorded(why: &str, say: &str, hide: fn(&Path), show: fn(&Path)) {
    let rows = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "Postgres");
    let s = session(&rows, false);
    let record = s
        .root
        .join(format!("account/.claude/projects/long-open/{HID}.jsonl"));
    hide(&record);
    if can_still_read(&record, why) {
        return;
    }
    let e = no_person(&s, &answer(&s, Some("0"), CALL, &[]), why);
    show(&record);
    assert_eq!(e["cause_kind"], json!("unread"), "{e}");
    assert_eq!(e["say"], json!(say), "{e}");
    let message = e["message"].as_str().unwrap();
    assert!(
        message.starts_with(&format!("{RUN_AGAIN}{why}")),
        "{message}"
    );
    assert!(
        message.ends_with(
            ". If it's refused again, tell the person what `say` holds and, in this same turn, bring their pick, word for word, to whoever dispatched this session; if nobody did, repeat the pick in your reply. If the pick is a password, a token or a key, say only that and don't repeat it. Don't put the question to them again."
        ),
        "{message}"
    );
    let out = answer(&s, Some("0"), CALL, &[]);
    assert_eq!(out.status.code(), Some(0), "{out:?}");
    assert_eq!(answers(&s), 1);
}

#[test]
fn a_record_that_cant_be_found_is_worth_another_run() {
    unread_then_recorded(
        "no person can be shown to be attending this session; it runs unattended and its record can't be read, so nothing was recorded for sid-solo/000000000001. ",
        "This answer isn't recorded.",
        |p| std::fs::rename(p, p.with_extension("away")).unwrap(),
        |p| std::fs::rename(p.with_extension("away"), p).unwrap(),
    );
}

#[test]
fn a_record_that_cant_be_read_is_worth_another_run() {
    unread_then_recorded(
        "this session's record couldn't be read to the end",
        "This answer isn't recorded, and the question is still open.",
        |p| std::fs::set_permissions(p, std::fs::Permissions::from_mode(0o000)).unwrap(),
        |p| std::fs::set_permissions(p, std::fs::Permissions::from_mode(0o600)).unwrap(),
    );
}

/// On a closed question the same refusal says that it was closed, and still asks
/// for one more run: with the record read, that run judges the pick.
#[test]
fn a_record_that_cant_be_read_on_a_closed_question_says_it_was_closed() {
    let closed_at = stamp(now_ms() - 8 * HOUR);
    let rows = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "Postgres");
    for close in &closes(&closed_at, "SQLite") {
        let s = session(&rows, false);
        closed_by(&s, close, false);
        let case = format!("unreadable, {}", close.1["kind"]);
        let record = s
            .root
            .join(format!("account/.claude/projects/long-open/{HID}.jsonl"));
        let mode = |m| std::fs::set_permissions(&record, std::fs::Permissions::from_mode(m));
        mode(0o000).unwrap();
        if can_still_read(&record, &case) {
            return;
        }
        let e = no_person(&s, &answer(&s, Some("0"), CALL, &[]), &case);
        mode(0o600).unwrap();
        assert_eq!(e["cause_kind"], json!("unread"), "{case}: {e}");
        says_closed(&e, &case);
        let message = e["message"].as_str().unwrap();
        assert!(
            message.starts_with(&format!(
                "{RUN_AGAIN}this session's record couldn't be read to the end"
            )),
            "{case}: {message}"
        );
        assert!(
            message.contains("; the pick isn't recorded, and the question was closed already. If it's refused again, tell the person"),
            "{case}: {message}"
        );
        let out = answer(&s, Some("0"), CALL, &[]);
        stays_closed(&s, &out, &closed_at, COUNTS_EARLIER, &case);
    }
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

/// A result that names a turn begun while the prompt was open. The record held
/// nothing of that turn when the prompt opened, so it shows nobody there then.
/// The case is made up: no record from the harness is known to hold one.
#[test]
fn a_turn_begun_while_the_prompt_was_open_shows_nobody_at_its_opening() {
    let opened = now_ms() - 9 * HOUR;
    let mut rows = untyped_turn(opened, 2 * HOUR);
    rows.push(notice("P5", 5, opened + HOUR));
    rows.push(replied("P5", now_ms() - MIN, "Postgres"));
    let mut recorded = Vec::new();
    for later in TURNS {
        for mode in MODES {
            let s = session(&rows, later);
            if answer(&s, mode, CALL, &[]).status.success() {
                recorded.push((later, mode));
            }
        }
    }
    assert!(
        recorded.is_empty(),
        "recorded in (later turn, attended): {recorded:?}"
    );
    refused_everywhere("the result names a later turn", &rows);
}

/// A turn that had begun by the opening, under a label the guard doesn't know,
/// is one the guard lets ask outside an unattended session. The pick is
/// recorded there, also when a later entry shows that nobody typed the turn.
#[test]
fn a_turn_the_guard_couldnt_read_at_the_opening_is_judged_as_the_guard_did() {
    let opened = now_ms() - 9 * HOUR;
    let before = [
        typed("P1", 1, opened - 3 * HOUR),
        typed("P2", 2, opened - 2 * HOUR),
        user(
            "P4",
            4,
            opened - 5 * MIN,
            json!({"turnOrigin": "unheard-of"}),
        ),
    ];
    // The guard needs no clock there, so neither does a call without a time.
    let mut timeless = ask(opened);
    timeless.as_object_mut().unwrap().remove("timestamp");
    for (what, call) in [("a time", ask(opened)), ("no time", timeless)] {
        let mut rows = before.to_vec();
        rows.push(call);
        rows.push(compacted("P4", 4, opened + MIN));
        rows.push(replied("P4", now_ms() - MIN, "Postgres"));
        for mode in MODES {
            let there = mode != Some("0");
            let s = Standin::new();
            assert_eq!(guard_allows(&s, &before, mode), there, "{mode:?}");
            for later in TURNS {
                let s = session(&rows, later);
                let out = answer(&s, mode, CALL, &[]);
                let case = format!("{what}, later turn: {later}, attended: {mode:?}");
                if there {
                    assert_eq!(out.status.code(), Some(0), "{case}: {out:?}");
                    assert_eq!(answers(&s), 1, "{case}");
                } else {
                    no_person(&s, &out, &case);
                }
            }
        }
    }
}

/// For one record and one opening time, picked long after anybody typed,
/// `answer` records what the guard let open. The guard judges the record as it
/// stands when the prompt opens; `answer` judges the same turns nine hours
/// later.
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
