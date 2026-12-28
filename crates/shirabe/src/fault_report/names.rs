//! The names this machine can list for itself: the repository and its owner,
//! its folders and branches, the git and the system user, the host and the
//! sessions. A report about shirabe holds none of them.
//!
//! Each source is read by itself and against a deadline. One that fails or
//! isn't done by then is reported as missing, never as a source without names.
//! Nothing here asks a server.

use std::collections::{BTreeMap, BTreeSet};
use std::ffi::{CStr, OsStr};
use std::io;
use std::path::{Path, PathBuf};
use std::sync::mpsc;
use std::time::{Duration, Instant};

use serde_json::Value;

use super::git::{asked, git, Unread};
use super::places::{stat, Places};
use super::settings::Repo;
use crate::harness_record::{account_home, harness_id, newest_record};
use crate::koto_store::{locate_store, KotoEnv, StoreError};

/// Folders a tool puts packages into. The names of the packages count, those
/// of the many folders inside them don't. So do a folder's with a
/// `CACHEDIR.TAG` in it.
const PACKAGES: [&str; 3] = ["node_modules", "site-packages", "dist-packages"];

/// Names by what they are, a fixed phrase. Without `Debug`, so that nothing
/// prints one by accident.
#[derive(Default, Clone)]
pub struct Names {
    /// What a name is, by the name.
    pub found: BTreeMap<String, &'static str>,
    /// The sources that couldn't be read.
    pub missing: Vec<&'static str>,
}

type Source = Box<dyn FnOnce(Instant) -> Result<List, Unread> + Send>;

/// The sources that hang on a place: what's missing without one, and how it's
/// read.
type OfPlace = fn(&Path, Instant) -> Result<List, Unread>;
const OF_REPOSITORY: [(&str, OfPlace); 3] = [
    ("the repository", repository),
    ("the folders", folders),
    ("the branches", branches),
];
const OF_FOLDER: (&str, OfPlace) = ("the git user", git_user);

impl Names {
    /// The names as they are now for a process in `cwd`, collected within
    /// `limit`. Without a `cwd`, the folder being gone, whatever hangs on it is
    /// missing: it isn't a place outside a repository.
    pub fn collect(cwd: Option<&Path>, limit: Duration) -> Names {
        match cwd {
            Some(cwd) => Names::collect_in(&[cwd.to_path_buf()], limit),
            None => {
                let mut names = Names::collect_in(&[], limit);
                let of_place = OF_REPOSITORY.iter().chain([&OF_FOLDER]);
                names.missing.extend(of_place.map(|(label, _)| *label));
                names
            }
        }
    }

    /// The names as they are now for a session that worked in `places` or
    /// reached them, collected within `limit`. These are the ones a text is
    /// checked for.
    pub fn of_places(places: &Places, limit: Duration) -> Names {
        let all: Vec<PathBuf> = places
            .folders
            .iter()
            .chain(&places.reached)
            .cloned()
            .collect();
        Names::collect_in(&all, limit)
    }

