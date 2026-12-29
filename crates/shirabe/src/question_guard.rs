//! `shirabe hook question-guard`: the plugin's PreToolUse hook on the
//! question tool (`AskUserQuestion`).
//!
//! A question prompt opened where nobody is there to answer it blocks the
//! session, so the guard denies it (PRD-decision-escalation-ladder R27, as
//! amended by docs/decisions/DECISION-question-guard-patience-2026-11-30.md).
//! It leaves alone a prompt opened in a turn a person typed, in any session,
//! including one a skill the person invoked opens later in that turn, and a
//! prompt opened in a turn no person typed while a person who typed in the
//! session shortly before may still be there.
//!
//! The rule comes from docs/spikes/SPIKE-question-guard-turn-origin.md, which
//! records what the harness reported for each way a turn starts:
//!
//! - The hook's input names the turn by `prompt_id`. The session record the
//!   input's `transcript_path` names holds, for the entry that started that
//!   turn, `turnOrigin`, `origin.kind`, `promptSource`, `isMeta`,
//!   `turnPosition` and `timestamp`. A background-task notification, a
//!   scheduled wake-up, a message from another session and a harness notice
//!   each carry a label of their own there.
//! - A continuation a Stop hook injected keeps the person's `prompt_id`; the
//!   injected entry carries `rowSource: "hook"` (and `hookText: true`).
//! - Such a turn, not typed, is allowed when the session's most recent entry
//!   labelled as typed carries a `timestamp` no more than `PATIENCE_MS`
//!   (30 minutes) before the hook's own clock, and no more than
//!   `CLOCK_SKEW_MS` after it. In an unattended session only a typed entry
//!   after the opening turn counts, so a dispatch brief never does. With no
//!   such entry, no readable time or no clock, the turn is denied.
//! - A message a person types while a turn is running isn't recorded as a
//!   `user` entry but as an `attachment` entry of type `queued_command`,
//!   whose `attachment.origin.kind` is `human`. It counts as a person typing
//!   at the entry's `timestamp`, after the opening turn, exactly as a typed
//!   later turn does. A queued command with any other origin, or none, is not
//!   a person typing.
//! - A call from a subagent carries `agent_id` in the hook's input, and the
//!   guard denies it in every case: a subagent can't reach the person.
//! - A dispatch brief carries the same label as a typed prompt, and it is
//!   always the session's first turn (`turnIndex` 1). A typed turn later in
//!   the session is a person's, and is allowed whatever the run mode. A typed
//!   first turn, the prompt that opened a copy of another session, and a turn
//!   whose origin can't be read at all fall back to the run mode: denied when
//!   the session is unattended, allowed otherwise.
//! - The exception is a session niwa dispatched for a person to talk to. niwa
//!   writes `NIWA_DISPATCH_MODE` into the env block of the launch settings of
//!   every session it dispatches (niwa#623): `interactive` for a dispatch
//!   made with `niwa dispatch --interactive`, `auto` for every other. When it
//!   is exactly `interactive`, a typed-label opening turn (a `turnIndex`
//!   below 2, the prompt that opened a copy, or a typed entry with no
//!   recorded position) is allowed even in an unattended session, so the
//!   brief may ask. Nothing else changes: a subagent's call, a turn nobody
//!   typed and a turn whose origin can't be read are decided as without the
//!   mark, and `auto`, no value or any other value (`Interactive`, `1`) is
//!   no mark.
//! - A program that hosts a session passes its messages in, and the harness
//!   labels each `promptSource: "sdk"`. Where the host says that a person sent
//!   the message, the entry also carries `turnOrigin: "human"` and an `origin`
//!   whose `kind` is `human`. Such an entry is host-stated, and it counts as a
//!   typed one. Without the statement the turn's origin isn't established.
//! - A host that shows question prompts itself sets `SHIRABE_QUESTION_HOST` to
//!   the session's id. In the session it names, every prompt but a subagent's
//!   is allowed, whatever started the turn (`names_session`).
//! - A prompt niwa delivers into an existing session (a retask, a watch
//!   continuation, a resume, or a wake by its session observer) carries the
//!   same typed label as a person's later turn, so the record alone can't
//!   tell them apart. niwa writes each delivery to the session's state file,
//!   `$NIWA_SESSION_STATE_DIR/<session_id>.json` (schema
//!   `niwa.session-state/v1`), as a ledger entry with its time, and the
//!   guard reads that ledger as niwa's own reader does (`ledger`): each
//!   entry claims the first unclaimed typed later turn in the closed
//!   120-second window from its time, and a window holding two or more such
//!   turns leaves all of them unplaced. A claimed turn is one nobody typed,
//!   and it starts no clock; an unplaced one is decided by the run mode. A
//!   state file the guard can't trust (not a regular 0600 file the user
//!   owns, malformed, or naming another session), or a variable that is
//!   relative or names a directory not under a niwa workspace, places no
//!   typed later turn and starts no clock. No variable, and no file yet,
//!   leave the decision to the record alone: niwa writes the file only on
//!   its first delivery. The ledger lists every resume and only infers what a
//!   host states outright, so it never claims a host-stated turn.
//!
//! The run mode is `CLAUDE_CODE_SESSION_ATTENDED`, which the harness sets for
//! every hook (1 attended, 0 unattended). It reports a background session as
//! unattended for its whole life, even while a person is attached and typing,
//! so it decides only the turns the record can't place. Any other value, or
//! none, is no recorded run mode, which is not unattended. A value set in the
//! launch settings can't change it, which is why the mark is a variable of
//! its own.
//!
//! The origin and the time are taken only from structured fields, never from
//! message text. The record is opened only when its path, with symbolic links
//! resolved, is a `.jsonl` regular file under the harness's session records,
//! and no line longer than `MAX_LINE` is buffered. The guard reads the whole
//! record once, parsing only the lines that name the turn or carry a typed
//! label or a queued command. The guard decides only for the
//! question tool, prints nothing or one deny line, never `allow` or `ask`,
//! and writes nothing. `SHIRABE_PRE_ACTION_HOOK=off` turns it off, as it
//! turns off the plugin's Bash hook.

use std::fs::File;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::ExitCode;

use serde_json::Value;

pub mod ledger;
pub use ledger::Ledger;

/// The tool the guard covers.
pub const QUESTION_TOOL: &str = "AskUserQuestion";

/// The deny reason: constant text, quoted in full in README.md. Its first
/// sentence never changes, so a search of a session record for it finds
/// every denial, old and new.
pub const REASON: &str =
    "A question prompt was denied because nobody may be there to answer it: \
no person is known to have typed in this session in the last 30 minutes, or a subagent made the call. \
Do not open a question prompt again in this turn. \
Say in plain text what is waiting on the person and let them type; \
a question prompt opens in the next turn they type. \
Record the question with shirabe question raise after recording your attempt to decide it, \
then continue with work that does not depend on the answer, and end your turn when none is left. \
In a background session, a first turn may open a question prompt only when its dispatch marked the session interactive \
(niwa dispatch --interactive); if this is your first turn and you were dispatched to talk to a person, \
say in your text that the dispatch may have lacked that mark. \
The person resolves what is waiting by typing /shirabe:pending in any session. \
The person running this host can turn this guard off by setting SHIRABE_PRE_ACTION_HOOK to off \
in the env block of their Claude Code settings.";

/// The environment variable niwa writes into every session it dispatches:
/// `interactive` when the dispatch marked the session as one a person will
/// talk to (`niwa dispatch --interactive`), `auto` otherwise.
pub const DISPATCH_MODE_VAR: &str = "NIWA_DISPATCH_MODE";

/// How niwa dispatched the session, from `NIWA_DISPATCH_MODE`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DispatchMode {
    /// The value is exactly `interactive`: the dispatch marked the session
    /// as one a person will talk to, so its opening turn may ask.
    Interactive,
    /// `auto`, unset, or any other value (`Interactive` and `1` among them):
    /// the guard decides as it would with no mark.
    Unmarked,
}

impl DispatchMode {
    pub fn from_value(v: Option<&str>) -> Self {
        if v == Some("interactive") {
            DispatchMode::Interactive
        } else {
            DispatchMode::Unmarked
        }
    }

    /// The mode the running process was dispatched in.
    pub fn from_process() -> Self {
        DispatchMode::from_value(std::env::var(DISPATCH_MODE_VAR).ok().as_deref())
    }
}

/// The variable a program that hosts a session sets to the session's id when
/// it shows the session's question prompts to a person and hands back what
/// they answered.
pub const QUESTION_HOST_VAR: &str = "SHIRABE_QUESTION_HOST";

/// Whether `id` has the shape of a harness session id: letters, digits, `_`
/// and `-`, at most 128, which is what koto takes as an anchor's key.
pub fn session_id_ok(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 128
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// The value of [`QUESTION_HOST_VAR`]; one that isn't UTF-8 is not set.
pub fn question_host() -> Option<String> {
    std::env::var(QUESTION_HOST_VAR).ok()
}

/// Whether `host`, the value of [`QUESTION_HOST_VAR`], names session `id`: a
/// well-formed id, equal to it byte for byte. Anything else counts as not set,
/// so a value inherited from another session changes nothing.
pub fn names_session(host: Option<&str>, id: Option<&str>) -> bool {
    id.is_some_and(|id| session_id_ok(id) && host == Some(id))
}

/// The session's run mode, from `CLAUDE_CODE_SESSION_ATTENDED`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RunMode {
    Attended,
    Unattended,
    /// No run mode recorded: the variable is unset or holds another value.
    Unknown,
}

impl RunMode {
    pub fn from_value(v: Option<&str>) -> Self {
        match v {
            Some("1") => RunMode::Attended,
            Some("0") => RunMode::Unattended,
            _ => RunMode::Unknown,
        }
    }
}

/// What the guard reads from its environment, gathered once so tests can
/// supply it.
#[derive(Debug, Clone)]
pub struct Env {
    /// `SHIRABE_PRE_ACTION_HOOK` is exactly `off`.
    pub off: bool,
    pub run_mode: RunMode,
    /// How niwa dispatched the session (`NIWA_DISPATCH_MODE`).
    pub dispatch_mode: DispatchMode,
    /// The harness's own directory: `CLAUDE_CONFIG_DIR` when absolute, else
    /// `$HOME/.claude`; `None` when neither names one.
    pub harness_dir: Option<PathBuf>,
    /// The hook's wall clock, in milliseconds since the Unix epoch; `None`
    /// when it can't be read.
    pub now_ms: Option<i64>,
    /// `NIWA_SESSION_STATE_DIR`, where niwa keeps the session's ledger of
    /// the prompts it put into the session (`ledger`).
    pub state_dir: Option<String>,
    /// `SHIRABE_QUESTION_HOST`: the session whose prompts its host shows.
    pub host: Option<String>,
}

impl Env {
    pub fn from_process() -> Self {
        let config = std::env::var_os("CLAUDE_CONFIG_DIR")
            .map(PathBuf::from)
            .filter(|p| p.is_absolute());
        let home = std::env::var_os("HOME")
            .map(PathBuf::from)
            .filter(|p| p.is_absolute())
            .map(|h| h.join(".claude"));
        Env {
            off: std::env::var("SHIRABE_PRE_ACTION_HOOK").ok().as_deref() == Some("off"),
            run_mode: RunMode::from_value(
                std::env::var("CLAUDE_CODE_SESSION_ATTENDED")
                    .ok()
                    .as_deref(),
            ),
            dispatch_mode: DispatchMode::from_process(),
            harness_dir: config.or(home),
            now_ms: wall_clock_ms(),
            state_dir: std::env::var(ledger::STATE_DIR_VAR).ok(),
            host: question_host(),
        }
    }
}

/// The system clock, in milliseconds since the Unix epoch.
pub fn wall_clock_ms() -> Option<i64> {
    let d = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .ok()?;
    i64::try_from(d.as_millis()).ok()
}

