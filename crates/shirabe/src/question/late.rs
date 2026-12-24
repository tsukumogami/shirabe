//! What a harness record holds after a pick, for `shirabe question answer`
//! run in a later turn than the one the pick was made in.
//!
//! The pick is still the owner's unless they may have changed their mind, so
//! this reads what came after it, in record order: the messages the owner
//! typed, a later prompt for the same question, and who started each later
//! turn. It decides nothing about the owner's words. They go to the agent,
//! which reads them and says whether they touch the question.
//!
//! Anything it can't read or place is a [`Doubt`], which no flag gets past:
//! the owner is asked again.

use std::fs::File;
use std::io::{BufRead, BufReader, Read};
use std::path::Path;

use serde_json::{json, Value};

use super::{content, koto, Failure};
use crate::question_guard::{
    classify_entry, classify_queued_command, parse_timestamp, Origin, QUESTION_TOOL,
};

/// The longest record line read (koto's own bound).
const MAX_LINE: u64 = 16 << 20;

/// A message the owner typed after the pick.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Typed {
    /// The record's own id for the entry (`uuid`).
    pub id: String,
    /// When it was typed, as the record writes it.
    pub at: Option<String>,
    pub text: String,
}

/// Why a pick from an earlier turn can't be recorded, whatever the owner
/// typed since.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Doubt {
    /// A later prompt put the same question, so its answer is the one that
    /// counts, given or not.
    AskedAgain,
    /// A later message has the shape of a secret, so it is neither printed
    /// nor stored.
    Secret,
    /// The record doesn't say who started a later turn or sent a later
    /// message.
    Origin,
    /// A later message can't be shown in full: it holds something other than
    /// text, or has no id to name it by.
    Unshowable,
    /// The record after the pick can't be read.
    Record,
}

impl Doubt {
    /// The refusal for a pick this doubt keeps from being recorded. It never
    /// says what a later message held.
    pub fn refusal(self, identity: &str) -> Failure {
        let why = match self {
            Doubt::AskedAgain => return Failure::refused(
                "turn",
                format!("a later prompt put {identity} to the owner again, so this earlier pick is not recorded; nothing was written. Record what they answered in the later prompt; if they gave no answer there, put the question to them again"),
            ),
            Doubt::Secret => "a message the owner has typed since has the shape of a secret, so it is neither shown nor stored and nobody can say it leaves the pick standing",
            Doubt::Origin => "this session's record doesn't say who started a later turn or sent a later message, so whether the owner has typed something since can't be told",
            Doubt::Unshowable => "a message the owner has typed since can't be shown in full here (it holds something other than text, or has no id), so nobody can say it leaves the pick standing",
            Doubt::Record => "this session's record can't be read after the pick, so whether the owner has typed something since can't be told",
        };
        Failure::refused(
            "turn",
            format!("the prompt for {identity} was answered in an earlier turn, and {why}. The pick is not recorded, no flag changes that, and the question stays open: put it to the owner again"),
        )
    }
}

/// The refusal for a pick the owner typed something after: what they typed,
/// and the two ways on. `through` is the --unrelated-through given, and
/// `retry` the command that names the last message, with the seconds to
/// `allow` it.
pub fn typed_since(
    identity: &str,
    since: &[Typed],
    through: Option<&str>,
    retry: &str,
    allow: u64,
) -> Failure {
    let judged = since
        .iter()
        .position(|m| Some(m.id.as_str()) == through)
        .map_or(0, |i| i + 1);
    let shown: Vec<Value> = since
        .iter()
        .enumerate()
        .map(|(i, m)| json!({"id": m.id, "at": m.at, "text": m.text, "new": i >= judged}))
        .collect();
    let more = if judged > 0 { " more" } else { "" };
    Failure::refused(
        "turn",
        format!("the prompt for {identity} was answered in an earlier turn, and the owner has typed{more} since, so nothing was recorded yet. Read every message in typed_since. If none has anything to do with the question, run `{retry}`, from the same harness session, allowing it {allow} seconds. If one touches it or leaves any doubt, don't: put the question to the owner again"),
    )
    .with("identity", json!(identity))
    .with("typed_since", json!(shown))
    .with("retry_command", json!(retry))
}

/// The most bytes koto takes as an answer's reason.
const MAX_REASON: usize = 4096;

