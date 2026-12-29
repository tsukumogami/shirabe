//! A small reader of shell commands: enough to tell that a command does one
//! plain thing, and to give up on every other.

use std::path::Path;

/// One command of plain words, with the files its input and output go to.
#[derive(Default)]
pub(super) struct Simple {
    pub words: Vec<String>,
    pub from: Option<String>,
    pub to: Option<String>,
}

/// Read `command` when it's one simple command: no list, no pipe, nothing in
/// it that runs another. `None` for whatever else, and for what this small
/// reader doesn't know.
pub(super) fn simple(command: &str, plugin: &Path) -> Option<Simple> {
    let mut out = Simple::default();
    let blank = [' ', '\t', '\n'];
    let mut chars = command.trim_matches(blank).chars().peekable();
    // What the next word is for.
    enum Next {
        Word,
        From,
        To,
        End,
    }
    let mut next = Next::Word;
    let mut end: Option<(String, bool)> = None;
    loop {
        loop {
            let mut ahead = chars.clone();
            match (ahead.next(), ahead.next()) {
                (Some(' ' | '\t'), _) => {}
                // The line goes on.
                (Some('\\'), Some('\n')) => {
                    chars.next();
                }
                _ => break,
            }
            chars.next();
        }
        match chars.peek() {
            None | Some('\n') => {
                chars.next();
                break;
            }
            Some('<') => {
                chars.next();
                next = Next::From;
                if chars.next_if_eq(&'<').is_some() {
                    chars.next_if_eq(&'-');
                    next = Next::End;
                }
                continue;
            }
            Some('>') => {
                chars.next();
                chars.next_if_eq(&'>');
                next = Next::To;
                continue;
            }
            Some(';' | '|' | '&' | '(' | ')' | '#') => return None,
            Some(_) => {}
        }
        let (word, quoted) = word(&mut chars, plugin)?;
        // `2>&1` and `2>/dev/null` add nothing to what's shown.
        if word == "2" && !quoted && chars.peek() == Some(&'>') {
            chars.next();
            let rest: String = std::iter::from_fn(|| {
                chars.next_if(|c| !c.is_whitespace() && !";|()<>".contains(*c))
            })
            .collect();
            if rest != "&1" && rest != "/dev/null" {
                return None;
            }
            continue;
        }
        match std::mem::replace(&mut next, Next::Word) {
            Next::Word if out.words.is_empty() && word.contains('=') => return None,
            Next::Word => out.words.push(word),
            Next::From if out.from.is_none() => out.from = Some(word),
            Next::To if out.to.is_none() => out.to = Some(word),
            Next::End if end.is_none() => end = Some((word, quoted)),
            _ => return None,
        }
    }
    if !matches!(next, Next::Word) {
        return None;
    }
    let rest: String = chars.collect();
    match end {
        None => rest.trim_matches(blank).is_empty().then_some(out),
        Some((end, quoted)) => {
            let closes = |l: &str| l.trim_start_matches('\t') == end;
            let mut lines = rest.split('\n');
            let mut body = lines.by_ref().take_while(|l| !closes(l));
            // Without quotes around the word, the shell runs what's in it.
            let plain = body.by_ref().all(|l| quoted || !l.contains(['$', '`']));
            body.for_each(drop);
            let closed = rest.split('\n').any(closes);
            (plain && closed && lines.all(|l| l.trim().is_empty())).then_some(out)
        }
    }
}

/// The next word of a shell command, and whether a part of it was quoted.
fn word(chars: &mut std::iter::Peekable<std::str::Chars>, plugin: &Path) -> Option<(String, bool)> {
    let mut out = String::new();
    let mut quoted = false;
    let mut double = false;
    loop {
        let Some(&c) = chars.peek() else {
            return (!double).then_some((out, quoted));
        };
        if !double && (" \t\n;|&()<>".contains(c)) {
            return Some((out, quoted));
        }
        // To the shell any other white space is a part of the word. Nobody
        // means that, so it's nothing this reader knows.
        if !double && c.is_whitespace() {
            return None;
        }
        chars.next();
        match c {
            '"' => {
                quoted = true;
                double = !double;
            }
            '\'' if !double => {
                quoted = true;
                loop {
                    match chars.next()? {
                        '\'' => break,
                        c => out.push(c),
                    }
                }
            }
            '\\' => match chars.next()? {
                '\n' => {}
                c if double && !"$`\"\\".contains(c) => {
                    out.push('\\');
                    out.push(c);
                }
                c => out.push(c),
            },
            '`' => return None,
            '$' => {
                let braces = chars.next_if_eq(&'{').is_some();
                let mut name = String::new();
                while let Some(c) = chars.next_if(|c| c.is_ascii_alphanumeric() || *c == '_') {
                    name.push(c);
                }
                if name.is_empty() || (braces && chars.next() != Some('}')) {
                    return None;
                }
                if name == "CLAUDE_PLUGIN_ROOT" {
                    out.push_str(&plugin.to_string_lossy());
                } else {
                    // No path has this in it, so nothing is taken for ours.
                    out.push('\0');
                }
            }
            c => out.push(c),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_one_plain_command_is_read_as_one() {
        let plugin = Path::new("/plugin");
        let words = |c: &str| simple(c, plugin).map(|s| s.words);
        let ours = Some(vec![
            "/plugin/scripts/fault-report.sh".to_string(),
            "check".into(),
        ]);
        assert_eq!(
            words("\"${CLAUDE_PLUGIN_ROOT}/scripts/fault-report.sh\" check"),
            ours
        );
        assert_eq!(
            words("$CLAUDE_PLUGIN_ROOT/scripts/fault-report.sh \\\n check 2>&1"),
            ours
        );
        assert_eq!(
            words("/plugin/scripts/fault-report.sh check <<'E'\na $(b)\nE\n"),
            ours
        );
        for more in [
            "a; b",
            "a | b",
            "a && b",
            "a & b",
            "a\nb",
            "a $(b)",
            "a `b`",
            "a \"$(b)\"",
            "(a)",
            "X=1 a",
            "a <<E\n$(b)\nE",
            "a <<'E'\nb\nE\nc",
            "a <<'E'\nb",
            "a <(b)",
            "a 'b",
            "a >",
            "a ${b:-$(c)}",
            "a 2>b",
            "a\u{a0}b",
            "a \u{a0} b",
            "a\r\n",
            "a \r b",
            "\u{3000}a",
        ] {
            assert!(words(more).is_none(), "{more}");
        }
        let to = simple("cat >/r/draft.md <<'E'\nx\nE", plugin).unwrap();
        assert_eq!(to.to.as_deref(), Some("/r/draft.md"));
    }
}
