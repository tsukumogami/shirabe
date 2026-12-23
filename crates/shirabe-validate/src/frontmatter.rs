//! YAML frontmatter parser with per-key line-number reconstruction.
//!
//! Uses `saphyr`'s `MarkedYamlOwned` API to read the document mapping
//! with per-node `Span` markers. The `parse_yaml_fields` function
//! produces a `HashMap<String, FieldValue { value, line }>` directly
//! analogous to the Go `internal/validate.parseYAMLFields`.
//!
//! ## Backstop: saphyr-parser SpannedEventReceiver
//!
//! saphyr is pre-1.0 (0.0.x version line) and the higher-level API
//! may shift between patch releases. If the pinned saphyr version's
//! `MarkedYamlOwned` / `Span` surface drifts more than cosmetically
//! from what `parse_yaml_fields` expects, the implementation should
//! drop to the lower-level `saphyr-parser` crate's `SpannedEventReceiver`
//! and walk events (`StreamStart`, `MappingStart`, `Scalar`) directly,
//! recovering per-key positions from event markers. This is roughly
//! +40 LOC of code but uses only stable parser-level primitives.
//!
//! If the backstop fires, `Cargo.toml` swaps `saphyr` for
//! `saphyr-parser`. The public surface of this module is unchanged.
//!
//! See DESIGN Decision 1 (§"YAML parser with per-key line numbers")
//! and §"YAML field-to-line reconstruction (the flagged technical risk)".

use std::collections::HashMap;
use std::fmt;
use std::fs;
use std::io;
use std::path::Path;

use saphyr::{MarkedYamlOwned, YamlDataOwned, YamlLoader};
use saphyr_parser::{BufferedInput, Parser};

use crate::doc::{Doc, FieldEntries, FieldValue, Section};

/// Errors produced by the frontmatter parser and its helpers.
///
/// The variants are hand-rolled (no `thiserror`) per DESIGN Decision 4
/// to keep the future crates.io boundary free of derive-macro leakage.
#[derive(Debug)]
pub enum ParseError {
    /// File I/O failed.
    Io(io::Error),
    /// YAML parsing failed inside the frontmatter block.
    Yaml(String),
    /// An opening `---` was found but no closing `---` matched.
    Unclosed(usize),
}

impl fmt::Display for ParseError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io(e) => write!(f, "io error: {}", e),
            Self::Yaml(msg) => write!(f, "yaml error: {}", msg),
            Self::Unclosed(line) => write!(
                f,
                "unclosed frontmatter: opening --- at line {} has no closing ---",
                line
            ),
        }
    }
}

impl std::error::Error for ParseError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Io(e) => Some(e),
            _ => None,
        }
    }
}

impl From<io::Error> for ParseError {
    fn from(value: io::Error) -> Self {
        Self::Io(value)
    }
}

/// Read a Markdown file, extract YAML frontmatter and `## ` headings,
/// and return a `Doc` with absolute 1-indexed line numbers.
pub fn parse_doc<P: AsRef<Path>>(path: P) -> Result<Doc, ParseError> {
    let path = path.as_ref();
    let data = fs::read(path).map_err(|e| {
        ParseError::Io(io::Error::new(
            e.kind(),
            format!("read {}: {}", path.display(), e),
        ))
    })?;
    parse_doc_bytes(&path.display().to_string(), &data)
}

/// Testable core of [`parse_doc`].
///
/// `path` is preserved verbatim into `Doc.path` for downstream error
/// messages; it is not opened or accessed in any way.
pub fn parse_doc_bytes(path: &str, data: &[u8]) -> Result<Doc, ParseError> {
    let split = split_frontmatter(data);
    let (fm_bytes, fm_start_line, body_start_line) = match split {
        Ok(parts) => parts,
        Err(SplitError::NoFrontmatter) => {
            // No frontmatter is not an error - just an empty field map.
            let mut doc = Doc {
                path: path.to_string(),
                schema: String::new(),
                status: String::new(),
                fields: HashMap::new(),
                sections: Vec::new(),
                body: Vec::new(),
                body_start_line: 1,
            };
            let (sections, body) = scan_body(data, 1);
            doc.sections = sections;
            doc.body = body;
            return Ok(doc);
        }
        Err(SplitError::Unclosed(line)) => return Err(ParseError::Unclosed(line)),
    };

    let fields = parse_yaml_fields(&fm_bytes, fm_start_line)?;

    let schema = fields
        .get("schema")
        .map(|fv| fv.value.clone())
        .unwrap_or_default();
    let status = fields
        .get("status")
        .map(|fv| fv.value.clone())
        .unwrap_or_default();

    let body_data = body_after_line(data, body_start_line);
    let (sections, body) = scan_body(&body_data, body_start_line);

    Ok(Doc {
        path: path.to_string(),
        schema,
        status,
        fields,
        sections,
        body,
        body_start_line,
    })
}

