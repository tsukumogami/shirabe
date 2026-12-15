//! A question's content: what the raising session supplies, the checks
//! `raise` makes on it, and the one stored form koto hashes and keeps.
//!
//! Every field is the caller's. The command composes nothing beyond joining
//! the context, the problem and the question into the prompt's question text
//! with one blank line between them, and it fills in one missing part only: a
//! need raised with no options is stored with [`DEFAULT_NEED_OPTIONS`], since
//! the person needs real choices and koto checks an answer against the
//! stored options.
//!
//! The stored form is fixed: keys in the order below, compact JSON, no
//! insignificant whitespace. Restore compares bytes, so a change to the order,
//! a key's name or the separator is a format change that breaks every stored
//! question.

use regex::Regex;
use serde_json::{Map, Value};
use sha2::{Digest, Sha256};
use std::sync::OnceLock;

/// The most bytes a question's stored content may hold (koto's own cap).
pub const MAX_STORED: usize = 16 * 1024;
/// The most bytes a question's subject label may hold (koto's own cap).
pub const MAX_LABEL: usize = 128;
/// The most bytes of the composed question text (context, problem and
/// question) the prompt is given. shirabe's bound and an estimate: the length
/// the question tool accepts has not been measured, and this moves to the
/// measured figure once it is. See references/decision-presentation.md.
pub const MAX_QUESTION_TEXT: usize = 8 * 1024;
/// The most bytes an option label may hold. shirabe's bound.
pub const MAX_OPTION_LABEL: usize = 64;
/// The most bytes an option's description may hold. shirabe's bound; a
/// longer reason is shortened at render, unless the question is standing.
pub const MAX_DESCRIPTION: usize = 1024;
/// The most bytes an option's rule text may hold: a standing rule row's What
/// holds 400 bytes, and the row's What must equal the rule.
pub const MAX_RULE: usize = 400;
/// The fewest and most options a decision question offers.
pub const MIN_OPTIONS: usize = 2;
pub const MAX_OPTIONS: usize = 4;

/// The separator between the context, the problem and the question in the
/// composed question text: one blank line.
pub const PARAGRAPH: &str = "\n\n";

/// The kinds a need may name. A decision question has no `need` key.
pub const NEED_KINDS: [&str; 2] = ["credential", "reserved-step"];

/// The keys a caller's content may hold.
const INPUT_KEYS: [&str; 11] = [
    "context",
    "problem",
    "question",
    "standing",
    "options",
    "need",
    "needed",
    "ground",
    "waiting",
    "label",
    "depends_on",
];

/// One option of a decision question. The first is the recommendation.
#[derive(Debug, Clone, PartialEq)]
pub struct Opt {
    pub label: String,
    pub reason: String,
    /// The standing rule this option sets when the owner chooses it, on a
    /// marked option only. An option without one sets no rule.
    pub rule: Option<String>,
    pub standing: bool,
}

/// What the question asks for: a choice among options, or a need.
///
/// A need carries options too: the ways the person can answer it, each
/// saying what happens next, the first the raiser's recommendation. A need
/// stored before needs carried options has none (`options` empty): it reads
/// back unchanged, but koto has no stored options to check an answer to it
/// against, so it is never put to the person ([`NEED_WITHOUT_OPTIONS`]).
/// The raiser withdraws it and raises it again.
#[derive(Debug, Clone, PartialEq)]
pub enum Body {
    Options(Vec<Opt>),
    Need {
        kind: String,
        needed: String,
        options: Vec<Opt>,
    },
}

/// The options a need raised with none is stored with, in order: label, then
/// what happens next. The first is the recommendation. The question tool adds
/// its own free-text answer beside them.
pub const DEFAULT_NEED_OPTIONS: [(&str, &str); 3] = [
    (
        "Done",
        "I did it, or supplied it, outside this prompt; the work that waits on it goes on.",
    ),
    (
        "Can't do it",
        "It will not be done; the work that waits on it stops or goes on without it.",
    ),
    (
        "Do it another way",
        "Say how in a free-text answer; the work that waits on it follows that instead.",
    ),
];

