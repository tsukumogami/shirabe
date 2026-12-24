//! `shirabe question ruling`: record what the owner just typed about one
//! unit as their settled decision on it.
//!
//! A manager that writes such a decision by hand can mistake another
//! session's message, or an instruction about another unit, for the owner's
//! word on this one. So the latest turn has to pass the test `answer --typed`
//! uses ([`session::owner_typed_turn`]) and has to name the unit as a whole
//! word: its topic, the URL of its issue or pull request, or `#<n>` when that
//! number stands for one thing in the whole record. It also has to be typed
//! after the unit's latest dispatch, or the message that asked for the work
//! would count as a word on what became of it. Anything else is refused with
//! exit 9, saying which case it was, and nothing is recorded.
//!
//! The units come from the manager's own record: the Holdings rows
//! (`record/holdings`), and for a row whose Unit cell gives no issue number,
//! the pick (`coord/pick.json`). An issue neither settles is unknown, never
//! absent, and an unknown one refuses every `#<n>`, since it might be the
//! number typed.

use std::sync::OnceLock;
use std::time::Duration;

use regex::Regex;
use serde_json::{json, Value};
use shirabe::koto_store::{read_dispatched, Dispatched};

use crate::question_guard::parse_timestamp;

use super::session::{self, NoTypedTurn};
use super::{check_name, content, koto, run_mode, Failure, EXIT_KOTO_REFUSED, EXIT_NO_PERSON};

/// koto's limit on a decision's reason, which holds the typed text.
const MAX_REASON_BYTES: usize = 4 * 1024;
/// koto's limit on a pointer id (128), less `unit:`.
const MAX_TOPIC_BYTES: usize = 123;
/// How long the read of the session's koto log may take. Twice what one koto
/// call gets, for a long-lived session's log; past it there is no time to
/// compare with, and the command refuses rather than hangs.
const LOG_WAIT: Duration = Duration::from_secs(20);

/// Record the owner's latest typed turn as their decision on `unit`, in
/// `session`, whose record holds the unit. Returns `<session> <id>`.
pub fn run(session_name: &str, unit: &str) -> Result<Value, Failure> {
    check_name("in", "--in", session_name)?;
    if !is_topic(unit) {
        return Err(Failure::refused(
            "unit",
            format!("--unit {unit:?} is not a unit's topic: up to {MAX_TOPIC_BYTES} letters, digits, `.`, `_` and `-`, starting with a letter or digit"),
        ));
    }
    let typed = session::owner_typed_turn().map_err(|why| not_typed(why, unit))?;
    koto::check_version()?;
    let rows = rows(session_name, unit)?;
    let own = own_row(&rows, unit)?;
    named(&typed.text, &rows, own).map_err(|n| n.failure(unit))?;
    after_dispatch(typed.at, session_name, unit)?;
    // Before the secret check, so text that is over the limit is always
    // refused for its size.
    if typed.text.len() > MAX_REASON_BYTES {
        return Err(no_ruling(
            "text_too_long",
            "text-too-long",
            format!("what the owner typed is {} bytes and koto holds at most {MAX_REASON_BYTES}, so no decision on {unit} is recorded: ask the owner to say it in a shorter message", typed.text.len()),
        ));
    }
    if content::holds_secret(&typed.text) {
        return Err(Failure::refused(
            "reply",
            format!("what the owner typed has the shape of a secret, so no decision on {unit} is recorded; a credential is supplied outside the session's conversation"),
        ));
    }
    let sid = session::harness_id().unwrap_or_default();
    let mut args = vec![
        "decisions".to_string(),
        "record".into(),
        "--kind=judgment".into(),
        "--outcome=settled".into(),
        format!("--subject=what=the owner's word on unit {unit}"),
        format!("--subject=pointer=unit:{unit}"),
        // One argument, so text that starts with a dash is never a flag.
        format!("--reason={}", typed.text),
        format!("--evidence=typed-turn:{sid}/{}", typed.turn),
        "--by=person:owner".into(),
        "--surface=terminal".into(),
    ];
    if let Some(m) = run_mode().as_koto() {
        args.push(format!("--run-mode={m}"));
    }
    args.extend(["--".into(), session_name.to_string()]);
    let argv: Vec<&str> = args.iter().map(String::as_str).collect();
    let rec = koto::write(|| koto::run(&argv))?;
    let id = rec.get("id").and_then(Value::as_str).ok_or_else(|| {
        Failure::new(
            EXIT_KOTO_REFUSED,
            "koto_output",
            "koto recorded the decision but printed no id",
        )
    })?;
    Ok(json!(format!("{session_name} {id}")))
}

