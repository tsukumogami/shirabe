//! Building a session section from the reader's results.
//!
//! Each fact carries the time of the record it comes from and that record's
//! source: the header and the log's events for `template`, `state`,
//! `last_write` and the `PLAN_DOC` document; the `context_added` event of
//! the key that holds it for a link or a produced pull request; the
//! coordinator's `record/holdings` row, dated by its manifest entry, for a
//! verified head. Nothing is stamped with the read's own time.
//!
//! Assembly withholds nothing. Beside the section it hands back what the
//! visibility classification reads: the repositories `pr_url` and `home_pr`
//! name, and the dispatcher's name with what its holdings name. Redaction
//! decides from those what a public document shows.

use std::collections::BTreeMap;

use koto_session_reader::engine::types::{producing_machine, Event, EventPayload};

use super::error::DashboardError;
use super::model::{DocumentEntry, Fact, PrEntry, SessionSection};
use super::schema::{
    AbsentReason, DocumentKind, ProducedKey, Relation, Source, UnreadableReason, Visibility,
};
use super::time::Timestamp;
use super::visibility::{
    holding_link, mention_of_link, mentions_of_holdings, trim_space, RepoMention,
};
use crate::koto_store::{
    CtxRead, LinkKind, LogRead, ManifestRead, NamesRead, SessionLog, SessionName, StoreReader,
    WalkError,
};

/// The context key of a coordinator's holdings.
pub const HOLDINGS_KEY: &str = "record/holdings";

/// Where the store is, as far as the machine check needs it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MachineCheck<'a> {
    /// This host's koto machine name.
    pub machine_name: &'a str,
    /// Whether the store is the cloud backend's local mirror, where a
    /// session that records no machine can't be this host's.
    pub mirror: bool,
}

/// A section as assembled, with what the visibility classification reads.
#[derive(Debug, Clone, PartialEq)]
pub struct Assembled {
    /// The section, every value as read. Its `visibility` is `unknown`
    /// until the classification sets it.
    pub section: SessionSection,
    /// What the session's `pr_url` and `home_pr` name: one mention per key
    /// that holds a value, unparseable for a value that can't be read.
    pub mentions: Vec<RepoMention>,
    /// The dispatcher, when the section names one.
    pub dispatcher: Option<DispatcherRead>,
}

/// What the read found of the session's dispatcher.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DispatcherRead {
    /// Its koto session name.
    pub name: SessionName,
    /// Every repository its `record/holdings` names: each holding's `repo`
    /// and the `owner/repo` of its pull request link. Empty when it has no
    /// holdings; `None` when the read failed.
    pub mentions: Option<Vec<RepoMention>>,
    /// Each holding's `unit`, `branch` and pull request link, as written.
    /// The free-text check matches them when the dispatcher is withheld.
    pub row_values: Vec<String>,
}

impl Assembled {
    fn bare(section: SessionSection) -> Assembled {
        Assembled {
            section,
            mentions: Vec::new(),
            dispatcher: None,
        }
    }
}

/// Assemble the section for session `name`, or `unknown_name` when it isn't
/// one of this host's sessions.
pub fn assemble_section<R: StoreReader + ?Sized>(
    reader: &R,
    name: &SessionName,
    host: &MachineCheck<'_>,
) -> Result<Assembled, DashboardError> {
    let unknown = || DashboardError::unknown_name(name.as_str());
    let log = match reader.session_log(name) {
        LogRead::Read(log) => log,
        LogRead::Missing => {
            if host.mirror || !reader.session_exists(name) {
                return Err(unknown());
            }
            return Ok(Assembled::bare(unreadable_section(
                name,
                UnreadableReason::LogMissing,
            )));
        }
        LogRead::Malformed => {
            if host.mirror {
                return Err(unknown());
            }
            return Ok(Assembled::bare(unreadable_section(
                name,
                UnreadableReason::LogMalformed,
            )));
        }
    };
    match producing_machine(&log.events) {
        Some(m) if m != host.machine_name => return Err(unknown()),
        None if host.mirror => return Err(unknown()),
        _ => {}
    }
    let Some(dated) = DatedLog::new(&log) else {
        return Ok(Assembled::bare(unreadable_section(
            name,
            UnreadableReason::LogMalformed,
        )));
    };

    let (dispatcher, dispatcher_name) = dispatcher_fact(reader, name, &dated);
    let assistant_session_id = assistant_fact(reader, name, &dated);
    let documents = documents_fact(&dated);
    let holdings = dispatcher_name.map(|d| read_holdings(reader, d));
    let mut mentions = Vec::new();
    let pull_requests = pull_requests_fact(
        reader,
        name,
        &dated,
        holdings.as_ref().map(|h| &h.holdings),
        &mut mentions,
    );

    let section = SessionSection {
        name: name.as_str().to_string(),
        visibility: Visibility::Unknown,
        template: template_fact(&dated),
        state: state_fact(&dated),
        last_write: Fact::value(dated.last_write, dated.last_write, Source::SessionLog),
        dispatcher,
        assistant_session_id,
        documents,
        pull_requests,
    };
    Ok(Assembled {
        section,
        mentions,
        dispatcher: holdings.map(|h| h.read),
    })
}

