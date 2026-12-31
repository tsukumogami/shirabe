//! `shirabe question`: raise, list, render, answer, pass up and settle a
//! question a session cannot settle alone, recorded in koto.
//!
//! The commands validate, store, record and render. They never author a
//! question: every part comes from the raising session's content, and nothing
//! missing is filled in. koto keeps the record. Outside a temporary file it
//! removes, shirabe writes only under its own state directory: a kept answer
//! ([`kept`]), an owner's pick koto refused, kept on this machine so the owner
//! is never asked the same question again; when a need was last checked
//! ([`needcheck`]); and what each question is about and what became of it
//! ([`about`]). The last two can be removed at any time: they are read again.
//!
//! Exit codes, the same for every subcommand:
//!   0  done
//!   1  shirabe refused the input before any koto write
//!   2  a usage error
//!   3  koto is missing or below shirabe's koto minimum
//!   4  koto refused; its code, field and check are passed through
//!   5  a question that cannot be presented, or an answer that does not count
//!      here as the owner's
//!   6  a koto call ran past its time bound and was stopped
//!   7  koto recorded the owner's answer, but reading it back failed
//!   8  `render` was given a question that is no longer open
//!   9  no person is attending to answer a prompt: `render` in any form
//!      (`--person`, `--need` or named identities) prints no prompt input
//!      wherever the question guard would deny a prompt (no person typed in
//!      the session recently enough, or a turn that can't be placed in an
//!      unattended session), and `answer` records no pick when the guard's
//!      rule holds at none of the moments that count for it (now, the pick,
//!      the prompt's opening); code `no_person_turn`. `ruling` exits 9 with
//!      that code when the latest turn isn't one the owner typed, and with
//!      `unit_not_named`, `not_after_dispatch` or `text_too_long` when the
//!      turn doesn't name the unit, isn't later than the unit's latest
//!      dispatch, or is longer than koto takes; its `check` names the case
//!   10 `answer` or `settle` stopped on a koto read before its write: nothing
//!      was written and the answer is owed; code `not_recorded`
//!   11 `raise`, or `provisional --review`: koto stored the question and its
//!      content couldn't be read back. The question is open, so raising it
//!      again would make a second one; code `raised_unconfirmed`
//!
//! `--in` may be left off any subcommand but `ruling`: the command then
//! records in, or reads from, the session it resolves for the harness session
//! running it (see [`session`]). `ruling` needs it, since the unit is looked
//! up in the record of the session named.

pub mod about;
pub mod answer;
pub mod attempt;
pub mod content;
pub mod earlier;
pub mod first;
pub mod held;
pub mod kept;
pub mod koto;
pub mod ladder;
pub mod late;
pub mod lifecycle;
pub mod listing_file;
pub mod needcheck;
pub mod provisional;
pub mod render;
pub mod ruling;
pub mod session;
pub mod untrusted;
pub mod words;

use std::collections::{BTreeMap, BTreeSet};
use std::io::{Read, Write};
use std::path::PathBuf;
use std::process::ExitCode;
use std::time::{Duration, Instant};

use clap::{Args, Subcommand};
use serde_json::{json, Map, Value};

use content::{packet, Body, Content, Refusal};
use koto::{History, Refused};

pub const EXIT_REFUSED: u8 = 1;
pub const EXIT_USAGE: u8 = 2;
pub const EXIT_KOTO_MISSING: u8 = 3;
pub const EXIT_KOTO_REFUSED: u8 = 4;
pub const EXIT_UNPRESENTABLE: u8 = 5;
pub const EXIT_KOTO_TIMEOUT: u8 = 6;
pub const EXIT_UNCONFIRMED: u8 = 7;
pub const EXIT_CLOSED: u8 = 8;
pub const EXIT_NO_PERSON: u8 = 9;
/// `answer` or `settle` stopped on a koto read before its write: nothing was
/// written and the answer is owed, with the command that records it.
pub const EXIT_NOT_RECORDED: u8 = 10;
/// `raise`, or `provisional --review`: koto stored the question and its
/// content couldn't be read back. The question is open, so raising it again
/// would make a second one.
pub const EXIT_RAISED_UNCONFIRMED: u8 = 11;

/// How long the koto reads before `answer`'s and `settle`'s write may take
/// together, session resolution included, and `render --person owner`'s
/// reads past the open list. koto's combined read has a cap of its own and
/// is never charged to it. The same number `pending` states for its own
/// reads, so a person waiting hears one bound. Each read is also held to
/// `koto::call_timeout`, and the write is never held to it.
const READ_BUDGET: koto::Shared = koto::Shared::secs(20);

/// The same limit for an `answer` given --call-timeout, as the retry
/// `answer_owed` prints is. For a typed reply that retry is the last chance
/// to record it, so every koto call before its write gets the whole time of
/// one call, and none runs out because the others were slow too. The longest path
/// makes eleven: the version, whether koto takes a deadline, the history, the
/// owner trust list, the stored content, twice when koto doesn't find it at
/// first, and the prompt header when --call is left off, the original's
/// history for a question handed on once ([`held::check`]; each earlier
/// hand-over is one more, in the same time), and the session list, its
/// hierarchy and the anchor's opening when --in is left off. A call added
/// before the write has to be counted here.
const RETRY_READ_BUDGET: koto::Shared = koto::Shared::secs(110);

/// How long the liveness reads of the walk to a run's dispatcher may take
/// together ([`dispatcher_walk`]).
const WALK_BUDGET: koto::Shared = koto::Shared::secs(10);

/// How long `recheck`'s koto reads of the open asks may take together.
const ASKS_BUDGET: koto::Shared = koto::Shared::secs(10);

/// How long `recheck`'s GitHub reads of what those asks name may take
/// together, whatever koto's limit is.
const ASKS_GITHUB_BUDGET: Duration = Duration::from_secs(10);

/// How long `answer` lets koto's combined read run when neither
/// --read-timeout nor SHIRABE_KOTO_READ_TIMEOUT says. The read stands between
/// the owner's pick and its record, so it gets four times the 20 seconds koto
/// allows its own walk, where a listing gets `koto::FLEET_READ_TIMEOUT`. With
/// READ_BUDGET and the write's `koto::call_timeout`, both at their defaults,
/// the command has written within about 110 seconds, short of two minutes, a
/// common limit on one tool call.
const ANSWER_FLEET_READ_TIMEOUT: Duration = Duration::from_secs(80);

/// The longest --read-timeout, in seconds. With READ_BUDGET and the write's
/// bound at their defaults, `answer` then still ends inside ten minutes. A
/// host that raises `koto::CALL_TIMEOUT_VAR` asks for longer, and the seconds
/// `answer_owed` prints say how long.
const READ_TIMEOUT_MAX_SECS: u64 = 540;

/// The longest a retry printed by a run at the default call limit or below
/// may take: ten minutes, less ten seconds to start and end in.
const RETRY_MAX_SECS: u64 = 590;

/// What the retry `answer_owed` prints may take besides the combined read
/// when one koto call may take `call`: the reads before the write, the
/// write and the read that confirms it, and one more call's time, never less
/// than the fixed seconds that three reads (the combined one, the last of the
/// shared ones and the confirming one) get past a deadline koto keeps itself.
/// With --unrelated-through (`through`) the command makes one more call after
/// the write, storing the later words: a retry cut off there would have
/// stored the pick without saying so.
fn answer_past_combined_read(call: Duration, through: bool) -> u64 {
    let after = if through { 3 } else { 2 };
    (RETRY_READ_BUDGET.at(call) + after * call + call.max(3 * koto::DEADLINE_BACKSTOP)).as_secs()
}

/// What a retry `answer` prints gives koto's combined read, and
/// what the whole command may then take, in seconds. `now` is the limit of
/// one call in the run that printed it, `call` the retry's, and `given` the
/// combined read's time when there is one to carry. A run at the default call
/// limit or below never prints a retry that outlasts RETRY_MAX_SECS, so there
/// the calls' time comes out of a combined read given that much.
fn answer_retry_secs(
    now: Duration,
    call: Duration,
    given: Option<u64>,
    through: bool,
) -> (u64, u64) {
    let rest = answer_past_combined_read(call, through);
    let most = if now <= koto::CALL_TIMEOUT {
        READ_TIMEOUT_MAX_SECS.min(RETRY_MAX_SECS - rest)
    } else {
        READ_TIMEOUT_MAX_SECS
    };
    let read = given
        .unwrap_or(ANSWER_FLEET_READ_TIMEOUT.as_secs())
        .min(most);
    (read, read + rest)
}

/// An argument as one shell word: unchanged when it holds only characters a
/// shell takes as they are, else in single quotes.
fn shell_word(a: &str) -> String {
    let plain = !a.is_empty()
        && a.bytes()
            .all(|c| c.is_ascii_alphanumeric() || b"_./:=@%+,-".contains(&c));
    if plain {
        a.to_string()
    } else {
        format!("'{}'", a.replace('\'', r"'\''"))
    }
}

/// How long the combined read that didn't answer had, and how long its retry
/// gives it: longer, up to the longest --read-timeout takes.
#[derive(Clone, Copy)]
struct ReadTime {
    had: u64,
    retry: u64,
}

impl ReadTime {
    /// Four times what it had, up to the longest --read-timeout takes. A
    /// SHIRABE_KOTO_READ_TIMEOUT past that is brought back to it.
    /// [`answer_retry_secs`] may cut it again, to keep the whole retry inside
    /// ten minutes.
    fn longer(had: Duration) -> Self {
        let had = had.as_secs();
        let retry = had.saturating_mul(4).min(READ_TIMEOUT_MAX_SECS);
        ReadTime { had, retry }
    }

    fn advice(&self) -> String {
        if self.retry > self.had {
            format!(
                "now (it gives koto's combined read {} seconds instead of {})",
                self.retry, self.had
            )
        } else {
            format!(
                "now (koto's combined read already had {} seconds, and {} is the longest a retry gives it, so it helps only if koto is quicker)",
                self.had, self.retry
            )
        }
    }
}

/// The not-recorded result: the read that stopped (`cause`), the argv that
/// records the answer when run again (`retry`, and `retry_command` as one
/// shell line), and who can run it (`retry_from`: `any` process, or only one
/// in the harness session named in `harness_session`). `when` says when to run
/// it. `fields` are the command's own (`in`, `call`, `chosen`, ...).
fn not_recorded(
    what: &str,
    identity: Option<&str>,
    cause: &Failure,
    retry: Vec<String>,
    retry_from: &str,
    when: &str,
    fields: Map<String, Value>,
) -> Failure {
    let line: Vec<String> = retry.iter().map(|a| shell_word(a)).collect();
    let line = line.join(" ");
    // A typed reply counts only in its own turn, so its retry can't wait.
    let this_turn_only = retry.get(2).is_some_and(|verb| verb == "answer")
        && retry.iter().any(|arg| arg == "--typed");
    let mut f = Failure::new(
        EXIT_NOT_RECORDED,
        "not_recorded",
        format!(
            "{what} is not recorded: {} Nothing was written, and it is owed{}: run `{line}` {when}{}.",
            cause.message.trim_end_matches('.').to_string() + ".",
            if this_turn_only {
                ""
            } else {
                ", not lost"
            },
            if retry_from == "any" {
                ""
            } else {
                ", from the same harness session"
            }
        ),
    );
    f.extra.insert("recorded".into(), json!(false));
    f.extra.insert("owed".into(), json!(true));
    f.extra.insert("identity".into(), json!(identity));
    f.extra.insert(
        "cause".into(),
        json!({"code": cause.code, "message": cause.message}),
    );
    f.extra.insert("retry".into(), json!(retry));
    f.extra.insert("retry_command".into(), json!(line));
    f.extra.insert("retry_from".into(), json!(retry_from));
    for (k, v) in fields {
        f.extra.insert(k, v);
    }
    f
}

/// The one person handle these commands take.
pub const OWNER: &str = "owner";

/// Whether this process was invoked as `shirabe question ...`, for the usage
/// exit code.
pub fn invoked() -> bool {
    std::env::args_os().nth(1).is_some_and(|a| a == "question")
}

#[derive(Args)]
pub struct QuestionArgs {
    #[command(subcommand)]
    command: QuestionCommands,
}

#[derive(Subcommand)]
enum QuestionCommands {
    /// Validate a question's content, record it in koto as an escalate and
    /// store its content once. Prints the identity, recipient, need, label,
    /// packet, stored byte count and prompt header as one JSON object.
    Raise(RaiseArgs),
    /// List the questions open for the owner and those at and below a
    /// session, the ones held behind another, the incomplete ones, and the
    /// answers that have arrived and that no decision cites yet. Reads only.
    Pending(PendingArgs),
    /// The first prompt for the person, from this machine's store alone: the
    /// steps only they can take, else the questions to decide, in the
    /// listing's order, with what to say beside it. Quick, and never the
    /// whole list: `pending` is. Reads only, and always exits 0.
    First(FirstArgs),
    /// Render stored questions into the question tool's input and a plain
    /// text form. The output holds no time, path or session name.
    Render(RenderArgs),
    /// Record the owner's answer by handing koto the pointer to the
    /// question-tool call that asked it. Takes no answer text: the answer is
    /// what the person chose in that call.
    Answer(AnswerArgs),
    /// Record what came of an attempt to decide: decided, undecided or, in an
    /// unattended run, provisional. Prints the attempt's id, session, result
    /// and state as one JSON object.
    Attempt(AttemptArgs),
    /// Pass a question up to the session's own dispatcher or to the owner,
    /// keeping its identity. A decision question needs the session's own
    /// undecided attempt tied to it; a need passes with none.
    PassUp(PassUpArgs),
    /// Answer a question the session holds, as the session: answered by its
    /// addressee, settled by its raiser. With --owner-note, a relayed claim
    /// is recorded as the session's own decision, never the owner's. With
    /// --moot, the session the question waits on closes it on the person's
    /// ruling, choosing none of its options.
    Settle(SettleArgs),
    /// Mark an owner's answer given at or below the session as seen: one
    /// judgment citing it. The answer itself is not changed.
    Seen(SeenArgs),
    /// List the owner's answers in effect in a session's chain, for a label
    /// or for every label, each with the `<session>:<id>` form `--basis`
    /// takes. Reads only.
    Precedent(PrecedentArgs),
    /// Withdraw an open question the session raised, or one raised by a
    /// session it continues, with a reason. Nothing is answered: the question
    /// is closed as withdrawn.
    Withdraw(WithdrawArgs),
    /// Re-check the needs a session raised for the owner: each need whose
    /// words name a check is checked (read-only, bounded), one found met is
    /// withdrawn as moot, and one still open is stamped as confirmed on this
    /// machine. Each open question or need that names a pull request or issue
    /// (`raise --about`) is listed too, with what became of it read now, and
    /// is left open. With --need, check those words alone and write nothing.
    Recheck(RecheckArgs),
    /// List the provisional decisions at and below a session, each with its
    /// review, or with --review raise the question that asks the owner to
    /// confirm or overturn one. The listing reads only.
    Provisional(ProvisionalArgs),
    /// Link a session under a dispatcher as adopted, so the dispatcher's
    /// listing shows the adopted session's owner questions. Only in a turn
    /// the owner typed; anywhere else it exits 9 and links nothing.
    Adopt(AdoptArgs),
    /// Record what the owner just typed about one unit as their settled
    /// decision on it, and print `<session> <id>`. Only when the latest turn
    /// is one the owner typed after the unit's latest dispatch and names the
    /// unit; anywhere else it exits 9 and records nothing.
    Ruling(RulingArgs),
}

#[derive(Args)]
struct RulingArgs {
    /// The coordinate session whose record holds the unit; the decision is
    /// recorded there.
    #[arg(long = "in", value_name = "SESSION")]
    in_: String,
    /// The unit's topic, as the record's Holdings table names it.
    #[arg(long, value_name = "TOPIC")]
    unit: String,
}

#[derive(Args)]
struct AdoptArgs {
    /// The session to adopt: an anchor koto holds.
    #[arg(value_name = "SESSION")]
    session: String,
    /// The dispatcher that adopts it.
    #[arg(long, value_name = "DISPATCHER")]
    under: String,
}

#[derive(Args)]
struct ProvisionalArgs {
    /// The session whose position is read, and that raises a review
    /// question. Without it, the session resolved for the harness session.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
    /// List only the provisional decisions still awaiting a person's review.
    #[arg(long = "awaiting-review", conflicts_with = "review")]
    awaiting_review: bool,
    /// Raise the review question for this provisional decision,
    /// <session>:<decision id>, to person:owner.
    #[arg(long, value_name = "SESSION:ID")]
    review: Option<String>,
}

#[derive(Args)]
struct PassUpArgs {
    /// The question's identity, <raiser session id>/<decision id>.
    #[arg(value_name = "IDENTITY")]
    identity: String,
    /// The koto session passing the question up: the question's current
    /// addressee or its raiser.
    /// Without it, the session resolved for the harness session.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
    /// Why the question is not this session's to settle: contradicts-answer,
    /// changes-scope, outward-facing or reserved-step, or outside-scope when
    /// passing up to a coordinator.
    #[arg(long, value_name = "GROUND")]
    ground: Option<String>,
    /// The session's own undecided attempt tied to the question, as
    /// <decision id> or <session>:<decision id>. Required for a decision
    /// question; refused for a need.
    #[arg(long, value_name = "ID")]
    attempt: Option<String>,
    /// The new recipient: the session's own dispatcher (the default) or
    /// person:owner.
    #[arg(long, value_name = "RECIPIENT")]
    to: Option<String>,
}

#[derive(Args)]
struct SettleArgs {
    /// The question's identity. Left out with --what for a relayed claim
    /// that answers no recorded question.
    #[arg(value_name = "IDENTITY")]
    identity: Option<String>,
    /// The koto session settling it.
    /// Without it, the session resolved for the harness session.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
    /// What was decided, for a claim that answers no recorded question.
    #[arg(long, value_name = "TEXT", conflicts_with = "identity")]
    what: Option<String>,
    /// The option chosen.
    #[arg(long, value_name = "TEXT")]
    chosen: Option<String>,
    /// Why. Required with a question identity.
    #[arg(long, value_name = "TEXT")]
    reason: Option<String>,
    /// An earlier decision this one rests on, <session>:<decision id>, such
    /// as the owner's answer to a question with the same label. Repeatable.
    #[arg(long, value_name = "SESSION:ID")]
    basis: Vec<String>,
    /// What was relayed as the owner's word. Recorded in the session's own
    /// decision, never as the owner's answer.
    #[arg(long = "owner-note", value_name = "TEXT")]
    owner_note: Option<String>,
    /// Close the question as moot on the person's ruling, choosing none of
    /// its options. For the session the question waits on, with the ruling
    /// in --owner-note. A ground that reserves the question for the owner
    /// does not stop it, since nothing is chosen; it never reads as the
    /// owner's answer.
    #[arg(long, requires = "identity", conflicts_with_all = ["chosen", "what"])]
    moot: bool,
    /// Close the question on the owner's stated intent, at the root of its
    /// tree, with the owner's words and where they said them.
    #[arg(long = "on-intent", requires = "identity", conflicts_with_all = ["chosen", "what", "moot", "owner_note"])]
    on_intent: bool,
    /// With --on-intent, the owner's words, quoted.
    #[arg(long, value_name = "TEXT", requires = "on_intent")]
    words: Option<String>,
    /// With --on-intent, where the owner said it.
    #[arg(long = "source-link", value_name = "ID", requires = "on_intent")]
    source_link: Option<String>,
}

#[derive(Args)]
struct SeenArgs {
    /// The owner's answer, <session>:<answer id>.
    #[arg(value_name = "SESSION:ID")]
    answer: String,
    /// The koto session marking it seen.
    /// Without it, the session resolved for the harness session.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
}

#[derive(Args)]
struct RaiseArgs {
    /// The koto session or anchor raising the question.
    /// Without it, the session resolved for the harness session.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
    /// The content file, or - for standard input.
    #[arg(long, value_name = "FILE")]
    content: String,
    /// Who the question is for: session:<name>, anchor:<name> or
    /// person:owner. Without it, the session's dispatcher, or person:owner
    /// for a session nothing dispatched.
    #[arg(long, value_name = "RECIPIENT")]
    to: Option<String>,
    /// The undecided attempt the question rests on, as <decision id> or
    /// <session>:<decision id>. Required for a decision question.
    #[arg(long, value_name = "ID")]
    attempt: Option<String>,
    /// The workflow state and visit the question was raised in,
    /// <state>:<visit>.
    #[arg(long, value_name = "STATE:VISIT")]
    state: Option<String>,
    /// The decision's key, <unit>/<decision>. A key already open anywhere
    /// in the raiser's tree is refused unless --links-to names that question.
    /// When part of the tree can't be read, this machine's open questions are
    /// checked and `key_unchecked` says what wasn't.
    #[arg(long, value_name = "UNIT/DECISION")]
    key: Option<String>,
    /// The open question this one links to, by identity.
    #[arg(long = "links-to", value_name = "IDENTITY", requires = "key")]
    links_to: Option<String>,
    /// The pull request or issue this is about, as its whole GitHub URL.
    /// Listings then note when it has merged or closed; the question itself
    /// stays open.
    #[arg(long, value_name = "URL")]
    about: Option<String>,
    /// The stored question this one raises again, by identity: for carrying a
    /// question over to another session. When the content is what that
    /// question stores, unchanged in every part, the rules on how much a new
    /// question has to say don't apply, and an option that doesn't say what
    /// happens next is named and not refused. Refused when that question
    /// can't be read.
    #[arg(long, value_name = "IDENTITY")]
    carries: Option<String>,
}

#[derive(Args)]
struct FirstArgs {
    /// The session whose questions are asked.
    /// Without it, the session resolved for the harness session.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
    /// List the questions in this machine's store that this session's tree
    /// doesn't hold, not only how many there are.
    #[arg(long)]
    elsewhere: bool,
    /// The file holding what `pending` printed: the one `--listing-file` put
    /// it in, or the one its output went to. Then no prompt is made, and
    /// `say`, `missing_here` and `not_listed` cover only what waits on the
    /// person and isn't in that listing.
    #[arg(long, value_name = "FILE")]
    listing: Option<std::path::PathBuf>,
}

#[derive(Args)]
struct PendingArgs {
    /// The session listing its questions.
    /// Without it, the session resolved for the harness session.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
    /// List the questions open for this person (only `owner`).
    #[arg(long, value_name = "HANDLE")]
    person: Option<String>,
    /// List the questions at and below this session or anchor.
    #[arg(long, value_name = "SESSION_OR_ANCHOR")]
    at: Option<String>,
    /// Write the listing to this file as well, the `listing_file` that
    /// `first` printed. It appears there whole or not at all, and nothing is
    /// replaced. A listing that can't be written is printed all the same.
    #[arg(long, value_name = "FILE")]
    listing_file: Option<std::path::PathBuf>,
}

#[derive(Args)]
struct RenderArgs {
    /// Question identities, <raiser session id>/<decision id>, rendered in
    /// the order given. Refused (exit 9) as --person is.
    #[arg(
        value_name = "IDENTITY",
        required_unless_present_any = ["person", "need"],
        conflicts_with_all = ["person", "need"]
    )]
    identities: Vec<String>,
    /// Render every question open for this person (only `owner`), and every
    /// one the session sent up that waits above it, in pending order.
    /// Refused (exit 9) where the question guard would deny a prompt: no
    /// person attending, and no host that shows this session's prompts. A
    /// question whose kept answer still counts is never rendered; one whose
    /// kept answer its record doesn't show is, and `kept_not_read` names it.
    #[arg(long, value_name = "HANDLE", conflicts_with = "need")]
    person: Option<String>,
    /// Render the prompt for this owner-addressed need: its context,
    /// problem and question, and its options, each saying what happens
    /// next. Refused (exit 9) as --person is.
    #[arg(long, value_name = "IDENTITY")]
    need: Option<String>,
    /// The session the person is in. With --person, the questions it sent
    /// up are presented too; without --in, the session resolved for the
    /// harness session, and with none, only what waits on the owner.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
}

#[derive(Args)]
struct AnswerArgs {
    /// The question's identity, <raiser session id>/<decision id>.
    #[arg(value_name = "IDENTITY")]
    identity: String,
    /// The koto session or anchor recording the answer.
    /// Without it, the session resolved for the harness session. koto never
    /// records an answer in the question's raiser, so an --in naming the
    /// raiser records it in the harness session's anchor instead and says so
    /// (`redirected_from`). When that anchor raised the question too, koto up
    /// to 0.65.0 refuses the answer: a pick in the prompt is then kept, and
    /// closes the question at once when this session is the root of its tree,
    /// else `relay_command` closes it from the root. A typed reply is refused.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
    /// The question-tool call's id in this harness session's record. Without
    /// it, the latest call that carried the question's prompt header.
    #[arg(long, value_name = "CALL_ID", requires = "position")]
    call: Option<String>,
    /// The question's position in that call, from 1.
    #[arg(long, value_name = "N", requires = "call", value_parser = clap::value_parser!(u32).range(1..))]
    position: Option<u32>,
    /// For a pick made in an earlier turn, or one that counts only as of when
    /// it was made or its prompt was opened, when the owner has typed something
    /// since: the id of the last message this command printed. It says those
    /// messages were read and have nothing to do with the question. If more is
    /// left, or typed by then, the command refuses again and prints that.
    #[arg(long, value_name = "MESSAGE_ID", conflicts_with_all = ["typed", "relayed"])]
    unrelated_through: Option<String>,
    /// Close the question with the owner's kept answer: the pick koto
    /// refused to record, which this machine kept. Recorded with koto's
    /// settle-on-intent in the session --in names, which must be the root of
    /// the question's tree, quoting the kept words and the prompt they came
    /// from. It never reads as the owner's own answer.
    #[arg(long, requires = "in_", conflicts_with_all = ["call", "position"])]
    relayed: bool,
    /// Record the owner's reply typed in this session, rather than a pick in
    /// a question prompt: the latest turn of the session, which must be one
    /// the owner typed. koto checks the turn against the harness record and
    /// stores the typed text with the answer. Takes --option or --words.
    #[arg(long, conflicts_with_all = ["call", "position", "relayed"])]
    typed: bool,
    /// With --typed: the question's option the owner's typed reply chose,
    /// by its label. The turn's whole text is stored beside it.
    #[arg(
        long,
        value_name = "LABEL",
        requires = "typed",
        conflicts_with = "words"
    )]
    option: Option<String>,
    /// With --typed: the owner's typed reply is the answer, in their own
    /// words: the turn's whole text, read from the record.
    #[arg(long, requires = "typed")]
    words: bool,
    /// With --typed: the turn the owner typed the reply in, which the printed
    /// retry names. When the session's latest turn isn't that one, or can't be
    /// shown to be, nothing is recorded and the question has to be asked again.
    #[arg(long, value_name = "TURN_ID", requires = "typed")]
    typed_turn: Option<String>,
    /// How long koto's combined read may take, in whole seconds from 1 to
    /// 540, in place of SHIRABE_KOTO_READ_TIMEOUT and the default of 80. The
    /// retry printed when that read ran out of time carries it. `answer`
    /// makes the read only on a machine with no enrolled owner key.
    // A flag beside the variable because the retry is kept as an argv that
    // starts `shirabe question answer <id>`, which can't carry an
    // environment prefix.
    #[arg(
        long,
        value_name = "SECONDS",
        conflicts_with = "relayed",
        value_parser = clap::value_parser!(u64).range(1..=READ_TIMEOUT_MAX_SECS)
    )]
    read_timeout: Option<u64>,
    /// How long one koto call of this run may take, in whole seconds (default:
    /// SHIRABE_KOTO_CALL_TIMEOUT, else 10). Given here, the reads before the
    /// write share eleven times it. The retry a not-recorded result prints
    /// carries this limit, or a longer one when a call it bounds is what
    /// stopped.
    #[arg(long, value_name = "SECONDS", value_parser = clap::value_parser!(u64).range(1..=koto::FLEET_READ_TIMEOUT_MAX_SECS))]
    call_timeout: Option<u64>,
}

#[derive(Args)]
struct AttemptArgs {
    /// The koto session the attempt is recorded in: the session that will
    /// raise the question if the attempt ends undecided.
    /// Without it, the session resolved for the harness session.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
    /// What was being decided, in a few words.
    #[arg(long, value_name = "TEXT")]
    what: String,
    /// decided, undecided or provisional.
    #[arg(long, value_name = "RESULT")]
    result: String,
    /// The workflow state and visit the attempt was made in, <state>:<visit>.
    /// Left out for a session with no workflow state.
    #[arg(long, value_name = "STATE:VISIT")]
    state: Option<String>,
    /// The option chosen. Required for decided and provisional; refused for
    /// undecided.
    #[arg(long, value_name = "TEXT")]
    chosen: Option<String>,
    /// The cheap-or-costly judgment: cheap when undoing the choice changes
    /// only the session's own unpublished work, costly otherwise.
    #[arg(long, value_name = "cheap|costly")]
    undo: Option<String>,
    /// What undoing the choice would take. Required with --undo.
    #[arg(long = "undo-reason", value_name = "TEXT")]
    undo_reason: Option<String>,
    /// Why the session may not settle the question: contradicts-answer,
    /// changes-scope, outward-facing or reserved-step. Only with undecided.
    #[arg(long, value_name = "GROUND")]
    ground: Option<String>,
    /// An earlier decision the attempt rests on, <session>:<decision id>.
    /// Repeatable.
    #[arg(long, value_name = "SESSION:ID")]
    basis: Vec<String>,
}

#[derive(Args)]
struct PrecedentArgs {
    /// The session whose chain is read.
    /// Without it, the session resolved for the harness session.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
    /// List only the answers to questions raised under this label. Without
    /// it, every answer in effect.
    #[arg(long, value_name = "TEXT")]
    label: Option<String>,
}

#[derive(Args)]
struct WithdrawArgs {
    /// The question's identity, <raiser session id>/<decision id>.
    #[arg(value_name = "IDENTITY")]
    identity: String,
    /// The session withdrawing it: the raiser, or a session continuing it.
    /// Without it, the session resolved for the harness session.
    #[arg(long = "in", value_name = "SESSION")]
    in_: Option<String>,
    /// Why the answer is no longer needed. Required and not empty.
    #[arg(long, value_name = "TEXT")]
    reason: Option<String>,
    /// Close it as moot instead: written by the raiser or a session on its
    /// dispatcher chain, for a question no longer worth answering.
    #[arg(long)]
    moot: bool,
    /// With --moot, the question that replaces this one.
    #[arg(long = "superseded-by", value_name = "IDENTITY", requires = "moot")]
    superseded_by: Option<String>,
}

#[derive(Args)]
struct RecheckArgs {
    /// One need to re-check, <raiser session id>/<decision id>; every open
    /// need the session raised for the owner when left out.
    #[arg(value_name = "IDENTITY", conflicts_with = "need")]
    identity: Option<String>,
    /// The session that raised the needs. Without it, the session resolved
    /// for the harness session.
    #[arg(long = "in", value_name = "SESSION", conflicts_with = "need")]
    in_: Option<String>,
    /// Check these need words alone (`reserved-step merge <link>`, ...),
    /// before any raise: prints the result and writes nothing.
    #[arg(long, value_name = "WORDS")]
    need: Option<String>,
}

/// The run mode a session reads as, from the environment the harness and
/// koto's hook set: unattended when `KOTO_RUN_MODE` is `unattended` or
/// `CLAUDE_CODE_SESSION_ATTENDED` is `0`, attended when either says
/// attended (`attended`, `1`) and neither says unattended, unknown
/// otherwise. koto 0.42.0 keeps no run mode per session: it reads the mode
/// for each call from the same variable, so this is the reading koto
/// records.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RunMode {
    Attended,
    Unattended,
    Unknown,
}

impl RunMode {
    pub fn as_str(self) -> &'static str {
        match self {
            RunMode::Attended => "attended",
            RunMode::Unattended => "unattended",
            RunMode::Unknown => "unknown",
        }
    }
    /// The value handed to koto's `--run-mode`, or `None` for unknown,
    /// which koto records by itself.
    pub fn as_koto(self) -> Option<&'static str> {
        (self != RunMode::Unknown).then(|| self.as_str())
    }
}

pub fn run_mode() -> RunMode {
    let koto = std::env::var("KOTO_RUN_MODE").ok();
    let attended = std::env::var("CLAUDE_CODE_SESSION_ATTENDED").ok();
    if koto.as_deref() == Some("unattended") || attended.as_deref() == Some("0") {
        RunMode::Unattended
    } else if koto.as_deref() == Some("attended") || attended.as_deref() == Some("1") {
        RunMode::Attended
    } else {
        RunMode::Unknown
    }
}

/// A command's failure: its exit code and what it prints.
#[derive(Debug)]
pub struct Failure {
    pub exit: u8,
    pub code: String,
    pub field: Option<String>,
    pub check: Option<String>,
    pub message: String,
    pub extra: Box<Map<String, Value>>,
}

/// What a refusal of `answer` shows about running the same command again,
/// printed as `cause_kind`. A refusal printed without one shows neither.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CauseKind {
    /// Running it again can't change the refusal.
    Refused,
    /// Something couldn't be read just now, so running it again may record
    /// the pick.
    Unread,
    /// What was read doesn't tell which of the two it is.
    Unclear,
}

impl Failure {
    fn new(exit: u8, code: &str, message: impl Into<String>) -> Self {
        Failure {
            exit,
            code: code.to_string(),
            field: None,
            check: None,
            message: message.into(),
            extra: Box::default(),
        }
    }
    fn refused(field: &str, message: impl Into<String>) -> Self {
        let mut f = Failure::new(EXIT_REFUSED, "refused", message);
        f.field = Some(field.to_string());
        f
    }
    fn usage(message: impl Into<String>) -> Self {
        Failure::new(EXIT_USAGE, "usage", message)
    }
    pub fn koto_missing(message: String) -> Self {
        Failure::new(EXIT_KOTO_MISSING, "koto_minimum", message)
    }
    pub fn koto(r: &Refused) -> Self {
        if r.timed_out() {
            return Failure::new(EXIT_KOTO_TIMEOUT, &r.code, r.error.clone());
        }
        let mut f = Failure::new(
            EXIT_KOTO_REFUSED,
            &r.code,
            format!("koto refused: {}", r.error),
        );
        f.field = r.field.clone();
        f.check = r.check.clone();
        f
    }
    fn unpresentable(code: &str, message: impl Into<String>) -> Self {
        Failure::new(EXIT_UNPRESENTABLE, code, message)
    }
    fn with(mut self, key: &str, v: Value) -> Self {
        self.extra.insert(key.to_string(), v);
        self
    }
    /// The refusal, when it has the pick passed on, with what to do if the pick
    /// is a secret: for a reply whose text couldn't be read, so that nothing has
    /// looked at its shape. "word for word" in the message is what marks such a
    /// refusal, so every message that has a pick passed on keeps those words.
    fn mind_a_secret(mut self) -> Self {
        let said = self.message.contains(session::IF_A_SECRET);
        if self.message.contains("word for word") && !said {
            self.message = format!(
                "{}. {}",
                self.message.trim_end_matches('.'),
                session::IF_A_SECRET
            );
        }
        self
    }
    /// `error.identity`, left out when it isn't known.
    fn with_identity(self, known: Option<String>) -> Self {
        match known {
            Some(identity) => self.with("identity", json!(identity)),
            None => self,
        }
    }
    fn cause_kind(self, kind: CauseKind) -> Self {
        let kind = match kind {
            CauseKind::Refused => "refused",
            CauseKind::Unread => "unread",
            CauseKind::Unclear => "unclear",
        };
        self.with("cause_kind", json!(kind))
    }
}

