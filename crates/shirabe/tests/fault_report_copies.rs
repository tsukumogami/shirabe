//! Copied lines: an invented repository, an invented record of a session and
//! a small plugin, with what a session writes since it started a report.

mod fault_report_support;

use std::collections::BTreeSet;
use std::fs;
use std::os::unix::fs::{symlink, PermissionsExt};
use std::path::{Path, PathBuf};
use std::time::Duration;

use fault_report_support::{Said, Who, World};
use serde_json::{json, Value};
use shirabe::fault_report::check::{Draft, Published, Rule};
use shirabe::fault_report::copies::{copies, Copies, Places};
use shirabe::question_guard::parse_timestamp;

const OPENING: &str = include_str!("../../../scripts/fault-report/opening-line.txt");
const SESSION: &str = "5e55e55e-1111-4222-8333-444455556666";

const BEFORE: &str = "2026-01-05T10:00:00.000Z";
const START: &str = "2026-01-05T11:00:00.000Z";
const AFTER: &str = "2026-01-05T12:00:00.000Z";

/// An invented private line of 40 characters or more. It's put together here,
/// so that no published file has it, this one included.
fn line(n: usize) -> String {
    let words = [
        "harvest", "ledger", "wants", "seven", "baskets", "before", "dusk",
    ];
    let turned: Vec<&str> = (0..words.len()).map(|i| words[(i + n) % 7]).collect();
    format!("{} q{n}", turned.join(" "))
}

struct Scene {
    w: World,
    entries: Vec<Value>,
    helper: Vec<Value>,
    since: bool,
}

impl Scene {
    fn new() -> Scene {
        let w = World::new();
        for (path, text) in [
            ("invented-names.txt", "demo\nacme\ndemo-run\n"),
            (
                "exempt-words.txt",
                "the\nstep\nstopped\nwithout\na\nmessage\n",
            ),
        ] {
            w.write(&format!("plugin/scripts/fault-report/{path}"), text);
        }
        w.write(
            "plugin/skills/plan/SKILL.md",
            "# Plan\n\nWrite each outline before its first issue.\n\
             echo \"no outline for $skill in the run $run today\"\n",
        );
        w.write("report/draft.md", "");
        let mut s = Scene {
            w,
            entries: Vec::new(),
            helper: Vec::new(),
            since: true,
        };
        s.entries.push(
            json!({"type": "user", "timestamp": BEFORE, "message": {"role": "user", "content": "hello"}}),
        );
        s
    }

    fn places(&self) -> Places {
        let below = "account/.claude/projects/p";
        let text = |all: &[Value]| all.iter().map(|e| format!("{e}\n")).collect::<String>();
        self.w
            .write(&format!("{below}/{SESSION}.jsonl"), &text(&self.entries));
        if !self.helper.is_empty() {
            self.w.write(
                &format!("{below}/{SESSION}/subagents/agent-a.jsonl"),
                &text(&self.helper),
            );
        }
        Places {
            repository: Some(self.w.at("repo")),
            home: Some(self.w.at("account")),
            session: Some(SESSION.to_string()),
            since: self.since.then(|| parse_timestamp(START).unwrap()),
            folder: Some(self.w.at("report")),
            file: None,
        }
    }

    /// What's found when `said` is a line of the text.
    fn look(&self, said: &str) -> Copies {
        self.look_in(&self.places(), said)
    }

    fn look_in(&self, places: &Places, said: &str) -> Copies {
        let published = Published::read(&self.w.at("plugin"), BTreeSet::new()).unwrap();
        let text = format!(
            "A step stops\n\n{}\n\n## What happened\n\nIt stopped.\n{said}\n",
            OPENING.trim_end()
        );
        let draft = Draft::parse(text.as_bytes()).unwrap();
        copies(&draft, &published, places, Duration::from_secs(60))
    }

    #[track_caller]
    fn refuses(&self, said: &str) {
        let looked = self.look(said);
        assert!(looked.missing.is_empty(), "{:?}", looked.missing);
        let lines: Vec<_> = looked.found.iter().map(|f| (f.rule, f.line)).collect();
        assert_eq!(lines, [(Rule::Copies, 8)], "{said}");
    }

    #[track_caller]
    fn accepts(&self, said: &str) {
        let looked = self.look(said);
        assert!(looked.missing.is_empty(), "{:?}", looked.missing);
        assert!(looked.found.is_empty(), "{said}: {:?}", looked.found);
    }