/// A record `timestamp` (`YYYY-MM-DDTHH:MM:SS[.fff...]Z`, UTC) in milliseconds
/// since the Unix epoch; `None` for any other form.
pub fn parse_timestamp(s: &str) -> Option<i64> {
    let b = s.as_bytes();
    if b.len() < 20 || b[b.len() - 1] != b'Z' {
        return None;
    }
    let num = |from: usize, to: usize| -> Option<i64> {
        let part = b.get(from..to)?;
        if !part.iter().all(u8::is_ascii_digit) {
            return None;
        }
        std::str::from_utf8(part).ok()?.parse().ok()
    };
    if b[4] != b'-' || b[7] != b'-' || b[10] != b'T' || b[13] != b':' || b[16] != b':' {
        return None;
    }
    let (y, mo, d) = (num(0, 4)?, num(5, 7)?, num(8, 10)?);
    let (h, mi, sec) = (num(11, 13)?, num(14, 16)?, num(17, 19)?);
    let ms = match &b[19..b.len() - 1] {
        [] => 0,
        [b'.', frac @ ..] if !frac.is_empty() && frac.len() <= 9 => {
            if !frac.iter().all(u8::is_ascii_digit) {
                return None;
            }
            frac.iter()
                .chain(std::iter::repeat(&b'0'))
                .take(3)
                .fold(0, |acc, c| acc * 10 + i64::from(c - b'0'))
        }
        _ => return None,
    };
    let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
    let days_in = [
        31,
        if leap { 29 } else { 28 },
        31,
        30,
        31,
        30,
        31,
        31,
        30,
        31,
        30,
        31,
    ];
    if !(1..=12).contains(&mo)
        || d < 1
        || d > days_in[(mo - 1) as usize]
        || h > 23
        || mi > 59
        || sec > 59
    {
        return None;
    }
    // Days from the civil date (proleptic Gregorian), after H. Hinnant.
    let yy = if mo <= 2 { y - 1 } else { y };
    let era = yy.div_euclid(400);
    let yoe = yy - era * 400;
    let mp = (mo + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    Some(((days * 24 + h) * 60 + mi) * 60_000 + sec * 1000 + ms)
}

/// Where the turn the call is in came from, as far as the record shows.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Origin {
    /// Labelled as typed by a person, or stated by the session's host to be a
    /// person's (`is_host_stated`). A dispatch brief, and a prompt given on the
    /// command line to a background session, carry the typed label too.
    TypedLabel,
    /// Labelled as something no person typed: a background-task
    /// notification, a scheduled wake-up, a message from another session, a
    /// harness notice, or a hook-injected continuation.
    NotTyped,
    /// Not established: no record, a record outside the harness's session
    /// records, no entry for the turn, an over-long line naming the turn, or
    /// a label the spike's capture never showed for a person (`sdk` without
    /// its host's statement among them).
    Unknown,
}

/// What the record shows about the turn the call is in.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Turn {
    pub origin: Origin,
    /// The turn may be the first the session was given: its entry sits at a
    /// `turnIndex` below 2, it opened a copy of another session, or its position
    /// isn't recorded. A dispatch brief is always such a turn; a person's
    /// later turn never is.
    pub opening: bool,
    /// When a person last typed in the session: the most recent entry in the
    /// record labelled as typed, whichever turn it started.
    pub last_typed: Typed,
    /// The same, counting only entries placed after the session's opening
    /// turn, so never a dispatch brief.
    pub last_typed_later: Typed,
    /// The session's host states that a person sent the turn: it has a
    /// host-stated entry (`is_host_stated`) and no labelled entry that isn't
    /// one. False when the turn couldn't be read whole.
    pub stated: bool,
}

/// When the record shows a person last typed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Typed {
    /// No such entry was read.
    Never,
    /// The latest such entry carries no `timestamp` the guard can read.
    Unreadable,
    /// The latest such entry's `timestamp`, in milliseconds since the epoch.
    At(i64),
}

impl Turn {
    /// A turn whose origin isn't established.
    pub fn unknown() -> Self {
        Turn {
            origin: Origin::Unknown,
            opening: true,
            last_typed: Typed::Never,
            last_typed_later: Typed::Never,
            stated: false,
        }
    }
}

/// True when a person typed in the session recently enough that a turn no
/// person typed may still open a prompt: the most recent typed entry that
/// counts (in an unattended session, only one after the opening turn) is no
/// more than `PATIENCE_MS` old by the hook's clock, and no more than
/// `CLOCK_SKEW_MS` ahead of it. A missing or unreadable time, or no clock,
/// is not recent.
pub fn typed_recently(turn: &Turn, run_mode: RunMode, now_ms: Option<i64>) -> bool {
    let stamp = if run_mode == RunMode::Unattended {
        turn.last_typed_later
    } else {
        turn.last_typed
    };
    match (stamp, now_ms) {
        (Typed::At(t), Some(now)) => now - t <= PATIENCE_MS && t - now <= CLOCK_SKEW_MS,
        _ => false,
    }
}

/// The labels the capture showed for turns no person typed.
pub const NOT_TYPED_TURN_ORIGINS: [&str; 4] = ["task_notification", "scheduled", "peer", "system"];
pub const NOT_TYPED_ORIGIN_KINDS: [&str; 2] = ["task-notification", "peer"];
/// The prompt sources the capture showed for text a person entered: typed,
/// typed while a turn was running, and a suggested prompt the person
/// accepted. A typed slash command carries none.
pub const TYPED_PROMPT_SOURCES: [&str; 3] = ["typed", "queued", "suggestion_accepted"];
/// The prompt source of a message a program hosting the session passed in. It
/// counts as typed only with the host's statement ([`classify_entry`]).
const HOST_PROMPT_SOURCE: &str = "sdk";

/// The longest record line the guard buffers. A longer line that names the
/// turn leaves its origin not established.
pub const MAX_LINE: usize = 4 << 20;

/// How long after a person typed in the session a turn no person typed may
/// still open a question prompt. The measurement behind the value is in
/// docs/decisions/DECISION-question-guard-patience-2026-11-30.md.
pub const PATIENCE_MS: i64 = 30 * 60 * 1000;

/// How far ahead of the hook's clock a typed entry's time may sit and still
/// count: the entry's time and the clock are read at different moments, and a
/// clock corrected in between can put a fresh entry slightly ahead. A time
/// further ahead is not recent, and the turn is denied.
pub const CLOCK_SKEW_MS: i64 = 60 * 1000;

/// The bytes every entry labelled as typed by a person carries, as the
/// harness writes its record: compact JSON, with no space after the colon.
/// The scan parses a line only when it carries these bytes or
/// `QUEUED_NEEDLE`, or names the turn being decided, so in a record written
/// any other way a typed entry of an earlier turn starts no clock, and the
/// turn falls to a deny.
const TYPED_NEEDLE: &[u8] = br#""turnOrigin":"human""#;

/// The bytes a queued command carries, in the same compact form: a message
/// typed while a turn was running (see `is_typed_queued_command`).
const QUEUED_NEEDLE: &[u8] = br#""type":"queued_command""#;

fn str_field<'a>(v: &'a Value, key: &str) -> Option<&'a str> {
    v.get(key).and_then(Value::as_str)
}

fn is_true(v: &Value, key: &str) -> bool {
    v.get(key) == Some(&Value::Bool(true))
}

/// One record entry's contribution, or `None` when it carries no origin
/// fields (a tool result, a skill's expanded text, a queued notice). This is
/// the rule for a typed message: the guard, the question commands and the
/// reading of a typed reply's text all go by it, and koto applies the same.
/// What was said after a pick has a second rule, `row` in `question/late.rs`.
/// Here one label that names a program is enough, which only denies. There it
/// would pass over words that may be the owner's, so every label has to agree.
pub fn classify_entry(e: &Value) -> Option<Origin> {
    if str_field(e, "rowSource") == Some("hook") || is_true(e, "hookText") {
        return Some(Origin::NotTyped);
    }
    let turn = e.get("turnOrigin").filter(|v| !v.is_null());
    let origin = e.get("origin").filter(|v| !v.is_null());
    if turn.is_none() && origin.is_none() {
        return None;
    }
    let turn = turn.and_then(Value::as_str);
    let kind = origin.and_then(|o| str_field(o, "kind"));
    let source = e.get("promptSource").filter(|v| !v.is_null());
    if turn.is_some_and(|t| NOT_TYPED_TURN_ORIGINS.contains(&t))
        || kind.is_some_and(|k| NOT_TYPED_ORIGIN_KINDS.contains(&k))
        || source.and_then(Value::as_str) == Some("system")
        || is_true(e, "isMeta")
    {
        return Some(Origin::NotTyped);
    }
    let hosted = source.and_then(Value::as_str) == Some(HOST_PROMPT_SOURCE);
    let source_typed = match source {
        None => true,
        Some(s) => {
            hosted
                || s.as_str()
                    .is_some_and(|s| TYPED_PROMPT_SOURCES.contains(&s))
        }
    };
    let kind_human = match origin {
        // A host says who sent its message only in the origin.
        None => !hosted,
        Some(_) => kind == Some("human"),
    };
    if turn == Some("human") && kind_human && source_typed {
        Some(Origin::TypedLabel)
    } else {
        Some(Origin::Unknown)
    }
}

/// Whether the session's host states that a person sent entry `e`: a message
/// a program passed in that [`classify_entry`] takes as typed, which it does
/// only with a `turnOrigin` and an `origin.kind` of `human`.
fn is_host_stated(e: &Value) -> bool {
    str_field(e, "promptSource") == Some(HOST_PROMPT_SOURCE)
        && classify_entry(e) == Some(Origin::TypedLabel)
}

/// True when a record entry is a message a person typed while a turn was
/// running. The harness records such a message not as a `user` entry but as
/// an `attachment` entry whose attachment is a `queued_command` with the
/// structured origin `{"kind":"human"}`, the same origin a typed `user` turn
/// carries; its time is the entry's `timestamp`. Every other origin (a
/// notification, another session's message, a coordinator, a wake-up, an
/// auto-continuation), no origin, a hook's row, a harness notice (`isMeta`)
/// and a subagent's sidechain is not a person typing. Such an entry never
/// starts a turn, so it moves only the clock, never a turn's origin.
pub fn is_typed_queued_command(e: &Value) -> bool {
    let Some(a) = e.get("attachment") else {
        return false;
    };
    let hook_or_meta = |v: &Value| {
        str_field(v, "rowSource") == Some("hook") || is_true(v, "hookText") || is_true(v, "isMeta")
    };
    str_field(e, "type") == Some("attachment")
        && !is_true(e, "isSidechain")
        && !hook_or_meta(e)
        && !hook_or_meta(a)
        && str_field(a, "type") == Some("queued_command")
        && a.get("origin").and_then(|o| str_field(o, "kind")) == Some("human")
}

/// Calls `each` with every record line of at most `MAX_LINE` bytes that
/// contains `needle` or any of `also`. Returns false on a read error or when
/// a longer line contains `needle`; such a line is scanned in pieces, never
/// buffered. A longer line holding only one of `also` is skipped.
fn scan_lines<R: BufRead>(
    mut reader: R,
    needle: &[u8],
    also: &[&[u8]],
    mut each: impl FnMut(&[u8]),
) -> bool {
    let keep = needle.len().saturating_sub(1);
    let mut line = Vec::new();
    loop {
        line.clear();
        match (&mut reader)
            .take(MAX_LINE as u64 + 1)
            .read_until(b'\n', &mut line)
        {
            Ok(0) => return true,
            Ok(_) => {}
            Err(_) => return false,
        }
        if line.len() <= MAX_LINE || line.last() == Some(&b'\n') {
            if contains(&line, needle) || also.iter().any(|a| contains(&line, a)) {
                each(&line);
            }
            continue;
        }
        // Over the bound: look for the turn in the rest of the line, keeping
        // only enough bytes to catch a match split across two pieces.
        let mut hit = contains(&line, needle);
        let mut window = line.split_off(line.len() - keep.min(line.len()));
        loop {
            let start = window.len();
            match (&mut reader).take(1 << 16).read_until(b'\n', &mut window) {
                Ok(0) => break,
                Ok(_) => {}
                Err(_) => return false,
            }
            hit |= contains(&window, needle);
            let done = window.last() == Some(&b'\n');
            if done || start == window.len() {
                break;
            }
            window.drain(..window.len() - keep.min(window.len()));
        }
        if hit {
            return false;
        }
    }
}

