//! `shirabe question provisional`: the listing of provisional decisions at
//! and below a session, and the review question for one.

mod question_support;

use question_support::{json, Standin};
use serde_json::{json, Value};

const REASON: &str = "chosen: cache_entries; undo: cheap: a rename touches one migration; ground: ";

fn provisional(session: &str, id: &str, time: &str, review: Value, relation: &str) -> Value {
    json!({
        "id": id, "session": session, "identity": format!("sid-{session}/{id}"),
        "result": "provisional", "what": "table name", "time": time,
        "relation": relation, "question": null, "questions": [],
        "review": review, "status": "in-effect",
    })
}

fn show_judgment(s: &Standin, session: &str, id: &str, result: &str) {
    s.write(
        &format!("show/{session}_{id}"),
        json!({"v": 1, "id": id, "session": session, "decision": {
            "id": id, "kind": "judgment", "outcome": "settled", "reason": REASON,
            "subject": {"what": "table name", "result": result},
        }})
        .to_string(),
    );
}

/// worker's three provisional decisions as manager's position reads them:
/// one awaiting review, one confirmed, one overturned. koto reads both
/// answered reviews as `reviewed`, whatever the owner chose.
fn three(s: &Standin) {
    let awaiting = provisional(
        "worker",
        "000000000003",
        "2026-11-27T10:00:00Z",
        json!({"state": "awaiting", "question": null}),
        "below",
    );
    let reviewed = provisional(
        "worker",
        "000000000001",
        "2026-11-27T08:00:00Z",
        json!({"state": "reviewed", "question": "sid-manager/000000000007", "answer": {"text": "Confirm", "reading": "verified", "decider": {"kind": "person", "handle": "owner"}}}),
        "below",
    );
    let reversed = provisional(
        "worker",
        "000000000002",
        "2026-11-27T09:00:00Z",
        json!({"state": "reviewed", "question": "sid-manager/000000000008", "answer": {"text": "Overturn", "reading": "verified", "decider": {"kind": "person", "handle": "owner"}}}),
        "below",
    );
    s.write(
        "attempts/manager",
        json!({"v": 1, "at": "manager", "attempts": [reversed, awaiting, reviewed], "unreadable": []}).to_string(),
    );
    s.write(
        "attempts-awaiting/manager",
        json!({"v": 1, "at": "manager", "attempts": [awaiting], "unreadable": []}).to_string(),
    );
    for id in ["000000000001", "000000000002", "000000000003"] {
        show_judgment(s, "worker", id, "provisional");
    }
    // koto lists each review question in the session that raised it.
    let time = "2026-11-27T10:00:00Z";
    write_list(
        s,
        "list/manager",
        vec![
            citing_decision("sid-manager/000000000007", time, "000000000001"),
            citing_decision("sid-manager/000000000008", time, "000000000002"),
        ],
    );
}

fn without_ages(mut v: Value) -> Value {
    for d in v["decisions"].as_array_mut().unwrap() {
        d.as_object_mut().unwrap().remove("age_seconds");
    }
    v
}

#[test]
fn the_awaiting_listing_prints_each_decision_with_its_fields() {
    let s = Standin::new();
    three(&s);
    let out = s
        .cmd(&["provisional", "--in", "manager", "--awaiting-review"])
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    let ds = j["decisions"].as_array().unwrap();
    assert_eq!(ds.len(), 1, "{j}");
    let d = &ds[0];
    assert_eq!(d["entry"], json!("worker:000000000003"));
    assert_eq!(d["session"], json!("worker"));
    assert_eq!(d["what"], json!("table name"));
    assert_eq!(d["chosen"], json!("cache_entries"));
    assert_eq!(d["undo_reason"], json!("a rename touches one migration"));
    assert_eq!(d["review_state"], json!("awaiting"));
    assert_eq!(d["below"], json!(true));
    assert!(d["age_seconds"].as_i64().unwrap() > 0);
    assert!(
        s.log()
            .iter()
            .any(|l| l == "decisions attempts --at manager --result provisional --awaiting-review"),
        "{:?}",
        s.log()
    );
    assert!(s.writes().is_empty());
}

#[test]
fn a_reviews_app_name_goes_through_the_text_check() {
    let s = Standin::new();
    let reviewed = provisional(
        "worker",
        "000000000001",
        "2026-11-27T08:00:00Z",
        json!({"state": "reviewed", "question": "sid-manager/000000000007", "answer": {"text": "Confirm", "reading": "program", "program": "desk*app", "decider": {"kind": "person", "handle": "owner", "program": "desk*app"}}}),
        "below",
    );
    s.write(
        "attempts/manager",
        json!({"v": 1, "at": "manager", "attempts": [reviewed], "unreadable": []}).to_string(),
    );
    let out = s
        .cmd(&["provisional", "--in", "manager"])
        .assert()
        .success()
        .get_output()
        .clone();
    let answer = &json(&out.stdout)["decisions"][0]["review"]["answer"];
    assert_eq!(answer["program"], json!("desk\\*app"), "{answer}");
    assert_eq!(
        answer["decider"]["program"],
        json!("desk\\*app"),
        "{answer}"
    );
    assert_eq!(answer["text"], json!("Confirm"), "{answer}");
}

#[test]
fn the_full_listing_prints_confirmed_and_overturned_most_recent_last() {
    let s = Standin::new();
    three(&s);
    let run = || {
        json(
            &s.cmd(&["provisional", "--in", "manager"])
                .assert()
                .success()
                .get_output()
                .stdout,
        )
    };
    let (a, b) = (run(), run());
    assert_eq!(
        without_ages(a.clone()),
        without_ages(b),
        "same apart from ages"
    );
    let entries: Vec<&str> = a["decisions"]
        .as_array()
        .unwrap()
        .iter()
        .map(|d| d["entry"].as_str().unwrap())
        .collect();
    assert_eq!(
        entries,
        [
            "worker:000000000001",
            "worker:000000000002",
            "worker:000000000003"
        ]
    );
    let reviewed = &a["decisions"][0];
    assert_eq!(reviewed["review_state"], json!("reviewed"));
    assert_eq!(reviewed["review"]["answer"]["text"], json!("Confirm"));
    assert_eq!(reviewed["overturned"], json!(false));
    let overturned = &a["decisions"][1];
    assert_eq!(overturned["review_state"], json!("reviewed"));
    assert_eq!(overturned["review"]["answer"]["text"], json!("Overturn"));
    assert_eq!(overturned["overturned"], json!(true));
    assert_eq!(overturned["session"], json!("worker"));
    assert!(s.writes().is_empty());
}

