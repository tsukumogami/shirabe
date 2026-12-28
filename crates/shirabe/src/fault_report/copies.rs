//! Copied lines: whether a line of a text stands in a file of the repository
//! or in the harness's record of the session and its helpers.
//!
//! White space is folded, and list marks, quote marks and back quotes at a
//! line's ends are taken off. A line of the text is refused when it holds a
//! compared line of [`LEAST`] characters or more, or stands inside one with as
//! many of its own. What shirabe publishes itself is allowed.
//!
//! From the record two things are left out: calls that only run
//! `fault-report.sh` or read or write a file of the report itself, with their
//! results, and what the session and its helpers wrote themselves since the
//! report was started, also where the harness repeats it. Whatever this module
//! doesn't know, a new kind of entry above all, is compared.
//!
//! A source that can't be read, or not in time, is named as missing.

use std::cell::RefCell;
use std::collections::{BTreeSet, HashMap, HashSet};
use std::io::{self, BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{mpsc, Mutex};
use std::time::{Duration, Instant};

use regex::Regex;
use serde_json::Value;

use super::check::{Draft, Finding, Published, Rule};
use super::hidden_character;
use crate::question_guard::parse_timestamp;

/// The shortest line that counts as copied, in characters.
pub const LEAST: usize = 20;

const IN_FILE: &str = "a line that stands in a file of the repository or of the report's folder";
const IN_RECORD: &str = "a line that stands in the record of this session or its helpers";

/// What's missing when a source couldn't be read to its end.
const FILES: &str = "the repository's files";
const RECORD: &str = "the session's record";
const PUBLISHED: &str = "shirabe's published files";

/// Where a copied line can come from.
#[derive(Clone, Default)]
pub struct Places {
    /// The work tree, or `None` outside a repository.
    pub repository: Option<PathBuf>,
    /// The home the harness keeps its records under.
    pub home: Option<PathBuf>,
    /// The harness's id of the session. Without one there's no record to look
    /// into, and it's missing.
    pub session: Option<String>,
    /// When the report was started, as [`parse_timestamp`] counts. The words of
    /// the session and its helpers since then aren't compared.
    pub since: Option<i64>,
    /// The report's folder.
    pub folder: Option<PathBuf>,
    /// The checked file, when it's one of its own.
    pub file: Option<PathBuf>,
}

/// What [`copies`] found, and the sources it couldn't read.
pub struct Copies {
    pub found: Vec<Finding>,
    pub missing: Vec<&'static str>,
}

/// Look for the lines of `draft` in `places`, for `limit` at most.
pub fn copies(draft: &Draft, published: &Published, places: &Places, limit: Duration) -> Copies {
    let by = Instant::now() + limit;
    let lines = published.free_lines(draft);
    let numbers: Vec<usize> = lines.iter().map(|(no, _)| *no).collect();
    let mut missing = Vec::new();
    let Some(wanted) = Wanted::new(lines.iter().map(|(_, text)| *text)) else {
        return Copies {
            found: Vec::new(),
            missing: vec![FILES, RECORD],
        };
    };
    // On threads of their own, never joined past the limit: a file of a
    // network that's gone can hold a read for ever.
    let (tx, rx) = mpsc::channel();
    type Source = fn(&Search) -> io::Result<()>;
    let sources = [
        (FILES, IN_FILE, files as Source),
        (RECORD, IN_RECORD, record as Source),
    ];
    for (label, what, source) in sources {
        let search = Search {
            wanted: wanted.clone(),
            places: places.clone(),
            plugin: published.root().to_path_buf(),
            hits: Mutex::default(),
            by,
        };
        let tx = tx.clone();
        std::thread::spawn(move || {
            let done = source(&search);
            let hits = search.hits.into_inner().unwrap_or_default();
            let _ = tx.send((label, what, done.is_ok(), hits));
        });
    }
    drop(tx);
    let mut hits: HashMap<(usize, String), &'static str> = HashMap::new();
    let mut open: Vec<&'static str> = vec![FILES, RECORD];
    while !open.is_empty() {
        let left = by.saturating_duration_since(Instant::now()) + Duration::from_millis(500);
        let Ok((label, what, whole, some)) = rx.recv_timeout(left) else {
            break;
        };
        open.retain(|l| *l != label);
        if !whole {
            missing.push(label);
        }
        for hit in some {
            hits.entry(hit).or_insert(what);
        }
    }
    missing.extend(open);

    let shared: BTreeSet<&str> = hits.keys().map(|(_, text)| text.as_str()).collect();
    let ours = match ours(published, &shared) {
        Ok(ours) => ours,
        Err(_) => {
            missing.push(PUBLISHED);
            HashSet::new()
        }
    };
    let mut found: Vec<Finding> = hits
        .iter()
        .filter(|((_, text), _)| !ours.contains(text.as_str()))
        .map(|((at, _), what)| Finding {
            rule: Rule::Copies,
            line: numbers[*at],
            what,
        })
        .collect();
    found.sort();
    // One finding a line says enough.
    found.dedup_by_key(|f| f.line);
    missing.sort_unstable();
    Copies { found, missing }
}

// ---------------------------------------------------------------------------
// Lines

/// `text` in the form lines are compared in: without the characters that show
/// nothing, the codes that colour a terminal and the marks of code and bold
/// text, with plain quote marks and dashes, each run of white space as one
/// blank, and a line feed at every line's end. Capitals stay; [`Wanted`] looks
/// past them.
fn fold(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    let mut blank = false;
    while let Some(c) = chars.next() {
        match c {
            '\n' | '\r' | '\0' | '\u{b}' | '\u{c}' | '\u{85}' | '\u{2028}' | '\u{2029}' => {
                out.push('\n');
                blank = false;
            }
            '\u{1b}' => match chars.next() {
                Some('[') => while chars.next().is_some_and(|c| !('@'..='~').contains(&c)) {},
                Some(']') => {
                    while let Some(c) = chars.next() {
                        if c == '\u{7}' || (c == '\u{1b}' && chars.next_if_eq(&'\\').is_some()) {
                            break;
                        }
                        // Not closed in its line, so it wasn't such a code.
                        if chars.peek() == Some(&'\n') {
                            break;
                        }
                    }
                }
                _ => {}
            },
            '`' | '*' => {}
            c if c.is_whitespace() => blank = true,
            c if c.is_control() || hidden_character(c) => {}
            c => {
                if blank && !out.is_empty() && !out.ends_with('\n') {
                    out.push(' ');
                }
                blank = false;
                match c {
                    '\u{2018}'..='\u{201b}' | '\u{2032}' => out.push('\''),
                    '\u{201c}'..='\u{201f}' | '\u{2033}' => out.push('"'),
                    '\u{2010}'..='\u{2013}' | '\u{2212}' => out.push('-'),
                    '\u{2014}' | '\u{2015}' => out.push_str("--"),
                    '\u{2026}' => out.push_str("..."),
                    c => out.push(c),
                }
            }
        }
    }
    out
}

/// A folded line without the marks at its ends: a list's mark or number and
/// quote marks. A star that marks a list is gone already.
fn bare(line: &str) -> &str {
    const MARKS: &[char] = &[
        ' ', '"', '\'', '>', '\u{ab}', '\u{bb}', '\u{201a}', '\u{2039}', '\u{203a}',
    ];
    let mut line = line;
    loop {
        let before = line;
        line = line.trim_matches(MARKS);
        for mark in ["- ", "+ ", "\u{2022} "] {
            line = line.strip_prefix(mark).unwrap_or(line);
        }
        let digits = line.bytes().take_while(u8::is_ascii_digit).count();
        if (1..=4).contains(&digits) {
            let rest = &line[digits..];
            if let Some(rest) = rest.strip_prefix(". ").or_else(|| rest.strip_prefix(") ")) {
                line = rest;
            }
        }
        if line == before {
            return line;
        }
    }
}

/// `line` without what a tool puts before the lines it shows: the number of a
/// line, a file's name with it, or the sign of a change.
fn unprefixed(line: &str) -> Option<&str> {
    let line = line.trim_start();
    if let Some(rest) = line.strip_prefix(['+', '-']) {
        return Some(bare(rest));
    }
    let digits = line.bytes().take_while(u8::is_ascii_digit).count();
    if digits > 0 {
        let rest = line[digits..].strip_prefix([' ', ':', '-', '\u{2192}', '|'])?;
        return Some(bare(rest));
    }
    // `file:12:the line`, and `file-12-the line` around a match.
    let (name, rest) = line.split_once(':')?;
    if name.contains(' ') {
        return None;
    }
    let digits = rest.bytes().take_while(u8::is_ascii_digit).count();
    let rest = match digits {
        0 => rest,
        _ => rest[digits..].strip_prefix(':').unwrap_or(rest),
    };
    Some(bare(rest))
}

fn long(text: &str) -> bool {
    text.len() >= LEAST && text.chars().take(LEAST).count() == LEAST
}

/// One line looked for.
#[derive(Clone)]
struct Line {
    /// In small letters.
    small: String,
    /// Without the marks at its ends, when it's long enough to be a copy.
    piece: Option<String>,
}

/// The lines looked for. Capitals don't count, those of ASCII at least. Holds text, so it has no `Debug`.
#[derive(Clone)]
struct Wanted {
    lines: Vec<Line>,
    /// The first [`LEAST`] bytes at every place of every line.
    starts: HashSet<[u8; LEAST]>,
    /// Every line of [`LEAST`] characters or more, without its marks.
    pieces: Option<Regex>,
}

impl Wanted {
    fn new<'a>(lines: impl Iterator<Item = &'a str>) -> Option<Wanted> {
        let lines: Vec<Line> = lines
            .map(fold)
            .map(|l| Line {
                small: l.to_ascii_lowercase(),
                piece: Some(bare(&l)).filter(|p| long(p)).map(str::to_string),
            })
            .collect();
        let starts = lines
            .iter()
            .flat_map(|l| l.small.as_bytes().windows(LEAST))
            .map(|w| w.try_into().expect("a window of that size"))
            .collect();
        let pieces: BTreeSet<String> = lines
            .iter()
            .filter_map(|l| l.piece.as_deref())
            .map(|p| regex::escape(&p.to_ascii_lowercase()))
            .collect();
        let pieces = if pieces.is_empty() {
            None
        } else {
            let all = pieces.into_iter().collect::<Vec<_>>().join("|");
            let limit = 1 << 28;
            Some(
                regex::RegexBuilder::new(&all)
                    .size_limit(limit)
                    .build()
                    .ok()?,
            )
        };
        Some(Wanted {
            lines,
            starts,
            pieces,
        })
    }

    /// Give `hit` every line that shares enough with `text`, and what they
    /// share.
    fn look(&self, text: &str, mut hit: impl FnMut(usize, &str)) {
        if text.len() < LEAST {
            return;
        }
        let text = fold(text);
        for line in text.split('\n').filter(|l| l.len() >= LEAST) {
            for part in [Some(bare(line)), unprefixed(line)].into_iter().flatten() {
                let Some(start) = part.as_bytes().first_chunk::<LEAST>() else {
                    continue;
                };
                if self.starts.contains(&start.to_ascii_lowercase()[..]) && long(part) {
                    let small = part.to_ascii_lowercase();
                    for (at, line) in self.lines.iter().enumerate() {
                        if line.small.contains(&small) {
                            hit(at, part);
                        }
                    }
                }
            }
        }
        let Some(pieces) = &self.pieces else {
            return;
        };
        let text = text.to_ascii_lowercase();
        for m in pieces.find_iter(&text) {
            let start = text[..m.start()].rfind('\n').map_or(0, |i| i + 1);
            let end = text[m.end()..]
                .find('\n')
                .map_or(text.len(), |i| m.end() + i);
            let line = &text[start..end];
            for (at, wanted) in self.lines.iter().enumerate() {
                let Some(piece) = &wanted.piece else {
                    continue;
                };
                if line.contains(&piece.to_ascii_lowercase()) {
                    hit(at, piece);
                }
            }
        }
    }
}

