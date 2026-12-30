//! Which words of a new question a person can't look up from the prompt: ids,
//! hashes, file paths, names of files and scripts, error codes, and names from
//! the code such as `retry_limit`.
//! `raise` refuses them ([`check`]).
//!
//! A check that refuses ordinary words gets worked around, so a word that
//! could be ordinary passes: a link, `#123`, `owner/repo#123`, a version
//! number, a hyphenated word, `and/or`, a branch-like phrase, a tool's name.
//! Two kinds of tool's name are refused all the same: one in lowercase with
//! underscores, and one that ends like a script or a file and isn't in
//! [`SITES`].

use regex::Regex;
use serde_json::{json, Value};
use std::sync::OnceLock;

pub mod released;

/// The most words a refusal names; the rest are counted.
const MOST_NAMED: usize = 10;

/// What a refused word is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Run,
    Decision,
    Hash,
    Path,
    File,
    Script,
    Error,
    Code,
}

/// Every kind, in the order the advice is given.
const KINDS: [Kind; 8] = [
    Kind::Run,
    Kind::Decision,
    Kind::Hash,
    Kind::Path,
    Kind::File,
    Kind::Script,
    Kind::Error,
    Kind::Code,
];

impl Kind {
    /// The kind as the refusal's JSON names it.
    fn key(self) -> &'static str {
        match self {
            Kind::Run => "run-id",
            Kind::Decision => "decision-id",
            Kind::Hash => "hash",
            Kind::Path => "file-path",
            Kind::File => "file-name",
            Kind::Script => "script-name",
            Kind::Error => "error-code",
            Kind::Code => "code-name",
        }
    }

    /// What the word is, as the refusal says it.
    fn name(self) -> &'static str {
        match self {
            Kind::Run => "a run's or session's id",
            Kind::Decision => "a decision's id",
            Kind::Hash => "a hash",
            Kind::Path => "a file path",
            Kind::File => "a file's name",
            Kind::Script => "a script's name",
            Kind::Error => "an error code",
            Kind::Code => "a name from the code",
        }
    }

    /// What to say in its place.
    fn instead(self) -> &'static str {
        match self {
            Kind::Run => "whose work it is and what it is about",
            Kind::Decision => "what was asked or decided",
            Kind::Hash => "what the change does",
            Kind::Path | Kind::File => "what the file holds",
            Kind::Script => "what the script does",
            Kind::Error => "what went wrong",
            Kind::Code => "what it stands for",
        }
    }
}

/// One refused word, and the part that holds it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Found {
    pub part: String,
    pub word: String,
    pub kind: Kind,
}

impl Found {
    pub fn to_json(&self) -> Value {
        json!({"part": self.part, "word": self.word, "kind": self.kind.key()})
    }
}

/// Endings of a script's name.
const SCRIPT_ENDINGS: [&str; 7] = ["sh", "bash", "zsh", "py", "rb", "ps1", "bats"];
/// Endings that make a word a file's name on their own.
const FILE_ENDINGS: [&str; 9] = [
    "md", "json", "jsonl", "toml", "yaml", "yml", "rs", "go", "lock",
];
/// Endings that tools' names have too (`Node.js`, `vercel/next.js`), so they
/// make a path only below two folders.
const OTHER_ENDINGS: [&str; 20] = [
    "js", "ts", "tsx", "jsx", "txt", "log", "html", "css", "sql", "c", "h", "java", "swift", "ini",
    "cfg", "conf", "jq", "csv", "xml", "tsv",
];
/// Sites and tools whose names end as a file's does.
const SITES: [&str; 19] = [
    "diesel.rs",
    "acme.sh",
    "charm.sh",
    "roadmap.sh",
    "discord.py",
    "web.py",
    "obsidian.md",
    "docs.rs",
    "lib.rs",
    "crates.rs",
    "serde.rs",
    "starship.rs",
    "tokio.rs",
    "astral.sh",
    "brew.sh",
    "formulae.brew.sh",
    "bun.sh",
    "esm.sh",
    "ohmyz.sh",
];

