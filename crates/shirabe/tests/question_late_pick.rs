//! `shirabe question answer` for a pick the owner made in an earlier turn of
//! the same session, against the koto stand-in.
//!
//! The pick stands until the owner may have changed their mind: it is stored
//! when they have typed nothing since, stored with a flag once the caller has
//! read what they typed, and refused when the record leaves a doubt or a
//! later prompt put the same question.
//!
//! The record is read where koto reads it, under the account's home, which
//! `KOTO_TEST_ACCOUNT_HOME` points at a directory under the stand-in's root,
//! so no test writes into the real `~/.claude/projects`.

mod guard_records;
mod question_support;

use std::process::Output;

use guard_records::{now_ms, queued_command, stamp};
use question_support::{good, header, json, stored_of, Standin};
use serde_json::{json, Value};

const QUESTION: &str = "sid-solo/000000000001";
const HID: &str = "shirabe-late-pick-test";
const CALL: &str = "toolu_pick";
const KEY: &str = "question/typed-since/solo/000000000001/toolu_pick-1.json";
/// How long ago the pick was made: past the guard's patience, so a pick
/// judged by when the retry runs would find nobody attending.
const AGO_MS: i64 = 3 * 3600 * 1000;

fn user(turn: &str, index: u64, id: &str, content: Value, labels: Value) -> Value {
    let mut e = json!({
        "type": "user", "isSidechain": false, "promptId": turn, "turnPromptId": turn,
        "turnPosition": {"promptIndex": index, "turnIndex": index},
        "timestamp": stamp(now_ms() - AGO_MS), "uuid": id,
        "message": {"role": "user", "content": content},
    });
    for (k, v) in labels.as_object().unwrap() {
        e[k] = v.clone();
    }
    e
}

fn typed(turn: &str, index: u64, id: &str, text: &str) -> Value {
    user(
        turn,
        index,
        id,
        json!(text),
        json!({"turnOrigin": "human", "origin": {"kind": "human"}, "promptSource": "typed"}),
    )
}

fn notice(turn: &str, index: u64) -> Value {
    user(
        turn,
        index,
        &format!("notice-{turn}"),
        json!("a background task finished"),
        json!({"turnOrigin": "task_notification", "origin": {"kind": "task-notification"}, "promptSource": "system"}),
    )
}

fn peer(turn: &str, index: u64) -> Value {
    user(
        turn,
        index,
        &format!("peer-{turn}"),
        json!("a message from another session"),
        json!({"turnOrigin": "peer", "origin": {"kind": "peer"}, "promptSource": "system"}),
    )
}

/// A message typed while a turn was running.
fn queued(id: &str, text: &str, origin: Value) -> Value {
    let mut a = json!({"prompt": text});
    if !origin.is_null() {
        a["origin"] = origin;
    }
    let mut e: Value = serde_json::from_str(&queued_command(a, &stamp(now_ms() - AGO_MS))).unwrap();
    e["uuid"] = json!(id);
    e
}

fn ask(call: &str, identity: &str) -> Value {
    json!({"type": "assistant", "isSidechain": false, "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": call, "name": "AskUserQuestion", "input": {"questions": [
            {"header": header(identity), "question": "Which one?", "options": []}
        ]}}
    ]}})
}

/// A tool's result names its turn as `promptId` alone in every record this
/// project's sessions hold.
fn result(turn: &str, id: &str, content: Value, labels: Value) -> Value {
    let mut e = user(turn, 0, id, content, labels);
    for k in ["turnPromptId", "turnPosition"] {
        e.as_object_mut().unwrap().remove(k);
    }
    e
}

fn picked(turn: &str, call: &str) -> Value {
    result(
        turn,
        &format!("picked-{call}"),
        json!([{"type": "tool_result", "tool_use_id": call, "content": "answered"}]),
        json!({"toolUseResult": {"questions": [], "answers": {}}}),
    )
}

/// The owner typed in turn P2 and picked an answer there; `after` follows.
fn session(after: &[Value]) -> Standin {
    let s = Standin::new();
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write(
        "show-answer.json",
        r#"{"v":1,"id":"000000000009","session":"manager","reading":"verified","decision":{"text":"Postgres"}}"#,
    );
    record(&s, after);
    s
}

