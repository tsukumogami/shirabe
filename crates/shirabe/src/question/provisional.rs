//! `shirabe question provisional`: the provisional decisions at and below a
//! session, and the question that asks the owner to review one.
//!
//! A provisional decision is a judgment an unattended run recorded with
//! `result` `provisional` (see `attempt.rs`): it stands until a person
//! reviews it. koto lists such judgments with their review, and a question
//! whose basis names one is its review question: when the owner answers it,
//! koto moves the review from `awaiting` to `reviewed`, whatever the answer
//! says. The decision is overturned when that answer is anything but
//! `Confirm`. This module reads that state and never writes it.
//!
//! The review question is laid out from the judgment's stored fields, its
//! session, id, `what` and recorded reason, with two constant options,
//! `Confirm` first and `Overturn`, each saying what happens next. The other text is fixed: the command
//! composes nothing from the decision beyond quoting those fields.

use std::collections::{BTreeMap, BTreeSet};

use serde_json::{json, Map, Value};

use super::{
    content, epoch_seconds, koto, ladder, now_seconds, record_question_with, Failure, OWNER,
};

/// The review question's two options, in order: the label, the reason and
/// what happens next.
pub const REVIEW_OPTIONS: [(&str, &str, &str); 2] = [
    (
        "Confirm",
        "The decision stands as recorded.",
        "The decision counts as reviewed and nothing is redone.",
    ),
    (
        "Overturn",
        "The decision is undone. Choose this, or answer in your own words with what to do instead.",
        "The decision reads as overturned, and whoever lists it tells the session that made it, which has to undo it.",
    ),
];

/// The review question's fixed ask.
pub const REVIEW_ASK: &str = "Confirm this provisional decision, or overturn it?";

/// Why a session does not settle the review itself: fixed text.
pub const REVIEW_GROUND: &str =
    "A provisional decision stands only until a person reviews it; no session settles its review.";

/// The parts of a provisional judgment's reason, as `attempt` lays it out:
/// `chosen: <c>; undo: <u>: <reason>; ground: <g>`. A reason that does not
/// read in that layout yields none of them; the reason is still printed.
fn reason_parts(reason: &str) -> (Option<String>, Option<String>) {
    let Some(rest) = reason.strip_prefix("chosen: ") else {
        return (None, None);
    };
    let Some((chosen, rest)) = rest.split_once("; undo: ") else {
        return (None, None);
    };
    let undo = rest
        .rsplit_once("; ground: ")
        .map_or(rest, |(u, _)| u)
        .split_once(": ")
        .map(|(_, r)| r.to_string());
    (Some(chosen.to_string()), undo)
}

/// The recorded reasons of the judgments in `session`, by id, from one
/// `koto decisions list` of the session. A list koto refuses yields none, and
/// each judgment's reason is then read on its own. A list stopped for time
/// is the error: the time it ran out of is the time a `decisions show`
/// would have needed, so the error names the list rather than a show that
/// never started.
fn reasons_in(session: &str) -> Result<BTreeMap<String, String>, koto::Refused> {
    let listed = match koto::run(&[
        "decisions",
        "list",
        "--format=v1",
        "--kind=judgment",
        "--",
        session,
    ]) {
        Ok(listed) => listed,
        Err(r) if r.timed_out() => return Err(r),
        Err(_) => return Ok(BTreeMap::new()),
    };
    Ok(listed
        .get("decisions")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default()
        .iter()
        .filter(|d| d.pointer("/decision/kind").and_then(Value::as_str) == Some("judgment"))
        .filter_map(|d| {
            let id = d.get("id").and_then(Value::as_str)?;
            // A judgment recorded without a reason reads as an empty one,
            // as `decisions show` gives it.
            let reason = d
                .pointer("/decision/reason")
                .and_then(Value::as_str)
                .unwrap_or("");
            Some((id.to_string(), reason.to_string()))
        })
        .collect())
}