    fn says(&mut self, at: &str, words: &str) {
        self.entries
            .push(assistant(at, json!([{"type": "text", "text": words}])));
    }

    fn calls(&mut self, at: &str, tool: &str, input: Value, result: Value) {
        let id = format!("toolu_{}", self.entries.len());
        self.entries.extend(call(at, &id, tool, input, result));
    }
}

fn assistant(at: &str, content: Value) -> Value {
    json!({"type": "assistant", "timestamp": at, "message": {"role": "assistant", "content": content}})
}

/// A call and its result; `result` is what the tool says and, as an object,
/// its structured form.
fn call(at: &str, id: &str, tool: &str, input: Value, result: Value) -> [Value; 2] {
    let shown = match &result {
        Value::String(s) => s.clone(),
        other => other["shown"].as_str().unwrap_or("done").to_string(),
    };
    [
        assistant(
            at,
            json!([{"type": "tool_use", "id": id, "name": tool, "input": input}]),
        ),
        json!({"type": "user", "timestamp": at, "toolUseResult": result, "message": {"role": "user",
            "content": [{"type": "tool_result", "tool_use_id": id, "content": shown}]}}),
    ]
}

fn shell(command: &str) -> Value {
    json!({"command": command, "description": "Run it"})
}

fn at(path: PathBuf) -> String {
    path.to_str().unwrap().to_string()
}

#[test]
fn a_line_of_any_text_file_in_the_work_tree_is_refused() {
    let s = Scene::new();
    s.w.write("repo/notes/plan.md", &format!("# x\n\n{}\n", line(1)));
    s.w.write("repo/.gitignore", "local\n");
    s.w.write("repo/local/.env", &format!("A=1\n{}", line(2)));
    s.w.write("elsewhere.txt", &line(3));
    symlink(s.w.at("elsewhere.txt"), s.w.at("repo/link.txt")).unwrap();
    let wide: Vec<u8> = std::iter::once(0xfeff)
        .chain(line(4).encode_utf16())
        .flat_map(u16::to_le_bytes)
        .collect();
    fs::write(s.w.at("repo/wide.txt"), wide).unwrap();
    s.w.write(
        "repo/end.log",
        &format!("{}\n{}", "x\n".repeat(900_000), line(5)),
    );
    for n in 1..=5 {
        s.refuses(&line(n));
    }
    s.accepts(&line(6));
}

#[test]
fn a_copy_is_found_in_every_dress() {
    let mut s = Scene::new();
    let l = line(1);
    let signs = line(5).replace("seven", "seven's -- \"few\"");
    s.w.write("repo/signs.txt", &signs);
    s.w.write(
        "repo/a.txt",
        &format!("  12. `{}`\t\n", line(1).replace(' ', "  ")),
    );
    s.w.write(
        "repo/long.txt",
        &format!("before it {} after it\n", line(2)),
    );
    s.calls(
        BEFORE,
        "Bash",
        shell("grep -n x f"),
        json!(format!(
            "a/b.txt:12:{}\n\u{1b}[31m{}\u{1b}[0m\n",
            line(3),
            line(4)
        )),
    );
    for dressed in [
        l.clone(),
        format!("- {l}"),
        format!("3. {l}"),
        format!("> {l}"),
        format!("\"{l}\""),
        format!("`{l}`"),
        format!("- **{l}**"),
        l.replace(' ', "   "),
        // Tidied on the way.
        format!("{}{}.", l[..1].to_uppercase(), &l[1..]),
        l.replace("seven", "`seven`"),
        l.replace("seven", "**seven**"),
        signs
            .replace('\'', "\u{2019}")
            .replace("--", "\u{2014}")
            .replace(" \"", " \u{201c}")
            .replace('"', "\u{201d}"),
        format!("The step said {l} and then it stopped."),
        // A piece of a longer line.
        line(2)[..24].to_string(),
        format!("\"{}\"", &line(2)[5..30]),
        format!("The step said {} and stopped.", line(3)),
        format!("The step said {} and stopped.", line(4)),
    ] {
        s.refuses(&dressed);
    }
}

#[test]
fn twenty_characters_are_a_copy_and_nineteen_are_not() {
    let s = Scene::new();
    let twenty = &line(1)[..20].replace(' ', "-");
    let nineteen = &line(2)[..19].replace(' ', "-");
    s.w.write("repo/a.txt", &format!("{twenty}\n{nineteen}\n"));
    s.w.write("repo/b.txt", &line(3));
    s.refuses(twenty);
    s.refuses(&format!("It said {twenty} here."));
    s.accepts(nineteen);
    s.accepts(&format!("It said {nineteen} here."));
    s.refuses(&line(3)[..20]);
    s.accepts(&line(3)[..19]);
}

