//! `shirabe question render`: the question tool's input and the plain text,
//! byte for byte from the stored content, deterministic, batched in pending
//! order. Driven against the koto stand-in.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

fn render(s: &Standin, args: &[&str]) -> Value {
    let mut a = vec!["render"];
    a.extend_from_slice(args);
    let out = s.cmd(&a).assert().success().get_output().clone();
    json(&out.stdout)
}

fn tricky() -> Value {
    let mut v = good();
    v["context"] =
        json!("The café build runs \"nightly\" — and <b>markup</b> in its log stays text. ");
    v["question"] = json!("Which store should the cache use? ");
    v["options"][0]["label"] = json!("SQLite \"embedded\" ");
    v["options"][1]["label"] = json!("Postgres — shared");
    v
}

#[test]
fn header_question_and_labels_equal_the_stored_bytes() {
    let s = Standin::new();
    let stored = stored_of(&tricky());
    let identity = s.serve("solo", "000000000003", &stored, "");
    let r = render(&s, &[&identity]);
    let q = &r["prompts"][0]["questions"][0];
    let stored_v: Value = serde_json::from_slice(&stored).unwrap();
    assert_eq!(q["header"], json!(header(&identity)));
    assert_eq!(q["question"], stored_v["question"]);
    let labels: Vec<_> = q["options"]
        .as_array()
        .unwrap()
        .iter()
        .map(|o| o["label"].clone())
        .collect();
    let want: Vec<_> = stored_v["options"]
        .as_array()
        .unwrap()
        .iter()
        .map(|o| o["label"].clone())
        .collect();
    assert_eq!(labels, want);
    assert_eq!(q["multiSelect"], json!(false));
}

#[test]
fn the_question_is_context_problem_and_question_as_three_paragraphs() {
    let s = Standin::new();
    let v = good();
    let identity = s.serve("solo", "000000000003", &stored_of(&v), "");
    let r = render(&s, &[&identity]);
    let want = format!(
        "{}\n\n{}\n\n{}",
        v["context"].as_str().unwrap(),
        v["problem"].as_str().unwrap(),
        v["question"].as_str().unwrap()
    );
    assert_eq!(r["prompts"][0]["questions"][0]["question"], json!(want));
}

#[test]
fn descriptions_carry_the_reasons_with_the_recommendation_first() {
    let s = Standin::new();
    let v = good();
    let identity = s.serve("solo", "000000000003", &stored_of(&v), "");
    let r = render(&s, &[&identity]);
    let opts = r["prompts"][0]["questions"][0]["options"]
        .as_array()
        .unwrap()
        .clone();
    assert_eq!(
        opts[0]["description"],
        json!(format!(
            "Recommended. {}",
            stored_options(&v)[0]["reason"].as_str().unwrap()
        ))
    );
    assert_eq!(
        opts[1]["description"],
        stored_options(&v)[1]["reason"],
        "the reason and what happens next, each on its own line"
    );
    let text = r["prompts"][0]["text"].as_str().unwrap();
    for part in ["context", "problem", "question", "ground"] {
        assert!(text.contains(v[part].as_str().unwrap()), "{part}");
    }
    assert!(text.contains("Recommended: SQLite -- "));
    assert!(text.contains("Alternative: Postgres -- "));
    assert!(text.contains("Alternative: Redis -- "));
}

#[test]
fn a_long_reason_is_shortened_with_a_fixed_marker_and_control_characters_removed() {
    let s = Standin::new();
    let mut v = good();
    v["options"][1]["reason"] = json!(format!("line one\nline\ttwo {}", "r".repeat(1100)));
    let identity = s.serve("solo", "000000000003", &stored_without_next(&v), "");
    let r = render(&s, &[&identity]);
    let d = r["prompts"][0]["questions"][0]["options"][1]["description"]
        .as_str()
        .unwrap()
        .to_string();
    assert_eq!(d.len(), 1024);
    assert!(d.ends_with(" [shortened]"));
    assert!(d.starts_with("line onelinetwo "));
    // The rest isn't lost: the message gives that reason whole.
    let m = r["prompts"][0]["message"].as_str().unwrap();
    let whole = format!("Postgres, in full: line onelinetwo {}", "r".repeat(1100));
    assert!(m.contains(&whole), "{m}");
    assert_eq!(m.matches(", in full: ").count(), 1, "{m}");
}

#[test]
fn two_renders_and_one_with_another_in_print_the_same_bytes() {
    let s = Standin::new();
    let identity = s.serve("solo", "000000000003", &stored_of(&tricky()), "");
    let a = s
        .cmd(&["render", &identity])
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    let b = s
        .cmd(&["render", &identity])
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    let c = s
        .cmd(&["render", &identity, "--in", "manager"])
        .current_dir(&s.root)
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    assert_eq!(a, b);
    assert_eq!(a, c);
    let text = String::from_utf8(a).unwrap();
    // The identity names the raiser; nothing names the session asking or
    // the directory it asked from.
    assert!(!text.contains("manager") && !text.contains(s.root.to_str().unwrap()));
}

#[test]
fn golden_render_is_byte_identical() {
    let s = Standin::new();
    let stored = std::fs::read(fixture("golden-stored.json")).unwrap();
    let identity = s.serve("solo", "000000000003", &stored, "");
    let out = s
        .cmd(&["render", &identity])
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    assert_eq!(out, std::fs::read(fixture("golden-render.json")).unwrap());
}

