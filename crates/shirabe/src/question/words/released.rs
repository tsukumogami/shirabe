//! The fixed texts released scripts write, which name a run, a path or a
//! reason code: `need-raise.sh` and `origin-hold.sh` of plugin 0.85.0 and
//! older. A session keeps the plugin it started with while an upgrade replaces
//! the `shirabe` it calls, and a need refused for its words would never reach
//! the owner. These texts skip the word check, and those from before an option
//! had a `next` may lack it. Nothing else is let off here, but for the one
//! label of a stuck run's question ([`state_label`]). Two more things skip the
//! check in `content`: a stored question raised again unchanged with
//! `--carries`, and the review of a provisional decision.
//!
//! A content is one of them only when its context, problem, question, options
//! and ground are that script's sentences word for word, around the names they
//! carry. The words of one option alone never count, since anyone can copy
//! them. This module can go once no running session uses plugin 0.85.0 or
//! older.

use regex::Regex;
use serde_json::Value;
use std::sync::OnceLock;

/// The texts, one object for each script, kind and release, with the names
/// they carry as `{0}` and `{1}`. An option's `short` is the label used when
/// the name makes the first one too long. Nobody updates them.
const TEXTS: &str = include_str!("released.json");

/// The parts a text's names are read from, joined by a line break.
const PARTS: [&str; 3] = ["context", "problem", "question"];

struct Text {
    /// The three [`PARTS`], with a group where each name first stands.
    pattern: Regex,
    /// How many names it carries.
    names: usize,
    fixed: Value,
}

fn parts(v: &Value) -> Option<String> {
    let parts: Option<Vec<&str>> = PARTS.iter().map(|k| v.get(k)?.as_str()).collect();
    Some(parts?.join("\n"))
}

fn texts() -> &'static [Text] {
    static ALL: OnceLock<Vec<Text>> = OnceLock::new();
    ALL.get_or_init(|| {
        let all: Vec<Value> = serde_json::from_str(TEXTS).expect("released.json is a list");
        all.into_iter()
            .map(|fixed| {
                let whole = parts(&fixed).expect("a text has its three parts");
                let mut pattern = regex::escape(&whole);
                let mut names = 0;
                for n in 0..2 {
                    let mark = regex::escape(&format!("{{{n}}}"));
                    if !pattern.contains(&mark) {
                        break;
                    }
                    // Only the first place binds the name; the others are
                    // compared once it is filled in.
                    pattern = pattern
                        .replacen(&mark, &format!(r"(?P<n{n}>\S*)"), 1)
                        .replace(&mark, r"\S*");
                    names = n + 1;
                }
                Text {
                    pattern: Regex::new(&format!("^{pattern}$")).expect("the pattern compiles"),
                    names,
                    fixed,
                }
            })
            .collect()
    })
}

fn fill(text: &str, names: &[&str]) -> String {
    let mut out = text.to_string();
    for (n, name) in names.iter().enumerate() {
        out = out.replace(&format!("{{{n}}}"), name);
    }
    out
}

/// A text a released script wrote.
pub struct Released {
    /// Its script says for no option what happens next, as `origin-hold.sh` and
    /// `need-raise.sh` of plugin 0.84.0 and older don't.
    pub without_next: bool,
}

/// The released text `v`, a content as `raise` was given it, is, or none.
pub fn released(v: &Value) -> Option<Released> {
    let whole = parts(v)?;
    let text = texts().iter().find(|t| {
        let Some(found) = t.pattern.captures(&whole) else {
            return false;
        };
        let names: Vec<&str> = (0..t.names)
            .map(|n| &found[format!("n{n}").as_str()])
            .collect();
        let same = |given: Option<&Value>, fixed: &Value| {
            given.and_then(Value::as_str) == fixed.as_str().map(|s| fill(s, &names)).as_deref()
        };
        let same_option = |given: &Value, fixed: &Value| {
            let keys = ["label", "reason", "next"];
            given
                .as_object()
                .is_some_and(|o| o.keys().all(|k| keys.contains(&k.as_str())))
                && (same(given.get("label"), &fixed["label"])
                    || (fixed["short"].is_string() && given.get("label") == Some(&fixed["short"])))
                && same(given.get("reason"), &fixed["reason"])
                && same(given.get("next"), &fixed["next"])
        };
        let (Some(given), Some(fixed)) = (
            v.get("options").and_then(Value::as_array),
            t.fixed["options"].as_array(),
        ) else {
            return false;
        };
        PARTS
            .iter()
            .chain(&["ground"])
            .all(|k| same(v.get(*k), &t.fixed[*k]))
            && given.len() == fixed.len()
            && given.iter().zip(fixed).all(|(g, f)| same_option(g, f))
    })?;
    let options = text.fixed["options"].as_array()?;
    Some(Released {
        without_next: options.iter().all(|o| o["next"].is_null()),
    })
}