/// The section of a session whose log can't be read: its name and
/// visibility, and every fact null with `reason`.
pub fn unreadable_section(name: &SessionName, reason: UnreadableReason) -> SessionSection {
    SessionSection {
        name: name.as_str().to_string(),
        visibility: Visibility::Unknown,
        template: Fact::unreadable(reason, Source::SessionLog),
        state: Fact::unreadable(reason, Source::SessionLog),
        last_write: Fact::unreadable(reason, Source::SessionLog),
        dispatcher: Fact::unreadable(reason, Source::ContextKey),
        assistant_session_id: Fact::unreadable(reason, Source::ContextKey),
        documents: Fact::unreadable(reason, Source::SessionLog),
        pull_requests: Fact::unreadable(reason, Source::ContextKey),
    }
}

/// A parsed log whose every time parses.
struct DatedLog<'a> {
    log: &'a SessionLog,
    created: Timestamp,
    times: Vec<Timestamp>,
    last_write: Timestamp,
}

impl<'a> DatedLog<'a> {
    /// `None` when the header's or any event's time doesn't parse: the log
    /// is then malformed.
    fn new(log: &'a SessionLog) -> Option<DatedLog<'a>> {
        let created = Timestamp::parse(&log.header.created_at)?;
        let times = log
            .events
            .iter()
            .map(|e| Timestamp::parse(&e.timestamp))
            .collect::<Option<Vec<_>>>()?;
        let last_write = times.last().copied().unwrap_or(created);
        Some(DatedLog {
            log,
            created,
            times,
            last_write,
        })
    }

    fn events(&self) -> impl DoubleEndedIterator<Item = (&Event, Timestamp)> {
        self.log.events.iter().zip(self.times.iter().copied())
    }

    /// The time of the latest `context_added` event for `key`.
    fn key_written(&self, key: &str) -> Option<Timestamp> {
        self.events().rev().find_map(|(e, t)| match &e.payload {
            EventPayload::ContextAdded { key: k, .. } if k == key => Some(t),
            _ => None,
        })
    }
}

fn template_fact(log: &DatedLog<'_>) -> Fact<String> {
    let header = &log.log.header;
    match header
        .template_name
        .clone()
        .filter(|t| !t.is_empty())
        .or_else(|| {
            header
                .template_source_file
                .clone()
                .filter(|t| !t.is_empty())
        }) {
        Some(t) => Fact::value(t, log.created, Source::SessionLog),
        None => Fact::absent(AbsentReason::NotRecorded, Source::SessionLog),
    }
}

fn state_fact(log: &DatedLog<'_>) -> Fact<String> {
    // The rule of the crate's `derive_state_from_log`, keeping the event so
    // the state carries its time.
    let found = log.events().rev().find_map(|(e, t)| match &e.payload {
        EventPayload::Transitioned { to, .. }
        | EventPayload::DirectedTransition { to, .. }
        | EventPayload::Rewound { to, .. } => Some((to.clone(), t)),
        _ => None,
    });
    match found {
        Some((state, t)) => Fact::value(state, t, Source::SessionLog),
        None => Fact::absent(AbsentReason::NotRecorded, Source::SessionLog),
    }
}

/// The link of `kind` the section reads, among the `peers` a link
/// directory lists: the one written last by the log, the first in byte
/// order on a tie. Peers that fail the session-name check, or `accept`,
/// are left out. `None` when no peer is left.
fn pick_link(
    log: &DatedLog<'_>,
    kind: LinkKind,
    peers: &[String],
    accept: impl Fn(&str) -> bool,
) -> Option<(SessionName, Option<Timestamp>)> {
    let mut best: Option<(SessionName, Option<Timestamp>)> = None;
    for peer in peers {
        let Some(name) = SessionName::new(peer).filter(|n| accept(n.as_str())) else {
            continue;
        };
        let t = log.key_written(&kind.key(peer));
        let better = match &best {
            None => true,
            Some((_, bt)) => t > *bt,
        };
        if better {
            best = Some((name, t));
        }
    }
    best
}

/// The `dispatcher` fact, and the dispatcher's name when it passed every
/// check (only then is anything of the dispatcher's read).
///
/// A session that continues another keeps the dispatcher of the work it
/// continues, and a successor's own dispatched-by link can name its
/// predecessor rather than a dispatcher. So the read walks the session's
/// stretch ([`StoreReader::holder_chain`]) from the session back through
/// older members, sets aside every link to another member of the stretch,
/// and the first member with a link left names the dispatcher. That
/// member's log dates the link and its context holds the body. A session's
/// link to itself is kept, as before the walk: the document names it its
/// own dispatcher.
fn dispatcher_fact<R: StoreReader + ?Sized>(
    reader: &R,
    name: &SessionName,
    log: &DatedLog<'_>,
) -> (Fact<String>, Option<SessionName>) {
    let src = Source::ContextKey;
    let unreadable = |reason| (Fact::unreadable(reason, src), None);
    // Newest first. A chain that can't be read leaves the dispatcher
    // unread. The walk's error keeps no detail (WalkError carries only its
    // category), and every chain read is a read of members' logs, so the
    // reason given is the log's: it may name a log that parsed when the
    // fault was elsewhere in the walk. An unknown name (koto doesn't list the session, though its
    // log was just read) leaves the session on its own.
    let chain = match reader.holder_chain(name) {
        Ok(chain) => chain,
        Err(WalkError::Unreadable) => return unreadable(UnreadableReason::LogMalformed),
        Err(WalkError::UnknownName) => vec![name.clone()],
    };
    let older = match chain.iter().position(|m| m == name) {
        Some(at) => &chain[at..],
        None => std::slice::from_ref(name),
    };
    for member in older {
        let peers = match reader.links(member, LinkKind::DispatchedBy) {
            NamesRead::Unreadable => return unreadable(UnreadableReason::KeyFailsSchema),
            NamesRead::Absent => continue,
            NamesRead::Names(peers) => peers,
        };
        let peers: Vec<String> = peers
            .into_iter()
            .filter(|p| {
                (member == name && p == name.as_str())
                    || !chain.iter().any(|m| m.as_str() == p)
            })
            .collect();
        if peers.is_empty() {
            continue;
        }
        if member == name {
            return dispatcher_link(reader, member, log, &peers);
        }
        let member_log = match reader.session_log(member) {
            LogRead::Read(l) => l,
            LogRead::Missing => return unreadable(UnreadableReason::LogMissing),
            LogRead::Malformed => return unreadable(UnreadableReason::LogMalformed),
        };
        let Some(dated) = DatedLog::new(&member_log) else {
            return unreadable(UnreadableReason::LogMalformed);
        };
        return dispatcher_link(reader, member, &dated, &peers);
    }
    // koto v0.47.0's holder_chain carries no origin state, so shirabe can't
    // tell a session nothing dispatched from one that predates the record,
    // and R13 forbids "none" for the latter; tracked by
    // tsukumogami/koto#915. Until it does, neither "not recorded" nor
    // "predates the record" is derived here.
    (Fact::absent(AbsentReason::WaitsOnLaterWork, src), None)
}

/// The dispatcher `member`'s dispatched-by links name, among `peers`, with
/// `log` as `member`'s log: the link the log wrote last, its body checked
/// against its key, dated by the log's event or else the body's `at`.
fn dispatcher_link<R: StoreReader + ?Sized>(
    reader: &R,
    member: &SessionName,
    log: &DatedLog<'_>,
    peers: &[String],
) -> (Fact<String>, Option<SessionName>) {
    let src = Source::ContextKey;
    let Some((peer, event_time)) = pick_link(log, LinkKind::DispatchedBy, peers, |_| true) else {
        return (
            Fact::unreadable(UnreadableReason::KeyFailsSchema, src),
            None,
        );
    };
    // The link's body must name the same session its key does.
    let body = match reader.context(member, &LinkKind::DispatchedBy.key(peer.as_str())) {
        CtxRead::Value(bytes) => bytes,
        CtxRead::Absent => return (Fact::unreadable(UnreadableReason::RecordPending, src), None),
        CtxRead::Unreadable => {
            return (
                Fact::unreadable(UnreadableReason::KeyFailsSchema, src),
                None,
            )
        }
    };
    let Some(body) = serde_json::from_slice::<serde_json::Value>(&body)
        .ok()
        .filter(|b| b.get("session").and_then(|s| s.as_str()) == Some(peer.as_str()))
    else {
        return (
            Fact::unreadable(UnreadableReason::KeyFailsSchema, src),
            None,
        );
    };
    let at = body
        .get("at")
        .and_then(|a| a.as_str())
        .and_then(Timestamp::parse);
    match event_time.or(at) {
        Some(t) => (Fact::value(peer.as_str().to_string(), t, src), Some(peer)),
        None => (Fact::unreadable(UnreadableReason::RecordPending, src), None),
    }
}

/// The assistant session id an anchor's name carries:
/// `anchor-<id>` or `anchor-<id>-s<n>`.
pub fn anchor_id(anchor: &str) -> Option<&str> {
    let id = anchor.strip_prefix("anchor-")?;
    let id = match id.rsplit_once("-s") {
        Some((head, n)) if !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()) => head,
        _ => id,
    };
    (!id.is_empty()).then_some(id)
}