/// Internal error type for `split_frontmatter`. Translated to either
/// `ParseError::Unclosed` or the no-frontmatter branch in
/// `parse_doc_bytes`.
#[derive(Debug)]
enum SplitError {
    NoFrontmatter,
    Unclosed(usize),
}

/// Find the `---` delimiters and return the YAML bytes, the 1-indexed
/// line number of the line after the opening `---`, and the 1-indexed
/// line number of the first body line after the closing `---`.
fn split_frontmatter(data: &[u8]) -> Result<(Vec<u8>, usize, usize), SplitError> {
    let text = String::from_utf8_lossy(data);
    let mut fm_lines: Vec<&str> = Vec::new();
    let mut line_num: usize = 0;
    let mut open_line: Option<usize> = None;

    for line in split_lines(&text) {
        line_num += 1;

        if open_line.is_none() {
            if line == "---" {
                open_line = Some(line_num);
            } else if !line.trim().is_empty() {
                // Non-blank first line before --- means no frontmatter.
                return Err(SplitError::NoFrontmatter);
            }
            continue;
        }

        // A `---` followed by a blank line is a thematic break, not a
        // frontmatter opener: YAML frontmatter always has a key on the
        // line after the delimiter. Without this, a document opening with
        // a horizontal rule has everything up to the next `---` consumed
        // as frontmatter and never checked, while the file reports
        // success. Content that is never checked while the run reports
        // success is the failure mode this validator exists to end, so it
        // is not acceptable at the frontmatter boundary either.
        if fm_lines.is_empty() && line.trim().is_empty() {
            return Err(SplitError::NoFrontmatter);
        }

        if line == "---" {
            let fm_start_line = open_line.unwrap() + 1;
            let body_start_line = line_num + 1;
            let mut buf = fm_lines.join("\n");
            buf.push('\n');
            return Ok((buf.into_bytes(), fm_start_line, body_start_line));
        }
        fm_lines.push(line);
    }

    match open_line {
        None => Err(SplitError::NoFrontmatter),
        Some(line) => Err(SplitError::Unclosed(line)),
    }
}

