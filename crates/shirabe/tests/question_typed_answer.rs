//! `shirabe question answer --typed`: the owner's reply typed in the session
//! recorded as their answer, against the koto stand-in.
//!
//! The answer is written only from a turn the owner typed, the test an
//! adoption passes (`session::no_owner_typed_turn`): every other turn is
//! refused with exit 9 before koto is called at all. In a typed turn the
//! command hands koto the turn's pointer, the digest of its text and the
//! option or the owner's words, and koto checks them against the record.
//! What real koto decides is in scripts/question-commands_test.sh.
//!
//! The record is read where koto reads it, under the account's home. Each
//! test points that home at a directory under the stand-in's own root
//! through `KOTO_TEST_ACCOUNT_HOME`, which only debug builds of shirabe and
//! koto read, so no test writes into the real `~/.claude/projects`.

mod guard_records;
mod question_support;

use std::path::{Path, PathBuf};

use guard_records::{now_ms, stamp};
use question_support::{good, json, stored_of, Standin};
use question_support::{stored_with, DECLARED_KEYS, LATER_KEYS};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

const QUESTION: &str = "sid-solo/000000000001";

fn guard_fixture(name: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../hooks/testdata/question-guard")
        .join(format!("{name}.record.jsonl"))
}

/// A project directory under the stand-in account home holding the record
/// of a harness session id of its own.
struct Home {
    account: PathBuf,
    dir: PathBuf,
    hid: String,
}

impl Home {
    fn record(&self) -> PathBuf {
        self.dir.join(format!("{}.jsonl", self.hid))
    }
}

/// A fresh [`Home`] under `s`'s account home, holding `fixture` as its
/// record, or no record at all. The account home is removed with `s`.
fn harness(s: &Standin, fixture: Option<&str>) -> Home {
    use std::sync::atomic::{AtomicUsize, Ordering};
    static N: AtomicUsize = AtomicUsize::new(0);
    let tag = format!(
        "{}-{}",
        std::process::id(),
        N.fetch_add(1, Ordering::SeqCst)
    );
    let account = s.root.join("account");
    let dir = account
        .join(".claude/projects")
        .join(format!("shirabe-typed-answer-test-{tag}"));
    std::fs::create_dir_all(&dir).unwrap();
    let home = Home {
        account,
        dir,
        // Letters, digits and dashes only, as niwa names a ledger file.
        hid: format!("shirabe-typed-test-{tag}"),
    };
    if let Some(f) = fixture {
        guard_records::place_record(&guard_fixture(f), &home.record());
    }
    home
}

/// "HID" in a value stands for the [`Home`]'s harness session id.
const ATTENDED: [(&str, &str); 2] = [
    ("CLAUDE_CODE_SESSION_ATTENDED", "1"),
    ("CLAUDE_CODE_SESSION_ID", "HID"),
];

fn answer_typed(
    s: &Standin,
    h: &Home,
    flag: &[&str],
    env: &[(&str, &str)],
) -> std::process::Output {
    let mut args = vec!["answer", QUESTION, "--in", "manager", "--typed"];
    args.extend_from_slice(flag);
    let mut c = s.cmd(&args);
    c.env_remove("CLAUDE_CONFIG_DIR")
        .env("KOTO_TEST_ACCOUNT_HOME", &h.account)
        .env("SHIRABE_PRE_ACTION_HOOK", "off");
    for (k, v) in env {
        c.env(k, if *v == "HID" { h.hid.as_str() } else { v });
    }
    c.output().unwrap()
}

/// A koto that records a typed reply, the question served, and an answer
/// that reads back as verified.
fn typed_koto(s: &Standin) {
    s.write("version", "0.65.0");
    s.write("typed-flag", "");
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    s.write(
        "show-answer.json",
        r#"{"v":1,"id":"000000000009","session":"manager","reading":"verified","decision":{"text":"Postgres"}}"#,
    );
}

fn answers(s: &Standin) -> Vec<String> {
    s.log()
        .into_iter()
        .filter(|l| l.starts_with("decisions answer") && !l.contains("--help"))
        .collect()
}

fn digest(text: &str) -> String {
    let d = Sha256::digest(text.as_bytes());
    format!(
        "sha256:{}",
        d.iter().map(|b| format!("{b:02x}")).collect::<String>()
    )
}

