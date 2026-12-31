//! The placeholder shown after `--what`. Wherever a skill, a reference, a
//! guide, a script or a message of the program shows the flag, the placeholder
//! asks for a few words of your own, as in
//! `--what "<a few words of your own on what is asked>"`. One that names the
//! question itself, such as `<the question>`, is the older form.
//!
//! Only a placeholder in angle brackets right after the flag, with the word
//! "question" in it, is recognised as the older form.

use std::fs;
use std::path::{Path, PathBuf};

/// The folders whose files show commands to a reader.
const SHOWN: [&str; 8] = [
    "skills",
    "koto-templates",
    "references",
    "docs/guides",
    "scripts",
    "hooks",
    "crates/shirabe/src",
    "crates/shirabe-validate/src",
];

/// Files left out by name. `skills/pending/SKILL.md` is being rewritten in a
/// change of its own, which corrects its line and removes this entry.
const LEFT_OUT: [&str; 1] = ["skills/pending/SKILL.md"];

/// One file of each kind that shows the flag, so a scan that misses a kind
/// fails rather than passes.
const MUST_READ: [&str; 5] = [
    "skills/coordinate/koto-templates/coordinate.md",
    "references/question-procedure.md",
    "docs/guides/question-commands.md",
    "skills/coordinate/scripts/state-decision.sh",
    "crates/shirabe/src/question/mod.rs",
];

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

/// Every file below `dir`, tests and their data left out. Links aren't followed.
fn files(dir: &Path, found: &mut Vec<PathBuf>) {
    let entries = fs::read_dir(dir).unwrap_or_else(|e| panic!("{}: {e}", dir.display()));
    for entry in entries {
        let entry = entry.unwrap();
        let name = entry.file_name().to_string_lossy().into_owned();
        let kind = entry.file_type().unwrap();
        if kind.is_dir() && name != "tests" && name != "testdata" {
            files(&entry.path(), found);
        } else if kind.is_file() && !name.contains("_test.") {
            found.push(entry.path());
        }
    }
}

/// Skips what may stand between two words of a command: spaces, line breaks,
/// a backslash, and the comment or quote mark a continued line opens with.
/// With `quotes`, quote characters too.
fn skip_gap(mut rest: &str, quotes: bool) -> &str {
    let mut line_start = false;
    while let Some(c) = rest.chars().next() {
        let skipped = c.is_whitespace()
            || c == '\\'
            || (quotes && matches!(c, '\'' | '"'))
            || (line_start && matches!(c, '#' | '/' | '!' | '*' | '>'));
        if !skipped {
            break;
        }
        line_start = c == '\n' || line_start;
        rest = &rest[c.len_utf8()..];
    }
    rest
}

/// The words between the angle brackets `rest` opens with, each line break
/// inside them folded to a space. `None` when `rest` doesn't open with `<`, or
/// no `>` closes it.
fn placeholder(rest: &str) -> Option<String> {
    let mut rest = rest.strip_prefix('<')?;
    let mut text = String::new();
    while let Some(c) = rest.chars().next() {
        if c == '>' {
            return Some(text);
        }
        if c.is_whitespace() || c == '\\' {
            rest = skip_gap(rest, false);
            text.push(' ');
        } else {
            text.push(c);
            rest = &rest[c.len_utf8()..];
        }
    }
    None
}

/// The line and the placeholder of each `--what` whose placeholder names the
/// question.
fn older_forms(text: &str) -> Vec<(usize, String)> {
    let mut found = Vec::new();
    for (at, flag) in text.match_indices("--what") {
        let rest = &text[at + flag.len()..];
        if !rest.starts_with(|c: char| c.is_whitespace() || matches!(c, '=' | '\\')) {
            continue;
        }
        let rest = skip_gap(rest.strip_prefix('=').unwrap_or(rest), true);
        if let Some(shown) = placeholder(rest) {
            if shown.to_lowercase().contains("question") {
                found.push((text[..at].matches('\n').count() + 1, shown));
            }
        }
    }
    found
}

#[test]
fn every_shown_what_asks_for_a_few_words_of_your_own() {
    let root = root();
    let mut paths = Vec::new();
    for dir in SHOWN {
        files(&root.join(dir), &mut paths);
    }
    let mut read = Vec::new();
    let mut older = Vec::new();
    for path in paths {
        let name = path
            .strip_prefix(&root)
            .unwrap()
            .to_string_lossy()
            .into_owned();
        if LEFT_OUT.contains(&name.as_str()) {
            continue;
        }
        let bytes = fs::read(&path).unwrap_or_else(|e| panic!("{name}: {e}"));
        for (line, shown) in older_forms(&String::from_utf8_lossy(&bytes)) {
            older.push(format!("{name}:{line}: --what <{shown}>"));
        }
        read.push(name);
    }
    for name in MUST_READ {
        assert!(read.iter().any(|r| r == name), "{name} wasn't read");
    }
    assert!(
        older.is_empty(),
        "show \"<a few words of your own on what is asked>\" after --what in:\n{}",
        older.join("\n")
    );
}

#[test]
fn each_older_form_is_found() {
    for (form, text) in [
        ("no quotes", "attempt --what <question> --result undecided"),
        (
            "single quotes",
            "attempt --what '<the question>' --result undecided",
        ),
        (
            "double quotes",
            "attempt --what \"<the question>\" --result undecided",
        ),
        (
            "escaped quotes",
            "echo \"attempt --what \\\"<the question>\\\" --result\"",
        ),
        ("an equals sign", "attempt --what=<question> --result"),
        (
            "longer words",
            "record --what \"<the question the choice answers>\" \\",
        ),
        (
            "broken after the flag",
            "attempt --what\n  \"<question>\" --result undecided",
        ),
        (
            "broken after a backslash",
            "attempt --what \\\n  '<question>' --result undecided",
        ),
        (
            "broken inside the placeholder",
            "attempt --what \"<the\n  question>\" --result undecided",
        ),
        (
            "broken in a shell comment",
            "# attempt --what\n#   <the question> --result undecided",
        ),
        (
            "broken in a Rust comment",
            "/// attempt --what \"<the\n/// question>\" --result undecided",
        ),
        (
            "broken in a Rust module comment",
            "//! attempt --what \"<the\n//! question>\" --result undecided",
        ),
        (
            "broken in a block comment",
            " * attempt --what\n *   \"<the question>\" --result undecided",
        ),
        (
            "broken in a Markdown quote",
            "> attempt --what\n> \"<the question>\" --result undecided",
        ),
    ] {
        let found = older_forms(&format!("first line\n{text}\n"));
        assert_eq!(found.len(), 1, "{form}: {text}");
        assert_eq!(found[0].0, 2, "{form}: the line it stands on");
    }
}

#[test]
fn the_present_forms_and_other_flags_pass() {
    for text in [
        "attempt --what \"<a few words of your own on what is asked>\" --basis <raiser>:<question id>",
        "attempt --what \"<a few words of your\n#  own on what is asked>\" --result undecided",
        "record --what \"<a few words of your own on what the choice is about>\"",
        "attempt --what <text> --result undecided",
        "attempt --what <the question, never closed",
        "set --what-file <question file>",
        "For `--what`, write a few words yourself; don't copy the question's text.",
        "raise --question <question> --option <option>",
    ] {
        assert_eq!(older_forms(text), Vec::new(), "{text}");
    }
}
