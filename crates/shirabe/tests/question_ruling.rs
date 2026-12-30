//! `shirabe question ruling`: the owner's typed word on one unit, recorded
//! as their decision, against the koto stand-in.
//!
//! Only a turn the owner typed after the session's opening turn can make one,
//! the test `answer --typed` passes, and the turn has to name the unit. Every
//! other turn is refused with exit 9, saying which case it was, and nothing
//! is written. The records are made up and sit under a stand-in account home
//! (`KOTO_TEST_ACCOUNT_HOME`, read only by debug builds), so no test reads
//! or writes a real session's record.

mod guard_records;
mod question_support;

use std::path::{Path, PathBuf};
use std::process::Output;

use guard_records::{now_ms, stamp};
use question_support::{json, Standin};
use serde_json::{json, Value};

const MINUTE: i64 = 60_000;
const SID: &str = "made-up-session-1";

/// One entry that starts a turn, as the harness records it.
fn turn(pid: &str, index: u64, at_ms: i64, text: &str) -> Value {
    json!({"type":"user","promptId":pid,"turnPromptId":pid,"isSidechain":false,
           "origin":{"kind":"human"},"promptSource":"typed","turnOrigin":"human",
           "timestamp":stamp(at_ms),"sessionId":SID,
           "message":{"role":"user","content":text},
           "turnPosition":{"promptIndex":index,"turnIndex":index}})
}

fn with(mut v: Value, fields: Value) -> Value {
    for (k, x) in fields.as_object().unwrap() {
        v[k] = x.clone();
    }
    v
}

fn evidence(state: &str, fields: Value, at_ms: i64) -> Value {
    json!({"seq":0,"timestamp":stamp(at_ms),"type":"evidence_submitted",
           "payload":{"state":state,"fields":fields}})
}

struct Case {
    s: Standin,
    /// When the latest turn was typed.
    at: i64,
}

impl Case {
    /// A manager session holding `rows`, and a record whose opening turn is a
    /// brief and whose later turn, a minute ago, the owner typed as `text`.
    fn new(text: &str) -> Case {
        let c = Case {
            s: Standin::new(),
            at: now_ms() - MINUTE,
        };
        c.s.write("version", "0.65.0");
        c.record(&[
            turn("brief", 1, c.at - 60 * MINUTE, "alpha: the brief names it"),
            turn("later", 2, c.at, text),
        ]);
        c.rows(&default_rows());
        c.pick(&default_pick());
        c.log(
            c.at - 120 * MINUTE,
            &[c.sent("alpha", 90), c.sent("beta", 80)],
        );
        c
    }

    /// The manager's koto log: its header, then `events`. The run started at
    /// `start_ms`.
    fn log(&self, start_ms: i64, events: &[Value]) {
        let header = json!({"schema_version":1,"workflow":"manager","template_hash":"00",
                            "created_at":stamp(start_ms)});
        let mut lines = format!("{header}\n");
        for (i, e) in events.iter().enumerate() {
            let mut e = e.clone();
            e["seq"] = json!(i + 1);
            lines.push_str(&format!("{e}\n"));
        }
        self.log_text(&lines);
    }

    fn log_text(&self, text: &str) {
        std::fs::create_dir_all(self.log_path().parent().unwrap()).unwrap();
        std::fs::write(self.log_path(), text).unwrap();
    }

    fn log_path(&self) -> PathBuf {
        self.s
            .root
            .join("koto-home/sessions/manager/koto-manager.state.jsonl")
    }

    /// The evidence that `topic` was dispatched, `before` minutes before the
    /// latest turn.
    fn sent(&self, topic: &str, before: i64) -> Value {
        evidence(
            "dispatch",
            json!({"dispatched":"sent","topic":topic}),
            self.at - before * MINUTE,
        )
    }

    fn account(&self) -> PathBuf {
        self.s.root.join("account")
    }

    fn record(&self, turns: &[Value]) {
        let dir = self.account().join(".claude/projects/made-up");
        std::fs::create_dir_all(&dir).unwrap();
        let lines: String = turns.iter().map(|t| format!("{t}\n")).collect();
        std::fs::write(dir.join(format!("{SID}.jsonl")), lines).unwrap();
    }

    fn fixture(&self, name: &str) {
        self.record(&[]);
        let from = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../hooks/testdata/question-guard")
            .join(format!("{name}.record.jsonl"));
        let to = self
            .account()
            .join(".claude/projects/made-up")
            .join(format!("{SID}.jsonl"));
        guard_records::place_record(&from, &to);
    }

    fn key(&self, key: &str, bytes: &str) {
        self.s.write(&format!("context/manager/{key}"), bytes);
    }

    fn drop_key(&self, key: &str) {
        std::fs::remove_file(self.s.data.join("context/manager").join(key)).unwrap();
    }

    fn rows(&self, rows: &Value) {
        self.key("record/holdings", &rows.to_string());
    }

    fn pick(&self, pick: &Value) {
        self.key("coord/pick.json", &pick.to_string());
    }

