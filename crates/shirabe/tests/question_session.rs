//! Where a `shirabe question` command records when `--in` is left off, and
//! the turn and run-mode check on the commands that print prompt input.
//!
//! The harness session ids here are made up and not UUID-shaped.

mod guard_records;
mod question_support;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use question_support::{good, header, item, json, stored_of, Broken, Standin};
use serde_json::{json, Value};

const HID: &str = "harness-one";

fn listed_anchor(s: &Standin) {
    s.write(
        "session-list.json",
        json!([
            {"id": format!("anchor-{HID}"), "kind": "anchor", "session_id": "sid-a", "execution_dir": "/x"},
            {"id": "anchor-other-harness", "kind": "anchor", "session_id": "sid-b", "execution_dir": "/x"},
            {"id": "solo", "kind": null, "session_id": "sid-solo", "execution_dir": "/x"},
        ])
        .to_string(),
    );
}

fn holds(s: &Standin, sessions: &[&str]) {
    let anchor = format!("anchor-{HID}");
    let mut members =
        vec![json!({"name": anchor, "kind": "anchor", "alive": true, "joined_by": []})];
    for m in sessions {
        members.push(json!({
            "name": m, "kind": "koto_session", "alive": true,
            "joined_by": [{"holder": m, "target": anchor, "via": "held-by link"}],
        }));
    }
    // A dead session and one linked another way never count.
    members.push(json!({
        "name": "gone", "kind": "koto_session", "alive": false,
        "joined_by": [{"holder": "gone", "target": anchor, "via": "held-by link"}],
    }));
    members.push(json!({
        "name": "child", "kind": "koto_session", "alive": true,
        "joined_by": [{"holder": "child", "target": "worker", "via": "dispatch"}],
    }));
    s.write(
        &format!("hierarchy/{anchor}"),
        json!({"v": 1, "root": anchor, "members": members}).to_string(),
    );
}

fn attempt(s: &Standin, extra: &[&str]) -> assert_cmd::Command {
    let mut args = vec!["attempt", "--what", "cache store", "--result", "undecided"];
    args.extend_from_slice(extra);
    let mut c = s.cmd(&args);
    c.env("CLAUDE_CODE_SESSION_ID", HID);
    c
}

fn recorded_in(s: &Standin) -> String {
    let w = s.writes();
    let rec: Vec<&String> = w
        .iter()
        .filter(|l| l.starts_with("decisions record"))
        .collect();
    assert_eq!(rec.len(), 1, "{w:?}");
    rec[0].split_whitespace().nth(2).unwrap().to_string()
}

#[test]
fn one_driven_session_is_where_a_command_with_no_in_records() {
    let s = Standin::new();
    listed_anchor(&s);
    holds(&s, &["worker"]);
    let out = attempt(&s, &[]).assert().success().get_output().clone();
    let j = json(&out.stdout);
    assert_eq!(recorded_in(&s), "worker");
    assert_eq!(j["recorded_in"], json!("worker"));
    assert_eq!(j["resolved"], json!("driven"));
    assert!(!s.writes().iter().any(|l| l.starts_with("session anchor")));
}

#[test]
fn an_explicit_in_always_wins() {
    let s = Standin::new();
    listed_anchor(&s);
    holds(&s, &["worker"]);
    let out = attempt(&s, &["--in", "solo"])
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(recorded_in(&s), "solo");
    assert!(j.get("recorded_in").is_none(), "{j}");
    assert!(
        !s.log().iter().any(|l| l.starts_with("session ")),
        "{:?}",
        s.log()
    );
}

#[test]
fn several_driven_sessions_record_in_the_anchor_and_say_so() {
    let s = Standin::new();
    listed_anchor(&s);
    holds(&s, &["worker", "reviewer"]);
    let out = attempt(&s, &[]).assert().success().get_output().clone();
    let j = json(&out.stdout);
    let anchor = format!("anchor-{HID}");
    assert_eq!(recorded_in(&s), anchor);
    assert_eq!(j["recorded_in"], json!(anchor));
    assert_eq!(j["resolved"], json!("anchor"));
}

#[test]
fn no_session_at_all_opens_the_anchor_once_and_reuses_it() {
    let s = Standin::new();
    attempt(&s, &[]).assert().success();
    let anchor = format!("anchor-{HID}");
    assert_eq!(recorded_in(&s), anchor);
    let opens: Vec<String> = s
        .rawlog()
        .into_iter()
        .filter(|l| l.starts_with("session anchor open"))
        .collect();
    assert_eq!(
        opens,
        vec![format!(
            "session anchor open --harness-session={HID} --source=other"
        )]
    );
    // A second command in the same harness session: koto continues the anchor.
    attempt(&s, &[]).assert().success();
    assert!(s.data.join("anchors").join(&anchor).is_file());
    assert_eq!(
        std::fs::read_dir(s.data.join("anchors")).unwrap().count(),
        1
    );
}

#[test]
fn koto_anchor_is_not_consulted_and_the_listing_decides() {
    let s = Standin::new();
    listed_anchor(&s);
    holds(&s, &["worker"]);
    // KOTO_ANCHOR names another harness session's anchor: ignored, and this
    // harness session's anchor is found in the listing instead.
    let out = attempt(&s, &[])
        .env("KOTO_ANCHOR", "anchor-other-harness")
        .assert()
        .success()
        .get_output()
        .clone();
    assert_eq!(json(&out.stdout)["recorded_in"], json!("worker"));
    // KOTO_ANCHOR naming a successor the store does not list is stale: the
    // listed anchor is used, and the named one is never read.
    let s = Standin::new();
    listed_anchor(&s);
    holds(&s, &["worker"]);
    let succ = format!("anchor-{HID}-s2");
    let out = attempt(&s, &[])
        .env("KOTO_ANCHOR", &succ)
        .assert()
        .success()
        .get_output()
        .clone();
    assert_eq!(json(&out.stdout)["recorded_in"], json!("worker"));
    assert!(
        !s.log()
            .iter()
            .any(|l| l == &format!("session hierarchy {succ} --json")),
        "{:?}",
        s.log()
    );
    // KOTO_ANCHOR naming the anchor a listed successor replaced: the
    // successor is used.
    let s = Standin::new();
    let anchor = format!("anchor-{HID}");
    s.write(
        "session-list.json",
        json!([
            {"id": anchor, "kind": "anchor", "session_id": "sid-a", "execution_dir": "/x"},
            {"id": succ, "kind": "anchor", "session_id": "sid-a2", "execution_dir": "/x"},
        ])
        .to_string(),
    );
    s.write(
        &format!("hierarchy/{succ}"),
        json!({"v": 1, "root": succ, "members": []}).to_string(),
    );
    attempt(&s, &[])
        .env("KOTO_ANCHOR", &anchor)
        .assert()
        .success();
    assert!(
        s.log()
            .iter()
            .any(|l| l == &format!("session hierarchy {succ} --json")),
        "{:?}",
        s.log()
    );
    assert!(
        !s.log()
            .iter()
            .any(|l| l == &format!("session hierarchy {anchor} --json")),
        "{:?}",
        s.log()
    );
}

#[test]
fn a_write_with_no_in_and_no_harness_session_is_a_usage_error() {
    let s = Standin::new();
    s.cmd(&["attempt", "--what", "x", "--result", "undecided"])
        .assert()
        .code(2);
    assert!(s.writes().is_empty());
}

