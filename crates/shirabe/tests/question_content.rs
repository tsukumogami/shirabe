//! `shirabe question raise`: what is refused before anything is written, and
//! the stored form. Driven against the koto stand-in, whose call log shows
//! which koto commands ran.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

fn raise_value(s: &Standin, v: &Value, extra: &[&str]) -> assert_cmd::assert::Assert {
    let path = s.file("content.json", serde_json::to_vec(v).unwrap());
    let mut args = vec!["raise", "--in", "solo", "--content", path.as_str()];
    args.extend_from_slice(extra);
    s.cmd(&args).assert()
}

fn refused(v: Value, field: &str) {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let out = raise_value(&s, &v, &["--attempt", "000000000001"])
        .code(1)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(
        j["error"]["field"],
        json!(field),
        "{}",
        String::from_utf8_lossy(&out.stdout)
    );
    assert!(String::from_utf8_lossy(&out.stderr).contains(field));
    assert!(s.writes().is_empty(), "koto wrote: {:?}", s.writes());
}

fn without(key: &str) -> Value {
    let mut v = good();
    v.as_object_mut().unwrap().remove(key);
    v
}

fn with(key: &str, val: Value) -> Value {
    let mut v = good();
    v[key] = val;
    v
}

#[test]
fn raise_good_prints_identity_recipient_need_label_packet_bytes_and_header() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let out = s
        .cmd(&[
            "raise",
            "--in",
            "solo",
            "--content",
            fixture("good.json").to_str().unwrap(),
            "--attempt",
            "000000000001",
        ])
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["identity"], json!("sid-solo/000000000003"));
    assert_eq!(j["recipient"], json!("person:owner"));
    assert_eq!(j["need"], json!("decision"));
    assert_eq!(j["label"], json!("build cache store"));
    assert_eq!(j["prompt_header"], json!(header("sid-solo/000000000003")));
    let stored = std::fs::read(s.data.join("content/sid-solo_000000000003")).unwrap();
    assert_eq!(j["packet"], json!(packet(&stored)));
    assert_eq!(j["bytes"], json!(stored.len()));
    let rec = s
        .log()
        .into_iter()
        .find(|l| l.starts_with("decisions record"))
        .unwrap();
    assert!(rec.contains("--kind escalate"));
    assert!(rec.contains("--basis solo:000000000001"));
    assert!(rec.contains(&format!("packet={}", packet(&stored))));
}

#[test]
fn refuses_each_missing_or_empty_required_part() {
    for key in [
        "context", "problem", "question", "ground", "label", "waiting",
    ] {
        refused(without(key), key);
    }
    for key in ["context", "problem", "question", "ground", "label"] {
        refused(with(key, json!("")), key);
        refused(with(key, json!("   ")), key);
    }
}

#[test]
fn accepts_an_empty_waiting_list() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    raise_value(
        &s,
        &with("waiting", json!([])),
        &["--attempt", "000000000001"],
    )
    .success();
}

#[test]
fn refuses_fewer_than_two_or_more_than_four_options() {
    let o = good()["options"].clone();
    refused(with("options", json!([o[0]])), "options");
    refused(with("options", json!([])), "options");
    let five =
        json!([o[0], o[1], o[2], {"label": "D", "reason": "d"}, {"label": "E", "reason": "e"}]);
    refused(with("options", five), "options");
}

#[test]
fn refuses_an_option_without_label_or_reason() {
    let mut v = good();
    v["options"][1].as_object_mut().unwrap().remove("label");
    refused(v, "options[1].label");
    let mut v = good();
    v["options"][2].as_object_mut().unwrap().remove("reason");
    refused(v, "options[2].reason");
}

#[test]
fn refuses_an_unknown_key() {
    refused(with("severity", json!("high")), "severity");
    let mut v = good();
    v["options"][0]["weight"] = json!(3);
    refused(v, "options[0].weight");
}

#[test]
fn refuses_a_file_that_is_not_json() {
    let s = Standin::new();
    let path = s.file("content.json", "context: not json\n");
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

/// Raise `v` and return the stored byte count.
fn stored_len(v: &Value) -> usize {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let out = raise_value(&s, v, &["--attempt", "000000000001"])
        .success()
        .get_output()
        .clone();
    json(&out.stdout)["bytes"].as_u64().unwrap() as usize
}

#[test]
fn stored_size_bound_accepts_16384_and_refuses_16385_bytes() {
    let base = stored_len(&with("ground", json!("x")));
    let exact = "x".repeat(1 + 16384 - base);
    assert_eq!(stored_len(&with("ground", json!(exact))), 16384);

    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let over = "x".repeat(2 + 16384 - base);
    let out = raise_value(
        &s,
        &with("ground", json!(over)),
        &["--attempt", "000000000001"],
    )
    .code(1)
    .get_output()
    .clone();
    assert!(String::from_utf8_lossy(&out.stderr).contains("16 KiB"));
    assert!(s.writes().is_empty(), "koto wrote: {:?}", s.writes());
}

#[test]
fn label_bound_accepts_128_and_refuses_129_bytes() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    raise_value(
        &s,
        &with("label", json!("l".repeat(128))),
        &["--attempt", "000000000001"],
    )
    .success();
    refused(with("label", json!("l".repeat(129))), "label");
}

#[test]
fn refuses_a_control_character_in_the_question_or_an_option_label() {
    refused(with("question", json!("Which store?\nOr not?")), "question");
    refused(with("context", json!("tab\there")), "context");
    let mut v = good();
    v["options"][0]["label"] = json!("SQ\u{7}Lite");
    refused(v, "options[0].label");
}

