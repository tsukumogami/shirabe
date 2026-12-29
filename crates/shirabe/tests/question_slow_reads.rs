//! The question commands when one koto read is slow, against the koto
//! stand-in, whose `sleep` file stalls one call for 60 seconds and whose
//! `slow` file makes one take the seconds it names:
//!
//! - `render --person owner` presents every question it could read, names
//!   the one it could not in `unread_questions`, and marks the pass partial;
//!   a header whose `decisions show` stalled is derived, byte-equal to what
//!   `show` prints, and named in `derived_headers`.
//! - `answer` and `settle` stopped on a read before their write record
//!   nothing and exit 10 (`not_recorded`) with the command that records the
//!   answer; run once the stand-in answers, it records exactly what the first
//!   call would have.
//! - With every read working the output is what it was, plus the markers.
//! - A koto that offers its own read deadline (tsukumogami/koto#855) is given
//!   it on `decisions list`, `show`, `open` and `content read`, and one that
//!   does not is not. koto's stop at that deadline (exit 4, code
//!   `read_deadline` on stdout) reads as a timeout, as shirabe's own stop
//!   does; any other exit-4 refusal stays a refusal.
//!
//! - `SHIRABE_KOTO_CALL_TIMEOUT` gives koto longer, a stopped call's message
//!   says whether anything was written and what to do, and the retry `answer`
//!   prints carries the longer limit itself.
//!
//! An upper bound on time here (`UNDER_THE_STALL`) bounds the 60-second
//! stall: a command that waited the stall out would miss it. A lower bound
//! says a `slow` call was waited for.

mod question_support;

use std::time::{Duration, Instant};

use question_support::*;
use serde_json::{json, Value};

/// Well under the stand-in's 60-second stall.
const UNDER_THE_STALL: Duration = Duration::from_secs(45);

/// A question raised by `session`, open for the owner: its identity and the
/// item koto's combined read lists for it.
fn for_owner(s: &Standin, session: &str) -> (String, Value) {
    let mut v = good();
    v["label"] = json!(format!("q-{session}"));
    let identity = s.serve(session, "000000000001", &stored_of(&v), "");
    let it = item(&identity, session, "this-host", "person:owner");
    (identity, it)
}

/// Serve `items` from the combined read, from a koto that gives it.
fn open_for_owner(s: &Standin, items: &[Value]) {
    s.fleet_koto();
    s.fleet(None, items, &[]);
}

/// `render --person owner` from `manager`, which must exit 0: its output
/// and how long it took.
fn render_owner(s: &Standin) -> (Value, Duration) {
    let t = Instant::now();
    let out = s
        .cmd(&["render", "--person", "owner", "--in", "manager"])
        .assert()
        .success()
        .get_output()
        .clone();
    (json(&out.stdout), t.elapsed())
}

