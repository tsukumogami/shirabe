//! Copied lines: an invented repository, an invented record of a session and
//! a small plugin, with what a session writes since it started a report.

mod fault_report_support;

use std::collections::BTreeSet;
use std::fs;
use std::os::unix::fs::{symlink, FileExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::time::Duration;

use fault_report_support::{Said, Who, World};
use serde_json::{json, Value};
use shirabe::fault_report::check::{check, Checked, Draft, Published, Rule};
use shirabe::fault_report::names::Names;
use shirabe::fault_report::places::Places;
use shirabe::question_guard::parse_timestamp;

const OPENING: &str = include_str!("../../../scripts/fault-report/opening-line.txt");
const SESSION: &str = "5e55e55e-1111-4222-8333-444455556666";

/// The shortest shared part of a line that counts.
const RUN: usize = 40;

const BEFORE: &str = "2026-01-05T10:00:00.000Z";
const START: &str = "2026-01-05T11:00:00.000Z";
const AFTER: &str = "2026-01-05T12:00:00.000Z";

/// An invented private line of 40 characters or more. It's put together here,
/// so that no published file has it, this one included. Two of them have less
/// than [`RUN`] characters in common.
fn line(n: usize) -> String {
    let words = [
        "harvest", "ledger", "wants", "seven", "baskets", "before", "dusk",
    ];
    let turned: Vec<&str> = (0..words.len()).map(|i| words[(i + n) % 7]).collect();
    format!("{} q{n} {}", turned[..4].join(" "), turned[4..].join(" "))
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
                "a\nmessage\nstep\nstopped\nthe\nwithout\n",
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
        let cwd = at(s.w.at("repo"));
        s.entries.push(
            json!({"type": "user", "timestamp": BEFORE, "cwd": cwd, "message": {"role": "user", "content": "hello"}}),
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
            folders: vec![self.w.at("repo")],
            reached: Vec::new(),
            gone: 0,
            missing: Vec::new(),
            home: Some(self.w.at("account")),
            session: Some(SESSION.to_string()),
            since: self.since.then(|| parse_timestamp(START).unwrap()),
            folder: Some(self.w.at("report")),
            file: None,
        }
    }

    /// What's found when `said` is a line of the text.
    fn look(&self, said: &str) -> Checked {
        self.look_in(&self.places(), said)
    }

    fn look_in(&self, places: &Places, said: &str) -> Checked {
        self.look_for(places, said, Duration::from_secs(60))
    }

    fn look_for(&self, places: &Places, said: &str, limit: Duration) -> Checked {
        let published = Published::read(&self.w.at("plugin"), BTreeSet::new()).unwrap();
        let text = format!(
            "A step stops\n\n{}\n\n## What happened\n\nIt stopped.\n{said}\n",
            OPENING.trim_end()
        );
        let draft = Draft::parse(text.as_bytes()).unwrap();
        let mut looked = check(&draft, &published, &Names::default(), places, limit);
        looked.found.retain(|f| f.rule == Rule::Copies);
        looked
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
    // Characters, not bytes.
    let signs =
        |n: usize| "\u{4e00}\u{4e8c}\u{4e09}\u{56db}\u{4e94}".repeat(4)[..n * 3].to_string();
    s.w.write("repo/c.txt", &format!("{}\n", signs(19)));
    s.accepts(&signs(19));
    s.w.write("repo/c.txt", &format!("{}\n", signs(20)));
    s.refuses(&signs(20));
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
         shirabe plan, acme, demo-run\n\
         The step stopped without a message\n",
    );
    s.accepts("Write each outline before its first issue.");
    s.accepts("It said: no outline for demo in the run demo-run today");
    s.accepts("shirabe plan, acme, demo-run");
    s.refuses("no outline for harvest in the run demo-run today");
    // Ordinary words that are free as names are no less a copy.
    s.refuses("The step stopped without a message");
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
    // A pipe nobody writes to doesn't hold the check.
    let made = std::process::Command::new("mkfifo")
        .arg(record(&s))
        .status();
    assert!(made.unwrap().success());
    assert_eq!(missing(&s, &places), ["the session's record"]);
    fs::remove_file(record(&s)).unwrap();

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
        folders: vec![s.w.at("nowhere")],
        ..places.clone()
    };
    assert_eq!(missing(&s, &gone), ["the repository's files"]);

    // No time at all: neither was looked at to its end.
    let published = Published::read(&s.w.at("plugin"), BTreeSet::new()).unwrap();
    let draft = Draft::parse(b"A title").unwrap();
    let names = Names::default();
    let looked = check(&draft, &published, &names, &places, Duration::ZERO);
    assert!(!looked.passed());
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
    // The command also refuses the names of the folders above the repository,
    // so the words of the text are exempt here, wherever the tests run.
    s.w.write(
        "plugin/scripts/fault-report/exempt-words.txt",
        include_str!("../../../scripts/fault-report/exempt-words.txt"),
    );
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

