//! Reading a koto run's event log straight from koto's session store.
//!
//! The log is read through koto's own read-only session reader
//! (`koto-session-reader`), from the sessions directory koto's rule names:
//! `$KOTO_SESSIONS_BASE` when it is set, else `$KOTO_HOME/sessions`, or
//! `~/.koto/sessions` when `KOTO_HOME` is unset, which holds the directory `koto session dir <name>` prints. The reader
//! opens a log without following a link and without waiting on a FIFO,
//! refuses anything that isn't a regular file, and refuses a store whose
//! layout marker names a layout it doesn't read. Nothing here writes to the
//! store, takes a lock on it, or runs koto.
//!
//! This module is the one place shirabe reads koto's store through the
//! reader crate. A later reader of koto sessions belongs here too, so the
//! rest of the binary sees only the plain values it returns.

use std::path::Path;
use std::sync::mpsc;
use std::time::Duration;

use koto_session_reader::engine::types::{Event, EventPayload, StateFileHeader};
use koto_session_reader::session::state_file_name;
use koto_session_reader::session::validate::validate_session_id;
use koto_session_reader::source::{
    read_session_events, sessions_dir, LocalDirSource, SessionSource,
};

/// The largest log the hooks and `question ruling` read. A log larger than
/// this isn't read at all, so a read stays bounded in memory and in time.
pub const LOG_READ_CAP: u64 = 64 * 1024 * 1024;

/// What a run's event log says, as far as the compaction hooks need it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RunLog {
    /// The header's `execution_dir`: the directory the run started in.
    /// `None` when the header records none, or it isn't UTF-8.
    pub execution_dir: Option<String>,
    /// Every event in the log, oldest first.
    pub events: Vec<RunEvent>,
}

/// One event of a run's log.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RunEvent {
    /// The event's seq, from 1.
    pub seq: u64,
    /// The event's type, as the log names it (`transitioned`,
    /// `context_added`, ...).
    pub kind: String,
    /// Who wrote the key, for a `context_added` event that records it.
    pub writer: Option<String>,
    /// The directory an `execution_dir_changed` event (or, in a log written
    /// before koto renamed it, an `execution_anchor_rebound` event) set the
    /// run to. `None` for every other event, and when the path isn't UTF-8.
    pub rebound_to: Option<String>,
}

/// The log of koto session `ks`, read from the sessions directory koto's own
/// rule names. `None` when the directory can't be named, the store's layout
/// isn't one the reader reads, the log is missing, a link, not a regular
/// file, over [`LOG_READ_CAP`] or malformed, `ks` isn't a session name, or
/// the read doesn't finish within `timeout`. A zero `timeout` reads nothing.
pub fn read_run_log(ks: &str, timeout: Duration) -> Option<RunLog> {
    if timeout.is_zero() {
        return None;
    }
    let dir = sessions_dir(None).ok()?;
    read_in(&dir, ks, timeout)
}

/// Why a session's log wasn't read.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LogUnread {
    /// Over [`LOG_READ_CAP`].
    TooLarge,
    /// The read didn't finish in the time it was given.
    TimedOut,
    /// Anything else: missing, malformed, not a regular file.
    Unreadable,
}

/// When a coordinate run last dispatched a unit, as its log tells it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Dispatched {
    /// The time of the latest evidence at the run's `dispatch` state that
    /// names the unit's topic.
    At(String),
    /// The log holds none, so the unit is taken as carried in from an earlier
    /// run, which dispatched it before this one started: the run's own start.
    /// A first dispatch the run hasn't recorded yet reads the same.
    BeforeStart(String),
}

/// When the coordinate run `ks` last dispatched the unit `topic`, read as
/// `up_decision` in `skills/coordinate/scripts/unit-prs.sh` reads it, so the
/// two agree on which words came after a dispatch. The times are as the log
/// writes them, unchecked. The log is read under [`read_run_log`]'s rules.
pub fn read_dispatched(ks: &str, topic: &str, timeout: Duration) -> Result<Dispatched, LogUnread> {
    let dir = sessions_dir(None).map_err(|_| LogUnread::Unreadable)?;
    let topic = topic.to_string();
    read_log_in(&dir, ks, timeout, move |header, events| {
        dispatched_of(header, events, &topic)
    })
}

fn dispatched_of(header: StateFileHeader, events: Vec<Event>, topic: &str) -> Dispatched {
    let latest = events.into_iter().rev().find(|e| {
        matches!(&e.payload, EventPayload::EvidenceSubmitted { state, fields, .. }
            if state == "dispatch"
                && fields.get("topic").and_then(|t| t.as_str()) == Some(topic))
    });
    match latest {
        Some(e) => Dispatched::At(e.timestamp),
        None => Dispatched::BeforeStart(header.created_at),
    }
}

/// [`read_run_log`] in the sessions directory `sessions_dir`.
fn read_in(sessions_dir: &Path, ks: &str, timeout: Duration) -> Option<RunLog> {
    read_log_in(sessions_dir, ks, timeout, run_log_of).ok()
}

/// What `of` makes of the log of `ks` in the sessions directory
/// `sessions_dir`, under [`read_run_log`]'s rules.
///
/// The read runs on its own thread and its result comes back over a channel.
/// A read still going at `timeout` is given up on and its thread left to
/// finish on its own; the process that asked exits soon after.
fn read_log_in<T: Send + 'static>(
    sessions_dir: &Path,
    ks: &str,
    timeout: Duration,
    of: impl FnOnce(StateFileHeader, Vec<Event>) -> T + Send + 'static,
) -> Result<T, LogUnread> {
    if timeout.is_zero() {
        return Err(LogUnread::TimedOut);
    }
    validate_session_id(ks).map_err(|_| LogUnread::Unreadable)?;
    let source = LocalDirSource::new(sessions_dir).map_err(|_| LogUnread::Unreadable)?;
    let path = source.session_dir(ks).join(state_file_name(ks));
    // Only the size is decided here; the reader refuses a link, a
    // non-regular file and a FIFO itself.
    let meta = std::fs::symlink_metadata(&path).map_err(|_| LogUnread::Unreadable)?;
    if meta.len() > LOG_READ_CAP {
        return Err(LogUnread::TooLarge);
    }
    let ks = ks.to_string();
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let read = read_session_events(&source, &ks)
            .ok()
            .map(|(header, events)| of(header, events));
        let _ = tx.send(read);
    });
    match rx.recv_timeout(timeout) {
        Ok(read) => read.ok_or(LogUnread::Unreadable),
        Err(mpsc::RecvTimeoutError::Timeout) => Err(LogUnread::TimedOut),
        // The reading thread died without an answer.
        Err(mpsc::RecvTimeoutError::Disconnected) => Err(LogUnread::Unreadable),
    }
}

fn run_log_of(header: StateFileHeader, events: Vec<Event>) -> RunLog {
    RunLog {
        execution_dir: header
            .execution_dir
            .and_then(|d| d.into_os_string().into_string().ok()),
        events: events.into_iter().map(run_event_of).collect(),
    }
}

fn run_event_of(event: Event) -> RunEvent {
    let (writer, rebound_to) = match event.payload {
        EventPayload::ContextAdded { writer, .. } => (writer, None),
        EventPayload::ExecutionAnchorRebound { to, .. } => {
            (None, to.into_os_string().into_string().ok())
        }
        // The pinned reader predates `execution_dir_changed` and keeps its
        // payload as raw JSON.
        EventPayload::Unknown {
            type_name,
            raw_payload,
        } if type_name == "execution_dir_changed" => (
            None,
            raw_payload
                .get("to")
                .and_then(|t| t.as_str())
                .map(str::to_string),
        ),
        _ => (None, None),
    };
    RunEvent {
        seq: event.seq,
        kind: event.event_type,
        writer,
        rebound_to,
    }
}