/// What the record's entries for `prompt_id` show about the turn.
///
/// An entry belongs to the turn when its `turnPromptId` (or, without one,
/// its `promptId`) is `prompt_id`; a compaction summary restates an earlier
/// entry and is skipped. Any entry labelled as not typed wins, then any
/// label the capture never showed for a person; otherwise a typed label, and
/// with no labelled entry at all, unknown. The turn is the session's opening
/// one when an entry of it sits at a `turnIndex` below 2, when its position
/// isn't recorded, or when earlier turns' entries carry its `promptId`, which
/// a copy of another session writes for the prompt that started the copy.
/// When a line naming the turn is too long to read, a not-typed label or a
/// typed label placed after the first turn, read from its other entries,
/// still stands; otherwise the origin is unknown.
///
/// The same pass finds when a person last typed in the session: the last
/// entry, in record order, labelled as typed, outside a subagent's sidechain,
/// a compaction summary and the entries a copy restates (whose `promptId`
/// differs from their `turnPromptId`). Such an entry is placed after the
/// opening turn when its `turnIndex` is 2 or more and it isn't the prompt
/// that opened a copy, which is known only from restated entries written
/// earlier in the record, as a copy writes them. A message a person typed
/// while a turn ran (`is_typed_queued_command`) is such an entry too, placed
/// after the opening turn. Only lines naming the turn or carrying a typed
/// label or a queued command are parsed; an over-long line carrying only one
/// of those is skipped.
///
/// This reads the record alone, as for a session no program prompted; see
/// `turn_from_record_with` for one niwa's ledger may name prompts in.
#[cfg(test)]
pub fn turn_from_record<R: BufRead>(reader: R, prompt_id: &str) -> Turn {
    turn_from_record_with(reader, prompt_id, &Ledger::Empty)
}

/// One record entry labelled as typed, as the clock reads it.
struct TypedEntry {
    at: Typed,
    /// Placed after the opening turn: a typed later turn or a queued command.
    placed: bool,
    /// A queued command rather than a turn's opening entry; no ledger entry
    /// claims one, since a program's prompt starts a turn of its own.
    queued: bool,
    /// The entry starts the turn being decided.
    decided: bool,
    /// The session's host states that a person sent it, so no ledger entry
    /// claims it.
    stated: bool,
}

/// What `turn_from_record` reads, with niwa's `ledger` applied
/// (`question_guard::ledger`): a typed later turn a ledger entry claims is a
/// turn nobody typed, and one in a window holding two or more such turns,
/// or with no readable time while the ledger has entries, is a turn whose
/// origin isn't established. Neither sets the clock. An unreadable ledger
/// claims nothing: every turn reads as the record labels it, as with none.
pub fn turn_from_record_with<R: BufRead>(reader: R, prompt_id: &str, ledger: &Ledger) -> Turn {
    let mut typed = false;
    let mut odd = false;
    let mut not_typed = false;
    let mut later = false;
    let mut first = false;
    let mut copy = false;
    let (mut labelled, mut stated) = (0, 0);
    let mut copies: Vec<String> = Vec::new();
    let mut entries: Vec<TypedEntry> = Vec::new();
    let needles: [&[u8]; 2] = [TYPED_NEEDLE, QUEUED_NEEDLE];
    let complete = scan_lines(reader, prompt_id.as_bytes(), &needles, |line| {
        let Ok(e) = serde_json::from_slice::<Value>(line) else {
            return;
        };
        if is_typed_queued_command(&e) {
            // A message typed while a turn ran: never a session's opening
            // prompt or a dispatch brief, so it counts as placed after the
            // opening turn.
            let at = str_field(&e, "timestamp")
                .and_then(parse_timestamp)
                .map_or(Typed::Unreadable, Typed::At);
            entries.push(TypedEntry {
                at,
                placed: true,
                queued: true,
                decided: false,
                stated: false,
            });
            return;
        }
        if str_field(&e, "type") != Some("user") || is_true(&e, "isCompactSummary") {
            return;
        }
        let pid = str_field(&e, "promptId");
        let restated = str_field(&e, "turnPromptId").is_some_and(|t| Some(t) != pid);
        if restated && e.get("turnOrigin").is_some() {
            if let Some(p) = pid.filter(|p| !copies.iter().any(|c| c == p)) {
                copies.push(p.to_string());
            }
        }
        if !restated
            && !is_true(&e, "isSidechain")
            && classify_entry(&e) == Some(Origin::TypedLabel)
        {
            let at = str_field(&e, "timestamp")
                .and_then(parse_timestamp)
                .map_or(Typed::Unreadable, Typed::At);
            let placed = e
                .get("turnPosition")
                .and_then(|p| p.get("turnIndex"))
                .and_then(Value::as_u64)
                .is_some_and(|i| i >= 2)
                && !pid.is_some_and(|p| copies.iter().any(|c| c == p));
            let decided = str_field(&e, "turnPromptId").or(pid) == Some(prompt_id);
            entries.push(TypedEntry {
                at,
                placed,
                queued: false,
                decided,
                stated: is_host_stated(&e),
            });
        }
        let turn_pid = str_field(&e, "turnPromptId").or(pid);
        if turn_pid != Some(prompt_id) {
            if pid == Some(prompt_id) && e.get("turnOrigin").is_some() {
                copy = true;
            }
            return;
        }
        let Some(origin) = classify_entry(&e) else {
            return;
        };
        labelled += 1;
        stated += usize::from(is_host_stated(&e));
        match origin {
            Origin::NotTyped => not_typed = true,
            Origin::Unknown => odd = true,
            Origin::TypedLabel => typed = true,
        }
        match e
            .get("turnPosition")
            .and_then(|p| p.get("turnIndex"))
            .and_then(Value::as_u64)
        {
            Some(i) if i < 2 => first = true,
            Some(_) => later = true,
            None => {}
        }
    });
    let origin = if !complete {
        // An entry of the turn was too long to read. Keep what the entries
        // already read settled: a not-typed label still denies, and a typed
        // label placed after the first turn still stands. Anything else is
        // unknown.
        if not_typed {
            Origin::NotTyped
        } else if typed && !odd && later && !first && !copy {
            Origin::TypedLabel
        } else {
            return Turn::unknown();
        }
    } else if not_typed {
        Origin::NotTyped
    } else if odd || !typed {
        Origin::Unknown
    } else {
        Origin::TypedLabel
    };
    let (origin, counts) = apply_ledger(origin, &entries, ledger);
    let mut last_typed = Typed::Never;
    let mut last_typed_later = Typed::Never;
    for (e, _) in entries.iter().zip(&counts).filter(|(_, c)| **c) {
        last_typed = e.at;
        if e.placed {
            last_typed_later = e.at;
        }
    }
    Turn {
        origin,
        opening: first || copy || !later,
        last_typed,
        last_typed_later,
        stated: complete && stated > 0 && stated == labelled,
    }
}

/// The turn's origin once `ledger` is applied, and which typed entries still
/// count for the clock: none a ledger entry claims or leaves ambiguous.
fn apply_ledger(origin: Origin, entries: &[TypedEntry], ledger: &Ledger) -> (Origin, Vec<bool>) {
    let mut counts = vec![true; entries.len()];
    let sends = match ledger {
        // The ledger only ever claims a turn as a program's. One that can't
        // be read claims nothing, so it leaves every turn as the record
        // labels it rather than making a typed turn nobody's.
        Ledger::Empty | Ledger::Unreadable => return (origin, counts),
        Ledger::Entries(sends) => sends,
    };
    // The turns a program's prompt could be: typed later turns with a
    // readable time, in time order. The opening turn is never claimed, and
    // neither is one the session's host states a person sent.
    let could_be = |e: &TypedEntry| e.placed && !e.queued && !e.stated;
    let mut candidates: Vec<(i64, usize)> = entries
        .iter()
        .enumerate()
        .filter(|(_, e)| could_be(e))
        .filter_map(|(i, e)| match e.at {
            Typed::At(t) => Some((t, i)),
            _ => None,
        })
        .collect();
    candidates.sort_by_key(|&(t, _)| t);
    let times: Vec<i64> = candidates.iter().map(|&(t, _)| t).collect();
    let (claimed, ambiguous) = ledger::claim(&times, sends);
    let mut decided_claimed = false;
    let mut decided_ambiguous = false;
    for (k, &(_, i)) in candidates.iter().enumerate() {
        if claimed[k] || ambiguous[k] {
            counts[i] = false;
        }
        if entries[i].decided {
            decided_claimed |= claimed[k];
            decided_ambiguous |= ambiguous[k];
        }
    }
    // A typed later turn with no readable time can't be placed against the
    // ledger's windows.
    let decided_unplaced = entries
        .iter()
        .any(|e| e.decided && could_be(e) && !matches!(e.at, Typed::At(_)));
    let origin = match origin {
        Origin::TypedLabel if decided_ambiguous || decided_unplaced => Origin::Unknown,
        Origin::TypedLabel if decided_claimed => Origin::NotTyped,
        o => o,
    };
    (origin, counts)
}

fn contains(hay: &[u8], needle: &[u8]) -> bool {
    !needle.is_empty() && hay.windows(needle.len()).any(|w| w == needle)
}

/// The record path, resolved, when it is a `.jsonl` regular file under the
/// harness's session records (`<harness dir>/projects/`); `None` otherwise,
/// and then nothing is opened.
pub fn checked_record_path(path: &str, harness_dir: Option<&Path>) -> Option<PathBuf> {
    let p = Path::new(path);
    if !p.is_absolute() {
        return None;
    }
    let root = std::fs::canonicalize(harness_dir?.join("projects")).ok()?;
    let resolved = std::fs::canonicalize(p).ok()?;
    if !resolved.starts_with(&root)
        || resolved.extension().and_then(|x| x.to_str()) != Some("jsonl")
    {
        return None;
    }
    if !std::fs::metadata(&resolved).ok()?.is_file() {
        return None;
    }
    Some(resolved)
}

fn read_turn(input: &Value, env: &Env) -> Turn {
    let unknown = Turn::unknown();
    let (Some(path), Some(prompt_id)) = (
        str_field(input, "transcript_path"),
        str_field(input, "prompt_id").filter(|s| !s.is_empty()),
    ) else {
        return unknown;
    };
    let Some(resolved) = checked_record_path(path, env.harness_dir.as_deref()) else {
        return unknown;
    };
    let ledger = ledger::read(env.state_dir.as_deref(), str_field(input, "session_id"));
    match File::open(resolved) {
        Ok(f) => turn_from_record_with(BufReader::with_capacity(1 << 16, f), prompt_id, &ledger),
        Err(_) => unknown,
    }
}

/// True when the call should be denied.
pub fn should_deny(input: &[u8], env: &Env) -> bool {
    if env.off {
        return false;
    }
    let Ok(v) = serde_json::from_slice::<Value>(input) else {
        return false;
    };
    if str_field(&v, "tool_name") != Some(QUESTION_TOOL) {
        return false;
    }
    if str_field(&v, "agent_id").is_some_and(|a| !a.is_empty()) {
        return true;
    }
    // The host shows the prompt to a person, whatever started the turn.
    if names_session(env.host.as_deref(), str_field(&v, "session_id")) {
        return false;
    }
    let turn = read_turn(&v, env);
    !turn_allows_prompt(&turn, env.run_mode, env.dispatch_mode, env.now_ms)
}

