//! Text a person sees, and text the free-text check matches.
//!
//! Every value in the store is agent-written, so a value can carry terminal
//! control sequences. [`strip`] removes them before a value is shown: C0
//! and C1 control characters and DEL, whole escape sequences (CSI, OSC
//! including links and window titles, the string sequences DCS, SOS, PM and
//! APC, and their single-byte C1 forms), bidirectional controls and
//! zero-width characters. A newline, carriage return or tab inside a value
//! becomes a space. [`cut`] strips first and then truncates on a character
//! boundary, so a shown value never holds half a sequence or half a
//! character. [`fold`] is what the free-text check compares: the stripped
//! text with fullwidth forms folded to ASCII and ASCII case folded.
//! [`has_control`] says whether a value holds a control character other
//! than a tab, which withholds a public free-text cell.

/// The ASCII mark a truncated value ends with.
pub const CUT_MARK: &str = "...";

const ESC: char = '\u{1b}';
const BEL: char = '\u{07}';
/// C1 forms: CSI, OSC, ST, and the string introducers DCS, SOS, PM, APC.
const C1_CSI: char = '\u{9b}';
const C1_OSC: char = '\u{9d}';
const C1_ST: char = '\u{9c}';
const C1_STRINGS: [char; 4] = ['\u{90}', '\u{98}', '\u{9e}', '\u{9f}'];

/// Whether `c` is a bidirectional control.
pub fn is_bidi_control(c: char) -> bool {
    matches!(
        c,
        '\u{061c}' | '\u{200e}' | '\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}'
    )
}

/// Whether `c` is a zero-width character.
pub fn is_zero_width(c: char) -> bool {
    matches!(
        c,
        '\u{200b}' | '\u{200c}' | '\u{200d}' | '\u{2060}' | '\u{feff}' | '\u{180e}'
    )
}

/// What a string sequence ends at.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Until {
    /// A CSI's final byte, `0x40..=0x7e`.
    Final,
    /// BEL or ST (`ESC \` or the C1 ST): an OSC.
    BelOrSt,
    /// ST only: DCS, SOS, PM and APC.
    St,
}

/// Skip a sequence's body from `chars`, up to and including its end.
fn skip(chars: &mut std::iter::Peekable<std::str::Chars<'_>>, until: Until) {
    while let Some(c) = chars.next() {
        match until {
            Until::Final if ('\u{40}'..='\u{7e}').contains(&c) => return,
            Until::BelOrSt if c == BEL || c == C1_ST => return,
            Until::St if c == C1_ST => return,
            Until::BelOrSt | Until::St if c == ESC => {
                if chars.peek() == Some(&'\\') {
                    chars.next();
                }
                return;
            }
            _ => {}
        }
    }
}

/// `value` with every control sequence, control character, bidirectional
/// control and zero-width character removed, and a newline, carriage return
/// or tab turned into a space.
pub fn strip(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    let mut chars = value.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '\n' | '\r' | '\t' => out.push(' '),
            ESC => match chars.next() {
                Some('[') => skip(&mut chars, Until::Final),
                Some(']') => skip(&mut chars, Until::BelOrSt),
                Some('P' | 'X' | '^' | '_') => skip(&mut chars, Until::St),
                // Intermediate bytes, then one final byte.
                Some(c) if ('\u{20}'..='\u{2f}').contains(&c) => {
                    while chars
                        .next_if(|c| ('\u{20}'..='\u{2f}').contains(c))
                        .is_some()
                    {}
                    chars.next();
                }
                // A two-character sequence, or a lone ESC at the end.
                _ => {}
            },
            C1_CSI => skip(&mut chars, Until::Final),
            C1_OSC => skip(&mut chars, Until::BelOrSt),
            c if C1_STRINGS.contains(&c) => skip(&mut chars, Until::St),
            c if c.is_control() || is_bidi_control(c) || is_zero_width(c) => {}
            c => out.push(c),
        }
    }
    out
}

/// Whether `value` holds a control or escape character other than a tab:
/// a C0 control (ESC, newline and carriage return among them), DEL, or a C1
/// control (U+0080 to U+009F).
///
/// The free-text check reads a value through [`fold`], which strips whole
/// escape sequences, payload included, while `--json` publishes the value
/// as written. A name inside an OSC link or a DCS payload would be read
/// away and then published. A public document withholds any free-text
/// value this is true of, so the text the check reads and the text the
/// document prints never differ by more than width, case, and the
/// bidirectional and zero-width characters `strip` drops.
pub fn has_control(value: &str) -> bool {
    value.chars().any(|c| c != '\t' && c.is_control())
}

