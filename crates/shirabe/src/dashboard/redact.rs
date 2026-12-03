//! The one redaction step, and the only way to build a [`Published`]
//! document.
//!
//! Every renderer takes `&Published`, so nothing reaches stdout without
//! passing through [`redact`] exactly once. `full` publishes the document as
//! assembled. `public` decides everything a public document withholds, here
//! and nowhere else: assembly, the classification and the renderers never
//! withhold a value. A session that isn't classified public becomes the
//! `unknown_name` error a name the store doesn't hold gives. A public
//! session's dispatcher reads `withheld` unless its holdings name only
//! public repositories, and its `verified_head`s then read `withheld` too.
//! A shown dispatcher's `verified_head` reads `withheld` unless it is plain
//! hex. A free-text cell that names something not public, or holds any
//! character that isn't printable ASCII, reads `withheld`. A withheld fact
//! keeps the time and source of the public row that refers to it, and is
//! never null.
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
//! use shirabe::dashboard::redact::{redact, RedactInputs, RedactionMode};
//!
//! fn print(doc: Document) -> Vec<u8> {
//!     let published = redact(doc, RedactionMode::Public, &RedactInputs::default());
//!     shirabe::dashboard::render_json::to_bytes(&published).unwrap()
//! }
//! ```

use std::cell::{Cell, RefCell};

use serde::{Serialize, Serializer};

use super::error::PUBLIC_UNKNOWN_NAME_MESSAGE;
use super::model::{
    Document, DocumentEntry, ErrorDoc, ErrorKind, Fact, PrEntry, SchemaRevision, SchemaVersion,
    SessionDoc, SessionSection,
};
use super::schema::{
    AbsentReason, EnvelopeVisibility, ErrorCode, IncompleteReason, Kind, Source, UnreadableReason,
    Visibility,
};
use super::text::{fold, is_public_ascii};
use super::time::Timestamp;
use super::visibility::{
    mention_of_link_in_text, mention_of_repo_field, RepoClass, RepoMention, VisibilityLists,
};

/// The value a withheld fact holds.
pub const WITHHELD: &str = "withheld";

/// How [`redact`] treats a document.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RedactionMode {
    /// The operator's own view: every row as read.
    Full,
    /// `--public`: only public rows, with what they'd leak withheld.
    Public,
}

impl RedactionMode {
    /// The mode's name in the canonical arguments `change_token` hashes.
    pub fn as_str(self) -> &'static str {
        match self {
            RedactionMode::Full => "full",
            RedactionMode::Public => "public",
        }
    }
}

/// What [`redact`] reads besides the document: the lists, the dispatcher's
/// classification and every session the read touched. The document itself
/// still holds every value as read.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct RedactInputs {
    /// The visibility lists the run loaded.
    pub lists: VisibilityLists,
    /// The session's dispatcher, when it has one.
    pub dispatcher: Option<DispatcherClass>,
    /// Every koto session name the read touched, from the ledger.
    pub touched: Vec<String>,
}

/// The dispatcher as the classification saw it.
#[derive(Debug, Clone, PartialEq)]
pub struct DispatcherClass {
    /// Its koto session name.
    pub name: String,
    /// Its class across every holding: `public` only when every repository
    /// they name is public. A failed read is `unknown`.
    pub class: Visibility,
    /// Its holdings' units, branches and pull request links.
    pub row_values: Vec<String>,
}

/// Whether a document in `mode` shows a dispatcher of class `class`. The
/// run's ledger partition asks the same question, so a withheld
/// dispatcher's holdings leave the public token and recheck.
pub fn dispatcher_shown(mode: RedactionMode, class: Visibility) -> bool {
    match mode {
        RedactionMode::Full => true,
        RedactionMode::Public => class == Visibility::Public,
    }
}

/// A document that went through [`redact`]: the only thing a renderer
/// prints.
#[derive(Debug, Clone, PartialEq)]
pub struct Published {
    doc: Document,
}

