//! The validation driver: runs every check for a doc in the order the Go
//! `internal/validate.ValidateFile` runs them, with the same schema-gate
//! early return and the same format-specific dispatch.
//!
//! [`Config`] is re-exported here (it lives in `doc.rs` so `checks.rs` and
//! this module share one declaration) to match the design's public surface
//! `validate::{Config, validate_file, is_notice}`.

use crate::checks::{
    check_claude_md_conventions, check_eval_fixture_frontmatter, check_fc01, check_fc02,
    check_fc03, check_fc04, check_fc05, check_fc06, check_fc07, check_fc08, check_fc09, check_fc14,
    check_fc15, check_fc17, check_fc18, check_fc19, check_fc21_milestones, check_fc22_steps,
    check_fc23_summary_length, check_fc24_key_order, check_fc25_provenance_opener,
    check_fc26_section_length, check_plan_design_field_consistency, check_plan_section_structure,
    check_private_only, check_roadmap_reserved_sections, check_schema, check_stale_references,
    check_strategy_public, check_upstream_legality, check_upstream_resolves, check_vision_public,
    check_writing_style,
};
use crate::doc::{Doc, ValidationError};
use crate::formats::FormatSpec;
use crate::gh::{detect_pr_context, GhSubprocessClient};

pub use crate::doc::Config;

/// The review posture a `validate` run is asserting.
///
/// `Draft` is the in-flight posture (an author drafting locally or a draft
/// PR): draft-tolerable findings resolve to notices. `Ready` is the
/// review-ready posture (a non-draft PR, or the cascade's terminal forcing
/// function): every finding resolves at its enforced severity. The enum is
/// named `ReviewPosture` to avoid collision with the multi-variant
/// [`crate::lifecycle::Posture`] (the *chain* posture), a distinct concept.
///
/// `Ready` is the successor of the old `--strict` boolean: `Ready` == old
/// `strict == true`, `Draft` == old `strict == false`.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum ReviewPosture {
    Draft,
    Ready,
}

/// The effective severity a finding contributes to the run.
///
/// `Notice` never makes a run non-clean (exit 0); `Error` rolls up to the
/// violations exit code (2). This is the evolved notice-vs-error seam that
/// the static `is_notice` used to drive.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Severity {
    Notice,
    Error,
}

/// How a finding's enforcement responds to posture.
///
/// `AlwaysEnforced` codes resolve to `Error` in every posture (subject to
/// the intrinsic-notice set below). `DraftTolerable` codes resolve to a
/// `Notice` under `Draft` posture and `Error` under `Ready`.
///
/// The draft-tolerable set is the lifecycle in-flight findings `L02`
/// (orphan/connectivity), `L06` (outline-AC completeness), `L07`
/// (design-location), `L09` (split-rationale presence), `L10` (an
/// outline step left in a step plan) and `L11` (a design still at
/// `Draft`): these are legitimate intermediate
/// states while a chain is being drafted, so they tolerate `Draft` posture
/// but must be resolved before `Ready`.
/// Everything else — the always-defect lifecycle findings
/// `L01`/`L03`/`L04`/`L05` and the entire FC-family — is
/// `AlwaysEnforced`. The FC-family exclusion is why `L09` is an `L` code:
/// it is a single-document property like `L06`, and filing it under `FC`
/// would have cost this invariant an exception.
///
/// `L10` is draft-tolerable for the same reason `L06` is. A step plan in
/// flight has outline steps by design, and the chain-targeted run that
/// raises L10 is also made at `Draft` posture while the plan is authored
/// and reviewed (`/plan`'s Phase 7, the PLAN-docs CI job). The completion
/// cascade runs it at `Ready`, where an outline step is an error and stops
/// the plan from completing.
///
/// `L11` is draft-tolerable because a design is drafted at `Draft` on
/// purpose, so it is tolerated while the PR is a draft and refused at ready.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum PostureClass {
    DraftTolerable,
    AlwaysEnforced,
}

/// The intrinsic-notice set: codes that ship notice-level regardless of
/// posture.
///
/// **Promotion seam.** FC07-FC15 and FC-CONVENTIONS ship notice-level for
/// v1; remove the corresponding arm from this match to promote the check
/// from notice to error in a single-line diff. The match expression is
/// the one place that drives the intrinsic notice-vs-error split.
///
/// `SCHEMA` is the long-standing notice; `FC07` through `FC15` and
/// `FC-CONVENTIONS` are notice-level additions pending their respective
/// corpus-cleanup PRs. These remain notices in both postures. `FC16`
/// (roadmap reserved-section shape) is intentionally *absent* here: it
/// ships error-level, so a malformed roadmap reserved section fails the
/// build rather than emitting an advisory notice. `FC20` (stale prose
/// reference) passed through this seam and left it: it shipped notice-level
/// against a dirty corpus and was promoted once that corpus was clean, which
/// is the path each remaining arm above is on.
///
/// `FC23` (BRIEF summary length), `FC24` (DESIGN key order and summary
/// shape), `FC25` (DESIGN provenance openers) and `FC26` (DESIGN section
/// length) arrive here rather than at error level because a large share of
/// merged BRIEFs and DESIGNs break them: at error level every repository's
/// docs check would turn red on documents nobody is editing. As notices they still reach the JSON envelope with file and
/// line, where a caller that wants to act on them selects them by code.
///
/// `L12` (a Planned DESIGN no PLAN names) is the one lifecycle code here, and
/// it is not on the promotion path: the lifecycle check runs on every pull
/// request, so at error level it would redden pull requests that never touched
/// the design. It stays a notice in both postures.
fn is_intrinsic_notice(code: &str) -> bool {
    matches!(
        code,
        "SCHEMA"
            | "FC07"
            | "FC08"
            | "FC09"
            | "FC10"
            | "FC11"
            | "FC12"
            | "FC13"
            | "FC14"
            | "FC15"
            | "FC23"
            | "FC24"
            | "FC25"
            | "FC26"
            | "FC-CONVENTIONS"
            | "L12"
    )
}

/// Classify a finding code by how its enforcement responds to posture.
///
/// The draft-tolerable lifecycle codes `L02`/`L06`/`L07`/`L09`/`L10`/`L11`
/// resolve to a notice under `Draft` posture and an error under `Ready`;
/// this is the single point that drives posture sensitivity. Every other
/// code — including the always-defect lifecycle findings
/// `L01`/`L03`/`L04`/`L05` and the whole FC-family — is `AlwaysEnforced` and resolves to an error
/// in both postures (subject to the intrinsic-notice set in
/// [`is_intrinsic_notice`], which keeps `SCHEMA` and the advisory FC codes
/// notices regardless of posture).
pub fn posture_class(code: &str) -> PostureClass {
    match code {
        "L02" | "L06" | "L07" | "L09" | "L10" | "L11" => PostureClass::DraftTolerable,
        _ => PostureClass::AlwaysEnforced,
    }
}

