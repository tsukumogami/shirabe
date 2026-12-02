//! The human print: the session document as a person reads it.
//!
//! It reads every value from a [`Published`] document and changes values in
//! only three ways: it strips control sequences from every value it shows
//! (see [`super::text`]), it cuts a free-text cell (`template`, `state`) at
//! 72 characters after stripping it, and it shows each value's age, computed
//! from the fact's `recorded_at` and the document's `read_at`, which it also
//! shows as its read time. An age is one integer and one unit with no space,
//! rounded down, in the largest of `s`, `m`, `h` and `d` that keeps the
//! integer at least 1; under a second, and a recorded time after `read_at`,
//! read `0s`. A null fact prints the words of its reason and no age. A pull
//! request prints as its link followed by `verified at head X` or
//! `not verified`. With `--sources` every fact also shows its source.
//!
//! It withholds and reduces nothing itself: a public document arrives with
//! `withheld` already in place, and the print shows it as any other value.
//! Handing it a document that skipped `redact` doesn't compile:
//!
//! ```compile_fail,E0308
//! use shirabe::dashboard::model::Document;
//! use shirabe::dashboard::render_human::{render, HumanOptions};
//!
//! fn leak(doc: &Document) -> String {
//!     render(doc, HumanOptions::default())
//! }
//! ```
//!
//! ```compile_fail,E0308
//! use shirabe::dashboard::model::SessionDoc;
//! use shirabe::dashboard::render_human::{render, HumanOptions};
//!
//! fn leak(doc: &SessionDoc) -> String {
//!     render(doc, HumanOptions { sources: true })
//! }
//! ```
//!
//! The path that does compile goes through `redact`:
//!
//! ```
//! use shirabe::dashboard::model::Document;
//! use shirabe::dashboard::redact::{redact, RedactInputs, RedactionMode};
//! use shirabe::dashboard::render_human::{render, HumanOptions};
//!
//! fn print(doc: Document) -> String {
//!     let published = redact(doc, RedactionMode::Full, &RedactInputs::default());
//!     render(&published, HumanOptions::default())
//! }
//! ```

use super::model::{Document, DocumentEntry, Fact, PrEntry, SessionDoc};
use super::redact::Published;
use super::text::{cut, strip};
use super::time::Timestamp;

/// The most characters a free-text cell shows before its cut mark.
pub const CELL_MAX: usize = 72;

/// What the print shows besides the values and their ages.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct HumanOptions {
    /// `--sources`: each fact's source beside its age.
    pub sources: bool,
}

/// `doc` as a person reads it. An error document prints nothing here: its
/// message goes to stderr.
pub fn render(doc: &Published, opts: HumanOptions) -> String {
    match doc.document() {
        Document::Session(s) => Print { doc: s, opts }.session(),
        Document::Error(_) => String::new(),
    }
}

/// The age of a value recorded at `recorded_at`, read at `read_at`.
pub fn age(read_at: Timestamp, recorded_at: Timestamp) -> String {
    let secs = (read_at.unix_seconds() - recorded_at.unix_seconds()).max(0);
    match secs {
        s if s < 60 => format!("{s}s"),
        s if s < 3_600 => format!("{}m", s / 60),
        s if s < 86_400 => format!("{}h", s / 3_600),
        s => format!("{}d", s / 86_400),
    }
}

/// The words a null fact prints: its absent reason, or `unreadable: ` and
/// its unreadable reason.
pub fn reason_words<T>(fact: &Fact<T>) -> String {
    match (fact.absent_reason(), fact.unreadable_reason()) {
        (Some(a), _) => a.as_str().to_string(),
        (_, Some(u)) => format!("unreadable: {}", u.as_str()),
        _ => String::new(),
    }
}

struct Print<'a> {
    doc: &'a SessionDoc,
    opts: HumanOptions,
}