impl Published {
    /// The redacted document, for the renderers.
    pub(crate) fn document(&self) -> &Document {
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
    /// What [`redact`] received and returned, while a test captures it.
    static CAPTURE: RefCell<Option<Capture>> = const { RefCell::new(None) };
}

/// Redact `doc` for `mode`, once, and publish it.
pub fn redact(doc: Document, mode: RedactionMode, inputs: &RedactInputs) -> Published {
    REDACT_CALLS.with(|c| c.set(c.get() + 1));
    CAPTURE.with(|c| {
        if let Some(cap) = c.borrow_mut().as_mut() {
            cap.received.push((doc.clone(), mode));
        }
    });
    let doc = match mode {
        RedactionMode::Full => doc,
        RedactionMode::Public => public(doc, inputs),
    };
    let published = Published { doc };
    CAPTURE.with(|c| {
        if let Some(cap) = c.borrow_mut().as_mut() {
            cap.returned.push(published.clone());
        }
    });
    published
}

/// How many times [`redact`] ran on this thread. For tests.
#[doc(hidden)]
pub fn redact_calls() -> usize {
    REDACT_CALLS.with(Cell::get)
}

/// What [`redact`] received and returned on this thread since
/// [`start_capture`]. For tests.
#[doc(hidden)]
#[derive(Debug, Clone, Default)]
pub struct Capture {
    pub received: Vec<(Document, RedactionMode)>,
    pub returned: Vec<Published>,
}

/// Start capturing what [`redact`] receives and returns on this thread.
#[doc(hidden)]
pub fn start_capture() {
    CAPTURE.with(|c| *c.borrow_mut() = Some(Capture::default()));
}

/// Stop capturing and return what was captured.
#[doc(hidden)]
pub fn take_capture() -> Capture {
    CAPTURE.with(|c| c.borrow_mut().take().unwrap_or_default())
}

// ---------------------------------------------------------------------------
// The public mode
// ---------------------------------------------------------------------------

fn public(doc: Document, inputs: &RedactInputs) -> Document {
    match doc {
        Document::Error(e) => Document::Error(public_error(e)),
        Document::Session(s) if s.session.visibility != Visibility::Public => {
            Document::Error(public_error(ErrorDoc {
                schema_version: SchemaVersion,
                schema_revision: SchemaRevision,
                kind: ErrorKind,
                read_at: s.read_at,
                visibility: EnvelopeVisibility::Full,
                code: ErrorCode::UnknownName,
                message: String::new(),
            }))
        }
        Document::Session(s) => Document::Session(Box::new(public_session(*s, inputs))),
    }
}

/// An error document as a public run prints it: `public`, and an
/// `unknown_name` that names nothing.
fn public_error(mut e: ErrorDoc) -> ErrorDoc {
    e.visibility = EnvelopeVisibility::Public;
    if e.code == ErrorCode::UnknownName {
        e.message = PUBLIC_UNKNOWN_NAME_MESSAGE.to_string();
    }
    e
}

/// `fact` withheld: the value `withheld` with the fact's own time and
/// source. A null fact has nothing to withhold and stays as it is.
fn withhold(fact: &Fact<String>) -> Fact<String> {
    match (fact.get(), fact.recorded_at()) {
        (Some(_), Some(t)) => Fact::value(WITHHELD.to_string(), *t, fact.source()),
        _ => fact.clone(),
    }
}

/// A list fact rebuilt around `entries`. A composed list takes the newest
/// of its entries' times again; any other keeps its own time and source.
fn relist<T: Clone>(
    list: &Fact<Vec<T>>,
    entries: Vec<T>,
    newest: Option<Timestamp>,
) -> Fact<Vec<T>> {
    match (list.recorded_at(), newest) {
        (Some(_), Some(t)) if list.source() == Source::Composed => {
            Fact::value(entries, t, Source::Composed)
        }
        (Some(t), _) => Fact::value(entries, *t, list.source()),
        (None, _) => list.clone(),
    }
}

fn public_session(mut doc: SessionDoc, inputs: &RedactInputs) -> SessionDoc {
    doc.visibility = EnvelopeVisibility::Public;
    let withheld_dispatcher = inputs
        .dispatcher
        .as_ref()
        .filter(|d| !dispatcher_shown(RedactionMode::Public, d.class));
    let check = FreeText::new(inputs, &doc.session.name, withheld_dispatcher);
    doc.session = public_section(doc.session, &check, withheld_dispatcher.is_some());

    // A withheld fact isn't unreadable, so `unreadable` follows what the
    // public section still holds.
    doc.incomplete_reasons
        .retain(|r| *r != IncompleteReason::Unreadable);
    if doc.session.has_unreadable() {
        doc.incomplete_reasons.push(IncompleteReason::Unreadable);
    }
    doc.complete = doc.incomplete_reasons.is_empty();
    doc
}

// The section and its entries are taken apart field by field, with no rest
// pattern, so each field either goes through the free-text check or says
// why it's exempt. A field added to `SessionSection`, `DocumentEntry` or
// `PrEntry` doesn't compile here until someone decides which.

/// A public session's section: the dispatcher rule, then the free-text
/// check on every cell that can hold free text.
fn public_section(
    section: SessionSection,
    check: &FreeText<'_>,
    dispatcher_withheld: bool,
) -> SessionSection {
    let SessionSection {
        // Exempt: the session's own name, public or the run prints
        // `unknown_name` instead.
        name,
        // Exempt: a closed list.
        visibility,
        template,
        state,
        // Exempt: a time.
        last_write,
        // Exempt from the free-text check: the dispatcher rule decides it.
        dispatcher,
        assistant_session_id,
        documents,
        pull_requests,
    } = section;

    let dispatcher = if dispatcher_withheld {
        withhold(&dispatcher)
    } else {
        dispatcher
    };

    let documents = match documents.get() {
        Some(entries) => {
            let entries = entries
                .iter()
                .cloned()
                .map(|e| public_document(e, check))
                .collect();
            // A withheld cell keeps its time, so the list's time stands.
            relist(&documents, entries, None)
        }
        None => documents,
    };

    let pull_requests = match pull_requests.get() {
        Some(entries) => {
            let heads_withheld =
                dispatcher_withheld || entries.iter().any(|e| !head_shown(&e.verified_head));
            let entries: Vec<PrEntry> = entries
                .iter()
                .cloned()
                .map(|e| public_pull_request(e, dispatcher_withheld))
                .collect();
            // A withheld head takes its entry's link time, so a composed
            // list takes the newest time again.
            let newest = heads_withheld
                .then(|| {
                    entries
                        .iter()
                        .flat_map(|e| [e.link.recorded_at(), e.verified_head.recorded_at()])
                        .flatten()
                        .max()
                        .copied()
                })
                .flatten();
            relist(&pull_requests, entries, newest)
        }
        None => pull_requests,
    };

    SessionSection {
        name,
        visibility,
        template: check.cell(&template),
        state: check.cell(&state),
        last_write,
        dispatcher,
        assistant_session_id: check.cell(&assistant_session_id),
        documents,
        pull_requests,
    }
}

/// A document entry as a public section shows it.
fn public_document(entry: DocumentEntry, check: &FreeText<'_>) -> DocumentEntry {
    let DocumentEntry {
        path,
        // Exempt: a closed list.
        kind,
        status,
        // Exempt: a flag.
        path_reduced,
        // Exempt: a closed list.
        source_key,
        // Exempt: a closed list.
        relation,
    } = entry;
    DocumentEntry {
        path: check.cell(&path),
        kind,
        status: check.cell(&status),
        path_reduced,
        source_key,
        relation,
    }
}

/// Whether a public section may show `head` as its holdings row wrote it:
/// a head with no value, or one whose whole value is 7 to 64 lowercase hex
/// characters, a short or full commit id. A verified head isn't free text,
/// and the free-text check never reads it, but an agent writes the row, so
/// a value of any other shape could carry a name or an escape sequence;
/// it is withheld rather than read.
fn head_shown(head: &Fact<String>) -> bool {
    head.get().is_none_or(|h| {
        (7..=64).contains(&h.len()) && h.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
    })
}

/// A pull request entry as a public section shows it.
fn public_pull_request(entry: PrEntry, dispatcher_withheld: bool) -> PrEntry {
    let PrEntry {
        // Exempt: the classification read all of it, and a value names a
        // repository only when the whole of it is one pull request link,
        // so a public section's links name only public repositories.
        link,
        // Exempt from the free-text check: the dispatcher rule and the
        // plain-hex rule decide it.
        verified_head,
        // Exempt: a flag.
        merged,
        // Exempt: a closed list.
        source_key,
    } = entry;
    // A withheld dispatcher's holdings are a withheld row's file, so a
    // verified head, read only from them, is withheld with its entry's
    // link time and source. A shown dispatcher's head is whatever its
    // holdings row wrote, so it shows only when it is plain hex and is
    // otherwise withheld the same way.
    let withheld = dispatcher_withheld || !head_shown(&verified_head);
    let verified_head = match (withheld, link.get(), link.recorded_at()) {
        (true, Some(_), Some(t)) => Fact::value(WITHHELD.to_string(), *t, link.source()),
        (true, _, _) => withhold(&verified_head),
        (false, _, _) => verified_head,
    };
    PrEntry {
        link,
        verified_head,
        merged,
        source_key,
    }
}

/// The free-text check, a best effort. A cell whose raw value holds any
/// character that isn't printable ASCII, a tab included, reads `withheld`
/// outright (see [`is_public_ascii`]). Otherwise a cell reads `withheld`
/// when it names, after folding ASCII case, a session the read touched
/// that isn't a public row's own, a withheld row's unit,
/// branch or pull request, a repository not on the public list
/// (`owner/repo`, `owner/repo#n` or a `github.com` link), the bare name of
/// a repository on the private list, a link on any other host, or a
/// `github.com` link whose repository can't be read.
struct FreeText<'a> {
    lists: &'a VisibilityLists,
    /// Folded names and withheld values, matched as whole words.
    words: Vec<String>,
}