#[test]
fn the_listing_reads_at_the_position_it_is_given() {
    let s = Standin::new();
    s.write(
        "attempts/worker",
        json!({"v": 1, "at": "worker", "attempts": [provisional("worker", "000000000003", "2026-11-27T10:00:00Z", json!({"state": "awaiting", "question": null}), "at")], "unreadable": []}).to_string(),
    );
    show_judgment(&s, "worker", "000000000003", "provisional");
    let out = s
        .cmd(&["provisional", "--in", "worker"])
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["at"], json!("worker"));
    assert_eq!(j["decisions"][0]["below"], json!(false));
}

#[test]
fn an_unknown_session_exits_4_and_an_old_koto_exits_3() {
    let s = Standin::new();
    s.write(
        "fail",
        "decisions attempts|session_not_found|no session named nobody|at\n",
    );
    s.cmd(&["provisional", "--in", "nobody"]).assert().code(4);
    let s = Standin::new();
    s.write("version", "0.41.0");
    s.cmd(&["provisional", "--in", "manager"]).assert().code(3);
}

#[test]
fn review_raises_one_owner_question_with_confirm_and_overturn() {
    let s = Standin::new();
    three(&s);
    let out = s
        .cmd(&[
            "provisional",
            "--review",
            "worker:000000000003",
            "--in",
            "manager",
        ])
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["raised"], json!(true));
    assert_eq!(j["recipient"], json!("person:owner"));
    assert_eq!(j["entry"], json!("worker:000000000003"));
    let identity = j["identity"].as_str().unwrap();
    let w = s.writes();
    let rec: Vec<&String> = w
        .iter()
        .filter(|l| l.starts_with("decisions record"))
        .collect();
    // First the reviewing session's own undecided attempt, which koto 0.55.0
    // and later require of a question reaching a person, then the question,
    // citing both the judgment it reviews and that attempt.
    assert_eq!(rec.len(), 2, "{w:?}");
    assert!(
        rec[0].starts_with("decisions record manager --kind judgment ")
            && rec[0].contains("--subject result=undecided")
            && rec[0].contains("--subject what=review of provisional decision worker:000000000003"),
        "{}",
        rec[0]
    );
    let attempt = j["attempt"].as_str().unwrap();
    assert!(attempt.starts_with("manager:"), "{j}");
    assert!(
        rec[1].starts_with("decisions record manager --kind escalate "),
        "{}",
        rec[1]
    );
    assert!(rec[1].contains("--basis worker:000000000003"), "{}", rec[1]);
    assert!(rec[1].contains(&format!("--basis {attempt}")), "{}", rec[1]);
    assert!(
        rec[1].contains("--subject recipient=person:owner"),
        "{}",
        rec[1]
    );
    let stored: Value = serde_json::from_slice(
        &std::fs::read(s.data.join("content").join(identity.replace('/', "_"))).unwrap(),
    )
    .unwrap();
    let labels: Vec<&str> = stored["options"]
        .as_array()
        .unwrap()
        .iter()
        .map(|o| o["label"].as_str().unwrap())
        .collect();
    assert_eq!(labels, ["Confirm", "Overturn"]);
    for o in stored["options"].as_array().unwrap() {
        let reason = o["reason"].as_str().unwrap();
        let next = reason.split_once(" \nWhat happens next: ");
        assert!(next.is_some_and(|(_, n)| !n.is_empty()), "{o}");
    }
    let text = stored.to_string();
    assert!(
        text.contains("table name") && text.contains("cache_entries"),
        "{text}"
    );
}

#[test]
fn a_refused_review_reverses_the_attempt_it_recorded() {
    // koto refuses the question (the limit on open needs waiting on a
    // person): the undecided attempt recorded for it is reversed, so a retry
    // doesn't leave one more behind, and koto's refusal is what's reported.
    let s = Standin::new();
    three(&s);
    s.write(
        "fail",
        "decisions record manager --kind escalate|invalid_decision|the run of 'manager' holds 20 open needs waiting on a person|recipient\n",
    );
    let out = s
        .cmd(&[
            "provisional",
            "--review",
            "worker:000000000003",
            "--in",
            "manager",
        ])
        .assert()
        .code(4)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("invalid_decision"), "{j}");
    let w = s.writes();
    let attempt: Vec<&String> = w
        .iter()
        .filter(|l| l.starts_with("decisions record manager --kind judgment "))
        .collect();
    assert_eq!(attempt.len(), 1, "{w:?}");
    let log = s.log();
    let rev: Vec<&String> = log
        .iter()
        .filter(|l| l.starts_with("decisions reverse"))
        .collect();
    assert_eq!(rev.len(), 1, "{log:?}");
    assert!(
        rev[0].starts_with("decisions reverse manager 000000000001 --in manager "),
        "{}",
        rev[0]
    );
}

#[test]
fn a_review_left_open_with_its_content_unread_keeps_its_attempt() {
    // The question is open and rests on the attempt, so nothing is reversed
    // and the output names both.
    let s = Standin::new();
    three(&s);
    s.write("blank", "decisions content read\n");
    let out = s
        .cmd(&[
            "provisional",
            "--review",
            "worker:000000000003",
            "--in",
            "manager",
        ])
        .assert()
        .code(11)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("raised_unconfirmed"), "{j}");
    assert!(j["identity"].as_str().unwrap().starts_with("sid-manager/"));
    assert_eq!(j["error"]["entry"], json!("worker:000000000003"), "{j}");
    let attempt = j["error"]["attempt"].as_str().unwrap();
    assert!(attempt.starts_with("manager:"), "{j}");
    let log = s.log();
    assert!(
        !log.iter()
            .any(|l| l.starts_with("decisions reverse") || l.contains("--outcome withdrawn")),
        "{log:?}"
    );
}