#[test]
fn what_the_session_was_told_or_shown_is_compared_at_any_time() {
    for when in [BEFORE, AFTER] {
        let mut s = Scene::new();
        s.entries.push(json!({"type": "user", "timestamp": when,
            "message": {"role": "user", "content": line(1)}}));
        s.calls(
            when,
            "Bash",
            shell("make"),
            json!({"shown": line(2), "stderr": line(3)}),
        );
        s.calls(
            when,
            "Read",
            json!({"file_path": "/x/y"}),
            json!({"file": {"content": line(4)}}),
        );
        s.entries
            .push(json!({"type": "attachment", "timestamp": when,
            "attachment": {"type": "hook_success", "stdout": line(5)}}));
        s.entries
            .push(json!({"type": "a-kind-nobody-knows", "timestamp": when, "x": [{"y": line(6)}]}));
        // Quoting a line doesn't make it the session's own.
        for n in 1..=6 {
            s.says(AFTER, &line(n));
        }
        for n in 1..=6 {
            s.refuses(&line(n));
        }
    }
}

#[test]
fn what_only_a_helper_saw_is_compared() {
    let mut s = Scene::new();
    s.helper
        .extend(call(AFTER, "h1", "Bash", shell("make"), json!(line(1))));
    s.helper
        .push(assistant(AFTER, json!([{"type": "text", "text": line(1)}])));
    s.refuses(&line(1));
    // A result too long for the record lies in a file beside it.
    let file =
        "account/.claude/projects/p/5e55e55e-1111-4222-8333-444455556666/tool-results/b1.txt";
    s.w.write(file, &line(2));
    let kept = at(s.w.at(file));
    s.calls(
        AFTER,
        "Bash",
        shell("make"),
        json!({"shown": format!("saved to: {kept}"), "persistedOutputPath": kept}),
    );
    s.refuses(&line(2));
    fs::remove_file(s.w.at(file)).unwrap();
    assert_eq!(s.look("Short.").missing, ["the session's record"]);
}

#[test]
fn the_sessions_own_words_count_until_the_report_is_started() {
    let mut s = Scene::new();
    s.says(BEFORE, &line(1));
    s.says(AFTER, &line(2));
    s.calls(
        AFTER,
        "Bash",
        shell(&format!("echo '{}' | wc", line(3))),
        json!("1"),
    );
    // Entries without a time belong to the one before.
    s.entries.push(
        json!({"type": "api-request-blob", "message": {"role": "assistant",
        "content": [{"type": "text", "text": line(2)}]}}),
    );
    s.entries.push(
        json!({"type": "call-started", "timestamp": AFTER, "toolUseId": "x",
        "name": "Bash", "input": {"command": line(4)}}),
    );
    s.refuses(&line(1));
    for n in 2..=4 {
        s.accepts(&line(n));
    }
    // Without a start, all of them count.
    s.since = false;
    for n in 1..=4 {
        s.refuses(&line(n));
    }
}

