//! What a harness record holds after a pick, for `shirabe question answer`
//! run in a later turn than the one the pick was made in, or in the same turn
//! for a pick that doesn't pass as of now (`session::judge_pick`).
//!
//! The pick is still the owner's unless they may have changed their mind, so
//! it stands on its own only when this can place it and show that every later
//! entry is one the owner didn't type. It decides nothing about the owner's
//! words. They go to the agent, which reads them and says whether they touch
//! the question.
//!
//! What each kind of later entry does. The first row that fits decides, and
//! an entry no row fits is a [`Doubt`]:
//!
//! | Entry after the pick | What happens |
//! |---|---|
//! | A line that isn't a JSON object, or is over 16 MiB | doubt: `Record` |
//! | Anything in a subagent's conversation (`isSidechain`) | passes |
//! | An entry with no `type` | doubt: `Record` |
//! | An assistant entry showing the same question again, unless a permission rule stopped the prompt | doubt: `AskedAgain` |
//! | Any other assistant entry | passes |
//! | A compaction's summary | passes; the words the owner gave to focus it are shown |
//! | A tool call turned down with words | shown |
//! | One that says it holds a person's words, and not which | doubt: `Origin` |
//! | This command's own refusal, on a call the owner approved when asked: its standard output whole, its standard error whole or absent, and nothing added | passes |
//! | A tool call the owner approved when asked, with its result: the record doesn't say whether they added words. A result that isn't all text, is too long or has the shape of a secret is left out, and the entry says so | shown |
//! | A call under a standing approval (`user_permanent`), the first one, where the owner gave it, included | passes |
//! | An edit the owner changed before accepting it, or a plan they approved or that carries their feedback | shown |
//! | Text beside a tool's result | shown |
//! | The answers to another prompt: options picked | passes |
//! | The answers to another prompt: words the owner typed instead of or beside a pick, or answers the record doesn't break down | shown |
//! | A row a hook wrote | passes; it never says who started its turn |
//! | A prompt whose labels all say another session, a notice, a scheduled wake-up, the system or an auto-continuation | passes |
//! | A prompt whose labels all say a person | shown |
//! | A prompt with any other label, or labels that disagree | doubt: `Origin` |
//! | Any other tool result, no label | passes |
//! | No label, written by the harness: `isMeta`, `rowSource: harness`, or the interruption marker | passes |
//! | No label, a `/` or `!` command the owner ran, or its output | shown |
//! | No label, anything else | doubt: `Origin` |
//! | A message queued while a turn ran, from a person | shown |
//! | One from another session, a notice, a hook or an auto-continuation | passes |
//! | One with no sender or another | doubt: `Origin` |
//! | `system`/`local_command`: a command and its output | shown |
//! | `system`/`informational` about a hook on the owner's prompt, which can hold a prompt it blocked | shown |
//! | Any other type in [`LISTED`], [`LISTED_SYSTEM`] or [`LISTED_ATTACHMENTS`] | passes |
//! | A type in none of them | shown, with its type |
//!
//! "Shown" means refused until the agent has read it and says so with
//! `--unrelated-through`. A shown entry that isn't all text or has no id is
//! doubt `Unshowable`, one longer than [`MAX_SHOWN`] is doubt `TooLong`, and one
//! with the shape of a secret is doubt `Secret`.
//! No flag gets past a doubt: the owner is asked again, or, for a `late` pick
//! (`session::Verdict`), the pick goes to whoever dispatched the session. A
//! later turn also needs an entry that says who started it: one that opens on
//! a tool result and never says is doubt `Origin`.
//!
//! What the owner typed when they turned down a subagent's tool call isn't
//! here: the harness keeps a subagent's conversation in a file of its own, and
//! nothing in this record says it happened (tsukumogami/shirabe#3214).
//!
//! niwa's ledger isn't asked. A prompt niwa sends is labelled as a person's,
//! and the ledger claims turns by time alone, so it can't show that a message
//! isn't the owner's. Such a prompt is shown, which costs the agent one more
//! call and can't lose the owner's words.
//!
//! The lists are the types counted in 5,071 records written by versions
//! 2.1.263 to 2.1.358 of the harness. A `queue-operation` passes although it
//! may hold a message the owner has queued: it doesn't say who sent it, and
//! the message shows here once it is delivered (tsukumogami/shirabe#3214).

use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::{BufRead, BufReader, Read};
use std::path::Path;

use serde_json::{json, Value};

use super::{content, koto, CauseKind, Failure};
use crate::question_guard::{
    parse_timestamp, NOT_TYPED_ORIGIN_KINDS, NOT_TYPED_TURN_ORIGINS, QUESTION_TOOL,
    TYPED_PROMPT_SOURCES,
};

/// The tool that puts a plan to the owner.
const PLAN_TOOL: &str = "ExitPlanMode";

/// The longest record line read (koto's own bound).
const MAX_LINE: u64 = 16 << 20;

/// The most bytes of messages one refusal prints, as JSON. The harness cuts
/// the middle out of a failed command's output past 10,000 characters, and a
/// message cut that way would be passed without being read. What is left has
/// to hold the refusal's own text, printed on both streams.
const MAX_SHOWN: usize = 6000;

/// Entry types that hold nothing the owner says to the session.
const LISTED: [&str; 30] = [
    "agent-name",
    "agent-setting",
    "ai-title",
    "api-request",
    "api-request-blob",
    "api-request-route",
    "api-request-shape",
    "artifact-autoreact-ledger",
    "artifact-comment-monitor",
    "atis-latch",
    "bridge-session",
    "call-started",
    "cost-state",
    "custom-title",
    "data-flow-incomplete",
    "data-flow-records",
    "derived-from",
    "file-history-delta",
    "file-history-snapshot",
    "frame-link",
    "history-suppression",
    "last-prompt",
    "mode",
    "permission-mode",
    "pr-link",
    "queue-operation",
    "relocated",
    "session-owner",
    "tools-used",
    "worktree-state",
];

/// The same for a `system` entry's `subtype`.
const LISTED_SYSTEM: [&str; 8] = [
    "away_summary",
    "bridge_status",
    "compact_boundary",
    "informational",
    "model_refusal_no_fallback",
    "scheduled_task_fire",
    "stop_hook_summary",
    "turn_duration",
];

/// The same for an `attachment` entry's own `type`. A file or a skill the
/// owner named comes with the message that names it.
const LISTED_ATTACHMENTS: [&str; 46] = [
    "agent_listing_delta",
    "already_read_file",
    "auto_mode",
    "bash_output_audience_note",
    "batching_reminder_sent",
    "budget_usd",
    "command_permissions",
    "compact_file_reference",
    "credential_org",
    "critical_system_reminder",
    "date",
    "deferred_tools_delta",
    "deferred_tools_record",
    "directory",
    "edited_text_file",
    "environment",
    "file",
    "goal_status",
    "hook_additional_context",
    "hook_blocking_error",
    "hook_cancelled",
    "hook_non_blocking_error",
    "hook_permission_decision",
    "hook_success",
    "hook_system_message",
    "instructions",
    "invoked_skills",
    "mcp_instructions_delta",
    "model",
    "nested_memory",
    "peer_mention",
    "plan_mode",
    "prompt_snapshot",
    "read_truncation_notice",
    "remote_session_change",
    "sandbox_instructions",
    "session_context",
    "session_cron_carry",
    "silent_turn_reminder",
    "skill_listing",
    "skill_mention",
    "task_reminder",
    "task_status",
    "thinking_drop",
    "total_tokens_reminder",
    "workflow_size_guideline_change",
];

/// What the harness writes, with no label, when the owner stops a turn.
const INTERRUPTED: [&str; 2] = [
    "[Request interrupted by user]",
    "[Request interrupted by user for tool use]",
];

/// How a row for a `/` or `!` command the owner ran, or its output, starts.
const COMMAND_TAGS: [&str; 7] = [
    "<bash-input>",
    "<bash-stdout>",
    "<bash-stderr>",
    "<command-name>",
    "<command-message>",
    "<local-command-stdout>",
    "<local-command-stderr>",
];

/// Something in the record after the pick that the agent has to read: a
/// message the owner typed, or an entry of a type this doesn't know.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Typed {
    /// The record's own id for the entry (`uuid`), or its place in the record
    /// for an unlisted entry that has none.
    pub id: String,
    /// The entry's type, when it is one this doesn't know.
    pub kind: Option<String>,
    /// When it was typed, as the record writes it.
    pub at: Option<String>,
    pub text: String,
}

impl Typed {
    fn json(&self) -> Value {
        let mut v = json!({"id": self.id, "at": self.at, "text": self.text});
        if let Some(k) = &self.kind {
            v["type"] = json!(k);
        }
        v
    }

    /// The bytes it takes in a refusal, with the comma after it.
    fn size(&self) -> usize {
        self.json().to_string().len() + 1
    }
}

