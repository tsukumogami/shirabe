//! The pull request or issue an ask is about, and whether it has merged or
//! closed since.
//!
//! An ask can name one (`raise --about <url>`). It is stored with the ask in
//! koto, as an evidence pointer `about:<url>`, and never taken from the ask's
//! text. `pending` and `render` show what became of it, and `recheck` tells
//! the raiser. The result is a note: it never closes, hides or holds back an
//! ask, and a read that fails says so rather than reading as still open.
//!
//! Two reads are behind a note, each with its own files under
//! `$XDG_STATE_HOME/shirabe/` (the kept answers' rules: a private directory,
//! files written whole):
//!
//! - **What the ask names** (`about-refs/`, one file per ask). koto's
//!   `decisions history` and `decisions open` don't print a decision's
//!   evidence (tsukumogami/koto#1108), so it comes from `decisions list` on
//!   the raising session, one read for all of that session's asks. A koto
//!   decision is written once and never changed, so the answer is kept for
//!   good, "names nothing" included. A failed read is never kept.
//! - **What became of it** (`about-states/`, one file per pull request or
//!   issue, so asks and sessions on this machine share it). One `gh api
//!   graphql` request covers up to [`MAX_PER_REQUEST`]. Merged is final and
//!   is kept for good; closed and open can both change, so they are read
//!   again after [`needcheck::FRESH_SECS`]; a failed read is kept for
//!   [`FAILED_SECS`], so that sessions sharing one token don't all retry.
//!   `recheck` reads again sooner, after [`RECHECK_SECS`].
//!
//! What is stored is untrusted: any session can write evidence and any local
//! process can write these files. A reference is checked against the strict
//! URL form each time it is read, and reaches GitHub only as the request's
//! variables, never in its text.

use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;
use std::time::{Duration, Instant};

use serde_json::{json, Map, Value};

use super::{epoch_seconds, kept, koto, name_ok, needcheck, now_seconds, untrusted};

/// What marks the evidence pointer that names what an ask is about.
pub const PREFIX: &str = "about:";
/// The most pull requests and issues one request reads.
pub const MAX_PER_REQUEST: usize = 50;
/// How long a failed read of one is shown before it is tried again.
pub const FAILED_SECS: i64 = 5 * 60;
/// How old a closed or open result `recheck` still takes. A coordinator
/// runs it on every wait turn, so it can't send a request each time.
pub const RECHECK_SECS: i64 = 5 * 60;
/// How many sessions' records are read at once for what their asks name.
pub const POOL: usize = 4;
/// How long those reads may take together, before [`koto::scaled`].
const REFERENCE_BUDGET: Duration = Duration::from_secs(8);
/// How long the notes may take where no listing's deadline bounds them. The
/// part koto's reads may use grows with koto's limit ([`note_budget`]);
/// GitHub's doesn't.
pub const NOTE_BUDGET: Duration = Duration::from_secs(10);

/// [`NOTE_BUDGET`] with koto's part of it scaled.
pub fn note_budget() -> Duration {
    koto::scaled(REFERENCE_BUDGET) + (NOTE_BUDGET - REFERENCE_BUDGET)
}
/// The largest number GitHub's request takes (a GraphQL `Int`). A larger one
/// would fail the whole request, the other references in it included.
const MAX_NUMBER: u64 = i32::MAX as u64;

/// The one form a reference takes, for the messages that refuse another.
pub const FORM: &str = "https://github.com/<owner>/<repo>/pull/<n> or .../issues/<n>";

/// A pull request or issue on GitHub.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Link {
    owner: String,
    repo: String,
    n: u64,
    pull: bool,
}

impl Link {
    /// `s` when it is exactly a pull request or issue URL: nothing before or
    /// after, no `<owner>/<repo>#<n>` form.
    pub fn parse(s: &str) -> Option<Link> {
        let (repo, n, pull) = needcheck::link(s)?;
        let pull = pull?;
        let (owner, repo) = repo.split_once('/')?;
        (n <= MAX_NUMBER).then(|| Link {
            owner: owner.to_string(),
            repo: repo.to_string(),
            n,
            pull,
        })
    }

