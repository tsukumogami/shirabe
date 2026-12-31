//! `shirabe question answer` when koto refuses the owner's pick because this
//! session asked the question, against the koto stand-in.
//!
//! koto up to 0.65.0 never records an answer in the asker's own session. The
//! pick is kept, and when this session is the root of the question's tree the
//! question is closed on it at once, as `answer --relayed` closes one: never
//! as a checked answer. Only that one refusal closes anything.

mod guard_records;
mod question_support;

use guard_records::{now_ms, stamp};
use question_support::{good, header, json, stored_of, Broken, Standin};
use serde_json::{json, Value};

const HID: &str = "shirabe-answer-here-test";
const CALL: &str = "toolu_pick";
const ID: &str = "000000000001";

fn anchor() -> String {
    format!("anchor-{HID}")
}

fn identity() -> String {
    format!("sid-{}/{ID}", anchor())
}

/// koto 0.65.0's refusal, all four of its fields.
fn asked_here() -> Value {
    json!({"code": "invalid_decision", "command": "decisions answer",
           "error": "an answer is recorded in the session it is given in, never in the asker's",
           "field": "in"})
}

/// A refusal with koto's four fields.
fn other(code: &str, field: Value) -> Value {
    json!({"code": code, "command": "decisions answer", "error": "koto's own words", "field": field})
}

/// This harness session's record: the owner typed, then picked `reply` in a
/// prompt of the one question `put`, as `render` gives it.
fn record(s: &Standin, put: &Value, reply: Option<&str>) {
    let question = put["question"].as_str().unwrap();
    let at = |ago: i64| stamp(now_ms() - ago);
    let answers = match reply {
        Some(r) => json!({question: r}),
        None => json!({}),
    };
    let rows = [
        json!({"type": "user", "isSidechain": false, "uuid": "m1", "timestamp": at(3000),
            "promptId": "P1", "turnPromptId": "P1", "turnPosition": {"promptIndex": 1, "turnIndex": 1},
            "turnOrigin": "human", "origin": {"kind": "human"}, "promptSource": "typed",
            "message": {"role": "user", "content": "what is pending?"}}),
        json!({"type": "assistant", "isSidechain": false, "uuid": "m2", "timestamp": at(2000),
            "message": {"role": "assistant", "content": [{"type": "tool_use", "id": CALL,
                "name": "AskUserQuestion", "input": {"questions": [put]}}]}}),
        json!({"type": "user", "isSidechain": false, "uuid": "m3", "timestamp": at(1000),
            "promptId": "P1",
            "toolUseResult": {"questions": [put], "answers": answers},
            "message": {"role": "user", "content": [
                {"type": "tool_result", "tool_use_id": CALL, "content": "answered"}]}}),
    ];
    let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
    let dir = s.root.join("account/.claude/projects/answer-here");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join(format!("{HID}.jsonl")), text).unwrap();
}

/// A question this session's anchor raised, the owner's pick in this
/// session's prompt, and a koto that refuses the answer with `refusal`.
fn asked(refusal: Value, exit: u8) -> Standin {
    asked_with(&good(), refusal, exit)
}

/// [`asked`], for a question with `content`.
fn asked_with(content: &Value, refusal: Value, exit: u8) -> Standin {
    let s = Standin::new();
    s.serve(&anchor(), ID, &stored_of(content), "");
    s.write("typed-flag", "");
    s.write("answer-refusal.json", refusal.to_string());
    s.write("fail-exit", exit.to_string());
    // The anchor holds the question, so nothing removes it as unused.
    s.write(
        &format!("list/{}", anchor()),
        json!({"decisions": [{"id": ID}]}).to_string(),
    );
    record(&s, &put(&s), Some("Postgres"));
    s
}

/// The question as `render` puts it to the owner in this session.
fn put(s: &Standin) -> Value {
    let (mut code, mut v) = run(s, &["render", &identity()]);
    if v["prompts"] == json!([]) {
        s.write(
            "open-person.json",
            json!({"v": 1, "questions": [{"identity": identity()}]}).to_string(),
        );
        (code, v) = run(s, &["render", "--need", &identity()]);
    }
    assert_eq!(code, 0, "{v}");
    v["prompts"][0]["questions"][0].clone()
}

/// `name` was dispatched by `by`.
fn dispatched(s: &Standin, name: &str, by: &str) {
    s.write(
        &format!("origin/{name}"),
        json!({"session": name, "via": "link", "origin": {"state": "dispatched", "dispatcher": by}})
            .to_string(),
    );
}