#[test]
fn refuses_what_exceeds_the_prompt_limits() {
    refused(with("context", json!("c".repeat(8 * 1024))), "question");
    let mut v = good();
    v["options"][1]["label"] = json!("l".repeat(65));
    refused(v, "options[1].label");
}

#[test]
fn refuses_each_recipient_but_session_anchor_and_owner() {
    for to in [
        "coord",
        "session:",
        "session:bad name",
        "robot:x",
        "person:someone-else",
    ] {
        let s = Standin::new();
        undecided_attempt(&s, "solo");
        let out = raise_value(&s, &good(), &["--attempt", "000000000001", "--to", to])
            .code(1)
            .get_output()
            .clone();
        assert_eq!(json(&out.stdout)["error"]["field"], json!("to"), "{to}");
        assert!(s.writes().is_empty());
    }
    for to in ["session:manager", "anchor:desk", "person:owner"] {
        let s = Standin::new();
        undecided_attempt(&s, "solo");
        let out = raise_value(&s, &good(), &["--attempt", "000000000001", "--to", to])
            .success()
            .get_output()
            .clone();
        assert_eq!(json(&out.stdout)["recipient"], json!(to));
    }
}

#[test]
fn default_recipient_follows_the_session_origin() {
    let cases = [
        (
            r#"{"session":"solo","origin":{"state":"dispatched","dispatcher":"manager","dispatcher_kind":"workflow"}}"#,
            "session:manager",
            false,
        ),
        (
            r#"{"session":"solo","origin":{"state":"dispatched","dispatcher":"desk","dispatcher_kind":"anchor"}}"#,
            "anchor:desk",
            false,
        ),
        (
            r#"{"session":"solo","origin":{"state":"none"}}"#,
            "person:owner",
            false,
        ),
        (
            r#"{"session":"solo","origin":{"state":"unrecorded"}}"#,
            "person:owner",
            true,
        ),
    ];
    for (origin, want, unlinked) in cases {
        let s = Standin::new();
        undecided_attempt(&s, "solo");
        s.write("origin/solo", origin);
        let out = raise_value(&s, &good(), &["--attempt", "000000000001"])
            .success()
            .get_output()
            .clone();
        let j = json(&out.stdout);
        assert_eq!(j["recipient"], json!(want));
        assert_eq!(j["unlinked"], json!(unlinked));
    }
}

#[test]
fn refuses_a_secret_shape_without_printing_it() {
    let token = format!("ghp_{}", "A1b2C3d4E5f6G7h8I9j0K1l2");
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let out = raise_value(
        &s,
        &with("ground", json!(format!("use {token}"))),
        &["--attempt", "000000000001"],
    )
    .code(1)
    .get_output()
    .clone();
    let all = format!(
        "{}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(!all.contains(&token));
    assert!(all.contains("secret"));
    assert!(s.writes().is_empty());
}

#[test]
fn refuses_a_secret_shaped_unknown_key_without_printing_it() {
    let token = format!("ghp_{}", "A1b2C3d4E5f6G7h8I9j0K1l2");
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let mut v = good();
    v[token.as_str()] = json!(1);
    let out = raise_value(&s, &v, &["--attempt", "000000000001"])
        .code(1)
        .get_output()
        .clone();
    let all = format!(
        "{}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(!all.contains(&token), "the key was printed: {all}");
    assert!(!all.contains("ghp_"), "part of the key was printed: {all}");
    assert!(all.contains("secret"));
    assert!(s.writes().is_empty());
}

#[test]
fn refuses_a_dependency_that_does_not_exist() {
    refused(
        with("depends_on", json!("sid-other/000000000007")),
        "depends_on",
    );
}

#[test]
fn refuses_a_dependency_that_would_close_a_cycle() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let mut a = good();
    a["depends_on"] = json!("sid-b/000000000001");
    let mut b = good();
    b["depends_on"] = json!("sid-a/000000000001");
    // Stored forms written by hand in the order shirabe stores.
    let stored = |v: &Value| stored_bytes(v);
    s.serve("a", "000000000001", &stored(&a), "");
    s.serve("b", "000000000001", &stored(&b), "");
    let out = raise_value(
        &s,
        &with("depends_on", json!("sid-a/000000000001")),
        &["--attempt", "000000000001"],
    )
    .code(1)
    .get_output()
    .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["field"], json!("depends_on"));
    assert!(j["error"]["message"].as_str().unwrap().contains("cycle"));
    assert!(s.writes().is_empty());
}

/// The stored form of `v`, from a raise against a fresh stand-in.
fn stored_bytes(v: &Value) -> Vec<u8> {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let mut v = v.clone();
    let dep = v.as_object_mut().unwrap().remove("depends_on");
    let out = raise_value(&s, &v, &["--attempt", "000000000001"])
        .success()
        .get_output()
        .clone();
    let identity = json(&out.stdout)["identity"]
        .as_str()
        .unwrap()
        .replace('/', "_");
    let bytes = std::fs::read(s.data.join("content").join(identity)).unwrap();
    match dep {
        None => bytes,
        Some(d) => {
            // depends_on is the last key.
            let mut t = bytes[..bytes.len() - 1].to_vec();
            t.extend_from_slice(format!(",\"depends_on\":{d}}}").as_bytes());
            t
        }
    }
}

#[test]
fn a_decision_question_needs_an_undecided_attempt() {
    for attempt in [None, Some("000000000099"), Some("000000000002")] {
        let s = Standin::new();
        undecided_attempt(&s, "solo");
        let mut extra = vec![];
        if let Some(a) = attempt {
            extra = vec!["--attempt", a];
        }
        let out = raise_value(&s, &good(), &extra)
            .code(1)
            .get_output()
            .clone();
        assert_eq!(
            json(&out.stdout)["error"]["field"],
            json!("attempt"),
            "{attempt:?}"
        );
        assert!(s.writes().is_empty());
    }
}