/// The one of `labels` that names a state exactly, when they are the two
/// options plugin 0.85.0 and older tell a session to offer for a stuck run:
/// `go on to <state>` and `stop the run`. Those plugins count only an answer
/// that holds the state's name as it is, so another wording would leave the
/// run stuck. Only that label is let off, never the texts beside it. This
/// checks the wording alone: it doesn't know whether the state exists. A newer
/// plugin offers the same exact name when the stuck run may be on one of those,
/// and the name with spaces otherwise, so either form can come.
pub fn state_label(labels: &[&str]) -> Option<usize> {
    static STATE: OnceLock<Regex> = OnceLock::new();
    let state = STATE
        .get_or_init(|| Regex::new(r"^go on to [a-z][a-z0-9_]*$").expect("the pattern compiles"));
    match labels {
        [first, "stop the run"] if state.is_match(first) => Some(0),
        ["stop the run", second] if state.is_match(second) => Some(1),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn is_released(v: &Value) -> bool {
        released(v).is_some()
    }

    /// Each text with made-up names filled in, as its script sends it.
    fn sent() -> Vec<Value> {
        let names = ["acme_widgets_issue_12", "id_differs"];
        texts()
            .iter()
            .map(|t| {
                let mut v = t.fixed.clone();
                let o = v.as_object_mut().unwrap();
                o.remove("plugin");
                for option in o["options"].as_array_mut().unwrap() {
                    option.as_object_mut().unwrap().remove("short");
                }
                serde_json::from_str(&fill(&v.to_string(), &names)).unwrap()
            })
            .collect()
    }

    #[test]
    fn every_released_text_is_known_whatever_names_it_carries() {
        let all = sent();
        assert_eq!(all.len(), 25);
        for v in all {
            assert!(is_released(&v), "{v}");
        }
    }

    #[test]
    fn only_the_texts_that_never_had_a_next_are_marked_as_without_one() {
        for (v, t) in sent().iter().zip(texts()) {
            let old = t.fixed["plugin"] != json!("0.85.0");
            assert_eq!(released(v).unwrap().without_next, old, "{v}");
        }
    }

    #[test]
    fn a_text_with_one_part_changed_is_not_a_released_one() {
        for v in sent() {
            for key in ["context", "problem", "question", "ground"] {
                let mut other = v.clone();
                other[key] = json!(format!("{} More.", v[key].as_str().unwrap()));
                assert!(!is_released(&other), "{key}: {other}");
            }
            let options = v["options"].as_array().unwrap();
            for i in 0..options.len() {
                for key in ["label", "reason", "next"] {
                    let mut other = v.clone();
                    other["options"][i][key] = json!("Something else");
                    assert!(!is_released(&other), "options[{i}].{key}: {other}");
                }
            }
            let mut fewer = v.clone();
            fewer["options"].as_array_mut().unwrap().pop();
            assert!(!is_released(&fewer), "{fewer}");
        }
    }

    #[test]
    fn a_name_that_differs_from_part_to_part_is_not_a_released_text() {
        for v in sent() {
            let s = v.to_string();
            if let Some(at) = s.rfind("acme_widgets_issue_12") {
                let mut other = s.clone();
                other.replace_range(at..at + "acme_widgets_issue_12".len(), "run-all.sh");
                if s.matches("acme_widgets_issue_12").count() > 1 {
                    let other: Value = serde_json::from_str(&other).unwrap();
                    assert!(!is_released(&other), "{other}");
                }
            }
        }
    }
}