#[test]
fn own_words_the_harness_repeats_are_not_compared() {
    let mut s = Scene::new();
    let said = |words: &str| json!([{"type": "text", "text": words}]);
    // A question, with the person's own answer beside the session's.
    s.calls(
        AFTER,
        "AskUserQuestion",
        json!({"questions": [{"question": line(1), "options": [{"label": line(2)}]}]}),
        json!({"shown": format!("\"{}\"=\"{}\", \"{}\"", line(1), line(2), line(3)),
            "answers": {line(1): line(2), "other": line(3)}}),
    );
    s.calls(
        AFTER,
        "Edit",
        json!({"file_path": "/x/y", "old_string": "a", "new_string": line(3)}),
        json!({"newString": line(3), "originalFile": line(4),
            "structuredPatch": [{"lines": [format!("+{}", line(3)), format!("-{}", line(5))]}]}),
    );
    s.accepts(&line(1));
    s.accepts(&line(2));
    for n in 3..=5 {
        s.refuses(&line(n));
    }

    // The same without the structured form, an edit of two lines, and tasks.
    let mut s = Scene::new();
    s.calls(
        AFTER,
        "AskUserQuestion",
        json!({"questions": [{"question": line(1)}]}),
        json!(format!("\"{}\"=\"{}\"", line(1), line(2))),
    );
    let two = format!("{}\n{}", line(3), line(4));
    s.calls(
        AFTER,
        "Edit",
        json!({"file_path": "/x/y", "old_string": "a", "new_string": two}),
        json!({"structuredPatch": [{"lines": [format!("+{}", line(3)), format!("+{}", line(4))]}]}),
    );
    s.calls(
        AFTER,
        "TaskCreate",
        json!({"subject": line(5)}),
        json!({"task": {"subject": line(5)}}),
    );
    s.entries
        .push(json!({"type": "attachment", "timestamp": AFTER,
        "attachment": {"type": "task_reminder", "content": [{"subject": line(5)}]}}));
    s.refuses(&line(2));
    for n in [1, 3, 4, 5] {
        s.accepts(&line(n));
    }

    // The person's answer stands in the message alone.
    let mut s = Scene::new();
    s.calls(
        AFTER,
        "AskUserQuestion",
        json!({"questions": [{"question": line(1)}]}),
        json!({"shown": format!("\"{}\"=\"{}\"", line(1), line(2))}),
    );
    let result = s.entries.last_mut().unwrap().as_object_mut().unwrap();
    result.remove("toolUseResult").unwrap();
    s.accepts(&line(1));
    s.refuses(&line(2));

    // A helper's brief and its answer.
    let mut s = Scene::new();
    s.calls(
        AFTER,
        "Agent",
        json!({"prompt": line(1), "description": line(2)}),
        json!({"shown": line(3), "prompt": line(1), "content": said(&line(3))}),
    );
    s.helper.push(
        json!({"type": "user", "isSidechain": true, "timestamp": AFTER,
        "message": {"role": "user", "content": line(1)}}),
    );
    s.helper.push(assistant(AFTER, said(&line(3))));
    s.helper.push(
        json!({"type": "user", "isSidechain": true, "timestamp": AFTER,
        "message": {"role": "user", "content": line(4)}}),
    );
    s.entries.push(json!({"type": "queue-operation", "timestamp": AFTER,
        "content": format!("<task-notification><summary>{}</summary>{}</task-notification>", line(2), line(3))}));
    s.entries.push(
        json!({"type": "user", "timestamp": AFTER, "message": {"role": "user",
        "content": format!("<task-notification>{}\n{}</task-notification>", line(3), line(5))}}),
    );
    for n in 1..=3 {
        s.accepts(&line(n));
    }
    s.refuses(&line(4));
    s.refuses(&line(5));

    // The summary of a session that was compacted, and its copy.
    for (when, own) in [(AFTER, true), (BEFORE, false)] {
        let mut s = Scene::new();
        s.entries.push(
            json!({"type": "user", "isCompactSummary": true, "timestamp": when,
            "message": {"role": "user", "content": line(1)}}),
        );
        s.entries.push(
            json!({"type": "api-request-blob", "message": {"role": "user",
            "content": said(&line(1))}}),
        );
        if own {
            s.accepts(&line(1));
        } else {
            s.refuses(&line(1));
        }
    }
}

#[test]
fn calls_that_only_serve_the_report_are_left_out() {
    let program = "scripts/fault-report.sh";
    let mut s = Scene::new();
    s.since = false;
    s.w.write(&format!("plugin/{program}"), "");
    s.w.write(&format!("repo/{program}"), "");
    let ours = at(s.w.at(&format!("plugin/{program}")));
    let theirs = at(s.w.at(&format!("repo/{program}")));
    let draft = at(s.w.at("report/draft.md"));
    let other = at(s.w.at("report/output.txt"));
    let left_out = [
        shell(&format!("{ours} show 1234")),
        shell("\"${CLAUDE_PLUGIN_ROOT}/scripts/fault-report.sh\" show 1234 2>&1"),
        shell(&format!("{ours} note <<'END'\nthe text\nEND")),
        shell(&format!("cat {draft}")),
        shell(&format!("cat > {draft} <<'END'\nthe text\nEND")),
    ];
    let compared = [
        shell(&format!("{theirs} show 1234")),
        shell(&format!("{ours} show 1234; make")),
        shell(&format!("{ours} show 1234 && make")),
        shell(&format!("{ours} show $(make)")),
        shell(&format!("{ours} show \"$(make)\"")),
        shell(&format!("{ours} show 1234\nmake")),
        shell(&format!("make | {ours} note")),
        shell(&format!("{ours} note <<END\n$(make)\nEND")),
        shell(&format!("cat {draft} {other}")),
        shell(&format!("make > {draft}")),
        shell("make"),
    ];
    for (inputs, own) in [(&left_out[..], true), (&compared[..], false)] {
        for input in inputs {
            s.entries.truncate(1);
            s.calls(
                AFTER,
                "Bash",
                input.clone(),
                json!({"shown": line(1), "stdout": line(1)}),
            );
            let found = s.look(&line(1)).found;
            assert_eq!(found.is_empty(), own, "{input}");
        }
    }
    for (tool, file, own) in [
        ("Read", &draft, true),
        ("Write", &draft, true),
        ("Edit", &draft, true),
        ("Read", &other, false),
    ] {
        s.entries.truncate(1);
        let input = json!({"file_path": file, "content": line(1)});
        s.calls(
            AFTER,
            tool,
            input,
            json!({"shown": line(1), "content": line(1)}),
        );
        assert_eq!(s.look(&line(1)).found.is_empty(), own, "{tool} {file}");
    }
}