    pub fn url(&self) -> String {
        let kind = if self.pull { "pull" } else { "issues" };
        format!(
            "https://github.com/{}/{}/{kind}/{}",
            self.owner, self.repo, self.n
        )
    }

    /// The evidence entry that stores it.
    pub fn evidence(&self) -> String {
        format!("{PREFIX}{}", self.url())
    }

    /// `<owner>/<repo>#<n>`, for a sentence.
    pub fn short(&self) -> String {
        format!("{}/{}#{}", self.owner, self.repo, self.n)
    }

    /// What the state is kept under. GitHub's names ignore case, and a pull
    /// request and an issue never share a number.
    fn key(&self) -> String {
        format!("{}+{}+{}", self.owner, self.repo, self.n).to_ascii_lowercase()
    }
}

/// What an ask names.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Reference {
    /// Nothing.
    None,
    /// Something, but not one pull request or issue URL.
    Unusable,
    Named(Link),
    /// Not known here, and why.
    Unread(String),
}

/// What a recorded decision's evidence names; `None` when the record doesn't
/// have the evidence list every decision carries.
pub fn from_decision(decision: &Value) -> Option<Reference> {
    let mut named = decision
        .get("evidence")?
        .as_array()?
        .iter()
        .filter(|e| e.get("kind").and_then(Value::as_str) == Some("pointer"))
        .filter_map(|e| e.get("value").and_then(Value::as_str))
        .filter_map(|v| v.strip_prefix(PREFIX));
    Some(match (named.next(), named.next()) {
        (None, _) => Reference::None,
        (Some(one), None) => Link::parse(one).map_or(Reference::Unusable, Reference::Named),
        (Some(_), Some(_)) => Reference::Unusable,
    })
}

// ---------------------------------------------------------------------------
// What each ask names

fn ref_dir() -> Option<PathBuf> {
    kept::state_dir("about-refs")
}

fn ref_file(identity: &str) -> Option<PathBuf> {
    super::check_identity(identity).ok()?;
    let (raiser, id) = identity.split_once('/')?;
    Some(ref_dir()?.join(format!("{raiser}+{id}.json")))
}

/// Keep what `identity` names. Best effort, and never for a failed read.
pub fn keep(identity: &str, r: &Reference) {
    let about = match r {
        Reference::None => json!(null),
        Reference::Unusable => json!(false),
        Reference::Named(l) => json!(l.url()),
        Reference::Unread(_) => return,
    };
    if let (Some(d), Some(path)) = (ref_dir(), ref_file(identity)) {
        let v = json!({"v": 1, "identity": identity, "about": about});
        kept::write_private(&d, &path, &v);
    }
}

/// What was kept for `identity`. A file that isn't in the form [`keep`]
/// writes is passed over, and koto is read again.
fn kept_ref(identity: &str) -> Option<Reference> {
    let v = kept::read_private(&ref_file(identity)?)?;
    if v.get("v").and_then(Value::as_u64) != Some(1)
        || v.get("identity").and_then(Value::as_str) != Some(identity)
    {
        return None;
    }
    match v.get("about")? {
        Value::Null => Some(Reference::None),
        Value::Bool(false) => Some(Reference::Unusable),
        Value::String(s) => Link::parse(s).map(Reference::Named),
        _ => None,
    }
}

/// A listed ask. `session` is the raiser, or `None` when this machine holds
/// no record of the ask.
#[derive(Debug, Clone)]
pub struct Ask {
    pub identity: String,
    pub session: Option<String>,
}

/// The escalations recorded in `session`, each as its identity and what it
/// names. `None` for an entry without a readable evidence list.
pub fn recorded(session: &str) -> Result<Vec<(String, Option<Reference>)>, koto::Refused> {
    let listed = koto::run(&[
        "decisions",
        "list",
        "--format=v1",
        "--kind=escalate",
        "--",
        session,
    ])?;
    Ok(listed
        .get("decisions")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[])
        .iter()
        .filter_map(|d| {
            let decision = d.get("decision")?;
            let sid = decision.pointer("/session/id").and_then(Value::as_str)?;
            let id = d.get("id").and_then(Value::as_str)?;
            Some((format!("{sid}/{id}"), from_decision(decision)))
        })
        .collect())
}

