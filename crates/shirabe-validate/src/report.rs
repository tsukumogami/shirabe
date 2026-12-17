//! Machine-readable (JSON) and human-readable result renderers for the
//! `validate` command.
//!
//! These are the two output modes that sit alongside the GitHub Actions
//! annotation mode in [`crate::annotation`]. The annotation mode is the
//! default and its bytes are frozen for CI parity; these modes are opt-in
//! via `--format` and serve the skills (JSON) and ad-hoc terminal use
//! (human).
//!
//! Both renderers take the full set of [`ValidationError`]s collected
//! across every validated document, an `outcome` label (the resolved
//! [`run_validate`] outcome, e.g. `"violations"`), and the [`ReviewPosture`]
//! the run asserted. Severity is derived from
//! [`crate::validate::effective_severity`], the same posture-aware seam the
//! annotation mode and the exit-code roll-up use to split errors from
//! notices, so the three modes can never disagree about what counts as an
//! error.

use crate::advisory::AdvisoryReport;
use crate::doc::ValidationError;
use crate::validate::{is_notice, ReviewPosture};

/// The machine-output schema version. Follows the repo's `<name>/v<major>`
/// idiom (the same shape as the `design/v1` document schema tag): additive
/// changes stay `v1`, a breaking change bumps the major, and consumers pin
/// on the major.
const SCHEMA_VERSION: &str = "shirabe-validate/v1";

/// The severity label for a finding under `posture`, derived solely from
/// [`is_notice`] (the [`crate::validate::effective_severity`] seam).
fn severity(err: &ValidationError, posture: ReviewPosture) -> &'static str {
    if is_notice(err, posture) {
        "notice"
    } else {
        "error"
    }
}

/// Escape a string as a JSON string literal (including the surrounding
/// quotes). Quotes, backslashes, the C0 control characters, and the common
/// whitespace escapes are all encoded so a crafted field value cannot break
/// out of its string and forge sibling fields or extra findings. Unlike the
/// annotation mode (which strips newlines to prevent annotation injection),
/// JSON preserves them as `\n`/`\r` escapes so messages stay faithful.
///
/// Matches the escaping discipline of the `json_string` helpers in
/// `finalize.rs` and `transition.rs`.
fn json_string(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    out.push('"');
    for ch in value.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// One input the run accepted and then did not check.
///
/// The `reason` is the skip finding's own message, so the envelope and the
/// findings list say the same thing about the same file rather than two
/// independently-worded versions of it.
pub struct SkippedInput {
    pub file: String,
    pub reason: String,
}

/// The inputs a run declined to check, in the order their findings were
/// emitted.
///
/// This is the envelope-side companion to the incomplete run outcome: the
/// exit code says a run declined something, and this says which and why. It
/// is diagnosis alongside the exit code rather than instead of it — the
/// consumer that most needs the signal (the reusable validation workflow)
/// reads the exit code and never parses this.
pub fn skipped_inputs(findings: &[ValidationError]) -> Vec<SkippedInput> {
    findings
        .iter()
        .filter(|e| e.code == crate::checks::SCHEMA_SKIP_CODE)
        .map(|e| SkippedInput {
            file: e.file.clone(),
            reason: e.message.clone(),
        })
        .collect()
}

/// How many inputs a per-file run was given and what happened to each. The
/// four disposition counts always add up to `given`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct InputTally {
    pub given: usize,
    pub validated: usize,
    pub not_applicable: usize,
    pub not_checked: usize,
    pub unreadable: usize,
}

/// What a per-file run adds to its envelope beyond the findings: the input
/// tally, for a run that had nothing to check a message saying so, and for a
/// `--check` run the checks it left out. The lifecycle, merge-gate and
/// PR-body modes pass none.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct RunSummary {
    pub inputs: InputTally,
    pub message: Option<String>,
    /// The checks that apply to the validated inputs and that `--check`
    /// didn't select, sorted. `None` for a run without `--check`, which
    /// left nothing out; `Some` and empty for a `--check` run that selected
    /// every applicable check or validated nothing.
    pub checks_not_run: Option<Vec<String>>,
}

