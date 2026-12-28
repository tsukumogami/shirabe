//! Where a detail of a report can come from: the folders a session worked in,
//! the repositories they're in, and the harness's record of the session.
//!
//! Whatever is there and can't be read is an error, never an empty source. So
//! is what the record tells of and isn't there any more, a record that tells
//! of no folder, and a session without an id. Only a place nothing tells of is
//! no source.

use std::collections::BTreeSet;
use std::io::{self, BufRead, BufReader};
use std::path::{Component, Path, PathBuf};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

use regex::Regex;
use serde::Deserialize;
use serde_json::Value;

/// What's missing when the session's folders aren't all known or there.
const FOLDERS: &str = "a folder this session worked in";

/// The places a text is checked against.
#[derive(Clone, Default)]
pub struct Places {
    /// The folders the session and its helpers worked in, with the one the
    /// check runs in.
    pub folders: Vec<PathBuf>,
    /// The repositories its calls reached by a full path, whether or not it
    /// worked in them. Only their names count: what was shown of their files
    /// is in the record.
    pub reached: Vec<PathBuf>,
    /// How many of the folders the calls name aren't there any more.
    pub gone: usize,
    /// What couldn't be found out about them.
    pub missing: Vec<&'static str>,
    /// The home the harness keeps its records under.
    pub home: Option<PathBuf>,
    /// The harness's id of the session. Without one there's no record to look
    /// into, and it's missing.
    pub session: Option<String>,
    /// When the report was started, as [`crate::question_guard::parse_timestamp`]
    /// counts. The words of the session and its helpers since then aren't
    /// compared.
    pub since: Option<i64>,
    /// The report's folder.
    pub folder: Option<PathBuf>,
    /// The checked file, when it's one of its own.
    pub file: Option<PathBuf>,
}

impl Places {
    /// The places of the session `session` as its record tells them now, for a
    /// check that runs in `cwd`.
    pub fn of_session(
        cwd: &Path,
        home: Option<PathBuf>,
        session: Option<String>,
        limit: Duration,
    ) -> Places {
        let by = Instant::now() + limit;
        let mut all = BTreeSet::from([cwd.to_path_buf()]);
        let mut missing = Vec::new();
        // On a thread of its own: a file of a network that's gone can hold a
        // read for ever.
        let (tx, rx) = std::sync::mpsc::channel();
        let (of, id) = (home.clone(), session.clone());
        std::thread::spawn(move || {
            let read = || -> io::Result<(BTreeSet<PathBuf>, Reached)> {
                let (Some(home), Some(id)) = (of, id) else {
                    return Err(io::Error::other("no session"));
                };
                let (folders, named) = worked_in(&Record::find(&home, &id, by)?, &home, by)?;
                let mut all = BTreeSet::new();
                for folder in folders {
                    check_folder(&folder)?;
                    all.extend(through_links(folder)?);
                }
                let mut reached = Reached::default();
                for path in &named {
                    in_time(by)?;
                    reached.add(path)?;
                }
                Ok((all, reached))
            };
            let _ = tx.send(read());
        });
        let mut reached = Reached::default();
        match rx.recv_timeout(limit + Duration::from_millis(100)) {
            Ok(Ok((folders, others))) => {
                all.extend(folders);
                reached = others;
            }
            _ => missing.push(FOLDERS),
        }
        Places {
            folders: all.into_iter().collect(),
            reached: reached.repositories.into_iter().collect(),
            gone: reached.gone.len(),
            missing,
            home,
            session,
            ..Places::default()
        }
    }

    /// The work trees the folders are in, none of them twice.
    pub fn repositories(&self) -> Vec<PathBuf> {
        let all: BTreeSet<PathBuf> = self
            .folders
            .iter()
            .filter_map(|f| super::settings::Repo::root_of(f))
            .collect();
        all.into_iter().collect()
    }
}

/// What the full paths in a session's calls lead to.
#[derive(Default)]
struct Reached {
    repositories: BTreeSet<PathBuf>,
    gone: BTreeSet<PathBuf>,
}

