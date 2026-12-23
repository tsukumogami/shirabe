//! The visibility lists as files: where they are found, every defect that
//! makes one fail closed, for each of the two files, and the classification
//! the lists give a session from its `pr_url` and `home_pr`.
//!
//! Every case builds its own config directory under the system temp dir.
//! A file the operator doesn't own is simulated by loading with another
//! expected uid, so no case needs to change a file's owner.

use std::ffi::OsString;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

use shirabe::dashboard::schema::Visibility;
use shirabe::dashboard::visibility::{
    load, load_in, mention_of_link, operator_uid, ConfigEnv, Defect, Diagnostic, ListName, Loaded,
    RepoMention, VisibilityLists, LIST_CAP,
};

const PUBLIC: &str = "example/tools\nexample/both\n";
const PRIVATE: &str = "example/internal\nexample/both\n";

/// A throwaway directory, removed when dropped.
struct Scratch(PathBuf);

impl Scratch {
    fn new() -> Scratch {
        static N: AtomicUsize = AtomicUsize::new(0);
        let n = N.fetch_add(1, Ordering::SeqCst);
        let dir =
            std::env::temp_dir().join(format!("shirabe-visibility-{}-{n}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        Scratch(dir)
    }

    fn path(&self) -> &Path {
        &self.0
    }

    /// Write a file with an exact mode, whatever the umask.
    fn write(&self, name: &str, bytes: &[u8], mode: u32) -> PathBuf {
        let p = self.0.join(name);
        fs::write(&p, bytes).unwrap();
        fs::set_permissions(&p, fs::Permissions::from_mode(mode)).unwrap();
        p
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        for name in ["public-repos", "private-repos"] {
            let _ = fs::set_permissions(self.0.join(name), fs::Permissions::from_mode(0o644));
        }
        let _ = fs::remove_dir_all(&self.0);
    }
}

/// The sessions criterion six names, as the `pr_url` and `home_pr` values
/// each holds. An empty list is a session whose only produced key is
/// `PLAN_DOC`, which names no repository.
const SESSIONS: &[(&str, &[&str])] = &[
    (
        "tools",
        &[
            "https://github.com/example/tools/pull/12",
            "https://github.com/example/tools/pull/13",
        ],
    ),
    (
        "tools-cased",
        &[
            "https://github.com/Example/Tools/pull/12",
            "https://GITHUB.COM/EXAMPLE/TOOLS/pull/13",
        ],
    ),
    (
        "internal",
        &[
            "https://github.com/example/tools/pull/12",
            "https://github.com/example/internal/pull/3",
        ],
    ),
    ("both", &["https://github.com/example/both/pull/1"]),
    ("other", &["https://github.com/example/other/pull/1"]),
    ("plan-doc-only", &[]),
    ("unparseable", &["not a link at all"]),
    (
        "other-host",
        &["https://gitlab.example.com/example/tools/pull/12"],
    ),
];

fn class_of(lists: &VisibilityLists, session: &str) -> Visibility {
    let (_, values) = SESSIONS.iter().find(|(n, _)| *n == session).unwrap();
    let mentions: Vec<RepoMention> = values.iter().filter_map(|v| mention_of_link(v)).collect();
    lists.classify(&mentions)
}

fn classes(lists: &VisibilityLists) -> Vec<(&'static str, Visibility)> {
    SESSIONS
        .iter()
        .map(|(n, _)| (*n, class_of(lists, n)))
        .collect()
}

fn load_dir(dir: &Path) -> Loaded {
    load_in(Some(dir), operator_uid())
}

#[test]
fn the_lists_classify_each_session_as_criterion_six_says() {
    let s = Scratch::new();
    s.write("public-repos", PUBLIC.as_bytes(), 0o644);
    s.write("private-repos", PRIVATE.as_bytes(), 0o600);
    let loaded = load_dir(s.path());
    assert_eq!(loaded.diagnostics, []);
    assert_eq!(
        classes(&loaded.lists),
        [
            ("tools", Visibility::Public),
            ("tools-cased", Visibility::Public),
            ("internal", Visibility::Private),
            ("both", Visibility::Private),
            ("other", Visibility::Unknown),
            ("plan-doc-only", Visibility::Unknown),
            ("unparseable", Visibility::Unknown),
            ("other-host", Visibility::Unknown),
        ]
    );
}

#[test]
fn both_lists_missing_or_empty_make_every_session_unknown() {
    let s = Scratch::new();
    let missing = load_dir(s.path());
    assert_eq!(missing.diagnostics, []);
    assert!(classes(&missing.lists)
        .iter()
        .all(|(_, v)| *v == Visibility::Unknown));

    s.write("public-repos", b"", 0o644);
    s.write("private-repos", b"# nothing yet\n\n", 0o644);
    let empty = load_dir(s.path());
    assert_eq!(empty.diagnostics, []);
    assert!(classes(&empty.lists)
        .iter()
        .all(|(_, v)| *v == Visibility::Unknown));
    assert_eq!(
        empty.lists.normalized_text(),
        missing.lists.normalized_text()
    );

    let none = load_in(None, operator_uid());
    assert_eq!(none.diagnostics, []);
    assert_eq!(none.lists, missing.lists);
}

#[test]
fn comments_blank_lines_and_whitespace_parse_clean() {
    let s = Scratch::new();
    s.write(
        "public-repos",
        b"# repositories this host may show\n\n   example/tools   # the tools\n\tExample/Both\t\r\n\n   \n",
        0o644,
    );
    s.write(
        "private-repos",
        b"\n# private\nEXAMPLE/INTERNAL\nexample/both # also public, private wins\n",
        0o644,
    );
    let loaded = load_dir(s.path());
    assert_eq!(loaded.diagnostics, []);
    let plain = VisibilityLists::from_texts(PUBLIC, PRIVATE);
    assert_eq!(loaded.lists.normalized_text(), plain.normalized_text());
    assert_eq!(classes(&loaded.lists), classes(&plain));
}

#[test]
fn a_relative_xdg_config_home_falls_back_to_home() {
    let home = Scratch::new();
    let dir = home.path().join(".config/shirabe");
    fs::create_dir_all(&dir).unwrap();
    fs::write(dir.join("public-repos"), PUBLIC).unwrap();
    fs::set_permissions(dir.join("public-repos"), fs::Permissions::from_mode(0o644)).unwrap();
    let env = ConfigEnv {
        xdg_config_home: Some(OsString::from("relative/config")),
        home: Some(home.path().as_os_str().to_owned()),
    };
    assert_eq!(env.config_dir(), Some(dir.clone()));
    let loaded = load(&env);
    assert_eq!(loaded.diagnostics, []);
    assert_eq!(class_of(&loaded.lists, "tools"), Visibility::Public);

    // An absolute XDG_CONFIG_HOME is used, and here it holds no lists.
    let other = Scratch::new();
    let env = ConfigEnv {
        xdg_config_home: Some(other.path().as_os_str().to_owned()),
        home: Some(home.path().as_os_str().to_owned()),
    };
    assert_eq!(class_of(&load(&env).lists, "tools"), Visibility::Unknown);
}

/// One way to make a list file defective.
#[derive(Debug, Clone, Copy)]
enum Case {
    Symlink,
    Directory,
    Fifo,
    NotOwned,
    GroupWritable,
    WorldWritable,
    Unreadable,
    TooLarge,
    NotUtf8,
    Malformed(&'static str),
}

const CASES: &[Case] = &[
    Case::Symlink,
    Case::Directory,
    Case::Fifo,
    Case::NotOwned,
    Case::GroupWritable,
    Case::WorldWritable,
    Case::Unreadable,
    Case::TooLarge,
    Case::NotUtf8,
    Case::Malformed("example/tools/x"),
    Case::Malformed("https://github.com/example/tools"),
    Case::Malformed("example/*"),
    Case::Malformed("example/.."),
];

impl Case {
    /// The defect the case must report. A malformed line is the clean
    /// list's two lines, a comment, then the bad one: line 4.
    fn defect(self) -> Defect {
        match self {
            Case::Symlink => Defect::Symlink,
            Case::Directory | Case::Fifo => Defect::NotRegular,
            Case::NotOwned => Defect::NotOwned,
            Case::GroupWritable | Case::WorldWritable => Defect::Writable,
            Case::Unreadable => Defect::Unreadable,
            Case::TooLarge => Defect::TooLarge,
            Case::NotUtf8 => Defect::NotUtf8,
            Case::Malformed(_) => Defect::MalformedLine { line: 4, more: 0 },
        }
    }

    /// Write `clean` (a valid list) into `name` made defective this way,
    /// and return the uid the load must expect.
    fn plant(self, s: &Scratch, name: &str, clean: &str) -> u32 {
        let me = operator_uid();
        match self {
            Case::Symlink => {
                let real = s.write(&format!("{name}.real"), clean.as_bytes(), 0o644);
                std::os::unix::fs::symlink(&real, s.path().join(name)).unwrap();
            }
            Case::Directory => {
                fs::create_dir(s.path().join(name)).unwrap();
                fs::write(s.path().join(name).join("x"), clean).unwrap();
            }
            Case::Fifo => {
                let p = std::ffi::CString::new(s.path().join(name).to_str().unwrap()).unwrap();
                // SAFETY: `p` is a valid NUL-terminated path for the call.
                assert_eq!(unsafe { libc::mkfifo(p.as_ptr(), 0o644) }, 0);
            }
            Case::NotOwned => {
                s.write(name, clean.as_bytes(), 0o644);
                return me.wrapping_add(1);
            }
            Case::GroupWritable => {
                s.write(name, clean.as_bytes(), 0o664);
            }
            Case::WorldWritable => {
                s.write(name, clean.as_bytes(), 0o646);
            }
            Case::Unreadable => {
                s.write(name, clean.as_bytes(), 0o000);
            }
            Case::TooLarge => {
                let mut bytes = clean.as_bytes().to_vec();
                while bytes.len() as u64 <= LIST_CAP {
                    bytes.extend_from_slice(b"example/tools\n");
                }
                s.write(name, &bytes, 0o644);
            }
            Case::NotUtf8 => {
                let mut bytes = clean.as_bytes().to_vec();
                bytes.extend_from_slice(b"# caf\xe9\n");
                s.write(name, &bytes, 0o644);
            }
            Case::Malformed(line) => {
                s.write(name, format!("{clean}# then\n{line}\n").as_bytes(), 0o644);
            }
        }
        me
    }

    /// Whether the file's lines are still read, so a defective private
    /// list still marks what it parses private.
    fn lines_read(self) -> bool {
        matches!(
            self,
            Case::NotOwned | Case::GroupWritable | Case::WorldWritable | Case::Malformed(_)
        )
    }
}

/// A process that bypasses file modes (root) can read a mode-000 file, so
/// that case can't be built there.
fn unreadable_case_holds(s: &Scratch) -> bool {
    let p = s.write("probe", b"x", 0o000);
    let readable = fs::read(&p).is_ok();
    let _ = fs::remove_file(&p);
    !readable
}

/// Check the one diagnostic a defect gave: its file, its kind, and a stderr
/// line that names the base name (and the line for a line defect) and
/// nothing from the file's location or content.
fn check_diagnostic(got: &[Diagnostic], list: ListName, case: Case, dir: &Path) {
    assert_eq!(
        got,
        [Diagnostic {
            list,
            defect: case.defect()
        }],
        "{case:?} in {}",
        list.file_name()
    );
    let line = got[0].stderr_line();
    assert!(line.contains(list.file_name()), "{line}");
    assert!(!line.contains('\n'), "{line}");
    assert!(!line.contains(dir.to_str().unwrap()), "{line}");
    assert!(
        !line.contains(&std::env::temp_dir().display().to_string()),
        "{line}"
    );
    for content in ["example", "tools", "internal", "caf"] {
        assert!(!line.contains(content), "{case:?}: {line}");
    }
    if let Defect::MalformedLine { line: n, .. } = case.defect() {
        assert!(line.contains(&format!("line {n}")), "{line}");
    }
}

#[test]
fn each_defect_in_public_repos_makes_it_count_as_empty() {
    for &case in CASES {
        let s = Scratch::new();
        if matches!(case, Case::Unreadable) && !unreadable_case_holds(&s) {
            continue;
        }
        let uid = case.plant(&s, "public-repos", PUBLIC);
        s.write("private-repos", PRIVATE.as_bytes(), 0o644);
        let loaded = load_in(Some(s.path()), uid);
        // Loading with another uid makes the private list another owner's
        // too, so that case keeps only the public list's line, and its
        // private list is defective with its lines still read.
        let public: Vec<Diagnostic> = loaded
            .diagnostics
            .iter()
            .copied()
            .filter(|d| d.list == ListName::Public)
            .collect();
        if matches!(case, Case::NotOwned) {
            assert_eq!(loaded.diagnostics.len(), 2, "{case:?}");
        } else {
            assert_eq!(loaded.diagnostics, public, "{case:?}");
            assert!(!loaded.lists.private_defective(), "{case:?}");
        }
        check_diagnostic(&public, ListName::Public, case, s.path());
        assert!(loaded.lists.public_defective(), "{case:?}");
        assert_eq!(loaded.lists.public_repos().count(), 0, "{case:?}");
        assert_eq!(
            classes(&loaded.lists),
            [
                ("tools", Visibility::Unknown),
                ("tools-cased", Visibility::Unknown),
                ("internal", Visibility::Private),
                ("both", Visibility::Private),
                ("other", Visibility::Unknown),
                ("plan-doc-only", Visibility::Unknown),
                ("unparseable", Visibility::Unknown),
                ("other-host", Visibility::Unknown),
            ],
            "{case:?}"
        );
    }
}

#[test]
fn each_defect_in_private_repos_leaves_no_session_public() {
    for &case in CASES {
        let s = Scratch::new();
        if matches!(case, Case::Unreadable) && !unreadable_case_holds(&s) {
            continue;
        }
        let uid = case.plant(&s, "private-repos", PRIVATE);
        s.write("public-repos", PUBLIC.as_bytes(), 0o644);
        let loaded = load_in(Some(s.path()), uid);
        // Loading with another uid makes the public list another owner's
        // too; that case keeps only the private list's line.
        let private: Vec<Diagnostic> = loaded
            .diagnostics
            .iter()
            .copied()
            .filter(|d| d.list == ListName::Private)
            .collect();
        if !matches!(case, Case::NotOwned) {
            assert_eq!(loaded.diagnostics, private, "{case:?}");
        }
        check_diagnostic(&private, ListName::Private, case, s.path());
        let lists = loaded.lists;
        assert!(lists.private_defective(), "{case:?}");
        assert!(!lists.can_be_public(), "{case:?}");
        let marked = if case.lines_read() {
            Visibility::Private
        } else {
            Visibility::Unknown
        };
        assert_eq!(
            classes(&lists),
            [
                ("tools", Visibility::Unknown),
                ("tools-cased", Visibility::Unknown),
                ("internal", marked),
                // example/both is on the public list too; with the private
                // list unread it reads unknown, never public.
                ("both", marked),
                ("other", Visibility::Unknown),
                ("plan-doc-only", Visibility::Unknown),
                ("unparseable", Visibility::Unknown),
                ("other-host", Visibility::Unknown),
            ],
            "{case:?}"
        );
    }
}

#[test]
fn a_file_of_exactly_one_mebibyte_is_read() {
    let s = Scratch::new();
    let mut bytes = PUBLIC.as_bytes().to_vec();
    let fill = LIST_CAP as usize - bytes.len() - 1;
    bytes.push(b'#');
    bytes.extend(std::iter::repeat(b'x').take(fill));
    assert_eq!(bytes.len() as u64, LIST_CAP);
    s.write("public-repos", &bytes, 0o644);
    let loaded = load_dir(s.path());
    assert_eq!(loaded.diagnostics, []);
    assert_eq!(class_of(&loaded.lists, "tools"), Visibility::Public);
}

#[test]
fn several_malformed_lines_give_one_diagnostic_naming_the_first() {
    let s = Scratch::new();
    s.write(
        "private-repos",
        b"example/internal\nexample/a/b\nok/fine\n*\nexample/..\n",
        0o644,
    );
    let loaded = load_dir(s.path());
    assert_eq!(
        loaded.diagnostics,
        [Diagnostic {
            list: ListName::Private,
            defect: Defect::MalformedLine { line: 2, more: 2 }
        }]
    );
    let line = loaded.diagnostics[0].stderr_line();
    assert!(line.contains("line 2"), "{line}");
    assert_eq!(class_of(&loaded.lists, "internal"), Visibility::Private);
}

#[test]
fn defects_in_both_files_give_one_line_each() {
    let s = Scratch::new();
    std::os::unix::fs::symlink("/dev/null", s.path().join("public-repos")).unwrap();
    s.write("private-repos", PRIVATE.as_bytes(), 0o664);
    let loaded = load_dir(s.path());
    assert_eq!(
        loaded.diagnostics,
        [
            Diagnostic {
                list: ListName::Public,
                defect: Defect::Symlink
            },
            Diagnostic {
                list: ListName::Private,
                defect: Defect::Writable
            },
        ]
    );
}

#[test]
fn the_normalized_text_ignores_comments_and_moves_with_repositories() {
    let s = Scratch::new();
    s.write("public-repos", PUBLIC.as_bytes(), 0o644);
    s.write("private-repos", PRIVATE.as_bytes(), 0o644);
    let base = load_dir(s.path()).lists.normalized_text();

    s.write(
        "public-repos",
        format!("# a comment\n\n{PUBLIC}\n   \n").as_bytes(),
        0o644,
    );
    assert_eq!(load_dir(s.path()).lists.normalized_text(), base);

    s.write(
        "public-repos",
        format!("{PUBLIC}example/unrelated\n").as_bytes(),
        0o644,
    );
    assert_ne!(load_dir(s.path()).lists.normalized_text(), base);

    s.write("public-repos", PUBLIC.as_bytes(), 0o644);
    s.write(
        "private-repos",
        format!("{PRIVATE}example/secret\n").as_bytes(),
        0o644,
    );
    assert_ne!(load_dir(s.path()).lists.normalized_text(), base);
}
