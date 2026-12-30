//! The question lifecycle writes koto keeps for a fleet: a raise's key and
//! link, a moot close, a close on the owner's intent, and an adoption link.
//!
//! koto records each of these and judges its writer when the record is read,
//! so a write by the wrong session lands and then counts for nothing. Every
//! command here checks the writer rule first and writes nothing when it
//! fails, naming the rule. koto judges by the tree as it was when the
//! question was raised, and the check here reads the tree as it is now, so
//! the two can differ: a close is reported as done only when koto's reply
//! says it counts ([`counted`]).

use std::collections::BTreeSet;

use serde_json::{json, Value};

use super::koto::{self, History};
use super::{name_ok, session, untrusted, Failure, EXIT_NO_PERSON, EXIT_UNCONFIRMED, OWNER};

/// How many dispatcher hops a walk follows before it stops: deeper than any
/// fleet a coordinator runs.
const MAX_CHAIN: usize = 64;

/// The longest key `raise --key` takes, in bytes: koto's label cap.
pub const MAX_KEY: usize = 128;

/// `session` and the sessions above it, following `koto session origin`'s
/// dispatcher up to the first session nothing dispatched: `session` itself is
/// the first element and the tree's root the last. A session koto doesn't hold
/// ends the walk.
pub fn dispatch_chain(session: &str) -> Result<Vec<String>, Failure> {
    let mut chain = vec![session.to_string()];
    let mut cur = session.to_string();
    for _ in 0..MAX_CHAIN {
        if !name_ok(&cur) {
            break;
        }
        let o = match koto::run(&["session", "origin", "--", &cur]) {
            Ok(o) => o,
            Err(r) if r.not_found() => break,
            Err(r) => return Err(r.into()),
        };
        if o.pointer("/origin/state").and_then(Value::as_str) != Some("dispatched") {
            break;
        }
        match o.pointer("/origin/dispatcher").and_then(Value::as_str) {
            Some(d) if !d.is_empty() && !chain.iter().any(|c| c == d) => {
                chain.push(d.to_string());
                cur = d.to_string();
            }
            _ => break,
        }
    }
    Ok(chain)
}

/// Whether `key` is `<unit>/<decision>`: two parts, each starting with a
/// letter or digit and holding only letters, digits, `.`, `_` and `-`.
pub fn key_ok(key: &str) -> bool {
    let part = |p: &str| {
        p.chars().next().is_some_and(|c| c.is_ascii_alphanumeric())
            && p.chars()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
    };
    key.len() <= MAX_KEY && matches!(key.split_once('/'), Some((u, d)) if part(u) && part(d))
}

/// What the check for an open key found.
pub struct KeyCheck {
    /// The open question carrying the key, as (identity, raiser).
    open: Option<(String, String)>,
    /// What the combined read couldn't show, when it was partial or failed.
    unread: Option<String>,
}

/// The open question in `raiser`'s tree that carries `key`, if any. The
/// tree is everything open at and below its root: koto's combined read,
/// which names the key of every open question in the tree across machines,
/// then koto's local listing at the root, each question's history read on
/// the bounded pool for its key.
///
/// A combined read that is partial or fails leaves the check to the local
/// listing, and `unread` says what wasn't checked. When the local listing or
/// a history can't be read the raise is refused naming the read, since a key
/// open on this machine would go unseen.
pub fn open_with_key(raiser: &str, key: &str) -> Result<KeyCheck, Failure> {
    let unread = |what: String, why: &str| {
        Failure::refused(
            "key",
            format!("the check that --key {key} is not already open in this tree couldn't read {what}: {why}; nothing was recorded. Raise it again once koto answers"),
        )
    };
    let chain = dispatch_chain(raiser).map_err(|f| {
        unread(
            format!("the dispatcher chain above {raiser} (koto session origin)"),
            &f.message,
        )
    })?;
    let root = chain.last().cloned().unwrap_or_else(|| raiser.to_string());
    let mut not_seen = None;
    match koto::fleet_read(OWNER, &root, koto::fleet_read_timeout()?) {
        Ok(read) => {
            // A combined read that answers but names parts of the tree it
            // couldn't reach hasn't shown a key open in one of those parts.
            if let Some(parts) = read["unread"].as_array().filter(|a| !a.is_empty()) {
                not_seen = super::tree_unread_words(&super::printable_unread(parts));
            }
            for i in read["items"].as_array().map(Vec::as_slice).unwrap_or(&[]) {
                if i.get("key").and_then(Value::as_str) == Some(key) {
                    if let Some(id) = i.get("identity").and_then(Value::as_str) {
                        let by = i.get("raised_by").and_then(Value::as_str).unwrap_or("");
                        return Ok(KeyCheck {
                            open: Some((id.to_string(), by.to_string())),
                            unread: not_seen,
                        });
                    }
                }
            }
        }
        Err(r) => {
            not_seen = Some(format!(
                "koto's combined read at {root} didn't come back: {}",
                r.error
            ));
        }
    }
    let listed =
        koto::run(&["decisions", "open", "--at", &root, "--format", "v1"]).map_err(|r| {
            unread(
                format!("the open questions at {root} (koto decisions open --at {root})"),
                &r.error,
            )
        })?;
    let mut seen = BTreeSet::new();
    let Some(questions) = listed["questions"].as_array() else {
        return Err(unread(
            format!("the open questions at {root} (koto decisions open --at {root})"),
            "koto printed no `questions` list",
        ));
    };
    let ids: Vec<String> = questions
        .iter()
        .filter_map(|i| i.get("identity").and_then(Value::as_str))
        .filter(|id| seen.insert(id.to_string()))
        .map(str::to_string)
        .collect();
    let histories = koto::pooled(&ids, koto::READ_POOL, |id| History::read(id));
    for (id, h) in ids.into_iter().zip(histories) {
        let h = h.map_err(|r| {
            unread(
                format!("the history of {id} (koto decisions history {id})"),
                &r.error,
            )
        })?;
        if h.raw.pointer("/question/key").and_then(Value::as_str) == Some(key)
            && h.raw.get("open").and_then(Value::as_bool) != Some(false)
        {
            return Ok(KeyCheck {
                open: Some((id, h.raiser())),
                unread: not_seen,
            });
        }
    }
    Ok(KeyCheck {
        open: None,
        unread: not_seen,
    })
}

