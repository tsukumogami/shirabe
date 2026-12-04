//! `shirabe dashboard --session <name> --json`, Step 1 of the dashboard
//! plan, one test (or group) per acceptance criterion.
//!
//! The command runs through the binary wherever the criterion is about what
//! an operator sees. The parity, torn-read and production-hook cases run
//! through the library, where the stand-in's call log and the hook between
//! assembly and recheck are reachable. Every case works on a copy of the
//! fixture store under `tests/fixtures/dashboard/store`; see
//! `dashboard_support` for the set-up.

mod dashboard_support;

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};

use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use dashboard_support::*;
use shirabe::dashboard::assemble::{assemble_section, MachineCheck};
use shirabe::dashboard::time::Timestamp;
use shirabe::koto_store::{FixtureAccess, KotoReader, SessionName, StoreReader};

const FACT_KEYS: [&str; 8] = [
    "value",
    "recorded_at",
    "list_time",
    "source",
    "absent",
    "unreadable",
    "koto_state",
    "mark",
];

const SECTION_FACTS: [&str; 7] = [
    "template",
    "state",
    "last_write",
    "dispatcher",
    "assistant_session_id",
    "documents",
    "pull_requests",
];

const SOURCES: [&str; 7] = [
    "the coordinator's record",
    "the coordinator's working snapshot",
    "a sealed check in the coordinator's log",
    "the session's own log",
    "a session context key with its koto writer",
    "the seat reader",
    "composed by shirabe",
];

fn keys(v: &Value) -> Vec<String> {
    v.as_object().unwrap().keys().cloned().collect()
}

fn ok_doc(store: &Store, name: &str) -> Value {
    let run = store.session(name);
    assert_eq!(run.code, 0, "{name}: stderr {}", run.stderr);
    run.doc()
}

fn is_utc(s: &str) -> bool {
    s.len() == 20 && s.ends_with('Z') && Timestamp::parse(s).is_some()
}

fn time(v: &Value) -> i64 {
    Timestamp::parse(v.as_str().unwrap())
        .unwrap()
        .unix_seconds()
}

/// Assert `v` is a fact with exactly R34's keys and return it.
fn assert_fact(v: &Value, at: &str) {
    let mut k = keys(v);
    k.sort();
    let mut want = FACT_KEYS.map(String::from).to_vec();
    want.sort();
    assert_eq!(k, want, "{at}: fact keys");
    let set = ["value", "absent", "unreadable"]
        .iter()
        .filter(|k| !v[**k].is_null())
        .count();
    assert_eq!(set, 1, "{at}: exactly one of value/absent/unreadable");
    assert_eq!(
        v["recorded_at"].is_null(),
        v["value"].is_null(),
        "{at}: recorded_at null exactly when value is"
    );
    if let Some(t) = v["recorded_at"].as_str() {
        assert!(is_utc(t), "{at}: recorded_at {t}");
    }
    assert!(v["list_time"].is_boolean(), "{at}");
    let src = v["source"].as_str().unwrap();
    assert!(SOURCES.contains(&src), "{at}: source {src}");
}

/// Every fact of a session document, with its path.
fn walk_facts(doc: &Value, mut each: impl FnMut(&str, &Value)) {
    let s = &doc["session"];
    for f in SECTION_FACTS {
        each(f, &s[f]);
    }
    for (i, d) in s["documents"]["value"]
        .as_array()
        .into_iter()
        .flatten()
        .enumerate()
    {
        for f in ["path", "kind", "status"] {
            each(&format!("documents[{i}].{f}"), &d[f]);
        }
    }
    for (i, p) in s["pull_requests"]["value"]
        .as_array()
        .into_iter()
        .flatten()
        .enumerate()
    {
        for f in ["link", "verified_head", "merged"] {
            each(&format!("pull_requests[{i}].{f}"), &p[f]);
        }
    }
}

// ---------------------------------------------------------------------------
// The session document for a worker session.
// ---------------------------------------------------------------------------

#[test]
fn a_worker_session_prints_one_session_document_with_every_section_field() {
    let store = Store::new(Variant::Local);
    let run = store.session(WORKER);
    assert_eq!(run.code, 0, "{}", run.stderr);
    assert!(run.stdout.starts_with(b"{"), "nothing before the document");
    let doc = run.doc();
    assert_eq!(doc["kind"], "session");
    assert_eq!(doc["host"], HOST_ID);
    assert_eq!(doc["store"], "local");
    assert_eq!(doc["visibility"], "full");
    assert_eq!(doc["sessions_not_read"], 0);
    let s = &doc["session"];
    let mut want = vec!["name", "visibility"];
    want.extend(SECTION_FACTS);
    let ordered = Ordered::parse(&run.stdout);
    assert_eq!(ordered.get("session").keys(), want);
    for f in SECTION_FACTS {
        assert_eq!(ordered.get("session").get(f).keys(), FACT_KEYS, "{f}");
    }
    assert_eq!(s["name"], WORKER);
    assert_eq!(s["visibility"], "unknown");
    assert_eq!(fact(&doc, "template")["value"], "execute");
    assert_eq!(fact(&doc, "state")["value"], "implementation");
    assert_eq!(fact(&doc, "last_write")["value"], "2026-11-01T09:40:00Z");
    assert_eq!(doc["complete"], true);
}

// ---------------------------------------------------------------------------
// The dispatcher and the assistant session id.
// ---------------------------------------------------------------------------

#[test]
fn the_dispatcher_is_the_links_holder_and_a_hand_started_session_waits_on_later_work() {
    let store = Store::new(Variant::Local);
    let doc = ok_doc(&store, WORKER);
    assert_eq!(fact(&doc, "dispatcher")["value"], COORD);

    let hand = ok_doc(&store, "design-hand-started");
    let d = fact(&hand, "dispatcher");
    assert!(d["value"].is_null());
    assert_eq!(d["absent"], "waits on later work");
    assert!(d["unreadable"].is_null());

    // The assistant session id is only ever an assistant_session_id value.
    for name in [WORKER, "execute-empty-head", "execute-dispatched-no-pr"] {
        let doc = ok_doc(&store, name);
        assert_eq!(fact(&doc, "assistant_session_id")["value"], ANCHOR_ID);
        assert_ne!(doc["session"]["name"], ANCHOR_ID);
        assert_ne!(fact(&doc, "dispatcher")["value"], ANCHOR_ID);
        let mut all = Vec::new();
        strings(&doc, &mut all);
        let hits = all.iter().filter(|s| s.contains(ANCHOR_ID)).count();
        assert_eq!(hits, 1, "{name}: the id appears once, as the fact's value");
    }
}

/// The session id every session the support module writes carries.
const SPEC_ID: &str = "00000000-0000-4000-8000-000000000000";

/// `succ` continues `pred`, written the way koto v0.47.0 writes it: the
/// `continues` link at the successor, the forward pointer at the
/// predecessor, and the store's successor stamp.
fn continues(store: &Store, succ: &str, pred: &str, at: &str) {
    let root = store.sessions();
    let objects = [
        (
            format!("{succ}/ctx/koto/links/continues/{pred}"),
            json!({"v": 1, "session": pred, "session_id": SPEC_ID, "at": at}),
        ),
        (
            format!("{pred}/ctx/koto/continued-by/0123456789abcdef/{succ}"),
            json!({"v": 1, "holder_session_id": SPEC_ID, "at": at}),
        ),
        (
            ".continued-by-since".to_string(),
            json!({"v": 1, "at": "2026-11-01T08:00:00Z"}),
        ),
    ];
    for (rel, body) in objects {
        let path = root.join(rel);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, body.to_string()).unwrap();
    }
}

