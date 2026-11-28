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

use serde_json::Value;

use crate::question_guard::QUESTION_TOOL;

/// The longest record line read (koto's own bound).
const MAX_LINE: u64 = 16 << 20;

/// The account's home directory from the user database.
pub fn account_home() -> Option<PathBuf> {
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
    let projects = home.join(".claude").join("projects");
    let name = format!("{sid}.jsonl");
    let mut found: Vec<PathBuf> = std::fs::read_dir(&projects)
        .ok()?
        .filter_map(Result::ok)
        .map(|e| e.path().join(&name))
        .filter(|p| p.is_file())
        .collect();
    found.sort();
    found.pop()
}

/// The latest question-tool call in the record whose question at some
/// position has `header`: `(call id, 1-based position)`.
pub fn find_call(path: &std::path::Path, header: &str) -> Option<(String, usize)> {
    let file = File::open(path).ok()?;
    let mut reader = BufReader::new(file);
    let mut latest: Option<(String, usize)> = None;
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
            if let Some(pos) = qs
                .iter()
                .position(|q| q.get("header").and_then(Value::as_str) == Some(header))
            {
                latest = Some((id.to_string(), pos + 1));
            }
        }
    }
    latest
}

/// The person's reply to the question at `position` (1-based) of
/// question-tool call `call`: the answer the harness recorded for that
/// question's text in the call's result. `None` when the record holds no
/// result for the call. Read only to refuse a reply that carries a secret's
/// shape; never printed.
pub fn reply_text(path: &std::path::Path, call: &str, position: usize) -> Option<String> {
    let file = File::open(path).ok()?;
    let mut reader = BufReader::new(file);
    let mut reply = None;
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
        let Some(result) = entry.get("toolUseResult") else {
            continue;
        };
        let question = result
            .get("questions")
            .and_then(Value::as_array)
            .and_then(|qs| qs.get(position.checked_sub(1)?))
            .and_then(|q| q.get("question"))
            .and_then(Value::as_str);
        if let Some(a) = question.and_then(|q| {
            result
                .get("answers")
                .and_then(|a| a.get(q))
                .and_then(Value::as_str)
        }) {
            reply = Some(a.to_string());
        }
    }
    reply
}

#[cfg(test)]
mod tests {
    use super::*;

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
}