/// Serve an open question for the owner with `waiting` work items raised at
/// `time`, in session `session`.
fn open_for_owner(
    s: &Standin,
    session: &str,
    waiting: usize,
    time: &str,
    depends: Option<&str>,
) -> (String, Value) {
    let mut v = good();
    v["label"] = json!(format!("q-{session}"));
    v["question"] = json!(format!("Which store should {session} use?"));
    v["waiting"] = json!((0..waiting).map(|i| format!("w{i}")).collect::<Vec<_>>());
    let mut stored = stored_of(&v);
    if let Some(d) = depends {
        stored.pop();
        stored.extend_from_slice(format!(",\"depends_on\":\"{d}\"}}").as_bytes());
    }
    let identity = s.serve(session, "000000000001", &stored, "");
    timed_history(s, &identity, time);
    s.fleet_koto();
    (
        identity.clone(),
        item(&identity, session, "this-host", "person:owner"),
    )
}

/// Give a served question's history the time it was raised at: what a
/// listing orders by.
fn timed_history(s: &Standin, identity: &str, time: &str) {
    let key = identity.replace('/', "_");
    let h = std::fs::read_to_string(s.data.join("history").join(&key)).unwrap();
    s.write(
        &format!("history/{key}"),
        h.replace(
            "\"content_stored\":true}",
            &format!("\"content_stored\":true,\"time\":\"{time}\"}}"),
        ),
    );
}

/// Serve the combined read's `items` for every position.
fn owner_items(s: &Standin, items: &[Value]) {
    s.fleet_koto();
    s.fleet(None, items, &[]);
}

