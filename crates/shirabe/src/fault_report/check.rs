//! The mechanical check: whether a text holds something that must not leave
//! this machine, as far as a program can tell.
//!
//! It works on the canonical form and in a fixed order: characters, form,
//! shapes, names, copied lines. [`check`] does all of it. A [`Finding`] says
//! which rule the text breaks and in which line, never the words. What a rule
//! can't see, a detail in ordinary words above all, is for a reader.
//!
//! Two lists in `scripts/fault-report/` belong to it, matched as literal text
//! and only as a whole.
//!
//! `invented-names.txt` holds the names, addresses and paths an example may
//! use. Such an entry is no shape, but it's refused as a name when something
//! on this machine has it too. A line made only of them is no copy, and a
//! published message counts as shirabe's with them in place of its values.
//!
//! `exempt-words.txt` holds the words that may be used although something on
//! the machine has that name. A name that is such a word, or that only stands
//! inside one or across several of them, isn't reported, on anybody's machine,
//! and an entry with a sign in it, such as `e.g.`, is no shape. So only words
//! of the English language and of the tools shirabe works with belong there.
//! First and last names, months that are one, companies, products and the words
//! of a trade don't, however plain they look. Whoever reviews a change to the
//! list asks of each word whether somebody who reads it in a report learns
//! anything from it about a person, a customer, a project or a trade.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

use regex::Regex;
use saphyr::{LoadableYamlNode, Yaml};

use super::copies::copies;
use super::git::{git, Unread};
use super::names::Names;
use super::places::Places;
use super::text::{canonical, MAX_BYTES};
use super::Fault;

/// How long git may take to list the plugin's files.
const PLUGIN_LIMIT: Duration = Duration::from_secs(30);

/// The first line of every report, without its line feed.
pub const OPENING_LINE: &str = include_str!("../../../../scripts/fault-report/opening-line.txt");

/// The last line under "Where" when the cause may lie in koto.
pub const MAY_BE_KOTO: &str = "The cause may be in koto.";

/// The fields after the opening line, in their order. The flag says whether a
/// comment on an issue may hold it.
const FIELDS: [(&str, bool); 5] = [
    (VERSIONS, true),
    (WHERE, true),
    ("What happened", true),
    ("What was expected", false),
    ("How to see it", true),
];
const VERSIONS: &str = "Versions";
const WHERE: &str = "Where";

/// One place where a text breaks a rule. Holds none of its words.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct Finding {
    pub rule: Rule,
    /// The line of the file, counted from 1.
    pub line: usize,
    /// For a name, the word of the line it starts in, counted from 1. Words are
    /// what white space separates in the line as it's written.
    pub word: Option<usize>,
    pub what: &'static str,
}

/// The rules in the order they're applied.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Rule {
    Characters,
    Form,
    Shapes,
    Names,
    Copies,
}

impl Rule {
    pub fn name(self) -> &'static str {
        match self {
            Rule::Characters => "characters",
            Rule::Form => "form",
            Rule::Shapes => "shapes",
            Rule::Names => "names",
            Rule::Copies => "copies",
        }
    }
}

// ---------------------------------------------------------------------------
// The text

/// A text to check: a title and a body, or a comment, which starts with the
/// opening line and has no title.
pub struct Draft {
    title: Option<Line>,
    body: Vec<Line>,
}

/// A line and its number in the file. Without `Debug` on purpose.
#[derive(Clone)]
struct Line {
    no: usize,
    text: String,
}

impl Draft {
    pub fn parse(bytes: &[u8]) -> Result<Draft, Fault> {
        if bytes.len() > MAX_BYTES {
            return Err(Fault::usage(format!(
                "the text is longer than {} KiB",
                MAX_BYTES / 1024
            )));
        }
        let text =
            std::str::from_utf8(bytes).map_err(|_| Fault::usage("the text isn't valid UTF-8"))?;
        let mut lines = canonical(text)
            .split('\n')
            .enumerate()
            .map(|(i, l)| Line {
                no: i + 1,
                text: l.to_string(),
            })
            .skip_while(|l| l.text.is_empty())
            .collect::<Vec<_>>()
            .into_iter()
            .peekable();
        let Some(first) = lines.peek() else {
            return Err(Fault::usage("the text is empty"));
        };
        let title = if first.text == OPENING_LINE.trim_end() {
            None
        } else {
            lines.next()
        };
        Ok(Draft {
            title,
            body: lines.skip_while(|l| l.text.is_empty()).collect(),
        })
    }

    fn lines(&self) -> impl Iterator<Item = &Line> {
        self.title.iter().chain(&self.body)
    }
}

// ---------------------------------------------------------------------------
// What shirabe publishes

/// What the check knows of the plugin in use: its files, what they name, and
/// the two lists.
pub struct Published {
    root: PathBuf,
    files: BTreeSet<String>,
    skills: BTreeSet<String>,
    states: BTreeSet<String>,
    gates: BTreeSet<String>,
    commands: BTreeSet<String>,
    /// Longest first.
    invented: Vec<String>,
    /// Those with more in them than letters and digits, longest first.
    exempt_literals: Vec<String>,
    exempt: HashSet<String>,
}

impl Published {
    /// Read the plugin in `plugin`. `commands` are those the program's help
    /// lists, each with its full path, `roadmap populate` for one.
    pub fn read(plugin: &Path, commands: BTreeSet<String>) -> Result<Published, Fault> {
        let files = published_files(plugin)?;
        let read = |path: &str| {
            std::fs::read_to_string(plugin.join(path))
                .map_err(|_| Fault::broken(format!("the plugin's {path} can't be read")))
        };
        let mut skills = BTreeSet::new();
        let (mut states, mut gates) = (BTreeSet::new(), BTreeSet::new());
        for path in &files {
            let parts: Vec<&str> = path.split('/').collect();
            if let ["skills", skill, "SKILL.md"] = parts[..] {
                skills.insert(skill.to_string());
            }
            let template = parts.contains(&"koto-templates")
                && matches!(parts[0], "skills" | "koto-templates")
                && path.ends_with(".md")
                && !path.ends_with(".mermaid.md");
            if template {
                steps(&read(path)?, &mut states, &mut gates)
                    .ok_or_else(|| Fault::broken(format!("the plugin's {path} can't be read")))?;
            }
        }
        let listed = |path: &str| {
            list_entries(&read(path)?)
                .map_err(|no| Fault::broken(format!("{path}: line {no} isn't one literal text")))
        };
        let mut invented = listed("scripts/fault-report/invented-names.txt")?;
        invented.sort_by_key(|e| std::cmp::Reverse(e.len()));
        let mut words = listed("scripts/fault-report/exempt-words.txt")?;
        words.extend(skills.iter().cloned());
        words.sort_by_key(|e| std::cmp::Reverse(e.len()));
        Ok(Published {
            root: plugin.to_path_buf(),
            exempt: words.iter().map(|w| run_together(w)).collect(),
            exempt_literals: words
                .into_iter()
                .filter(|w| !w.bytes().all(|b| b.is_ascii_alphanumeric()))
                .collect(),
            files,
            skills,
            states,
            gates,
            commands,
            invented,
        })
    }

