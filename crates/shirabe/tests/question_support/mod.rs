//! Shared set-up for the `shirabe question` tests: a scratch directory with
//! the koto stand-in first on `PATH`, and helpers to read its call log and
//! serve its records.
#![allow(dead_code)]

use std::path::{Path, PathBuf};

use assert_cmd::Command;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

pub fn fixture(name: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/question")
        .join(name)
}

pub struct Standin {
    pub root: PathBuf,
    pub data: PathBuf,
    bin: PathBuf,
}

impl Standin {
    pub fn new() -> Standin {
        let mut rnd = [0u8; 8];
        getrandom::getrandom(&mut rnd).unwrap();
        let hex: String = rnd.iter().map(|b| format!("{b:02x}")).collect();
        let root = std::env::temp_dir().join(format!("shirabe-question-test-{hex}"));
        let data = root.join("koto");
        let bin = root.join("bin");
        std::fs::create_dir_all(&data).unwrap();
        std::fs::create_dir_all(&bin).unwrap();
        // The account's home for these commands, so none reads the real one.
        std::fs::create_dir_all(root.join("account")).unwrap();
        std::os::unix::fs::symlink(fixture("koto-standin.sh"), bin.join("koto")).unwrap();
        Standin { root, data, bin }
    }

    /// `shirabe question <args>` with the stand-in first on PATH and the
    /// run-mode, dispatch-mode and harness variables cleared. niwa sets
    /// `NIWA_DISPATCH_MODE` in every session it dispatches, so a test run
    /// from one would otherwise read the mark it was dispatched with.
    pub fn cmd(&self, args: &[&str]) -> Command {
        let mut c = Command::cargo_bin("shirabe").expect("binary `shirabe` builds");
        let path = format!(
            "{}:{}",
            self.bin.display(),
            std::env::var("PATH").unwrap_or_default()
        );
        c.env("PATH", path)
            .env("KOTO_STANDIN", &self.data)
            .env("XDG_STATE_HOME", self.root.join("state"))
            .env("KOTO_TEST_ACCOUNT_HOME", self.root.join("account"))
            .env_remove("KOTO_RUN_MODE")
            .env_remove("CLAUDE_CODE_SESSION_ATTENDED")
            .env_remove("NIWA_DISPATCH_MODE")
            .env_remove("CLAUDE_CONFIG_DIR")
            .env_remove("CLAUDE_CODE_SESSION_ID")
            .env_remove("SHIRABE_QUESTION_HOST")
            .env_remove("KOTO_ANCHOR")
            .env_remove("KOTO_SESSION_BACKEND")
            .env_remove("NIWA_SESSION_STATE_DIR")
            .env_remove("SHIRABE_KOTO_READ_TIMEOUT")
            .env_remove("SHIRABE_KOTO_CALL_TIMEOUT")
            .arg("question")
            .args(args);
        c
    }

    /// Harness session `sid`'s record, where `answer` reads it: the owner
    /// typed, was asked in call `toolu_1` and picked, all in its latest turn.
    /// Fewer fields than the harness writes, and no question text.
    pub fn picked_in(&self, sid: &str) {
        self.replied_in(
            sid,
            &[],
            serde_json::json!({"questions": [], "answers": {}}),
        );
    }