const PRED: &str = "execute-chain-first";
const SUCC: &str = "execute-chain-second";

/// The dispatcher: a session's own dispatched-by link names it, whatever
/// an earlier session of its chain was dispatched by.
#[test]
fn a_successors_own_link_gives_the_dispatcher() {
    let store = Store::new(Variant::Local);
    store.add_session(
        &Spec::worker(PRED).dispatched_by("coordinate-elsewhere", "2026-11-01T08:59:00Z"),
    );
    store.add_session(
        &Spec::worker(SUCC)
            .created("2026-11-01T10:00:00Z")
            .state("implementation", "2026-11-01T10:05:00Z")
            .dispatched_by(COORD, "2026-11-01T10:00:02Z"),
    );
    continues(&store, SUCC, PRED, "2026-11-01T10:00:00Z");
    let doc = ok_doc(&store, SUCC);
    let d = fact(&doc, "dispatcher");
    assert_eq!(d["value"], COORD);
    assert_eq!(d["recorded_at"], "2026-11-01T10:00:02Z");
}

/// The dispatcher: a session's dispatched-by link to itself still names it,
/// as it did before the read walked the chain; only links to other members
/// of the stretch are set aside.
#[test]
fn a_session_linked_to_itself_is_its_own_dispatcher() {
    let store = Store::new(Variant::Local);
    store.add_session(&Spec::worker(PRED).dispatched_by(PRED, "2026-11-01T09:00:02Z"));
    let doc = ok_doc(&store, PRED);
    let d = fact(&doc, "dispatcher");
    assert_eq!(d["value"], PRED);
    assert_eq!(d["recorded_at"], "2026-11-01T09:00:02Z");
}

/// The dispatcher: a successor whose only dispatched-by link names its
/// predecessor keeps the predecessor's dispatcher, dated by the
/// predecessor's log.
#[test]
fn a_successor_linked_only_to_its_predecessor_keeps_the_predecessors_dispatcher() {
    let store = Store::new(Variant::Local);
    store.add_session(&Spec::worker(PRED).dispatched_by(COORD, "2026-11-01T09:00:02Z"));
    store.add_session(
        &Spec::worker(SUCC)
            .created("2026-11-01T10:00:00Z")
            .state("implementation", "2026-11-01T10:05:00Z")
            .dispatched_by(PRED, "2026-11-01T10:00:01Z"),
    );
    continues(&store, SUCC, PRED, "2026-11-01T10:00:00Z");
    let doc = ok_doc(&store, SUCC);
    let d = fact(&doc, "dispatcher");
    assert_eq!(d["value"], COORD);
    assert_eq!(
        d["recorded_at"], "2026-11-01T09:00:02Z",
        "the predecessor's link"
    );
    assert_eq!(d["source"], "a session context key with its koto writer");

    // The read took the predecessor's link and log, and nothing of the
    // successor's link to it beyond its listing.
    let (_, calls) = store.stand_in(SUCC, |_| {});
    let split = calls.iter().position(|c| c == "recheck").unwrap();
    let assembly = &calls[..split];
    for want in [
        format!("walk {SUCC}/"),
        format!("read {PRED}/koto-{PRED}.state.jsonl"),
        format!("read {PRED}/ctx/koto/links/dispatched-by/{COORD}"),
    ] {
        assert!(assembly.contains(&want), "{want}: {assembly:?}");
    }
    assert!(
        !assembly.contains(&format!("read {SUCC}/ctx/koto/links/dispatched-by/{PRED}")),
        "{assembly:?}"
    );
}

/// The dispatcher: with no dispatched-by link to a session outside the
/// chain anywhere in it, the dispatcher is null with `waits on later work`,
/// never `not recorded` or `predates the record`.
#[test]
fn a_chain_with_no_outside_link_waits_on_later_work() {
    for succ_link in [false, true] {
        let store = Store::new(Variant::Local);
        store.add_session(&Spec::worker(PRED));
        let mut succ = Spec::worker(SUCC)
            .created("2026-11-01T10:00:00Z")
            .state("implementation", "2026-11-01T10:05:00Z");
        if succ_link {
            succ = succ.dispatched_by(PRED, "2026-11-01T10:00:01Z");
        }
        store.add_session(&succ);
        continues(&store, SUCC, PRED, "2026-11-01T10:00:00Z");
        let doc = ok_doc(&store, SUCC);
        let d = fact(&doc, "dispatcher");
        assert!(d["value"].is_null(), "{succ_link}");
        assert_eq!(d["absent"], "waits on later work", "{succ_link}");
        assert!(d["unreadable"].is_null(), "{succ_link}");
    }
}

#[test]
fn no_output_says_dispatched_by_hand_or_started_by_a_person() {
    let store = Store::new(Variant::Local);
    for name in [
        WORKER,
        "design-hand-started",
        "execute-no-dispatcher",
        "execute-bad-link",
        "execute-nothing",
        // Error documents: an absent name and a usage error.
        "execute-absent",
    ] {
        for args in [
            vec!["dashboard", "--session", name, "--json"],
            vec!["dashboard", "--session", name],
            vec!["dashboard", "--json", "--session", name, "stray"],
        ] {
            let run = store.run(&args);
            assert!(!run.stdout.is_empty() || !run.stderr.is_empty(), "{args:?}");
            let all = format!("{}{}", run.text(), run.stderr).to_lowercase();
            assert!(!all.contains("dispatched by hand"), "{args:?}");
            assert!(!all.contains("started by a person"), "{args:?}");
        }
    }
}

// ---------------------------------------------------------------------------
// Produced pull requests and documents.
// ---------------------------------------------------------------------------

#[test]
fn a_pr_url_and_plan_doc_give_one_pull_request_and_one_plan_entry() {
    let store = Store::new(Variant::Local);
    let doc = ok_doc(&store, WORKER);
    let prs = fact(&doc, "pull_requests")["value"].as_array().unwrap();
    assert_eq!(prs.len(), 1);
    let pr = &prs[0];
    assert_eq!(pr["link"]["value"], PR12);
    assert_eq!(pr["source_key"], "pr_url");
    assert_eq!(
        pr["link"]["source"],
        "a session context key with its koto writer"
    );
    assert_eq!(pr["link"]["recorded_at"], "2026-11-01T09:20:00Z");
    assert!(pr["merged"]["value"].is_null());
    assert_eq!(pr["merged"]["absent"], "waits on later work");

    let docs = fact(&doc, "documents")["value"].as_array().unwrap();
    assert_eq!(docs.len(), 1);
    let d = &docs[0];
    assert_eq!(d["path"]["value"], "docs/plans/PLAN-x.md");
    assert_eq!(d["kind"]["value"], "plan");
    assert_eq!(d["relation"], "worked_from");
    assert_eq!(d["path_reduced"], false);
    assert!(d["status"]["value"].is_null());
    assert_eq!(d["status"]["absent"], "not recorded");
    assert_eq!(d["path"]["source"], "the session's own log");
    assert_eq!(d["status"]["source"], "the session's own log");
}

#[test]
fn a_session_that_produced_nothing_has_empty_lists() {
    let store = Store::new(Variant::Local);
    let doc = ok_doc(&store, "design-hand-started");
    assert_eq!(fact(&doc, "documents")["value"], json!([]));
    assert_eq!(fact(&doc, "pull_requests")["value"], json!([]));
    assert_eq!(doc["complete"], true);
}

