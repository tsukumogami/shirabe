//! Shared set-up for the dashboard tests: a throwaway copy of the fixture
//! store, stand-ins for koto, git and gh first on `PATH`, and runs of the
//! command through the binary and through the library.
//!
//! Every test works on its own copy of `tests/fixtures/dashboard/store`, so
//! the committed fixture is never touched. The binary runs with a cleared
//! environment: `KOTO_HOME` and `KOTO_SESSIONS_BASE` point at the copy,
//! `KOTO_MACHINE_NAME` names the fixture's machine, and `PATH` starts with a
//! directory whose `koto`, `git` and `gh` only log that they were called.

#![allow(dead_code)]

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

use serde_json::Value;
use shirabe::dashboard::redact::redact_calls;
use shirabe::dashboard::{run_in, run_with_access, Outcome, Request};
use shirabe::koto_store::{locate_store, FixtureAccess, KotoEnv};

pub const MACHINE: &str = "fixture-host";
pub const HOST_ID: &str = "5eed0001";
pub const COORD: &str = "coordinate-roadmap-demo-20261101T000000Z";
pub const ANCHOR_ID: &str = "7c9e6679-7425-40de-944b-e07fc1f90ae7";
pub const WORKER: &str = "execute-demo";
pub const PR12: &str = "https://github.com/example/tools/pull/12";

/// The committed fixture store.
pub fn fixture_store() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/dashboard/store")
}

/// The committed goldens.
pub fn golden(name: &str) -> String {
    let p = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/dashboard/golden")
        .join(name);
    fs::read_to_string(p).unwrap()
}

/// The shirabe checkout.
pub fn repo_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

/// The reference page.
pub fn page() -> String {
    fs::read_to_string(repo_root().join("docs/guides/dashboard-document.md")).unwrap()
}

fn copy_dir(from: &Path, to: &Path) {
    fs::create_dir_all(to).unwrap();
    for entry in fs::read_dir(from).unwrap() {
        let entry = entry.unwrap();
        let ty = entry.file_type().unwrap();
        let dest = to.join(entry.file_name());
        if ty.is_dir() {
            copy_dir(&entry.path(), &dest);
        } else {
            fs::copy(entry.path(), &dest).unwrap();
        }
    }
}

/// Which kind of store a copy is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Variant {
    /// A local store.
    Local,
    /// A cloud host's local mirror: koto's config names the cloud backend.
    Mirror,
    /// A store from before koto's last migration: no layout marker and no
    /// context manifests.
    PreMigration,
}

/// A throwaway copy of the fixture store, with a stand-in directory beside
/// it. Removed when dropped.
pub struct Store {
    pub base: PathBuf,
    pub root: PathBuf,
}

impl Drop for Store {
    fn drop(&mut self) {
        // A test may have locked the sessions directory.
        let _ = fs::set_permissions(self.sessions(), fs::Permissions::from_mode(0o755));
        let _ = fs::remove_dir_all(&self.base);
    }
}

const STUB: &str =
    "#!/bin/sh\nprintf '%s %s\\n' \"$(basename \"$0\")\" \"$*\" >>\"$STUB_LOG\"\nexit 1\n";

