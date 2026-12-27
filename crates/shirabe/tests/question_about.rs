//! What an ask is about: `raise --about`, and the note `pending`, `render` and
//! `recheck` give on what became of it. GitHub is a stand-in `gh` named by
//! `GH`: it logs each call, prints `gh.json` and exits with `gh.exit`.

#[path = "question_support/mod.rs"]
mod question_support;

use question_support::*;
use serde_json::{json, Value};

const PR: &str = "https://github.com/acme/widgets/pull/12";

struct Case {
    s: Standin,
    gh: String,
}

impl Case {
    fn new() -> Case {
        use std::os::unix::fs::PermissionsExt;
        let s = Standin::new();
        s.fleet_koto();
        let root = s.root.display().to_string();
        let gh = s.file(
            "gh",
            format!(
                "#!/bin/sh\nprintf '%s\\n' \"$*\" >> {root}/gh.log\n[ -f {root}/gh.hang ] && exec sleep 30\ncat {root}/gh.json\necho \"gh: stand-in error\" >&2\nexit \"$(cat {root}/gh.exit 2>/dev/null || echo 0)\"\n"
            ),
        );
        std::fs::set_permissions(&gh, std::fs::Permissions::from_mode(0o755)).unwrap();
        Case { s, gh }
    }

    fn run(&self, args: &[&str]) -> Value {
        let out = self
            .s
            .cmd(args)
            .env("GH", &self.gh)
            .assert()
            .success()
            .get_output()
            .clone();
        json(&out.stdout)
    }

    fn pending(&self) -> Value {
        self.run(&["pending", "--in", "manager"])
    }

    /// GitHub's answer for the references of one request, in order.
    fn github(&self, states: &[Value]) {
        let data: serde_json::Map<String, Value> = states
            .iter()
            .enumerate()
            .map(|(i, v)| (format!("a{i}"), json!({"issueOrPullRequest": v})))
            .collect();
        self.s.file("gh.json", json!({"data": data}).to_string());
    }