    pub(super) fn root(&self) -> &Path {
        &self.root
    }

    /// The lines of `draft` that aren't fixed by the form, with their numbers.
    /// An empty one is among them.
    pub(super) fn free_lines<'a>(&self, draft: &'a Draft) -> Vec<(usize, &'a str)> {
        let fixed = form(draft, self, &mut Vec::new());
        draft
            .lines()
            .filter(|l| !fixed.contains(&l.no))
            .map(|l| (l.no, l.text.as_str()))
            .collect()
    }

    /// Whether `text` is made only of invented names and shirabe's own names.
    pub(super) fn only_own_names(&self, text: &str) -> bool {
        let mut line = text.to_string();
        for entry in &self.invented {
            line = blank(&line, entry);
        }
        let mut commands: Vec<_> = self.commands.iter().collect();
        commands.sort_by_key(|c| std::cmp::Reverse(c.len()));
        for command in commands {
            line = blank(&line, &format!("shirabe {command}"));
        }
        without_published(&line, self).split_whitespace().all(|w| {
            let w = w.trim_matches(|c: char| !c.is_alphanumeric());
            w.is_empty()
                || w == "shirabe"
                || self.skills.contains(w)
                || self.states.contains(w)
                || self.gates.contains(w)
        })
    }

    /// The parts of `text`, which is in small letters, between the invented
    /// names in it. The first or the last is empty when a name stands there.
    pub(super) fn between_invented(&self, text: &str) -> Vec<String> {
        const HERE: char = '\0';
        let mut line = text.to_string();
        for entry in &self.invented {
            line = replace_whole(&line, &entry.to_ascii_lowercase(), HERE);
        }
        line.split(HERE)
            .map(|part| part.trim().to_string())
            .collect()
    }

    /// The published files as they were published, as far as this machine can
    /// tell: in a checkout, those somebody changed are left out.
    pub(super) fn unchanged_files(&self, by: Instant) -> Result<Vec<PathBuf>, Unread> {
        let mut changed = BTreeSet::new();
        if self.root.join(".git").symlink_metadata().is_ok() {
            let names = git(
                &self.root,
                &["diff", "--name-only", "--no-ext-diff", "-z", "HEAD"],
                by,
            )?;
            changed.extend(names.split('\0').map(str::to_string));
        }
        Ok(self
            .files
            .iter()
            .filter(|f| !changed.contains(*f))
            .map(|f| self.root.join(f))
            .filter(|f| f.is_file())
            .collect())
    }

    /// Whether `name` is a published `kind`, one of the words that may stand
    /// before a name under "Where".
    fn has(&self, kind: &str, name: &str) -> bool {
        let file_in = |folder: &str| {
            let (top, rest) = name.split_once('/').unwrap_or((name, ""));
            self.files.contains(name)
                && (top == folder
                    || (top == "skills"
                        && rest.split_once('/').is_some_and(|(_, r)| {
                            r.starts_with(&format!("{folder}/")) || r == "SKILL.md"
                        })))
        };
        match kind {
            "Skill" => self.skills.contains(name),
            "State" => self.states.contains(name),
            "Gate" => self.gates.contains(name),
            "Script" => file_in("scripts") && !name.ends_with(".md"),
            "Hook" => {
                let name = name.strip_prefix("hooks/").unwrap_or(name);
                !name.contains('/')
                    && (self.files.contains(&format!("hooks/{name}.sh"))
                        || self.files.contains(&format!("hooks/{name}")))
            }
            "Reference file" => file_in("references") && name.ends_with(".md"),
            "Command" => name
                .strip_prefix("shirabe ")
                .is_some_and(|c| self.commands.contains(c)),
            _ => false,
        }
    }
}

/// The entries of a list: one literal text a line, in ASCII, with single
/// spaces at most, and nothing a pattern would need. The error is the number
/// of the first line that's something else.
pub fn list_entries(list: &str) -> Result<Vec<String>, usize> {
    let mut seen = HashSet::new();
    let body = list.strip_suffix('\n').unwrap_or(list);
    body.split('\n')
        .enumerate()
        .map(|(i, line)| {
            let literal = line.bytes().any(|b| b.is_ascii_alphanumeric())
                && line
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b" ._-/@+:'#=".contains(&b))
                && line == line.trim()
                && !line.contains("  ")
                && !line.starts_with('#');
            if literal && seen.insert(line) {
                Ok(line.to_string())
            } else {
                Err(i + 1)
            }
        })
        .collect()
}

/// The paths of the plugin's files. In a checkout they're those git tracks,
/// so that a private file beside them doesn't count.
fn published_files(plugin: &Path) -> Result<BTreeSet<String>, Fault> {
    let unread = || Fault::broken("the plugin's files can't be listed");
    if plugin.join(".git").symlink_metadata().is_err() {
        let mut found = BTreeSet::new();
        walk(plugin, "", &mut found).map_err(|_| unread())?;
        return Ok(found);
    }
    let by = Instant::now() + PLUGIN_LIMIT;
    let all = git(plugin, &["ls-files", "-z"], by).map_err(|_| unread())?;
    Ok(all
        .split('\0')
        .filter(|p| !p.is_empty())
        .map(str::to_string)
        .collect())
}

fn walk(dir: &Path, below: &str, found: &mut BTreeSet<String>) -> std::io::Result<()> {
    for entry in std::fs::read_dir(dir)? {
        let entry = entry?;
        let path = format!("{below}{}", entry.file_name().to_string_lossy());
        let kind = entry.file_type()?;
        if kind.is_dir() {
            walk(&entry.path(), &format!("{path}/"), found)?;
        } else if kind.is_file() {
            found.insert(path);
        }
    }
    Ok(())
}