fn assistant_fact<R: StoreReader + ?Sized>(
    reader: &R,
    name: &SessionName,
    log: &DatedLog<'_>,
) -> Fact<String> {
    let src = Source::ContextKey;
    let peers = match reader.links(name, LinkKind::HeldBy) {
        NamesRead::Unreadable => return Fact::unreadable(UnreadableReason::KeyFailsSchema, src),
        NamesRead::Absent => return Fact::absent(AbsentReason::NotRecorded, src),
        NamesRead::Names(peers) if peers.is_empty() => {
            return Fact::absent(AbsentReason::NotRecorded, src)
        }
        NamesRead::Names(peers) => peers,
    };
    match pick_link(log, LinkKind::HeldBy, &peers, |p| anchor_id(p).is_some()) {
        None => Fact::unreadable(UnreadableReason::KeyFailsSchema, src),
        Some((_, None)) => Fact::unreadable(UnreadableReason::RecordPending, src),
        Some((anchor, Some(t))) => {
            let id = anchor_id(anchor.as_str()).unwrap_or_default().to_string();
            Fact::value(id, t, src)
        }
    }
}

/// A recorded document path as the document carries it: a relative path
/// as it is, an absolute or home-relative one reduced to its last
/// component, with whether it was reduced. `None` when nothing is left.
pub fn reduce_path(path: &str) -> Option<(String, bool)> {
    let absolute = path.starts_with('/')
        || path.starts_with('~')
        || path.starts_with('\\')
        || (path.len() >= 3
            && path.as_bytes()[0].is_ascii_alphabetic()
            && path.as_bytes()[1] == b':'
            && matches!(path.as_bytes()[2], b'\\' | b'/'));
    if !absolute {
        return Some((path.to_string(), false));
    }
    path.rsplit(['/', '\\'])
        .find(|c| !c.is_empty())
        .filter(|c| *c != "~" && *c != "." && *c != "..")
        .map(|c| (c.to_string(), true))
}