/// What a need stored before needs carried options says in place of a
/// prompt: koto would refuse any answer to it, so it is not put to the person.
pub const NEED_WITHOUT_OPTIONS: &str =
    "raised before needs carried options; the raiser must raise it again";

/// [`DEFAULT_NEED_OPTIONS`] as options.
pub fn default_need_options() -> Vec<Opt> {
    DEFAULT_NEED_OPTIONS
        .iter()
        .map(|(label, reason)| Opt {
            label: label.to_string(),
            reason: reason.to_string(),
            rule: None,
            standing: false,
        })
        .collect()
}

/// A question's content, validated.
#[derive(Debug, Clone, PartialEq)]
pub struct Content {
    pub context: String,
    pub problem: String,
    /// The question itself, as the caller wrote it (stored as `ask`).
    pub ask: String,
    /// The question carries the standing mark as a whole.
    pub standing: bool,
    pub body: Body,
    pub ground: String,
    pub waiting: Vec<String>,
    pub label: String,
    pub depends_on: Option<String>,
}

/// A refusal of the content: the part that fails and why.
#[derive(Debug, Clone, PartialEq)]
pub struct Refusal {
    pub field: String,
    pub message: String,
}

fn refuse(field: &str, message: impl Into<String>) -> Refusal {
    Refusal {
        field: field.to_string(),
        message: message.into(),
    }
}

/// The phrase that opens the description and text of anything carrying the
/// standing mark, on a question none of whose options carries a rule text.
pub const STANDING_PHRASE: &str = "This answer sets a standing rule. ";
/// The phrase that opens a marked option's description when another option
/// of its question carries a rule text and this one carries none.
pub const NO_RULE_PHRASE: &str = "This answer sets no standing rule. ";
/// The phrase that opens the first option's description.
pub const RECOMMENDED_PHRASE: &str = "Recommended. ";

/// The secret shapes, one ERE per line (scripts/lib/secret-shapes.ere). The
/// public-content check keeps the same list, and
/// scripts/secret-shapes-consistency_test.sh holds the two equal.
const SECRET_SHAPES: &str = include_str!("../../../../scripts/lib/secret-shapes.ere");

fn secret_patterns() -> &'static [Regex] {
    static PATTERNS: OnceLock<Vec<Regex>> = OnceLock::new();
    PATTERNS.get_or_init(|| {
        SECRET_SHAPES
            .lines()
            .map(str::trim_end)
            .filter(|l| !l.is_empty() && !l.starts_with('#'))
            .map(|l| Regex::new(l).expect("secret-shapes.ere holds a pattern Rust can't compile"))
            .collect()
    })
}

/// Whether `s` holds text shaped like a secret. The match itself is never
/// returned, so a caller can refuse the value without printing it.
pub fn holds_secret(s: &str) -> bool {
    secret_patterns().iter().any(|re| re.is_match(s))
}

/// The number of secret shapes the binary holds.
#[cfg(test)]
pub fn secret_shape_count() -> usize {
    secret_patterns().len()
}

/// A question identity: the raiser's session id, then `/`, then koto's
/// twelve-digit decision id. The coordinator's scripts match the same
/// pattern.
fn identity_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^[A-Za-z0-9][A-Za-z0-9._-]*/[0-9]{12}$").unwrap())
}

/// Whether `s` has the shape of a question identity,
/// `<raiser session id>/<decision id>`.
pub fn is_identity(s: &str) -> bool {
    identity_re().is_match(s)
}

fn has_control(s: &str) -> bool {
    s.chars().any(char::is_control)
}

fn text_field(obj: &Map<String, Value>, key: &str, path: &str) -> Result<String, Refusal> {
    match obj.get(key) {
        None => Err(refuse(path, format!("`{path}` is missing"))),
        Some(Value::String(s)) if s.trim().is_empty() => {
            Err(refuse(path, format!("`{path}` is empty")))
        }
        Some(Value::String(s)) => Ok(s.clone()),
        Some(_) => Err(refuse(path, format!("`{path}` must be a string"))),
    }
}

