//! `shirabe dashboard --session <name> --public`, Step 2 of the dashboard
//! plan: the classification from the two visibility lists, the public
//! document (withheld values, the dispatcher rule, the free-text check),
//! the byte-identical `unknown_name`, the list defects end to end, the
//! public token and recheck, and the one `redact` call every run makes.
//!
//! Operator-facing criteria run through the binary, whose `HOME` holds the
//! lists under `.config/shirabe`. The redact hooks, the stand-in's
//! between-reads change and the production hook run through the library.
//! Every case works on its own copy of the fixture store with the sessions
//! of `public_fixture` added; see `dashboard_support`.

mod dashboard_support;

use std::collections::BTreeSet;
use std::fs;
use std::os::unix::fs::PermissionsExt;

use serde_json::Value;

use dashboard_support::*;
use shirabe::dashboard::model::Document;
use shirabe::dashboard::redact::{start_capture, take_capture, Capture, RedactionMode};
use shirabe::dashboard::render_human::{render, HumanOptions};
use shirabe::dashboard::schema::{IncompleteReason, Visibility};
use shirabe::dashboard::text::strip;
use shirabe::dashboard::time::Timestamp;
use shirabe::dashboard::visibility::{operator_uid, ListSource};
use shirabe::dashboard::{run_in, Request};

fn fixture() -> Store {
    let s = Store::new(Variant::Local);
    public_fixture(&s);
    s
}

/// `--session <name> --json --public` through the binary.
fn public_json(store: &Store, name: &str) -> Run {
    store.run(&["dashboard", "--session", name, "--json", "--public"])
}

/// `--session <name> --public` through the binary: the human print.
fn public_human(store: &Store, name: &str) -> Run {
    store.run(&["dashboard", "--session", name, "--public"])
}

fn public_req(name: &str) -> Request {
    request_with(name, true, false, true)
}

fn full_req(name: &str) -> Request {
    request_with(name, true, false, false)
}

/// A library run's document and published value.
fn lib(store: &Store, req: &Request) -> Lib {
    store.production_with(req, &mut || {})
}

fn token(doc: &Value) -> String {
    doc["change_token"].as_str().unwrap().to_string()
}

// ---------------------------------------------------------------------------
// The classification
// ---------------------------------------------------------------------------

#[test]
fn the_full_document_classifies_each_session_from_the_lists() {
    let store = fixture();
    for (name, class) in CLASSES {
        let run = store.session(name);
        assert_eq!(run.code, 0, "{name}: {}", run.stderr);
        let doc = run.doc();
        assert_eq!(doc["session"]["visibility"], class, "{name}");
        assert_eq!(doc["visibility"], "full", "{name}");
    }
    // With both files missing, or both empty, nothing is public or private.
    for empty in [false, true] {
        let store = fixture();
        fs::remove_dir_all(store.config_dir()).unwrap();
        if empty {
            store.write_lists("", "");
        }
        for (name, _) in CLASSES {
            let doc = store.session(name).doc();
            assert_eq!(doc["session"]["visibility"], "unknown", "{name} {empty}");
        }
    }
}

#[test]
fn under_public_only_a_public_session_prints_and_the_rest_read_as_a_missing_name() {
    let store = fixture();
    let run = public_json(&store, PUB);
    assert_eq!(run.code, 0, "{}", run.stderr);
    let doc = run.doc();
    assert_eq!(doc["visibility"], "public");
    assert_eq!(doc["session"]["visibility"], "public");
    assert_eq!(doc["session"]["name"], PUB);

    let missing = public_json(&store, MISSING);
    assert_eq!(missing.code, 4);
    let want = mask_key(&missing.text(), "read_at");
    assert_eq!(missing.doc()["visibility"], "public");
    assert!(!missing.text().contains(MISSING));
    let missing_human = public_human(&store, MISSING);
    assert_eq!(missing_human.code, 4);
    assert!(!missing_human.stderr.contains(MISSING));

    let hidden = [
        "execute-private",
        "execute-both",
        "execute-other",
        "execute-plan-only",
        "execute-unparseable",
        "execute-gitlab",
    ];
    for name in hidden {
        let run = public_json(&store, name);
        assert_eq!(run.code, 4, "{name}");
        assert_eq!(mask_key(&run.text(), "read_at"), want, "{name}");
        assert!(!run.text().contains(name), "{name}");
        assert!(!run.stderr.contains(name), "{name}");
        let human = public_human(&store, name);
        assert_eq!(human.code, 4, "{name}");
        assert!(human.stdout.is_empty(), "{name}");
        assert_eq!(human.stderr, missing_human.stderr, "{name}");
        assert!(!human.stderr.contains(name), "{name}");
    }

    // With both lists empty, the public session reads as missing too.
    store.write_lists("", "");
    let run = public_json(&store, PUB);
    assert_eq!(run.code, 4);
    assert_eq!(mask_key(&run.text(), "read_at"), want);
}

#[test]
fn a_full_run_of_a_session_that_isnt_public_still_names_it() {
    let store = fixture();
    let run = store.session("execute-private");
    assert_eq!(run.code, 0);
    assert_eq!(run.doc()["session"]["name"], "execute-private");
}

// ---------------------------------------------------------------------------
// The list files, defective, end to end
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy)]
enum Defect {
    Symlink,
    Directory,
    NotOwned,
    GroupWritable,
    WorldWritable,
    Unreadable,
    TooLarge,
    NotUtf8,
    Malformed(&'static str),
}

const DEFECTS: &[Defect] = &[
    Defect::Symlink,
    Defect::Directory,
    Defect::NotOwned,
    Defect::GroupWritable,
    Defect::WorldWritable,
    Defect::Unreadable,
    Defect::TooLarge,
    Defect::NotUtf8,
    Defect::Malformed("example/tools/x"),
    Defect::Malformed("https://github.com/example/tools"),
    Defect::Malformed("example/*"),
    Defect::Malformed("example/.."),
];

impl Defect {
    /// Whether the file's lines are still read.
    fn lines_read(self) -> bool {
        matches!(
            self,
            Defect::NotOwned | Defect::GroupWritable | Defect::WorldWritable | Defect::Malformed(_)
        )
    }

    /// Write `file` holding `clean`, made defective this way, and return
    /// where the run loads the lists from. A file the operator doesn't own
    /// is simulated by expecting another uid, as the list tests do.
    fn plant(self, store: &Store, file: &str, clean: &str) -> ListSource {
        let dir = store.config_dir();
        let path = dir.join(file);
        let _ = fs::remove_file(&path);
        let write = |bytes: &[u8], mode: u32| {
            fs::write(&path, bytes).unwrap();
            fs::set_permissions(&path, fs::Permissions::from_mode(mode)).unwrap();
        };
        let mut source = store.lists();
        match self {
            Defect::Symlink => {
                let real = dir.join(format!("{file}.real"));
                fs::write(&real, clean).unwrap();
                fs::set_permissions(&real, fs::Permissions::from_mode(0o600)).unwrap();
                std::os::unix::fs::symlink(&real, &path).unwrap();
            }
            Defect::Directory => fs::create_dir(&path).unwrap(),
            Defect::NotOwned => {
                // Another expected uid makes every file not owned, so the
                // other list is left out to keep the case to this file.
                write(clean.as_bytes(), 0o600);
                let _ = fs::remove_file(dir.join(other(file)));
                source.operator = operator_uid().wrapping_add(1);
            }
            Defect::GroupWritable => write(clean.as_bytes(), 0o620),
            Defect::WorldWritable => write(clean.as_bytes(), 0o602),
            Defect::Unreadable => write(clean.as_bytes(), 0o200),
            Defect::TooLarge => {
                let mut bytes = clean.as_bytes().to_vec();
                while bytes.len() <= 1024 * 1024 {
                    bytes.extend_from_slice(b"# padding padding padding padding\n");
                }
                write(&bytes, 0o600);
            }
            Defect::NotUtf8 => {
                let mut bytes = clean.as_bytes().to_vec();
                bytes.extend_from_slice(b"# caf\xe9\n");
                write(&bytes, 0o600);
            }
            Defect::Malformed(line) => write(format!("{clean}{line}\n").as_bytes(), 0o600),
        }
        source
    }
}

fn other(file: &str) -> &'static str {
    if file == "public-repos" {
        "private-repos"
    } else {
        "public-repos"
    }
}