/// `koto session list` on this machine names `names`.
fn listed(s: &Standin, names: &[&str]) {
    let rows: Vec<Value> = names
        .iter()
        .map(|n| json!({"id": n, "kind": n.starts_with("anchor-").then_some("anchor"), "session_id": format!("sid-{n}"), "execution_dir": "/x"}))
        .collect();
    s.write("session-list.json", json!(rows).to_string());
}

fn run(s: &Standin, args: &[&str]) -> (i32, Value) {
    let out = s
        .cmd(args)
        .env("SHIRABE_PRE_ACTION_HOOK", "off")
        .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .output()
        .unwrap();
    let v = json(&out.stdout);
    (out.status.code().unwrap(), v)
}

fn answer(s: &Standin) -> (i32, Value) {
    let id = identity();
    run(s, &["answer", &id, "--call", CALL, "--position", "1"])
}

fn settles(s: &Standin) -> Vec<String> {
    s.writes()
        .into_iter()
        .filter(|l| l.starts_with("decisions settle-on-intent"))
        .collect()
}

fn kept(s: &Standin) -> Option<Value> {
    let path = s
        .root
        .join("state/shirabe/kept-answers")
        .join(format!("{}.json", identity().replace('/', "+")));
    std::fs::read(path).ok().map(|b| json(&b))
}

/// Nothing closed the question, and the owner's pick is kept: the error.
#[track_caller]
fn kept_open(s: &Standin) -> Value {
    let (code, v) = answer(s);
    assert_eq!(code, 4, "{v}");
    assert_eq!(settles(s), Vec::<String>::new(), "{v}");
    let e = v["error"].clone();
    assert_eq!(e["kept"]["reply"], json!("Postgres"), "{e}");
    assert_eq!(e["kept"]["prompt"], json!(format!("{HID}/{CALL}/1")), "{e}");
    assert_eq!(kept(s).expect("kept")["reply"], json!("Postgres"));
    assert!(says(&e).contains("still open"), "{e}");
    e
}

fn says(e: &Value) -> String {
    e["message"].as_str().unwrap().to_string()
}

#[test]
fn a_pick_in_the_session_that_asked_closes_the_question() {
    let s = asked(asked_here(), 2);
    let (code, v) = answer(&s);
    assert_eq!(code, 0, "{v}");
    assert_eq!(v["identity"], json!(identity()), "{v}");
    assert_eq!(v["outcome"], json!("settled-on-intent"), "{v}");
    assert_eq!(v["relayed"], json!(true), "{v}");
    assert_eq!(v["in"], json!(anchor()), "{v}");
    assert_eq!(v["prompt"], json!(format!("{HID}/{CALL}/1")), "{v}");
    assert_eq!(v["text"], json!("Postgres"), "{v}");
    let link = format!("prompt:{HID}/{CALL}/1");
    assert_eq!(v["source_link"], json!(link), "{v}");
    // Never called a checked answer.
    assert!(v.get("reading").is_none(), "{v}");
    let note = v["note"].as_str().unwrap();
    assert!(note.contains("isn't a checked answer"), "{v}");
    let settles = settles(&s);
    assert_eq!(settles.len(), 1, "{settles:?}");
    let head = format!(
        "decisions settle-on-intent {} {ID} --in {}",
        anchor(),
        anchor()
    );
    assert!(settles[0].starts_with(&head), "{settles:?}");
    assert!(
        settles[0].contains("Postgres (the owner's answer"),
        "{settles:?}"
    );
    assert!(settles[0].contains(&link), "{settles:?}");
    assert!(settles[0].contains("--by session"), "{settles:?}");
    assert_eq!(kept(&s), None, "a spent pick stays nowhere");
}

/// koto may say more in this refusal one day, and shirabe can't know what the
/// new field means: a doubt closes nothing.
#[test]
fn a_field_shirabe_does_not_know_closes_nothing() {
    let mut r = asked_here();
    r["scope"] = json!("subtree");
    let s = asked(r, 2);
    let e = kept_open(&s);
    assert!(says(&e).contains("doesn't know"), "{e}");
    // Nor does it hand over the command that would close it.
    assert!(e.get("relay_command").is_none(), "{e}");
    assert!(!says(&e).contains("--relayed"), "{e}");
}