fn record(s: &Standin, after: &[Value]) {
    let mut rows = vec![
        typed("P1", 1, "m1", "start"),
        typed("P2", 2, "m2", "what is pending?"),
        ask(CALL, QUESTION),
        picked("P2", CALL),
    ];
    rows.extend_from_slice(after);
    let dir = s.root.join("account/.claude/projects/late-pick");
    std::fs::create_dir_all(&dir).unwrap();
    let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
    std::fs::write(dir.join(format!("{HID}.jsonl")), text).unwrap();
}

fn answer(s: &Standin, attended: &str, more: &[&str]) -> Output {
    command(s, attended, more).output().unwrap()
}

fn command(s: &Standin, attended: &str, more: &[&str]) -> assert_cmd::Command {
    let mut args = vec!["answer", QUESTION, "--in", "manager"];
    args.extend(["--call", CALL, "--position", "1"]);
    args.extend_from_slice(more);
    let mut c = s.cmd(&args);
    c.env("KOTO_TEST_ACCOUNT_HOME", s.root.join("account"))
        .env("SHIRABE_PRE_ACTION_HOOK", "off")
        .env("CLAUDE_CODE_SESSION_ATTENDED", attended)
        .env("CLAUDE_CODE_SESSION_ID", HID);
    c
}

fn answers(s: &Standin) -> Vec<String> {
    s.log()
        .into_iter()
        .filter(|l| l.starts_with("decisions answer") && !l.contains("--help"))
        .collect()
}

/// The command stored the pick: its output.
#[track_caller]
fn stored(s: &Standin, out: &Output) -> Value {
    let said = String::from_utf8_lossy(&out.stdout);
    assert_eq!(out.status.code(), Some(0), "the pick was refused: {said}");
    let calls = answers(s);
    assert_eq!(calls.len(), 1, "{calls:?}");
    let prompt = format!("--prompt {HID}/{CALL}/1");
    assert!(calls[0].contains(&prompt), "{calls:?}");
    json(&out.stdout)
}

