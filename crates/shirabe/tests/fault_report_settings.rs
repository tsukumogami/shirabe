//! Whose setting applies to a fault report: the person's file, a repository's
//! CLAUDE.md and a task's value, in every combination.
//!
//! Every test has a home and a repository of its own.

use std::ffi::{OsStr, OsString};
use std::fs;
use std::os::unix::ffi::OsStringExt;
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};

use shirabe::fault_report::settings::{when_writing, Delegate, Named, Person, Repo, Task, Value};

struct Scratch(PathBuf);

impl Scratch {
    fn new() -> Scratch {
        static N: AtomicU32 = AtomicU32::new(0);
        let dir = std::env::temp_dir().join(format!(
            "fault-report-settings-{}-{}",
            std::process::id(),
            N.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&dir).expect("a scratch folder");
        Scratch(dir)
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

/// What one of the three places holds.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Case {
    Never,
    Ask,
    Always,
    Missing,
    Misspelled,
    Unreadable,
}

const CASES: [Case; 6] = [
    Case::Never,
    Case::Ask,
    Case::Always,
    Case::Missing,
    Case::Misspelled,
    Case::Unreadable,
];

impl Case {
    fn word(self) -> Option<&'static str> {
        match self {
            Case::Never => Some("never"),
            Case::Ask => Some("ask"),
            Case::Always => Some("always"),
            Case::Misspelled => Some("allways"),
            Case::Missing | Case::Unreadable => None,
        }
    }
}

/// A file that can't be read by anyone, root included: a folder.
fn unreadable(path: &Path) {
    fs::create_dir_all(path).unwrap();
}

fn person(case: Case) -> Person {
    let home = Scratch::new();
    let path = Person::path(&home.0);
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    match case.word() {
        Some(w) => fs::write(&path, format!("reports = {w}\n")).unwrap(),
        None if case == Case::Unreadable => unreadable(&path),
        None => {}
    }
    Person::read(&home.0)
}

fn repo(case: Case) -> Repo {
    let root = Scratch::new();
    fs::create_dir(root.0.join(".git")).unwrap();
    let path = root.0.join("CLAUDE.md");
    match case.word() {
        Some(w) => fs::write(&path, format!("# Repo\n\n## Fault Reports: {w}\n")).unwrap(),
        None if case == Case::Unreadable => unreadable(&path),
        None => {}
    }
    Repo::read(&root.0)
}

fn task(case: Case) -> Task {
    match case.word() {
        Some(w) => Task::parse(OsStr::new(w)),
        None if case == Case::Unreadable => Task::parse(&OsString::from_vec(vec![0xff, 0xfe])),
        None => Task::parse(OsStr::new("none")),
    }
}

/// The rule in the words of the requirement, apart from the code's own way.
fn expected(person: Case, repo: Case, task: Case) -> Value {
    if [person, repo, task].contains(&Case::Never) {
        return Value::Never;
    }
    let asks = [Case::Ask, Case::Misspelled, Case::Unreadable];
    if person != Case::Always || asks.contains(&repo) || asks.contains(&task) {
        return Value::Ask;
    }
    Value::Always
}

#[test]
fn every_combination_of_the_three_values() {
    let mut always = 0;
    for p in CASES {
        for r in CASES {
            for t in CASES {
                let got = when_writing(&person(p), repo(r), task(t));
                assert_eq!(got, expected(p, r, t), "{p:?} {r:?} {t:?}");
                always += u32::from(got == Value::Always);
            }
        }
    }
    // The person's always, with nothing or always from the other two.
    assert_eq!(always, 4);
}

#[test]
fn each_kind_of_missing_value_is_told_apart() {
    assert_eq!(person(Case::Missing).reports, Named::Missing);
    assert_eq!(person(Case::Misspelled).reports, Named::Misspelled);
    assert_eq!(person(Case::Unreadable).reports, Named::Unreadable);

    let root = Scratch::new();
    assert_eq!(Repo::read(&root.0.join("nowhere")), Repo::Gone);
    assert_eq!(Repo::read(&root.0), Repo::Gone, "a folder, no repository");
    fs::create_dir(root.0.join(".git")).unwrap();
    assert_eq!(Repo::read(&root.0), Repo::NoFile);
    let file = root.0.join("CLAUDE.md");
    fs::write(&file, "# Repo\n\n## Other: ask\n").unwrap();
    assert_eq!(Repo::read(&root.0), Repo::NoHeader);
    for wrong in ["allways", "", "never ask"] {
        fs::write(&file, format!("## Fault Reports: {wrong}\n")).unwrap();
        assert_eq!(Repo::read(&root.0), Repo::Misspelled, "{wrong:?}");
    }
    fs::write(&file, "## Fault Reports: ask\n## Fault Reports: never\n").unwrap();
    assert_eq!(Repo::read(&root.0), Repo::Misspelled, "named twice");
    fs::remove_file(&file).unwrap();
    symlink("nowhere", &file).unwrap();
    assert_eq!(Repo::read(&root.0), Repo::Unreadable, "a link to nothing");
}

#[test]
fn what_cant_be_read_asks_when_writing_and_stops_when_sending() {
    let mut lines = Vec::new();
    for state in [Repo::Gone, Repo::Unreadable, Repo::Misspelled] {
        assert_eq!(state.when_writing(), Some(Value::Ask));
        assert_eq!(state.when_sending(), Some(Value::Never));
        lines.push(state.restriction_when_sending().expect("a line of its own"));
    }
    let never = Repo::Set(Value::Never);
    assert_eq!(never.when_sending(), Some(Value::Never));
    lines.push(never.restriction_when_sending().unwrap());
    lines.sort();
    lines.dedup();
    assert_eq!(lines.len(), 4, "each has its own line");
    for state in [Repo::NoHeader, Repo::NoFile] {
        assert_eq!(state.when_writing(), None);
        assert_eq!(state.when_sending(), None);
        assert_eq!(state.restriction_when_sending(), None);
    }
}

#[test]
fn the_header_is_read_by_the_rules_of_the_other_headers() {
    let read = |text: &str| {
        let root = Scratch::new();
        fs::create_dir(root.0.join(".git")).unwrap();
        fs::write(root.0.join("CLAUDE.md"), text).unwrap();
        Repo::read(&root.0)
    };
    let never = Repo::Set(Value::Never);
    for text in [
        "## Fault Reports: never",
        "## Fault Reports: never\r\n",
        "   ## fault reports :  Never \n",
        "```\n## Fault Reports: ask\n```\n## Fault Reports: never\n",
        "~~~~\n~~~\n## Fault Reports: ask\n~~~~~ \n## Fault Reports: never\n",
    ] {
        assert_eq!(read(text), never, "{text:?}");
    }
    for text in [
        "```\n## Fault Reports: never\n```\n",
        "    ## Fault Reports: never\n",
        "### Fault Reports: never\n",
        "## Fault Reports\nnever\n",
    ] {
        assert_eq!(read(text), Repo::NoHeader, "{text:?}");
    }
}

#[test]
fn the_persons_file() {
    let home = Scratch::new();
    let path = Person::path(&home.0);
    assert!(path.ends_with(".config/shirabe/fault-reports"));
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    let read = |text: &str| {
        fs::write(&path, text).unwrap();
        Person::read(&home.0)
    };
    let p = read("# mine\n\nreports=never\ndelegate = lead-example\n");
    assert_eq!(p.reports, Named::Set(Value::Never));
    assert_eq!(p.delegate, Delegate::Named("lead-example".into()));
    // An editor's byte-order mark and another case change nothing.
    let p = read("\u{feff}Reports = Never\nDelegate = lead\n");
    assert_eq!(p.reports, Named::Set(Value::Never));
    assert_eq!(p.delegate, Delegate::Named("lead".into()));
    let p = read("\u{feff}delegate = lead\nreports: never\n");
    assert_eq!(p.delegate, Delegate::Named("lead".into()));
    assert_eq!(p.reports, Named::Misspelled);
    // Another name that begins alike is another name.
    let p = read("reports = never\nreports_note = x\ndelegate = a\ndelegate-until = b\n");
    assert_eq!(p.reports, Named::Set(Value::Never));
    assert_eq!(p.delegate, Delegate::Named("a".into()));
    // Saved in another encoding, it can't be read.
    let p = read("r\0e\0p\0o\0r\0t\0s\0=\0n\0e\0v\0e\0r\0");
    assert_eq!(
        (p.reports, p.delegate),
        (Named::Unreadable, Delegate::Unclear)
    );

    // Twice the same name: neither is taken on trust.
    let p = read("reports = always\nreports = never\ndelegate = a\ndelegate = b\n");
    assert_eq!((p.value(), p.delegate), (Value::Ask, Delegate::Unclear));
    assert_eq!(read("reports = ask\n").delegate, Delegate::Nobody);
    assert_eq!(read("# delegate = a\n").delegate, Delegate::Nobody);
    assert_eq!(read("delegate: a\n").delegate, Delegate::Unclear);
    // What isn't a session's name names nobody clearly.
    for bad in ["", "two words", "../x", "-x"] {
        let p = read(&format!("reports = always\ndelegate = {bad}\n"));
        assert_eq!(
            (p.value(), p.delegate),
            (Value::Always, Delegate::Unclear),
            "{bad:?}"
        );
    }
    assert_eq!(read("# reports = always\n").reports, Named::Missing);
}

#[test]
fn the_repository_of_a_folder_is_the_nearest() {
    let s = Scratch::new();
    let inner = s.0.join("outer/inner");
    fs::create_dir_all(inner.join("deep")).unwrap();
    fs::create_dir(s.0.join("outer/.git")).unwrap();
    // A worktree's .git is a file.
    fs::write(inner.join(".git"), "gitdir: elsewhere\n").unwrap();
    assert_eq!(Repo::root_of(&inner.join("deep")), Some(inner));
    assert_eq!(Repo::root_of(&s.0.join("outer")), Some(s.0.join("outer")));
}