#[test]
fn a_read_with_no_in_opens_nothing() {
    // No harness session: nothing scopes the listing, so pending fails
    // naming --in, reads no tree and touches no session command.
    let s = Standin::new();
    s.fleet_koto();
    let out = s.cmd(&["pending"]).assert().code(1).get_output().clone();
    let p = json(&out.stdout);
    assert_eq!(p["error"]["field"], json!("in"), "{p}");
    assert!(!s.log().iter().any(|l| l.starts_with("decisions open")));
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    // A harness session with no anchor yet: still nothing opened.
    let s = Standin::new();
    s.fleet_koto();
    s.cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .failure();
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    s.cmd(&["provisional"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .code(2);
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

/// The combined read calls `pending` made, exactly as given.
fn open_calls(s: &Standin) -> Vec<String> {
    s.rawlog()
        .into_iter()
        .filter(|l| l.starts_with("decisions open"))
        .collect()
}

#[test]
fn pending_with_no_in_reads_from_the_driven_sessions_anchor() {
    let s = Standin::new();
    s.fleet_koto();
    listed_anchor(&s);
    holds(&s, &["worker"]);
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["in"], json!("worker"));
    assert_eq!(p["resolved"], json!("driven"));
    assert_eq!(p["at"], json!(format!("anchor-{HID}")), "{p}");
    assert_eq!(
        open_calls(&s),
        vec![format!(
            "decisions open --person=owner --at=anchor-{HID} --format=v1"
        )]
    );
    assert!(s.writes().is_empty());
}

/// A harness session that drove a workflow, with one question open at that
/// workflow and one addressed to the harness session's own anchor, served
/// by the combined read from the anchor only.
fn driven_with_anchor_question(s: &Standin) -> (String, String) {
    s.fleet_koto();
    listed_anchor(s);
    holds(s, &["worker"]);
    let anchor = format!("anchor-{HID}");
    let below = s.serve("intern", "000000000003", &stored_of(&good()), "");
    let mine = s.serve("director", "000000000004", &stored_of(&good()), "");
    s.fleet(
        Some(&anchor),
        &[
            item(&below, "intern", "this-host", "session:worker"),
            item(&mine, "director", "this-host", &format!("anchor:{anchor}")),
        ],
        &[],
    );
    (below, mine)
}

#[test]
fn pending_from_a_driven_session_reads_its_anchor_once_and_lists_what_waits_there() {
    let s = Standin::new();
    let (below, mine) = driven_with_anchor_question(&s);
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    let anchor = format!("anchor-{HID}");
    assert_eq!(p["in"], json!("worker"));
    assert_eq!(p["at"], json!(anchor), "{p}");
    assert_eq!(p["resolved"], json!("driven"));
    assert_eq!(p["anchor"], json!(anchor), "{p}");
    assert_eq!(
        open_calls(&s),
        vec![format!(
            "decisions open --person=owner --at={anchor} --format=v1"
        )]
    );
    let listed: Vec<&str> = p["questions"]
        .as_array()
        .unwrap()
        .iter()
        .map(|q| q["identity"].as_str().unwrap())
        .collect();
    assert!(
        listed.contains(&mine.as_str()),
        "the question addressed to the session's own anchor is not listed: {p}"
    );
    assert!(listed.contains(&below.as_str()), "{p}");
    assert_eq!(listed.len(), 2, "each question once: {p}");
    // What waits on the anchor, and on the session, was passed up to it.
    let passed_up = &p["groups"][1];
    assert_eq!(passed_up["name"], json!("passed_up"));
    assert_eq!(passed_up["waiting_on"], json!("session:worker"));
    let up = passed_up["items"].as_array().unwrap();
    assert!(up.contains(&json!(mine)), "{p}");
    assert!(up.contains(&json!(below)), "{p}");
    assert_eq!(p["groups"][2]["empty"], json!(true), "{p}");
    assert_eq!(p["listing"], json!("complete"), "{p}");
    assert!(s.writes().is_empty());
}

#[test]
fn a_driven_run_an_earlier_session_ticked_is_listed_from_that_sessions_anchor_too() {
    // koto links the run to the anchor of each harness session that ticked
    // it. What the earlier one dispatched, and what waits on its anchor,
    // hangs off that anchor alone.
    let s = Standin::new();
    let (below, mine) = driven_with_anchor_question(&s);
    let anchor = format!("anchor-{HID}");
    let link = |a: &str| json!({"holder": "worker", "target": a, "via": "held-by link"});
    s.write(
        "hierarchy/worker",
        json!({"v": 1, "root": "worker", "members": [
            {"name": "worker", "kind": "koto_session", "alive": true,
             "joined_by": [link(&anchor), link("anchor-earlier")]},
            {"name": anchor, "kind": "anchor", "alive": true, "joined_by": [link(&anchor)]},
            {"name": "anchor-earlier", "kind": "anchor", "alive": false,
             "joined_by": [link("anchor-earlier")]},
        ]})
        .to_string(),
    );
    let old = s.serve("elder", "000000000005", &stored_of(&good()), "");
    s.fleet(
        Some("anchor-earlier"),
        &[item(&old, "elder", "this-host", "anchor:anchor-earlier")],
        &[],
    );
    let list = || {
        json(
            &s.cmd(&["pending"])
                .env("CLAUDE_CODE_SESSION_ID", HID)
                .assert()
                .success()
                .get_output()
                .stdout,
        )
    };
    let p = list();
    assert_eq!(p["resolved"], json!("driven"), "{p}");
    assert_eq!(p["at"], json!(anchor), "{p}");
    assert_eq!(p["also_at"], json!(["anchor-earlier"]), "{p}");
    assert_eq!(p["listing"], json!("complete"), "{p}");
    let mut listed: Vec<&str> = p["questions"]
        .as_array()
        .unwrap()
        .iter()
        .map(|q| q["identity"].as_str().unwrap())
        .collect();
    listed.sort();
    let mut all = vec![below.as_str(), mine.as_str(), old.as_str()];
    all.sort();
    assert_eq!(listed, all, "{p}");
    // What waits on the earlier anchor waits on this session.
    let up = p["groups"][1]["items"].as_array().unwrap();
    assert!(up.contains(&json!(old)), "{p}");

    // The earlier anchor's tree not read: said, never left out in silence.
    s.write(
        "fail",
        "decisions open --person owner --at anchor-earlier\n",
    );
    let p = list();
    assert_eq!(p["listing"], json!("partial"), "{p}");
    let part = p["tree_unread"][0]["part"].as_str().unwrap();
    assert!(part.contains("anchor-earlier"), "{p}");
}

#[test]
fn pending_with_an_explicit_at_reads_there_not_at_the_anchor() {
    let s = Standin::new();
    driven_with_anchor_question(&s);
    let out = s
        .cmd(&["pending", "--at", "worker"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["at"], json!("worker"), "{p}");
    assert_eq!(
        open_calls(&s),
        vec!["decisions open --person=owner --at=worker --format=v1".to_string()]
    );
}

#[test]
fn pending_from_the_anchor_itself_reads_it_once() {
    let s = Standin::new();
    s.fleet_koto();
    listed_anchor(&s);
    holds(&s, &[]);
    let out = s
        .cmd(&["pending"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["resolved"], json!("anchor"));
    assert_eq!(p["anchor"], json!(null), "{p}");
    assert_eq!(
        open_calls(&s),
        vec![format!(
            "decisions open --person=owner --at=anchor-{HID} --format=v1"
        )]
    );
}

// ---------------------------------------------------------------------------
// The turn and the run mode

fn guard_fixture(name: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../hooks/testdata/question-guard")
        .join(format!("{name}.record.jsonl"))
}

/// A harness directory under the stand-in's root holding `fixture` as the
/// record of harness session `HID`.
fn harness(s: &Standin, fixture: &str) -> PathBuf {
    let dir = s.root.join("claude");
    let proj = dir.join("projects").join("p");
    std::fs::create_dir_all(&proj).unwrap();
    guard_records::place_record(&guard_fixture(fixture), &proj.join(format!("{HID}.jsonl")));
    dir
}

#[test]
fn render_asks_an_unattended_session_only_in_a_turn_a_person_typed() {
    // A background session reads as unattended for its whole life, even
    // while a person types into it. Render prints the prompt only where
    // `answer` would record the pick as the person's: a later turn the person
    // typed, in the record `answer` reads. A turn no person typed doesn't, even
    // soon after the person typed and though the guard would let a prompt open
    // there (`guard_ok`), since no answer given in it is the person's.
    //
    // Here the record sits under CLAUDE_CONFIG_DIR, where the guard finds it
    // but `answer` doesn't look, so `answer` records nothing in any of these
    // turns and render asks in none of them, a typed later turn included. The
    // session module's tests apply both commands' rule to each turn of a
    // record `answer` can read.
    //
    // The same record read in an attended session, where render reads it under
    // CLAUDE_CONFIG_DIR and applies the guard's rule, shows render reads the
    // turn rather than refusing every one: it prints the prompt exactly where
    // the attended guard would let it open, and in a typed later turn it does.
    let mut printed = Vec::new();
    for (fixture, guard_ok) in [
        ("notify-after-typed", true),
        ("peer-after-typed", true),
        ("hook-after-typed", true),
        ("typed-later-turn", true),
        ("notify-after-typed-old", false),
        ("notify-no-time", false),
        ("notify-after-first-typed", false),
    ] {
        let s = Standin::new();
        owner_question(&s);
        let dir = harness(&s, fixture);
        assert_eq!(
            guard_denies(&dir, fixture, None),
            !guard_ok,
            "guard: {fixture}"
        );
        let mut c = s.cmd(&["render", "--person", "owner"]);
        c.env("CLAUDE_CODE_SESSION_ID", HID)
            .env("CLAUDE_CONFIG_DIR", &dir)
            .env("CLAUDE_CODE_SESSION_ATTENDED", "0")
            .env("SHIRABE_PRE_ACTION_HOOK", "off");
        let out = c.output().unwrap();
        assert_eq!(
            out.status.code(),
            Some(9),
            "{fixture}: render --person owner printed a prompt whose pick answer won't \
             record as the person's, rather than exit 9"
        );
        assert_eq!(
            json(&out.stdout)["error"]["code"],
            json!("no_person_turn"),
            "{fixture}"
        );

        let attended_ok = !guard_denies_attended(&dir, fixture);
        let mut c = s.cmd(&["render", "--person", "owner"]);
        c.env("CLAUDE_CODE_SESSION_ID", HID)
            .env("CLAUDE_CONFIG_DIR", &dir)
            .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
            .env("SHIRABE_PRE_ACTION_HOOK", "off");
        let out = c.output().unwrap();
        if attended_ok {
            assert_eq!(out.status.code(), Some(0), "{fixture}, attended");
            assert_eq!(
                json(&out.stdout)["prompts"].as_array().unwrap().len(),
                1,
                "{fixture}, attended"
            );
            printed.push(fixture);
        } else {
            assert_eq!(out.status.code(), Some(9), "{fixture}, attended");
            assert_eq!(
                json(&out.stdout)["error"]["code"],
                json!("no_person_turn"),
                "{fixture}, attended"
            );
        }
    }
    assert!(
        printed.contains(&"typed-later-turn"),
        "attended render printed in {printed:?}, not in the typed later turn"
    );
}

/// The guard's answer for `fixture`'s hook input, its record at the place
/// `harness` put it, in an unattended session with `mode` as
/// `NIWA_DISPATCH_MODE`: true when it denies.
fn guard_denies(dir: &Path, fixture: &str, mode: Option<&str>) -> bool {
    let raw = std::fs::read_to_string(
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../hooks/testdata/question-guard")
            .join(format!("{fixture}.json")),
    )
    .unwrap();
    let rec = dir.join("projects").join("p").join(format!("{HID}.jsonl"));
    let input = raw.replace(
        r#""transcript_path":"PATH-1""#,
        &format!(r#""transcript_path":"{}""#, rec.display()),
    );
    assert_ne!(raw, input, "{fixture}: no PATH-1 marker");
    let mut c = assert_cmd::Command::cargo_bin("shirabe").unwrap();
    c.env_clear()
        .env("CLAUDE_CONFIG_DIR", dir)
        .env("CLAUDE_CODE_SESSION_ATTENDED", "0")
        .args(["hook", "question-guard"])
        .write_stdin(input);
    if let Some(m) = mode {
        c.env("NIWA_DISPATCH_MODE", m);
    }
    let out = c.assert().success().get_output().stdout.clone();
    !out.is_empty()
}

#[test]
fn render_and_the_guard_on_the_dispatch_mark() {
    // niwa writes NIWA_DISPATCH_MODE into every session it dispatches.
    // Exactly `interactive` lets the guard open a prompt in a typed opening
    // turn, a dispatch brief among them, in an unattended session; any other
    // value leaves it refused, and the mark reaches no other turn. Render
    // doesn't print the prompt in the brief's turn even with the mark: no
    // person typed it, so `answer` wouldn't record a pick made there as the
    // person's. The mark doesn't make render ask anywhere: with the record
    // under CLAUDE_CONFIG_DIR, where `answer` doesn't read, render asks in no
    // turn here, a typed later one included.
    for (fixture, mode, guard_ok) in [
        ("dispatch-brief", Some("interactive"), true),
        ("dispatch-brief", Some("auto"), false),
        ("dispatch-brief", Some("Interactive"), false),
        ("dispatch-brief", Some("1"), false),
        ("dispatch-brief", None, false),
        ("notify-after-first-typed", Some("interactive"), false),
        ("sdk-print", Some("interactive"), false),
        ("typed-later-turn", Some("interactive"), true),
        ("typed-later-turn", None, true),
    ] {
        let s = Standin::new();
        owner_question(&s);
        let dir = harness(&s, fixture);
        let what = format!("{fixture} NIWA_DISPATCH_MODE={mode:?}");
        assert_eq!(
            guard_denies(&dir, fixture, mode),
            !guard_ok,
            "guard: {what}"
        );
        let mut c = s.cmd(&["render", "--person", "owner"]);
        c.env("CLAUDE_CODE_SESSION_ID", HID)
            .env("CLAUDE_CONFIG_DIR", &dir)
            .env("CLAUDE_CODE_SESSION_ATTENDED", "0")
            .env("SHIRABE_PRE_ACTION_HOOK", "off");
        if let Some(m) = mode {
            c.env("NIWA_DISPATCH_MODE", m);
        }
        let out = c.assert().code(9).get_output().clone();
        assert_eq!(
            json(&out.stdout)["error"]["code"],
            json!("no_person_turn"),
            "render: {what}"
        );
    }
}

#[test]
fn render_and_the_guard_on_a_message_typed_mid_turn() {
    // A message a person typed while a turn was running is recorded as a
    // queued command, not a user entry. A human one counts as a person typing
    // at its time, for render as for the guard; any other origin, or none,
    // starts no clock. The turn is one another session's message started, so
    // in an unattended session render never prints the prompt in it: the
    // guard may let a prompt open there, but a pick made in a turn no person
    // typed isn't recorded as the person's.
    let now = guard_records::stamp(guard_records::now_ms());
    let old = guard_records::stamp(guard_records::now_ms() - 31 * 60_000);
    for (what, attachment, at, ok) in [
        ("human", json!({"origin": {"kind": "human"}}), &now, true),
        (
            "human, old",
            json!({"origin": {"kind": "human"}}),
            &old,
            false,
        ),
        (
            "notification",
            json!({"origin": {"kind": "task-notification"}}),
            &now,
            false,
        ),
        (
            "peer",
            json!({"origin": {"kind": "peer"}, "isMeta": true}),
            &now,
            false,
        ),
        ("no origin", json!({}), &now, false),
    ] {
        for (mode, attended) in [("0", false), ("1", true)] {
            let what = format!("{what}, CLAUDE_CODE_SESSION_ATTENDED={mode}");
            let s = Standin::new();
            owner_question(&s);
            let dir = s.root.join("claude");
            let proj = dir.join("projects").join("p");
            std::fs::create_dir_all(&proj).unwrap();
            guard_records::place_record_with(
                &guard_fixture("peer-message"),
                &proj.join(format!("{HID}.jsonl")),
                &[guard_records::queued_command(attachment.clone(), at)],
            );
            let guard_deny = if attended {
                guard_denies_attended(&dir, "peer-message")
            } else {
                guard_denies(&dir, "peer-message", None)
            };
            assert_eq!(guard_deny, !ok, "guard: {what}");
            let mut c = s.cmd(&["render", "--person", "owner"]);
            c.env("CLAUDE_CODE_SESSION_ID", HID)
                .env("CLAUDE_CONFIG_DIR", &dir)
                .env("CLAUDE_CODE_SESSION_ATTENDED", mode)
                .env("SHIRABE_PRE_ACTION_HOOK", "off");
            if ok && attended {
                let out = c.assert().success().get_output().clone();
                assert_eq!(
                    json(&out.stdout)["prompts"].as_array().unwrap().len(),
                    1,
                    "render: {what}"
                );
            } else {
                let out = c.assert().code(9).get_output().clone();
                assert_eq!(
                    json(&out.stdout)["error"]["code"],
                    json!("no_person_turn"),
                    "render: {what}"
                );
            }
        }
    }
}

/// `guard_denies` for an attended session.
fn guard_denies_attended(dir: &Path, fixture: &str) -> bool {
    let raw =
        std::fs::read_to_string(guard_fixture(fixture).with_file_name(format!("{fixture}.json")))
            .unwrap();
    let rec = dir.join("projects").join("p").join(format!("{HID}.jsonl"));
    let input = raw.replace(
        r#""transcript_path":"PATH-1""#,
        &format!(r#""transcript_path":"{}""#, rec.display()),
    );
    let out = assert_cmd::Command::cargo_bin("shirabe")
        .unwrap()
        .env_clear()
        .env("CLAUDE_CONFIG_DIR", dir)
        .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
        .args(["hook", "question-guard"])
        .write_stdin(input)
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    !out.is_empty()
}

/// One question waiting on the owner, served by the combined read, with the
/// harness session's anchor listed so `render --person owner` has a
/// position with no --in.
fn owner_question(s: &Standin) {
    let identity = s.serve("solo", "000000000003", &stored_of(&good()), "");
    s.fleet_koto();
    s.fleet(
        None,
        &[item(&identity, "solo", "this-host", "person:owner")],
        &[],
    );
    listed_anchor(s);
}

#[test]
fn render_for_the_owner_in_a_turn_no_person_typed_prints_no_prompt_input() {
    for (fixture, mode) in [
        ("background-notification", None),
        ("peer-message", None),
        ("scheduled-wakeup", None),
        // A dispatch brief reads as typed; a dispatched session runs
        // unattended, and that refuses it.
        ("dispatch-brief", Some("0")),
    ] {
        let s = Standin::new();
        owner_question(&s);
        let dir = harness(&s, fixture);
        let mut c = s.cmd(&["render", "--person", "owner"]);
        c.env("CLAUDE_CODE_SESSION_ID", HID)
            .env("CLAUDE_CONFIG_DIR", &dir)
            .env("SHIRABE_PRE_ACTION_HOOK", "off");
        if let Some(m) = mode {
            c.env("CLAUDE_CODE_SESSION_ATTENDED", m);
        }
        let out = c.assert().code(9).get_output().clone();
        let j = json(&out.stdout);
        assert_eq!(j["error"]["code"], json!("no_person_turn"), "{fixture}");
        assert!(j.get("prompts").is_none(), "{fixture}: {j}");
        assert!(
            !String::from_utf8_lossy(&out.stdout).contains("\"questions\""),
            "{fixture}"
        );
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(msg.contains("wait on the record"), "{msg}");
    }
}

#[test]
fn render_for_the_owner_in_a_person_typed_turn_prints_the_prompt() {
    let s = Standin::new();
    owner_question(&s);
    let dir = harness(&s, "later-skill-three-prompts");
    let out = s
        .cmd(&["render", "--person", "owner"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .env("CLAUDE_CONFIG_DIR", &dir)
        .assert()
        .success()
        .get_output()
        .clone();
    assert_eq!(json(&out.stdout)["prompts"].as_array().unwrap().len(), 1);
}

#[test]
fn render_in_an_unattended_session_prints_no_prompt_input() {
    for (var, val) in [
        ("KOTO_RUN_MODE", "unattended"),
        ("CLAUDE_CODE_SESSION_ATTENDED", "0"),
    ] {
        let s = Standin::new();
        owner_question(&s);
        s.cmd(&["render", "--person", "owner"])
            .env(var, val)
            .assert()
            .code(9);
        s.cmd(&["render", "--need", "sid-solo/000000000003"])
            .env(var, val)
            .assert()
            .code(9);
    }
}

// ---------------------------------------------------------------------------
// A need's prompt

fn owner_need(s: &Standin) -> String {
    owner_need_with(s, None)
}

/// An owner-addressed need, stored with `options` when given.
fn owner_need_with(s: &Standin, options: Option<Value>) -> String {
    owner_need_stored(s, options, |stored| stored)
}

/// The same, its stored content passed through `edit`, for one an older
/// shirabe stored.
fn owner_need_stored(
    s: &Standin,
    options: Option<Value>,
    edit: impl FnOnce(String) -> String,
) -> String {
    let mut v = good();
    let o = v.as_object_mut().unwrap();
    if let Some(opts) = options {
        o.insert("options".into(), opts);
    }
    o.insert("need".into(), json!("credential"));
    o.insert(
        "needed".into(),
        json!("A deploy token for the staging account."),
    );
    let stored = edit(String::from_utf8(stored_of(&v)).unwrap());
    let identity = s.serve("solo", "000000000004", stored.as_bytes(), "");
    s.write(
        "open-person.json",
        json!({"v": 1, "questions": [{"identity": identity, "session": "solo", "id": "000000000004", "need": "credential", "time": "2026-11-27T09:00:00Z", "recipient": {"kind": "person", "handle": "owner"}, "addressee": {"kind": "person", "handle": "owner"}}]}).to_string(),
    );
    identity
}

#[test]
fn the_need_prompt_offers_the_raisers_options_with_what_happens_next() {
    let s = Standin::new();
    let identity = owner_need_with(
        &s,
        Some(json!([
            {"label": "I run the install", "reason": "The walkthrough goes on once it is there.", "next": "I start the walkthrough."},
            {"label": "Run it in a VM", "reason": "The walkthrough moves to a VM on this host.", "next": "I set the VM up and start there."},
            {"label": "Skip it", "reason": "The work goes on without the walkthrough.", "next": "I leave it out and carry on."}
        ])),
    );
    let out = s
        .cmd(&["render", "--need", &identity])
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    let j = json(&out);
    let q = &j["prompts"][0]["questions"][0];
    assert_eq!(
        q["options"],
        json!([
            {"label": "I run the install", "description": "Recommended. The walkthrough goes on once it is there. \nWhat happens next: I start the walkthrough."},
            {"label": "Run it in a VM", "description": "The walkthrough moves to a VM on this host. \nWhat happens next: I set the VM up and start there."},
            {"label": "Skip it", "description": "The work goes on without the walkthrough. \nWhat happens next: I leave it out and carry on."}
        ])
    );
    let text = j["prompts"][0]["text"].as_str().unwrap();
    assert!(text
        .contains("Recommended: I run the install -- The walkthrough goes on once it is there."));
    assert!(text.contains("Alternative: Run it in a VM -- "));
    assert!(text.contains("Alternative: Skip it -- "));
    assert!(text.contains("Needed (credential): "));
    assert!(text.contains("Or answer in your own words."));
}

#[test]
fn a_need_stored_with_the_options_once_filled_in_is_shown_and_what_it_lacks_is_named() {
    let s = Standin::new();
    let identity = owner_need_stored(&s, None, |stored| {
        // A need raised with no options was once stored with these.
        let (head, rest) = stored.split_once(r#","options":["#).unwrap();
        let (_, tail) = rest.split_once(r#"],"ground""#).unwrap();
        format!(
            r#"{head},"options":[{{"label":"Done","reason":"I did it, or supplied it, outside this prompt; the work that waits on it goes on."}},{{"label":"Can't do it","reason":"It will not be done; the work that waits on it stops or goes on without it."}},{{"label":"Do it another way","reason":"Say how in a free-text answer; the work that waits on it follows that instead."}}],"ground"{tail}"#
        )
    });
    let run = || {
        s.cmd(&["render", "--need", &identity])
            .assert()
            .success()
            .get_output()
            .stdout
            .clone()
    };
    let (a, b) = (run(), run());
    assert_eq!(a, b, "byte-identical across runs");
    let j = json(&a);
    let q = &j["prompts"][0]["questions"][0];
    let labels: Vec<&str> = q["options"]
        .as_array()
        .unwrap()
        .iter()
        .map(|o| o["label"].as_str().unwrap())
        .collect();
    assert_eq!(labels, ["Done", "Can't do it", "Do it another way"]);
    let message = j["prompts"][0]["message"].as_str().unwrap();
    assert!(
        message.contains(
            "Not recorded: what happens next, for \"Done\", \"Can't do it\", \"Do it another way\"."
        ),
        "{message}"
    );
    assert!(q["question"]
        .as_str()
        .unwrap()
        .ends_with("Which store should the build cache use?"));
    assert_eq!(j["prompts"][0]["identities"], json!([identity]));
    assert!(s.writes().is_empty());
}

#[test]
fn the_need_prompt_refuses_a_decision_question_and_one_not_for_the_owner() {
    let s = Standin::new();
    owner_question(&s);
    s.cmd(&["render", "--need", "sid-solo/000000000003"])
        .assert()
        .code(1);
    let s = Standin::new();
    let identity = owner_need(&s);
    s.write(
        "open-person.json",
        r#"{"v":1,"person":"owner","questions":[]}"#,
    );
    s.cmd(&["render", "--need", &identity]).assert().code(1);
}

#[test]
fn an_answer_whose_in_names_the_raiser_records_in_the_harness_anchor() {
    let s = Standin::new();
    s.picked_in(HID);
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    let anchor = format!("anchor-{HID}");
    s.write(
        "show-answer.json",
        json!({"v": 1, "id": "000000000009", "session": anchor, "reading": "verified", "decision": {"text": "Postgres"}}).to_string(),
    );
    let out = s
        .cmd(&[
            "answer",
            "sid-solo/000000000001",
            "--in",
            "solo",
            "--call",
            "toolu_1",
            "--position",
            "1",
        ])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["recorded_in"], json!(anchor), "{j}");
    assert_eq!(j["resolved"], json!("anchor"), "{j}");
    assert_eq!(j["redirected_from"], json!("solo"), "{j}");
    let w = s.writes();
    let answers: Vec<&String> = w
        .iter()
        .filter(|l| l.starts_with("decisions answer"))
        .collect();
    assert_eq!(answers.len(), 1, "{w:?}");
    assert!(answers[0].contains(&format!("--in {anchor}")), "{w:?}");
    assert!(answers[0].contains("--by person:owner"), "{w:?}");
}

#[test]
fn an_answer_naming_the_raiser_with_no_harness_session_is_refused_and_records_nothing() {
    let s = Standin::new();
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    let out = s
        .cmd(&[
            "answer",
            "sid-solo/000000000001",
            "--in",
            "solo",
            "--call",
            "toolu_1",
            "--position",
            "1",
        ])
        .assert()
        .code(1)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("in"), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains("raiser"), "{msg}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_write_only_an_existing_session_can_make_opens_no_anchor_when_refused() {
    for args in [
        vec![
            "pass-up",
            "sid-solo/000000000001",
            "--ground",
            "changes-scope",
            "--attempt",
            "000000000002",
        ],
        vec!["seen", "solo:000000000009"],
        vec!["withdraw", "sid-solo/000000000001", "--reason", "gone"],
        vec![
            "settle",
            "sid-solo/000000000001",
            "--chosen",
            "a",
            "--reason",
            "b",
        ],
        vec!["provisional", "--review", "solo:000000000004"],
    ] {
        let s = Standin::new();
        s.serve("solo", "000000000001", &stored_of(&good()), "");
        let out = s
            .cmd(&args)
            .env("CLAUDE_CODE_SESSION_ID", HID)
            .assert()
            .code(1)
            .get_output()
            .clone();
        let j = json(&out.stdout);
        assert_eq!(j["error"]["field"], json!("in"), "{args:?}: {j}");
        assert!(
            !s.rawlog()
                .iter()
                .any(|l| l.starts_with("session anchor open")),
            "{args:?}: {:?}",
            s.rawlog()
        );
        assert!(s.writes().is_empty(), "{args:?}: {:?}", s.writes());
    }
}

#[test]
fn a_raise_whose_content_is_refused_opens_no_anchor() {
    let s = Standin::new();
    let bad = s.root.join("bad.json");
    std::fs::write(&bad, "{\"question\": 1}").unwrap();
    s.cmd(&["raise", "--content", bad.to_str().unwrap()])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .failure();
    assert!(
        !s.rawlog()
            .iter()
            .any(|l| l.starts_with("session anchor open")),
        "{:?}",
        s.rawlog()
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

/// The calls that removed a session.
fn cleanups(s: &Standin) -> Vec<String> {
    s.log()
        .into_iter()
        .filter(|l| l.starts_with("session cleanup"))
        .collect()
}

/// `answer` for a served question raised by solo, in harness session HID.
fn answer_from_harness(s: &Standin) -> assert_cmd::Command {
    s.picked_in(HID);
    s.serve("solo", "000000000001", &stored_of(&good()), "");
    let mut c = s.cmd(&[
        "answer",
        "sid-solo/000000000001",
        "--call",
        "toolu_1",
        "--position",
        "1",
    ]);
    c.env("CLAUDE_CODE_SESSION_ID", HID);
    c
}

/// `answer` in harness session HID for a question `raiser` raised, with koto
/// refusing the write on `field` with `sentence`. The anchor is there already.
fn answer_refused(raiser: &str, field: &str, sentence: &str) -> (String, Value, Standin) {
    answer_refused_to(&good(), raiser, field, sentence)
}

/// `answer_refused` for a question with `content`.
fn answer_refused_to(
    content: &Value,
    raiser: &str,
    field: &str,
    sentence: &str,
) -> (String, Value, Standin) {
    let s = Standin::new();
    attempt(&s, &[]).assert().success();
    s.picked_in(HID);
    let identity = s.serve(raiser, "000000000001", &stored_of(content), "");
    s.write(
        "fail",
        format!("decisions answer|invalid_decision|{sentence}|{field}\n"),
    );
    let out = s
        .cmd(&["answer", &identity, "--call", "toolu_1", "--position", "1"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .code(4)
        .get_output()
        .clone();
    (identity, json(&out.stdout)["error"].clone(), s)
}

#[test]
fn an_answer_refused_in_the_session_that_asked_says_where_the_owner_can_answer() {
    let anchor = format!("anchor-{HID}");
    // koto's words are printed and never decide, so a reworded refusal reads
    // the same.
    for sentence in [
        "an answer is recorded in the session it is given in, never in the asker's",
        "koto says it another way",
    ] {
        let (identity, e, s) = answer_refused(&anchor, "in", sentence);
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains(sentence), "{e}");
        assert!(msg.contains("not recorded"), "{e}");
        assert!(msg.contains("still open"), "{e}");
        let next = e["next"].as_str().unwrap();
        assert!(next.contains("another session"), "{e}");
        for command in ["render", "answer"] {
            let line = format!("`shirabe question {command} {identity}`");
            assert!(next.contains(&line), "{e}");
        }
        assert!(e.get("kept").is_none(), "{e}");
        assert!(cleanups(&s).is_empty(), "{:?}", s.log());
    }
}

#[test]
fn a_refused_answer_to_a_need_names_the_command_that_prompts_a_need() {
    let mut need = good();
    let o = need.as_object_mut().unwrap();
    o.insert("need".into(), json!("credential"));
    o.insert("needed".into(), json!("A deploy token for staging."));
    let (identity, e, _) =
        answer_refused_to(&need, &format!("anchor-{HID}"), "in", "koto refuses it");
    let next = e["next"].as_str().unwrap();
    assert!(
        next.contains(&format!("`shirabe question render --need {identity}`")),
        "{e}"
    );
    assert!(
        !next.contains(&format!("render {identity}")),
        "a need named without --need has no prompt: {e}"
    );
}

/// The words a need is told apart by can't be read when its stored content is
/// incomplete, so the hint names `render`, whether koto refuses to print that
/// content or shirabe finds it.
#[test]
fn a_refused_answer_to_a_need_with_incomplete_content_still_says_where_to_answer() {
    let mut need = good();
    let o = need.as_object_mut().unwrap();
    o.insert("need".into(), json!("credential"));
    o.insert("needed".into(), json!("A deploy token for staging."));
    for how in [Broken::FoundHere, Broken::Refused] {
        let s = Standin::new();
        attempt(&s, &[]).assert().success();
        s.picked_in(HID);
        let raiser = format!("anchor-{HID}");
        let identity = s.serve(&raiser, "000000000001", &stored_of(&need), "");
        s.write(
            "fail",
            "decisions answer|invalid_decision|koto refuses it|in\n",
        );
        s.break_content(&identity, how);
        let out = s
            .cmd(&["answer", &identity, "--call", "toolu_1", "--position", "1"])
            .env("CLAUDE_CODE_SESSION_ID", HID)
            .assert()
            .code(4)
            .get_output()
            .clone();
        let e = json(&out.stdout)["error"].clone();
        let next = e["next"].as_str().unwrap_or_else(|| panic!("{how:?}: {e}"));
        assert!(
            next.contains(&format!("`shirabe question render {identity}`")),
            "{how:?}: {e}"
        );
    }
}

#[test]
fn a_refused_answer_to_a_need_reads_its_content_again_after_not_found() {
    let mut need = good();
    let o = need.as_object_mut().unwrap();
    o.insert("need".into(), json!("credential"));
    o.insert("needed".into(), json!("A deploy token for staging."));
    for (times, render) in [(Some(1), "render --need"), (None, "render")] {
        let s = Standin::new();
        attempt(&s, &[]).assert().success();
        s.picked_in(HID);
        let raiser = format!("anchor-{HID}");
        let identity = s.serve(&raiser, "000000000001", &stored_of(&need), "");
        s.write(
            "fail",
            "decisions answer|invalid_decision|koto refuses it|in\n",
        );
        s.content_not_found(&identity, times);
        let mut c = s.cmd(&["answer", &identity, "--call", "toolu_1", "--position", "1"]);
        c.env("CLAUDE_CODE_SESSION_ID", HID);
        let e = error_of(&mut c, 4);
        let line = format!("`shirabe question {render} {identity}`");
        assert!(e["next"].as_str().unwrap().contains(&line), "{e}");
        assert_eq!(s.content_reads(&identity), 2, "{:?}", s.log());
    }
}

#[test]
fn any_other_refusal_of_an_answer_prints_as_koto_gave_it() {
    let anchor = format!("anchor-{HID}");
    // In the session that asked, on another field; and on that field, in a
    // session that didn't ask.
    for (raiser, field) in [(anchor.as_str(), "by"), ("solo", "in")] {
        let (_, e, _) = answer_refused(raiser, field, "koto refuses it");
        assert_eq!(e["message"], json!("koto refused: koto refuses it"), "{e}");
        assert_eq!(e["field"], json!(field), "{e}");
        assert!(e.get("next").is_none(), "{e}");
    }
}

/// `settle --what` of a relayed claim, in harness session HID.
fn settle_what(s: &Standin) -> assert_cmd::Command {
    let mut c = s.cmd(&[
        "settle",
        "--what",
        "licence",
        "--chosen",
        "MIT",
        "--owner-note",
        "the owner said MIT",
    ]);
    c.env("CLAUDE_CODE_SESSION_ID", HID);
    c
}

#[test]
fn a_write_koto_refuses_removes_the_anchor_it_opened() {
    let anchor = format!("anchor-{HID}");
    for (name, refused) in [
        ("attempt", "decisions record"),
        ("answer", "decisions answer"),
        ("settle --what", "decisions record"),
    ] {
        let s = Standin::new();
        s.write("fail", format!("{refused}|invalid_state|koto refuses it\n"));
        let cmd = match name {
            "attempt" => attempt(&s, &[]),
            "answer" => answer_from_harness(&s),
            _ => settle_what(&s),
        };
        let mut cmd = cmd;
        let out = cmd.assert().failure().get_output().clone();
        let j = json(&out.stdout);
        assert_eq!(j["error"]["code"], json!("invalid_state"), "{name}: {j}");
        assert_eq!(j["error"]["anchor_removed"], json!(anchor), "{name}: {j}");
        assert_eq!(
            cleanups(&s),
            vec![format!("session cleanup {anchor}")],
            "{name}: {:?}",
            s.log()
        );
        // The anchor is listed empty before it is removed.
        let log = s.log();
        let listed = log
            .iter()
            .position(|l| l.starts_with(&format!("decisions list {anchor}")));
        let removed = log.iter().position(|l| l.starts_with("session cleanup"));
        assert!(listed.is_some() && listed < removed, "{name}: {log:?}");
        assert!(
            !s.data.join("anchors").join(&anchor).exists(),
            "{name}: the anchor is still there"
        );
    }
}

#[test]
fn a_refusal_before_koto_is_asked_also_removes_the_anchor_it_opened() {
    // settle --what with no --owner-note is refused by shirabe itself, after
    // the anchor was resolved.
    let s = Standin::new();
    let anchor = format!("anchor-{HID}");
    let out = s
        .cmd(&["settle", "--what", "licence", "--chosen", "MIT"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .failure()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("owner_note"), "{j}");
    assert_eq!(j["error"]["anchor_removed"], json!(anchor), "{j}");
    assert!(!s.data.join("anchors").join(&anchor).exists());
}

#[test]
fn a_refused_write_keeps_an_anchor_it_did_not_open() {
    let s = Standin::new();
    let anchor = format!("anchor-{HID}");
    // An earlier command opened the anchor.
    attempt(&s, &[]).assert().success();
    s.write("fail", "decisions record|invalid_state|koto refuses it\n");
    let out = attempt(&s, &[]).assert().failure().get_output().clone();
    let j = json(&out.stdout);
    assert!(j["error"].get("anchor_removed").is_none(), "{j}");
    assert!(cleanups(&s).is_empty(), "{:?}", s.log());
    assert!(s.data.join("anchors").join(&anchor).is_file());
}

#[test]
fn a_refused_write_keeps_an_anchor_that_holds_a_decision() {
    // koto recorded something in the new anchor before the command failed:
    // the anchor is kept.
    let s = Standin::new();
    let anchor = format!("anchor-{HID}");
    s.write(
        &format!("list/{anchor}"),
        json!({"v": 1, "session": anchor, "decisions": [{"id": "000000000001"}]}).to_string(),
    );
    s.write("fail", "decisions answer|invalid_state|koto refuses it\n");
    let out = answer_from_harness(&s)
        .assert()
        .failure()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert!(j["error"].get("anchor_removed").is_none(), "{j}");
    assert!(cleanups(&s).is_empty(), "{:?}", s.log());
    assert!(s.data.join("anchors").join(&anchor).is_file());
}

#[test]
fn a_refused_write_in_a_driven_session_or_an_explicit_in_removes_nothing() {
    let s = Standin::new();
    listed_anchor(&s);
    holds(&s, &["worker"]);
    s.write("fail", "decisions record|invalid_state|koto refuses it\n");
    attempt(&s, &[]).assert().failure();
    attempt(&s, &["--in", "solo"]).assert().failure();
    assert!(cleanups(&s).is_empty(), "{:?}", s.log());
    assert!(
        !s.log().iter().any(|l| l.starts_with("decisions list")),
        "{:?}",
        s.log()
    );
}

#[test]
fn render_for_the_owner_presents_what_the_session_sent_up_wherever_it_waits() {
    let s = Standin::new();
    // Raised by worker, passed up by manager, now waiting on director.
    let up = s.serve("worker", "000000000002", &stored_of(&good()), "");
    // Raised below worker and waiting on worker: worker's to settle.
    let mine = s.serve("intern", "000000000003", &stored_of(&good()), "");
    // Raised below worker and passed up by worker: waits on manager.
    let passed = s.serve("intern", "000000000005", &stored_of(&good()), "");
    let key = passed.replace('/', "_");
    let mut h: Value =
        serde_json::from_slice(&std::fs::read(s.data.join("history").join(&key)).unwrap()).unwrap();
    h["entries"] = json!([{"entry": "pass-up", "session": "worker", "id": "000000000001"}]);
    s.write(&format!("history/{key}"), h.to_string());
    s.fleet_koto();
    s.fleet(
        Some("worker"),
        &[
            item(&up, "worker", "this-host", "session:director"),
            item(&mine, "intern", "this-host", "session:worker"),
            item(&passed, "intern", "this-host", "session:manager"),
        ],
        &[],
    );
    let dir = harness(&s, "later-skill-three-prompts");
    let out = s
        .cmd(&["render", "--person", "owner", "--in", "worker"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .env("CLAUDE_CONFIG_DIR", &dir)
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    let ids: Vec<String> = j["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|p| p["identities"].as_array().unwrap().clone())
        .map(|v| v.as_str().unwrap().to_string())
        .collect();
    let mut ids = ids;
    ids.sort();
    let mut want = vec![up.clone(), passed.clone()];
    want.sort();
    assert_eq!(ids, want, "{j}");
    // With no position there is no tree to present from: refused, naming
    // --in, and no read made.
    let before = s.log().len();
    let out = s
        .cmd(&["render", "--person", "owner"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .env("CLAUDE_CONFIG_DIR", &dir)
        .assert()
        .code(1)
        .get_output()
        .clone();
    let e = json(&out.stdout);
    assert_eq!(e["error"]["field"], json!("in"), "{e}");
    let msg = e["error"]["message"].as_str().unwrap();
    assert!(msg.contains("--in") && !msg.contains("--at"), "{msg}");
    assert!(!s.log()[before..]
        .iter()
        .any(|l| l.starts_with("decisions open")));
}

// ---------------------------------------------------------------------------
// A kept answer: koto refused the owner's pick, and the owner is not asked
// again

/// The owner's question solo raised, waiting on the owner, with koto
/// refusing every answer's prompt on its `time` check, as koto does.
fn refusing_question(s: &Standin) -> String {
    let identity = s.serve("solo", "000000000003", &stored_of(&good()), "");
    s.write(
        "fail",
        "decisions answer|prompt_unverified|the prompt pointer fails the 'time' check: the call came before the question\n",
    );
    s.write("fail-exit", "4");
    identity
}

/// `answer` for the question at `position` of the prompt in this harness
/// session's record.
fn answer_at(s: &Standin, identity: &str, position: &str) -> assert_cmd::Command {
    let mut c = s.cmd(&[
        "answer",
        identity,
        "--in",
        "solo",
        "--call",
        "toolu_1",
        "--position",
        position,
    ]);
    c.env("CLAUDE_CODE_SESSION_ID", HID);
    c
}

/// What the question tool returns for a prompt of `questions` with `answers`.
fn result_of(questions: &[&str], answers: Value) -> Value {
    let asked: Vec<Value> = questions.iter().map(|q| json!({"question": q})).collect();
    json!({"questions": asked, "answers": answers})
}

/// The text and the option labels the question solo raised is stored with, as
/// a prompt puts them.
fn own_question(s: &Standin) -> Value {
    let stored = json(&std::fs::read(s.data.join("content/sid-solo_000000000003")).unwrap());
    let options: Vec<Value> = stored["options"]
        .as_array()
        .unwrap()
        .iter()
        .map(|o| json!({"label": o["label"]}))
        .collect();
    json!({"question": stored["question"], "options": options})
}

/// Record a prompt of `questions` and its `result` in this harness session.
/// "Which store?" stands for the question solo raised: the record holds its
/// own text and options in that place.
fn put(s: &Standin, questions: &[&str], result: Value) {
    s.replied_in(HID, questions, result);
    let own = own_question(s);
    let text = own["question"].as_str().unwrap();
    edit_record(s, |rows| {
        for q in asked_of(rows) {
            if q["question"] == json!("Which store?") {
                *q = own.clone();
            }
        }
        shown_in_result(rows);
        let result = &mut rows[2]["toolUseResult"];
        if let Some(a) = result.get_mut("answers").and_then(Value::as_object_mut) {
            if let Some(reply) = a.remove("Which store?") {
                a.insert(text.to_string(), reply);
            }
        }
    });
}

/// The questions the prompt in a record of [`Standin::replied_in`] put.
fn asked_of(rows: &mut [Value]) -> &mut Vec<Value> {
    rows[1]["message"]["content"][0]["input"]["questions"]
        .as_array_mut()
        .unwrap()
}

/// Have the prompt's result list the questions its call put, as the harness
/// writes both.
fn shown_in_result(rows: &mut [Value]) {
    let asked = json!(asked_of(rows));
    if let Some(q) = rows[2]["toolUseResult"].get_mut("questions") {
        *q = asked;
    }
}

fn edit_record(s: &Standin, edit: impl FnOnce(&mut Vec<Value>)) {
    let path = record_file(s);
    let mut rows: Vec<Value> = std::fs::read_to_string(&path)
        .unwrap()
        .lines()
        .map(|l| json(l.as_bytes()))
        .collect();
    edit(&mut rows);
    let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
    std::fs::write(&path, text).unwrap();
}

fn record_file(s: &Standin) -> PathBuf {
    s.root
        .join(format!("account/.claude/projects/p/{HID}.jsonl"))
}

/// `answer` for a prompt of one question that got `reply`.
fn answer_with(s: &Standin, identity: &str, reply: &str) -> assert_cmd::Command {
    let asked = ["Which store?"];
    put(s, &asked, result_of(&asked, json!({"Which store?": reply})));
    answer_at(s, identity, "1")
}

fn answer_pick(s: &Standin, identity: &str) -> assert_cmd::Command {
    answer_with(s, identity, "Postgres")
}

/// Give the pick in this session's record the time `at`.
fn picked(s: &Standin, at: &str) {
    edit_record(s, |rows| rows[2]["timestamp"] = json!(at));
}

fn now() -> String {
    shirabe::dashboard::time::Timestamp::now().to_rfc3339()
}

fn answers(s: &Standin) -> usize {
    s.writes()
        .iter()
        .filter(|l| l.starts_with("decisions answer"))
        .count()
}

#[test]
fn a_pick_koto_refuses_is_kept_and_no_second_answer_is_taken() {
    let s = Standin::new();
    let identity = refusing_question(&s);
    let out = answer_pick(&s, &identity)
        .assert()
        .code(4)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("prompt_unverified"), "{j}");
    let kept = &j["error"]["kept"];
    assert_eq!(kept["identity"], json!(identity), "{j}");
    assert_eq!(kept["prompt"], json!(format!("{HID}/toolu_1/1")), "{j}");
    assert_eq!(kept["check"], json!("time"), "{j}");
    assert_eq!(j["error"]["root"], json!("solo"), "{j}");
    assert_eq!(
        j["error"]["relay_command"],
        json!(format!(
            "shirabe question answer {identity} --relayed --in solo"
        )),
        "{j}"
    );
    assert_eq!(answers(&s), 1);

    // The question is not put to the owner again: a second answer, even with
    // koto now willing, is refused before koto is asked.
    std::fs::remove_file(s.data.join("fail")).unwrap();
    let out = answer_pick(&s, &identity)
        .assert()
        .code(1)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("kept"), "{j}");
    assert_eq!(j["error"]["kept"]["check"], json!("time"), "{j}");
    assert_eq!(j["error"]["root"], json!("solo"), "{j}");
    assert_eq!(answers(&s), 1, "{:?}", s.writes());
}

#[test]
fn a_pointer_an_earlier_answer_already_cites_keeps_nothing() {
    let s = Standin::new();
    let identity = s.serve("solo", "000000000003", &stored_of(&good()), "");
    s.write(
        "fail",
        "decisions answer|prompt_unverified|the prompt pointer fails the 'call-position-reused' check\n",
    );
    s.write("fail-exit", "4");
    let out = answer_pick(&s, &identity)
        .assert()
        .code(4)
        .get_output()
        .clone();
    let e = json(&out.stdout)["error"].clone();
    assert!(e.get("kept").is_none(), "{e}");
    assert_eq!(e["cause_kind"], json!("refused"), "{e}");
    std::fs::remove_file(s.data.join("fail")).unwrap();
    s.write(
        "show-answer.json",
        json!({"v": 1, "id": "000000000009", "session": "solo", "reading": "verified", "decision": {"text": "Postgres"}}).to_string(),
    );
    answer_pick(&s, &identity).assert().success();
}

#[test]
fn render_and_pending_list_a_kept_answer_and_never_prompt_it() {
    let s = Standin::new();
    owner_question(&s);
    let identity = "sid-solo/000000000003";
    s.write(
        "fail",
        "decisions answer|prompt_unverified|the prompt pointer fails the 'time' check\n",
    );
    s.write("fail-exit", "4");
    answer_pick(&s, identity).assert().code(4);
    std::fs::remove_file(s.data.join("fail")).unwrap();

    let out = s
        .cmd(&["render", "--person", "owner"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["prompts"].as_array().unwrap().len(), 0, "{j}");
    let kept = j["kept"].as_array().unwrap();
    assert_eq!(kept.len(), 1, "{j}");
    assert_eq!(kept[0]["identity"], json!(identity), "{j}");
    assert_eq!(kept[0]["root"], json!("solo"), "{j}");

    let out = s
        .cmd(&["render", identity])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .code(1)
        .get_output()
        .clone();
    assert_eq!(json(&out.stdout)["error"]["field"], json!("kept"));

    let out = s
        .cmd(&["pending", "--in", "solo"])
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    let open: Vec<&Value> = j["questions"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|q| q["identity"] == json!(identity))
        .collect();
    assert!(open.is_empty(), "pending lists a kept answer as open: {j}");
    let kept = j["kept"].as_array().unwrap();
    assert_eq!(kept.len(), 1, "{j}");
    assert_eq!(kept[0]["identity"], json!(identity), "{j}");
    assert_eq!(
        kept[0]["relay_command"],
        json!(format!(
            "shirabe question answer {identity} --relayed --in solo"
        )),
        "{j}"
    );
}

/// The walk to a kept answer's root is a koto call for each dispatcher, so it
/// runs in the time the listing's reads share: 4 seconds here, against a walk
/// of 10. The answer is still listed, with its root unknown.
#[test]
fn a_kept_answers_root_is_looked_for_only_in_the_listings_time() {
    let s = Standin::new();
    let identity = refusing_question(&s);
    answer_pick(&s, &identity).assert().code(4);
    std::fs::remove_file(s.data.join("fail")).unwrap();
    let run = |n: usize| match n {
        0 => "solo".to_string(),
        n => format!("up-{n}"),
    };
    for n in 0..10 {
        s.write(
            &format!("origin/{}", run(n)),
            json!({"session": run(n), "via": null, "origin": {"state": "dispatched", "dispatcher": run(n + 1)}}).to_string(),
        );
    }
    s.fleet_koto();
    s.fleet(
        None,
        &[item(&identity, "solo", "this-host", "person:owner")],
        &[],
    );
    s.write("slow", "session origin|1\n");
    let commands: [&[&str]; 2] = [
        &["pending", "--in", "solo"],
        &["render", "--person", "owner", "--in", "solo"],
    ];
    for args in commands {
        let before = s.log().len();
        let out = s
            .cmd(args)
            .env("CLAUDE_CODE_SESSION_ID", HID)
            .env("SHIRABE_KOTO_CALL_TIMEOUT", "2")
            .assert()
            .success()
            .get_output()
            .clone();
        let j = json(&out.stdout);
        let kept = j["kept"].as_array().unwrap();
        assert_eq!(kept.len(), 1, "{j}");
        assert_eq!(kept[0]["identity"], json!(identity), "{j}");
        assert_eq!(kept[0]["root"], Value::Null, "{j}");
        assert_eq!(kept[0]["relay_command"], Value::Null, "{j}");
        let walked = s.log()[before..]
            .iter()
            .filter(|l| l.starts_with("session origin"))
            .count();
        assert!(walked < 10, "{args:?} walked {walked} dispatchers");
    }
}

/// The notes on what each question is about are what a listing can do
/// without, so a kept answer's root is read before them.
#[test]
fn a_kept_answers_root_is_read_before_the_notes() {
    let s = Standin::new();
    let identity = refusing_question(&s);
    answer_pick(&s, &identity).assert().code(4);
    std::fs::remove_file(s.data.join("fail")).unwrap();
    let open = s.serve("other", "000000000004", &stored_of(&good()), "");
    s.fleet_koto();
    s.fleet(
        None,
        &[
            item(&identity, "solo", "this-host", "person:owner"),
            item(&open, "other", "this-host", "person:owner"),
        ],
        &[],
    );
    let commands: [&[&str]; 2] = [
        &["pending", "--in", "solo"],
        &["render", "--person", "owner", "--in", "solo"],
    ];
    for args in commands {
        let before = s.log().len();
        let out = s
            .cmd(args)
            .env("CLAUDE_CODE_SESSION_ID", HID)
            .assert()
            .success()
            .get_output()
            .clone();
        let j = json(&out.stdout);
        assert_eq!(j["kept"][0]["root"], json!("solo"), "{j}");
        let log = s.log()[before..].to_vec();
        let root = log
            .iter()
            .rposition(|l| l.starts_with("session origin solo"))
            .unwrap_or_else(|| panic!("{args:?} read no origin: {log:#?}"));
        let note = log
            .iter()
            .rposition(|l| l.starts_with("decisions list other"))
            .unwrap_or_else(|| panic!("{args:?} read no note: {log:#?}"));
        assert!(root < note, "{args:?}: {log:#?}");
    }
}

#[test]
fn only_the_root_of_the_tree_relays_a_kept_answer() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    // solo was dispatched by worker, and worker by manager, the root.
    for (child, parent) in [("solo", "worker"), ("worker", "manager")] {
        s.write(
            &format!("origin/{child}"),
            json!({"session": child, "via": null, "origin": {"state": "dispatched", "dispatcher": parent}}).to_string(),
        );
    }
    for wrong in ["solo", "worker"] {
        let out = s
            .cmd(&["answer", &identity, "--relayed", "--in", wrong])
            .assert()
            .code(1)
            .get_output()
            .clone();
        let j = json(&out.stdout);
        assert_eq!(j["error"]["field"], json!("in"), "{wrong}: {j}");
        assert_eq!(j["error"]["root"], json!("manager"), "{wrong}: {j}");
        assert!(
            j["error"]["message"].as_str().unwrap().contains("manager"),
            "{j}"
        );
    }
    assert!(
        !s.writes()
            .iter()
            .any(|l| l.starts_with("decisions settle-on-intent")),
        "{:?}",
        s.writes()
    );

    // `--in manager` from a caller that isn't manager is refused: with no
    // harness session, and from a harness session driving another session.
    listed_anchor(&s);
    holds(&s, &["worker"]);
    for hid in [None, Some(HID)] {
        let mut c = s.cmd(&["answer", &identity, "--relayed", "--in", "manager"]);
        match hid {
            Some(h) => c.env("CLAUDE_CODE_SESSION_ID", h),
            None => c.env_remove("CLAUDE_CODE_SESSION_ID"),
        };
        let out = c.assert().code(1).get_output().clone();
        let j = json(&out.stdout);
        assert_eq!(j["error"]["field"], json!("in"), "{hid:?}: {j}");
        assert_eq!(j["error"]["root"], json!("manager"), "{hid:?}: {j}");
    }
    assert!(
        !s.writes()
            .iter()
            .any(|l| l.starts_with("decisions settle-on-intent")),
        "{:?}",
        s.writes()
    );

    holds(&s, &["manager"]);
    let out = s
        .cmd(&["answer", &identity, "--relayed", "--in", "manager"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["outcome"], json!("settled-on-intent"), "{j}");
    assert_eq!(j["relayed"], json!(true), "{j}");
    assert_eq!(
        j["source_link"],
        json!(format!("prompt:{HID}/toolu_1/1")),
        "{j}"
    );
    let settle: Vec<String> = s
        .writes()
        .into_iter()
        .filter(|l| l.starts_with("decisions settle-on-intent"))
        .collect();
    assert_eq!(settle.len(), 1, "{settle:?}");
    assert!(
        settle[0].starts_with("decisions settle-on-intent solo 000000000003 --in manager"),
        "{settle:?}"
    );
    assert!(settle[0].contains("--by session"), "{settle:?}");
    assert!(
        settle[0].contains("Postgres (the owner's answer in the question prompt on"),
        "{settle:?}"
    );

    // The kept answer is spent: relaying again finds nothing to relay.
    let out = s
        .cmd(&["answer", &identity, "--relayed", "--in", "manager"])
        .env("CLAUDE_CODE_SESSION_ID", HID)
        .assert()
        .code(1)
        .get_output()
        .clone();
    assert_eq!(json(&out.stdout)["error"]["field"], json!("kept"));
}

/// The file shirabe keeps the owner's answer to `identity` in.
fn kept_file(s: &Standin, identity: &str) -> PathBuf {
    s.root
        .join("state/shirabe/kept-answers")
        .join(format!("{}.json", identity.replace('/', "+")))
}

/// A pick koto refused and shirabe kept, whose reply reads `reply` (`None`:
/// an entry an earlier version kept with no reply), with koto taking answers
/// again and this harness session holding solo, the root.
fn kept_pick(s: &Standin, reply: Option<&str>) -> String {
    let identity = refusing_question(s);
    answer_pick(s, &identity).assert().code(4);
    std::fs::remove_file(s.data.join("fail")).unwrap();
    let path = kept_file(s, &identity);
    let mut k = json(&std::fs::read(&path).unwrap());
    assert_eq!(k["reply"], json!("Postgres"), "{k}");
    k["reply"] = json!(reply);
    std::fs::write(&path, k.to_string()).unwrap();
    listed_anchor(s);
    holds(s, &["solo"]);
    s.fleet_koto();
    s.fleet(
        None,
        &[item(&identity, "solo", "this-host", "person:owner")],
        &[],
    );
    identity
}

fn relay(s: &Standin, identity: &str) -> assert_cmd::Command {
    let mut c = s.cmd(&["answer", identity, "--relayed", "--in", "solo"]);
    c.env("CLAUDE_CODE_SESSION_ID", HID);
    c
}

fn error_of(c: &mut assert_cmd::Command, code: i32) -> Value {
    let out = c.assert().code(code).get_output().clone();
    json(&out.stdout)["error"].clone()
}

fn settles(s: &Standin) -> usize {
    s.writes()
        .iter()
        .filter(|l| l.starts_with("decisions settle-on-intent"))
        .count()
}

/// The question is put to the owner again, and their answer is recorded.
fn asked_again_and_answered(s: &Standin, identity: &str) {
    let run = |args: &[&str]| {
        let out = s
            .cmd(args)
            .env("CLAUDE_CODE_SESSION_ID", HID)
            .assert()
            .success()
            .get_output()
            .clone();
        json(&out.stdout)
    };
    let j = run(&["pending", "--in", "solo"]);
    assert_eq!(j["kept"], json!([]), "{j}");
    assert_eq!(j["questions"][0]["identity"], json!(identity), "{j}");
    let j = run(&["render", "--person", "owner", "--in", "solo"]);
    assert_eq!(j["prompts"].as_array().unwrap().len(), 1, "{j}");
    let j = run(&["render", identity]);
    assert_eq!(j["prompts"].as_array().unwrap().len(), 1, "{j}");
    s.write(
        "show-answer.json",
        json!({"v": 1, "id": "000000000009", "session": "solo", "reading": "verified", "decision": {"text": "Postgres"}}).to_string(),
    );
    let mut c = answer_pick(s, identity);
    picked(s, &now());
    c.assert().success();
    assert!(!kept_file(s, identity).exists());
}

/// koto stores a settle by a session that isn't a root of the tree it
/// recorded the question in, and doesn't count it.
#[test]
fn a_relay_koto_does_not_count_keeps_the_answer_and_the_owner_can_answer() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    s.write("counts", "false");
    let e = error_of(&mut relay(&s, &identity), 5);
    assert_eq!(e["code"], json!("not_counted"), "{e}");
    assert_eq!(e["reason"], json!("writer_not_allowed"), "{e}");
    assert!(
        e["message"]
            .as_str()
            .unwrap()
            .contains("The answer stays kept."),
        "{e}"
    );
    // The way out: the prompt first, then a typed reply and when it counts.
    let msg = e["message"].as_str().unwrap();
    let at = |what: &str| msg.find(what).unwrap_or_else(|| panic!("{what}: {msg}"));
    assert!(
        at("in the question prompt") < at("`answer --typed`"),
        "{msg}"
    );
    assert!(
        at("a turn they typed themselves") < at("named the question's header"),
        "{msg}"
    );
    assert_eq!(settles(&s), 1);
    let k = json(&std::fs::read(kept_file(&s, &identity)).unwrap());
    assert_eq!(k["reply"], json!("Postgres"), "{k}");
    asked_again_and_answered(&s, &identity);
}

/// The kept answer is still there for a relay koto counts.
#[test]
fn a_relay_after_one_that_did_not_count_closes_the_question() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    s.write("counts", "false");
    relay(&s, &identity).assert().code(5);
    std::fs::remove_file(s.data.join("counts")).unwrap();
    relay(&s, &identity).assert().success();
    assert!(!kept_file(&s, &identity).exists());
}

/// Whether koto counted the settle isn't known, so the question may be
/// closed: the answer stays kept, and the owner isn't asked again.
#[test]
fn a_relay_whose_count_cannot_be_read_keeps_the_answer() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    s.write("counts", "none");
    let e = error_of(&mut relay(&s, &identity), 7);
    assert_eq!(e["code"], json!("count_unread"), "{e}");
    assert!(kept_file(&s, &identity).exists());
    let e = error_of(&mut answer_pick(&s, &identity), 1);
    assert_eq!(e["field"], json!("kept"), "{e}");
}

/// A question that got no reply in the prompt stays open, whatever is why:
/// left out beside one that was answered, the whole prompt denied, a result
/// with no `answers` map, or an empty reply. With no reply, nothing is kept.
#[test]
fn a_question_with_no_reply_stays_open_and_nothing_is_kept() {
    let asked = ["Which store?", "Which region?"];
    // The record shows no reply in the first three, so the command refuses
    // them itself. A blank reply is a reply, so koto is asked and refuses it.
    let cases = [
        (
            result_of(&asked, json!({"Which region?": "Postgres"})),
            "refused",
        ),
        (json!("User rejected tool use"), "refused"),
        (
            json!({"questions": [{"question": "Which store?"}, {"question": "Which region?"}]}),
            "refused",
        ),
        (
            result_of(&asked, json!({"Which store?": " "})),
            "prompt_unverified",
        ),
    ];
    for (result, code) in cases {
        let s = Standin::new();
        let identity = refusing_question(&s);
        put(&s, &asked, result.clone());
        let exit = if code == "refused" { 1 } else { 4 };
        let e = error_of(&mut answer_at(&s, &identity, "1"), exit);
        assert_eq!(e["code"], json!(code), "{result}: {e}");
        // No retry records it, so a caller that retries has to stop.
        assert_eq!(e["cause_kind"], json!("refused"), "{result}: {e}");
        for field in ["kept", "root", "relay_command"] {
            assert!(e.get(field).is_none(), "{result}: {e}");
        }
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("No reply to"), "{result}: {msg}");
        assert!(msg.contains("still open"), "{result}: {msg}");
        assert!(!kept_file(&s, &identity).exists(), "{result}");
        std::fs::remove_file(s.data.join("fail")).unwrap();
        listed_anchor(&s);
        holds(&s, &["solo"]);
        s.fleet_koto();
        s.fleet(
            None,
            &[item(&identity, "solo", "this-host", "person:owner")],
            &[],
        );
        let e = error_of(&mut relay(&s, &identity), 1);
        assert_eq!(e["field"], json!("kept"), "{result}: {e}");
        assert_eq!(settles(&s), 0, "{result}: {:?}", s.writes());
        asked_again_and_answered(&s, &identity);
    }
}

/// An entry an earlier version kept with no reply doesn't hide its question:
/// it is listed, rendered and answered with no relay before it.
#[test]
fn an_entry_kept_with_no_reply_does_not_block_its_question() {
    for reply in [None, Some(" ")] {
        let s = Standin::new();
        let identity = kept_pick(&s, reply);
        asked_again_and_answered(&s, &identity);
    }
}

/// Relaying such an entry would record an answer nobody gave.
#[test]
fn an_entry_kept_with_no_reply_is_not_relayed() {
    for reply in [None, Some(" ")] {
        let s = Standin::new();
        let identity = kept_pick(&s, reply);
        let e = error_of(&mut relay(&s, &identity), 1);
        assert_eq!(e["field"], json!("reply"), "{e}");
        assert_eq!(settles(&s), 0, "{:?}", s.writes());
        asked_again_and_answered(&s, &identity);
    }
}

/// The question tool keys its replies by the question's text, so two
/// questions with the same text share one, and it can't be told whose it is.
#[test]
fn two_questions_with_the_same_text_in_one_prompt_keep_nothing() {
    let asked = ["Which store?", "Which region?", "Which store?"];
    let result = result_of(
        &asked,
        json!({"Which store?": "Postgres", "Which region?": "Postgres"}),
    );
    for position in ["1", "3"] {
        let s = Standin::new();
        let identity = kept_pick(&s, Some("Postgres"));
        std::fs::remove_file(kept_file(&s, &identity)).unwrap();
        put(&s, &asked, result.clone());
        let before = answers(&s);
        let e = error_of(&mut answer_at(&s, &identity, position), 1);
        assert_eq!(e["field"], json!("same_text"), "{e}");
        assert_eq!(e["cause_kind"], json!("refused"), "{e}");
        assert_eq!(e["identity"], json!(identity), "{e}");
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("one at a time"), "{msg}");
        assert!(msg.contains("still open"), "{msg}");
        // Nor is the shared reply printed as this question's.
        assert!(!e.to_string().contains("Postgres"), "{e}");
        assert_eq!(answers(&s), before, "koto was asked: {:?}", s.writes());
        assert!(!kept_file(&s, &identity).exists());
        asked_again_and_answered(&s, &identity);
    }

    // The question between two such has a text of its own.
    let asked = ["Which region?", "Which store?", "Which region?"];
    let result = result_of(
        &asked,
        json!({"Which store?": "Postgres", "Which region?": "Postgres"}),
    );
    let s = Standin::new();
    let identity = refusing_question(&s);
    put(&s, &asked, result);
    let e = error_of(&mut answer_at(&s, &identity, "2"), 4);
    assert_eq!(e["kept"]["reply"], json!("Postgres"), "{e}");
}

/// An earlier version kept the shared reply for both. Its relay is refused,
/// and the question is the owner's again.
#[test]
fn a_reply_kept_from_two_questions_with_the_same_text_is_not_relayed() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    let asked = ["Which store?", "Which store?"];
    put(
        &s,
        &asked,
        result_of(&asked, json!({"Which store?": "Postgres"})),
    );
    let e = error_of(&mut relay(&s, &identity), 1);
    assert_eq!(e["field"], json!("same_text"), "{e}");
    assert!(
        e["message"].as_str().unwrap().contains("one at a time"),
        "{e}"
    );
    assert_eq!(settles(&s), 0, "{:?}", s.writes());
    asked_again_and_answered(&s, &identity);
}

/// Give the prompt in this harness session's record `headers`, by position.
fn headed(s: &Standin, headers: &[&str]) {
    edit_record(s, |rows| {
        for (q, h) in asked_of(rows).iter_mut().zip(headers) {
            q["header"] = json!(h);
        }
        shown_in_result(rows);
    });
}

/// A prompt whose header isn't this question's was put for another one, and
/// its reply is that one's, whatever koto would refuse it for: koto looks at
/// the time and other things before it looks at the header.
#[test]
fn a_pick_from_another_questions_prompt_is_not_kept() {
    let asked = ["Which store?", "Which region?"];
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    std::fs::remove_file(kept_file(&s, &identity)).unwrap();
    put(
        &s,
        &asked,
        result_of(&asked, json!({"Which store?": "Postgres"})),
    );
    headed(&s, &["#0123456789a", &header(&identity)]);
    refusing_question(&s);
    let e = error_of(&mut answer_at(&s, &identity, "1"), 4);
    assert_eq!(e["check"], json!("time"), "{e}");
    assert_eq!(e["cause_kind"], json!("refused"), "{e}");
    for field in ["kept", "root", "relay_command"] {
        assert!(e.get(field).is_none(), "{e}");
    }
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("didn't carry this question's header"), "{msg}");
    assert!(msg.contains("still open"), "{msg}");
    assert!(msg.contains("without --call and --position"), "{msg}");
    assert!(!e.to_string().contains("Postgres"), "{e}");
    assert!(!kept_file(&s, &identity).exists());
    std::fs::remove_file(s.data.join("fail")).unwrap();
    asked_again_and_answered(&s, &identity);

    // With its own header the pick is kept as before.
    let s = Standin::new();
    let identity = refusing_question(&s);
    let one = ["Which store?"];
    put(
        &s,
        &one,
        result_of(&one, json!({"Which store?": "Postgres"})),
    );
    headed(&s, &[&header(&identity)]);
    // A later prompt in the same session, put for another question, isn't the
    // one the pick came from.
    let path = s
        .root
        .join(format!("account/.claude/projects/p/{HID}.jsonl"));
    let mut text = std::fs::read_to_string(&path).unwrap();
    let mut later = json(text.lines().nth(1).unwrap().as_bytes());
    let block = &mut later["message"]["content"][0];
    block["id"] = json!("toolu_2");
    block["input"]["questions"][0]["header"] = json!("#0123456789a");
    text.push_str(&format!("{later}\n"));
    std::fs::write(&path, text).unwrap();
    let e = error_of(&mut answer_at(&s, &identity, "1"), 4);
    assert_eq!(e["kept"]["reply"], json!("Postgres"), "{e}");
}

/// koto's own header for the question decides when the one derived here isn't
/// the prompt's, and a read of it that fails vouches for nothing.
#[test]
fn a_header_only_koto_knows_is_the_questions_own() {
    let shown = json!({"v": 1, "prompt_header": "#0123456789a"}).to_string();
    for (show, kept) in [(shown.as_str(), true), ("not JSON", false)] {
        let s = Standin::new();
        let identity = refusing_question(&s);
        s.write("show/solo_000000000003", show);
        let one = ["Which store?"];
        put(
            &s,
            &one,
            result_of(&one, json!({"Which store?": "Postgres"})),
        );
        headed(&s, &["#0123456789a"]);
        let e = error_of(&mut answer_at(&s, &identity, "1"), 4);
        assert_eq!(e.get("kept").is_some(), kept, "{show}: {e}");
        assert_eq!(kept_file(&s, &identity).exists(), kept, "{show}: {e}");
    }
}

/// koto's own word that the prompt was another question's is enough when the
/// record here names no header.
#[test]
fn a_pick_koto_refuses_on_the_identity_check_is_not_kept() {
    let s = Standin::new();
    let identity = refusing_question(&s);
    s.write(
        "fail",
        "decisions answer|prompt_unverified|the prompt pointer fails the 'identity' check: the prompt carries another question's header\n",
    );
    let e = error_of(&mut answer_pick(&s, &identity), 4);
    assert_eq!(e["code"], json!("prompt_unverified"), "{e}");
    assert_eq!(e["cause_kind"], json!("refused"), "{e}");
    assert!(e.get("kept").is_none(), "{e}");
    assert!(e.get("relay_command").is_none(), "{e}");
    assert!(!e.to_string().contains("Postgres"), "{e}");
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("didn't carry this question's header"), "{msg}");
    assert!(msg.contains("still open"), "{msg}");
    assert!(!kept_file(&s, &identity).exists());
}

/// An earlier version kept such a reply. Its relay is refused, whether the
/// record still shows the other question's header or only koto's check says so.
#[test]
fn a_reply_kept_from_another_questions_prompt_is_not_relayed() {
    for (check, record) in [("time", true), ("identity", true), ("identity", false)] {
        let s = Standin::new();
        let identity = kept_pick(&s, Some("Postgres"));
        let path = kept_file(&s, &identity);
        let mut k = json(&std::fs::read(&path).unwrap());
        k["check"] = json!(check);
        std::fs::write(&path, k.to_string()).unwrap();
        if record {
            headed(&s, &["#0123456789a"]);
        } else {
            std::fs::remove_file(
                s.root
                    .join(format!("account/.claude/projects/p/{HID}.jsonl")),
            )
            .unwrap();
        }
        let row = format!("{check}, record={record}");
        let e = given_back(&s, &identity, "other_question", &row);
        assert!(
            e["message"].as_str().unwrap().contains("didn't carry"),
            "{row}: {e}"
        );
    }
}

/// A position the prompt doesn't have says nothing about what the owner did.
#[test]
fn an_unreadable_reply_is_not_called_unanswered() {
    let s = Standin::new();
    let identity = refusing_question(&s);
    answer_pick(&s, &identity);
    let e = error_of(&mut answer_at(&s, &identity, "4"), 4);
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("could be read"), "{msg}");
    assert!(!msg.contains("got no reply"), "{msg}");
    assert!(msg.contains("without --call and --position"), "{msg}");
    assert!(!kept_file(&s, &identity).exists());
}

/// With the harness record gone nothing can be compared, so a kept reply isn't
/// relayed, whichever check koto refused it on and whatever version kept it.
#[test]
fn a_kept_reply_whose_record_is_gone_is_not_relayed() {
    let null = Some(Value::Null);
    for (check, ask_again, gone, relayed) in [
        ("shape", null.clone(), true, false),
        ("time", null.clone(), true, false),
        ("time", Some(json!("not_counted")), true, false),
        ("time", None, true, false),
        ("result", null.clone(), true, false),
        ("content", null.clone(), true, false),
        // With the record there, it tells.
        ("time", None, false, true),
        ("content", None, false, true),
        ("result", null.clone(), false, true),
        ("shape", null, false, true),
    ] {
        let s = Standin::new();
        let identity = kept_pick(&s, Some("Postgres"));
        let row = format!("{check} {ask_again:?} gone={gone}");
        edit_kept(&s, &identity, |k| {
            k.insert("check".into(), json!(check));
            match ask_again {
                Some(v) => k.insert("ask_again".into(), v),
                None => k.remove("ask_again"),
            };
        });
        if gone {
            std::fs::remove_file(record_file(&s)).unwrap();
        }
        if relayed {
            relay(&s, &identity).assert().success();
            assert_eq!(settles(&s), 1, "{row}: {:?}", s.writes());
        } else {
            let e = given_back(&s, &identity, "unsure_reply", &row);
            let msg = e["message"].as_str().unwrap();
            for part in [
                "the record of the prompt",
                "is no longer on this machine",
                "can't be checked",
                "isn't lost: it stays kept",
                "will be asked again",
            ] {
                assert!(msg.contains(part), "{row}: {part}: {msg}");
            }
        }
    }
}

/// Change the kept entry of `identity` as an earlier version could have left it.
fn edit_kept(s: &Standin, identity: &str, edit: impl FnOnce(&mut serde_json::Map<String, Value>)) {
    let path = kept_file(s, identity);
    let mut k = json(&std::fs::read(&path).unwrap());
    edit(k.as_object_mut().unwrap());
    std::fs::write(&path, k.to_string()).unwrap();
}

/// The relay is refused with `field`, writes nothing, and the question is the
/// owner's again.
fn given_back(s: &Standin, identity: &str, field: &str, row: &str) -> Value {
    let before = std::fs::read(kept_file(s, identity)).unwrap();
    let out = relay(s, identity).output().unwrap();
    assert!(!out.status.success(), "{RELAYS}: {row}");
    assert_eq!(out.status.code(), Some(1), "{row}");
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["field"], json!(field), "{row}: {e}");
    assert!(!e.to_string().contains("Postgres"), "{row}: {e}");
    let after = std::fs::read(kept_file(s, identity)).unwrap();
    if record_file(s).exists() {
        let k = json(&after);
        assert_eq!(k["ask_again"], json!(field), "{row}: {k}");
    } else {
        // With no record the answer blocks nothing, so no mark is needed.
        assert!(after == before, "{row}: {}", json(&after));
        // The prompt the owner answers next is another call.
        edit_kept(s, identity, |k| {
            k.insert("call".into(), json!("toolu_0"));
        });
    }
    assert_eq!(settles(s), 0, "{row}: {:?}", s.writes());
    asked_again_and_answered(s, identity);
    e
}

/// What #3458 reports, for the failures of the cases below.
const KEEPS: &str = "keeps a reply whose prompt had other wording or options than the question";
const RELAYS: &str = "`--relayed` can close the question with it";

/// Ways a prompt under the question's own header can put something else.
const REWORDINGS: [&str; 6] = [
    "text",
    "label",
    "order",
    "one more",
    "one less",
    "no options",
];

fn reword(s: &Standin, how: &str) {
    edit_record(s, |rows| {
        let q = &mut asked_of(rows)[0];
        let options = q["options"].as_array_mut().unwrap();
        match how {
            "text" => {
                let was = q["question"].as_str().unwrap().to_string();
                let now = "Do you want lunch at noon?";
                q["question"] = json!(now);
                let result = &mut rows[2]["toolUseResult"];
                let reply = result["answers"][&was].clone();
                result["answers"] = json!({now: reply});
            }
            "label" => options[0]["label"] = json!("Drop the cache"),
            "order" => options.reverse(),
            "one more" => options.push(json!({"label": "Neither"})),
            "one less" => {
                options.pop();
            }
            "no options" => {
                q.as_object_mut().unwrap().remove("options");
            }
            _ => unreachable!("{how}"),
        }
        shown_in_result(rows);
    });
}

/// The owner saw another text or other options under this question's header, so
/// their pick isn't kept as its answer, whichever check koto refused it on:
/// koto looks at the time and the content before it looks at the wording.
#[test]
fn a_pick_from_a_reworded_prompt_is_not_kept() {
    for how in REWORDINGS {
        for check in ["time", "content", "question-text", "options"] {
            let row = format!("{how}, {check}");
            let s = Standin::new();
            let identity = kept_pick(&s, Some("Postgres"));
            std::fs::remove_file(kept_file(&s, &identity)).unwrap();
            reword(&s, how);
            headed(&s, &[&header(&identity)]);
            s.write(
                "fail",
                format!("decisions answer|prompt_unverified|the prompt pointer fails the '{check}' check: it differs\n"),
            );
            let e = error_of(&mut answer_at(&s, &identity, "1"), 4);
            assert!(e.get("kept").is_none(), "{KEEPS}: {row}: {e}");
            assert_eq!(e["check"], json!(check), "{row}: {e}");
            assert_eq!(e["cause_kind"], json!("refused"), "{row}: {e}");
            for field in ["root", "relay_command"] {
                assert!(e.get(field).is_none(), "{row}: {e}");
            }
            let msg = e["message"].as_str().unwrap();
            assert!(
                msg.contains("another text or other options"),
                "{row}: {msg}"
            );
            assert!(msg.contains("still open"), "{row}: {msg}");
            assert!(!e.to_string().contains("Postgres"), "{row}: {e}");
            assert!(!kept_file(&s, &identity).exists(), "{row}");
            std::fs::remove_file(s.data.join("fail")).unwrap();
            if check == "time" {
                asked_again_and_answered(&s, &identity);
            }
        }
    }
}

/// koto's word that the prompt was reworded is enough, though the record here
/// shows the question's own wording.
#[test]
fn a_pick_koto_calls_reworded_is_not_kept() {
    for check in ["question-text", "options"] {
        let s = Standin::new();
        let identity = refusing_question(&s);
        s.write(
            "fail",
            format!("decisions answer|prompt_unverified|the prompt pointer fails the '{check}' check: it differs\n"),
        );
        let e = error_of(&mut answer_pick(&s, &identity), 4);
        assert!(e.get("kept").is_none(), "{KEEPS}: {check}: {e}");
        assert!(!kept_file(&s, &identity).exists(), "{check}");
    }
}

/// How a question's content can fail to be read: koto prints nothing, prints
/// other bytes, refuses, doesn't hold it, or fails.
const UNREAD: [&str; 5] = ["empty", "other bytes", "refused", "missing", "failed"];

fn unread(s: &Standin, identity: &str, how: &str) {
    let file = s.data.join("content").join(identity.replace('/', "_"));
    match how {
        "empty" => std::fs::write(&file, "\n").unwrap(),
        "other bytes" => s.break_content(identity, Broken::FoundHere),
        "refused" => s.break_content(identity, Broken::Refused),
        "missing" => std::fs::remove_file(&file).unwrap(),
        "failed" => {
            let fail = s.data.join("fail");
            let mut lines = std::fs::read_to_string(&fail).unwrap_or_default();
            lines.push_str("decisions content read|store_error|the store can't be read\n");
            std::fs::write(&fail, lines).unwrap();
        }
        _ => unreachable!("{how}"),
    }
}

/// With nothing to compare the prompt with, nothing is kept.
#[test]
fn a_pick_is_not_kept_when_the_questions_content_cannot_be_read() {
    for how in UNREAD {
        let s = Standin::new();
        let identity = refusing_question(&s);
        put(
            &s,
            &["Which store?"],
            result_of(&["Which store?"], json!({"Which store?": "Postgres"})),
        );
        unread(&s, &identity, how);
        let e = error_of(&mut answer_at(&s, &identity, "1"), 4);
        assert_eq!(e["check"], json!("time"), "{how}: {e}");
        for field in ["kept", "relay_command"] {
            assert!(e.get(field).is_none(), "{how}: {e}");
        }
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("can't be told"), "{how}: {msg}");
        assert!(msg.contains("still open"), "{how}: {msg}");
        assert!(!kept_file(&s, &identity).exists(), "{how}");
    }
}

#[test]
fn a_pick_is_kept_when_its_content_is_found_on_the_second_read() {
    let s = Standin::new();
    let identity = refusing_question(&s);
    put(
        &s,
        &["Which store?"],
        result_of(&["Which store?"], json!({"Which store?": "Postgres"})),
    );
    s.content_not_found(&identity, Some(1));
    error_of(&mut answer_at(&s, &identity, "1"), 4);
    let kept = json(&std::fs::read(kept_file(&s, &identity)).unwrap());
    assert_eq!(kept["reply"], json!("Postgres"), "{kept}");
    assert_eq!(s.content_reads(&identity), 2, "{:?}", s.log());
}

#[test]
fn a_kept_reply_is_relayed_when_its_content_is_found_on_the_second_read() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    let before = s.content_reads(&identity);
    s.content_not_found(&identity, Some(1));
    relay(&s, &identity).assert().success();
    assert_eq!(settles(&s), 1, "{:?}", s.log());
    assert_eq!(s.content_reads(&identity) - before, 2, "{:?}", s.log());
}

/// An earlier version kept such replies, on whichever check koto had stopped
/// at. Their relay is refused and the question is asked again.
#[test]
fn a_reply_kept_from_a_reworded_prompt_is_not_relayed() {
    for how in REWORDINGS {
        for check in ["time", "content", "shape", "question-text", "options"] {
            let s = Standin::new();
            let identity = kept_pick(&s, Some("Postgres"));
            reword(&s, how);
            edit_kept(&s, &identity, |k| {
                k.insert("check".into(), json!(check));
                k.remove("ask_again");
            });
            given_back(&s, &identity, "other_wording", &format!("{how}, {check}"));
        }
    }
}

/// koto compared the wording for these entries, so its check is enough, with
/// the record gone or showing the question's own.
#[test]
fn a_reply_koto_called_reworded_is_not_relayed() {
    for check in ["question-text", "options"] {
        for gone in [true, false] {
            let s = Standin::new();
            let identity = kept_pick(&s, Some("Postgres"));
            edit_kept(&s, &identity, |k| {
                k.insert("check".into(), json!(check));
            });
            if gone {
                std::fs::remove_file(record_file(&s)).unwrap();
            }
            given_back(&s, &identity, "other_wording", &format!("{check} {gone}"));
        }
    }
}

/// Entries as an earlier version wrote them, without `prompt` and `ask_again`,
/// with a reply koto refused for its wording or for its header. None is
/// relayed, whatever this machine's record of the prompt shows, and each
/// question is put to the owner again.
#[test]
fn an_earlier_versions_entry_with_a_reply_koto_refused_is_not_relayed() {
    for (check, field) in [
        ("question-text", "other_wording"),
        ("identity", "other_question"),
    ] {
        for record in ["reworded", "gone", "its own"] {
            let s = Standin::new();
            let identity = kept_pick(&s, Some("Postgres"));
            let old = json!({
                "v": 1, "identity": identity, "harness_session": HID, "call": "toolu_1",
                "position": 1, "reply": "Postgres", "kept_at": "2026-01-01T00:00:00Z",
                "check": check, "message": "refused",
            });
            std::fs::write(kept_file(&s, &identity), old.to_string()).unwrap();
            // Until its relay is refused it is held, as any kept answer. This
            // writes the record anew.
            let e = error_of(&mut answer_pick(&s, &identity), 1);
            assert_eq!(e["field"], json!("kept"), "{check}, {record}: {e}");
            match record {
                "reworded" => reword(&s, "text"),
                "gone" => std::fs::remove_file(record_file(&s)).unwrap(),
                _ => {}
            }
            given_back(&s, &identity, field, &format!("{check}, {record}"));
        }
    }
}

/// With no content to compare, nothing is relayed. A koto that didn't answer
/// says nothing about the reply, so it stays kept for a relay once koto does.
#[test]
fn a_kept_reply_is_not_relayed_when_the_questions_content_cannot_be_read() {
    for how in UNREAD {
        let s = Standin::new();
        let identity = kept_pick(&s, Some("Postgres"));
        let file = s.data.join("content").join(identity.replace('/', "_"));
        let content = std::fs::read(&file).unwrap();
        unread(&s, &identity, how);
        let transient = ["empty", "failed"].contains(&how);
        let e = json(&relay(&s, &identity).assert().failure().get_output().stdout)["error"].clone();
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("still open"), "{how}: {e}");
        assert_eq!(settles(&s), 0, "{how}: {:?}", s.writes());
        let k = json(&std::fs::read(kept_file(&s, &identity)).unwrap());
        if transient {
            assert_eq!(e["identity"], json!(identity), "{how}: {e}");
            assert_eq!(k["ask_again"], Value::Null, "{how}: {k}");
        } else {
            assert_eq!(e["field"], json!("unsure_reply"), "{how}: {e}");
            assert_eq!(k["ask_again"], json!("unsure_reply"), "{how}: {k}");
        }
        // Once the content reads again the same relay closes the question.
        let _ = std::fs::remove_file(s.data.join("fail"));
        std::fs::write(&file, content).unwrap();
        relay(&s, &identity).assert().success();
        assert_eq!(settles(&s), 1, "{how}: {:?}", s.writes());
    }
}

/// Ways the question a prompt's result shows can differ from the one its call
/// put, as after a hook that rewrote the prompt before it was shown.
const RESULTS: [&str; 7] = [
    "text",
    "header",
    "label",
    "order",
    "one less",
    "no options",
    "multi-select",
];

/// Have the prompt's result show another question than its call.
fn differ(s: &Standin, how: &str) {
    edit_record(s, |rows| {
        let result = &mut rows[2]["toolUseResult"];
        let q = &mut result["questions"][0];
        match how {
            "text" => {
                let was = q["question"].as_str().unwrap().to_string();
                let now = "Do you want lunch at noon?";
                q["question"] = json!(now);
                let reply = result["answers"][&was].clone();
                result["answers"] = json!({now: reply});
            }
            "header" => q["header"] = json!("#0123456789a"),
            "label" => q["options"][0]["label"] = json!("Drop the cache"),
            "order" => q["options"].as_array_mut().unwrap().reverse(),
            "one less" => {
                q["options"].as_array_mut().unwrap().pop();
            }
            "no options" => {
                q.as_object_mut().unwrap().remove("options");
            }
            "multi-select" => q["multiSelect"] = json!(true),
            _ => unreachable!("{how}"),
        }
    });
}

/// The call puts the question as it is, and the result says the owner saw
/// something else. Which of the two they answered can't be told, so nothing is
/// kept, whichever check koto refused on: it looks the reply up by the call's
/// text, finds none and says `shape`.
#[test]
fn a_pick_is_not_kept_when_the_prompts_result_shows_another_question() {
    for how in RESULTS {
        for check in ["shape", "time"] {
            let row = format!("{how}, {check}");
            let s = Standin::new();
            let identity = kept_pick(&s, Some("Postgres"));
            std::fs::remove_file(kept_file(&s, &identity)).unwrap();
            headed(&s, &[&header(&identity)]);
            differ(&s, how);
            s.write(
                "fail",
                format!("decisions answer|prompt_unverified|the prompt pointer fails the '{check}' check: it differs\n"),
            );
            let e = error_of(&mut answer_at(&s, &identity, "1"), 4);
            assert!(e.get("kept").is_none(), "{row}: {e}");
            assert!(e.get("relay_command").is_none(), "{row}: {e}");
            let msg = e["message"].as_str().unwrap();
            assert!(
                msg.contains("call and its result show different questions"),
                "{row}: {msg}"
            );
            assert!(msg.contains("still open"), "{row}: {msg}");
            assert!(!e.to_string().contains("Postgres"), "{row}: {e}");
            assert!(!kept_file(&s, &identity).exists(), "{row}");
            std::fs::remove_file(s.data.join("fail")).unwrap();
            asked_again_and_answered(&s, &identity);
        }
    }
}

/// An earlier version kept such replies, and none of them is relayed. Neither
/// is one whose result holds no question at that place, or is text. The latter
/// shows no reply at all, so it blocks nothing and gets no mark.
#[test]
fn a_reply_kept_from_a_prompt_whose_result_shows_another_question_is_not_relayed() {
    for how in RESULTS {
        let s = Standin::new();
        let identity = kept_pick(&s, Some("Postgres"));
        headed(&s, &[&header(&identity)]);
        differ(&s, how);
        let e = given_back(&s, &identity, "unsure_reply", how);
        let msg = e["message"].as_str().unwrap();
        assert!(
            msg.contains("call and its result show different questions"),
            "{how}: {msg}"
        );
    }
    for how in ["no question", "refused"] {
        let s = Standin::new();
        let identity = kept_pick(&s, Some("Postgres"));
        edit_record(&s, |rows| match how {
            "no question" => rows[2]["toolUseResult"]["questions"] = json!([]),
            _ => rows[2]["toolUseResult"] = json!("User rejected tool use"),
        });
        if how != "no question" {
            let before = std::fs::read(kept_file(&s, &identity)).unwrap();
            let e = error_of(&mut relay(&s, &identity), 1);
            assert_eq!(e["field"], json!("card"), "{how}: {e}");
            assert_eq!(e["check"], json!("unreadable"), "{how}: {e}");
            assert!(!e.to_string().contains("Postgres"), "{how}: {e}");
            let after = std::fs::read(kept_file(&s, &identity)).unwrap();
            assert!(after == before, "{how}: {}", json(&after));
            assert_eq!(settles(&s), 0, "{how}: {:?}", s.writes());
            // The prompt the owner answers next is another call.
            edit_kept(&s, &identity, |k| {
                k.insert("call".into(), json!("toolu_0"));
            });
            asked_again_and_answered(&s, &identity);
            continue;
        }
        let e = given_back(&s, &identity, "unsure_reply", how);
        let msg = e["message"].as_str().unwrap();
        assert!(msg.contains("result can't be read"), "{how}: {msg}");
    }
}

/// The harness writes the same question on both, and adds to the result or
/// leaves out of the call what says nothing about what the owner saw.
#[test]
fn what_the_harness_adds_to_a_result_keeps_the_reply() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    std::fs::remove_file(kept_file(&s, &identity)).unwrap();
    headed(&s, &[&header(&identity)]);
    edit_record(&s, |rows| {
        let result = &mut rows[2]["toolUseResult"];
        result["annotations"] = json!({});
        let q = &mut result["questions"][0];
        q["multiSelect"] = json!(false);
        q["options"][0]["preview"] = json!("a preview");
    });
    s.write(
        "fail",
        "decisions answer|prompt_unverified|the prompt pointer fails the 'time' check: it came first\n",
    );
    let e = error_of(&mut answer_at(&s, &identity, "1"), 4);
    assert_eq!(e["kept"]["reply"], json!("Postgres"), "{e}");
    std::fs::remove_file(s.data.join("fail")).unwrap();
    relay(&s, &identity).assert().success();
    assert_eq!(settles(&s), 1, "{:?}", s.writes());
}

/// A record that holds the reply and not the call it answers can't show what
/// the owner was asked, so nothing is kept or relayed from it.
#[test]
fn a_reply_whose_call_is_not_in_the_record_is_neither_kept_nor_relayed() {
    let no_call = |s: &Standin| edit_record(s, |rows| rows[1]["message"]["content"] = json!([]));
    let s = Standin::new();
    let identity = refusing_question(&s);
    let asked = ["Which store?"];
    put(
        &s,
        &asked,
        result_of(&asked, json!({"Which store?": "Postgres"})),
    );
    no_call(&s);
    let e = error_of(&mut answer_at(&s, &identity, "1"), 4);
    assert!(e.get("kept").is_none(), "{e}");
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("prompt can't be read"), "{msg}");
    assert!(!kept_file(&s, &identity).exists());

    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    no_call(&s);
    let before = std::fs::read(kept_file(&s, &identity)).unwrap();
    let e = error_of(&mut relay(&s, &identity), 1);
    assert_eq!(e["field"], json!("card"), "{e}");
    assert_eq!(e["check"], json!("no-call"), "{e}");
    assert_eq!(e["kept_not_read"][0]["identity"], json!(identity), "{e}");
    assert!(!e.to_string().contains("Postgres"), "{e}");
    let after = std::fs::read(kept_file(&s, &identity)).unwrap();
    assert!(after == before, "{}", json(&after));
    assert_eq!(settles(&s), 0, "{:?}", s.writes());
    // A new prompt has a call of its own, while the stand-in calls each one
    // toolu_1. Under one name the new prompt would be the missing one, back.
    edit_kept(&s, &identity, |k| {
        k.insert("call".into(), json!("toolu_0"));
        k.insert("prompt".into(), json!(format!("{HID}/toolu_0/1")));
    });
    asked_again_and_answered(&s, &identity);
}

/// Without `--call` the prompt is found by its header, which a reworded one
/// carries too. With koto printing no content, nothing can be compared.
#[test]
fn a_reworded_pick_found_by_its_header_is_not_kept_when_the_content_reads_empty() {
    for how in ["text", "label"] {
        let s = Standin::new();
        let identity = refusing_question(&s);
        let asked = ["Which store?"];
        put(
            &s,
            &asked,
            result_of(&asked, json!({"Which store?": "Postgres"})),
        );
        reword(&s, how);
        headed(&s, &[&header(&identity)]);
        unread(&s, &identity, "empty");
        let mut c = s.cmd(&["answer", &identity, "--in", "solo"]);
        c.env("CLAUDE_CODE_SESSION_ID", HID);
        let e = error_of(&mut c, 4);
        assert!(e.get("kept").is_none(), "{how}: {e}");
        assert!(!e.to_string().contains("Postgres"), "{how}: {e}");
        assert!(!kept_file(&s, &identity).exists(), "{how}");
        assert_eq!(answers(&s), 1, "{how}: {:?}", s.writes());
    }
}

/// The reply kept last is the owner's newest word.
#[test]
fn a_later_refused_pick_replaces_the_kept_one() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    s.write("counts", "false");
    relay(&s, &identity).assert().code(5);
    refusing_question(&s);
    let e = error_of(&mut answer_with(&s, &identity, "SQLite"), 4);
    assert_eq!(e["kept"]["reply"], json!("SQLite"), "{e}");
    let k = json(&std::fs::read(kept_file(&s, &identity)).unwrap());
    assert_eq!(k["reply"], json!("SQLite"), "{k}");
}

/// The kept answer is spent only by an answer that reads as verified.
#[test]
fn an_answer_that_reads_unverified_leaves_the_kept_one() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    s.write("counts", "false");
    relay(&s, &identity).assert().code(5);
    s.write(
        "show-answer.json",
        json!({"v": 1, "id": "000000000009", "session": "solo", "reading": "unverified", "decision": {"text": "Postgres"}}).to_string(),
    );
    let e = error_of(&mut answer_pick(&s, &identity), 5);
    assert_eq!(e["code"], json!("not_verified"), "{e}");
    assert!(kept_file(&s, &identity).exists());
}