impl From<Refusal> for Failure {
    fn from(r: Refusal) -> Self {
        let f = Failure::refused(&r.field, r.message);
        if r.words.is_empty() {
            return f;
        }
        let words: Vec<Value> = r.words.iter().map(words::Found::to_json).collect();
        f.with("words", json!(words))
    }
}

impl From<Refused> for Failure {
    fn from(r: Refused) -> Self {
        Failure::koto(&r)
    }
}

fn emit(v: &Value) {
    let mut out = std::io::stdout().lock();
    let _ = writeln!(
        out,
        "{}",
        serde_json::to_string(v).expect("JSON serializes")
    );
}

pub fn run(args: QuestionArgs) -> ExitCode {
    // Before any koto call, so a value the limit can't take stops every
    // command the same way, with nothing read or written.
    let flag = match &args.command {
        QuestionCommands::Answer(a) => a.call_timeout,
        _ => None,
    };
    let (name, result) = match koto::set_call_timeout(flag) {
        Ok(()) => dispatch(args.command),
        // It always exits 0, so that a caller goes on with the full listing.
        Err(f) if matches!(args.command, QuestionCommands::First(_)) => {
            ("first", Ok(first::not_started(&f)))
        }
        Err(f) => ("", Err(f)),
    };
    report(name, result)
}

fn dispatch(command: QuestionCommands) -> (&'static str, Result<Value, Failure>) {
    match command {
        QuestionCommands::Raise(a) => {
            ("raise", with_in(&a.in_, || raise_pre(&a), |s| raise(&a, s)))
        }
        QuestionCommands::Pending(a) => ("pending", pending_cmd(&a)),
        QuestionCommands::First(a) => ("first", Ok(first::run(&a))),
        QuestionCommands::Render(a) => ("render", render_cmd(&a)),
        QuestionCommands::Answer(a) => (
            "answer",
            answer_cmd(&a).inspect(|_| about::forget(&a.identity)),
        ),
        QuestionCommands::Attempt(a) => (
            "attempt",
            with_in(&a.in_, koto::check_version, |s| attempt_cmd(&a, s)),
        ),
        QuestionCommands::PassUp(a) => (
            "pass-up",
            with_existing(
                &a.in_,
                "a pass-up is recorded by the question's raiser or the session it waits on",
                |s| {
                    ladder::pass_up(&ladder::PassUp {
                        identity: &a.identity,
                        session: s,
                        ground: a.ground.as_deref(),
                        attempt: a.attempt.as_deref(),
                        to: a.to.as_deref(),
                    })
                },
            ),
        ),
        QuestionCommands::Settle(a) => (
            "settle",
            settle_cmd(&a).inspect(|_| a.identity.iter().for_each(|i| about::forget(i))),
        ),
        QuestionCommands::Seen(a) => (
            "seen",
            with_existing(
                &a.in_,
                "an answer is marked seen by the session it arrived for",
                |s| {
                    ladder::seen(&ladder::Seen {
                        answer: &a.answer,
                        session: s,
                    })
                },
            ),
        ),
        QuestionCommands::Precedent(a) => ("precedent", precedent_resolved(&a)),
        QuestionCommands::Withdraw(a) => (
            "withdraw",
            withdraw_args(&a).and_then(|_| {
                with_existing(
                    &a.in_,
                    "a question is withdrawn by its raiser or a session continuing it",
                    |s| withdraw_cmd(&a, s).inspect(|_| about::forget(&a.identity)),
                )
            }),
        ),
        QuestionCommands::Recheck(a) => (
            "recheck",
            match &a.need {
                Some(words) => Ok(recheck_words(words)),
                None => with_existing(
                    &a.in_,
                    "a need is re-checked by the session that raised it",
                    |s| recheck_cmd(a.identity.as_deref(), s),
                ),
            },
        ),
        QuestionCommands::Provisional(a) => ("provisional", provisional_cmd(&a)),
        QuestionCommands::Adopt(a) => ("adopt", lifecycle::adopt(&a.session, &a.under)),
        QuestionCommands::Ruling(a) => ("ruling", ruling::run(&a.in_, &a.unit)),
    }
}

fn report(name: &str, result: Result<Value, Failure>) -> ExitCode {
    match result {
        // `ruling` answers with one plain line, `<session> <id>`.
        Ok(Value::String(line)) if name == "ruling" => {
            println!("{line}");
            ExitCode::SUCCESS
        }
        Ok(v) => {
            emit(&v);
            ExitCode::SUCCESS
        }
        Err(f) => {
            eprintln!(
                "{}: {}",
                format!("shirabe question {name}").trim_end(),
                f.message
            );
            let mut err = Map::new();
            err.insert("exit".into(), json!(f.exit));
            err.insert("code".into(), json!(f.code));
            if let Some(field) = &f.field {
                err.insert("field".into(), json!(field));
            }
            if let Some(check) = &f.check {
                err.insert("check".into(), json!(check));
            }
            err.insert("message".into(), json!(f.message));
            for (k, v) in *f.extra {
                err.insert(k, v);
            }
            let mut out = Map::new();
            out.insert("v".into(), json!(1));
            // The question was raised: a caller finds its identity where a
            // raise that succeeded prints it.
            if f.exit == EXIT_RAISED_UNCONFIRMED {
                out.insert(
                    "identity".into(),
                    err.get("identity").cloned().unwrap_or(Value::Null),
                );
            }
            out.insert("error".into(), Value::Object(err));
            emit(&Value::Object(out));
            ExitCode::from(f.exit)
        }
    }
}

// ---------------------------------------------------------------------------
// Where a command records

/// Run a write in the session `--in` names, else the one resolved for the
/// harness session ([`session::for_write`]), opening its anchor when it has
/// none. `pre` runs first, so a write refused for its own arguments or koto's
/// version opens nothing. A write refused after this call opened the anchor
/// removes it again when it holds no decision ([`discarded`]). A resolved
/// session is named in the output as `recorded_in`, with how it was found as
/// `resolved`; with `--in` the output is what `f` printed.
fn with_in(
    given: &Option<String>,
    pre: impl FnOnce() -> Result<(), Failure>,
    f: impl FnOnce(&str) -> Result<Value, Failure>,
) -> Result<Value, Failure> {
    if let Some(g) = given {
        check_name("in", "--in", g)?;
    }
    pre()?;
    let r = session::for_write(given.as_deref(), None)?;
    let v = f(&r.name).map_err(|e| discarded(e, &r))?;
    Ok(annotate(v, &r))
}

/// A write that failed in an anchor it opened: remove the anchor when it
/// holds nothing ([`session::discard_unused`]) and say so on the failure as
/// `anchor_removed`, naming it. After a stopped call the message says so too,
/// since its advice may be to read that session. A failure in any other
/// session is returned unchanged, and so is one that left a question open:
/// the anchor holds it.
fn discarded(mut f: Failure, r: &session::Resolved) -> Failure {
    if f.exit == EXIT_RAISED_UNCONFIRMED {
        return f;
    }
    if session::discard_unused(r) {
        if f.exit == EXIT_KOTO_TIMEOUT {
            f.message.push_str(&format!(
                ". The session this command opened, {}, was read since: it held no decision, so nothing was recorded, and it was removed. Running the command again is safe",
                r.name
            ));
        }
        f.with("anchor_removed", json!(r.name))
    } else {
        f
    }
}

/// Run a write only an existing session can make: one recorded by the
/// question's raiser or addressee, or about what is at and below the
/// session. Without --in and with no session or anchor yet for the harness
/// session, it is refused before anything is opened, since a new anchor could
/// be none of those.
fn with_existing(
    given: &Option<String>,
    what: &str,
    f: impl FnOnce(&str) -> Result<Value, Failure>,
) -> Result<Value, Failure> {
    if let Some(g) = given {
        check_name("in", "--in", g)?;
    }
    koto::check_version()?;
    let Some(r) = session::for_write_existing(given.as_deref())? else {
        return Err(Failure::refused(
            "in",
            format!("--in was left off and this harness session has no koto session or anchor yet; {what}, so none was opened and nothing was recorded. Give --in <session>"),
        ));
    };
    let v = f(&r.name)?;
    Ok(annotate(v, &r))
}

/// `settle`: the session resolution and every koto read before the write
/// share READ_BUDGET, the write (`koto::write`) gets its own full bound, and
/// a read that stops on time leaves the settle owed (exit 10). A write that
/// itself runs past its bound keeps exit 6, since whether it landed is
/// unknown.
fn settle_cmd(a: &SettleArgs) -> Result<Value, Failure> {
    if a.on_intent {
        let identity = a.identity.clone().unwrap_or_default();
        return with_existing(
            &a.in_,
            "a question is closed on the owner's intent by the root of its tree",
            |s| {
                check_name("in", "--in", s)?;
                check_identity(&identity)?;
                lifecycle::settle_on_intent(
                    &identity,
                    s,
                    a.words.as_deref(),
                    a.source_link.as_deref(),
                    false,
                )
            },
        );
    }
    let session_used = std::cell::RefCell::new(a.in_.clone());
    let f = |s: &str| {
        *session_used.borrow_mut() = Some(s.to_string());
        ladder::settle(&ladder::Settle {
            identity: a.identity.as_deref(),
            session: s,
            what: a.what.as_deref(),
            chosen: a.chosen.as_deref(),
            reason: a.reason.as_deref(),
            basis: &a.basis,
            owner_note: a.owner_note.as_deref(),
            moot: a.moot,
        })
    };
    koto::take_write_started();
    let deadline = Instant::now() + READ_BUDGET.now();
    let result = koto::by(deadline, || {
        if a.identity.is_some() {
            with_existing(
                &a.in_,
                "a question is settled by the session it waits on or its raiser",
                f,
            )
        } else {
            with_in(&a.in_, koto::check_version, f)
        }
    });
    match result {
        Err(f) if f.exit == EXIT_KOTO_TIMEOUT && !koto::take_write_started() => {
            Err(settle_owed(a, session_used.into_inner(), &f))
        }
        r => r,
    }
}

/// The not-recorded result for `settle`. Its retry repeats what was given,
/// with `--in` the session given or resolved before the stop. A settle
/// carrying `--in` reads no harness state, so any process can run it.
fn settle_owed(a: &SettleArgs, in_: Option<String>, cause: &Failure) -> Failure {
    let mut retry: Vec<String> = vec!["shirabe".into(), "question".into(), "settle".into()];
    if let Some(i) = &a.identity {
        retry.push(i.clone());
    }
    // A session this command opened and removed again can't take the retry,
    // which opens its own.
    let in_ = in_.filter(|_| !cause.extra.contains_key("anchor_removed"));
    if let Some(s) = &in_ {
        retry.extend(["--in".to_string(), s.clone()]);
    }
    if a.moot {
        retry.push("--moot".to_string());
    }
    let mut add = |flag: &str, v: &Option<String>| {
        if let Some(v) = v {
            retry.extend([flag.to_string(), v.clone()]);
        }
    };
    add("--what", &a.what);
    add("--chosen", &a.chosen);
    add("--reason", &a.reason);
    add("--owner-note", &a.owner_note);
    for b in &a.basis {
        retry.extend(["--basis".to_string(), b.clone()]);
    }
    let from = if in_.is_some() {
        "any"
    } else {
        "harness_session"
    };
    let mut fields = Map::new();
    fields.insert("in".into(), json!(in_));
    fields.insert("chosen".into(), json!(a.chosen));
    fields.insert("reason".into(), json!(a.reason));
    fields.insert("basis".into(), json!(a.basis));
    fields.insert("owner_note".into(), json!(a.owner_note));
    fields.insert("what".into(), json!(a.what));
    fields.insert("moot".into(), json!(a.moot));
    let what = match &a.identity {
        Some(i) => format!("The settle of {i}"),
        None => "The relayed claim".to_string(),
    };
    // A stop inside the addressee walk: the retry as printed walks the same
    // chains in the same time, so it stops the same way unless koto gets
    // longer or the chains change.
    let walk = cause.extra.get("walk").cloned();
    if let Some(w) = &walk {
        fields.insert("walk".into(), w.clone());
    }
    fields.insert("retry_likely_to_help".into(), json!(walk.is_none()));
    let mut f = not_recorded(
        &what,
        a.identity.as_deref(),
        cause,
        retry,
        from,
        "once koto answers",
        fields,
    );
    if walk.is_some() {
        f.message.push_str(" The stop was in the addressee walk, so the retry walks the same chains and is unlikely to finish unless koto gets longer or the chain changes.");
    }
    f
}

fn annotate(mut v: Value, r: &session::Resolved) -> Value {
    if r.how != session::How::Given {
        if let Some(o) = v.as_object_mut() {
            o.insert("recorded_in".into(), json!(r.name));
            o.insert("resolved".into(), json!(r.how.as_str()));
        }
    }
    v
}

fn precedent_resolved(a: &PrecedentArgs) -> Result<Value, Failure> {
    let r = session::for_read_required(a.in_.as_deref())?;
    let v = precedent_cmd(a, &r.name)?;
    Ok(annotate(v, &r))
}

fn provisional_cmd(a: &ProvisionalArgs) -> Result<Value, Failure> {
    match &a.review {
        None => {
            let r = session::for_read_required(a.in_.as_deref())?;
            let v = provisional::list(&r.name, a.awaiting_review)?;
            Ok(annotate(v, &r))
        }
        Some(target) => with_existing(
            &a.in_,
            "a review is raised from the session whose position holds the provisional decision",
            |s| provisional::review(s, target),
        ),
    }
}

// ---------------------------------------------------------------------------
// Names and recipients

/// koto's own session-name shape, `^[a-zA-Z0-9][a-zA-Z0-9._-]*$`, within
/// 128 bytes. A name that passes can never read as an option to koto.
fn name_ok(s: &str) -> bool {
    let mut chars = s.chars();
    matches!(chars.next(), Some(c) if c.is_ascii_alphanumeric())
        && s.len() <= 128
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

/// Refuse a caller's session or anchor name that is not koto's name shape,
/// before it reaches any koto call.
fn check_name(field: &str, flag: &str, s: &str) -> Result<(), Failure> {
    if name_ok(s) {
        return Ok(());
    }
    Err(Failure::refused(
        field,
        format!("{flag} {s:?} is not a koto session name: it must start with a letter or digit and hold only letters, digits, `.`, `_` and `-`"),
    ))
}

/// Refuse a caller's question identity that is not `<session id>/<decision id>`.
fn check_identity(s: &str) -> Result<(), Failure> {
    if content::is_identity(s) {
        return Ok(());
    }
    Err(Failure::usage(format!(
        "{s:?} is not a question identity, <raiser session id>/<decision id>"
    )))
}

/// The recipients `raise` takes: `session:<name>`, `anchor:<name>` and
/// `person:owner`.
fn parse_recipient(to: &str) -> Result<String, Failure> {
    let refuse = |why: &str| {
        Failure::refused(
            "to",
            format!(
                "the recipient {to:?} {why}; give session:<name>, anchor:<name> or person:{OWNER}"
            ),
        )
    };
    match to.split_once(':') {
        Some(("session", n)) | Some(("anchor", n)) if name_ok(n) => Ok(to.to_string()),
        Some(("session", _)) | Some(("anchor", _)) => Err(refuse("has an empty or malformed name")),
        Some(("person", OWNER)) => Ok(to.to_string()),
        Some(("person", _)) => Err(refuse(&format!(
            "names a person other than {OWNER}; these commands take one person handle"
        ))),
        _ => Err(refuse("has no recipient type")),
    }
}

fn state_ok(s: &str) -> bool {
    match s.rsplit_once(':') {
        Some((state, visit)) => {
            name_ok(state)
                && !visit.is_empty()
                && !visit.starts_with('0')
                && visit.chars().all(|c| c.is_ascii_digit())
        }
        None => false,
    }
}

/// The most sessions [`default_recipient`] steps through looking for a live
/// dispatcher. It bounds a cycle in a damaged record.
const MAX_ORIGIN_HOPS: usize = 32;

/// What a refused default recipient tells the caller to give instead.
#[derive(Clone, Copy)]
enum Instead {
    /// `raise`: any session that can answer, or the owner.
    Raise,
    /// `pass-up`: only the owner, since a pass-up goes to the session's own
    /// dispatcher or to the owner.
    PassUp,
}

/// How a fenced or cancelled dispatcher stands, read under the walk's
/// budget. Any read that fails says nothing about it.
enum Standing {
    Live,
    /// Fenced by a confirmed supersede; the newest run that superseded it.
    Fenced(String),
    Cancelled,
}

fn standing(d: &str, deadline: Instant) -> Standing {
    koto::by(deadline, || {
        let Ok(chain) = koto::supersedes(d) else {
            return Standing::Live;
        };
        if let Some(newest) = chain.successors.last() {
            return Standing::Fenced(newest.clone());
        }
        match koto::cancelled(d) {
            Ok(true) => Standing::Cancelled,
            _ => Standing::Live,
        }
    })
}

/// [`standing`], with a read that fails or comes back incomplete an error
/// rather than a live dispatcher.
fn standing_strict(d: &str, deadline: Instant) -> Result<Standing, Failure> {
    koto::by(deadline, || {
        let chain = koto::supersedes(d)?;
        if !chain.complete {
            return Err(incomplete("succession chain", d));
        }
        if let Some(newest) = chain.successors.last() {
            return Ok(Standing::Fenced(newest.clone()));
        }
        match koto::cancelled_if_shown(d)? {
            Some(true) => Ok(Standing::Cancelled),
            Some(false) => Ok(Standing::Live),
            None => Err(incomplete("hierarchy", d)),
        }
    })
}

/// The refusal when what koto answered about `name` leaves out something a
/// pass-up past a link has to know.
fn incomplete(what: &str, name: &str) -> Failure {
    Failure::refused(
        "to",
        format!(
            "koto's {what} for {name} came back incomplete, so it doesn't show who can answer; nothing was recorded: {}",
            owner_instead()
        ),
    )
}

/// The default recipient: the session's dispatcher, or person:owner when
/// nothing dispatched it. `true` when the origin reads unrecorded.
///
/// A dispatcher that can no longer answer is not the recipient:
///
/// - one a confirmed supersede fenced (`koto session chain`) is replaced by
///   the newest run that superseded it, the run that took its place, as koto
///   stands a successor in its predecessor's place on the tree. When that
///   successor is the raising run itself or another member of the raising
///   run's own chain, the fenced run was the raising run's predecessor, not
///   its dispatcher, so the walk goes on from the fenced run's own origin;
/// - one koto records as cancelled (`koto session hierarchy`, read only when
///   no fence was found), with no run superseding it, is replaced by the run
///   that carried it when it names one ([`koto::CARRIED_BY`], read only for
///   a cancelled dispatcher, and counted only when the run it names holds
///   `coord/predecessor` naming the dispatcher back, as the pending listing
///   counts a carry), and otherwise stepped past to its own origin. A carry
///   pointer naming the raising run, or a run the walk already passed, is
///   taken as no pointer.
///
/// A successor or carrier that is dead too is judged the same way. A session
/// with no origin of its own that superseded another run, a takeover through
/// koto's fence, takes that run's place, and the walk goes on from its
/// origin; a takeover chain that ends with no dispatcher anywhere goes to the
/// owner, as a run nothing dispatched does. This is how a carried run finds the session
/// that dispatched its chain when its own link names the run it carried (a
/// carry written before the coordinate opener kept routes apart) or when it
/// holds no link at all.
///
/// Liveness reads (`koto session chain`, `koto session hierarchy`) take no
/// longer in all than [`WALK_BUDGET`]; one that fails or times out leaves
/// that dispatcher taken as live. Only a walk that stepped past a dead
/// dispatcher and then finds no live one (the chain ends with no origin, an
/// unrecorded one, comes back on itself, or runs past [`MAX_ORIGIN_HOPS`])
/// is refused, so nothing is recorded and the caller names `--to`. It never
/// falls back to person:owner then: the chain had a dispatcher, and the owner
/// isn't it. An anchor dispatcher is taken as koto names it.
fn default_recipient(session: &str, instead: Instead) -> Result<(String, bool), Failure> {
    dispatcher_walk(session, None, instead)
}

/// [`default_recipient`]'s walk. `first`, when given, is taken as the run
/// that dispatched `session`, in place of the one koto's origin names. It
/// stays a `session:` recipient even when it names an anchor, as koto keeps
/// a link's name. Only the link vouches for it, so the walk is then strict:
/// a read that fails, times out or comes back incomplete is an error, where
/// the default walk takes the dispatcher as live.
fn dispatcher_walk(
    session: &str,
    mut first: Option<&str>,
    instead: Instead,
) -> Result<(String, bool), Failure> {
    let strict = first.is_some();
    let deadline = Instant::now() + WALK_BUDGET.now();
    let mut at = session.to_string();
    // Every session whose origin the walk has read, so a cycle ends it.
    let mut seen: Vec<String> = Vec::new();
    // The dead dispatchers stepped past; a refusal needs at least one.
    let mut passed: Vec<String> = Vec::new();
    // The raising run's own chain, read once a fenced dispatcher needs it.
    let mut own: Option<Vec<String>> = None;
    let mut hops = 0;
    // How the walk ended without a recipient: `true` when the last origin
    // read unrecorded.
    let mut unrecorded = false;
    'walk: while hops < MAX_ORIGIN_HOPS {
        if seen.contains(&at) {
            break;
        }
        seen.push(at.clone());
        hops += 1;
        let origin = match first.take() {
            Some(d) => {
                json!({"state": "dispatched", "dispatcher": d, "dispatcher_kind": "workflow"})
            }
            None => koto::run(&["session", "origin", "--", &at])?
                .get("origin")
                .cloned()
                .unwrap_or(Value::Null),
        };
        let state = origin.get("state").and_then(Value::as_str).unwrap_or("");
        match state {
            "dispatched" => {
                let d = origin
                    .get("dispatcher")
                    .and_then(Value::as_str)
                    .unwrap_or("");
                let anchor =
                    origin.get("dispatcher_kind").and_then(Value::as_str) == Some("anchor");
                if !name_ok(d) {
                    return Err(Failure::refused(
                        "to",
                        format!("koto names a dispatcher for {at} that is not a session name; give --to"),
                    ));
                }
                if anchor {
                    return Ok((format!("anchor:{d}"), false));
                }
                let mut d = d.to_string();
                loop {
                    if seen.contains(&d) {
                        break 'walk;
                    }
                    let stands = if strict {
                        standing_strict(&d, deadline)?
                    } else {
                        standing(&d, deadline)
                    };
                    match stands {
                        Standing::Live => return Ok((format!("session:{d}"), false)),
                        Standing::Cancelled => {
                            if !passed.contains(&d) {
                                passed.push(d.clone());
                            }
                            // A run a carry replaced names the run that
                            // carried it; that run is judged in its place.
                            // One already passed, or the raiser itself, is
                            // no successor: step past to the cancelled run's
                            // own origin, as with no pointer.
                            let carrier = if strict {
                                koto::by(deadline, || koto::carried_to_read(&d))?
                            } else {
                                koto::by(deadline, || koto::carried_to(&d))
                            };
                            match carrier {
                                Some(c)
                                    if name_ok(&c)
                                        && c != session
                                        && !passed.contains(&c)
                                        && !seen.contains(&c) =>
                                {
                                    hops += 1;
                                    if hops >= MAX_ORIGIN_HOPS {
                                        break 'walk;
                                    }
                                    d = c;
                                }
                                _ => {
                                    at = d;
                                    continue 'walk;
                                }
                            }
                        }
                        Standing::Fenced(newest) => {
                            if !passed.contains(&d) {
                                passed.push(d.clone());
                            }
                            if own.is_none() {
                                // Unread, the raiser's chain is taken as
                                // holding only the raiser, unless strict.
                                let chain = koto::by(deadline, || koto::supersedes(session));
                                own = Some(match chain {
                                    Ok(c) if strict && !c.complete => {
                                        return Err(incomplete("succession chain", session))
                                    }
                                    Ok(c) => c.members,
                                    Err(r) if strict => return Err(r.into()),
                                    Err(_) => Vec::new(),
                                });
                            }
                            let ours = newest == session
                                || own.as_ref().is_some_and(|m| m.contains(&newest));
                            if ours || !name_ok(&newest) {
                                at = d;
                                continue 'walk;
                            }
                            hops += 1;
                            if hops >= MAX_ORIGIN_HOPS {
                                break 'walk;
                            }
                            d = newest;
                        }
                    }
                }
            }
            "none" => {
                // A takeover through koto's fence holds no link of its own;
                // the run it superseded stands in its place. A read that
                // fails finds none, unless strict.
                let p = match koto::by(deadline, || koto::supersedes(&at)) {
                    Ok(c) if strict && !c.complete => {
                        return Err(incomplete("succession chain", &at))
                    }
                    Ok(c) => c.superseded,
                    Err(r) if strict => return Err(r.into()),
                    Err(_) => None,
                };
                match p {
                    Some(p) if name_ok(&p) => at = p,
                    _ => break,
                }
            }
            _ => {
                unrecorded = true;
                break;
            }
        }
    }
    if passed.is_empty() {
        return Ok((format!("person:{OWNER}"), unrecorded));
    }
    let give = match instead {
        Instead::Raise => format!(
            "give --to session:<name> naming a live session that can answer it, or --to person:{OWNER}"
        ),
        Instead::PassUp => owner_instead(),
    };
    Err(Failure::refused(
        "to",
        format!(
            "{session}'s dispatcher can't answer and no live dispatcher was found above it ({} stepped past as cancelled or taken over); nothing was recorded: {give}",
            passed.join(", ")
        ),
    ))
}

/// The koto name a `session:` or `anchor:` recipient names, with whether it
/// is an anchor; `None` for a person, or a name koto never takes.
fn recipient_name(recipient: &str) -> Option<(&str, bool)> {
    let (name, anchor) = match recipient.split_once(':')? {
        ("session", n) => (n, false),
        ("anchor", n) => (n, true),
        _ => return None,
    };
    name_ok(name).then_some((name, anchor))
}

/// Whether koto holds a session or anchor named `name`. Only koto's own
/// not-found answer counts as no; any other failed read is an error.
fn holds(name: &str) -> Result<bool, Failure> {
    match koto::run(&["session", "origin", "--", name]) {
        Ok(_) => Ok(true),
        Err(r) if r.not_found() => Ok(false),
        Err(r) => Err(r.into()),
    }
}

/// [`holds`], taking only an answer that names `name` back as yes.
fn holds_shown(name: &str) -> Result<bool, Failure> {
    match koto::run(&["session", "origin", "--", name]) {
        Ok(o) if o.get("session").and_then(Value::as_str) == Some(name) => Ok(true),
        Ok(_) => Err(incomplete("origin", name)),
        Err(r) if r.not_found() => Ok(false),
        Err(r) => Err(r.into()),
    }
}

/// The context keys koto keeps a run's links under, each ending in the
/// linked name.
const DISPATCHED_BY: &str = "koto/links/dispatched-by/";
const HELD_BY: &str = "koto/links/held-by/";

/// Where a pass-up from `session` goes: [`default_recipient`], or the
/// dispatcher found past a link of the run's own to a name koto holds
/// nothing for, a harness session's name written by hand, say.
///
/// koto's readers disagree about a run with two dispatched-by links
/// (tsukumogami/koto#1192). This one follows `koto session origin`: the
/// dispatcher it names is the recipient whenever koto holds it, whatever
/// else the run links to. Only when koto answers that it holds no session or
/// anchor of that name, and the run's own link is what gave it, is another
/// looked for:
///
/// - the run's one other dispatched-by link to a name koto holds, judged by
///   the walk any dispatcher is, so a cancelled or superseded one is stepped
///   past, but with every read strict ([`dispatcher_walk`]). With two or
///   more, koto's origin says nothing about which is right, so none is
///   taken, by order or by name;
/// - with no such link, the dispatcher named by the origin of the anchor
///   holding the run. Every anchor holding it has to name the same one.
///
/// Whatever is found, koto has to hold it. Anything else is refused, and
/// once past the link a read that fails, times out or comes back incomplete
/// stops the pass-up, the liveness reads included, so nothing is recorded on a
/// guess. The refusal offers only person:owner, the one other recipient a
/// pass-up takes.
fn pass_up_recipient(session: &str) -> Result<String, Failure> {
    let (named, _) = default_recipient(session, Instead::PassUp)?;
    let Some((unheld, _)) = recipient_name(&named) else {
        return Ok(named);
    };
    if holds(unheld)? {
        return Ok(named);
    }
    let refuse = |why: String| {
        Failure::refused(
            "to",
            format!(
                "the recipient {named} resolves to no koto session or anchor: koto holds none named {unheld}, and {why}; nothing was recorded: {}",
                owner_instead()
            ),
        )
        .with("recipient", json!(named))
    };

    let listed = koto::run(&["context", "list", "--", session])?;
    let Some(keys) = listed
        .as_array()
        .and_then(|a| a.iter().map(Value::as_str).collect::<Option<Vec<_>>>())
    else {
        return Err(refuse(format!("{session}'s links could not be read")));
    };
    let linked = |kind: &str| -> Vec<&str> {
        keys.iter()
            .filter_map(|k| k.strip_prefix(kind))
            .filter(|n| name_ok(n))
            .collect()
    };

    let dispatchers = linked(DISPATCHED_BY);
    if !dispatchers.contains(&unheld) {
        return Err(refuse(format!("no link of {session}'s own names it")));
    }
    let mut held = Vec::new();
    for d in dispatchers {
        if d != unheld && d != session && holds_shown(d)? {
            held.push(d);
        }
    }
    let found = match held[..] {
        [] => holding_dispatcher(session, &linked(HELD_BY)).map_err(|e| match e {
            NoDispatcher::Read(f) => f,
            NoDispatcher::Why(why) => refuse(why),
        })?,
        [d] => dispatcher_walk(session, Some(d), Instead::PassUp)?.0,
        _ => {
            return Err(refuse(format!(
                "{session} links to more than one dispatcher koto does hold ({})",
                held.join(", ")
            )))
        }
    };
    match recipient_name(&found) {
        Some((name, _)) if holds_shown(name)? => Ok(found),
        _ => Err(refuse(format!(
            "the dispatcher found past it, {found}, is not one koto holds either"
        ))),
    }
}

/// What a refused pass-up can give instead. The owner is the one other
/// recipient it takes, and not on every ground.
fn owner_instead() -> String {
    format!(
        "give --to person:{OWNER}, with a --ground other than {}, which goes only to a coordinator",
        ladder::OUTSIDE_SCOPE
    )
}

/// Why [`holding_dispatcher`] found none: a failed read, or what it read.
enum NoDispatcher {
    Read(Failure),
    Why(String),
}

/// The one dispatcher that the origins of `anchors`, the anchors holding
/// `session`, name.
fn holding_dispatcher(session: &str, anchors: &[&str]) -> Result<String, NoDispatcher> {
    let mut found: Vec<String> = Vec::new();
    for a in anchors {
        let o = match koto::run(&["session", "origin", "--", a]) {
            Ok(o) => o,
            Err(r) if r.not_found() => {
                return Err(NoDispatcher::Why(format!(
                    "koto does not hold {a}, the anchor holding {session}, either"
                )))
            }
            Err(r) => return Err(NoDispatcher::Read(r.into())),
        };
        let field = |k: &str| o.pointer(&format!("/origin/{k}")).and_then(Value::as_str);
        // An anchor's origin is its own (`via` is the anchor) and names an
        // anchor. Anything else is a session that is no anchor, or a reply
        // cut short.
        match field("dispatcher") {
            Some(d)
                if field("state") == Some("dispatched")
                    && field("dispatcher_kind") == Some("anchor")
                    && o.get("via").and_then(Value::as_str) == Some(*a)
                    && name_ok(d) =>
            {
                let r = format!("anchor:{d}");
                if !found.contains(&r) {
                    found.push(r);
                }
            }
            _ => {
                return Err(NoDispatcher::Why(format!(
                    "the origin of {a}, which holds {session}, names no anchor that dispatched it"
                )))
            }
        }
    }
    match found.len() {
        0 => Err(NoDispatcher::Why(format!("no anchor holds {session}"))),
        1 => Ok(found.remove(0)),
        _ => Err(NoDispatcher::Why(format!(
            "the anchors holding {session} name different dispatchers ({})",
            found.join(", ")
        ))),
    }
}

/// Refuse a `session:` or `anchor:` recipient that koto holds no session or
/// anchor for. Nothing would ever read as that question's addressee, so no
/// session's answer could count for it and it would stay open for good. A
/// person, or a name koto holds, passes; a koto that does not answer is an
/// error, so nothing is recorded on a guess.
fn check_recipient_resolves(recipient: &str) -> Result<(), Failure> {
    let Some((name, _)) = recipient_name(recipient) else {
        return Ok(());
    };
    if holds(name)? {
        return Ok(());
    }
    Err(Failure::refused(
        "to",
        format!(
            "the recipient {recipient} resolves to no koto session or anchor: koto holds none named {name}, so no session could answer the question; nothing was recorded. Give the koto session or anchor name, not an instance or harness name"
        ),
    )
    .with("recipient", json!(recipient)))
}

/// Whether the session or anchor a question waits on can still answer it:
/// `live`; `stopped`, an anchor that has closed (koto holds its `-closed`
/// record) or a koto session at a terminal state; or `missing`, a name koto
/// holds nothing for. An anchor is judged by its close record however the
/// addressee names it: a dispatch link keeps it as `session:<name>`, and
/// `koto status` reads an anchor as open after it has closed. `None` for a
/// person addressee. No cache here: the one caller, `read_standings`, reads
/// each distinct addressee once.
fn addressee_standing(addressee: &str) -> Result<Option<&'static str>, Refused> {
    let Some((name, named_anchor)) = recipient_name(addressee) else {
        return Ok(None);
    };
    let origin = match koto::run(&["session", "origin", "--", name]) {
        Ok(origin) => origin,
        Err(r) if r.not_found() => return Ok(Some("missing")),
        Err(r) => return Err(r),
    };
    // koto gives an anchor's origin with `via` the anchor's own name, also
    // when another session dispatched the anchor. For any other session `via`
    // is null or the anchor that holds it.
    let anchor = named_anchor || origin.get("via").and_then(Value::as_str) == Some(name);
    let stopped = if anchor {
        let closed = format!("{name}{ANCHOR_CLOSED}");
        match koto::run(&["session", "origin", "--", &closed]) {
            Ok(_) => true,
            Err(r) if r.not_found() => false,
            Err(r) => return Err(r),
        }
    } else {
        let st = koto::run(&["status", name])?;
        st.get("is_terminal").and_then(Value::as_bool) == Some(true)
    };
    Ok(Some(if stopped { "stopped" } else { "live" }))
}

