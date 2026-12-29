//! Finding the prompt pointer for `shirabe question answer`.
//!
//! The pointer names the harness session running the command, the id of a
//! question-tool call in its record and the position of the question in that
//! call. With no `--call`, the latest call whose question at some position
//! carries the question's `prompt_header` is taken. Only structured fields are
//! read, and nothing from the record is printed: koto then verifies the
//! pointer against the record itself.
//!
//! The record is looked for where koto reads it, under `.claude/projects/` in
//! the account's home as the system's user database gives it (not `HOME`).

use std::fs::File;
use std::io::{BufRead, BufReader, Read};

use serde_json::{json, Value};

use crate::question_guard::QUESTION_TOOL;

pub use shirabe::harness_record::{account_home, record_path};

/// The longest record line read (koto's own bound).
const MAX_LINE: u64 = 16 << 20;

/// The latest question-tool call in the record whose question at some
/// position has `header`: `(call id, 1-based position)`.
pub fn find_call(path: &std::path::Path, header: &str) -> Option<(String, usize)> {
    let mut latest = None;
    each_question(path, |id, pos, q| {
        if q.get("header").and_then(Value::as_str) == Some(header) {
            latest = Some((id.to_string(), pos));
        }
    })?;
    latest
}

/// Where the record holds a question with `question` as its text and
/// `labels` as its option labels, in order: what koto's `question-text` and
/// `options` checks compare. Returns the latest such `(call id, 1-based
/// position)`, with `ambiguous` set when matching calls carry different
/// headers, so they may be different questions with the same words and only
/// the question's own header can tell them apart. `None` when the record
/// can't be read; an empty match is `Some` with no call.
pub struct ByText {
    pub latest: Option<(String, usize)>,
    pub ambiguous: bool,
}

pub fn find_call_by_text(
    path: &std::path::Path,
    question: &str,
    labels: &[&str],
) -> Option<ByText> {
    let mut latest = None;
    let mut headers: Vec<String> = Vec::new();
    each_question(path, |id, pos, q| {
        if q.get("question").and_then(Value::as_str) != Some(question) {
            return;
        }
        let got: Vec<&str> = q
            .get("options")
            .and_then(Value::as_array)
            .map(|o| {
                o.iter()
                    .filter_map(|o| o.get("label").and_then(Value::as_str))
                    .collect()
            })
            .unwrap_or_default();
        if got != labels {
            return;
        }
        let h = q
            .get("header")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        if !headers.contains(&h) {
            headers.push(h);
        }
        latest = Some((id.to_string(), pos));
    })?;
    Some(ByText {
        latest,
        ambiguous: headers.len() > 1,
    })
}

/// Call `f` with each question of each question-tool call in the record, in
/// record order: `(call id, 1-based position, question)`. `None` when the
/// record can't be read or holds a line past koto's bound.
fn each_question(path: &std::path::Path, mut f: impl FnMut(&str, usize, &Value)) -> Option<()> {
    each_entry(path, |entry| {
        each_call(entry, |id, part| {
            let qs = part.pointer("/input/questions").and_then(Value::as_array);
            for (i, q) in qs.into_iter().flatten().enumerate() {
                f(id, i + 1, q);
            }
        });
    })
}

/// Call `f` with each entry of the record that parses, in record order.
/// `None` when the record can't be read or holds a line past koto's bound.
fn each_entry(path: &std::path::Path, mut f: impl FnMut(&Value)) -> Option<()> {
    let file = File::open(path).ok()?;
    let mut reader = BufReader::new(file);
    let mut line = Vec::new();
    loop {
        line.clear();
        let n = (&mut reader)
            .take(MAX_LINE + 1)
            .read_until(b'\n', &mut line)
            .ok()?;
        if n == 0 {
            return Some(());
        }
        if n as u64 > MAX_LINE {
            return None;
        }
        if let Ok(entry) = serde_json::from_slice::<Value>(&line) {
            f(&entry);
        }
    }
}

/// The content parts of `entry` when it is of type `of`.
fn parts<'a>(entry: &'a Value, of: &str) -> impl Iterator<Item = &'a Value> {
    entry
        .pointer("/message/content")
        .and_then(Value::as_array)
        .filter(|_| entry.get("type").and_then(Value::as_str) == Some(of))
        .into_iter()
        .flatten()
}