struct Search {
    wanted: Wanted,
    places: Places,
    plugin: PathBuf,
    hits: Mutex<HashSet<(usize, String)>>,
    by: Instant,
}

fn unread(why: &'static str) -> io::Error {
    io::Error::other(why)
}

impl Search {
    fn look(&self, text: &str) {
        self.wanted.look(text, |at, shared| {
            if let Ok(mut hits) = self.hits.lock() {
                hits.insert((at, shared.to_string()));
            }
        });
    }

    fn in_time(&self) -> io::Result<()> {
        if Instant::now() < self.by {
            Ok(())
        } else {
            Err(unread("out of time"))
        }
    }

    /// Look through a file, when it's one of text.
    fn look_file(&self, path: &Path) -> io::Result<()> {
        let mut file = std::fs::File::open(path)?;
        let mut start = Vec::new();
        file.by_ref().take(8000).read_to_end(&mut start)?;
        let wide = start.starts_with(&[0xff, 0xfe]) || start.starts_with(&[0xfe, 0xff]);
        if wide {
            file.read_to_end(&mut start)?;
            let big = start[0] == 0xfe;
            let units: Vec<u16> = start
                .as_chunks::<2>()
                .0
                .iter()
                .map(|p| {
                    if big {
                        u16::from_be_bytes([p[0], p[1]])
                    } else {
                        u16::from_le_bytes([p[0], p[1]])
                    }
                })
                .collect();
            self.look(&String::from_utf16_lossy(&units));
            return Ok(());
        }
        // Git's own test for a file that isn't text.
        if start.contains(&0) {
            return Ok(());
        }
        let mut file = BufReader::with_capacity(1 << 16, io::Cursor::new(start).chain(file));
        let mut block = Vec::new();
        loop {
            self.in_time()?;
            // Whole lines, so that none is cut at a block's end.
            while block.len() < 1 << 20 {
                if file.read_until(b'\n', &mut block)? == 0 {
                    break;
                }
            }
            if block.is_empty() {
                return Ok(());
            }
            self.look(&String::from_utf8_lossy(&block));
            block.clear();
        }
    }