fn re(cell: &'static OnceLock<Regex>, pattern: &str) -> &'static Regex {
    cell.get_or_init(|| Regex::new(pattern).expect("the pattern compiles"))
}

macro_rules! matches_re {
    ($pattern:expr, $s:expr) => {{
        static RE: OnceLock<Regex> = OnceLock::new();
        re(&RE, $pattern).is_match($s)
    }};
}

/// Marks that can stand around a word without being part of it.
fn is_mark(c: char) -> bool {
    matches!(
        c,
        '`' | '\''
            | '"'
            | '('
            | ')'
            | '['
            | ']'
            | '{'
            | '}'
            | '<'
            | '>'
            | ','
            | ';'
            | ':'
            | '!'
            | '?'
            | '*'
            | '|'
            | '\u{2013}'
            | '\u{2014}'
            | '\u{2018}'
            | '\u{2019}'
            | '\u{201c}'
            | '\u{201d}'
            | '\u{2026}'
    )
}

/// Marks two words can be joined by with no blank between them.
fn joins(c: char) -> bool {
    is_mark(c) && !matches!(c, '\'' | '\u{2019}' | ':' | '*' | '?' | '!')
}

fn bare(s: &str) -> &str {
    // A leading full stop stays: `./x` and `../x` are paths.
    s.trim_start_matches(is_mark)
        .trim_end_matches(|c| is_mark(c) || c == '.')
}

/// `word` without the `'s` that makes it a possessive.
fn owner(word: &str) -> &str {
    word.strip_suffix("'s")
        .or_else(|| word.strip_suffix("\u{2019}s"))
        .unwrap_or(word)
}

/// The ending of a file's name: what follows its last full stop, when
/// something stands before it.
fn ending(name: &str) -> Option<String> {
    let (stem, end) = name.rsplit_once('.')?;
    (!stem.trim_matches('.').is_empty()).then(|| end.to_ascii_lowercase())
}

/// Whether `s` is lowercase hex with both a digit and a letter, of a length
/// a hash or its short form has. A number with an exponent, a day of
/// December or February and the key type `ed25519` read the same and aren't one.
fn is_hash(s: &str) -> bool {
    matches_re!(r"^[0-9a-f]{7,64}$", s)
        && s.contains(|c: char| c.is_ascii_digit())
        && s.contains(|c: char| c.is_ascii_lowercase())
        && !matches_re!(r"^(\d+e\d+|\d*(dec|feb)\d*|ed25519)$", s)
}

/// What `w`, a word with the marks around it taken off, is when it is refused.
fn kind_of(w: &str) -> Option<Kind> {
    if w.is_empty()
        || matches_re!(r"^([\w.-]+/)?[\w.-]*#\d+$", w)
        // A mail address.
        || matches_re!(r"^[\w.+-]+@[\w-]+(\.[\w-]+)*\.[A-Za-z]+$", w)
        // A person's or team's handle.
        || matches_re!(r"^@[a-z]+(_[a-z]+)+$", w)
    {
        return None;
    }
    // koto fills an id up with zeros. Twelve digits that start with another
    // one are something else, such as a cloud account's number.
    if matches_re!(r"([/:]|^)0\d{11}$", w)
        || (matches_re!(r"^#[0-9a-f]{11}$", w) && w.contains(|c: char| c.is_ascii_lowercase()))
    {
        return Some(Kind::Decision);
    }
    let segments: Vec<&str> = w.split('/').collect();
    let folders = segments.len() - 1;
    // An address written without its scheme.
    if folders > 0
        && matches_re!(
            r"(?i)^[a-z0-9-]+(\.[a-z0-9-]+)*\.(com|org|net|io|dev|app|ai|sh|rs)$",
            segments[0]
        )
    {
        return None;
    }
    if matches_re!(
        r"(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",
        w
    ) || matches_re!(r"\d{8}T\d{6}Z", w)
        || matches_re!(r"(^|_)issue_\d+", w)
    {
        return Some(Kind::Run);
    }

    // A line number or a heading after the name changes nothing.
    static AFTER: OnceLock<Regex> = OnceLock::new();
    let name = re(&AFTER, r"(#.*|(:\d+)+(-\d+)?)$").replace(segments[folders], "");
    let end = ending(&name).filter(|_| !SITES.contains(&name.to_ascii_lowercase().as_str()));
    let ends_in = |endings: &[&str]| end.as_deref().is_some_and(|e| endings.contains(&e));
    if ends_in(&SCRIPT_ENDINGS) {
        return Some(Kind::Script);
    }
    let filled = segments.iter().filter(|s| !s.is_empty()).count();
    let rooted = match segments[0] {
        "" => filled > 1,
        "~" | "." | ".." => folders > 0,
        _ => false,
    };
    if rooted || matches_re!(r"^[A-Za-z]:\\", w) {
        return Some(Kind::Path);
    }
    if ends_in(&FILE_ENDINGS) {
        return Some(if folders > 0 { Kind::Path } else { Kind::File });
    }
    // `React/Vue/Next.js` is a list of names, not a path.
    let names = segments
        .iter()
        .all(|s| s.starts_with(|c: char| c.is_ascii_uppercase()));
    if folders > 1 && ends_in(&OTHER_ENDINGS) && !(names && ends_in(&["js"])) {
        return Some(Kind::Path);
    }

    static SPLIT: OnceLock<Regex> = OnceLock::new();
    for piece in re(&SPLIT, r"\.\.+|[@:=]").split(w) {
        if piece.split('/').any(|p| is_hash(bare(p))) {
            return Some(Kind::Hash);
        }
        if matches_re!(
            r"^(ERR_\w+|E\d{4}|SC\d{4}|E(CONNREFUSED|CONNRESET|NOENT|ACCES|PERM|EXIST|TIMEDOUT|PIPE|INVAL))$",
            bare(piece)
        ) {
            return Some(Kind::Error);
        }
        // `snake_case` is what that way of writing is called.
        if bare(piece) != "snake_case" && matches_re!(r"^[a-z]+(_[a-z]+)+$", bare(piece)) {
            return Some(Kind::Code);
        }
    }
    None
}

/// The refused words of `text`, in the order they stand.
fn in_text(text: &str) -> Vec<(String, Kind)> {
    static EXIT: OnceLock<Regex> = OnceLock::new();
    // Zero says that nothing went wrong.
    let mut out: Vec<(usize, String, Kind)> = re(&EXIT, r"(?i)\bexit (code|status) [1-9]\d*\b")
        .find_iter(text)
        .map(|m| (m.start(), m.as_str().to_string(), Kind::Error))
        .collect();
    for token in text.split_whitespace() {
        // The word's place in the text, to keep the order.
        let at = token.as_ptr() as usize - text.as_ptr() as usize;
        if token.contains("://") {
            continue;
        }
        for word in token.split(joins).map(|w| owner(bare(w))) {
            if let Some(kind) = kind_of(word) {
                out.push((at, word.to_string(), kind));
            }
        }
    }
    out.sort_by_key(|(at, ..)| *at);
    out.into_iter()
        .map(|(_, word, kind)| (word, kind))
        .collect()
}

/// The refused words of `parts`, each part given by its name and its text. A
/// word that stands twice in one part is named once.
pub fn check<'a>(parts: impl IntoIterator<Item = (String, &'a str)>) -> Vec<Found> {
    let mut out: Vec<Found> = Vec::new();
    for (part, text) in parts {
        for (word, kind) in in_text(text) {
            let found = Found {
                part: part.clone(),
                word,
                kind,
            };
            if !out.contains(&found) {
                out.push(found);
            }
        }
    }
    out
}

