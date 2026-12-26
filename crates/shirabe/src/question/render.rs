//! Rendering stored questions into the question tool's input and a plain
//! text form.
//!
//! The output depends on the stored bytes and koto's `prompt_header` only: no
//! time, age, path or session name, so any session renders the same bytes
//! after a restart or a compaction. The `question` text and the option labels
//! are the stored bytes unchanged, which is what koto compares when the
//! owner's answer is recorded; `raise` has already refused anything those
//! fields could not carry. The plain `text` is made safe to print when the
//! question may come from another session ([`Source::Untrusted`]).

use serde_json::{json, Value};

use super::content::{
    display, full_description, standing_phrase, Body, Content, Opt, MAX_DESCRIPTION, PARAGRAPH,
    STANDING_PHRASE,
};
use super::untrusted;

/// The most questions one prompt holds (the question tool's own bound).
pub const MAX_PER_PROMPT: usize = 4;
/// What ends a reason shortened to fit the prompt.
pub const SHORTENED: &str = " [shortened]";

/// A stored question ready to render.
pub struct Item {
    pub identity: String,
    /// The session that raised it.
    pub session: String,
    pub header: String,
    pub content: Content,
}

/// An option's description: the standing phrase when marked (naming the rule
/// the option sets, or that it sets none, on a question whose options carry
/// rule texts, `ruled`), the recommendation phrase on the first, then the
/// reason, shortened at a fixed length with a fixed marker when it does not
/// fit. A marked option never reaches here too long: `raise` refused it.
pub fn description(o: &Opt, first: bool, marked: bool, ruled: bool) -> String {
    let full = full_description(o, first, marked, ruled);
    if full.len() <= MAX_DESCRIPTION {
        return full;
    }
    let mut cut = MAX_DESCRIPTION - SHORTENED.len();
    while !full.is_char_boundary(cut) {
        cut -= 1;
    }
    format!("{}{SHORTENED}", &full[..cut])
}

fn prompt_question(item: &Item, opts: &[Opt]) -> Value {
    let c = &item.content;
    let options: Vec<Value> = opts
        .iter()
        .enumerate()
        .map(|(i, o)| {
            json!({
                "label": o.label,
                "description": description(o, i == 0, c.standing || o.standing, c.ruled()),
            })
        })
        .collect();
    json!({
        "question": c.question_text(),
        "header": item.header,
        "multiSelect": false,
        "options": options,
    })
}

/// How the plain text prints what the question's raiser wrote.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Source {
    /// As stored, but for the escapes [`paragraph`] makes: the raiser is the
    /// session rendering it, or a caller that presents it itself.
    Stored,
    /// From another session: each part the raiser wrote is escaped and cut
    /// with [`untrusted::text`], except the command, which is shown as stored
    /// in a code block, while the frame around it (the heading, the option
    /// phrases, the paragraph breaks) stays as written.
    Untrusted,
}

/// The fields of a prompt, and of a request, that carry text another
/// session wrote, as `render --person owner` names them in `untrusted`.
/// The prompt's `questions` stay the stored bytes, since koto checks the
/// owner's answer against them; `raise` refused anything they couldn't
/// carry, and the stored form is checked again when it is read.
pub const UNTRUSTED_PROMPT: [&str; 4] = [
    "text",
    "questions[].question",
    "questions[].options[].label",
    "questions[].options[].description",
];
/// The fields of a request that carry text another session wrote.
pub const UNTRUSTED_REQUEST: [&str; 2] = ["text", "needed"];

fn shown(s: &str, source: Source) -> String {
    match source {
        Source::Stored => s.to_string(),
        Source::Untrusted => untrusted::text(s),
    }
}

/// The paragraph that names the stored keys this version doesn't know, so an
/// ask that holds one is never shown as if it were whole.
fn unknown_line(keys: &[String]) -> String {
    let named: Vec<String> = keys.iter().map(|k| untrusted::text(k)).collect();
    format!(
        "Not shown: this ask also holds {}, which this version of shirabe doesn't know. A newer one may show it.",
        named.join(", ")
    )
}

/// The unknown keys of an ask as the JSON lists them.
pub fn unknown_json(c: &Content) -> Value {
    json!(c
        .unknown_keys
        .iter()
        .map(|k| untrusted::text(k))
        .collect::<Vec<_>>())
}

