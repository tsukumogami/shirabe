//! `shirabe question first --listing <file>`: what this machine's store holds
//! for the person beside a full listing that has come back.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const ID: &str = "harness-1";

/// The harness session holds one anchor and drives one live run, and `tree`
/// is what both of them hold.
fn driving(s: &Standin, tree: &[Value]) {
    s.write(
        &format!("workflows/{ID}"),
        json!({
            "v": 1, "harness_session": ID, "store": "local", "complete": true,
            "stop": null, "refused": 0, "current": "boss",
            "anchors": [{"name": format!("anchor-{ID}"), "holds": "recorded"}],
            "workflows": [{"name": "boss", "anchor": format!("anchor-{ID}"),
                "terminal": false, "read": "ok", "unreadable": []}],
        })
        .to_string(),
    );
    for at in ["boss".to_string(), format!("anchor-{ID}")] {
        s.write(
            &format!("open-at/{at}"),
            json!({"v": 1, "at": at, "questions": tree}).to_string(),
        );
    }
}

fn open_for_owner(s: &Standin, questions: &[Value]) {
    s.write(
        "open-person.json",
        json!({"v": 1, "person": "owner", "questions": questions}).to_string(),
    );
}

/// A question as koto's local lists print it, asked `hours` ago on `machine`.
fn asked(identity: &str, hours: u64, machine: Option<&str>) -> Value {
    let owner = json!({"kind": "person", "handle": "owner", "typed": true});
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let (session, id) = identity.rsplit_once('/').unwrap();
    let mut q = json!({
        "identity": identity, "session": session, "id": id,
        "need": "decision", "text": "Which store?",
        "addressee": owner, "addressees": [owner], "relation": "raised",
        "time": stamp(now - hours * 3600 - 60),
    });
    if let Some(m) = machine {
        q["raised_in"] = json!({"home_id": "h-1", "machine": m});
    }
    q
}

/// `seconds` since the epoch as koto writes a time.
fn stamp(seconds: u64) -> String {
    let (days, rest) = ((seconds / 86400) as i64, seconds % 86400);
    // Days to a civil date, by Howard Hinnant's algorithm.
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}Z",
        rest / 3600,
        rest % 3600 / 60,
        rest % 60
    )
}

/// What `pending` prints, as far as `first` reads it, with every entry the
/// owner's.
fn listing(state: &str, questions: &[&str], needs: &[&str]) -> Value {
    let of = |ids: &[&str]| -> Vec<Value> { ids.iter().map(|i| entry(i, true)).collect() };
    json!({"v": 1, "listing": state, "questions": of(questions), "needs": of(needs),
        "met": [], "held": [], "kept": [], "incomplete": [], "unread_questions": []})
}

/// One entry of a listing's `questions`, `needs`, `met` or `held`.
fn entry(identity: &str, for_owner: bool) -> Value {
    json!({"identity": identity, "for_owner": for_owner})
}

fn first(s: &Standin, args: &[&str]) -> Value {
    let mut all = vec!["first"];
    all.extend(args);
    let out = s
        .cmd(&all)
        .env("CLAUDE_CODE_SESSION_ID", ID)
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    json(&out.stdout)
}

/// `first` given `listing` as the file `pending`'s output went to.
fn after(s: &Standin, listing: &str) -> Value {
    let file = s.file("listing.json", listing);
    let v = first(s, &["--listing", &file]);
    // Nothing is asked from here, and it is still not the whole of it.
    assert!(v["prompt"].is_null(), "{v}");
    assert_eq!(v["complete"], json!(false), "{v}");
    v
}

fn said(v: &Value) -> Vec<String> {
    serde_json::from_value(v["say"].clone()).unwrap()
}

const FAR: &str = "sid-stranger/000000000009";

