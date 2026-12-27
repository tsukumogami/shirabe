//! A question whose stored content koto refuses to print is treated like one
//! whose content shirabe finds incomplete itself, by every command that reads
//! it: each case runs once with bytes that don't hash to the packet and once
//! with koto refusing them, and the two must come out the same. The commands
//! that read a harness record have theirs in question_late_pick.rs and
//! question_session.rs.

mod question_support;

use question_support::{
    good, item, json, stored_of, stored_with, undecided_attempt, Broken, Standin,
};
use serde_json::{json, Value};

const BOTH: [Broken; 2] = [Broken::FoundHere, Broken::Refused];

/// Run `act` once each way, and return what it gave when it is the same.
#[track_caller]
fn same_both_ways(act: impl Fn(Broken) -> Value) -> Value {
    let [here, refused] = BOTH.map(act);
    assert_eq!(here, refused, "found here, then refused by koto");
    refused
}

#[track_caller]
fn run(s: &Standin, args: &[&str], code: i32) -> Value {
    json(&s.cmd(args).assert().code(code).get_output().stdout)
}

/// Two questions `solo` raised for the owner: their identities.
fn two_questions(s: &Standin) -> [String; 2] {
    let ids = ["000000000001", "000000000002"].map(|n| s.serve("solo", n, &stored_of(&good()), ""));
    s.fleet_koto();
    let items = ids
        .each_ref()
        .map(|id| item(id, "solo", "this-host", "person:owner"));
    s.fleet(None, &items, &[]);
    ids
}

/// The same two, the second one incomplete.
fn one_of_two(s: &Standin, how: Broken) -> [String; 2] {
    let ids = two_questions(s);
    s.break_content(&ids[1], how);
    ids
}

/// The incomplete question alone is listed as incomplete, with the command
/// that withdraws it, and nothing is said to be unread.
#[track_caller]
fn assert_listed_incomplete(v: &Value) {
    let bad = v["incomplete"].as_array().unwrap();
    assert_eq!(bad.len(), 1, "{v}");
    assert_eq!(bad[0]["identity"], json!("sid-solo/000000000002"), "{v}");
    assert_eq!(
        bad[0]["reason"],
        json!("its stored content does not hash to its packet"),
        "{v}"
    );
    assert_eq!(
        bad[0]["withdraw"],
        json!("koto decisions answer solo 000000000002 --in solo --outcome withdrawn --reason 'incomplete question' --by session"),
        "{v}"
    );
    assert_eq!(v["listing"], json!("complete"), "{v}");
}

#[test]
fn pending_lists_it_as_incomplete_beside_the_others() {
    let p = same_both_ways(|how| {
        let s = Standin::new();
        one_of_two(&s, how);
        let mut p = run(&s, &["pending", "--in", "solo", "--person", "owner"], 0);
        let first = p["questions"].take();
        assert_eq!(first.as_array().unwrap().len(), 1, "{first}");
        assert_eq!(first[0]["identity"], json!("sid-solo/000000000001"));
        json!({"incomplete": p["incomplete"], "listing": p["listing"]})
    });
    assert_listed_incomplete(&p);
}

#[test]
fn render_for_the_owner_lists_it_as_incomplete_and_presents_the_others() {
    let r = same_both_ways(|how| {
        let s = Standin::new();
        one_of_two(&s, how);
        let r = run(&s, &["render", "--person", "owner", "--in", "solo"], 0);
        assert_eq!(r["prompts"].as_array().unwrap().len(), 1, "{r}");
        json!({"incomplete": r["incomplete"], "listing": r["listing"]})
    });
    assert_listed_incomplete(&r);
}

#[test]
fn render_of_the_question_itself_says_its_content_is_incomplete() {
    let r = same_both_ways(|how| {
        let s = Standin::new();
        let [_, id] = one_of_two(&s, how);
        run(&s, &["render", &id], 5)
    });
    assert_eq!(r["error"]["code"], json!("content_mismatch"), "{r}");
    assert_eq!(r["error"]["identity"], json!("sid-solo/000000000002"));
}

/// koto lists `ids` as open for the owner.
fn open_for_owner(s: &Standin, ids: &[String]) {
    let questions: Vec<Value> = ids.iter().map(|id| json!({"identity": id})).collect();
    s.write(
        "open-person.json",
        json!({"v": 1, "questions": questions}).to_string(),
    );
}

/// A need `solo` raised for the owner, its words `label`.
fn need(s: &Standin, id: &str, label: &str) -> String {
    let mut v = good();
    let o = v.as_object_mut().unwrap();
    o.remove("options");
    o.insert("label".into(), json!(label));
    o.insert("need".into(), json!("credential"));
    o.insert("needed".into(), json!("A deploy token for staging."));
    s.serve("solo", id, &stored_of(&v), "")
}