/// Decode a YAML mapping using `MarkedYamlOwned` for per-key line
/// numbers, then offset each key's line by `(fm_start_line - 1)` to
/// produce absolute file positions.
fn parse_yaml_fields(
    fm_bytes: &[u8],
    fm_start_line: usize,
) -> Result<HashMap<String, FieldValue>, ParseError> {
    let yaml_str = std::str::from_utf8(fm_bytes).map_err(|e| ParseError::Yaml(e.to_string()))?;

    // Load with `early_parse(false)` so every scalar keeps its ORIGINAL
    // source token in the `Representation` variant rather than being parsed
    // into a typed `Scalar`. This mirrors Go's `yaml.Node.Value`, which
    // always carries the as-written text. Without it, saphyr would
    // canonicalize typed scalars (`1.50` -> `1.5`, `0x1F` -> `31`) and the
    // FC02/FC03 annotation bytes would diverge from the Go baseline.
    // See DESIGN Decision 1 (§"Typed-scalar preservation").
    let mut loader = YamlLoader::<MarkedYamlOwned>::default();
    loader.early_parse(false);
    let mut parser = Parser::new(BufferedInput::new(yaml_str.chars()));
    parser
        .load(&mut loader, true)
        .map_err(|e| ParseError::Yaml(e.to_string()))?;
    let docs = loader.into_documents();

    let mut fields: HashMap<String, FieldValue> = HashMap::new();

    let Some(root) = docs.into_iter().next() else {
        return Ok(fields);
    };

    // Anything other than a mapping at the document root yields an
    // empty map - matches the Go implementation's behavior for
    // non-mapping roots.
    let Some(mapping) = root.data.as_mapping() else {
        return Ok(fields);
    };

    // `Span.start.line()` is 1-indexed within the YAML input string.
    // `fm_start_line` is the 1-indexed absolute line of the YAML
    // input's first line in the source file.
    let offset = fm_start_line.saturating_sub(1);

    // Every top-level key's 1-indexed line within the YAML input, sorted, so
    // each value's source span can run up to the key after it.
    let source: Vec<&str> = split_lines(yaml_str).collect();
    let mut key_lines: Vec<usize> = mapping
        .iter()
        .map(|(key_node, _)| key_node.span.start.line())
        .collect();
    key_lines.sort_unstable();

    for (key_node, val_node) in mapping.iter() {
        let Some(key) = scalar_source_text(&key_node.data) else {
            continue;
        };
        let relative_line = key_node.span.start.line();
        let absolute_line = relative_line + offset;
        let source_lines = Some(value_source_lines(&source, relative_line, &key_lines));
        let literal_block = Some(value_is_literal_block(&source, relative_line));
        let entries = field_entries(&val_node.data);
        // `value` is the scalar text for a scalar and the empty string for
        // every other shape - unchanged from before entries existed, because
        // the cross-implementation parity gate compares these bytes.
        let value = match &entries {
            FieldEntries::Scalar(text) => text.clone(),
            FieldEntries::Sequence(_) | FieldEntries::Other => String::new(),
        };
        fields.insert(
            key,
            FieldValue {
                value,
                line: absolute_line,
                entries,
                source_lines,
                literal_block,
            },
        );
    }

    Ok(fields)
}

/// The non-blank source lines a top-level key's value occupies; see
/// [`FieldValue::source_lines`].
///
/// `source` is the frontmatter text split into lines, `key_line` the key's
/// 1-indexed line within it and `key_lines` every top-level key's line,
/// sorted. The value runs from the key's own line up to the line before the
/// next key, or to the end of the frontmatter for the last key.
///
/// The key's own line counts when the text after the key's colon is a value
/// rather than nothing, a comment, or a block-scalar header (`|` or `>` with
/// optional chomping and indentation indicators). The colon is the first one
/// on the line, which holds for every key a check reads by name.
fn value_source_lines(source: &[&str], key_line: usize, key_lines: &[usize]) -> usize {
    let Some(own) = key_line.checked_sub(1).and_then(|i| source.get(i)) else {
        return 0;
    };
    let after_colon = own.split_once(':').map(|(_, rest)| rest).unwrap_or("");
    let inline = after_colon.trim();
    let inline_is_value =
        !inline.is_empty() && !inline.starts_with('#') && !is_block_scalar_header(inline);

    let next_key = key_lines
        .iter()
        .copied()
        .find(|&line| line > key_line)
        .unwrap_or(source.len() + 1);
    let continuation = source
        .iter()
        .take(next_key.saturating_sub(1))
        .skip(key_line)
        .filter(|line| !line.trim().is_empty() && !line.starts_with('#'))
        .count();

    usize::from(inline_is_value) + continuation
}

/// Whether a top-level key's value is written as a literal block scalar; see
/// [`FieldValue::literal_block`].
///
/// `source` and `key_line` are as for [`value_source_lines`]. The text after
/// the key's colon, trimmed, must be a block-scalar header that opens with
/// `|`, so `|`, `|-`, `|+`, `|2` and `| # note` qualify and a folded `>`
/// header or a plain value does not.
fn value_is_literal_block(source: &[&str], key_line: usize) -> bool {
    let Some(own) = key_line.checked_sub(1).and_then(|i| source.get(i)) else {
        return false;
    };
    let after_colon = own.split_once(':').map(|(_, rest)| rest).unwrap_or("");
    let header = after_colon.trim();
    header.starts_with('|') && is_block_scalar_header(header)
}