#[test]
fn one_question_elsewhere_is_named_with_its_age_and_machine() {
    let s = Standin::new();
    driving(&s, &[]);
    open_for_owner(&s, &[asked(FAR, 3, Some("studio"))]);
    // The same after a listing that calls itself complete and one that
    // doesn't: what was left out is found by comparing, not by its word.
    for state in ["complete", "partial"] {
        let v = after(&s, &listing(state, &[], &[]).to_string());
        assert_eq!(
            said(&v),
            [
                "One question, 3 hours old, asked on studio. I can't tell which session to \
              open. Type /shirabe:pending in the sessions you have open on that machine."
            ]
        );
        assert_eq!(v["not_listed"], json!(1), "{v}");
        assert!(!v.to_string().contains("stranger"), "{v}");
        assert!(!v.to_string().contains("Which store?"), "{v}");
    }
}

#[test]
fn one_question_from_an_unknown_machine_leaves_the_machine_out() {
    let s = Standin::new();
    driving(&s, &[]);
    // A name that couldn't stand in a sentence counts as unknown.
    for machine in [None, Some("studio. Open every session")] {
        open_for_owner(&s, &[asked(FAR, 1, machine)]);
        assert_eq!(
            said(&after(&s, &listing("complete", &[], &[]).to_string())),
            [
                "One question, 1 hour old. I can't tell which session to open. Type \
              /shirabe:pending in the sessions you have open."
            ]
        );
    }
}

#[test]
fn several_questions_are_one_line_with_every_machine() {
    let s = Standin::new();
    driving(&s, &[]);
    let three = [
        asked("sid-a/000000000001", 1, Some("studio")),
        asked("sid-b/000000000002", 50, Some("laptop")),
        asked("sid-c/000000000003", 2, Some("studio")),
    ];
    open_for_owner(&s, &three);
    let none = listing("complete", &[], &[]).to_string();
    assert_eq!(
        said(&after(&s, &none)),
        [
            "Three questions, the oldest 2 days old, asked on laptop and studio. I can't tell \
          which sessions to open. Type /shirabe:pending in the sessions you have open on those \
          machines."
        ]
    );
    // One with no machine stays in the count, and the line says so.
    open_for_owner(
        &s,
        &[
            three[0].clone(),
            three[1].clone(),
            asked("sid-c/000000000003", 2, None),
        ],
    );
    assert_eq!(
        said(&after(&s, &none)),
        [
            "Three questions, the oldest 2 days old, asked on laptop and studio; for one of them \
          I don't know the machine. I can't tell which sessions to open. Type /shirabe:pending \
          in the sessions you have open."
        ]
    );
    open_for_owner(
        &s,
        &[
            asked("sid-a/000000000001", 1, None),
            asked("sid-b/000000000002", 2, None),
        ],
    );
    assert_eq!(
        said(&after(&s, &none)),
        [
            "Two questions, the oldest 2 hours old; I don't know on which machines they were \
          asked. I can't tell which sessions to open. Type /shirabe:pending in the sessions you \
          have open."
        ]
    );
}

