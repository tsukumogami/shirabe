//! The reference page `docs/guides/dashboard-document.md` and the code that
//! emits the documents it describes, kept in step.
//!
//! The tests read the page's tables: the revision history, one field table
//! per object (in the order the page lists the fields) and one table per
//! closed list. They hold the code to them: the version and revision, each
//! closed-list enum in both directions, the raw bytes' first two keys, the
//! key order at every level of every kind, a walk of every key path, and the
//! hand-written goldens. The page is the source; nothing here regenerates
//! it or the goldens from the command's output.

mod dashboard_support;

use std::collections::BTreeSet;

use serde_json::Value;

use dashboard_support::*;
use shirabe::dashboard::schema::{
    AbsentReason, DocumentKind, EnvelopeVisibility, ErrorCode, IncompleteReason, Kind, ProducedKey,
    Relation, Source, Store as StoreKind, UnreadableReason, Visibility, SCHEMA_REVISION,
    SCHEMA_VERSION,
};

/// The rows of the first table after the heading `heading`, each a list of
/// trimmed cells with backticks taken off.
fn table(page: &str, heading: &str) -> Vec<Vec<String>> {
    let mut lines = page.lines().skip_while(|l| l.trim() != heading);
    assert!(lines.next().is_some(), "no heading {heading:?} on the page");
    let rows: Vec<Vec<String>> = lines
        .take_while(|l| !l.starts_with('#'))
        .filter(|l| l.starts_with('|'))
        .map(|l| {
            l.trim()
                .trim_matches('|')
                .split('|')
                .map(|c| c.trim().replace('`', ""))
                .collect()
        })
        .collect();
    assert!(rows.len() > 2, "no table under {heading:?}");
    rows[2..].to_vec()
}

/// The field tables, by the object they describe.
const ENVELOPE: &str = "### The envelope";
const SECTION: &str = "### The session section";
const FACT: &str = "### The fact object";
const DOC_ENTRY: &str = "### A document entry";
const PR_ENTRY: &str = "### A pull request entry";
const ERROR: &str = "## The error document";
const FIELD_TABLES: [&str; 6] = [ENVELOPE, SECTION, FACT, DOC_ENTRY, PR_ENTRY, ERROR];

fn first_column(rows: &[Vec<String>]) -> Vec<String> {
    rows.iter().map(|r| r[0].clone()).collect()
}

fn newest_revision(page: &str) -> u32 {
    table(page, "### Revision history")
        .iter()
        .map(|r| r[0].parse::<u32>().unwrap())
        .max()
        .unwrap()
}

/// The documents the walk covers: several sessions, between them every
/// object and most null shapes, and each error kind Step 1 emits.
fn documents() -> Vec<(String, Vec<u8>)> {
    let store = Store::new(Variant::Local);
    let mut out = Vec::new();
    for name in [
        WORKER,
        "design-hand-started",
        "execute-dedupe",
        "execute-abs-plan",
        "execute-bad-link",
        "execute-malformed",
        "execute-empty-head",
        "execute-nothing",
    ] {
        out.push((name.to_string(), store.session(name).stdout));
    }
    out.push(("usage".into(), store.run(&["dashboard", "--json"]).stdout));
    out.push((
        "usage from the parser".into(),
        store.run(&["dashboard", "--bogus", "--json"]).stdout,
    ));
    let o = store
        .command()
        .env("KOTO_SESSIONS_BASE", store.base.join("missing"))
        .args(["dashboard", "--session", WORKER, "--json"])
        .output()
        .unwrap();
    out.push(("store_unreadable".into(), o.stdout));
    out.extend(public_documents());
    out
}

/// `--public --json` through the binary.
fn public(store: &Store, name: &str) -> Vec<u8> {
    store
        .run(&["dashboard", "--session", name, "--json", "--public"])
        .stdout
}

/// The `--public` documents: a session shown whole, a session with its
/// dispatcher and verified head withheld, and the `unknown_name` a session
/// that isn't public reads as.
fn public_documents() -> Vec<(String, Vec<u8>)> {
    let store = Store::new(Variant::Local);
    public_fixture(&store);
    vec![
        ("public execute-demo".into(), public(&store, WORKER)),
        ("public withheld".into(), public(&store, WITHHELD)),
        (
            "public unknown_name".into(),
            public(&store, "execute-private"),
        ),
    ]
}

#[test]
fn the_revision_is_the_pages_newest_row_and_its_largest_since_revision() {
    let page = page();
    let newest = newest_revision(&page);
    assert_eq!(newest, SCHEMA_REVISION);
    let mut largest = 0;
    for heading in FIELD_TABLES {
        for row in table(&page, heading) {
            let since: u32 = row[2]
                .parse()
                .unwrap_or_else(|_| panic!("{heading}: {row:?}"));
            assert!(since >= 1 && since <= newest, "{heading}: {row:?}");
            largest = largest.max(since);
        }
    }
    assert_eq!(largest, SCHEMA_REVISION);
}