/// The question was closed another way after the owner closed the card, or
/// after a reply that isn't its own was kept. It isn't open, so nobody is told
/// to ask it again.
#[test]
fn a_kept_entry_that_cannot_be_relayed_says_when_the_question_has_closed() {
    for (reply, headers) in [(None, None), (Some("Postgres"), Some("#0123456789a"))] {
        let s = Standin::new();
        let identity = kept_pick(&s, reply);
        if let Some(h) = headers {
            headed(&s, &[h]);
        }
        close_as_withdrawn(&s, &identity);
        let before = std::fs::read(kept_file(&s, &identity)).unwrap();
        let e = error_of(&mut relay(&s, &identity), 8);
        assert_eq!(e["code"], json!("question_closed"), "{e}");
        assert_eq!(e["state"], json!("withdrawn"), "{e}");
        assert!(
            !e["message"].as_str().unwrap().contains("still open"),
            "{e}"
        );
        assert_eq!(settles(&s), 0, "{:?}", s.writes());
        assert_eq!(std::fs::read(kept_file(&s, &identity)).unwrap(), before);
    }
}

/// A closed question whose content koto doesn't give isn't settled either: the
/// prompt was compared with nothing.
#[test]
fn a_kept_reply_to_a_closed_question_is_not_relayed_uncompared() {
    for how in ["empty", "failed"] {
        let s = Standin::new();
        let identity = kept_pick(&s, Some("Postgres"));
        close_as_withdrawn(&s, &identity);
        unread(&s, &identity, how);
        let before = std::fs::read(kept_file(&s, &identity)).unwrap();
        let e = error_of(&mut relay(&s, &identity), 8);
        assert_eq!(e["code"], json!("question_closed"), "{how}: {e}");
        assert_eq!(settles(&s), 0, "{how}: {:?}", s.writes());
        assert_eq!(std::fs::read(kept_file(&s, &identity)).unwrap(), before);
    }
}