/// Resolve a finding code's effective severity under a given posture.
///
/// This is the single posture-aware resolution point: both the JSON
/// envelope's per-finding `severity` field and the exit-code roll-up read
/// it, so they can never disagree. Intrinsic notices stay notices in either
/// posture; a draft-tolerable code is a notice under `Draft` and an error
/// under `Ready`; everything else is an error.
///
/// With the draft-tolerable set empty (this issue), this is independent of
/// `posture` and equals the old static `is_notice` decision.
pub fn effective_severity(code: &str, posture: ReviewPosture) -> Severity {
    if is_intrinsic_notice(code) {
        return Severity::Notice;
    }
    match posture_class(code) {
        PostureClass::DraftTolerable if posture == ReviewPosture::Draft => Severity::Notice,
        _ => Severity::Error,
    }
}

/// Reports whether a [`ValidationError`] resolves to a notice under
/// `posture`. Thin wrapper over [`effective_severity`] kept for the
/// notice-vs-error call sites; the posture must always be threaded through
/// so the verdict and the JSON envelope share one source.
pub fn is_notice(err: &ValidationError, posture: ReviewPosture) -> bool {
    effective_severity(&err.code, posture) == Severity::Notice
}

/// Reports whether `code` is a known per-file check code that the `--check`
/// selector can address. The set is the codes the per-file validation pass
/// can emit: `SCHEMA`, `FC01`-`FC26`, `FC-CONVENTIONS`, and `R6`-`R11`. The
/// lifecycle codes (`L01`-`L12`) are produced by the `--lifecycle` traversal
/// modes, not the per-file pass, so they are not selectable here.
pub fn is_known_check_code(code: &str) -> bool {
    matches!(
        code,
        "SCHEMA"
            | "FC01"
            | "FC02"
            | "FC03"
            | "FC04"
            | "FC05"
            | "FC06"
            | "FC07"
            | "FC08"
            | "FC09"
            | "FC10"
            | "FC11"
            | "FC12"
            | "FC13"
            | "FC14"
            | "FC15"
            | "FC16"
            | "FC17"
            | "FC18"
            | "FC19"
            | "FC20"
            | "FC21"
            | "FC22"
            | "FC23"
            | "FC24"
            | "FC25"
            | "FC26"
            | "FC-CONVENTIONS"
            | "R6"
            | "R7"
            | "R8"
            | "R9"
            | "R10"
            | "R11"
    )
}

/// The prose family [`validate_prose`] runs on every Markdown input.
const PROSE_CHECKS: &[&str] = &["FC-CONVENTIONS", "FC10", "FC20"];

/// The checks [`validate_structural`] runs for every format once the schema
/// gate passes.
const STRUCTURAL_CHECKS: &[&str] = &[
    "FC01", "FC02", "FC03", "FC04", "FC13", "FC15", "FC18", "FC19", "R10", "R11", "R6",
];

/// The checks [`validate_structural`]'s format dispatch adds for one format,
/// keyed by the same `spec.name` the dispatch matches on.
fn format_specific_checks(name: &str) -> &'static [&'static str] {
    match name {
        "Plan" => &[
            "FC05", "FC06", "FC07", "FC08", "FC09", "FC11", "FC12", "FC14", "FC17", "FC22",
        ],
        "Roadmap" => &["FC05", "FC06", "FC07", "FC08", "FC09", "FC16", "FC21"],
        "VISION" => &["R7"],
        "Strategy" => &["R8"],
        "Brief" => &["FC23"],
        "Design" => &["FC24", "FC25", "FC26"],
        _ => &[],
    }
}

/// The selectable check codes that can apply to a document of `format`: the
/// prose family, plus, for an artifact format, the structural checks and the
/// ones its format dispatch adds (and R9 for a private-only format). `None`
/// is a Markdown file with no artifact prefix, which gets the prose family
/// only. The list is sorted and holds no duplicates.
///
/// `SCHEMA` is left out on purpose: `--check` can't deselect it, so it is
/// never a check a subset run skipped. A run's `checks_not_run` is the union
/// of these lists over its validated inputs, minus the codes it selected.
pub fn applicable_checks(format: Option<&FormatSpec>) -> Vec<&'static str> {
    let mut codes: Vec<&'static str> = PROSE_CHECKS.to_vec();
    if let Some(spec) = format {
        codes.extend_from_slice(STRUCTURAL_CHECKS);
        codes.extend_from_slice(format_specific_checks(&spec.name));
        if spec.private {
            codes.push("R9");
        }
    }
    codes.sort_unstable();
    codes.dedup();
    codes
}

/// Runs all checks for a given doc against its format spec. Returns a
/// SCHEMA notice (non-error) if the schema gate fires; otherwise returns
/// the FC01-FC06 / R6-R8 errors. Callers must use [`effective_severity`]
/// (or the [`is_notice`] wrapper) to distinguish notice-level results from
/// error-level results.
pub fn validate_file(doc: &Doc, spec: &FormatSpec, cfg: &Config) -> Vec<ValidationError> {
    let mut errs = validate_prose(doc, cfg);
    errs.extend(validate_structural(doc, spec, cfg));
    errs
}

/// The schema-independent checks: prose, and the CLAUDE.md conventions.
///
/// Runs for every Markdown file the validator is handed, including files
/// carrying no artifact prefix and files whose `schema` field is missing.
/// A structural check cannot be reached from here, because none of these
/// takes a `FormatSpec` — the invariant is a signature property rather than
/// a convention someone has to remember.
///
/// `check_claude_md_conventions` gates on the basename internally. It was
/// unreachable before this split: it is registered in the dispatch table
/// and fully unit-tested, but `detect_format` returns `None` for the only
/// filename it accepts, so `validate_file` was never called for one.
pub fn validate_prose(doc: &Doc, _cfg: &Config) -> Vec<ValidationError> {
    let mut errs = Vec::new();
    errs.extend(check_writing_style(doc, &FormatSpec::prose_only()));
    errs.extend(check_claude_md_conventions(doc, &FormatSpec::prose_only()));
    // FC20 belongs here rather than beside R6: two of the stale references
    // this repository carries are in `skills/` instruction files with no
    // frontmatter at all, and `validate_structural` returns early behind the
    // schema gate before it could reach them.
    errs.extend(check_stale_references(doc, &FormatSpec::prose_only()));
    errs
}