/// The suffix of the session koto records when an anchor closes.
const ANCHOR_CLOSED: &str = "-closed";

/// Whether koto reads `session`'s origin as unrecorded. A session koto says
/// does not exist reads as recorded (nothing to link); a koto that did not
/// answer is an error.
fn origin_unrecorded(session: &str, cache: &Origins) -> Result<bool, Refused> {
    if let Some(v) = cache.lock().unwrap_or_else(|e| e.into_inner()).get(session) {
        return Ok(*v);
    }
    // A session koto names in its own listing; one not in koto's name shape
    // is never passed back to it.
    if !name_ok(session) {
        return Ok(false);
    }
    let v = match koto::run(&["session", "origin", "--", session]) {
        Ok(o) => !matches!(
            o.pointer("/origin/state").and_then(Value::as_str),
            Some("dispatched") | Some("none")
        ),
        Err(r) if r.not_found() => false,
        Err(r) => return Err(r),
    };
    cache
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(session.to_string(), v);
    Ok(v)
}

/// The origins a listing has read, by session, shared by the listing's
/// pooled reads. Two reads of one session can race and both ask koto; each
/// writes the same answer.
type Origins = std::sync::Mutex<BTreeMap<String, bool>>;

// ---------------------------------------------------------------------------
// raise

fn read_content(path: &str) -> Result<Vec<u8>, Failure> {
    let limit = (content::MAX_STORED as u64) * 4;
    let mut buf = Vec::new();
    let res = if path == "-" {
        std::io::stdin()
            .lock()
            .take(limit + 1)
            .read_to_end(&mut buf)
    } else {
        std::fs::File::open(path).and_then(|f| f.take(limit + 1).read_to_end(&mut buf))
    };
    res.map_err(|e| Failure::refused("content", format!("the content could not be read: {e}")))?;
    if buf.len() as u64 > limit {
        return Err(Failure::refused(
            "content",
            "the content file is far past the 16 KiB bound on stored content",
        ));
    }
    Ok(buf)
}

/// The attempt a decision question rests on: it must be in the raising
/// session's run with result `undecided`. Returns `<session>:<id>`.
fn check_attempt(session: &str, attempt: Option<&str>) -> Result<String, Failure> {
    let Some(given) = attempt else {
        return Err(Failure::refused(
            "attempt",
            "a decision question needs the undecided attempt behind it: record the attempt (shirabe question attempt --result undecided) and give its id with --attempt",
        ));
    };
    let (want_session, want_id) = match given.split_once(':') {
        Some((s, i)) => (Some(s), i),
        None => (None, given),
    };
    if want_id.is_empty()
        || !want_id.bytes().all(|b| b.is_ascii_digit())
        || want_session.is_some_and(|s| !name_ok(s))
    {
        return Err(Failure::refused(
            "attempt",
            format!("--attempt {given:?} is not <decision id> or <session>:<decision id>"),
        ));
    }
    let in_arg = format!("--in={session}");
    let listed = koto::run(&["decisions", "attempts", &in_arg])?;
    let attempts = listed
        .get("attempts")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    let found = attempts.iter().find(|a| {
        a.get("id").and_then(Value::as_str) == Some(want_id)
            && want_session.is_none_or(|s| a.get("session").and_then(Value::as_str) == Some(s))
    });
    let Some(a) = found else {
        return Err(Failure::refused(
            "attempt",
            format!("--attempt {given} names no attempt in {session}'s run"),
        ));
    };
    if a.get("result").and_then(Value::as_str) != Some("undecided") {
        return Err(Failure::refused(
            "attempt",
            format!("--attempt {given} names an attempt whose result is not undecided; a question rests on an undecided attempt"),
        ));
    }
    let s = a
        .get("session")
        .and_then(Value::as_str)
        .unwrap_or(session)
        .to_string();
    Ok(format!("{s}:{want_id}"))
}

/// The stored content of a question, or why there is none to use.
enum Stored {
    Good(Box<Content>),
    /// The question was raised with no packet: nothing is stored for it.
    NoPacket,
    Missing,
    Mismatch,
    Unreadable,
    /// It holds a key only a newer shirabe knows and a reader has to
    /// understand: the question is good, and can't be presented here.
    NeedsNewer(String),
}

/// A question's stored content. Only koto's own not-found answer, given on two
/// reads in a row, makes it `Missing`, and only its refusal of the content as
/// incomplete makes it the `Mismatch` the hash check here gives; a koto that
/// did not answer (a timeout, any other failure) is an error, so a healthy
/// question is never reported broken during a stall. An empty answer, or one
/// of white space alone, is an error too ([`Refused::no_answer`]).
fn read_stored(identity: &str, packet_want: Option<&str>) -> Result<Stored, Refused> {
    read_stored_by(identity, packet_want, koto::run_raw)
}

/// [`read_stored`], with koto run by `run`.
fn read_stored_by(
    identity: &str,
    packet_want: Option<&str>,
    run: impl Fn(&[&str]) -> Result<Vec<u8>, Refused>,
) -> Result<Stored, Refused> {
    let Some(want) = packet_want else {
        return Ok(Stored::NoPacket);
    };
    let read = ["decisions", "content", "read", "--", identity];
    let answer = match run(&read) {
        Err(r) if r.not_found() => run(&read),
        first => first,
    };
    match answer {
        Ok(bytes) if bytes.iter().all(u8::is_ascii_whitespace) => Err(koto::no_answer(&read)),
        Ok(bytes) => {
            if packet(&bytes) != want {
                return Ok(Stored::Mismatch);
            }
            Ok(match Content::from_stored(&bytes) {
                Ok(c) => Stored::Good(Box::new(c)),
                Err(r) if r.needs_newer => Stored::NeedsNewer(r.field),
                Err(_) => Stored::Unreadable,
            })
        }
        Err(r) if r.not_found() => Ok(Stored::Missing),
        Err(r) if r.content_mismatch() => Ok(Stored::Mismatch),
        Err(r) => Err(r),
    }
}

/// A question's history, `None` when koto answers that it holds no such
/// question, and an error when koto did not answer.
fn history_if_any(identity: &str) -> Result<Option<History>, Refused> {
    match History::read(identity) {
        Ok(h) => Ok(Some(h)),
        Err(r) if r.not_found() => Ok(None),
        Err(r) => Err(r),
    }
}

/// `depends_on` must name a question that exists, and following the chain
/// from it must not come back round.
fn check_dependency(dep: &str) -> Result<(), Failure> {
    match History::read(dep) {
        Ok(_) => {}
        Err(r) if r.code == "decision_not_found" => {
            return Err(Failure::refused(
                "depends_on",
                format!("`depends_on` names {dep}, which is no question koto holds"),
            ))
        }
        Err(r) => return Err(r.into()),
    }
    let mut seen = BTreeSet::new();
    seen.insert(dep.to_string());
    let mut cur = dep.to_string();
    for _ in 0..256 {
        let Some(h) = history_if_any(&cur)? else {
            break;
        };
        let Stored::Good(c) = read_stored(&cur, h.packet().as_deref())? else {
            break;
        };
        let Some(next) = c.depends_on else { break };
        if !seen.insert(next.clone()) {
            return Err(Failure::refused(
                "depends_on",
                format!("`depends_on` names {dep}, whose own dependencies come back round to {next}: that would close a cycle"),
            ));
        }
        cur = next;
    }
    Ok(())
}

struct TempFile(PathBuf);

impl TempFile {
    fn create(bytes: &[u8]) -> std::io::Result<TempFile> {
        use std::os::unix::fs::OpenOptionsExt;
        let mut rnd = [0u8; 8];
        getrandom::getrandom(&mut rnd).map_err(|e| std::io::Error::other(e.to_string()))?;
        let hex: String = rnd.iter().map(|b| format!("{b:02x}")).collect();
        let path = std::env::temp_dir().join(format!("shirabe-question-{hex}.json"));
        let mut f = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&path)?;
        let t = TempFile(path);
        f.write_all(bytes)?;
        Ok(t)
    }
}

impl Drop for TempFile {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

/// The identity of the question `rec`, a recorded escalate `id`, holds, or
/// `None` when koto's record gives no session id.
fn identity_in(rec: &Value, id: &str) -> Option<String> {
    let sid = rec.pointer("/decision/session/id")?.as_str()?;
    Some(format!("{sid}/{id}"))
}

/// How a message names that question.
fn recorded_as(rec: &Value, id: &str) -> String {
    identity_in(rec, id).unwrap_or_else(|| format!("<session id>/{id}"))
}

/// What a message says of a question whose withdrawal failed.
fn not_withdrawn(named: &str) -> String {
    format!("the question {named} could not be withdrawn and may still be open: read its history (`koto decisions history {named}`) before raising it again")
}

/// `raise`'s failure once its escalate `id` was recorded and a later call
/// failed, with what became of the escalate. A withdrawn one leaves nothing
/// open, so after a timeout the question can be raised again; one that may
/// still be open has its history read first.
fn cleaned_up(r: &koto::Refused, rec: &Value, in_: &str, id: &str, withdrawn: bool) -> Failure {
    let mut f = Failure::koto(r)
        .with("withdrawn", json!(withdrawn))
        .with("id", json!(id));
    let named = recorded_as(rec, id);
    if !withdrawn {
        f = f.with_identity(identity_in(rec, id));
    }
    let what = r.stopped.as_ref().unwrap_or(&f.message);
    let done = if withdrawn {
        "withdrawn"
    } else {
        "left in place and could not be withdrawn"
    };
    let next = match (&r.stopped, withdrawn) {
        (None, true) => String::new(),
        (None, false) => {
            f.message = format!("{what}; {}", not_withdrawn(&named));
            return f;
        }
        (Some(_), true) => format!(
            ", so no question is open and running the command again is safe. {}",
            koto::give_longer()
        ),
        (Some(_), false) => format!(
            ": read its history (`koto decisions history {named}`) first, and while it is open withdraw it (`shirabe question withdraw {named} --in {in_} --reason <why>`) before raising the question again. {}",
            koto::give_longer()
        ),
    };
    f.message = format!("{what}; the escalate {id} was {done}{next}");
    f
}

fn withdraw(session: &str, id: &str, reason: &str) -> bool {
    let in_arg = format!("--in={session}");
    let reason_arg = format!("--reason={reason}");
    koto::run(&[
        "decisions",
        "answer",
        &in_arg,
        "--outcome=withdrawn",
        &reason_arg,
        "--by=session",
        "--",
        session,
        id,
    ])
    .is_ok()
}

/// The reference `--about` gives, refused unless it is one whole URL.
fn about_arg(a: &RaiseArgs) -> Result<Option<about::Link>, Failure> {
    let Some(s) = &a.about else {
        return Ok(None);
    };
    about::Link::parse(s).map(Some).ok_or_else(|| {
        Failure::refused(
            "about",
            format!(
                "--about {s:?} is not a pull request or issue URL: give {}",
                about::FORM
            ),
        )
    })
}

/// What `raise` can check before it knows its session: koto's version, the
/// form of `--about` and, for content read from a file, that the content
/// parses. Content on standard input is read once, by `raise` itself, and so
/// is content that carries a question over, which takes a read of koto's.
fn raise_pre(a: &RaiseArgs) -> Result<(), Failure> {
    koto::check_version()?;
    about_arg(a)?;
    if a.content != "-" && a.carries.is_none() {
        content::parse_raised(&read_content(&a.content)?)?;
    }
    Ok(())
}

/// The content `raise` was given, held to the rules on a new question or, with
/// `--carries`, compared with the question it names.
fn raise_content(a: &RaiseArgs) -> Result<content::Given, Failure> {
    let bytes = read_content(&a.content)?;
    let Some(old) = &a.carries else {
        return Ok(content::parse_raised(&bytes)?);
    };
    check_identity(old)?;
    let h = History::read(old)?;
    let stored = match read_stored(old, h.packet().as_deref())? {
        Stored::Good(c) => c,
        _ => {
            return Err(Failure::refused(
                "carries",
                format!("--carries {old}: that question's stored content is missing or can't be used, so nothing can be compared with it; ask the question afresh, without --carries"),
            ))
        }
    };
    content::parse_carried(&bytes, &stored).map_err(|r| not_the_same(r, old))
}

/// `r`, a refusal under the rules on a new question, of content `--carries`
/// was given with: it says why those rules apply.
fn not_the_same(mut r: Refusal, old: &str) -> Failure {
    r.message = format!(
        "{}. This isn't, part for part, what {old} stores, so it is held to the rules on a new question",
        r.message.trim_end_matches('.')
    );
    r.into()
}

fn raise(a: &RaiseArgs, in_: &str) -> Result<Value, Failure> {
    check_name("in", "--in", in_)?;
    koto::check_version()?;
    let content::Given { content, let_off } = raise_content(a)?;
    if let Some(s) = &a.state {
        if !state_ok(s) {
            return Err(Failure::refused(
                "state",
                format!("--state {s:?} is not <state>:<visit> (a state name, then a whole number from 1)"),
            ));
        }
    }
    let is_need = matches!(content.body, Body::Need { .. });
    let owner = format!("person:{OWNER}");
    let (recipient, unlinked) = match &a.to {
        Some(to) => {
            let r = parse_recipient(to)?;
            if is_need && r != owner {
                return Err(Failure::refused(
                    "to",
                    format!("a need goes to {owner}; --to {to} names someone else"),
                ));
            }
            (r, false)
        }
        None if is_need => (owner.clone(), false),
        None => default_recipient(in_, Instead::Raise)?,
    };
    check_recipient_resolves(&recipient)?;
    if recipient.starts_with("person:") && !let_off {
        content.require_next().map_err(|r| match &a.carries {
            Some(old) => not_the_same(r, old),
            None => r.into(),
        })?;
    }
    let basis = if is_need {
        if a.attempt.is_some() {
            return Err(Failure::refused(
                "attempt",
                "a need rests on no attempt; leave --attempt out",
            ));
        }
        None
    } else {
        Some(check_attempt(in_, a.attempt.as_deref())?)
    };
    if let Some(dep) = &content.depends_on {
        check_dependency(dep)?;
    }
    let about = about_arg(a)?;
    let mut extra = Vec::new();
    if let Some(l) = &about {
        extra.push(format!("--evidence={}", l.evidence()));
    }
    let mut key_unchecked = None;
    if let Some(key) = &a.key {
        if let Some(l) = &a.links_to {
            check_identity(l)?;
        }
        key_unchecked = lifecycle::check_key(in_, key, a.links_to.as_deref())?;
        extra.push(format!("--subject=key={key}"));
        if let Some(l) = &a.links_to {
            extra.push(format!("--subject=links_to={l}"));
        }
    }

    let mut raised = record_question_with(
        in_,
        &content,
        &recipient,
        unlinked,
        basis.as_deref(),
        a.state.as_deref(),
        &extra,
    );
    // What the output holds past the question itself, whether its content was
    // confirmed or not: either way the question is open.
    let out = match &mut raised {
        Ok(out) => out.as_object_mut(),
        Err(f) if f.exit == EXIT_RAISED_UNCONFIRMED => Some(&mut *f.extra),
        Err(_) => None,
    };
    if let Some(out) = out {
        let without_next = content.without_next();
        if !without_next.is_empty() {
            out.insert("without_next".into(), json!(without_next));
        }
        if let Some(old) = &a.carries {
            out.insert("carries".into(), json!(old));
        }
        if let Some(l) = &about {
            out.insert("about".into(), json!(l.url()));
        }
        if let Some(words) = key_unchecked {
            out.insert("key_unchecked".into(), json!(words));
        }
        // Known here from the start, so no listing on this machine reads koto
        // for it.
        if let Some(identity) = out.get("identity").and_then(Value::as_str) {
            about::keep(
                identity,
                &about.map_or(about::Reference::None, about::Reference::Named),
            );
        }
    }
    raised
}

/// What reading a question's content back right after its write showed.
enum ReadBack {
    /// The bytes that were written.
    Same,
    /// koto answered, and what it holds isn't what was written: other bytes,
    /// its refusal of the content as incomplete, or not found on both reads.
    /// A write whose answer names no question counts here too.
    Different,
    /// koto gave no answer to go by, for the reason held.
    Unread(Refused),
}

/// Read `identity`'s content back and compare it with `stored`. A read that
/// failed is made once more, unless it was stopped at its time bound: a second
/// one would only double the wait. Not found counts only when both reads say
/// it, since koto has just confirmed the write.
fn read_back(identity: &str, stored: &[u8]) -> ReadBack {
    let argv = ["decisions", "content", "read", "--", identity];
    let read = || match koto::run_raw(&argv) {
        Ok(b) if b.iter().all(u8::is_ascii_whitespace) => Err(koto::no_answer(&argv)),
        r => r,
    };
    let compare = |b: Vec<u8>| {
        if b == stored {
            ReadBack::Same
        } else {
            ReadBack::Different
        }
    };
    let first = match read() {
        Ok(b) => return compare(b),
        Err(r) if r.content_mismatch() => return ReadBack::Different,
        Err(r) if r.timed_out() => return ReadBack::Unread(r),
        Err(r) => r,
    };
    match read() {
        Ok(b) => compare(b),
        Err(r) if r.content_mismatch() => ReadBack::Different,
        Err(r) if r.not_found() && first.not_found() => ReadBack::Different,
        // Not found on this read alone is no reason to give: the other is.
        Err(r) if r.not_found() => ReadBack::Unread(first),
        Err(r) => ReadBack::Unread(r),
    }
}

/// `raise`'s failure for a question koto stored and whose content couldn't be
/// read back: it is open, and the caller has to know that from the message
/// alone, since raising it again would make a second question.
fn raised_unconfirmed(r: &Refused, identity: &str, in_: &str, id: &str) -> Failure {
    let why = r.stopped.as_ref().unwrap_or(&r.error);
    Failure::new(
        EXIT_RAISED_UNCONFIRMED,
        "raised_unconfirmed",
        format!("the question {identity} is open, but the content koto stored for it could not be read back, so it is not confirmed ({why}); do not raise it again: `shirabe question pending --in {in_}` lists it, as unread until its content can be read"),
    )
    .with("identity", json!(identity))
    .with("session", json!(in_))
    .with("id", json!(id))
}

/// Record a validated question as an escalate in `in_` and store its
/// content once, read back and compared. A failed write withdraws the
/// escalate, and so does content that reads back different. One whose content
/// can't be read back stays open ([`raised_unconfirmed`]). Shared by `raise` and `provisional --review`.
/// `extra` holds further flags for the escalate: a raise's key and link,
/// and a review's `--basis` naming the judgment it reviews.
fn record_question_with(
    in_: &str,
    content: &Content,
    recipient: &str,
    unlinked: bool,
    basis: Option<&str>,
    state: Option<&str>,
    extra: &[String],
) -> Result<Value, Failure> {
    let stored = content.stored();
    let hash = packet(&stored);
    // Every caller-derived value goes in `--option=value` form, so none can
    // read as an option of its own, and the session follows `--`.
    let mut args: Vec<String> = vec![
        "decisions".into(),
        "record".into(),
        "--kind=escalate".into(),
        "--outcome=escalated".into(),
        "--subject=question=q".into(),
        format!("--subject=text={}", content.ask),
        format!("--subject=recipient={recipient}"),
        format!("--subject=label={}", content.label),
        format!("--subject=need={}", content.need()),
        format!("--subject=packet={hash}"),
    ];
    if let Some(s) = state {
        args.push(format!("--subject=state={s}"));
    }
    args.extend(extra.iter().cloned());
    if let Some(b) = basis {
        args.push(format!("--basis={b}"));
    }
    args.push("--by=session".into());
    args.push("--".into());
    args.push(in_.to_string());
    let argv: Vec<&str> = args.iter().map(String::as_str).collect();
    let rec = koto::run(&argv)?;
    let id = rec
        .get("id")
        .and_then(Value::as_str)
        .ok_or_else(|| {
            Failure::new(
                EXIT_KOTO_REFUSED,
                "koto_output",
                "koto recorded the question but printed no id",
            )
        })?
        .to_string();

    let file = TempFile::create(&stored).map_err(|e| {
        let withdrawn = withdraw(
            in_,
            &id,
            "shirabe question raise could not stage the content for koto",
        );
        let named = recorded_as(&rec, &id);
        let done = if withdrawn {
            "the question was withdrawn".to_string()
        } else {
            not_withdrawn(&named)
        };
        Failure::new(
            EXIT_KOTO_REFUSED,
            "content_write",
            format!("the content could not be staged for koto ({e}); {done}"),
        )
        .with_identity(identity_in(&rec, &id))
        .with("withdrawn", json!(withdrawn))
    })?;
    let path = file.0.to_string_lossy().to_string();
    let file_arg = format!("--file={path}");
    let written = koto::run(&["decisions", "content", "write", &file_arg, "--", in_, &id]);
    drop(file);
    let written = match written {
        Ok(w) => w,
        Err(r) => {
            let withdrawn = withdraw(
                in_,
                &id,
                &format!(
                    "the content write failed ({}), so the question was withdrawn",
                    r.code
                ),
            );
            return Err(cleaned_up(&r, &rec, in_, &id, withdrawn));
        }
    };
    let identity = written
        .get("question")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    // A write that named no question isn't a confirmed one.
    let back = if identity.is_empty() {
        ReadBack::Different
    } else {
        read_back(&identity, &stored)
    };
    match back {
        ReadBack::Same => {}
        ReadBack::Unread(r) => return Err(raised_unconfirmed(&r, &identity, in_, &id)),
        ReadBack::Different => {
            let (known, what, why) = if identity.is_empty() {
                (
                    identity_in(&rec, &id),
                    "is not confirmed: koto's answer to the write names no question",
                    "koto's answer to the content write named no question",
                )
            } else {
                (
                    Some(identity),
                    "does not read back as written",
                    "the stored content did not read back as written",
                )
            };
            let named = known.clone().unwrap_or_else(|| recorded_as(&rec, &id));
            let withdrawn = withdraw(in_, &id, why);
            let done = if withdrawn {
                "the question was withdrawn".to_string()
            } else {
                not_withdrawn(&named)
            };
            return Err(Failure::unpresentable(
                "content_mismatch",
                format!("the content koto stored for {named} {what}; {done}"),
            )
            .with_identity(known)
            .with("withdrawn", json!(withdrawn)));
        }
    }
    let mut out = Map::new();
    out.insert("v".into(), json!(1));
    out.insert("identity".into(), json!(identity));
    out.insert("session".into(), json!(in_));
    out.insert("id".into(), json!(id));
    out.insert("recipient".into(), json!(recipient));
    out.insert("unlinked".into(), json!(unlinked));
    out.insert("need".into(), json!(content.need()));
    out.insert("label".into(), json!(content.label));
    out.insert("packet".into(), json!(hash));
    out.insert("bytes".into(), json!(stored.len()));
    out.insert(
        "prompt_header".into(),
        written.get("prompt_header").cloned().unwrap_or(Value::Null),
    );
    if let Some(s) = state {
        out.insert("state".into(), json!(s));
    }
    if let Some(b) = basis {
        out.insert("attempt".into(), json!(b));
    }
    if let Some(d) = &content.depends_on {
        out.insert("depends_on".into(), json!(d));
    }
    Ok(Value::Object(out))
}

// ---------------------------------------------------------------------------
// time

/// Seconds since the epoch of a koto time, `YYYY-MM-DDTHH:MM:SS[.fff]Z`.
fn epoch_seconds(t: &str) -> Option<i64> {
    let b = t.as_bytes();
    if b.len() < 20
        || b[4] != b'-'
        || b[7] != b'-'
        || b[10] != b'T'
        || b[13] != b':'
        || b[16] != b':'
        || !t.ends_with('Z')
    {
        return None;
    }
    let n = |r: std::ops::Range<usize>| t.get(r)?.parse::<i64>().ok();
    let (y, m, d) = (n(0..4)?, n(5..7)?, n(8..10)?);
    let (hh, mm, ss) = (n(11..13)?, n(14..16)?, n(17..19)?);
    // Days from the civil date (Howard Hinnant's algorithm).
    let y2 = if m <= 2 { y - 1 } else { y };
    let era = if y2 >= 0 { y2 } else { y2 - 399 } / 400;
    let yoe = y2 - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146097 + doe - 719468;
    Some(days * 86400 + hh * 3600 + mm * 60 + ss)
}

fn now_seconds() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

// ---------------------------------------------------------------------------
// pending

fn recipient_string(v: &Value) -> Value {
    if let Some(s) = v.as_str() {
        return json!(s);
    }
    let kind = v.get("kind").and_then(Value::as_str);
    let name = v
        .get("name")
        .or_else(|| v.get("handle"))
        .and_then(Value::as_str);
    match (kind, name) {
        (Some(k), Some(n)) => json!(format!("{k}:{n}")),
        _ => v.get("value").cloned().unwrap_or(Value::Null),
    }
}

/// One open question with what `pending` lists for it.
struct Listed {
    identity: String,
    element: Map<String, Value>,
    waiting: usize,
    time: String,
    held: bool,
    content: Option<Content>,
    header: Option<String>,
}

struct Pending {
    questions: Vec<Listed>,
    incomplete: Vec<Value>,
}

/// How long the reads past the required ones may take together: the
/// position, what is open below it, the provisional read, and the reads
/// behind `answered` and `unseen`. Each of them is also held to
/// `koto::call_timeout`. The required reads come first, each held to
/// `koto::call_timeout` alone, so a listing takes the required reads plus at
/// most this.
const LISTING_BUDGET: koto::Shared = koto::Shared::secs(20);

/// A question an open-questions read listed, with its own reads done: its
/// history, its stored content, the question it depends on and its raiser's
/// origin.
struct Entry {
    q: Value,
    /// The combined read's item for the question.
    item: Value,
    for_owner: bool,
    /// None when this machine couldn't read the question's history.
    h: Option<History>,
    raiser: String,
    qid: String,
    content: Option<Content>,
    time: String,
    depends_on: Option<String>,
    held: bool,
    waiting: usize,
    unlinked: bool,
    /// `addressee_standing`'s answer for the addressee: null until
    /// `read_standings` reads it, and when that read did not finish.
    standing: Value,
    /// Why the question's history couldn't be read here, when it couldn't.
    history_error: Option<String>,
}

/// A listed question once its reads are done: listed, or open but unable to
/// be presented.
enum Enriched {
    Listed(Box<Entry>),
    Incomplete(Value),
}

/// The open questions read so far, by identity.
#[derive(Default)]
struct Gathered {
    entries: BTreeMap<String, Entry>,
    incomplete: BTreeMap<String, Value>,
}

impl Gathered {
    fn knows(&self, identity: &str) -> bool {
        self.entries.contains_key(identity) || self.incomplete.contains_key(identity)
    }

    fn add(&mut self, identity: String, r: Enriched) {
        match r {
            Enriched::Listed(e) => {
                self.entries.insert(identity, *e);
            }
            Enriched::Incomplete(v) => {
                self.incomplete.insert(identity, v);
            }
        }
    }
}

/// One item of koto's combined read, as a listing uses it: its identity,
/// and the question in the shape the rest of the listing reads (`text`, the
/// `addressee` it waits on).
fn fleet_question(item: &Value) -> Option<(String, Value)> {
    let identity = item.get("identity")?.as_str()?.to_string();
    let q = json!({
        "identity": identity,
        "text": item.get("question").cloned().unwrap_or(Value::Null),
        "addressee": item.get("waiting_on").cloned().unwrap_or(Value::Null),
    });
    Some((identity, q))
}

/// What a listing's questions are read from: koto's combined read of the
/// tree and, only when that left something unread, this machine's store.
struct Reads {
    /// The items of both reads, each question once, and the tree's unread
    /// parts. None when neither read came back.
    read: Option<Value>,
    /// The combined read's error, when it didn't come back.
    tree_failed: Option<koto::Refused>,
    /// The store's read: None when the tree was read whole, so no store read
    /// was made.
    store: Option<Result<(), koto::Refused>>,
    took: Duration,
}

impl Reads {
    /// The tree part's message, saying what the store's read adds to it, or
    /// that answers wait when neither read came back.
    fn tree_words(&self, words: String) -> String {
        match self.store {
            Some(Ok(())) => {
                let place = match self.tree_failed {
                    Some(_) => "listed under `store`",
                    None => "listed all the same",
                };
                format!("{}. What `koto decisions open --person owner` finds in this machine's store is {place}; a question or need only that read found is marked `store_only` and may lie outside this session's tree. What else is open, on this machine or another, is unknown.", words.trim_end_matches('.'))
            }
            _ if self.tree_failed.is_some() => format!("{words}. What waits on the owner in this tree can't be listed, and the owner's answers can't be taken, until this read succeeds."),
            _ => words,
        }
    }

    /// The `store` part's error, when the store was read and that failed.
    fn store_error(&self) -> Option<Value> {
        let Some(Err(r)) = &self.store else {
            return None;
        };
        Some(part_error(
            &r.code,
            format!(
                "this machine's store wasn't read for the questions waiting on the owner that the tree's read may have missed, so what it holds is unknown, not none: {}",
                r.error
            ),
        ))
    }
}

/// The items of `koto decisions open --person owner`, the open questions in
/// this machine's store that wait on the owner, in the shape of the combined
/// read's, each marked `store_only`. It reads one store and no tree, so it
/// comes back when the combined read doesn't. It is held to
/// `koto::call_timeout` whole, apart from the combined read's cap.
fn store_items() -> Result<Vec<Value>, koto::Refused> {
    let v = koto::run(&["decisions", "open", "--person=owner"])?;
    let Some(questions) = v.get("questions").and_then(Value::as_array) else {
        return Err(koto::Refused {
            code: "koto_output".into(),
            field: None,
            check: None,
            reason: None,
            session: None,
            machine: None,
            fields: Vec::new(),
            stopped: None,
            error: "koto decisions open --person owner printed no `questions` list".into(),
        });
    };
    let now = now_seconds();
    Ok(questions
        .iter()
        .map(|q| {
            let age = q
                .get("time")
                .and_then(Value::as_str)
                .and_then(epoch_seconds)
                .map(|t| (now - t).max(0));
            json!({
                "identity": q["identity"],
                "question": q["text"],
                "raised_by": q["session"],
                // The store's read doesn't say, and the store can hold a copy
                // of another machine's session.
                "machine": "machine not known",
                "age_seconds": age,
                "waiting_on": format!("person:{OWNER}"),
                "kind": "open",
                "store_only": true,
            })
        })
        .collect())
}

/// Whether koto refused a combined read because it holds no such position,
/// told by koto's code: `unknown_session` or, for an anchor, `no_anchor`.
fn no_such_position(r: &koto::Refused) -> bool {
    matches!(r.code.as_str(), "unknown_session" | "no_anchor")
}

/// Add the store's items to a tree read that came back partial or not at
/// all. A question the tree's read named is kept as the tree has it. A tree
/// read koto refused fails the command, as it did before, when the store
/// can't be read either or koto holds no such position.
fn with_store(fleet: Result<Value, koto::Refused>, started: Instant) -> Result<Reads, Failure> {
    let (mut read, tree_failed) = match fleet {
        Ok(v) => (Some(v), None),
        Err(r) if no_such_position(&r) => return Err(Failure::koto(&r)),
        Err(r) => (None, Some(r)),
    };
    let whole = read
        .as_ref()
        .is_some_and(|v| v["unread"].as_array().is_none_or(Vec::is_empty));
    let mut store = None;
    if !whole {
        store =
            Some(match store_items() {
                Ok(items) => {
                    let v = read.get_or_insert_with(|| json!({"items": [], "unread": []}));
                    if let Some(all) = v["items"].as_array_mut() {
                        let known: BTreeSet<String> = all
                            .iter()
                            .filter_map(|i| i["identity"].as_str().map(str::to_string))
                            .collect();
                        all.extend(items.into_iter().filter(|i| {
                            i["identity"].as_str().is_some_and(|id| !known.contains(id))
                        }));
                    }
                    Ok(())
                }
                Err(r) => Err(r),
            });
    }
    if let (Some(r), Some(Err(_))) = (&tree_failed, &store) {
        if !r.timed_out() {
            return Err(Failure::koto(r));
        }
    }
    Ok(Reads {
        read,
        tree_failed,
        store,
        took: started.elapsed(),
    })
}

/// koto's combined read from `position` (`decisions open --person owner
/// --at <position> --format v1`), with the time it took. When it leaves
/// parts unread, runs past its cap or is refused, this machine's store is
/// read too ([`with_store`]) and the listing goes on with the tree marked
/// unread (`tree_error`), as it does for any part it can do without.
///
/// `own` is the session the listing is for (the position, or the session
/// whose anchor the position is). koto's walk reaches a question through its
/// raiser, so a question carried sideways to a run that replaced another
/// (`koto decisions carry` from a lane's open step to its successor) is not
/// below the successor and stays below the predecessor. The read is put
/// right at both ends ([`with_succession`]): the successor also lists what
/// its earlier runs' trees hold waiting on it, and the predecessor no longer
/// lists what was carried on to a later run.
///
/// `also` names further anchors `own` is held by (`session::for_listing`).
/// Their trees are read at the same time, each under `cap`, and added: a
/// question in more than one is listed once (`gather_fleet`), and a tree
/// that isn't read is named in `unread`, with the parts given in `unread`.
fn read_fleet(
    position: &str,
    own: &str,
    cap: Duration,
    also: &[String],
    unread: Vec<Value>,
) -> Result<Reads, Failure> {
    let started = Instant::now();
    let positions: Vec<&str> = std::iter::once(position)
        .chain(also.iter().map(String::as_str))
        .collect();
    let mut reads = koto::pooled(&positions, koto::READ_POOL, |p| {
        koto::fleet_read(OWNER, p, cap)
    })
    .into_iter();
    match reads.next().expect("the position is read") {
        Ok(mut v) => {
            add_unread(&mut v, unread);
            for (anchor, read) in also.iter().zip(reads) {
                add_tree(&mut v, anchor, own, read);
            }
            let v = with_succession(v, position, own, started, cap);
            with_store(Ok(v), started)
        }
        Err(r) => with_store(Err(r), started),
    }
}

/// Add the tree of `anchor`, another anchor of `own`, to the combined read
/// `v`. A part both trees couldn't read is named once.
fn add_tree(v: &mut Value, anchor: &str, own: &str, read: Result<Value, koto::Refused>) {
    let parts = match read {
        Ok(tree) => {
            if let Some(items) = v.get_mut("items").and_then(Value::as_array_mut) {
                items.extend(tree["items"].as_array().cloned().unwrap_or_default());
            }
            tree["unread"].as_array().cloned().unwrap_or_default()
        }
        Err(r) => vec![json!({
            "machine": "this machine",
            "part": format!("the tree of {anchor}, another anchor of {own}"),
            "reason": r.error,
        })],
    };
    let known = v["unread"].as_array().cloned().unwrap_or_default();
    add_unread(
        v,
        parts.into_iter().filter(|p| !known.contains(p)).collect(),
    );
}

/// How many of a session's earlier runs a listing reads for questions
/// carried in from them, nearest first. Each is a whole combined read under
/// the listing's one time cap, so the number is kept small; the open step
/// carries a predecessor's questions as it takes over, so they sit at the
/// nearest run, and anything older is named in `unread`.
const PREDECESSOR_READS: usize = 3;

/// The combined read `v` from `position`, put right for `own`'s succession
/// chain (`koto::succession`, local and bounded to the chain's members):
///
/// - an item carried on to a later run of `own` (kind `carried`, waiting on
///   that run) is dropped, since it is listed there now;
/// - for each of the `PREDECESSOR_READS` nearest earlier runs, the combined
///   read from it is taken under what is left of `cap`, and each item there
///   waiting on `own` or `position` that `v` doesn't already list is added,
///   with its raiser, machine and age as koto gives them. From a run known
///   only by the two keys a carry leaves, so is each item that still waits
///   on the owner. An earlier run's
///   read that fails or runs out of time is named in `unread`, never taken
///   as nothing carried in.
///
/// Earlier runs past the nearest `PREDECESSOR_READS` are named in `unread`.
/// A koto with no `session chain` command lists the session as koto read it;
/// a chain read that fails is named in `unread`, so a question carried in
/// from an earlier run is never dropped without a word.
fn with_succession(
    mut v: Value,
    position: &str,
    own: &str,
    started: Instant,
    cap: Duration,
) -> Value {
    let (older, newer) = match koto::succession(own) {
        Ok(Some(chain)) => chain,
        Ok(None) => (Vec::new(), Vec::new()),
        Err(why) => {
            add_unread(
                &mut v,
                vec![json!({
                    "machine": "this machine",
                    "part": format!("the succession chain of {own}"),
                    "reason": why,
                })],
            );
            return v;
        }
    };
    let waits_on = |item: &Value, names: &[&str]| {
        item.get("waiting_on")
            .and_then(Value::as_str)
            .is_some_and(|w| {
                names
                    .iter()
                    .any(|n| w == format!("session:{n}") || w == format!("anchor:{n}"))
            })
    };
    let newer: Vec<&str> = newer.iter().map(String::as_str).collect();
    if let Some(items) = v.get_mut("items").and_then(Value::as_array_mut) {
        items.retain(|i| {
            !(i.get("kind").and_then(Value::as_str) == Some("carried") && waits_on(i, &newer))
        });
    }
    let here = [own, position];
    let mut seen: BTreeSet<String> = v["items"]
        .as_array()
        .map(Vec::as_slice)
        .unwrap_or(&[])
        .iter()
        .filter_map(|i| {
            i.get("identity")
                .and_then(Value::as_str)
                .map(str::to_string)
        })
        .collect();
    // The earlier runs to read, nearest first: the runs `own` was carried
    // from, then each run it superseded with the runs that one was carried
    // from. Collection stops one past the reads, so a longer history is
    // said to be unread.
    let deadline = started + cap;
    let mut earlier: Vec<String> = Vec::new();
    let superseded: Vec<String> = older.iter().rev().cloned().collect();
    'collect: for run in std::iter::once(own.to_string()).chain(superseded) {
        let mut r = run;
        loop {
            if r != own {
                // Met before: its carries are already followed, and a
                // cycle of carry keys ends here.
                if earlier.contains(&r) {
                    break;
                }
                if earlier.len() > PREDECESSOR_READS {
                    break 'collect;
                }
                earlier.push(r.clone());
            }
            // A read that fails is taken as no carry.
            match koto::by(deadline, || koto::carried_from_read(&r, None)) {
                Ok(Some(p)) if p != own => r = p,
                _ => break,
            }
        }
    }
    let mut added = Vec::new();
    let mut unread = Vec::new();
    for pred in earlier.iter().take(PREDECESSOR_READS) {
        let left = cap.saturating_sub(started.elapsed());
        let read = if left.is_zero() {
            Err(format!(
                "no time was left of the {}-second cap to read it",
                cap.as_secs()
            ))
        } else {
            koto::fleet_read(OWNER, pred, left).map_err(|r| r.error)
        };
        // koto's chain doesn't name a run only the two carry keys know, so
        // nothing else lists what waits on the owner below it.
        let by_keys = !older.contains(pred);
        let owners = |item: &Value| {
            by_keys && item.get("waiting_on").and_then(Value::as_str) == Some("person:owner")
        };
        match read {
            Ok(p) => {
                for item in p["items"].as_array().cloned().unwrap_or_default() {
                    let Some(id) = item.get("identity").and_then(Value::as_str) else {
                        continue;
                    };
                    if (owners(&item) || waits_on(&item, &here)) && seen.insert(id.to_string()) {
                        added.push(item);
                    }
                }
                unread.extend(p["unread"].as_array().cloned().unwrap_or_default());
            }
            Err(why) => unread.push(json!({
                "machine": "this machine",
                "part": format!("the tree of {pred}, an earlier run of {own}"),
                "reason": why,
            })),
        }
    }
    // Earlier runs past the nearest few aren't read, so a question carried
    // in from one of them would be missed: say so, naming the nearest run
    // left out, rather than list as if the history had been read whole.
    if let Some(skipped) = earlier.get(PREDECESSOR_READS) {
        unread.push(json!({
            "machine": "this machine",
            "part": format!(
                "earlier runs of {own} from {skipped} back, past the nearest {PREDECESSOR_READS}"
            ),
            "reason": "a listing reads only the nearest earlier runs for questions carried in",
        }));
    }
    if let Some(items) = v.get_mut("items").and_then(Value::as_array_mut) {
        items.extend(added);
    }
    add_unread(&mut v, unread);
    v
}