/// What a session does with a `late` pick (`session::Verdict`) that isn't
/// recorded. It follows other words in a sentence. `Failure::mind_a_secret`
/// goes by its "word for word".
pub const BRING_PICK: &str = "the person that their pick isn't recorded and, in this same turn, bring their pick, word for word, to whoever dispatched this session; if nobody did, repeat the pick in your reply. Don't put the question to them again";

/// Why a pick from an earlier turn, or a `late` one (`session::Verdict`),
/// can't be recorded, whatever the owner typed since.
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
    /// A later message is longer than one refusal can print, so the harness
    /// would cut it.
    TooLong,
    /// The record after the pick can't be read: `Unread` when a read failed
    /// or its last line is still being written, `Refused` when a whole line
    /// there is one no read can take.
    Record(CauseKind),
    /// The record doesn't say which turn the pick was made in, or can't be
    /// read as far as the pick.
    Place,
}

impl Doubt {
    /// The refusal for a pick this doubt keeps from being recorded. It never
    /// says what a later message held. It says that the question stays open
    /// also where koto reads it as closed and names nothing that closed it
    /// (tsukumogami/shirabe#3750).
    pub fn refusal(self, identity: &str) -> Failure {
        self.refused(identity, None)
    }

    /// [`Doubt::refusal`] for a `late` pick (`session::Verdict`): it says whom
    /// to bring the pick to and doesn't put the question to the person again.
    /// `open` is whether koto reads the question as open.
    pub fn late_refusal(self, identity: &str, open: bool) -> Failure {
        self.refused(identity, Some(open))
    }

    /// `late_open` is `open` for a `late` pick, and `None` for any other.
    fn refused(self, identity: &str, late_open: Option<bool>) -> Failure {
        let kind = match self {
            Doubt::Record(kind) => kind,
            // It covers both a record that doesn't say and one that can't be
            // read as far as the pick.
            Doubt::Place => CauseKind::Unclear,
            Doubt::AskedAgain
            | Doubt::Secret
            | Doubt::Origin
            | Doubt::Unshowable
            | Doubt::TooLong => CauseKind::Refused,
        };
        self.message(identity, late_open).cause_kind(kind)
    }

    fn message(self, identity: &str, late_open: Option<bool>) -> Failure {
        let late = late_open.is_some();
        let stands = if late_open == Some(false) {
            "the question was closed already"
        } else {
            "the question stays open"
        };
        let why = match self {
            Doubt::AskedAgain if late => return Failure::refused(
                "turn",
                format!("a later prompt put {identity} to the owner again, so this earlier pick is not recorded; nothing was written. Record what they answered in the later prompt. If they gave no answer there, tell the person that their earlier pick isn't recorded and, in this same turn, bring it, word for word, to whoever dispatched this session; if nobody did, repeat it in your reply. Don't put the question to them again"),
            ),
            Doubt::AskedAgain => return Failure::refused(
                "turn",
                format!("a later prompt put {identity} to the owner again, so this earlier pick is not recorded; nothing was written. Record what they answered in the later prompt; if they gave no answer there, put the question to them again"),
            ),
            Doubt::Place => return Failure::refused(
                "turn",
                format!("this session's record doesn't say which turn the pick for {identity} was made in, so what came after it can't be told. The pick is not recorded, no flag changes that, and the question stays open: put it to the owner again"),
            ),
            Doubt::Secret => "a message the owner has typed since has the shape of a secret, so it is neither shown nor stored and nobody can say it leaves the pick standing",
            Doubt::Origin => "this session's record doesn't say who started a later turn or sent a later message, so whether the owner has typed something since can't be told",
            Doubt::Unshowable => "a message the owner has typed since can't be shown in full here (it holds something other than text, or has no id), so nobody can say it leaves the pick standing",
            Doubt::TooLong => "a message the owner has typed since, or may have, is too long to be printed here whole, so nobody can say it leaves the pick standing",
            Doubt::Record(CauseKind::Refused) => "this session's record can't be read after the pick, so whether the owner has typed something since can't be told",
            Doubt::Record(_) => return Failure::refused(
                "turn",
                format!(
                    "{}the prompt for {identity} was answered earlier, and this session's record couldn't be read after the pick just now, so whether the owner has typed something since can't be told. The pick is not recorded and {stands}{}",
                    if late { super::session::RUN_AGAIN } else { "" },
                    if late {
                        format!(". If it's refused again, tell {BRING_PICK}")
                    } else {
                        ": run the same command again, and put the question to the owner again if it is refused this way each time".to_string()
                    }
                ),
            )
            .with("identity", json!(identity)),
        };
        let next = if late {
            format!(". Tell {BRING_PICK}")
        } else {
            ": put it to the owner again".to_string()
        };
        Failure::refused(
            "turn",
            format!("the prompt for {identity} was answered earlier, and {why}. The pick is not recorded, no flag changes that, and {stands}{next}"),
        )
    }
}

/// The messages one refusal prints, and how many come after them: those past
/// the one `through` names (the --unrelated-through given), oldest first, as
/// many as fit whole in [`MAX_SHOWN`]. Each fits alone, or it would be a
/// [`Doubt`].
pub fn page<'a>(since: &'a [Typed], through: Option<&str>) -> (&'a [Typed], usize) {
    let judged = since
        .iter()
        .position(|m| Some(m.id.as_str()) == through)
        .map_or(0, |i| i + 1);
    let new = &since[judged..];
    let mut size = 0;
    let fit = new
        .iter()
        .take_while(|m| {
            size += m.size();
            size <= MAX_SHOWN
        })
        .count();
    // Never none while there are some, which would read as nothing typed.
    let fit = fit.max(1).min(new.len());
    (&new[..fit], new.len() - fit)
}

/// The refusal for a pick the owner typed something after: the messages
/// `shown`, how many are `left` to print, and the two ways on. `again` says
/// the agent already read some. `retry` is the command that names the last
/// message shown, with the seconds to `allow` it.
pub fn typed_since(
    identity: &str,
    shown: &[Typed],
    left: usize,
    again: bool,
    retry: &str,
    allow: u64,
) -> Failure {
    let next = "put the question to the owner again";
    since_refusal(identity, shown, left, again, (retry, allow), next)
}

/// [`typed_since`] for a `late` pick (`session::Verdict`): when a message
/// touches the question, the pick goes to whoever dispatched the session, with
/// what the person typed.
pub fn typed_since_late(
    identity: &str,
    shown: &[Typed],
    left: usize,
    again: bool,
    retry: &str,
    allow: u64,
) -> Failure {
    let next = "tell the person that their pick isn't recorded and, in this same turn, bring their pick and what they typed since, word for word, to whoever dispatched this session; if nobody did, repeat both in your reply. Don't put the question to them again";
    since_refusal(identity, shown, left, again, (retry, allow), next)
}

/// The refusal of [`typed_since`], with `next` as the way on when a message
/// touches the question.
fn since_refusal(
    identity: &str,
    shown: &[Typed],
    left: usize,
    again: bool,
    (retry, allow): (&str, u64),
    next: &str,
) -> Failure {
    let unlisted = if shown.iter().any(|m| m.kind.is_some()) {
        " An entry with a `type` is one this command doesn't know, so it may or may not be something the owner said: read its text the same way."
    } else {
        ""
    };
    let rest = if left > 0 {
        format!(" {left} more didn't fit here: that run records nothing yet and prints the next of them.")
    } else {
        String::new()
    };
    let more = if again { " more" } else { "" };
    let messages: Vec<Value> = shown.iter().map(Typed::json).collect();
    Failure::refused(
        "turn",
        format!("the prompt for {identity} was answered earlier, and the record holds{more} since that the owner typed or may have, so nothing was recorded yet. Read every message in typed_since.{unlisted} If none has anything to do with the question, run `{retry}`, from the same harness session, allowing it {allow} seconds.{rest} If one touches it or leaves any doubt, don't: {next}"),
    )
    .with("identity", json!(identity))
    .with("typed_since", json!(messages))
    .with("typed_since_left", json!(left))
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
        "Picked earlier. What the owner typed since, or may have, was read as unrelated: {}. {place}",
        ids.join(", ")
    );
    if all.len() <= MAX_REASON {
        return all;
    }
    format!(
        "Picked earlier. The {} messages the owner typed since, or may have, {} to {}, were read as unrelated. {place} The full list of ids is there too.",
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
    let messages: Vec<Value> = since.iter().map(Typed::json).collect();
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
            // What stopped, without koto's advice for a stopped write, which
            // would have this command run again: the pick is recorded.
            "message": format!("the owner's pick is recorded, but koto didn't confirm keeping what they typed since beside it: {}", r.stopped.as_ref().unwrap_or(&r.error)),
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
    /// When the prompt it was made in was put to the owner, in the same unit.
    pub asked_at: Option<i64>,
    /// Where the first entry holding the prompt's call starts, so the turn can
    /// be read as it stood when the prompt was opened, and that entry's time.
    /// `None` when no entry of the turn stands before it: the turn began while
    /// the prompt was open, so it says nothing about who was there then.
    pub opened: Option<(u64, Option<i64>)>,
    /// Whether the record holds anything past the turn the pick was made in,
    /// or a line there it can't read or place. False only when the pick's own
    /// turn is still the latest and the record could be read to its end. What
    /// came after the pick is then judged only for a pick that doesn't pass as
    /// of now, except that the question put again always counts.
    pub ended: bool,
    /// What came since that the agent has to read, in record order.
    pub since: Result<Vec<Typed>, Doubt>,
}