/// And one it knows that koto left out is another refusal too.
#[test]
fn a_missing_field_closes_nothing() {
    let mut r = asked_here();
    r.as_object_mut().unwrap().remove("command");
    let e = kept_open(&asked(r, 2));
    assert!(e.get("relay_command").is_none(), "{e}");
}

#[test]
fn a_pick_under_another_local_root_is_kept_for_that_session() {
    let s = asked(asked_here(), 2);
    dispatched(&s, &anchor(), "manager");
    listed(&s, &[&anchor(), "manager"]);
    let e = kept_open(&s);
    let line = format!(
        "shirabe question answer {} --relayed --in manager",
        identity()
    );
    assert_eq!(e["root"], json!("manager"), "{e}");
    assert_eq!(e["relay_command"], json!(line), "{e}");
    assert!(says(&e).contains(&line), "{e}");
}

/// A root that isn't in this machine's list runs elsewhere, so no command on
/// this machine closes the question.
#[test]
fn a_pick_under_a_root_elsewhere_is_kept_with_no_command() {
    let absent = json!([{"id": anchor(), "kind": "anchor", "session_id": "sid-a"}]);
    // koto also lists a session held only elsewhere, and gives it no id.
    let mut no_id = absent.clone();
    let row = json!({"id": "manager", "kind": null, "session_id": null});
    no_id.as_array_mut().unwrap().push(row);
    for list in [absent, no_id] {
        let s = asked(asked_here(), 2);
        dispatched(&s, &anchor(), "manager");
        s.write("session-list.json", list.to_string());
        let e = kept_open(&s);
        assert_eq!(e["root"], json!("manager"), "{e}");
        assert!(e.get("relay_command").is_none(), "{e}");
        assert!(says(&e).contains("isn't on this machine"), "{e}");
        assert!(!says(&e).contains("--relayed"), "{e}");
    }
}

/// The root is another session this harness session drives, so it is this
/// session that closes the question, and in the root's name.
#[test]
fn a_pick_under_a_root_this_session_drives_closes_the_question() {
    let s = asked(asked_here(), 2);
    dispatched(&s, &anchor(), "manager");
    listed(&s, &[&anchor(), "manager", "worker"]);
    // Two of them, so neither stands for this session by itself.
    let members: Vec<Value> = ["manager", "worker"]
        .iter()
        .map(|n| {
            json!({"name": n, "kind": "koto_session", "alive": true,
                "joined_by": [{"via": "held-by link", "holder": n, "target": anchor()}]})
        })
        .collect();
    s.write(
        &format!("hierarchy/{}", anchor()),
        json!({"members": members}).to_string(),
    );
    let (code, v) = answer(&s);
    assert_eq!(code, 0, "{v}");
    assert_eq!(v["in"], json!("manager"), "{v}");
    let settles = settles(&s);
    assert_eq!(settles.len(), 1, "{settles:?}");
    let head = format!("decisions settle-on-intent {} {ID} --in manager", anchor());
    assert!(settles[0].starts_with(&head), "{settles:?}");
    assert_eq!(kept(&s), None);
}

/// A pick that can't be kept closes nothing either: were the close to fail,
/// the owner's words would be gone.
#[test]
fn a_pick_that_cannot_be_kept_closes_nothing() {
    let s = asked(asked_here(), 2);
    // A file where the folder of kept answers belongs.
    std::fs::create_dir_all(s.root.join("state/shirabe")).unwrap();
    std::fs::write(s.root.join("state/shirabe/kept-answers"), "").unwrap();
    let (code, v) = answer(&s);
    assert_eq!(code, 4, "{v}");
    let e = &v["error"];
    assert!(says(e).contains("so it is not kept"), "{e}");
    assert!(says(e).contains("still open"), "{e}");
    assert!(e.get("kept").is_none(), "{e}");
    assert_eq!(settles(&s), Vec::<String>::new(), "{e}");
}