/// koto's history of `identity` says it was withdrawn.
fn close_as_withdrawn(s: &Standin, identity: &str) {
    let key = format!("history/{}", identity.replace('/', "_"));
    let h = std::fs::read_to_string(s.data.join(&key)).unwrap();
    let open = "\"open\":true,\"answer\":null";
    assert!(h.contains(open), "{h}");
    s.write(
        &key,
        h.replace(
            open,
            "\"open\":false,\"answer\":{\"outcome\":\"withdrawn\",\"id\":\"000000000009\"}",
        ),
    );
}

/// Asked again after a relay that didn't count, the owner closes the card:
/// their earlier answer isn't replaced by nothing.
#[test]
fn a_card_with_no_reply_does_not_replace_a_kept_answer() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    s.write("counts", "false");
    relay(&s, &identity).assert().code(5);
    s.write(
        "fail",
        "decisions answer|prompt_unverified|the prompt pointer fails the 'result' check: not the user's reply\n",
    );
    put(&s, &["Which store?"], json!("User rejected tool use"));
    let e = error_of(&mut answer_at(&s, &identity, "1"), 1);
    // `kept` would say that the owner isn't asked again.
    for field in ["kept", "relay_command"] {
        assert!(e.get(field).is_none(), "{e}");
    }
    assert_eq!(e["kept_before"]["reply"], json!("Postgres"), "{e}");
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("still open"), "{msg}");
    assert!(msg.contains("The answer kept before stays kept."), "{msg}");
    let k = json(&std::fs::read(kept_file(&s, &identity)).unwrap());
    assert_eq!(k["reply"], json!("Postgres"), "{k}");
    std::fs::remove_file(s.data.join("fail")).unwrap();
    asked_again_and_answered(&s, &identity);
}