/// The values of a closed-list table on the page.
fn list(page: &str, name: &str) -> Vec<String> {
    first_column(&table(page, &format!("### {name}")))
}

fn same_both_ways(page: &str, name: &str, code: &[&str]) {
    let on_page: BTreeSet<String> = list(page, name).into_iter().collect();
    let in_code: BTreeSet<String> = code.iter().map(|s| s.to_string()).collect();
    assert_eq!(on_page, in_code, "{name}");
    assert_eq!(list(page, name).len(), code.len(), "{name}: a repeated row");
}

#[test]
fn each_closed_list_matches_its_page_table_both_ways() {
    let page = page();
    macro_rules! check {
        ($name:literal, $ty:ty) => {
            let code: Vec<&str> = <$ty>::ALL.iter().map(|v| v.as_str()).collect();
            same_both_ways(&page, $name, &code);
        };
    }
    check!("Kinds", Kind);
    check!("Sources", Source);
    check!("Absent reasons", AbsentReason);
    check!("Unreadable reasons", UnreadableReason);
    check!("Incomplete reasons", IncompleteReason);
    check!("Produced keys", ProducedKey);
    check!("Document kinds", DocumentKind);
    check!("Relations", Relation);
    check!("Section visibility values", Visibility);
    check!("Envelope visibility values", EnvelopeVisibility);
    check!("Stores", StoreKind);
    check!("Error codes", ErrorCode);
}

#[test]
fn the_page_lists_exactly_the_six_error_codes_with_their_exits() {
    let page = page();
    let rows = table(&page, "### Error codes");
    assert_eq!(rows.len(), 6);
    for code in ErrorCode::ALL {
        let row = rows
            .iter()
            .find(|r| r[0] == code.as_str())
            .unwrap_or_else(|| panic!("{} isn't on the page", code.as_str()));
        assert_eq!(row[1], code.exit().to_string(), "{}", code.as_str());
    }
}

#[test]
fn the_page_states_the_additive_rule_and_the_four_reader_rules() {
    let page = page();
    for phrase in [
        "An additive change adds a field, or adds a value to one of the closed lists",
        "It never removes, renames or retypes a field",
        "keeps the major and raises the revision; any\nother change raises the major",
        "1. Pin the major.",
        "2. Ignore a field you don't know.",
        "3. Never act on a closed-list value you don't know as if it were one you do.",
        "4. Compare `schema_revision` to tell whether the shape changed",
    ] {
        assert!(page.contains(phrase), "the page doesn't say: {phrase}");
    }
    let lower = page.to_lowercase();
    for word in [
        "robust",
        "leverage",
        "comprehensive",
        "holistic",
        "facilitate",
        "tier",
    ] {
        assert!(!lower.contains(word), "the page uses {word:?}");
    }
    assert!(!page.contains("wip/"));
}

#[test]
fn the_readme_links_the_page() {
    let readme = std::fs::read_to_string(repo_root().join("README.md")).unwrap();
    assert!(readme.contains("](docs/guides/dashboard-document.md)"));
}

#[test]
fn raw_bytes_begin_with_the_version_and_the_pages_revision() {
    let prefix = format!(
        "{{\"schema_version\":\"{SCHEMA_VERSION}\",\"schema_revision\":{},",
        newest_revision(&page())
    );
    for (label, bytes) in documents() {
        let text = String::from_utf8(bytes).unwrap();
        assert!(text.starts_with(&prefix), "{label}: {text}");
    }
}

#[test]
fn the_page_lists_the_envelope_in_the_designs_order() {
    let page = page();
    assert_eq!(
        first_column(&table(&page, ENVELOPE)),
        [
            "schema_version",
            "schema_revision",
            "kind",
            "read_at",
            "change_token",
            "host",
            "store",
            "visibility",
            "complete",
            "sessions_not_read",
            "incomplete_reasons",
            "session"
        ]
    );
}

/// The closed list a field row's type names (`..., from <List>, ...`).
fn named_list(ty: &str) -> Option<String> {
    let at = ty.find("from ")?;
    let rest = &ty[at + 5..];
    Some(rest.split(',').next().unwrap().trim().to_string())
}

struct Walk<'a> {
    page: &'a str,
    paths: BTreeSet<String>,
}