impl Reached {
    fn add(&mut self, named: &Named) -> io::Result<()> {
        // What `..` leads to is up to the links before it.
        let path = if named.path.components().any(|c| c == Component::ParentDir) {
            named
                .path
                .canonicalize()
                .unwrap_or_else(|_| named.path.clone())
        } else {
            named.path.clone()
        };
        let folder = match there(&path)? {
            Some(m) if m.is_dir() => path.as_path(),
            None if !named.file => path.as_path(),
            _ => path.parent().unwrap_or(&path),
        };
        // The repository can be there when a folder in it isn't.
        let mut nearest = folder;
        while !there(nearest)?.is_some_and(|m| m.is_dir()) {
            self.gone.insert(folder.to_path_buf());
            let Some(above) = nearest.parent() else {
                return Ok(());
            };
            nearest = above;
        }
        check_folder(nearest)?;
        for folder in through_links(nearest.to_path_buf())? {
            self.repositories.extend(super::names::root_of(&folder));
        }
        Ok(())
    }
}

/// `folder`, and the one it leads to when that's in another repository.
fn through_links(folder: PathBuf) -> io::Result<Vec<PathBuf>> {
    let real = folder.canonicalize()?;
    let root = super::names::root_of(&folder).and_then(|r| r.canonicalize().ok());
    Ok(if root == super::names::root_of(&real) {
        vec![folder]
    } else {
        vec![folder, real]
    })
}

/// As [`stat`], for a path that somebody wrote: one that no file can have
/// leads to nothing, and so does a link that leads nowhere.
fn there(path: &Path) -> io::Result<Option<std::fs::Metadata>> {
    match stat(path) {
        Err(e)
            if matches!(
                e.kind(),
                io::ErrorKind::NotFound
                    | io::ErrorKind::InvalidInput
                    | io::ErrorKind::InvalidFilename
            ) =>
        {
            Ok(None)
        }
        other => other,
    }
}

/// A full path in a call, and whether it's that of a file.
#[derive(PartialEq, Eq, PartialOrd, Ord)]
struct Named {
    path: PathBuf,
    file: bool,
}

/// Add the full paths in the calls of one entry: those the file tools were
/// given, and in a command those after `cd` and `git -C`. Nothing is run, and
/// only a `~` at the start is filled in: a path with a variable in it isn't
/// one written out in full.
fn in_calls(entry: &Value, home: &Path, all: &mut BTreeSet<Named>) {
    let input = match entry {
        Value::Array(parts) => return parts.iter().for_each(|p| in_calls(p, home, all)),
        Value::Object(o) if o.get("type").is_some_and(|t| t == "tool_use") => o.get("input"),
        Value::Object(o) => return o.values().for_each(|p| in_calls(p, home, all)),
        _ => return,
    };
    let full = |path: &str| match path.strip_prefix("~/") {
        None if path == "~" => Some(home.to_path_buf()),
        Some(rest) => Some(home.join(rest.trim_start_matches('/'))),
        None => path.starts_with('/').then(|| PathBuf::from(path)),
    };
    let text = |key: &str| input.and_then(|i| i.get(key)).and_then(Value::as_str);
    for key in ["file_path", "notebook_path", "path"] {
        if let Some(path) = text(key).and_then(full) {
            all.insert(Named {
                path,
                file: key != "path",
            });
        }
    }
    static GOES: OnceLock<Regex> = OnceLock::new();
    let goes = GOES.get_or_init(|| {
        let before = r#"(?:^|[\s;&|(){}`"'])"#;
        let git = r"git\s+(?:-c\s+\S+\s+|--?[a-zA-Z][^\s]*\s+)*?-C";
        let word = r#"((?:"[^"]*"|'[^']*'|\\.|[^\s;&|()<>`"'\\])+)"#;
        Regex::new(&format!(
            r"{before}(?:(?:cd|pushd)(?:\s+-[-LP]+)?|{git})\s+{word}"
        ))
        .expect("a pattern of this file")
    });
    let command = text("command").unwrap_or("");
    for found in goes.captures_iter(command) {
        let mut path = String::new();
        let mut chars = found[1].chars();
        while let Some(c) = chars.next() {
            match c {
                '"' | '\'' => {}
                '\\' => path.extend(chars.next()),
                c => path.push(c),
            }
        }
        if path.contains(['$', '`', '*', '?']) {
            continue;
        }
        if let Some(path) = full(&path) {
            all.insert(Named { path, file: false });
        }
    }
}

