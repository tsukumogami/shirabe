//! The version and the checksums of the plugin's files, as they were when a
//! text was written. A later version can then tell whether the fault lay in
//! shirabe as published.
//!
//! A checksum is git's for a file's bytes, the one a published tag lists
//! (`git hash-object --no-filters`). A symbolic link has the checksum of the
//! path it names and is never followed. It's computed here and not by git,
//! which may be missing or be another program of that name on the caller's
//! PATH.

use std::collections::BTreeMap;
use std::io;
use std::os::unix::ffi::OsStrExt;
use std::path::Path;

use serde::{Deserialize, Serialize};
use sha1::{Digest, Sha1};

use super::Fault;

/// The most files and bytes a plugin folder may hold to be noted: many times
/// what a published version has, and still read within a few seconds.
const MAX_FILES: usize = 20_000;
const MAX_BYTES: u64 = 256 * 1024 * 1024;

/// The form of the file. Raised when a field, the checksum or what is left
/// out changes, so that a later version can tell the two apart.
const FORMAT: u64 = 1;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Sums {
    format: u64,
    /// The version the plugin's manifest names.
    pub version: Option<String>,
    /// Checksum by path below the plugin's folder.
    pub files: BTreeMap<String, String>,
}

impl Sums {
    pub fn of(plugin: &Path) -> Result<Sums, Fault> {
        let mut files = BTreeMap::new();
        let mut bytes = 0;
        walk(plugin, "", &mut files, &mut bytes)
            .map_err(|_| Fault::broken("the plugin's files can't be read"))?;
        Ok(Sums {
            format: FORMAT,
            version: version(plugin),
            files,
        })
    }

    pub fn to_bytes(&self) -> Result<Vec<u8>, Fault> {
        serde_json::to_vec(self).map_err(|_| Fault::broken("the checksums can't be written down"))
    }
}

/// The version in the plugin's manifest.
pub fn version(plugin: &Path) -> Option<String> {
    let text = super::settings::text_of(&plugin.join(".claude-plugin/plugin.json"))?;
    let manifest: serde_json::Value = serde_json::from_str(&text).ok()?;
    Some(manifest.get("version")?.as_str()?.to_string())
}

fn walk(
    dir: &Path,
    below: &str,
    files: &mut BTreeMap<String, String>,
    bytes: &mut u64,
) -> io::Result<()> {
    for entry in std::fs::read_dir(dir)? {
        let entry = entry?;
        let name = entry.file_name();
        // A checkout's own store is no file of the plugin.
        if below.is_empty() && name == ".git" {
            continue;
        }
        let path = format!("{below}{}", name.to_string_lossy());
        let kind = entry.file_type()?;
        if kind.is_dir() {
            walk(&entry.path(), &format!("{path}/"), files, bytes)?;
            continue;
        }
        let content = if kind.is_symlink() {
            std::fs::read_link(entry.path())?
                .as_os_str()
                .as_bytes()
                .to_vec()
        } else if kind.is_file() {
            *bytes += entry.metadata()?.len();
            if *bytes > MAX_BYTES {
                return Err(io::ErrorKind::InvalidData.into());
            }
            std::fs::read(entry.path())?
        } else {
            continue;
        };
        files.insert(path, blob(&content));
        if files.len() > MAX_FILES {
            return Err(io::ErrorKind::InvalidData.into());
        }
    }
    Ok(())
}

/// git's checksum of a file with this content.
pub fn blob(content: &[u8]) -> String {
    let mut h = Sha1::new();
    h.update(format!("blob {}\0", content.len()).as_bytes());
    h.update(content);
    h.finalize().iter().map(|b| format!("{b:02x}")).collect()
}