// ---------------------------------------------------------------------------
// Verified heads from the coordinator's record.
// ---------------------------------------------------------------------------

#[test]
fn verified_head_comes_from_the_dispatchers_holdings_row() {
    let store = Store::new(Variant::Local);
    let head = |name: &str| {
        let doc = ok_doc(&store, name);
        fact(&doc, "pull_requests")["value"][0]["verified_head"].clone()
    };
    let verified = head(WORKER);
    assert_eq!(verified["value"], "abc1234");
    assert_eq!(verified["source"], "the coordinator's record");
    for name in ["execute-empty-head", "execute-no-dispatcher"] {
        let h = head(name);
        assert!(h["value"].is_null(), "{name}");
        assert_eq!(h["absent"], "not recorded", "{name}");
        assert_eq!(h["source"], "the coordinator's record", "{name}");
    }
}

#[test]
fn the_dispatchers_holdings_are_opened_with_or_without_pull_requests() {
    let store = Store::new(Variant::Local);
    let holdings = format!("read {COORD}/ctx/record/holdings");
    let manifest = format!("read {COORD}/ctx/manifest.json");
    for name in [WORKER, "execute-dispatched-no-pr"] {
        let (run, calls) = store.stand_in(name, |_| {});
        assert_eq!(run.exit, 0);
        assert!(calls.contains(&holdings), "{name}: {calls:?}");
        assert!(calls.contains(&manifest), "{name}: {calls:?}");
        // The dispatcher's log is never opened.
        assert!(
            !calls
                .iter()
                .any(|c| c.contains(".state.jsonl") && c.contains(COORD)),
            "{name}: {calls:?}"
        );
    }
    let (_, calls) = store.stand_in("execute-no-dispatcher", |_| {});
    assert!(!calls.iter().any(|c| c.contains(COORD)), "{calls:?}");
}

#[test]
fn no_pull_request_comes_from_git_or_github() {
    let store = Store::new(Variant::Local);
    for name in [
        WORKER,
        "execute-empty-head",
        "execute-no-dispatcher",
        "execute-dedupe",
    ] {
        let run = store.session(name);
        assert_eq!(run.code, 0);
    }
    assert_eq!(store.stub_calls(), "", "koto, git and gh logged no call");
}

// ---------------------------------------------------------------------------
// Dedupe and order.
// ---------------------------------------------------------------------------

#[test]
fn pr_url_and_home_pr_naming_one_pull_request_list_it_once() {
    let store = Store::new(Variant::Local);
    let doc = ok_doc(&store, "execute-dedupe");
    let prs = fact(&doc, "pull_requests")["value"].as_array().unwrap();
    assert_eq!(prs.len(), 1, "{prs:?}");
    assert_eq!(
        prs[0]["source_key"], "pr_url",
        "the more recently written key"
    );
    assert_eq!(prs[0]["link"]["recorded_at"], "2026-11-01T09:15:00Z");
    // other_pr and DESIGN_DOC hold a link and a path and add nothing.
    let mut all = Vec::new();
    strings(&doc, &mut all);
    assert!(!all.iter().any(|s| s.contains("pull/21")));
    assert!(!all.iter().any(|s| s.contains("DESIGN-y")));
    assert_eq!(
        fact(&doc, "documents")["value"].as_array().unwrap().len(),
        1
    );

    let tie = ok_doc(&store, "execute-dedupe-tie");
    let prs = fact(&tie, "pull_requests")["value"].as_array().unwrap();
    assert_eq!(prs.len(), 1);
    assert_eq!(prs[0]["source_key"], "home_pr", "home_pr wins a tie");
}

#[test]
fn entries_sort_by_link_in_byte_order() {
    let store = Store::new(Variant::Local);
    let doc = ok_doc(&store, "execute-two-prs");
    let links: Vec<&str> = fact(&doc, "pull_requests")["value"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| p["link"]["value"].as_str().unwrap())
        .collect();
    assert_eq!(
        links,
        [
            "https://github.com/example/tools/pull/10",
            "https://github.com/example/tools/pull/9"
        ]
    );
}

// ---------------------------------------------------------------------------
// The fact object, and each fact's own time and source.
// ---------------------------------------------------------------------------

#[test]
fn the_fact_rule_holds_for_the_public_documents() {
    let store = Store::new(Variant::Local);
    public_fixture(&store);
    for name in [WORKER, PUB, WITHHELD, "execute-by-bad", "execute-home"] {
        let run = store.run(&["dashboard", "--session", name, "--json", "--public"]);
        assert_eq!(run.code, 0, "{name}: {}", run.stderr);
        let doc = run.doc();
        assert_eq!(doc["visibility"], "public");
        walk_facts(&doc, |at, f| assert_fact(f, &format!("{name}.{at}")));
    }
    let run = store.run(&[
        "dashboard",
        "--session",
        "execute-private",
        "--json",
        "--public",
    ]);
    let doc = run.doc();
    assert_eq!(doc["kind"], "error");
    assert!(doc.get("session").is_none());
}

#[test]
fn every_fact_has_the_eight_keys_and_its_own_time_and_source() {
    let store = Store::new(Variant::Local);
    for name in [
        WORKER,
        "design-hand-started",
        "execute-dedupe",
        "execute-abs-plan",
        "execute-bad-link",
        "execute-malformed",
    ] {
        let doc = ok_doc(&store, name);
        assert!(is_utc(doc["read_at"].as_str().unwrap()));
        walk_facts(&doc, |at, f| assert_fact(f, &format!("{name}.{at}")));
        let s = &doc["session"];
        assert!(s["name"].is_string() && s["visibility"].is_string());
        for d in s["documents"]["value"].as_array().into_iter().flatten() {
            assert!(d["path_reduced"].is_boolean());
            assert!(d["source_key"].is_string() && d["relation"].is_string());
        }
        for p in s["pull_requests"]["value"].as_array().into_iter().flatten() {
            assert!(p["source_key"].is_string());
        }
    }

    let doc = ok_doc(&store, WORKER);
    let read_at = time(&doc["read_at"]);
    let at = |f: &str| time(&fact(&doc, f)["recorded_at"]);
    let src = |f: &str| fact(&doc, f)["source"].as_str().unwrap().to_string();
    for f in ["template", "state", "last_write"] {
        assert_eq!(src(f), "the session's own log", "{f}");
    }
    // Header, a transition, the latest event: amounts the fixture fixes.
    assert_eq!(
        fact(&doc, "template")["recorded_at"],
        "2026-11-01T09:00:00Z"
    );
    assert_eq!(fact(&doc, "state")["recorded_at"], "2026-11-01T09:05:00Z");
    assert_eq!(
        fact(&doc, "last_write")["recorded_at"],
        "2026-11-01T09:40:00Z"
    );
    assert_eq!(at("state") - at("template"), 300);
    assert_eq!(at("last_write") - at("state"), 2100);
    assert!(read_at - at("last_write") > 86_400);

    let d = fact(&doc, "dispatcher");
    assert_eq!(d["source"], "a session context key with its koto writer");
    assert_eq!(d["recorded_at"], "2026-11-01T09:00:02Z", "the link's write");
    let a = fact(&doc, "assistant_session_id");
    assert_eq!(a["source"], "a session context key with its koto writer");
    assert_eq!(a["recorded_at"], "2026-11-01T09:00:03Z");

    let entry = &fact(&doc, "documents")["value"][0];
    assert_eq!(
        entry["path"]["recorded_at"], "2026-11-01T09:00:01Z",
        "PLAN_DOC's event"
    );
    assert_eq!(entry["status"]["source"], "the session's own log");
    let pr = &fact(&doc, "pull_requests")["value"][0];
    assert_eq!(pr["verified_head"]["recorded_at"], "2026-11-01T09:30:00Z");
    assert_eq!(pr["verified_head"]["source"], "the coordinator's record");
    assert_eq!(
        pr["merged"]["source"],
        "a session context key with its koto writer"
    );
}