/// The folder beside the session's record.
fn beside(below: &str) -> String {
    format!("account/.claude/projects/p/{SESSION}/{below}")
}

/// Whether taking the rights off `path` keeps this account from reading it.
/// Root reads everything.
fn closed(path: &Path) -> bool {
    fs::set_permissions(path, fs::Permissions::from_mode(0o000)).unwrap();
    if path.is_dir() {
        fs::read_dir(path).is_err()
    } else {
        fs::read(path).is_err()
    }
}

fn open(path: &Path) {
    fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
}

#[test]
fn each_part_of_the_record_that_can_not_be_read_is_missing() {
    let record = ["the session's record"];
    let missing = |s: &Scene, places: &Places| s.look_in(places, "Short.").missing;

    // A helper's record, its folder, a kept result, and a second copy.
    let mut s = Scene::new();
    s.helper
        .push(assistant(AFTER, json!([{"type": "text", "text": "x"}])));
    s.w.write(&beside("tool-results/b1.txt"), "x\n");
    s.w.write(
        &format!("account/.claude/projects/other/{SESSION}.jsonl"),
        "{\"type\":\"user\"}\n",
    );
    let places = s.places();
    assert!(missing(&s, &places).is_empty());
    for part in [
        beside("subagents"),
        beside("subagents/agent-a.jsonl"),
        beside("tool-results"),
        beside("tool-results/b1.txt"),
        beside(""),
        "account/.claude/projects/other".to_string(),
        format!("account/.claude/projects/other/{SESSION}.jsonl"),
    ] {
        let path = s.w.at(&part);
        if closed(&path) {
            assert_eq!(missing(&s, &places), record, "{part}");
        }
        open(&path);
    }
    assert!(missing(&s, &places).is_empty());
    symlink(s.w.at("nowhere"), s.w.at(&beside("tool-results/b2.txt"))).unwrap();
    assert_eq!(missing(&s, &places), record);

    // Links are followed.
    let s = Scene::new();
    s.w.write(
        "moved/agent-b.jsonl",
        &format!("{}\n", json!({"type": "user", "x": line(1)})),
    );
    fs::create_dir_all(s.w.at(&beside(""))).unwrap();
    symlink(s.w.at("moved"), s.w.at(&beside("subagents"))).unwrap();
    s.refuses(&line(1));

    // The record names a helper whose own record is gone.
    let mut s = Scene::new();
    s.calls(
        AFTER,
        "Agent",
        json!({"prompt": "x"}),
        json!({"agentId": "a", "shown": "x"}),
    );
    let places = s.places();
    assert_eq!(missing(&s, &places), record);
    s.w.write(&beside("subagents/agent-a.jsonl"), "");
    assert_eq!(missing(&s, &places), record);
    s.w.write(&beside("subagents/agent-a.jsonl"), "{\"type\":\"user\"}\n");
    assert!(missing(&s, &places).is_empty());

    // So is one that another kind of tool gave, in whatever session's folder.
    let other = "5e55e55e-9999-4222-8333-444455556666";
    for session in [SESSION, other] {
        let mut s = Scene::new();
        let name = format!("account/.claude/projects/p/{session}/tool-results/m1.txt");
        let kept = at(s.w.at(&name));
        let said = json!(format!(
            "Error: result (90,000 characters) is too long. Output has been saved to {kept}.\nRead it."
        ));
        s.calls(BEFORE, "mcp__demo__list", json!({"q": "x"}), said);
        let places = s.places();
        assert_eq!(missing(&s, &places), record, "{session}");
        s.w.write(&name, &line(1));
        s.refuses(&line(1));
    }

    // A long result is named only in what stands in its place.
    let mut s = Scene::new();
    let kept = at(s.w.at(&beside("tool-results/b1.txt")));
    s.calls(
        BEFORE,
        "Bash",
        shell("make"),
        json!(format!(
            "<persisted-output>\nOutput too large (70KB). Full output saved to: {kept}\n\nPreview"
        )),
    );
    let places = s.places();
    assert_eq!(missing(&s, &places), record);
    s.w.write(
        &beside("tool-results/b1.txt"),
        &format!("\0\n{}\n", line(1)),
    );
    s.refuses(&line(1));
    // Who only speaks of such a file names none.
    let mut s = Scene::new();
    s.calls(
        BEFORE,
        "Bash",
        shell("make"),
        json!("It was saved to: /x/tool-results/b9.txt"),
    );
    assert!(missing(&s, &s.places()).is_empty());
}

