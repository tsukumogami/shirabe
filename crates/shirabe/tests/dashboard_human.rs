//! `shirabe dashboard --session <name>` without `--json`, Step 2 of the
//! dashboard plan: the human print's goldens (ages, `--sources`, hostile
//! text, null facts), its agreement with the `--json` document of the same
//! read, the failed stdout write, and the store and config directory left
//! as they were with no network reached.
//!
//! The goldens and the age cases run through the stand-in with a fixed
//! read time, so every age is exact. The stdout failure and the snapshot
//! cases run the binary. See `dashboard_support` for the set-up.

mod dashboard_support;

use std::fs;
use std::path::Path;

use serde_json::Value;

use dashboard_support::*;
use shirabe::dashboard::schema::Source;
use shirabe::dashboard::time::Timestamp;
use shirabe::dashboard::{Request, WRITE_FAILED};

/// The read time of every stand-in run here.
const READ_AT: &str = "2026-11-05T12:00:00Z";

fn read_at() -> Timestamp {
    Timestamp::parse(READ_AT).unwrap()
}

/// `secs` before the read time, as the store writes a time.
fn ago(secs: i64) -> String {
    read_at().plus_seconds(-secs).to_rfc3339()
}

/// A stand-in run of `req` read at `at`.
fn at(store: &Store, req: &Request, at: Timestamp) -> Lib {
    store.stand_in_with(req, at, |_| {}).0
}

fn human(store: &Store, name: &str, sources: bool) -> String {
    at(store, &request_with(name, false, sources, false), read_at()).text()
}

fn json(store: &Store, name: &str, sources: bool) -> Lib {
    at(store, &request_with(name, true, sources, false), read_at())
}

// ---------------------------------------------------------------------------
// The print, rebuilt from the --json document
// ---------------------------------------------------------------------------

/// The age the print must show for a value recorded at `recorded`.
fn age_of(read: &str, recorded: &str) -> String {
    let secs = (Timestamp::parse(read).unwrap().unix_seconds()
        - Timestamp::parse(recorded).unwrap().unix_seconds())
    .max(0);
    match secs {
        s if s < 60 => format!("{s}s"),
        s if s < 3600 => format!("{}m", s / 60),
        s if s < 86_400 => format!("{}h", s / 3600),
        s => format!("{}d", s / 86_400),
    }
}

/// A null fact's reason words.
fn words(f: &Value) -> String {
    match f["absent"].as_str() {
        Some(a) => a.to_string(),
        None => format!("unreadable: {}", f["unreadable"].as_str().unwrap()),
    }
}

/// What the print shows after a fact's value: its age and, with
/// `sources`, its source; a null fact shows only its source.
fn meta(f: &Value, read: &str, sources: bool) -> Option<String> {
    let source = f["source"].as_str().unwrap();
    match f["recorded_at"].as_str() {
        Some(t) if sources => Some(format!("{}, {source}", age_of(read, t))),
        Some(t) => Some(age_of(read, t)),
        None => sources.then(|| source.to_string()),
    }
}

fn paren(m: Option<String>) -> String {
    m.map(|m| format!(" ({m})")).unwrap_or_default()
}

fn scalar(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Bool(true) => "yes".into(),
        Value::Bool(false) => "no".into(),
        other => other.to_string(),
    }
}

fn line(indent: usize, label: &str, f: &Value, read: &str, sources: bool) -> String {
    let value = if f["value"].is_null() {
        words(f)
    } else {
        scalar(&f["value"])
    };
    format!(
        "{:indent$}{label}: {value}{}\n",
        "",
        paren(meta(f, read, sources))
    )
}