/// Whether `folder` is there and can be read, up to the repository it's in.
fn check_folder(folder: &Path) -> io::Result<()> {
    std::fs::read_dir(folder)?;
    for above in folder.ancestors() {
        if stat(&above.join(".git"))?.is_some() {
            break;
        }
    }
    Ok(())
}

/// What `path` leads to, or `None` when nothing is there. A link that leads
/// nowhere is an error.
pub(super) fn stat(path: &Path) -> io::Result<Option<std::fs::Metadata>> {
    match path.symlink_metadata() {
        Ok(_) => path.metadata().map(Some),
        // A file stands where a folder on the way would.
        Err(e)
            if matches!(
                e.kind(),
                io::ErrorKind::NotFound | io::ErrorKind::NotADirectory
            ) =>
        {
            Ok(None)
        }
        Err(e) => Err(e),
    }
}

pub(super) fn in_time(by: Instant) -> io::Result<()> {
    if Instant::now() < by {
        Ok(())
    } else {
        Err(io::ErrorKind::TimedOut.into())
    }
}

/// The files the harness keeps of one session: `<id>.jsonl` in the folder of a
/// project, or of more than one, and beside each a folder `<id>`. In that one,
/// `subagents/` has a record `agent-<id>.jsonl` of every helper, and
/// `tool-results/` the results that were too long for the record.
pub(super) struct Record {
    /// The session's own, one JSON object a line.
    pub mains: Vec<PathBuf>,
    /// The helpers', in the same form.
    pub helpers: Vec<PathBuf>,
    /// Whatever else stands beside them.
    pub others: Vec<PathBuf>,
}

impl Record {
    pub fn find(home: &Path, session: &str, by: Instant) -> io::Result<Record> {
        let mut found = Record {
            mains: Vec::new(),
            helpers: Vec::new(),
            others: Vec::new(),
        };
        for project in std::fs::read_dir(home.join(".claude/projects"))? {
            let project = project?.path();
            let main = project.join(format!("{session}.jsonl"));
            match stat(&main)? {
                None => {}
                Some(m) if m.is_file() => found.mains.push(main),
                // A pipe would hold the read for ever.
                Some(_) => return Err(io::Error::other("no file")),
            }
            let folder = project.join(session);
            if stat(&folder)?.is_none() {
                continue;
            }
            let mut beside = Vec::new();
            below(&folder, Links::Followed, by, &mut beside)?;
            for path in beside {
                if is_record(&path)? {
                    found.helpers.push(path);
                } else {
                    found.others.push(path);
                }
            }
        }
        if found.mains.is_empty() {
            return Err(io::Error::other("no record"));
        }
        Ok(found)
    }
}

/// The folder of the results that were too long for the record.
pub(super) const RESULTS: &str = "tool-results";

/// Whether a file beside a record is one too. A result can have any form, that
/// of a record included.
fn is_record(path: &Path) -> io::Result<bool> {
    let result = path
        .parent()
        .and_then(Path::file_name)
        .is_some_and(|n| n == RESULTS);
    if result {
        return Ok(false);
    }
    if path.extension().is_some_and(|e| e == "jsonl") {
        return Ok(true);
    }
    let mut first = Vec::new();
    BufReader::new(std::fs::File::open(path)?).read_until(b'\n', &mut first)?;
    Ok(first.ends_with(b"\n")
        && serde_json::from_slice::<Value>(&first).is_ok_and(|v| v.get("type").is_some()))
}