#[test]
fn answer_and_render_refuse_alike_with_nobody_attending() {
    // The record answer reads isn't there, in a session that reads as
    // unattended: nobody can be shown attending. render in each form and
    // answer give the same exit and code.
    let s = Standin::new();
    owner_question(&s);
    for args in [
        vec!["render", "--person", "owner"],
        vec!["render", "sid-solo/000000000003"],
        vec!["render", "--need", "sid-solo/000000000003"],
        vec![
            "answer",
            "sid-solo/000000000003",
            "--in",
            "solo",
            "--call",
            "toolu_1",
            "--position",
            "1",
        ],
    ] {
        let out = s
            .cmd(&args)
            .env("CLAUDE_CODE_SESSION_ID", HID)
            .env("CLAUDE_CODE_SESSION_ATTENDED", "0")
            .assert()
            .code(9)
            .get_output()
            .clone();
        let j = json(&out.stdout);
        assert_eq!(j["error"]["code"], json!("no_person_turn"), "{args:?}: {j}");
    }
    assert_eq!(answers(&s), 0);
}

/// `answer` of solo's question with this machine's trust list and the
/// combined read naming the machine solo raised it on.
fn answer_across(s: &Standin, raised_on: &str, own: Value) -> assert_cmd::Command {
    s.fleet_koto();
    s.write(
        "trust.json",
        json!({"v": 1, "machine": "here", "own": own, "trusted": [], "removed": []}).to_string(),
    );
    s.fleet(
        None,
        &[item(
            "sid-solo/000000000001",
            "solo",
            raised_on,
            "person:owner",
        )],
        &[],
    );
    let anchor = format!("anchor-{HID}");
    s.write(
        "show-answer.json",
        json!({"v": 1, "id": "000000000009", "session": anchor, "reading": "verified", "decision": {"text": "Postgres"}}).to_string(),
    );
    answer_from_harness(s)
}