// ---------------------------------------------------------------------------
// The dashboard's read seam
// ---------------------------------------------------------------------------
//
// `shirabe dashboard` reads koto's store through `StoreReader`, whose one
// implementation, `KotoReader`, sits over a small file-access layer. The
// production layer (`ProductionAccess`) opens every file through the crate's
// hardened `read_store_file`, contained in the sessions directory and
// refusing a final-component symlink, a FIFO and anything over its cap; the
// stand-in (`FixtureAccess`) reads a fixture directory the same way with
// plain reads, logs every call, and can fail one read or change the store
// at the recheck. Every read records a ledger entry (see
// `crate::dashboard::ledger`), so the two give the same `change_token` for
// the same store.
//
// The three walks over the store (the session names with a prefix, a
// holder's succession chain and a holder's reports) are koto's crate's own
// (`names_with_prefix`, `holder_chain`, `reports`), run over a
// `LocalDirSource` on the same sessions directory. shirabe has no walk of
// its own. A walk opens its files inside the crate, so its ledger entry is
// what it answered, and the recheck runs it again (see `run_walk`).

use std::cell::{Cell, RefCell};
use std::io;
use std::path::PathBuf;

use koto_session_reader::chain::{
    holder_chain as crate_holder_chain, names_with_prefix, reports as crate_reports, ChainOptions,
    ReadError, ReportsOptions,
};
use koto_session_reader::engine::persistence::parse_state_log;
use koto_session_reader::fs_read::{read_store_file, ReadMode};
use koto_session_reader::session::validate::validate_context_key;
use koto_session_reader::source::{check_layout, resolve_sessions_dir, BackendKind, CTX_DIR};

use crate::dashboard::ledger::{
    digest, manifest_key_digest, names_digest, Cut, Entry, EntryKind, FileStat, Ledger, Recheck,
    WalkKind,
};

/// The most a state log may hold for the dashboard read.
pub const DASHBOARD_LOG_CAP: u64 = 64 * 1024 * 1024;
/// The most a log's header, or any one of its lines, may hold.
pub const LINE_CAP: usize = 1024 * 1024;
/// The most a context value, link body or manifest may hold.
pub const CONTEXT_CAP: u64 = 1024 * 1024;
/// The most koto's config file may hold.
pub const CONFIG_CAP: u64 = 1024 * 1024;

/// What the access layer found at a path.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Fetch<T> {
    /// The thing itself, with the stat taken just before it was read.
    Found(T, FileStat),
    /// Nothing at the path, or a missing directory on the way to it.
    Absent,
    /// Something there that the read refuses, with a fixed category and its
    /// stat when one could be taken.
    Refused(&'static str, Option<FileStat>),
}

/// The file reads the dashboard makes, relative to the sessions directory.
/// The recheck half comes from [`Recheck`].
pub trait FileAccess: Recheck {
    /// Read the file at `rel`, at most `cap` bytes.
    fn read(&self, rel: &str, cap: u64) -> Fetch<Vec<u8>>;
    /// The names in the directory at `rel`, sorted, leaving out lock files
    /// (`*.lock`) and dot-names (koto's staging entries).
    fn list(&self, rel: &str) -> Fetch<Vec<String>>;
    /// Whether a directory is at `rel`, opening nothing.
    fn dir_exists(&self, rel: &str) -> bool;
    /// Run one of koto's crate walks over the same sessions directory.
    fn walk(&self, walk: &WalkKind) -> Result<WalkRead, WalkError>;
    /// Called once, after assembly and before the recheck's first stat.
    fn begin_recheck(&self) {}
}

impl<T: FileAccess + ?Sized> Recheck for &T {
    fn restat(&self, rel: &str) -> Result<Option<FileStat>, &'static str> {
        (**self).restat(rel)
    }
    fn reread(&self, rel: &str, cap: u64) -> Result<Option<Vec<u8>>, &'static str> {
        (**self).reread(rel, cap)
    }
    fn relist(&self, rel: &str) -> Result<Option<Vec<String>>, &'static str> {
        (**self).relist(rel)
    }
    fn rewalk(&self, walk: &WalkKind) -> Result<[u8; 32], &'static str> {
        (**self).rewalk(walk)
    }
}

impl<T: FileAccess + ?Sized> FileAccess for &T {
    fn read(&self, rel: &str, cap: u64) -> Fetch<Vec<u8>> {
        (**self).read(rel, cap)
    }
    fn list(&self, rel: &str) -> Fetch<Vec<String>> {
        (**self).list(rel)
    }
    fn dir_exists(&self, rel: &str) -> bool {
        (**self).dir_exists(rel)
    }
    fn walk(&self, walk: &WalkKind) -> Result<WalkRead, WalkError> {
        (**self).walk(walk)
    }
    fn begin_recheck(&self) {
        (**self).begin_recheck()
    }
}

/// Why one of koto's crate walks gave no answer. Neither carries a path or
/// a byte of the store: the crate's own error names a path, and it is
/// dropped here.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WalkError {
    /// Something the walk can't do without couldn't be read, the store's
    /// layout among them.
    Unreadable,
    /// No session of the name the walk started from, or a name koto keeps
    /// for a session it set aside (one holding `~`).
    UnknownName,
}

impl WalkError {
    /// The fixed category the ledger records for the failure.
    pub fn category(self) -> &'static str {
        match self {
            WalkError::Unreadable => "unreadable",
            WalkError::UnknownName => "unknown name",
        }
    }
}

impl From<ReadError> for WalkError {
    fn from(e: ReadError) -> WalkError {
        match e {
            ReadError::UnknownName(_) | ReadError::InvalidName => WalkError::UnknownName,
            // `Unreadable` names a path, and the type is non-exhaustive:
            // whatever else it says, the walk didn't answer.
            _ => WalkError::Unreadable,
        }
    }
}

/// What one walk answered: the names it gave, unchecked and in the crate's
/// order, and the digest the ledger records.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WalkRead {
    /// For a chain walk, the members of the holder's stretch, oldest first;
    /// for the others, the names by name.
    pub names: Vec<String>,
    /// The SHA-256 of the crate's whole answer as JSON: the names with every
    /// state it reports (whether it is complete, why it stopped, the
    /// session ids that joined the members, a holder's record state and
    /// unverified count). Any of those moving changes it.
    pub sha: [u8; 32],
}

fn json_digest(v: &impl serde::Serialize) -> [u8; 32] {
    // Each answer is plain strings, numbers and enums: serializing can't
    // fail, and an empty digest input would still differ from any answer.
    digest(&serde_json::to_vec(v).unwrap_or_default())
}

/// Run `walk` through koto's crate over `src`, within the crate's default
/// limits.
pub fn run_walk(src: &LocalDirSource, walk: &WalkKind) -> Result<WalkRead, WalkError> {
    match walk {
        WalkKind::Names { prefix } => {
            let listing = names_with_prefix(src, prefix)?;
            Ok(WalkRead {
                names: listing.names.iter().map(|n| n.name.clone()).collect(),
                sha: json_digest(&listing),
            })
        }
        WalkKind::Chain { holder } => {
            let chain = crate_holder_chain(src, &[holder.as_str()], ChainOptions::default())?;
            // One name asked about gives one stretch, unless the budget ran
            // out before it was read; then there's no answer.
            let stretch = chain.stretches.first().ok_or(WalkError::Unreadable)?;
            Ok(WalkRead {
                names: stretch.members.iter().map(|m| m.name.clone()).collect(),
                sha: json_digest(&chain),
            })
        }
        WalkKind::Reports { holder } => {
            let read = crate_reports(src, holder, ReportsOptions::default())?;
            Ok(WalkRead {
                names: read.reports.iter().map(|r| r.name.clone()).collect(),
                sha: json_digest(&read),
            })
        }
    }
}

/// The stat the ledger compares, of `path` itself (a final symlink is not
/// followed).
fn lstat(path: &Path) -> Result<Option<FileStat>, &'static str> {
    use std::os::unix::fs::MetadataExt;
    match std::fs::symlink_metadata(path) {
        Ok(m) => Ok(Some(FileStat {
            len: m.len(),
            mtime: (m.mtime(), m.mtime_nsec()),
            ctime: (m.ctime(), m.ctime_nsec()),
            ino: m.ino(),
            dev: m.dev(),
            mode: m.mode(),
        })),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(io_category(&e)),
    }
}