    fn collect_in(folders: &[PathBuf], limit: Duration) -> Names {
        let mut names = Names::default();
        let mut sources: Vec<(&'static str, Source)> = Vec::new();
        let mut places = BTreeSet::new();
        for folder in folders {
            let root = root_of(folder);
            let place = root.clone().unwrap_or_else(|| folder.clone());
            if !places.insert(place.clone()) {
                continue;
            }
            let of_place = OF_REPOSITORY.iter().filter(|_| root.is_some());
            for (label, read) in of_place.chain([&OF_FOLDER]) {
                let (at, read) = (place.clone(), *read);
                sources.push((label, Box::new(move |by| read(&at, by))));
            }
        }
        sources.push(("the system user", Box::new(|_| system_user())));
        sources.push(("the host", Box::new(|_| host())));
        sources.push(("the sessions", Box::new(sessions)));

        let by = Instant::now() + limit;
        let waiting: Vec<_> = sources
            .into_iter()
            .map(|(label, source)| {
                let (tx, rx) = mpsc::channel();
                std::thread::spawn(move || {
                    let _ = tx.send(source(by));
                });
                (label, rx)
            })
            .collect();
        for (label, rx) in waiting {
            // A little longer than the source itself has, so that one that
            // stops in time still says so.
            let left = by.saturating_duration_since(Instant::now()) + Duration::from_millis(20);
            match rx.recv_timeout(left) {
                Ok(Ok(list)) => {
                    for (name, what) in list.0 {
                        names.found.entry(name).or_insert(what);
                    }
                }
                _ if names.missing.contains(&label) => {}
                _ => names.missing.push(label),
            }
        }
        names
    }
}

/// The repository that holds `dir`: its work tree, or the repository itself
/// when it's a bare one.
pub fn root_of(dir: &Path) -> Option<PathBuf> {
    Repo::root_of(dir).or_else(|| dir.ancestors().find(|d| is_bare(d)).map(Path::to_path_buf))
}

fn is_bare(dir: &Path) -> bool {
    dir.join("HEAD").is_file() && dir.join("objects").is_dir() && dir.join("refs").is_dir()
}

#[derive(Default)]
struct List(Vec<(String, &'static str)>);

impl List {
    /// The name as a whole.
    fn whole(&mut self, name: &str, what: &'static str) {
        let name = name.trim();
        let short = name.chars().count() < 2;
        // A folder `12` or `2025` would refuse every such number.
        let number = name.len() < 5 && name.bytes().all(|b| b.is_ascii_digit());
        if !short && !number {
            self.0.push((name.to_string(), what));
        }
    }

    /// The name, and each of its parts of `least` characters or more.
    fn parts(&mut self, name: &str, least: usize, what: &'static str) {
        self.whole(name, what);
        for part in name.split(|c: char| !c.is_alphanumeric()) {
            if part.chars().count() >= least {
                self.whole(part, what);
            }
        }
    }

    /// The name, and each of its levels with their parts.
    fn levels(&mut self, name: &str, what: &'static str) {
        self.whole(name, what);
        for level in name.split('/') {
            self.parts(level, 3, what);
        }
    }

    fn email(&mut self, address: &str, what: &'static str) {
        self.whole(address, what);
        let (local, domain) = address.split_once('@').unwrap_or((address, ""));
        self.parts(local, 2, what);
        self.parts(domain, 3, what);
    }
}

fn repository(root: &Path, by: Instant) -> Result<List, Unread> {
    const REPOSITORY: &str = "the name of the repository";
    const OWNER: &str = "the repository's owner or server";
    let mut list = List::default();
    if let Some(name) = root.file_name() {
        list.parts(&name.to_string_lossy(), 3, REPOSITORY);
    }
    for (key, value) in config(root, r"^remote\..*\.(url|pushurl)$", by)? {
        if let Some(remote) = key.strip_prefix("remote.") {
            if let Some((name, _)) = remote.rsplit_once('.') {
                list.parts(name, 3, "the name of a remote");
            }
        }
        let address = value.split_once("://").map_or(value.as_str(), |(_, a)| a);
        let address = address.trim_end_matches('/');
        let address = address.strip_suffix(".git").unwrap_or(address);
        let mut levels: Vec<&str> = address
            .split(['/', ':', '@'])
            .filter(|l| !l.is_empty())
            .collect();
        if let Some(name) = levels.pop() {
            list.parts(name, 3, REPOSITORY);
        }
        for level in levels {
            list.parts(level, 3, OWNER);
        }
    }
    // The other checkouts of the same repository.
    for line in git(root, &["worktree", "list", "--porcelain"], by)?.lines() {
        if let Some(path) = line.strip_prefix("worktree ") {
            if let Some(name) = Path::new(path).file_name() {
                list.parts(&name.to_string_lossy(), 3, REPOSITORY);
            }
        }
    }
    Ok(list)
}

fn folders(root: &Path, by: Instant) -> Result<List, Unread> {
    let mut list = List::default();
    for above in root.ancestors().skip(1) {
        if let Some(name) = above.file_name() {
            list.parts(&name.to_string_lossy(), 3, "a folder above the repository");
        }
    }
    // A bare one has no folders but git's own.
    let mut open = Vec::new();
    if !is_bare(root) {
        open.push((root.to_path_buf(), Inside::Tree));
    }
    while let Some((dir, inside)) = open.pop() {
        if Instant::now() >= by {
            return Err(Unread);
        }
        let entries = match std::fs::read_dir(&dir) {
            Ok(e) => e,
            Err(e) if dir != root && e.kind() == io::ErrorKind::NotFound => continue,
            Err(e) => return Err(e.into()),
        };
        for entry in entries {
            let entry = entry?;
            let name = entry.file_name();
            let kind = entry.file_type()?;
            if name == ".git" {
                continue;
            }
            // A link's name counts; where it leads is another place.
            let folder_link = kind.is_symlink() && entry.path().is_dir();
            if !kind.is_dir() && !folder_link {
                continue;
            }
            let text = name.to_string_lossy();
            if inside == Inside::Packages {
                // Their parts are mostly plain words.
                list.whole(&text, "the name of a package in the repository");
            } else {
                list.parts(&text, 3, "the name of a folder in the repository");
            }
            if !kind.is_dir() {
                continue;
            }
            let packages = PACKAGES.iter().any(|p| OsStr::new(p) == name)
                || stat(&entry.path().join("CACHEDIR.TAG"))?.is_some();
            // The packages of one owner stand in a folder `@owner`.
            if packages || (inside == Inside::Packages && text.starts_with('@')) {
                open.push((entry.path(), Inside::Packages));
            } else if inside == Inside::Tree {
                open.push((entry.path(), Inside::Tree));
            }
        }
    }
    Ok(list)
}

/// What the folders in a folder are.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Inside {
    Tree,
    Packages,
}

fn branches(root: &Path, by: Instant) -> Result<List, Unread> {
    const BRANCH: &str = "the name of a branch or a part of it";
    let mut list = List::default();
    let all = git(
        root,
        &[
            "for-each-ref",
            "--format=%(refname)",
            "refs/heads",
            "refs/remotes",
        ],
        by,
    )?;
    // Git leaves out a reference it can't read, and says so only in passing.
    let mut names: BTreeSet<String> = all.lines().map(str::to_string).collect();
    let common = git(root, &["rev-parse", "--git-common-dir"], by)?;
    let common = root.join(common.trim_end_matches('\n'));
    let mut open = vec!["refs/heads".to_string(), "refs/remotes".to_string()];
    while let Some(at) = open.pop() {
        if !stat(&common.join(&at))?.is_some_and(|m| m.is_dir()) {
            continue;
        }
        for entry in std::fs::read_dir(common.join(&at))? {
            let entry = entry?;
            let name = format!("{at}/{}", entry.file_name().to_string_lossy());
            if entry.file_type()?.is_dir() {
                open.push(name);
            } else {
                names.insert(name.trim_end_matches(".lock").to_string());
            }
        }
    }
    for name in &names {
        if let Some(local) = name.strip_prefix("refs/heads/") {
            list.levels(local, BRANCH);
        } else if let Some(remote) = name.strip_prefix("refs/remotes/") {
            let (_, branch) = remote.split_once('/').unwrap_or(("", remote));
            list.levels(branch, BRANCH);
        }
    }
    // A branch without a commit is no reference yet.
    let head = asked(root, &["symbolic-ref", "--quiet", "--short", "HEAD"], by)?;
    if let Some(head) = head {
        list.levels(head.trim_end(), BRANCH);
    }
    Ok(list)
}

fn git_user(cwd: &Path, by: Instant) -> Result<List, Unread> {
    const USER: &str = "the git user";
    let mut list = List::default();
    let mut values: Vec<String> = config(
        cwd,
        r"^((user|author|committer)\.(name|email)|github\.user|credential\..*username)$",
        by,
    )?
    .into_iter()
    .map(|(_, value)| value)
    .collect();
    for key in [
        "GIT_AUTHOR_NAME",
        "GIT_AUTHOR_EMAIL",
        "GIT_COMMITTER_NAME",
        "GIT_COMMITTER_EMAIL",
        "EMAIL",
    ] {
        values.extend(std::env::var(key));
    }
    for value in values {
        if value.contains('@') {
            list.email(&value, USER);
        } else {
            list.parts(&value, 2, USER);
        }
    }
    Ok(list)
}

fn system_user() -> Result<List, Unread> {
    const USER: &str = "the system user";
    let mut list = List::default();
    for key in ["USER", "LOGNAME"] {
        if let Ok(name) = std::env::var(key) {
            list.parts(&name, 2, USER);
        }
    }
    let (login, full) = account().ok_or(Unread)?;
    list.parts(&login, 2, USER);
    // The other fields are a room and telephone numbers.
    list.parts(full.split(',').next().unwrap_or(""), 2, USER);
    Ok(list)
}

/// The account's login and its full name from the user database.
fn account() -> Option<(String, String)> {
    // SAFETY: getpwuid_r writes into the buffers we own; the returned pointer
    // aliases `pwd`, which outlives the read.
    unsafe {
        let mut pwd: libc::passwd = std::mem::zeroed();
        let mut buf = vec![0 as libc::c_char; 16 * 1024];
        let mut result: *mut libc::passwd = std::ptr::null_mut();
        let rc = libc::getpwuid_r(
            libc::getuid(),
            &mut pwd,
            buf.as_mut_ptr(),
            buf.len(),
            &mut result,
        );
        if rc != 0 || result.is_null() || pwd.pw_name.is_null() {
            return None;
        }
        let text = |p: *const libc::c_char| {
            if p.is_null() {
                String::new()
            } else {
                CStr::from_ptr(p).to_string_lossy().into_owned()
            }
        };
        Some((text(pwd.pw_name), text(pwd.pw_gecos)))
    }
}

fn host() -> Result<List, Unread> {
    const HOST: &str = "the name of this machine";
    let mut list = List::default();
    let mut buf = [0u8; 256];
    // SAFETY: gethostname writes at most `buf.len()` bytes into a buffer we
    // own for the call.
    let rc = unsafe { libc::gethostname(buf.as_mut_ptr().cast::<libc::c_char>(), buf.len()) };
    if rc != 0 {
        return Err(Unread);
    }
    let end = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
    list.parts(&String::from_utf8_lossy(&buf[..end]), 3, HOST);
    for key in ["HOSTNAME", "HOST", "KOTO_MACHINE_NAME"] {
        if let Ok(name) = std::env::var(key) {
            list.parts(&name, 3, HOST);
        }
    }
    Ok(list)
}

/// This session's id and names, the names of the sessions the harness lists
/// as running, and those of koto's runs. The parts of a name count only for
/// this session: the others are many, and their parts are mostly plain words.
fn sessions(by: Instant) -> Result<List, Unread> {
    const SESSION: &str = "the name of a session or a run";
    let mut list = List::default();
    let harness = account_home().ok_or(Unread)?.join(".claude");
    if let Some(id) = harness_id() {
        list.whole(&id, SESSION);
        list.whole(id.split('-').next().unwrap_or(""), SESSION);
        let record =
            newest_record(&harness.join("projects"), &format!("{id}.jsonl")).ok_or(Unread)?;
        for name in titles(&record)? {
            list.parts(&name, 3, SESSION);
        }
    }
    for entry in entries(&harness.join("sessions"))? {
        if entry.extension() != Some(OsStr::new("json")) {
            continue;
        }
        if let Some(name) = running(&entry, by)?.get("name").and_then(Value::as_str) {
            list.whole(name, SESSION);
        }
    }
    match locate_store(&KotoEnv::from_process()) {
        Ok(store) => {
            for run in entries(&store.sessions_dir)? {
                if let Some(name) = run.file_name().filter(|_| run.is_dir()) {
                    list.whole(&name.to_string_lossy(), SESSION);
                }
            }
        }
        // No run was ever kept here.
        Err(StoreError::Missing | StoreError::NoRoot) => {}
        Err(_) => return Err(Unread),
    }
    Ok(list)
}

/// What the harness says about a running session. Its file can be half written
/// for a moment. One that's gone belonged to a session that ended.
fn running(file: &Path, by: Instant) -> Result<Value, Unread> {
    let by = by.min(Instant::now() + Duration::from_millis(200));
    loop {
        // A pipe would hold the read for ever.
        match super::places::stat(file)? {
            None => return Ok(Value::Null),
            Some(m) if !m.is_file() => return Err(Unread),
            Some(_) => {}
        }
        let text = match std::fs::read(file) {
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Value::Null),
            text => text?,
        };
        match serde_json::from_slice(&text) {
            Ok(says) => return Ok(says),
            Err(_) if Instant::now() < by => std::thread::sleep(Duration::from_millis(20)),
            Err(_) => return Err(Unread),
        }
    }
}

/// What a folder holds; nothing when there is no such folder.
fn entries(dir: &Path) -> Result<Vec<PathBuf>, Unread> {
    match std::fs::read_dir(dir) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(Vec::new()),
        Err(e) => Err(e.into()),
        Ok(all) => Ok(all.map(|e| Ok(e?.path())).collect::<io::Result<_>>()?),
    }
}

/// Every name the harness's record gives its session.
fn titles(record: &Path) -> Result<Vec<String>, Unread> {
    use std::io::BufRead;
    let mut names = Vec::new();
    if !record.metadata()?.is_file() {
        return Err(Unread);
    }
    let mut file = io::BufReader::new(std::fs::File::open(record)?);
    let mut line = Vec::new();
    while file.read_until(b'\n', &mut line)? > 0 {
        // Such an entry is short; one with a text in it can be very long.
        if line.len() < 4096 {
            if let Ok(entry) = serde_json::from_slice::<Value>(&line) {
                for key in ["customTitle", "agentName"] {
                    if let Some(name) = entry.get(key).and_then(Value::as_str) {
                        names.push(name.to_string());
                    }
                }
            }
        }
        line.clear();
    }
    names.sort();
    names.dedup();
    Ok(names)
}

/// The keys and values of git's settings that match `pattern`.
fn config(dir: &Path, pattern: &str, by: Instant) -> Result<Vec<(String, String)>, Unread> {
    let all = asked(dir, &["config", "--null", "--get-regexp", pattern], by)?;
    Ok(all
        .unwrap_or_default()
        .split('\0')
        .filter_map(|entry| entry.split_once('\n'))
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect())
}