#[test]
fn a_keyless_answer_to_a_question_raised_on_another_machine_is_refused_naming_it() {
    let s = Standin::new();
    let out = answer_across(&s, "there", Value::Null)
        .assert()
        .code(1)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("key"), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(
        msg.contains("there") && msg.contains("koto owner trust"),
        "{msg}"
    );
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_keyless_answer_on_the_raising_machine_is_recorded() {
    let s = Standin::new();
    answer_across(&s, "here", Value::Null).assert().success();
    assert_eq!(
        s.writes()
            .iter()
            .filter(|l| l.starts_with("decisions answer"))
            .count(),
        1
    );
}

#[test]
fn an_answer_across_machines_with_an_enrolled_key_is_recorded() {
    let s = Standin::new();
    answer_across(&s, "there", json!({"fingerprint": "k1"}))
        .assert()
        .success();
    assert_eq!(
        s.writes()
            .iter()
            .filter(|l| l.starts_with("decisions answer"))
            .count(),
        1
    );
}

/// A keyless `answer` whose check couldn't read: refused naming the read,
/// nothing written.
fn assert_refused_naming(s: &Standin, c: &mut assert_cmd::Command, read: &str) {
    let out = c.assert().code(1).get_output().clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("key"), "{j}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains(read), "{msg}");
    assert!(msg.contains("nothing was recorded"), "{msg}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn an_answer_is_refused_when_the_trust_list_cannot_be_read() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    s.write(
        "fail",
        "owner trust|store_locked|the store is locked by another process\n",
    );
    assert_refused_naming(&s, &mut c, "koto owner trust --list");
}

#[test]
fn a_keyless_answer_is_refused_when_the_combined_read_fails() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    s.write(
        "fail",
        "decisions open --person|store_locked|the store is locked by another process\n",
    );
    assert_refused_naming(&s, &mut c, "combined read at solo");
}

#[test]
fn a_keyless_answer_to_an_unlisted_question_is_refused_when_part_of_the_tree_went_unread() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    s.fleet(
        None,
        &[],
        &[json!({"machine": "host-b", "part": "anchor-far", "reason": "unreachable"})],
    );
    assert_refused_naming(&s, &mut c, "couldn't reach anchor-far on host-b");
}

#[test]
fn a_keyless_answer_to_an_open_question_the_combined_read_does_not_list_is_refused() {
    // The combined read reached the whole tree and doesn't list the open
    // question, and koto names no machine for it, so the key check fails
    // closed. A closed question it doesn't list is left to koto's own answer
    // checks; scripts/question-commands_test.sh shows that on real koto.
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    s.fleet(None, &[], &[]);
    assert_refused_naming(
        &s,
        &mut c,
        "doesn't list sid-solo/000000000001, which is still open",
    );
}

// The combined read behind the key check, when it is slow (shirabe#3192). It
// is kept, and runs outside the 20 seconds `answer`'s other reads share.

/// The one `decisions answer` call made, exactly as logged.
fn the_answer(s: &Standin) -> String {
    let mut w: Vec<String> = s
        .writes()
        .into_iter()
        .filter(|l| l.starts_with("decisions answer"))
        .collect();
    assert_eq!(w.len(), 1, "{w:?}");
    w.remove(0)
}

/// How many combined reads were made.
fn fleet_reads(s: &Standin) -> usize {
    s.log()
        .iter()
        .filter(|l| l.starts_with("decisions open --person"))
        .count()
}

/// What a keyless `answer` with no --in records when every read is quick.
fn the_quick_answer() -> String {
    let s = Standin::new();
    answer_across(&s, "here", Value::Null).assert().success();
    the_answer(&s)
}

/// The not-recorded error `c` exits 10 with, nothing written.
fn not_recorded(s: &Standin, c: &mut assert_cmd::Command, cause: &str) -> Value {
    let out = c.assert().code(10).get_output().clone();
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["code"], json!("not_recorded"), "{e}");
    assert_eq!(e["cause"]["code"], json!(cause), "{e}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
    // Whatever stopped it, the pick isn't lost with the turn.
    let msg = e["message"].as_str().unwrap();
    assert!(
        msg.contains("owed, not lost")
            && msg.contains("It works in a later turn too")
            && !msg.contains("only in this turn"),
        "{msg}"
    );
    e
}

/// Run the error's `retry_command`, split as a shell splits it, from the same
/// harness session and environment.
fn retry_of(s: &Standin, c: &assert_cmd::Command, e: &Value) -> assert_cmd::assert::Assert {
    let line = e["retry_command"].as_str().unwrap();
    assert!(!line.contains('\''), "{line}");
    let retry: Vec<&str> = line.split(' ').collect();
    assert_eq!(json!(retry), e["retry"], "{e}");
    assert_eq!(&retry[..3], ["shirabe", "question", "answer"], "{e}");
    let mut again = s.cmd(&retry[2..]);
    for (k, v) in c.get_envs() {
        match v {
            Some(v) => again.env(k, v),
            None => again.env_remove(k),
        };
    }
    again.assert()
}

#[test]
fn an_answer_is_recorded_when_the_combined_read_outlasts_the_shared_limit() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    s.write("slow", "decisions open --person|21\n");
    c.assert().success();
    assert_eq!(the_answer(&s), the_quick_answer());
}

#[test]
fn a_slow_combined_read_still_refuses_a_keyless_answer_raised_elsewhere() {
    let s = Standin::new();
    let mut c = answer_across(&s, "there", Value::Null);
    s.write("slow", "decisions open --person|21\n");
    assert_refused_naming(&s, &mut c, "was raised on the machine there");
}

#[test]
fn a_combined_read_stopped_at_its_cap_names_a_retry_that_records_the_answer() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    c.env("SHIRABE_KOTO_READ_TIMEOUT", "2");
    s.write("slow", "decisions open --person|3\n");
    let e = not_recorded(&s, &mut c, "koto_timeout");
    let line = e["retry_command"].as_str().unwrap();
    assert!(line.ends_with("--call-timeout 10 --read-timeout 8"), "{e}");
    let msg = e["message"].as_str().unwrap();
    assert!(
        msg.contains("2-second cap")
            && msg.contains(line)
            && msg.contains("8 seconds instead of 2")
            && msg.contains("Allow the command 148 seconds"),
        "{msg}"
    );
    // One combined read per run, never a second.
    assert_eq!(fleet_reads(&s), 1);
    // koto is no quicker and the variable still says 2 seconds: the retry
    // works because of what it carries.
    retry_of(&s, &c, &e).success();
    assert_eq!(the_answer(&s), the_quick_answer());
    assert_eq!(fleet_reads(&s), 2);
}

#[test]
fn the_seconds_to_allow_are_summed_from_the_limits_in_force() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    c.env("SHIRABE_KOTO_READ_TIMEOUT", "2");
    c.env("SHIRABE_KOTO_CALL_TIMEOUT", "20");
    s.write("slow", "decisions open --person|4\n");
    let e = not_recorded(&s, &mut c, "koto_timeout");
    // The retry's 8 for the combined read, 220 for the reads that share a
    // limit, and three calls of 20. It carries the 20, so it takes as long
    // from a shell without the variable.
    let line = e["retry_command"].as_str().unwrap();
    assert!(
        line.ends_with("--call-timeout 20 --read-timeout 8"),
        "{line}"
    );
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("Allow the command 288 seconds. "), "{msg}");
}

#[test]
fn the_seconds_to_allow_are_the_longer_ones_the_retry_carries() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    c.env("SHIRABE_KOTO_CALL_TIMEOUT", "2");
    s.write("sleep", "session list\n");
    let e = not_recorded(&s, &mut c, "koto_timeout");
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("set SHIRABE_KOTO_CALL_TIMEOUT=6 "), "{msg}");
    let line = e["retry_command"].as_str().unwrap();
    assert!(line.ends_with("--call-timeout 6"), "{line}");
    // 80 for the combined read, 66 for the reads that share a limit, and
    // three calls of 6.
    assert!(msg.contains("Allow the command 164 seconds. "), "{msg}");
}

#[test]
fn a_trust_list_out_of_time_names_the_longer_limit_and_never_a_safe_repeat() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    c.env("SHIRABE_KOTO_CALL_TIMEOUT", "2");
    s.write("sleep", "owner trust\n");
    let out = c.assert().code(1).get_output().clone();
    let e = json(&out.stdout)["error"].clone();
    let msg = e["message"].as_str().unwrap();
    assert!(
        msg.contains("set SHIRABE_KOTO_CALL_TIMEOUT=6 ") && msg.contains("it isn't lost"),
        "{msg}"
    );
    assert!(!msg.contains("running the command again is safe"), "{msg}");
}

#[test]
fn a_retry_with_a_longer_read_makes_the_same_check() {
    let s = Standin::new();
    let mut c = answer_across(&s, "there", Value::Null);
    c.env("SHIRABE_KOTO_READ_TIMEOUT", "2");
    s.write("slow", "decisions open --person|3\n");
    let e = not_recorded(&s, &mut c, "koto_timeout");
    let out = retry_of(&s, &c, &e).code(1).get_output().clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("key"), "{j}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn no_printed_retry_can_outlast_ten_minutes() {
    // The variable may ask for up to an hour, whichever read stopped. A
    // stopped combined read's own retry is held to the same limit by the unit
    // test of its time.
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    c.env("SHIRABE_KOTO_READ_TIMEOUT", "3600");
    s.write("sleep", "session list\n");
    let e = not_recorded(&s, &mut c, "koto_timeout");
    let line = e["retry_command"].as_str().unwrap();
    // The longer calls come out of the combined read's 540.
    assert!(
        line.ends_with("--call-timeout 30 --read-timeout 170"),
        "{e}"
    );
    let msg = e["message"].as_str().unwrap();
    assert!(msg.contains("Allow the command 590 seconds"), "{msg}");
    s.write("sleep", "");
    retry_of(&s, &c, &e).success();
    assert_eq!(the_answer(&s), the_quick_answer());
}

#[test]
fn answers_combined_read_asks_koto_for_its_whole_cap_only_when_it_can() {
    for offered in [true, false] {
        let s = Standin::new();
        let mut c = answer_across(&s, "here", Value::Null);
        if offered {
            s.write("deadline-flag", "");
        }
        c.assert().success();
        let open: Vec<String> = s
            .log()
            .into_iter()
            .filter(|l| l.starts_with("decisions open --person"))
            .collect();
        assert_eq!(open.len(), 1, "{open:?}");
        assert_eq!(open[0].contains("--deadline-secs 80"), offered, "{open:?}");
    }
}

#[test]
fn a_combined_read_koto_stops_at_its_deadline_leaves_the_answer_owed() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    c.args(["--read-timeout", "1"]);
    s.write("deadline-flag", "");
    s.write("sleep", "decisions open --person\n");
    let e = not_recorded(&s, &mut c, "koto_timeout");
    s.write("sleep", "");
    retry_of(&s, &c, &e).success();
    assert_eq!(the_answer(&s), the_quick_answer());
}

#[test]
fn a_timeout_flag_outside_its_range_is_refused_before_any_koto_call() {
    for (flag, past) in [("--read-timeout", "541"), ("--call-timeout", "3601")] {
        for bad in ["0", past, "1.5", "soon"] {
            let s = Standin::new();
            let mut c = answer_across(&s, "here", Value::Null);
            c.args([flag, bad]).assert().code(2);
            assert!(s.log().is_empty(), "{flag} {bad}: {:?}", s.log());
        }
    }
}

