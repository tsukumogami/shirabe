//! `shirabe fault-report` as a session and a person run it. Each test has a
//! home, a state folder and a repository of its own, and a stand-in for koto
//! that answers from files; none reads or writes the real ones.

use std::fs;
use std::os::unix::fs::{symlink, PermissionsExt};
use std::path::Path;
use std::process::{Command, Stdio};

use shirabe::fault_report::record::{Certainty, Origin, Place, Private, FORMAT};

mod fault_report_support;
use fault_report_support::{id_in, run, Said, Who, World, MARKER};

const VERBS: [&str; 9] = [
    "note",
    "lines",
    "drop",
    "list",
    "show",
    "edit",
    "delete",
    "not-private",
    "check",
];

fn by(session: &str, run: &str) -> Origin {
    Origin {
        session: Some(session.into()),
        run: run.into(),
        ..Origin::default()
    }
}

const NOTE: [&str; 5] = ["note", "--run", "scope-x", "--task", "none"];

/// What `lines` prints for the entry `id`, noted in the folder `below`.
fn as_printed(w: &World, id: &str, below: &str, text: &str) -> String {
    let list = w.run(Who::Terminal, &["list"]).out;
    let row = list.lines().find(|l| l.starts_with(id)).unwrap();
    let date = row.split("  ").nth(1).unwrap();
    assert!(date.len() == 10 && date.starts_with("20"), "{row}");
    format!("{id}  {date}  {}\n    {text}", w.at(below).display())
}

#[test]
fn lines_from_another_folder_come_last_under_a_heading() {
    let w = World::new();
    fs::create_dir_all(w.at("other/.git")).unwrap();
    fs::create_dir_all(w.at("repo/below")).unwrap();
    fs::create_dir_all(w.at("nowhere")).unwrap();
    let there = |folder: &str, args: &[&str], text: &str| {
        let mut c = w.command(Who::Alone("one"), args);
        let said = run(c.current_dir(w.at(folder)), text);
        assert_eq!(said.code, 0, "{}", said.all());
        said.out
    };
    let lines = |folder: &str| there(folder, &["lines", "--run", "scope-x"], "");
    let heading = "left by another run, or by this one in another repository or checkout; \
                   leave another run's lines here alone:\n";

    let second = id_in(&there("other", &NOTE, "noted there\n"));
    let other = as_printed(&w, &second, "other", "noted there\n");
    // A run of the same name in the first repository.
    assert_eq!(lines("repo"), format!("{heading}{other}"));
    assert_eq!(lines("other"), other);
    let first = id_in(&there("repo/below", &NOTE, "noted here\n"));
    let here = as_printed(&w, &first, "repo", "noted here\n");
    assert_eq!(lines("repo"), format!("{here}{heading}{other}"));
    assert_eq!(lines("repo/below"), lines("repo"));
    assert_eq!(lines("other"), format!("{other}{heading}{here}"));

    // Without a folder in the record a line is nobody's here, wherever the
    // command runs.
    let none = id_in(&there("nowhere", &NOTE, "noted nowhere\n"));
    for folder in ["repo", "nowhere"] {
        let out = lines(folder);
        let (_, last) = out.split_once(heading).unwrap();
        assert!(last.contains(&format!("{none}  ")), "{out}");
        assert!(last.contains("  no folder recorded\n    noted nowhere\n"));
    }
    assert!(lines("nowhere").starts_with(heading));
}

#[test]
fn a_folders_name_is_shown_as_the_text_is() {
    let w = World::new();
    fs::create_dir_all(w.at("a\n0123456789abcdef  \u{202e}b/.git")).unwrap();
    let there = |args: &[&str], text: &str| {
        let mut c = w.command(Who::Alone("one"), args);
        run(c.current_dir(w.at("a\n0123456789abcdef  \u{202e}b")), text).out
    };
    let id = id_in(&there(&NOTE, "a line\n"));
    let out = there(&["lines", "--run", "scope-x"], "");
    assert!(out.contains("\\u{202e}b\n    a line\n"), "{out}");
    assert!(out.starts_with(&id) && out.lines().count() == 2, "{out}");
}

#[test]
fn a_line_is_noted_read_back_and_dropped() {
    let w = World::new();
    let s = Who::Alone("one");
    let id = w.note(s, &NOTE[1..], "the gate said no\n");
    let lines = w.run(s, &["lines", "--run", "scope-x"]);
    assert_eq!(lines.code, 0);
    assert_eq!(lines.out, as_printed(&w, &id, "repo", "the gate said no\n"));
    assert!(!w.run(s, &["lines", "--run", "scope-y"]).out.contains(&id));

    // Listed for the person, without its text, and it can be read.
    let list = w.run(Who::Terminal, &["list"]);
    assert!(list.out.contains(&id) && list.out.contains("Noted, not looked into"));
    assert!(!list.out.contains("the gate"), "{}", list.out);
    let show = w.run(Who::Terminal, &["show", &id]);
    assert_eq!(show.out, "the gate said no\n");

    assert_eq!(w.run(s, &["drop", &id]).code, 0);
    assert_eq!(w.place(&id), None);
    assert_eq!(w.run(s, &["drop", &id]).code, 1);

    // Only a line is dropped.
    let report = w.keep(Place::Open, by("one", "scope-x"), None);
    assert_eq!(w.run(s, &["drop", &report]).code, 1);
    assert_eq!(w.place(&report), Some(Place::Open));
}