#[test]
fn a_closed_file_or_folder_of_the_work_tree_is_missing() {
    let s = Scene::new();
    s.w.write("repo/sub/a.txt", "x\n");
    let places = s.places();
    for part in ["repo/sub", "repo/sub/a.txt"] {
        let path = s.w.at(part);
        if closed(&path) {
            let missing = s.look_in(&places, "Short.").missing;
            assert_eq!(missing, ["the repository's files"], "{part}");
        }
        open(&path);
    }
    // A link that leads nowhere is no file.
    symlink("nowhere", s.w.at("repo/link")).unwrap();
    assert!(s.look_in(&places, "Short.").missing.is_empty());
}

#[test]
fn a_typed_line_counts_also_when_the_session_quotes_it() {
    let quoted = format!("The person wrote: {} and more.", line(1));
    let typed = |at: &str, words: String| json!({"type": "user", "timestamp": at, "message": {"role": "user", "content": words}});
    // In a summary, in a task, in a helper's brief and in its answer.
    let mut s = Scene::new();
    s.entries.push(typed(AFTER, line(1)));
    s.entries.push(
        json!({"type": "user", "isCompactSummary": true, "timestamp": AFTER,
        "message": {"role": "user", "content": quoted}}),
    );
    s.calls(AFTER, "TaskCreate", json!({"subject": quoted}), json!("ok"));
    s.calls(AFTER, "Agent", json!({"prompt": quoted}), json!("ok"));
    s.helper
        .push(assistant(AFTER, json!([{"type": "text", "text": quoted}])));
    s.refuses(&line(1));

    // The same when it waited in the queue or came as an attachment.
    for entry in [
        json!({"type": "queue-operation", "timestamp": AFTER, "content": line(1)}),
        json!({"type": "attachment", "timestamp": AFTER,
            "attachment": {"type": "queued_command", "prompt": line(1)}}),
    ] {
        let mut s = Scene::new();
        s.helper
            .push(assistant(AFTER, json!([{"type": "text", "text": line(1)}])));
        s.entries.push(entry);
        s.refuses(&line(1));
    }
}

#[test]
fn a_part_of_an_answer_nobody_knows_is_compared() {
    let mut s = Scene::new();
    s.entries.push(assistant(
        AFTER,
        json!([
            {"type": "text", "text": line(1)},
            {"type": "a-new-kind", "result": line(2)},
            {"type": "text", "text": "x", "citations": [{"cited_text": line(3)}]},
        ]),
    ));
    s.accepts(&line(1));
    s.refuses(&line(2));
    s.refuses(&line(3));
}

#[test]
fn a_command_with_unusual_white_space_comes_to_an_end() {
    let mut s = Scene::new();
    for blank in ["\u{a0}", "\r", "\u{3000}", "\u{b}"] {
        s.calls(
            BEFORE,
            "Bash",
            shell(&format!("cat{blank}x {blank} y{blank}")),
            json!("ok"),
        );
    }
    s.accepts(&line(1));
}

#[test]
fn a_long_part_of_a_line_is_a_copy() {
    let mut s = Scene::new();
    let private = format!("Yesterday {}, which was late", line(1));
    s.calls(BEFORE, "Bash", shell("make"), json!(private));
    let part = |n: usize| line(1)[..n].to_string();
    assert!(line(1).len() > RUN);
    s.refuses(&format!("It says {} at the end.", line(1)));
    // Of whole words: a word that goes on in another way isn't shared.
    let words = part(RUN).rfind(' ').unwrap();
    s.accepts(&format!("It says {}, nothing more.", part(words)));

    // Over the ends of lines, in the text and in what it was taken from.
    let mut s = Scene::new();
    let (first, second) = line(1)
        .split_once(" q1 ")
        .map(|(a, b)| (a.to_string(), b.to_string()))
        .unwrap();
    s.calls(
        BEFORE,
        "Bash",
        shell("make"),
        json!(format!("x {first}\n> q1 {second} y")),
    );
    s.refuses(&format!("It says {} here.", line(1)));
    let looked = s.look(&format!(
        "It says {}\n{} here.",
        first,
        format_args!("q1 {second}")
    ));
    assert_eq!(looked.found.len(), 1, "{:?}", looked.found);
}

#[test]
fn a_long_part_of_the_sessions_own_words_is_no_copy() {
    let long = format!("Yesterday {}, which was late", line(1));
    let part = format!("It says {} at the end.", line(1));
    let content = json!([{"type": "text", "text": long}]);
    let mut s = Scene::new();
    s.says(BEFORE, &long);
    s.calls(
        BEFORE,
        "Bash",
        shell(&format!("echo {long} | wc")),
        json!("1"),
    );
    s.helper.push(assistant(BEFORE, content.clone()));
    s.accepts(&part);
    // Whole lines still are.
    s.refuses(&long);
    s.says(BEFORE, &format!("One.\n{}\nTwo.", line(1)));
    s.refuses(&part);

    // An entry that doesn't clearly say whose it is.
    for (kind, message) in [
        ("user", json!({"role": "assistant", "content": content})),
        ("assistant", json!({"role": "user", "content": content})),
        ("assistant", json!({"content": content})),
        (
            "a-new-kind",
            json!({"role": "assistant", "content": content}),
        ),
        (
            "assistant",
            json!({"role": "assistant", "model": "<synthetic>", "content": content}),
        ),
        (
            "assistant",
            json!({"role": "assistant", "content": [{"type": "a-new-kind", "text": long}]}),
        ),
    ] {
        for when in [BEFORE, AFTER] {
            let mut s = Scene::new();
            let entry = json!({"type": kind, "timestamp": when, "message": message});
            s.entries.push(entry.clone());
            let looked = s.look(&part);
            assert_eq!(looked.found.len(), 1, "{entry}");
        }
    }
}