/// Add the states of a koto template and their gates.
fn steps(
    template: &str,
    states: &mut BTreeSet<String>,
    gates: &mut BTreeSet<String>,
) -> Option<()> {
    let (front, _) = template.strip_prefix("---\n")?.split_once("\n---")?;
    let docs = Yaml::load_from_str(front).ok()?;
    let all = docs.first()?.as_mapping_get("states")?.as_mapping()?;
    for (name, state) in all {
        states.insert(name.as_str()?.to_string());
        if let Some(own) = state.as_mapping_get("gates").and_then(|g| g.as_mapping()) {
            gates.extend(own.keys().filter_map(|k| k.as_str()).map(str::to_string));
        }
    }
    Some(())
}

// ---------------------------------------------------------------------------
// The check

/// What the check says about a text.
#[must_use]
pub struct Checked {
    /// By rule and line.
    pub found: Vec<Finding>,
    /// The sources that couldn't be read. With one of them missing nobody
    /// knows whether the text is clean.
    pub missing: Vec<&'static str>,
}

impl Checked {
    /// Whether everything was looked at and nothing was found.
    pub fn passed(&self) -> bool {
        self.found.is_empty() && self.missing.is_empty()
    }
}

/// The whole check of `draft`: against the plugin in use, the `names` that
/// [`Names::of_places`] finds for the same `places`, and for copied lines
/// against `places`, for `limit` at most.
pub fn check(
    draft: &Draft,
    published: &Published,
    names: &Names,
    places: &Places,
    limit: Duration,
) -> Checked {
    let mut found = by_its_words(draft, published, names);
    let copies = copies(draft, published, places, limit);
    found.extend(copies.found);
    let mut missing = Vec::new();
    for label in [&names.missing, &places.missing, &copies.missing]
        .into_iter()
        .flatten()
    {
        if !missing.contains(label) {
            missing.push(*label);
        }
    }
    Checked { found, missing }
}

/// What breaks a rule by its own words: characters, form, shapes and names.
fn by_its_words(draft: &Draft, published: &Published, names: &Names) -> Vec<Finding> {
    let mut found = Vec::new();
    characters(draft, &mut found);
    let fixed = form(draft, published, &mut found);
    let free: Vec<&Line> = draft.lines().filter(|l| !fixed.contains(&l.no)).collect();
    keys(draft, &mut found);
    for line in &free {
        for view in views(&line.text) {
            shapes(&view, published, |what| {
                found.push(Finding {
                    rule: Rule::Shapes,
                    line: line.no,
                    word: None,
                    what,
                })
            });
        }
    }
    listed_names(&free, published, names, &mut found);
    found.sort();
    found.dedup();
    found
}

/// A pattern of this file, compiled once.
macro_rules! pattern {
    ($text:expr) => {{
        static P: OnceLock<Regex> = OnceLock::new();
        P.get_or_init(|| Regex::new($text).expect("a pattern of this file"))
    }};
}

// Characters

const HIDDEN: &str = "a character that can't be seen or that steers what is seen";
const FOREIGN: &str = "a character outside the Latin alphabet and common signs";
const COMMENT: &str = "an HTML comment or declaration, which isn't shown";
const CODED: &str = "a character written as an HTML code";

fn characters(draft: &Draft, found: &mut Vec<Finding>) {
    let comment = pattern!(r"<[!?]");
    let coded = pattern!(r"&(#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]*);");
    for line in draft.lines() {
        let mut add = |what| {
            found.push(Finding {
                rule: Rule::Characters,
                line: line.no,
                word: None,
                what,
            })
        };
        for c in line.text.chars() {
            if c.is_control() || (c.is_whitespace() && c != ' ') || super::hidden_character(c) {
                add(HIDDEN);
            } else if !readable(c) {
                add(FOREIGN);
            }
        }
        if comment.is_match(&line.text) {
            add(COMMENT);
        }
        if coded.is_match(&line.text) {
            add(CODED);
        }
    }
}

/// Whether a reader can tell `c` from every other: ASCII, Latin letters with
/// their marks, and signs that no letter looks like. A letter of another
/// alphabet can pass for a Latin one, and a name written with it isn't found.
fn readable(c: char) -> bool {
    c.is_ascii()
        || is_mark(c)
        || latin(c).is_some()
        || matches!(
            c,
            '\u{a1}'..='\u{bf}'
                | '\u{2010}'..='\u{2027}'
                | '\u{2030}'..='\u{205e}'
                | '\u{20a0}'..='\u{20c0}'
                | '\u{2122}'
                | '\u{2190}'..='\u{23ff}'
                | '\u{2500}'..='\u{27bf}'
        )
}

pub(super) fn is_mark(c: char) -> bool {
    matches!(c, '\u{300}'..='\u{36f}')
}

/// The plain letter of each from U+00C0 to U+017F. `?` stands for one that's
/// written with two.
const LATIN: &str = concat!(
    "aaaaaa?ceeeeiiiidnooooo ouuuuy??aaaaaa?ceeeeiiiidnooooo ouuuuy?y",
    "aaaaaaccccccccddddeeeeeeeeeegggggggghhhhiiiiiiiiiiiijjkkklllllll",
    "lllnnnnnnnnnoooooo??rrrrrrssssssssttttttuuuuuuuuuuuuwwyyyzzzzzzs",
);

/// The same from U+1E00 to U+1EFF.
const LATIN_MORE: &str = concat!(
    "aabbbbbbccddddddddddeeeeeeeeeeffgghhhhhhhhhhiiiikkkkkkllllllllmm",
    "mmmmnnnnnnnnoooooooopppprrrrrrrrssssssssssttttttttuuuuuuuuuuvvvv",
    "wwwwwwwwwwxxxxyyzzzzzzhtwyasss?daaaaaaaaaaaaaaaaaaaaaaaaeeeeeeee",
    "eeeeeeeeiiiioooooooooooooooooooooooouuuuuuuuuuuuuuyyyyyyyyllvvyy",
);

/// The plain letters of a Latin letter with a mark or of a joined one, in
/// lower case. Two spellings of one name, composed or not, come out the same.
pub(super) fn latin(c: char) -> Option<&'static str> {
    let (table, first) = match c {
        '\u{c0}'..='\u{17f}' => (LATIN, 0xc0),
        '\u{1e00}'..='\u{1eff}' => (LATIN_MORE, 0x1e00),
        _ => return None,
    };
    Some(match c {
        'Æ' | 'æ' => "ae",
        'Œ' | 'œ' => "oe",
        'Þ' | 'þ' => "th",
        'ß' | 'ẞ' => "ss",
        _ => {
            let at = c as usize - first;
            &table[at..=at]
        }
    })
}

// Form