impl Store {
    pub fn new(variant: Variant) -> Store {
        static N: AtomicUsize = AtomicUsize::new(0);
        let n = N.fetch_add(1, Ordering::SeqCst);
        let base =
            std::env::temp_dir().join(format!("shirabe-dashboard-{}-{n}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        let root = base.join("koto");
        copy_dir(&fixture_store(), &root);
        let stubs = base.join("stubs");
        fs::create_dir_all(&stubs).unwrap();
        for name in ["koto", "git", "gh"] {
            let p = stubs.join(name);
            fs::write(&p, STUB).unwrap();
            fs::set_permissions(&p, fs::Permissions::from_mode(0o755)).unwrap();
        }
        let store = Store { base, root };
        match variant {
            Variant::Local => {}
            Variant::Mirror => {
                fs::write(
                    store.root.join("config.toml"),
                    "[session]\nbackend = \"cloud\"\n\n[machine]\nid = \"5eed0001\"\n",
                )
                .unwrap();
            }
            Variant::PreMigration => {
                fs::remove_file(store.sessions().join(".koto-store-layout")).unwrap();
                for entry in fs::read_dir(store.sessions()).unwrap() {
                    let m = entry.unwrap().path().join("ctx/manifest.json");
                    let _ = fs::remove_file(m);
                }
            }
        }
        store
    }

    pub fn sessions(&self) -> PathBuf {
        self.root.join("sessions")
    }

    pub fn session_dir(&self, name: &str) -> PathBuf {
        self.sessions().join(name)
    }

    pub fn log(&self, name: &str) -> PathBuf {
        self.session_dir(name)
            .join(format!("koto-{name}.state.jsonl"))
    }

    pub fn stub_log(&self) -> PathBuf {
        self.base.join("stub.log")
    }

    /// What the stand-ins logged; empty when none was called.
    pub fn stub_calls(&self) -> String {
        fs::read_to_string(self.stub_log()).unwrap_or_default()
    }

    /// The binary, with a cleared environment pointed at this store.
    pub fn command(&self) -> assert_cmd::Command {
        let mut cmd = assert_cmd::Command::cargo_bin("shirabe").unwrap();
        cmd.env_clear()
            .env(
                "PATH",
                format!("{}:/usr/bin:/bin", self.base.join("stubs").display()),
            )
            .env("HOME", self.base.join("home"))
            .env("KOTO_HOME", &self.root)
            .env("KOTO_SESSIONS_BASE", self.sessions())
            .env("KOTO_MACHINE_NAME", MACHINE)
            .env("STUB_LOG", self.stub_log());
        cmd
    }

    /// Run the binary with `args`.
    pub fn run(&self, args: &[&str]) -> Run {
        let out = self.command().args(args).output().unwrap();
        Run {
            code: out.status.code().unwrap_or(-1),
            stdout: out.stdout,
            stderr: String::from_utf8_lossy(&out.stderr).into_owned(),
        }
    }

    /// `dashboard --session <name> --json` through the binary.
    pub fn session(&self, name: &str) -> Run {
        self.run(&["dashboard", "--session", name, "--json"])
    }

    /// The environment the library run reads.
    pub fn env(&self) -> KotoEnv {
        KotoEnv {
            koto_root: Some(self.root.clone()),
            sessions_base: Some(self.sessions().display().to_string()),
            session_backend: None,
            machine_name: Some(MACHINE.to_string()),
        }
    }

    /// A library run through the stand-in, which `prepare` can set up.
    pub fn stand_in(&self, name: &str, prepare: impl FnOnce(&FixtureAccess)) -> (Lib, Vec<String>) {
        let located = locate_store(&self.env()).unwrap();
        let access = FixtureAccess::new(self.sessions());
        prepare(&access);
        let before = redact_calls();
        let outcome = run_with_access(&request(name), &located, &access, &mut || {});
        let lib = Lib::new(outcome, redact_calls() - before);
        (lib, access.calls())
    }

    /// A library run through the production reader, with `hook` run after
    /// assembly and before the recheck.
    pub fn production(&self, name: &str, hook: &mut dyn FnMut()) -> Lib {
        let before = redact_calls();
        let outcome = run_in(&self.env(), &request(name), hook);
        Lib::new(outcome, redact_calls() - before)
    }
}

/// A `--session <name> --json` request.
pub fn request(name: &str) -> Request {
    Request {
        session: Some(name.to_string()),
        json: true,
    }
}

/// A run of the binary.
pub struct Run {
    pub code: i32,
    pub stdout: Vec<u8>,
    pub stderr: String,
}

impl Run {
    pub fn text(&self) -> String {
        String::from_utf8(self.stdout.clone()).unwrap()
    }

    /// stdout as exactly one JSON document followed by one newline.
    pub fn doc(&self) -> Value {
        let text = self.text();
        assert!(text.ends_with('\n'), "no trailing newline: {text:?}");
        assert_eq!(text.matches('\n').count(), 1, "more than one line: {text}");
        serde_json::from_str(text.trim_end()).unwrap()
    }
}

/// A library run.
pub struct Lib {
    pub exit: u8,
    pub stdout: Vec<u8>,
    pub stderr: Vec<String>,
    pub redacts: usize,
    pub published_bytes: Option<Vec<u8>>,
}

impl Lib {
    fn new(o: Outcome, redacts: usize) -> Lib {
        let published_bytes = o
            .published
            .as_ref()
            .map(|p| shirabe::dashboard::render_json::to_bytes(p).unwrap());
        Lib {
            exit: o.exit,
            stdout: o.stdout,
            stderr: o.stderr,
            redacts,
            published_bytes,
        }
    }

    pub fn doc(&self) -> Value {
        serde_json::from_slice(&self.stdout).unwrap()
    }
}

/// Replace the value of the string key `key` in raw JSON with `<key>`.
pub fn mask_key(text: &str, key: &str) -> String {
    let needle = format!("\"{key}\":\"");
    let Some(start) = text.find(&needle) else {
        return text.to_string();
    };
    let from = start + needle.len();
    let end = from + text[from..].find('"').unwrap();
    format!("{}<{key}>{}", &text[..from], &text[end..])
}

/// Raw JSON with `read_at` and `change_token` masked.
pub fn masked(text: &str) -> String {
    mask_key(&mask_key(text, "read_at"), "change_token")
}

/// A document with `read_at` removed.
pub fn without_read_at(doc: &Value) -> Value {
    let mut d = doc.clone();
    d.as_object_mut().unwrap().remove("read_at");
    d
}

/// A document with `read_at` and `change_token` removed.
pub fn without_volatile(doc: &Value) -> Value {
    let mut d = without_read_at(doc);
    d.as_object_mut().unwrap().remove("change_token");
    d
}

/// The section's fact `name`.
pub fn fact<'a>(doc: &'a Value, name: &str) -> &'a Value {
    &doc["session"][name]
}