    /// Whether `path` is the checked file or one the workflow keeps for this
    /// report.
    fn of_report(&self, path: &Path) -> bool {
        // A file can be gone or not there yet; its folder says where it is.
        let real = path.canonicalize().ok().or_else(|| {
            let folder = path.parent()?.canonicalize().ok()?;
            Some(folder.join(path.file_name()?))
        });
        let Some(real) = real else {
            return false;
        };
        let same = |own: &Path| own == real || own.canonicalize().is_ok_and(|own| own == real);
        if self.places.file.as_deref().is_some_and(same) {
            return true;
        }
        let Some(folder) = &self.places.folder else {
            return false;
        };
        let folder = folder.canonicalize().unwrap_or_else(|_| folder.clone());
        real.strip_prefix(&folder).is_ok_and(|below| {
            ["draft.md", "attempt.sh", "report.json"]
                .iter()
                .any(|own| below == Path::new(own))
                || below.starts_with("pack-read")
                || below.starts_with("pack-compare")
        })
    }
}

// ---------------------------------------------------------------------------
// Files

/// Every text file of the work tree, those git ignores too, and those of the
/// report's folder the workflow doesn't know.
fn files(search: &Search) -> io::Result<()> {
    let mut all = Vec::new();
    for (root, needed) in [
        (&search.places.repository, true),
        (&search.places.folder, false),
    ] {
        if let Some(root) = root {
            match below(root, search, &mut all) {
                Err(e) if !needed && e.kind() == io::ErrorKind::NotFound => {}
                done => done?,
            }
        }
    }
    let next = AtomicUsize::new(0);
    let workers = std::thread::available_parallelism().map_or(2, |n| n.get().clamp(1, 4));
    let work = || -> io::Result<()> {
        while let Some(path) = all.get(next.fetch_add(1, Ordering::Relaxed)) {
            search.in_time()?;
            if !search.of_report(path) {
                allow_gone(search.look_file(path))?;
            }
        }
        Ok(())
    };
    std::thread::scope(|scope| {
        let running: Vec<_> = (0..workers).map(|_| scope.spawn(work)).collect();
        // Every one has to come to its end.
        running
            .into_iter()
            .map(|w| w.join().unwrap_or_else(|_| Err(unread("a worker failed"))))
            .collect::<Vec<_>>()
            .into_iter()
            .collect()
    })
}