/// One listed decision, from an element of `koto decisions attempts` and the
/// judgment's own reason: from `reasons` (`session` to id to reason) when it
/// is there, else read with `koto decisions show`.
fn element(
    a: &Value,
    now: i64,
    reasons: &BTreeMap<String, BTreeMap<String, String>>,
) -> Result<Option<(String, Value)>, Failure> {
    let s = |k: &str| a.get(k).and_then(Value::as_str);
    let (Some(session), Some(id)) = (s("session"), s("id")) else {
        return Ok(None);
    };
    let time = s("time").unwrap_or("");
    let reason = match reasons.get(session).and_then(|r| r.get(id)) {
        Some(r) => r.clone(),
        None => koto::run(&["decisions", "show", "--", session, id])?
            .pointer("/decision/reason")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string(),
    };
    let (chosen, undo_reason) = reason_parts(&reason);
    let review = a.get("review").cloned().unwrap_or(Value::Null);
    let state = review.get("state").and_then(Value::as_str).unwrap_or("");
    let mut e = Map::new();
    e.insert("entry".into(), json!(format!("{session}:{id}")));
    e.insert("session".into(), json!(session));
    e.insert("id".into(), json!(id));
    e.insert(
        "identity".into(),
        a.get("identity").cloned().unwrap_or(Value::Null),
    );
    e.insert("what".into(), a.get("what").cloned().unwrap_or(Value::Null));
    e.insert("chosen".into(), json!(chosen));
    e.insert("undo_reason".into(), json!(undo_reason));
    e.insert("reason".into(), json!(reason));
    e.insert("time".into(), json!(time));
    e.insert(
        "age_seconds".into(),
        json!(epoch_seconds(time).map(|t| (now - t).max(0))),
    );
    e.insert(
        "below".into(),
        json!(a.get("relation").and_then(Value::as_str) == Some("below")),
    );
    e.insert("review_state".into(), json!(state));
    // Whether the review overturned the decision, so the output names the
    // session whose decision it was: koto does not report it to that
    // session (it raised no question). koto records the owner's answer and
    // moves the review to `reviewed` whatever the answer says, so the answer
    // is read here: anything but the constant `Confirm` this module offered
    // (`Overturn`, or the owner's own words) overturns it. A `reversed`
    // review, the judgment reversed on koto's side, overturns it too.
    let answer = review.pointer("/answer/text").and_then(Value::as_str);
    let overturned = state == "reversed"
        || (state == "reviewed" && answer.is_some_and(|t| t != REVIEW_OPTIONS[0].0));
    e.insert("overturned".into(), json!(overturned));
    let mut review = review;
    super::untrusted::programs(&mut review);
    e.insert("review".into(), review);
    Ok(Some((time.to_string(), Value::Object(e))))
}

/// The provisional decisions at and below `at`, most recent last; with
/// `awaiting`, only those still awaiting review. Reads only.
pub fn list(at: &str, awaiting: bool) -> Result<Value, Failure> {
    super::check_name("in", "--in", at)?;
    koto::check_version()?;
    let at_arg = format!("--at={at}");
    let mut args = vec![
        "decisions",
        "attempts",
        at_arg.as_str(),
        "--result=provisional",
    ];
    if awaiting {
        args.push("--awaiting-review");
    }
    let listed = koto::run(&args)?;
    let now = now_seconds();
    let provisional: Vec<&Value> = listed
        .get("attempts")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default()
        .iter()
        .filter(|a| a.get("result").and_then(Value::as_str) == Some("provisional"))
        .collect();
    // Each judgment's reason comes from one list of its session, the
    // sessions read on the bounded pool, rather than from one `decisions
    // show` per judgment, one after another.
    let sessions: Vec<String> = provisional
        .iter()
        .filter_map(|a| a.get("session").and_then(Value::as_str))
        .map(str::to_string)
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    let mut reasons: BTreeMap<String, BTreeMap<String, String>> = BTreeMap::new();
    for (session, read) in sessions
        .iter()
        .zip(koto::pooled(&sessions, koto::READ_POOL, |s| reasons_in(s)))
    {
        reasons.insert(session.clone(), read?);
    }
    let mut rows: Vec<(String, String, Value)> = Vec::new();
    for a in provisional {
        if let Some((time, e)) = element(a, now, &reasons)? {
            let key = e
                .get("entry")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            rows.push((time, key, e));
        }
    }
    // Oldest first, so the most recent is last; ties by entry, for output
    // that is the same from run to run.
    rows.sort_by(|x, y| {
        super::epoch_order(&x.0)
            .cmp(&super::epoch_order(&y.0))
            .then_with(|| x.1.cmp(&y.1))
    });
    Ok(json!({
        "v": 1,
        "at": at,
        "awaiting_review": awaiting,
        "decisions": rows.into_iter().map(|r| r.2).collect::<Vec<_>>(),
        "unreadable": listed.get("unreadable").cloned().unwrap_or_else(|| json!([])),
    }))
}

