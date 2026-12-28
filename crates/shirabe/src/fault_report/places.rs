//! Where a detail of a report can come from: the folders a session worked in,
//! the repositories they're in, and the harness's record of the session.
//!
//! What isn't there is no source. Whatever is there and can't be read is an
//! error, never an empty source.

use std::collections::BTreeSet;
use std::io::{self, BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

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
            let read = || -> io::Result<BTreeSet<PathBuf>> {
                let (Some(home), Some(id)) = (of, id) else {
                    return Err(io::Error::other("no session"));
                };
                let folders = worked_in(&Record::find(&home, &id, by)?, by)?;
                for folder in &folders {
                    check_folder(folder)?;
                }
                Ok(folders)
            };
            let _ = tx.send(read());
        });
        match rx.recv_timeout(limit + Duration::from_millis(100)) {
            Ok(Ok(folders)) => all.extend(folders),
            _ => missing.push(FOLDERS),
        }
        Places {
            folders: all.into_iter().collect(),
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

/// Every folder an entry of the record was written in.
fn worked_in(record: &Record, by: Instant) -> io::Result<BTreeSet<PathBuf>> {
    #[derive(Deserialize)]
    struct At {
        cwd: Option<String>,
    }
    let mut folders = BTreeSet::new();
    for path in record.mains.iter().chain(&record.helpers) {
        let mut file = BufReader::with_capacity(1 << 16, std::fs::File::open(path)?);
        let mut line = Vec::new();
        while file.read_until(b'\n', &mut line)? > 0 {
            in_time(by)?;
            // A torn line is the last one, or none of the harness's.
            if let Ok(At { cwd: Some(cwd) }) = serde_json::from_slice(&line) {
                if !cwd.is_empty() && !folders.contains(Path::new(&cwd)) {
                    folders.insert(PathBuf::from(cwd));
                }
            }
            line.clear();
        }
    }
    Ok(folders)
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