    fn run(&self, args: &[&str], env: &[(&str, &str)]) -> Output {
        let mut all = vec!["ruling"];
        all.extend_from_slice(args);
        let mut c = self.s.cmd(&all);
        c.env("KOTO_TEST_ACCOUNT_HOME", self.account())
            .env("SHIRABE_PRE_ACTION_HOOK", "off")
            .env("CLAUDE_CODE_SESSION_ATTENDED", "1")
            .env("CLAUDE_CODE_SESSION_ID", SID)
            .env("KOTO_HOME", self.s.root.join("koto-home"))
            .env_remove("KOTO_SESSIONS_BASE")
            .env_remove("NIWA_SESSION_STATE_DIR");
        for (k, v) in env {
            c.env(k, v);
        }
        c.output().unwrap()
    }

    fn rule(&self) -> Output {
        self.run(&["--in", "manager", "--unit", "alpha"], &[])
    }

    /// Refused with exit 9 and `check`, with nothing written.
    #[track_caller]
    fn refused(&self, out: &Output, check: &str) -> String {
        let body = String::from_utf8_lossy(&out.stdout).to_string();
        assert_eq!(out.status.code(), Some(9), "want {check}: {body}");
        let j = json(&out.stdout);
        assert_eq!(j["error"]["check"], json!(check), "{body}");
        assert!(self.s.writes().is_empty(), "{:?}", self.s.writes());
        j["error"]["message"].as_str().unwrap().to_string()
    }

    #[track_caller]
    fn recorded(&self, out: &Output) -> String {
        assert_eq!(
            out.status.code(),
            Some(0),
            "{}",
            String::from_utf8_lossy(&out.stdout)
        );
        assert_eq!(self.s.writes().len(), 1, "{:?}", self.s.writes());
        self.s
            .rawlog()
            .join("\n")
            .split_once("decisions record")
            .unwrap()
            .1
            .to_string()
    }
}

/// alpha (issue 12, pull request 40), beta (issue 13) and gamma (issue 14).
fn default_rows() -> Value {
    json!([
        {"unit":"Feature 1: the first","worker":"alpha","repo":"acme/app",
         "pull_request":"[#40](https://github.com/acme/app/pull/40)"},
        {"unit":"#13","worker":"beta","repo":"acme/app","pull_request":""},
        {"unit":"acme/lib#14","worker":"gamma","repo":"acme/lib","pull_request":""}
    ])
}

fn default_pick() -> Value {
    json!({"scope":"roadmap","host":"acme/app","units":[
        {"unit":"Milestone 1","title":"the first","issue":"acme/app#12"},
        {"unit":"Milestone 2","title":"the second","issue":null}
    ]})
}

// ---------------------------------------------------------------------------
// Turns nobody typed, and the opening one

#[test]
fn a_message_from_another_session_is_refused() {
    let c = Case::new("alpha is over");
    c.record(&[
        turn("brief", 1, c.at - 60 * MINUTE, "the brief"),
        turn("typed", 2, c.at - MINUTE, "alpha is over"),
        with(
            turn("peer", 3, c.at, "alpha is over"),
            json!({"origin":{"kind":"peer","from":"x"},"promptSource":"system",
                   "turnOrigin":"peer","isMeta":true}),
        ),
    ]);
    let m = c.refused(&c.rule(), "peer-message");
    assert!(m.contains("another session"), "{m}");
    // The harness's own shape of one, from the guard's fixtures.
    c.fixture("peer-after-typed");
    c.refused(&c.rule(), "peer-message");
}

#[test]
fn a_wake_up_is_refused() {
    let c = Case::new("alpha is over");
    c.fixture("scheduled-wakeup");
    let m = c.refused(&c.rule(), "wake-up");
    assert!(m.contains("wake-up"), "{m}");
}

/// A session-state directory whose ledger says a program sent `SID` a prompt
/// just before the latest turn.
fn woke_ledger(c: &Case) -> String {
    use std::os::unix::fs::PermissionsExt;
    let root = c.s.root.join("ws");
    std::fs::create_dir_all(root.join(".niwa")).unwrap();
    std::fs::write(root.join(".niwa/workspace.toml"), "").unwrap();
    let state = root.join(".niwa-launch/session-state");
    std::fs::create_dir_all(&state).unwrap();
    let body = json!({"schema":"niwa.session-state/v1","session_id":SID,
        "ledger":[{"at":stamp(c.at - 1000),"kind":"observe",
                   "by":{"watcher":{"pid":1,"host":"h","start":stamp(c.at - MINUTE)},
                         "armed_by_user":"u"}}]});
    let p = state.join(format!("{SID}.json"));
    std::fs::write(&p, body.to_string()).unwrap();
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600)).unwrap();
    state.display().to_string()
}

#[test]
fn a_wake_up_that_reads_as_typed_is_refused_by_the_ledger() {
    let c = Case::new("alpha is over");
    let state = woke_ledger(&c);
    let env = [("NIWA_SESSION_STATE_DIR", state.as_str())];
    let out = c.run(&["--in", "manager", "--unit", "alpha"], &env);
    c.refused(&out, "wake-up");
}