fn documents_fact(log: &DatedLog<'_>) -> Fact<Vec<DocumentEntry>> {
    let src = Source::SessionLog;
    let plan = log.events().find_map(|(e, t)| match &e.payload {
        EventPayload::WorkflowInitialized { variables, .. } => {
            Some((variables.get(ProducedKey::PlanDoc.as_str()).cloned(), t))
        }
        _ => None,
    });
    let mut entries = Vec::new();
    if let Some((Some(value), t)) = plan {
        let value = value.trim();
        if !value.is_empty() {
            let (path, path_reduced) = match reduce_path(value) {
                Some((p, reduced)) => (Fact::value(p, t, src), reduced),
                None => (
                    Fact::unreadable(UnreadableReason::KeyFailsSchema, src),
                    true,
                ),
            };
            entries.push(DocumentEntry {
                path,
                kind: Fact::value(DocumentKind::Plan, t, src),
                status: Fact::absent(AbsentReason::NotRecorded, src),
                path_reduced,
                source_key: ProducedKey::PlanDoc,
                relation: Relation::WorkedFrom,
            });
        }
    }
    let newest = entries
        .iter()
        .flat_map(|e| [e.path.recorded_at(), e.kind.recorded_at()])
        .flatten()
        .max()
        .copied();
    list_fact(entries, newest, log.last_write)
}