fn plain_text(obj: &Map<String, Value>, key: &str, path: &str) -> Result<String, Refusal> {
    let s = text_field(obj, key, path)?;
    if has_control(&s) {
        return Err(refuse(
            path,
            format!("`{path}` holds a control character (a line break, a tab or another); the prompt shows it as one paragraph"),
        ));
    }
    Ok(s)
}

fn standing_mark(obj: &Map<String, Value>, path: &str) -> Result<bool, Refusal> {
    match obj.get("standing") {
        None => Ok(false),
        Some(Value::Bool(true)) => Ok(true),
        Some(_) => Err(refuse(
            path,
            format!("`{path}` is the standing mark: give it as true, or leave it out"),
        )),
    }
}

/// Parse and validate a caller's content. Every required part must be
/// there; the one part filled in is a need's options, which a need raised
/// with none takes from [`DEFAULT_NEED_OPTIONS`].
pub fn parse_input(bytes: &[u8]) -> Result<Content, Refusal> {
    parse(bytes, true)
}

/// [`parse_input`], with `fill` saying whether a need with no options takes
/// the default ones. A stored need is read without filling, so a need stored
/// before needs carried options reads back as the bytes it was stored as.
fn parse(bytes: &[u8], fill: bool) -> Result<Content, Refusal> {
    let value: Value = serde_json::from_slice(bytes)
        .map_err(|e| refuse("content", format!("the content is not JSON: {e}")))?;
    let obj = value
        .as_object()
        .ok_or_else(|| refuse("content", "the content must be one JSON object"))?;
    // The secret scan runs before anything that names a key or a value, so a
    // refusal never prints text the scan would flag.
    scan_secrets(&value)?;
    for key in obj.keys() {
        if !INPUT_KEYS.contains(&key.as_str()) {
            return Err(refuse(
                key,
                format!("`{key}` is not a key question content takes"),
            ));
        }
    }

    let context = plain_text(obj, "context", "context")?;
    let problem = plain_text(obj, "problem", "problem")?;
    let ask = plain_text(obj, "question", "question")?;
    let standing = standing_mark(obj, "standing")?;
    let ground = text_field(obj, "ground", "ground")?;
    let label = text_field(obj, "label", "label")?;
    if label.len() > MAX_LABEL {
        return Err(refuse(
            "label",
            format!(
                "`label` is {} bytes; the label bound is {MAX_LABEL} bytes",
                label.len()
            ),
        ));
    }
    if has_control(&label) {
        return Err(refuse("label", "`label` holds a control character"));
    }

    let waiting = match obj.get("waiting") {
        None => return Err(refuse("waiting", "`waiting` is missing (give [] for none)")),
        Some(Value::Array(items)) => {
            let mut out = Vec::with_capacity(items.len());
            for (i, item) in items.iter().enumerate() {
                match item {
                    Value::String(s) if !s.trim().is_empty() && !has_control(s) => {
                        out.push(s.clone())
                    }
                    _ => {
                        return Err(refuse(
                            "waiting",
                            format!("`waiting[{i}]` must be a work item identifier: a non-empty string with no control character"),
                        ))
                    }
                }
            }
            out
        }
        Some(_) => {
            return Err(refuse(
                "waiting",
                "`waiting` must be a list of work item identifiers",
            ))
        }
    };

    let depends_on = match obj.get("depends_on") {
        None => None,
        Some(Value::String(s)) if is_identity(s) => Some(s.clone()),
        Some(_) => {
            return Err(refuse(
                "depends_on",
                "`depends_on` must be a question identity, <raiser session id>/<decision id>",
            ))
        }
    };

    let has_options = obj.contains_key("options");
    let has_needed = obj.contains_key("needed") || obj.contains_key("need");
    let body = match (has_options, has_needed) {
        (false, false) => {
            return Err(refuse(
                "options",
                "`options` is missing (a need gives `need` and `needed` instead)",
            ))
        }
        (true, false) => Body::Options(parse_options(obj.get("options").unwrap(), standing)?),
        (has_options, true) => {
            let kind = text_field(obj, "need", "need")?;
            if !NEED_KINDS.contains(&kind.as_str()) {
                return Err(refuse(
                    "need",
                    format!("`need` must be one of {}", NEED_KINDS.join(", ")),
                ));
            }
            if standing {
                return Err(refuse("standing", "a need takes no standing mark"));
            }
            let needed = text_field(obj, "needed", "needed")?;
            let options = if has_options {
                let opts = parse_options(obj.get("options").unwrap(), false)?;
                for (i, o) in opts.iter().enumerate() {
                    if o.standing || o.rule.is_some() {
                        return Err(refuse(
                            &format!("options[{i}]"),
                            format!("`options[{i}]` of a need takes a label and a reason only: a need sets no standing rule"),
                        ));
                    }
                }
                opts
            } else if fill {
                default_need_options()
            } else {
                Vec::new()
            };
            Body::Need {
                kind,
                needed,
                options,
            }
        }
    };

    let content = Content {
        context,
        problem,
        ask,
        standing,
        body,
        ground,
        waiting,
        label,
        depends_on,
    };
    check_prompt_limits(&content)?;
    let stored = content.stored();
    if stored.len() > MAX_STORED {
        return Err(refuse(
            "content",
            format!(
                "the stored content is {} bytes; the bound is 16 KiB ({MAX_STORED} bytes)",
                stored.len()
            ),
        ));
    }
    Ok(content)
}