    fn gh_calls(&self) -> Vec<String> {
        std::fs::read_to_string(self.s.root.join("gh.log"))
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    /// How many times koto was asked for the records of a session that
    /// raised an ask. The listing reads its own session's for other parts.
    fn list_calls(&self) -> usize {
        let log = self.s.log();
        log.iter()
            .filter(|l| l.starts_with("decisions list "))
            .filter(|l| !l.starts_with("decisions list manager "))
            .count()
    }

    /// Asks raised in `worker` for the owner, each with its evidence.
    fn asks(&self, evidence: &[&[&str]]) -> Vec<String> {
        let mut ids = Vec::new();
        let mut items = Vec::new();
        let mut recorded = Vec::new();
        for (i, ev) in evidence.iter().enumerate() {
            let id = format!("{:012}", i + 1);
            let identity = self.s.serve("worker", &id, &stored_of(&good()), "");
            items.push(item(&identity, "worker", "this-host", "person:owner"));
            recorded.push(entry("worker", &id, ev));
            ids.push(identity);
        }
        self.s.fleet(None, &items, &[]);
        self.records("worker", &recorded);
        ids
    }

    fn records(&self, session: &str, entries: &[Value]) {
        self.s.write(
            &format!("list/{session}"),
            json!({"v": 1, "session": session, "decisions": entries}).to_string(),
        );
    }

    /// Every file kept under `sub`, parsed, with its path.
    fn kept(&self, sub: &str) -> Vec<(std::path::PathBuf, Value)> {
        let dir = self.s.root.join("state/shirabe").join(sub);
        let Ok(d) = std::fs::read_dir(dir) else {
            return Vec::new();
        };
        d.map(|e| e.unwrap().path())
            .map(|p| {
                let v = json(&std::fs::read(&p).unwrap());
                (p, v)
            })
            .collect()
    }

    /// Set when the one kept state was read.
    fn read_at(&self, at: &str) {
        let (path, mut v) = self.kept("about-states").remove(0);
        v["at"] = json!(at);
        std::fs::write(path, v.to_string()).unwrap();
    }
}

fn entry(session: &str, id: &str, evidence: &[&str]) -> Value {
    let ev: Vec<Value> = evidence
        .iter()
        .map(|v| json!({"kind": "pointer", "value": v}))
        .collect();
    json!({
        "id": id,
        "session": session,
        "status": "in-effect",
        "decision": {"id": id, "session": {"id": format!("sid-{session}"), "name": session}, "evidence": ev}
    })
}

fn pr(state: &str) -> Value {
    json!({"__typename": "PullRequest", "pull": state})
}

fn minutes_ago(n: i64) -> String {
    shirabe::dashboard::time::Timestamp::now()
        .plus_seconds(-60 * n)
        .to_rfc3339()
}

fn named(url: &str) -> String {
    format!("about:{url}")
}

/// The listing less its notes: what must be the same whatever became of the
/// references.
fn without_notes(mut p: Value) -> Value {
    for part in ["questions", "needs", "met", "held"] {
        for q in p[part].as_array_mut().unwrap() {
            let o = q.as_object_mut().unwrap();
            o.remove("about");
            o.get_mut("untrusted")
                .unwrap()
                .as_array_mut()
                .unwrap()
                .retain(|u| u != "about");
        }
    }
    p
}

#[test]
fn raise_stores_the_reference_and_the_listing_needs_no_further_koto_read() {
    let c = Case::new();
    undecided_attempt(&c.s, "worker");
    let content = c.s.file("content.json", good().to_string());
    let raised = c.run(&[
        "raise",
        "--in",
        "worker",
        "--content",
        &content,
        "--attempt",
        "000000000001",
        "--to",
        "person:owner",
        "--about",
        PR,
    ]);
    assert_eq!(raised["about"], json!(PR));
    let record = c.s.rawlog();
    let record = record
        .iter()
        .find(|l| l.starts_with("decisions record"))
        .unwrap();
    assert!(
        record.contains(&format!(" --evidence=about:{PR} ")),
        "{record}"
    );

    let identity = raised["identity"].as_str().unwrap().to_string();
    c.s.fleet(
        None,
        &[item(&identity, "worker", "this-host", "person:owner")],
        &[],
    );
    c.github(&[pr("MERGED")]);
    let p = c.pending();
    assert_eq!(p["questions"][0]["about"]["result"], json!("merged"));
    assert_eq!(c.list_calls(), 0, "{:?}", c.s.log());
}

#[test]
fn raise_refuses_a_reference_that_is_not_a_whole_url_and_records_nothing() {
    let c = Case::new();
    undecided_attempt(&c.s, "worker");
    let content = c.s.file("content.json", good().to_string());
    for bad in ["acme/widgets#12", "#12", "https://github.com/acme/widgets"] {
        let out =
            c.s.cmd(&[
                "raise",
                "--in",
                "worker",
                "--content",
                &content,
                "--attempt",
                "000000000001",
                "--about",
                bad,
            ])
            .assert()
            .code(1)
            .get_output()
            .clone();
        assert_eq!(json(&out.stdout)["error"]["field"], json!("about"), "{bad}");
    }
    assert!(c.s.writes().is_empty());
}

#[test]
fn a_merged_reference_is_a_note_and_the_ask_stays_where_it_was() {
    let c = Case::new();
    let ids = c.asks(&[&[&named(PR)], &[]]);
    c.github(&[pr("OPEN")]);
    let open = c.pending();
    for (path, _) in c.kept("about-states") {
        std::fs::remove_file(path).unwrap();
    }
    c.github(&[pr("MERGED")]);
    let merged = c.pending();

    let of = |p: &Value, i: usize| {
        let qs = p["questions"].as_array().unwrap().clone();
        qs.into_iter()
            .find(|q| q["identity"] == json!(ids[i]))
            .unwrap()
    };
    assert_eq!(of(&open, 0)["about"]["result"], json!("open"));
    let note = &of(&merged, 0)["about"];
    assert_eq!(note["result"], json!("merged"));
    assert_eq!(note["url"], json!(PR));
    let at = note["read_at"].as_str().unwrap();
    assert!(note["note"].as_str().unwrap().contains(at), "{note}");
    assert!(of(&merged, 0)["untrusted"]
        .as_array()
        .unwrap()
        .contains(&json!("about")));
    assert_eq!(of(&merged, 1)["about"], Value::Null);
    assert_eq!(without_notes(open), without_notes(merged));
    assert!(c.s.writes().is_empty());
}

#[test]
fn what_an_ask_names_is_read_once_and_naming_nothing_is_kept_too() {
    let c = Case::new();
    c.asks(&[&[&named(PR)], &[], &["about:acme/widgets#12"]]);
    c.github(&[pr("OPEN")]);
    c.pending();
    assert_eq!(c.list_calls(), 1, "one read for the session's three asks");
    let p = c.pending();
    assert_eq!(c.list_calls(), 1);
    assert_eq!(c.gh_calls().len(), 1, "an open result stands for a while");
    let results: Vec<&Value> = p["questions"]
        .as_array()
        .unwrap()
        .iter()
        .map(|q| &q["about"]["result"])
        .collect();
    assert_eq!(results, [&json!("open"), &Value::Null, &json!("unusable")]);
}

#[test]
fn a_reference_reaches_github_only_as_variables() {
    let c = Case::new();
    let issue = "https://github.com/acme/gadgets/issues/7";
    c.asks(&[
        &[&named(PR)],
        &[&named(issue)],
        &[&named(PR)],
        &["about:https://github.com/a/b\"){x}/pull/1"],
    ]);
    c.github(&[
        pr("OPEN"),
        json!({"__typename": "Issue", "issue": "CLOSED"}),
    ]);
    let p = c.pending();
    let calls = c.gh_calls();
    assert_eq!(calls.len(), 1, "{calls:?}");
    let (query, variables) = calls[0].split_once(" -f o0=").unwrap();
    assert!(!query.contains("acme") && !query.contains("{x}"), "{query}");
    assert_eq!(
        variables,
        "acme -f r0=widgets -F n0=12 -f o1=acme -f r1=gadgets -F n1=7"
    );
    let results: Vec<&str> = p["questions"]
        .as_array()
        .unwrap()
        .iter()
        .map(|q| q["about"]["result"].as_str().unwrap())
        .collect();
    assert_eq!(results, ["open", "closed", "open", "unusable"]);
    let note = p["questions"][3]["about"]["note"].as_str().unwrap();
    assert!(note.starts_with("no usable reference"), "{note}");
}

#[test]
fn a_failed_github_read_says_so_and_changes_nothing_else() {
    let c = Case::new();
    c.asks(&[&[&named(PR)], &[]]);
    c.github(&[pr("OPEN")]);
    let good = without_notes(c.pending());
    let cases: [(&str, &str); 3] = [
        ("not json", "1"),
        ("{\"data\":null,\"errors\":[]}", "0"),
        (
            "{\"data\":{\"a0\":null},\"errors\":[{\"path\":[\"a0\"],\"message\":\"Could not resolve\"}]}",
            "1",
        ),
    ];
    for (body, exit) in cases {
        for (path, _) in c.kept("about-states") {
            std::fs::remove_file(path).unwrap();
        }
        c.s.file("gh.json", body);
        c.s.file("gh.exit", exit);
        let p = c.pending();
        let note = p["questions"][0]["about"].clone();
        assert_eq!(note["result"], json!("unread"), "{note}");
        assert!(note["error"].is_string(), "{note}");
        let words = note["note"].as_str().unwrap();
        assert!(words.contains("couldn't be read (tried "), "{words}");
        assert!(!words.contains(" is open"), "{words}");
        assert_eq!(p["listing"], json!("complete"));
        assert_eq!(without_notes(p), good);
    }
    // Kept for a few minutes, so every session doesn't try again at once.
    let before = c.gh_calls().len();
    c.pending();
    assert_eq!(c.gh_calls().len(), before);
}

#[test]
fn one_failed_reference_leaves_the_others_read() {
    let c = Case::new();
    let gone = "https://github.com/acme/widgets/pull/99999";
    c.asks(&[&[&named(PR)], &[&named(gone)]]);
    c.s.file(
        "gh.json",
        json!({
            "data": {"a0": {"issueOrPullRequest": pr("MERGED")}, "a1": {"issueOrPullRequest": null}},
            "errors": [{"path": ["a1", "issueOrPullRequest"], "message": "Could not resolve"}]
        })
        .to_string(),
    );
    c.s.file("gh.exit", "1");
    let p = c.pending();
    assert_eq!(p["questions"][0]["about"]["result"], json!("merged"));
    assert_eq!(p["questions"][1]["about"]["result"], json!("unread"));
    assert_eq!(
        p["questions"][1]["about"]["error"],
        json!("Could not resolve")
    );
}

#[test]
fn a_github_read_that_hangs_is_stopped_and_the_listing_still_comes() {
    let c = Case::new();
    c.asks(&[&[&named(PR)]]);
    c.github(&[pr("OPEN")]);
    c.s.file("gh.hang", "");
    let start = std::time::Instant::now();
    let p = c.pending();
    assert!(start.elapsed().as_secs() < 15, "{:?}", start.elapsed());
    assert_eq!(p["listing"], json!("complete"));
    assert_eq!(p["questions"][0]["about"]["result"], json!("unread"));
}

#[test]
fn a_failed_koto_read_is_unknown_never_none_and_is_not_kept() {
    let c = Case::new();
    c.asks(&[&[&named(PR)]]);
    c.github(&[pr("MERGED")]);
    c.s.write("fail", "decisions list worker|store_busy|the store is busy");
    let p = c.pending();
    let note = &p["questions"][0]["about"];
    assert_eq!(note["result"], json!("unknown"));
    assert!(note["note"].as_str().unwrap().contains("the store is busy"));
    assert_eq!(p["listing"], json!("complete"));
    assert!(c.gh_calls().is_empty());
    c.s.write("fail", "");
    let p = c.pending();
    assert_eq!(p["questions"][0]["about"]["result"], json!("merged"));
}

#[test]
fn an_ask_from_another_machine_says_its_reference_cannot_be_read_here() {
    let c = Case::new();
    let identity = "sid-far/000000000001";
    c.s.fleet(
        None,
        &[item(identity, "far", "build-02", "person:owner")],
        &[],
    );
    let p = c.pending();
    let q = &p["questions"][0];
    assert!(q["history_error"].is_string(), "{q}");
    assert_eq!(q["about"]["result"], json!("unknown"));
    let note = q["about"]["note"].as_str().unwrap();
    assert!(note.contains("can't be read here"), "{note}");
    assert_eq!(c.list_calls(), 0);
}

#[test]
fn only_a_merge_is_kept_for_good() {
    let old = "2020-01-01T00:00:00Z";
    for (state, reads) in [("MERGED", 1), ("CLOSED", 2), ("OPEN", 2)] {
        let c = Case::new();
        c.asks(&[&[&named(PR)]]);
        c.github(&[pr(state)]);
        c.pending();
        c.read_at(old);
        let p = c.pending();
        assert_eq!(c.gh_calls().len(), reads, "{state}");
        if state == "MERGED" {
            assert_eq!(p["questions"][0]["about"]["read_at"], json!(old));
        }
    }
    // A read dated ahead of the clock can't be aged, so it doesn't stand.
    let c = Case::new();
    c.asks(&[&[&named(PR)]]);
    c.github(&[pr("OPEN")]);
    c.pending();
    c.read_at("2999-01-01T00:00:00Z");
    c.pending();
    assert_eq!(c.gh_calls().len(), 2);
}

#[test]
fn a_kept_file_that_is_not_in_the_form_shirabe_writes_is_read_again() {
    let c = Case::new();
    c.asks(&[&[&named(PR)]]);
    c.github(&[pr("OPEN")]);
    c.pending();
    let (path, mut v) = c.kept("about-refs").remove(0);
    v["about"] = json!("https://evil.example/acme/widgets/pull/12");
    std::fs::write(path, v.to_string()).unwrap();
    let p = c.pending();
    assert_eq!(p["questions"][0]["about"]["url"], json!(PR));
    assert_eq!(c.list_calls(), 2);
}

#[test]
fn past_fifty_references_the_rest_say_they_were_not_read() {
    let c = Case::new();
    let urls: Vec<String> = (1..=51)
        .map(|n| named(&format!("https://github.com/acme/widgets/pull/{n}")))
        .collect();
    let refs: Vec<[&str; 1]> = urls.iter().map(|u| [u.as_str()]).collect();
    let evidence: Vec<&[&str]> = refs.iter().map(|r| r.as_slice()).collect();
    c.asks(&evidence);
    c.github(&vec![pr("OPEN"); 50]);
    let p = c.pending();
    let qs = p["questions"].as_array().unwrap();
    assert_eq!(qs.len(), 51);
    assert_eq!(c.gh_calls().len(), 1);
    let unread: Vec<&Value> = qs
        .iter()
        .filter(|q| q["about"]["result"] == json!("unread"))
        .collect();
    assert_eq!(unread.len(), 1);
    assert_eq!(unread[0]["about"]["read_at"], Value::Null);
}

#[test]
fn render_gives_the_note_beside_a_prompt_it_leaves_alone() {
    let c = Case::new();
    let ids = c.asks(&[&[&named(PR)]]);
    let person = ["render", "--person", "owner", "--in", "manager"];
    c.github(&[pr("OPEN")]);
    let open = c.run(&person);
    for (path, _) in c.kept("about-states") {
        std::fs::remove_file(path).unwrap();
    }
    c.github(&[pr("MERGED")]);
    let merged = c.run(&person);
    assert_eq!(merged["listed"][0]["about"]["result"], json!("merged"));
    assert_eq!(open["prompts"], merged["prompts"]);
    assert_eq!(merged["prompts"].as_array().unwrap().len(), 1);

    // Naming the question gives the same bytes whenever it runs: no note.
    let calls = c.gh_calls().len();
    let named = c.run(&["render", &ids[0]]);
    assert!(named.get("about").is_none());
    assert_eq!(c.gh_calls().len(), calls);
}

/// A need raised in `worker` for the owner, its words `label`.
fn need(c: &Case, label: &str, evidence: &[&str]) -> String {
    let mut v = good();
    let o = v.as_object_mut().unwrap();
    o.insert("need".into(), json!("reserved-step"));
    o.insert("needed".into(), json!("Merge it."));
    o.insert("label".into(), json!(label));
    let identity = c.s.serve("worker", "000000000007", &stored_of(&v), "");
    c.s.fleet(
        None,
        &[item(&identity, "worker", "this-host", "person:owner")],
        &[],
    );
    c.s.write(
        "open-person.json",
        json!({"v": 1, "questions": [{"identity": identity, "session": "worker", "id": "000000000007"}]})
            .to_string(),
    );
    c.records("worker", &[entry("worker", "000000000007", evidence)]);
    identity
}

#[test]
fn a_reserved_step_need_is_checked_and_withdrawn_as_before() {
    let c = Case::new();
    let identity = need(&c, &format!("reserved-step merge {PR}"), &[]);
    let p = c.pending();
    assert_eq!(p["needs"][0]["check"], json!("pull-request-merged"));
    assert_eq!(p["needs"][0]["confirmed"], Value::Null);
    assert_eq!(p["needs"][0]["about"], Value::Null);
    assert!(c.gh_calls().is_empty(), "a listing never runs a need check");

    // Not merged: the need is put to the person, its check saying so.
    c.s.file("gh.json", "false\n");
    let r = c.run(&["render", "--need", &identity]);
    assert_eq!(r["need_check"]["result"], json!("open"));
    assert_eq!(r["about"], Value::Null);

    // Merged: `recheck` withdraws it.
    c.s.file("gh.json", "true\n");
    c.s.write("fail", "decisions moot|standin_moot|no moot here");
    let r = c.run(&["recheck", "--in", "worker"]);
    assert_eq!(r["needs"][0]["result"], json!("met"));
    assert_eq!(r["needs"][0]["withdrawn"], json!(false));
    assert!(c.s.log().iter().any(|l| l.starts_with("decisions moot")));
    assert_eq!(r["asks"], json!([]));
    assert_eq!(r["asks_error"], Value::Null);

    // koto stores the moot and doesn't count it: not withdrawn either.
    c.s.write("fail", "");
    c.s.write("counts", "false");
    let r = c.run(&["recheck", "--in", "worker"]);
    assert_eq!(r["needs"][0]["result"], json!("met"));
    assert_eq!(r["needs"][0]["withdrawn"], json!(false));
    let why = r["needs"][0]["withdraw_error"].as_str().unwrap();
    assert!(why.contains("doesn't count it"), "{why}");
}

#[test]
fn a_need_with_another_reference_is_not_met_by_its_merge() {
    let c = Case::new();
    let identity = need(&c, "reserved-step host /srv/a", &[&named(PR)]);
    c.github(&[pr("MERGED")]);
    let p = c.pending();
    assert_eq!(p["met"], json!([]));
    assert_eq!(p["needs"][0]["identity"], json!(identity));
    assert_eq!(p["needs"][0]["about"]["result"], json!("merged"));
}

#[test]
fn rechecks_in_a_row_send_one_request_a_failed_one_included() {
    for fails in [false, true] {
        let c = Case::new();
        c.asks(&[&[&named(PR)]]);
        c.github(&[pr("OPEN")]);
        if fails {
            c.s.file("gh.json", "not json");
            c.s.file("gh.exit", "1");
        }
        let want = json!(if fails { "unread" } else { "open" });
        for _ in 0..2 {
            let r = c.run(&["recheck", "--in", "worker"]);
            assert_eq!(r["asks"][0]["about"]["result"], want);
            assert_eq!(r["asks"][0]["withdraw"], Value::Null);
        }
        assert_eq!(c.gh_calls().len(), 1, "fails: {fails}");
        c.read_at(&minutes_ago(6));
        c.run(&["recheck", "--in", "worker"]);
        assert_eq!(c.gh_calls().len(), 2, "fails: {fails}");
    }
}

#[test]
fn recheck_reads_sooner_than_a_listing_and_only_gives_the_withdrawal() {
    let c = Case::new();
    let ids = c.asks(&[&[&named(PR)], &[]]);
    c.github(&[pr("OPEN")]);
    c.pending();
    // Fresh enough for a listing, but not for recheck.
    c.read_at(&minutes_ago(6));
    c.pending();
    assert_eq!(c.gh_calls().len(), 1);
    c.github(&[pr("CLOSED")]);
    let r = c.run(&["recheck", "--in", "worker"]);
    assert_eq!(r["needs"], json!([]));
    assert_eq!(r["asks"].as_array().unwrap().len(), 1);
    assert_eq!(r["asks"][0]["identity"], json!(ids[0]));
    assert_eq!(r["asks"][0]["about"]["result"], json!("closed"));
    assert_eq!(
        r["asks"][0]["withdraw"],
        json!(format!(
            "shirabe question withdraw {} --in worker --reason 'acme/widgets#12 is closed'",
            ids[0]
        ))
    );
    assert!(c.s.writes().is_empty());
    assert!(!c.s.log().iter().any(|l| l.starts_with("decisions moot")));
}

#[test]
fn recheck_passes_over_closed_asks_and_says_what_it_could_not_read() {
    let c = Case::new();
    let ids = c.asks(&[&[&named(PR)]]);
    let key = ids[0].replace('/', "_");
    let history = std::fs::read_to_string(c.s.data.join("history").join(&key)).unwrap();
    c.s.write(
        &format!("history/{key}"),
        history.replace("\"open\":true", "\"open\":false"),
    );
    let r = c.run(&["recheck", "--in", "worker"]);
    assert_eq!(r["asks"], json!([]));
    assert!(c.gh_calls().is_empty(), "no open ask, no request");

    c.s.write("fail", "decisions list|store_busy|the store is busy");
    let r = c.run(&["recheck", "--in", "worker"]);
    assert_eq!(r["asks"], Value::Null);
    assert!(r["asks_error"].as_str().unwrap().contains("store is busy"));
}

#[test]
fn an_ask_below_a_further_anchor_of_a_run_carries_its_note_too() {
    // `coord` is held by two anchors, with one ask below each. The listing
    // joins the two trees, and the notes are put on what it joined.
    let c = Case::new();
    let link = |a: &str| json!({"holder": "coord", "target": a, "via": "held-by link"});
    c.s.write(
        "hierarchy/coord",
        json!({"v": 1, "root": "coord", "members": [
            {"name": "coord", "kind": "koto_session", "alive": true,
             "joined_by": [link("anchor-one"), link("anchor-two")]},
            {"name": "anchor-one", "kind": "anchor", "alive": true, "joined_by": [link("anchor-one")]},
            {"name": "anchor-two", "kind": "anchor", "alive": true, "joined_by": [link("anchor-two")]},
        ]})
        .to_string(),
    );
    let mut ids = Vec::new();
    for (session, id, anchor) in [
        ("near", "000000000001", "anchor-one"),
        ("far", "000000000002", "anchor-two"),
    ] {
        let identity = c.s.serve(session, id, &stored_of(&good()), "");
        let i = item(&identity, session, "this-host", "person:owner");
        c.s.fleet(Some(anchor), &[i], &[]);
        c.records(session, &[entry(session, id, &[&named(PR)])]);
        ids.push(identity);
    }
    c.github(&[pr("MERGED")]);

    let p = c.run(&["pending", "--in", "coord"]);
    assert_eq!(p["also_at"].as_array().map(Vec::len), Some(1), "{p}");
    let r = c.run(&["render", "--person", "owner", "--in", "coord"]);
    for (list, out) in [("questions", &p), ("listed", &r)] {
        let asks = out[list].as_array().unwrap();
        assert_eq!(asks.len(), 2, "{list}: {out}");
        for id in &ids {
            let q = asks.iter().find(|q| q["identity"] == json!(id)).unwrap();
            assert_eq!(q["about"]["result"], json!("merged"), "{list}: {q}");
            let untrusted = q["untrusted"].as_array().unwrap();
            assert!(untrusted.contains(&json!("about")), "{list}: {q}");
        }
    }
}
