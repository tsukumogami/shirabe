//! A report's text in canonical form, and the digest that stands for it.
//!
//! Canonical: UTF-8, line feeds only, a title of one line, no white space at
//! the end of a line and no empty lines at the end. Two texts that differ only
//! in those things are the same text and have the same digest; any other
//! change of a character changes it.

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use super::Fault;

/// The longest text taken, in bytes.
pub const MAX_BYTES: usize = 256 * 1024;

/// A title and a body in canonical form. Without `Debug` on purpose: nothing
/// prints a text by accident.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "Stored")]
pub struct Text {
    title: String,
    body: String,
}

/// A text as it lies in a record. Reading puts it in canonical form again.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Stored {
    title: String,
    body: String,
}

impl TryFrom<Stored> for Text {
    type Error = Fault;

    fn try_from(s: Stored) -> Result<Text, Fault> {
        Text::new(&s.title, &s.body)
    }
}

impl Text {
    pub fn new(title: &str, body: &str) -> Result<Text, Fault> {
        // With the three line feeds of `to_message`, so what is shown can be
        // read again.
        if title.len() + body.len() + 3 > MAX_BYTES {
            return Err(too_long());
        }
        let title = canonical(title);
        if title.is_empty() {
            return Err(Fault::usage("the text is empty"));
        }
        if title.contains('\n') {
            return Err(Fault::usage("a title is one line"));
        }
        Ok(Text {
            title,
            body: canonical(body),
        })
    }

    /// Read a text as [`Text::to_message`] writes it: the title in the first
    /// line that isn't empty, an empty line, the body.
    pub fn parse(bytes: &[u8]) -> Result<Text, Fault> {
        if bytes.len() > MAX_BYTES {
            return Err(too_long());
        }
        let whole =
            std::str::from_utf8(bytes).map_err(|_| Fault::usage("the text isn't valid UTF-8"))?;
        let whole = canonical(whole);
        let whole = whole.trim_start_matches('\n');
        let (title, rest) = whole.split_once('\n').unwrap_or((whole, ""));
        Text::new(title, rest.strip_prefix('\n').unwrap_or(rest))
    }

    pub fn title(&self) -> &str {
        &self.title
    }

    pub fn body(&self) -> &str {
        &self.body
    }

    /// The text as a person reads and edits it.
    pub fn to_message(&self) -> String {
        if self.body.is_empty() {
            format!("{}\n", self.title)
        } else {
            format!("{}\n\n{}\n", self.title, self.body)
        }
    }

    /// The SHA-256 of title and body, in hexadecimal. The title holds no line
    /// feed, so the one after it always marks where the body starts.
    pub fn digest(&self) -> String {
        let mut h = Sha256::new();
        h.update(b"shirabe fault report text 1\n");
        h.update(self.title.as_bytes());
        h.update(b"\n");
        h.update(self.body.as_bytes());
        h.finalize().iter().map(|b| format!("{b:02x}")).collect()
    }
}

fn too_long() -> Fault {
    Fault::usage(format!("the text is longer than {} KiB", MAX_BYTES / 1024))
}

pub(super) fn canonical(s: &str) -> String {
    let s = s.replace("\r\n", "\n").replace('\r', "\n");
    let lines: Vec<&str> = s.split('\n').map(str::trim_end).collect();
    let end = lines
        .iter()
        .rposition(|l| !l.is_empty())
        .map_or(0, |i| i + 1);
    lines[..end].join("\n")
}