/// Whether a question prompt may open in `turn`. `shirabe question render`
/// and `answer` apply the same rule in every run mode
/// (`question::session::person_can_answer`), so a prompt the guard lets open
/// is one whose answer they record.
pub fn turn_allows_prompt(
    turn: &Turn,
    run_mode: RunMode,
    dispatch_mode: DispatchMode,
    now_ms: Option<i64>,
) -> bool {
    match turn.origin {
        // A notification, a hook's continuation, another session's message,
        // a wake-up or a harness notice: allowed while a person who typed in
        // the session may still be there. The dispatch mark doesn't reach it.
        Origin::NotTyped => typed_recently(turn, run_mode, now_ms),
        // A person's later turn, in any session.
        Origin::TypedLabel if !turn.opening => true,
        // The opening turn of a session niwa dispatched for a person to talk
        // to: its brief may ask, whatever the run mode.
        Origin::TypedLabel if dispatch_mode == DispatchMode::Interactive => true,
        // A dispatch brief can't be told from a typed first prompt, and an
        // origin that can't be read is no turn the mark can vouch for.
        Origin::TypedLabel | Origin::Unknown => run_mode != RunMode::Unattended,
    }
}

/// The deny line, one JSON object.
pub fn deny_line() -> String {
    serde_json::json!({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": REASON,
        }
    })
    .to_string()
}

