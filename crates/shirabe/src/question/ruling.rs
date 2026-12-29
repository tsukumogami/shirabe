//! `shirabe question ruling`: record what the owner just typed about one
//! unit as their settled decision on it.
//!
//! A manager that writes such a decision by hand can mistake another
//! session's message, or an instruction about another unit, for the owner's
//! word on this one. So the latest turn has to pass the test `answer --typed`
//! uses ([`session::owner_typed_turn`]) and has to name the unit as a whole
//! word: its topic, or the URL, `<owner>/<repo>#<n>` or `#<n>` of an issue or
//! pull request no other unit in the record has. It also has to be typed after
//! the unit's latest dispatch, or the message that asked for the work would
//! count as a word on what became of it. Anything else is refused with exit 9,
//! saying which case it was, and nothing is recorded.
//!
//! The units come from the manager's own record: the Holdings rows
//! (`record/holdings`), and for a row whose Unit cell gives no issue number,
//! the pick (`coord/pick.json`). An issue neither settles is unknown, never
//! absent, and an unknown one refuses every bare `#<n>`, since it might be the
//! number typed.

use std::sync::OnceLock;
use std::time::Duration;

use regex::Regex;
use serde_json::{json, Value};
use shirabe::dashboard::visibility::holding_link;
use shirabe::koto_store::{read_dispatched, Dispatched, LogUnread, LOG_READ_CAP};

use crate::question_guard::parse_timestamp;

use super::session::{self, NoTypedTurn};
use super::{check_name, content, koto, run_mode, Failure, EXIT_KOTO_REFUSED, EXIT_NO_PERSON};

/// koto's limit on a decision's reason, which holds the typed text.
const MAX_REASON_BYTES: usize = 4 * 1024;
/// koto's limit on a pointer id (128), less `unit:`.
const MAX_TOPIC_BYTES: usize = 123;
/// How long the read of the session's koto log may take. Twice what one koto
/// call gets, for a long-lived session's log, and grows with it: no
/// koto call is made here, but the log is koto's store, so a host where koto
/// needs longer to read it needs longer here too. Past it there is no time to
/// compare with, and the command refuses rather than hangs.
pub const LOG_WAIT: koto::Shared = koto::Shared::secs(20);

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
    named(&typed.text, &rows, own).map_err(|n| n.failure(&rows, own))?;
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
        NoTypedTurn::Unattended | NoTypedTurn::UnattendedOpening => ("unattended", why.why()),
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