fn parse_options(v: &Value, question_marked: bool) -> Result<Vec<Opt>, Refusal> {
    let items = v
        .as_array()
        .ok_or_else(|| refuse("options", "`options` must be a list"))?;
    if items.len() < MIN_OPTIONS {
        return Err(refuse(
            "options",
            format!(
                "`options` holds {}; a question needs the recommendation and at least one alternative ({MIN_OPTIONS} to {MAX_OPTIONS})",
                items.len()
            ),
        ));
    }
    if items.len() > MAX_OPTIONS {
        return Err(refuse(
            "options",
            format!(
                "`options` holds {}; the prompt shows at most {MAX_OPTIONS}",
                items.len()
            ),
        ));
    }
    let mut out = Vec::with_capacity(items.len());
    for (i, item) in items.iter().enumerate() {
        let path = format!("options[{i}]");
        let o = item
            .as_object()
            .ok_or_else(|| refuse(&path, format!("`{path}` must be an object")))?;
        for key in o.keys() {
            if !["label", "reason", "rule", "standing"].contains(&key.as_str()) {
                return Err(refuse(
                    &format!("{path}.{key}"),
                    format!("`{path}.{key}` is not a key an option takes"),
                ));
            }
        }
        let label = plain_text(o, "label", &format!("{path}.label"))?;
        let reason = text_field(o, "reason", &format!("{path}.reason"))?;
        let standing = standing_mark(o, &format!("{path}.standing"))?;
        let rule = match o.get("rule") {
            None => None,
            Some(_) => {
                let rule_path = format!("{path}.rule");
                if !(question_marked || standing) {
                    return Err(refuse(
                        &rule_path,
                        format!("`{rule_path}` is the rule a standing answer sets: mark the question or this option standing, or leave it out"),
                    ));
                }
                let r = plain_text(o, "rule", &rule_path)?;
                if r.len() > MAX_RULE {
                    return Err(refuse(
                        &rule_path,
                        format!(
                            "`{rule_path}` is {} bytes; a rule row's What holds {MAX_RULE} bytes",
                            r.len()
                        ),
                    ));
                }
                Some(r)
            }
        };
        out.push(Opt {
            label,
            reason,
            rule,
            standing,
        });
    }
    for (i, a) in out.iter().enumerate() {
        if out[..i].iter().any(|b| b.label == a.label) {
            return Err(refuse(
                &format!("options[{i}].label"),
                format!("`options[{i}].label` repeats an earlier option's label"),
            ));
        }
    }
    Ok(out)
}

fn scan_secrets(v: &Value) -> Result<(), Refusal> {
    let mut found = false;
    walk_strings(v, &mut |s| {
        if !found && secret_patterns().iter().any(|re| re.is_match(s)) {
            found = true;
        }
    });
    if found {
        // The matched text is never printed.
        return Err(refuse(
            "content",
            "the content holds text shaped like a secret (a token, a key or a private key block); remove it",
        ));
    }
    Ok(())
}