/// The shortest withheld row value the check matches, so a one- or
/// two-letter unit doesn't withhold every cell that holds its letters.
const MIN_VALUE_LEN: usize = 3;

impl<'a> FreeText<'a> {
    fn new(
        inputs: &'a RedactInputs,
        own: &str,
        withheld_dispatcher: Option<&DispatcherClass>,
    ) -> FreeText<'a> {
        let shown_dispatcher = inputs
            .dispatcher
            .as_ref()
            .filter(|_| withheld_dispatcher.is_none())
            .map(|d| d.name.as_str());
        let mut words: Vec<String> = inputs
            .touched
            .iter()
            .filter(|n| n.as_str() != own && Some(n.as_str()) != shown_dispatcher)
            .map(|n| fold(n))
            .collect();
        if let Some(d) = withheld_dispatcher {
            words.push(fold(&d.name));
            words.extend(
                d.row_values
                    .iter()
                    .map(|v| fold(v).trim().to_string())
                    .filter(|v| v.chars().count() >= MIN_VALUE_LEN),
            );
        }
        words.extend(inputs.lists.private_repos().map(|r| r.name().to_string()));
        words.retain(|w| !w.is_empty());
        words.sort();
        words.dedup();
        FreeText {
            lists: &inputs.lists,
            words,
        }
    }

    /// Whether `text` names something a public document withholds. Text
    /// that isn't all printable ASCII always does, and only text that is
    /// reaches the name and link scan. The document prints a value as
    /// written, so outside ASCII an escape payload, an invisible character
    /// inside a name or a homoglyph in place of one of its letters could
    /// show a name the scan never read. An allowlist closes them all with
    /// one rule that doesn't depend on a Unicode version. See
    /// [`is_public_ascii`]. For an all-ASCII cell [`fold`] only lowers its
    /// case; its fullwidth folding matters for the names it is matched
    /// against, not for the cell. The name match takes the cell as written,
    /// since a case change in it ends a word (see [`contains_word`]).
    fn names_withheld(&self, text: &str) -> bool {
        if !is_public_ascii(text) {
            return true;
        }
        let folded = fold(text);
        self.words.iter().any(|w| contains_word(text, w))
            || names_non_public_repo(&folded, self.lists)
    }

    /// `fact` as a public document shows it.
    fn cell(&self, fact: &Fact<String>) -> Fact<String> {
        match fact.get() {
            Some(v) if self.names_withheld(v) => withhold(fact),
            _ => fact.clone(),
        }
    }
}

