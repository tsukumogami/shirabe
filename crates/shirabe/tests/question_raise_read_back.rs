//! `shirabe question raise` when koto confirmed the content write and the
//! content can't be read back: the question stays open, and the command says
//! so with the question's identity and exit 11.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const READ: &str = "decisions content read";
const EXIT_LEFT_OPEN: i32 = 11;

/// `raise` of the `good()` question in `solo`, on its undecided attempt.
fn raise_with(s: &Standin, extra: &[&str]) -> std::process::Output {
    let file = s.file("c.json", good().to_string());
    let mut args = vec![
        "raise",
        "--in",
        "solo",
        "--content",
        &file,
        "--attempt",
        "000000000001",
    ];
    args.extend_from_slice(extra);
    s.cmd(&args)
        .env("SHIRABE_KOTO_CALL_TIMEOUT", "2")
        .output()
        .unwrap()
}

fn raise(s: &Standin) -> std::process::Output {
    undecided_attempt(s, "solo");
    raise_with(s, &[])
}

fn need() -> Value {
    json!({
        "context": "Coordinated work on the staging deploy is held until a token exists.",
        "problem": "The deploy job signs in with a token that only you hold.",
        "question": "Will you supply it?",
        "need": "credential",
        "needed": "the staging token",
        "options": [
            {"label": "Supplied", "reason": "The token is where the job reads it.", "next": "The held work starts again."},
            {"label": "Not now", "reason": "The staging deploy can wait for it.", "next": "The held work stays held."}
        ],
        "ground": "A secret only its holder can supply.",
        "waiting": [],
        "label": "credential staging-token"
    })
}

fn count(s: &Standin, prefix: &str) -> usize {
    s.log().iter().filter(|l| l.starts_with(prefix)).count()
}

fn withdrawals(s: &Standin) -> usize {
    s.log()
        .iter()
        .filter(|l| l.contains("--outcome withdrawn"))
        .count()
}

/// The question was raised once, is open, and the output names it.
#[track_caller]
fn assert_left_open(s: &Standin, out: &std::process::Output) -> Value {
    assert_eq!(withdrawals(s), 0, "{:?}", s.log());
    assert_eq!(out.status.code(), Some(EXIT_LEFT_OPEN), "{out:?}");
    let j = json(&out.stdout);
    let identity = j["identity"].as_str().expect("the question's identity");
    assert!(identity.starts_with("sid-solo/"), "{j}");
    assert_eq!(j["error"]["identity"], json!(identity), "{j}");
    assert_eq!(j["error"]["code"], json!("raised_unconfirmed"), "{j}");
    let m = j["error"]["message"].as_str().unwrap();
    assert!(m.contains(identity) && m.contains("is open"), "{m}");
    assert!(m.contains("do not raise it again"), "{m}");
    assert_eq!(count(s, "decisions record solo --kind escalate"), 1);
    j
}

/// The question was withdrawn, as content that isn't the one stored is.
#[track_caller]
fn assert_withdrawn_as_different(s: &Standin, out: &std::process::Output) {
    assert_eq!(out.status.code(), Some(5), "{out:?}");
    assert_eq!(withdrawals(s), 1, "{:?}", s.log());
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("content_mismatch"), "{j}");
    let m = j["error"]["message"].as_str().unwrap();
    assert!(m.contains("the question was withdrawn"), "{m}");
}

#[test]
fn an_empty_read_back_leaves_the_question_open_and_says_so() {
    let s = Standin::new();
    s.write("blank", format!("{READ}\n"));
    assert_left_open(&s, &raise(&s));
}

#[test]
fn a_refused_read_back_leaves_the_question_open_and_says_so() {
    let s = Standin::new();
    s.write("fail", format!("{READ}|store_unreachable|no answer\n"));
    assert_left_open(&s, &raise(&s));
}

#[test]
fn a_read_back_that_times_out_leaves_the_question_open_and_says_so() {
    let s = Standin::new();
    s.write("sleep", format!("{READ}\n"));
    assert_left_open(&s, &raise(&s));
}