#[test]
fn render_need_says_its_content_is_incomplete() {
    let r = same_both_ways(|how| {
        let s = Standin::new();
        let id = need(&s, "000000000004", "credential staging-token");
        open_for_owner(&s, std::slice::from_ref(&id));
        s.break_content(&id, how);
        run(&s, &["render", "--need", &id], 5)
    });
    assert_eq!(r["error"]["code"], json!("content_mismatch"), "{r}");
}

/// `raise` follows the questions the new one depends on, and stops at one
/// whose content can't be read, so the new question is still raised.
#[test]
fn a_question_can_depend_on_one_whose_content_is_incomplete() {
    let r = same_both_ways(|how| {
        let s = Standin::new();
        undecided_attempt(&s, "solo");
        let dep = s.serve(
            "other",
            "000000000001",
            &stored_with(
                &stored_of(&good()),
                &[("depends_on", r#""sid-other/000000000001""#)],
            ),
            "",
        );
        s.break_content(&dep, how);
        let mut v = good();
        v["depends_on"] = json!(dep);
        let file = s.file("c.json", v.to_string());
        let args = [
            "raise",
            "--in",
            "solo",
            "--content",
            &file,
            "--attempt",
            "000000000001",
        ];
        run(&s, &args, 0)
    });
    assert_eq!(r["identity"], json!("sid-solo/000000000003"), "{r}");
}

/// `recheck` passes over a need whose content is incomplete and goes on.
#[test]
fn recheck_passes_over_it_and_checks_the_others() {
    let r = same_both_ways(|how| {
        let s = Standin::new();
        let ids = ["000000000004", "000000000005"].map(|n| need(&s, n, "credential staging-token"));
        s.break_content(&ids[0], how);
        open_for_owner(&s, &ids);
        run(&s, &["recheck", "--in", "solo"], 0)["needs"].take()
    });
    let seen: Vec<&Value> = r
        .as_array()
        .unwrap()
        .iter()
        .map(|n| &n["identity"])
        .collect();
    assert_eq!(seen, [&json!("sid-solo/000000000005")], "{r}");
}

/// Only that refusal means incomplete. The same code with another reason, or
/// with none, is still koto failing to answer.
#[test]
fn any_other_refusal_of_the_content_is_still_a_failed_read() {
    for rest in ["identity|another_reason", "identity", ""] {
        let s = Standin::new();
        let id = s.serve("solo", "000000000002", &stored_of(&good()), "");
        s.fleet_koto();
        s.fleet(None, &[item(&id, "solo", "this-host", "person:owner")], &[]);
        s.write(
            "fail",
            format!("decisions content read|invalid_decision|koto will not print it|{rest}\n"),
        );
        let p = run(&s, &["pending", "--in", "solo", "--person", "owner"], 0);
        assert_eq!(p["incomplete"], json!([]), "{rest}: {p}");
        assert_eq!(p["listing"], json!("partial"), "{rest}: {p}");
    }
}

/// What koto prints when it has nothing to say but white space.
const WHITE_SPACE: [&str; 2] = ["\n", " \t\r\n"];

/// koto exits 0 and prints `answer` for the content of `id`, a question it
/// holds with content that is good.
fn answers(s: &Standin, id: &str, answer: &str) {
    s.write(&format!("content/{}", id.replace('/', "_")), answer);
}

/// `v` names the second of `two_questions` as the one question whose reads
/// failed, and lists nothing as incomplete.
#[track_caller]
fn assert_not_read(v: &Value, answer: &str) {
    assert_eq!(v["incomplete"], json!([]), "{answer:?}: {v}");
    assert_eq!(v["listing"], json!("partial"), "{answer:?}: {v}");
    let unread = v["unread_questions"].as_array().unwrap();
    assert_eq!(unread.len(), 1, "{answer:?}: {v}");
    assert_eq!(unread[0]["identity"], json!("sid-solo/000000000002"));
    assert_eq!(
        unread[0]["code"],
        json!("koto_no_answer"),
        "{answer:?}: {v}"
    );
}

#[track_caller]
fn pending_reads_nothing(answer: &str) {
    let s = Standin::new();
    let [first, id] = two_questions(&s);
    answers(&s, &id, answer);
    let p = run(&s, &["pending", "--in", "solo", "--person", "owner"], 0);
    assert_not_read(&p, answer);
    assert_eq!(p["questions"].as_array().unwrap().len(), 1, "{p}");
    assert_eq!(p["questions"][0]["identity"], json!(first), "{p}");
}

#[test]
fn an_empty_answer_for_the_content_is_a_failed_read_in_pending() {
    pending_reads_nothing("");
}

#[test]
fn an_answer_of_white_space_for_the_content_is_a_failed_read_in_pending() {
    for answer in WHITE_SPACE {
        pending_reads_nothing(answer);
    }
}

#[track_caller]
fn render_for_the_owner_reads_nothing(answer: &str) {
    let s = Standin::new();
    let [_, id] = two_questions(&s);
    answers(&s, &id, answer);
    let r = run(&s, &["render", "--person", "owner", "--in", "solo"], 0);
    assert_not_read(&r, answer);
    assert_eq!(r["prompts"].as_array().unwrap().len(), 1, "{r}");
}

#[test]
fn an_empty_answer_for_the_content_is_a_failed_read_in_render_for_the_owner() {
    render_for_the_owner_reads_nothing("");
}

#[test]
fn an_answer_of_white_space_for_the_content_is_a_failed_read_in_render_for_the_owner() {
    for answer in WHITE_SPACE {
        render_for_the_owner_reads_nothing(answer);
    }
}

/// `render` of the question itself presents nothing and says koto failed.
#[track_caller]
fn render_of_the_question_reads_nothing(answer: &str) {
    let s = Standin::new();
    let [_, id] = two_questions(&s);
    answers(&s, &id, answer);
    let r = run(&s, &["render", &id], 4);
    assert_eq!(
        r["error"]["code"],
        json!("koto_no_answer"),
        "{answer:?}: {r}"
    );
}

#[test]
fn an_empty_answer_for_the_content_is_a_failed_read_in_render_of_the_question() {
    render_of_the_question_reads_nothing("");
}

#[test]
fn an_answer_of_white_space_for_the_content_is_a_failed_read_in_render_of_the_question() {
    for answer in WHITE_SPACE {
        render_of_the_question_reads_nothing(answer);
    }
}

/// `raise` can't follow the dependencies of a question whose content wasn't
/// read, so it stops before it writes anything.
#[track_caller]
fn raise_reads_nothing_of_a_dependency(answer: &str) {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let dep = s.serve("other", "000000000001", &stored_of(&good()), "");
    answers(&s, &dep, answer);
    let mut v = good();
    v["depends_on"] = json!(dep);
    let file = s.file("c.json", v.to_string());
    let args = [
        "raise",
        "--in",
        "solo",
        "--content",
        &file,
        "--attempt",
        "000000000001",
    ];
    let r = run(&s, &args, 4);
    assert_eq!(
        r["error"]["code"],
        json!("koto_no_answer"),
        "{answer:?}: {r}"
    );
    assert_eq!(s.writes(), Vec::<String>::new(), "{answer:?}");
}

#[test]
fn an_empty_answer_for_the_content_of_a_dependency_stops_the_raise() {
    raise_reads_nothing_of_a_dependency("");
}

#[test]
fn an_answer_of_white_space_for_the_content_of_a_dependency_stops_the_raise() {
    for answer in WHITE_SPACE {
        raise_reads_nothing_of_a_dependency(answer);
    }
}

/// `recheck` passes over a need whose content wasn't read and goes on.
#[track_caller]
fn recheck_reads_nothing_of_a_need(answer: &str) {
    let s = Standin::new();
    let ids = ["000000000004", "000000000005"].map(|n| need(&s, n, "credential staging-token"));
    answers(&s, &ids[0], answer);
    open_for_owner(&s, &ids);
    let r = run(&s, &["recheck", "--in", "solo"], 0);
    let seen = r["needs"].as_array().unwrap();
    assert_eq!(seen.len(), 1, "{answer:?}: {r}");
    assert_eq!(seen[0]["identity"], json!(ids[1]), "{answer:?}: {r}");
    assert_eq!(s.writes(), Vec::<String>::new(), "{answer:?}");
}

#[test]
fn an_empty_answer_for_the_content_of_a_need_doesnt_stop_recheck() {
    recheck_reads_nothing_of_a_need("");
}

#[test]
fn an_answer_of_white_space_for_the_content_of_a_need_doesnt_stop_recheck() {
    for answer in WHITE_SPACE {
        recheck_reads_nothing_of_a_need(answer);
    }
}

/// Bytes koto did print, and that don't hash to the packet, are still
/// incomplete content, however short they are.
#[test]
fn content_that_does_not_match_its_hash_is_still_listed_as_incomplete() {
    for answer in ["{}", "x", " x\n"] {
        let s = Standin::new();
        let [_, id] = two_questions(&s);
        answers(&s, &id, answer);
        let p = run(&s, &["pending", "--in", "solo", "--person", "owner"], 0);
        assert_listed_incomplete(&p);
    }
}

#[track_caller]
fn render_need_reads_nothing(answer: &str) {
    let s = Standin::new();
    let id = need(&s, "000000000004", "credential staging-token");
    open_for_owner(&s, std::slice::from_ref(&id));
    answers(&s, &id, answer);
    let r = run(&s, &["render", "--need", &id], 4);
    assert_eq!(
        r["error"]["code"],
        json!("koto_no_answer"),
        "{answer:?}: {r}"
    );
}

#[test]
fn an_empty_answer_for_the_content_stops_render_need() {
    render_need_reads_nothing("");
}

#[test]
fn an_answer_of_white_space_for_the_content_stops_render_need() {
    for answer in WHITE_SPACE {
        render_need_reads_nothing(answer);
    }
}
