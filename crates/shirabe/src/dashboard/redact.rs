//! The one redaction step, and the only way to build a [`Published`]
//! document.
//!
//! Every renderer takes `&Published`, so nothing reaches stdout without
//! passing through [`redact`] exactly once. Step 1 has one mode, `full`,
//! which publishes the document as assembled; the `public` mode and the
//! visibility lists it reads arrive with Step 2.
//!
//! `Published`'s field is private to this module, so building one anywhere
//! else doesn't compile:
//!
//! ```compile_fail,E0451
//! use shirabe::dashboard::model::Document;
//! use shirabe::dashboard::redact::Published;
//!
//! fn forge(doc: Document) -> Published {
//!     Published { doc }
//! }
//! ```
//!
//! and neither does handing the JSON renderer a document that skipped
//! `redact`, a session document or an error document alike:
//!
//! ```compile_fail,E0308
//! use shirabe::dashboard::model::Document;
//!
//! fn leak(doc: &Document) -> Vec<u8> {
//!     shirabe::dashboard::render_json::to_bytes(doc).unwrap()
//! }
//! ```
//!
//! ```compile_fail,E0308
//! use shirabe::dashboard::model::ErrorDoc;
//!
//! fn leak(doc: &ErrorDoc) -> Vec<u8> {
//!     shirabe::dashboard::render_json::to_bytes(doc).unwrap()
//! }
//! ```
//!
//! The path that does compile goes through `redact`:
//!
//! ```
//! use shirabe::dashboard::model::Document;
//! use shirabe::dashboard::redact::{redact, RedactionMode};
//!
//! fn print(doc: Document) -> Vec<u8> {
//!     let published = redact(doc, RedactionMode::Full);
//!     shirabe::dashboard::render_json::to_bytes(&published).unwrap()
//! }
//! ```

use std::cell::Cell;

use serde::{Serialize, Serializer};

use super::model::Document;

/// How [`redact`] treats a document.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RedactionMode {
    /// The operator's own view: every row as read.
    Full,
}

impl RedactionMode {
    /// The mode's name in the canonical arguments `change_token` hashes.
    pub fn as_str(self) -> &'static str {
        match self {
            RedactionMode::Full => "full",
        }
    }
}

/// A document that went through [`redact`]: the only thing a renderer
/// prints.
#[derive(Debug, Clone, PartialEq)]
pub struct Published {
    doc: Document,
}

impl Published {
    /// The redacted document.
    pub fn document(&self) -> &Document {
        &self.doc
    }
}

impl Serialize for Published {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        self.doc.serialize(serializer)
    }
}

thread_local! {
    /// Calls to [`redact`] on this thread. A run is single-threaded, so a
    /// test reads its own run's count without seeing a parallel test's.
    static REDACT_CALLS: Cell<usize> = const { Cell::new(0) };
}

/// Redact `doc` for `mode`, once, and publish it.
pub fn redact(doc: Document, mode: RedactionMode) -> Published {
    REDACT_CALLS.with(|c| c.set(c.get() + 1));
    match mode {
        RedactionMode::Full => Published { doc },
    }
}

/// How many times [`redact`] ran on this thread. For tests.
#[doc(hidden)]
pub fn redact_calls() -> usize {
    REDACT_CALLS.with(Cell::get)
}
