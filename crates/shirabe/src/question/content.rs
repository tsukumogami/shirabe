//! A question's content: what the raising session supplies, the checks
//! `raise` makes on it, and the one stored form koto hashes and keeps.
//!
//! Every field is the caller's, and nothing missing is filled in. The command
//! composes two things: it joins the context, the problem and the question
//! into the prompt's question text with one blank line between them, and an
//! option's reason and `next` into the stored reason ([`NEXT_LEAD`]).
//!
//! The stored form is fixed: keys in the order below, compact JSON, no
//! insignificant whitespace. Restore compares bytes, so a change to the order,
//! a key's name or the separator is a format change that breaks every stored
//! question. A key added later is optional and written after every key here,
//! so a question stored without it keeps its bytes; this version passes over
//! such a key when it doesn't know it ([`MUST_KNOW`] says when it can't).

use super::words::{self, Found};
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
/// The most bytes `command` may hold. shirabe's bound.
pub const MAX_COMMAND: usize = 1024;
/// The most bytes an option's rule text may hold: a standing rule row's What
/// holds 400 bytes, and the row's What must equal the rule.
pub const MAX_RULE: usize = 400;
/// The fewest and most options a decision question offers.
pub const MIN_OPTIONS: usize = 2;
pub const MAX_OPTIONS: usize = 4;

/// The fewest words the context and the problem of a caller's content hold.
pub const MIN_PART_WORDS: usize = 10;
/// The fewest words an option's reason in a caller's content holds.
pub const MIN_REASON_WORDS: usize = 5;

/// What stands between an option's reason and what happens next in the stored
/// reason. The stored reason is the caller's reason, one space, a line break,
/// this, and the caller's `next`, which is one line and ends it. `next` has no
/// stored key of its own, so a shirabe from before it reads the question as it
/// reads any other, and shows both parts in the option's description.
pub const NEXT_LEAD: &str = "What happens next: ";

/// A complete option, printed with every refusal of one, to copy and fill in.
pub const EXAMPLE_OPTION: &str = r#"{"label": "SQLite", "reason": "One file on disk, no server to run.", "next": "I set it up today and move the cache to it."}"#;

/// The separator between the context, the problem and the question in the
/// composed question text: one blank line.
pub const PARAGRAPH: &str = "\n\n";

/// The kinds a need may name. A decision question has no `need` key.
pub const NEED_KINDS: [&str; 2] = ["credential", "reserved-step"];

/// The keys a caller's content may hold.
const INPUT_KEYS: [&str; 12] = [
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
    "command",
];

/// The keys that say what a question asks for, in the stored order. Stored
/// content may hold any of them; a caller's content may hold none yet, so
/// `raise` refuses each as a key it doesn't take.
const DECLARED_KEYS: [&str; 4] = ["asks", "matter", "checks", "unit"];

/// What opens the name of a stored key a reader has to understand before it
/// presents the question, such as one that changes what an answer does. A
/// version that doesn't know such a key doesn't present the question (`render`
/// and `pending` refuse it); `answer` doesn't check it yet, so the prefix alone
/// doesn't stop an answer. Any other top-level key a version doesn't know it
/// passes over, and says so ([`Content::unknown_keys`]).
/// A key added later is written after every key here, and takes this prefix
/// when an older reader would mislead the person by leaving it out.
pub const MUST_KNOW: &str = "must_";

/// What a question may say it asks for (`asks`).
pub const ASKS: [&str; 7] = [
    "review",
    "merge",
    "close",
    "leave-open",
    "order",
    "assign",
    "none",
];

/// The kinds of matter a question may name (`matter.kind`).
pub const MATTER_KINDS: [&str; 6] = [
    "credential",
    "denied-step",
    "earlier-answer",
    "outward-facing",
    "outside-lane",
    "own-review",
];

/// Whether the raiser read the checks of what it asks about (`checks`).
pub const CHECKS: [&str; 2] = ["read", "not-read"];

/// Why a question is one its addressee has to answer: the kind, what makes
/// it so, and the refusal quoted when a step was refused.
#[derive(Debug, Clone, PartialEq)]
pub struct Matter {
    pub kind: String,
    pub states: String,
    pub refusal: Option<String>,
}

/// One option of a decision question. The first is the recommendation.
#[derive(Debug, Clone, PartialEq)]
pub struct Opt {
    pub label: String,
    /// The reason as stored: with what happens next at its end when the
    /// option has it ([`Opt::parts`]).
    pub reason: String,
    /// The standing rule this option sets when the owner chooses it, on a
    /// marked option only. An option without one sets no rule.
    pub rule: Option<String>,
    pub standing: bool,
}

impl Opt {
    /// The reason alone, and what happens next when the option says it: the
    /// stored reason split at a line break followed by [`NEXT_LEAD`], without
    /// the one space before that break.
    pub fn parts(&self) -> (&str, Option<&str>) {
        let at = self.reason.match_indices('\n').find_map(|(i, _)| {
            self.reason[i + 1..]
                .strip_prefix(NEXT_LEAD)
                .map(|next| (i, next))
        });
        match at {
            Some((i, next)) => {
                let reason = &self.reason[..i];
                (reason.strip_suffix(' ').unwrap_or(reason), Some(next))
            }
            None => (&self.reason, None),
        }
    }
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

/// What a need stored before needs carried options says in place of a
/// prompt: koto would refuse any answer to it, so it is not put to the person.
pub const NEED_WITHOUT_OPTIONS: &str =
    "raised before needs carried options; the raiser must raise it again";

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
    /// What the question asks for, one of [`ASKS`].
    pub asks: Option<String>,
    pub matter: Option<Matter>,
    /// One of [`CHECKS`].
    pub checks: Option<String>,
    /// The topic of the unit of work the question is about.
    pub unit: Option<String>,
    /// The command the ask is about, for the person to read or copy. Nothing
    /// runs it.
    pub command: Option<String>,
    /// The stored keys this version doesn't know, in the order the JSON
    /// parser gives them. Always empty for a caller's content, which may hold
    /// none.
    pub unknown_keys: Vec<String>,
    /// The stored bytes of those keys, from the comma before the first, so
    /// the stored form reads back byte for byte.
    unknown: String,
}

/// A refusal of the content: the part that fails and why.
#[derive(Debug, Clone, PartialEq)]
pub struct Refusal {
    pub field: String,
    pub message: String,
    /// The stored content holds a key only a newer shirabe knows, one it
    /// can't present the question without.
    pub needs_newer: bool,
    /// The words a person can't look up, when that is why it is refused.
    pub words: Vec<Found>,
}

fn refuse(field: &str, message: impl Into<String>) -> Refusal {
    Refusal {
        field: field.to_string(),
        message: message.into(),
        needs_newer: false,
        words: Vec::new(),
    }
}

/// [`refuse`], for a part of an option: the message ends with a complete
/// option to copy.
fn refuse_option(field: &str, message: impl Into<String>) -> Refusal {
    with_example(refuse(field, message))
}