/// Whether `text` (trimmed) is a block-scalar header: `|` or `>`, then at
/// most one chomping indicator and one indentation digit in either order,
/// then optionally whitespace and a comment.
fn is_block_scalar_header(text: &str) -> bool {
    let Some(rest) = text.strip_prefix('|').or_else(|| text.strip_prefix('>')) else {
        return false;
    };
    let indicators = match rest.find(char::is_whitespace) {
        Some(i) => {
            let tail = rest[i..].trim_start();
            if !tail.is_empty() && !tail.starts_with('#') {
                return false;
            }
            &rest[..i]
        }
        None => rest,
    };
    let chomping = indicators
        .chars()
        .filter(|c| matches!(c, '+' | '-'))
        .count();
    let digits = indicators.chars().filter(char::is_ascii_digit).count();
    chomping + digits == indicators.chars().count() && chomping <= 1 && digits <= 1
}

/// Decompose a value node into entries, preserving written order.
///
/// A scalar yields exactly one entry holding its whole text - it is never
/// split on newlines, so a `problem: |` block scalar stays one value. A
/// sequence yields one entry per item, block and flow syntax alike,
/// including the single-item and empty cases. Anything else is `Other`,
/// which stays distinct from an empty sequence because the two are
/// different authoring mistakes.
///
/// Entries carry each item's ORIGINAL source text for the same reason
/// [`scalar_source_text`] does: the loader runs `early_parse(false)` so
/// `1.50` reaches a reader as `1.50` rather than canonicalized to `1.5`.
fn field_entries(data: &YamlDataOwned<MarkedYamlOwned>) -> FieldEntries {
    match data {
        YamlDataOwned::Representation(..) | YamlDataOwned::Value(_) => {
            FieldEntries::Scalar(entry_text(data))
        }
        YamlDataOwned::Sequence(items) => {
            FieldEntries::Sequence(items.iter().map(|item| entry_text(&item.data)).collect())
        }
        _ => FieldEntries::Other,
    }
}

/// One entry's source text, with the trailing newline a block scalar
/// carries stripped. A non-scalar node yields the empty string, which keeps
/// a nested sequence or mapping in its author-written position.
fn entry_text(data: &YamlDataOwned<MarkedYamlOwned>) -> String {
    scalar_source_text(data)
        .unwrap_or_default()
        .trim_end_matches('\n')
        .to_string()
}

/// Return a scalar node's ORIGINAL source text, or `None` for non-scalar
/// nodes (mappings, sequences).
///
/// Because the loader runs with `early_parse(false)`, every scalar arrives
/// as `YamlDataOwned::Representation(source_text, ..)` carrying the exact
/// as-written token (`1.50`, `0x1F`, `TRUE`, a block-scalar's folded
/// content, etc.). This matches Go's `yaml.Node.Value`, which preserves the
/// source token, so the FC02/FC03 annotation bytes stay identical. The
/// `Value(String)` arm is a defensive fallback in case a node is already a
/// parsed string (it never fires under `early_parse(false)`).
///
/// Per DESIGN Decision 1 (§"Typed-scalar preservation"): reconstructing
/// from the parsed typed value (`i.to_string()`, `f.to_string()`) would
/// canonicalize the token and diverge from the Go baseline; the parity
/// fixture catches that divergence.
fn scalar_source_text(data: &YamlDataOwned<MarkedYamlOwned>) -> Option<String> {
    match data {
        YamlDataOwned::Representation(text, _, _) => Some(text.clone()),
        YamlDataOwned::Value(scalar) => scalar.as_str().map(str::to_string),
        _ => None,
    }
}

/// Return all bytes from the given 1-indexed start line onward.
fn body_after_line(data: &[u8], start_line: usize) -> Vec<u8> {
    if start_line <= 1 {
        return data.to_vec();
    }
    let text = String::from_utf8_lossy(data);
    let mut buf = String::new();
    for (i, line) in split_lines(&text).enumerate() {
        let line_num = i + 1;
        if line_num >= start_line {
            buf.push_str(line);
            buf.push('\n');
        }
    }
    buf.into_bytes()
}

