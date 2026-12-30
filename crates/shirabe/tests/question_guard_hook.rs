//! CLI integration tests for `shirabe hook question-guard`, the plugin's
//! PreToolUse hook on the question tool (PRD-decision-escalation-ladder R27).
//! Each run gets a scratch `HOME` holding the harness directory and a clean
//! environment; the inputs are the fixtures under
//! `hooks/testdata/question-guard/`, with their `PATH-1` record marker
//! pointed at the fixture's record placed under that directory. The end-to-end
//! run through `hooks/hooks.json` is `hooks/question-guard_test.sh`.

mod guard_records;

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

use assert_cmd::Command;
use guard_records::{
    now_ms, place_record, place_record_at, place_record_with, queued_command, stamp,
};
use serde_json::json;

const DENY_PREFIX: &str =
    r#"{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","#;

fn fixtures() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../hooks/testdata/question-guard")
}

/// A scratch host with `home/.claude/projects/p` for session records and an
/// `outside` directory beyond the harness's reach.
struct Host {
    root: PathBuf,
}

impl Host {
    fn new() -> Self {
        static N: AtomicUsize = AtomicUsize::new(0);
        let root = std::env::temp_dir().join(format!(
            "shirabe-question-guard-{}-{}",
            std::process::id(),
            N.fetch_add(1, Ordering::SeqCst)
        ));
        let _ = std::fs::remove_dir_all(&root);
        for d in ["home/.claude/projects/p", "outside", "config/projects/p"] {
            std::fs::create_dir_all(root.join(d)).unwrap();
        }
        Host { root }
    }

    fn path(&self, rel: &str) -> PathBuf {
        self.root.join(rel)
    }

    /// The fixture's input, its record copied to `record_rel` with its
    /// timestamp markers stamped.
    fn input_at(&self, case: &str, record_rel: &str) -> String {
        let rec = self.path(record_rel);
        place_record(&fixtures().join(format!("{case}.record.jsonl")), &rec);
        self.input_pointing(case, &rec)
    }

    fn input(&self, case: &str) -> String {
        self.input_at(case, &format!("home/.claude/projects/p/{case}.jsonl"))
    }

    fn input_pointing(&self, case: &str, rec: &Path) -> String {
        let raw = std::fs::read_to_string(fixtures().join(format!("{case}.json"))).unwrap();
        let out = raw.replace(
            r#""transcript_path":"PATH-1""#,
            &format!(r#""transcript_path":"{}""#, rec.display()),
        );
        assert_ne!(raw, out, "{case}: no PATH-1 marker");
        out
    }

    fn run(&self, input: &str, env: &[(&str, &str)]) -> String {
        let mut cmd = Command::cargo_bin("shirabe").unwrap();
        cmd.env_clear()
            .env("HOME", self.path("home"))
            .args(["hook", "question-guard"])
            .write_stdin(input.to_string());
        for (k, v) in env {
            cmd.env(k, v);
        }
        let out = cmd.assert().success().get_output().stdout.clone();
        String::from_utf8(out).unwrap()
    }
}

impl Drop for Host {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.root);
    }
}

const ATT: (&str, &str) = ("CLAUDE_CODE_SESSION_ATTENDED", "1");
const UNATT: (&str, &str) = ("CLAUDE_CODE_SESSION_ATTENDED", "0");

fn assert_deny(out: &str, what: &str) {
    assert!(
        out.starts_with(DENY_PREFIX) && out.ends_with("\"}}\n") && out.lines().count() == 1,
        "{what}: expected one deny line, got [{out}]"
    );
}

#[test]
fn starts_no_person_typed_are_denied_when_attended() {
    let h = Host::new();
    for case in [
        "background-notification",
        "peer-message",
        "hook-continuation",
        "scheduled-wakeup",
        "subagent",
    ] {
        assert_deny(&h.run(&h.input(case), &[ATT]), case);
    }
}

