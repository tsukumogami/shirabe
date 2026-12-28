//! Accepting a report that came back as an issue or a comment.
//!
//! A verdict is a comment on the issue whose whole body is one fixed line. It
//! names what was judged and the sum of its text. It counts only while its
//! author may write to the repository and the text still has that sum, so an
//! edit takes it back by itself. The words of a verdict inside any other text
//! count for nothing, whoever wrote it.
//!
//! A text that has such a verdict stays a report when an edit takes the
//! opening line away or alters it: see [`Tracker::known`].
//!
//! What can't be read is never taken for a yes: see [`State::CantTell`].

use std::collections::HashMap;
use std::io::Write;
use std::process::{Command, Stdio};

use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use super::Fault;

const OPENING: &str = include_str!("../../../../scripts/fault-report/opening-line.txt");

/// Where shirabe's own reports are filed.
const TRACKER: &str = "tsukumogami/shirabe";

/// Whether a text starts with the opening line.
fn is_report(body: &str) -> bool {
    body.starts_with(OPENING.trim_end())
}

/// An issue, or a comment on it.
pub struct Reference {
    host: Option<String>,
    /// `owner/repo`; without one it is the checkout's repository.
    repo: Option<String>,
    issue: u64,
    comment: Option<u64>,
}

impl Reference {
    /// Reads `7`, `#7`, `owner/repo#7` or the issue's address, each with
    /// `#issuecomment-<id>` behind it for a comment. Nothing else gets to gh.
    pub fn parse(text: &str) -> Result<Reference, Fault> {
        let wrong = || {
            Fault::usage(
                "give 7, #7, owner/repo#7 or the issue's address on github.com or GH_HOST, with \
                 #issuecomment-<number> behind it for a comment",
            )
        };
        let (text, comment) = match text.split_once("#issuecomment-") {
            Some((before, id)) => (before, Some(number(id).ok_or_else(wrong)?)),
            None => (text, None),
        };
        let (mut host, mut repo) = (None, None);
        let issue = if let Some(rest) = text.strip_prefix("https://") {
            let parts: Vec<&str> = rest.split('/').collect();
            let [at, owner, name, "issues" | "pull", n] = parts[..] else {
                return Err(wrong());
            };
            let own = std::env::var("GH_HOST").unwrap_or_default();
            if at != "github.com" && at != own {
                return Err(wrong());
            }
            host = Some(at.to_string());
            repo = Some(format!("{owner}/{name}"));
            n
        } else if let Some((before, n)) = text.split_once('#') {
            repo = Some(before.to_string()).filter(|r| !r.is_empty());
            n
        } else {
            text
        };
        if repo.as_deref().is_some_and(|r| !repo_ok(r)) {
            return Err(wrong());
        }
        Ok(Reference {
            host,
            repo,
            issue: number(issue).ok_or_else(wrong)?,
            comment,
        })
    }

    /// What a verdict calls it.
    fn name(&self) -> String {
        match self.comment {
            Some(id) => format!("comment {id}"),
            None => format!("issue {}", self.issue),
        }
    }
}

fn number(s: &str) -> Option<u64> {
    let plain = !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit()) && !s.starts_with('0');
    plain.then(|| s.parse().ok()).flatten()
}

fn repo_ok(s: &str) -> bool {
    let word = |w: &str| {
        !w.is_empty()
            && !w.starts_with(['.', '-'])
            && w.bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
    };
    // A repository such as `.github` starts with a dot.
    s.split_once('/')
        .is_some_and(|(owner, name)| word(owner) && word(name.strip_prefix('.').unwrap_or(name)))
}

/// The text of an issue (with its title) or of a comment, as GitHub has it.
pub struct Reading {
    pub title: Option<String>,
    pub body: String,
    /// GitHub's count of an issue's comments, when it came with the text.
    comments: Option<u64>,
}

impl Reading {
    /// The text as a script hands it in: `{"title":…,"body":…}`, for a comment
    /// without a title.
    pub fn from_json(bytes: &[u8], what: &Reference) -> Result<Reading, Fault> {
        let v: Value = serde_json::from_slice(bytes).map_err(|_| not_a_text())?;
        Reading::of(&v, what.comment.is_none())
    }

    fn of(v: &Value, titled: bool) -> Result<Reading, Fault> {
        let title = match titled {
            true => Some(v["title"].as_str().ok_or_else(not_a_text)?.to_string()),
            false => None,
        };
        // GitHub gives an empty body as null.
        let body = match v.get("body") {
            Some(Value::Null) => "",
            Some(Value::String(s)) => s,
            _ => return Err(not_a_text()),
        };
        Ok(Reading {
            title,
            body: body.to_string(),
            comments: v["comments"].as_u64(),
        })
    }