/// Refuse a raise whose key is already open in the raiser's tree, unless
/// `links_to` names that question. Returns what the check couldn't see, in
/// words, when the tree wasn't read whole.
pub fn check_key(
    raiser: &str,
    key: &str,
    links_to: Option<&str>,
) -> Result<Option<String>, Failure> {
    if !key_ok(key) {
        return Err(Failure::refused(
            "key",
            format!("--key {key:?} is not <unit>/<decision>: two parts of letters, digits, '.', '_' or '-', each starting with a letter or digit, {MAX_KEY} bytes at most"),
        ));
    }
    let check = open_with_key(raiser, key)?;
    match check.open {
        Some((id, by)) if links_to != Some(id.as_str()) => Err(Failure::refused(
            "key",
            format!(
                "the key {key} is already open in this tree as {id}, raised by {}; raise it again with --links-to {id} to link to it, or answer that one. Nothing was recorded.",
                untrusted::text(&by)
            ),
        )
        .with("open", json!(id))),
        _ => Ok(check.unread.map(|why| {
            format!("--key {key} was checked against this machine's open questions in this tree and what the tree's read returned, so it may already be open in a part that wasn't read. {why}")
        })),
    }
}

/// Ok when koto's reply to a closing write (`rec`, written in `in_`) says the
/// entry counts. One it stored without counting closed nothing, and one whose
/// `counts` can't be read may have: neither is reported as done. `writers`
/// says whose close koto counts, and `next` what to do instead.
fn counted(
    rec: &Value,
    identity: &str,
    in_: &str,
    writers: &str,
    next: &str,
) -> Result<(), Failure> {
    let entry = format!("{in_}:{}", entry_id(rec));
    let f = match rec.get("counts").and_then(Value::as_bool) {
        Some(true) => return Ok(()),
        Some(false) => {
            let reason = rec
                .pointer("/anomaly/reason")
                .and_then(Value::as_str)
                .filter(|r| {
                    r.bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
                });
            Failure::unpresentable(
                "not_counted",
                format!(
                    "koto stored the close of {identity} as {entry} but doesn't count it ({}), so the question is still open. koto counts one from {writers}. {next}",
                    reason.unwrap_or("no reason given")
                ),
            )
            .with("reason", json!(reason))
        }
        None => Failure::new(
            EXIT_UNCONFIRMED,
            "count_unread",
            format!("koto stored the close of {identity} as {entry}, but its reply doesn't say whether it counts, so the question may still be open; read it with `koto decisions history {identity}` before writing anything else"),
        ),
    };
    Err(f
        .with("identity", json!(identity))
        .with("entry", json!(entry)))
}

/// The moot writer rule: the raiser, or a session on its dispatcher chain.
pub fn moot(
    identity: &str,
    in_: &str,
    reason: &str,
    superseded_by: Option<&str>,
) -> Result<Value, Failure> {
    koto::check_version()?;
    let h = History::read(identity)?;
    let (raiser, id) = (h.raiser(), h.id());
    if let Some(s) = superseded_by {
        super::check_identity(s)?;
        History::read(s)?;
    }
    if in_ != raiser && !dispatch_chain(&raiser)?.iter().any(|c| c == in_) {
        return Err(Failure::refused(
            "in",
            format!("a moot close is written by the question's raiser ({raiser}) or a session on its dispatcher chain, and {in_} is neither; nothing was written"),
        ));
    }
    let in_arg = format!("--in={in_}");
    let reason_arg = format!("--reason={reason}");
    let mut args = vec!["decisions", "moot", &in_arg, &reason_arg];
    let sup;
    if let Some(s) = superseded_by {
        sup = format!("--superseded-by={s}");
        args.push(&sup);
    }
    args.extend(["--by=session", "--", &raiser, &id]);
    let rec = koto::write(|| koto::run(&args))?;
    counted(
        &rec,
        identity,
        in_,
        "the session that raised the question, or one of its dispatchers as they were when the question was raised",
        "Withdraw it from one of those.",
    )?;
    Ok(json!({
        "v": 1,
        "identity": identity,
        "in": in_,
        "outcome": "moot",
        "entry": format!("{in_}:{}", entry_id(&rec)),
        "reason": reason,
        "superseded_by": superseded_by,
    }))
}

