//! Text one session shows from another, made safe to print.
//!
//! A listing shows question text, option labels, reasons, session names and
//! machine labels that another session wrote, possibly on another machine.
//! None of it is trusted: it may carry terminal control sequences, markup
//! that would read as structure where it is printed, or words written to
//! look like an instruction. [`text`] neutralises the first two and caps the
//! length; the third can't be removed from text, so every such field is also
//! marked as data where it is emitted, and the skill reading it is told to
//! treat it as data.

use serde_json::Value;

/// The most characters one untrusted field keeps. Past it the text is cut
/// and [`TRUNCATED`] appended, so a reader can see it was cut.
pub const MAX_CHARS: usize = 500;

/// What marks a field cut at [`MAX_CHARS`].
pub const TRUNCATED: &str = " [truncated]";

/// The characters escaped with a backslash: Markdown and HTML markup that
/// would otherwise read as emphasis, code, a link, a heading, a table cell
/// or a tag where the text is printed.
const MARKUP: &[char] = &['\\', '`', '*', '_', '[', ']', '<', '>', '#', '|', '~', '!'];

/// `s` made safe to print: every control character (escape sequences, line
/// breaks and tabs among them) written out as `\u{..}` so it can neither
/// move the cursor nor start a new line, markup escaped with a backslash,
/// and the result cut at [`MAX_CHARS`] characters with [`TRUNCATED`] after.
/// The cut is made on the input's characters, before escaping, so an escape
/// is never split.
pub fn text(s: &str) -> String {
    let mut out = String::with_capacity(s.len().min(MAX_CHARS * 2));
    let mut cut = false;
    for (taken, c) in s.chars().enumerate() {
        if taken == MAX_CHARS {
            cut = true;
            break;
        }
        push_escaped(&mut out, c);
    }
    if cut {
        out.push_str(TRUNCATED);
    }
    out
}

/// `s` escaped as [`text`] escapes it and kept whole, for a part the person
/// has to read to the end before they answer. Only for text whose length is
/// already bounded where it's read, as a stored question's is.
pub fn whole(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        push_escaped(&mut out, c);
    }
    out
}

fn push_escaped(out: &mut String, c: char) {
    if c.is_control() || is_format(c) {
        out.push_str(&format!("\\u{{{:x}}}", c as u32));
    } else if MARKUP.contains(&c) {
        out.push('\\');
        out.push(c);
    } else {
        out.push(c);
    }
}

/// A name from another session (an identity, a session or anchor name, a
/// `waiting_on` label): kept byte for byte when it holds only the
/// characters koto allows in names, so a caller can still match it against
/// another listing, and made safe with [`text`] otherwise. Such a name holds
/// no control character and no markup that changes structure.
pub fn name(s: &str) -> String {
    let plain = s.len() <= MAX_CHARS
        && s.chars().all(|c| {
            c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-' | ':' | '/' | '@' | '+')
        });
    if plain {
        s.to_string()
    } else {
        text(s)
    }
}

/// Characters that are invisible or reorder text without being control
/// characters: bidirectional overrides and isolates, zero-width joiners and
/// the byte-order mark. They are written out like control characters.
fn is_format(c: char) -> bool {
    matches!(c,
        '\u{200b}'..='\u{200f}'
        | '\u{202a}'..='\u{202e}'
        | '\u{2060}'..='\u{2069}'
        | '\u{feff}')
}

/// A JSON value from another session made safe: a string through [`text`],
/// an array element by element, anything else (a number, a boolean, null)
/// as it is. An object is made safe field by field.
pub fn value(v: &Value) -> Value {
    match v {
        Value::String(s) => Value::String(text(s)),
        Value::Array(a) => Value::Array(a.iter().map(value).collect()),
        Value::Object(m) => Value::Object(m.iter().map(|(k, v)| (text(k), value(v))).collect()),
        other => other.clone(),
    }
}

/// Put every app name in `v` (a `program` key, at any depth) through the same
/// text check as the other text: koto takes that name on the app's word.
pub fn programs(v: &mut Value) {
    match v {
        Value::Array(a) => a.iter_mut().for_each(programs),
        Value::Object(m) => {
            for (k, x) in m.iter_mut() {
                if k == "program" {
                    *x = value(x);
                } else {
                    programs(x);
                }
            }
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plain_text_is_unchanged() {
        assert_eq!(
            text("Postgres or SQLite for the cache?"),
            "Postgres or SQLite for the cache?"
        );
    }

    #[test]
    fn control_sequences_are_written_out() {
        let s = text("red\u{1b}[31m text\r\n# Heading");
        assert!(!s.contains('\u{1b}'), "{s}");
        assert!(!s.contains('\n') && !s.contains('\r'), "{s}");
        assert_eq!(s, "red\\u{1b}\\[31m text\\u{d}\\u{a}\\# Heading");
    }

    #[test]
    fn markup_is_escaped() {
        assert_eq!(
            text("<b>*hi*</b> [x](y) `c`"),
            "\\<b\\>\\*hi\\*\\</b\\> \\[x\\](y) \\`c\\`"
        );
    }

    #[test]
    fn bidirectional_overrides_are_written_out() {
        assert_eq!(text("a\u{202e}b"), "a\\u{202e}b");
    }

    #[test]
    fn long_text_is_cut_with_a_marker() {
        let s = text(&"x".repeat(10_000));
        assert!(s.ends_with(TRUNCATED), "{}", &s[s.len() - 20..]);
        assert_eq!(s.chars().count(), MAX_CHARS + TRUNCATED.chars().count());
        // Exactly the cap is not cut.
        assert!(!text(&"y".repeat(MAX_CHARS)).ends_with(TRUNCATED));
    }

    #[test]
    fn an_app_name_is_made_safe_at_any_depth_and_nothing_else_changes() {
        let mut v = serde_json::json!({
            "program": "a*b", "text": "c*d",
            "decider": {"program": "e\nf", "handle": "g*h"},
            "entries": [{"program": null}, {"program": "plain-app"}],
        });
        programs(&mut v);
        assert_eq!(
            v,
            serde_json::json!({
                "program": "a\\*b", "text": "c*d",
                "decider": {"program": "e\\u{a}f", "handle": "g*h"},
                "entries": [{"program": null}, {"program": "plain-app"}],
            })
        );
    }

    #[test]
    fn names_koto_allows_are_kept_and_others_made_safe() {
        assert_eq!(name("work-on_a1/q-2"), "work-on_a1/q-2");
        assert_eq!(name("person:owner"), "person:owner");
        assert_eq!(name("a<b>"), "a\\<b\\>");
        assert_eq!(name("x\u{1b}y"), "x\\u{1b}y");
    }

    #[test]
    fn values_are_made_safe_through_arrays_and_objects() {
        let v = serde_json::json!({"a": ["<x>", 3, null], "b": true});
        assert_eq!(
            value(&v),
            serde_json::json!({"a": ["\\<x\\>", 3, null], "b": true})
        );
    }
}