/// The command refused the pick and wrote nothing: its error.
#[track_caller]
fn refused(s: &Standin, out: &Output) -> Value {
    let said = String::from_utf8_lossy(&out.stdout);
    assert_eq!(out.status.code(), Some(1), "{said}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["code"], json!("refused"), "{e}");
    assert_eq!(e["field"], json!("turn"), "{e}");
    assert_eq!(e["identity"], json!(QUESTION), "{e}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    assert!(!s.data.join("context/manager").exists());
    e
}

/// The ids in `typed_since`.
fn listed(e: &Value) -> Vec<&str> {
    e["typed_since"]
        .as_array()
        .unwrap_or_else(|| panic!("no typed_since: {e}"))
        .iter()
        .map(|m| m["id"].as_str().unwrap())
        .collect()
}

/// tsukumogami/shirabe#2601: a turn the owner didn't start ended the pick's
/// turn, and the command refused the pick for good.
#[test]
fn a_pick_is_stored_in_a_later_turn_the_owner_did_not_start() {
    let s = session(&[notice("P3", 3), peer("P4", 4)]);
    for attended in ["1", "0"] {
        let _ = std::fs::remove_file(s.data.join("log"));
        let out = stored(&s, &answer(&s, attended, &[]));
        assert_eq!(out["reading"], json!("verified"), "{out}");
        // Nothing was typed, so nothing is kept beside it.
        assert!(out.get("typed_since_kept").is_none(), "{out}");
        assert!(!answers(&s)[0].contains("--reason"));
    }
}

#[test]
fn what_the_owner_typed_since_is_printed_and_nothing_is_written() {
    let s = session(&[
        queued("m3", "while you work", json!({"kind": "human"})),
        typed("P3", 3, "m4", "thanks"),
    ]);
    for attended in ["1", "0"] {
        let e = refused(&s, &answer(&s, attended, &[]));
        assert_eq!(listed(&e), ["m3", "m4"]);
        assert_eq!(e["typed_since"][0]["text"], json!("while you work"));
        assert_eq!(e["typed_since"][1]["text"], json!("thanks"));
        // Both ways on: the flag, and asking again.
        let retry = format!("shirabe question answer {QUESTION} --in manager --call {CALL} --position 1 --unrelated-through m4");
        assert_eq!(e["retry_command"], json!(retry), "{e}");
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains(&retry), "{msg}");
        assert!(msg.contains("put the question to the owner again"), "{msg}");
    }
}

#[test]
fn a_message_typed_while_the_picks_own_turn_ran_counts() {
    // It started no turn of its own; a notice ended the pick's turn.
    let s = session(&[
        queued("m3", "wait", json!({"kind": "human"})),
        notice("P3", 3),
    ]);
    let e = refused(&s, &answer(&s, "1", &[]));
    assert_eq!(listed(&e), ["m3"]);
}

#[test]
fn the_flag_stores_the_pick_and_the_later_words_beside_it() {
    let s = session(&[
        typed("P3", 3, "m3", "thanks"),
        typed("P4", 4, "m4", "run the tests"),
    ]);
    let out = stored(&s, &answer(&s, "1", &["--unrelated-through", "m4"]));
    let kept = &out["typed_since_kept"];
    assert_eq!(
        kept,
        &json!({"kept": true, "session": "manager", "key": KEY}),
        "{out}"
    );
    let words = std::fs::read(s.data.join("context/manager").join(KEY)).unwrap();
    let words: Value = serde_json::from_slice(&words).unwrap();
    assert_eq!(words["identity"], json!(QUESTION));
    assert_eq!(words["ids"], json!(["m3", "m4"]));
    assert_eq!(words["messages"][0]["text"], json!("thanks"));
    assert_eq!(words["messages"][1]["text"], json!("run the tests"));
    // The answer names the messages. Their words are on no command line.
    assert!(answers(&s)[0].contains("m3, m4"), "{:?}", answers(&s));
    let lines = s.rawlog().join("\n");
    assert!(!lines.contains("thanks") && !lines.contains("run the tests"));
}

#[test]
fn the_flag_is_refused_again_when_more_was_typed() {
    let s = session(&[typed("P3", 3, "m3", "thanks")]);
    let e = refused(&s, &answer(&s, "1", &[]));
    assert_eq!(listed(&e), ["m3"]);
    record(
        &s,
        &[
            typed("P3", 3, "m3", "thanks"),
            typed("P4", 4, "m4", "use the other one"),
        ],
    );
    let e = refused(&s, &answer(&s, "1", &["--unrelated-through", "m3"]));
    assert_eq!(listed(&e), ["m4"], "what was read isn't printed again");
    assert_eq!(e["typed_since"][0]["text"], json!("use the other one"));
    // An id that names none of them clears none of them.
    let e = refused(&s, &answer(&s, "1", &["--unrelated-through", "other"]));
    assert_eq!(listed(&e), ["m3", "m4"]);
}

#[test]
fn no_printed_retry_with_the_flag_can_outlast_ten_minutes() {
    // Storing the later words is one more call after the pick is stored, and
    // a retry cut off there wouldn't say the pick was stored.
    let s = session(&[typed("P3", 3, "m3", "thanks")]);
    let held = |e: &Value| {
        let line = e["retry_command"].as_str().unwrap();
        assert!(
            line.ends_with("--unrelated-through m3 --read-timeout 530"),
            "{e}"
        );
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("590 seconds"), "{msg}");
    };
    let long = |more: &[&str]| {
        let mut c = command(&s, "1", more);
        c.env("SHIRABE_KOTO_READ_TIMEOUT", "3600");
        c.output().unwrap()
    };
    held(&refused(&s, &long(&[])));
    held(&refused(&s, &long(&["--read-timeout", "540"])));
    // A read that stops before the write prints the other retry.
    s.write("sleep", "decisions history\n");
    let out = long(&["--unrelated-through", "m3"]);
    assert_eq!(out.status.code(), Some(10), "{out:?}");
    held(&json(&out.stdout)["error"]);
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn words_typed_when_turning_down_a_tool_call_are_printed_first() {
    let mut no = result(
        "P2",
        "m3",
        json!([{"type": "tool_result", "tool_use_id": "toolu_x", "is_error": true, "content": "turned down"}]),
        json!({"toolDenialKind": "user-rejected", "holdsPersonsWords": true}),
    );
    no["userFeedback"] = json!("no, use SQLite");
    let s = session(&[no, notice("P3", 3)]);
    let e = refused(&s, &answer(&s, "1", &[]));
    assert_eq!(listed(&e), ["m3"]);
    assert_eq!(e["typed_since"][0]["text"], json!("no, use SQLite"));
}

/// Refused with and without the flag, and nothing typed is printed.
#[track_caller]
fn doubtful(after: &[Value], says: &str, never: &str) {
    let s = session(after);
    for more in [&[][..], &["--unrelated-through", "m3"][..]] {
        let out = answer(&s, "1", more);
        let e = refused(&s, &out);
        assert!(e["message"].as_str().unwrap().contains(says), "{e}");
        assert!(e.get("typed_since").is_none(), "{e}");
        assert!(e.get("retry_command").is_none(), "{e}");
        for stream in [&out.stdout, &out.stderr] {
            assert!(!String::from_utf8_lossy(stream).contains(never));
        }
    }
}

#[test]
fn a_later_turn_nothing_says_who_started_is_refused_flag_or_not() {
    let unlabelled = user("P3", 3, "m3", json!("SOMEONES-WORDS"), json!({}));
    let says = "doesn't say who started a later turn";
    doubtful(&[unlabelled], says, "SOMEONES-WORDS");
    let sent = queued("m3", "SOMEONES-WORDS", Value::Null);
    doubtful(&[sent, notice("P3", 3)], says, "SOMEONES-WORDS");
}

/// Nothing else in the record says the pick's turn ended.
#[test]
fn a_later_message_too_long_for_the_guard_or_naming_no_turn_ends_the_turn() {
    let image = json!([
        {"type": "text", "text": "SOMEONES-WORDS"},
        {"type": "image", "source": {"type": "base64", "data": "A".repeat(5 << 20)}},
    ]);
    let mut long = typed("P3", 3, "m3", "");
    long["message"]["content"] = image;
    doubtful(&[long], "can't be shown in full", "SOMEONES-WORDS");
    let mut nameless = user("P3", 3, "m3", json!("SOMEONES-WORDS"), json!({}));
    for k in ["promptId", "turnPromptId", "turnPosition"] {
        nameless.as_object_mut().unwrap().remove(k);
    }
    let says = "doesn't say who started a later turn";
    doubtful(&[nameless], says, "SOMEONES-WORDS");
}

/// niwa's record of this session: one entry of each of `kinds`, a second
/// apart, from a minute after the pick.
fn ledger(s: &Standin, kinds: &[&str]) -> String {
    use std::os::unix::fs::PermissionsExt;
    let root = s.root.join("ws");
    std::fs::create_dir_all(root.join(".niwa")).unwrap();
    std::fs::write(root.join(".niwa/workspace.toml"), "").unwrap();
    let state = root.join(".niwa-launch/session-state");
    std::fs::create_dir_all(&state).unwrap();
    let at = now_ms() - AGO_MS + 60_000;
    let entries: Vec<Value> = kinds
        .iter()
        .enumerate()
        .map(|(i, k)| json!({"at": stamp(at + 1_000 * i as i64), "kind": k}))
        .collect();
    let body = json!({"schema": "niwa.session-state/v2", "session_id": HID, "ledger": entries});
    let p = state.join(format!("{HID}.json"));
    std::fs::write(&p, body.to_string()).unwrap();
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600)).unwrap();
    state.display().to_string()
}