/// Extract `## ` headings and raw body lines from body bytes,
/// offsetting line numbers by `body_start_line`.
fn scan_body(data: &[u8], body_start_line: usize) -> (Vec<Section>, Vec<String>) {
    let mut sections: Vec<Section> = Vec::new();
    let mut body_lines: Vec<String> = Vec::new();
    let text = String::from_utf8_lossy(data);
    let mut line_num = body_start_line.saturating_sub(1);
    for line in split_lines(&text) {
        line_num += 1;
        body_lines.push(line.to_string());
        if let Some(name) = line.strip_prefix("## ") {
            sections.push(Section {
                name: name.to_string(),
                line: line_num,
            });
        }
    }
    (sections, body_lines)
}

/// Iterator over the lines of `text`, matching Go `bufio.Scanner` semantics:
/// strip the trailing `\n` (and `\r\n`), do not yield a final empty line
/// when input ends with `\n`.
fn split_lines(text: &str) -> impl Iterator<Item = &str> {
    let trimmed = text.strip_suffix('\n').unwrap_or(text);
    if trimmed.is_empty() && text.is_empty() {
        // Empty input produces no lines.
        return SplitLines::Empty;
    }
    SplitLines::Lines(trimmed.split('\n'))
}

enum SplitLines<'a> {
    Empty,
    Lines(std::str::Split<'a, char>),
}

impl<'a> Iterator for SplitLines<'a> {
    type Item = &'a str;

