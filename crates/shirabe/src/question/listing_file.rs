//! The file a full listing goes to, so that `first --listing` can read it.
//!
//! `first` names a place for it, `pending --listing-file` writes it there, and
//! `first --listing` reads it. The place is a new name each time, so one pass
//! never picks up the list of another.
//!
//! The file holds the texts of questions. It lies in
//! `$XDG_STATE_HOME/shirabe/listings/` (else
//! `$HOME/.local/state/shirabe/listings/`), a directory of mode 0700, and is
//! itself 0600. A directory that others can enter, that isn't this user's or
//! that is a link is left as it is, and nothing is written there.
//!
//! The file is written beside its place and put there whole, so a listing that
//! was cut off never stands under that name. Nothing already at the place is
//! replaced. Writing one removes those older than a day.
//!
//! When it couldn't be written, the caller has the output of `pending` itself,
//! often in the file of a background command. That file can hold more than the
//! listing, so [`read`] looks for the listing in it.

use std::fs;
use std::io::Write;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::Duration;

use serde_json::Value;

use super::kept;

const NAME_DIGITS: usize = 32;
const ENDING: &str = ".json";
/// Added to the name while the file is being written.
const UNFINISHED: &str = ".part";
/// How long a listing is left for the pass that asked for it.
const KEPT_FOR: Duration = Duration::from_secs(24 * 60 * 60);

fn dir() -> Option<PathBuf> {
    kept::state_dir("listings")
}

/// A new place for a listing. It only names it: nothing is created. `None`
/// when there is no home to put it in, or when the path couldn't stand between
/// single quotes in a shell line, which is where a session puts it.
pub(super) fn new_place() -> Option<String> {
    let mut rnd = [0u8; NAME_DIGITS / 2];
    getrandom::getrandom(&mut rnd).ok()?;
    let hex: String = rnd.iter().map(|b| format!("{b:02x}")).collect();
    let path = dir()?.join(format!("{hex}{ENDING}"));
    let path = path.to_str()?;
    (!path.contains(|c: char| c == '\'' || c.is_control())).then(|| path.to_string())
}

/// Whether `name` is one [`new_place`] gives.
fn is_place(name: &str) -> bool {
    name.strip_suffix(ENDING).is_some_and(|hex| {
        hex.len() == NAME_DIGITS && hex.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
    })
}

/// Put `listing` whole at `place`, as `first` named it, and remove the old
/// ones. The error says why it isn't there.
pub(super) fn write(place: &Path, listing: &Value) -> Result<(), String> {
    let dir = dir().ok_or("there is no home directory to keep it in")?;
    let name = place.file_name().and_then(|n| n.to_str());
    let name = match name {
        Some(n) if is_place(n) && place.parent() == Some(dir.as_path()) => n,
        _ => return Err("it isn't a place `shirabe question first` named".into()),
    };
    private(&dir)?;
    let part = dir.join(format!("{name}{UNFINISHED}"));
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&part)
        .map_err(|e| e.to_string())?;
    let put = file
        .write_all(format!("{listing}\n").as_bytes())
        // Unlike a rename, a link never replaces what is at the place.
        .and_then(|_| fs::hard_link(&part, place));
    let _ = fs::remove_file(&part);
    put.map_err(|e| e.to_string())?;
    remove_old(&dir);
    Ok(())
}

/// Make the directory when it isn't there, and refuse one that isn't private.
fn private(dir: &Path) -> Result<(), String> {
    if fs::symlink_metadata(dir).is_err() {
        if let Some(above) = dir.parent() {
            fs::create_dir_all(above).map_err(|e| e.to_string())?;
        }
        match fs::DirBuilder::new().mode(0o700).create(dir) {
            // Another listing made it first.
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {}
            made => made.map_err(|e| e.to_string())?,
        }
    }
    if kept::private_dir(dir) {
        Ok(())
    } else {
        Err("its directory is a link, isn't yours or lets others in".into())
    }
}

/// Remove the listings older than [`KEPT_FOR`], and what a write that was
/// stopped left. Only ordinary files with a name of [`new_place`]'s go. One
/// that can't be removed stays.
fn remove_old(dir: &Path) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let ours = name
            .to_str()
            .is_some_and(|n| is_place(n.strip_suffix(UNFINISHED).unwrap_or(n)));
        // An entry's metadata is a link's own, not that of what it names.
        let old = entry.metadata().is_ok_and(|m| {
            m.is_file()
                && m.modified()
                    .is_ok_and(|t| t.elapsed().is_ok_and(|age| age > KEPT_FOR))
        });
        if ours && old {
            let _ = fs::remove_file(entry.path());
        }
    }
}

/// The listing in `file`: the first whole JSON object that begins a line and
/// says in `listing` that one was made. Text before and after it is passed
/// over. A refusal is an object too, without that field.
pub(super) fn read(file: &Path) -> Option<Value> {
    let bytes = fs::read(file).ok()?;
    let mut at = 0;
    while at < bytes.len() {
        if bytes[at] == b'{' {
            let mut values =
                serde_json::Deserializer::from_slice(&bytes[at..]).into_iter::<Value>();
            if let Some(Ok(v)) = values.next() {
                if v.get("listing").is_some_and(Value::is_string) {
                    return Some(v);
                }
                // What stands inside a whole object isn't one of its own.
                at += values.byte_offset();
            }
        }
        at += bytes[at..].iter().position(|b| *b == b'\n')? + 1;
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_place_has_a_name_of_its_own_form() {
        let hex = "0123456789abcdef0123456789abcdef";
        assert!(is_place(&format!("{hex}.json")));
        for name in [
            hex.to_string(),
            format!("{hex}.json.part"),
            format!("{hex}0.json"),
            format!("{}.json", &hex[1..]),
            format!("{}.json", hex.to_uppercase()),
            format!(".{hex}.json"),
            "notes.json".to_string(),
        ] {
            assert!(!is_place(&name), "{name}");
        }
    }
}
