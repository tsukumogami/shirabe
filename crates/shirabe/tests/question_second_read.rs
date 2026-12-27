//! `shirabe question` calls a question incomplete for missing content only
//! after koto has answered "not found" on two reads in a row. The commands
//! that read a harness record have their cases in question_late_pick.rs and
//! question_session.rs.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const FIRST: &str = "sid-solo/000000000001";
const SECOND: &str = "sid-solo/000000000002";

#[track_caller]
fn run(s: &Standin, args: &[&str], code: i32) -> Value {
    json(&s.cmd(args).assert().code(code).get_output().stdout)
}

/// koto lists `ids`, raised by `solo`, as open for the owner.
fn listed(s: &Standin, ids: &[String]) {
    let items: Vec<Value> = ids
        .iter()
        .map(|id| item(id, "solo", "this-host", "person:owner"))
        .collect();
    s.fleet_koto();
    s.fleet(None, &items, &[]);
}

/// Two questions `solo` raised for the owner, `FIRST` and `SECOND`.
fn two_questions() -> Standin {
    let s = Standin::new();
    let ids = ["000000000001", "000000000002"].map(|n| s.serve("solo", n, &stored_of(&good()), ""));
    listed(&s, &ids);
    s
}

const PENDING: [&str; 5] = ["pending", "--in", "solo", "--person", "owner"];
const RENDER: [&str; 5] = ["render", "--person", "owner", "--in", "solo"];

fn identities(v: &Value) -> Vec<&str> {
    let all = v.as_array().unwrap().iter();
    all.map(|q| q["identity"].as_str().unwrap()).collect()
}

#[test]
fn content_not_found_on_two_reads_makes_a_question_incomplete() {
    for args in [PENDING, RENDER] {
        let s = two_questions();
        s.content_not_found(SECOND, None);
        let v = run(&s, &args, 0);
        assert_eq!(identities(&v["incomplete"]), [SECOND], "{v}");
        assert_eq!(
            v["incomplete"][0]["reason"],
            json!("no content is stored for it"),
            "{v}"
        );
        assert_eq!(v["listing"], json!("complete"), "{v}");
        assert_eq!(s.content_reads(SECOND), 2, "{:?}", s.log());
        assert_eq!(s.content_reads(FIRST), 1, "{:?}", s.log());
    }
}

#[test]
fn content_found_on_the_second_read_lists_the_question_like_any_other() {
    for (args, list) in [(PENDING, "questions"), (RENDER, "listed")] {
        let s = two_questions();
        s.content_not_found(SECOND, Some(1));
        let v = run(&s, &args, 0);
        assert_eq!(v["incomplete"], json!([]), "{v}");
        assert_eq!(identities(&v[list]), [FIRST, SECOND], "{v}");
        assert_eq!(v["listing"], json!("complete"), "{v}");
        assert_eq!(s.content_reads(SECOND), 2, "{:?}", s.log());
    }
}

/// What the read after "not found" gives when it fails: the stand-in's file,
/// its line, and the code the failure carries.
const FAILED: [(&str, &str, &str); 2] = [
    (
        "fail",
        "decisions content read sid-solo/000000000002|store_locked|the store is locked\n",
        "store_locked",
    ),
    (
        "blank",
        "decisions content read sid-solo/000000000002|after 1\n",
        "koto_no_answer",
    ),
];

#[test]
fn a_failed_or_empty_read_after_not_found_is_a_failed_read() {
    for (file, line, code) in FAILED {
        for args in [PENDING, RENDER] {
            let s = two_questions();
            s.content_not_found(SECOND, Some(1));
            s.write(file, line);
            let v = run(&s, &args, 0);
            assert_eq!(v["incomplete"], json!([]), "{v}");
            assert_eq!(v["listing"], json!("partial"), "{v}");
            assert_eq!(identities(&v["unread_questions"]), [SECOND], "{v}");
            assert_eq!(v["unread_questions"][0]["code"], json!(code), "{v}");
        }
    }
}

#[test]
fn content_that_does_not_match_its_packet_is_read_once() {
    for how in [Broken::FoundHere, Broken::Refused] {
        let s = two_questions();
        s.break_content(SECOND, how);
        let p = run(&s, &PENDING, 0);
        assert_eq!(identities(&p["incomplete"]), [SECOND], "{how:?}: {p}");
        assert_eq!(s.content_reads(SECOND), 1, "{how:?}: {:?}", s.log());
    }
}

#[test]
fn content_that_does_not_match_on_the_second_read_is_reported_as_that() {
    for how in [Broken::FoundHere, Broken::Refused] {
        let s = two_questions();
        s.break_content(SECOND, how);
        s.content_not_found(SECOND, Some(1));
        let r = run(&s, &["render", SECOND], 5);
        assert_eq!(
            r["error"]["code"],
            json!("content_mismatch"),
            "{how:?}: {r}"
        );
        assert_eq!(s.content_reads(SECOND), 2, "{how:?}: {:?}", s.log());
    }
}

