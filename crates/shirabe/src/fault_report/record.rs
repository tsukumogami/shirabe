//! The folder the reports are kept in, its lock, and the record.
//!
//! `$HOME/.local/state/shirabe/reports/`, or the same below an absolute
//! `XDG_STATE_HOME`:
//!
//! ```text
//! files.lock               held for one change of files
//! open/<id>/report.json    a report, or a line that was private
//! private/<id>/report.json a private finding, or a private line
//! noted/<id>.json          an ordinary line
//! ```
//!
//! Every folder is 0700 and every file 0600. Everything below `shirabe/` is
//! opened through the handle of the folder that holds it and never through a
//! link, and its kind, owner and mode are read from the opened handle, so
//! nothing can be swapped between the look and the use.
//!
//! A change is whole or absent. A record is written to a temporary file that
//! is synced and renamed over the old one; a new entry is a hidden folder that
//! gets its name by one rename; a removal renames first and deletes after. A
//! hidden leftover of a stopped program is deleted by the next one that opens
//! the folder. [`Held::not_private`] is one rename as well: a record in
//! `open/` that still says it is private was moved by it and is read as
//! moved, without approvals.

use std::ffi::OsStr;
use std::fs::File;
use std::io::{Read, Write};
use std::os::fd::{AsFd, OwnedFd};
use std::os::unix::fs::DirBuilderExt;
use std::path::{Component, Path, PathBuf};
use std::rc::Rc;
use std::time::{Duration, Instant};

use rustix::fs::{self, AtFlags, FileType, FlockOperation, Mode, OFlags};
use rustix::io::Errno;
use serde::{Deserialize, Serialize};

use super::text::Text;
use super::Fault;

/// The record format this program writes, and the newest it reads. A field that
/// is added, to [`Origin`] too, raises it: an older program would drop the one
/// or call the entry damaged.
pub const FORMAT: u64 = 2;

/// How long an entry stays after its text was first shown.
pub const KEEP_SECONDS: i64 = 90 * 24 * 60 * 60;

/// No clock that is right reads less: 1 January 2026.
const EARLIEST: i64 = 1_767_225_600;

/// The largest record read or written. JSON can need six bytes for one of the
/// text, and [`super::text::MAX_BYTES`] bounds the text.
const MAX_RECORD: u64 = 4 * 1024 * 1024;

/// How long a command waits for another to finish its change.
const WAIT: Duration = Duration::from_secs(10);

const LOCK: &str = "files.lock";
const RECORD: &str = "report.json";

// Names of what a stopped program can leave behind. Each starts with a dot,
// which no id does.
const TEMPORARY: &str = ".tmp-";
const NEW: &str = ".new-";
const GONE: &str = ".gone-";

/// The reports folder for the two variables that decide it.
pub fn root_from(state_home: Option<&OsStr>, home: Option<&OsStr>) -> Result<PathBuf, Fault> {
    let absolute = |v: Option<&OsStr>| v.map(PathBuf::from).filter(|p| p.is_absolute());
    let base = absolute(state_home)
        .or_else(|| absolute(home).map(|h| h.join(".local/state")))
        .ok_or_else(|| Fault::refused("HOME names no folder, so there is no place for reports"))?;
    // Through one, a folder that doesn't exist yet could turn out to lie in a
    // repository once it's made.
    if base.components().any(|c| c == Component::ParentDir) {
        return Err(Fault::refused(
            "the folder for reports is named with `..`; name it without",
        ));
    }
    Ok(base.join("shirabe/reports"))
}

// ---------------------------------------------------------------------------
// The record

/// Where an entry lies. Whether it's a line that nobody has looked into says
/// [`Record::line`]: a private one that was moved is still a line.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Place {
    /// An ordinary report, or a line that was private.
    Open,
    /// A private finding, or a private line.
    Private,
    /// An ordinary line.
    Noted,
}

impl Place {
    pub const ALL: [Place; 3] = [Place::Noted, Place::Open, Place::Private];

    fn dir(self) -> &'static str {
        match self {
            Place::Open => "open",
            Place::Private => "private",
            Place::Noted => "noted",
        }
    }

    /// The name of entry `id` in this place's folder.
    fn name(self, id: &str) -> String {
        match self {
            Place::Noted => format!("{id}.json"),
            Place::Open | Place::Private => id.to_string(),
        }
    }

    /// The id of the entry called `name`, or `None` for another file.
    fn id(self, name: &str) -> Option<&str> {
        let id = match self {
            Place::Noted => name.strip_suffix(".json")?,
            Place::Open | Place::Private => name,
        };
        id_ok(id).then_some(id)
    }
}