/// Whether this process can read a file whose mode forbids it (root can).
fn modes_bind() -> bool {
    let p = std::env::temp_dir().join(format!("shirabe-modes-{}", std::process::id()));
    fs::write(&p, "x").unwrap();
    fs::set_permissions(&p, fs::Permissions::from_mode(0o200)).unwrap();
    let readable = fs::read(&p).is_ok();
    let _ = fs::remove_file(&p);
    !readable
}

/// Every key path of a JSON value, array positions left out.
fn key_paths(v: &Value, at: &str, out: &mut BTreeSet<String>) {
    match v {
        Value::Object(o) => {
            for (k, x) in o {
                let p = format!("{at}.{k}");
                out.insert(p.clone());
                key_paths(x, &p, out);
            }
        }
        Value::Array(a) => a.iter().for_each(|x| key_paths(x, &format!("{at}[]"), out)),
        _ => {}
    }
}

fn keys_of(v: &Value) -> BTreeSet<String> {
    let mut out = BTreeSet::new();
    key_paths(v, "", &mut out);
    out
}

fn run_with(store: &Store, lists: &ListSource, req: &Request) -> shirabe::dashboard::Outcome {
    run_in(&store.env(), lists, req, &mut || {})
}

#[test]
fn each_list_defect_fails_closed_with_one_stderr_line() {
    let can_unread = modes_bind();
    for file in ["public-repos", "private-repos"] {
        for &defect in DEFECTS {
            if matches!(defect, Defect::Unreadable) && !can_unread {
                continue;
            }
            let label = format!("{file} {defect:?}");
            let store = fixture();
            let clean = if file == "public-repos" {
                STANDARD_PUBLIC
            } else {
                STANDARD_PRIVATE
            };
            let lists = defect.plant(&store, file, clean);

            // Full mode: one diagnostic, and the document's keys and the
            // exit equal the run with the file missing.
            let full = run_with(&store, &lists, &full_req(PUB));
            assert_eq!(full.stderr.len(), 1, "{label}: {:?}", full.stderr);
            let line = &full.stderr[0];
            assert!(line.contains(file), "{label}: {line}");
            if let Defect::Malformed(bad) = defect {
                assert!(line.contains("line 3"), "{label}: {line}");
                assert!(!line.contains(bad), "{label}: {line}");
            }
            assert!(!line.contains(&store.base.display().to_string()), "{label}");
            assert!(!line.contains("example/"), "{label}: {line}");

            let missing = Store::new(Variant::Local);
            public_fixture(&missing);
            fs::remove_file(missing.config_dir().join(file)).unwrap();
            if matches!(defect, Defect::NotOwned) {
                fs::remove_file(missing.config_dir().join(other(file))).unwrap();
            }
            let baseline = run_with(&missing, &missing.lists(), &full_req(PUB));
            assert_eq!(full.exit, baseline.exit, "{label}");
            let doc: Value = serde_json::from_slice(&full.stdout).unwrap();
            let base: Value = serde_json::from_slice(&baseline.stdout).unwrap();
            assert_eq!(keys_of(&doc), keys_of(&base), "{label}");

            // Under --public no session is public: a defective public list
            // counts as empty, a defective private one blocks every row.
            let public = run_with(&store, &lists, &public_req(PUB));
            assert_eq!(public.exit, 4, "{label}");
            assert_eq!(public.stderr.len(), 2, "{label}: {:?}", public.stderr);

            if file == "private-repos" && defect.lines_read() {
                let private = run_with(&store, &lists, &full_req("execute-private"));
                let doc: Value = serde_json::from_slice(&private.stdout).unwrap();
                assert_eq!(doc["session"]["visibility"], "private", "{label}");
            }
        }
    }
}

#[test]
fn comments_blank_lines_whitespace_and_a_relative_xdg_config_home_read_clean() {
    let store = fixture();
    store.write_lists(
        "# public\n\n  example/tools  \n\texample/both\n",
        "# private\n\n  example/internal\t\nexample/both\n",
    );
    let run = store
        .command()
        .env("XDG_CONFIG_HOME", "relative/config")
        .args(["dashboard", "--session", PUB, "--json", "--public"])
        .output()
        .unwrap();
    assert_eq!(run.status.code(), Some(0), "{:?}", run.stderr);
    assert!(
        run.stderr.is_empty(),
        "{}",
        String::from_utf8_lossy(&run.stderr)
    );
}

// ---------------------------------------------------------------------------
// The dispatcher and the withheld values
// ---------------------------------------------------------------------------

#[test]
fn the_dispatcher_shows_only_when_its_holdings_name_only_public_repositories() {
    let store = fixture();
    // The read opens the dispatcher's holdings, never its log.
    let (_, calls) = store.stand_in_with(&public_req(WITHHELD), Timestamp::now(), |_| {});
    let holdings = format!("read {COORD_PRIV}/ctx/record/holdings");
    assert!(calls.contains(&holdings), "{calls:?}");
    assert!(!calls
        .iter()
        .any(|c| c.contains(COORD_PRIV) && c.contains(".state.jsonl")));

    let shown = lib(&store, &public_req(PUB));
    assert_eq!(shown.exit, 0);
    let d = shown.published().fact("dispatcher").unwrap();
    assert_eq!(d.text(), Some(COORD_PUB));

    for name in [
        WITHHELD,
        "execute-by-both",
        "execute-by-empty",
        "execute-by-bad",
    ] {
        let full = lib(&store, &full_req(name));
        let public = lib(&store, &public_req(name));
        assert_eq!(public.exit, 0, "{name}: {:?}", public.stderr);
        let full_d = full.published().fact("dispatcher").unwrap();
        let d = public.published().fact("dispatcher").unwrap();
        assert_eq!(d.text(), Some("withheld"), "{name}");
        assert_eq!(d.recorded_at, full_d.recorded_at, "{name}");
        assert_eq!(d.recorded_at, Timestamp::parse(LINK_AT), "{name}");
        assert_eq!(d.source, full_d.source, "{name}");
        let link = public.published().fact("pull_requests[0].link").unwrap();
        let head = public
            .published()
            .fact("pull_requests[0].verified_head")
            .unwrap();
        assert_eq!(head.text(), Some("withheld"), "{name}");
        assert_eq!(head.recorded_at, link.recorded_at, "{name}");
        assert_eq!(head.source, link.source, "{name}");
        let view = public.published().inspect();
        assert_eq!(view.complete, Some(true), "{name}");
        assert!(view.incomplete_reasons.is_empty(), "{name}");
        assert!(!public.text().contains(COORD_PRIV), "{name}");
    }
    // The holdings that can't be read are unreadable in full mode only.
    let full = lib(&store, &full_req("execute-by-bad"));
    assert_eq!(
        full.published().inspect().incomplete_reasons,
        [IncompleteReason::Unreadable]
    );
}

/// A shown dispatcher's verified heads, each with what a withheld head
/// must not show: `Some(marker)` when the head must read withheld, `None`
/// when it is plain lowercase hex of 7 to 64 characters and stays shown.
fn heads() -> Vec<(String, Option<String>)> {
    let sha = "0123456789abcdef0123456789abcdef01234567";
    vec![
        ("example/hidden".into(), Some("hidden".into())),
        (
            "abc1234 see example/internal".into(),
            Some("internal".into()),
        ),
        (format!("{sha} x"), Some(sha.into())),
        (
            "abc1234\u{1b}]0;internal\u{7}".into(),
            Some("internal".into()),
        ),
        (" ".into(), Some(String::new())),
        ("abc123".into(), Some("abc123".into())),
        ("ABC1234".into(), Some("ABC1234".into())),
        ("a".repeat(65), Some("a".repeat(65))),
        (sha.into(), None),
        ("abc1234".into(), None),
        ("f".repeat(64), None),
    ]
}