/// The fixed category of a refused read. The same rules sort the crate's
/// refusals and the stand-in's, so both record the same ledger entry.
fn io_category(err: &io::Error) -> &'static str {
    if err.raw_os_error() == Some(libc::ELOOP) {
        return "symlink";
    }
    if err.raw_os_error() == Some(libc::ENOTDIR) {
        return "not a directory";
    }
    match err.kind() {
        io::ErrorKind::InvalidInput => "not a regular file",
        io::ErrorKind::InvalidData => "too large",
        io::ErrorKind::PermissionDenied if err.raw_os_error().is_none() => "outside the store",
        io::ErrorKind::PermissionDenied => "permission denied",
        _ => "io error",
    }
}

fn is_symlink(st: &FileStat) -> bool {
    st.mode & (libc::S_IFMT as u32) == libc::S_IFLNK as u32
}

fn is_dir(st: &FileStat) -> bool {
    st.mode & (libc::S_IFMT as u32) == libc::S_IFDIR as u32
}

fn is_regular(st: &FileStat) -> bool {
    st.mode & (libc::S_IFMT as u32) == libc::S_IFREG as u32
}

/// Check every directory on the way to `rel` under `root`: each must be a
/// real directory, not a symlink to one. `None` when the walk can go on.
fn walk_parents<T>(root: &Path, rel: &str) -> Option<Fetch<T>> {
    let mut dir = root.to_path_buf();
    let mut parts: Vec<&str> = rel.split('/').collect();
    parts.pop();
    for part in parts {
        dir.push(part);
        match lstat(&dir) {
            Ok(None) => return Some(Fetch::Absent),
            Err(c) => return Some(Fetch::Refused(c, None)),
            Ok(Some(st)) if is_symlink(&st) => return Some(Fetch::Refused("symlink", None)),
            Ok(Some(st)) if !is_dir(&st) => return Some(Fetch::Refused("not a directory", None)),
            Ok(Some(_)) => {}
        }
    }
    None
}

/// List the directory at `rel` under `root`, as [`FileAccess::list`] says.
fn list_dir(root: &Path, rel: &str) -> Fetch<Vec<String>> {
    if let Some(stop) = walk_parents(root, rel) {
        return stop;
    }
    let path = root.join(rel);
    let st = match lstat(&path) {
        Ok(None) => return Fetch::Absent,
        Err(c) => return Fetch::Refused(c, None),
        Ok(Some(st)) => st,
    };
    if is_symlink(&st) {
        return Fetch::Refused("symlink", Some(st));
    }
    if !is_dir(&st) {
        return Fetch::Refused("not a directory", Some(st));
    }
    let entries = match std::fs::read_dir(&path) {
        Ok(entries) => entries,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Fetch::Absent,
        Err(e) => return Fetch::Refused(io_category(&e), Some(st)),
    };
    let mut names = Vec::new();
    for entry in entries {
        let Ok(entry) = entry else {
            return Fetch::Refused("io error", Some(st));
        };
        let Ok(name) = entry.file_name().into_string() else {
            continue;
        };
        if name.starts_with('.') || name.ends_with(".lock") {
            continue;
        }
        names.push(name);
    }
    names.sort();
    Fetch::Found(names, st)
}

fn fetch_to_recheck<T>(f: Fetch<T>) -> Result<Option<T>, &'static str> {
    match f {
        Fetch::Found(v, _) => Ok(Some(v)),
        Fetch::Absent => Ok(None),
        Fetch::Refused(c, _) => Err(c),
    }
}

/// The production access layer: the crate's hardened read, contained in
/// the sessions directory.
pub struct ProductionAccess {
    root: PathBuf,
}

impl ProductionAccess {
    /// Reads under the sessions directory `root`.
    pub fn new(root: impl Into<PathBuf>) -> ProductionAccess {
        ProductionAccess { root: root.into() }
    }

    fn read_file(&self, rel: &str, cap: u64) -> Fetch<Vec<u8>> {
        if let Some(stop) = walk_parents(&self.root, rel) {
            return stop;
        }
        let path = self.root.join(rel);
        let st = match lstat(&path) {
            Ok(None) => return Fetch::Absent,
            Err(c) => return Fetch::Refused(c, None),
            Ok(Some(st)) => st,
        };
        match read_store_file(&path, cap, ReadMode::InStore { root: &self.root }) {
            Ok(bytes) => Fetch::Found(bytes, st),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Fetch::Absent,
            Err(e) => Fetch::Refused(io_category(&e), Some(st)),
        }
    }

    /// The crate's source over the sessions directory, opened anew for each
    /// walk so a layout marker changed during the read fails the rewalk.
    /// The template cache is koto's own; none of the three walks opens a
    /// template.
    fn walk_source(&self) -> Result<LocalDirSource, WalkError> {
        LocalDirSource::new(&self.root).map_err(|_| WalkError::Unreadable)
    }
}

impl Recheck for ProductionAccess {
    fn restat(&self, rel: &str) -> Result<Option<FileStat>, &'static str> {
        lstat(&self.root.join(rel))
    }
    fn reread(&self, rel: &str, cap: u64) -> Result<Option<Vec<u8>>, &'static str> {
        fetch_to_recheck(self.read_file(rel, cap))
    }
    fn relist(&self, rel: &str) -> Result<Option<Vec<String>>, &'static str> {
        fetch_to_recheck(list_dir(&self.root, rel))
    }
    fn rewalk(&self, walk: &WalkKind) -> Result<[u8; 32], &'static str> {
        self.walk(walk).map(|r| r.sha).map_err(WalkError::category)
    }
}

impl FileAccess for ProductionAccess {
    fn read(&self, rel: &str, cap: u64) -> Fetch<Vec<u8>> {
        self.read_file(rel, cap)
    }
    fn list(&self, rel: &str) -> Fetch<Vec<String>> {
        list_dir(&self.root, rel)
    }
    fn dir_exists(&self, rel: &str) -> bool {
        matches!(lstat(&self.root.join(rel)), Ok(Some(st)) if is_dir(&st))
    }
    fn walk(&self, walk: &WalkKind) -> Result<WalkRead, WalkError> {
        run_walk(&self.walk_source()?, walk)
    }
}

/// A change the stand-in applies to its fixture directory at the recheck.
pub type FixtureChange = Box<dyn FnOnce(&Path)>;

/// The stand-in access layer for tests: plain reads of a fixture sessions
/// directory, with the production layer's refusals (a symlink, anything
/// but a regular file, anything over the cap), and a log of every call:
/// `read <rel>`, `absent <rel>`, `list <rel>` and `walk <rel>` while the
/// document is assembled, then `recheck`, then `stat <rel>`, `hash <rel>`,
/// `list <rel>` and `walk <rel>` for the recheck. A `dir_exists` probe logs
/// `stat <rel>`. A walk's `<rel>` is the path its ledger entry is keyed by
/// ([`WalkKind::path`]).
///
/// Walks run through koto's crate over the fixture directory, as the
/// production layer's do, with koto's template cache set to a path inside
/// the fixture so a test never reads the operator's real cache.
#[doc(hidden)]
pub struct FixtureAccess {
    root: PathBuf,
    calls: RefCell<Vec<String>>,
    fail: RefCell<Option<String>>,
    change: RefCell<Option<FixtureChange>>,
    after_read: RefCell<Option<(String, FixtureChange)>>,
    rechecking: Cell<bool>,
}

impl FixtureAccess {
    /// A stand-in over the fixture sessions directory `root`.
    pub fn new(root: impl Into<PathBuf>) -> FixtureAccess {
        FixtureAccess {
            root: root.into(),
            calls: RefCell::new(Vec::new()),
            fail: RefCell::new(None),
            change: RefCell::new(None),
            after_read: RefCell::new(None),
            rechecking: Cell::new(false),
        }
    }