/// Where a text comes from. Set when it is written and never changed.
#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Origin {
    /// The calling run, empty when there was none.
    pub run: String,
    /// The run that started it.
    pub started_by: Option<String>,
    /// The run whose closing question a line is for, when it was noted.
    pub asks: String,
    /// The harness session that wrote it.
    pub session: Option<String>,
    /// Whether *always* applied then. Missing counts as no.
    pub always: bool,
    pub repo: Option<String>,
    /// The names of the place the text was written in, for a later check of
    /// it. No command prints them.
    pub names: Option<Vec<String>>,
    /// The sources of names that couldn't be read then.
    pub names_missing: Option<Vec<String>>,
    /// The plugin folder the run used.
    pub plugin: Option<String>,
    pub shirabe: Option<String>,
    pub koto: Option<String>,
    pub os: Option<String>,
}

impl Origin {
    /// Whether every name of the place is known. A record that says nothing
    /// about it, as an older one does, has names missing.
    pub fn names_complete(&self) -> bool {
        self.names.is_some() && self.names_missing.as_ref().is_some_and(Vec::is_empty)
    }
}

/// An answer and the digest of the text it covers. It covers nothing else yet:
/// not the place, the account or whatever else is shown before a text is sent.
#[derive(Clone, Serialize, Deserialize)]
pub struct Approval {
    pub answer: String,
    digest: String,
}

impl Approval {
    pub fn new(answer: impl Into<String>, digest: String) -> Approval {
        Approval {
            answer: answer.into(),
            digest,
        }
    }
}

/// How sure it is that a finding is a weakness.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Certainty {
    Clear,
    Unsure,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Private {
    pub certainty: Certainty,
    /// Whether the cause is surely outside shirabe. No when nobody said.
    #[serde(default)]
    pub cause_outside: bool,
}

/// One entry. Without `Debug`, since it holds a text.
#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Record {
    format: u64,
    pub origin: Origin,
    pub text: Text,
    /// Whether it is a line, noted and not looked into.
    #[serde(default)]
    pub line: bool,
    /// When it was written, in seconds since 1970.
    pub written: i64,
    /// When a person or a delegate was first shown the text.
    #[serde(default)]
    pub first_shown: Option<i64>,
    /// The reader's answers. Read them with [`Record::reading`].
    #[serde(default)]
    reading: Option<Approval>,
    /// The yes to sending. Read it with [`Record::yes`].
    #[serde(default)]
    yes: Option<Approval>,
    /// Set on what lies in `private/`, and only there.
    #[serde(default)]
    pub private: Option<Private>,
}

impl Record {
    pub fn new(origin: Origin, text: Text, now: i64) -> Record {
        Record {
            format: FORMAT,
            origin,
            text,
            line: false,
            written: now,
            first_shown: None,
            reading: None,
            yes: None,
            private: None,
        }
    }

    /// The reader's answers, if they cover the text as it is now.
    pub fn reading(&self) -> Option<&Approval> {
        self.covering(&self.reading)
    }

    /// The yes, if it covers the text as it is now.
    pub fn yes(&self) -> Option<&Approval> {
        self.covering(&self.yes)
    }

    /// Keep the reader's answers, if they cover the text as it is now.
    pub fn set_reading(&mut self, answers: Approval) -> Result<(), Fault> {
        self.reading = Some(self.if_covering(answers)?);
        Ok(())
    }

    /// Keep the yes, if it covers the text as it is now: the digest is of the
    /// text that was shown, and another command may have changed it since.
    pub fn set_yes(&mut self, yes: Approval) -> Result<(), Fault> {
        self.yes = Some(self.if_covering(yes)?);
        Ok(())
    }

    fn if_covering(&self, approval: Approval) -> Result<Approval, Fault> {
        if approval.digest == self.text.digest() {
            Ok(approval)
        } else {
            Err(Fault::refused(
                "the text was changed after it was shown; look at it again",
            ))
        }
    }