/// Call `f` with the id of each question-tool call in `entry`, and the call.
fn each_call(entry: &Value, mut f: impl FnMut(&str, &Value)) {
    for part in parts(entry, "assistant") {
        if part.get("type").and_then(Value::as_str) != Some("tool_use")
            || part.get("name").and_then(Value::as_str) != Some(QUESTION_TOOL)
        {
            continue;
        }
        if let Some(id) = part.get("id").and_then(Value::as_str) {
            f(id, part);
        }
    }
}

/// The part of `entry` that is the result of tool call `call`.
fn result_part<'a>(entry: &'a Value, call: &str) -> Option<&'a Value> {
    parts(entry, "user").find(|p| {
        p.get("type").and_then(Value::as_str) == Some("tool_result")
            && p.get("tool_use_id").and_then(Value::as_str) == Some(call)
    })
}

/// What the record says became of one question of a prompt.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Card {
    /// The person answered it. Also when the result shows another question
    /// than the call: the comparisons made after this one refuse that with
    /// their own reason.
    Answered,
    /// It has an answer, and the result has no `permissionDecision` to say who
    /// gave it.
    NoDecision,
    /// The call has no question to read at that place, or the reply isn't
    /// text. koto refuses a new pick there with its own reason. Nothing shows
    /// a kept answer to be the person's.
    Unclear,
    /// It has no answer of the person's.
    Not(NoAnswer),
}

/// Why the record doesn't show an answer of the person's.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NoAnswer {
    /// The record doesn't hold the prompt. It may hold a result for it.
    NoCall,
    NoResult,
    Denied,
    /// A hook or a setting accepted the prompt, not the person.
    Source,
    /// The result doesn't say that the prompt was accepted, or by whom, in
    /// words known here.
    Unattributed,
    /// The prompt came back without an answer to this question.
    Unanswered,
    /// The question, or the result's replies, aren't there in a form that can
    /// be read.
    Unreadable,
    /// [`Card::NoDecision`], in a session whose host shows its prompts and so
    /// would have said who answered.
    NoDecision,
}

impl NoAnswer {
    /// The case, as a refusal's `check`.
    pub fn check(self) -> &'static str {
        match self {
            NoAnswer::NoCall => "no-call",
            NoAnswer::NoResult => "no-result",
            NoAnswer::Denied => "denied",
            NoAnswer::Source | NoAnswer::Unattributed => "source",
            NoAnswer::Unanswered => "unanswered",
            NoAnswer::Unreadable => "unreadable",
            NoAnswer::NoDecision => "no-decision",
        }
    }

    /// What the record says of the prompt, as a clause.
    pub fn words(self) -> &'static str {
        match self {
            NoAnswer::NoCall => {
                "the prompt isn't in the record of the session it was put in, or its line is damaged"
            }
            NoAnswer::NoResult => {
                "the prompt has no result in the session's record, or its line is damaged, so nothing says it was answered"
            }
            NoAnswer::Denied => "the prompt was closed or refused, not answered",
            NoAnswer::Source => {
                "the prompt was accepted by something other than the person, so its reply isn't theirs"
            }
            NoAnswer::Unattributed => "the prompt's result doesn't show that the person accepted it",
            NoAnswer::Unanswered => "the prompt came back without an answer to this question",
            NoAnswer::Unreadable => {
                "the question or its reply can't be read in the session's record of the prompt"
            }
            NoAnswer::NoDecision => {
                "the prompt's result doesn't say who answered it, and its session's host shows prompts to a person"
            }
        }
    }
}

/// What became of the question at `position` (1-based) of question-tool call
/// `call`, by koto's rules for a result that isn't an answer. `None` when the
/// record can't be read. With several results for the call, one that isn't an
/// answer decides, then one that can't be read, then one nobody is named for.
pub fn card(path: &std::path::Path, call: &str, position: usize) -> Option<Card> {
    let read = cards(path, call, position)?;
    let first = |is: fn(&Card) -> bool| read.iter().copied().find(is);
    Some(
        first(|c| matches!(c, Card::Not(_)))
            .or_else(|| first(|c| *c == Card::Unclear))
            .or_else(|| first(|c| *c == Card::NoDecision))
            .unwrap_or(Card::Answered),
    )
}