/// Append `unread` parts to a listing's `unread` array, making it if absent.
fn add_unread(v: &mut Value, unread: Vec<Value>) {
    if unread.is_empty() {
        return;
    }
    if !v.get("unread").is_some_and(Value::is_array) {
        v["unread"] = json!([]);
    }
    if let Some(u) = v.get_mut("unread").and_then(Value::as_array_mut) {
        u.extend(unread);
    }
}

/// koto's `unread` parts, made safe to print.
fn printable_unread(parts: &[Value]) -> Vec<Value> {
    parts
        .iter()
        .map(|u| {
            json!({
                "machine": untrusted::text(u.get("machine").and_then(Value::as_str).unwrap_or("machine not known")),
                "part": untrusted::text(u.get("part").and_then(Value::as_str).unwrap_or("")),
                "reason": untrusted::text(u.get("reason").and_then(Value::as_str).unwrap_or("")),
            })
        })
        .collect()
}

/// The open questions `read_fleet` returned, each with its own reads done,
/// and koto's `unread` parts made safe to print. The items may include some,
/// or hold only those, that this machine's store alone gave (`store_only`):
/// the mark is kept on each, and one that closed since the store was listed
/// is left out, as the tree's read leaves out a closed question. With
/// `deadline`, each question's own reads run under it and a question whose
/// reads fail is returned as an `unread_questions` element rather than
/// failing the command; without it a failed read fails it.
fn gather_fleet(
    read: Value,
    g: &mut Gathered,
    origins: &Origins,
    deadline: Option<Instant>,
) -> Result<(Vec<Value>, Vec<Value>), Failure> {
    let tree_unread = printable_unread(read["unread"].as_array().map(Vec::as_slice).unwrap_or(&[]));
    let mut unread_questions = Vec::new();
    // The questions to read, each once. Their reads (history, stored
    // content, what they depend on, the raiser's origin) run on a bounded
    // pool, not one question after another behind the combined read: on a
    // store with thousands of sessions each read takes a while, and a serial
    // walk spent the whole budget on them.
    let mut todo: Vec<(String, Value, Value)> = Vec::new();
    let mut seen = BTreeSet::new();
    for item in read["items"].as_array().cloned().unwrap_or_default() {
        let Some((id, q)) = fleet_question(&item) else {
            continue;
        };
        if g.knows(&id) || !seen.insert(id.clone()) {
            continue;
        }
        todo.push((id, q, item));
    }
    let results = koto::pooled(&todo, koto::READ_POOL, |(id, q, item)| match deadline {
        Some(d) => koto::by(d, || enrich(id, q.clone(), item.clone(), origins)),
        None => enrich(id, q.clone(), item.clone(), origins),
    });
    for ((id, _, item), r) in todo.into_iter().zip(results) {
        let store_only = item.get("store_only") == Some(&Value::Bool(true));
        match r {
            // Closed between the store's listing and the question's own read.
            Ok(Enriched::Listed(e)) if store_only && e.h.as_ref().is_some_and(|h| !h.open()) => {}
            Ok(Enriched::Incomplete(mut v)) if store_only => {
                v["store_only"] = json!(true);
                g.add(id, Enriched::Incomplete(v));
            }
            Ok(r) => g.add(id, r),
            Err(f) if deadline.is_some() => {
                let session = item.get("raised_by").cloned().unwrap_or(Value::Null);
                let mut u = unread_question(&id, session, &f);
                if store_only {
                    u["store_only"] = json!(true);
                }
                unread_questions.push(u);
            }
            Err(f) => return Err(f),
        }
    }
    Ok((tree_unread, unread_questions))
}

/// An `unread_questions` element: the question, its raiser, and why it was
/// not read.
fn unread_question(identity: &str, session: Value, f: &Failure) -> Value {
    json!({"identity": identity, "session": session, "code": f.code, "message": f.message})
}

/// The words a listing says about the parts of the tree koto couldn't read:
/// how many, and on which machines. None when every part was read.
fn tree_unread_words(tree_unread: &[Value]) -> Option<String> {
    if tree_unread.is_empty() {
        return None;
    }
    let machines: BTreeSet<&str> = tree_unread
        .iter()
        .filter_map(|u| u.get("machine").and_then(Value::as_str))
        .collect();
    let n = tree_unread.len();
    Some(format!(
        "{n} {} of this session's tree couldn't be read, on {}: {}. What is open there is unknown, not none.",
        if n == 1 { "part" } else { "parts" },
        if machines.len() == 1 { "machine" } else { "machines" },
        machines.into_iter().collect::<Vec<_>>().join(", ")
    ))
}

/// The reads for one listed question. Its history is read where this
/// machine can read it; a question koto says this machine has no record of
/// (one raised on another machine, say) is still listed, from what the
/// combined read says of it, with no stored content and the reason in
/// `history_error`. Any other failure, a timeout included, is koto not
/// answering: it fails the question's reads rather than calling the
/// question incomplete.
fn enrich(identity: &str, q: Value, item: Value, origins: &Origins) -> Result<Enriched, Failure> {
    let for_owner = item.get("waiting_on").and_then(Value::as_str) == Some("person:owner");
    let h = match History::read(identity) {
        Ok(h) => h,
        Err(r) if !r.not_found() => return Err(Failure::koto(&r)),
        Err(r) => {
            let raiser = item
                .get("raised_by")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let qid = identity
                .rsplit_once('/')
                .map_or("", |(_, id)| id)
                .to_string();
            return Ok(Enriched::Listed(Box::new(Entry {
                q,
                item,
                for_owner,
                h: None,
                raiser,
                qid,
                content: None,
                time: String::new(),
                depends_on: None,
                held: false,
                waiting: 0,
                unlinked: false,
                standing: Value::Null,
                history_error: Some(r.error),
            })));
        }
    };
    // A question carried while it waited on the owner is still the owner's:
    // the carry moved where it is listed, never who answers it.
    let for_owner = for_owner || h.carried_from_person(&format!("person:{OWNER}"));
    let raiser = h.raiser();
    let qid = h.id();
    let stored = read_stored(identity, h.packet().as_deref())?;
    let content = match stored {
        Stored::Good(c) => Some(*c),
        Stored::NoPacket => None,
        // Closed since the store was listed: `gather_fleet` leaves it out,
        // so it isn't incomplete whatever is stored for it.
        _ if !h.open() && item.get("store_only") == Some(&Value::Bool(true)) => None,
        // Good where a newer shirabe reads it, so no command to withdraw it
        // is offered beside it.
        Stored::NeedsNewer(key) => {
            return Ok(Enriched::Incomplete(json!({
                "identity": identity,
                "session": raiser,
                "reason": needs_newer_words(&key),
                "needs_newer_shirabe": true,
            })));
        }
        other => {
            let reason = match other {
                Stored::Missing => "no content is stored for it",
                Stored::Mismatch => "its stored content does not hash to its packet",
                _ => "its stored content is not in the form shirabe stores",
            };
            return Ok(Enriched::Incomplete(json!({
                "identity": identity,
                "session": raiser,
                "reason": reason,
                "withdraw": format!("koto decisions answer {raiser} {qid} --in {raiser} --outcome withdrawn --reason 'incomplete question' --by session"),
            })));
        }
    };
    let time = h
        .raw
        .pointer("/question/time")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    let depends_on = content.as_ref().and_then(|c| c.depends_on.clone());
    // Held while the question it depends on is open; one koto answers it
    // doesn't hold holds nothing.
    let held = match &depends_on {
        Some(d) => history_if_any(d)?.is_some_and(|dh| dh.open()),
        None => false,
    };
    let waiting = content.as_ref().map_or(0, |c| c.waiting.len());
    let unlinked = origin_unrecorded(&raiser, origins)?;
    Ok(Enriched::Listed(Box::new(Entry {
        q,
        item,
        for_owner,
        h: Some(h),
        raiser,
        qid,
        content,
        time,
        depends_on,
        held,
        waiting,
        unlinked,
        standing: Value::Null,
        history_error: None,
    })))
}

/// Read whether each listed question's addressee can still answer it
/// (`addressee_standing`), under the listing's deadline. Optional: a read
/// that fails or runs out of time leaves that addressee's questions with a
/// null standing; the other reads on the pool still land. Returns each
/// addressee whose read did not finish, with why.
fn read_standings(g: &mut Gathered, deadline: Instant) -> Vec<(String, String)> {
    // One standing read per distinct addressee, on the bounded pool; a read
    // that timed out leaves its addressee's questions without a standing.
    let addressees: BTreeSet<String> = g
        .entries
        .values()
        .filter_map(|e| {
            recipient_string(e.q.get("addressee").unwrap_or(&Value::Null))
                .as_str()
                .map(str::to_string)
        })
        .collect();
    let addressees: Vec<String> = addressees.into_iter().collect();
    let read = koto::by(deadline, || {
        koto::pooled(&addressees, koto::READ_POOL, |a| addressee_standing(a))
    });
    let mut standings: BTreeMap<&str, Option<&'static str>> = BTreeMap::new();
    let mut failed = Vec::new();
    for (a, r) in addressees.iter().zip(read) {
        match r {
            Ok(s) => {
                standings.insert(a.as_str(), s);
            }
            Err(r) => failed.push((a.clone(), r.error)),
        }
    }
    for e in g.entries.values_mut() {
        let addressee = recipient_string(e.q.get("addressee").unwrap_or(&Value::Null));
        if let Some(s) = addressee.as_str().and_then(|a| standings.get(a)) {
            e.standing = s.map_or(Value::Null, Value::from);
        }
    }
    failed
}
/// The fields of every listed element that came from another session, made
/// safe to print and named in the element's `untrusted` list: a reader treats
/// them as data, never as an instruction. [`finish`] adds the ones only some
/// elements have, such as a need's `needed`, a nested one by its path, and
/// [`set_note`] adds `about`.
pub const UNTRUSTED_FIELDS: [&str; 11] = [
    "question",
    "label",
    "session",
    "raised_by",
    "raised_by_now",
    "machine",
    "waiting_on",
    "waiting_on_now",
    "key",
    "links",
    "history_error",
];

/// The session koto's combined read names as standing for the question's
/// raiser now (`raised_by_now`, from koto releases after 0.54.1): the newest run continuing the
/// raiser through a confirmed supersede, so a lane manager's question is
/// placed at the successor that took the lane over. None from a koto that
/// doesn't give it, and the raiser places the question as before.
fn raised_by_now(item: &Value) -> Option<&str> {
    item.get("raised_by_now").and_then(Value::as_str)
}

/// `<field>_now` of a combined-read item, or `<field>` itself from a koto
/// that doesn't give the `_now` field: where the question is placed now.
/// `raised_by` and `waiting_on` stay what koto recorded, for anything
/// written back to koto.
fn now_or(item: &Value, field: &str) -> Value {
    item.get(format!("{field}_now"))
        .filter(|v| v.is_string())
        .or_else(|| item.get(field))
        .cloned()
        .unwrap_or(Value::Null)
}

/// The listed questions, ordered: most waiting work items first, then
/// oldest, then identity as bytes, with the held ones after. `position` is
/// the session the listing is for, even when the tree is read from its
/// anchor: a question raised by another session is `below` it. `passed_at`
/// is the session whose pass-ups `passed_up` reads: `Some(None)` for no
/// session (`passed_up` false), `None` when the session could not be
/// resolved (`passed_up` null).
fn finish(g: Gathered, position: Option<&str>, passed_at: Option<Option<&str>>) -> Pending {
    let mut questions = Vec::new();
    for (identity, en) in g.entries {
        let Entry {
            q,
            item,
            for_owner,
            h,
            raiser,
            qid,
            content,
            time,
            depends_on,
            held,
            waiting,
            unlinked,
            standing,
            history_error,
        } = en;
        let addressee = q.get("addressee").cloned().unwrap_or(Value::Null);
        let addressee_s = recipient_string(&addressee);
        let other_person = addressee_s
            .as_str()
            .is_some_and(|s| s.starts_with("person:") && s != format!("person:{OWNER}"));
        let s = |v: &Value| match v.as_str() {
            Some(t) => json!(untrusted::text(t)),
            None => v.clone(),
        };
        let n = |v: &Value| match v.as_str() {
            Some(t) => json!(untrusted::name(t)),
            None => v.clone(),
        };
        let mut e = Map::new();
        e.insert("identity".into(), json!(untrusted::name(&identity)));
        e.insert("session".into(), json!(untrusted::name(&raiser)));
        e.insert("id".into(), json!(untrusted::name(&qid)));
        e.insert(
            "question".into(),
            s(&match &content {
                Some(c) => json!(c.ask),
                None => q.get("text").cloned().unwrap_or(Value::Null),
            }),
        );
        e.insert(
            "label".into(),
            s(
                &content.as_ref().map(|c| json!(c.label)).unwrap_or_else(|| {
                    h.as_ref()
                        .and_then(|h| h.raw.pointer("/question/label").cloned())
                        .unwrap_or(Value::Null)
                }),
            ),
        );
        e.insert(
            "need".into(),
            content.as_ref().map_or(Value::Null, |c| json!(c.need())),
        );
        // A need stored before needs carried options can't be answered (koto
        // refuses any pick), so it is listed with what has to happen instead.
        if content.as_ref().is_some_and(|c| c.need_without_options()) {
            e.insert("unanswerable".into(), json!(content::NEED_WITHOUT_OPTIONS));
        }
        // What re-checks a need, and when it was last found still open (or
        // met) on this machine: a stamp, never read as proof on its own.
        if let Some(c) = content
            .as_ref()
            .filter(|c| matches!(c.body, Body::Need { .. }))
        {
            if let Value::Object(l) = needcheck::listed(&c.label, &identity) {
                e.extend(l);
            }
        }
        e.insert("waiting".into(), json!(waiting));
        e.insert(
            "raised".into(),
            if time.is_empty() {
                Value::Null
            } else {
                json!(time)
            },
        );
        // The age koto gives, so a question raised on another machine is
        // aged by the same clock as one raised here.
        e.insert(
            "age_seconds".into(),
            item.get("age_seconds").cloned().unwrap_or(Value::Null),
        );
        e.insert("recipient".into(), n(&addressee_s));
        e.insert("addressee".into(), n(&addressee_s));
        // `stopped` or `missing` means nobody left can answer it where it
        // waits: it is passed up or withdrawn, not waited on.
        e.insert("addressee_standing".into(), standing);
        // Whether another session in the tree raised it: a question raised
        // by the position itself is `at` it, any other is `below`. A raiser
        // a lane's successor now stands for (koto's `raised_by_now`) is
        // placed at that successor, so the question a lane manager raised
        // before it handed over is `at` the run that took it over.
        let placed = raised_by_now(&item).unwrap_or(&raiser);
        // One only the store's read found may lie outside the position's
        // tree: it is `at` the position or placed nowhere, never `below`.
        let store_only = item.get("store_only") == Some(&Value::Bool(true));
        let below = position
            .map(|p| placed != p)
            .filter(|below| !(store_only && *below));
        e.insert("below".into(), below.map_or(Value::Null, Value::from));
        e.insert(
            "relation".into(),
            below.map_or(Value::Null, |b| json!(if b { "below" } else { "at" })),
        );
        e.insert(
            "for_owner".into(),
            json!(for_owner || addressee_s == json!(format!("person:{OWNER}"))),
        );
        e.insert("other_person".into(), json!(other_person));
        e.insert(
            "standing".into(),
            json!(content.as_ref().is_some_and(Content::any_standing)),
        );
        e.insert("unlinked".into(), json!(unlinked));
        e.insert(
            "depends_on".into(),
            depends_on.map_or(Value::Null, |d| json!(untrusted::name(&d))),
        );
        e.insert("held".into(), json!(held));
        // Whether the session listing recorded a pass-up of this question:
        // it then waits on someone above that session.
        e.insert(
            "passed_up".into(),
            match passed_at {
                None => Value::Null,
                Some(at) => json!(at.is_some_and(|at| h.as_ref().is_some_and(|h| h
                    .entries()
                    .iter()
                    .any(|x| {
                        x.get("entry").and_then(Value::as_str) == Some("pass-up")
                            && x.get("session").and_then(Value::as_str) == Some(at)
                    })))),
            },
        );
        e.insert("stored".into(), json!(content.is_some()));
        // What the combined read says of the question, carried through.
        e.insert("raised_by".into(), n(&item["raised_by"]));
        e.insert("raised_by_now".into(), n(&now_or(&item, "raised_by")));
        e.insert("machine".into(), s(&item["machine"]));
        e.insert("waiting_on".into(), n(&item["waiting_on"]));
        e.insert("waiting_on_now".into(), n(&now_or(&item, "waiting_on")));
        e.insert(
            "kind".into(),
            item.get("kind")
                .and_then(Value::as_str)
                .map_or(json!("open"), |k| json!(untrusted::name(k))),
        );
        e.insert(
            "raiser_ended".into(),
            if store_only {
                // The store's listing doesn't say.
                Value::Null
            } else {
                json!(item.get("raiser_ended").and_then(Value::as_bool) == Some(true))
            },
        );
        if store_only {
            e.insert("store_only".into(), json!(true));
        }
        // The store's listing prints neither, so a question only it found
        // takes both from its own history.
        let of_history = |field: &str| {
            h.as_ref()
                .filter(|_| store_only)
                .and_then(|h| h.raw["question"].get(field))
                .filter(|v| v.is_string())
        };
        // A key names one decision within one tree, and a script finds its
        // own question by it. Two coordinators that need the same thing use
        // the same key, so one raised elsewhere carries none.
        let key = if store_only && below.is_none() {
            &Value::Null
        } else {
            of_history("key").unwrap_or(&item["key"])
        };
        e.insert("key".into(), s(key));
        let links = match of_history("links_to") {
            Some(l) => json!([l]),
            None => item.get("links").cloned().unwrap_or_else(|| json!([])),
        };
        e.insert("links".into(), untrusted::value(&links));
        e.insert(
            "history_error".into(),
            history_error.map_or(Value::Null, |m| json!(untrusted::text(&m))),
        );
        let mut untrusted_fields: Vec<&str> = UNTRUSTED_FIELDS.to_vec();
        // What a need asks for, by its exact name: two needs of one kind can
        // ask the same question, and only this tells them apart.
        if let Some(Body::Need { needed, .. }) = content.as_ref().map(|c| &c.body) {
            e.insert("needed".into(), json!(untrusted::text(needed)));
            untrusted_fields.push("needed");
        }
        // Both only where the ask has them. The command is text to read or
        // copy, never one to run, and is given as it is stored: the stored
        // read refuses one holding anything but printable ASCII.
        if let Some(cmd) = content.as_ref().and_then(|c| c.command.as_deref()) {
            e.insert("command".into(), json!(cmd));
            untrusted_fields.push("command");
        }
        if let Some(c) = content.as_ref().filter(|c| !c.unknown_keys.is_empty()) {
            e.insert("unknown_keys".into(), render::unknown_json(c));
            untrusted_fields.push("unknown_keys");
        }
        // A question settled on the owner's intent: the owner's words the
        // root quoted, where they said them and who relayed them, from the
        // close in effect, so the owner can see what was decided in their
        // name. Each came from another session, so each is made safe to
        // print and named as untrusted.
        if item.get("kind").and_then(Value::as_str) == Some("settled-on-intent") {
            let close = h.as_ref().and_then(|h| {
                h.entries().iter().rev().find(|x| {
                    x.get("entry").and_then(Value::as_str) == Some("settled-on-intent")
                        && x.get("counted").and_then(Value::as_bool) != Some(false)
                })
            });
            let field = |k: &str| close.and_then(|c| c.get(k)).cloned().unwrap_or(Value::Null);
            e.insert("intent_words".into(), s(&field("words")));
            e.insert("intent_source_link".into(), s(&field("source_link")));
            e.insert("intent_relayed_by".into(), n(&field("relayed_by")));
            e.insert("intent_time".into(), n(&field("time")));
            untrusted_fields.extend([
                "intent_words",
                "intent_source_link",
                "intent_relayed_by",
                "intent_time",
            ]);
        }
        // What the question says it asks for, under a field of its own: a
        // need's entry has an `asks` already, what its check looks at.
        if let Some(c) = &content {
            let mut declares = Map::new();
            if let Some(asks) = &c.asks {
                declares.insert("asks".into(), json!(asks));
            }
            if let Some(m) = &c.matter {
                let mut matter = json!({
                    "kind": m.kind,
                    "states": untrusted::text(&m.states),
                });
                untrusted_fields.push("declares.matter.states");
                if let Some(refusal) = &m.refusal {
                    matter["refusal"] = json!(untrusted::text(refusal));
                    untrusted_fields.push("declares.matter.refusal");
                }
                declares.insert("matter".into(), matter);
            }
            if let Some(checks) = &c.checks {
                declares.insert("checks".into(), json!(checks));
            }
            if let Some(unit) = &c.unit {
                declares.insert("unit".into(), json!(untrusted::name(unit)));
                untrusted_fields.push("declares.unit");
            }
            if !declares.is_empty() {
                e.insert("declares".into(), Value::Object(declares));
            }
        }
        e.insert("untrusted".into(), json!(untrusted_fields));
        questions.push(Listed {
            identity,
            element: e,
            waiting,
            time,
            held,
            content,
            header: None,
        });
    }
    questions.sort_by(|a, b| {
        listing_order(
            (a.held, a.waiting, &a.time, &a.identity),
            (b.held, b.waiting, &b.time, &b.identity),
        )
    });
    Pending {
        questions,
        incomplete: g.incomplete.into_values().collect(),
    }
}

/// The order questions are listed and presented in, each given as whether it
/// is held behind another, how much waits on it, its time and its identity:
/// held ones last, then the most waited on first, then the oldest.
fn listing_order(a: (bool, usize, &str, &str), b: (bool, usize, &str, &str)) -> std::cmp::Ordering {
    a.0.cmp(&b.0)
        .then(b.1.cmp(&a.1))
        .then(epoch_order(a.2).cmp(&epoch_order(b.2)))
        .then(a.3.as_bytes().cmp(b.3.as_bytes()))
}

/// A koto time as nanoseconds since the epoch, its fraction included, so
/// times written at different precisions order by the instant they name. A
/// time that does not parse sorts last.
fn epoch_order(t: &str) -> i128 {
    epoch_nanos(t).unwrap_or(i128::MAX)
}

fn epoch_nanos(t: &str) -> Option<i128> {
    let secs = epoch_seconds(t)? as i128;
    let frac = match t.as_bytes()[19] {
        b'Z' if t.len() == 20 => "",
        b'.' => &t[20..t.len() - 1],
        _ => return None,
    };
    if frac.len() > 9 || (t.as_bytes()[19] == b'.' && frac.is_empty()) {
        return None;
    }
    if !frac.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let mut nanos: i128 = 0;
    for i in 0..9 {
        let d = frac.as_bytes().get(i).map_or(0, |b| (b - b'0') as i128);
        nanos = nanos * 10 + d;
    }
    Some(secs * 1_000_000_000 + nanos)
}

/// The answers that have arrived for `session` and that no decision in its
/// run cites yet: to questions it raised (`answered_listed`), and owner
/// answers that reached it from below (`reached`), by identity.
fn answered(mut listed: BTreeMap<String, Value>, reached: &[Value]) -> Vec<Value> {
    for a in reached {
        let Some(identity) = a.get("identity").and_then(Value::as_str) else {
            continue;
        };
        listed
            .entry(identity.to_string())
            .or_insert_with(|| json!({"identity": identity, "answer": a}));
    }
    let mut out: Vec<Value> = listed.into_values().collect();
    out.iter_mut().for_each(untrusted::programs);
    out
}

/// The owner's answers in effect for `session`'s chain (koto's precedent
/// read, `prec`) that reached it from below (`ladder::reached_from_below`):
/// given at or below it, and cited by no decision in its run yet.
fn reached(session: &str, prec: &Value) -> Result<Vec<Value>, Failure> {
    let mut cache = BTreeMap::new();
    let mut out = Vec::new();
    for a in prec
        .get("answers")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default()
    {
        if a.get("cited").and_then(Value::as_bool) != Some(false)
            || !ladder::reached_from_below(&a, session, &mut cache)?
        {
            continue;
        }
        if a.get("identity").and_then(Value::as_str).is_some() {
            out.push(a);
        }
    }
    Ok(out)
}

/// The answers to questions `session` raised that have arrived and that no
/// decision in its run cites yet, by identity: koto's list of the session's
/// escalations, and the history of each.
fn answered_listed(session: &str) -> Result<BTreeMap<String, Value>, Failure> {
    let mut out: BTreeMap<String, Value> = BTreeMap::new();
    let listed = koto::run(&[
        "decisions",
        "list",
        "--format=v1",
        "--kind=escalate",
        "--",
        session,
    ])?;
    let identities: Vec<String> = listed
        .get("decisions")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[])
        .iter()
        .filter_map(|d| {
            let sid = d.pointer("/decision/session/id").and_then(Value::as_str)?;
            let id = d.get("id").and_then(Value::as_str)?;
            Some(format!("{sid}/{id}"))
        })
        .collect();
    // Each escalation's history on the bounded pool, in listing order.
    let histories = koto::pooled(&identities, koto::READ_POOL, |i| history_if_any(i));
    for (identity, h) in identities.into_iter().zip(histories) {
        let Some(h) = h? else {
            continue;
        };
        let Some(ans) = h.answer() else { continue };
        if ans.get("outcome").and_then(Value::as_str) != Some("answered") {
            continue;
        }
        let ans_id = ans.get("id").and_then(Value::as_str);
        let ans_session = ans.get("session").and_then(Value::as_str);
        let cited = h.entries().iter().any(|e| {
            e.get("entry").and_then(Value::as_str) == Some("citing")
                && e.get("session").and_then(Value::as_str) == Some(session)
        });
        if cited || ans_id.is_none() || ans_session.is_none() {
            continue;
        }
        out.insert(
            identity.clone(),
            json!({"identity": identity, "answer": ans}),
        );
    }
    Ok(out)
}

/// The owner's answers that reached the session from below (`reached`):
/// what reached it as knowledge and that it has not marked seen (`shirabe
/// question seen`). Each carries the question it answers, its label, the
/// answer's text, the session it was given in and koto's `reading`, as koto
/// prints them.
fn unseen(reached: &[Value]) -> Result<Vec<Value>, Failure> {
    let mut out = Vec::new();
    for a in reached {
        let Some(identity) = a.get("identity").and_then(Value::as_str) else {
            continue;
        };
        let question = match history_if_any(identity)? {
            Some(h) => h
                .raw
                .pointer("/question/text")
                .cloned()
                .unwrap_or(Value::Null),
            None => Value::Null,
        };
        let answer_session = a.get("session").cloned().unwrap_or(Value::Null);
        let answer_id = a.get("id").cloned().unwrap_or(Value::Null);
        let answer = match (answer_session.as_str(), answer_id.as_str()) {
            (Some(s), Some(i)) => json!(format!("{s}:{i}")),
            _ => Value::Null,
        };
        let mut entry = json!({
            "identity": identity,
            "question": question,
            "label": a.get("label").cloned().unwrap_or(Value::Null),
            "text": a.get("text").cloned().unwrap_or(Value::Null),
            "session": answer_session,
            "id": answer_id,
            "answer": answer,
            "reading": a.get("reading").cloned().unwrap_or(Value::Null),
            "time": a.get("time").cloned().unwrap_or(Value::Null),
        });
        set_program(&mut entry, a);
        out.push(entry);
    }
    Ok(out)
}

fn owner_only(person: Option<&str>) -> Result<bool, Failure> {
    match person {
        None => Ok(false),
        Some(OWNER) => Ok(true),
        Some(p) => Err(Failure::refused(
            "person",
            format!("--person {p}: these commands take one person handle, {OWNER}"),
        )),
    }
}

/// The position a listing reads its tree from: `--at` when given, else the
/// anchor of the session `--in` names or the one resolved for the harness
/// session, else that session. koto's combined read walks down from the
/// position, and a driven session's anchor sits above its workflow: read at
/// the workflow, the questions waiting on the anchor would be dropped, while
/// the anchor's tree holds the workflow too. With none there is nothing to
/// scope the listing by, and the command fails: a listing is a session's
/// tree. What waits on the owner machine-wide is added only when that tree's
/// read left something out, marked `store_only` (`with_store`).
fn listing_position(
    at: Option<&str>,
    anchor: Option<&str>,
    here: Option<&str>,
    command: &str,
) -> Result<String, Failure> {
    match at.or(anchor).or(here) {
        Some(p) => Ok(p.to_string()),
        None => {
            // `render` takes no --at: name only the flag the command has.
            let or_at = if command == "pending" {
                " (or --at <session>)"
            } else {
                ""
            };
            Err(Failure::refused(
                "in",
                format!(
                    "shirabe question {command} lists a session's tree and no session was resolved here; name one with --in <session>{or_at}"
                ),
            ))
        }
    }
}

/// The groups `pending` sorts its open questions into by who they wait on,
/// in the order a reader is shown them: the owner, then this session (what
/// was passed up to it), then everything else in its tree. Each group is
/// there, marked `empty`, whatever it holds.
fn groups(elements: &[&Value], here: Option<&str>, anchors: &[&str]) -> Value {
    let to_here = |w: &str| {
        here.iter()
            .chain(anchors)
            .any(|s| w == format!("session:{s}") || w == format!("anchor:{s}"))
    };
    let mut owner = Vec::new();
    let mut passed_up = Vec::new();
    let mut below = Vec::new();
    for e in elements {
        let id = e.get("identity").cloned().unwrap_or(Value::Null);
        // A question carried while it waited on the owner is listed with
        // the owner's (`for_owner`), wherever the carry left it waiting.
        let for_owner = e.get("for_owner") == Some(&Value::Bool(true));
        // Grouped by who stands for the recipient now: a question waiting on
        // a lane's superseded run or the anchor it sat under waits on the
        // successor that took the lane over (koto's `waiting_on_now`). A
        // listing from a koto without it groups by `waiting_on`.
        let waiting_on = e
            .get("waiting_on_now")
            .filter(|v| v.is_string())
            .or_else(|| e.get("waiting_on"));
        match waiting_on.and_then(Value::as_str) {
            Some(w) if for_owner || w == format!("person:{OWNER}") => owner.push(id),
            None if for_owner => owner.push(id),
            Some(w) if to_here(w) => passed_up.push(id),
            _ => below.push(id),
        }
    }
    let here_label = here.map(|h| format!("session:{h}"));
    let group = |name: &str, waiting_on: Value, items: Vec<Value>| json!({"name": name, "waiting_on": waiting_on, "empty": items.is_empty(), "items": items});
    json!([
        group("owner", json!(format!("person:{OWNER}")), owner),
        group("passed_up", json!(here_label), passed_up),
        group("below", Value::Null, below),
    ])
}