/// What each ask names: what was kept, else one read per raising session,
/// [`POOL`] at a time and none past `deadline`.
fn references(asks: &[Ask], deadline: Instant) -> BTreeMap<String, Reference> {
    let mut out = BTreeMap::new();
    let mut wanted: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for a in asks {
        if let Some(r) = kept_ref(&a.identity) {
            out.insert(a.identity.clone(), r);
            continue;
        }
        match a.session.as_deref().filter(|s| name_ok(s)) {
            Some(s) => wanted.entry(s).or_default().push(&a.identity),
            None => {
                out.insert(
                    a.identity.clone(),
                    Reference::Unread("this machine has no record of the ask".into()),
                );
            }
        }
    }
    let sessions: Vec<&str> = wanted.keys().copied().collect();
    let read = koto::by(deadline, || koto::pooled(&sessions, POOL, |s| recorded(s)));
    for (session, r) in sessions.iter().zip(read) {
        let (found, why) = match r {
            Ok(v) => (
                v.into_iter().collect::<BTreeMap<_, _>>(),
                "koto's record of the raising session doesn't show it".to_string(),
            ),
            Err(e) => (BTreeMap::new(), short(&e.error)),
        };
        for identity in &wanted[session] {
            let r = match found.get(*identity).cloned().flatten() {
                Some(r) => {
                    keep(identity, &r);
                    r
                }
                None => Reference::Unread(why.clone()),
            };
            out.insert(identity.to_string(), r);
        }
    }
    out
}

// ---------------------------------------------------------------------------
// What became of each

/// What a read of one pull request or issue found.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Found {
    Merged,
    Closed,
    Open,
    Failed(String),
}

/// A read, and when it was made; `at` is `None` when none was.
#[derive(Debug, Clone)]
struct State {
    found: Found,
    at: Option<String>,
}

fn state_dir() -> Option<PathBuf> {
    kept::state_dir("about-states")
}

fn state_file(l: &Link) -> Option<PathBuf> {
    Some(state_dir()?.join(format!("{}.json", l.key())))
}

fn keep_state(l: &Link, found: &Found, at: &str) {
    let (result, error) = match found {
        Found::Merged => ("merged", None),
        Found::Closed => ("closed", None),
        Found::Open => ("open", None),
        Found::Failed(e) => ("failed", Some(e)),
    };
    if let (Some(d), Some(path)) = (state_dir(), state_file(l)) {
        let v = json!({"v": 1, "of": l.key(), "result": result, "error": error, "at": at});
        kept::write_private(&d, &path, &v);
    }
}

/// The kept state of `l`, while it still stands: a merge always, closed and
/// open for `fresh` seconds, a failure for [`FAILED_SECS`].
fn kept_state(l: &Link, fresh: i64) -> Option<State> {
    let v = kept::read_private(&state_file(l)?)?;
    let s = |k: &str| v.get(k).and_then(Value::as_str);
    if v.get("v").and_then(Value::as_u64) != Some(1) || s("of") != Some(l.key().as_str()) {
        return None;
    }
    let at = s("at")?;
    // A time ahead of the clock can't be aged, so it doesn't stand.
    let age = Some(now_seconds() - epoch_seconds(at)?).filter(|a| *a >= 0)?;
    let (found, stands) = match s("result")? {
        "merged" => (Found::Merged, true),
        "closed" => (Found::Closed, age < fresh),
        "open" => (Found::Open, age < fresh),
        "failed" => (
            Found::Failed(short(s("error").unwrap_or("no reason was kept"))),
            age < FAILED_SECS,
        ),
        _ => return None,
    };
    stands.then(|| State {
        found,
        at: Some(at.to_string()),
    })
}