/// A record of two typed turns, the second `woke_ms`, and a niwa workspace
/// whose session-state directory holds the ledger for the harness session.
fn woken(s: &Standin, woke_ms: i64) -> (Home, PathBuf) {
    let dir = harness(s, None);
    let hid = dir.hid.clone();
    let turn = |pid: &str, index: u64, at: &str, text: &str| {
        json!({"type":"user","promptId":pid,"turnPromptId":pid,"isSidechain":false,
               "origin":{"kind":"human"},"promptSource":"typed","turnOrigin":"human",
               "timestamp":at,"sessionId":hid,"message":{"role":"user","content":text},
               "turnPosition":{"promptIndex":index,"turnIndex":index}})
        .to_string()
    };
    std::fs::write(
        dir.record(),
        format!(
            "{}\n{}\n",
            turn("brief", 1, &stamp(woke_ms - 60 * 60_000), "the brief"),
            turn("woke", 2, &stamp(woke_ms), "carry on")
        ),
    )
    .unwrap();
    let root = s.root.join("ws");
    std::fs::create_dir_all(root.join(".niwa")).unwrap();
    std::fs::write(root.join(".niwa/workspace.toml"), "").unwrap();
    let state = root.join(".niwa-launch/session-state");
    std::fs::create_dir_all(&state).unwrap();
    (dir, state)
}

fn write_ledger(state: &Path, hid: &str, at_ms: i64) {
    use std::os::unix::fs::PermissionsExt;
    let p = state.join(format!("{hid}.json"));
    let body = json!({"schema":"niwa.session-state/v1","session_id":hid,
           "ledger":[{"at":stamp(at_ms),"kind":"observe",
                      "by":{"watcher":{"pid":1,"host":"h","start":stamp(at_ms - 60_000)},
                            "armed_by_user":"u"}}]});
    std::fs::write(&p, body.to_string()).unwrap();
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600)).unwrap();
}

/// koto takes a typed reply past a session's "no longer needed" and past no
/// other close.
#[test]
fn a_typed_answer_to_a_closed_question_says_what_had_closed_it() {
    let now = stamp(now_ms());
    let moot = json!({"kind": "moot", "session": "solo", "id": "000000000007",
        "written_by": "session", "time": now, "reason": "no longer needed"});
    let answered = json!({"session": "elsewhere", "id": "000000000007", "outcome": "answered",
        "text": "SQLite", "decider": {"kind": "person", "handle": "owner"}, "time": now});
    for (key, close, code, say) in [
        ("closed_by", moot, 0, "Nobody is waiting for this any more: the session that asked withdrew it. Your answer may change nothing."),
        ("answer", answered, 4, "You had already answered this with SQLite. That can't be changed here, so your new answer wasn't recorded."),
    ] {
        let s = Standin::new();
        typed_koto(&s);
        let printed = "history/sid-solo_000000000001";
        let mut h: Value =
            serde_json::from_slice(&std::fs::read(s.data.join(printed)).unwrap()).unwrap();
        h["open"] = json!(false);
        h[key] = close;
        s.write(printed, h.to_string());
        if code != 0 {
            s.write(
                "fail",
                "decisions answer|invalid_decision|decision 1 is already closed (answered)|id\n",
            );
        }
        let home = harness(&s, Some("typed-later-turn"));
        let out = answer_typed(&s, &home, &["--option", "Postgres"], &ATTENDED);
        assert_eq!(out.status.code(), Some(code), "{out:?}");
        let v = json(&out.stdout);
        let v = v.get("error").unwrap_or(&v);
        assert_eq!(v["earlier_close"]["say"], json!(say), "{v}");
    }
}