/// Whether `c` continues a word: an ASCII letter. Any other character ends
/// one, a digit, `_`, `-` and `~` included, so a name wrapped in markdown
/// emphasis, strikethrough or a joining hyphen, or joined to a number as in
/// `internal2`, still matches. That withholds a name inside a longer
/// hyphenated or numbered one too, such as `internal` in `my-internal-plan`
/// or `unit-12` in `unit-123`; over-withholding is the accepted direction,
/// since a name a reader sees plainly must never show.
fn is_word_char(c: char) -> bool {
    c.is_ascii_alphabetic()
}

/// Whether a case change between `a` and `b`, with `c` after them, ends a
/// word in text as written: a lowercase letter then an uppercase one
/// (`my|Internal`), or the last capital of a run before a capitalized word
/// (`INTERNAL|Plan`).
fn case_break(a: Option<char>, b: Option<char>, c: Option<char>) -> bool {
    let (Some(a), Some(b)) = (a, b) else {
        return false;
    };
    b.is_ascii_uppercase()
        && (a.is_ascii_lowercase()
            || (a.is_ascii_uppercase() && c.is_some_and(|c| c.is_ascii_lowercase())))
}

/// Whether `needle`, already folded, occurs in `hay` as a whole word. `hay`
/// is the cell as written: the match runs on its ASCII lowercase, which
/// keeps every byte offset, and a match counts when each end meets a
/// character that isn't a word character ([`is_word_char`]) or a case
/// change in `hay` itself ([`case_break`]). Folding alone would hide
/// `internal` in `myInternal` or `internalNotes`, which a reader sees
/// plainly; reading the case where the text was written keeps the check
/// failing closed. The public free-text name match, its only caller.
fn contains_word(hay: &str, needle: &str) -> bool {
    if needle.is_empty() {
        return false;
    }
    let folded = hay.to_ascii_lowercase();
    let mut from = 0;
    while let Some(i) = folded[from..].find(needle) {
        let start = from + i;
        let end = start + needle.len();
        let mut head = hay[start..].chars();
        let (first, second) = (head.next(), head.next());
        let before = hay[..start].chars().next_back();
        let last = hay[..end].chars().next_back();
        let mut tail = hay[end..].chars();
        let (after, after2) = (tail.next(), tail.next());
        let starts = !before.is_some_and(is_word_char) || case_break(before, first, second);
        let ends = !after.is_some_and(is_word_char) || case_break(last, after, after2);
        if starts && ends {
            return true;
        }
        from = start + first.map_or(1, char::len_utf8);
    }
    false
}

/// Whether a link ends at `c`.
fn ends_link(c: char) -> bool {
    c.is_whitespace() || matches!(c, '"' | '\'' | '<' | '>' | '(' | ')' | '[' | ']' | '`')
}

