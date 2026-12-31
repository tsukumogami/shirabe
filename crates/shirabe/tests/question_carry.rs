//! `shirabe question raise --carries <identity>`: raising a stored question
//! again, word for word, where the rules on a new question's parts would
//! refuse it. Driven against the koto stand-in, whose call log shows which
//! koto commands ran.

mod question_support;

use question_support::*;
use serde_json::{json, Value};

const OLD: &str = "000000000009";
const CITED: [&str; 2] = ["--attempt", "000000000001"];

/// The content `raise` takes for `stored`, as retire-batch.sh writes it: the
/// question under its own name.
fn taken_back(stored: &[u8]) -> Value {
    let mut v = json(stored);
    let o = v.as_object_mut().unwrap();
    let ask = o.remove("ask").unwrap();
    o.insert("question".into(), ask);
    v
}

/// `solo` with the question `stored` in it, open or not, and its identity.
fn holding(stored: &[u8]) -> (Standin, String) {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let identity = s.serve("old", OLD, stored, "");
    (s, identity)
}

/// `raise --carries <carries>` of `v` to the owner: the exit code, the output
/// and the stored bytes of what it raised.
fn carry(s: &Standin, v: &Value, carries: &str, extra: &[&str]) -> (Option<i32>, Value, Vec<u8>) {
    let path = s.file("content.json", serde_json::to_vec(v).unwrap());
    let mut args = vec![
        "raise",
        "--in",
        "solo",
        "--content",
        path.as_str(),
        "--to",
        "person:owner",
        "--carries",
        carries,
    ];
    args.extend_from_slice(extra);
    let out = s.cmd(&args).assert().get_output().clone();
    let j = json(&out.stdout);
    let bytes = j["identity"]
        .as_str()
        .and_then(|i| std::fs::read(s.data.join("content").join(i.replace('/', "_"))).ok())
        .unwrap_or_default();
    (out.status.code(), j, bytes)
}

/// `stored`, given as good.json is with a context of three words, which a new
/// question may not have.
fn short_context(stored: Vec<u8>) -> Vec<u8> {
    let long = json!(good()["context"].as_str().unwrap()).to_string();
    let s = String::from_utf8(stored).unwrap();
    assert!(s.contains(&long[1..long.len() - 1]));
    s.replace(&long[1..long.len() - 1], "The build cache.")
        .into_bytes()
}

#[test]
fn a_question_stored_without_next_is_carried_byte_for_byte_and_named() {
    let old = short_context(stored_without_next(&good()));
    let (s, identity) = holding(&old);
    let (code, out, bytes) = carry(&s, &taken_back(&old), &identity, &CITED);
    assert_eq!(code, Some(0), "{out}");
    assert_eq!(out["without_next"], json!(["SQLite", "Postgres", "Redis"]));
    assert_eq!(out["carries"], json!(identity));
    assert_eq!(bytes, old);
}

/// `solo`'s question `old`, raised by `raiser` and waiting on `addressee`.
fn waiting(s: &Standin, raiser: &str, addressee: Value, open: bool) -> String {
    let stored = stored_of(&good());
    let identity = s.serve(raiser, OLD, &stored, "");
    let key = identity.replace('/', "_");
    let mut h = json(&std::fs::read(s.data.join("history").join(&key)).unwrap());
    h["addressee"] = addressee;
    h["open"] = json!(open);
    s.write(&format!("history/{key}"), h.to_string());
    identity
}