#[test]
fn the_opening_turn_is_refused() {
    let c = Case::new("");
    c.record(&[turn("brief", 1, c.at, "alpha is over")]);
    let m = c.refused(&c.rule(), "opening-turn");
    assert!(m.contains("opening turn"), "{m}");
    c.fixture("dispatch-brief");
    c.refused(&c.rule(), "opening-turn");
}

#[test]
fn a_notice_and_a_hooks_text_are_refused() {
    let c = Case::new("alpha is over");
    for f in ["notify-after-typed", "hook-after-typed"] {
        c.fixture(f);
        c.refused(&c.rule(), "not-typed");
    }
}

#[test]
fn a_session_with_no_owner_or_no_record_to_read_is_refused() {
    let c = Case::new("alpha is over");
    let args = ["--in", "manager", "--unit", "alpha"];
    for env in [
        ("CLAUDE_CODE_SESSION_ATTENDED", "0"),
        ("KOTO_RUN_MODE", "unattended"),
    ] {
        c.refused(&c.run(&args, &[env]), "unattended");
    }
    for env in [
        ("CLAUDE_CODE_SESSION_ID", ""),
        ("CLAUDE_CODE_SESSION_ID", "no-such-session"),
        ("CLAUDE_CODE_SESSION_ID", "../made-up/made-up-session-1"),
        ("CLAUDE_CONFIG_DIR", "/nowhere"),
    ] {
        c.refused(&c.run(&args, &[env]), "record");
    }
    // Refused before koto is called at all.
    assert!(c.s.log().is_empty(), "{:?}", c.s.log());
}

// ---------------------------------------------------------------------------
// A message the session's host passed in

const UNATTENDED: (&str, &str) = ("CLAUDE_CODE_SESSION_ATTENDED", "0");

/// The turn `v` starts, passed in by the session's host, which states that a
/// person sent it.
fn stated(v: Value) -> Value {
    with(v, json!({"promptSource":"sdk"}))
}

impl Case {
    /// The brief, then `latest`, in an unattended session; and what a ruling
    /// from there says. No case here is let through by
    /// `SHIRABE_QUESTION_HOST`, so it is set to this session.
    fn rule_unattended(&self, latest: Value) -> Output {
        self.record(&[turn("brief", 1, self.at - 60 * MINUTE, "the brief"), latest]);
        self.run(
            &["--in", "manager", "--unit", "alpha"],
            &[UNATTENDED, ("SHIRABE_QUESTION_HOST", SID)],
        )
    }
}

#[test]
fn a_message_the_host_states_the_owner_sent_is_recorded_as_theirs() {
    let args = ["--in", "manager", "--unit", "alpha"];
    for env in [&[][..], &[UNATTENDED], &[("KOTO_RUN_MODE", "unattended")]] {
        let c = Case::new("");
        c.record(&[
            turn("brief", 1, c.at - 60 * MINUTE, "the brief"),
            stated(turn("later", 2, c.at, "alpha is over")),
        ]);
        let args = c.recorded(&c.run(&args, env));
        assert!(args.contains("person:owner"), "{env:?}: {args}");
    }
}

#[test]
fn an_unattended_message_without_the_hosts_statement_is_refused() {
    let c = Case::new("");
    // The host says who sent its message in the origin alone: without one, a
    // turn's label of a person's isn't enough.
    for by in ["sdk", "human"] {
        let mut v = stated(turn("later", 2, c.at, "alpha is over"));
        v.as_object_mut().unwrap().remove("origin");
        v["turnOrigin"] = json!(by);
        c.refused(&c.rule_unattended(v), "unattended");
    }
    // Nor does the label of a message typed at a terminal state it there.
    let v = turn("later", 2, c.at, "alpha is over");
    c.refused(&c.rule_unattended(v), "unattended");
}

#[test]
fn an_unattended_sessions_opening_message_is_refused_though_stated() {
    let c = Case::new("");
    c.record(&[stated(turn("brief", 1, c.at, "alpha is over"))]);
    let args = ["--in", "manager", "--unit", "alpha"];
    c.refused(&c.run(&args, &[UNATTENDED]), "unattended");
    c.refused(&c.run(&args, &[]), "opening-turn");
}

/// The refusal never says that nothing states who sent a message whose host
/// did, nor speaks of a turn it couldn't read.
#[test]
fn an_unattended_refusal_gives_the_true_reason() {
    let args = ["--in", "manager", "--unit", "alpha"];
    let c = Case::new("");
    let ruled = |check: &str| c.refused(&c.run(&args, &[UNATTENDED]), check);
    c.record(&[stated(turn("brief", 1, c.at, "alpha is over"))]);
    let msg = ruled("unattended");
    assert!(!msg.contains("nothing states"), "{msg}");
    assert!(msg.contains("the one that opened it"), "{msg}");
    // An opening message its host says nothing of keeps the old words.
    c.record(&[turn("brief", 1, c.at, "alpha is over")]);
    let msg = ruled("unattended");
    assert!(msg.contains("nothing states"), "{msg}");

    let env = [UNATTENDED, ("CLAUDE_CODE_SESSION_ID", "no-such-session")];
    let msg = c.refused(&c.run(&args, &env), "record");
    assert!(msg.contains("record can't be read"), "{msg}");
}