/// A keyless `answer` refused naming `read`, its message saying the pick
/// isn't recorded and that the same command can record it later, and its
/// fields carrying that command. Returns the error.
fn assert_run_again(s: &Standin, c: &mut assert_cmd::Command, read: &str) -> Value {
    assert_refused_naming(s, c, read);
    let e = json(&c.output().unwrap().stdout)["error"].clone();
    assert_eq!(e["code"], json!("refused"), "{e}");
    assert_eq!(e["owed"], json!(true), "{e}");
    assert_eq!(e["identity"], json!("sid-solo/000000000001"), "{e}");
    assert_eq!(e["cause_kind"], json!("unread"), "{e}");
    assert_eq!(e["retry_from"], json!("harness_session"), "{e}");
    assert_eq!(e["harness_session"], json!(HID), "{e}");
    assert!(e["retry_command"].is_string(), "{e}");
    assert!(e.get("raised_on").is_none(), "{e}");
    let msg = e["message"].as_str().unwrap();
    assert!(
        msg.contains(
            "The owner's pick isn't recorded, and it isn't lost: run the same command again"
        ),
        "{msg}"
    );
    assert!(!msg.contains("has to be asked again"), "{msg}");
    e
}

#[test]
fn a_key_refusals_retry_records_the_pick_once_the_read_works() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    s.write(
        "fail",
        "owner trust|store_locked|the store is locked by another process\n",
    );
    let e = assert_run_again(&s, &mut c, "koto owner trust --list");
    s.write("fail", "");
    retry_of(&s, &c, &e).success();
    assert_eq!(the_answer(&s), the_quick_answer());
}

#[test]
fn a_key_refusal_no_retry_can_change_carries_none() {
    // Raised on another machine: the read worked, and says so.
    let s = Standin::new();
    let out = answer_across(&s, "there", Value::Null)
        .assert()
        .code(1)
        .get_output()
        .clone();
    let e = json(&out.stdout)["error"].clone();
    assert_eq!(e["field"], json!("key"), "{e}");
    assert_eq!(e["raised_on"], json!("there"), "{e}");
    assert_eq!(e["cause_kind"], json!("refused"), "{e}");
    for field in ["owed", "retry", "retry_command"] {
        assert!(e.get(field).is_none(), "{field}: {e}");
    }
}

#[test]
fn a_partial_tree_without_the_question_says_to_run_it_again() {
    // koto ended its own walk early and named the part it left out, which is
    // the one the question is in.
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    s.fleet(
        None,
        &[],
        &[json!({"machine": "here", "part": "solo", "reason": "the listing passed its 20 s deadline before this was read"})],
    );
    assert_run_again(&s, &mut c, "couldn't reach solo on here");
}

#[test]
fn a_partial_tree_that_lists_the_question_records_the_answer() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    s.fleet(
        None,
        &[item(
            "sid-solo/000000000001",
            "solo",
            "here",
            "person:owner",
        )],
        &[json!({"machine": "host-b", "part": "anchor-far", "reason": "unreachable"})],
    );
    c.assert().success();
    assert_eq!(the_answer(&s), the_quick_answer());
}

#[test]
fn a_trust_list_that_runs_out_of_time_says_to_run_it_again() {
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    s.write("sleep", "owner trust\n");
    assert_run_again(&s, &mut c, "koto owner trust --list");
}

#[test]
fn a_hierarchy_read_after_a_slow_combined_read_has_the_whole_shared_limit() {
    // 17 seconds of the combined read and 5 of the hierarchy read pass the 20
    // the other reads share; charged only its own 5, the second one answers.
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    // With the anchor there already, koto is asked what it holds.
    listed_anchor(&s);
    holds(&s, &["solo"]);
    s.write("slow", "decisions open --person|17\nsession hierarchy|5\n");
    let t = std::time::Instant::now();
    c.assert().success();
    assert!(
        t.elapsed() > std::time::Duration::from_secs(21),
        "{:?}",
        t.elapsed()
    );
    let log = s.log();
    let at = |p: &str| log.iter().position(|l| l.starts_with(p));
    let (combined, hierarchy) = (at("decisions open --person"), at("session hierarchy"));
    assert!(combined.is_some() && combined < hierarchy, "{log:?}");
    assert_eq!(the_answer(&s), the_quick_answer());
}

#[test]
fn the_reads_after_a_slow_combined_read_keep_their_own_limit() {
    // The combined read's time is given back, not the limit lifted: a hung
    // read after it is still stopped.
    let s = Standin::new();
    let mut c = answer_across(&s, "here", Value::Null);
    s.write("slow", "decisions open --person|3\n");
    s.write("sleep", "session list\n");
    let t = std::time::Instant::now();
    let e = not_recorded(&s, &mut c, "koto_timeout");
    assert!(
        t.elapsed() < std::time::Duration::from_secs(45),
        "{:?}",
        t.elapsed()
    );
    s.write("sleep", "");
    retry_of(&s, &c, &e).success();
    assert_eq!(the_answer(&s), the_quick_answer());
}

// ---------------------------------------------------------------------------
// A session whose host shows its prompts, and a prompt nobody answered

const UNATTENDED: (&str, &str) = ("CLAUDE_CODE_SESSION_ATTENDED", "0");
const QUESTION_HOST: &str = "SHIRABE_QUESTION_HOST";

/// solo's question served, and a koto that takes any answer to it.
fn willing_question(s: &Standin) -> String {
    s.fleet_koto();
    s.write("typed-flag", "");
    s.write(
        "show-answer.json",
        json!({"v": 1, "id": "000000000009", "session": "solo", "reading": "verified", "decision": {"text": "Postgres"}}).to_string(),
    );
    s.serve("solo", "000000000003", &stored_of(&good()), "")
}

/// Record a prompt in this harness session that the person answered with
/// `reply`, in a turn that starts with an entry labelled `labels`: the first
/// of the session, or its second.
fn answered_in(s: &Standin, reply: &str, index: u64, labels: Value) {
    let asked = ["Which store?"];
    put(s, &asked, result_of(&asked, json!({"Which store?": reply})));
    edit_record(s, |rows| {
        rows[2]["permissionDecision"] = json!({"decision": "accept", "source": "user_temporary"});
        let first = rows[0].clone();
        let start = rows[0].as_object_mut().unwrap();
        for k in ["turnOrigin", "origin", "promptSource"] {
            start.remove(k);
        }
        start.extend(labels.as_object().unwrap().clone());
        start["turnPosition"] = json!({"promptIndex": index, "turnIndex": index});
        if index > 1 {
            let mut brief = first;
            brief["promptId"] = json!("P0");
            brief["turnPromptId"] = json!("P0");
            rows.insert(0, brief);
        }
    });
}

/// A message its host passed in without saying who sent it.
fn unstated() -> Value {
    json!({"turnOrigin": "sdk", "promptSource": "sdk"})
}

fn notice() -> Value {
    json!({"turnOrigin": "task_notification", "origin": {"kind": "task-notification"}, "promptSource": "system"})
}

#[test]
fn a_hosted_unattended_session_records_a_pick_and_a_text_in_any_turn() {
    for (what, index, labels) in [("first message", 1, unstated()), ("notice", 2, notice())] {
        for reply in ["Postgres", "neither, use a file"] {
            let s = Standin::new();
            let identity = willing_question(&s);
            answered_in(&s, reply, index, labels.clone());
            // render asks there, and answer records it.
            let mut c = s.cmd(&["render", &identity]);
            c.env("CLAUDE_CODE_SESSION_ID", HID)
                .env(UNATTENDED.0, UNATTENDED.1)
                .env(QUESTION_HOST, HID);
            let out = c.output().unwrap();
            assert!(
                out.status.success(),
                "{what}: {}",
                String::from_utf8_lossy(&out.stdout)
            );
            let mut c = answer_at(&s, &identity, "1");
            c.env(UNATTENDED.0, UNATTENDED.1).env(QUESTION_HOST, HID);
            let out = c.output().unwrap();
            assert!(
                out.status.success(),
                "{what}, {reply}: {}",
                String::from_utf8_lossy(&out.stdout)
            );
            assert_eq!(answers(&s), 1, "{what}, {reply}: {:?}", s.writes());

            // Without a value that names this session, neither command does.
            for host in [None, Some(""), Some("harness-two")] {
                for args in [
                    &["render", &identity][..],
                    &[
                        "answer",
                        &identity,
                        "--in",
                        "solo",
                        "--call",
                        "toolu_1",
                        "--position",
                        "1",
                    ],
                ] {
                    let mut c = s.cmd(args);
                    c.env("CLAUDE_CODE_SESSION_ID", HID)
                        .env(UNATTENDED.0, UNATTENDED.1);
                    if let Some(host) = host {
                        c.env(QUESTION_HOST, host);
                    }
                    let e = error_of(&mut c, 9);
                    assert_eq!(e["code"], json!("no_person_turn"), "{what} {host:?}: {e}");
                }
            }
            assert_eq!(answers(&s), 1, "{what}, {reply}: {:?}", s.writes());
        }
    }
}

#[test]
fn a_hosted_unattended_session_records_nothing_it_cannot_place() {
    let hosted = |s: &Standin, identity: &str| {
        let mut c = answer_at(s, identity, "1");
        c.env(UNATTENDED.0, UNATTENDED.1).env(QUESTION_HOST, HID);
        c
    };
    // The result has no turn id.
    let s = Standin::new();
    let identity = willing_question(&s);
    answered_in(&s, "Postgres", 1, unstated());
    edit_record(&s, |rows| {
        rows[2].as_object_mut().unwrap().remove("promptId");
    });
    let e = error_of(&mut hosted(&s, &identity), 9);
    assert_eq!(e["code"], json!("no_person_turn"), "{e}");
    // The record is kept where koto doesn't read it.
    answered_in(&s, "Postgres", 1, unstated());
    let mut c = hosted(&s, &identity);
    c.env("CLAUDE_CONFIG_DIR", s.root.join("elsewhere"));
    let e = error_of(&mut c, 9);
    assert_eq!(e["code"], json!("no_person_turn"), "{e}");
    // There is no record.
    std::fs::remove_file(record_file(&s)).unwrap();
    let e = error_of(&mut hosted(&s, &identity), 9);
    assert_eq!(e["code"], json!("no_person_turn"), "{e}");
    assert_eq!(answers(&s), 0, "{:?}", s.writes());
    assert!(!kept_file(&s, &identity).exists());
}

/// Ways a prompt comes back without the person's answer, and the case the
/// refusal names.
const NO_ANSWER: [(&str, &str); 7] = [
    ("denied", "denied"),
    ("marked", "unanswered"),
    ("left out", "unanswered"),
    ("program", "source"),
    ("setting", "source"),
    ("unnamed", "source"),
    ("no result", "no-result"),
];

/// Have the prompt in the record come back `how`. Its result is the last row.
fn unanswer(s: &Standin, how: &str) {
    let text = own_question(s)["question"].as_str().unwrap().to_string();
    edit_record(s, |rows| {
        let last = rows.last_mut().unwrap();
        match how {
            "denied" => {
                last["message"]["content"][0]["is_error"] = json!(true);
                last["permissionDecision"] = json!({"decision": "reject", "source": "user_reject"});
                last["toolUseResult"] = json!("User rejected tool use");
            }
            "marked" => {
                last["toolUseResult"]["annotations"] = json!({ text: {"unanswered": "away"} });
            }
            "left out" => last["toolUseResult"]["answers"] = json!({}),
            "program" => last["permissionDecision"]["source"] = json!("hook"),
            "setting" => last["permissionDecision"]["source"] = json!("config"),
            "unnamed" => last["permissionDecision"] = json!({"decision": "accept"}),
            "no result" => {
                rows.pop();
            }
            _ => unreachable!("{how}"),
        }
    });
}

#[test]
fn a_prompt_nobody_answered_keeps_nothing_and_a_typed_reply_after_it_is_recorded() {
    for (how, check) in NO_ANSWER {
        for host in [None, Some(HID)] {
            let row = format!("{how}, host {host:?}");
            let s = Standin::new();
            let identity = willing_question(&s);
            answered_in(&s, "Postgres", 1, unstated());
            unanswer(&s, how);
            let run = |mut c: assert_cmd::Command| {
                c.env("CLAUDE_CODE_SESSION_ID", HID)
                    .env(UNATTENDED.0, UNATTENDED.1);
                if let Some(host) = host {
                    c.env(QUESTION_HOST, host);
                }
                c
            };
            let e = error_of(&mut run(answer_at(&s, &identity, "1")), 1);
            assert_eq!(e["field"], json!("card"), "{row}: {e}");
            assert_eq!(e["check"], json!(check), "{row}: {e}");
            assert_eq!(e["identity"], json!(identity), "{row}: {e}");
            let msg = e["message"].as_str().unwrap();
            for part in ["still open", "recorded or kept", "--typed"] {
                assert!(msg.contains(part), "{row}: {part}: {msg}");
            }
            assert!(!e.to_string().contains("Postgres"), "{row}: {e}");
            assert!(s.writes().is_empty(), "{row}: {:?}", s.writes());
            assert!(!kept_file(&s, &identity).exists(), "{row}");

            edit_record(&s, |rows| {
                rows.push(
                    json!({"type": "user", "isSidechain": false, "promptId": "P2",
                    "turnPromptId": "P2", "turnPosition": {"promptIndex": 2, "turnIndex": 2},
                    "turnOrigin": "human", "origin": {"kind": "human"}, "promptSource": "sdk",
                    "message": {"role": "user", "content": "Postgres it is"}}),
                );
            });
            let typed = s.cmd(&[
                "answer", &identity, "--in", "solo", "--typed", "--option", "Postgres",
            ]);
            let out = run(typed).output().unwrap();
            assert!(
                out.status.success(),
                "{row}: {}",
                String::from_utf8_lossy(&out.stdout)
            );
            let recorded = s
                .writes()
                .iter()
                .filter(|l| l.starts_with("decisions answer") && l.contains("--typed"))
                .count();
            assert_eq!(recorded, 1, "{row}: {:?}", s.writes());
        }
    }
}

/// An older harness doesn't write who answered, so a reply without it counts;
/// a host that shows the prompts has a harness that does.
#[test]
fn a_reply_with_no_permission_decision_is_kept_unless_the_host_shows_the_prompts() {
    let s = Standin::new();
    let identity = refusing_question(&s);
    let e = error_of(&mut answer_pick(&s, &identity), 4);
    assert_eq!(e["kept"]["reply"], json!("Postgres"), "{e}");

    let s = Standin::new();
    let identity = refusing_question(&s);
    let mut c = answer_pick(&s, &identity);
    c.env(QUESTION_HOST, HID);
    let e = error_of(&mut c, 1);
    assert_eq!(e["field"], json!("card"), "{e}");
    assert_eq!(e["check"], json!("no-decision"), "{e}");
    assert!(!kept_file(&s, &identity).exists());
    assert_eq!(answers(&s), 0, "{:?}", s.writes());
}

/// koto may find a prompt unanswered where shirabe doesn't.
#[test]
fn a_prompt_koto_calls_unanswered_keeps_nothing() {
    let s = Standin::new();
    let identity = refusing_question(&s);
    s.write(
        "fail",
        "decisions answer|prompt_unanswered|the prompt was not answered\n",
    );
    let e = error_of(&mut answer_pick(&s, &identity), 4);
    assert_eq!(e["code"], json!("prompt_unanswered"), "{e}");
    assert!(e.get("kept").is_none(), "{e}");
    assert!(e["message"].as_str().unwrap().contains("still open"), "{e}");
    assert!(!kept_file(&s, &identity).exists());
}

/// What `pending` and `render` print, with a kept answer before the question.
fn listed(s: &Standin, identity: &str) -> [Value; 3] {
    [
        &["pending", "--in", "solo"][..],
        &["render", "--person", "owner", "--in", "solo"],
        &["render", identity],
    ]
    .map(|args| {
        let mut c = s.cmd(args);
        c.env("CLAUDE_CODE_SESSION_ID", HID);
        let out = c.output().unwrap();
        assert!(
            out.status.success(),
            "{args:?}: {}",
            String::from_utf8_lossy(&out.stdout)
        );
        json(&out.stdout)
    })
}

const GONE: &str = "no longer on this machine or can't be read";
const NO_CALL: &str = "the prompt isn't in the record";
const NO_RESULT: &str = "the prompt has no result in the session's record";
const DENIED: &str = "closed or refused, not answered";
const PROGRAM: &str = "accepted by something other than the person";
const NOBODY_NAMED: &str = "doesn't show that the person accepted it";
const UNANSWERED: &str = "came back without an answer to this question";
const UNREADABLE: &str = "can't be read in the session's record of the prompt";
const UNSAID: &str = "doesn't say who answered it";

/// Every way the record can fail to show the owner's answer to the prompt a
/// kept answer came from, the relay's `check` (none without a record), and
/// words of the reason both give.
const NOT_SHOWN: [(&str, &str, &str); 48] = [
    ("no record", "", GONE),
    ("no access", "", GONE),
    ("no call", "no-call", NO_CALL),
    ("cut in the call", "no-call", NO_CALL),
    ("damaged call", "no-call", NO_CALL),
    ("damaged call, denied", "no-call", NO_CALL),
    ("no result", "no-result", NO_RESULT),
    ("cut in the result", "no-result", NO_RESULT),
    ("no questions in the call", "unreadable", UNREADABLE),
    ("a call with no input", "unreadable", UNREADABLE),
    ("a question that isn't text", "unreadable", UNREADABLE),
    ("an error", "denied", DENIED),
    ("rejected", "denied", DENIED),
    ("rejected by a hook", "denied", DENIED),
    ("answered, then denied", "denied", DENIED),
    ("denied, then answered", "denied", DENIED),
    ("a hook", "source", PROGRAM),
    ("a setting", "source", PROGRAM),
    ("no source", "source", NOBODY_NAMED),
    ("unknown source", "source", NOBODY_NAMED),
    ("standing approval", "source", NOBODY_NAMED),
    ("empty decision", "source", NOBODY_NAMED),
    ("text for a decision", "source", NOBODY_NAMED),
    ("a source and no decision", "source", NOBODY_NAMED),
    ("unknown decision", "source", NOBODY_NAMED),
    ("a hook and no decision", "source", NOBODY_NAMED),
    ("a hook and an unknown decision", "source", NOBODY_NAMED),
    ("no decision", "no-decision", UNSAID),
    ("closed after a wait", "unanswered", UNANSWERED),
    ("marked", "unanswered", UNANSWERED),
    ("marked under no question", "unanswered", UNANSWERED),
    ("left out", "unanswered", UNANSWERED),
    ("null reply", "unanswered", UNANSWERED),
    ("empty reply", "unanswered", UNANSWERED),
    ("skipped", "unanswered", UNANSWERED),
    ("no result object", "unreadable", UNREADABLE),
    ("null for the result object", "unreadable", UNREADABLE),
    ("text for the result object", "unreadable", UNREADABLE),
    ("no answers", "unreadable", UNREADABLE),
    ("null for the answers", "unreadable", UNREADABLE),
    ("a list for the answers", "unreadable", UNREADABLE),
    ("a number for the reply", "unreadable", UNREADABLE),
    ("a list for the reply", "unreadable", UNREADABLE),
    ("another question, left out", "unreadable", UNREADABLE),
    ("another question, no answers", "unreadable", UNREADABLE),
    ("another question, null answers", "unreadable", UNREADABLE),
    ("another question, listed answers", "unreadable", UNREADABLE),
    ("another question, null reply", "unreadable", UNREADABLE),
];