    /// The same record, of a prompt that put `questions` (their texts) to the
    /// person, with `result` as what the question tool returned.
    pub fn replied_in(&self, sid: &str, questions: &[&str], result: Value) {
        let asked: Vec<Value> = questions
            .iter()
            .map(|q| serde_json::json!({"question": q}))
            .collect();
        let rows = [
            serde_json::json!({"type": "user", "isSidechain": false, "uuid": "m1",
                "promptId": "P1", "turnPromptId": "P1", "turnPosition": {"promptIndex": 1, "turnIndex": 1},
                "turnOrigin": "human", "origin": {"kind": "human"}, "promptSource": "typed",
                "message": {"role": "user", "content": "what is pending?"}}),
            serde_json::json!({"type": "assistant", "isSidechain": false, "uuid": "m2",
                "message": {"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_1",
                    "name": "AskUserQuestion", "input": {"questions": asked}}]}}),
            serde_json::json!({"type": "user", "isSidechain": false, "uuid": "m3",
                "promptId": "P1", "toolUseResult": result,
                "message": {"role": "user", "content": [{"type": "tool_result",
                    "tool_use_id": "toolu_1", "content": "answered"}]}}),
        ];
        let text: String = rows.iter().map(|r| format!("{r}\n")).collect();
        let dir = self.root.join("account/.claude/projects/p");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join(format!("{sid}.jsonl")), text).unwrap();
    }

    /// A `PATH` holding no koto at all.
    pub fn cmd_without_koto(&self, args: &[&str]) -> Command {
        let empty = self.root.join("empty-bin");
        std::fs::create_dir_all(&empty).unwrap();
        let mut c = Command::cargo_bin("shirabe").unwrap();
        c.env("PATH", &empty)
            .env("XDG_STATE_HOME", self.root.join("state"))
            .env("KOTO_TEST_ACCOUNT_HOME", self.root.join("account"))
            .env_remove("KOTO_RUN_MODE")
            .env_remove("CLAUDE_CODE_SESSION_ATTENDED")
            .env_remove("NIWA_DISPATCH_MODE")
            .env_remove("CLAUDE_CONFIG_DIR")
            .arg("question")
            .args(args);
        c
    }

    pub fn write(&self, rel: &str, bytes: impl AsRef<[u8]>) {
        let p = self.data.join(rel);
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        std::fs::write(p, bytes).unwrap();
    }

    pub fn file(&self, name: &str, bytes: impl AsRef<[u8]>) -> String {
        let p = self.root.join(name);
        std::fs::write(&p, bytes).unwrap();
        p.to_string_lossy().into_owned()
    }

    pub fn log(&self) -> Vec<String> {
        std::fs::read_to_string(self.data.join("log"))
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    /// Every koto call exactly as shirabe gave it, before the stand-in
    /// reorders it.
    pub fn rawlog(&self) -> Vec<String> {
        std::fs::read_to_string(self.data.join("rawlog"))
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    /// Every koto call behind the store it was told to use, `configured` when
    /// it was told none.
    pub fn stores(&self) -> Vec<String> {
        std::fs::read_to_string(self.data.join("storelog"))
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    /// Calls other than reads: what would change koto's store.
    pub fn writes(&self) -> Vec<String> {
        self.log()
            .into_iter()
            .filter(|l| {
                l.starts_with("decisions record")
                    || l.starts_with("decisions content write")
                    || l.starts_with("decisions answer")
                    || l.starts_with("decisions readdress")
                    || l.starts_with("decisions settle-on-intent")
                    || l.starts_with("session anchor")
                    || l.starts_with("session cleanup")
                    || l.starts_with("next")
            })
            .collect()
    }

    /// Report a koto that gives the combined read (`decisions open --person
    /// --at --format v1`), the version `pending` and `render --person owner`
    /// need.
    pub fn fleet_koto(&self) {
        self.write("version", FLEET_KOTO);
    }

    /// Serve the combined read: `items` and `unread` for `position`, or for
    /// every position when it is None.
    pub fn fleet(&self, position: Option<&str>, items: &[Value], unread: &[Value]) {
        let body = serde_json::json!({"v": 1, "items": items, "unread": unread}).to_string();
        match position {
            Some(p) => self.write(&format!("open-fleet/{p}"), body),
            None => self.write("open-fleet.json", body),
        }
    }

    /// Serve a stored question: its history (raiser, id, packet) and content.
    pub fn serve(&self, session: &str, id: &str, stored: &[u8], extra_history: &str) -> String {
        let identity = format!("sid-{session}/{id}");
        let key = identity.replace('/', "_");
        self.write(&format!("content/{key}"), stored);
        self.write(
            &format!("history/{key}"),
            format!(
                "{{\"v\":1,\"identity\":\"{identity}\",\"raiser\":{{\"name\":\"{session}\",\"id\":\"sid-{session}\"}},\"question\":{{\"id\":\"{id}\",\"packet\":\"{}\",\"content_stored\":true}},\"open\":true,\"answer\":null,\"entries\":[]{extra_history}}}",
                packet(stored)
            ),
        );
        identity
    }
}

impl Drop for Standin {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.root);
    }
}

/// How a test makes a question's stored content incomplete.
#[derive(Clone, Copy, Debug)]
pub enum Broken {
    /// koto prints bytes that don't hash to the packet, as an earlier koto
    /// does, and shirabe finds it itself.
    FoundHere,
    /// koto refuses to print them.
    Refused,
}