impl Walk<'_> {
    fn in_list(&self, list_name: &str, v: &Ordered, at: &str) {
        let values = list(self.page, list_name);
        let items: Vec<&Value> = match v {
            Ordered::Array(a) => a.iter().map(Ordered::scalar).collect(),
            Ordered::Scalar(Value::Null) => Vec::new(),
            other => vec![other.scalar()],
        };
        for item in items {
            let s = item.as_str().unwrap_or_else(|| panic!("{at}: {item}"));
            assert!(
                values.iter().any(|x| x == s),
                "{at}: {s:?} isn't in {list_name}"
            );
        }
    }

    /// Walk `v` as the object the field table `heading` describes.
    fn object(&mut self, v: &Ordered, heading: &str, at: &str) {
        let rows = table(self.page, heading);
        let listed: Vec<&str> = rows.iter().map(|r| r[0].as_str()).collect();
        assert_eq!(
            v.keys(),
            listed,
            "{at}: keys in the page's order ({heading})"
        );
        for row in &rows {
            let (key, ty, meaning) = (&row[0], &row[1], &row[3]);
            assert!(!ty.is_empty() && !meaning.is_empty(), "{heading}: {key}");
            let path = format!("{at}.{key}");
            self.paths.insert(path.clone());
            self.field(v.get(key), ty, &path);
        }
    }

    fn field(&mut self, v: &Ordered, ty: &str, at: &str) {
        if ty.starts_with("fact") {
            self.object(v, FACT, at);
            self.value(v.get("value"), ty, &format!("{at}.value"));
        } else {
            self.value(v, ty, at);
        }
    }

    fn value(&mut self, v: &Ordered, ty: &str, at: &str) {
        if v.is_null() {
            return;
        }
        if let Some(l) = named_list(ty) {
            self.in_list(&l, v, at);
        }
        if ty.contains("the session section") {
            self.object(v, SECTION, at);
        } else if ty.contains("array of document entries") {
            for item in v.items() {
                self.object(item, DOC_ENTRY, &format!("{at}[]"));
            }
        } else if ty.contains("array of pull request entries") {
            for item in v.items() {
                self.object(item, PR_ENTRY, &format!("{at}[]"));
            }
        }
        if ty.contains("boolean") && !ty.starts_with("fact") {
            assert!(v.scalar().is_boolean(), "{at}");
        }
        if ty.starts_with("integer") {
            assert!(v.scalar().is_u64(), "{at}");
        }
    }
}

#[test]
fn emitted_keys_follow_the_page_tables_at_every_level_and_every_key_path_is_on_the_page() {
    let page = page();
    let mut walk = Walk {
        page: &page,
        paths: BTreeSet::new(),
    };
    for (label, bytes) in documents() {
        let doc = Ordered::parse(&bytes);
        let heading = if doc.get("kind").scalar() == "error" {
            ERROR
        } else {
            ENVELOPE
        };
        walk.object(&doc, heading, &label);
    }
    // The walk reached every object the page describes.
    for path in [
        "execute-demo.session.documents.value[].path.source",
        "execute-demo.session.pull_requests.value[].verified_head.recorded_at",
        "execute-demo.session.pull_requests.value[].merged.absent",
        "execute-malformed.session.template.unreadable",
        "usage.message",
        "public withheld.session.dispatcher.recorded_at",
        "public withheld.session.pull_requests.value[].verified_head.source",
        "public unknown_name.visibility",
    ] {
        assert!(walk.paths.contains(path), "the walk missed {path}");
    }
}

#[test]
fn each_kind_matches_its_golden_once_read_at_and_change_token_are_masked() {
    let store = Store::new(Variant::Local);
    let session = String::from_utf8(store.session(WORKER).stdout).unwrap();
    assert_eq!(masked(&session), golden("session-execute-demo.json"));

    let unknown = String::from_utf8(store.session("execute-nothing").stdout).unwrap();
    assert_eq!(masked(&unknown), golden("error-unknown_name.json"));

    for args in [
        &["dashboard", "--json"][..],
        &["dashboard", "--since", "9d", "--json"],
    ] {
        let usage = String::from_utf8(store.run(args).stdout).unwrap();
        assert_eq!(masked(&usage), golden("error-usage.json"), "{args:?}");
    }

    let o = store
        .command()
        .env("KOTO_SESSIONS_BASE", store.base.join("missing"))
        .args(["dashboard", "--session", WORKER, "--json"])
        .output()
        .unwrap();
    let unreadable = String::from_utf8(o.stdout).unwrap();
    assert_eq!(masked(&unreadable), golden("error-store_unreadable.json"));
}

#[test]
fn each_public_document_matches_its_golden_once_read_at_and_change_token_are_masked() {
    let store = Store::new(Variant::Local);
    public_fixture(&store);
    let text = |name: &str| String::from_utf8(public(&store, name)).unwrap();
    assert_eq!(
        masked(&text(WORKER)),
        golden("session-public-execute-demo.json")
    );
    assert_eq!(
        masked(&text(WITHHELD)),
        golden("session-public-withheld.json")
    );
    for name in ["execute-private", "execute-other", MISSING] {
        assert_eq!(
            masked(&text(name)),
            golden("error-public-unknown_name.json"),
            "{name}"
        );
    }
}

#[test]
fn two_runs_over_the_unchanged_fixture_are_byte_identical_without_read_at() {
    let store = Store::new(Variant::Local);
    for name in [WORKER, "design-hand-started", "execute-nothing"] {
        let a = String::from_utf8(store.session(name).stdout).unwrap();
        let b = String::from_utf8(store.session(name).stdout).unwrap();
        assert_eq!(mask_key(&a, "read_at"), mask_key(&b, "read_at"), "{name}");
    }
}