    fn covering<'a>(&self, approval: &'a Option<Approval>) -> Option<&'a Approval> {
        approval.as_ref().filter(|a| a.digest == self.text.digest())
    }

    /// Read a record that lies in `place`. What the parser says about a
    /// damaged one is dropped, since it can quote the content.
    fn parse(bytes: &[u8], place: Place) -> Result<Record, Fault> {
        #[derive(Deserialize)]
        struct Format {
            format: u64,
        }
        let damaged = || Fault::broken("this entry is damaged and can only be deleted");
        let Format { format } = serde_json::from_slice(bytes).map_err(|_| damaged())?;
        if format > FORMAT {
            return Err(Fault::refused(
                "this entry was written by a newer shirabe; use that version for it",
            ));
        }
        let mut record: Record = serde_json::from_slice(bytes).map_err(|_| damaged())?;
        // Written again, it has the present form.
        record.format = FORMAT;
        match place {
            Place::Private => {
                // Nobody said how sure it is, so it stays where it is.
                record.private.get_or_insert(Private {
                    certainty: Certainty::Clear,
                    cause_outside: false,
                });
            }
            Place::Open => record.moved_from_private(),
            Place::Noted if record.private.is_some() => return Err(damaged()),
            Place::Noted => {}
        }
        Ok(record)
    }

    /// Drop what a private finding loses when it is moved to `open/`.
    fn moved_from_private(&mut self) {
        if self.private.take().is_some() {
            self.reading = None;
            self.yes = None;
        }
    }

    fn bytes(&self) -> Result<Vec<u8>, Fault> {
        let bytes = serde_json::to_vec(self)
            .map_err(|_| Fault::broken("the entry couldn't be put into words"))?;
        if bytes.len() as u64 > MAX_RECORD {
            return Err(Fault::refused("the entry is too large to keep"));
        }
        Ok(bytes)
    }
}

/// One entry of a list. A record that can't be read is listed with the reason.
pub struct Entry {
    pub id: String,
    pub place: Place,
    pub record: Result<Record, Fault>,
}

// ---------------------------------------------------------------------------
// The folder

/// The reports folder, not yet opened. The clock, `foreign`, the wait and the
/// probe can be set, so a test can; the program sets none of them.
#[derive(Clone)]
pub struct Store {
    root: PathBuf,
    owner: u32,
    foreign: Option<String>,
    wait: Duration,
    clock: Rc<dyn Fn() -> i64>,
    probe: Rc<dyn Fn(&str)>,
}

impl Store {
    pub fn new(root: PathBuf) -> Store {
        Store {
            root,
            owner: crate::dashboard::visibility::operator_uid(),
            foreign: None,
            wait: WAIT,
            clock: Rc::new(|| crate::dashboard::time::Timestamp::now().unix_seconds()),
            probe: Rc::new(|_| {}),
        }
    }

    pub fn with_clock(mut self, clock: impl Fn() -> i64 + 'static) -> Store {
        self.clock = Rc::new(clock);
        self
    }

    /// Take the folder or file `name` for another account's.
    pub fn with_foreign(mut self, name: &str) -> Store {
        self.foreign = Some(name.to_string());
        self
    }

    pub fn with_wait(mut self, wait: Duration) -> Store {
        self.wait = wait;
        self
    }

    /// Call `probe` before a change begins and after each of its steps.
    pub fn with_probe(mut self, probe: impl Fn(&str) + 'static) -> Store {
        self.probe = Rc::new(probe);
        self
    }

    /// Open the folder, take its lock and delete what is over its time.
    /// `None` when there is no folder; none is made. One that has come to lie
    /// inside a repository is opened all the same, or nobody could delete
    /// what is in it.
    pub fn open(&self) -> Result<Option<Held>, Fault> {
        let flags = OFlags::RDONLY | OFlags::DIRECTORY | OFlags::CLOEXEC;
        let base = match fs::open(self.base()?, flags, Mode::empty()) {
            Ok(fd) => fd,
            Err(Errno::NOENT) => return Ok(None),
            Err(e) => return Err(unusable(e)),
        };
        let Some(shirabe) = self.folder(&base, "shirabe", Others::NotAllWrite)? else {
            return Ok(None);
        };
        match self.folder(&shirabe, "reports", Others::Nothing)? {
            Some(root) => self.hold(root).map(Some),
            None => Ok(None),
        }
    }

    /// Open the folder as [`Store::open`] does, made first when it is missing.
    /// Refused inside a repository, where a commit could take the texts along.
    pub fn open_or_create(&self) -> Result<Held, Fault> {
        let base = self.base()?;
        self.outside_repositories()?;
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(base)
            .map_err(|_| Fault::broken("the folder for reports can't be made"))?;
        let flags = OFlags::RDONLY | OFlags::DIRECTORY | OFlags::CLOEXEC;
        let base = fs::open(base, flags, Mode::empty()).map_err(unusable)?;
        let shirabe = self.made_folder(&base, "shirabe", Others::NotAllWrite)?;
        let root = self.made_folder(&shirabe, "reports", Others::Nothing)?;
        self.hold(root)
    }