#[test]
fn an_unattended_scheduled_wake_up_is_refused() {
    let c = Case::new("");
    let v = with(
        turn("wake", 2, c.at, "alpha is over"),
        json!({"turnOrigin":"scheduled","origin":{"kind":"scheduled"},"promptSource":"system"}),
    );
    c.refused(&c.rule_unattended(v), "unattended");
}

#[test]
fn an_unattended_background_notice_is_refused() {
    let c = Case::new("");
    let v = with(
        turn("notice", 2, c.at, "alpha is over"),
        json!({"turnOrigin":"task_notification","origin":{"kind":"task-notification"},
               "promptSource":"system"}),
    );
    c.refused(&c.rule_unattended(v), "unattended");
}

#[test]
fn an_unattended_message_from_another_session_is_refused() {
    let c = Case::new("");
    let v = with(
        stated(turn("peer", 2, c.at, "alpha is over")),
        json!({"turnOrigin":"peer","origin":{"kind":"peer","from":"x"}}),
    );
    c.refused(&c.rule_unattended(v), "unattended");
}

#[test]
fn an_unattended_subagents_message_is_refused_though_stated() {
    let c = Case::new("");
    let v = with(
        stated(turn("aside", 2, c.at, "alpha is over")),
        json!({"isSidechain":true}),
    );
    c.refused(&c.rule_unattended(v), "unattended");
}

// ---------------------------------------------------------------------------
// What the turn names

#[test]
fn a_turn_that_names_no_unit_is_refused() {
    for text in [
        "yes, close it",
        "",
        "alphabet soup",
        "alpha-2 is over",
        "see docs/alpha",
        "alpha.md",
        "acme/lib#12",
        "x/acme/app#12",
        "acme/app#120",
        "#120",
        "#1",
        "12",
        "https://github.com/acme/app/issues/123",
        "https://github.com/acme/lib/issues/12",
        "https://github.com/acme/app/pull/12",
        "https://github.com/acme/app/pull/401",
        "https://example.com/acme/app/issues/12",
    ] {
        let c = Case::new(text);
        let m = c.refused(&c.rule(), "names-no-unit");
        assert!(m.contains("alpha"), "says how to name it: {m}");
    }
}

#[test]
fn a_turn_that_names_another_unit_is_refused() {
    for text in [
        "beta is over",
        "#13 is over",
        "#14 is over",
        "https://github.com/acme/app/issues/13 is over",
    ] {
        let c = Case::new(text);
        let m = c.refused(&c.rule(), "names-another-unit");
        assert!(m.contains("another unit"), "{m}");
    }
}

#[test]
fn a_number_never_counts_as_a_topic_made_of_digits() {
    // The unit `12` is another thing than the issue #12, which here is the
    // first row's.
    let mut rows = default_rows();
    rows[2]["worker"] = json!("12");
    let twelve = |text: &str| {
        let c = Case::new(text);
        c.rows(&rows);
        let out = c.run(&["--in", "manager", "--unit", "12"], &[]);
        (c, out)
    };
    for text in ["#12 is over", "acme/app#12 is over"] {
        let (c, out) = twelve(text);
        assert_eq!(out.status.code(), Some(9), "{text}: {out:?}");
        assert!(c.s.writes().is_empty(), "{text}: {:?}", c.s.writes());
    }
    let (c, out) = twelve("12 is over");
    assert_eq!(out.status.code(), Some(0), "{out:?}");
    assert_eq!(c.s.writes().len(), 1);
}

#[test]
fn a_number_two_units_share_is_refused() {
    // The same number as an issue of another repository, and as another
    // unit's pull request.
    let mut lib_issue = default_rows();
    lib_issue[2]["unit"] = json!("acme/lib#12");
    let mut other_pr = default_rows();
    other_pr[1]["pull_request"] = json!("[#12](https://github.com/acme/lib/pull/12)");
    for rows in [lib_issue, other_pr] {
        let c = Case::new("#12 is over");
        c.rows(&rows);
        let m = c.refused(&c.rule(), "number-shared");
        assert!(m.contains("#12") && m.contains("2 units"), "{m}");
        assert!(!m.contains("share"), "they are two things: {m}");
        assert!(m.contains("`alpha`") && !m.contains("URL"), "{m}");
        // Its topic still names it, and so does the full name of its issue.
        for text in ["#12 is over, that is alpha", "acme/app#12 is over"] {
            let c = Case::new(text);
            c.rows(&rows);
            c.recorded(&c.rule());
        }
    }
}

#[test]
fn a_number_only_this_unit_has_is_its_name_even_twice() {
    // Its issue, and its own pull request in another repository.
    let mut rows = default_rows();
    rows[0]["pull_request"] = json!("[#12](https://github.com/acme/lib/pull/12)");
    let c = Case::new("#12 is over");
    c.rows(&rows);
    c.recorded(&c.rule());
}