/// What each result of the call says, or the one thing the record lacks.
fn cards(path: &std::path::Path, call: &str, position: usize) -> Option<Vec<Card>> {
    let mut asked: Option<Vec<Value>> = None;
    let mut results: Vec<Value> = Vec::new();
    each_entry(path, |entry| {
        each_call(entry, |id, part| {
            if id == call {
                let qs = part.pointer("/input/questions").and_then(Value::as_array);
                asked = Some(qs.cloned().unwrap_or_default());
            }
        });
        if result_part(entry, call).is_some() {
            results.push(entry.clone());
        }
    })?;
    // Without the call nothing says which question the place holds, whatever
    // its result says.
    let Some(asked) = asked else {
        return Some(vec![Card::Not(NoAnswer::NoCall)]);
    };
    if results.is_empty() {
        return Some(vec![Card::Not(NoAnswer::NoResult)]);
    }
    let read = results.iter().map(|r| card_of(r, call, &asked, position));
    Some(read.collect())
}

/// [`card`] for one result `entry` of a call that put the questions `asked`.
fn card_of(entry: &Value, call: &str, asked: &[Value], position: usize) -> Card {
    let present = |v: Option<&Value>| v.is_some_and(|v| !v.is_null());
    let part = result_part(entry, call);
    let decision = entry.get("permissionDecision").filter(|d| !d.is_null());
    if part.is_some_and(|p| p.get("is_error") == Some(&json!(true)))
        || decision.is_some_and(|d| d["decision"] == json!("reject"))
    {
        return Card::Not(NoAnswer::Denied);
    }
    // Whether the result says that the person accepted the prompt. Its reply
    // counts only then, and one that isn't there is that whoever it names.
    let mut theirs = true;
    if let Some(d) = decision {
        let accepted = d["decision"] == json!("accept");
        match d["source"].as_str() {
            Some("hook" | "config") if accepted => return Card::Not(NoAnswer::Source),
            source => theirs = accepted && source == Some("user_temporary"),
        }
    }
    let or_unattributed = |card| {
        if theirs {
            card
        } else {
            Card::Not(NoAnswer::Unattributed)
        }
    };
    let result = entry.get("toolUseResult");
    if result.is_some_and(|r| !r.is_object()) {
        return Card::Not(NoAnswer::Unreadable);
    }
    let at = position.checked_sub(1);
    let question = at.and_then(|i| asked.get(i));
    let text = question.and_then(|q| q.get("question")?.as_str());
    let (Some(question), Some(text)) = (question, text) else {
        return or_unattributed(Card::Unclear);
    };
    let Some(result) = result else {
        return Card::Not(NoAnswer::Unreadable);
    };
    if marked_unanswered(result, text, asked) {
        return Card::Not(NoAnswer::Unanswered);
    }
    let offered = |label: &str| {
        let options = question.get("options").and_then(Value::as_array);
        options.is_some_and(|os| os.iter().any(|o| o["label"] == json!(label)))
    };
    let answers = result.get("answers").and_then(Value::as_object);
    match answers.and_then(|a| a.get(text)) {
        None | Some(Value::Null) => {
            // A result that shows another question than the call put holds
            // the reply under that one's text: with one there, there may be an
            // answer, and `result_agrees` refuses it.
            let shown = at.and_then(|i| result.pointer(&format!("/questions/{i}/question")));
            if present(shown) && shown.and_then(Value::as_str) != Some(text) {
                let reply = shown.and_then(Value::as_str).and_then(|q| answers?.get(q));
                return or_unattributed(if reply.is_some_and(Value::is_string) {
                    Card::Answered
                } else {
                    Card::Unclear
                });
            }
            Card::Not(match answers {
                Some(_) => NoAnswer::Unanswered,
                None => NoAnswer::Unreadable,
            })
        }
        Some(Value::String(a)) if a.is_empty() || (a == NO_PREFERENCE && !offered(a)) => {
            Card::Not(NoAnswer::Unanswered)
        }
        Some(Value::String(_)) if decision.is_none() => Card::NoDecision,
        Some(Value::String(_)) => or_unattributed(Card::Answered),
        Some(_) => or_unattributed(Card::Unclear),
    }
}