#[test]
fn what_the_session_quotes_is_found_where_it_was_first() {
    let private = format!("Yesterday {}, which was late", line(1));
    let part = format!("It says {} at the end.", line(1));
    let typed = json!({"type": "user", "timestamp": BEFORE,
        "message": {"role": "user", "content": private}});
    let [_, shown] = call(BEFORE, "t1", "Bash", shell("make"), json!(private));
    for source in [typed, shown] {
        for compacted in [false, true] {
            for when in [BEFORE, AFTER] {
                let mut s = Scene::new();
                s.entries.push(source.clone());
                if compacted {
                    s.entries.push(json!({"type": "system", "timestamp": when,
                        "subtype": "compact_boundary", "content": "Conversation compacted"}));
                    s.entries.push(json!({"type": "user", "timestamp": when,
                        "isCompactSummary": true,
                        "message": {"role": "user", "content": "It went on."}}));
                }
                s.says(when, &format!("They wrote: {private}"));
                s.refuses(&part);
            }
        }
    }
}

#[test]
fn an_entry_counts_from_the_start_on_and_a_result_may_come_before_its_call() {
    let mut s = Scene::new();
    s.says(START, &line(1));
    s.accepts(&line(1));

    s.w.write("plugin/scripts/fault-report.sh", "");
    let ours = at(s.w.at("plugin/scripts/fault-report.sh"));
    let show = shell(&format!("{ours} show 1234"));
    let mut pair = call(BEFORE, "t1", "Bash", show, json!(line(2)));
    pair.reverse();
    s.entries.extend(pair);
    s.accepts(&line(2));
}

#[test]
fn a_kept_result_in_lines_of_json_is_compared() {
    let mut s = Scene::new();
    let file = beside("tool-results/b1.jsonl");
    s.w.write(
        &file,
        &format!("{}\n{}\n", json!({"a": 1}), json!({"text": line(1)})),
    );
    let kept = at(s.w.at(&file));
    s.calls(
        BEFORE,
        "Bash",
        shell("make"),
        json!({"shown": "long", "persistedOutputPath": kept}),
    );
    s.refuses(&line(1));
}

#[test]
fn a_message_of_shirabe_may_be_quoted_with_invented_values() {
    let mut s = Scene::new();
    s.w.write(
        "plugin/scripts/b.sh",
        "echo \"step: the outline of $name isn't written yet, so nothing can be filed for it\"\n",
    );
    s.w.write(
        "plugin/crates/a/src/main.rs",
        "fn main() {\n    eprintln!(\n        \"the leg {leg} has no answer on record, and \\\n         \\\"{}\\\" can't be \\\n         taken for one\",\n        x\n    );\n}\n",
    );
    let script = |v: &str| {
        format!("step: the outline of {v} isn't written yet, so nothing can be filed for it")
    };
    let program = |v: &str| {
        format!("the leg {v} has no answer on record, and \"{v}\" can't be taken for one")
    };
    for v in ["harvest", "acme"] {
        s.calls(
            BEFORE,
            "Bash",
            shell("make"),
            json!(format!("{}\n{}", script(v), program(v))),
        );
    }
    s.accepts(&script("demo"));
    s.accepts(&program("demo"));
    s.accepts(&format!("It printed `{}` twice.", script("acme")));
    s.accepts(&format!("It printed `{}` twice.", program("acme")));
    s.refuses(&script("harvest"));
    s.refuses(&program("harvest"));
}

#[test]
fn a_private_sentence_about_invented_names_is_no_message() {
    let mut s = Scene::new();
    // The words stand in published lines, in their order, but with no value
    // where the names are, or as parts of other words.
    s.w.write(
        "plugin/skills/plan/more.md",
        "It will leave the run open with a note.\n\
         The $step will leaven the $run without it.\n\
         If $a will do, $b does.\n",
    );
    let private = [
        "demo will leave acme with demo-run",
        "acme will leave the demo without it",
        "demo will do acme again and again",
    ];
    for said in private {
        s.entries
            .push(json!({"type": "user", "timestamp": BEFORE, "message": {"role": "user", "content": said}}));
    }
    for said in private {
        s.refuses(said);
    }
}