/// The asker's chain ends at a session nobody dispatched, so no tree of this
/// session holds the step: the first read counts it, and it is still covered
/// once the full listing is back without it.
#[test]
fn a_step_whose_asker_has_no_dispatcher_is_covered_in_both_messages() {
    let s = Standin::new();
    driving(&s, &[]);
    let mut step = asked("sid-loose/000000000004", 3, Some("studio"));
    step["need"] = json!("reserved-step");
    s.write("chain/loose", r#"{"v":1,"chain":[{"name":"loose"}]}"#);
    open_for_owner(&s, &[step]);
    let v = first(&s, &[]);
    assert_eq!(v["elsewhere"], json!(1), "{v}");
    assert_eq!(
        said(&v)[0],
        "One question waits on you that I haven't found under this session."
    );
    for state in ["complete", "partial"] {
        let say = said(&after(&s, &listing(state, &[], &[]).to_string()));
        assert!(say[0].starts_with("One question, 3 hours old"), "{say:?}");
    }
}

#[test]
fn what_the_listing_holds_is_not_said_again() {
    let s = Standin::new();
    driving(&s, &[]);
    open_for_owner(
        &s,
        &[
            asked("sid-a/000000000001", 1, None),
            asked("sid-b/000000000002", 1, None),
            asked("sid-c/000000000003", 1, None),
        ],
    );
    let ids = [
        "sid-a/000000000001",
        "sid-b/000000000002",
        "sid-c/000000000003",
    ];
    let v = after(&s, &listing("complete", &ids[..1], &ids[1..]).to_string());
    assert_eq!(
        (&v["say"], &v["not_listed"], &v["missing_here"]),
        (&json!([]), &json!(0), &json!([])),
        "{v}"
    );
    // What `elsewhere` counts doesn't depend on the listing.
    assert_eq!(v["elsewhere"], json!(3), "{v}");
    // The lists stand under `store` when the tree went unread, and a question
    // whose answer is kept here, or that couldn't be read, is listed too.
    let mut l = json!({"v": 1, "listing": "partial", "questions": null, "needs": null,
        "store": listing("", &ids[..1], &[])});
    l["store"]["kept"] = json!([{"identity": ids[1], "reply": "x"}]);
    l["store"]["unread_questions"] = json!([{"identity": ids[2]}]);
    assert_eq!(said(&after(&s, &l.to_string())), Vec::<String>::new());
}

/// A question of the session's own tree that the full listing left out is
/// named by its identity, so that it can be put to the person after all.
#[test]
fn a_question_of_this_session_the_listing_left_out_is_named() {
    let s = Standin::new();
    let q = s.serve("worker", "000000000001", &stored_of(&good()), "");
    let gone = s.serve("worker", "000000000002", &stored_of(&good()), "");
    let tree = [asked(&q, 1, None), asked(&gone, 1, None)];
    driving(&s, &tree);
    open_for_owner(&s, &tree);
    let v = after(&s, &listing("complete", &[&gone], &[]).to_string());
    assert_eq!(v["missing_here"], json!([q]), "{v}");
    assert_eq!(said(&v), [ONE_HERE]);
    let v = after(&s, &listing("complete", &[], &[]).to_string());
    assert_eq!(
        said(&v),
        [
            "Two questions in this session wait on you, and the full list doesn't show them as \
          waiting on you."
        ]
    );
    // Nobody knows what a list that couldn't be read shows.
    assert_eq!(
        said(&after(&s, "not json")),
        [UNREAD, "Two questions in this session wait on you."]
    );
}

const ONE_HERE: &str =
    "One question in this session waits on you, and the full list doesn't show it as waiting on \
     you.";

/// While the first prompt was open, a question that waited on a session was
/// passed up to the person. The listing began before that, so it still shows
/// the question under the session: it doesn't tell the person of it.
#[test]
fn a_question_passed_up_since_the_listing_began_is_named() {
    let s = Standin::new();
    let q = s.serve("worker", "000000000001", &stored_of(&good()), "");
    let tree = [asked(&q, 1, None)];
    driving(&s, &tree);
    open_for_owner(&s, &tree);
    for list in ["questions", "needs", "held"] {
        let mut l = listing("complete", &[], &[]);
        l[list] = json!([entry(&q, false)]);
        let in_store = json!({"v": 1, "listing": "partial", "questions": null, "store": l});
        for l in [l, in_store] {
            let v = after(&s, &l.to_string());
            assert_eq!(v["missing_here"], json!([q]), "{list}: {v}");
            assert_eq!(said(&v), [ONE_HERE], "{list}");
        }
    }
    // The same for one outside this session's tree.
    driving(&s, &[]);
    let mut l = listing("complete", &[], &[]);
    l["questions"] = json!([entry(&q, false)]);
    let v = after(&s, &l.to_string());
    assert_eq!(v["not_listed"], json!(1), "{v}");
    assert_eq!(v["elsewhere"], json!(1), "{v}");
}

/// `q` as the tree's list has it when that list was read before a session
/// passed the question up to the person.
fn still_with_boss(q: &str) -> Value {
    let mut l = asked(q, 1, None);
    l["addressee"] = json!({"kind": "session", "name": "boss"});
    l["addressees"] = json!([l["addressee"]]);
    l
}

/// The listing and this read's list of the tree both came before the pass-up,
/// and the store's list after it. The question's history, read last, says
/// whether it is still the person's.
#[test]
fn a_question_passed_up_between_the_two_reads_is_named_after_the_listing() {
    let s = Standin::new();
    let stored = stored_of(&good());
    let serve = |id: &str, h: &str| s.serve("worker", id, &stored, h);
    let closed = r#","open":false"#;
    let with_boss = r#","addressee":{"kind":"session","name":"boss"}"#;
    let passed_up = serve(
        "000000000001",
        r#","addressee":{"kind":"person","handle":"owner"}"#,
    );
    let up_and_closed = serve("000000000002", closed);
    let up_and_sent_back = serve("000000000003", with_boss);
    // These two were the person's when the tree was read, and no longer when
    // the store was.
    let closed_since = serve("000000000004", closed);
    let sent_back_since = serve("000000000005", with_boss);
    driving(
        &s,
        &[
            still_with_boss(&passed_up),
            still_with_boss(&up_and_closed),
            still_with_boss(&up_and_sent_back),
            asked(&closed_since, 1, None),
            asked(&sent_back_since, 1, None),
        ],
    );
    let store = [&passed_up, &up_and_closed, &up_and_sent_back];
    open_for_owner(&s, &store.map(|q| asked(q, 1, None)));

    let mut l = listing("complete", &[], &[]);
    l["questions"] = json!([
        entry(&passed_up, false),
        entry(&up_and_closed, false),
        entry(&up_and_sent_back, false)
    ]);
    let v = after(&s, &l.to_string());
    assert_eq!(v["missing_here"], json!([passed_up]), "{v}");
    assert_eq!(said(&v), [ONE_HERE], "{v}");
    assert_eq!(
        (&v["elsewhere"], &v["not_listed"]),
        (&json!(0), &json!(0)),
        "{v}"
    );
}

/// The second read, too, costs a passed-up question's own two calls more, and
/// nothing where no question was passed up.
#[test]
fn a_passed_up_question_costs_the_second_read_its_own_two_calls() {
    let calls = |passed_up: bool| {
        let s = Standin::new();
        let own = s.serve("worker", "000000000001", &stored_of(&good()), "");
        let other = s.serve("worker", "000000000002", &stored_of(&good()), "");
        driving(&s, &[asked(&own, 1, None), still_with_boss(&other)]);
        let mut store = vec![asked(&own, 1, None)];
        if passed_up {
            store.push(asked(&other, 1, None));
        }
        open_for_owner(&s, &store);
        let mut l = listing("complete", &[], &[]);
        l["questions"] = json!([entry(&other, false)]);
        let v = after(&s, &l.to_string());
        let missing = v["missing_here"].as_array().unwrap().len();
        assert_eq!(missing, store.len(), "{v}");
        s.log().len()
    };
    let (without, with) = (calls(false), calls(true));
    println!("koto calls: {without} with nothing passed up, {with} with one question passed up");
    // Six for the lists and where the session stands, two for `own`.
    assert_eq!((without, with), (8, 10));
}

/// The lists that hold only what the person is told of anyway, and a question
/// carried to a session that the listing still shows as the owner's.
#[test]
fn what_the_listing_shows_the_person_is_not_named_again() {
    let s = Standin::new();
    let owner = json!({"kind": "person", "handle": "owner", "typed": true});
    let boss = json!({"kind": "session", "name": "boss"});
    let carried = json!({"entry": "carried", "counted": true, "from": owner, "to": boss});
    let q = s.serve(
        "worker",
        "000000000001",
        &stored_of(&good()),
        &format!(",\"entries\":[{carried}]"),
    );
    let mut to_boss = asked(&q, 1, None);
    to_boss["addressee"] = boss.clone();
    to_boss["addressees"] = json!([owner, boss]);
    driving(&s, &[to_boss]);
    open_for_owner(&s, &[]);
    // It is the person's, so a listing without it leaves it out.
    let v = after(&s, &listing("complete", &[], &[]).to_string());
    assert_eq!(v["missing_here"], json!([q]), "{v}");

    let mut lists = vec![listing("complete", &[&q], &[])];
    for (list, e) in [
        ("met", entry(&q, true)),
        ("held", entry(&q, true)),
        ("kept", json!({"identity": q, "reply": "x"})),
        ("incomplete", json!({"identity": q, "reason": "x"})),
        ("unread_questions", json!({"identity": q})),
    ] {
        let mut l = listing("complete", &[], &[]);
        l[list] = json!([e]);
        lists.push(l);
    }
    for l in lists {
        let in_store = json!({"v": 1, "listing": "partial", "questions": null, "store": l});
        for l in [l, in_store] {
            let v = after(&s, &l.to_string());
            assert_eq!(
                (&v["say"], &v["missing_here"]),
                (&json!([]), &json!([])),
                "{l}"
            );
        }
    }
}

/// The second read couldn't read the session's own tree, so a question that
/// came to the person since the listing began may be missing from both.
#[test]
fn a_tree_the_second_read_couldnt_read_is_said() {
    let s = Standin::new();
    driving(&s, &[]);
    open_for_owner(&s, &[]);
    let l = listing("complete", &[], &[]).to_string();
    assert_eq!(said(&after(&s, &l)), Vec::<String>::new());
    s.write("fail", "decisions open --at boss|koto|broken||\n");
    let unread = ["Part of this session couldn't be read just now, so more may wait on you here."];
    assert_eq!(said(&after(&s, &l)), unread);

    // The same when koto couldn't read every run of the session, which the
    // full listing doesn't report. Each sign of it is enough by itself.
    let s = Standin::new();
    driving(&s, &[]);
    open_for_owner(&s, &[]);
    for (complete, refused) in [(false, 0), (true, 1)] {
        s.write(
            &format!("workflows/{ID}"),
            json!({
                "v": 1, "harness_session": ID, "store": "local", "complete": complete,
                "stop": null, "refused": refused, "current": "boss",
                "anchors": [{"name": format!("anchor-{ID}"), "holds": "recorded"}],
                "workflows": [{"name": "boss", "anchor": format!("anchor-{ID}"),
                    "terminal": false, "read": "ok", "unreadable": []}],
            })
            .to_string(),
        );
        assert_eq!(said(&after(&s, &l)), unread, "{complete} {refused}");
    }
}

/// The second read stopped before it read anything: neither the session's own
/// tree nor the rest of the store is known, and both are said.
#[test]
fn a_second_read_that_never_started_says_both_parts() {
    let s = Standin::new();
    driving(&s, &[]);
    open_for_owner(&s, &[]);
    s.write("version", "0.1.0");
    let v = after(&s, &listing("complete", &[], &[]).to_string());
    assert_eq!(
        said(&v),
        [
            "Part of this session couldn't be read just now, so more may wait on you here.",
            "This machine's other sessions couldn't be read, so more may wait on you there."
        ],
        "{v}"
    );
}

/// A step that work is stopped on, raised on another machine: this machine's
/// store holds nothing of it, so the quick read can't know. It doesn't say that
/// nothing waits, and the full listing brings the step with what waits on it.
#[test]
fn a_step_stopped_on_another_machine_comes_with_the_listing() {
    let s = Standin::new();
    s.fleet_koto();
    driving(&s, &[]);
    open_for_owner(&s, &[]);
    let mut step = good();
    step["need"] = json!("credential");
    step["needed"] = json!("A deploy token for the staging account.");
    step["waiting"] = json!(["issue-12", "issue-13"]);
    let id = s.serve("far", "000000000001", &stored_of(&step), "");
    s.fleet(None, &[item(&id, "far", "studio", "person:owner")], &[]);

    let v = first(&s, &[]);
    assert_eq!((&v["found"], &v["complete"]), (&json!(0), &json!(false)));
    assert!(v["prompt"].is_null(), "{v}");
    let say = said(&v).join(" ").to_lowercase();
    assert!(!say.contains("nothing"), "{say}");

    let out = s
        .cmd(&["pending", "--in", "boss"])
        .env("CLAUDE_CODE_SESSION_ID", ID)
        .output()
        .unwrap();
    let full = json(&out.stdout);
    let need = &full["needs"][0];
    assert_eq!(need["identity"], json!(id), "{full}");
    assert_eq!(need["machine"], json!("studio"), "{full}");
    assert_eq!(need["waiting"], json!(2), "{full}");
    // The listing has it, so nothing more is said of it.
    let v = after(&s, &String::from_utf8(out.stdout).unwrap());
    assert_eq!(
        (&v["say"], &v["missing_here"]),
        (&json!([]), &json!([])),
        "{v}"
    );
}

/// What follows the last brace of a listing in the file of a background
/// command, byte for byte: the listing's own line end, then what the session's
/// harness adds.
const ENDING: &str = include_str!("fixtures/question/background-ending.txt");

const UNREAD: &str = "The full list couldn't be read, so this is only what this machine knows of.";

/// The output of a background command can hold more than the listing: what
/// went to stderr, and the line the harness adds once the command has ended.
#[test]
fn a_listing_is_found_among_what_else_its_file_holds() {
    let s = Standin::new();
    driving(&s, &[]);
    open_for_owner(&s, &[asked(FAR, 3, None)]);
    let l = listing("complete", &[FAR], &[]);
    let line = l.to_string();
    let ahead = "shirabe question pending: one read was slow\n";
    let other = "{\"v\":1,\"note\":\"listing\"}\n";
    let failed = ENDING.replace("code 0", "code 137");
    assert_ne!(failed, ENDING);
    for text in [
        format!("{line}{ENDING}"),
        format!("{ahead}{line}"),
        format!("{ahead}{line}{ENDING}"),
        format!("{line}{failed}"),
        format!("{other}{line}{ENDING}"),
        format!(
            "{ahead}{}{ENDING}",
            serde_json::to_string_pretty(&l).unwrap()
        ),
    ] {
        let v = after(&s, &text);
        assert_eq!(
            (&v["say"], &v["not_listed"]),
            (&json!([]), &json!(0)),
            "{text}"
        );
    }
}

#[test]
fn a_listing_that_was_cut_off_is_not_read() {
    let s = Standin::new();
    driving(&s, &[]);
    open_for_owner(&s, &[asked(FAR, 3, None)]);
    let l = listing("complete", &[FAR], &[]);
    let line = l.to_string();
    let pretty = serde_json::to_string_pretty(&l).unwrap();
    let cut = &line[..line.len() - 1];
    let cut_pretty = &pretty[..pretty.len() - 2];
    let refused = json!({"v": 1, "error": {"message": "no", "listing": "x"}}).to_string();
    for text in [
        format!("{cut}{ENDING}"),
        format!("{cut}\n{ENDING}"),
        format!("{cut_pretty}\n{ENDING}"),
        format!("{refused}\n{ENDING}"),
        // Not at the start of a line, so it's part of something else.
        format!("read {line}\n{ENDING}"),
        ENDING.to_string(),
    ] {
        assert_eq!(said(&after(&s, &text))[0], UNREAD, "{text}");
    }
}

#[test]
fn a_file_that_holds_no_listing_leaves_nothing_out() {
    let s = Standin::new();
    driving(&s, &[]);
    open_for_owner(&s, &[asked(FAR, 3, None)]);
    let refused = json!({"v": 1, "code": "koto", "error": {"message": "no"}}).to_string();
    for text in ["", "not json", refused.as_str()] {
        let say = said(&after(&s, text));
        assert_eq!(
            say[0],
            "The full list couldn't be read, so this is only what this machine knows of."
        );
        assert!(say[1].starts_with("One question, 3 hours old"), "{say:?}");
    }
    let v = first(&s, &["--listing", "/no/such/file"]);
    assert_eq!(said(&v).len(), 2, "{v}");
}

#[test]
fn a_store_that_cant_be_read_is_said_and_never_empty() {
    let s = Standin::new();
    driving(&s, &[]);
    s.write("fail", "decisions open --person owner|koto|broken||\n");
    let v = after(&s, &listing("complete", &[], &[]).to_string());
    assert!(v["not_listed"].is_null(), "{v}");
    assert_eq!(
        said(&v),
        ["This machine's other sessions couldn't be read, so more may wait on you there."]
    );
}