/// A produced list's own fact. A list with entries is composed by shirabe,
/// dated by the newest time among its entries' facts; an empty list (or
/// one with no dated fact) says what the log, as last written, records.
fn list_fact<T>(entries: Vec<T>, newest: Option<Timestamp>, last_write: Timestamp) -> Fact<Vec<T>> {
    match newest {
        Some(t) if !entries.is_empty() => Fact::value(entries, t, Source::Composed),
        _ => Fact::value(entries, last_write, Source::SessionLog),
    }
}

/// One row of a coordinator's `record/holdings`, as far as the section
/// reads it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HoldingRow {
    /// The URL of the row's `pull_request` (`[#n](URL)`), when it holds one.
    pub link: Option<String>,
    /// The row's `verified_head`, empty when none is recorded yet.
    pub verified_head: String,
}

/// What reading the dispatcher's holdings found.
#[derive(Debug, Clone, PartialEq)]
pub enum Holdings {
    /// The rows, and the manifest's time for the key when it has one.
    Rows(Vec<HoldingRow>, Option<Timestamp>),
    /// No `record/holdings` key.
    Absent,
    /// The key, or its manifest entry, can't be read or isn't the shape the
    /// coordinator writes.
    Unreadable,
}

/// Parse a `record/holdings` value: a JSON array of row objects.
pub fn parse_holdings(bytes: &[u8]) -> Option<Vec<HoldingRow>> {
    let v: serde_json::Value = serde_json::from_slice(bytes).ok()?;
    let rows = v.as_array()?;
    Some(
        rows.iter()
            .filter_map(|r| r.as_object())
            .map(|r| HoldingRow {
                link: r
                    .get("pull_request")
                    .and_then(|p| p.as_str())
                    .and_then(holding_link),
                verified_head: r
                    .get("verified_head")
                    .and_then(|h| h.as_str())
                    .unwrap_or("")
                    .to_string(),
            })
            .collect(),
    )
}

/// Each holding's `unit`, `branch` and pull request link that holds text.
pub fn holding_values(bytes: &[u8]) -> Vec<String> {
    let Ok(serde_json::Value::Array(rows)) = serde_json::from_slice::<serde_json::Value>(bytes)
    else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for row in rows.iter().filter_map(|r| r.as_object()) {
        for field in ["unit", "branch"] {
            if let Some(v) = row.get(field).and_then(|v| v.as_str()) {
                if !v.trim().is_empty() {
                    out.push(v.to_string());
                }
            }
        }
        if let Some(link) = row
            .get("pull_request")
            .and_then(|p| p.as_str())
            .and_then(|p| holding_link(p.trim()))
        {
            out.push(link);
        }
    }
    out
}

/// The dispatcher's holdings as the section reads them, and as the
/// classification does.
struct HoldingsRead {
    holdings: Holdings,
    read: DispatcherRead,
}

/// Read the dispatcher's `record/holdings` and its manifest entry. Done
/// whenever the session has a dispatcher, with or without pull requests;
/// the dispatcher's log is never opened.
fn read_holdings<R: StoreReader + ?Sized>(reader: &R, dispatcher: SessionName) -> HoldingsRead {
    let (holdings, mentions, row_values) = holdings_of(reader, &dispatcher);
    HoldingsRead {
        holdings,
        read: DispatcherRead {
            name: dispatcher,
            mentions,
            row_values,
        },
    }
}