/// The reason stored in the answer: which later messages were read as
/// unrelated, and where their words go.
pub fn reason(since: &[Typed], key: &str) -> String {
    let ids: Vec<&str> = since.iter().map(|m| m.id.as_str()).collect();
    let place = format!("Their words go in this session's koto context under {key}.");
    let all = format!(
        "Picked in an earlier turn. The owner's messages since were read as unrelated: {}. {place}",
        ids.join(", ")
    );
    if all.len() <= MAX_REASON {
        return all;
    }
    format!(
        "Picked in an earlier turn. The owner's {} messages since, {} to {}, were read as unrelated. {place} The full list of ids is there too.",
        ids.len(),
        ids[0],
        ids[ids.len() - 1]
    )
}

/// The context key the later words are kept under: one for each question and
/// pick.
pub fn key(raiser: &str, decision: &str, call: &str, position: usize) -> String {
    format!("question/typed-since/{raiser}/{decision}/{call}-{position}.json")
}

/// Keeps the later words in `session`'s koto context, handed over on standard
/// input. Says where they are, or that they weren't kept and why.
pub fn keep(session: &str, key: &str, identity: &str, since: &[Typed]) -> Value {
    let ids: Vec<&str> = since.iter().map(|m| m.id.as_str()).collect();
    let messages: Vec<Value> = since
        .iter()
        .map(|m| json!({"id": m.id, "at": m.at, "text": m.text}))
        .collect();
    let body = json!({"v": 1, "identity": identity, "ids": ids, "messages": messages});
    let added = koto::run_raw_input(
        &["context", "add", "--", session, key],
        Some(body.to_string().as_bytes()),
    );
    match added {
        Ok(_) => json!({"kept": true, "session": session, "key": key}),
        Err(r) => json!({
            "kept": false,
            "session": session,
            "key": key,
            "message": format!("the owner's pick is recorded, but koto didn't confirm keeping what they typed since beside it: {}", r.error),
        }),
    }
}

/// Where the record holds the pick, and what came after it.
pub struct Pick {
    /// The id of the turn it was made in.
    pub turn: String,
    /// The byte offset just past the entry holding the pick, so the turn it
    /// was made in can be read as it stood then.
    pub end: u64,
    /// When the pick was made, in milliseconds since the epoch.
    pub at: Option<i64>,
    /// Whether the record holds anything past the turn the pick was made in,
    /// or a line there it can't read or place. False only when the pick's own
    /// turn is still the latest.
    pub ended: bool,
    /// The messages the owner typed since, in record order.
    pub since: Result<Vec<Typed>, Doubt>,
}

/// A question as a prompt showed it.
struct Asked {
    header: String,
    text: String,
}

impl Asked {
    fn of(q: &Value) -> Asked {
        let field = |k: &str| q.get(k).and_then(Value::as_str).unwrap_or("").to_string();
        Asked {
            header: field("header"),
            text: field("question"),
        }
    }

    /// Whether `later` put the same question: the same header, which koto
    /// makes from the question's identity. Two questions can carry the same
    /// words, so the words count only when a header isn't one of koto's.
    fn same(&self, later: &Asked) -> bool {
        if koto_header(&self.header) && koto_header(&later.header) {
            return self.header == later.header;
        }
        !self.text.is_empty() && self.text == later.text
    }
}

/// Whether `h` is a header koto makes: `#` and eleven hex digits.
fn koto_header(h: &str) -> bool {
    h.strip_prefix('#')
        .is_some_and(|x| x.len() == 11 && x.bytes().all(|b| b.is_ascii_hexdigit()))
}

/// A typed message before it is known to be showable.
struct Message {
    turn: Option<String>,
    id: Option<String>,
    at: Option<String>,
    text: Option<String>,
}

impl Message {
    fn of(e: &Value, turn: Option<&str>, words: Option<&Value>) -> Message {
        let field = |k: &str| e.get(k).and_then(Value::as_str).map(str::to_string);
        Message {
            turn: turn.map(str::to_string),
            id: field("uuid").filter(|s| flag_safe(s)),
            at: field("timestamp"),
            text: words.and_then(whole_text),
        }
    }
}

/// Whether an id can be handed back as a flag's value.
fn flag_safe(id: &str) -> bool {
    !id.is_empty()
        && !id.starts_with('-')
        && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
}