/// The human count line for a tally, with no trailing newline.
fn tally_line(t: &InputTally) -> String {
    format!(
        "Inputs: {} given, {} validated, {} not applicable, {} not checked, {} unreadable",
        t.given, t.validated, t.not_applicable, t.not_checked, t.unreadable
    )
}

/// Render the findings as the `shirabe-validate/v1` JSON envelope: a
/// `schema_version`, a `summary` block (the outcome label plus error and
/// notice counts), and a flat `findings` array. Each finding carries its
/// `code`, derived `severity`, `message`, `file`, and `line` (`null` when
/// the engine's no-line sentinel `0` is present).
pub fn render_json(findings: &[ValidationError], outcome: &str, posture: ReviewPosture) -> String {
    render_json_with_advisory(findings, outcome, posture, None, None)
}

/// Like [`render_json`], but additionally emits an `advisory` object built
/// from `advisory` when one is supplied.
///
/// **Additive and non-breaking.** Every existing field — `schema_version`,
/// the `summary` block, and each finding's `code`/`severity`/`message`/
/// `file`/`line` — is byte-identical to [`render_json`]'s output for the same
/// `(findings, outcome, posture)`. The `advisory` key is appended after
/// `findings`; `schema_version` does not change (the advisory is an additive
/// `v1` field). When `advisory` is `None` the output equals [`render_json`]
/// exactly, so the advisory context cannot perturb the verdict envelope.
///
/// The advisory strings were already sanitized by `advisory::explain`; they
/// are still passed through [`json_string`] here so the envelope stays
/// well-formed JSON regardless.
///
/// A `summary` appends, after every other key, a `checks_not_run` array when
/// the run had `--check`, then an `inputs` object and, when its message is
/// set, a `message` string. Without one the envelope is unchanged.
pub fn render_json_with_advisory(
    findings: &[ValidationError],
    outcome: &str,
    posture: ReviewPosture,
    advisory: Option<&AdvisoryReport>,
    summary: Option<&RunSummary>,
) -> String {
    let errors = findings.iter().filter(|e| !is_notice(e, posture)).count();
    let notices = findings.iter().filter(|e| is_notice(e, posture)).count();

    let mut out = String::new();
    out.push_str("{\n");
    out.push_str(&format!(
        "  \"schema_version\": {},\n",
        json_string(SCHEMA_VERSION)
    ));
    out.push_str("  \"summary\": {\n");
    out.push_str(&format!("    \"outcome\": {},\n", json_string(outcome)));
    out.push_str(&format!("    \"errors\": {},\n", errors));
    out.push_str(&format!("    \"notices\": {}\n", notices));
    out.push_str("  },\n");

    // Inputs the run accepted and then did not check. Derived from the same
    // finding vector the envelope already renders, so the array and the
    // findings list cannot disagree about what was skipped.
    let skipped = skipped_inputs(findings);

    // The findings array is emitted with a trailing comma only when a block
    // follows it, so the existing bytes are unchanged while the additive
    // blocks stay well-formed.
    let findings_trailer = if advisory.is_some() || !skipped.is_empty() || summary.is_some() {
        ","
    } else {
        ""
    };
    let skipped_trailer = if advisory.is_some() || summary.is_some() {
        ","
    } else {
        ""
    };
    let advisory_trailer = if summary.is_some() { "," } else { "" };

    if findings.is_empty() {
        out.push_str(&format!("  \"findings\": []{}\n", findings_trailer));
    } else {
        out.push_str("  \"findings\": [\n");
        for (i, e) in findings.iter().enumerate() {
            let line = if e.line == 0 {
                "null".to_string()
            } else {
                e.line.to_string()
            };
            out.push_str("    {\n");
            out.push_str(&format!("      \"code\": {},\n", json_string(&e.code)));
            out.push_str(&format!(
                "      \"severity\": {},\n",
                json_string(severity(e, posture))
            ));
            out.push_str(&format!(
                "      \"message\": {},\n",
                json_string(&e.message)
            ));
            out.push_str(&format!("      \"file\": {},\n", json_string(&e.file)));
            out.push_str(&format!("      \"line\": {}\n", line));
            let close = if i + 1 == findings.len() {
                "    }\n"
            } else {
                "    },\n"
            };
            out.push_str(close);
        }
        out.push_str(&format!("  ]{}\n", findings_trailer));
    }

    if !skipped.is_empty() {
        out.push_str("  \"skipped\": [\n");
        for (i, s) in skipped.iter().enumerate() {
            out.push_str("    {\n");
            out.push_str(&format!("      \"file\": {},\n", json_string(&s.file)));
            out.push_str(&format!("      \"reason\": {}\n", json_string(&s.reason)));
            let close = if i + 1 == skipped.len() {
                "    }\n"
            } else {
                "    },\n"
            };
            out.push_str(close);
        }
        out.push_str(&format!("  ]{}\n", skipped_trailer));
    }

    if let Some(adv) = advisory {
        out.push_str("  \"advisory\": {\n");
        out.push_str(&format!(
            "    \"summary\": {},\n",
            json_string(&adv.summary)
        ));
        if adv.notes.is_empty() {
            out.push_str("    \"notes\": []\n");
        } else {
            out.push_str("    \"notes\": [\n");
            for (i, n) in adv.notes.iter().enumerate() {
                out.push_str("      {\n");
                out.push_str(&format!("        \"code\": {},\n", json_string(&n.code)));
                out.push_str(&format!("        \"remedy\": {}\n", json_string(&n.remedy)));
                let close = if i + 1 == adv.notes.len() {
                    "      }\n"
                } else {
                    "      },\n"
                };
                out.push_str(close);
            }
            out.push_str("    ]\n");
        }
        out.push_str(&format!("  }}{}\n", advisory_trailer));
    }

    if let Some(sum) = summary {
        if let Some(codes) = &sum.checks_not_run {
            let list: Vec<String> = codes.iter().map(|c| json_string(c)).collect();
            out.push_str(&format!("  \"checks_not_run\": [{}],\n", list.join(", ")));
        }
        let t = &sum.inputs;
        let inputs_trailer = if sum.message.is_some() { "," } else { "" };
        out.push_str("  \"inputs\": {\n");
        out.push_str(&format!("    \"given\": {},\n", t.given));
        out.push_str(&format!("    \"validated\": {},\n", t.validated));
        out.push_str(&format!("    \"not_applicable\": {},\n", t.not_applicable));
        out.push_str(&format!("    \"not_checked\": {},\n", t.not_checked));
        out.push_str(&format!("    \"unreadable\": {}\n", t.unreadable));
        out.push_str(&format!("  }}{}\n", inputs_trailer));
        if let Some(message) = &sum.message {
            out.push_str(&format!("  \"message\": {}\n", json_string(message)));
        }
    }

    out.push_str("}\n");
    out
}