    /// Refuse a folder inside a repository. For every command that brings a
    /// text into it.
    pub fn outside_repositories(&self) -> Result<(), Fault> {
        if inside_repository(&self.root)? {
            return Err(Fault::refused(
                "the folder for reports lies inside a repository; \
                 set XDG_STATE_HOME to a folder outside any",
            ));
        }
        Ok(())
    }

    /// The folder that holds `shirabe/reports`.
    fn base(&self) -> Result<&Path, Fault> {
        self.root
            .parent()
            .and_then(Path::parent)
            .ok_or_else(|| Fault::broken("the folder for reports has no place"))
    }

    fn hold(&self, root: OwnedFd) -> Result<Held, Fault> {
        let lock = self.lock(&root)?;
        let held = Held {
            store: self.clone(),
            root,
            _lock: lock,
        };
        held.tidy()?;
        Ok(held)
    }

    /// Take the lock, or give up after the set time. It goes with the handle,
    /// so a program that is stopped leaves none behind.
    fn lock(&self, root: &OwnedFd) -> Result<File, Fault> {
        let flags = OFlags::RDWR | OFlags::CREATE | OFlags::NOFOLLOW | OFlags::NONBLOCK;
        let fd =
            fs::openat(root, LOCK, flags | OFlags::CLOEXEC, Mode::from(0o600)).map_err(unusable)?;
        self.check(&fd, LOCK, FileType::RegularFile, Others::Nothing)?;
        let start = Instant::now();
        loop {
            match fs::flock(&fd, FlockOperation::NonBlockingLockExclusive) {
                Ok(()) => return Ok(File::from(fd)),
                Err(Errno::WOULDBLOCK | Errno::INTR) => {}
                Err(e) => return Err(unusable(e)),
            }
            if start.elapsed() >= self.wait {
                return Err(Fault::Busy);
            }
            std::thread::sleep(Duration::from_millis(10));
        }
    }

    /// Open the folder `name` in `dir`, or `None` when there is none.
    fn folder(&self, dir: &OwnedFd, name: &str, others: Others) -> Result<Option<OwnedFd>, Fault> {
        let flags = OFlags::RDONLY | OFlags::DIRECTORY | OFlags::NOFOLLOW | OFlags::CLOEXEC;
        match fs::openat(dir, name, flags, Mode::empty()) {
            Ok(fd) => {
                self.check(&fd, name, FileType::Directory, others)?;
                Ok(Some(fd))
            }
            Err(Errno::NOENT) => Ok(None),
            Err(e) => Err(unusable(e)),
        }
    }

    fn made_folder(&self, dir: &OwnedFd, name: &str, others: Others) -> Result<OwnedFd, Fault> {
        match fs::mkdirat(dir, name, Mode::from(0o700)) {
            Ok(()) => sync(dir)?,
            Err(Errno::EXIST) => {}
            Err(e) => return Err(unusable(e)),
        }
        self.folder(dir, name, others)?
            .ok_or_else(|| Fault::broken("a folder for reports went away"))
    }

    /// Whether the opened `name` is what it should be.
    fn check(&self, fd: &OwnedFd, name: &str, kind: FileType, others: Others) -> Result<(), Fault> {
        let stat = fs::fstat(fd).map_err(unusable)?;
        if FileType::from_raw_mode(stat.st_mode) != kind {
            return Err(Fault::refused(
                "something else stands where reports are kept",
            ));
        }
        // Which of the three it is would tell a delegate of private entries.
        let what = if Place::ALL.iter().any(|p| p.dir() == name) {
            "a folder".to_string()
        } else {
            format!("`{name}`")
        };
        let owner = match self.foreign.as_deref() {
            Some(foreign) if foreign == name => self.owner.wrapping_add(1),
            _ => self.owner,
        };
        if stat.st_uid != owner {
            return Err(Fault::refused(format!(
                "{what}, where reports are kept, belongs to another account"
            )));
        }
        let mode = Mode::from_raw_mode(stat.st_mode).bits() & 0o777;
        let denied = match others {
            Others::Nothing => 0o077,
            Others::NotAllWrite => 0o002,
            Others::Anything => 0,
        };
        if mode & denied != 0 {
            let must = match (others, kind) {
                (Others::NotAllWrite, _) => "not every account may write to it",
                (_, FileType::Directory) => "it must be 0700",
                _ => "it must be 0600",
            };
            return Err(Fault::refused(format!(
                "{what}, where reports are kept, is open to other accounts; {must}"
            )));
        }
        Ok(())
    }
}