/// A message's text when all of it is text; `None` with an image or any
/// other part, which can't be shown to the agent here.
fn whole_text(words: &Value) -> Option<String> {
    let text = match words {
        Value::String(s) => s.clone(),
        Value::Array(parts) => parts
            .iter()
            .map(|p| {
                (p.get("type").and_then(Value::as_str) == Some("text"))
                    .then(|| p.get("text").and_then(Value::as_str))
                    .flatten()
            })
            .collect::<Option<Vec<&str>>>()?
            .join("\n"),
        _ => return None,
    };
    (!text.trim().is_empty()).then_some(text)
}

/// The labels seen on one later turn.
struct Later {
    turn: String,
    typed: bool,
    not_typed: bool,
}

/// What the pass has seen after the pick.
#[derive(Default)]
struct Since {
    messages: Vec<Message>,
    turns: Vec<Later>,
    asked_again: bool,
    unplaced: bool,
    /// An entry that names no turn and may have started one.
    adrift: bool,
}

impl Since {
    fn turn(&mut self, id: &str) -> &mut Later {
        let i = match self.turns.iter().position(|t| t.turn == id) {
            Some(i) => i,
            None => {
                self.turns.push(Later {
                    turn: id.to_string(),
                    typed: false,
                    not_typed: false,
                });
                self.turns.len() - 1
            }
        };
        &mut self.turns[i]
    }

    fn user_entry(&mut self, e: &Value) {
        let turn = turn_of(e);
        if hook_row(e) {
            // A hook's row says nothing about who started a turn already
            // under way.
            if let Some(t) = turn {
                let opens = !self.turns.iter().any(|l| l.turn == t);
                self.turn(t).not_typed |= opens;
            }
            return;
        }
        self.refusal_words(e);
        let origin = classify_entry(e);
        self.adrift |=
            turn.is_none() && !matches!(origin, Some(Origin::NotTyped)) && !starts_no_turn(e);
        match (origin, turn) {
            (Some(Origin::TypedLabel), _) => {
                self.messages
                    .push(Message::of(e, turn, e.pointer("/message/content")));
                if let Some(t) = turn {
                    self.turn(t).typed = true;
                }
            }
            (Some(Origin::Unknown), _) => self.unplaced = true,
            (Some(Origin::NotTyped), Some(t)) => self.turn(t).not_typed = true,
            (Some(Origin::NotTyped), None) => {}
            // A tool result or a skill's text: part of a turn whose first
            // entry says who started it.
            (None, Some(t)) => {
                self.turn(t);
            }
            (None, None) => self.unplaced |= !starts_no_turn(e),
        }
    }

    /// What the owner typed when they turned down a tool call. The harness
    /// records it with the call's result, which carries no label. The words
    /// are the owner's whoever started the turn, so the message names none.
    fn refusal_words(&mut self, e: &Value) {
        match e.get("userFeedback").filter(|w| !w.is_null()) {
            Some(Value::String(s)) if s.trim().is_empty() => {}
            Some(words) => self.messages.push(Message::of(e, None, Some(words))),
            None => self.unplaced |= e.get("holdsPersonsWords") == Some(&Value::Bool(true)),
        }
    }

    /// `started_by` is the guard's reading of a turn whose every label says a
    /// person typed it, with niwa's ledger applied: a prompt niwa put into
    /// the session carries the same label.
    fn settle(
        mut self,
        pick_turn: &str,
        started_by: impl Fn(&str) -> Origin,
    ) -> Result<Vec<Typed>, Doubt> {
        for t in self.turns.iter().filter(|t| t.turn != pick_turn) {
            match (t.typed, t.not_typed) {
                (false, false) => self.unplaced = true,
                (true, false) => match started_by(&t.turn) {
                    Origin::TypedLabel => {}
                    Origin::NotTyped => self
                        .messages
                        .retain(|m| m.turn.as_deref() != Some(t.turn.as_str())),
                    Origin::Unknown => self.unplaced = true,
                },
                (_, true) => {}
            }
        }
        if self.asked_again {
            return Err(Doubt::AskedAgain);
        }
        let texts = self.messages.iter().filter_map(|m| m.text.as_deref());
        if texts.clone().any(content::holds_secret) {
            return Err(Doubt::Secret);
        }
        if self.unplaced {
            return Err(Doubt::Origin);
        }
        self.messages
            .into_iter()
            .map(|m| {
                Some(Typed {
                    id: m.id?,
                    at: m.at,
                    text: m.text?,
                })
            })
            .collect::<Option<Vec<Typed>>>()
            .ok_or(Doubt::Unshowable)
    }
}