/// A file that's gone since, or closed to this account and so to its sessions,
/// can't have been copied by them.
fn allow_gone(read: io::Result<()>) -> io::Result<()> {
    match read {
        Err(e)
            if matches!(
                e.kind(),
                io::ErrorKind::NotFound | io::ErrorKind::PermissionDenied
            ) =>
        {
            Ok(())
        }
        other => other,
    }
}

/// Add the files at and below `root`, without what git keeps for itself.
fn below(root: &Path, search: &Search, all: &mut Vec<PathBuf>) -> io::Result<()> {
    let mut open = vec![root.to_path_buf()];
    while let Some(dir) = open.pop() {
        search.in_time()?;
        let entries = match std::fs::read_dir(&dir) {
            Err(e) if dir != root => {
                allow_gone(Err(e))?;
                continue;
            }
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
            } else if kind.is_file() || (kind.is_symlink() && path.is_file()) {
                all.push(path);
            }
        }
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// The record

/// What a call in the record has to do with the report.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Call {
    /// It only runs `fault-report.sh` or reads or writes a file of the report.
    Report,
    /// Its result repeats what the session put in.
    Repeats,
    /// Its result gives back a helper's own words, too.
    Helper,
    /// Its result shows what a file held before, too.
    Writes,
    Other,
}

/// Tools whose result repeats the words they were called with.
const REPEATING: [&str; 6] = [
    "AskUserQuestion",
    "SendMessage",
    "TaskCreate",
    "TaskUpdate",
    "TodoWrite",
    "ExitPlanMode",
];

const HELPERS: [&str; 3] = ["Agent", "Task", "Workflow"];

const WRITING: [&str; 4] = ["Write", "Edit", "MultiEdit", "NotebookEdit"];

/// Attachments that remind the session of the tasks it wrote down.
const REMINDERS: [&str; 3] = ["task_reminder", "todo_reminder", "plan_file_reference"];

/// What the first pass over the record collects. The texts are those the
/// session and its helpers wrote since the start, each one whole.
///
/// They're kept apart by where the harness repeats them. A place is cleared
/// only of the words that were put into it: a line the session quotes from
/// somewhere else has its first place there and has to be found in it.
#[derive(Default)]
struct Known {
    calls: HashMap<String, Call>,
    /// What went into a call, by its id.
    inputs: HashMap<String, Vec<String>>,
    /// What helpers were told.
    briefs: Vec<String>,
    /// What helpers said, and the descriptions of calls.
    answers: Vec<String>,
    /// What went into the list of tasks.
    tasks: Vec<String>,
    /// Summaries made when the session was compacted.
    summaries: Vec<String>,
    /// The files beside the record that hold a call's long result.
    results: HashMap<String, Call>,
    /// Such files by their whole path.
    kept: BTreeSet<PathBuf>,
}

/// One entry of a record, with the time it was written at.
struct Entry<'a> {
    value: &'a Value,
    /// Since the report was started.
    later: bool,
    /// In a helper's record.
    side: bool,
}

/// The session's record, in every place the harness has a copy of it, with
/// everything in the folder beside it, as they are now.
fn record(search: &Search) -> io::Result<()> {
    let places = &search.places;
    let (Some(home), Some(session)) = (&places.home, &places.session) else {
        return Err(unread("no session"));
    };
    let mut mains = Vec::new();
    let mut beside = Vec::new();
    for project in std::fs::read_dir(home.join(".claude/projects"))? {
        let project = project?.path();
        let main = project.join(format!("{session}.jsonl"));
        if main.is_file() {
            mains.push(main);
        }
        let folder = project.join(session);
        if folder.is_dir() {
            below(&folder, search, &mut beside)?;
        }
    }
    if mains.is_empty() {
        return Err(unread("no record"));
    }
    // What's written after this moment belongs to the next look.
    let mut logs: Vec<(PathBuf, u64, bool)> = Vec::new();
    let mut others = Vec::new();
    for path in mains {
        let size = path.metadata()?.len();
        logs.push((path, size, false));
    }
    for path in beside {
        if entries_in(&path)? {
            let size = path.metadata()?.len();
            logs.push((path, size, true));
        } else {
            others.push(path);
        }
    }

    let known = RefCell::new(Known::default());
    for (path, size, side) in &logs {
        let mut whole = 0;
        entries(
            search,
            path,
            *size,
            *side,
            |entry| {
                whole += 1;
                learn(search, entry, &mut known.borrow_mut());
            },
            |_| {},
        )?;
        if whole == 0 && (!side || *size > 0) {
            return Err(unread("a record without an entry"));
        }
    }
    let mut known = known.into_inner();
    let lists = [
        &mut known.briefs,
        &mut known.answers,
        &mut known.tasks,
        &mut known.summaries,
    ];
    for list in lists.into_iter().chain(known.inputs.values_mut()) {
        // The longest first, so that a part doesn't tear a whole one.
        list.sort_by_key(|o| std::cmp::Reverse(o.len()));
        list.dedup();
    }

    for (path, size, side) in &logs {
        entries(
            search,
            path,
            *size,
            *side,
            |entry| compare(search, entry, &known),
            |torn| search.look(&loose(torn)),
        )?;
    }
    for path in &known.kept {
        if !others.contains(path) {
            // The record says that the result is there, so not to find it is
            // an error.
            others.push(path.clone());
        }
    }
    for path in others {
        let name = path.file_name().map(|n| n.to_string_lossy().into_owned());
        match name.and_then(|n| known.results.get(&n)) {
            Some(Call::Report) => {}
            Some(Call::Repeats | Call::Helper) => {
                let bytes = std::fs::read(&path)?;
                without(search, &String::from_utf8_lossy(&bytes), &[&known.answers]);
            }
            _ if path.extension().is_some_and(|e| e == "json") => {
                let bytes = std::fs::read(&path)?;
                match serde_json::from_slice::<Value>(&bytes) {
                    Ok(value) => strings(&value, &mut |s| {
                        without(search, s, &[&known.briefs, &known.answers])
                    }),
                    Err(_) => search.look(&loose(&String::from_utf8_lossy(&bytes))),
                }
            }
            _ => search.look_file(&path)?,
        }
    }
    Ok(())
}