    fn next(&mut self) -> Option<Self::Item> {
        match self {
            Self::Empty => None,
            Self::Lines(it) => it
                .next()
                .map(|line| line.strip_suffix('\r').unwrap_or(line)),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // ---- ParseDocBytes table cases (ported from frontmatter_test.go) ----

    #[test]
    fn parse_doc_bytes_full_doc_with_schema_and_status() {
        let input =
            "---\nschema: design/v1\nstatus: Proposed\n---\n\n# Title\n\n## Status\n\nProposed\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(doc.schema, "design/v1");
        assert_eq!(doc.status, "Proposed");
        assert_eq!(doc.fields.get("schema").map(|fv| fv.line), Some(2));
        assert_eq!(doc.fields.get("status").map(|fv| fv.line), Some(3));
        let names: Vec<&str> = doc.sections.iter().map(|s| s.name.as_str()).collect();
        assert_eq!(names, vec!["Status"]);
    }

    #[test]
    fn parse_doc_bytes_no_frontmatter() {
        let input = "# Title\n\n## Status\n\nProposed\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert!(
            doc.fields.is_empty(),
            "expected no fields, got {:?}",
            doc.fields
        );
        let names: Vec<&str> = doc.sections.iter().map(|s| s.name.as_str()).collect();
        assert_eq!(names, vec!["Status"]);
    }

    #[test]
    fn parse_doc_bytes_unclosed_frontmatter() {
        let input = "---\nschema: design/v1\n";
        let err = parse_doc_bytes("test.md", input.as_bytes()).expect_err("expected error");
        assert!(
            matches!(err, ParseError::Unclosed(_)),
            "expected Unclosed, got {:?}",
            err
        );
    }

    #[test]
    fn parse_doc_bytes_malformed_yaml() {
        let input = "---\nkey: [unclosed\n---\n";
        let err = parse_doc_bytes("test.md", input.as_bytes()).expect_err("expected error");
        assert!(
            matches!(err, ParseError::Yaml(_)),
            "expected Yaml, got {:?}",
            err
        );
    }

    #[test]
    fn parse_doc_bytes_block_scalar_value() {
        let input = "---\nstatus: Proposed\nproblem: |\n  This is a\n  block scalar.\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(doc.status, "Proposed");
        assert_eq!(doc.fields.get("status").map(|fv| fv.line), Some(2));
        assert_eq!(doc.fields.get("problem").map(|fv| fv.line), Some(3));
    }

    #[test]
    fn parse_doc_bytes_multiple_headings_with_line_numbers() {
        let input = "---\nstatus: Active\n---\n\n## Context\n\nbody\n\n## Decision\n\nbody\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(doc.status, "Active");
        let names: Vec<&str> = doc.sections.iter().map(|s| s.name.as_str()).collect();
        assert_eq!(names, vec!["Context", "Decision"]);
    }

    #[test]
    fn parse_doc_bytes_heading_detection_only_hash_hash_prefix() {
        let input =
            "---\nstatus: Active\n---\n\n### Not a section\n## Is a section\n#### Also not\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(doc.status, "Active");
        let names: Vec<&str> = doc.sections.iter().map(|s| s.name.as_str()).collect();
        assert_eq!(names, vec!["Is a section"]);
    }

    #[test]
    fn parse_doc_bytes_empty_frontmatter() {
        let input = "---\n---\n\n## Status\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        // wantNoFM is false in the Go test; sections must still pick up "Status".
        let names: Vec<&str> = doc.sections.iter().map(|s| s.name.as_str()).collect();
        assert_eq!(names, vec!["Status"]);
    }

    // ---- Direct ports of TestSplitFrontmatter_LineNumbers and TestParseDocBytes_BodyLines ----

    #[test]
    #[test]
    fn leading_thematic_break_is_not_frontmatter() {
        // A `---` followed by a blank line is a horizontal rule. Treating
        // it as a frontmatter opener consumed every line up to the next
        // `---`, so that content was never checked while the file
        // reported success.
        let input = "---\n\nA paragraph.\n\n---\n\nAnother.\n";
        let doc = parse_doc_bytes("t.md", input.as_bytes()).expect("parses");
        assert_eq!(doc.body_start_line, 1, "body starts at line 1");
        assert!(
            doc.body.iter().any(|l| l.contains("A paragraph")),
            "content between thematic breaks must reach the body; got {:?}",
            doc.body
        );
    }

    #[test]
    fn real_frontmatter_still_parses() {
        let input = "---\nschema: design/v1\nstatus: Proposed\n---\nbody\n";
        let doc = parse_doc_bytes("t.md", input.as_bytes()).expect("parses");
        assert_eq!(doc.schema, "design/v1");
        assert_eq!(doc.status, "Proposed");
        assert_eq!(doc.body_start_line, 5);
    }

    fn split_frontmatter_line_numbers() {
        let input = "---\nschema: design/v1\nstatus: Proposed\n---\nbody\n";
        let (_, fm_start, body_start) = split_frontmatter(input.as_bytes()).expect("split ok");
        assert_eq!(fm_start, 2);
        assert_eq!(body_start, 5);
    }

    #[test]
    fn parse_doc_bytes_body_lines() {
        let input = "---\nstatus: Active\n---\n\nsome body\nmore body\n";
        let doc = parse_doc_bytes("x.md", input.as_bytes()).expect("parse ok");
        let combined = doc.body.join("\n");
        assert!(
            combined.contains("some body"),
            "body missing 'some body': {:?}",
            combined
        );
    }

    // ---- Typed-scalar invariant (DESIGN Decision 1, lines 834-848) ----

    // ---- Sequence entries (PLAN issue 1, DESIGN Decision 1) ----

    /// The entries of `key`, or a panic naming what shape came back instead.
    fn seq_entries(doc: &Doc, key: &str) -> Vec<String> {
        match &doc.fields.get(key).expect("field missing").entries {
            FieldEntries::Sequence(items) => items.clone(),
            other => panic!("expected a sequence for {}, got {:?}", key, other),
        }
    }

    #[test]
    fn parse_doc_bytes_block_sequence_entries_in_written_order() {
        let input = "---\nupstream:\n  - docs/a.md\n  - docs/b.md\n  - docs/c.md\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(
            seq_entries(&doc, "upstream"),
            vec!["docs/a.md", "docs/b.md", "docs/c.md"]
        );
        assert_eq!(doc.fields["upstream"].line, 2, "line is the key's line");
    }