/// Whether folded `text` names a repository that isn't public, links to a
/// host other than `github.com`, or holds a `github.com` link whose
/// repository can't be read.
fn names_non_public_repo(text: &str, lists: &VisibilityLists) -> bool {
    let not_public = |m: Option<RepoMention>| match m {
        Some(RepoMention::Repo(r)) => lists.repo_class(&r) != RepoClass::Public,
        _ => false,
    };
    // Links first. The token scan below splits text at `:`, so it would
    // see a link as `https` and one long `//host/...` token that parses as
    // no repository and passes: left to the token scan, every link would
    // be published, whatever it points to. So each `http(s)://` link is
    // read here as a whole, and then blanked out of the text the token
    // scan reads, so its pieces aren't read a second time. Every link
    // either reads as a public `github.com` repository or withholds the
    // cell: a link to another host, a github.com link to a repository that
    // isn't public, and a github.com link whose repository can't be read
    // (`Unparseable`) all withhold it. An unreadable link fails closed here
    // because blanking it would otherwise hide whatever it names.
    let mut rest = text.to_string();
    for scheme in ["https://", "http://"] {
        while let Some(start) = rest.find(scheme) {
            let end = rest[start..]
                .find(ends_link)
                .map_or(rest.len(), |i| start + i);
            let link = &rest[start..end];
            let host = link[scheme.len()..]
                .split(['/', '?', '#'])
                .next()
                .unwrap_or("");
            let public = host == "github.com"
                && match mention_of_link_in_text(link) {
                    RepoMention::Repo(r) => lists.repo_class(&r) == RepoClass::Public,
                    RepoMention::Unparseable => false,
                };
            if !public {
                return true;
            }
            rest.replace_range(start..end, &" ".repeat(end - start));
        }
    }
    rest.split(|c: char| !(c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-' | '/' | '#')))
        .map(|t| t.trim_end_matches('.'))
        .filter(|t| t.contains('/'))
        .any(|t| not_public(mention_of_repo_field(t)))
}

// ---------------------------------------------------------------------------
// Reading a Published value's facts, for tests
// ---------------------------------------------------------------------------

/// A fact's value, as a test compares it.
#[doc(hidden)]
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum FactValue {
    Text(String),
    Time(Timestamp),
    Bool(bool),
    /// A list fact: how many entries it holds.
    Entries(usize),
}

/// One fact of a published document.
#[doc(hidden)]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FactView {
    /// The fact's path in the section: `dispatcher`,
    /// `pull_requests[0].verified_head`, and so on.
    pub path: String,
    pub value: Option<FactValue>,
    pub recorded_at: Option<Timestamp>,
    pub source: Source,
    pub absent: Option<AbsentReason>,
    pub unreadable: Option<UnreadableReason>,
}

impl FactView {
    /// The value, when it is text.
    pub fn text(&self) -> Option<&str> {
        match &self.value {
            Some(FactValue::Text(t)) => Some(t),
            _ => None,
        }
    }
}

/// A published document, as a test reads it.
#[doc(hidden)]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Inspect {
    pub kind: Kind,
    /// The envelope's visibility.
    pub visibility: EnvelopeVisibility,
    pub read_at: Timestamp,
    /// A session document's token, completeness and section.
    pub change_token: Option<String>,
    pub complete: Option<bool>,
    pub incomplete_reasons: Vec<IncompleteReason>,
    pub name: Option<String>,
    pub section_visibility: Option<Visibility>,
    /// An error document's code and message.
    pub error: Option<(ErrorCode, String)>,
    /// Every fact of the section, in document order.
    pub facts: Vec<FactView>,
}

fn view<T>(path: String, f: &Fact<T>, value: impl Fn(&T) -> FactValue) -> FactView {
    FactView {
        path,
        value: f.get().map(value),
        recorded_at: f.recorded_at().copied(),
        source: f.source(),
        absent: f.absent_reason(),
        unreadable: f.unreadable_reason(),
    }
}

fn text(s: &String) -> FactValue {
    FactValue::Text(s.clone())
}