/// The real koto runs the printed commands in scripts/question-commands_test.sh.
#[test]
fn carrying_an_open_question_says_how_to_withdraw_it() {
    let owner = json!({"kind": "person", "name": "owner"});
    let manager = json!({"kind": "session", "name": "manager"});
    let continued = json!({"v": 1, "stretches": [{"complete": true, "members": [
        {"name": "old", "joined_by": null, "newest": false},
        {"name": "solo", "joined_by": "supersede", "newest": true}
    ]}]});
    // A chain that doesn't name the session it was asked about can't be read.
    let unread = json!({"v": 1, "stretches": []});
    let cant = " solo can't: only old, which raised it, or a session that continues it can.";
    let unknown = " Whether solo continues old, which raised it, couldn't be read; the command works as printed for old.";
    for (what, raiser, chain, addressee, in_, waits, who) in [
        (
            "its raiser",
            "solo",
            None,
            &owner,
            "solo",
            "wait on the owner",
            "",
        ),
        (
            "a continuing session",
            "old",
            Some(&continued),
            &owner,
            "solo",
            "wait on the owner",
            "",
        ),
        (
            "another session",
            "old",
            None,
            &owner,
            "old",
            "wait on the owner",
            cant,
        ),
        (
            "a session whose chain can't be read",
            "old",
            Some(&unread),
            &owner,
            "old",
            "wait on the owner",
            unknown,
        ),
        (
            "a session's question",
            "solo",
            None,
            &manager,
            "solo",
            "wait for an answer",
            "",
        ),
    ] {
        let s = Standin::new();
        undecided_attempt(&s, "solo");
        if let Some(c) = chain {
            s.write("chain/solo", c.to_string());
        }
        let first = waiting(&s, raiser, addressee.clone(), true);
        let v = taken_back(&stored_of(&good()));
        let (code, out, _) = carry(&s, &v, &first, &CITED);
        assert_eq!(code, Some(0), "{what}: {out}");
        let new = out["identity"].as_str().unwrap();
        let said = &out["first_still_open"];
        assert_eq!(said["identity"], json!(first), "{what}");
        let command = format!(
            "shirabe question withdraw {first} --in {in_} --reason 'raised again as {new}'"
        );
        assert_eq!(said["withdraw_command"], json!(command), "{what}");
        let message = said["message"].as_str().unwrap();
        assert!(
            message.starts_with(&format!(
                "{first} is still open, so both questions {waits} until it is withdrawn. Withdraw it now: `{command}`.{who} If koto refuses "
            )),
            "{what}: {message}"
        );
        assert!(
            message.ends_with(&format!(
                "`shirabe question withdraw {new} --in solo --reason '{first} was answered'`."
            )),
            "{what}: {message}"
        );
        // It is said, and nothing is withdrawn.
        assert!(
            !s.writes().iter().any(|w| w.contains("withdrawn")),
            "{what}: {:?}",
            s.writes()
        );
    }
}

#[test]
fn carrying_a_closed_question_says_nothing_about_withdrawing() {
    let s = Standin::new();
    undecided_attempt(&s, "solo");
    let owner = json!({"kind": "person", "name": "owner"});
    let first = waiting(&s, "solo", owner, false);
    let v = taken_back(&stored_of(&good()));
    let (code, out, _) = carry(&s, &v, &first, &CITED);
    assert_eq!(code, Some(0), "{out}");
    assert_eq!(out["carries"], json!(first));
    assert!(out.get("first_still_open").is_none(), "{out}");
}

#[test]
fn a_question_stored_with_next_is_carried_byte_for_byte() {
    let old = stored_of(&good());
    let (s, identity) = holding(&old);
    let (code, out, bytes) = carry(&s, &taken_back(&old), &identity, &CITED);
    assert_eq!(code, Some(0), "{out}");
    assert!(out.get("without_next").is_none(), "{out}");
    assert_eq!(bytes, old);
}

#[test]
fn a_carry_with_one_character_changed_is_held_to_every_rule() {
    let old = stored_without_next(&good());
    type Change = fn(&mut Value);
    let changes: [(&str, Change); 9] = [
        ("context", |v| {
            v["context"] = json!(format!("{}!", v["context"].as_str().unwrap()))
        }),
        ("problem", |v| {
            v["problem"] = json!(format!("{}!", v["problem"].as_str().unwrap()))
        }),
        ("question", |v| {
            v["question"] = json!("Which store should the build cache use??")
        }),
        ("option label", |v| {
            v["options"][0]["label"] = json!("SQLite3")
        }),
        ("option reason", |v| {
            v["options"][2]["reason"] = json!("Fastest in the benchmark, yet nothing else uses it.")
        }),
        ("option order", |v| {
            v["options"].as_array_mut().unwrap().swap(0, 1)
        }),
        ("ground", |v| {
            v["ground"] = json!("The owner's team operates it.")
        }),
        ("waiting", |v| v["waiting"] = json!(["issue-12"])),
        ("label", |v| v["label"] = json!("build cache stores")),
    ];
    for (part, change) in changes {
        let (s, identity) = holding(&old);
        let mut v = taken_back(&old);
        change(&mut v);
        let (code, out, _) = carry(&s, &v, &identity, &CITED);
        assert_eq!(code, Some(1), "{part}: {out}");
        assert_eq!(out["error"]["field"], json!("options[0].next"), "{part}");
        let said = out["error"]["message"].as_str().unwrap();
        assert!(said.contains(&identity), "{part}: {said}");
        assert!(s.writes().is_empty(), "{part}: koto wrote {:?}", s.writes());
    }
}