/// The print a document must give, rebuilt here from the document alone:
/// every value as the document holds it (the fixtures' values need no
/// stripping), each with its age from `read_at` and `recorded_at`, and a
/// null fact's reason words with no age.
fn expected_print(doc: &Value, sources: bool) -> String {
    let read = doc["read_at"].as_str().unwrap();
    let s = &doc["session"];
    let mut out = format!(
        "session {}\nsession visibility: {}\ndocument visibility: {}\nread at: {read}\nhost: {}\nstore: {}\n",
        s["name"].as_str().unwrap(),
        s["visibility"].as_str().unwrap(),
        doc["visibility"].as_str().unwrap(),
        doc["host"].as_str().unwrap(),
        doc["store"].as_str().unwrap(),
    );
    if doc["complete"] == true {
        out.push_str("complete: yes\n");
    } else {
        let reasons: Vec<&str> = doc["incomplete_reasons"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| r.as_str().unwrap())
            .collect();
        out.push_str(&format!("complete: no ({})\n", reasons.join(", ")));
    }
    for (label, key) in [
        ("template", "template"),
        ("state", "state"),
        ("last write", "last_write"),
        ("dispatcher", "dispatcher"),
        ("assistant session id", "assistant_session_id"),
    ] {
        out.push_str(&line(0, label, &s[key], read, sources));
    }
    for (label, key) in [
        ("documents", "documents"),
        ("pull requests", "pull_requests"),
    ] {
        let f = &s[key];
        match f["value"].as_array() {
            None => out.push_str(&format!(
                "{label}: {}{}\n",
                words(f),
                paren(meta(f, read, sources))
            )),
            Some(entries) if entries.is_empty() => {
                out.push_str(&format!("{label}: none{}\n", paren(meta(f, read, sources))))
            }
            Some(entries) => {
                out.push_str(&format!("{label}{}:\n", paren(meta(f, read, sources))));
                for e in entries {
                    if key == "documents" {
                        let path = if e["path"]["value"].is_null() {
                            words(&e["path"])
                        } else {
                            scalar(&e["path"]["value"])
                        };
                        out.push_str(&format!(
                            "  {path}{}\n",
                            paren(meta(&e["path"], read, sources))
                        ));
                        out.push_str(&line(4, "kind", &e["kind"], read, sources));
                        out.push_str(&line(4, "status", &e["status"], read, sources));
                        let reduced = if e["path_reduced"] == true {
                            ", path reduced"
                        } else {
                            ""
                        };
                        out.push_str(&format!(
                            "    relation: {}, from {}{reduced}\n",
                            e["relation"].as_str().unwrap(),
                            e["source_key"].as_str().unwrap()
                        ));
                    } else {
                        let link = if e["link"]["value"].is_null() {
                            words(&e["link"])
                        } else {
                            scalar(&e["link"]["value"])
                        };
                        let h = &e["verified_head"];
                        let head = match (h["value"].as_str(), h["unreadable"].is_null()) {
                            (Some(v), _) => format!("verified at head {v}"),
                            (None, false) => format!("not verified, {}", words(h)),
                            (None, true) => "not verified".to_string(),
                        };
                        let metas: Vec<String> = [
                            meta(&e["link"], read, sources),
                            meta(h, read, sources).map(|m| format!("head {m}")),
                        ]
                        .into_iter()
                        .flatten()
                        .collect();
                        let m = (!metas.is_empty()).then(|| metas.join("; "));
                        out.push_str(&format!("  {link} {head}{}\n", paren(m)));
                        out.push_str(&line(4, "merged", &e["merged"], read, sources));
                        out.push_str(&format!(
                            "    from: {}\n",
                            e["source_key"].as_str().unwrap()
                        ));
                    }
                }
            }
        }
    }
    out
}

// ---------------------------------------------------------------------------
// Goldens
// ---------------------------------------------------------------------------

#[test]
fn the_human_print_matches_its_goldens() {
    let store = Store::new(Variant::Local);
    assert_eq!(
        human(&store, WORKER, false),
        golden("human-execute-demo.txt")
    );
    assert_eq!(
        human(&store, WORKER, true),
        golden("human-execute-demo-sources.txt")
    );
    assert_eq!(
        human(&store, "execute-malformed", false),
        golden("human-execute-malformed.txt")
    );
}