    #[test]
    fn parse_doc_bytes_flow_sequence_entries_in_written_order() {
        let input = "---\nupstream: [docs/a.md, docs/b.md]\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(
            seq_entries(&doc, "upstream"),
            vec!["docs/a.md", "docs/b.md"]
        );
    }

    #[test]
    fn parse_doc_bytes_single_entry_sequence_is_still_a_sequence() {
        for input in [
            "---\nupstream:\n  - docs/a.md\n---\n",
            "---\nupstream: [docs/a.md]\n---\n",
        ] {
            let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
            assert_eq!(
                seq_entries(&doc, "upstream"),
                vec!["docs/a.md"],
                "{}",
                input
            );
        }
    }

    #[test]
    fn parse_doc_bytes_sequence_value_stays_the_empty_string() {
        // The FC02/FC03 annotation bytes are built from `value`, and the
        // cross-implementation parity gate compares them byte-for-byte.
        let input = "---\nupstream:\n  - docs/a.md\n  - docs/b.md\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(doc.fields["upstream"].value, "");
    }

    #[test]
    fn parse_doc_bytes_sequence_entries_are_not_special_cased_to_upstream() {
        let input = "---\nreviewers:\n  - ana\n  - bo\nlabels: [x, y]\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(seq_entries(&doc, "reviewers"), vec!["ana", "bo"]);
        assert_eq!(seq_entries(&doc, "labels"), vec!["x", "y"]);
        assert_eq!(doc.fields["reviewers"].value, "");
        assert_eq!(doc.fields["labels"].value, "");
    }

    #[test]
    fn parse_doc_bytes_block_scalar_is_one_entry_not_many() {
        // Splitting a scalar on newlines would make every `problem: |` prose
        // block parse as a many-entry list.
        let input = "---\nproblem: |\n  first line\n  second line\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        let fv = doc.fields.get("problem").expect("problem missing");
        assert_eq!(
            fv.entries,
            FieldEntries::Scalar("first line\nsecond line".to_string())
        );
        assert_eq!(fv.value, "first line\nsecond line");
    }

    #[test]
    fn parse_doc_bytes_plain_scalar_is_one_entry() {
        let input = "---\nupstream: docs/a.md\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(
            doc.fields["upstream"].entries,
            FieldEntries::Scalar("docs/a.md".to_string())
        );
    }

    #[test]
    fn parse_doc_bytes_empty_sequence_scalar_and_mapping_stay_distinct() {
        let input =
            "---\nempty_seq: []\nnull_scalar:\nquoted_empty: \"\"\nmapping:\n  key: value\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(
            doc.fields["empty_seq"].entries,
            FieldEntries::Sequence(Vec::new())
        );
        // A null node arrives as the source token `~`, which is what `value`
        // has always held for a valueless key.
        assert_eq!(
            doc.fields["null_scalar"].entries,
            FieldEntries::Scalar("~".to_string())
        );
        assert_eq!(
            doc.fields["quoted_empty"].entries,
            FieldEntries::Scalar(String::new())
        );
        assert_eq!(doc.fields["mapping"].entries, FieldEntries::Other);
        // Every shape keeps today's scalar value.
        assert_eq!(doc.fields["empty_seq"].value, "");
        assert_eq!(doc.fields["null_scalar"].value, "~");
        assert_eq!(doc.fields["quoted_empty"].value, "");
        assert_eq!(doc.fields["mapping"].value, "");
    }

    #[test]
    fn parse_doc_bytes_sequence_entries_keep_original_scalar_tokens() {
        // Same invariant as `scalar_source_text`: the loader runs
        // `early_parse(false)` so `1.50` does not canonicalize to `1.5`.
        let input = "---\nversions:\n  - 1.50\n  - 0x1F\n  - TRUE\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(seq_entries(&doc, "versions"), vec!["1.50", "0x1F", "TRUE"]);
    }

    #[test]
    fn parse_doc_bytes_quoted_sequence_entries_lose_their_quotes() {
        let input = "---\nupstream:\n  - \"docs/a.md\"\n  - 'docs/b.md'\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(
            seq_entries(&doc, "upstream"),
            vec!["docs/a.md", "docs/b.md"]
        );
    }

    #[test]
    fn parse_doc_bytes_blank_sequence_entry_is_kept_in_position() {
        let input = "---\nupstream:\n  - docs/a.md\n  -\n  - \"\"\n  - docs/d.md\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        // The null item arrives as `~`, the quoted-empty one as the empty
        // string; neither collapses the entry list.
        assert_eq!(
            seq_entries(&doc, "upstream"),
            vec!["docs/a.md", "~", "", "docs/d.md"]
        );
    }

    #[test]
    fn parse_doc_bytes_typed_integer_field() {
        // plan/v1 frontmatter includes `issue_count: 42` as a typed integer.
        // saphyr's `as_str()` returns None on integers, so the value
        // extraction MUST coerce the typed scalar to its string form.
        let input = "---\nschema: plan/v1\nstatus: Active\nissue_count: 42\n---\n\n## Status\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        let fv = doc.fields.get("issue_count").expect("issue_count missing");
        assert_eq!(fv.value, "42", "typed integer must coerce to string");
        assert_eq!(fv.line, 4, "issue_count is on line 4");
    }

    fn source_lines(input: &str, key: &str) -> Option<usize> {
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        doc.fields.get(key).and_then(|fv| fv.source_lines)
    }

    #[test]
    fn source_lines_counts_a_block_to_the_next_key_skipping_blanks() {
        let input = "---\nproblem: |\n  one\n\n  two\n  three\nnext: x\n---\n";
        assert_eq!(source_lines(input, "problem"), Some(3));
        assert_eq!(source_lines(input, "next"), Some(1));
    }

    #[test]
    fn source_lines_counts_a_folded_block_as_written() {
        let input = "---\nproblem: >-\n  one\n  two\n  three\n---\n";
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        assert_eq!(doc.fields["problem"].value, "one two three");
        assert_eq!(doc.fields["problem"].source_lines, Some(3));
    }

    #[test]
    fn source_lines_counts_the_keys_own_line_only_when_it_holds_a_value() {
        assert_eq!(
            source_lines("---\nproblem: one line\n---\n", "problem"),
            Some(1)
        );
        assert_eq!(
            source_lines("---\nproblem: first\n  continued\n---\n", "problem"),
            Some(2)
        );
        for header in [
            "|",
            ">",
            "|-",
            ">+",
            "|2",
            "|-2",
            ">2-",
            "| # note",
            "# only a comment",
        ] {
            let input = format!("---\nproblem: {header}\n  one\n  two\n---\n");
            assert_eq!(
                source_lines(&input, "problem"),
                Some(2),
                "header {header:?}"
            );
        }
    }

    #[test]
    fn source_lines_skips_a_column_zero_comment_between_keys() {
        let input = "---\nproblem: |\n  one\n  two\n# a note about outcome\noutcome: x\n---\n";
        assert_eq!(source_lines(input, "problem"), Some(2));
    }

    #[test]
    fn block_scalar_header_refuses_text_that_only_starts_like_one() {
        for text in ["|", ">", "|+", ">-", "|9", "|+9", "|9-", "| # c", ">-  # c"] {
            assert!(is_block_scalar_header(text), "{text:?}");
        }
        for text in ["|x", "|++", "|12", ">-- ", "| text", "a|", ""] {
            assert!(!is_block_scalar_header(text), "{text:?}");
        }
    }

    #[test]
    fn a_field_built_in_code_has_no_source_lines() {
        assert_eq!(FieldValue::scalar("a problem", 3).source_lines, None);
    }

    fn literal_block(input: &str, key: &str) -> Option<bool> {
        let doc = parse_doc_bytes("test.md", input.as_bytes()).expect("parse ok");
        doc.fields.get(key).and_then(|fv| fv.literal_block)
    }

    #[test]
    fn literal_block_is_true_only_for_a_pipe_header() {
        for header in ["|", "|-", "|+", "|2", "|-2", "| # note"] {
            let input = format!("---\nproblem: {header}\n  one\n  two\n---\n");
            assert_eq!(
                literal_block(&input, "problem"),
                Some(true),
                "header {header:?}"
            );
        }
        for value in [">", ">-", "one line", "\"quoted\"", "# only a comment"] {
            let input = format!("---\nproblem: {value}\nnext: x\n---\n");
            assert_eq!(
                literal_block(&input, "problem"),
                Some(false),
                "value {value:?}"
            );
        }
        assert_eq!(
            literal_block("---\nproblem:\n  - a\n---\n", "problem"),
            Some(false)
        );
    }

    #[test]
    fn a_field_built_in_code_has_no_literal_block_reading() {
        assert_eq!(FieldValue::scalar("a problem", 3).literal_block, None);
    }
}