/// The request for `n` references: each owner, repository and number is a
/// variable, so nothing an ask carries is in the text.
fn query(n: usize) -> String {
    let vars: Vec<String> = (0..n)
        .map(|i| format!("$o{i}:String!,$r{i}:String!,$n{i}:Int!"))
        .collect();
    let parts: Vec<String> = (0..n)
        .map(|i| {
            format!(
                "a{i}:repository(owner:$o{i},name:$r{i}){{issueOrPullRequest(number:$n{i}){{__typename ...on PullRequest{{pull:state}} ...on Issue{{issue:state}}}}}}"
            )
        })
        .collect();
    format!("query({}){{{}}}", vars.join(","), parts.join(" "))
}

/// What GitHub's answer says of reference `i`.
fn found_in(answer: &Value, i: usize) -> Found {
    let alias = format!("a{i}");
    let item = answer.pointer(&format!("/data/{alias}/issueOrPullRequest"));
    let s = |k: &str| item.and_then(|v| v.get(k)).and_then(Value::as_str);
    match (s("pull"), s("issue")) {
        (Some("MERGED"), _) => Found::Merged,
        (Some("CLOSED"), _) | (_, Some("CLOSED")) => Found::Closed,
        (Some("OPEN"), _) | (_, Some("OPEN")) => Found::Open,
        _ => {
            let why = answer
                .get("errors")
                .and_then(Value::as_array)
                .and_then(|es| {
                    es.iter().find(|e| {
                        e.pointer("/path/0").and_then(Value::as_str) == Some(alias.as_str())
                    })
                })
                .and_then(|e| e.get("message"))
                .and_then(Value::as_str)
                .unwrap_or("GitHub's answer doesn't say");
            Found::Failed(short(why))
        }
    }
}

/// A failure's own words, cut short. [`note`] makes them safe to print.
fn short(s: &str) -> String {
    s.trim().chars().take(200).collect()
}

/// Read every link in one request, bounded at `bound`.
fn fetch(links: &[&Link], bound: Duration) -> Vec<Found> {
    let mut args: Vec<String> = vec![
        "graphql".into(),
        "-f".into(),
        format!("query={}", query(links.len())),
    ];
    for (i, l) in links.iter().enumerate() {
        for (flag, name, value) in [
            ("-f", "o", l.owner.clone()),
            ("-f", "r", l.repo.clone()),
            ("-F", "n", l.n.to_string()),
        ] {
            args.push(flag.into());
            args.push(format!("{name}{i}={value}"));
        }
    }
    let argv: Vec<&str> = args.iter().map(String::as_str).collect();
    let all = |why: String| vec![Found::Failed(short(&why)); links.len()];
    let out = match needcheck::run_gh(&argv, bound) {
        Ok(o) => o,
        Err(e) => return all(e),
    };
    // gh exits non-zero when any one reference failed, with the others'
    // results still printed.
    match serde_json::from_str::<Value>(&out.stdout) {
        Ok(v) if v.get("data").is_some_and(Value::is_object) => {
            (0..links.len()).map(|i| found_in(&v, i)).collect()
        }
        _ => all(format!("the GitHub read failed: {}", out.stderr.trim())),
    }
}

/// Whether what a read stopped at `bound` found is kept. A failure under a
/// bound cut short by the caller's own deadline may be no failure of
/// GitHub's, and keeping it would hold every session here off for it.
fn worth_keeping(found: &Found, bound: Duration) -> bool {
    !matches!(found, Found::Failed(_)) || bound >= needcheck::CHECK_TIMEOUT
}