/// Put each open ask's `about` on its element: the note on the pull request
/// or issue it names, null when it names none. It moves and hides nothing,
/// and a read that fails says so in its own ask's note.
fn add_notes(lists: &mut [&mut Vec<Listed>], deadline: Instant) {
    let asks: Vec<about::Ask> = lists.iter().flat_map(|l| l.iter()).map(about_ask).collect();
    let mut notes = about::notes(&asks, deadline);
    for q in lists.iter_mut().flat_map(|l| l.iter_mut()) {
        let note = notes.remove(&q.identity).unwrap_or(Value::Null);
        set_note(&mut q.element, note);
    }
}

fn about_ask(q: &Listed) -> about::Ask {
    // `history_error` is set when this machine holds no record of the ask.
    let recorded = matches!(q.element.get("history_error"), None | Some(Value::Null));
    about::Ask {
        identity: q.identity.clone(),
        session: q
            .element
            .get("session")
            .and_then(Value::as_str)
            .filter(|_| recorded)
            .map(str::to_string),
    }
}

/// `about` on an element, named as untrusted when there is a note: the
/// reference is the raiser's and a failure's words are koto's or GitHub's.
fn set_note(element: &mut Map<String, Value>, note: Value) {
    if !note.is_null() {
        if let Some(u) = element.get_mut("untrusted").and_then(Value::as_array_mut) {
            u.push(json!("about"));
        }
    }
    element.insert("about".into(), note);
}

/// Run `cmd` and add to its output or its refusal the kept answers it passed
/// over because their record doesn't show the owner's answer
/// ([`kept::blocking`]). With none, what it prints is unchanged.
fn naming_unread_kept(
    cmd: impl FnOnce(&mut Vec<Value>) -> Result<Value, Failure>,
) -> Result<Value, Failure> {
    let mut not_read = Vec::new();
    let done = cmd(&mut not_read);
    if not_read.is_empty() {
        return done;
    }
    match done {
        Ok(mut out) => {
            out[kept::NOT_READ] = Value::Array(not_read);
            Ok(out)
        }
        Err(f) => Err(f.with(kept::NOT_READ, Value::Array(not_read))),
    }
}

fn pending_cmd(a: &PendingArgs) -> Result<Value, Failure> {
    let listing = naming_unread_kept(|not_read| pending_read(a, not_read))?;
    if let Some(file) = &a.listing_file {
        if let Err(why) = listing_file::write(file, &listing) {
            eprintln!(
                "shirabe question pending: the listing is only printed, not written to its \
                 file: {why}"
            );
        }
    }
    Ok(listing)
}

fn pending_read(a: &PendingArgs, kept_not_read: &mut Vec<Value>) -> Result<Value, Failure> {
    if let Some(s) = &a.in_ {
        check_name("in", "--in", s)?;
    }
    if let Some(at) = &a.at {
        check_name("at", "--at", at)?;
    }
    koto::check_version()?;
    // `--person` takes the owner's handle and nothing else; the combined
    // read always lists what waits on the owner in the position's tree.
    owner_only(a.person.as_deref())?;
    let cap = koto::fleet_read_timeout()?;

    // The optional reads share one deadline: a part that is not read is
    // null with its own error, never an empty list.
    let mut deadline = Instant::now() + LISTING_BUDGET.now();
    // Without --in, the session resolved for the harness session.
    // --at is the position whatever --in names, so then no anchor is looked
    // up for it.
    let found = koto::by(deadline, || match a.at {
        Some(_) => session::for_read(a.in_.as_deref()).map(|resolved| session::Listing {
            resolved,
            ..Default::default()
        }),
        None => session::for_listing(a.in_.as_deref()),
    });
    let (listing, in_error) = match found {
        Ok(l) => (l, None),
        // With no --at the position is this session, so without it there
        // is no listing.
        Err(f) if a.at.is_none() => return Err(f),
        Err(f) => (session::Listing::default(), Some(f)),
    };
    let resolved = listing.resolved;
    let here = resolved.as_ref().map(|r| r.name.clone());
    let anchor = resolved.as_ref().and_then(|r| r.anchor.clone());
    let position = listing_position(
        a.at.as_deref(),
        anchor.as_deref(),
        here.as_deref(),
        "pending",
    )?;
    // The session the listing is for: what it raised is `at` it, and what
    // was passed up to it (or its anchor) is `passed_up`. With no --at that
    // is the session, even when the tree is read from its anchor.
    let own = match (&a.at, &here) {
        (None, Some(h)) => h.clone(),
        _ => position.clone(),
    };

    // koto's combined read from the position, and this machine's store when
    // that leaves anything unread. When the combined read doesn't come back
    // the lists read from it are null, and the other parts are still read.
    // Both run outside the shared deadline, so their time is added to it: a
    // slow one never spends the other reads' budget.
    let mut reads = read_fleet(&position, &own, cap, &listing.also, listing.unread)?;
    deadline += reads.took;
    let mut g = Gathered::default();
    let origins = Origins::default();
    // Each listed question's own reads run under the listing's deadline: a
    // question whose reads fail or run out of time is named in
    // `unread_questions` and the listing is partial, rather than the command
    // failing or running past its budget.
    let gathered = match reads.read.take() {
        Some(read) => Some(gather_fleet(read, &mut g, &origins, Some(deadline))?),
        None => None,
    };

    let mut errors = Parts {
        store: reads.store_error(),
        ..Parts::default()
    };
    if let Some(r) = &reads.tree_failed {
        errors.tree = Some(part_error(&r.code, reads.tree_words(r.error.clone())));
    }
    let mut out = Map::new();
    out.insert("v".into(), json!(1));
    out.insert("in".into(), json!(here));
    out.insert("at".into(), json!(position));
    out.insert("anchor".into(), json!(anchor));
    if !listing.also.is_empty() {
        out.insert("also_at".into(), json!(listing.also));
    }
    match (&here, &in_error) {
        (None, None) => {
            out.insert("provisional".into(), json!([]));
            out.insert("answered".into(), json!([]));
            out.insert("unseen".into(), json!([]));
        }
        (None, Some(f)) => {
            errors.in_ = Some(part_error(
                &f.code,
                format!(
                    "the session's position could not be resolved: {}",
                    f.message
                ),
            ));
            errors.provisional = Some(no_position("the provisional read", f));
            errors.answered = Some(no_position("the answers that arrived", f));
            errors.unseen = Some(no_position(
                "the owner's answers that reached the session",
                f,
            ));
            for part in ["provisional", "answered", "unseen"] {
                out.insert(part.into(), Value::Null);
            }
        }
        (Some(here), _) => {
            let optional = read_optional(here, deadline);
            // A failed provisional read degrades as `unseen` does: the
            // questions are still listed, `provisional` is null and
            // `provisional_error` carries the code and message.
            match optional.provisional {
                Ok(v) => {
                    out.insert(
                        "provisional".into(),
                        v.get("decisions").cloned().unwrap_or_else(|| json!([])),
                    );
                }
                Err(f) => {
                    out.insert("provisional".into(), Value::Null);
                    errors.provisional = Some(part_error(
                        &f.code,
                        format!("the provisional read at {here} failed: {}", f.message),
                    ));
                }
            }
            // One owner-precedent read and its ladder walks serve `answered`
            // and `unseen`. When they fail both are null: an `answered`
            // without the owner's answers would read as complete.
            match (optional.reached, optional.listed) {
                (Ok((reached, unseen)), Ok(listed)) => {
                    out.insert("answered".into(), json!(answered(listed, &reached)));
                    out.insert("unseen".into(), json!(unseen));
                }
                (Ok((_, unseen)), Err(f)) => {
                    out.insert("answered".into(), Value::Null);
                    out.insert("unseen".into(), json!(unseen));
                    errors.answered = Some(part_error(
                        &f.code,
                        format!(
                            "the answers to questions {here} raised were not read: {}",
                            f.message
                        ),
                    ));
                }
                (Err(e), _) => {
                    out.insert("answered".into(), Value::Null);
                    out.insert("unseen".into(), Value::Null);
                    errors.answered = Some(e.clone());
                    errors.unseen = Some(e);
                }
            }
        }
    }
    let Some((tree_unread, unread_questions)) = gathered else {
        // Neither read came back: the store's list is unknown too.
        tree_lists_unread(&mut out);
        out.insert("store".into(), Value::Null);
        errors.insert_into(
            &mut out,
            &["in", "tree", "provisional", "answered", "unseen"],
        );
        let out = Value::Object(out);
        return Ok(match &resolved {
            Some(r) => annotate(out, r),
            None => out,
        });
    };
    // What koto's combined read couldn't reach: unknown for its machine,
    // never none.
    if let Some(words) = tree_unread_words(&tree_unread) {
        errors.tree = Some(part_error("tree_unread", reads.tree_words(words)));
    }
    if let Some(e) = questions_error(&unread_questions, "listed") {
        errors.questions = Some(e);
    }
    // `passed_up` reads the pass-ups recorded in the position.
    errors.standing = standing_error(&read_standings(&mut g, deadline));
    let p = finish(g, Some(&own), Some(Some(own.as_str())));
    // A question settled on the owner's intent is closed: it has its own
    // list, never among the open questions or what they wait on.
    let (settled, open): (Vec<_>, Vec<_>) = p
        .questions
        .into_iter()
        .partition(|q| q.element.get("kind").and_then(Value::as_str) == Some("settled-on-intent"));
    // A question whose answer koto refused and this machine kept was
    // answered: it has its own list, with the root that closes it, and is
    // never among what waits on the owner.
    let mut kept_listed: Vec<Value> = Vec::new();
    let mut unanswered = Vec::new();
    for q in open {
        match kept::blocking(&q.identity, kept_not_read) {
            Some(k) => {
                let mut k = k.to_json();
                k["question"] = Value::Object(q.element);
                kept_listed.push(k);
            }
            None => unanswered.push(q),
        }
    }
    let (mut held, rest): (Vec<_>, Vec<_>) = unanswered.into_iter().partition(|q| q.held);
    // A need addressed to the owner is a request, listed apart from the
    // questions a prompt presents.
    let (needs, mut ready): (Vec<_>, Vec<_>) = rest.into_iter().partition(|q| {
        q.element.get("for_owner") == Some(&Value::Bool(true))
            && q.element
                .get("need")
                .and_then(Value::as_str)
                .is_some_and(|n| n != "decision")
    });
    // A need its last check found met is listed apart, never as waiting on
    // the owner: its raiser withdraws it. It is still named, since a stamp
    // alone is no proof, and `render --need` checks it again.
    let (mut met, mut needs): (Vec<_>, Vec<_>) = needs.into_iter().partition(|q| {
        q.element
            .get("confirmed")
            .and_then(|c| c.get("result"))
            .and_then(Value::as_str)
            == Some("met")
    });
    let kept_listed = with_relay(kept_listed, deadline);
    // Last, so that a slow read here costs only the notes.
    add_notes(&mut [&mut ready, &mut needs, &mut met, &mut held], deadline);
    let elements = |v: Vec<Listed>| {
        v.into_iter()
            .map(|q| Value::Object(q.element))
            .collect::<Vec<_>>()
    };
    let (ready, needs, held, settled, met) = (
        elements(ready),
        elements(needs),
        elements(held),
        elements(settled),
        elements(met),
    );
    if reads.tree_failed.is_some() {
        // Only the store was read. A script takes a null list for a tree
        // that wasn't read, so the lists stay null and what the store holds
        // is beside them.
        tree_lists_unread(&mut out);
        out.insert(
            "store".into(),
            json!({
                "questions": ready,
                "needs": needs,
                "met": met,
                "held": held,
                "kept": kept_listed,
                "incomplete": p.incomplete,
                "unread_questions": unread_questions,
            }),
        );
    } else {
        let open_elements: Vec<&Value> = ready.iter().chain(&needs).chain(&held).collect();
        // What waits on any anchor this session is held by waits on this
        // session.
        let anchors: Vec<&str> = anchor
            .iter()
            .chain(&listing.also)
            .map(String::as_str)
            .collect();
        out.insert(
            "groups".into(),
            groups(&open_elements, Some(own.as_str()), &anchors),
        );
        out.insert("questions".into(), json!(ready));
        out.insert("needs".into(), json!(needs));
        out.insert("met".into(), json!(met));
        out.insert("held".into(), json!(held));
        out.insert("settled_on_intent".into(), json!(settled));
        out.insert("kept".into(), json!(kept_listed));
        out.insert("incomplete".into(), json!(p.incomplete));
        out.insert("tree_unread".into(), json!(tree_unread));
        out.insert("unread_questions".into(), json!(unread_questions));
    }
    errors.insert_into(
        &mut out,
        &[
            "in",
            "tree",
            "provisional",
            "answered",
            "unseen",
            "questions",
            "standing",
        ],
    );
    let out = Value::Object(out);
    Ok(match &resolved {
        Some(r) => annotate(out, r),
        None => out,
    })
}

/// Null every list `pending` reads from koto's combined read, when that read
/// didn't come back: what is open in the tree is unknown, never none.
fn tree_lists_unread(out: &mut Map<String, Value>) {
    for part in [
        "groups",
        "questions",
        "needs",
        "met",
        "held",
        "settled_on_intent",
        "incomplete",
        "tree_unread",
        "unread_questions",
    ] {
        out.insert(part.into(), Value::Null);
    }
}

/// The parts of a listing that can go unread, in the order `unread` names
/// them, each with its error when it was not read.
#[derive(Default)]
struct Parts {
    in_: Option<Value>,
    /// Parts of the position's tree koto's combined read couldn't read.
    tree: Option<Value>,
    /// This machine's store, read only when the tree wasn't read whole.
    store: Option<Value>,
    provisional: Option<Value>,
    answered: Option<Value>,
    unseen: Option<Value>,
    /// Listed questions whose own reads failed or ran out of time.
    questions: Option<Value>,
    /// Addressees whose standing (`addressee_standing`) was not read, so
    /// their questions carry a null standing.
    standing: Option<Value>,
}