#[test]
fn a_text_is_found_without_the_escapes_of_its_source() {
    let plain = "row \"nine\" was locked by \"dusk\" caf\u{e9} clerk";
    let escaped = plain.replace('"', "\\\"").replace('\u{e9}', "\\u00e9");
    let mut s = Scene::new();
    let shown = json!(format!("{{\"a\": 1, \"msg\":\"{escaped}\"}}"));
    s.calls(BEFORE, "Bash", shell("make"), shown);
    s.refuses(plain);
    let s = Scene::new();
    s.w.write("repo/a.json", &format!("{{\"msg\":\"x\\n{escaped}\"}}"));
    s.refuses(plain);

    // Each escape counts also when it's the only one.
    let plain = "row nine was locked by dusk / the clerk";
    for escaped in [
        "row nine was\\tlocked by dusk / the clerk",
        "row nine was locked\\r\\nby dusk / the clerk",
        "row nine was locked by dusk \\/ the clerk",
        "row nine was locked by \\u0064usk / the clerk",
    ] {
        let s = Scene::new();
        s.w.write("repo/a.json", &format!("{{\"msg\":\"{escaped}\"}}"));
        let found = s.look(plain).found.len();
        // One with a line end in it is two short lines there.
        assert_eq!(found, usize::from(!escaped.contains("\\n")), "{escaped}");
    }
    let s = Scene::new();
    s.w.write(
        "repo/a.json",
        r#"{"msg":"row nine \ud83e\uddfa was locked"}"#,
    );
    s.refuses("row nine \u{1f9fa} was locked");
}

#[test]
fn a_work_tree_in_a_place_the_outer_one_leaves_out_is_compared() {
    let s = Scene::new();
    let mut places = s.places();
    for (n, tree) in [
        (1, "repo/.git/trees/meadow"),
        (2, "meadow"),
        (3, "repo/inner"),
    ] {
        s.w.write(&format!("{tree}/.git"), "gitdir: x\n");
        s.w.write(&format!("{tree}/a.txt"), &line(n));
    }
    symlink(s.w.at("meadow"), s.w.at("repo/link")).unwrap();
    for folder in ["repo/.git/trees/meadow", "repo/link", "repo/inner"] {
        places.folders.push(s.w.at(folder));
    }
    for n in 1..=3 {
        assert_eq!(s.look_in(&places, &line(n)).found.len(), 1, "{n}");
    }
}

#[test]
fn a_copy_is_found_under_its_marks() {
    let mut s = Scene::new();
    let l = line(1);
    s.calls(
        BEFORE,
        "Bash",
        shell("make"),
        json!(format!("{}\n{}", l, line(2).replace("seven", "s\u{e9}ven"))),
    );
    for dressed in [
        l.replace("seven", "[seven](https://example.com)"),
        l.replace("seven", "~~seven~~"),
        l.replace("seven", "_seven_"),
        l.replace("seven", "__seven__"),
        line(2).replace("seven", "se\u{301}ven"),
        line(2),
    ] {
        s.refuses(&dressed);
    }
    // The end of a sentence in the source isn't in the copy.
    for ended in ["harvest seven ledgers now.", "(harvest seven ledgers now):"] {
        let mut s = Scene::new();
        s.calls(BEFORE, "Bash", shell("make"), json!(ended));
        s.refuses("harvest seven ledgers now");
    }
    // Or the copy has one, and the longer line it's from hasn't.
    let mut s = Scene::new();
    let longer = json!("we harvest seven ledgers now and then");
    s.calls(BEFORE, "Bash", shell("make"), longer);
    for ended in [
        "harvest seven ledgers now.",
        "(harvest seven ledgers now)",
        "\u{201c}harvest seven ledgers now\u{201d}.",
        "(\"harvest seven ledgers now\")",
        "harvest seven ledgers now \u{2014}",
    ] {
        s.refuses(ended);
    }
    // Of twenty characters with the sign, when the longer line has it too.
    for ended in [
        "harvest nine ledger.",
        "(harvest nine ledge)",
        "\"harvest nine ledg\".",
    ] {
        let mut s = Scene::new();
        let longer = json!(format!("we saw {ended} then it went on"));
        s.calls(BEFORE, "Bash", shell("make"), longer);
        s.refuses(ended);
    }
    // Which of the signs belong to it, nothing says.
    let flag = ["--only-", "changed-", "wells"].concat();
    for (source, copy) in [("run # now", "(#)."), ("(#)", "#"), ("#:", "use # now")] {
        let mut s = Scene::new();
        let source = json!(source.replace('#', &flag));
        s.calls(BEFORE, "Bash", shell("make"), source);
        s.refuses(&copy.replace('#', &flag));
    }
    // A blank beside it isn't a part of it.
    let mut s = Scene::new();
    let longer = json!("then we harvest nine ledger and on");
    s.calls(BEFORE, "Bash", shell("make"), longer);
    for marked in ["#", "- #", "1. #", "> #", "- #.", "# \u{2014}"] {
        s.accepts(&marked.replace('#', "harvest nine ledger"));
    }
    // But with the sign after it, it's longer than that.
    for ended in ["# -", "# ...", "# (?)", "( # )", "- #", "# \u{2014}"] {
        let ended = ended.replace('#', "harvest nine ledger");
        let mut s = Scene::new();
        let longer = json!(format!("we saw {ended} then it went on"));
        s.calls(BEFORE, "Bash", shell("make"), longer);
        s.refuses(&ended);
    }
    // The marks can also stand in the source. The line is too short for a part
    // of it to be found without them.
    let short = "harvest seven ledgers now";
    for marked in [
        "[seven](https://example.com)",
        "~~seven~~",
        "**seven**",
        "_seven_",
    ] {
        let mut s = Scene::new();
        let said = json!(short.replace("seven", marked));
        s.calls(BEFORE, "Bash", shell("make"), said);
        s.refuses(short);
    }
}