/// `value` stripped, then cut to at most `max` characters followed by
/// [`CUT_MARK`] when it is longer.
pub fn cut(value: &str, max: usize) -> String {
    let stripped = strip(value);
    if stripped.chars().count() <= max {
        return stripped;
    }
    let mut out: String = stripped.chars().take(max).collect();
    out.push_str(CUT_MARK);
    out
}

/// `c` with a fullwidth form (U+FF01 to U+FF5E, and the ideographic space)
/// folded to its ASCII character: the part of NFKC that maps onto the
/// characters a name, a repository or a link is written in.
fn fold_width(c: char) -> char {
    match c {
        '\u{ff01}'..='\u{ff5e}' => char::from_u32(c as u32 - 0xff01 + 0x21).unwrap_or(c),
        '\u{3000}' => ' ',
        c => c,
    }
}

/// `value` as the free-text check compares it: stripped, fullwidth forms
/// folded to ASCII, and ASCII letters in lower case.
pub fn fold(value: &str) -> String {
    strip(value)
        .chars()
        .map(fold_width)
        .map(|c| c.to_ascii_lowercase())
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strip_removes_every_sequence_and_control_kind() {
        let hostile = "a\u{1b}[31mred\u{1b}[0m \
             \u{1b}]8;;https://evil.example\u{7}link\u{1b}]8;;\u{7} \
             \u{1b}]0;title\u{1b}\\ \
             \u{9b}1m c1 \u{7f}del \u{202e}rtl \u{200b}zw \
             \u{1b}Pdcs\u{1b}\\ \u{9d}osc\u{9c} x\ny\tz\rw";
        let s = strip(hostile);
        assert_eq!(s, "ared link   c1 del rtl zw   x y z w");
        for bad in [
            '\u{1b}', '\u{9b}', '\u{9d}', '\u{7f}', '\u{202e}', '\u{200b}', '\n', '\t',
        ] {
            assert!(!s.contains(bad), "{bad:?}");
        }
    }

    #[test]
    fn a_lone_or_unfinished_escape_takes_nothing_after_it_but_its_body() {
        assert_eq!(strip("ok\u{1b}"), "ok");
        assert_eq!(strip("ok\u{1b}[31"), "ok");
        assert_eq!(strip("ok\u{1b}]0;never ends"), "ok");
        assert_eq!(strip("a\u{1b}(Bb"), "ab");
        assert_eq!(strip("a\u{1b}7b"), "ab");
    }

    #[test]
    fn cut_strips_before_it_cuts_and_cuts_on_a_character_boundary() {
        // The escapes sit in the first 72 characters; stripped, the value
        // is 80 visible characters, so the cut lands on visible text.
        let mut long = String::new();
        for i in 0..8 {
            long.push_str(&format!("\u{1b}[3{i}m"));
            long.push_str("abcdefghi\u{202e}");
            long.push('é');
        }
        let shown = cut(&long, 72);
        assert_eq!(shown.chars().count(), 72 + CUT_MARK.len());
        assert!(shown.ends_with(CUT_MARK));
        assert!(!shown.contains('\u{1b}') && !shown.contains('\u{202e}'));
        assert!(!shown.contains("[3"), "half a sequence: {shown}");
        let visible: String = strip(&long).chars().take(72).collect();
        assert_eq!(shown, format!("{visible}{CUT_MARK}"));
        // A value that fits isn't marked.
        assert_eq!(cut("\u{1b}[1mshort\u{1b}[0m", 72), "short");
        // Multibyte characters count as one each.
        let wide = "é".repeat(80);
        assert_eq!(cut(&wide, 72), format!("{}{CUT_MARK}", "é".repeat(72)));
    }

    #[test]
    fn has_control_finds_every_control_but_a_tab() {
        for c in [
            '\u{0}', '\u{7}', '\n', '\r', '\u{1b}', '\u{1f}', '\u{7f}', '\u{80}', '\u{9f}',
        ] {
            assert!(has_control(&format!("a{c}b")), "{c:?}");
        }
        for v in [
            "a\tb",
            "plain",
            "",
            "a\u{a0}b",
            "a\u{200b}b",
            "a\u{202e}b",
            "\u{ff45}",
        ] {
            assert!(!has_control(v), "{v:?}");
        }
    }

    #[test]
    fn fold_removes_zero_width_and_folds_width_and_case() {
        assert_eq!(fold("Coord\u{200b}Inate"), "coordinate");
        assert_eq!(
            fold("\u{ff45}\u{ff58}\u{ff41}\u{ff4d}\u{ff50}\u{ff4c}\u{ff45}\u{ff0f}\u{ff29}nternal"),
            "example/internal"
        );
        assert_eq!(fold("A\u{3000}B"), "a b");
    }
}