impl Parts {
    fn named(&self) -> [(&'static str, &Option<Value>); 8] {
        [
            ("in", &self.in_),
            ("tree", &self.tree),
            ("store", &self.store),
            ("provisional", &self.provisional),
            ("answered", &self.answered),
            ("unseen", &self.unseen),
            ("questions", &self.questions),
            ("standing", &self.standing),
        ]
    }

    /// `listing`, `unread` and the `<part>_error` of each part in `parts`,
    /// null when read. A part not in `parts` has its error printed only when
    /// it has one, so a listing whose tree was read whole never names the
    /// store.
    fn insert_into(&self, out: &mut Map<String, Value>, parts: &[&str]) {
        let unread: Vec<&str> = self
            .named()
            .iter()
            .filter(|(_, e)| e.is_some())
            .map(|(n, _)| *n)
            .collect();
        out.insert(
            "listing".into(),
            json!(if unread.is_empty() {
                "complete"
            } else {
                "partial"
            }),
        );
        out.insert("unread".into(), json!(unread));
        for (name, e) in self.named() {
            if parts.contains(&name) || e.is_some() {
                out.insert(format!("{name}_error"), e.clone().unwrap_or(Value::Null));
            }
        }
    }
}

/// The `questions` part's error when some listed questions' own reads
/// failed: the first one's code, and how many were not `verb`.
fn questions_error(unread: &[Value], verb: &str) -> Option<Value> {
    let first = unread.first()?;
    // One only the store's read found may lie outside the tree.
    let place = if unread.iter().any(|u| u.get("store_only").is_some()) {
        "found"
    } else {
        "in this session's tree"
    };
    Some(part_error(
        first["code"].as_str().unwrap_or("koto_failed"),
        format!(
            "{} of the questions {place} could not be read just now and are not {verb}; they stay open. The first: {}",
            unread.len(),
            first["message"].as_str().unwrap_or("")
        ),
    ))
}

/// The `standing` part's error when some addressees' standing was not read:
/// each such addressee, and why.
fn standing_error(failed: &[(String, String)]) -> Option<Value> {
    let (_, first) = failed.first()?;
    let names: Vec<String> = failed.iter().map(|(a, _)| untrusted::text(a)).collect();
    Some(part_error(
        "standing_unread",
        format!(
            "whether {} can still answer was not read, so the questions waiting on {} carry a null standing. The first failure: {first}",
            names.join(", "),
            if names.len() == 1 { "it" } else { "them" },
        ),
    ))
}

fn part_error(code: &str, message: String) -> Value {
    json!({"code": code, "message": message})
}

/// The error of a part not read because the position it is read from could
/// not be resolved: the position's code, and a message saying so.
fn no_position(part: &str, cause: &Failure) -> Value {
    part_error(
        &cause.code,
        format!(
            "{part} was not read: the session's position could not be resolved ({})",
            cause.message
        ),
    )
}

/// The optional reads from a resolved position, run side by side.
struct Optional {
    provisional: Result<Value, Failure>,
    /// The owner's answers that reached the position and its `unseen`
    /// list, or the error both `answered` and `unseen` carry.
    reached: Result<(Vec<Value>, Vec<Value>), Value>,
    /// The answers to questions the position raised.
    listed: Result<BTreeMap<String, Value>, Failure>,
}

/// Run the optional reads from `here` side by side, each thread held to
/// `deadline`. koto's reads take a shared lock, so they do not wait on each
/// other; a read that stalls is stopped at its bound without holding up the
/// rest.
fn read_optional(here: &str, deadline: Instant) -> Optional {
    fn join<T>(h: std::thread::ScopedJoinHandle<'_, T>) -> T {
        h.join().unwrap_or_else(|e| std::panic::resume_unwind(e))
    }
    std::thread::scope(|s| {
        let provisional = s.spawn(move || koto::by(deadline, || provisional::list(here, true)));
        let reached = s.spawn(move || koto::by(deadline, || read_reached(here)));
        let listed = s.spawn(move || koto::by(deadline, || answered_listed(here)));
        Optional {
            provisional: join(provisional),
            reached: join(reached),
            listed: join(listed),
        }
    })
}

/// koto's owner-precedent read for `here`'s chain, the answers in it that
/// reached `here` (`reached`), and `unseen` from those. On a failure, the
/// error `answered` and `unseen` both carry.
fn read_reached(here: &str) -> Result<(Vec<Value>, Vec<Value>), Value> {
    let chain_arg = format!("--chain={here}");
    let prec =
        koto::run(&["decisions", "precedent", "--person=owner", &chain_arg]).map_err(|r| {
            part_error(
                &r.code,
                format!(
                    "koto decisions precedent --person owner --chain {here} failed: {}",
                    r.error
                ),
            )
        })?;
    let walked = reached(here, &prec)
        .and_then(|r| unseen(&r).map(|u| (r, u)))
        .map_err(|f| {
            part_error(
                &f.code,
                format!(
                    "the owner's answers that reached {here} were not read: {}",
                    f.message
                ),
            )
        })?;
    Ok(walked)
}

// ---------------------------------------------------------------------------
// render

/// Why a question that holds `key` isn't presented here.
fn needs_newer_words(key: &str) -> String {
    format!(
        "it needs a newer shirabe: it holds `{}`, which this version doesn't know and a reader has to understand before the question is presented. Nothing is wrong with the question; present it from a session with a newer shirabe",
        untrusted::text(key)
    )
}

/// The refusal for a question koto no longer shows open, naming how it closed;
/// `so` says what that means for the command.
fn closed(identity: &str, h: &History, so: &str) -> Failure {
    let state = h
        .answer()
        .and_then(|a| a.get("outcome"))
        .and_then(Value::as_str)
        .unwrap_or("closed");
    Failure::new(
        EXIT_CLOSED,
        "question_closed",
        format!("{identity} is no longer open (it reads as {state}); {so}"),
    )
    .with("identity", json!(identity))
    .with("state", json!(state))
}

fn render_item(identity: &str) -> Result<render::Item, Failure> {
    let h = History::read(identity)?;
    if !h.open() {
        // Presenting a closed question would ask the owner again.
        return Err(closed(identity, &h, "a closed question is not presented"));
    }
    let stored = read_stored(identity, h.packet().as_deref())?;
    item_of(identity, &h, stored, || {
        koto::prompt_header(&h.raiser(), &h.id())
    })
}

/// The question ready to render from its history and stored content, or why
/// it can't be presented. `header` is asked for only when it can.
fn item_of(
    identity: &str,
    h: &History,
    stored: Stored,
    header: impl FnOnce() -> Result<String, Refused>,
) -> Result<render::Item, Failure> {
    match stored {
        Stored::Good(c) => Ok(render::Item {
            identity: identity.to_string(),
            session: h.raiser(),
            header: header()?,
            content: *c,
        }),
        Stored::NoPacket => Err(Failure::unpresentable(
            "no_content",
            format!("{identity} was raised with no stored content; it cannot be presented"),
        )
        .with("identity", json!(identity))),
        Stored::Missing => Err(Failure::unpresentable(
            "content_missing",
            format!("{identity} has no stored content; it cannot be presented"),
        )
        .with("identity", json!(identity))),
        Stored::Mismatch => Err(Failure::unpresentable(
            "content_mismatch",
            format!("content mismatch: the stored content of {identity} does not hash to its packet; it is not presented"),
        )
        .with("identity", json!(identity))),
        Stored::NeedsNewer(key) => Err(Failure::unpresentable(
            "needs_newer_shirabe",
            format!("{identity} is not presented: {}", needs_newer_words(&key)),
        )
        .with("identity", json!(identity))),
        Stored::Unreadable => Err(Failure::unpresentable(
            "content_unreadable",
            format!("the stored content of {identity} is not in the form shirabe stores; it is not presented"),
        )
        .with("identity", json!(identity))),
    }
}

fn render_cmd(a: &RenderArgs) -> Result<Value, Failure> {
    naming_unread_kept(|not_read| render_read(a, not_read))
}

fn render_read(a: &RenderArgs, kept_not_read: &mut Vec<Value>) -> Result<Value, Failure> {
    if let Some(s) = &a.in_ {
        check_name("in", "--in", s)?;
    }
    for identity in &a.identities {
        check_identity(identity)?;
    }
    if let Some(n) = &a.need {
        check_identity(n)?;
    }
    koto::check_version()?;
    let person = owner_only(a.person.as_deref())?;
    // Prompt input is printed only where a person is attending to answer
    // it: every form, so no prompt opens that `answer` would then refuse to
    // record (the one rule, `session::person_can_answer`).
    session::require_person_turn()?;
    // A question whose answer is kept was answered already: it isn't put to
    // the owner again, unless relaying that answer closed nothing.
    for identity in a.identities.iter().chain(a.need.iter()) {
        if let Some(k) = kept::blocking(identity, kept_not_read) {
            let raiser = History::read(identity)?.raiser();
            return Err(kept_refusal(identity, &raiser, &k)?);
        }
    }
    if let Some(n) = &a.need {
        return render_need(n);
    }
    if person {
        let cap = koto::fleet_read_timeout()?;
        // The position (the anchor of the session --in names or the one
        // resolved for the harness session, else that session, as for
        // `pending`) is required: koto's combined read from it lists what
        // waits on the owner in its tree, across machines, and this machine's
        // store is read when that leaves anything unread, as for `pending`. Each listed question's reads and the
        // prompt headers run under one deadline: a question not read is left
        // out and named in `unread_questions`, a part of the tree koto
        // couldn't read is named in `tree_unread`, and either way the rest is
        // presented and `listing` says the presentation is partial. What
        // this machine's store holds for the owner is presented too when the
        // tree wasn't read whole; when neither read comes back nothing is
        // presented and `tree_error` and `tree_unread_words` say why. A
        // read, so it opens nothing.
        let mut deadline = Instant::now() + READ_BUDGET.now();
        let listing = koto::by(deadline, || session::for_listing(a.in_.as_deref()))?;
        let here = listing.resolved.as_ref().map(|r| r.name.clone());
        let anchor = listing.resolved.and_then(|r| r.anchor);
        let position =
            listing_position(None, anchor.as_deref(), here.as_deref(), "render --person")?;
        // The session the presentation is for: what it raised or passed up
        // is presented even when the tree is read from its anchor.
        let own = here.clone().unwrap_or_else(|| position.clone());
        let mut g = Gathered::default();
        let origins = Origins::default();
        // The combined read and the store's run outside the deadline, so
        // their time is added to it: a slow one never leaves the questions'
        // own reads with no time.
        let mut reads = read_fleet(&position, &own, cap, &listing.also, listing.unread)?;
        deadline += reads.took;
        let Some(read) = reads.read.take() else {
            let errors = Parts {
                store: reads.store_error(),
                ..Parts::default()
            };
            return Ok(render_unread_tree(&position, &reads, errors, Value::Null));
        };
        let (tree_unread, mut unread) = gather_fleet(read, &mut g, &origins, Some(deadline))?;
        let mut errors = Parts {
            store: reads.store_error(),
            ..Parts::default()
        };
        let tree_words = tree_unread_words(&tree_unread).map(|w| reads.tree_words(w));
        if let Some(words) = &tree_words {
            errors.tree = Some(part_error("tree_unread", words.clone()));
        }
        errors.standing = standing_error(&read_standings(&mut g, deadline));
        let p = finish(g, Some(&own), Some(Some(own.as_str())));
        let mut items = Vec::new();
        let mut held = Vec::new();
        let mut derived: Vec<String> = Vec::new();
        // What the listing says of each question it presents or names, from
        // koto's combined read: where it was raised, how long ago, who it
        // waits on, and whether its raiser has ended. Every text field here
        // came from another session and is made safe to print.
        let mut listed: Vec<Value> = Vec::new();
        // The open ones among them, for the note on what each is about.
        let mut asks: Vec<about::Ask> = Vec::new();
        // Presented questions whose addressee is a session or anchor that can
        // no longer answer: each is passed up or withdrawn, not waited on.
        let mut stopped: Vec<Value> = Vec::new();
        // Questions whose answer is kept (`kept`): never prompted.
        let mut kept_listed: Vec<Value> = Vec::new();
        // Once one `decisions show` stops on time the store is taken to be
        // slow for it, and the rest of the headers are derived unread.
        let mut show_slow = false;
        // The open questions that cannot be presented, listed as `pending`
        // lists them rather than dropped without a word.
        let mut incomplete = p.incomplete;
        for mut q in p.questions {
            // Presented: what waits on the owner, and what this session sent
            // up and still waits above it. A question waiting on this session
            // or one below it is that session's to settle or pass up.
            let for_owner = q.element.get("for_owner") == Some(&Value::Bool(true));
            if !for_owner && !sent_up_from(&q.element, &own) {
                continue;
            }
            let field = |k: &str| q.element.get(k).cloned().unwrap_or(Value::Null);
            let kind = field("kind");
            let mut entry = json!({
                "identity": field("identity"),
                "raised_by": field("raised_by"),
                "raised_by_now": field("raised_by_now"),
                "machine": field("machine"),
                "age_seconds": field("age_seconds"),
                "waiting_on": field("waiting_on"),
                "waiting_on_now": field("waiting_on_now"),
                "raiser_ended": field("raiser_ended"),
                "kind": kind,
                "key": field("key"),
                "links": field("links"),
                "untrusted": ["raised_by", "raised_by_now", "machine", "waiting_on", "waiting_on_now", "key", "links"],
            });
            if field("store_only") == json!(true) {
                entry["store_only"] = json!(true);
            }
            listed.push(entry);
            // Settled on the owner's intent: closed, so never a prompt.
            if kind.as_str() == Some("settled-on-intent") {
                continue;
            }
            // Answered already, and koto refused it: kept, never a prompt.
            if let Some(k) = kept::blocking(&q.identity, kept_not_read) {
                kept_listed.push(k.to_json());
                continue;
            }
            asks.push(about_ask(&q));
            if let Some(s @ ("stopped" | "missing")) =
                q.element.get("addressee_standing").and_then(Value::as_str)
            {
                stopped.push(json!({
                    "identity": q.identity,
                    "addressee": q.element.get("addressee").cloned().unwrap_or(Value::Null),
                    "standing": s,
                }));
            }
            if q.held {
                held.push(q.identity);
                continue;
            }
            let Some(content) = q.content.take() else {
                let reason = match q.element.get("history_error").and_then(Value::as_str) {
                    Some(e) => format!("its record couldn't be read on this machine ({e})"),
                    None => "it was raised with no stored content".to_string(),
                };
                let mut left_out = json!({
                    "identity": q.identity,
                    "session": q.element.get("session").cloned().unwrap_or(Value::Null),
                    "machine": q.element.get("machine").cloned().unwrap_or(Value::Null),
                    "reason": reason,
                });
                if q.element.get("store_only") == Some(&Value::Bool(true)) {
                    left_out["store_only"] = json!(true);
                }
                incomplete.push(left_out);
                continue;
            };
            let raiser = q
                .element
                .get("session")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let id = q
                .element
                .get("id")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            // koto's header, from `decisions show`. When that read stops on
            // time (slow on a large store until tsukumogami/koto#841) the
            // header is derived instead and the question named in
            // `derived_headers`: koto still checks the answer against the
            // question itself, so a wrong header leaves the answer owed,
            // never recorded against another question.
            let header = match q.header.take() {
                Some(h) => h,
                None if show_slow => {
                    derived.push(q.identity.clone());
                    koto::derived_header(&q.identity)
                }
                None => match koto::by(deadline, || koto::prompt_header(&raiser, &id)) {
                    Ok(h) => h,
                    Err(r) if r.timed_out() => {
                        show_slow = true;
                        derived.push(q.identity.clone());
                        koto::derived_header(&q.identity)
                    }
                    Err(r) => {
                        unread.push(unread_question(
                            &q.identity,
                            json!(raiser),
                            &Failure::koto(&r),
                        ));
                        continue;
                    }
                },
            };
            items.push(render::Item {
                identity: q.identity,
                session: raiser,
                header,
                content,
            });
        }
        if let Some(e) = questions_error(&unread, "presented") {
            errors.questions = Some(e);
        }
        // Every presented question may come from another session, so its
        // plain text is made safe to print; the prompt's `questions` stay the
        // stored bytes koto checks the answer against (render.rs says why).
        let mut out = render::render(&items, &held, render::Source::Untrusted);
        out["kept"] = Value::Array(with_relay(kept_listed, deadline));
        // Last, so that a slow read here costs only the notes.
        let mut notes = about::notes(&asks, deadline);
        for e in listed.iter_mut().filter_map(Value::as_object_mut) {
            let note = e
                .get("identity")
                .and_then(Value::as_str)
                .and_then(|i| notes.remove(i))
                .unwrap_or(Value::Null);
            set_note(e, note);
        }
        out["listed"] = Value::Array(listed);
        out["incomplete"] = Value::Array(incomplete);
        out["unread_questions"] = Value::Array(unread);
        out["derived_headers"] = json!(derived);
        out["addressee_stopped"] = Value::Array(stopped);
        if reads.tree_failed.is_some() {
            // Only the store was read: what it holds is presented beside
            // the unread tree's empty prompts, as `pending` lists it.
            if let Value::Object(m) = &mut out {
                m.remove("v");
            }
            return Ok(render_unread_tree(&position, &reads, errors, out));
        }
        out["in"] = json!(position);
        out["tree_unread"] = Value::Array(tree_unread);
        out["tree_unread_words"] = tree_words.map_or(Value::Null, Value::from);
        if let Value::Object(m) = &mut out {
            errors.insert_into(m, &["tree", "questions", "standing"]);
        }
        return Ok(out);
    }
    let mut items = Vec::new();
    for identity in &a.identities {
        items.push(render_item(identity)?);
    }
    // The same bytes in a session at any time (render.rs), so no note on
    // what these are about: `pending` has it.
    Ok(render::render(&items, &[], source_of(&items)))
}

/// How the plain text of `items` is printed: as stored when this harness
/// session holds the session that raised each of them, or when the caller is
/// no agent session and presents them itself. Otherwise some of it is another
/// session's text, which is made safe to print, as `render --person owner`
/// does. When koto can't say whose a question is, it counts as another's.
fn source_of(items: &[render::Item]) -> render::Source {
    let raisers: std::collections::BTreeSet<&str> =
        items.iter().map(|i| i.session.as_str()).collect();
    let ours = raisers
        .into_iter()
        .all(|s| matches!(session::caller_holds(s), Ok(Some(true) | None)));
    if ours {
        render::Source::Stored
    } else {
        render::Source::Untrusted
    }
}

/// `render --person owner` when koto's combined read didn't come back: no
/// prompt at the top level, the lists read from the tree null rather than
/// empty, and `tree_error` and `tree_unread_words` saying why. `store` is
/// what this machine's store holds, in the shape a presentation has, null
/// when that wasn't read either and nothing can be presented.
fn render_unread_tree(position: &str, reads: &Reads, mut errors: Parts, store: Value) -> Value {
    let r = reads
        .tree_failed
        .as_ref()
        .expect("an unread tree has its error");
    let words = reads.tree_words(r.error.clone());
    errors.tree = Some(part_error(&r.code, words.clone()));
    let mut out = render::render(&[], &[], render::Source::Untrusted);
    out["in"] = json!(position);
    for part in [
        "listed",
        "incomplete",
        "unread_questions",
        "addressee_stopped",
        "tree_unread",
    ] {
        out[part] = Value::Null;
    }
    out["derived_headers"] = json!([]);
    out["tree_unread_words"] = json!(words);
    out["store"] = store;
    if let Value::Object(m) = &mut out {
        errors.insert_into(m, &["tree", "questions"]);
    }
    out
}

/// Whether `session` sent this listed question up and it waits above it
/// now: the session raised it or recorded a pass-up of it, and its addressee
/// is not the session itself. The owner may answer such a question from that
/// session wherever it waits; koto records the answer away from the raiser
/// and closes it for every session it passed through.
fn sent_up_from(element: &Map<String, Value>, session: &str) -> bool {
    let to_session = |k: &str| {
        element
            .get(k)
            .and_then(Value::as_str)
            .is_some_and(|a| a == format!("session:{session}") || a == format!("anchor:{session}"))
    };
    // Waiting on the session itself, or on a run or anchor it took over.
    if to_session("addressee") || to_session("waiting_on_now") {
        return false;
    }
    // Raised by the session, or by a run it continues as a lane's successor.
    let raised = |k: &str| element.get(k).and_then(Value::as_str) == Some(session);
    raised("session")
        || raised("raised_by_now")
        || element.get("passed_up") == Some(&Value::Bool(true))
}

/// The prompt for one need open for the owner, with its options. "Open for the
/// owner" is koto's own read, `decisions open --person owner`, or a need
/// carried while it waited on the owner; a need still waiting on a session
/// for any other reason is refused rather than put to the person.
fn render_need(identity: &str) -> Result<Value, Failure> {
    let o = koto::run(&["decisions", "open", "--person=owner"])?;
    let for_owner = o
        .get("questions")
        .and_then(Value::as_array)
        .is_some_and(|qs| {
            qs.iter()
                .any(|q| q.get("identity").and_then(Value::as_str) == Some(identity))
        });
    // koto lists a need carried while it waited on the owner as waiting on
    // the session that holds it now, but it is still the owner's to answer.
    let for_owner = for_owner || {
        let h = koto::History::read(identity)?;
        h.raw.get("open").and_then(Value::as_bool) == Some(true)
            && h.carried_from_person(&format!("person:{OWNER}"))
    };
    if !for_owner {
        return Err(Failure::refused(
            "need",
            format!("{identity} is not open for the owner; only a need waiting on the owner is put to the person"),
        )
        .with("identity", json!(identity)));
    }
    let item = render_item(identity)?;
    if item.content.need_without_options() {
        // koto checks an answer against the options stored with the need and
        // finds none, so it would refuse whatever the person picked.
        return Err(Failure::unpresentable(
            "need_without_options",
            format!(
                "{identity} was {}: koto would refuse any answer to it, so it is not put to the person",
                content::NEED_WITHOUT_OPTIONS
            ),
        )
        .with("identity", json!(identity)));
    }
    let source = source_of(std::slice::from_ref(&item));
    let mut prompt = render::need_prompt(&item, source).ok_or_else(|| {
        Failure::refused(
            "need",
            format!("{identity} is a decision question, not a need; render it with --person owner"),
        )
        .with("identity", json!(identity))
    })?;
    prompt["need_check"] = need_confirmed(identity, &item.content.label)?;
    let ask = about::Ask {
        identity: identity.to_string(),
        session: Some(item.session),
    };
    prompt["about"] = about::notes(&[ask], Instant::now() + about::note_budget())
        .remove(identity)
        .unwrap_or(Value::Null);
    Ok(prompt)
}

/// Whether a need about to be put to the owner is still open, right before
/// the prompt. A need with no check is presented, marked as one nothing
/// re-checks. A recent `open` stamp is taken as it stands; otherwise the
/// check runs now (bounded): found met, the need is not put to the person
/// (exit 5, `need_met`) and its raiser withdraws it; still open, it is
/// presented with that confirmation; a check that fails or runs out of time
/// doesn't hold the prompt back, and says it couldn't be re-checked. A
/// `met` stamp is never trusted alone, since any local process can write
/// one: the check runs again.
fn need_confirmed(identity: &str, words: &str) -> Result<Value, Failure> {
    let Some(check) = needcheck::check_for(words) else {
        return Ok(json!({
            "check": null,
            "result": "unchecked",
            "words": needcheck::UNCHECKED,
        }));
    };
    if let Some(st) = needcheck::last(identity) {
        let age = st
            .get("age_seconds")
            .and_then(Value::as_i64)
            .unwrap_or(i64::MAX);
        if st.get("result").and_then(Value::as_str) == Some("open") && age < needcheck::FRESH_SECS {
            return Ok(json!({
                "check": check.name(),
                "result": "open",
                "confirmed": st,
                "words": format!("Re-checked {} ago ({}): still open.", age_words(age), check.describe()),
            }));
        }
    }
    let o = check.run();
    match &o {
        needcheck::Outcome::Met(said) => {
            needcheck::stamp(identity, &check, &o, "render");
            let raiser = History::read(identity)
                .map(|h| h.raiser())
                .unwrap_or_default();
            Err(Failure::unpresentable(
                "need_met",
                format!(
                    "{identity} is already met ({said}), so it is not put to the person. Its raiser, {raiser}, withdraws it: send it a message saying so, and its next wake re-checks and withdraws it"
                ),
            )
            .with("identity", json!(identity))
            .with("raiser", json!(raiser))
            .with("check", json!(check.name()))
            .with("said", json!(said)))
        }
        needcheck::Outcome::Open(said) => {
            needcheck::stamp(identity, &check, &o, "render");
            Ok(json!({
                "check": check.name(),
                "result": "open",
                "confirmed": needcheck::last(identity),
                "words": format!("Re-checked just now: still open ({said})."),
            }))
        }
        needcheck::Outcome::Failed(why) => {
            let last = needcheck::last(identity);
            let since = match last
                .as_ref()
                .and_then(|l| l.get("age_seconds"))
                .and_then(Value::as_i64)
            {
                Some(a) => format!("; it was last confirmed {} ago", age_words(a)),
                None => "; it was never confirmed since it was raised".to_string(),
            };
            Ok(json!({
                "check": check.name(),
                "result": "unknown",
                "confirmed": last,
                "error": why,
                "words": format!("It couldn't be re-checked just now ({why}){since}: it may already be met."),
            }))
        }
    }
}

/// An age in plain words: minutes under two hours, hours after.
fn age_words(secs: i64) -> String {
    match secs {
        s if s < 120 => format!("{s} seconds"),
        s if s < 7200 => format!("{} minutes", s / 60),
        s => format!("{} hours", s / 3600),
    }
}

// ---------------------------------------------------------------------------
// recheck

/// `recheck --need`: the check those words name, run now; nothing written.
fn recheck_words(words: &str) -> Value {
    match needcheck::check_for(words) {
        None => json!({
            "v": 1,
            "need": words,
            "check": null,
            "result": "unchecked",
            "said": needcheck::UNCHECKED,
        }),
        Some(c) => {
            let o = c.run();
            json!({
                "v": 1,
                "need": words,
                "check": c.name(),
                "asks": c.describe(),
                "result": o.result(),
                "said": o.said(),
            })
        }
    }
}

/// `recheck`: the open needs `in_` raised for the owner (or the one named),
/// each checked; one found met is withdrawn as moot, one still open is
/// stamped. A failed check changes nothing. Then, under `asks`, what became
/// of the pull request or issue its open asks name ([`recheck_asks`]).
fn recheck_cmd(one: Option<&str>, in_: &str) -> Result<Value, Failure> {
    let ids: Vec<String> = match one {
        Some(i) => {
            check_identity(i)?;
            vec![i.to_string()]
        }
        None => koto::run(&["decisions", "open", "--person=owner"])?
            .get("questions")
            .and_then(Value::as_array)
            .map(|qs| {
                qs.iter()
                    .filter_map(|q| q.get("identity").and_then(Value::as_str))
                    .map(str::to_string)
                    .collect()
            })
            .unwrap_or_default(),
    };
    let mut out = Vec::new();
    for id in ids {
        let h = match History::read(&id) {
            Ok(h) => h,
            Err(_) if one.is_none() => continue,
            Err(r) => return Err(Failure::koto(&r)),
        };
        if h.raiser() != in_ {
            if one.is_some() {
                return Err(Failure::refused(
                    "in",
                    format!("{id} was raised by {}, not {in_}: a need is re-checked by the session that raised it", h.raiser()),
                ));
            }
            continue;
        }
        if !h.open() {
            needcheck::remove(&id);
            about::forget(&id);
            out.push(json!({"identity": id, "result": "closed"}));
            continue;
        }
        let content = match read_stored(&id, h.packet().as_deref()) {
            Ok(Stored::Good(c)) => *c,
            _ => continue,
        };
        if !matches!(content.body, Body::Need { .. }) {
            continue;
        }
        let Some(check) = needcheck::check_for(&content.label) else {
            out.push(json!({"identity": id, "label": content.label, "check": null, "result": "unchecked"}));
            continue;
        };
        let o = check.run();
        let mut e = json!({
            "identity": id,
            "label": content.label,
            "check": check.name(),
            "result": o.result(),
            "said": o.said(),
        });
        match &o {
            needcheck::Outcome::Met(said) => {
                match lifecycle::moot(&id, in_, &format!("met: {said}"), None) {
                    Ok(_) => {
                        e["withdrawn"] = json!(true);
                        needcheck::remove(&id);
                        about::forget(&id);
                    }
                    Err(f) => {
                        e["withdrawn"] = json!(false);
                        e["withdraw_error"] = json!(f.message);
                        needcheck::stamp(&id, &check, &o, "raiser");
                    }
                }
            }
            needcheck::Outcome::Open(_) => {
                e["stamped"] = json!(needcheck::stamp(&id, &check, &o, "raiser"));
            }
            needcheck::Outcome::Failed(_) => {}
        }
        out.push(e);
    }
    let (asks, asks_error) = recheck_asks(one, in_);
    Ok(json!({"v": 1, "in": in_, "needs": out, "asks": asks, "asks_error": asks_error}))
}

/// The open asks `in_` raised (or the one named) that name a pull request or
/// issue, each with a note read in the last few minutes
/// ([`about::RECHECK_SECS`]). One that has merged or closed carries
/// the command that withdraws the ask; this withdraws nothing, since only the
/// raiser can say whether the answer is still needed. When koto can't list
/// the asks the list is null, with the reason in the second value; an ask
/// whose own read failed is counted there rather than passed over.
fn recheck_asks(one: Option<&str>, in_: &str) -> (Value, Value) {
    let deadline = Instant::now() + ASKS_BUDGET.now();
    let recorded = match koto::by(deadline, || about::recorded(in_)) {
        Ok(v) => v,
        Err(r) => return (Value::Null, json!(untrusted::text(&r.error))),
    };
    let named: Vec<(String, about::Reference)> = recorded
        .into_iter()
        .filter(|(id, _)| one.is_none_or(|o| o == id))
        .filter_map(|(id, r)| Some((id, r?)))
        .filter(|(_, r)| *r != about::Reference::None)
        .collect();
    let read = koto::by(deadline, || {
        koto::pooled(&named, about::POOL, |(id, _)| History::read(id))
    });
    let mut unread = 0;
    let mut refs = BTreeMap::new();
    for ((id, r), h) in named.into_iter().zip(read) {
        match h {
            Ok(h) if h.open() && h.raiser() == in_ => {
                refs.insert(id, r);
            }
            Ok(_) => {}
            Err(_) => unread += 1,
        }
    }
    // A budget of its own, longer than one request's limit, so a failure here
    // is GitHub's and is kept like any other.
    let notes = about::notes_on(
        &refs,
        about::RECHECK_SECS,
        Instant::now() + ASKS_GITHUB_BUDGET,
    );
    let asks: Vec<Value> = notes
        .into_iter()
        .map(|(id, note)| {
            let withdraw = match &refs[&id] {
                about::Reference::Named(l) if about::is_done(&note) => json!(format!(
                    "shirabe question withdraw {id} --in {in_} --reason '{} is {}'",
                    l.short(),
                    note["result"].as_str().unwrap_or("closed"),
                )),
                _ => Value::Null,
            };
            json!({"identity": id, "about": note, "withdraw": withdraw})
        })
        .collect();
    let error = match unread {
        0 => Value::Null,
        n => json!(format!(
            "{n} of the asks that name a pull request or issue couldn't be read"
        )),
    };
    (json!(asks), error)
}

// ---------------------------------------------------------------------------
// answer

/// What `answer` says when there is no answered prompt to point at. Not to
/// be confused with `answer --relayed`, which closes a question from a kept
/// answer the owner did give: the claim this refuses has no answer behind it.
pub const RELAYED: &str = "No answered prompt records the owner's answer here, so nothing was recorded for the owner. \
A relayed claim (\"the owner said ...\") is not the owner's answer: record it as this session's own decision with the owner noted, \
`shirabe question settle --in <session> --what \"<a few words of your own on what is asked>\" --chosen <choice> --owner-note \"the owner said ...\"`. \
For `--what`, write a few words yourself; don't copy the question's text. \
That decision closes no question waiting on the owner and grants nothing to another session. The question stays open.";

/// Whether standard input holds data now, without blocking.
fn stdin_has_data() -> bool {
    use std::os::fd::AsRawFd;
    let stdin = std::io::stdin();
    let fd = stdin.as_raw_fd();
    // SAFETY: isatty and poll read a descriptor we hold; the pollfd is ours.
    unsafe {
        if libc::isatty(fd) == 1 {
            return false;
        }
        let mut p = libc::pollfd {
            fd,
            events: libc::POLLIN,
            revents: 0,
        };
        if libc::poll(&mut p, 1, 0) != 1 || p.revents & libc::POLLIN == 0 {
            return false;
        }
    }
    let mut one = [0u8; 1];
    matches!(stdin.lock().read(&mut one), Ok(n) if n > 0)
}

fn reading_of(shown: &Value) -> Value {
    shown
        .get("reading")
        .or_else(|| shown.pointer("/decision/reading"))
        .cloned()
        .unwrap_or(Value::Null)
}

fn attempt_cmd(a: &AttemptArgs, in_: &str) -> Result<Value, Failure> {
    attempt::run(&attempt::Input {
        session: in_,
        what: &a.what,
        result: &a.result,
        state: a.state.as_deref(),
        chosen: a.chosen.as_deref(),
        undo: a.undo.as_deref(),
        undo_reason: a.undo_reason.as_deref(),
        ground: a.ground.as_deref(),
        basis: &a.basis,
    })
}

// ---------------------------------------------------------------------------
// precedent

/// Whether koto's `reading` of a person's answer is one a session may rest
/// on: `verified` (a prompt or a typed reply this host checked), or `program`
/// (given through an app). koto prints `program` whether or not the answer
/// counts on this host, so only a read that already leaves out the uncounted
/// ones asks this; any other asks [`counted_reading`].
fn owners_reading(reading: &str) -> bool {
    matches!(reading, "verified" | "program")
}

/// [`owners_reading`] for a `koto decisions show`, which prints an answer
/// that doesn't count here too: one given through an app is taken only when
/// koto says it counts on this host, the one that recorded it.
fn counted_reading(shown: &Value) -> bool {
    match shown.get("reading").and_then(Value::as_str) {
        Some("program") => shown.get("counted").and_then(Value::as_bool) == Some(true),
        Some(r) => owners_reading(r),
        None => false,
    }
}

/// The answer fields `precedent` prints, from one element of koto's
/// `decisions precedent` output. koto lists only a person's answers in effect
/// in the chain that count on this host, each with its reading; an element
/// whose reading [`owners_reading`] doesn't take, or that lacks a field, is
/// left out rather than printed half-formed. An answer given through an app
/// names the app too (`program`).
fn precedent_entry(a: &Value) -> Option<Value> {
    let s = |k: &str| a.get(k).and_then(Value::as_str);
    let reading = s("reading").filter(|r| owners_reading(r))?;
    let (identity, session, id) = (s("identity")?, s("session")?, s("id")?);
    let mut entry = json!({
        "identity": identity,
        "label": s("label"),
        "text": s("text"),
        "session": session,
        "id": id,
        "basis": format!("{session}:{id}"),
        "reading": reading,
    });
    set_program(&mut entry, a);
    Some(entry)
}

/// Add `program` to what is printed of answer `a`: the name of the app it
/// was given through, which koto takes on that app's word. Any other answer
/// gets no such key.
fn set_program(out: &mut Value, a: &Value) {
    if let Some(p) = a.get("program").and_then(Value::as_str) {
        out["program"] = json!(untrusted::text(p));
    }
}

fn precedent_cmd(a: &PrecedentArgs, in_: &str) -> Result<Value, Failure> {
    check_name("in", "--in", in_)?;
    if let Some(l) = &a.label {
        if l.trim().is_empty() {
            return Err(Failure::refused(
                "label",
                "--label is empty; give the label the question was raised under, or leave --label out for every answer",
            ));
        }
    }
    koto::check_version()?;
    let chain_arg = format!("--chain={in_}");
    let label_arg = a.label.as_ref().map(|l| format!("--label={l}"));
    let mut args = vec![
        "decisions",
        "precedent",
        "--person=owner",
        chain_arg.as_str(),
    ];
    if let Some(l) = &label_arg {
        args.push(l.as_str());
    }
    let prec = koto::run(&args)?;
    let mut answers: Vec<Value> = prec
        .get("answers")
        .and_then(Value::as_array)
        .map(|v| v.iter().filter_map(precedent_entry).collect())
        .unwrap_or_default();
    // Sorted on stable fields, so two reads of the same record print the
    // same bytes whatever order koto lists them in.
    let key = |v: &Value| {
        (
            v["identity"].as_str().unwrap_or_default().to_string(),
            v["basis"].as_str().unwrap_or_default().to_string(),
        )
    };
    answers.sort_by_key(key);
    answers.dedup();
    Ok(json!({
        "v": 1,
        "in": in_,
        "label": a.label,
        "answers": answers,
    }))
}

// ---------------------------------------------------------------------------
// withdraw

/// Withdraw's own argument checks, run before koto is asked anything, so a
/// malformed identity or a missing reason calls no koto command.
fn withdraw_args(a: &WithdrawArgs) -> Result<String, Failure> {
    check_identity(&a.identity)?;
    match a.reason.as_deref().map(str::trim) {
        Some(r) if !r.is_empty() => Ok(r.to_string()),
        _ => Err(Failure::refused(
            "reason",
            "withdraw needs --reason: say why the answer is no longer needed; nothing was recorded",
        )),
    }
}

fn withdraw_cmd(a: &WithdrawArgs, in_: &str) -> Result<Value, Failure> {
    check_name("in", "--in", in_)?;
    let reason = withdraw_args(a)?;
    if a.moot {
        return lifecycle::moot(&a.identity, in_, &reason, a.superseded_by.as_deref());
    }
    koto::check_version()?;
    // The identity names the raiser by session id; koto's answer takes the
    // raiser's name and the decision id, which its history gives. An identity
    // no session holds is koto's decision_not_found, passed through. Who may
    // withdraw (the raiser or a session continuing it) and whether the
    // question is still open are koto's checks, and its refusals pass through
    // with exit 4.
    let h = History::read(&a.identity)?;
    let (raiser, id) = (h.raiser(), h.id());
    let in_arg = format!("--in={in_}");
    let reason_arg = format!("--reason={reason}");
    let rec = koto::run(&[
        "decisions",
        "answer",
        &in_arg,
        "--outcome=withdrawn",
        &reason_arg,
        "--by=session",
        "--",
        &raiser,
        &id,
    ])?;
    let entry = rec
        .pointer("/decision/id")
        .or_else(|| rec.get("id"))
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string();
    Ok(json!({
        "v": 1,
        "identity": a.identity,
        "in": in_,
        "outcome": "withdrawn",
        "entry": format!("{in_}:{entry}"),
        "reason": reason,
    }))
}

/// koto's refusals of a person's answer for where the asking session runs: in
/// another koto home, or somewhere koto couldn't tell.
const SESSION_ELSEWHERE: &str = "session_elsewhere";
const SESSION_PLACE_UNREAD: &str = "session_place_unread";
/// koto's refusal of an answer from an agent session it doesn't know as the
/// asker's. It names the field `in`, as the refusal of an answer in the
/// asker's session does, and closes nothing.
const AGENT_SESSION_UNKNOWN: &str = "agent_session_unknown";

/// The reasons koto gives with [`SESSION_PLACE_UNREAD`] that a second try may
/// not meet. Any other, one this list doesn't know included, is taken as one
/// that waiting doesn't change.
const PLACE_MAY_PASS: [&str; 3] = ["timeout", "unreachable", "throttled"];

/// What `answer` has found before its write, for the not-recorded result
/// when a read stops it or koto refuses the answer over the session's place.
#[derive(Default)]
struct AnswerKnown {
    call: Option<(String, usize)>,
    in_: Option<String>,
    /// With --typed: the turn the reply was read from, and when it was typed.
    typed: Option<(String, Option<i64>)>,
    /// Set when koto's combined read was stopped at its cap.
    read_time: Option<ReadTime>,
}

/// Everything `answer`'s write needs, read before it.
struct AnswerReady {
    raiser: String,
    id: String,
    sid: String,
    call: String,
    position: usize,
    resolved: session::Resolved,
    redirected: bool,
    /// With --typed: the owner's typed turn, in place of the call and
    /// position.
    typed: Option<session::TypedTurn>,
    /// What the owner typed between the pick and now, read by the caller as
    /// unrelated to the question. Empty for a pick from the latest turn.
    since: Vec<late::Typed>,
    /// What koto couldn't read that could hold another answer, for the
    /// output to name.
    not_read: Vec<Value>,
    /// The digest koto holds of the question's content, for the comparison a
    /// refused pick needs ([`wording`]). None for a typed reply.
    packet: Option<String>,
    /// What had closed the question already, for the output to say.
    earlier: Option<earlier::Earlier>,
}

/// What `answer`'s reads found.
enum Ready {
    Write(Box<AnswerReady>),
    /// The question has this pick as its answer already: the output that
    /// says so.
    Stands(Value),
}

fn answer_cmd(a: &AnswerArgs) -> Result<Value, Failure> {
    naming_unread_kept(|not_read| {
        if a.relayed {
            answer_relayed(a, not_read)
        } else {
            answer_picked_or_typed(a, not_read)
        }
    })
}

fn answer_picked_or_typed(
    a: &AnswerArgs,
    kept_not_read: &mut Vec<Value>,
) -> Result<Value, Failure> {
    // Every koto read before the write shares READ_BUDGET, or
    // RETRY_READ_BUDGET under --call-timeout, but for the combined read,
    // which has its own cap; the write gets its own full bound. A read that
    // stops on time leaves the answer owed.
    let mut known = AnswerKnown {
        call: a.call.clone().zip(a.position.map(|p| p as usize)),
        in_: a.in_.clone(),
        typed: None,
        read_time: None,
    };
    let reads = match a.call_timeout {
        Some(_) => RETRY_READ_BUDGET.now(),
        None => READ_BUDGET.now(),
    };
    let ready = match koto::by(Instant::now() + reads, || {
        answer_reads(a, &mut known, kept_not_read)
    }) {
        Ok(r) => r,
        Err(f) if f.exit == EXIT_KOTO_TIMEOUT => return Err(answer_owed(a, &known, &f)),
        Err(mut f) => {
            // A question asked again names the choice and its day, so a
            // refusal carries them too.
            if matches!(f.exit, EXIT_REFUSED | EXIT_NO_PERSON) {
                for (k, v) in owners_choice(a, &known, known.call.as_ref()) {
                    f.extra.entry(k).or_insert(v);
                }
            }
            return Err(f);
        }
    };
    match ready {
        Ready::Write(mut r) => {
            // The new answer replaces a kept one, or removes it once koto
            // counts it, and then nothing may say that one stays.
            let before = kept::get(&a.identity);
            let had = r.earlier.take();
            let done = with_earlier_close(&a.identity, answer_write(a, *r), had);
            if kept::get(&a.identity) != before {
                kept_not_read.clear();
            }
            done
        }
        Ready::Stands(out) => Ok(out),
    }
}

/// `done`, with what had closed the question before this answer.
fn with_earlier_close(
    identity: &str,
    done: Result<Value, Failure>,
    had: Option<earlier::Earlier>,
) -> Result<Value, Failure> {
    use earlier::{Earlier, Now};
    match done {
        Ok(mut out) => {
            if let Some(had) = had {
                out["earlier_close"] = had.to_json(Now::Recorded(out["text"].as_str()));
            }
            Ok(out)
        }
        Err(f) => {
            // koto names the question's `id` when it is closed for good. A
            // close written since the question was read is read now.
            let closed = f.exit == EXIT_KOTO_REFUSED && f.field.as_deref() == Some("id");
            let had = match had {
                None if closed => History::read(identity).ok().and_then(|h| Earlier::of(&h)),
                had => had,
            };
            let now = if f.code == "answer_unconfirmed" {
                Now::Recorded(None)
            } else if closed {
                Now::Final
            } else {
                Now::Unknown
            };
            Err(match had {
                Some(had) => f.with("earlier_close", had.to_json(now)),
                None => f,
            })
        }
    }
}

/// The argv that runs this `answer` again, with the call and position once
/// found, `typed_turn` as its --typed-turn and `through` as its
/// --unrelated-through.
fn answer_argv(
    a: &AnswerArgs,
    call: Option<&(String, usize)>,
    typed_turn: Option<&str>,
    through: Option<&str>,
    call_timeout: u64,
    read_timeout: Option<u64>,
) -> Vec<String> {
    let mut argv: Vec<String> = ["shirabe", "question", "answer", a.identity.as_str()]
        .iter()
        .map(|s| s.to_string())
        .collect();
    if let Some(i) = &a.in_ {
        argv.extend(["--in".to_string(), i.clone()]);
    }
    if a.typed {
        argv.push("--typed".to_string());
        match &a.option {
            Some(o) => argv.extend(["--option".to_string(), o.clone()]),
            None => argv.push("--words".to_string()),
        }
    }
    let mut flag = |name: &str, value: String| argv.extend([name.to_string(), value]);
    if let Some(turn) = typed_turn {
        flag("--typed-turn", turn.to_string());
    }
    if let Some((c, p)) = call {
        flag("--call", c.clone());
        flag("--position", p.to_string());
    }
    if let Some(id) = through {
        flag("--unrelated-through", id.to_string());
    }
    flag("--call-timeout", call_timeout.to_string());
    if let Some(secs) = read_timeout {
        flag("--read-timeout", secs.to_string());
    }
    argv
}

/// The retry `answer` prints, giving one koto call `longest`, with the seconds
/// it gives the combined read and those the whole command may take. The limit
/// of one call is always carried: the shell that runs the retry may not have
/// the variable, and with the flag the retry's reads share RETRY_READ_BUDGET,
/// those this run never reached included. The combined read gets `stopped`,
/// the time asked for when it is what stopped, else the time given by the
/// flag or the variable, as far as [`answer_retry_secs`] lets it.
fn answer_retry(
    a: &AnswerArgs,
    call: Option<&(String, usize)>,
    typed_turn: Option<&str>,
    through: Option<&str>,
    longest: Duration,
    stopped: Option<u64>,
) -> (Vec<String>, u64, u64) {
    let set = koto::fleet_read_timeout_set().ok().flatten();
    let given = stopped.or(a.read_timeout).or(set.map(|d| d.as_secs()));
    let (read, whole) = answer_retry_secs(koto::call_timeout(), longest, given, through.is_some());
    let secs = longest.as_secs();
    let argv = answer_argv(a, call, typed_turn, through, secs, given.map(|_| read));
    (argv, read, whole)
}

/// What the owner chose (`chosen`) and when (`picked_at`), for a refusal or an
/// error that names the choice: from the record for the pick at `call`, and from --option
/// and the turn it was typed in for a typed reply. Each is left out when it
/// isn't known, and a picked reply with the shape of a secret always is. A
/// prompt nobody answered holds neither.
fn owners_choice(
    a: &AnswerArgs,
    known: &AnswerKnown,
    call: Option<&(String, usize)>,
) -> Map<String, Value> {
    let (chosen, at) = if a.typed {
        (a.option.clone(), known.typed.as_ref().and_then(|t| t.1))
    } else {
        let answered = |((c, p), path): &(&(String, usize), std::path::PathBuf)| {
            unanswered(path, c, *p, session::hosted()).is_none()
        };
        match call.zip(session::answer_record()).filter(answered) {
            Some(((c, p), path)) => (
                answer::reply_text(&path, c, *p).filter(|r| !content::holds_secret(r)),
                late::read(&path, c, *p).and_then(|pick| pick.at),
            ),
            None => (None, None),
        }
    };
    let at = at.and_then(|ms| u64::try_from(ms).ok()).map(|ms| {
        let at = std::time::UNIX_EPOCH + Duration::from_millis(ms);
        shirabe::dashboard::time::Timestamp::from_system(at).to_rfc3339()
    });
    let mut fields = Map::new();
    if let Some(c) = chosen {
        fields.insert("chosen".into(), json!(c));
    }
    if let Some(at) = at {
        fields.insert("picked_at".into(), json!(at));
    }
    fields
}

/// The not-recorded result for `answer`. The retry repeats what was given,
/// with the call and position once found, so it does not search the record
/// again. The prompt pointer names this harness session, and koto checks it
/// against the session the answering command runs in, so only a process in
/// that harness session can run it.
fn answer_owed(a: &AnswerArgs, known: &AnswerKnown, cause: &Failure) -> Failure {
    let sid = std::env::var("CLAUDE_CODE_SESSION_ID").unwrap_or_default();
    let mut fields = owners_choice(a, known, known.call.as_ref());
    fields.insert(
        "harness_session".into(),
        if sid.is_empty() {
            Value::Null
        } else {
            json!(sid)
        },
    );
    if let Some((c, p)) = &known.call {
        fields.insert("call".into(), json!(c));
        fields.insert("position".into(), json!(p));
        fields.insert("prompt".into(), json!(format!("{sid}/{c}/{p}")));
    }
    // A plain repeat would stop at the same read, so the retry itself gives
    // that read longer: the combined read by --read-timeout, any other by
    // --call-timeout.
    let now = koto::call_timeout();
    let longer = match known.read_time {
        None => koto::longer_call_timeout().unwrap_or(now),
        Some(_) => now,
    };
    let through = a.unrelated_through.as_deref();
    let stopped = known.read_time.map(|t| t.retry);
    let typed_turn = known.typed.as_ref().map(|t| t.0.as_str());
    let (retry, read, whole) =
        answer_retry(a, known.call.as_ref(), typed_turn, through, longer, stopped);
    let when = match known.read_time {
        // The seconds the retry carries, which may be fewer than it asked for.
        Some(w) => ReadTime { retry: read, ..w }.advice(),
        None if longer > now => format!(
            "now (it gives each koto call {} seconds instead of {})",
            longer.as_secs(),
            now.as_secs()
        ),
        None => format!(
            "now (each koto call already had {} seconds, the most it can be given, so it helps only if koto is quicker)",
            now.as_secs()
        ),
    };
    fields.insert("in".into(), json!(known.in_));
    let mut f = not_recorded(
        &format!("The owner's answer to {}", a.identity),
        Some(&a.identity),
        cause,
        retry,
        "harness_session",
        &when,
        fields,
    );
    // koto takes a typed reply only from the latest turn
    // (`session::owner_typed_turn`), so for one this is the one chance. A
    // pick stands until the owner may have changed their mind
    // (`session::judge_pick`).
    let until = if a.typed {
        "It works only in this turn: once the turn ends the answer can't be recorded, and the question has to be asked again."
    } else {
        "It works in a later turn too, unless the question has been put to them again, but a later turn records the pick only when koto reports no part of the question's records that it couldn't read: otherwise the owner is asked again. If the owner has typed something since the pick, it prints that first and says how to go on."
    };
    f.message
        .push_str(&format!(" Allow the command {whole} seconds. {until}"));
    f
}

/// The `key` refusal for a pick, with the command that records it once the
/// read works, in the fields [`answer_owed`] prints it in, so a caller can
/// keep it the same way. It stays a refusal: a longer wait alone may not help.
/// Only a refusal marked `owed` gets it, which leaves out a typed reply and a
/// question raised on another machine, and only when the pick's prompt is
/// found: with no prompt there is nothing to run again.
fn key_owed(
    a: &AnswerArgs,
    known: &AnswerKnown,
    h: &History,
    record: Option<&std::path::Path>,
    mut f: Failure,
) -> Failure {
    if f.extra.get("owed") != Some(&json!(true)) {
        return f;
    }
    let call = known
        .call
        .clone()
        .or_else(|| record.and_then(|p| locate_call(p, h, &a.identity).ok().flatten()));
    let sid = std::env::var("CLAUDE_CODE_SESSION_ID").unwrap_or_default();
    let Some(call) = call.filter(|_| !sid.is_empty()) else {
        f.extra.remove("owed");
        return f;
    };
    let through = a.unrelated_through.as_deref();
    let limit = koto::call_timeout();
    let (retry, _, whole) = answer_retry(a, Some(&call), None, through, limit, None);
    let line: Vec<String> = retry.iter().map(|w| shell_word(w)).collect();
    f.message.push_str(&format!(
        ". `retry_command` is that command; allow it {whole} seconds."
    ));
    f.extra.extend(owners_choice(a, known, Some(&call)));
    f.with("identity", json!(a.identity))
        .with("retry", json!(retry))
        .with("retry_command", json!(line.join(" ")))
        .with("retry_from", json!("harness_session"))
        .with("harness_session", json!(sid))
}

/// Where the question was put in the record: found by its question text and
/// option labels from the stored content, what koto's `question-text` and
/// `options` checks compare. koto's prompt header is read (`decisions show`,
/// slow on a large store until tsukumogami/koto#841) only when calls with
/// those words carry different headers, or when the content can't be read
/// as shirabe stores it, an empty answer for it included: the header is a
/// read of its own, and koto checks the text and the options before it
/// records an answer. Any other failure of the content read stops here.
fn locate_call(
    path: &std::path::Path,
    h: &History,
    identity: &str,
) -> Result<Option<(String, usize)>, Failure> {
    let by_header = || -> Result<Option<(String, usize)>, Failure> {
        let header = koto::prompt_header(&h.raiser(), &h.id())?;
        Ok(answer::find_call(path, &header))
    };
    match read_stored(identity, h.packet().as_deref()) {
        Ok(Stored::Good(c)) => {
            let opts = c.prompt_options();
            let labels: Vec<&str> = opts.iter().map(|o| o.label.as_str()).collect();
            match answer::find_call_by_text(path, &c.question_text(), &labels) {
                Some(b) if b.ambiguous => by_header(),
                Some(b) => Ok(b.latest),
                None => Ok(None),
            }
        }
        Err(r) if !r.no_answer() => Err(r.into()),
        _ => by_header(),
    }
}

/// An answer to a question raised on another machine is verified there only
/// by this machine's signature, so this machine needs its own enrolled key.
/// This machine and its key come from `koto owner trust --list`, which
/// creates nothing; with a key enrolled, nothing more is read. Without one,
/// the raising machine is the one koto's combined read at `at` (the raiser,
/// or the answering session when this machine doesn't hold the question)
/// names for it, and the answer goes ahead only when that is this machine:
/// koto records it as given on the raising machine. No shortcut skips the
/// combined read for a question whose history is here, since a copy of
/// another machine's raiser is here too.
///
/// The check fails closed: nothing below is written unless it passes.
///
/// - A combined read stopped at its cap exits as a timeout and sets
///   `read_time`, so the caller leaves the answer owed with a longer retry.
/// - Everything else that leaves the machine unknown is refused, naming the
///   read. A typed reply (`typed`) then has to be asked for again; a pick can
///   be recorded once the read works or a key is enrolled: a combined read that fails
///   or names no machine for the question, one that left parts of the tree
///   unread and doesn't list it, and any failure of the trust list, running
///   out of time included.
/// - A closed question not in a complete combined read is left to koto, whose
///   own answer checks refuse it with the reason. An open one is refused: the
///   read carries the owner's questions and those along their raise chain, and
///   koto reports no machine for any other, so which machine raised it can't
///   be told.
/// - With `unlisted_ok` (the question isn't in this machine's store, and
///   koto's own not-found follows) every outcome but a question listed as
///   raised on another machine stands aside, since no answer can be recorded
///   here anyway.
///
/// The combined read's time isn't charged to the reads after it
/// (`koto::outside`).
fn cross_machine_key(
    identity: &str,
    at: &str,
    unlisted_ok: bool,
    open: bool,
    typed: bool,
    read_timeout: Option<u64>,
    read_time: &mut Option<ReadTime>,
) -> Result<(), Failure> {
    let refuse = |kind: CauseKind, why: String| -> Result<(), Failure> {
        if unlisted_ok {
            return Ok(());
        }
        let next = if typed {
            "The owner's answer isn't recorded, and the question has to be asked again: a typed reply can be recorded only in the turn it is given in"
        } else {
            "The owner's pick isn't recorded, and it isn't lost: run the same command again from this harness session once that read works or a key is enrolled here (`koto owner trust`). A later turn is fine, unless the question has been put to them again, but it records the pick only when koto reports no part of the question's records that it couldn't read: otherwise the owner is asked again"
        };
        let f = Failure::refused(
            "key",
            format!("{why}, so whether this machine needs an enrolled owner key to answer {identity} can't be told; nothing was recorded. {next}"),
        );
        // The caller adds the retry (`key_owed`), which only a pick has.
        Err(if typed {
            f
        } else {
            f.with("owed", json!(true)).cause_kind(kind)
        })
    };
    if !name_ok(at) {
        return refuse(
            CauseKind::Unclear,
            format!("{at:?} is not a session name the combined read can start at"),
        );
    }
    let trust = match koto::run(&["owner", "trust", "--list"]) {
        Ok(t) => t,
        // `next` says when the command can be run again, which for a typed
        // reply is never, so only the limit is advice here.
        Err(r) => {
            let why = match &r.stopped {
                Some(what) => format!("{what}. {}", koto::give_longer()),
                None => r.error,
            };
            return refuse(
                CauseKind::Unread,
                format!("`koto owner trust --list` failed ({why})"),
            );
        }
    };
    let Some(here) = trust.get("machine").and_then(Value::as_str) else {
        return refuse(
            CauseKind::Unclear,
            "`koto owner trust --list` named no machine for this one".to_string(),
        );
    };
    if trust.get("own").is_some_and(|o| !o.is_null()) {
        return Ok(());
    }
    let cap = match read_timeout.map_or_else(koto::fleet_read_timeout_set, |s| {
        Ok(Some(Duration::from_secs(s)))
    }) {
        Ok(c) => c.unwrap_or(ANSWER_FLEET_READ_TIMEOUT),
        Err(f) => return refuse(CauseKind::Unclear, f.message),
    };
    let unknown = format!("which machine raised {identity}, and so whether an answer given here can be verified, can't be told");
    // Asked here so its call spends READ_BUDGET: the seconds a printed retry
    // is allowed count no other.
    koto::deadline_offered();
    let read = match koto::outside(|| koto::fleet_read_within(OWNER, at, cap)) {
        Ok(r) => r,
        Err(r) if r.timed_out() && !unlisted_ok => {
            *read_time = Some(ReadTime::longer(cap));
            return Err(Failure::new(
                EXIT_KOTO_TIMEOUT,
                &r.code,
                format!(
                    "koto's combined read at {at} was stopped at its {}-second cap, so {unknown}",
                    cap.as_secs()
                ),
            ));
        }
        Err(r) => {
            return refuse(CauseKind::Unread, format!(
                "koto's combined read at {at} (koto decisions open --person {OWNER} --at {at} --format v1) failed ({})",
                r.error
            ))
        }
    };
    let Some(item) = read["items"]
        .as_array()
        .and_then(|items| items.iter().find(|i| i["identity"] == json!(identity)))
    else {
        // The combined read reached the whole tree, or names what it couldn't
        // reach. A closed question it doesn't list is left to koto, whose own
        // answer checks refuse it with the precise reason (already answered).
        // An open one it doesn't list waits on someone whose questions the
        // owner's read doesn't carry, and nothing koto reports says which
        // machine raised it, so the check fails closed.
        if let Some(parts) = read["unread"].as_array().filter(|a| !a.is_empty()) {
            let names: Vec<String> = parts
                .iter()
                .map(|p| {
                    match (
                        p.get("part").and_then(Value::as_str),
                        p.get("machine").and_then(Value::as_str),
                    ) {
                        (Some(part), Some(m)) => {
                            format!("{} on {}", untrusted::text(part), untrusted::text(m))
                        }
                        _ => untrusted::text(
                            &p.as_str()
                                .map(str::to_string)
                                .unwrap_or_else(|| p.to_string()),
                        ),
                    }
                })
                .collect();
            // Refused, not owed: a longer wait doesn't help with a machine
            // that can't be reached, and a typed reply can't wait for one.
            return refuse(CauseKind::Unread, format!(
                "koto's combined read at {at} doesn't list {identity} and couldn't reach {} (with an owner key enrolled on this machine, `koto owner trust`, `answer` doesn't need this read)",
                names.join(", ")
            ));
        }
        if open {
            return refuse(CauseKind::Unclear, format!(
                "koto's combined read at {at} doesn't list {identity}, which is still open, and koto names no machine for it"
            ));
        }
        return Ok(());
    };
    match item.get("machine").and_then(Value::as_str) {
        Some(m) if m == here => Ok(()),
        Some(m) if m != "machine not known" && !m.is_empty() => Err(Failure::refused(
            "key",
            format!(
                "{identity} was raised on the machine {}, and this machine ({}) has no enrolled owner key, so an answer given here can't be verified there. Enroll one with `koto owner trust`, or answer on {}; nothing was recorded and the question still waits on the owner.",
                untrusted::text(m),
                untrusted::text(here),
                untrusted::text(m),
            ),
        )
        // What tells this refusal, which no retry changes, from one over a
        // read that failed.
        .with("raised_on", json!(untrusted::text(m)))
        .cause_kind(CauseKind::Refused)),
        _ => refuse(
            CauseKind::Unclear,
            format!("koto's combined read at {at} names no machine for {identity}"),
        ),
    }
}

fn answer_reads(
    a: &AnswerArgs,
    known: &mut AnswerKnown,
    kept_not_read: &mut Vec<Value>,
) -> Result<Ready, Failure> {
    // A typed reply has no prompt behind it, so nothing but the record shows
    // the owner gave it: the latest turn must be one the owner typed, before
    // anything else is read, and in an unattended session one its host states
    // a person sent. A dispatch brief, a wake-up, a notice or another
    // session's message never is.
    let typed = if a.typed {
        if a.option.is_none() && !a.words {
            return Err(Failure::usage(
                "--typed takes --option <label>, the option the owner's reply chose, or --words, when the reply is the answer in their own words",
            ));
        }
        let latest = session::owner_typed_turn();
        // A retry records the reply of the turn it names, never one the owner
        // typed after it.
        if let Some(turn) = &a.typed_turn {
            if !latest.as_ref().is_ok_and(|t| t.turn == *turn) {
                return Err(Failure::refused(
                    "turn",
                    format!("the owner's reply to {} was typed in another turn, or this session's latest turn can't be shown to be the one it was typed in, so nothing was recorded: a typed reply is recorded only in its own turn. The question stays open and has to be asked again", a.identity),
                )
                .with("identity", json!(a.identity))
                .cause_kind(CauseKind::Refused));
            }
        }
        match latest {
            Ok(t) => {
                known.typed = Some((t.turn.clone(), t.at));
                Some(t)
            }
            Err(why) => {
                return Err(session::no_person_failure(
                    why.why(),
                    &format!(
                        "no typed reply is recorded as the owner's and {} stays open",
                        a.identity
                    ),
                )
                .with("identity", json!(a.identity)))
            }
        }
    } else {
        None
    };
    // The koto minimum comes next, so a koto too old to verify a prompt
    // exits 3 whatever else is wrong; `koto version` takes no caller value.
    koto::check_version()?;
    if typed.is_some() {
        koto::check_typed_answer()?;
    }
    if let Some(s) = &a.in_ {
        check_name("in", "--in", s)?;
    }
    check_identity(&a.identity)?;
    if stdin_has_data() {
        return Err(Failure::usage(
            "answer takes no answer text, on standard input or otherwise: the answer is what the person chose in the prompt",
        ));
    }
    let mode = run_mode();
    let sid = std::env::var("CLAUDE_CODE_SESSION_ID").unwrap_or_default();
    // The record koto reads the prompt from, where this command can find it;
    // `render` reads the same one in an unattended session.
    let record = session::answer_record();
    // In a session that reads as unattended, an answer is a person's only
    // when the record places its call in a turn (below): one a person was
    // attending, or any turn when the session's host shows its prompts. With
    // no record to read, no call can be placed, so the command refuses here,
    // before it asks koto for anything, as `render` refuses.
    if mode == RunMode::Unattended && record.is_none() {
        return Err(session::unattended_pick(
            &format!("no person can be shown to be attending this session; it runs unattended and its record can't be read, so nothing was recorded for {}", a.identity),
            session::Asked::Unknown,
            CauseKind::Unread,
        ));
    }
    // A question raised on another machine may not be in this machine's
    // store at all; the combined read at the answering session still names
    // the machine it was raised on, and a keyless answer is refused naming
    // that machine before koto's own not-found.
    let h = match History::read(&a.identity) {
        Ok(h) => h,
        Err(r) if r.not_found() => {
            if let Some(at) = &a.in_ {
                cross_machine_key(
                    &a.identity,
                    at,
                    true,
                    true,
                    a.typed,
                    a.read_timeout,
                    &mut known.read_time,
                )?;
            }
            return Err(r.into());
        }
        Err(r) => return Err(r.into()),
    };
    let (raiser, id) = (h.raiser(), h.id());
    // An answer koto refused before is kept, and koto would refuse it again:
    // the question isn't put to the owner again, and is closed by the root
    // of its tree quoting the kept answer, unless that relay closed nothing
    // (`kept::blocking`).
    if let Some(k) = kept::blocking(&a.identity, kept_not_read) {
        return Err(kept_refusal(&a.identity, &raiser, &k)?);
    }
    cross_machine_key(
        &a.identity,
        &raiser,
        false,
        h.open(),
        a.typed,
        a.read_timeout,
        &mut known.read_time,
    )
    .map_err(|f| key_owed(a, known, &h, record.as_deref(), f))?;
    let unverifiable = |check: &str, why: &str| {
        let mut f = Failure::new(
            EXIT_KOTO_REFUSED,
            "prompt_unverified",
            format!("{why} The owner's answer cannot be verified from this session, and {} is still open. {RELAYED}", a.identity),
        );
        f.check = Some(check.to_string());
        f.field = Some("prompt".into());
        f
    };
    if let Some(t) = typed {
        // The typed text is stored with the answer whichever flag maps it,
        // so text with a secret's shape is refused before koto sees it, as a
        // prompt's free-text reply is. The text itself is never printed.
        if content::holds_secret(&t.text) {
            return Err(Failure::refused(
                "reply",
                format!("the owner's typed reply has the shape of a secret, so it is not recorded and {} stays open; a credential is supplied outside the session's conversation", a.identity),
            )
            .with("identity", json!(a.identity))
            .cause_kind(CauseKind::Refused));
        }
        if sid.is_empty() {
            return Err(unverifiable(
                "session",
                "No harness session id (CLAUDE_CODE_SESSION_ID) names the record koto checks the typed turn against.",
            ));
        }
        let redirected = a.in_.as_deref() == Some(raiser.as_str());
        let given = if redirected { None } else { a.in_.as_deref() };
        let resolved = session::for_write(given, Some(&raiser))?;
        known.in_ = Some(resolved.name.clone());
        return Ok(Ready::Write(Box::new(AnswerReady {
            raiser,
            id,
            sid,
            call: String::new(),
            position: 0,
            resolved,
            redirected,
            typed: Some(t),
            since: Vec::new(),
            not_read: Vec::new(),
            packet: None,
            earlier: earlier::Earlier::of(&h),
        })));
    }
    let redirected = a.in_.as_deref() == Some(raiser.as_str());
    if redirected && session::harness_id().is_none() {
        return Err(Failure::refused(
            "in",
            format!("{raiser} raised {}, and koto records no answer in the raiser's session; with no harness session (CLAUDE_CODE_SESSION_ID) there is no anchor to record it in instead. Run it from the harness session the person answered in, with --in left off or naming a session other than {raiser}", a.identity),
        )
        .with("identity", json!(a.identity)));
    }
    if std::env::var_os("CLAUDE_CONFIG_DIR").is_some() {
        return Err(unverifiable(
            "record",
            "CLAUDE_CONFIG_DIR is set, so this harness keeps its record where koto does not read it.",
        ));
    }
    if sid.is_empty() {
        return Err(unverifiable(
            "call",
            "No harness session id (CLAUDE_CODE_SESSION_ID) names a record to look in.",
        ));
    }
    let (call, position) = match (&a.call, a.position) {
        (Some(c), Some(p)) => (c.clone(), p as usize),
        _ => {
            let found = match record.as_deref() {
                Some(p) => locate_call(p, &h, &a.identity)?,
                None => None,
            };
            match found {
                Some(f) => f,
                None => {
                    return Err(unverifiable(
                        "call",
                        "No question-tool call in this session's record carries this question's text and options.",
                    ))
                }
            }
        }
    };
    known.call = Some((call.clone(), position));
    let hosted = session::hosted();
    // Judged once. What it refuses is said further down, after the refusals
    // that say more.
    let verdict = session::judge_pick(
        record.as_deref(),
        &call,
        position,
        mode,
        crate::question_guard::DispatchMode::from_process(),
        crate::question_guard::wall_clock_ms(),
        hosted,
    );
    let late = verdict.late;
    // A prompt nobody answered is refused in its own words, before koto and
    // before anything could keep it. It holds no pick, so there is none to hold
    // against what closed the question either. One with an answer goes on.
    if let Some(why) = record
        .as_deref()
        .and_then(|p| unanswered(p, &call, position, hosted))
    {
        return Err(card_refusal(&a.identity, why, &h));
    }
    let person = match &verdict.since {
        // Another run may judge the pick once the record can be read, so it's
        // refused as such below, whatever closed the question.
        Err(session::NotAnswered::NoPerson(CauseKind::Unread)) => None,
        Err(session::NotAnswered::NoPerson(_)) => Some(Shown::Nobody),
        Ok(_) | Err(session::NotAnswered::Doubt(_)) if late => Some(Shown::Late),
        Ok(_) | Err(session::NotAnswered::Doubt(_) | session::NotAnswered::NoRecord) => {
            Some(Shown::Person)
        }
    };
    let closed = match person {
        Some(person) => against_close(&a.identity, &h, record.as_deref(), &call, position, person),
        None => Ok(None),
    };
    // The answer in effect already: there is nothing to record or to refuse.
    if let Ok(Some(out)) = closed {
        return Ok(Ready::Stands(out));
    }
    // A reply typed in free text that carries a secret's shape is refused
    // before koto sees it, and before every refusal below, some of which have
    // the pick passed on. The text itself is never printed. Where the reply
    // can't be read, those say what to do with a secret instead.
    let reply = record
        .as_deref()
        .and_then(|p| answer::reply_text(p, &call, position));
    if reply.as_deref().is_some_and(content::holds_secret) {
        return Err(secret_refusal(&a.identity, &h));
    }
    let unseen = reply.is_none() && matches!(person, Some(Shown::Late | Shown::Nobody));
    let with_care = |f: Failure| if unseen { f.mind_a_secret() } else { f };
    closed.map_err(with_care)?;
    // An answer kept before that its record doesn't show holds nothing back,
    // but it may be the owner's newer word: only a later pick replaces it.
    // `kept_not_read` has an entry here only when `kept::blocking` above
    // passed over this question's kept answer. The prompt that answer came
    // from is let through (`own`): recording it records that same answer.
    if !kept_not_read.is_empty() {
        if let Some(k) = kept::get(&a.identity) {
            let at = record
                .as_deref()
                .and_then(|p| late::read(p, &call, position))
                .and_then(|pick| pick.at);
            let kept_at = crate::question_guard::parse_timestamp(&k.kept_at);
            let own = k.harness_session == sid && k.call == call && k.position == position;
            if !own && kept_at.is_some_and(|kept| at.is_none_or(|at| at < kept)) {
                return Err(older_pick(&a.identity, &k));
            }
        }
    }
    // Before koto, whose own refusal doesn't say this, and before anything
    // prints or keeps the shared reply as this question's.
    if record
        .as_deref()
        .and_then(|p| answer::shares_text(p, &call, position))
        == Some(true)
    {
        return Err(same_text(
            &a.identity,
            "the prompt",
            "nothing was recorded or kept, and the question is still open",
        )
        .cause_kind(CauseKind::Refused));
    }
    // The pick is recorded as a person's only when `render` would have put
    // the prompt to them in the turn the call sits in, when the pick is
    // recorded or was made, or when the prompt was opened. Both read
    // `session::person_can_answer`, except where the session's host shows its
    // prompts: there any turn will do, and an unattended session only needs
    // the record to place the call. A pick from an earlier turn, or one that
    // doesn't pass as of now, may be one they have since taken back, so what
    // they typed since is read by the caller first.
    let since = verdict.since.map_err(|why| {
        // The question is closed here when the record couldn't be read, or
        // when koto names nothing that closed it.
        let (question, stands) = if h.open() {
            (session::Asked::Open, "the question stays open")
        } else {
            (session::Asked::Closed, "the question was closed already")
        };
        match why {
            session::NotAnswered::NoPerson(kind) => session::unattended_pick(
                &if kind == CauseKind::Unread {
                    format!("this session's record couldn't be read to the end, so nothing shows whether a person was there when the prompt for {} was opened; the pick isn't recorded, and {stands}", a.identity)
                } else {
                    format!("nothing that counts for this pick shows that a person was there when the prompt for {} was opened, or that they typed here shortly before the pick, so the pick isn't recorded as a person's answer and {stands}", a.identity)
                },
                question,
                kind,
            ),
            session::NotAnswered::NoRecord => unverifiable(
                "record",
                "No record of this harness session was found, so nothing says when the pick was made or what the owner typed since.",
            ),
            session::NotAnswered::Doubt(d) if late => d.late_refusal(&a.identity, h.open()),
            session::NotAnswered::Doubt(d) => d.refusal(&a.identity),
        }
        .with("identity", json!(a.identity))
    });
    let since = since.map_err(with_care)?;
    // Before what was typed since: no flag passes over what koto holds.
    let not_read = held::check(&a.identity, &h, record.as_deref(), &call, position, late)
        .map_err(with_care)?;
    let (shown, left) = late::page(&since, a.unrelated_through.as_deref());
    if let Some(last) = shown.last() {
        let (retry, _, allow) = answer_retry(
            a,
            known.call.as_ref(),
            None,
            Some(&last.id),
            koto::call_timeout(),
            None,
        );
        let line: Vec<String> = retry.iter().map(|w| shell_word(w)).collect();
        let again = since.len() > shown.len() + left;
        let refusal = if late {
            late::typed_since_late
        } else {
            late::typed_since
        };
        return Err(with_care(
            refusal(&a.identity, shown, left, again, &line.join(" "), allow)
                .with("retry", json!(retry)),
        ));
    }
    // Where the answer is recorded: --in, else the session resolved for the
    // harness session. An answer is never recorded in the raiser's own
    // session (koto refuses it), so a resolution that lands there falls back
    // to the harness session's anchor, and so does an --in naming the
    // raiser: a person answering a question in the session that raised it
    // records the answer beside that session, never in it. When the anchor is
    // the raiser there is nothing beside it, and a koto that refuses the
    // write there leaves the pick to `answered_here`.
    let given = if redirected { None } else { a.in_.as_deref() };
    let resolved = session::for_write(given, Some(&raiser))?;
    known.in_ = Some(resolved.name.clone());
    Ok(Ready::Write(Box::new(AnswerReady {
        raiser,
        id,
        sid,
        call,
        position,
        resolved,
        redirected,
        typed: None,
        since,
        not_read,
        packet: h.packet(),
        earlier: earlier::Earlier::of(&h),
    })))
}

/// What the session's record shows of a person at a pick, as
/// [`against_close`] needs it.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Shown {
    /// The pick passes as of now, or its turn has ended, or no record was found
    /// to judge it by.
    Person,
    /// It is `late` ([`session::Verdict`]): it counts only as of when it was
    /// made or its prompt was opened.
    Late,
    /// It is refused: nothing that counts for it shows that a person was there.
    Nobody,
}