#[test]
fn a_review_stopped_at_its_attempt_says_to_run_again_and_that_raises_the_question() {
    // The attempt is the first of two writes: stopped there, no question
    // exists, whether or not the attempt landed.
    let s = Standin::new();
    three(&s);
    s.write("sleep", "decisions record manager --kind judgment\n");
    let review = [
        "provisional",
        "--review",
        "worker:000000000003",
        "--in",
        "manager",
    ];
    let out = s
        .cmd(&review)
        .env("SHIRABE_KOTO_CALL_TIMEOUT", "1")
        .assert()
        .code(6)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(
        msg.contains("no question was raised")
            && msg.contains("running the command again is safe")
            && msg.contains("SHIRABE_KOTO_CALL_TIMEOUT")
            && !msg.contains("only if the record isn't there"),
        "{msg}"
    );
    let asked = |s: &Standin| {
        s.log()
            .iter()
            .filter(|l| l.starts_with("decisions record manager --kind escalate "))
            .count()
    };
    assert_eq!(asked(&s), 0);

    // koto answers again: the same command raises the one question.
    s.write("sleep", "");
    let out = s.cmd(&review).assert().success().get_output().clone();
    assert_eq!(json(&out.stdout)["raised"], json!(true));
    assert_eq!(asked(&s), 1);
}

#[test]
fn a_second_review_returns_the_same_question_and_raises_nothing() {
    let s = Standin::new();
    let awaiting = provisional(
        "worker",
        "000000000003",
        "2026-11-27T10:00:00Z",
        json!({"state": "awaiting", "question": "sid-manager/000000000009"}),
        "below",
    );
    s.write(
        "attempts/manager",
        json!({"v": 1, "at": "manager", "attempts": [awaiting], "unreadable": []}).to_string(),
    );
    // The review question koto names is still open: nobody withdrew it.
    s.write(
        "history/sid-manager_000000000009",
        json!({"v": 1, "identity": "sid-manager/000000000009",
               "raiser": {"name": "manager", "id": "sid-manager"},
               "question": {"id": "000000000009"}, "open": true,
               "answer": null, "entries": []})
        .to_string(),
    );
    let out = s
        .cmd(&[
            "provisional",
            "--review",
            "worker:000000000003",
            "--in",
            "manager",
        ])
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["identity"], json!("sid-manager/000000000009"));
    assert_eq!(j["raised"], json!(false));
    assert!(s.writes().is_empty(), "{:?}", s.writes());
}

#[test]
fn review_refuses_a_reviewed_a_non_provisional_and_an_outside_entry() {
    // Already reviewed.
    let s = Standin::new();
    three(&s);
    s.cmd(&[
        "provisional",
        "--review",
        "worker:000000000001",
        "--in",
        "manager",
    ])
    .assert()
    .code(1);
    assert!(s.writes().is_empty());
    // Not a provisional judgment: koto lists no such attempt, and its show
    // reads as decided.
    let s = Standin::new();
    show_judgment(&s, "worker", "000000000005", "decided");
    let out = s
        .cmd(&[
            "provisional",
            "--review",
            "worker:000000000005",
            "--in",
            "manager",
        ])
        .assert()
        .code(1)
        .get_output()
        .clone();
    assert!(json(&out.stdout)["error"]["message"]
        .as_str()
        .unwrap()
        .contains("not a provisional judgment"));
    assert!(s.writes().is_empty());
    // Provisional, but outside manager's position.
    let s = Standin::new();
    show_judgment(&s, "elsewhere", "000000000005", "provisional");
    let out = s
        .cmd(&[
            "provisional",
            "--review",
            "elsewhere:000000000005",
            "--in",
            "manager",
        ])
        .assert()
        .code(1)
        .get_output()
        .clone();
    assert!(json(&out.stdout)["error"]["message"]
        .as_str()
        .unwrap()
        .contains("not at or below manager"));
    assert!(s.writes().is_empty());
    // Malformed.
    let s = Standin::new();
    s.cmd(&["provisional", "--review", "worker", "--in", "manager"])
        .assert()
        .code(1);
}

#[test]
fn raise_still_refuses_a_provisional_attempt() {
    let s = Standin::new();
    s.write(
        "attempts/solo",
        json!({"v": 1, "in": "solo", "attempts": [{"id": "000000000001", "session": "solo", "result": "provisional", "what": "table name"}], "unreadable": []}).to_string(),
    );
    s.write("counter", "1");
    let path = s.file(
        "content.json",
        std::fs::read(question_support::fixture("good.json")).unwrap(),
    );
    s.cmd(&[
        "raise",
        "--in",
        "solo",
        "--content",
        &path,
        "--attempt",
        "000000000001",
    ])
    .assert()
    .code(1);
    assert!(s.writes().is_empty());
}

/// The reasons come from one `decisions list` of each session the
/// decisions are in, not from one `decisions show` per decision: on a cloud
/// store each koto call costs a round trip, and `pending` waits on this
/// listing.
#[test]
fn the_reasons_come_from_one_list_per_session_not_a_show_per_decision() {
    let s = Standin::new();
    three(&s);
    let judgment = |id: &str| {
        json!({"id": id, "decision": {
            "id": id, "kind": "judgment", "outcome": "settled", "reason": REASON,
            "subject": {"what": "table name", "result": "provisional"},
        }})
    };
    s.write(
        "list/worker",
        json!({"v": 1, "session": "worker", "decisions": [
            judgment("000000000001"), judgment("000000000002"), judgment("000000000003"),
        ]})
        .to_string(),
    );
    let j = json(
        &s.cmd(&["provisional", "--in", "manager"])
            .assert()
            .success()
            .get_output()
            .stdout,
    );
    let ds = j["decisions"].as_array().unwrap();
    assert_eq!(ds.len(), 3, "{j}");
    for d in ds {
        assert_eq!(d["chosen"], json!("cache_entries"), "{d}");
        assert_eq!(d["undo_reason"], json!("a rename touches one migration"));
    }
    let log = s.log();
    let shows: Vec<&String> = log
        .iter()
        .filter(|l| l.starts_with("decisions show") && !l.ends_with("--help"))
        .collect();
    assert!(shows.is_empty(), "{log:?}");
    let lists: Vec<&String> = log
        .iter()
        .filter(|l| l.starts_with("decisions list") && l.contains("--kind judgment"))
        .collect();
    assert_eq!(lists.len(), 1, "{log:?}");
    assert!(lists[0].contains("--format v1"), "{log:?}");
    // The review questions take two more, however many decisions there are.
    let asked = log
        .iter()
        .filter(|l| l.starts_with("decisions list") && l.contains("--kind escalate"))
        .count();
    assert_eq!(asked, 2, "{log:?}");
}