/// The state of each link, by its key: what still stands from an earlier
/// read ([`kept_state`]), else one request. A link past
/// [`MAX_PER_REQUEST`], or with no time left before `deadline`, is not read.
fn states(links: &[&Link], fresh: i64, deadline: Instant) -> BTreeMap<String, State> {
    let mut out = BTreeMap::new();
    let mut todo: Vec<&Link> = Vec::new();
    let mut seen = BTreeSet::new();
    for l in links {
        if !seen.insert(l.key()) {
            continue;
        }
        match kept_state(l, fresh) {
            Some(s) => {
                out.insert(l.key(), s);
            }
            None => todo.push(l),
        }
    }
    let skipped = |why: &str| State {
        found: Found::Failed(why.to_string()),
        at: None,
    };
    let rest = todo.split_off(todo.len().min(MAX_PER_REQUEST));
    for l in rest {
        out.insert(
            l.key(),
            skipped("one listing reads at most 50 of them, and a later one reads the rest"),
        );
    }
    let left = deadline.saturating_duration_since(Instant::now());
    if todo.is_empty() {
        return out;
    }
    if left.is_zero() {
        for l in todo {
            out.insert(l.key(), skipped("this listing had no time left to read it"));
        }
        return out;
    }
    let bound = left.min(needcheck::CHECK_TIMEOUT);
    let read = fetch(&todo, bound);
    let at = kept::now_rfc3339();
    for (l, found) in todo.into_iter().zip(read) {
        if worth_keeping(&found, bound) {
            keep_state(l, &found, &at);
        }
        out.insert(
            l.key(),
            State {
                found,
                at: Some(at.clone()),
            },
        );
    }
    out
}

// ---------------------------------------------------------------------------
// The notes

fn note_of(
    url: Option<String>,
    result: &str,
    at: Option<&str>,
    error: Option<String>,
    note: String,
) -> Value {
    let age = at
        .and_then(epoch_seconds)
        .map(|t| (now_seconds() - t).max(0));
    json!({
        "url": url,
        "result": result,
        "read_at": at,
        "age_seconds": age,
        "error": error,
        "note": note,
    })
}

/// The note on one ask: `null` when it names nothing. A failure's words came
/// from koto or GitHub, so they are made safe to print here.
fn note(r: &Reference, states: &BTreeMap<String, State>) -> Value {
    let l = match r {
        Reference::None => return Value::Null,
        Reference::Unusable => {
            let note =
                "no usable reference: what it names isn't one GitHub pull request or issue URL";
            return note_of(None, "unusable", None, None, note.into());
        }
        Reference::Unread(why) => {
            let why = untrusted::text(why);
            let note = format!(
                "its reference can't be read here, so whether it has one is unknown: {why}"
            );
            return note_of(None, "unknown", None, Some(why), note);
        }
        Reference::Named(l) => l,
    };
    let (url, what) = (Some(l.url()), l.short());
    let Some(s) = states.get(&l.key()) else {
        return note_of(url, "unread", None, None, format!("{what} was not read"));
    };
    let at = s.at.as_deref();
    let when = at.unwrap_or("at an unknown time");
    let still = "the ask is still open and may no longer be needed";
    let (result, error, note) = match &s.found {
        Found::Merged => (
            "merged",
            None,
            format!("{what} is merged (read {when}); {still}"),
        ),
        Found::Closed => (
            "closed",
            None,
            format!("{what} is closed (read {when}); {still}"),
        ),
        Found::Open => ("open", None, format!("{what} is open (read {when})")),
        Found::Failed(why) => {
            let why = untrusted::text(why);
            let note = match at {
                Some(t) => format!(
                    "whether {what} has merged or closed couldn't be read (tried {t}): {why}"
                ),
                None => format!("whether {what} has merged or closed hasn't been read: {why}"),
            };
            ("unread", Some(why), note)
        }
    };
    note_of(url, result, at, error, note)
}

/// The note on each reference. A closed or open result is taken from an
/// earlier read when it is less than `fresh` seconds old.
pub fn notes_on(
    refs: &BTreeMap<String, Reference>,
    fresh: i64,
    deadline: Instant,
) -> Map<String, Value> {
    let links: Vec<&Link> = refs
        .values()
        .filter_map(|r| match r {
            Reference::Named(l) => Some(l),
            _ => None,
        })
        .collect();
    let states = states(&links, fresh, deadline);
    refs.iter()
        .map(|(id, r)| (id.clone(), note(r, &states)))
        .collect()
}

/// The note on each ask, by identity. Both reads end by `deadline`, and a
/// read that fails is in its own ask's note, never an error.
pub fn notes(asks: &[Ask], deadline: Instant) -> Map<String, Value> {
    let refs = references(
        asks,
        deadline.min(Instant::now() + koto::scaled(REFERENCE_BUDGET)),
    );
    notes_on(&refs, needcheck::FRESH_SECS, deadline)
}