fn walk_strings(v: &Value, f: &mut impl FnMut(&str)) {
    match v {
        Value::String(s) => f(s),
        Value::Array(items) => items.iter().for_each(|i| walk_strings(i, f)),
        Value::Object(o) => o.iter().for_each(|(k, i)| {
            f(k);
            walk_strings(i, f)
        }),
        _ => {}
    }
}

/// The prompt's limits, checked at raise so `render` never alters a field koto
/// compares, and a standing question never needs shortening.
fn check_prompt_limits(c: &Content) -> Result<(), Refusal> {
    let q = c.question_text();
    if q.len() > MAX_QUESTION_TEXT {
        return Err(refuse(
            "question",
            format!(
                "the composed question (context, problem and question) is {} bytes; the prompt's question text bound is {MAX_QUESTION_TEXT} bytes",
                q.len()
            ),
        ));
    }
    let opts = match &c.body {
        Body::Options(o) => o.as_slice(),
        Body::Need { options, .. } => options.as_slice(),
    };
    for (i, o) in opts.iter().enumerate() {
        if o.label.len() > MAX_OPTION_LABEL {
            return Err(refuse(
                &format!("options[{i}].label"),
                format!(
                    "`options[{i}].label` is {} bytes; the prompt's label bound is {MAX_OPTION_LABEL} bytes",
                    o.label.len()
                ),
            ));
        }
        let marked = c.standing || o.standing;
        if marked {
            let full = full_description(o, i == 0, marked, c.ruled());
            if full.len() > MAX_DESCRIPTION {
                let mark = if c.standing {
                    "standing".to_string()
                } else {
                    format!("options[{i}].standing")
                };
                return Err(refuse(
                    &mark,
                    format!(
                        "the standing mark (`{mark}`) needs `options[{i}].reason` shown unshortened, and its description would be {} bytes; the prompt's description bound is {MAX_DESCRIPTION} bytes",
                        full.len()
                    ),
                ));
            }
        }
    }
    Ok(())
}

/// Remove control characters from a display field.
pub fn display(s: &str) -> String {
    s.chars().filter(|c| !c.is_control()).collect()
}

/// The phrase a marked option opens with: the rule it sets, quoted, when it
/// carries one; `NO_RULE_PHRASE` when another option of its question
/// (`ruled`) carries one and it doesn't; `STANDING_PHRASE` on a question no
/// option of which carries a rule. An unmarked option opens with none.
pub fn standing_phrase(o: &Opt, marked: bool, ruled: bool) -> String {
    if !marked {
        return String::new();
    }
    match &o.rule {
        Some(r) => format!("This answer sets the standing rule \"{}\". ", display(r)),
        None if ruled => NO_RULE_PHRASE.to_string(),
        None => STANDING_PHRASE.to_string(),
    }
}

/// An option's description before any shortening.
pub fn full_description(o: &Opt, first: bool, marked: bool, ruled: bool) -> String {
    let mut d = standing_phrase(o, marked, ruled);
    if first {
        d.push_str(RECOMMENDED_PHRASE);
    }
    d.push_str(&display(&o.reason));
    d
}

impl Content {
    /// The prompt's question text: the context, the problem and the question
    /// as three paragraphs.
    pub fn question_text(&self) -> String {
        [self.context.as_str(), &self.problem, &self.ask].join(PARAGRAPH)
    }

    /// The `need` koto records: `decision` for a question with options.
    pub fn need(&self) -> &str {
        match &self.body {
            Body::Options(_) => "decision",
            Body::Need { kind, .. } => kind,
        }
    }

    /// The options the prompt offers: a decision question's own, or a
    /// need's own. A need stored before needs carried options has none and
    /// offers nothing ([`Content::need_without_options`]).
    pub fn prompt_options(&self) -> Vec<Opt> {
        match &self.body {
            Body::Options(o) => o.clone(),
            Body::Need { options, .. } => options.clone(),
        }
    }