/// What becomes of a pick when the question is closed already: `None` when
/// it is recorded as any other, the output when the pick is the answer
/// already in effect, and a refusal that prints the close otherwise. koto
/// would let the pick replace an answer whatever the two times are.
///
/// A pick from an earlier turn replaces no close at all, and neither does a
/// late one: the longer a prompt was open, the likelier the question was
/// answered elsewhere meanwhile. A pick refused for want of a person is held
/// against the close the same way, so that nobody is asked again; only the
/// reason in its refusal differs. Any other pick from the latest
/// turn is the owner's newest word only when it was made after their other
/// one, which may have come from another session: it is held back when that
/// can't be shown. On a question raised with options, koto takes no later
/// pick once it is settled, so no pick replaces that. koto itself refuses
/// the same pick recorded twice.
///
/// The question is read before the write, so an answer recorded elsewhere
/// between the two isn't seen.
fn against_close(
    identity: &str,
    h: &History,
    record: Option<&std::path::Path>,
    call: &str,
    position: usize,
    shown: Shown,
) -> Result<Option<Value>, Failure> {
    let Some(close) = h.closing() else {
        return Ok(None);
    };
    let dont_ask_again = shown != Shown::Person;
    let field = |k: &str| close.get(k).and_then(Value::as_str);
    let answered = close.pointer("/decider/kind").and_then(Value::as_str) == Some("person");
    let reply = record.and_then(|p| answer::reply_text(p, call, position));
    let same = answered && reply.is_some() && reply.as_deref() == field("text");
    // koto lets the owner's pick past a session's "no longer needed".
    let settled = h.has_options() && field("kind") != Some("moot");
    let pick = record.and_then(|p| late::read(p, call, position));
    if let Some(p) = pick.filter(|p| !p.ended && !dont_ask_again && !settled) {
        let owners = answered || field("kind") == Some("settled-on-intent");
        let closed_at = field("time").and_then(crate::question_guard::parse_timestamp);
        let newer = p.at.zip(closed_at).is_some_and(|(p, c)| p > c);
        if same || newer || !owners {
            return Ok(None);
        }
    }
    let (session, id) = (
        field("session").unwrap_or_default(),
        field("id").unwrap_or_default(),
    );
    let had = |now| earlier::Earlier::of(h).map(|e| e.to_json(now));
    let hidden = close_text(close).is_some_and(content::holds_secret);
    if same {
        let mut out = json!({
            "v": 1,
            "identity": identity,
            "session": session,
            "id": id,
            "reading": reading_of(close),
            "text": close["text"],
            "already_recorded": true,
            "earlier_close": had(earlier::Now::Stands),
        });
        if hidden {
            out["text"] = Value::Null;
            out["text_hidden"] = json!(true);
        }
        return Ok(Some(out));
    }
    let what = if answered && !dont_ask_again {
        "already has an answer from the owner"
    } else {
        "is already closed"
    };
    let unprinted = if hidden {
        " Its text has the shape of a secret, so it isn't printed."
    } else {
        ""
    };
    let why = match shown {
        Shown::Person => "and this pick can't be shown to be the same or the owner's newer word, so nothing was recorded",
        Shown::Late => "and this pick counts only as of when it was made or its prompt was opened, so it doesn't replace it and nothing was recorded",
        Shown::Nobody => "and nothing that counts for this pick shows that a person was there when its prompt was opened, or that they typed here shortly before the pick, so this pick doesn't replace it and nothing was recorded",
    };
    let next = if dont_ask_again {
        "The question stays closed. Tell the person what closed it. In this same turn, bring their pick, word for word, to whoever dispatched this session; if nobody did, repeat the pick in your reply. Don't put the question to them again".to_string()
    } else if settled {
        "The question has options of its own, so what is recorded stands, and koto takes no other pick on it. If the owner wants something else now, raise a new question that says in plain words what was asked and what was answered (`shirabe question raise`), and put that one to them".to_string()
    } else {
        "If the owner may want something else now, put the question to them again in a new prompt with the header, text and options of the one this pick was made in (`render` refuses a closed question), and run this command in the turn they answer, without --call and --position".to_string()
    };
    Err(Failure::refused(
        "answered",
        format!("{identity} {what}, printed in closed_by, {why}. No flag changes that: a pick kept back this way never replaces what is there.{unprinted} Read the entry with `koto decisions show {session} {id}`. {next}"),
    )
    .with("identity", json!(identity))
    .with("closed_by", printed_close(close))
    .with(
        "earlier_close",
        json!(had(if settled {
            earlier::Now::Final
        } else if dont_ask_again {
            earlier::Now::NotReplaced
        } else {
            earlier::Now::Unclear
        })),
    )
    .cause_kind(CauseKind::Refused))
}

/// A close's text, in whichever field koto prints it.
fn close_text(close: &Value) -> Option<&str> {
    ["text", "words", "reason"]
        .iter()
        .find_map(|k| close.get(k).and_then(Value::as_str))
}

/// What closed a question, as a refusal prints it in `closed_by`. A text with
/// the shape of a secret is left out.
fn printed_close(close: &Value) -> Value {
    let field = |k: &str| close.get(k).and_then(Value::as_str);
    let entry = format!(
        "{}:{}",
        field("session").unwrap_or_default(),
        field("id").unwrap_or_default()
    );
    let text = close_text(close).filter(|t| !content::holds_secret(t));
    json!({
        "entry": entry,
        "kind": field("kind").unwrap_or("answer"),
        "by": close.pointer("/decider/kind").or_else(|| close.get("written_by")),
        "time": close["time"],
        "text": text.map(untrusted::text),
    })
}

/// Each kept answer's listing entry, with the root that closes it and the
/// command it runs. A root that can't be read by `deadline`, the listing's
/// own, leaves both null: the walk to it is a call for each dispatcher. One
/// that isn't on this machine has no command, and `why` says so.
fn with_relay(kept: Vec<Value>, deadline: Instant) -> Vec<Value> {
    if kept.is_empty() {
        return kept;
    }
    let here = koto::by(deadline, koto::session_ids);
    let elsewhere = |root: &str| {
        here.as_ref()
            .is_ok_and(|l| !l.iter().any(|(name, _)| name == root))
    };
    kept.into_iter()
        .map(|mut k| {
            let identity = k["identity"].as_str().unwrap_or("").to_string();
            let root = koto::by(deadline, || {
                History::read(&identity)
                    .ok()
                    .and_then(|h| tree_root(&h.raiser()).ok())
            });
            k["root"] = json!(root);
            k["relay_command"] = Value::Null;
            match root.as_deref() {
                Some(r) if elsewhere(r) => {
                    k["why"] = json!(format!("The root of its tree, {r}, isn't on this machine, and only that session can close it. The answer kept here can't be sent there."));
                }
                Some(r) => k["relay_command"] = json!(relay_command(&identity, r)),
                None => {}
            }
            k
        })
        .collect()
}

/// The root of `raiser`'s tree: the last session up its chain of
/// dispatchers (`koto session origin`), or `raiser` itself when nothing
/// dispatched it. A session koto doesn't hold ends the walk.
fn tree_root(raiser: &str) -> Result<String, Failure> {
    let chain = lifecycle::dispatch_chain(raiser)?;
    Ok(chain.last().cloned().unwrap_or_else(|| raiser.to_string()))
}

fn relay_command(identity: &str, root: &str) -> String {
    format!("shirabe question answer {identity} --relayed --in {root}")
}

/// The refusal for an answer to a question whose answer is kept.
fn kept_refusal(identity: &str, raiser: &str, k: &kept::Kept) -> Result<Failure, Failure> {
    let root = tree_root(raiser)?;
    Ok(Failure::refused(
        "kept",
        format!("the owner already answered {identity}, and koto refused that answer ({}); it is kept on this machine, so the question is not put to them again and no new answer is taken. The root of its tree, {root}, closes it with the kept answer: {}", k.check.as_deref().unwrap_or(&k.message), relay_command(identity, &root)),
    )
    .with("identity", json!(identity))
    .with("kept", k.to_json())
    .with("root", json!(root))
    .with("relay_command", json!(relay_command(identity, &root))))
}

/// The refusal of a pick from a prompt the person didn't answer, with the way
/// on when the question is open, and else with what closed it when koto names
/// that. A reply kept from an earlier prompt stays: nothing replaces it.
fn card_refusal(identity: &str, why: answer::NoAnswer, h: &History) -> Failure {
    let next = if h.open() {
        format!("The question is still open. If the owner types their reply now, record it with `shirabe question answer {identity} --typed` and --option <label> or --words, in the turn they type it.")
    } else {
        "The question was closed already, so don't put it to the person again.".to_string()
    };
    let mut f = Failure::refused(
        "card",
        format!(
            "No reply to {identity} was recorded or kept: {}. {next}",
            why.words()
        ),
    )
    .with("identity", json!(identity))
    .cause_kind(match why {
        // Its result may not be written yet.
        answer::NoAnswer::NoResult => CauseKind::Unclear,
        _ => CauseKind::Refused,
    });
    f.check = Some(why.check().to_string());
    if let Some(close) = h.closing().filter(|_| !h.open()) {
        f = f.with("closed_by", printed_close(close));
    }
    naming_kept_before(f, identity)
}

/// The refusal of a reply with the shape of a secret. It prints what closed
/// the question when koto names that, and never the reply.
fn secret_refusal(identity: &str, h: &History) -> Failure {
    let stands = if h.open() {
        "the question stays open"
    } else {
        "the question was closed already"
    };
    let f = Failure::refused(
        "reply",
        format!("the reply to {identity} has the shape of a secret, so it is not recorded and {stands}; a credential is supplied outside the prompt, and the prompt records only whether it was provided. Don't repeat the reply or pass it on"),
    )
    .with("identity", json!(identity))
    .cause_kind(CauseKind::Refused);
    match h.closing().filter(|_| !h.open()) {
        Some(close) => f.with("closed_by", printed_close(close)),
        None => f,
    }
}

/// Add to a refusal that kept nothing the reply kept for `identity` before,
/// after a relay that closed nothing.
fn naming_kept_before(mut f: Failure, identity: &str) -> Failure {
    let Some(before) = kept::get(identity).filter(|e| e.reply().is_some()) else {
        return f;
    };
    f.message.push_str(" The answer kept before stays kept.");
    f.with("kept_before", before.to_json())
}

/// The refusal of a pick made before the answer `k` was kept, or at no time
/// the record gives.
fn older_pick(identity: &str, k: &kept::Kept) -> Failure {
    let f = Failure::refused(
        "older_pick",
        format!("this pick isn't shown to be newer than an answer kept for {identity} on {}, which the record of its own prompt doesn't show now, so it doesn't replace that one; nothing was recorded or kept, and the question is still open. Put it to the owner again with /shirabe:pending.", k.kept_at),
    )
    .with("identity", json!(identity))
    .cause_kind(CauseKind::Refused);
    naming_kept_before(f, identity)
}

/// Why the prompt at `call` holds no answer of the person's that a new pick
/// could record, or `None` when it may hold one or koto is to say.
fn unanswered(
    record: &std::path::Path,
    call: &str,
    position: usize,
    hosted: bool,
) -> Option<answer::NoAnswer> {
    match answer::card(record, call, position)? {
        // koto's own refusal names the session whose record it read.
        answer::Card::Not(answer::NoAnswer::NoCall) => None,
        answer::Card::Not(why) => Some(why),
        answer::Card::NoDecision if hosted => Some(answer::NoAnswer::NoDecision),
        // Nor does this know better than koto what is wrong there.
        answer::Card::Unclear => None,
        answer::Card::NoDecision | answer::Card::Answered => None,
    }
}

/// The refusal of a reply two questions with the same text share: `prompt`
/// held both, and `done` says what became of this one.
fn same_text(identity: &str, prompt: &str, done: &str) -> Failure {
    Failure::refused(
        "same_text",
        format!("{prompt} put another question with the same wording as {identity} to the owner, and the question tool records one reply for both, so it can't be told which one it answers; {done}. Two questions with the same wording are asked one at a time: put this one to the owner again with /shirabe:pending, in a prompt that doesn't hold the other."),
    )
    .with("identity", json!(identity))
}

/// The refusal of a reply `prompt` got under another header than the question's
/// own, another question's or one miscopied. `done` says what became of it.
fn other_question(identity: &str, prompt: &str, done: &str) -> Failure {
    Failure::refused(
        "other_question",
        format!("{prompt} didn't carry this question's header at that place, so the reply can't be taken as an answer to {identity}; {done}. Put this one to the owner with /shirabe:pending, in a prompt of its own."),
    )
    .with("identity", json!(identity))
}

/// Whether the prompt at `call` and `position` in the record at `path` was put
/// for a question other than `identity`, which koto knows as `id` of the session
/// `raiser`: its header isn't this question's. koto is asked for the header only
/// when the one derived here differs. No header to read is no.
fn for_another(
    path: &std::path::Path,
    identity: &str,
    (raiser, id): (&str, &str),
    call: &str,
    position: usize,
) -> bool {
    let Some(shown) = answer::header_at(path, call, position) else {
        return false;
    };
    shown != koto::derived_header(identity)
        && koto::prompt_header(raiser, id).map_or(true, |own| own != shown)
}