fn need() -> Value {
    let mut v = good();
    let o = v.as_object_mut().unwrap();
    o.insert("need".into(), json!("credential"));
    o.insert(
        "needed".into(),
        json!("A deploy token for the staging registry."),
    );
    v
}

#[test]
fn a_need_takes_no_attempt_goes_to_the_owner_and_stores_its_state() {
    let s = Standin::new();
    s.write("origin/solo", r#"{"session":"solo","origin":{"state":"dispatched","dispatcher":"manager","dispatcher_kind":"workflow"}}"#);
    let out = raise_value(&s, &need(), &["--state", "implement:1"])
        .success()
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["recipient"], json!("person:owner"));
    assert_eq!(j["need"], json!("credential"));
    assert_eq!(j["state"], json!("implement:1"));
    let rec = s
        .log()
        .into_iter()
        .find(|l| l.starts_with("decisions record"))
        .unwrap();
    assert!(rec.contains("state=implement:1"));
    assert!(rec.contains("need=credential"));

    let s = Standin::new();
    raise_value(&s, &need(), &["--to", "session:manager"]).code(1);
    // A need's options take a label and a reason only: no standing mark and
    // no rule.
    let mut marked = need();
    marked["options"][0]["standing"] = json!(true);
    refused(marked, "options[0]");
}

/// The one content the stand-in stored.
fn stored_content(s: &Standin) -> Vec<u8> {
    let mut files: Vec<_> = std::fs::read_dir(s.data.join("content"))
        .unwrap()
        .map(|e| e.unwrap().path())
        .collect();
    assert_eq!(files.len(), 1, "{files:?}");
    std::fs::read(files.pop().unwrap()).unwrap()
}

#[test]
fn a_need_stores_its_options_and_is_refused_without_them() {
    // The raiser's options are stored with the need, so koto can check the
    // owner's pick against them.
    let s = Standin::new();
    raise_value(&s, &need(), &[]).success();
    let c: serde_json::Value = serde_json::from_slice(&stored_content(&s)).unwrap();
    assert_eq!(c["need"], json!("credential"));
    assert_eq!(c["options"], stored_options(&good()));

    // Nothing fills them in: the person would pick from options that say
    // nothing about this need.
    let mut v = need();
    v.as_object_mut().unwrap().remove("options");
    refused(v, "options");
}

#[test]
fn refuses_a_malformed_state() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    raise_value(
        &s,
        &good(),
        &["--attempt", "000000000001", "--state", "implement"],
    )
    .code(1);
    raise_value(
        &s,
        &good(),
        &["--attempt", "000000000001", "--state", "implement:0"],
    )
    .code(1);
    assert!(s.writes().is_empty());
}

#[test]
fn standing_mark_refuses_what_would_need_shortening() {
    let long = format!("One word after another {}", "r".repeat(1100));
    let mut v = good();
    v["options"][1]["reason"] = json!(long);
    // Unmarked and with no `next`, as between sessions, the long reason is
    // accepted (render shortens it).
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let to = ["--attempt", "000000000001", "--to", "session:lead"];
    raise_value(&s, &no_next(v.clone()), &to).success();
    // Marked on the question, or on that option, it is refused naming the mark.
    let mut q = v.clone();
    q["standing"] = json!(true);
    refused(q, "standing");
    let mut o = v.clone();
    o["options"][1]["standing"] = json!(true);
    refused(o, "options[1].standing");
}

#[test]
fn twenty_open_questions_carry_kotos_refusal_and_store_nothing() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    s.write(
        "fail",
        "decisions record|invalid_decision|a twenty-first open question waiting on a person: the limit of twenty is reached\n",
    );
    let out = raise_value(&s, &good(), &["--attempt", "000000000001"])
        .code(4)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["code"], json!("invalid_decision"));
    assert!(j["error"]["message"].as_str().unwrap().contains("twenty"));
    assert!(!s
        .log()
        .iter()
        .any(|l| l.starts_with("decisions content write")));
}

#[test]
fn reordered_and_reindented_input_stores_the_same_bytes() {
    let a = stored_bytes(&good());
    let text = std::fs::read_to_string(fixture("good.json")).unwrap();
    let v: Value = serde_json::from_str(&text).unwrap();
    // Reverse the key order and indent differently.
    let mut keys: Vec<_> = v.as_object().unwrap().iter().collect();
    keys.reverse();
    let mut out = String::from("{\n");
    for (i, (k, val)) in keys.iter().enumerate() {
        if i > 0 {
            out.push_str(",\n");
        }
        out.push_str(&format!(
            "        {}:   {}",
            json!(k),
            serde_json::to_string_pretty(val).unwrap()
        ));
    }
    out.push_str("\n}\n");
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let path = s.file("reordered.json", out);
    let o = s
        .cmd(&[
            "raise",
            "--in",
            "solo",
            "--content",
            &path,
            "--attempt",
            "000000000001",
        ])
        .assert()
        .success()
        .get_output()
        .clone();
    let j = json(&o.stdout);
    let b = std::fs::read(
        s.data
            .join("content")
            .join(j["identity"].as_str().unwrap().replace('/', "_")),
    )
    .unwrap();
    assert_eq!(a, b);
    assert_eq!(j["packet"], json!(packet(&a)));
}