/// A refusal with exit 9 and nothing recorded; `case` is its `check`.
fn no_ruling(code: &str, case: &str, message: String) -> Failure {
    let mut f = Failure::new(EXIT_NO_PERSON, code, message);
    f.check = Some(case.to_string());
    f
}

fn not_typed(why: NoTypedTurn, unit: &str) -> Failure {
    let (case, what) = match why {
        NoTypedTurn::Peer => ("peer-message", "the latest turn holds a message another session sent"),
        NoTypedTurn::WakeUp => (
            "wake-up",
            "the latest turn is a wake-up, sent by a schedule or a program",
        ),
        NoTypedTurn::Opening => (
            "opening-turn",
            "the latest turn is the session's opening turn, which a dispatch brief can't be told from",
        ),
        NoTypedTurn::Other => ("not-typed", why.why()),
        NoTypedTurn::Unattended => ("unattended", why.why()),
        NoTypedTurn::NoRecord | NoTypedTurn::NoText => ("record", why.why()),
    };
    no_ruling(
        "no_person_turn",
        case,
        format!(
            "{what}, so no decision on {unit} is recorded: only a turn the owner typed makes one"
        ),
    )
}

/// Refuse a turn typed at `typed_at` unless that is later than `unit`'s
/// latest dispatch. A time that can't be read on either side refuses too.
fn after_dispatch(typed_at: Option<i64>, session_name: &str, unit: &str) -> Result<(), Failure> {
    let no_time = |what: String| {
        no_ruling(
            "not_after_dispatch",
            "no-time",
            format!("{what}, so no decision on {unit} is recorded: the owner's turn has to be later than the unit's latest dispatch"),
        )
    };
    let typed_at =
        typed_at.ok_or_else(|| no_time("the turn the owner typed carries no time".to_string()))?;
    let dispatched = read_dispatched(session_name, unit, LOG_WAIT);
    let (time, what) = match &dispatched {
        Some(Dispatched::At(t)) => (Some(t), format!("{unit} was last dispatched")),
        Some(Dispatched::BeforeStart(t)) => (
            Some(t),
            format!("the run {session_name} started, whose log holds no dispatch of {unit}"),
        ),
        None => (None, String::new()),
    };
    let time = time.and_then(|t| parse_timestamp(t)).ok_or_else(|| {
        no_time(format!(
            "the log of {session_name} gives no time {unit} was dispatched"
        ))
    })?;
    if typed_at > time {
        return Ok(());
    }
    Err(no_ruling(
        "not_after_dispatch",
        "before-dispatch",
        format!("the owner typed the latest turn before {what}, so no decision on {unit} is recorded: a message from before the work was sent out isn't a word on what became of it"),
    ))
}

/// A topic as the record holds one, short enough for koto's pointer.
fn is_topic(s: &str) -> bool {
    s.len() <= MAX_TOPIC_BYTES
        && s.starts_with(|c: char| c.is_ascii_alphanumeric())
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

// ---------------------------------------------------------------------------
// The units the record holds

/// An issue or a pull request. `repo` is `None` for a Unit cell's `#<n>` when
/// the pick doesn't say which repository that number belongs to.
#[derive(Debug, Clone, PartialEq, Eq)]
struct Ref {
    repo: Option<String>,
    number: u64,
}

impl Ref {
    /// Whether this is `number` of `repo`; GitHub reads names in any case.
    fn is(&self, repo: &str, number: u64) -> bool {
        self.number == number
            && self
                .repo
                .as_deref()
                .is_some_and(|r| r.eq_ignore_ascii_case(repo))
    }
}

/// What the record says of a row's issue or pull request.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Known {
    Is(Ref),
    /// The record says there is none.
    Absent,
    /// The record doesn't settle it, so it could be any number.
    Unknown,
}

impl Known {
    fn is(&self, repo: &str, number: u64) -> bool {
        matches!(self, Known::Is(r) if r.is(repo, number))
    }
    fn has_number(&self, number: u64) -> bool {
        matches!(self, Known::Is(r) if r.number == number)
    }
}

struct Row {
    topic: String,
    issue: Known,
    pull: Known,
}