/// What the owner typed after the pick is stored beside the close too.
#[test]
fn words_typed_after_the_pick_are_kept_with_the_close() {
    let s = asked(asked_here(), 2);
    let log = s
        .root
        .join(format!("account/.claude/projects/answer-here/{HID}.jsonl"));
    let mut text = std::fs::read_to_string(&log).unwrap();
    let later = json!({"type": "user", "isSidechain": false, "uuid": "m4",
        "timestamp": stamp(now_ms() - 500), "promptId": "P2", "turnPromptId": "P2",
        "turnPosition": {"promptIndex": 2, "turnIndex": 2},
        "turnOrigin": "human", "origin": {"kind": "human"}, "promptSource": "typed",
        "message": {"role": "user", "content": "run the tests"}});
    text.push_str(&format!("{later}\n"));
    std::fs::write(&log, text).unwrap();
    // A pick from an earlier turn needs koto to say it left nothing unread.
    let history = format!("history/{}", identity().replace('/', "_"));
    let mut h = json(&std::fs::read(s.data.join(&history)).unwrap());
    h["unread"] = json!([]);
    s.write(&history, h.to_string());
    let id = identity();
    let call = ["answer", &id, "--call", CALL, "--position", "1"];
    let (code, v) = run(&s, &[&call[..], &["--unrelated-through", "m4"]].concat());
    assert_eq!(code, 0, "{v}");
    assert_eq!(v["outcome"], json!("settled-on-intent"), "{v}");
    assert_eq!(v["typed_since_kept"]["kept"], json!(true), "{v}");
    assert_eq!(v["typed_since_kept"]["session"], json!(anchor()), "{v}");
}

/// The walk up the tree, who holds the root, and the list of sessions: each
/// answered while the write was prepared, and not after koto refused it.
#[test]
fn a_root_that_cannot_be_read_closes_nothing() {
    let s = asked(asked_here(), 2);
    s.write("fail", "session origin|invalid_state|koto can't say\n");
    let e = kept_open(&s);
    assert!(says(&e).contains("koto can't say"), "{e}");
    assert!(e.get("relay_command").is_none(), "{e}");
    for read in [
        "session hierarchy|after 1",
        "session list|after 1",
        "session list|after 2",
    ] {
        let s = asked(asked_here(), 2);
        dispatched(&s, &anchor(), "manager");
        listed(&s, &[&anchor(), "manager"]);
        s.write("blank", format!("{read}\n"));
        let e = kept_open(&s);
        assert!(says(&e).contains("couldn't be read"), "{read}: {e}");
        assert_eq!(e["root"], json!("manager"), "{read}: {e}");
        assert!(e["relay_command"].is_string(), "{read}: {e}");
    }
}

/// koto stores the close and says it doesn't count: the pick stays kept, and
/// the question can be put to the owner again, as after `--relayed`.
#[test]
fn a_close_koto_does_not_count_keeps_the_pick() {
    let s = asked(asked_here(), 2);
    s.write("counts", "false");
    let (code, v) = answer(&s);
    assert_ne!(code, 0, "{v}");
    let e = &v["error"];
    assert_eq!(e["code"], json!("not_counted"), "{v}");
    assert_eq!(settles(&s).len(), 1, "{v}");
    let k = kept(&s).expect("kept");
    assert_eq!(k["reply"], json!("Postgres"), "{k}");
    assert_eq!(k["ask_again"], json!("not_counted"), "{k}");
}

/// koto stops during the close: whether it landed isn't known, so the pick
/// stays kept and the command that closes it is named.
#[test]
fn a_close_koto_refuses_keeps_the_pick() {
    let s = asked(asked_here(), 2);
    s.write(
        "fail",
        "decisions settle-on-intent|invalid_state|koto can't write\n",
    );
    let (code, v) = answer(&s);
    assert_ne!(code, 0, "{v}");
    let e = &v["error"];
    assert!(says(e).contains("says that it's closed already"), "{v}");
    assert!(says(e).contains("koto can't write"), "{v}");
    assert_eq!(e["kept"]["reply"], json!("Postgres"), "{v}");
    assert!(
        e["relay_command"]
            .as_str()
            .unwrap()
            .contains("--relayed --in anchor-"),
        "{v}"
    );
    assert!(kept(&s).is_some());
}

/// koto 0.66.0's refusal of a session it doesn't know as the asker's agent
/// session. It names the same field as the old one, so only its code tells
/// the two apart.
#[test]
fn an_unknown_agent_session_keeps_the_pick_and_the_question_open() {
    let s = asked(other("agent_session_unknown", json!("in")), 2);
    let e = kept_open(&s);
    assert!(e.get("relay_command").is_none(), "{e}");
}