/// Whether a file beside the record holds entries, one JSON object a line.
fn entries_in(path: &Path) -> io::Result<bool> {
    if path.extension().is_some_and(|e| e == "jsonl") {
        return Ok(true);
    }
    let mut first = Vec::new();
    BufReader::new(std::fs::File::open(path)?).read_until(b'\n', &mut first)?;
    Ok(first.ends_with(b"\n")
        && serde_json::from_slice::<Value>(&first).is_ok_and(|v| v.get("type").is_some()))
}

/// Give `each` the entries in the first `size` bytes of `path`, and `torn` the
/// lines that aren't one, as the last can be while the harness writes it.
fn entries(
    search: &Search,
    path: &Path,
    size: u64,
    side: bool,
    mut each: impl FnMut(&Entry),
    mut torn: impl FnMut(&str),
) -> io::Result<()> {
    let mut file = BufReader::new(std::fs::File::open(path)?.take(size));
    let mut line = Vec::new();
    // Some entries have no time; they were written after the one before.
    let mut time = None;
    while file.read_until(b'\n', &mut line)? > 0 {
        search.in_time()?;
        match serde_json::from_slice::<Value>(&line) {
            Ok(value) if value.is_object() => {
                let own = value.get("timestamp").and_then(Value::as_str);
                time = own.and_then(parse_timestamp).or(time);
                let later = matches!((search.places.since, time), (Some(s), Some(t)) if t >= s);
                each(&Entry {
                    value: &value,
                    later,
                    side,
                });
            }
            _ if line.iter().all(u8::is_ascii_whitespace) => {}
            _ => torn(&String::from_utf8_lossy(&line)),
        }
        line.clear();
    }
    Ok(())
}

/// The text of JSON that doesn't parse, with the most common escapes undone.
fn loose(json: &str) -> String {
    json.replace("\\\\", "\u{1}")
        .replace("\\n", "\n")
        .replace("\\r", "\n")
        .replace("\\t", " ")
        .replace("\\\"", "\"")
        .replace('\u{1}', "\\")
}

/// Give `each` every string in `value`, but no name of a key.
fn strings(value: &Value, each: &mut impl FnMut(&str)) {
    match value {
        Value::String(s) => each(s),
        Value::Array(all) => all.iter().for_each(|v| strings(v, each)),
        Value::Object(all) => all.values().for_each(|v| strings(v, each)),
        _ => {}
    }
}

fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value.get(key).and_then(Value::as_str).unwrap_or("")
}

/// The parts of an entry's message; a plain text is one part.
fn blocks(entry: &Value) -> &[Value] {
    match entry.pointer("/message/content") {
        Some(Value::Array(all)) => all,
        Some(one) => std::slice::from_ref(one),
        None => &[],
    }
}

/// Whether the session or a helper wrote the entry itself.
fn written(entry: &Value) -> bool {
    text(entry, "type") == "assistant"
        || entry.pointer("/message/role").and_then(Value::as_str) == Some("assistant")
}

fn learn(search: &Search, entry: &Entry, known: &mut Known) {
    let e = entry.value;
    let cwd = Path::new(text(e, "cwd"));
    if text(e, "type") == "call-started" {
        let call = kind(search, text(e, "name"), &e["input"], cwd);
        known.calls.insert(text(e, "toolUseId").to_string(), call);
        return;
    }
    if written(e) {
        for block in blocks(e) {
            if text(block, "type") == "tool_use" {
                let call = kind(search, text(block, "name"), &block["input"], cwd);
                known.calls.insert(text(block, "id").to_string(), call);
            }
            if entry.later {
                own_words(block, entry.side, known);
            }
        }
        return;
    }
    if entry.later && is_summary(e) {
        for block in blocks(e) {
            strings(block, &mut |s| add(&mut known.summaries, s));
        }
    }
    for block in blocks(e) {
        if text(block, "type") != "tool_result" {
            continue;
        }
        let id = text(block, "tool_use_id");
        let call = known.calls.get(id).copied().unwrap_or(Call::Other);
        if let Some(path) = e.pointer("/toolUseResult/persistedOutputPath") {
            if let Some(path) = path.as_str().filter(|p| !p.is_empty()) {
                known.kept.insert(PathBuf::from(path));
                if let Some(name) = Path::new(path).file_name() {
                    let name = name.to_string_lossy().into_owned();
                    known.results.insert(name, call);
                }
            }
        }
        // Named in the shortened result alone.
        let mut named = |s: &str| {
            for (at, folder) in s.match_indices("tool-results/") {
                let name = s[at + folder.len()..]
                    .split(|c: char| c.is_whitespace() || "/\"'`<>".contains(c))
                    .next()
                    .unwrap_or("");
                known.results.entry(name.to_string()).or_insert(call);
            }
        };
        if call != Call::Other && (call == Call::Report || entry.later) {
            strings(block, &mut named);
        }
    }
}