/// What other accounts may do with a folder or file.
#[derive(Clone, Copy)]
enum Others {
    Nothing,
    /// `shirabe/` holds other state too and isn't this module's alone, so its
    /// mode is what the account's umask made it. With 002, where each account
    /// has a group of its own, the group can write to it, and refusing that
    /// would lock those people out. What a group could put there in place of
    /// `reports` belongs to another account and is refused for that.
    NotAllWrite,
    /// For what is about to go: a mode that was loosened, by a copy or a
    /// restore, doesn't keep a text beyond its time.
    Anything,
}

/// Whether `path`, or the nearest folder above it that exists, lies in a
/// repository. Links are resolved first.
fn inside_repository(path: &Path) -> Result<bool, Fault> {
    let failed = || Fault::broken("the folder for reports can't be looked up");
    let real = path
        .ancestors()
        .find(|p| p.symlink_metadata().is_ok())
        .ok_or_else(failed)?
        .canonicalize()
        .map_err(|_| failed())?;
    Ok(real
        .ancestors()
        .any(|p| p.join(".git").symlink_metadata().is_ok()))
}

/// The fault for a system error on one of the folder's paths.
fn unusable(e: Errno) -> Fault {
    match e {
        Errno::LOOP | Errno::NOTDIR | Errno::ISDIR | Errno::NXIO => {
            Fault::refused("a link or something else stands where reports are kept")
        }
        Errno::NOSPC | Errno::DQUOT => Fault::broken("there is no room left for reports"),
        Errno::ACCESS | Errno::PERM | Errno::ROFS => {
            Fault::broken("a folder or file of the reports can't be used with this account")
        }
        _ => Fault::broken("a folder or file of the reports can't be used"),
    }
}

fn sync(fd: impl AsFd) -> Result<(), Fault> {
    // Not a plain fsync: on macOS that leaves the bytes in the drive's cache.
    let own = fd.as_fd().try_clone_to_owned();
    let Err(e) = own.and_then(|fd| File::from(fd).sync_all()) else {
        return Ok(());
    };
    match Errno::from_io_error(&e) {
        // A file system there that doesn't know the full one. Any other error
        // stands: a second call may not report it again.
        Some(Errno::NOTSUP | Errno::INVAL | Errno::NOTTY) => fs::fsync(fd).map_err(unusable),
        Some(e) => Err(unusable(e)),
        None => Err(Fault::broken("the reports couldn't be written to the disk")),
    }
}

fn is_leftover(name: &str) -> bool {
    [TEMPORARY, NEW, GONE].iter().any(|p| name.starts_with(p))
}

/// The names in a folder that are UTF-8. No name of this module's isn't.
fn names(dir: &OwnedFd) -> Result<Vec<String>, Fault> {
    let mut out = Vec::new();
    for entry in fs::Dir::read_from(dir).map_err(unusable)? {
        let entry = entry.map_err(unusable)?;
        if let Ok(name) = entry.file_name().to_str() {
            if name != "." && name != ".." {
                out.push(name.to_string());
            }
        }
    }
    Ok(out)
}

