//! Whose setting applies.
//!
//! Three places say *never*, *ask* or *always*: the person's own file, a
//! repository's CLAUDE.md and a written task. The strictest of them counts,
//! so *always* from a repository or a task changes nothing. A value that
//! can't be read or isn't one of the three words counts as *ask* when a report
//! is written. For a held report that is to be sent, a repository's counts
//! like *never*, and [`Repo::restriction_when_sending`] says which case it is.
//!
//! No environment variable is a setting. `HOME` alone says where the person's
//! file is.

use std::fs::File;
use std::io::{ErrorKind, Read};
use std::path::{Path, PathBuf};

/// The setting, from strict to free.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Value {
    Never,
    Ask,
    Always,
}

impl Value {
    fn parse(word: &str) -> Option<Value> {
        [Value::Never, Value::Ask, Value::Always]
            .into_iter()
            .find(|v| word.eq_ignore_ascii_case(v.as_str()))
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Value::Never => "never",
            Value::Ask => "ask",
            Value::Always => "always",
        }
    }
}

/// The most a settings file or a CLAUDE.md may hold.
const MAX_BYTES: u64 = 1024 * 1024;

enum Contents {
    Text(String),
    Missing,
    Unreadable,
}

/// Read a file a person keeps, which may be a link they made. The open waits
/// on nothing, and only a regular file is read.
fn read(path: &Path) -> Contents {
    use rustix::fs::{open, Mode, OFlags};
    let flags = OFlags::RDONLY | OFlags::NONBLOCK | OFlags::NOCTTY | OFlags::CLOEXEC;
    let file = match open(path, flags, Mode::empty()) {
        Ok(fd) => File::from(fd),
        // A link that leads nowhere is there and can't be read.
        Err(rustix::io::Errno::NOENT) if path.symlink_metadata().is_err() => {
            return Contents::Missing
        }
        Err(_) => return Contents::Unreadable,
    };
    if !file
        .metadata()
        .is_ok_and(|m| m.is_file() && m.len() <= MAX_BYTES)
    {
        return Contents::Unreadable;
    }
    let mut bytes = Vec::new();
    match file.take(MAX_BYTES + 1).read_to_end(&mut bytes) {
        Ok(n) if n as u64 <= MAX_BYTES => {
            let text = String::from_utf8_lossy(&bytes);
            // In another encoding it would seem to name nothing.
            if text.contains('\0') {
                return Contents::Unreadable;
            }
            // Some editors put a byte-order mark in front.
            Contents::Text(text.trim_start_matches('\u{feff}').to_string())
        }
        _ => Contents::Unreadable,
    }
}

/// The text of a regular file of at most a megabyte; of nothing else, so that
/// neither a named pipe nor a device keeps a command waiting.
pub(super) fn text_of(path: &Path) -> Option<String> {
    match read(path) {
        Contents::Text(text) => Some(text),
        Contents::Missing | Contents::Unreadable => None,
    }
}

// ---------------------------------------------------------------------------
// The person's file

/// What the person's file says for `reports`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Named {
    Set(Value),
    Missing,
    Misspelled,
    Unreadable,
}

/// Whom the person's file names to decide in their place.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Delegate {
    Nobody,
    /// A koto session, by its name.
    Named(String),
    /// Somebody may be meant, and the file doesn't say clearly who: it can't
    /// be read, its line has another form or stands there twice, or there is
    /// none and a line has a name nobody knows.
    Unclear,
}

/// The person's own settings.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Person {
    pub reports: Named,
    pub delegate: Delegate,
}

impl Person {
    /// The person's file: `$HOME/.config/shirabe/fault-reports`.
    pub fn path(home: &Path) -> PathBuf {
        home.join(".config/shirabe/fault-reports")
    }

    /// Lines of `name = value`; an empty line and one starting with `#` say
    /// nothing. A name given twice says nothing that can be relied on, and
    /// neither does a missing one beside a line that has neither name.
    pub fn read(home: &Path) -> Person {
        let text = match read(&Person::path(home)) {
            Contents::Text(t) => t,
            other => {
                let (reports, delegate) = match other {
                    Contents::Missing => (Named::Missing, Delegate::Nobody),
                    _ => (Named::Unreadable, Delegate::Unclear),
                };
                return Person { reports, delegate };
            }
        };
        let (mut reports, mut delegate) = (Vec::new(), Vec::new());
        // Whether a line has neither name. It may be a slip in the one that's
        // missing.
        let mut other = false;
        for line in text.lines().map(str::trim) {
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            if let Some(given) = given(line, "reports") {
                reports.push(given);
            } else if let Some(given) = given(line, "delegate") {
                delegate.push(given);
            } else {
                other = true;
            }
        }
        let reports = match reports.as_slice() {
            [] if !other => Named::Missing,
            [Some(one)] => Value::parse(one).map_or(Named::Misspelled, Named::Set),
            _ => Named::Misspelled,
        };
        let delegate = match delegate.as_slice() {
            [] if !other => Delegate::Nobody,
            [Some(one)] if session_name_ok(one) => Delegate::Named(one.to_string()),
            _ => Delegate::Unclear,
        };
        Person { reports, delegate }
    }

    pub fn value(&self) -> Value {
        match self.reports {
            Named::Set(v) => v,
            Named::Missing | Named::Misspelled | Named::Unreadable => Value::Ask,
        }
    }
}

/// What `line` gives for `name`, or `None` when it has another name. Any line
/// that starts with the word is meant for it, `reports: x` too, which then has
/// no value that can be read. One whose word goes on has another name.
fn given<'a>(line: &'a str, name: &str) -> Option<Option<&'a str>> {
    let goes_on = |c: char| c.is_ascii_alphanumeric() || matches!(c, '_' | '-');
    let start = line.get(..name.len())?;
    if !start.eq_ignore_ascii_case(name) || line[name.len()..].starts_with(goes_on) {
        return None;
    }
    let value = line[name.len()..].trim_start().strip_prefix('=');
    Some(value.map(str::trim))
}