fn is_summary(entry: &Value) -> bool {
    entry.get("isCompactSummary") == Some(&Value::Bool(true))
}

fn add(list: &mut Vec<String>, words: &str) {
    let words = words.trim();
    if long(words) {
        list.push(words.to_string());
    }
}

/// Note what the session or a helper wrote in `block` by where the harness
/// repeats it.
fn own_words(block: &Value, side: bool, known: &mut Known) {
    if text(block, "type") != "tool_use" {
        if side {
            add(&mut known.answers, text(block, "text"));
        }
        return;
    }
    let input = &block["input"];
    add(&mut known.answers, text(input, "description"));
    let mut all = Vec::new();
    strings(input, &mut |s| add(&mut all, s));
    match text(block, "name") {
        "Agent" | "Task" | "SendMessage" => known.briefs.extend(all.iter().cloned()),
        "TaskCreate" | "TaskUpdate" | "TodoWrite" | "ExitPlanMode" => {
            known.tasks.extend(all.iter().cloned())
        }
        _ => {}
    }
    known.inputs.insert(text(block, "id").to_string(), all);
}

/// Compare what an entry holds.
fn compare(search: &Search, entry: &Entry, known: &Known) {
    let e = entry.value;
    let look = |v: &Value| strings(v, &mut |s| search.look(s));
    let without = |v: &Value, own: &[&[String]]| strings(v, &mut |s| without(search, s, own));
    let call_of = |id: &str| known.calls.get(id).copied().unwrap_or(Call::Other);

    if text(e, "type") == "call-started" {
        if !entry.later && call_of(text(e, "toolUseId")) != Call::Report {
            look(e);
        }
        return;
    }
    if written(e) {
        if !entry.later {
            for block in blocks(e) {
                if call_of(text(block, "id")) != Call::Report {
                    look(block);
                }
            }
        }
        return;
    }
    let mut result = None;
    let mut own: &[String] = &[];
    for block in blocks(e) {
        if text(block, "type") == "tool_result" {
            let id = text(block, "tool_use_id");
            let call = call_of(id);
            let input = known.inputs.get(id).map_or(&[][..], Vec::as_slice);
            match call {
                Call::Report => {}
                Call::Repeats if entry.later => without(block, &[input]),
                Call::Helper if entry.later => without(block, &[input, &known.answers]),
                _ => look(block),
            }
            // An entry has the result of one call. With more of them, nothing
            // says whose the rest of it is.
            (result, own) = match result {
                None => (Some(call), input),
                Some(_) => (Some(Call::Other), &[][..]),
            };
            continue;
        }
        let words = block.as_str().unwrap_or_else(|| text(block, "text"));
        if !entry.later {
            look(block);
        } else if entry.side {
            without(block, &[&known.briefs]);
        } else if words.trim_start().starts_with("<task-") {
            without(block, &[&known.answers]);
        } else {
            // The summary is the session's; what it quotes stands elsewhere.
            without(block, &[&known.summaries]);
        }
    }
    let attachment = e.get("attachment").map_or("", |a| text(a, "type"));
    let own_file = e
        .pointer("/attachment/filename")
        .and_then(Value::as_str)
        .is_some_and(|f| search.of_report(Path::new(f)));
    let Some(all) = e.as_object() else {
        return;
    };
    for (key, value) in all {
        match key.as_str() {
            "message" => {}
            "toolUseResult" => match result {
                Some(Call::Report) => {}
                Some(Call::Repeats) if entry.later => without(value, &[own]),
                Some(Call::Helper) if entry.later => without(value, &[own, &known.answers]),
                Some(Call::Writes) if entry.later => {
                    for (key, value) in value.as_object().into_iter().flatten() {
                        match key.as_str() {
                            "originalFile" => look(value),
                            // Lines with a plus are the session's own.
                            "structuredPatch" => strings(value, &mut |s| {
                                if !s.starts_with('+') {
                                    search.look(s);
                                }
                            }),
                            _ => without(value, &[own]),
                        }
                    }
                }
                _ => look(value),
            },
            "attachment" | "rendered" if own_file => {}
            "attachment" | "rendered" if entry.later && REMINDERS.contains(&attachment) => {
                without(value, &[&known.tasks])
            }
            // A helper's answer can come this way.
            "attachment" | "rendered" | "content" if entry.later => {
                without(value, &[&known.answers])
            }
            _ => look(value),
        }
    }
}