/// The folder in a line that isn't whole. Without an end the line is the last
/// one, which the harness may still be writing.
fn in_torn(line: &[u8]) -> io::Result<Option<String>> {
    const KEY: &str = "\"cwd\":";
    let text = String::from_utf8_lossy(line);
    let Some(at) = text.find(KEY) else {
        return Ok(None);
    };
    let value = text[at + KEY.len()..].trim_start();
    match serde_json::Deserializer::from_str(value).into_iter().next() {
        Some(Ok(Value::String(cwd))) => Ok(Some(cwd)),
        _ if line.ends_with(b"\n") => Err(io::Error::other("a torn folder")),
        _ => Ok(None),
    }
}

/// Every folder an entry of the record was written in, and the full paths in
/// the calls.
fn worked_in(
    record: &Record,
    home: &Path,
    by: Instant,
) -> io::Result<(BTreeSet<PathBuf>, BTreeSet<Named>)> {
    #[derive(Deserialize)]
    struct At {
        cwd: Option<String>,
    }
    static CALL: OnceLock<regex::bytes::Regex> = OnceLock::new();
    let call = || regex::bytes::Regex::new("\"tool_use\"").expect("a pattern of this file");
    let mut folders = BTreeSet::new();
    let mut named = BTreeSet::new();
    for path in record.mains.iter().chain(&record.helpers) {
        let mut file = BufReader::with_capacity(1 << 16, std::fs::File::open(path)?);
        let mut line = Vec::new();
        while file.read_until(b'\n', &mut line)? > 0 {
            in_time(by)?;
            let cwd = match serde_json::from_slice(&line) {
                Ok(At { cwd }) => cwd,
                Err(_) => in_torn(&line)?,
            };
            if let Some(cwd) = cwd.filter(|c| !c.is_empty()) {
                if !folders.contains(Path::new(&cwd)) {
                    folders.insert(PathBuf::from(cwd));
                }
            }
            // Few lines have a call, and only those are read as a whole.
            if CALL.get_or_init(call).is_match(&line) {
                if let Ok(entry) = serde_json::from_slice(&line) {
                    in_calls(&entry, home, &mut named);
                }
            }
            line.clear();
        }
    }
    if folders.is_empty() {
        // Every record the harness writes has some, so this one has another
        // form than the one known here.
        return Err(io::Error::other("no folder"));
    }
    Ok((folders, named))
}

/// What to do with a link to a folder.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum Links {
    Followed,
    /// It leads to another place.
    Left,
}

/// Add the files at and below `root`, without what git keeps for itself. A
/// file or folder that went away meanwhile is none; one that's closed is an
/// error.
pub(super) fn below(
    root: &Path,
    links: Links,
    by: Instant,
    all: &mut Vec<PathBuf>,
) -> io::Result<()> {
    let mut open = vec![root.to_path_buf()];
    let mut seen = BTreeSet::new();
    while let Some(dir) = open.pop() {
        in_time(by)?;
        if links == Links::Followed && !seen.insert(dir.canonicalize()?) {
            continue;
        }
        let entries = match std::fs::read_dir(&dir) {
            Err(e) if dir != root && e.kind() == io::ErrorKind::NotFound => continue,
            entries => entries?,
        };
        for entry in entries {
            let entry = entry?;
            if entry.file_name() == ".git" {
                continue;
            }
            let path = entry.path();
            let kind = entry.file_type()?;
            if kind.is_dir() {
                open.push(path);
            } else if kind.is_file() {
                all.push(path);
            } else if kind.is_symlink() {
                match path.metadata() {
                    Ok(m) if m.is_dir() && links == Links::Followed => open.push(path),
                    Ok(m) if m.is_file() => all.push(path),
                    Ok(_) => {}
                    // A link in a work tree may well lead nowhere.
                    Err(e) if links == Links::Left && e.kind() == io::ErrorKind::NotFound => {}
                    Err(e) => return Err(e),
                }
            }
        }
    }
    Ok(())
}