fn option_line(o: &Opt, first: bool, marked: bool, ruled: bool, source: Source) -> String {
    let mut line = standing_phrase(o, marked, ruled);
    if source == Source::Untrusted && !line.is_empty() {
        // The standing phrase can name the option's rule text.
        line = untrusted::text(&line);
    }
    line.push_str(if first {
        "Recommended: "
    } else {
        "Alternative: "
    });
    line.push_str(&shown(&o.label, source));
    line.push_str(" -- ");
    line.push_str(&shown(&display(&o.reason), source));
    line
}

/// A command alone in a fenced code block, so a reply that holds it shows it
/// exactly as stored. The fence is longer than any run of backquotes in the
/// command, and never under three.
fn code_block(command: &str) -> String {
    let longest = command
        .split(|c| c != '`')
        .map(str::len)
        .max()
        .unwrap_or_default();
    let fence = "`".repeat((longest + 1).max(3));
    format!("{fence}\n{command}\n{fence}")
}

/// The context, the problem or the question as its own paragraph. Another
/// session's goes through [`untrusted::text`]. With [`Source::Stored`], a code
/// fence or an HTML tag at its start is shown as typed: the [`opening_marks`]
/// there, past any spaces and list or quote markers, are escaped, and every
/// other character stays as written. Each is one line,
/// checked where the content is read. The options, the ground and the rest
/// need none of this, since each follows its label on one line.
fn paragraph(s: &str, source: Source) -> String {
    if source == Source::Untrusted {
        return untrusted::text(s);
    }
    let body = past_markers(s);
    let lead = &s[..s.len() - body.len()];
    let (marks, rest) = body.split_at(opening_marks(body));
    let escaped: String = marks.chars().flat_map(|c| ['\\', c]).collect();
    format!("{lead}{escaped}{rest}")
}

/// `s` from its first character that isn't a space or part of a list or
/// quote marker.
fn past_markers(s: &str) -> &str {
    let mut left = s;
    loop {
        let body = left.trim_start_matches(' ');
        let number = body.trim_start_matches(|c: char| c.is_ascii_digit());
        let item = if number.len() < body.len() {
            number.strip_prefix(['.', ')'])
        } else {
            body.strip_prefix(['-', '+', '*'])
        };
        left = match (body.strip_prefix('>'), item) {
            (Some(rest), _) => rest,
            (None, Some(rest)) if rest.starts_with(' ') => rest,
            _ => return body,
        };
    }
}

/// How many characters at the start of `s` are a code fence's marks, or the
/// `<` of an HTML tag, comment or declaration. Backquotes with another later
/// on the line are inline code, and a `<` before an address is a link.
fn opening_marks(s: &str) -> usize {
    let run = |mark: char| s.len() - s.trim_start_matches(mark).len();
    let (ticks, tildes) = (run('`'), run('~'));
    if ticks >= 3 && !s[ticks..].contains('`') {
        return ticks;
    }
    if tildes >= 3 {
        return tildes;
    }
    usize::from(s.strip_prefix('<').is_some_and(is_tag))
}

/// Whether what follows a `<` makes it an HTML tag, comment or declaration.
fn is_tag(s: &str) -> bool {
    if s.starts_with(['!', '?']) {
        return true;
    }
    let name = s.strip_prefix('/').unwrap_or(s);
    let after = name.trim_start_matches(|c: char| c.is_ascii_alphanumeric() || c == '-');
    name.starts_with(|c: char| c.is_ascii_alphabetic())
        && (after.is_empty() || after.starts_with([' ', '>', '/']))
}