impl Standin {
    /// Make the stored content of `identity`, served already, incomplete.
    /// Lines `fail` holds are kept.
    pub fn break_content(&self, identity: &str, how: Broken) {
        let key = identity.replace('/', "_");
        match how {
            Broken::FoundHere => {
                let path = self.data.join("content").join(&key);
                let mut bytes = std::fs::read(&path).unwrap();
                bytes.push(b' ');
                std::fs::write(path, bytes).unwrap();
            }
            Broken::Refused => {
                let mut fail = std::fs::read_to_string(self.data.join("fail")).unwrap_or_default();
                fail.push_str(&format!("decisions content read {identity}|invalid_decision|koto will not print it|identity|content_mismatch\n"));
                self.write("fail", fail);
            }
        }
    }
}

impl Standin {
    /// Refuse the first `times` content reads of `identity` as not found, or
    /// every one when `times` is None. Lines `not-found` holds are kept.
    pub fn content_not_found(&self, identity: &str, times: Option<u32>) {
        let mut lines = std::fs::read_to_string(self.data.join("not-found")).unwrap_or_default();
        let times = times.map_or(String::new(), |n| format!("|{n}"));
        lines.push_str(&format!("decisions content read {identity}{times}\n"));
        self.write("not-found", lines);
    }

    /// How many times the stored content of `identity` was read.
    pub fn content_reads(&self, identity: &str) -> usize {
        let read = format!("decisions content read {identity}");
        self.log().iter().filter(|l| l.starts_with(&read)).count()
    }
}

/// The koto version the stand-in reports for a listing test: shirabe's koto
/// minimum, which every combined read the listings make needs.
pub const FLEET_KOTO: &str = "0.65.0";

/// One item of the combined read: `identity` raised by `raised_by` on
/// `machine`, waiting on `waiting_on`, open, its raiser running.
pub fn item(identity: &str, raised_by: &str, machine: &str, waiting_on: &str) -> Value {
    serde_json::json!({
        "identity": identity,
        "question": "Which store?",
        "raised_by": raised_by,
        "machine": machine,
        "age_seconds": 60,
        "waiting_on": waiting_on,
        "kind": "open",
        "raiser_ended": false,
        "key": null,
        "links": [],
        "anomalies": [],
        "unverified_answers": []
    })
}

pub fn packet(bytes: &[u8]) -> String {
    let d = Sha256::digest(bytes);
    let hex: String = d.iter().map(|b| format!("{b:02x}")).collect();
    format!("sha256:{hex}")
}

pub fn header(identity: &str) -> String {
    let d = Sha256::digest(identity.as_bytes());
    let hex: String = d.iter().map(|b| format!("{b:02x}")).collect();
    format!("#{}", &hex[..11])
}

pub fn json(out: &[u8]) -> Value {
    serde_json::from_slice(out)
        .unwrap_or_else(|e| panic!("not JSON ({e}): {}", String::from_utf8_lossy(out)))
}

/// An undecided attempt `000000000001` in `session`, as `koto decisions
/// attempts` lists it.
pub fn undecided_attempt(s: &Standin, session: &str) {
    s.write(
        &format!("attempts/{session}"),
        format!("{{\"v\":1,\"in\":\"{session}\",\"attempts\":[{{\"id\":\"000000000001\",\"session\":\"{session}\",\"result\":\"undecided\",\"what\":\"cache store\"}},{{\"id\":\"000000000002\",\"session\":\"{session}\",\"result\":\"decided\",\"what\":\"queue\"}}],\"unreadable\":[]}}"),
    );
    // The stand-in numbers its records from the counter: keep the attempt ids
    // free.
    s.write("counter", "2");
}

/// The stored form `raise` writes for `v` (a decision question or a need),
/// from a raise against a fresh stand-in.
pub fn stored_of(v: &Value) -> Vec<u8> {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let path = s.file("content.json", serde_json::to_vec(v).unwrap());
    let mut args = vec!["raise", "--in", "solo", "--content", path.as_str()];
    if v.get("options").is_some() && v.get("need").is_none() {
        args.extend(["--attempt", "000000000001"]);
    }
    let out = s.cmd(&args).assert().success().get_output().clone();
    let key = json(&out.stdout)["identity"]
        .as_str()
        .unwrap()
        .replace('/', "_");
    std::fs::read(s.data.join("content").join(key)).unwrap()
}