#[test]
fn a_line_with_a_sign_that_looks_like_another_is_a_copy() {
    // Short enough that no shared part of it counts.
    for sign in "\u{2010}\u{2011}\u{2012}\u{2013}\u{2014}\u{2015}\u{2043}\u{2212}\
                 \u{2018}\u{2019}\u{201b}\u{2032}\u{201c}\u{201d}\u{201f}\u{2033}\
                 \u{2024}\u{b7}\u{2027}\u{22c5}\u{2044}\u{2215}\u{2571}\u{2216}\
                 \u{2572}\u{2236}\u{2026}\u{2022}\u{2192}"
        .chars()
    {
        for text in ["harvest nine # ledgers now", "harvest nine#ledgers now"] {
            let text = text.replace('#', &sign.to_string());
            let mut s = Scene::new();
            s.calls(BEFORE, "Bash", shell("make"), json!(text));
            s.refuses(&text);
        }
    }
    // Two hyphens are written for a long dash, and the other way round.
    let (dash, hyphens) = ("harvest nine \u{2014} ledgers", "harvest nine -- ledgers");
    let hyphen = "harvest nine - ledgers";
    for (source, copy) in [(dash, hyphens), (hyphens, dash), (hyphen, dash)] {
        let mut s = Scene::new();
        s.calls(BEFORE, "Bash", shell("make"), json!(source));
        s.refuses(copy);
    }
}

#[test]
fn a_line_is_found_after_what_a_tool_puts_before_it() {
    for before in [
        "a/file-12-",
        "0001_init.sql:12:",
        "0001_init.sql-12-",
        "a.txt:",
        "12:",
    ] {
        let mut s = Scene::new();
        let twenty = &line(1)[..20];
        s.calls(
            BEFORE,
            "Grep",
            json!({"pattern": "x"}),
            json!(format!("{before}{twenty}")),
        );
        s.refuses(&format!("It says {twenty} here."));
    }
}

#[test]
fn a_file_in_an_older_code_and_one_after_a_long_line_are_compared() {
    let s = Scene::new();
    let accented = line(1).replace("seven", "s\u{e9}ven");
    let old: Vec<u8> = accented.chars().map(|c| c as u8).collect();
    fs::write(s.w.at("repo/old.txt"), old).unwrap();
    s.w.write(
        "repo/long.txt",
        &format!("{} {}\n", "x ".repeat(1_500_000), line(2)),
    );
    s.refuses(&accented);
    s.refuses(&line(2));
    // The signs that only Windows has.
    s.w.write("repo/old.txt", "");
    let signs = "the clerk\u{2019}s nine \u{20ac} ledgers";
    let old = [&b"the clerk\x92s nine \x80 ledgers"[..], b"\n"].concat();
    s.accepts(signs);
    fs::write(s.w.at("repo/old.txt"), old).unwrap();
    s.refuses(signs);
    // Wherever such a line is cut to be read in pieces.
    let cut = |at: usize| format!("{}{} x", " ".repeat(at - 12), line(3));
    for at in [1 << 20, 1 << 21] {
        s.w.write("repo/long.txt", &cut(at));
        s.refuses(&line(3));
    }
}

#[test]
fn only_what_was_written_into_the_checked_file_is_left_out() {
    let mut s = Scene::new();
    let file = at(s.w.at("report/draft.md"));
    let mut places = s.places();
    places.file = Some(s.w.at("report/draft.md"));
    s.calls(
        AFTER,
        "Write",
        json!({"file_path": file, "content": line(1)}),
        json!("ok"),
    );
    // Something else put a second line there.
    let shown = format!("1\u{2192}{}\n2\u{2192}{}\n", line(1), line(2));
    for (tool, input) in [
        ("Read", json!({"file_path": file})),
        ("Bash", shell(&format!("cat {file}"))),
    ] {
        s.entries.truncate(3);
        s.calls(
            LATER,
            tool,
            input,
            json!({"shown": shown, "file": {"content": shown}}),
        );
        s.places();
        assert!(s.look_in(&places, &line(1)).found.is_empty(), "{tool}");
        assert_eq!(s.look_in(&places, &line(2)).found.len(), 1, "{tool}");
    }
}