#[test]
fn a_future_last_write_is_not_clamped() {
    let store = Store::new(Variant::Local);
    let ahead = Timestamp::now().plus_seconds(3600).to_rfc3339();
    append_transition(&store, WORKER, &ahead);
    let doc = ok_doc(&store, WORKER);
    assert_eq!(fact(&doc, "last_write")["value"], ahead.as_str());
    assert_eq!(fact(&doc, "last_write")["recorded_at"], ahead.as_str());
    assert!(time(&fact(&doc, "last_write")["value"]) > time(&doc["read_at"]));
}

// ---------------------------------------------------------------------------
// Unreadable logs and old sessions.
// ---------------------------------------------------------------------------

fn assert_all_unreadable(doc: &Value, reason: &str) {
    let s = &doc["session"];
    assert!(s["name"].is_string() && s["visibility"].is_string());
    for f in SECTION_FACTS {
        assert!(s[f]["value"].is_null(), "{f}");
        assert_eq!(s[f]["unreadable"], reason, "{f}");
    }
    assert_eq!(doc["complete"], false);
    assert_eq!(doc["incomplete_reasons"], json!(["unreadable"]));
}

#[test]
fn a_deleted_log_makes_every_fact_log_missing() {
    let store = Store::new(Variant::Local);
    fs::remove_file(store.log(WORKER)).unwrap();
    let doc = ok_doc(&store, WORKER);
    assert_all_unreadable(&doc, "log missing");
}

#[test]
fn an_interior_malformed_line_makes_every_fact_log_malformed() {
    let store = Store::new(Variant::Local);
    let doc = ok_doc(&store, "execute-malformed");
    assert_all_unreadable(&doc, "log malformed");
}

#[test]
fn an_unfinished_last_line_is_not_read() {
    let store = Store::new(Variant::Local);
    let before = ok_doc(&store, WORKER);
    append(
        &store.log(WORKER),
        r#"{"seq":9,"timestamp":"2026-11-01T10:00:00Z","type":"transitioned","payload":{"from":"implementation","to":"#,
    );
    let doc = ok_doc(&store, WORKER);
    assert_eq!(doc["complete"], true);
    assert_eq!(without_read_at(&doc), without_read_at(&before));
}

#[test]
fn a_session_last_written_30_days_ago_reads_in_full() {
    let store = Store::new(Variant::Local);
    let name = "execute-old";
    let dir = store.session_dir(name);
    fs::create_dir_all(&dir).unwrap();
    let base = Timestamp::now().plus_seconds(-30 * 86_400);
    let t = |s: i64| base.plus_seconds(s).to_rfc3339();
    let header = json!({"schema_version": 1, "workflow": name, "template_hash": "0".repeat(64),
        "created_at": t(0), "session_id": "s-old", "template_name": "execute"});
    let lines = [
        header.to_string(),
        event(
            1,
            &t(1),
            "workflow_initialized",
            json!({"template_path": "execute.md", "variables": {}, "machine": MACHINE}),
        ),
        event(
            2,
            &t(2),
            "transitioned",
            json!({"from": null, "to": "analysis", "condition_type": "auto"}),
        ),
    ];
    fs::write(store.log(name), lines.join("\n") + "\n").unwrap();
    let doc = ok_doc(&store, name);
    assert_eq!(doc["complete"], true);
    assert_eq!(doc["sessions_not_read"], 0);
    assert_eq!(doc["incomplete_reasons"], json!([]));
    assert_eq!(fact(&doc, "state")["value"], "analysis");
    assert_eq!(fact(&doc, "last_write")["value"], t(2).as_str());
}

// ---------------------------------------------------------------------------
// change_token.
// ---------------------------------------------------------------------------

/// The token through the stand-in and through the production reader, which
/// must agree.
fn token(store: &Store, name: &str) -> (String, Value) {
    let (stand_in, _) = store.stand_in(name, |_| {});
    let production = store.production(name, &mut || {});
    let a = stand_in.doc();
    let b = production.doc();
    assert_eq!(
        a["change_token"], b["change_token"],
        "stand-in and production"
    );
    assert_eq!(without_volatile(&a), without_volatile(&b));
    (a["change_token"].as_str().unwrap().to_string(), a)
}

#[test]
fn two_runs_with_no_write_print_one_token_and_different_read_ats() {
    let store = Store::new(Variant::Local);
    let a = ok_doc(&store, WORKER);
    std::thread::sleep(std::time::Duration::from_millis(1100));
    let b = ok_doc(&store, WORKER);
    assert_eq!(a["change_token"], b["change_token"]);
    assert_ne!(a["read_at"], b["read_at"]);
    let (t, _) = token(&store, WORKER);
    assert_eq!(a["change_token"], t.as_str());
}

#[test]
fn inputs_the_read_consumed_move_the_token() {
    type Change = fn(&Store);
    let cases: [(&str, Change); 3] = [
        ("an event appended to the log", |s| {
            append_transition(s, WORKER, "2026-11-01T10:00:00Z")
        }),
        ("a new pr_url value with no new event", |s| {
            fs::write(
                s.session_dir(WORKER).join("ctx/pr_url"),
                "https://github.com/example/tools/pull/99\n",
            )
            .unwrap()
        }),
        ("a new verified head in the dispatcher's holdings", |s| {
            rewrite_in_place(
                &s.session_dir(COORD).join("ctx/record/holdings"),
                "abc1234",
                "abc1235",
            )
        }),
    ];
    for (label, change) in cases {
        let store = Store::new(Variant::Local);
        let (before, _) = token(&store, WORKER);
        change(&store);
        let (after, _) = token(&store, WORKER);
        assert_ne!(before, after, "{label}");
    }
}

#[test]
fn writes_outside_the_reads_inputs_leave_the_token() {
    type Change = fn(&Store);
    let cases: [(&str, Change); 5] = [
        ("a write to an unrelated session", |s| {
            append_transition(s, "execute-two-prs", "2026-11-01T10:00:00Z")
        }),
        (
            "a context key the section doesn't read, with no new event",
            |s| {
                fs::write(s.session_dir(WORKER).join("ctx/notes"), "rewritten notes\n").unwrap();
                fs::write(s.session_dir(WORKER).join("ctx/scratch"), "new key\n").unwrap();
            },
        ),
        (
            "a file in the session's directory the read doesn't open",
            |s| fs::write(s.session_dir(WORKER).join("extra.txt"), "x").unwrap(),
        ),
        ("the session's files replaced with identical bytes", |s| {
            replace_by_rename(&s.log(WORKER), "", "");
            replace_by_rename(&s.session_dir(WORKER).join("ctx/pr_url"), "", "");
            bump_mtime(&s.log(WORKER), 30);
        }),
        ("a final log line with no newline yet", |s| {
            append(
                &s.log(WORKER),
                r#"{"seq":9,"timestamp":"2026-11-01T10:00:00Z","#,
            )
        }),
    ];
    for (label, change) in cases {
        let store = Store::new(Variant::Local);
        let (before, _) = token(&store, WORKER);
        change(&store);
        let (after, _) = token(&store, WORKER);
        assert_eq!(before, after, "{label}");
    }
}