#[test]
fn stored_form_has_the_keys_in_order_and_no_insignificant_whitespace() {
    let bytes = stored_bytes(&good());
    let text = String::from_utf8(bytes.clone()).unwrap();
    // Outside string literals there is no whitespace at all.
    let structure = regex::Regex::new(r#""(?:[^"\\]|\\.)*""#)
        .unwrap()
        .replace_all(&text, "\"\"");
    assert!(!structure.contains(char::is_whitespace), "{structure}");
    let order = [
        "\"context\":",
        "\"problem\":",
        "\"ask\":",
        "\"question\":",
        "\"options\":",
        "\"ground\":",
        "\"waiting\":",
        "\"label\":",
    ];
    let mut at = 0;
    for k in order {
        let i = text[at..]
            .find(k)
            .unwrap_or_else(|| panic!("{k} out of order in {text}"));
        at += i + k.len();
    }
}

/// A change to any of the golden files is a format change: it breaks the
/// restore of every question already stored.
#[test]
fn golden_input_stores_the_golden_bytes_and_hash() {
    let bytes = stored_without_next(
        &serde_json::from_slice(&std::fs::read(fixture("golden-input.json")).unwrap()).unwrap(),
    );
    assert_eq!(bytes, std::fs::read(fixture("golden-stored.json")).unwrap());
    assert_eq!(
        packet(&bytes),
        std::fs::read_to_string(fixture("golden-packet.txt"))
            .unwrap()
            .trim()
    );
}

#[test]
fn a_failed_content_write_withdraws_the_escalate() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    s.write("fail", "decisions content write\n");
    let out = raise_value(&s, &good(), &["--attempt", "000000000001"])
        .code(4)
        .get_output()
        .clone();
    let j = json(&out.stdout);
    assert_eq!(j["error"]["withdrawn"], json!(true));
    let w = s
        .log()
        .into_iter()
        .find(|l| l.contains("--outcome withdrawn"))
        .expect("a withdrawal");
    assert!(w.starts_with("decisions answer solo 000000000003 --in solo"));
    assert!(w.contains("content write failed"));
}

#[test]
fn each_subcommand_refuses_a_koto_below_the_minimum() {
    let cases: [&[&str]; 4] = [
        &["raise", "--in", "solo", "--content", "x.json"],
        &["pending", "--in", "manager"],
        &["render", "sid-solo/000000000001"],
        &["answer", "sid-solo/000000000001", "--in", "manager"],
    ];
    for args in cases {
        let s = Standin::new();
        s.write("version", "0.41.0");
        let out = s.cmd(args).assert().code(3).get_output().clone();
        let err = String::from_utf8_lossy(&out.stderr);
        assert!(
            err.contains("0.41.0") && err.contains("0.65.0"),
            "{args:?}: {err}"
        );
        assert_eq!(s.log(), vec!["version".to_string()], "{args:?}");
    }
}

#[test]
fn each_subcommand_names_koto_missing() {
    let cases: [&[&str]; 4] = [
        &["raise", "--in", "solo", "--content", "x.json"],
        &["pending", "--in", "manager"],
        &["render", "sid-solo/000000000001"],
        &["answer", "sid-solo/000000000001", "--in", "manager"],
    ];
    for args in cases {
        let s = Standin::new();
        let out = s
            .cmd_without_koto(args)
            .assert()
            .code(3)
            .get_output()
            .clone();
        assert!(
            String::from_utf8_lossy(&out.stderr).contains("koto is missing"),
            "{args:?}"
        );
    }
}

/// A standing question whose first option sets a rule and whose others set
/// none, the form a coordinator raises for a rule the owner typed.
fn ruled() -> Value {
    let mut v = good();
    v["standing"] = json!(true);
    v["options"][0]["rule"] = json!("Use SQLite for the build cache.");
    v
}

#[test]
fn an_options_rule_is_stored_after_its_reason_and_round_trips() {
    let bytes = stored_bytes(&ruled());
    let text = String::from_utf8(bytes.clone()).unwrap();
    let want = "\",\"rule\":\"Use SQLite for the build cache.\"},{\"label\":\"Postgres\"";
    assert!(text.contains(want), "{text}");
    let stored: Value = serde_json::from_slice(&bytes).unwrap();
    assert_eq!(
        stored["options"][0]["rule"],
        json!("Use SQLite for the build cache.")
    );
    // An option given no rule stores none: it sets no rule.
    assert!(stored["options"][1].get("rule").is_none());
    assert!(stored["options"][2].get("rule").is_none());
    // The same content stores the same bytes however its keys are ordered.
    let mut reordered = ruled();
    let o = reordered["options"][0].as_object().unwrap().clone();
    let mut back = serde_json::Map::new();
    for k in ["rule", "next", "reason", "label"] {
        back.insert(k.to_string(), o[k].clone());
    }
    reordered["options"][0] = Value::Object(back);
    assert_eq!(stored_bytes(&reordered), bytes);
}

#[test]
fn an_option_marked_on_its_own_takes_a_rule() {
    let mut v = good();
    v["options"][1]["standing"] = json!(true);
    v["options"][1]["rule"] = json!("Run the build cache on Postgres.");
    let stored: Value = serde_json::from_slice(&stored_bytes(&v)).unwrap();
    let want = json!({
        "label": "Postgres",
        "reason": stored_options(&v)[1]["reason"],
        "rule": "Run the build cache on Postgres.",
        "standing": true
    });
    assert_eq!(stored["options"][1], want);
}

#[test]
fn a_rule_is_refused_on_an_unmarked_option_and_when_malformed() {
    // No mark anywhere: a rule has no standing answer to ride on.
    let mut v = good();
    v["options"][0]["rule"] = json!("Use SQLite for the build cache.");
    refused(v, "options[0].rule");
    // Another option marked, this one not.
    let mut v = good();
    v["options"][1]["standing"] = json!(true);
    v["options"][0]["rule"] = json!("Use SQLite for the build cache.");
    refused(v, "options[0].rule");
    // Empty, blank, not a string, a line break, over 400 bytes.
    for bad in [
        json!(""),
        json!("   "),
        json!(false),
        json!(null),
        json!("Use SQLite.\nAlways."),
        json!("r".repeat(401)),
    ] {
        let mut v = ruled();
        v["options"][0]["rule"] = bad;
        refused(v, "options[0].rule");
    }
    // 400 bytes is taken.
    let mut v = ruled();
    v["options"][0]["rule"] = json!("r".repeat(400));
    stored_bytes(&v);
}