#[test]
fn a_content_write_koto_did_not_confirm_is_withdrawn() {
    let s = Standin::new();
    s.write("fail", "decisions content write\n");
    let out = raise(&s);
    assert_eq!(out.status.code(), Some(4), "{out:?}");
    assert_eq!(withdrawals(&s), 1, "{:?}", s.log());
    assert_eq!(json(&out.stdout)["error"]["withdrawn"], json!(true));
    assert_eq!(count(&s, READ), 0, "{:?}", s.log());
}

/// koto answered the write with nothing, so it confirmed none.
#[test]
fn a_content_write_that_printed_nothing_is_withdrawn() {
    let s = Standin::new();
    s.write("blank", "decisions content write\n");
    let out = raise(&s);
    assert_eq!(out.status.code(), Some(4), "{out:?}");
    assert_eq!(json(&out.stdout)["error"]["withdrawn"], json!(true));
    assert_eq!(withdrawals(&s), 1, "{:?}", s.log());
    assert_eq!(count(&s, READ), 0, "{:?}", s.log());
}

/// koto answered the write and named no question: not a confirmed one.
#[test]
fn a_content_write_that_named_no_question_is_withdrawn() {
    let s = Standin::new();
    s.write("write-unnamed", "");
    let out = raise(&s);
    assert_eq!(out.status.code(), Some(5), "{out:?}");
    assert_eq!(withdrawals(&s), 1, "{:?}", s.log());
    assert_eq!(count(&s, READ), 0, "{:?}", s.log());
    let j = json(&out.stdout);
    let m = j["error"]["message"].as_str().unwrap();
    assert!(m.contains("names no question"), "{m}");
}

#[test]
fn content_koto_says_is_not_what_was_stored_is_withdrawn() {
    let s = Standin::new();
    s.write(
        "fail",
        format!("{READ}|invalid_decision|koto will not print it|identity|content_mismatch\n"),
    );
    assert_withdrawn_as_different(&s, &raise(&s));
    assert_eq!(count(&s, READ), 1, "{:?}", s.log());
}

#[test]
fn content_that_reads_back_different_is_withdrawn() {
    let s = Standin::new();
    s.write("other-content", "{\"context\":\"another question\"}");
    assert_withdrawn_as_different(&s, &raise(&s));
    assert_eq!(count(&s, READ), 1, "{:?}", s.log());
}

#[test]
fn content_koto_twice_says_it_does_not_hold_is_withdrawn() {
    let s = Standin::new();
    s.write("fail", format!("{READ}|decision_not_found|no content\n"));
    assert_withdrawn_as_different(&s, &raise(&s));
    assert_eq!(count(&s, READ), 2, "{:?}", s.log());
}

#[test]
fn not_found_after_a_read_that_gave_nothing_leaves_the_question_open() {
    let s = Standin::new();
    s.write("blank", format!("{READ}|1\n"));
    s.write("fail", format!("{READ}|decision_not_found|no content\n"));
    assert_left_open(&s, &raise(&s));
    assert_eq!(count(&s, READ), 2, "{:?}", s.log());
}

/// The other order: only the second read gives nothing.
#[test]
fn no_answer_after_not_found_leaves_the_question_open() {
    let s = Standin::new();
    s.write("blank", format!("{READ}|after 1\n"));
    s.write("fail", format!("{READ}|decision_not_found|no content\n"));
    assert_left_open(&s, &raise(&s));
    assert_eq!(count(&s, READ), 2, "{:?}", s.log());
}

/// An anchor the command opened holds the question, so it stays, and the
/// output names the reference the question carries.
#[test]
fn a_question_left_open_keeps_the_session_the_command_opened() {
    let s = Standin::new();
    s.write("blank", format!("{READ}\n"));
    let file = s.file("need.json", need().to_string());
    let url = "https://github.com/acme/widgets/pull/12";
    let out = s
        .cmd(&["raise", "--content", &file, "--about", url])
        .env("CLAUDE_CODE_SESSION_ID", "harness-1")
        .output()
        .unwrap();
    assert_eq!(out.status.code(), Some(EXIT_LEFT_OPEN), "{out:?}");
    let j = json(&out.stdout);
    assert_eq!(j["error"]["session"], json!("anchor-harness-1"), "{j}");
    assert_eq!(j["error"]["about"], json!(url), "{j}");
    assert!(j["error"].get("anchor_removed").is_none(), "{j}");
    assert_eq!(count(&s, "session cleanup"), 0, "{:?}", s.log());
}