#[test]
fn a_url_ends_where_its_number_does() {
    let (own, other) = (
        "https://github.com/acme/app/issues/12",
        "https://github.com/acme/app/issues/13",
    );
    for text in [
        format!("{other},{own} are over"),
        format!("{other};{own}"),
        format!("[one]({other}),[two]({own})"),
        format!("{other},alpha are over"),
        "https://github.com/ACME/App/issues/12 is over".to_string(),
    ] {
        let c = Case::new(&text);
        c.recorded(&c.rule());
    }
    // What a longer link holds is part of that link.
    for text in [
        format!("https://example.com/?u={other},alpha"),
        format!("https://example.com/?u={own},x"),
        format!("{other}?q=alpha"),
        "https://example.com/a,alpha".to_string(),
    ] {
        let c = Case::new(&text);
        let out = c.rule();
        assert_eq!(out.status.code(), Some(9), "{text}");
        assert!(c.s.writes().is_empty(), "{text}");
    }
}

/// What touches a topic decides whether it's the unit's name or part of
/// another one, such as a repository's: `alpha#13` is issue 13 of a repository
/// called `alpha`, and says nothing about the unit.
#[test]
fn a_topic_joined_to_something_else_is_not_the_units_name() {
    for text in [
        "alpha is over",
        "alpha: over",
        "**alpha:** over",
        "over (alpha)",
        "\"alpha\", over",
        "alpha's over",
        "alpha,beta are over",
        "that's over, alpha.",
        "alpha #13 is over",
        "alpha; over",
        "alpha\u{2014}over",
        "\u{201c}alpha\u{201d} is over",
        "is it `alpha`?",
        "**alpha**'s over",
        "that call is alpha's.",
        "**close alpha**",
        "**alpha,** over",
        "**alpha is *really* over**",
        "**\u{2705} alpha** over",
        "**beta and alpha** are over",
        "**beta** is over and **alpha** too",
        "* alpha is over",
        "both (beta,alpha) are over",
        "feat(beta) is over, alpha",
        "CI is red :-(\nalpha is over",
        "red ;-[ alpha is over\nbetter :-)",
        "board(https://example.com/x), then alpha is over",
        "work(https://github.com/acme/app/pull/41/files). Then alpha",
        "{alpha} and <beta>",
        "<alpha> is over",
        "beta|alpha",
        "alpha...",
        "acme/alpha#13 is over, so alpha is too",
    ] {
        let c = Case::new(text);
        c.recorded(&c.rule());
    }
    for text in [
        "close alpha#13",
        "close alpha#99",
        "close acme/alpha",
        "close acme/alpha#99",
        "close alpha/42",
        "close alpha@v1",
        "close me@alpha",
        "close @alpha",
        "close alpha:72",
        "run tools:alpha",
        "close alpha+2",
        "set unit=alpha",
        "set alpha=1",
        "close alpha\u{2011}2",
        "see github.com/acme/alpha",
        "see https://github.com/acme/alpha",
        "see https://github.com/acme/alpha/issues/99",
        "see https://alpha.example.com/x",
        "see src/alpha/main.rs",
        "see ~/alpha",
        "see alpha.rs",
        "see C:\\alpha\\x",
        "fix alpha::parse",
        "fix tools::alpha",
        "close **alpha**#13",
        "close `alpha`#13",
        "revert feat(alpha): x",
        "run alpha(1)",
        "ask alpha[bot]",
        "close alpha!42",
        "close alpha:(72)",
        "close alpha\u{2013}2",
        "close alpha\u{2010}2",
        "close alpha~2",
        "close alpha&co",
        "close alpha*",
        "delete *alpha",
        "delete the beta* and alpha* branches",
        "delete the *alpha and *beta branches",
        "delete *.md and alpha*",
        "* delete alpha*",
        "- *beta stays\n- alpha* stays",
        "drop *alpha*",
        "revert feat(beta,alpha): x",
        "revert feat(beta, alpha): x",
        "delete src/{beta,alpha}",
        "delete old-{beta,alpha}",
        "delete --{beta,alpha}",
        "delete {alpha,beta}-old",
        "delete {alpha,beta}.md",
        "delete {alpha,beta}/src",
        "feat(beta,\nalpha) is over",
        "delete src/{\n  beta,\n  alpha\n}",
        "delete {\n  alpha,\n  beta\n}.md",
        "see the note(below\nalpha is over",
        "see $alpha",
        "see alpha%20x",
        "see alpha:https://example.com",
        "see [alpha](https://example.com)",
        "see HTTPS://example.com/?alpha",
        "see ftp://example.com/?alpha",
        "see ftp://example.com/a,alpha",
        "see example.com/?alpha",
    ] {
        let c = Case::new(text);
        let out = c.rule();
        assert_eq!(out.status.code(), Some(9), "{text}");
        c.refused(&out, "names-no-unit");
    }
}