/// Compare `text` without the words of `own`, which were put into the place it
/// comes from.
fn without(search: &Search, text: &str, own: &[&[String]]) {
    // The harness shortens some of them.
    let start = text.trim().trim_end_matches(['\u{2026}', '.']);
    if own.iter().copied().flatten().any(|o| o.contains(start)) {
        return;
    }
    let mut rest = text.to_string();
    for words in own.iter().copied().flatten() {
        if rest.contains(words.as_str()) {
            rest = rest.replace(words.as_str(), "\n");
        }
    }
    search.look(&rest);
}

fn kind(search: &Search, tool: &str, input: &Value, cwd: &Path) -> Call {
    let path = ["file_path", "notebook_path"]
        .iter()
        .map(|k| text(input, k))
        .find(|p| !p.is_empty());
    let on_report = path.is_some_and(|p| search.of_report(&cwd.join(p)));
    if on_report && (tool == "Read" || WRITING.contains(&tool)) {
        return Call::Report;
    }
    if tool == "Bash" && only_report(search, text(input, "command"), cwd) {
        return Call::Report;
    }
    if WRITING.contains(&tool) {
        Call::Writes
    } else if HELPERS.contains(&tool) {
        Call::Helper
    } else if REPEATING.contains(&tool) {
        Call::Repeats
    } else {
        Call::Other
    }
}

/// Whether a shell command does nothing but run the plugin's
/// `fault-report.sh`, or show or write files of the report with `cat`.
fn only_report(search: &Search, command: &str, cwd: &Path) -> bool {
    let Some(simple) = simple(command, &search.plugin) else {
        return false;
    };
    let mut words = simple.words.iter().map(String::as_str);
    let mut program = words.next();
    if matches!(program, Some("bash" | "sh")) {
        program = words.next();
    }
    let Some(program) = program else {
        return false;
    };
    let of_report = |p: &str| search.of_report(&cwd.join(p));
    if program == "cat" && simple.words[0] == "cat" {
        let mut read = words.chain(simple.from.as_deref()).peekable();
        let some = read.peek().is_some() || simple.to.is_some();
        return some && read.all(of_report) && simple.to.as_deref().is_none_or(of_report);
    }
    let ours = search.plugin.join("scripts/fault-report.sh");
    let same = match (cwd.join(program).canonicalize(), ours.canonicalize()) {
        (Ok(a), Ok(b)) => a == b,
        _ => false,
    };
    same && simple.to.is_none()
}

/// One command of plain words, with the files its input and output go to.
#[derive(Default)]
struct Simple {
    words: Vec<String>,
    from: Option<String>,
    to: Option<String>,
}

/// Read `command` when it's one simple command: no list, no pipe, nothing in
/// it that runs another. `None` for whatever else, and for what this small
/// reader doesn't know.
fn simple(command: &str, plugin: &Path) -> Option<Simple> {
    let mut out = Simple::default();
    let mut chars = command.trim().chars().peekable();
    // What the next word is for.
    enum Next {
        Word,
        From,
        To,
        End,
    }
    let mut next = Next::Word;
    let mut end: Option<(String, bool)> = None;
    loop {
        loop {
            let mut ahead = chars.clone();
            match (ahead.next(), ahead.next()) {
                (Some(' ' | '\t'), _) => {}
                // The line goes on.
                (Some('\\'), Some('\n')) => {
                    chars.next();
                }
                _ => break,
            }
            chars.next();
        }
        match chars.peek() {
            None | Some('\n') => {
                chars.next();
                break;
            }
            Some('<') => {
                chars.next();
                next = Next::From;
                if chars.next_if_eq(&'<').is_some() {
                    chars.next_if_eq(&'-');
                    next = Next::End;
                }
                continue;
            }
            Some('>') => {
                chars.next();
                chars.next_if_eq(&'>');
                next = Next::To;
                continue;
            }
            Some(';' | '|' | '&' | '(' | ')' | '#') => return None,
            Some(_) => {}
        }
        let (word, quoted) = word(&mut chars, plugin)?;
        // `2>&1` and `2>/dev/null` add nothing to what's shown.
        if word == "2" && !quoted && chars.peek() == Some(&'>') {
            chars.next();
            let rest: String = std::iter::from_fn(|| {
                chars.next_if(|c| !c.is_whitespace() && !";|()<>".contains(*c))
            })
            .collect();
            if rest != "&1" && rest != "/dev/null" {
                return None;
            }
            continue;
        }
        match std::mem::replace(&mut next, Next::Word) {
            Next::Word if out.words.is_empty() && word.contains('=') => return None,
            Next::Word => out.words.push(word),
            Next::From if out.from.is_none() => out.from = Some(word),
            Next::To if out.to.is_none() => out.to = Some(word),
            Next::End if end.is_none() => end = Some((word, quoted)),
            _ => return None,
        }
    }
    if !matches!(next, Next::Word) {
        return None;
    }
    let rest: String = chars.collect();
    match end {
        None => rest.trim().is_empty().then_some(out),
        Some((end, quoted)) => {
            let closes = |l: &str| l.trim_start_matches('\t') == end;
            let mut lines = rest.split('\n');
            let mut body = lines.by_ref().take_while(|l| !closes(l));
            // Without quotes around the word, the shell runs what's in it.
            let plain = body.by_ref().all(|l| quoted || !l.contains(['$', '`']));
            body.for_each(drop);
            let closed = rest.split('\n').any(closes);
            (plain && closed && lines.all(|l| l.trim().is_empty())).then_some(out)
        }
    }
}