const NO_TITLE_FORM: &str = "the text after the title doesn't start with the opening line";
const OUT_OF_PLACE: &str = "a heading that isn't the next of the fields";
const TEXT_BEFORE: &str = "text between the opening line and the first field";
const FIELD_MISSING: &str = "the text ends and a field is missing";
const FIELD_EMPTY: &str = "a field without content";
const WHERE_FORM: &str =
    "a line under \"Where\" that isn't `- <kind>: <name>` with a kind the guide lists";
const NOT_PUBLISHED: &str = "a name under \"Where\" that shirabe's published files don't have";

/// Check the form, and return the numbers of the lines that are fixed or whose
/// content is shirabe's own: the opening line, the fields' names and the
/// published names under "Where". No later rule has to look at them.
fn form(draft: &Draft, published: &Published, found: &mut Vec<Finding>) -> HashSet<usize> {
    let mut fixed = HashSet::new();
    let mut add = |line, what| {
        found.push(Finding {
            word: None,
            rule: Rule::Form,
            line,
            what,
        })
    };
    let comment = draft.title.is_none();
    let last = draft.lines().last().map_or(1, |l| l.no);
    let mut lines = draft.body.iter().peekable();
    match lines.next_if(|l| l.text == OPENING_LINE.trim_end()) {
        Some(l) => {
            fixed.insert(l.no);
        }
        None => add(lines.peek().map_or(last, |l| l.no), NO_TITLE_FORM),
    }

    let mut next = 0;
    let mut field: Option<(&str, usize, bool)> = None;
    let mut fence: Option<(char, usize)> = None;
    for line in lines {
        let text = line.text.as_str();
        if let Some(mark) = fence_mark(text) {
            match fence {
                None => fence = Some((mark.0, mark.1)),
                Some((c, n)) if mark.0 == c && mark.1 >= n && mark.2 => fence = None,
                Some(_) => {}
            }
        } else if fence.is_none() && is_heading(text) {
            if let Some((_, no, false)) = field {
                add(no, FIELD_EMPTY);
            }
            let at = FIELDS
                .iter()
                .position(|(name, _)| text.strip_prefix("## ") == Some(name));
            // A comment has only some of the fields, but always the versions.
            let fits = at.is_some_and(|at| {
                if comment {
                    at >= next && FIELDS[at].1 && (next > 0 || at == 0)
                } else {
                    at == next
                }
            });
            match at.filter(|_| fits) {
                Some(at) => {
                    fixed.insert(line.no);
                    field = Some((FIELDS[at].0, line.no, false));
                    next = at + 1;
                }
                None => {
                    add(line.no, OUT_OF_PLACE);
                    field = Some(("", line.no, true));
                }
            }
            continue;
        }
        if text.is_empty() {
            continue;
        }
        match &mut field {
            None => add(line.no, TEXT_BEFORE),
            Some((name, _, filled)) => {
                *filled = true;
                if *name == WHERE {
                    match place(text, published) {
                        Ok(()) => {
                            fixed.insert(line.no);
                        }
                        Err(what) => add(line.no, what),
                    }
                }
            }
        }
    }
    if let Some((_, no, false)) = field {
        add(no, FIELD_EMPTY);
    }
    if next < if comment { 1 } else { FIELDS.len() } {
        add(last, FIELD_MISSING);
    }
    fixed
}

fn place(line: &str, published: &Published) -> Result<(), &'static str> {
    if line == MAY_BE_KOTO {
        return Ok(());
    }
    let (kind, name) = line
        .strip_prefix("- ")
        .and_then(|l| l.split_once(": "))
        .ok_or(WHERE_FORM)?;
    const KINDS: [&str; 7] = [
        "Skill",
        "State",
        "Gate",
        "Script",
        "Hook",
        "Reference file",
        "Command",
    ];
    if !KINDS.contains(&kind) {
        return Err(WHERE_FORM);
    }
    let bare = name
        .strip_prefix('`')
        .and_then(|n| n.strip_suffix('`'))
        .unwrap_or(name);
    if published.has(kind, bare) {
        Ok(())
    } else {
        Err(NOT_PUBLISHED)
    }
}

/// The sign and length of a fence of a code block, and whether it can close
/// one.
fn fence_mark(line: &str) -> Option<(char, usize, bool)> {
    let text = line.trim_start_matches(' ');
    if line.len() - text.len() > 3 {
        return None;
    }
    let c = text.chars().next().filter(|c| matches!(c, '`' | '~'))?;
    let rest = text.trim_start_matches(c);
    let n = text.len() - rest.len();
    (n >= 3 && !(c == '`' && rest.contains('`'))).then(|| (c, n, rest.trim().is_empty()))
}

/// Whether GitHub would show `line` as a heading, or make one of the line
/// before it.
fn is_heading(line: &str) -> bool {
    pattern!(r"^ {0,3}(#{1,6}( |$)|=+$|-+$|<[hH][1-6])").is_match(line)
}

// Shapes

/// Where a shape of [`KEYS`] comes from. Those of the two scripts are kept as
/// they stand there, so that a test can compare them.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeySource {
    /// `mb_scan_local` in `scripts/lib/misbehavior.jq`, which
    /// `scripts/misbehavior.sh` runs.
    Misbehavior,
    /// `scan_file` in `scripts/handoff-brief.sh`.
    HandoffBrief,
    Here,
}

/// What may stand before a shape of `scripts/misbehavior.sh`.
pub const BEFORE_MISBEHAVIOR: &str = "(^|[^A-Za-z0-9_-])";

/// The words by which `scripts/handoff-brief.sh` knows a setting that holds a
/// secret.
pub const SECRET_WORDS: &str = "KEY|TOKEN|SECRET|PASS|PWD|CREDENTIAL|AUTH";

