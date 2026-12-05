//! The read ledger, the recheck and `change_token`.
//!
//! Every read the seam makes records one entry: the bytes a file gave (its
//! path relative to the sessions directory, the byte count consumed and
//! their SHA-256), a path found absent, a path that couldn't be read with
//! its category, or a virtual entry (a directory's name set, one entry of
//! a context manifest, or the result of one of koto's crate walks). Stat
//! data rides along for the recheck but never enters the token.
//!
//! A walk opens its files inside koto's crate, so the ledger can't record
//! them one by one. It records what the walk answered instead (the names
//! and the walk's states, as a digest), and the recheck repeats the walk:
//! the token then covers what decided membership, not the files behind it.
//!
//! `change_token` is the SHA-256, in lowercase hex, of a domain tag, the
//! document kind, the canonical arguments and the entries sorted by path.
//! `read_at`, `schema_revision` and the order of reads stay out of it, so the
//! same store gives the same token on every run.
//!
//! The recheck re-stats every entry after assembly and re-reads only an
//! entry whose stat moved; identical bytes under a new inode and time, as a
//! cloud pull leaves them, re-hash equal and change nothing.

use sha2::{Digest, Sha256};

/// The tag the token's hash starts with.
pub const TOKEN_DOMAIN: &str = "shirabe-dashboard/change-token/v1\n";

/// What a file's stat says, as far as the recheck compares it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FileStat {
    pub len: u64,
    pub mtime: (i64, i64),
    pub ctime: (i64, i64),
    pub ino: u64,
    pub dev: u64,
    pub mode: u32,
}

/// How much of a file's bytes a read consumed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Cut {
    /// Every byte.
    Whole,
    /// Up to and including the last newline: a log, whose unfinished last
    /// line isn't read yet.
    LastNewline,
}

impl Cut {
    /// The part of `bytes` this cut consumes.
    pub fn apply(self, bytes: &[u8]) -> &[u8] {
        match self {
            Cut::Whole => bytes,
            Cut::LastNewline => match bytes.iter().rposition(|&b| b == b'\n') {
                Some(i) => &bytes[..=i],
                None => &[],
            },
        }
    }
}

/// What one entry records.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EntryKind {
    /// A file read: `len` bytes consumed with digest `sha`.
    File {
        cut: Cut,
        cap: u64,
        len: u64,
        sha: [u8; 32],
        stat: FileStat,
    },
    /// A path found absent.
    Absent,
    /// A path that couldn't be read, with a fixed category.
    Unreadable {
        category: &'static str,
        cap: u64,
        stat: Option<FileStat>,
    },
    /// A directory's name set.
    Names { sha: [u8; 32], stat: FileStat },
    /// One entry of a context manifest file: the canonical JSON of
    /// `keys.<key>`, or of nothing when the manifest has no such key.
    ManifestKey {
        key: String,
        cap: u64,
        sha: [u8; 32],
        stat: FileStat,
    },
    /// One of koto's crate walks: the digest of what it answered, or the
    /// fixed category it failed with. Recorded at [`WalkKind::path`].
    Walk {
        walk: WalkKind,
        outcome: Result<[u8; 32], &'static str>,
    },
}

/// Which of koto's crate walks an entry records, with its argument.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WalkKind {
    /// `names_with_prefix`: the sessions whose names start with `prefix`.
    Names { prefix: String },
    /// `holder_chain` from `holder`: the stretch of successions it is in.
    Chain { holder: String },
    /// `reports` of `holder`: the sessions it dispatched.
    Reports { holder: String },
}

impl WalkKind {
    /// The path the walk's entry is keyed by. A chain or reports walk sits
    /// under its holder's directory (`<holder>/`), so the session filters
    /// ([`Entry::in_session`], [`Ledger::sessions`]) treat it as one of the
    /// holder's inputs. The names walk reads the sessions directory itself,
    /// which koto's crate calls `.`; it is no session's.
    pub fn path(&self) -> String {
        match self {
            WalkKind::Names { .. } => ".".to_string(),
            WalkKind::Chain { holder } | WalkKind::Reports { holder } => format!("{holder}/"),
        }
    }