/// A decision the session's list doesn't carry still gets its reason, from
/// `decisions show`.
#[test]
fn a_reason_the_list_lacks_is_read_with_show() {
    let s = Standin::new();
    three(&s);
    let j = json(
        &s.cmd(&["provisional", "--in", "manager"])
            .assert()
            .success()
            .get_output()
            .stdout,
    );
    for d in j["decisions"].as_array().unwrap() {
        assert_eq!(d["chosen"], json!("cache_entries"), "{d}");
    }
    let shows = s
        .log()
        .iter()
        .filter(|l| l.starts_with("decisions show") && !l.ends_with("--help"))
        .count();
    assert_eq!(shows, 3, "{:?}", s.log());
}

/// A judgment the list carries without a reason has an empty one, as
/// `decisions show` would give it, and isn't read again with show.
#[test]
fn a_listed_judgment_without_a_reason_is_not_shown_again() {
    let s = Standin::new();
    three(&s);
    let judgment = |id: &str| {
        json!({"id": id, "decision": {
            "id": id, "kind": "judgment", "outcome": "settled",
            "subject": {"what": "table name", "result": "provisional"},
        }})
    };
    s.write(
        "list/worker",
        json!({"v": 1, "session": "worker", "decisions": [
            judgment("000000000001"), judgment("000000000002"), judgment("000000000003"),
        ]})
        .to_string(),
    );
    let j = json(
        &s.cmd(&["provisional", "--in", "manager"])
            .assert()
            .success()
            .get_output()
            .stdout,
    );
    for d in j["decisions"].as_array().unwrap() {
        assert_eq!(d["reason"], json!(""), "{d}");
        assert_eq!(d["chosen"], json!(null), "{d}");
    }
    let shows = s
        .log()
        .iter()
        .filter(|l| l.starts_with("decisions show") && !l.ends_with("--help"))
        .count();
    assert_eq!(shows, 0, "{:?}", s.log());
}