/// The checks that presuppose an artifact schema.
fn validate_structural(doc: &Doc, spec: &FormatSpec, cfg: &Config) -> Vec<ValidationError> {
    // 1. Schema gate: if doc.schema != spec.schema_version, return SCHEMA notice.
    if let Some(schema_err) = check_schema(doc, spec) {
        return vec![schema_err];
    }

    // 1a. Visibility gate (R9): private-only formats short-circuit before FC
    // checks when visibility is not "private", so the failure is the single
    // authoritative reason rather than buried among structural errors.
    let r9 = check_private_only(doc, spec, cfg);
    if !r9.is_empty() {
        return r9;
    }

    // 2. Run FC01, FC02, FC03, FC04 in order, collect all errors.
    let mut errs = Vec::new();
    errs.extend(check_fc01(doc, spec));
    errs.extend(check_fc02(doc, spec, cfg));
    errs.extend(check_fc03(doc, spec));
    errs.extend(check_fc04(doc, spec));
    errs.extend(check_fc15(doc, spec));
    // FC18 runs after FC04 so a doc missing `## Status` gets FC04's message
    // first; FC18 then says only what FC04 cannot, which is that the adjacency
    // it requires could not be established.
    errs.extend(check_fc18(doc));
    errs.extend(check_fc19(doc));

    // 2a. Cross-format notice-level checks that still need a spec. The
    // prose family and FC-CONVENTIONS moved to `validate_prose`, which runs
    // for schema-less files too.
    errs.extend(check_eval_fixture_frontmatter(doc, spec));

    // 2b. (R6) The `upstream` field resolves for every format that carries
    // it, not just Plan. A dangling link is wrong however it arose, and
    // /scope's consolidation step re-points an `upstream` after absorbing an
    // artifact -- a missed re-point has to fail here rather than survive to
    // the finalize-chain walk at cascade time.
    errs.extend(check_upstream_resolves(doc));

    // 2c. (R10/R11) The `upstream` field names something this doc is allowed
    // to name, on both properties legality has: the target's type, and whether
    // it outlives this document. Placement is load-bearing rather than
    // incidental, and this is a structural check specifically: it presupposes
    // an artifact schema, so it belongs here and not in `validate_prose`,
    // which runs for every Markdown file including schema-less ones.
    //
    // Within this function it sits after the schema gate, which returns early
    // for a doc whose `schema:` does not match its profile. The golden-corpus
    // fixture `real/PRD-roadmap-skill.md` carries a durable-names-working edge
    // and has no `schema:` field, so its frozen expected output is a prose
    // notice plus that schema notice and nothing else. A call before the gate,
    // in `validate_prose`, or in the per-file driver loop in `main.rs` would
    // add a finding there and change bytes the parity test pins. It also sits
    // after the R9 private-only gate, which short-circuits for the same
    // single-authoritative-reason motive.
    errs.extend(check_upstream_legality(doc, spec));

    // 3. Format-specific checks dispatched by spec.name.
    // Casing is intentional per the formats-map entries -- existing names
    // mix conventions ("VISION" all-caps, "Roadmap" / "Strategy" / "Plan" /
    // "Design" / "PRD" otherwise). Do not normalize the case here without
    // updating formats().
    match spec.name.as_str() {
        "Plan" => {
            errs.extend(check_fc05(doc, spec));
            errs.extend(check_fc06(doc, spec));
            errs.extend(check_fc07(doc, spec));
            errs.extend(check_fc08(doc, spec));
            // FC09: construct one client and detect PR context once per
            // validate_file call. The client's `gh auth status` probe
            // runs at construction; missing credentials surface as the
            // Auth skip notice inside check_fc09.
            let fc09_client = GhSubprocessClient::new();
            let fc09_ctx = detect_pr_context();
            errs.extend(check_fc09(doc, spec, &fc09_client, fc09_ctx.as_ref()));
            // FC11/FC12 are plan/v1-specific structural checks.
            errs.extend(check_plan_section_structure(doc, spec));
            errs.extend(check_plan_design_field_consistency(doc, spec));
            // FC14: single-pr plan structural validation (issue outlines +
            // execution_mode-aware mutual-exclusion + issue_count parity).
            errs.extend(check_fc14(doc, spec));
            // FC17: an outline dependency that names no sibling. Split
            // from FC14 because it is error-level -- it is the one
            // failure here that would otherwise pass validation and then
            // extract to a task graph missing the edge.
            errs.extend(check_fc17(doc, spec));
            // FC22: the step rules of a `plan/v2` step plan; a no-op on
            // `plan/v1`. Error-level (absent from is_intrinsic_notice).
            errs.extend(check_fc22_steps(doc, spec));
        }
        "Roadmap" => {
            errs.extend(check_fc05(doc, spec));
            errs.extend(check_fc06(doc, spec));
            errs.extend(check_fc07(doc, spec));
            errs.extend(check_fc08(doc, spec));
            let fc09_client = GhSubprocessClient::new();
            let fc09_ctx = detect_pr_context();
            errs.extend(check_fc09(doc, spec, &fc09_client, fc09_ctx.as_ref()));
            // FC16: roadmap reserved-section shape (prose Implementation
            // Issues / non-mermaid Dependency Graph). The FC11 analog for
            // roadmaps; error-level (absent from is_intrinsic_notice).
            errs.extend(check_roadmap_reserved_sections(doc, spec));
            // FC21: the milestone shape on a `roadmap/v2` roadmap; a no-op on
            // `roadmap/v1`. Error-level (absent from is_intrinsic_notice).
            errs.extend(check_fc21_milestones(doc, spec));
        }
        "VISION" => {
            errs.extend(check_vision_public(doc, cfg));
        }
        "Strategy" => {
            errs.extend(check_strategy_public(doc, cfg));
        }
        // FC23-FC26 are notice-level (in is_intrinsic_notice), so these two
        // arms change no exit code, only what the envelope reports.
        "Brief" => {
            errs.extend(check_fc23_summary_length(doc, spec));
        }
        "Design" => {
            errs.extend(check_fc24_key_order(doc, spec));
            errs.extend(check_fc25_provenance_opener(doc, spec));
            errs.extend(check_fc26_section_length(doc, spec));
        }
        _ => {}
    }

    errs
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::doc::{FieldValue, Section};
    use crate::formats::formats;
    use std::collections::HashMap;

    /// Every prose code resolves to a notice under both postures.
    ///
    /// A prose code missing from `is_intrinsic_notice` ships at error level
    /// to every repository pinned at `@main` on its next docs PR. That is
    /// the breaking arrival the requirements forbid, reached through a
    /// registration list rather than through a decision, which is why it is
    /// asserted rather than reviewed.
    #[test]
    fn prose_codes_are_notice_level_under_both_postures() {
        for code in ["FC10", "FC-CONVENTIONS"] {
            let err = ValidationError {
                file: "t.md".to_string(),
                line: 1,
                code: code.to_string(),
                message: String::new(),
            };
            for posture in [ReviewPosture::Draft, ReviewPosture::Ready] {
                assert!(
                    is_notice(&err, posture),
                    "{code} must be notice-level under {posture:?}"
                );
            }
            assert!(
                is_known_check_code(code),
                "{code} must be selectable with --check"
            );
        }
    }

    fn spec_for(schema: &str) -> FormatSpec {
        formats()
            .into_iter()
            .find(|f| f.schema_version == schema)
            .unwrap_or_else(|| panic!("no format for {}", schema))
    }

    fn fv(value: &str, line: usize) -> FieldValue {
        FieldValue::scalar(value, line)
    }

    fn sec(name: &str, line: usize) -> Section {
        Section {
            name: name.to_string(),
            line,
        }
    }

    fn make_doc(
        schema: &str,
        status: &str,
        fields: HashMap<String, FieldValue>,
        sections: Vec<Section>,
        body: Vec<String>,
    ) -> Doc {
        Doc {
            path: "test.md".to_string(),
            schema: schema.to_string(),
            status: status.to_string(),
            fields,
            sections,
            body,
            body_start_line: 1,
        }
    }

    // --- is_notice (ported from TestIsNotice) ---

    #[test]
    fn is_notice_only_schema_and_fc_advisory_codes() {
        // SCHEMA, FC07-FC13, and FC-CONVENTIONS are the notice-level
        // codes for v1. Each ships notice-level pending its respective
        // corpus-cleanup PR; removing any arm from is_notice promotes
        // the corresponding check to error in a one-line diff.
        for code in [
            "SCHEMA",
            "FC07",
            "FC08",
            "FC09",
            "FC10",
            "FC11",
            "FC12",
            "FC13",
            "FC14",
            "FC15",
            "FC-CONVENTIONS",
        ] {
            assert!(
                is_notice(
                    &ValidationError {
                        file: String::new(),
                        line: 0,
                        code: code.to_string(),
                        message: String::new(),
                    },
                    ReviewPosture::Draft
                ),
                "{} should be a notice",
                code
            );
        }
        // Always-enforced codes are errors in every posture (checked under
        // Draft, the more permissive one). L02/L06/L07 are excluded here —
        // they are draft-tolerable and surface as notices under Draft (see
        // draft_tolerable_codes_are_notices_under_draft_only below).
        for code in [
            "FC01", "FC02", "FC03", "FC04", "FC05", "FC06", "FC16", "L01", "L03", "L04", "L05",
            "R6", "R7", "R8", "R9",
        ] {
            assert!(
                !is_notice(
                    &ValidationError {
                        file: String::new(),
                        line: 0,
                        code: code.to_string(),
                        message: String::new(),
                    },
                    ReviewPosture::Draft
                ),
                "{} should not be a notice",
                code
            );
        }
    }

    #[test]
    fn draft_tolerable_codes_are_notices_under_draft_only() {
        // L02/L06/L07 surface as notices under Draft and errors under
        // Ready — the is_notice view of the draft-tolerable classification.
        for code in ["L02", "L06", "L07"] {
            let err = ValidationError {
                file: String::new(),
                line: 0,
                code: code.to_string(),
                message: String::new(),
            };
            assert!(
                is_notice(&err, ReviewPosture::Draft),
                "{} should be a notice under Draft",
                code
            );
            assert!(
                !is_notice(&err, ReviewPosture::Ready),
                "{} should not be a notice under Ready",
                code
            );
        }
    }

    #[test]
    fn posture_class_classifies_lifecycle_codes() {
        // The draft-tolerable set is exactly the lifecycle in-flight
        // findings L02/L06/L07/L09/L11.
        for code in ["L02", "L06", "L07", "L09", "L11"] {
            assert_eq!(
                posture_class(code),
                PostureClass::DraftTolerable,
                "{} must be draft-tolerable",
                code
            );
        }
        // Always-defect lifecycle findings and the FC-family are
        // always-enforced.
        for code in [
            "L01",
            "L03",
            "L04",
            "L05",
            "FC01",
            "FC06",
            "FC07",
            "FC14",
            "FC-CONVENTIONS",
            "SCHEMA",
            "R9",
        ] {
            assert_eq!(
                posture_class(code),
                PostureClass::AlwaysEnforced,
                "{} must be always-enforced",
                code
            );
        }
    }

    #[test]
    fn effective_severity_draft_tolerable_flips_with_posture() {
        // L02/L06/L07 are notices under Draft and errors under Ready: this
        // is the posture sensitivity that closes #197.
        for code in ["L02", "L06", "L07"] {
            assert_eq!(
                effective_severity(code, ReviewPosture::Draft),
                Severity::Notice,
                "{} must be a notice under Draft",
                code
            );
            assert_eq!(
                effective_severity(code, ReviewPosture::Ready),
                Severity::Error,
                "{} must be an error under Ready",
                code
            );
        }
    }

    #[test]
    fn effective_severity_always_enforced_is_posture_independent() {
        // Always-enforced codes resolve to the same severity in both
        // postures. SCHEMA/FC-advisory codes stay notices (intrinsic);
        // the always-defect lifecycle findings and structural FC codes
        // stay errors.
        for code in [
            "SCHEMA",
            "FC01",
            "FC06",
            "FC07",
            "FC14",
            "FC-CONVENTIONS",
            "L01",
            "L03",
            "L04",
            "L05",
            "R9",
        ] {
            assert_eq!(
                effective_severity(code, ReviewPosture::Draft),
                effective_severity(code, ReviewPosture::Ready),
                "{} must resolve identically in both postures",
                code
            );
        }
        // Intrinsic-notice membership is unchanged: SCHEMA/FC-advisory
        // notices, structural FC and always-defect L codes errors.
        assert_eq!(
            effective_severity("SCHEMA", ReviewPosture::Ready),
            Severity::Notice
        );
        assert_eq!(
            effective_severity("FC01", ReviewPosture::Draft),
            Severity::Error
        );
        assert_eq!(
            effective_severity("L01", ReviewPosture::Draft),
            Severity::Error
        );
    }

    /// L10 is a notice while a step plan is drafted and an error at ready,
    /// the posture the completion cascade runs. Like every lifecycle code,
    /// it is not a `--check` selection.
    #[test]
    fn l10_is_draft_tolerable_and_not_selectable() {
        assert_eq!(
            effective_severity("L10", ReviewPosture::Draft),
            Severity::Notice
        );
        assert_eq!(
            effective_severity("L10", ReviewPosture::Ready),
            Severity::Error
        );
        assert!(!is_known_check_code("L10"));
    }

    /// L11 is a notice while a design is drafted and an error at ready.
    /// Like every lifecycle code, it is not a `--check` selection.
    #[test]
    fn l11_is_draft_tolerable_and_not_selectable() {
        assert_eq!(posture_class("L11"), PostureClass::DraftTolerable);
        assert_eq!(
            effective_severity("L11", ReviewPosture::Draft),
            Severity::Notice
        );
        assert_eq!(
            effective_severity("L11", ReviewPosture::Ready),
            Severity::Error
        );
        assert!(!is_known_check_code("L11"));
    }

    /// L12 is a notice in both postures and, like every lifecycle code, not a
    /// `--check` selection. It is not draft-tolerable: it never becomes an
    /// error at ready.
    #[test]
    fn l12_is_an_intrinsic_notice_and_not_selectable() {
        assert_eq!(posture_class("L12"), PostureClass::AlwaysEnforced);
        assert_eq!(
            effective_severity("L12", ReviewPosture::Draft),
            Severity::Notice
        );
        assert_eq!(
            effective_severity("L12", ReviewPosture::Ready),
            Severity::Notice
        );
        assert!(!is_known_check_code("L12"));
    }

    /// FC20 is an error in both postures.
    ///
    /// It shipped notice-level only because the corpus it inherited was
    /// dirty. The repo's promotion rule is that a finding earns error level
    /// when the failure it describes is silent and permissive, and a stale
    /// prose reference is the textbook case: the document validates clean
    /// and the reader finds out by clicking. With the corpus clean, nothing
    /// stands between the check and error level.
    #[test]
    fn fc20_is_an_error_in_both_postures() {
        for posture in [ReviewPosture::Draft, ReviewPosture::Ready] {
            assert_eq!(
                effective_severity("FC20", posture),
                Severity::Error,
                "FC20 is error-level in every posture"
            );
        }
        assert!(is_known_check_code("FC20"), "--check FC20 must select it");
    }

    /// The two legality codes are selectable and error-level, and the
    /// selectable set is exactly the documented one. Membership is asserted
    /// over the full list AND non-membership over every unused code in the
    /// two families' plausible ranges, so a third code added without a
    /// decision fails here rather than passing because nobody enumerated it.
    #[test]
    fn the_legality_codes_are_selectable_and_the_set_gained_exactly_two() {
        for code in ["R10", "R11"] {
            assert!(is_known_check_code(code), "{code} must be selectable");
            for posture in [ReviewPosture::Draft, ReviewPosture::Ready] {
                assert_eq!(
                    effective_severity(code, posture),
                    Severity::Error,
                    "{code} is error-level in every posture"
                );
            }
        }

        let expected = [
            "SCHEMA",
            "FC01",
            "FC02",
            "FC03",
            "FC04",
            "FC05",
            "FC06",
            "FC07",
            "FC08",
            "FC09",
            "FC10",
            "FC11",
            "FC12",
            "FC13",
            "FC14",
            "FC15",
            "FC16",
            "FC17",
            "FC18",
            "FC19",
            "FC20",
            "FC21",
            "FC22",
            "FC23",
            "FC24",
            "FC25",
            "FC26",
            "FC-CONVENTIONS",
            "R6",
            "R7",
            "R8",
            "R9",
            "R10",
            "R11",
        ];
        for code in expected {
            assert!(is_known_check_code(code), "{code} must be selectable");
        }
        // Nothing beyond the listed set is selectable. Sweeping both families
        // rather than naming a couple of neighbours is what makes this an
        // "exactly" assertion: any code added to the registry without also
        // being added to `expected` above fails here.
        let known: std::collections::HashSet<&str> = expected.iter().copied().collect();
        for n in 1..=40u32 {
            for code in [format!("R{n}"), format!("FC{n:02}"), format!("FC{n}")] {
                if known.contains(code.as_str()) {
                    continue;
                }
                assert!(
                    !is_known_check_code(&code),
                    "{code} is selectable but is not in the documented set"
                );
            }
        }
        for code in ["R5", "FC99", "L01", "IO", "fc01", ""] {
            assert!(!is_known_check_code(code), "{code} must not be selectable");
        }
    }

    /// The legality change adds two codes and touches no format's structural
    /// section contract. A required-sections edit would surface as an FC04 or
    /// FC15 change across the corpus, which is not what this work is for.
    #[test]
    fn the_legality_change_alters_no_required_section_list() {
        use crate::formats::formats;
        // The lists are compared element for element, not by length. The
        // `required_sections` doc comment makes element order contractual --
        // FC15 enforces it -- so a rename or a reorder has to fail here, and a
        // length check would let both through.
        let expected: &[(&str, &[&str])] = &[
            (
                "comp/v1",
                &[
                    "Status",
                    "Market Overview",
                    "Competitors",
                    "Comparative Matrix",
                    "Opportunities",
                    "Implications",
                    "References",
                ],
            ),
            (
                "design/v1",
                &[
                    "Status",
                    "Context and Problem Statement",
                    "Decision Drivers",
                    "Considered Options",
                    "Decision Outcome",
                    "Solution Architecture",
                    "Implementation Approach",
                    "Security Considerations",
                    "Consequences",
                ],
            ),
            (
                "prd/v1",
                &[
                    "Status",
                    "Problem Statement",
                    "Goals",
                    "User Stories",
                    "Requirements",
                    "Acceptance Criteria",
                    "Out of Scope",
                ],
            ),
            (
                "vision/v1",
                &[
                    "Status",
                    "Thesis",
                    "Audience",
                    "Value Proposition",
                    "Org Fit",
                    "Success Criteria",
                    "Non-Goals",
                ],
            ),
            (
                "roadmap/v1",
                &[
                    "Status",
                    "Theme",
                    "Features",
                    "Sequencing Rationale",
                    "Progress",
                    "Implementation Issues",
                    "Dependency Graph",
                ],
            ),
            (
                "plan/v1",
                &[
                    "Status",
                    "Scope Summary",
                    "Decomposition Strategy",
                    "Implementation Issues",
                    "Dependency Graph",
                    "Implementation Sequence",
                ],
            ),
            (
                "strategy/v1",
                &[
                    "Status",
                    "Strategic Context",
                    "Defensibility Thesis",
                    "Building Blocks",
                    "Coordination Dependencies",
                    "Bet-Specific Falsifiability",
                    "Non-Goals",
                    "Downstream Artifacts",
                ],
            ),
            (
                "brief/v1",
                &[
                    "Status",
                    "Problem Statement",
                    "User Outcome",
                    "User Journeys",
                    "Scope Boundary",
                ],
            ),
        ];
        for (schema, sections) in expected {
            let spec = formats()
                .into_iter()
                .find(|f| f.schema_version == *schema)
                .unwrap_or_else(|| panic!("no format for {schema}"));
            assert_eq!(
                spec.required_sections, *sections,
                "{schema} required sections (order is contractual)"
            );
        }
    }

    #[test]
    fn is_known_check_code_covers_per_file_codes_only() {
        for code in [
            "SCHEMA",
            "FC01",
            "FC02",
            "FC03",
            "FC04",
            "FC05",
            "FC06",
            "FC07",
            "FC08",
            "FC09",
            "FC10",
            "FC11",
            "FC12",
            "FC13",
            "FC14",
            "FC15",
            "FC16",
            "FC-CONVENTIONS",
            "R6",
            "R7",
            "R8",
            "R9",
        ] {
            assert!(
                is_known_check_code(code),
                "{} should be a known check code",
                code
            );
        }
        // Lifecycle codes are not per-file-selectable; typos and non-codes reject.
        for code in ["L01", "L05", "FC1", "FC99", "R5", "IO", "fc01", ""] {
            assert!(
                !is_known_check_code(code),
                "{} should not be a known check code",
                code
            );
        }
    }

    /// Every Markdown fixture under `crates/`, the per-file corpora of both
    /// crates included.
    fn fixture_docs() -> Vec<std::path::PathBuf> {
        let crates = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("..");
        let mut out = Vec::new();
        let mut stack = vec![crates];
        while let Some(dir) = stack.pop() {
            let Ok(entries) = std::fs::read_dir(&dir) else {
                continue;
            };
            for entry in entries.flatten() {
                let path = entry.path();
                if path.is_dir() {
                    if path.file_name().is_some_and(|n| n != "target") {
                        stack.push(path);
                    }
                } else if path.extension().is_some_and(|e| e == "md")
                    && path.components().any(|c| c.as_os_str() == "fixtures")
                {
                    out.push(path);
                }
            }
        }
        out.sort();
        out
    }

    /// A format's `applicable_checks` list names every selectable code its
    /// fixtures emit. A check added to the dispatch without its code joining
    /// the list would leave a subset run's `checks_not_run` short, so a run
    /// that skipped the new check would not say so.
    /// Runs one fixture through its format's checks and returns the format
    /// it routed to (`None` when it doesn't parse) and a line for each
    /// selectable code it emitted that the format's list leaves out.
    fn uncovered_codes(path: &std::path::Path) -> (Option<String>, Vec<String>) {
        let base = path.file_name().unwrap().to_string_lossy().to_string();
        let spec = crate::formats::detect_format(&base);
        let Ok(doc) = crate::frontmatter::parse_doc(path) else {
            return (None, Vec::new());
        };
        let applicable = applicable_checks(spec.as_ref());
        // R7, R8 and R9 fire only outside private visibility, so every
        // fixture runs public. R9 then stops a private-only format before
        // its other checks, so that format runs private as well. (Each Plan
        // and Roadmap run probes `gh` for FC09, which is why the rest don't
        // run twice.)
        let visibilities: &[&str] = match &spec {
            Some(s) if s.private => &["public", "private"],
            _ => &["public"],
        };
        let mut missing = Vec::new();
        for &visibility in visibilities {
            let cfg = Config {
                custom_statuses: HashMap::new(),
                visibility: visibility.to_string(),
                allow_untracked_acs: false,
            };
            let found = match &spec {
                Some(s) => validate_file(&doc, s, &cfg),
                None => validate_prose(&doc, &cfg),
            };
            for e in found {
                if e.code == "SCHEMA" || !is_known_check_code(&e.code) {
                    continue;
                }
                if !applicable.contains(&e.code.as_str()) {
                    missing.push(format!("{} emitted {}", path.display(), e.code));
                }
            }
        }
        let name = spec.map_or("Prose".to_string(), |s| s.name);
        (Some(name), missing)
    }

    /// A format's `applicable_checks` list names every selectable code its
    /// fixtures emit. A check added to the dispatch without its code joining
    /// the list would leave a subset run's `checks_not_run` short, so a run
    /// that skipped the new check would not say so.
    #[test]
    fn applicable_checks_cover_every_code_the_fixtures_emit() {
        let docs = fixture_docs();
        // The `gh` probe behind FC09 dominates the run time, so the fixtures
        // are spread over a few threads.
        let chunk = docs.len().div_ceil(8).max(1);
        let results: Vec<(Option<String>, Vec<String>)> = std::thread::scope(|scope| {
            let handles: Vec<_> = docs
                .chunks(chunk)
                .map(|part| {
                    scope.spawn(move || part.iter().map(|p| uncovered_codes(p)).collect::<Vec<_>>())
                })
                .collect();
            handles
                .into_iter()
                .flat_map(|h| h.join().unwrap())
                .collect()
        });
        let mut by_format: HashMap<String, usize> = HashMap::new();
        let mut missing = Vec::new();
        for (name, lines) in results {
            if let Some(name) = name {
                *by_format.entry(name).or_default() += 1;
            }
            missing.extend(lines);
        }
        missing.sort();
        missing.dedup();
        assert!(
            missing.is_empty(),
            "codes missing from applicable_checks:\n{}",
            missing.join("\n")
        );
        // The corpus has to reach every format, or a format's list goes
        // unchecked without anyone noticing.
        for spec in formats() {
            assert!(
                by_format.contains_key(&spec.name),
                "no fixture reaches format {}",
                spec.name
            );
        }
    }

    #[test]
    fn applicable_checks_are_sorted_selectable_and_format_scoped() {
        for spec in formats() {
            let list = applicable_checks(Some(&spec));
            let mut sorted = list.clone();
            sorted.sort_unstable();
            sorted.dedup();
            assert_eq!(list, sorted, "{} list is not sorted and unique", spec.name);
            for code in &list {
                assert!(is_known_check_code(code), "{code} is not selectable");
            }
            assert!(!list.contains(&"SCHEMA"));
        }
        let prose = applicable_checks(None);
        assert_eq!(prose, vec!["FC-CONVENTIONS", "FC10", "FC20"]);
        let design = formats().into_iter().find(|s| s.name == "Design").unwrap();
        let design = applicable_checks(Some(&design));
        assert!(design.contains(&"FC03"));
        for plan_only in ["FC11", "FC12", "FC14", "FC17", "FC22", "FC16", "FC21", "R9"] {
            assert!(!design.contains(&plan_only), "{plan_only} on a DESIGN");
        }
    }

    // --- validate_file (ported from TestBriefValidation ValidateFile cases) ---

    fn brief_fields(status: &str) -> HashMap<String, FieldValue> {
        let mut m = HashMap::new();
        m.insert("status".to_string(), fv(status, 2));
        m.insert("problem".to_string(), fv("a problem", 3));
        m.insert("outcome".to_string(), fv("an outcome", 4));
        m
    }

    fn brief_sections(omit: &str) -> Vec<Section> {
        let spec = spec_for("brief/v1");
        spec.required_sections
            .iter()
            .enumerate()
            .filter(|(_, name)| name.as_str() != omit)
            .map(|(i, name)| sec(name, i + 1))
            .collect()
    }

    fn brief_body(status: &str) -> Vec<String> {
        vec!["## Status".to_string(), String::new(), status.to_string()]
    }

    #[test]
    fn validate_file_well_formed_brief_passes() {
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "public".to_string(),
            allow_untracked_acs: false,
        };
        let doc = make_doc(
            "brief/v1",
            "Draft",
            brief_fields("Draft"),
            brief_sections(""),
            brief_body("Draft"),
        );
        let errs = validate_file(&doc, &spec_for("brief/v1"), &cfg);
        assert_eq!(errs.len(), 0, "expected no errors, got {:?}", errs);
    }

    #[test]
    fn validate_file_no_brief_specific_check_runs() {
        // BRIEF has no visibility-gated section and no custom check, so a
        // section that would be prohibited for a strategy doc must not
        // trigger any error.
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "public".to_string(),
            allow_untracked_acs: false,
        };
        let mut sections = brief_sections("");
        sections.push(sec("Competitive Considerations", 99));
        let doc = make_doc(
            "brief/v1",
            "Draft",
            brief_fields("Draft"),
            sections,
            brief_body("Draft"),
        );
        let errs = validate_file(&doc, &spec_for("brief/v1"), &cfg);
        assert_eq!(
            errs.len(),
            0,
            "expected no errors (no custom check for Brief), got {:?}",
            errs
        );
    }

    #[test]
    fn validate_file_schema_gate_returns_single_notice() {
        // A schema mismatch short-circuits: only the SCHEMA notice comes
        // back, not the FC01-FC04 errors that the missing fields would
        // otherwise produce.
        let cfg = Config::default();
        let doc = make_doc("design/v2", "Proposed", HashMap::new(), vec![], vec![]);
        let errs = validate_file(&doc, &spec_for("design/v1"), &cfg);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "SCHEMA");
        assert!(is_notice(&errs[0], ReviewPosture::Draft));
    }

    // --- validate_file R9 dispatch (comp/v1 private-only gate) ---

    fn comp_fields(status: &str) -> HashMap<String, FieldValue> {
        let mut m = HashMap::new();
        m.insert("status".to_string(), fv(status, 2));
        m.insert("problem".to_string(), fv("a problem", 3));
        m.insert("scope".to_string(), fv("a scope", 4));
        m
    }

    fn comp_sections(omit: &str) -> Vec<Section> {
        let spec = spec_for("comp/v1");
        spec.required_sections
            .iter()
            .enumerate()
            .filter(|(_, name)| name.as_str() != omit)
            .map(|(i, name)| sec(name, i + 1))
            .collect()
    }

    #[test]
    fn validate_file_comp_passes_under_private() {
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "private".to_string(),
            allow_untracked_acs: false,
        };
        let doc = make_doc(
            "comp/v1",
            "Draft",
            comp_fields("Draft"),
            comp_sections(""),
            vec!["## Status".to_string(), String::new(), "Draft".to_string()],
        );
        let errs = validate_file(&doc, &spec_for("comp/v1"), &cfg);
        assert_eq!(
            errs.len(),
            0,
            "expected no errors under private, got {:?}",
            errs
        );
    }

    #[test]
    fn validate_file_comp_public_yields_only_r9() {
        // Omit a required section to prove R9 short-circuits FC04.
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "public".to_string(),
            allow_untracked_acs: false,
        };
        let doc = make_doc(
            "comp/v1",
            "Draft",
            comp_fields("Draft"),
            comp_sections("Implications"),
            vec!["## Status".to_string(), String::new(), "Draft".to_string()],
        );
        let errs = validate_file(&doc, &spec_for("comp/v1"), &cfg);
        assert_eq!(
            errs.len(),
            1,
            "expected exactly one R9 error, got {:?}",
            errs
        );
        assert_eq!(errs[0].code, "R9", "R9 must fire before FC checks");
    }

    // --- a reopened milestone (docs/designs/DESIGN-milestone-verdicts.md) ---

    /// A `roadmap/v2` roadmap whose milestone AB1 reads `status`, after the
    /// Progress lines `progress`.
    fn milestone_roadmap(status: &str, progress: &str) -> String {
        format!(
            "---\nschema: roadmap/v2\nstatus: Active\ntheme: |\n  Plugins a maintainer can find.\n\
             scope: |\n  The loader and the registry.\n---\n\n\
             # ROADMAP: plugins\n\n\
             ## Status\n\nActive\n\n\
             ## Theme\n\nPlugins a maintainer can find.\n\n\
             ## Features\n\n\
             ### AB1: Loader\n\n\
             **Outcome:** A maintainer who installed three plugins sees each one listed.\n\n\
             **Evidence:**\n\
             - A reviewer, from a clean install with three sample plugins, runs the\n  \
               list command and sees exactly those three names.\n\
             - The same reviewer removes a manifest and sees the plugin skipped by name.\n\n\
             **Left open:** None\n\n\
             **Dependencies:** None\n\
             **Status:** {status}\n\
             **Delivered:** acme/widgets#12\n\n\
             ### AB2: Registry\n\n\
             **Outcome:** A maintainer finds a plugin by name.\n\n\
             **Evidence:**\n\
             - A reviewer runs the find command and sees the plugin's path.\n\n\
             **Left open:** None\n\n\
             **Dependencies:** AB1\n\
             **Status:** Not started\n\n\
             ## Sequencing Rationale\n\nThe loader comes first because the registry reads what it loads.\n\n\
             ## Progress\n\n{progress}\n\n\
             ## Implementation Issues\n\n\
             <!-- Populated by `shirabe roadmap populate`. Do not fill manually. -->\n\n\
             | Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n\n\
             ## Dependency Graph\n\n\
             <!-- Populated by `shirabe roadmap populate`. Do not fill manually. -->\n\n\
             ```mermaid\ngraph TD\n```\n"
        )
    }

    /// The errors (not the notices) a document gets under the Ready posture.
    fn blocking_errors(md: &str) -> Vec<ValidationError> {
        let path = "docs/roadmaps/ROADMAP-plugins.md";
        let doc = crate::frontmatter::parse_doc_bytes(path, md.as_bytes()).expect("parse");
        let spec = formats()
            .into_iter()
            .find(|f| f.accepts_schema("roadmap/v2"))
            .expect("a format accepts roadmap/v2");
        validate_file(&doc, &spec, &Config::default())
            .into_iter()
            .filter(|e| !is_notice(e, ReviewPosture::Ready))
            .collect()
    }

    /// A milestone that read Done and went back to In progress on a reported
    /// failure, with the reopen's Progress line, validates clean: FC21 checks
    /// the Status is one of its four values and compares nothing with an
    /// earlier version of the roadmap.
    #[test]
    fn a_reopened_milestone_roadmap_validates_clean() {
        let verified = "- 2026-10-01: AB1 and AB2 started\n\
                        - 2026-10-05: AB1 -- verified, checked by coordinate-plugins \
                        (https://github.com/acme/widgets/issues/7#issuecomment-101, 0123abcd)";
        let done = milestone_roadmap("Done", verified);
        let errs = blocking_errors(&done);
        assert!(
            errs.is_empty(),
            "the Done roadmap must validate clean, got {errs:?}"
        );

        let reopened = milestone_roadmap(
            "In progress",
            &format!(
                "{verified}\n- 2026-10-09: AB1 -- reopened: clause 2 failed, reported by an operator \
                 (https://github.com/acme/widgets/issues/7#issuecomment-102, 89abcdef)"
            ),
        );
        let errs = blocking_errors(&reopened);
        assert!(
            errs.is_empty(),
            "the reopened roadmap must validate clean, got {errs:?}"
        );
        assert!(reopened.contains("**Status:** In progress\n**Delivered:** acme/widgets#12"));

        // FC21 does run on this document: a Status outside its four values
        // is reported.
        let errs = blocking_errors(&milestone_roadmap("Reopened", verified));
        assert!(
            errs.iter().any(|e| e.code == "FC21"),
            "a Status outside the four values must be an FC21 error, got {errs:?}"
        );
    }

    /// The milestone roadmap with the roadmap's issue in its frontmatter and
    /// `**Issue:** <value>` under AB2, and the 1-indexed line of that Issue
    /// line.
    fn with_issue_pointers(frontmatter_issue: &str, value: &str) -> (String, usize) {
        let md = milestone_roadmap("In progress", "- 2026-10-01: AB1 started")
            .replacen(
                "status: Active\n",
                &format!("status: Active\nissue: {frontmatter_issue}\n"),
                1,
            )
            .replacen(
                "**Dependencies:** AB1\n",
                &format!("**Issue:** {value}\n**Dependencies:** AB1\n"),
                1,
            );
        let line = md
            .lines()
            .position(|l| l.starts_with("**Issue:**"))
            .expect("the Issue line")
            + 1;
        (md, line)
    }

    /// The issue pointers roadmap-issues.sh records validate clean: the
    /// frontmatter `issue: owner/repo#n`, and a milestone's `**Issue:**`
    /// naming its recorded issue, in the roadmap's repository or another.
    /// A bare repository is no pointer and is refused.
    #[test]
    fn roadmap_issue_pointers_validate_clean() {
        for value in ["acme/widgets#41", "other/widgets#3", "acme/search.rs#7"] {
            let (md, _) = with_issue_pointers("acme/widgets#40", value);
            let errs = blocking_errors(&md);
            assert!(
                errs.is_empty(),
                "'**Issue:** {value}' must validate clean, got {errs:?}"
            );
        }
    }

    /// A milestone's `**Issue:**` that isn't `owner/repo#n` is an FC21 error
    /// naming the milestone, the value and its line: a bare repository of
    /// the roadmap's owner or another, an empty value, a `#n` with no
    /// repository, an issue URL, and the malformed shapes. So is a
    /// frontmatter `issue:` that isn't `owner/repo#n`.
    #[test]
    fn a_malformed_roadmap_issue_pointer_is_refused() {
        for value in [
            "acme/widgets",
            "other/widgets",
            "",
            "#12",
            "https://github.com/acme/widgets/issues/12",
            "owner/repo/extra",
            "owner/..",
            "owner/.",
            "acme/widgets#0",
        ] {
            let (md, line) = with_issue_pointers("acme/widgets#40", value);
            let errs = blocking_errors(&md);
            let quoted = format!("'**Issue:** {value}' at line {line}");
            let hit = errs
                .iter()
                .find(|e| e.code == "FC21" && e.message.contains(&quoted));
            let Some(hit) = hit else {
                panic!("'**Issue:** {value}' must be an FC21 error naming its line, got {errs:?}");
            };
            assert_eq!(hit.line, line, "the finding sits on the Issue line");
            assert!(
                hit.message.contains("AB2"),
                "the message names the milestone: {}",
                hit.message
            );
            assert!(
                !hit.message.contains("lands"),
                "a bare owner/repo is no longer where an issue lands: {}",
                hit.message
            );
        }
        for fm in ["acme/widgets", "acme/widgets#x", "acme/../x#3"] {
            let (md, _) = with_issue_pointers(fm, "acme/widgets#41");
            let errs = blocking_errors(&md);
            let hit = errs
                .iter()
                .find(|e| e.code == "FC21" && e.message.contains(&format!("'issue: {fm}'")));
            let Some(hit) = hit else {
                panic!("frontmatter 'issue: {fm}' must be an FC21 error, got {errs:?}");
            };
            assert_eq!(hit.line, 4, "the finding sits on the frontmatter line");
        }
    }

    /// The milestone roadmap with `<lines>` under AB2, after its Issue line
    /// and before its Dependencies line.
    fn with_ab2_lines(lines: &str) -> String {
        let (md, _) = with_issue_pointers("acme/widgets#40", "acme/widgets#41");
        md.replacen(
            "**Issue:** acme/widgets#41\n",
            &format!("**Issue:** acme/widgets#41\n{lines}"),
            1,
        )
    }

    /// A leftover `**Public title:**` or `**Public text:**` line is an
    /// unknown field FC21 doesn't read: one of each validates clean.
    #[test]
    fn roadmap_public_fields_validate_clean() {
        let md = with_ab2_lines(
            "**Public title:** Find a plugin by name\n**Public text:** A command that finds a plugin by name.\n",
        );
        let errs = blocking_errors(&md);
        assert!(
            errs.is_empty(),
            "the public fields must validate clean, got {errs:?}"
        );
    }

    /// Either public field repeated is no longer reported: FC21 holds no
    /// rule about either line.
    #[test]
    fn a_repeated_roadmap_public_field_is_not_reported() {
        for field in ["Public title", "Public text"] {
            let md = with_ab2_lines(&format!(
                "**Public title:** Find a plugin\n**Public text:** A command.\n**{field}:** Again\n"
            ));
            let errs = blocking_errors(&md);
            assert!(
                errs.is_empty(),
                "a repeated '**{field}:**' must validate clean, got {errs:?}"
            );
        }
    }
}