fn presented(r: &Value) -> Vec<String> {
    r["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|p| p["identities"].as_array().unwrap().clone())
        .map(|v| v.as_str().unwrap().to_string())
        .collect()
}

fn headers(r: &Value) -> Vec<String> {
    r["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|p| p["questions"].as_array().unwrap().clone())
        .map(|q| q["header"].as_str().unwrap().to_string())
        .collect()
}

#[test]
fn render_presents_the_readable_question_and_names_the_one_it_could_not_read() {
    let s = Standin::new();
    let (slow, slow_el) = for_owner(&s, "slow");
    let (fine, fine_el) = for_owner(&s, "fine");
    open_for_owner(&s, &[slow_el, fine_el]);
    s.write("sleep", format!("decisions history {slow}\n"));
    let (r, took) = render_owner(&s);
    assert!(took < UNDER_THE_STALL, "render took {took:?}");
    assert_eq!(presented(&r), vec![fine.clone()], "{r}");
    assert_eq!(r["listing"], json!("partial"), "{r}");
    assert_eq!(r["unread"], json!(["questions"]), "{r}");
    let unread = r["unread_questions"].as_array().unwrap();
    assert_eq!(unread.len(), 1, "{r}");
    assert_eq!(unread[0]["identity"], json!(slow), "{r}");
    assert_eq!(unread[0]["session"], json!("slow"), "{r}");
    assert_eq!(unread[0]["code"], json!("koto_timeout"), "{r}");
    assert_eq!(r["questions_error"]["code"], json!("koto_timeout"), "{r}");
    let msg = r["questions_error"]["message"].as_str().unwrap();
    assert!(
        msg.contains("1 of the questions") && msg.contains("stay open"),
        "{msg}"
    );
    assert_eq!(r["derived_headers"], json!([]), "{r}");
    assert!(s.writes().is_empty());
}

#[test]
fn a_header_whose_show_stalls_is_derived_byte_equal_to_what_show_prints() {
    let s = Standin::new();
    let (identity, el) = for_owner(&s, "solo");
    open_for_owner(&s, &[el]);
    let (read, _) = render_owner(&s);
    assert_eq!(read["derived_headers"], json!([]), "{read}");
    s.write("sleep", "decisions show\n");
    let (derived, took) = render_owner(&s);
    assert!(took < UNDER_THE_STALL, "render took {took:?}");
    assert_eq!(derived["derived_headers"], json!([identity]), "{derived}");
    assert_eq!(headers(&derived), headers(&read), "{derived}");
    assert_eq!(headers(&read), vec![header(&identity)]);
    // The question is presented, so the pass is not partial for it.
    assert_eq!(presented(&derived), vec![identity], "{derived}");
    assert_eq!(derived["unread_questions"], json!([]), "{derived}");
    assert_eq!(derived["listing"], json!("complete"), "{derived}");
}

#[test]
fn render_with_every_read_working_prints_the_named_render_plus_the_markers() {
    let s = Standin::new();
    let (a, a_el) = for_owner(&s, "alpha");
    let (b, b_el) = for_owner(&s, "beta");
    open_for_owner(&s, &[a_el, b_el]);
    let (r, _) = render_owner(&s);
    assert_eq!(r["listing"], json!("complete"), "{r}");
    assert_eq!(r["unread"], json!([]), "{r}");
    assert_eq!(r["unread_questions"], json!([]), "{r}");
    assert_eq!(r["derived_headers"], json!([]), "{r}");
    assert_eq!(r["questions_error"], Value::Null, "{r}");
    let ids = presented(&r);
    assert_eq!(ids.len(), 2, "{r}");
    assert!(ids.contains(&a) && ids.contains(&b), "{r}");
    // The prompts are the ones a render of the same questions by identity
    // prints, a path this change leaves as it was, plus the `untrusted` list
    // the owner's render adds (this text holds nothing to escape).
    let mut args = vec!["render"];
    args.extend(ids.iter().map(String::as_str));
    let out = s.cmd(&args).assert().success().get_output().clone();
    let mut prompts = r["prompts"].clone();
    for p in prompts.as_array_mut().unwrap() {
        let untrusted = p.as_object_mut().unwrap().remove("untrusted");
        assert!(untrusted.is_some(), "{r}");
    }
    assert_eq!(prompts, json(&out.stdout)["prompts"], "{r}");
}

// ---------------------------------------------------------------------------
// answer

const ANSWER: [&str; 8] = [
    "answer",
    "sid-solo/000000000001",
    "--in",
    "manager",
    "--call",
    "toolu_1",
    "--position",
    "1",
];

/// A store holding the question, whose read-back of the answer koto records
/// reads as verified.
fn answer_store() -> Standin {
    let s = Standin::new();
    s.picked_in("harness-1");
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write(
        "show-answer.json",
        r#"{"v":1,"id":"000000000009","session":"manager","reading":"verified","decision":{"text":"Postgres"}}"#,
    );
    s
}

fn the_answer_write(s: &Standin) -> String {
    let w = s.writes();
    assert_eq!(w.len(), 1, "{w:?}");
    w[0].clone()
}

/// Run the not-recorded result's `retry` (`shirabe question ...`).
fn run_retry(s: &Standin, j: &Value, harness: Option<&str>) -> assert_cmd::assert::Assert {
    let retry: Vec<String> = j["error"]["retry"]
        .as_array()
        .unwrap()
        .iter()
        .map(|v| v.as_str().unwrap().to_string())
        .collect();
    assert_eq!(&retry[..2], ["shirabe", "question"], "{j}");
    let args: Vec<&str> = retry[2..].iter().map(String::as_str).collect();
    let mut c = s.cmd(&args);
    if let Some(h) = harness {
        c.env("CLAUDE_CODE_SESSION_ID", h);
    }
    c.assert()
}

#[test]
fn an_answer_stopped_before_its_write_is_owed_and_its_retry_records_it() {
    // What the answer records when every read works.
    let fresh = answer_store();
    fresh
        .cmd(&ANSWER)
        .env("CLAUDE_CODE_SESSION_ID", "harness-1")
        .assert()
        .success();
    let expected = the_answer_write(&fresh);

    let s = answer_store();
    s.write("sleep", "decisions history\n");
    let t = Instant::now();
    let out = s
        .cmd(&ANSWER)
        .env("CLAUDE_CODE_SESSION_ID", "harness-1")
        .assert()
        .code(10)
        .get_output()
        .clone();
    assert!(
        t.elapsed() < UNDER_THE_STALL,
        "answer took {:?}",
        t.elapsed()
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    let j = json(&out.stdout);
    let e = &j["error"];
    assert_eq!(e["code"], json!("not_recorded"), "{j}");
    assert_eq!(e["exit"], json!(10), "{j}");
    assert_eq!(e["recorded"], json!(false), "{j}");
    assert_eq!(e["owed"], json!(true), "{j}");
    assert_eq!(e["identity"], json!("sid-solo/000000000001"), "{j}");
    assert_eq!(e["cause"]["code"], json!("koto_timeout"), "{j}");
    assert_eq!(e["call"], json!("toolu_1"), "{j}");
    assert_eq!(e["position"], json!(1), "{j}");
    assert_eq!(e["prompt"], json!("harness-1/toolu_1/1"), "{j}");
    assert_eq!(e["harness_session"], json!("harness-1"), "{j}");
    assert_eq!(e["retry_from"], json!("harness_session"), "{j}");
    assert_eq!(
        e["retry_command"],
        json!("shirabe question answer sid-solo/000000000001 --in manager --call toolu_1 --position 1 --call-timeout 30"),
        "{j}"
    );
    let msg = e["message"].as_str().unwrap();
    assert!(
        msg.contains("not recorded") && msg.contains("owed"),
        "{msg}"
    );
    // 80 for the combined read, 330 for the reads that share a limit, and
    // three calls of 30: the time the retry itself may take.
    assert!(
        msg.contains("30 seconds instead of 10") && msg.contains("Allow the command 500 seconds."),
        "{msg}"
    );

    // koto answers again: the retry records what the first call would have.
    s.write("sleep", "");
    run_retry(&s, &j, Some("harness-1")).success();
    assert_eq!(the_answer_write(&s), expected);
}

#[test]
fn an_answer_whose_write_stalls_keeps_exit_6() {
    // Whether a write that ran past its bound landed is unknown, so it is
    // never reported as owed.
    let s = Standin::new();
    s.picked_in("harness-1");
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write("sleep", "decisions answer\n");
    let out = s
        .cmd(&ANSWER)
        .env("CLAUDE_CODE_SESSION_ID", "harness-1")
        .assert()
        .code(6)
        .get_output()
        .clone();
    assert_eq!(json(&out.stdout)["error"]["code"], json!("koto_timeout"));
}

// ---------------------------------------------------------------------------
// settle

const Q: &str = "sid-w2/000000000005";

fn settle_store() -> Standin {
    let s = Standin::new();
    s.write(
        "origin/w2",
        r#"{"session":"w2","via":"init","origin":{"state":"dispatched","dispatcher":"manager","dispatcher_kind":"session"}}"#,
    );
    s.write(
        "history/sid-w2_000000000005",
        format!(
            r#"{{"v":1,"identity":"{Q}","raiser":{{"name":"w2","id":"sid-w2"}},"question":{{"id":"000000000005","need":"decision","label":"cache"}},"addressee":{{"kind":"session","name":"manager","typed":true}},"open":true,"answer":null,"entries":[]}}"#
        ),
    );
    s
}

const SETTLE: [&str; 10] = [
    "settle",
    Q,
    "--in",
    "manager",
    "--chosen",
    "SQLite",
    "--reason",
    "same store as the owner's",
    "--basis",
    "w1:000000000001",
];

#[test]
fn a_settle_stopped_before_its_write_is_owed_and_its_retry_records_it() {
    let fresh = settle_store();
    fresh.cmd(&SETTLE).assert().success();
    let expected = the_answer_write(&fresh);

    let s = settle_store();
    s.write("sleep", "decisions history\n");
    let t = Instant::now();
    let out = s.cmd(&SETTLE).assert().code(10).get_output().clone();
    assert!(
        t.elapsed() < UNDER_THE_STALL,
        "settle took {:?}",
        t.elapsed()
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    let j = json(&out.stdout);
    let e = &j["error"];
    assert_eq!(e["code"], json!("not_recorded"), "{j}");
    assert_eq!(e["identity"], json!(Q), "{j}");
    assert_eq!(e["chosen"], json!("SQLite"), "{j}");
    assert_eq!(e["reason"], json!("same store as the owner's"), "{j}");
    assert_eq!(e["basis"], json!(["w1:000000000001"]), "{j}");
    assert_eq!(e["in"], json!("manager"), "{j}");
    assert_eq!(e["retry_from"], json!("any"), "{j}");
    // A stop outside the addressee walk: a retry once koto answers helps.
    assert_eq!(e["retry_likely_to_help"], json!(true), "{j}");
    assert!(e.get("walk").is_none(), "{j}");
    assert_eq!(
        e["retry_command"],
        json!(format!(
            "shirabe question settle {Q} --in manager --chosen SQLite --reason 'same store as the owner'\\''s' --basis w1:000000000001"
        )),
        "{j}"
    );

    s.write("sleep", "");
    run_retry(&s, &j, None).success();
    assert_eq!(the_answer_write(&s), expected);
}

/// A read that stalls while `settle` looks for an entry's run under another
/// name stops it like any other read before the write: with a retry, not with
/// a refusal that says the entry can't be read.
#[test]
fn a_settle_stopped_looking_for_a_moved_run_is_owed_and_its_retry_records_it() {
    let entry = r#"{"entry":"attempt","session":"lead","session_id":"sid-lead","id":"000000000004","kind":"judgment","result":"undecided","status":"in-effect"}"#;
    let shown = |sid: &str| {
        format!(
            r#"{{"v":1,"decision":{{"id":"000000000004","session":{{"name":"lead","id":"{sid}"}},"reason":"r"}}}}"#
        )
    };
    let checks: Vec<_> = ["session list\n", "decisions show lead_r1\n"]
        .into_iter()
        .map(|stalled| {
            let s = settle_store();
            let file = "history/sid-w2_000000000005";
            let history = std::fs::read_to_string(s.data.join(file)).unwrap();
            s.write(
                file,
                history.replace(r#""entries":[]"#, &format!(r#""entries":[{entry}]"#)),
            );
            s.write("show/lead_000000000004", shown("sid-lead-later"));
            s.write("show/lead_r1_000000000004", shown("sid-lead"));
            s.write(
                "session-list.json",
                r#"[{"id":"lead","session_id":"sid-lead-later"},{"id":"lead_r1","session_id":"sid-lead"}]"#,
            );
            s.write("sleep", stalled);
            // Both stalls at once, so the test waits out one budget, not two.
            std::thread::spawn(move || {
                let t = Instant::now();
                let out = s.cmd(&SETTLE).output().unwrap();
                (stalled, s, out, t.elapsed())
            })
        })
        .collect();
    for check in checks {
        let (stalled, s, out, took) = check.join().unwrap();
        let j = json(&out.stdout);
        assert_eq!(out.status.code(), Some(10), "{stalled}: {j}");
        assert!(took < UNDER_THE_STALL, "{stalled}: settle took {took:?}");
        assert_eq!(j["error"]["code"], json!("not_recorded"), "{stalled}: {j}");
        // The retry is what to do, not a pass-up.
        assert!(
            !j.to_string().contains("The question stays open"),
            "{stalled}: {j}"
        );
        assert!(s.writes().is_empty(), "{stalled}: {:?}", s.writes());
        s.write("sleep", "");
        run_retry(&s, &j, None).success();
        assert_eq!(s.writes().len(), 1, "{stalled}: {:?}", s.writes());
    }
}

#[test]
fn a_settle_whose_write_stalls_keeps_exit_6() {
    let s = settle_store();
    s.write("sleep", "decisions answer\n");
    let out = s.cmd(&SETTLE).assert().code(6).get_output().clone();
    assert_eq!(json(&out.stdout)["error"]["code"], json!("koto_timeout"));
}

// ---------------------------------------------------------------------------
// The addressee walk

/// `settle_store` with 60 history entries tied to the question, each an
/// attempt in effect by its own anchor, the anchors a chain under `manager`
/// (`anchor-00` dispatched by `manager`, each later one by the one before),
/// as a long-running coordinator collects across successions and workers.
/// Every `session origin` read takes `secs` seconds.
fn long_chain_store(secs: &str) -> Standin {
    let s = settle_store();
    let mut entries = Vec::new();
    for k in 0..60 {
        let name = format!("anchor-{k:02}");
        let up = if k == 0 {
            "manager".to_string()
        } else {
            format!("anchor-{:02}", k - 1)
        };
        s.write(
            &format!("origin/{name}"),
            format!(r#"{{"session":"{name}","via":"init","origin":{{"state":"dispatched","dispatcher":"{up}","dispatcher_kind":"session"}}}}"#),
        );
        entries.push(format!(
            r#"{{"entry":"attempt","session":"{name}","session_id":"sid-{name}","id":"000000000004","kind":"judgment","result":"undecided","status":"in-effect"}}"#
        ));
    }
    s.write(
        "history/sid-w2_000000000005",
        format!(
            r#"{{"v":1,"identity":"{Q}","raiser":{{"name":"w2","id":"sid-w2"}},"question":{{"id":"000000000005","need":"decision","label":"cache"}},"addressee":{{"kind":"session","name":"manager","typed":true}},"open":true,"answer":null,"entries":[{}]}}"#,
            entries.join(",")
        ),
    );
    s.write("slow", format!("session origin|{secs}\n"));
    s
}

fn origin_reads(s: &Standin) -> Vec<String> {
    s.log()
        .into_iter()
        .filter(|l| l.starts_with("session origin"))
        .collect()
}

#[test]
fn a_settle_in_a_run_with_sixty_anchors_walks_only_the_question_chains() {
    // One walk per entry read 1,830 origins here, at a quarter second each,
    // far past the read budget. The bounded walk reads the raiser's chain
    // up to the settling session: one origin.
    let s = long_chain_store("0.25");
    let t = Instant::now();
    s.cmd(&SETTLE).assert().success();
    assert!(
        t.elapsed() < Duration::from_secs(10),
        "settle took {:?}",
        t.elapsed()
    );
    assert_eq!(origin_reads(&s), vec!["session origin w2"]);
    assert!(the_answer_write(&s).starts_with("decisions answer"));
}

#[test]
fn a_long_history_is_read_for_grounds_within_the_budget() {
    // Sixty entries, half a second each to show: one after another that is
    // 30 seconds, past the 20-second budget. No chain is walked for them.
    // Eight at once is eight rounds, four seconds, and the basis is one more
    // read after them: 4.5 seconds is the least it takes, and less would mean
    // more than eight ran together.
    let s = long_chain_store("0");
    s.write("slow", "decisions show|0.5\n");
    let t = Instant::now();
    s.cmd(&SETTLE).assert().success();
    let took = t.elapsed();
    assert!(took < Duration::from_secs(15), "settle took {took:?}");
    assert!(took >= Duration::from_millis(4500), "settle took {took:?}");
    assert_eq!(origin_reads(&s), vec!["session origin w2"]);
    let shown = s
        .log()
        .iter()
        .filter(|l| l.starts_with("decisions show anchor-"))
        .count();
    assert_eq!(shown, 60);
}

#[test]
fn a_history_too_slow_to_read_in_the_budget_is_not_settled() {
    // Four seconds each: eight rounds need 32 seconds and the budget is 20.
    // None of the entries read by then holds a ground, and that settles
    // nothing: the rest weren't read.
    let s = long_chain_store("0");
    s.write("slow", "decisions show|4\n");
    let t = Instant::now();
    let out = s.cmd(&SETTLE).assert().code(10).get_output().clone();
    assert!(
        t.elapsed() < Duration::from_secs(30),
        "settle took {:?}",
        t.elapsed()
    );
    let j = json(&out.stdout);
    let e = &j["error"];
    assert_eq!(e["code"], json!("not_recorded"), "{j}");
    assert_eq!(e["cause"]["code"], json!("koto_timeout"), "{j}");
    let cause = e["cause"].to_string();
    assert!(cause.contains("reading anchor-"), "{j}");
    assert!(cause.contains("may hold a ground"), "{j}");
    assert!(e["retry_command"].is_string(), "{j}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_ground_at_the_end_of_a_long_history_is_found_with_no_walk_per_entry() {
    let s = long_chain_store("0");
    s.write(
        "show/anchor-59_000000000004",
        r#"{"v":1,"id":"000000000004","session":"anchor-59","status":"in-effect","decision":{"id":"000000000004","session":{"name":"anchor-59","id":"sid-anchor-59"},"kind":"judgment","outcome":"settled","reason":"ground: reserved-step"}}"#,
    );
    let out = s.cmd(&SETTLE).assert().code(1).get_output().clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("ground"), "{j}");
    assert_eq!(
        j["error"]["recorded_by"],
        json!("anchor-59:000000000004"),
        "{j}"
    );
    // The raiser's chain, then the settling session's own: never anchor-59's.
    assert_eq!(
        origin_reads(&s),
        vec!["session origin w2", "session origin manager"]
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_settle_whose_walk_runs_out_says_where_and_what_a_retry_needs() {
    let s = settle_store();
    s.write("sleep", "session origin w2\n");
    let t = Instant::now();
    let out = s.cmd(&SETTLE).assert().code(10).get_output().clone();
    assert!(
        t.elapsed() < UNDER_THE_STALL,
        "settle took {:?}",
        t.elapsed()
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    let j = json(&out.stdout);
    let e = &j["error"];
    assert_eq!(e["code"], json!("not_recorded"), "{j}");
    assert_eq!(e["cause"]["code"], json!("koto_timeout"), "{j}");
    assert_eq!(
        e["walk"],
        json!({"stopped_on": "w2", "walked": 0, "left": 1, "chains": 1}),
        "{j}"
    );
    assert_eq!(e["retry_likely_to_help"], json!(false), "{j}");
    let msg = e["message"].as_str().unwrap();
    assert!(
        msg.contains("read 0 origins and stopped on w2, with 1 of its 1 chains left to walk"),
        "{msg}"
    );
    assert!(
        msg.contains("unlikely to finish unless koto gets longer or the chain changes"),
        "{msg}"
    );
    assert!(e["retry_command"].is_string(), "{j}");
}

// ---------------------------------------------------------------------------
// koto's own read deadline (tsukumogami/koto#855)

/// A koto newer than any release without the flag, which offers it.
fn offer_the_flag(s: &Standin) {
    s.write("version", "0.65.0");
    s.write("deadline-flag", "");
}

#[test]
fn a_settle_koto_stopped_at_its_deadline_is_owed_and_its_retry_records_it() {
    let fresh = settle_store();
    offer_the_flag(&fresh);
    fresh.cmd(&SETTLE).assert().success();
    let expected = the_answer_write(&fresh);

    // The basis check reads the basis with `decisions show`, before the
    // write; koto stops it at the deadline shirabe gives.
    let s = settle_store();
    offer_the_flag(&s);
    s.write("sleep", "decisions show\n");
    let t = Instant::now();
    let out = s.cmd(&SETTLE).assert().code(10).get_output().clone();
    assert!(
        t.elapsed() < UNDER_THE_STALL,
        "settle took {:?}",
        t.elapsed()
    );
    let raw = s.rawlog();
    assert!(
        raw.iter()
            .any(|l| l.starts_with("decisions show --deadline-secs ")),
        "{raw:?}"
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    let j = json(&out.stdout);
    let e = &j["error"];
    assert_eq!(e["code"], json!("not_recorded"), "{j}");
    assert_eq!(e["exit"], json!(10), "{j}");
    assert_eq!(e["recorded"], json!(false), "{j}");
    assert_eq!(e["owed"], json!(true), "{j}");
    assert_eq!(e["identity"], json!(Q), "{j}");
    assert_eq!(e["cause"]["code"], json!("koto_timeout"), "{j}");
    assert!(e["retry_command"].is_string(), "{j}");

    s.write("sleep", "");
    run_retry(&s, &j, None).success();
    assert_eq!(the_answer_write(&s), expected);
}

#[test]
fn an_exit_4_refusal_with_another_code_stays_a_refusal() {
    // koto refuses with exit 4 too: only the code names its deadline.
    let s = settle_store();
    offer_the_flag(&s);
    s.write(
        "fail",
        "decisions show|decision_not_found|no such decision\n",
    );
    s.write("fail-exit", "4");
    let out = s.cmd(&SETTLE).assert().code(4).get_output().clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("decision_not_found"), "{j}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn render_names_a_question_whose_content_read_koto_stopped() {
    let s = Standin::new();
    offer_the_flag(&s);
    let (slow, slow_el) = for_owner(&s, "slow");
    let (fine, fine_el) = for_owner(&s, "fine");
    open_for_owner(&s, &[slow_el, fine_el]);
    s.write("sleep", format!("decisions content read {slow}\n"));
    let (r, took) = render_owner(&s);
    assert!(took < UNDER_THE_STALL, "render took {took:?}");
    let raw = s.rawlog();
    let read = raw
        .iter()
        .find(|l| l.starts_with("decisions content read") && l.contains(&slow))
        .unwrap();
    assert!(
        read.starts_with("decisions content read --deadline-secs "),
        "{read}"
    );
    assert_eq!(presented(&r), vec![fine], "{r}");
    assert_eq!(r["listing"], json!("partial"), "{r}");
    let unread = r["unread_questions"].as_array().unwrap();
    assert_eq!(unread.len(), 1, "{r}");
    assert_eq!(unread[0]["identity"], json!(slow), "{r}");
    assert_eq!(unread[0]["code"], json!("koto_timeout"), "{r}");
    assert!(s.writes().is_empty());
}

#[test]
fn a_koto_that_offers_the_deadline_flag_is_given_it_on_its_reads() {
    let s = Standin::new();
    s.write("deadline-flag", "");
    let (identity, el) = for_owner(&s, "solo");
    open_for_owner(&s, &[el]);
    s.write("sleep", "decisions show\n");
    let (r, took) = render_owner(&s);
    assert!(took < UNDER_THE_STALL, "render took {took:?}");
    let raw = s.rawlog();
    assert!(raw.iter().any(|l| l == "decisions show --help"), "{raw:?}");
    // The combined read keeps koto's own deadlines and is never given the
    // flag; the per-question reads are.
    let open = raw
        .iter()
        .find(|l| l.starts_with("decisions open"))
        .unwrap();
    assert!(!open.contains("--deadline-secs"), "{open}");
    let content = raw
        .iter()
        .find(|l| l.starts_with("decisions content read"))
        .unwrap();
    assert!(
        content.starts_with("decisions content read --deadline-secs "),
        "{content}"
    );
    let show = raw
        .iter()
        .find(|l| l.starts_with("decisions show") && !l.contains("--help"))
        .unwrap();
    assert!(
        show.starts_with("decisions show --deadline-secs "),
        "{show}"
    );
    assert!(
        !raw.iter()
            .any(|l| l.starts_with("decisions history") && l.contains("--deadline-secs")),
        "{raw:?}"
    );
    // koto stopped the show at its deadline: the header is derived.
    assert_eq!(r["derived_headers"], json!([identity.clone()]), "{r}");
    assert_eq!(headers(&r), vec![header(&identity)]);
}

#[test]
fn a_koto_that_does_not_offer_the_flag_is_not_given_it() {
    let s = Standin::new();
    let (_, el) = for_owner(&s, "solo");
    open_for_owner(&s, &[el]);
    render_owner(&s);
    let raw = s.rawlog();
    assert!(raw.iter().any(|l| l == "decisions show --help"), "{raw:?}");
    assert!(
        !raw.iter().any(|l| l.contains("--deadline-secs")),
        "{raw:?}"
    );
}

#[test]
fn a_koto_whose_help_lacks_the_flag_is_not_given_it() {
    // Every koto at the minimum is newer than the releases known not to
    // offer the flag, so shirabe asks; the stand-in's help, with no
    // deadline-flag file, doesn't name it. This renders by identity.
    let s = Standin::new();
    let (identity, _) = for_owner(&s, "solo");
    s.cmd(&["render", &identity]).assert().success();
    let raw = s.rawlog();
    assert!(raw.iter().any(|l| l.contains("--help")), "{raw:?}");
    assert!(
        !raw.iter().any(|l| l.contains("--deadline-secs")),
        "{raw:?}"
    );
}

// ---------------------------------------------------------------------------
// SHIRABE_KOTO_CALL_TIMEOUT: giving koto longer

/// The setting that gives every koto call of these commands longer.
const CALL_TIMEOUT: &str = "SHIRABE_KOTO_CALL_TIMEOUT";

const ATTEMPT: [&str; 9] = [
    "attempt",
    "--in",
    "solo",
    "--what",
    "cache store",
    "--result",
    "undecided",
    "--state",
    "implement:1",
];

/// `raise` of a good question, resting on an undecided attempt.
fn raise_cmd(s: &Standin) -> assert_cmd::Command {
    undecided_attempt(s, "solo");
    let content = s.file("content.json", serde_json::to_vec(&good()).unwrap());
    s.cmd(&[
        "raise",
        "--in",
        "solo",
        "--content",
        &content,
        "--attempt",
        "000000000001",
    ])
}

/// A koto call that takes 15 seconds, with the limit at 30 seconds and with
/// none set. The four runs go at once, so it takes as long as the slowest.
#[test]
fn a_15_second_koto_call_finishes_at_30_and_stops_at_10_when_no_limit_is_set() {
    let runs: Vec<_> = ["attempt", "raise"]
        .into_iter()
        .flat_map(|verb| [(verb, Some("30")), (verb, None)])
        .map(|(verb, limit)| {
            std::thread::spawn(move || {
                let s = Standin::new();
                s.write("slow", "decisions record|15\n");
                let mut c = match verb {
                    "raise" => raise_cmd(&s),
                    _ => s.cmd(&ATTEMPT),
                };
                if let Some(l) = limit {
                    c.env(CALL_TIMEOUT, l);
                }
                let t = Instant::now();
                let out = c.output().unwrap();
                (verb, limit, out, t.elapsed())
            })
        })
        .collect();
    let mut wrong = Vec::new();
    for run in runs {
        let (verb, limit, out, took) = run.join().unwrap();
        let said = String::from_utf8_lossy(&out.stdout).into_owned();
        let right = match limit {
            Some(_) => out.status.success() && took >= Duration::from_secs(15),
            None => {
                out.status.code() == Some(6)
                    && took >= Duration::from_secs(10)
                    && said.contains("within 10 seconds")
            }
        };
        if !right {
            wrong.push(format!("{verb}, limit {limit:?}, after {took:?}: {said}"));
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}

/// `cmd` with the limit at `secs`: its output and how long it took.
fn limited(mut cmd: assert_cmd::Command, secs: &str) -> (std::process::Output, Duration) {
    let t = Instant::now();
    let out = cmd.env(CALL_TIMEOUT, secs).output().unwrap();
    (out, t.elapsed())
}

fn message(out: &std::process::Output) -> String {
    json(&out.stdout)["error"]["message"]
        .as_str()
        .unwrap_or_else(|| panic!("no error in {out:?}"))
        .to_string()
}

#[test]
fn a_stopped_read_says_nothing_was_written_and_a_stopped_write_says_to_read_first() {
    let s = Standin::new();
    s.write("sleep", "version\n");
    let (out, _) = limited(s.cmd(&ATTEMPT), "1");
    assert_eq!(out.status.code(), Some(6), "{out:?}");
    let read = message(&out);
    assert!(read.contains("within 1 seconds"), "{read}");
    assert!(read.contains("nothing was written"), "{read}");
    assert!(read.contains("again is safe"), "{read}");
    assert!(read.contains("set SHIRABE_KOTO_CALL_TIMEOUT=3 "), "{read}");

    let s = Standin::new();
    s.write("sleep", "decisions record\n");
    let (out, _) = limited(s.cmd(&ATTEMPT), "1");
    assert_eq!(out.status.code(), Some(6), "{out:?}");
    let write = message(&out);
    assert!(write.contains("whether it landed isn't known"), "{write}");
    assert!(
        write.contains("koto decisions list --format v1 solo"),
        "{write}"
    );
    assert!(
        write.contains("koto decisions history <identity>"),
        "{write}"
    );
    assert!(!write.contains("nothing was written"), "{write}");
    assert!(!write.contains("safe"), "{write}");
    // The record is read before a longer limit is named.
    assert!(
        write.find("first").unwrap() < write.find(CALL_TIMEOUT).unwrap(),
        "{write}"
    );
}

#[test]
fn a_raise_stopped_after_its_escalate_says_what_became_of_it() {
    // Withdrawn: nothing is open, so raising again is right. A read-back that
    // stops is in question_raise_read_back.rs.
    let s = Standin::new();
    s.write("sleep", "decisions content write\n");
    let (out, _) = limited(raise_cmd(&s), "1");
    assert_eq!(out.status.code(), Some(6), "{out:?}");
    let j = json(&out.stdout);
    assert_eq!(j["error"]["withdrawn"], json!(true), "{j}");
    let m = message(&out);
    assert!(m.contains("was withdrawn, so no question is open"), "{m}");
    assert!(m.contains("again is safe"), "{m}");
    assert!(m.contains("CALL_TIMEOUT=3 "), "{m}");
    assert!(!m.contains("isn't known"), "{m}");
    // Not withdrawn: it may be open, so its history comes first.
    let s = Standin::new();
    s.write("sleep", "decisions content write\ndecisions answer\n");
    let (out, _) = limited(raise_cmd(&s), "1");
    assert_eq!(out.status.code(), Some(6), "{out:?}");
    let j = json(&out.stdout);
    let id = j["error"]["id"].as_str().unwrap();
    let m = message(&out);
    assert!(m.contains("could not be withdrawn"), "{m}");
    assert!(
        m.contains(&format!("koto decisions history sid-solo/{id}")),
        "{m}"
    );
    assert!(!m.contains("safe"), "{m}");
}

/// `answer` from the harness session the prompt was put in.
fn answer_cmd(s: &Standin) -> assert_cmd::Command {
    let mut c = s.cmd(&ANSWER);
    c.env("CLAUDE_CODE_SESSION_ID", "harness-1");
    c
}

#[test]
fn an_answers_printed_retry_records_it_though_koto_is_no_quicker() {
    let s = answer_store();
    // Every read before the write: 15 seconds together, each inside the
    // retry's 6 but past the 12 that twice it would let them share.
    s.write("slow", "version|5\ndecisions history|5\nowner trust|5\n");
    let mut c = answer_cmd(&s);
    c.env("SHIRABE_KOTO_READ_TIMEOUT", "100");
    let (out, _) = limited(c, "2");
    assert_eq!(out.status.code(), Some(10), "{out:?}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    let e = json(&out.stdout)["error"].clone();
    let line = e["retry_command"].as_str().unwrap();
    // The combined read's limit is carried too, for a shell without either.
    assert!(
        line.ends_with(" --call-timeout 6 --read-timeout 100"),
        "{e}"
    );
    let m = message(&out);
    assert!(m.contains("6 seconds instead of 2"), "{m}");

    // As printed, with the limit that was too short still set.
    let words: Vec<&str> = line.split(' ').collect();
    assert_eq!(json!(words), e["retry"], "{e}");
    let mut again = s.cmd(&words[2..]);
    again.env("CLAUDE_CODE_SESSION_ID", "harness-1");
    let (out, took) = limited(again, "2");
    assert!(out.status.success(), "{out:?}");
    assert!(took >= Duration::from_secs(15), "{took:?}");
    assert!(
        the_answer_write(&s).starts_with("decisions answer"),
        "{:?}",
        s.writes()
    );
}

/// `answer <identity>` alone, as a person's pick is recorded, makes the most
/// koto calls before its write: it looks for the call in the session's record,
/// where two with the same words need the prompt's header to tell them apart,
/// and it lists, walks and opens the session to record in.
#[test]
fn a_printed_retry_records_it_with_neither_in_nor_call_though_every_call_is_slow() {
    const HID: &str = "shirabe-slow-retry-test";
    let s = answer_store();
    s.write(
        "session-list.json",
        format!(r#"[{{"id":"anchor-{HID}","kind":"anchor"}}]"#),
    );
    let account = s.root.join("account");
    let dir = account.join(".claude/projects/made-up");
    std::fs::create_dir_all(&dir).unwrap();
    let shown = json(&stored_of(&good()));
    let header = format!(
        "#{}",
        &packet(ANSWER[1].as_bytes())["sha256:".len()..][..11]
    );
    let call = |id: &str, header: &str| {
        json!({"type": "assistant", "message": {"content": [{
            "type": "tool_use", "id": id, "name": "AskUserQuestion",
            "input": {"questions": [{
                "header": header,
                "question": shown["question"],
                "options": shown["options"],
            }]},
        }]}})
    };
    let text = shown["question"].as_str().unwrap();
    let picked = json!({"type": "user", "promptId": "P1",
        "toolUseResult": {"questions": [], "answers": { text: "Postgres" }},
        "message": {"content": [{"type": "tool_result", "tool_use_id": "toolu_1",
                                 "content": "answered"}]}});
    // Another question with the same words is put after the pick, so only the
    // header, shaped as koto makes them, says that the latest call isn't it.
    std::fs::write(
        dir.join(format!("{HID}.jsonl")),
        format!(
            "{}\n{picked}\n{}\n",
            call("toolu_1", &header),
            call("toolu_2", "#0123456789a")
        ),
    )
    .unwrap();
    let in_session = |args: &[&str]| {
        let mut c = s.cmd(args);
        c.env("KOTO_TEST_ACCOUNT_HOME", &account)
            .env("CLAUDE_CODE_SESSION_ID", HID);
        c
    };

    // Every call but the flag check, the write included: 14.4 seconds before
    // it, each call inside the retry's 3.
    s.write(
        "slow",
        "version|1.8\nsession|1.8\nowner|1.8\ndecisions|1.8\n",
    );
    let (out, _) = limited(in_session(&ANSWER[..2]), "1");
    assert_eq!(out.status.code(), Some(10), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    let line = e["retry_command"].as_str().unwrap();
    assert_eq!(
        line,
        format!("shirabe question answer {} --call-timeout 3", ANSWER[1])
    );

    let before = s.log().len();
    let words: Vec<&str> = line.split(' ').collect();
    let (out, _) = limited(in_session(&words[2..]), "1");
    assert!(out.status.success(), "{out:?}");
    let calls = s.log().split_off(before);
    let write = calls
        .iter()
        .position(|l| l.starts_with("decisions answer"))
        .unwrap_or_else(|| panic!("{calls:?}"));
    assert!(calls[write].contains("toolu_1"), "{calls:?}");
    // With the one more a question handed on takes, what the limit those
    // calls share is counted for.
    assert_eq!(write, 9, "{calls:?}");
}

#[test]
fn an_answer_whose_reads_together_pass_the_shared_limit_records_once_it_is_raised() {
    // Each read ends inside the limit of one call at either setting; together
    // they pass ten seconds, the shared limit when one call may take five.
    // With --in left off, the session's read comes last, with four seconds of
    // the ten left for it and for starting every process before it.
    let run = |secs: &'static str| {
        std::thread::spawn(move || {
            let s = answer_store();
            s.write("slow", "version|3\ndecisions history|3\nsession list|4.8\n");
            let args: Vec<&str> = ANSWER
                .iter()
                .copied()
                .filter(|a| !["--in", "manager"].contains(a))
                .collect();
            let mut c = s.cmd(&args);
            c.env("CLAUDE_CODE_SESSION_ID", "harness-1");
            let (out, _) = limited(c, secs);
            (out, s)
        })
    };
    let (short, raised) = (run("5"), run("30"));
    let (out, s) = short.join().unwrap();
    assert_eq!(out.status.code(), Some(10), "{out:?}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    let e = &json(&out.stdout)["error"];
    let cause = e["cause"]["message"].as_str().unwrap();
    assert!(cause.contains("koto session list"), "{cause}");
    assert!(cause.contains("deadline these reads share"), "{cause}");
    assert!(
        cause.contains("limits several reads share grow with it"),
        "{cause}"
    );
    assert!(cause.contains("CALL_TIMEOUT=15 "), "{cause}");

    let (out, s) = raised.join().unwrap();
    assert!(out.status.success(), "{out:?}");
    assert!(
        s.writes().iter().any(|w| w.starts_with("decisions answer")),
        "{:?}",
        s.writes()
    );
}

#[test]
fn an_answer_whose_write_stops_never_says_it_was_not_recorded() {
    let s = answer_store();
    s.write("sleep", "decisions answer\n");
    let (out, _) = limited(answer_cmd(&s), "1");
    assert_eq!(out.status.code(), Some(6), "{out:?}");
    let m = message(&out);
    assert!(m.contains("whether it landed isn't known"), "{m}");
    assert!(m.contains("koto decisions history <identity>"), "{m}");
    assert!(!m.contains("not recorded"), "{m}");
    assert!(m.ends_with("so do this before the turn ends"), "{m}");
}

#[test]
fn a_settle_stopped_in_a_session_it_opened_and_removed_never_names_it_in_the_retry() {
    let s = Standin::new();
    s.write("sleep", "decisions show\n");
    let mut c = s.cmd(&[
        "settle",
        "--what",
        "licence",
        "--chosen",
        "MIT",
        "--owner-note",
        "the owner said MIT",
        "--basis",
        "w1:000000000001",
    ]);
    c.env("CLAUDE_CODE_SESSION_ID", "harness-1");
    let (out, _) = limited(c, "1");
    assert_eq!(out.status.code(), Some(10), "{out:?}");
    let e = json(&out.stdout)["error"].clone();
    assert!(message(&out).contains("and it was removed"), "{e}");
    assert_eq!(e["in"], Value::Null, "{e}");
    assert_eq!(e["retry_from"], "harness_session", "{e}");
    assert!(
        !e["retry"].as_array().unwrap().contains(&json!("--in")),
        "{e}"
    );
}

#[test]
fn an_answer_whose_read_back_stops_is_not_told_to_run_again() {
    let s = answer_store();
    s.write("sleep", "decisions show\n");
    let (out, _) = limited(answer_cmd(&s), "1");
    assert_eq!(out.status.code(), Some(7), "{out:?}");
    let m = message(&out);
    assert!(m.contains("within 1 seconds"), "{m}");
    assert!(m.contains("do not answer again"), "{m}");
    assert!(!m.contains("running"), "{m}");
    assert!(!m.contains(CALL_TIMEOUT), "{m}");
}

#[test]
fn a_raise_stopped_on_its_escalate_says_to_withdraw_one_that_landed() {
    let s = Standin::new();
    let mut c = raise_cmd(&s);
    s.write("sleep", "decisions record\n");
    c.env(CALL_TIMEOUT, "1");
    let out = c.output().unwrap();
    assert_eq!(out.status.code(), Some(6), "{out:?}");
    let m = message(&out);
    let at = |what: &str| m.find(what).unwrap_or_else(|| panic!("no {what:?} in {m}"));
    // Read, then withdraw what is there, then the longer limit.
    let read = at("koto decisions list --format v1 --kind escalate solo");
    let withdraw =
        at("shirabe question withdraw <session id>/<decision id> --in solo --reason <why>");
    assert!(read < withdraw && withdraw < at(CALL_TIMEOUT), "{m}");
    assert!(!m.contains("safe"), "{m}");
}

#[test]
fn a_write_stopped_in_a_session_it_opened_says_when_that_session_is_gone() {
    let s = Standin::new();
    s.write("sleep", "decisions record\n");
    let args: Vec<&str> = ATTEMPT
        .iter()
        .copied()
        .filter(|a| !["--in", "solo"].contains(a))
        .collect();
    let mut c = s.cmd(&args);
    c.env("CLAUDE_CODE_SESSION_ID", "harness-1");
    let (out, _) = limited(c, "1");
    assert_eq!(out.status.code(), Some(6), "{out:?}");
    let j = json(&out.stdout);
    let gone = j["error"]["anchor_removed"].as_str().unwrap();
    let m = message(&out);
    assert!(
        m.ends_with(&format!(
            "The session this command opened, {gone}, was read since: it held no decision, so nothing was recorded, and it was removed. Running the command again is safe"
        )),
        "{m}"
    );
}

#[test]
fn a_recheck_whose_open_list_is_slow_finishes_once_the_limit_is_raised() {
    // A long record makes koto slow to list what is open for the owner.
    let slow = || {
        let s = Standin::new();
        s.write("open-person.json", r#"{"v":1,"questions":[]}"#);
        s.write("slow", "decisions open --person owner|2\n");
        s
    };
    let recheck = ["recheck", "--in", "solo"];
    let (out, _) = limited(slow().cmd(&recheck), "1");
    assert_eq!(out.status.code(), Some(6), "{out:?}");
    let m = message(&out);
    assert!(m.contains("koto decisions open --person=owner"), "{m}");
    assert!(m.contains("again is safe"), "{m}");
    let (out, took) = limited(slow().cmd(&recheck), "10");
    assert!(out.status.success(), "{out:?}");
    assert!(took >= Duration::from_secs(2), "{took:?}");
}

#[test]
fn the_combined_read_keeps_its_own_cap() {
    // Past the limit of one call, inside the combined read's own.
    let s = Standin::new();
    let (identity, el) = for_owner(&s, "solo");
    open_for_owner(&s, &[el]);
    s.write("slow", "decisions open|2\n");
    let (out, _) = limited(
        s.cmd(&["render", "--person", "owner", "--in", "manager"]),
        "1",
    );
    assert!(out.status.success(), "{out:?}");
    assert_eq!(presented(&json(&out.stdout)), vec![identity]);
}

#[test]
fn a_limit_it_cannot_take_is_refused_before_any_koto_call() {
    let commands: [&[&str]; 5] = [
        &ATTEMPT,
        &["pending", "--in", "solo"],
        &["recheck", "--in", "solo"],
        &["ruling", "--in", "solo", "--unit", "alpha"],
        &["render", "sid-solo/000000000001"],
    ];
    for args in commands {
        for bad in ["0", "-5", "", "abc", "1.5", "30s", "3601"] {
            let s = Standin::new();
            let (out, _) = limited(s.cmd(args), bad);
            assert_eq!(out.status.code(), Some(2), "{args:?} {bad:?}: {out:?}");
            assert_eq!(json(&out.stdout)["error"]["code"], json!("usage"));
            let m = message(&out);
            assert!(m.contains(CALL_TIMEOUT), "{bad:?}: {m}");
            assert!(m.contains("unset it for the default"), "{bad:?}: {m}");
            assert!(s.log().is_empty(), "{bad:?}: {:?}", s.log());
        }
    }
}
