//! `shirabe question answer --typed`: the owner's reply typed in the session
//! recorded as their answer, against the koto stand-in.
//!
//! The answer is written only from a turn the owner typed, the test an
//! adoption passes (`session::no_owner_typed_turn`): every other turn is
//! refused with exit 9 before koto is called at all. In a typed turn the
//! command hands koto the turn's pointer, the digest of its text and the
//! option or the owner's words, and koto checks them against the record.
//! What real koto decides is in scripts/question-commands_test.sh.

mod guard_records;
mod question_support;

use std::path::{Path, PathBuf};

use guard_records::{now_ms, stamp};
use question_support::{good, json, stored_of, Standin};
use serde_json::json;
use sha2::{Digest, Sha256};

const HID: &str = "harness-one";
const QUESTION: &str = "sid-solo/000000000001";

fn guard_fixture(name: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../hooks/testdata/question-guard")
        .join(format!("{name}.record.jsonl"))
}

/// A harness directory under the stand-in's root holding `fixture` as the
/// record of harness session `HID`, or no record at all.
fn harness(s: &Standin, fixture: Option<&str>) -> PathBuf {
    let dir = s.root.join("claude");
    let proj = dir.join("projects").join("p");
    std::fs::create_dir_all(&proj).unwrap();
    if let Some(f) = fixture {
        guard_records::place_record(&guard_fixture(f), &proj.join(format!("{HID}.jsonl")));
    }
    dir
}

const ATTENDED: [(&str, &str); 2] = [
    ("CLAUDE_CODE_SESSION_ATTENDED", "1"),
    ("CLAUDE_CODE_SESSION_ID", HID),
];

fn answer_typed(
    s: &Standin,
    dir: &Path,
    flag: &[&str],
    env: &[(&str, &str)],
) -> std::process::Output {
    let mut args = vec!["answer", QUESTION, "--in", "manager", "--typed"];
    args.extend_from_slice(flag);
    let mut c = s.cmd(&args);
    c.env("CLAUDE_CONFIG_DIR", dir)
        .env("SHIRABE_PRE_ACTION_HOOK", "off");
    for (k, v) in env {
        c.env(k, v);
    }
    c.output().unwrap()
}

/// A koto that records a typed reply, the question served, and an answer
/// that reads back as verified.
fn typed_koto(s: &Standin) {
    s.write("version", "0.51.1");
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
/// whose session-state directory holds the ledger for `HID`.
fn woken(s: &Standin, woke_ms: i64) -> (PathBuf, PathBuf) {
    let dir = harness(s, None);
    let turn = |pid: &str, index: u64, at: &str, text: &str| {
        json!({"type":"user","promptId":pid,"turnPromptId":pid,"isSidechain":false,
               "origin":{"kind":"human"},"promptSource":"typed","turnOrigin":"human",
               "timestamp":at,"sessionId":HID,"message":{"role":"user","content":text},
               "turnPosition":{"promptIndex":index,"turnIndex":index}})
        .to_string()
    };
    std::fs::write(
        dir.join("projects/p").join(format!("{HID}.jsonl")),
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

fn write_ledger(state: &Path, at_ms: i64) {
    use std::os::unix::fs::PermissionsExt;
    let p = state.join(format!("{HID}.json"));
    let body = json!({"schema":"niwa.session-state/v1","session_id":HID,
           "ledger":[{"at":stamp(at_ms),"kind":"observe",
                      "by":{"watcher":{"pid":1,"host":"h","start":stamp(at_ms - 60_000)},
                            "armed_by_user":"u"}}]});
    std::fs::write(&p, body.to_string()).unwrap();
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600)).unwrap();
}

#[test]
fn a_typed_answer_is_refused_unless_the_owner_typed_the_latest_turn() {
    // Each of these is refused with exit 9 and code no_person_turn before
    // koto is called at all: not even its version is read, and no answer is
    // written.
    let unattended = [
        ("CLAUDE_CODE_SESSION_ATTENDED", "0"),
        ("CLAUDE_CODE_SESSION_ID", HID),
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
                ("CLAUDE_CODE_SESSION_ID", HID),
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
    write_ledger(&state, woke - 1000);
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
    // koto 0.51.0 and older have no --typed: refused without asking it.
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
    assert!(
        msg.contains("0.51.0") && msg.contains("supports --typed (koto#980)"),
        "{msg}"
    );
    assert!(
        s.log().iter().all(|l| l.starts_with("version")),
        "{:?}",
        s.log()
    );

    // Any koto after 0.51.0, released or a pre-release, is asked: one whose
    // `decisions answer --help` doesn't list --typed is refused cleanly, with
    // nothing read past the version and the help, and nothing written.
    for version in ["0.51.1", "0.60.0", "0.51.1-dev"] {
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
    assert_eq!(j["typed"], json!(format!("{HID}/LATER-ID-2")), "{j}");
    assert_eq!(j["reading"], json!("verified"), "{j}");
    let want = format!(
        "decisions answer solo 000000000001 --in manager --by person:owner --typed {HID}/LATER-ID-2 --digest {} --option Postgres",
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
    let want = format!(
        "decisions answer solo 000000000001 --in manager --by person:owner --typed {HID}/LATER-ID-2 --digest {} --words LATER-TEXT-39",
        digest("LATER-TEXT-39")
    );
    assert_eq!(answers(&s), vec![want], "{:?}", s.log());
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