/// What the holdings give the section, what they name, and their rows'
/// values. A failed read names nothing the classification can trust.
fn holdings_of<R: StoreReader + ?Sized>(
    reader: &R,
    dispatcher: &SessionName,
) -> (Holdings, Option<Vec<RepoMention>>, Vec<String>) {
    let failed = || (Holdings::Unreadable, None, Vec::new());
    let bytes = match reader.context(dispatcher, HOLDINGS_KEY) {
        CtxRead::Value(bytes) => Some(bytes),
        CtxRead::Absent => {
            // Still read the manifest entry, so the ledger covers the same
            // inputs whether or not the key exists yet.
            let _ = reader.manifest_entry(dispatcher, HOLDINGS_KEY);
            return (Holdings::Absent, Some(Vec::new()), Vec::new());
        }
        CtxRead::Unreadable => None,
    };
    let time = match reader.manifest_entry(dispatcher, HOLDINGS_KEY) {
        ManifestRead::Entry(v) => match v.get("created_at").and_then(|c| c.as_str()) {
            Some(c) => match Timestamp::parse(c) {
                Some(t) => Some(t),
                None => return failed(),
            },
            None => return failed(),
        },
        ManifestRead::NoEntry | ManifestRead::NoManifest => None,
        ManifestRead::Unreadable => return failed(),
    };
    let Some(bytes) = bytes else {
        return failed();
    };
    match (parse_holdings(&bytes), mentions_of_holdings(&bytes)) {
        (Some(rows), Some(mentions)) => (
            Holdings::Rows(rows, time),
            Some(mentions),
            holding_values(&bytes),
        ),
        _ => failed(),
    }
}

fn verified_head_fact(holdings: Option<&Holdings>, link: &str) -> Fact<String> {
    let src = Source::CoordinatorRecord;
    match holdings {
        None | Some(Holdings::Absent) => Fact::absent(AbsentReason::NotRecorded, src),
        Some(Holdings::Unreadable) => Fact::unreadable(UnreadableReason::KeyFailsSchema, src),
        Some(Holdings::Rows(rows, time)) => {
            let head = rows
                .iter()
                .find(|r| r.link.as_deref() == Some(link) && !r.verified_head.is_empty());
            match (head, time) {
                (Some(row), Some(t)) => Fact::value(row.verified_head.clone(), *t, src),
                _ => Fact::absent(AbsentReason::NotRecorded, src),
            }
        }
    }
}

/// What a produced pull-request key's value reads as.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LinkValue {
    /// Empty or only ASCII whitespace: the key names nothing.
    Empty,
    /// A link, as written apart from surrounding ASCII whitespace. It may hold
    /// control characters or an in-cell newline: the document carries it
    /// whole, JSON-encoded, and the human print strips what it shows.
    Link(String),
    /// Not a link: not UTF-8, longer than 2,048 bytes, or not `http(s)://`.
    Invalid,
}

/// Read a `pr_url` or `home_pr` value. It is trimmed by
/// [`trim_space`], the trim the classification reads the same value with,
/// so a value the classification can't read as a link isn't one here.
pub fn link_value(bytes: &[u8]) -> LinkValue {
    let Ok(text) = std::str::from_utf8(bytes) else {
        return LinkValue::Invalid;
    };
    let text = trim_space(text);
    if text.is_empty() {
        return LinkValue::Empty;
    }
    let ok = (text.starts_with("https://") || text.starts_with("http://")) && text.len() <= 2048;
    if ok {
        LinkValue::Link(text.to_string())
    } else {
        LinkValue::Invalid
    }
}

/// What a produced key's value names, for the classification: its
/// repository, unparseable for a value that can't be read or isn't text,
/// nothing for an empty one.
fn mention_of_value(read: &CtxRead) -> Option<RepoMention> {
    match read {
        CtxRead::Absent => None,
        CtxRead::Unreadable => Some(RepoMention::Unparseable),
        CtxRead::Value(bytes) => match std::str::from_utf8(bytes) {
            Ok(text) => mention_of_link(text),
            Err(_) => Some(RepoMention::Unparseable),
        },
    }
}