#[test]
fn a_message_niwas_ledger_claims_is_still_shown() {
    // Dated just after the ledger's entry, so niwa's rule claims the turn or
    // leaves it nobody's. Either way it may be the owner taking the pick back.
    let mut said = typed("P3", 3, "m3", "no, use SQLite");
    said["timestamp"] = json!(stamp(now_ms() - AGO_MS + 70_000));
    for kinds in [
        &["observe"][..],
        &["outside-resume"],
        &["retask", "outside-resume"],
    ] {
        let s = session(&[said.clone()]);
        let state = ledger(&s, kinds);
        let mut c = command(&s, "1", &[]);
        let out = c.env("NIWA_SESSION_STATE_DIR", &state).output().unwrap();
        let e = refused(&s, &out);
        assert_eq!(
            e["typed_since"][0]["text"],
            json!("no, use SQLite"),
            "{kinds:?}"
        );
        let mut c = command(&s, "1", &["--unrelated-through", "m3"]);
        let out = c.env("NIWA_SESSION_STATE_DIR", &state).output().unwrap();
        stored(&s, &out);
    }
}

#[test]
fn words_typed_into_another_prompt_are_read_before_the_pick_is_stored() {
    let other = |answer: &str| {
        let mut ask = ask("other", "sid-solo/0000000000ff");
        ask["message"]["content"][0]["input"]["questions"][0]["question"] = json!("Which cache?");
        ask["message"]["content"][0]["input"]["questions"][0]["options"] =
            json!([{"label": "Redis"}]);
        let mut result = picked("P3", "other");
        result["toolUseResult"]["answers"] = json!({"Which cache?": answer});
        session(&[notice("P3", 3), ask, result])
    };
    let s = other("Redis");
    stored(&s, &answer(&s, "1", &[]));
    let s = other("Redis. And for the store, no, use SQLite");
    let e = refused(&s, &answer(&s, "1", &[]));
    let text = e["typed_since"][0]["text"].as_str().unwrap_or("");
    assert!(text.contains("no, use SQLite"), "{e}");
}

