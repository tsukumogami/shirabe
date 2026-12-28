//! Copied lines: whether a line of a text, or a long part of one, stands in a
//! file of a repository the session worked in or in the harness's record of the
//! session and its helpers.
//!
//! White space is folded, and list marks, quote marks and back quotes at a
//! line's ends are taken off. A line of the text is refused when it holds a
//! compared line of [`LEAST`] characters or more, or stands inside one with as
//! many of its own. Marks of code, bold and struck text aren't counted. It's
//! also refused when it shares [`RUN`] characters or more of whole words with a
//! compared text, wherever the lines of the two end. That doesn't hold for what
//! the session and its helpers wrote themselves: they describe a fault in the
//! same words more than once, and what they quote has its first place elsewhere.
//!
//! What shirabe publishes itself is allowed: a line of a published file, and a
//! message of a script or of the program with invented values in it.
//!
//! From the record two things are left out: calls that only run
//! `fault-report.sh` or read or write a file of the report itself, with their
//! results, and what the session and its helpers wrote themselves since the
//! report was started, also where the harness repeats it. Whatever this module
//! doesn't know, a new kind of entry above all, is compared.
//!
//! A source that can't be read, or not in time, is named as missing.

use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::io::{self, BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{mpsc, Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use regex::Regex;
use serde_json::Value;

use super::check::{
    alike, is_mark, latin, views, views_as_written, Draft, Finding, Published, Rule,
};
use super::git::Unread;
use super::hidden_character;
use super::places::{below, in_time, Links, Places, Record, RESULTS};
use super::shell::simple;
use crate::question_guard::parse_timestamp;

/// The shortest line that counts as copied, in characters.
const LEAST: usize = 20;

/// The shortest part of a line that counts as copied, in characters.
const RUN: usize = 40;

const IN_FILE: &str =
    "a line, or a long part of one, that stands in a file of a repository or of the report's folder";
const IN_RECORD: &str =
    "a line, or a long part of one, that stands in the record of this session or its helpers";

/// What's missing when a source couldn't be read to its end.
const FILES: &str = "the repository's files";
const RECORD: &str = "the session's record";
const PUBLISHED: &str = "shirabe's published files";

/// What [`copies`] found, and the sources it couldn't read.
pub(super) struct Copies {
    pub found: Vec<Finding>,
    pub missing: Vec<&'static str>,
}

/// Look for the lines of `draft` in `places`, for `limit` at most.
pub(super) fn copies(
    draft: &Draft,
    published: &Published,
    places: &Places,
    limit: Duration,
) -> Copies {
    let by = Instant::now() + limit;
    let lines = published.free_lines(draft);
    let Some(wanted) = Wanted::new(&lines) else {
        return Copies {
            found: Vec::new(),
            missing: vec![FILES, RECORD],
        };
    };
    let wanted = Arc::new(wanted);
    let mut missing = Vec::new();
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
            // Found in both, it's always said of the same one.
            let of = hits.entry(hit).or_insert(what);
            *of = what.min(*of);
        }
    }
    missing.extend(open);

    let shared: BTreeSet<&str> = hits.keys().map(|(_, text)| text.as_str()).collect();
    let ours = match ours(published, &shared, by) {
        Ok(ours) => ours,
        Err(_) => {
            missing.push(PUBLISHED);
            HashSet::new()
        }
    };
    let mut found: Vec<Finding> = hits
        .iter()
        .filter(|((_, text), _)| !ours.contains(text.as_str()))
        .map(|((no, _), what)| Finding {
            rule: Rule::Copies,
            line: *no,
            word: None,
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

fn ends_a_line(c: char) -> bool {
    matches!(
        c,
        '\n' | '\r' | '\0' | '\u{b}' | '\u{c}' | '\u{85}' | '\u{2028}' | '\u{2029}'
    )
}

/// `text` in the form lines are compared in: in small letters without their
/// marks, without the characters that show nothing, the codes that colour a
/// terminal and the marks of code, bold and struck text, with plain quote marks
/// and dashes, each run of white space as one blank, and a line feed at every
/// line's end.
fn fold(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    let mut blank = false;
    while let Some(c) = chars.next() {
        match c {
            c if ends_a_line(c) => {
                out.push('\n');
                blank = false;
            }
            '\u{1b}' => match chars.next() {
                Some('[') => {
                    while let Some(c) = chars.next_if(|c| !ends_a_line(*c)) {
                        if ('@'..='~').contains(&c) {
                            break;
                        }
                    }
                }
                Some(']') => {
                    // One that isn't closed in its line wasn't such a code.
                    while let Some(c) = chars.next_if(|c| !ends_a_line(*c)) {
                        if c == '\u{7}' || (c == '\u{1b}' && chars.next_if_eq(&'\\').is_some()) {
                            break;
                        }
                    }
                }
                // The choice of an alphabet has one letter more.
                Some(' '..='/') => {
                    chars.next_if(|c| !ends_a_line(*c));
                }
                _ => {}
            },
            '`' | '*' => {}
            // A mark at a word's end, a part of the name inside of one.
            '_' => {
                let mut run = 1;
                while chars.next_if_eq(&'_').is_some() {
                    run += 1;
                }
                let inside = !blank
                    && out.ends_with(char::is_alphanumeric)
                    && chars.peek().is_some_and(|c| c.is_alphanumeric());
                if inside {
                    out.extend(std::iter::repeat_n('_', run));
                }
            }
            '~' if chars.peek() == Some(&'~') => {
                chars.next();
            }
            c if c.is_whitespace() => blank = true,
            c if c.is_control() || hidden_character(c) || is_mark(c) => {}
            c => {
                if blank && !out.is_empty() && !out.ends_with('\n') {
                    out.push(' ');
                }
                blank = false;
                match c {
                    c if c.is_ascii() => out.push(c.to_ascii_lowercase()),
                    '\u{2014}' | '\u{2015}' => out.push_str("--"),
                    '\u{2026}' => out.push_str("..."),
                    c if alike(c) != c => out.push(alike(c)),
                    c => match latin(c) {
                        Some(plain) if !plain.trim().is_empty() => out.push_str(plain),
                        _ => out.extend(c.to_lowercase()),
                    },
                }
            }
        }
    }
    out
}

/// A folded line without the marks at its ends, the signs a sentence ends with,
/// dashes and brackets, in whatever order they stand.
fn inner(line: &str) -> &str {
    const SIGNS: &[char] = &[
        '.', ',', ':', ';', '!', '?', '(', ')', '[', ']', '-', '\u{2026}',
    ];
    let mut line = line;
    loop {
        let less = bare(line).trim_matches(SIGNS);
        // Only the lengths are compared, here and in `bare`: a line can be long.
        if less.len() == line.len() {
            return line;
        }
        line = less;
    }
}

/// The parts of a folded line that are a copy wherever they stand: what's left
/// without its signs. When that's too short, some of the signs have to count,
/// and nothing says which: then it's each part of just the least length that
/// has all of what's left. A blank at an end of one doesn't count, so it goes on
/// to the next sign. A line of nothing but signs counts as a whole.
fn parts(line: &str) -> Vec<&str> {
    let core = inner(line);
    if long(core) {
        return vec![core];
    }
    if core.is_empty() {
        return Some(line).filter(|l| long(l)).into_iter().collect();
    }
    let from = line.find(core).expect("a part of the line");
    let to = from + core.len();
    let left = |at: usize| line[..at].trim_end().char_indices().last();
    let right = |at: usize| {
        let rest = &line[at..];
        let blank = rest.len() - rest.trim_start().len();
        at + blank + rest[blank..].chars().next().map_or(0, char::len_utf8)
    };
    let ends: Vec<usize> = line.char_indices().map(|(i, _)| i).collect();
    let ends = [ends, vec![line.len()]].concat();
    ends.windows(LEAST + 1)
        .map(|w| (w[0], w[LEAST]))
        .filter(|(a, b)| *a <= from && to <= *b)
        .map(|(a, b)| {
            let blank = |part: &str| part.trim().len() < part.len();
            let a = if blank(&line[a..to]) {
                left(a).map_or(a, |(i, _)| i)
            } else {
                a
            };
            let b = if blank(&line[from..b]) { right(b) } else { b };
            &line[a..b]
        })
        .collect()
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
        if line.len() == before.len() {
            return line;
        }
    }
}

/// `line` without what a tool may have put before the lines it shows: the sign
/// of a change, the number of a line, or a file's name with one or without.
/// Each way to read it that fits.
fn unprefixed(line: &str) -> [Option<&str>; 3] {
    let line = line.trim_start();
    let digits = |text: &str| text.bytes().take_while(u8::is_ascii_digit).count();
    let sign = line.strip_prefix(['+', '-']);
    let number = match digits(line) {
        0 => None,
        n => line[n..].strip_prefix([' ', ':', '-', '\u{2192}', '|']),
    };
    // `file:12:the line`, and `file-12-the line` around a match.
    let name = line.split(' ').next().unwrap_or("");
    let around = name.match_indices('-').find_map(|(at, _)| {
        let rest = &line[at + 1..];
        let n = digits(rest);
        (n > 0).then(|| rest[n..].strip_prefix('-'))?
    });
    let file = name.find(':').filter(|at| *at > 0).map(|at| {
        let rest = &line[at + 1..];
        match digits(rest) {
            0 => rest,
            n => rest[n..].strip_prefix(':').unwrap_or(rest),
        }
    });
    [sign.or(number), around, file].map(|rest| rest.map(bare))
}

fn long(text: &str) -> bool {
    text.len() >= LEAST && text.chars().take(LEAST).count() == LEAST
}

/// Folded text as one line, without the marks that stand before the lines of a
/// quote, a comment, a list or a shown file.
fn flow(folded: &str) -> String {
    let mut out = String::with_capacity(folded.len());
    for line in folded.split('\n') {
        let mut line = line.trim_start();
        let digits = line.bytes().take_while(u8::is_ascii_digit).count();
        if digits > 0 {
            line = line[digits..]
                .strip_prefix(['\u{2192}', ' '])
                .unwrap_or(line);
        }
        let line = bare(line.trim_start_matches(['/', '#', '!', '|', ' ']));
        if !line.is_empty() {
            if !out.is_empty() {
                out.push(' ');
            }
            out.push_str(line);
        }
    }
    out
}

/// Whether a byte belongs to a word. Every byte of a letter beyond ASCII does.
fn in_word(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b >= 0x80
}

/// The places in `text` where a word starts and [`RUN`] bytes follow.
fn word_starts(text: &[u8]) -> impl Iterator<Item = usize> + '_ {
    (0..(text.len() + 1).saturating_sub(RUN))
        .filter(|&i| in_word(text[i]) && (i == 0 || !in_word(text[i - 1])))
}

/// One line looked for, or one view of it.
struct Sought {
    /// The number of the line.
    no: usize,
    folded: String,
    /// What of it is a copy also inside a longer line, as [`parts`] has it.
    pieces: Vec<String>,
}

/// Lines that follow each other without an empty one, as [`flow`] has them.
struct Paragraph {
    text: String,
    /// Where each line starts, and its number.
    lines: Vec<(usize, usize)>,
}

/// The lines looked for. Holds text, so it has no `Debug`.
struct Wanted {
    lines: Vec<Sought>,
    /// The first [`LEAST`] bytes at every place of every line.
    starts: HashSet<[u8; LEAST]>,
    /// Every line of [`LEAST`] characters or more, without its marks.
    pieces: Option<Regex>,
    paragraphs: Vec<Paragraph>,
    /// Where the first [`RUN`] bytes from a word's start stand: a paragraph
    /// and the place in it.
    runs: HashMap<[u8; RUN], Vec<(usize, usize)>>,
    /// A bit for the first bytes of each of them, to tell quickly that most
    /// places of a text are none.
    maybe: Vec<u64>,
}

/// The bit of [`Wanted::maybe`] for the text that starts `text`.
fn bit(text: &[u8]) -> (usize, u64) {
    let first = u64::from_le_bytes(text[..8].try_into().expect("eight bytes"));
    let hash = first.wrapping_mul(0x9e37_79b9_7f4a_7c15) >> 48;
    ((hash / 64) as usize, 1 << (hash % 64))
}

impl Wanted {
    fn new(draft: &[(usize, &str)]) -> Option<Wanted> {
        let mut lines: Vec<Sought> = Vec::new();
        let mut paragraphs: Vec<Paragraph> = Vec::new();
        // As it stands, as GitHub shows it, and with one hyphen for a long dash.
        for view in 0..3 {
            let mut before = None;
            for (no, text) in draft {
                let mut views = match view {
                    2 if !text.contains(['\u{2014}', '\u{2015}']) => continue,
                    2 => views(text),
                    _ => views_as_written(text),
                };
                if view == 1 && views.len() < 2 && !lines.iter().any(|l| l.no == *no) {
                    continue;
                }
                let folded = fold(&views.swap_remove(view.min(views.len() - 1)));
                let part = flow(&folded);
                if part.is_empty() {
                    before = None;
                    continue;
                }
                match paragraphs.last_mut() {
                    Some(p) if before.is_some_and(|b| b + 1 == *no) => {
                        p.text.push(' ');
                        p.lines.push((p.text.len(), *no));
                        p.text.push_str(&part);
                    }
                    _ => paragraphs.push(Paragraph {
                        text: part,
                        lines: vec![(0, *no)],
                    }),
                }
                before = Some(*no);
                let pieces = parts(&folded).into_iter().map(str::to_string);
                let pieces = pieces.collect();
                lines.push(Sought {
                    no: *no,
                    folded,
                    pieces,
                });
            }
        }
        let starts = lines
            .iter()
            .flat_map(|l| l.folded.as_bytes().windows(LEAST))
            .map(|w| w.try_into().expect("a window of that size"))
            .collect();
        let pieces: BTreeSet<String> = lines
            .iter()
            .flat_map(|l| &l.pieces)
            .map(|p| regex::escape(p))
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
        let mut runs: HashMap<[u8; RUN], Vec<(usize, usize)>> = HashMap::new();
        let mut maybe = vec![0; 1024];
        for (p, paragraph) in paragraphs.iter().enumerate() {
            let text = paragraph.text.as_bytes();
            for at in word_starts(text) {
                let first = text[at..].first_chunk::<RUN>().expect("that many follow");
                runs.entry(*first).or_default().push((p, at));
                let (word, mask) = bit(first);
                maybe[word] |= mask;
            }
        }
        Some(Wanted {
            lines,
            starts,
            pieces,
            paragraphs,
            runs,
            maybe,
        })
    }

    /// Give `hit` the number of every line that shares enough with `text`, and
    /// what they share.
    fn look(&self, text: &str, whose: Whose, mut hit: impl FnMut(usize, &str)) {
        if text.len() < LEAST {
            return;
        }
        let folded = fold(text);
        self.look_folded(&folded, whose, &mut hit);
        // A link's words are what's shown of it.
        if folded.contains("](") {
            let shown: Vec<String> = folded
                .split('\n')
                .map(|l| views_as_written(l).pop().unwrap_or_default())
                .collect();
            self.look_folded(&shown.join("\n"), whose, &mut hit);
        }
    }

    fn look_folded(&self, text: &str, whose: Whose, hit: &mut impl FnMut(usize, &str)) {
        for line in text.split('\n').filter(|l| l.len() >= LEAST) {
            let whole = [bare(line)].into_iter();
            let without = unprefixed(line).into_iter().flatten();
            for part in whole.chain(parts(line)).chain(without) {
                let Some(start) = part.as_bytes().first_chunk::<LEAST>() else {
                    continue;
                };
                if self.starts.contains(start) && long(part) {
                    for sought in &self.lines {
                        if sought.folded.contains(part) {
                            hit(sought.no, part);
                        }
                    }
                }
            }
        }
        if let Some(pieces) = &self.pieces {
            let mut at = 0;
            while let Some(m) = pieces.find_at(text, at) {
                let start = text[..m.start()].rfind('\n').map_or(0, |i| i + 1);
                let end = text[m.end()..]
                    .find('\n')
                    .map_or(text.len(), |i| m.end() + i);
                for sought in &self.lines {
                    for piece in &sought.pieces {
                        if text[start..end].contains(piece.as_str()) {
                            hit(sought.no, piece);
                        }
                    }
                }
                // Once is enough for a line, however long it is.
                at = end;
            }
        }
        if whose == Whose::Other && !self.runs.is_empty() {
            self.look_runs(&flow(text), hit);
        }
    }

    fn look_runs(&self, text: &str, hit: &mut impl FnMut(usize, &str)) {
        let bytes = text.as_bytes();
        for at in word_starts(bytes) {
            let (word, mask) = bit(&bytes[at..]);
            if self.maybe[word] & mask == 0 {
                continue;
            }
            let first = bytes[at..].first_chunk::<RUN>().expect("that many follow");
            for (p, from) in self.runs.get(first).into_iter().flatten() {
                let paragraph = &self.paragraphs[*p];
                let own = &paragraph.text.as_bytes()[*from..];
                let same = own
                    .iter()
                    .zip(&bytes[at..])
                    .take_while(|(a, b)| a == b)
                    .count();
                // Whole words only: a value that starts like another one isn't
                // shared.
                let goes_on = |text: &[u8]| text.get(same).copied().is_some_and(in_word);
                let mut end = same;
                if goes_on(own) || goes_on(&bytes[at..]) {
                    while end > 0 && in_word(own[end - 1]) {
                        end -= 1;
                    }
                }
                while end > 0 && !in_word(own[end - 1]) {
                    end -= 1;
                }
                let shared = &paragraph.text[*from..from + end];
                if shared.chars().count() >= RUN {
                    let line = paragraph.lines.partition_point(|(start, _)| start <= from) - 1;
                    hit(paragraph.lines[line].1, shared);
                }
            }
        }
    }
}

/// Who wrote a compared text.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Whose {
    /// The session or a helper, in an entry of its own.
    Own,
    Other,
}

