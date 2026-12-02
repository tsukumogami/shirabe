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
use shirabe::dashboard::redact::{redact_calls, Published};
use shirabe::dashboard::time::Timestamp;
use shirabe::dashboard::visibility::{operator_uid, ListSource};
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

    /// The binary as a std `Command`, with the same environment, for a
    /// test that hands the child its own stdout.
    pub fn std_command(&self) -> std::process::Command {
        let mut cmd = std::process::Command::new(assert_cmd::cargo::cargo_bin("shirabe"));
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

    /// The shirabe config directory the runs read their lists from:
    /// `$HOME/.config/shirabe` under the binary's `HOME`.
    pub fn config_dir(&self) -> PathBuf {
        self.base.join("home/.config/shirabe")
    }

    /// Where library runs load their lists from.
    pub fn lists(&self) -> ListSource {
        ListSource {
            dir: Some(self.config_dir()),
            operator: operator_uid(),
        }
    }

    /// Write both list files, mode 0600.
    pub fn write_lists(&self, public: &str, private: &str) {
        let dir = self.config_dir();
        fs::create_dir_all(&dir).unwrap();
        for (name, text) in [("public-repos", public), ("private-repos", private)] {
            let p = dir.join(name);
            fs::write(&p, text).unwrap();
            fs::set_permissions(&p, fs::Permissions::from_mode(0o600)).unwrap();
        }
    }

    /// Write the suite's lists: `example/tools` and `example/both` public,
    /// `example/internal` and `example/both` private.
    pub fn standard_lists(&self) {
        self.write_lists(STANDARD_PUBLIC, STANDARD_PRIVATE);
    }

    /// A library run through the stand-in, which `prepare` can set up.
    pub fn stand_in(&self, name: &str, prepare: impl FnOnce(&FixtureAccess)) -> (Lib, Vec<String>) {
        self.stand_in_with(&request(name), Timestamp::now(), prepare)
    }

    /// A library run of `req` through the stand-in, read at `read_at`.
    pub fn stand_in_with(
        &self,
        req: &Request,
        read_at: Timestamp,
        prepare: impl FnOnce(&FixtureAccess),
    ) -> (Lib, Vec<String>) {
        let located = locate_store(&self.env()).unwrap();
        let access = FixtureAccess::new(self.sessions());
        prepare(&access);
        let before = redact_calls();
        let outcome = run_with_access(req, &located, &self.lists(), &access, &mut || {}, read_at);
        let lib = Lib::new(outcome, redact_calls() - before);
        (lib, access.calls())
    }

    /// A library run through the production reader, with `hook` run after
    /// assembly and before the recheck.
    pub fn production(&self, name: &str, hook: &mut dyn FnMut()) -> Lib {
        self.production_with(&request(name), hook)
    }

    /// A library run of `req` through the production reader.
    pub fn production_with(&self, req: &Request, hook: &mut dyn FnMut()) -> Lib {
        let before = redact_calls();
        let outcome = run_in(&self.env(), &self.lists(), req, hook);
        Lib::new(outcome, redact_calls() - before)
    }
}

pub const STANDARD_PUBLIC: &str = "example/tools\nexample/both\n";
pub const STANDARD_PRIVATE: &str = "example/internal\nexample/both\n";

/// A `--session <name> --json` request.
pub fn request(name: &str) -> Request {
    Request {
        session: Some(name.to_string()),
        json: true,
        ..Request::default()
    }
}