/// Drop what is kept of an ask that is closed.
pub fn forget(identity: &str) {
    if let Some(p) = ref_file(identity) {
        let _ = std::fs::remove_file(p);
    }
}

/// Whether a note says the pull request or issue is done with.
pub fn is_done(note: &Value) -> bool {
    matches!(
        note.get("result").and_then(Value::as_str),
        Some("merged" | "closed")
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_whole_url_is_a_reference() {
        for ok in [
            "https://github.com/o/r/pull/12",
            "https://github.com/o-1/r.x_y/issues/3",
        ] {
            assert_eq!(Link::parse(ok).expect(ok).url(), ok);
        }
        for bad in [
            "",
            "o/r#12",
            "#12",
            "http://github.com/o/r/pull/12",
            "https://github.com/o/r/pull/12/files",
            "https://github.com/o/r/pull/12#issuecomment-1",
            "https://github.com/o/r/pull/12?x=1",
            "https://github.com/o/r/pull/012",
            "https://github.com/o/r/pull/12 ",
            "https://github.com/o/r/pull/2147483648",
            "https://github.com/../r/pull/1",
            "https://github.com/o/r\"){x}/pull/1",
            "https://github.com.evil.example/o/r/pull/1",
            "https://github.com/o/r/tree/1",
        ] {
            assert_eq!(Link::parse(bad), None, "{bad}");
        }
    }

    #[test]
    fn a_decisions_evidence_names_one_url_or_nothing_usable() {
        let d = |values: &[&str]| {
            let ev: Vec<Value> = values
                .iter()
                .map(|v| json!({"kind": "pointer", "value": v}))
                .collect();
            from_decision(&json!({"evidence": ev}))
        };
        let url = "https://github.com/o/r/pull/1";
        let about = format!("about:{url}");
        assert_eq!(d(&[]), Some(Reference::None));
        assert_eq!(d(&[url]), Some(Reference::None));
        assert_eq!(
            d(&["other", &about]),
            Some(Reference::Named(Link::parse(url).unwrap()))
        );
        assert_eq!(d(&["about:o/r#1"]), Some(Reference::Unusable));
        assert_eq!(d(&[&about, &about]), Some(Reference::Unusable));
        assert_eq!(from_decision(&json!({})), None);
    }

    #[test]
    fn a_failure_under_a_bound_we_cut_short_is_not_kept() {
        let full = needcheck::CHECK_TIMEOUT;
        let cut = full - Duration::from_millis(1);
        let failed = Found::Failed("gh did not answer".into());
        assert!(worth_keeping(&failed, full));
        assert!(!worth_keeping(&failed, cut));
        for found in [Found::Merged, Found::Closed, Found::Open] {
            assert!(worth_keeping(&found, cut), "{found:?}");
        }
    }

    #[test]
    fn the_request_holds_no_part_of_a_reference() {
        let q = query(2);
        assert!(q.contains("a1:repository(owner:$o1,name:$r1)"));
        assert!(q.contains("$n1:Int!"));
        assert!(!q.contains("a2:"));
    }

    #[test]
    fn an_answer_is_read_one_reference_at_a_time() {
        let v = json!({
            "data": {
                "a0": {"issueOrPullRequest": {"__typename": "PullRequest", "pull": "MERGED"}},
                "a1": {"issueOrPullRequest": {"__typename": "Issue", "issue": "CLOSED"}},
                "a2": {"issueOrPullRequest": {"__typename": "PullRequest", "pull": "OPEN"}},
                "a3": {"issueOrPullRequest": null},
                "a4": null
            },
            "errors": [{"path": ["a3", "issueOrPullRequest"], "message": "Could not resolve"}]
        });
        assert_eq!(found_in(&v, 0), Found::Merged);
        assert_eq!(found_in(&v, 1), Found::Closed);
        assert_eq!(found_in(&v, 2), Found::Open);
        assert_eq!(found_in(&v, 3), Found::Failed("Could not resolve".into()));
        assert!(matches!(found_in(&v, 4), Found::Failed(_)));
    }
}