/// A failed run's output as the harness records it.
fn recorded(out: &Output) -> String {
    let text = |b: &[u8]| String::from_utf8_lossy(b).trim_end().to_string();
    let code = out.status.code().unwrap();
    format!(
        "Exit code {code}\n{}\n{}",
        text(&out.stderr),
        text(&out.stdout)
    )
}

#[test]
fn messages_that_dont_fit_one_refusal_are_printed_by_the_next_run() {
    // Past 10,000 characters the harness cuts the middle out of a failed
    // command's output, and a message cut there would never be read.
    let ids: Vec<String> = (0..12)
        .map(|i| format!("m{i}-{}", "0".repeat(32)))
        .collect();
    let rows: Vec<Value> = ids
        .iter()
        .map(|id| typed("P3", 3, id, &"word ".repeat(200)))
        .collect();
    let s = session(&rows);
    let mut read: Vec<String> = Vec::new();
    let mut flag: Vec<String> = Vec::new();
    let mut runs = 0;
    let out = loop {
        let more: Vec<&str> = flag.iter().map(String::as_str).collect();
        let out = answer(&s, "1", &more);
        if out.status.success() {
            break out;
        }
        runs += 1;
        assert!(runs < 12, "it never ends");
        let size = recorded(&out).chars().count();
        assert!(size < 10_000, "{size} characters");
        let e = refused(&s, &out);
        let shown = listed(&e);
        let last = shown.last().unwrap().to_string();
        read.extend(shown.iter().map(|i| i.to_string()));
        let left = ids.len() - read.len();
        assert_eq!(e["typed_since_left"], json!(left), "{e}");
        let msg = e["message"].as_str().unwrap();
        assert_eq!(msg.contains("more didn't fit here"), left > 0, "{msg}");
        // The retry names the last one printed, never one still to come.
        assert!(e["retry_command"].as_str().unwrap().ends_with(&last), "{e}");
        flag = vec!["--unrelated-through".into(), last];
    };
    assert!(runs > 1, "they all fitted, so this tested nothing");
    assert_eq!(read, ids);
    stored(&s, &out);
}

#[test]
fn a_message_too_long_to_print_whole_is_refused_flag_or_not() {
    let long = "SOMEONES-WORDS ".repeat(1000);
    doubtful(
        &[typed("P3", 3, "m3", &long)],
        "too long to be printed here whole",
        "SOMEONES-WORDS",
    );
}

#[test]
fn one_flag_passes_every_tool_call_the_owner_approved() {
    let approved = |id: &str, said: &str| {
        let mut e = picked("P3", id);
        e["toolUseResult"] = json!({});
        e["permissionDecision"] = json!({"source": "user_temporary", "decision": "accept"});
        e["message"]["content"][0]["content"] = json!(said);
        e
    };
    let mut after = vec![notice("P3", 3)];
    after.extend(["a", "b", "c"].map(|id| approved(id, "done")));
    let s = session(&after);
    let out = answer(&s, "1", &[]);
    let e = refused(&s, &out);
    assert_eq!(listed(&e), ["picked-a", "picked-b", "picked-c"]);
    assert!(e["retry_command"].as_str().unwrap().contains("picked-c"));
    // The owner approved that run too, and its result is in the record now.
    // It is this run's own output, joined the way the harness recorded a
    // failed run of this command: the status, standard error, standard output.
    let refusal = recorded(&out);
    let mut failed = approved("d", &refusal);
    failed["message"]["content"][0]["is_error"] = json!(true);
    after.push(failed);
    record(&s, &after);
    stored(&s, &answer(&s, "1", &["--unrelated-through", "picked-c"]));
}

