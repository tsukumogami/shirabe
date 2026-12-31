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
use question_support::{good, header, json, stored_of, undecided_attempt, Broken, Standin};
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

/// The result of prompt `call`, with the person's pick when it is the one
/// `answer` is run for.
fn picked(turn: &str, call: &str) -> Value {
    let answers = match call {
        CALL => json!({"Which one?": "Postgres"}),
        _ => json!({}),
    };
    result(
        turn,
        &format!("picked-{call}"),
        json!([{"type": "tool_result", "tool_use_id": call, "content": "answered"}]),
        json!({"toolUseResult": {"questions": [], "answers": answers}}),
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
    // A pick from an earlier turn needs koto to say it left nothing unread.
    // koto 0.61.1 prints no such field: this stands for a later one, in the
    // form tsukumogami/koto#1245 gives it.
    holds(&s, |h| h["unread"] = json!([]));
    record(&s, after);
    s
}

/// Change what koto prints for the question.
fn holds(s: &Standin, change: impl FnOnce(&mut Value)) {
    const PRINTED: &str = "history/sid-solo_000000000001";
    let bytes = std::fs::read(s.data.join(PRINTED)).unwrap();
    let mut h: Value = serde_json::from_slice(&bytes).unwrap();
    change(&mut h);
    s.write(PRINTED, h.to_string());
}

fn record(s: &Standin, after: &[Value]) {
    let mut rows = vec![
        typed("P1", 1, "m1", "start"),
        typed("P2", 2, "m2", "what is pending?"),
        ask(CALL, QUESTION),
        picked("P2", CALL),
    ];
    rows.extend_from_slice(after);
    write_rows(s, &rows);
}

fn write_rows(s: &Standin, rows: &[Value]) {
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
        let retry = format!("shirabe question answer {QUESTION} --in manager --call {CALL} --position 1 --unrelated-through m4 --call-timeout 10");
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
    let held = |e: &Value, limits: &str| {
        let line = e["retry_command"].as_str().unwrap();
        assert!(
            line.ends_with(&format!("--unrelated-through m3 {limits}")),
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
    let as_it_was = "--call-timeout 10 --read-timeout 440";
    held(&refused(&s, &long(&[])), as_it_was);
    held(&refused(&s, &long(&["--read-timeout", "540"])), as_it_was);
    // A read that stops before the write prints the other retry.
    s.write("sleep", "decisions history\n");
    let out = long(&["--unrelated-through", "m3"]);
    assert_eq!(out.status.code(), Some(10), "{out:?}");
    held(
        &json(&out.stdout)["error"],
        "--call-timeout 30 --read-timeout 140",
    );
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
        let through = format!("--unrelated-through {last} --call-timeout 10");
        let line = e["retry_command"].as_str().unwrap();
        assert!(line.ends_with(&through), "{e}");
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
        assert_eq!(e["cause_kind"], json!("unclear"), "{e}");
    }
}

#[test]
fn a_repeat_of_the_question_in_the_picks_own_turn_replaces_the_pick() {
    let s = session(&[ask("toolu_again", QUESTION), picked("P2", "toolu_again")]);
    let e = refused(&s, &answer(&s, "1", &[]));
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("a later prompt put"), "{msg}");
    assert_eq!(e["cause_kind"], json!("refused"), "{e}");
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
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["code"], json!("no_person_turn"), "{e}");
    assert_eq!(e["cause_kind"], json!("refused"), "{e}");
}