/// What the refusal says: each word, its part, and how to put it. `carries`
/// says that the caller named a stored question; one that didn't is told that
/// it can.
pub fn message(found: &[Found], carries: bool) -> String {
    let named: Vec<String> = found
        .iter()
        .take(MOST_NAMED)
        .map(|f| format!("`{}` in `{}` ({})", f.word, f.part, f.kind.name()))
        .collect();
    let more = match found.len().saturating_sub(MOST_NAMED) {
        0 => String::new(),
        n => format!(", and {n} more"),
    };
    let mut advice: Vec<String> = Vec::new();
    for kind in KINDS {
        let line = format!("for {}, {}", kind.name(), kind.instead());
        if found.iter().any(|f| f.kind == kind) {
            advice.push(line);
        }
    }
    let again = if carries {
        ""
    } else {
        " A question that was already asked can be raised again as it stands: name it with `--carries`."
    };
    format!(
        "The person sees only the prompt and can't look these up: {}{more}. Say what each thing is, not its code: {}. A link to a pull request or an issue, `#123` and `owner/repo#123` are fine, and a command to run goes in `command`.{again}",
        named.join(", "),
        advice.join("; ")
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn kinds(text: &str) -> Vec<(String, Kind)> {
        in_text(text)
    }

    /// Each kind: texts that hold it, with the word the refusal names.
    #[test]
    fn each_kind_is_found_and_the_word_is_named() {
        for (kind, text, word) in [
            (
                Kind::Run,
                "The run acme_widgets_issue_12 is held",
                "acme_widgets_issue_12",
            ),
            (Kind::Run, "The run issue_12-r2 is held", "issue_12-r2"),
            (
                Kind::Run,
                concat!("Ask 01234567-89ab-", "cdef-0123-", "456789abcdef first"),
                concat!("01234567-89ab-", "cdef-0123-", "456789abcdef"),
            ),
            (
                Kind::Run,
                "The run widgets-20260102T030405Z stopped",
                "widgets-20260102T030405Z",
            ),
            (
                Kind::Decision,
                "As manager-k/000000000012 says",
                "manager-k/000000000012",
            ),
            (Kind::Decision, "See (000000000022).", "000000000022"),
            (Kind::Decision, "It follows #f3d1a870552.", "#f3d1a870552"),
            (Kind::Hash, "Tested at 9f3c2ab, and it passed", "9f3c2ab"),
            (
                Kind::Hash,
                "Pinned to widgets@9f3c2ab41.",
                "widgets@9f3c2ab41",
            ),
            (
                Kind::Hash,
                "Between 9f3c2ab..4d5e6f7 it broke",
                "9f3c2ab..4d5e6f7",
            ),
            (
                Kind::Path,
                "It is in ~/widgets/settings now",
                "~/widgets/settings",
            ),
            (Kind::Path, "Look at ./build first", "./build"),
            (Kind::Path, "Look at ../widgets first", "../widgets"),
            (
                Kind::Path,
                "It lies in /srv/ws/instance-9.",
                "/srv/ws/instance-9",
            ),
            (
                Kind::Path,
                "See docs/guides/install.md:12",
                "docs/guides/install.md:12",
            ),
            (
                Kind::Path,
                "See docs/install.md#linux",
                "docs/install.md#linux",
            ),
            (
                Kind::Path,
                "The page site/src/index.js broke",
                "site/src/index.js",
            ),
            (Kind::Path, r"It is in C:\widgets now", r"C:\widgets"),
            (Kind::File, "Change `README.md` too", "README.md"),
            (Kind::File, "Cargo.lock moved", "Cargo.lock"),
            (Kind::Script, "The suite run-all.sh fails", "run-all.sh"),
            (Kind::Script, "Both (a.sh,scripts/b.py) fail", "a.sh"),
            (Kind::Code, "Raise the retry_limit first", "retry_limit"),
            (Kind::Code, "It is marked ready_to_merge.", "ready_to_merge"),
            (Kind::Code, "Install acme_linter too", "acme_linter"),
            (
                Kind::Code,
                "It says state=ready_to_merge",
                "state=ready_to_merge",
            ),
            (Kind::Script, "It is run-all.sh's output", "run-all.sh"),
            (Kind::Hash, "It is 9f3c2ab\u{2019}s test", "9f3c2ab"),
            (Kind::Error, "The build stops at E0432", "E0432"),
            (Kind::Error, "The server says ECONNREFUSED", "ECONNREFUSED"),
            (
                Kind::Error,
                "It ends with ERR_MODULE_NOT_FOUND",
                "ERR_MODULE_NOT_FOUND",
            ),
            (
                Kind::Error,
                "The check ends with exit code 2 here",
                "exit code 2",
            ),
            (Kind::Error, "It ends with exit status 2", "exit status 2"),
            (Kind::Error, "The linter reports SC2086 twice", "SC2086"),
            // The same words without what lets them pass below.
            (Kind::Code, "Ask jane_doe about it", "jane_doe"),
            (
                Kind::Decision,
                "It follows acme:000000000012",
                "acme:000000000012",
            ),
        ] {
            let found = kinds(text);
            assert_eq!(
                found.first(),
                Some(&(word.to_string(), kind)),
                "{text}: {found:?}"
            );
        }
    }

    #[test]
    fn similar_ordinary_words_pass() {
        for text in [
            // Links, references and addresses.
            "https://github.com/acme/widgets/pull/12 and (https://github.com/acme/widgets/issues/3).",
            "The notes at https://example.com/a/run.sh and [the page](https://example.com/x.md)",
            "https://github.com/acme/widgets/commit/9f3c2ab41 and tsuku.dev/install.sh",
            "#3314, widgets#2981 and acme/widgets#12, in acme/widgets",
            // Numbers, versions and dates.
            "v0.62.0, 1.94.1, 24.04, 1.0.0-rc.1 and 1234567",
            "2026-12-15 at 13:16Z, 12dec2026, 1e100000 and 123456789012",
            "acme/widgets.rs#12's worker, acme/deploy.sh#3\u{2019}s and Node.js's",
            "arn:aws:iam::123456789012, acme/123456789012 and acme:123456789012",
            "john_doe@example.com, astral.sh and starship.rs",
            "@jane_doe, @jane_doe's team, and names in snake_case",
            "discord.py, web.py, acme.sh, charm.sh, roadmap.sh, obsidian.md and diesel.rs",
            // Hyphenated, joined and hex-like words.
            "an ed25519 key, ssh-ed25519 and React/Vue/Next.js",
            "follow-up-run, x86-64, x86_64, defaced, a decade, and/or, w/o, n/a, read/write/run",
            // The same words as a person writes them.
            "the retry limit is reached, and it is ready to merge",
            // Tools, endings and commands' names.
            "Node.js, vercel/next.js, socket.io, docs.rs, brew.sh, .deb and .md files",
            "GITHUB_TOKEN, NPM_TOKEN, HTTP 404, the /work-on skill and --auto",
            "it ends with exit code 0, and exit status 0 means it passed",
            // Branch-like phrases.
            "feature/3314-app-answers, fix/issue-12, release/v1.2",
            // Prose with marks around words.
            "\"Ready\" -- (as is), 'yes'; it's done: go... or wait?",
        ] {
            assert_eq!(kinds(text), vec![], "{text}");
        }
    }

    #[test]
    fn a_word_is_named_once_for_each_part_that_holds_it() {
        let found = check([
            ("context".to_string(), "run-all.sh and run-all.sh"),
            ("problem".to_string(), "`run-all.sh`"),
        ]);
        let named: Vec<(&str, &str)> = found
            .iter()
            .map(|f| (f.part.as_str(), f.word.as_str()))
            .collect();
        assert_eq!(
            named,
            [("context", "run-all.sh"), ("problem", "run-all.sh")]
        );
    }

    #[test]
    fn the_refusal_names_the_words_their_parts_and_what_to_say() {
        let found = check([
            ("context".to_string(), "Tested at 9f3c2ab"),
            ("options[0].reason".to_string(), "run-all.sh passes"),
        ]);
        assert_eq!(
            message(&found, false),
            "The person sees only the prompt and can't look these up: `9f3c2ab` in `context` (a hash), `run-all.sh` in `options[0].reason` (a script's name). Say what each thing is, not its code: for a hash, what the change does; for a script's name, what the script does. A link to a pull request or an issue, `#123` and `owner/repo#123` are fine, and a command to run goes in `command`. A question that was already asked can be raised again as it stands: name it with `--carries`."
        );
    }

    #[test]
    fn an_error_code_and_a_name_from_the_code_each_get_their_own_advice() {
        let found = check([(
            "problem".to_string(),
            "The retry_limit is too low, so the check stops with exit code 2.",
        )]);
        assert_eq!(
            message(&found, false),
            "The person sees only the prompt and can't look these up: `retry_limit` in `problem` (a name from the code), `exit code 2` in `problem` (an error code). Say what each thing is, not its code: for an error code, what went wrong; for a name from the code, what it stands for. A link to a pull request or an issue, `#123` and `owner/repo#123` are fine, and a command to run goes in `command`. A question that was already asked can be raised again as it stands: name it with `--carries`."
        );
        let kinds: Vec<_> = found.iter().map(|f| f.to_json()["kind"].clone()).collect();
        assert_eq!(kinds, [json!("code-name"), json!("error-code")]);
    }

    /// `--carries` is named only to a caller that didn't use it.
    #[test]
    fn only_a_caller_without_carries_is_told_of_it() {
        let found = check([("problem".to_string(), "run-all.sh fails")]);
        let (without, with) = (message(&found, false), message(&found, true));
        assert_eq!(
            without,
            format!("{with} A question that was already asked can be raised again as it stands: name it with `--carries`.")
        );
        assert!(!with.contains("--carries"), "{with}");
    }

    /// One sentence for each kind, so none can lose its name or its advice.
    #[test]
    fn every_kind_has_its_own_name_and_advice() {
        for (word, key, name, instead) in [
            (
                "acme_widgets_issue_12",
                "run-id",
                "a run's or session's id",
                "whose work it is and what it is about",
            ),
            (
                "manager-k/000000000012",
                "decision-id",
                "a decision's id",
                "what was asked or decided",
            ),
            ("9f3c2ab", "hash", "a hash", "what the change does"),
            (
                "docs/install.md",
                "file-path",
                "a file path",
                "what the file holds",
            ),
            (
                "README.md",
                "file-name",
                "a file's name",
                "what the file holds",
            ),
            (
                "run-all.sh",
                "script-name",
                "a script's name",
                "what the script does",
            ),
            ("E0432", "error-code", "an error code", "what went wrong"),
            (
                "retry_limit",
                "code-name",
                "a name from the code",
                "what it stands for",
            ),
        ] {
            let found = check([("problem".to_string(), word)]);
            assert_eq!(
                found[0].to_json(),
                json!({"part": "problem", "word": word, "kind": key})
            );
            let m = message(&found, false);
            assert!(
                m.contains(&format!("`{word}` in `problem` ({name}).")),
                "{m}"
            );
            assert!(
                m.contains(&format!("not its code: for {name}, {instead}. A link")),
                "{m}"
            );
        }
    }

    /// The person reads a script's `ground` too, which `raise` doesn't check.
    #[test]
    fn the_grounds_the_coordinators_scripts_give_hold_no_refused_word() {
        let need = include_str!("../../../../skills/coordinate/scripts/need-raise.sh");
        let hold = include_str!("../../../../skills/coordinate/scripts/origin-hold.sh");
        let of = |script: &str, pattern: &str| -> Vec<String> {
            Regex::new(pattern)
                .unwrap()
                .captures_iter(script)
                .map(|c| {
                    c[1].replace("$NARG", "NPM_TOKEN")
                        .replace("$NSTEP", "merge")
                })
                .collect()
        };
        let mut grounds = of(need, r#"\bGROUND="([^"]+)""#);
        assert_eq!(grounds.len(), 6, "{grounds:?}");
        grounds.extend(of(hold, r#"\bground: "([^"]+)""#));
        assert_eq!(grounds.len(), 7, "{grounds:?}");
        for ground in grounds {
            assert!(!ground.contains('$'), "{ground}");
            assert_eq!(kinds(&ground), vec![], "{ground}");
        }
    }

    #[test]
    fn a_long_refusal_counts_the_words_it_leaves_out() {
        let text: Vec<String> = (0..12).map(|n| format!("step{n}.sh")).collect();
        let text = text.join(" ");
        let m = message(&check([("context".to_string(), text.as_str())]), false);
        assert!(m.contains("`step9.sh` in `context`"), "{m}");
        assert!(m.contains(", and 2 more. Say what"), "{m}");
        assert!(!m.contains("step10.sh"), "{m}");
    }
}