/// Whether `s` has the shape of a koto session's name.
pub fn session_name_ok(s: &str) -> bool {
    s.len() <= 200
        && s.starts_with(|c: char| c.is_ascii_alphanumeric())
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

// ---------------------------------------------------------------------------
// A repository

/// What a repository says.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Repo {
    Set(Value),
    /// Its CLAUDE.md has no `## Fault Reports:` header.
    NoHeader,
    /// It has no CLAUDE.md, or the run isn't in a repository at all.
    NoFile,
    /// There is no repository at the path any more.
    Gone,
    /// Its CLAUDE.md is there and can't be read.
    Unreadable,
    /// The header holds another word, none, or stands there twice.
    Misspelled,
}

impl Repo {
    /// What the repository at `root` says, by the `## Fault Reports:` header
    /// of the CLAUDE.md there.
    pub fn read(root: &Path) -> Repo {
        match root.join(".git").symlink_metadata() {
            Ok(_) => {}
            Err(e) if matches!(e.kind(), ErrorKind::NotFound | ErrorKind::NotADirectory) => {
                return Repo::Gone
            }
            Err(_) => return Repo::Unreadable,
        }
        match read(&root.join("CLAUDE.md")) {
            Contents::Missing => Repo::NoFile,
            Contents::Unreadable => Repo::Unreadable,
            Contents::Text(t) => match headers(&t, "fault reports").as_slice() {
                [] => Repo::NoHeader,
                [one] => Value::parse(one).map_or(Repo::Misspelled, Repo::Set),
                _ => Repo::Misspelled,
            },
        }
    }

    /// The repository that holds `dir`: the nearest folder at or above it with
    /// a `.git`.
    pub fn root_of(dir: &Path) -> Option<PathBuf> {
        dir.ancestors()
            .find(|d| d.join(".git").symlink_metadata().is_ok())
            .map(Path::to_path_buf)
    }

    /// Its value for a report that is being written, or `None` when it
    /// restricts nothing.
    pub fn when_writing(self) -> Option<Value> {
        match self {
            Repo::Set(v) => Some(v),
            Repo::NoHeader | Repo::NoFile => None,
            Repo::Gone | Repo::Unreadable | Repo::Misspelled => Some(Value::Ask),
        }
    }

    /// Its value for a held report that is to be sent.
    pub fn when_sending(self) -> Option<Value> {
        match self {
            Repo::Gone | Repo::Unreadable | Repo::Misspelled => Some(Value::Never),
            other => other.when_writing(),
        }
    }

    /// The line a person is shown before a held report is sent although this
    /// repository says *never* or counts as if it did.
    pub fn restriction_when_sending(self) -> Option<&'static str> {
        match self {
            Repo::Set(Value::Never) => Some("the repository says never"),
            Repo::Gone => Some("the repository is gone, so its value can't be read"),
            Repo::Unreadable => Some("the repository's CLAUDE.md can't be read"),
            Repo::Misspelled => Some("the repository's value isn't one of never, ask and always"),
            Repo::Set(_) | Repo::NoHeader | Repo::NoFile => None,
        }
    }
}

/// The values of every `## <name>: <value>` line of a CLAUDE.md outside its
/// fenced blocks, by the rules of scripts/lib/claude-md-header.sh. `name` is
/// in lower case.
fn headers(text: &str, name: &str) -> Vec<String> {
    const BLANK: [char; 2] = [' ', '\t'];
    let mut out = Vec::new();
    let mut fence: Option<&str> = None;
    for line in text.split('\n') {
        let line = line.strip_suffix('\r').unwrap_or(line);
        let indent = line.bytes().take(3).take_while(|b| *b == b' ').count();
        let line = &line[indent..];
        if let Some(open) = fence {
            if let Some(rest) = line.strip_prefix(open) {
                let rest = rest.trim_start_matches(&open[..1]);
                if rest.trim_matches(BLANK).is_empty() {
                    fence = None;
                }
            }
            continue;
        }
        if line.starts_with("```") || line.starts_with("~~~") {
            let len = line.len() - line.trim_start_matches(&line[..1]).len();
            fence = Some(&line[..len]);
            continue;
        }
        let Some((n, value)) = line.strip_prefix("## ").and_then(|h| h.split_once(':')) else {
            continue;
        };
        if n.trim_end_matches(BLANK).to_ascii_lowercase() == name {
            out.push(value.trim_matches(BLANK).to_string());
        }
    }
    out
}

// ---------------------------------------------------------------------------
// A written task, and all three together

/// What the task the session works on says, from `--task`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Task {
    Set(Value),
    /// There is no written task, or it names no value.
    None,
    /// Another word, or one that can't be read.
    Misspelled,
}

impl Task {
    pub fn parse(word: &std::ffi::OsStr) -> Task {
        match word.to_str() {
            Some("none") => Task::None,
            Some(w) => Value::parse(w).map_or(Task::Misspelled, Task::Set),
            None => Task::Misspelled,
        }
    }

    pub fn value(self) -> Option<Value> {
        match self {
            Task::Set(v) => Some(v),
            Task::None => None,
            Task::Misspelled => Some(Value::Ask),
        }
    }
}

/// The value that applies to a report being written.
pub fn when_writing(person: &Person, repo: Repo, task: Task) -> Value {
    [repo.when_writing(), task.value()]
        .into_iter()
        .flatten()
        .fold(person.value(), Ord::min)
}