/// Under `--public`, a shown dispatcher's verified head shows only when the
/// whole value is plain lowercase hex: anything else the holdings row wrote
/// reads `withheld` with its entry's link time and source, in the document
/// and in the human print, and neither output holds it. Every head is
/// checked in both outputs before the test fails.
#[test]
fn a_shown_dispatchers_head_shows_only_when_it_is_plain_hex() {
    let store = fixture();
    let mut failures = Vec::new();
    for (i, (head, leaks)) in heads().into_iter().enumerate() {
        let coord = format!("coordinate-head{i}-demo-20261101T000000Z");
        let name = format!("execute-head-{i}");
        let pr = tools_pr(300 + i as u32);
        store.add_coordinator(
            &coord,
            &[holding("head", &name, "example/tools", &head, Some(&pr))],
            HOLDINGS_AT,
        );
        store.add_session(&Spec::worker(&name).dispatched_by(&coord, LINK_AT).key(
            "pr_url",
            pr.clone(),
            PR_AT,
        ));
        let json = public_json(&store, &name);
        let human = public_human(&store, &name);
        if json.code != 0 || human.code != 0 {
            failures.push(format!(
                "{head:?}: exit {} and {}: {}{}",
                json.code, human.code, json.stderr, human.stderr
            ));
            continue;
        }
        let doc = json.doc();
        let session = &doc["session"];
        if session["dispatcher"]["value"] != coord.as_str() {
            failures.push(format!("{head:?}: the dispatcher isn't shown"));
        }
        let entry = &session["pull_requests"]["value"][0];
        let got = &entry["verified_head"];
        let human_text = human.text();
        let (json_ok, human_ok) = match &leaks {
            Some(_) => (
                got["value"] == "withheld"
                    && got["recorded_at"] == entry["link"]["recorded_at"]
                    && got["source"] == entry["link"]["source"],
                human_text.contains(&format!("{pr} verified at head withheld (")),
            ),
            None => (
                got["value"] == head.as_str(),
                human_text.contains(&format!("{pr} verified at head {head} (")),
            ),
        };
        let want = if leaks.is_some() { "withheld" } else { "shown" };
        for (output, printed, ok) in [
            ("--public --json", json.text(), json_ok),
            ("--public", human_text.clone(), human_ok),
        ] {
            if let Some(marker) = leaks.as_deref().filter(|m| !m.is_empty()) {
                if printed.contains(marker) {
                    failures.push(format!("{head:?}: {output} holds {marker:?}"));
                }
            }
            if !ok {
                failures.push(format!("{head:?}: {output} doesn't read {want}"));
            }
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

/// A holdings row whose verified head is empty records no head: the entry
/// reads absent, `not recorded`, under `--public` as in full mode, and
/// shows no head value.
#[test]
fn a_shown_dispatchers_empty_head_reads_not_recorded() {
    let store = fixture();
    let coord = "coordinate-headempty-demo-20261101T000000Z";
    let name = "execute-head-empty";
    let pr = tools_pr(399);
    store.add_coordinator(
        coord,
        &[holding("head", name, "example/tools", "", Some(&pr))],
        HOLDINGS_AT,
    );
    store.add_session(&Spec::worker(name).dispatched_by(coord, LINK_AT).key(
        "pr_url",
        pr.clone(),
        PR_AT,
    ));
    let json = public_json(&store, name);
    assert_eq!(json.code, 0, "{}", json.stderr);
    let doc = json.doc();
    assert_eq!(doc["session"]["dispatcher"]["value"], coord);
    let got = &doc["session"]["pull_requests"]["value"][0]["verified_head"];
    assert_eq!(got["value"], Value::Null, "{got}");
    assert_eq!(got["absent"], "not recorded", "{got}");
    let human = public_human(&store, name);
    assert_eq!(human.code, 0, "{}", human.stderr);
    let text = human.text();
    assert!(text.contains(&format!("{pr} not verified (")), "{text}");
}

#[test]
fn a_withheld_dispatchers_verified_head_reads_withheld_and_appears_nowhere() {
    let store = fixture();
    let full = store.session(WITHHELD);
    let head = &full.doc()["session"]["pull_requests"]["value"][0]["verified_head"];
    assert_eq!(head["value"], SECRET_HEAD);

    let json = public_json(&store, WITHHELD);
    assert_eq!(json.code, 0);
    let doc = json.doc();
    let entry = &doc["session"]["pull_requests"]["value"][0];
    assert_eq!(entry["verified_head"]["value"], "withheld");
    assert_eq!(entry["verified_head"]["recorded_at"], PR_AT);
    assert_eq!(entry["verified_head"]["source"], entry["link"]["source"]);
    assert_eq!(doc["session"]["dispatcher"]["value"], "withheld");

    let human = public_human(&store, WITHHELD);
    assert_eq!(human.code, 0);
    let text = human.text();
    for out in [json.text(), text.clone()] {
        assert!(!out.contains(SECRET_HEAD), "{out}");
        assert!(!out.contains(&SECRET_HEAD[..4]), "{out}");
        assert!(!out.contains(COORD_PRIV), "{out}");
    }
    // `withheld` exactly where the document holds it.
    let mut held = Vec::new();
    strings(&doc, &mut held);
    let in_doc = held.iter().filter(|s| *s == "withheld").count();
    assert_eq!(in_doc, 2);
    assert_eq!(text.matches("withheld").count(), in_doc, "{text}");
    assert!(text.contains("\ndispatcher: withheld ("), "{text}");
    assert!(
        text.contains(&format!("{} verified at head withheld (", tools_pr(21))),
        "{text}"
    );
}

#[test]
fn the_public_document_doesnt_move_with_a_withheld_rows_holdings() {
    let store = fixture();
    let base = without_read_at(&public_json(&store, WITHHELD).doc());
    let variants: Vec<(&str, Box<dyn Fn(&Store)>)> = vec![
        (
            "an empty head",
            Box::new(|s: &Store| s.rewrite_holdings(COORD_PRIV, &private_rows(""), HOLDINGS_AT)),
        ),
        (
            "unreadable",
            Box::new(|s: &Store| s.add_coordinator_raw(COORD_PRIV, b"{broken", HOLDINGS_AT)),
        ),
        (
            "a new head",
            Box::new(|s: &Store| {
                s.rewrite_holdings(COORD_PRIV, &private_rows("1234567"), "2026-11-01T09:45:00Z")
            }),
        ),
    ];
    for (label, change) in variants {
        let store = fixture();
        change(&store);
        let doc = public_json(&store, WITHHELD).doc();
        assert_eq!(without_read_at(&doc), base, "{label}");
    }
}

#[test]
fn a_new_head_in_a_withheld_row_moves_neither_the_public_token_nor_the_recheck() {
    let store = fixture();
    let public_before = token(&lib(&store, &public_req(WITHHELD)).doc());
    let full_before = token(&lib(&store, &full_req(WITHHELD)).doc());
    assert_ne!(public_before, full_before);

    let write = |s: &Store| {
        s.rewrite_holdings(COORD_PRIV, &private_rows("7654321"), "2026-11-01T09:46:00Z")
    };

    // --public: the write lands between the read and the recheck.
    let s = fixture();
    let public = s.production_with(&public_req(WITHHELD), &mut || write(&s));
    let doc = public.doc();
    assert_eq!(doc["complete"], true);
    assert_eq!(token(&doc), public_before);
    assert_eq!(token(&lib(&s, &public_req(WITHHELD)).doc()), public_before);

    // full: the same write is a change during the read and a new token.
    let s = fixture();
    let full = s.production_with(&full_req(WITHHELD), &mut || write(&s));
    let doc = full.doc();
    assert_eq!(doc["complete"], false);
    assert_eq!(
        doc["incomplete_reasons"],
        serde_json::json!(["changed during read"])
    );
    assert_ne!(token(&lib(&s, &full_req(WITHHELD)).doc()), full_before);
}

#[test]
fn with_the_dispatcher_public_a_new_head_moves_the_public_token() {
    let store = fixture();
    let before = token(&lib(&store, &public_req(PUB)).doc());
    let full = token(&lib(&store, &full_req(PUB)).doc());
    assert_ne!(before, full, "the full and public tokens differ");
    store.add_coordinator(
        COORD_PUB,
        &[holding(
            "pub",
            PUB,
            "example/tools",
            "fed0002",
            Some(&tools_pr(20)),
        )],
        "2026-11-01T09:50:00Z",
    );
    let after = lib(&store, &public_req(PUB));
    assert_ne!(token(&after.doc()), before);
    assert_eq!(
        after
            .published()
            .fact("pull_requests[0].verified_head")
            .unwrap()
            .text(),
        Some("fed0002")
    );
}

#[test]
fn the_dispatchers_log_moves_no_token_and_no_recheck() {
    let store = fixture();
    let tokens = |s: &Store| {
        (
            token(&lib(s, &full_req(PUB)).doc()),
            token(&lib(s, &public_req(PUB)).doc()),
        )
    };
    let before = tokens(&store);
    append_transition(&store, COORD_PUB, "2026-11-01T10:00:00Z");
    assert_eq!(tokens(&store), before);

    // The stand-in appends to the dispatcher's log between two of the
    // read's own reads: no change during the read in either mode.
    for req in [full_req(PUB), public_req(PUB)] {
        let log = format!("{PUB}/koto-{PUB}.state.jsonl");
        let (run, calls) = store.stand_in_with(&req, Timestamp::now(), |access| {
            access.change_after_read(&log, |root| {
                let path = root.join(COORD_PUB).join(format!("koto-{COORD_PUB}.state.jsonl"));
                let line = event(
                    9,
                    "2026-11-01T10:01:00Z",
                    "transitioned",
                    serde_json::json!({"from": "dispatch", "to": "review", "condition_type": "auto"}),
                );
                append(&path, &format!("{line}\n"));
            });
        });
        assert!(
            calls.iter().any(|c| c.starts_with("change after")),
            "{calls:?}"
        );
        let doc = run.doc();
        assert_eq!(doc["complete"], true, "{req:?}");
        assert_eq!(doc["incomplete_reasons"], serde_json::json!([]), "{req:?}");
    }
}

#[test]
fn the_public_token_moves_with_the_dispatchers_class_and_not_with_unrelated_list_edits() {
    let store = fixture();
    let public = |s: &Store| token(&lib(s, &public_req(WITHHELD)).doc());
    let full = |s: &Store| token(&lib(s, &full_req(PUB)).doc());
    let (public_before, full_before) = (public(&store), full(&store));

    for (label, public_text, private_text, public_moves, full_moves) in [
        (
            "an unrelated public repository",
            "example/tools\nexample/both\nexample/zzz\n",
            STANDARD_PRIVATE,
            false,
            true,
        ),
        (
            "an unrelated private repository",
            STANDARD_PUBLIC,
            "example/internal\nexample/both\nexample/zzz\n",
            false,
            true,
        ),
        (
            "a comment and a blank line",
            "# public\n\nexample/tools\nexample/both\n",
            "example/internal\n# private\nexample/both\n\n",
            false,
            false,
        ),
        (
            "the dispatcher's repository moved to the public list",
            "example/tools\nexample/both\nexample/internal\n",
            "example/both\n",
            true,
            true,
        ),
    ] {
        store.write_lists(public_text, private_text);
        assert_eq!(public(&store) != public_before, public_moves, "{label}");
        assert_eq!(full(&store) != full_before, full_moves, "{label}");
    }
    // Moved, the dispatcher shows.
    let shown = lib(&store, &public_req(WITHHELD));
    assert_eq!(
        shown.published().fact("dispatcher").unwrap().text(),
        Some(COORD_PRIV)
    );
}

// ---------------------------------------------------------------------------
// The free-text check
// ---------------------------------------------------------------------------

fn fullwidth(s: &str) -> String {
    s.chars()
        .map(|c| match c {
            '!'..='~' => char::from_u32(c as u32 + 0xFEE0).unwrap(),
            c => c,
        })
        .collect()
}

#[test]
fn free_text_naming_anything_not_public_reads_withheld_in_both_outputs() {
    let zero_width = COORD_PRIV.replacen("private", "pri\u{200b}vate", 1);
    let cases: Vec<(String, bool)> = vec![
        (format!("fix {COORD_PRIV}"), true),
        (format!("fix {zero_width}"), true),
        (format!("fix {}", fullwidth(COORD_PRIV)), true),
        (format!("fix {}", COORD_PRIV.to_ascii_uppercase()), true),
        ("see example/internal".into(), true),
        ("see example/other#3".into(), true),
        ("the internal tool".into(), true),
        ("see https://gitlab.com/example/tools".into(), true),
        ("see example/tools".into(), false),
    ];
    let store = fixture();
    for (i, (template, withheld)) in cases.iter().enumerate() {
        let name = format!("execute-text-{i}");
        store.add_session(
            &Spec::worker(&name)
                .template(template)
                .plan_doc(if *withheld {
                    "docs/internal/PLAN.md"
                } else {
                    "docs/plans/PLAN-ok.md"
                })
                .dispatched_by(COORD_PRIV, LINK_AT)
                .key("pr_url", tools_pr(40 + i as u32), PR_AT),
        );
        let full = lib(&store, &full_req(&name));
        let public = lib(&store, &public_req(&name));
        assert_eq!(public.exit, 0, "{template}");
        for path in ["template", "documents[0].path"] {
            let f = public.published().fact(path).unwrap();
            let before = full.published().fact(path).unwrap();
            let want = if *withheld {
                "withheld"
            } else {
                before.text().unwrap()
            };
            assert_eq!(f.text(), Some(want), "{template}: {path}");
            assert_eq!(f.recorded_at, before.recorded_at, "{template}: {path}");
            assert_eq!(f.source, before.source, "{template}: {path}");
        }
        let human = store.production_with(&request_with(&name, false, false, true), &mut || {});
        let text = human.text();
        if *withheld {
            assert!(text.contains("\ntemplate: withheld ("), "{text}");
            assert!(text.contains("\n  withheld ("), "{text}");
            assert!(!text.contains("internal"), "{text}");
        } else {
            assert!(
                text.contains(&format!("\ntemplate: {template} (")),
                "{text}"
            );
        }
    }
}

/// Free text holding a `github.com` link, with the name a withheld cell must
/// not show: `Some(name)` when the cell must read withheld, `None` when it
/// names only the public `example/tools` and must stay shown. The private
/// `example/internal` and the unlisted `example/hidden` each sit behind the
/// punctuation that ends a link in prose; the rest point past a public
/// repository into one that isn't public.
fn links_in_text() -> Vec<(String, Option<&'static str>)> {
    let mut cases: Vec<(String, Option<&'static str>)> = Vec::new();
    for p in [",", ";", ":", "!", "?"] {
        for (repo, leaks) in [
            ("internal", Some("internal")),
            ("hidden", Some("hidden")),
            ("tools", None),
        ] {
            cases.push((
                format!("see https://github.com/example/{repo}{p} thanks"),
                leaks,
            ));
        }
    }
    for (shape, leaks) in [
        (
            "https://github.com/example/tools,https://github.com/example/hidden",
            Some("hidden"),
        ),
        (
            "https://github.com/example/tools/../../example/hidden/x",
            Some("hidden"),
        ),
        (
            "https://github.com/example/tools/pull/1?r=example/hidden",
            Some("hidden"),
        ),
        (
            "https://github.com/example/tools/pull/1,example/hidden",
            Some("hidden"),
        ),
        (
            "https://github.com/example/tools/issues/3;example/hidden",
            Some("hidden"),
        ),
        ("https://github.com/example/tools/issues/3", None),
        ("https://github.com/example/tools/issues/3, thanks", None),
        ("https://github.com/example/tools/pull/1/files", None),
        (
            "https://github.com/example/tools/pull/1#issuecomment-9",
            None,
        ),
    ] {
        cases.push((shape.to_string(), leaks));
    }
    for shape in [
        "see https://github.com/example/REPO.",
        "(see https://github.com/example/REPO)",
        "https://github.com/example/REPO/",
        "[x](https://github.com/example/REPO)",
        "https://github.com/example/REPO/tree/main",
        "https://github.com/example/REPO/issues/3",
    ] {
        cases.push((shape.replace("REPO", "internal"), Some("internal")));
        cases.push((shape.replace("REPO", "hidden"), Some("hidden")));
        cases.push((shape.replace("REPO", "tools"), None));
    }
    cases
}

/// A public session's free text that holds a `github.com` link reads
/// withheld under `--public`, in the document and in the human print,
/// unless the link reads as the public repository and nothing past it can
/// lead anywhere else. Ordinary punctuation after a public link leaves the
/// cell shown. Every shape is checked in both outputs before the test
/// fails, so a failure lists each one that leaks.
#[test]
fn free_text_with_a_github_link_it_cant_read_reads_withheld_in_both_outputs() {
    let store = fixture();
    let mut failures = Vec::new();
    for (i, (text, leaks)) in links_in_text().into_iter().enumerate() {
        let name = format!("execute-prose-{i}");
        store.add_session(&Spec::worker(&name).template(&text).plan_doc(&text).key(
            "pr_url",
            tools_pr(100 + i as u32),
            PR_AT,
        ));
        let json = public_json(&store, &name);
        let human = public_human(&store, &name);
        if json.code != 0 || human.code != 0 {
            failures.push(format!(
                "{text:?}: exit {} and {}: {}{}",
                json.code, human.code, json.stderr, human.stderr
            ));
            continue;
        }
        let doc = json.doc();
        let session = &doc["session"];
        let cells = [
            session["template"]["value"].as_str().unwrap_or(""),
            session["documents"]["value"][0]["path"]["value"]
                .as_str()
                .unwrap_or(""),
        ];
        let human_text = human.text();
        let (json_ok, human_ok) = match leaks {
            Some(_) => (
                cells.iter().all(|c| *c == "withheld"),
                human_text.contains("\ntemplate: withheld (")
                    && human_text.contains("\n  withheld ("),
            ),
            None => (
                cells.iter().all(|c| *c == text),
                human_text.contains(&format!("\ntemplate: {text} ("))
                    && human_text.contains(&format!("\n  {text} (")),
            ),
        };
        let want = if leaks.is_some() { "withheld" } else { "shown" };
        for (output, printed, ok) in [
            ("--public --json", json.text(), json_ok),
            ("--public", human_text.clone(), human_ok),
        ] {
            if let Some(repo) = leaks {
                if printed.contains(repo) {
                    failures.push(format!("{text:?}: {output} names {repo}"));
                }
            }
            if !ok {
                failures.push(format!("{text:?}: {output} doesn't read {want}"));
            }
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

/// Free text holding a control or escape character, and whether the cell
/// stays shown under `--public`. The human print strips a sequence, but
/// `--json` prints the value as written, payload included, so any control
/// character withholds the cell, whatever its payload names, a tab
/// included. A plain ASCII cell stays shown.
fn controls_in_text() -> Vec<(String, bool)> {
    let osc8 = |repo: &str, end: &str| {
        format!("see \u{1b}]8;;https://github.com/example/{repo}{end}x\u{1b}]8;;{end} now")
    };
    vec![
        (osc8("hidden", "\u{7}"), false),
        (osc8("hidden", "\u{1b}\\"), false),
        ("see \u{1b}Pinternal\u{1b}\\ now".to_string(), false),
        ("see \u{1b}]0;internal\u{7} now".to_string(), false),
        (
            "see \u{9d}8;;https://github.com/example/hidden\u{9c}x now".to_string(),
            false,
        ),
        ("a\u{1b}[31mb".to_string(), false),
        ("a\u{1b}b".to_string(), false),
        ("a\nb".to_string(), false),
        (osc8("tools", "\u{7}"), false),
        ("a\tb".to_string(), false),
        ("a b".to_string(), true),
    ]
}

/// A public session's free text that holds a control or escape character
/// reads withheld under `--public`, in the document and in the human
/// print, and neither output names what an escape sequence's payload
/// names. A tab reads withheld too, since a public cell shows only
/// printable ASCII; a plain ASCII cell stays shown.
#[test]
fn free_text_holding_a_control_character_reads_withheld_in_both_outputs() {
    let store = fixture();
    let mut failures = Vec::new();
    for (i, (text, stays_shown)) in controls_in_text().into_iter().enumerate() {
        let name = format!("execute-escape-{i}");
        store.add_session(&Spec::worker(&name).template(&text).plan_doc(&text).key(
            "pr_url",
            tools_pr(200 + i as u32),
            PR_AT,
        ));
        let json = public_json(&store, &name);
        let human = public_human(&store, &name);
        if json.code != 0 || human.code != 0 {
            failures.push(format!(
                "{text:?}: exit {} and {}: {}{}",
                json.code, human.code, json.stderr, human.stderr
            ));
            continue;
        }
        let doc = json.doc();
        let session = &doc["session"];
        let cells = [
            session["template"]["value"].as_str().unwrap_or(""),
            session["documents"]["value"][0]["path"]["value"]
                .as_str()
                .unwrap_or(""),
        ];
        let human_text = human.text();
        let shown = strip(&text);
        let (json_ok, human_ok) = if stays_shown {
            (
                cells.iter().all(|c| *c == text),
                human_text.contains(&format!("\ntemplate: {shown} ("))
                    && human_text.contains(&format!("\n  {shown} (")),
            )
        } else {
            (
                cells.iter().all(|c| *c == "withheld"),
                human_text.contains("\ntemplate: withheld (")
                    && human_text.contains("\n  withheld ("),
            )
        };
        let want = if stays_shown { "shown" } else { "withheld" };
        for (output, printed, ok) in [
            ("--public --json", json.text(), json_ok),
            ("--public", human_text.clone(), human_ok),
        ] {
            for repo in ["hidden", "internal"] {
                if printed.contains(repo) {
                    failures.push(format!("{text:?}: {output} names {repo}"));
                }
            }
            if !ok {
                failures.push(format!("{text:?}: {output} doesn't read {want}"));
            }
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

/// `text` spelled in Unicode tag characters (U+E0020 to U+E007F), which
/// render as nothing.
fn in_tags(text: &str) -> String {
    text.chars()
        .map(|c| char::from_u32(0xE0000 + c as u32).unwrap())
        .collect()
}

/// Free text holding a Unicode format character or a line or paragraph
/// separator, and whether the cell stays shown under `--public`. Tag
/// characters can spell a whole name invisibly; the ASCII scan never reads
/// them and `--json` prints them.
fn format_characters_in_text() -> Vec<(String, bool)> {
    vec![
        (format!("example/{}", in_tags("hidden")), false),
        ("example/hid\u{ad}den".to_string(), false),
        ("example/hid\u{200d}den".to_string(), false),
        ("see \u{202e}nedd ih/elpmaxe".to_string(), false),
        ("line one\u{2028}line two".to_string(), false),
        ("line one\u{2029}line two".to_string(), false),
        ("see \u{feff}example/tools".to_string(), false),
        ("see example/tools".to_string(), true),
    ]
}

/// A public session's free text that holds a format character, or a line
/// or paragraph separator, reads withheld under `--public`, in the document
/// and in the human print, and neither output shows `hidden`. A plain
/// public cell stays shown. Every case is checked in both outputs before
/// the test fails.
#[test]
fn free_text_holding_a_format_character_reads_withheld_in_both_outputs() {
    let store = fixture();
    let mut failures = Vec::new();
    for (i, (text, stays_shown)) in format_characters_in_text().into_iter().enumerate() {
        let name = format!("execute-format-{i}");
        store.add_session(&Spec::worker(&name).template(&text).plan_doc(&text).key(
            "pr_url",
            tools_pr(400 + i as u32),
            PR_AT,
        ));
        let json = public_json(&store, &name);
        let human = public_human(&store, &name);
        if json.code != 0 || human.code != 0 {
            failures.push(format!(
                "{text:?}: exit {} and {}: {}{}",
                json.code, human.code, json.stderr, human.stderr
            ));
            continue;
        }
        let doc = json.doc();
        let session = &doc["session"];
        let cells = [
            session["template"]["value"].as_str().unwrap_or(""),
            session["documents"]["value"][0]["path"]["value"]
                .as_str()
                .unwrap_or(""),
        ];
        let human_text = human.text();
        let shown = strip(&text);
        let (json_ok, human_ok) = if stays_shown {
            (
                cells.iter().all(|c| *c == text),
                human_text.contains(&format!("\ntemplate: {shown} ("))
                    && human_text.contains(&format!("\n  {shown} (")),
            )
        } else {
            (
                cells.iter().all(|c| *c == "withheld"),
                human_text.contains("\ntemplate: withheld (")
                    && human_text.contains("\n  withheld ("),
            )
        };
        let want = if stays_shown { "shown" } else { "withheld" };
        let tagged = in_tags("hidden");
        for (output, printed, ok) in [
            ("--public --json", json.text(), json_ok),
            ("--public", human_text.clone(), human_ok),
        ] {
            for name in ["hidden", tagged.as_str()] {
                if printed.contains(name) {
                    failures.push(format!("{text:?}: {output} shows {name:?}"));
                }
            }
            if !ok {
                failures.push(format!("{text:?}: {output} doesn't read {want}"));
            }
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

/// Characters that render as nothing but aren't format characters: a
/// variation selector, a supplementary variation selector, the combining
/// grapheme joiner, the Hangul fillers, a Khmer inherent vowel, a Mongolian
/// variation selector, and the braille blank.
const INVISIBLE: [char; 9] = [
    '\u{fe0f}',
    '\u{e0100}',
    '\u{34f}',
    '\u{115f}',
    '\u{3164}',
    '\u{ffa0}',
    '\u{17b4}',
    '\u{180b}',
    '\u{2800}',
];

/// `name` with `c` inserted after its third character.
fn split_by(name: &str, c: char) -> String {
    let (head, tail) = name.split_at(3);
    format!("{head}{c}{tail}")
}

/// One free-text case: the cell's text, the name it spells as written, the
/// plain name that spelling renders as, and whether the cell stays shown
/// under `--public`.
struct Spelled {
    text: String,
    as_written: String,
    plain: &'static str,
    stays_shown: bool,
}

/// Free text naming the unlisted `example/hidden` or the private bare name
/// `internal` with an invisible character inside the name, or with a
/// Cyrillic letter standing in for a Latin one, and whether the cell stays
/// shown under `--public`. The match reads the name split or misspelled,
/// while the name renders whole. Plain ASCII public cells stay shown.
fn invisible_characters_in_text() -> Vec<Spelled> {
    let withheld = |text: String, as_written: String, plain| Spelled {
        text,
        as_written,
        plain,
        stays_shown: false,
    };
    let mut cases = Vec::new();
    for c in INVISIBLE {
        let hidden = split_by("hidden", c);
        cases.push(withheld(format!("example/{hidden}"), hidden, "hidden"));
        let internal = split_by("internal", c);
        cases.push(withheld(format!("see {internal}"), internal, "internal"));
    }
    // Cyrillic U+0435 for `e` and U+0430 for `a`.
    for (text, as_written, plain) in [
        ("example/hidd\u{435}n", "hidd\u{435}n", "hidden"),
        ("see int\u{435}rnal", "int\u{435}rnal", "internal"),
        ("see intern\u{430}l", "intern\u{430}l", "internal"),
    ] {
        cases.push(withheld(text.to_string(), as_written.to_string(), plain));
    }
    for text in [
        "see example/tools",
        "work-on step 2 of 5: see example/tools#12",
    ] {
        cases.push(Spelled {
            text: text.to_string(),
            as_written: "hidden".to_string(),
            plain: "internal",
            stays_shown: true,
        });
    }
    cases
}

/// A public session's free text that names something not public with an
/// invisible character inside the name, or a homoglyph in place of one of
/// its letters, reads withheld under `--public`, in the document and in the
/// human print, and neither output holds the name, plain or as written.
/// Every case is checked in both outputs before the test fails.
#[test]
fn free_text_holding_an_invisible_character_reads_withheld_in_both_outputs() {
    let store = fixture();
    let mut failures = Vec::new();
    for (i, case) in invisible_characters_in_text().into_iter().enumerate() {
        let Spelled {
            text,
            as_written,
            plain,
            stays_shown,
        } = case;
        let session = format!("execute-invisible-{i}");
        store.add_session(&Spec::worker(&session).template(&text).plan_doc(&text).key(
            "pr_url",
            tools_pr(500 + i as u32),
            PR_AT,
        ));
        let json = public_json(&store, &session);
        let human = public_human(&store, &session);
        if json.code != 0 || human.code != 0 {
            failures.push(format!(
                "{text:?}: exit {} and {}: {}{}",
                json.code, human.code, json.stderr, human.stderr
            ));
            continue;
        }
        let doc = json.doc();
        let cells = [
            doc["session"]["template"]["value"].as_str().unwrap_or(""),
            doc["session"]["documents"]["value"][0]["path"]["value"]
                .as_str()
                .unwrap_or(""),
        ];
        let human_text = human.text();
        let shown = strip(&text);
        let (json_ok, human_ok) = if stays_shown {
            (
                cells.iter().all(|c| *c == text),
                human_text.contains(&format!("\ntemplate: {shown} ("))
                    && human_text.contains(&format!("\n  {shown} (")),
            )
        } else {
            (
                cells.iter().all(|c| *c == "withheld"),
                human_text.contains("\ntemplate: withheld (")
                    && human_text.contains("\n  withheld ("),
            )
        };
        let want = if stays_shown { "shown" } else { "withheld" };
        for (output, printed, ok) in [
            ("--public --json", json.text(), json_ok),
            ("--public", human_text.clone(), human_ok),
        ] {
            for spelled in [plain, as_written.as_str()] {
                if printed.contains(spelled) {
                    failures.push(format!("{text:?}: {output} shows {spelled:?}"));
                }
            }
            if !ok {
                failures.push(format!("{text:?}: {output} doesn't read {want}"));
            }
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

/// Free text naming `name` wrapped in punctuation that reads as markup or as
/// the end of a sentence, never as part of the name: markdown emphasis,
/// strikethrough, a leading or trailing hyphen, a suffix after an
/// underscore, a full stop.
fn wrapped(name: &str) -> [String; 7] {
    [
        format!("see _{name}_"),
        format!("see {name}-"),
        format!("see -{name}"),
        format!("see ~{name}~"),
        format!("see __{name}__"),
        format!("see {name}_notes"),
        format!("see {name}."),
    ]
}

/// A public session's template naming the private bare name `internal`, or
/// the withheld dispatcher's session name, wrapped in `_`, `-`, `~` or `.`,
/// reads withheld under `--public`, in the document and in the human print,
/// and neither output holds the name. A plain public cell stays shown.
/// Every case is checked in both outputs before the test fails.
#[test]
fn free_text_naming_a_name_wrapped_in_punctuation_reads_withheld_in_both_outputs() {
    let mut cases: Vec<(String, &str, bool)> = Vec::new();
    for name in ["internal", COORD_PRIV] {
        for text in wrapped(name) {
            cases.push((text, name, false));
        }
    }
    cases.push(("see example/tools".to_string(), "internal", true));
    cases.push(("see internally".to_string(), "internal", true));
    assert_template_cases(cases);
}

/// A public session's template naming the private bare name `internal`, or
/// the withheld dispatcher's session name, next to a digit or joined into a
/// camelCase word reads withheld under `--public`, in the document and in
/// the human print, and neither output holds the name in any case. A word
/// that only starts with the name stays shown.
#[test]
fn free_text_naming_a_name_next_to_a_digit_or_a_case_change_reads_withheld_in_both_outputs() {
    let mut cases: Vec<(String, &str, bool)> = Vec::new();
    for text in [
        "see internal2",
        "see 2internal",
        "see myInternal",
        "see internalNotes",
        "see MyINTERNALPlan",
    ] {
        cases.push((text.to_string(), "internal", false));
    }
    for text in [
        format!("see {COORD_PRIV}2"),
        format!("see {COORD_PRIV}Notes"),
    ] {
        cases.push((text, COORD_PRIV, false));
    }
    for text in [
        "see example/tools",
        "see internally",
        "see internals",
        "see INTERNALS",
    ] {
        cases.push((text.to_string(), "internal", true));
    }
    assert_template_cases(cases);
}

/// Each `(template, name, stays_shown)` case as a public session's template
/// under `--public`, in the document and in the human print: a shown case
/// reads exactly as written, and a withheld one reads `withheld` and holds
/// `name` in neither output, whatever its case. Every case is checked in
/// both outputs before the test fails.
fn assert_template_cases(cases: Vec<(String, &str, bool)>) {
    let store = fixture();
    let mut failures = Vec::new();
    for (i, (text, name, stays_shown)) in cases.into_iter().enumerate() {
        let session = format!("execute-wrapped-{i}");
        store.add_session(
            &Spec::worker(&session)
                .template(&text)
                .dispatched_by(COORD_PRIV, LINK_AT)
                .key("pr_url", tools_pr(600 + i as u32), PR_AT),
        );
        let json = public_json(&store, &session);
        let human = public_human(&store, &session);
        if json.code != 0 || human.code != 0 {
            failures.push(format!(
                "{text:?}: exit {} and {}: {}{}",
                json.code, human.code, json.stderr, human.stderr
            ));
            continue;
        }
        let doc = json.doc();
        let cell = doc["session"]["template"]["value"].as_str().unwrap_or("");
        let human_text = human.text();
        let (json_ok, human_ok) = if stays_shown {
            (
                cell == text,
                human_text.contains(&format!("\ntemplate: {text} (")),
            )
        } else {
            (
                cell == "withheld",
                human_text.contains("\ntemplate: withheld ("),
            )
        };
        let want = if stays_shown { "shown" } else { "withheld" };
        for (output, printed, ok) in [
            ("--public --json", json.text(), json_ok),
            ("--public", human_text.clone(), human_ok),
        ] {
            if !stays_shown
                && printed
                    .to_ascii_lowercase()
                    .contains(&name.to_ascii_lowercase())
            {
                failures.push(format!("{text:?}: {output} shows {name:?}"));
            }
            if !ok {
                failures.push(format!("{text:?}: {output} doesn't read {want}"));
            }
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

// ---------------------------------------------------------------------------
// A link names a repository only when the whole value is one pull request link
// ---------------------------------------------------------------------------

/// Values that open with a public pull request link and then name the
/// private `example/internal`: on a second line, in trailing text, through a
/// `/../` path, in a query and in a fragment. Each must classify as a link
/// that doesn't parse, never as its first repository.
fn smuggling_links(n: u32) -> [(&'static str, String); 5] {
    let public = tools_pr(n);
    [
        (
            "a second line",
            format!("{public}\nhttps://github.com/example/internal/pull/2"),
        ),
        ("trailing text", format!("{public} and example/internal#2")),
        (
            "a /../ path",
            format!("{public}/../../../../example/internal/pull/2"),
        ),
        ("a query", format!("{public}?from=example/internal")),
        ("a fragment", format!("{public}#example/internal")),
    ]
}

/// A link that doesn't parse leaves its session `unknown`, so `--public`
/// withholds the whole row: the run reads exactly as a name the store
/// doesn't hold, in the document and in the human print, and neither output
/// names the private repository, the session or the link. Every shape is
/// checked in both outputs before the test fails, so a failure lists each
/// one that leaks.
#[test]
fn a_link_with_more_after_its_pull_request_withholds_its_session_in_both_outputs() {
    let store = fixture();
    let missing = public_json(&store, MISSING);
    assert_eq!(missing.code, 4);
    let missing_doc = mask_key(&missing.text(), "read_at");
    let missing_human = public_human(&store, MISSING);
    assert_eq!(missing_human.code, 4);

    let mut failures = Vec::new();
    for (i, (shape, link)) in smuggling_links(60).into_iter().enumerate() {
        let name = format!("execute-link-{i}");
        store.add_session(
            &Spec::worker(&name)
                .key("home_pr", tools_pr(50 + i as u32), "2026-11-01T09:10:00Z")
                .key("pr_url", link.clone(), PR_AT),
        );

        let json = public_json(&store, &name);
        let human = public_human(&store, &name);
        let outputs = [
            (
                "--public --json",
                json.text(),
                json.code,
                json.code == 4 && mask_key(&json.text(), "read_at") == missing_doc,
            ),
            (
                "--public",
                format!("{}{}", human.text(), human.stderr),
                human.code,
                human.code == 4 && human.stdout.is_empty() && human.stderr == missing_human.stderr,
            ),
        ];
        for (output, text, code, withheld) in outputs {
            if text.contains("internal") {
                failures.push(format!("{shape}: {output} names the private repository"));
            }
            if text.contains(&name) || text.contains(&tools_pr(60)) {
                failures.push(format!("{shape}: {output} names the session or its link"));
            }
            if !withheld {
                failures.push(format!("{shape}: {output} isn't withheld (exit {code})"));
            }
        }

        // The full document still carries the value whole, and names the
        // session `unknown`: a value that doesn't parse names a repository
        // on neither list.
        let full = store.session(&name);
        assert_eq!(full.code, 0, "{shape}: {}", full.stderr);
        let doc = full.doc();
        if doc["session"]["visibility"] != "unknown" {
            failures.push(format!(
                "{shape}: the full document classifies it {}",
                doc["session"]["visibility"]
            ));
        }
        let mut held = Vec::new();
        strings(&doc, &mut held);
        assert!(held.contains(&link), "{shape}");
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

/// A dispatcher whose holding links to a pull request and then names the
/// private repository isn't public: under `--public` it reads `withheld` in
/// both outputs, and neither names it.
#[test]
fn a_holding_link_with_more_after_its_pull_request_withholds_the_dispatcher() {
    let store = fixture();
    let mut failures = Vec::new();
    for (i, (shape, link)) in smuggling_links(70).into_iter().enumerate() {
        let coord = format!("coordinate-link{i}-demo-20261101T000000Z");
        let name = format!("execute-held-{i}");
        let mut row = holding("held", &name, "example/tools", "c0ffee1", None);
        row["pull_request"] = Value::String(format!("[#70]({link})"));
        store.add_coordinator(&coord, &[row], HOLDINGS_AT);
        store.add_session(&Spec::worker(&name).dispatched_by(&coord, LINK_AT).key(
            "pr_url",
            tools_pr(80 + i as u32),
            PR_AT,
        ));

        let json = public_json(&store, &name);
        let human = public_human(&store, &name);
        assert_eq!(json.code, 0, "{shape}: {}", json.stderr);
        assert_eq!(human.code, 0, "{shape}: {}", human.stderr);
        let human_text = human.text();
        let outputs = [
            (
                "--public --json",
                json.text(),
                json.doc()["session"]["dispatcher"]["value"] == "withheld",
            ),
            (
                "--public",
                human_text.clone(),
                human_text.contains("\ndispatcher: withheld ("),
            ),
        ];
        for (output, text, withheld) in outputs {
            if text.contains("internal") {
                failures.push(format!("{shape}: {output} names the private repository"));
            }
            if text.contains(&coord) {
                failures.push(format!("{shape}: {output} names the dispatcher"));
            }
            if !withheld {
                failures.push(format!("{shape}: {output} doesn't withhold the dispatcher"));
            }
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

/// The section's strings that aren't free text, by JSON pointer with each
/// array position written `[]`, and why each is exempt. Every other string
/// a public section holds must read `withheld` when the cell names
/// something not public, so a new field that holds text fails the walk
/// below until it's checked or listed here.
const EXEMPT_PATHS: &[(&str, &str)] = &[
    (
        "/session/name",
        "the session's own name, public by its class",
    ),
    ("/session/visibility", "a closed list"),
    ("/session/last_write/value", "a time"),
    ("/session/documents/value/[]/kind/value", "a closed list"),
    ("/session/documents/value/[]/source_key", "a closed list"),
    ("/session/documents/value/[]/relation", "a closed list"),
    (
        "/session/pull_requests/value/[]/source_key",
        "a closed list",
    ),
    (
        "/session/pull_requests/value/[]/link/value",
        "read by the classification: a public section links only public repositories",
    ),
];

/// A fact's keys that aren't free text, wherever the fact sits: a time and
/// three closed lists. `koto_state` and `mark` aren't listed, so text in
/// either fails the walk.
const EXEMPT_FACT_KEYS: &[&str] = &["recorded_at", "source", "absent", "unreadable"];

/// Every string under `v`: its JSON pointer, the pointer with array
/// positions written `[]`, the value, and whether it's a fact's exempt key.
fn walk_strings(v: &Value, at: &str, generic: &str, out: &mut Vec<(String, String, String, bool)>) {
    match v {
        Value::Object(o) => {
            let is_fact = o.contains_key("list_time");
            for (k, x) in o {
                let (p, g) = (format!("{at}/{k}"), format!("{generic}/{k}"));
                if let Value::String(s) = x {
                    let exempt = is_fact && EXEMPT_FACT_KEYS.contains(&k.as_str());
                    out.push((p, g, s.clone(), exempt));
                } else {
                    walk_strings(x, &p, &g, out);
                }
            }
        }
        Value::Array(a) => {
            for (i, x) in a.iter().enumerate() {
                let (p, g) = (format!("{at}/{i}"), format!("{generic}/[]"));
                if let Value::String(s) = x {
                    out.push((p, g, s.clone(), false));
                } else {
                    walk_strings(x, &p, &g, out);
                }
            }
        }
        _ => {}
    }
}

#[test]
fn every_string_in_a_public_section_is_withheld_or_exempt() {
    // A session whose every free-text cell names something a public
    // document withholds: the template a private repository, the state a
    // withheld row's unit, the assistant session id and the dispatcher the
    // withheld dispatcher, the plan path a private repository's bare name,
    // and the verified head a withheld row's file.
    let store = fixture();
    let name = "execute-every-cell";
    store.add_session(
        &Spec::worker(name)
            .template("fix example/internal")
            .state("secret-unit", "2026-11-01T09:05:00Z")
            .plan_doc("docs/internal/PLAN.md")
            .dispatched_by(COORD_PRIV, LINK_AT)
            .key(
                &format!("koto/links/held-by/anchor-{COORD_PRIV}"),
                "{}",
                "2026-11-01T09:00:03Z",
            )
            .key("pr_url", tools_pr(21), PR_AT),
    );
    let full = store.session(name);
    assert_eq!(full.code, 0, "{}", full.stderr);
    let full = full.doc();
    let public = public_json(&store, name);
    assert_eq!(public.code, 0, "{}", public.stderr);
    let doc = public.doc();
    assert_eq!(doc["session"]["visibility"], "public");

    let mut found = Vec::new();
    walk_strings(&doc["session"], "/session", "/session", &mut found);
    let mut checked = BTreeSet::new();
    for (pointer, generic, value, fact_key) in &found {
        if *fact_key || EXEMPT_PATHS.iter().any(|(p, _)| p == generic) {
            continue;
        }
        assert_eq!(value, "withheld", "{pointer} prints as written");
        // The full document holds the value the public one withheld.
        let before = full.pointer(pointer).and_then(Value::as_str);
        assert!(
            before.is_some_and(|b| b != "withheld"),
            "{pointer}: {before:?}"
        );
        checked.insert(generic.as_str());
    }
    // The fixture reaches every free-text cell that holds a value.
    for cell in [
        "/session/template/value",
        "/session/state/value",
        "/session/dispatcher/value",
        "/session/assistant_session_id/value",
        "/session/documents/value/[]/path/value",
        "/session/pull_requests/value/[]/verified_head/value",
    ] {
        assert!(checked.contains(cell), "{cell} not reached: {checked:?}");
    }
}

// ---------------------------------------------------------------------------
// One redact per run, and what it receives and returns
// ---------------------------------------------------------------------------

fn captured(store: &Store, req: &Request) -> (Lib, Capture) {
    start_capture();
    let run = store.production_with(req, &mut || {});
    (run, take_capture())
}

/// A pre-redact document with the fields the classification and the run
/// set taken out.
fn comparable(doc: &Document) -> Value {
    let mut v = serde_json::to_value(doc).unwrap();
    let o = v.as_object_mut().unwrap();
    for k in [
        "read_at",
        "change_token",
        "complete",
        "incomplete_reasons",
        "visibility",
    ] {
        o.remove(k);
    }
    o["session"].as_object_mut().unwrap().remove("visibility");
    v
}

#[test]
fn every_run_redacts_once_and_prints_the_value_redact_returned() {
    let store = fixture();
    let cases = [
        ("human", request_with(PUB, false, false, false)),
        ("--sources", request_with(PUB, false, true, false)),
        ("--public", request_with(WITHHELD, false, false, true)),
        ("--public --json", request_with(WITHHELD, true, false, true)),
        (
            "--public missing",
            request_with(MISSING, false, false, true),
        ),
        (
            "--public private",
            request_with("execute-private", true, false, true),
        ),
    ];
    for (label, req) in cases {
        let run = store.production_with(&req, &mut || {});
        assert_eq!(run.redacts, 1, "{label}");
        let published = run.published();
        if req.json {
            assert_eq!(Some(&run.stdout), run.published_bytes.as_ref(), "{label}");
        } else if run.exit == 0 {
            let opts = HumanOptions {
                sources: req.sources,
            };
            assert_eq!(run.text(), render(published, opts), "{label}");
        }
    }
    // The human print and the --json document of one run come from the
    // same published value.
    let human = store.production_with(&request_with(WITHHELD, false, false, true), &mut || {});
    let json = store.production_with(&public_req(WITHHELD), &mut || {});
    let from_human: Value =
        serde_json::from_slice(human.published_bytes.as_ref().unwrap()).unwrap();
    assert_eq!(without_read_at(&from_human), without_read_at(&json.doc()));
}

#[test]
fn redact_receives_everything_and_returns_the_withheld_values() {
    let store = fixture();
    let name = "execute-text-hook";
    store.add_session(
        &Spec::worker(name)
            .template(&format!("fix {COORD_PRIV}"))
            .dispatched_by(COORD_PRIV, LINK_AT)
            .key("pr_url", tools_pr(21), PR_AT),
    );
    let (_, full) = captured(&store, &full_req(name));
    for req in [public_req(name), request_with(name, false, false, true)] {
        let (run, cap) = captured(&store, &req);
        assert_eq!(cap.received.len(), 1);
        let (doc, mode) = &cap.received[0];
        assert_eq!(*mode, RedactionMode::Public);
        // Assembly and the classification withheld nothing.
        assert_eq!(comparable(doc), comparable(&full.received[0].0));
        let mut held = Vec::new();
        strings(&serde_json::to_value(doc).unwrap(), &mut held);
        assert!(!held.iter().any(|s| s == "withheld"), "{held:?}");
        assert!(held.iter().any(|s| s == COORD_PRIV));
        assert!(held.iter().any(|s| s == SECRET_HEAD));
        assert!(held.iter().any(|s| *s == format!("fix {COORD_PRIV}")));

        let returned = &cap.returned[0];
        for path in ["dispatcher", "pull_requests[0].verified_head", "template"] {
            let f = returned.fact(path).unwrap();
            assert_eq!(f.text(), Some("withheld"), "{path}");
        }
        assert_eq!(
            returned.inspect().section_visibility,
            Some(Visibility::Public)
        );
        if req.json {
            assert_eq!(run.stdout, serialized(returned));
        } else {
            assert_eq!(run.text(), render(returned, HumanOptions::default()));
        }
    }
}