/// A question stored before `raise` refused words a person can't look up goes
/// on as it is, and any change brings the refusal back.
#[test]
fn a_stored_question_holding_a_refused_word_is_carried_only_unchanged() {
    let long = good()["context"].as_str().unwrap().to_string();
    let context = "The list in docs/install.md is read on every one of the runs.";
    let old = String::from_utf8(stored_of(&good()))
        .unwrap()
        .replace(&long, context)
        .into_bytes();
    let (s, identity) = holding(&old);
    let (code, out, bytes) = carry(&s, &taken_back(&old), &identity, &CITED);
    assert_eq!(code, Some(0), "{out}");
    assert_eq!(bytes, old);

    let (s, identity) = holding(&old);
    let mut v = good();
    v["context"] = json!(context);
    v["ground"] = json!("The owner's team operates it.");
    let (code, out, _) = carry(&s, &v, &identity, &CITED);
    assert_eq!(code, Some(1), "{out}");
    assert_eq!(
        out["error"]["words"],
        json!([{"part": "context", "word": "docs/install.md", "kind": "file-path"}]),
        "{out}"
    );
    let said = out["error"]["message"].as_str().unwrap();
    assert!(!said.contains("A question that was already asked can be raised again as it stands: name it with `--carries`."), "{said}");
    assert!(s.writes().is_empty(), "koto wrote {:?}", s.writes());
}

/// `v` with a refused word in its context and in its first option's `next`,
/// as the file it was raised with, and the bytes stored for that file before
/// `raise` refused such words.
fn asked_before_the_check(mut v: Value) -> (Value, Vec<u8>) {
    let mut stored = String::from_utf8(stored_of(&v)).unwrap();
    for (at, text) in [
        (
            "/context",
            "The list in docs/install.md is read on every one of the runs.",
        ),
        (
            "/options/0/next",
            "I set it up with run-all.sh and move the cache to it.",
        ),
    ] {
        let part = v.pointer_mut(at).unwrap();
        let was = part.as_str().unwrap();
        assert!(stored.contains(was), "{at}");
        stored = stored.replace(was, text);
        *part = json!(text);
    }
    (v, stored.into_bytes())
}

/// good.json as a need. A need rests on no attempt.
fn good_need() -> Value {
    let mut v = good();
    v["need"] = json!("credential");
    v["needed"] = json!("A deploy token for the staging account.");
    v
}

/// The file a question was first raised with gives each `next` apart from its
/// reason, and what is stored doesn't. Unchanged, it is taken all the same.
#[test]
fn the_file_a_question_was_raised_with_is_carried_whatever_words_it_holds() {
    for (what, v, cited) in [
        ("question", good(), &CITED[..]),
        ("need", good_need(), &[][..]),
    ] {
        let (file, old) = asked_before_the_check(v);
        let (s, identity) = holding(&old);
        let (code, out, bytes) = carry(&s, &file, &identity, cited);
        assert_eq!(code, Some(0), "{what}: {out}");
        assert_eq!(out["carries"], json!(identity), "{what}");
        assert_eq!(bytes, old, "{what}");
    }
}

#[test]
fn the_file_a_question_was_raised_with_is_refused_for_its_words_once_changed() {
    let words = json!([
        {"part": "context", "word": "docs/install.md", "kind": "file-path"},
        {"part": "options[0].next", "word": "run-all.sh", "kind": "script-name"},
    ]);
    for (what, v, cited) in [
        ("question", good(), &CITED[..]),
        ("need", good_need(), &[][..]),
    ] {
        let (file, old) = asked_before_the_check(v);
        for at in [
            "/problem",
            "/question",
            "/options/1/label",
            "/options/1/reason",
            "/options/1/next",
            "/ground",
            "/label",
        ] {
            let (s, identity) = holding(&old);
            let mut changed = file.clone();
            let part = changed.pointer_mut(at).unwrap();
            *part = json!(format!("{}!", part.as_str().unwrap()));
            let (code, out, _) = carry(&s, &changed, &identity, cited);
            assert_eq!(code, Some(1), "{what} {at}: {out}");
            assert_eq!(out["error"]["words"], words, "{what} {at}: {out}");
            assert!(
                s.writes().is_empty(),
                "{what} {at}: koto wrote {:?}",
                s.writes()
            );
        }
    }
}