/// What the harness writes as the answer to a question skipped without a
/// pick. A question may also offer it as an option, and then it is a pick.
const NO_PREFERENCE: &str = "[No preference]";

/// Whether `result` marks the question `text` as not answered: the prompt was
/// closed after a wait (`afkTimeoutMs`), or a note in `annotations` has a
/// non-null `unanswered`. A note under the text of another question in
/// `asked` says nothing about this one; one under any other key may be this
/// one's. A note that can't be read is no mark: koto refuses it.
fn marked_unanswered(result: &Value, text: &str, asked: &[Value]) -> bool {
    let set = |v: Option<&Value>| v.is_some_and(|v| !v.is_null());
    if set(result.get("afkTimeoutMs")) {
        return true;
    }
    let notes = result.get("annotations").and_then(Value::as_object);
    notes.into_iter().flatten().any(|(key, note)| {
        let anothers = key != text && asked.iter().any(|q| q["question"] == json!(key));
        !anothers && set(note.get("unanswered"))
    })
}

/// Whether question-tool call `call` puts another question with the text of
/// the one at `position` (1-based). The harness records replies by the text,
/// so the two share one and it can't be told whose it is. `None` when the
/// record can't be read or holds no such question.
pub fn shares_text(path: &std::path::Path, call: &str, position: usize) -> Option<bool> {
    let mut texts: Vec<(usize, Option<String>)> = Vec::new();
    each_question(path, |id, pos, q| {
        if id == call {
            let text = q.get("question").and_then(Value::as_str);
            texts.push((pos, text.map(str::to_string)));
        }
    })?;
    let (_, asked) = texts.iter().find(|(pos, _)| *pos == position)?;
    Some(texts.iter().any(|(pos, t)| *pos != position && t == asked))
}

/// The header question-tool call `call` showed at `position` (1-based), which
/// names the question the prompt was for. `None` when the record can't be read
/// or holds no such question, or the question has no header.
pub fn header_at(path: &std::path::Path, call: &str, position: usize) -> Option<String> {
    let mut found = None;
    each_question(path, |id, pos, q| {
        if id == call && pos == position {
            found = q.get("header").and_then(Value::as_str).map(str::to_string);
        }
    })?;
    found
}

/// Whether question-tool call `call` put a question at `position` (1-based)
/// with `question` as its text and exactly `labels` as its option labels, in
/// order: koto's `question-text` and `options` checks, which koto makes only
/// after others. `None` when the record can't be read or holds no such
/// question.
pub fn put_as(
    path: &std::path::Path,
    call: &str,
    position: usize,
    question: &str,
    labels: &[&str],
) -> Option<bool> {
    let mut same = None;
    each_question(path, |id, pos, q| {
        if id != call || pos != position {
            return;
        }
        let got: Option<Vec<&str>> = q.get("options").and_then(Value::as_array).and_then(|o| {
            o.iter()
                .map(|o| o.get("label").and_then(Value::as_str))
                .collect()
        });
        let own = q.get("question").and_then(Value::as_str) == Some(question)
            && got.as_deref() == Some(labels);
        same = Some(own && same != Some(false));
    })?;
    same
}

/// Whether the result of question-tool call `call` shows the question at
/// `position` (1-based) as the call put it. The harness writes the same
/// questions on both, so a difference means the person may have seen another
/// question than the call holds, as after a hook that rewrote it. `None` when
/// the record can't be read, or the call or a result of it isn't there with a
/// question at that place.
pub fn result_agrees(path: &std::path::Path, call: &str, position: usize) -> Option<bool> {
    let mut asked = Vec::new();
    each_question(path, |id, pos, q| {
        if id == call && pos == position {
            asked.push(as_shown(q));
        }
    })?;
    let at = position.checked_sub(1)?;
    let mut answered = Vec::new();
    each_result(path, call, |result| {
        answered.push(result.pointer(&format!("/questions/{at}")).map(as_shown));
    })?;
    let answered: Vec<Value> = answered.into_iter().collect::<Option<_>>()?;
    let first = asked.first()?;
    (!answered.is_empty()).then(|| asked.iter().chain(&answered).all(|q| q == first))
}