fn rows(session_name: &str, unit: &str) -> Result<Vec<Row>, Failure> {
    let raw = koto::context_text(session_name, "record/holdings")?;
    let Some(raw) = raw else {
        return Ok(Vec::new());
    };
    let unread = || {
        no_ruling(
            "unit_not_named",
            "holdings",
            format!("the units {session_name} holds can't be read from its record, so no decision on {unit} is recorded"),
        )
    };
    let list: Vec<Value> = serde_json::from_str(&raw).map_err(|_| unread())?;
    // A pick that is missing, or can't be read, settles no row's issue.
    let pick = koto::context_text(session_name, "coord/pick.json")
        .ok()
        .flatten()
        .and_then(|p| serde_json::from_str(&p).ok())
        .unwrap_or(Value::Null);
    list.iter()
        .map(|r| {
            let text = |k: &str| r.get(k).and_then(Value::as_str);
            Some(Row {
                topic: text("worker")?.to_string(),
                issue: issue_of(text("unit")?, &pick),
                pull: pull_of(r.get("pull_request")),
            })
        })
        .collect::<Option<_>>()
        .ok_or_else(unread)
}

fn own_row<'a>(rows: &'a [Row], unit: &str) -> Result<&'a Row, Failure> {
    let mut own = rows.iter().filter(|r| r.topic == unit);
    match (own.next(), own.next()) {
        (Some(r), None) => Ok(r),
        (None, _) => Err(no_ruling(
            "unit_not_named",
            "no-holding",
            format!("the session's record holds no unit with the topic {unit}, so no decision on it is recorded"),
        )),
        _ => Err(no_ruling(
            "unit_not_named",
            "holdings",
            format!("the session's record holds more than one unit with the topic {unit}, so no decision on it is recorded"),
        )),
    }
}