#[test]
fn an_entry_of_an_unlisted_type_is_read_like_a_later_message() {
    let odd = |text: &str| json!({"type": "aside", "text": text});
    let first = [notice("P3", 3), odd("no, use SQLite")];
    let s = session(&first);
    let e = refused(&s, &answer(&s, "1", &[]));
    assert_eq!(e["typed_since"][0]["type"], json!("aside"), "{e}");
    assert_eq!(e["typed_since"][0]["text"], json!("no, use SQLite"));
    let id = e["typed_since"][0]["id"].as_str().unwrap().to_string();
    assert!(
        e["retry_command"].as_str().unwrap().contains(&id),
        "the retry names it: {e}"
    );
    // A newer one is shown before the flag is taken.
    let flag = ["--unrelated-through", id.as_str()];
    record(&s, &[&first[..], &[odd("really")]].concat());
    let e = refused(&s, &answer(&s, "1", &flag));
    assert_eq!(e["typed_since"].as_array().unwrap().len(), 1, "{e}");
    assert_eq!(e["typed_since"][0]["text"], json!("really"));
    // Named, it is stored beside the pick.
    record(&s, &first);
    let out = answer(&s, "1", &flag);
    assert_eq!(stored(&s, &out)["typed_since_kept"]["kept"], json!(true));
    let kept: Value =
        serde_json::from_slice(&std::fs::read(s.data.join("context/manager").join(KEY)).unwrap())
            .unwrap();
    assert_eq!(kept["messages"][0]["type"], json!("aside"), "{kept}");
    assert_eq!(kept["messages"][0]["text"], json!("no, use SQLite"));
}

#[test]
fn a_pick_the_record_places_in_no_turn_is_refused_flag_or_not() {
    let s = session(&[]);
    let path = s
        .root
        .join(format!("account/.claude/projects/late-pick/{HID}.jsonl"));
    let mut pick = picked("P2", CALL);
    for k in ["promptId", "turnPromptId", "turnPosition"] {
        pick.as_object_mut().unwrap().remove(k);
    }
    let rows = [typed("P2", 2, "m2", "hello"), ask(CALL, QUESTION), pick];
    let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
    std::fs::write(path, text).unwrap();
    for more in [&[][..], &["--unrelated-through", "m3"][..]] {
        let e = refused(&s, &answer(&s, "1", more));
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("doesn't say which turn"), "{msg}");
    }
}

#[test]
fn a_repeat_of_the_question_in_the_picks_own_turn_replaces_the_pick() {
    let s = session(&[ask("toolu_again", QUESTION), picked("P2", "toolu_again")]);
    let e = refused(&s, &answer(&s, "1", &[]));
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("a later prompt put"), "{msg}");
}

#[test]
fn a_later_message_shaped_like_a_secret_is_refused_and_never_shown() {
    let key = format!("AKIA{}", "ABCDEFGHIJKLMNOP");
    doubtful(
        &[typed("P3", 3, "m3", &format!("use {key}"))],
        "has the shape of a secret",
        &key,
    );
}

#[test]
fn a_later_prompt_for_the_same_question_replaces_the_pick() {
    // Whether or not it was answered.
    let says = "a later prompt put sid-solo/000000000001 to the owner again";
    let again = ask("toolu_again", QUESTION);
    doubtful(&[notice("P3", 3), again.clone()], says, "typed_since");
    doubtful(
        &[notice("P3", 3), again, picked("P3", "toolu_again")],
        says,
        "typed_since",
    );
}

#[test]
fn a_pick_in_a_prompt_for_another_question_is_not_typing() {
    let s = session(&[
        notice("P3", 3),
        ask("toolu_other", "sid-solo/000000000002"),
        picked("P3", "toolu_other"),
    ]);
    stored(&s, &answer(&s, "1", &[]));
}