#[test]
fn typed_starts_are_allowed_when_attended() {
    let h = Host::new();
    for case in [
        "typed-prompt",
        "typed-skill-command",
        "typed-skill-command-agent",
    ] {
        assert_eq!(h.run(&h.input(case), &[ATT]), "", "{case}");
    }
}

#[test]
fn opening_turns_follow_the_run_mode() {
    let h = Host::new();
    // A dispatch brief is labelled as typed and sits at the session's first
    // turn; the prompt that opened a copy and a print-mode turn can't be
    // placed either. Unattended they are denied, attended allowed.
    for case in ["dispatch-brief", "resume-copy", "sdk-print"] {
        let input = h.input(case);
        assert_deny(&h.run(&input, &[UNATT]), &format!("{case} unattended"));
        assert_eq!(h.run(&input, &[ATT]), "", "{case} attended");
        assert_eq!(h.run(&input, &[]), "", "{case} no run mode");
    }
}

const MARKED: (&str, &str) = ("NIWA_DISPATCH_MODE", "interactive");

/// The typed-prompt fixture with its entry's position removed: a typed
/// entry with no recorded position, the third opening case.
fn unplaced_typed_input(h: &Host) -> String {
    let rec = h.path("home/.claude/projects/p/unplaced.jsonl");
    let raw = std::fs::read_to_string(fixtures().join("typed-prompt.record.jsonl")).unwrap();
    let stripped = raw.replace(r#","turnPosition":{"promptIndex":1,"turnIndex":1}"#, "");
    assert_ne!(raw, stripped, "typed-prompt: no turnPosition to remove");
    std::fs::write(&rec, stripped).unwrap();
    h.input_pointing("typed-prompt", &rec)
}

#[test]
fn a_dispatch_brief_asks_only_when_the_dispatch_is_marked_interactive() {
    let h = Host::new();
    let input = h.input("dispatch-brief");
    assert_eq!(h.run(&input, &[UNATT, MARKED]), "", "interactive");
    for v in ["auto", "Interactive", "1", "", "interactive "] {
        assert_deny(
            &h.run(&input, &[UNATT, ("NIWA_DISPATCH_MODE", v)]),
            &format!("NIWA_DISPATCH_MODE=[{v}]"),
        );
    }
    assert_deny(&h.run(&input, &[UNATT]), "NIWA_DISPATCH_MODE unset");
}

#[test]
fn every_typed_opening_turn_asks_in_a_marked_session() {
    let h = Host::new();
    for (what, input) in [
        ("dispatch-brief", h.input("dispatch-brief")),
        ("resume-copy", h.input("resume-copy")),
        ("typed entry with no position", unplaced_typed_input(&h)),
    ] {
        assert_eq!(h.run(&input, &[UNATT, MARKED]), "", "{what} marked");
        assert_deny(&h.run(&input, &[UNATT]), &format!("{what} unmarked"));
    }
}

#[test]
fn a_marked_session_changes_nothing_but_the_opening_turn() {
    let h = Host::new();
    // A notice whose only typed entry is the opening turn, and notices with
    // typing too old or unreadable: still denied.
    for case in [
        "notify-after-first-typed",
        "notify-after-typed-old",
        "notify-no-time",
        "background-notification",
        "scheduled-wakeup",
    ] {
        assert_deny(&h.run(&h.input(case), &[UNATT, MARKED]), case);
    }
    // A subagent's call: still denied, attended or not.
    for case in ["subagent", "subagent-after-typed"] {
        let input = h.input(case);
        assert_deny(&h.run(&input, &[UNATT, MARKED]), case);
        assert_deny(&h.run(&input, &[ATT, MARKED]), case);
    }
    // A turn whose origin can't be read follows the run mode.
    let input = h.input("sdk-print");
    assert_deny(&h.run(&input, &[UNATT, MARKED]), "sdk-print");
    let outside = h.input_at("dispatch-brief", "outside/r.jsonl");
    assert_deny(&h.run(&outside, &[UNATT, MARKED]), "record not read");
    // The off switch still wins.
    for case in ["subagent", "notify-after-first-typed"] {
        assert_eq!(
            h.run(
                &h.input(case),
                &[UNATT, MARKED, ("SHIRABE_PRE_ACTION_HOOK", "off")]
            ),
            "",
            "{case} off"
        );
    }
}

/// The session id in a fixture's hook input.
fn session_of(input: &str) -> String {
    let v: serde_json::Value = serde_json::from_str(input).unwrap();
    v["session_id"].as_str().unwrap().to_string()
}

const QUESTION_HOST: &str = "SHIRABE_QUESTION_HOST";

#[test]
fn a_session_whose_host_shows_its_prompts_asks_in_any_turn() {
    let h = Host::new();
    for case in [
        "sdk-print",
        "dispatch-brief",
        "typed-later-turn",
        "background-notification",
        "notify-after-typed-old",
        "scheduled-wakeup",
        "peer-message",
    ] {
        let input = h.input(case);
        let id = session_of(&input);
        let host = (QUESTION_HOST, id.as_str());
        assert_eq!(h.run(&input, &[UNATT, host]), "", "{case} unattended");
        assert_eq!(h.run(&input, &[ATT, host]), "", "{case} attended");
    }
}

#[test]
fn a_subagent_never_asks_whatever_the_host_shows() {
    let h = Host::new();
    for case in ["subagent", "subagent-after-typed"] {
        let input = h.input(case);
        let id = session_of(&input);
        for mode in [UNATT, ATT] {
            assert_deny(&h.run(&input, &[mode, (QUESTION_HOST, &id)]), case);
        }
    }
}

#[test]
fn a_host_value_that_names_no_session_or_another_changes_nothing() {
    let h = Host::new();
    for case in [
        "sdk-print",
        "typed-later-turn",
        "background-notification",
        "subagent",
    ] {
        let input = h.input(case);
        let id = session_of(&input);
        let padded = format!(" {id}");
        for mode in [UNATT, ATT] {
            let today = h.run(&input, &[mode]);
            for v in ["", "1", "not a session id", "another-session", &padded] {
                assert_eq!(
                    h.run(&input, &[mode, (QUESTION_HOST, v)]),
                    today,
                    "{case} {mode:?} [{v}]"
                );
            }
        }
    }
    // A malformed id names no session even where the two are equal.
    let input = h.input("sdk-print").replace("SDK-ID-1", "SDK/ID 1");
    assert_deny(
        &h.run(&input, &[UNATT, (QUESTION_HOST, "SDK/ID 1")]),
        "malformed id",
    );
}

#[test]
fn a_later_message_the_host_states_a_person_sent_asks_without_the_variable() {
    let h = Host::new();
    let rec = h.path("home/.claude/projects/p/stated.jsonl");
    let raw = std::fs::read_to_string(fixtures().join("typed-later-turn.record.jsonl")).unwrap();
    let stated = raw.replace(r#""promptSource":"typed""#, r#""promptSource":"sdk""#);
    assert_ne!(raw, stated);
    std::fs::write(&rec, &stated).unwrap();
    let input = h.input_pointing("typed-later-turn", &rec);
    assert_eq!(h.run(&input, &[UNATT]), "", "stated");
    // The same message without the statement.
    let unstated = stated
        .replace(r#""origin":{"kind":"human"},"#, "")
        .replace(r#""turnOrigin":"human""#, r#""turnOrigin":"sdk""#);
    std::fs::write(&rec, unstated).unwrap();
    assert_deny(&h.run(&input, &[UNATT]), "not stated");
}

#[test]
fn a_persons_later_turn_is_allowed_in_an_unattended_session() {
    let h = Host::new();
    // A background session reports itself unattended for its whole life,
    // even while a person is attached and typing.
    assert_eq!(h.run(&h.input("typed-later-turn"), &[UNATT]), "");
    // A command-line prompt to an existing background session carries the
    // same fields, so it is allowed too.
    assert_eq!(h.run(&h.input("resume-prompt"), &[UNATT]), "");
}

#[test]
fn a_command_typed_in_a_later_turn_opens_all_three_prompts() {
    let h = Host::new();
    let rec = h.path("home/.claude/projects/p/three.jsonl");
    std::fs::copy(
        fixtures().join("later-skill-three-prompts.record.jsonl"),
        &rec,
    )
    .unwrap();
    for i in 1..=3 {
        let input = h.input_pointing(&format!("later-skill-three-prompts-{i}"), &rec);
        assert_eq!(h.run(&input, &[UNATT]), "", "question {i}");
    }
}

#[test]
fn deny_carries_no_text_from_the_input() {
    let h = Host::new();
    let out = h.run(&h.input("peer-message"), &[ATT]);
    assert_deny(&out, "peer-message");
    assert!(!out.contains("PEER-"), "{out}");
    let reason = out.split("\"permissionDecisionReason\":\"").nth(1).unwrap();
    assert!(reason.starts_with("A question prompt was denied because nobody may be there"));
}

#[test]
fn a_turn_no_person_typed_soon_after_a_person_typed_is_allowed() {
    let h = Host::new();
    // A background session reports itself unattended even while a person
    // types into it; a typed later turn starts the clock in any run mode.
    for case in ["notify-after-typed", "hook-after-typed", "peer-after-typed"] {
        let input = h.input(case);
        assert_eq!(h.run(&input, &[UNATT]), "", "{case} unattended");
        assert_eq!(h.run(&input, &[ATT]), "", "{case} attended");
    }
}

#[test]
fn a_turn_no_person_typed_is_denied_once_the_typing_is_old_or_unreadable() {
    let h = Host::new();
    for case in [
        "notify-after-typed-old",
        "notify-no-time",
        "subagent-after-typed",
    ] {
        let input = h.input(case);
        assert_deny(&h.run(&input, &[UNATT]), &format!("{case} unattended"));
        assert_deny(&h.run(&input, &[ATT]), &format!("{case} attended"));
    }
    // The same record, its typing 31 minutes before the hook runs.
    let rec = h.path("home/.claude/projects/p/late.jsonl");
    place_record_at(
        &fixtures().join("notify-after-typed.record.jsonl"),
        &rec,
        now_ms() - 31 * 60_000,
    );
    let input = h.input_pointing("notify-after-typed", &rec);
    assert_deny(&h.run(&input, &[UNATT]), "typing 31 minutes old");
    place_record_at(
        &fixtures().join("notify-after-typed.record.jsonl"),
        &rec,
        now_ms() - 25 * 60_000,
    );
    assert_eq!(h.run(&input, &[UNATT]), "", "typing 25 minutes old");
}

/// The `peer-message` record, its turn started by another session's message,
/// with `lines` appended as entries written while that turn ran.
fn peer_turn_with(h: &Host, name: &str, lines: &[String]) -> String {
    let rec = h.path(&format!("home/.claude/projects/p/{name}.jsonl"));
    place_record_with(&fixtures().join("peer-message.record.jsonl"), &rec, lines);
    h.input_pointing("peer-message", &rec)
}

#[test]
fn a_message_typed_mid_turn_counts_as_a_person_typing() {
    // A person typed into a background session while a turn another session
    // started was running. The harness records the message as a queued
    // command whose origin is human, not as a user entry. It counts as a
    // person typing at its time, as a typed later turn does.
    let h = Host::new();
    let input = peer_turn_with(
        &h,
        "queued-human",
        &[queued_command(
            json!({"origin": {"kind": "human"}, "humanTurn": true}),
            &stamp(now_ms()),
        )],
    );
    assert_eq!(h.run(&input, &[UNATT]), "", "unattended");
    assert_eq!(h.run(&input, &[ATT]), "", "attended");
}

#[test]
fn a_message_typed_mid_turn_counts_only_while_it_is_recent() {
    let h = Host::new();
    for (what, at) in [
        ("31 minutes old", stamp(now_ms() - 31 * 60_000)),
        ("unreadable time", "QUEUED-TEXT-9".to_string()),
    ] {
        let input = peer_turn_with(
            &h,
            "queued-human-late",
            &[queued_command(json!({"origin": {"kind": "human"}}), &at)],
        );
        assert_deny(&h.run(&input, &[UNATT]), &format!("{what}, unattended"));
        assert_deny(&h.run(&input, &[ATT]), &format!("{what}, attended"));
    }
    let input = peer_turn_with(
        &h,
        "queued-human-25",
        &[queued_command(
            json!({"origin": {"kind": "human"}}),
            &stamp(now_ms() - 25 * 60_000),
        )],
    );
    assert_eq!(h.run(&input, &[UNATT]), "", "25 minutes old");
}

#[test]
fn a_queued_command_nobody_typed_starts_no_clock() {
    // Every other origin a queued command carries, and none at all, is no
    // person typing, however recent.
    let h = Host::new();
    let now = stamp(now_ms());
    for (what, attachment) in [
        (
            "notification",
            json!({"origin": {"kind": "task-notification", "producer": "session-task"},
                   "commandMode": "task-notification"}),
        ),
        (
            "peer",
            json!({"origin": {"kind": "peer", "from": "QUEUED-TEXT-2", "name": "QUEUED-TEXT-3",
                              "body": "QUEUED-TEXT-4"}, "isMeta": true}),
        ),
        (
            "coordinator",
            json!({"origin": {"kind": "coordinator"}, "isMeta": true}),
        ),
        (
            "auto-continuation",
            json!({"origin": {"kind": "auto-continuation"}}),
        ),
        ("scheduled", json!({"origin": {"kind": "scheduled"}})),
        ("dispatch", json!({"origin": {"kind": "dispatch"}})),
        (
            "hook",
            json!({"origin": {"kind": "human"}, "rowSource": "hook"}),
        ),
        ("meta", json!({"origin": {"kind": "human"}, "isMeta": true})),
        ("no origin", json!({"commandMode": "task-notification"})),
        ("null origin", json!({"origin": null})),
        ("origin without a kind", json!({"origin": {}})),
        ("origin as text", json!({"origin": "human"})),
        ("kind in another case", json!({"origin": {"kind": "Human"}})),
    ] {
        let input = peer_turn_with(&h, "queued-other", &[queued_command(attachment, &now)]);
        assert_deny(&h.run(&input, &[UNATT]), &format!("{what}, unattended"));
        assert_deny(&h.run(&input, &[ATT]), &format!("{what}, attended"));
    }
}

#[test]
fn a_dispatch_brief_never_starts_the_clock() {
    let h = Host::new();
    // The only typed turn is the session's first, stamped just now.
    let input = h.input("notify-after-first-typed");
    assert_deny(&h.run(&input, &[UNATT]), "first turn only, unattended");
    assert_eq!(h.run(&input, &[ATT]), "", "first turn only, attended");
}

#[test]
fn deny_reason_names_raise_and_pending() {
    let h = Host::new();
    let out = h.run(&h.input("background-notification"), &[ATT]);
    assert_deny(&out, "background-notification");
    let reason = out.split("\"permissionDecisionReason\":\"").nth(1).unwrap();
    assert_eq!(
        reason.matches("shirabe question raise").count(),
        1,
        "{reason}"
    );
    assert_eq!(reason.matches("/shirabe:pending").count(), 1, "{reason}");
    let raise = reason.find("shirabe question raise").unwrap();
    let end = reason.find("end your turn when none is left").unwrap();
    let mark = reason.find("(niwa dispatch --interactive)").unwrap();
    let pending = reason.find("/shirabe:pending").unwrap();
    let off = reason.find("SHIRABE_PRE_ACTION_HOOK").unwrap();
    assert!(
        raise < end && end < mark && mark < pending && pending < off,
        "{reason}"
    );
}

#[test]
fn record_outside_the_harness_directory_is_not_read() {
    let h = Host::new();
    let input = h.input_at("background-notification", "outside/r.jsonl");
    // Not read, so unknown: the run mode decides.
    assert_eq!(h.run(&input, &[ATT]), "");
    assert_deny(&h.run(&input, &[UNATT]), "outside, unattended");

    // Under the harness directory but outside its session records: not read.
    let input = h.input_at("background-notification", "home/.claude/r.jsonl");
    assert_eq!(h.run(&input, &[ATT]), "");

    // A link inside the harness directory that leaves it is not followed.
    let link = h.path("home/.claude/projects/p/link.jsonl");
    std::os::unix::fs::symlink(h.path("outside/r.jsonl"), &link).unwrap();
    let input = h.input_pointing("background-notification", &link);
    assert_eq!(h.run(&input, &[ATT]), "");
}

#[test]
fn claude_config_dir_names_the_harness_directory() {
    let h = Host::new();
    let input = h.input_at("background-notification", "config/projects/p/r.jsonl");
    let config = h.path("config");
    let config = config.to_str().unwrap();
    assert_deny(
        &h.run(&input, &[ATT, ("CLAUDE_CONFIG_DIR", config)]),
        "record under CLAUDE_CONFIG_DIR",
    );
    // A relative CLAUDE_CONFIG_DIR is ignored in favour of HOME/.claude.
    assert_eq!(h.run(&input, &[ATT, ("CLAUDE_CONFIG_DIR", "config")]), "");
}

#[test]
fn other_tools_and_malformed_input_get_no_decision() {
    let h = Host::new();
    let input = h.input("background-notification");
    for tool in ["Bash", "Read", "Agent", "MadeUpTool"] {
        let other = input.replace(
            r#""tool_name":"AskUserQuestion""#,
            &format!(r#""tool_name":"{tool}""#),
        );
        assert_eq!(h.run(&other, &[UNATT]), "", "{tool}");
    }
    for bad in ["", "not json", "[]", r#"{"tool_name":7}"#] {
        assert_eq!(h.run(bad, &[UNATT]), "", "[{bad}]");
    }
}

#[test]
fn off_switch_is_exactly_off() {
    let h = Host::new();
    let input = h.input("background-notification");
    assert_eq!(
        h.run(&input, &[ATT, ("SHIRABE_PRE_ACTION_HOOK", "off")]),
        ""
    );
    for v in ["OFF", "0", ""] {
        assert_deny(
            &h.run(&input, &[ATT, ("SHIRABE_PRE_ACTION_HOOK", v)]),
            &format!("SHIRABE_PRE_ACTION_HOOK=[{v}]"),
        );
    }
}

/// A session niwa woke in place: its dispatch brief, then a later turn
/// labelled as typed (as Claude Code labels a prompt niwa delivers) dated
/// `woke_ms`. Returns the hook input for a question in that later turn, and
/// the session-state directory under a workspace root that holds
/// `.niwa/workspace.toml`.
fn woken_session(h: &Host, woke_ms: i64) -> (String, PathBuf) {
    let turn = |pid: &str, index: u64, at: &str| {
        json!({"type":"user","promptId":pid,"turnPromptId":pid,"origin":{"kind":"human"},
               "promptSource":"typed","turnOrigin":"human","timestamp":at,
               "turnPosition":{"promptIndex":index,"turnIndex":index}})
        .to_string()
    };
    let rec = h.path("home/.claude/projects/p/woken.jsonl");
    let text = format!(
        "{}\n{}\n",
        turn("brief", 1, &stamp(woke_ms - 60 * 60_000)),
        turn("woke", 2, &stamp(woke_ms))
    );
    std::fs::write(&rec, text).unwrap();
    let root = h.path("ws");
    std::fs::create_dir_all(root.join(".niwa")).unwrap();
    std::fs::write(root.join(".niwa/workspace.toml"), "").unwrap();
    let state = root.join(".niwa-launch/session-state");
    std::fs::create_dir_all(&state).unwrap();
    let input = json!({"session_id":"woken-1","transcript_path":rec.display().to_string(),
                       "prompt_id":"woke","hook_event_name":"PreToolUse",
                       "tool_name":"AskUserQuestion","tool_input":{}})
    .to_string();
    (input, state)
}

fn write_ledger(state: &Path, body: &str) {
    use std::os::unix::fs::PermissionsExt;
    let p = state.join("woken-1.json");
    std::fs::write(&p, body).unwrap();
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600)).unwrap();
}

fn observe_entry(at_ms: i64) -> String {
    json!({"schema":"niwa.session-state/v1","session_id":"woken-1",
           "ledger":[{"at":stamp(at_ms),"kind":"observe",
                      "by":{"watcher":{"pid":1,"host":"h","start":stamp(at_ms - 60_000)},
                            "armed_by_user":"u"}}]})
    .to_string()
}

#[test]
fn a_turn_niwas_ledger_claims_is_denied_when_unattended() {
    let h = Host::new();
    let woke = now_ms() - 60_000;
    let (input, state) = woken_session(&h, woke);
    let dir = state.display().to_string();
    let var = ("NIWA_SESSION_STATE_DIR", dir.as_str());
    // No ledger file yet: the later turn reads as a person's, as today.
    assert_eq!(h.run(&input, &[UNATT, var]), "", "no state file");
    // The observer recorded its wake a second before the turn.
    write_ledger(&state, &observe_entry(woke - 1000));
    assert_deny(&h.run(&input, &[UNATT, var]), "claimed by the observer");
    // Without the variable the ledger isn't read.
    assert_eq!(h.run(&input, &[UNATT]), "", "no variable");
    // An entry whose window ended before the turn claims nothing.
    write_ledger(&state, &observe_entry(woke - 121_000));
    assert_eq!(h.run(&input, &[UNATT, var]), "", "outside the window");
    // A state file that can't be read claims nothing: the typed turn is a
    // person's, unattended or attended.
    write_ledger(&state, "not json");
    assert_eq!(h.run(&input, &[UNATT, var]), "", "unreadable state file");
    assert_eq!(h.run(&input, &[ATT, var]), "", "unreadable, attended");
    // niwa's v2 file, with the entry its resumed-turn hook writes.
    let resumed = |at_ms: i64| {
        json!({"schema":"niwa.session-state/v2","session_id":"woken-1",
               "ledger":[{"at":stamp(at_ms),"kind":"outside-resume"}]})
        .to_string()
    };
    write_ledger(&state, &resumed(woke - 121_000));
    assert_eq!(h.run(&input, &[UNATT, var]), "", "v2, resume long before");
    write_ledger(&state, &resumed(woke - 1000));
    assert_deny(
        &h.run(&input, &[UNATT, var]),
        "v2, the turn the resume brought",
    );
    // A notification is denied as before, ledger or not.
    assert_deny(
        &h.run(&h.input("background-notification"), &[ATT, var]),
        "notification",
    );
}

/// The guard runs under the harness's 5 seconds. The setting that gives the
/// question commands' koto calls longer changes nothing in it, whatever its
/// value, and it runs no koto.
#[test]
fn the_question_commands_koto_limit_does_not_reach_the_guard() {
    use std::os::unix::fs::PermissionsExt;
    let h = Host::new();
    let ran = h.path("koto-ran");
    let bin = h.path("bin");
    std::fs::create_dir_all(&bin).unwrap();
    let koto = bin.join("koto");
    std::fs::write(&koto, format!("#!/bin/sh\n: > '{}'\n", ran.display())).unwrap();
    std::fs::set_permissions(&koto, std::fs::Permissions::from_mode(0o755)).unwrap();
    let path = format!("{}:/usr/bin:/bin", bin.display());
    for value in ["3600", "not a number"] {
        let env = [
            ATT,
            ("SHIRABE_KOTO_CALL_TIMEOUT", value),
            ("PATH", path.as_str()),
        ];
        assert_eq!(h.run(&h.input("typed-prompt"), &env), "", "{value}");
        assert_deny(&h.run(&h.input("peer-message"), &env), value);
        assert!(!ran.exists(), "{value}: the guard ran koto");
    }
}