/// The refusal when the run's log couldn't be read in `wait`, or at all.
fn log_unread(e: LogUnread, session_name: &str, unit: &str, wait: Duration) -> Failure {
    let (why, next) = match e {
        LogUnread::TooLarge => (
            format!(
                "is over the {} MiB shirabe reads",
                LOG_READ_CAP / (1024 * 1024)
            ),
            String::new(),
        ),
        LogUnread::TimedOut => (
            format!("wasn't read within {} seconds", wait.as_secs()),
            format!(". {}", koto::give_longer()),
        ),
        LogUnread::Unreadable => ("is missing or can't be read".to_string(), String::new()),
    };
    no_ruling(
        "not_after_dispatch",
        "log-unread",
        format!("the log of {session_name}, which says when {unit} was dispatched, {why}, so no decision on {unit} is recorded{next}"),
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
    let wait = LOG_WAIT.now();
    let dispatched = read_dispatched(session_name, unit, wait)
        .map_err(|e| log_unread(e, session_name, unit, wait))?;
    let (time, what) = match &dispatched {
        Dispatched::At(t) => (t, format!("{unit} was last dispatched")),
        Dispatched::BeforeStart(t) => (
            t,
            format!("the run {session_name} started, whose log holds no dispatch of {unit}"),
        ),
    };
    let time = parse_timestamp(time).ok_or_else(|| {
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

    /// Whether both are the same issue or pull request.
    fn same(&self, other: &Ref) -> bool {
        match (&self.repo, &other.repo) {
            (_, Some(repo)) => self.is(repo, other.number),
            (repo, None) => repo.is_none() && self.number == other.number,
        }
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

/// One row of the Holdings table: a unit.
struct Row {
    topic: String,
    issue: Known,
    pull: Known,
}

impl Row {
    /// Each issue and pull request of this row that `name` stands for.
    fn held<'a>(&'a self, name: &'a Name) -> impl Iterator<Item = &'a Ref> {
        [(&self.issue, Kind::Issue), (&self.pull, Kind::Pull)]
            .into_iter()
            .filter(|(_, kind)| name.kind.is_none_or(|k| k == *kind))
            .filter_map(|(known, _)| match known {
                Known::Is(r) => Some(r),
                Known::Absent | Known::Unknown => None,
            })
            .filter(|r| match &name.repo {
                Some(repo) => r.is(repo, name.number),
                None => r.number == name.number,
            })
    }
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

/// A tag's key: `Feature <n>` and `Milestone <n>` name the same unit, as
/// `JQ_TAG_KEY` (`state-common.sh`) and `ms_tag_key` (`milestone.sh`) in
/// `skills/coordinate/scripts/` match them.
fn tag_key(tag: &str) -> String {
    tag.strip_prefix("Feature ")
        .or_else(|| tag.strip_prefix("Milestone "))
        .filter(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
        .map_or_else(|| tag.to_string(), |n| format!("ms:{n}"))
}

/// A row's pull request: the cell `[#<n>](<its URL>)`, or empty when it has
/// none yet or its merge is confirmed.
fn pull_of(cell: Option<&Value>) -> Known {
    static RE: OnceLock<Regex> = OnceLock::new();
    let s = match cell {
        None | Some(Value::Null) => return Known::Absent,
        Some(Value::String(s)) => s.trim(),
        Some(_) => return Known::Unknown,
    };
    if s.is_empty() {
        return Known::Absent;
    }
    let parsed = holding_link(s).and_then(|url| {
        let c = re(
            &RE,
            r"^https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/([1-9][0-9]*)$",
        )
        .captures(&url)?;
        // A cell whose label and link differ settles neither.
        s.starts_with(&format!("[#{}]", &c[2])).then_some(Ref {
            repo: Some(c[1].to_string()),
            number: c[2].parse().ok()?,
        })
    });
    parsed.map_or(Known::Unknown, Known::Is)
}

// ---------------------------------------------------------------------------
// What the text names

/// Why the text doesn't name the unit.
#[derive(Debug, PartialEq, Eq)]
enum NotNamed {
    /// This name stands for more than one unit.
    Shared(Name),
    /// Some row's issue or pull request is unknown, so it could be `#<n>`.
    Unsettled(u64),
    /// A name that says its repository, and this unit's issue is unknown.
    IssueUnsettled,
    Another,
    Nothing,
}

impl NotNamed {
    fn failure(&self, rows: &[Row], own: &Row) -> Failure {
        let unit = &own.topic;
        let (case, why) = match self {
            NotNamed::Shared(name) => (
                if name.url { "url-shared" } else { "number-shared" },
                shared_by(name, rows),
            ),
            NotNamed::Unsettled(n) => (
                "number-unsettled",
                format!("the record doesn't settle the issue or pull request of every unit it holds, so #{n} can't be shown to be one unit's alone"),
            ),
            NotNamed::IssueUnsettled => (
                "issue-unsettled",
                format!("the turn names an issue by its repository and number, and the record doesn't settle both for the issue of {unit}"),
            ),
            NotNamed::Another => (
                "names-another-unit",
                format!("the turn the owner typed names another unit, and not {unit} in a form this command reads"),
            ),
            NotNamed::Nothing => (
                "names-no-unit",
                "the turn the owner typed names no unit of the session's record in a form this command reads".to_string(),
            ),
        };
        // Advise a URL only when it would be accepted, and only the topic when
        // the name given was shared.
        let names_it = |known: &Known, kind| match known {
            Known::Is(r) if r.repo.is_some() => {
                let name = Name {
                    repo: r.repo.clone(),
                    number: r.number,
                    kind: Some(kind),
                    url: true,
                };
                holders(&name, rows).len() == 1
            }
            _ => false,
        };
        let shared = matches!(self, NotNamed::Shared(_));
        let url = match (
            names_it(&own.pull, Kind::Pull),
            names_it(&own.issue, Kind::Issue),
        ) {
            _ if shared => "",
            (true, true) => ", or by the URL of its pull request or issue",
            (true, false) => ", or by the URL of its pull request",
            (false, true) => ", or by the URL of its issue",
            (false, false) => "",
        };
        no_ruling(
            "unit_not_named",
            case,
            format!("{why}, so no decision on {unit} is recorded: ask the owner to name it in a new message by its topic, `{unit}`, with a space on each side{url}"),
        )
    }
}

/// How `name` comes to stand for several of `rows`: they share one issue or
/// pull request, or different ones have its number.
fn shared_by(name: &Name, rows: &[Row]) -> String {
    let units = holders(name, rows).len();
    let held: Vec<&Ref> = rows.iter().flat_map(|r| r.held(name)).collect();
    if held.iter().any(|r| !r.same(held[0])) {
        return format!("{name} is the number of an issue or pull request of {units} units");
    }
    let pull = rows
        .iter()
        .any(|r| matches!(&r.pull, Known::Is(p) if p.same(held[0])));
    let what = if pull { "pull request" } else { "issue" };
    format!("{name} is one {what} that {units} units share")
}

/// The rows `name` stands for.
fn holders<'a>(name: &Name, rows: &'a [Row]) -> Vec<&'a Row> {
    rows.iter()
        .filter(|r| r.held(name).next().is_some())
        .collect()
}

/// Whether `text` names the unit `own` among `rows`: by its topic, or by an
/// issue or pull request no other row has. One turn may name several units;
/// it counts for each of them.
fn named(text: &str, rows: &[Row], own: &Row) -> Result<(), NotNamed> {
    let m = mentions(text);
    if has_word(&m.words, &own.topic) {
        return Ok(());
    }
    let unsettled = rows
        .iter()
        .any(|r| r.issue == Known::Unknown || r.pull == Known::Unknown);
    let own_issue_unknown = match &own.issue {
        Known::Unknown => true,
        Known::Is(r) => r.repo.is_none(),
        Known::Absent => false,
    };
    let mut another = rows.iter().any(|r| has_word(&m.words, &r.topic));
    let mut refused = None;
    for name in m.names {
        let bare = name.repo.is_none();
        match holders(&name, rows)[..] {
            [] | [_] if bare && unsettled => {
                refused.get_or_insert(NotNamed::Unsettled(name.number));
            }
            [] if !bare && name.kind != Some(Kind::Pull) && own_issue_unknown => {
                refused.get_or_insert(NotNamed::IssueUnsettled);
            }
            [] => {}
            [row] if row.topic == own.topic => return Ok(()),
            [_] => another = true,
            _ => {
                refused.get_or_insert(NotNamed::Shared(name));
            }
        }
    }
    Err(refused.unwrap_or(if another {
        NotNamed::Another
    } else {
        NotNamed::Nothing
    }))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Kind {
    Issue,
    Pull,
}

/// An issue or a pull request as the text names it.
#[derive(Debug, PartialEq, Eq)]
struct Name {
    /// `None` for a bare `#<n>`.
    repo: Option<String>,
    number: u64,
    /// `None` when the form doesn't say which it is.
    kind: Option<Kind>,
    /// Whether it was given as a URL.
    url: bool,
}

impl std::fmt::Display for Name {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let (repo, number) = (self.repo.as_deref().unwrap_or_default(), self.number);
        if !self.url {
            return write!(f, "{repo}#{number}");
        }
        let path = match self.kind {
            Some(Kind::Pull) => "pull",
            _ => "issues",
        };
        write!(f, "https://github.com/{repo}/{path}/{number}")
    }
}

struct Mentions {
    /// Each issue's or pull request's URL, `<owner>/<repo>#<n>` and `#<n>`.
    names: Vec<Name>,
    /// The text with [`LINKED`] in place of every URL, so no part of one reads
    /// as a word and what touches one is still seen to. The marks at a URL's
    /// end stay, since one may close a bracket opened before it.
    words: String,
}

/// The marks that end an issue's or pull request's URL in [`mentions`]. They
/// go into a regex class as they are, where a `]` has to come first.
const LINK_ENDS: &str = "],;)}>\"'`*|";

/// Stands where a URL was. It isn't a space or a mark, so it joins what it
/// touches.
const LINKED: &str = "\u{fffc}";

fn mentions(text: &str) -> Mentions {
    static LINK: OnceLock<Regex> = OnceLock::new();
    static GITHUB: OnceLock<Regex> = OnceLock::new();
    static NUMBER: OnceLock<Regex> = OnceLock::new();
    // A link runs to the next space, but an issue's or pull request's URL ends
    // at the mark that sets it off, so what follows it is read too. A link of
    // any scheme is one, though only GitHub's `https` ones name anything.
    let link = re(
        &LINK,
        &format!(
            r"https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/(?:issues|pull)/[1-9][0-9]*[{LINK_ENDS}]|[A-Za-z][A-Za-z0-9+.-]*://\S+"
        ),
    );
    let github = re(
        &GITHUB,
        r"^https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/(issues|pull)/([1-9][0-9]*)",
    );
    let mut names: Vec<Name> = link
        .find_iter(text)
        .filter_map(|l| {
            let c = github.captures(l.as_str())?;
            // `/issues/12` never matches in `/issues/123` or `/issues/12x`.
            if !ends_word(&l.as_str()[c[0].len()..]) {
                return None;
            }
            Some(Name {
                repo: Some(c[1].to_string()),
                number: c[3].parse().ok()?,
                kind: Some(if &c[2] == "pull" {
                    Kind::Pull
                } else {
                    Kind::Issue
                }),
                url: true,
            })
        })
        .collect();
    let words = link
        .replace_all(text, |c: &regex::Captures| {
            let link = c[0].trim_end_matches(|m| LINK_ENDS.contains(m) || CLOSES.contains(m));
            format!("{LINKED}{}", &c[0][link.len()..])
        })
        .into_owned();
    let numbers = re(&NUMBER, r"([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#([1-9][0-9]*)");
    names.extend(
        numbers
            .captures_iter(&words)
            .filter(|c| {
                let m = c.get(0).expect("the whole match");
                stands_alone(&words, m.start(), m.end())
            })
            .filter_map(|c| {
                Some(Name {
                    repo: c.get(1).map(|m| m.as_str().to_string()),
                    number: c[2].parse().ok()?,
                    kind: None,
                    url: false,
                })
            }),
    );
    Mentions { names, words }
}

/// Whether `word` stands alone somewhere in `text`.
fn has_word(text: &str, word: &str) -> bool {
    !word.is_empty()
        && text
            .match_indices(word)
            .any(|(i, _)| stands_alone(text, i, i + word.len()))
}

/// The marks that may stand between a name and what comes before it.
const OPENS: &str = "([{<\"'`\u{201c}\u{2018}";

/// The marks that may stand between a name and what comes after it.
const CLOSES: &str = ")]}>\"'`.:!?\u{201d}\u{2019}\u{2026}";

/// Whether `text[start..end]`, a topic or a number, is a name of its own and
/// not part of another one. A topic can also be a repository's name, and
/// `app#72`, `app@v1`, `app::run` and `tools:app` say nothing of the unit
/// `app`. So this lists what may touch a name and refuses all else: spaces and
/// the marks that separate a list, with only quotes, brackets, `**` and the
/// marks that end a clause between them and the name. A single `*` is refused:
/// `app*` can be a pattern as well as the end of a phrase in italics.
fn stands_alone(text: &str, start: usize, end: usize) -> bool {
    let separates = |c: char| c.is_whitespace() || matches!(c, ',' | ';' | '|' | '\u{2014}');
    let name = &text[start..end];
    let before = text[..start].rsplit(separates).next().unwrap_or("");
    let before = before.replace("**", "");
    let rest = &text[end..];
    let after = rest.split(separates).next().unwrap_or("");
    let after = after.replace("**", "");
    let opens = |c: char| OPENS.contains(c);
    let closes = |c: char| CLOSES.contains(c);
    // `app's` and `**app**'s.` are still the unit's name.
    let after = after.trim_end_matches(closes);
    let after = after
        .strip_suffix("'s")
        .or_else(|| after.strip_suffix("\u{2019}s"))
        .unwrap_or(after);
    before.chars().all(opens)
        && after.chars().all(closes)
        && !splits_a_number(&text[..start], name, rest)
        && !in_a_words_brackets(&text[..start], rest)
}

/// Whether the name between `before` and `after` is in brackets that touch a
/// word, and so is part of it, as in `feat(lib,app)` and `{lib,app}.md`. A
/// bracket that follows a word and never closes holds all that comes after it.
/// The `-` in `:-(` is a face's nose and no word.
fn in_a_words_brackets(before: &str, after: &str) -> bool {
    let mut open = Vec::new();
    for (i, c) in before.char_indices() {
        match c {
            '(' | '[' | '{' => {
                let prior = &before[..i];
                let face = prior.ends_with(":-") || prior.ends_with(";-");
                open.push(!face && prior.ends_with(|c| joins_word(c) || c == '/'));
            }
            ')' | ']' | '}' => {
                open.pop();
            }
            _ => {}
        }
    }
    let mut inner = 0;
    for (i, c) in after.char_indices() {
        match c {
            '(' | '[' | '{' => inner += 1,
            ')' | ']' | '}' if inner > 0 => inner -= 1,
            ')' | ']' | '}' => {
                // This closes the innermost bracket the name is in.
                let Some(touches) = open.pop() else {
                    return false;
                };
                let rest = &after[i + 1..];
                if touches || !ends_word(rest) || rest.starts_with('/') {
                    return true;
                }
            }
            _ => {}
        }
    }
    open.contains(&true)
}

/// Whether a comma beside `name` is one inside a number, as in `71,000`.
fn splits_a_number(before: &str, name: &str, after: &str) -> bool {
    let digit = |c: char| c.is_ascii_digit();
    (name.ends_with(digit)
        && after
            .strip_prefix(',')
            .is_some_and(|r| r.starts_with(digit)))
        || (name.starts_with(digit) && before.strip_suffix(',').is_some_and(|r| r.ends_with(digit)))
}

/// Whether a word or a URL's number that `rest` follows ends there.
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

    #[test]
    fn a_log_not_read_in_time_names_the_setting_that_gives_it_longer() {
        let m = |e| log_unread(e, "manager", "alpha", Duration::from_secs(20)).message;
        let late = m(LogUnread::TimedOut);
        assert!(late.contains("wasn't read within 20 seconds"), "{late}");
        assert!(late.contains("set SHIRABE_KOTO_CALL_TIMEOUT=30"), "{late}");
        // More time reads neither of these.
        for e in [LogUnread::TooLarge, LogUnread::Unreadable] {
            assert!(!m(e).contains("SHIRABE_KOTO"), "{e:?}: {}", m(e));
        }
    }
}