#[test]
fn a_typed_answer_is_refused_unless_the_owner_typed_the_latest_turn() {
    // Each of these is refused with exit 9 and code no_person_turn before
    // koto is called at all: not even its version is read, and no answer is
    // written.
    let unattended = [
        ("CLAUDE_CODE_SESSION_ATTENDED", "0"),
        ("CLAUDE_CODE_SESSION_ID", "HID"),
    ];
    let cases: Vec<(&str, Option<&str>, Vec<(&str, &str)>)> = vec![
        ("no variables at all", None, vec![]),
        (
            "attended, a harness id with no record",
            None,
            ATTENDED.to_vec(),
        ),
        (
            "an agent-started turn: a background task's notice soon after a typed turn",
            Some("notify-after-typed"),
            ATTENDED.to_vec(),
        ),
        (
            "another session's message",
            Some("peer-after-typed"),
            ATTENDED.to_vec(),
        ),
        (
            "a hook's continuation",
            Some("hook-after-typed"),
            ATTENDED.to_vec(),
        ),
        (
            "a scheduled wake-up",
            Some("scheduled-wakeup"),
            ATTENDED.to_vec(),
        ),
        (
            "a dispatch brief, the session's first prompt",
            Some("dispatch-brief"),
            ATTENDED.to_vec(),
        ),
        (
            "an unattended run, whose record is read only from the account's home",
            Some("typed-later-turn"),
            unattended.to_vec(),
        ),
        (
            "KOTO_RUN_MODE unattended",
            Some("typed-later-turn"),
            vec![
                ("KOTO_RUN_MODE", "unattended"),
                ("CLAUDE_CODE_SESSION_ID", "HID"),
            ],
        ),
    ];
    for (what, fixture, env) in cases {
        for flag in [&["--option", "Postgres"][..], &["--words"][..]] {
            let s = Standin::new();
            typed_koto(&s);
            let dir = harness(&s, fixture);
            let out = answer_typed(&s, &dir, flag, &env);
            assert_eq!(
                out.status.code(),
                Some(9),
                "{what} {flag:?}: {}",
                String::from_utf8_lossy(&out.stdout)
            );
            let j = json(&out.stdout);
            assert_eq!(j["error"]["code"], json!("no_person_turn"), "{what}");
            assert!(s.log().is_empty(), "{what}: {:?}", s.log());
        }
    }
}