/// A `--session <name>` request with the given flags.
pub fn request_with(name: &str, json: bool, sources: bool, public: bool) -> Request {
    Request {
        session: Some(name.to_string()),
        json,
        sources,
        public,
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
    /// The published value, read through its fact accessors.
    pub published: Option<Published>,
    /// A serde serialization of the published value plus a newline,
    /// computed here without the JSON renderer.
    pub published_bytes: Option<Vec<u8>>,
}

impl Lib {
    fn new(o: Outcome, redacts: usize) -> Lib {
        let published_bytes = o.published.as_ref().map(|p| {
            let mut bytes = serde_json::to_vec(p).unwrap();
            bytes.push(b'\n');
            bytes
        });
        Lib {
            exit: o.exit,
            stdout: o.stdout,
            stderr: o.stderr,
            redacts,
            published: o.published,
            published_bytes,
        }
    }

    pub fn doc(&self) -> Value {
        serde_json::from_slice(&self.stdout).unwrap()
    }

    pub fn text(&self) -> String {
        String::from_utf8(self.stdout.clone()).unwrap()
    }

    pub fn published(&self) -> &Published {
        self.published.as_ref().unwrap()
    }
}

/// A serde serialization of `p` plus a newline: what `--json` must print
/// for it, computed without the JSON renderer.
pub fn serialized(p: &Published) -> Vec<u8> {
    let mut bytes = serde_json::to_vec(p).unwrap();
    bytes.push(b'\n');
    bytes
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

// ---------------------------------------------------------------------------
// Sessions a test writes into its store copy
// ---------------------------------------------------------------------------

/// A session a test adds to its copy of the store, written the way koto
/// writes one: a header, the events, the context files and the manifest,
/// every hash and size matching.
#[derive(Debug, Clone)]
pub struct Spec {
    pub name: String,
    pub template: String,
    pub created_at: String,
    pub plan_doc: Option<String>,
    pub state: Option<(String, String)>,
    pub dispatcher: Option<(String, String)>,
    pub keys: Vec<(String, Vec<u8>, String)>,
}

impl Spec {
    /// A worker created at 09:00:00 that moved to `implementation` at
    /// 09:05:00, with no dispatcher, document or key.
    pub fn worker(name: &str) -> Spec {
        Spec {
            name: name.to_string(),
            template: "execute".to_string(),
            created_at: "2026-11-01T09:00:00Z".to_string(),
            plan_doc: None,
            state: Some((
                "implementation".to_string(),
                "2026-11-01T09:05:00Z".to_string(),
            )),
            dispatcher: None,
            keys: Vec::new(),
        }
    }

    pub fn template(mut self, template: &str) -> Spec {
        self.template = template.to_string();
        self
    }

    pub fn created(mut self, at: &str) -> Spec {
        self.created_at = at.to_string();
        self
    }

    pub fn plan_doc(mut self, path: &str) -> Spec {
        self.plan_doc = Some(path.to_string());
        self
    }

    pub fn state(mut self, state: &str, at: &str) -> Spec {
        self.state = Some((state.to_string(), at.to_string()));
        self
    }

    /// A `dispatched-by` link to `coordinator`, written at `at`.
    pub fn dispatched_by(mut self, coordinator: &str, at: &str) -> Spec {
        self.dispatcher = Some((coordinator.to_string(), at.to_string()));
        self
    }

    /// A context key holding `value`, written at `at`.
    pub fn key(mut self, key: &str, value: impl Into<Vec<u8>>, at: &str) -> Spec {
        self.keys
            .push((key.to_string(), value.into(), at.to_string()));
        self
    }
}

fn sha_hex(bytes: &[u8]) -> String {
    use sha2::{Digest, Sha256};
    Sha256::digest(bytes)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

/// Write a session directory: header, events in time order, context files
/// and manifest. `keys` are `(key, value, written at, writer)`.
fn write_session(
    dir: &Path,
    header: Value,
    mut events: Vec<(String, String, Value)>,
    keys: &[(String, Vec<u8>, String, &str)],
) {
    let ctx = dir.join("ctx");
    fs::create_dir_all(&ctx).unwrap();
    let mut manifest = serde_json::Map::new();
    for (key, value, at, writer) in keys {
        let path = ctx.join(key);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, value).unwrap();
        let hash = sha_hex(value);
        manifest.insert(
            key.clone(),
            serde_json::json!({"created_at": at, "hash": hash, "size": value.len(), "writer": writer}),
        );
        events.push((
            at.clone(),
            "context_added".to_string(),
            serde_json::json!({"key": key, "hash": hash, "size": value.len(), "writer": writer}),
        ));
    }
    fs::write(
        ctx.join("manifest.json"),
        serde_json::json!({ "keys": manifest }).to_string(),
    )
    .unwrap();
    events.sort_by(|a, b| a.0.cmp(&b.0));
    let name = header["workflow"].as_str().unwrap().to_string();
    let mut text = format!("{header}\n");
    for (i, (at, ty, payload)) in events.into_iter().enumerate() {
        text.push_str(&event(i as u64 + 1, &at, &ty, payload));
        text.push('\n');
    }
    fs::write(dir.join(format!("koto-{name}.state.jsonl")), text).unwrap();
}

fn header(name: &str, template: &str, created_at: &str) -> Value {
    serde_json::json!({"schema_version": 1, "workflow": name, "template_hash": sha_hex(name.as_bytes()),
        "created_at": created_at, "session_id": "00000000-0000-4000-8000-000000000000",
        "template_name": template})
}

/// One holdings row, in the coordinator's shape.
pub fn holding(unit: &str, worker: &str, repo: &str, head: &str, pr: Option<&str>) -> Value {
    let pull_request = pr.map_or(String::new(), |url| {
        let n = url.rsplit('/').next().unwrap();
        format!("[#{n}]({url})")
    });
    serde_json::json!({"unit": unit, "entry_point": "work-on", "mode": "auto", "phase": "review",
        "dispatch_status": "dispatched", "return_path": "pr", "worker": worker, "repo": repo,
        "branch": format!("feat/{unit}"), "verified_head": head, "dispatched": "2026-11-01T09:00:02Z",
        "pull_request": pull_request})
}

impl Store {
    /// Add `spec` to this copy of the store.
    pub fn add_session(&self, spec: &Spec) {
        let dir = self.session_dir(&spec.name);
        let _ = fs::remove_dir_all(&dir);
        let mut variables = serde_json::Map::new();
        if let Some(p) = &spec.plan_doc {
            variables.insert("PLAN_DOC".into(), Value::String(p.clone()));
        }
        let mut events = vec![(
            spec.created_at.clone(),
            "workflow_initialized".to_string(),
            serde_json::json!({"template_path": format!("{}.md", spec.template),
                "variables": variables, "machine": MACHINE}),
        )];
        if let Some((state, at)) = &spec.state {
            events.push((
                at.clone(),
                "transitioned".to_string(),
                serde_json::json!({"from": null, "to": state, "condition_type": "auto"}),
            ));
        }
        let mut keys: Vec<(String, Vec<u8>, String, &str)> = spec
            .keys
            .iter()
            .map(|(k, v, at)| (k.clone(), v.clone(), at.clone(), "agent"))
            .collect();
        if let Some((coord, at)) = &spec.dispatcher {
            let body = serde_json::json!({"v": 1, "session": coord, "session_id": "x",
                "workspace": "fixture-workspace", "at": at, "via": "koto"});
            keys.push((
                format!("koto/links/dispatched-by/{coord}"),
                body.to_string().into_bytes(),
                at.clone(),
                "koto",
            ));
        }
        write_session(
            &dir,
            header(&spec.name, &spec.template, &spec.created_at),
            events,
            &keys,
        );
    }

    /// Add a coordinator whose `record/holdings`, written at `at`, holds
    /// `rows`.
    pub fn add_coordinator(&self, name: &str, rows: &[Value], at: &str) {
        self.add_coordinator_raw(name, Value::Array(rows.to_vec()).to_string().as_bytes(), at);
    }

    /// Add a coordinator whose `record/holdings` holds `holdings` as is.
    pub fn add_coordinator_raw(&self, name: &str, holdings: &[u8], at: &str) {
        let dir = self.session_dir(name);
        let _ = fs::remove_dir_all(&dir);
        let created = "2026-11-01T08:55:00Z";
        let events = vec![(
            created.to_string(),
            "workflow_initialized".to_string(),
            serde_json::json!({"template_path": "coordinate.md", "variables": {}, "machine": MACHINE}),
        )];
        let keys = [(
            "record/holdings".to_string(),
            holdings.to_vec(),
            at.to_string(),
            "agent",
        )];
        write_session(&dir, header(name, "coordinate", created), events, &keys);
    }

    /// Rewrite a coordinator's `record/holdings` with `rows`, keeping its
    /// manifest and log in step, as koto's next write would.
    pub fn rewrite_holdings(&self, name: &str, rows: &[Value], at: &str) {
        self.add_coordinator(name, rows, at);
    }
}

/// A snapshot of every path under `root`: its kind, size, modification
/// time, mode and, for a file, its content's hash. Directories' times are
/// included, so a created and removed temporary file shows.
pub fn snapshot(root: &Path) -> std::collections::BTreeMap<String, String> {
    use std::os::unix::fs::MetadataExt;
    let mut out = std::collections::BTreeMap::new();
    fn walk(base: &Path, dir: &Path, out: &mut std::collections::BTreeMap<String, String>) {
        let Ok(entries) = fs::read_dir(dir) else {
            return;
        };
        for entry in entries {
            let entry = entry.unwrap();
            let path = entry.path();
            let meta = fs::symlink_metadata(&path).unwrap();
            let rel = path.strip_prefix(base).unwrap().display().to_string();
            let hash = if meta.is_file() {
                sha_hex(&fs::read(&path).unwrap_or_default())
            } else {
                String::new()
            };
            out.insert(
                rel,
                format!(
                    "{:o} {} {}.{} {hash}",
                    meta.mode(),
                    meta.size(),
                    meta.mtime(),
                    meta.mtime_nsec()
                ),
            );
            if meta.is_dir() {
                walk(base, &path, out);
            }
        }
    }
    if let Ok(meta) = fs::symlink_metadata(root) {
        out.insert(
            ".".to_string(),
            format!("{:o} {}.{}", meta.mode(), meta.mtime(), meta.mtime_nsec()),
        );
    }
    walk(root, root, &mut out);
    out
}

// ---------------------------------------------------------------------------
// The `--public` fixture
// ---------------------------------------------------------------------------

/// A coordinator whose holdings name only `example/tools`.
pub const COORD_PUB: &str = "coordinate-public-demo-20261101T000000Z";
/// A coordinator holding an `example/internal` row beside the public one.
pub const COORD_PRIV: &str = "coordinate-private-demo-20261101T000000Z";
/// A coordinator holding an `example/both` row.
pub const COORD_BOTH: &str = "coordinate-both-demo-20261101T000000Z";
/// A coordinator whose holdings name no repository.
pub const COORD_EMPTY: &str = "coordinate-empty-demo-20261101T000000Z";
/// A coordinator whose holdings can't be read.
pub const COORD_BAD: &str = "coordinate-bad-demo-20261101T000000Z";

/// The public session dispatched by a public coordinator.
pub const PUB: &str = "execute-pub";
/// The public session dispatched by the private coordinator.
pub const WITHHELD: &str = "execute-guarded";
/// The verified head the private coordinator records for it.
pub const SECRET_HEAD: &str = "fedcba9";

pub fn tools_pr(n: u32) -> String {
    format!("https://github.com/example/tools/pull/{n}")
}

pub const HOLDINGS_AT: &str = "2026-11-01T09:30:00Z";
pub const LINK_AT: &str = "2026-11-01T09:00:02Z";
pub const PR_AT: &str = "2026-11-01T09:20:00Z";

/// The private coordinator's rows, with `head` as the public worker's
/// verified head.
pub fn private_rows(head: &str) -> Vec<Value> {
    vec![
        holding(
            "secret-unit",
            "execute-hidden",
            "example/internal",
            "",
            Some("https://github.com/example/internal/pull/7"),
        ),
        holding("work", WITHHELD, "example/tools", head, Some(&tools_pr(21))),
    ]
}

/// The sessions the `--public` suite reads, by what the lists make of
/// them, and the suite's lists. Every worker was created at 09:00:00,
/// moved to `implementation` at 09:05:00 and wrote its links at 09:20:00.
pub fn public_fixture(store: &Store) {
    store.standard_lists();
    store.add_coordinator(
        COORD_PUB,
        &[holding(
            "pub",
            PUB,
            "example/tools",
            "fed0001",
            Some(&tools_pr(20)),
        )],
        HOLDINGS_AT,
    );
    store.add_coordinator(COORD_PRIV, &private_rows(SECRET_HEAD), HOLDINGS_AT);
    store.add_coordinator(
        COORD_BOTH,
        &[holding(
            "both",
            "execute-by-both",
            "example/both",
            "b0b0b0b",
            Some(&tools_pr(23)),
        )],
        HOLDINGS_AT,
    );
    store.add_coordinator(COORD_EMPTY, &[], HOLDINGS_AT);
    store.add_coordinator_raw(COORD_BAD, b"not json", HOLDINGS_AT);

    let worker = |name: &str| Spec::worker(name);
    let dispatched = |name: &str, coord: &str, pr: u32| {
        worker(name)
            .dispatched_by(coord, LINK_AT)
            .key("pr_url", tools_pr(pr), PR_AT)
    };
    for spec in [
        dispatched(PUB, COORD_PUB, 20).plan_doc("docs/plans/PLAN-y.md"),
        dispatched(WITHHELD, COORD_PRIV, 21).plan_doc("docs/plans/PLAN-z.md"),
        dispatched("execute-by-both", COORD_BOTH, 23),
        dispatched("execute-by-empty", COORD_EMPTY, 24),
        dispatched("execute-by-bad", COORD_BAD, 25),
        worker("execute-case").key("pr_url", "https://github.com/Example/Tools/pull/22", PR_AT),
        worker("execute-home")
            .plan_doc("docs/plans/PLAN-home.md")
            .key("home_pr", tools_pr(26), "2026-11-01T09:10:00Z")
            .key("pr_url", tools_pr(27), PR_AT),
        worker("execute-private")
            .key("pr_url", tools_pr(28), PR_AT)
            .key(
                "home_pr",
                "https://github.com/example/internal/pull/3",
                "2026-11-01T09:10:00Z",
            ),
        worker("execute-both").key("pr_url", "https://github.com/example/both/pull/1", PR_AT),
        worker("execute-other").key("pr_url", "https://github.com/example/other/pull/1", PR_AT),
        worker("execute-plan-only").plan_doc("docs/plans/PLAN-only.md"),
        worker("execute-unparseable").key("pr_url", "https://github.com/example", PR_AT),
        worker("execute-gitlab").key("pr_url", "https://gitlab.com/example/tools/pull/1", PR_AT),
    ] {
        store.add_session(&spec);
    }
}

/// The fixture's sessions with their `full`-mode visibility under the
/// suite's lists.
pub const CLASSES: [(&str, &str); 14] = [
    ("execute-gitlab", "unknown"),
    (WORKER, "public"),
    (PUB, "public"),
    (WITHHELD, "public"),
    ("execute-by-both", "public"),
    ("execute-by-empty", "public"),
    ("execute-by-bad", "public"),
    ("execute-case", "public"),
    ("execute-home", "public"),
    ("execute-private", "private"),
    ("execute-both", "private"),
    ("execute-other", "unknown"),
    ("execute-plan-only", "unknown"),
    ("execute-unparseable", "unknown"),
];

/// A name the store doesn't hold.
pub const MISSING: &str = "execute-nothing";