#[test]
fn a_pick_made_with_nobody_there_is_refused_whoever_types_later() {
    let s = session(&[]);
    let dir = s.root.join("account/.claude/projects/late-pick");
    let rows = [
        notice("P1", 1),
        notice("P2", 2),
        ask(CALL, QUESTION),
        picked("P2", CALL),
        typed("P3", 3, "m3", "thanks"),
    ];
    let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
    std::fs::write(dir.join(format!("{HID}.jsonl")), text).unwrap();
    let out = answer(&s, "0", &["--unrelated-through", "m3"]);
    assert_eq!(out.status.code(), Some(9), "{out:?}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_pick_stays_stored_when_the_later_words_cant_be_kept() {
    let s = session(&[typed("P3", 3, "m3", "thanks")]);
    s.write("fail", "context add|no_space|the store is full\n");
    let out = stored(&s, &answer(&s, "1", &["--unrelated-through", "m3"]));
    let kept = &out["typed_since_kept"];
    assert_eq!(kept["kept"], json!(false), "{out}");
    let why = kept["message"].as_str().unwrap();
    assert!(
        why.contains("is recorded") && why.contains("the store is full"),
        "{why}"
    );
}

#[test]
fn an_answer_that_cant_be_read_back_still_says_where_the_words_are() {
    let s = session(&[typed("P3", 3, "m3", "thanks")]);
    s.write("fail", "decisions show|broken|not now\n");
    let out = answer(&s, "1", &["--unrelated-through", "m3"]);
    assert_eq!(out.status.code(), Some(7), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["typed_since_kept"]["kept"], json!(true), "{e}");
}

#[test]
fn the_flag_goes_with_no_typed_or_relayed_answer() {
    for other in [&["--typed", "--words"][..], &["--relayed", "--in", "m"]] {
        let s = Standin::new();
        let mut args = vec!["answer", QUESTION, "--unrelated-through", "m3"];
        args.extend_from_slice(other);
        s.cmd(&args).assert().code(2);
        assert!(s.log().is_empty(), "{:?}", s.log());
    }
}

/// A session continued as a copy: the harness gives the earlier entries the
/// `promptId` of the prompt that opened the copy, so the pick's result and the
/// message typed after it share one. The shape is the captured record's,
/// hooks/testdata/question-guard/resume-copy.record.jsonl.
#[test]
fn what_was_typed_in_a_copied_session_is_shown() {
    let s = session(&[]);
    let mut rows = vec![
        typed("P2", 2, "m2", "what is pending?"),
        ask(CALL, QUESTION),
        picked("P3", CALL),
        typed("P3", 3, "m3", "wait, use the other one"),
    ];
    rows[0]["promptId"] = json!("P3");
    let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
    let dir = s.root.join("account/.claude/projects/late-pick");
    std::fs::write(dir.join(format!("{HID}.jsonl")), text).unwrap();
    let e = refused(&s, &answer(&s, "1", &[]));
    assert_eq!(listed(&e), ["m3"]);
    stored(&s, &answer(&s, "1", &["--unrelated-through", "m3"]));
}

/// The owner picked Postgres in turn P2; `after` follows, and koto holds
/// `close` under `key`.
fn closed(after: &[Value], key: &str, close: &Value) -> Standin {
    let s = session(&[]);
    let mut pick = picked("P2", CALL);
    pick["toolUseResult"] = json!({
        "questions": [{"question": "Which one?", "options": [{"label": "Postgres"}]}],
        "answers": {"Which one?": "Postgres"},
    });
    let mut rows = vec![typed("P2", 2, "m2", "go"), ask(CALL, QUESTION), pick];
    rows.extend_from_slice(after);
    let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
    let dir = s.root.join("account/.claude/projects/late-pick");
    std::fs::write(dir.join(format!("{HID}.jsonl")), text).unwrap();
    let path = s.data.join("history/sid-solo_000000000001");
    let mut h: Value = serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap();
    h["open"] = json!(false);
    h[key] = close.clone();
    s.write("history/sid-solo_000000000001", h.to_string());
    s
}

/// An answer as koto 0.61.1's `decisions history` prints it, recorded `ms`
/// after the pick (before it when negative).
fn owners(text: &str, ms: i64) -> Value {
    json!({
        "session": "elsewhere", "id": "000000000007", "outcome": "answered", "text": text,
        "decider": {"kind": "person", "handle": "owner"}, "run_mode": "attended",
        "time": stamp(now_ms() - AGO_MS + ms), "settled_by": "person", "reading": "verified",
    })
}

/// A close on the owner's quoted words, as `closed_by` holds it.
fn quoted(kind: &str, ms: i64) -> Value {
    json!({
        "kind": kind, "session": "elsewhere", "id": "000000000007",
        "written_by": "session", "time": stamp(now_ms() - AGO_MS + ms),
        "words": "use SQLite",
    })
}

const MINUTE: i64 = 60_000;

/// The command left the close alone, and printed it.
#[track_caller]
fn left_alone(s: &Standin, out: &Output) -> Value {
    assert_eq!(out.status.code(), Some(1), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["field"], json!("answered"), "{e}");
    assert_eq!(
        e["closed_by"]["entry"],
        json!("elsewhere:000000000007"),
        "{e}"
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    e
}

#[test]
fn a_late_pick_never_replaces_an_answer() {
    // Whichever is newer, and with the flag or without it.
    for ms in [MINUTE, -MINUTE] {
        let s = closed(
            &[typed("P3", 3, "m3", "thanks")],
            "answer",
            &owners("SQLite", ms),
        );
        for more in [&[][..], &["--unrelated-through", "m3"]] {
            let e = left_alone(&s, &answer(&s, "1", more));
            assert_eq!(e["closed_by"]["text"], json!("SQLite"), "{e}");
        }
    }
}

#[test]
fn a_late_pick_never_replaces_a_close() {
    for kind in ["settled-on-intent", "moot"] {
        for ms in [MINUTE, -MINUTE] {
            let s = closed(&[notice("P3", 3)], "closed_by", &quoted(kind, ms));
            let e = left_alone(&s, &answer(&s, "1", &[]));
            assert_eq!(e["closed_by"]["kind"], json!(kind), "{e}");
            assert_eq!(e["closed_by"]["text"], json!("use SQLite"), "{e}");
        }
    }
}

#[test]
fn a_late_pick_that_is_the_answer_already_exits_clean() {
    let s = closed(
        &[typed("P3", 3, "m3", "thanks")],
        "answer",
        &owners("Postgres", MINUTE),
    );
    let out = answer(&s, "1", &[]);
    assert_eq!(out.status.code(), Some(0), "{out:?}");
    let out = json(&out.stdout);
    assert_eq!(out["already_recorded"], json!(true), "{out}");
    assert_eq!(out["session"], json!("elsewhere"), "{out}");
    assert_eq!(out["id"], json!("000000000007"), "{out}");
    assert_eq!(out["reading"], json!("verified"), "{out}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_pick_from_the_latest_turn_replaces_only_an_older_answer() {
    for (key, make) in [
        (
            "answer",
            &(|ms| owners("SQLite", ms)) as &dyn Fn(i64) -> Value,
        ),
        ("closed_by", &|ms| quoted("settled-on-intent", ms)),
    ] {
        let s = closed(&[], key, &make(-MINUTE));
        stored(&s, &answer(&s, "1", &[]));
        let s = closed(&[], key, &make(MINUTE));
        left_alone(&s, &answer(&s, "1", &[]));
        // No time to compare.
        let mut undated = make(-MINUTE);
        undated["time"] = Value::Null;
        let s = closed(&[], key, &undated);
        left_alone(&s, &answer(&s, "1", &[]));
    }
    // The same words answered later elsewhere: koto decides, as before.
    let s = closed(&[], "answer", &owners("Postgres", MINUTE));
    stored(&s, &answer(&s, "1", &[]));
    // A session's "no longer needed" never keeps the owner's pick out.
    let s = closed(&[], "closed_by", &quoted("moot", MINUTE));
    stored(&s, &answer(&s, "1", &[]));
}

#[test]
fn an_answer_with_a_secrets_shape_is_not_printed() {
    let key = format!("AKIA{}", "ABCDEFGHIJKLMNOP");
    let s = closed(
        &[notice("P3", 3)],
        "answer",
        &owners(&format!("use {key}"), MINUTE),
    );
    let out = answer(&s, "1", &[]);
    let e = left_alone(&s, &out);
    assert_eq!(e["closed_by"]["text"], Value::Null, "{e}");
    let said = [out.stdout, out.stderr].concat();
    assert!(!String::from_utf8_lossy(&said).contains(&key));
}
