//! Git, asked about one folder and against a deadline. What the environment
//! says about another repository is dropped, and the repository's file watcher
//! isn't started. Its other settings hold: a filter it has for its files can
//! run when git compares them, as with any `git diff` there.

use std::io::{self, Read};
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::time::{Duration, Instant};

/// The longest answer that's taken.
const MAX_ANSWER: u64 = 64 * 1024 * 1024;

/// A source that couldn't be read. Says nothing about why: that could quote a
/// name.
pub(super) struct Unread;

impl From<io::Error> for Unread {
    fn from(_: io::Error) -> Unread {
        Unread
    }
}

/// What git prints for `args` in `dir`.
pub(super) fn git(dir: &Path, args: &[&str], by: Instant) -> Result<String, Unread> {
    asked(dir, args, by)?.ok_or(Unread)
}

/// What git prints, or `None` when it exits 1, its word for "there is none".
pub(super) fn asked(dir: &Path, args: &[&str], by: Instant) -> Result<Option<String>, Unread> {
    let mut command = Command::new("git");
    command.args(["-c", "core.fsmonitor=false", "-C"]);
    command.arg(dir).args(args);
    for key in [
        "GIT_DIR",
        "GIT_WORK_TREE",
        "GIT_COMMON_DIR",
        "GIT_INDEX_FILE",
        "GIT_NAMESPACE",
        "GIT_OBJECT_DIRECTORY",
        "GIT_ALTERNATE_OBJECT_DIRECTORIES",
        // One file in the place of all the settings.
        "GIT_CONFIG",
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
    let bytes = match read {
        Ok(Ok(bytes)) if bytes.len() as u64 <= MAX_ANSWER => bytes,
        _ => {
            let _ = child.kill();
            let _ = child.wait();
            return Err(Unread);
        }
    };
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