/// A file that gives each `next` apart is let off the check on words alone:
/// one that would store the very bytes that are stored still has to say enough.
#[test]
fn the_file_a_question_was_raised_with_is_refused_for_a_short_context() {
    let old = short_context(stored_of(&good()));
    let mut file = good();
    file["context"] = json(&old)["context"].clone();
    let (s, identity) = holding(&old);
    let (code, out, _) = carry(&s, &file, &identity, &CITED);
    assert_eq!(code, Some(1), "{out}");
    assert_eq!(out["error"]["field"], json!("context"), "{out}");
    assert!(s.writes().is_empty(), "koto wrote {:?}", s.writes());
}

/// A need from before needs had options is carried with the three every need
/// was once given, since koto takes no answer to one without options.
#[test]
fn a_need_stored_without_options_is_carried_with_ones_the_person_can_pick() {
    let mut v = good();
    v["need"] = json!("credential");
    v["needed"] = json!("A deploy token for the staging account.");
    let mut old = String::from_utf8(stored_of(&v)).unwrap();
    let from = old.find(",\"options\":[").expect("the need has options");
    let to = from + old[from..].find(']').unwrap() + 1;
    old.replace_range(from..to, "");
    let old = old.into_bytes();
    let (s, identity) = holding(&old);
    let (code, out, bytes) = carry(&s, &taken_back(&old), &identity, &[]);
    assert_eq!(code, Some(0), "{out}");
    let labels = json!(["Done", "Can't do it", "Do it another way"]);
    assert_eq!(out["without_next"], labels, "{out}");
    let new = json(&bytes);
    let given: Vec<&Value> = new["options"]
        .as_array()
        .unwrap()
        .iter()
        .map(|o| &o["label"])
        .collect();
    assert_eq!(json!(given), labels);
    // Nothing else is let through with it.
    let mut other = taken_back(&old);
    other["ground"] = json!("Another ground than the one that is stored.");
    let (code, out, _) = carry(&s, &other, &identity, &[]);
    assert_eq!(code, Some(1), "{out}");
    assert_eq!(out["error"]["field"], json!("options"), "{out}");
}

#[test]
fn a_carry_naming_a_question_that_cant_be_read_is_refused_and_writes_nothing() {
    let old = stored_without_next(&good());
    // None by that identity, and one whose content koto won't print.
    let (s, identity) = holding(&old);
    let missing = "sid-old/000000000404";
    s.write(
        "not-found",
        format!("decisions history {missing}\ndecisions history -- {missing}\n"),
    );
    let (code, out, _) = carry(&s, &taken_back(&old), missing, &CITED);
    assert!(code.is_some_and(|c| c != 0), "{out}");
    // Refused for that, and not as a new question with no `next`.
    assert_eq!(out["error"]["code"], json!("decision_not_found"), "{out}");
    assert!(s.writes().is_empty(), "koto wrote: {:?}", s.writes());
    s.break_content(&identity, Broken::Refused);
    let (code, out, _) = carry(&s, &taken_back(&old), &identity, &CITED);
    assert_eq!(code, Some(1), "{out}");
    assert_eq!(out["error"]["field"], json!("carries"));
    assert!(s.writes().is_empty(), "koto wrote: {:?}", s.writes());
    // And something that is no identity at all.
    let (code, out, _) = carry(&s, &taken_back(&old), "solo", &CITED);
    assert_eq!(code, Some(2), "{out}");
    assert!(s.writes().is_empty(), "koto wrote: {:?}", s.writes());
}

#[test]
fn a_stored_question_with_a_secret_or_over_a_size_limit_is_not_carried() {
    let plain = String::from_utf8(stored_without_next(&good())).unwrap();
    for (from, to) in [
        ("build cache sits", format!("ghp_{} sits", "a".repeat(36))),
        ("build cache store", "x".repeat(129)),
    ] {
        assert!(plain.contains(from));
        let old = plain.replace(from, &to).into_bytes();
        let (s, identity) = holding(&old);
        let (code, out, _) = carry(&s, &taken_back(&old), &identity, &CITED);
        assert!(code.is_some_and(|c| c != 0), "{out}");
        // It can't be used at all, so there is nothing to compare with.
        assert_eq!(out["error"]["field"], json!("carries"), "{out}");
        assert!(s.writes().is_empty(), "koto wrote: {:?}", s.writes());
    }
}