/// The shapes of keys, tokens and passwords.
pub const KEYS: &[(KeySource, &str)] = &[
    (KeySource::Misbehavior, "gh[pousr]_[A-Za-z0-9]{20,}"),
    (KeySource::Misbehavior, "github_pat_[A-Za-z0-9_]{20,}"),
    (KeySource::Misbehavior, "sk-[A-Za-z0-9_-]{20,}"),
    (KeySource::Misbehavior, "xox[abprs]-[A-Za-z0-9-]{10,}"),
    (KeySource::Misbehavior, "AKIA[0-9A-Z]{16}"),
    (KeySource::HandoffBrief, "gh[pousr]_[A-Za-z0-9]{20,}"),
    (KeySource::HandoffBrief, "github_pat_[A-Za-z0-9_]{20,}"),
    (KeySource::HandoffBrief, "sk-ant-[A-Za-z0-9_-]{16,}"),
    (KeySource::HandoffBrief, "sk-(proj|svcacct|admin)-[A-Za-z0-9_-]{20,}"),
    (KeySource::HandoffBrief, "(AKIA|ASIA)[0-9A-Z]{16}"),
    (KeySource::HandoffBrief, "xox[abprs]-[A-Za-z0-9-]{10,}"),
    (KeySource::HandoffBrief, "glpat-[A-Za-z0-9_-]{20,}"),
    (KeySource::HandoffBrief, "npm_[A-Za-z0-9]{36}"),
    (KeySource::HandoffBrief, "AIza[0-9A-Za-z_-]{35}"),
    (KeySource::HandoffBrief, "(sk|rk)_live_[0-9A-Za-z]{20,}"),
    (
        KeySource::HandoffBrief,
        "-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY( BLOCK)?-----",
    ),
    (
        KeySource::HandoffBrief,
        r"eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}",
    ),
    (
        KeySource::HandoffBrief,
        "[Bb][Ee][Aa][Rr][Ee][Rr][[:space:]]+[A-Za-z0-9._~+/=-]{20,}",
    ),
    (
        KeySource::HandoffBrief,
        "[Aa]uthorization:[[:space:]]*(Basic|Token|token)[[:space:]]+[A-Za-z0-9._~+/=-]{8,}",
    ),
    (
        KeySource::HandoffBrief,
        "[A-Za-z][A-Za-z0-9+.-]*://[^/?#@[:space:]:]+:[^/?#@[:space:]]+@",
    ),
    (
        KeySource::HandoffBrief,
        r#""(private_key|private_key_id|client_secret|aws_secret_access_key|secret_access_key)"[[:space:]]*:"#,
    ),
    (
        KeySource::HandoffBrief,
        "[Aa][Ww][Ss]_[Ss][Ee][Cc][Rr][Ee][Tt]_[Aa][Cc][Cc][Ee][Ss][Ss]_[Kk][Ee][Yy][[:space:]]*[=:]",
    ),
    // GitLab's other tokens: runner, deploy, trigger, feed and the like.
    (KeySource::Here, "gl[a-z]{2,6}-[A-Za-z0-9_-]{20,}"),
    // A Slack token of an app, and an address that posts to a channel.
    (KeySource::Here, "xapp-[A-Za-z0-9-]{10,}"),
    (KeySource::Here, "hooks[.]slack[.]com/[A-Za-z]+/[A-Za-z0-9/]+"),
    (KeySource::Here, "ssh-(rsa|ed25519|dss) +AAAA[A-Za-z0-9+/=]+"),
    // A password written as one.
    (
        KeySource::Here,
        r"(?i)(pass(word|wd|phrase|code)?|pwd|secret|token|credentials?|api[ _-]?key|private[ _-]?key|access[ _-]?key)s?[\x22'`*]*[[:space:]]*(:|=+|[[:space:]]is[[:space:]]*:?)[[:space:]]*[\x22'`*]*[^[:space:]\x22'`*<]*[0-9][^[:space:]]*",
    ),
    (
        KeySource::Here,
        r"(?i)(password|passwd|passphrase|passcode|pwd|secret|api[ _-]?key)[\x22'`*]*[[:space:]]*[:=][[:space:]]*[\x22'`*]*[^[:space:]\x22'`*<]",
    ),
    (
        KeySource::Here,
        r"(?i)--(password|passwd|passphrase|token|secret|api-?key)[[:space:]=]+[^[:space:]<-]",
    ),
    // The same without a sign between, or the other way round.
    (
        KeySource::Here,
        r"(?i)\b(password|passwd|passphrase|passcode|pwd|secret|token|bearer)[[:space:]]+([a-z]+[0-9]|[0-9]+[a-z])[^[:space:]]*",
    ),
    (
        KeySource::Here,
        r"(?i)\b([a-z]+[0-9]|[0-9]+[a-z])[^[:space:]]*[[:space:]]+(is|was|as)[[:space:]]+([a-z]+[[:space:]]+)?(password|passwd|passphrase|passcode|pwd|secret|token)\b",
    ),
    (KeySource::Here, r"(?i)\bpin[[:space:]:=]+[0-9]{4,}"),
    (
        KeySource::Here,
        r"(?i)\b(pw|psw|passw|pword)[[:space:]]*[:=][[:space:]]*[^[:space:]<]",
    ),
    (KeySource::Here, "(sk|rk|pk)_(test|live)_[0-9A-Za-z]{10,}"),
    (KeySource::Here, "hf_[A-Za-z0-9]{20,}"),
];

const KEY: &str = "a key, a token or a password";

/// Look for keys in the text as it is, in what a reader sees of it, and once
/// more with its lines joined.
fn keys(draft: &Draft, found: &mut Vec<Finding>) {
    static ALL: OnceLock<Vec<Regex>> = OnceLock::new();
    let all = ALL.get_or_init(|| {
        KEYS.iter()
            .map(|(from, shape)| match from {
                KeySource::Misbehavior => format!("{BEFORE_MISBEHAVIOR}({shape})"),
                KeySource::HandoffBrief | KeySource::Here => shape.to_string(),
            })
            .chain([format!(
                "(?i)(^|[^A-Za-z0-9])[A-Z0-9_]*({SECRET_WORDS})[A-Z0-9_]*=[^[:space:]<]"
            )])
            .map(|p| Regex::new(&p).expect("a pattern of this file"))
            .collect()
    });
    let mut add = |line| {
        found.push(Finding {
            rule: Rule::Shapes,
            line,
            word: None,
            what: KEY,
        })
    };
    let mut joined = String::new();
    let mut starts = Vec::new();
    for line in draft.lines() {
        for view in views(&line.text) {
            if all.iter().any(|p| p.is_match(&view)) || random(&view) {
                add(line.no);
            }
        }
        starts.push((joined.len(), line.no));
        joined.push_str(line.text.trim_start_matches([' ', '>']));
    }
    // Only the shapes that start with a mark of their own: words that happen
    // to meet at a line's end make up the others too easily.
    for (from, shape) in KEYS.iter().filter(|(from, _)| *from != KeySource::Here) {
        for hit in Regex::new(shape)
            .expect("a pattern of this file")
            .find_iter(&joined)
        {
            let line = |at| starts.partition_point(|(start, _)| *start <= at) - 1;
            let (first, last) = (line(hit.start()), line(hit.end() - 1));
            // `sk-` ends many a word, `task-` for one. That's why the shapes
            // of `scripts/misbehavior.sh` need a sign before them. The start
            // of a line is as good as one.
            let apart = *from != KeySource::Misbehavior
                || starts[first].0 == hit.start()
                || !joined[..hit.start()].ends_with(|c: char| c.is_alphanumeric());
            if first != last && apart {
                add(starts[first].1);
            }
        }
    }
}