/// A scene whose checked file is the report's own, with its path.
fn of_the_checked_file() -> (Scene, Places, String) {
    let s = Scene::new();
    let mut places = s.places();
    places.file = Some(s.w.at("report/draft.md"));
    let file = at(s.w.at("report/draft.md"));
    (s, places, file)
}

const LATER: &str = "2026-01-05T12:30:00.000Z";
const LAST: &str = "2026-01-05T12:45:00.000Z";

#[test]
fn what_was_read_in_the_checked_file_before_a_call_wrote_it_is_compared() {
    // A command put it there, and the session wrote it once more.
    let read = |file: &str| json!({"file_path": file});
    let writes = |file: &str| {
        [
            (
                "Write",
                json!({"file_path": file, "content": format!("# A step stops\n{}", line(1))}),
            ),
            (
                "Edit",
                json!({"file_path": file, "old_string": "x", "new_string": line(1)}),
            ),
            (
                "Edit",
                json!({"file_path": file, "old_string": line(1), "new_string": "x"}),
            ),
            (
                "MultiEdit",
                json!({"file_path": file, "edits": [{"old_string": "x", "new_string": line(1)}]}),
            ),
            (
                "Bash",
                shell(&format!("cat > {file} <<'EOF'\n{}\nEOF", line(1))),
            ),
        ]
    };
    // Times that are the same don't tell which came first.
    for (n, then) in (0..5).flat_map(|n| [(n, LATER), (n, AFTER)]) {
        let (mut s, places, file) = of_the_checked_file();
        let shown = json!({"shown": line(1), "file": {"content": line(1)}});
        s.calls(AFTER, "Read", read(&file), shown);
        let (tool, input) = writes(&file)[n].clone();
        s.calls(then, tool, input, json!("ok"));
        s.places();
        assert_eq!(s.look_in(&places, &line(1)).found.len(), 1, "{tool} {n}");
    }
}

#[test]
fn the_text_an_edit_takes_away_is_not_the_sessions() {
    let (mut s, places, file) = of_the_checked_file();
    let edit = json!({"file_path": file, "old_string": line(1), "new_string": "x"});
    s.calls(AFTER, "Edit", edit, json!("ok"));
    // Nor is one it tried to write.
    let write = json!({"file_path": file, "content": line(1)});
    s.calls(AFTER, "Write", write, json!("no such folder"));
    let last = s.entries.last_mut().unwrap();
    last["message"]["content"][0]["is_error"] = json!(true);
    let shown = json!({"shown": line(1)});
    s.calls(LATER, "Read", json!({"file_path": file}), shown);
    s.places();
    assert_eq!(s.look_in(&places, &line(1)).found.len(), 1);
}

#[test]
fn what_a_failed_command_wrote_first_is_the_sessions() {
    let (mut s, places, file) = of_the_checked_file();
    let write = format!("cat > {file} <<'EOF'\n{}\nEOF", line(1));
    s.calls(AFTER, "Bash", shell(&write), json!("exit code 1"));
    let last = s.entries.last_mut().unwrap();
    last["message"]["content"][0]["is_error"] = json!(true);
    let shown = json!({"shown": line(1)});
    s.calls(LATER, "Read", json!({"file_path": file}), shown);
    s.places();
    assert!(s.look_in(&places, &line(1)).found.is_empty());
}

#[test]
fn a_very_long_row_of_signs_takes_no_longer_than_words() {
    let s = Scene::new();
    let places = s.places();
    s.w.write("repo/a.csv", &"\"\",".repeat(1 << 21));
    let start = std::time::Instant::now();
    let looked = s.look_for(&places, "Short.", Duration::from_secs(60));
    assert!(looked.passed());
    assert!(start.elapsed() < Duration::from_secs(30));
}