#[test]
fn render_of_one_question_reads_again_after_not_found() {
    let s = two_questions();
    s.content_not_found(SECOND, None);
    let r = run(&s, &["render", SECOND], 5);
    assert_eq!(r["error"]["code"], json!("content_missing"), "{r}");
    assert_eq!(s.content_reads(SECOND), 2, "{:?}", s.log());

    let s = two_questions();
    s.content_not_found(SECOND, Some(1));
    let r = run(&s, &["render", SECOND], 0);
    assert_eq!(r["prompts"].as_array().unwrap().len(), 1, "{r}");

    for (file, line, code) in FAILED {
        let s = two_questions();
        s.content_not_found(SECOND, Some(1));
        s.write(file, line);
        let r = run(&s, &["render", SECOND], 4);
        assert_eq!(r["error"]["code"], json!(code), "{r}");
    }
}

/// `raise` in `solo` of a question that depends on `dep`.
#[track_caller]
fn raise_on(s: &Standin, dep: &str, code: i32) -> Value {
    undecided_attempt(s, "solo");
    let mut v = good();
    v["depends_on"] = json!(dep);
    let file = s.file("c.json", v.to_string());
    let mut args = vec!["raise", "--in", "solo", "--content", &file];
    args.extend(["--attempt", "000000000001"]);
    run(s, &args, code)
}

/// A question `other` raised that depends on itself.
fn cycle(s: &Standin) -> String {
    let dep = [("depends_on", r#""sid-other/000000000001""#)];
    let stored = stored_with(&stored_of(&good()), &dep);
    s.serve("other", "000000000001", &stored, "")
}

#[test]
fn a_dependency_is_followed_when_its_content_is_found_on_the_second_read() {
    let s = Standin::new();
    let dep = cycle(&s);
    s.content_not_found(&dep, Some(1));
    let r = raise_on(&s, &dep, 1);
    assert_eq!(r["error"]["field"], json!("depends_on"), "{r}");
    assert!(r["error"]["message"].as_str().unwrap().contains("cycle"));
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn a_raise_stops_when_the_read_of_a_dependency_after_not_found_fails() {
    let s = Standin::new();
    let dep = cycle(&s);
    s.content_not_found(&dep, Some(1));
    s.write(
        "fail",
        "decisions content read|store_locked|the store is locked\n",
    );
    let r = raise_on(&s, &dep, 4);
    assert_eq!(r["error"]["code"], json!("store_locked"), "{r}");
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn one_raise_reads_each_content_at_most_twice() {
    let s = Standin::new();
    let dep = cycle(&s);
    s.write("not-found", "decisions content read\n");
    let r = raise_on(&s, &dep, 5);
    let raised = r["error"]["identity"].as_str().unwrap();
    assert_eq!(r["error"]["withdrawn"], json!(true), "{r}");
    assert_eq!(s.content_reads(&dep), 2, "{:?}", s.log());
    assert_eq!(s.content_reads(raised), 2, "{:?}", s.log());
    assert_eq!(s.content_reads(""), 4, "{:?}", s.log());
}

#[test]
fn recheck_checks_a_need_whose_content_is_found_on_the_second_read() {
    let s = Standin::new();
    let mut v = good();
    let o = v.as_object_mut().unwrap();
    o.remove("options");
    o.insert("label".into(), json!("credential staging-token"));
    o.insert("need".into(), json!("credential"));
    o.insert("needed".into(), json!("A deploy token for staging."));
    let id = s.serve("solo", "000000000004", &stored_of(&v), "");
    s.write(
        "open-person.json",
        json!({"v": 1, "questions": [{"identity": id}]}).to_string(),
    );
    s.content_not_found(&id, Some(1));
    let r = run(&s, &["recheck", "--in", "solo"], 0);
    assert_eq!(identities(&r["needs"]), [id.as_str()], "{r}");
}

/// With two seconds a call the listing's reads share four. Each read here
/// takes a second and a half, so a history and two content reads don't fit,
/// though no single read is too slow.
#[test]
fn a_question_whose_second_read_has_no_time_left_is_listed_as_unread() {
    let s = Standin::new();
    let ids: Vec<String> = (1..=10)
        .map(|n| s.serve("solo", &format!("{n:012}"), &stored_of(&good()), ""))
        .collect();
    listed(&s, &ids);
    s.write("not-found", "decisions content read\n");
    s.write(
        "slow",
        "decisions history|1.5\ndecisions content read|1.5\n",
    );
    let out = s
        .cmd(&PENDING)
        .env("SHIRABE_KOTO_CALL_TIMEOUT", "2")
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["incomplete"], json!([]), "{p}");
    assert_eq!(p["listing"], json!("partial"), "{p}");
    let mut unread = identities(&p["unread_questions"]);
    unread.sort_unstable();
    assert_eq!(unread, ids, "{p}");
    for u in p["unread_questions"].as_array().unwrap() {
        assert_eq!(u["code"], json!("koto_timeout"), "{p}");
    }
}