impl Published {
    /// The document's envelope, error and facts, read through the facts'
    /// own accessors rather than by serializing the document.
    #[doc(hidden)]
    pub fn inspect(&self) -> Inspect {
        match &self.doc {
            Document::Error(e) => Inspect {
                kind: Kind::Error,
                visibility: e.visibility,
                read_at: e.read_at,
                change_token: None,
                complete: None,
                incomplete_reasons: Vec::new(),
                name: None,
                section_visibility: None,
                error: Some((e.code, e.message.clone())),
                facts: Vec::new(),
            },
            Document::Session(d) => {
                // Taken apart with no rest pattern, as the public pass
                // does, so a field added to the section or an entry
                // doesn't compile here until it's viewed or set aside.
                let SessionSection {
                    name,
                    visibility,
                    template,
                    state,
                    last_write,
                    dispatcher,
                    assistant_session_id,
                    documents,
                    pull_requests,
                } = &d.session;
                let mut facts = vec![
                    view("template".into(), template, text),
                    view("state".into(), state, text),
                    view("last_write".into(), last_write, |t| FactValue::Time(*t)),
                    view("dispatcher".into(), dispatcher, text),
                    view("assistant_session_id".into(), assistant_session_id, text),
                    view("documents".into(), documents, |v| {
                        FactValue::Entries(v.len())
                    }),
                ];
                for (i, e) in documents.get().into_iter().flatten().enumerate() {
                    let DocumentEntry {
                        path,
                        kind,
                        status,
                        // Not facts: a flag and two closed lists.
                        path_reduced: _,
                        source_key: _,
                        relation: _,
                    } = e;
                    facts.push(view(format!("documents[{i}].path"), path, text));
                    facts.push(view(format!("documents[{i}].kind"), kind, |k| {
                        FactValue::Text(k.as_str().to_string())
                    }));
                    facts.push(view(format!("documents[{i}].status"), status, text));
                }
                facts.push(view("pull_requests".into(), pull_requests, |v| {
                    FactValue::Entries(v.len())
                }));
                for (i, e) in pull_requests.get().into_iter().flatten().enumerate() {
                    let PrEntry {
                        link,
                        verified_head,
                        merged,
                        // Not a fact: a closed list.
                        source_key: _,
                    } = e;
                    facts.push(view(format!("pull_requests[{i}].link"), link, text));
                    facts.push(view(
                        format!("pull_requests[{i}].verified_head"),
                        verified_head,
                        text,
                    ));
                    facts.push(view(format!("pull_requests[{i}].merged"), merged, |b| {
                        FactValue::Bool(*b)
                    }));
                }
                Inspect {
                    kind: Kind::Session,
                    visibility: d.visibility,
                    read_at: d.read_at,
                    change_token: Some(d.change_token.clone()),
                    complete: Some(d.complete),
                    incomplete_reasons: d.incomplete_reasons.clone(),
                    name: Some(name.clone()),
                    section_visibility: Some(*visibility),
                    error: None,
                    facts,
                }
            }
        }
    }