/// Every string anywhere in a JSON value.
pub fn strings(v: &Value, out: &mut Vec<String>) {
    match v {
        Value::String(s) => out.push(s.clone()),
        Value::Array(a) => a.iter().for_each(|x| strings(x, out)),
        Value::Object(o) => o.values().for_each(|x| strings(x, out)),
        _ => {}
    }
}

/// Set `path`'s modification time `secs` seconds ahead of now.
pub fn bump_mtime(path: &Path, secs: u64) {
    let t = std::time::SystemTime::now() + std::time::Duration::from_secs(secs);
    let f = fs::File::options().write(true).open(path).unwrap();
    f.set_modified(t).unwrap();
}

/// Rewrite `path` in place, same size, replacing `from` with `to`.
pub fn rewrite_in_place(path: &Path, from: &str, to: &str) {
    use std::io::{Seek, SeekFrom, Write};
    assert_eq!(from.len(), to.len());
    let text = fs::read_to_string(path).unwrap();
    let at = text
        .find(from)
        .unwrap_or_else(|| panic!("{from} not in {}", path.display()));
    let mut f = fs::File::options().write(true).open(path).unwrap();
    f.seek(SeekFrom::Start(at as u64)).unwrap();
    f.write_all(to.as_bytes()).unwrap();
}

/// Replace `path` by writing a new file and renaming it over the old one,
/// with `from` replaced by `to` (or the same bytes when both are empty).
pub fn replace_by_rename(path: &Path, from: &str, to: &str) {
    let text = fs::read_to_string(path).unwrap();
    let new = if from.is_empty() {
        text
    } else {
        assert!(text.contains(from));
        text.replacen(from, to, 1)
    };
    let tmp = path.with_extension("swap");
    fs::write(&tmp, new).unwrap();
    fs::rename(&tmp, path).unwrap();
}

/// Append raw text to `path`.
pub fn append(path: &Path, text: &str) {
    use std::io::Write;
    let mut f = fs::File::options().append(true).open(path).unwrap();
    f.write_all(text.as_bytes()).unwrap();
}

/// A log event line with `seq`, `timestamp`, `type` and `payload`.
pub fn event(seq: u64, timestamp: &str, ty: &str, payload: Value) -> String {
    serde_json::json!({"seq": seq, "timestamp": timestamp, "type": ty, "payload": payload})
        .to_string()
}

/// How many events `name`'s log holds.
pub fn event_count(store: &Store, name: &str) -> u64 {
    let text = fs::read_to_string(store.log(name)).unwrap();
    text.lines().count() as u64 - 1
}