/// Leave the record of [`kept_pick`] as `how` says: its second line is the
/// prompt's call, and its third and last the result. False when this user reads
/// a file whatever its mode.
fn obscure(s: &Standin, how: &str) -> bool {
    let path = record_file(s);
    edit_record(s, |rows| {
        let text = rows[1]["message"]["content"][0]["input"]["questions"][0]["question"].clone();
        let text = text.as_str().unwrap().to_string();
        rows[2]["permissionDecision"] = json!({"decision": "accept", "source": "user_temporary"});
        let answered = rows[2].clone();
        let input = &mut rows[1]["message"]["content"][0]["input"];
        match how {
            "no questions in the call" => input["questions"] = json!([]),
            "a call with no input" => *input = Value::Null,
            "a question that isn't text" => input["questions"][0]["question"] = json!(7),
            _ => {}
        }
        let row = &mut rows[2];
        match how {
            "an error" | "damaged call, denied" => {
                row["message"]["content"][0]["is_error"] = json!(true)
            }
            "rejected" => {
                row["permissionDecision"] = json!({"decision": "reject", "source": "user_reject"})
            }
            "rejected by a hook" => {
                row["permissionDecision"] = json!({"decision": "reject", "source": "hook"})
            }
            "a hook" => row["permissionDecision"]["source"] = json!("hook"),
            "a setting" => row["permissionDecision"]["source"] = json!("config"),
            "no source" => row["permissionDecision"] = json!({"decision": "accept"}),
            "unknown source" => row["permissionDecision"]["source"] = json!("some_later_source"),
            "standing approval" => row["permissionDecision"]["source"] = json!("user_permanent"),
            "empty decision" => row["permissionDecision"] = json!({}),
            "text for a decision" => row["permissionDecision"] = json!("accept"),
            "a source and no decision" => {
                row["permissionDecision"] = json!({"source": "user_temporary"})
            }
            "unknown decision" => row["permissionDecision"]["decision"] = json!("allow"),
            "a hook and no decision" => row["permissionDecision"] = json!({"source": "hook"}),
            "a hook and an unknown decision" => {
                row["permissionDecision"] = json!({"decision": "allow", "source": "hook"})
            }
            "no decision" => row["permissionDecision"] = Value::Null,
            "no result object" => {
                row.as_object_mut().unwrap().remove("toolUseResult");
            }
            "null for the result object" => row["toolUseResult"] = Value::Null,
            "text for the result object" => row["toolUseResult"] = json!("User rejected tool use"),
            _ => {}
        }
        if let Some(result) = row.get_mut("toolUseResult").filter(|r| r.is_object()) {
            if how.starts_with("another question") {
                result["questions"][0]["question"] = json!("Another text?");
            }
            match how {
                "another question, left out" => result["answers"] = json!({}),
                "another question, no answers" => {
                    result.as_object_mut().unwrap().remove("answers");
                }
                "another question, null answers" => result["answers"] = Value::Null,
                "another question, listed answers" => result["answers"] = json!(["Postgres"]),
                "another question, null reply" => {
                    result["answers"] = json!({"Another text?": null})
                }
                "closed after a wait" => result["afkTimeoutMs"] = json!(60000),
                "marked" => result["annotations"] = json!({text: {"unanswered": "away"}}),
                "marked under no question" => {
                    result["annotations"] = json!({"Another text": {"unanswered": "away"}})
                }
                "left out" => result["answers"] = json!({}),
                "null reply" => result["answers"][text] = Value::Null,
                "empty reply" => result["answers"][text] = json!(""),
                "skipped" => result["answers"][text] = json!("[No preference]"),
                "no answers" => {
                    result.as_object_mut().unwrap().remove("answers");
                }
                "null for the answers" => result["answers"] = Value::Null,
                "a list for the answers" => result["answers"] = json!(["Postgres"]),
                "a number for the reply" => result["answers"][text] = json!(7),
                "a list for the reply" => result["answers"][text] = json!(["Postgres"]),
                _ => {}
            }
        }
        if how.contains(", then ") {
            let mut denied = answered;
            denied["message"]["content"][0]["is_error"] = json!(true);
            rows.insert(if how.starts_with("denied") { 2 } else { 3 }, denied);
        }
    });
    let text = std::fs::read_to_string(&path).unwrap();
    let lines: Vec<&str> = text.split_inclusive('\n').collect();
    assert!(lines[1].contains("tool_use") && lines[2].contains("tool_result"));
    let cut_in = |i: usize| lines[..i].concat() + &lines[i][..lines[i].len() / 2];
    let left = match how {
        "no record" => {
            std::fs::remove_file(&path).unwrap();
            return true;
        }
        "no access" => {
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o000)).unwrap();
            return std::fs::File::open(&path).is_err();
        }
        "no call" => lines[0].to_string(),
        "cut in the call" => cut_in(1),
        "damaged call" | "damaged call, denied" => cut_in(1) + "\n" + lines[2],
        "no result" => lines[..2].concat(),
        "cut in the result" => cut_in(2),
        _ => return true,
    };
    std::fs::write(&path, left).unwrap();
    true
}

/// [`NOT_SHOWN`]'s case `how`: the file may be the only copy of what the owner
/// said, so no command changes it, and none takes it for their answer.
fn stays_kept(how: &str, check: &str, why: &str) {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    // As it is with nothing obscured.
    obscure(&s, "");
    let whole = std::fs::read(record_file(&s)).unwrap();
    if !obscure(&s, how) {
        return;
    }
    if !["no record", "no access"].contains(&how) {
        assert!(std::fs::read(record_file(&s)).unwrap() != whole, "{how}");
    }
    let before = std::fs::read(kept_file(&s, &identity)).unwrap();
    let run = |args: &[&str], code: i32| {
        let mut c = s.cmd(args);
        c.env("CLAUDE_CODE_SESSION_ID", HID);
        if how == "no decision" {
            c.env(QUESTION_HOST, HID);
        }
        let out = c.output().unwrap();
        let mut j = json(&out.stdout);
        let after = std::fs::read(kept_file(&s, &identity)).ok();
        assert!(after.as_ref() == Some(&before), "{args:?}: file: {j}");
        assert_eq!(out.status.code(), Some(code), "{args:?}: {j}");
        if code != 0 {
            j = j["error"].clone();
        }
        let named = j["kept_not_read"].as_array().cloned().unwrap_or_default();
        assert_eq!(named.len(), 1, "{args:?}: {j}");
        assert_eq!(named[0]["identity"], json!(identity), "{args:?}: {j}");
        let said = named[0]["why"].as_str().unwrap();
        assert!(said.contains(why), "{args:?}: {said}");
        assert!(!j.to_string().contains("ask_again"), "{args:?}: {j}");
        j
    };
    // The question is open and can be put to the owner, before a relay is
    // refused and after.
    for relay_first in [false, true] {
        if relay_first {
            let e = run(&["answer", &identity, "--relayed", "--in", "solo"], 1);
            let msg = e["message"].as_str().unwrap();
            assert!(msg.contains("still open"), "{msg}");
            assert!(msg.contains("stays kept"), "{msg}");
            if check.is_empty() {
                assert_eq!(e["field"], json!("unsure_reply"), "{e}");
            } else {
                assert_eq!(e["field"], json!("card"), "{e}");
                assert_eq!(e["check"], json!(check), "{e}");
                assert!(msg.contains(why), "{msg}");
            }
        }
        // The question is listed as any open one, and the leftover file only
        // as a note beside the lists of what waits.
        let j = run(&["pending", "--in", "solo"], 0);
        assert_eq!(j["kept"], json!([]), "{j}");
        assert_eq!(j["questions"].as_array().unwrap().len(), 1, "{j}");
        assert_eq!(j["questions"][0]["identity"], json!(identity), "{j}");
        for args in [
            &["render", "--person", "owner", "--in", "solo"][..],
            &["render", &identity],
        ] {
            let j = run(args, 0);
            assert_eq!(j["prompts"].as_array().unwrap().len(), 1, "{j}");
        }
    }
    assert_eq!(settles(&s), 0, "{:?}", s.writes());

    // The owner's answer to a new prompt is recorded, and then the file goes.
    // The stand-in calls each prompt toolu_1, so the kept one gets another
    // name.
    let _ = std::fs::remove_file(record_file(&s));
    edit_kept(&s, &identity, |k| {
        k.insert("call".into(), json!("toolu_0"));
    });
    asked_again_and_answered(&s, &identity);
}

#[test]
fn a_kept_answer_its_record_does_not_show_stays_and_blocks_nothing() {
    let failed: Vec<&str> = NOT_SHOWN
        .into_iter()
        .filter(|(how, check, why)| {
            std::panic::catch_unwind(|| stays_kept(how, check, why)).is_err()
        })
        .map(|(how, ..)| how)
        .collect();
    assert!(failed.is_empty(), "{failed:?}");
}

/// What the record didn't show is read afresh each time: once it can be read
/// again and shows the owner's reply, the same kept answer holds the question
/// and can be relayed.
#[test]
fn a_kept_answer_counts_again_once_its_record_shows_it() {
    for how in [
        "no record",
        "no access",
        "cut in the call",
        "cut in the result",
        "rejected",
    ] {
        let s = Standin::new();
        let identity = kept_pick(&s, Some("Postgres"));
        let whole = std::fs::read(record_file(&s)).unwrap();
        if !obscure(&s, how) {
            continue;
        }
        for j in listed(&s, &identity) {
            assert_eq!(
                j["kept_not_read"][0]["identity"],
                json!(identity),
                "{how}: {j}"
            );
        }
        relay(&s, &identity).assert().code(1);

        let _ = std::fs::remove_file(record_file(&s));
        std::fs::write(record_file(&s), &whole).unwrap();
        let mut c = s.cmd(&["pending", "--in", "solo"]);
        c.env("CLAUDE_CODE_SESSION_ID", HID);
        let j = json(&c.assert().success().get_output().stdout);
        assert_eq!(j["kept"][0]["identity"], json!(identity), "{how}: {j}");
        assert_eq!(j["questions"], json!([]), "{how}: {j}");
        assert!(j.get("kept_not_read").is_none(), "{how}: {j}");
        let e = error_of(&mut answer_at(&s, &identity, "1"), 1);
        assert_eq!(e["field"], json!("kept"), "{how}: {e}");
        relay(&s, &identity).assert().success();
        assert_eq!(settles(&s), 1, "{how}: {:?}", s.writes());
        assert!(!kept_file(&s, &identity).exists(), "{how}");
    }
}

/// Nothing backs such an answer, and its record may come back.
#[test]
fn an_answer_kept_from_a_record_that_is_gone_stays_and_blocks_nothing() {
    let s = Standin::new();
    let identity = kept_pick(&s, Some("Postgres"));
    // Its output says nothing of it while the record is there.
    let mut c = s.cmd(&["pending", "--in", "solo"]);
    c.env("CLAUDE_CODE_SESSION_ID", HID);
    let j = json(&c.assert().success().get_output().stdout);
    assert_eq!(j["kept"][0]["identity"], json!(identity), "{j}");
    assert!(j.get("kept_not_read").is_none(), "{j}");

    edit_kept(&s, &identity, |k| {
        k.insert("harness_session".into(), json!("harness-gone"));
    });
    let names = |j: &Value| {
        let l = j["kept_not_read"]
            .as_array()
            .unwrap_or_else(|| panic!("{j}"));
        assert_eq!(l.len(), 1, "{j}");
        assert_eq!(l[0]["identity"], json!(identity), "{j}");
        assert!(l[0]["why"].as_str().unwrap().contains("record"), "{j}");
    };
    for j in listed(&s, &identity) {
        names(&j);
    }
    assert!(kept_file(&s, &identity).exists());
    let e = error_of(&mut relay(&s, &identity), 1);
    assert_eq!(e["field"], json!("unsure_reply"), "{e}");
    names(&e);
    assert_eq!(settles(&s), 0, "{:?}", s.writes());
    assert!(kept_file(&s, &identity).exists());

    // The owner's new answer is taken and the kept one removed, so nothing
    // says that one stays.
    s.write(
        "show-answer.json",
        json!({"v": 1, "id": "000000000009", "session": "solo", "reading": "verified", "decision": {"text": "Postgres"}}).to_string(),
    );
    let mut c = answer_pick(&s, &identity);
    picked(&s, &now());
    let out = c.assert().success();
    let j = json(&out.get_output().stdout);
    assert!(j.get("kept_not_read").is_none(), "{j}");
    assert!(!kept_file(&s, &identity).exists());
}

/// Koto refuses the owner's new answer too, and it's kept in the old one's
/// place, so nothing says the old one stays.
#[test]
fn a_newer_answer_koto_refuses_replaces_one_whose_record_is_gone() {
    let s = Standin::new();
    let identity = refusing_question(&s);
    answer_pick(&s, &identity).assert().code(4);
    edit_kept(&s, &identity, |k| {
        k.insert("harness_session".into(), json!("harness-gone"));
        k.insert("reply".into(), json!("an older answer"));
    });
    let mut c = answer_pick(&s, &identity);
    picked(&s, &now());
    let e = error_of(&mut c, 4);
    assert_eq!(e["kept"]["reply"], json!("Postgres"), "{e}");
    assert!(e.get("kept_not_read").is_none(), "{e}");
    let k = json(&std::fs::read(kept_file(&s, &identity)).unwrap());
    assert_eq!(k["reply"], json!("Postgres"), "{k}");
}

/// The kept answer may be the owner's newer word even while its record is
/// gone, so a pick made before it neither closes the question nor takes its
/// place, whether koto would take the pick or not.
#[test]
fn an_older_pick_never_replaces_a_kept_answer_whose_record_is_gone() {
    for koto_takes_it in [true, false] {
        for at in [Some("2001-01-01T00:00:00.000Z"), None] {
            let s = Standin::new();
            let identity = refusing_question(&s);
            answer_pick(&s, &identity).assert().code(4);
            edit_kept(&s, &identity, |k| {
                k.insert("harness_session".into(), json!("harness-gone"));
                k.insert("reply".into(), json!("the newer answer"));
            });
            if koto_takes_it {
                std::fs::remove_file(s.data.join("fail")).unwrap();
            }
            let before = std::fs::read(kept_file(&s, &identity)).unwrap();
            let asked = answers(&s);
            let mut c = answer_pick(&s, &identity);
            if let Some(at) = at {
                picked(&s, at);
            }
            let out = c.output().unwrap();
            let e = json(&out.stdout)["error"].clone();
            let after = std::fs::read(kept_file(&s, &identity)).unwrap();
            assert!(after == before, "{at:?}: {e}");
            assert_eq!(out.status.code(), Some(1), "{at:?}: {e}");
            assert_eq!(e["field"], json!("older_pick"), "{at:?}: {e}");
            assert_eq!(e["kept_before"]["reply"], json!("the newer answer"), "{e}");
            assert_eq!(e["kept_not_read"][0]["identity"], json!(identity), "{e}");
            assert_eq!(answers(&s), asked, "{:?}", s.writes());
        }
    }
}

/// The harness of a host that shows prompts writes who answered, so a kept
/// answer from its own session without that isn't relayed. It stays kept: not
/// saying who answered isn't saying that nobody did.
#[test]
fn an_answer_kept_with_no_permission_decision_counts_unless_its_host_shows_the_prompts() {
    for (host, counts) in [("harness-two", true), (HID, false)] {
        let s = Standin::new();
        let identity = kept_pick(&s, Some("Postgres"));
        let mut c = relay(&s, &identity);
        c.env(QUESTION_HOST, host);
        if counts {
            c.assert().success();
            assert_eq!(settles(&s), 1, "{:?}", s.writes());
        } else {
            let e = error_of(&mut c, 1);
            assert_eq!(e["check"], json!("no-decision"), "{e}");
            assert_eq!(settles(&s), 0, "{:?}", s.writes());
        }
        assert_eq!(kept_file(&s, &identity).exists(), !counts, "{host}");
    }
}

/// `adopt` in an unattended session whose record, under the account's home,
/// is a brief and then a message with `labels`.
fn adopt_after(s: &Standin, labels: Value) -> std::process::Output {
    s.replied_in(HID, &[], json!({}));
    edit_record(s, |rows| {
        rows.truncate(1);
        let mut later = rows[0].clone();
        later["promptId"] = json!("P2");
        later["turnPromptId"] = json!("P2");
        later["turnPosition"] = json!({"promptIndex": 2, "turnIndex": 2});
        for k in ["turnOrigin", "origin", "promptSource"] {
            later[k] = labels[k].clone();
        }
        rows.push(later);
    });
    let mut c = s.cmd(&["adopt", "stray", "--under", "top"]);
    c.env("CLAUDE_CODE_SESSION_ID", HID)
        .env(UNATTENDED.0, UNATTENDED.1)
        .env("SHIRABE_PRE_ACTION_HOOK", "off");
    c.output().unwrap()
}

#[test]
fn adopt_accepts_a_later_message_the_host_states_the_owner_sent() {
    let links = |s: &Standin| {
        s.log()
            .iter()
            .filter(|l| l.starts_with("session link --adopted-by top stray"))
            .count()
    };
    let human = json!({"kind": "human"});
    let s = Standin::new();
    let out = adopt_after(
        &s,
        json!({"turnOrigin": "human", "origin": human, "promptSource": "sdk"}),
    );
    assert_ne!(
        out.status.code(),
        Some(9),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    assert_eq!(links(&s), 1, "{:?}", s.log());
    // The same message without the statement is refused.
    let s = Standin::new();
    let out = adopt_after(&s, unstated());
    assert_eq!(out.status.code(), Some(9));
    assert_eq!(links(&s), 0, "{:?}", s.log());
}

/// `adopt` with `env` set, its harness record (when given) `fixture` placed
/// under a harness directory of its own.
fn adopt_in(s: &Standin, fixture: Option<&str>, env: &[(&str, &str)]) -> std::process::Output {
    let mut c = s.cmd(&["adopt", "stray", "--under", "top"]);
    let dir = match fixture {
        Some(f) => harness(s, f),
        None => {
            let d = s.root.join("claude-empty");
            std::fs::create_dir_all(d.join("projects")).unwrap();
            d
        }
    };
    c.env("CLAUDE_CONFIG_DIR", &dir)
        .env("SHIRABE_PRE_ACTION_HOOK", "off");
    for (k, v) in env {
        c.env(k, v);
    }
    c.output().unwrap()
}

#[test]
fn adopt_refuses_unless_the_latest_turn_shows_the_owner_typed_it() {
    // Adopt has no prompt behind it, so the question guard never checks it:
    // it refuses (exit 9, nothing linked) wherever the record can't show the
    // owner typed the latest turn, in every run mode. Before, it refused only
    // where it could read a record that said no, or in an unattended session,
    // so with no variables at all, or attended with a harness id whose record
    // doesn't exist, it wrote the adoption.
    let attended = [
        ("CLAUDE_CODE_SESSION_ATTENDED", "1"),
        ("CLAUDE_CODE_SESSION_ID", HID),
    ];
    let cases: Vec<(&str, Option<&str>, Vec<(&str, &str)>)> = vec![
        ("no variables at all", None, vec![]),
        (
            "attended, a harness id with no record",
            None,
            attended.to_vec(),
        ),
        (
            "attended, a task notification soon after a typed turn",
            Some("notify-after-typed"),
            attended.to_vec(),
        ),
        (
            "attended, another session's message",
            Some("peer-after-typed"),
            attended.to_vec(),
        ),
        (
            "attended, a hook's continuation",
            Some("hook-after-typed"),
            attended.to_vec(),
        ),
        (
            "attended, a dispatch brief",
            Some("dispatch-brief"),
            attended.to_vec(),
        ),
        (
            "unattended, a typed later turn in a record answer can't read",
            Some("typed-later-turn"),
            vec![
                ("CLAUDE_CODE_SESSION_ATTENDED", "0"),
                ("CLAUDE_CODE_SESSION_ID", HID),
            ],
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
        let s = Standin::new();
        let out = adopt_in(&s, fixture, &env);
        assert_eq!(
            out.status.code(),
            Some(9),
            "{what}: {}",
            String::from_utf8_lossy(&out.stdout)
        );
        assert_eq!(
            json(&out.stdout)["error"]["code"],
            json!("no_person_turn"),
            "{what}"
        );
        assert!(
            s.log().iter().all(|l| !l.starts_with("session link")),
            "{what}: {:?}",
            s.log()
        );
    }

    // In a turn the owner typed, a koto older than the lifecycle release is
    // still refused naming the version it needs, with nothing linked.
    let s = Standin::new();
    s.write("version", "0.47.0");
    let out = adopt_in(&s, Some("typed-later-turn"), &attended);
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
    assert!(msg.contains("0.47.0") && msg.contains("0.65.0"), "{msg}");
    assert!(
        s.log().iter().all(|l| l.starts_with("version")),
        "{:?}",
        s.log()
    );

    // A later turn the owner typed, in an attended session: the link is
    // written (the stand-in doesn't serve it, so the call is all there is
    // to see).
    let s = Standin::new();
    let out = adopt_in(&s, Some("typed-later-turn"), &attended);
    assert_ne!(
        out.status.code(),
        Some(9),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    assert!(
        s.log()
            .iter()
            .any(|l| l.starts_with("session link --adopted-by top stray")),
        "{:?}",
        s.log()
    );
}