#[test]
fn a_typed_answer_is_refused_in_a_wake_up_niwas_ledger_claims() {
    // A prompt niwa put into the session reads as typed in the record, after
    // the opening turn; niwa's ledger is what shows no person typed it.
    let woke = now_ms() - 60_000;
    let s = Standin::new();
    typed_koto(&s);
    let (dir, state) = woken(&s, woke);
    write_ledger(&state, &dir.hid, woke - 1000);
    let state_s = state.display().to_string();
    let mut env = ATTENDED.to_vec();
    env.push(("NIWA_SESSION_STATE_DIR", state_s.as_str()));
    let out = answer_typed(&s, &dir, &["--words"], &env);
    assert_eq!(
        out.status.code(),
        Some(9),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    assert!(s.log().is_empty(), "{:?}", s.log());

    // With no ledger entry the same turn is the owner's, and koto is asked.
    let s = Standin::new();
    typed_koto(&s);
    let (dir, state) = woken(&s, woke);
    let state_s = state.display().to_string();
    let mut env = ATTENDED.to_vec();
    env.push(("NIWA_SESSION_STATE_DIR", state_s.as_str()));
    let out = answer_typed(&s, &dir, &["--words"], &env);
    assert_eq!(
        out.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    assert_eq!(answers(&s).len(), 1, "{:?}", s.log());
}

#[test]
fn typed_takes_an_option_or_the_owners_words() {
    let s = Standin::new();
    typed_koto(&s);
    let dir = harness(&s, Some("typed-later-turn"));
    let out = answer_typed(&s, &dir, &[], &ATTENDED);
    assert_eq!(
        out.status.code(),
        Some(2),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    assert!(s.log().is_empty(), "{:?}", s.log());
}

#[test]
fn a_koto_that_cannot_record_a_typed_reply_is_refused_naming_it() {
    // koto 0.51.0 and older have no --typed. They are also below shirabe's
    // koto minimum now, so the minimum refuses one first, naming both
    // versions, without asking it anything past its version.
    let s = Standin::new();
    typed_koto(&s);
    s.write("version", "0.51.0");
    let dir = harness(&s, Some("typed-later-turn"));
    let out = answer_typed(&s, &dir, &["--words"], &ATTENDED);
    assert_eq!(
        out.status.code(),
        Some(3),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    let msg = json(&out.stdout)["error"]["message"]
        .as_str()
        .unwrap()
        .to_string();
    assert!(msg.contains("0.51.0") && msg.contains("0.65.0"), "{msg}");
    assert!(
        s.log().iter().all(|l| l.starts_with("version")),
        "{:?}",
        s.log()
    );

    // Any koto at the minimum or after, released or a pre-release, is asked: one whose
    // `decisions answer --help` doesn't list --typed is refused cleanly, with
    // nothing read past the version and the help, and nothing written.
    for version in ["0.65.0", "0.66.0", "0.65.1-dev"] {
        let s = Standin::new();
        typed_koto(&s);
        s.write("version", version);
        std::fs::remove_file(s.data.join("typed-flag")).unwrap();
        let dir = harness(&s, Some("typed-later-turn"));
        let out = answer_typed(&s, &dir, &["--words"], &ATTENDED);
        assert_eq!(
            out.status.code(),
            Some(3),
            "{version}: {}",
            String::from_utf8_lossy(&out.stdout)
        );
        let msg = json(&out.stdout)["error"]["message"]
            .as_str()
            .unwrap()
            .to_string();
        assert!(
            msg.contains("supports --typed (koto#980)"),
            "{version}: {msg}"
        );
        assert_eq!(
            s.log(),
            vec!["version".to_string(), "decisions answer --help".to_string()],
            "{version}"
        );
    }
}

#[test]
fn a_typed_option_pick_is_handed_to_koto_with_the_turn_and_its_digest() {
    let s = Standin::new();
    typed_koto(&s);
    let dir = harness(&s, Some("typed-later-turn"));
    let out = answer_typed(&s, &dir, &["--option", "Postgres"], &ATTENDED);
    assert_eq!(
        out.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    let j = json(&out.stdout);
    let hid = &dir.hid;
    assert_eq!(j["typed"], json!(format!("{hid}/LATER-ID-2")), "{j}");
    assert_eq!(j["reading"], json!("verified"), "{j}");
    let want = format!(
        "decisions answer solo 000000000001 --in manager --by person:owner --typed {hid}/LATER-ID-2 --digest {} --option Postgres",
        digest("LATER-TEXT-39")
    );
    assert_eq!(answers(&s), vec![want], "{:?}", s.log());
}

#[test]
fn the_owners_words_are_read_from_the_turn() {
    let s = Standin::new();
    typed_koto(&s);
    let dir = harness(&s, Some("typed-later-turn"));
    let out = answer_typed(&s, &dir, &["--words"], &ATTENDED);
    assert_eq!(
        out.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    // The words reach koto on its standard input, never in its arguments.
    let want = format!(
        "decisions answer solo 000000000001 --in manager --by person:owner --typed {}/LATER-ID-2 --digest {} --words-file -",
        dir.hid,
        digest("LATER-TEXT-39")
    );
    assert_eq!(answers(&s), vec![want], "{:?}", s.log());
    assert_eq!(
        std::fs::read_to_string(s.data.join("words-stdin")).unwrap(),
        "LATER-TEXT-39"
    );
    assert!(!std::fs::read_to_string(s.data.join("rawlog"))
        .unwrap()
        .contains("LATER-TEXT-39"));
}

#[test]
fn koto_refusing_the_turn_records_nothing_and_keeps_nothing() {
    let s = Standin::new();
    typed_koto(&s);
    s.write(
        "fail",
        "decisions answer|prompt_unverified|the typed-turn evidence fails the 'digest' check: the turn's typed text does not hash to the digest given|typed\n",
    );
    let dir = harness(&s, Some("typed-later-turn"));
    let out = answer_typed(&s, &dir, &["--words"], &ATTENDED);
    assert_ne!(out.status.code(), Some(0));
    let j = json(&out.stdout);
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(
        msg.contains("digest") && msg.contains("still open"),
        "{msg}"
    );
    assert!(j["error"].get("kept").is_none(), "{j}");
    // No answer is kept on this machine for the root to relay.
    let relay = s
        .cmd(&["answer", QUESTION, "--relayed", "--in", "solo"])
        .output()
        .unwrap();
    assert_eq!(
        json(&relay.stdout)["error"]["field"],
        json!("kept"),
        "{}",
        String::from_utf8_lossy(&relay.stdout)
    );
}

#[test]
fn koto_refusing_an_unnamed_question_or_option_says_to_ask_again_naming_both() {
    for (check, why) in [
        ("named", "didn't name the question"),
        ("offered", "didn't name the option picked"),
    ] {
        let s = Standin::new();
        typed_koto(&s);
        s.write(
            "fail",
            &format!("decisions answer|prompt_unverified|the typed-turn evidence fails the '{check}' check: no|typed\n"),
        );
        let dir = harness(&s, Some("typed-later-turn"));
        let out = answer_typed(&s, &dir, &["--option", "Postgres"], &ATTENDED);
        assert_ne!(out.status.code(), Some(0));
        let j = json(&out.stdout);
        let next = j["error"]["next"].as_str().unwrap_or_default();
        assert!(
            next.contains(why) && next.contains("each option's label word for word"),
            "{j}"
        );
        assert!(
            j["error"]["message"].as_str().unwrap().contains(next),
            "{j}"
        );
    }
    // Any other check carries no such hint.
    let s = Standin::new();
    typed_koto(&s);
    s.write(
        "fail",
        "decisions answer|prompt_unverified|the typed-turn evidence fails the 'digest' check: no|typed\n",
    );
    let dir = harness(&s, Some("typed-later-turn"));
    let out = answer_typed(&s, &dir, &["--option", "Postgres"], &ATTENDED);
    assert!(json(&out.stdout)["error"].get("next").is_none());
}

/// A record whose opening turn is a brief an hour ago and whose latest
/// turn, a minute ago, holds `text` with prompt source `source` (none when
/// `None`).
fn later_turn(h: &Home, text: &str, source: Option<&str>) {
    let now = now_ms();
    let turn = |pid: &str, index: u64, at: i64, text: &str, source: Option<&str>| {
        let mut e = json!({"type":"user","promptId":pid,"turnPromptId":pid,"isSidechain":false,
               "origin":{"kind":"human"},"turnOrigin":"human",
               "timestamp":stamp(at),"sessionId":h.hid,"message":{"role":"user","content":text},
               "turnPosition":{"promptIndex":index,"turnIndex":index}});
        if let Some(s) = source {
            e["promptSource"] = json!(s);
        }
        e.to_string()
    };
    std::fs::write(
        h.record(),
        format!(
            "{}\n{}\n",
            turn("brief", 1, now - 60 * 60_000, "the brief", Some("typed")),
            turn("reply", 2, now - 60_000, text, source)
        ),
    )
    .unwrap();
}

#[test]
fn a_reply_typed_while_a_turn_ran_or_from_a_suggestion_is_the_owners() {
    // koto and the question guard read a queued prompt, an accepted
    // suggestion and an entry with no prompt source as typed by the person;
    // so does the typed answer.
    for source in [Some("queued"), Some("suggestion_accepted"), None] {
        let s = Standin::new();
        typed_koto(&s);
        let h = harness(&s, None);
        later_turn(&h, "go with postgres", source);
        let out = answer_typed(&s, &h, &["--words"], &ATTENDED);
        assert_eq!(
            out.status.code(),
            Some(0),
            "{source:?}: {}",
            String::from_utf8_lossy(&out.stdout)
        );
        let want = format!(
            "decisions answer solo 000000000001 --in manager --by person:owner --typed {}/reply --digest {} --words-file -",
            h.hid,
            digest("go with postgres")
        );
        assert_eq!(answers(&s), vec![want], "{source:?}: {:?}", s.log());
        assert_eq!(
            std::fs::read_to_string(s.data.join("words-stdin")).unwrap(),
            "go with postgres",
            "{source:?}"
        );
    }
}

/// A message the session's host passed in counts as the owner's where the host
/// states that a person sent it, attended or not, whether or not the host also
/// shows question prompts.
#[test]
fn a_reply_the_host_states_a_person_sent_is_the_owners() {
    let unattended = ("CLAUDE_CODE_SESSION_ATTENDED", "0");
    let session = ("CLAUDE_CODE_SESSION_ID", "HID");
    let host = ("SHIRABE_QUESTION_HOST", "HID");
    for env in [
        vec![unattended, session],
        vec![unattended, session, host],
        vec![("KOTO_RUN_MODE", "unattended"), session],
        ATTENDED.to_vec(),
    ] {
        let s = Standin::new();
        typed_koto(&s);
        let h = harness(&s, None);
        later_turn(&h, "go with postgres", Some("sdk"));
        let out = answer_typed(&s, &h, &["--words"], &env);
        assert_eq!(
            out.status.code(),
            Some(0),
            "{env:?}: {}",
            String::from_utf8_lossy(&out.stdout)
        );
        let want = format!(
            "decisions answer solo 000000000001 --in manager --by person:owner --typed {}/reply --digest {} --words-file -",
            h.hid,
            digest("go with postgres")
        );
        assert_eq!(answers(&s), vec![want], "{env:?}: {:?}", s.log());

        // Without the statement it isn't, whatever the host shows.
        let s = Standin::new();
        typed_koto(&s);
        let h = harness(&s, None);
        later_turn(&h, "go with postgres", Some("sdk"));
        let text = std::fs::read_to_string(h.record()).unwrap();
        let (brief, later) = text.trim_end().split_once('\n').unwrap();
        let mut later: Value = serde_json::from_str(later).unwrap();
        later.as_object_mut().unwrap().remove("origin");
        later["turnOrigin"] = json!("sdk");
        std::fs::write(h.record(), format!("{brief}\n{later}\n")).unwrap();
        let out = answer_typed(&s, &h, &["--words"], &env);
        assert_eq!(out.status.code(), Some(9), "{env:?}");
        assert!(s.log().is_empty(), "{env:?}: {:?}", s.log());
    }
}

#[test]
fn a_reply_from_a_source_no_person_entered_is_refused() {
    let s = Standin::new();
    typed_koto(&s);
    let h = harness(&s, None);
    later_turn(&h, "go with postgres", Some("system"));
    let out = answer_typed(&s, &h, &["--option", "Postgres"], &ATTENDED);
    assert_eq!(
        out.status.code(),
        Some(9),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    assert!(s.log().is_empty(), "{:?}", s.log());
}

#[test]
fn a_secret_shaped_reply_is_refused_before_koto_records_it() {
    let secret = format!("postgres, and the token is ghp_{}", "z".repeat(30));
    for flag in [&["--option", "Postgres"][..], &["--words"][..]] {
        let s = Standin::new();
        typed_koto(&s);
        let h = harness(&s, None);
        later_turn(&h, &secret, Some("typed"));
        let out = answer_typed(&s, &h, flag, &ATTENDED);
        assert_ne!(out.status.code(), Some(0), "{flag:?}");
        let j = json(&out.stdout);
        assert_eq!(j["error"]["field"], json!("reply"), "{flag:?}: {j}");
        assert_eq!(j["error"]["cause_kind"], json!("refused"), "{flag:?}: {j}");
        assert!(answers(&s).is_empty(), "{flag:?}: {:?}", s.log());
        let all = format!(
            "{}{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
        assert!(!all.contains("ghp_"), "{flag:?}: the refusal echoed it");
    }
}

/// The printed retry names the turn the reply was typed in, so it records
/// that reply in that turn and nothing in any other.
#[test]
fn a_typed_replys_retry_records_only_the_reply_of_its_own_turn() {
    const LATER: &str = "what about sqlite";
    let runs = [
        ("--option", None),
        ("--option", Some("human")),
        ("--words", Some("human")),
        ("--option", Some("task_notification")),
    ];
    for (how, next) in runs {
        let s = Standin::new();
        typed_koto(&s);
        let h = harness(&s, None);
        later_turn(&h, "go with postgres", Some("typed"));
        let flags = match how {
            "--option" => vec!["--option", "Postgres"],
            _ => vec!["--words"],
        };
        s.write("sleep", "decisions history\n");
        let mut env = ATTENDED.to_vec();
        env.push(("SHIRABE_KOTO_CALL_TIMEOUT", "2"));
        let out = answer_typed(&s, &h, &flags, &env);
        assert_eq!(out.status.code(), Some(10), "{out:?}");
        let e = json(&out.stdout)["error"].clone();
        let record = std::fs::read_to_string(h.record()).unwrap();
        let reply: Value = serde_json::from_str(record.lines().last().unwrap()).unwrap();
        let typed_at = &reply["timestamp"].as_str().unwrap()[..19];
        assert_eq!(e["picked_at"], json!(format!("{typed_at}Z")), "{e}");
        let chosen = (how == "--option").then(|| json!("Postgres"));
        assert_eq!(e.get("chosen"), chosen.as_ref(), "{e}");
        let retry: Vec<&str> = e["retry"]
            .as_array()
            .unwrap()
            .iter()
            .map(|w| w.as_str().unwrap())
            .collect();
        assert!(
            retry.windows(2).any(|w| w == ["--typed-turn", "reply"]),
            "{e}"
        );
        s.write("sleep", "");

        if let Some(by) = next {
            let mut later = reply.clone();
            for k in ["promptId", "turnPromptId"] {
                later[k] = json!("next");
            }
            later["turnPosition"] = json!({"promptIndex": 3, "turnIndex": 3});
            later["timestamp"] = json!(stamp(now_ms()));
            later["message"]["content"] = json!(LATER);
            if by != "human" {
                later["turnOrigin"] = json!(by);
                later["origin"] = json!({"kind": "task-notification"});
                later["promptSource"] = json!("system");
            }
            std::fs::write(h.record(), format!("{record}{later}\n")).unwrap();
        }
        let before = s.log().len();
        let mut again = s.cmd(&retry[2..]);
        again
            .env_remove("CLAUDE_CONFIG_DIR")
            .env("KOTO_TEST_ACCOUNT_HOME", &h.account)
            .env("SHIRABE_PRE_ACTION_HOOK", "off")
            .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
            .env("CLAUDE_CODE_SESSION_ID", &h.hid);
        let out = again.output().unwrap();
        let said = String::from_utf8_lossy(&out.stdout).to_string();
        if next.is_none() {
            assert_eq!(out.status.code(), Some(0), "{said}");
            let calls = answers(&s);
            assert_eq!(calls.len(), 1, "{calls:?}");
            assert!(calls[0].contains(&digest("go with postgres")), "{calls:?}");
            continue;
        }
        assert_eq!(out.status.code(), Some(1), "{how} {next:?}: {said}");
        let e = json(&out.stdout)["error"].clone();
        assert_eq!(e["field"], json!("turn"), "{e}");
        assert_eq!(e["cause_kind"], json!("refused"), "{e}");
        assert_eq!(e["identity"], json!(QUESTION), "{e}");
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("typed in another turn"), "{msg}");
        assert!(msg.contains("has to be asked again"), "{msg}");
        assert!(!said.contains(LATER), "{said}");
        assert!(answers(&s).is_empty(), "{:?}", s.log());
        assert!(!s.data.join("words-stdin").exists());
        assert!(
            !s.log()[before..].iter().any(|l| l.starts_with("decisions")),
            "{:?}",
            s.log()
        );
    }
}

/// A pick can be recorded in a later turn; a typed reply can't, and both
/// messages for one that wasn't recorded say so.
#[test]
fn a_typed_reply_that_isnt_recorded_is_said_to_work_only_in_its_turn() {
    let told = |file: &str, line: &str, code: i32| {
        let s = Standin::new();
        typed_koto(&s);
        let h = harness(&s, Some("typed-later-turn"));
        s.write(file, line);
        let out = answer_typed(&s, &h, &["--option", "Postgres"], &ATTENDED);
        let j = json(&out.stdout);
        assert_eq!(out.status.code(), Some(code), "{j}");
        assert!(answers(&s).is_empty(), "{:?}", s.log());
        j["error"]["message"].as_str().unwrap().to_string()
    };
    let owed = told("sleep", "decisions history\n", 10);
    assert!(owed.contains("It works only in this turn"), "{owed}");
    assert!(!owed.contains("later turn too"), "{owed}");
    let unknown = told("fail", "owner trust|store_locked|the store is locked\n", 1);
    assert!(unknown.contains("has to be asked again"), "{unknown}");
    assert!(!unknown.contains("A later turn is fine"), "{unknown}");
}

/// The same refusal for a pick carries the command to run again; a typed
/// reply's never does, since no later run could record it.
#[test]
fn a_typed_replys_key_refusal_carries_no_retry() {
    let s = Standin::new();
    typed_koto(&s);
    let h = harness(&s, Some("typed-later-turn"));
    s.write("fail", "owner trust|store_locked|the store is locked\n");
    let out = answer_typed(&s, &h, &["--option", "Postgres"], &ATTENDED);
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(out.status.code(), Some(1), "{e}");
    assert_eq!(e["field"], json!("key"), "{e}");
    for field in ["owed", "retry", "retry_command"] {
        assert!(e.get(field).is_none(), "{field}: {e}");
    }
}

#[test]
fn a_record_koto_cannot_find_is_refused_before_koto_is_asked() {
    // With CLAUDE_CONFIG_DIR set the harness keeps its record where koto
    // doesn't read it; two records for the session are one too many for
    // koto. Neither reaches koto.
    let s = Standin::new();
    typed_koto(&s);
    let h = harness(&s, Some("typed-later-turn"));
    let mut env = ATTENDED.to_vec();
    let dir = s.root.join("claude");
    let dir_s = dir.display().to_string();
    env.push(("CLAUDE_CONFIG_DIR", dir_s.as_str()));
    let out = answer_typed(&s, &h, &["--words"], &env);
    assert_eq!(
        out.status.code(),
        Some(9),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    assert!(s.log().is_empty(), "{:?}", s.log());

    let s = Standin::new();
    typed_koto(&s);
    let h = harness(&s, Some("typed-later-turn"));
    let twin = harness(&s, None);
    std::fs::copy(h.record(), twin.dir.join(format!("{}.jsonl", h.hid))).unwrap();
    let out = answer_typed(&s, &h, &["--words"], &ATTENDED);
    assert_eq!(
        out.status.code(),
        Some(9),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    assert!(s.log().is_empty(), "{:?}", s.log());
}

#[test]
fn a_typed_reply_whose_flag_check_ran_out_of_time_is_owed_with_a_retry_that_records_it() {
    // A slow `decisions answer --help` says nothing about --typed, so koto
    // isn't reported as too old: the reply can be given in this turn only.
    let s = Standin::new();
    typed_koto(&s);
    s.write("slow-help", "2");
    let h = harness(&s, Some("typed-later-turn"));
    let mut env = ATTENDED.to_vec();
    env.push(("SHIRABE_KOTO_CALL_TIMEOUT", "1"));
    let out = answer_typed(&s, &h, &["--words"], &env);
    let j = json(&out.stdout);
    assert_eq!(out.status.code(), Some(10), "{j}");
    let retry = j["error"]["retry_command"].as_str().unwrap();
    assert!(
        retry.contains("--typed") && retry.contains("--call-timeout 3"),
        "{j}"
    );
    assert!(answers(&s).is_empty(), "{:?}", s.log());

    // The limit the retry carries is long enough for the same slow koto.
    let again = answer_typed(&s, &h, &["--words", "--call-timeout", "3"], &ATTENDED);
    assert!(
        again.status.success(),
        "{}",
        String::from_utf8_lossy(&again.stdout)
    );
    assert_eq!(answers(&s).len(), 1);
}

#[test]
fn a_test_account_home_naming_no_usable_directory_is_ignored() {
    // Debug builds read KOTO_TEST_ACCOUNT_HOME only when it names an
    // existing absolute directory; otherwise the user database's home, never
    // $HOME, so the record under the stand-in home is not found.
    let s = Standin::new();
    typed_koto(&s);
    let h = harness(&s, Some("typed-later-turn"));
    let file = s.root.join("not-a-dir");
    std::fs::write(&file, "x").unwrap();
    let missing = s.root.join("missing").display().to_string();
    let file = file.display().to_string();
    let home = h.account.display().to_string();
    for value in [missing.as_str(), file.as_str(), "account", ""] {
        let mut c = s.cmd(&["answer", QUESTION, "--in", "manager", "--typed", "--words"]);
        c.env_remove("CLAUDE_CONFIG_DIR")
            .env("SHIRABE_PRE_ACTION_HOOK", "off")
            .env("HOME", &home)
            .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
            .env("CLAUDE_CODE_SESSION_ID", &h.hid)
            .env("KOTO_TEST_ACCOUNT_HOME", value);
        let out = c.output().unwrap();
        assert_eq!(
            out.status.code(),
            Some(9),
            "{value:?}: {}",
            String::from_utf8_lossy(&out.stdout)
        );
        assert!(answers(&s).is_empty(), "{value:?}: {:?}", s.log());
    }
}

/// With no `--call`, `answer` finds the prompt by the words of the stored
/// content, so this fails when the content can't be read. The other way to find
/// it is by koto's prompt header, so the call's header here matches none.
#[test]
fn a_prompt_for_a_question_that_says_what_it_asks_for_is_found_by_its_words() {
    let of = |stored: &[u8]| {
        let s = Standin::new();
        typed_koto(&s);
        s.attach_content(QUESTION, stored);
        let h = harness(&s, None);
        let shown: Value = serde_json::from_slice(stored).unwrap();
        let call = json!({"type": "assistant", "message": {"content": [{
            "type": "tool_use", "id": "toolu_1", "name": "AskUserQuestion",
            "input": {"questions": [{
                "header": "#shown",
                "question": shown["question"],
                "options": shown["options"],
            }]},
        }]}});
        let text = shown["question"].as_str().unwrap();
        let result = json!({"type": "user", "promptId": "P1",
            "toolUseResult": {"questions": [], "answers": { text: "Postgres" }},
            "message": {"content": [{"type": "tool_result", "tool_use_id": "toolu_1",
                                     "content": "answered"}]}});
        std::fs::write(h.record(), format!("{call}\n{result}\n")).unwrap();
        let out = s
            .cmd(&["answer", QUESTION, "--in", "manager"])
            .env_remove("CLAUDE_CONFIG_DIR")
            .env("KOTO_TEST_ACCOUNT_HOME", &h.account)
            .env("CLAUDE_CODE_SESSION_ID", &h.hid)
            .output()
            .unwrap();
        let stdout = String::from_utf8(out.stdout).unwrap();
        assert_eq!(out.status.code(), Some(0), "{stdout}");
        // The harness session's name is the test's own, new each time.
        (
            stdout.replace(&h.hid, "HID"),
            answers(&s).join("\n").replace(&h.hid, "HID"),
        )
    };
    let plain = stored_of(&good());
    let want = of(&plain);
    assert!(want.1.contains("toolu_1"), "{}", want.1);
    assert_eq!(of(&stored_with(&plain, &DECLARED_KEYS)), want);
    assert_eq!(of(&stored_with(&plain, &LATER_KEYS)), want);
}