    /// Whether this is a need stored before needs carried options: koto has
    /// no options stored with it to check an answer against, so it refuses
    /// every answer, and the need is not put to the person.
    pub fn need_without_options(&self) -> bool {
        matches!(&self.body, Body::Need { options, .. } if options.is_empty())
    }

    /// Whether anything in the question carries the standing mark.
    pub fn any_standing(&self) -> bool {
        self.standing || matches!(&self.body, Body::Options(o) if o.iter().any(|o| o.standing))
    }

    /// Whether any option carries a rule text.
    pub fn ruled(&self) -> bool {
        matches!(&self.body, Body::Options(o) if o.iter().any(|o| o.rule.is_some()))
    }

    /// The stored bytes: keys in the fixed order, compact JSON.
    pub fn stored(&self) -> Vec<u8> {
        fn s(v: &str) -> String {
            serde_json::to_string(v).expect("a string serializes")
        }
        let mut out = String::new();
        out.push('{');
        out.push_str(&format!("\"context\":{}", s(&self.context)));
        out.push_str(&format!(",\"problem\":{}", s(&self.problem)));
        out.push_str(&format!(",\"ask\":{}", s(&self.ask)));
        out.push_str(&format!(",\"question\":{}", s(&self.question_text())));
        if self.standing {
            out.push_str(",\"standing\":true");
        }
        match &self.body {
            Body::Options(opts) => {
                out.push_str(",\"options\":[");
                for (i, o) in opts.iter().enumerate() {
                    if i > 0 {
                        out.push(',');
                    }
                    out.push_str(&format!(
                        "{{\"label\":{},\"reason\":{}",
                        s(&o.label),
                        s(&o.reason)
                    ));
                    if let Some(r) = &o.rule {
                        out.push_str(&format!(",\"rule\":{}", s(r)));
                    }
                    if o.standing {
                        out.push_str(",\"standing\":true");
                    }
                    out.push('}');
                }
                out.push(']');
            }
            Body::Need {
                kind,
                needed,
                options,
            } => {
                out.push_str(&format!(",\"need\":{},\"needed\":{}", s(kind), s(needed)));
                // A need stored before needs carried options has none, and
                // its stored form keeps no `options` key.
                if !options.is_empty() {
                    out.push_str(",\"options\":[");
                    for (i, o) in options.iter().enumerate() {
                        if i > 0 {
                            out.push(',');
                        }
                        out.push_str(&format!(
                            "{{\"label\":{},\"reason\":{}}}",
                            s(&o.label),
                            s(&o.reason)
                        ));
                    }
                    out.push(']');
                }
            }
        }
        out.push_str(&format!(",\"ground\":{}", s(&self.ground)));
        out.push_str(",\"waiting\":[");
        out.push_str(
            &self
                .waiting
                .iter()
                .map(|w| s(w))
                .collect::<Vec<_>>()
                .join(","),
        );
        out.push(']');
        out.push_str(&format!(",\"label\":{}", s(&self.label)));
        if let Some(d) = &self.depends_on {
            out.push_str(&format!(",\"depends_on\":{}", s(d)));
        }
        out.push('}');
        out.into_bytes()
    }

    /// Read stored bytes back. The bytes must be exactly the stored form of
    /// what they hold, so a hand-edited copy reads as unusable.
    pub fn from_stored(bytes: &[u8]) -> Result<Content, Refusal> {
        let value: Value = serde_json::from_slice(bytes)
            .map_err(|e| refuse("content", format!("the stored content is not JSON: {e}")))?;
        let mut obj = value
            .as_object()
            .cloned()
            .ok_or_else(|| refuse("content", "the stored content is not an object"))?;
        let composed = match obj.remove("question") {
            Some(Value::String(q)) => q,
            _ => {
                return Err(refuse(
                    "question",
                    "the stored content has no question text",
                ))
            }
        };
        let ask = obj.remove("ask");
        if let Some(a) = ask {
            obj.insert("question".into(), a);
        }
        let input = serde_json::to_vec(&Value::Object(obj)).expect("an object serializes");
        let content = parse(&input, false)?;
        if content.question_text() != composed || content.stored() != bytes {
            return Err(refuse(
                "content",
                "the stored content is not in the stored form shirabe writes",
            ));
        }
        Ok(content)
    }
}