/// Whether `text` has a long run of letters and digits, which no word is.
fn random(text: &str) -> bool {
    text.split(|c: char| !(c.is_ascii_alphanumeric() || c == '+' || c == '='))
        .any(|run| {
            run.len() >= 32
                && run.bytes().any(|b| b.is_ascii_digit())
                && run.bytes().any(|b| b.is_ascii_alphabetic())
        })
}

/// A line as it stands and, when that's different, as GitHub shows it: without
/// the marks of Markdown and the tags of HTML that can stand inside a word.
pub(super) fn views(line: &str) -> Vec<String> {
    placed_views(line).into_iter().map(|v| v.text).collect()
}

/// The same with each sign as it's written.
pub(super) fn views_as_written(line: &str) -> Vec<String> {
    views_of(line, line.to_string())
        .into_iter()
        .map(|v| v.text)
        .collect()
}

/// One form of a line, and for each of its characters the word of the line as
/// it's written that has it, counted from 1.
#[derive(Clone)]
struct View {
    text: String,
    words: Vec<usize>,
}

impl View {
    /// Without what `pattern` matches, or without its group 1 when it has one.
    fn without(&self, pattern: &Regex) -> View {
        let mut cuts = pattern
            .captures_iter(&self.text)
            .filter_map(|found| found.get(1).or(found.get(0)))
            .map(|m| m.range())
            .peekable();
        let mut view = View {
            text: String::with_capacity(self.text.len()),
            words: Vec::with_capacity(self.words.len()),
        };
        for ((i, c), word) in self.text.char_indices().zip(&self.words) {
            while cuts.next_if(|cut| cut.end <= i).is_some() {}
            if cuts.peek().is_none_or(|cut| i < cut.start) {
                view.text.push(c);
                view.words.push(*word);
            }
        }
        view
    }
}

fn placed_views(line: &str) -> Vec<View> {
    views_of(line, line.chars().map(alike).collect())
}

/// `text` is `line`, character by character.
fn views_of(line: &str, text: String) -> Vec<View> {
    let mut number = 0;
    let mut space = true;
    let words = line.chars().map(|c| {
        number += usize::from(space && !c.is_whitespace());
        space = c.is_whitespace();
        number
    });
    let plain = View {
        words: words.collect(),
        text,
    };
    let shown = plain
        .without(pattern!(r"(\\)[[:punct:]]"))
        .without(pattern!(
            r"\]\([^)]*\)|\]\[[^\]]*\]|<[^<>]*>|\*+|`+|~~|[\[\]]"
        ));
    if shown.text == plain.text {
        vec![plain]
    } else {
        vec![plain, shown]
    }
}

/// The sign of ASCII that `c` looks like, or `c`.
pub(super) fn alike(c: char) -> char {
    match c {
        '\u{2010}'..='\u{2015}' | '\u{2043}' | '\u{2212}' => '-',
        '\u{2018}'..='\u{201b}' | '\u{2032}' => '\'',
        '\u{201c}'..='\u{201f}' | '\u{2033}' => '"',
        '\u{2024}' | '\u{b7}' | '\u{2027}' | '\u{22c5}' => '.',
        '\u{2044}' | '\u{2215}' | '\u{2571}' => '/',
        '\u{2216}' | '\u{2572}' => '\\',
        '\u{2236}' => ':',
        _ => c,
    }
}

const ADDRESS: &str = "a web address other than an issue or a published file of shirabe";
const EMAIL: &str = "an email address";
const MENTION: &str = "an `@name`";
const IP: &str = "an IP or hardware address";
const HOST: &str = "a host name, or a file name that isn't shirabe's";
const PATH: &str = "a path that isn't a published file of shirabe, or an `owner/repo` name";
const HASH: &str = "a commit hash or another long hexadecimal number";
const TIME: &str = "a time of day";
const NUMBER: &str = "the number of an issue, a pull request or a run";
const LONG: &str = "a telephone, account or other long number";

