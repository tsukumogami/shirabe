//! Kept answers: an owner's pick that koto refused to record, kept on this
//! machine so the owner is never asked the same question again.
//!
//! When koto refuses an owner's answer as `prompt_unverified`, nothing is
//! recorded against the question and it stays open. koto's check of a prompt
//! reads the same record and the same pointer every time, so the same answer
//! handed in again is refused again: the pick can't be re-recorded. Before,
//! it was dropped, and the next `/shirabe:pending` put the question to the
//! owner a second time. Now `answer` keeps the pick here, `pending` and
//! `render --person` list the question as kept and never prompt it, and the
//! root of the question's tree closes it with `answer --relayed`, which
//! records koto's `settle-on-intent` quoting the kept words and the prompt
//! they came from.
//!
//! Only a reply to the question itself is kept. A question that got none in
//! the prompt stays open, and so do two with the same text in one prompt, whose
//! reply can't be told apart, and one whose pick came from another question's
//! prompt. An earlier version kept all three: an entry with no reply blocks
//! nothing, and one with a shared reply or another question's is given back
//! when it is relayed.
//!
//! A relay can end without closing the question: koto stores the settle but
//! doesn't count it, or the reply is, or may be, another question's. The
//! question is then theirs to answer again, so the file stays with `ask_again`
//! saying why, and [`blocking`] no longer finds it.
//!
//! An earlier version also kept the text of a prompt that was denied, left
//! unanswered or answered by a program. So a kept answer counts only after its
//! prompt is read again ([`source`]): one the record shows wasn't answered is
//! removed, and one whose record can't be read, or doesn't show whether it was
//! answered, stays as it is, blocks nothing and isn't relayed.
//!
//! One file per question, named by its identity, under
//! `$XDG_STATE_HOME/shirabe/kept-answers/` (else
//! `$HOME/.local/state/shirabe/kept-answers/`): per user, on this machine,
//! never synced. The directory is mode 0700 and each file 0600, written
//! whole through a temporary file and a rename. A file that isn't a regular
//! file of the user's own, or doesn't parse, is passed over as if absent.

use std::fs;
use std::io::Write;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::PathBuf;

use serde_json::{json, Value};

use crate::question_guard;

use super::answer::{self, Card, NoAnswer};
use super::check_identity;

/// The store directory, created on first write.
fn dir() -> Option<PathBuf> {
    state_dir("kept-answers")
}

/// A per-user directory of shirabe's machine-local state,
/// `$XDG_STATE_HOME/shirabe/<sub>` (else `$HOME/.local/state/shirabe/<sub>`).
/// Shared with the need checks' stamps ([`super::needcheck`]).
pub(super) fn state_dir(sub: &str) -> Option<PathBuf> {
    let base = match std::env::var("XDG_STATE_HOME") {
        Ok(s) if !s.is_empty() && s.starts_with('/') => PathBuf::from(s),
        _ => {
            let home = std::env::var("HOME").ok().filter(|h| h.starts_with('/'))?;
            PathBuf::from(home).join(".local/state")
        }
    };
    Some(base.join("shirabe").join(sub))
}

/// The file for `identity`, `<raiser session id>+<decision id>.json`. The
/// identity is checked first, so no name outside the directory is formed.
fn file_for(identity: &str) -> Option<PathBuf> {
    check_identity(identity).ok()?;
    let (raiser, id) = identity.split_once('/')?;
    Some(dir()?.join(format!("{raiser}+{id}.json")))
}

/// The clock now, RFC 3339 UTC to the second.
pub fn now_rfc3339() -> String {
    shirabe::dashboard::time::Timestamp::now().to_rfc3339()
}

/// A kept answer.
#[derive(Debug, Clone, PartialEq)]
pub struct Kept {
    pub identity: String,
    /// The harness session the owner answered in.
    pub harness_session: String,
    pub call: String,
    pub position: usize,
    /// What the owner chose or typed, from the question tool's result. None
    /// only in an entry an earlier version kept.
    pub reply: Option<String>,
    /// When the answer was kept, RFC 3339 UTC.
    pub kept_at: String,
    /// koto's refusal: its check and message.
    pub check: Option<String>,
    pub message: String,
    /// Why the question is put to the owner again although this is kept: a
    /// relay koto didn't count (`not_counted`), or one whose reply isn't or may
    /// not be to this question as it was asked (`same_text`, `other_question`,
    /// `other_wording`, `unsure_reply`). None until a relay ended that way.
    pub ask_again: Option<String>,
}