/// Every other refusal of an answer in koto 0.65.0, and those that are new in
/// koto's next release: none of them closes a question.
#[test]
fn no_other_refusal_closes_the_question() {
    let mut elsewhere = other("session_elsewhere", Value::Null);
    elsewhere["session"] = json!(anchor());
    elsewhere["machine"] = json!("other-host");
    let mut unread = other("session_place_unread", Value::Null);
    unread["session"] = json!(anchor());
    unread["reason"] = json!("denied");
    let mut rows = vec![
        (elsewhere, 2),
        (unread, 3),
        (other("prompt_unverified", json!("prompt")), 2),
        (other("prompt_unverified", json!("typed")), 2),
        (other("prompt_unanswered", json!("prompt")), 2),
        (other("decision_not_found", json!("id")), 2),
        (other("session_not_found", json!("in")), 2),
        (other("invalid_state", Value::Null), 2),
        (other("store_lock_held", Value::Null), 3),
        (other("decision_write_failed", Value::Null), 3),
    ];
    for field in ["by", "prompt", "id", "option", "words", "reason", "typed"] {
        rows.push((other("invalid_decision", json!(field)), 2));
    }
    rows.push((other("invalid_decision", Value::Null), 2));
    for (refusal, exit) in rows {
        let s = asked(refusal.clone(), exit);
        let (code, v) = answer(&s);
        assert_ne!(code, 0, "{refusal}: {v}");
        assert_eq!(settles(&s), Vec::<String>::new(), "{refusal}: {v}");
        assert_eq!(v["error"]["code"], refusal["code"], "{v}");
    }
}

/// Nothing is kept or closed from a prompt that shows no pick of this
/// question's: one with no reply, one whose card is another question's, and
/// one with other wording or options.
#[test]
fn only_a_pick_of_this_question_is_kept_or_closes_it() {
    let other = header("sid-solo/000000000009");
    let changes: [(&str, fn(&mut Value, &str), Option<&str>); 4] = [
        ("no reply", |_, _| {}, None),
        ("card", |q, h| q["header"] = json!(h), Some("Postgres")),
        (
            "text",
            |q, _| q["question"] = json!("Which licence?"),
            Some("Postgres"),
        ),
        (
            "options",
            |q, _| q["options"][0]["label"] = json!("MIT"),
            Some("Postgres"),
        ),
    ];
    for (what, change, reply) in changes {
        let s = asked(asked_here(), 2);
        let mut q = put(&s);
        change(&mut q, &other);
        record(&s, &q, reply);
        let (code, v) = answer(&s);
        assert_ne!(code, 0, "{what}: {v}");
        assert_eq!(settles(&s), Vec::<String>::new(), "{what}: {v}");
        assert_eq!(kept(&s), None, "{what}: {v}");
        assert!(says(&v["error"]).contains("still open"), "{what}: {v}");
    }
}

/// koto's sentence is printed and never decides.
#[test]
fn a_reworded_refusal_closes_the_question_too() {
    let mut r = asked_here();
    r["error"] = json!("koto says it another way");
    let s = asked(r, 2);
    let (code, v) = answer(&s);
    assert_eq!((code, settles(&s).len()), (0, 1), "{v}");
}

#[test]
fn a_pick_on_a_need_closes_it_as_well() {
    let mut need = good();
    let o = need.as_object_mut().unwrap();
    o.insert("need".into(), json!("credential"));
    o.insert(
        "needed".into(),
        json!("A deploy token for the staging host."),
    );
    let s = asked_with(&need, asked_here(), 2);
    let (code, v) = answer(&s);
    assert_eq!((code, settles(&s).len()), (0, 1), "{v}");
    assert_eq!(v["outcome"], json!("settled-on-intent"), "{v}");
}

/// The pick is compared with the question's stored content. One read koto
/// answers with not-found is made again; with no content to compare, nothing
/// is kept and nothing is closed.
#[test]
fn a_pick_that_cannot_be_compared_is_not_taken() {
    for how in [Some(Broken::FoundHere), Some(Broken::Refused), None] {
        let s = asked(asked_here(), 2);
        match how {
            Some(how) => s.break_content(&identity(), how),
            None => s.content_not_found(&identity(), None),
        }
        let (code, v) = answer(&s);
        assert_eq!(code, 4, "{how:?}: {v}");
        assert_eq!(settles(&s), Vec::<String>::new(), "{how:?}: {v}");
        assert_eq!(kept(&s), None, "{how:?}: {v}");
        assert!(says(&v["error"]).contains("still open"), "{how:?}: {v}");
    }
    let s = asked(asked_here(), 2);
    s.content_not_found(&identity(), Some(1));
    let (code, v) = answer(&s);
    assert_eq!((code, settles(&s).len()), (0, 1), "{v}");
}