/// Append one `transitioned` event to `name`'s log, at `timestamp`.
pub fn append_transition(store: &Store, name: &str, timestamp: &str) {
    let seq = event_count(store, name) + 1;
    let line = event(
        seq,
        timestamp,
        "transitioned",
        serde_json::json!({"from": "implementation", "to": "review", "condition_type": "auto"}),
    );
    append(&store.log(name), &format!("{line}\n"));
}

/// JSON parsed with every object's keys in the order the bytes hold them.
/// (`serde_json::Value` sorts them in this build, so it can't check order.)
#[derive(Debug, Clone, PartialEq)]
pub enum Ordered {
    Object(Vec<(String, Ordered)>),
    Array(Vec<Ordered>),
    Scalar(Value),
}

impl Ordered {
    /// Parse raw JSON bytes.
    pub fn parse(bytes: &[u8]) -> Ordered {
        serde_json::from_slice(bytes).unwrap()
    }

    /// The object's keys, in order.
    pub fn keys(&self) -> Vec<&str> {
        match self {
            Ordered::Object(entries) => entries.iter().map(|(k, _)| k.as_str()).collect(),
            other => panic!("not an object: {other:?}"),
        }
    }

    /// The value at `key` of an object.
    pub fn get(&self, key: &str) -> &Ordered {
        match self {
            Ordered::Object(entries) => entries
                .iter()
                .find(|(k, _)| k == key)
                .map(|(_, v)| v)
                .unwrap_or_else(|| panic!("no key {key}")),
            other => panic!("not an object: {other:?}"),
        }
    }

    /// The elements of an array.
    pub fn items(&self) -> &[Ordered] {
        match self {
            Ordered::Array(items) => items,
            other => panic!("not an array: {other:?}"),
        }
    }

    /// The scalar, `null` included.
    pub fn scalar(&self) -> &Value {
        match self {
            Ordered::Scalar(v) => v,
            other => panic!("not a scalar: {other:?}"),
        }
    }

    pub fn is_null(&self) -> bool {
        matches!(self, Ordered::Scalar(Value::Null))
    }
}

impl<'de> serde::Deserialize<'de> for Ordered {
    fn deserialize<D: serde::Deserializer<'de>>(d: D) -> Result<Ordered, D::Error> {
        use serde::de::{MapAccess, SeqAccess, Visitor};
        struct V;
        impl<'de> Visitor<'de> for V {
            type Value = Ordered;
            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("JSON")
            }
            fn visit_map<M: MapAccess<'de>>(self, mut m: M) -> Result<Ordered, M::Error> {
                let mut entries = Vec::new();
                while let Some((k, v)) = m.next_entry::<String, Ordered>()? {
                    entries.push((k, v));
                }
                Ok(Ordered::Object(entries))
            }
            fn visit_seq<S: SeqAccess<'de>>(self, mut s: S) -> Result<Ordered, S::Error> {
                let mut items = Vec::new();
                while let Some(v) = s.next_element::<Ordered>()? {
                    items.push(v);
                }
                Ok(Ordered::Array(items))
            }
            fn visit_bool<E>(self, v: bool) -> Result<Ordered, E> {
                Ok(Ordered::Scalar(Value::Bool(v)))
            }
            fn visit_i64<E>(self, v: i64) -> Result<Ordered, E> {
                Ok(Ordered::Scalar(Value::from(v)))
            }
            fn visit_u64<E>(self, v: u64) -> Result<Ordered, E> {
                Ok(Ordered::Scalar(Value::from(v)))
            }
            fn visit_f64<E>(self, v: f64) -> Result<Ordered, E> {
                Ok(Ordered::Scalar(Value::from(v)))
            }
            fn visit_str<E>(self, v: &str) -> Result<Ordered, E> {
                Ok(Ordered::Scalar(Value::String(v.to_string())))
            }
            fn visit_string<E>(self, v: String) -> Result<Ordered, E> {
                Ok(Ordered::Scalar(Value::String(v)))
            }
            fn visit_unit<E>(self) -> Result<Ordered, E> {
                Ok(Ordered::Scalar(Value::Null))
            }
            fn visit_none<E>(self) -> Result<Ordered, E> {
                Ok(Ordered::Scalar(Value::Null))
            }
        }
        d.deserialize_any(V)
    }
}
