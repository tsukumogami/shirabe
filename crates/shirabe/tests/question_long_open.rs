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
    c.env("SHIRABE_PRE_ACTION_HOOK", "off")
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
/// pick's own turn as in a later one, and nothing is recorded.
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
        }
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
            let expected = format!("Nothing shows that a person is here now, and a pick like that is stored only when koto reports no part of the question's records that it couldn't read. koto named the parts printed in unread. Nothing was recorded, no flag changes that, and the question stays open. Run the same command once more, since a part may be readable then. If it's refused again, t{HAND_OVER}");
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

/// A question closed elsewhere before the pick stays as it was closed, whoever
/// closed it and whether or not it has options of its own.
#[test]
fn a_pick_that_passes_late_replaces_no_close() {
    let closed_at = stamp(now_ms() - 8 * HOUR + MIN);
    let answered = json!({
        "session": "elsewhere", "id": "000000000007", "outcome": "answered", "text": "SQLite",
        "decider": {"kind": "person", "handle": "owner"}, "run_mode": "attended",
        "time": closed_at, "settled_by": "person", "reading": "verified",
    });
    let quoted = |kind: &str| {
        json!({
            "kind": kind, "session": "elsewhere", "id": "000000000007",
            "written_by": "session", "time": closed_at, "words": "use SQLite",
        })
    };
    let closes = [
        ("answer", answered),
        ("closed_by", quoted("settled-on-intent")),
        ("closed_by", quoted("moot")),
    ];
    for (way, rows) in passing_late() {
        for (key, close) in &closes {
            for options in [false, true] {
                for mode in MODES {
                    let s = session(&rows, false);
                    holds(&s, |h| {
                        h["open"] = json!(false);
                        h[*key] = close.clone();
                        if options {
                            h["question"]["options"] =
                                json!([{"label": "Postgres"}, {"label": "SQLite"}]);
                        }
                    });
                    let case = format!(
                        "{way}, {}, options: {options}, attended: {mode:?}",
                        close["kind"]
                    );
                    let e = held_back(&s, &answer(&s, mode, CALL, &[]), "answered", &case);
                    assert_eq!(e["closed_by"]["time"], json!(closed_at), "{case}: {e}");
                    let message = e["message"].as_str().unwrap();
                    assert!(message.contains("is already closed"), "{case}: {message}");
                    assert!(
                        message.ends_with("The question stays closed. Tell the person what closed it. In this same turn, bring their pick, word for word, to whoever dispatched this session; if nobody did, repeat the pick in your reply. Don't put the question to them again"),
                        "{case}: {message}"
                    );
                    assert!(!message.contains("new prompt"), "{case}: {message}");
                    assert!(
                        !message.contains("raise a new question"),
                        "{case}: {message}"
                    );
                }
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
            assert_ne!(out.status.code(), Some(0), "{case}");
            assert_eq!(answers(&s), 0, "{case}");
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

/// `answer` in an unattended session whose record `hide` keeps from being
/// read, and again once `show` has brought it back: refused with a next step
/// that starts with the same command, which then records the pick.
#[track_caller]
fn unread_then_recorded(why: &str, hide: fn(&Path), show: fn(&Path)) {
    let rows = long_open(now_ms() - 9 * HOUR, 12 * MIN, &[], "Postgres");
    let s = session(&rows, false);
    let record = s
        .root
        .join(format!("account/.claude/projects/long-open/{HID}.jsonl"));
    hide(&record);
    if std::fs::File::open(&record).is_ok() {
        // No permission holds this user back.
        return;
    }
    let e = no_person(&s, &answer(&s, Some("0"), CALL, &[]), why);
    show(&record);
    assert_eq!(e["cause_kind"], json!("unread"), "{e}");
    assert_eq!(
        e["say"],
        json!("This answer isn't recorded, and the question is still open."),
        "{e}"
    );
    let message = e["message"].as_str().unwrap();
    assert!(message.contains(why), "{message}");
    assert!(
        message.ends_with(
            ". Run the same command once more. If it's refused again, tell the person what `say` holds and, in this same turn, bring their pick, word for word, to whoever dispatched this session; if nobody did, repeat the pick in your reply. Don't put the question to them again."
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
        "it runs unattended and its record can't be read",
        |p| std::fs::rename(p, p.with_extension("away")).unwrap(),
        |p| std::fs::rename(p.with_extension("away"), p).unwrap(),
    );
}

#[test]
fn a_record_that_cant_be_read_is_worth_another_run() {
    unread_then_recorded(
        "this session's record couldn't be read to the end",
        |p| std::fs::set_permissions(p, std::fs::Permissions::from_mode(0o000)).unwrap(),
        |p| std::fs::set_permissions(p, std::fs::Permissions::from_mode(0o600)).unwrap(),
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
    let mut rows = before.to_vec();
    rows.push(ask(opened));
    rows.push(compacted("P4", 4, opened + MIN));
    rows.push(replied("P4", now_ms() - MIN, "Postgres"));
    for mode in MODES {
        let there = mode != Some("0");
        let s = Standin::new();
        assert_eq!(guard_allows(&s, &before, mode), there, "{mode:?}");
        for later in TURNS {
            let s = session(&rows, later);
            let out = answer(&s, mode, CALL, &[]);
            let case = format!("later turn: {later}, attended: {mode:?}");
            if there {
                assert_eq!(out.status.code(), Some(0), "{case}: {out:?}");
                assert_eq!(answers(&s), 1, "{case}");
            } else {
                no_person(&s, &out, &case);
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