    /// The walk's name in the token.
    fn tag(&self) -> &'static str {
        match self {
            WalkKind::Names { .. } => "names",
            WalkKind::Chain { .. } => "chain",
            WalkKind::Reports { .. } => "reports",
        }
    }

    /// The walk's argument in the token.
    fn arg(&self) -> &str {
        match self {
            WalkKind::Names { prefix } => prefix,
            WalkKind::Chain { holder } | WalkKind::Reports { holder } => holder,
        }
    }
}

/// One ledger entry.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entry {
    /// The path relative to the sessions directory, `/`-separated.
    pub path: String,
    pub kind: EntryKind,
}

impl Entry {
    /// Whether the entry is one of session `name`'s files. The ledger keys
    /// a session's files as `<session>/...` under the sessions directory;
    /// a public run's dispatcher filter, like [`Ledger::sessions`], relies
    /// on that.
    pub fn in_session(&self, name: &str) -> bool {
        self.path
            .strip_prefix(name)
            .is_some_and(|rest| rest.starts_with('/'))
    }

    /// The entry's line in the token's hash.
    fn token_line(&self) -> String {
        match &self.kind {
            EntryKind::File { len, sha, .. } => {
                format!("file\t{}\t{len}\t{}", self.path, hex(sha))
            }
            EntryKind::Absent => format!("absent\t{}", self.path),
            EntryKind::Unreadable { category, .. } => {
                format!("unreadable\t{}\t{category}", self.path)
            }
            EntryKind::Names { sha, .. } => format!("names\t{}\t{}", self.path, hex(sha)),
            EntryKind::ManifestKey { key, sha, .. } => {
                format!("manifest-key\t{}\t{key}\t{}", self.path, hex(sha))
            }
            EntryKind::Walk { walk, outcome } => {
                let found = match outcome {
                    Ok(sha) => hex(sha),
                    Err(category) => format!("!{category}"),
                };
                format!(
                    "walk\t{}\t{}\t{}\t{found}",
                    self.path,
                    walk.tag(),
                    walk.arg()
                )
            }
        }
    }

    /// The key entries sort by: the path, then the walk's name, then the
    /// manifest key or the walk's argument.
    fn sort_key(&self) -> (&str, &str, &str) {
        let (tag, sub) = match &self.kind {
            EntryKind::ManifestKey { key, .. } => ("", key.as_str()),
            EntryKind::Walk { walk, .. } => (walk.tag(), walk.arg()),
            _ => ("", ""),
        };
        (self.path.as_str(), tag, sub)
    }
}

/// Every read a run made, in the order it made them.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Ledger {
    entries: Vec<Entry>,
}

impl Ledger {
    /// An empty ledger.
    pub fn new() -> Ledger {
        Ledger::default()
    }

    /// Record `entry`.
    pub fn push(&mut self, entry: Entry) {
        self.entries.push(entry);
    }

    /// The entries in read order.
    pub fn entries(&self) -> &[Entry] {
        &self.entries
    }

    /// The ledger with only the entries `keep` accepts: the partition a
    /// public document's token and recheck cover.
    pub fn retain(&self, keep: impl Fn(&Entry) -> bool) -> Ledger {
        Ledger {
            entries: self.entries.iter().filter(|e| keep(e)).cloned().collect(),
        }
    }

    /// The koto session names the ledger's paths start with, sorted and
    /// without repeats: every session the read touched. The names walk's
    /// entry is keyed by the sessions directory itself (`.`), which is no
    /// session, so it adds nothing.
    pub fn sessions(&self) -> Vec<String> {
        let mut names: Vec<String> = self
            .entries
            .iter()
            .filter(|e| {
                !matches!(
                    e.kind,
                    EntryKind::Walk {
                        walk: WalkKind::Names { .. },
                        ..
                    }
                )
            })
            .filter_map(|e| e.path.split('/').next())
            .filter(|n| !n.is_empty())
            .map(str::to_string)
            .collect();
        names.sort();
        names.dedup();
        names
    }

    /// Every path the ledger names, sorted and without repeats.
    pub fn paths(&self) -> Vec<String> {
        let mut paths: Vec<String> = self.entries.iter().map(|e| e.path.clone()).collect();
        paths.sort();
        paths.dedup();
        paths
    }

