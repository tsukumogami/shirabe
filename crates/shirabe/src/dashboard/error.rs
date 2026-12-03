//! The errors a dashboard run can end in, and their documents.
//!
//! Every message is shirabe's own text. None carries a file's content, a
//! path, the home directory or the store root; the only text from outside
//! is the session or seat name the operator typed, in an `unknown_name`
//! message.

use super::model::{Document, ErrorDoc, ErrorKind, SchemaRevision, SchemaVersion};
use super::schema::{EnvelopeVisibility, ErrorCode};
use super::time::Timestamp;
use crate::koto_store::MissingRead;

/// The fixed message of every usage error. It never repeats an argument,
/// not even a flag the command takes, so a document can't echo a typed name.
pub const USAGE_MESSAGE: &str =
    "usage error: the command line isn't one this command accepts; run it with --help for its form";

/// The one `unknown_name` message of a public run. It names nothing, so a
/// session that is there but isn't public reads exactly like a name the
/// store doesn't hold.
pub const PUBLIC_UNKNOWN_NAME_MESSAGE: &str =
    "no public session of this host has the requested name";

/// The stderr line for `message`: shirabe's prefix, then the message with
/// every control character escaped, so a typed name can't move the terminal.
pub fn stderr_line_for(message: &str) -> String {
    let mut line = String::from("shirabe dashboard: ");
    for c in message.chars() {
        if c.is_control() {
            line.extend(c.escape_default());
        } else {
            line.push(c);
        }
    }
    line
}

/// A run that ends without a session document.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DashboardError {
    pub code: ErrorCode,
    pub message: String,
}

impl DashboardError {
    /// A usage error.
    pub fn usage() -> DashboardError {
        DashboardError {
            code: ErrorCode::Usage,
            message: USAGE_MESSAGE.to_string(),
        }
    }

    /// The store can't be read. `why` is a fixed phrase, never a path.
    pub fn store_unreadable(why: &str) -> DashboardError {
        DashboardError {
            code: ErrorCode::StoreUnreadable,
            message: format!("the koto store can't be read: {why}"),
        }
    }

    /// No session of this host has the name. Every `unknown_name` message
    /// has this one shape, whatever the reason the name didn't resolve, so
    /// a name that exists elsewhere reads like one that doesn't.
    pub fn unknown_name(name: &str) -> DashboardError {
        DashboardError {
            code: ErrorCode::UnknownName,
            message: format!("no session named \"{name}\" is among this host's sessions"),
        }
    }

    /// A koto read the command needs isn't in this build's reader. The
    /// message names the read.
    pub fn required_read_missing(read: MissingRead) -> DashboardError {
        DashboardError {
            code: ErrorCode::RequiredReadMissing,
            message: format!(
                "required read missing: {}, which this build's koto reader doesn't have yet",
                read.name()
            ),
        }
    }

    /// No seat of this host has the name. Like [`DashboardError::unknown_name`],
    /// one shape whatever the reason, naming the seat typed.
    pub fn unknown_seat(name: &str) -> DashboardError {
        DashboardError {
            code: ErrorCode::UnknownName,
            message: format!("no seat named \"{name}\" is among this host's seats"),
        }
    }

    /// A failure after the reads.
    pub fn internal(what: &str) -> DashboardError {
        DashboardError {
            code: ErrorCode::Internal,
            message: format!("internal error: {what}"),
        }
    }

    /// The error's document, read at `read_at`.
    pub fn document(&self, read_at: Timestamp) -> Document {
        Document::Error(ErrorDoc {
            schema_version: SchemaVersion,
            schema_revision: SchemaRevision,
            kind: ErrorKind,
            read_at,
            visibility: EnvelopeVisibility::Full,
            code: self.code,
            message: self.message.clone(),
        })
    }

    /// The one line written on stderr: the message with every control
    /// character escaped, so a typed name can't move the terminal.
    pub fn stderr_line(&self) -> String {
        stderr_line_for(&self.message)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unknown_name_messages_differ_only_in_the_name() {
        let a = DashboardError::unknown_name("alpha");
        let b = DashboardError::unknown_name("beta");
        assert_eq!(
            a.message.replace("alpha", "N"),
            b.message.replace("beta", "N")
        );
        assert_eq!(a.code.exit(), 4);
    }

    #[test]
    fn the_stderr_line_escapes_control_characters() {
        let e = DashboardError::unknown_name("a\u{1b}[31mb");
        assert!(!e.stderr_line().contains('\u{1b}'));
    }
}