#[test]
fn render_names_a_question_sent_up_to_an_anchor_that_has_closed() {
    let s = Standin::new();
    let gone = s.serve("solo", "000000000001", &stored_of(&good()), "");
    let mut v = good();
    v["label"] = json!("other");
    let up = s.serve("solo", "000000000002", &stored_of(&v), "");
    owner_items(
        &s,
        &[
            item(&gone, "solo", "this-host", "anchor:anchor-gone"),
            item(&up, "solo", "this-host", "anchor:anchor-up"),
        ],
    );
    s.write(
        "origin/anchor-gone-closed",
        r#"{"session":"anchor-gone-closed","via":null,"origin":{"state":"none"}}"#,
    );
    let r = render(&s, &["--person", "owner", "--in", "solo"]);
    assert_eq!(
        r["addressee_stopped"],
        json!([{"identity": gone, "addressee": "anchor:anchor-gone", "standing": "stopped"}])
    );
    // Both are still presented: a person can pass either up or withdraw it.
    let presented: Vec<Value> = r["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .flat_map(|p| p["identities"].as_array().unwrap().clone())
        .collect();
    assert_eq!(presented.len(), 2, "{r}");
}

#[test]
fn render_person_owner_batches_four_then_two_in_pending_order_with_the_held_one_out() {
    let s = Standin::new();
    let qs = [
        ("e", 1, "2026-11-27T09:00:05Z"),
        ("b", 3, "2026-11-27T09:00:02Z"),
        ("a", 5, "2026-11-27T09:00:01Z"),
        ("d", 2, "2026-11-27T09:00:03Z"),
        ("c2", 3, "2026-11-27T09:00:00Z"),
        ("f", 0, "2026-11-27T09:00:00Z"),
        ("g", 0, "2026-11-27T09:00:00Z"),
    ];
    let mut elements = vec![];
    let mut ids = std::collections::BTreeMap::new();
    for (name, w, t) in qs {
        let (id, e) = open_for_owner(&s, name, w, t, None);
        ids.insert(name, id);
        elements.push(e);
    }
    // g and f tie on count and time; f sorts first by identity. Drop g: six.
    elements.pop();
    let (held_id, held) = open_for_owner(&s, "h", 9, "2026-11-27T08:00:00Z", Some(&ids["a"]));
    elements.push(held);
    owner_items(&s, &elements);

    let r = render(&s, &["--person", "owner", "--in", "manager"]);
    let prompts = r["prompts"].as_array().unwrap();
    assert_eq!(prompts.len(), 2);
    let order: Vec<String> = prompts
        .iter()
        .flat_map(|p| p["identities"].as_array().unwrap().clone())
        .map(|v| v.as_str().unwrap().to_string())
        .collect();
    let want: Vec<String> = ["a", "c2", "b", "d", "e", "f"]
        .iter()
        .map(|n| ids[n].clone())
        .collect();
    assert_eq!(order, want);
    assert_eq!(prompts[0]["questions"].as_array().unwrap().len(), 4);
    assert_eq!(prompts[1]["questions"].as_array().unwrap().len(), 2);
    assert_eq!(r["held"], json!([held_id]));

    // Once `a` is answered, the held one is presented.
    let key = ids["a"].replace('/', "_");
    let h = std::fs::read_to_string(s.data.join("history").join(&key)).unwrap();
    s.write(
        &format!("history/{key}"),
        h.replace("\"open\":true", "\"open\":false"),
    );
    let left: Vec<Value> = elements
        .into_iter()
        .filter(|e| e["identity"] != json!(ids["a"]))
        .collect();
    owner_items(&s, &left);
    let r = render(&s, &["--person", "owner", "--in", "manager"]);
    assert_eq!(r["held"], json!([]));
    assert_eq!(r["prompts"][0]["identities"][0], json!(held_id));
}

/// The question tool records replies by the question's text, so two questions
/// with the same text never share a prompt.
#[test]
fn questions_with_the_same_text_are_put_in_prompts_of_their_own() {
    let s = Standin::new();
    let ask = |session: &str, question: &str| {
        let mut v = good();
        v["question"] = json!(question);
        s.serve(session, "000000000001", &stored_of(&v), "")
    };
    let a = ask("a", "Which store?");
    let b = ask("b", "Which region?");
    let c = ask("c", "Which store?");
    let d = ask("d", "Which host?");
    let r = render(&s, &[&a, &b, &c, &d]);
    let ids: Vec<Value> = r["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| p["identities"].clone())
        .collect();
    assert_eq!(ids, [json!([a, b]), json!([c, d])], "{r}");
}

#[test]
fn render_refuses_a_closed_question_naming_its_state() {
    for outcome in ["answered", "settled", "withdrawn"] {
        let s = Standin::new();
        let identity = s.serve("solo", "000000000003", &stored_of(&good()), "");
        let key = identity.replace('/', "_");
        let h = std::fs::read_to_string(s.data.join("history").join(&key)).unwrap();
        s.write(
            &format!("history/{key}"),
            h.replace(
                "\"open\":true,\"answer\":null",
                &format!("\"open\":false,\"answer\":{{\"outcome\":\"{outcome}\",\"id\":\"000000000009\"}}"),
            ),
        );
        let out = s
            .cmd(&["render", &identity])
            .assert()
            .code(8)
            .get_output()
            .clone();
        let j = json(&out.stdout);
        assert_eq!(j["error"]["code"], json!("question_closed"), "{outcome}");
        assert_eq!(j["error"]["state"], json!(outcome));
        assert!(j["error"]["message"].as_str().unwrap().contains(outcome));
        assert!(j.get("prompts").is_none());
    }
}

#[test]
fn render_person_owner_lists_what_it_cannot_present_under_incomplete() {
    let s = Standin::new();
    let (good_id, good_el) = open_for_owner(&s, "a", 1, "2026-11-27T09:00:00Z", None);
    // Raised with no packet: nothing stored to present.
    s.write(
        "history/sid-np_000000000001",
        r#"{"v":1,"raiser":{"name":"np","id":"sid-np"},"question":{"id":"000000000001"},"open":true,"answer":null,"entries":[]}"#,
    );
    // Its content is gone.
    let (gone_id, gone_el) = open_for_owner(&s, "gone", 1, "2026-11-27T09:00:01Z", None);
    std::fs::remove_file(s.data.join("content").join(gone_id.replace('/', "_"))).unwrap();
    let np = item("sid-np/000000000001", "np", "this-host", "person:owner");
    owner_items(&s, &[good_el, np, gone_el]);
    let r = render(&s, &["--person", "owner", "--in", "manager"]);
    assert_eq!(r["prompts"][0]["identities"], json!([good_id]));
    let inc: Vec<String> = r["incomplete"]
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["identity"].as_str().unwrap().to_string())
        .collect();
    assert!(inc.contains(&"sid-np/000000000001".to_string()), "{inc:?}");
    assert!(inc.contains(&gone_id), "{inc:?}");
}

#[test]
fn identities_with_the_same_time_order_by_identity_bytes() {
    let s = Standin::new();
    let (b, eb) = open_for_owner(&s, "zz", 1, "2026-11-27T09:00:00.500Z", None);
    let (a, ea) = open_for_owner(&s, "aa", 1, "2026-11-27T09:00:00.500Z", None);
    owner_items(&s, &[eb, ea]);
    let r = render(&s, &["--person", "owner", "--in", "manager"]);
    assert_eq!(r["prompts"][0]["identities"], json!([a, b]));
}

#[test]
fn a_standing_mark_opens_the_description_and_text_with_the_fixed_phrase() {
    let s = Standin::new();
    let mut v = good();
    v["options"][2]["standing"] = json!(true);
    let id1 = s.serve("solo", "000000000003", &stored_of(&v), "");
    let r = render(&s, &[&id1]);
    let o = r["prompts"][0]["questions"][0]["options"]
        .as_array()
        .unwrap()
        .clone();
    assert!(o[2]["description"]
        .as_str()
        .unwrap()
        .starts_with("This answer sets a standing rule. "));
    assert!(!o[1]["description"]
        .as_str()
        .unwrap()
        .starts_with("This answer"));
    assert!(r["prompts"][0]["text"]
        .as_str()
        .unwrap()
        .contains("This answer sets a standing rule. Alternative: Redis"));

    let mut q = good();
    q["standing"] = json!(true);
    let id2 = s.serve("other", "000000000003", &stored_of(&q), "");
    let r = render(&s, &[&id2]);
    for o in r["prompts"][0]["questions"][0]["options"]
        .as_array()
        .unwrap()
    {
        assert!(o["description"]
            .as_str()
            .unwrap()
            .starts_with("This answer sets a standing rule. "));
    }
}

#[test]
fn a_need_renders_as_a_request_with_no_options() {
    let s = Standin::new();
    let mut v = good();
    let o = v.as_object_mut().unwrap();
    o.insert("need".into(), json!("reserved-step"));
    o.insert("needed".into(), json!("Run the production migration."));
    let identity = s.serve("solo", "000000000003", &stored_of(&v), "");
    let a = s
        .cmd(&["render", &identity])
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    let b = s
        .cmd(&["render", &identity, "--in", "x"])
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    assert_eq!(a, b);
    let r = json(&a);
    assert_eq!(r["prompts"], json!([]));
    assert_eq!(r["requests"][0]["need"], json!("reserved-step"));
    assert!(r["requests"][0]["text"]
        .as_str()
        .unwrap()
        .contains("Run the production migration."));
}

#[test]
fn content_that_does_not_hash_to_its_packet_is_not_presented() {
    let s = Standin::new();
    let stored = stored_of(&good());
    let identity = s.serve("solo", "000000000003", &stored, "");
    let mut changed = stored.clone();
    let marker = b"MARKER-not-shown";
    let at = changed.windows(6).position(|w| w == b"SQLite").unwrap();
    changed.splice(at..at + 6, marker.iter().copied());
    s.write(&format!("content/{}", identity.replace('/', "_")), &changed);
    let out = s
        .cmd(&["render", &identity])
        .assert()
        .code(5)
        .get_output()
        .clone();
    let all = format!(
        "{}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(all.contains("content mismatch") && all.contains(&identity));
    assert!(!all.contains("MARKER") && !all.contains("build cache"));

    // pending lists it as incomplete.
    owner_items(&s, &[item(&identity, "solo", "this-host", "person:owner")]);
    let out = s
        .cmd(&["pending", "--in", "solo", "--person", "owner"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["questions"], json!([]));
    assert_eq!(p["incomplete"][0]["identity"], json!(identity));
}

#[test]
fn a_raised_question_with_no_content_renders_nothing_and_pending_names_the_withdrawal() {
    let s = Standin::new();
    let identity = s.serve("solo", "000000000003", &stored_of(&good()), "");
    std::fs::remove_file(s.data.join("content").join(identity.replace('/', "_"))).unwrap();
    let out = s
        .cmd(&["render", &identity])
        .assert()
        .code(5)
        .get_output()
        .clone();
    assert!(json(&out.stdout)["prompts"].is_null());
    owner_items(&s, &[item(&identity, "solo", "this-host", "person:owner")]);
    let out = s
        .cmd(&["pending", "--in", "solo", "--person", "owner"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    assert_eq!(p["questions"], json!([]));
    assert_eq!(
        p["incomplete"][0]["withdraw"],
        json!("koto decisions answer solo 000000000003 --in solo --outcome withdrawn --reason 'incomplete question' --by session")
    );
}

/// Four healthy questions for the owner, listed in `open-person.json`.
fn four_for_owner(s: &Standin) -> Vec<String> {
    let mut ids = Vec::new();
    let mut els = Vec::new();
    for (i, name) in ["a", "b", "c", "d"].iter().enumerate() {
        let (id, el) = open_for_owner(s, name, 1, &format!("2026-11-27T09:00:0{i}Z"), None);
        ids.push(id);
        els.push(el);
    }
    owner_items(s, &els);
    ids
}

/// Run `args`, expecting `code`, and return the parsed output, its raw text
/// and how long the command took.
fn timed(s: &Standin, args: &[&str], code: i32) -> (Value, String, std::time::Duration) {
    let t = std::time::Instant::now();
    let out = s.cmd(args).assert().code(code).get_output().clone();
    let took = t.elapsed();
    let text = String::from_utf8_lossy(&out.stdout).to_string();
    (serde_json::from_str(&text).unwrap(), text, took)
}

/// `pending` lists the tree with every question in `ids` named in
/// `unread_questions` with `code`, a message naming `command`, and none of
/// them listed or called incomplete.
fn assert_named_unread(j: &Value, text: &str, ids: &[String], code: &str, command: &str) {
    assert_eq!(j["listing"], json!("partial"), "{text}");
    assert!(
        j["unread"]
            .as_array()
            .unwrap()
            .contains(&json!("questions")),
        "{text}"
    );
    assert_eq!(j["questions_error"]["code"], json!(code), "{text}");
    let unread = j["unread_questions"].as_array().unwrap();
    for id in ids {
        let u = unread
            .iter()
            .find(|u| u["identity"] == json!(id))
            .unwrap_or_else(|| panic!("{id} not named: {text}"));
        assert_eq!(u["code"], json!(code), "{text}");
        assert!(u["message"].as_str().unwrap().contains(command), "{text}");
    }
    assert_eq!(j["incomplete"], json!([]), "{text}");
    assert!(
        !text.contains("withdrawn"),
        "a withdraw command was printed: {text}"
    );
}

fn assert_stopped_on(j: &Value, text: &str, command: &str) {
    assert_eq!(j["error"]["code"], json!("koto_timeout"), "{text}");
    let msg = j["error"]["message"].as_str().unwrap();
    assert!(msg.contains(command), "{msg}");
    assert!(j.get("incomplete").is_none(), "{text}");
    assert!(
        !text.contains("withdrawn"),
        "a withdraw command was printed: {text}"
    );
}

#[test]
fn a_content_read_that_hangs_stops_the_command_and_lists_nothing_incomplete() {
    let s = Standin::new();
    let ids = four_for_owner(&s);
    s.write("sleep", "decisions content read\n");
    // One bound, not one per question: four questions at 10 seconds each
    // would take 40.
    let bound = std::time::Duration::from_secs(18);

    // render --person owner presents what it could read, which here is
    // nothing: every question is named unread, inside one 20-second budget,
    // and none is listed as incomplete. The budget alone is 20 seconds, so
    // the bound is above it; it stays under the 40 that a 10-second stop per
    // question would take, which is what it tells apart.
    let (j, text, took) = timed(&s, &["render", "--person", "owner", "--in", "manager"], 0);
    assert!(
        took < std::time::Duration::from_secs(35),
        "render --person owner took {took:?}"
    );
    assert_eq!(j["prompts"], json!([]), "{text}");
    assert_eq!(j["incomplete"], json!([]), "{text}");
    assert_eq!(j["listing"], json!("partial"), "{text}");
    let unread: Vec<&str> = j["unread_questions"]
        .as_array()
        .unwrap()
        .iter()
        .map(|u| u["identity"].as_str().unwrap())
        .collect();
    assert_eq!(unread.len(), 4, "{text}");
    for id in &ids {
        assert!(unread.contains(&id.as_str()), "{id}: {text}");
    }
    assert!(!text.contains("withdrawn"), "{text}");

    // pending lists the tree and names every question unread, inside the
    // same one budget.
    let (j, text, took) = timed(&s, &["pending", "--in", "manager", "--person", "owner"], 0);
    assert_named_unread(
        &j,
        &text,
        &ids,
        "koto_timeout",
        "koto decisions content read",
    );
    assert!(
        took < std::time::Duration::from_secs(35),
        "pending took {took:?}"
    );

    let (j, text, took) = timed(&s, &["render", &ids[0]], 6);
    assert_stopped_on(&j, &text, "koto decisions content read");
    assert!(took < bound, "render <identity> took {took:?}");
    assert!(s.writes().is_empty());
}

#[test]
fn a_content_read_koto_fails_is_its_failure_not_a_missing_question() {
    let s = Standin::new();
    let ids = four_for_owner(&s);
    s.write(
        "fail",
        "decisions content read|store_locked|the store is locked by another process\n",
    );
    let (j, text, _) = timed(&s, &["pending", "--in", "manager", "--person", "owner"], 0);
    assert_named_unread(&j, &text, &ids, "store_locked", "store is locked");
    // render --person owner names each question with koto's failure, and
    // never lists one as incomplete.
    let (j, text, _) = timed(&s, &["render", "--person", "owner", "--in", "manager"], 0);
    assert_eq!(j["incomplete"], json!([]), "{text}");
    let unread = j["unread_questions"].as_array().unwrap();
    assert_eq!(unread.len(), 4, "{text}");
    assert!(
        unread.iter().all(|u| u["code"] == json!("store_locked")),
        "{text}"
    );
    assert_eq!(
        j["questions_error"]["code"],
        json!("store_locked"),
        "{text}"
    );
    assert!(!text.contains("withdrawn"), "{text}");
}

#[test]
fn a_session_origin_that_hangs_leaves_pending_partial() {
    let s = Standin::new();
    let ids = four_for_owner(&s);
    s.write("sleep", "session origin\n");
    let (j, text, took) = timed(&s, &["pending", "--in", "manager", "--person", "owner"], 0);
    assert_named_unread(&j, &text, &ids, "koto_timeout", "koto session origin");
    assert!(!text.contains("\"unlinked\""), "{text}");
    assert!(
        took < std::time::Duration::from_secs(35),
        "pending took {took:?}"
    );
}

#[test]
fn a_dependency_read_that_hangs_leaves_the_question_unread() {
    let s = Standin::new();
    let (dep, _) = open_for_owner(&s, "first", 1, "2026-11-27T09:00:00Z", None);
    let (later, el) = open_for_owner(&s, "later", 1, "2026-11-27T09:00:01Z", Some(&dep));
    owner_items(&s, &[el]);
    s.write("sleep", format!("decisions history {dep}\n"));
    let (j, text, took) = timed(&s, &["pending", "--in", "manager", "--person", "owner"], 0);
    assert_named_unread(
        &j,
        &text,
        &[later],
        "koto_timeout",
        "koto decisions history",
    );
    assert_eq!(j["held"], json!([]), "{text}");
    assert!(
        took < std::time::Duration::from_secs(18),
        "pending took {took:?}"
    );
}

#[test]
fn a_ruled_standing_question_names_each_options_rule_or_that_it_sets_none() {
    let s = Standin::new();
    let mut v = good();
    v["standing"] = json!(true);
    v["options"][0]["rule"] = json!("Use SQLite for the build cache.");
    let id = s.serve("solo", "000000000003", &stored_of(&v), "");
    let r = render(&s, &[&id]);
    let o = r["prompts"][0]["questions"][0]["options"]
        .as_array()
        .unwrap()
        .clone();
    let rule = "This answer sets the standing rule \"Use SQLite for the build cache.\". ";
    let first = o[0]["description"].as_str().unwrap();
    assert!(
        first.starts_with(&format!("{rule}Recommended. ")),
        "{first}"
    );
    for opt in &o[1..] {
        let d = opt["description"].as_str().unwrap();
        assert!(d.starts_with("This answer sets no standing rule. "), "{d}");
        assert!(!d.contains("sets a standing rule"), "{d}");
    }
    let text = r["prompts"][0]["text"].as_str().unwrap();
    let line = format!("{rule}Recommended: SQLite");
    assert!(text.contains(&line), "{text}");
    assert!(
        text.contains("This answer sets no standing rule. Alternative: Postgres"),
        "{text}"
    );
    // The labels are the stored labels: the rule never changes what koto
    // compares when the owner's answer is recorded.
    assert_eq!(o[0]["label"], json!("SQLite"));
}

#[test]
fn a_question_that_says_what_it_asks_for_renders_as_one_that_does_not() {
    let plain = stored_of(&good());
    let of = |stored: &[u8]| {
        let s = Standin::new();
        let identity = s.serve("solo", "000000000003", stored, "");
        let one = render(&s, &[&identity]);
        owner_items(&s, &[item(&identity, "solo", "this-host", "person:owner")]);
        (one, render(&s, &["--person", "owner", "--in", "solo"]))
    };
    let want = of(&plain);
    assert_eq!(want.0["prompts"].as_array().unwrap().len(), 1);
    assert_eq!(want.1["prompts"].as_array().unwrap().len(), 1);
    assert_eq!(of(&stored_with(&plain, &DECLARED_KEYS)), want);
    for key in DECLARED_KEYS {
        assert_eq!(of(&stored_with(&plain, &[key])), want, "{}", key.0);
    }
}

#[test]
fn a_malformed_copy_of_such_a_question_is_not_presented_and_prints_no_secret() {
    let token = format!("ghp_{}", "A1b2C3d4E5f6G7h8I9j0K1l2");
    let secret = format!(r#"{{"kind":"denied-step","states":"refused","refusal":"{token}"}}"#);
    for key in [("asks", r#""approve""#), ("matter", secret.as_str())] {
        let s = Standin::new();
        let stored = stored_with(&stored_of(&good()), &[key]);
        let identity = s.serve("solo", "000000000003", &stored, "");
        let out = s.cmd(&["render", &identity]).output().unwrap();
        assert!(!out.status.success());
        let all = format!(
            "{}{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
        assert!(all.contains("content_unreadable"), "{}", key.0);
        assert!(!all.contains(&token), "the secret was printed");
    }
}

/// `stored` served as solo's question for the owner, rendered by name and as
/// the owner's prompts, and listed by `pending`.
fn shown_everywhere(stored: &[u8]) -> (String, Value, Value, Value) {
    let s = Standin::new();
    let identity = s.serve("solo", "000000000003", stored, "");
    let one = render(&s, &[&identity]);
    owner_items(&s, &[item(&identity, "solo", "this-host", "person:owner")]);
    let owner = render(&s, &["--person", "owner", "--in", "solo"]);
    let out = s
        .cmd(&["pending", "--in", "solo", "--person", "owner"])
        .assert()
        .success()
        .get_output()
        .clone();
    (identity, one, owner, json(&out.stdout))
}

/// The command a text shows: the one line between two equal fences, each
/// alone at the start of its line, of three backquotes or more and longer
/// than any run of them in the command.
fn command_in_block(text: &str) -> &str {
    let (_, block) = text.split_once("\n\nCommand:\n\n").expect(text);
    let mut lines = block.lines();
    let open = lines.next().unwrap();
    let command = lines.next().unwrap();
    assert!(open.len() >= 3 && open.chars().all(|c| c == '`'), "{text}");
    assert_eq!(lines.next(), Some(open), "{text}");
    assert_eq!(lines.next(), Some(""), "{text}");
    assert!(!command.contains(open), "{text}");
    command
}

#[test]
fn a_command_is_shown_beside_the_prompt_and_in_the_listing_as_stored() {
    // Past the 500 characters other text is cut at, with the markup other
    // text has escaped.
    let command = format!("grep '*_`|<' {} > out_file", "x".repeat(600));
    let mut v = good();
    v["command"] = json!(command);
    let (identity, one, owner, pending) = shown_everywhere(&stored_of(&v));
    let (_, plain, ..) = shown_everywhere(&stored_of(&good()));
    // koto compares the prompt with the stored text, so it stays as it was.
    assert_eq!(
        one["prompts"][0]["questions"],
        plain["prompts"][0]["questions"]
    );
    for r in [&one, &owner] {
        let p = &r["prompts"][0];
        assert_eq!(p["commands"], json!({ identity.as_str(): command }));
        assert!(p.get("unknown_keys").is_none(), "{p}");
    }
    let text = one["prompts"][0]["text"].as_str().unwrap();
    assert!(
        text.contains(&format!("\n\nCommand:\n\n```\n{command}\n```\n\n")),
        "{text}"
    );
    // Another session's reads the same: the command in the text is the
    // structured field, character by character.
    let p = &owner["prompts"][0];
    let shown = command_in_block(p["text"].as_str().unwrap());
    let field = p["commands"][identity.as_str()].as_str().unwrap();
    assert!(shown.chars().eq(field.chars()), "{shown}\n{field}");
    let names = |v: &Value, f: &str| v["untrusted"].as_array().unwrap().contains(&json!(f));
    assert!(names(&owner["prompts"][0], "commands"), "{owner}");
    let q = &pending["questions"][0];
    assert_eq!(q["command"], json!(command));
    assert!(names(q, "command"), "{q}");
    // An ask with no command has no such keys anywhere.
    assert!(plain["prompts"][0].get("commands").is_none(), "{plain}");
}

#[test]
fn a_need_shows_its_command_too() {
    let mut v = good();
    let o = v.as_object_mut().unwrap();
    o.insert("need".into(), json!("reserved-step"));
    o.insert("needed".into(), json!("Run the production migration."));
    o.insert("command".into(), json!("make migrate"));
    let s = Standin::new();
    let identity = s.serve("solo", "000000000003", &stored_of(&v), "");
    let request = &render(&s, &[&identity])["requests"][0];
    assert_eq!(request["command"], json!("make migrate"));
    let text = request["text"].as_str().unwrap();
    assert_eq!(command_in_block(text), "make migrate");
}

#[test]
fn a_commands_fence_is_longer_than_any_run_of_backquotes_in_it() {
    for (command, fence) in [
        ("ls *.md", 3),
        ("echo ``a`` `b` *", 3),
        ("grep -c '```' *.md", 4),
        ("grep -c '`````' *.md '``'", 6),
        // The run that ends the command counts too.
        ("ls *.md `cat list`", 3),
        ("ls *.md # ````", 5),
        // So does one that starts it, or is all of it.
        ("`date`", 3),
        ("```` ls", 5),
        ("`", 3),
        ("```", 4),
    ] {
        let mut v = good();
        v["command"] = json!(command);
        let (identity, one, owner, _) = shown_everywhere(&stored_of(&v));
        for r in [&one, &owner] {
            let p = &r["prompts"][0];
            let text = p["text"].as_str().unwrap();
            assert_eq!(command_in_block(text), command);
            let fence = "`".repeat(fence);
            assert!(
                text.contains(&format!("\n\n{fence}\n{command}\n{fence}\n\n")),
                "{text}"
            );
            // The field holds the command alone, with no fence.
            assert_eq!(p["commands"][identity.as_str()], json!(command));
        }
    }
}

/// The bytes a question holding file names was stored as before `raise`
/// refused them: raised with other words in their place, which are put back.
fn stored_before_the_word_check(v: &Value) -> Vec<u8> {
    let names = [
        ("docs/my_notes.md", "THE_NOTES"),
        ("~/my_notes.md", "HOME_NOTES"),
    ];
    let mut text = v.to_string();
    for (name, other) in names {
        text = text.replace(name, other);
    }
    let raised = stored_of(&serde_json::from_str(&text).unwrap());
    let mut stored = String::from_utf8(raised).unwrap();
    for (name, other) in names {
        stored = stored.replace(other, name);
    }
    stored.into_bytes()
}

#[test]
fn a_stored_question_holding_a_refused_word_is_still_listed_and_put_to_the_owner() {
    let s = Standin::new();
    let mut v = good();
    v["context"] = json!("The list in docs/my_notes.md is read on every one of the runs.");
    let id = s.serve(
        "solo",
        "000000000001",
        &stored_before_the_word_check(&v),
        "",
    );
    timed_history(&s, &id, "2026-11-27T09:00:00Z");
    owner_items(&s, &[item(&id, "solo", "this-host", "person:owner")]);
    let out = s.cmd(&["pending", "--in", "manager"]).output().unwrap();
    let listed = json(&out.stdout);
    assert!(listed.to_string().contains(&id), "{listed}");
    let r = render(&s, &["--person", "owner", "--in", "manager"]);
    assert_eq!(r["prompts"][0]["identities"], json!([id]), "{r}");
    let asked = r["prompts"][0]["questions"][0]["question"].as_str();
    assert!(asked.unwrap().contains("docs/my_notes.md"), "{r}");
}

/// `v` rendered by identity as a question, and with `--need` as a need for
/// the owner: the one prompt of each.
fn by_identity_and_as_a_need(v: &Value) -> [Value; 2] {
    let s = Standin::new();
    let identity = s.serve("solo", "000000000003", &stored_before_the_word_check(v), "");
    let question = render(&s, &[&identity]);
    let mut need = v.clone();
    let o = need.as_object_mut().unwrap();
    o.insert("need".into(), json!("reserved-step"));
    o.insert("needed".into(), json!("Run the production migration."));
    let s = Standin::new();
    let identity = s.serve(
        "solo",
        "000000000004",
        &stored_before_the_word_check(&need),
        "",
    );
    let owner = json!({"kind": "person", "handle": "owner"});
    s.write(
        "open-person.json",
        json!({"v": 1, "questions": [{"identity": identity, "session": "solo", "id": "000000000004", "need": "reserved-step", "time": "2026-11-27T09:00:00Z", "recipient": owner, "addressee": owner}]}).to_string(),
    );
    let need = render(&s, &["--need", &identity]);
    [question, need].map(|r| r["prompts"][0].clone())
}

#[test]
fn a_fence_or_a_tag_at_the_start_of_the_asks_text_is_shown_as_typed() {
    let command = "ls *.md `cat list`";
    for (written, shown) in [
        ("```sh is the first word.", "\\`\\`\\`sh is the first word."),
        (
            "   ~~~~ is the first word.",
            "   \\~\\~\\~\\~ is the first word.",
        ),
        ("<!-- is the first word.", "\\<!-- is the first word."),
        ("  <pre> is the first word.", "  \\<pre> is the first word."),
        ("</pre> is the first word.", "\\</pre> is the first word."),
        ("<?a is the first word.", "\\<?a is the first word."),
        ("      ```sh is first.", "      \\`\\`\\`sh is first."),
        ("- <!-- is the first word.", "- \\<!-- is the first word."),
        ("> 12. ~~~ is first.", "> 12. \\~\\~\\~ is first."),
    ] {
        let (written, shown) = [written, shown]
            .map(|x| format!("{x} The build reads it on every run."))
            .into();
        for part in ["context", "problem", "question"] {
            let mut v = good();
            v[part] = json!(written);
            v["command"] = json!(command);
            for p in by_identity_and_as_a_need(&v) {
                let text = p["text"].as_str().unwrap();
                // The question opens the text, so nothing stands before it.
                assert!(
                    format!("\n\n{text}").contains(&format!("\n\n{shown}\n\n")),
                    "{part}: {text}"
                );
                assert_eq!(command_in_block(text), command);
                // The question tool's input holds the part as stored.
                let asked = p["questions"][0]["question"].as_str().unwrap();
                assert!(asked.split("\n\n").any(|x| x == written), "{asked}");
            }
        }
    }
}

#[test]
fn an_ordinary_sentence_in_the_asks_text_reads_as_written() {
    let command = "make migrate";
    for sentence in [
        r#"Don't move "docs/my_notes.md" to $HOME/old_docs yet: it's #12's."#,
        "`docs/my_notes.md` is *not* read when a < b.",
        "```docs/my_notes.md``` is the file to read.",
        "~/my_notes.md is the file to read.",
        "<3 days are left.",
        "<https://example.com/a_b> is the page to read.",
        "- 12. Don't move `docs/my_notes.md` when a <b.",
    ] {
        let sentence = format!("{sentence} The build reads it on every run.");
        for part in ["context", "problem", "question"] {
            let mut v = good();
            v[part] = json!(sentence);
            v["command"] = json!(command);
            for p in by_identity_and_as_a_need(&v) {
                let text = p["text"].as_str().unwrap();
                assert!(
                    format!("\n\n{text}").contains(&format!("\n\n{sentence}\n\n")),
                    "{part}: {text}"
                );
                assert_eq!(command_in_block(text), command);
            }
        }
    }
}

#[test]
fn a_key_this_version_does_not_know_is_reported_and_the_ask_still_presented() {
    let plain = stored_of(&good());
    let stored = stored_with(&plain, &[("later", r#"{"a": 1}"#)]);
    let (identity, one, owner, pending) = shown_everywhere(&stored);
    let (_, want, ..) = shown_everywhere(&plain);
    assert_eq!(
        one["prompts"][0]["questions"],
        want["prompts"][0]["questions"]
    );
    for r in [&one, &owner] {
        let p = &r["prompts"][0];
        assert_eq!(p["unknown_keys"], json!({ identity.as_str(): ["later"] }));
        let header = p["questions"][0]["header"].as_str().unwrap();
        for part in ["text", "message"] {
            let text = p[part].as_str().unwrap();
            assert!(
                text.ends_with(&format!("Not shown: this ask also holds later, which this version of shirabe doesn't know. A newer one may show it.\n\nReference: {header}")),
                "{part}: {text}"
            );
        }
    }
    assert_eq!(pending["questions"][0]["unknown_keys"], json!(["later"]));
    assert_eq!(pending["incomplete"], json!([]));
}

#[test]
fn a_key_a_reader_must_know_refuses_that_ask_and_offers_no_withdrawal() {
    let s = Standin::new();
    let stored = stored_with(&stored_of(&good()), &[("must_confirm", "true")]);
    let identity = s.serve("solo", "000000000003", &stored, "");
    let out = s
        .cmd(&["render", &identity])
        .assert()
        .code(5)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("needs_newer_shirabe"), "{j}");
    assert!(j.get("prompts").is_none(), "{j}");
    let mut other = good();
    other["label"] = json!("other");
    let fine = s.serve("solo", "000000000004", &stored_of(&other), "");
    owner_items(
        &s,
        &[
            item(&identity, "solo", "this-host", "person:owner"),
            item(&fine, "solo", "this-host", "person:owner"),
        ],
    );
    let out = s
        .cmd(&["pending", "--in", "solo", "--person", "owner"])
        .assert()
        .success()
        .get_output()
        .clone();
    let p = json(&out.stdout);
    // The other ask is listed as ever.
    assert_eq!(p["questions"].as_array().unwrap().len(), 1, "{p}");
    assert_eq!(p["questions"][0]["identity"], json!(fine));
    let e = &p["incomplete"][0];
    assert_eq!(e["identity"], json!(identity));
    assert_eq!(e["needs_newer_shirabe"], json!(true));
    let reason = e["reason"].as_str().unwrap();
    assert!(
        reason.contains("newer shirabe") && reason.contains("must\\_confirm"),
        "{reason}"
    );
    assert!(!e.to_string().contains("withdraw"), "{e}");
    let owner = render(&s, &["--person", "owner", "--in", "solo"]);
    assert_eq!(owner["prompts"][0]["identities"], json!([fine]));
    assert!(
        !owner["incomplete"].to_string().contains("withdraw"),
        "{owner}"
    );
}