/// `r`, ending with a complete option to copy. A refusal that has one already
/// stays as it is.
fn with_example(mut r: Refusal) -> Refusal {
    if !r.message.contains(EXAMPLE_OPTION) {
        r.message = format!("{}. A complete option: {EXAMPLE_OPTION}", r.message);
    }
    r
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

/// The shape of a unit's topic, the name a coordinator's record gives the
/// unit: `RE_TOPIC` in skills/coordinate/scripts/state-common.sh. A test here
/// holds the two together.
const TOPIC: &str = r"^[A-Za-z0-9][A-Za-z0-9._-]*$";

fn is_topic(s: &str) -> bool {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(TOPIC).unwrap()).is_match(s)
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

/// The text at `key`, which must be one of `values`.
fn listed(
    obj: &Map<String, Value>,
    key: &str,
    path: &str,
    values: &[&str],
) -> Result<String, Refusal> {
    let s = text_field(obj, key, path)?;
    if !values.contains(&s.as_str()) {
        return Err(refuse(
            path,
            format!("`{path}` must be one of {}", values.join(", ")),
        ));
    }
    Ok(s)
}

fn parse_matter(v: &Value) -> Result<Matter, Refusal> {
    let obj = v
        .as_object()
        .ok_or_else(|| refuse("matter", "`matter` must be an object"))?;
    if let Some(key) = obj
        .keys()
        .find(|k| !["kind", "states", "refusal"].contains(&k.as_str()))
    {
        return Err(refuse(
            "matter",
            format!("`{key}` is not a key `matter` takes"),
        ));
    }
    Ok(Matter {
        kind: listed(obj, "kind", "matter.kind", &MATTER_KINDS)?,
        states: text_field(obj, "states", "matter.states")?,
        refusal: obj
            .contains_key("refusal")
            .then(|| text_field(obj, "refusal", "matter.refusal"))
            .transpose()?,
    })
}

/// Whose content is being parsed.
#[derive(Clone, Copy, PartialEq)]
enum Source {
    /// A caller's, given to `raise`: an option may give `next`, the parts
    /// have to say enough to be answered ([`check_parts`]), and the keys of
    /// [`DECLARED_KEYS`] are refused.
    Input,
    /// A caller's, a need as plugin 0.84.0 and older sends it
    /// ([`sent_by_an_older_plugin`]): how many words a part has isn't asked.
    OldNeed,
    /// A caller's again, holding the parts of a stored question as they were
    /// read back ([`parse_carried`]): the reasons are the stored ones, and
    /// what [`check_parts`] asks for isn't asked.
    Carried,
    /// A stored copy: nothing is filled in, so a need stored before needs
    /// carried options reads back as the bytes it was stored as.
    Stored,
}

/// Parse and validate a caller's content. Every required part must be there,
/// and nothing is filled in. An option with no `next` is accepted here, since
/// only the caller knows whom the question goes to: one for a person is
/// checked with [`Content::require_next`].
pub fn parse_input(bytes: &[u8]) -> Result<Content, Refusal> {
    parse(bytes, Source::Input)
}

/// What `raise` was given, and whether it may lack a `next` for a person.
pub struct Given {
    pub content: Content,
    /// It is a stored question carried over, or an older plugin's need or
    /// question about an unconfirmed result: an option without a `next` is
    /// named and not refused.
    pub let_off: bool,
}

/// [`parse_input`] for `raise`, which also takes the need an older plugin
/// sends ([`sent_by_an_older_plugin`]) and the fixed texts of released
/// scripts ([`words::released`]).
///
/// Most older needs are both, but each lets something of its own through. An
/// older plugin's need, known by its shape, may have parts of fewer words than
/// asked for and options without a `next`; its words are still checked. A
/// released text, known word for word, skips the word check, and may lack
/// `next` when its script never gave one; its parts are still counted.
pub fn parse_raised(bytes: &[u8]) -> Result<Given, Refusal> {
    let value = serde_json::from_slice(bytes).unwrap_or(Value::Null);
    let old = sent_by_an_older_plugin(&value);
    let source = if old { Source::OldNeed } else { Source::Input };
    let content = parse(bytes, source)?;
    let released = words::released::released(&value);
    if released.is_none() {
        check_words(&content, false)?;
    }
    Ok(Given {
        content,
        let_off: old || released.is_some_and(|r| r.without_next),
    })
}

/// Parse a caller's content that carries over the question `stored`. Given in
/// the stored form, with no `next` apart from its reason, content that would
/// store what is stored, byte for byte, is taken as it is, whatever the rules
/// on a new question's parts say, and only a need stored without options gets
/// any. With one character changed it is a new question and they all apply,
/// [`check_words`] among them. The secret scan and the size limits apply either
/// way.
///
/// Content that gives a `next` apart, as the file a question was first raised
/// with may, is read as a new question's. When it would store what is stored,
/// it is held to every rule but [`check_words`].
pub fn parse_carried(bytes: &[u8], stored: &Content) -> Result<Given, Refusal> {
    match parse(bytes, Source::Carried) {
        Ok(mut content) if content.stored() == stored.stored() => {
            // koto takes no answer to a need without options, so one from
            // before needs had them gets the three every need was once given.
            if let Body::Need { options, .. } = &mut content.body {
                if options.is_empty() {
                    *options = OPTIONS_ONCE_FILLED_IN.map(once_filled_in).into();
                }
            }
            Ok(Given {
                content,
                let_off: true,
            })
        }
        _ => {
            let content = parse_input(bytes)?;
            if content.stored() != stored.stored() {
                check_words(&content, true)?;
            }
            Ok(Given {
                content,
                let_off: false,
            })
        }
    }
}

/// Refuse a question or need that holds a word the person can't look up
/// ([`words`]) in one of the parts below. These aren't read:
///
/// - `command` and `needed`: a command is what the first holds, and the second
///   is where a need gives an exact name;
/// - `label`, `ground`, `waiting` and an option's `rule`;
/// - the option label that names a stuck run's state
///   ([`words::released::state_label`]).
///
/// [`parse_input`] doesn't ask for this, since the review of a provisional
/// decision goes through it and quotes words recorded earlier. `carries` says
/// that the caller named a stored question, whose text this one doesn't match.
fn check_words(c: &Content, carries: bool) -> Result<(), Refusal> {
    let mut parts = vec![
        ("context".to_string(), c.context.as_str()),
        ("problem".to_string(), c.problem.as_str()),
        ("question".to_string(), c.ask.as_str()),
    ];
    let options = c.prompt_options();
    let labels: Vec<&str> = options.iter().map(|o| o.label.as_str()).collect();
    // The exact name is let off because plugins tell a session to put a stuck
    // run as a question with it. None of them puts one as a need, so a need's
    // labels are all read, whatever they say.
    let state = match c.body {
        Body::Options(_) => words::released::state_label(&labels),
        Body::Need { .. } => None,
    };
    for (i, o) in options.iter().enumerate() {
        let (reason, next) = o.parts();
        if state != Some(i) {
            parts.push((format!("options[{i}].label"), o.label.as_str()));
        }
        parts.push((format!("options[{i}].reason"), reason));
        if let Some(next) = next {
            parts.push((format!("options[{i}].next"), next));
        }
    }
    let found = words::check(parts);
    // A stuck run's question: the refusal names the form of the labels that is
    // taken, for one that isn't written so, and for one that is, so that nobody
    // rewords it along with the part that was refused.
    let stuck_run = state.is_some()
        || matches!(c.body, Body::Options(_))
            && options.iter().enumerate().any(|(i, o)| {
                let part = format!("options[{i}].label");
                o.label.to_lowercase().starts_with("go on to ")
                    && found
                        .iter()
                        .any(|f| f.kind == words::Kind::Code && f.part == part)
            });
    match found.first() {
        None => Ok(()),
        Some(first) => Err(Refusal {
            words: found.clone(),
            ..refuse(
                &first.part,
                words::message(&found, words::Asked { carries, stuck_run }),
            )
        }),
    }
}

/// The options shirabe once gave a need raised with none: label and reason.
const OPTIONS_ONCE_FILLED_IN: [(&str, &str); 3] = [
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

fn once_filled_in((label, reason): (&str, &str)) -> Opt {
    Opt {
        label: label.to_string(),
        reason: reason.to_string(),
        rule: None,
        standing: false,
    }
}

/// The third option of every need `need-raise.sh` of plugin 0.84.0 and older
/// sends, word for word.
const OLD_NEED_OPTION: (&str, &str) = (
    "Do it another way",
    "Say how in your own words; the coordinator follows that instead.",
);

/// Whether `v` is a need as plugin 0.84.0 and older sends it: no option gives
/// a `next`, and the third is [`OLD_NEED_OPTION`]. A session keeps the plugin
/// it started with, while the command it calls is replaced by an upgrade, and
/// a need it can't raise would never reach the owner. Never a question. This
/// can go once no running session uses plugin 0.84.0 or older.
fn sent_by_an_older_plugin(v: &Value) -> bool {
    let Some(options) = v.get("options").and_then(Value::as_array) else {
        return false;
    };
    let (label, reason) = OLD_NEED_OPTION;
    v.get("need").is_some()
        && v.get("needed").is_some()
        && options.iter().all(|o| o.get("next").is_none())
        && options.len() == 3
        && options[2] == serde_json::json!({"label": label, "reason": reason})
}

/// [`parse_input`], for content from `source`.
fn parse(bytes: &[u8], source: Source) -> Result<Content, Refusal> {
    let value: Value = serde_json::from_slice(bytes)
        .map_err(|e| refuse("content", format!("the content is not JSON: {e}")))?;
    let obj = value
        .as_object()
        .ok_or_else(|| refuse("content", "the content must be one JSON object"))?;
    // The secret scan runs before anything that names a key or a value, so a
    // refusal never prints text the scan would flag.
    scan_secrets(&value)?;
    for key in obj.keys() {
        let key = key.as_str();
        let known =
            INPUT_KEYS.contains(&key) || (source == Source::Stored && DECLARED_KEYS.contains(&key));
        if !known {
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
                "`options` is missing (a need gives `need` and `needed` beside them)",
            ))
        }
        (true, false) => Body::Options(parse_options(
            obj.get("options").unwrap(),
            standing,
            source,
        )?),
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
                let opts = parse_options(obj.get("options").unwrap(), false, source)?;
                for (i, o) in opts.iter().enumerate() {
                    if o.standing || o.rule.is_some() {
                        return Err(refuse_option(
                            &format!("options[{i}]"),
                            format!("`options[{i}]` of a need takes a label, a reason and a `next` only: a need sets no standing rule"),
                        ));
                    }
                }
                opts
            } else if source == Source::Input {
                return Err(refuse_option(
                    "options",
                    format!("`options` is missing: give the {MIN_OPTIONS} to {MAX_OPTIONS} ways the person can answer this need, the recommended one first"),
                ));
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

    // Only a stored copy gets here with any of these.
    let value_of = |key: &str, values: &[&str]| {
        obj.contains_key(key)
            .then(|| listed(obj, key, key, values))
            .transpose()
    };
    let asks = value_of("asks", &ASKS)?;
    let matter = obj.get("matter").map(parse_matter).transpose()?;
    let checks = value_of("checks", &CHECKS)?;
    let unit = match obj.get("unit") {
        None => None,
        Some(Value::String(s)) if is_topic(s) => Some(s.clone()),
        Some(_) => {
            return Err(refuse(
                "unit",
                "`unit` must be a unit's topic: a letter or digit, then letters, digits, `.`, `_` or `-`",
            ))
        }
    };

    let command = match obj.get("command") {
        None => None,
        Some(_) => {
            let c = text_field(obj, "command", "command")?;
            // A command holds printable ASCII only, so it's shown exactly as
            // it will run.
            if let Some((at, ch)) = c
                .chars()
                .enumerate()
                .find(|(_, ch)| !matches!(ch, ' '..='~'))
            {
                return Err(refuse(
                    "command",
                    format!(
                        "`command` holds U+{:04X} at character {}, and a command holds printable ASCII only, on one line; put the part that needs it, such as a file name, in a script and give the command that runs the script",
                        ch as u32,
                        at + 1
                    ),
                ));
            }
            if c.len() > MAX_COMMAND {
                return Err(refuse(
                    "command",
                    format!(
                        "`command` is {} bytes; the bound is {MAX_COMMAND} bytes",
                        c.len()
                    ),
                ));
            }
            Some(c)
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
        asks,
        matter,
        checks,
        unit,
        command,
        unknown_keys: Vec::new(),
        unknown: String::new(),
    };
    check_prompt_limits(&content)?;
    if matches!(source, Source::Input | Source::OldNeed) {
        check_parts(&content, source == Source::Input)?;
    }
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

/// An option's `next`, from a caller's content, and its reason joined into
/// the stored reason ([`NEXT_LEAD`]).
fn join_next(o: &Map<String, Value>, path: &str, reason: String) -> Result<String, Refusal> {
    let lead = NEXT_LEAD.trim_end();
    let holds_lead = |s: &str| s.to_ascii_lowercase().contains(&lead.to_ascii_lowercase());
    let reason_path = format!("{path}.reason");
    if holds_lead(&reason) {
        return Err(refuse_option(
            &reason_path,
            format!("`{reason_path}` holds \"{lead}\", which shirabe writes itself: give what happens next as `{path}.next`"),
        ));
    }
    if !o.contains_key("next") {
        return Ok(reason);
    }
    let next_path = format!("{path}.next");
    let next = text_field(o, "next", &next_path)?;
    // A line or paragraph separator breaks a line too, and isn't a control
    // character.
    if has_control(&next) || next.contains(['\u{2028}', '\u{2029}']) {
        return Err(refuse_option(
            &next_path,
            format!(
                "`{next_path}` holds a line break or another control character; it is one line"
            ),
        ));
    }
    if holds_lead(&next) {
        return Err(refuse_option(
            &next_path,
            format!("`{next_path}` holds \"{lead}\", which shirabe writes itself: give only what follows it"),
        ));
    }
    Ok(format!("{reason} \n{NEXT_LEAD}{next}"))
}

fn parse_options(v: &Value, question_marked: bool, source: Source) -> Result<Vec<Opt>, Refusal> {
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
    let mut out: Vec<Opt> = Vec::with_capacity(items.len());
    for (i, item) in items.iter().enumerate() {
        out.push(parse_option(item, i, question_marked, source).map_err(with_example)?);
    }
    for (i, a) in out.iter().enumerate() {
        if out[..i].iter().any(|b| b.label == a.label) {
            return Err(refuse_option(
                &format!("options[{i}].label"),
                format!("`options[{i}].label` repeats an earlier option's label"),
            ));
        }
    }
    Ok(out)
}

fn parse_option(
    item: &Value,
    i: usize,
    question_marked: bool,
    source: Source,
) -> Result<Opt, Refusal> {
    let path = format!("options[{i}]");
    let o = item
        .as_object()
        .ok_or_else(|| refuse(&path, format!("`{path}` must be an object")))?;
    for key in o.keys() {
        let known = ["label", "reason", "rule", "standing"].contains(&key.as_str())
            || (source == Source::Input && key == "next");
        if !known {
            return Err(refuse(
                &format!("{path}.{key}"),
                format!("`{path}.{key}` is not a key an option takes"),
            ));
        }
    }
    let label = plain_text(o, "label", &format!("{path}.label"))?;
    let mut reason = text_field(o, "reason", &format!("{path}.reason"))?;
    if matches!(source, Source::Input | Source::OldNeed) {
        reason = join_next(o, &path, reason)?;
    }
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
    Ok(Opt {
        label,
        reason,
        rule,
        standing,
    })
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
            return Err(refuse_option(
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
                let parts = if o.parts().1.is_some() {
                    format!("`options[{i}].reason` and `options[{i}].next`")
                } else {
                    format!("`options[{i}].reason`")
                };
                return Err(refuse_option(
                    &mark,
                    format!(
                        "the standing mark (`{mark}`) needs {parts} shown unshortened, and the description would be {} bytes; the prompt's description bound is {MAX_DESCRIPTION} bytes",
                        full.len()
                    ),
                ));
            }
        }
    }
    Ok(())
}

/// How many words `s` has: what stands between blanks and holds a letter or
/// a digit.
fn word_count(s: &str) -> usize {
    s.split_whitespace()
        .filter(|w| w.contains(char::is_alphanumeric))
        .count()
}

/// The words of `s` to compare it by, lowercased and without the marks that
/// end or quote a sentence, so two texts that differ only in case, spacing or
/// a full stop compare equal. Any other symbol counts: C isn't C++, and `<`
/// isn't `>`.
fn words(s: &str) -> Vec<String> {
    const MARKS: [char; 14] = [
        '.', ',', ';', ':', '!', '?', '"', '\'', '(', ')', '\u{201c}', '\u{201d}', '\u{2018}',
        '\u{2019}',
    ];
    s.split_whitespace()
        .map(|w| w.trim_matches(MARKS).to_lowercase())
        .filter(|w| !w.is_empty())
        .collect()
}

/// Whether `whole` says all of `part`, word for word and in a row. A part too
/// short to say anything by itself ("Merge it?") repeats only its equal, since
/// its words turn up in any sentence on the subject.
fn says_again(whole: &[String], part: &[String]) -> bool {
    whole == part
        || (part.len() >= MIN_REASON_WORDS && whole.windows(part.len()).any(|w| w == part))
}

/// What a new question's parts have to say for the person to answer it from
/// the prompt alone. A stored question is never held to this: one raised
/// before these rules reads back and is shown.
/// `counted` is whether a part's number of words is held to its minimum.
fn check_parts(c: &Content, counted: bool) -> Result<(), Refusal> {
    let (context, problem, ask) = (words(&c.context), words(&c.problem), words(&c.ask));
    for (field, part, what) in [
        (
            "context",
            &c.context,
            "say what this is about, for a reader who sees only the prompt",
        ),
        (
            "problem",
            &c.problem,
            "say what is undecided and why it matters",
        ),
    ] {
        let count = word_count(part);
        if counted && count < MIN_PART_WORDS {
            return Err(refuse(
                field,
                format!(
                    "`{field}` has {count} words; {what}, in at least {MIN_PART_WORDS} words with spaces between them"
                ),
            ));
        }
    }
    for (field, part, other, whole) in [
        ("problem", &problem, "context", &context),
        ("question", &ask, "context", &context),
        ("question", &ask, "problem", &problem),
    ] {
        if says_again(whole, part) || says_again(part, whole) {
            return Err(refuse(
                field,
                format!("`{field}` and `{other}` repeat each other; the prompt shows them one after the other, so each says something of its own"),
            ));
        }
    }
    let opts = c.prompt_options();
    let reasons: Vec<Vec<String>> = opts.iter().map(|o| words(o.parts().0)).collect();
    for (i, o) in opts.iter().enumerate() {
        let path = format!("options[{i}].reason");
        let count = word_count(o.parts().0);
        if counted && count < MIN_REASON_WORDS {
            return Err(refuse_option(
                &path,
                format!(
                    "`{path}` has {count} words; say why to choose this option, in at least {MIN_REASON_WORDS} words with spaces between them"
                ),
            ));
        }
        let label = words(&o.label);
        if reasons[i].iter().all(|w| label.contains(w)) {
            return Err(refuse_option(
                &path,
                format!(
                    "`{path}` holds no word that isn't in the option's label; say why to choose it"
                ),
            ));
        }
        if let Some(j) = reasons[..i].iter().position(|r| *r == reasons[i]) {
            return Err(refuse_option(
                &path,
                format!("`{path}` is the same as `options[{j}].reason`; say what sets the options apart"),
            ));
        }
        // An option with no `next` is shortened when it's shown, as before;
        // with one, a cut would take away what happens next.
        if o.parts().1.is_some() {
            let marked = c.standing || o.standing;
            let full = full_description(o, i == 0, marked, c.ruled());
            if full.len() > MAX_DESCRIPTION {
                return Err(refuse_option(
                    &format!("options[{i}].next"),
                    format!(
                        "`options[{i}]` shows its reason and its `next` in one description of {} bytes; the prompt's bound is {MAX_DESCRIPTION} bytes, and nothing is cut",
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

/// An option's description before any shortening. What happens next starts a
/// line of its own: the one line break that stays, every other control
/// character being removed.
pub fn full_description(o: &Opt, first: bool, marked: bool, ruled: bool) -> String {
    let mut d = standing_phrase(o, marked, ruled);
    if first {
        d.push_str(RECOMMENDED_PHRASE);
    }
    match o.parts() {
        (reason, Some(next)) => {
            d.push_str(&display(reason));
            d.push_str(" \n");
            d.push_str(NEXT_LEAD);
            d.push_str(&display(next));
        }
        (reason, None) => d.push_str(&display(reason)),
    }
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

    /// The labels of the options that don't say what happens next, in order.
    /// Nothing fills it in; `raise` and `render` name it.
    pub fn without_next(&self) -> Vec<String> {
        self.prompt_options()
            .into_iter()
            .filter(|o| o.parts().1.is_none())
            .map(|o| o.label)
            .collect()
    }

    /// Refuse a question for a person when an option doesn't say what happens
    /// next.
    pub fn require_next(&self) -> Result<(), Refusal> {
        match self
            .prompt_options()
            .iter()
            .position(|o| o.parts().1.is_none())
        {
            None => Ok(()),
            Some(i) => Err(refuse_option(
                &format!("options[{i}].next"),
                format!("`options[{i}].next` is missing: say what happens next when the person chooses it"),
            )),
        }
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
        if let Some(a) = &self.asks {
            out.push_str(&format!(",\"asks\":{}", s(a)));
        }
        if let Some(m) = &self.matter {
            out.push_str(&format!(
                ",\"matter\":{{\"kind\":{},\"states\":{}",
                s(&m.kind),
                s(&m.states)
            ));
            if let Some(r) = &m.refusal {
                out.push_str(&format!(",\"refusal\":{}", s(r)));
            }
            out.push('}');
        }
        if let Some(c) = &self.checks {
            out.push_str(&format!(",\"checks\":{}", s(c)));
        }
        if let Some(u) = &self.unit {
            out.push_str(&format!(",\"unit\":{}", s(u)));
        }
        // Only when given: content without it keeps the bytes it had before
        // the key existed.
        if let Some(c) = &self.command {
            out.push_str(&format!(",\"command\":{}", s(c)));
        }
        out.push_str(&self.unknown);
        out.push('}');
        out.into_bytes()
    }

    /// Read stored bytes back. The bytes must be exactly the stored form of
    /// what they hold, so a hand-edited copy reads as unusable. Top-level
    /// keys this version doesn't know are kept as they are, after every key
    /// it knows, and named in [`Content::unknown_keys`]; one that opens with
    /// [`MUST_KNOW`] is refused as needing a newer shirabe.
    pub fn from_stored(bytes: &[u8]) -> Result<Content, Refusal> {
        let value: Value = serde_json::from_slice(bytes)
            .map_err(|e| refuse("content", format!("the stored content is not JSON: {e}")))?;
        let mut obj = value
            .as_object()
            .cloned()
            .ok_or_else(|| refuse("content", "the stored content is not an object"))?;
        // Before any key is named, as in `parse`, which sees only the keys
        // this version knows.
        scan_secrets(&value)?;
        let unknown_keys: Vec<String> = obj
            .keys()
            .map(String::as_str)
            .filter(|k| *k != "ask" && !INPUT_KEYS.contains(k) && !DECLARED_KEYS.contains(k))
            .map(str::to_string)
            .collect();
        if let Some(k) = unknown_keys.iter().find(|k| k.starts_with(MUST_KNOW)) {
            return Err(Refusal {
                needs_newer: true,
                ..refuse(
                    k,
                    format!("the stored content holds `{k}`, which a reader has to understand and this version of shirabe doesn't know"),
                )
            });
        }
        for k in &unknown_keys {
            obj.remove(k);
        }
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
        let mut content = parse(&input, Source::Stored)?;
        if !unknown_keys.is_empty() {
            // `parse` measured the content without these keys.
            if bytes.len() > MAX_STORED {
                return Err(refuse(
                    "content",
                    format!(
                        "the stored content is {} bytes; the bound is 16 KiB ({MAX_STORED} bytes)",
                        bytes.len()
                    ),
                ));
            }
            content.unknown = unknown_tail(bytes, &content.stored(), &unknown_keys)?;
            content.unknown_keys = unknown_keys;
        }
        if content.question_text() != composed || content.stored() != bytes {
            return Err(refuse(
                "content",
                "the stored content is not in the stored form shirabe writes",
            ));
        }
        Ok(content)
    }
}

/// The stored bytes of the `keys` this version doesn't know: what follows
/// `known`, the stored form of every key it does, up to the closing brace.
/// Refused when `bytes` holds anything else there, or holds them anywhere
/// else.
fn unknown_tail(bytes: &[u8], known: &[u8], keys: &[String]) -> Result<String, Refusal> {
    let tail = known
        .strip_suffix(b"}")
        .and_then(|k| bytes.strip_prefix(k))
        .and_then(|t| t.strip_suffix(b"}"))
        .and_then(|t| std::str::from_utf8(t).ok());
    let holds_only_these = |t: &str| {
        t.strip_prefix(',')
            .and_then(|t| serde_json::from_str::<Map<String, Value>>(&format!("{{{t}}}")).ok())
            .is_some_and(|m| m.keys().eq(keys.iter()))
    };
    tail.filter(|t| holds_only_these(t))
        .map(str::to_string)
        .ok_or_else(|| {
            refuse(
                "content",
                "the stored content is not in the stored form shirabe writes",
            )
        })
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
            "context": "The cache sits in front of the build store and every run reads it.",
            "problem": "Two stores fit, and the benchmark does not say which one is better.",
            "question": "Which store should the cache use?",
            "options": [
                {"label": "SQLite", "reason": "One file, no server to run.", "next": "I set it up today."},
                {"label": "Postgres", "reason": "The API already runs on it.", "next": "I ask for a new database."}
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

    /// The state names of a template's front matter.
    fn states(template: &str) -> Vec<&str> {
        template
            .split("\nstates:\n")
            .nth(1)
            .and_then(|rest| rest.split("\n---\n").next())
            .expect("the template lists its states")
            .lines()
            .filter_map(|l| l.strip_prefix("  ")?.strip_suffix(':'))
            .filter(|n| !n.starts_with([' ', '#']))
            .collect()
    }

    /// Whatever state a stuck run should go on to, both forms coordinate.md
    /// gives its label in are taken: the exact name and the name with spaces.
    #[test]
    fn every_state_can_be_offered_to_a_stuck_run() {
        for template in [
            include_str!("../../../../skills/coordinate/koto-templates/coordinate.md"),
            include_str!("../../../../skills/deliver/koto-templates/deliver.md"),
            include_str!("../../../../skills/execute/koto-templates/execute.md"),
            include_str!("../../../../skills/execute/koto-templates/execute-coordinated.md"),
            include_str!("../../../../skills/scope/koto-templates/scope.md"),
            include_str!("../../../../skills/work-on/koto-templates/work-on.md"),
        ] {
            let states = states(template);
            assert!(states.len() > 10, "{states:?}");
            for state in states {
                for name in [state.to_string(), state.replace('_', " ")] {
                    let mut v = good();
                    v["options"][0]["label"] = serde_json::json!(format!("go on to {name}"));
                    v["options"][1]["label"] = serde_json::json!("stop the run");
                    let c = parse_input(v.to_string().as_bytes()).unwrap();
                    if let Err(r) = check_words(&c, false) {
                        panic!("go on to {name}: {:?}", r.words);
                    }
                }
            }
        }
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
        o.insert("need".into(), serde_json::json!("reserved-step"));
        o.insert(
            "needed".into(),
            serde_json::json!("A sudo install on the host."),
        );
        v
    }

    fn refusal(v: &Value) -> Refusal {
        parse_input(v.to_string().as_bytes()).unwrap_err()
    }

    /// `good` with `key` of its first option set to `val`.
    fn first_option(key: &str, val: &str) -> Value {
        let mut v = good();
        v["options"][0][key] = serde_json::json!(val);
        v
    }

    /// `good` with no option saying what happens next.
    fn no_next() -> Value {
        let mut v = good();
        for o in v["options"].as_array_mut().unwrap() {
            o.as_object_mut().unwrap().remove("next");
        }
        v
    }

    #[test]
    fn a_need_with_no_options_is_refused_and_nothing_fills_them_in() {
        let mut v = need();
        v.as_object_mut().unwrap().remove("options");
        let r = refusal(&v);
        assert_eq!(r.field, "options");
        assert!(r.message.contains(EXAMPLE_OPTION), "{}", r.message);
    }

    #[test]
    fn a_need_stored_with_the_options_once_filled_in_still_reads_back() {
        let mut v: Value =
            serde_json::from_slice(&parse_input(need().to_string().as_bytes()).unwrap().stored())
                .unwrap();
        // Written as shirabe wrote them for a need raised with none.
        let old = r#"[{"label":"Done","reason":"I did it, or supplied it, outside this prompt; the work that waits on it goes on."},{"label":"Can't do it","reason":"It will not be done; the work that waits on it stops or goes on without it."},{"label":"Do it another way","reason":"Say how in a free-text answer; the work that waits on it follows that instead."}]"#;
        let options = v["options"].take();
        let now = serde_json::to_string(&options).unwrap();
        let bytes = String::from_utf8(parse_input(need().to_string().as_bytes()).unwrap().stored())
            .unwrap()
            .replace(&now, old);
        assert!(bytes.contains("Can't do it"));
        let c = Content::from_stored(bytes.as_bytes()).unwrap();
        assert_eq!(c.stored(), bytes.as_bytes());
        assert_eq!(
            c.without_next(),
            ["Done", "Can't do it", "Do it another way"]
        );
    }

    #[test]
    fn next_is_stored_at_the_end_of_the_reason_word_for_word() {
        let c = parse_input(good().to_string().as_bytes()).unwrap();
        let o = &c.prompt_options()[0];
        assert_eq!(
            o.reason,
            "One file, no server to run. \nWhat happens next: I set it up today."
        );
        assert_eq!(
            o.parts(),
            ("One file, no server to run.", Some("I set it up today."))
        );
        let stored = String::from_utf8(c.stored()).unwrap();
        assert!(stored.contains(
            r#"{"label":"SQLite","reason":"One file, no server to run. \nWhat happens next: I set it up today."}"#
        ));
        assert!(!stored.contains(r#""next""#));
        assert_eq!(Content::from_stored(stored.as_bytes()).unwrap(), c);
        assert!(c.without_next().is_empty());
        assert!(c.require_next().is_ok());
    }

    #[test]
    fn the_lead_word_elsewhere_in_a_stored_reason_splits_nothing() {
        for reason in [
            "It says What happens next: nothing.",
            "Two lines,\nand What happens next: is on neither start.",
            "A line break\nWhat happens next, in other words.",
        ] {
            let o = Opt {
                label: "a".into(),
                reason: reason.into(),
                rule: None,
                standing: false,
            };
            assert_eq!(o.parts(), (reason, None));
        }
    }

    #[test]
    fn a_missing_next_is_accepted_named_and_refused_for_a_person() {
        let c = parse_input(no_next().to_string().as_bytes()).unwrap();
        assert_eq!(c.without_next(), ["SQLite", "Postgres"]);
        let r = c.require_next().unwrap_err();
        assert_eq!(r.field, "options[0].next");
        assert!(r.message.contains(EXAMPLE_OPTION), "{}", r.message);

        let mut need = need();
        need["options"][1].as_object_mut().unwrap().remove("next");
        let c = parse_input(need.to_string().as_bytes()).unwrap();
        assert_eq!(c.without_next(), ["Postgres"]);
        assert_eq!(c.require_next().unwrap_err().field, "options[1].next");
    }

    #[test]
    fn the_printed_example_is_taken_as_an_option() {
        let r = refusal(&first_option("reason", "Too short."));
        let printed = r.message.split("A complete option: ").nth(1).unwrap();
        let mut v = good();
        v["options"][0] = serde_json::from_str(printed).unwrap();
        let c = parse_input(v.to_string().as_bytes()).unwrap();
        assert!(c.require_next().is_ok());
    }

    #[test]
    fn the_lead_word_is_refused_in_a_reason_and_in_a_next() {
        for key in ["reason", "next"] {
            for text in [
                "We do it. What happens next: it runs.",
                "We do it. \nWhat happens next: it runs.",
                "We do it. what happens next: it runs.",
                "We do it. What happens next:it runs.",
            ] {
                let r = refusal(&first_option(key, text));
                assert_eq!(r.field, format!("options[0].{key}"), "{text:?}");
            }
        }
    }

    #[test]
    fn a_next_is_one_line_and_not_empty() {
        for text in [
            "",
            "  ",
            "one\ntwo",
            "one\rtwo",
            "one\u{2028}two",
            "one\ttwo",
        ] {
            assert_eq!(
                refusal(&first_option("next", text)).field,
                "options[0].next",
                "{text:?}"
            );
        }
    }

    #[test]
    fn a_reason_and_next_too_long_together_are_refused_and_not_cut() {
        // The first option's description opens with the recommendation, and
        // the second's doesn't, so each has its own longest `next`.
        for (i, opens) in [(0, RECOMMENDED_PHRASE.len()), (1, 0)] {
            let mut v = good();
            let reason = v["options"][i]["reason"].as_str().unwrap().len();
            let room = MAX_DESCRIPTION - opens - reason - " \n".len() - NEXT_LEAD.len();
            v["options"][i]["next"] = serde_json::json!("n".repeat(room));
            assert!(parse_input(v.to_string().as_bytes()).is_ok());
            v["options"][i]["next"] = serde_json::json!("n".repeat(room + 1));
            assert_eq!(refusal(&v).field, format!("options[{i}].next"));
        }
    }

    #[test]
    fn a_context_or_problem_under_ten_words_is_refused() {
        for key in ["context", "problem"] {
            let mut v = good();
            v[key] = serde_json::json!("one two three four five six seven eight nine");
            assert_eq!(refusal(&v).field, key);
            // Punctuation on its own is no word.
            v[key] = serde_json::json!("one two three four five six seven eight nine -- !");
            assert_eq!(refusal(&v).field, key);
            v[key] = serde_json::json!("one two three four five six seven eight nine ten");
            assert!(parse_input(v.to_string().as_bytes()).is_ok());
        }
    }

    #[test]
    fn a_reason_under_five_words_or_that_repeats_its_label_is_refused() {
        let r = refusal(&first_option("reason", "One file, no server."));
        assert_eq!(r.field, "options[0].reason");
        let mut v = first_option("label", "Use the one-file SQLite store now");
        v["options"][0]["reason"] = serde_json::json!("use the SQLite store, now.");
        let r = refusal(&v);
        assert_eq!(r.field, "options[0].reason");
        assert!(r.message.contains("the option's label"), "{}", r.message);
        v["options"][0]["reason"] = serde_json::json!("use the SQLite store, it's faster.");
        assert!(parse_input(v.to_string().as_bytes()).is_ok());
    }

    #[test]
    fn two_options_with_the_same_reason_are_refused() {
        let mut v = good();
        v["options"][1]["reason"] = serde_json::json!("one file, no server to run");
        assert_eq!(refusal(&v).field, "options[1].reason");
    }

    #[test]
    fn reasons_that_differ_in_a_symbol_are_not_the_same() {
        for (a, b) in [
            (
                "Rewrite the parser module in C",
                "Rewrite the parser module in C++",
            ),
            (
                "Drop rows older than < 5 days",
                "Drop rows older than > 5 days",
            ),
        ] {
            let mut v = good();
            v["options"][0]["reason"] = serde_json::json!(a);
            v["options"][1]["reason"] = serde_json::json!(b);
            assert!(parse_input(v.to_string().as_bytes()).is_ok(), "{a} / {b}");
        }
    }

    #[test]
    fn every_refusal_of_an_option_shows_a_complete_one() {
        let mut no_reason = good();
        no_reason["options"][0]
            .as_object_mut()
            .unwrap()
            .remove("reason");
        let mut not_text = good();
        not_text["options"][0]["next"] = serde_json::json!(7);
        let mut same_label = good();
        same_label["options"][1]["label"] = same_label["options"][0]["label"].clone();
        for (field, v) in [
            ("options[0].reason", no_reason),
            ("options[0].next", not_text),
            ("options[1].label", same_label),
            ("options[0].next", first_option("next", "")),
            ("options[0].label", first_option("label", "")),
            ("options[0].label", first_option("label", &"l".repeat(65))),
            ("options[0].description", first_option("description", "d")),
        ] {
            let r = refusal(&v);
            assert_eq!(r.field, field);
            assert_eq!(
                r.message.matches(EXAMPLE_OPTION).count(),
                1,
                "{}",
                r.message
            );
        }
    }

    #[test]
    fn a_marked_option_too_long_for_its_next_names_both_parts() {
        let mut v = first_option("next", &"n".repeat(MAX_DESCRIPTION));
        v["options"][0]["standing"] = serde_json::json!(true);
        let r = refusal(&v);
        for part in ["`options[0].reason`", "`options[0].next`"] {
            assert!(r.message.contains(part), "{}", r.message);
        }
        assert!(r.message.contains(EXAMPLE_OPTION), "{}", r.message);
    }

    #[test]
    fn a_marked_option_of_a_need_is_told_the_three_parts_it_takes() {
        let mut v = need();
        v["options"][0]["standing"] = serde_json::json!(true);
        let r = refusal(&v);
        assert!(r.message.contains("a `next`"), "{}", r.message);
        assert!(r.message.contains(EXAMPLE_OPTION), "{}", r.message);
    }

    #[test]
    fn a_context_problem_and_question_that_repeat_one_another_are_refused() {
        let g = good();
        for (key, from, field) in [
            ("problem", "context", "problem"),
            ("question", "context", "question"),
            ("question", "problem", "question"),
        ] {
            let mut v = good();
            v[key] = g[from].clone();
            assert_eq!(refusal(&v).field, field, "{key} from {from}");
        }
        // The later part says all of the earlier one again, and more.
        let mut v = good();
        let context = g["context"].as_str().unwrap();
        v["problem"] = serde_json::json!(format!("{context} Nobody has decided."));
        assert_eq!(refusal(&v).field, "problem");
        // Said again inside a longer part.
        let mut v = good();
        v["problem"] = serde_json::json!(
            "The benchmark is open, so: which store should the cache use? Nobody has said."
        );
        assert_eq!(refusal(&v).field, "question");
        // A question of a few words, which the problem happens to hold.
        v["question"] = serde_json::json!("Use the cache?");
        v["problem"] =
            serde_json::json!("Nobody has said whether the API may use the cache or not.");
        assert!(parse_input(v.to_string().as_bytes()).is_ok());
    }

    #[test]
    fn a_stored_question_is_held_to_none_of_the_rules_on_a_new_one() {
        let old = r#"{"context":"The cache.","problem":"The cache.","ask":"The cache.","question":"The cache.\n\nThe cache.\n\nThe cache.","options":[{"label":"a","reason":"a"},{"label":"b","reason":"a"}],"ground":"g","waiting":[],"label":"l"}"#;
        reads_back(old.as_bytes());
        let c = Content::from_stored(old.as_bytes()).unwrap();
        assert_eq!(c.without_next(), ["a", "b"]);
    }

    /// The stored bytes as `koto decisions content read` and retire-batch.sh
    /// give them back: `ask` in place of the composed `question`.
    fn read_back(stored: &[u8]) -> Value {
        let mut v: Value = serde_json::from_slice(stored).unwrap();
        let ask = v.as_object_mut().unwrap().remove("ask").unwrap();
        v["question"] = ask;
        v
    }

    #[test]
    fn a_carried_question_is_taken_as_it_was_stored() {
        let old = br#"{"context":"The cache.","problem":"Two fit.","ask":"Which one?","question":"The cache.\n\nTwo fit.\n\nWhich one?","options":[{"label":"a","reason":"Fast."},{"label":"b","reason":"Small."}],"ground":"g","waiting":[],"label":"l"}"#;
        let new = parse_input(good().to_string().as_bytes()).unwrap().stored();
        for stored in [old.to_vec(), new] {
            let was = Content::from_stored(&stored).unwrap();
            let v = read_back(&stored);
            let given = parse_carried(v.to_string().as_bytes(), &was).unwrap();
            assert!(given.let_off);
            let c = given.content;
            assert_eq!(c.stored(), stored);
            // As a new question it is refused.
            assert!(parse_input(v.to_string().as_bytes()).is_err());
        }
    }

    #[test]
    fn a_carried_need_is_taken_as_it_was_stored() {
        let stored = parse_input(need().to_string().as_bytes()).unwrap().stored();
        let was = Content::from_stored(&stored).unwrap();
        let v = read_back(&stored);
        let given = parse_carried(v.to_string().as_bytes(), &was).unwrap();
        assert!(given.let_off);
        let c = given.content;
        assert_eq!(c.stored(), stored);
        // Another kind, or another thing needed, is a new need.
        for (key, val) in [("need", "credential"), ("needed", "Something else.")] {
            let mut v = read_back(&stored);
            v[key] = serde_json::json!(val);
            assert!(
                parse_carried(v.to_string().as_bytes(), &was).is_err(),
                "{key}"
            );
        }
    }

    #[test]
    fn a_carried_question_with_one_character_changed_is_a_new_one() {
        let stored = parse_input(good().to_string().as_bytes()).unwrap().stored();
        let was = Content::from_stored(&stored).unwrap();
        for at in [
            "/context",
            "/problem",
            "/question",
            "/options/0/label",
            "/options/0/reason",
        ] {
            let mut v = read_back(&stored);
            let part = v.pointer_mut(at).unwrap();
            *part = serde_json::json!(format!("{}x", part.as_str().unwrap()));
            assert!(
                parse_carried(v.to_string().as_bytes(), &was).is_err(),
                "{at}"
            );
        }
        let mut v = read_back(&stored);
        v["options"][0]["standing"] = serde_json::json!(true);
        assert!(parse_carried(v.to_string().as_bytes(), &was).is_err());
    }

    #[test]
    fn a_carried_question_is_still_scanned_for_secrets() {
        let stored = parse_input(good().to_string().as_bytes()).unwrap().stored();
        let was = Content::from_stored(&stored).unwrap();
        let mut v = read_back(&stored);
        v["ground"] = serde_json::json!(format!("ghp_{}", "a".repeat(36)));
        let r = parse_carried(v.to_string().as_bytes(), &was).err().unwrap();
        assert!(r.message.contains("secret"), "{}", r.message);
        // The same when the stored question itself holds one, or is too long.
        let secret = Content {
            ground: format!("ghp_{}", "a".repeat(36)),
            ..was.clone()
        };
        let long = Content {
            label: "x".repeat(129),
            ..was
        };
        for (was, says) in [(secret, "secret"), (long, "129 bytes")] {
            let v = read_back(&was.stored());
            let r = parse_carried(v.to_string().as_bytes(), &was).err().unwrap();
            assert!(r.message.contains(says), "{}", r.message);
        }
    }

    #[test]
    fn a_need_keeps_the_raisers_options() {
        let c = parse_input(need().to_string().as_bytes()).unwrap();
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

    const ASKS_KEY: &str = r#""asks":"merge""#;
    const MATTER_KEY: &str = r#""matter":{"kind":"denied-step","states":"The host said no.","refusal":"denied:\nowner only"}"#;
    const CHECKS_KEY: &str = r#""checks":"not-read""#;
    const UNIT_KEY: &str = r#""unit":"cache-store""#;
    const COMMAND_KEY: &str = r#""command":"gh pr merge 12 --squash""#;

    /// The stored bytes of `v` with `keys` after every key they have.
    fn stored_with(v: &Value, keys: &[&str]) -> Vec<u8> {
        let mut out = parse_input(v.to_string().as_bytes()).unwrap().stored();
        assert_eq!(out.pop(), Some(b'}'));
        for k in keys {
            out.push(b',');
            out.extend_from_slice(k.as_bytes());
        }
        out.push(b'}');
        out
    }

    fn reads_back(bytes: &[u8]) {
        let c =
            Content::from_stored(bytes).unwrap_or_else(|r| panic!("{} bytes: {r:?}", bytes.len()));
        assert_eq!(c.stored(), bytes);
        assert_eq!(packet(&c.stored()), packet(bytes));
    }

    #[test]
    fn stored_content_that_says_what_it_asks_for_reads_back_as_the_same_bytes() {
        let mut dependent = good();
        dependent["depends_on"] = serde_json::json!("sid-solo/000000000001");
        for v in [good(), need(), dependent] {
            reads_back(&stored_with(
                &v,
                &[ASKS_KEY, MATTER_KEY, CHECKS_KEY, UNIT_KEY],
            ));
            for key in [ASKS_KEY, MATTER_KEY, CHECKS_KEY, UNIT_KEY] {
                reads_back(&stored_with(&v, &[key]));
            }
        }
    }

    #[test]
    fn each_listed_value_is_read() {
        for a in [
            "review",
            "merge",
            "close",
            "leave-open",
            "order",
            "assign",
            "none",
        ] {
            reads_back(&stored_with(&good(), &[&format!(r#""asks":"{a}""#)]));
        }
        for c in ["read", "not-read"] {
            reads_back(&stored_with(&good(), &[&format!(r#""checks":"{c}""#)]));
        }
        for k in [
            "credential",
            "denied-step",
            "earlier-answer",
            "outward-facing",
            "outside-lane",
            "own-review",
        ] {
            let m = format!(r#""matter":{{"kind":"{k}","states":"Why."}}"#);
            reads_back(&stored_with(&good(), &[&m]));
        }
        for u in ["a", "cache-store", "Cache_store.v2"] {
            reads_back(&stored_with(&good(), &[&format!(r#""unit":"{u}""#)]));
        }
    }

    #[test]
    fn a_unit_has_the_shape_of_a_coordinators_topic() {
        let script = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../skills/coordinate/scripts/state-common.sh");
        let text = std::fs::read_to_string(script).unwrap();
        let line = format!("RE_TOPIC='{TOPIC}'");
        assert!(text.lines().any(|l| l == line), "no line {line}");
    }

    #[test]
    fn a_malformed_copy_is_unreadable() {
        for (why, keys) in [
            ("an unlisted asks", vec![r#""asks":"approve""#]),
            ("an empty asks", vec![r#""asks":"""#]),
            ("a null asks", vec![r#""asks":null"#]),
            ("an unlisted checks", vec![r#""checks":"green""#]),
            ("a boolean checks", vec![r#""checks":true"#]),
            (
                "a matter that is no object",
                vec![r#""matter":"credential""#],
            ),
            (
                "an unlisted kind",
                vec![r#""matter":{"kind":"other","states":"Why."}"#],
            ),
            ("no kind", vec![r#""matter":{"states":"Why."}"#]),
            ("no states", vec![r#""matter":{"kind":"credential"}"#]),
            (
                "an empty states",
                vec![r#""matter":{"kind":"credential","states":" "}"#],
            ),
            (
                "an empty refusal",
                vec![r#""matter":{"kind":"denied-step","states":"Why.","refusal":""}"#],
            ),
            (
                "an extra key in matter",
                vec![r#""matter":{"kind":"credential","states":"Why.","by":"me"}"#],
            ),
            (
                "matter's keys in another order",
                vec![r#""matter":{"states":"Why.","kind":"credential"}"#],
            ),
            ("an empty unit", vec![r#""unit":"""#]),
            ("a path as the unit", vec![r#""unit":"a/b""#]),
            ("a unit with a space", vec![r#""unit":"cache store""#]),
            ("a unit starting with a dash", vec![r#""unit":"-cache""#]),
            ("a unit ending in a line break", vec![r#""unit":"cache\n""#]),
            ("a number as the unit", vec![r#""unit":3094"#]),
            (
                "a key shirabe doesn't know before one it does",
                vec![r#""by":"me""#, ASKS_KEY],
            ),
            ("command before unit", vec![COMMAND_KEY, UNIT_KEY]),
            ("a blank command", vec![r#""command":" ""#]),
            ("a list as the command", vec![r#""command":["gh"]"#]),
            ("a command with a line break", vec![r#""command":"a\nb""#]),
            ("a repeated key", vec![ASKS_KEY, ASKS_KEY]),
            ("asks after matter", vec![MATTER_KEY, ASKS_KEY]),
            ("matter after checks", vec![CHECKS_KEY, MATTER_KEY]),
            ("checks after unit", vec![UNIT_KEY, CHECKS_KEY]),
        ] {
            assert!(
                Content::from_stored(&stored_with(&good(), &keys)).is_err(),
                "{why} was read"
            );
        }
        // Before a key stored today.
        let plain = String::from_utf8(stored_with(&good(), &[])).unwrap();
        let early = plain.replacen(",\"ground\"", &format!(",{ASKS_KEY},\"ground\""), 1);
        assert_ne!(early, plain);
        assert!(Content::from_stored(early.as_bytes()).is_err());
    }

    #[test]
    fn a_command_is_kept_after_every_other_key() {
        let mut v = good();
        v["command"] = serde_json::json!("gh pr merge 12 --squash");
        let c = parse_input(v.to_string().as_bytes()).unwrap();
        assert_eq!(c.command.as_deref(), Some("gh pr merge 12 --squash"));
        assert_eq!(c.stored(), stored_with(&good(), &[COMMAND_KEY]));
        reads_back(&c.stored());
        reads_back(&stored_with(&good(), &[ASKS_KEY, UNIT_KEY, COMMAND_KEY]));
    }

    #[test]
    fn a_command_holding_anything_but_printable_ascii_is_refused_by_position() {
        for c in [
            "a\nb",
            "a\tb",
            "a\u{1b}[0mb",
            "a\u{200b}b",
            "a\u{202e}b",
            "a\u{a0}b",
            "a\u{2028}b",
            "a\u{ad}b",
            "a\u{3164}b",
            "a\u{fe0f}b",
            "a\u{e0041}b",
        ] {
            let mut v = good();
            v["command"] = serde_json::json!(c);
            let r = parse_input(v.to_string().as_bytes()).unwrap_err();
            assert_eq!(r.field, "command", "{c:?}");
            assert!(r.message.contains("`command`"), "{}", r.message);
            assert!(r.message.contains(" at character 2,"), "{}", r.message);
            assert!(r.message.contains("script"), "{}", r.message);
        }
        // The position counts characters, and names the first one refused.
        let mut v = good();
        v["command"] = serde_json::json!("cat a\u{e9}\u{e9}\n");
        let r = parse_input(v.to_string().as_bytes()).unwrap_err();
        assert!(
            r.message.contains("U+00E9 at character 6,"),
            "{}",
            r.message
        );
        // Every printable ASCII character is taken.
        let all: String = (' '..='~').collect();
        v["command"] = serde_json::json!(all);
        let c = parse_input(v.to_string().as_bytes()).unwrap();
        assert_eq!(c.command, Some(all));
    }

    #[test]
    fn a_command_holding_a_character_of_any_other_class_is_refused() {
        for (class, chars) in [
            ("control", "\u{0}\u{1b}\u{7f}\u{85}"),
            (
                "format",
                "\u{ad}\u{61c}\u{202e}\u{2066}\u{206a}\u{206f}\u{feff}\u{fff9}\u{1d173}\u{1d17a}\u{e0041}",
            ),
            (
                "default-ignorable, not format",
                "\u{34f}\u{115f}\u{17b4}\u{17b5}\u{180b}\u{2065}\u{3164}\u{fe0f}\u{ffa0}\u{e0100}\u{e0fff}",
            ),
            ("space", "\u{a0}\u{2003}\u{2028}\u{2029}\u{3000}"),
            ("blank symbol", "\u{2800}"),
            ("letter or symbol outside ASCII", "\u{e9}\u{430}\u{65e5}\u{2192}"),
        ] {
            for c in chars.chars() {
                let key = format!(r#""command":{}"#, serde_json::json!(format!("a{c}b")));
                let mut v = good();
                v["command"] = serde_json::json!(format!("a{c}b"));
                // Refused at raise, and again when a stored copy is read.
                for got in [
                    parse_input(v.to_string().as_bytes()),
                    Content::from_stored(&stored_with(&good(), &[&key])),
                ] {
                    let r = got.err();
                    let field = r.as_ref().map(|r| r.field.as_str());
                    assert_eq!(field, Some("command"), "U+{:04X} ({class})", c as u32);
                }
            }
        }
    }

    #[test]
    fn unknown_keys_are_passed_over_named_and_kept_byte_for_byte() {
        // Spacing and escapes a rewrite would change.
        let odd = r#""shown_as": {"b" : 1, "a":"caf\u00e9"}"#;
        let bytes = stored_with(&good(), &[ASKS_KEY, COMMAND_KEY, odd, r#""later":[1, 2]"#]);
        let c = Content::from_stored(&bytes).unwrap();
        let mut named = c.unknown_keys.clone();
        named.sort();
        assert_eq!(named, ["later", "shown_as"]);
        assert_eq!(c.command.as_deref(), Some("gh pr merge 12 --squash"));
        reads_back(&bytes);
        // None is named when there is none.
        assert!(Content::from_stored(&stored_with(&good(), &[]))
            .unwrap()
            .unknown_keys
            .is_empty());
    }

    #[test]
    fn a_key_a_reader_must_know_is_refused_as_needing_a_newer_shirabe() {
        let r =
            Content::from_stored(&stored_with(&good(), &[r#""must_confirm":true"#])).unwrap_err();
        assert!(r.needs_newer, "{r:?}");
        assert_eq!(r.field, "must_confirm");
        // Any other refusal doesn't say so.
        let r = Content::from_stored(&stored_with(&good(), &[r#""asks":"approve""#])).unwrap_err();
        assert!(!r.needs_newer, "{r:?}");
    }

    #[test]
    fn an_unknown_key_inside_an_option_is_still_refused() {
        let plain = String::from_utf8(stored_with(&good(), &[])).unwrap();
        let inside = plain.replacen("\"options\":[{", "\"options\":[{\"by\":\"me\",", 1);
        assert_ne!(inside, plain);
        let r = Content::from_stored(inside.as_bytes()).unwrap_err();
        assert!(!r.needs_newer, "{r:?}");
    }

    #[test]
    fn the_size_bound_counts_unknown_keys() {
        let sized = |n: usize| stored_with(&good(), &[&format!(r#""later":"{}""#, "x".repeat(n))]);
        let room = MAX_STORED - sized(1).len() + 1;
        reads_back(&sized(room));
        let r = Content::from_stored(&sized(room + 1)).unwrap_err();
        assert!(r.message.contains("16 KiB"), "{}", r.message);
    }

    #[test]
    fn a_callers_content_may_hold_none_of_the_four() {
        for (key, value) in [
            ("asks", serde_json::json!("merge")),
            (
                "matter",
                serde_json::json!({"kind": "credential", "states": "Why."}),
            ),
            ("checks", serde_json::json!("read")),
            ("unit", serde_json::json!("cache-store")),
        ] {
            let mut v = good();
            v[key] = value;
            let r = parse_input(v.to_string().as_bytes()).unwrap_err();
            assert_eq!(r.field, key);
            assert!(r.message.contains(key), "{}", r.message);
        }
    }

    #[test]
    fn the_size_bound_counts_the_four() {
        let sized = |n: usize| {
            let m = format!(
                r#""matter":{{"kind":"credential","states":"{}"}}"#,
                "x".repeat(n)
            );
            stored_with(&good(), &[ASKS_KEY, &m])
        };
        let room = MAX_STORED - sized(1).len() + 1;
        assert_eq!(sized(room).len(), MAX_STORED);
        reads_back(&sized(room));
        let r = Content::from_stored(&sized(room + 1)).unwrap_err();
        assert!(r.message.contains("16 KiB"), "{}", r.message);
    }

    #[test]
    fn a_secret_in_one_of_the_four_is_refused_and_not_named() {
        let token = format!("ghp_{}", "A1b2C3d4E5f6G7h8I9j0K1l2");
        for key in [
            format!(r#""asks":"{token}""#),
            format!(r#""matter":{{"kind":"credential","states":"{token}"}}"#),
            format!(r#""matter":{{"kind":"denied-step","states":"Why.","refusal":"{token}"}}"#),
            format!(r#""checks":"{token}""#),
            format!(r#""unit":"{token}""#),
            format!(r#""command":"gh auth login {token}""#),
            format!(r#""later":"{token}""#),
            format!(r#""must_later":"{token}""#),
        ] {
            let r = Content::from_stored(&stored_with(&good(), &[&key])).unwrap_err();
            assert!(r.message.contains("secret"), "{}", r.message);
            assert!(!format!("{r:?}").contains(&token), "the secret was printed");
        }
    }

    /// `carry` and the listing show these for a need stored with no options.
    #[test]
    fn the_options_once_filled_in_hold_no_word_a_person_cannot_look_up() {
        for (label, reason) in OPTIONS_ONCE_FILLED_IN {
            let parts = [label, reason].map(|p| (String::new(), p));
            assert_eq!(super::super::words::check(parts), []);
        }
    }
}