/// good.json as a JSON value, for tests that change one part.
pub fn good() -> Value {
    serde_json::from_slice(&std::fs::read(fixture("good.json")).unwrap()).unwrap()
}

/// `v` with no option saying what happens next, as every question was given
/// before options took a `next`.
pub fn no_next(mut v: Value) -> Value {
    for o in v["options"].as_array_mut().unwrap() {
        o.as_object_mut().unwrap().remove("next");
    }
    v
}

/// The options of `v` as they are stored: what happens next at the end of
/// each reason, on a line of its own.
pub fn stored_options(v: &Value) -> Value {
    let mut options = v["options"].clone();
    for o in options.as_array_mut().unwrap() {
        let next = o.as_object_mut().unwrap().remove("next").unwrap();
        o["reason"] = json!(format!(
            "{} \nWhat happens next: {}",
            o["reason"].as_str().unwrap(),
            next.as_str().unwrap()
        ));
    }
    options
}

/// The stored form of `v` when its options take no `next`: raised to another
/// session, which may be asked without one.
pub fn stored_without_next(v: &Value) -> Vec<u8> {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let path = s.file(
        "content.json",
        serde_json::to_vec(&no_next(v.clone())).unwrap(),
    );
    let args = [
        "raise",
        "--in",
        "solo",
        "--content",
        path.as_str(),
        "--to",
        "session:lead",
        "--attempt",
        "000000000001",
    ];
    let out = s.cmd(&args).assert().success().get_output().clone();
    let key = json(&out.stdout)["identity"]
        .as_str()
        .unwrap()
        .replace('/', "_");
    std::fs::read(s.data.join("content").join(key)).unwrap()
}

/// The keys that say what a question asks for, each as its stored form has
/// it, in the stored order.
pub const DECLARED_KEYS: [(&str, &str); 4] = [
    ("asks", r#""merge""#),
    (
        "matter",
        r#"{"kind":"denied-step","states":"The *host* refused the merge.","refusal":"merge denied: *owner* only"}"#,
    ),
    ("checks", r#""read""#),
    ("unit", r#""cache-store""#),
];

/// Stored content with `keys` written after every key it has. `raise` takes
/// none of them yet, so the bytes are made by hand.
pub fn stored_with(stored: &[u8], keys: &[(&str, &str)]) -> Vec<u8> {
    let mut out = stored.to_vec();
    assert_eq!(out.pop(), Some(b'}'));
    for (k, v) in keys {
        out.extend_from_slice(format!(",\"{k}\":{v}").as_bytes());
    }
    out.push(b'}');
    out
}

impl Standin {
    /// Give a question whose history is served already the stored content
    /// `stored`, and its packet.
    pub fn attach_content(&self, identity: &str, stored: &[u8]) {
        let key = identity.replace('/', "_");
        self.write(&format!("content/{key}"), stored);
        let path = self.data.join("history").join(&key);
        let mut h: Value = serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
        h["question"]["packet"] = Value::String(packet(stored));
        h["question"]["content_stored"] = Value::Bool(true);
        self.write(&format!("history/{key}"), h.to_string());
    }
}

/// A command, and a key this version doesn't know, as a stored form has them
/// after every other key.
pub const LATER_KEYS: [(&str, &str); 2] = [
    ("command", r#""gh pr merge 12 --squash""#),
    ("later", r#"{"a": 1}"#),
];

/// Run `act` on a question with no such key, on the same question with all
/// four and on the same with [`LATER_KEYS`], and require the same exit,
/// output and koto writes of each.
/// `act` serves its question with the stored content it is given.
pub fn same_with_declared_keys(act: impl Fn(&[u8]) -> (std::process::Output, Vec<String>)) {
    let plain = stored_of(&good());
    let (want, want_writes) = act(&plain);
    assert!(want.status.success(), "{want:?}");
    assert!(!want_writes.is_empty(), "nothing was written");
    for keys in [&DECLARED_KEYS[..], &LATER_KEYS[..]] {
        let (got, got_writes) = act(&stored_with(&plain, keys));
        assert_eq!(got.status.code(), want.status.code(), "{got:?}");
        assert_eq!(json(&got.stdout), json(&want.stdout));
        assert_eq!(got_writes, want_writes);
    }
}