/// A number is read as a topic is: joined to something else, it's part of
/// another name, and a comma inside a number doesn't end one.
#[test]
fn a_number_joined_to_something_else_names_nothing() {
    for text in [
        "(#12)",
        "#12: over",
        "#13,#12",
        "**#12**",
        "**close #12**",
        "**close acme/app#12**",
        "#12's over",
        "`https://github.com/acme/app/issues/13`,`https://github.com/acme/app/issues/12`",
        "**https://github.com/acme/app/issues/13**,**https://github.com/acme/app/issues/12**",
    ] {
        let c = Case::new(text);
        c.recorded(&c.rule());
    }
    for text in ["#12@v1", "#12+13", "#12#13", "#12,000", "#12\u{2013}#14"] {
        let c = Case::new(text);
        c.refused(&c.rule(), "names-no-unit");
    }
    let mut rows = default_rows();
    rows[0]["worker"] = json!("71");
    for (text, named) in [
        ("71 is over", true),
        ("71,000 rows", false),
        ("3,71 rows", false),
    ] {
        let c = Case::new(text);
        c.rows(&rows);
        c.log(c.at - 120 * MINUTE, &[c.sent("71", 90)]);
        let out = c.run(&["--in", "manager", "--unit", "71"], &[]);
        if named {
            c.recorded(&out);
        } else {
            c.refused(&out, "names-no-unit");
        }
    }
}

#[test]
fn a_refused_name_comes_with_how_to_write_it() {
    for text in ["alpha#72 is over", "see the note(below\nalpha is over"] {
        let c = Case::new(text);
        let message = c.refused(&c.rule(), "names-no-unit");
        assert!(
            message.contains(
                "to name it in a new message by its topic, `alpha`, with a space on each side"
            ),
            "{message}"
        );
    }
}

#[test]
fn an_issue_several_units_share_names_none_of_them() {
    let mut rows = default_rows();
    rows[1]["unit"] = json!("Feature 1: the first");
    for (text, check) in [
        ("#12 is over", "number-shared"),
        ("acme/app#12 is over", "number-shared"),
        (
            "https://github.com/acme/app/issues/12 is over",
            "url-shared",
        ),
    ] {
        for unit in ["alpha", "beta"] {
            let c = Case::new(text);
            c.rows(&rows);
            let m = c.refused(&c.run(&["--in", "manager", "--unit", unit], &[]), check);
            assert!(m.contains("one issue that 2 units share"), "{m}");
            assert!(m.contains(&format!("`{unit}`")), "{m}");
            assert!(!m.contains("by the URL"), "{m}");
        }
    }
    // What only one of them has still names it.
    for text in [
        "alpha is over",
        "https://github.com/acme/app/pull/40 is over",
        "acme/app#40 is over",
        "acme/app#12: https://github.com/acme/app/pull/40 is over",
    ] {
        let c = Case::new(text);
        c.rows(&rows);
        c.recorded(&c.rule());
    }
    // A pull request two units share, likewise.
    let mut rows = default_rows();
    rows[1]["pull_request"] = rows[0]["pull_request"].clone();
    let c = Case::new("https://github.com/acme/app/pull/40");
    c.rows(&rows);
    let m = c.refused(&c.rule(), "url-shared");
    assert!(m.contains("one pull request that 2 units share"), "{m}");
}

#[test]
fn a_refusal_advises_only_a_url_that_would_name_the_unit() {
    let advice = |rows: &Value| {
        let c = Case::new("yes, close it");
        c.rows(rows);
        c.refused(&c.rule(), "names-no-unit")
    };
    let m = advice(&default_rows());
    assert!(m.contains("the URL of its pull request or issue"), "{m}");
    // A merge empties the pull request's cell.
    let mut merged = default_rows();
    merged[0]["pull_request"] = json!("");
    let m = advice(&merged);
    assert!(m.ends_with("the URL of its issue"), "{m}");
    merged[1]["unit"] = json!("Feature 1: the first");
    let m = advice(&merged);
    assert!(
        m.ends_with("by its topic, `alpha`, with a space on each side"),
        "{m}"
    );
}