    /// Apply `change` to the fixture directory right after the assembly
    /// read of `rel`, so it lands between two of the read's own reads.
    pub fn change_after_read(&self, rel: &str, change: impl FnOnce(&Path) + 'static) {
        *self.after_read.borrow_mut() = Some((rel.to_string(), Box::new(change)));
    }

    /// Run the pending after-read change if `rel` is its path.
    fn after(&self, rel: &str) {
        let due = matches!(&*self.after_read.borrow(), Some((at, _)) if at == rel);
        if due {
            if let Some((_, change)) = self.after_read.borrow_mut().take() {
                self.log(format!("change after {rel}"));
                change(&self.root);
            }
        }
    }

    /// Make the read of `rel` fail, as an I/O error would.
    pub fn fail_read(&self, rel: &str) {
        *self.fail.borrow_mut() = Some(rel.to_string());
    }

    /// Apply `change` to the fixture directory when the recheck begins,
    /// after every assembly read.
    pub fn change_at_recheck(&self, change: impl FnOnce(&Path) + 'static) {
        *self.change.borrow_mut() = Some(Box::new(change));
    }

    /// Every call so far, in order.
    pub fn calls(&self) -> Vec<String> {
        self.calls.borrow().clone()
    }

    fn log(&self, line: String) {
        self.calls.borrow_mut().push(line);
    }

    fn plain_read(&self, rel: &str, cap: u64) -> Fetch<Vec<u8>> {
        if let Some(stop) = walk_parents(&self.root, rel) {
            return stop;
        }
        let path = self.root.join(rel);
        let st = match lstat(&path) {
            Ok(None) => return Fetch::Absent,
            Err(c) => return Fetch::Refused(c, None),
            Ok(Some(st)) => st,
        };
        if is_symlink(&st) {
            return Fetch::Refused("symlink", Some(st));
        }
        if !is_regular(&st) {
            return Fetch::Refused("not a regular file", Some(st));
        }
        if st.len > cap {
            return Fetch::Refused("too large", Some(st));
        }
        match std::fs::read(&path) {
            Ok(bytes) if bytes.len() as u64 > cap => Fetch::Refused("too large", Some(st)),
            Ok(bytes) => Fetch::Found(bytes, st),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Fetch::Absent,
            Err(e) => Fetch::Refused(io_category(&e), Some(st)),
        }
    }

    /// Run `walk` through koto's crate over the fixture directory.
    fn plain_walk(&self, walk: &WalkKind) -> Result<WalkRead, WalkError> {
        let src = LocalDirSource::new(&self.root)
            .map_err(|_| WalkError::Unreadable)?
            .with_template_cache(self.root.join(FIXTURE_TEMPLATE_CACHE));
        run_walk(&src, walk)
    }
}

/// Where the stand-in tells koto's crate its template cache is, under the
/// fixture sessions directory. A dot-name, so no walk lists it as a session.
const FIXTURE_TEMPLATE_CACHE: &str = ".fixture-template-cache";

impl Recheck for FixtureAccess {
    fn restat(&self, rel: &str) -> Result<Option<FileStat>, &'static str> {
        self.log(format!("stat {rel}"));
        lstat(&self.root.join(rel))
    }
    fn reread(&self, rel: &str, cap: u64) -> Result<Option<Vec<u8>>, &'static str> {
        self.log(format!("hash {rel}"));
        fetch_to_recheck(self.plain_read(rel, cap))
    }
    fn relist(&self, rel: &str) -> Result<Option<Vec<String>>, &'static str> {
        self.log(format!("list {rel}"));
        fetch_to_recheck(list_dir(&self.root, rel))
    }
    fn rewalk(&self, walk: &WalkKind) -> Result<[u8; 32], &'static str> {
        self.log(format!("walk {}", walk.path()));
        self.plain_walk(walk)
            .map(|r| r.sha)
            .map_err(WalkError::category)
    }
}

impl FileAccess for FixtureAccess {
    fn read(&self, rel: &str, cap: u64) -> Fetch<Vec<u8>> {
        if self.fail.borrow().as_deref() == Some(rel) {
            self.log(format!("read {rel}"));
            return Fetch::Refused("io error", lstat(&self.root.join(rel)).ok().flatten());
        }
        let got = self.plain_read(rel, cap);
        let verb = if matches!(got, Fetch::Absent) {
            "absent"
        } else {
            "read"
        };
        self.log(format!("{verb} {rel}"));
        self.after(rel);
        got
    }
    fn list(&self, rel: &str) -> Fetch<Vec<String>> {
        let got = list_dir(&self.root, rel);
        let verb = if matches!(got, Fetch::Absent) {
            "absent"
        } else {
            "list"
        };
        self.log(format!("{verb} {rel}"));
        self.after(rel);
        got
    }
    fn dir_exists(&self, rel: &str) -> bool {
        self.log(format!("stat {rel}"));
        matches!(lstat(&self.root.join(rel)), Ok(Some(st)) if is_dir(&st))
    }
    fn walk(&self, walk: &WalkKind) -> Result<WalkRead, WalkError> {
        let rel = walk.path();
        self.log(format!("walk {rel}"));
        let got = self.plain_walk(walk);
        self.after(&rel);
        got
    }
    fn begin_recheck(&self) {
        if self.rechecking.replace(true) {
            return;
        }
        self.log("recheck".to_string());
        if let Some(change) = self.change.borrow_mut().take() {
            change(&self.root);
        }
    }
}

/// A koto session name that passed koto's session-name check, so it is a
/// single path component and safe to build a path from.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct SessionName(String);

impl SessionName {
    /// `name`, when it passes koto's check: a letter first, then letters,
    /// digits, `.`, `_`, `-` and `~`. That rules out `/`, `.` and `..`.
    pub fn new(name: &str) -> Option<SessionName> {
        if validate_session_id(name).is_err() || name.contains('/') || name.contains('\0') {
            return None;
        }
        Some(SessionName(name.to_string()))
    }

    /// The name.
    pub fn as_str(&self) -> &str {
        &self.0
    }

    /// The session's log, relative to the sessions directory.
    pub fn log_path(&self) -> String {
        format!("{}/{}", self.0, state_file_name(&self.0))
    }

    /// The path of context key `key` (already checked) in this session.
    fn ctx_path(&self, key: &str) -> String {
        format!("{}/{CTX_DIR}/{key}", self.0)
    }
}

/// The links a session holds that the section reads.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LinkKind {
    /// `koto/links/dispatched-by/<peer>`: the peer dispatched the session.
    DispatchedBy,
    /// `koto/links/held-by/<anchor>`: an agent session's anchor held it.
    HeldBy,
}

impl LinkKind {
    /// The kind's key component.
    pub fn as_str(self) -> &'static str {
        match self {
            LinkKind::DispatchedBy => "dispatched-by",
            LinkKind::HeldBy => "held-by",
        }
    }

    /// The context key of a link of this kind to `peer`.
    pub fn key(self, peer: &str) -> String {
        format!("koto/links/{}/{peer}", self.as_str())
    }
}

/// A session's parsed log.
#[derive(Debug, Clone)]
pub struct SessionLog {
    pub header: StateFileHeader,
    pub events: Vec<Event>,
}

/// What reading a session's log found.
#[derive(Debug, Clone)]
pub enum LogRead {
    Read(Box<SessionLog>),
    /// No log file.
    Missing,
    /// A log the read refuses or can't parse: a symlink, not a regular file,
    /// over a cap, not UTF-8, a malformed line with complete lines after it,
    /// or a header naming another session.
    Malformed,
}

/// What reading one context value found.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CtxRead {
    Value(Vec<u8>),
    Absent,
    Unreadable,
}

/// What listing one link directory found.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum NamesRead {
    Names(Vec<String>),
    Absent,
    Unreadable,
}

