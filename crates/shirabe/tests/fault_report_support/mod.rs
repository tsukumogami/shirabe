//! What the tests of fault reports share: a temporary folder, gone when the
//! test ends, and a [`World`] a command runs in.

// Each test program uses a part of it.
#![allow(dead_code)]

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};
use std::sync::atomic::{AtomicU32, Ordering};

use shirabe::fault_report::record::{Origin, Place, Private, Record, Store};
use shirabe::fault_report::text::Text;

pub struct TempDir(PathBuf);

impl TempDir {
    pub fn new() -> TempDir {
        static N: AtomicU32 = AtomicU32::new(0);
        let dir = std::env::temp_dir().join(format!(
            "fault-report-{}-{}",
            std::process::id(),
            N.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&dir).expect("a scratch folder");
        TempDir(dir.canonicalize().expect("its real path"))
    }

    pub fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

/// A phrase that stands for a report's text.
pub const MARKER: &str = "zebra-marker-7731";

const KOTO: &str = r#"#!/bin/sh
printf '%s\n' "$*" >>"$KOTO_ANSWERS/calls"
for last; do :; done
case "$1 $2" in
"session hierarchy") f="hierarchy-$last" ;;
"status --") f="status-$last" ;;
"request get") f="request-$last" ;;
"context list") f="keys-$last" ;;
"context get") f="key-$4-$(printf %s "$5" | tr / _)" ;;
*) exit 2 ;;
esac
cat "$KOTO_ANSWERS/$f" 2>/dev/null || exit 2
"#;

/// A home, a state folder, a plugin and a repository, with a stand-in for koto
/// that answers from files.
pub struct World {
    tmp: TempDir,
}

/// Who runs a command.
#[derive(Clone, Copy)]
pub enum Who<'a> {
    /// The person, in a terminal of their own.
    Terminal,
    /// A session with nobody there.
    Alone(&'a str),
    /// A session nothing says that about.
    Unsaid(&'a str),
    /// A session a person uses.
    Attended(&'a str),
}

pub struct Said {
    pub code: i32,
    pub out: String,
    pub err: String,
}

impl From<Output> for Said {
    fn from(o: Output) -> Said {
        Said {
            code: o.status.code().expect("an exit code"),
            out: String::from_utf8(o.stdout).unwrap(),
            err: String::from_utf8(o.stderr).unwrap(),
        }
    }
}

impl Said {
    pub fn all(&self) -> String {
        format!("{}|{}|{}", self.code, self.out, self.err)
    }
}

impl World {
    pub fn new() -> World {
        let w = World {
            tmp: TempDir::new(),
        };
        for dir in ["home/.config/shirabe", "repo/.git", "bin", "koto"] {
            fs::create_dir_all(w.at(dir)).unwrap();
        }
        w.write("bin/koto", KOTO);
        fs::set_permissions(w.at("bin/koto"), fs::Permissions::from_mode(0o755)).unwrap();
        w.write(
            "plugin/.claude-plugin/plugin.json",
            r#"{"version":"1.2.3"}"#,
        );
        w.write("plugin/scripts/a.sh", "echo a\n");
        w
    }

    pub fn at(&self, below: &str) -> PathBuf {
        self.tmp.path().join(below)
    }

    pub fn write(&self, below: &str, content: &str) {
        let path = self.at(below);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, content).unwrap();
    }

    pub fn setting(&self, content: &str) {
        self.write("home/.config/shirabe/fault-reports", content);
    }

    pub fn command(&self, who: Who, args: &[&str]) -> Command {
        let mut c = Command::new(env!("CARGO_BIN_EXE_shirabe"));
        c.arg("fault-report").args(args);
        c.arg("--plugin").arg(self.at("plugin"));
        let path = std::env::var("PATH").unwrap();
        c.env_clear()
            .env("PATH", format!("{}:{path}", self.at("bin").display()))
            .env("HOME", self.at("home"))
            .env("XDG_STATE_HOME", self.at("state"))
            .env("KOTO_ANSWERS", self.at("koto"))
            .current_dir(self.at("repo"));
        match who {
            Who::Terminal => {}
            Who::Alone(id) => {
                c.env("CLAUDE_CODE_SESSION_ID", id);
                c.env("CLAUDE_CODE_SESSION_ATTENDED", "0");
            }
            Who::Unsaid(id) => {
                c.env("CLAUDE_CODE_SESSION_ID", id);
            }
            Who::Attended(id) => {
                c.env("CLAUDE_CODE_SESSION_ID", id);
                c.env("CLAUDE_CODE_SESSION_ATTENDED", "1");
            }
        }
        c
    }

    pub fn run_with(&self, who: Who, args: &[&str], stdin: &str) -> Said {
        run(&mut self.command(who, args), stdin)
    }

    pub fn run(&self, who: Who, args: &[&str]) -> Said {
        self.run_with(who, args, "")
    }

    pub fn store(&self) -> Store {
        Store::new(self.at("state/shirabe/reports"))
    }

    /// Keep an entry, as a later version's report would lie there.
    pub fn keep(&self, place: Place, origin: Origin, private: Option<Private>) -> String {
        let text = Text::new(&format!("title {MARKER}"), "the body").unwrap();
        let mut record = Record::new(origin, text, 1_700_000_000);
        record.private = private;
        let held = self.store().open_or_create().unwrap();
        held.add(place, record, &[]).unwrap()
    }

    pub fn place(&self, id: &str) -> Option<Place> {
        let held = self.store().open().unwrap()?;
        held.get(id).unwrap().map(|(place, _)| place)
    }

    pub fn note(&self, who: Who, args: &[&str], text: &str) -> String {
        let mut all = vec!["note"];
        all.extend(args);
        let said = self.run_with(who, &all, text);
        assert_eq!(said.code, 0, "{}", said.all());
        id_in(&said.out)
    }
}

pub fn run(c: &mut Command, stdin: &str) -> Said {
    use std::io::Write;
    let mut child = c
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    // A command that refuses before it reads closes its end.
    let _ = child.stdin.take().unwrap().write_all(stdin.as_bytes());
    child.wait_with_output().unwrap().into()
}

pub fn id_in(text: &str) -> String {
    text.split(|c: char| !c.is_ascii_alphanumeric())
        .find(|w| w.len() == 16 && w.bytes().all(|b| b.is_ascii_hexdigit()))
        .unwrap_or_else(|| panic!("no id in {text:?}"))
        .to_string()
}