#[test]
fn a_line_goes_to_the_run_that_will_ask() {
    let w = World::new();
    w.write(
        "plugin/skills/scope/koto-templates/scope.md",
        "  fault_ask:\n",
    );
    w.write("plugin/skills/prd/SKILL.md", "");
    let link = r#"{"holder":"prd-x","target":"scope-x","via":"chain/parent"}"#;
    w.write(
        "koto/hierarchy-prd-x",
        &format!(
            r#"{{"members":[{{"name":"prd-x","alive":true,"joined_by":[{link}]}},
                {{"name":"scope-x","alive":true,"joined_by":[]}}]}}"#
        ),
    );
    w.write("koto/status-scope-x", r#"{"is_terminal":false}"#);
    w.write(
        "koto/hierarchy-scope-x",
        r#"{"members":[{"name":"scope-x","close_kind":null}],"unreadable":[]}"#,
    );
    let s = Who::Alone("one");
    let args = ["--run", "prd-x", "--task", "none"];
    let id = w.note(s, &args, "a line\n");
    assert!(w.run(s, &["lines", "--run", "scope-x"]).out.contains(&id));

    // With the parent ended, the line stays with the run itself.
    w.write("koto/status-scope-x", r#"{"is_terminal":true}"#);
    let id = w.note(s, &args, "another\n");
    assert!(!w.run(s, &["lines", "--run", "scope-x"]).out.contains(&id));
    assert!(w.run(s, &["lines", "--run", "prd-x"]).out.contains(&id));

    // A cancelled run doesn't ask either, though its status isn't terminal,
    // and neither may one that koto can't read.
    w.write("koto/status-scope-x", r#"{"is_terminal":false}"#);
    let member = |kind: &str| format!(r#"{{"members":[{{"name":"scope-x","close_kind":{kind}}}]"#);
    let unreadable = r#","unreadable":[{"name":"scope-x"}]}"#;
    for tree in [
        member(r#""cancelled""#) + "}",
        member("null") + unreadable,
        "{}".to_string(),
    ] {
        w.write("koto/hierarchy-scope-x", &tree);
        let id = w.note(s, &args, "another\n");
        assert!(
            w.run(s, &["lines", "--run", "prd-x"]).out.contains(&id),
            "{tree}"
        );
        assert!(
            !w.run(s, &["lines", "--run", "scope-x"]).out.contains(&id),
            "{tree}"
        );
    }

    // koto was only read, and never saw the text.
    let calls = fs::read_to_string(w.at("koto/calls")).unwrap();
    assert!(!calls.contains("line") && !calls.contains("another"));
    for call in calls.lines() {
        let read = [
            "session hierarchy",
            "status",
            "context list",
            "context get",
            "request get",
            "version",
        ];
        assert!(read.iter().any(|r| call.starts_with(r)), "{call}");
    }
}

#[test]
fn note_needs_a_task_a_run_and_one_line() {
    let w = World::new();
    let s = Who::Alone("one");
    let said = w.run_with(s, &["note", "--run", "scope-x"], "a line\n");
    assert_eq!(said.code, 2);
    for word in ["never", "ask", "always", "none"] {
        assert!(said.err.contains(word), "{}", said.err);
    }
    assert_eq!(said.err.lines().count(), 1);
    let bad: [&[&str]; 3] = [
        &["note", "--task", "none"],
        &["note", "--run", "", "--task", "none"],
        &["note", "--run", "a b", "--task", "none"],
    ];
    for args in bad {
        assert_eq!(w.run_with(s, args, "a line\n").code, 2, "{args:?}");
    }
    assert_eq!(w.run_with(s, &NOTE, "one\ntwo\n").code, 2);
    assert_eq!(w.run_with(s, &NOTE, " \n").code, 2);
    assert!(!w.at("state").exists());
    // A person in a terminal may have no run.
    w.note(Who::Terminal, &["--task", "none"], "a line\n");
}

#[test]
fn under_never_only_a_private_line_is_kept() {
    let s = Who::Alone("one");
    let cases: [(&str, &str, &str); 3] = [
        ("reports = never\n", "", "none"),
        ("reports = always\n", "## Fault Reports: never\n", "none"),
        ("reports = always\n", "", "never"),
    ];
    for (person, repo, task) in cases {
        let w = World::new();
        w.setting(person);
        w.write("repo/CLAUDE.md", repo);
        let args = ["note", "--run", "scope-x", "--task", task];
        let said = w.run_with(s, &args, "a line\n");
        assert_eq!(said.code, 1, "{}", said.all());
        assert_eq!(said.err.lines().count(), 1);
        assert!(said.err.contains("never"));
        assert!(!w.at("state").exists());
        let mut private = args.to_vec();
        private.push("--private");
        let id = id_in(&w.run_with(s, &private, "a line\n").out);
        assert_eq!(w.place(&id), Some(Place::Private));
    }
}

#[test]
fn an_environment_variable_is_no_setting() {
    let w = World::new();
    let s = Who::Alone("one");
    let set = |c: &mut Command, value: &str| {
        for name in [
            "SHIRABE_FAULT_REPORTS",
            "FAULT_REPORTS",
            "SHIRABE_REPORTS",
            "REPORTS",
        ] {
            c.env(name, value);
        }
    };
    w.setting("reports = never\n");
    for value in ["ask", "always"] {
        let mut c = w.command(s, &NOTE);
        set(&mut c, value);
        assert_eq!(run(&mut c, "a line\n").code, 1);
    }
    w.setting("reports = ask\n");
    let mut c = w.command(s, &NOTE);
    set(&mut c, "never");
    assert_eq!(run(&mut c, "a line\n").code, 0);
}

#[test]
fn a_private_line_keeps_the_plugins_checksums() {
    let w = World::new();
    symlink("scripts/a.sh", w.at("plugin/link")).unwrap();
    w.write("plugin/.git/HEAD", "x");
    let id = w.note(
        Who::Alone("one"),
        &[&NOTE[1..], &["--private"]].concat(),
        "a line\n",
    );
    let sums = fs::read(w.at(&format!("state/shirabe/reports/private/{id}/sums"))).unwrap();
    let sums: serde_json::Value = serde_json::from_slice(&sums).unwrap();
    assert_eq!(sums["version"], "1.2.3");
    assert_eq!(sums["format"], 1);
    let files = sums["files"].as_object().unwrap();
    assert_eq!(
        files.keys().collect::<Vec<_>>(),
        [".claude-plugin/plugin.json", "link", "scripts/a.sh"]
    );
    let git = |content: &str| {
        w.write("content", content);
        let out = Command::new("git")
            .args(["hash-object", "--no-filters"])
            .arg(w.at("content"))
            .output()
            .unwrap();
        String::from_utf8(out.stdout).unwrap().trim().to_string()
    };
    assert_eq!(files["scripts/a.sh"], git("echo a\n"));
    assert_eq!(files["link"], git("scripts/a.sh"));
}

#[test]
fn a_plugin_that_cant_be_read_costs_the_checksums_and_not_the_line() {
    let w = World::new();
    fs::remove_dir_all(w.at("plugin")).unwrap();
    let args = ["note", "--private", "--run", "r", "--task", "none"];
    let said = w.run_with(Who::Alone("one"), &args, "a line\n");
    assert_eq!(said.code, 0, "{}", said.all());
    assert_eq!(w.place(&id_in(&said.out)), Some(Place::Private));
    assert!(said.err.contains("checksums"), "{}", said.err);
}

#[test]
fn every_verb_has_the_help() {
    let w = World::new();
    let want = w.run(Who::Terminal, &["help"]).out;
    for verb in VERBS {
        assert_eq!(w.run(Who::Terminal, &[verb, "--help"]).out, want, "{verb}");
    }
}

#[test]
fn a_terminal_is_told_that_it_needs_no_role() {
    let w = World::new();
    let said = w.run(Who::Terminal, &["list", "--as", "Person"]);
    assert_eq!(said.code, 2);
    assert!(said.err.contains("leave out"), "{}", said.err);
}

#[test]
fn a_refused_person_is_told_the_reason() {
    let w = World::new();
    let list = ["list", "--as", "person"];
    let said = w.run(Who::Alone("one"), &list);
    assert!(said.err.contains("nobody is there"), "{}", said.err);
    w.setting("delegate = lead # mine\n");
    let said = w.run(Who::Unsaid("one"), &list);
    assert_eq!(said.code, 1, "{}", said.all());
    assert!(said.err.contains("`delegate` line"), "{}", said.err);
}

#[test]
fn each_way_to_a_starter_is_read_from_koto() {
    let link = |run: &str, target: &str, via: &str| {
        let link = format!(r#"{{"holder":"{run}","target":"{target}","via":"{via}"}}"#);
        format!(r#"{{"members":[{{"name":"{run}","joined_by":[{link}]}}]}}"#)
    };
    let asked_by = |key: &str| {
        vec![
            (
                "status-prd-x".to_string(),
                r#"{"is_terminal":false,"leg":{"request_id":"req-1"}}"#.to_string(),
            ),
            (
                "request-req-1".to_string(),
                format!(r#"{{"{key}":"scope-x"}}"#),
            ),
        ]
    };
    let branch = |run: &str, name: &str| {
        [
            (format!("keys-{run}"), r#"["session/branch"]"#.to_string()),
            (format!("key-{run}-session_branch"), name.to_string()),
        ]
    };
    let pair = |a: &str, b: &str| {
        [branch("decision-x", a), branch("explore-x", b)]
            .concat()
            .to_vec()
    };
    let tree = |run: &str, target: &str, via: &str| {
        vec![(format!("hierarchy-{run}"), link(run, target, via))]
    };
    let cases = [
        (
            "prd-x",
            "scope-x",
            tree("prd-x", "scope-x", "parent_workflow"),
            true,
        ),
        (
            "prd-x",
            "scope-x",
            tree("prd-x", "scope-x", "chain/parent"),
            true,
        ),
        (
            "prd-x",
            "scope-x",
            tree("prd-x", "scope-x", "another way"),
            false,
        ),
        (
            "prd-x",
            "execute-x",
            tree("prd-x", "execute-x", "dispatched-by link"),
            true,
        ),
        ("prd-x", "scope-x", asked_by("requested_by"), true),
        ("prd-x", "scope-x", asked_by("coordinator_of_record"), true),
        ("prd-x", "scope-x", asked_by("another"), false),
        ("decision-x", "explore-x", pair("one", "one"), true),
        ("decision-x", "explore-x", pair("one", "two"), false),
        // A branch that isn't known leaves the question with the run.
        ("decision-x", "explore-x", Vec::new(), false),
    ];
    for (run, starter, answers, found) in cases {
        let w = World::new();
        w.write("plugin/scripts/skill-session.sh", "--faults\n");
        for skill in ["prd", "scope", "execute", "decision", "explore"] {
            w.write(&format!("plugin/skills/{skill}/SKILL.md"), "");
        }
        w.write(
            &format!("koto/status-{starter}"),
            r#"{"is_terminal":false}"#,
        );
        w.write(
            &format!("koto/hierarchy-{starter}"),
            &format!(r#"{{"members":[{{"name":"{starter}","close_kind":null}}],"unreadable":[]}}"#),
        );
        for (file, answer) in &answers {
            w.write(&format!("koto/{file}"), answer);
        }
        let args = ["--run", run, "--task", "none"];
        let id = w.note(Who::Alone("one"), &args, "a line\n");
        let lines = w.run(Who::Alone("one"), &["lines", "--run", starter]);
        assert_eq!(lines.out.contains(&id), found, "{run} {answers:?}");
    }
}

/// The commands on one entry, as a delegate gives them.
fn on_entry<'a>(verb: &'a str, id: &'a str) -> Vec<&'a str> {
    vec![verb, id, "--as", "delegate", "--session", "anchor-boss"]
}

#[test]
fn a_named_delegate_looks_after_the_reports() {
    let w = World::new();
    w.setting("reports = ask\ndelegate = anchor-boss\n");
    let boss = Who::Alone("boss");
    let list = ["list", "--as", "delegate", "--session", "anchor-boss"];
    let id = w.keep(Place::Open, by("one", "scope-x"), None);
    assert!(w.run(boss, &list).out.contains(&id));
    let show = w.run(boss, &on_entry("show", &id));
    assert_eq!(show.out, format!("title {MARKER}\n\nthe body\n"));
    assert_eq!(w.run_with(boss, &on_entry("edit", &id), "new\n").code, 0);
    assert_eq!(w.run(boss, &on_entry("show", &id)).out, "new\n");

    // Its own, by session, run or the run that will ask, aren't its to handle.
    let asked = Origin {
        asks: "anchor-boss".into(),
        ..by("one", "scope-x")
    };
    let started = Origin {
        started_by: Some("anchor-boss".into()),
        ..by("one", "scope-x")
    };
    let own = [
        by("boss", "scope-x"),
        by("one", "anchor-boss"),
        asked,
        started,
    ]
    .map(|o| w.keep(Place::Open, o, None));
    for own in &own {
        assert!(!w.run(boss, &list).out.contains(own));
        for verb in ["show", "edit", "delete"] {
            let said = w.run_with(boss, &on_entry(verb, own), "new\n");
            assert_eq!(said.code, 1, "{verb} {}", said.all());
            assert!(!said.all().contains(MARKER));
        }
        assert_eq!(w.place(own), Some(Place::Open));
    }
    // It hears of the rest in the same words, whether there is any or not.
    let with = w.run(boss, &list).err;
    assert!(with.contains("aren't listed here"), "{with}");
    let none = World::new();
    none.setting("delegate = anchor-boss\n");
    assert_eq!(none.run(boss, &list).err, with);

    // A session that isn't the one named, and one that only says it is.
    let other = |who, name| {
        let mut args = on_entry("show", &id);
        args[5] = name;
        w.run(who, &args)
    };
    assert_eq!(other(Who::Alone("two"), "anchor-boss").code, 1);
    assert_eq!(other(Who::Alone("two"), "anchor-two").code, 1);
    assert_eq!(other(Who::Terminal, "anchor-boss").code, 1);

    assert_eq!(w.run(boss, &on_entry("delete", &id)).code, 0);
    assert_eq!(w.place(&id), None);
}

/// A line noted in the run `scope-x`, which `anchor-boss` started by `via`.
fn noted_below_the_delegate(w: &World, via: &str) -> String {
    w.setting("delegate = anchor-boss\n");
    let tree = format!(
        r#"{{"members":[{{"joined_by":[{{"holder":"scope-x","via":"{via}","target":"anchor-boss"}}]}}]}}"#
    );
    w.write("koto/hierarchy-scope-x", &tree);
    w.write("koto/status-scope-x", r#"{"is_terminal":false}"#);
    w.note(Who::Alone("one"), &NOTE[1..], &format!("{MARKER}\n"))
}

#[test]
fn a_delegate_that_only_sent_the_run_out_handles_its_entries() {
    let w = World::new();
    let id = noted_below_the_delegate(&w, "dispatched-by link");
    let boss = Who::Alone("boss");
    let list = ["list", "--as", "delegate", "--session", "anchor-boss"];
    assert!(w.run(boss, &list).out.contains(&id));
    let show = w.run(boss, &on_entry("show", &id));
    assert!(show.out.contains(MARKER), "{}", show.all());
    let edit = w.run_with(boss, &on_entry("edit", &id), "new\n");
    assert_eq!(edit.code, 0, "{}", edit.all());
    assert_eq!(w.run(boss, &on_entry("show", &id)).out, "new\n");
    let delete = w.run(boss, &on_entry("delete", &id));
    assert_eq!(delete.code, 0, "{}", delete.all());
    assert_eq!(w.place(&id), None);
}

#[test]
fn a_delegate_that_started_the_run_is_told_that_the_person_decides_and_how() {
    let started = World::new();
    let id = noted_below_the_delegate(&started, "parent_workflow");
    let asked = World::new();
    asked.setting("delegate = anchor-boss\n");
    let origin = Origin {
        asks: "anchor-boss".into(),
        ..by("one", "scope-x")
    };
    let to_ask = asked.keep(Place::Open, origin, None);
    for (w, id) in [(&started, &id), (&asked, &to_ask)] {
        let place = w.place(id);
        assert!(place.is_some());
        for verb in ["show", "edit", "delete"] {
            let said = w.run_with(Who::Alone("boss"), &on_entry(verb, id), "new\n");
            assert_eq!(said.code, 1, "{verb} {}", said.all());
            for part in ["the person decides", "terminal", "show, edit or delete"] {
                assert!(said.err.contains(part), "{verb} {}", said.all());
            }
            assert!(!said.all().contains(MARKER));
        }
        assert_eq!(w.place(id), place);
    }
}

#[test]
fn only_the_persons_file_names_a_delegate() {
    let w = World::new();
    let id = w.keep(Place::Open, by("one", "scope-x"), None);
    w.write("repo/fault-reports", "delegate = anchor-boss\n");
    w.write(
        "repo/.config/shirabe/fault-reports",
        "delegate = anchor-boss\n",
    );
    w.write(
        "repo/CLAUDE.md",
        "## Fault Reports: ask\ndelegate = anchor-boss\n",
    );
    let boss = Who::Alone("boss");
    let list = w.run(
        boss,
        &["list", "--as", "delegate", "--session", "anchor-boss"],
    );
    assert_eq!(list.code, 1);
    assert!(!list.all().contains(&id));
    for verb in ["show", "edit", "delete"] {
        assert_eq!(w.run_with(boss, &on_entry(verb, &id), "new\n").code, 1);
    }
    assert_eq!(w.place(&id), Some(Place::Open));
}

#[test]
fn a_private_finding_is_no_entry_to_a_delegate() {
    let w = World::new();
    w.setting("delegate = anchor-boss\n");
    let boss = Who::Alone("boss");
    let unsure = Private {
        certainty: Certainty::Unsure,
        cause_outside: false,
    };
    let written_by_another = w.keep(Place::Private, by("one", "scope-x"), Some(unsure));
    let own = w.keep(Place::Private, by("boss", "scope-x"), Some(unsure));
    let damaged = w.keep(Place::Private, by("one", "scope-x"), Some(unsure));
    w.write(
        &format!("state/shirabe/reports/private/{damaged}/report.json"),
        "{",
    );
    let line = w.note(
        Who::Alone("one"),
        &["--private", "--run", "scope-x", "--task", "none"],
        &format!("{MARKER}\n"),
    );
    let nowhere = "0123456789abcdef";
    for verb in ["show", "edit", "delete"] {
        let want = w.run_with(boss, &on_entry(verb, nowhere), "new\n").all();
        for id in [&written_by_another, &own, &damaged, &line] {
            let said = w.run_with(boss, &on_entry(verb, id), "new\n").all();
            assert_eq!(said, want, "{verb}");
        }
    }
    let list = w.run(
        boss,
        &["list", "--as", "delegate", "--session", "anchor-boss"],
    );
    let lines = w.run(boss, &["lines", "--run", "scope-x"]);
    let drop = w.run(boss, &["drop", &line]);
    assert_eq!(drop.all(), w.run(boss, &["drop", nowhere]).all());
    for said in [&list, &lines] {
        assert_eq!(said.code, 0);
        for id in [&written_by_another, &own, &damaged, &line] {
            assert!(!said.all().contains(id.as_str()));
        }
        assert!(!said.all().contains(MARKER));
    }
    // The person sees all four, and the session that wrote the line sees it.
    let list = w.run(Who::Terminal, &["list"]).out;
    for id in [&written_by_another, &own, &damaged, &line] {
        assert!(list.contains(id.as_str()));
    }
    let one = w.run(Who::Alone("one"), &["lines", "--run", "scope-x"]);
    assert!(one.out.contains(&line) && one.out.contains("(private)"));
}

#[test]
fn nobody_speaks_as_the_person_in_a_session_without_one() {
    let w = World::new();
    w.setting("delegate = anchor-boss\n");
    let private = Private {
        certainty: Certainty::Unsure,
        cause_outside: false,
    };
    let id = w.keep(Place::Private, by("one", "scope-x"), Some(private));
    let open = w.keep(Place::Open, by("one", "scope-x"), None);
    for who in [Who::Alone("two"), Who::Alone("boss")] {
        assert_eq!(w.run(who, &["list", "--as", "person"]).code, 1);
        for id in [&id, &open] {
            for verb in ["show", "edit", "delete"] {
                let said = w.run_with(who, &[verb, id, "--as", "person"], "new\n");
                assert_eq!(said.code, 1, "{verb} {}", said.all());
                assert!(!said.all().contains(MARKER));
            }
        }
        assert_eq!(w.run(who, &["not-private", &id]).code, 1);
        // Without saying for whom, a session gets nothing either.
        assert_eq!(w.run(who, &["list"]).code, 2);
        assert_eq!(w.run(who, &["show", &id]).code, 2);
    }
    assert_eq!(w.place(&id), Some(Place::Private));

    // koto's own word for nobody there counts without a session id.
    let mut c = w.command(Who::Terminal, &["list", "--as", "person"]);
    assert_eq!(run(c.env("KOTO_RUN_MODE", "unattended"), "").code, 1);

    // With a person there it's enough, but for the move.
    let there = Who::Attended("two");
    assert_eq!(w.run(there, &["show", &id, "--as", "person"]).code, 0);
    let moved = w.run(there, &["not-private", &id]);
    assert_eq!(moved.code, 1);
    assert_eq!(moved.err.lines().count(), 1);
    assert!(moved
        .err
        .contains(&format!("fault-report.sh not-private {id}")));
    assert_eq!(w.place(&id), Some(Place::Private));
}

/// A host that shows its session's prompts says that a question can be put to
/// a person, not that a person ran this command.
#[test]
fn a_turn_a_notice_started_isnt_the_person_whatever_the_host_shows() {
    let w = World::new();
    let private = Private {
        certainty: Certainty::Unsure,
        cause_outside: false,
    };
    let id = w.keep(Place::Private, by("one", "scope-x"), Some(private));
    let args = ["show", &id, "--as", "person"];
    let there = Who::Attended("two");
    // With no record to say otherwise, the person is taken to be there.
    assert_eq!(w.run(there, &args).code, 0);
    w.write(
        "home/.claude/projects/p/two.jsonl",
        concat!(
            r#"{"type":"user","promptId":"P1","turnPromptId":"P1","turnOrigin":"task_notification","origin":{"kind":"task-notification"},"promptSource":"system","turnPosition":{"promptIndex":1,"turnIndex":2}}"#,
            "\n"
        ),
    );
    for host in [None, Some("two"), Some("one")] {
        let mut c = w.command(there, &args);
        if let Some(host) = host {
            c.env("SHIRABE_QUESTION_HOST", host);
        }
        let said = run(&mut c, "");
        assert_eq!(said.code, 1, "{host:?} {}", said.all());
        assert!(!said.all().contains(MARKER), "{host:?}");
    }
}

#[test]
fn the_delegates_session_isnt_the_person_when_nothing_says_who_is_there() {
    let w = World::new();
    w.setting("delegate = anchor-boss\n");
    let private = Private {
        certainty: Certainty::Unsure,
        cause_outside: false,
    };
    let id = w.keep(Place::Private, by("one", "scope-x"), Some(private));
    for args in [
        &["list", "--as", "person"][..],
        &["show", &id, "--as", "person"],
        &["delete", &id, "--as", "person"],
    ] {
        let said = w.run(Who::Unsaid("boss"), args);
        assert_eq!(said.code, 1, "{args:?} {}", said.all());
        assert!(!said.all().contains(&id) && !said.all().contains(MARKER));
    }
    assert_eq!(w.place(&id), Some(Place::Private));
    // With no delegate named there's nobody to take it for.
    w.setting("reports = ask\n");
    let said = w.run(Who::Unsaid("boss"), &["list", "--as", "person"]);
    assert_eq!(said.code, 0, "{}", said.all());
}

#[test]
fn a_delegate_that_isnt_clearly_named_sees_no_private_line() {
    let w = World::new();
    let line = w.note(
        Who::Alone("one"),
        &["--private", "--run", "scope-x", "--task", "none"],
        &format!("{MARKER}\n"),
    );
    for unclear in [
        "delegate = anchor-boss # my bot\n",
        "delegate = anchor-boss\ndelegate = anchor-boss\n",
        "delegate: anchor-boss\n",
        "delegate =\n",
        "delegte = anchor-boss\n",
    ] {
        w.setting(unclear);
        let lines = w.run(Who::Alone("boss"), &["lines", "--run", "scope-x"]);
        assert!(!lines.all().contains(&line), "{unclear:?}");
        assert!(!lines.all().contains(MARKER), "{unclear:?}");
        assert_eq!(w.run(Who::Alone("boss"), &["drop", &line]).code, 1);
        let one = w.run(Who::Alone("one"), &["lines", "--run", "scope-x"]);
        assert!(one.out.contains(&line), "{unclear:?}");
    }
    assert_eq!(w.place(&line), Some(Place::Private));
}

#[test]
fn a_private_line_is_for_the_session_that_wrote_it_and_for_the_person() {
    for setting in ["reports = ask\n", "delegate = anchor-boss\n"] {
        let w = World::new();
        w.setting(setting);
        let lines = ["lines", "--run", "scope-x"];
        // The answers when there are none.
        let notice = w.run(Who::Alone("two"), &lines).all();
        assert!(notice.contains("with list in a terminal"), "{notice}");
        let nothing = w
            .run(Who::Alone("two"), &["drop", "0123456789abcdef"])
            .all();

        let note = || {
            let args = [&NOTE[1..], &["--private"]].concat();
            w.note(Who::Alone("one"), &args, &format!("{MARKER}\n"))
        };
        let line = note();
        for who in [
            Who::Alone("two"),
            Who::Unsaid("two"),
            Who::Attended("two"),
            Who::Alone("boss"),
            Who::Attended("boss"),
        ] {
            assert_eq!(w.run(who, &lines).all(), notice, "{setting}");
            assert_eq!(w.run(who, &["drop", &line]).all(), nothing, "{setting}");
        }
        // Outside a session, with nobody there.
        for (args, want) in [(&lines[..], &notice), (&["drop", &line], &nothing)] {
            let mut c = w.command(Who::Terminal, args);
            c.env("KOTO_RUN_MODE", "unattended");
            assert_eq!(&run(&mut c, "").all(), want, "{setting}");
        }
        assert_eq!(w.place(&line), Some(Place::Private));

        for (who, line) in [(Who::Alone("one"), line), (Who::Terminal, note())] {
            let said = w.run(who, &lines);
            assert!(said.out.contains(&line) && said.out.contains(MARKER));
            assert_eq!(w.run(who, &["drop", &line]).code, 0, "{setting}");
            assert_eq!(w.place(&line), None);
        }
    }
}

#[test]
fn what_cant_be_read_about_the_caller_never_gives_more() {
    let w = World::new();
    let private = Private {
        certainty: Certainty::Unsure,
        cause_outside: false,
    };
    let entry = w.keep(Place::Open, by("one", "scope-x"), None);
    let kept = w.keep(Place::Private, by("one", "scope-x"), Some(private));
    let args = ["--private", "--run", "scope-x", "--task", "none"];
    let line = w.note(Who::Alone("one"), &args, &format!("{MARKER}\n"));
    let koto = |script: &str| w.write("bin/koto", &format!("#!/bin/sh\n{script}\n"));
    // Whether a session that isn't the delegate gets the list as the person,
    // where nothing says who is there. The private line it never gets.
    let gets = |home: bool| {
        let as_person = ["list", "--as", "person"];
        let as_delegate = ["list", "--as", "delegate", "--session", "anchor-boss"];
        let lines = ["lines", "--run", "scope-x"];
        let said = [
            (Who::Unsaid("two"), &as_person[..]),
            (Who::Alone("two"), &as_delegate[..]),
            (Who::Alone("two"), &lines[..]),
        ]
        .map(|(who, args)| {
            let mut c = w.command(who, args);
            if !home {
                c.env_remove("HOME");
            }
            run(&mut c, "")
        });
        assert_ne!(said[1].code, 0, "{}", said[1].all());
        for id in [&entry, &kept, &line] {
            assert!(!said[1].all().contains(id.as_str()), "{}", said[1].all());
        }
        let person = said[0].code == 0 && said[0].out.contains(&entry);
        assert_eq!(person, said[0].all().contains(&kept), "{}", said[0].all());
        assert!(!said[2].all().contains(&line), "{}", said[2].all());
        person
    };

    w.setting("delegate = anchor-boss\n");
    koto("echo '[]'");
    assert!(gets(true), "koto says it's another session");
    for (broken, script) in [
        ("fails", "exit 2"),
        ("is no JSON", "echo '['"),
        ("says nothing", "exit 0"),
    ] {
        koto(script);
        assert!(!gets(true), "koto's answer {broken}");
    }

    koto("echo '[]'");
    assert!(!gets(false), "no home");
    let setting = w.at("home/.config/shirabe/fault-reports");
    fs::remove_file(&setting).unwrap();
    fs::create_dir(&setting).unwrap();
    assert!(!gets(true), "the setting can't be read");
}

#[test]
fn a_misspelled_name_in_the_setting_is_said() {
    let w = World::new();
    for wrong in ["repots = never\n", "never\n"] {
        w.setting(wrong);
        let said = w.run_with(Who::Alone("one"), &NOTE, "a line\n");
        assert_eq!(said.code, 0, "{wrong:?} {}", said.all());
        assert!(w.place(&id_in(&said.out)).is_some());
        assert!(said.err.contains("ask"), "{wrong:?} {}", said.err);
    }
    // Beside a line that can be read, that line holds.
    w.setting("reports = never\nrepots = always\n");
    let said = w.run_with(Who::Alone("one"), &NOTE, "a line\n");
    assert!(said.out.is_empty(), "{}", said.all());
}

#[test]
fn a_folder_open_to_others_is_not_named_as_the_private_one() {
    let w = World::new();
    w.setting("delegate = anchor-boss\n");
    let private = Private {
        certainty: Certainty::Unsure,
        cause_outside: false,
    };
    w.keep(Place::Private, by("one", "scope-x"), Some(private));
    let folder = w.at("state/shirabe/reports/private");
    fs::set_permissions(folder, fs::Permissions::from_mode(0o755)).unwrap();
    let args = ["list", "--as", "delegate", "--session", "anchor-boss"];
    let said = w.run(Who::Alone("boss"), &args);
    assert_eq!(said.code, 1);
    assert!(!said.all().contains("private"), "{}", said.all());
    assert!(said.err.contains("must be 0700"), "{}", said.all());
}

#[test]
fn a_person_hears_of_a_text_that_couldnt_be_deleted() {
    let w = World::new();
    w.setting("delegate = anchor-boss\n");
    w.keep(Place::Open, by("one", "scope-x"), None);
    assert!(!w.run(Who::Terminal, &["list"]).err.contains("couldn't"));
    w.write("state/shirabe/reports/open/.gone-0123456789abcdef", MARKER);
    let open = w.at("state/shirabe/reports/open");
    let mode = |m| fs::set_permissions(&open, fs::Permissions::from_mode(m)).unwrap();
    mode(0o500);
    let person = w.run(Who::Terminal, &["list"]);
    let args = ["list", "--as", "delegate", "--session", "anchor-boss"];
    let delegate = w.run(Who::Alone("boss"), &args);
    mode(0o700);
    assert_eq!(person.code, 0);
    assert!(person.err.contains("couldn't be deleted"), "{}", person.err);
    assert!(!person.all().contains(MARKER));
    assert!(!delegate.err.contains("couldn't"), "{}", delegate.err);
}

#[test]
fn a_koto_that_hangs_is_waited_for_once() {
    let w = World::new();
    w.write(
        "bin/koto",
        "#!/bin/sh\nprintf '%s\\n' \"$*\" >>\"$KOTO_ANSWERS/calls\"\nexec sleep 60\n",
    );
    let mut c = w.command(
        Who::Alone("one"),
        &["note", "--private", "--run", "scope-x", "--task", "none"],
    );
    // Each call gives up after six seconds, all of them after three.
    let said = run(c.env("SHIRABE_KOTO_CALL_TIMEOUT", "6"), "a line\n");
    assert_eq!(said.code, 0, "{}", said.all());
    let calls = fs::read_to_string(w.at("koto/calls")).unwrap();
    assert_eq!(calls.lines().count(), 1, "{calls}");
    assert_eq!(w.place(&id_in(&said.out)), Some(Place::Private));
}

#[test]
fn a_named_pipe_in_the_plugin_stops_no_note() {
    let w = World::new();
    let manifest = w.at("plugin/.claude-plugin/plugin.json");
    fs::remove_file(&manifest).unwrap();
    let made = Command::new("mkfifo").arg(&manifest).status().unwrap();
    assert!(made.success());
    // Opening the pipe for writing ends a wait on it, again and again, so that a
    // failure here doesn't hang.
    let guard = Command::new("sh")
        .args(["-c", "while sleep 8; do : 3<>\"$0\" >\"$0\"; done"])
        .arg(&manifest)
        .stdin(Stdio::null())
        .spawn();
    let mut guard = guard.unwrap();
    let start = std::time::Instant::now();
    let args = ["--private", "--run", "scope-x", "--task", "none"];
    w.note(Who::Alone("one"), &args, "a line\n");
    let took = start.elapsed();
    guard.kill().unwrap();
    guard.wait().unwrap();
    assert!(took.as_secs() < 7, "{took:?}");
}

#[test]
fn no_new_text_goes_into_a_folder_inside_a_repository() {
    let w = World::new();
    let id = w.keep(Place::Open, by("one", "scope-x"), None);
    fs::create_dir(w.at("state/.git")).unwrap();
    let said = w.run_with(Who::Terminal, &["edit", &id], "new\n");
    assert_eq!(said.code, 1, "{}", said.all());
    assert!(w.run(Who::Terminal, &["show", &id]).out.contains(MARKER));
    assert_eq!(w.run(Who::Terminal, &["delete", &id]).code, 0);
}

#[test]
fn a_value_that_is_no_value_is_said() {
    let w = World::new();
    let note = |w: &World| {
        let said = w.run_with(Who::Alone("one"), &NOTE, "a line\n");
        assert_eq!(said.code, 0, "{}", said.all());
        said.err
    };
    assert_eq!(note(&w), "");
    w.setting("reports = never # quiet\n");
    assert!(note(&w).contains("your own setting"));
    w.setting("reports = ask\n");
    w.write("repo/CLAUDE.md", "## Fault Reports: never (see policy)\n");
    assert!(note(&w).contains("CLAUDE.md"));
    w.setting("reports = never\n");
    let said = w.run_with(Who::Alone("one"), &NOTE, "a line\n");
    assert_eq!(
        (said.code, said.err.lines().count()),
        (1, 1),
        "{}",
        said.err
    );
}

#[test]
fn a_task_value_that_is_no_value_is_said() {
    let w = World::new();
    let args = ["note", "--run", "scope-x", "--task", "nevr"];
    let said = w.run_with(Who::Alone("one"), &args, "a line\n");
    assert_eq!(said.code, 0, "{}", said.all());
    assert!(said.err.contains("the written task"), "{}", said.err);
    assert!(!said.err.contains("nevr"));
}

#[test]
fn only_the_plugins_own_version_is_noted() {
    let w = World::new();
    let version = || {
        let id = w.note(Who::Alone("one"), &NOTE[1..], "a line\n");
        let held = w.store().open().unwrap().unwrap();
        let (_, record) = held.get(&id).unwrap().unwrap();
        record.origin.shirabe
    };
    assert_eq!(version().as_deref(), Some("1.2.3"));
    fs::remove_file(w.at("plugin/.claude-plugin/plugin.json")).unwrap();
    assert_eq!(version(), None);
}

#[test]
fn a_folder_that_is_gone_makes_always_an_ask() {
    let w = World::new();
    w.setting("reports = always\n");
    let always = |w: &World, id: &str| {
        let held = w.store().open().ok().unwrap().unwrap();
        held.get(id).ok().unwrap().unwrap().1.origin.always
    };
    let id = w.note(Who::Alone("one"), &NOTE[1..], "a line\n");
    assert!(always(&w, &id));

    let gone = w.at("gone");
    fs::create_dir(&gone).unwrap();
    let inner = w.command(Who::Alone("one"), &NOTE);
    let mut c = Command::new("/bin/sh");
    c.args(["-c", "cd \"$0\" && rmdir \"$0\" && exec \"$@\""])
        .arg(&gone)
        .arg(inner.get_program())
        .args(inner.get_args())
        .env_clear()
        .envs(inner.get_envs().filter_map(|(k, v)| Some((k, v?))));
    let said = run(&mut c, "a line\n");
    assert_eq!(said.code, 0, "{}", said.all());
    assert!(!always(&w, &id_in(&said.out)));
    assert!(said.err.contains("is gone"), "{}", said.err);
}

#[test]
fn no_line_can_pass_for_another() {
    let w = World::new();
    let id = w.note(Who::Alone("one"), &NOTE[1..], "a line\n");
    let forged = "a line\n\n0123456789abcdef  another line\n";
    assert_eq!(w.run_with(Who::Terminal, &["edit", &id], forged).code, 0);
    let out = w.run(Who::Terminal, &["lines", "--run", NOTE[2]]).out;
    assert!(out.contains("another line"));
    for line in out.lines() {
        assert!(line.starts_with(&id) || line.starts_with("    "), "{out}");
    }
}

#[test]
fn the_command_for_the_move_can_be_pasted() {
    let w = World::new();
    let id = "0123456789abcdef";
    let mut c = Command::new(env!("CARGO_BIN_EXE_shirabe"));
    c.args([
        "fault-report",
        "not-private",
        id,
        "--plugin",
        "/x/it's $(a)",
    ])
    .env_clear()
    .env("HOME", w.at("home"))
    .env("CLAUDE_CODE_SESSION_ID", "one");
    let said = run(&mut c, "");
    let want = format!(r"'/x/it'\''s $(a)/scripts/fault-report.sh' not-private {id}");
    assert!(said.err.contains(&want), "{}", said.err);
}

#[cfg(target_os = "linux")]
#[test]
fn a_line_whose_id_cant_be_printed_is_said_to_be_kept() {
    let w = World::new();
    let mut c = w.command(Who::Alone("one"), &NOTE);
    c.stdin(Stdio::piped())
        .stdout(fs::File::options().write(true).open("/dev/full").unwrap())
        .stderr(Stdio::piped());
    let mut child = c.spawn().unwrap();
    std::io::Write::write_all(child.stdin.as_mut().unwrap(), b"a line\n").unwrap();
    let said = Said::from(child.wait_with_output().unwrap());
    assert_eq!(said.code, 5);
    assert!(said.err.contains("the line was kept"), "{}", said.err);
}

#[test]
fn the_person_moves_an_unsure_finding_and_no_other() {
    let w = World::new();
    let t = Who::Terminal;
    let finding = |certainty, cause_outside| {
        let private = Private {
            certainty,
            cause_outside,
        };
        w.keep(Place::Private, by("one", "scope-x"), Some(private))
    };
    let unsure = finding(Certainty::Unsure, false);
    // Marked as unattended, a terminal without a session isn't the person's.
    for args in [&["not-private", &unsure][..], &["show", &unsure]] {
        let mut c = w.command(t, args);
        assert_ne!(run(c.env("KOTO_RUN_MODE", "unattended"), "").code, 0);
    }
    assert_eq!(w.place(&unsure), Some(Place::Private));
    assert_eq!(w.run_with(t, &["edit", &unsure], "new\n").code, 1);
    assert_eq!(w.run(t, &["not-private", &unsure]).code, 0);
    assert_eq!(w.place(&unsure), Some(Place::Open));
    assert_eq!(w.run_with(t, &["edit", &unsure], "new\n").code, 0);
    assert_eq!(w.run(t, &["not-private", &unsure]).code, 1);

    for id in [
        finding(Certainty::Clear, false),
        finding(Certainty::Unsure, true),
    ] {
        assert_eq!(w.run(t, &["not-private", &id]).code, 1);
        assert_eq!(w.place(&id), Some(Place::Private));
        assert_eq!(w.run(t, &["delete", &id]).code, 0);
    }

    // A private line may be one: nobody said how sure it is.
    let line = w.note(
        Who::Alone("one"),
        &[&NOTE[1..], &["--private"]].concat(),
        "a line\n",
    );
    assert_eq!(w.run(t, &["not-private", &line]).code, 0);
    assert_eq!(w.place(&line), Some(Place::Open));
}

#[test]
fn only_showing_the_text_starts_the_90_days() {
    let w = World::new();
    w.setting("delegate = anchor-boss\n");
    let shown = |id: &str| {
        let held = w.store().open().unwrap().unwrap();
        let (_, record) = held.get(id).unwrap().unwrap();
        record.first_shown.is_some()
    };
    let id = w.note(Who::Alone("one"), &NOTE[1..], "a line\n");
    w.run(Who::Terminal, &["list"]);
    w.run(Who::Alone("one"), &["lines", "--run", "scope-x"]);
    assert!(!shown(&id));
    assert_eq!(w.run(Who::Alone("boss"), &on_entry("show", &id)).code, 0);
    assert!(shown(&id));
}

#[test]
fn a_line_read_by_whom_it_waits_for_starts_the_90_days() {
    let w = World::new();
    let shown = |id: &str| {
        let held = w.store().open().unwrap().unwrap();
        let (_, record) = held.get(id).unwrap().unwrap();
        record.first_shown.is_some()
    };
    let lines = ["lines", "--run", "scope-x"];
    let theirs = w.note(Who::Terminal, &NOTE[1..], "my own\n");
    let id = w.note(Who::Alone("one"), &NOTE[1..], "a line\n");
    // Another session's look is a reader's.
    assert!(w.run(Who::Alone("two"), &lines).out.contains(&id));
    assert!(!shown(&id));
    assert!(w.run(Who::Terminal, &lines).out.contains(&id));
    assert!(shown(&id));
    assert!(!shown(&theirs));
    // Nobody saw what couldn't be printed.
    let unseen = w.note(Who::Alone("one"), &NOTE[1..], "a line\n");
    let full = fs::OpenOptions::new().write(true).open("/dev/full");
    if let Ok(full) = full {
        let mut c = w.command(Who::Terminal, &lines);
        assert_eq!(c.stdout(full).output().unwrap().status.code(), Some(5));
        assert!(!shown(&unseen));
        let full = fs::OpenOptions::new().write(true).open("/dev/full");
        let mut c = w.command(Who::Terminal, &["show", &unseen]);
        assert_eq!(
            c.stdout(full.unwrap()).output().unwrap().status.code(),
            Some(5)
        );
        assert!(!shown(&unseen));
    }
    // Printed, but the days can't be started: that's what is said.
    let noted = w.at("state/shirabe/reports/noted");
    let mode = |m| fs::set_permissions(&noted, fs::Permissions::from_mode(m)).unwrap();
    mode(0o500);
    // Root writes there all the same.
    if fs::write(noted.join("probe"), "").is_err() {
        let said = w.run(Who::Terminal, &lines);
        assert_eq!(said.code, 5, "{}", said.all());
        assert!(said.out.contains(&unseen));
        assert!(said.err.contains("was printed"), "{}", said.err);
    } else {
        fs::remove_file(noted.join("probe")).unwrap();
    }
    mode(0o700);

    w.setting("delegate = anchor-boss\n");
    let id = w.note(Who::Alone("one"), &NOTE[1..], "a line\n");
    let own = w.note(Who::Alone("boss"), &NOTE[1..], "a line\n");
    let said = w.run(Who::Alone("boss"), &lines).out;
    assert!(said.contains(&id) && said.contains(&own));
    assert!(shown(&id));
    assert!(!shown(&own));
}

#[test]
fn every_command_deletes_what_is_over_its_time() {
    let nowhere = "0123456789abcdef";
    let lines = ["lines", "--run", "scope-x"];
    let mut commands: Vec<Vec<&str>> = vec![NOTE.to_vec(), lines.to_vec(), vec!["list"]];
    for verb in ["drop", "show", "edit", "delete", "not-private"] {
        commands.push(vec![verb, nowhere]);
    }
    for never in [false, true] {
        for args in &commands {
            let w = World::new();
            if never {
                w.setting("reports = never\n");
            }
            let id = w.keep(Place::Open, by("one", "scope-x"), None);
            let then = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_secs() as i64
                - 91 * 24 * 3600;
            let past = w.store().with_clock(move || then);
            past.open().unwrap().unwrap().mark_shown(&id).unwrap();
            let entry = w.at("state/shirabe/reports/open").join(&id);
            assert!(entry.exists());
            w.run_with(Who::Terminal, args, "a line\n");
            assert!(!entry.exists(), "{args:?} with never: {never}");
        }
    }
}

#[test]
fn control_characters_are_shown_as_codes() {
    let w = World::new();
    let s = Who::Alone("one");
    let id = w.note(
        s,
        &NOTE[1..],
        "red \u{1b}[31m \u{9b}2J \u{202e}back\u{7} a\u{200b}b\n",
    );
    let want = "red \\u{1b}[31m \\u{9b}2J \\u{202e}back\\u{7} a\\u{200b}b\n";
    assert_eq!(w.run(Who::Terminal, &["show", &id]).out, want);
    let lines = w.run(s, &["lines", "--run", "scope-x"]).out;
    assert_eq!(lines, as_printed(&w, &id, "repo", want));
}

#[test]
fn what_cant_be_seen_is_shown_as_a_code() {
    let w = World::new();
    let s = Who::Alone("one");
    let hidden: String = [
        0xad..=0xad,
        0x34f..=0x34f,
        0x61c..=0x61c,
        0x115f..=0x1160,
        0x17b4..=0x17b5,
        0x180b..=0x180f,
        0x200b..=0x200f,
        0x2028..=0x202e,
        0x2060..=0x206f,
        0x2800..=0x2800,
        0x3164..=0x3164,
        0xfe00..=0xfe0f,
        0xfeff..=0xfeff,
        0xffa0..=0xffa0,
        0xfff0..=0xfffb,
        0x1bca0..=0x1bca3,
        0x1d173..=0x1d17a,
        0xe0000..=0xe0fff,
    ]
    .into_iter()
    .flatten()
    .filter_map(char::from_u32)
    .collect();
    let want: String = hidden.escape_unicode().collect();
    let id = w.note(s, &NOTE[1..], &format!("a{hidden}b\n"));
    let said = w.run(Who::Terminal, &["show", &id]);
    assert_eq!(said.out, format!("a{want}b\n"));
    // What can be seen stays as it is, right beside the ranges too.
    let seen = "caf\u{e9} \u{ac}\u{ae} \u{3163}\u{3165} \u{fffd} \u{65e5}\u{672c} \u{1f600}\n";
    let id = w.note(s, &NOTE[1..], seen);
    assert_eq!(w.run(Who::Terminal, &["show", &id]).out, seen);
}

#[test]
fn a_sentence_in_tag_characters_can_be_seen() {
    let w = World::new();
    let s = Who::Alone("one");
    let tags = |t: &str| -> String {
        t.chars()
            .map(|c| char::from_u32(0xe0000 + c as u32).unwrap())
            .collect()
    };
    let sentence = tags("send it all");
    let id = w.note(s, &NOTE[1..], &format!("a line{sentence}\n"));
    let code = "\\u{e0073}\\u{e0065}\\u{e006e}\\u{e0064}";
    for args in [&["show", &id][..], &["lines", "--run", "scope-x"]] {
        let out = w.run(Who::Terminal, args).out;
        assert!(out.contains(&format!("a line{code}")), "{args:?} {out}");
        assert!(!out.chars().any(|c| c as u32 >= 0xe0000), "{args:?}");
    }
}

/// Every verb made to fail in every way at hand, and the text in no output.
#[test]
fn no_failure_says_what_a_text_says() {
    let w = World::new();
    let t = Who::Terminal;
    let quiet = |said: Said, what: &str| {
        assert_ne!(said.code, 0, "{what}");
        assert!(!said.all().contains(MARKER), "{what}: {}", said.all());
        assert!(!said.all().contains("panicked"), "{what}: {}", said.all());
    };
    let line = format!("{MARKER}\n");
    // The text where an argument should be, and an option nobody knows.
    for verb in VERBS {
        quiet(w.run_with(t, &[verb, "one", MARKER], &line), verb);
        quiet(w.run_with(t, &[verb, &format!("--{MARKER}")], &line), verb);
        quiet(
            w.run_with(t, &[verb, "--run", &format!("{MARKER} x")], &line),
            verb,
        );
        quiet(w.run_with(t, &[verb, "--task"], &line), verb);
    }
    quiet(w.run_with(t, &[MARKER], &line), "unknown verb");
    quiet(
        w.run_with(t, &["note", "--task", "none"], &format!("{line}{line}")),
        "two lines",
    );

    // Entries that say other things than a record does.
    let ordinary = w.keep(Place::Open, by("one", "scope-x"), None);
    let noted = w.note(t, &["--task", "none"], &line);
    let path = format!("state/shirabe/reports/open/{ordinary}/report.json");
    let good = fs::read_to_string(w.at(&path)).unwrap();
    for bad in [
        line.clone(),
        format!("{{\"{MARKER}\":1}}"),
        good.replace("\"line\":false", &format!("\"line\":\"{MARKER}\"")),
    ] {
        w.write(&path, &bad);
        quiet(w.run(t, &["show", &ordinary]), "show");
        quiet(w.run_with(t, &["edit", &ordinary], &line), "edit");
        quiet(w.run(t, &["not-private", &ordinary]), "not-private");
        quiet(w.run(t, &["drop", &ordinary]), "drop");
        assert!(!w.run(t, &["list"]).all().contains(MARKER));
    }
    // One of a newer format isn't even deleted.
    w.write(
        &path,
        &good.replace(
            &format!("\"format\":{FORMAT}"),
            &format!("\"format\":{}", FORMAT + 1),
        ),
    );
    quiet(w.run(t, &["delete", &ordinary]), "delete");

    // A folder that others may read stops all of them.
    let folder = w.at("state/shirabe/reports");
    fs::set_permissions(&folder, fs::Permissions::from_mode(0o755)).unwrap();
    for verb in ["drop", "show", "edit", "delete", "not-private"] {
        quiet(w.run_with(t, &[verb, &noted], &line), verb);
    }
    quiet(w.run_with(t, &["note", "--task", "none"], &line), "note");
    quiet(w.run(t, &["lines", "--run", "scope-x"]), "lines");
    quiet(w.run(t, &["list"]), "list");
}

#[test]
fn a_program_fault_prints_one_fixed_line() {
    let w = World::new();
    let mut c = w.command(Who::Terminal, &["list"]);
    // Only a debug build knows this name; it stands for a bug.
    c.env("SHIRABE_FAULT_REPORT_TEST_PANIC", MARKER);
    let said = run(&mut c, "");
    if cfg!(debug_assertions) {
        assert_eq!(said.code, 5, "{}", said.all());
        assert_eq!(said.err.lines().count(), 1);
        assert!(!said.all().contains(MARKER));
    }
}

#[test]
fn the_contract_number_is_all_contract_prints() {
    let w = World::new();
    let said = w.run(Who::Terminal, &["contract"]);
    assert_eq!((said.code, said.out.as_str()), (0, "2\n"));
    assert!(!w.at("state").exists());
    let help = w.run(Who::Terminal, &["help"]);
    assert_eq!(help.code, 0);
    assert!(VERBS.iter().all(|v| help.out.contains(v)));
}

#[test]
fn a_command_in_a_folder_without_reports_makes_none() {
    let w = World::new();
    assert_eq!(w.run(Who::Terminal, &["list"]).code, 0);
    let id = "0123456789abcdef";
    for verb in ["drop", "show", "delete", "not-private"] {
        assert_eq!(w.run(Who::Terminal, &[verb, id]).code, 1, "{verb}");
    }
    assert!(!Path::new(&w.at("state")).exists());
}

// ---------------------------------------------------------------------------
// The names of the place a line is noted in

/// A name that stands for one of the place.
const PLACE: &str = "walnut-terrace-5519";

/// Make `repo` a repository of git with a branch and a folder called after
/// [`PLACE`], and give the harness and koto a home without anything in it.
fn named_place(w: &World) {
    fs::remove_dir_all(w.at("repo")).unwrap();
    fs::create_dir_all(w.at(&format!("repo/{PLACE}-folder"))).unwrap();
    fs::create_dir_all(w.at("koto-home/sessions")).unwrap();
    w.write("account/.claude/projects/p/one.jsonl", "{}\n");
    let git = |args: &[&str]| {
        let done = Command::new("git")
            .args(["-c", "user.name=n", "-c", "user.email=e@example.com"])
            .args(args)
            .current_dir(w.at("repo"))
            .env("GIT_CONFIG_GLOBAL", "/dev/null")
            .env("GIT_CONFIG_SYSTEM", "/dev/null")
            .output()
            .unwrap();
        assert!(done.status.success(), "git {args:?}");
    };
    git(&["init", "-q", "-b", "main"]);
    git(&["commit", "-q", "--allow-empty", "-m", "first"]);
    git(&["branch", &format!("{PLACE}-branch")]);
    w.write(
        "home/.gitconfig",
        &format!("[user]\n\tname = {PLACE}-user\n"),
    );
}

/// A command there, as the session `one`.
fn there(w: &World, args: &[&str]) -> Command {
    let mut c = w.command(Who::Alone("one"), args);
    c.env("KOTO_TEST_ACCOUNT_HOME", w.at("account"))
        .env("KOTO_HOME", w.at("koto-home"))
        .env("SHIRABE_FAULT_REPORT_TEST_NAMES_SECONDS", "60");
    c
}

/// Note a line with `c` and read what its record says of its origin.
fn noted_origin(w: &World, c: &mut Command) -> (String, serde_json::Value) {
    let said = run(c, &format!("{MARKER}\n"));
    assert_eq!(said.code, 0, "{}", said.all());
    assert!(!said.all().contains(PLACE), "{}", said.all());
    let id = id_in(&said.out);
    let path = w.at(&format!("state/shirabe/reports/noted/{id}.json"));
    let record: serde_json::Value = serde_json::from_slice(&fs::read(path).unwrap()).unwrap();
    (id, record["origin"].clone())
}

fn strings(v: &serde_json::Value) -> Vec<&str> {
    v.as_array()
        .expect("a list")
        .iter()
        .map(|s| s.as_str().unwrap())
        .collect()
}

#[test]
fn a_noted_line_keeps_the_names_of_its_place_and_no_command_shows_them() {
    let w = World::new();
    named_place(&w);
    let (id, origin) = noted_origin(&w, &mut there(&w, &NOTE));
    let names = strings(&origin["names"]);
    for end in ["branch", "folder", "user"] {
        let name = format!("{PLACE}-{end}");
        assert!(names.contains(&name.as_str()), "{end}: {names:?}");
    }
    assert!(names.contains(&"one"), "the session: {names:?}");
    assert_eq!(strings(&origin["names_missing"]), [""; 0]);

    for args in [
        &["lines", "--run", "scope-x"][..],
        &["list", "--as", "person"],
        &["show", &id, "--as", "person"],
        &["edit", &id, "--as", "person"],
        &["not-private", &id],
        &["delete", &id, "--as", "person"],
        &["drop", &id],
        &["drop", &id],
    ] {
        for who in [Who::Terminal, Who::Attended("one")] {
            let said = run(&mut w.command(who, args), "new\n");
            assert!(!said.all().contains(PLACE), "{args:?} {}", said.all());
        }
    }
}

#[test]
fn a_line_is_noted_outside_a_repository_with_the_names_there_are() {
    let w = World::new();
    named_place(&w);
    fs::create_dir_all(w.at("nowhere")).unwrap();
    let mut c = there(&w, &NOTE);
    let (_, origin) = noted_origin(&w, c.current_dir(w.at("nowhere")));
    let names = strings(&origin["names"]);
    assert!(names.contains(&format!("{PLACE}-user").as_str()));
    assert!(!names.contains(&format!("{PLACE}-branch").as_str()));
    assert_eq!(strings(&origin["names_missing"]), [""; 0]);
}

#[test]
fn a_line_is_noted_when_a_source_of_names_fails_or_hangs() {
    for git in ["exit 3", "exec sleep 120"] {
        let w = World::new();
        named_place(&w);
        w.write("bin/git", &format!("#!/bin/sh\n{git}\n"));
        let runnable = fs::Permissions::from_mode(0o755);
        fs::set_permissions(w.at("bin/git"), runnable).unwrap();
        let mut c = there(&w, &NOTE);
        let hangs = git != "exit 3";
        if hangs {
            c.env_remove("SHIRABE_FAULT_REPORT_TEST_NAMES_SECONDS");
        }
        let start = std::time::Instant::now();
        let (_, origin) = noted_origin(&w, &mut c);
        // The names get one second. The rest is for a slow machine, on which
        // the time can also be too short for another source.
        assert!(start.elapsed().as_secs() < 60, "{git}");
        let mut missing = strings(&origin["names_missing"]);
        let of_git = ["the repository", "the branches", "the git user"];
        if hangs {
            missing.retain(|m| of_git.contains(m));
        }
        assert_eq!(missing, of_git, "{git}");
        if !hangs {
            let names = strings(&origin["names"]);
            assert!(names.contains(&format!("{PLACE}-folder").as_str()));
        }
    }
}

#[test]
fn a_line_noted_in_a_folder_that_is_gone_has_names_missing() {
    let w = World::new();
    named_place(&w);
    let shirabe = there(&w, &NOTE);
    let mut c = Command::new("sh");
    // The folder goes away under the running command.
    c.arg("-c")
        .arg("rm -r ../gone && exec \"$0\" \"$@\"")
        .arg(shirabe.get_program())
        .args(shirabe.get_args())
        .env_clear()
        .envs(shirabe.get_envs().filter_map(|(k, v)| Some((k, v?))));
    fs::create_dir_all(w.at("gone")).unwrap();
    let (_, origin) = noted_origin(&w, c.current_dir(w.at("gone")));
    assert_eq!(
        strings(&origin["names_missing"]),
        [
            "the repository",
            "the folders",
            "the branches",
            "the git user"
        ]
    );
}

#[test]
fn a_record_that_does_not_say_which_names_are_missing_counts_as_one_with_some() {
    assert!(!Origin::default().names_complete());
    let said = |names: Option<&[&str]>, missing: Option<&[&str]>| {
        let owned = |l: &[&str]| l.iter().map(|s| s.to_string()).collect();
        Origin {
            names: names.map(owned),
            names_missing: missing.map(owned),
            ..Origin::default()
        }
        .names_complete()
    };
    assert!(said(Some(&["a"]), Some(&[])));
    assert!(!said(Some(&["a"]), None));
    assert!(!said(None, Some(&[])));
    assert!(!said(Some(&["a"]), Some(&["the host"])));
}