#[test]
fn a_file_in_the_reports_folder_the_workflow_does_not_know_is_compared() {
    let s = Scene::new();
    for own in [
        "draft.md",
        "attempt.sh",
        "report.json",
        "pack-read/a.md",
        "pack-compare/b.md",
    ] {
        s.w.write(&format!("report/{own}"), &line(1));
    }
    s.accepts(&line(1));
    s.w.write("report/output.txt", &line(1));
    s.refuses(&line(1));
}

#[test]
fn the_checked_file_is_not_compared_with_itself() {
    let mut s = Scene::new();
    s.since = false;
    s.w.write("repo/text.md", &line(1));
    let file = at(s.w.at("repo/text.md"));
    s.calls(
        AFTER,
        "Write",
        json!({"file_path": file, "content": line(1)}),
        json!({"content": line(1)}),
    );
    let mut places = s.places();
    places.file = Some(s.w.at("repo/./text.md"));
    assert!(s.look_in(&places, &line(1)).found.is_empty());
    // The same words in another file still count.
    s.w.write("repo/copy.md", &line(1));
    assert_eq!(s.look_in(&places, &line(1)).found.len(), 1);
}

#[test]
fn what_shirabe_publishes_may_stand_in_a_report() {
    let s = Scene::new();
    s.w.write(
        "repo/a.txt",
        "Write each outline before its first issue.\n\
         no outline for demo in the run demo-run today\n\
         no outline for harvest in the run demo-run today\n\
         The step stopped without a message\n\
         The step stopped without a ledger\n",
    );
    s.accepts("Write each outline before its first issue.");
    s.accepts("It said: no outline for demo in the run demo-run today");
    s.accepts("The step stopped without a message");
    s.refuses("no outline for harvest in the run demo-run today");
    s.refuses("The step stopped without a ledger");
}

#[test]
fn a_changed_file_of_a_checkout_is_not_published() {
    let s = Scene::new();
    let git = |args: &[&str]| {
        let done = std::process::Command::new("git")
            .args(["-c", "user.name=a", "-c", "user.email=a@example.com"])
            .args(args)
            .current_dir(s.w.at("plugin"))
            .env("GIT_CONFIG_GLOBAL", "/dev/null")
            .output()
            .unwrap();
        assert!(done.status.success(), "git {args:?}");
    };
    s.w.write(
        "repo/a.txt",
        &format!("{}\n{}\n{}\n", line(1), line(2), line(3)),
    );
    s.w.write("plugin/skills/plan/more.md", &line(1));
    git(&["init", "-q"]);
    git(&["add", "."]);
    git(&["commit", "-q", "-m", "first"]);
    s.w.write("plugin/scripts/a.sh", &line(2));
    s.w.write("plugin/untracked.md", &line(3));
    s.accepts(&line(1));
    s.refuses(&line(2));
    s.refuses(&line(3));
}