/// A typed reply has no prompt behind it to quote, so it closes nothing, and
/// the owner isn't sent to another session: the prompt here takes the pick.
#[test]
fn a_typed_reply_closes_nothing_and_points_at_the_prompt_here() {
    let s = asked(asked_here(), 2);
    s.write("version", "0.65.0");
    let typed = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../hooks/testdata/question-guard")
        .join("typed-later-turn.record.jsonl");
    let record = s
        .root
        .join(format!("account/.claude/projects/answer-here/{HID}.jsonl"));
    guard_records::place_record(&typed, &record);
    let id = identity();
    let (code, v) = run(&s, &["answer", &id, "--typed", "--option", "Postgres"]);
    assert_eq!(code, 4, "{v}");
    assert_eq!(settles(&s), Vec::<String>::new(), "{v}");
    assert_eq!(kept(&s), None, "{v}");
    let next = v["error"]["next"].as_str().unwrap();
    assert!(
        next.contains("/shirabe:pending") && next.contains("here"),
        "{v}"
    );
    assert!(!next.contains("another session"), "{v}");
    assert!(says(&v["error"]).contains("still open"), "{v}");
}

/// A question stored before `raise` refused words a person can't look up is
/// put to the owner and answered as any other.
#[test]
fn a_stored_question_holding_a_refused_word_is_shown_and_answered() {
    let s = asked(asked_here(), 2);
    let long = good()["context"].as_str().unwrap().to_string();
    let old = String::from_utf8(stored_of(&good()))
        .unwrap()
        .replace(&long, "The list in docs/install.md is read on every run.");
    s.serve(&anchor(), ID, old.as_bytes(), "");
    let shown = put(&s);
    assert!(
        shown["question"]
            .as_str()
            .unwrap()
            .contains("docs/install.md"),
        "{shown}"
    );
    record(&s, &shown, Some("Postgres"));
    std::fs::remove_file(s.data.join("answer-refusal.json")).unwrap();
    s.write(
        "show-answer.json",
        json!({"status": "in-effect", "reading": "verified", "decision": {"text": "Postgres"}})
            .to_string(),
    );
    let (code, v) = answer(&s);
    assert_eq!(code, 0, "{v}");
    assert_eq!(v["reading"], json!("verified"), "{v}");
}

/// A koto that takes the answer in the asker's own session records it as any
/// other: checked, and nothing is relayed. No released koto does yet.
#[test]
fn a_koto_that_takes_the_answer_here_records_it_as_checked() {
    let s = asked(asked_here(), 2);
    std::fs::remove_file(s.data.join("answer-refusal.json")).unwrap();
    s.write(
        "show-answer.json",
        json!({"status": "in-effect", "reading": "verified", "decision": {"text": "Postgres"}})
            .to_string(),
    );
    let (code, v) = answer(&s);
    assert_eq!(code, 0, "{v}");
    assert_eq!(v["reading"], json!("verified"), "{v}");
    assert!(v.get("relayed").is_none() && v.get("note").is_none(), "{v}");
    assert_eq!(settles(&s), Vec::<String>::new());
    assert_eq!(kept(&s), None);
}

/// The mark that a close was made from a pick, on koto's own command.
const MARK: &str = "--agent shirabe-question-answer";

#[test]
fn a_close_from_a_pick_says_that_answer_made_it() {
    let s = asked(asked_here(), 2);
    assert_eq!(answer(&s).0, 0);
    assert!(settles(&s)[0].contains(MARK), "{:?}", settles(&s));
}

/// Words and a link given to `settle` are the caller's, however much they look
/// like a pick.
#[test]
fn settle_on_intent_never_carries_the_mark() {
    let s = asked(asked_here(), 2);
    let (id, link) = (identity(), format!("prompt:{HID}/{CALL}/1"));
    let args = [
        "settle",
        &id,
        "--on-intent",
        "--words",
        "Postgres",
        "--source-link",
        &link,
        "--in",
        &anchor(),
    ];
    let (code, v) = run(&s, &args);
    assert_eq!(code, 0, "{v}");
    let settles = settles(&s);
    assert_eq!(settles.len(), 1, "{settles:?}");
    assert!(
        !settles[0].contains("shirabe-question-answer"),
        "{settles:?}"
    );
}