#[test]
fn a_byte_no_fact_prints_still_moves_the_token() {
    type Change = fn(&Store);
    let cases: [(&str, Change); 2] = [
        ("a same-size in-place rewrite of a log line", |s| {
            rewrite_in_place(&s.log(WORKER), "c4c200b8", "c4c200b9")
        }),
        ("a header rewritten by rename", |s| {
            replace_by_rename(
                &s.log(WORKER),
                "\"template_hash\":\"f",
                "\"template_hash\":\"e",
            )
        }),
    ];
    for (label, change) in cases {
        let store = Store::new(Variant::Local);
        let (before, a) = token(&store, WORKER);
        change(&store);
        let (after, b) = token(&store, WORKER);
        assert_ne!(before, after, "{label}");
        // So a token computed from the printed document can't pass.
        assert_eq!(without_volatile(&a), without_volatile(&b), "{label}");
    }
}

#[test]
fn completing_an_unfinished_line_moves_the_token() {
    let store = Store::new(Variant::Local);
    let line = event(
        9,
        "2026-11-01T10:00:00Z",
        "transitioned",
        json!({"from": "implementation", "to": "review", "condition_type": "auto"}),
    );
    let (head, tail) = line.split_at(40);
    let (t0, _) = token(&store, WORKER);
    append(&store.log(WORKER), head);
    let (t1, _) = token(&store, WORKER);
    assert_eq!(t0, t1, "an unfinished line isn't consumed");
    append(&store.log(WORKER), &format!("{tail}\n"));
    let (t2, doc) = token(&store, WORKER);
    assert_ne!(t1, t2, "a token over the whole file would have moved at t1");
    assert_eq!(fact(&doc, "state")["value"], "review");
}

#[test]
fn the_token_is_the_ledgers_hash_with_no_revision_or_time_in_it() {
    let store = Store::new(Variant::Local);
    let access = FixtureAccess::new(store.sessions());
    let reader = KotoReader::new(&access);
    let name = SessionName::new(WORKER).unwrap();
    let host = MachineCheck {
        machine_name: MACHINE,
        mirror: false,
    };
    assemble_section(&reader, &name, &host).unwrap();
    // The token's inputs are the kind, the arguments (the full mode's
    // among them the lists' normalized text) and the ledger: no
    // schema_revision, no read_at, no stat data.
    let lists = store.lists().load().lists.normalized_text();
    let lists =
        shirabe::dashboard::ledger::hex(&shirabe::dashboard::ledger::digest(lists.as_bytes()));
    let from_ledger = reader.ledger().change_token(
        "session",
        &[("session", WORKER), ("mode", "full"), ("lists", &lists)],
    );
    let (printed, _) = token(&store, WORKER);
    assert_eq!(from_ledger, printed);
}

#[test]
fn the_ledgers_paths_are_the_paths_the_stand_in_looked_up() {
    let store = Store::new(Variant::Local);
    for session in [
        WORKER,
        "execute-no-dispatcher",
        "design-hand-started",
        "execute-dedupe",
    ] {
        let access = FixtureAccess::new(store.sessions());
        let reader = KotoReader::new(&access);
        let name = SessionName::new(session).unwrap();
        let host = MachineCheck {
            machine_name: MACHINE,
            mirror: false,
        };
        assemble_section(&reader, &name, &host).unwrap();
        let looked: BTreeSet<String> = access
            .calls()
            .iter()
            .filter_map(|c| {
                ["read ", "absent ", "list ", "walk "]
                    .iter()
                    .find_map(|p| c.strip_prefix(p))
                    .map(str::to_string)
            })
            .collect();
        let ledger: BTreeSet<String> = reader.ledger().paths().into_iter().collect();
        assert_eq!(ledger, looked, "{session}");
    }
}