impl Pick {
    fn unplaced(end: u64, at: Option<i64>) -> Pick {
        Pick {
            turn: String::new(),
            end,
            at,
            asked_at: None,
            opened: None,
            ended: true,
            since: Err(Doubt::Place),
        }
    }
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
    id: Option<String>,
    kind: Option<String>,
    at: Option<String>,
    text: Option<String>,
}

impl Message {
    fn of(e: &Value, words: Option<&Value>) -> Message {
        let field = |k: &str| e.get(k).and_then(Value::as_str).map(str::to_string);
        Message {
            id: field("uuid").filter(|s| flag_safe(s)),
            kind: None,
            at: field("timestamp"),
            text: words.and_then(whole_text),
        }
    }

    /// An entry of a type no list holds, `kind`, that starts at byte `from`
    /// of the record: every string in it but the ones that only place it.
    fn unlisted(e: &Value, kind: String, from: u64) -> Message {
        let mut m = Message::of(e, None);
        m.id = m.id.or_else(|| Some(format!("entry-{from}")));
        m.kind = Some(kind);
        let mut text = Vec::new();
        for (k, v) in e.as_object().into_iter().flatten() {
            if !ENVELOPE.contains(&k.as_str()) {
                strings(v, &mut text);
            }
        }
        m.text = Some(text.join("\n"));
        m
    }
}

/// Stands for a tool's result this can't print.
const NOT_SHOWN: &str = "(some or all of the result isn't shown here: it isn't text, is too long or has the shape of a secret. Look at it in this conversation, where the call ran. If you can't, count that as a doubt)";

/// The fields that only place an entry in the record.
const ENVELOPE: [&str; 14] = [
    "type",
    "subtype",
    "uuid",
    "parentUuid",
    "logicalParentUuid",
    "sessionId",
    "session_id",
    "timestamp",
    "version",
    "cwd",
    "gitBranch",
    "userType",
    "entrypoint",
    "slug",
];