#[test]
fn what_the_checked_file_held_before_an_edit_is_compared() {
    let (mut s, places, file) = of_the_checked_file();
    let write = json!({"file_path": file, "content": line(1)});
    s.calls(AFTER, "Write", write, json!("ok"));
    // A command put the second line there, and nothing showed it.
    let result = json!({
        "filePath": file, "oldString": "x", "newString": "y",
        "originalFile": format!("{}\n{}\n", line(1), line(2)),
    });
    let edit = json!({"file_path": file, "old_string": "x", "new_string": "y"});
    s.calls(LATER, "Edit", edit, result);
    s.places();
    assert!(s.look_in(&places, &line(1)).found.is_empty());
    assert_eq!(s.look_in(&places, &line(2)).found.len(), 1);

    // The harness doesn't always say the whole file, but the lines around.
    let (mut s, places, file) = of_the_checked_file();
    let write = json!({"file_path": file, "content": line(1)});
    s.calls(AFTER, "Write", write, json!("ok"));
    let lines = [
        format!(" {}", line(1)),
        format!(" {}", line(2)),
        format!("-{}", line(3)),
        "+y".to_string(),
    ];
    let result = json!({"filePath": file, "structuredPatch": [{"lines": lines}]});
    let edit = json!({"file_path": file, "old_string": line(3), "new_string": "y"});
    s.calls(LATER, "Edit", edit, result);
    s.places();
    assert!(s.look_in(&places, &line(1)).found.is_empty());
    for other in [2, 3] {
        assert_eq!(s.look_in(&places, &line(other)).found.len(), 1);
    }

    // A part that runs over two of these lines counts as in any other text.
    let (mut s, places, file) = of_the_checked_file();
    let lines = [
        " two pails of dry",
        " sand for the forge",
        "-wall by dusk",
        "+y",
    ];
    let result = json!({"filePath": file, "structuredPatch": [{"lines": lines}]});
    let edit = json!({"file_path": file, "old_string": "wall by dusk", "new_string": "y"});
    s.calls(LATER, "Edit", edit, result);
    s.places();
    let copied = ["Take two pails of dry sand", "for the forge wall by dusk"].join(" ");
    assert_eq!(s.look_in(&places, &copied).found.len(), 1);
}

#[test]
fn a_line_changed_in_parts_is_still_the_sessions() {
    let (mut s, places, file) = of_the_checked_file();
    let first = format!("It says {} and stops.", line(1));
    let write = json!({"file_path": file, "content": format!("# A step\n{first}\n")});
    s.calls(AFTER, "Write", write, json!("ok"));
    let edit = json!({"file_path": file, "old_string": "and stops", "new_string": "and goes on"});
    s.calls(LATER, "Edit", edit, json!("ok"));
    let edit = json!({"file_path": file, "old_string": "It says", "new_string": "It prints"});
    s.calls(LATER, "Edit", edit, json!("ok"));
    // One that failed changed nothing.
    let edit = json!({"file_path": file, "old_string": "It prints", "new_string": "Then"});
    s.calls(LATER, "Edit", edit, json!("two matches"));
    let last = s.entries.last_mut().unwrap();
    last["message"]["content"][0]["is_error"] = json!(true);
    let edit = json!({"file_path": file, "old_string": "goes on", "new_string": "waits"});
    s.calls(LATER, "Edit", edit, json!("ok"));
    let now = format!("It prints {} and waits.", line(1));
    let shown = json!({"shown": format!("1\u{2192}# A step\n2\u{2192}{now}\n")});
    s.calls(LAST, "Read", json!({"file_path": file}), shown);
    s.places();
    assert!(s.look_in(&places, &now).found.is_empty());
}

#[test]
fn a_result_that_only_names_a_kept_file_does_not_hide_it() {
    // Whichever of the two calls stands first.
    for ours_first in [false, true] {
        let mut s = Scene::new();
        s.since = false;
        s.w.write("plugin/scripts/fault-report.sh", "");
        s.w.write(&beside("tool-results/b1.txt"), &line(1));
        let ours = at(s.w.at("plugin/scripts/fault-report.sh"));
        let kept = at(s.w.at(&beside("tool-results/b1.txt")));
        let mut commands = ["make".to_string(), format!("{ours} show 1234")];
        if ours_first {
            commands.reverse();
        }
        for (when, command) in [BEFORE, AFTER].into_iter().zip(&commands) {
            let said = json!(format!("Full output saved to: {kept}"));
            s.calls(when, "Bash", shell(command), said);
        }
        s.refuses(&line(1));
    }
}

#[test]
fn every_repository_the_session_worked_in_is_compared() {
    let s = Scene::new();
    s.w.write("second/.git/HEAD", "");
    s.w.write("second/a.txt", &line(1));
    let mut places = s.places();
    assert!(s.look_in(&places, &line(1)).found.is_empty());
    places.folders.push(s.w.at("second"));
    assert_eq!(s.look_in(&places, &line(1)).found.len(), 1);

    // One that takes longer than there is time for: a line without an end.
    let endless = fs::File::create(s.w.at("second/b.txt")).unwrap();
    endless
        .write_all_at("x ".repeat(5000).as_bytes(), 0)
        .unwrap();
    endless.set_len(1 << 36).unwrap();
    let looked = s.look_for(&places, "Short.", Duration::from_secs(2));
    assert!(!looked.passed());
    assert_eq!(looked.missing, ["the repository's files"]);
}