/// Reads the hook input on stdin and prints a deny or nothing. Always exits 0.
pub fn run() -> ExitCode {
    let mut input = Vec::new();
    if std::io::stdin().read_to_end(&mut input).is_err() {
        return ExitCode::SUCCESS;
    }
    if should_deny(&input, &Env::from_process()) {
        println!("{}", deny_line());
    }
    ExitCode::SUCCESS
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn turn_of(rows: &[Value], pid: &str) -> Turn {
        let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
        turn_from_record(text.as_bytes(), pid)
    }

    fn origin_of(rows: &[Value], pid: &str) -> Origin {
        turn_of(rows, pid).origin
    }

    fn typed(pid: &str, index: u64) -> Value {
        json!({"type":"user","promptId":pid,"turnPromptId":pid,"origin":{"kind":"human"},
               "promptSource":"typed","turnOrigin":"human",
               "turnPosition":{"promptIndex":index,"turnIndex":index}})
    }

    #[test]
    fn typed_entry_is_a_typed_label() {
        let e = json!({"type":"user","promptId":"p","origin":{"kind":"human"},"promptSource":"typed","turnOrigin":"human"});
        assert_eq!(origin_of(&[e], "p"), Origin::TypedLabel);
    }

    #[test]
    fn typed_slash_command_has_no_prompt_source() {
        let e =
            json!({"type":"user","promptId":"p","origin":{"kind":"human"},"turnOrigin":"human"});
        assert_eq!(origin_of(&[e], "p"), Origin::TypedLabel);
    }

    #[test]
    fn queued_and_accepted_suggestions_are_typed() {
        for s in ["queued", "suggestion_accepted"] {
            let e = json!({"type":"user","promptId":"p","origin":{"kind":"human"},"promptSource":s,"turnOrigin":"human"});
            assert_eq!(origin_of(&[e], "p"), Origin::TypedLabel, "{s}");
        }
    }

    #[test]
    fn notification_scheduled_peer_and_system_are_not_typed() {
        for e in [
            json!({"type":"user","promptId":"p","origin":{"kind":"task-notification"},"promptSource":"system","turnOrigin":"task_notification"}),
            json!({"type":"user","promptId":"p","promptSource":"system","turnOrigin":"scheduled","isMeta":true}),
            json!({"type":"user","promptId":"p","origin":{"kind":"peer"},"promptSource":"system","turnOrigin":"peer","isMeta":true}),
            json!({"type":"user","promptId":"p","promptSource":"system","turnOrigin":"system","isMeta":true}),
            json!({"type":"user","promptId":"p","turnOrigin":"system"}),
            json!({"type":"user","promptId":"p","turnOrigin":"human","isMeta":true}),
            json!({"type":"user","promptId":"p","turnOrigin":"human","promptSource":"system"}),
        ] {
            assert_eq!(
                origin_of(std::slice::from_ref(&e), "p"),
                Origin::NotTyped,
                "{e}"
            );
        }
    }

    #[test]
    fn hook_row_after_a_typed_entry_is_not_typed() {
        let hook =
            json!({"type":"user","promptId":"p","isMeta":true,"rowSource":"hook","hookText":true});
        assert_eq!(origin_of(&[typed("p", 2), hook], "p"), Origin::NotTyped);
    }

    #[test]
    fn sdk_unseen_and_absent_labels_are_unknown() {
        let sdk = json!({"type":"user","promptId":"p","promptSource":"sdk","turnOrigin":"sdk",
                         "turnPosition":{"promptIndex":0,"turnIndex":1}});
        assert_eq!(origin_of(&[sdk], "p"), Origin::Unknown);
        let odd =
            json!({"type":"user","promptId":"p","origin":{"kind":"robot"},"turnOrigin":"robot"});
        assert_eq!(origin_of(&[odd], "p"), Origin::Unknown);
        let bare = json!({"type":"user","promptId":"p","message":{"content":"x"}});
        assert_eq!(origin_of(&[bare], "p"), Origin::Unknown);
        assert_eq!(origin_of(&[], "p"), Origin::Unknown);
    }

    /// A turn's entry with `labels`, as a session's second prompt.
    fn labelled(labels: Value) -> Value {
        let mut e = json!({"type":"user","promptId":"p","turnPromptId":"p",
                           "turnPosition":{"promptIndex":2,"turnIndex":2}});
        for (k, v) in labels.as_object().unwrap() {
            e[k] = v.clone();
        }
        e
    }

    /// The labels on a message whose host states that a person sent it.
    fn stated_labels() -> Value {
        json!({"turnOrigin":"human","origin":{"kind":"human"},"promptSource":"sdk"})
    }

    fn stated(pid: &str, index: u64) -> Value {
        let mut e = labelled(stated_labels());
        e["promptId"] = json!(pid);
        e["turnPromptId"] = json!(pid);
        e["turnPosition"] = json!({"promptIndex":index,"turnIndex":index});
        e
    }

    /// koto checks a typed reply against its own copy of this rule. These are
    /// the rows of its tests, so the two can't come to differ unnoticed.
    #[test]
    fn kotos_typed_test_rows_get_kotos_verdict() {
        let with = |key: &str, value: Value| {
            let mut labels = stated_labels();
            labels[key] = value;
            labels
        };
        let without = |key: &str| {
            let mut labels = stated_labels();
            labels.as_object_mut().unwrap().remove(key);
            labels
        };
        for labels in [
            json!({"turnOrigin":"human","origin":{"kind":"human"},"promptSource":"typed"}),
            stated_labels(),
        ] {
            assert_eq!(
                classify_entry(&labelled(labels.clone())),
                Some(Origin::TypedLabel),
                "{labels}"
            );
        }
        for labels in [
            json!({"turnOrigin":"task_notification","origin":{"kind":"task-notification"},"promptSource":"system"}),
            json!({"turnOrigin":"scheduled","origin":{"kind":"scheduled"}}),
            json!({"turnOrigin":"peer","origin":{"kind":"peer"}}),
            json!({"turnOrigin":"human","origin":{"kind":"human"},"promptSource":"system"}),
            json!({"turnOrigin":"human","origin":{"kind":"coordinator"},"promptSource":"typed"}),
            json!({"turnOrigin":"human","origin":{"kind":"human"},"promptSource":"typed","isMeta":true}),
            json!({"turnOrigin":"human","origin":{"kind":"human"},"promptSource":"typed","rowSource":"hook"}),
            without("origin"),
            without("turnOrigin"),
            with("origin", Value::Null),
            with("origin", json!("human")),
            with("origin", json!({})),
            with("origin", json!({"kind":null})),
            with("origin", json!({"kind":"peer"})),
            with("turnOrigin", Value::Null),
            with("turnOrigin", json!("peer")),
            with("turnOrigin", json!("scheduled")),
            with("turnOrigin", json!("task_notification")),
            with("turnOrigin", json!("system")),
            with("isMeta", json!(true)),
            with("hookText", json!(true)),
            with("rowSource", json!("hook")),
        ] {
            let e = labelled(labels.clone());
            assert_ne!(classify_entry(&e), Some(Origin::TypedLabel), "{labels}");
            let t = turn_of(&[typed("d", 1), e], "p");
            assert_ne!(t.origin, Origin::TypedLabel, "{labels}");
            assert!(!t.stated, "{labels}");
        }
        // Another way in than `sdk` isn't a host's statement, so an unattended
        // session takes no reply from it.
        for way in [
            json!("typed"),
            json!("queued"),
            json!("suggestion_accepted"),
            Value::Null,
        ] {
            let e = labelled(with("promptSource", way.clone()));
            let t = turn_of(&[typed("d", 1), e], "p");
            assert!(!t.stated, "{way}");
        }
    }

    /// The statement stands in for the typed label and for nothing else.
    #[test]
    fn a_stated_turn_is_placed_as_a_typed_one_is() {
        let t = turn_of(&[typed("d", 1), stated("p", 2)], "p");
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(t.stated && !t.opening);
        assert!(turn_of(&[stated("p", 1)], "p").opening);
        let mut copy = stated("c", 2);
        copy["turnPromptId"] = json!("p");
        assert!(turn_of(&[typed("d", 1), copy, stated("c", 3)], "c").opening);
        let hook = labelled(json!({"rowSource":"hook"}));
        let t = turn_of(&[typed("d", 1), stated("p", 2), hook], "p");
        assert_eq!(t.origin, Origin::NotTyped);
        assert!(!t.stated);
    }

    #[test]
    fn a_turn_is_stated_only_when_every_labelled_entry_is() {
        assert!(!turn_of(&[typed("d", 1), typed("p", 2)], "p").stated);
        assert!(!turn_of(&[stated("p", 2), typed("p", 2)], "p").stated);
        assert!(!Turn::unknown().stated);
        // A tool result carries no label, so it takes nothing away.
        let result = json!({"type":"user","promptId":"p","message":{"content":[]}});
        assert!(turn_of(&[stated("p", 2), result], "p").stated);
        // Nor can a turn that wasn't read whole be one.
        let mut text = format!("{}\n", stated("turn-7f3a", 2));
        text.push_str(&long_row("turn-7f3a"));
        assert!(!turn_from_record(text.as_bytes(), "turn-7f3a").stated);
    }

    #[test]
    fn a_host_names_only_the_session_its_value_equals() {
        assert!(names_session(Some("s-1_A"), Some("s-1_A")));
        let long = "a".repeat(129);
        for (host, id) in [
            (None, Some("s-1")),
            (Some("s-1"), None),
            (None, None),
            (Some(""), Some("")),
            (Some("s-2"), Some("s-1")),
            (Some("S-1"), Some("s-1")),
            (Some(" s-1"), Some("s-1")),
            (Some("s-1\n"), Some("s-1")),
            (Some("s/1"), Some("s/1")),
            (Some(long.as_str()), Some(long.as_str())),
        ] {
            assert!(!names_session(host, id), "{host:?} {id:?}");
        }
        assert_eq!(QUESTION_HOST_VAR, "SHIRABE_QUESTION_HOST");
    }

    #[test]
    fn entries_of_other_turns_are_ignored() {
        let other =
            json!({"type":"user","promptId":"q","origin":{"kind":"peer"},"turnOrigin":"peer"});
        assert_eq!(origin_of(&[other, typed("p", 2)], "p"), Origin::TypedLabel);
    }

    #[test]
    fn position_places_the_turn() {
        assert!(turn_of(&[typed("p", 1)], "p").opening);
        let later = turn_of(&[typed("d", 1), typed("p", 2)], "p");
        assert_eq!(later.origin, Origin::TypedLabel);
        assert!(!later.opening);
        // No recorded position: not placed.
        let e =
            json!({"type":"user","promptId":"p","origin":{"kind":"human"},"turnOrigin":"human"});
        assert!(turn_of(&[e], "p").opening);
    }

    #[test]
    fn a_compaction_summary_does_not_place_the_turn() {
        let summary = json!({"type":"user","promptId":"p","turnPromptId":"p","isCompactSummary":true,
                             "turnOrigin":"human","turnPosition":{"promptIndex":1,"turnIndex":1}});
        let t = turn_of(&[typed("d", 1), typed("p", 2), summary], "p");
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(!t.opening);
    }

    #[test]
    fn the_prompt_that_opened_a_copy_is_an_opening_turn() {
        // A copy restamps the earlier turns' entries with the new promptId and
        // keeps their own in turnPromptId.
        let mut a = typed("c", 1);
        a["turnPromptId"] = json!("d");
        let mut b = typed("c", 2);
        b["turnPromptId"] = json!("e");
        let t = turn_of(&[a.clone(), b.clone(), typed("c", 3)], "c");
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(t.opening);
        // A person's later turn in the copy is placed.
        let t = turn_of(&[a, b, typed("c", 3), typed("f", 4)], "f");
        assert!(!t.opening);
        // The restamped entries don't count as the earlier turn's own.
        let mut first = typed("c", 1);
        first["turnPromptId"] = json!("d");
        assert_eq!(turn_of(&[first], "c").origin, Origin::Unknown);
    }

    fn long_row(id: &str) -> String {
        let pad = "x".repeat(MAX_LINE + 10);
        format!("{{\"type\":\"user\",\"promptId\":\"{id}\",\"pad\":\"{pad}\"}}\n")
    }

    #[test]
    fn an_over_long_line_naming_the_turn_leaves_it_unknown() {
        // Nothing settled before it: a typed first turn stays unknown.
        let mut first = format!("{}\n", typed("turn-7f3a", 1));
        first.push_str(&long_row("turn-7f3a"));
        let t = turn_from_record(first.as_bytes(), "turn-7f3a");
        assert_eq!(t.origin, Origin::Unknown);
        assert!(t.opening);
        // A line naming another turn is skipped without being buffered.
        let mut text = format!("{}\n", typed("turn-7f3a", 2));
        text.push_str(&long_row("turn-0c9e"));
        let t = turn_from_record(text.as_bytes(), "turn-7f3a");
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(!t.opening);
        // A match split across the pieces the scan reads is still found.
        let split = format!(
            "{{\"pad\":\"{}\",\"promptId\":\"turn-7f3a\"}}\n",
            "y".repeat(MAX_LINE + (1 << 16) - 3)
        );
        let mut s = format!("{}\n", typed("turn-7f3a", 1));
        s.push_str(&split);
        assert_eq!(
            turn_from_record(s.as_bytes(), "turn-7f3a").origin,
            Origin::Unknown
        );
    }

    #[test]
    fn an_over_long_line_keeps_a_typed_later_turn() {
        // A person's later turn holding a large tool result is still theirs.
        let mut text = format!("{}\n{}\n", typed("turn-d0", 1), typed("turn-7f3a", 2));
        text.push_str(&long_row("turn-7f3a"));
        let t = turn_from_record(text.as_bytes(), "turn-7f3a");
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(!t.opening);
    }

    #[test]
    fn an_over_long_line_keeps_a_not_typed_label() {
        let notice = json!({"type":"user","promptId":"turn-7f3a","turnOrigin":"task_notification",
                            "origin":{"kind":"task-notification"},"promptSource":"system",
                            "turnPosition":{"promptIndex":1,"turnIndex":2}});
        let mut text = format!("{notice}\n");
        text.push_str(&long_row("turn-7f3a"));
        let t = turn_from_record(text.as_bytes(), "turn-7f3a");
        assert_eq!(t.origin, Origin::NotTyped);
    }

    #[test]
    fn a_position_below_two_is_an_opening_turn() {
        let t = turn_of(&[typed("p", 0)], "p");
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(t.opening);
    }

    fn env(m: RunMode) -> Env {
        Env {
            off: false,
            run_mode: m,
            dispatch_mode: DispatchMode::Unmarked,
            harness_dir: None,
            now_ms: Some(NOW),
            state_dir: None,
            host: None,
        }
    }

    fn marked(m: RunMode) -> Env {
        Env {
            dispatch_mode: DispatchMode::Interactive,
            ..env(m)
        }
    }

    /// 2026-11-30T12:00:00.000Z.
    const NOW: i64 = 1_796_040_000_000;
    const MIN: i64 = 60_000;

    fn stamp(ms: i64) -> String {
        // Inverse of parse_timestamp's day count, for the tests only.
        let days = ms.div_euclid(86_400_000);
        let rem = ms.rem_euclid(86_400_000);
        let z = days + 719_468;
        let era = z.div_euclid(146_097);
        let doe = z - era * 146_097;
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
        let mp = (5 * doy + 2) / 153;
        let d = doy - (153 * mp + 2) / 5 + 1;
        let m = if mp < 10 { mp + 3 } else { mp - 9 };
        let y = yoe + era * 400 + i64::from(m <= 2);
        format!(
            "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}.{:03}Z",
            rem / 3_600_000,
            rem / 60_000 % 60,
            rem / 1000 % 60,
            rem % 1000
        )
    }

    fn typed_at(pid: &str, index: u64, ms: i64) -> Value {
        let mut e = typed(pid, index);
        e["timestamp"] = json!(stamp(ms));
        e
    }

    fn notice(pid: &str, index: u64) -> Value {
        json!({"type":"user","promptId":pid,"turnPromptId":pid,"turnOrigin":"task_notification",
               "origin":{"kind":"task-notification"},"promptSource":"system",
               "turnPosition":{"promptIndex":1,"turnIndex":index},"timestamp":stamp(NOW)})
    }

    fn recent(rows: &[Value], pid: &str, m: RunMode) -> bool {
        let t = turn_of(rows, pid);
        assert_eq!(t.origin, Origin::NotTyped);
        typed_recently(&t, m, Some(NOW))
    }

    #[test]
    fn timestamps_parse_in_the_record_form_only() {
        assert_eq!(parse_timestamp("2026-11-30T12:00:00.000Z"), Some(NOW));
        assert_eq!(parse_timestamp("2026-11-30T12:00:00Z"), Some(NOW));
        assert_eq!(parse_timestamp("2026-11-30T12:00:00.5Z"), Some(NOW + 500));
        assert_eq!(parse_timestamp("1970-01-01T00:00:00.000Z"), Some(0));
        assert_eq!(
            parse_timestamp("2024-02-29T00:00:00.000Z"),
            Some(1_709_164_800_000)
        );
        for bad in [
            "",
            "NOTIFY-TEXT-11",
            "2026-11-30 12:00:00.000Z",
            "2026-11-30T12:00:00.000",
            "2026-11-30T12:00:00.000+00:00",
            "2026-13-01T00:00:00.000Z",
            "2025-02-29T00:00:00.000Z",
            "2026-11-30T24:00:00.000Z",
            "2026-11-30T12:00:00.Z",
            "2026-11-30T12:00:00.0000000000Z",
            "+026-11-30T12:00:00.000Z",
        ] {
            assert_eq!(parse_timestamp(bad), None, "{bad}");
        }
        for ms in [0, NOW, NOW + 59_999, 951_782_400_000] {
            assert_eq!(parse_timestamp(&stamp(ms)), Some(ms), "{}", stamp(ms));
        }
    }

    #[test]
    fn a_notice_soon_after_a_later_typed_turn_is_allowed_in_any_run_mode() {
        let rows = [
            typed("d", 1),
            typed_at("p", 2, NOW - 2 * MIN),
            notice("n", 3),
        ];
        for m in [RunMode::Unattended, RunMode::Attended, RunMode::Unknown] {
            assert!(recent(&rows, "n", m), "{m:?}");
        }
        // At the bound, and just past it.
        let edge = [
            typed("d", 1),
            typed_at("p", 2, NOW - PATIENCE_MS),
            notice("n", 3),
        ];
        assert!(recent(&edge, "n", RunMode::Unattended));
        let past = [
            typed("d", 1),
            typed_at("p", 2, NOW - PATIENCE_MS - 1),
            notice("n", 3),
        ];
        assert!(!recent(&past, "n", RunMode::Unattended));
    }

    #[test]
    fn the_latest_typed_entry_sets_the_clock() {
        // A recent turn after an old one counts; an old turn after a recent
        // one in record order is the latest, and is too old.
        let rows = [
            typed("d", 1),
            typed_at("a", 2, NOW - 40 * MIN),
            typed_at("b", 3, NOW - MIN),
            notice("n", 4),
        ];
        assert!(recent(&rows, "n", RunMode::Unattended));
        let rows = [
            typed("d", 1),
            typed_at("a", 2, NOW - MIN),
            typed_at("b", 3, NOW - 40 * MIN),
            notice("n", 4),
        ];
        assert!(!recent(&rows, "n", RunMode::Unattended));
    }

    /// A message typed while a turn ran, as the harness records it: an
    /// attachment entry, `attachment` merged into a `queued_command`.
    fn queued(attachment: Value, ms: i64) -> Value {
        let mut a = json!({"type":"queued_command","prompt":"x","commandMode":"prompt",
                           "timestamp":stamp(ms)});
        for (k, v) in attachment.as_object().unwrap() {
            a[k] = v.clone();
        }
        json!({"type":"attachment","isSidechain":false,"attachment":a,"timestamp":stamp(ms)})
    }

    fn human() -> Value {
        json!({"origin":{"kind":"human"}})
    }

    #[test]
    fn a_human_queued_command_sets_the_clock_at_its_time() {
        // Typed into a turn another session's message started, after the
        // session's first turn, as in the reported denial.
        let rows = [typed("d", 1), notice("n", 2), queued(human(), NOW - MIN)];
        let t = turn_of(&rows, "n");
        assert_eq!(t.origin, Origin::NotTyped);
        assert_eq!(t.last_typed, Typed::At(NOW - MIN));
        assert_eq!(t.last_typed_later, Typed::At(NOW - MIN));
        for m in [RunMode::Unattended, RunMode::Attended, RunMode::Unknown] {
            assert!(recent(&rows, "n", m), "{m:?}");
            assert!(
                turn_allows_prompt(&t, m, DispatchMode::Unmarked, Some(NOW)),
                "{m:?}"
            );
        }
        // Only while it is recent, and only with a readable time.
        let old = [notice("n", 2), queued(human(), NOW - PATIENCE_MS - 1)];
        assert!(!recent(&old, "n", RunMode::Unattended));
        let mut bad = queued(human(), NOW);
        bad["timestamp"] = json!("QUEUED-TEXT-1");
        let t = turn_of(&[notice("n", 2), bad], "n");
        assert_eq!(t.last_typed_later, Typed::Unreadable);
        assert!(!typed_recently(&t, RunMode::Unattended, Some(NOW)));
    }

    #[test]
    fn the_latest_typed_entry_or_queued_command_sets_the_clock() {
        let rows = [
            typed_at("a", 2, NOW - MIN),
            queued(human(), NOW - 40 * MIN),
            notice("n", 3),
        ];
        assert!(!recent(&rows, "n", RunMode::Unattended));
        let rows = [
            queued(human(), NOW - 40 * MIN),
            typed_at("a", 2, NOW - MIN),
            notice("n", 3),
        ];
        assert!(recent(&rows, "n", RunMode::Unattended));
    }

    #[test]
    fn a_human_queued_command_weighs_no_more_than_a_typed_later_turn() {
        // It starts no turn: a typed opening turn, a dispatch brief among
        // them, is still refused in an unattended session.
        let rows = [typed("d", 1), queued(human(), NOW - MIN)];
        let t = turn_of(&rows, "d");
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(t.opening);
        assert!(!turn_allows_prompt(
            &t,
            RunMode::Unattended,
            DispatchMode::Unmarked,
            Some(NOW)
        ));
        // Nor does it change the origin of a turn that can't be read.
        assert_eq!(
            turn_of(&[queued(human(), NOW)], "p").origin,
            Origin::Unknown
        );
    }

    #[test]
    fn a_queued_command_nobody_typed_sets_no_clock() {
        for (what, attachment) in [
            (
                "notification",
                json!({"origin":{"kind":"task-notification","producer":"session-task"},
                       "commandMode":"task-notification"}),
            ),
            (
                "peer",
                json!({"origin":{"kind":"peer","from":"x","body":"y"},"isMeta":true}),
            ),
            ("coordinator", json!({"origin":{"kind":"coordinator"}})),
            (
                "auto-continuation",
                json!({"origin":{"kind":"auto-continuation"}}),
            ),
            ("scheduled", json!({"origin":{"kind":"scheduled"}})),
            ("dispatch", json!({"origin":{"kind":"dispatch"}})),
            ("system", json!({"origin":{"kind":"system"}})),
            ("no origin", json!({})),
            ("null origin", json!({"origin":null})),
            ("origin without a kind", json!({"origin":{}})),
            ("origin as text", json!({"origin":"human"})),
            ("kind in another case", json!({"origin":{"kind":"Human"}})),
            ("kind not text", json!({"origin":{"kind":["human"]}})),
            (
                "human, a hook's row",
                json!({"origin":{"kind":"human"},"rowSource":"hook"}),
            ),
            (
                "human, hook text",
                json!({"origin":{"kind":"human"},"hookText":true}),
            ),
            (
                "human, a harness notice",
                json!({"origin":{"kind":"human"},"isMeta":true}),
            ),
        ] {
            let rows = [notice("n", 2), queued(attachment, NOW)];
            let t = turn_of(&rows, "n");
            assert_eq!(t.last_typed, Typed::Never, "{what}");
            assert_eq!(t.last_typed_later, Typed::Never, "{what}");
            assert!(!recent(&rows, "n", RunMode::Attended), "{what}");
        }
        // The same marks on the entry rather than its attachment, a
        // subagent's sidechain, and an entry that isn't an attachment.
        let mut variants = Vec::new();
        for (k, v) in [
            ("rowSource", json!("hook")),
            ("hookText", json!(true)),
            ("isMeta", json!(true)),
            ("isSidechain", json!(true)),
            ("type", json!("user")),
        ] {
            let mut e = queued(human(), NOW);
            e[k] = v;
            variants.push((k, e));
        }
        for (what, e) in variants {
            let t = turn_of(&[notice("n", 2), e], "n");
            assert_eq!(t.last_typed, Typed::Never, "{what}");
        }
    }

    #[test]
    fn an_opening_typed_turn_counts_only_outside_an_unattended_session() {
        let rows = [typed_at("d", 1, NOW - MIN), notice("n", 2)];
        assert!(!recent(&rows, "n", RunMode::Unattended));
        assert!(recent(&rows, "n", RunMode::Attended));
        assert!(recent(&rows, "n", RunMode::Unknown));
        // A later turn with no recorded position isn't placed either.
        let mut bare = typed_at("p", 2, NOW - MIN);
        bare.as_object_mut().unwrap().remove("turnPosition");
        assert!(!recent(
            &[typed("d", 1), bare, notice("n", 3)],
            "n",
            RunMode::Unattended
        ));
    }

    #[test]
    fn no_readable_time_or_clock_is_not_recent() {
        let mut no_time = typed("p", 2);
        no_time["timestamp"] = json!("NOTIFY-TEXT-11");
        assert!(!recent(
            &[typed("d", 1), no_time, notice("n", 3)],
            "n",
            RunMode::Attended
        ));
        assert!(!recent(
            &[typed("d", 1), typed("p", 2), notice("n", 3)],
            "n",
            RunMode::Attended
        ));
        // An unreadable latest entry is not rescued by an older readable one.
        let mut bad = typed("q", 3);
        bad["timestamp"] = json!(17);
        let rows = [
            typed("d", 1),
            typed_at("p", 2, NOW - MIN),
            bad,
            notice("n", 4),
        ];
        assert!(!recent(&rows, "n", RunMode::Attended));
        // Further ahead of the hook's clock than the skew allows.
        let ahead = [
            typed("d", 1),
            typed_at("p", 2, NOW + CLOCK_SKEW_MS + 1),
            notice("n", 3),
        ];
        assert!(!recent(&ahead, "n", RunMode::Attended));
        let near = [
            typed("d", 1),
            typed_at("p", 2, NOW + CLOCK_SKEW_MS),
            notice("n", 3),
        ];
        assert!(recent(&near, "n", RunMode::Attended));
        // No clock.
        let rows = [typed("d", 1), typed_at("p", 2, NOW - MIN), notice("n", 3)];
        assert!(!typed_recently(
            &turn_of(&rows, "n"),
            RunMode::Attended,
            None
        ));
    }

    #[test]
    fn a_hook_continuation_of_a_recent_typed_turn_is_allowed() {
        let hook = json!({"type":"user","promptId":"p","isMeta":true,"rowSource":"hook","hookText":true,
                          "timestamp":stamp(NOW)});
        let rows = [typed("d", 1), typed_at("p", 2, NOW - 3 * MIN), hook.clone()];
        assert!(recent(&rows, "p", RunMode::Unattended));
        // Continuing a dispatch brief in an unattended session is not.
        let rows = [typed_at("d", 1, NOW - MIN), {
            let mut h = hook;
            h["promptId"] = json!("d");
            h
        }];
        assert!(!recent(&rows, "d", RunMode::Unattended));
    }

    #[test]
    fn restated_summarised_and_sidechain_entries_do_not_count() {
        // A copy restates the earlier turns with the new promptId and keeps
        // their own in turnPromptId; the prompt that opened the copy is an
        // opening turn.
        let mut a = typed_at("c", 1, NOW - MIN);
        a["turnPromptId"] = json!("d");
        let mut b = typed_at("c", 2, NOW - MIN);
        b["turnPromptId"] = json!("e");
        let rows = [a, b, typed_at("c", 3, NOW - MIN), notice("n", 4)];
        assert!(!recent(&rows, "n", RunMode::Unattended));
        assert!(recent(&rows, "n", RunMode::Attended));
        let mut summary = typed_at("p", 2, NOW - MIN);
        summary["isCompactSummary"] = json!(true);
        assert!(!recent(
            &[typed("d", 1), summary, notice("n", 3)],
            "n",
            RunMode::Unattended
        ));
        let mut side = typed_at("p", 2, NOW - MIN);
        side["isSidechain"] = json!(true);
        assert!(!recent(
            &[typed("d", 1), side, notice("n", 3)],
            "n",
            RunMode::Unattended
        ));
    }

    #[test]
    fn an_over_long_typed_line_is_skipped_for_the_clock() {
        let mut text = String::new();
        for r in [typed("d", 1), typed_at("p", 2, NOW - MIN)] {
            text.push_str(&format!("{r}\n"));
        }
        let pad = "x".repeat(MAX_LINE + 10);
        text.push_str(&format!(
            "{{\"type\":\"user\",\"promptId\":\"q\",\"turnOrigin\":\"human\",\"pad\":\"{pad}\"}}\n"
        ));
        // The turn's id must not occur in the long line, which is scanned for
        // it byte for byte; real ids are long and unique.
        text.push_str(&format!("{}\n", notice("NOTICE-ID-4", 4)));
        let t = turn_from_record(text.as_bytes(), "NOTICE-ID-4");
        assert_eq!(t.origin, Origin::NotTyped);
        assert_eq!(t.last_typed_later, Typed::At(NOW - MIN));
    }

    #[test]
    fn decision_on_a_notice_follows_the_clock() {
        let h = std::env::temp_dir().join(format!("shirabe-qg-unit-{}", std::process::id()));
        let dir = h.join("projects/p");
        std::fs::create_dir_all(&dir).unwrap();
        let rec = dir.join("r.jsonl");
        let input = format!(
            r#"{{"tool_name":"AskUserQuestion","prompt_id":"n","transcript_path":"{}"}}"#,
            rec.display()
        );
        let at = |e: &Env, typed_ms: i64| {
            let rows = [typed("d", 1), typed_at("p", 2, typed_ms), notice("n", 3)];
            let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
            std::fs::write(&rec, text).unwrap();
            should_deny(input.as_bytes(), e)
        };
        let e = Env {
            harness_dir: Some(h.clone()),
            ..env(RunMode::Unattended)
        };
        assert!(!at(&e, NOW - 5 * MIN));
        assert!(at(&e, NOW - 40 * MIN));
        let off = Env {
            off: true,
            ..e.clone()
        };
        assert!(!at(&off, NOW - 40 * MIN));
        // A subagent's call is denied however recent the typing.
        let sub = format!(
            r#"{{"tool_name":"AskUserQuestion","agent_id":"a","prompt_id":"n","transcript_path":"{}"}}"#,
            rec.display()
        );
        at(&e, NOW - MIN);
        assert!(should_deny(sub.as_bytes(), &e));
        let _ = std::fs::remove_dir_all(&h);
    }

    #[test]
    fn decision_without_a_record_follows_the_run_mode() {
        let input = br#"{"tool_name":"AskUserQuestion","prompt_id":"p","transcript_path":"/nonexistent/x.jsonl"}"#;
        assert!(should_deny(input, &env(RunMode::Unattended)));
        assert!(!should_deny(input, &env(RunMode::Attended)));
        assert!(!should_deny(input, &env(RunMode::Unknown)));
    }

    #[test]
    fn other_tools_and_bad_input_get_no_decision() {
        let e = env(RunMode::Unattended);
        assert!(!should_deny(b"", &e));
        assert!(!should_deny(b"not json", &e));
        assert!(!should_deny(br#"{"prompt_id":"p"}"#, &e));
        assert!(!should_deny(br#"{"tool_name":"Bash","agent_id":"a"}"#, &e));
    }

    #[test]
    fn subagent_call_is_denied_and_off_switch_wins() {
        let input = br#"{"tool_name":"AskUserQuestion","agent_id":"a1"}"#;
        let on = env(RunMode::Attended);
        assert!(should_deny(input, &on));
        let off = Env { off: true, ..on };
        assert!(!should_deny(input, &off));
    }

    #[test]
    fn dispatch_mode_is_interactive_only_for_the_exact_value() {
        assert_eq!(
            DispatchMode::from_value(Some("interactive")),
            DispatchMode::Interactive
        );
        for v in [
            None,
            Some("auto"),
            Some("Interactive"),
            Some("INTERACTIVE"),
            Some("1"),
            Some(""),
            Some(" interactive"),
            Some("interactive\n"),
        ] {
            assert_eq!(DispatchMode::from_value(v), DispatchMode::Unmarked, "{v:?}");
        }
        assert_eq!(DISPATCH_MODE_VAR, "NIWA_DISPATCH_MODE");
    }

    /// The guard's three opening cases, each a typed-label turn: a
    /// `turnIndex` below 2 (a dispatch brief), the prompt that opened a copy
    /// of another session, and a typed entry with no recorded position.
    fn opening_turns() -> Vec<(&'static str, Turn)> {
        let mut a = typed("c", 1);
        a["turnPromptId"] = json!("d");
        let mut b = typed("c", 2);
        b["turnPromptId"] = json!("e");
        let mut bare = typed("p", 2);
        bare.as_object_mut().unwrap().remove("turnPosition");
        let cases = vec![
            ("dispatch brief", turn_of(&[typed("p", 1)], "p")),
            (
                "copy's opening prompt",
                turn_of(&[a, b, typed("c", 3)], "c"),
            ),
            ("no recorded position", turn_of(&[typed("d", 1), bare], "p")),
        ];
        for (what, t) in &cases {
            assert_eq!(t.origin, Origin::TypedLabel, "{what}");
            assert!(t.opening, "{what}");
        }
        cases
    }

    #[test]
    fn a_marked_dispatch_allows_a_typed_opening_turn_in_any_run_mode() {
        for (what, t) in opening_turns() {
            for m in [RunMode::Unattended, RunMode::Attended, RunMode::Unknown] {
                assert!(
                    turn_allows_prompt(&t, m, DispatchMode::Interactive, Some(NOW)),
                    "{what} {m:?}"
                );
            }
            // Unmarked, the opening turn follows the run mode, as before.
            assert!(
                !turn_allows_prompt(&t, RunMode::Unattended, DispatchMode::Unmarked, Some(NOW)),
                "{what}"
            );
            assert!(
                turn_allows_prompt(&t, RunMode::Attended, DispatchMode::Unmarked, Some(NOW)),
                "{what}"
            );
        }
    }

    #[test]
    fn the_mark_reaches_no_turn_but_the_typed_opening_one() {
        let i = DispatchMode::Interactive;
        // A notice after only the opening turn still needs a later typed
        // entry, and one older than the patience is still too old.
        let t = turn_of(&[typed_at("d", 1, NOW - MIN), notice("n", 2)], "n");
        assert_eq!(t.origin, Origin::NotTyped);
        assert!(!turn_allows_prompt(&t, RunMode::Unattended, i, Some(NOW)));
        let t = turn_of(
            &[
                typed("d", 1),
                typed_at("p", 2, NOW - 40 * MIN),
                notice("n", 3),
            ],
            "n",
        );
        assert!(!turn_allows_prompt(&t, RunMode::Unattended, i, Some(NOW)));
        // A turn whose origin can't be read still follows the run mode.
        let sdk = json!({"type":"user","promptId":"p","promptSource":"sdk","turnOrigin":"sdk",
                         "turnPosition":{"promptIndex":0,"turnIndex":1}});
        for t in [turn_of(&[sdk], "p"), Turn::unknown()] {
            assert_eq!(t.origin, Origin::Unknown);
            assert!(!turn_allows_prompt(&t, RunMode::Unattended, i, Some(NOW)));
            assert!(turn_allows_prompt(&t, RunMode::Attended, i, Some(NOW)));
        }
        // A person's later turn is allowed with or without the mark.
        let t = turn_of(&[typed("d", 1), typed("p", 2)], "p");
        for d in [DispatchMode::Interactive, DispatchMode::Unmarked] {
            assert!(turn_allows_prompt(&t, RunMode::Unattended, d, Some(NOW)));
        }
    }

    #[test]
    fn a_marked_session_still_denies_a_subagent_and_an_unread_record() {
        let e = marked(RunMode::Unattended);
        let sub = br#"{"tool_name":"AskUserQuestion","agent_id":"a1","prompt_id":"p"}"#;
        assert!(should_deny(sub, &e));
        let missing = br#"{"tool_name":"AskUserQuestion","prompt_id":"p","transcript_path":"/nonexistent/x.jsonl"}"#;
        assert!(should_deny(missing, &e));
        // The off switch still wins over everything.
        let off = Env { off: true, ..e };
        assert!(!should_deny(sub, &off));
        assert!(!should_deny(missing, &off));
    }

    #[test]
    fn decision_on_a_dispatch_brief_follows_the_mark() {
        let h = std::env::temp_dir().join(format!("shirabe-qg-mark-{}", std::process::id()));
        let dir = h.join("projects/p");
        std::fs::create_dir_all(&dir).unwrap();
        let rec = dir.join("r.jsonl");
        std::fs::write(&rec, format!("{}\n", typed("d", 1))).unwrap();
        let input = format!(
            r#"{{"tool_name":"AskUserQuestion","prompt_id":"d","transcript_path":"{}"}}"#,
            rec.display()
        );
        let at = |e: Env| {
            should_deny(
                input.as_bytes(),
                &Env {
                    harness_dir: Some(h.clone()),
                    ..e
                },
            )
        };
        assert!(!at(marked(RunMode::Unattended)));
        assert!(at(env(RunMode::Unattended)));
        assert!(!at(env(RunMode::Attended)));
        let _ = std::fs::remove_dir_all(&h);
    }

    #[test]
    fn reason_names_raise_and_pending_once_each_in_order() {
        assert_eq!(REASON.matches("shirabe question raise").count(), 1);
        assert_eq!(REASON.matches("shirabe:pending").count(), 1);
        assert_eq!(REASON.matches("niwa dispatch --interactive").count(), 1);
        let at = |s: &str| REASON.find(s).unwrap_or_else(|| panic!("{s:?} missing"));
        let order = [
            at("no person is known to have typed in this session in the last 30 minutes"),
            at("Do not open a question prompt again in this turn"),
            at("Say in plain text what is waiting on the person and let them type"),
            at("a question prompt opens in the next turn they type"),
            at("shirabe question raise"),
            at("continue with work that does not depend on the answer"),
            at("end your turn when none is left"),
            at("only when its dispatch marked the session interactive (niwa dispatch --interactive)"),
            at("say in your text that the dispatch may have lacked that mark"),
            at("/shirabe:pending"),
            at("SHIRABE_PRE_ACTION_HOOK to off"),
        ];
        assert!(order.windows(2).all(|w| w[0] < w[1]), "{order:?}");
        assert!(REASON.starts_with(
            "A question prompt was denied because nobody may be there to answer it: \
no person is known to have typed in this session in the last 30 minutes, or a subagent made the call. "
        ));
        assert!(!REASON.contains('\n'));
    }

    #[test]
    fn reason_states_the_patience_the_guard_applies() {
        assert_eq!(PATIENCE_MS % MIN, 0);
        let said = format!("in the last {} minutes", PATIENCE_MS / MIN);
        assert!(REASON.contains(&said), "{said}");
    }

    // -----------------------------------------------------------------------
    // niwa's wake ledger

    fn turn_with(rows: &[Value], pid: &str, ledger: &Ledger) -> Turn {
        let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
        turn_from_record_with(text.as_bytes(), pid, ledger)
    }

    fn sends(at: &[i64]) -> Ledger {
        Ledger::Entries(at.iter().map(|&t| ledger::Send::prompt(t)).collect())
    }

    fn allows(t: &Turn, m: RunMode) -> bool {
        turn_allows_prompt(t, m, DispatchMode::Unmarked, Some(NOW))
    }

    #[test]
    fn a_turn_the_ledger_claims_is_one_nobody_typed() {
        // niwa's observer recorded its wake a second before the woken turn.
        let rows = [typed("d", 1), typed_at("w", 2, NOW - MIN)];
        let t = turn_with(&rows, "w", &sends(&[NOW - MIN - 1000]));
        assert_eq!(t.origin, Origin::NotTyped);
        assert!(!t.opening);
        assert!(!allows(&t, RunMode::Unattended));
        // The same turn with no ledger entry is a person's.
        let t = turn_with(&rows, "w", &Ledger::Empty);
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(allows(&t, RunMode::Unattended));
    }

    /// niwa's ledger lists every resume, also one a person's message came
    /// with, and the host's statement is about that very message.
    #[test]
    fn a_stated_turn_after_a_resume_is_the_persons_whatever_the_ledger_claims() {
        let stated_at = |pid: &str, index: u64, ms: i64| {
            let mut e = stated(pid, index);
            e["timestamp"] = json!(stamp(ms));
            e
        };
        let claim = sends(&[NOW - MIN - 1000]);
        let rows = [typed("d", 1), stated_at("p", 2, NOW - MIN)];
        let t = turn_with(&rows, "p", &claim);
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(t.stated);
        assert_eq!(t.last_typed_later, Typed::At(NOW - MIN));
        assert!(allows(&t, RunMode::Unattended));
        // Beside a woken turn in one window, only the woken one is claimed.
        let rows = [
            typed("d", 1),
            typed_at("w", 2, NOW - MIN - 500),
            stated_at("p", 3, NOW - MIN),
        ];
        assert_eq!(turn_with(&rows, "w", &claim).origin, Origin::NotTyped);
        assert_eq!(turn_with(&rows, "p", &claim).origin, Origin::TypedLabel);
        // Nor does a missing time leave it open whose turn it is.
        let rows = [typed("d", 1), stated("p", 2)];
        assert_eq!(turn_with(&rows, "p", &claim).origin, Origin::TypedLabel);
    }

    #[test]
    fn a_claimed_turn_starts_no_clock() {
        // A notice after a wake, with nobody typing: denied, where the same
        // record with no ledger allows it on the wake's time.
        let rows = [
            typed("d", 1),
            typed_at("w", 2, NOW - 2 * MIN),
            notice("n", 3),
        ];
        let claimed = turn_with(&rows, "n", &sends(&[NOW - 2 * MIN]));
        assert_eq!(claimed.last_typed_later, Typed::Never);
        assert!(!allows(&claimed, RunMode::Unattended));
        let plain = turn_with(&rows, "n", &Ledger::Empty);
        assert_eq!(plain.last_typed_later, Typed::At(NOW - 2 * MIN));
        assert!(allows(&plain, RunMode::Unattended));
        // A person's earlier turn still sets the clock past a later wake.
        let rows = [
            typed("d", 1),
            typed_at("p", 2, NOW - 10 * MIN),
            typed_at("w", 3, NOW - 2 * MIN),
        ];
        let t = turn_with(&rows, "w", &sends(&[NOW - 2 * MIN - 500]));
        assert_eq!(t.origin, Origin::NotTyped);
        assert_eq!(t.last_typed_later, Typed::At(NOW - 10 * MIN));
        assert!(allows(&t, RunMode::Unattended));
    }

    #[test]
    fn a_typed_turn_outside_every_window_is_a_persons() {
        let rows = [typed("d", 1), typed_at("p", 2, NOW - MIN)];
        // The entry's window ended before the turn.
        let t = turn_with(&rows, "p", &sends(&[NOW - 10 * MIN]));
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(allows(&t, RunMode::Unattended));
        // The entry was written after the turn.
        let t = turn_with(&rows, "p", &sends(&[NOW]));
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(allows(&t, RunMode::Unattended));
        // The window's one turn is the wake; a person's turn after it isn't
        // claimed by an entry already used.
        let rows = [
            typed("d", 1),
            typed_at("w", 2, NOW - 10 * MIN),
            typed_at("p", 3, NOW - MIN),
        ];
        let t = turn_with(&rows, "p", &sends(&[NOW - 10 * MIN - 1000]));
        assert_eq!(t.origin, Origin::TypedLabel);
        assert_eq!(t.last_typed_later, Typed::At(NOW - MIN));
    }

    #[test]
    fn the_claim_window_is_closed_at_120_seconds() {
        let s = NOW - 5 * MIN;
        let at = |ms: i64| {
            let rows = [typed("d", 1), typed_at("p", 2, ms)];
            turn_with(&rows, "p", &sends(&[s])).origin
        };
        assert_eq!(at(s), Origin::NotTyped);
        assert_eq!(at(s + ledger::CLAIM_WINDOW_MS), Origin::NotTyped);
        assert_eq!(at(s + ledger::CLAIM_WINDOW_MS + 1), Origin::TypedLabel);
        assert_eq!(at(s - 1), Origin::TypedLabel);
        assert_eq!(ledger::CLAIM_WINDOW_MS, 120_000);
    }

    #[test]
    fn a_window_holding_two_typed_turns_leaves_both_unknown() {
        let s = NOW - 5 * MIN;
        let rows = [
            typed("d", 1),
            typed_at("a", 2, s + 1000),
            typed_at("b", 3, s + 2000),
        ];
        for pid in ["a", "b"] {
            let t = turn_with(&rows, pid, &sends(&[s]));
            assert_eq!(t.origin, Origin::Unknown, "{pid}");
            assert!(!allows(&t, RunMode::Unattended), "{pid}");
            assert!(allows(&t, RunMode::Attended), "{pid}");
            assert_eq!(t.last_typed_later, Typed::Never, "{pid}");
        }
    }

    #[test]
    fn a_typed_turn_with_no_time_is_unknown_beside_a_ledger() {
        let mut bare = typed("p", 2);
        bare["timestamp"] = Value::Null;
        let rows = [typed("d", 1), bare];
        assert_eq!(
            turn_with(&rows, "p", &sends(&[NOW - 100 * MIN])).origin,
            Origin::Unknown
        );
        assert_eq!(
            turn_with(&rows, "p", &Ledger::Empty).origin,
            Origin::TypedLabel
        );
    }

    #[test]
    fn an_unreadable_ledger_leaves_a_typed_turn_a_persons() {
        // The ledger only claims turns as a program's: not being able to read
        // it hides no person, so a typed later turn still counts and still
        // sets the clock, exactly as with no ledger.
        let rows = [typed("d", 1), typed_at("p", 2, NOW - MIN)];
        let t = turn_with(&rows, "p", &Ledger::Unreadable);
        assert_eq!(t, turn_with(&rows, "p", &Ledger::Empty));
        assert_eq!(t.origin, Origin::TypedLabel);
        assert_eq!(t.last_typed_later, Typed::At(NOW - MIN));
        assert!(allows(&t, RunMode::Unattended));
        assert!(allows(&t, RunMode::Attended));
        let rows = [typed("d", 1), typed_at("p", 2, NOW - MIN), notice("n", 3)];
        let t = turn_with(&rows, "n", &Ledger::Unreadable);
        assert_eq!(t, turn_with(&rows, "n", &Ledger::Empty));
        assert_eq!(t.origin, Origin::NotTyped);
        assert_eq!(t.last_typed_later, Typed::At(NOW - MIN));
        assert!(allows(&t, RunMode::Unattended));
    }

    #[test]
    fn a_v2_state_file_with_an_outside_resume_lets_a_typed_turn_through() {
        // The state file niwa's resumed-turn hook writes: a lone hook entry
        // whose window holds no typed turn claims nothing, so the person's
        // turn after it is theirs.
        let sid = "6b1f2a40-5c3e-4d1a-9e2b-0c4d5e6f7a8b";
        let at = |ms: i64| {
            let s = stamp(ms);
            format!(r#"{{"at":"{s}","kind":"outside-resume"}}"#)
        };
        let file = format!(
            r#"{{"schema":"niwa.session-state/v2","session_id":"{sid}","ledger":[{}]}}"#,
            at(NOW - 10 * MIN)
        );
        let ledger = ledger::parse(file.as_bytes(), sid);
        assert!(matches!(ledger, Ledger::Entries(_)), "{ledger:?}");
        let rows = [typed("d", 1), typed_at("p", 2, NOW - MIN)];
        let t = turn_with(&rows, "p", &ledger);
        assert_eq!(t.origin, Origin::TypedLabel);
        assert!(allows(&t, RunMode::Unattended));
        // The turn the resume itself brought in is not a person's.
        let file = format!(
            r#"{{"schema":"niwa.session-state/v2","session_id":"{sid}","ledger":[{}]}}"#,
            at(NOW - MIN - 1_000)
        );
        let ledger = ledger::parse(file.as_bytes(), sid);
        let t = turn_with(&rows, "p", &ledger);
        assert_eq!(t.origin, Origin::NotTyped);
    }

    #[test]
    fn an_empty_ledger_reads_as_the_record_alone() {
        let fixtures: [(Vec<Value>, &str); 4] = [
            (vec![typed("d", 1)], "d"),
            (vec![typed("d", 1), typed_at("p", 2, NOW - MIN)], "p"),
            (
                vec![typed("d", 1), typed_at("p", 2, NOW - MIN), notice("n", 3)],
                "n",
            ),
            (
                vec![typed("d", 1), notice("n", 2), queued(human(), NOW - MIN)],
                "n",
            ),
        ];
        for (rows, pid) in fixtures {
            assert_eq!(
                turn_with(&rows, pid, &Ledger::Empty),
                turn_of(&rows, pid),
                "{pid}"
            );
        }
    }

    #[test]
    fn a_queued_command_is_never_claimed() {
        // A person typing into a running turn starts no turn of its own, so
        // no entry claims it, and it keeps the clock.
        let rows = [typed("d", 1), notice("n", 2), queued(human(), NOW - MIN)];
        let t = turn_with(&rows, "n", &sends(&[NOW - MIN - 500]));
        assert_eq!(t.last_typed_later, Typed::At(NOW - MIN));
        assert!(allows(&t, RunMode::Unattended));
    }

    #[test]
    fn a_notification_is_denied_with_or_without_a_ledger() {
        let rows = [
            typed("d", 1),
            typed_at("p", 2, NOW - 40 * MIN),
            notice("n", 3),
        ];
        for l in [
            Ledger::Empty,
            sends(&[NOW - 100 * MIN]),
            sends(&[NOW - 40 * MIN]),
        ] {
            let t = turn_with(&rows, "n", &l);
            assert_eq!(t.origin, Origin::NotTyped, "{l:?}");
            assert!(!allows(&t, RunMode::Unattended), "{l:?}");
        }
    }

    /// A workspace root holding `.niwa/workspace.toml`, its session-state
    /// directory and a harness record, under the test's temporary directory.
    struct Store {
        base: PathBuf,
        state: PathBuf,
        rec: PathBuf,
    }

    impl Store {
        fn new(tag: &str) -> Store {
            let base = std::env::temp_dir()
                .join(format!("shirabe-qg-ledger-{tag}-{}", std::process::id()));
            let _ = std::fs::remove_dir_all(&base);
            let root = base.join("ws");
            std::fs::create_dir_all(root.join(".niwa")).unwrap();
            std::fs::write(root.join(".niwa/workspace.toml"), "").unwrap();
            let state = root.join(".niwa-launch/session-state");
            std::fs::create_dir_all(&state).unwrap();
            let records = base.join("harness/projects/p");
            std::fs::create_dir_all(&records).unwrap();
            let rec = records.join("s-1.jsonl");
            let rows = [typed("d", 1), typed_at("w", 2, NOW - MIN)];
            let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
            std::fs::write(&rec, text).unwrap();
            Store { base, state, rec }
        }

        fn env(&self) -> Env {
            Env {
                harness_dir: Some(self.base.join("harness")),
                state_dir: Some(self.state.display().to_string()),
                ..env(RunMode::Unattended)
            }
        }

        fn write_state(&self, body: &str, mode: u32) {
            use std::os::unix::fs::PermissionsExt;
            let p = self.state.join("s-1.json");
            std::fs::write(&p, body).unwrap();
            std::fs::set_permissions(&p, std::fs::Permissions::from_mode(mode)).unwrap();
        }

        fn denies(&self, e: &Env) -> bool {
            let input = format!(
                r#"{{"tool_name":"AskUserQuestion","session_id":"s-1","prompt_id":"w","transcript_path":"{}"}}"#,
                self.rec.display()
            );
            should_deny(input.as_bytes(), e)
        }
    }

    impl Drop for Store {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.base);
        }
    }

    fn state_doc(at_ms: i64) -> String {
        format!(
            r#"{{"schema":"niwa.session-state/v1","session_id":"s-1","ledger":[{{"at":"{}","kind":"observe","by":{{"armed_by_user":"u"}}}}]}}"#,
            stamp(at_ms)
        )
    }

    #[test]
    fn decision_reads_the_ledger_niwa_names() {
        let s = Store::new("claim");
        // No state file: an empty ledger, today's decision.
        assert!(!s.denies(&s.env()));
        // The observer's entry claims the woken turn.
        s.write_state(&state_doc(NOW - MIN - 1000), 0o600);
        assert!(s.denies(&s.env()));
        // An entry from long before claims nothing.
        s.write_state(&state_doc(NOW - 60 * MIN), 0o600);
        assert!(!s.denies(&s.env()));
        // No variable: today's decision, whatever the file holds.
        s.write_state(&state_doc(NOW - MIN - 1000), 0o600);
        let e = Env {
            state_dir: None,
            ..s.env()
        };
        assert!(!s.denies(&e));
    }

    /// A state file that is there and can't be trusted claims nothing: the
    /// ledger only ever claims turns as a program's, so the typed turn the
    /// prompt opens in stays a person's, as with no file at all.
    #[test]
    fn decision_reads_a_state_file_it_cannot_trust_as_claiming_nothing() {
        let s = Store::new("bad");
        // Bad JSON, an unknown kind, a mode other than 0600, a newer schema.
        for (body, mode) in [
            ("not json".to_string(), 0o600),
            (
                state_doc(NOW - 60 * MIN).replace("\"observe\"", "\"nudge\""),
                0o600,
            ),
            (state_doc(NOW - MIN - 1000), 0o644),
            (
                state_doc(NOW - MIN - 1000).replace("session-state/v1", "session-state/v3"),
                0o600,
            ),
        ] {
            s.write_state(&body, mode);
            assert!(!s.denies(&s.env()), "{body} {mode:o}");
            let attended = Env {
                run_mode: RunMode::Attended,
                ..s.env()
            };
            assert!(!s.denies(&attended), "{body} {mode:o}");
        }
        // A symbolic link in the file's place.
        let p = s.state.join("s-1.json");
        std::fs::remove_file(&p).unwrap();
        let target = s.base.join("elsewhere.json");
        std::fs::write(&target, state_doc(NOW - MIN - 1000)).unwrap();
        std::os::unix::fs::symlink(&target, &p).unwrap();
        assert!(!s.denies(&s.env()));
    }

    /// A ledger that can't be found claims nothing either.
    #[test]
    fn decision_reads_a_stale_or_unusable_state_directory_as_claiming_nothing() {
        let s = Store::new("stale");
        s.write_state(&state_doc(NOW - MIN - 1000), 0o600);
        assert!(s.denies(&s.env()));
        // The workspace root no longer holds .niwa/workspace.toml.
        std::fs::remove_file(s.base.join("ws/.niwa/workspace.toml")).unwrap();
        assert!(!s.denies(&s.env()));
        // A relative value.
        let e = Env {
            state_dir: Some("ws/.niwa-launch/session-state".into()),
            ..s.env()
        };
        assert!(!s.denies(&e));
        // No session id to name the file by.
        let s = Store::new("noid");
        let input = format!(
            r#"{{"tool_name":"AskUserQuestion","prompt_id":"w","transcript_path":"{}"}}"#,
            s.rec.display()
        );
        assert!(!should_deny(input.as_bytes(), &s.env()));
    }

    /// The state file niwa's resumed-turn hook writes, which the guard once
    /// refused every prompt over: read, and a typed turn goes through.
    #[test]
    fn decision_reads_niwas_v2_state_file() {
        let s = Store::new("v2");
        let doc = |at_ms: i64| {
            format!(
                r#"{{"schema":"niwa.session-state/v2","session_id":"s-1","ledger":[{{"at":"{}","kind":"outside-resume"}}]}}"#,
                stamp(at_ms)
            )
        };
        s.write_state(&doc(NOW - 60 * MIN), 0o600);
        assert!(!s.denies(&s.env()));
        // A resume just before the turn claims it: not a person's.
        s.write_state(&doc(NOW - MIN - 1000), 0o600);
        assert!(s.denies(&s.env()));
    }

    #[test]
    fn a_missing_state_directory_under_a_current_root_is_an_empty_ledger() {
        let s = Store::new("nodir");
        std::fs::remove_dir_all(s.base.join("ws/.niwa-launch")).unwrap();
        assert!(!s.denies(&s.env()));
    }
}