/// Look for shapes in one view of a line, taking out first what's allowed.
fn shapes(view: &str, published: &Published, mut add: impl FnMut(&'static str)) {
    let mut line = view.to_string();
    for entry in published.invented.iter().chain(&published.exempt_literals) {
        line = blank(&line, entry);
    }
    line = without_published(&line, published);

    let mut take = |line: &mut String, pattern: &Regex, what: &'static str| {
        if pattern.is_match(line) {
            add(what);
            *line = pattern.replace_all(line, " ").into_owned();
        }
    };
    take(
        &mut line,
        pattern!(r"(?i)[a-z][a-z0-9+.-]*://\S*|\bwww\.\S+|\bmailto:\S+"),
        ADDRESS,
    );
    take(
        &mut line,
        pattern!(r#"[^\s@<>"'`()\[\]]+@[\p{L}\p{N}_][^\s@<>"'`()\[\]]*"#),
        EMAIL,
    );
    take(&mut line, pattern!(r"@[\p{L}\p{N}_-][^\s@]*"), MENTION);
    take(
        &mut line,
        pattern!(r"(?i)\b[0-9]{1,3}([.-][0-9]{1,3}){3}\b|\b[0-9a-f]{2}([:-][0-9a-f]{2}){5}\b"),
        IP,
    );
    let v6 = pattern!(r"[0-9A-Fa-f:.]*:[0-9A-Fa-f:.]*:[0-9A-Fa-f.]*");
    if v6.find_iter(&line).any(|m| {
        let text = m.as_str().trim_end_matches('.');
        text.bytes().any(|b| b.is_ascii_hexdigit()) && text.parse::<std::net::Ipv6Addr>().is_ok()
    }) {
        add(IP);
    }
    if paths(&line, published) {
        add(PATH);
    }
    // A path's own dots say nothing more.
    let rest = pattern!(r"\S*[/\\]\S*").replace_all(&line, " ");
    let host = pattern!(r"(?i)([\p{L}\p{N}_-]+\.)+([a-z]{2,24}|xn--[a-z0-9-]+)\b");
    let named = |name: &str| {
        published
            .files
            .iter()
            .any(|f| f.rsplit('/').next() == Some(name))
    };
    if host.find_iter(&rest).any(|m| !named(m.as_str()))
        // With a port: the common short ones, and every long one.
        || pattern!(
            r"\b[A-Za-z][A-Za-z0-9-]*:(2[1-5]|53|80|110|143|389|443|465|587|636|873|99[35]|[0-9]{4,5})\b"
        )
        .is_match(&rest)
    {
        add(HOST);
    }
    let hash = |run: &str| {
        (7..=128).contains(&run.len())
            && run.bytes().all(|b| b.is_ascii_hexdigit())
            && (run.len() >= 8 || run.bytes().any(|b| b.is_ascii_digit()))
    };
    if line
        .split(|c: char| !c.is_ascii_alphanumeric())
        .any(|run| hash(run) && !run.bytes().all(|b| b.is_ascii_digit()))
    {
        add(HASH);
    }
    if pattern!(
        r"(?i)(^|[^0-9])([01]?[0-9]|2[0-4])[:h][0-5][0-9]([^0-9]|$)|\b[0-9]{1,2}\s?([ap]\.?m\b|o'clock)|\bT?[0-2][0-9][0-5][0-9]([0-5][0-9])?Z\b|\bat\s([01][0-9]|2[0-3])\.[0-5][0-9]\b"
    )
    .is_match(&line)
    {
        add(TIME);
    }
    if pattern!(
        concat!(
            r"(?i)#[0-9]|(^|[\s(])![0-9]|",
            r"\b(issues?|bugs?|prs?|mrs?|pulls?|pull requests?|merge requests?|tickets?|gh)[\s:#=_(!-]*((no|nr)\.?|number|id)?[\s:#=_(!-]*[0-9]|",
            r"\b[0-9]+(st|nd|rd|th)\s(issue|bug|pr|mr|pull|merge|ticket|run|job|build|pipeline)\b|",
            r"\b(runs?|jobs?|builds?|pipelines?|workflows?|sessions?)[\s:#=_(-]*((no|nr)\.|number|id|[:#=(])[\s:#=_-]*[0-9]|",
            r"\b(runs?|jobs?|builds?|pipelines?)\s[0-9]{3,}|",
            r"[0-9]{6,}"
        )
    )
    .is_match(&line)
        || pattern!(r"\b[A-Z][A-Z0-9]{1,9}-[0-9]+\b").is_match(&line)
    {
        add(NUMBER);
    }
    // In groups, as such numbers are written. A date has eight digits.
    if pattern!(r"[0-9](?:[ ().-]{0,3}[0-9]){8,}").is_match(&line) {
        add(LONG);
    }
}

/// `line` with every whole occurrence of `entry` replaced by a blank. It's no
/// whole one when a letter or digit, or one of `.-_/@+` and a few more signs,
/// joins more text to it, or when an `@` before it calls somebody.
fn blank(line: &str, entry: &str) -> String {
    replace_whole(line, entry, ' ')
}

fn replace_whole(line: &str, entry: &str, with: char) -> String {
    const JOINS: &str = ".-_/@+\\%~?#&=:";
    let word = |c: char| c.is_alphanumeric() || c == '_';
    let joined = |mut outside: Box<dyn Iterator<Item = char> + '_>| match outside.next() {
        Some(c) if word(c) => true,
        Some(c) if JOINS.contains(c) => {
            outside.next().is_some_and(|d| word(d) || JOINS.contains(d))
        }
        _ => false,
    };
    let mut out = String::with_capacity(line.len());
    let mut at = 0;
    for (start, _) in line.match_indices(entry) {
        let end = start + entry.len();
        if line[..start].ends_with('@')
            || joined(Box::new(line[..start].chars().rev()))
            || joined(Box::new(line[end..].chars()))
        {
            continue;
        }
        out.push_str(&line[at..start]);
        out.push(with);
        at = end;
    }
    out.push_str(&line[at..]);
    out
}

/// A run of characters a path or an address can have.
fn chunks(line: &str) -> impl Iterator<Item = std::ops::Range<usize>> + '_ {
    pattern!(r#"[^\s"'`<>()\[\],;|]+"#)
        .find_iter(line)
        .map(|m| {
            let text = m.as_str();
            let start = text.len() - text.trim_start_matches(['*', '_']).len();
            let end = text.trim_end_matches(['.', ':', '!', '?', '*', '_']).len();
            m.start() + start.min(end)..m.start() + end
        })
}

/// `line` without the links that are allowed, the published files and the
/// commands that start a skill.
fn without_published(line: &str, published: &Published) -> String {
    blank_published(line, published, |_| 1)
}

/// The same with `blanks` of a chunk's length in its place.
fn blank_published(line: &str, published: &Published, blanks: fn(usize) -> usize) -> String {
    let mut out = line.to_string();
    for at in chunks(line).collect::<Vec<_>>().into_iter().rev() {
        let chunk = &line[at.clone()];
        if own(chunk, published) {
            out.replace_range(at, &" ".repeat(blanks(chunk.chars().count())));
        }
    }
    out
}

/// Whether `chunk` as a whole is an allowed link, a published file or a
/// command that starts a skill.
fn own(chunk: &str, published: &Published) -> bool {
    if let Some(rest) = chunk.strip_prefix("https://github.com/tsukumogami/shirabe/") {
        if pattern!(r"^issues/[1-9][0-9]{0,6}(#issuecomment-[1-9][0-9]{0,11})?$").is_match(rest) {
            return true;
        }
        return pattern!(
            r"^blob/v[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}/([^#?]+)(#L[0-9]{1,6}(-L[0-9]{1,6})?)?$"
        )
        .captures(rest)
        .is_some_and(|c| published.files.contains(&c[1]));
    }
    if let Some(command) = chunk.strip_prefix('/') {
        let skill = command.strip_prefix("shirabe:").unwrap_or(command);
        return published.skills.contains(skill);
    }
    let path = chunk
        .strip_prefix("${CLAUDE_PLUGIN_ROOT}/")
        .or_else(|| chunk.strip_prefix("$CLAUDE_PLUGIN_ROOT/"))
        .unwrap_or(chunk);
    let path = pattern!(r":[0-9]{1,5}(-[0-9]{1,5})?$").replace(path, "");
    path.contains('/') && published.files.contains(path.as_ref())
}

/// Whether `line` has a path or an `owner/repo` name.
fn paths(line: &str, published: &Published) -> bool {
    chunks(line).any(|at| {
        let chunk = &line[at];
        let small = |part: &str| (1..=2).contains(&part.len()) && part.parse::<u8>().is_ok();
        let fraction = chunk
            .split_once('/')
            .is_some_and(|(a, b)| small(a) && small(b));
        chunk.contains('/')
            && chunk.chars().any(char::is_alphanumeric)
            && !fraction
            && !own(chunk, published)
    }) || pattern!(r#"(^|[\s"'`(=:])(~[A-Za-z]|[A-Za-z]:\\|\\\\[\w.-])|[\w.-]{2,}\\[\w.-]{2,}"#)
        .is_match(line)
}

// Names

const PICK_ANOTHER: &str =
    "an invented name that something on this machine has too; pick another one";

/// What stands between an atom and the one before it.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Gap {
    /// Nothing, a sign, or the end of a line.
    Joined,
    /// White space.
    Space,
}