    /// The fact at `path`, when the document holds one.
    #[doc(hidden)]
    pub fn fact(&self, path: &str) -> Option<FactView> {
        self.inspect().facts.into_iter().find(|f| f.path == path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lists() -> VisibilityLists {
        VisibilityLists::from_texts(
            "example/tools\nexample/both\n",
            "example/internal\nexample/both\n",
        )
    }

    fn inputs(withheld: bool) -> RedactInputs {
        RedactInputs {
            lists: lists(),
            dispatcher: Some(DispatcherClass {
                name: "coordinate-x-20261101T000000Z".into(),
                class: if withheld {
                    Visibility::Private
                } else {
                    Visibility::Public
                },
                row_values: vec!["secret-unit".into(), "u".into()],
            }),
            touched: vec![
                "execute-demo".into(),
                "coordinate-x-20261101T000000Z".into(),
            ],
        }
    }

    fn withheld_text(inputs: &RedactInputs, text: &str) -> bool {
        let d = inputs
            .dispatcher
            .as_ref()
            .filter(|d| !dispatcher_shown(RedactionMode::Public, d.class));
        FreeText::new(inputs, "execute-demo", d).names_withheld(text)
    }

    #[test]
    fn free_text_naming_anything_not_public_is_withheld() {
        let i = inputs(true);
        for text in [
            "see coordinate-x-20261101T000000Z",
            "see COORDINATE-X-20261101t000000z",
            "see coord\u{200b}inate-x-20261101T000000Z",
            "see \u{ff43}oordinate-x-20261101T000000Z",
            "example/internal",
            "fix in Example/Internal.",
            "\u{ff45}\u{ff58}\u{ff41}\u{ff4d}\u{ff50}\u{ff4c}\u{ff45}\u{ff0f}internal",
            "see example/other#3",
            "the internal repo",
            "https://gitlab.com/example/tools/pull/1",
            "https://user@github.com/example/tools",
            "https://github.com/example/internal/pull/3",
            "secret-unit was done",
            "example/both",
        ] {
            assert!(withheld_text(&i, text), "{text:?}");
        }
        for text in [
            "example/tools",
            "see example/tools.",
            "https://github.com/example/tools/pull/12",
            "docs/plans/PLAN-x.md",
            "execute",
            "implementation",
            "execute-demo",
            "internally",
            "u",
        ] {
            assert!(!withheld_text(&i, text), "{text:?}");
        }
    }

    #[test]
    fn free_text_reads_a_github_link_by_its_repository_whatever_follows() {
        // Free text isn't published as a link, so the scan reads any
        // github.com link's repository rather than only a whole pull
        // request link: a link to an issue, a tree or the bare repository
        // of something not public still withholds the cell.
        let i = inputs(false);
        for text in [
            "see https://github.com/example/other/issues/1",
            "see https://github.com/example/other",
            "see https://github.com/example/other/tree/main for it",
            "https://github.com/example/both/pull/1/files",
        ] {
            assert!(withheld_text(&i, text), "{text:?}");
        }
        for text in [
            "see https://github.com/example/tools/issues/1",
            "https://github.com/example/tools",
        ] {
            assert!(!withheld_text(&i, text), "{text:?}");
        }
    }

    #[test]
    fn free_text_withholds_a_github_link_it_cant_read() {
        // A github.com link either reads as a public repository or
        // withholds the cell: punctuation glued to an unlisted repository's
        // name, a second link joined on, a dot segment or a `/` in the query
        // or the fragment can't hide it.
        let i = inputs(false);
        for text in [
            "see https://github.com/example/other, thanks",
            "see https://github.com/example/other; thanks",
            "see https://github.com/example/other: thanks",
            "see https://github.com/example/other! thanks",
            "see https://github.com/example/other? thanks",
            "see https://github.com/example/other.",
            "https://github.com/example/tools,https://github.com/example/other",
            "https://github.com/example/tools/../../example/other/x",
            "https://github.com/example/tools/pull/1?r=example/other",
            "https://github.com/example/tools/pull/1#example/other",
            "https://github.com/example",
            "https://github.com/",
        ] {
            assert!(withheld_text(&i, text), "{text:?}");
        }
        for text in [
            "see https://github.com/example/tools, thanks",
            "see https://github.com/example/tools; thanks",
            "see https://github.com/example/tools: thanks",
            "see https://github.com/example/tools! thanks",
            "see https://github.com/example/tools? thanks",
            "see https://github.com/example/tools.",
            "(see https://github.com/example/tools)",
            "[x](https://github.com/example/tools)",
            "https://github.com/example/tools/",
            "https://github.com/example/tools/issues/3",
            "https://github.com/example/tools/pull/1#issuecomment-9",
        ] {
            assert!(!withheld_text(&i, text), "{text:?}");
        }
    }

    #[test]
    fn free_text_withholds_a_github_link_with_a_second_name_in_its_path() {
        // A public link's path that goes on into punctuation and a second
        // name can't be blanked as the public repository: the name after
        // it would never be scanned.
        let i = inputs(false);
        for text in [
            "https://github.com/example/tools/pull/1,example/other",
            "https://github.com/example/tools/issues/3;example/other",
            "https://github.com/example/tools/tree/main:example/other",
        ] {
            assert!(withheld_text(&i, text), "{text:?}");
        }
        for text in [
            "https://github.com/example/tools/issues/3",
            "https://github.com/example/tools/issues/3, thanks",
            "https://github.com/example/tools/tree/main",
            "https://github.com/example/tools/pull/1/files",
            "https://github.com/example/tools/pull/1/files.",
            "https://github.com/example/tools/pull/1#issuecomment-9",
            "https://github.com/example/tools/blob/main/a~b%20c.md",
        ] {
            assert!(!withheld_text(&i, text), "{text:?}");
        }
    }

    #[test]
    fn free_text_holding_a_control_character_is_withheld() {
        // `--json` publishes a value as written, so the text the check reads
        // must be the text it publishes: a control or escape character could
        // carry a payload that stripping removes and the document keeps.
        let i = inputs(false);
        for text in [
            "see \u{1b}]8;;https://github.com/example/other\u{7}x\u{1b}]8;;\u{7}",
            "see \u{1b}]8;;https://github.com/example/other\u{1b}\\x\u{1b}]8;;\u{1b}\\",
            "see \u{1b}]8;;https://github.com/example/tools\u{7}x\u{1b}]8;;\u{7}",
            "see \u{1b}Pinternal\u{1b}\\ now",
            "a\u{1b}[31mb",
            "a\u{1b}b",
            "a\nb",
            "a\rb",
            "a\u{0}b",
            "a\u{7f}b",
            "a\u{80}b",
            "a\u{9d}b",
            "a\u{9f}b",
            "a\tb",
        ] {
            assert!(withheld_text(&i, text), "{text:?}");
        }
        for text in ["a b", "execute", "see example/tools"] {
            assert!(!withheld_text(&i, text), "{text:?}");
        }
    }

    #[test]
    fn free_text_holding_a_format_character_is_withheld() {
        // A format character can hide text the ASCII scan never reads, and
        // `--json` prints it as written.
        let i = inputs(false);
        let tags: String = "other"
            .chars()
            .map(|c| char::from_u32(0xE0000 + c as u32).unwrap())
            .collect();
        for text in [
            format!("example/{tags}"),
            "a\u{ad}b".to_string(),
            "a\u{600}b".to_string(),
            "a\u{200b}b".to_string(),
            "a\u{202e}b".to_string(),
            "a\u{2064}b".to_string(),
            "a\u{feff}b".to_string(),
            "a\u{fffb}b".to_string(),
            "a\u{1d173}b".to_string(),
            "a\u{e0001}b".to_string(),
            "a\u{2028}b".to_string(),
            "a\u{2029}b".to_string(),
        ] {
            assert!(withheld_text(&i, &text), "{text:?}");
        }
        assert!(!withheld_text(&i, "see example/tools"));
    }

    #[test]
    fn free_text_holding_anything_but_printable_ascii_is_withheld() {
        // A public cell shows only printable ASCII. Anything else could
        // render as a name the match never reads: an invisible character
        // splits it, a homoglyph misspells it, and a plain accent or
        // non-breaking space reads withheld by the same rule.
        let i = inputs(false);
        for text in [
            "see int\u{435}rnal",
            "see intern\u{430}l",
            "example/oth\u{435}r",
            "a\u{a0}b",
            "caf\u{e9}",
            "\u{ac00}\u{ac01}",
            "\u{ff45}",
        ] {
            assert!(withheld_text(&i, text), "{text:?}");
        }
        for text in [
            " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ",
            "[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~",
        ] {
            assert!(!withheld_text(&i, text), "{text:?}");
        }
    }

    #[test]
    fn free_text_holding_an_invisible_character_is_withheld() {
        // These render as nothing but aren't format characters, so the
        // match reads the name split while it renders whole.
        let i = inputs(false);
        for c in [
            '\u{fe0f}',
            '\u{e0100}',
            '\u{34f}',
            '\u{115f}',
            '\u{3164}',
            '\u{ffa0}',
            '\u{17b4}',
            '\u{180b}',
            '\u{2800}',
        ] {
            for text in [format!("example/oth{c}er"), format!("see int{c}ernal")] {
                assert!(withheld_text(&i, &text), "{text:?}");
            }
        }
        assert!(!withheld_text(&i, "see example/tools"));
    }

    #[test]
    fn a_shown_dispatchers_name_and_rows_are_not_withheld() {
        let i = inputs(false);
        assert!(!withheld_text(&i, "see coordinate-x-20261101T000000Z"));
        assert!(!withheld_text(&i, "secret-unit"));
        assert!(withheld_text(&i, "example/internal"));
    }

    #[test]
    fn words_match_only_whole() {
        assert!(contains_word("a internal b", "internal"));
        assert!(contains_word("internal", "internal"));
        assert!(contains_word("x/internal.md", "internal"));
        assert!(!contains_word("internals", "internal"));
        assert!(!contains_word("myinternal", "internal"));
        assert!(!contains_word("INTERNALS", "internal"));
        assert!(!contains_word("Internally", "internal"));
        assert!(contains_word("é internal", "internal"));
        assert!(!contains_word("", "x"));
        // A digit ends a word, and so does a case change in the text as
        // written, so a name joined to a number or into a camelCase word
        // still matches.
        for hay in [
            "internal2",
            "2internal",
            "my2internal3",
            "myInternal",
            "internalNotes",
            "MyINTERNALPlan",
            "INTERNALNotes",
        ] {
            assert!(contains_word(hay, "internal"), "{hay:?}");
        }
        // Any character that isn't an ASCII letter ends a word, so
        // markup and joining punctuation don't hide a name.
        for hay in [
            "_internal_",
            "__internal__",
            "~internal~",
            "internal-",
            "-internal",
            "my-internal",
            "internal_notes",
        ] {
            assert!(contains_word(hay, "internal"), "{hay:?}");
        }
    }

    #[test]
    fn free_text_naming_a_name_wrapped_in_punctuation_is_withheld() {
        let i = inputs(true);
        for name in ["internal", "coordinate-x-20261101T000000Z", "secret-unit"] {
            for text in [
                format!("see _{name}_"),
                format!("see {name}-"),
                format!("see -{name}"),
                format!("see ~{name}~"),
                format!("see __{name}__"),
                format!("see {name}_notes"),
                format!("see {name}."),
            ] {
                assert!(withheld_text(&i, &text), "{text:?}");
            }
        }
        for text in ["see example/tools", "internally", "see internals"] {
            assert!(!withheld_text(&i, text), "{text:?}");
        }
    }

    #[test]
    fn free_text_naming_a_name_next_to_a_digit_or_a_case_change_is_withheld() {
        // A person reads `internal` plainly in `internal2` or `myInternal`,
        // so a digit or a case change in the cell as written ends a word.
        let i = inputs(true);
        for name in ["internal", "coordinate-x-20261101T000000Z", "secret-unit"] {
            let mut capital = name.to_string();
            capital[..1].make_ascii_uppercase();
            for text in [
                format!("see {name}2"),
                format!("see 2{name}"),
                format!("see my{capital}"),
                format!("see {name}Notes"),
                format!("see My{}Plan", name.to_ascii_uppercase()),
            ] {
                assert!(withheld_text(&i, &text), "{text:?}");
            }
        }
        for text in [
            "see example/tools",
            "see internally",
            "see internals",
            "see Internally",
            "see INTERNALS",
        ] {
            assert!(!withheld_text(&i, text), "{text:?}");
        }
    }
}
