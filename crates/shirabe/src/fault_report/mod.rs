//! Fault reports: what a session or a person writes down about a fault in
//! shirabe, kept in a folder only its owner can read.
//!
//! [`record`] holds the folder, its lock and the record; [`text`] a text in
//! its canonical form and the digest an approval names; [`settings`] the
//! person's, a repository's and a task's value; [`asks`] which run will ask
//! about a line; [`sums`] the checksums of the plugin's files; [`access`] who
//! may see or handle an entry.
//!
//! No text of a report ever reaches an error. A [`Fault`] is built from words
//! of this program and, at most, a path of the folder itself; what a parser or
//! the system says about a file's content is dropped where it arises. The
//! types that hold a text have no `Debug`, so no `unwrap` or `{:?}` can print
//! one.

pub mod access;
pub mod asks;
pub mod record;
pub mod settings;
pub mod sums;
pub mod text;

use std::fmt;

/// Why a command didn't do what it was asked. Holds no report text.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Fault {
    /// A rule says no.
    Refused(String),
    /// The command was called the wrong way.
    Usage(String),
    /// Another command holds the lock.
    Busy,
    /// Reporting itself failed.
    Broken(String),
}

impl Fault {
    pub fn refused(m: impl Into<String>) -> Fault {
        Fault::Refused(m.into())
    }

    pub fn usage(m: impl Into<String>) -> Fault {
        Fault::Usage(m.into())
    }

    pub fn broken(m: impl Into<String>) -> Fault {
        Fault::Broken(m.into())
    }

    /// The program's exit code for it. 4 is kept for a GitHub that can't be
    /// reached or read.
    pub fn exit(&self) -> u8 {
        match self {
            Fault::Refused(_) => 1,
            Fault::Usage(_) => 2,
            Fault::Busy => 3,
            Fault::Broken(_) => 5,
        }
    }
}

impl fmt::Display for Fault {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Fault::Refused(m) | Fault::Usage(m) | Fault::Broken(m) => f.write_str(m),
            Fault::Busy => f.write_str("another command is using the kept reports; try again"),
        }
    }
}