/// How a prompt put a question, against the question's stored text and option
/// labels ([`wording`]).
enum Wording {
    Own,
    Other,
    /// It can't be told, and why.
    Unsure(&'static str),
}

/// Compare what the prompt at `call` and `position` in `record` put with the
/// text and the option labels stored for `identity`. A person who was shown
/// anything else didn't answer this question, whatever its header says. The
/// reply is read from the prompt's result, so that has to show the same
/// question as the call. Nothing vouches for the prompt but its record. The
/// error is a koto that didn't give the content, an empty answer included.
fn wording(
    record: &std::path::Path,
    identity: &str,
    packet: Option<&str>,
    call: &str,
    position: usize,
) -> Result<Wording, Refused> {
    let Stored::Good(c) = read_stored(identity, packet)? else {
        return Ok(Wording::Unsure(
            "the question's stored content can't be read",
        ));
    };
    let opts = c.prompt_options();
    let labels: Vec<&str> = opts.iter().map(|o| o.label.as_str()).collect();
    Ok(
        match answer::put_as(record, call, position, &c.question_text(), &labels) {
            Some(true) => match answer::result_agrees(record, call, position) {
                Some(true) => Wording::Own,
                Some(false) => {
                    Wording::Unsure("the prompt's call and its result show different questions")
                }
                None => {
                    Wording::Unsure("the prompt's result can't be read in this machine's record")
                }
            },
            Some(false) => Wording::Other,
            None => Wording::Unsure("the prompt can't be read in this machine's record"),
        },
    )
}

/// Whether koto's `check` says by itself that the prompt put another text or
/// other options than the question's.
fn check_says_reworded(check: Option<&str>) -> bool {
    matches!(check, Some("question-text" | "options"))
}

/// Why a kept reply can't be relayed as the owner's word on its question.
struct Doubt {
    /// The refusal's `field`.
    field: &'static str,
    refusal: Failure,
    /// No record of the prompt was found. Then the answer holds nothing back,
    /// so it needs no mark, and the refusal says itself that it stays kept.
    gone: bool,
}

impl Doubt {
    fn new(field: &'static str, refusal: Failure) -> Self {
        Doubt {
            field,
            refusal,
            gone: false,
        }
    }
}

/// Why the reply `k` holds can't be relayed as the owner's word on its
/// question, or `None` when it can.
/// An earlier version kept a reply two questions share, one given to another
/// question and one to a prompt with other wording. koto's check says so in
/// some entries, and in the others an earlier check hides it, so only the
/// harness record clears a reply. The error is a koto that didn't give the
/// question's content, which says nothing about the reply.
fn not_its_own(k: &kept::Kept, h: &History) -> Result<Option<Doubt>, Refused> {
    let id = &k.identity;
    let from = "the prompt the kept answer came from";
    let done = "nothing was written, and the question is still open";
    let record =
        answer::account_home().and_then(|home| answer::record_path(&home, &k.harness_session));
    let shares = record
        .as_deref()
        .and_then(|p| answer::shares_text(p, &k.call, k.position));
    if shares == Some(true) {
        return Ok(Some(Doubt::new("same_text", same_text(id, from, done))));
    }
    if k.check.as_deref() == Some("identity")
        || record
            .as_deref()
            .is_some_and(|p| for_another(p, id, (&h.raiser(), &h.id()), &k.call, k.position))
    {
        return Ok(Some(Doubt::new(
            "other_question",
            other_question(id, from, done),
        )));
    }
    let put = if check_says_reworded(k.check.as_deref()) {
        Wording::Other
    } else if let Some(p) = &record {
        wording(p, id, h.packet().as_deref(), &k.call, k.position)?
    } else {
        let f = Failure::refused(
            "unsure_reply",
            format!("the record of the prompt the kept answer came from is no longer on this machine, so the answer can't be checked against the text and options of {id} and isn't relayed. The answer isn't lost: it stays kept, and the question will be asked again; {done}. Put it to the owner again with /shirabe:pending."),
        );
        return Ok(Some(Doubt {
            field: "unsure_reply",
            refusal: f.with("identity", json!(id)),
            gone: true,
        }));
    };
    let (field, why) = match put {
        Wording::Own => return Ok(None),
        Wording::Other => (
            "other_wording",
            format!("{from} put another text or other options than {id} has, so the reply can't be taken as an answer to it"),
        ),
        Wording::Unsure(what) => (
            "unsure_reply",
            format!("{what}, so it can't be told whether {from} put {id} with its own text and options"),
        ),
    };
    let f = Failure::refused(
        field,
        format!("{why}; {done}. Put it to the owner again with /shirabe:pending."),
    );
    Ok(Some(Doubt::new(field, f.with("identity", json!(id)))))
}

/// `answer --relayed`: close a question with the owner's kept answer, as koto's
/// settle-on-intent written by the root of its tree. Needs no person in the
/// turn: the owner already answered, in a prompt this machine kept.
fn answer_relayed(a: &AnswerArgs, kept_not_read: &mut Vec<Value>) -> Result<Value, Failure> {
    koto::check_version()?;
    check_identity(&a.identity)?;
    let in_ = a.in_.as_deref().unwrap_or("");
    check_name("in", "--in", in_)?;
    let Some(k) = kept::get(&a.identity) else {
        return Err(Failure::refused(
            "kept",
            format!("no answer of the owner's to {} is kept on this machine, so there is nothing to relay; nothing was written", a.identity),
        )
        .with("identity", json!(a.identity)));
    };
    let h = History::read(&a.identity)?;
    let raiser = h.raiser();
    let root = tree_root(&raiser)?;
    if in_ != root {
        return Err(Failure::refused(
            "in",
            format!("a kept answer closes {} only when the root of its tree records it, and that is {root}, not {in_}; nothing was written. Run: {}", a.identity, relay_command(&a.identity, &root)),
        )
        .with("identity", json!(a.identity))
        .with("root", json!(root))
        .with("relay_command", json!(relay_command(&a.identity, &root))));
    }
    // `--in` alone proves nothing: koto records the writer as the session it
    // names. The caller's own harness session has to hold the root.
    match session::caller_holds(&root)? {
        Some(true) => {}
        held => {
            let why = if held.is_none() {
                "no harness session (CLAUDE_CODE_SESSION_ID) says which session is calling"
            } else {
                "this harness session doesn't drive it"
            };
            return Err(Failure::refused(
                "in",
                format!("a kept answer closes {} only when the root of its tree, {root}, records it, and {why}; nothing was written. Run the relay from the session that drives {root}: {}", a.identity, relay_command(&a.identity, &root)),
            )
            .with("identity", json!(a.identity))
            .with("root", json!(root))
            .with("relay_command", json!(relay_command(&a.identity, &root))));
        }
    }
    relay_kept(&a.identity, in_, &k, &h, kept_not_read)
}

/// Close `identity` with the owner's kept answer `k`, recorded by `in_`, the
/// root of its tree, which the caller has checked that this harness session
/// holds. The one place a kept answer closes a question.
fn relay_kept(
    identity: &str,
    in_: &str,
    k: &kept::Kept,
    h: &History,
    kept_not_read: &mut Vec<Value>,
) -> Result<Value, Failure> {
    // An earlier version kept a prompt that got no reply, and a reply that is
    // or may be to something else: neither is the owner's word on this one.
    let nothing_to_relay = || {
        closed(
            identity,
            h,
            "there is nothing to relay, and nothing was written",
        )
    };
    let source = k.reply().map(|_| kept::source(k));
    match source {
        Some(kept::Source::NotShown(_)) if !h.open() => return Err(nothing_to_relay()),
        Some(kept::Source::NotShown(lacks)) => {
            kept_not_read.push(kept::unread_entry(identity, lacks));
            if let Some(why) = lacks {
                let mut f = Failure::refused(
                    "card",
                    format!("the answer kept for {} isn't relayed: {}. It stays kept, nothing was written, and the question is still open: put it to the owner again with /shirabe:pending.", identity, why.words()),
                )
                .with("identity", json!(identity));
                f.check = Some(why.check().to_string());
                return Err(f);
            }
            // With no record to compare with, `not_its_own` refuses it.
        }
        Some(kept::Source::Answer) | None => {}
    }
    let doubt = match k.reply().map(|_| not_its_own(k, h)).transpose() {
        Ok(d) => d.flatten(),
        Err(_) if !h.open() => return Err(nothing_to_relay()),
        // Not a doubt about the reply, so the question isn't given back.
        Err(r) => {
            let mut f = Failure::from(r);
            f.message = format!("{}. So the prompt the kept answer came from can't be compared with {}; nothing was written, the answer stays kept and the question is still open. Run the same command again once koto gives the question's content.", f.message, identity);
            return Err(f.with("identity", json!(identity)));
        }
    };
    // `not_its_own` reads the record again. One that came back since then is
    // for the next run to judge.
    let doubt = doubt.or_else(|| {
        matches!(source, Some(kept::Source::NotShown(_))).then(|| {
            let f = Failure::refused(
                "unsure_reply",
                format!("the record of the prompt the answer kept for {} came from couldn't be read, so it isn't relayed; nothing was written, and the question is still open. Run the same command again, or put the question to the owner with /shirabe:pending.", identity),
            );
            Doubt::new("unsure_reply", f.with("identity", json!(identity)))
        })
    });
    let reply = k.reply().filter(|_| doubt.is_none());
    let Some(reply) = reply else {
        if !h.open() {
            return Err(nothing_to_relay());
        }
        if let Some(mut d) = doubt {
            // One whose record can't be read blocks nothing without the mark,
            // and counts again once the record can be read.
            d.refusal.message.push_str(match source {
                _ if d.gone => "",
                Some(kept::Source::Answer) => put_back(k, d.field),
                _ => " The answer stays kept.",
            });
            return Err(d.refusal);
        }
        return Err(Failure::refused(
            "reply",
            format!("what is kept for {} holds no reply of the owner's, so there is no answer to relay; nothing was written and the question is still open. Ask the owner again with /shirabe:pending.", identity),
        )
        .with("identity", json!(identity))
        .with("kept", k.to_json()));
    };
    let words = k.words(reply);
    let link = format!("prompt:{}", k.prompt());
    // The mark needs the kept reply to match the prompt's record.
    let shown = answer::account_home()
        .and_then(|home| answer::record_path(&home, &k.harness_session))
        .and_then(|p| answer::reply_text(&p, &k.call, k.position));
    let picked = shown.as_deref() == Some(reply);
    // The kept answer goes only once koto counts the close.
    let mut out = lifecycle::settle_on_intent(identity, in_, Some(&words), Some(&link), picked)
        .map_err(|mut f| {
            if f.code == "not_counted" {
                let note = put_back(k, "not_counted");
                f.message = format!("{} The answer stays kept.{note}", f.message);
            }
            f
        })?;
    kept::remove(identity);
    out["relayed"] = json!(true);
    Ok(out)
}

/// Why a reply isn't kept when its prompt put other wording than the question.
const REWORDED: &str =
    "The prompt put another text or other options than the question has at that place";

/// Mark `k` as given back to the owner for `why`, so `render` and `answer`
/// take the question again. Returns what to add to the message when the mark
/// couldn't be written, else nothing.
fn put_back(k: &kept::Kept, why: &str) -> &'static str {
    let marked = kept::Kept {
        ask_again: Some(why.to_string()),
        ..k.clone()
    };
    if kept::keep(&marked) {
        ""
    } else {
        " The kept answer's file couldn't be updated, so until it can be this machine still refuses to ask the question again."
    }
}

/// What to do after koto refuses a typed reply because the message the
/// owner replied to didn't put the question (`named`) or the option picked
/// (`offered`) to them: ask again, in one message naming both.
fn reask_hint(check: &str, identity: &str) -> Option<String> {
    let what = match check {
        "named" => "didn't name the question",
        "offered" => "didn't name the option picked",
        _ => return None,
    };
    Some(format!(
        "The message the owner replied to {what}: ask them again in one message naming {identity}'s `#` header and each option's label word for word, then record their reply to that message."
    ))
}

/// What to do after koto refuses a typed reply because this session asked the
/// question. A typed reply has no prompt to quote, so it closes nothing; a
/// pick in the prompt does.
fn typed_here_hint(identity: &str) -> String {
    format!("This session asked {identity}, and koto takes no typed reply to it here. Put it to the owner in the question prompt here, with /shirabe:pending, and record what they pick: that pick is taken in this session.")
}

/// Where the owner picked the answer koto refused.
struct Pick<'a> {
    raiser: &'a str,
    id: &'a str,
    sid: &'a str,
    call: &'a str,
    position: usize,
    packet: Option<&'a str>,
}

/// The owner's pick as an answer to keep, or why it can't be one: the prompt
/// showed no reply, another question, or other wording than this one has.
///
/// The header is compared here too, since koto's `identity` check comes only
/// after the time and others, and so are the text and options ([`wording`]),
/// whichever check koto stopped at. With nothing to compare, nothing is kept.
fn keepable(identity: &str, r: &Refused, p: &Pick) -> Result<kept::Kept, String> {
    let record = session::answer_record();
    let others = r.check.as_deref() == Some("identity")
        || record
            .as_deref()
            .is_some_and(|f| for_another(f, identity, (p.raiser, p.id), p.call, p.position));
    if others {
        return Err("The prompt didn't carry this question's header at that place".to_string());
    }
    let read = record.as_deref().and_then(|f| {
        let reply = answer::reply_text(f, p.call, p.position)?;
        (!reply.trim().is_empty()).then_some((f, reply))
    });
    let Some((shown, reply)) = read else {
        return Err(format!(
            "No reply to {identity} could be read in the prompt"
        ));
    };
    if check_says_reworded(r.check.as_deref()) {
        return Err(REWORDED.to_string());
    }
    match wording(shown, identity, p.packet, p.call, p.position) {
        Ok(Wording::Own) => {}
        Ok(Wording::Other) => return Err(REWORDED.to_string()),
        Ok(Wording::Unsure(what)) => return Err(format!("It can't be told whether the prompt put the question with its own text and options, since {what}")),
        Err(e) => return Err(format!("It can't be told whether the prompt put the question with its own text and options, since koto didn't give its content ({})", e.error)),
    }
    Ok(kept::Kept {
        identity: identity.to_string(),
        harness_session: p.sid.to_string(),
        call: p.call.to_string(),
        position: p.position,
        reply: Some(reply),
        kept_at: kept::now_rfc3339(),
        check: r.check.clone(),
        message: r.error.clone(),
        ask_again: None,
    })
}

/// The refusal of a pick that can't be kept, for `why`.
fn nothing_kept(a: &AnswerArgs, mut f: Failure, why: &str) -> Failure {
    f.message = format!("{}. {why}, so nothing is kept for {} and it is still open: put it to the owner again with /shirabe:pending.", f.message.trim_end_matches('.'), a.identity);
    if a.position.is_some() {
        f.message.push_str(" If the owner answered it at another place in that prompt, run `answer` again without --call and --position: it finds the place itself.");
    }
    naming_kept_before(f, &a.identity).cause_kind(CauseKind::Refused)
}

/// koto refused the owner's pick over the session it was given in: the pick is
/// kept, and the question is closed on it at once when koto's refusal is the
/// old one ([`Refused::asked_here`]) and this harness session holds the root
/// of the question's tree. That is `answer --relayed` in the same command: the
/// owner's word as this session relays it, never a checked answer.
///
/// Every doubt keeps the pick and closes nothing: a refusal of another shape,
/// a root this session doesn't hold, or one that can't be read.
fn answered_here(
    a: &AnswerArgs,
    r: &Refused,
    k: &kept::Kept,
    raiser: &str,
) -> Result<Value, Failure> {
    let id = &a.identity;
    let mut f = Failure::koto(r).with("identity", json!(id));
    if !kept::keep(k) {
        f.message = format!("{}. Keeping the owner's answer on this machine failed too, so it is not kept and {id} is still open: put it to the owner again with /shirabe:pending.", f.message.trim_end_matches('.'));
        return Err(f);
    }
    f = f.with("kept", k.to_json());
    let stays = |mut f: Failure, why: String| {
        f.message = format!("{}. The owner's answer is kept on this machine and the question is not put to them again. {id} is still open: {why}", f.message.trim_end_matches('.'));
        Err(f)
    };
    let root = match tree_root(raiser) {
        Ok(root) => root,
        Err(e) => {
            return stays(f, format!("the root of its tree, which closes it, couldn't be read ({}). `shirabe question pending` lists it under `kept` with the command that closes it once koto can say.", e.message))
        }
    };
    let line = relay_command(id, &root);
    f = f.with("root", json!(root));
    if !r.asked_here() {
        let why = if r.names_the_asker() {
            "koto's refusal has a field shirabe doesn't know, or lacks one it knows"
        } else {
            "koto didn't say that this session asked"
        };
        return stays(
            f,
            format!("{why}, so nothing closes it now. Report koto's refusal; `shirabe question pending` lists the kept answer."),
        );
    }
    let held = session::caller_holds(&root);
    if !matches!(held, Ok(Some(true))) {
        // Only koto's list tells whether the root is on this machine: it
        // gives no id for a session held elsewhere.
        let why = match (&held, koto::session_ids()) {
            (Err(e), _) => format!("whether this session holds the root of its tree, {root}, couldn't be read ({}). The session that holds it closes it with `{line}`.", e.message),
            (_, Ok(l)) if !l.iter().any(|(name, _)| *name == root) => {
                return stays(f, format!("the root of its tree, {root}, isn't on this machine, and only that session can close it."));
            }
            (_, Err(e)) => format!("the root of its tree, {root}, closes it, and whether that session is on this machine couldn't be read ({}). There, it runs `{line}`.", e.error),
            (_, Ok(_)) => format!("the root of its tree, {root}, closes it with `{line}`."),
        };
        return stays(f.with("relay_command", json!(line)), why);
    }
    let done = History::read(id)
        .map_err(Failure::from)
        .and_then(|h| relay_kept(id, &root, k, &h, &mut Vec::new()));
    match done {
        Ok(mut out) => {
            out["prompt"] = json!(k.prompt());
            out["text"] = json!(k.reply);
            out["note"] = json!("koto takes no answer in the session that asked, so the question is closed on the owner's word as this session relays it. That isn't a checked answer.");
            Ok(out)
        }
        Err(mut e) => {
            // A close koto didn't count gives the question back to the owner,
            // so there is nothing to run again.
            let now = kept::get(id).unwrap_or_else(|| k.clone());
            if now.ask_again.is_none() {
                e.message = format!("{}. The owner's answer is kept on this machine; `{line}` closes the question with it, or says that it's closed already.", e.message.trim_end_matches('.'));
                e = e.with("relay_command", json!(line));
            }
            Err(e
                .with("identity", json!(id))
                .with("root", json!(root))
                .with("kept", now.to_json()))
        }
    }
}

/// koto refused the owner's answer because the asking session runs in another
/// koto home, or because it couldn't tell where that session runs. Nothing
/// was recorded, so `next` tells the owner that and what to do.
///
/// The answer is named in this error and nowhere else: nothing is kept, and
/// nothing is run again here. A caller that wants a second try after a
/// reason that may pass runs `retry_command` itself.
fn place_refused(a: &AnswerArgs, r: &Refused, known: &AnswerKnown) -> Failure {
    let choice = owners_choice(a, known, known.call.as_ref());
    let open = if a.typed {
        "The reply isn't recorded, and the question is still open."
    } else {
        "The answer isn't recorded and the question is still open."
    };
    let told = match choice.get("chosen").and_then(Value::as_str) {
        Some(pick) if !a.typed => format!("{open} You picked: {pick}."),
        _ => open.to_string(),
    };
    let mut f = Failure::koto(r);
    f.message = format!("{}. {open}", f.message.trim_end_matches('.'));
    f = f.with("session", json!(r.session));
    if r.code == SESSION_ELSEWHERE {
        let machine = r.machine.as_deref().filter(|m| !m.trim().is_empty());
        let machine = machine.map(untrusted::name);
        let place = match &machine {
            Some(m) => format!("on machine '{m}', where the asking session runs."),
            None => "on the machine where the asking session runs; koto doesn't know its name."
                .to_string(),
        };
        f.extra.extend(choice);
        return f
            .with("machine", json!(machine))
            .with("next", json!(format!("{told} Give that answer {place}")))
            .cause_kind(CauseKind::Refused);
    }
    let passing = r.reason.as_deref().filter(|w| PLACE_MAY_PASS.contains(w));
    f = f.with("reason", json!(r.reason));
    let Some(reason) = passing else {
        f.extra.extend(choice);
        return f
            .with("next", json!(format!("{told} koto says: {}", r.error)))
            .cause_kind(CauseKind::Refused);
    };
    let turn = known.typed.as_ref().map(|t| t.0.as_str());
    let through = a.unrelated_through.as_deref();
    let limit = koto::call_timeout();
    let (retry, _, whole) = answer_retry(a, known.call.as_ref(), turn, through, limit, None);
    let line: Vec<String> = retry.iter().map(|w| shell_word(w)).collect();
    let line = line.join(" ");
    f.extra.extend(choice);
    f = f
        .with(
            "next",
            json!(format!("{told} koto couldn't tell where the asking session runs ({reason}). Run this command once more in this turn: {line}. Allow it {whole} seconds.")),
        )
        .with("identity", json!(a.identity))
        .with("retry", json!(retry))
        .with("retry_command", json!(line))
        .with("retry_from", json!("harness_session"))
        .with(
            "harness_session",
            json!(std::env::var("CLAUDE_CODE_SESSION_ID").unwrap_or_default()),
        );
    // A typed reply can be recorded only in the turn it was given in, so its
    // refusal never says that a later run may record it.
    if a.typed {
        f
    } else {
        f.cause_kind(CauseKind::Unread)
    }
}

fn answer_write(a: &AnswerArgs, r: AnswerReady) -> Result<Value, Failure> {
    let AnswerReady {
        raiser,
        id,
        sid,
        call,
        position,
        resolved,
        redirected,
        typed,
        since,
        not_read,
        packet,
        earlier: _, // the caller's, for whatever comes back from here
    } = r;
    let in_arg = format!("--in={}", resolved.name);
    let by_arg = format!("--by=person:{OWNER}");
    let later_key = late::key(&raiser, &id, &call, position);
    let (pointer, evidence) = match &typed {
        Some(t) => {
            let pointer = format!("{sid}/{}", t.turn);
            let mut args = vec![
                format!("--typed={pointer}"),
                format!("--digest={}", typed_digest(&t.text)),
            ];
            // The owner's words go to koto on its standard input, never in
            // the process list.
            match &a.option {
                Some(o) => args.push(format!("--option={o}")),
                None => args.push("--words-file=-".to_string()),
            }
            (pointer, args)
        }
        None => {
            let pointer = format!("{sid}/{call}/{position}");
            let mut args = vec![format!("--prompt={pointer}")];
            // Only the later messages' ids: their words never go on a
            // command line.
            if !since.is_empty() {
                args.push(format!("--reason={}", late::reason(&since, &later_key)));
            }
            (pointer, args)
        }
    };
    let mut args: Vec<&str> = vec!["decisions", "answer", &in_arg, &by_arg];
    args.extend(evidence.iter().map(String::as_str));
    args.extend(["--", &raiser, &id]);
    let words = typed
        .as_ref()
        .filter(|_| a.option.is_none())
        .map(|t| t.text.as_bytes());
    let rec = koto::run_input(&args, words);
    let pick = Pick {
        raiser: &raiser,
        id: &id,
        sid: &sid,
        call: &call,
        position,
        packet: packet.as_deref(),
    };
    if let Err(r) = &rec {
        // Before every other refusal: nothing below may keep this answer.
        if r.code == SESSION_ELSEWHERE || r.code == SESSION_PLACE_UNREAD {
            let known = AnswerKnown {
                call: typed.is_none().then(|| (call.clone(), position)),
                typed: typed.as_ref().map(|t| (t.turn.clone(), t.at)),
                ..AnswerKnown::default()
            };
            return Err(discarded(place_refused(a, r, &known), &resolved));
        }
        // Told from the code and field koto printed and the session resolved
        // here, never from koto's sentence. A koto that takes the answer here
        // (tsukumogami/koto#1282) doesn't refuse it, and this isn't reached.
        let here = r.names_the_asker() && resolved.name == raiser;
        if here && typed.is_some() {
            let hint = typed_here_hint(&a.identity);
            let mut f = Failure::koto(r);
            f.message = format!(
                "{}. The owner's typed reply was not recorded and {} is still open. {hint}",
                f.message.trim_end_matches('.'),
                a.identity
            );
            return Err(discarded(f.with("next", json!(hint)), &resolved));
        }
        if typed.is_none() && (here || r.code == AGENT_SESSION_UNKNOWN) {
            let mut out = keepable(&a.identity, r, &pick)
                .map_err(|why| nothing_kept(a, Failure::koto(r), &why))
                .and_then(|k| answered_here(a, r, &k, &raiser))
                .map_err(|f| discarded(f, &resolved))?;
            if !not_read.is_empty() {
                out["not_read"] = json!(not_read);
            }
            if !since.is_empty() {
                out["typed_since_kept"] =
                    late::keep(&resolved.name, &later_key, &a.identity, &since);
            }
            return Ok(out);
        }
    }
    let rec = match rec {
        Ok(r) => r,
        // Whether a stopped write landed isn't known, so nothing here says
        // the answer wasn't recorded.
        Err(r) if r.timed_out() => {
            let mut f = discarded(Failure::koto(&r), &resolved);
            f.message.push_str(if a.typed {
                ". An answer can be recorded only in the turn it was given in, so do this before the turn ends"
            } else {
                ". A later turn records the pick only when koto reports no part of the question's records that it couldn't read, so do this before the turn ends"
            });
            return Err(f);
        }
        Err(r) if typed.is_some() => {
            // koto read the turn from the record and refused it: nothing was
            // written, and nothing is kept, since a typed reply is in the
            // record for the owner to give again.
            let mut f = Failure::koto(&r);
            f.message = format!(
                "{} The owner's typed reply was not recorded and {} is still open.",
                f.message, a.identity
            );
            if let Some(hint) = r.check.as_deref().and_then(|c| reask_hint(c, &a.identity)) {
                f.message = format!("{} {hint}", f.message);
                f = f.with("next", json!(hint));
            }
            return Err(discarded(f, &resolved));
        }
        Err(r) => {
            let mut f = Failure::koto(&r);
            // koto's prompt check reads the same record and pointer every
            // time, so a pick it refused would be refused again: keep it,
            // so the owner is never asked again, for the root of the tree to
            // close with `answer --relayed`. Three checks are not about the
            // pick: a pointer an earlier answer already cites is no pick to
            // keep, and the `record` and `call` checks fail on which
            // session's record koto can read, so the same pick can still
            // record from the session the owner answered in. What else keeps
            // nothing is [`keepable`]'s.
            let kept_check = !matches!(
                r.check.as_deref(),
                Some("call-position-reused") | Some("record") | Some("call")
            );
            if r.code == "prompt_unverified" && kept_check {
                let k = match keepable(&a.identity, &r, &pick) {
                    Ok(k) => k,
                    Err(why) => return Err(discarded(nothing_kept(a, f, &why), &resolved)),
                };
                if kept::keep(&k) {
                    f.message = format!("{} The owner's answer is kept on this machine and the question is not put to them again; the root of its tree closes it with `shirabe question answer {} --relayed --in <root>`.", f.message, a.identity);
                    f = f.with("kept", k.to_json());
                    if let Ok(root) = tree_root(&raiser) {
                        f = f
                            .with("root", json!(root))
                            .with("relay_command", json!(relay_command(&a.identity, &root)));
                    }
                    return Err(discarded(f, &resolved));
                }
                f.message = format!(
                    "{} Keeping the owner's answer on this machine failed too, so it is not kept.",
                    f.message
                );
            }
            if r.check.as_deref() == Some("record") || r.check.as_deref() == Some("call") {
                f.message = format!("{} The owner's answer cannot be verified from this session, and {} is still open. {RELAYED}", f.message, a.identity);
            }
            // The person gave no answer, so there is none to keep.
            if r.code == "prompt_unanswered" {
                f.message.push_str(&format!(" Nothing was recorded or kept for {}, and it is still open: put it to the owner again with /shirabe:pending.", a.identity));
                f = f.cause_kind(CauseKind::Refused);
            }
            if r.code == "prompt_unverified" && r.check.as_deref() == Some("call-position-reused") {
                f = f.cause_kind(CauseKind::Refused);
            }
            return Err(discarded(f, &resolved));
        }
    };
    let entry = rec
        .get("id")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    let session = rec
        .get("session")
        .and_then(Value::as_str)
        .unwrap_or(&resolved.name)
        .to_string();
    // The pick is stored first, since it is what matters; the words are for
    // checking the judgement afterwards, and losing them fails nothing.
    let kept = (!since.is_empty()).then(|| late::keep(&session, &later_key, &a.identity, &since));
    let with_kept = |mut f: Failure| {
        if !not_read.is_empty() {
            f = f.with("not_read", json!(not_read));
        }
        match &kept {
            Some(k) => f.with("typed_since_kept", k.clone()),
            None => f,
        }
    };
    // From here koto holds the answer. A failed read-back is not a refusal:
    // it exits 7 with the entry, so the caller does not answer again and run
    // into koto's call-position-reused check.
    let shown = match koto::run(&["decisions", "show", "--", &session, &entry]) {
        Ok(s) => s,
        Err(r) => {
            // What stopped, without the advice on running the command again.
            let why = r.stopped.as_ref().unwrap_or(&r.error);
            return Err(with_kept(Failure::new(
                EXIT_UNCONFIRMED,
                "answer_unconfirmed",
                format!("koto recorded the owner's answer as entry {session}:{entry}, but reading it back failed ({}: {why}); do not answer again: read it with `koto decisions show {session} {entry}`", r.code),
            )
            .with("identity", json!(a.identity))
            .with("entry", json!(format!("{session}:{entry}")))
            .with("prompt", json!(pointer))));
        }
    };
    // This command records a pick or typed words itself, never an app's answer,
    // so `program` here would mean something else was recorded.
    let reading = reading_of(&shown);
    if reading.as_str() != Some("verified") {
        let reads_as = match &reading {
            Value::String(s) => s.clone(),
            Value::Null => "no reading at all".to_string(),
            other => other.to_string(),
        };
        return Err(with_kept(Failure::unpresentable(
            "not_verified",
            format!("koto recorded the entry {session}:{entry}, but it does not read as verified here: koto reads it as {reads_as}, so it carries no authority of the owner in this session"),
        )
        .with("reading", reading)
        .with("entry", json!(format!("{session}:{entry}")))));
    }
    // The question is answered: one kept from an earlier prompt is spent.
    kept::remove(&a.identity);
    let out = json!({
        "v": 1,
        "identity": a.identity,
        "session": session,
        "id": entry,
        "prompt": pointer,
        "reading": reading,
        "text": shown.pointer("/decision/text").or_else(|| shown.pointer("/decision/subject/text")).cloned().unwrap_or(Value::Null),
    });
    let mut out = annotate(out, &resolved);
    if redirected {
        out["redirected_from"] = json!(raiser);
    }
    if !not_read.is_empty() {
        out["not_read"] = json!(not_read);
    }
    if let Some(k) = kept {
        out["typed_since_kept"] = k;
    }
    if typed.is_some() {
        out["prompt"] = Value::Null;
        out["typed"] = json!(pointer);
    }
    Ok(out)
}

/// The digest koto checks a typed turn's text against: `sha256:` and the
/// hex SHA-256 of the text as the record holds it.
fn typed_digest(text: &str) -> String {
    use sha2::{Digest, Sha256};
    let d = Sha256::digest(text.as_bytes());
    let hex: String = d.iter().map(|b| format!("{b:02x}")).collect();
    format!("sha256:{hex}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn epoch_of_a_koto_time() {
        assert_eq!(epoch_seconds("1970-01-01T00:00:00Z"), Some(0));
        assert_eq!(epoch_seconds("2026-11-27T09:33:58.639Z"), Some(1795772038));
    }

    #[test]
    fn mixed_precision_times_order_by_instant() {
        // As strings, ".5Z" sorts after ".123456Z" and "Z" after both; as
        // instants the whole second comes first and .123456 before .5.
        let whole = epoch_order("2026-11-27T09:00:00Z");
        let micro = epoch_order("2026-11-27T09:00:00.123456Z");
        let tenth = epoch_order("2026-11-27T09:00:00.5Z");
        let milli = epoch_order("2026-11-27T09:00:00.500Z");
        assert!(whole < micro && micro < tenth);
        assert_eq!(tenth, milli);
        assert!(epoch_order("2026-11-27T08:59:59.999999999Z") < whole);
        for bad in [
            "2026-11-27T09:00:00.Z",
            "2026-11-27T09:00:00.1234567890Z",
            "x",
        ] {
            assert_eq!(epoch_order(bad), i128::MAX, "{bad}");
        }
    }

    #[test]
    fn session_names_are_koto_shaped() {
        for ok in ["manager", "a1", "task_x-1.2", "A"] {
            assert!(check_name("in", "--in", ok).is_ok(), "{ok}");
        }
        for bad in ["--help", "-x", "", "a b", "a/b", ".a", "_a", "a\n"] {
            assert_eq!(
                check_name("in", "--in", bad).unwrap_err().exit,
                EXIT_REFUSED,
                "{bad:?}"
            );
        }
    }

    #[test]
    fn recipients() {
        assert!(parse_recipient("session:manager").is_ok());
        assert!(parse_recipient("anchor:a1").is_ok());
        assert!(parse_recipient("person:owner").is_ok());
        for bad in [
            "coord",
            "session:",
            "session:-x",
            "robot:x",
            "person:someone-else",
        ] {
            assert_eq!(
                parse_recipient(bad).unwrap_err().field.as_deref(),
                Some("to"),
                "{bad}"
            );
        }
    }

    /// Each limit koto's reads share, at the default and at 30 seconds a call:
    /// the guide's table. That each is used scaled is `koto::Shared`'s to hold.
    #[test]
    fn every_shared_limit_grows_with_one_calls() {
        for (name, limit, default, at_30) in [
            ("answer, settle, render --person", &READ_BUDGET, 20, 60),
            ("answer --call-timeout", &RETRY_READ_BUDGET, 110, 330),
            ("pending", &LISTING_BUDGET, 20, 60),
            ("the dispatcher walk", &WALK_BUDGET, 10, 30),
            ("recheck", &ASKS_BUDGET, 10, 30),
            ("the about notes", &about::REFERENCE_BUDGET, 8, 24),
            ("ruling", &ruling::LOG_WAIT, 20, 60),
        ] {
            let at = |call| limit.at(Duration::from_secs(call)).as_secs();
            assert_eq!((at(10), at(30)), (default, at_30), "{name}");
            assert_eq!(limit.now().as_secs(), default, "{name}");
        }
        assert_eq!(about::note_budget(), Duration::from_secs(10));
    }

    #[test]
    fn a_combined_reads_retry_is_longer_until_the_flag_can_give_no_more() {
        let of = |had| ReadTime::longer(Duration::from_secs(had));
        assert_eq!(of(80).retry, 320);
        assert_eq!(of(320).retry, 540);
        assert_eq!(of(540).retry, 540);
        // Set by the variable, past what the flag takes: a retry that long
        // would outlast ten minutes.
        assert_eq!(of(900).retry, 540);
        assert!(of(80).advice().contains("320 seconds instead of 80"));
        assert!(of(900).advice().contains("only if koto is quicker"));
    }

    #[test]
    fn an_answers_retry_ends_inside_ten_minutes_whatever_it_carries() {
        let secs = Duration::from_secs;
        let retry = |now, call, given| answer_retry_secs(secs(now), secs(call), given, false);
        // After a default run, by which read stopped.
        assert_eq!(retry(10, 30, None), (80, 500));
        assert_eq!(retry(10, 10, Some(320)), (320, 460));
        for now in 1..=10 {
            // Another read stopped, then the combined one with the limit
            // carried, each beside the longest combined read.
            for call in [now * 3, now] {
                // Storing the later words after the write takes no more.
                for through in [false, true] {
                    let (read, whole) =
                        answer_retry_secs(secs(now), secs(call), Some(540), through);
                    assert!(whole <= RETRY_MAX_SECS, "{now} {call}: {whole}");
                    assert!(read > 80, "{now} {call}: {read}");
                }
            }
        }
        // At nine the retry can't carry all 540, and the message names what
        // it does carry.
        let (read, _) = retry(9, 9, Some(540));
        assert_eq!(read, 464);
        let of = |had| ReadTime { had, retry: read }.advice();
        assert!(of(140).contains("464 seconds instead of 140"));
        assert!(of(530).contains("only if koto is quicker"));
    }

    #[test]
    fn states() {
        assert!(state_ok("implement:1"));
        assert!(!state_ok("implement:0"));
        assert!(!state_ok("implement:01"));
        assert!(!state_ok("implement"));
    }
}