/// What a question put to a person, in the fields a call and its result both
/// hold: the text, the header, the option labels in order, and whether more
/// than one can be picked, which is `false` when left out. Anything else, such
/// as an option's preview or the result's `annotations`, can stand on one side
/// alone.
fn as_shown(q: &Value) -> Value {
    let labels: Option<Vec<&Value>> = q["options"]
        .as_array()
        .map(|o| o.iter().map(|o| &o["label"]).collect());
    let multi = match &q["multiSelect"] {
        Value::Null => json!(false),
        given => given.clone(),
    };
    json!([q["question"], q["header"], labels, multi])
}

/// The person's reply to the question at `position` (1-based) of
/// question-tool call `call`: the answer the harness recorded for that
/// question's text in the call's result. `None` when the record holds no
/// result for the call, or none for this question, or one another question with
/// the same text shares ([`shares_text`]). Read to refuse a reply that carries
/// a secret's shape, to tell whether it is the answer already in effect, and to
/// print a pick that isn't recorded. It takes the question's text from the
/// result alone: [`result_agrees`] says whether that is the call's.
pub fn reply_text(path: &std::path::Path, call: &str, position: usize) -> Option<String> {
    let mut reply = None;
    each_result(path, call, |result| {
        let asked: Vec<&Value> = result
            .get("questions")
            .and_then(Value::as_array)
            .map(|qs| qs.iter().map(|q| &q["question"]).collect())
            .unwrap_or_default();
        let question = position
            .checked_sub(1)
            .and_then(|i| asked.get(i))
            .filter(|q| asked.iter().filter(|o| o == q).count() == 1)
            .and_then(|q| q.as_str());
        if let Some(a) = question.and_then(|q| {
            result
                .get("answers")
                .and_then(|a| a.get(q))
                .and_then(Value::as_str)
        }) {
            reply = Some(a.to_string());
        }
    })?;
    reply
}