#[test]
fn a_number_is_refused_when_any_rows_issue_cannot_be_established() {
    let broken = |c: &Case, how: &str| match how {
        "missing" => c.drop_key("coord/pick.json"),
        "malformed" => c.key("coord/pick.json", "{"),
        "no units" => c.pick(&json!({"host":"acme/app"})),
        "not listed" => c.pick(&json!({"host":"acme/app","units":[]})),
        "no issue key" => {
            c.pick(&json!({"host":"acme/app","units":[{"unit":"Milestone 1","title":"t"}]}))
        }
        "bad issue" => {
            c.pick(&json!({"host":"acme/app","units":[{"unit":"Feature 1","issue":"#12"}]}))
        }
        "listed twice" => c.pick(&json!({"host":"acme/app","units":[
            {"unit":"Feature 1","issue":"acme/app#12"},
            {"unit":"Milestone 1","issue":"acme/app#15"}]})),
        _ => unreachable!(),
    };
    for how in [
        "missing",
        "malformed",
        "no units",
        "not listed",
        "no issue key",
        "bad issue",
        "listed twice",
    ] {
        // Its own pull request's number, which no row is known to share.
        let c = Case::new("#40 is over");
        broken(&c, how);
        let m = c.refused(&c.rule(), "number-unsettled");
        assert!(m.contains("#40"), "{how}: {m}");
        assert!(!m.contains("or issue"), "advises a form it refuses: {m}");

        // Its issue's URL can't be told either.
        let c = Case::new("https://github.com/acme/app/issues/12 is over");
        broken(&c, how);
        let m = c.refused(&c.rule(), "issue-unsettled");
        assert!(!m.contains("or issue"), "advises a form it refuses: {m}");

        // Its topic and its pull request's URL don't rest on that file.
        for text in ["alpha is over", "https://github.com/acme/app/pull/40"] {
            let c = Case::new(text);
            broken(&c, how);
            c.recorded(&c.rule());
        }
    }
    // Another row's issue counts as much as this one's, and so does a pull
    // request cell that can't be read.
    let mut rows = default_rows();
    rows[1]["unit"] = json!("Feature 9: unknown to the file");
    let mut cell = default_rows();
    cell[1]["pull_request"] = json!("soon");
    let mut two_numbers = default_rows();
    two_numbers[1]["pull_request"] = json!("[#50](https://github.com/acme/app/pull/51)");
    for r in [rows, cell, two_numbers] {
        let c = Case::new("#12 is over");
        c.rows(&r);
        c.refused(&c.rule(), "number-unsettled");
    }
}

#[test]
fn a_unit_the_record_does_not_hold_is_refused() {
    let c = Case::new("delta is over");
    let out = c.run(&["--in", "manager", "--unit", "delta"], &[]);
    c.refused(&out, "no-holding");
    let c = Case::new("alpha is over");
    c.drop_key("record/holdings");
    c.refused(&c.rule(), "no-holding");
    c.key("record/holdings", "{}");
    c.refused(&c.rule(), "holdings");
    let mut twice = default_rows();
    twice[1]["worker"] = json!("alpha");
    c.rows(&twice);
    c.refused(&c.rule(), "holdings");
}

// ---------------------------------------------------------------------------
// The turn and the unit's dispatch

#[test]
fn a_turn_from_before_the_units_latest_dispatch_is_refused() {
    let c = Case::new("send out alpha");
    let start = c.at - 120 * MINUTE;
    // The message that asked for the work, then the dispatch it asked for.
    c.log(start, &[c.sent("alpha", -1)]);
    let m = c.refused(&c.rule(), "before-dispatch");
    assert!(m.contains("dispatched"), "{m}");
    // The latest dispatch counts, not the first, and a turn in the same
    // instant is not later.
    c.log(start, &[c.sent("alpha", 90), c.sent("alpha", -1)]);
    c.refused(&c.rule(), "before-dispatch");
    c.log(start, &[c.sent("alpha", 0)]);
    c.refused(&c.rule(), "before-dispatch");
    // A message queued into the same turn after the dispatch doesn't make the
    // one before it later: the time is that of the text recorded.
    c.record(&[
        turn("brief", 1, c.at - 60 * MINUTE, "the brief"),
        turn("later", 2, c.at, "send out alpha"),
        with(
            turn("later", 2, c.at + MINUTE, "looks good"),
            json!({"promptSource":"queued"}),
        ),
    ]);
    c.log(
        start,
        &[evidence(
            "dispatch",
            json!({"dispatched":"sent","topic":"alpha"}),
            c.at + MINUTE / 2,
        )],
    );
    c.refused(&c.rule(), "before-dispatch");
    c.record(&[
        turn("brief", 1, c.at - 60 * MINUTE, "the brief"),
        turn("later", 2, c.at, "alpha is over"),
    ]);
    // Another unit's dispatch, and another state's evidence, are not this
    // unit's.
    let other = evidence("wait", json!({"topic":"alpha"}), c.at + MINUTE);
    c.log(start, &[c.sent("alpha", 90), c.sent("beta", -1), other]);
    c.recorded(&c.rule());
}

#[test]
fn a_unit_carried_from_an_earlier_run_is_bounded_by_this_runs_start() {
    // The log holds no dispatch of alpha: it was sent before this run.
    let c = Case::new("alpha is over");
    c.log(c.at + MINUTE, &[]);
    let m = c.refused(&c.rule(), "before-dispatch");
    assert!(m.contains("started"), "{m}");
    c.log(c.at - 5 * MINUTE, &[c.sent("beta", 2)]);
    c.recorded(&c.rule());
}