/// Whether `e` is a row a hook wrote.
fn hook_row(e: &Value) -> bool {
    is(e, "rowSource", "hook") || e.get("hookText") == Some(&Value::Bool(true))
}

/// Whether an unlabelled entry that names no turn is one that starts none: a
/// row the harness wrote for a command it ran itself, such as a model change,
/// or a tool's result.
fn starts_no_turn(e: &Value) -> bool {
    let parts = parts(e);
    is(e, "rowSource", "local")
        || is(e, "rowSource", "harness")
        || (!parts.is_empty() && parts.iter().all(|p| is(p, "type", "tool_result")))
}

/// The turn a user entry belongs to, as the guard reads it.
fn turn_of(e: &Value) -> Option<&str> {
    e.get("turnPromptId")
        .and_then(Value::as_str)
        .or_else(|| e.get("promptId").and_then(Value::as_str))
        .filter(|p| !p.is_empty())
}

/// The items of an entry's message content.
fn parts(e: &Value) -> &[Value] {
    e.pointer("/message/content")
        .and_then(Value::as_array)
        .map_or(&[], Vec::as_slice)
}

fn is(v: &Value, key: &str, want: &str) -> bool {
    v.get(key).and_then(Value::as_str) == Some(want)
}

/// The pick made at `position` (from 1) of question-tool call `call` in the
/// record at `path`, and what the record holds after it. `None` when the
/// record holds no such call with a result in the session's own
/// conversation. A line that can't be read counts only from the call on.
pub fn read(
    path: &Path,
    call: &str,
    position: usize,
    started_by: impl Fn(&str) -> Origin,
) -> Option<Pick> {
    let mut reader = BufReader::with_capacity(1 << 16, File::open(path).ok()?);
    let mut line = Vec::new();
    let mut end = 0u64;
    let mut called = false;
    let mut asked: Option<Asked> = None;
    // The pick's turn, the offset past it and its time.
    let mut pick: Option<(String, u64, Option<i64>)> = None;
    let mut since = Since::default();
    let unread = loop {
        line.clear();
        let n = match (&mut reader)
            .take(MAX_LINE + 1)
            .read_until(b'\n', &mut line)
        {
            Ok(0) => break false,
            Ok(n) if n as u64 <= MAX_LINE => n,
            _ => break true,
        };
        end += n as u64;
        let e = match serde_json::from_slice::<Value>(&line) {
            Ok(e) => e,
            Err(_) if !called || line.trim_ascii().is_empty() => continue,
            Err(_) => break true,
        };
        if e.get("isSidechain") == Some(&Value::Bool(true)) {
            continue;
        }
        match e.get("type").and_then(Value::as_str) {
            Some("assistant") => {
                for p in parts(&e) {
                    if !is(p, "type", "tool_use") || !is(p, "name", QUESTION_TOOL) {
                        continue;
                    }
                    let shown = p
                        .pointer("/input/questions")
                        .and_then(Value::as_array)
                        .map_or(&[][..], Vec::as_slice);
                    if is(p, "id", call) {
                        called = true;
                        asked = position
                            .checked_sub(1)
                            .and_then(|i| shown.get(i))
                            .map(Asked::of);
                    } else if let Some(a) = &asked {
                        since.asked_again |= shown.iter().any(|q| a.same(&Asked::of(q)));
                    }
                }
            }
            Some("user") if e.get("isCompactSummary") != Some(&Value::Bool(true)) => {
                if pick.is_some() {
                    since.user_entry(&e);
                } else if called
                    && parts(&e)
                        .iter()
                        .any(|p| is(p, "type", "tool_result") && is(p, "tool_use_id", call))
                {
                    let at = e
                        .get("timestamp")
                        .and_then(Value::as_str)
                        .and_then(parse_timestamp);
                    pick = Some((turn_of(&e)?.to_string(), end, at));
                }
            }
            _ if pick.is_some() => match classify_queued_command(&e) {
                // Typed while a turn ran: it starts no turn of its own.
                Some(Origin::TypedLabel) => {
                    since
                        .messages
                        .push(Message::of(&e, None, e.pointer("/attachment/prompt")))
                }
                Some(Origin::Unknown) => since.unplaced = true,
                Some(Origin::NotTyped) | None => {}
            },
            _ => {}
        }
    };
    let (turn, end, at) = pick?;
    let ended = unread || since.adrift || since.turns.iter().any(|t| t.turn != turn);
    Some(Pick {
        end,
        at,
        ended,
        since: if unread {
            Err(Doubt::Record)
        } else {
            since.settle(&turn, started_by)
        },
        turn,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::path::PathBuf;

    const HEADER: &str = "#0123456789a";

    fn ask(call: &str, header: &str, text: &str) -> Value {
        json!({"type": "assistant", "message": {"content": [
            {"type": "tool_use", "id": call, "name": QUESTION_TOOL,
             "input": {"questions": [{"header": header, "question": text}]}}
        ]}})
    }

    fn picked(turn: &str, call: &str) -> Value {
        json!({"type": "user", "turnPromptId": turn, "timestamp": "2026-12-03T12:00:00.000Z",
               "message": {"content": [{"type": "tool_result", "tool_use_id": call}]}})
    }

    fn typed(turn: &str, id: &str, content: Value) -> Value {
        json!({"type": "user", "promptId": turn, "turnPromptId": turn, "uuid": id,
               "turnOrigin": "human", "origin": {"kind": "human"}, "promptSource": "typed",
               "message": {"content": content}})
    }

    fn notice(turn: &str) -> Value {
        json!({"type": "user", "turnPromptId": turn, "turnOrigin": "task_notification",
               "origin": {"kind": "task-notification"}, "message": {"content": "done"}})
    }

    fn queued(id: &str, kind: Option<&str>) -> Value {
        let mut e = json!({"type": "attachment", "uuid": id,
               "attachment": {"type": "queued_command", "prompt": "while you work"}});
        if let Some(k) = kind {
            e["attachment"]["origin"] = json!({"kind": k});
        }
        e
    }

    struct Record(PathBuf);

    impl Record {
        fn new(text: &str) -> Record {
            let mut rnd = [0u8; 8];
            getrandom::getrandom(&mut rnd).unwrap();
            let hex: String = rnd.iter().map(|b| format!("{b:02x}")).collect();
            let path = std::env::temp_dir().join(format!("shirabe-late-{hex}.jsonl"));
            std::fs::write(&path, text).unwrap();
            Record(path)
        }
    }

    impl Drop for Record {
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.0);
        }
    }

    /// The pick `c` made in turn P1, then `after`.
    fn lines(after: &[Value]) -> String {
        [ask("c", HEADER, "Which store?"), picked("P1", "c")]
            .iter()
            .chain(after)
            .map(|e| format!("{e}\n"))
            .collect()
    }

    fn since_with(
        after: &[Value],
        started_by: impl Fn(&str) -> Origin,
    ) -> Result<Vec<String>, Doubt> {
        let r = Record::new(&lines(after));
        read(&r.0, "c", 1, started_by)
            .expect("the pick is in the record")
            .since
            .map(|m| m.into_iter().map(|t| t.id).collect())
    }

    fn since(after: &[Value]) -> Result<Vec<String>, Doubt> {
        since_with(after, |_| Origin::TypedLabel)
    }

    fn ids(want: &[&str]) -> Result<Vec<String>, Doubt> {
        Ok(want.iter().map(|s| s.to_string()).collect())
    }

    #[test]
    fn turns_nobody_typed_leave_the_pick_clear() {
        let peer = json!({"type": "user", "turnPromptId": "P3", "turnOrigin": "peer",
                          "origin": {"kind": "peer"}, "message": {"content": "hello"}});
        let wake = json!({"type": "user", "turnPromptId": "P4", "turnOrigin": "scheduled",
                          "message": {"content": "wake"}});
        let result = json!({"type": "user", "turnPromptId": "P2",
                            "message": {"content": [{"type": "tool_result", "tool_use_id": "x"}]}});
        // What a model change writes: a command the harness ran itself.
        let local = json!({"type": "user", "rowSource": "local",
                           "message": {"content": "<command-name>/model</command-name>"}});
        assert_eq!(
            since(&[
                notice("P2"),
                result,
                peer,
                wake,
                local,
                queued("q", Some("peer"))
            ]),
            ids(&[])
        );
    }

    #[test]
    fn typed_messages_are_listed_in_record_order_queued_ones_included() {
        let r = Record::new(&lines(&[
            queued("q1", Some("human")),
            typed("P2", "t1", json!("first")),
            typed(
                "P3",
                "t2",
                json!([{"type": "text", "text": "a"}, {"type": "text", "text": "b"}]),
            ),
        ]));
        let got = read(&r.0, "c", 1, |_| Origin::TypedLabel).unwrap();
        let got: Vec<(String, String)> = got
            .since
            .unwrap()
            .into_iter()
            .map(|t| (t.id, t.text))
            .collect();
        let want = [("q1", "while you work"), ("t1", "first"), ("t2", "a\nb")];
        assert_eq!(got, want.map(|(i, t)| (i.to_string(), t.to_string())));
    }

    #[test]
    fn typing_before_the_pick_or_in_a_subagent_is_not_listed() {
        let mut rows = vec![typed("P0", "before", json!("hello")).to_string()];
        rows.push(ask("c", HEADER, "Which store?").to_string());
        rows.push(queued("open", Some("human")).to_string());
        rows.push(picked("P1", "c").to_string());
        let mut sub = typed("P2", "sub", json!("hello"));
        sub["isSidechain"] = json!(true);
        rows.push(sub.to_string());
        let r = Record::new(&rows.join("\n"));
        let got = read(&r.0, "c", 1, |_| Origin::TypedLabel).unwrap();
        assert_eq!(got.since, Ok(vec![]));
        assert_eq!(got.at, parse_timestamp("2026-12-03T12:00:00.000Z"));
        // The offset is just past the pick's own line.
        let whole = std::fs::read_to_string(&r.0).unwrap();
        assert!(whole[..got.end as usize].ends_with(&format!("{}\n", picked("P1", "c"))));
    }

    #[test]
    fn a_turn_niwa_started_is_not_typing() {
        let after = [
            typed("P2", "niwa", json!("carry on")),
            typed("P3", "owner", json!("thanks")),
        ];
        let by = |p2: Origin| {
            since_with(
                &after,
                move |t| {
                    if t == "P2" {
                        p2
                    } else {
                        Origin::TypedLabel
                    }
                },
            )
        };
        assert_eq!(by(Origin::NotTyped), ids(&["owner"]));
        // One the ledger can't tell apart is nobody's word either way.
        assert_eq!(by(Origin::Unknown), Err(Doubt::Origin));
    }

    #[test]
    fn a_later_turn_nothing_says_who_started_is_a_doubt() {
        let bare = json!({"type": "user", "turnPromptId": "P2", "message": {"content": "x"}});
        let odd = json!({"type": "user", "turnPromptId": "P2", "turnOrigin": "sdk",
                         "message": {"content": "x"}});
        let nowhere = json!({"type": "user", "message": {"content": "x"}});
        for e in [bare, odd, nowhere, queued("q", None)] {
            assert_eq!(since(&[e.clone()]), Err(Doubt::Origin), "{e}");
        }
    }

    /// The result of a tool call the owner turned down, with what they typed.
    fn turned_down(turn: &str, id: &str, words: Option<&str>) -> Value {
        let mut e = json!({"type": "user", "turnPromptId": turn, "uuid": id,
               "toolDenialKind": "user-rejected",
               "message": {"content": [{"type": "tool_result", "tool_use_id": "x", "is_error": true}]}});
        if let Some(w) = words {
            e["userFeedback"] = json!(w);
            e["holdsPersonsWords"] = json!(true);
        }
        e
    }

    #[test]
    fn words_typed_when_turning_down_a_tool_call_are_typing() {
        let said = turned_down("P1", "no", Some("no, use SQLite"));
        assert_eq!(since(&[said, notice("P2")]), ids(&["no"]));
        // Whoever started the turn, niwa included.
        let rows = [
            typed("P2", "niwa", json!("carry on")),
            turned_down("P2", "no", Some("no, use SQLite")),
        ];
        assert_eq!(since_with(&rows, |_| Origin::NotTyped), ids(&["no"]));
        // Turned down without a word.
        assert_eq!(
            since(&[turned_down("P1", "no", None), notice("P2")]),
            ids(&[])
        );
        // Words the record says are there, but not which.
        let mut hidden = turned_down("P1", "no", None);
        hidden["holdsPersonsWords"] = json!(true);
        assert_eq!(since(&[hidden, notice("P2")]), Err(Doubt::Origin));
    }

    #[test]
    fn a_hooks_row_doesnt_say_who_started_a_turn_under_way() {
        let bare = json!({"type": "user", "turnPromptId": "P2", "message": {"content": "x"}});
        let hook = json!({"type": "user", "turnPromptId": "P2", "rowSource": "hook",
                          "message": {"content": "a hook's words"}});
        assert_eq!(since(&[bare, hook.clone()]), Err(Doubt::Origin));
        assert_eq!(since(&[hook]), ids(&[]));
    }

    #[test]
    fn the_picks_turn_has_ended_unless_nothing_past_it_may_have_come() {
        let ended = |after: &[Value]| {
            let r = Record::new(&lines(after));
            read(&r.0, "c", 1, |_| Origin::TypedLabel).unwrap().ended
        };
        let own = json!({"type": "user", "turnPromptId": "P1",
                         "message": {"content": [{"type": "tool_result", "tool_use_id": "x"}]}});
        let mut nameless = own.clone();
        nameless.as_object_mut().unwrap().remove("turnPromptId");
        let local = json!({"type": "user", "rowSource": "local", "message": {"content": "x"}});
        assert!(!ended(&[own, nameless, local, queued("q", Some("human"))]));
        assert!(ended(&[notice("P2")]));
        assert!(ended(&[
            json!({"type": "user", "message": {"content": "x"}})
        ]));
        let r = Record::new(&format!("{}{{\"type\":\"us", lines(&[])));
        assert!(read(&r.0, "c", 1, |_| Origin::TypedLabel).unwrap().ended);
    }

    #[test]
    fn a_later_message_with_a_secrets_shape_is_a_doubt() {
        let key = format!("AKIA{}", "ABCDEFGHIJKLMNOP");
        assert_eq!(
            since(&[typed("P2", "t", json!(format!("use {key}")))]),
            Err(Doubt::Secret)
        );
    }

    #[test]
    fn a_later_message_that_cant_be_shown_is_a_doubt() {
        let image = json!([{"type": "text", "text": "see"}, {"type": "image"}]);
        let mut unnamed = typed("P2", "t", json!("hello"));
        unnamed.as_object_mut().unwrap().remove("uuid");
        for e in [typed("P2", "t", image), unnamed] {
            assert_eq!(since(&[e.clone()]), Err(Doubt::Unshowable), "{e}");
        }
    }

    #[test]
    fn only_a_later_prompt_for_the_same_question_replaces_the_pick() {
        // The same header, answered or not.
        assert_eq!(
            since(&[ask("d", HEADER, "Which store?")]),
            Err(Doubt::AskedAgain)
        );
        // The same words put by hand, with no header of koto's.
        assert_eq!(
            since(&[ask("d", "Store", "Which store?")]),
            Err(Doubt::AskedAgain)
        );
        // Another question, even with the same words, and its pick: no
        // typing either.
        assert_eq!(
            since(&[
                notice("P2"),
                ask("d", "#ba987654321", "Which store?"),
                picked("P2", "d"),
            ]),
            ids(&[])
        );
    }

    #[test]
    fn a_line_after_the_pick_that_cant_be_read_is_a_doubt() {
        let text = format!("not json\n{}{{\"type\":\"us", lines(&[]));
        let r = Record::new(&text);
        let got = read(&r.0, "c", 1, |_| Origin::TypedLabel).unwrap();
        assert_eq!(got.since, Err(Doubt::Record));
    }

    #[test]
    fn the_reason_names_every_message_or_says_where_they_are() {
        let messages = |n: usize| -> Vec<Typed> {
            (0..n)
                .map(|i| Typed {
                    id: format!("00000000-0000-4000-8000-{i:012}"),
                    at: None,
                    text: "the owner's words".into(),
                })
                .collect()
        };
        let few = reason(&messages(3), "k");
        for m in messages(3) {
            assert!(few.contains(&m.id), "{few}");
        }
        let many = reason(&messages(200), "k");
        assert!(many.len() <= MAX_REASON, "{}", many.len());
        assert!(many.contains("200 messages"), "{many}");
        assert!(many.contains("000000000000 to ") && many.contains("000000000199"));
        assert!(!many.contains("owner's words") && !few.contains("owner's words"));
    }

    #[test]
    fn a_call_with_no_result_has_no_pick() {
        let r = Record::new(&format!("{}\n", ask("c", HEADER, "Which store?")));
        assert!(read(&r.0, "c", 1, |_| Origin::TypedLabel).is_none());
    }
}