/// What reading one entry of a session's context manifest found.
#[derive(Debug, Clone, PartialEq)]
pub enum ManifestRead {
    Entry(serde_json::Value),
    /// The manifest is there and has no such key.
    NoEntry,
    /// No manifest: a store from before koto kept one.
    NoManifest,
    /// The manifest can't be read or isn't a manifest.
    Unreadable,
}

/// A read a command needs that this build doesn't have yet.
///
/// The listing, the seat view and completion build on the seat reader:
/// shirabe's rules that turn the crate's walks (the session names, a
/// holder's chain and its reports) into seats. Until it lands, each of
/// them ends in this instead of a document. Nothing stands in for it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MissingRead {
    /// The seat reader.
    SeatReader,
}

impl MissingRead {
    /// The read's name, as error messages give it.
    pub fn name(self) -> &'static str {
        match self {
            MissingRead::SeatReader => "seat reader",
        }
    }
}

/// The dashboard's reads of koto's store. Every method takes `&self` and
/// records what it consumed in the reader's ledger.
///
/// The three walks run through koto's crate and return names only. Every
/// name a walk gives passes [`SessionName`]'s check before it is returned,
/// so nothing is opened with a name that fails it.
pub trait StoreReader {
    /// The names of this store's sessions that start with `prefix`, by name.
    /// A name that fails the session-name check is left out.
    fn session_names(&self, prefix: &str) -> Result<Vec<SessionName>, WalkError>;
    /// The stretch of successions `holder` is in: its members, newest
    /// first, `holder` among them. A member that fails the session-name
    /// check makes the whole stretch [`WalkError::Unreadable`], since a
    /// stretch with a member left out would join two sessions that aren't
    /// joined.
    fn holder_chain(&self, holder: &SessionName) -> Result<Vec<SessionName>, WalkError>;
    /// The sessions `holder` dispatched, by name, each one the crate
    /// verified. A name that fails the session-name check is left out.
    fn reports(&self, holder: &SessionName) -> Result<Vec<SessionName>, WalkError>;
    /// The session's log, cut at its last newline (an unfinished last line
    /// isn't consumed) and parsed.
    fn session_log(&self, session: &SessionName) -> LogRead;
    /// Whether the session's directory exists. Opens nothing and records
    /// nothing.
    fn session_exists(&self, session: &SessionName) -> bool;
    /// Context key `key`'s value from its file under `ctx/`.
    fn context(&self, session: &SessionName, key: &str) -> CtxRead;
    /// The peers the session holds a `kind` link to.
    fn links(&self, session: &SessionName, kind: LinkKind) -> NamesRead;
    /// One entry of the session's `ctx/manifest.json`. Only that entry
    /// enters the ledger, so a write of another key leaves it alone.
    fn manifest_entry(&self, session: &SessionName, key: &str) -> ManifestRead;
    /// Recheck every ledger entry; `true` when an input changed since it
    /// was read.
    fn recheck(&self) -> bool {
        self.recheck_where(&|_| true)
    }
    /// Recheck the ledger entries `keep` accepts, and nothing else: a
    /// public document's recheck leaves out a withheld row's files.
    fn recheck_where(&self, keep: &dyn Fn(&Entry) -> bool) -> bool;
    /// The ledger so far.
    fn ledger(&self) -> Ledger;
}

/// The one [`StoreReader`]: koto's file formats over a [`FileAccess`].
pub struct KotoReader<A: FileAccess> {
    access: A,
    ledger: RefCell<Ledger>,
}

impl<A: FileAccess> KotoReader<A> {
    /// A reader over `access`, with an empty ledger.
    pub fn new(access: A) -> KotoReader<A> {
        KotoReader {
            access,
            ledger: RefCell::new(Ledger::new()),
        }
    }

    fn record(&self, path: String, kind: EntryKind) {
        self.ledger.borrow_mut().push(Entry { path, kind });
    }

    /// Read a whole file into the ledger.
    fn read_whole(&self, rel: String, cap: u64) -> Fetch<Vec<u8>> {
        let got = self.access.read(&rel, cap);
        match &got {
            Fetch::Found(bytes, stat) => self.record(
                rel,
                EntryKind::File {
                    cut: Cut::Whole,
                    cap,
                    len: bytes.len() as u64,
                    sha: digest(bytes),
                    stat: *stat,
                },
            ),
            Fetch::Absent => self.record(rel, EntryKind::Absent),
            Fetch::Refused(category, stat) => self.record(
                rel,
                EntryKind::Unreadable {
                    category,
                    cap,
                    stat: *stat,
                },
            ),
        }
        got
    }

    /// Run `walk` and record what it answered, or how it failed.
    fn walk(&self, walk: WalkKind) -> Result<Vec<String>, WalkError> {
        let got = self.access.walk(&walk);
        let outcome = match &got {
            Ok(read) => Ok(read.sha),
            Err(e) => Err(e.category()),
        };
        self.record(walk.path(), EntryKind::Walk { walk, outcome });
        got.map(|read| read.names)
    }
}

/// The names of `names` that pass the session-name check, the others left
/// out.
fn checked_names(names: Vec<String>) -> Vec<SessionName> {
    names.iter().filter_map(|n| SessionName::new(n)).collect()
}

/// Whether every line of `bytes` is within [`LINE_CAP`].
fn lines_within_cap(bytes: &[u8]) -> bool {
    bytes
        .split(|&b| b == b'\n')
        .all(|line| line.len() <= LINE_CAP)
}

impl<A: FileAccess> StoreReader for KotoReader<A> {
    fn session_names(&self, prefix: &str) -> Result<Vec<SessionName>, WalkError> {
        let names = self.walk(WalkKind::Names {
            prefix: prefix.to_string(),
        })?;
        Ok(checked_names(names))
    }

    fn holder_chain(&self, holder: &SessionName) -> Result<Vec<SessionName>, WalkError> {
        let members = self.walk(WalkKind::Chain {
            holder: holder.as_str().to_string(),
        })?;
        // The crate gives the stretch oldest first.
        members
            .iter()
            .rev()
            .map(|n| SessionName::new(n).ok_or(WalkError::Unreadable))
            .collect()
    }

    fn reports(&self, holder: &SessionName) -> Result<Vec<SessionName>, WalkError> {
        let names = self.walk(WalkKind::Reports {
            holder: holder.as_str().to_string(),
        })?;
        Ok(checked_names(names))
    }

    fn session_log(&self, session: &SessionName) -> LogRead {
        let rel = session.log_path();
        let cap = DASHBOARD_LOG_CAP;
        match self.access.read(&rel, cap) {
            Fetch::Absent => {
                self.record(rel, EntryKind::Absent);
                LogRead::Missing
            }
            Fetch::Refused(category, stat) => {
                self.record(
                    rel,
                    EntryKind::Unreadable {
                        category,
                        cap,
                        stat,
                    },
                );
                LogRead::Malformed
            }
            Fetch::Found(bytes, stat) => {
                let consumed = Cut::LastNewline.apply(&bytes);
                self.record(
                    rel,
                    EntryKind::File {
                        cut: Cut::LastNewline,
                        cap,
                        len: consumed.len() as u64,
                        sha: digest(consumed),
                        stat,
                    },
                );
                if !lines_within_cap(consumed) {
                    return LogRead::Malformed;
                }
                match parse_state_log(consumed) {
                    Ok((header, events)) if header.workflow == session.as_str() => {
                        LogRead::Read(Box::new(SessionLog { header, events }))
                    }
                    _ => LogRead::Malformed,
                }
            }
        }
    }

    fn session_exists(&self, session: &SessionName) -> bool {
        self.access.dir_exists(session.as_str())
    }

    fn context(&self, session: &SessionName, key: &str) -> CtxRead {
        if validate_context_key(key).is_err() || key == MANIFEST_KEY {
            return CtxRead::Unreadable;
        }
        match self.read_whole(session.ctx_path(key), CONTEXT_CAP) {
            Fetch::Found(bytes, _) => CtxRead::Value(bytes),
            Fetch::Absent => CtxRead::Absent,
            Fetch::Refused(..) => CtxRead::Unreadable,
        }
    }