#[test]
fn a_turn_or_dispatch_with_no_time_is_refused() {
    let c = Case::new("alpha is over");
    let start = c.at - 120 * MINUTE;
    let undated = with(c.sent("alpha", 90), json!({"timestamp":"yesterday"}));
    // An unreadable time of the latest dispatch never falls back to an
    // earlier one, or to the run's start.
    c.log(start, &[c.sent("alpha", 100), undated]);
    c.refused(&c.rule(), "no-time");
    c.log_text("{\n");
    let m = c.refused(&c.rule(), "log-unread");
    assert!(m.contains("can't be read"), "{m}");
    // One over the size the store's reader takes, holding no bytes on disk.
    let big = std::fs::File::create(c.log_path()).unwrap();
    big.set_len(64 * 1024 * 1024 + 1).unwrap();
    let m = c.refused(&c.rule(), "log-unread");
    assert!(m.contains("64 MiB"), "{m}");
    std::fs::remove_file(c.log_path()).unwrap();
    c.refused(&c.rule(), "log-unread");

    let c = Case::new("alpha is over");
    for t in [json!(null), json!("yesterday")] {
        c.record(&[
            turn("brief", 1, c.at - 60 * MINUTE, "the brief"),
            with(
                turn("later", 2, c.at, "alpha is over"),
                json!({"timestamp":t}),
            ),
        ]);
        c.refused(&c.rule(), "no-time");
    }
}

#[test]
fn a_turn_that_names_the_unit_is_recorded_as_the_owners() {
    for text in [
        "alpha is over",
        "Close alpha.",
        "(alpha) and beta: both handled elsewhere",
        "is `alpha` done? yes",
        "#12 is over",
        "drop #40, please",
        "[#40](https://github.com/acme/app/pull/40)",
        "https://github.com/acme/app/issues/12",
        "see https://github.com/acme/app/pull/40.",
    ] {
        let c = Case::new(text);
        let out = c.rule();
        let call = c.recorded(&out);
        assert_eq!(
            String::from_utf8_lossy(&out.stdout).split(' ').count(),
            2,
            "one line, `<session> <id>`"
        );
        assert!(out.stdout.starts_with(b"manager 0"), "{out:?}");
        for part in [
            "--kind=judgment",
            "--outcome=settled",
            "--subject=pointer=unit:alpha",
            "--by=person:owner",
            "--surface=terminal",
            &format!("--reason={text}"),
            &format!("--evidence=typed-turn:{SID}/later"),
            "-- manager",
        ] {
            assert!(call.contains(part), "{part} in {call}");
        }
    }
}

// ---------------------------------------------------------------------------
// The text on its way to koto

#[test]
fn text_that_starts_with_a_dash_is_not_a_flag() {
    let c = Case::new("--by=session alpha is over");
    let call = c.recorded(&c.rule());
    assert!(
        call.contains("--reason=--by=session alpha is over"),
        "{call}"
    );
}

#[test]
fn text_too_long_for_koto_is_refused_and_never_cut_short() {
    let fits = format!("alpha {}", "x".repeat(4096 - 6));
    let c = Case::new(&fits);
    let call = c.recorded(&c.rule());
    assert!(call.contains(&fits), "stored whole");

    let c = Case::new(&format!("{fits}x"));
    let m = c.refused(&c.rule(), "text-too-long");
    assert!(m.contains("4097") && m.contains("4096"), "{m}");

    // The size is the refusal even when the text also looks like a secret.
    let c = Case::new(&format!("{fits} MARK ghp_{}", "a1B2".repeat(9)));
    let m = c.refused(&c.rule(), "text-too-long");
    assert!(!m.contains("MARK"), "{m}");
}

#[test]
fn text_shaped_like_a_secret_is_refused_without_printing_it() {
    let c = Case::new(&format!("alpha MARK ghp_{}", "a1B2".repeat(9)));
    let out = c.rule();
    assert_eq!(out.status.code(), Some(1), "{:?}", out.status);
    assert_eq!(json(&out.stdout)["error"]["field"], json!("reply"));
    assert!(c.s.writes().is_empty(), "{:?}", c.s.writes());
    let all = [out.stdout, out.stderr].concat();
    assert!(!String::from_utf8_lossy(&all).contains("MARK"));
}

#[test]
fn arguments_are_checked_before_anything_is_read() {
    let c = Case::new("alpha is over");
    for args in [&["--unit", "alpha"][..], &["--in", "manager"]] {
        let out = c.run(args, &[]);
        assert_eq!(out.status.code(), Some(2), "{args:?}: {out:?}");
    }
    // A topic koto could not hold as the pointer `unit:<topic>`, or that no
    // record's row could carry.
    let long = "a".repeat(124);
    for unit in ["", "a b", "-x", "a/b", "a:b", long.as_str()] {
        let out = c.run(&["--in", "manager", &format!("--unit={unit}")], &[]);
        assert_eq!(out.status.code(), Some(1), "{unit:?}: {out:?}");
    }
    let out = c.run(&["--in=--help", "--unit", "alpha"], &[]);
    assert_eq!(out.status.code(), Some(1), "{out:?}");
    assert!(c.s.log().is_empty(), "{:?}", c.s.log());
}

#[test]
fn a_missing_koto_exits_3() {
    let c = Case::new("alpha is over");
    c.s.write("version", "0.1.0");
    assert_eq!(c.rule().status.code(), Some(3));
}