/// The plain text of one question or need: one paragraph per part.
pub fn text(item: &Item, source: Source) -> String {
    let c = &item.content;
    let mut parts: Vec<String> = Vec::new();
    let mut head = format!("Question {}", item.header);
    if c.standing {
        head = format!("{STANDING_PHRASE}{head}");
    }
    parts.push(head);
    parts.push(paragraph(&c.context, source));
    parts.push(paragraph(&c.problem, source));
    parts.push(paragraph(&c.ask, source));
    if let Some(cmd) = &c.command {
        // For the person to read, as it is stored whoever raised it: it is
        // printable ASCII on one line, checked where the content is read.
        // Nothing runs it.
        parts.push("Command:".to_string());
        parts.push(code_block(cmd));
    }
    match &c.body {
        Body::Options(opts) => {
            for (i, o) in opts.iter().enumerate() {
                parts.push(option_line(
                    o,
                    i == 0,
                    c.standing || o.standing,
                    c.ruled(),
                    source,
                ));
            }
        }
        Body::Need { kind, needed, .. } => {
            parts.push(format!(
                "Needed ({kind}): {}",
                shown(&display(needed), source)
            ));
            if c.need_without_options() {
                parts.push(format!(
                    "Not put to the person: {}.",
                    super::content::NEED_WITHOUT_OPTIONS
                ));
            } else {
                for (i, o) in c.prompt_options().iter().enumerate() {
                    parts.push(option_line(o, i == 0, false, false, source));
                }
                parts.push(NEED_FREE_TEXT.to_string());
            }
        }
    }
    parts.push(format!(
        "Not settled here because: {}",
        shown(&display(&c.ground), source)
    ));
    if !c.waiting.is_empty() {
        let w: Vec<String> = c
            .waiting
            .iter()
            .map(|w| shown(&display(w), source))
            .collect();
        parts.push(format!("Waiting on it: {}", w.join(", ")));
    }
    if !c.unknown_keys.is_empty() {
        parts.push(unknown_line(&c.unknown_keys));
    }
    parts.join(PARAGRAPH)
}

/// The line a need's plain text ends its options with: the question tool
/// offers a free-text answer beside them, and a credential's value never
/// goes in it.
pub const NEED_FREE_TEXT: &str = "Or answer in your own words. A credential is supplied outside the prompt, never typed into it.";

/// Name `field` in an output's `untrusted` list. The list has to be there
/// already: without one this does nothing.
fn mark_untrusted(v: &mut Value, field: &str) {
    if let Some(list) = v.get_mut("untrusted").and_then(Value::as_array_mut) {
        list.push(json!(field));
    }
}

/// Add what the prompt's `questions` can't hold, since koto compares them
/// with the stored bytes: `commands`, the command of each question that
/// carries one, and `unknown_keys`, the stored keys this version doesn't
/// know, both by identity. Neither key is there when no question has any.
/// A command is given as it is stored, so what is copied is what was asked
/// about: the stored read refuses one holding anything but printable ASCII or
/// over its bound, and `untrusted` names it where another session wrote it.
fn set_beside(prompt: &mut Value, batch: &[&Item]) {
    let mut commands = serde_json::Map::new();
    let mut unknown = serde_json::Map::new();
    for i in batch {
        if let Some(c) = &i.content.command {
            commands.insert(i.identity.clone(), json!(c));
        }
        if !i.content.unknown_keys.is_empty() {
            unknown.insert(i.identity.clone(), unknown_json(&i.content));
        }
    }
    for (field, by_identity) in [("commands", commands), ("unknown_keys", unknown)] {
        if !by_identity.is_empty() {
            prompt[field] = Value::Object(by_identity);
            mark_untrusted(prompt, field);
        }
    }
}

/// The prompt input for one owner-addressed need: its stored question text
/// (the context, the problem and the question) with its stored options, each
/// saying what happens next and the first marked as the recommendation, in
/// the shape `render` prints. The question tool adds a free-text answer
/// itself. `None` when the item is not a need, or is a need stored before
/// needs carried options, which koto would refuse every answer to.
pub fn need_prompt(item: &Item) -> Option<Value> {
    if !matches!(item.content.body, Body::Need { .. }) || item.content.need_without_options() {
        return None;
    }
    let question = prompt_question(item, &item.content.prompt_options());
    let mut prompt = json!({
        "questions": [question],
        "identities": [item.identity],
        "text": text(item, Source::Stored),
    });
    set_beside(&mut prompt, &[item]);
    Some(json!({
        "v": 1,
        "prompts": [prompt],
        "requests": [],
        "held": [],
    }))
}