impl Kept {
    /// The prompt pointer koto was handed, `<harness>/<call>/<position>`.
    pub fn prompt(&self) -> String {
        format!("{}/{}/{}", self.harness_session, self.call, self.position)
    }

    /// The owner's reply, when the entry holds one that isn't blank.
    pub fn reply(&self) -> Option<&str> {
        self.reply.as_deref().filter(|r| !r.trim().is_empty())
    }

    pub fn to_json(&self) -> Value {
        json!({
            "v": 1,
            "identity": self.identity,
            "harness_session": self.harness_session,
            "call": self.call,
            "position": self.position,
            "prompt": self.prompt(),
            "reply": self.reply,
            "kept_at": self.kept_at,
            "check": self.check,
            "message": self.message,
            "ask_again": self.ask_again,
        })
    }

    fn from_json(v: &Value) -> Option<Kept> {
        let s = |k: &str| v.get(k).and_then(Value::as_str).map(str::to_string);
        if v.get("v").and_then(Value::as_u64) != Some(1) {
            return None;
        }
        Some(Kept {
            identity: s("identity")?,
            harness_session: s("harness_session")?,
            call: s("call")?,
            position: usize::try_from(v.get("position")?.as_u64()?).ok()?,
            reply: s("reply"),
            kept_at: s("kept_at")?,
            check: s("check"),
            message: s("message").unwrap_or_default(),
            ask_again: s("ask_again"),
        })
    }
}

/// Keep `k`, replacing any answer kept for the same question. Returns false
/// when it couldn't be written; the caller says so rather than claim it.
pub fn keep(k: &Kept) -> bool {
    let (Some(d), Some(path)) = (dir(), file_for(&k.identity)) else {
        return false;
    };
    write_private(&d, &path, &k.to_json())
}

/// Write `v` whole to `path` in the private directory `d` (made 0700 on
/// first write), through a 0600 temporary file and a rename. False when it
/// couldn't be written.
pub(super) fn write_private(d: &std::path::Path, path: &std::path::Path, v: &Value) -> bool {
    if let Ok(m) = fs::symlink_metadata(d) {
        if !m.is_dir() {
            return false;
        }
    } else if fs::create_dir_all(d).is_err() {
        return false;
    }
    if fs::set_permissions(d, fs::Permissions::from_mode(0o700)).is_err() || !private_dir(d) {
        return false;
    }
    let mut rnd = [0u8; 6];
    if getrandom::getrandom(&mut rnd).is_err() {
        return false;
    }
    let hex: String = rnd.iter().map(|b| format!("{b:02x}")).collect();
    let tmp = d.join(format!(".tmp-{hex}"));
    let body = match serde_json::to_vec(v) {
        Ok(b) => b,
        Err(_) => return false,
    };
    let written = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&tmp)
        .and_then(|mut f| f.write_all(&body).and_then(|_| f.sync_all()));
    if written.is_err() || fs::rename(&tmp, path).is_err() {
        let _ = fs::remove_file(&tmp);
        return false;
    }
    true
}

/// Whether `d` is a real directory this user owns that no one else can
/// read or enter.
fn private_dir(d: &std::path::Path) -> bool {
    // SAFETY: getuid has no preconditions and cannot fail.
    let uid = unsafe { libc::getuid() };
    fs::symlink_metadata(d).is_ok_and(|m| m.is_dir() && m.uid() == uid && m.mode() & 0o077 == 0)
}

/// The answer kept for `identity`, if any.
pub fn get(identity: &str) -> Option<Kept> {
    let v = read_private(&file_for(identity)?)?;
    Kept::from_json(&v).filter(|k| k.identity == identity)
}

/// What the record of the session a kept answer came from says of its prompt.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Source {
    /// The person's answer, as far as the record tells.
    Answer,
    /// The record shows that the person didn't answer. The kept file is
    /// removed.
    NotAnAnswer(NoAnswer),
    /// The record doesn't show whether the person answered, so nothing backs
    /// the answer: `None` when the record is gone or can't be read, else what
    /// it lacks. The file stays, since it may be the only copy of the owner's
    /// words.
    NotRead(Option<NoAnswer>),
}

/// The output field that lists the kept answers whose record doesn't show
/// whether the person answered.
pub const NOT_READ: &str = "kept_not_read";

