//! The names this machine can list for itself: the repository and its owner,
//! its folders and branches, the git and the system user, the host and the
//! sessions. A report about shirabe holds none of them.
//!
//! Each source is read by itself and against a deadline. One that fails or
//! isn't done by then is reported as missing, never as a source without names.
//! Nothing here asks a server.

use std::collections::BTreeMap;
use std::ffi::{CStr, OsStr};
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::time::{Duration, Instant};

use serde_json::Value;

use super::settings::Repo;
use crate::harness_record::{account_home, harness_id, newest_record};
use crate::koto_store::{locate_store, KotoEnv, StoreError};

/// Folders whose own folders are named by the packages a tool put there.
const PACKAGES: [&str; 5] = [
    "node_modules",
    "site-packages",
    "__pycache__",
    ".venv",
    ".tox",
];

/// The longest answer of git that's taken.
const MAX_ANSWER: u64 = 64 * 1024 * 1024;

/// A source that couldn't be read. Says nothing about why: that could quote a
/// name.
struct Unread;

impl From<io::Error> for Unread {
    fn from(_: io::Error) -> Unread {
        Unread
    }
}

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

impl Names {
    /// The names as they are now for a process in `cwd`, collected within
    /// `limit`. Without a `cwd`, the folder being gone, whatever hangs on it is
    /// missing: it isn't a place outside a repository.
    pub fn collect(cwd: Option<&Path>, limit: Duration) -> Names {
        let mut names = Names::default();
        let mut sources: Vec<(&'static str, Source)> = Vec::new();
        if let Some(root) = cwd.and_then(Repo::root_of) {
            let (a, b, c) = (root.clone(), root.clone(), root);
            sources.push(("the repository", Box::new(move |by| repository(&a, by))));
            sources.push(("the folders", Box::new(move |by| folders(&b, by))));
            sources.push(("the branches", Box::new(move |by| branches(&c, by))));
        }
        match cwd.map(Path::to_path_buf) {
            Some(at) => sources.push(("the git user", Box::new(move |by| git_user(&at, by)))),
            None => names.missing.extend([
                "the repository",
                "the folders",
                "the branches",
                "the git user",
            ]),
        }
        sources.push(("the system user", Box::new(|_| system_user())));
        sources.push(("the host", Box::new(|_| host())));
        sources.push(("the sessions", Box::new(|_| sessions())));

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
                _ => names.missing.push(label),
            }
        }
        names
    }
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
    let mut open = vec![root.to_path_buf()];
    while let Some(dir) = open.pop() {
        if Instant::now() >= by {
            return Err(Unread);
        }
        let entries = match std::fs::read_dir(&dir) {
            Ok(e) => e,
            // Gone since, or closed to this account and so to its sessions.
            Err(e)
                if dir != root
                    && matches!(
                        e.kind(),
                        io::ErrorKind::NotFound | io::ErrorKind::PermissionDenied
                    ) =>
            {
                continue
            }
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
            list.parts(
                &name.to_string_lossy(),
                3,
                "the name of a folder in the repository",
            );
            let packages = PACKAGES.iter().any(|p| OsStr::new(p) == name)
                || entry.path().join("CACHEDIR.TAG").is_file();
            if kind.is_dir() && !packages {
                open.push(entry.path());
            }
        }
    }
    Ok(list)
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
    for name in all.lines() {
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
fn sessions() -> Result<List, Unread> {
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
        // A session that ends takes its file along.
        let Ok(text) = std::fs::read(&entry) else {
            continue;
        };
        let name = serde_json::from_slice::<Value>(&text)
            .ok()
            .and_then(|v| Some(v.get("name")?.as_str()?.to_string()));
        if let Some(name) = name {
            list.whole(&name, SESSION);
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

fn git(dir: &Path, args: &[&str], by: Instant) -> Result<String, Unread> {
    asked(dir, args, by)?.ok_or(Unread)
}

/// What git prints, or `None` when it exits 1, its word for "there is none".
fn asked(dir: &Path, args: &[&str], by: Instant) -> Result<Option<String>, Unread> {
    let mut command = Command::new("git");
    // No program of the repository's own choice runs.
    command.args(["-c", "core.fsmonitor=false", "-C"]);
    command.arg(dir).args(args);
    for key in [
        "GIT_DIR",
        "GIT_WORK_TREE",
        "GIT_COMMON_DIR",
        "GIT_INDEX_FILE",
        "GIT_NAMESPACE",
    ] {
        command.env_remove(key);
    }
    let mut child = command
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()?;
    let out = child.stdout.take().ok_or(Unread)?;
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let mut bytes = Vec::new();
        let read = out.take(MAX_ANSWER + 1).read_to_end(&mut bytes);
        let _ = tx.send(read.map(|_| bytes));
    });
    let read = rx.recv_timeout(by.saturating_duration_since(Instant::now()));
    let Ok(Ok(bytes)) = read else {
        let _ = child.kill();
        let _ = child.wait();
        return Err(Unread);
    };
    if bytes.len() as u64 > MAX_ANSWER {
        let _ = child.kill();
        let _ = child.wait();
        return Err(Unread);
    }
    // It closed its output, so it's as good as gone.
    let status = loop {
        match child.try_wait()? {
            Some(status) => break status,
            None if Instant::now() < by => std::thread::sleep(Duration::from_millis(2)),
            None => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(Unread);
            }
        }
    };
    match status.code() {
        Some(0) => Ok(Some(String::from_utf8_lossy(&bytes).into_owned())),
        Some(1) => Ok(None),
        _ => Err(Unread),
    }
}