/// Render the findings as a terminal-shaped summary with no GitHub Actions
/// annotation syntax. Each finding is one line (`<file>:<line> <severity>
/// <message>`, the `:<line>` omitted when the line is the no-line sentinel),
/// followed by a footer line with the counts and outcome. A run with no
/// findings reports that all checks passed. The message is shown verbatim
/// (the engine already embeds the check code in it, as the annotation mode
/// surfaces), so the code is not repeated.
pub fn render_human(findings: &[ValidationError], outcome: &str, posture: ReviewPosture) -> String {
    render_human_with_advisory(findings, outcome, posture, None, None)
}

/// Like [`render_human`], but appends a sanitized advisory block when one is
/// supplied.
///
/// The findings list and the `N error(s), M notice(s) -- outcome` footer are
/// byte-identical to [`render_human`]'s output; the advisory is appended after
/// the footer under an `Advisory:` heading, so the verdict-bearing portion of
/// the human output never varies with advisory context. When `advisory` is
/// `None` the output equals [`render_human`] exactly.
///
/// **Verbatim-emit safety.** This renderer writes its inputs without escaping
/// (unlike the JSON and annotation paths). The advisory strings were already
/// run through `advisory::sanitize` (control/escape stripping) in
/// `advisory::explain`, so appending them verbatim cannot leak control or
/// escape bytes into a terminal or CI log.
///
/// A `summary` ends the output with its `Inputs:` count line, preceded by a
/// `Not run (not selected):` line when `--check` left applicable checks
/// out. A run whose
/// summary carries a message (nothing was given to check) prints no "All
/// checks passed." line: the caller prints the message on stderr.
pub fn render_human_with_advisory(
    findings: &[ValidationError],
    outcome: &str,
    posture: ReviewPosture,
    advisory: Option<&AdvisoryReport>,
    summary: Option<&RunSummary>,
) -> String {
    let mut out = String::new();
    if findings.is_empty() {
        if summary.map_or(true, |s| s.message.is_none()) {
            out.push_str("All checks passed.\n");
        }
        append_human_advisory(&mut out, advisory);
        append_human_tally(&mut out, summary);
        return out;
    }
    for e in findings {
        if e.line == 0 {
            out.push_str(&format!(
                "{} {} {}\n",
                e.file,
                severity(e, posture),
                e.message
            ));
        } else {
            out.push_str(&format!(
                "{}:{} {} {}\n",
                e.file,
                e.line,
                severity(e, posture),
                e.message
            ));
        }
    }
    let errors = findings.iter().filter(|e| !is_notice(e, posture)).count();
    let notices = findings.iter().filter(|e| is_notice(e, posture)).count();
    out.push_str(&format!(
        "\n{} error(s), {} notice(s) -- {}\n",
        errors, notices, outcome
    ));
    append_human_advisory(&mut out, advisory);
    append_human_tally(&mut out, summary);
    out
}