#[test]
fn ages_are_one_floored_unit_and_a_later_record_reads_0s() {
    let store = Store::new(Variant::Local);
    let coord = "coordinate-ages-20261101T000000Z";
    store.add_coordinator(
        coord,
        &[holding(
            "ages",
            "execute-ages",
            "example/tools",
            "a9e5a9e",
            Some(&tools_pr(60)),
        )],
        &ago(45),
    );
    store.add_session(
        &Spec::worker("execute-ages")
            .created(&ago(2 * 86_400 + 23 * 3600))
            .dispatched_by(coord, &ago(3 * 3600 + 59 * 60))
            .state("implementation", &ago(12 * 60 + 59))
            .key("pr_url", tools_pr(60), &ago(60))
            .key("notes", "x", &ago(59)),
    );
    let text = human(&store, "execute-ages", false);
    for want in [
        format!("read at: {READ_AT}\n"),
        "template: execute (2d)\n".to_string(),
        format!("dispatcher: {coord} (3h)\n"),
        "state: implementation (12m)\n".to_string(),
        format!("last write: {} (59s)\n", ago(59)),
        format!(
            "  {} verified at head a9e5a9e (1m; head 45s)\n",
            tools_pr(60)
        ),
    ] {
        assert!(text.contains(&want), "{want:?} not in\n{text}");
    }

    // Read an hour before the last write, by the producer's clock.
    let clock = Timestamp::parse(&ago(59)).unwrap().plus_seconds(-3600);
    let text = at(
        &store,
        &request_with("execute-ages", false, false, false),
        clock,
    )
    .text();
    assert!(
        text.contains(&format!("last write: {} (0s)\n", ago(59))),
        "{text}"
    );
    let doc = at(
        &store,
        &request_with("execute-ages", true, false, false),
        clock,
    )
    .doc();
    assert_eq!(doc["read_at"], clock.to_rfc3339());
    assert_eq!(doc["session"]["last_write"]["recorded_at"], ago(59));
}

#[test]
fn the_print_and_the_document_of_one_read_agree() {
    let store = Store::new(Variant::Local);
    for name in [
        "execute-two-prs",
        WORKER,
        "execute-no-dispatcher",
        "execute-empty-head",
        "execute-bad-link",
        "execute-malformed",
        "design-hand-started",
    ] {
        let doc = json(&store, name, false).doc();
        for sources in [false, true] {
            assert_eq!(
                human(&store, name, sources),
                expected_print(&doc, sources),
                "{name} sources={sources}"
            );
        }
    }
    // The two-PR session holds pr_url, home_pr and PLAN_DOC.
    let doc = json(&store, "execute-two-prs", false).doc();
    let keys: Vec<&str> = doc["session"]["pull_requests"]["value"]
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["source_key"].as_str().unwrap())
        .collect();
    assert!(
        keys.contains(&"pr_url") && keys.contains(&"home_pr"),
        "{keys:?}"
    );
    assert_eq!(
        doc["session"]["documents"]["value"][0]["source_key"],
        "PLAN_DOC"
    );
}

#[test]
fn a_pull_request_prints_verified_at_head_or_not_verified() {
    let store = Store::new(Variant::Local);
    assert!(human(&store, WORKER, false).contains(&format!("  {PR12} verified at head abc1234 (")));
    let text = human(&store, "execute-empty-head", false);
    assert!(text.contains(" not verified ("), "{text}");
    assert!(!text.contains("verified at head"), "{text}");
}

#[test]
fn sources_show_only_with_the_flag_and_leave_the_json_alone() {
    let store = Store::new(Variant::Local);
    let plain = human(&store, WORKER, false);
    for s in Source::ALL {
        assert!(!plain.contains(s.as_str()), "{s:?} in\n{plain}");
    }
    let with = human(&store, WORKER, true);
    for s in [
        Source::SessionLog,
        Source::ContextKey,
        Source::CoordinatorRecord,
        Source::Composed,
    ] {
        assert!(with.contains(s.as_str()), "{s:?} not in\n{with}");
    }
    let a = store.run(&["dashboard", "--session", WORKER, "--json"]);
    let b = store.run(&["dashboard", "--session", WORKER, "--json", "--sources"]);
    assert_eq!(
        mask_key(&a.text(), "read_at"),
        mask_key(&b.text(), "read_at")
    );
}

// ---------------------------------------------------------------------------
// Hostile text
// ---------------------------------------------------------------------------