#[test]
fn an_unattended_pick_whose_record_cant_be_read_says_so() {
    let s = session(&[]);
    let record = s
        .root
        .join(format!("account/.claude/projects/late-pick/{HID}.jsonl"));
    std::fs::remove_file(record).unwrap();
    let out = answer(&s, "0", &[]);
    assert_eq!(out.status.code(), Some(9), "{out:?}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["code"], json!("no_person_turn"), "{e}");
    assert_eq!(e["cause_kind"], json!("unread"), "{e}");
}

#[test]
fn a_pick_not_recorded_yet_says_what_was_picked_and_when() {
    let s = session(&[]);
    let mut rows = pick_rows("Postgres", &[notice("P3", 3)]);
    rows[2]["timestamp"] = json!("2026-01-02T03:04:05.678Z");
    write_rows(&s, &rows);
    s.write("sleep", "decisions history\n");
    let mut stopped = command(&s, "1", &[]);
    stopped.env("SHIRABE_KOTO_CALL_TIMEOUT", "2");
    let out = stopped.output().unwrap();
    assert_eq!(out.status.code(), Some(10), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["chosen"], json!("Postgres"), "{e}");
    assert_eq!(e["picked_at"], json!("2026-01-02T03:04:05Z"), "{e}");

    // Neither is made up when the record doesn't hold it.
    rows[2].as_object_mut().unwrap().remove("timestamp");
    rows[2]["toolUseResult"] = json!({"questions": [], "answers": {}});
    write_rows(&s, &rows);
    let out = stopped.output().unwrap();
    assert_eq!(out.status.code(), Some(10), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    for field in ["chosen", "picked_at"] {
        assert!(e.get(field).is_none(), "{field}: {e}");
    }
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

/// koto's advice after a stopped write is to run the command again unless the
/// record is there. Here the pick is recorded, so the output never says it.
#[test]
fn later_words_whose_keeping_stopped_never_say_to_run_the_command_again() {
    let s = session(&[typed("P3", 3, "m3", "thanks")]);
    s.write("sleep", "context add\n");
    let mut c = command(&s, "1", &["--unrelated-through", "m3"]);
    c.env("SHIRABE_KOTO_CALL_TIMEOUT", "2");
    let out = stored(&s, &c.output().unwrap());
    let kept = &out["typed_since_kept"];
    assert_eq!(kept["kept"], json!(false), "{out}");
    let why = kept["message"].as_str().unwrap();
    assert!(
        why.contains("is recorded") && why.contains("within 2 seconds"),
        "{why}"
    );
    assert!(!why.contains("again"), "{why}");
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
    let mut rows = [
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

/// The record of a session where the owner typed, was asked ten minutes
/// later and picked `reply` ten after that; `after` follows.
fn pick_rows(reply: &str, after: &[Value]) -> Vec<Value> {
    let ago = |ms: i64| json!(stamp(now_ms() - AGO_MS - ms));
    let mut said = typed("P2", 2, "m2", "go");
    said["timestamp"] = ago(20 * MINUTE);
    let mut asked = ask(CALL, QUESTION);
    asked["timestamp"] = ago(10 * MINUTE);
    let mut pick = picked("P2", CALL);
    pick["toolUseResult"] = json!({
        "questions": [{"question": "Which one?", "options": [{"label": "Postgres"}]}],
        "answers": {"Which one?": reply},
    });
    let mut rows = vec![said, asked, pick];
    rows.extend_from_slice(after);
    rows
}

/// The owner picked Postgres in turn P2; `after` follows, and koto holds
/// `close` under `key`.
fn closed(after: &[Value], key: &str, close: &Value) -> Standin {
    let s = session(&[]);
    write_rows(&s, &pick_rows("Postgres", after));
    holds(&s, |h| {
        h["open"] = json!(false);
        h[key] = close.clone();
    });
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
    left_alone_as("answered", s, out)
}

/// [`left_alone`], refused with `field`.
#[track_caller]
fn left_alone_as(field: &str, s: &Standin, out: &Output) -> Value {
    assert_eq!(out.status.code(), Some(1), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["field"], json!(field), "{e}");
    assert_eq!(e["cause_kind"], json!("refused"), "{e}");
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

/// A refusal over a close names what the owner chose, so it names nothing for
/// a prompt they didn't answer, and says that nobody answered it.
#[test]
fn a_pick_a_program_accepted_is_never_named_as_the_owners_choice() {
    for (source, field, chosen) in [
        ("user_temporary", "answered", json!("Postgres")),
        ("hook", "card", Value::Null),
        ("some_later_source", "card", Value::Null),
    ] {
        let s = closed(&[], "answer", &owners("SQLite", MINUTE));
        let mut rows = pick_rows("Postgres", &[]);
        rows[2]["permissionDecision"] = json!({"decision": "accept", "source": source});
        write_rows(&s, &rows);
        let e = left_alone_as(field, &s, &answer(&s, "1", &[]));
        assert_eq!(e["chosen"], chosen, "{source}: {e}");
        assert_eq!(e["picked_at"].is_null(), chosen.is_null(), "{source}: {e}");
    }
}

#[test]
fn an_answer_given_through_an_app_is_named_by_its_text() {
    // As the koto release with koto#1286 prints it: no `meaning`, and the
    // label as `text`. `koto decisions raised` shows neither, so it is never
    // asked.
    let mut close = owners("SQLite", MINUTE);
    close["reading"] = json!("program");
    close["settled_by"] = json!("person-program");
    close["program"] = json!("desk-app");
    close["option"] = json!("SQLite");
    let s = closed(&[typed("P3", 3, "m3", "thanks")], "answer", &close);
    let e = left_alone(&s, &answer(&s, "1", &[]));
    assert_eq!(e["closed_by"]["text"], json!("SQLite"), "{e}");
    assert!(
        !s.log().iter().any(|l| l.starts_with("decisions raised")),
        "{:?}",
        s.log()
    );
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

/// The sentence for the owner in `v`, the output or the error, which holds no
/// name, identity or command from the question.
#[track_caller]
fn said(v: &Value) -> &str {
    let say = v["earlier_close"]["say"]
        .as_str()
        .unwrap_or_else(|| panic!("no sentence: {v}"));
    for word in ["sid-", "0000", "elsewhere", "solo", "manager", "koto", "`"] {
        assert!(!say.contains(word), "{word} in: {say}");
    }
    say
}

/// Make the question a step: koto holds options of its own for it.
fn step(s: &Standin) {
    holds(s, |h| {
        h["question"]["options"] = json!([{"label": "Postgres"}, {"label": "SQLite"}])
    });
}

#[test]
fn a_pick_that_replaces_the_owners_answer_elsewhere_says_what_it_was() {
    let s = closed(&[], "answer", &owners("SQLite", -MINUTE));
    let out = stored(&s, &answer(&s, "1", &[]));
    assert_eq!(
        said(&out),
        "You had already answered this with SQLite; your new answer replaces it."
    );
    let close = &out["earlier_close"];
    assert_eq!(close["kind"], json!("answer"), "{out}");
    assert_eq!(close["text"], json!("SQLite"), "{out}");
    assert_eq!(close["by"], json!("person"), "{out}");
    assert!(close["time"].is_string(), "{out}");
    // The answer itself is printed as before.
    assert_eq!(out["reading"], json!("verified"), "{out}");
    assert_eq!(out["text"], json!("Postgres"), "{out}");

    // The same answer once more.
    let s = closed(&[], "answer", &owners("Postgres", -MINUTE));
    let out = stored(&s, &answer(&s, "1", &[]));
    assert_eq!(
        said(&out),
        "You had already given this answer, and it's recorded again."
    );
}

#[test]
fn a_pick_on_an_open_question_names_no_earlier_close() {
    let s = session(&[]);
    let out = stored(&s, &answer(&s, "1", &[]));
    assert!(out.get("earlier_close").is_none(), "{out}");
}

/// A step takes the pick too once a session says it's no longer needed.
#[test]
fn a_pick_on_something_no_longer_needed_says_nobody_waits() {
    for is_step in [false, true] {
        for (by, superseded, why) in [
            ("solo", false, "the session that asked withdrew it."),
            ("elsewhere", false, "it was closed as no longer needed."),
            ("elsewhere", true, "a newer question replaced it."),
        ] {
            let mut close = quoted("moot", MINUTE);
            close["session"] = json!(by);
            close["reason"] = json!("the store was dropped");
            if superseded {
                close["superseded_by"] = json!("sid-solo/000000000005");
            }
            let s = closed(&[], "closed_by", &close);
            if is_step {
                step(&s);
            }
            let out = stored(&s, &answer(&s, "1", &[]));
            assert_eq!(
                said(&out),
                format!(
                    "Nobody is waiting for this any more: {why} Your answer may change nothing."
                )
            );
            assert_eq!(out["earlier_close"]["kind"], json!("moot"), "{out}");
        }
    }
}

/// koto keeps the asking session's own withdrawal as an answer entry, and
/// takes no answer after it.
#[test]
fn a_pick_on_a_question_its_asker_withdrew_says_it_was_not_recorded() {
    let mut close = owners("no longer needed", -MINUTE);
    close["session"] = json!("solo");
    close["outcome"] = json!("withdrawn");
    close["decider"] = json!({"kind": "session"});
    let say = "Nobody is waiting for this any more: the session that asked withdrew it. Your answer wasn't recorded.";

    let s = closed(&[], "answer", &close);
    s.write(
        "fail",
        "decisions answer|invalid_decision|decision 1 is already closed (withdrawn)|id\n",
    );
    let out = answer(&s, "1", &[]);
    assert_eq!(out.status.code(), Some(4), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(said(&e), say, "{e}");
    assert_eq!(e["earlier_close"]["kind"], json!("withdrawn"), "{e}");

    // A step is refused before koto is asked.
    let s = closed(&[], "answer", &close);
    step(&s);
    let out = answer(&s, "1", &[]);
    assert_eq!(out.status.code(), Some(1), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(said(&e), say, "{e}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_pick_that_replaces_a_decision_in_the_owners_name_says_what_it_was() {
    let quoted = quoted("settled-on-intent", -MINUTE);
    let mut kept = quoted.clone();
    kept["words"] =
        json!("SQLite (the owner's answer in the question prompt on 2026-01-02T03:04:05Z, kept after koto refused it)");
    for (close, was) in [(quoted, "use SQLite"), (kept, "SQLite")] {
        let s = closed(&[], "closed_by", &close);
        let out = stored(&s, &answer(&s, "1", &[]));
        assert_eq!(
            said(&out),
            format!("This had been decided in your name as {was}, from something you said earlier. Your answer now replaces that.")
        );
        assert_eq!(
            out["earlier_close"]["kind"],
            json!("settled-on-intent"),
            "{out}"
        );
        assert_eq!(out["earlier_close"]["by"], json!("session"), "{out}");
    }
}

#[test]
fn a_pick_that_replaces_a_sessions_own_settle_says_what_it_was() {
    let mut close = owners("SQLite.", MINUTE);
    close["outcome"] = json!("settled");
    close["decider"] = json!({"kind": "session"});
    let s = closed(&[], "answer", &close);
    let out = stored(&s, &answer(&s, "1", &[]));
    assert_eq!(
        said(&out),
        "A session had already settled this as SQLite. Your answer now replaces that."
    );
    assert_eq!(out["earlier_close"]["kind"], json!("settled"), "{out}");
}

#[test]
fn a_step_answered_elsewhere_refuses_another_pick() {
    for ms in [MINUTE, -MINUTE] {
        let s = closed(&[], "answer", &owners("SQLite", ms));
        step(&s);
        let e = left_alone(&s, &answer(&s, "1", &[]));
        assert_eq!(
            said(&e),
            "You had already answered this with SQLite. That can't be changed here, so your new answer wasn't recorded."
        );
    }
    // The same pick again isn't refused.
    let s = closed(&[], "answer", &owners("Postgres", -MINUTE));
    step(&s);
    let out = answer(&s, "1", &[]);
    assert_eq!(out.status.code(), Some(0), "{out:?}");
    let out = json(&out.stdout);
    assert_eq!(out["already_recorded"], json!(true), "{out}");
    assert_eq!(said(&out), "That's already recorded.");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_pick_that_may_be_the_older_one_says_so() {
    let s = closed(&[], "answer", &owners("SQLite", MINUTE));
    let e = left_alone(&s, &answer(&s, "1", &[]));
    assert_eq!(
        said(&e),
        "You had already answered this with SQLite. It isn't clear that your new answer is the later one, so it wasn't recorded."
    );
}

/// koto holds the answer though it couldn't be read back, and an answer koto
/// refused for another reason replaced nothing.
#[test]
fn a_failed_command_says_only_what_is_known_of_the_earlier_close() {
    for (fail, code, end) in [
        (
            "decisions show|broken|not now\n",
            7,
            "; your new answer replaces it.",
        ),
        ("decisions answer|no_space|the store is full\n", 4, "."),
    ] {
        let s = closed(&[], "answer", &owners("SQLite", -MINUTE));
        s.write("fail", fail);
        let out = answer(&s, "1", &[]);
        assert_eq!(out.status.code(), Some(code), "{out:?}");
        let e = json(&out.stdout)["error"].clone();
        assert_eq!(
            said(&e),
            format!("You had already answered this with SQLite{end}")
        );
    }
}

/// The question was open when it was read, and closed before koto took the
/// answer.
#[test]
fn a_close_that_came_in_between_is_said_too() {
    const CLOSED: &str =
        "decisions answer|invalid_decision|decision 1 is already closed (answered)|id\n";
    let printed = "history/sid-solo_000000000001";
    let s = session(&[]);
    let mut h: Value =
        serde_json::from_slice(&std::fs::read(s.data.join(printed)).unwrap()).unwrap();
    h["open"] = json!(false);
    h["answer"] = owners("SQLite", MINUTE);
    s.write("history-after/sid-solo_000000000001", h.to_string());
    s.write("fail", CLOSED);
    let out = answer(&s, "1", &[]);
    assert_eq!(out.status.code(), Some(4), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(
        said(&e),
        "You had already answered this with SQLite. That can't be changed here, so your new answer wasn't recorded."
    );

    // When that can't be read, koto's own refusal is still the error.
    let s = session(&[]);
    s.write("history-after/sid-solo_000000000001", "not json");
    s.write("fail", CLOSED);
    let e = json(&answer(&s, "1", &[]).stdout)["error"].clone();
    assert_eq!(e["field"], json!("id"), "{e}");
    assert!(e.get("earlier_close").is_none(), "{e}");
}

/// An answer too long for a sentence, or on more than one line, is left out
/// of it and stays in `text`.
#[test]
fn a_long_answer_is_left_out_of_the_sentence() {
    for text in ["word ".repeat(60), "SQLite\nnow".to_string()] {
        let s = closed(&[], "answer", &owners(&text, -MINUTE));
        let out = stored(&s, &answer(&s, "1", &[]));
        assert_eq!(
            said(&out),
            "You had already answered this; your new answer replaces it."
        );
        assert!(out["earlier_close"]["text"].is_string(), "{out}");
    }
}

#[test]
fn a_replaced_answer_with_a_secrets_shape_is_not_printed() {
    let key = format!("AKIA{}", "ABCDEFGHIJKLMNOP");
    let s = closed(&[], "answer", &owners(&format!("use {key}"), -MINUTE));
    let ran = answer(&s, "1", &[]);
    let out = stored(&s, &ran);
    assert_eq!(out["earlier_close"]["text"], Value::Null, "{out}");
    assert_eq!(
        said(&out),
        "You had already answered this; your new answer replaces it."
    );
    let all = [ran.stdout, ran.stderr].concat();
    assert!(!String::from_utf8_lossy(&all).contains(&key));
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

/// The owner picked `reply` twenty minutes after they typed and ten after
/// they were asked; `after` follows.
fn replied(reply: &str, after: &[Value]) -> Standin {
    let s = session(&[]);
    write_rows(&s, &pick_rows(reply, after));
    s
}

/// An owner's answer koto doesn't count, `ms` after the pick (before it when
/// negative), as koto 0.61.1's `decisions history` lists it in `entries` on a
/// machine that doesn't hold the answering machine's key. The field names and
/// the reason are from that version's source.
fn uncounted(ms: i64) -> Value {
    json!({
        "entry": "answer", "session": "elsewhere", "session_id": "sid-elsewhere",
        "id": "000000000007", "time": stamp(now_ms() - AGO_MS + ms), "kind": "answer",
        "outcome": "answered", "decider": {"kind": "person", "handle": "owner"},
        "written_by": "person", "counted": false, "reason": "waits_on_person",
        "text": "SQLite", "attestation": {"machine": "other-host", "sequence": 3},
    })
}

/// A file koto can't read, as the same version lists it: no time, no text.
fn unreadable() -> Value {
    json!({
        "entry": "unreadable", "session": "elsewhere", "id": "000000000008",
        "counted": false, "reason": "unreadable", "detail": "cut short",
    })
}

fn with_entries(s: &Standin, entries: &[Value]) {
    holds(s, |h| h["entries"] = json!(entries));
}

/// The command refused the pick over what koto holds, wrote nothing, and
/// didn't suggest trusting another machine's key: its error.
#[track_caller]
fn in_the_way(s: &Standin, out: &Output) -> Value {
    let said = String::from_utf8_lossy(&out.stdout).to_string();
    assert_eq!(out.status.code(), Some(1), "{said}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["code"], json!("refused"), "{e}");
    assert_eq!(e["field"], json!("records"), "{e}");
    assert_eq!(e["identity"], json!(QUESTION), "{e}");
    assert!(e.get("retry_command").is_none(), "{e}");
    let all = said + &String::from_utf8_lossy(&out.stderr);
    assert!(!all.to_lowercase().contains("trust"), "{all}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    assert!(!s.data.join("context/manager").exists());
    e
}

/// Refused with the flag and without it.
#[track_caller]
fn in_the_way_flag_or_not(s: &Standin) -> Value {
    in_the_way(s, &answer(s, "1", &["--unrelated-through", "m3"]));
    in_the_way(s, &answer(s, "1", &[]))
}

const AGREED: &str = "A pick from an earlier turn is stored only when koto reports no part of the question's records that it couldn't read. Older versions of koto don't report this, so there the pick is refused and you're asked again.";

#[test]
fn a_late_pick_needs_koto_to_say_nothing_was_left_unread() {
    // koto 0.61.1 prints no `unread` at all; the other forms aren't lists.
    for form in [
        None,
        Some(json!(null)),
        Some(json!("none")),
        Some(json!({})),
    ] {
        let s = replied("Postgres", &[typed("P3", 3, "m3", "thanks")]);
        holds(&s, |h| match &form {
            Some(f) => h["unread"] = f.clone(),
            None => {
                h.as_object_mut().unwrap().remove("unread");
            }
        });
        let e = in_the_way_flag_or_not(&s);
        assert_eq!(e["pick"], json!("Postgres"), "{e}");
        assert_eq!(e["unread"], json!([]), "{e}");
        assert_eq!(e["entries"], json!([]), "{e}");
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains(AGREED), "{msg}");
        assert!(msg.contains("doesn't report it"), "{msg}");
        assert_eq!(e["cause_kind"], json!("unclear"), "{e}");
        assert!(msg.contains("Put the question to the owner again"), "{msg}");
    }
    let s = replied("Postgres", &[notice("P3", 3)]);
    let out = stored(&s, &answer(&s, "1", &[]));
    assert!(out.get("not_read").is_none(), "{out}");
}

#[test]
fn a_late_pick_is_refused_when_koto_names_a_part_it_left_unread() {
    let part = json!({"machine": "machine not known", "part": "answer 7", "reason": "cut short"});
    let s = replied("Postgres", &[typed("P3", 3, "m3", "thanks")]);
    holds(&s, |h| h["unread"] = json!([part, "odd"]));
    let e = in_the_way_flag_or_not(&s);
    assert_eq!(e["unread"], json!([part, "\"odd\""]), "{e}");
    assert_eq!(e["entries"], json!([]), "{e}");
    assert_eq!(e["cause_kind"], json!("unread"), "{e}");
    assert_eq!(e["pick"], json!("Postgres"), "{e}");
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains(AGREED), "{msg}");
    assert!(!msg.contains("doesn't report it"), "{msg}");
    // A long list is cut, and says so.
    holds(&s, |h| h["unread"] = json!(vec![part.clone(); 8]));
    let e = in_the_way_flag_or_not(&s);
    assert_eq!(e["unread"].as_array().unwrap().len(), 6, "{e}");
    assert_eq!(e["more_unread"], json!(2), "{e}");
    // An entry that was read stays in the way whatever the rest holds.
    with_entries(&s, &[uncounted(MINUTE)]);
    let e = in_the_way_flag_or_not(&s);
    assert_eq!(e["cause_kind"], json!("refused"), "{e}");
}

#[test]
fn a_pick_from_the_latest_turn_doesnt_need_that_word() {
    let s = replied("Postgres", &[]);
    holds(&s, |h| {
        h.as_object_mut().unwrap().remove("unread");
    });
    let out = stored(&s, &answer(&s, "1", &[]));
    assert!(out.get("not_read").is_none(), "{out}");
    // A part koto names is passed on, since it could hold another answer.
    let part = json!({"machine": "machine not known", "part": "answer 7", "reason": "cut short"});
    let s = replied("Postgres", &[]);
    holds(&s, |h| h["unread"] = json!([part]));
    let out = stored(&s, &answer(&s, "1", &[]));
    assert_eq!(out["not_read"][0]["part"], part, "{out}");
    let msg = out["not_read"][0]["message"].as_str().unwrap();
    assert!(msg.contains("tell the owner"), "{msg}");
    let s = replied("Postgres", &[]);
    holds(&s, |h| h["unread"] = json!(vec![part.clone(); 8]));
    let out = stored(&s, &answer(&s, "1", &[]));
    assert_eq!(out["not_read"].as_array().unwrap().len(), 7, "{out}");
    assert_eq!(out["not_read"][6]["more"], json!(2), "{out}");
}

const ORIGINAL: &str = "sid-old/000000000003";

/// The question was handed on from [`ORIGINAL`], for which koto prints
/// `entries` and, when it says so, `unread`.
fn handed_on(s: &Standin, entries: &[Value], unread: Option<Value>) {
    holds(s, |h| h["question"]["adopted_from"] = json!(ORIGINAL));
    let mut h = json!({
        "v": 1, "identity": ORIGINAL, "raiser": {"name": "old", "id": "sid-old"},
        "question": {"id": "000000000003"}, "open": false, "answer": null, "entries": entries,
    });
    if let Some(u) = unread {
        h["unread"] = u;
    }
    s.write("history/sid-old_000000000003", h.to_string());
}

/// The close koto writes on a question it hands on as `item`.
fn moved_to(item: &str) -> Value {
    json!({
        "entry": "moot", "kind": "moot", "session": "solo", "session_id": "sid-solo",
        "id": "000000000002", "time": stamp(now_ms() - AGO_MS - 60 * MINUTE),
        "written_by": "session", "counted": true, "disposition": "inherited",
        "superseded_by": item,
    })
}

#[test]
fn a_question_handed_on_needs_koto_to_have_read_both() {
    let part = json!({"machine": "other-host", "part": "answer 7", "reason": "cut short"});
    let empty = || Some(json!([]));
    let late = || replied("Postgres", &[notice("P3", 3)]);
    let s = late();
    handed_on(&s, &[moved_to(QUESTION)], empty());
    stored(&s, &answer(&s, "1", &[]));
    // The original's list isn't known to be whole.
    for unread in [None, Some(json!([part]))] {
        let s = late();
        handed_on(&s, &[], unread);
        in_the_way_flag_or_not(&s);
    }
    // This one's isn't.
    for unread in [json!(null), json!([part])] {
        let s = late();
        handed_on(&s, &[], empty());
        holds(&s, |h| h["unread"] = unread);
        in_the_way_flag_or_not(&s);
    }
}

/// A read koto was stopped in says nothing about what koto holds, so it never
/// counts as an empty list. The retry gives that read longer and judges what
/// it finds.
#[test]
fn a_stopped_read_of_either_history_stores_nothing_until_a_retry_reads_it() {
    let late = || vec![notice("P3", 3)];
    let runs = [
        (QUESTION, late(), vec![]),
        (ORIGINAL, late(), vec![]),
        (ORIGINAL, vec![], vec![]),
        (ORIGINAL, late(), vec![uncounted(-60 * MINUTE)]),
    ];
    let runs = runs.map(|(stops, after, holds)| {
        std::thread::spawn(move || {
            let s = replied("Postgres", &after);
            handed_on(&s, &holds, Some(json!([])));
            let read = format!("decisions history {stops}");
            s.write("slow", format!("{read}|3\n"));
            let limited = |more: &[&str]| {
                let mut c = command(&s, "1", more);
                c.env("SHIRABE_KOTO_CALL_TIMEOUT", "2");
                c.output().unwrap()
            };
            let out = limited(&[]);
            assert_eq!(out.status.code(), Some(10), "{out:?}");
            assert!(s.writes().is_empty(), "{:?}", s.writes());
            let e = json(&out.stdout)["error"].clone();
            let cause = e["cause"]["message"].as_str().unwrap();
            assert!(
                cause.contains(stops)
                    && cause.contains("within 2 seconds")
                    && cause.contains("nothing was written"),
                "{cause}"
            );
            let line = e["retry_command"].as_str().unwrap();
            assert!(line.ends_with("--call-timeout 6"), "{line}");
            let msg = e["message"].as_str().unwrap();
            assert!(msg.contains("6 seconds instead of 2"), "{msg}");

            // koto is no quicker: the limit the retry carries is enough.
            let again = limited(&["--call-timeout", "6"]);
            if holds.is_empty() {
                stored(&s, &again);
            } else {
                in_the_way(&s, &again);
            }
        })
    });
    for run in runs {
        run.join().unwrap();
    }
}

#[test]
fn an_answer_koto_holds_for_the_original_question_is_in_the_way_too() {
    let empty = Some(json!([]));
    let s = replied("Postgres", &[notice("P3", 3)]);
    handed_on(&s, &[uncounted(-60 * MINUTE)], empty.clone());
    let e = in_the_way_flag_or_not(&s);
    assert_eq!(e["entries"][0]["entry"], json!("elsewhere:000000000007"));
    let s = replied("Postgres", &[]);
    handed_on(&s, &[uncounted(MINUTE)], empty.clone());
    in_the_way(&s, &answer(&s, "1", &[]));
    // The original moved on to a question other than this one.
    let s = replied("Postgres", &[notice("P3", 3)]);
    handed_on(&s, &[moved_to("sid-other/000000000001")], empty);
    in_the_way_flag_or_not(&s);
}

#[test]
fn an_original_question_this_machine_doesnt_hold_stops_a_late_pick() {
    let gone = |after: &[Value]| {
        let s = replied("Postgres", after);
        holds(&s, |h| h["question"]["adopted_from"] = json!(ORIGINAL));
        s
    };
    let s = gone(&[notice("P3", 3)]);
    let e = in_the_way_flag_or_not(&s);
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains(ORIGINAL), "{msg}");
    assert!(msg.contains("or more than one session claims it"), "{msg}");
    assert_eq!(e["cause_kind"], json!("unclear"), "{e}");
    let s = gone(&[]);
    let out = stored(&s, &answer(&s, "1", &[]));
    assert_eq!(out["not_read"][0]["question"], json!(ORIGINAL), "{out}");
}

#[test]
fn an_answer_koto_doesnt_count_stops_a_late_pick_whatever_its_time() {
    for ms in [-60 * MINUTE, MINUTE] {
        let s = replied("Postgres", &[typed("P3", 3, "m3", "thanks")]);
        with_entries(&s, &[uncounted(ms)]);
        let e = in_the_way_flag_or_not(&s);
        assert_eq!(e["pick"], json!("Postgres"), "{e}");
        assert_eq!(e["cause_kind"], json!("refused"), "{e}");
        let shown = &e["entries"][0];
        assert_eq!(shown["entry"], json!("elsewhere:000000000007"), "{e}");
        assert_eq!(shown["counted"], json!(false), "{e}");
        assert_eq!(shown["why"], json!("waits\\_on\\_person"), "{e}");
        assert_eq!(shown["machine_claimed"], json!("other-host"), "{e}");
        assert_eq!(shown["text"], json!("SQLite"), "{e}");
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("counts none of it"), "{msg}");
        assert!(msg.contains("not as the owner's confirmed answer"), "{msg}");
        assert!(msg.contains("Put the question to the owner again"), "{msg}");
    }
}

#[test]
fn a_pick_from_the_latest_turn_passes_only_what_is_older_than_its_prompt() {
    let s = replied("Postgres", &[]);
    with_entries(&s, &[uncounted(-15 * MINUTE)]);
    stored(&s, &answer(&s, "1", &[]));
    // After the prompt was put, before the pick and after it.
    for ms in [-5 * MINUTE, MINUTE] {
        let s = replied("Postgres", &[]);
        with_entries(&s, &[uncounted(-15 * MINUTE), uncounted(ms)]);
        let e = in_the_way(&s, &answer(&s, "1", &[]));
        assert_eq!(e["entries"].as_array().unwrap().len(), 1, "{e}");
    }
    // No time to compare: a new prompt wouldn't have one either.
    for time in [Value::Null, json!("yesterday")] {
        let s = replied("Postgres", &[]);
        let mut undated = uncounted(-15 * MINUTE);
        undated["time"] = time;
        with_entries(&s, &[undated]);
        let e = in_the_way(&s, &answer(&s, "1", &[]));
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("A new prompt wouldn't change that"), "{msg}");
    }
    // The record doesn't say when the prompt was put.
    let s = replied("Postgres", &[]);
    let mut rows = pick_rows("Postgres", &[]);
    rows[1].as_object_mut().unwrap().remove("timestamp");
    write_rows(&s, &rows);
    with_entries(&s, &[uncounted(-15 * MINUTE)]);
    in_the_way(&s, &answer(&s, "1", &[]));
}

#[test]
fn an_entry_of_a_kind_this_doesnt_know_is_something_there() {
    for (after, ms) in [(vec![notice("P3", 3)], -60 * MINUTE), (vec![], MINUTE)] {
        let s = replied("Postgres", &after);
        let mut odd = uncounted(ms);
        odd["entry"] = json!("verdict");
        with_entries(&s, &[odd]);
        let e = in_the_way(&s, &answer(&s, "1", &[]));
        assert_eq!(e["entries"][0]["kind"], json!("verdict"), "{e}");
    }
    // Not even an object.
    let s = replied("Postgres", &[]);
    with_entries(&s, &[json!("odd")]);
    in_the_way(&s, &answer(&s, "1", &[]));
}

#[test]
fn a_list_koto_doesnt_print_isnt_an_empty_one() {
    for after in [vec![], vec![notice("P3", 3)]] {
        for list in [None, Some(json!(null)), Some(json!({}))] {
            let s = replied("Postgres", &after);
            holds(&s, |h| match &list {
                Some(l) => h["entries"] = l.clone(),
                None => {
                    h.as_object_mut().unwrap().remove("entries");
                }
            });
            let e = in_the_way(&s, &answer(&s, "1", &[]));
            assert_eq!(e["cause_kind"], json!("unread"), "{e}");
        }
    }
}

#[test]
fn a_question_closed_by_nothing_koto_names_takes_no_pick() {
    for after in [vec![], vec![notice("P3", 3)]] {
        let s = replied("Postgres", &after);
        holds(&s, |h| h["open"] = json!(false));
        let e = in_the_way(&s, &answer(&s, "1", &[]));
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("names nothing that closed it"), "{msg}");
        assert_eq!(e["cause_kind"], json!("unclear"), "{e}");
        // The question asked again names the choice and its day.
        assert_eq!(e["chosen"], json!("Postgres"), "{e}");
        assert!(e["picked_at"].is_string(), "{e}");
    }
}

#[test]
fn a_file_koto_cant_read_stops_a_late_pick_and_is_named_beside_the_latest() {
    let s = replied("Postgres", &[typed("P3", 3, "m3", "thanks")]);
    with_entries(&s, &[unreadable()]);
    let e = in_the_way_flag_or_not(&s);
    assert_eq!(e["entries"][0]["entry"], json!("elsewhere:000000000008"));
    assert_eq!(e["cause_kind"], json!("unread"), "{e}");
    let s = replied("Postgres", &[]);
    with_entries(&s, &[unreadable()]);
    let named = |v: &Value| {
        let n = &v["not_read"][0];
        assert_eq!(n["file"], json!("000000000008"), "{v}");
        assert_eq!(n["session"], json!("elsewhere"), "{v}");
        assert_eq!(n["detail"], json!("cut short"), "{v}");
        let msg = n["message"].as_str().unwrap();
        assert!(msg.contains("could hold another answer"), "{msg}");
        assert!(msg.contains("tell the owner"), "{msg}");
    };
    named(&stored(&s, &answer(&s, "1", &[])));
    // An answer that can't be read back still says so.
    let s = replied("Postgres", &[]);
    with_entries(&s, &[unreadable()]);
    s.write("fail", "decisions show|broken|not now\n");
    let out = answer(&s, "1", &[]);
    assert_eq!(out.status.code(), Some(7), "{out:?}");
    named(&json(&out.stdout)["error"]);
}

#[test]
fn an_entry_that_cant_be_an_answer_stops_nothing() {
    let entry = |kind: &str| json!({"entry": kind, "session": "solo", "id": "000000000005"});
    let attempt = |result: Value| {
        let mut e = entry("attempt");
        e["result"] = result;
        e
    };
    let s = replied("Postgres", &[notice("P3", 3)]);
    let mut none: Vec<Value> = ["raise", "pass-up", "carried", "citing"]
        .iter()
        .map(|k| entry(k))
        .collect();
    none.extend(["undecided", "provisional"].map(|r| attempt(json!(r))));
    with_entries(&s, &none);
    stored(&s, &answer(&s, "1", &[]));
    for result in [json!("decided"), json!("later"), Value::Null] {
        let s = replied("Postgres", &[notice("P3", 3)]);
        with_entries(&s, &[attempt(result)]);
        in_the_way_flag_or_not(&s);
    }
    for kind in ["moot", "settled-on-intent"] {
        let s = replied("Postgres", &[notice("P3", 3)]);
        with_entries(&s, &[entry(kind)]);
        in_the_way_flag_or_not(&s);
    }
}

#[test]
fn what_koto_counts_is_judged_by_the_entry_in_effect() {
    let effect = owners("SQLite", -MINUTE);
    let mut listed = uncounted(-MINUTE);
    listed["counted"] = json!(true);
    let mut older = uncounted(-2 * MINUTE);
    older["counted"] = json!(true);
    older["id"] = json!("000000000006");
    let s = closed(&[], "answer", &effect);
    with_entries(&s, &[older, listed]);
    stored(&s, &answer(&s, "1", &[]));
    // One it doesn't count still stops the pick.
    let mut other = uncounted(MINUTE);
    other["id"] = json!("000000000006");
    let s = closed(&[], "answer", &effect);
    with_entries(&s, &[other]);
    in_the_way(&s, &answer(&s, "1", &[]));
}

/// An answer koto counts, recorded `ms` after the pick, that isn't the one in
/// effect.
fn beside_the_effect(ms: i64) -> Value {
    let mut e = uncounted(ms);
    e["counted"] = json!(true);
    e["id"] = json!("000000000006");
    e
}

/// The pick from the latest turn is refused over [`beside_the_effect`], and the
/// message ends in a step that works for a closed question.
#[track_caller]
fn stopped_beside_the_effect(s: &Standin) {
    let e = in_the_way(s, &answer(s, "1", &[]));
    assert_eq!(e["entries"].as_array().unwrap().len(), 1, "{e}");
    let shown = &e["entries"][0];
    assert_eq!(shown["entry"], json!("elsewhere:000000000006"), "{e}");
    assert_eq!(shown["counted"], json!(true), "{e}");
    let msg = e["message"].as_str().unwrap();
    assert!(
        msg.contains("in a new prompt with the header, text and options"),
        "{msg}"
    );
}

#[test]
fn a_counted_entrys_time_is_checked() {
    let effect = owners("SQLite", -5 * MINUTE);
    // After the prompt was put and before the pick.
    let s = closed(&[], "answer", &effect);
    with_entries(&s, &[beside_the_effect(-MINUTE)]);
    stored(&s, &answer(&s, "1", &[]));
    let s = closed(&[], "answer", &effect);
    with_entries(&s, &[beside_the_effect(MINUTE)]);
    stopped_beside_the_effect(&s);
    // No time to compare: a new prompt wouldn't have one either.
    for time in [Value::Null, json!("yesterday")] {
        let mut undated = beside_the_effect(-MINUTE);
        undated["time"] = time;
        let s = closed(&[], "answer", &effect);
        with_entries(&s, &[undated]);
        let e = in_the_way(&s, &answer(&s, "1", &[]));
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("A new prompt wouldn't change that"), "{msg}");
    }
}

#[test]
fn a_counted_entry_of_the_same_time_as_the_pick_is_in_the_way() {
    let rows = pick_rows("Postgres", &[]);
    let s = closed(&[], "answer", &owners("SQLite", -5 * MINUTE));
    write_rows(&s, &rows);
    let mut same = beside_the_effect(0);
    same["time"] = rows[2]["timestamp"].clone();
    with_entries(&s, &[same]);
    stopped_beside_the_effect(&s);
}

#[test]
fn a_counted_entrys_time_is_checked_on_the_original_question_too() {
    let on_the_original = |ms: i64| {
        let s = closed(&[], "answer", &owners("SQLite", -5 * MINUTE));
        let entries = [moved_to(QUESTION), beside_the_effect(ms)];
        handed_on(&s, &entries, Some(json!([])));
        s
    };
    let s = on_the_original(-MINUTE);
    stored(&s, &answer(&s, "1", &[]));
    stopped_beside_the_effect(&on_the_original(MINUTE));
}

#[test]
fn a_refusal_prints_six_entries_and_counts_the_rest() {
    let s = replied("Postgres", &[notice("P3", 3)]);
    with_entries(&s, &vec![uncounted(MINUTE); 9]);
    let e = in_the_way_flag_or_not(&s);
    assert_eq!(e["entries"].as_array().unwrap().len(), 6, "{e}");
    assert_eq!(e["more_entries"], json!(3), "{e}");
}

#[test]
fn neither_a_pick_nor_an_entry_with_a_secrets_shape_is_printed() {
    let key = format!("AKIA{}", "ABCDEFGHIJKLMNOP");
    let refused = |reply: &str| {
        let s = replied(reply, &[notice("P3", 3)]);
        let mut held = uncounted(MINUTE);
        held["text"] = json!(format!("take {key}"));
        with_entries(&s, &[held]);
        let out = answer(&s, "1", &[]);
        assert_eq!(out.status.code(), Some(1), "{reply}");
        assert!(s.writes().is_empty(), "{:?}", s.writes());
        let said = [out.stdout.clone(), out.stderr].concat();
        assert!(!String::from_utf8_lossy(&said).contains(&key));
        json(&out.stdout)["error"].clone()
    };
    // The reply's own shape is looked at before what koto holds.
    let e = refused(&format!("use {key}"));
    assert_eq!(e["field"], json!("reply"), "{e}");
    let e = refused("Postgres");
    assert_eq!(e["field"], json!("records"), "{e}");
    assert_eq!(e["entries"][0]["text"], Value::Null, "{e}");
    assert_eq!(e["entries"][0]["text_hidden"], json!(true), "{e}");
}

#[test]
fn a_refusal_over_a_close_ends_in_a_step_that_works() {
    let message = |s: &Standin| {
        let e = left_alone(s, &answer(s, "1", &[]));
        e["message"].as_str().unwrap().to_string()
    };
    let s = closed(&[notice("P3", 3)], "answer", &owners("SQLite", -MINUTE));
    let msg = message(&s);
    assert!(
        msg.contains("in a new prompt with the header, text and options"),
        "{msg}"
    );
    assert!(msg.contains("without --call and --position"), "{msg}");
    // koto takes no second pick on a question with options of its own, so a
    // new prompt for it would lead nowhere, in this turn or a later one.
    let options = |s: &Standin| {
        holds(s, |h| {
            h["question"]["options"] = json!([{"label": "SQLite", "meaning": "confirmed"}]);
        });
    };
    for after in [vec![notice("P3", 3)], vec![]] {
        let s = closed(&after, "answer", &owners("SQLite", -MINUTE));
        options(&s);
        let msg = message(&s);
        assert!(msg.contains("what is recorded stands"), "{msg}");
        let (_, step) = msg
            .split_once("If the owner wants something else now, ")
            .unwrap_or_else(|| panic!("{msg}"));
        assert!(
            step.starts_with(
                "raise a new question that says in plain words what was asked and what was answered"
            ),
            "{msg}"
        );
        assert!(!msg.contains("in a new prompt"), "{msg}");
        // `raise` takes a question worded as the step says, and the step's own
        // words, so it can't ask for a word that `raise` refuses.
        let mut new = good();
        new["context"] = json!(step);
        new["question"] = json!("SQLite was chosen for the build cache store. Which store now?");
        let s = Standin::new();
        undecided_attempt(&s, "solo");
        let path = s.file("content.json", serde_json::to_vec(&new).unwrap());
        s.cmd(&["raise", "--in", "solo", "--content", &path])
            .args(["--attempt", "000000000001"])
            .assert()
            .code(0);
    }
    // koto takes the owner's pick over a session's "no longer needed".
    let s = closed(&[], "closed_by", &quoted("moot", -MINUTE));
    options(&s);
    stored(&s, &answer(&s, "1", &[]));
    // The same pick is there already.
    let s = closed(&[], "answer", &owners("Postgres", -MINUTE));
    options(&s);
    let out = answer(&s, "1", &[]);
    assert_eq!(out.status.code(), Some(0), "{out:?}");
    assert_eq!(json(&out.stdout)["already_recorded"], json!(true));
}

/// With no `--call`, the prompt is found by the question's words, and by
/// koto's prompt header when its stored content is incomplete, whether koto
/// refuses to print that content or shirabe finds it.
#[test]
fn a_pick_is_found_by_its_header_when_the_stored_content_is_incomplete() {
    for how in [Broken::FoundHere, Broken::Refused] {
        let s = session(&[]);
        s.break_content(QUESTION, how);
        let out = s
            .cmd(&["answer", QUESTION, "--in", "manager"])
            .env("SHIRABE_PRE_ACTION_HOOK", "off")
            .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
            .env("CLAUDE_CODE_SESSION_ID", HID)
            .output()
            .unwrap();
        stored(&s, &out);
    }
}

#[test]
fn a_pick_is_found_by_its_words_when_the_second_read_finds_the_content() {
    let s = session(&[]);
    let out = s.cmd(&["render", QUESTION]).output().unwrap();
    let mut put = ask(CALL, QUESTION);
    put["message"]["content"][0]["input"] = json(&out.stdout)["prompts"][0].clone();
    let text = &put["message"]["content"][0]["input"]["questions"][0]["question"];
    let mut pick = picked("P2", CALL);
    pick["toolUseResult"]["answers"] = json!({ text.as_str().unwrap(): "Postgres" });
    write_rows(&s, &[typed("P2", 2, "m2", "what is pending?"), put, pick]);
    let rendered = (s.content_reads(QUESTION), header_reads(&s));
    s.content_not_found(QUESTION, Some(1));
    stored(&s, &answer_with_no_call(&s));
    assert_eq!(header_reads(&s), rendered.1, "{:?}", s.log());
    assert_eq!(s.content_reads(QUESTION), rendered.0 + 2, "{:?}", s.log());
}

/// The reads of an `answer --call-timeout` share eleven times the limit of
/// one call, so none may be added without raising RETRY_READ_BUDGET.
#[test]
fn an_answer_makes_at_most_eleven_koto_calls_before_its_write() {
    let s = session(&[]);
    handed_on(&s, &[moved_to(QUESTION)], Some(json!([])));
    s.content_not_found(QUESTION, None);
    s.write(
        "session-list.json",
        json!([{"id": format!("anchor-{HID}"), "kind": "anchor", "session_id": "sid-a"}])
            .to_string(),
    );
    let out = s
        .cmd(&["answer", QUESTION])
        .env("SHIRABE_PRE_ACTION_HOOK", "off")
        .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .output()
        .unwrap();
    let log = s.log();
    let calls = log
        .iter()
        .take_while(|l| !l.starts_with("decisions answer"));
    assert_eq!(calls.count(), 11, "{out:?} {log:#?}");
}

#[test]
fn a_pick_is_found_by_its_header_when_the_content_is_not_found_twice() {
    let s = session(&[]);
    s.content_not_found(QUESTION, None);
    stored(&s, &answer_with_no_call(&s));
    assert_eq!(s.content_reads(QUESTION), 2, "{:?}", s.log());
}

#[test]
fn a_pick_is_not_recorded_when_the_read_after_not_found_fails() {
    let s = session(&[]);
    s.content_not_found(QUESTION, Some(1));
    s.write(
        "fail",
        "decisions content read|store_locked|the store is locked\n",
    );
    let out = answer_with_no_call(&s);
    assert_ne!(out.status.code(), Some(0), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["code"], json!("store_locked"), "{e}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

/// What koto prints for a content when it has nothing to say: no bytes, or
/// white space alone.
const NO_ANSWER: [&str; 3] = ["", "\n", " \t\r\n"];

/// `answer` with no `--call`, so the pick's prompt has to be found.
fn answer_with_no_call(s: &Standin) -> Output {
    s.cmd(&["answer", QUESTION, "--in", "manager"])
        .env("SHIRABE_PRE_ACTION_HOOK", "off")
        .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .output()
        .unwrap()
}

/// A session whose question koto answers a content read for with `printed`.
fn content_printed(printed: &str) -> Standin {
    let s = session(&[]);
    s.write("content/sid-solo_000000000001", printed);
    s
}

/// The calls that read the question's prompt header.
fn header_reads(s: &Standin) -> usize {
    s.log()
        .iter()
        .filter(|l| l.starts_with("decisions show") && l.ends_with("solo 000000000001"))
        .count()
}

#[test]
fn a_pick_is_found_by_its_header_when_the_answer_for_the_content_is_empty() {
    let s = content_printed("");
    stored(&s, &answer_with_no_call(&s));
}

#[test]
fn a_pick_is_found_by_its_header_when_the_answer_for_the_content_is_white_space() {
    for printed in &NO_ANSWER[1..] {
        let s = content_printed(printed);
        stored(&s, &answer_with_no_call(&s));
    }
}

#[test]
fn a_pick_is_not_recorded_when_the_header_read_fails_too() {
    for printed in NO_ANSWER {
        let s = content_printed(printed);
        s.write("fail", "decisions show|store_locked|the store is locked\n");
        let out = answer_with_no_call(&s);
        assert_ne!(out.status.code(), Some(0), "{printed:?}: {out:?}");
        let e = json(&out.stdout)["error"].clone();
        assert_eq!(e["code"], json!("store_locked"), "{printed:?}: {e}");
        assert_eq!(header_reads(&s), 1, "{printed:?}: {:?}", s.log());
        assert!(s.writes().is_empty(), "{printed:?}: {:?}", s.writes());
    }
}

/// Only an empty answer goes on to the header: a content read koto refuses
/// for another reason stops the command.
#[test]
fn a_content_read_that_fails_another_way_stops_a_pick_with_no_call_named() {
    let s = session(&[]);
    s.write(
        "fail",
        "decisions content read|store_locked|the store is locked\n",
    );
    let out = answer_with_no_call(&s);
    assert_ne!(out.status.code(), Some(0), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["code"], json!("store_locked"), "{e}");
    assert_eq!(header_reads(&s), 0, "{:?}", s.log());
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

/// A pick refused because the trust list wasn't read keeps the command that
/// records it, with its prompt found by the header.
#[test]
fn a_refused_pick_keeps_its_retry_when_the_answer_for_the_content_is_empty() {
    for printed in NO_ANSWER {
        let s = content_printed(printed);
        s.write("fail", "owner trust|store_locked|the store is locked\n");
        let out = answer_with_no_call(&s);
        assert_eq!(out.status.code(), Some(1), "{printed:?}: {out:?}");
        let e = json(&out.stdout)["error"].clone();
        assert_eq!(e["field"], json!("key"), "{printed:?}: {e}");
        assert_eq!(e["owed"], json!(true), "{printed:?}: {e}");
        let line = e["retry_command"].as_str().unwrap();
        assert!(line.contains(CALL), "{printed:?}: {line}");
        assert!(s.writes().is_empty(), "{printed:?}: {:?}", s.writes());

        // Once the trust list is read, that command records the pick.
        s.write("fail", "");
        let retry: Vec<&str> = line.split(' ').skip(2).collect();
        let out = s
            .cmd(&retry)
            .env("SHIRABE_PRE_ACTION_HOOK", "off")
            .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
            .env("CLAUDE_CODE_SESSION_ID", HID)
            .output()
            .unwrap();
        stored(&s, &out);
    }
}