    /// `change_token` for a document of `kind` read with the canonical
    /// arguments `args` (name, value pairs in a fixed order).
    pub fn change_token(&self, kind: &str, args: &[(&str, &str)]) -> String {
        let mut h = Sha256::new();
        h.update(TOKEN_DOMAIN.as_bytes());
        h.update(format!("kind\t{kind}\n").as_bytes());
        for (name, value) in args {
            h.update(format!("arg\t{name}\t{value}\n").as_bytes());
        }
        let mut sorted: Vec<&Entry> = self.entries.iter().collect();
        sorted.sort_by(|a, b| a.sort_key().cmp(&b.sort_key()));
        let mut lines: Vec<String> = sorted.iter().map(|e| e.token_line()).collect();
        lines.dedup();
        for line in lines {
            h.update(line.as_bytes());
            h.update(b"\n");
        }
        hex(h.finalize().as_slice())
    }
}

/// What the recheck needs from the file-access layer.
pub trait Recheck {
    /// The path's stat, not following a final symlink. `Ok(None)` when the
    /// path is absent; `Err` with a category when it can't be stat'd.
    fn restat(&self, rel: &str) -> Result<Option<FileStat>, &'static str>;
    /// Read the file again, as the original read did. `Ok(None)` when absent.
    fn reread(&self, rel: &str, cap: u64) -> Result<Option<Vec<u8>>, &'static str>;
    /// The directory's name set again, filtered as the original read did.
    /// `Ok(None)` when absent.
    fn relist(&self, rel: &str) -> Result<Option<Vec<String>>, &'static str>;
    /// Repeat one of koto's crate walks, as the original read made it:
    /// the digest of what it answers, or the fixed category it fails with.
    fn rewalk(&self, walk: &WalkKind) -> Result<[u8; 32], &'static str>;
}

/// Recheck every entry of `ledger`. `true` when any input really changed
/// since the read that consumed it.
pub fn recheck<A: Recheck + ?Sized>(ledger: &Ledger, access: &A) -> bool {
    let mut changed = false;
    for entry in ledger.entries() {
        if entry_changed(entry, access) {
            changed = true;
        }
    }
    changed
}

fn entry_changed<A: Recheck + ?Sized>(entry: &Entry, access: &A) -> bool {
    let now = access.restat(&entry.path);
    match &entry.kind {
        EntryKind::Absent => !matches!(now, Ok(None)),
        EntryKind::File {
            cut,
            cap,
            len,
            sha,
            stat,
        } => match now {
            Ok(Some(s)) if s == *stat => false,
            Ok(Some(_)) => match access.reread(&entry.path, *cap) {
                Ok(Some(bytes)) => {
                    let consumed = cut.apply(&bytes);
                    consumed.len() as u64 != *len || digest(consumed) != *sha
                }
                _ => true,
            },
            _ => true,
        },
        EntryKind::Unreadable {
            category,
            cap,
            stat,
        } => match now {
            Ok(Some(s)) if Some(s) == *stat => false,
            Ok(Some(_)) => !matches!(access.reread(&entry.path, *cap), Err(c) if c == *category),
            Ok(None) => true,
            Err(c) => c != *category,
        },
        EntryKind::Names { sha, stat } => match now {
            Ok(Some(s)) if s == *stat => false,
            Ok(Some(_)) => match access.relist(&entry.path) {
                Ok(Some(names)) => names_digest(&names) != *sha,
                _ => true,
            },
            _ => true,
        },
        EntryKind::ManifestKey {
            key,
            cap,
            sha,
            stat,
        } => match now {
            Ok(Some(s)) if s == *stat => false,
            Ok(Some(_)) => match access.reread(&entry.path, *cap) {
                Ok(Some(bytes)) => manifest_key_digest(&bytes, key).0 != *sha,
                _ => true,
            },
            _ => true,
        },
        // The walk's files are opened inside koto's crate, so no stat here
        // tells whether they moved (the stat above is of the holder's
        // directory, or of the sessions directory, and is only taken so
        // every entry's path is looked at once). The walk always runs again,
        // and it changed when its answer, or the way it failed, differs.
        EntryKind::Walk { walk, outcome } => access.rewalk(walk) != *outcome,
    }
}

