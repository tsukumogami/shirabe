//! Rendering stored questions into the question tool's input and a plain
//! text form.
//!
//! The output depends on the stored bytes, koto's `prompt_header` and whether
//! the session rendering it raised the question ([`Source`]) only: no time,
//! age, path or session name, so a session renders the same bytes after a
//! restart or a compaction, and every session the same `questions`. The `question` text and the option labels
//! are the stored bytes unchanged, which is what koto compares when the
//! owner's answer is recorded; `raise` has already refused anything those
//! fields could not carry. The plain `text` is made safe to print when the
//! question may come from another session ([`Source::Untrusted`]).

use serde_json::{json, Value};

use super::content::{
    display, full_description, standing_phrase, Body, Content, Opt, MAX_DESCRIPTION, NEXT_LEAD,
    PARAGRAPH, STANDING_PHRASE,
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
/// fit. What happens next is on a line of its own after the reason. A marked
/// option, or one that says what happens next, never reaches here too long:
/// `raise` refused it.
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
    /// with [`untrusted::text`], or in a prompt's `message` escaped and left
    /// whole with [`untrusted::whole`], except the command, which is shown as stored
    /// in a code block, while the frame around it (the lead of each line, the
    /// option phrases, the paragraph breaks) stays as written.
    Untrusted,
}

/// The fields of a prompt, and of a request, that carry text another
/// session wrote, as `render --person owner` names them in `untrusted`.
/// The prompt's `questions` stay the stored bytes, since koto checks the
/// owner's answer against them; `raise` refused anything they couldn't
/// carry, and the stored form is checked again when it is read.
pub const UNTRUSTED_PROMPT: [&str; 5] = [
    "message",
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
    // Each part on its own, so a long reason doesn't cut away what happens
    // next.
    let (reason, next) = o.parts();
    line.push_str(&shown(&display(reason), source));
    if let Some(next) = next {
        line.push(' ');
        line.push_str(NEXT_LEAD);
        line.push_str(&shown(&display(next), source));
    }
    line
}

/// [`shown`], but never cut: a part of the message the person reads before
/// they answer.
fn shown_whole(s: &str, source: Source) -> String {
    match source {
        Source::Stored => s.to_string(),
        Source::Untrusted => untrusted::whole(s),
    }
}

/// The line that names what a stored question doesn't say: a question raised
/// before options carried what happens next, or between sessions without it.
/// `None` when every option says it, and for a need with no options, whose
/// own line says what it lacks.
fn missing_line(c: &Content, source: Source) -> Option<String> {
    let labels = c.without_next();
    if labels.is_empty() {
        return None;
    }
    let named: Vec<String> = labels
        .iter()
        .map(|l| format!("\"{}\"", shown_whole(l, source)))
        .collect();
    Some(format!(
        "Not recorded: what happens next, for {}.",
        named.join(", ")
    ))
}

/// The last line of what is shown: the header that the message before a typed
/// answer has to name. It says nothing to the person, so it stands after
/// everything they read. koto finds it anywhere in the text shown before the
/// answer.
fn reference_line(item: &Item) -> String {
    format!("Reference: {}", item.header)
}