#[test]
fn production_and_stand_in_tokens_agree_with_an_absent_key_and_an_unfinished_line() {
    let store = Store::new(Variant::Local);
    assert!(!store.session_dir(WORKER).join("ctx/home_pr").exists());
    append(&store.log(WORKER), r#"{"seq":9,"timestamp":"#);
    // `token` asserts the two readers agree.
    let (_, doc) = token(&store, WORKER);
    assert_eq!(doc["complete"], true);
    for name in [
        "execute-no-dispatcher",
        "execute-malformed",
        "design-hand-started",
    ] {
        token(&store, name);
    }
}

// ---------------------------------------------------------------------------
// A change between the read and the recheck.
// ---------------------------------------------------------------------------

struct Torn {
    label: &'static str,
    session: &'static str,
    /// Applies the change under the sessions directory; returns the file
    /// whose time to set forward.
    apply: fn(&Path) -> Option<PathBuf>,
    /// Whether the document is torn.
    torn: bool,
    /// The one path the recheck re-hashes, relative to the sessions
    /// directory, if any.
    rehash: Option<&'static str>,
}

fn log_rel(name: &str) -> String {
    format!("{name}/koto-{name}.state.jsonl")
}

fn torn_cases() -> Vec<Torn> {
    vec![
        Torn {
            label: "an event appended to the log",
            session: WORKER,
            apply: |root| {
                let p = root.join(log_rel(WORKER));
                let line = event(9, "2026-11-01T10:00:00Z", "transitioned",
                    json!({"from": "implementation", "to": "review", "condition_type": "auto"}));
                append(&p, &format!("{line}\n"));
                Some(p)
            },
            torn: true,
            rehash: Some("execute-demo/koto-execute-demo.state.jsonl"),
        },
        Torn {
            label: "a same-size in-place rewrite of a read log line",
            session: WORKER,
            apply: |root| {
                let p = root.join(log_rel(WORKER));
                rewrite_in_place(&p, "c4c200b8", "c4c200b9");
                Some(p)
            },
            torn: true,
            rehash: Some("execute-demo/koto-execute-demo.state.jsonl"),
        },
        Torn {
            label: "a new pr_url value",
            session: WORKER,
            apply: |root| {
                let p = root.join("execute-demo/ctx/pr_url");
                fs::write(&p, "https://github.com/example/tools/pull/99\n").unwrap();
                Some(p)
            },
            torn: true,
            rehash: Some("execute-demo/ctx/pr_url"),
        },
        Torn {
            label: "a home_pr written where none was",
            session: WORKER,
            apply: |root| {
                let p = root.join("execute-demo/ctx/home_pr");
                fs::write(&p, "https://github.com/example/tools/pull/98\n").unwrap();
                Some(p)
            },
            torn: true,
            rehash: None,
        },
        Torn {
            label: "a new PLAN_DOC value",
            session: WORKER,
            apply: |root| {
                let p = root.join(log_rel(WORKER));
                rewrite_in_place(&p, "PLAN-x.md", "PLAN-y.md");
                Some(p)
            },
            torn: true,
            rehash: Some("execute-demo/koto-execute-demo.state.jsonl"),
        },
        Torn {
            label: "a changed dispatched-by link",
            session: WORKER,
            apply: |root| {
                let p = root.join(format!("execute-demo/ctx/koto/links/dispatched-by/{COORD}"));
                rewrite_in_place(&p, "fixture-workspace", "fixture-workspacf");
                Some(p)
            },
            torn: true,
            rehash: Some(
                "execute-demo/ctx/koto/links/dispatched-by/coordinate-roadmap-demo-20261101T000000Z",
            ),
        },
        Torn {
            label: "a dispatched-by link written where none was",
            session: "execute-no-dispatcher",
            apply: |root| {
                let dir = root.join("execute-no-dispatcher/ctx/koto/links/dispatched-by");
                fs::create_dir_all(&dir).unwrap();
                let body = format!(
                    r#"{{"v":1,"session":"{COORD}","at":"2026-11-01T10:00:00Z","via":"koto"}}"#
                );
                fs::write(dir.join(COORD), body).unwrap();
                None
            },
            torn: true,
            rehash: None,
        },
        Torn {
            label: "the header rewritten by rename",
            session: WORKER,
            apply: |root| {
                let p = root.join(log_rel(WORKER));
                replace_by_rename(&p, "\"template_hash\":\"f", "\"template_hash\":\"e");
                Some(p)
            },
            torn: true,
            rehash: Some("execute-demo/koto-execute-demo.state.jsonl"),
        },
        Torn {
            label: "a new verified head in the dispatcher's holdings",
            session: WORKER,
            apply: |root| {
                let p = root.join(format!("{COORD}/ctx/record/holdings"));
                rewrite_in_place(&p, "abc1234", "abc1235");
                Some(p)
            },
            torn: true,
            rehash: Some("coordinate-roadmap-demo-20261101T000000Z/ctx/record/holdings"),
        },
        Torn {
            label: "an unfinished last line appended",
            session: WORKER,
            apply: |root| {
                let p = root.join(log_rel(WORKER));
                append(&p, r#"{"seq":9,"timestamp":"#);
                Some(p)
            },
            torn: false,
            rehash: Some("execute-demo/koto-execute-demo.state.jsonl"),
        },
        Torn {
            label: "the log replaced with identical bytes",
            session: WORKER,
            apply: |root| {
                let p = root.join(log_rel(WORKER));
                replace_by_rename(&p, "", "");
                Some(p)
            },
            torn: false,
            rehash: Some("execute-demo/koto-execute-demo.state.jsonl"),
        },
        Torn {
            label: "nothing changed",
            session: WORKER,
            apply: |_| None,
            torn: false,
            rehash: None,
        },
    ]
}

fn assert_torn(doc: &Value, case: &Torn, via: &str) {
    if case.torn {
        assert_eq!(doc["complete"], false, "{via}: {}", case.label);
        let reasons = doc["incomplete_reasons"].as_array().unwrap();
        assert!(
            reasons.contains(&json!("changed during read")),
            "{via}: {}: {reasons:?}",
            case.label
        );
    } else {
        assert_eq!(doc["complete"], true, "{via}: {}", case.label);
        assert_eq!(
            doc["incomplete_reasons"],
            json!([]),
            "{via}: {}",
            case.label
        );
    }
}

#[test]
fn a_change_between_the_read_and_the_recheck_is_changed_during_read() {
    for case in torn_cases() {
        // Through the stand-in.
        let store = Store::new(Variant::Local);
        let apply = case.apply;
        let (run, calls) = store.stand_in(case.session, |access| {
            access.change_at_recheck(move |root| {
                if let Some(p) = apply(root) {
                    bump_mtime(&p, 10);
                }
            })
        });
        assert_eq!(run.exit, 0, "{}", case.label);
        let stand_in = run.doc();
        assert_torn(&stand_in, &case, "stand-in");

        let split = calls
            .iter()
            .position(|c| c == "recheck")
            .expect("a recheck");
        let (assembly, recheck) = (&calls[..split], &calls[split + 1..]);
        // Every assembly read made once: nothing re-read or retried.
        let unique: BTreeSet<&String> = assembly.iter().collect();
        assert_eq!(unique.len(), assembly.len(), "{}: {assembly:?}", case.label);
        // The recheck stats every ledger path.
        let looked: BTreeSet<String> = assembly
            .iter()
            .filter_map(|c| c.split_once(' ').map(|(_, p)| p.to_string()))
            .collect();
        let stated: BTreeSet<String> = recheck
            .iter()
            .filter_map(|c| c.strip_prefix("stat ").map(str::to_string))
            .collect();
        assert_eq!(stated, looked, "{}", case.label);
        // And re-hashes only the file whose stat moved.
        let hashed: Vec<&str> = recheck
            .iter()
            .filter_map(|c| c.strip_prefix("hash ").or_else(|| c.strip_prefix("list ")))
            .collect();
        let want: Vec<&str> = case.rehash.into_iter().collect();
        assert_eq!(hashed, want, "{}", case.label);

        // Through the production reader, with the hook.
        let store = Store::new(Variant::Local);
        let sessions = store.sessions();
        let mut hook = || {
            if let Some(p) = apply(&sessions) {
                bump_mtime(&p, 10);
            }
        };
        let run = store.production(case.session, &mut hook);
        assert_eq!(run.exit, 0, "{}", case.label);
        let production = run.doc();
        assert_torn(&production, &case, "production");
        assert_eq!(
            production["incomplete_reasons"], stand_in["incomplete_reasons"],
            "{}",
            case.label
        );
    }
}

// ---------------------------------------------------------------------------
// Nothing is written, run or fetched.
// ---------------------------------------------------------------------------

/// Every file and directory under `root`: each file's size, modification
/// time and SHA-256, each directory's modification time.
fn snapshot(root: &Path) -> BTreeMap<String, String> {
    fn walk(root: &Path, dir: &Path, out: &mut BTreeMap<String, String>) {
        let m = fs::symlink_metadata(dir).unwrap();
        let rel = dir.strip_prefix(root).unwrap().display().to_string();
        out.insert(
            format!("{rel}/"),
            format!("dir {} {}", m.mtime(), m.mtime_nsec()),
        );
        for e in fs::read_dir(dir).unwrap() {
            let p = e.unwrap().path();
            let m = fs::symlink_metadata(&p).unwrap();
            if m.is_dir() {
                walk(root, &p, out);
            } else {
                let sha = hex(&Sha256::digest(fs::read(&p).unwrap()));
                let rel = p.strip_prefix(root).unwrap().display().to_string();
                out.insert(
                    rel,
                    format!("{} {} {} {sha}", m.len(), m.mtime(), m.mtime_nsec()),
                );
            }
        }
    }
    let mut out = BTreeMap::new();
    walk(root, root, &mut out);
    out
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

/// Ten runs: eight sessions, an unknown name and an unreadable store.
fn ten_runs(store: &Store, proxy: bool) -> Vec<(i32, Value)> {
    let names = [
        WORKER,
        "design-hand-started",
        "execute-dedupe",
        "execute-no-dispatcher",
        "execute-malformed",
        "execute-empty-head",
        "execute-dispatched-no-pr",
        "execute-two-prs",
        "execute-nothing",
    ];
    let with_proxy = |cmd: &mut assert_cmd::Command| {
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
    };
    let mut out = Vec::new();
    for name in names {
        let mut cmd = store.command();
        with_proxy(&mut cmd);
        let o = cmd
            .args(["dashboard", "--session", name, "--json"])
            .output()
            .unwrap();
        out.push((
            o.status.code().unwrap(),
            serde_json::from_slice(&o.stdout).unwrap(),
        ));
    }
    let mut cmd = store.command();
    with_proxy(&mut cmd);
    let gone = store.base.join("no-root");
    let o = cmd
        .env("KOTO_HOME", &gone)
        .env("KOTO_SESSIONS_BASE", gone.join("sessions"))
        .args(["dashboard", "--session", WORKER, "--json"])
        .output()
        .unwrap();
    out.push((
        o.status.code().unwrap(),
        serde_json::from_slice(&o.stdout).unwrap(),
    ));
    out
}

fn git_status() -> String {
    let o = std::process::Command::new("git")
        .arg("-C")
        .arg(repo_root())
        .args(["status", "--porcelain", "--", "skills", "koto-templates"])
        .output()
        .unwrap();
    String::from_utf8(o.stdout).unwrap()
}

#[test]
fn the_store_is_byte_for_byte_unchanged_and_nothing_runs_or_reaches_the_network() {
    let git_before = git_status();
    for variant in [Variant::Local, Variant::Mirror, Variant::PreMigration] {
        let store = Store::new(variant);
        let before = snapshot(&store.root);
        let runs = ten_runs(&store, false);
        assert_eq!(
            snapshot(&store.root),
            before,
            "{variant:?}: the store changed"
        );
        assert_eq!(store.stub_calls(), "", "{variant:?}: a stand-in was called");

        let codes: Vec<i32> = runs.iter().map(|(c, _)| *c).collect();
        // On a mirror a malformed log can't show its machine, so its
        // session is an unknown name there.
        let malformed = if variant == Variant::Mirror { 4 } else { 0 };
        assert_eq!(codes, [0, 0, 0, 0, malformed, 0, 0, 0, 4, 3], "{variant:?}");
        assert_eq!(runs[8].1["code"], "unknown_name");
        assert_eq!(runs[9].1["code"], "store_unreadable");
        let want_store = if variant == Variant::Mirror {
            "local mirror"
        } else {
            "local"
        };
        assert_eq!(runs[0].1["store"], want_store, "{variant:?}");
        if variant == Variant::PreMigration {
            let head = &fact(&runs[0].1, "pull_requests")["value"][0]["verified_head"];
            assert_eq!(head["absent"], "not recorded");
        }

        // The same runs with the network blocked print the same documents.
        let blocked = ten_runs(&store, true);
        for (a, b) in runs.iter().zip(&blocked) {
            assert_eq!(a.0, b.0);
            assert_eq!(without_read_at(&a.1), without_read_at(&b.1), "{variant:?}");
        }
        assert_eq!(snapshot(&store.root), before, "{variant:?}");
    }
    assert_eq!(git_status(), git_before, "skills or templates changed");
}

// ---------------------------------------------------------------------------
// Unknown names.
// ---------------------------------------------------------------------------

fn error_doc(run: &Run, code: &str, exit: i32) -> Value {
    assert_eq!(run.code, exit, "stderr: {}", run.stderr);
    let doc = run.doc();
    assert_eq!(doc["code"], code);
    assert_eq!(
        Ordered::parse(&run.stdout).keys(),
        [
            "schema_version",
            "schema_revision",
            "kind",
            "read_at",
            "visibility",
            "code",
            "message"
        ]
    );
    assert_eq!(doc["kind"], "error");
    assert_eq!(doc["visibility"], "full");
    doc
}

/// An unknown_name document with the name and read_at taken out.
fn anonymous(doc: &Value, name: &str) -> Value {
    let mut d = without_read_at(doc);
    let m = d["message"].as_str().unwrap().replace(name, "N");
    d["message"] = Value::String(m);
    d
}

#[test]
fn an_absent_name_exits_4_with_unknown_name_naming_it() {
    let store = Store::new(Variant::Local);
    let doc = error_doc(&store.session("execute-nothing"), "unknown_name", 4);
    assert!(doc["message"]
        .as_str()
        .unwrap()
        .contains("\"execute-nothing\""));
}

#[test]
fn other_unknown_names_read_exactly_like_an_absent_one() {
    let local = Store::new(Variant::Local);
    let absent = anonymous(
        &error_doc(&local.session("execute-nothing"), "unknown_name", 4),
        "execute-nothing",
    );
    for name in ["my-stock-session", "execute-other-machine"] {
        let doc = error_doc(&local.session(name), "unknown_name", 4);
        assert_eq!(anonymous(&doc, name), absent, "{name}");
    }
    let mirror = Store::new(Variant::Mirror);
    let doc = error_doc(&mirror.session("execute-no-machine"), "unknown_name", 4);
    assert_eq!(anonymous(&doc, "execute-no-machine"), absent);
    // On a local store, a session that records no machine is this host's.
    assert_eq!(local.session("execute-no-machine").code, 0);
}

// ---------------------------------------------------------------------------
// An unreadable store.
// ---------------------------------------------------------------------------

#[test]
fn an_unreadable_store_root_exits_3_with_store_unreadable() {
    let store = Store::new(Variant::Local);
    fs::set_permissions(store.sessions(), fs::Permissions::from_mode(0o000)).unwrap();
    let run = store.session(WORKER);
    fs::set_permissions(store.sessions(), fs::Permissions::from_mode(0o755)).unwrap();
    error_doc(&run, "store_unreadable", 3);
}

#[test]
fn the_cloud_backend_with_no_local_mirror_exits_3_with_store_unreadable() {
    let store = Store::new(Variant::Mirror);
    fs::remove_dir_all(store.sessions()).unwrap();
    let doc = error_doc(&store.session(WORKER), "store_unreadable", 3);
    assert!(doc["message"].as_str().unwrap().contains("no local mirror"));
    // The same through KOTO_SESSION_BACKEND rather than the config.
    let other = Store::new(Variant::Local);
    fs::write(
        other.root.join("config.toml"),
        "[machine]\nid = \"5eed0001\"\n",
    )
    .unwrap();
    let away = other.base.join("elsewhere");
    fs::create_dir_all(&away).unwrap();
    let out = other
        .command()
        .env("KOTO_HOME", &away)
        .env("KOTO_SESSION_BACKEND", "cloud")
        .args(["dashboard", "--session", WORKER, "--json"])
        .output()
        .unwrap();
    let run = Run {
        code: out.status.code().unwrap(),
        stdout: out.stdout,
        stderr: String::from_utf8_lossy(&out.stderr).into_owned(),
    };
    error_doc(&run, "store_unreadable", 3);
}

#[test]
fn every_error_document_holds_exactly_its_seven_keys_in_order() {
    let store = Store::new(Variant::Local);
    error_doc(&store.session("execute-nothing"), "unknown_name", 4);
    error_doc(&store.run(&["dashboard", "--json"]), "usage", 2);
    let out = store
        .command()
        .env("KOTO_SESSIONS_BASE", store.base.join("missing"))
        .args(["dashboard", "--session", WORKER, "--json"])
        .output()
        .unwrap();
    let run = Run {
        code: out.status.code().unwrap(),
        stdout: out.stdout,
        stderr: String::new(),
    };
    error_doc(&run, "store_unreadable", 3);
}

// ---------------------------------------------------------------------------
// Usage errors.
// ---------------------------------------------------------------------------

/// The words of a message, split on anything but letters, digits, `-` and
/// `_`, so `n` matches a word `n` and not the `n` in `line`.
fn words(message: &str) -> BTreeSet<String> {
    message
        .split(|c: char| !(c.is_alphanumeric() || c == '-' || c == '_'))
        .filter(|w| !w.is_empty())
        .map(str::to_string)
        .collect()
}

#[test]
fn usage_errors_exit_2_and_never_repeat_an_argument() {
    let store = Store::new(Variant::Local);
    let lines: [&[&str]; 5] = [
        &["dashboard"],
        &["dashboard", "s", "--session", "n"],
        &["dashboard", "--session", "n", "--since", "9d"],
        &["dashboard", "--session", "n", "--limit", "5"],
        &["dashboard", "--session", "n", "--bogus"],
    ];
    for line in lines {
        let run = store.run(line);
        assert_eq!(run.code, 2, "{line:?}: {}", run.stderr);
        assert!(run.stdout.is_empty(), "{line:?}");

        let mut with_json = line.to_vec();
        with_json.push("--json");
        let run = store.run(&with_json);
        let doc = error_doc(&run, "usage", 2);
        let message = doc["message"].as_str().unwrap();
        let said = words(message);
        for arg in &with_json {
            assert!(
                !said.contains(*arg),
                "{line:?}: message repeats {arg}: {message}"
            );
        }
        for arg in &with_json[1..] {
            assert!(
                !run.stderr.contains(&format!(" {arg}")),
                "{line:?}: stderr {}",
                run.stderr
            );
        }
    }
    // Other commands keep their parse-error exit.
    assert_eq!(store.run(&["validate", "--bogus"]).code, 1);
    // Help still exits 0.
    assert_eq!(store.run(&["dashboard", "--help"]).code, 0);
}

// ---------------------------------------------------------------------------
// Names and paths from the store are data.
// ---------------------------------------------------------------------------

#[test]
fn path_shaped_names_exit_4_without_a_read() {
    let store = Store::new(Variant::Local);
    for name in ["../other", "a/b", "/tmp/x", "."] {
        let doc = error_doc(&store.session(name), "unknown_name", 4);
        assert_eq!(doc["code"], "unknown_name");
        let (run, calls) = store.stand_in(name, |_| {});
        assert_eq!(run.exit, 4);
        assert!(calls.is_empty(), "{name}: {calls:?}");
    }
}

#[test]
fn a_link_naming_a_path_is_unreadable_and_opens_nothing_for_it() {
    let store = Store::new(Variant::Local);
    let (run, calls) = store.stand_in("execute-bad-link", |_| {});
    assert_eq!(run.exit, 0);
    let doc = run.doc();
    let d = fact(&doc, "dispatcher");
    assert!(d["value"].is_null());
    assert_eq!(d["unreadable"], "key fails its schema");
    for c in calls.iter().filter(|c| c.contains(' ')) {
        let path = c.split_once(' ').map(|(_, p)| p).unwrap_or("");
        assert!(
            path.starts_with("execute-bad-link/"),
            "opened outside the session: {c}"
        );
        assert!(!path.contains(".."), "{c}");
    }
    assert!(!calls.iter().any(|c| c.contains("record/holdings")));
}

fn assert_no_leak(text: &str, store: &Store, extra: &[&str]) {
    let root = store.base.display().to_string();
    assert!(!text.contains(&root), "the store root leaked: {text}");
    assert!(
        !text.contains("/home/fixture-user"),
        "the home directory leaked"
    );
    for e in extra {
        assert!(!text.contains(e), "{e} leaked: {text}");
    }
}

#[test]
fn an_absolute_plan_doc_is_reduced_to_its_last_component() {
    let store = Store::new(Variant::Local);
    let run = store.session("execute-abs-plan");
    let doc = run.doc();
    let d = &fact(&doc, "documents")["value"][0];
    assert_eq!(d["path"]["value"], "PLAN-x.md");
    assert_eq!(d["path_reduced"], true);
    let mut all = Vec::new();
    strings(&doc, &mut all);
    assert!(
        !all.iter().any(|s| s.starts_with('/') || s.starts_with('~')),
        "{all:?}"
    );
    assert_no_leak(&run.text(), &store, &[]);
}

#[test]
fn a_symlinked_or_marked_malformed_log_leaks_nothing() {
    let store = Store::new(Variant::Local);
    let marker = "SECRET-MARKER-91c2";
    let outside = store.root.join("outside");
    fs::create_dir_all(&outside).unwrap();
    let header = json!({"schema_version": 1, "workflow": "execute-symlink", "template_hash": "0",
        "created_at": "2026-11-01T09:00:00Z", "session_id": "x", "template_name": marker});
    let init = event(
        1,
        "2026-11-01T09:00:01Z",
        "workflow_initialized",
        json!({"template_path": marker, "variables": {"PLAN_DOC": marker}, "machine": MACHINE}),
    );
    fs::write(outside.join("secret.jsonl"), format!("{header}\n{init}\n")).unwrap();
    let dir = store.session_dir("execute-symlink");
    fs::create_dir_all(&dir).unwrap();
    std::os::unix::fs::symlink("../../outside/secret.jsonl", store.log("execute-symlink")).unwrap();

    for (name, extra) in [
        ("execute-symlink", vec![marker, "outside", "secret"]),
        ("execute-malformed", vec!["MARKER-7f3a", "state.jsonl"]),
    ] {
        for json in [true, false] {
            let mut args = vec!["dashboard", "--session", name];
            if json {
                args.push("--json");
            }
            let run = store.run(&args);
            assert_eq!(run.code, 0, "{name}");
            if json {
                let doc: Value = serde_json::from_slice(&run.stdout).unwrap();
                assert_all_unreadable(&doc, "log malformed");
            } else {
                // The human print shows each fact's reason words instead.
                let text = run.text();
                for label in ["template", "state", "last write", "dispatcher"] {
                    let line = format!("\n{label}: unreadable: log malformed\n");
                    assert!(text.contains(&line), "{name}: {label}: {text}");
                }
            }
            assert_no_leak(&run.text(), &store, &extra);
            assert_no_leak(&run.stderr, &store, &extra);
        }
    }
    // An error document and stderr stay clean too.
    let run = store.session("execute-symlinx");
    assert_no_leak(&run.text(), &store, &[marker]);
    assert_no_leak(&run.stderr, &store, &[marker]);
}

// ---------------------------------------------------------------------------
// Published: one redaction per run, and the bytes are its JSON.
// ---------------------------------------------------------------------------

#[test]
fn each_run_redacts_once_and_prints_that_published_value() {
    let store = Store::new(Variant::Local);
    let cases: Vec<(&str, Lib)> = vec![
        ("session", store.production(WORKER, &mut || {})),
        (
            "unknown_name",
            store.production("execute-nothing", &mut || {}),
        ),
        (
            "unknown_name by shape",
            store.production("../x", &mut || {}),
        ),
        ("log missing", {
            let s = Store::new(Variant::Local);
            fs::remove_file(s.log(WORKER)).unwrap();
            s.production(WORKER, &mut || {})
        }),
    ];
    for (label, run) in &cases {
        assert_eq!(run.redacts, 1, "{label}");
        assert_eq!(Some(&run.stdout), run.published_bytes.as_ref(), "{label}");
    }
    // Usage: no --session.
    let before = shirabe::dashboard::redact::redact_calls();
    let o = shirabe::dashboard::run_in(
        &store.env(),
        &store.lists(),
        &shirabe::dashboard::Request {
            json: true,
            ..Default::default()
        },
        &mut || {},
    );
    assert_eq!(
        shirabe::dashboard::redact::redact_calls() - before,
        1,
        "usage"
    );
    assert_eq!(o.exit, 2);
    assert_eq!(o.stdout, serialized(o.published.as_ref().unwrap()));
    // store_unreadable.
    let mut env = store.env();
    env.sessions_base = Some(store.base.join("missing").display().to_string());
    let before = shirabe::dashboard::redact::redact_calls();
    let o = shirabe::dashboard::run_in(&env, &store.lists(), &request(WORKER), &mut || {});
    assert_eq!(
        shirabe::dashboard::redact::redact_calls() - before,
        1,
        "store_unreadable"
    );
    assert_eq!(o.exit, 3);
    assert_eq!(o.stdout, serialized(o.published.as_ref().unwrap()));
}