#[test]
fn a_source_that_can_not_be_read_is_missing() {
    let record = |s: &Scene| {
        s.w.at(&format!("account/.claude/projects/p/{SESSION}.jsonl"))
    };
    let missing = |s: &Scene, places: &Places| s.look_in(places, "Short.").missing;
    let s = Scene::new();
    let places = s.places();
    assert!(missing(&s, &places).is_empty());
    for bad in ["", "\n\n", "not an entry\n"] {
        fs::write(record(&s), bad).unwrap();
        assert_eq!(missing(&s, &places), ["the session's record"], "{bad:?}");
    }
    fs::remove_file(record(&s)).unwrap();
    assert_eq!(missing(&s, &places), ["the session's record"]);

    let places = s.places();
    for without in [
        Places {
            session: None,
            ..places.clone()
        },
        Places {
            home: None,
            ..places.clone()
        },
        Places {
            home: Some(s.w.at("nowhere")),
            ..places.clone()
        },
    ] {
        assert_eq!(missing(&s, &without), ["the session's record"]);
    }
    let gone = Places {
        repository: Some(s.w.at("nowhere")),
        ..places.clone()
    };
    assert_eq!(missing(&s, &gone), ["the repository's files"]);

    // No time at all: neither was looked at to its end.
    let published = Published::read(&s.w.at("plugin"), BTreeSet::new()).unwrap();
    let draft = Draft::parse(b"A title").unwrap();
    let looked = copies(&draft, &published, &places, Duration::ZERO);
    assert_eq!(
        looked.missing,
        ["the repository's files", "the session's record"]
    );

    // Root reads everything.
    fs::set_permissions(record(&s), fs::Permissions::from_mode(0o000)).unwrap();
    if fs::read(record(&s)).is_err() {
        assert_eq!(missing(&s, &places), ["the session's record"]);
    }
}

#[test]
fn a_torn_line_of_the_record_is_still_compared() {
    let s = Scene::new();
    let places = s.places();
    let path = format!("account/.claude/projects/p/{SESSION}.jsonl");
    let whole = fs::read_to_string(s.w.at(&path)).unwrap();
    s.w.write(
        &path,
        &format!("{whole}{{\"content\":\"x\\n{}\\ny", line(1)),
    );
    let looked = s.look_in(&places, &line(1));
    assert!(looked.missing.is_empty());
    assert_eq!(looked.found.len(), 1);
}

#[test]
fn the_command_refuses_a_copy_and_fails_when_the_record_can_not_be_read() {
    let s = Scene::new();
    s.places();
    s.w.write("bin/gh", "#!/bin/sh\nexit 1\n");
    fs::set_permissions(s.w.at("bin/gh"), fs::Permissions::from_mode(0o755)).unwrap();
    fs::create_dir_all(s.w.at("koto-home/sessions")).unwrap();
    fs::remove_dir_all(s.w.at("repo")).unwrap();
    fs::create_dir_all(s.w.at("repo")).unwrap();
    let init = std::process::Command::new("git")
        .args(["init", "-q", "-b", "main"])
        .current_dir(s.w.at("repo"))
        .status();
    assert!(init.unwrap().success());
    s.w.write("repo/a.txt", &line(1));
    let check = |session: &str, text: &str| -> Said {
        s.w.write("draft/text.md", text);
        let file = s.w.at("draft/text.md");
        let mut c =
            s.w.command(Who::Alone(session), &["check", file.to_str().unwrap()]);
        c.env("KOTO_TEST_ACCOUNT_HOME", s.w.at("account"))
            .env("KOTO_HOME", s.w.at("koto-home"))
            .env("GIT_CONFIG_SYSTEM", "/dev/null");
        fault_report_support::run(&mut c, "")
    };
    let text = |more: &str| {
        format!(
            "A step stops\n\n{}\n\n## Versions\n\nshirabe 1.2.3\n\n## Where\n\n- Skill: plan\n\n\
             ## What happened\n\nIt stopped.\n{more}\n\n## What was expected\n\nIt goes on.\n\n\
             ## How to see it\n\nRun it.\n",
            OPENING.trim_end()
        )
    };
    let said = check(SESSION, &text(""));
    assert_eq!(said.code, 0, "{}", said.all());
    let said = check(SESSION, &text(&line(1)));
    assert_eq!(said.code, 1, "{}", said.all());
    assert!(said.out.contains("line 16: copies: "), "{}", said.all());
    assert!(
        !said.all().contains(&line(1)[..12]),
        "the words are printed"
    );

    // A clean text doesn't pass, and a copy is still told, without its words.
    let record =
        s.w.at(&format!("account/.claude/projects/p/{SESSION}.jsonl"));
    fs::write(&record, "not an entry\n").unwrap();
    for (more, copied) in [(String::new(), false), (line(1), true)] {
        let said = check(SESSION, &text(&more));
        assert_eq!(said.code, 5, "{}", said.all());
        assert!(said.err.contains("the session's record"), "{}", said.all());
        assert_eq!(said.out.contains("copies: "), copied, "{}", said.all());
        assert!(
            !said.all().contains(&line(1)[..12]),
            "the words are printed"
        );
    }
    assert!(Path::new(&record).exists());
}