/// A session's list that stalls while provisional decisions are listed is
/// the failure: it is reported as the list's own timeout, and no
/// `decisions show` is started in the time it ran out of.
#[test]
fn a_stalled_reasons_list_is_reported_as_the_list() {
    let s = Standin::new();
    three(&s);
    s.write("sleep", "decisions list\n");
    let out = s.cmd(&["provisional", "--in", "manager"]).output().unwrap();
    assert!(!out.status.success());
    let text = format!(
        "{}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(text.contains("koto_timeout"), "{text}");
    assert!(text.contains("koto decisions list"), "{text}");
    assert!(!text.contains("decisions show"), "{text}");
    let shows = s
        .log()
        .iter()
        .filter(|l| l.starts_with("decisions show") && !l.ends_with("--help"))
        .count();
    assert_eq!(shows, 0, "{:?}", s.log());
}

/// The review question koto still calls awaiting, closed on the owner's intent
/// with `words`, recorded by the agent `agent` (koto's value and where it had
/// it from).
fn closed_on_intent(words: &str, agent: Value) -> Standin {
    let s = Standin::new();
    let awaiting = provisional(
        "worker",
        "000000000003",
        "2026-11-27T10:00:00Z",
        json!({"state": "awaiting", "question": "sid-manager/000000000009"}),
        "below",
    );
    for list in ["attempts/manager", "attempts-awaiting/manager"] {
        s.write(
            list,
            json!({"v": 1, "at": "manager", "attempts": [awaiting], "unreadable": []}).to_string(),
        );
    }
    show_judgment(&s, "worker", "000000000003", "provisional");
    let asked = citing("sid-manager/000000000009", "2026-11-27T10:30:00Z");
    write_list(&s, "list/manager", vec![asked]);
    let link = "prompt:harness/toolu_1/1";
    s.write(
        "history/sid-manager_000000000009",
        json!({"v": 1, "identity": "sid-manager/000000000009",
               "raiser": {"name": "manager", "id": "sid-manager"},
               "question": {"id": "000000000009"}, "open": false, "answer": null,
               "closed_by": {"kind": "settled-on-intent", "session": "manager",
                   "id": "000000000011", "words": words, "source_link": link},
               "entries": [{"entry": "settled-on-intent", "kind": "settled-on-intent",
                   "session": "manager", "id": "000000000011", "counted": true,
                   "words": words, "source_link": link,
                   "decider": {"kind": "session", "agent": agent}}]})
        .to_string(),
    );
    s
}

/// The agent `question answer` names on the closes it makes from a pick.
fn by_answer() -> Value {
    json!({"value": "shirabe-question-answer", "source": "handed"})
}

/// The words of a close `question answer` makes from the reply `reply`.
fn from_prompt(reply: &str) -> String {
    format!("{reply} (the owner's answer in the question prompt on 2026-11-27T11:00:00Z, kept after koto refused it)")
}

fn listing(s: &Standin, more: &[&str]) -> Value {
    let args = [&["provisional", "--in", "manager"], more].concat();
    let out = s.cmd(&args).assert().success().get_output().clone();
    json(&out.stdout)
}

fn review(s: &Standin) -> (i32, Value) {
    let args = [
        "provisional",
        "--review",
        "worker:000000000003",
        "--in",
        "manager",
    ];
    let out = s.cmd(&args).output().unwrap();
    (out.status.code().unwrap(), json(&out.stdout))
}

/// koto keeps such a review `awaiting`, since no answer it checked ends it. The
/// pick is the owner's all the same, so they aren't asked twice.
#[test]
fn a_pick_answer_recorded_ends_the_review() {
    for (pick, outcome, overturned) in [
        ("Confirm", "stands", false),
        ("Overturn", "overturned", true),
    ] {
        let s = closed_on_intent(&from_prompt(pick), by_answer());
        let j = listing(&s, &["--awaiting-review"]);
        assert_eq!(j["decisions"], json!([]), "{pick}: {j}");
        let j = listing(&s, &[]);
        let d = &j["decisions"][0];
        assert_eq!(
            d["review_state"],
            json!("reviewed on the owner's intent"),
            "{d}"
        );
        assert_eq!(d["outcome"], json!(outcome), "{d}");
        assert_eq!(d["overturned"], json!(overturned), "{d}");
        assert_eq!(d["owner_said"], json!(pick), "{d}");
        // Never called more than it is.
        let text = d.to_string();
        for word in ["confirmed", "checked", "verified"] {
            assert!(!text.contains(word), "{word}: {d}");
        }
        let (code, v) = review(&s);
        assert_eq!(code, 1, "{v}");
        let message = v["error"]["message"].as_str().unwrap();
        assert!(message.contains("reviewed on the owner's intent"), "{v}");
        assert_eq!(s.writes(), Vec::<String>::new());
    }
}

/// An overturn is told as what it asks of the session, not as a label alone.
#[test]
fn an_overturn_says_what_the_session_has_to_do() {
    let s = closed_on_intent(&from_prompt("Overturn"), by_answer());
    let d = listing(&s, &[])["decisions"][0].clone();
    let next = d["next"].as_str().unwrap();
    assert!(next.contains("The owner overturned this decision"), "{d}");
    assert!(next.contains("worker has to undo it"), "{d}");
    let s = closed_on_intent(&from_prompt("Confirm"), by_answer());
    let d = listing(&s, &[])["decisions"][0].clone();
    assert_eq!(d["next"], Value::Null, "{d}");
}

/// Words that only quote the owner, whatever they say and link to, and a close
/// with no mark, or with the name from anywhere but the call, end no review.
#[test]
fn a_close_without_the_mark_of_answer_ends_no_review() {
    let unknown = json!({"value": "unknown", "source": "observed"});
    let observed = json!({"value": "shirabe-question-answer", "source": "observed"});
    for (words, agent) in [
        ("Confirm".to_string(), unknown.clone()),
        ("Overturn".to_string(), unknown.clone()),
        (from_prompt("Confirm"), unknown),
        (from_prompt("Confirm"), observed),
        (from_prompt("Confirm"), Value::Null),
    ] {
        let s = closed_on_intent(&words, agent.clone());
        for more in [&["--awaiting-review"][..], &[]] {
            let j = listing(&s, more);
            let d = &j["decisions"][0];
            assert_eq!(d["review_state"], json!("awaiting"), "{agent}: {j}");
            assert_eq!(d["overturned"], json!(false), "{agent}: {j}");
            assert_eq!(d["outcome"], Value::Null, "{agent}: {j}");
        }
        let (code, v) = review(&s);
        assert_eq!(code, 0, "{agent}: {v}");
        assert_eq!(v["raised"], json!(true), "{agent}: {v}");
    }
}

/// A marked close koto doesn't count, or one that isn't what closed the
/// question, is no review either.
#[test]
fn a_marked_close_that_is_not_in_effect_ends_no_review() {
    for (field, value) in [
        ("counted", json!(false)),
        ("id", json!("000000000012")),
        ("session", json!("worker")),
    ] {
        let s = closed_on_intent(&from_prompt("Confirm"), by_answer());
        let path = s.data.join("history/sid-manager_000000000009");
        let mut h = json(&std::fs::read(&path).unwrap());
        h["entries"][0][field] = value;
        std::fs::write(&path, h.to_string()).unwrap();
        let d = listing(&s, &["--awaiting-review"])["decisions"][0].clone();
        assert_eq!(d["review_state"], json!("awaiting"), "{field}: {d}");
    }
}

/// Words of the owner's own end the review, and only reading them tells
/// whether the decision changes: the same for an answer koto checked.
#[test]
fn the_owners_own_words_are_shown_and_not_called_an_overturn() {
    let words = "Fine for now (really), but which index does it use?";
    let relayed = closed_on_intent(&from_prompt(words), by_answer());
    let answered = Standin::new();
    let reviewed = provisional(
        "worker",
        "000000000003",
        "2026-11-27T10:00:00Z",
        json!({"state": "reviewed", "question": "sid-manager/000000000009", "answer": {"text": words, "reading": "verified", "decider": {"kind": "person", "handle": "owner"}}}),
        "below",
    );
    answered.write(
        "attempts/manager",
        json!({"v": 1, "at": "manager", "attempts": [reviewed], "unreadable": []}).to_string(),
    );
    show_judgment(&answered, "worker", "000000000003", "provisional");
    for s in [relayed, answered] {
        let d = listing(&s, &[])["decisions"][0].clone();
        assert_eq!(d["outcome"], json!("answered in the owner's words"), "{d}");
        assert_eq!(d["overturned"], json!(false), "{d}");
        assert_eq!(d["owner_said"], json!(words), "{d}");
        let next = d["next"].as_str().unwrap();
        for part in ["Read", "nothing changes", "answer it", "Otherwise"] {
            assert!(next.contains(part), "{part}: {d}");
        }
    }
}

/// A question at `identity`, `<session id>/<id>`, as `koto decisions list`
/// prints one that cites `worker`'s decision.
fn citing(identity: &str, time: &str) -> Value {
    citing_decision(identity, time, "000000000003")
}

/// As [`citing`], for `worker`'s decision `decision`.
fn citing_decision(identity: &str, time: &str, decision: &str) -> Value {
    let (sid, id) = identity.split_once('/').unwrap();
    json!({"id": id, "session": sid.trim_start_matches("sid-"), "status": "in-effect",
        "decision": {"kind": "escalate", "id": id, "time": time,
            "session": {"id": sid, "name": sid.trim_start_matches("sid-")},
            "basis": [{"session": "worker", "id": decision}]}})
}

fn write_list(s: &Standin, file: &str, entries: Vec<Value>) {
    s.write(
        file,
        json!({"v": 1, "session": file, "decisions": entries}).to_string(),
    );
}

/// How the review question at a history was closed.
enum Close<'a> {
    /// `question answer` closed it on this pick.
    Pick(&'a str),
    /// The owner answered it and koto checked the answer.
    Checked(&'a str),
    /// Closed with no answer of the owner's: koto's word for how.
    Other(&'a str),
}

/// The history of the question at `identity`, closed as `how` by the entry
/// `id` in the log of `session`.
fn closed(s: &Standin, identity: &str, session: &str, id: &str, time: &str, how: Close) {
    let (sid, q) = identity.split_once('/').unwrap();
    let base = |kind: &str| {
        json!({"kind": kind, "session": session, "id": id,
               "session_id": format!("sid-{session}"), "time": time})
    };
    let with = |mut v: Value, more: Value| {
        v.as_object_mut()
            .unwrap()
            .extend(more.as_object().unwrap().clone());
        v
    };
    let (answer, close, entry) = match how {
        Close::Pick(p) => {
            let words = json!({"words": from_prompt(p), "source_link": "prompt:h/t/1"});
            let close = with(base("settled-on-intent"), words);
            let by = json!({"counted": true, "decider": {"kind": "session", "agent": by_answer()}});
            (Value::Null, close.clone(), with(close, by))
        }
        Close::Checked(p) => {
            let a = with(
                base("answer"),
                json!({"text": p, "decider": {"kind": "person", "handle": "owner"}}),
            );
            (a.clone(), Value::Null, with(a, json!({"counted": true})))
        }
        Close::Other(kind) => {
            let close = with(base(kind), json!({"words": "please overturn it"}));
            let by = json!({"counted": true, "decider": {"kind": "session",
                "agent": {"value": "unknown", "source": "observed"}}});
            (Value::Null, close.clone(), with(close, by))
        }
    };
    s.write(
        &format!("history/{sid}_{q}"),
        json!({"v": 1, "identity": identity,
               "raiser": {"name": sid.trim_start_matches("sid-"), "id": sid},
               "question": {"id": q}, "open": false, "answer": answer,
               "closed_by": close, "entries": [entry]})
        .to_string(),
    );
}

const FIRST: &str = "sid-manager/000000000009";
const SECOND: &str = "sid-manager/000000000012";

/// worker's decision as `at` reads it, its review `review`.
fn decision_at(at: &str, review: Value) -> Standin {
    let s = Standin::new();
    let d = provisional(
        "worker",
        "000000000003",
        "2026-11-27T10:00:00Z",
        review,
        "below",
    );
    s.write(
        &format!("attempts/{at}"),
        json!({"v": 1, "at": at, "attempts": [d], "unreadable": []}).to_string(),
    );
    show_judgment(&s, "worker", "000000000003", "provisional");
    s
}

fn awaiting_first() -> Value {
    json!({"state": "awaiting", "question": FIRST})
}

/// The review koto gives for an answer `text` it checked on the first question.
fn reviewed_first(text: &str) -> Value {
    json!({"state": "reviewed", "question": FIRST, "answer": {"session": "manager",
        "id": "000000000010", "text": text, "reading": "verified",
        "decider": {"kind": "person", "handle": "owner"}}})
}

fn both_listed(s: &Standin) {
    let times = [
        (FIRST, "2026-11-27T10:30:00Z"),
        (SECOND, "2026-11-27T10:50:00Z"),
    ];
    write_list(
        s,
        "list/manager",
        times.iter().map(|(q, t)| citing(q, t)).collect(),
    );
}

fn refused_review(s: &Standin) -> String {
    let (code, v) = review(s);
    assert_eq!(code, 1, "{v}");
    assert_eq!(v["error"]["field"], json!("review"), "{v}");
    assert_eq!(s.writes(), Vec::<String>::new());
    v["error"]["message"].as_str().unwrap().to_string()
}

/// koto names the first of two closed review questions. The owner's pick on
/// the second is the review all the same, however the first was closed.
#[test]
fn a_pick_on_a_later_review_question_ends_the_review() {
    for how in ["settled-on-intent", "withdrawn", "moot"] {
        for (pick, outcome) in [("Confirm", "stands"), ("Overturn", "overturned")] {
            let s = decision_at("manager", awaiting_first());
            both_listed(&s);
            let t = "2026-11-27T11:00:00Z";
            closed(&s, FIRST, "manager", "000000000010", t, Close::Other(how));
            closed(&s, SECOND, "manager", "000000000013", t, Close::Pick(pick));
            let j = listing(&s, &[]);
            let d = &j["decisions"][0];
            assert_eq!(d["outcome"], json!(outcome), "{how}: {d}");
            assert_eq!(d["owner_said"], json!(pick), "{how}: {d}");
            assert_eq!(
                d["review_state"],
                json!("reviewed on the owner's intent"),
                "{how}: {d}"
            );
            assert_eq!(j["unreadable"], json!([]), "{how}: {j}");
            assert_eq!(
                listing(&s, &["--awaiting-review"])["decisions"],
                json!([]),
                "{how}"
            );
            let message = refused_review(&s);
            assert!(message.contains(SECOND), "{how}: {message}");
        }
    }
}

/// The second question can be another session's: one below the reader, or the
/// one above it that also raised the question koto names.
#[test]
fn a_later_review_question_of_another_session_is_found() {
    let below = "sid-lead/000000000004";
    let s = decision_at("manager", awaiting_first());
    let t = "2026-11-27T11:00:00Z";
    write_list(
        &s,
        "list/manager",
        vec![citing(FIRST, "2026-11-27T10:30:00Z")],
    );
    write_list(
        &s,
        "list-below/manager",
        vec![citing(below, "2026-11-27T10:50:00Z")],
    );
    closed(
        &s,
        FIRST,
        "manager",
        "000000000010",
        t,
        Close::Other("withdrawn"),
    );
    closed(
        &s,
        below,
        "manager",
        "000000000013",
        t,
        Close::Pick("Overturn"),
    );
    let d = listing(&s, &[])["decisions"][0].clone();
    assert_eq!(d["outcome"], json!("overturned"), "{d}");

    let s = decision_at("worker", awaiting_first());
    both_listed(&s);
    closed(
        &s,
        FIRST,
        "manager",
        "000000000010",
        t,
        Close::Other("withdrawn"),
    );
    closed(
        &s,
        SECOND,
        "manager",
        "000000000013",
        t,
        Close::Pick("Overturn"),
    );
    let out = s.cmd(&["provisional", "--in", "worker"]).assert().success();
    let j = json(&out.get_output().stdout);
    assert_eq!(j["decisions"][0]["outcome"], json!("overturned"), "{j}");
}

/// The owner's own pick outranks a close on their quoted intent, also one
/// recorded after it.
#[test]
fn the_owners_own_pick_outranks_a_newer_close_on_their_intent() {
    let s = decision_at("manager", awaiting_first());
    both_listed(&s);
    let (early, late) = ("2026-11-27T11:00:00Z", "2026-11-27T12:00:00Z");
    closed(
        &s,
        FIRST,
        "manager",
        "000000000010",
        early,
        Close::Pick("Overturn"),
    );
    let other = Close::Other("settled-on-intent");
    closed(&s, SECOND, "manager", "000000000013", late, other);
    let d = listing(&s, &[])["decisions"][0].clone();
    assert_eq!(d["outcome"], json!("overturned"), "{d}");
    assert!(refused_review(&s).contains(FIRST));
}

/// Of several picks in one log the last recorded counts, whatever their times
/// say, and an answer koto checked is one of them.
#[test]
fn the_latest_of_the_owners_own_answers_in_one_log_counts() {
    for checked in [false, true] {
        for (first, second) in [("10", "13"), ("13", "10")] {
            let review = if checked {
                reviewed_first("Overturn")
            } else {
                awaiting_first()
            };
            let s = decision_at("manager", review);
            both_listed(&s);
            let on_first = if checked {
                Close::Checked("Overturn")
            } else {
                Close::Pick("Overturn")
            };
            // The times say the opposite of the log's order.
            let (a, b) = (format!("0000000000{first}"), format!("0000000000{second}"));
            let time = |id: &str| {
                if id < "0000000000115" {
                    "2026-11-27T12:00:00Z"
                } else {
                    "2026-11-27T11:00:00Z"
                }
            };
            closed(&s, FIRST, "manager", &a, time(&a), on_first);
            closed(&s, SECOND, "manager", &b, time(&b), Close::Pick("Confirm"));
            let d = listing(&s, &[])["decisions"][0].clone();
            let said = if first < second {
                "Confirm"
            } else {
                "Overturn"
            };
            assert_eq!(d["owner_said"], json!(said), "{checked} {first}: {d}");
            assert_eq!(d["overturned"], json!(said == "Overturn"), "{d}");
        }
    }
}

/// Two logs have no order between them: two answers that differ are both
/// named and neither is picked, and two that agree are one answer.
#[test]
fn answers_in_two_logs_that_differ_are_both_named_and_neither_picked() {
    let old = "sid-lead/000000000004";
    let build = |second: &str| {
        let s = decision_at("manager", awaiting_first());
        write_list(
            &s,
            "list/manager",
            vec![citing(FIRST, "2026-11-27T10:30:00Z")],
        );
        write_list(
            &s,
            "list-below/manager",
            vec![citing(old, "2026-11-27T10:50:00Z")],
        );
        let (early, late) = ("2026-11-27T11:00:00Z", "2026-11-27T12:00:00Z");
        closed(
            &s,
            FIRST,
            "manager",
            "000000000010",
            early,
            Close::Pick("Overturn"),
        );
        closed(&s, old, "lead", "000000000005", late, Close::Pick(second));
        s
    };
    let s = build("Confirm");
    let d = listing(&s, &[])["decisions"][0].clone();
    assert_eq!(d["outcome"], json!("can't be told"), "{d}");
    assert_eq!(d["overturned"], json!(false), "{d}");
    assert_eq!(d["owner_said"], Value::Null, "{d}");
    assert_eq!(d["answers"].as_array().unwrap().len(), 2, "{d}");
    let next = d["next"].as_str().unwrap();
    let message = refused_review(&s);
    for part in ["\"Overturn\" in manager", "\"Confirm\" in lead"] {
        assert!(next.contains(part), "{part}: {d}");
        assert!(message.contains(part), "{part}: {message}");
    }
    assert!(next.contains("stays as it is"), "{d}");
    // It waits for no review question, so none is put to the owner.
    assert_eq!(listing(&s, &["--awaiting-review"])["decisions"], json!([]));

    let d = listing(&build("Overturn"), &[])["decisions"][0].clone();
    assert_eq!(d["outcome"], json!("overturned"), "{d}");
    assert_eq!(d.get("answers"), None, "{d}");
}

/// A read that fails is not "nothing there": the decision is named, nothing is
/// raised, and what koto itself read is still shown.
#[test]
fn a_failed_read_of_the_other_review_questions_is_said() {
    let t = "2026-11-27T11:00:00Z";
    let list = "decisions list manager --format v1 --kind escalate";
    for fail in [
        format!("{list} --below|io_error|the store can't be read"),
        "decisions history sid-manager/000000000012|io_error|the store can't be read".to_string(),
    ] {
        let s = decision_at("manager", awaiting_first());
        both_listed(&s);
        closed(
            &s,
            FIRST,
            "manager",
            "000000000010",
            t,
            Close::Other("withdrawn"),
        );
        s.write("fail", &fail);
        for more in [&[][..], &["--awaiting-review"]] {
            let j = listing(&s, more);
            let d = &j["decisions"][0];
            assert_eq!(d["outcome"], Value::Null, "{fail}: {j}");
            assert!(d["next"].as_str().unwrap().contains("isn't known"), "{j}");
            let u = &j["unreadable"][0];
            assert_eq!(u["decision"], json!("worker:000000000003"), "{fail}: {j}");
            assert!(
                u["reason"].as_str().unwrap().contains("can't be read"),
                "{j}"
            );
        }
        let (code, v) = review(&s);
        assert_ne!(code, 0, "{fail}: {v}");
        assert!(
            v["error"]["message"]
                .as_str()
                .unwrap()
                .contains("can't be read"),
            "{v}"
        );
        assert_eq!(s.writes(), Vec::<String>::new(), "{fail}");
    }
    let s = decision_at("manager", reviewed_first("Overturn"));
    both_listed(&s);
    s.write(
        "fail",
        &format!("{list} --below|io_error|the store can't be read"),
    );
    closed(
        &s,
        FIRST,
        "manager",
        "000000000010",
        t,
        Close::Checked("Overturn"),
    );
    closed(
        &s,
        SECOND,
        "manager",
        "000000000013",
        t,
        Close::Other("withdrawn"),
    );
    let j = listing(&s, &[]);
    let d = &j["decisions"][0];
    assert_eq!(d["outcome"], json!("overturned"), "{j}");
    let next = d["next"].as_str().unwrap();
    assert!(next.contains("has to undo it"), "{d}");
    assert!(next.contains("later answer can't be ruled out"), "{d}");
    assert_eq!(j["unreadable"].as_array().unwrap().len(), 1, "{j}");
}

/// An entry koto lists without being able to read it can be a review question.
#[test]
fn an_entry_koto_could_not_read_leaves_the_review_in_doubt() {
    let s = decision_at("manager", awaiting_first());
    let t = "2026-11-27T11:00:00Z";
    closed(
        &s,
        FIRST,
        "manager",
        "000000000010",
        t,
        Close::Other("withdrawn"),
    );
    let damaged = json!({"id": "000000000012", "session": "manager",
        "status": "unreadable", "reason": "not JSON"});
    write_list(
        &s,
        "list/manager",
        vec![citing(FIRST, "2026-11-27T10:30:00Z"), damaged],
    );
    let j = listing(&s, &[]);
    assert_eq!(j["unreadable"][0]["reason"], json!("not JSON"), "{j}");
    let (code, v) = review(&s);
    assert_ne!(code, 0, "{v}");
    assert_eq!(s.writes(), Vec::<String>::new());
}

/// A decision with one review question reads as it did before the others were
/// looked for, and its question isn't read again.
#[test]
fn a_decision_with_one_review_question_reads_as_koto_gives_it() {
    let s = decision_at("manager", reviewed_first("Overturn"));
    // A question of an earlier session named worker, about its own decision.
    write_list(
        &s,
        "list/manager",
        vec![
            citing("sid-manager/000000000002", "2026-11-27T09:00:00Z"),
            citing(FIRST, "2026-11-27T10:30:00Z"),
        ],
    );
    let j = listing(&s, &[]);
    let mut d = j["decisions"][0].clone();
    d.as_object_mut().unwrap().remove("age_seconds");
    let mut review = reviewed_first("Overturn");
    review["answer"]["decider"] = json!({"kind": "person", "handle": "owner"});
    assert_eq!(
        d,
        json!({"entry": "worker:000000000003", "session": "worker", "id": "000000000003",
            "identity": "sid-worker/000000000003", "what": "table name",
            "chosen": "cache_entries", "undo_reason": "a rename touches one migration",
            "reason": REASON, "time": "2026-11-27T10:00:00Z", "below": true,
            "review_state": "reviewed", "outcome": "overturned", "overturned": true,
            "owner_said": "Overturn",
            "next": "The owner overturned this decision: worker has to undo it.",
            "review": review})
    );
    assert_eq!(j["unreadable"], json!([]), "{j}");
    let read = s
        .log()
        .iter()
        .filter(|l| l.starts_with("decisions history"))
        .count();
    assert_eq!(read, 0, "{:?}", s.log());
}

/// The refusal calls the review what the listing calls it: reviewed when koto
/// checked the owner's answer, and on their intent only when it didn't.
#[test]
fn the_refusal_tells_a_checked_answer_from_one_on_the_owners_intent() {
    for (how, checked) in [
        (Close::Checked("Overturn"), true),
        (Close::Pick("Overturn"), false),
    ] {
        let s = decision_at("manager", awaiting_first());
        both_listed(&s);
        let t = "2026-11-27T11:00:00Z";
        closed(
            &s,
            FIRST,
            "manager",
            "000000000010",
            t,
            Close::Other("withdrawn"),
        );
        closed(&s, SECOND, "manager", "000000000013", t, how);
        let state = listing(&s, &[])["decisions"][0]["review_state"].clone();
        let state = state.as_str().unwrap();
        let message = refused_review(&s);
        assert!(
            message.contains(&format!("is already {state}, by ")),
            "{message}"
        );
        assert!(message.contains(SECOND), "{message}");
        assert_eq!(message.contains("intent"), !checked, "{message}");
    }
}

/// The history of the question at `identity` while it is open.
fn still_open(s: &Standin, identity: &str) {
    let (sid, q) = identity.split_once('/').unwrap();
    s.write(
        &format!("history/{sid}_{q}"),
        json!({"v": 1, "identity": identity,
               "raiser": {"name": sid.trim_start_matches("sid-"), "id": sid},
               "question": {"id": q}, "open": true, "answer": null,
               "closed_by": null, "entries": []})
        .to_string(),
    );
}

/// koto names a review question that is still open before any closed one. The
/// owner's pick on another one is the review all the same, and the open one is
/// named beside it.
#[test]
fn a_pick_beside_a_review_question_still_open_ends_the_review() {
    for (named, answered) in [(FIRST, SECOND), (SECOND, FIRST)] {
        for (pick, outcome) in [("Confirm", "stands"), ("Overturn", "overturned")] {
            let s = decision_at("manager", json!({"state": "awaiting", "question": named}));
            both_listed(&s);
            still_open(&s, named);
            let t = "2026-11-27T11:00:00Z";
            closed(
                &s,
                answered,
                "manager",
                "000000000013",
                t,
                Close::Pick(pick),
            );
            let j = listing(&s, &[]);
            let d = &j["decisions"][0];
            assert_eq!(d["outcome"], json!(outcome), "{named}: {d}");
            assert_eq!(d["owner_said"], json!(pick), "{named}: {d}");
            assert_eq!(d["still_open"], json!(named), "{d}");
            assert_eq!(listing(&s, &["--awaiting-review"])["decisions"], json!([]));
            let message = refused_review(&s);
            assert!(message.contains(answered), "{message}");
            assert!(
                message.contains(&format!("{named} is still open")),
                "{message}"
            );
        }
    }
}

/// With no answer of the owner's, the open question is the review as before.
#[test]
fn an_open_review_question_beside_a_closed_one_still_awaits() {
    let s = decision_at("manager", json!({"state": "awaiting", "question": SECOND}));
    both_listed(&s);
    let t = "2026-11-27T11:00:00Z";
    closed(
        &s,
        FIRST,
        "manager",
        "000000000010",
        t,
        Close::Other("withdrawn"),
    );
    still_open(&s, SECOND);
    let d = listing(&s, &[])["decisions"][0].clone();
    assert_eq!(d["review_state"], json!("awaiting"), "{d}");
    assert_eq!(d["outcome"], Value::Null, "{d}");
    assert_eq!(d.get("still_open"), None, "{d}");
    let (code, v) = review(&s);
    assert_eq!((code, &v["raised"]), (0, &json!(false)), "{v}");
    assert_eq!(v["identity"], json!(SECOND), "{v}");
}