/// The agent koto records on a close `question answer` makes from the owner's
/// pick in a prompt. The mark says which command recorded the close. It isn't
/// proof of who answered; only an answer koto has checked is that.
pub const PICK_MARK: &str = "shirabe-question-answer";

/// The settled-on-intent writer rule: the root of the question's own tree.
/// `picked` puts [`PICK_MARK`] on the close: `answer` alone gives it, for a
/// pick the prompt's record shows.
pub fn settle_on_intent(
    identity: &str,
    in_: &str,
    words: Option<&str>,
    source_link: Option<&str>,
    picked: bool,
) -> Result<Value, Failure> {
    let words = words.filter(|w| !w.trim().is_empty()).ok_or_else(|| {
        Failure::refused(
            "words",
            "--on-intent needs --words, the owner's words quoted; nothing was written",
        )
    })?;
    let link = source_link
        .filter(|l| !l.trim().is_empty())
        .ok_or_else(|| {
            Failure::refused(
                "source-link",
                "--on-intent needs --source-link, where the owner said it; nothing was written",
            )
        })?;
    koto::check_version()?;
    let h = History::read(identity)?;
    let (raiser, id) = (h.raiser(), h.id());
    let chain = dispatch_chain(&raiser)?;
    let root = chain.last().cloned().unwrap_or_else(|| raiser.clone());
    if in_ != root {
        return Err(Failure::refused(
            "in",
            format!("a close on the owner's intent is written by the root of the question's tree ({root}), and {in_} is not it; nothing was written"),
        ));
    }
    let in_arg = format!("--in={in_}");
    let words_arg = format!("--words={words}");
    let link_arg = format!("--source-link={link}");
    let agent_arg = format!("--agent={PICK_MARK}");
    let mut args = vec![
        "decisions",
        "settle-on-intent",
        &in_arg,
        &words_arg,
        &link_arg,
        "--by=session",
    ];
    if picked {
        args.push(&agent_arg);
    }
    args.extend(["--", &raiser, &id]);
    let rec = koto::write(|| koto::run(&args))?;
    counted(
        &rec,
        identity,
        in_,
        "the root of the question's tree as it was when the question was raised",
        "Relayed words don't count here: the owner answers it themselves with /shirabe:pending, in the question prompt. Or record a reply of theirs with `answer --typed`, which counts only for a turn they typed themselves, right after a message that named the question's header.",
    )?;
    Ok(json!({
        "v": 1,
        "identity": identity,
        "in": in_,
        "outcome": "settled-on-intent",
        "entry": format!("{in_}:{}", entry_id(&rec)),
        "words": words,
        "source_link": link,
    }))
}

/// Link `session` under `dispatcher` as adopted, in a turn the owner typed.
/// The latest turn of this harness session's record has to show the owner
/// typed it (`session::no_owner_typed_turn`): with no record to read, with a
/// latest turn no person typed, or in the session's opening turn, it exits 9
/// before anything is read or written, in every run mode. A later turn whose
/// host states a person sent it is one the owner typed. Unlike `render`,
/// adopt has no prompt behind it for the question guard to check, so it
/// can't leave an unread record to the guard.
pub fn adopt(session_name: &str, dispatcher: &str) -> Result<Value, Failure> {
    if let Some(why) = session::no_owner_typed_turn() {
        return Err(Failure::new(
            EXIT_NO_PERSON,
            "no_person_turn",
            format!("{why}, so no adoption is recorded: only the owner, in a turn they typed, adopts a session"),
        ));
    }
    super::check_name("session", "SESSION", session_name)?;
    super::check_name("under", "--under", dispatcher)?;
    koto::check_version()?;
    let by = format!("--adopted-by={dispatcher}");
    let rec = koto::write(|| koto::run(&["session", "link", &by, session_name]))?;
    Ok(json!({
        "v": 1,
        "session": session_name,
        "adopted_by": dispatcher,
        "link": rec,
    }))
}

fn entry_id(rec: &Value) -> String {
    rec.pointer("/decision/id")
        .or_else(|| rec.get("id"))
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_are_unit_slash_decision() {
        assert!(key_ok("issue-9/db-choice"));
        assert!(key_ok("u.1/d_2"));
        for bad in [
            "",
            "one",
            "a/b/c",
            "/d",
            "u/",
            "-u/d",
            "u/d e",
            "u/\u{1b}[2J",
        ] {
            assert!(!key_ok(bad), "{bad:?}");
        }
        assert!(!key_ok(&format!("u/{}", "d".repeat(MAX_KEY))));
    }
}