fn pull_requests_fact<R: StoreReader + ?Sized>(
    reader: &R,
    name: &SessionName,
    log: &DatedLog<'_>,
    holdings: Option<&Holdings>,
    mentions: &mut Vec<RepoMention>,
) -> Fact<Vec<PrEntry>> {
    let src = Source::ContextKey;
    let failed = |key: ProducedKey, reason: UnreadableReason| PrEntry {
        link: Fact::unreadable(reason, src),
        verified_head: Fact::unreadable(reason, Source::CoordinatorRecord),
        merged: Fact::absent(AbsentReason::WaitsOnLaterWork, src),
        source_key: key,
    };
    // Keys in byte order, so on equal write times the first one stays.
    let mut by_link: BTreeMap<String, (ProducedKey, Timestamp)> = BTreeMap::new();
    let mut unreadable = Vec::new();
    for key in [ProducedKey::HomePr, ProducedKey::PrUrl] {
        let read = reader.context(name, key.as_str());
        mentions.extend(mention_of_value(&read));
        let link = match read {
            CtxRead::Absent => continue,
            CtxRead::Unreadable => {
                unreadable.push(failed(key, UnreadableReason::KeyFailsSchema));
                continue;
            }
            CtxRead::Value(bytes) => match link_value(&bytes) {
                LinkValue::Empty => continue,
                LinkValue::Invalid => {
                    unreadable.push(failed(key, UnreadableReason::KeyFailsSchema));
                    continue;
                }
                LinkValue::Link(link) => link,
            },
        };
        let Some(t) = log.key_written(key.as_str()) else {
            // A value with no write event yet: koto writes the value, then
            // appends the event, so the write is still in progress.
            unreadable.push(failed(key, UnreadableReason::RecordPending));
            continue;
        };
        let keep = match by_link.get(&link) {
            None => true,
            Some((_, kept)) => t > *kept,
        };
        if keep {
            by_link.insert(link, (key, t));
        }
    }
    let mut entries: Vec<PrEntry> = by_link
        .into_iter()
        .map(|(link, (key, t))| PrEntry {
            verified_head: verified_head_fact(holdings, &link),
            link: Fact::value(link, t, src),
            merged: Fact::absent(AbsentReason::WaitsOnLaterWork, src),
            source_key: key,
        })
        .collect();
    entries.extend(unreadable);
    let newest = entries
        .iter()
        .flat_map(|e| [e.link.recorded_at(), e.verified_head.recorded_at()])
        .flatten()
        .max()
        .copied();
    list_fact(entries, newest, log.last_write)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_anchor_name_gives_its_assistant_session_id() {
        assert_eq!(anchor_id("anchor-abc-123"), Some("abc-123"));
        assert_eq!(anchor_id("anchor-abc-123-s2"), Some("abc-123"));
        assert_eq!(anchor_id("anchor-abc-sx"), Some("abc-sx"));
        assert_eq!(anchor_id("anchor-"), None);
        assert_eq!(anchor_id("coordinate-x"), None);
    }

    #[test]
    fn an_absolute_path_reduces_to_its_last_component() {
        assert_eq!(
            reduce_path("docs/plans/PLAN-x.md"),
            Some(("docs/plans/PLAN-x.md".into(), false))
        );
        assert_eq!(
            reduce_path("/home/u/w/docs/plans/PLAN-x.md"),
            Some(("PLAN-x.md".into(), true))
        );
        assert_eq!(
            reduce_path("~/w/PLAN-x.md"),
            Some(("PLAN-x.md".into(), true))
        );
        assert_eq!(
            reduce_path("C:\\w\\PLAN-x.md"),
            Some(("PLAN-x.md".into(), true))
        );
        assert_eq!(reduce_path("/"), None);
        assert_eq!(reduce_path("/a/.."), None);
    }

    #[test]
    fn a_link_value_must_be_one_http_line() {
        assert_eq!(
            link_value(b"https://github.com/a/b/pull/1\n"),
            LinkValue::Link("https://github.com/a/b/pull/1".into())
        );
        assert_eq!(link_value(b"  \n"), LinkValue::Empty);
        assert_eq!(link_value(b"/home/u/x"), LinkValue::Invalid);
        assert_eq!(
            link_value(b"https://a b"),
            LinkValue::Link("https://a b".into())
        );
        assert_eq!(
            link_value(b"https://a/\x1b[31mb\n"),
            LinkValue::Link("https://a/\x1b[31mb".into())
        );
        let long = format!("https://{}", "a".repeat(2041));
        assert_eq!(link_value(long.as_bytes()), LinkValue::Invalid);
        assert_eq!(link_value(&[0xff, 0xfe]), LinkValue::Invalid);
    }

    #[test]
    fn holdings_rows_parse_from_the_coordinators_shape() {
        let rows = parse_holdings(
            br#"[{"unit":"u","pull_request":"[#1](https://x/1)","verified_head":"abc"},
                 {"unit":"v","pull_request":"","verified_head":""}, 7]"#,
        )
        .unwrap();
        assert_eq!(
            rows,
            [
                HoldingRow {
                    link: Some("https://x/1".into()),
                    verified_head: "abc".into()
                },
                HoldingRow {
                    link: None,
                    verified_head: String::new()
                }
            ]
        );
        assert_eq!(parse_holdings(b"{}"), None);
    }
}