struct Search {
    wanted: Arc<Wanted>,
    places: Places,
    plugin: PathBuf,
    /// The number of a line, and what it shares.
    hits: Mutex<HashSet<(usize, String)>>,
    by: Instant,
}

fn unread(why: &'static str) -> io::Error {
    io::Error::other(why)
}

/// What a file of the report is to the check.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Own {
    /// The one that's checked. Anything can have been put there.
    Checked,
    /// One the workflow keeps for this report.
    Kept,
}

impl Search {
    fn look(&self, text: &str) {
        self.look_of(Whose::Other, text);
    }

    /// Look through `text` as it stands and, when it has some, with its escapes
    /// undone: a report quotes what a value says, not how JSON writes it.
    fn look_of(&self, whose: Whose, text: &str) {
        let look = |text: &str| {
            self.wanted.look(text, whose, |no, shared| {
                if let Ok(mut hits) = self.hits.lock() {
                    hits.insert((no, shared.to_string()));
                }
            })
        };
        look(text);
        let once = loose(text);
        if once != text {
            look(&once);
            // JSON in a text of JSON.
            let twice = loose(&once);
            if twice != once {
                look(&twice);
            }
        }
    }

    /// Look through a file. With `all`, also when it doesn't look like text.
    fn look_file(&self, path: &Path, all: bool) -> io::Result<()> {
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
        if !all && start.contains(&0) {
            return Ok(());
        }
        const BLOCK: usize = 1 << 20;
        const KEPT: usize = 1 << 12;
        let mut file = BufReader::with_capacity(1 << 16, io::Cursor::new(start).chain(file));
        let mut block = Vec::new();
        loop {
            in_time(self.by)?;
            // Whole lines, so that none is cut at a block's end, unless one is
            // longer than a block.
            let before = block.len();
            while block.len() < BLOCK {
                let most = 2 * BLOCK - block.len();
                let mut some = file.by_ref().take(most as u64);
                if some.read_until(b'\n', &mut block)? == 0 {
                    break;
                }
            }
            if block.len() == before {
                return Ok(());
            }
            match std::str::from_utf8(&block) {
                Ok(text) => self.look(text),
                Err(_) => {
                    self.look(&String::from_utf8_lossy(&block));
                    self.look(&block.iter().map(|b| western(*b)).collect::<String>());
                }
            }
            // The last lines once more, for what goes on in the next block.
            let tail = block.len().saturating_sub(KEPT);
            let line = block[tail..].iter().position(|b| *b == b'\n');
            block.drain(..line.map_or(tail, |i| tail + i + 1));
        }
    }