/// Raise, in `in_`, the question asking the owner to review the provisional
/// judgment `target` (`<session>:<decision id>`), or return the one already
/// raised. Refused (exit 1, nothing written) when `target` is not a
/// provisional judgment, is already reviewed, or is not at or below `in_`.
pub fn review(in_: &str, target: &str) -> Result<Value, Failure> {
    super::check_name("in", "--in", in_)?;
    koto::check_version()?;
    let (session, id) = ladder::parse_ref("review", "--review", target)?;
    let refuse = |why: String| Failure::refused("review", why).with("entry", json!(target));
    let at_arg = format!("--at={in_}");
    let listed = koto::run(&["decisions", "attempts", &at_arg, "--result=provisional"])?;
    let found = listed
        .get("attempts")
        .and_then(Value::as_array)
        .and_then(|v| {
            v.iter().find(|a| {
                a.get("session").and_then(Value::as_str) == Some(session)
                    && a.get("id").and_then(Value::as_str) == Some(id)
            })
        })
        .cloned();
    let Some(attempt) = found else {
        // Say which refusal it is: no such entry, not provisional, or
        // provisional but outside this session's position.
        return Err(match koto::run(&["decisions", "show", "--", session, id]) {
            Err(r) if r.not_found() => refuse(format!("{target} names no recorded entry")),
            Err(r) => Failure::koto(&r),
            Ok(shown) => {
                let provisional = shown.pointer("/decision/kind").and_then(Value::as_str)
                    == Some("judgment")
                    && shown
                        .pointer("/decision/subject/result")
                        .and_then(Value::as_str)
                        == Some("provisional");
                if provisional {
                    refuse(format!(
                        "{target} is not at or below {in_}; a review question is raised by a session whose position holds the decision"
                    ))
                } else {
                    refuse(format!("{target} is not a provisional judgment"))
                }
            }
        });
    };
    let review = attempt.get("review").cloned().unwrap_or(Value::Null);
    let state = review.get("state").and_then(Value::as_str).unwrap_or("");
    if state != "awaiting" {
        return Err(refuse(format!(
            "{target} is already reviewed (its review reads {state:?}); nothing was raised"
        )));
    }
    if let Some(q) = review.get("question").and_then(Value::as_str) {
        // A review question is already open: return it, raise nothing. One a
        // session withdrew leaves the decision awaiting review with koto
        // still naming that question, so a closed one is replaced: koto takes
        // the new question as the review's.
        if koto::History::read(q)?.open() {
            return Ok(json!({
                "v": 1,
                "identity": q,
                "entry": target,
                "raised": false,
            }));
        }
    }
    let what = attempt.get("what").and_then(Value::as_str).unwrap_or("");
    let shown = koto::run(&["decisions", "show", "--", session, id])?;
    let reason = shown
        .pointer("/decision/reason")
        .and_then(Value::as_str)
        .unwrap_or("");
    let label = format!(
        "provisional review {}",
        attempt
            .get("identity")
            .and_then(Value::as_str)
            .unwrap_or(target)
    );
    let input = json!({
        "context": format!("This provisional decision was recorded in an unattended run, {target}: {what}"),
        "problem": format!("The run went on with it before a person had reviewed it. Recorded reason: {reason}"),
        "question": REVIEW_ASK,
        "options": REVIEW_OPTIONS
            .iter()
            .map(|(label, reason, next)| json!({"label": label, "reason": reason, "next": next}))
            .collect::<Vec<_>>(),
        "ground": REVIEW_GROUND,
        "waiting": [],
        "label": label,
    });
    let bytes = serde_json::to_vec(&input).expect("JSON serializes");
    let content = content::parse_input(&bytes)?;
    let owner = format!("person:{OWNER}");
    // The question cites the judgment, which makes it the judgment's review,
    // and this session's own undecided attempt, which koto 0.55.0 and later
    // require of a question reaching a person. No session settles a review,
    // so the attempt's ground is a step reserved to the owner.
    let attempt = super::attempt::record_undecided(
        in_,
        &format!("review of provisional decision {target}"),
        "reserved-step",
    )?;
    let raised = record_question_with(
        in_,
        &content,
        &owner,
        false,
        Some(&attempt),
        None,
        &[format!("--basis={target}")],
    );
    // A refused question (the limit on open needs, say) leaves the attempt
    // behind with nothing citing it; reverse it so each retry doesn't add one.
    // The question's own failure is what's reported, with the reversal's
    // refusal beside it when koto refuses that too.
    let mut out = match raised {
        Ok(out) => out,
        // The question is open and rests on the attempt, which stays.
        Err(f) if f.exit == super::EXIT_RAISED_UNCONFIRMED => {
            return Err(f
                .with("entry", json!(target))
                .with("attempt", json!(attempt)));
        }
        Err(mut f) => {
            if let Err(r) =
                super::attempt::reverse_undecided(&attempt, "the review question was not raised")
            {
                f.extra.insert(
                    "attempt_left".into(),
                    json!({"attempt": attempt, "reverse_error": r.message}),
                );
            }
            return Err(f);
        }
    };
    if let Some(o) = out.as_object_mut() {
        o.insert("entry".into(), json!(target));
        o.insert("raised".into(), json!(true));
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_reason_reads_back_in_attempt_layout() {
        let (c, u) = reason_parts("chosen: cache_entries; undo: cheap: a rename; ground: ");
        assert_eq!(c.as_deref(), Some("cache_entries"));
        assert_eq!(u.as_deref(), Some("a rename"));
        assert_eq!(reason_parts("free text"), (None, None));
    }
}