    fn links(&self, session: &SessionName, kind: LinkKind) -> NamesRead {
        let rel = session.ctx_path(&format!("koto/links/{}", kind.as_str()));
        match self.access.list(&rel) {
            Fetch::Found(names, stat) => {
                self.record(
                    rel,
                    EntryKind::Names {
                        sha: names_digest(&names),
                        stat,
                    },
                );
                NamesRead::Names(names)
            }
            Fetch::Absent => {
                self.record(rel, EntryKind::Absent);
                NamesRead::Absent
            }
            Fetch::Refused(category, stat) => {
                self.record(
                    rel,
                    EntryKind::Unreadable {
                        category,
                        cap: 0,
                        stat,
                    },
                );
                NamesRead::Unreadable
            }
        }
    }

    fn manifest_entry(&self, session: &SessionName, key: &str) -> ManifestRead {
        let rel = session.ctx_path(MANIFEST_KEY);
        let cap = CONTEXT_CAP;
        match self.access.read(&rel, cap) {
            Fetch::Found(bytes, stat) => {
                let (sha, found) = manifest_key_digest(&bytes, key);
                self.record(
                    rel,
                    EntryKind::ManifestKey {
                        key: key.to_string(),
                        cap,
                        sha,
                        stat,
                    },
                );
                match found {
                    Some(Some(v)) => ManifestRead::Entry(v),
                    Some(None) => ManifestRead::NoEntry,
                    None => ManifestRead::Unreadable,
                }
            }
            Fetch::Absent => {
                self.record(rel, EntryKind::Absent);
                ManifestRead::NoManifest
            }
            Fetch::Refused(category, stat) => {
                self.record(
                    rel,
                    EntryKind::Unreadable {
                        category,
                        cap,
                        stat,
                    },
                );
                ManifestRead::Unreadable
            }
        }
    }

    fn recheck_where(&self, keep: &dyn Fn(&Entry) -> bool) -> bool {
        self.access.begin_recheck();
        let ledger = self.ledger.borrow().retain(keep);
        crate::dashboard::ledger::recheck(&ledger, &self.access)
    }

    fn ledger(&self) -> Ledger {
        self.ledger.borrow().clone()
    }
}

/// koto's context manifest, directly under `ctx/`.
const MANIFEST_KEY: &str = koto_session_reader::source::MANIFEST_FILE;

// ---------------------------------------------------------------------------
// Finding the store and this host
// ---------------------------------------------------------------------------

/// The parts of the environment that find koto's store and name this host.
#[doc(hidden)]
#[derive(Debug, Clone, Default)]
pub struct KotoEnv {
    /// The koto root, by koto's rule (`KOTO_HOME`, else `~/.koto`).
    pub koto_root: Option<PathBuf>,
    /// `KOTO_SESSIONS_BASE`.
    pub sessions_base: Option<String>,
    /// `KOTO_SESSION_BACKEND`.
    pub session_backend: Option<String>,
    /// `KOTO_MACHINE_NAME`.
    pub machine_name: Option<String>,
}

impl KotoEnv {
    /// This process's environment.
    pub fn from_process() -> KotoEnv {
        let var = |k: &str| std::env::var(k).ok();
        KotoEnv {
            koto_root: koto_session_reader::koto_root::koto_root(),
            sessions_base: var("KOTO_SESSIONS_BASE"),
            session_backend: var("KOTO_SESSION_BACKEND"),
            machine_name: var("KOTO_MACHINE_NAME").filter(|v| !v.is_empty()),
        }
    }
}

/// The store a read uses, and this host's names.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LocatedStore {
    /// The sessions directory.
    pub sessions_dir: PathBuf,
    /// Whether it is the cloud backend's local mirror.
    pub mirror: bool,
    /// This host's koto machine id.
    pub host_id: String,
    /// This host's koto machine name.
    pub machine_name: String,
}

/// Why the store can't be read. Each is a fixed phrase: no path.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StoreError {
    NoRoot,
    NoMirror,
    Missing,
    NotADirectory,
    CantOpen,
    Layout,
}

impl StoreError {
    /// The phrase an error message carries.
    pub fn phrase(self) -> &'static str {
        match self {
            StoreError::NoRoot => "the koto root can't be found",
            StoreError::NoMirror => {
                "koto's store is the cloud bucket and this host holds no local mirror of it"
            }
            StoreError::Missing => "the sessions directory doesn't exist",
            StoreError::NotADirectory => "the sessions directory isn't a directory",
            StoreError::CantOpen => "the sessions directory can't be opened",
            StoreError::Layout => "the store's layout is one this build doesn't read",
        }
    }
}

/// Find koto's sessions directory and this host's machine id and name.
///
/// The backend is the cloud one when `KOTO_SESSION_BACKEND` is `cloud`, or,
/// with that unset, when koto's `config.toml` says `[session] backend =
/// "cloud"`; its sessions directory is the local mirror under the koto root.
/// Otherwise the directory is the one koto's rule names. The directory is
/// opened as a directory (not listed) and its layout marker checked. The
/// machine id is the config's `[machine] id`, else the first 8 hex digits of
/// the SHA-256 of the host name; the machine name is `KOTO_MACHINE_NAME`,
/// else the config's `[machine] name`, else the short host name lowercased.
pub fn locate_store(env: &KotoEnv) -> Result<LocatedStore, StoreError> {
    let config = env
        .koto_root
        .as_deref()
        .and_then(read_koto_config)
        .unwrap_or_default();
    let cloud = match env.session_backend.as_deref() {
        Some(b) if !b.is_empty() => b == "cloud",
        _ => toml_string(&config, "session", "backend").as_deref() == Some("cloud"),
    };
    let backend = cloud.then_some(BackendKind::Cloud);
    let dir = resolve_sessions_dir(backend, env.sessions_base.clone(), env.koto_root.clone())
        .ok_or(StoreError::NoRoot)?
        .dir()
        .to_path_buf();
    let missing = if cloud {
        StoreError::NoMirror
    } else {
        StoreError::Missing
    };
    match std::fs::metadata(&dir) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Err(missing),
        Err(_) => return Err(StoreError::CantOpen),
        Ok(m) if !m.is_dir() => return Err(StoreError::NotADirectory),
        Ok(_) => {}
    }
    // Open the directory itself, which needs read permission on it, without
    // listing it.
    std::fs::File::open(&dir).map_err(|_| StoreError::CantOpen)?;
    check_layout(&dir).map_err(|_| StoreError::Layout)?;

    let host = hostname().unwrap_or_default();
    let host_id = toml_string(&config, "machine", "id")
        .filter(|v| !v.is_empty())
        .unwrap_or_else(|| {
            crate::dashboard::ledger::hex(&digest(host.as_bytes()))[..8].to_string()
        });
    let machine_name = env
        .machine_name
        .clone()
        .filter(|v| !v.is_empty())
        .or_else(|| toml_string(&config, "machine", "name").filter(|v| !v.is_empty()))
        .unwrap_or_else(|| host.split('.').next().unwrap_or("").to_ascii_lowercase());
    Ok(LocatedStore {
        sessions_dir: dir,
        mirror: cloud,
        host_id,
        machine_name,
    })
}

/// koto's `config.toml` under `root`, when it reads as UTF-8.
fn read_koto_config(root: &Path) -> Option<String> {
    let bytes = read_store_file(
        &root.join("config.toml"),
        CONFIG_CAP,
        ReadMode::InStore { root },
    )
    .ok()?;
    String::from_utf8(bytes).ok()
}

/// This host's name.
fn hostname() -> Option<String> {
    let mut buf = [0u8; 256];
    // SAFETY: gethostname writes at most `buf.len()` bytes into a buffer we
    // own for the call.
    let rc = unsafe { libc::gethostname(buf.as_mut_ptr().cast::<libc::c_char>(), buf.len()) };
    if rc != 0 {
        return None;
    }
    let end = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
    String::from_utf8(buf[..end].to_vec()).ok()
}