/// Every string in `v`, in order, the names of an object's fields left out.
fn strings<'a>(v: &'a Value, out: &mut Vec<&'a str>) {
    match v {
        Value::String(s) => out.push(s),
        Value::Array(a) => a.iter().for_each(|v| strings(v, out)),
        Value::Object(o) => o.values().for_each(|v| strings(v, out)),
        _ => {}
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

/// One later turn.
struct Later {
    turn: String,
    /// An entry says who started it.
    placed: bool,
}

/// What the pass has seen after the pick.
#[derive(Default)]
struct Since {
    messages: Vec<Message>,
    turns: Vec<Later>,
    /// The later calls that put the same question.
    asked_again: Vec<String>,
    unplaced: bool,
    /// An entry that may have started a turn, whatever turn it names. A
    /// session continued as a copy gives its earlier entries the id of the
    /// prompt that opened the copy, so a pick can share its id with a later
    /// turn (docs/spikes/SPIKE-question-guard-turn-origin.md).
    prompted: bool,
}

/// A tool call that puts a prompt to the owner.
enum Call {
    /// The questions it asked.
    Question(Vec<Value>),
    Plan,
}

/// What one user entry is, by the table at the top.
enum Row {
    Passes,
    Shown,
    /// Part of a turn some other entry started.
    Result,
    Typed,
    Doubtful,
}

/// Whether an origin's `kind` names a sender that isn't a person.
fn program_kind(kind: &str) -> bool {
    NOT_TYPED_ORIGIN_KINDS.contains(&kind) || kind == "auto-continuation"
}

/// Whether `answer` is options of `labels` and nothing else: one of them, or
/// several, which the harness joins with a comma.
fn picks(answer: &str, labels: &[&str]) -> bool {
    labels.iter().any(|l| {
        answer.strip_prefix(l).is_some_and(|rest| {
            rest.is_empty()
                || rest
                    .strip_prefix(", ")
                    .is_some_and(|rest| picks(rest, labels))
        })
    })
}

/// Whether a tool's result is the refusal `typed_since` makes and nothing
/// else. Where the owner approves each run of this command, every refusal
/// would otherwise be a new entry to read, and no retry could ever pass.
///
/// The harness joins a failed command's two streams under an `Exit code`
/// line. The refusal is on both: its message on standard error, and the JSON
/// that holds the same message on standard output.
fn own_refusal(text: &str) -> bool {
    let mut lines: Vec<&str> = text.lines().filter(|l| !l.trim().is_empty()).collect();
    let status = lines.first().and_then(|l| l.strip_prefix("Exit code "));
    if status.is_some_and(|n| n.bytes().all(|b| b.is_ascii_digit())) {
        lines.remove(0);
    }
    let said = lines
        .iter()
        .position(|l| l.starts_with(SAID))
        .map(|i| lines.remove(i));
    let Ok(v) = serde_json::from_str::<Value>(&lines.join("\n")) else {
        return false;
    };
    let message = v.pointer("/error/message").and_then(Value::as_str);
    v.pointer("/error/typed_since").is_some()
        && said.is_none_or(|l| l.strip_prefix(SAID) == message)
}

/// How this command starts a refusal on standard error.
const SAID: &str = "shirabe question answer: ";

/// The words the owner typed into a question prompt, from its `result`:
/// answers that aren't options `asked` offered, notes beside a pick, and
/// anything else the result holds. `None` when it doesn't break the answers
/// down.
fn answer_words(result: &Value, asked: &[Value]) -> Option<Vec<String>> {
    let answers = result.get("answers")?.as_object()?;
    let mut words = Vec::new();
    for (question, answer) in answers {
        let labels: Vec<&str> = asked
            .iter()
            .filter(|q| is(q, "question", question))
            .filter_map(|q| q.get("options").and_then(Value::as_array))
            .flatten()
            .filter_map(|o| o.get("label").and_then(Value::as_str))
            .collect();
        let said = answer.as_str();
        if !said.is_some_and(|a| a.is_empty() || picks(a, &labels)) {
            let said = said.map_or_else(|| answer.to_string(), str::to_string);
            words.push(format!("To \"{question}\": {said}"));
        }
    }
    for (k, v) in result.as_object()? {
        let mut said = Vec::new();
        match (k.as_str(), v) {
            ("questions" | "answers", _) => {}
            ("annotations", Value::Object(notes)) => {
                for note in notes.values() {
                    match note {
                        // A preview is the option's own text.
                        Value::Object(n) => n
                            .iter()
                            .filter(|(k, _)| *k != "preview")
                            .for_each(|(_, v)| strings(v, &mut said)),
                        v => strings(v, &mut said),
                    }
                }
            }
            _ => strings(v, &mut said),
        }
        let said = said.join("\n");
        if !said.trim().is_empty() {
            words.push(format!("Beside the answers: {said}"));
        }
    }
    Some(words)
}

fn row(e: &Value) -> Row {
    if hook_row(e) {
        return Row::Passes;
    }
    if labelled(e) {
        // Every label there is has to agree: the guard takes one as enough,
        // which is safe only where it denies.
        let turn = e.get("turnOrigin").filter(|v| !v.is_null());
        let origin = e.get("origin").filter(|v| !v.is_null());
        let source = e.get("promptSource").filter(|v| !v.is_null());
        let kind = |o: &Value| o.get("kind").and_then(Value::as_str).map(str::to_string);
        let person = turn.is_none_or(|t| t.as_str() == Some("human"))
            && origin.is_none_or(|o| kind(o).as_deref() == Some("human"))
            // The desktop app sends what a person types there as `sdk`.
            && source.is_none_or(|s| typed_source(s) || s.as_str() == Some("sdk"))
            && e.get("isMeta") != Some(&Value::Bool(true));
        let program = turn.is_none_or(|t| {
            t.as_str()
                .is_some_and(|t| NOT_TYPED_TURN_ORIGINS.contains(&t) || t == "auto_continuation")
        }) && origin.is_none_or(|o| kind(o).is_some_and(|k| program_kind(&k)))
            && !source.is_some_and(typed_source);
        return match (person, program) {
            (true, _) => Row::Typed,
            (_, true) => Row::Passes,
            _ => Row::Doubtful,
        };
    }
    let items = parts(e);
    if items.iter().any(|p| is(p, "type", "tool_result")) {
        return Row::Result;
    }
    let text = e.pointer("/message/content").and_then(whole_text);
    let text = text.as_deref().unwrap_or_default();
    if e.get("isMeta") == Some(&Value::Bool(true))
        || is(e, "rowSource", "harness")
        || INTERRUPTED.contains(&text)
    {
        Row::Passes
    } else if is(e, "rowSource", "local") || COMMAND_TAGS.iter().any(|t| text.starts_with(t)) {
        Row::Shown
    } else {
        Row::Doubtful
    }
}

impl Since {
    fn turn(&mut self, id: &str) -> &mut Later {
        let i = match self.turns.iter().position(|t| t.turn == id) {
            Some(i) => i,
            None => {
                self.turns.push(Later {
                    turn: id.to_string(),
                    placed: false,
                });
                self.turns.len() - 1
            }
        };
        &mut self.turns[i]
    }

    /// Adds what the agent has to read. One entry is one message, whatever
    /// parts of it hold words, since the flag names an entry.
    fn show(&mut self, m: Message) {
        match self.messages.last_mut() {
            Some(last) if last.id.is_some() && last.id == m.id => {
                last.text = last
                    .text
                    .take()
                    .zip(m.text)
                    .map(|(a, b)| format!("{a}\n{b}"));
            }
            _ => self.messages.push(m),
        }
    }

    fn user_entry(&mut self, e: &Value) {
        let turn = turn_of(e);
        self.refusal_words(e);
        // A plan the owner approved, and what they wrote with it.
        let mut plan = Vec::new();
        for k in ["planContent", "planFeedback"] {
            strings(&e[k], &mut plan);
        }
        if !plan.is_empty() {
            self.show(Message::of(e, Some(&json!(plan.join("\n")))));
        }
        let row = row(e);
        self.prompted |= labelled(e) || matches!(row, Row::Doubtful);
        match row {
            Row::Passes | Row::Result => {}
            Row::Shown | Row::Typed => self.show(Message::of(e, e.pointer("/message/content"))),
            Row::Doubtful => self.unplaced = true,
        }
        if let Some(t) = turn {
            // An unlabelled row says who started a turn only when it opens it,
            // and a hook's never does.
            let says = !self.turns.iter().any(|l| l.turn == t) || labelled(e);
            let t = self.turn(t);
            t.placed |= says && !matches!(row, Row::Result) && !hook_row(e);
        }
    }

    /// What the owner typed when they turned down a tool call. The harness
    /// records it with the call's result, which carries no label. The words
    /// are the owner's whoever started the turn.
    fn refusal_words(&mut self, e: &Value) {
        let words = e.get("userFeedback").filter(|w| !w.is_null());
        match words.filter(|w| w.as_str().is_none_or(|s| !s.trim().is_empty())) {
            Some(words) => self.show(Message::of(e, Some(words))),
            None => self.unplaced |= e.get("holdsPersonsWords") == Some(&Value::Bool(true)),
        }
    }

    /// Any entry but a user's or the assistant's, which starts at byte `from`
    /// of the record.
    fn other_entry(&mut self, e: &Value, kind: &str, from: u64) {
        let sub = |path: &str| e.pointer(path).and_then(Value::as_str).unwrap_or_default();
        let (sub, listed) = match kind {
            "attachment" => match sub("/attachment/type") {
                "queued_command" => return self.queued(e),
                t => (t, LISTED_ATTACHMENTS.contains(&t)),
            },
            "system" => match sub("/subtype") {
                "local_command" => return self.show(Message::of(e, e.get("content"))),
                "informational" if sub("/content").contains("UserPrompt") => {
                    return self.show(Message::of(e, e.get("content")))
                }
                t => (t, LISTED_SYSTEM.contains(&t)),
            },
            t => ("", LISTED.contains(&t)),
        };
        if !listed {
            let kind = format!("{kind} {sub}").trim_end().to_string();
            self.show(Message::unlisted(e, kind, from));
        }
    }

    /// What the owner may have typed into a prompt that `e` holds the result
    /// of: another question's, a permission prompt or a plan's. `calls` is
    /// what the question and plan prompts were.
    fn replies(&mut self, e: &Value, calls: &HashMap<String, Call>) {
        let results = |p: &&Value| is(p, "type", "tool_result");
        if !parts(e).iter().any(|p| results(&p)) {
            return;
        }
        let beside: Vec<Value> = parts(e).iter().filter(|p| !results(p)).cloned().collect();
        if !beside.is_empty() {
            self.show(Message::of(e, Some(&json!(beside))));
        }
        for p in parts(e).iter().filter(results) {
            let id = p
                .get("tool_use_id")
                .and_then(Value::as_str)
                .unwrap_or_default();
            let asked = match calls.get(id) {
                Some(Call::Question(asked)) => asked.as_slice(),
                // A prompt the record lost: nothing says what was offered.
                None if e.pointer("/toolUseResult/answers").is_some() => &[],
                plan => {
                    self.approval(e, p, plan.is_some());
                    continue;
                }
            };
            if p.get("is_error") == Some(&Value::Bool(true)) {
                // No answer. What they typed turning it down is read apart,
                // and a prompt a permission rule stopped was never shown.
                if is(e, "toolDenialKind", "permission-rule") {
                    self.asked_again.retain(|c| c != id);
                }
                continue;
            }
            match answer_words(&e["toolUseResult"], asked) {
                Some(words) if words.is_empty() => {}
                Some(words) => self.show(Message::of(e, Some(&json!(words.join("\n"))))),
                None => self.show(Message::of(e, p.get("content"))),
            }
        }
    }

    /// The result `p` of a tool call, when the owner decided on the call and
    /// may have typed words with that or changed what it did. The harness
    /// has them approve with words, and doesn't say in the record whether
    /// they did.
    fn approval(&mut self, e: &Value, p: &Value, plan: bool) {
        let modified = e.pointer("/toolUseResult/userModified") == Some(&Value::Bool(true));
        let decided = |k: &str, want: &str| is(&e["permissionDecision"], k, want);
        let refused = p.get("is_error") == Some(&Value::Bool(true));
        // `user_permanent` is also every later call a standing approval lets
        // through, which nobody was asked about.
        let approved = decided("source", "user_temporary") && decided("decision", "accept");
        if !(approved || modified || (plan && !refused)) {
            return;
        }
        const ASKED: &str = "The owner approved this tool call, perhaps with words or changes of their own. Its result:";
        let content = p.get("content").filter(|c| !c.is_null());
        let whole = content.and_then(whole_text);
        if !modified && whole.as_deref().is_some_and(own_refusal) {
            return;
        }
        // Words the owner changed or wrote themselves are shown whole or not
        // at all.
        if modified || plan {
            let mut text = vec![ASKED];
            match (&whole, content) {
                (Some(t), _) => text.push(t),
                (None, Some(Value::Array(a))) if !a.is_empty() => {
                    return self.show(Message::of(e, None));
                }
                _ => text.push("(none)"),
            }
            if modified {
                strings(&e["toolUseResult"], &mut text);
            }
            return self.show(Message::of(e, Some(&json!(text.join("\n")))));
        }
        // The result itself is in the agent's own conversation, so what can't
        // be printed here is named, and the agent can look at it there.
        let result = match (whole, content) {
            (Some(t), _) => t,
            (None, Some(Value::Array(a))) if !a.is_empty() => {
                let texts = a.iter().filter_map(|p| p.get("text")?.as_str());
                texts.chain([NOT_SHOWN]).collect::<Vec<_>>().join("\n")
            }
            _ => "(none)".to_string(),
        };
        let fits = json!(result).to_string().len() <= MAX_SHOWN / 2;
        let result = match fits && !content::holds_secret(&result) {
            true => result.as_str(),
            false => NOT_SHOWN,
        };
        self.show(Message::of(e, Some(&json!(format!("{ASKED}\n{result}")))));
    }

    /// A message sent while a turn ran: it starts no turn of its own.
    fn queued(&mut self, e: &Value) {
        let a = &e["attachment"];
        if hook_row(e) || hook_row(a) {
            return;
        }
        let origin = a.get("origin").filter(|o| !o.is_null());
        let kind = origin.and_then(|o| o.get("kind")).and_then(Value::as_str);
        let meta = [e, a]
            .iter()
            .any(|v| v.get("isMeta") == Some(&Value::Bool(true)));
        match kind {
            Some("human") if !meta => self.show(Message::of(e, a.get("prompt"))),
            Some(k) if program_kind(k) => {}
            None if origin.is_none() && is(a, "commandMode", "task-notification") => {}
            _ => self.unplaced = true,
        }
    }

    fn settle(mut self, pick_turn: &str) -> Result<Vec<Typed>, Doubt> {
        self.unplaced |= self.turns.iter().any(|t| t.turn != pick_turn && !t.placed);
        if !self.asked_again.is_empty() {
            return Err(Doubt::AskedAgain);
        }
        let shown = |m: &Message| {
            m.text
                .iter()
                .chain(&m.kind)
                .any(|t| content::holds_secret(t))
        };
        if self.messages.iter().any(shown) {
            return Err(Doubt::Secret);
        }
        if self.unplaced {
            return Err(Doubt::Origin);
        }
        let messages = self
            .messages
            .into_iter()
            .map(|m| {
                Some(Typed {
                    id: m.id?,
                    kind: m.kind,
                    at: m.at,
                    text: m.text?,
                })
            })
            .collect::<Option<Vec<Typed>>>()
            .ok_or(Doubt::Unshowable)?;
        if messages.iter().any(|m| m.size() > MAX_SHOWN) {
            return Err(Doubt::TooLong);
        }
        Ok(messages)
    }
}

/// Whether a `promptSource` says a person entered the text.
fn typed_source(s: &Value) -> bool {
    s.as_str()
        .is_some_and(|s| TYPED_PROMPT_SOURCES.contains(&s))
}

/// Whether `e` carries the harness's own word on who sent it.
fn labelled(e: &Value) -> bool {
    let has = |k: &str| e.get(k).is_some_and(|v| !v.is_null());
    !hook_row(e)
        && (has("turnOrigin") || has("origin") || e.get("promptSource").is_some_and(typed_source))
}

/// Whether `e` is a row a hook wrote.
fn hook_row(e: &Value) -> bool {
    is(e, "rowSource", "hook") || e.get("hookText") == Some(&Value::Bool(true))
}

/// The turn a user entry belongs to, as the guard reads it.
fn turn_of(e: &Value) -> Option<&str> {
    e.get("turnPromptId")
        .and_then(Value::as_str)
        .or_else(|| e.get("promptId").and_then(Value::as_str))
        .filter(|p| !p.is_empty())
}

/// When the harness wrote an entry, in milliseconds since the epoch.
fn time_of(e: &Value) -> Option<i64> {
    e.get("timestamp")
        .and_then(Value::as_str)
        .and_then(parse_timestamp)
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
/// conversation. A line that isn't JSON counts only from the call on; one past
/// the bound, or a failed read, counts anywhere.
/// A pick the record can't place has an empty `turn` and doubt `Place`.
pub fn read(path: &Path, call: &str, position: usize) -> Option<Pick> {
    look(path, call, position).0
}

/// [`read`], and whether the record could be opened and read: when it
/// couldn't, another read may find what this one didn't.
pub fn look(path: &Path, call: &str, position: usize) -> (Option<Pick>, bool) {
    let Ok(file) = File::open(path) else {
        return (None, false);
    };
    let mut reader = BufReader::with_capacity(1 << 16, file);
    let mut failed = false;
    // A line that ends is never written again, so what it holds stays.
    let bad = |line: &[u8]| {
        Some(if line.ends_with(b"\n") {
            CauseKind::Refused
        } else {
            CauseKind::Unread
        })
    };
    let mut line = Vec::new();
    let mut end = 0u64;
    let mut called = false;
    let mut asked: Option<Asked> = None;
    let mut asked_at = None;
    let mut opened = (0, None);
    // The turns with an entry before the prompt's call.
    let mut begun: HashSet<String> = HashSet::new();
    // The pick's turn, the offset past it and its time.
    let mut pick: Option<(String, u64, Option<i64>)> = None;
    let mut since = Since::default();
    // The calls seen that put a prompt to the owner.
    let mut calls: HashMap<String, Call> = HashMap::new();
    let unread = loop {
        line.clear();
        let n = match (&mut reader)
            .take(MAX_LINE + 1)
            .read_until(b'\n', &mut line)
        {
            Ok(0) => break None,
            Ok(n) if n as u64 <= MAX_LINE => n,
            Ok(_) => break Some(CauseKind::Refused),
            Err(_) => {
                failed = true;
                break Some(CauseKind::Unread);
            }
        };
        let from = end;
        end += n as u64;
        let e = match serde_json::from_slice::<Value>(&line) {
            Ok(e) if e.is_object() || !called => e,
            Ok(_) => break bad(&line),
            Err(_) if !called || line.trim_ascii().is_empty() => continue,
            Err(_) => break bad(&line),
        };
        if e.get("isSidechain") == Some(&Value::Bool(true)) {
            continue;
        }
        match e.get("type").and_then(Value::as_str) {
            Some("assistant") => {
                for p in parts(&e) {
                    if !is(p, "type", "tool_use") {
                        continue;
                    }
                    let id = p.get("id").and_then(Value::as_str).unwrap_or_default();
                    if is(p, "name", PLAN_TOOL) {
                        calls.insert(id.to_string(), Call::Plan);
                    }
                    if !is(p, "name", QUESTION_TOOL) {
                        continue;
                    }
                    let shown = p
                        .pointer("/input/questions")
                        .and_then(Value::as_array)
                        .map_or(&[][..], Vec::as_slice);
                    calls.insert(id.to_string(), Call::Question(shown.to_vec()));
                    if id == call {
                        asked_at = time_of(&e);
                        if !called {
                            opened = (from, asked_at);
                        }
                        called = true;
                        asked = position
                            .checked_sub(1)
                            .and_then(|i| shown.get(i))
                            .map(Asked::of);
                    } else if asked
                        .as_ref()
                        .is_some_and(|a| shown.iter().any(|q| a.same(&Asked::of(q))))
                    {
                        since.asked_again.push(id.to_string());
                    }
                }
            }
            Some("user") if e.get("isCompactSummary") != Some(&Value::Bool(true)) => {
                if pick.is_some() {
                    since.replies(&e, &calls);
                    since.user_entry(&e);
                } else if !called {
                    if let Some(turn) = turn_of(&e).filter(|t| !begun.contains(*t)) {
                        begun.insert(turn.to_string());
                    }
                } else if parts(&e)
                    .iter()
                    .any(|p| is(p, "type", "tool_result") && is(p, "tool_use_id", call))
                {
                    let turn = turn_of(&e).unwrap_or_default().to_string();
                    pick = Some((turn, end, time_of(&e)));
                }
            }
            None if pick.is_none() => {}
            Some("user") => {
                let focus = e.pointer("/summarizeMetadata/userContext");
                if let Some(words) = focus.filter(|w| pick.is_some() && !w.is_null()) {
                    since.show(Message::of(&e, Some(words)));
                }
            }
            Some(t) if pick.is_some() => since.other_entry(&e, t, from),
            Some(_) => {}
            None => break bad(&line),
        }
    };
    let (turn, end, at) = match pick {
        Some(p) if !p.0.is_empty() => p,
        // Placed nowhere: read past, but in no turn, or not reached.
        Some((_, end, at)) => return (Some(Pick::unplaced(end, at)), !failed),
        None if unread.is_some() => return (Some(Pick::unplaced(end, None)), !failed),
        None => return (None, !failed),
    };
    let ended = unread.is_some() || since.prompted || since.turns.iter().any(|t| t.turn != turn);
    let pick = Pick {
        end,
        at,
        asked_at,
        opened: begun.contains(&turn).then_some(opened),
        ended,
        since: match unread {
            Some(kind) => Err(Doubt::Record(kind)),
            None => since.settle(&turn),
        },
        turn,
    };
    (Some(pick), !failed)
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

    // The entries below have the fields the harness writes, read off this
    // project's own session records (their names only): a tool's result names
    // its turn as `promptId` alone, and a prompt names it as both. A few
    // fields were in none of those records, and a comment says so where they
    // are used; their names come from the harness itself.

    fn picked(turn: &str, call: &str) -> Value {
        json!({"type": "user", "promptId": turn, "timestamp": "2026-12-03T12:00:00.000Z",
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

    fn since(after: &[Value]) -> Result<Vec<String>, Doubt> {
        let r = Record::new(&lines(after));
        read(&r.0, "c", 1)
            .expect("the pick is in the record")
            .since
            .map(|m| m.into_iter().map(|t| t.id).collect())
    }

    fn ids(want: &[&str]) -> Result<Vec<String>, Doubt> {
        Ok(want.iter().map(|s| s.to_string()).collect())
    }

    #[test]
    fn a_doubts_refusal_says_whether_another_run_could_differ() {
        for (doubt, kind) in [
            (Doubt::Record(CauseKind::Unread), "unread"),
            (Doubt::Record(CauseKind::Refused), "refused"),
            (Doubt::Place, "unclear"),
            (Doubt::AskedAgain, "refused"),
            (Doubt::Secret, "refused"),
            (Doubt::Origin, "refused"),
            (Doubt::Unshowable, "refused"),
            (Doubt::TooLong, "refused"),
        ] {
            let f = doubt.refusal("sid-a/000000000001");
            assert_eq!(f.extra.get("cause_kind"), Some(&json!(kind)), "{doubt:?}");
            assert_eq!(f.field.as_deref(), Some("turn"), "{doubt:?}");
        }
        let f = typed_since("sid-a/000000000001", &[], 0, false, "retry", 1);
        assert!(!f.extra.contains_key("cause_kind"));
    }

    #[test]
    fn turns_nobody_typed_leave_the_pick_clear() {
        let peer = json!({"type": "user", "turnPromptId": "P3", "turnOrigin": "peer",
                          "origin": {"kind": "peer"}, "message": {"content": "hello"}});
        let wake = json!({"type": "user", "turnPromptId": "P4", "turnOrigin": "scheduled",
                          "message": {"content": "wake"}});
        let result = json!({"type": "user", "promptId": "P2",
                            "message": {"content": [{"type": "tool_result", "tool_use_id": "x"}]}});
        assert_eq!(
            since(&[notice("P2"), result, peer, wake, queued("q", Some("peer"))]),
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
        let got = read(&r.0, "c", 1).unwrap();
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
    fn the_opening_is_the_place_and_time_of_the_first_entry_with_the_call() {
        let before = format!("{}\n", typed("P1", "t", json!("go")));
        let mut called = ask("c", HEADER, "Which store?");
        called["timestamp"] = json!("2026-12-03T09:00:00.000Z");
        let mut again = called.clone();
        again["timestamp"] = json!("2026-12-03T11:59:00.000Z");
        let r = Record::new(&format!(
            "{before}{called}\n{again}\n{}\n",
            picked("P1", "c")
        ));
        let p = read(&r.0, "c", 1).unwrap();
        let first = parse_timestamp("2026-12-03T09:00:00.000Z");
        assert!(first.is_some());
        assert_eq!(p.opened, Some((before.len() as u64, first)));
        assert_eq!(p.asked_at, parse_timestamp("2026-12-03T11:59:00.000Z"));
    }

    #[test]
    fn a_pick_in_a_turn_with_nothing_before_the_call_has_no_opening() {
        let before = typed("P1", "t", json!("go"));
        let called = ask("c", HEADER, "Which store?");
        let during = typed("P2", "u", json!("and this"));
        let r = Record::new(&format!(
            "{before}\n{called}\n{during}\n{}\n",
            picked("P2", "c")
        ));
        let p = read(&r.0, "c", 1).unwrap();
        assert_eq!(p.turn, "P2");
        assert_eq!(p.opened, None);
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
        let got = read(&r.0, "c", 1).unwrap();
        assert_eq!(got.since, Ok(vec![]));
        assert_eq!(got.at, parse_timestamp("2026-12-03T12:00:00.000Z"));
        // The offset is just past the pick's own line.
        let whole = std::fs::read_to_string(&r.0).unwrap();
        assert!(whole[..got.end as usize].ends_with(&format!("{}\n", picked("P1", "c"))));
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
        let mut e = json!({"type": "user", "promptId": turn, "uuid": id,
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
        assert_eq!(since(&rows), ids(&["niwa", "no"]));
        // Turned down without a word.
        assert_eq!(
            since(&[turned_down("P1", "no", None), notice("P2")]),
            ids(&[])
        );
        // Words the record says are there, but not which (every record that
        // had the marker had the words too).
        let mut hidden = turned_down("P1", "no", None);
        hidden["holdsPersonsWords"] = json!(true);
        assert_eq!(since(&[hidden, notice("P2")]), Err(Doubt::Origin));
    }

    /// One entry of each kind in the table at the top, alone after the pick.
    #[test]
    fn each_kind_of_later_entry_does_what_the_table_says() {
        let user = |labels: Value, content: Value| {
            let mut e = json!({"type": "user", "turnPromptId": "P2", "uuid": "u",
                               "message": {"content": content}});
            for (k, v) in labels.as_object().unwrap() {
                e[k] = v.clone();
            }
            e
        };
        let said = |labels: Value| user(labels, json!("words"));
        let queued = |a: Value| {
            let mut e = json!({"type": "attachment", "uuid": "u",
                               "attachment": {"type": "queued_command", "prompt": "words"}});
            for (k, v) in a.as_object().unwrap() {
                e["attachment"][k] = v.clone();
            }
            e
        };
        let result = json!([{"type": "tool_result", "tool_use_id": "x"}]);
        let passes = [
            json!({"type": "assistant", "message": {"content": []}}),
            json!({"type": "user", "isCompactSummary": true, "message": {"content": "words"}}),
            json!({"type": "new-one", "isSidechain": true}),
            said(json!({"turnOrigin": "peer", "origin": {"kind": "peer"},
                        "promptSource": "system", "isMeta": true})),
            said(json!({"turnOrigin": "task_notification",
                        "origin": {"kind": "task-notification"}, "promptSource": "system"})),
            said(json!({"origin": {"kind": "task-notification"}, "promptSource": "system"})),
            said(json!({"turnOrigin": "scheduled", "promptSource": "system", "isMeta": true})),
            said(json!({"turnOrigin": "system", "promptSource": "system", "isMeta": true})),
            said(json!({"turnOrigin": "auto_continuation", "promptSource": "sdk"})),
            said(json!({"isMeta": true})),
            said(json!({"rowSource": "harness"})),
            user(json!({}), json!([{"type": "text", "text": INTERRUPTED[0]}])),
            queued(json!({"origin": {"kind": "peer"}, "isMeta": true})),
            queued(json!({"rowSource": "hook"})),
            queued(json!({"origin": {"kind": "task-notification"}})),
            queued(json!({"commandMode": "task-notification"})),
            queued(json!({"origin": {"kind": "auto-continuation"}})),
        ];
        for e in passes {
            assert_eq!(since(&[e.clone()]), ids(&[]), "{e}");
        }
        for t in LISTED {
            assert_eq!(since(&[json!({"type": t})]), ids(&[]), "{t}");
        }
        for t in LISTED_SYSTEM {
            let e = json!({"type": "system", "subtype": t});
            assert_eq!(since(&[e]), ids(&[]), "{t}");
        }
        for t in LISTED_ATTACHMENTS {
            let e = json!({"type": "attachment", "attachment": {"type": t}});
            assert_eq!(since(&[e]), ids(&[]), "{t}");
        }
        let shown = [
            typed("P2", "u", json!("words")),
            said(json!({"origin": {"kind": "human"}, "promptSource": "typed"})),
            said(json!({"promptSource": "queued"})),
            said(
                json!({"turnOrigin": "human", "origin": {"kind": "human"}, "promptSource": "sdk"}),
            ),
            said(json!({"rowSource": "local"})),
            user(json!({}), json!("<bash-input>echo no</bash-input>")),
            user(json!({}), json!("<command-name>/btw</command-name> no")),
            queued(json!({"origin": {"kind": "human"}})),
            json!({"type": "system", "subtype": "local_command", "uuid": "u", "content": "/btw no"}),
            // No record had a prompt a hook blocked: the wording is the
            // harness's own.
            json!({"type": "system", "subtype": "informational", "uuid": "u",
                   "content": "UserPromptSubmit operation blocked by hook: no, use SQLite"}),
            json!({"type": "system", "subtype": "informational", "uuid": "u",
                   "content": "UserPromptExpansion operation blocked by hook: /btw no"}),
            json!({"type": "new-one", "uuid": "u"}),
            json!({"type": "system", "subtype": "new-one", "uuid": "u"}),
            json!({"type": "attachment", "uuid": "u", "attachment": {"type": "new-one"}}),
        ];
        for e in shown {
            assert_eq!(since(&[e.clone()]), ids(&["u"]), "{e}");
        }
        let doubts = [
            said(json!({})),
            said(json!({"rowSource": "recorded"})),
            said(json!({"turnOrigin": "sdk", "promptSource": "sdk"})),
            said(json!({"turnOrigin": "new-one"})),
            // Labels that disagree.
            said(json!({"promptSource": "typed", "isMeta": true})),
            said(json!({"turnOrigin": "human", "promptSource": "system"})),
            said(json!({"turnOrigin": "human", "isMeta": true})),
            said(json!({"turnOrigin": "peer", "origin": {"kind": "human"}})),
            user(
                json!({}),
                json!([{"type": "tool_result"}, {"type": "text", "text": "words"}]),
            ),
            // A turn only a hook's row is in, and one that opens on a result:
            // neither says who started it.
            said(json!({"rowSource": "hook"})),
            said(json!({"rowSource": "harness", "hookText": true, "isMeta": true})),
            user(json!({}), result.clone()),
            // A label nobody listed, marked as the harness's own.
            said(json!({"origin": {"kind": "channel"}, "isMeta": true})),
            said(json!({"origin": {"kind": "channel"}, "promptSource": "system"})),
            said(json!({"turnOrigin": "peer", "origin": {"kind": "channel"}})),
            said(json!({"turnOrigin": "peer", "promptSource": "typed"})),
            queued(json!({"origin": {"kind": "channel"}, "isMeta": true})),
            queued(json!({"isMeta": true})),
            queued(json!({})),
            queued(json!({"origin": {"kind": "new-one"}})),
            queued(json!({"origin": {"kind": "human"}, "isMeta": true})),
        ];
        for e in doubts {
            assert_eq!(since(&[e.clone()]), Err(Doubt::Origin), "{e}");
        }
        let meta = said(json!({"isMeta": true}));
        assert_eq!(
            since(&[user(json!({}), result), meta]),
            Err(Doubt::Origin),
            "a row under way doesn't say who started the turn"
        );
        for line in ["[1]", "\"words\"", "{\"uuid\":\"u\"}", "{\"type\":3}", "{"] {
            let r = Record::new(&format!("{}{line}\n", lines(&[])));
            let got = read(&r.0, "c", 1).unwrap();
            let refused = Err(Doubt::Record(CauseKind::Refused));
            assert_eq!(got.since, refused, "{line}");
        }
    }

    #[test]
    fn an_entry_of_an_unlisted_type_is_shown_with_its_type_and_words() {
        let e = json!({"type": "aside", "version": "9.9.9", "body": {"text": "no, SQLite"}});
        let r = Record::new(&lines(&[notice("P2"), e.clone()]));
        let got = read(&r.0, "c", 1).unwrap().since.unwrap();
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].kind.as_deref(), Some("aside"));
        assert_eq!(got[0].text, "no, SQLite");
        // With no id of its own it is named by its place in the record.
        let place = lines(&[notice("P2")]).len();
        assert_eq!(got[0].id, format!("entry-{place}"));
        // Alone it doesn't end the pick's turn, so a new type can't stop a
        // pick from being recorded where it was made.
        let r = Record::new(&lines(&[e]));
        assert!(!read(&r.0, "c", 1).unwrap().ended);
        let secret = json!({"type": "aside", "text": format!("ghp_{}", "a1B2".repeat(9))});
        assert_eq!(since(&[secret]), Err(Doubt::Secret));
    }

    #[test]
    fn a_pick_that_names_no_turn_cant_be_placed() {
        let mut pick = picked("P1", "c");
        pick.as_object_mut().unwrap().remove("promptId");
        let r = Record::new(&format!("{}\n{pick}\n", ask("c", HEADER, "Which store?")));
        let got = read(&r.0, "c", 1).unwrap();
        assert_eq!((got.ended, got.since), (true, Err(Doubt::Place)));
        // Nor can one the record can't be read as far as.
        let r = Record::new(&format!("{}\n{{\n", ask("c", HEADER, "Which store?")));
        let got = read(&r.0, "c", 1).unwrap();
        assert_eq!(got.since, Err(Doubt::Place));
        // Nor one behind a line too long to read.
        let long = "x".repeat(MAX_LINE as usize + 1);
        let r = Record::new(&format!("{long}\n{}", lines(&[])));
        assert_eq!(read(&r.0, "c", 1).unwrap().since, Err(Doubt::Place));
    }

    /// Another question's prompt, and the entry that holds its result.
    fn other_prompt(result: Value) -> [Value; 2] {
        let mut ask = ask("d", "#ba987654321", "Which cache?");
        ask["message"]["content"][0]["input"]["questions"][0]["options"] =
            json!([{"label": "Redis"}, {"label": "None, for now"}]);
        let mut e = json!({"type": "user", "promptId": "P2", "uuid": "r",
               "message": {"content": [{"type": "tool_result", "tool_use_id": "d",
                                        "content": "the answers"}]}});
        for (k, v) in result.as_object().unwrap() {
            e[k] = v.clone();
        }
        [ask, e]
    }

    #[test]
    fn words_typed_into_another_prompt_are_typing_and_picks_are_not() {
        let after = |result: Value| {
            let [ask, e] = other_prompt(result);
            let r = Record::new(&lines(&[notice("P2"), ask, e]));
            let got = read(&r.0, "c", 1).unwrap().since.unwrap();
            got.into_iter().map(|m| m.text).collect::<Vec<_>>()
        };
        let answered = |a: Value| after(json!({"toolUseResult": {"answers": a}}));
        for picked in [
            "Redis",
            "None, for now",
            "Redis, None, for now",
            "None, for now, Redis",
        ] {
            assert!(
                answered(json!({"Which cache?": picked})).is_empty(),
                "{picked}"
            );
        }
        assert!(answered(json!({})).is_empty());
        assert_eq!(
            answered(json!({"Which cache?": "Redis, and SQLite for the store"})),
            ["To \"Which cache?\": Redis, and SQLite for the store"]
        );
        // A note beside a pick is typed; an option's preview isn't.
        let noted = |a: Value| {
            after(
                json!({"toolUseResult": {"answers": {"Which cache?": "Redis"},
                                            "annotations": {"Which cache?": a}}}),
            )
        };
        assert!(noted(json!({"preview": "a picture of Redis"})).is_empty());
        assert_eq!(
            noted(json!({"notes": "and SQLite for the store"})),
            ["Beside the answers: and SQLite for the store"]
        );
        assert_eq!(
            noted(json!("and SQLite")),
            ["Beside the answers: and SQLite"]
        );
        // Words typed instead of answering at all (`response` was in none of
        // the records).
        assert_eq!(
            after(json!({"toolUseResult": {"answers": {}, "response": "no, use SQLite"}})),
            ["Beside the answers: no, use SQLite"]
        );
        // A prompt the record lost: nothing says what was offered.
        let [_, lost] = other_prompt(json!({"toolUseResult": {"answers": {"Q": "Redis"}}}));
        assert_eq!(since(&[notice("P2"), lost]), ids(&["r"]));
        // Answers the record doesn't break down may hold typed words.
        assert_eq!(after(json!({})), ["the answers"]);
    }

    #[test]
    fn a_tool_call_the_owner_decided_on_is_shown() {
        let result = |over: Value| {
            let mut e = json!({"type": "user", "promptId": "P1", "uuid": "r",
                   "message": {"content": [{"type": "tool_result", "tool_use_id": "x",
                                            "content": "done"}]}});
            for (k, v) in over.as_object().unwrap() {
                e[k] = v.clone();
            }
            e
        };
        let by = |source: &str, decision: &str| {
            result(json!({"permissionDecision": {"source": source, "decision": decision}}))
        };
        let shown = |e: Value| {
            let r = Record::new(&lines(&[e, notice("P2")]));
            let got = read(&r.0, "c", 1).unwrap().since;
            got.map(|m| m.into_iter().map(|t| (t.id, t.text)).collect::<Vec<_>>())
        };
        let words = |e: Value| {
            let got = shown(e).unwrap();
            assert_eq!(got.len(), 1, "{got:?}");
            assert_eq!(got[0].0, "r");
            got[0].1.clone()
        };
        assert!(words(by("user_temporary", "accept")).ends_with("done"));
        // This command's own refusal, laid out as the harness recorded a
        // failed run of it: the status, standard error, then standard output.
        // `question_late_pick.rs` has the one from the command's real output.
        let printed = |text: &str| {
            let mut e = by("user_temporary", "accept");
            e["message"]["content"][0]["content"] = json!(text);
            e
        };
        let err = "shirabe question answer: read these";
        let out = json!({"v": 1, "error": {"message": "read these", "typed_since": []}});
        for whole in [
            format!("Exit code 1\n{err}\n{out}"),
            format!("Exit code 1\n{out}\n\n{err}\n"),
            format!("Exit code 1\n{out}"),
        ] {
            assert_eq!(shown(printed(&whole)), Ok(vec![]), "{whole}");
        }
        for more in [
            format!("Exit code 1\n{err}\n{out}\nno, SQLite"),
            format!("Exit code 1\n{err}, no, SQLite\n{out}"),
            format!("Exit code 1, no, SQLite\n{err}\n{out}"),
            format!("Exit code 1\nno, SQLite\n{err}\n{out}"),
        ] {
            assert!(words(printed(&more)).contains("no, SQLite"), "{more}");
        }
        let other = json!({"v": 1, "error": {"message": "read these"}});
        assert!(words(printed(&format!("Exit code 1\n{err}\n{other}"))).contains("read these"));
        // A result that can't be printed is named, so the flag can still pass
        // it: the agent has it in its own conversation.
        let holding = |content: Value| {
            let mut e = by("user_temporary", "accept");
            e["message"]["content"][0]["content"] = content;
            words(e)
        };
        let key = format!("AKIA{}", "ABCDEFGHIJKLMNOP");
        let image = json!({"type": "image", "source": {"type": "base64"}});
        let seen = holding(json!([{"type": "text", "text": "a picture"}, image.clone()]));
        assert!(seen.contains("a picture") && seen.contains(NOT_SHOWN));
        for hidden in [
            json!([image.clone()]),
            json!(format!("the key is {key}")),
            json!([{"type": "text", "text": key}, image]),
            json!("long ".repeat(MAX_SHOWN)),
        ] {
            let said = holding(hidden);
            assert!(said.ends_with(NOT_SHOWN) && !said.contains(&key), "{said}");
            assert!(!said.contains("long long"));
        }
        // One with no output can still be shown.
        let mut silent = by("user_temporary", "accept");
        silent["message"]["content"][0]["content"] = json!("");
        assert!(words(silent).ends_with("(none)"));
        for e in [
            by("config", "accept"),
            by("hook", "accept"),
            by("user_permanent", "accept"),
            by("user_reject", "reject"),
            result(json!({"toolUseResult": {"userModified": false, "newString": "x"}})),
        ] {
            assert_eq!(shown(e.clone()), Ok(vec![]), "{e}");
        }
        // No record had an edit the owner changed.
        let edit = result(json!({"toolUseResult": {"userModified": true, "newString": "SQLite"}}));
        assert!(words(edit).contains("SQLite"));
        // Text beside a result, and feedback in the same entry: one message.
        let mut both = result(json!({"userFeedback": "no, SQLite"}));
        let beside = json!({"type": "text", "text": "and quickly"});
        let content = both["message"]["content"].as_array_mut().unwrap();
        content.push(beside);
        let both_said = words(both);
        assert!(both_said.contains("no, SQLite") && both_said.contains("and quickly"));
        // A marker that says there are words, with none given.
        let hidden = result(json!({"userFeedback": "", "holdsPersonsWords": true}));
        assert_eq!(shown(hidden), Err(Doubt::Origin));
    }

    #[test]
    fn what_the_owner_wrote_with_a_plan_or_a_summary_is_shown() {
        let plan = json!({"type": "assistant", "message": {"content": [
            {"type": "tool_use", "id": "p", "name": PLAN_TOOL, "input": {}}]}});
        let mut approved = picked("P1", "p");
        approved["uuid"] = json!("a");
        approved["message"]["content"][0]["content"] = json!("The plan as the user edited it");
        assert_eq!(
            since(&[plan.clone(), approved.clone(), notice("P2")]),
            ids(&["a"])
        );
        // Turned down without a word.
        approved["message"]["content"][0]["is_error"] = json!(true);
        assert_eq!(since(&[plan, approved, notice("P2")]), ids(&[]));
        // `planFeedback` was in none of the records.
        let mut carried = notice("P2");
        carried["uuid"] = json!("n");
        carried["planFeedback"] = json!("use SQLite");
        assert_eq!(since(&[carried]), ids(&["n"]));
        let summary = json!({"type": "user", "isCompactSummary": true, "uuid": "s",
                             "summarizeMetadata": {"userContext": "keep the SQLite part"},
                             "message": {"content": "words"}});
        assert_eq!(since(&[summary]), ids(&["s"]));
    }

    #[test]
    fn a_repeat_a_permission_rule_stopped_was_never_put() {
        let after = |kind: &str| {
            let mut denied = picked("P2", "d");
            denied["toolDenialKind"] = json!(kind);
            denied["message"]["content"][0]["is_error"] = json!(true);
            since(&[notice("P2"), ask("d", HEADER, "Which store?"), denied])
        };
        assert_eq!(after("permission-rule"), ids(&[]));
        assert_eq!(after("user-rejected"), Err(Doubt::AskedAgain));
    }

    #[test]
    fn a_line_past_the_bound_after_the_pick_is_a_doubt() {
        let long = format!(
            "{}{{\"type\":\"mode\",\"x\":\"{}\"}}\n",
            lines(&[]),
            "x".repeat(MAX_LINE as usize)
        );
        let r = Record::new(&long);
        let refused = Err(Doubt::Record(CauseKind::Refused));
        assert_eq!(read(&r.0, "c", 1).unwrap().since, refused);
    }

    #[test]
    fn a_hooks_row_never_says_who_started_a_turn() {
        let bare = json!({"type": "user", "turnPromptId": "P2", "message": {"content": "x"}});
        let hook = json!({"type": "user", "turnPromptId": "P2", "rowSource": "hook",
                          "message": {"content": "a hook's words"}});
        assert_eq!(since(&[bare, hook.clone()]), Err(Doubt::Origin));
        // Nor who started one it opens.
        assert_eq!(since(&[hook.clone()]), Err(Doubt::Origin));
        assert_eq!(since(&[hook.clone(), notice("P2")]), ids(&[]));
        assert_eq!(since(&[notice("P2"), hook]), ids(&[]));
    }

    #[test]
    fn the_picks_turn_has_ended_unless_nothing_past_it_may_have_come() {
        let ended = |after: &[Value]| {
            let r = Record::new(&lines(after));
            read(&r.0, "c", 1).unwrap().ended
        };
        let own = json!({"type": "user", "promptId": "P1",
                         "message": {"content": [{"type": "tool_result", "tool_use_id": "x"}]}});
        let mut nameless = own.clone();
        nameless.as_object_mut().unwrap().remove("promptId");
        let local = json!({"type": "user", "rowSource": "local", "message": {"content": "x"}});
        assert!(!ended(&[own, nameless, local, queued("q", Some("human"))]));
        assert!(ended(&[notice("P2")]));
        let mut adrift = notice("P2");
        adrift.as_object_mut().unwrap().remove("turnPromptId");
        assert!(ended(&[adrift]));
        // The id is the pick's own, as in a session continued as a copy.
        assert!(ended(&[notice("P1")]));
        assert!(ended(&[
            json!({"type": "user", "message": {"content": "x"}})
        ]));
        let r = Record::new(&format!("{}{{\"type\":\"us", lines(&[])));
        assert!(read(&r.0, "c", 1).unwrap().ended);
    }

    #[test]
    fn a_copied_session_ends_the_picks_turn_and_shows_what_was_typed() {
        // A captured record, its ids and texts replaced: the harness gave
        // the result of the prompt and the message typed after it one
        // `promptId`.
        let copy = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../hooks/testdata/question-guard/resume-copy.record.jsonl");
        let got = read(&copy, "COPY-ID-27", 1).unwrap();
        assert_eq!(got.turn, "COPY-ID-2");
        assert!(got.ended);
        let ids: Vec<String> = got.since.unwrap().into_iter().map(|t| t.id).collect();
        assert_eq!(ids, ["COPY-ID-35"]);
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
        let mut answered = picked("P2", "d");
        answered["toolUseResult"] = json!({"answers": {}});
        // Another question, even with the same words, and its pick: no
        // typing either.
        assert_eq!(
            since(&[
                notice("P2"),
                ask("d", "#ba987654321", "Which store?"),
                answered,
            ]),
            ids(&[])
        );
    }

    #[test]
    fn a_line_after_the_pick_that_cant_be_read_is_a_doubt() {
        let text = format!("not json\n{}{{\"type\":\"us", lines(&[]));
        let r = Record::new(&text);
        let got = read(&r.0, "c", 1).unwrap();
        // The last line has no end yet, so it may still be being written.
        assert_eq!(got.since, Err(Doubt::Record(CauseKind::Unread)));
    }

    #[test]
    fn the_reason_names_every_message_or_says_where_they_are() {
        let messages = |n: usize| -> Vec<Typed> {
            (0..n)
                .map(|i| Typed {
                    id: format!("00000000-0000-4000-8000-{i:012}"),
                    kind: None,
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
        assert!(read(&r.0, "c", 1).is_none());
    }

    #[test]
    fn a_refusal_prints_whole_messages_up_to_its_bound_and_counts_the_rest() {
        let sized = |id: &str, n: usize| typed("P2", id, json!("x".repeat(n)));
        let read = |rows: &[Value]| {
            let r = Record::new(&lines(rows));
            read(&r.0, "c", 1).unwrap().since
        };
        let on = |since: &[Typed], through: Option<&str>| {
            let (shown, left) = page(since, through);
            let ids: Vec<String> = shown.iter().map(|m| m.id.clone()).collect();
            (ids.join(" "), left)
        };
        let few = read(&[sized("a", 10), sized("b", 10)]).unwrap();
        assert_eq!(on(&few, None), ("a b".into(), 0));
        assert_eq!(on(&few, Some("a")), ("b".into(), 0));
        assert_eq!(on(&few, Some("b")), ("".into(), 0));
        let half = MAX_SHOWN / 2;
        let many = [
            sized("a", 10),
            sized("b", half),
            sized("c", half),
            sized("d", 10),
        ];
        let many = read(&many).unwrap();
        assert_eq!(on(&many, None), ("a b".into(), 2));
        assert_eq!(on(&many, Some("b")), ("c d".into(), 0));
        // One past the bound alone: nothing could print it whole.
        let long = [sized("a", 10), sized("b", MAX_SHOWN)];
        assert_eq!(read(&long), Err(Doubt::TooLong));
        // Bytes as printed count, not characters.
        let quotes = [typed("P2", "q", json!("\"".repeat(half)))];
        assert_eq!(read(&quotes), Err(Doubt::TooLong));
    }
}