/// `sha256:<hex>` of the bytes, the form koto's `packet` subject takes.
pub fn packet(bytes: &[u8]) -> String {
    let digest = Sha256::digest(bytes);
    let mut hex = String::with_capacity(71);
    hex.push_str("sha256:");
    for b in digest {
        hex.push_str(&format!("{b:02x}"));
    }
    hex
}

#[cfg(test)]
mod tests {
    use super::*;

    fn good() -> Value {
        serde_json::json!({
            "context": "The cache sits in front of the build store.",
            "problem": "Two stores fit and neither is clearly better.",
            "question": "Which store should the cache use?",
            "options": [
                {"label": "SQLite", "reason": "One file, no server."},
                {"label": "Postgres", "reason": "Already run for the API."}
            ],
            "ground": "The choice changes the deployment.",
            "waiting": ["issue-12"],
            "label": "cache store"
        })
    }

    #[test]
    fn secret_shapes_compile() {
        assert!(secret_shape_count() >= 6);
    }

    #[test]
    fn stored_form_round_trips() {
        let c = parse_input(good().to_string().as_bytes()).unwrap();
        let bytes = c.stored();
        assert_eq!(Content::from_stored(&bytes).unwrap(), c);
    }

    fn need() -> Value {
        let mut v = good();
        let o = v.as_object_mut().unwrap();
        o.remove("options");
        o.insert("need".into(), serde_json::json!("reserved-step"));
        o.insert(
            "needed".into(),
            serde_json::json!("A sudo install on the host."),
        );
        v
    }

    #[test]
    fn a_need_with_no_options_takes_the_default_ones() {
        let c = parse_input(need().to_string().as_bytes()).unwrap();
        let labels: Vec<String> = c.prompt_options().into_iter().map(|o| o.label).collect();
        assert_eq!(labels, ["Done", "Can't do it", "Do it another way"]);
        let bytes = c.stored();
        assert_eq!(Content::from_stored(&bytes).unwrap(), c);
        let v: Value = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(v["options"][0]["label"], "Done");
    }

    #[test]
    fn a_need_keeps_the_raisers_options() {
        let mut v = need();
        v["options"] = good()["options"].clone();
        let c = parse_input(v.to_string().as_bytes()).unwrap();
        let labels: Vec<String> = c.prompt_options().into_iter().map(|o| o.label).collect();
        assert_eq!(labels, ["SQLite", "Postgres"]);
        assert_eq!(Content::from_stored(&c.stored()).unwrap(), c);
    }

    #[test]
    fn a_need_stored_before_needs_carried_options_reads_back_unchanged() {
        // The stored form shirabe wrote for a need before needs carried
        // options: no `options` key.
        let n = need();
        let legacy = format!(
            "{{\"context\":{},\"problem\":{},\"ask\":{},\"question\":{},\"need\":\"reserved-step\",\"needed\":{},\"ground\":{},\"waiting\":[\"issue-12\"],\"label\":{}}}",
            n["context"],
            n["problem"],
            n["question"],
            serde_json::to_string(&format!(
                "{}\n\n{}\n\n{}",
                n["context"].as_str().unwrap(),
                n["problem"].as_str().unwrap(),
                n["question"].as_str().unwrap()
            ))
            .unwrap(),
            n["needed"],
            n["ground"],
            n["label"],
        );
        let c = Content::from_stored(legacy.as_bytes()).unwrap();
        assert!(matches!(&c.body, Body::Need { options, .. } if options.is_empty()));
        assert_eq!(c.stored(), legacy.as_bytes());
        // It offers no options, and reads as a need koto would refuse an
        // answer to.
        assert!(c.prompt_options().is_empty());
        assert!(c.need_without_options());
    }

    #[test]
    fn a_reordered_stored_copy_is_refused() {
        let c = parse_input(good().to_string().as_bytes()).unwrap();
        let v: Value = serde_json::from_slice(&c.stored()).unwrap();
        let pretty = serde_json::to_vec_pretty(&v).unwrap();
        assert!(Content::from_stored(&pretty).is_err());
    }
}