/// Every kind of sequence and character the print must strip.
const HOSTILE: &[&str] = &[
    "\u{1b}[31m",
    "\u{1b}]8;;https://evil.example\u{7}",
    "\u{1b}]0;title\u{7}",
    "\u{9b}1m",
    "\u{7f}",
    "\u{202e}",
    "\u{200b}",
];

#[test]
fn hostile_text_is_stripped_from_the_print_and_kept_encoded_in_the_json() {
    let store = Store::new(Variant::Local);
    let link = format!(
        "{}/x{}red{}link\u{1b}]8;;\u{7}{}t{}u{}v{}w{}z\nnext\tcol",
        tools_pr(9),
        HOSTILE[0],
        HOSTILE[1],
        HOSTILE[2],
        HOSTILE[3],
        HOSTILE[4],
        HOSTILE[5],
        HOSTILE[6]
    );
    let plan = format!(
        "docs/{}PLAN{}a{}b{}c{}d{}e{}f\ng\th.md",
        HOSTILE[0], HOSTILE[1], HOSTILE[2], HOSTILE[3], HOSTILE[4], HOSTILE[5], HOSTILE[6]
    );
    store.add_session(&Spec::worker("execute-hostile").plan_doc(&plan).key(
        "pr_url",
        link.clone(),
        "2026-11-01T09:20:00Z",
    ));
    let text = human(&store, "execute-hostile", false);
    for c in [
        '\u{1b}', '\u{9b}', '\u{7f}', '\u{202e}', '\u{200b}', '\u{7}', '\t',
    ] {
        assert!(!text.contains(c), "{c:?} in\n{text}");
    }
    assert!(
        !text.contains("evil.example") && !text.contains("title"),
        "{text}"
    );
    assert!(
        text.contains(&format!(
            "  {}/xredlinktuvwz next col not verified (",
            tools_pr(9)
        )),
        "{text}"
    );
    assert!(text.contains("\n  docs/PLANabcdef g h.md ("), "{text}");
    // Every line is a line the print wrote: the in-cell newlines are gone.
    assert!(text
        .lines()
        .all(|l| !l.starts_with("next") && !l.starts_with('g')));

    let run = json(&store, "execute-hostile", false);
    let raw = run.text();
    assert!(!raw.contains('\u{1b}'));
    assert_eq!(
        raw.matches('\n').count(),
        1,
        "an in-cell newline went out raw"
    );
    assert!(raw.contains("\\u001b"), "{raw}");
    let doc = run.doc();
    let s = &doc["session"];
    assert_eq!(
        s["pull_requests"]["value"][0]["link"]["value"],
        link.as_str()
    );
    assert_eq!(s["documents"]["value"][0]["path"]["value"], plan.as_str());

    let base = store.base.display().to_string();
    for out in [&text, &raw] {
        assert!(!out.contains(&base), "the store root leaked");
        assert!(!out.contains("/home/"), "a home directory leaked");
    }
}

#[test]
fn a_long_value_is_stripped_before_it_is_cut() {
    let store = Store::new(Variant::Local);
    let template = format!(
        "{}{}{}",
        "a".repeat(60),
        "\u{1b}[38;5;196m\u{202e}\u{200b}",
        "bcdefghijklmnopqrstuvwxyz"
    );
    store.add_session(&Spec::worker("execute-long").template(&template));
    let text = human(&store, "execute-long", false);
    let shown = format!("{}{}...", "a".repeat(60), "bcdefghijklm");
    assert!(text.contains(&format!("template: {shown} (")), "{text}");
}

// ---------------------------------------------------------------------------
// A failed stdout write
// ---------------------------------------------------------------------------

/// A stdout whose reader has already closed.
fn closed_pipe() -> std::process::Stdio {
    use std::os::fd::FromRawFd;
    let mut fds = [0i32; 2];
    // SAFETY: `fds` has room for the two descriptors pipe(2) writes.
    assert_eq!(unsafe { libc::pipe(fds.as_mut_ptr()) }, 0);
    // SAFETY: fds[0] is the read end this process just opened and owns.
    unsafe { libc::close(fds[0]) };
    // SAFETY: fds[1] is an open descriptor this process owns; the Stdio
    // takes it over and closes it.
    unsafe { std::process::Stdio::from_raw_fd(fds[1]) }
}