#[test]
fn a_question_that_could_not_be_withdrawn_is_named_as_maybe_open() {
    for (first, exit) in [
        (format!("{READ}|decision_not_found|no content"), 5),
        ("decisions content write".to_string(), 4),
    ] {
        let s = Standin::new();
        s.write("fail", format!("{first}\ndecisions answer\n"));
        assert_maybe_open(&raise(&s), exit);
    }
}

/// koto's record of the question gave no session id, so there is no identity
/// to print, whichever step failed after it.
#[test]
fn an_error_without_a_known_identity_leaves_the_field_out() {
    for step in ["write", "unnamed", "stage"] {
        let s = Standin::new();
        undecided_attempt(&s, "solo");
        s.write("record-no-session", "");
        let mut fail = "decisions answer\n".to_string();
        match step {
            "write" => fail.push_str("decisions content write\n"),
            "unnamed" => s.write("write-unnamed", ""),
            _ => {}
        }
        s.write("fail", fail);
        let file = s.file("c.json", good().to_string());
        let mut c = s.cmd(&["raise", "--in", "solo", "--content", &file]);
        c.args(["--attempt", "000000000001"]);
        if step == "stage" {
            c.env("TMPDIR", s.root.join("no-such-folder"));
        }
        let out = c.output().unwrap();
        let e = json(&out.stdout)["error"].clone();
        assert_eq!(e["withdrawn"], json!(false), "{step}: {e}");
        assert!(e.get("identity").is_none(), "{step}: {e}");
        let m = e["message"].as_str().unwrap();
        assert!(m.contains("could not be withdrawn"), "{step}: {m}");
    }
}

#[track_caller]
fn assert_maybe_open(out: &std::process::Output, exit: i32) {
    assert_eq!(out.status.code(), Some(exit), "{out:?}");
    let j = json(&out.stdout);
    assert_eq!(j["error"]["withdrawn"], json!(false), "{j}");
    let identity = j["error"]["identity"].as_str().unwrap();
    assert!(identity.starts_with("sid-solo/"), "{j}");
    let m = j["error"]["message"].as_str().unwrap();
    assert!(
        m.contains(identity) && m.contains("may still be open"),
        "{m}"
    );
}

#[test]
fn a_second_read_that_works_gives_the_normal_result() {
    let s = Standin::new();
    s.write("blank", format!("{READ}|1\n"));
    let out = raise(&s);
    assert_eq!(out.status.code(), Some(0), "{out:?}");
    let j = json(&out.stdout);
    assert!(j["identity"].as_str().unwrap().starts_with("sid-solo/"));
    assert!(j.get("error").is_none(), "{j}");
    assert_eq!(count(&s, READ), 2, "{:?}", s.log());
    assert_eq!(withdrawals(&s), 0);
}

#[test]
fn a_timed_out_read_back_is_not_read_again() {
    let s = Standin::new();
    s.write("sleep", format!("{READ}\n"));
    raise(&s);
    assert_eq!(count(&s, READ), 1, "{:?}", s.log());
}

/// The question `raise` left open in `out`, listed as open at `solo` and
/// waiting on the owner. `key` is the one it was raised with.
fn list_open(s: &Standin, out: &std::process::Output, key: Option<&str>) -> String {
    let identity = json(&out.stdout)["identity"].as_str().unwrap().to_string();
    let mut i = item(&identity, "solo", "this-host", "person:owner");
    if let Some(k) = key {
        i["key"] = json!(k);
    }
    s.fleet_koto();
    s.fleet(None, &[i], &[]);
    identity
}