/// The smallest piece of a word: letters or digits up to a sign, white space,
/// a change from one to the other or a capital that starts a new word.
struct Atom {
    text: String,
    gap: Gap,
    line: usize,
    /// The character of the line it starts with.
    at: usize,
    /// The number of the word it's in, counted without the capitals.
    word: usize,
}

fn atoms<'a>(lines: impl Iterator<Item = (usize, &'a str)>) -> Vec<Atom> {
    let mut out: Vec<Atom> = Vec::new();
    let mut word = 0;
    for (no, line) in lines {
        let (places, chars): (Vec<usize>, Vec<char>) = line
            .chars()
            .enumerate()
            .filter(|(_, c)| !is_mark(*c))
            .unzip();
        let mut gap = Gap::Joined;
        // Whether the last character belongs to the last atom.
        let mut open = false;
        for (i, &c) in chars.iter().enumerate() {
            let plain = latin(c).map_or_else(
                || c.to_lowercase().collect::<String>(),
                |l| l.trim().to_string(),
            );
            if !c.is_alphanumeric() || plain.is_empty() {
                if c.is_whitespace() {
                    gap = Gap::Space;
                }
                open = false;
                continue;
            }
            let turn = open && c.is_numeric() != chars[i - 1].is_numeric();
            let capital = open
                && c.is_uppercase()
                && (!chars[i - 1].is_uppercase()
                    || chars.get(i + 1).is_some_and(|n| n.is_lowercase()));
            if !open {
                word += 1;
            }
            if open && !capital && !turn {
                out.last_mut().expect("an open atom").text.push_str(&plain);
            } else {
                out.push(Atom {
                    text: plain,
                    gap: if open { Gap::Joined } else { gap },
                    line: no,
                    at: places[i],
                    word,
                });
                gap = Gap::Joined;
            }
            open = true;
        }
    }
    out
}

/// A name without its signs, marks and capitals.
fn run_together(name: &str) -> String {
    atoms([(0, name)].into_iter())
        .into_iter()
        .map(|a| a.text)
        .collect()
}

/// `text` with the letters and digits that are taken for each other made one.
fn look_alike(text: &str) -> String {
    text.chars()
        .map(|c| match c {
            '0' => 'o',
            '1' | 'i' => 'l',
            '3' => 'e',
            '4' => 'a',
            '5' => 's',
            '7' => 't',
            '8' => 'b',
            _ => c,
        })
        .collect::<String>()
        .replace("rn", "m")
        .replace("vv", "w")
}

/// The shortest name that is also looked for with look-alike letters.
const LOOK_ALIKE_FROM: usize = 4;

/// Look for the names of `names` in the lines `free`.
fn listed_names(free: &[&Line], published: &Published, names: &Names, found: &mut Vec<Finding>) {
    struct Wanted {
        what: &'static str,
        /// Where the name's own parts end.
        ends: BTreeSet<usize>,
    }
    let mut wanted: HashMap<String, Wanted> = HashMap::new();
    let mut invented = HashSet::new();
    for entry in &published.invented {
        invented.insert(run_together(entry));
        invented.extend(
            atoms([(0, entry.as_str())].into_iter())
                .into_iter()
                .map(|a| a.text),
        );
    }
    for (name, what) in &names.found {
        let parts = atoms(name.split('\n').map(|l| (0, l)));
        let whole: String = parts.iter().map(|a| a.text.as_str()).collect();
        if whole.is_empty() || published.exempt.contains(&whole) {
            continue;
        }
        let what = if invented.contains(&whole) {
            PICK_ANOTHER
        } else {
            what
        };
        let entry = wanted.entry(whole).or_insert_with(|| Wanted {
            what,
            ends: BTreeSet::new(),
        });
        let mut end = 0;
        for part in &parts {
            end += part.text.len();
            entry.ends.insert(end);
        }
    }
    let longest = wanted.keys().map(String::len).max().unwrap_or(0);
    let similar: HashMap<String, &'static str> = wanted
        .iter()
        .filter(|(name, _)| {
            name.len() >= LOOK_ALIKE_FROM && !name.bytes().all(|b| b.is_ascii_digit())
        })
        .map(|(name, w)| (look_alike(name), w.what))
        .collect();

    let mut views_of: BTreeMap<usize, BTreeMap<usize, View>> = BTreeMap::new();
    for line in free {
        let views = placed_views(&line.text);
        let last = views.last().expect("a line has a view").clone();
        for i in 0..2 {
            let mut view = views.get(i).unwrap_or(&last).clone();
            // Every character stays where it is.
            view.text = blank_published(&view.text, published, |length| length);
            views_of.entry(i).or_default().insert(line.no, view);
        }
    }
    for lines in views_of.values() {
        let text = atoms(lines.iter().map(|(no, v)| (*no, v.text.as_str())));
        let mut words: HashMap<usize, String> = HashMap::new();
        for atom in &text {
            words.entry(atom.word).or_default().push_str(&atom.text);
        }
        for first in 0..text.len() {
            let mut run = String::new();
            // Where white space stands in the run, and whether each piece is
            // an ordinary word.
            let mut spaces = Vec::new();
            let mut plain = true;
            for (n, atom) in text[first..].iter().enumerate() {
                if n > 0 && atom.gap == Gap::Space {
                    spaces.push(run.len());
                }
                plain &= published.exempt.contains(&atom.text);
                run.push_str(&atom.text);
                // `rn` for `m` makes a run longer than the name.
                if run.len() > 2 * longest {
                    break;
                }
                let what = match wanted.get(&run) {
                    // White space where the name has none makes other words of
                    // it only when all of them are ordinary ones.
                    Some(w) if plain && !spaces.iter().all(|s| w.ends.contains(s)) => continue,
                    Some(w) => w.what,
                    None if !spaces.is_empty() || published.exempt.contains(&run) => continue,
                    None => match similar.get(&look_alike(&run)) {
                        Some(what) => what,
                        None => continue,
                    },
                };
                // `hub` in `GitHub`, which is a word of its own.
                let word = &words[&text[first].word];
                let inside = atom.word == text[first].word && run.len() < word.len();
                if inside && published.exempt.contains(word) {
                    continue;
                }
                found.push(Finding {
                    rule: Rule::Names,
                    line: text[first].line,
                    word: Some(lines[&text[first].line].words[text[first].at]),
                    what,
                });
            }
        }
    }
}