#[test]
fn a_failed_stdout_write_exits_1_with_one_line_and_no_panic() {
    let store = Store::new(Variant::Local);
    let full = Path::new("/dev/full");
    for json in [false, true] {
        let mut args = vec!["dashboard", "--session", WORKER];
        if json {
            args.push("--json");
        }
        let mut outs = Vec::new();
        if full.exists() {
            let f = fs::File::options().write(true).open(full).unwrap();
            outs.push(("/dev/full", std::process::Stdio::from(f)));
        }
        outs.push(("closed pipe", closed_pipe()));
        for (label, stdout) in outs {
            let o = store
                .std_command()
                .args(&args)
                .stdout(stdout)
                .stderr(std::process::Stdio::piped())
                .output()
                .unwrap();
            let err = String::from_utf8_lossy(&o.stderr).into_owned();
            assert_eq!(o.status.code(), Some(1), "{label} json={json}: {err}");
            assert_eq!(err, format!("{WRITE_FAILED}\n"), "{label} json={json}");
            assert!(!err.contains("panicked"));
        }
    }
}

// ---------------------------------------------------------------------------
// Nothing written, nothing reached
// ---------------------------------------------------------------------------

/// The human, `--sources` and `--public` runs the snapshot covers.
fn runs(store: &Store, proxy: bool) -> Vec<(i32, Vec<u8>, String)> {
    let names = [
        WORKER,
        PUB,
        WITHHELD,
        "execute-private",
        "execute-malformed",
        MISSING,
    ];
    let mut out = Vec::new();
    for name in names {
        let flag_sets: [&[&str]; 4] = [&[], &["--sources"], &["--public"], &["--public", "--json"]];
        for flags in flag_sets {
            let mut cmd = store.command();
            if proxy {
                for k in [
                    "HTTP_PROXY",
                    "HTTPS_PROXY",
                    "ALL_PROXY",
                    "http_proxy",
                    "https_proxy",
                    "all_proxy",
                ] {
                    cmd.env(k, "http://127.0.0.1:9");
                }
            }
            let o = cmd
                .args(["dashboard", "--session", name])
                .args(flags)
                .output()
                .unwrap();
            let text = String::from_utf8_lossy(&o.stdout).into_owned();
            // The read time is the only thing two runs may differ in.
            let text = mask_key(&text, "read_at");
            let text: String = text
                .lines()
                .filter(|l| !l.starts_with("read at: "))
                .map(|l| format!("{l}\n"))
                .collect();
            out.push((
                o.status.code().unwrap(),
                text.into_bytes(),
                String::from_utf8_lossy(&o.stderr).into_owned(),
            ));
        }
    }
    out
}

#[test]
fn the_store_and_the_config_directory_are_unchanged_and_no_network_is_reached() {
    let store = Store::new(Variant::Local);
    public_fixture(&store);
    let store_before = snapshot(&store.root);
    let config_before = snapshot(&store.config_dir());
    assert!(config_before.contains_key("public-repos"));

    let plain = runs(&store, false);
    assert_eq!(snapshot(&store.root), store_before, "the store changed");
    assert_eq!(
        snapshot(&store.config_dir()),
        config_before,
        "the config changed"
    );
    assert_eq!(store.stub_calls(), "", "koto, git or gh ran");

    // The same runs with every proxy pointed at a closed port print the
    // same bytes: nothing they print came over the network.
    let blocked = runs(&store, true);
    assert_eq!(plain, blocked);
    assert_eq!(snapshot(&store.root), store_before);
    assert_eq!(snapshot(&store.config_dir()), config_before);

    // And the code that runs holds no socket, no subprocess and no client.
    let src = Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
    let mut files = vec![src.join("koto_store.rs")];
    for e in fs::read_dir(src.join("dashboard")).unwrap() {
        files.push(e.unwrap().path());
    }
    for f in files {
        let text = fs::read_to_string(&f).unwrap();
        for needle in [
            "std::net",
            "TcpStream",
            "UdpSocket",
            "process::Command",
            "Command::new",
        ] {
            assert!(!text.contains(needle), "{needle} in {}", f.display());
        }
    }
}