#[test]
fn a_second_run_with_the_key_is_refused_and_names_the_open_question() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    s.write("blank", format!("{READ}\n"));
    let first = raise_with(&s, &["--key", "unit/store"]);
    assert_left_open(&s, &first);
    let identity = list_open(&s, &first, Some("unit/store"));
    let out = raise_with(&s, &["--key", "unit/store"]);
    assert_eq!(out.status.code(), Some(1), "{out:?}");
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("key"), "{j}");
    assert_eq!(j["error"]["open"], json!(identity), "{j}");
    assert_eq!(count(&s, "decisions record solo --kind escalate"), 1);
}

/// Why the message says not to: nothing ties two raises without a key.
#[test]
fn a_second_run_without_a_key_makes_a_second_question() {
    let s = Standin::new();
    s.write("blank", format!("{READ}\n"));
    let first = raise(&s);
    let second = raise_with(&s, &[]);
    assert_eq!(second.status.code(), Some(EXIT_LEFT_OPEN), "{second:?}");
    assert_ne!(
        json(&first.stdout)["identity"],
        json(&second.stdout)["identity"]
    );
    assert_eq!(count(&s, "decisions record solo --kind escalate"), 2);
}

#[test]
fn pending_lists_the_question_as_unread_until_its_content_reads() {
    let s = Standin::new();
    s.write("blank", format!("{READ}\n"));
    let out = raise(&s);
    let identity = list_open(&s, &out, None);
    let pending = || {
        let out = s
            .cmd(&["pending", "--in", "solo", "--person", "owner"])
            .output()
            .unwrap();
        assert_eq!(out.status.code(), Some(0), "{out:?}");
        json(&out.stdout)
    };
    let p = pending();
    assert_eq!(p["incomplete"], json!([]), "{p}");
    assert_eq!(p["unread_questions"][0]["identity"], json!(identity), "{p}");
    assert!(!p.to_string().contains("question withdraw"), "{p}");
    // Nobody does anything, and it is listed once its content reads.
    std::fs::remove_file(s.data.join("blank")).unwrap();
    let p = pending();
    assert_eq!(p["questions"][0]["identity"], json!(identity), "{p}");
    assert!(
        p.get("unread_questions").is_none_or(|u| u == &json!([])),
        "{p}"
    );
}

/// The form `need-raise.sh` runs right after a raise.
#[test]
fn recheck_of_the_question_neither_withdraws_nor_stamps_it() {
    let s = Standin::new();
    s.write("blank", format!("{READ}\n"));
    let file = s.file("need.json", need().to_string());
    let out = s
        .cmd(&["raise", "--in", "solo", "--content", &file])
        .output()
        .unwrap();
    let j = assert_left_open(&s, &out);
    let r = s
        .cmd(&["recheck", j["identity"].as_str().unwrap(), "--in", "solo"])
        .output()
        .unwrap();
    assert_eq!(r.status.code(), Some(0), "{r:?}");
    assert_eq!(json(&r.stdout)["needs"], json!([]), "{r:?}");
    assert_eq!(withdrawals(&s), 0, "{:?}", s.log());
}

/// A white-space answer reads as none, on both reads.
#[test]
fn a_read_back_of_white_space_leaves_the_question_open_and_says_so() {
    let s = Standin::new();
    s.write("other-content", " \n");
    assert_left_open(&s, &raise(&s));
    assert_eq!(count(&s, READ), 2, "{:?}", s.log());
}

/// Raised again with `--carries` while the first is open, the new question's
/// content has to be confirmed before the first is withdrawn.
#[test]
fn an_unconfirmed_carry_says_to_confirm_the_new_question_before_withdrawing_the_first() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let first = s.serve("solo", "000000000009", &stored_of(&good()), "");
    // The first's own content is read, and only the new question's isn't.
    s.write(
        "fail",
        "decisions content read sid-solo/000000000003|store_error|koto could not read its store\n",
    );
    let out = raise_with(&s, &["--carries", &first]);
    let j = assert_left_open(&s, &out);
    let new = j["identity"].as_str().unwrap();
    let said = j["error"]["first_still_open"]["message"].as_str().unwrap();
    let confirm = format!(
        "First see that the new question can be read (`koto decisions content read {new}`). Withdraw it now: `"
    );
    assert!(said.contains(&confirm), "{said}");
}