/// SHA-256 of `bytes`.
pub fn digest(bytes: &[u8]) -> [u8; 32] {
    Sha256::digest(bytes).into()
}

/// The digest a directory's name set records: the sorted names, one per
/// line.
pub fn names_digest(names: &[String]) -> [u8; 32] {
    let mut sorted: Vec<&String> = names.iter().collect();
    sorted.sort();
    let mut h = Sha256::new();
    for n in sorted {
        h.update(n.as_bytes());
        h.update(b"\n");
    }
    h.finalize().into()
}

/// One manifest entry as JSON, when the manifest parses: `Some(Some(v))`
/// for `keys.<key>`, `Some(None)` when it has no such key, `None` when the
/// manifest isn't JSON of the shape `{"keys": {...}}`.
pub fn manifest_entry(bytes: &[u8], key: &str) -> Option<Option<serde_json::Value>> {
    let v: serde_json::Value = serde_json::from_slice(bytes).ok()?;
    let keys = v.get("keys")?.as_object()?;
    Some(keys.get(key).cloned())
}

/// The digest a manifest entry records, with the entry it found. The JSON
/// is serde_json's canonical form (sorted keys, no spaces), so rewriting the
/// manifest for another key leaves this entry's digest alone.
pub fn manifest_key_digest(
    bytes: &[u8],
    key: &str,
) -> ([u8; 32], Option<Option<serde_json::Value>>) {
    let found = manifest_entry(bytes, key);
    let text = match &found {
        None => "!malformed".to_string(),
        Some(None) => "!absent".to_string(),
        Some(Some(v)) => serde_json::to_string(v).unwrap_or_default(),
    };
    (digest(text.as_bytes()), found)
}