/// Read the prompt a kept answer came from, before the answer counts for
/// anything. This is the one place that decides it: [`blocking`] and the relay
/// both ask here. An earlier version kept the text of prompts nobody
/// answered, so one the record shows wasn't answered is removed
/// ([`NoAnswer::is_shown`]). A record that lacks the prompt or its result, as
/// one with a damaged line can, that doesn't say who answered, or that
/// contradicts itself, shows nothing of the kind and removes nothing.
pub fn source(k: &Kept) -> Source {
    let card = answer::account_home()
        .and_then(|home| answer::record_path(&home, &k.harness_session))
        .and_then(|p| answer::kept_card(&p, &k.call, k.position));
    let hosted = || {
        question_guard::names_session(
            question_guard::question_host().as_deref(),
            Some(&k.harness_session),
        )
    };
    match card {
        None => Source::NotRead(None),
        Some(Card::NoDecision) if hosted() => Source::NotRead(Some(NoAnswer::NoDecision)),
        Some(Card::Answered | Card::NoDecision) => Source::Answer,
        Some(Card::Not(why)) if why.is_shown() => {
            remove(&k.identity);
            Source::NotAnAnswer(why)
        }
        Some(Card::Not(why)) => Source::NotRead(Some(why)),
    }
}

/// The answer kept for `identity` when it keeps the question from being put
/// to the owner again: one that holds a reply, that no relay has given back
/// yet, and that its record shows is the person's ([`source`]). One whose
/// record doesn't show whether they answered blocks nothing and is added to
/// `not_read`.
pub fn blocking(identity: &str, not_read: &mut Vec<Value>) -> Option<Kept> {
    let k = get(identity).filter(|k| k.ask_again.is_none() && k.reply().is_some())?;
    match source(&k) {
        Source::Answer => Some(k),
        Source::NotAnAnswer(_) => None,
        Source::NotRead(lacks) => {
            not_read.push(unread_entry(identity, lacks));
            None
        }
    }
}

/// An entry of [`NOT_READ`], for a [`Source::NotRead`] whose record `lacks`
/// that.
pub fn unread_entry(identity: &str, lacks: Option<NoAnswer>) -> Value {
    let record = "the record of the prompt this kept answer came from";
    let why = match lacks {
        None => format!("{record} is no longer on this machine or can't be read"),
        Some(NoAnswer::NoResult) => format!("{record} can be read but doesn't show the prompt's result: it isn't there, or its line is damaged"),
        Some(NoAnswer::NoDecision) => format!("{record} can be read but doesn't say who answered, and that session's host shows prompts to a person"),
        Some(NoAnswer::Unattributed) => format!("{record} can be read but doesn't name the person, or a program, as who accepted the prompt"),
        Some(NoAnswer::Conflict) => format!("{record} can be read but holds several results for the prompt, which contradict each other on whether it was answered"),
        Some(_) => format!("{record} can be read but doesn't show the prompt itself: it isn't there, or its line is damaged"),
    };
    json!({
        "identity": identity,
        "why": format!("{why}, so the answer isn't used: it stays kept, and the question can be put to the owner again"),
    })
}

/// The JSON in `path`, when it is a regular file of this user's that no one
/// else can read, in a private directory; None otherwise.
pub(super) fn read_private(path: &std::path::Path) -> Option<Value> {
    if !private_dir(path.parent()?) {
        return None;
    }
    let m = fs::symlink_metadata(path).ok()?;
    // SAFETY: getuid has no preconditions and cannot fail.
    let uid = unsafe { libc::getuid() };
    if !m.is_file() || m.mode() & 0o077 != 0 || m.uid() != uid {
        return None;
    }
    serde_json::from_slice(&fs::read(path).ok()?).ok()
}

/// Remove the answer kept for `identity`, once the question is closed.
pub fn remove(identity: &str) {
    if let Some(path) = file_for(identity) {
        let _ = fs::remove_file(path);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_kept_answer_round_trips_through_json() {
        let k = Kept {
            identity: "sid-a/000000000002".into(),
            harness_session: "h1".into(),
            call: "toolu_1".into(),
            position: 2,
            reply: Some("Provided".into()),
            kept_at: "2026-12-14T10:00:00Z".into(),
            check: Some("content".into()),
            message: "refused".into(),
            ask_again: Some("not_counted".into()),
        };
        assert_eq!(Kept::from_json(&k.to_json()), Some(k.clone()));
        // A file an earlier version wrote has no such key.
        let mut old = k.to_json();
        old.as_object_mut().unwrap().remove("ask_again");
        assert_eq!(Kept::from_json(&old).unwrap().ask_again, None);
        assert_eq!(k.prompt(), "h1/toolu_1/2");
    }

    #[test]
    fn only_a_question_identity_names_a_file() {
        assert!(file_for("../x/000000000001").is_none());
        assert!(file_for("sid-a").is_none());
    }
}