/// What the person reads before the prompt. It opens with the question
/// itself, then says what the question tool has no field for: what a need
/// asks for, what waits on the answer and why no session settles it, the
/// command, a reason the prompt had to cut, and each part the question lacks.
/// The context, the problem and the options are in the prompt itself and
/// aren't said twice. The label isn't shown: it's a key, not a sentence.
fn message(item: &Item, source: Source) -> String {
    let c = &item.content;
    let mut parts = vec![match source {
        Source::Stored => paragraph(&c.ask, source),
        Source::Untrusted => shown_whole(&display(&c.ask), source),
    }];
    if let Body::Need { needed, .. } = &c.body {
        parts.push(format!(
            "What is needed: {}",
            shown_whole(&display(needed), source)
        ));
    }
    parts.push(if c.waiting.is_empty() {
        "Waiting on it: nothing is named.".to_string()
    } else {
        let w: Vec<String> = c
            .waiting
            .iter()
            .map(|w| shown_whole(&display(w), source))
            .collect();
        format!("Waiting on it: {}", w.join(", "))
    });
    parts.push(format!(
        "Not settled by the session because: {}",
        shown_whole(&display(&c.ground), source)
    ));
    // A reason too long for the prompt is cut there, so it is whole here.
    for (i, o) in c.prompt_options().iter().enumerate() {
        let full = full_description(o, i == 0, c.standing || o.standing, c.ruled());
        if full.len() > MAX_DESCRIPTION {
            parts.push(format!(
                "{}, in full: {}",
                shown_whole(&display(&o.label), source),
                shown_whole(&display(&o.reason), source)
            ));
        }
    }
    if let Some(cmd) = &c.command {
        parts.push("Command:".to_string());
        parts.push(code_block(cmd));
    }
    if matches!(c.body, Body::Need { .. }) {
        parts.push(NEED_IN_PROMPT.to_string());
    }
    parts.extend(missing_line(c, source));
    if !c.unknown_keys.is_empty() {
        parts.push(unknown_line(&c.unknown_keys));
    }
    parts.push(reference_line(item));
    parts.join(PARAGRAPH)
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
    let standing = if c.standing { STANDING_PHRASE } else { "" };
    parts.push(format!("{standing}{}", paragraph(&c.ask, source)));
    parts.push(paragraph(&c.context, source));
    parts.push(paragraph(&c.problem, source));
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
        Body::Need { needed, .. } => {
            parts.push(format!(
                "What is needed: {}",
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
    parts.extend(missing_line(c, source));
    if !c.unknown_keys.is_empty() {
        parts.push(unknown_line(&c.unknown_keys));
    }
    parts.push(reference_line(item));
    parts.join(PARAGRAPH)
}

/// The line a need's plain text ends its options with: the question tool
/// offers a free-text answer beside them, and a credential's value never
/// goes in it.
pub const NEED_FREE_TEXT: &str = "Or answer in your own words. A credential is supplied outside the prompt, never typed into it.";
/// The same, before the prompt, where no option has been shown yet.
pub const NEED_IN_PROMPT: &str = "Choose an option in the prompt, or answer in your own words there. A credential is supplied outside the prompt, never typed into it.";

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
/// needs carried options, which koto would refuse every answer to. `source`
/// says how the plain text prints what its raiser wrote.
pub fn need_prompt(item: &Item, source: Source) -> Option<Value> {
    if !matches!(item.content.body, Body::Need { .. }) || item.content.need_without_options() {
        return None;
    }
    Some(json!({
        "v": 1,
        "prompts": [prompt_of(&[item], source)],
        "requests": [],
        "held": [],
    }))
}

/// One prompt holding every item of `batch`, in its order, with the message
/// shown beside it.
fn prompt_of(batch: &[&Item], source: Source) -> Value {
    let questions: Vec<Value> = batch
        .iter()
        .map(|i| prompt_question(i, &i.content.prompt_options()))
        .collect();
    let messages: Vec<String> = batch.iter().map(|i| message(i, source)).collect();
    let texts: Vec<String> = batch.iter().map(|i| text(i, source)).collect();
    let mut prompt = json!({
        "questions": questions,
        "identities": batch.iter().map(|i| i.identity.clone()).collect::<Vec<_>>(),
        "message": messages.join("\n\n\n"),
        "text": texts.join("\n\n\n"),
    });
    if source == Source::Untrusted {
        prompt["untrusted"] = json!(UNTRUSTED_PROMPT);
    }
    set_beside(&mut prompt, batch);
    prompt
}

/// The first prompt of `items`, which are all needs or all questions to
/// decide: as many from the front as one prompt holds, stopping before one
/// whose text is already in it, as [`render`] does. `None` for no items. The
/// caller leaves out a need stored without options.
pub fn first_prompt(items: &[Item], source: Source) -> Option<Value> {
    let mut batch: Vec<&Item> = Vec::new();
    for item in items.iter().take(MAX_PER_PROMPT) {
        let asked = item.content.question_text();
        if batch.iter().any(|i| i.content.question_text() == asked) {
            break;
        }
        batch.push(item);
    }
    (!batch.is_empty()).then(|| prompt_of(&batch, source))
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
        if !batch.is_empty() {
            prompts.push(prompt_of(batch, source));
            batch.clear();
        }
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

    /// A question stored as shirabe stores it, its first option's reason with
    /// what happens next when `next` is given.
    fn item(next: Option<&str>, more: &str) -> Item {
        let next = next.map_or(String::new(), |n| format!(" \\nWhat happens next: {n}"));
        let stored = format!(
            r#"{{"context":"The cache.","problem":"Two fit.","ask":"Which one?","question":"The cache.\n\nTwo fit.\n\nWhich one?","options":[{{"label":"SQLite","reason":"One file, no server.{next}"}},{{"label":"Postgres","reason":"The API runs on it.{next}"}}],"ground":"It adds a service.","waiting":["issue-12"],"label":"cache store"{more}}}"#
        );
        Item {
            identity: "sid-raiser/000000000005".into(),
            session: "raiser".into(),
            header: "cache store".into(),
            content: Content::from_stored(stored.as_bytes()).unwrap(),
        }
    }

    /// Every sentence shirabe puts around an ask's own words is held to the
    /// check `raise` makes of those words.
    #[test]
    fn shirabes_own_sentences_hold_no_word_a_person_cannot_look_up() {
        let mut ruled = item(Some("I set it up."), "");
        ruled.content.standing = true;
        if let Body::Options(opts) = &mut ruled.content.body {
            opts[0].rule = Some("The cache is one file".into());
        }
        let mut alone = item(Some("I set it up."), "");
        alone.content.waiting.clear();
        alone.content.command = Some("make migrate".into());
        alone.content.unknown_keys = vec!["urgency".into()];
        let mut long = item(None, "");
        if let Body::Options(opts) = &mut long.content.body {
            opts[0].reason = "One file. ".repeat(MAX_DESCRIPTION / 5);
        }
        let need = Item {
            content: Content::from_stored(
                LEGACY_NEED
                    .replace(
                        r#","ground""#,
                        r#","options":[{"label":"Done","reason":"I ran it."},{"label":"No","reason":"Skip it."}],"ground""#,
                    )
                    .as_bytes(),
            )
            .unwrap(),
            ..legacy()
        };
        let mut marked = item(None, "");
        marked.content.standing = true;
        let mut seen = String::new();
        for i in [&ruled, &marked, &alone, &long, &need, &legacy()] {
            let mut shown = vec![message(i, Source::Stored), text(i, Source::Stored)];
            let options = i.content.prompt_options();
            for (n, o) in options.iter().enumerate() {
                let marked = i.content.standing || o.standing;
                shown.push(description(o, n == 0, marked, i.content.ruled()));
            }
            for s in shown {
                let found = super::super::words::check([(String::new(), s.as_str())]);
                assert_eq!(found, [], "{s}");
                seen.push_str(&s);
            }
        }
        // Each sentence was there to be checked.
        for sentence in [
            STANDING_PHRASE,
            super::super::content::NO_RULE_PHRASE,
            super::super::content::RECOMMENDED_PHRASE,
            super::super::content::NEED_WITHOUT_OPTIONS,
            "This answer sets the standing rule \"",
            NEXT_LEAD,
            NEED_FREE_TEXT,
            NEED_IN_PROMPT,
            SHORTENED,
            ", in full: ",
            "What is needed: ",
            "Waiting on it: nothing is named.",
            "Not settled by the session because: ",
            "Not settled here because: ",
            "Not recorded: what happens next, for ",
            "Not shown: this ask also holds ",
            "Reference: ",
        ] {
            assert!(seen.contains(sentence), "{sentence}");
        }
    }

    fn message_of(item: Item, source: Source) -> String {
        let out = render(&[item], &[], source);
        out["prompts"][0]["message"].as_str().unwrap().to_string()
    }

    #[test]
    fn the_one_line_break_before_what_happens_next_reaches_the_prompt() {
        for source in [Source::Stored, Source::Untrusted] {
            let out = render(&[item(Some("I set it up."), "")], &[], source);
            assert_eq!(
                out["prompts"][0]["questions"][0]["options"][1]["description"],
                json!("The API runs on it. \nWhat happens next: I set it up.")
            );
        }
    }

    #[test]
    fn every_other_control_character_is_removed_from_a_description() {
        let o = |reason: &str| Opt {
            label: "a".into(),
            reason: reason.into(),
            rule: None,
            standing: false,
        };
        assert_eq!(
            description(
                &o("One\nfile\u{1b}[0m. \nWhat happens next: I\r set\tit\nup."),
                false,
                false,
                false
            ),
            "Onefile[0m. \nWhat happens next: I setitup."
        );
    }

    #[test]
    fn the_message_says_what_waits_why_and_the_command() {
        let with = item(Some("I set it up."), r#","command":"gh pr merge 12""#);
        assert_eq!(
            message_of(with, Source::Stored),
            "Which one?\n\nWaiting on it: issue-12\n\nNot settled by the session because: It adds a service.\n\nCommand:\n\n```\ngh pr merge 12\n```\n\nReference: cache store"
        );
    }

    #[test]
    fn the_message_says_so_when_nothing_is_named_as_waiting() {
        let mut alone = item(Some("I set it up."), "");
        alone.content.waiting.clear();
        let m = message_of(alone, Source::Stored);
        assert!(
            m.contains("\n\nWaiting on it: nothing is named.\n\n"),
            "{m}"
        );
    }

    #[test]
    fn a_question_with_no_next_names_each_option_that_lacks_it_and_fills_nothing_in() {
        let line = "Not recorded: what happens next, for \"SQLite\", \"Postgres\".";
        for source in [Source::Stored, Source::Untrusted] {
            let out = render(&[item(None, "")], &[], source);
            let prompt = &out["prompts"][0];
            for field in ["message", "text"] {
                assert!(prompt[field].as_str().unwrap().contains(line), "{prompt}");
            }
            assert_eq!(
                prompt["questions"][0]["options"][1]["description"],
                json!("The API runs on it.")
            );
            assert!(!message_of(item(Some("I set it up."), ""), source).contains("Not recorded"));
        }
    }

    #[test]
    fn another_sessions_message_is_escaped_named_and_not_cut() {
        let mut long = item(Some("I set it up."), "");
        long.content.ground = format!("<b>{}\u{202e}end", "x".repeat(untrusted::MAX_CHARS));
        let out = render(&[long], &[], Source::Untrusted);
        let prompt = &out["prompts"][0];
        let m = prompt["message"].as_str().unwrap();
        assert!(m.contains("\\<b\\>xxx"), "{m}");
        assert!(m.contains("x\\u{202e}end"), "{m}");
        assert!(!m.contains(untrusted::TRUNCATED), "{m}");
        assert_eq!(prompt["untrusted"][0], json!("message"));
    }

    #[test]
    fn a_long_reason_does_not_cut_what_happens_next_from_the_text() {
        let mut long = item(None, "");
        if let Body::Options(opts) = &mut long.content.body {
            opts[0].reason = format!(
                "{} \nWhat happens next: I set it up.",
                "x".repeat(untrusted::MAX_CHARS + 1)
            );
        }
        let out = render(&[long], &[], Source::Untrusted);
        let t = out["prompts"][0]["text"].as_str().unwrap();
        assert!(
            t.contains("[truncated] What happens next: I set it up."),
            "{t}"
        );
    }

    #[test]
    fn a_need_put_to_the_person_has_its_message_too() {
        let stored = LEGACY_NEED.replace(
            r#","ground""#,
            r#","options":[{"label":"Done","reason":"I ran it."},{"label":"No","reason":"Skip it."}],"ground""#,
        );
        let item = Item {
            content: Content::from_stored(stored.as_bytes()).unwrap(),
            ..legacy()
        };
        let out = need_prompt(&item, Source::Stored).unwrap();
        let m = out["prompts"][0]["message"].as_str().unwrap();
        assert!(m.contains("What is needed: A sudo install on the host."));
        assert!(m.contains("for \"Done\", \"No\"."), "{m}");
        assert!(m.contains(NEED_IN_PROMPT), "{m}");
        assert!(!m.contains(NEED_FREE_TEXT), "{m}");
    }

    #[test]
    fn a_need_stored_with_no_options_gets_no_prompt() {
        let item = legacy();
        assert!(item.content.need_without_options());
        assert!(need_prompt(&item, Source::Stored).is_none());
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