/// Lowercase hex of `bytes`.
pub fn hex(bytes: &[u8]) -> String {
    let mut s = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        s.push_str(&format!("{b:02x}"));
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;
    use std::collections::HashMap;

    fn stat(n: u64) -> FileStat {
        FileStat {
            len: n,
            mtime: (n as i64, 0),
            ctime: (n as i64, 0),
            ino: n,
            dev: 1,
            mode: 0o100644,
        }
    }

    fn file(path: &str, cut: Cut, bytes: &[u8], st: FileStat) -> Entry {
        let consumed = cut.apply(bytes);
        Entry {
            path: path.into(),
            kind: EntryKind::File {
                cut,
                cap: 1 << 20,
                len: consumed.len() as u64,
                sha: digest(consumed),
                stat: st,
            },
        }
    }

    /// An in-memory file system for the recheck, logging what it's asked.
    #[derive(Default)]
    struct Mem {
        files: HashMap<String, (Vec<u8>, FileStat)>,
        dirs: HashMap<String, (Vec<String>, FileStat)>,
        /// What each walk answers now, by its path; a walk not here fails
        /// as `unreadable`.
        walks: HashMap<String, Result<[u8; 32], &'static str>>,
        log: RefCell<Vec<String>>,
    }

    impl Recheck for Mem {
        fn restat(&self, rel: &str) -> Result<Option<FileStat>, &'static str> {
            self.log.borrow_mut().push(format!("stat {rel}"));
            Ok(self
                .files
                .get(rel)
                .map(|f| f.1)
                .or_else(|| self.dirs.get(rel).map(|d| d.1)))
        }
        fn reread(&self, rel: &str, _cap: u64) -> Result<Option<Vec<u8>>, &'static str> {
            self.log.borrow_mut().push(format!("hash {rel}"));
            Ok(self.files.get(rel).map(|f| f.0.clone()))
        }
        fn relist(&self, rel: &str) -> Result<Option<Vec<String>>, &'static str> {
            self.log.borrow_mut().push(format!("list {rel}"));
            Ok(self.dirs.get(rel).map(|d| d.0.clone()))
        }
        fn rewalk(&self, walk: &WalkKind) -> Result<[u8; 32], &'static str> {
            let at = walk.path();
            self.log.borrow_mut().push(format!("walk {at}"));
            self.walks.get(&at).copied().unwrap_or(Err("unreadable"))
        }
    }

    fn walk_entry(walk: WalkKind, outcome: Result<[u8; 32], &'static str>) -> Entry {
        Entry {
            path: walk.path(),
            kind: EntryKind::Walk { walk, outcome },
        }
    }

    #[test]
    fn a_walk_is_walked_again_and_changes_only_when_its_answer_does() {
        let chain = WalkKind::Chain {
            holder: "s2".into(),
        };
        let mut mem = Mem::default();
        mem.walks.insert("s2/".into(), Ok(digest(b"s1 s2")));
        let mut ledger = Ledger::new();
        ledger.push(walk_entry(chain.clone(), Ok(digest(b"s1 s2"))));
        assert!(!recheck(&ledger, &mem));
        // Every recheck runs the walk again; no stat can stand in for it.
        assert_eq!(*mem.log.borrow(), ["stat s2/", "walk s2/"]);

        // A new member: changed.
        mem.walks.insert("s2/".into(), Ok(digest(b"s1 s2 s3")));
        assert!(recheck(&ledger, &mem));

        // A walk that now fails: changed. One that fails the same way: not.
        mem.walks.insert("s2/".into(), Err("unreadable"));
        assert!(recheck(&ledger, &mem));
        let mut failed = Ledger::new();
        failed.push(walk_entry(chain.clone(), Err("unreadable")));
        assert!(!recheck(&failed, &mem));
        mem.walks.insert("s2/".into(), Err("unknown name"));
        assert!(recheck(&failed, &mem));
    }

    #[test]
    fn a_walk_entry_sits_with_its_holder_and_the_names_walk_with_no_session() {
        let chain = walk_entry(
            WalkKind::Chain {
                holder: "coord".into(),
            },
            Ok(digest(b"x")),
        );
        let reports = walk_entry(
            WalkKind::Reports {
                holder: "coord".into(),
            },
            Ok(digest(b"x")),
        );
        let names = walk_entry(
            WalkKind::Names {
                prefix: "co".into(),
            },
            Ok(digest(b"x")),
        );
        assert!(chain.in_session("coord"));
        assert!(reports.in_session("coord"));
        assert!(!names.in_session("coord"));
        assert!(!names.in_session("."));
        let mut ledger = Ledger::new();
        ledger.push(chain.clone());
        ledger.push(reports.clone());
        ledger.push(names.clone());
        assert_eq!(ledger.sessions(), ["coord"]);

        // Two walks of one holder are two lines of the token, and each
        // walk's answer is in it.
        let args = [("session", "coord")];
        let mut one = Ledger::new();
        one.push(chain.clone());
        assert_ne!(
            one.change_token("session", &args),
            ledger.change_token("session", &args)
        );
        let mut other = Ledger::new();
        other.push(walk_entry(
            WalkKind::Chain {
                holder: "coord".into(),
            },
            Ok(digest(b"y")),
        ));
        assert_ne!(
            one.change_token("session", &args),
            other.change_token("session", &args)
        );
        let mut failed = Ledger::new();
        failed.push(walk_entry(
            WalkKind::Chain {
                holder: "coord".into(),
            },
            Err("unreadable"),
        ));
        assert_ne!(
            one.change_token("session", &args),
            failed.change_token("session", &args)
        );
    }

    #[test]
    fn an_entry_is_in_a_session_only_under_its_directory() {
        let at = |path: &str| Entry {
            path: path.into(),
            kind: EntryKind::Absent,
        };
        assert!(at("coord/ctx/record/holdings").in_session("coord"));
        assert!(!at("coord").in_session("coord"));
        assert!(!at("coord-2/ctx/x").in_session("coord"));
        assert!(!at("worker/ctx/coord/x").in_session("coord"));
    }

    #[test]
    fn the_token_ignores_read_order_and_stat_data() {
        let a = file("s/log", Cut::LastNewline, b"h\ne1\n", stat(1));
        let b = Entry {
            path: "s/ctx/home_pr".into(),
            kind: EntryKind::Absent,
        };
        let mut l1 = Ledger::new();
        l1.push(a.clone());
        l1.push(b.clone());
        let mut l2 = Ledger::new();
        l2.push(b);
        let mut a2 = a;
        if let EntryKind::File { stat: s, .. } = &mut a2.kind {
            *s = stat(9);
        }
        l2.push(a2);
        let args = [("session", "s"), ("mode", "full")];
        assert_eq!(
            l1.change_token("session", &args),
            l2.change_token("session", &args)
        );
        assert_ne!(
            l1.change_token("session", &args),
            l1.change_token("session", &[("session", "t"), ("mode", "full")])
        );
        assert_eq!(l1.change_token("session", &args).len(), 64);
    }

    #[test]
    fn a_log_cut_leaves_out_an_unfinished_last_line() {
        assert_eq!(Cut::LastNewline.apply(b"h\ne1\ne2"), b"h\ne1\n");
        assert_eq!(Cut::LastNewline.apply(b"no newline"), b"");
        assert_eq!(Cut::Whole.apply(b"x"), b"x");
    }

    #[test]
    fn the_recheck_rehashes_only_a_moved_stat_and_sees_real_changes_only() {
        let mut mem = Mem::default();
        mem.files
            .insert("s/log".into(), (b"h\ne1\n".to_vec(), stat(1)));
        let mut ledger = Ledger::new();
        ledger.push(file("s/log", Cut::LastNewline, b"h\ne1\n", stat(1)));
        assert!(!recheck(&ledger, &mem));
        assert_eq!(*mem.log.borrow(), ["stat s/log"]);

        // Identical bytes under a new stat: re-hashed, unchanged.
        mem.log.borrow_mut().clear();
        mem.files
            .insert("s/log".into(), (b"h\ne1\n".to_vec(), stat(2)));
        assert!(!recheck(&ledger, &mem));
        assert_eq!(*mem.log.borrow(), ["stat s/log", "hash s/log"]);

        // An unfinished line appended: unchanged.
        mem.files
            .insert("s/log".into(), (b"h\ne1\ne2".to_vec(), stat(3)));
        assert!(!recheck(&ledger, &mem));

        // The line finished: changed.
        mem.files
            .insert("s/log".into(), (b"h\ne1\ne2\n".to_vec(), stat(4)));
        assert!(recheck(&ledger, &mem));

        // A same-size rewrite of a consumed line: changed.
        mem.files
            .insert("s/log".into(), (b"h\nE1\n".to_vec(), stat(5)));
        assert!(recheck(&ledger, &mem));
    }

    #[test]
    fn an_absent_path_that_appears_is_a_change() {
        let mut mem = Mem::default();
        let mut ledger = Ledger::new();
        ledger.push(Entry {
            path: "s/ctx/home_pr".into(),
            kind: EntryKind::Absent,
        });
        assert!(!recheck(&ledger, &mem));
        mem.files
            .insert("s/ctx/home_pr".into(), (b"x".to_vec(), stat(1)));
        assert!(recheck(&ledger, &mem));
    }

    #[test]
    fn a_name_set_changes_only_when_its_names_do() {
        let mut mem = Mem::default();
        let names = vec!["a".to_string()];
        mem.dirs.insert("d".into(), (names.clone(), stat(1)));
        let mut ledger = Ledger::new();
        ledger.push(Entry {
            path: "d".into(),
            kind: EntryKind::Names {
                sha: names_digest(&names),
                stat: stat(1),
            },
        });
        assert!(!recheck(&ledger, &mem));
        mem.dirs.insert("d".into(), (names, stat(2)));
        assert!(!recheck(&ledger, &mem));
        mem.dirs
            .insert("d".into(), (vec!["b".to_string()], stat(3)));
        assert!(recheck(&ledger, &mem));
    }

    #[test]
    fn a_manifest_key_ignores_other_keys() {
        let m1 = br#"{"keys":{"record/holdings":{"created_at":"t1","size":1},"other":{"created_at":"t0"}}}"#;
        let m2 = br#"{"keys":{"other":{"created_at":"t9"},"record/holdings":{"size":1,"created_at":"t1"}}}"#;
        let m3 = br#"{"keys":{"record/holdings":{"created_at":"t2","size":1}}}"#;
        let d = |b: &[u8]| manifest_key_digest(b, "record/holdings").0;
        assert_eq!(d(m1), d(m2));
        assert_ne!(d(m1), d(m3));
        assert_eq!(
            manifest_entry(m1, "missing"),
            Some(None),
            "a manifest without the key"
        );
        assert_eq!(manifest_entry(b"[]", "x"), None);
    }
}
