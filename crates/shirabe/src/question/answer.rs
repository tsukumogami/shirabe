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

use std::ffi::CStr;
use std::fs::File;
use std::io::{BufRead, BufReader, Read};
use std::path::PathBuf;

use serde_json::{json, Value};

use crate::question_guard::QUESTION_TOOL;

/// The longest record line read (koto's own bound).
const MAX_LINE: u64 = 16 << 20;

/// The account's home directory from the user database, never from `$HOME`,
/// as koto finds it.
///
/// A debug build reads `KOTO_TEST_ACCOUNT_HOME` first, the variable a debug
/// koto reads, so the two read the same place. It exists so the test suites
/// put the harness records they make in a temporary directory instead of the
/// real `~/.claude/projects`, which other tools read. It counts only when it
/// names an existing absolute directory, and is ignored otherwise; nothing
/// falls back to `$HOME`. Release builds compile it out, so an installed
/// shirabe trusts only the user database. No other code reads the variable.
pub fn account_home() -> Option<PathBuf> {
    #[cfg(debug_assertions)]
    if let Some(dir) = std::env::var_os("KOTO_TEST_ACCOUNT_HOME").map(PathBuf::from) {
        if dir.is_absolute() && std::fs::metadata(&dir).is_ok_and(|m| m.is_dir()) {
            return Some(dir);
        }
    }
    // SAFETY: getpwuid_r writes into the buffers we own; the returned pointer
    // aliases `pwd`, which outlives the read.
    unsafe {
        let uid = libc::getuid();
        let mut pwd: libc::passwd = std::mem::zeroed();
        let mut buf = vec![0 as libc::c_char; 16 * 1024];
        let mut result: *mut libc::passwd = std::ptr::null_mut();
        let rc = libc::getpwuid_r(uid, &mut pwd, buf.as_mut_ptr(), buf.len(), &mut result);
        if rc != 0 || result.is_null() || pwd.pw_dir.is_null() {
            return None;
        }
        let dir = CStr::from_ptr(pwd.pw_dir).to_str().ok()?;
        if dir.is_empty() {
            return None;
        }
        Some(PathBuf::from(dir))
    }
}

/// The harness record of session `sid`: `<home>/.claude/projects/*/<sid>.jsonl`.
pub fn record_path(home: &std::path::Path, sid: &str) -> Option<PathBuf> {
    if sid.is_empty() || sid.contains('/') || sid.contains("..") {
        return None;
    }
    newest_record(
        &home.join(".claude").join("projects"),
        &format!("{sid}.jsonl"),
    )
}

/// The record of harness session `sid` exactly as koto finds it for a
/// typed reply: the one regular file `<home>/.claude/projects/<dir>/<sid>.jsonl`,
/// with `<dir>` a real directory. `None` when there is none or more than
/// one, where koto refuses too.
pub fn single_record(home: &std::path::Path, sid: &str) -> Option<PathBuf> {
    if sid.is_empty() || sid.contains('/') || sid.contains("..") {
        return None;
    }
    let root = std::fs::canonicalize(home.join(".claude").join("projects")).ok()?;
    let name = format!("{sid}.jsonl");
    let mut found = std::fs::read_dir(&root)
        .ok()?
        .flatten()
        .map(|e| e.path())
        .filter(|d| std::fs::symlink_metadata(d).is_ok_and(|m| m.is_dir()))
        .map(|d| d.join(&name))
        .filter(|c| std::fs::symlink_metadata(c).is_ok_and(|m| m.is_file()));
    let one = found.next()?;
    found.next().is_none().then_some(one)
}

/// The newest `<projects>/*/<name>` by modification time. A session's record
/// can sit under more than one project directory (a resume from another
/// working directory leaves an older copy behind), and the copy the harness
/// is writing now is the one last modified, whatever its directory is named.
/// Equal times fall back to the path, so the choice is stable.
pub fn newest_record(projects: &std::path::Path, name: &str) -> Option<PathBuf> {
    std::fs::read_dir(projects)
        .ok()?
        .filter_map(Result::ok)
        .map(|e| e.path().join(name))
        .filter_map(|p| {
            let m = std::fs::metadata(&p).ok()?;
            m.is_file().then(|| (m.modified().ok(), p))
        })
        .max()
        .map(|(_, p)| p)
}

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
            break;
        }
        if n as u64 > MAX_LINE {
            return None;
        }
        let Ok(entry) = serde_json::from_slice::<Value>(&line) else {
            continue;
        };
        if entry.get("type").and_then(Value::as_str) != Some("assistant") {
            continue;
        }
        let Some(parts) = entry.pointer("/message/content").and_then(Value::as_array) else {
            continue;
        };
        for part in parts {
            if part.get("type").and_then(Value::as_str) != Some("tool_use")
                || part.get("name").and_then(Value::as_str) != Some(QUESTION_TOOL)
            {
                continue;
            }
            let Some(id) = part.get("id").and_then(Value::as_str) else {
                continue;
            };
            let Some(qs) = part.pointer("/input/questions").and_then(Value::as_array) else {
                continue;
            };
            for (i, q) in qs.iter().enumerate() {
                f(id, i + 1, q);
            }
        }
    }
    Some(())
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
            break;
        }
        if n as u64 > MAX_LINE {
            return None;
        }
        let Ok(entry) = serde_json::from_slice::<Value>(&line) else {
            continue;
        };
        if entry.get("type").and_then(Value::as_str) != Some("user") {
            continue;
        }
        let answers_call = entry
            .pointer("/message/content")
            .and_then(Value::as_array)
            .is_some_and(|parts| {
                parts.iter().any(|p| {
                    p.get("type").and_then(Value::as_str) == Some("tool_result")
                        && p.get("tool_use_id").and_then(Value::as_str) == Some(call)
                })
            });
        if !answers_call {
            continue;
        }
        if let Some(result) = entry.get("toolUseResult") {
            f(result);
        }
    }
    Some(())
}

#[cfg(test)]
mod tests {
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

#[cfg(test)]
mod newest_record_tests {
    use super::newest_record;
    use std::time::{Duration, SystemTime};

    #[test]
    fn the_newest_copy_wins_over_the_last_by_name() {
        let base = std::env::temp_dir().join(format!("shirabe-newest-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        let (older, newer) = (base.join("z-project"), base.join("a-project"));
        std::fs::create_dir_all(&older).unwrap();
        std::fs::create_dir_all(&newer).unwrap();
        let (o, n) = (older.join("sid.jsonl"), newer.join("sid.jsonl"));
        std::fs::write(&o, "old\n").unwrap();
        std::fs::write(&n, "new\n").unwrap();
        let now = SystemTime::now();
        std::fs::File::options()
            .write(true)
            .open(&o)
            .unwrap()
            .set_modified(now - Duration::from_secs(3600))
            .unwrap();
        std::fs::File::options()
            .write(true)
            .open(&n)
            .unwrap()
            .set_modified(now)
            .unwrap();
        let got = newest_record(&base, "sid.jsonl");
        std::fs::remove_dir_all(&base).unwrap();
        assert_eq!(got, Some(n));
    }
}
