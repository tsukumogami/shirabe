//! What had closed a question before the owner answered it here: another
//! answer of theirs, a close on words they said earlier, a session's own
//! settle, or a close that says nobody waits for it any more.
//!
//! `answer` reads it with the question and prints it as `earlier_close`, with
//! `say`, the sentence for the owner. Nothing here decides whether the new
//! answer is recorded.

use serde_json::{json, Value};

use super::koto::History;
use super::{content, kept, untrusted};

/// The longest answer a sentence names. A longer one is only in `text`.
const NAMED_CHARS: usize = 160;

/// What became of the answer given here, for the end of the sentence.
pub enum Now<'a> {
    /// koto holds it, as this text.
    Recorded(Option<&'a str>),
    /// The earlier answer is this one, so there was nothing to record.
    Stands,
    /// Refused: the question takes no other answer.
    Final,
    /// Refused: the pick is late, or nothing that counts for it shows that a
    /// person was there. The question isn't settled with options of its own, so,
    /// unless its asker withdrew it, a later pick could still change it.
    NotReplaced,
    /// Refused: it can't be shown to be newer than what is there.
    Unclear,
    /// It isn't known here, or something other than the close decided it.
    Unknown,
}

enum Who {
    /// The owner answered.
    Owner,
    /// A session closed it on words the owner had said.
    Quoted,
    /// A session settled it itself.
    Session,
    /// Nobody waits for the answer: the sentence that says why.
    Nobody(&'static str),
}

/// The close in effect when `answer` read the question.
pub struct Earlier {
    kind: String,
    who: Who,
    /// The answer it gave. `None` when there is none, or it has a secret's
    /// shape.
    text: Option<String>,
    by: Value,
    time: Value,
}

impl Earlier {
    /// `None` for an open question.
    pub fn of(h: &History) -> Option<Earlier> {
        let close = h.closing()?;
        let field = |k: &str| close.get(k).and_then(Value::as_str);
        let person = close.pointer("/decider/kind").and_then(Value::as_str) == Some("person");
        // koto prints a kind only for a close that isn't an answer. The
        // asking session's own withdrawal is an answer entry to it.
        let kind = field("kind").unwrap_or(match field("outcome") {
            Some("withdrawn") => "withdrawn",
            Some("settled") if !person => "settled",
            _ => "answer",
        });
        let who = match kind {
            "withdrawn" | "moot" => Who::Nobody(if field("superseded_by").is_some() {
                "Nobody is waiting for this any more: a newer question replaced it."
            } else if field("session") == Some(h.raiser().as_str()) {
                "Nobody is waiting for this any more: the session that asked withdrew it."
            } else {
                "Nobody is waiting for this any more: it was closed as no longer needed."
            }),
            "settled-on-intent" => Who::Quoted,
            _ if person => Who::Owner,
            _ => Who::Session,
        };
        let text = match who {
            Who::Nobody(_) => field("reason").or_else(|| field("text")),
            Who::Quoted => field("words"),
            _ => field("option").or_else(|| field("text")),
        };
        Some(Earlier {
            kind: kind.to_string(),
            who,
            text: text
                .filter(|t| !content::holds_secret(t))
                .map(|t| kept::reply_in(t).unwrap_or(t).to_string()),
            by: close
                .pointer("/decider/kind")
                .or_else(|| close.get("written_by"))
                .cloned()
                .unwrap_or(Value::Null),
            time: close["time"].clone(),
        })
    }

    /// The `earlier_close` field.
    pub fn to_json(&self, now: Now) -> Value {
        json!({
            "kind": self.kind,
            "text": self.text.as_deref().map(untrusted::text),
            "by": self.by,
            "time": self.time,
            "say": self.say(now),
        })
    }

    /// The sentence for the owner. It names no identity, session or command.
    fn say(&self, now: Now) -> String {
        if matches!(now, Now::Stands) {
            return "That's already recorded.".to_string();
        }
        if let (Who::Owner, Now::Recorded(Some(new))) = (&self.who, &now) {
            if self.text.as_deref() == Some(*new) {
                return "You had already given this answer, and it's recorded again.".to_string();
            }
        }
        let named = self.named();
        let had = |before: &str, link: &str, after: &str| match &named {
            Some(x) => format!("{before}{link}{x}{after}"),
            None => format!("{before}{after}"),
        };
        let before = match self.who {
            Who::Owner => had("You had already answered this", " with ", ""),
            Who::Quoted => had(
                "This had been decided in your name",
                " as ",
                ", from something you said earlier",
            ),
            Who::Session => had("A session had already settled this", " as ", ""),
            Who::Nobody(why) => {
                return match now {
                    Now::Recorded(_) => format!("{why} Your answer may change nothing."),
                    Now::Final | Now::NotReplaced | Now::Unclear => {
                        format!("{why} Your answer wasn't recorded.")
                    }
                    Now::Stands | Now::Unknown => why.to_string(),
                }
            }
        };
        match (now, &self.who) {
            (Now::Recorded(_), Who::Owner) => format!("{before}; your new answer replaces it."),
            (Now::Recorded(_), _) => format!("{before}. Your answer now replaces that."),
            (Now::Final, _) => format!(
                "{before}. That can't be changed here, so your new answer wasn't recorded."
            ),
            (Now::NotReplaced, _) => {
                format!("{before}. Your answer wasn't recorded, so that stands.")
            }
            (Now::Unclear, _) => format!(
                "{before}. It isn't clear that your new answer is the later one, so it wasn't recorded."
            ),
            (Now::Stands | Now::Unknown, _) => format!("{before}."),
        }
    }

    /// The answer as a sentence can hold it: one line, not too long, and no
    /// full stop of its own at the end.
    fn named(&self) -> Option<String> {
        let t = self.text.as_deref()?.trim().trim_end_matches('.');
        let fits =
            !t.is_empty() && t.chars().count() <= NAMED_CHARS && !t.chars().any(char::is_control);
        fits.then(|| untrusted::text(t))
    }
}