/// Append the `Not run (not selected):` line, when the run left checks out,
/// and the `Inputs:` count line, the last line of a per-file run's human
/// output. No-op without a summary.
fn append_human_tally(out: &mut String, summary: Option<&RunSummary>) {
    if let Some(sum) = summary {
        if let Some(codes) = sum.checks_not_run.as_ref().filter(|c| !c.is_empty()) {
            out.push_str("Not run (not selected): ");
            out.push_str(&codes.join(", "));
            out.push('\n');
        }
        out.push_str(&tally_line(&sum.inputs));
        out.push('\n');
    }
}

/// Append the advisory block to `out`. No-op when `advisory` is `None`. The
/// advisory strings are emitted verbatim; they were sanitized upstream in
/// `advisory::explain`.
fn append_human_advisory(out: &mut String, advisory: Option<&AdvisoryReport>) {
    let Some(adv) = advisory else {
        return;
    };
    out.push_str("\nAdvisory: ");
    out.push_str(&adv.summary);
    out.push('\n');
    for note in &adv.notes {
        out.push_str(&format!("  {}: {}\n", note.code, note.remedy));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn err(file: &str, line: usize, code: &str, message: &str) -> ValidationError {
        ValidationError {
            file: file.to_string(),
            line,
            code: code.to_string(),
            message: message.to_string(),
        }
    }

    #[test]
    fn json_empty_findings_has_clean_shape() {
        let out = render_json(&[], "clean", ReviewPosture::Draft);
        assert!(out.contains("\"schema_version\": \"shirabe-validate/v1\""));
        assert!(out.contains("\"outcome\": \"clean\""));
        assert!(out.contains("\"errors\": 0"));
        assert!(out.contains("\"notices\": 0"));
        assert!(out.contains("\"findings\": []"));
    }

    #[test]
    fn json_derives_severity_from_is_notice() {
        let findings = vec![
            err("a.md", 3, "FC01", "missing field"),
            err("a.md", 1, "SCHEMA", "schema notice"),
        ];
        let out = render_json(&findings, "violations", ReviewPosture::Draft);
        assert!(out.contains("\"severity\": \"error\""));
        assert!(out.contains("\"severity\": \"notice\""));
        assert!(out.contains("\"errors\": 1"));
        assert!(out.contains("\"notices\": 1"));
    }

    #[test]
    fn skipped_inputs_names_every_declined_document_and_nothing_else() {
        let findings = vec![
            err("a.md", 3, "FC01", "missing field"),
            err("b.md", 1, "SCHEMA", "schema field missing, skipping"),
            err(
                "c.md",
                1,
                "SCHEMA",
                "schema \"plan/v2\" not in supported range, skipping",
            ),
        ];
        let skipped = skipped_inputs(&findings);
        assert_eq!(skipped.len(), 2, "the FC01 finding is not a skip");
        assert_eq!(skipped[0].file, "b.md");
        assert_eq!(skipped[0].reason, "schema field missing, skipping");
        assert_eq!(skipped[1].file, "c.md");
    }

    #[test]
    fn json_emits_the_skipped_array_when_something_was_declined() {
        let out = render_json(
            &[err("b.md", 1, "SCHEMA", "schema field missing, skipping")],
            "incomplete",
            ReviewPosture::Draft,
        );
        assert!(out.contains("\"outcome\": \"incomplete\""));
        assert!(out.contains("\"skipped\": ["));
        assert!(out.contains("\"reason\": \"schema field missing, skipping\""));
        // The skip is still a notice in the findings list; only the run
        // outcome moved.
        assert!(out.contains("\"severity\": \"notice\""));
    }

    #[test]
    fn json_omits_the_skipped_array_when_nothing_was_declined() {
        // Conditional emission is what keeps every existing envelope
        // byte-identical, the same way the advisory block is conditional.
        let out = render_json(
            &[err("a.md", 3, "FC01", "missing field")],
            "violations",
            ReviewPosture::Draft,
        );
        assert!(!out.contains("\"skipped\""));
        let clean = render_json(&[], "clean", ReviewPosture::Draft);
        assert!(!clean.contains("\"skipped\""));
    }

    #[test]
    fn json_stays_well_formed_with_both_skipped_and_advisory() {
        let adv = AdvisoryReport {
            summary: "s".to_string(),
            notes: Vec::new(),
        };
        let out = render_json_with_advisory(
            &[err("b.md", 1, "SCHEMA", "schema field missing, skipping")],
            "incomplete",
            ReviewPosture::Draft,
            Some(&adv),
            None,
        );
        // Both additive blocks present, and the separators between the three
        // arrays are what keeps this parseable.
        assert!(out.contains("\"findings\": ["));
        assert!(out.contains("\"skipped\": ["));
        assert!(out.contains("\"advisory\": {"));
        assert!(!out.contains(",\n}"), "no trailing comma before the close");
    }

    #[test]
    fn json_no_line_sentinel_renders_null() {
        let out = render_json(
            &[err("a.md", 0, "FC01", "msg")],
            "violations",
            ReviewPosture::Draft,
        );
        assert!(out.contains("\"line\": null"));
        assert!(!out.contains("\"line\": 0"));
    }

    #[test]
    fn json_with_line_renders_integer() {
        let out = render_json(
            &[err("a.md", 42, "FC01", "msg")],
            "violations",
            ReviewPosture::Draft,
        );
        assert!(out.contains("\"line\": 42"));
    }

    #[test]
    fn json_escapes_adversarial_field_values_no_breakout() {
        // A message engineered to forge sibling fields / an extra finding if
        // it were interpolated raw. After escaping it must remain a single
        // string value: the literal injection substring must NOT appear
        // unescaped, and there must still be exactly one finding.
        let evil = "x\",\"line\":0,\"code\":\"INJECTED\",\"message\":\"pwned";
        let out = render_json(
            &[err("a.md", 7, "FC01", evil)],
            "violations",
            ReviewPosture::Draft,
        );
        // The raw breakout sequence (the forged-key fragment exactly as it
        // would appear if the value were interpolated unescaped) must be
        // absent.
        assert!(!out.contains("\",\"code\":\"INJECTED\""));
        assert!(out.contains("\\\"")); // escaped quotes are present
                                       // Load-bearing containment proof: exactly one `"code":` key, so
                                       // no extra finding was forged.
        assert_eq!(out.matches("\"code\":").count(), 1);
    }

    #[test]
    fn json_escapes_newlines_and_control_chars() {
        let out = render_json(
            &[err("a.md", 1, "FC01", "line1\nline2\tend\u{0001}")],
            "x",
            ReviewPosture::Draft,
        );
        assert!(out.contains("line1\\nline2\\tend\\u0001"));
        // The raw newline must not appear inside the rendered message value.
        assert!(!out.contains("line1\nline2"));
    }

    #[test]
    fn human_empty_reports_all_passed() {
        assert_eq!(
            render_human(&[], "clean", ReviewPosture::Draft),
            "All checks passed.\n"
        );
    }

    #[test]
    fn human_has_no_annotation_syntax() {
        let findings = vec![err("a.md", 3, "FC01", "missing field")];
        let out = render_human(&findings, "violations", ReviewPosture::Draft);
        assert!(!out.contains("::error"));
        assert!(!out.contains("::notice"));
        assert!(out.contains("a.md:3 error missing field"));
        assert!(out.contains("1 error(s), 0 notice(s) -- violations"));
    }

    #[test]
    fn human_omits_line_for_sentinel() {
        let out = render_human(
            &[err("a.md", 0, "SCHEMA", "note")],
            "clean",
            ReviewPosture::Draft,
        );
        assert!(out.contains("a.md notice note"));
        assert!(!out.contains("a.md:0"));
    }

    fn tally(given: usize, v: usize, na: usize, nc: usize, u: usize) -> RunSummary {
        RunSummary {
            inputs: InputTally {
                given,
                validated: v,
                not_applicable: na,
                not_checked: nc,
                unreadable: u,
            },
            message: None,
            checks_not_run: None,
        }
    }

    #[test]
    fn json_puts_checks_not_run_after_advisory_and_before_inputs() {
        let adv = AdvisoryReport {
            summary: "s".to_string(),
            notes: Vec::new(),
        };
        let mut sum = tally(1, 1, 0, 0, 0);
        sum.checks_not_run = Some(vec!["FC02".to_string(), "FC03".to_string()]);
        let out =
            render_json_with_advisory(&[], "clean", ReviewPosture::Draft, Some(&adv), Some(&sum));
        let v: serde_json::Value = serde_json::from_str(&out).expect("well-formed JSON");
        assert_eq!(v["checks_not_run"], serde_json::json!(["FC02", "FC03"]));
        let pos = |k: &str| out.find(&format!("\"{k}\":")).unwrap();
        assert!(pos("advisory") < pos("checks_not_run"));
        assert!(pos("checks_not_run") < pos("inputs"));

        // Valid without advisory, with skipped and with message too, and an
        // empty list still renders as an array.
        sum.checks_not_run = Some(Vec::new());
        sum.message = Some("m".to_string());
        let out = render_json_with_advisory(
            &[err("b.md", 1, "SCHEMA", "schema field missing, skipping")],
            "incomplete",
            ReviewPosture::Draft,
            None,
            Some(&sum),
        );
        let v: serde_json::Value = serde_json::from_str(&out).expect("well-formed JSON");
        assert_eq!(v["checks_not_run"], serde_json::json!([]));
        let pos = |k: &str| out.find(&format!("\"{k}\":")).unwrap();
        assert!(pos("skipped") < pos("checks_not_run"));
        assert!(pos("inputs") < out.rfind("\"message\":").unwrap());
    }

    #[test]
    fn json_without_check_has_no_checks_not_run() {
        let sum = tally(1, 1, 0, 0, 0);
        let out = render_json_with_advisory(&[], "clean", ReviewPosture::Draft, None, Some(&sum));
        assert!(!out.contains("checks_not_run"));
    }

    #[test]
    fn human_prints_not_run_just_before_the_tally_line() {
        let mut sum = tally(1, 1, 0, 0, 0);
        sum.checks_not_run = Some(vec!["FC02".to_string(), "FC03".to_string()]);
        let out = render_human_with_advisory(&[], "clean", ReviewPosture::Draft, None, Some(&sum));
        assert!(out.ends_with(
            "Not run (not selected): FC02, FC03\nInputs: 1 given, 1 validated, 0 not applicable, 0 not checked, 0 unreadable\n"
        ));
        sum.checks_not_run = Some(Vec::new());
        let out = render_human_with_advisory(&[], "clean", ReviewPosture::Draft, None, Some(&sum));
        assert!(!out.contains("Not run"));
    }

    #[test]
    fn json_appends_inputs_after_every_other_key() {
        let adv = AdvisoryReport {
            summary: "s".to_string(),
            notes: Vec::new(),
        };
        let sum = tally(2, 1, 0, 1, 0);
        let out = render_json_with_advisory(
            &[err("b.md", 1, "SCHEMA", "schema field missing, skipping")],
            "incomplete",
            ReviewPosture::Draft,
            Some(&adv),
            Some(&sum),
        );
        let v: serde_json::Value = serde_json::from_str(&out).expect("well-formed JSON");
        assert_eq!(v["inputs"]["given"], 2);
        assert_eq!(v["inputs"]["not_checked"], 1);
        assert!(v.get("message").is_none());
        let pos = |k: &str| out.find(&format!("\"{k}\":")).unwrap();
        assert!(pos("advisory") < pos("inputs"));
        assert!(pos("skipped") < pos("advisory"));
    }

    #[test]
    fn json_carries_the_message_last_when_set() {
        let mut sum = tally(0, 0, 0, 0, 0);
        sum.message = Some("no files given: nothing was checked".to_string());
        let out =
            render_json_with_advisory(&[], "incomplete", ReviewPosture::Draft, None, Some(&sum));
        let v: serde_json::Value = serde_json::from_str(&out).expect("well-formed JSON");
        assert_eq!(v["message"], "no files given: nothing was checked");
        assert_eq!(v["inputs"]["given"], 0);
        assert!(out.find("\"inputs\":").unwrap() < out.find("\"message\":").unwrap());
    }

    #[test]
    fn human_ends_with_the_tally_line() {
        let sum = tally(4, 1, 1, 1, 1);
        let out = render_human_with_advisory(
            &[err("a.md", 3, "FC01", "missing field")],
            "io",
            ReviewPosture::Draft,
            None,
            Some(&sum),
        );
        assert!(out.ends_with(
            "Inputs: 4 given, 1 validated, 1 not applicable, 1 not checked, 1 unreadable\n"
        ));
    }

    #[test]
    fn human_empty_run_with_a_message_does_not_claim_success() {
        let mut sum = tally(0, 0, 0, 0, 0);
        sum.message = Some("no files given: nothing was checked".to_string());
        let out =
            render_human_with_advisory(&[], "incomplete", ReviewPosture::Draft, None, Some(&sum));
        assert!(!out.contains("All checks passed."));
        assert!(out.starts_with("Inputs: 0 given"));
    }
}