/// The string value of `key` in `[section]` of a TOML text, read by a small
/// parser that knows sections, `#` comments, and basic and literal strings.
/// `section.key = "v"` at the top level counts too. `None` when the key is
/// absent or isn't a string.
pub fn toml_string(text: &str, section: &str, key: &str) -> Option<String> {
    let mut current = String::new();
    for raw in text.lines() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if let Some(rest) = line.strip_prefix('[') {
            let end = rest.find(']')?;
            current = rest[..end].trim().to_string();
            continue;
        }
        let Some((k, v)) = line.split_once('=') else {
            continue;
        };
        let k = k.trim().trim_matches('"');
        let wanted = (current == section && k == key)
            || (current.is_empty() && k == format!("{section}.{key}"));
        if !wanted {
            continue;
        }
        return toml_string_value(v.trim());
    }
    None
}

fn toml_string_value(v: &str) -> Option<String> {
    if let Some(rest) = v.strip_prefix('\'') {
        return rest.find('\'').map(|end| rest[..end].to_string());
    }
    let rest = v.strip_prefix('"')?;
    let mut out = String::new();
    let mut chars = rest.chars();
    while let Some(c) = chars.next() {
        match c {
            '"' => return Some(out),
            '\\' => match chars.next()? {
                'n' => out.push('\n'),
                't' => out.push('\t'),
                '"' => out.push('"'),
                '\\' => out.push('\\'),
                other => {
                    out.push('\\');
                    out.push(other);
                }
            },
            c => out.push(c),
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::time::Instant;

    const KS: &str = "probe-run";
    const WAIT: Duration = Duration::from_secs(5);

    /// A throwaway sessions directory holding session `KS`'s directory,
    /// removed when dropped.
    struct Store(PathBuf);

    impl Drop for Store {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    impl Store {
        fn new() -> Store {
            static N: AtomicUsize = AtomicUsize::new(0);
            let n = N.fetch_add(1, Ordering::SeqCst);
            let dir =
                std::env::temp_dir().join(format!("shirabe-koto-store-{}-{n}", std::process::id()));
            let _ = fs::remove_dir_all(&dir);
            fs::create_dir_all(dir.join(KS)).unwrap();
            Store(dir)
        }

        fn log_path(&self) -> PathBuf {
            self.0.join(KS).join(state_file_name(KS))
        }

        fn write_log(&self, body: &str) {
            self.write_log_bytes(body.as_bytes());
        }

        fn write_log_bytes(&self, body: &[u8]) {
            fs::write(self.log_path(), body).unwrap();
        }

        fn read(&self) -> Option<RunLog> {
            read_in(&self.0, KS, WAIT)
        }
    }

    #[test]
    fn a_log_read_out_of_time_says_so() {
        let store = Store::new();
        store.write_log(&good_log());
        let read = |wait| read_log_in(&store.0, KS, wait, |header, _| header.created_at);
        assert_eq!(read(Duration::ZERO), Err(LogUnread::TimedOut));
        assert_eq!(read(WAIT), Ok("2026-06-01T10:00:00.000Z".to_string()));
    }

    fn event(seq: u64, ty: &str, payload: serde_json::Value) -> String {
        serde_json::json!({"seq": seq, "timestamp": "2026-06-01T10:00:01.000Z", "type": ty,
            "payload": payload})
        .to_string()
    }

    /// A log as koto writes one: a header, then an event of each kind the
    /// hooks look at, every payload one koto reads.
    fn good_log() -> String {
        let header = serde_json::json!({"schema_version": 1, "workflow": KS,
            "template_hash": "00", "created_at": "2026-06-01T10:00:00.000Z",
            "execution_dir": "/w/a"});
        let lines = [
            header.to_string(),
            event(
                1,
                "workflow_initialized",
                serde_json::json!({"template_path": "/t/template.json"}),
            ),
            event(
                2,
                "transitioned",
                serde_json::json!({"from": null, "to": "work", "condition_type": "auto"}),
            ),
            event(
                3,
                "context_added",
                serde_json::json!({"key": "k", "hash": "00", "size": 1, "writer": "sync"}),
            ),
            event(
                4,
                "execution_anchor_rebound",
                serde_json::json!({"from": "/w/a", "to": "/w/moved"}),
            ),
            event(
                5,
                "context_read",
                serde_json::json!({"key": "k", "reader": "cli", "state": "work",
                    "present": true}),
            ),
        ];
        lines.join("\n") + "\n"
    }

    #[test]
    fn a_readable_session_gives_its_header_dir_and_every_event() {
        let store = Store::new();
        store.write_log(&good_log());
        let log = store.read().expect("the log reads");
        assert_eq!(log.execution_dir.as_deref(), Some("/w/a"));
        let seqs: Vec<u64> = log.events.iter().map(|e| e.seq).collect();
        assert_eq!(seqs, [1, 2, 3, 4, 5]);
        let kinds: Vec<&str> = log.events.iter().map(|e| e.kind.as_str()).collect();
        assert_eq!(
            kinds,
            [
                "workflow_initialized",
                "transitioned",
                "context_added",
                "execution_anchor_rebound",
                "context_read",
            ]
        );
        assert_eq!(log.events[2].writer.as_deref(), Some("sync"));
        assert_eq!(log.events[3].rebound_to.as_deref(), Some("/w/moved"));
        for (i, e) in log.events.iter().enumerate() {
            assert_eq!(e.writer.is_some(), i == 2, "{e:?}");
            assert_eq!(e.rebound_to.is_some(), i == 3, "{e:?}");
        }
    }

    #[test]
    fn a_directory_change_gives_its_to() {
        let store = Store::new();
        let mut log = good_log();
        log.push_str(&event(
            6,
            "execution_dir_changed",
            serde_json::json!({"from": "/w/moved", "to": "/w/again"}),
        ));
        log.push('\n');
        store.write_log(&log);
        let log = store.read().expect("the log reads");
        assert_eq!(log.events[5].kind, "execution_dir_changed");
        assert_eq!(log.events[5].rebound_to.as_deref(), Some("/w/again"));
    }

    #[test]
    fn a_walk_error_keeps_only_its_category() {
        let refused = ReadError::Unreadable {
            category: "too large".to_string(),
            path: "secret-session/ctx/koto/links/continues/x".to_string(),
        };
        let e = WalkError::from(refused);
        assert_eq!(e, WalkError::Unreadable);
        assert_eq!(e.category(), "unreadable");
        assert!(!format!("{e:?}").contains("secret"));
        let unknown = WalkError::from(ReadError::UnknownName(vec!["secret".to_string()]));
        assert_eq!(unknown, WalkError::UnknownName);
        assert_eq!(unknown.category(), "unknown name");
        assert_eq!(
            WalkError::from(ReadError::InvalidName),
            WalkError::UnknownName
        );
    }

    #[test]
    fn a_walk_over_a_store_with_a_newer_layout_is_unreadable() {
        let store = Store::new();
        std::fs::write(
            store
                .0
                .join(koto_session_reader::source::STORE_LAYOUT_MARKER),
            "999999\n",
        )
        .unwrap();
        let reader = KotoReader::new(FixtureAccess::new(&store.0));
        assert_eq!(reader.session_names(""), Err(WalkError::Unreadable));
        let entries = reader.ledger();
        assert!(matches!(
            &entries.entries()[0].kind,
            EntryKind::Walk {
                outcome: Err("unreadable"),
                ..
            }
        ));
    }

    #[test]
    fn a_missing_session_reads_as_none() {
        let store = Store::new();
        assert_eq!(store.read(), None);
        assert_eq!(read_in(&store.0, "no-such-run", WAIT), None);
        assert_eq!(read_in(&store.0.join("absent"), KS, WAIT), None);
    }

    #[test]
    fn a_log_that_is_a_link_or_a_directory_reads_as_none() {
        let store = Store::new();
        let real = store.0.join("real.jsonl");
        fs::write(&real, good_log()).unwrap();
        std::os::unix::fs::symlink(&real, store.log_path()).unwrap();
        assert_eq!(store.read(), None);
        fs::remove_file(store.log_path()).unwrap();
        fs::create_dir(store.log_path()).unwrap();
        assert_eq!(store.read(), None);
    }

    #[test]
    fn a_fifo_at_the_log_path_reads_as_none_without_waiting() {
        use std::os::unix::ffi::OsStrExt;
        let store = Store::new();
        let path = std::ffi::CString::new(store.log_path().as_os_str().as_bytes()).unwrap();
        // SAFETY: mkfifo reads a NUL-terminated path we own for the call.
        let made = unsafe { libc::mkfifo(path.as_ptr(), 0o600) };
        assert_eq!(made, 0, "mkfifo failed");
        let t = Instant::now();
        assert_eq!(store.read(), None);
        assert!(t.elapsed() < WAIT, "took {:?}", t.elapsed());
    }

    #[test]
    fn a_malformed_or_oversized_log_reads_as_none() {
        let store = Store::new();
        store.write_log("not json\n");
        assert_eq!(store.read(), None);
        // A seq gap is malformed too.
        let gapped = good_log().replace(r#""seq":5"#, r#""seq":7"#);
        store.write_log(&gapped);
        assert_eq!(store.read(), None);
        // A good log padded with trailing blanks reads, until the padding
        // takes it one byte over the cap: then its size alone refuses it.
        let mut padded = good_log().into_bytes();
        padded.extend([b' '; 1000]);
        store.write_log_bytes(&padded);
        assert!(store.read().is_some());
        padded.resize(LOG_READ_CAP as usize + 1, b' ');
        store.write_log_bytes(&padded);
        assert_eq!(store.read(), None);
    }

    #[test]
    fn a_log_with_no_header_reads_as_none() {
        // A log whose first line is an event, not a header, is one koto
        // itself refuses (`koto status` calls it corrupted), so the hooks
        // get no answer from it rather than a guess from its events.
        let store = Store::new();
        let log = good_log();
        let (_header, events) = log.split_once('\n').unwrap();
        store.write_log(events);
        assert_eq!(store.read(), None);
    }

    #[test]
    fn a_store_with_a_newer_layout_reads_as_none() {
        let store = Store::new();
        store.write_log(&good_log());
        fs::write(store.0.join(".koto-store-layout"), "2\n").unwrap();
        assert_eq!(store.read(), None);
        fs::write(store.0.join(".koto-store-layout"), "1\n").unwrap();
        assert!(store.read().is_some());
    }

    #[test]
    fn an_invalid_session_id_or_a_zero_timeout_reads_nothing() {
        let store = Store::new();
        store.write_log(&good_log());
        for bad in ["../x", "", "a/b", "1run"] {
            assert_eq!(read_in(&store.0, bad, WAIT), None, "{bad:?}");
        }
        assert_eq!(read_in(&store.0, KS, Duration::ZERO), None);
        assert_eq!(read_run_log(KS, Duration::ZERO), None);
    }

    #[test]
    fn the_sessions_directory_holds_what_koto_session_dir_prints() {
        use koto_session_reader::koto_root::resolve_koto_root;
        use koto_session_reader::source::{resolve_sessions_dir, BackendKind};
        let dir = |backend: Option<BackendKind>, base: Option<&str>, root: Option<PathBuf>| {
            resolve_sessions_dir(backend, base.map(str::to_string), root)
                .map(|d| d.dir().to_path_buf())
        };
        // KOTO_HOME is the root, and the sessions live under it.
        let root = resolve_koto_root(Some("/k".into()), Some("/h".into()), None);
        assert_eq!(root.as_deref(), Some(Path::new("/k")));
        let want = Some(PathBuf::from("/k/sessions"));
        assert_eq!(dir(None, None, root.clone()), want);
        assert_eq!(dir(Some(BackendKind::Local), None, root.clone()), want);
        // The cloud backend's mirror is under the root whatever the base says.
        assert_eq!(dir(Some(BackendKind::Cloud), Some("/base"), root), want);
        // With KOTO_HOME unset the root is ~/.koto.
        let home = resolve_koto_root(None, Some("/h".into()), None);
        assert_eq!(
            dir(None, None, home),
            Some(PathBuf::from("/h/.koto/sessions"))
        );
    }

    #[test]
    fn the_config_reader_finds_the_three_keys_it_needs() {
        let text = "# koto\n[session]\nbackend = \"cloud\" # trailing\n\n[machine]\nid = '5eed0001'\nname = \"fixture-host\"\n";
        assert_eq!(
            toml_string(text, "session", "backend").as_deref(),
            Some("cloud")
        );
        assert_eq!(
            toml_string(text, "machine", "id").as_deref(),
            Some("5eed0001")
        );
        assert_eq!(
            toml_string(text, "machine", "name").as_deref(),
            Some("fixture-host")
        );
        assert_eq!(toml_string(text, "machine", "zone"), None);
        assert_eq!(
            toml_string("session.backend = \"local\"\n", "session", "backend").as_deref(),
            Some("local")
        );
        assert_eq!(
            toml_string("[session]\nbackend = 3\n", "session", "backend"),
            None
        );
        assert_eq!(
            toml_string("[other]\nbackend = \"cloud\"\n", "session", "backend"),
            None
        );
    }

    #[test]
    fn a_session_name_is_one_component_by_kotos_rule() {
        assert!(SessionName::new("execute-demo").is_some());
        for bad in ["", ".", "..", "../x", "a/b", "-x", "9x", "a\0b"] {
            assert!(SessionName::new(bad).is_none(), "{bad:?}");
        }
        let n = SessionName::new("execute-demo").unwrap();
        assert_eq!(n.log_path(), "execute-demo/koto-execute-demo.state.jsonl");
    }

    #[test]
    fn the_stand_in_refuses_what_the_production_read_refuses() {
        let store = Store::new();
        store.write_log("x\n");
        let rel = format!("{KS}/{}", state_file_name(KS));
        let target = store.0.join("target.txt");
        fs::write(&target, b"secret").unwrap();
        std::os::unix::fs::symlink(&target, store.0.join(KS).join("link")).unwrap();
        fs::create_dir(store.0.join(KS).join("dir")).unwrap();
        let link = format!("{KS}/link");
        let dir = format!("{KS}/dir");
        let fixture = FixtureAccess::new(&store.0);
        let production = ProductionAccess::new(&store.0);
        for access in [&fixture as &dyn FileAccess, &production as &dyn FileAccess] {
            assert!(matches!(access.read(&rel, 1024), Fetch::Found(ref b, _) if b == b"x\n"));
            assert!(matches!(
                access.read(&rel, 1),
                Fetch::Refused("too large", _)
            ));
            assert!(matches!(
                access.read(&link, 1024),
                Fetch::Refused("symlink", _)
            ));
            assert!(matches!(
                access.read(&dir, 1024),
                Fetch::Refused("not a regular file", _)
            ));
            assert!(matches!(
                access.read(&format!("{KS}/none"), 1024),
                Fetch::Absent
            ));
            assert!(matches!(
                access.read(&format!("{KS}/none/deeper"), 1024),
                Fetch::Absent
            ));
            assert!(matches!(
                access.read(&format!("{KS}/link/deeper"), 1024),
                Fetch::Refused("symlink", _)
            ));
        }
        assert_eq!(fixture.calls()[0], format!("read {rel}"));
    }

    #[test]
    fn a_listing_leaves_out_lock_files_and_dot_names() {
        let store = Store::new();
        let d = store.0.join(KS).join("links");
        fs::create_dir(&d).unwrap();
        for n in ["b", "a", "a.lock", ".tmp-1"] {
            fs::write(d.join(n), b"").unwrap();
        }
        let access = ProductionAccess::new(&store.0);
        match access.list(&format!("{KS}/links")) {
            Fetch::Found(names, _) => assert_eq!(names, ["a", "b"]),
            other => panic!("{other:?}"),
        }
    }
}