fn re(cell: &'static OnceLock<Regex>, pattern: &str) -> &'static Regex {
    cell.get_or_init(|| Regex::new(pattern).expect("the pattern compiles"))
}

/// `#<n>` or `<owner>/<repo>#<n>`, whole.
fn parse_ref(s: &str) -> Option<Ref> {
    static RE: OnceLock<Regex> = OnceLock::new();
    let c = re(
        &RE,
        r"^(?:([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+))?#([1-9][0-9]*)$",
    )
    .captures(s)?;
    Some(Ref {
        repo: c.get(1).map(|m| m.as_str().to_string()),
        number: c[2].parse().ok()?,
    })
}

/// A row's issue: the Unit cell's own when it is `#<n>` (of the pick's host)
/// or `<owner>/<repo>#<n>`, else the one the pick gives that unit. A release
/// has none.
fn issue_of(cell: &str, pick: &Value) -> Known {
    let cell = cell.trim();
    if let Some(mut r) = parse_ref(cell) {
        if r.repo.is_none() {
            r.repo = pick.get("host").and_then(Value::as_str).map(str::to_string);
        }
        return Known::Is(r);
    }
    if cell.starts_with("release ") {
        return Known::Absent;
    }
    let tag = tag_key(cell.split_once(": ").map_or(cell, |(t, _)| t));
    let units = pick.get("units").and_then(Value::as_array);
    let mut found = units.into_iter().flatten().filter(|u| {
        u.get("unit")
            .and_then(Value::as_str)
            .is_some_and(|t| tag_key(t) == tag)
    });
    let (Some(u), None) = (found.next(), found.next()) else {
        return Known::Unknown;
    };
    match u.get("issue") {
        Some(Value::Null) => Known::Absent,
        Some(Value::String(s)) => match parse_ref(s) {
            Some(r) if r.repo.is_some() => Known::Is(r),
            _ => Known::Unknown,
        },
        _ => Known::Unknown,
    }
}

/// A tag's key: `Feature <n>` and `Milestone <n>` name the same unit, as the
/// coordinate scripts match them.
fn tag_key(tag: &str) -> String {
    tag.strip_prefix("Feature ")
        .or_else(|| tag.strip_prefix("Milestone "))
        .filter(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
        .map_or_else(|| tag.to_string(), |n| format!("ms:{n}"))
}

/// A row's pull request: the cell `[#<n>](<its URL>)`, or empty for none yet.
fn pull_of(cell: Option<&Value>) -> Known {
    static RE: OnceLock<Regex> = OnceLock::new();
    let s = match cell {
        None | Some(Value::Null) => return Known::Absent,
        Some(Value::String(s)) if s.is_empty() => return Known::Absent,
        Some(Value::String(s)) => s,
        Some(_) => return Known::Unknown,
    };
    let parsed = re(
        &RE,
        r"^\[#([1-9][0-9]*)\]\(https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/([1-9][0-9]*)\)$",
    )
    .captures(s)
    .filter(|c| c[1] == c[3])
    .and_then(|c| {
        Some(Ref {
            repo: Some(c[2].to_string()),
            number: c[1].parse().ok()?,
        })
    });
    parsed.map_or(Known::Unknown, Known::Is)
}

// ---------------------------------------------------------------------------
// What the text names

/// Why the text doesn't name the unit.
#[derive(Debug, PartialEq, Eq)]
enum NotNamed {
    /// `#<n>` stands for more than one issue or pull request in the record.
    Shared(u64),
    /// Some row's issue or pull request is unknown, so it could be `#<n>`.
    Unsettled(u64),
    /// An issue's URL, and this unit's issue is unknown.
    IssueUnsettled,
    Another,
    Nothing,
}

impl NotNamed {
    fn failure(&self, unit: &str) -> Failure {
        let (case, why) = match self {
            NotNamed::Shared(n) => (
                "number-shared",
                format!("#{n} is the number of more than one issue or pull request in the session's record"),
            ),
            NotNamed::Unsettled(n) => (
                "number-unsettled",
                format!("the record doesn't settle the issue or pull request of every unit it holds, so #{n} can't be shown to be one unit's alone"),
            ),
            NotNamed::IssueUnsettled => (
                "issue-unsettled",
                format!("the turn names an issue by its URL and the record doesn't settle which issue {unit} has"),
            ),
            NotNamed::Another => (
                "names-another-unit",
                format!("the turn the owner typed names another unit and not {unit}"),
            ),
            NotNamed::Nothing => (
                "names-no-unit",
                "the turn the owner typed names no unit the session's record holds".to_string(),
            ),
        };
        // An issue's URL is no way out when the record doesn't settle issues.
        let url = match self {
            NotNamed::Unsettled(_) | NotNamed::IssueUnsettled => "pull request",
            _ => "pull request or issue",
        };
        no_ruling(
            "unit_not_named",
            case,
            format!("{why}, so no decision on {unit} is recorded: ask the owner to name it by its topic, `{unit}`, or by the URL of its {url}"),
        )
    }
}

/// Whether `text` names the unit `own` among `rows`. One turn may name
/// several units; it counts for each of them.
fn named(text: &str, rows: &[Row], own: &Row) -> Result<(), NotNamed> {
    let m = mentions(text);
    let by_topic = |r: &Row| has_word(&m.words, &r.topic);
    let by_url = |r: &Row| {
        m.urls.iter().any(|u| {
            let known = if u.pull { &r.pull } else { &r.issue };
            known.is(&u.repo, u.number)
        })
    };
    if by_topic(own) || by_url(own) {
        return Ok(());
    }
    let unsettled = rows
        .iter()
        .any(|r| r.issue == Known::Unknown || r.pull == Known::Unknown);
    let mut another = rows.iter().any(|r| by_topic(r) || by_url(r));
    let mut refused = None;
    for &n in &m.numbers {
        let count =
            |r: &Row| usize::from(r.issue.has_number(n)) + usize::from(r.pull.has_number(n));
        match rows.iter().map(count).sum::<usize>() {
            0 | 1 if unsettled => {
                refused.get_or_insert(NotNamed::Unsettled(n));
            }
            0 => {}
            1 if count(own) == 1 => return Ok(()),
            1 => another = true,
            _ => {
                refused.get_or_insert(NotNamed::Shared(n));
            }
        }
    }
    if let Some(r) = refused {
        return Err(r);
    }
    let own_issue_unknown = match &own.issue {
        Known::Unknown => true,
        Known::Is(r) => r.repo.is_none(),
        Known::Absent => false,
    };
    // An issue URL that is another row's can't be this unit's.
    let stray_issue = |u: &Url| !u.pull && !rows.iter().any(|r| r.issue.is(&u.repo, u.number));
    if own_issue_unknown && m.urls.iter().any(stray_issue) {
        return Err(NotNamed::IssueUnsettled);
    }
    Err(if another {
        NotNamed::Another
    } else {
        NotNamed::Nothing
    })
}

struct Url {
    repo: String,
    pull: bool,
    number: u64,
}

struct Mentions {
    urls: Vec<Url>,
    /// Each bare `#<n>`.
    numbers: Vec<u64>,
    /// The text with every URL blanked, so no part of one reads as a word.
    words: String,
}

fn mentions(text: &str) -> Mentions {
    static LINK: OnceLock<Regex> = OnceLock::new();
    static GITHUB: OnceLock<Regex> = OnceLock::new();
    static NUMBER: OnceLock<Regex> = OnceLock::new();
    let link = re(&LINK, r"https?://\S+");
    let github = re(
        &GITHUB,
        r"^https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/(issues|pull)/([1-9][0-9]*)",
    );
    let urls = link
        .find_iter(text)
        .filter_map(|l| {
            let c = github.captures(l.as_str())?;
            // `/issues/12` never matches in `/issues/123` or `/issues/12x`.
            if !ends_word(&l.as_str()[c[0].len()..]) {
                return None;
            }
            Some(Url {
                repo: c[1].to_string(),
                pull: &c[2] == "pull",
                number: c[3].parse().ok()?,
            })
        })
        .collect();
    let words = link.replace_all(text, " ").into_owned();
    let numbers = re(&NUMBER, r"#([1-9][0-9]*)")
        .captures_iter(&words)
        .filter(|c| {
            let m = c.get(0).expect("the whole match");
            stands_alone(&words, m.start(), m.end())
        })
        .filter_map(|c| c[1].parse().ok())
        .collect();
    Mentions {
        urls,
        numbers,
        words,
    }
}

/// Whether `word` stands alone somewhere in `text`.
fn has_word(text: &str, word: &str) -> bool {
    !word.is_empty()
        && text
            .match_indices(word)
            .any(|(i, _)| stands_alone(text, i, i + word.len()))
}

/// Whether `text[start..end]` is a whole word. A topic holds `.`, `_` and
/// `-`, so they join a word as letters do, and so does the `/` of a path or a
/// repository's name. Full stops that end a sentence don't. A `#` before
/// it joins too, since `#12` names an issue and never a unit called `12`.
fn stands_alone(text: &str, start: usize, end: usize) -> bool {
    let joins = |c: char| joins_word(c) || matches!(c, '/' | '#');
    !text[..start].ends_with(joins) && ends_word(&text[end..]) && !text[end..].starts_with('/')
}

/// Whether a word that `rest` follows ends there.
fn ends_word(rest: &str) -> bool {
    let after = rest.trim_start_matches('.');
    !after.starts_with(joins_word)
}

fn joins_word(c: char) -> bool {
    c.is_alphanumeric() || matches!(c, '.' | '_' | '-')
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_word_is_whole() {
        for yes in [
            "ab-1",
            "ab-1.",
            "(ab-1)",
            "is ab-1...",
            "ab-1: yes",
            "x ab-1, y",
        ] {
            assert!(has_word(yes, "ab-1"), "{yes}");
        }
        for no in [
            "ab-12", "ab-1-x", "xab-1", "x/ab-1", "ab-1/x", "ab-1.md", "é.ab-1", "ab-1é", "AB-1",
        ] {
            assert!(!has_word(no, "ab-1"), "{no}");
        }
        assert!(
            has_word("ab-12 and ab-1", "ab-1"),
            "a later whole one counts"
        );
    }

    #[test]
    fn a_unit_cell_gives_its_issue_as_the_pick_reads_it() {
        let pick = json!({"host":"o/h","units":[
            {"unit":"Milestone 2","issue":"o/r#7"},
            {"unit":"ED1","issue":null}]});
        let is = |repo: &str, number| {
            Known::Is(Ref {
                repo: Some(repo.into()),
                number,
            })
        };
        assert_eq!(issue_of("#3", &pick), is("o/h", 3));
        assert_eq!(issue_of("o/x#3", &pick), is("o/x", 3));
        assert_eq!(issue_of("Feature 2: a title", &pick), is("o/r", 7));
        assert_eq!(issue_of("Milestone 2", &pick), is("o/r", 7));
        assert_eq!(issue_of("ED1: a title", &pick), Known::Absent);
        assert_eq!(issue_of("release o/r v1", &pick), Known::Absent);
        assert_eq!(issue_of("Feature 02", &pick), Known::Unknown);
        assert_eq!(issue_of("2", &pick), Known::Unknown);
    }

    #[test]
    fn an_issue_with_no_known_repository_matches_no_url() {
        let row = Row {
            topic: "a".into(),
            issue: issue_of("#3", &Value::Null),
            pull: Known::Absent,
        };
        let rows = [row];
        let url = "https://github.com/o/r/issues/3";
        assert_eq!(named(url, &rows, &rows[0]), Err(NotNamed::IssueUnsettled));
        assert_eq!(named("#3", &rows, &rows[0]), Ok(()));

        // Unless that URL is known to be another unit's.
        let [row] = rows;
        let other = Row {
            topic: "b".into(),
            issue: Known::Is(Ref {
                repo: Some("o/r".into()),
                number: 3,
            }),
            pull: Known::Absent,
        };
        let rows = [row, other];
        assert_eq!(named(url, &rows, &rows[0]), Err(NotNamed::Another));
    }
}