#[test]
fn raise_refuses_each_key_that_says_what_a_question_asks_for() {
    for (key, value) in DECLARED_KEYS {
        let v = with(key, serde_json::from_str(value).unwrap());
        // From a file.
        refused(v.clone(), key);
        // From standard input.
        let s = Standin::new();
        undecided_attempt(&s, "solo");
        let out = s
            .cmd(&[
                "raise",
                "--in",
                "solo",
                "--content",
                "-",
                "--attempt",
                "000000000001",
            ])
            .write_stdin(v.to_string())
            .assert()
            .code(1)
            .get_output()
            .clone();
        let j = json(&out.stdout);
        assert_eq!(j["error"]["field"], json!(key), "{j}");
        let msg = j["error"]["message"].as_str().unwrap();
        assert!(msg.contains(&format!("`{key}`")), "{msg}");
        assert!(s.writes().is_empty(), "{key}: {:?}", s.writes());
    }
}

#[test]
fn raise_refuses_a_secret_in_such_a_key_without_printing_it() {
    let token = format!("ghp_{}", "A1b2C3d4E5f6G7h8I9j0K1l2");
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let v = with(
        "matter",
        json!({"kind": "denied-step", "states": "refused", "refusal": token}),
    );
    let out = raise_value(&s, &v, &["--attempt", "000000000001"])
        .code(1)
        .get_output()
        .clone();
    let all = format!(
        "{}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(!all.contains(&token), "the secret was printed");
    assert!(all.contains("secret"));
    assert!(s.writes().is_empty());
}

#[test]
fn a_command_is_stored_last_and_content_without_one_keeps_its_bytes() {
    let plain = stored_of(&good());
    assert!(!String::from_utf8_lossy(&plain).contains("command"));
    let longest = "x".repeat(1024);
    for c in ["gh pr merge 12 --squash && echo \"done\"", longest.as_str()] {
        let key = serde_json::to_string(c).unwrap();
        assert_eq!(
            stored_of(&with("command", json!(c))),
            stored_with(&plain, &[("command", &key)])
        );
    }
}

#[test]
fn refuses_a_command_that_breaks_a_check_naming_the_field() {
    for bad in [
        json!(""),
        json!("  "),
        json!(null),
        json!(["gh", "pr"]),
        json!("one\ntwo"),
        json!("one\ttwo"),
        json!("one\u{200b}two"),
        json!("one\u{a0}two"),
        json!("one\u{206a}two"),
        json!("one\u{17b4}two"),
        json!("one\u{1d173}two"),
        json!("x".repeat(1025)),
    ] {
        refused(with("command", bad), "command");
    }
}

#[test]
fn raise_refuses_a_secret_in_the_command_without_printing_it() {
    let token = format!("ghp_{}", "A1b2C3d4E5f6G7h8I9j0K1l2");
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let v = with("command", json!(format!("curl -H 'token: {token}' x")));
    let out = raise_value(&s, &v, &["--attempt", "000000000001"])
        .code(1)
        .get_output()
        .clone();
    let all = format!(
        "{}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(!all.contains(&token), "the secret was printed");
    assert!(all.contains("secret"));
    assert!(s.writes().is_empty());
}

/// The need `need-raise.sh` of plugin 0.84.0 and older sends for `kind`.
fn old_need(kind: &str, first: (&str, &str), second: (&str, &str)) -> Value {
    json!({
        "context": "Coordinated work is held.",
        "problem": "The coordinator can't take this step.",
        "question": "Will you take it?",
        "need": kind,
        "needed": "merge o/r#7, reserved for a person",
        "options": [
            {"label": first.0, "reason": first.1},
            {"label": second.0, "reason": second.1},
            {"label": "Do it another way", "reason": "Say how in your own words; the coordinator follows that instead."}
        ],
        "ground": "The workspace reserves it for a person.",
        "waiting": [],
        "label": "reserved-step merge o/r#7"
    })
}

/// A raise of `v` by `solo`: the exit code, the output and what koto wrote.
fn raised(v: &Value, extra: &[&str]) -> (Option<i32>, Value, Vec<String>) {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let out = raise_value(&s, v, extra).get_output().clone();
    (out.status.code(), json(&out.stdout), s.writes())
}

const CITED: [&str; 2] = ["--attempt", "000000000001"];

#[test]
fn a_question_for_a_person_without_next_is_refused_with_an_example_and_nothing_written() {
    let mut v = good();
    v["options"][1].as_object_mut().unwrap().remove("next");
    for extra in [
        &CITED[..],
        &["--attempt", "000000000001", "--to", "person:owner"][..],
    ] {
        let (code, out, writes) = raised(&v, extra);
        assert_eq!(code, Some(1), "{out}");
        assert_eq!(out["error"]["field"], json!("options[1].next"));
        let said = out["error"]["message"].as_str().unwrap();
        assert!(said.contains("what happens next"), "{said}");
        assert!(said.contains(r#""next": "#), "no example: {said}");
        assert!(writes.is_empty(), "koto wrote: {writes:?}");
    }
}

#[test]
fn a_need_without_next_is_refused_with_nothing_written() {
    let mut v = no_next(good());
    v["need"] = json!("credential");
    v["needed"] = json!("the deploy key");
    let (code, out, writes) = raised(&v, &[]);
    assert_eq!(code, Some(1), "{out}");
    assert_eq!(out["error"]["field"], json!("options[0].next"));
    assert!(writes.is_empty(), "koto wrote: {writes:?}");
}

#[test]
fn a_question_between_sessions_without_next_is_raised_and_the_options_are_named() {
    let mut v = good();
    v["options"][1].as_object_mut().unwrap().remove("next");
    let to = ["--attempt", "000000000001", "--to", "session:lead"];
    let (code, out, _) = raised(&v, &to);
    assert_eq!(code, Some(0), "{out}");
    assert_eq!(out["without_next"], json!(["Postgres"]));
    let (code, out, _) = raised(&good(), &to);
    assert_eq!(code, Some(0), "{out}");
    assert!(out.get("without_next").is_none(), "{out}");
}

#[test]
fn a_need_an_older_plugin_sends_is_raised_and_what_it_lacks_is_named() {
    for (kind, first, second) in [
        (
            "credential",
            ("I supplied it", "You put K where the worker reads it."),
            ("I won't supply it", "The work stops."),
        ),
        (
            "credential",
            ("I granted it", "The worker goes on with o/r."),
            ("I won't grant it", "The work stops."),
        ),
        (
            "reserved-step",
            ("I merged it", "The coordinator goes on."),
            ("Don't merge it", "o/r#7 stays as it is."),
        ),
        (
            "reserved-step",
            ("I tore it down", "The slot is freed."),
            ("Keep it", "The worker stays."),
        ),
        (
            "reserved-step",
            ("Go on past review", "The run is moved."),
            ("Stop run-7", "run-7 stays where it is."),
        ),
        (
            "reserved-step",
            ("I changed it", "Teardown runs again."),
            ("Leave it", "The instance is kept."),
        ),
    ] {
        let (code, out, writes) = raised(&old_need(kind, first, second), &[]);
        assert_eq!(code, Some(0), "{out}");
        assert_eq!(
            out["without_next"],
            json!([first.0, second.0, "Do it another way"])
        );
        assert!(!writes.is_empty());
    }
}

#[test]
fn only_the_need_an_older_plugin_sends_is_let_off() {
    let old = || {
        old_need(
            "reserved-step",
            ("I merged it", "The coordinator goes on."),
            ("Don't merge it", "o/r#7 stays as it is."),
        )
    };
    let mut cases = Vec::new();
    for (key, val) in [
        ("label", "Do it another way."),
        (
            "reason",
            "Say how in your own words; the coordinator follows that instead!",
        ),
    ] {
        let mut v = old();
        v["options"][2][key] = json!(val);
        cases.push(v);
    }
    // The option anywhere but third, and beside one that gives a `next`.
    let mut v = old();
    v["options"].as_array_mut().unwrap().swap(1, 2);
    cases.push(v);
    let mut v = old();
    v["options"][0]["next"] = json!("The coordinator goes on.");
    // Refused under the rules on a new question, `next` being one of its keys.
    let (_, out, _) = raised(&v, &[]);
    assert_eq!(out["error"]["field"], json!("context"), "{out}");
    cases.push(v);
    // A question with the same options.
    let mut v = old();
    v.as_object_mut().unwrap().remove("need");
    v.as_object_mut().unwrap().remove("needed");
    cases.push(v);
    for v in cases {
        let extra = if v.get("need").is_some() {
            &[][..]
        } else {
            &CITED[..]
        };
        let (code, out, writes) = raised(&v, extra);
        assert_eq!(code, Some(1), "{v} gave {out}");
        assert!(writes.is_empty(), "koto wrote: {writes:?}");
    }
}

#[test]
fn an_older_plugins_need_keeps_the_secret_scan_and_the_size_limits() {
    let old = || {
        old_need(
            "credential",
            ("I supplied it", "The worker goes on."),
            ("I won't supply it", "The work stops."),
        )
    };
    let mut v = old();
    v["context"] = json!(format!("The key is ghp_{}.", "a".repeat(36)));
    let (code, out, writes) = raised(&v, &[]);
    assert_eq!(code, Some(1), "{out}");
    assert!(
        out["error"]["message"].as_str().unwrap().contains("secret"),
        "{out}"
    );
    assert!(writes.is_empty(), "koto wrote: {writes:?}");
    let mut v = old();
    v["label"] = json!("x".repeat(129));
    let (code, out, writes) = raised(&v, &[]);
    assert_eq!(code, Some(1), "{out}");
    assert_eq!(out["error"]["field"], json!("label"));
    assert!(writes.is_empty(), "koto wrote: {writes:?}");
}

/// The fixed texts of the released `need-raise.sh` and `origin-hold.sh`, with
/// the names they carry filled in.
fn released_texts() -> Vec<Value> {
    let texts: Value =
        serde_json::from_str(include_str!("../src/question/words/released.json")).unwrap();
    texts
        .as_array()
        .unwrap()
        .iter()
        .map(|t| {
            let filled = t
                .to_string()
                .replace("{0}", "acme_widgets_issue_12")
                .replace("{1}", "origin_mismatch");
            let mut v: Value = serde_json::from_str(&filled).unwrap();
            v.as_object_mut().unwrap().remove("plugin");
            for o in v["options"].as_array_mut().unwrap() {
                o.as_object_mut().unwrap().remove("short");
            }
            v["waiting"] = json!([]);
            v["label"] = json!("a released script's text");
            // The needs' texts offer a third way; the question about a result
            // has two answers.
            if v["options"].as_array().unwrap().len() == 3 {
                v["need"] = json!("reserved-step");
                v["needed"] = json!("the step for acme_widgets_issue_12");
            }
            v
        })
        .collect()
}

fn raised_to_owner(v: &Value) -> (Option<i32>, Value, Vec<String>) {
    if v.get("need").is_some() {
        raised(v, &[])
    } else {
        raised(
            v,
            &["--attempt", "000000000001", "--to", "person:owner"][..],
        )
    }
}

#[test]
fn a_released_scripts_text_reaches_the_owner_with_the_names_it_carries() {
    let texts = released_texts();
    assert_eq!(texts.len(), 25);
    for v in texts {
        let (code, out, writes) = raised_to_owner(&v);
        assert_eq!(code, Some(0), "{v} gave {out}");
        assert!(!writes.is_empty());
        let options = v["options"].as_array().unwrap();
        let lacking: Vec<&Value> = options
            .iter()
            .filter(|o| o.get("next").is_none())
            .map(|o| &o["label"])
            .collect();
        if lacking.is_empty() {
            assert!(out.get("without_next").is_none(), "{out}");
        } else {
            assert_eq!(out["without_next"], json!(lacking));
        }
    }
}

/// An agent can copy a released script's options, the third one above all, so
/// a text that says anything of its own is held to every rule.
#[test]
fn an_agents_own_text_with_a_released_scripts_options_is_refused() {
    for mut v in released_texts() {
        v["problem"] =
            json!("The step acme_widgets_issue_12 stopped at is one that only a person may take.");
        let (code, out, writes) = raised_to_owner(&v);
        assert_eq!(code, Some(1), "{v} gave {out}");
        assert!(writes.is_empty(), "koto wrote: {writes:?}");
        assert!(
            out["error"]["words"]
                .as_array()
                .is_some_and(|w| w.iter().any(|w| w["part"] == json!("problem"))),
            "{out}"
        );
    }
}

/// The refusal as a caller reads it: the first part in `field`, each word with
/// its part and kind in `words`, and nothing written.
#[test]
fn a_word_the_person_cannot_look_up_is_refused_with_its_part_and_advice() {
    let mut v = good();
    v["context"] = json!("The nightly check run-all.sh has failed since Monday's change, and nothing is released until it passes again.");
    v["options"][1]["next"] = json!("I go back to 9f3c2ab and run the check again.");
    for extra in [
        &CITED[..],
        // Any question can be passed up to a person later.
        &["--attempt", "000000000001", "--to", "session:lead"][..],
    ] {
        let (code, out, writes) = raised(&v, extra);
        assert_eq!(code, Some(1), "{out}");
        assert!(writes.is_empty(), "koto wrote: {writes:?}");
        assert_eq!(out["error"]["field"], json!("context"));
        assert_eq!(
            out["error"]["words"],
            json!([
                {"part": "context", "word": "run-all.sh", "kind": "script-name"},
                {"part": "options[1].next", "word": "9f3c2ab", "kind": "hash"},
            ])
        );
        let said = out["error"]["message"].as_str().unwrap();
        for part in [
            "`run-all.sh` in `context` (a script's name)",
            "`9f3c2ab` in `options[1].next` (a hash)",
            "for a script's name, what the script does",
            "for a hash, what the change does",
        ] {
            assert!(said.contains(part), "{part} not in {said}");
        }
    }
}

/// The message names ten and counts the rest; `words` holds every one.
#[test]
fn the_errors_words_hold_every_refused_word_past_the_ones_the_message_names() {
    let names: Vec<String> = (0..12).map(|n| format!("step{n}.sh")).collect();
    let mut v = good();
    v["context"] = json!(format!(
        "The nightly check has failed since Monday in {} and nothing is released.",
        names.join(", ")
    ));
    let (code, out, _) = raised(&v, &CITED[..]);
    assert_eq!(code, Some(1), "{out}");
    let listed: Vec<&str> = out["error"]["words"]
        .as_array()
        .unwrap()
        .iter()
        .map(|w| w["word"].as_str().unwrap())
        .collect();
    assert_eq!(listed, names);
    let said = out["error"]["message"].as_str().unwrap();
    assert!(said.contains(", and 2 more"), "{said}");
    assert!(!said.contains("step11.sh"), "{said}");
}

/// A stuck run's question with these labels, its other texts in plain words.
fn stuck_run(labels: &[&str]) -> Value {
    let mut v = good();
    v["options"] = labels
        .iter()
        .zip(["first", "second", "third"])
        .map(|(l, nth)| {
            json!({"label": l, "reason": format!("It is the {nth} way out of here."),
                "next": format!("The session that opened the run takes the {nth} way.")})
        })
        .collect();
    v
}

/// What the coordinate template advises: the state's name with spaces.
#[test]
fn a_stuck_runs_question_with_the_states_name_in_spaces_is_raised() {
    let v = stuck_run(&["go on to record find", "stop the run"]);
    let (code, out, _) = raised_to_owner(&v);
    assert_eq!(code, Some(0), "{out}");
}

/// What plugin 0.85.0 and older advise, whose scripts count only that answer.
#[test]
fn an_older_plugins_stuck_run_question_may_name_the_state_in_its_label_alone() {
    let (go, stop) = ("go on to record_find", "stop the run");
    for labels in [[go, stop], [stop, go]] {
        let (code, out, _) = raised_to_owner(&stuck_run(&labels));
        assert_eq!(code, Some(0), "{labels:?} gave {out}");
    }
    // Refused for that name in that part; true when the refusal gives the
    // exception for a stuck run's labels.
    let refused = |v: &Value, part: &str| {
        let (code, out, writes) = raised_to_owner(v);
        assert_eq!(code, Some(1), "{v} gave {out}");
        assert!(writes.is_empty(), "koto wrote: {writes:?}");
        assert_eq!(
            out["error"]["words"],
            json!([{"part": part, "word": "record_find", "kind": "code-name"}])
        );
        let said = out["error"]["message"].as_str().unwrap();
        // It stands directly behind the advice it is the exception to.
        assert_eq!(
            said.contains(&format!(
                ", what it stands for. {STUCK_RUN_EXCEPTION} A link"
            )),
            said.contains("One exception"),
            "{said}"
        );
        said.contains("One exception")
    };
    for labels in [
        &[go, stop, "ask me again later"][..],
        &[go, "leave the run"][..],
        &[go, "Stop the run"][..],
        &[go, "stop the run now"][..],
        &["go on to record_find now", stop][..],
        &["Go on to record_find", stop][..],
    ] {
        assert!(
            refused(&stuck_run(labels), "options[0].label"),
            "{labels:?} got no exception"
        );
    }
    // Another label that holds the same name asks something else.
    assert!(!refused(
        &stuck_run(&["raise record_find", stop]),
        "options[0].label"
    ));
    let mut need = stuck_run(&[go, stop]);
    need["need"] = json!("reserved-step");
    need["needed"] = json!("Your word that the run may skip its step.");
    assert!(!refused(&need, "options[0].label"));
    // The label is let off and another part is refused: the refusal names that
    // part alone, and says that the label keeps the exact name. With a label
    // that asks something else, or that has the name in spaces, it says nothing
    // of it.
    let text = "The run is moved to record_find and does not come back here.";
    for (label, told) in [
        (go, true),
        ("go on to record find", false),
        ("raise the find", false),
    ] {
        for i in [0, 1] {
            for part in ["reason", "next"] {
                let mut v = stuck_run(&[label, stop]);
                v["options"][i][part] = json!(text);
                assert_eq!(refused(&v, &format!("options[{i}].{part}")), told);
            }
        }
        for part in ["context", "problem", "question"] {
            let mut v = stuck_run(&[label, stop]);
            v[part] = json!(format!("{text} Is that what you want for it?"));
            assert_eq!(refused(&v, part), told);
        }
    }
}

/// What a refusal of a stuck run's question says about its labels.
const STUCK_RUN_EXCEPTION: &str = "One exception: a question on how a stuck run goes on keeps the state's exact name in the label `go on to <state>`, with `stop the run` as the only other option, each written exactly so. Plugins of 0.85.0 and older count no other form of the name.";

/// A session that follows the refusal gets its question raised: the labels are
/// taken from the message, with the refused word as the state.
#[test]
fn the_labels_the_stuck_run_refusal_names_are_taken() {
    let (code, out, _) = raised_to_owner(&stuck_run(&["Go on to record_find now", "leave it"]));
    assert_eq!(code, Some(1), "{out}");
    let word = out["error"]["words"][0]["word"].as_str().unwrap();
    let said = out["error"]["message"].as_str().unwrap();
    let exception = said.split("One exception: ").nth(1).expect("the exception");
    let named: Vec<String> = exception
        .split('`')
        .skip(1)
        .step_by(2)
        .take(2)
        .map(|l| l.replace("<state>", word))
        .collect();
    assert_eq!(named, ["go on to record_find", "stop the run"]);
    let labels: Vec<&str> = named.iter().map(String::as_str).collect();
    let (code, out, _) = raised_to_owner(&stuck_run(&labels));
    assert_eq!(code, Some(0), "{out}");
}

/// What owed-answer.sh tells a session to say when an answer has to be given
/// again, taken from the script's own text.
#[test]
fn the_words_for_an_answer_asked_again_are_raised() {
    let script = include_str!("../../../skills/coordinate/scripts/owed-answer.sh");
    let mut said = Vec::new();
    for line in script.lines().filter(|l| l.contains("asked in place of")) {
        let quoted = line.split('"').nth(1).expect("the words are quoted");
        let quoted = if quoted.contains("You chose") {
            quoted.replacen("%s", "Postgres", 1)
        } else {
            quoted.to_string()
        };
        said.push(quoted.replacen("%s", " on 2026-09-20", 1));
    }
    assert_eq!(
        said,
        [
            "You typed a reply on 2026-09-20 before, and that could not be recorded.",
            "You chose Postgres on 2026-09-20 before, and that could not be recorded.",
        ]
    );
    // For a label that names a state exactly, the script quotes the name with
    // spaces and offers the label as it was chosen. Its suite holds it to both,
    // and the two are raised together.
    let state =
        "You chose go on to record find on 2026-09-20 before, and that could not be recorded.";
    let offered = "go on to record_find";
    let suite = include_str!("../../../skills/coordinate/scripts/owed-answer_test.sh");
    assert!(suite.contains(&format!("says: \"{state}\" Offer {offered} first,")));
    let mut again = stuck_run(&[offered, "stop the run"]);
    again["context"] = json!(state);
    let (code, out, _) = raised_to_owner(&again);
    assert_eq!(code, Some(0), "{out}");
    said.push(state.to_string());
    for text in said {
        let mut v = good();
        v["context"] = json!(text);
        let (code, out, _) = raised_to_owner(&v);
        assert_eq!(code, Some(0), "{text} gave {out}");
    }
}

#[test]
fn a_command_and_what_is_needed_may_hold_exact_names() {
    let mut v = good();
    v["command"] = json!("scripts/run-all.sh --at 9f3c2ab");
    let (code, out, _) = raised_to_owner(&v);
    assert_eq!(code, Some(0), "{out}");
    v["need"] = json!("credential");
    v["needed"] = json!("write access for deploy_token in ~/widgets/settings");
    let (code, out, _) = raised(&v, &[]);
    assert_eq!(code, Some(0), "{out}");
}