/// The next word of a shell command, and whether a part of it was quoted.
fn word(chars: &mut std::iter::Peekable<std::str::Chars>, plugin: &Path) -> Option<(String, bool)> {
    let mut out = String::new();
    let mut quoted = false;
    let mut double = false;
    loop {
        let Some(&c) = chars.peek() else {
            return (!double).then_some((out, quoted));
        };
        if !double && (c.is_whitespace() || ";|&()<>".contains(c)) {
            return Some((out, quoted));
        }
        chars.next();
        match c {
            '"' => {
                quoted = true;
                double = !double;
            }
            '\'' if !double => {
                quoted = true;
                loop {
                    match chars.next()? {
                        '\'' => break,
                        c => out.push(c),
                    }
                }
            }
            '\\' => match chars.next()? {
                '\n' => {}
                c if double && !"$`\"\\".contains(c) => {
                    out.push('\\');
                    out.push(c);
                }
                c => out.push(c),
            },
            '`' => return None,
            '$' => {
                let braces = chars.next_if_eq(&'{').is_some();
                let mut name = String::new();
                while let Some(c) = chars.next_if(|c| c.is_ascii_alphanumeric() || *c == '_') {
                    name.push(c);
                }
                if name.is_empty() || (braces && chars.next() != Some('}')) {
                    return None;
                }
                if name == "CLAUDE_PLUGIN_ROOT" {
                    out.push_str(&plugin.to_string_lossy());
                } else {
                    // No path has this in it, so nothing is taken for ours.
                    out.push('\0');
                }
            }
            c => out.push(c),
        }
    }
}

// ---------------------------------------------------------------------------
// What shirabe publishes

/// Those of `shared` that shirabe publishes: made only of its own names, of
/// exempt words and of invented names, or a line of a published file, also
/// with invented names where the file has other values.
fn ours<'a>(published: &Published, shared: &BTreeSet<&'a str>) -> io::Result<HashSet<&'a str>> {
    let mut ours = HashSet::new();
    // What's left of each between the invented names.
    let mut open: Vec<(&str, Vec<String>)> = Vec::new();
    for text in shared {
        if published.only_own_words(text) {
            ours.insert(*text);
        } else {
            let parts = published.between_invented(text);
            let parts = parts.iter().map(|p| p.to_ascii_lowercase()).collect();
            open.push((text, parts));
        }
    }
    if open.is_empty() {
        return Ok(ours);
    }
    for path in published.unchanged_files()? {
        if open.is_empty() {
            break;
        }
        let bytes = std::fs::read(&path)?;
        let folded = fold(&String::from_utf8_lossy(&bytes)).to_ascii_lowercase();
        open.retain(|(text, parts)| {
            let small = text.to_ascii_lowercase();
            let found = folded.split('\n').any(|line| {
                line.contains(&small)
                    || (parts.len() > 1 && line.len() < 4096 && in_order(line, parts))
            });
            if found {
                ours.insert(*text);
            }
            !found
        });
    }
    Ok(ours)
}

fn in_order(line: &str, parts: &[String]) -> bool {
    let mut rest = line;
    parts
        .iter()
        .all(|part| match rest.split_once(part.as_str()) {
            Some((_, after)) => {
                rest = after;
                true
            }
            None => false,
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_line_is_folded_and_its_marks_are_taken_off() {
        assert_eq!(
            fold("a \t b\r\n\u{1b}[31mred\u{1b}[0m  \n c"),
            "a b\n\nred\nc"
        );
        for marked in [
            "- the line",
            "12. the line",
            "3) the line",
            "> the line",
            "`the line`",
            "\"the line\"",
            "* \u{201c}the line\u{201d}",
            "- `the line`",
            "**the line**",
        ] {
            assert_eq!(bare(&fold(marked)), "the line", "{marked}");
        }
        for shown in [
            "12 the line",
            "+the line",
            "a/b.c:12:the line",
            "7\u{2192}the line",
        ] {
            assert_eq!(unprefixed(shown), Some("the line"), "{shown}");
        }
    }

    #[test]
    fn only_one_plain_command_is_read_as_one() {
        let plugin = Path::new("/plugin");
        let words = |c: &str| simple(c, plugin).map(|s| s.words);
        let ours = Some(vec![
            "/plugin/scripts/fault-report.sh".to_string(),
            "check".into(),
        ]);
        assert_eq!(
            words("\"${CLAUDE_PLUGIN_ROOT}/scripts/fault-report.sh\" check"),
            ours
        );
        assert_eq!(
            words("$CLAUDE_PLUGIN_ROOT/scripts/fault-report.sh \\\n check 2>&1"),
            ours
        );
        assert_eq!(
            words("/plugin/scripts/fault-report.sh check <<'E'\na $(b)\nE\n"),
            ours
        );
        for more in [
            "a; b",
            "a | b",
            "a && b",
            "a & b",
            "a\nb",
            "a $(b)",
            "a `b`",
            "a \"$(b)\"",
            "(a)",
            "X=1 a",
            "a <<E\n$(b)\nE",
            "a <<'E'\nb\nE\nc",
            "a <<'E'\nb",
            "a <(b)",
            "a 'b",
            "a >",
            "a ${b:-$(c)}",
            "a 2>b",
        ] {
            assert!(words(more).is_none(), "{more}");
        }
        let to = simple("cat >/r/draft.md <<'E'\nx\nE", plugin).unwrap();
        assert_eq!(to.to.as_deref(), Some("/r/draft.md"));
    }
}