    /// The SHA-256 of the very text, white space included: what a verdict
    /// names is what was read, to the last character.
    pub fn sum(&self) -> String {
        let mut h = Sha256::new();
        match &self.title {
            // A title is one line, so the line end shows where the body starts.
            Some(title) => {
                h.update(b"shirabe fault report verdict: issue\n");
                h.update(title.as_bytes());
                h.update(b"\n");
            }
            None => h.update(b"shirabe fault report verdict: comment\n"),
        }
        h.update(self.body.as_bytes());
        h.finalize().iter().map(|b| format!("{b:02x}")).collect()
    }
}

fn not_a_text() -> Fault {
    Fault::unreachable("what came back isn't an issue or a comment")
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Word {
    Accepted,
    TurnedDown,
}

/// The whole body of a verdict. [`is_verdict`] knows this form, and so does
/// `fault_has_verdict` in scripts/lib/fault-marking.sh: all three change
/// together, and a test in tests/fault_report_accept.rs compares them.
fn verdict(word: Word, what: &str, sum: &str) -> String {
    let word = match word {
        Word::Accepted => "accepted",
        Word::TurnedDown => "turned down",
    };
    format!("Fault report {word}: {what}, SHA-256 {sum}")
}

/// Whether a comment is a verdict, on `what` or, without one, on anything.
fn is_verdict(body: &str, what: Option<&str>) -> bool {
    let Some((before, sum)) = body.split_once(", SHA-256 ") else {
        return false;
    };
    let named = ["Fault report accepted: ", "Fault report turned down: "]
        .iter()
        .find_map(|start| before.strip_prefix(start));
    let hex = |b: u8| b.is_ascii_digit() || (b'a'..=b'f').contains(&b);
    sum.len() == 64
        && sum.bytes().all(hex)
        && named.is_some_and(|n| what.is_none_or(|what| n == what))
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum State {
    Accepted,
    TurnedDown,
    /// Nobody with the right to has judged this text.
    Unread,
    /// The newest verdict can't be weighed, because GitHub didn't say whether
    /// its author may write.
    CantTell,
}

/// One repository on GitHub, read and written with the `gh` of the person.
pub struct Tracker {
    host: Option<String>,
    base: String,
    writers: HashMap<String, Option<bool>>,
}

enum Failure {
    Missing,
    Other,
}

impl Tracker {
    pub fn of(what: &Reference) -> Tracker {
        // gh fills in the two words from the checkout.
        let repo = what.repo.as_deref().unwrap_or("{owner}/{repo}");
        Tracker {
            host: what.host.clone(),
            base: format!("repos/{repo}"),
            writers: HashMap::new(),
        }
    }

    /// One call of `gh api`; the JSON values it printed, one for each page.
    fn call(&self, args: &[&str], input: Option<&Value>) -> Result<Vec<Value>, Failure> {
        let mut gh = Command::new("gh");
        gh.arg("api");
        if let Some(host) = &self.host {
            gh.args(["--hostname", host]);
        }
        let mut child = gh
            .args(args)
            .env_remove("GH_FORCE_TTY")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|_| Failure::Other)?;
        if let (Some(mut to), Some(v)) = (child.stdin.take(), input) {
            // One that ends early says so with its status.
            let _ = to.write_all(v.to_string().as_bytes());
        }
        let done = child.wait_with_output().map_err(|_| Failure::Other)?;
        if !done.status.success() {
            let missing = String::from_utf8_lossy(&done.stderr).contains("(HTTP 404)");
            return Err(if missing {
                Failure::Missing
            } else {
                Failure::Other
            });
        }
        serde_json::Deserializer::from_slice(&done.stdout)
            .into_iter::<Value>()
            .collect::<Result<_, _>>()
            .map_err(|_| Failure::Other)
    }

    fn get(&self, path: &str) -> Result<Value, Failure> {
        let mut all = self.call(&["--method", "GET", path], None)?;
        all.pop().ok_or(Failure::Other)
    }

    /// All entries of a list, from every page.
    fn list(&self, path: &str) -> Result<Vec<Value>, Fault> {
        let pages = self
            .call(&["--method", "GET", "--paginate", path], None)
            .map_err(|_| no_answer("a list of issues or comments"))?;
        let mut all = Vec::new();
        for page in pages {
            match page {
                Value::Array(items) => all.extend(items),
                _ => return Err(no_answer("a list of issues or comments")),
            }
        }
        Ok(all)
    }

    fn comments(&self, issue: u64) -> Result<Vec<Value>, Fault> {
        self.list(&format!(
            "{}/issues/{issue}/comments?per_page=100",
            self.base
        ))
    }

    /// The text as it is now, its author and its address.
    pub fn read(&self, what: &Reference) -> Result<(Reading, String, String), Fault> {
        let path = match what.comment {
            Some(id) => format!("{}/issues/comments/{id}", self.base),
            None => format!("{}/issues/{}", self.base, what.issue),
        };
        let v = self.get(&path).map_err(|_| no_answer(&what.name()))?;
        let under = |v: &Value| {
            let at = v["issue_url"].as_str().unwrap_or("");
            at.ends_with(&format!("/issues/{}", what.issue))
        };
        if what.comment.is_some() && !under(&v) {
            return Err(Fault::usage("that comment belongs to another issue"));
        }
        let word = |v: &Value| v.as_str().unwrap_or("-").to_string();
        Ok((
            Reading::of(&v, what.comment.is_none())?,
            word(&v["user"]["login"]),
            word(&v["html_url"]),
        ))
    }

    /// The comments of an issue, and every text there with its address: the
    /// issue's own first, then each comment's with its number.
    #[allow(clippy::type_complexity)]
    fn texts(
        &self,
        what: &Reference,
    ) -> Result<(Vec<Value>, Vec<(Option<u64>, Reading, String)>), Fault> {
        let comments = self.comments(what.issue)?;
        let (reading, _, link) = self.read(what)?;
        let mut texts = vec![(None, reading, link)];
        for c in &comments {
            let link = c["html_url"].as_str().unwrap_or("-").to_string();
            texts.push((c["id"].as_u64(), Reading::of(c, false)?, link));
        }
        Ok((comments, texts))
    }

    /// Whether an account may write to the repository now; `None` when GitHub
    /// doesn't say.
    fn may_write(&mut self, login: &str) -> Option<bool> {
        let plain = |b: u8| b.is_ascii_alphanumeric() || b == b'-' || b == b'_';
        if login.is_empty() || !login.bytes().all(plain) {
            return Some(false);
        }
        if let Some(known) = self.writers.get(login) {
            return *known;
        }
        let path = format!("{}/collaborators/{login}/permission", self.base);
        // The field knows admin, write, read and none: triage is `read`,
        // maintain is `write`.
        let may = match self.get(&path) {
            Ok(v) => v["permission"]
                .as_str()
                .map(|p| p == "admin" || p == "write"),
            Err(Failure::Missing) => Some(false),
            Err(Failure::Other) => None,
        };
        self.writers.insert(login.to_string(), may);
        may
    }

    /// Whether a text is a report: it starts with the opening line, or a
    /// verdict in `comments`, those of its issue, names it, whatever its sum,
    /// by an account that may write now. So an edit that takes the line away
    /// doesn't turn a judged report into an ordinary text. `None` when GitHub
    /// doesn't say who may write.
    fn known(&mut self, comments: &[Value], what: &Reference, body: &str) -> Option<bool> {
        if is_report(body) {
            return Some(true);
        }
        let name = what.name();
        let mut all_told = true;
        for c in comments {
            if !c["body"]
                .as_str()
                .is_some_and(|b| is_verdict(b, Some(&name)))
            {
                continue;
            }
            match self.may_write(c["user"]["login"].as_str().unwrap_or("")) {
                Some(true) => return Some(true),
                Some(false) => {}
                None => all_told = false,
            }
        }
        all_told.then_some(false)
    }

    /// Whether a text is a report, and where it stands: `None` for no report.
    /// The comments are read once, and only when they can matter.
    pub fn judge(&mut self, what: &Reference, reading: &Reading) -> Result<Option<State>, Fault> {
        if !is_report(&reading.body) && reading.comments == Some(0) {
            return Ok(None);
        }
        let comments = self.comments(what.issue)?;
        let known = self
            .known(&comments, what, &reading.body)
            .ok_or_else(|| no_answer("the permission of a verdict's author"))?;
        Ok(known.then(|| self.weigh(&comments, what, &reading.sum())))
    }

    /// What `comments`, those of its issue, say about a text.
    fn weigh(&mut self, comments: &[Value], what: &Reference, sum: &str) -> State {
        let accepted = verdict(Word::Accepted, &what.name(), sum);
        let turned_down = verdict(Word::TurnedDown, &what.name(), sum);
        let mut said: Vec<(u64, State, &str)> = comments
            .iter()
            .filter_map(|c| {
                let state = match c["body"].as_str()? {
                    b if b == accepted => State::Accepted,
                    b if b == turned_down => State::TurnedDown,
                    _ => return None,
                };
                let login = c["user"]["login"].as_str().unwrap_or("");
                Some((c["id"].as_u64()?, state, login))
            })
            .collect();
        said.sort_by_key(|(id, ..)| std::cmp::Reverse(*id));
        for (_, state, login) in said {
            match self.may_write(login) {
                Some(true) => return state,
                Some(false) => {}
                None => return State::CantTell,
            }
        }
        State::Unread
    }

    /// Post a verdict on `reading`, for an account that may write. Returns the
    /// new comment's address.
    pub fn post(
        &mut self,
        what: &Reference,
        reading: &Reading,
        word: Word,
    ) -> Result<String, Fault> {
        let me = self.get("user").map_err(|_| no_answer("your account"))?;
        match self.may_write(me["login"].as_str().unwrap_or("")) {
            Some(true) => {}
            Some(false) => {
                return Err(Fault::refused(
                    "the account gh is signed in with has no write permission in this repository",
                ))
            }
            None => return Err(no_answer("your account's permission")),
        }
        let path = format!("{}/issues/{}/comments", self.base, what.issue);
        let body = json!({"body": verdict(word, &what.name(), &reading.sum())});
        let done = self
            .call(&["--method", "POST", &path, "--input", "-"], Some(&body))
            .map_err(|_| {
                Fault::unreachable("GitHub didn't take the comment, or didn't say that it did")
            })?;
        let link = done.first().and_then(|v| v["html_url"].as_str());
        Ok(link.unwrap_or("-").to_string())
    }
}

fn no_answer(what: &str) -> Fault {
    Fault::unreachable(format!("GitHub couldn't be asked for {what}"))
}

/// What nobody has read: the addresses, each with whether that is known, and
/// whether the search gave everything it has.
pub struct Listed {
    pub links: Vec<(String, State)>,
    pub whole: bool,
}

/// All reports among the issues and comments of shirabe's tracker that nobody
/// accepted or turned down as they read now. `since` is the time from which
/// the newest are read besides, as the search lags.
pub fn unread(since: &str) -> Result<Listed, Fault> {
    let mut tracker = Tracker {
        host: Some("github.com".into()),
        base: format!("repos/{TRACKER}"),
        writers: HashMap::new(),
    };
    let mut whole = true;
    let mut issues = std::collections::BTreeSet::new();
    let opening = format!("in:body,comments \"{}\"", OPENING.trim_end());
    // An edit may have taken the opening line away since a verdict.
    let judged = "in:comments \"Fault report\" \"SHA-256\"".to_string();
    for (kind, words) in [
        ("is:issue", &opening),
        ("is:pr", &opening),
        ("is:issue", &judged),
        ("is:pr", &judged),
    ] {
        let query = format!("q=repo:{TRACKER} {kind} {words}");
        let pages = tracker
            .call(
                &[
                    "--method",
                    "GET",
                    "--paginate",
                    "search/issues?per_page=100",
                    "-f",
                    &query,
                ],
                None,
            )
            .map_err(|_| no_answer("its search"))?;
        for page in pages {
            let items = page["items"]
                .as_array()
                .ok_or_else(|| no_answer("its search"))?;
            issues.extend(items.iter().filter_map(|i| i["number"].as_u64()));
            // GitHub's search never gives more than a thousand.
            whole &= page["incomplete_results"] == json!(false)
                && page["total_count"].as_u64().is_some_and(|n| n <= 1000);
        }
    }
    let starts = |v: &Value| v["body"].as_str().is_some_and(is_report);
    let base = tracker.base.clone();
    let query = format!("since={since}&per_page=100");
    for i in tracker.list(&format!("{base}/issues?state=all&{query}"))? {
        issues.extend(i["number"].as_u64().filter(|_| starts(&i)));
    }
    for c in tracker.list(&format!("{base}/issues/comments?{query}"))? {
        let at = c["issue_url"].as_str().and_then(|u| u.rsplit('/').next());
        let judges = c["body"].as_str().is_some_and(|b| is_verdict(b, None));
        issues.extend(at.and_then(number).filter(|_| judges || starts(&c)));
    }

    let mut links = Vec::new();
    for issue in issues {
        let mut what = Reference {
            host: tracker.host.clone(),
            repo: Some(TRACKER.into()),
            issue,
            comment: None,
        };
        let Ok((comments, texts)) = tracker.texts(&what) else {
            // One that can't be read, deleted or moved since perhaps, doesn't
            // hide the others.
            let link = format!("https://github.com/{TRACKER}/issues/{issue}");
            links.push((link, State::CantTell));
            continue;
        };
        for (comment, reading, link) in texts {
            what.comment = comment;
            let state = match tracker.known(&comments, &what, &reading.body) {
                Some(false) => continue,
                Some(true) => tracker.weigh(&comments, &what, &reading.sum()),
                None => State::CantTell,
            };
            match state {
                State::Accepted | State::TurnedDown => {}
                state => links.push((link, state)),
            }
        }
    }
    Ok(Listed { links, whole })
}