/// The whole render: prompts of at most four questions, in the order given,
/// needs as requests, and the identities held back. A question with the same
/// text as one already in the prompt starts the next one: the question tool
/// records replies by the text, so two with one text would share a reply.
pub fn render(items: &[Item], held: &[String], source: Source) -> Value {
    let mut prompts: Vec<Value> = Vec::new();
    let mut requests: Vec<Value> = Vec::new();
    let mut batch: Vec<&Item> = Vec::new();
    let flush = |batch: &mut Vec<&Item>, prompts: &mut Vec<Value>| {
        if batch.is_empty() {
            return;
        }
        let questions: Vec<Value> = batch
            .iter()
            .map(|i| match &i.content.body {
                Body::Options(o) => prompt_question(i, o),
                Body::Need { .. } => unreachable!("needs are never batched"),
            })
            .collect();
        let texts: Vec<String> = batch.iter().map(|i| text(i, source)).collect();
        let mut prompt = json!({
            "questions": questions,
            "identities": batch.iter().map(|i| i.identity.clone()).collect::<Vec<_>>(),
            "text": texts.join("\n\n\n"),
        });
        if source == Source::Untrusted {
            prompt["untrusted"] = json!(UNTRUSTED_PROMPT);
        }
        set_beside(&mut prompt, batch);
        prompts.push(prompt);
        batch.clear();
    };
    for item in items {
        match &item.content.body {
            Body::Options(_) => {
                let asked = item.content.question_text();
                if batch.iter().any(|i| i.content.question_text() == asked) {
                    flush(&mut batch, &mut prompts);
                }
                batch.push(item);
                if batch.len() == MAX_PER_PROMPT {
                    flush(&mut batch, &mut prompts);
                }
            }
            Body::Need { kind, needed, .. } => {
                let mut request = json!({
                    "identity": item.identity,
                    "header": item.header,
                    "need": kind,
                    "needed": shown(&display(needed), source),
                    "text": text(item, source),
                });
                if source == Source::Untrusted {
                    request["untrusted"] = json!(UNTRUSTED_REQUEST);
                }
                if let Some(cmd) = &item.content.command {
                    request["command"] = json!(cmd);
                    mark_untrusted(&mut request, "command");
                }
                if !item.content.unknown_keys.is_empty() {
                    request["unknown_keys"] = unknown_json(&item.content);
                    mark_untrusted(&mut request, "unknown_keys");
                }
                // As in `pending`: koto would refuse any answer to it.
                if item.content.need_without_options() {
                    request["unanswerable"] = json!(super::content::NEED_WITHOUT_OPTIONS);
                }
                requests.push(request);
            }
        }
    }
    flush(&mut batch, &mut prompts);
    json!({
        "v": 1,
        "prompts": prompts,
        "requests": requests,
        "held": held,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    // A need as shirabe stored it before needs carried options: no `options`
    // key. koto 0.55.0 and later refuse to store one, so the script suites
    // can only make it on an older koto; this keeps the path covered on any.
    const LEGACY_NEED: &str = "{\"context\":\"The release runs a host step.\",\"problem\":\"It needs sudo.\",\"ask\":\"Will you run it?\",\"question\":\"The release runs a host step.\\n\\nIt needs sudo.\\n\\nWill you run it?\",\"need\":\"reserved-step\",\"needed\":\"A sudo install on the host.\",\"ground\":\"reserved-step\",\"waiting\":[\"issue-12\"],\"label\":\"host step\"}";

    fn legacy() -> Item {
        Item {
            identity: "sid-raiser/000000000004".into(),
            session: "raiser".into(),
            header: "host step".into(),
            content: Content::from_stored(LEGACY_NEED.as_bytes()).unwrap(),
        }
    }

    #[test]
    fn a_need_stored_with_no_options_gets_no_prompt() {
        let item = legacy();
        assert!(item.content.need_without_options());
        assert!(need_prompt(&item).is_none());
    }

    #[test]
    fn a_need_stored_with_no_options_renders_as_an_unanswerable_request() {
        let out = render(&[legacy()], &[], Source::Stored);
        assert_eq!(out["prompts"], json!([]));
        let requests = out["requests"].as_array().unwrap();
        assert_eq!(requests.len(), 1, "{out}");
        assert_eq!(requests[0]["identity"], json!("sid-raiser/000000000004"));
        assert_eq!(requests[0]["need"], json!("reserved-step"));
        assert_eq!(
            requests[0]["unanswerable"],
            json!(crate::question::content::NEED_WITHOUT_OPTIONS)
        );
    }
}