impl Print<'_> {
    /// The age and, under `--sources`, the source of `fact`; for a null
    /// fact, only the source, and nothing without `--sources`.
    fn meta<T>(&self, fact: &Fact<T>) -> Option<String> {
        let source = fact.source().as_str();
        match fact.recorded_at() {
            Some(t) => {
                let age = age(self.doc.read_at, *t);
                Some(if self.opts.sources {
                    format!("{age}, {source}")
                } else {
                    age
                })
            }
            None => self.opts.sources.then(|| source.to_string()),
        }
    }

    /// `label: value (meta)`, or `label: reason words` for a null fact.
    fn line<T>(
        &self,
        indent: usize,
        label: &str,
        fact: &Fact<T>,
        shown: impl Fn(&T) -> String,
    ) -> String {
        let value = fact.get().map_or_else(|| reason_words(fact), shown);
        let meta = self
            .meta(fact)
            .map(|m| format!(" ({m})"))
            .unwrap_or_default();
        format!("{:indent$}{label}: {value}{meta}\n", "")
    }

    fn session(&self) -> String {
        let d = self.doc;
        let s = &d.session;
        let mut out = String::new();
        out.push_str(&format!("session {}\n", strip(&s.name)));
        out.push_str(&format!("session visibility: {}\n", s.visibility));
        out.push_str(&format!("document visibility: {}\n", d.visibility));
        out.push_str(&format!("read at: {}\n", d.read_at));
        out.push_str(&format!("host: {}\n", strip(&d.host)));
        out.push_str(&format!("store: {}\n", d.store));
        if d.complete {
            out.push_str("complete: yes\n");
        } else {
            let reasons: Vec<&str> = d.incomplete_reasons.iter().map(|r| r.as_str()).collect();
            out.push_str(&format!("complete: no ({})\n", reasons.join(", ")));
        }
        out.push_str(&self.line(0, "template", &s.template, |v| cut(v, CELL_MAX)));
        out.push_str(&self.line(0, "state", &s.state, |v| cut(v, CELL_MAX)));
        out.push_str(&self.line(0, "last write", &s.last_write, |t| t.to_string()));
        out.push_str(&self.line(0, "dispatcher", &s.dispatcher, |v| strip(v)));
        out.push_str(
            &self.line(0, "assistant session id", &s.assistant_session_id, |v| {
                strip(v)
            }),
        );
        self.list(&mut out, "documents", &s.documents, |out, e| {
            self.document(out, e)
        });
        self.list(&mut out, "pull requests", &s.pull_requests, |out, e| {
            self.pull_request(out, e)
        });
        out
    }

    /// A list fact: its entries under a heading, `none` when it is empty,
    /// or its reason words when it is null.
    fn list<T>(
        &self,
        out: &mut String,
        label: &str,
        fact: &Fact<Vec<T>>,
        each: impl Fn(&mut String, &T),
    ) {
        match fact.get() {
            Some(entries) if !entries.is_empty() => {
                let meta = self
                    .meta(fact)
                    .map(|m| format!(" ({m})"))
                    .unwrap_or_default();
                out.push_str(&format!("{label}{meta}:\n"));
                for e in entries {
                    each(out, e);
                }
            }
            Some(_) => out.push_str(&self.line(0, label, fact, |_| "none".to_string())),
            None => out.push_str(&self.line(0, label, fact, |_| String::new())),
        }
    }

    fn document(&self, out: &mut String, e: &DocumentEntry) {
        let path = e
            .path
            .get()
            .map_or_else(|| reason_words(&e.path), |p| strip(p));
        let meta = self
            .meta(&e.path)
            .map(|m| format!(" ({m})"))
            .unwrap_or_default();
        out.push_str(&format!("  {path}{meta}\n"));
        out.push_str(&self.line(4, "kind", &e.kind, |k| k.as_str().to_string()));
        out.push_str(&self.line(4, "status", &e.status, |v| strip(v)));
        let reduced = if e.path_reduced { ", path reduced" } else { "" };
        out.push_str(&format!(
            "    relation: {}, from {}{reduced}\n",
            e.relation, e.source_key
        ));
    }

    fn pull_request(&self, out: &mut String, e: &PrEntry) {
        let link = e
            .link
            .get()
            .map_or_else(|| reason_words(&e.link), |l| strip(l));
        let head = match (e.verified_head.get(), e.verified_head.unreadable_reason()) {
            (Some(h), _) => format!("verified at head {}", strip(h)),
            (None, Some(_)) => format!("not verified, {}", reason_words(&e.verified_head)),
            (None, None) => "not verified".to_string(),
        };
        let metas: Vec<String> = [
            self.meta(&e.link),
            self.meta(&e.verified_head).map(|m| format!("head {m}")),
        ]
        .into_iter()
        .flatten()
        .collect();
        let meta = if metas.is_empty() {
            String::new()
        } else {
            format!(" ({})", metas.join("; "))
        };
        out.push_str(&format!("  {link} {head}{meta}\n"));
        out.push_str(&self.line(4, "merged", &e.merged, |m| {
            if *m { "yes" } else { "no" }.to_string()
        }));
        out.push_str(&format!("    from: {}\n", e.source_key));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(s: &str) -> Timestamp {
        Timestamp::parse(s).unwrap()
    }

    #[test]
    fn ages_round_down_in_the_largest_unit() {
        let read = at("2026-11-05T12:00:00Z");
        let ago = |secs: i64| age(read, read.plus_seconds(-secs));
        assert_eq!(ago(0), "0s");
        assert_eq!(ago(45), "45s");
        assert_eq!(ago(59), "59s");
        assert_eq!(ago(60), "1m");
        assert_eq!(ago(12 * 60 + 59), "12m");
        assert_eq!(ago(3 * 3600 + 59 * 60), "3h");
        assert_eq!(ago(2 * 86_400 + 23 * 3600), "2d");
        assert_eq!(ago(-3600), "0s");
        // A recorded time with a fraction counts by the second it shows.
        assert_eq!(age(read, at("2026-11-05T11:59:15.900Z")), "45s");
    }
}