/// Call `f` with the `toolUseResult` of each result of question-tool call
/// `call` in the record, in record order. `None` when the record can't be read
/// or holds a line past koto's bound.
fn each_result(path: &std::path::Path, call: &str, mut f: impl FnMut(&Value)) -> Option<()> {
    each_entry(path, |entry| {
        if result_part(entry, call).is_some() {
            if let Some(result) = entry.get("toolUseResult") {
                f(result);
            }
        }
    })
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;

    fn scratch(rows: &[&str]) -> PathBuf {
        let mut rnd = [0u8; 8];
        getrandom::getrandom(&mut rnd).unwrap();
        let hex: String = rnd.iter().map(|b| format!("{b:02x}")).collect();
        let path = std::env::temp_dir().join(format!("shirabe-bytext-{hex}.jsonl"));
        std::fs::write(&path, rows.join("\n")).unwrap();
        path
    }

    #[test]
    fn the_call_is_found_by_question_text_and_option_labels() {
        let path = scratch(&[
            r##"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"c1","name":"AskUserQuestion","input":{"questions":[{"question":"Other","header":"#x","options":[{"label":"A"}]},{"question":"Q","header":"#h","options":[{"label":"SQLite"},{"label":"Postgres"}]}]}}]}}"##,
            r##"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"c2","name":"AskUserQuestion","input":{"questions":[{"question":"Q","header":"#h","options":[{"label":"SQLite"},{"label":"Postgres"}]}]}}]}}"##,
            r##"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"c3","name":"AskUserQuestion","input":{"questions":[{"question":"Q","header":"#h","options":[{"label":"Postgres"},{"label":"SQLite"}]}]}}]}}"##,
        ]);
        // The latest call with the same text and labels in the same order;
        // c3's labels are in another order, which koto's options check refuses.
        let b = find_call_by_text(&path, "Q", &["SQLite", "Postgres"]).unwrap();
        assert_eq!(b.latest, Some(("c2".to_string(), 1)));
        assert!(!b.ambiguous);
        let none = find_call_by_text(&path, "Q", &["SQLite"]).unwrap();
        assert_eq!(none.latest, None);
        std::fs::remove_file(&path).unwrap();
    }

    #[test]
    fn calls_with_the_same_words_and_different_headers_are_a_tie() {
        let path = scratch(&[
            r##"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"c1","name":"AskUserQuestion","input":{"questions":[{"question":"Q","header":"#one","options":[{"label":"Yes"}]}]}}]}}"##,
            r##"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"c2","name":"AskUserQuestion","input":{"questions":[{"question":"Q","header":"#two","options":[{"label":"Yes"}]}]}}]}}"##,
        ]);
        let b = find_call_by_text(&path, "Q", &["Yes"]).unwrap();
        assert!(b.ambiguous);
        // The tie is broken by the header koto prints.
        assert_eq!(find_call(&path, "#one"), Some(("c1".to_string(), 1)));
        std::fs::remove_file(&path).unwrap();
    }

    #[test]
    fn the_reply_is_read_from_the_calls_result_by_position() {
        let mut rnd = [0u8; 8];
        getrandom::getrandom(&mut rnd).unwrap();
        let hex: String = rnd.iter().map(|b| format!("{b:02x}")).collect();
        let path = std::env::temp_dir().join(format!("shirabe-reply-{hex}.jsonl"));
        let rows = [
            r##"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"call1","name":"AskUserQuestion","input":{"questions":[{"question":"Q1","header":"#a"},{"question":"Q2","header":"#b"}]}}]}}"##,
            r#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"call1"}]},"toolUseResult":{"questions":[{"question":"Q1"},{"question":"Q2"}],"answers":{"Q1":"SQLite","Q2":"my own words"}}}"#,
        ];
        std::fs::write(&path, rows.join("\n")).unwrap();
        assert_eq!(reply_text(&path, "call1", 1).as_deref(), Some("SQLite"));
        assert_eq!(
            reply_text(&path, "call1", 2).as_deref(),
            Some("my own words")
        );
        assert_eq!(reply_text(&path, "call1", 3), None);
        assert_eq!(reply_text(&path, "call2", 1), None);
        assert_eq!(reply_text(&path, "call1", 0), None);
        std::fs::remove_file(&path).unwrap();
    }

    /// A call `c1` that puts Q, offering A and B, and R, which offers the
    /// skip mark itself.
    fn asked() -> Value {
        json!({"type":"assistant","message":{"content":[{"type":"tool_use","id":"c1",
            "name":"AskUserQuestion","input":{"questions":[
                {"question":"Q","options":[{"label":"A"},{"label":"B"}]},
                {"question":"R","options":[{"label":NO_PREFERENCE}]}]}}]}})
    }

    /// Its result, both questions answered by the person.
    fn answered() -> Value {
        json!({"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"c1"}]},
            "permissionDecision":{"decision":"accept","source":"user_temporary"},
            "toolUseResult":{"questions":[{"question":"Q"},{"question":"R"}],
                             "answers":{"Q":"A","R":NO_PREFERENCE}}})
    }

    fn card_in(rows: &[Value], position: usize) -> Option<Card> {
        let rows: Vec<String> = rows.iter().map(Value::to_string).collect();
        let path = scratch(&rows.iter().map(String::as_str).collect::<Vec<_>>());
        let read = card(&path, "c1", position);
        std::fs::remove_file(&path).unwrap();
        read
    }

    /// The card of Q, its result changed by `edit`.
    fn card_with(edit: impl FnOnce(&mut Value)) -> Card {
        let mut r = answered();
        edit(&mut r);
        card_in(&[asked(), r], 1).unwrap()
    }

    #[test]
    fn a_card_the_person_answered_reads_as_answered() {
        let rows = [asked(), answered()];
        assert_eq!(card_in(&rows, 1), Some(Card::Answered));
        // The skip mark is a pick where the question offers it.
        assert_eq!(card_in(&rows, 2), Some(Card::Answered));
        for note in [json!("text"), json!({"Q": 3}), json!({"Q": {"notes": "n"}})] {
            assert_eq!(
                card_with(|r| r["toolUseResult"]["annotations"] = note.clone()),
                Card::Answered,
                "{note}"
            );
        }
    }

    #[test]
    fn a_question_or_a_reply_that_cannot_be_read_is_no_answer_and_no_refusal() {
        assert_eq!(card_in(&[asked(), answered()], 3), Some(Card::Unclear));
        assert_eq!(card_in(&[asked(), answered()], 0), Some(Card::Unclear));
        let mut no_text = asked();
        no_text["message"]["content"][0]["input"]["questions"][0]["question"] = json!(7);
        assert_eq!(card_in(&[no_text, answered()], 1), Some(Card::Unclear));
        for odd in [json!(["A"]), json!(7), json!({}), json!(false)] {
            let one = |r: &mut Value| r["toolUseResult"]["answers"]["Q"] = odd.clone();
            assert_eq!(card_with(one), Card::Unclear, "{odd}");
            let mut r = answered();
            one(&mut r);
            for rows in [[asked(), answered(), r.clone()], [asked(), r, answered()]] {
                assert_eq!(card_in(&rows, 1), Some(Card::Unclear), "{odd}");
            }
        }
    }

    #[test]
    fn a_card_nobody_answered_says_what_became_of_it() {
        use NoAnswer::*;
        assert_eq!(card_in(&[], 1), Some(Card::Not(NoCall)));
        assert_eq!(card_in(&[asked()], 1), Some(Card::Not(NoResult)));
        assert_eq!(card_in(&[answered()], 1), Some(Card::Not(NoCall)));
        type Edit = fn(&mut Value);
        let cases: [(&str, Edit, NoAnswer); 26] = [
            (
                "an error result",
                |r| r["message"]["content"][0]["is_error"] = json!(true),
                Denied,
            ),
            (
                "a decision to reject",
                |r| r["permissionDecision"]["decision"] = json!("reject"),
                Denied,
            ),
            (
                "text in the result's place",
                |r| r["toolUseResult"] = json!("User rejected tool use"),
                Unreadable,
            ),
            (
                "null in the result's place",
                |r| r["toolUseResult"] = Value::Null,
                Unreadable,
            ),
            (
                "no result object",
                |r| {
                    r.as_object_mut().unwrap().remove("toolUseResult");
                },
                Unreadable,
            ),
            (
                "answers that are a list",
                |r| r["toolUseResult"]["answers"] = json!(["A"]),
                Unreadable,
            ),
            (
                "an empty decision",
                |r| r["permissionDecision"] = json!({}),
                Unattributed,
            ),
            (
                "a decision that is text",
                |r| r["permissionDecision"] = json!("accept"),
                Unattributed,
            ),
            (
                "a source and no decision",
                |r| r["permissionDecision"] = json!({"source":"user_temporary"}),
                Unattributed,
            ),
            (
                "a decision not known here",
                |r| r["permissionDecision"]["decision"] = json!("allow"),
                Unattributed,
            ),
            (
                "accepted by a setting",
                |r| r["permissionDecision"]["source"] = json!("config"),
                Source,
            ),
            (
                "accepted by a hook",
                |r| r["permissionDecision"]["source"] = json!("hook"),
                Source,
            ),
            (
                "accepted by nothing named",
                |r| r["permissionDecision"] = json!({"decision":"accept"}),
                Unattributed,
            ),
            (
                "accepted by a source not known here",
                |r| r["permissionDecision"]["source"] = json!("some_later_source"),
                Unattributed,
            ),
            (
                "accepted under a standing approval",
                |r| r["permissionDecision"]["source"] = json!("user_permanent"),
                Unattributed,
            ),
            (
                "left out, and accepted by a source not known here",
                |r| {
                    r["permissionDecision"]["source"] = json!("some_later_source");
                    r["toolUseResult"]["answers"] = json!({"R":"x"});
                },
                Unanswered,
            ),
            (
                "closed after a wait",
                |r| r["toolUseResult"]["afkTimeoutMs"] = json!(60000),
                Unanswered,
            ),
            (
                "marked under its text",
                |r| r["toolUseResult"]["annotations"] = json!({"Q":{"unanswered":"away"}}),
                Unanswered,
            ),
            (
                "marked under a key of no question",
                |r| r["toolUseResult"]["annotations"] = json!({"S":{"unanswered":true}}),
                Unanswered,
            ),
            (
                "left out",
                |r| r["toolUseResult"]["answers"] = json!({"R":"x"}),
                Unanswered,
            ),
            (
                "null",
                |r| r["toolUseResult"]["answers"]["Q"] = Value::Null,
                Unanswered,
            ),
            (
                "empty",
                |r| r["toolUseResult"]["answers"]["Q"] = json!(""),
                Unanswered,
            ),
            (
                "skipped",
                |r| r["toolUseResult"]["answers"]["Q"] = json!(NO_PREFERENCE),
                Unanswered,
            ),
            (
                "no answers at all",
                |r| {
                    r["toolUseResult"]
                        .as_object_mut()
                        .unwrap()
                        .remove("answers");
                },
                Unreadable,
            ),
            (
                "marked, and nothing says who answered",
                |r| {
                    r["permissionDecision"] = Value::Null;
                    r["toolUseResult"]["afkTimeoutMs"] = json!(1);
                },
                Unanswered,
            ),
            (
                "empty, and nothing says who answered",
                |r| {
                    r["permissionDecision"] = Value::Null;
                    r["toolUseResult"]["answers"]["Q"] = json!("");
                },
                Unanswered,
            ),
        ];
        for (what, edit, why) in cases {
            assert_eq!(card_with(edit), Card::Not(why), "{what}");
        }
    }

    #[test]
    fn a_mark_on_another_question_of_the_prompt_leaves_this_one_answered() {
        assert_eq!(
            card_with(|r| r["toolUseResult"]["annotations"] = json!({"R":{"unanswered":true}})),
            Card::Answered
        );
    }

    #[test]
    fn a_reply_with_no_permission_decision_is_told_apart() {
        for none in [
            (|r| {
                r.as_object_mut().unwrap().remove("permissionDecision");
            }) as fn(&mut Value),
            |r| r["permissionDecision"] = Value::Null,
        ] {
            assert_eq!(card_with(none), Card::NoDecision);
        }
    }

    #[test]
    fn of_several_results_the_one_that_is_no_answer_decides() {
        let mut denied = answered();
        denied["permissionDecision"]["decision"] = json!("reject");
        let mut undecided = answered();
        undecided["permissionDecision"] = Value::Null;
        for rows in [
            [asked(), answered(), denied.clone()],
            [asked(), denied.clone(), answered()],
            [asked(), undecided.clone(), denied],
        ] {
            assert_eq!(card_in(&rows, 1), Some(Card::Not(NoAnswer::Denied)));
        }
        assert_eq!(
            card_in(&[asked(), undecided, answered()], 1),
            Some(Card::NoDecision)
        );
    }

    #[test]
    fn a_record_that_cannot_be_read_says_nothing_of_a_card() {
        assert_eq!(card(std::path::Path::new("/nonexistent/r"), "c1", 1), None);
    }

    #[test]
    fn a_text_is_shared_only_with_another_question_of_the_same_call() {
        let path = scratch(&[
            r##"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"c1","name":"AskUserQuestion","input":{"questions":[{"question":"Q"},{"question":"R"},{"question":"Q"}]}}]}}"##,
            r##"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"c2","name":"AskUserQuestion","input":{"questions":[{"question":"Q"}]}}]}}"##,
            r##"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"c2","name":"AskUserQuestion","input":{"questions":[{"question":"Q"}]}}]}}"##,
            r#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"c1"}]},"toolUseResult":{"questions":[{"question":"Q"},{"question":"R"},{"question":"Q"}],"answers":{"Q":"SQLite","R":"Postgres"}}}"#,
        ]);
        assert_eq!(reply_text(&path, "c1", 1), None);
        assert_eq!(reply_text(&path, "c1", 2).as_deref(), Some("Postgres"));
        assert_eq!(reply_text(&path, "c1", 3), None);
        assert_eq!(shares_text(&path, "c1", 1), Some(true));
        assert_eq!(shares_text(&path, "c1", 2), Some(false));
        assert_eq!(shares_text(&path, "c1", 3), Some(true));
        // c2 is written twice, as the same question.
        assert_eq!(shares_text(&path, "c2", 1), Some(false));
        assert_eq!(shares_text(&path, "c1", 4), None);
        assert_eq!(shares_text(&path, "c3", 1), None);
        std::fs::remove_file(&path).unwrap();
    }
}