/// Whether `s` is an id: 16 lower-case hexadecimal characters.
pub fn id_ok(s: &str) -> bool {
    s.len() == 16 && s.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

fn random() -> Result<String, Fault> {
    let mut bytes = [0u8; 8];
    getrandom::getrandom(&mut bytes)
        .map_err(|_| Fault::broken("the system gave no random number"))?;
    Ok(bytes.iter().map(|b| format!("{b:02x}")).collect())
}

/// The answer for an id nothing lies under.
pub fn missing() -> Fault {
    Fault::refused("there is no entry with this id")
}

// ---------------------------------------------------------------------------
// The open folder

/// The reports folder, open and locked. The lock goes when this does, so it
/// is never kept while the network is used.
pub struct Held {
    store: Store,
    root: OwnedFd,
    _lock: File,
}

impl Held {
    fn probe(&self, step: &str) {
        (self.store.probe)(step);
    }

    fn place(&self, place: Place) -> Result<Option<OwnedFd>, Fault> {
        self.store.folder(&self.root, place.dir(), Others::Nothing)
    }

    fn made_place(&self, place: Place) -> Result<OwnedFd, Fault> {
        self.store
            .made_folder(&self.root, place.dir(), Others::Nothing)
    }

    /// Delete a stopped program's leftovers and every entry over its time. An
    /// entry whose record can't be read says no time and stays. What can't be
    /// deleted now is left to the next command and never stops this one, or a
    /// single bad file would keep the person from all the others.
    fn tidy(&self) -> Result<(), Fault> {
        let now = (self.store.clock)();
        for place in Place::ALL {
            let Some(dir) = self.place(place)? else {
                continue;
            };
            for name in names(&dir)? {
                if is_leftover(&name) {
                    let _ = self.delete(&dir, &name);
                    continue;
                }
                let Some(id) = place.id(&name) else {
                    continue;
                };
                if place != Place::Noted {
                    if let Ok(Some(entry)) = self.store.folder(&dir, id, Others::Anything) {
                        for name in names(&entry).unwrap_or_default() {
                            if name.starts_with(TEMPORARY) {
                                let _ = self.delete(&entry, &name);
                            }
                        }
                    }
                }
                let Ok(mut record) = self.load_as(place, &dir, id, Others::Anything) else {
                    continue;
                };
                let Some(shown) = record.first_shown else {
                    continue;
                };
                if now < EARLIEST {
                    // The clock is far behind, as before a machine has the
                    // network's time. It says nothing about any mark.
                    continue;
                }
                if shown > now || shown < EARLIEST {
                    // The clock ran ahead then, and without this the 90 days
                    // would start only when it gets there; or it was far
                    // behind, and they would be over already.
                    record.first_shown = Some(now);
                    let _ = self.store_record(place, &dir, id, &record);
                } else if now.saturating_sub(shown) > KEEP_SECONDS {
                    let _ = self.take_out(place, &dir, id);
                }
            }
        }
        Ok(())
    }

    /// How many leftovers of deleted or unfinished entries are still there
    /// though this command tried to delete them. No list shows them, so a
    /// text could stay past its time without anybody knowing.
    pub fn leftovers(&self) -> Result<usize, Fault> {
        let mut count = 0;
        for place in Place::ALL {
            let Some(dir) = self.place(place)? else {
                continue;
            };
            for name in names(&dir)? {
                if is_leftover(&name) {
                    count += 1;
                } else if let Some(id) = place.id(&name).filter(|_| place != Place::Noted) {
                    // One that can't be opened is listed as such.
                    if let Ok(Some(entry)) = self.store.folder(&dir, id, Others::Anything) {
                        let inside = names(&entry).unwrap_or_default();
                        count += inside.iter().filter(|n| n.starts_with(TEMPORARY)).count();
                    }
                }
            }
        }
        Ok(count)
    }

    /// Where `id` lies.
    fn find(&self, id: &str) -> Result<Option<(Place, OwnedFd)>, Fault> {
        if !id_ok(id) {
            return Err(Fault::usage("an id is 16 characters of 0-9 and a-f"));
        }
        for place in Place::ALL {
            let Some(dir) = self.place(place)? else {
                continue;
            };
            match fs::statat(&dir, place.name(id), AtFlags::SYMLINK_NOFOLLOW) {
                Ok(_) => return Ok(Some((place, dir))),
                Err(Errno::NOENT) => {}
                Err(e) => return Err(unusable(e)),
            }
        }
        Ok(None)
    }

    /// Open the folder that holds the record of `id`, and the record's name.
    fn holder(
        &self,
        place: Place,
        dir: &OwnedFd,
        id: &str,
        others: Others,
    ) -> Result<(OwnedFd, String), Fault> {
        match place {
            Place::Noted => {
                let same = dir.try_clone();
                let same = same.map_err(|_| Fault::broken("too many files are open"))?;
                Ok((same, place.name(id)))
            }
            Place::Open | Place::Private => {
                let entry = self.store.folder(dir, id, others)?;
                Ok((entry.ok_or_else(missing)?, RECORD.to_string()))
            }
        }
    }

    fn load(&self, place: Place, dir: &OwnedFd, id: &str) -> Result<Record, Fault> {
        self.load_as(place, dir, id, Others::Nothing)
    }

    fn load_as(
        &self,
        place: Place,
        dir: &OwnedFd,
        id: &str,
        others: Others,
    ) -> Result<Record, Fault> {
        let (holder, name) = self.holder(place, dir, id, others)?;
        Record::parse(&self.read(&holder, &name, others)?, place)
    }

    fn read(&self, dir: &OwnedFd, name: &str, others: Others) -> Result<Vec<u8>, Fault> {
        let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC;
        let fd = match fs::openat(dir, name, flags, Mode::empty()) {
            Ok(fd) => fd,
            Err(Errno::NOENT) => return Err(Fault::broken("this entry has lost its record")),
            Err(e) => return Err(unusable(e)),
        };
        self.store.check(&fd, name, FileType::RegularFile, others)?;
        let mut bytes = Vec::new();
        File::from(fd)
            .take(MAX_RECORD + 1)
            .read_to_end(&mut bytes)
            .map_err(|_| Fault::broken("this entry can't be read"))?;
        if bytes.len() as u64 > MAX_RECORD {
            return Err(Fault::broken("this entry is too large to read"));
        }
        Ok(bytes)
    }

    /// Write a new file in `dir` and sync it.
    fn write_new(&self, dir: &OwnedFd, name: &str, bytes: &[u8]) -> Result<(), Fault> {
        let flags = OFlags::WRONLY | OFlags::CREATE | OFlags::EXCL | OFlags::NOFOLLOW;
        let fd =
            fs::openat(dir, name, flags | OFlags::CLOEXEC, Mode::from(0o600)).map_err(unusable)?;
        self.probe("file made");
        let mut file = File::from(fd);
        file.write_all(bytes)
            .map_err(|_| Fault::broken("the entry couldn't be written"))?;
        sync(&file)?;
        self.probe("file written");
        Ok(())
    }

    /// Put `bytes` in place of the file `name`, whole.
    fn replace(&self, dir: &OwnedFd, name: &str, bytes: &[u8]) -> Result<(), Fault> {
        let temporary = format!("{TEMPORARY}{}", random()?);
        let written = self
            .write_new(dir, &temporary, bytes)
            .and_then(|()| fs::renameat(dir, &temporary, dir, name).map_err(unusable));
        if written.is_err() {
            let _ = fs::unlinkat(dir, &temporary, AtFlags::empty());
        }
        written?;
        self.probe("file renamed");
        sync(dir)?;
        self.probe("folder synced");
        Ok(())
    }

    /// Delete `name` in `dir`, a folder with all it holds. No link is followed.
    fn delete(&self, dir: &OwnedFd, name: &str) -> Result<(), Fault> {
        let stat = match fs::statat(dir, name, AtFlags::SYMLINK_NOFOLLOW) {
            Ok(stat) => stat,
            Err(Errno::NOENT) => return Ok(()),
            Err(e) => return Err(unusable(e)),
        };
        if FileType::from_raw_mode(stat.st_mode) != FileType::Directory {
            fs::unlinkat(dir, name, AtFlags::empty()).map_err(unusable)?;
            self.probe("file deleted");
            return Ok(());
        }
        if let Some(inner) = self.store.folder(dir, name, Others::Anything)? {
            fs::fchmod(&inner, Mode::from(0o700)).map_err(unusable)?;
            for name in names(&inner)? {
                self.delete(&inner, &name)?;
            }
        }
        fs::unlinkat(dir, name, AtFlags::REMOVEDIR).map_err(unusable)?;
        self.probe("folder deleted");
        Ok(())
    }

    /// Remove an entry: gone from its place by one step, then deleted.
    fn take_out(&self, place: Place, dir: &OwnedFd, id: &str) -> Result<(), Fault> {
        let gone = format!("{GONE}{}", random()?);
        fs::renameat(dir, place.name(id), dir, &gone).map_err(unusable)?;
        self.probe("entry renamed");
        self.delete(dir, &gone)?;
        sync(dir)
    }

    /// Keep a new entry with the files that belong beside it, and return its
    /// id. An ordinary line has no files beside it.
    pub fn add(
        &self,
        place: Place,
        record: Record,
        beside: &[(&str, &[u8])],
    ) -> Result<String, Fault> {
        if record.private.is_some() != (place == Place::Private)
            || (place == Place::Noted && !record.line)
            || (place == Place::Noted && !beside.is_empty())
        {
            return Err(Fault::broken("the entry doesn't fit its place"));
        }
        let bytes = record.bytes()?;
        self.probe("start");
        let dir = self.made_place(place)?;
        let id = loop {
            let id = random()?;
            if self.find(&id)?.is_none() {
                break id;
            }
        };
        if place == Place::Noted {
            self.replace(&dir, &place.name(&id), &bytes)?;
            return Ok(id);
        }
        let new = format!("{NEW}{id}");
        let entry = self.store.made_folder(&dir, &new, Others::Nothing)?;
        self.probe("folder made");
        let filled = [(RECORD, bytes.as_slice())]
            .iter()
            .chain(beside)
            .try_for_each(|(name, bytes)| self.write_new(&entry, name, bytes))
            .and_then(|()| sync(&entry))
            .and_then(|()| fs::renameat(&dir, &new, &dir, &id).map_err(unusable));
        if filled.is_err() {
            let _ = self.delete(&dir, &new);
        }
        filled?;
        self.probe("folder renamed");
        sync(&dir)?;
        self.probe("folder synced");
        Ok(id)
    }

    /// Where the entry `id` lies, without a look at what it says.
    pub fn place_of(&self, id: &str) -> Result<Option<Place>, Fault> {
        Ok(self.find(id)?.map(|(place, _)| place))
    }

    /// The entry `id`, or `None` when there is none.
    pub fn get(&self, id: &str) -> Result<Option<(Place, Record)>, Fault> {
        match self.find(id)? {
            Some((place, dir)) => Ok(Some((place, self.load(place, &dir, id)?))),
            None => Ok(None),
        }
    }

    /// Every entry, the oldest first and those that can't be read last.
    pub fn list(&self) -> Result<Vec<Entry>, Fault> {
        let mut out = Vec::new();
        for place in Place::ALL {
            let Some(dir) = self.place(place)? else {
                continue;
            };
            for name in names(&dir)? {
                if let Some(id) = place.id(&name) {
                    out.push(Entry {
                        id: id.to_string(),
                        place,
                        record: self.load(place, &dir, id),
                    });
                }
            }
        }
        out.sort_by_cached_key(|e| {
            let written = e.record.as_ref().map_or(i64::MAX, |r| r.written);
            (written, e.id.clone())
        });
        Ok(out)
    }

    /// Change the record of `id`, written whole, or not at all when `f` refuses.
    pub fn change(
        &self,
        id: &str,
        f: impl FnOnce(&mut Record) -> Result<(), Fault>,
    ) -> Result<(), Fault> {
        let (place, dir) = self.find(id)?.ok_or_else(missing)?;
        let mut record = self.load(place, &dir, id)?;
        f(&mut record)?;
        self.store_record(place, &dir, id, &record)
    }

    fn store_record(
        &self,
        place: Place,
        dir: &OwnedFd,
        id: &str,
        record: &Record,
    ) -> Result<(), Fault> {
        if record.private.is_some() != (place == Place::Private) {
            return Err(Fault::broken("the entry doesn't fit its place"));
        }
        let bytes = record.bytes()?;
        let (holder, name) = self.holder(place, dir, id, Others::Nothing)?;
        self.probe("start");
        self.replace(&holder, &name, &bytes)
    }

    /// The entry `id`, whose text a person or a delegate is shown. The first
    /// time starts its 90 days; a later one doesn't move them.
    pub fn mark_shown(&self, id: &str) -> Result<(), Fault> {
        let (place, dir) = self.find(id)?.ok_or_else(missing)?;
        let mut record = self.load(place, &dir, id)?;
        if record.first_shown.is_none() {
            record.first_shown = Some((self.store.clock)());
            self.store_record(place, &dir, id, &record)?;
        }
        Ok(())
    }

    /// Delete the entry `id`. A damaged one goes too, and one whose mode was
    /// loosened; one of a newer format or of another account doesn't.
    pub fn remove(&self, id: &str) -> Result<(), Fault> {
        let (place, dir) = self.find(id)?.ok_or_else(missing)?;
        if let Err(Fault::Refused(why)) = self.load_as(place, &dir, id, Others::Anything) {
            return Err(Fault::Refused(why));
        }
        self.probe("start");
        self.take_out(place, &dir, id)
    }

    /// Put a private finding back among the ordinary reports, without any
    /// approval. Only an *unsure* one whose cause may lie in shirabe.
    pub fn not_private(&self, id: &str) -> Result<(), Fault> {
        let (place, dir) = self.find(id)?.ok_or_else(missing)?;
        let mut record = self.load(place, &dir, id)?;
        let Some(private) = record.private else {
            return Err(Fault::refused("this entry isn't private"));
        };
        if private.certainty == Certainty::Clear {
            return Err(Fault::refused(
                "this is clearly a weakness, so it stays private",
            ));
        }
        if private.cause_outside {
            return Err(Fault::refused(
                "its cause is outside shirabe, so it stays private",
            ));
        }
        self.probe("start");
        let open = self.made_place(Place::Open)?;
        // The one step that moves it. From here on it is read as moved, and
        // what follows only writes down what reading already does.
        fs::renameat(&dir, id, &open, id).map_err(unusable)?;
        self.probe("folder renamed");
        sync(&open)?;
        sync(&dir)?;
        record.moved_from_private();
        self.store_record(Place::Open, &open, id, &record)
    }
}