    /// Whether `path` is a file of the report.
    fn of_report(&self, path: &Path) -> Option<Own> {
        // A file can be gone or not there yet; its folder says where it is.
        let real = path.canonicalize().ok().or_else(|| {
            let folder = path.parent()?.canonicalize().ok()?;
            Some(folder.join(path.file_name()?))
        })?;
        let same = |own: &Path| own == real || own.canonicalize().is_ok_and(|own| own == real);
        if self.places.file.as_deref().is_some_and(same) {
            return Some(Own::Checked);
        }
        let folder = self.places.folder.as_ref()?;
        let folder = folder.canonicalize().unwrap_or_else(|_| folder.clone());
        let below = real.strip_prefix(&folder).ok()?;
        let kept = ["draft.md", "attempt.sh", "report.json"]
            .iter()
            .any(|own| below == Path::new(own))
            || below.starts_with("pack-read")
            || below.starts_with("pack-compare");
        kept.then_some(Own::Kept)
    }
}

// ---------------------------------------------------------------------------
// Files

/// Every text file of the work trees, those git ignores too, and those of the
/// report's folder the workflow doesn't know. A closed one is an error: the
/// session may have read it in another way.
fn files(search: &Search) -> io::Result<()> {
    for folder in &search.places.folders {
        std::fs::read_dir(folder)?;
    }
    let mut all = Vec::new();
    let mut roots = BTreeSet::new();
    for root in search.places.repositories() {
        roots.insert(root.canonicalize()?);
    }
    // One inside another is looked through with that one, except where git
    // keeps its own files, which `below` leaves out. In their order it comes
    // after the one it's in.
    let mut done: Vec<PathBuf> = Vec::new();
    for root in roots {
        let within = done.iter().any(|above| {
            root.strip_prefix(above)
                .is_ok_and(|rest| rest.iter().all(|part| part != ".git"))
        });
        if !within {
            below(&root, Links::Left, search.by, &mut all)?;
            done.push(root);
        }
    }
    if let Some(folder) = &search.places.folder {
        match below(folder, Links::Left, search.by, &mut all) {
            Err(e) if e.kind() == io::ErrorKind::NotFound => {}
            done => done?,
        }
    }
    let next = AtomicUsize::new(0);
    let workers = std::thread::available_parallelism().map_or(2, |n| n.get().clamp(1, 4));
    let work = || -> io::Result<()> {
        while let Some(path) = all.get(next.fetch_add(1, Ordering::Relaxed)) {
            in_time(search.by)?;
            if search.of_report(path).is_none() {
                match search.look_file(path, false) {
                    // Gone since.
                    Err(e) if e.kind() == io::ErrorKind::NotFound => {}
                    done => done?,
                }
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

// ---------------------------------------------------------------------------
// The record
//
// What this file knows of the form of an entry, besides `Record`, which knows
// the files:
//
// - `type` says what it is and `timestamp` when it was written.
// - `assistant` has what the session or a helper wrote in `message.content`,
//   in parts of the kinds `text`, `thinking` and `tool_use`, the last with
//   `id`, `name` and `input`. `call-started` has a call once more.
// - `user` has what somebody typed, or a part `tool_result` with the
//   `tool_use_id` of its call. `toolUseResult` beside it has the same as an
//   object, whose form depends on the tool. `isCompactSummary` marks the
//   summary of a session that was compacted.
// - `api-request-blob` has a message of either side once more.
// - `queue-operation` and `attachment` have what came in between: messages,
//   reminders of tasks, and a helper's answer in `<task-notification>`. A file
//   that was attached is named in `attachment.filename`.
// - `model` is `<synthetic>` where the harness speaks in the session's place.
// - `agentId` in a result names the helper whose record stands beside.
// - A result that was too long is in a file of its own, which
//   `persistedOutputPath` or a sentence with "saved to" names.
//
// `places.rs` reads `cwd`, the folder an entry was written in, and the paths in
// the `input` of a `tool_use`: `file_path`, `notebook_path`, `path` and what
// `command` goes to. `names.rs` reads the entries that hold a session's title.
//
// An entry or a part of another kind is compared as a whole.

/// What a call in the record has to do with the report.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Call {
    /// It only runs `fault-report.sh`, writes a file of the report or reads one
    /// the workflow keeps.
    Report,
    /// It only reads the checked file. What didn't get there by a call that
    /// wrote it is compared.
    Reads,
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
    /// What calls wrote into files of the report, at any time.
    writes: Vec<Written>,
    /// The ids of the calls that failed.
    failed: HashSet<String>,
    /// The lines those files had by that, and when they had them first.
    drafted: HashMap<String, i64>,
    /// The files that hold a call's long result, the call, and when the result
    /// came.
    kept: BTreeMap<PathBuf, (Call, Option<i64>)>,
    /// The ids of the helpers.
    helpers: BTreeSet<String>,
}

/// What one call wrote into a file of the report.
struct Written {
    /// The id of the call. None for a command: one that failed may have written
    /// its lines first.
    call: Option<String>,
    at: i64,
    change: Change,
}

enum Change {
    /// Lines of its own.
    Lines(String),
    /// `new` in the place of `old`.
    Part { old: String, new: String },
}

/// One entry of a record.
struct Entry<'a> {
    value: &'a Value,
    /// When it was written.
    time: Option<i64>,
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
    let files = Record::find(home, session, search.by)?;
    // What's written after this moment belongs to the next look.
    let mut logs: Vec<(&Path, u64, bool)> = Vec::new();
    for (paths, side) in [(&files.mains, false), (&files.helpers, true)] {
        for path in paths {
            logs.push((path, path.metadata()?.len(), side));
        }
    }

    let mut empty: Vec<&Path> = Vec::new();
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
        if whole == 0 {
            empty.push(path);
        }
    }
    let mut known = known.into_inner();
    let mut writes = std::mem::take(&mut known.writes);
    // A call that failed wrote nothing.
    writes.retain(|w| !w.call.as_ref().is_some_and(|id| known.failed.contains(id)));
    known.drafted = drafted(writes);
    for id in &known.helpers {
        let name = format!("agent-{id}.jsonl");
        let mut own = files.helpers.iter();
        // An empty one is that of a helper that has only just started. One the
        // record has heard of has written something.
        if !own.any(|p| {
            p.file_name().is_some_and(|n| n == name.as_str()) && !empty.contains(&p.as_path())
        }) {
            return Err(unread("a helper's record is gone"));
        }
    }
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
    // The record says that a long result is there, so not to find it is an
    // error.
    let mut others = BTreeMap::new();
    for (path, from) in &known.kept {
        others.insert(path.canonicalize()?, Some(*from));
    }
    for path in &files.others {
        others.entry(path.canonicalize()?).or_insert(None);
    }
    for (path, from) in others {
        in_time(search.by)?;
        let read = || std::fs::read(&path).map(|b| String::from_utf8_lossy(&b).into_owned());
        match from {
            Some((Call::Report, _)) => {}
            Some((Call::Reads, time)) => not_drafted(search, &read()?, &known, time),
            Some((Call::Repeats | Call::Helper, _)) => {
                look_without(search, &read()?, &[&known.answers])
            }
            None if path.extension().is_some_and(|e| e == "json") => {
                let text = read()?;
                match serde_json::from_str::<Value>(&text) {
                    Ok(value) => strings(&value, &mut |s| {
                        look_without(search, s, &[&known.briefs, &known.answers])
                    }),
                    Err(_) => search.look(&loose(&text)),
                }
            }
            _ => search.look_file(&path, true)?,
        }
    }
    Ok(())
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
        in_time(search.by)?;
        match serde_json::from_slice::<Value>(&line) {
            Ok(value) if value.is_object() => {
                let own = value.get("timestamp").and_then(Value::as_str);
                time = own.and_then(parse_timestamp).or(time);
                let later = matches!((search.places.since, time), (Some(s), Some(t)) if t >= s);
                each(&Entry {
                    value: &value,
                    time,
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

/// What a byte is in Windows-1252, an older way to write the letters of Western
/// Europe. Latin-1 is a part of it.
fn western(byte: u8) -> char {
    const SIGNS: [char; 32] = [
        '\u{20ac}', '\u{81}', '\u{201a}', '\u{192}', '\u{201e}', '\u{2026}', '\u{2020}',
        '\u{2021}', '\u{2c6}', '\u{2030}', '\u{160}', '\u{2039}', '\u{152}', '\u{8d}', '\u{17d}',
        '\u{8f}', '\u{90}', '\u{2018}', '\u{2019}', '\u{201c}', '\u{201d}', '\u{2022}', '\u{2013}',
        '\u{2014}', '\u{2dc}', '\u{2122}', '\u{161}', '\u{203a}', '\u{153}', '\u{9d}', '\u{17e}',
        '\u{178}',
    ];
    match byte {
        0x80..=0x9f => SIGNS[usize::from(byte - 0x80)],
        _ => char::from(byte),
    }
}

/// `text` with the escapes of JSON undone, also when it's only a part of one.
fn loose(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find('\\') {
        out.push_str(&rest[..at]);
        rest = &rest[at + 1..];
        let Some(c) = rest.chars().next() else {
            out.push('\\');
            break;
        };
        let code = |rest: &str| {
            let hex = rest.strip_prefix('u')?.get(..4)?;
            u16::from_str_radix(hex, 16).ok()
        };
        if let Some(first) = code(rest) {
            rest = &rest[5..];
            // A sign outside the basic plane is written as two halves.
            let second = rest.strip_prefix('\\').and_then(code);
            let pair = second.and_then(|s| String::from_utf16(&[first, s]).ok());
            match (char::from_u32(first.into()), pair) {
                (None, Some(sign)) => {
                    out.push_str(&sign);
                    rest = &rest[6..];
                }
                (one, _) => out.push(one.unwrap_or('\u{fffd}')),
            }
            continue;
        }
        match c {
            'n' | 'r' => out.push('\n'),
            't' => out.push(' '),
            '"' | '\\' | '/' => out.push(c),
            c => {
                out.push('\\');
                out.push(c);
            }
        }
        rest = &rest[c.len_utf8()..];
    }
    out.push_str(rest);
    out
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

/// Whether the entry clearly says that the session or a helper wrote it. One
/// that says so only in part is somebody else's.
fn written(entry: &Value) -> bool {
    let of_message = |key: &str| entry["message"].get(key).and_then(Value::as_str);
    matches!(text(entry, "type"), "assistant" | "api-request-blob")
        && of_message("role") == Some("assistant")
        // The harness's own words in the session's place.
        && of_message("model") != Some("<synthetic>")
}

fn learn(search: &Search, entry: &Entry, known: &mut Known) {
    let e = entry.value;
    let cwd = Path::new(text(e, "cwd"));
    let call_of = |known: &mut Known, id: &str, tool: &str, input: &Value| {
        let call = kind(search, tool, input, cwd);
        let again = known.calls.insert(id.to_string(), call).is_some();
        if let (Call::Report, false, Some(at)) = (call, again, entry.time) {
            let changes = changes(input).into_iter();
            let command = input.get("command").is_some();
            known.writes.extend(changes.map(|change| Written {
                call: (!command).then(|| id.to_string()),
                at,
                change,
            }));
        }
    };
    if text(e, "type") == "call-started" {
        call_of(known, text(e, "toolUseId"), text(e, "name"), &e["input"]);
        return;
    }
    if written(e) {
        for block in blocks(e) {
            if text(block, "type") == "tool_use" {
                call_of(
                    known,
                    text(block, "id"),
                    text(block, "name"),
                    &block["input"],
                );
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
    for key in ["agentId", "agent_id"] {
        if let Some(id) = e.get("toolUseResult").map(|r| text(r, key)) {
            if !id.is_empty() {
                known.helpers.insert(id.to_string());
            }
        }
    }
    for block in blocks(e) {
        if text(block, "type") != "tool_result" {
            continue;
        }
        let id = text(block, "tool_use_id");
        if block["is_error"] == true {
            known.failed.insert(id.to_string());
        }
        let call = known.calls.get(id).copied().unwrap_or(Call::Other);
        let mut keep = |path: &str| {
            let path = PathBuf::from(path);
            // Two calls that name one file: nothing says whose it is.
            let own = known.kept.entry(path).or_insert((call, entry.time));
            if own.0 != call {
                own.0 = Call::Other;
            }
            own.1 = own.1.min(entry.time);
        };
        let path = e.pointer("/toolUseResult/persistedOutputPath");
        if let Some(path) = path.and_then(Value::as_str).filter(|p| !p.is_empty()) {
            keep(path);
        }
        let session = search.places.session.as_deref().unwrap_or("");
        strings(block, &mut |s| {
            if let Some(path) = kept_elsewhere(s, session) {
                keep(path);
            }
        });
    }
}

/// The file a result was put into because it was too long, by what stands in
/// its place. A result that only quotes such a sentence names a file too; it
/// counts when the file would be one of this session. A session that goes on
/// from another one has results in the other one's folder.
fn kept_elsewhere<'a>(result: &'a str, session: &str) -> Option<&'a str> {
    static SAVED: OnceLock<Regex> = OnceLock::new();
    let saved = SAVED.get_or_init(|| {
        Regex::new(&format!(
            r#"saved to:? (/[^\n"]*?/{RESULTS}/[^\s"'`<>\\]+)"#
        ))
        .expect("a pattern of this file")
    });
    let result = result.trim_start();
    let marked = result.starts_with("<persisted-output>") || result.starts_with("Error: result (");
    let path = saved.captures(result)?.get(1)?.as_str();
    let path = path.trim_end_matches(['.', ',', ')', ':', ';']);
    let own = !session.is_empty() && path.contains(&format!("/{session}/{RESULTS}/"));
    (marked || own).then_some(path)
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

/// The key of a part of a message that holds the writer's own words.
fn own_key(kind: &str) -> &'static [&'static str] {
    match kind {
        "text" => &["text"],
        "thinking" => &["thinking", "signature"],
        "redacted_thinking" => &["data"],
        "tool_use" => &["input"],
        _ => &[],
    }
}

/// Compare what an entry holds.
fn compare(search: &Search, entry: &Entry, known: &Known) {
    let e = entry.value;
    let look = |v: &Value| strings(v, &mut |s| search.look(s));
    let cleared = |v: &Value, own: &[&[String]]| strings(v, &mut |s| look_without(search, s, own));
    // A helper's answer comes in a notice. Whatever else comes the same way,
    // somebody may have typed.
    let noticed = |v: &Value| {
        strings(v, &mut |s| {
            if s.trim_start().starts_with("<task-") {
                look_without(search, s, &[&known.answers]);
            } else {
                search.look(s);
            }
        })
    };
    let call_of = |id: &str| known.calls.get(id).copied().unwrap_or(Call::Other);
    let Some(all) = e.as_object() else {
        return;
    };

    if text(e, "type") == "call-started" {
        if !entry.later && call_of(text(e, "toolUseId")) != Call::Report {
            look(e);
        }
        return;
    }
    if written(e) {
        for block in blocks(e) {
            if call_of(text(block, "id")) == Call::Report {
                continue;
            }
            match block {
                Value::String(_) if entry.later => {}
                Value::String(words) => search.look_of(Whose::Own, words),
                Value::Object(parts) => {
                    let own = own_key(text(block, "type"));
                    for (key, value) in parts {
                        if !own.contains(&key.as_str()) {
                            look(value);
                        } else if !entry.later {
                            strings(value, &mut |s| search.look_of(Whose::Own, s));
                        }
                    }
                }
                _ => look(block),
            }
        }
        for (_, value) in all.iter().filter(|(key, _)| *key != "message") {
            look(value);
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
                Call::Reads => strings(block, &mut |s| not_drafted(search, s, known, entry.time)),
                Call::Repeats if entry.later => cleared(block, &[input]),
                Call::Helper if entry.later => cleared(block, &[input, &known.answers]),
                _ => look(block),
            }
            // An entry has the result of one call. With more of them, nothing
            // says whose the rest of it is.
            (result, own) = match result {
                None => (Some(call), input),
                Some(_) => (Some(Call::Other), &[][..]),
            };
        } else if !entry.later {
            look(block);
        } else if entry.side {
            cleared(block, &[&known.briefs]);
        } else if is_summary(e) || text(e, "type") == "api-request-blob" {
            // The summary is the session's; what it quotes stands elsewhere.
            cleared(block, &[&known.summaries]);
        } else {
            noticed(block);
        }
    }
    let attachment = e.get("attachment").map_or("", |a| text(a, "type"));
    let kept = e
        .pointer("/attachment/filename")
        .and_then(Value::as_str)
        .and_then(|f| search.of_report(Path::new(f)));
    for (key, value) in all {
        match key.as_str() {
            "message" => {}
            "toolUseResult" => match result {
                // What the checked file held before a call changed it.
                Some(Call::Report) => {
                    let of = search.of_report(Path::new(text(value, "filePath")));
                    if of == Some(Own::Checked) {
                        not_drafted(search, text(value, "originalFile"), known, entry.time);
                        // Without that, the lines around the change tell it.
                        let hunks = value.get("structuredPatch").and_then(Value::as_array);
                        for hunk in hunks.into_iter().flatten() {
                            let mut held = String::new();
                            strings(hunk, &mut |s| {
                                if let Some(line) = s.strip_prefix([' ', '-']) {
                                    held.push_str(line);
                                    held.push('\n');
                                }
                            });
                            not_drafted(search, &held, known, entry.time);
                        }
                    }
                }
                Some(Call::Reads) => {
                    strings(value, &mut |s| not_drafted(search, s, known, entry.time))
                }
                Some(Call::Repeats) if entry.later => cleared(value, &[own]),
                Some(Call::Helper) if entry.later => cleared(value, &[own, &known.answers]),
                Some(Call::Writes) if entry.later => {
                    for (key, value) in value.as_object().into_iter().flatten() {
                        match key.as_str() {
                            "originalFile" => look(value),
                            "structuredPatch" => {
                                strings(value, &mut |s| look_patch(search, s, own))
                            }
                            _ => cleared(value, &[own]),
                        }
                    }
                }
                _ => look(value),
            },
            "attachment" | "rendered" if kept == Some(Own::Kept) => {}
            "attachment" | "rendered" if kept == Some(Own::Checked) => {
                strings(value, &mut |s| not_drafted(search, s, known, entry.time))
            }
            "attachment" | "rendered" if entry.later && REMINDERS.contains(&attachment) => {
                cleared(value, &[&known.tasks])
            }
            "attachment" | "rendered" | "content" if entry.later => noticed(value),
            _ => look(value),
        }
    }
}

/// Compare `text` without the words of `own`, which were put into the place it
/// comes from.
fn look_without(search: &Search, text: &str, own: &[&[String]]) {
    // The harness shortens some of them, and shows that it did.
    let shown = text.trim();
    let start = shown
        .strip_suffix('\u{2026}')
        .or_else(|| shown.strip_suffix("..."));
    if start.is_some_and(|start| {
        let mut own = own.iter().copied().flatten();
        long(start) && own.any(|o| o.starts_with(start))
    }) {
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

/// Compare a line of a patch. One with a plus can hold more than what the
/// session put in: the rest of a line it changed.
fn look_patch(search: &Search, line: &str, own: &[String]) {
    let Some(line) = line.strip_prefix('+') else {
        return search.look(line);
    };
    let mut rest = line.to_string();
    for words in own.iter().flat_map(|o| o.lines()).map(str::trim) {
        if long(words) && rest.contains(words) {
            rest = rest.replace(words, "\n");
        }
    }
    search.look(&rest);
}

/// What a call of the kind [`Call::Report`] writes. Only what's new: the text
/// an edit takes away was there before, and nothing says who wrote it.
fn changes(input: &Value) -> Vec<Change> {
    let edits = input.get("edits").and_then(Value::as_array);
    let edits = edits.into_iter().flatten().chain([input]);
    let parts = edits.filter(|e| e.get("new_string").is_some());
    let mut all: Vec<Change> = parts
        .map(|e| Change::Part {
            old: text(e, "old_string").to_string(),
            new: text(e, "new_string").to_string(),
        })
        .collect();
    for key in ["content", "new_source", "command"] {
        let lines = text(input, key);
        if !lines.is_empty() {
            all.push(Change::Lines(lines.to_string()));
        }
    }
    all
}

/// The lines the files of the report had by `writes` alone, each with the time
/// it was there first. An edit of a part of a line makes a new line of two
/// that were written, so the texts are kept and changed as the files were. An
/// edit changes every text that has the part, whichever file it was in: all of
/// it is still what calls wrote.
fn drafted(mut writes: Vec<Written>) -> HashMap<String, i64> {
    let mut lines = HashMap::new();
    let mut note = |text: &str, at: i64| {
        for line in fold(text).split('\n') {
            lines.entry(bare(line).to_string()).or_insert(at);
        }
    };
    let mut texts: Vec<String> = Vec::new();
    writes.sort_by_key(|w| w.at);
    for Written { at, change, .. } in writes {
        match change {
            Change::Lines(text) => {
                note(&text, at);
                texts.push(text);
            }
            Change::Part { old, new } => {
                note(&new, at);
                let mut there = false;
                for text in &mut texts {
                    if !old.is_empty() && text.contains(&old) {
                        *text = text.replace(&old, &new);
                        note(text, at);
                        there = true;
                    }
                }
                if !there {
                    texts.push(new);
                }
            }
        }
    }
    lines
}

/// Compare the lines of `text`, which the checked file had at `time`, that no
/// call had written there before. What a call writes later, or at a time that
/// doesn't tell which came first, can be a copy of what the session read there.
fn not_drafted(search: &Search, text: &str, known: &Known, time: Option<i64>) {
    let folded = fold(text);
    let before = |line: &str| {
        let at = known.drafted.get(line);
        matches!((at, time), (Some(at), Some(time)) if *at < time)
    };
    let drafted = |line: &str| {
        let ways = [Some(bare(line))].into_iter().chain(unprefixed(line));
        ways.flatten().any(before)
    };
    let rest: Vec<&str> = folded.split('\n').filter(|l| !drafted(l)).collect();
    search.look(&rest.join("\n"));
}

fn kind(search: &Search, tool: &str, input: &Value, cwd: &Path) -> Call {
    let path = ["file_path", "notebook_path"]
        .iter()
        .map(|k| text(input, k))
        .find(|p| !p.is_empty());
    let own = path.and_then(|p| search.of_report(&cwd.join(p)));
    if own.is_some() && WRITING.contains(&tool) {
        return Call::Report;
    }
    if let Some(own) = own.filter(|_| tool == "Read") {
        return reading([own].into_iter());
    }
    if tool == "Bash" {
        if let Some(call) = only_report(search, text(input, "command"), cwd) {
            return call;
        }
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

/// What a call is that only reads `files`.
fn reading(mut files: impl Iterator<Item = Own>) -> Call {
    if files.any(|f| f == Own::Checked) {
        Call::Reads
    } else {
        Call::Report
    }
}

/// What a shell command is to the report when it does nothing but run the
/// plugin's `fault-report.sh`, or show or write files of the report with `cat`.
fn only_report(search: &Search, command: &str, cwd: &Path) -> Option<Call> {
    let simple = simple(command, &search.plugin)?;
    let mut words = simple.words.iter().map(String::as_str);
    let mut program = words.next();
    if matches!(program, Some("bash" | "sh")) {
        program = words.next();
    }
    let program = program?;
    let of_report = |p: &str| search.of_report(&cwd.join(p));
    if program == "cat" && simple.words[0] == "cat" {
        let read: Option<Vec<Own>> = words.chain(simple.from.as_deref()).map(of_report).collect();
        let read = read?;
        return match simple.to.as_deref() {
            Some(to) => of_report(to).map(|_| Call::Report),
            None if read.is_empty() => None,
            None => Some(reading(read.into_iter())),
        };
    }
    let ours = search.plugin.join("scripts/fault-report.sh");
    let same = match (cwd.join(program).canonicalize(), ours.canonicalize()) {
        (Ok(a), Ok(b)) => a == b,
        _ => false,
    };
    (same && simple.to.is_none()).then_some(Call::Report)
}

// ---------------------------------------------------------------------------
// What shirabe publishes

/// Those of `shared` that shirabe publishes: made only of its own names and of
/// invented names, or a part of a published file, also with invented names
/// where a message has other values.
fn ours<'a>(
    published: &Published,
    shared: &BTreeSet<&'a str>,
    by: Instant,
) -> Result<HashSet<&'a str>, Unread> {
    let mut ours = HashSet::new();
    // What's left of each between the invented names, when it has one.
    let mut open: Vec<(&str, Vec<String>)> = Vec::new();
    for text in shared {
        if published.only_own_names(text) {
            ours.insert(*text);
        } else {
            let parts = published.between_invented(text);
            let fixed: usize = parts.iter().map(|p| p.chars().count()).sum();
            let known = parts.len() > 1 && fixed >= FIXED;
            open.push((text, if known { parts } else { Vec::new() }));
        }
    }
    if open.is_empty() {
        return Ok(ours);
    }
    for path in published.unchanged_files(by)? {
        if open.is_empty() {
            break;
        }
        in_time(by)?;
        let bytes = std::fs::read(&path)?;
        let source = String::from_utf8_lossy(&bytes);
        let mut forms = vec![fold(&source)];
        if source.contains('\\') {
            forms.push(fold(&literals(&source)));
        }
        let flows: Vec<String> = forms.iter().map(|f| flow(f)).collect();
        open.retain(|(text, parts)| {
            let lines = forms.iter().flat_map(|f| f.split('\n'));
            let found = forms.iter().chain(&flows).any(|f| f.contains(text))
                || (!parts.is_empty()
                    && lines
                        .filter(|l| l.len() < 4096)
                        .any(|line| in_order(line, parts)));
            if found {
                ours.insert(*text);
            }
            !found
        });
    }
    Ok(ours)
}

/// Source code with the texts in quote marks as the program prints them, as
/// far as that's easy: a text that goes on in the next line is one.
fn literals(source: &str) -> String {
    static NEXT_LINE: OnceLock<Regex> = OnceLock::new();
    let next =
        NEXT_LINE.get_or_init(|| Regex::new(r"\\\r?\n[ \t]*").expect("a pattern of this file"));
    loose(&next.replace_all(source, ""))
}

/// How much of a quoted message has to be shirabe's own words, in characters.
const FIXED: usize = 12;

/// Whether `line`, a published one, is the message of which `parts` are the
/// words around its values. An empty part at an end says that the message
/// starts or ends with one. Only where the published line has a value of its
/// own can the message have another: anything else was put in by somebody.
fn in_order(line: &str, parts: &[String]) -> bool {
    let value = |gap: &str| gap.contains(['$', '{', '}', '<', '>', '%']);
    let apart = |start: usize, end: usize| {
        let bytes = line.as_bytes();
        let goes_on = |a: usize, b: usize| in_word(bytes[a]) && in_word(bytes[b]);
        (start == 0 || !goes_on(start - 1, start)) && (end == line.len() || !goes_on(end - 1, end))
    };
    let mut fixed = parts.iter().filter(|p| !p.is_empty());
    let Some(first) = fixed.next() else {
        return false;
    };
    let starts = parts.first().is_some_and(String::is_empty);
    let ends = parts.last().is_some_and(String::is_empty);
    line.match_indices(first.as_str()).any(|(start, _)| {
        let mut end = start + first.len();
        let before = line[..start].trim_end().rsplit(' ').next().unwrap_or("");
        if !apart(start, end) || (starts && !value(before)) {
            return false;
        }
        for part in fixed.clone() {
            let next = line[end..].match_indices(part.as_str()).find(|(at, _)| {
                let from = end + at;
                apart(from, from + part.len()) && value(&line[end..from])
            });
            let Some((at, _)) = next else {
                return false;
            };
            end += at + part.len();
        }
        let after = line[end..].trim_start().split(' ').next().unwrap_or("");
        !ends || value(after)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_line_is_folded_and_its_marks_are_taken_off() {
        assert_eq!(
            fold("A \t b\r\n\u{1b}[31mred\u{1b}[0m \u{1b}(B \n c ~~d~~ Caf\u{e9} e\u{301}"),
            "a b\n\nred\nc d cafe e"
        );
        assert_eq!(fold("a\u{1b}[\nb\u{1b}[3\rc"), "a\nb\nc");
        assert_eq!(fold("a\u{1b}]\nb\u{1b}]0;x\u{7}c"), "a\nbc");
        assert_eq!(fold("_a_ __b__ c_d e__f _ g"), "a b c_d e__f g");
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
            "a/b.c-12-the line",
            "0001_init.sql:12:the line",
            "2-b.sql-7-the line",
        ] {
            assert!(
                unprefixed(shown).contains(&Some("the line")),
                "{shown}: {:?}",
                unprefixed(shown)
            );
        }
    }

    #[test]
    fn a_text_flows_over_the_ends_of_its_lines() {
        for shown in [
            "one two\nthree",
            "> one two\n> three",
            "// one two\n// three",
            "12\u{2192}one two\n13\u{2192}three",
            "- one two\n\n  three",
        ] {
            assert_eq!(flow(&fold(shown)), "one two three", "{shown}");
        }
    }
}
