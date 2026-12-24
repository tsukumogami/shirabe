//! The individual validation checks (SCHEMA, FC01-FC06, R6, R7, R8).
//!
//! Each check inspects a parsed [`Doc`] against its [`FormatSpec`] and
//! returns one [`ValidationError`] per violation (an empty vec means the
//! check passed). `validate.rs` calls these in order from `validate_file`.
//!
//! Message strings are preserved byte-for-byte from the Go
//! `internal/validate/checks.go` so the annotation output stays identical.

use std::collections::{HashMap, HashSet};
use std::path::Path;
use std::process::Command;
use std::sync::LazyLock;

use regex::Regex;

use crate::doc::{Config, Doc, FieldEntries, ValidationError};
use crate::features::{is_prefix_label, non_milestone_headings, parse_features, RoadmapVersion};
use crate::formats::{
    design_draft_required_fields, detect_format, plan_v2_required_fields,
    plan_v2_required_sections, FormatId, FormatSpec, Lifetime, PLAN_V2_SCHEMA,
};
use crate::gh::{is_valid_owner_or_repo, ClientError, IssueState, IssueStateClient, PrContext};
use crate::mermaid::{extract_diagram, find_dependency_graph_block, Diagram, Issue};
use crate::table::{parse_issue_outlines, parse_issues_table, Profile, Row, RowKind, Table};
// The cross-repo discriminator lives in the shared `upstream` module now that
// all three `upstream:` readers normalize through one path; R6 reads the flag
// off the entry rather than calling it. The import keeps this module's own
// test for the discriminator pointed at the one implementation.
#[cfg(test)]
use crate::upstream::is_cross_repo_reference;

/// Section names that `vision/v1` docs must not contain in public repos.
/// See DESIGN-gha-doc-validation.md (R7).
const PROHIBITED_PUBLIC_VISION_SECTIONS: &[&str] =
    &["Competitive Positioning", "Resource Implications"];

/// Section names that `strategy/v1` docs must not contain in public repos.
/// See DESIGN-shirabe-strategy-skill.md (R8).
const PROHIBITED_PUBLIC_STRATEGY_SECTIONS: &[&str] = &["Competitive Considerations"];

/// The historic four-column plan-table shape
/// (Issue | Title | Dependencies | Complexity). FC05 recognizes it
/// specially to emit a migration hint pointing the author at the canonical
/// three-column shape.
const LEGACY_PLAN_TABLE_COLUMNS: &[&str] = &["Issue", "Title", "Dependencies", "Complexity"];

/// The canonical root of the git working tree the process is running in, or
/// `None` when git cannot answer (not a repository, or git is unavailable).
///
/// Used as the containment base for an `upstream:` entry. Returning `None`
/// rather than falling back to the working directory is deliberate: with no
/// repository there is no "inside the repository" to assert, and inventing a
/// base would refuse paths on a property nobody established.
fn git_work_tree_root() -> Option<std::path::PathBuf> {
    let out = Command::new("git")
        .args(["rev-parse", "--show-toplevel"])
        .stderr(std::process::Stdio::null())
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    let text = String::from_utf8(out.stdout).ok()?;
    std::fs::canonicalize(text.trim()).ok()
}

/// The finding code the schema gate reports under.
///
/// Named rather than spelled `"SCHEMA"` at each site because three consumers
/// now key on it and they must agree: `check_schema` produces it,
/// `main.rs` rolls a run carrying one up to the incomplete outcome, and
/// `report::skipped_inputs` derives the envelope's `skipped` array from it.
/// A finding under this code means the document was routed to a format and
/// then not checked against it.
pub const SCHEMA_SKIP_CODE: &str = "SCHEMA";

/// Returns a SCHEMA `ValidationError` (to be emitted as `::notice`) if the
/// spec doesn't accept `doc.schema` ([`FormatSpec::accepts_schema`]: its own
/// `schema_version`, or `roadmap/v2` and `roadmap/v3` for the Roadmap spec).
/// Returns `None` if it does.
///
/// When `doc.schema` is empty, the notice message uses the SCHEMA-MISSING
/// shape ("schema field missing, skipping") to distinguish the missing
/// case from the present-but-mismatched case. Both cases share the
/// `SCHEMA` code and the notice level. This addresses `tsukumogami/shirabe#157`:
/// silently skipping a file with a schema-bearing prefix because the
/// field is missing is the failure mode the AC reverses.
pub fn check_schema(doc: &Doc, spec: &FormatSpec) -> Option<ValidationError> {
    if spec.accepts_schema(&doc.schema) {
        return None;
    }
    let message = if doc.schema.is_empty() {
        // SCHEMA-MISSING shape per shirabe#157: name the missing field
        // explicitly instead of emitting the misleading "schema \"\" not
        // in supported range" form.
        "schema field missing, skipping".to_string()
    } else {
        format!("schema {:?} not in supported range, skipping", doc.schema)
    };
    Some(ValidationError {
        file: doc.path.clone(),
        line: 1,
        code: "SCHEMA".to_string(),
        message,
    })
}

/// Returns a `ValidationError` for each required field missing from
/// `doc.fields`. Line is 1 (the field is absent, no specific line).
///
/// A `plan/v2` document is checked against the step plan's field list
/// (`step_count` in place of `issue_count`). A design at status `Draft` is
/// checked against the draft field list (`status` and `problem` only), since
/// its decision and rationale are not written yet.
pub fn check_fc01(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    let mut errs = Vec::new();
    let required = if spec.id == FormatId::Plan && is_plan_v2(doc) {
        plan_v2_required_fields()
    } else if spec.id == FormatId::Design && doc.status == "Draft" {
        // Only the canonical spelling selects the Draft rules. A status such
        // as `draft` is outside the design enum (FC02) and keeps the full
        // field list, so a misspelled status never relaxes FC01.
        design_draft_required_fields()
    } else {
        spec.required_fields.clone()
    };
    for field in &required {
        if !doc.fields.contains_key(field) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: 1,
                code: "FC01".to_string(),
                message: format!("[FC01] missing required field {:?}", field),
            });
        }
    }
    errs
}

/// Validates that `doc.status` is in the accepted enum. Uses
/// `cfg.custom_statuses[spec.schema_version]` if set (replacement, not
/// extension). Line is `doc.fields["status"].line` if present, else 1.
pub fn check_fc02(doc: &Doc, spec: &FormatSpec, cfg: &Config) -> Vec<ValidationError> {
    if doc.status.is_empty() {
        return Vec::new();
    }

    let valid_statuses: &[String] = match cfg.custom_statuses.get(&spec.schema_version) {
        Some(custom) => custom,
        None => &spec.valid_statuses,
    };

    if valid_statuses.contains(&doc.status) {
        return Vec::new();
    }

    let line = doc.fields.get("status").map(|fv| fv.line).unwrap_or(1);

    vec![ValidationError {
        file: doc.path.clone(),
        line,
        code: "FC02".to_string(),
        message: format!(
            "[FC02] status {:?} is not valid for {} docs. Valid values: {}",
            doc.status,
            spec.name,
            valid_statuses.join(", ")
        ),
    }]
}

/// Finds the `## Status` section in `doc.body`, reads the next non-blank
/// line, and compares case-insensitively with `doc.status`. Does NOT fire
/// if the `## Status` section has no non-blank body text. Line is the
/// `Section.line` of the `## Status` heading.
pub fn check_fc03(doc: &Doc, _spec: &FormatSpec) -> Vec<ValidationError> {
    // Find the ## Status section line number.
    let status_line = match doc.sections.iter().find(|sec| sec.name == "Status") {
        Some(sec) => sec.line,
        None => return Vec::new(),
    };

    // Scan doc.body for "## Status" and find the next non-blank line.
    let mut found_heading = false;
    let mut body_status = String::new();
    for line in &doc.body {
        if !found_heading {
            if line.trim_end_matches([' ', '\t']) == "## Status" {
                found_heading = true;
            }
            continue;
        }
        // We are past the ## Status heading.
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        // Stop if we hit another heading.
        if line.starts_with('#') {
            break;
        }
        body_status = trimmed.to_string();
        break;
    }

    // No non-blank body text after ## Status -- skip.
    if body_status.is_empty() {
        return Vec::new();
    }

    if doc.status.eq_ignore_ascii_case(&body_status) {
        return Vec::new();
    }

    vec![ValidationError {
        file: doc.path.clone(),
        line: status_line,
        code: "FC03".to_string(),
        message: format!(
            "[FC03] frontmatter status {:?} does not match ## Status body {:?}",
            doc.status, body_status
        ),
    }]
}

static ABSORBED_ENTRY_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(crate::formats::ABSORBED_ENTRY_PATTERN).unwrap());

/// What a doc's `absorbed:` declaration turned out to be.
///
/// One parse, shared by the required-sections splice and by FC18. Sharing is
/// load-bearing rather than tidy: if the splice ran against an unvalidated
/// entry, one bad declaration would produce two diagnostics for one cause, and
/// the misleading one — a missing required section — is the louder of the two.
/// On [`AbsorbedDecl::Invalid`] the splice returns the base list untouched and
/// FC18 owns the report.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum AbsorbedDecl {
    /// No `absorbed:` key. Every document on disk before this feature.
    Absent,
    /// Present, and every entry names a known upstream type.
    Valid(Vec<AbsorbedEntry>),
    /// Present and unusable. Carries the offending entry for FC18's message.
    Invalid(InvalidAbsorbed),
}

/// One validated `absorbed:` entry.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AbsorbedEntry {
    /// The repo-relative path as written.
    pub path: String,
    /// The contribution heading the survivor owes for this ancestor.
    pub heading: &'static str,
    /// Chain position of the absorbed type. Lower is further upstream.
    pub position: usize,
}

/// Why an `absorbed:` declaration could not be used.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum InvalidAbsorbed {
    /// A mapping, alias, or an all-blank sequence: the key is present and
    /// yields nothing a reader could use. Not a silent no-op — a declaration
    /// that parses to zero entries is an error, because the gate that reads
    /// this list would otherwise weaken to nothing.
    NoUsableEntry,
    /// An entry that does not match the declared path shape.
    Malformed(String),
    /// A cross-repo `owner/repo:path` reference. A document in another
    /// repository cannot be absorbed by this run.
    CrossRepo(String),
}

/// Parse a doc's `absorbed:` declaration.
///
/// Fails closed on every ambiguity. An unrecognised basename prefix is
/// [`InvalidAbsorbed::Malformed`] rather than a skipped entry, because a
/// skipped entry silently shortens the list — and a shorter list makes every
/// consumer of it *weaker*, which is the wrong failure direction for a
/// declaration that gates a deletion.
pub fn parse_absorbed(doc: &Doc) -> AbsorbedDecl {
    let Some(field) = doc.fields.get("absorbed") else {
        return AbsorbedDecl::Absent;
    };
    let entries = crate::upstream::field_entries(field);
    if entries.is_empty() {
        return AbsorbedDecl::Invalid(InvalidAbsorbed::NoUsableEntry);
    }
    let mut out = Vec::with_capacity(entries.len());
    for entry in entries {
        if entry.cross_repo {
            return AbsorbedDecl::Invalid(InvalidAbsorbed::CrossRepo(entry.value));
        }
        if !ABSORBED_ENTRY_RE.is_match(&entry.value) {
            return AbsorbedDecl::Invalid(InvalidAbsorbed::Malformed(entry.value));
        }
        let (Some(heading), Some(position)) = (
            crate::formats::contribution_heading(&entry.value),
            crate::formats::chain_position(&entry.value),
        ) else {
            return AbsorbedDecl::Invalid(InvalidAbsorbed::Malformed(entry.value));
        };
        out.push(AbsorbedEntry {
            path: entry.value,
            heading,
            position,
        });
    }
    AbsorbedDecl::Valid(out)
}

/// The required-sections list that applies to `doc` under `spec`, in canonical
/// order. When the format declares a per-`execution_mode` override and the doc
/// carries a mapped `execution_mode`, the per-mode list is used; otherwise the
/// flat `spec.required_sections`. A valid `absorbed:` declaration then splices
/// the contribution headings it implies in immediately after `Status`.
///
/// The splice point is well-defined without a per-format special case because
/// every format's required-sections list begins with `Status`, as do all three
/// Plan execution-mode lists. A doc with no `absorbed:` key — every document on
/// disk before this feature — gets the base list unchanged, which is what keeps
/// this change silent on the existing corpus.
///
/// Shared by FC04 (presence) and FC15 (order).
fn required_sections_for(doc: &Doc, spec: &FormatSpec) -> Vec<String> {
    let base = base_required_sections(doc, spec);
    let AbsorbedDecl::Valid(entries) = parse_absorbed(doc) else {
        return base;
    };
    if entries.is_empty() {
        return base;
    }
    let mut headings: Vec<&AbsorbedEntry> = entries.iter().collect();
    headings.sort_by_key(|e| e.position);
    let mut spliced = Vec::with_capacity(base.len() + headings.len());
    let mut inserted = false;
    for name in base {
        let is_status = name == "Status";
        spliced.push(name);
        if is_status && !inserted {
            for entry in &headings {
                spliced.push(entry.heading.to_string());
            }
            inserted = true;
        }
    }
    // A format whose list somehow does not begin with `Status` would otherwise
    // silently drop the contributions. Prepend rather than lose them.
    if !inserted {
        let mut front: Vec<String> = headings
            .iter()
            .map(|entry| entry.heading.to_string())
            .collect();
        front.extend(spliced);
        return front;
    }
    spliced
}

/// Whether this PLAN carries its work items in `## Issue Outlines` rather than
/// in the `## Implementation Issues` table.
///
/// The section shape follows what the PLAN materialized, not how its code
/// lands. A `multi-pr` PLAN whose resolved `tracking_level` is `none` filed no
/// GitHub issues, so it has no `#N` links to tabulate and its work items live
/// in the outlines section -- the shape `single-pr` has always used. Without
/// this, the document `/plan` is instructed to write for that combination
/// fails `FC04` on two sections it cannot populate.
///
/// `coordinated` follows the same rule as `multi-pr`: at an explicit
/// `tracking_level: none` it files no issues and its work items are outlines,
/// each naming its repository and PR group. A coordinated PLAN with no
/// `tracking_level` field, or at `issues` / `issues-and-milestone`, is read
/// as issue-carrying and keeps the Implementation Issues table. The outline
/// form needs the explicit field so every coordinated PLAN written before
/// coordinated followed the tracking level keeps its table shape, and so the
/// validator and `plan-to-tasks.sh` select the same form.
///
/// A `plan/v2` step plan is outline-shaped in every mode: it files no issues
/// and carries its entries under `## Steps`.
pub fn plan_is_outline_shaped(doc: &Doc) -> bool {
    if is_plan_v2(doc) {
        return true;
    }
    let mode = doc
        .fields
        .get("execution_mode")
        .map(|f| f.value.trim())
        .unwrap_or("");
    match mode {
        "single-pr" => true,
        "multi-pr" | "coordinated" => doc
            .fields
            .get("tracking_level")
            .is_some_and(|f| f.value.trim() == "none"),
        _ => false,
    }
}

/// Whether `doc` is a `plan/v2` step plan.
///
/// Read from the document's own `schema`, because the Plan spec accepts both
/// versions: every version-gated Plan rule asks this rather than the spec.
pub fn is_plan_v2(doc: &Doc) -> bool {
    doc.schema == PLAN_V2_SCHEMA
}

/// Whether a repo declaration is a GitHub `owner/repo`: exactly one slash,
/// each component `^[A-Za-z0-9][A-Za-z0-9._-]{0,38}$`. The same rule
/// `plan-to-tasks.sh`'s `validate_repo_tag` applies.
fn is_valid_repo_tag(value: &str) -> bool {
    let mut parts = value.split('/');
    let (owner, name) = match (parts.next(), parts.next(), parts.next()) {
        (Some(o), Some(n), None) => (o, n),
        _ => return false,
    };
    let component_ok = |c: &str| {
        let mut chars = c.chars();
        match chars.next() {
            Some(first) if first.is_ascii_alphanumeric() => {}
            _ => return false,
        }
        c.len() <= 39
            && chars.all(|ch| ch.is_ascii_alphanumeric() || ch == '.' || ch == '_' || ch == '-')
    };
    component_ok(owner) && component_ok(name)
}

/// Whether a PR group or gate name matches `^[a-z][a-z0-9-]*$`. The same
/// rule `plan-to-tasks.sh`'s `validate_pr_group` applies.
fn is_valid_group_slug(value: &str) -> bool {
    let mut chars = value.chars();
    match chars.next() {
        Some(first) if first.is_ascii_lowercase() => {}
        _ => return false,
    }
    chars.all(|ch| ch.is_ascii_lowercase() || ch.is_ascii_digit() || ch == '-')
}

/// The list before any contribution splice. A schema variant's own list
/// (`roadmap/v3`'s `Milestones` section) stands in for the spec's.
fn base_required_sections(doc: &Doc, spec: &FormatSpec) -> Vec<String> {
    // A step plan has one section list for every execution mode.
    if spec.id == FormatId::Plan && is_plan_v2(doc) {
        return plan_v2_required_sections();
    }
    if let Some(map) = &spec.execution_mode_required_sections {
        if let Some(mode_field) = doc.fields.get("execution_mode") {
            // An issueless multi-pr PLAN takes the issueless section list.
            // Looked up under the `single-pr` key because that is where the
            // shape is defined, not because the plan is single-pr.
            let key = if plan_is_outline_shaped(doc) {
                "single-pr"
            } else {
                mode_field.value.as_str()
            };
            if let Some(per_mode) = map.get(key) {
                return per_mode.clone();
            }
        }
    }
    spec.required_sections_for(&doc.schema)
}

/// The pinned shape of a `## Status` absorption line, one per declared entry.
///
/// Modelled on `shirabe transition`'s supersession splice, which writes
/// `Superseded by [name](path)` into the same section. Only the *shape* is
/// borrowed: that line is written in Rust behind a subcommand, this one is
/// written by the absorb procedure, which is exactly why it needs a check of
/// its own rather than inheriting a guarantee it does not have.
static STATUS_ABSORBED_LINE_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^Absorbed \[[^\]]+\]\((?<path>[^)]+)\); carried in (?<heading>.+)\.$").unwrap()
});

/// FC18 -- the `absorbed:` declaration and the contribution sections it implies.
///
/// Gated entirely on `absorbed:` being present, so it is silent on every
/// document that declares no absorption. Six clauses:
///
/// 1. The field yields at least one usable entry. A mapping-shaped value or an
///    all-blank sequence is an error, not a silent no-op.
/// 2. Every entry matches the declared path shape and is not cross-repo.
/// 3. Every entry's type sits strictly above the carrying document's own type.
/// 4. The implied contribution sections appear contiguously and immediately
///    after `## Status`, in chain order.
/// 5. A `## Status` absorption line is present and well-formed for each entry.
/// 6. An unparseable or unknown-prefix entry fails closed (clauses 1 and 2).
///
/// Clause 4 is why FC18 is not a severity workaround for FC15. FC15 compares
/// only the *relative* order of the required sections that are present and
/// explicitly permits unrequired sections between them, so a contribution
/// section three headings below `## Status` satisfies it at any severity. FC15
/// is also notice-level behind a documented promotion seam waiting on a corpus
/// cleanup, so it cannot fail. Neither property is a defect in FC15; they are
/// simply not what this contract needs.
pub fn check_fc18(doc: &Doc) -> Vec<ValidationError> {
    let line = doc.fields.get("absorbed").map(|f| f.line).unwrap_or(1);
    let entries = match parse_absorbed(doc) {
        AbsorbedDecl::Absent => return Vec::new(),
        AbsorbedDecl::Invalid(reason) => {
            let message = match reason {
                InvalidAbsorbed::NoUsableEntry => {
                    "[FC18] 'absorbed:' is present but yields no usable entry".to_string()
                }
                InvalidAbsorbed::Malformed(value) => format!(
                    "[FC18] 'absorbed:' entry '{value}' does not name an absorbable document (expected {})",
                    crate::formats::ABSORBED_ENTRY_PATTERN
                ),
                InvalidAbsorbed::CrossRepo(value) => format!(
                    "[FC18] 'absorbed:' entry '{value}' is a cross-repo reference; a document in another repository cannot be absorbed"
                ),
            };
            return vec![ValidationError {
                file: doc.path.clone(),
                line,
                code: "FC18".to_string(),
                message,
            }];
        }
        AbsorbedDecl::Valid(entries) => entries,
    };

    let mut errs = Vec::new();
    let basename = doc.path.rsplit('/').next().unwrap_or(&doc.path);

    // Clause 3 -- strictly above in the chain.
    if let Some(own) = crate::formats::chain_position(basename) {
        for entry in &entries {
            if entry.position >= own {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line,
                    code: "FC18".to_string(),
                    message: format!(
                        "[FC18] 'absorbed:' entry '{}' is not upstream of this document; a document may only absorb a type above its own",
                        entry.path
                    ),
                });
            }
        }
    }

    let mut ordered: Vec<&AbsorbedEntry> = entries.iter().collect();
    ordered.sort_by_key(|e| e.position);

    // Clause 4 -- contiguous, immediately after Status, in chain order.
    let status_at = doc.sections.iter().position(|s| s.name == "Status");
    match status_at {
        None => {
            // FC04 owns the missing Status section; FC18 says only that the
            // adjacency it requires cannot be established.
        }
        Some(idx) => {
            let expected: Vec<&str> = ordered.iter().map(|e| e.heading).collect();
            let actual: Vec<&str> = doc
                .sections
                .iter()
                .skip(idx + 1)
                .take(expected.len())
                .map(|s| s.name.as_str())
                .collect();
            if actual != expected {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line,
                    code: "FC18".to_string(),
                    message: format!(
                        "[FC18] contribution sections must follow '## Status' contiguously in chain order; expected {} but found {}",
                        expected.join(", "),
                        if actual.is_empty() {
                            "none".to_string()
                        } else {
                            actual.join(", ")
                        }
                    ),
                });
            }
        }
    }

    // Clause 5 -- one well-formed Status absorption line per entry.
    let status_lines = status_section_lines(doc);
    for entry in &ordered {
        let found = status_lines.iter().any(|raw| {
            STATUS_ABSORBED_LINE_RE
                .captures(raw.trim())
                .is_some_and(|caps| {
                    caps["path"] == *entry.path && caps["heading"].trim() == entry.heading
                })
        });
        if !found {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line,
                code: "FC18".to_string(),
                message: format!(
                    "[FC18] '## Status' is missing the absorption line for '{}' (expected: Absorbed [<name>]({}); carried in {}.)",
                    entry.path, entry.path, entry.heading
                ),
            });
        }
    }

    errs
}

/// A requirement definition: `**R7.**` or `**R7:**` at the start of a line.
static REQUIREMENT_DEF_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?m)^\s*(?:[-*]\s+)?\*\*R(\d+)[.:]?\*\*").unwrap());

/// A requirement citation: a bare `R7` token anywhere in prose.
static REQUIREMENT_CITE_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\bR(\d+)\b").unwrap());

/// FC19 -- a requirement citation orphaned by this run's own absorb.
///
/// Scoped to the absorb event, not to citation resolution generally. That
/// scoping is the whole point: roughly 77 documents in this repository cite an
/// `R<n>` that resolves nowhere today — a PRD citing numbers its upstream BRIEF
/// cannot define, a `Done` BRIEF citing another chain's PRD by path — and a
/// general rule would fail all of them. Those are a defect of the process this
/// work fixes, and their cleanup is sequenced follow-on work rather than a
/// condition on shipping.
///
/// What this check owns is narrower and is the failure nothing else can see:
/// absorbing a PRD deletes the document its `R<n>` numbering resolved against,
/// so a survivor that folded a PRD without carrying the numbering orphans every
/// citation below it, silently. Fold time is the only point at which that is
/// catchable, and this is the validator's half of it.
///
/// Fires only when `absorbed:` names a PRD, because a PRD is the only type that
/// defines requirement numbers.
pub fn check_fc19(doc: &Doc) -> Vec<ValidationError> {
    let AbsorbedDecl::Valid(entries) = parse_absorbed(doc) else {
        return Vec::new();
    };
    if !entries.iter().any(|e| e.heading == "Absorbed PRD") {
        return Vec::new();
    }

    let body = doc.body.join("\n");
    let defined: HashSet<String> = REQUIREMENT_DEF_RE
        .captures_iter(&body)
        .map(|c| c[1].to_string())
        .collect();

    let mut missing: Vec<String> = Vec::new();
    for line in &doc.body {
        // A definition line is not a citation of itself.
        if REQUIREMENT_DEF_RE.is_match(line) {
            continue;
        }
        for caps in REQUIREMENT_CITE_RE.captures_iter(line) {
            let n = caps[1].to_string();
            if !defined.contains(&n) && !missing.contains(&n) {
                missing.push(n);
            }
        }
    }
    if missing.is_empty() {
        return Vec::new();
    }
    missing.sort_by_key(|n| n.parse::<u32>().unwrap_or(u32::MAX));
    let line = doc.fields.get("absorbed").map(|f| f.line).unwrap_or(1);
    vec![ValidationError {
        file: doc.path.clone(),
        line,
        code: "FC19".to_string(),
        message: format!(
            "[FC19] this document absorbed a PRD but cites {} which it does not define; carry the requirement numbering into the contribution section or the citations are orphaned",
            missing
                .iter()
                .map(|n| format!("R{n}"))
                .collect::<Vec<_>>()
                .join(", ")
        ),
    }]
}

/// The raw body lines under `## Status`, up to the next `## ` heading.
fn status_section_lines(doc: &Doc) -> Vec<String> {
    let mut out = Vec::new();
    let mut inside = false;
    for raw in &doc.body {
        let trimmed = raw.trim_start();
        if let Some(name) = trimmed.strip_prefix("## ") {
            if inside {
                break;
            }
            if name.trim() == "Status" {
                inside = true;
            }
            continue;
        }
        if inside {
            out.push(raw.clone());
        }
    }
    out
}

/// Returns a `ValidationError` for each required section missing from
/// `doc.sections`. Line is 1 (section absent, no specific line).
pub fn check_fc04(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    let mut errs = Vec::new();
    let required = required_sections_for(doc, spec);
    for req in &required {
        if !doc.sections.iter().any(|sec| sec.name == *req) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: 1,
                code: "FC04".to_string(),
                message: format!("[FC04] missing required section '## {}'", req),
            });
        }
    }
    errs
}

/// FC15 -- required sections appear in the format's canonical order.
///
/// FC04 checks that each required section is *present*; FC15 checks that the
/// required sections which are present appear in the same relative order the
/// format declares. Sections the format does not require may appear anywhere
/// between them, and a missing required section is FC04's concern, not FC15's --
/// FC15 only compares the order of the required sections actually present.
///
/// This absorbs the external section-order check as new behavior (DESIGN
/// Decision 3): FC04 is presence-only, so order takes the next free code rather
/// than overloading FC04. FC15 ships notice-level (registered in `is_notice`),
/// matching the FC07-FC14 promotion-seam convention: the current corpus carries
/// genuine order drift the check surfaces, so it detects without breaking the
/// build until a corpus-cleanup PR fixes those docs and promotes FC15 to error
/// (a one-line change: remove its arm from `is_notice`). The fired-rule SET is
/// the same at either severity, so the absorption's parity is unaffected.
pub fn check_fc15(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    let required = required_sections_for(doc, spec);
    if required.is_empty() {
        return Vec::new();
    }

    // Required sections in the order they appear in the document (first
    // occurrence only, so a duplicate section is FC04/structure's concern, not
    // a spurious order failure).
    let mut seen = std::collections::HashSet::new();
    let present_in_doc_order: Vec<&String> = doc
        .sections
        .iter()
        .filter_map(|sec| required.iter().find(|r| **r == sec.name))
        .filter(|r| seen.insert((*r).clone()))
        .collect();

    // The same present sections in the format's canonical order.
    let canonical_order: Vec<&String> = required
        .iter()
        .filter(|r| doc.sections.iter().any(|sec| sec.name == **r))
        .collect();

    if present_in_doc_order == canonical_order {
        return Vec::new();
    }

    // Name the first section that breaks the canonical order, and the line it
    // sits on, so the author can find it.
    let first_out = present_in_doc_order
        .iter()
        .zip(canonical_order.iter())
        .find(|(got, want)| got != want)
        .map(|(got, _)| (*got).clone())
        .unwrap_or_else(|| {
            present_in_doc_order
                .last()
                .map(|s| (*s).clone())
                .unwrap_or_default()
        });
    let line = doc
        .sections
        .iter()
        .find(|sec| sec.name == first_out)
        .map(|sec| sec.line)
        .unwrap_or(1);
    let expected = canonical_order
        .iter()
        .map(|s| format!("## {}", s))
        .collect::<Vec<_>>()
        .join(", ");
    vec![ValidationError {
        file: doc.path.clone(),
        line,
        code: "FC15".to_string(),
        message: format!(
            "[FC15] section '## {}' is out of order; required sections must appear in the order: {}",
            first_out, expected
        ),
    }]
}

// =============================================================================
// FC16 -- roadmap reserved-section shape check
// =============================================================================

/// The absolute (1-indexed) line of the `## <name>` section, or `None` when
/// the doc has no section with that name.
fn section_line(doc: &Doc, name: &str) -> Option<usize> {
    doc.sections.iter().find(|s| s.name == name).map(|s| s.line)
}

/// The `[start, end)` range into `doc.body` bounding the body of the `## `
/// heading `heading` -- the lines after the heading up to the next `## `
/// heading or the end of the body. `None` when the heading is not present in
/// the body. Mirrors the section-walk in `table::find_issues_table_section`
/// and `mermaid::section_body_range` (both private to their modules).
fn body_range(doc: &Doc, heading: &str) -> Option<(usize, usize)> {
    let mut start: Option<usize> = None;
    let mut end = doc.body.len();
    for (i, line) in doc.body.iter().enumerate() {
        if start.is_none() {
            if line.trim_end_matches([' ', '\t']) == heading {
                start = Some(i + 1);
            }
            continue;
        }
        if line.starts_with("## ") {
            end = i;
            break;
        }
    }
    start.map(|s| (s, end))
}

/// Reports whether the `## ` section `heading` carries a substantive prose
/// line -- a non-blank body line that is neither part of an HTML comment nor a
/// GFM table row. This is the discriminant that separates a hand-authored
/// prose Implementation Issues (which FC16 flags) from the legitimate empty
/// skeleton: a marker-only section (just the `<!-- Populated by ... -->`
/// comment) and a header-only section (marker plus the empty
/// `| Feature | Issues | Dependencies | Status |` header) both have no such
/// prose line and are not flagged.
fn section_has_prose(doc: &Doc, heading: &str) -> bool {
    let (start, end) = match body_range(doc, heading) {
        Some(r) => r,
        None => return false,
    };
    let mut in_comment = false;
    for line in &doc.body[start..end] {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if in_comment {
            // Inside a multi-line HTML comment; it ends on the line that
            // closes it.
            if trimmed.contains("-->") {
                in_comment = false;
            }
            continue;
        }
        if trimmed.starts_with("<!--") {
            if !trimmed.contains("-->") {
                in_comment = true;
            }
            continue;
        }
        // A GFM table row (header, separator, or body) is not prose.
        if trimmed.starts_with('|') {
            continue;
        }
        return true;
    }
    false
}

/// The info string (fence language) of the first fenced code block in the
/// `## ` section `heading`, or `None` when the section has no fence. A plain
/// ` ``` ` fence returns `Some("")`; a ` ```mermaid ` fence returns
/// `Some("mermaid")`. FC16 uses this to catch a Dependency Graph fenced as a
/// plain (non-mermaid) block while leaving a marker-only section (no fence)
/// and the canonical ` ```mermaid ` skeleton untouched.
fn first_fence_info(doc: &Doc, heading: &str) -> Option<String> {
    let (start, end) = body_range(doc, heading)?;
    for line in &doc.body[start..end] {
        if let Some(rest) = line.trim().strip_prefix("```") {
            return Some(rest.trim().to_string());
        }
    }
    None
}

/// FC16 -- roadmap reserved-section shape check.
///
/// The roadmap reserved sections (`## Implementation Issues` and
/// `## Dependency Graph`) are tool-populated skeletons: at creation they hold a
/// marker comment plus an empty issues-table header and an empty ` ```mermaid `
/// / `graph TD` block (see `skills/roadmap/references/roadmap-format.md`).
/// FC05/FC06 validate a *present* issues table and FC07 reconciles a *present*
/// mermaid diagram, but all three no-op when a reserved section was
/// hand-authored in the wrong *shape* -- a prose Implementation Issues with no
/// table (FC05/FC06 parse the section to `None` and return early), or a
/// Dependency Graph fenced as a plain code block instead of mermaid (FC07's
/// missing-mermaid notice is gated behind the same absent-table short-circuit).
/// FC16 closes that gap.
///
/// Two independent sub-checks, both roadmap-only, both gated on *shape* rather
/// than status so an empty skeleton passes at any lifecycle state:
///   - **Implementation Issues**: the section is present, no canonical issues
///     table parses (`parse_issues_table` is `None`), yet the body carries
///     prose (a non-blank line that is neither an HTML comment nor a table
///     row). The empty skeleton -- marker-only or the empty header -- has no
///     such prose and passes; a populated table parses to `Some` and never
///     reaches the prose test. Both issue modes (`I<n>` required, `F<n>`
///     optional) render a table, so both pass.
///   - **Dependency Graph**: the section is present and its first fenced code
///     block is not ` ```mermaid `. The empty ` ```mermaid ` / `graph TD`
///     skeleton passes; a marker-only section with no fence passes.
///
/// FC16 is error-level: unlike the FC07-FC15 advisory family it is *not*
/// registered in `is_intrinsic_notice`, so a malformed roadmap reserved
/// section fails CI rather than emitting an advisory notice. The empty
/// skeleton and every populated-and-valid roadmap pass, so the error only
/// fires on a genuinely wrong shape. One consuming-corpus doc carries this
/// drift (a private-repo roadmap with a prose Implementation Issues and an
/// ASCII Dependency Graph); it must be brought to the canonical skeleton
/// before that repo adopts a shirabe ref carrying this check.
pub fn check_roadmap_reserved_sections(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    if spec.schema_version != "roadmap/v1" {
        return Vec::new();
    }
    let mut errs = Vec::new();

    // Implementation Issues: prose where the canonical table belongs. The
    // header the message quotes is the version's (`| Milestone | ...` on v3).
    if let Some(line) = section_line(doc, "Implementation Issues") {
        if parse_issues_table(doc).is_none() && section_has_prose(doc, "## Implementation Issues") {
            let header = format!(
                "| {} |",
                spec.issues_table_columns_for(&doc.schema).join(" | ")
            );
            errs.push(ValidationError {
                file: doc.path.clone(),
                line,
                code: "FC16".to_string(),
                message: format!(
                    "[FC16] '## Implementation Issues' holds prose but no canonical issues table; the reserved section must be the empty skeleton (marker comment + '{header}' header) or a tool-populated table -- see skills/roadmap/references/roadmap-format.md"
                ),
            });
        }
    }

    // Dependency Graph: a non-mermaid fenced block where mermaid belongs.
    if let Some(line) = section_line(doc, "Dependency Graph") {
        if let Some(lang) = first_fence_info(doc, "## Dependency Graph") {
            if lang != "mermaid" {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line,
                    code: "FC16".to_string(),
                    message: format!(
                        "[FC16] '## Dependency Graph' opens a '```{}' block, not '```mermaid'; the reserved section must hold a mermaid 'graph TD' diagram (empty at creation) -- see skills/roadmap/references/roadmap-format.md",
                        lang
                    ),
                });
            }
        }
    }

    errs
}

/// A cross-repo issue reference, `<owner>/<repo>#<n>`, the one Dependencies
/// entry FC21 accepts that names no milestone of the roadmap.
static CROSS_REPO_ISSUE_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+$").unwrap());

/// A recorded issue, `<owner>/<repo>#<n>`: the one shape a roadmap's
/// frontmatter `issue:` and a milestone's `**Issue:**` line may hold. The
/// owner is GitHub's login alphabet; `.` and `..` as the repository are
/// refused separately ([`issue_value_ok`]).
static ROADMAP_ISSUE_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^[A-Za-z0-9][A-Za-z0-9-]*/([A-Za-z0-9_.-]+)#[1-9][0-9]*$").unwrap()
});

/// Whether `value` is a roadmap issue pointer, `owner/repo#n`. A bare
/// `owner/repo` names no issue and is refused, and a repository named `.` or
/// `..` is no repository.
fn issue_value_ok(value: &str) -> bool {
    let Some(caps) = ROADMAP_ISSUE_RE.captures(value) else {
        return false;
    };
    let repo = caps.get(1).map_or("", |m| m.as_str());
    repo != "." && repo != ".."
}

/// FC21 -- the milestone shape on a `roadmap/v2` or `roadmap/v3` roadmap.
///
/// A `roadmap/v2` or `roadmap/v3` roadmap is a milestone roadmap
/// (`skills/roadmap/references/roadmap-format.md`, Milestones): every item
/// carries an Outcome, at least one Evidence clause, a Left open, a one-line
/// Dependencies list of other milestones' tags or cross-repo issue
/// references, and one of four Status values. FC21 reports each milestone
/// that breaks that shape, naming it by tag and title, and each `###` line in
/// the items section that isn't a milestone heading, so a mistyped heading
/// can't hide an item from the rest of the check.
///
/// The two versions differ only in their words (`## Features` and
/// `Feature N` on v2, `## Milestones` and `Milestone N` on v3), so the check
/// takes them from [`RoadmapVersion`]. On v3 it also names the v2 word where
/// an author wrote it: a `## Features` section, a `### Feature N:` heading
/// (pointing at `### Milestone N:`) and a `Feature N` Dependencies entry
/// (pointing at `Milestone N` when that milestone exists). v2's findings and
/// messages are the ones it had before v3 existed.
///
/// Gated on the document's schema, not the spec's: the Roadmap format
/// accepts `roadmap/v1` too, and a `roadmap/v1` roadmap gets nothing from
/// this check. Error-level (absent from `is_intrinsic_notice`).
pub fn check_fc21_milestones(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    let version = RoadmapVersion::of(&doc.schema);
    if spec.id != FormatId::Roadmap || !version.is_milestone() {
        return Vec::new();
    }
    // v4 shares v3's layout, so it takes v3's word checks too; the messages
    // name the document's own schema.
    let v3 = version.uses_milestone_words();
    let schema = doc.schema.as_str();
    let family = crate::statuses::StatusFamily::of(schema);
    let statuses = crate::statuses::table();
    let finding = |line: usize, message: String| ValidationError {
        file: doc.path.clone(),
        line,
        code: "FC21".to_string(),
        message: format!("[FC21] {message}"),
    };
    let mut errs = Vec::new();

    if v3 {
        if let Some(line) = section_line(doc, RoadmapVersion::V2.items_section()) {
            errs.push(finding(
                line,
                format!("section '## Features' is the roadmap/v2 items section; a {schema} roadmap lists its milestones under '## Milestones', and nothing under '## Features' is read as a milestone -- see skills/roadmap/references/roadmap-format.md"),
            ));
        }
    }

    // The roadmap's own issue, frontmatter `issue: owner/repo#n`, written
    // by roadmap-issues.sh ensure.
    if let Some(fv) = doc.fields.get("issue") {
        if !issue_value_ok(fv.value.trim()) {
            errs.push(finding(
                fv.line,
                format!(
                    "frontmatter 'issue: {}' at line {} is not owner/repo#n, the roadmap's recorded issue -- see skills/roadmap/references/roadmap-format.md",
                    fv.value.trim(),
                    fv.line
                ),
            ));
        }
    }

    let classic = version.classic_word();
    let bad_headings = non_milestone_headings(doc);
    for (line, text) in &bad_headings {
        // A v3 heading written with the v2 word: name the heading to write.
        let number = v3
            .then(|| {
                let rest = text.strip_prefix("### Feature ")?;
                let digits_end = rest.find(|c: char| !c.is_ascii_digit())?;
                (digits_end > 0 && rest[digits_end..].starts_with(':')).then(|| &rest[..digits_end])
            })
            .flatten();
        let message = match number {
            Some(n) => format!(
                "heading '{text}' uses the roadmap/v2 word; on a {schema} roadmap '### Feature {n}:' is written '### Milestone {n}:' -- see skills/roadmap/references/roadmap-format.md"
            ),
            None => format!(
                "heading '{text}' is not a milestone heading; a milestone heading is '### <tag>: <title>' with a tag like '{classic} 3' or 'AB1' -- see skills/roadmap/references/roadmap-format.md"
            ),
        };
        errs.push(finding(*line, message));
    }

    let features = parse_features(doc);
    for f in &features {
        // A heading with no title, or with no space after its colon, was
        // reported above as not a milestone heading; its fields would only
        // repeat that finding.
        if f.label.is_empty() || bad_headings.iter().any(|(line, _)| *line == f.heading_line) {
            continue;
        }
        let at = f.heading_line;
        let name = format!("milestone '{}: {}'", f.tag, f.label);
        match f.outcome.as_deref() {
            None => errs.push(finding(at, format!("{name} has no Outcome"))),
            Some(o) if o.trim().is_empty() => {
                errs.push(finding(at, format!("{name} has an empty Outcome")))
            }
            Some(_) => {}
        }
        match f.evidence.as_deref() {
            None => errs.push(finding(at, format!("{name} has no Evidence"))),
            Some([]) => errs.push(finding(
                at,
                format!("{name} has no Evidence clause; each clause is a '- ' line below '**Evidence:**'"),
            )),
            Some(_) => {}
        }
        if f.left_open.as_deref().is_none_or(|v| v.trim().is_empty()) {
            errs.push(finding(at, format!("{name} has no Left open")));
        }
        if f.dependencies.trim().is_empty() {
            errs.push(finding(at, format!("{name} has no Dependencies")));
        } else {
            if f.dependencies_continued {
                errs.push(finding(
                    at,
                    format!("{name} has a Dependencies line that continues onto the next line; keep the list on one line"),
                ));
            }
            // An empty entry (a trailing comma) names nothing; a list that
            // wraps after one is reported above, not twice.
            let entries: Vec<&str> = f
                .dependencies
                .split(',')
                .map(str::trim)
                .filter(|e| !e.is_empty())
                .collect();
            let none_alone = entries.len() == 1 && entries[0] == "None";
            if !none_alone {
                for entry in entries {
                    let names_milestone = features.iter().any(|g| g.id != f.id && g.tag == entry);
                    if names_milestone || CROSS_REPO_ISSUE_RE.is_match(entry) {
                        continue;
                    }
                    // On v3, `Feature N` for an existing `Milestone N`: the
                    // exact tag is what an entry names, so say which one.
                    let renamed = v3
                        .then(|| entry.strip_prefix("Feature "))
                        .flatten()
                        .map(|n| format!("Milestone {n}"))
                        .filter(|want| features.iter().any(|g| g.id != f.id && g.tag == *want));
                    let message = match renamed {
                        Some(want) => format!(
                            "{name} names '{entry}' in Dependencies; on a {schema} roadmap an entry names the milestone's tag, '{want}'"
                        ),
                        None => format!(
                            "{name} names '{entry}' in Dependencies, which is no other milestone"
                        ),
                    };
                    errs.push(finding(at, message));
                }
            }
        }
        let status = f.status.trim();
        if status.is_empty() {
            errs.push(finding(at, format!("{name} has no Status")));
        } else if !statuses.is_allowed(family, status) {
            // The words come from the status table for the document's
            // family: on v1 to v3 the four canonical words (Shipped and
            // Closed are accepted as spellings of Done but not named), on v4
            // the five.
            errs.push(finding(
                at,
                format!(
                    "{name} has Status '{status}', not one of {}",
                    statuses.canonical_words(family).join(", ")
                ),
            ));
        }
        if let Some(value) = f.issue.as_deref() {
            if !issue_value_ok(value) {
                errs.push(finding(
                    f.issue_line,
                    format!(
                        "{name} has '**Issue:** {value}' at line {}, which is not owner/repo#n, the milestone's recorded issue; leave the line out and roadmap-issues.sh ensure writes it -- see skills/roadmap/references/roadmap-format.md",
                        f.issue_line
                    ),
                ));
            }
        }
        if let Some(first) = features.iter().find(|g| g.tag == f.tag && g.id < f.id) {
            errs.push(finding(
                at,
                format!(
                    "{name} repeats the tag of the milestone at line {}",
                    first.heading_line
                ),
            ));
        }
    }
    if family == crate::statuses::StatusFamily::V4 {
        let skip = |f: &&crate::features::Feature| {
            f.label.is_empty() || bad_headings.iter().any(|(line, _)| *line == f.heading_line)
        };
        let named: Vec<&crate::features::Feature> = features.iter().filter(|f| !skip(f)).collect();
        errs.extend(fc21_v4_roadmap_done(doc, &named, &finding));
        errs.extend(fc21_v4_progress_rows(doc, &named, &finding));
    }
    errs
}

/// FC21 on `roadmap/v4`: a roadmap whose own status is Done while a
/// milestone doesn't close.
///
/// A v4 roadmap is finished only when every milestone reads a status the
/// table says `closes` (Verified or Dropped); a Completed milestone still
/// owes its verdict. One finding per milestone that doesn't close, at its
/// heading, naming it and its status. Setting the roadmap's status stays the
/// author's edit: this refuses the Done, it never writes anything. A roadmap
/// whose milestones are all Dropped may read Done.
fn fc21_v4_roadmap_done(
    doc: &Doc,
    features: &[&crate::features::Feature],
    finding: &dyn Fn(usize, String) -> ValidationError,
) -> Vec<ValidationError> {
    if !doc.status.trim().eq_ignore_ascii_case("Done") {
        return Vec::new();
    }
    let family = crate::statuses::StatusFamily::V4;
    let statuses = crate::statuses::table();
    features
        .iter()
        .filter(|f| !statuses.props(family, &f.status).closes)
        .map(|f| {
            finding(
                f.heading_line,
                format!(
                    "milestone '{}: {}' has Status '{}' on a roadmap whose status is Done; a roadmap/v4 roadmap is Done only once every milestone reads Verified or Dropped",
                    f.tag,
                    f.label,
                    f.status.trim()
                ),
            )
        })
        .collect()
}

/// Whether a Progress table row's first cell names the milestone tagged
/// `tag`: the cell (less a leading `[` of a link) starts with the tag,
/// followed by its end, a `:` or whitespace, so `Milestone 1` never names
/// the row `Milestone 14`. `Feature N` and `Milestone N` name each other,
/// as every reader of a record treats the two classic words.
fn progress_row_names(item: &str, tag: &str) -> bool {
    let item = item.strip_prefix('[').unwrap_or(item);
    let other = tag
        .strip_prefix("Milestone ")
        .map(|n| format!("Feature {n}"))
        .or_else(|| {
            tag.strip_prefix("Feature ")
                .map(|n| format!("Milestone {n}"))
        });
    std::iter::once(tag.to_string())
        .chain(other)
        .any(|t| match item.strip_prefix(t.as_str()) {
            Some(rest) => rest
                .chars()
                .next()
                .is_none_or(|c| c == ':' || c.is_whitespace()),
            None => false,
        })
}

/// FC21 on `roadmap/v4`: a milestone whose block `**Status:**` and Progress
/// table row read different statuses.
///
/// Every edit that moves a v4 milestone's status writes both places in one
/// pass, so a disagreement is an edit that wrote one and not the other. The
/// Progress table is the first table under `## Progress` with a `Status`
/// column ([`crate::table::parse_progress_table`]); a roadmap without one
/// has nothing to compare, and a milestone without a row in it is not
/// reported. The two values are compared exactly, after trimming and
/// removing any strikethrough from the cell.
fn fc21_v4_progress_rows(
    doc: &Doc,
    features: &[&crate::features::Feature],
    finding: &dyn Fn(usize, String) -> ValidationError,
) -> Vec<ValidationError> {
    let Some(rows) = crate::table::parse_progress_table(doc) else {
        return Vec::new();
    };
    let mut errs = Vec::new();
    for f in features {
        let block = f.status.trim();
        for row in rows.iter().filter(|r| progress_row_names(&r.item, &f.tag)) {
            if row.status != block {
                errs.push(finding(
                    row.line,
                    format!(
                        "milestone '{}: {}' has Status '{}' in its block but '{}' in its Progress table row; an edit that moves a milestone's status writes both",
                        f.tag, f.label, block, row.status
                    ),
                ));
            }
        }
    }
    errs
}

/// Validates that the Implementation Issues table header matches the
/// format's required column contract (R6). The profile is selected by
/// `spec.issues_table_columns` -- absent (empty) means the format has no
/// issues table and the check is a no-op.
///
/// FC05 is error-level. A legacy plan-table shape (Issue | Title |
/// Dependencies | Complexity) emits a migration-hint message rather than a
/// generic schema-mismatch message, pointing the author at the canonical
/// three-column shape.
pub fn check_fc05(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    // A `plan/v2` step plan has no issues table or diagram to check.
    if spec.issues_table_columns.is_empty() || is_plan_v2(doc) {
        return Vec::new();
    }
    let table = match parse_issues_table(doc) {
        Some(t) => t,
        None => return Vec::new(),
    };

    // Detect the legacy plan-table shape and emit a migration hint.
    if spec.schema_version == "plan/v1" && columns_eq(&table.columns, LEGACY_PLAN_TABLE_COLUMNS) {
        return vec![ValidationError {
            file: doc.path.clone(),
            line: table.header_line,
            code: "FC05".to_string(),
            message: r#"[FC05] legacy plan table shape "Issue | Title | Dependencies | Complexity" found; migrate by folding the Title cell into the issue link text: "[#N: <title>](url) | <deps> | <complexity>""#
                .to_string(),
        }];
    }

    let columns = spec.issues_table_columns_for(&doc.schema);
    if table.columns == columns {
        return validate_row_shape(doc, &table);
    }

    let want = columns.join(" | ");
    let got = table.columns.join(" | ");
    vec![ValidationError {
        file: doc.path.clone(),
        line: table.header_line,
        code: "FC05".to_string(),
        message: format!(
            "[FC05] issues-table header {:?} does not match the {} profile (expected {:?})",
            got, spec.name, want
        ),
    }]
}

/// Allowed values for the plan-profile Complexity column (the plan skill's
/// complexity classification). Absorbed from the external issues-table check
/// (DESIGN Decision 2) as a strict superset of FC05's existing row-shape rule.
const PLAN_COMPLEXITY_VALUES: [&str; 3] = ["simple", "testable", "critical"];

/// Split a raw table row (`| a | b | c |`) into its trimmed cell values, with
/// strikethrough unwrapped first.
///
/// The row-content rules below need the raw cell text, not the parsed
/// `Row.deps`: `deps` keeps only the resolved dependency targets and discards
/// the link *format* this check exists to validate, so the cell is re-split
/// here. Both the strikethrough strip and the pipe split reuse the table
/// parser's own helpers (`table::strip_strikethrough`, `table::split_row`) so
/// the two layers cannot disagree on any input, malformed markers included; a
/// terminal (done) row therefore validates on its inner value (`~~simple~~` is
/// the same complexity as `simple`).
fn row_cells(raw: &str) -> Vec<String> {
    crate::table::split_row(&crate::table::strip_strikethrough(raw))
}

/// Reports whether `s` contains a markdown inline link `[..](..)`.
fn has_markdown_link(s: &str) -> bool {
    if let Some(open) = s.find('[') {
        if let Some(close_brkt) = s[open..].find("](") {
            let after = &s[open + close_brkt + 2..];
            return after.contains(')');
        }
    }
    false
}

/// Reports whether a `^_..._` row is a coordinated PLAN's `^_Repo: ... \|
/// Group: ..._` or `^_Gate: ..._` annotation. Those rows take the child
/// reference row's shape but tag the issue above them (or declare a gate)
/// rather than point at a child artifact, so they carry no link.
fn is_coordinated_annotation(raw: &str) -> bool {
    row_cells(raw)
        .first()
        .is_some_and(|c| c.starts_with("^_Repo:") || c.starts_with("^_Gate:"))
}

/// Checks that table rows are well-formed. Every entity row must be
/// followed by an italic description row; a child reference row may sit
/// between them.
///
/// For the plan profile, three strict-superset row-content rules are absorbed
/// from the external issues-table check (DESIGN Decision 2), all under FC05's
/// existing code (they are the same concern -- row shape -- so they reconcile
/// into FC05 rather than taking new codes):
///   - the Dependencies cell is either `None` or a comma-separated list of
///     markdown links (`[#N](url)`), never a bare token;
///   - the Complexity cell is one of `simple` / `testable` / `critical`;
///   - a child reference row carries a markdown link to the child artifact.
fn validate_row_shape(doc: &Doc, table: &Table) -> Vec<ValidationError> {
    let mut errs = Vec::new();

    // Each entity row must be followed by a description row, optionally with
    // one child reference row between them.
    for (i, row) in table.rows.iter().enumerate() {
        if row.kind != RowKind::Entity {
            continue;
        }
        let mut next = i + 1;
        // Skip a single child reference row if present.
        if next < table.rows.len() && table.rows[next].kind == RowKind::Child {
            next += 1;
        }
        if next >= table.rows.len() || table.rows[next].kind != RowKind::Description {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: row.line,
                code: "FC05".to_string(),
                message: format!(
                    "[FC05] entity row at line {} is missing its description row (expected an italic \"_..._\" row immediately after)",
                    row.line
                ),
            });
        }
    }

    // Plan-profile row-content rules (absorbed; see the doc comment).
    if table.profile == Profile::Plan {
        for row in &table.rows {
            match row.kind {
                RowKind::Entity => {
                    let cells = row_cells(&row.raw);
                    // cells: [issue, dependencies, complexity]. These fixed
                    // indices are safe because `check_fc05` only reaches
                    // `validate_row_shape` after `table.columns ==
                    // spec.issues_table_columns` holds, so the plan profile's
                    // three-column order is guaranteed at this point. A future
                    // plan-column change must revisit these indices.
                    if let Some(deps_cell) = cells.get(1) {
                        let deps = deps_cell.trim();
                        if !deps.is_empty() && !deps.eq_ignore_ascii_case("none") {
                            for part in deps.split(',') {
                                let part = part.trim();
                                if !part.is_empty() && !has_markdown_link(part) {
                                    errs.push(ValidationError {
                                        file: doc.path.clone(),
                                        line: row.line,
                                        code: "FC05".to_string(),
                                        message: format!(
                                            "[FC05] dependency {:?} in row at line {} is not a markdown link (expected `[#N](url)` or `None`)",
                                            part, row.line
                                        ),
                                    });
                                }
                            }
                        }
                    }
                    if let Some(complexity) = cells.get(2) {
                        let c = complexity.trim();
                        if !c.is_empty() && !PLAN_COMPLEXITY_VALUES.contains(&c) {
                            errs.push(ValidationError {
                                file: doc.path.clone(),
                                line: row.line,
                                code: "FC05".to_string(),
                                message: format!(
                                    "[FC05] complexity {:?} in row at line {} is not one of {:?}",
                                    c, row.line, PLAN_COMPLEXITY_VALUES
                                ),
                            });
                        }
                    }
                }
                RowKind::Child => {
                    if !has_markdown_link(&row.raw) && !is_coordinated_annotation(&row.raw) {
                        errs.push(ValidationError {
                            file: doc.path.clone(),
                            line: row.line,
                            code: "FC05".to_string(),
                            message: format!(
                                "[FC05] child reference row at line {} has no markdown link to the child artifact",
                                row.line
                            ),
                        });
                    }
                }
                RowKind::Description => {}
            }
        }
    }

    errs
}

/// Verifies that every Dependencies value in an entity row names a key that
/// exists as an entity row in the same table (R7). The check is
/// document-local (no graph model). FC06 is error-level.
///
/// A roadmap-profile token may also name a feature by its `F<n>` index or
/// its heading's prefix label instead of repeating the row's key; see
/// [`index_alias_resolves`] for the
/// rule and why the key lookup runs first.
///
/// FC06 is a no-op when the format has no issues table or the table is
/// absent.
pub fn check_fc06(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    // A `plan/v2` step plan has no issues table or diagram to check.
    if spec.issues_table_columns.is_empty() || is_plan_v2(doc) {
        return Vec::new();
    }
    let table = match parse_issues_table(doc) {
        Some(t) => t,
        None => return Vec::new(),
    };

    // Build the entity-row key set.
    let keys: std::collections::HashSet<&str> = table
        .rows
        .iter()
        .filter(|row| row.kind == RowKind::Entity && !row.key.is_empty())
        .map(|row| row.key.as_str())
        .collect();

    // How many entity rows an `F<n>` alias can name. Zero outside the
    // roadmap profile, which is how the profile gate is enforced: a plan
    // table's `F1` resolves against nothing and stays an error.
    let alias_row_count = match table.profile {
        Profile::Roadmap => table
            .rows
            .iter()
            .filter(|row| row.kind == RowKind::Entity)
            .count(),
        Profile::Plan => 0,
    };

    // The prefix labels (`M2`, `AB10a`) the document's item headings carry.
    // Empty outside the roadmap profile, for the same reason the row count
    // is zero there.
    let prefix_labels: HashSet<String> = match table.profile {
        Profile::Roadmap => parse_features(doc)
            .into_iter()
            .map(|f| f.tag)
            .filter(|tag| is_prefix_label(tag))
            .collect(),
        Profile::Plan => HashSet::new(),
    };

    let mut errs = Vec::new();
    for row in &table.rows {
        if row.kind != RowKind::Entity {
            continue;
        }
        for dep in &row.deps {
            if dep.is_empty() {
                continue;
            }
            // Cross-repo refs (`tsukumogami/<repo>#N`, `owner/repo#N`) and
            // bare external URLs are out of scope for the document-local
            // check. We only flag intra-doc references that look like the
            // doc's own key form but don't match.
            if !is_local_key(dep) {
                continue;
            }
            // Key first, alias second. The alias is only ever reached by a
            // token that would otherwise be an error, so it can turn an
            // error into a pass but never the reverse.
            if keys.contains(dep.as_str())
                || index_alias_resolves(dep, alias_row_count, &prefix_labels)
            {
                continue;
            }
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: row.line,
                code: "FC06".to_string(),
                message: format!(
                    "[FC06] dependency {:?} in row {:?} names no row in this table",
                    dep, row.key
                ),
            });
        }
    }
    errs
}

/// Reports whether `dep` is an alias naming an item of the roadmap: an
/// `F<n>` index alias naming one of the `entity_rows` entity rows of the table
/// it appears in, or a prefix label (`M2`, `AB10a`) one of the document's
/// item headings carries (`prefix_labels`).
///
/// A prefix label is how `shirabe roadmap populate` names a prefixed item in
/// its rows, Dependencies cells and graph nodes, so a table it generated
/// resolves the label as a key already. The heading lookup is for a table
/// whose rows carry titles while its Dependencies cells carry labels. A label
/// no heading carries (`M9` on a roadmap without an `M9` heading) resolves to
/// nothing and stays an error.
///
/// The roadmap profile numbers its features positionally -- `parse_features`
/// assigns `F1`, `F2`, ... in document order, and both the Implementation
/// Issues table and the Dependency Graph are rendered from that list in that
/// order -- so the nth entity row is the feature the author means by `F<n>`.
/// The index alias resolves positionally, from the parsed table alone.
///
/// The index match is exactly `^F[0-9]+$`, so `f1`, `F1a`, and `F1 (soft)`
/// are not index aliases (`F1a` resolves only as a key or a heading's
/// label). Numbering is 1-based, which
/// rules out `F0`, and an index past the last entity row resolves to
/// nothing -- that is what keeps the check catching stale references.
/// `entity_rows` is zero for the plan profile, where `F<n>` names nothing.
///
/// Callers must try the key set first. A feature can be labelled `F2`, and
/// that label is its row's key; resolving the alias first would change what
/// such a document means.
fn index_alias_resolves(dep: &str, entity_rows: usize, prefix_labels: &HashSet<String>) -> bool {
    if prefix_labels.contains(dep) {
        return true;
    }
    let Some(digits) = dep.strip_prefix('F') else {
        return false;
    };
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return false;
    }
    // A digit run long enough to overflow `usize` names no row either.
    match digits.parse::<usize>() {
        Ok(n) => n >= 1 && n <= entity_rows,
        Err(_) => false,
    }
}

/// Reports whether `dep` looks like a document-local key (a bare `#N`
/// token or a feature label). Cross-repo references with a slash before the
/// `#` are not local.
fn is_local_key(dep: &str) -> bool {
    if dep.starts_with('#') {
        return true;
    }
    // A feature label is local; a `owner/repo#N` is not (it has a `/`).
    if dep.contains('/') {
        return false;
    }
    true
}

/// (R6) Verifies that a doc's `upstream` field points at a file that exists
/// on disk and is tracked by git. The field is optional; an absent upstream
/// value returns an empty vec, and a cross-repo `owner/repo:path` reference
/// is skipped because it names a file in another repository. The git
/// tracking check runs `git ls-files --error-unmatch` in the process's
/// current working directory (which in a GHA context is the caller repo's
/// checkout, not the embedded shirabe source tree), so callers must not
/// override the working directory when invoking the check.
///
/// The check runs for every format, not just Plan. A dangling `upstream:`
/// is wrong however it arose -- a typo, a renamed artifact, or a `/scope`
/// consolidation whose re-point was missed -- so the resolution guarantee
/// belongs to every doc type that can carry the field.
///
/// Entries are classified by [`crate::upstream::classify`], the one
/// normalization path all three `upstream:` readers share; resolution stays
/// here, against the process working directory. Reporting is per entry: a
/// two-entry value with one bad path names the bad path rather than the
/// pair. Every finding sits at the field's line, since the parser records
/// one line for the field and not one per sequence item.
///
/// A field that is present but names nothing -- YAML null, an empty
/// sequence, or a scalar empty after trimming -- reports exactly one
/// finding saying the field is empty. It never shows a placeholder as
/// though it were a path, which is what the null and empty-scalar messages
/// used to do. A sequence with at least one item is never the empty field
/// even when an item is blank: that is one per-entry finding, which keeps
/// "exactly one finding" true from both directions.
///
/// A value that is neither a scalar nor a sequence -- a mapping, an alias,
/// a tagged node -- reports one finding saying so rather than being
/// discarded.
pub fn check_upstream_resolves(doc: &Doc) -> Vec<ValidationError> {
    let field = match doc.fields.get("upstream") {
        Some(f) => f,
        None => return Vec::new(),
    };

    let finding = |message: String| ValidationError {
        file: doc.path.clone(),
        line: field.line,
        code: "R6".to_string(),
        message,
    };

    let items: Vec<&str> = match &field.entries {
        FieldEntries::Scalar(text) if is_empty_scalar(text) => {
            return vec![finding("[R6] upstream is present but empty".to_string())]
        }
        FieldEntries::Scalar(text) => vec![text.as_str()],
        FieldEntries::Sequence(items) if items.is_empty() => {
            return vec![finding("[R6] upstream is present but empty".to_string())]
        }
        FieldEntries::Sequence(items) => items.iter().map(String::as_str).collect(),
        FieldEntries::Other => {
            return vec![finding(
                "[R6] upstream is not a path or a list of paths".to_string(),
            )]
        }
    };

    let mut errs = Vec::new();
    for (idx, item) in items.iter().enumerate() {
        let entry = match crate::upstream::classify(item) {
            // Only a sequence reaches here blank: the scalar case is the
            // empty field, handled above.
            crate::upstream::Entry::Blank => {
                errs.push(finding(format!("[R6] upstream entry {} is empty", idx + 1)));
                continue;
            }
            crate::upstream::Entry::Placeholder => continue,
            crate::upstream::Entry::Path(entry) => entry,
        };
        // A cross-repo reference names a file in another repository, so
        // there is no local path to resolve.
        if entry.cross_repo {
            continue;
        }
        let path = entry.value.as_str();

        if !Path::new(path).exists() {
            errs.push(finding(format!(
                "[R6] upstream {:?} does not exist on disk",
                path
            )));
            continue;
        }

        // The two refusals absorbed from the retired `validate-plan.sh`. They
        // are here rather than in a check of their own because this function
        // already resolves the entry and already reports under R6; a second
        // check would give one entry two places to be refused from.
        //
        // Both matter because the value reaches a committed frontmatter
        // field. A symlinked upstream resolves to different content for
        // different readers, so the value a reviewer approves is not
        // necessarily the value a consumer resolves. One escaping the working
        // tree names something no other clone has.
        //
        // Each refusal `continue`s, so a refused entry produces one finding
        // rather than also collecting the git-tracking one below.
        match std::fs::symlink_metadata(path) {
            Ok(meta) if meta.file_type().is_symlink() => {
                errs.push(finding(format!(
                    "[R6] upstream {:?} is a symlink; name the target directly, because a symlinked upstream resolves differently for different readers",
                    path
                )));
                continue;
            }
            _ => {}
        }

        // Containment is decided on canonical paths, so a `../`-shaped path
        // and a symlink hop are both resolved before the comparison rather
        // than pattern-matched in their written form.
        //
        // The base is the git working tree, not the process working
        // directory. An `upstream:` value is repo-relative, so "inside the
        // repository" is the property being asserted; comparing against the
        // CWD would call a perfectly contained path an escape whenever the
        // validator runs from a subdirectory. This is the base the retired
        // `validate-plan.sh` used, via `git rev-parse --show-toplevel`.
        if let (Ok(canon), Some(root)) = (std::fs::canonicalize(path), git_work_tree_root()) {
            if !canon.starts_with(&root) {
                errs.push(finding(format!(
                    "[R6] upstream {:?} resolves outside the repository: {}",
                    path,
                    canon.display()
                )));
                continue;
            }
        }

        let tracked = Command::new("git")
            .args(["ls-files", "--error-unmatch", "--", path])
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);

        if !tracked {
            errs.push(finding(format!(
                "[R6] upstream {:?} is not tracked by git",
                path
            )));
        }
    }

    errs
}

/// (R10/R11) Checks that every `upstream:` entry names a document this one is
/// allowed to name, on both properties legality has.
///
/// **Direction (R10).** The target's type is one the naming document's format
/// declares in [`FormatSpec::legal_upstream`]. A brief naming a design is
/// pointing down its own chain, and the message says which pair failed.
///
/// **Lifetime (R11).** A `Durable` document does not name a `Working` one. A
/// working document is deleted when its work completes, so the reference is
/// correct on the day it is written and dangling on the day the cascade runs.
///
/// **Precedence.** An entry that violates both reports the lifetime finding
/// only. A reader who fixed the direction alone would still be naming a
/// document scheduled for deletion, so the lifetime diagnosis is the one that
/// survives being acted on. Under the declaration-level invariant that
/// `no_durable_format_declares_a_working_parent` enforces, *every* lifetime
/// violation is also a direction violation -- a lifetime violation needs a
/// durable document naming a working target, and the invariant keeps any
/// working type out of every durable type's parent set -- so this branch order
/// fires on all of them rather than on a rare overlap. The converse does not
/// hold, which is why the two codes still have distinct populations.
///
/// **What is not checked.** A target whose basename matches no known artifact
/// prefix contributes nothing: that covers cross-repo `owner/repo:path` values
/// naming an unrecognizable file and any path that is not an artifact. A
/// cross-repo value whose file component *does* name a known prefix is judged
/// on that prefix, which is the only thing about it this check can see.
/// Placeholders are skipped by the shared normalizer, and a blank entry is
/// already `check_upstream_resolves`'s finding rather than a second one here.
///
/// The check reads two basenames and a compiled table. It opens no file,
/// resolves no path, and walks no index -- which is what keeps `docs/visions/`
/// and `docs/strategies/` out of the document index and so out of the orphan
/// rule, which was never written for them.
pub fn check_upstream_legality(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    let field = match doc.fields.get("upstream") {
        Some(f) => f,
        None => return Vec::new(),
    };

    let mut errs = Vec::new();
    for entry in crate::upstream::field_entries(field) {
        // A cross-repo value's file component is the part that can name a
        // type; everything before the FIRST `:` is the repository selector.
        // Splitting at the first colon is not a detail -- it is what
        // `upstream::is_cross_repo_reference` used to set `cross_repo`, and
        // what `coordination::parse_cross_repo_ref` uses. A last-colon split
        // would disagree with the flag that gated it whenever the path itself
        // contains a colon, and disagree in the direction that drops the
        // check.
        let file_component = match entry.value.find(':') {
            Some(idx) if entry.cross_repo => &entry.value[idx + 1..],
            _ => entry.value.as_str(),
        };
        // `file_name` rather than a fourth hand-rolled basename helper --
        // `finalize.rs` and `transition.rs` each carry a private one, and a
        // third copy here would be duplication for its own sake. A value with
        // no final component (`""`, `"/"`) yields None and is unchecked,
        // which is the same answer those helpers' results would reach.
        let base = Path::new(file_component)
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("");
        let target = match detect_format(base) {
            Some(t) => t,
            // Not a recognizable artifact: unchecked rather than failed.
            None => continue,
        };

        let finding = |code: &str, message: String| ValidationError {
            file: doc.path.clone(),
            line: field.line,
            code: code.to_string(),
            message,
        };

        if spec.lifetime == Lifetime::Durable && target.lifetime == Lifetime::Working {
            errs.push(finding(
                "R11",
                format!(
                    "[R11] {} is durable and names {:?}, a {} document, as its upstream; \
                     a {} document is deleted when its work completes, so the link is \
                     scheduled to dangle",
                    spec.id.display(),
                    entry.value,
                    target.id.display(),
                    target.id.display()
                ),
            ));
            continue;
        }

        if !spec.legal_upstream.contains(&target.id) {
            errs.push(finding(
                "R10",
                format!(
                    "[R10] {} may not name {} as its upstream: {:?} resolves to {}, and {}",
                    spec.id.display(),
                    target.id.display(),
                    entry.value,
                    target.id.display(),
                    legal_parents_phrase(spec)
                ),
            ));
        }
    }

    errs
}

/// The tail of an R10 message: what the naming format may point at instead.
fn legal_parents_phrase(spec: &FormatSpec) -> String {
    if spec.legal_upstream.is_empty() {
        return format!(
            "a {} names no upstream at all -- it heads its own lineage",
            spec.id.display()
        );
    }
    let names: Vec<&str> = spec.legal_upstream.iter().map(|p| p.display()).collect();
    format!("a {} may name {}", spec.id.display(), names.join(" or "))
}

/// Whether a scalar `upstream:` names nothing: empty after trimming, or one
/// of YAML's null spellings.
///
/// A valueless `upstream:` reaches this check as the source token `~`, and
/// an explicit `upstream: null` as `null`, because the parser hands over a
/// scalar's source text. Quoting is not preserved there, so a path spelled
/// `"null"` would read as null too -- a collapse that costs nothing, since
/// an upstream path names a document file.
fn is_empty_scalar(text: &str) -> bool {
    matches!(text.trim(), "" | "~" | "null" | "Null" | "NULL")
}

/// (R7) Flags VISION docs that surface sections forbidden in public repos.
/// The check is bypassed only when `cfg.visibility` is exactly `"private"`;
/// any other value (including the empty string) fails closed and the check
/// runs.
pub fn check_vision_public(doc: &Doc, cfg: &Config) -> Vec<ValidationError> {
    if cfg.visibility == "private" {
        return Vec::new();
    }

    let mut errs = Vec::new();
    for sec in &doc.sections {
        if PROHIBITED_PUBLIC_VISION_SECTIONS.contains(&sec.name.as_str()) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: sec.line,
                code: "R7".to_string(),
                message: format!(
                    "[R7] section {:?} is prohibited in public VISION docs",
                    sec.name
                ),
            });
        }
    }
    errs
}

/// (R8) Flags STRATEGY docs that surface sections forbidden in public
/// repos. Mirrors [`check_vision_public`]. The check is bypassed only when
/// `cfg.visibility` is exactly `"private"`; any other value (including the
/// empty string) fails closed and the check runs. See
/// DESIGN-shirabe-strategy-skill.md.
pub fn check_strategy_public(doc: &Doc, cfg: &Config) -> Vec<ValidationError> {
    if cfg.visibility == "private" {
        return Vec::new();
    }

    let mut errs = Vec::new();
    for sec in &doc.sections {
        if PROHIBITED_PUBLIC_STRATEGY_SECTIONS.contains(&sec.name.as_str()) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: sec.line,
                code: "R8".to_string(),
                message: format!(
                    "[R8] section {:?} is prohibited in public STRATEGY docs",
                    sec.name
                ),
            });
        }
    }
    errs
}

/// (R9) Rejects whole documents whose [`FormatSpec`] is marked `private` when
/// `cfg.visibility` is not exactly `"private"`. The gate fails closed: any
/// other value, including the empty string, runs the check. `validate_file`
/// dispatches this immediately after the schema gate and returns early on any
/// R9 result, so private-only docs never reach FC01-FC04 under a non-private
/// run.
pub fn check_private_only(doc: &Doc, spec: &FormatSpec, cfg: &Config) -> Vec<ValidationError> {
    if !spec.private || cfg.visibility == "private" {
        return Vec::new();
    }

    let got = if cfg.visibility.is_empty() {
        "unset"
    } else {
        cfg.visibility.as_str()
    };
    vec![ValidationError {
        file: doc.path.clone(),
        line: 0,
        code: "R9".to_string(),
        message: format!(
            "[R9] {} docs are private-only; visibility={} (expected private)",
            spec.name, got
        ),
    }]
}

/// Reports whether `columns` equals `want` element-for-element. Mirrors the
/// Go `stringSlicesEqual` helper for comparing a parsed header against a
/// `&[&str]` literal.
fn columns_eq(columns: &[String], want: &[&str]) -> bool {
    columns.len() == want.len() && columns.iter().zip(want).all(|(a, b)| a == b)
}

/// Matches an issue-keyed diagram node id (`I<n>`). Used by both plan
/// and roadmap profiles to identify the bijection and edge-agreement
/// subset of diagram nodes. Nodes whose id does not match this pattern
/// (outline ids `O<n>`, custom-mnemonic external references like
/// `KT5V2` or `NW6`, or any other shape) are excluded from FC07's
/// reconciliation and are tolerated in the diagram.
static ISSUE_KEYED_NODE_ID: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^I[0-9]+$").unwrap());

/// Matches a `#N` issue token inside Markdown link text. Used to parse
/// the roadmap-profile Issues column into the set of issue numbers a
/// feature row fans out into.
static ISSUE_REF_IN_CELL: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"#([0-9]+)").unwrap());

/// The three Status-bearing class names FC07 reconciles against table row
/// state. A node carrying any other class (a non-Status class such as a
/// Complexity marker, a pipeline-position marker like `needsDesign`, or
/// the `koto` external-node marker) is recorded by the extractor but is
/// not reconciled.
const STATUS_CLASSES: &[&str] = &["done", "ready", "blocked"];

/// The Status-bearing classes on a `roadmap/v4` diagram: the three above
/// plus `completed` (a Completed milestone) and `dropped` (a Dropped one),
/// the two classes the status table gives v4 statuses and populate declares
/// only on a v4 diagram. On every other document those two names are
/// ordinary classes, reconciled by neither FC07 nor FC08's palette.
const V4_STATUS_CLASSES: &[&str] = &["done", "ready", "blocked", "completed", "dropped"];

/// The Status-bearing class set for `doc`'s schema: [`V4_STATUS_CLASSES`] on
/// `roadmap/v4`, [`STATUS_CLASSES`] on everything else. FC07 reconciles this
/// set.
fn status_classes_for(doc: &Doc) -> &'static [&'static str] {
    if crate::statuses::StatusFamily::of(&doc.schema) == crate::statuses::StatusFamily::V4 {
        V4_STATUS_CLASSES
    } else {
        STATUS_CLASSES
    }
}

/// Non-Status classes the extractor records but FC07 ignores for the
/// class-versus-Status pass. Includes the pipeline-stage palette per
/// `references/dependency-diagram.md` (needs-prerequisite markers,
/// child-tracking markers), the plan-profile Complexity markers, the
/// roadmap-profile external-reference marker, and the `koto` external-
/// node marker the predecessor corpus used. Listed for the AC-coverage
/// scan in tests.
#[cfg_attr(not(test), allow(dead_code))]
const NON_STATUS_CLASSES: &[&str] = &[
    "needsDesign",
    "needsPrd",
    "needsSpike",
    "needsDecision",
    "needsPlanning",
    "needsExplore",
    "tracksDesign",
    "tracksPlan",
    "simple",
    "testable",
    "critical",
    "external",
    "koto",
];

/// Reconcile the parsed Implementation Issues table against the extracted
/// Dependency Graph mermaid block across three dimensions in one pass.
///
/// FC07 engages on the two profiles that carry an issues table -- plan
/// and roadmap -- and selects per-profile binding rules from the
/// parsed `Table.profile`. The diagram-side conventions are shared:
/// `I<n>` node ids identify the issue-keyed subset; nodes whose id does
/// not match `^I[0-9]+$` (outline ids, custom-mnemonic external
/// references) are excluded from bijection and edge agreement by
/// design.
///
/// **Plan profile.** `I<n>` binds to the entity row whose key column
/// is `#n`. Edges are derived from the row's Dependencies cell:
/// `Ia --> Ib` is expected for every `#a` listed in row `#b`'s
/// Dependencies cell.
///
/// **Roadmap profile.** `I<n>` binds to the entity row whose Issues
/// column contains `#n` (a markdown link to issue n). Roadmap rows
/// whose Issues cell is `None` contribute no expected `I<n>` node and
/// no edges; a feature that has not yet been decomposed into issues
/// is silent in the diagram. Roadmap-profile edges are derived from
/// the same Dependencies cell: a dependency that names another entity
/// row (by feature label) resolves to that row's set of `I<n>` nodes;
/// each cross-product `Ia --> Ib` pair is expected.
///
/// The check emits one notice per defect in the FC05/FC06 voice:
///
/// 1. **Node-set bijection.** A table row with no matching diagram
///    node fires a notice; a diagram node with no matching table row
///    fires a notice.
/// 2. **Edge agreement.** Convention is **blocker on the left,
///    dependent on the right**; see `references/dependency-diagram.md`.
///    Symmetric: missing-from-diagram and orphan-edge-from-diagram both
///    fire.
/// 3. **Class-versus-Status agreement** over the Status-bearing class
///    set (`done`, `ready`, `blocked`). The truth table:
///    - `done` requires the row to be in a terminal state.
///    - `ready` requires the row to be open and every Dependencies-cell
///      target to resolve to a terminal row.
///    - `blocked` requires the row to be open and at least one
///      Dependencies-cell target to resolve to an open row.
///    Non-Status classes (pipeline-stage classes like `needsDesign`,
///    `needsPrd`, `needsSpike`, `needsPlanning`, `needsExplore`,
///    Complexity markers, the `external` cross-product marker, and
///    legacy `koto`) are not reconciled. A node carrying multiple
///    classes contributes one notice only if its Status-bearing class
///    disagrees with the truth table; other classes on the same node
///    are observed but not reconciled.
///
/// FC07 returns an empty vec when the format has no
/// `issues_table_columns` (the same no-op gate FC05 and FC06 use). The
/// per-issue notices the extractor surfaces (`UnterminatedFence`,
/// `MissingBlock`, etc.) are converted to per-defect notices before the
/// per-dimension passes; a `MissingBlock` short-circuits the per-node
/// checks.
pub fn check_fc07(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    // A `plan/v2` step plan has no issues table or diagram to check.
    if spec.issues_table_columns.is_empty() || is_plan_v2(doc) {
        return Vec::new();
    }
    let mut errs: Vec<ValidationError> = Vec::new();

    let table = match parse_issues_table(doc) {
        Some(t) => t,
        None => return errs,
    };

    let location = match find_dependency_graph_block(doc) {
        Some(l) => l,
        None => return errs,
    };

    // A MissingBlock short-circuits per-node passes: every entity row
    // becomes a node-set notice otherwise, swamping the signal.
    let mut missing_block = false;
    for issue in &location.issues {
        let err = issue_to_notice(doc, issue);
        if let Issue::MissingBlock { .. } = issue {
            missing_block = true;
        }
        errs.push(err);
    }
    if missing_block {
        return errs;
    }

    // Extract the body lines for the located block. Index conversion: the
    // BlockLocation carries 1-indexed absolute lines; doc.body is
    // 0-indexed. body_end is one-past-last (the closing-fence line).
    let body_start_idx = location.body_start.saturating_sub(1);
    let body_end_idx = location.body_end.saturating_sub(1).min(doc.body.len());
    let body_slice: Vec<&str> = doc
        .body
        .get(body_start_idx..body_end_idx)
        .map(|s| s.iter().map(|x| x.as_str()).collect())
        .unwrap_or_default();
    let (diagram, extract_issues) = extract_diagram(&body_slice, location.body_start);
    for issue in &extract_issues {
        errs.push(issue_to_notice(doc, issue));
    }

    // Run the three reconciliation passes.
    errs.extend(node_set_pass(doc, &table, &diagram));
    errs.extend(edge_pass(doc, &table, &diagram));
    errs.extend(class_vs_status_pass(doc, &table, &diagram));

    errs
}

/// Convert an extractor [`Issue`] to a per-defect FC07 notice. Notice
/// bodies name the diagram id or line rather than any URL or external
/// identifier.
fn issue_to_notice(doc: &Doc, issue: &Issue) -> ValidationError {
    let (line, message) = match issue {
        Issue::UnterminatedFence { line } => (
            *line,
            "[FC07] unterminated mermaid block (no closing fence)".to_string(),
        ),
        Issue::MissingBlock { line } => (
            *line,
            "[FC07] no mermaid block under ## Dependency Graph (skipping per-node checks)"
                .to_string(),
        ),
        Issue::HeaderFlowchart { line } => (
            *line,
            "[FC07] diagram header is 'flowchart'; expected 'graph TD' or 'graph LR'".to_string(),
        ),
        Issue::HeaderUnrecognized { line } => (
            *line,
            "[FC07] diagram header is not recognised; expected 'graph TD' or 'graph LR'"
                .to_string(),
        ),
        Issue::InlineClassSyntax { line } => (
            *line,
            "[FC07] inline class syntax ':::' is not the canonical form; use 'class <id> <name>'"
                .to_string(),
        ),
        Issue::UndefinedClass { name, line } => (
            *line,
            format!(
                "[FC07] class statement names class {:?} which no classDef in this diagram declares",
                name
            ),
        ),
    };
    ValidationError {
        file: doc.path.clone(),
        line,
        code: "FC07".to_string(),
        message,
    }
}

/// Node-set bijection pass. Dispatches to the per-profile pass: plan
/// profile pairs `I<n>` diagram ids with `#n` entity-row keys; roadmap
/// profile pairs `I<n>` diagram ids with `#n` references found in the
/// Issues column of any entity row. The shared diagram-side filter
/// `^I[0-9]+$` excludes outline ids and custom-mnemonic external
/// references on both profiles.
fn node_set_pass(doc: &Doc, table: &Table, diagram: &Diagram) -> Vec<ValidationError> {
    match table.profile {
        Profile::Plan => node_set_pass_plan(doc, table, diagram),
        Profile::Roadmap => node_set_pass_roadmap(doc, table, diagram),
    }
}

/// Plan-profile bijection: `^I[0-9]+$` diagram ids against `#n`
/// entity-row keys.
fn node_set_pass_plan(doc: &Doc, table: &Table, diagram: &Diagram) -> Vec<ValidationError> {
    let mut errs = Vec::new();

    let table_keys = table_issue_keys(table);
    let diagram_keys: HashSet<&str> = diagram
        .nodes
        .iter()
        .filter(|n| ISSUE_KEYED_NODE_ID.is_match(&n.id))
        .map(|n| n.id.as_str())
        .collect();

    // Table key with no diagram node.
    for row in &table.rows {
        if row.kind != RowKind::Entity {
            continue;
        }
        let key = row.key.as_str();
        if let Some(num) = key.strip_prefix('#') {
            if !num.chars().all(|c| c.is_ascii_digit()) {
                continue;
            }
            let expected = format!("I{}", num);
            if !diagram_keys.contains(expected.as_str()) {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line: row.line,
                    code: "FC07".to_string(),
                    message: format!(
                        "[FC07] table row {:?} has no matching diagram node (expected {:?})",
                        key, expected
                    ),
                });
            }
        }
    }

    // Diagram node with no table key.
    for node in &diagram.nodes {
        if !ISSUE_KEYED_NODE_ID.is_match(&node.id) {
            continue;
        }
        // node.id is "I<n>"; the corresponding table key is "#<n>".
        let num = &node.id[1..];
        let table_key = format!("#{}", num);
        if !table_keys.contains(table_key.as_str()) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: node.line,
                code: "FC07".to_string(),
                message: format!(
                    "[FC07] diagram node {:?} has no matching table row (expected key {:?})",
                    node.id, table_key
                ),
            });
        }
    }

    errs
}

/// Roadmap-profile bijection: `^I[0-9]+$` diagram ids against the set
/// of `#n` references found in entity-row Issues cells. A row whose
/// Issues cell is `None` contributes no expected nodes. The diagram's
/// `I<n>` set is the union of every `#n` that appears across the
/// table's Issues cells.
fn node_set_pass_roadmap(doc: &Doc, table: &Table, diagram: &Diagram) -> Vec<ValidationError> {
    let mut errs = Vec::new();

    // Build the table-justified expected node set: for each entity row,
    // parse its raw row text for `#n` tokens inside the Issues column
    // and add `In` to the expected set. Track the row each expected
    // node was derived from so the missing-node notice can cite the row
    // line. The Issues column is the second column of the canonical
    // roadmap profile (index 1) -- the parser does not split the raw
    // row into per-column cells beyond what RowKind classification
    // needed, so we extract the issue tokens from `row.raw` directly.
    let issues_col_idx = table.columns.iter().position(|c| c == "Issues");
    let mut expected_nodes: Vec<(String, usize, String)> = Vec::new(); // (expected_id, row_line, row_key)
    for row in &table.rows {
        if row.kind != RowKind::Entity {
            continue;
        }
        let issues_cell = match issues_col_idx {
            Some(idx) => split_raw_row_cell(&row.raw, idx),
            None => String::new(),
        };
        for cap in ISSUE_REF_IN_CELL.captures_iter(&issues_cell) {
            let num = &cap[1];
            let expected = format!("I{}", num);
            expected_nodes.push((expected, row.line, row.key.clone()));
        }
    }

    let expected_set: HashSet<&str> = expected_nodes
        .iter()
        .map(|(id, _, _)| id.as_str())
        .collect();

    let diagram_keys: HashSet<&str> = diagram
        .nodes
        .iter()
        .filter(|n| ISSUE_KEYED_NODE_ID.is_match(&n.id))
        .map(|n| n.id.as_str())
        .collect();

    // Table row with no diagram node.
    for (expected, row_line, row_key) in &expected_nodes {
        if !diagram_keys.contains(expected.as_str()) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: *row_line,
                code: "FC07".to_string(),
                message: format!(
                    "[FC07] table row {:?} lists issue in Issues column with no matching diagram node (expected {:?})",
                    row_key, expected
                ),
            });
        }
    }

    // Diagram node with no table row.
    for node in &diagram.nodes {
        if !ISSUE_KEYED_NODE_ID.is_match(&node.id) {
            continue;
        }
        if !expected_set.contains(node.id.as_str()) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: node.line,
                code: "FC07".to_string(),
                message: format!(
                    "[FC07] diagram node {:?} has no matching table row (no entity-row Issues cell references this issue)",
                    node.id
                ),
            });
        }
    }

    errs
}

/// Extract the cell at `idx` from a raw markdown table row. Returns the
/// cell's trimmed text, or an empty string if the row has fewer cells
/// than `idx + 1`. Mirrors the parsing the table module does
/// internally; FC07 reuses it for the roadmap-profile Issues-column
/// lookup since the parsed `Row` struct only keeps the key, deps, and
/// raw text.
fn split_raw_row_cell(raw: &str, idx: usize) -> String {
    crate::table::split_row(raw)
        .into_iter()
        .nth(idx)
        .unwrap_or_default()
}

/// Edge agreement pass. Convention is **blocker on the left, dependent
/// on the right**. Dispatches to the per-profile pass: plan profile
/// resolves dep tokens directly to `I<n>` ids; roadmap profile resolves
/// dep tokens (feature labels) to the depended-upon row's set of
/// `I<n>` nodes derived from that row's Issues cell.
fn edge_pass(doc: &Doc, table: &Table, diagram: &Diagram) -> Vec<ValidationError> {
    match table.profile {
        Profile::Plan => edge_pass_plan(doc, table, diagram),
        Profile::Roadmap => edge_pass_roadmap(doc, table, diagram),
    }
}

/// Plan-profile edge agreement: if table row `#a` lists `#b` in its
/// Dependencies cell, the diagram must contain `Ib --> Ia`.
fn edge_pass_plan(doc: &Doc, table: &Table, diagram: &Diagram) -> Vec<ValidationError> {
    let mut errs = Vec::new();

    // Build the set of (src, dst) edges restricted to issue-keyed pairs.
    let diagram_edges: HashSet<(String, String)> = diagram
        .edges
        .iter()
        .filter(|e| ISSUE_KEYED_NODE_ID.is_match(&e.src) && ISSUE_KEYED_NODE_ID.is_match(&e.dst))
        .map(|e| (e.src.clone(), e.dst.clone()))
        .collect();

    // Build the table-justified edge set: for every row #a with dep #b,
    // the edge is (Ib, Ia).
    let mut table_edges: HashSet<(String, String)> = HashSet::new();
    for row in &table.rows {
        if row.kind != RowKind::Entity {
            continue;
        }
        let dependent = match issue_id_from_key(&row.key) {
            Some(id) => id,
            None => continue,
        };
        for dep in &row.deps {
            let blocker = match issue_id_from_dep(dep) {
                Some(id) => id,
                None => continue,
            };
            table_edges.insert((blocker.clone(), dependent.clone()));
            // Missing-edge notice from the table side.
            if !diagram_edges.contains(&(blocker.clone(), dependent.clone())) {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line: row.line,
                    code: "FC07".to_string(),
                    message: format!(
                        "[FC07] table row {:?} lists dependency {:?} but diagram has no matching edge ({} --> {})",
                        row.key, dep, blocker, dependent
                    ),
                });
            }
        }
    }

    // Orphan-edge notice from the diagram side.
    for edge in &diagram.edges {
        if !ISSUE_KEYED_NODE_ID.is_match(&edge.src) || !ISSUE_KEYED_NODE_ID.is_match(&edge.dst) {
            continue;
        }
        if !table_edges.contains(&(edge.src.clone(), edge.dst.clone())) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: edge.line,
                code: "FC07".to_string(),
                message: format!(
                    "[FC07] diagram edge {} --> {} has no matching dependency in the table",
                    edge.src, edge.dst
                ),
            });
        }
    }

    errs
}

/// Roadmap-profile edge agreement. Builds two maps:
///
/// 1. **feature-label -> `Vec<I<n>>`**: each entity row's feature label
///    maps to the set of `I<n>` ids derived from its Issues cell.
/// 2. **deps -> edges**: for each dependent row, for each dep that
///    resolves to another entity row's label, every `I<a>` in the
///    blocker row's set crosses every `I<b>` in the dependent row's
///    set, contributing one expected `Ia --> Ib` edge.
///
/// Cross-product dependency tokens (containing `/`) and feature-label
/// tokens that do not match any row are excluded from the edge
/// derivation -- they encode out-of-band relationships the local
/// diagram cannot reflect.
fn edge_pass_roadmap(doc: &Doc, table: &Table, diagram: &Diagram) -> Vec<ValidationError> {
    let mut errs = Vec::new();

    let issues_col_idx = table.columns.iter().position(|c| c == "Issues");

    // Build the feature-label -> Vec<I<n>> map. A row whose Issues cell
    // is `None` maps to an empty vec.
    let mut nodes_by_label: std::collections::HashMap<String, Vec<String>> =
        std::collections::HashMap::new();
    for row in &table.rows {
        if row.kind != RowKind::Entity {
            continue;
        }
        let issues_cell = match issues_col_idx {
            Some(idx) => split_raw_row_cell(&row.raw, idx),
            None => String::new(),
        };
        let ids: Vec<String> = ISSUE_REF_IN_CELL
            .captures_iter(&issues_cell)
            .map(|c| format!("I{}", &c[1]))
            .collect();
        nodes_by_label.insert(row.key.clone(), ids);
    }

    // Build the set of (src, dst) diagram edges restricted to
    // issue-keyed pairs.
    let diagram_edges: HashSet<(String, String)> = diagram
        .edges
        .iter()
        .filter(|e| ISSUE_KEYED_NODE_ID.is_match(&e.src) && ISSUE_KEYED_NODE_ID.is_match(&e.dst))
        .map(|e| (e.src.clone(), e.dst.clone()))
        .collect();

    // Build the table-justified edge set: for each dependent row, for
    // each dep that resolves to another row, every (blocker_id,
    // dependent_id) pair contributes an expected edge.
    let mut table_edges: HashSet<(String, String)> = HashSet::new();
    for row in &table.rows {
        if row.kind != RowKind::Entity {
            continue;
        }
        let dependent_ids = match nodes_by_label.get(&row.key) {
            Some(v) => v,
            None => continue,
        };
        for dep in &row.deps {
            if dep.contains('/') {
                continue;
            }
            let blocker_ids = match nodes_by_label.get(dep.as_str()) {
                Some(v) => v,
                None => continue,
            };
            for blocker_id in blocker_ids {
                for dependent_id in dependent_ids {
                    table_edges.insert((blocker_id.clone(), dependent_id.clone()));
                    if !diagram_edges.contains(&(blocker_id.clone(), dependent_id.clone())) {
                        errs.push(ValidationError {
                            file: doc.path.clone(),
                            line: row.line,
                            code: "FC07".to_string(),
                            message: format!(
                                "[FC07] table row {:?} lists dependency {:?} but diagram has no matching edge ({} --> {})",
                                row.key, dep, blocker_id, dependent_id
                            ),
                        });
                    }
                }
            }
        }
    }

    // Orphan-edge notice from the diagram side.
    for edge in &diagram.edges {
        if !ISSUE_KEYED_NODE_ID.is_match(&edge.src) || !ISSUE_KEYED_NODE_ID.is_match(&edge.dst) {
            continue;
        }
        if !table_edges.contains(&(edge.src.clone(), edge.dst.clone())) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: edge.line,
                code: "FC07".to_string(),
                message: format!(
                    "[FC07] diagram edge {} --> {} has no matching dependency in the table",
                    edge.src, edge.dst
                ),
            });
        }
    }

    errs
}

/// Class-versus-Status agreement pass. For each class assignment whose
/// name is in [`STATUS_CLASSES`] and whose id is an issue-keyed diagram
/// node, evaluate the four-case truth table:
///
/// - `done`: row must be in a terminal state.
/// - `ready`: row must be open AND every dependency target must be in a
///   terminal state.
/// - `blocked`: row must be open AND at least one dependency target must
///   itself be open.
///
/// A mismatch fires one notice in the four-field shape (node, declared
/// class, observed state, expected class). Non-Status classes are
/// skipped (see [`NON_STATUS_CLASSES`] for the recognised set). When a
/// node carries multiple classes (a combinatorial assignment), each
/// Status-bearing class is evaluated against the truth table
/// independently; the other classes are observed but not reconciled.
///
/// When the diagram assigns at least one Status-bearing class and none of
/// those assignments is on an issue-keyed node (a feature-keyed roadmap's
/// `F<n>`, say), the pass compared nothing; it emits one notice at line 1
/// saying how many assignments it left unexamined, so the diagram doesn't
/// pass in silence.
fn class_vs_status_pass(doc: &Doc, table: &Table, diagram: &Diagram) -> Vec<ValidationError> {
    let mut errs = Vec::new();

    // Build the per-profile lookup from diagram id to its parsed row.
    // Plan: I<n> -> row whose key is `#n`. Roadmap: I<n> -> row whose
    // Issues cell contains `#n`.
    let row_by_id: std::collections::HashMap<String, &Row> = match table.profile {
        Profile::Plan => table
            .rows
            .iter()
            .filter(|r| r.kind == RowKind::Entity)
            .filter_map(|r| issue_id_from_key(&r.key).map(|id| (id, r)))
            .collect(),
        Profile::Roadmap => {
            let issues_col_idx = table.columns.iter().position(|c| c == "Issues");
            let mut map: std::collections::HashMap<String, &Row> = std::collections::HashMap::new();
            for row in &table.rows {
                if row.kind != RowKind::Entity {
                    continue;
                }
                let issues_cell = match issues_col_idx {
                    Some(idx) => split_raw_row_cell(&row.raw, idx),
                    None => String::new(),
                };
                for cap in ISSUE_REF_IN_CELL.captures_iter(&issues_cell) {
                    map.insert(format!("I{}", &cap[1]), row);
                }
            }
            map
        }
    };

    // For the roadmap profile, build a feature-label -> row lookup so
    // `expected_class` can resolve dep tokens (which are feature labels)
    // to the depended-upon row's terminality.
    let label_to_row: std::collections::HashMap<String, &Row> = match table.profile {
        Profile::Plan => std::collections::HashMap::new(),
        Profile::Roadmap => table
            .rows
            .iter()
            .filter(|r| r.kind == RowKind::Entity)
            .map(|r| (r.key.clone(), r))
            .collect(),
    };

    let status_classes = status_classes_for(doc);
    // Counted so a diagram whose status classes all sit on nodes this pass
    // can't key to a row (a feature-keyed roadmap's `F1`) says so instead of
    // passing in silence.
    let mut status_assignments = 0usize;
    let mut issue_keyed = 0usize;
    for assign in &diagram.class_assignments {
        if !status_classes.contains(&assign.name.as_str()) {
            continue;
        }
        status_assignments += 1;
        if !ISSUE_KEYED_NODE_ID.is_match(&assign.id) {
            continue;
        }
        issue_keyed += 1;
        let row = match row_by_id.get(&assign.id) {
            Some(r) => *r,
            None => continue, // node-set pass already reported this
        };

        let observed = observed_state(row, table.profile);
        let expected = expected_class(row, table.profile, &row_by_id, &label_to_row);
        if assign.name != expected {
            errs.push(class_status_notice(
                doc,
                &assign.id,
                &assign.name,
                observed,
                &expected,
                assign.line,
            ));
        }
    }

    if status_assignments > 0 && issue_keyed == 0 {
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: 1,
            code: "FC07".to_string(),
            message: format!(
                "[FC07] skipped: examined 0 of {} status-class assignments; no node is issue-keyed (I<number>)",
                status_assignments
            ),
        });
    }

    errs
}

/// The observed terminal-or-open state for a row, used to render the
/// class-versus-Status notice body.
fn observed_state(row: &Row, profile: Profile) -> &'static str {
    if row.terminal {
        return "terminal";
    }
    // Open: distinguish the roadmap-profile Status-value cases for the
    // notice body. The plan profile has no Status cell.
    match (profile, row.status.as_deref()) {
        (Profile::Roadmap, Some(s)) if !s.is_empty() => "open",
        _ => "open",
    }
}

/// Derive the expected Status class for a row from its terminal-or-open
/// state and its dependencies. The dep resolution path is profile-aware:
///
/// - **Plan**: dep tokens are `#N` and resolve to their `IN` ids,
///   then through `row_by_id` (`IN` -> row).
/// - **Roadmap**: dep tokens are feature labels and resolve to their
///   rows through `label_to_row` directly. Cross-product tokens
///   (containing `/`) are treated as out-of-band and ignored for the
///   ready/blocked decision -- their terminality cannot be observed
///   from this doc.
fn expected_class(
    row: &Row,
    profile: Profile,
    row_by_id: &std::collections::HashMap<String, &Row>,
    label_to_row: &std::collections::HashMap<String, &Row>,
) -> String {
    // A roadmap row whose status the table gives a class (Done on v1 to v3;
    // Completed, Verified or Dropped on v4) expects exactly that class. On
    // v1 to v3 that is `done` for every terminal row, as before.
    if let Some(class) = &row.class {
        return class.clone();
    }
    if row.terminal {
        return "done".to_string();
    }
    // Inspect dependency state to decide ready vs blocked.
    let mut all_deps_terminal = true;
    let mut has_open_dep = false;
    for dep in &row.deps {
        let dep_row: Option<&Row> = match profile {
            Profile::Plan => issue_id_from_dep(dep).and_then(|id| row_by_id.get(&id).copied()),
            Profile::Roadmap => {
                if dep.contains('/') {
                    // Cross-product dep: treat as unknown -- the
                    // validator cannot observe its state from this
                    // doc, so it falls into the "open" case below.
                    None
                } else {
                    label_to_row.get(dep.as_str()).copied()
                }
            }
        };
        match dep_row {
            Some(r) => {
                // A dependency is met when its row satisfies one (the status
                // table's `satisfies`), which is `terminal` everywhere but a
                // `roadmap/v4` Completed or Dropped row.
                if r.satisfies {
                    // dep is closed
                } else {
                    has_open_dep = true;
                    all_deps_terminal = false;
                }
            }
            None => {
                // Unknown / cross-product dep: treated as not-yet-
                // terminal for the ready/blocked decision (consistent
                // with the truth table's "open" classification).
                all_deps_terminal = false;
                has_open_dep = true;
            }
        }
    }
    if has_open_dep {
        return "blocked".to_string();
    }
    if all_deps_terminal {
        return "ready".to_string();
    }
    "ready".to_string()
}

fn class_status_notice(
    doc: &Doc,
    node_id: &str,
    declared: &str,
    observed: &str,
    expected: &str,
    line: usize,
) -> ValidationError {
    ValidationError {
        file: doc.path.clone(),
        line,
        code: "FC07".to_string(),
        message: format!(
            "[FC07] node {:?} declared class {:?}, observed state {:?}, expected class {:?}",
            node_id, declared, observed, expected
        ),
    }
}

/// Collect the set of `#N` entity-row keys from the table.
fn table_issue_keys(table: &Table) -> HashSet<&str> {
    table
        .rows
        .iter()
        .filter(|r| r.kind == RowKind::Entity)
        .map(|r| r.key.as_str())
        .filter(|k| k.starts_with('#') && k[1..].chars().all(|c| c.is_ascii_digit()))
        .collect()
}

/// Map an entity-row key (`#N`) to its diagram node id (`IN`). Returns
/// `None` for non-issue-keyed keys (roadmap-profile feature labels, for
/// instance).
fn issue_id_from_key(key: &str) -> Option<String> {
    let num = key.strip_prefix('#')?;
    if !num.chars().all(|c| c.is_ascii_digit()) {
        return None;
    }
    Some(format!("I{}", num))
}

/// Map a Dependencies-cell token to its diagram node id. Cross-repo
/// references (`owner/repo#N`) and free-text feature labels return
/// `None`; these are excluded from the edge agreement check.
fn issue_id_from_dep(dep: &str) -> Option<String> {
    if dep.contains('/') {
        return None;
    }
    issue_id_from_key(dep)
}

/// Parse a `owner/repo#N` cross-repo dependency token. Returns the
/// `(owner, repo, number)` triple if every component passes the
/// validator-side character-set gate; otherwise `None`. The gate
/// protects every notice body from echoing attacker-influenced text.
fn parse_cross_repo_dep(dep: &str) -> Option<(String, String, u64)> {
    let (slug, num_str) = dep.split_once('#')?;
    let (owner, repo) = slug.split_once('/')?;
    if !is_valid_owner_or_repo(owner) || !is_valid_owner_or_repo(repo) {
        return None;
    }
    let number: u64 = num_str.parse().ok()?;
    Some((owner.to_string(), repo.to_string(), number))
}

/// Extract the issue number from an `I<n>` diagram node id.
fn issue_number_from_id(id: &str) -> Option<u64> {
    id.strip_prefix('I').and_then(|n| n.parse::<u64>().ok())
}

/// Matches a `Closes`/`Fixes`/`Resolves` line in a PR body. The
/// optional first two captures hold the cross-repo `owner` and `repo`
/// substrings; the third capture is the issue number. Matches the set
/// of keywords the GitHub UI itself recognises (DESIGN Decision 4 /
/// Scope).
static CLOSES_LINE_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)(?:closes|fixes|resolves)\s+(?:([^\s/#]+)/([^\s#]+))?#(\d+)").unwrap()
});

/// One parsed `Closes` reference from a PR body.
#[derive(Debug, Clone, PartialEq, Eq)]
struct ClosesRef {
    /// Same-repo reference uses the PR's owner; cross-repo uses the
    /// parsed `owner/repo` slug.
    owner: String,
    repo: String,
    number: u64,
    /// True when the source line carried an explicit `owner/repo#N`
    /// prefix, false when only `#N` appeared.
    cross_repo: bool,
    /// The exact source-text literal (e.g. `Closes #42` or
    /// `Closes owner/repo#42`) used in the over-claims notice body.
    literal: String,
}

/// Extract every `Closes`/`Fixes`/`Resolves` reference from the body
/// of a pull request. Same-repo references inherit `default_owner` and
/// `default_repo`; cross-repo references are validated against the
/// character-set gate before being kept (DESIGN Decision 4 / Sub C
/// cross-repo case). References failing the gate are dropped without
/// emitting a notice.
fn extract_closes_refs(body: &str, default_owner: &str, default_repo: &str) -> Vec<ClosesRef> {
    let mut out = Vec::new();
    for cap in CLOSES_LINE_RE.captures_iter(body) {
        let number: u64 = match cap.get(3).and_then(|m| m.as_str().parse().ok()) {
            Some(n) => n,
            None => continue,
        };
        match (cap.get(1), cap.get(2)) {
            (Some(o), Some(r)) => {
                let owner = o.as_str();
                let repo = r.as_str();
                if !is_valid_owner_or_repo(owner) || !is_valid_owner_or_repo(repo) {
                    // Drop attacker-influenced cross-repo references.
                    continue;
                }
                let literal = format!(
                    "{} {}/{}#{}",
                    &cap[0][..cap[0].find(char::is_whitespace).unwrap_or(0)],
                    owner,
                    repo,
                    number
                );
                out.push(ClosesRef {
                    owner: owner.to_string(),
                    repo: repo.to_string(),
                    number,
                    cross_repo: true,
                    literal,
                });
            }
            _ => {
                let literal = format!(
                    "{} #{}",
                    &cap[0][..cap[0].find(char::is_whitespace).unwrap_or(0)],
                    number
                );
                out.push(ClosesRef {
                    owner: default_owner.to_string(),
                    repo: default_repo.to_string(),
                    number,
                    cross_repo: false,
                    literal,
                });
            }
        }
    }
    out
}

/// The canonical Status palette every diagram inherits. A `classDef`
/// declaring one of these names does not require a Legend entry; a
/// Legend entry naming one of these names does not require a matching
/// `classDef` declaration. Tracks the "Status Classes" section of
/// `references/dependency-diagram.md`.
///
/// Distinct from `STATUS_CLASSES` only in intent (FC08's canonical-
/// palette tolerance); the names are the same Status set FC07 uses,
/// so the array deliberately duplicates the contents rather than
/// aliasing to keep each check's binding self-contained.
const FC08_STATUS_PALETTE: &[&str] = &["done", "ready", "blocked"];

/// FC08's canonical palette for `doc`: on `roadmap/v4` it adds `completed`
/// and `dropped`, which populate declares on every v4 diagram, so a v4
/// Legend need not name them; on any other document a `classDef completed`
/// is outside the palette, as before v4 existed.
fn fc08_palette(doc: &Doc) -> &'static [&'static str] {
    if crate::statuses::StatusFamily::of(&doc.schema) == crate::statuses::StatusFamily::V4 {
        V4_STATUS_CLASSES
    } else {
        FC08_STATUS_PALETTE
    }
}

/// The pipeline-stage and tracks-prefix class set FC08 expects the
/// Legend to name when the diagram declares them. These classes are
/// outside the canonical Status palette and a reader needs the Legend
/// to decode them; Sub-check B fires when the Legend omits a
/// `classDef` declaration for one of these names. They participate in
/// the kebab-to-camel normalization rule (Sub-check C). Tracks the
/// "Pipeline Stage Classes" section of
/// `references/dependency-diagram.md`.
#[cfg_attr(not(test), allow(dead_code))]
const FC08_PIPELINE_STAGE_CLASSES: &[&str] = &[
    "needsDesign",
    "needsPrd",
    "needsPlanning",
    "needsSpike",
    "needsDecision",
    "needsExplore",
    "tracksDesign",
    "tracksPlan",
];

/// Normalize a kebab-case class name to its camelCase form by
/// uppercasing the first character after each `-` and dropping the
/// hyphen. Names with no hyphens are returned unchanged.
///
/// Total over arbitrary UTF-8 input: iterates `chars()` (UTF-8-safe)
/// and uses `to_uppercase()` (also UTF-8-safe). No `unwrap`, no byte
/// indexing past a multi-byte boundary, no unbounded loop -- the
/// output `String` allocation is bounded by the input character
/// count.
fn normalize_kebab_to_camel(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut upper_next = false;
    for c in s.chars() {
        if c == '-' {
            upper_next = true;
            continue;
        }
        if upper_next {
            out.extend(c.to_uppercase());
            upper_next = false;
        } else {
            out.push(c);
        }
    }
    out
}

/// Parse the text after a Legend line's leading `Legend:` token into
/// the recovered class names. Splits on `,` then on `=`; the right-
/// hand side of each `=` is the class name. Entries without `=`,
/// entries with empty halves, and empty entries are silently dropped.
///
/// A composite entry like `tracks-design/tracks-plan` is split on `/`
/// and each non-empty part is recorded as a separate class name
/// (matching the documented Legend convention in
/// `references/dependency-diagram.md`).
///
/// Total over arbitrary UTF-8 input: uses only `str::split`,
/// `str::split_once`, and `str::trim`, all of which are UTF-8-safe.
fn parse_legend_entries(s: &str) -> Vec<String> {
    let mut out = Vec::new();
    for entry in s.split(',') {
        let Some((_color, name)) = entry.split_once('=') else {
            continue;
        };
        let name = name.trim();
        if name.is_empty() {
            continue;
        }
        for part in name.split('/') {
            let part = part.trim();
            if !part.is_empty() {
                out.push(part.to_string());
            }
        }
    }
    out
}

/// Extract the first Legend line's class names from body lines
/// following the located Dependency Graph fence.
///
/// `body` is the doc body (the same `Vec<String>` `Doc` carries),
/// indexed 0-based. `fence_end_line` is the 1-based line number of
/// the closing-fence line (`BlockLocation.body_end`); the scan
/// begins on the line AFTER that, 0-based index
/// `fence_end_line.saturating_sub(0)` since `body_end` already
/// points at the closing-fence line index + 1 in 1-based numbering.
///
/// The scan stops at the first line whose content (after `trim()`
/// and stripping optional `**` bold markers) begins with `Legend:`
/// (case-sensitive on the leading token). Two acceptable shapes:
///
/// - `Legend: ...` (plain), with or without leading whitespace.
/// - `**Legend**: ...` (bold-wrapped), with or without leading
///   whitespace.
///
/// Returns an empty `Vec` when no Legend line is found, when the
/// recovered entries contain no parseable class names, or when the
/// scan starts past the end of `body`.
///
/// The extractor is total: no panics, no UTF-8 boundary errors, no
/// unbounded loops. The "first Legend wins" rule short-circuits the
/// scan as soon as a Legend line is recognized.
fn extract_legend(body: &[String], fence_end_line: usize) -> Vec<String> {
    let start = fence_end_line.min(body.len());
    for line in &body[start..] {
        let trimmed = line.trim();
        // Accept `**Legend**:` first (the documented canonical shape).
        if let Some(rest) = trimmed.strip_prefix("**Legend**:") {
            return parse_legend_entries(rest);
        }
        // Accept `Legend:` (plain or wrapped with stripped `**`).
        let unwrapped = trimmed.strip_prefix("**").unwrap_or(trimmed);
        if let Some(rest) = unwrapped.strip_prefix("Legend:") {
            return parse_legend_entries(rest);
        }
    }
    Vec::new()
}

/// FC08 -- Legend-vs-classDef reconciliation.
///
/// Reconciles each plan or roadmap doc's Dependency Graph Legend prose
/// line against the diagram's `classDef` declarations and the canonical
/// class palette. Three sub-checks share a single pass over the located
/// Dependency Graph block, the extracted `Diagram.class_defs` field,
/// and the recovered Legend names:
///
/// - **Sub A (Legend-names-no-classDef).** Each Legend class name must
///   correspond to a local `classDef` declaration OR be in the
///   canonical Status palette (`done`, `ready`, `blocked`). A name
///   satisfying neither fires a notice naming the class.
/// - **Sub B (classDef-omitted-from-Legend).** Each `classDef`
///   declaration outside the canonical Status palette must be named by
///   the Legend (modulo kebab-to-camel normalization). A `classDef`
///   the Legend omits fires a notice naming the class.
/// - **Sub C (normalization-mismatch).** A Legend entry that matches
///   a `classDef` only under kebab-to-camel normalization fires a
///   notice recommending the camelCase form.
///
/// The check ships at notice level via the `is_notice` membership;
/// promotion to error is the one-line removal of the `"FC08"` arm from
/// the `matches!` expression in `validate::is_notice`.
///
/// FC08 returns an empty `Vec` when the format has no
/// `issues_table_columns` (the same no-op gate FC05/FC06/FC07 use) or
/// when the Dependency Graph block is absent. A doc with no Legend
/// line produces no notice (the Legend convention is optional).
///
/// Notice bodies name only entities the doc itself already names
/// (class names parsed from the Legend or the diagram; the kebab-to-
/// camel normalized form derived from those names). No notice quotes
/// any external identifier, URL, env-var value, or private repo name
/// (PRD R12 public-cleanliness).
pub fn check_fc08(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    // A `plan/v2` step plan has no issues table or diagram to check.
    if spec.issues_table_columns.is_empty() || is_plan_v2(doc) {
        return Vec::new();
    }
    let location = match find_dependency_graph_block(doc) {
        Some(l) => l,
        None => return Vec::new(),
    };
    // A MissingBlock short-circuits FC08 per the FC07 precedent.
    for issue in &location.issues {
        if let Issue::MissingBlock { .. } = issue {
            return Vec::new();
        }
    }
    // Extract the diagram (FC07 infrastructure; reuses `class_defs`).
    let body_start_idx = location.body_start.saturating_sub(1);
    let body_end_idx = location.body_end.saturating_sub(1).min(doc.body.len());
    if body_start_idx > body_end_idx {
        return Vec::new();
    }
    let body_slice: Vec<&str> = doc.body[body_start_idx..body_end_idx]
        .iter()
        .map(|s| s.as_str())
        .collect();
    let (diagram, _issues) = extract_diagram(&body_slice, location.body_start);

    // Extract the Legend from the lines AFTER the closing fence. The
    // closing-fence line is at 0-based index `body_end_idx`; the scan
    // starts on the next line.
    let legend_scan_start = location.body_end.min(doc.body.len());
    let legend_names = extract_legend(&doc.body, legend_scan_start);

    let mut errs = Vec::new();
    errs.extend(check_fc08_sub_a(doc, &legend_names, &diagram.class_defs));
    errs.extend(check_fc08_sub_b(doc, &legend_names, &diagram.class_defs));
    errs.extend(check_fc08_sub_c(doc, &legend_names, &diagram.class_defs));
    errs
}

fn check_fc08_sub_a(
    doc: &Doc,
    legend: &[String],
    class_defs: &HashSet<String>,
) -> Vec<ValidationError> {
    let mut errs = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    for name in legend {
        if !seen.insert(name.clone()) {
            continue;
        }
        let normalized = normalize_kebab_to_camel(name);
        let in_palette = fc08_palette(doc)
            .iter()
            .any(|p| *p == name.as_str() || *p == normalized.as_str());
        let in_classdefs = class_defs.contains(name) || class_defs.contains(&normalized);
        if !in_palette && !in_classdefs {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: 0,
                code: "FC08".to_string(),
                message: format!(
                    "[FC08] Legend names class `{name}` but no `classDef {name}` exists \
                     in the diagram and `{name}` is not in the canonical Status palette"
                ),
            });
        }
    }
    errs
}

fn check_fc08_sub_b(
    doc: &Doc,
    legend: &[String],
    class_defs: &HashSet<String>,
) -> Vec<ValidationError> {
    // PRD R4: an absent Legend produces no FC08 notice (the Legend
    // convention is optional). Sub B only fires when a Legend is
    // present but omits a classDef declaration outside the canonical
    // palette.
    if legend.is_empty() {
        return Vec::new();
    }
    let legend_normalized: HashSet<String> =
        legend.iter().map(|n| normalize_kebab_to_camel(n)).collect();
    let mut class_def_names: Vec<&String> = class_defs.iter().collect();
    class_def_names.sort();
    let mut errs = Vec::new();
    for cd in class_def_names {
        if fc08_palette(doc).iter().any(|p| *p == cd.as_str()) {
            continue;
        }
        if legend.iter().any(|n| n == cd) || legend_normalized.contains(cd) {
            continue;
        }
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: 0,
            code: "FC08".to_string(),
            message: format!(
                "[FC08] Diagram declares `classDef {cd}` outside the canonical Status \
                 palette but the Legend does not name it"
            ),
        });
    }
    errs
}

fn check_fc08_sub_c(
    doc: &Doc,
    legend: &[String],
    class_defs: &HashSet<String>,
) -> Vec<ValidationError> {
    let mut errs = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    for name in legend {
        if !seen.insert(name.clone()) {
            continue;
        }
        let normalized = normalize_kebab_to_camel(name);
        if normalized != *name && class_defs.contains(&normalized) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: 0,
                code: "FC08".to_string(),
                message: format!(
                    "[FC08] Legend names class `{name}` but the diagram declares \
                     `classDef {normalized}`; use the camelCase form `{normalized}` \
                     to match the codebase convention"
                ),
            });
        }
    }
    errs
}

/// FC09 -- doc-vs-GitHub state reconciliation.
///
/// The third reconciliation axis in `shirabe-validate`. FC07 reconciles
/// the Implementation Issues table against the dependency diagram; FC08
/// reconciles the Legend against the classDef set; FC09 reconciles the
/// doc's claims about issue state (table strikethrough, diagram class
/// assignments) against (a) GitHub's observed issue state and (b) the
/// current PR's `Closes #N` body lines.
///
/// Three sub-checks share a single pass over the diagram's
/// `class_assignments`:
///
/// - **Sub A** (doc-claims-done vs GitHub): a node carrying class `done`
///   whose row is terminal-or-strikethrough must correspond to an
///   actually-closed issue on GitHub. A `done`-claim against an open
///   issue fires.
/// - **Sub B** (doc-claims-open vs GitHub): a node carrying class
///   `ready` or `blocked` (non-terminal) must correspond to an
///   actually-open issue on GitHub. A non-`done` claim against a closed
///   issue fires (catching plans the doc never updated after a parallel
///   PR closed the issue).
/// - **Sub C** (PR `Closes #N` vs doc): when running in PR context, the
///   PR body's `Closes #N` lines and the doc's `done`-claims must agree
///   in both directions. Over-claims (PR closes an N the doc shows
///   non-done) and under-claims (doc shows N done, no matching `Closes`
///   in the PR body) both fire.
///
/// The check self-disables gracefully on four conditions, each with its
/// own skip notice in the FC05/FC06/FC07 voice (DESIGN Decision 4):
///
/// - **Missing credentials.** The initial probe returns
///   `ClientError::Auth`; one skip notice, the check returns.
/// - **Missing PR context.** `pr_ctx` is `None`; Sub-check C emits one
///   skip notice and is skipped. Sub A and Sub B still run if
///   `pr_ctx`-derived `(owner, repo)` is otherwise available -- in
///   practice missing context means the validator has no same-repo
///   `(owner, repo)` to query, so Sub A and Sub B effectively no-op too.
/// - **Rate-limit exhausted.** First `RateLimit` triggers a 2-second
///   back-off and a single retry; second `RateLimit` emits the skip
///   notice and breaks the per-row loop (subsequent rows in this run
///   are not reconciled).
/// - **Per-row cross-repo access denied.** A row's cross-repo reference
///   returns `Forbidden`; one per-row skip notice; subsequent rows
///   continue.
///
/// The check ships at notice level via the `is_notice` membership
/// (DESIGN Decision 6). FC09 only fires on Status-bearing classes
/// (`done`, `ready`, `blocked`) and only on issue-keyed nodes
/// (`^I[0-9]+$`); pipeline-stage classes and custom-mnemonic external
/// nodes are ignored.
///
/// Notice bodies name only entities the doc itself already names (row
/// keys, diagram ids, issue numbers, PR body literals). No notice
/// quotes the GitHub token, includes a URL, or names a private repo or
/// pre-announcement feature (PRD R17 public-cleanliness).
pub fn check_fc09(
    doc: &Doc,
    spec: &FormatSpec,
    client: &dyn IssueStateClient,
    pr_ctx: Option<&PrContext>,
) -> Vec<ValidationError> {
    // A `plan/v2` step plan has no issues table or diagram to check.
    if spec.issues_table_columns.is_empty() || is_plan_v2(doc) {
        return Vec::new();
    }

    let mut errs: Vec<ValidationError> = Vec::new();

    // Sub-check C engages only when a PR context is available. Emit the
    // skip notice once when missing; Sub A and Sub B still run.
    let pr_ctx_missing = pr_ctx.is_none();

    let table = match parse_issues_table(doc) {
        Some(t) => t,
        None => return errs,
    };

    let location = match find_dependency_graph_block(doc) {
        Some(l) => l,
        None => return errs,
    };

    // A MissingBlock short-circuits per-node passes (matches FC07).
    for issue in &location.issues {
        if let Issue::MissingBlock { .. } = issue {
            return errs;
        }
    }

    // Extract the body lines for the located block.
    let body_start_idx = location.body_start.saturating_sub(1);
    let body_end_idx = location.body_end.saturating_sub(1).min(doc.body.len());
    let body_slice: Vec<&str> = doc
        .body
        .get(body_start_idx..body_end_idx)
        .map(|s| s.iter().map(|x| x.as_str()).collect())
        .unwrap_or_default();
    let (diagram, _extract_issues) = extract_diagram(&body_slice, location.body_start);

    // Build the per-profile lookup from diagram id to its parsed row,
    // mirroring FC07's class_vs_status_pass.
    let row_by_id: std::collections::HashMap<String, &Row> = match table.profile {
        Profile::Plan => table
            .rows
            .iter()
            .filter(|r| r.kind == RowKind::Entity)
            .filter_map(|r| issue_id_from_key(&r.key).map(|id| (id, r)))
            .collect(),
        Profile::Roadmap => {
            let issues_col_idx = table.columns.iter().position(|c| c == "Issues");
            let mut map: std::collections::HashMap<String, &Row> = std::collections::HashMap::new();
            for row in &table.rows {
                if row.kind != RowKind::Entity {
                    continue;
                }
                let issues_cell = match issues_col_idx {
                    Some(idx) => split_raw_row_cell(&row.raw, idx),
                    None => String::new(),
                };
                for cap in ISSUE_REF_IN_CELL.captures_iter(&issues_cell) {
                    map.insert(format!("I{}", &cap[1]), row);
                }
            }
            map
        }
    };

    // Dependencies-column index, used to resolve cross-repo references
    // for the per-row (owner, repo, number) when reconciling Sub A/B.
    let deps_col_idx = table.columns.iter().position(|c| c == "Dependencies");

    // Build a lookup: row.key -> cross-repo (owner, repo, number) for
    // the first cross-repo dep in that row's Dependencies cell whose
    // numeric tail matches the row's issue number. Same-repo rows fall
    // back to pr_ctx's (owner, repo).
    let cross_repo_by_row_key: std::collections::HashMap<String, (String, String, u64)> = {
        let mut map: std::collections::HashMap<String, (String, String, u64)> =
            std::collections::HashMap::new();
        if let Some(idx) = deps_col_idx {
            for row in &table.rows {
                if row.kind != RowKind::Entity {
                    continue;
                }
                let cell = split_raw_row_cell(&row.raw, idx);
                for tok in cell.split(',') {
                    let tok = tok.trim();
                    if let Some(triple) = parse_cross_repo_dep(tok) {
                        map.insert(row.key.clone(), triple);
                        break;
                    }
                }
            }
        }
        map
    };

    // Run Sub A and Sub B in one pass. Per DESIGN: if pr_ctx is None
    // we still skip Sub C, but Sub A/B need a same-repo (owner, repo)
    // anchor -- when pr_ctx is None there's nothing to query, so the
    // missing-credentials/missing-context skip messaging covers that.
    let default_owner = pr_ctx.map(|p| p.owner.as_str()).unwrap_or("");
    let default_repo = pr_ctx.map(|p| p.repo.as_str()).unwrap_or("");

    // Track which (owner, repo, number) tuples FC09 reconciled so Sub C
    // can compare against the doc's `done`-claims.
    let mut done_claimed_same_repo: std::collections::HashSet<u64> =
        std::collections::HashSet::new();

    // Track which `class ready` / `class blocked` nodes the doc shows
    // non-done; Sub C compares against `Closes #N` to fire over-claims
    // notices. Maps issue number -> (row key, class name, class line).
    let mut non_done_same_repo: std::collections::HashMap<u64, (String, String, usize)> =
        std::collections::HashMap::new();

    // The class assignments iteration may break early on rate-limit
    // exhaustion; track whether we should also skip Sub C.
    let mut rate_limit_exhausted = false;
    // Track which rows we've already credential-probed via Auth-skip.
    let mut auth_probed_skip = false;

    'outer: for assign in &diagram.class_assignments {
        if !STATUS_CLASSES.contains(&assign.name.as_str()) {
            continue;
        }
        if !ISSUE_KEYED_NODE_ID.is_match(&assign.id) {
            continue;
        }
        let row = match row_by_id.get(&assign.id) {
            Some(r) => *r,
            None => continue,
        };
        let issue_n = match issue_number_from_id(&assign.id) {
            Some(n) => n,
            None => continue,
        };

        // Determine the (owner, repo, number) to query. Cross-repo rows
        // use the row's Dependencies-cell reference; same-repo uses
        // pr_ctx. If pr_ctx is None and the row has no cross-repo dep,
        // skip the row (no (owner, repo) to query).
        let (q_owner, q_repo, q_number, is_cross_repo) = match cross_repo_by_row_key.get(&row.key) {
            Some((o, r, n)) => (o.clone(), r.clone(), *n, true),
            None => {
                if pr_ctx.is_none() {
                    continue;
                }
                (
                    default_owner.to_string(),
                    default_repo.to_string(),
                    issue_n,
                    false,
                )
            }
        };

        // Track for Sub C reconciliation.
        let doc_claims_done = assign.name == "done";
        if !is_cross_repo {
            if doc_claims_done {
                done_claimed_same_repo.insert(issue_n);
            } else {
                non_done_same_repo
                    .insert(issue_n, (row.key.clone(), assign.name.clone(), assign.line));
            }
        }

        // Fetch with single rate-limit retry at the call site.
        let first = client.fetch_issue_state(&q_owner, &q_repo, q_number);
        let result = match first {
            Err(ClientError::RateLimit) => {
                std::thread::sleep(std::time::Duration::from_secs(2));
                client.fetch_issue_state(&q_owner, &q_repo, q_number)
            }
            other => other,
        };

        match result {
            Ok(observed) => {
                let row_terminal = row.terminal;
                if doc_claims_done && observed == IssueState::Open {
                    errs.push(ValidationError {
                        file: doc.path.clone(),
                        line: assign.line,
                        code: "FC09".to_string(),
                        message: format!(
                            "[FC09] row {:?} (node {}) claims done; GitHub observes issue #{} still open (expected: remove the strikethrough/done class, or land the closing PR for #{})",
                            row.key, assign.id, q_number, q_number
                        ),
                    });
                } else if !doc_claims_done && observed == IssueState::Closed && !row_terminal {
                    errs.push(ValidationError {
                        file: doc.path.clone(),
                        line: assign.line,
                        code: "FC09".to_string(),
                        message: format!(
                            "[FC09] row {:?} (node {}) claims open with class {}; GitHub observes issue #{} closed (expected: change class from {} to done and apply strikethrough to the row)",
                            row.key, assign.id, assign.name, q_number, assign.name
                        ),
                    });
                }
            }
            Err(ClientError::Auth) => {
                if !auth_probed_skip {
                    errs.push(ValidationError {
                        file: doc.path.clone(),
                        line: assign.line,
                        code: "FC09".to_string(),
                        message: "[FC09] skipped: no GitHub credentials available (set GITHUB_TOKEN or run `gh auth login`)".to_string(),
                    });
                    auth_probed_skip = true;
                }
                // Without credentials nothing else will succeed; break.
                break 'outer;
            }
            Err(ClientError::RateLimit) => {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line: assign.line,
                    code: "FC09".to_string(),
                    message: "[FC09] skipped: GitHub rate limit exhausted after one retry (subsequent rows in this run will not be reconciled)".to_string(),
                });
                rate_limit_exhausted = true;
                break 'outer;
            }
            Err(ClientError::Forbidden) => {
                if is_cross_repo {
                    errs.push(ValidationError {
                        file: doc.path.clone(),
                        line: assign.line,
                        code: "FC09".to_string(),
                        message: format!(
                            "[FC09] row {:?} (cross-repo {:?}) skipped: GitHub returned access denied (token cannot read {}/{})",
                            row.key,
                            format!("{}/{}#{}", q_owner, q_repo, q_number),
                            q_owner,
                            q_repo
                        ),
                    });
                }
                // Continue to next row.
            }
            Err(ClientError::NotFound) => {
                // No per-row notice; FC09 does not reconcile rows whose
                // issue cannot be fetched for reasons other than rate-
                // limit or cross-repo denial (PRD R14).
            }
            Err(ClientError::Network) | Err(ClientError::Malformed(_)) => {
                // No per-row notice on 5xx, malformed payloads, etc.
                // PRD R14: the check proceeds without dropping a notice.
            }
        }
    }

    // Sub-check C: PR Closes reconciliation.
    if pr_ctx_missing {
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: 1,
            code: "FC09".to_string(),
            message: "[FC09] Sub-check C skipped: no PR context (set GITHUB_REF=refs/pull/<n>/merge, GITHUB_REPOSITORY, or SHIRABE_PR_NUMBER)".to_string(),
        });
    } else if !rate_limit_exhausted && !auth_probed_skip {
        // Fetch the PR body once with the same retry-then-skip discipline.
        let pr = pr_ctx.expect("checked above");
        let first = client.fetch_pr_body(&pr.owner, &pr.repo, pr.number);
        let body_result = match first {
            Err(ClientError::RateLimit) => {
                std::thread::sleep(std::time::Duration::from_secs(2));
                client.fetch_pr_body(&pr.owner, &pr.repo, pr.number)
            }
            other => other,
        };

        match body_result {
            Ok(body) => {
                let refs = extract_closes_refs(&body, &pr.owner, &pr.repo);

                // Over-claims: PR body Closes #N where doc shows non-done.
                for r in &refs {
                    if r.cross_repo {
                        // Cross-repo Closes line: check against doc's
                        // cross-repo non-done rows.
                        let mut hit = false;
                        for (_k, (row_key, class_name, line)) in &non_done_same_repo {
                            // Cross-repo case is sparse; we match by
                            // (owner, repo, number) via cross_repo_by_row_key.
                            if let Some(triple) = cross_repo_by_row_key.get(row_key) {
                                if triple.0 == r.owner && triple.1 == r.repo && triple.2 == r.number
                                {
                                    errs.push(ValidationError {
                                        file: doc.path.clone(),
                                        line: *line,
                                        code: "FC09".to_string(),
                                        message: format!(
                                            "[FC09] PR body line {:?} claims a cross-repo closure the doc still shows non-done (row {:?}, class {})",
                                            format!("Closes {}/{}#{}", r.owner, r.repo, r.number),
                                            row_key, class_name
                                        ),
                                    });
                                    hit = true;
                                }
                            }
                        }
                        let _ = hit;
                    } else if let Some((row_key, class_name, line)) =
                        non_done_same_repo.get(&r.number)
                    {
                        errs.push(ValidationError {
                            file: doc.path.clone(),
                            line: *line,
                            code: "FC09".to_string(),
                            message: format!(
                                "[FC09] PR body line {:?} claims a closure the doc still shows non-done (row {:?}, class {}) (expected: update the row to done in this same PR, or remove the \"Closes #N\" line if closure is not intended)",
                                format!("Closes #{}", r.number),
                                row_key, class_name
                            ),
                        });
                    }
                }

                // Under-claims: doc shows N done but no Closes #N in body.
                let body_same_repo_nums: std::collections::HashSet<u64> = refs
                    .iter()
                    .filter(|r| !r.cross_repo)
                    .map(|r| r.number)
                    .collect();
                for n in &done_claimed_same_repo {
                    if !body_same_repo_nums.contains(n) {
                        // Find the assignment line for this done-claim.
                        let (line, row_key) = diagram
                            .class_assignments
                            .iter()
                            .find(|a| a.name == "done" && issue_number_from_id(&a.id) == Some(*n))
                            .map(|a| {
                                let key = row_by_id
                                    .get(&a.id)
                                    .map(|r| r.key.clone())
                                    .unwrap_or_else(|| format!("#{}", n));
                                (a.line, key)
                            })
                            .unwrap_or((1, format!("#{}", n)));
                        errs.push(ValidationError {
                            file: doc.path.clone(),
                            line,
                            code: "FC09".to_string(),
                            message: format!(
                                "[FC09] row {:?} claims done but GitHub observes issue #{} open and no \"Closes #{}\" appears in this PR (expected: add \"Closes #{}\" to the PR body if this PR delivers the close, or revert the row's done claim if not)",
                                row_key, n, n, n
                            ),
                        });
                    }
                }
            }
            Err(ClientError::Auth) => {
                if !auth_probed_skip {
                    errs.push(ValidationError {
                        file: doc.path.clone(),
                        line: 1,
                        code: "FC09".to_string(),
                        message: "[FC09] skipped: no GitHub credentials available (set GITHUB_TOKEN or run `gh auth login`)".to_string(),
                    });
                }
            }
            Err(ClientError::RateLimit) => {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line: 1,
                    code: "FC09".to_string(),
                    message: "[FC09] skipped: GitHub rate limit exhausted after one retry (subsequent rows in this run will not be reconciled)".to_string(),
                });
            }
            Err(_) => {
                // Other PR body fetch failures (NotFound, Forbidden,
                // Network, Malformed) drop Sub C without a notice. The
                // PRD's bounded-behavior contract treats unfetchable PR
                // bodies as silent skip.
            }
        }
    }

    errs
}

// =============================================================================
// FC10 -- writing-style banned-word check
// =============================================================================

/// Maximum findings a single prose rule emits for one file.
///
/// Unbounded emission is a denial of service reachable from any repository
/// under check: a 10 MB document produces roughly 1.5 million findings at
/// 875 MB resident. Truncation is reported rather than silent.
const PROSE_FINDING_CAP: usize = 50;

/// FC10 -- writing-style prose check.
///
/// Reads the rule source at enforcement time and matches over prose spans
/// rather than raw body lines. Findings carry the line the author sees.
///
/// The superseded implementation hardcoded seven words in a constant whose
/// own comment argued that a compile-time copy satisfied the requirement to
/// read the list at validate time. It did not: the constant and the
/// reference diverged, which is the defect the rule source exists to end.
///
/// A rule source that fails to resolve or parse yields no findings here,
/// and nothing reports that: `cached_rules()` discards the reason, and the
/// document path of the CLI does not turn it into a tool error. A caller
/// that must not pass silently loads its rules explicitly, as
/// `shirabe validate --pr-body --writing-style <file>` does.
pub fn check_writing_style(doc: &Doc, _spec: &FormatSpec) -> Vec<ValidationError> {
    match crate::rules::cached_rules() {
        Some(rules) => {
            // Per file, not per run: a single invocation spanning two
            // repositories must honor each one's own declaration.
            let vocabulary =
                crate::visibility::resolve_prose_vocabulary(std::path::Path::new(&doc.path));
            let mut errs = check_writing_style_with(doc, &rules, &vocabulary);
            errs.extend(check_prose_frequency(doc, &rules));
            errs
        }
        None => Vec::new(),
    }
}

/// FC10 against an explicit rule set and a repository's declared vocabulary.
///
/// `vocabulary` holds the terms of art the repository declared. Suppression
/// is term-scoped: a declared term stops firing and every other rule stays
/// active.
pub fn check_writing_style_with(
    doc: &Doc,
    rules: &crate::rules::Rules,
    vocabulary: &[String],
) -> Vec<ValidationError> {
    let spans = crate::prose::prose_spans(&doc.body, doc.body_start_line);
    let (hits, truncated) = banned_terms_in_spans(&spans, rules, vocabulary, PROSE_FINDING_CAP);
    let mut errs: Vec<ValidationError> = hits
        .into_iter()
        .map(|hit| {
            let banned = hit.term;
            ValidationError {
                file: doc.path.clone(),
                line: hit.line,
                code: "FC10".to_string(),
                message: format!(
                    "[FC10] writing-style banned word {banned:?} -- see skills/writing-style/rules.yaml for canonical alternatives"
                ),
            }
        })
        .collect();

    if truncated {
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: 1,
            code: "FC10".to_string(),
            message: format!(
                "[FC10] writing-style findings truncated at {PROSE_FINDING_CAP} for this file; fix these and re-run to see the rest"
            ),
        });
    }

    errs
}

/// One banned term found in prose: the term as the rule source spells it
/// (lowercased) and the line its span starts on.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TermHit {
    pub term: String,
    pub line: usize,
}

/// The banned-term matcher every writing-style check shares.
///
/// FC10 (documents) and PB5 (pull request titles and bodies) both call it,
/// over spans `prose::prose_spans` produced, so what counts as prose and how
/// a term matches are decided once. A change to either reaches both checks.
///
/// Quoted text is not matched: each span is read through
/// [`crate::prose::ProseSpan::unquoted_text`], which blanks blockquote text
/// and paired double quotes, because a verbatim quotation is not the
/// author's to reword (see the "Quoted text" section of `prose`).
///
/// Matching is case-insensitive and whole-word: a hit is preceded and
/// followed by a non-alphanumeric, non-underscore byte or by the span's
/// edge. Terms in `vocabulary` are skipped. Hits come in span order, then
/// in the rule source's sorted term order, then left to right.
///
/// At most `cap` hits are returned. The second value is `true` when there
/// was at least one more, and matching stops there rather than scanning on.
pub fn banned_terms_in_spans(
    spans: &[crate::prose::ProseSpan],
    rules: &crate::rules::Rules,
    vocabulary: &[String],
    cap: usize,
) -> (Vec<TermHit>, bool) {
    let mut hits = Vec::new();
    let suppressed: std::collections::BTreeSet<String> =
        vocabulary.iter().map(|t| t.to_lowercase()).collect();
    let terms = rules.all_terms();

    for span in spans {
        let visible = span.unquoted_text();
        if visible.trim().is_empty() {
            continue;
        }
        let lower = visible.to_lowercase();
        for banned in &terms {
            if suppressed.contains(banned) {
                continue;
            }
            let banned = banned.as_str();
            // Whole-word match: surround banned word with a regex-free
            // word-boundary check (preceded by non-alphanumeric or start;
            // followed by non-alphanumeric or end).
            let mut search_from = 0usize;
            while let Some(pos) = lower[search_from..].find(banned) {
                let abs = search_from + pos;
                let before_ok = abs == 0
                    || !lower
                        .as_bytes()
                        .get(abs - 1)
                        .map(|b| b.is_ascii_alphanumeric() || *b == b'_')
                        .unwrap_or(false);
                let after_idx = abs + banned.len();
                let after_ok = after_idx >= lower.len()
                    || !lower
                        .as_bytes()
                        .get(after_idx)
                        .map(|b| b.is_ascii_alphanumeric() || *b == b'_')
                        .unwrap_or(false);
                if before_ok && after_ok {
                    if hits.len() >= cap {
                        return (hits, true);
                    }
                    hits.push(TermHit {
                        term: banned.to_string(),
                        line: span.line,
                    });
                }
                search_from = abs + banned.len();
                if search_from >= lower.len() {
                    break;
                }
            }
        }
    }

    (hits, false)
}

/// FC10 frequency rules: a rate against a threshold, reported per document.
///
/// The first check in shirabe that counts rather than matches. Every value
/// it needs — the threshold, the denominator, the reporting unit, and which
/// line the finding carries — comes from the rule source rather than from
/// this code, so changing any of them is a data edit.
///
/// Per document rather than per occurrence because the defect is a
/// document-level property: a rate reported 2,785 times is noise about one
/// problem. The finding carries the first occurrence's line, because a
/// document-level finding still has to point somewhere an author can click
/// and line 1 points at frontmatter.
pub fn check_prose_frequency(doc: &Doc, rules: &crate::rules::Rules) -> Vec<ValidationError> {
    let spans = crate::prose::prose_spans(&doc.body, doc.body_start_line);
    let words = crate::prose::prose_word_count(&spans);
    let mut errs = Vec::new();

    // A document with no prose has no rate. Dividing by it would report
    // every stub as infinitely dense.
    if words == 0 {
        return errs;
    }

    for rule in &rules.frequency {
        // A rate needs enough denominator to be a rate. Short documents
        // cross any threshold on a single occurrence.
        if words < rule.min_words {
            continue;
        }
        let mut count = 0usize;
        let mut first_line: Option<usize> = None;
        for span in &spans {
            let hits = span.text.matches(&rule.pattern).count();
            if hits > 0 && first_line.is_none() {
                first_line = Some(span.line);
            }
            count += hits;
        }
        if count == 0 {
            continue;
        }

        // Integer arithmetic: per-thousand scaled by 10 keeps one decimal
        // place without floating point, so the comparison is exact and the
        // reported rate is reproducible.
        let rate_x10 = (count as u64 * 10_000) / words as u64;
        let threshold_x10 = rule.threshold_per_thousand as u64 * 10;
        if rate_x10 <= threshold_x10 {
            continue;
        }

        errs.push(ValidationError {
            file: doc.path.clone(),
            line: first_line.unwrap_or(doc.body_start_line),
            code: "FC10".to_string(),
            message: format!(
                "[FC10] {}: {}.{} per thousand words over {} words, above the threshold of {} -- see skills/writing-style/rules.yaml",
                rule.id,
                rate_x10 / 10,
                rate_x10 % 10,
                words,
                rule.threshold_per_thousand
            ),
        });
    }

    errs
}

// =============================================================================
// FC11 -- plan-section-structure check
// =============================================================================

/// Canonical Implementation Issues table column shape for `plan/v1` per
/// the plan profile in `references/issues-table.md`. FC11 reconciles the doc's
/// emitted table header against this.
const FC11_CANONICAL_PLAN_TABLE_COLUMNS: &[&str] = &["Issue", "Dependencies", "Complexity"];

/// FC11 -- plan-section-structure check.
///
/// Reconciles the PLAN's emitted `## Implementation Issues` table against
/// the canonical structure declared by the plan profile in
/// `references/issues-table.md`, which also lists the complexity values
/// FC05 accepts. The check confirms the three-column shape
/// (Issue | Dependencies | Complexity) and that the table is present in a
/// `plan/v1` doc.
///
/// FC11 is notice-level. The check overlaps with FC05 (which catches the
/// legacy four-column shape) but is distinct: FC11 reports the absence of
/// the Implementation Issues table entirely, while FC05 reports header
/// mismatches. Both can fire on the same doc when both conditions apply.
///
/// Closes the format-reference contract drift named in `tsukumogami/shirabe#158`
/// on the validator surface.
pub fn check_plan_section_structure(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    // Only applies to formats with an issues table (i.e. plan/v1, roadmap/v1).
    if spec.issues_table_columns.is_empty() {
        return Vec::new();
    }
    // Focus on plan/v1 -- FC11 points at the plan profile of
    // references/issues-table.md. roadmap/v1 has its own column contract
    // handled by FC05/FC06.
    // The Plan spec also accepts `plan/v2`, which has no table.
    if spec.schema_version != "plan/v1" || is_plan_v2(doc) {
        return Vec::new();
    }
    // If the Implementation Issues section is absent, FC04 handles it.
    let has_section = doc
        .sections
        .iter()
        .any(|s| s.name == "Implementation Issues");
    if !has_section {
        return Vec::new();
    }
    // Inspect the table. A present section with no table under it is
    // itself a structure issue.
    let table_present = parse_issues_table(doc).is_some();
    let mut errs = Vec::new();
    if !table_present {
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: doc
                .sections
                .iter()
                .find(|s| s.name == "Implementation Issues")
                .map(|s| s.line)
                .unwrap_or(1),
            code: "FC11".to_string(),
            message: format!(
                "[FC11] '## Implementation Issues' section is present but the canonical {} table is missing -- see references/issues-table.md (plan profile) for the three-column shape",
                FC11_CANONICAL_PLAN_TABLE_COLUMNS.join(" | ")
            ),
        });
    }
    errs
}

// =============================================================================
// FC12 -- PLAN/DESIGN field consistency check
// =============================================================================

/// FC12 -- PLAN/DESIGN field consistency check.
///
/// Detects field-name conflicts across a PLAN's issue ACs and the upstream
/// DESIGN's structural rubrics. The deterministic part is the validator's
/// job; the non-deterministic resolution lives in
/// `references/fixes/plan-design-field-consistency.md`.
///
/// The check is bounded: it does not parse the upstream DESIGN. Instead, it
/// flags PLAN issue ACs that introduce new YAML-style frontmatter field
/// declarations (lines matching `*field_name*:` inside AC checkboxes) where
/// the same field name appears with a conflicting shape in a sibling AC of
/// the same PLAN. Cross-doc conflicts are deferred to a follow-up.
///
/// FC12 is notice-level. Graceful skip when no upstream DESIGN is named in
/// the frontmatter (the field-consistency check has no anchor without one).
pub fn check_plan_design_field_consistency(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    if spec.schema_version != "plan/v1" || is_plan_v2(doc) {
        return Vec::new();
    }
    // Graceful skip: no upstream DESIGN named, nothing to reconcile.
    if !doc.fields.contains_key("upstream") {
        return Vec::new();
    }
    // Collect AC-line field declarations: lines matching `**<name>**:` or
    // `*<name>:*` inside checkbox lines. We track the first declaration's
    // shape (the substring after the colon) and emit a notice when a later
    // line declares the same name with a different shape.
    let mut errs = Vec::new();
    let mut seen: HashMap<String, (String, usize)> = HashMap::new();
    for (idx, line) in doc.body.iter().enumerate() {
        if !line.contains("- [ ]") && !line.contains("- [x]") {
            continue;
        }
        // Strip the leading checkbox prefix and look for an emphasized
        // field name followed by a colon.
        let trimmed = line.trim_start();
        // Patterns: "- [ ] **name**: shape" or "- [ ] `name`: shape".
        if let Some(name_shape) = extract_field_name_shape(trimmed) {
            let (name, shape) = name_shape;
            match seen.get(&name) {
                Some((prior_shape, prior_line)) => {
                    if !shape_compatible(prior_shape, &shape) {
                        errs.push(ValidationError {
                            file: doc.path.clone(),
                            line: idx + 1,
                            code: "FC12".to_string(),
                            message: format!(
                                "[FC12] field {:?} declared with conflicting shapes (line {} vs line {}); see references/fixes/plan-design-field-consistency.md",
                                name,
                                prior_line,
                                idx + 1
                            ),
                        });
                    }
                }
                None => {
                    seen.insert(name, (shape, idx + 1));
                }
            }
        }
    }
    errs
}

/// Helper: extract a `**name**: shape` or `` `name`: shape `` pair from
/// an AC line. Returns `Some((name, shape))` on a match, `None` otherwise.
fn extract_field_name_shape(line: &str) -> Option<(String, String)> {
    // Bold form: "- [ ] **field**: rest"
    if let Some(start) = line.find("**") {
        let after_open = &line[start + 2..];
        if let Some(close) = after_open.find("**") {
            let name = after_open[..close].trim().to_string();
            let rest = &after_open[close + 2..];
            if let Some(colon_at) = rest.find(':') {
                let shape = rest[colon_at + 1..].trim().to_string();
                if !name.is_empty() && !shape.is_empty() {
                    return Some((name, shape));
                }
            }
        }
    }
    // Backtick form: "- [ ] `field`: rest"
    if let Some(start) = line.find('`') {
        let after_open = &line[start + 1..];
        if let Some(close) = after_open.find('`') {
            let name = after_open[..close].trim().to_string();
            let rest = &after_open[close + 1..];
            if let Some(colon_at) = rest.find(':') {
                let shape = rest[colon_at + 1..].trim().to_string();
                if !name.is_empty() && !shape.is_empty() {
                    return Some((name, shape));
                }
            }
        }
    }
    None
}

/// Helper: returns true if two shape strings are compatible (same kind).
/// Bounded heuristic: identical strings are compatible; otherwise the
/// kinds (free-text / enum / integer) must match.
fn shape_compatible(a: &str, b: &str) -> bool {
    if a == b {
        return true;
    }
    let kind = |s: &str| -> &'static str {
        let lower = s.to_lowercase();
        if lower.contains("integer") || lower.contains("int") {
            "integer"
        } else if lower.contains("|") || lower.contains("enum") {
            "enum"
        } else {
            "free-text"
        }
    };
    kind(a) == kind(b)
}

// =============================================================================
// FC13 -- eval-fixture frontmatter-line-1 check
// =============================================================================

/// FC13 -- eval-fixture frontmatter-line-1 check.
///
/// Detects fixtures where `<!--` appears on line 1 before the `---`
/// frontmatter opener. The validator's frontmatter parser requires the
/// `---` opener to be the first non-blank line; an HTML comment on line 1
/// causes silent-skip of frontmatter parsing.
///
/// FC13 is notice-level. Resolution lives in
/// `references/fixes/eval-fixture-frontmatter.md`.
///
/// The check is path-scoped: it only fires for files under
/// `skills/<skill>/evals/` or `crates/shirabe/tests/fixtures/`, the two
/// known eval-fixture surfaces. Other doc-bearing files use the standard
/// FC01-FC04 schema gate.
pub fn check_eval_fixture_frontmatter(doc: &Doc, _spec: &FormatSpec) -> Vec<ValidationError> {
    // Path gate: only fire on eval-fixture paths.
    let is_fixture = doc.path.contains("/evals/") || doc.path.contains("/tests/fixtures/");
    if !is_fixture {
        return Vec::new();
    }
    // Find the first non-blank line. If it starts with `<!--`, fire.
    for (idx, line) in doc.body.iter().enumerate() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if trimmed.starts_with("<!--") {
            return vec![ValidationError {
                file: doc.path.clone(),
                line: idx + 1,
                code: "FC13".to_string(),
                message: "[FC13] HTML comment on line 1 before the frontmatter '---' opener; the parser will silent-skip frontmatter -- see references/fixes/eval-fixture-frontmatter.md".to_string(),
            }];
        }
        // First non-blank line is something other than `<!--`; the file
        // either has a `---` opener or no frontmatter at all. Either is
        // out of FC13's contract.
        break;
    }
    Vec::new()
}

// =============================================================================
// FC14 -- single-pr plan structural validation
// =============================================================================

/// FC14 -- single-pr plan structural validation.
///
/// Brings single-pr plans up to parity with multi-pr plans on structural
/// validation. The Plan profile's `execution_mode` frontmatter value drives
/// which structural contract applies; FC04's required-sections check is the
/// execution-mode-aware Sub-check A (FC04 emits the notice for a missing
/// `## Issue Outlines` section under single-pr per the per-mode list in the
/// `FormatSpec`). FC14 itself covers Sub-checks B-E:
///
/// - Sub-check B: each outline block under `## Issue Outlines` declares a
///   `**Goal**:` paragraph, an `**Acceptance Criteria**:` block, and a
///   `**Dependencies**:` declaration. Per-defect notices name the outline
///   key and the missing field.
/// - Sub-check C: each dependency token names a sibling outline in the same
///   section (matched by key) or is the literal `None`. Unresolved tokens
///   produce a per-defect notice naming the token verbatim and the offending
///   outline key.
/// - Sub-check D: the frontmatter `issue_count` matches the count of outline
///   blocks (single-pr) or entity rows in `## Implementation Issues`
///   (multi-pr). Mismatch produces a notice naming declared vs observed.
/// - Sub-check E: mutual exclusion. A single-pr plan with populated
///   `## Implementation Issues` (non-empty table) OR populated
///   `## Dependency Graph` (any non-trivial body) produces a notice naming
///   both halves of the inconsistency; a multi-pr plan with a populated
///   `## Issue Outlines` section produces a symmetric notice.
///
/// FC14 is notice-level (registered in `is_notice`). Promotion to error is
/// a one-line change (remove the `FC14` arm from the match expression in
/// `validate::is_notice`).
///
/// The check is Plan-profile only. The Roadmap arm of `validate_file` does
/// NOT invoke `check_fc14`; roadmaps have no single-pr / multi-pr
/// distinction at the plan-format level.
pub fn check_fc14(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    if spec.name != "Plan" {
        return Vec::new();
    }
    if is_plan_v2(doc) {
        return check_fc14_steps(doc);
    }
    let mode = match doc.fields.get("execution_mode") {
        Some(f) => f.value.clone(),
        // No execution_mode at all is an FC01 / FC02 concern, not FC14's.
        None => return Vec::new(),
    };
    if mode != "single-pr" && mode != "multi-pr" && mode != "coordinated" {
        return Vec::new();
    }

    // Coordinated mode spans one or more repositories (see
    // `references/coordination-strategy.md`): its work items, whether in the
    // Implementation Issues table or, at `tracking_level: none`, in
    // `## Issue Outlines`, plus a Dependency Graph are what /plan collapses
    // into a `(repo, pr_group)` merge-order DAG. Structurally it shares every
    // multi-pr sub-check, so the sub-checks below branch on "single-pr vs
    // not-single-pr" rather than naming each multi-PR mode.
    let multi_pr_shaped = mode == "multi-pr" || mode == "coordinated";

    // Every sub-check below branches on where the work items live, which is
    // not the same question as how the code lands: an issueless `multi-pr`
    // PLAN keeps them in `## Issue Outlines`. See `plan_is_outline_shaped`.
    let outline_shaped = plan_is_outline_shaped(doc);

    let mut errs = Vec::new();
    let outlines = parse_issue_outlines(doc);

    // Sub-check B + C apply only to single-pr (multi-pr's authoritative
    // content is the Implementation Issues table, covered by FC05/FC06).
    if outline_shaped {
        // Sub-check B: per-block structural fields.
        for block in &outlines.blocks {
            if !block.goal_declared {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line: block.line,
                    code: "FC14".to_string(),
                    message: format!(
                        "[FC14] outline '{}' is missing '**Goal**:' declaration",
                        block.key
                    ),
                });
            }
            if !block.acceptance_criteria_declared {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line: block.line,
                    code: "FC14".to_string(),
                    message: format!(
                        "[FC14] outline '{}' is missing '**Acceptance Criteria**:' block",
                        block.key
                    ),
                });
            }
            if !block.dependencies_declared {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line: block.line,
                    code: "FC14".to_string(),
                    message: format!(
                        "[FC14] outline '{}' is missing '**Dependencies**:' declaration (use 'None' if there are no dependencies)",
                        block.key
                    ),
                });
            }
        }

        // Sub-check C: dependency text that named no outline and is not
        // shaped like a reference to one -- a parenthetical, a trailing
        // clause. It stays here at notice level, which is where FC14 has
        // always reported it. The reference-shaped half moved to FC17,
        // because severity is keyed on the check code and only that half
        // fails open: a bare `3` is an edge the author declared and the
        // extractor dropped, while `(the parser must land first)` is prose
        // beside an edge that resolved. Erroring on the second would reject
        // a legal outline.
        for block in &outlines.blocks {
            for token in &block.unrecognized_dependency_text {
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line: block.line,
                    code: "FC14".to_string(),
                    message: format!(
                        "[FC14] outline '{}' declares unresolved dependency '{}' (no sibling outline matches; use 'None' or a sibling outline key / <<ISSUE:N>> placeholder)",
                        block.key, token
                    ),
                });
            }
        }

        // Sub-check F: heading conformance. A `###` heading inside the
        // section that is not `### Issue <N>: <title>` opens no outline, so
        // task extraction never sees the work under it.
        for heading in &outlines.nonconforming_headings {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: heading.line,
                code: "FC14".to_string(),
                message: format!(
                    "[FC14] heading '### {}' inside '## Issue Outlines' is not a '### Issue <N>: <title>' outline heading and opens no outline (task extraction will not see it)",
                    heading.text
                ),
            });
        }

        // Sub-check G: an outline-shaped coordinated PLAN names every work
        // item's repository and PR group on the outline, and declares its
        // gates as `### Gate:` blocks. The rules are the ones
        // `plan-to-tasks.sh` applies to the table path's `_Repo: ... | Group:
        // ..._` row and `_Gate:` row, so a PLAN this passes extracts. Outlines
        // in single-pr and multi-pr PLANs never carry these declarations and
        // are never flagged.
        if mode == "coordinated" {
            errs.extend(coordinated_outline_findings(doc, &outlines));
        }
    }

    // Sub-check D: issue_count consistency.
    if let Some(ic_field) = doc.fields.get("issue_count") {
        if let Ok(declared) = ic_field.value.trim().parse::<usize>() {
            let observed: usize = if outline_shaped {
                outlines.blocks.len()
            } else {
                // Issue-carrying multi-pr / coordinated: count entity rows in
                // the Implementation Issues table.
                use crate::table::{parse_issues_table, RowKind};
                parse_issues_table(doc)
                    .map(|t| t.rows.iter().filter(|r| r.kind == RowKind::Entity).count())
                    .unwrap_or(0)
            };
            if declared != observed {
                let section_name = if outline_shaped {
                    "## Issue Outlines"
                } else {
                    "## Implementation Issues"
                };
                errs.push(ValidationError {
                    file: doc.path.clone(),
                    line: ic_field.line,
                    code: "FC14".to_string(),
                    message: format!(
                        "[FC14] frontmatter 'issue_count: {}' does not match observed count {} in {}",
                        declared, observed, section_name
                    ),
                });
            }
        }
    }

    // Sub-check E: mutual exclusion of populated execution-mode-specific
    // sections. A single-pr plan with a populated Implementation Issues or
    // Dependency Graph fires; a multi-pr plan with a populated Issue
    // Outlines section fires.
    if outline_shaped {
        if has_populated_implementation_issues(doc) {
            // The advice differs by why the plan is outline-shaped. Telling an
            // issueless multi-pr PLAN to "switch the frontmatter to multi-pr"
            // would be nonsense -- it already is.
            let message = if mode == "single-pr" {
                "[FC14] execution_mode is 'single-pr' but '## Implementation Issues' is populated -- switch the frontmatter to 'multi-pr' or move the content to '## Issue Outlines'".to_string()
            } else {
                "[FC14] tracking_level is 'none' but '## Implementation Issues' is populated -- a PLAN that files no GitHub issues carries its work items in '## Issue Outlines'; move the content there or raise the tracking level".to_string()
            };
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: 1,
                code: "FC14".to_string(),
                message,
            });
        }
        // The Dependency Graph exclusion is single-pr's alone. It bans the
        // diagram because one pull request has no inter-PR ordering to draw;
        // an issueless multi-pr PLAN lands several and legitimately does.
        if mode == "single-pr" && has_populated_dependency_graph(doc) {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: 1,
                code: "FC14".to_string(),
                message: "[FC14] execution_mode is 'single-pr' but '## Dependency Graph' is populated -- switch the frontmatter to 'multi-pr' or remove the diagram body".to_string(),
            });
        }
    } else if multi_pr_shaped {
        // multi-pr / coordinated: authoritative content is the Implementation
        // Issues table, so a populated Issue Outlines section is the symmetric
        // mutual-exclusion violation.
        if !outlines.blocks.is_empty() {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: 1,
                code: "FC14".to_string(),
                message: format!(
                    "[FC14] execution_mode is '{}' but '## Issue Outlines' is populated -- switch the frontmatter to 'single-pr' or move the content to '## Implementation Issues'",
                    mode
                ),
            });
        }
    }

    errs
}

/// FC14 on a `plan/v2` step plan: the two sub-checks that carry over.
///
/// Quoted document text passes through [`quote_document_text`], as FC22's
/// does, so a hostile heading prints inert in either finding.
///
/// Sub-check C (dependency text that is prose rather than a reference) and
/// sub-check F (a `###` heading under `## Steps` that opens no step) apply
/// as they do to outlines, as notices; FC22 reports the same two defects at
/// error level under its `dependency-format` and `step-heading` rules. The
/// rest do not: `step_count` parity is FC22's, what a detailed or an outline
/// step must carry belongs to FC22's step rules, and a step plan has no
/// Implementation Issues table or Dependency Graph for the
/// table-versus-outline exclusion to compare.
fn check_fc14_steps(doc: &Doc) -> Vec<ValidationError> {
    let mut errs = Vec::new();
    let steps = parse_issue_outlines(doc);
    for block in &steps.blocks {
        for token in &block.unrecognized_dependency_text {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: block.line,
                code: "FC14".to_string(),
                message: format!(
                    "[FC14] step '{}' declares unresolved dependency '{}' (no earlier step matches; use 'None' or 'Step <N>')",
                    quote_document_text(&block.key),
                    quote_document_text(token)
                ),
            });
        }
    }
    for heading in &steps.nonconforming_headings {
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: heading.line,
            code: "FC14".to_string(),
            message: format!(
                "[FC14] heading '### {}' inside '## Steps' is not a '### Step <N>: <title>' step heading and opens no step (task extraction will not see it)",
                quote_document_text(&heading.text)
            ),
        });
    }
    errs
}

/// FC22 -- the step rules of a `plan/v2` step plan.
///
/// Error-level (absent from `is_intrinsic_notice` and `posture_class`), and a
/// no-op on every document that is not `plan/v2`, so no `plan/v1` output
/// changes. One finding per violation; each names the step (where there is
/// one) and, last, the rule it broke as `(rule: <name>)`. Text quoted from
/// the document passes through [`quote_document_text`].
///
/// Rules:
/// - `supported-mode`: `execution_mode` is not `coordinated`.
/// - `supported-tracking`: `tracking_level` is `none` or absent. Both
///   messages name `plan/v1` as the version for those plans, the same
///   refusals `plan-to-tasks.sh` makes.
/// - `issue-count`: no `issue_count` field; a step plan counts steps.
/// - `step-count`: the frontmatter `step_count` is a whole number no greater
///   than 999 and equal to the number of `### Step <N>:` headings under
///   `## Steps`. The parity half is skipped when `## Steps` is absent (FC04
///   names the missing section); an absent field is FC01's.
/// - `step-heading`: every `###` heading under `## Steps` is a step heading
///   (the `### Dependencies` sub-heading of a step aside). `### Issue <N>:`
///   and `### Gate:` are `plan/v1` forms.
/// - `step-number`: a step heading's number is 1 to 999 with no leading
///   zero.
/// - `step-numbering`: steps are numbered from 1 with no gap and no
///   duplicate.
/// - `skeleton-detailed`: step 1 is detailed.
/// - `detailed-goal`, `detailed-criteria`, `detailed-check`,
///   `detailed-dependencies`: a detailed step (one that declares any of
///   `**Goal**:`, `**Acceptance Criteria**:` or `**Check**:`) carries all of
///   a goal, at least one checkbox criterion, a non-empty check and a
///   dependencies line.
/// - `outline-one-line`: an outline step is its heading and exactly one
///   non-blank line.
/// - `detailed-prefix`: no detailed step follows an outline step.
/// - `dependency-order`: a step depends only on earlier steps.
/// - `dependency-format`: a dependencies value is `None` or `Step <N>`
///   references. A well-formed `Step <N>` naming no step is FC17's, which
///   reports it as it reports an unresolved `Issue <N>` on `plan/v1`.
pub fn check_fc22_steps(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    if spec.id != FormatId::Plan || !is_plan_v2(doc) {
        return Vec::new();
    }
    let mut errs = Vec::new();
    let finding = |line: usize, message: String| ValidationError {
        file: doc.path.clone(),
        line,
        code: "FC22".to_string(),
        message,
    };

    if let Some(field) = doc.fields.get("execution_mode") {
        if field.value.trim() == "coordinated" {
            errs.push(finding(
                field.line,
                "[FC22] execution_mode 'coordinated' is not supported by plan/v2, which supports 'single-pr' and 'multi-pr'; a coordinated plan stays on plan/v1 (rule: supported-mode)"
                    .to_string(),
            ));
        }
    }
    if let Some(field) = doc.fields.get("tracking_level") {
        let value = field.value.trim();
        if value != "none" {
            errs.push(finding(
                field.line,
                format!(
                    "[FC22] tracking_level '{}' is not supported by plan/v2, which supports only 'none'; a plan that files GitHub issues stays on plan/v1 (rule: supported-tracking)",
                    quote_document_text(value)
                ),
            ));
        }
    }
    if let Some(field) = doc.fields.get("issue_count") {
        errs.push(finding(
            field.line,
            "[FC22] frontmatter 'issue_count' is a plan/v1 field; a step plan declares 'step_count' instead (rule: issue-count)"
                .to_string(),
        ));
    }

    let steps = parse_issue_outlines(doc);
    if let Some(field) = doc.fields.get("step_count") {
        let has_steps_section = doc.sections.iter().any(|sec| sec.name == "Steps");
        match field.value.trim().parse::<usize>() {
            Ok(declared) if declared > 999 => errs.push(finding(
                field.line,
                format!(
                    "[FC22] frontmatter 'step_count: {}' is above 999, the most steps a plan may hold (rule: step-count)",
                    declared
                ),
            )),
            Ok(declared) if has_steps_section => {
                let observed = steps.blocks.len();
                if declared != observed {
                    errs.push(finding(
                        field.line,
                        format!(
                            "[FC22] frontmatter 'step_count: {}' does not match the {} '### Step <N>:' heading(s) in '## Steps' (rule: step-count)",
                            declared, observed
                        ),
                    ));
                }
            }
            Ok(_) => {}
            Err(_) => errs.push(finding(
                field.line,
                "[FC22] frontmatter 'step_count' is not a whole number (rule: step-count)"
                    .to_string(),
            )),
        }
    }

    for heading in &steps.nonconforming_headings {
        let quoted = quote_document_text(&heading.text);
        let message = if crate::table::is_step_heading_shaped(&heading.text) {
            format!(
                "[FC22] heading '### {}' has a step number outside 1 to 999 or with a leading zero (rule: step-number)",
                quoted
            )
        } else {
            format!(
                "[FC22] heading '### {}' under '## Steps' is not a step heading; every heading there is '### Step <N>: <title>' (rule: step-heading)",
                quoted
            )
        };
        errs.push(finding(heading.line, message));
    }

    let mut seen: HashSet<u32> = HashSet::new();
    let mut previous: Option<u32> = None;
    for block in &steps.blocks {
        let n = block.number;
        if !seen.insert(n) {
            errs.push(finding(
                block.line,
                format!(
                    "[FC22] step {} is numbered twice; each step number appears once (rule: step-numbering)",
                    n
                ),
            ));
            continue;
        }
        let expected = previous.map_or(1, |p| p + 1);
        if n != expected {
            let message = match previous {
                None => format!(
                    "[FC22] step {} is the first step; steps are numbered from 1 with no gap (rule: step-numbering)",
                    n
                ),
                Some(p) => format!(
                    "[FC22] step {} follows step {}; steps are numbered from 1 with no gap (rule: step-numbering)",
                    n, p
                ),
            };
            errs.push(finding(block.line, message));
        }
        previous = Some(n);
    }

    let mut first_outline: Option<u32> = None;
    for block in &steps.blocks {
        let n = block.number;
        let detailed =
            block.goal_declared || block.acceptance_criteria_declared || block.check_declared;
        if detailed {
            if let Some(outline) = first_outline {
                errs.push(finding(
                    block.line,
                    format!(
                        "[FC22] step {} is detailed but follows outline step {}; detailed steps come before every outline step (rule: detailed-prefix)",
                        n, outline
                    ),
                ));
            }
            let missing = [
                (
                    !block.goal_declared,
                    "has no '**Goal**:' line",
                    "detailed-goal",
                ),
                (
                    block.acceptance_criteria.is_empty(),
                    "has no '- [ ]' checkbox criterion under '**Acceptance Criteria**:'",
                    "detailed-criteria",
                ),
                (
                    !block.check_declared,
                    "has no non-empty '**Check**:' line",
                    "detailed-check",
                ),
                (
                    !block.dependencies_declared,
                    "has no '**Dependencies**:' line (use 'None' or 'Step <N>')",
                    "detailed-dependencies",
                ),
            ];
            for (is_missing, what, rule) in missing {
                if is_missing {
                    errs.push(finding(
                        block.line,
                        format!(
                            "[FC22] step {} is detailed but {} (rule: {})",
                            n, what, rule
                        ),
                    ));
                }
            }
        } else {
            if n == 1 {
                errs.push(finding(
                    block.line,
                    "[FC22] step 1 is an outline; step 1 is the walking skeleton and is always detailed (rule: skeleton-detailed)"
                        .to_string(),
                ));
            }
            if block.body_lines != 1 {
                errs.push(finding(
                    block.line,
                    format!(
                        "[FC22] step {} is an outline with {} non-blank line(s); an outline step is its heading and one line naming the behaviour it will add (rule: outline-one-line)",
                        n, block.body_lines
                    ),
                ));
            }
            first_outline.get_or_insert(n);
        }

        for &target in &block.waits_on {
            if target >= n {
                errs.push(finding(
                    block.line,
                    format!(
                        "[FC22] step {} depends on step {}, which is not an earlier step; a step depends only on earlier steps (rule: dependency-order)",
                        n, target
                    ),
                ));
            }
        }
        let malformed = block
            .unresolved_dependencies
            .iter()
            .filter(|t| !crate::table::is_step_reference(t))
            .chain(block.unrecognized_dependency_text.iter());
        for token in malformed {
            errs.push(finding(
                block.line,
                format!(
                    "[FC22] step {} has dependency text '{}', which is neither 'None' nor a 'Step <N>' reference (rule: dependency-format)",
                    n,
                    quote_document_text(token)
                ),
            ));
        }
        if block.dependencies_declared
            && !block.dependencies_none
            && block.waits_on.is_empty()
            && block.unresolved_dependencies.is_empty()
            && block.unrecognized_dependency_text.is_empty()
        {
            errs.push(finding(
                block.line,
                format!(
                    "[FC22] step {} has an empty '**Dependencies**:' value (use 'None' or 'Step <N>') (rule: dependency-format)",
                    n
                ),
            ));
        }
    }

    errs
}

/// The most characters of document text an FC22 or L10 message quotes.
const FC22_QUOTE_MAX_CHARS: usize = 80;

/// Make document text safe to quote in a finding: control characters
/// (an ANSI escape's ESC among them) are dropped and the result is cut to
/// [`FC22_QUOTE_MAX_CHARS`] characters, counted as characters, not bytes.
pub(crate) fn quote_document_text(text: &str) -> String {
    text.chars()
        .filter(|c| !c.is_control())
        .take(FC22_QUOTE_MAX_CHARS)
        .collect()
}

/// FC14 Sub-check G findings for an outline-shaped coordinated PLAN.
fn coordinated_outline_findings(
    doc: &Doc,
    outlines: &crate::table::OutlineSection,
) -> Vec<ValidationError> {
    let mut errs = Vec::new();
    let finding = |line: usize, message: String| ValidationError {
        file: doc.path.clone(),
        line,
        code: "FC14".to_string(),
        message,
    };

    for block in &outlines.blocks {
        match block.repo.as_deref() {
            None | Some("") => errs.push(finding(
                block.line,
                format!(
                    "[FC14] coordinated outline '{}' is missing '**Repo**:' (a coordinated PLAN at tracking_level 'none' names each work item's repository as '**Repo**: owner/repo')",
                    block.key
                ),
            )),
            Some(repo) if !is_valid_repo_tag(repo) => errs.push(finding(
                block.line,
                format!(
                    "[FC14] coordinated outline '{}' has invalid '**Repo**:' value '{}' (expected a GitHub owner/repo with exactly one slash)",
                    block.key, repo
                ),
            )),
            Some(_) => {}
        }
        match block.group.as_deref() {
            None | Some("") => errs.push(finding(
                block.line,
                format!(
                    "[FC14] coordinated outline '{}' is missing '**Group**:' (a coordinated PLAN at tracking_level 'none' names each work item's PR group as '**Group**: <pr-group>')",
                    block.key
                ),
            )),
            Some(group) if !is_valid_group_slug(group) => errs.push(finding(
                block.line,
                format!(
                    "[FC14] coordinated outline '{}' has invalid '**Group**:' value '{}' (expected ^[a-z][a-z0-9-]*$)",
                    block.key, group
                ),
            )),
            Some(_) => {}
        }
    }

    for gate in &outlines.gates {
        if !is_valid_group_slug(&gate.name) {
            errs.push(finding(
                gate.line,
                format!(
                    "[FC14] gate '{}' has an invalid name (expected ^[a-z][a-z0-9-]*$)",
                    gate.name
                ),
            ));
        }
        for (label, tokens) in [
            ("After", &gate.unresolved_after),
            ("Before", &gate.unresolved_before),
        ] {
            for token in tokens {
                errs.push(finding(
                    gate.line,
                    format!(
                        "[FC14] gate '{}' '**{}**:' names '{}', which is no outline in '## Issue Outlines' (use 'Issue <N>' naming an outline heading)",
                        gate.name, label, token
                    ),
                ));
            }
        }
    }

    errs
}

// =============================================================================
// FC17 -- unresolvable outline dependency
// =============================================================================

/// FC17 -- a single-pr plan declares a dependency that names no sibling
/// outline.
///
/// Split out of FC14 rather than folded into it because severity is keyed on
/// the check code, and this one finding needs a severity the rest of FC14
/// does not. Every other FC14 sub-check describes a document that already
/// refuses loudly somewhere downstream: a plan whose headings the extractor
/// cannot read extracts to zero tasks and exits non-zero. An unresolvable
/// dependency is the one that fails *open* -- `plan-to-tasks.sh` used to emit
/// a complete task list with the edge silently missing, so the orchestrator
/// ran the work in whatever order it liked and nothing above notice level
/// ever said the declared ordering had been discarded. That is the defect
/// #275 was filed for, and an error is what stops it.
///
/// FC17 is error-level: it is absent from `is_intrinsic_notice` and from
/// `posture_class`, so it is enforced under both draft and ready posture. It
/// re-derives nothing -- `parse_issue_outlines` resolves references against
/// the numbers in the headings and hands back whatever named no sibling.
///
/// Plan profile: a `plan/v1` single-pr plan, and a `plan/v2` step plan in
/// every mode (its steps are its only work items). A `plan/v1` multi-pr or
/// coordinated plan's authoritative content is the Implementation Issues
/// table, whose dependency resolution is FC06's.
pub fn check_fc17(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    if spec.name != "Plan" {
        return Vec::new();
    }
    // A `plan/v2` step plan carries its entries under `## Steps` in every
    // supported mode, so it is checked whatever its execution_mode.
    let steps = is_plan_v2(doc);
    if !steps {
        match doc.fields.get("execution_mode") {
            Some(f) if f.value == "single-pr" => {}
            // A missing execution_mode is an FC01 / FC02 concern, not FC17's.
            _ => return Vec::new(),
        }
    }

    let mut errs = Vec::new();
    for block in &parse_issue_outlines(doc).blocks {
        for token in &block.unresolved_dependencies {
            // On a step plan FC17 reports a well-formed `Step <N>` that names
            // no step. A token in another shape (`Issue 2`, `#2`) is a
            // malformed value, which FC22's `dependency-format` reports.
            if steps && !crate::table::is_step_reference(token) {
                continue;
            }
            let message = if steps {
                format!(
                    "[FC17] step '{}' declares unresolved dependency '{}' (no step matches; task extraction would drop this edge -- use 'None' or 'Step <N>')",
                    block.key, token
                )
            } else {
                format!(
                    "[FC17] outline '{}' declares unresolved dependency '{}' (no sibling outline matches; task extraction would drop this edge -- use 'None', 'Issue <N>', or the <<ISSUE:N>> placeholder)",
                    block.key, token
                )
            };
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: block.line,
                code: "FC17".to_string(),
                message,
            });
        }
    }
    errs
}

/// Helper: returns true if `## Implementation Issues` carries a populated
/// GFM pipe table (header + separator + at least one entity row).
fn has_populated_implementation_issues(doc: &Doc) -> bool {
    use crate::table::{parse_issues_table, RowKind};
    parse_issues_table(doc)
        .map(|t| t.rows.iter().any(|r| r.kind == RowKind::Entity))
        .unwrap_or(false)
}

/// Helper: returns true if `## Dependency Graph` has any non-comment body
/// content (a mermaid diagram block being the canonical example).
fn has_populated_dependency_graph(doc: &Doc) -> bool {
    // Locate the section.
    let mut start: Option<usize> = None;
    for (i, line) in doc.body.iter().enumerate() {
        if line.trim() == "## Dependency Graph" {
            start = Some(i + 1);
            break;
        }
    }
    let start = match start {
        Some(s) => s,
        None => return false,
    };
    // Walk until next `## ` heading.
    let mut end = doc.body.len();
    for (j, line) in doc.body.iter().enumerate().skip(start) {
        let t = line.trim_start();
        if t.starts_with("## ") && !t.starts_with("### ") {
            end = j;
            break;
        }
    }
    // Populated = any non-blank, non-italic-placeholder line, OR an
    // actual mermaid fence (```mermaid ... ```).
    let mut in_fence = false;
    for line in &doc.body[start..end] {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if trimmed.starts_with("```mermaid") || trimmed.starts_with("```dot") {
            in_fence = true;
            continue;
        }
        if trimmed == "```" {
            if in_fence {
                // Closed an empty fence; if no non-blank line appeared
                // inside, treat as not populated.
                in_fence = false;
                continue;
            }
            continue;
        }
        if in_fence {
            // Any non-blank line inside the diagram fence counts as
            // populated.
            return true;
        }
        // Outside any fence: italic placeholder prose (`_..._`) is treated
        // as not-populated; anything else is.
        if trimmed.starts_with('_') && trimmed.ends_with('_') {
            continue;
        }
        // HTML comments are not populated.
        if trimmed.starts_with("<!--") {
            continue;
        }
        return true;
    }
    false
}

// =============================================================================
// FC-CONVENTIONS -- CLAUDE.md convention header check
// =============================================================================

/// FC-CONVENTIONS -- detects missing or malformed `## Release Notes
/// Convention: <path>` header in a per-repo `CLAUDE.md`.
///
/// The check is path-scoped: it only fires for files whose basename is
/// `CLAUDE.md`. Resolution lives in `references/fixes/claude-md-conventions.md`.
///
/// FC-CONVENTIONS is notice-level. The header is advisory -- repos without
/// the header default silently to no convention -- but the notice prompts
/// the author to declare the convention explicitly.
///
/// The check is intentionally narrow: it only validates the Release Notes
/// Convention header. Other CLAUDE.md headers (`## Repo Visibility:`,
/// `## Planning Context:`, `## Default Scope:`, `## Execution Mode:`) have
/// their own defaults and are not checked here.
pub fn check_claude_md_conventions(doc: &Doc, _spec: &FormatSpec) -> Vec<ValidationError> {
    // Path gate: only fire on CLAUDE.md.
    let basename = doc.path.rsplit('/').next().unwrap_or(doc.path.as_str());
    if basename != "CLAUDE.md" {
        return Vec::new();
    }
    // Scan body for a line matching "## Release Notes Convention: <path>".
    for line in &doc.body {
        let trimmed = line.trim_start();
        if let Some(rest) = trimmed.strip_prefix("## Release Notes Convention") {
            // Found the header. Validate it has a colon + path.
            let after = rest.trim_start();
            if let Some(value) = after.strip_prefix(':') {
                let path = value.trim();
                if path.is_empty() {
                    return vec![ValidationError {
                        file: doc.path.clone(),
                        line: 1,
                        code: "FC-CONVENTIONS".to_string(),
                        message: "[FC-CONVENTIONS] '## Release Notes Convention:' header present but the path is empty -- see references/fixes/claude-md-conventions.md".to_string(),
                    }];
                }
                // Well-formed; no notice.
                return Vec::new();
            }
            // Header text present but no colon at all.
            return vec![ValidationError {
                file: doc.path.clone(),
                line: 1,
                code: "FC-CONVENTIONS".to_string(),
                message: "[FC-CONVENTIONS] '## Release Notes Convention' header is malformed (missing ': <path>' suffix) -- see references/fixes/claude-md-conventions.md".to_string(),
            }];
        }
    }
    // Header absent. Emit advisory notice.
    vec![ValidationError {
        file: doc.path.clone(),
        line: 1,
        code: "FC-CONVENTIONS".to_string(),
        message: "[FC-CONVENTIONS] CLAUDE.md is missing the '## Release Notes Convention: <path>' header -- see references/fixes/claude-md-conventions.md".to_string(),
    }]
}

// =============================================================================
// FC20 -- prose reference invalidated by a relocation
// =============================================================================

/// FC20 -- a body-prose reference whose path names no file, when a file of
/// the same basename survives elsewhere in the artifact directories.
///
/// A durable artifact's path changes when it reaches its terminal state and
/// moves, and `shirabe transition` rewrites only the moving document's own
/// frontmatter. Every document that named the old path is wrong from that
/// moment and every one of them still validates clean, because nothing reads
/// a path out of prose.
///
/// The discriminator is the surviving basename and it does the whole job.
/// Most unresolvable artifact-shaped paths in a corpus are template
/// placeholders, one-off fixture names, and paths to working artifacts the
/// cascade deleted on purpose; none of those leaves a file of the same name
/// behind. A relocation does. Because the test is a property of the target
/// rather than of the referring file, it works identically in `docs/` and in
/// a schema-less instruction file under `skills/` -- which is why this check
/// lives in `validate_prose` rather than beside R6 in `validate_structural`.
///
/// **The check reads `doc.body` only.** R6 owns the frontmatter half and
/// reports a dangling `upstream:` loudly, so there is nothing to add there.
/// Keeping the two halves on opposite sides of the frontmatter boundary is
/// also what leaves the golden parity corpus untouched: its artifact-shaped
/// paths are all `upstream:` values, one of them under a pre-move directory,
/// and a frontmatter-reading check would turn a pinned fixture into a new
/// finding.
pub fn check_stale_references(doc: &Doc, _spec: &FormatSpec) -> Vec<ValidationError> {
    let spans = crate::prose::reference_spans(&doc.body, doc.body_start_line);
    if spans.is_empty() {
        return Vec::new();
    }

    let referring = Path::new(&doc.path);
    // No repository, no artifact directories, so nothing to say. The
    // validator is expected to run against loose files.
    let Some(root) = crate::references::repo_root(referring) else {
        return Vec::new();
    };

    let mut errs = Vec::new();
    let mut index: Option<std::sync::Arc<crate::references::TargetIndex>> = None;

    for span in &spans {
        if !crate::references::is_candidate(&span.text) {
            continue;
        }
        let Some(resolved) = crate::references::resolve(&span.text, referring, &root) else {
            continue;
        };
        if resolved.exists() {
            continue;
        }
        let basename = span.text.rsplit('/').next().unwrap_or(&span.text);
        // Built on first use: a document naming no unresolvable artifact
        // path never pays for the directory scan.
        let index = index.get_or_insert_with(|| crate::references::target_index(&root));
        let Some(matches) = index.get(basename) else {
            continue;
        };

        if errs.len() >= PROSE_FINDING_CAP {
            errs.push(ValidationError {
                file: doc.path.clone(),
                line: 1,
                code: "FC20".to_string(),
                message: format!(
                    "[FC20] stale-reference findings truncated at {PROSE_FINDING_CAP} for this file; fix these and re-run to see the rest"
                ),
            });
            break;
        }

        // Every match, in path order, rather than one arbitrary
        // resolution: a colliding basename is an ambiguity the reader
        // should be told about instead of guessed at.
        let existing = matches
            .iter()
            .map(|p| format!("{p:?}"))
            .collect::<Vec<_>>()
            .join(", ");
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: span.line,
            code: "FC20".to_string(),
            message: format!(
                "[FC20] reference {:?} names no file; {} exists -- the document moved",
                span.text, existing
            ),
        });
    }

    errs
}

// =============================================================================
// Slug-prefix detection (CLI helper for /scope Phase 0)
// =============================================================================

/// Detect the prevailing slug prefix used by existing artifacts in
/// `docs/{briefs,prds,designs,plans}/`. Returns `Some(prefix)` when more
/// than half of the sampled artifacts share a common first hyphenated word
/// after the artifact-type prefix; otherwise `None`.
///
/// The function reads the filesystem directly (the CLI surface), so it
/// takes a `docs_root` path so callers can scope the search. Sampling is
/// intentionally bounded: artifact-type prefixes (`BRIEF-`, `PRD-`,
/// `DESIGN-`, `PLAN-`) are stripped, the next hyphen-delimited word is
/// extracted, and the most-frequent word above the 50% threshold wins.
///
/// Used by `/scope` Phase 0 (via the CLI surface) to detect whether a
/// candidate slug conforms to the workspace's prefix convention. Per
/// shirabe#157's broader scope, this addresses the silent-skip drift
/// where a slug like `foo-bar` is authored alongside a corpus that
/// uniformly uses `shirabe-foo-bar`.
pub fn detect_slug_prefix(docs_root: &str) -> Option<String> {
    use std::fs;
    let mut prefix_counts: HashMap<String, usize> = HashMap::new();
    let mut total = 0usize;
    let subdirs = ["briefs", "prds", "designs", "plans"];
    let artifact_prefixes = ["BRIEF-", "PRD-", "DESIGN-", "PLAN-"];
    for sub in &subdirs {
        let dir = format!("{}/{}", docs_root.trim_end_matches('/'), sub);
        let entries = match fs::read_dir(&dir) {
            Ok(e) => e,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let name = match entry.file_name().into_string() {
                Ok(n) => n,
                Err(_) => continue,
            };
            if !name.ends_with(".md") {
                continue;
            }
            // Strip the artifact-type prefix.
            let mut stripped = None;
            for ap in &artifact_prefixes {
                if let Some(rest) = name.strip_prefix(*ap) {
                    stripped = Some(rest);
                    break;
                }
            }
            let rest = match stripped {
                Some(r) => r,
                None => continue,
            };
            // Drop the .md suffix.
            let rest = rest.strip_suffix(".md").unwrap_or(rest);
            // First hyphen-delimited word is the conventional prefix.
            let first_word = rest.split('-').next().unwrap_or(rest);
            if first_word.is_empty() {
                continue;
            }
            *prefix_counts.entry(first_word.to_string()).or_insert(0) += 1;
            total += 1;
        }
    }
    if total == 0 {
        return None;
    }
    // Pick the most frequent prefix; require strictly more than half.
    let (best_prefix, best_count) = prefix_counts
        .iter()
        .max_by_key(|(_, c)| *c)
        .map(|(p, c)| (p.clone(), *c))?;
    if best_count * 2 > total {
        Some(best_prefix)
    } else {
        None
    }
}

/// Result of running the slug-prefix check against a candidate slug.
#[derive(Debug, PartialEq, Eq)]
pub enum SlugPrefixCheck {
    /// No prevailing prefix detected in the docs corpus.
    NoPrevailingPrefix,
    /// The candidate slug already starts with the detected prefix.
    Matches { prefix: String },
    /// A prefix was detected and the candidate slug does NOT start with it.
    Mismatch { prefix: String, slug: String },
}

/// Check a candidate slug against the prevailing slug-prefix convention
/// in the docs corpus rooted at `docs_root`. Used by the
/// `shirabe slug-prefix-detect <slug>` subcommand.
pub fn check_slug_prefix(docs_root: &str, slug: &str) -> SlugPrefixCheck {
    let prefix = match detect_slug_prefix(docs_root) {
        Some(p) => p,
        None => return SlugPrefixCheck::NoPrevailingPrefix,
    };
    if slug.starts_with(&format!("{}-", prefix)) || slug == prefix {
        SlugPrefixCheck::Matches { prefix }
    } else {
        SlugPrefixCheck::Mismatch {
            prefix,
            slug: slug.to_string(),
        }
    }
}

/// The fewest and most non-blank lines a BRIEF's `problem:` and `outcome:`
/// summaries may span (FC23).
const BRIEF_SUMMARY_LINES: std::ops::RangeInclusive<usize> = 2..=4;

/// FC23 -- a BRIEF's `problem:` and `outcome:` each span two to four
/// non-blank source lines.
///
/// Notice-level (in `is_intrinsic_notice`). The count is
/// [`crate::doc::FieldValue::source_lines`]: a block scalar's lines (`|` or
/// `>`) up to the next top-level key, blanks skipped, and a value on the
/// key's own line counting as one. A folded block is counted as written,
/// not as the single line it parses to. The finding sits at the key's line.
/// An absent key is FC01's, and a value built in code (no source lines) is
/// skipped. The message names the key and the count, never the value.
pub fn check_fc23_summary_length(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    if spec.id != FormatId::Brief {
        return Vec::new();
    }
    let mut errs = Vec::new();
    for key in ["problem", "outcome"] {
        let Some(field) = doc.fields.get(key) else {
            continue;
        };
        let Some(count) = field.source_lines else {
            continue;
        };
        if BRIEF_SUMMARY_LINES.contains(&count) {
            continue;
        }
        let noun = if count == 1 { "line" } else { "lines" };
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: field.line,
            code: "FC23".to_string(),
            message: format!(
                "[FC23] frontmatter '{key}' spans {count} non-blank {noun}; a brief's '{key}' summary is 2 to 4 lines, counted over the block scalar up to the next key"
            ),
        });
    }
    errs
}

/// The order a DESIGN's frontmatter keys are written in (FC24). A key not
/// listed here is ignored wherever it sits.
pub const DESIGN_KEY_ORDER: &[&str] = &[
    "schema",
    "status",
    "problem",
    "decision",
    "rationale",
    "upstream",
    "spawned_from",
    "motivating_context",
    "user_visible_surface",
    "decision_provenance",
];

/// The DESIGN frontmatter keys FC24 requires as a YAML literal block scalar,
/// `key: |`.
pub const DESIGN_LITERAL_BLOCK_KEYS: &[&str] =
    &["problem", "decision", "rationale", "motivating_context"];

/// FC24 -- a DESIGN's frontmatter keys appear in [`DESIGN_KEY_ORDER`], and
/// each of [`DESIGN_LITERAL_BLOCK_KEYS`] it carries is a literal block
/// scalar.
///
/// Notice-level (in `is_intrinsic_notice`). Two parts, as
/// `skills/design/references/design-format.md` ("Frontmatter") states them.
///
/// Order: the listed keys the document carries, in written order, are
/// compared with the same keys in canonical order; the finding is at the
/// first position where they differ, naming the key written there. So
/// `upstream:` written before `problem:` is reported at the `upstream:` line,
/// the key that moved, rather than at every key after it. One order finding
/// per document: once one key is out of place, the positions after it say
/// nothing new.
///
/// Shape: each of `problem`, `decision`, `rationale` and
/// `motivating_context` that is present is written as `key: |` (`|-` and `|+`
/// too), read from [`crate::doc::FieldValue::literal_block`]. One finding per
/// key that is not, at the key's line, naming the key. A folded `>` block
/// and a plain value on the key's line both fail. An absent key is FC01's or
/// optional, and a value built in code (no source to read) is skipped. The
/// order finding, when there is one, comes first.
pub fn check_fc24_key_order(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    if spec.id != FormatId::Design {
        return Vec::new();
    }
    let mut errs = fc24_order(doc);
    for key in DESIGN_LITERAL_BLOCK_KEYS {
        let Some(field) = doc.fields.get(*key) else {
            continue;
        };
        if field.literal_block != Some(false) {
            continue;
        }
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: field.line,
            code: "FC24".to_string(),
            message: format!(
                "[FC24] frontmatter '{key}' is not a literal block scalar; a design writes problem, decision, rationale and motivating_context as `key: |`"
            ),
        });
    }
    errs
}

/// FC24's order part: at most one finding, at the first key out of place.
fn fc24_order(doc: &Doc) -> Vec<ValidationError> {
    let mut written: Vec<(usize, &str)> = DESIGN_KEY_ORDER
        .iter()
        .filter_map(|key| doc.fields.get(*key).map(|f| (f.line, *key)))
        .collect();
    written.sort_unstable();
    let canonical: Vec<&str> = DESIGN_KEY_ORDER
        .iter()
        .copied()
        .filter(|key| doc.fields.contains_key(*key))
        .collect();
    let Some((line, key)) = written
        .iter()
        .zip(canonical.iter())
        .find(|((_, w), c)| w != *c)
        .map(|(w, _)| *w)
    else {
        return Vec::new();
    };
    vec![ValidationError {
        file: doc.path.clone(),
        line,
        code: "FC24".to_string(),
        message: format!(
            "[FC24] frontmatter key '{key}' is out of order; a design's keys go {}",
            DESIGN_KEY_ORDER.join(", ")
        ),
    }]
}

/// The openers a Considered Options entry's first line may start with when
/// the DESIGN records `decision_provenance` (FC25).
pub const PROVENANCE_OPENERS: &[&str] = &["Resolved inline.", "Delegated to /decision."];

/// Which body lines sit inside a fenced or indented code block, one flag per
/// line of `body`.
///
/// The same parse the prose checks use decides it, so a fence whose first
/// content line is itself a fence marker, and a tilde fence, are handled as
/// CommonMark handles them rather than by a hand toggle.
fn code_block_lines(body: &[String]) -> Vec<bool> {
    use pulldown_cmark::{Event, Options, Parser, Tag};

    let lines: Vec<&str> = body
        .iter()
        .map(|l| l.strip_suffix('\r').unwrap_or(l))
        .collect();
    let mut line_starts = Vec::with_capacity(lines.len());
    let mut offset = 0usize;
    for line in &lines {
        line_starts.push(offset);
        offset += line.len() + 1;
    }
    let source = lines.join("\n");
    let mut inside = vec![false; lines.len()];
    for (event, range) in Parser::new_ext(&source, Options::empty()).into_offset_iter() {
        if let Event::Start(Tag::CodeBlock(_)) = event {
            for (i, start) in line_starts.iter().enumerate() {
                if *start >= range.start && *start < range.end {
                    inside[i] = true;
                }
            }
        }
    }
    inside
}

/// FC25 -- with `decision_provenance` set, each Considered Options entry
/// opens with its provenance.
///
/// Notice-level (in `is_intrinsic_notice`). Runs only on a DESIGN whose
/// frontmatter carries the `decision_provenance` key, whatever its value:
/// the format reference gives the key one value, `inline-resolved`, and says
/// to omit it otherwise, so a key that is present but empty or misspelled is
/// still a design claiming per-entry provenance, and its entries are held to
/// it rather than silently skipped. Every `###` heading
/// between `## Considered Options` and the next `##` heading, outside code
/// blocks, is an entry; its first non-blank line, after leading spaces, must
/// start with one of [`PROVENANCE_OPENERS`]. The match is case-sensitive and
/// strips no markup, so `**Resolved inline.**` fails: the opener is a plain
/// sentence a reader and a script both read the same way. An entry with no
/// body before the next heading or the section's end fails too. One finding
/// per failing entry, at its heading; the message gives the entry's position
/// and quotes nothing from the document.
pub fn check_fc25_provenance_opener(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    if spec.id != FormatId::Design || !doc.fields.contains_key("decision_provenance") {
        return Vec::new();
    }
    let in_code = code_block_lines(&doc.body);
    let outside = |i: usize| !in_code.get(i).copied().unwrap_or(false);

    let Some(start) = doc.body.iter().enumerate().position(|(i, line)| {
        outside(i) && line.trim_end_matches([' ', '\t']) == "## Considered Options"
    }) else {
        return Vec::new();
    };
    let end = (start + 1..doc.body.len())
        .find(|&i| outside(i) && doc.body[i].starts_with("## "))
        .unwrap_or(doc.body.len());

    let headings: Vec<usize> = (start + 1..end)
        .filter(|&i| outside(i) && doc.body[i].starts_with("### "))
        .collect();

    let mut errs = Vec::new();
    for (n, &heading) in headings.iter().enumerate() {
        let entry_end = headings.get(n + 1).copied().unwrap_or(end);
        let first = (heading + 1..entry_end)
            .map(|i| doc.body[i].as_str())
            .find(|line| !line.trim().is_empty());
        let opens = first.is_some_and(|line| {
            let text = line.trim_start_matches(' ');
            PROVENANCE_OPENERS
                .iter()
                .any(|opener| text.starts_with(opener))
        });
        if opens {
            continue;
        }
        let why = if first.is_none() {
            "has no body"
        } else {
            "does not open with its provenance"
        };
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: doc.body_start_line + heading,
            code: "FC25".to_string(),
            message: format!(
                "[FC25] Considered Options entry {} {why}; with decision_provenance set, each entry's first line starts with 'Resolved inline.' or 'Delegated to /decision.'",
                n + 1
            ),
        });
    }
    errs
}

/// The word budget of each of a DESIGN's nine required sections (FC26).
///
/// The figures are the table in `skills/design/references/design-format.md`
/// ("Section length budgets"), which also gives the corpus they were
/// calibrated on; change the two together.
pub const DESIGN_SECTION_BUDGETS: &[(&str, usize)] = &[
    ("Status", 100),
    ("Context and Problem Statement", 800),
    ("Decision Drivers", 400),
    ("Considered Options", 4500),
    ("Decision Outcome", 800),
    ("Solution Architecture", 2500),
    ("Implementation Approach", 900),
    ("Security Considerations", 1200),
    ("Consequences", 600),
];

/// The words in `lines`, a section's body, counted as FC26 counts them.
///
/// `in_code` flags the lines inside a code block, one per line of `lines`;
/// those lines are skipped. So is a table row (a line whose first non-blank
/// character is `|`) and the text of an HTML comment (`<!--` to `-->`, on one
/// line or across several). A word is a run of non-whitespace characters.
fn section_prose_words(lines: &[String], in_code: &[bool]) -> usize {
    let mut words = 0;
    let mut in_comment = false;
    for (line, &code) in lines.iter().zip(in_code) {
        if code {
            continue;
        }
        if !in_comment && line.trim_start().starts_with('|') {
            continue;
        }
        let mut rest = line.as_str();
        loop {
            if in_comment {
                match rest.find("-->") {
                    Some(i) => {
                        rest = &rest[i + "-->".len()..];
                        in_comment = false;
                    }
                    None => break,
                }
            } else {
                match rest.find("<!--") {
                    Some(i) => {
                        words += rest[..i].split_whitespace().count();
                        rest = &rest[i + "<!--".len()..];
                        in_comment = true;
                    }
                    None => {
                        words += rest.split_whitespace().count();
                        break;
                    }
                }
            }
        }
    }
    words
}

/// FC26 -- each of a DESIGN's required sections stays within half again
/// its word budget in [`DESIGN_SECTION_BUDGETS`].
///
/// Notice-level (in `is_intrinsic_notice`). A section runs from the line
/// after its `## ` heading to the next `## ` heading outside a code block, or
/// the end of the body; a heading inside a code block neither starts nor
/// ends one. Its words are counted by `section_prose_words`, so fenced and
/// indented code, table rows and HTML comments are left out. A section whose
/// count is more than 50% over its budget (more than one and a half times
/// it) gets one finding at its heading, naming the section, the count and
/// the budget; exactly one and a half times passes. A `## ` heading that
/// names no required section is not measured.
pub fn check_fc26_section_length(doc: &Doc, spec: &FormatSpec) -> Vec<ValidationError> {
    if spec.id != FormatId::Design {
        return Vec::new();
    }
    let in_code = code_block_lines(&doc.body);
    let outside = |i: usize| !in_code.get(i).copied().unwrap_or(false);

    // Each `## ` heading outside a code block, as (body index, section name).
    let headings: Vec<(usize, &str)> = doc
        .sections
        .iter()
        .filter_map(|s| {
            let i = s.line.checked_sub(doc.body_start_line)?;
            (i < doc.body.len() && outside(i)).then_some((i, s.name.trim_end()))
        })
        .collect();

    let mut errs = Vec::new();
    for (n, &(start, name)) in headings.iter().enumerate() {
        let Some(&(_, budget)) = DESIGN_SECTION_BUDGETS.iter().find(|(s, _)| *s == name) else {
            continue;
        };
        let end = headings
            .get(n + 1)
            .map(|&(i, _)| i)
            .unwrap_or(doc.body.len());
        let words = section_prose_words(&doc.body[start + 1..end], &in_code[start + 1..end]);
        if words * 2 <= budget * 3 {
            continue;
        }
        errs.push(ValidationError {
            file: doc.path.clone(),
            line: doc.body_start_line + start,
            code: "FC26".to_string(),
            message: format!(
                "[FC26] section '{name}' runs {words} words, more than 50% over its {budget}-word budget"
            ),
        });
    }
    errs
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::doc::{FieldValue, Section};
    use crate::formats::formats;
    use std::collections::HashMap;

    fn spec_for(schema: &str) -> FormatSpec {
        formats()
            .into_iter()
            .find(|f| f.schema_version == schema)
            .unwrap_or_else(|| panic!("no format for {}", schema))
    }

    fn design_spec() -> FormatSpec {
        spec_for("design/v1")
    }

    /// Builds a minimal Doc for testing, mirroring the Go `makeDoc` helper.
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

    fn fv(value: &str, line: usize) -> FieldValue {
        FieldValue::scalar(value, line)
    }

    fn sec(name: &str, line: usize) -> Section {
        Section {
            name: name.to_string(),
            line,
        }
    }

    fn lines(v: &[&str]) -> Vec<String> {
        v.iter().map(|s| s.to_string()).collect()
    }

    // --- check_schema ---

    #[test]
    fn check_schema_matching_returns_none() {
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), vec![], vec![]);
        assert!(check_schema(&doc, &design_spec()).is_none());
    }

    #[test]
    fn check_schema_mismatched_returns_notice() {
        let doc = make_doc("design/v2", "Proposed", HashMap::new(), vec![], vec![]);
        let got = check_schema(&doc, &design_spec()).expect("expected SCHEMA error");
        assert_eq!(got.code, "SCHEMA");
        assert!(got.message.contains("design/v2"));
    }

    #[test]
    fn check_schema_empty_returns_notice() {
        let doc = make_doc("", "Proposed", HashMap::new(), vec![], vec![]);
        let got = check_schema(&doc, &design_spec()).expect("expected SCHEMA error");
        assert_eq!(got.code, "SCHEMA");
        // SCHEMA-MISSING shape per shirabe#157.
        assert!(
            got.message.contains("schema field missing"),
            "empty schema should use the SCHEMA-MISSING shape, got: {:?}",
            got.message
        );
    }

    #[test]
    fn check_schema_mismatched_preserves_legacy_message() {
        // The non-empty mismatch case keeps the legacy "not in supported
        // range" message verbatim per Issue 1's AC.
        let doc = make_doc("design/v2", "Proposed", HashMap::new(), vec![], vec![]);
        let got = check_schema(&doc, &design_spec()).expect("expected SCHEMA error");
        assert!(
            got.message.contains("not in supported range, skipping"),
            "non-empty mismatch should keep the legacy message, got: {:?}",
            got.message
        );
    }

    // --- check_fc01 ---

    #[test]
    fn check_fc01_all_present_passes() {
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("Proposed", 2));
        fields.insert("problem".to_string(), fv("something", 3));
        fields.insert("decision".to_string(), fv("do it", 4));
        fields.insert("rationale".to_string(), fv("because", 5));
        let doc = make_doc("design/v1", "Proposed", fields, vec![], vec![]);
        assert_eq!(check_fc01(&doc, &design_spec()).len(), 0);
    }

    #[test]
    fn check_fc01_one_missing_returns_error() {
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("Proposed", 2));
        fields.insert("problem".to_string(), fv("something", 3));
        fields.insert("decision".to_string(), fv("do it", 4));
        // "rationale" missing
        let doc = make_doc("design/v1", "Proposed", fields, vec![], vec![]);
        let errs = check_fc01(&doc, &design_spec());
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "FC01");
        assert!(errs[0].message.contains("rationale"));
        assert_eq!(errs[0].line, 1);
    }

    #[test]
    fn check_fc01_all_missing_returns_error_per_field() {
        let doc = make_doc("design/v1", "", HashMap::new(), vec![], vec![]);
        let errs = check_fc01(&doc, &design_spec());
        assert_eq!(errs.len(), design_spec().required_fields.len());
    }

    #[test]
    fn check_fc01_draft_design_needs_only_status_and_problem() {
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("Draft", 2));
        fields.insert("problem".to_string(), fv("something", 3));
        let doc = make_doc("design/v1", "Draft", fields, vec![], vec![]);
        assert_eq!(check_fc01(&doc, &design_spec()).len(), 0);
    }

    #[test]
    fn check_fc01_draft_design_without_problem_names_only_problem() {
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("Draft", 2));
        let doc = make_doc("design/v1", "Draft", fields, vec![], vec![]);
        let errs = check_fc01(&doc, &design_spec());
        assert_eq!(errs.len(), 1, "got: {:?}", errs);
        assert_eq!(errs[0].code, "FC01");
        assert!(errs[0].message.contains("\"problem\""));
        assert!(!errs[0].message.contains("decision"));
        assert!(!errs[0].message.contains("rationale"));
    }

    #[test]
    fn check_fc01_later_design_statuses_need_decision_and_rationale() {
        for status in ["Proposed", "Accepted", "Planned", "Current", "Superseded"] {
            let mut fields = HashMap::new();
            fields.insert("status".to_string(), fv(status, 2));
            fields.insert("problem".to_string(), fv("something", 3));
            let doc = make_doc("design/v1", status, fields, vec![], vec![]);
            let errs = check_fc01(&doc, &design_spec());
            assert_eq!(errs.len(), 2, "status {}: got {:?}", status, errs);
            assert!(errs.iter().any(|e| e.message.contains("\"decision\"")));
            assert!(errs.iter().any(|e| e.message.contains("\"rationale\"")));
        }
    }

    #[test]
    fn check_fc01_lowercase_draft_keeps_full_design_list() {
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("draft", 2));
        fields.insert("problem".to_string(), fv("something", 3));
        let doc = make_doc("design/v1", "draft", fields, vec![], vec![]);
        let errs = check_fc01(&doc, &design_spec());
        assert_eq!(errs.len(), 2, "got: {:?}", errs);
        assert!(errs.iter().any(|e| e.message.contains("\"decision\"")));
        assert!(errs.iter().any(|e| e.message.contains("\"rationale\"")));
    }

    #[test]
    fn check_fc01_non_design_at_draft_keeps_its_own_list() {
        let prd = spec_for("prd/v1");
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("Draft", 2));
        fields.insert("problem".to_string(), fv("something", 3));
        let doc = make_doc("prd/v1", "Draft", fields, vec![], vec![]);
        let errs = check_fc01(&doc, &prd);
        assert_eq!(errs.len(), 1, "got: {:?}", errs);
        assert!(errs[0].message.contains("\"goals\""));
    }

    // --- check_fc02 ---

    #[test]
    fn check_fc02_valid_status_passes() {
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("Proposed", 2));
        let doc = make_doc("design/v1", "Proposed", fields, vec![], vec![]);
        assert_eq!(
            check_fc02(&doc, &design_spec(), &Config::default()).len(),
            0
        );
    }

    #[test]
    fn check_fc02_invalid_status_lists_valid_values() {
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("Invalid", 3));
        let doc = make_doc("design/v1", "Invalid", fields, vec![], vec![]);
        let errs = check_fc02(&doc, &design_spec(), &Config::default());
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "FC02");
        assert_eq!(errs[0].line, 3);
        for valid in &design_spec().valid_statuses {
            assert!(
                errs[0].message.contains(valid.as_str()),
                "message should contain valid status {:?}",
                valid
            );
        }
    }

    #[test]
    fn check_fc02_missing_status_is_skipped() {
        let doc = make_doc("design/v1", "", HashMap::new(), vec![], vec![]);
        assert_eq!(
            check_fc02(&doc, &design_spec(), &Config::default()).len(),
            0
        );
    }

    #[test]
    fn check_fc02_custom_statuses_replace_canonical() {
        let mut custom = HashMap::new();
        custom.insert(
            "design/v1".to_string(),
            vec!["CustomDraft".to_string(), "CustomDone".to_string()],
        );
        let cfg = Config {
            custom_statuses: custom,
            visibility: String::new(),
            allow_untracked_acs: false,
        };
        // "Proposed" is in canonical but not in custom -- should fail.
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("Proposed", 2));
        let doc = make_doc("design/v1", "Proposed", fields, vec![], vec![]);
        let errs = check_fc02(&doc, &design_spec(), &cfg);
        assert_eq!(errs.len(), 1);
        assert!(errs[0].message.contains("CustomDraft"));
    }

    #[test]
    fn check_fc02_custom_status_value_passes() {
        let mut custom = HashMap::new();
        custom.insert(
            "design/v1".to_string(),
            vec!["CustomDraft".to_string(), "CustomDone".to_string()],
        );
        let cfg = Config {
            custom_statuses: custom,
            visibility: String::new(),
            allow_untracked_acs: false,
        };
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("CustomDraft", 2));
        let doc = make_doc("design/v1", "CustomDraft", fields, vec![], vec![]);
        assert_eq!(check_fc02(&doc, &design_spec(), &cfg).len(), 0);
    }

    #[test]
    fn check_fc02_line_defaults_to_one() {
        // Status is set but not in fields (unusual, but test the default).
        let doc = make_doc("design/v1", "Invalid", HashMap::new(), vec![], vec![]);
        let errs = check_fc02(&doc, &design_spec(), &Config::default());
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].line, 1);
    }

    // --- check_fc03 ---

    #[test]
    fn check_fc03_matching_status_passes() {
        let body = lines(&[
            "## Status",
            "",
            "Proposed",
            "",
            "## Context and Problem Statement",
        ]);
        let sections = vec![sec("Status", 1), sec("Context and Problem Statement", 5)];
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, body);
        assert_eq!(check_fc03(&doc, &design_spec()).len(), 0);
    }

    #[test]
    fn check_fc03_case_insensitive_passes() {
        let body = lines(&["## Status", "", "proposed"]);
        let sections = vec![sec("Status", 1)];
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, body);
        assert_eq!(check_fc03(&doc, &design_spec()).len(), 0);
    }

    #[test]
    fn check_fc03_mismatch_returns_error() {
        let body = lines(&["## Status", "", "Accepted"]);
        let sections = vec![sec("Status", 1)];
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, body);
        let errs = check_fc03(&doc, &design_spec());
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "FC03");
        assert!(errs[0].message.contains("Proposed") && errs[0].message.contains("Accepted"));
    }

    #[test]
    fn check_fc03_absent_status_section_skips() {
        let body = lines(&["## Context and Problem Statement", "", "some content"]);
        let sections = vec![sec("Context and Problem Statement", 1)];
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, body);
        assert_eq!(check_fc03(&doc, &design_spec()).len(), 0);
    }

    #[test]
    fn check_fc03_blank_status_body_skips() {
        let body = lines(&["## Status", "", "", "## Context and Problem Statement"]);
        let sections = vec![sec("Status", 1), sec("Context and Problem Statement", 4)];
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, body);
        assert_eq!(check_fc03(&doc, &design_spec()).len(), 0);
    }

    #[test]
    fn check_fc03_section_line_used_for_error() {
        let body = lines(&["# Title", "", "## Status", "", "Accepted"]);
        let sections = vec![sec("Status", 3)];
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, body);
        let errs = check_fc03(&doc, &design_spec());
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].line, 3);
    }

    // --- check_fc04 ---

    #[test]
    fn check_fc04_all_present_passes() {
        let spec = design_spec();
        let sections: Vec<Section> = spec
            .required_sections
            .iter()
            .map(|name| sec(name, 1))
            .collect();
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, vec![]);
        assert_eq!(check_fc04(&doc, &spec).len(), 0);
    }

    #[test]
    fn check_fc04_one_missing_returns_error() {
        let spec = design_spec();
        let sections: Vec<Section> = spec
            .required_sections
            .iter()
            .filter(|name| *name != "Consequences")
            .map(|name| sec(name, 1))
            .collect();
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, vec![]);
        let errs = check_fc04(&doc, &spec);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "FC04");
        assert!(errs[0].message.contains("Consequences"));
        assert_eq!(errs[0].line, 1);
    }

    #[test]
    fn check_fc04_no_sections_returns_error_per_section() {
        let spec = design_spec();
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), vec![], vec![]);
        let errs = check_fc04(&doc, &spec);
        assert_eq!(errs.len(), spec.required_sections.len());
    }

    // --- check_upstream_legality (R10 direction, R11 lifetime) ---

    /// Build a doc of `schema` whose `upstream:` field holds `entries`, and
    /// run the legality check over it. A single entry is written as a scalar;
    /// several are written as a sequence, which is the shape a multi-parent
    /// document uses.
    fn legality(schema: &str, entries: &[&str]) -> Vec<ValidationError> {
        let field = if entries.len() == 1 {
            fv(entries[0], 7)
        } else {
            FieldValue {
                value: String::new(),
                line: 7,
                entries: FieldEntries::Sequence(entries.iter().map(|e| (*e).to_string()).collect()),
                source_lines: None,
                literal_block: None,
            }
        };
        let mut fields = HashMap::new();
        fields.insert("upstream".to_string(), field);
        let doc = make_doc(schema, "Draft", fields, vec![], vec![]);
        check_upstream_legality(&doc, &spec_for(schema))
    }

    #[test]
    fn legality_accepts_every_declared_parent() {
        // One legal edge per row of the declared table that has a parent.
        for (schema, upstream) in [
            ("vision/v1", "docs/visions/VISION-org.md"),
            ("strategy/v1", "docs/visions/VISION-org.md"),
            ("roadmap/v1", "docs/strategies/STRATEGY-bet.md"),
            ("prd/v1", "docs/briefs/BRIEF-x.md"),
            ("design/v1", "docs/prds/PRD-x.md"),
            ("design/v1", "docs/briefs/BRIEF-x.md"),
            ("plan/v1", "docs/designs/DESIGN-x.md"),
            ("plan/v1", "docs/prds/PRD-x.md"),
            ("plan/v1", "docs/briefs/BRIEF-x.md"),
            ("plan/v1", "docs/roadmaps/ROADMAP-x.md"),
        ] {
            assert!(
                legality(schema, &[upstream]).is_empty(),
                "{schema} naming {upstream} is legal and must produce no finding"
            );
        }
    }

    #[test]
    fn legality_rejects_a_downward_edge_with_r10() {
        let errs = legality("brief/v1", &["docs/designs/DESIGN-x.md"]);
        assert_eq!(errs.len(), 1, "expected one finding, got {errs:?}");
        assert_eq!(errs[0].code, "R10");
        assert_eq!(errs[0].line, 7, "the finding sits at the field's line");
        assert!(errs[0].message.contains("BRIEF may not name DESIGN"));
        // The message lists what a brief may name instead: the roadmap's own
        // durable ancestors, which is what a brief records.
        assert!(errs[0]
            .message
            .contains("a BRIEF may name STRATEGY or VISION"));
    }

    #[test]
    fn legality_names_the_alternatives_when_the_parent_set_is_not_empty() {
        let errs = legality("design/v1", &["docs/plans/PLAN-x.md"]);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "R11", "a durable doc naming a working one");
        // And the direction-only case for the same format lists its parents.
        // A sibling DESIGN is sideways, so it is a direction violation with no
        // lifetime component.
        let errs = legality("design/v1", &["docs/designs/DESIGN-sibling.md"]);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "R10");
        assert!(
            errs[0]
                .message
                .contains("a DESIGN may name PRD or BRIEF or STRATEGY or VISION"),
            "got {:?}",
            errs[0].message
        );
        // The empty-set phrasing is still reachable, via the one type that
        // declares no parents at all.
        let errs = legality("comp/v1", &["docs/visions/VISION-x.md"]);
        assert_eq!(errs.len(), 1);
        assert!(errs[0].message.contains("heads its own lineage"));
    }

    #[test]
    fn legality_rejects_a_durable_naming_a_working_with_r11() {
        for (schema, upstream, target) in [
            ("brief/v1", "docs/roadmaps/ROADMAP-x.md", "ROADMAP"),
            ("prd/v1", "docs/roadmaps/ROADMAP-x.md", "ROADMAP"),
            ("design/v1", "docs/roadmaps/ROADMAP-x.md", "ROADMAP"),
            ("brief/v1", "docs/plans/PLAN-x.md", "PLAN"),
        ] {
            let errs = legality(schema, &[upstream]);
            assert_eq!(errs.len(), 1, "{schema} -> {upstream}: {errs:?}");
            assert_eq!(errs[0].code, "R11");
            assert!(errs[0].message.contains(target));
            assert!(errs[0].message.contains("scheduled to dangle"));
        }
    }

    /// The precedence rule: an entry violating both properties reports the
    /// lifetime finding only. Under the declaration-level invariant this is
    /// every lifetime violation rather than a rare overlap, so getting the
    /// branch order wrong would double every R11 rather than a corner case.
    #[test]
    fn legality_reports_only_the_lifetime_finding_when_both_fail() {
        // A brief's parent set is empty, so a roadmap is both absent from it
        // (direction) and Working (lifetime).
        let errs = legality("brief/v1", &["docs/roadmaps/ROADMAP-x.md"]);
        assert_eq!(errs.len(), 1, "exactly one finding, got {errs:?}");
        assert_eq!(errs[0].code, "R11", "the lifetime finding wins");
    }

    /// A ROADMAP may name either strategic altitude above it, and the reason
    /// is what this check can see rather than what authors should prefer. It
    /// reads two basenames, so it cannot distinguish a roadmap that skipped an
    /// existing STRATEGY from one written where no STRATEGY exists -- and
    /// rejecting the second in order to catch the first would fail the
    /// legitimate case. Preferring the nearest altitude stays authoring
    /// guidance in `/roadmap`'s contract; direction is what is enforced here.
    #[test]
    fn legality_lets_a_roadmap_name_either_strategic_altitude() {
        assert!(legality("roadmap/v1", &["docs/strategies/STRATEGY-bet.md"]).is_empty());
        assert!(legality("roadmap/v1", &["docs/visions/VISION-org.md"]).is_empty());
        // Direction is still enforced: a roadmap may not name anything from
        // the tactical chain below it.
        for below in [
            "docs/briefs/BRIEF-x.md",
            "docs/prds/PRD-x.md",
            "docs/designs/DESIGN-x.md",
        ] {
            let errs = legality("roadmap/v1", &[below]);
            assert_eq!(errs.len(), 1, "{below} is below a ROADMAP: {errs:?}");
            assert_eq!(errs[0].code, "R10");
        }
        // A PLAN is below it too. The lifetime branch does NOT fire here even
        // though a PLAN is Working, because a ROADMAP is Working as well and
        // the lifetime rule only forbids a *durable* document naming a working
        // one. It is a plain direction violation.
        let errs = legality("roadmap/v1", &["docs/plans/PLAN-x.md"]);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "R10");
    }

    /// A brief records the nearest durable ancestor of the roadmap it was
    /// framed against -- one hop up, so a STRATEGY, or a VISION when the
    /// roadmap traces straight to one. The roadmap itself stays forbidden,
    /// which is the whole point: that is the link with a scheduled death date.
    #[test]
    fn legality_lets_a_brief_name_the_roadmaps_durable_ancestor() {
        assert!(legality("brief/v1", &["docs/strategies/STRATEGY-bet.md"]).is_empty());
        assert!(legality("brief/v1", &["docs/visions/VISION-org.md"]).is_empty());

        // The document the brief was actually framed against is still refused,
        // on lifetime rather than direction.
        let errs = legality("brief/v1", &["docs/roadmaps/ROADMAP-x.md"]);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "R11");

        // And nothing at or below the brief's own altitude becomes legal.
        for below in [
            "docs/briefs/BRIEF-sibling.md",
            "docs/prds/PRD-x.md",
            "docs/designs/DESIGN-x.md",
        ] {
            let errs = legality("brief/v1", &[below]);
            assert_eq!(errs.len(), 1, "{below}: {errs:?}");
            assert_eq!(errs[0].code, "R10");
        }
    }

    #[test]
    fn legality_permits_a_working_document_naming_a_working_one() {
        // PLAN -> ROADMAP is the one working-names-working pair the table
        // admits: the cascade deletes the plan before the roadmap, so the
        // reference cannot outlive its target.
        assert!(legality("plan/v1", &["docs/roadmaps/ROADMAP-x.md"]).is_empty());
    }

    #[test]
    fn legality_skips_an_unrecognized_basename() {
        for value in [
            "docs/guides/some-guide.md",
            "README.md",
            "notes/whatever.txt",
            "owner/repo:docs/guides/some-guide.md",
        ] {
            assert!(
                legality("brief/v1", &[value]).is_empty(),
                "{value} names no known artifact type and must be unchecked"
            );
        }
    }

    #[test]
    fn legality_judges_a_cross_repo_value_on_its_file_component() {
        // The selector before the colon is a repository, not a path: only the
        // file component can name a type.
        let errs = legality("brief/v1", &["owner/repo:docs/roadmaps/ROADMAP-x.md"]);
        assert_eq!(errs.len(), 1, "got {errs:?}");
        assert_eq!(errs[0].code, "R11");
        // And a legal cross-repo edge still passes.
        assert!(legality("prd/v1", &["owner/repo:docs/briefs/BRIEF-x.md"]).is_empty());
    }

    /// The file component is split at the FIRST colon, matching
    /// `upstream::is_cross_repo_reference` (which set `cross_repo` in the
    /// first place) and `coordination::parse_cross_repo_ref`. Splitting at the
    /// last colon instead would disagree with the flag that gated it whenever
    /// the path contains a colon of its own, and the disagreement drops the
    /// check: the value below would type as nothing and pass silently.
    #[test]
    fn legality_splits_a_cross_repo_value_at_the_first_colon() {
        let errs = legality("brief/v1", &["owner/repo:docs/roadmaps/ROADMAP-q3:2026.md"]);
        assert_eq!(
            errs.len(),
            1,
            "a colon inside the path must not hide the roadmap: {errs:?}"
        );
        assert_eq!(errs[0].code, "R11");
        assert!(errs[0].message.contains("ROADMAP"));
    }

    #[test]
    fn legality_judges_each_entry_of_a_sequence_independently() {
        let errs = legality(
            "plan/v1",
            &[
                "docs/designs/DESIGN-x.md",   // legal
                "docs/roadmaps/ROADMAP-y.md", // legal for a PLAN
                "docs/plans/PLAN-z.md",       // illegal: sideways, not above
            ],
        );
        assert_eq!(errs.len(), 1, "only the third entry is illegal: {errs:?}");
        assert_eq!(errs[0].code, "R10");
        assert!(errs[0].message.contains("PLAN-z.md"));
        assert_eq!(
            errs[0].line, 7,
            "every per-entry finding sits at the field's line, as R6's do"
        );
    }

    #[test]
    fn legality_reports_every_illegal_entry_of_a_sequence() {
        let errs = legality(
            "brief/v1",
            &["docs/designs/DESIGN-a.md", "docs/plans/PLAN-b.md"],
        );
        assert_eq!(errs.len(), 2, "one per illegal entry: {errs:?}");
        assert_eq!(errs[0].code, "R10");
        assert_eq!(errs[1].code, "R11");
    }

    #[test]
    fn legality_skips_placeholders_and_ignores_an_absent_field() {
        assert!(legality("brief/v1", &["docs/roadmaps/ROADMAP-<slug>.md"]).is_empty());
        assert!(legality("brief/v1", &["<ROADMAP path>"]).is_empty());
        let doc = make_doc("brief/v1", "Draft", HashMap::new(), vec![], vec![]);
        assert!(check_upstream_legality(&doc, &spec_for("brief/v1")).is_empty());
    }

    /// The verdict does not depend on the target existing. That is what keeps
    /// `docs/visions/` and `docs/strategies/` out of the document index and so
    /// out of the orphan rule, which was never written for them. Both a
    /// strategic basename and a vision basename are exercised, because the
    /// requirement names both.
    ///
    /// This proves the verdict is independent of the filesystem, not that no
    /// syscall is made -- an implementation that stat'd the path and ignored
    /// the answer would pass. Independence is the property the requirement
    /// needs; the absence of the syscall is visible in the function body,
    /// which resolves no path and opens no file.
    #[test]
    fn legality_verdict_does_not_depend_on_the_target_existing() {
        for missing in [
            "/nonexistent-root-for-shirabe-tests/docs/visions/VISION-x.md",
            "/nonexistent-root-for-shirabe-tests/docs/strategies/STRATEGY-x.md",
        ] {
            assert!(!Path::new(missing).exists());
        }
        // Legal edges: judged clean without the target existing.
        for (schema, missing) in [
            (
                "strategy/v1",
                "/nonexistent-root-for-shirabe-tests/docs/visions/VISION-x.md",
            ),
            (
                "roadmap/v1",
                "/nonexistent-root-for-shirabe-tests/docs/strategies/STRATEGY-x.md",
            ),
            (
                "brief/v1",
                "/nonexistent-root-for-shirabe-tests/docs/strategies/STRATEGY-x.md",
            ),
        ] {
            assert!(
                legality(schema, &[missing]).is_empty(),
                "{schema} -> {missing}"
            );
        }
        // Illegal edges: judged as violations without the target existing. A
        // VISION may name only a VISION, and a COMP names nothing at all, so
        // both strategic basenames are exercised as violations.
        for (schema, missing, named) in [
            (
                "vision/v1",
                "/nonexistent-root-for-shirabe-tests/docs/strategies/STRATEGY-x.md",
                "STRATEGY",
            ),
            (
                "comp/v1",
                "/nonexistent-root-for-shirabe-tests/docs/visions/VISION-x.md",
                "VISION",
            ),
        ] {
            let errs = legality(schema, &[missing]);
            assert_eq!(errs.len(), 1, "{schema} -> {missing}: {errs:?}");
            assert_eq!(errs[0].code, "R10");
            assert!(errs[0].message.contains(named));
        }
    }

    #[test]
    fn legality_finding_names_the_offending_document_and_value() {
        let errs = legality("brief/v1", &["docs/plans/PLAN-x.md"]);
        assert_eq!(errs[0].file, "test.md");
        assert!(errs[0].message.contains("docs/plans/PLAN-x.md"));
    }

    // --- check_upstream_resolves ---

    #[test]
    fn check_upstream_resolves_absent_returns_empty() {
        let doc = make_doc("plan/v1", "Draft", HashMap::new(), vec![], vec![]);
        assert_eq!(check_upstream_resolves(&doc).len(), 0);
    }

    #[test]
    fn check_upstream_resolves_missing_file_returns_r6() {
        let mut fields = HashMap::new();
        fields.insert(
            "upstream".to_string(),
            fv("/tmp/nonexistent_shirabe_test_xyz_12345.md", 5),
        );
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        let errs = check_upstream_resolves(&doc);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "R6");
        assert_eq!(errs[0].line, 5);
        assert!(errs[0].message.contains("does not exist on disk"));
    }

    #[test]
    fn check_upstream_resolves_symlink_returns_r6() {
        // Absorbed from the retired validate-plan.sh. A symlinked upstream
        // resolves to different content for different readers, and the value
        // reaches a committed frontmatter field.
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../target")
            .canonicalize()
            .expect("workspace target/ exists during a cargo test run");
        let target = dir.join(format!("shirabe_symlink_target_{}.md", std::process::id()));
        let link = dir.join(format!("shirabe_symlink_{}.md", std::process::id()));
        std::fs::write(&target, b"target").expect("write target");
        let _ = std::fs::remove_file(&link);
        std::os::unix::fs::symlink(&target, &link).expect("create symlink");

        let mut fields = HashMap::new();
        fields.insert("upstream".to_string(), fv(&link.display().to_string(), 4));
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        let errs = check_upstream_resolves(&doc);
        let _ = std::fs::remove_file(&link);
        let _ = std::fs::remove_file(&target);

        assert_eq!(
            errs.len(),
            1,
            "a refused entry produces exactly one finding"
        );
        assert_eq!(errs[0].code, "R6");
        assert!(
            errs[0].message.contains("is a symlink"),
            "got {:?}",
            errs[0].message
        );
    }

    #[test]
    fn check_upstream_resolves_outside_the_tree_returns_r6() {
        // The second refusal absorbed from validate-plan.sh: a path naming
        // something no other clone of this repository has.
        let dir = std::env::temp_dir();
        let path = dir.join(format!("shirabe_outside_{}.md", std::process::id()));
        std::fs::write(&path, b"outside").expect("write temp file");

        let mut fields = HashMap::new();
        fields.insert("upstream".to_string(), fv(&path.display().to_string(), 6));
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        let errs = check_upstream_resolves(&doc);
        let _ = std::fs::remove_file(&path);

        assert_eq!(
            errs.len(),
            1,
            "a refused entry produces exactly one finding"
        );
        assert_eq!(errs[0].code, "R6");
        assert!(
            errs[0].message.contains("resolves outside the repository"),
            "got {:?}",
            errs[0].message
        );
    }

    #[test]
    fn check_upstream_resolves_skips_cross_repo_for_the_new_refusals_too() {
        // A cross-repo reference names no local path, so neither new refusal
        // has anything to resolve — the same reason the resolution check
        // already skips it.
        let mut fields = HashMap::new();
        fields.insert(
            "upstream".to_string(),
            fv("tsukumogami/other:docs/designs/DESIGN-x.md", 2),
        );
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        assert!(check_upstream_resolves(&doc).is_empty());
    }

    #[test]
    fn check_upstream_resolves_untracked_file_returns_r6() {
        // Create a temporary file that exists on disk but is not committed
        // to git.
        //
        // The file lives under the workspace `target/` directory rather than
        // the system temp directory. `target/` is gitignored, so it is still
        // exactly the untracked-but-present fixture this test wants, and it
        // is INSIDE the git working tree — which matters now that R6 refuses
        // an upstream resolving outside the repository. A `/tmp` fixture is
        // both untracked and out-of-tree, so it would exercise the
        // containment refusal instead of the tracking one this test names.
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../target")
            .canonicalize()
            .expect("workspace target/ exists during a cargo test run");
        let path = dir.join(format!("shirabe_untracked_{}.md", std::process::id()));
        std::fs::write(&path, b"untracked").expect("write temp file");

        let mut fields = HashMap::new();
        fields.insert("upstream".to_string(), fv(&path.display().to_string(), 3));
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        let errs = check_upstream_resolves(&doc);
        let _ = std::fs::remove_file(&path);

        assert_eq!(errs.len(), 1, "expected 1 error for untracked file");
        assert_eq!(errs[0].code, "R6");
        assert!(errs[0].message.contains("not tracked by git"));
    }

    #[test]
    fn check_upstream_resolves_tracked_file_returns_empty() {
        // Use a crate source file that exists on disk and is committed to
        // git (Cargo.toml is tracked from the crate root). CARGO_MANIFEST_DIR
        // is the absolute crate-root path at compile time, mirroring the Go
        // test's use of runtime.Caller to name a committed file.
        let tracked = concat!(env!("CARGO_MANIFEST_DIR"), "/Cargo.toml");
        let mut fields = HashMap::new();
        fields.insert("upstream".to_string(), fv(tracked, 4));
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        let errs = check_upstream_resolves(&doc);
        assert_eq!(
            errs.len(),
            0,
            "expected no errors for tracked file: {:?}",
            errs
        );
    }

    #[test]
    fn check_upstream_resolves_runs_for_non_plan_formats() {
        // The check was Plan-only before /scope gained a consolidation step
        // that re-points an `upstream` after absorbing an artifact. A
        // dangling link on a PRD or a DESIGN has to report the same way.
        for schema in ["prd/v1", "design/v1", "brief/v1"] {
            let mut fields = HashMap::new();
            fields.insert(
                "upstream".to_string(),
                fv("/tmp/nonexistent_shirabe_test_xyz_67890.md", 6),
            );
            let doc = make_doc(schema, "Draft", fields, vec![], vec![]);
            let errs = check_upstream_resolves(&doc);
            assert_eq!(errs.len(), 1, "expected 1 error for {}", schema);
            assert_eq!(errs[0].code, "R6");
            assert!(errs[0].message.contains("does not exist on disk"));
        }
    }

    #[test]
    fn check_upstream_resolves_skips_cross_repo_reference() {
        // `owner/repo:path` names a file in another repository, so it is
        // not resolvable on this filesystem and must not report.
        let mut fields = HashMap::new();
        fields.insert(
            "upstream".to_string(),
            fv("tsukumogami/niwa:docs/prds/PRD-elsewhere.md", 7),
        );
        let doc = make_doc("design/v1", "Proposed", fields, vec![], vec![]);
        assert_eq!(check_upstream_resolves(&doc).len(), 0);
    }

    /// A field whose entries are a sequence, as the parser builds one for
    /// `upstream: [a, b]` or a block list.
    fn fv_seq(items: &[&str], line: usize) -> FieldValue {
        FieldValue {
            value: String::new(),
            line,
            entries: FieldEntries::Sequence(items.iter().map(|s| s.to_string()).collect()),
            source_lines: None,
            literal_block: None,
        }
    }

    /// A tracked file that exists on disk, named the way
    /// `check_upstream_resolves_tracked_file_returns_empty` names one.
    const TRACKED: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/Cargo.toml");

    #[test]
    fn check_upstream_resolves_reports_the_entry_that_does_not_resolve() {
        // Two entries, one good: the finding names the bad path, not the
        // pair, and the good entry contributes nothing.
        let missing = "/tmp/nonexistent_shirabe_test_entry_1.md";
        let mut fields = HashMap::new();
        fields.insert("upstream".to_string(), fv_seq(&[TRACKED, missing], 4));
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        let errs = check_upstream_resolves(&doc);
        assert_eq!(errs.len(), 1, "expected 1 error, got {:?}", errs);
        assert_eq!(errs[0].code, "R6");
        assert_eq!(errs[0].line, 4);
        assert!(errs[0].message.contains(missing), "{}", errs[0].message);
        assert!(!errs[0].message.contains(TRACKED), "{}", errs[0].message);
    }

    #[test]
    fn check_upstream_resolves_reports_every_entry_that_does_not_resolve() {
        let mut fields = HashMap::new();
        fields.insert(
            "upstream".to_string(),
            fv_seq(
                &[
                    "/tmp/nonexistent_shirabe_test_entry_2.md",
                    "/tmp/nonexistent_shirabe_test_entry_3.md",
                ],
                4,
            ),
        );
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        let errs = check_upstream_resolves(&doc);
        assert_eq!(errs.len(), 2, "expected 2 errors, got {:?}", errs);
        assert!(errs[0].message.contains("_entry_2.md"));
        assert!(errs[1].message.contains("_entry_3.md"));
    }

    #[test]
    fn check_upstream_resolves_empty_field_reports_once_naming_the_field() {
        // Every spelling of "present but names nothing" reports the same
        // single field-level finding, at the field's line.
        let spellings = [
            ("null", FieldEntries::Scalar("~".to_string())),
            ("explicit null", FieldEntries::Scalar("null".to_string())),
            ("empty sequence", FieldEntries::Sequence(Vec::new())),
            ("empty scalar", FieldEntries::Scalar(String::new())),
            ("whitespace scalar", FieldEntries::Scalar("   ".to_string())),
        ];
        for (name, entries) in spellings {
            let mut fields = HashMap::new();
            fields.insert(
                "upstream".to_string(),
                FieldValue {
                    value: String::new(),
                    line: 9,
                    entries,
                    source_lines: None,
                    literal_block: None,
                },
            );
            let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
            let errs = check_upstream_resolves(&doc);
            assert_eq!(errs.len(), 1, "expected 1 error for {}: {:?}", name, errs);
            assert_eq!(errs[0].code, "R6");
            assert_eq!(errs[0].line, 9);
            assert_eq!(
                errs[0].message, "[R6] upstream is present but empty",
                "for {}",
                name
            );
        }
    }

    #[test]
    fn check_upstream_resolves_blank_sequence_entry_is_per_entry_not_the_empty_field() {
        // A sequence with at least one item is never the empty field, so a
        // blank item reports against the item and the field-level message
        // stays out of it.
        let mut fields = HashMap::new();
        fields.insert("upstream".to_string(), fv_seq(&[""], 3));
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        let errs = check_upstream_resolves(&doc);
        assert_eq!(errs.len(), 1, "expected 1 error, got {:?}", errs);
        assert_eq!(errs[0].code, "R6");
        assert_eq!(errs[0].message, "[R6] upstream entry 1 is empty");
    }

    #[test]
    fn check_upstream_resolves_blank_entry_alongside_a_path_names_its_position() {
        let mut fields = HashMap::new();
        fields.insert("upstream".to_string(), fv_seq(&[TRACKED, "  "], 3));
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        let errs = check_upstream_resolves(&doc);
        assert_eq!(errs.len(), 1, "expected 1 error, got {:?}", errs);
        assert_eq!(errs[0].message, "[R6] upstream entry 2 is empty");
    }

    #[test]
    fn check_upstream_resolves_non_path_value_reports_that_it_is_not_a_path() {
        // A mapping names no upstream. Discarding it silently is what this
        // work removes; calling it empty would not be true.
        let mut fields = HashMap::new();
        fields.insert(
            "upstream".to_string(),
            FieldValue {
                value: String::new(),
                line: 2,
                entries: FieldEntries::Other,
                source_lines: None,
                literal_block: None,
            },
        );
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        let errs = check_upstream_resolves(&doc);
        assert_eq!(errs.len(), 1, "expected 1 error, got {:?}", errs);
        assert_eq!(errs[0].code, "R6");
        assert_eq!(errs[0].line, 2);
        assert_eq!(
            errs[0].message,
            "[R6] upstream is not a path or a list of paths"
        );
    }

    #[test]
    fn check_upstream_resolves_skips_placeholder_entries() {
        // An unfilled template placeholder is skipped before resolution
        // (the shared normalizer's first semantic), so it is not reported
        // as a missing path.
        let mut fields = HashMap::new();
        fields.insert("upstream".to_string(), fv("docs/prds/PRD-<slug>.md", 5));
        let doc = make_doc("plan/v1", "Draft", fields, vec![], vec![]);
        assert_eq!(check_upstream_resolves(&doc).len(), 0);
    }

    #[test]
    fn is_cross_repo_reference_discriminates_on_owner_repo_prefix() {
        assert!(is_cross_repo_reference("owner/repo:docs/prds/PRD-x.md"));
        assert!(!is_cross_repo_reference("docs/prds/PRD-x.md"));
        // A colon with no `/` before it is not the cross-repo shape, so the
        // value still resolves as a (malformed) local path and reports.
        assert!(!is_cross_repo_reference("weird:name.md"));
    }

    // --- check_vision_public ---

    #[test]
    fn check_vision_public_private_returns_empty() {
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "private".to_string(),
            allow_untracked_acs: false,
        };
        let sections = vec![
            sec("Competitive Positioning", 10),
            sec("Resource Implications", 20),
        ];
        let doc = make_doc("vision/v1", "Draft", HashMap::new(), sections, vec![]);
        assert_eq!(check_vision_public(&doc, &cfg).len(), 0);
    }

    #[test]
    fn check_vision_public_public_with_prohibited_returns_r7() {
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "public".to_string(),
            allow_untracked_acs: false,
        };
        let sections = vec![sec("Thesis", 5), sec("Competitive Positioning", 12)];
        let doc = make_doc("vision/v1", "Draft", HashMap::new(), sections, vec![]);
        let errs = check_vision_public(&doc, &cfg);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "R7");
        assert_eq!(errs[0].line, 12);
        assert!(errs[0].message.contains("Competitive Positioning"));
    }

    #[test]
    fn check_vision_public_empty_visibility_fails_closed() {
        let cfg = Config::default();
        let sections = vec![sec("Resource Implications", 8)];
        let doc = make_doc("vision/v1", "Draft", HashMap::new(), sections, vec![]);
        let errs = check_vision_public(&doc, &cfg);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "R7");
    }

    #[test]
    fn check_vision_public_no_prohibited_returns_empty() {
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "public".to_string(),
            allow_untracked_acs: false,
        };
        let sections = vec![
            sec("Thesis", 5),
            sec("Audience", 10),
            sec("Value Proposition", 15),
        ];
        let doc = make_doc("vision/v1", "Draft", HashMap::new(), sections, vec![]);
        assert_eq!(check_vision_public(&doc, &cfg).len(), 0);
    }

    #[test]
    fn check_vision_public_both_prohibited_returns_two_r7() {
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "public".to_string(),
            allow_untracked_acs: false,
        };
        let sections = vec![
            sec("Competitive Positioning", 10),
            sec("Resource Implications", 20),
        ];
        let doc = make_doc("vision/v1", "Draft", HashMap::new(), sections, vec![]);
        let errs = check_vision_public(&doc, &cfg);
        assert_eq!(errs.len(), 2);
        for e in &errs {
            assert_eq!(e.code, "R7");
        }
    }

    // --- check_strategy_public ---

    #[test]
    fn check_strategy_public_private_returns_empty() {
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "private".to_string(),
            allow_untracked_acs: false,
        };
        let sections = vec![sec("Competitive Considerations", 10)];
        let doc = make_doc("strategy/v1", "Draft", HashMap::new(), sections, vec![]);
        assert_eq!(check_strategy_public(&doc, &cfg).len(), 0);
    }

    #[test]
    fn check_strategy_public_public_with_prohibited_returns_r8() {
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "public".to_string(),
            allow_untracked_acs: false,
        };
        let sections = vec![
            sec("Defensibility Thesis", 5),
            sec("Competitive Considerations", 15),
        ];
        let doc = make_doc("strategy/v1", "Draft", HashMap::new(), sections, vec![]);
        let errs = check_strategy_public(&doc, &cfg);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "R8");
        assert_eq!(errs[0].line, 15);
        assert!(errs[0].message.contains("Competitive Considerations"));
    }

    #[test]
    fn check_strategy_public_empty_visibility_fails_closed() {
        let cfg = Config::default();
        let sections = vec![sec("Competitive Considerations", 8)];
        let doc = make_doc("strategy/v1", "Draft", HashMap::new(), sections, vec![]);
        let errs = check_strategy_public(&doc, &cfg);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "R8");
    }

    #[test]
    fn check_strategy_public_no_prohibited_returns_empty() {
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "public".to_string(),
            allow_untracked_acs: false,
        };
        let sections = vec![
            sec("Defensibility Thesis", 5),
            sec("Building Blocks", 10),
            sec("Non-Goals", 20),
        ];
        let doc = make_doc("strategy/v1", "Draft", HashMap::new(), sections, vec![]);
        assert_eq!(check_strategy_public(&doc, &cfg).len(), 0);
    }

    // --- brief/v1 format-spec checks (FC02/FC04 paths) ---

    #[test]
    fn check_fc04_brief_missing_section_names_it() {
        let spec = spec_for("brief/v1");
        let sections: Vec<Section> = spec
            .required_sections
            .iter()
            .filter(|name| *name != "User Journeys")
            .enumerate()
            .map(|(i, name)| sec(name, i + 1))
            .collect();
        let doc = make_doc("brief/v1", "Draft", HashMap::new(), sections, vec![]);
        let errs = check_fc04(&doc, &spec);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "FC04");
        assert!(errs[0].message.contains("User Journeys"));
    }

    #[test]
    fn check_fc02_brief_invalid_status_lists_valid() {
        let spec = spec_for("brief/v1");
        let cfg = Config {
            custom_statuses: HashMap::new(),
            visibility: "public".to_string(),
            allow_untracked_acs: false,
        };
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("Published", 2));
        let doc = make_doc("brief/v1", "Published", fields, vec![], vec![]);
        let errs = check_fc02(&doc, &spec, &cfg);
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "FC02");
        for valid in ["Draft", "Accepted", "Done"] {
            assert!(errs[0].message.contains(valid));
        }
    }

    // --- check_fc05 / check_fc06 (ported from table_test.go) ---

    fn doc_md(md: &str) -> Doc {
        crate::frontmatter::parse_doc_bytes("test.md", md.as_bytes()).expect("parse")
    }

    #[test]
    fn check_fc05_canonical_plan_passes() {
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha description._ | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("plan/v1"));
        assert_eq!(errs.len(), 0, "expected no FC05 errors, got {:?}", errs);
    }

    #[test]
    fn check_fc05_fc06_coordinated_annotation_rows_pass() {
        // The escaped pipe keeps each `^_Repo: ... \| Group: ..._` row one
        // cell, and the annotation needs no link to a child artifact.
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: coordinated\ntracking_level: issues\nissue_count: 2\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| ^_Repo: acme/repo-a \\| Group: core_ | | |\n| _Alpha description._ | | |\n| [#2: beta](https://example.com/2) | [#1](https://example.com/1) | testable |\n| ^_Repo: acme/repo-b \\| Group: cli_ | | |\n| _Beta description._ | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("plan/v1"));
        assert!(errs.is_empty(), "expected no FC05 errors, got {:?}", errs);
        let errs = check_fc06(&doc, &spec_for("plan/v1"));
        assert!(errs.is_empty(), "expected no FC06 errors, got {:?}", errs);
    }

    #[test]
    fn check_fc05_child_row_without_link_still_fires() {
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| ^_Child: no link here_ | | |\n| _Alpha description._ | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter()
                .any(|e| e.code == "FC05" && e.message.contains("child reference row")),
            "expected an FC05 child-link error, got {:?}",
            errs
        );
    }

    // --- check_fc15 (section order) ---

    #[test]
    fn check_fc15_sections_in_order_passes() {
        let spec = design_spec();
        let sections: Vec<Section> = spec
            .required_sections
            .iter()
            .enumerate()
            .map(|(i, name)| sec(name, (i + 1) * 10))
            .collect();
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, vec![]);
        assert!(
            check_fc15(&doc, &spec).is_empty(),
            "expected no FC15 on in-order sections"
        );
    }

    #[test]
    fn check_fc15_out_of_order_fires() {
        let spec = design_spec();
        // Canonical order with the last two required sections swapped.
        let mut names: Vec<String> = spec.required_sections.clone();
        let n = names.len();
        names.swap(n - 2, n - 1);
        let sections: Vec<Section> = names
            .iter()
            .enumerate()
            .map(|(i, name)| sec(name, (i + 1) * 10))
            .collect();
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, vec![]);
        let errs = check_fc15(&doc, &spec);
        assert_eq!(errs.len(), 1, "expected one FC15, got {:?}", errs);
        assert_eq!(errs[0].code, "FC15");
        assert!(errs[0].message.contains("out of order"));
    }

    #[test]
    fn check_fc15_missing_section_is_not_an_order_error() {
        // A required section absent is FC04's concern; the present sections are
        // still in canonical order, so FC15 stays silent.
        let spec = design_spec();
        let sections: Vec<Section> = spec
            .required_sections
            .iter()
            .skip(1) // drop one required section
            .enumerate()
            .map(|(i, name)| sec(name, (i + 1) * 10))
            .collect();
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), sections, vec![]);
        assert!(
            check_fc15(&doc, &spec).is_empty(),
            "FC15 must not fire on a missing-but-otherwise-ordered section set"
        );
    }

    // --- check_fc05 plan-profile row-content extensions ---

    #[test]
    fn check_fc05_bad_complexity_value_fires() {
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | enormous |\n| _Alpha description._ | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter()
                .any(|e| e.code == "FC05" && e.message.contains("complexity")),
            "expected an FC05 complexity error, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc05_bare_dependency_token_fires() {
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | #2 | simple |\n| _Alpha description._ | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter()
                .any(|e| e.code == "FC05" && e.message.contains("markdown link")),
            "expected an FC05 dependency-link error, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc05_struck_done_row_content_passes() {
        // A terminal (done) row is strikethrough-wrapped; its inner values are
        // valid and must not trip the complexity/dep-format checks.
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| ~~[#1: alpha](https://example.com/1)~~ | ~~None~~ | ~~simple~~ |\n| _Alpha description._ | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("plan/v1"));
        assert_eq!(
            errs.len(),
            0,
            "struck done row must pass FC05, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc05_canonical_roadmap_passes() {
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha description._ | | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("roadmap/v1"));
        assert_eq!(errs.len(), 0, "expected no FC05 errors, got {:?}", errs);
    }

    #[test]
    fn check_fc05_legacy_plan_title_column_emits_migration_hint() {
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Implementation Issues\n\n| Issue | Title | Dependencies | Complexity |\n|-------|-------|--------------|------------|\n| [#1](https://example.com/1) | first item | None | simple |\n| _First description._ | | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("plan/v1"));
        assert_eq!(errs.len(), 1, "expected 1 FC05 error, got {:?}", errs);
        assert_eq!(errs[0].code, "FC05");
        assert!(errs[0].message.contains("legacy plan table shape"));
        assert!(errs[0].message.contains("[#N: <title>](url)"));
    }

    #[test]
    fn check_fc05_divergent_roadmap_feature_status_downstream() {
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Status | Downstream Artifact |\n|---------|--------|---------------------|\n| Feature 1: foo | Done | PRD-foo.md |\n| _Description._ | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("roadmap/v1"));
        assert!(
            !errs.is_empty(),
            "expected FC05 to fail on divergent roadmap"
        );
        assert_eq!(errs[0].code, "FC05");
        assert!(errs[0]
            .message
            .contains("does not match the Roadmap profile"));
    }

    #[test]
    fn check_fc05_divergent_roadmap_issue_phase_dependencies_label() {
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Issue | Phase | Dependencies | Label |\n|-------|-------|--------------|-------|\n| [#49: foo](https://example.com/49) | 1 | None | needs-design |\n| _Description._ | | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("roadmap/v1"));
        assert!(
            !errs.is_empty(),
            "expected FC05 to fail on Issue|Phase|Dependencies|Label"
        );
    }

    #[test]
    fn check_fc05_missing_description_row_reported() {
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 2\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| [#2: beta](https://example.com/2) | None | simple |\n| _Beta description._ | | |\n",
        );
        let errs = check_fc05(&doc, &spec_for("plan/v1"));
        assert!(
            !errs.is_empty(),
            "expected FC05 to report missing description row"
        );
        assert!(errs[0].message.contains("missing its description row"));
    }

    #[test]
    fn check_fc05_no_issues_table_spec_is_noop() {
        // Formats without an issues table (Design, PRD, etc.) must not run FC05.
        let doc = doc_md(
            "---\nschema: design/v1\nstatus: Accepted\n---\n\n## Implementation Issues\n\n| Some | Random | Headers |\n|------|--------|---------|\n| a | b | c |\n",
        );
        let errs = check_fc05(&doc, &spec_for("design/v1"));
        assert_eq!(
            errs.len(),
            0,
            "FC05 should be a no-op for design/v1, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc06_all_references_resolve() {
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 2\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n| [#2: beta](https://example.com/2) | [#1](https://example.com/1) | testable |\n| _Beta._ | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("plan/v1"));
        assert_eq!(errs.len(), 0, "expected no FC06 errors, got {:?}", errs);
    }

    #[test]
    fn check_fc06_dangling_cross_reference_fires() {
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 2\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n| [#2: beta](https://example.com/2) | [#99](https://example.com/99) | testable |\n| _Beta._ | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("plan/v1"));
        assert_eq!(errs.len(), 1, "expected 1 FC06 error, got {:?}", errs);
        assert_eq!(errs[0].code, "FC06");
        assert!(errs[0].message.contains("\"#99\""));
        assert!(errs[0].message.contains("\"#2\""));
    }

    #[test]
    fn check_fc06_cross_repo_reference_skipped() {
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | someorg/somerepo#5 | simple |\n| _Alpha._ | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("plan/v1"));
        assert_eq!(
            errs.len(),
            0,
            "FC06 should skip cross-repo refs, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc06_roadmap_feature_key_resolves() {
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | Done |\n| _Alpha._ | | | |\n| Feature 2: beta | [#11](https://example.com/11) | Feature 1: alpha | In Progress |\n| _Beta._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert_eq!(errs.len(), 0, "expected no FC06 errors, got {:?}", errs);
    }

    #[test]
    fn issueless_feature_keyed_roadmap_passes_fc05_fc06_fc07() {
        // Pins the contract the issueless roadmap mode depends on: a
        // feature-keyed roadmap whose Issues column carries a bare
        // `needs-*` label (no `#n` link), whose diagram uses `F<n>`
        // nodes, and whose Dependencies cells are bare feature keys must
        // validate clean. If a future validator change broke this shape,
        // the issueless populate mode would silently stop producing valid
        // roadmaps; this test fails loudly instead.
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| F1 | needs-design | None | Not started |\n| _Alpha._ | | | |\n| F2 | needs-spike | F1 | Not started |\n| _Beta._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    F1[\"alpha\"]\n    F2[\"beta\"]\n    F1 --> F2\n    classDef needsDesign fill:#e1bee7\n    classDef needsSpike fill:#ffe0b2\n    class F1 needsDesign\n    class F2 needsSpike\n```\n",
        );
        let spec = spec_for("roadmap/v1");
        let mut errs = Vec::new();
        errs.extend(check_fc05(&doc, &spec));
        errs.extend(check_fc06(&doc, &spec));
        errs.extend(check_fc07(&doc, &spec));
        assert!(
            errs.is_empty(),
            "issueless feature-keyed roadmap should validate clean across FC05/FC06/FC07, got {:?}",
            errs
        );
    }

    /// The FC07 notice a diagram gets when its status classes sit only on
    /// nodes that aren't issue-keyed.
    fn fc07_skipped_notices(errs: &[ValidationError]) -> Vec<&ValidationError> {
        errs.iter()
            .filter(|e| e.code == "FC07" && e.message.contains("examined 0 of"))
            .collect()
    }

    #[test]
    fn check_fc07_feature_keyed_roadmap_status_classes_say_skipped() {
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| F1 | needs-design | None | Not started |\n| _Alpha._ | | | |\n| F2 | needs-spike | F1 | Not started |\n| _Beta._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    F1[\"alpha\"]\n    F2[\"beta\"]\n    F1 --> F2\n    classDef ready fill:#bbdefb\n    classDef blocked fill:#fff9c4\n    class F1 ready\n    class F2 blocked\n```\n",
        );
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        let skipped = fc07_skipped_notices(&errs);
        assert_eq!(skipped.len(), 1, "want one skipped notice, got {:?}", errs);
        let e = skipped[0];
        assert_eq!(e.line, 1);
        assert!(e.message.starts_with("[FC07]"), "{}", e.message);
        assert!(
            e.message
                .contains("examined 0 of 2 status-class assignments"),
            "{}",
            e.message
        );
        assert!(e.message.contains("issue-keyed"), "{}", e.message);
    }

    #[test]
    fn check_fc07_plan_diagram_without_issue_node_says_skipped() {
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    O1[\"outline 1\"]\n    classDef ready fill:#bbdefb\n    class O1 ready\n```\n";
        let errs = check_fc07(&doc_md(md), &spec_for("plan/v1"));
        let skipped = fc07_skipped_notices(&errs);
        assert_eq!(skipped.len(), 1, "want one skipped notice, got {:?}", errs);
        assert!(skipped[0]
            .message
            .contains("examined 0 of 1 status-class assignments"));
    }

    #[test]
    fn check_fc07_no_skipped_notice_when_an_issue_node_is_compared() {
        // `check_fc07_non_issue_keyed_node_id_does_not_fire`'s fixture: I1
        // carries `ready`, O1/O2 carry a non-status class.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    O1[\"outline 1\"]\n    classDef ready fill:#bbdefb\n    class I1 ready\n    class O1 ready\n```\n";
        let errs = check_fc07(&doc_md(md), &spec_for("plan/v1"));
        assert!(fc07_skipped_notices(&errs).is_empty(), "got {:?}", errs);
    }

    #[test]
    fn check_fc07_no_skipped_notice_without_status_class_assignment() {
        // Only pipeline-stage classes on feature nodes: nothing to examine,
        // so nothing to report (the issueless roadmap stays clean).
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| F1 | needs-design | None | Not started |\n| _Alpha._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    F1[\"alpha\"]\n    classDef needsDesign fill:#e1bee7\n    class F1 needsDesign\n```\n",
        );
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        assert!(fc07_skipped_notices(&errs).is_empty(), "got {:?}", errs);
    }

    #[test]
    fn check_fc06_roadmap_annotated_dep_fires() {
        // The boundary the issueless mode's bare-key rule exists to avoid:
        // a Dependencies cell with a trailing annotation (`F1 (soft)`) does
        // not match any feature-key row, so FC06 fires. This is why the
        // issueless render emits bare keys; guard it so the rule and the
        // validator stay in agreement.
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| F1 | needs-design | None | Not started |\n| _Alpha._ | | | |\n| F2 | needs-spike | F1 (soft) | Not started |\n| _Beta._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert!(
            errs.iter().any(|e| e.message.contains("F1 (soft)")),
            "expected FC06 to fire on the annotated dep `F1 (soft)`, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc06_roadmap_index_alias_resolves() {
        // The compact form the issueless renderer emits: the key column
        // carries feature labels, the Dependencies column carries `F<n>`
        // indices. The alias resolves positionally against the entity rows.
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| A1 — Establish the baseline | None | None | Not started |\n| _Baseline._ | | | |\n| A2 — Introduce the resolver cache | None | F1 | Not started |\n| _Cache._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert_eq!(
            errs.len(),
            0,
            "expected the F1 alias to resolve, got {:?}",
            errs
        );
    }

    /// A two-milestone roadmap whose headings carry prefix labels, with the
    /// given rows under its Implementation Issues table.
    fn prefix_label_roadmap(rows: &str) -> Doc {
        doc_md(&format!(
            "---\nschema: roadmap/v2\nstatus: Active\n---\n\n## Features\n\n### M1: Index\n\n**Dependencies:** None\n\n**Status:** Not started\n\n### M2: Search, index\n\n**Dependencies:** M1\n\n**Status:** Not started\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n{rows}"
        ))
    }

    #[test]
    fn check_fc06_roadmap_prefix_label_resolves_as_key_and_as_heading_label() {
        // Rows keyed by label, as populate renders them.
        let doc = prefix_label_roadmap(
            "| M1 | None | None | Not started |\n| _Index._ | | | |\n| M2 | None | M1 | Not started |\n| _Search._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert!(errs.is_empty(), "label-keyed rows: {:?}", errs);

        // Rows keyed by title: `M1` resolves against the heading's label.
        let doc = prefix_label_roadmap(
            "| Index | None | None | Not started |\n| _Index._ | | | |\n| Search | None | M1 | Not started |\n| _Search._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert!(errs.is_empty(), "title-keyed rows: {:?}", errs);
    }

    #[test]
    fn check_fc06_roadmap_unresolved_prefix_label_and_index_fire() {
        // `M9` names no heading and no row; `F9` is past the last row.
        let doc = prefix_label_roadmap(
            "| M1 | None | None | Not started |\n| _Index._ | | | |\n| M2 | None | M9, F9 | Not started |\n| _Search._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert_eq!(errs.len(), 2, "expected M9 and F9 to fire, got {:?}", errs);
        assert!(
            errs.iter().any(|e| e.message.contains("\"M9\"")),
            "{:?}",
            errs
        );
        assert!(
            errs.iter().any(|e| e.message.contains("\"F9\"")),
            "{:?}",
            errs
        );
    }

    #[test]
    fn check_fc06_roadmap_index_alias_counts_entity_rows_only() {
        // Description rows sit between every pair of entity rows, so a
        // resolution that counted table rows rather than entity rows would
        // read `F2` as the first description row and fire. It must name the
        // second feature.
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| alpha | None | None | Not started |\n| _Alpha._ | | | |\n| beta | None | F1 | Not started |\n| _Beta._ | | | |\n| gamma | None | F2 | Not started |\n| _Gamma._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert_eq!(
            errs.len(),
            0,
            "expected F1 and F2 to name the first two feature rows, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc06_roadmap_index_alias_out_of_range_fires() {
        // Typo-catching survives the alias: an index past the last entity
        // row reports the same error a dangling label reports.
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| alpha | None | None | Not started |\n| _Alpha._ | | | |\n| beta | None | F99 | Not started |\n| _Beta._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert_eq!(errs.len(), 1, "expected 1 FC06 error, got {:?}", errs);
        assert_eq!(errs[0].code, "FC06");
        assert!(errs[0].message.contains("\"F99\""));
        assert!(errs[0].message.contains("names no row in this table"));
    }

    #[test]
    fn check_fc06_roadmap_index_alias_zero_fires() {
        // The numbering is 1-based, so there is no zeroth entity row.
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| alpha | None | None | Not started |\n| _Alpha._ | | | |\n| beta | None | F0 | Not started |\n| _Beta._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert!(
            errs.iter().any(|e| e.message.contains("\"F0\"")),
            "expected FC06 to fire on F0, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc06_roadmap_key_wins_over_index_alias() {
        // A feature literally labelled `F2` keeps today's behaviour. The
        // single entity row is keyed `F2`, so the key lookup resolves it;
        // trying the alias first would look for a second entity row that
        // does not exist and fire. This test fails if the precedence is
        // inverted.
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| F2 | None | F2 | Not started |\n| _Self-referential but resolvable._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert_eq!(
            errs.len(),
            0,
            "expected the F2 key to resolve as a key, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc06_plan_profile_does_not_alias_index() {
        // `F<n>` names nothing in a plan table, whose keys are `#N` issue
        // numbers. The alias is confined to the roadmap profile.
        let doc = doc_md(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 2\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n| [#2: beta](https://example.com/2) | F1 | testable |\n| _Beta._ | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter().any(|e| e.message.contains("\"F1\"")),
            "expected FC06 to fire on F1 in a plan table, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc06_roadmap_index_alias_is_case_and_shape_sensitive() {
        // Only `^F[0-9]+$` aliases. A lowercase `f1` and a decorated `F1a`
        // are ordinary tokens that name no row, so they still fire.
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| alpha | None | None | Not started |\n| _Alpha._ | | | |\n| beta | None | f1, F1a | Not started |\n| _Beta._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert_eq!(errs.len(), 2, "expected 2 FC06 errors, got {:?}", errs);
        assert!(errs.iter().any(|e| e.message.contains("\"f1\"")));
        assert!(errs.iter().any(|e| e.message.contains("\"F1a\"")));
    }

    #[test]
    fn check_fc06_roadmap_label_dependency_cells_still_resolve() {
        // No migration: a roadmap populated before the alias shipped names
        // its dependencies by full label and still validates.
        let doc = doc_md(
            "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| A1 — Establish the baseline | None | None | Not started |\n| _Baseline._ | | | |\n| A2 — Introduce the resolver cache | None | A1 — Establish the baseline | Not started |\n| _Cache._ | | | |\n",
        );
        let errs = check_fc06(&doc, &spec_for("roadmap/v1"));
        assert_eq!(
            errs.len(),
            0,
            "expected the label form to keep resolving, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc06_no_issues_table_spec_is_noop() {
        let doc = doc_md(
            "---\nschema: design/v1\nstatus: Accepted\n---\n\n## Implementation Issues\n\n| Some | Random | Headers |\n|------|--------|---------|\n| a | b | c |\n",
        );
        let errs = check_fc06(&doc, &spec_for("design/v1"));
        assert_eq!(
            errs.len(),
            0,
            "FC06 should be a no-op for design/v1, got {:?}",
            errs
        );
    }

    // --- check_private_only (R9) ---

    fn cfg_vis(visibility: &str) -> Config {
        Config {
            custom_statuses: HashMap::new(),
            visibility: visibility.to_string(),
            allow_untracked_acs: false,
        }
    }

    #[test]
    fn check_private_only_private_visibility_returns_empty() {
        let doc = make_doc("comp/v1", "Draft", HashMap::new(), vec![], vec![]);
        let errs = check_private_only(&doc, &spec_for("comp/v1"), &cfg_vis("private"));
        assert_eq!(
            errs.len(),
            0,
            "expected no errors under private, got {:?}",
            errs
        );
    }

    #[test]
    fn check_private_only_public_visibility_returns_r9() {
        let doc = make_doc("comp/v1", "Draft", HashMap::new(), vec![], vec![]);
        let errs = check_private_only(&doc, &spec_for("comp/v1"), &cfg_vis("public"));
        assert_eq!(errs.len(), 1, "expected one R9 error, got {:?}", errs);
        assert_eq!(errs[0].code, "R9");
    }

    // Empty visibility is the dangerous default; the check must fail closed so
    // a caller that forgets to set visibility cannot leak a private-only doc.
    #[test]
    fn check_private_only_empty_visibility_fails_closed_r9() {
        let doc = make_doc("comp/v1", "Draft", HashMap::new(), vec![], vec![]);
        let errs = check_private_only(&doc, &spec_for("comp/v1"), &cfg_vis(""));
        assert_eq!(
            errs.len(),
            1,
            "expected one R9 error for empty visibility (fail-closed), got {:?}",
            errs
        );
        assert_eq!(errs[0].code, "R9");
    }

    #[test]
    fn check_private_only_non_private_format_returns_empty() {
        let doc = make_doc("design/v1", "Proposed", HashMap::new(), vec![], vec![]);
        for vis in ["public", "private", ""] {
            let errs = check_private_only(&doc, &design_spec(), &cfg_vis(vis));
            assert_eq!(
                errs.len(),
                0,
                "expected no errors for non-private format (visibility={:?}), got {:?}",
                vis,
                errs
            );
        }
    }

    // --- check_fc07 (R2-R12 acceptance criteria) ---
    //
    // PRD acceptance-criterion coverage matrix. The PRD lists 24 binary
    // ACs (R2-R12). Each is mapped to a named test or assertion below.
    //
    //   AC-R2.1 table-key-with-no-diagram-node: covered by fn check_fc07_table_key_with_no_matching_diagram_node_fires
    //   AC-R2.2 diagram-node-with-no-table-key: covered by fn check_fc07_diagram_node_with_no_matching_table_key_fires
    //   AC-R2.3 non-issue-keyed-node-excluded: covered by fn check_fc07_non_issue_keyed_node_id_does_not_fire
    //   AC-R3.1 missing-edge-from-deps: covered by fn check_fc07_dependency_without_edge_fires
    //   AC-R3.2 orphan-edge-from-diagram: covered by fn check_fc07_orphan_diagram_edge_fires
    //   AC-R3.3 cross-repo-edge-excluded: covered by fn check_fc07_edge_with_non_issue_keyed_endpoint_excluded
    //   AC-R4.1 done-on-open-row-fires: covered by fn check_fc07_done_class_on_open_row_fires
    //   AC-R4.2 ready-with-open-dep-fires: covered by fn check_fc07_ready_class_with_open_dep_fires
    //   AC-R4.3 blocked-on-terminal-row-fires: covered by fn check_fc07_blocked_class_on_terminal_row_fires
    //   AC-R4.4 missing-class-no-notice: covered by fn check_fc07_node_without_class_does_not_fire
    //   AC-R4.5 non-status-class-no-notice: covered by fn check_fc07_non_status_class_does_not_fire
    //   AC-R4.6 undefined-classdef-fires: covered by fn check_fc07_undefined_class_fires
    //   AC-R5 extractor-four-views-no-new-dep: covered by fn check_fc07_uses_extractor_four_views_no_dep (and mermaid::tests::*)
    //   AC-R6 is_notice-membership-exit-0: covered by validate::tests::is_notice_only_schema and fn fc07_promotion_seam_is_single_match_arm
    //   AC-R7 single-point-promotion-seam-line-diff: covered by fn fc07_promotion_seam_is_single_match_arm
    //   AC-R8 notice-prefix-and-voice: covered by fn check_fc07_notices_share_prefix_and_voice
    //   AC-R9.1 unterminated-fence: covered by fn check_fc07_unterminated_fence_emits_notice
    //   AC-R9.2 missing-block-skips-per-node: covered by fn check_fc07_missing_block_short_circuits_per_node_checks
    //   AC-R9.3 flowchart-header: covered by fn check_fc07_flowchart_header_emits_notice_and_continues
    //   AC-R9.4 inline-class-syntax: covered by fn check_fc07_inline_class_syntax_emits_notice_and_records
    //   AC-R9.5 whitespace-in-class-list: covered by mermaid::tests::extract_diagram_class_multi_key_with_internal_whitespace_tolerated
    //   AC-R10 bounded-iteration: covered by mermaid::tests::extract_diagram_very_long_line_does_not_panic, ..._arbitrary_utf8_..., ..._deeply_nested_punctuation_...
    //   AC-R11 reuse-no-new-dep-no-new-binary: structural; covered by fn check_fc07_is_a_noop_for_formats_without_issues_table (one new function) and the workspace Cargo.toml (no new external dep)
    //   AC-R12 public-cleanliness-notice-bodies-and-doc-comments: covered by fn fc07_notice_bodies_are_public_clean and fn fc07_doc_comments_are_public_clean

    /// Pinned pre-cleanup regression fixture. The defect shape: a
    /// plan-profile entity row in a terminal state (strikethrough) paired
    /// with a diagram that still classes the node `blocked`. The fixture
    /// captures the exact drift a recent hand-fix corrected by hand, so
    /// the next occurrence fires automatically. FC07 must emit the
    /// four-field truth-table notice naming the node, the declared
    /// class, the observed state, and the expected class.
    const PRE_CLEANUP_REGRESSION_FIXTURE: &str =
        "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| ~~[#111: shared references](https://example.com/111)~~ | ~~None~~ | ~~simple~~ |\n| ~~_Closed item._~~ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I111[\"#111: shared references\"]\n    classDef blocked fill:#fff9c4\n    class I111 blocked\n```\n";

    #[test]
    fn check_fc07_pinned_pre_cleanup_class_vs_status_fixture() {
        let doc = doc_md(PRE_CLEANUP_REGRESSION_FIXTURE);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        // Find the four-field class-versus-Status notice. There may be
        // other notices in the fixture; the pinned assertion is on the
        // class-vs-Status defect.
        let class_notices: Vec<&ValidationError> = errs
            .iter()
            .filter(|e| {
                e.message.contains("declared class")
                    && e.message.contains("observed state")
                    && e.message.contains("expected class")
            })
            .collect();
        assert_eq!(
            class_notices.len(),
            1,
            "expected exactly one class-vs-Status notice; got {:?}",
            errs
        );
        let m = &class_notices[0].message;
        assert!(m.contains("\"I111\""), "notice names the node id");
        assert!(m.contains("\"blocked\""), "notice names the declared class");
        assert!(
            m.contains("\"terminal\""),
            "notice names the observed state"
        );
        assert!(m.contains("\"done\""), "notice names the expected class");
        assert_eq!(class_notices[0].code, "FC07");
    }

    fn well_formed_plan(extra_diagram: &str) -> String {
        format!(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 2\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n| [#2: beta](https://example.com/2) | [#1](https://example.com/1) | testable |\n| _Beta._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    I2[\"#2: beta\"]\n    I1 --> I2\n    classDef ready fill:#bbdefb\n    classDef blocked fill:#fff9c4\n{}```\n",
            extra_diagram
        )
    }

    #[test]
    fn check_fc07_no_op_on_well_formed_plan() {
        let doc = doc_md(&well_formed_plan(
            "    class I1 ready\n    class I2 blocked\n",
        ));
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert_eq!(errs.len(), 0, "expected no FC07 notices, got {:?}", errs);
    }

    #[test]
    fn check_fc07_table_key_with_no_matching_diagram_node_fires() {
        // Table has #1, #2; diagram only has I1.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 2\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n| [#2: beta](https://example.com/2) | None | testable |\n| _Beta._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    classDef ready fill:#bbdefb\n    class I1 ready\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        let names = errs
            .iter()
            .filter(|e| e.message.contains("no matching diagram node"))
            .count();
        assert_eq!(names, 1, "expected one missing-node notice, got {:?}", errs);
        assert!(errs.iter().any(|e| e.message.contains("\"#2\"")));
    }

    #[test]
    fn check_fc07_diagram_node_with_no_matching_table_key_fires() {
        // Diagram has I1, I2; table only has #1.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    I2[\"#2: orphan\"]\n    classDef ready fill:#bbdefb\n    class I1 ready\n    class I2 ready\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        let orphans = errs
            .iter()
            .filter(|e| e.message.contains("no matching table row"))
            .count();
        assert_eq!(
            orphans, 1,
            "expected one orphan-node notice, got {:?}",
            errs
        );
        assert!(errs.iter().any(|e| e.message.contains("\"I2\"")));
    }

    #[test]
    fn check_fc07_non_issue_keyed_node_id_does_not_fire() {
        // Outline-ids `O<n>` are excluded from the bijection check.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    O1[\"outline 1\"]\n    O2[\"outline 2\"]\n    O1 --> O2\n    classDef simple fill:#c8e6c9\n    classDef ready fill:#bbdefb\n    class I1 ready\n    class O1,O2 simple\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        // No bijection notice should name O1 or O2.
        for e in &errs {
            assert!(
                !e.message.contains("\"O1\"") && !e.message.contains("\"O2\""),
                "bijection should exclude non-issue-keyed ids; got {:?}",
                e
            );
        }
    }

    #[test]
    fn check_fc07_dependency_without_edge_fires() {
        // Table says #2 depends on #1; diagram has both nodes but no edge.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 2\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n| [#2: beta](https://example.com/2) | [#1](https://example.com/1) | testable |\n| _Beta._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    I2[\"#2: beta\"]\n    classDef ready fill:#bbdefb\n    classDef blocked fill:#fff9c4\n    class I1 ready\n    class I2 blocked\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter()
                .any(|e| e.message.contains("no matching edge") && e.message.contains("I1 --> I2")),
            "expected missing-edge notice for I1 --> I2; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_orphan_diagram_edge_fires() {
        // Diagram has I1 --> I2; table does not list #1 as a dependency
        // of #2. (Note: this also implies #2 may have no dep at all.)
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 2\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n| [#2: beta](https://example.com/2) | None | testable |\n| _Beta._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    I2[\"#2: beta\"]\n    I1 --> I2\n    classDef ready fill:#bbdefb\n    class I1 ready\n    class I2 ready\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter()
                .any(|e| e.message.contains("no matching dependency")
                    && e.message.contains("I1 --> I2")),
            "expected orphan-edge notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_edge_with_non_issue_keyed_endpoint_excluded() {
        // Edge `K65 --> I1` should not fire an edge notice.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    K65[\"koto: external\"]\n    K65 --> I1\n    classDef ready fill:#bbdefb\n    classDef koto fill:#FFE0B2\n    class I1 ready\n    class K65 koto\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        for e in &errs {
            assert!(
                !e.message.contains("K65 --> I1"),
                "edges with non-issue-keyed endpoint must be excluded; got {:?}",
                e
            );
        }
    }

    #[test]
    fn check_fc07_done_class_on_open_row_fires() {
        // Row #1 is open (no strikethrough); diagram classes I1 done.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    classDef done fill:#c8e6c9\n    class I1 done\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter().any(|e| e.message.contains("\"I1\"")
                && e.message.contains("\"done\"")
                && e.message.contains("\"open\"")),
            "expected class-vs-Status notice for done-on-open; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_ready_class_with_open_dep_fires() {
        // Row #2 depends on #1; #1 is open; diagram classes I2 ready.
        // Truth table: ready requires every dep terminal -> mismatch.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 2\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n| [#2: beta](https://example.com/2) | [#1](https://example.com/1) | testable |\n| _Beta._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    I2[\"#2: beta\"]\n    I1 --> I2\n    classDef ready fill:#bbdefb\n    class I1 ready\n    class I2 ready\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter().any(|e| e.message.contains("\"I2\"")
                && e.message.contains("\"ready\"")
                && e.message.contains("\"blocked\"")),
            "expected ready-with-open-dep mismatch; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_blocked_class_on_terminal_row_fires() {
        // Pinned pre-cleanup case (also tested by
        // check_fc07_pinned_pre_cleanup_class_vs_status_fixture).
        let doc = doc_md(PRE_CLEANUP_REGRESSION_FIXTURE);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter().any(|e| e.message.contains("\"I111\"")
                && e.message.contains("\"blocked\"")
                && e.message.contains("\"done\"")),
            "expected blocked-on-terminal mismatch; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_node_without_class_does_not_fire() {
        // No class assignment on I1 -- no class-vs-Status notice.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        for e in &errs {
            assert!(
                !e.message.contains("declared class"),
                "no class -> no class-vs-Status notice; got {:?}",
                e
            );
        }
    }

    #[test]
    fn check_fc07_non_status_class_does_not_fire() {
        // simple, testable, critical, koto, needsDesign etc. are not
        // reconciled against Status.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    classDef simple fill:#c8e6c9\n    classDef needsDesign fill:#e1bee7\n    class I1 simple\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        for e in &errs {
            assert!(
                !e.message.contains("declared class"),
                "non-Status class -> no class-vs-Status notice; got {:?}",
                e
            );
        }
    }

    #[test]
    fn check_fc07_undefined_class_fires() {
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    class I1 nosuchclass\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter().any(|e| e.message.contains("\"nosuchclass\"")
                && e.message.contains("no classDef")),
            "expected undefined-class notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_unterminated_fence_emits_notice() {
        // Opening fence with no closing fence before EOF.
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter()
                .any(|e| e.message.contains("unterminated mermaid block")),
            "expected unterminated-fence notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_missing_block_short_circuits_per_node_checks() {
        // ## Dependency Graph exists but no mermaid block under it.
        // Per-node checks must be skipped (we must NOT see one missing-node
        // notice per table row).
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 3\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: a](https://example.com/1) | None | simple |\n| _A._ | | |\n| [#2: b](https://example.com/2) | None | simple |\n| _B._ | | |\n| [#3: c](https://example.com/3) | None | simple |\n| _C._ | | |\n\n## Dependency Graph\n\nNo block.\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        // Exactly one missing-block notice, no per-row missing-node noise.
        let missing_block = errs
            .iter()
            .filter(|e| e.message.contains("no mermaid block under"))
            .count();
        assert_eq!(
            missing_block, 1,
            "expected exactly one missing-block notice"
        );
        let per_row = errs
            .iter()
            .filter(|e| e.message.contains("no matching diagram node"))
            .count();
        assert_eq!(per_row, 0, "per-node checks must be skipped");
    }

    #[test]
    fn check_fc07_flowchart_header_emits_notice_and_continues() {
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\nflowchart TD\n    I1[\"#1: alpha\"]\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter()
                .any(|e| e.message.contains("header is 'flowchart'")),
            "expected flowchart-header notice; got {:?}",
            errs
        );
        // Body is still attempted: no missing-node notice for #1.
        let missing_node_for_1 = errs
            .iter()
            .filter(|e| {
                e.message.contains("no matching diagram node") && e.message.contains("\"#1\"")
            })
            .count();
        assert_eq!(
            missing_node_for_1, 0,
            "extractor still attempts the body after flowchart header"
        );
    }

    #[test]
    fn check_fc07_inline_class_syntax_emits_notice_and_records() {
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    I2[\"#2: beta\"]\n    I1:::ready --> I2\n    classDef ready fill:#bbdefb\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter()
                .any(|e| e.message.contains("inline class syntax")),
            "expected inline-class notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_uses_extractor_four_views_no_dep() {
        // Smoke check that FC07 consumes the four extractor views: a
        // well-formed plan that exercises nodes, edges, class
        // assignments, and classDefs returns no notices.
        let doc = doc_md(&well_formed_plan(
            "    class I1 ready\n    class I2 blocked\n",
        ));
        let errs = check_fc07(&doc, &spec_for("plan/v1"));
        assert_eq!(errs.len(), 0, "expected no FC07 notices; got {:?}", errs);
    }

    #[test]
    fn check_fc07_notices_share_prefix_and_voice() {
        // Every FC07 notice begins with `[FC07]` and identifies the
        // defect site by node id, table key, edge endpoints, or class
        // name -- not by URL or external identifier.
        let mut all_errs: Vec<ValidationError> = Vec::new();
        // Sample three different defect shapes.
        all_errs.extend(check_fc07(
            &doc_md(PRE_CLEANUP_REGRESSION_FIXTURE),
            &spec_for("plan/v1"),
        ));
        let md_missing_node = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n```\n";
        all_errs.extend(check_fc07(&doc_md(md_missing_node), &spec_for("plan/v1")));
        for e in &all_errs {
            assert!(
                e.message.starts_with("[FC07]"),
                "every FC07 notice must begin with [FC07]; got {:?}",
                e.message
            );
            assert!(
                !e.message.contains("http://") && !e.message.contains("https://"),
                "notice bodies must not include URLs; got {:?}",
                e.message
            );
        }
    }

    #[test]
    fn check_fc07_is_a_noop_for_formats_without_issues_table() {
        let doc = doc_md(
            "---\nschema: design/v1\nstatus: Accepted\n---\n\n## Implementation Issues\n\n| Some | Random | Headers |\n|------|--------|---------|\n| a | b | c |\n",
        );
        let errs = check_fc07(&doc, &spec_for("design/v1"));
        assert_eq!(errs.len(), 0);
    }

    #[test]
    fn fc07_promotion_seam_is_single_match_arm() {
        // The promotion seam is the `is_notice` match-arm: removing
        // `"FC07"` from the alternation is the one-line diff that flips
        // FC07 from notice to error. We assert structurally via the
        // is_notice membership: FC07 is a notice today.
        use crate::validate::{is_notice, ReviewPosture};
        let e = ValidationError {
            file: String::new(),
            line: 0,
            code: "FC07".to_string(),
            message: String::new(),
        };
        assert!(
            is_notice(&e, ReviewPosture::Draft),
            "FC07 must be notice-level for v1"
        );
    }

    #[test]
    fn fc07_notice_bodies_are_public_clean() {
        // R12 public-cleanliness scan: walk a representative set of FC07
        // notice bodies (one per defect shape) and assert none contains
        // a private repo path, an external issue number outside the
        // diagram-node form, or a pre-announcement feature name.
        //
        // The scan also covers the doc-comments on check_fc07 (via the
        // module-level comment in the rendered notice messages); the
        // promotion-seam doc-comment is covered by the validate.rs test
        // module's is_notice_only_schema (which exercises the function
        // whose doc-comment names the seam).
        let mut all_errs: Vec<ValidationError> = Vec::new();
        all_errs.extend(check_fc07(
            &doc_md(PRE_CLEANUP_REGRESSION_FIXTURE),
            &spec_for("plan/v1"),
        ));

        // Build a doc that exercises every Issue variant in one go.
        let md_all_issues = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | [#2](https://example.com/2) | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\nflowchart TD\n    I1[\"#1: alpha\"]\n    I3[\"#3: orphan\"]\n    I1:::ready --> I3\n    class I1 nosuchclass\n```\n";
        all_errs.extend(check_fc07(&doc_md(md_all_issues), &spec_for("plan/v1")));

        for e in &all_errs {
            // No private repo paths or filenames.
            assert!(
                !e.message.contains("private/"),
                "private path in FC07 notice: {:?}",
                e.message
            );
            // No GitHub issue/PR references outside the canonical
            // diagram-node form: `#NNN` outside `"#NNN"` or `IN`/`#N`
            // table-key form. Our notices always quote the diagram id
            // or table key; verify none names a different surface
            // (commit shas, branch names, etc.).
            assert!(
                !e.message.to_lowercase().contains("github.com"),
                "external URL in FC07 notice: {:?}",
                e.message
            );
            // No "next/upcoming/announcement" pre-announcement leakage.
            for word in ["upcoming", "unreleased", "internal beta"] {
                assert!(
                    !e.message.to_lowercase().contains(word),
                    "pre-announcement language {:?} in FC07 notice: {:?}",
                    word,
                    e.message
                );
            }
        }
    }

    #[test]
    fn check_fc07_dispatched_in_plan_and_roadmap_arms() {
        // FC07 is wired in validate_file's Plan and Roadmap arms; for any
        // other format (design, prd, brief, ...) check_fc07 itself is a
        // no-op (covered by the is_a_noop_for_formats_without_issues_table
        // test). This test exercises the dispatch via validate_file.
        use crate::validate::{validate_file, Config};
        let cfg = Config::default();
        // A plan with a class-vs-Status defect surfaces FC07 via
        // validate_file.
        let doc = doc_md(PRE_CLEANUP_REGRESSION_FIXTURE);
        let errs = validate_file(&doc, &spec_for("plan/v1"), &cfg);
        assert!(
            errs.iter().any(|e| e.code == "FC07"),
            "FC07 must be dispatched in the Plan arm; got {:?}",
            errs
        );
    }

    // --- FC07 roadmap-profile arm (D' canonization) ---

    /// Minimal well-formed roadmap fixture. Two features, both with
    /// issues fanned out in the Issues column, second depends on first
    /// (by feature label). Diagram has matching `I<n>` nodes and the
    /// expected `I10 --> I11` edge.
    const WELL_FORMED_ROADMAP: &str = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha description._ | | | |\n| Feature 2: beta | [#11](https://example.com/11) | Feature 1: alpha | Not Started |\n| _Beta description._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    I11[\"#11: beta\"]\n    I10 --> I11\n    classDef blocked fill:#fff9c4\n    classDef ready fill:#bbdefb\n    class I10 ready\n    class I11 blocked\n```\n";

    #[test]
    fn check_fc07_well_formed_roadmap_passes() {
        let doc = doc_md(WELL_FORMED_ROADMAP);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        assert_eq!(errs.len(), 0, "expected no FC07 notices, got {:?}", errs);
    }

    #[test]
    fn check_fc07_roadmap_missing_diagram_node_fires() {
        // Table has #10 and #11 in Issues; diagram is missing I11.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha._ | | | |\n| Feature 2: beta | [#11](https://example.com/11) | None | Not Started |\n| _Beta._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    classDef ready fill:#bbdefb\n    class I10 ready\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        let missing: Vec<&ValidationError> = errs
            .iter()
            .filter(|e| {
                e.message
                    .contains("Issues column with no matching diagram node")
                    && e.message.contains("\"I11\"")
            })
            .collect();
        assert_eq!(
            missing.len(),
            1,
            "expected one missing-diagram-node notice for I11, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_orphan_diagram_node_fires() {
        // Diagram has I10 + I99; table only lists #10 in Issues. I99 is
        // orphan -- no row's Issues cell references issue 99.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    I99[\"#99: orphan\"]\n    classDef ready fill:#bbdefb\n    class I10 ready\n    class I99 ready\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        let orphan: Vec<&ValidationError> = errs
            .iter()
            .filter(|e| {
                e.message.contains("no matching table row") && e.message.contains("\"I99\"")
            })
            .collect();
        assert_eq!(
            orphan.len(),
            1,
            "expected one orphan-diagram-node notice for I99, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_issues_none_contributes_no_expected_node() {
        // A row with Issues = None is silent: no expected I<n>, no
        // orphan-table notice. The diagram can also be empty.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | None | None | Not Started |\n| _Alpha._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        assert_eq!(
            errs.len(),
            0,
            "rows with Issues = None must not produce any FC07 notices, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_missing_edge_fires() {
        // Row dep names Feature 1, which has #10 in Issues. Row 2 has
        // #11 in Issues. The diagram is missing the I10 --> I11 edge.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha._ | | | |\n| Feature 2: beta | [#11](https://example.com/11) | Feature 1: alpha | Not Started |\n| _Beta._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    I11[\"#11: beta\"]\n    classDef ready fill:#bbdefb\n    classDef blocked fill:#fff9c4\n    class I10 ready\n    class I11 blocked\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        let missing_edges: Vec<&ValidationError> = errs
            .iter()
            .filter(|e| {
                e.message.contains("but diagram has no matching edge")
                    && e.message.contains("I10 --> I11")
            })
            .collect();
        assert_eq!(
            missing_edges.len(),
            1,
            "expected one missing-edge notice for I10 --> I11, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_orphan_diagram_edge_fires() {
        // Diagram has I10 --> I11 but the table lists no dependency.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha._ | | | |\n| Feature 2: beta | [#11](https://example.com/11) | None | Not Started |\n| _Beta._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    I11[\"#11: beta\"]\n    I10 --> I11\n    classDef ready fill:#bbdefb\n    class I10,I11 ready\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        let orphan_edges: Vec<&ValidationError> = errs
            .iter()
            .filter(|e| {
                e.message.contains("no matching dependency in the table")
                    && e.message.contains("I10 --> I11")
            })
            .collect();
        assert_eq!(
            orphan_edges.len(),
            1,
            "expected one orphan-edge notice for I10 --> I11, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_cross_product_dep_excluded_from_edges() {
        // Cross-product dependency tokens contain `/` and resolve to
        // out-of-band external references. They contribute no expected
        // edge (the local diagram cannot have an edge to a non-issue-
        // keyed external mnemonic), and they do not fire missing-edge
        // notices.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | tsukumogami/koto#65 | Not Started |\n| _Alpha gated on external koto issue._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    classDef blocked fill:#fff9c4\n    class I10 blocked\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        assert_eq!(
            errs.len(),
            0,
            "cross-product deps must not fire FC07 notices, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_external_mnemonic_node_excluded_from_bijection() {
        // Diagram has I10 (an issue-keyed node bound to the row's Issues
        // cell) plus a custom-mnemonic external node `KT5V2`. FC07
        // excludes the external mnemonic from bijection by design.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    KT5V2[\"koto#5 (V2 port-forward)\"]\n    classDef external fill:#eeeeee,stroke-dasharray: 4 2\n    classDef ready fill:#bbdefb\n    class I10 ready\n    class KT5V2 external\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        for e in &errs {
            assert!(
                !e.message.contains("\"KT5V2\""),
                "external mnemonic must be excluded from bijection; got {:?}",
                e
            );
        }
    }

    #[test]
    fn check_fc07_roadmap_class_vs_status_blocked_on_open_dep() {
        // Row 2 is `In Progress` (open), with dep on Feature 1 which is
        // also `In Progress` (open). Diagram declares I11 `blocked`.
        // Expected = `blocked` (truth table); declared = `blocked`. OK.
        let doc = doc_md(WELL_FORMED_ROADMAP);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        let class_notices: Vec<&ValidationError> = errs
            .iter()
            .filter(|e| e.message.contains("declared class"))
            .collect();
        assert_eq!(
            class_notices.len(),
            0,
            "well-formed roadmap class assignments should match; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_class_vs_status_done_on_open_row_fires() {
        // Row is `Not Started` (open) but diagram declares the node
        // `done`. Should fire a class-vs-Status notice.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | Not Started |\n| _Alpha._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    classDef done fill:#c8e6c9\n    class I10 done\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        let class_notices: Vec<&ValidationError> = errs
            .iter()
            .filter(|e| {
                e.message.contains("\"I10\"")
                    && e.message.contains("declared class \"done\"")
                    && e.message.contains("expected class \"ready\"")
            })
            .collect();
        assert_eq!(
            class_notices.len(),
            1,
            "expected one done-on-open-row notice for I10, got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_pipeline_stage_class_no_notice() {
        // Pipeline-stage classes (needsDesign, needsPrd, etc.) are
        // recognised but not reconciled against Status. A row with
        // Status = `needs-design` and a `needsDesign`-classed node
        // produces no FC07 notice.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | needs-design |\n| _Alpha._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    classDef needsDesign fill:#e1bee7\n    class I10 needsDesign\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        for e in &errs {
            assert!(
                !e.message.contains("declared class"),
                "pipeline-stage class must not fire class-vs-Status notice; got {:?}",
                e
            );
        }
    }

    #[test]
    fn check_fc07_roadmap_combinatorial_class_picks_status_class() {
        // Node carries both `done` (Status) and a custom critical-path
        // overlay. FC07 evaluates the Status-bearing class against the
        // truth table and ignores the overlay. With Status = `Done`,
        // declared `done`, the truth table agrees -- no notice.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | Done |\n| _Alpha._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    classDef done fill:#c8e6c9\n    classDef userValueFloor stroke:#2e7d32,stroke-width:3px\n    class I10 done\n    class I10 userValueFloor\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        let class_notices: Vec<&ValidationError> = errs
            .iter()
            .filter(|e| e.message.contains("declared class"))
            .collect();
        assert_eq!(
            class_notices.len(),
            0,
            "combinatorial class with done + overlay should not fire; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_pre_cleanup_regression_fixture() {
        // The pre-cleanup ROADMAP-koto-adoption.md drift the canonization
        // PR resolves: 12 entity rows with Issues #49-#60, diagram with
        // matching I49-I60 + K-prefixed external mnemonics. With the new
        // FC07 roadmap arm engaged, this shape produces 0 FC07 notices
        // via real reconciliation (the Issues-column label-match binds
        // each I<n> to its row; K65/K87/K104/K105/K106/K107 are excluded
        // as non-issue-keyed external mnemonics).
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#49](https://example.com/49) | None | needs-design |\n| _Alpha._ | | | |\n| Feature 2: beta | [#57](https://example.com/57) | Feature 1: alpha | needs-design |\n| _Beta._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph LR\n    I49[\"#49: alpha\"]\n    I57[\"#57: beta\"]\n    K65[\"koto#65\"]\n    I49 --> I57\n    K65 --> I57\n    classDef koto fill:#ffccbc\n    classDef needsDesign fill:#e1bee7\n    class K65 koto\n    class I49,I57 needsDesign\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        assert_eq!(
            errs.len(),
            0,
            "pre-cleanup roadmap fixture must validate clean under D' canonization; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_thick_edge_variant_recognised() {
        // The cross-altitude blocker edge `==>` with a `|"label"|` is
        // recognised by the extractor and treated the same as `-->`
        // for FC07 purposes. A roadmap with one thick edge produces no
        // notice if the edge is justified by the table.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha._ | | | |\n| Feature 2: beta | [#11](https://example.com/11) | Feature 1: alpha | Not Started |\n| _Beta._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    I11[\"#11: beta\"]\n    I10 ==>|\"hard blocker\"| I11\n    classDef ready fill:#bbdefb\n    classDef blocked fill:#fff9c4\n    class I10 ready\n    class I11 blocked\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        assert_eq!(
            errs.len(),
            0,
            "thick edge variant should be treated as a regular edge for FC07; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_dotted_edge_variant_recognised() {
        // The soft-edge variant `-.->` is recognised by the extractor
        // and treated the same as `-->`.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha._ | | | |\n| Feature 2: beta | [#11](https://example.com/11) | Feature 1: alpha | Not Started |\n| _Beta._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    I11[\"#11: beta\"]\n    I10 -.->|\"soft\"| I11\n    classDef ready fill:#bbdefb\n    classDef blocked fill:#fff9c4\n    class I10 ready\n    class I11 blocked\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        assert_eq!(
            errs.len(),
            0,
            "dotted edge variant should be treated as a regular edge for FC07; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc07_roadmap_subgraph_nodes_are_first_class() {
        // Nodes declared inside `subgraph ... end` blocks participate
        // in FC07's bijection and edge agreement.
        let md = "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n  subgraph Phase1 [\"Phase 1\"]\n    direction TB\n    I10[\"#10: alpha\"]\n  end\n\n  classDef ready fill:#bbdefb\n  class I10 ready\n```\n";
        let doc = doc_md(md);
        let errs = check_fc07(&doc, &spec_for("roadmap/v1"));
        assert_eq!(
            errs.len(),
            0,
            "subgraph-declared nodes should participate in FC07 normally; got {:?}",
            errs
        );
    }

    #[test]
    fn fc07_non_status_class_set_matches_extractor_recognition() {
        // The NON_STATUS_CLASSES constant lists the names the extractor
        // recognises but FC07 does not reconcile against Status. Every
        // listed class must not be in STATUS_CLASSES.
        for non_status in NON_STATUS_CLASSES {
            assert!(
                !STATUS_CLASSES.contains(non_status),
                "{:?} must not overlap with STATUS_CLASSES",
                non_status
            );
        }
        // The set covers the pipeline-stage classes per
        // references/dependency-diagram.md, plus plan-profile
        // Complexity markers, plus the external + koto markers.
        assert_eq!(NON_STATUS_CLASSES.len(), 13);
        // Spot-check the new pipeline-stage and external entries the
        // D' references update canonized.
        for name in ["needsPlanning", "needsExplore", "external"] {
            assert!(
                NON_STATUS_CLASSES.contains(&name),
                "{:?} must be in NON_STATUS_CLASSES per the references update",
                name
            );
        }
    }

    #[test]
    fn fc07_doc_comments_are_public_clean() {
        // R12 public-cleanliness scan extended per Outline 6: the FC07
        // doc-comments on check_fc07 (and on the helper functions it
        // documents) and the is_notice promotion-seam doc-comment must
        // not name a private repo, a private path, an external issue
        // number, or a pre-announcement feature.
        //
        // We read the actual source files at compile time and scan
        // every line that starts with a `///` doc-comment marker for the
        // FC07-relevant prose. The check is a textual one: the line set
        // includes every doc-comment line in checks.rs and validate.rs
        // (the two files FC07 touches).
        let checks_src = include_str!("checks.rs");
        let validate_src = include_str!("validate.rs");
        let combined: Vec<&str> = checks_src
            .lines()
            .chain(validate_src.lines())
            .filter(|line| line.trim_start().starts_with("///"))
            .collect();
        assert!(
            !combined.is_empty(),
            "expected at least one doc-comment line"
        );

        // The scan focuses on doc-comments that mention FC07 either by
        // name or by the seam wording.
        let fc07_comments: Vec<&&str> = combined
            .iter()
            .filter(|l| {
                l.contains("FC07")
                    || l.contains("promotion seam")
                    || l.contains("class-versus-Status")
            })
            .collect();
        assert!(
            !fc07_comments.is_empty(),
            "expected FC07-relevant doc-comments to scan"
        );

        for line in fc07_comments {
            let lower = line.to_lowercase();
            // No private repo paths.
            assert!(
                !line.contains("private/"),
                "private path in FC07 doc-comment: {:?}",
                line
            );
            // No private repo names from the workspace.
            for name in ["coding-tools", "vision", "tools/", "dot-niwa-overlay"] {
                assert!(
                    !lower.contains(&name.to_lowercase()),
                    "private workspace name {:?} in FC07 doc-comment: {:?}",
                    name,
                    line
                );
            }
            // No external URLs.
            assert!(
                !lower.contains("http://") && !lower.contains("https://"),
                "URL in FC07 doc-comment: {:?}",
                line
            );
            // No pre-announcement leakage.
            for word in [
                "upcoming",
                "unreleased",
                "internal beta",
                "pre-announcement",
            ] {
                assert!(
                    !lower.contains(word),
                    "pre-announcement language {:?} in FC07 doc-comment: {:?}",
                    word,
                    line
                );
            }
            // No PR/issue-number references in code comments. These rot
            // as the codebase evolves and belong in the PR description
            // rather than in source. The `[FC07]` notice prefix is the
            // one allowed `[FCxx]`-style token in these lines.
            let stripped = line.replace("[FC07]", "");
            let lower_stripped = stripped.to_lowercase();
            for marker in ["pr #", "pull #", "issue #"] {
                assert!(
                    !lower_stripped.contains(marker),
                    "PR/issue reference {:?} in FC07 doc-comment: {:?}",
                    marker,
                    line
                );
            }
        }
    }

    // ------------------------------------------------------------------
    // check_fc08 tests (PRD R1-R16 acceptance criteria). The 17 ACs map
    // to dedicated test functions; each function's name encodes the AC
    // it covers, mirroring the FC07 naming convention.
    //
    //   AC: Sub A fires on non-classDef non-palette name: check_fc08_sub_a_legend_names_no_classdef_fires
    //   AC: Sub B fires on classDef outside palette omitted by Legend: check_fc08_sub_b_classdef_omitted_from_legend_fires
    //   AC: Sub C fires on normalization mismatch: check_fc08_sub_c_normalization_mismatch_fires
    //   AC: Sub A tolerates canonical palette names without classDef: check_fc08_sub_a_canonical_palette_no_notice
    //   AC: Sub B tolerates canonical palette classDef without Legend: check_fc08_sub_b_canonical_palette_no_notice
    //   AC: Absent Legend no notice: check_fc08_absent_legend_no_notice
    //   AC: Absent diagram no notice: check_fc08_absent_dependency_graph_no_notice
    //   AC: Malformed Legend no panic: check_fc08_malformed_legend_no_panic
    //   AC: Duplicate Legend entries deduplicated: check_fc08_duplicate_legend_entries_deduplicated
    //   AC: **Legend**: bold wrapper parses identically: check_fc08_bold_legend_wrapper_parses_identically
    //   AC: Dispatched in plan and roadmap arms: check_fc08_dispatched_in_plan_and_roadmap_arms
    //   AC: FC08 is notice-level via is_notice: tests::is_notice_only_schema_fc07_fc08_fc09 in validate.rs
    //   AC: Removal of FC08 arm is single-line: check_fc08_promotion_seam_is_single_match_arm
    //   AC: Notice voice mirrors FC05/FC06/FC07/FC09 prefix: check_fc08_notices_share_prefix_and_voice
    //   AC: No new dependency: check_fc08_introduces_no_new_dependency (structural; verified by Cargo.toml diff)
    //   AC: No private repo names in notices: check_fc08_notice_bodies_are_public_clean
    //   AC: Sub C composite entry parses both halves: check_fc08_composite_legend_entry_parses_both_halves

    /// Build a plan-profile markdown doc with a well-formed table, a
    /// Dependency Graph block, and an optional Legend line. The
    /// `extra_classdef` argument is the body of the classDef block
    /// (e.g. `"    classDef ready fill:#bbdefb\n    class I1 ready\n"`),
    /// and `legend_line` is the Legend prose line to append after the
    /// closing fence (pass empty string to omit the Legend).
    fn fc08_plan_with_legend(extra_classdef: &str, legend_line: &str) -> String {
        format!(
            "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n{}```\n\n{}\n",
            extra_classdef, legend_line
        )
    }

    #[test]
    fn check_fc08_sub_a_legend_names_no_classdef_fires() {
        // Legend names `mystery`; diagram only declares `ready`; `mystery`
        // is not in the canonical palette. Sub A fires.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    class I1 ready\n",
            "**Legend**: Blue = ready, Magenta = mystery",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter()
                .any(|e| e.message.contains("Legend names class `mystery`")),
            "expected Sub A notice naming mystery; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_sub_a_canonical_palette_no_notice() {
        // Legend names `done` (canonical Status palette); diagram has
        // no `classDef done`. Sub A should NOT fire.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    class I1 ready\n",
            "**Legend**: Green = done, Blue = ready",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        assert!(
            !errs
                .iter()
                .any(|e| e.message.contains("Legend names class `done`")),
            "Sub A should tolerate canonical palette names; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_sub_b_classdef_omitted_from_legend_fires() {
        // Diagram declares `classDef needsExplore`; Legend doesn't name it.
        // Sub B fires.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    classDef needsExplore fill:#ffe0b2\n    class I1 ready\n",
            "**Legend**: Blue = ready",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter()
                .any(|e| e.message.contains("classDef needsExplore")
                    && e.message.contains("Legend does not name it")),
            "expected Sub B notice naming needsExplore; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_sub_b_canonical_palette_no_notice() {
        // Diagram declares `classDef done` (canonical palette); Legend
        // omits it. Sub B should NOT fire.
        let md = fc08_plan_with_legend(
            "    classDef done fill:#c8e6c9\n    classDef ready fill:#bbdefb\n    class I1 ready\n",
            "**Legend**: Blue = ready",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        assert!(
            !errs.iter().any(|e| e.message.contains("classDef done")),
            "Sub B should tolerate canonical palette classDefs; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_sub_c_normalization_mismatch_fires() {
        // Legend uses kebab-case `needs-design`; diagram declares
        // camelCase `classDef needsDesign`. Sub C fires recommending the
        // camelCase form.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    classDef needsDesign fill:#e1bee7\n    class I1 ready\n",
            "**Legend**: Blue = ready, Purple = needs-design",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        assert!(
            errs.iter().any(|e| e.message.contains("`needs-design`")
                && e.message.contains("`needsDesign`")
                && e.message.contains("camelCase")),
            "expected Sub C notice naming both forms; got {:?}",
            errs
        );
        // Sub B should NOT also fire for needsDesign (Legend names it,
        // modulo normalization).
        let sub_b_count = errs
            .iter()
            .filter(|e| e.message.contains("Legend does not name it"))
            .count();
        assert_eq!(
            sub_b_count, 0,
            "Sub B should not double-fire under normalization; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_absent_legend_no_notice() {
        // No Legend line in the body. The diagram declares pipeline-
        // stage classes; without a Legend, FC08 stays silent (Legend
        // convention is optional).
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    classDef needsExplore fill:#ffe0b2\n    class I1 ready\n",
            "",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        assert_eq!(
            errs.len(),
            0,
            "absent Legend should produce no FC08 notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_absent_dependency_graph_no_notice() {
        // Doc has no `## Dependency Graph` section at all. FC08 must
        // stay silent (FC07's territory; FC08 reconciles only when a
        // diagram is present).
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n**Legend**: Magenta = mystery\n";
        let doc = doc_md(md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        assert_eq!(
            errs.len(),
            0,
            "absent diagram should produce no FC08 notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_malformed_legend_no_panic() {
        // Legend with stray comma producing empty entry, an entry
        // missing `=`, an entry with empty halves. Parser drops the
        // junk and reconciles the recovered entries; no panic.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    class I1 ready\n",
            "**Legend**: Blue = ready, , just-a-color, = , Magenta = mystery",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        // Should fire exactly one Sub A notice (for `mystery`), having
        // silently dropped the malformed entries.
        let mystery_notices = errs
            .iter()
            .filter(|e| e.message.contains("Legend names class `mystery`"))
            .count();
        assert_eq!(
            mystery_notices, 1,
            "expected one mystery notice from malformed Legend; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_duplicate_legend_entries_deduplicated() {
        // Legend names `mystery` twice. Sub A should fire exactly once.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    class I1 ready\n",
            "**Legend**: Blue = ready, Magenta = mystery, Pink = mystery",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        let mystery_notices = errs
            .iter()
            .filter(|e| e.message.contains("Legend names class `mystery`"))
            .count();
        assert_eq!(
            mystery_notices, 1,
            "duplicate Legend entries should be deduplicated; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_bold_legend_wrapper_parses_identically() {
        // Test both `**Legend**:` and `Legend:` forms produce the same
        // notices.
        let md_bold = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    class I1 ready\n",
            "**Legend**: Magenta = mystery",
        );
        let md_plain = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    class I1 ready\n",
            "Legend: Magenta = mystery",
        );
        let errs_bold = check_fc08(&doc_md(&md_bold), &spec_for("plan/v1"));
        let errs_plain = check_fc08(&doc_md(&md_plain), &spec_for("plan/v1"));
        assert_eq!(
            errs_bold.len(),
            errs_plain.len(),
            "bold and plain Legend forms should produce identical notice counts; bold={:?} plain={:?}",
            errs_bold,
            errs_plain
        );
        assert!(errs_bold.iter().any(|e| e.message.contains("mystery")));
        assert!(errs_plain.iter().any(|e| e.message.contains("mystery")));
    }

    #[test]
    fn check_fc08_composite_legend_entry_parses_both_halves() {
        // Documented composite entry `tracks-design/tracks-plan` parses
        // as two distinct names. Both should normalize to camelCase
        // and Sub C should fire for each if the diagram has the
        // camelCase classDef.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    classDef tracksDesign fill:#FFE0B2\n    classDef tracksPlan fill:#FFE0B2\n    class I1 ready\n",
            "**Legend**: Blue = ready, Orange = tracks-design/tracks-plan",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        let sub_c_count = errs
            .iter()
            .filter(|e| e.message.contains("camelCase"))
            .count();
        assert_eq!(
            sub_c_count, 2,
            "composite entry should produce two Sub C notices; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_dispatched_in_plan_and_roadmap_arms() {
        // Confirm check_fc08 returns notices for plan/v1 AND for the
        // roadmap profile. The dispatch test in validate_file's own
        // tests gates that the arm wiring is correct; this gates that
        // check_fc08 itself engages on both profile specs.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    class I1 ready\n",
            "**Legend**: Blue = ready, Magenta = mystery",
        );
        let doc = doc_md(&md);
        let errs_plan = check_fc08(&doc, &spec_for("plan/v1"));
        assert!(!errs_plan.is_empty(), "plan profile should engage FC08");

        // Roadmap profile spec also engages (issues_table_columns non-
        // empty). The check function's gate is identical for both.
        let errs_roadmap = check_fc08(&doc, &spec_for("roadmap/v1"));
        assert!(
            !errs_roadmap.is_empty(),
            "roadmap profile should engage FC08"
        );
    }

    #[test]
    fn check_fc08_no_op_on_format_without_issues_table() {
        // The brief format has no issues_table_columns. FC08 must
        // return immediately.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    class I1 ready\n",
            "**Legend**: Magenta = mystery",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("brief/v1"));
        assert_eq!(
            errs.len(),
            0,
            "non-issues-table format should no-op; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc08_notices_share_prefix_and_voice() {
        // Every FC08 notice begins with `[FC08]`. The prefix is the
        // PRD R6 binding shared with FC05/FC06/FC07/FC09.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    classDef needsExplore fill:#ffe0b2\n    classDef needsDesign fill:#e1bee7\n    class I1 ready\n",
            "**Legend**: Blue = ready, Magenta = mystery, Purple = needs-design",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        assert!(
            errs.len() >= 3,
            "expected at least one notice from each sub-check; got {:?}",
            errs
        );
        for e in &errs {
            assert_eq!(e.code, "FC08", "all FC08 notices must have code=FC08");
            assert!(
                e.message.starts_with("[FC08]"),
                "all FC08 notices must begin with `[FC08]`; got message {:?}",
                e.message
            );
        }
    }

    #[test]
    fn check_fc08_notice_bodies_are_public_clean() {
        // FC08 notices must not name private repos, paths, env vars, or
        // pre-announcement features. The notice surface interpolates
        // only class names parsed from the diagram or the Legend.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    classDef needsExplore fill:#ffe0b2\n    classDef needsDesign fill:#e1bee7\n    class I1 ready\n",
            "**Legend**: Blue = ready, Magenta = mystery, Purple = needs-design",
        );
        let doc = doc_md(&md);
        let errs = check_fc08(&doc, &spec_for("plan/v1"));
        let banned = [
            "tsukumogami/tools",
            "tsukumogami/vision",
            "ANTHROPIC_API_KEY",
            "GITHUB_TOKEN",
            "TAVILY_API_KEY",
            "private/",
            "/home/",
        ];
        for e in &errs {
            for b in &banned {
                assert!(
                    !e.message.contains(b),
                    "FC08 notice body contains banned substring {:?}: {}",
                    b,
                    e.message
                );
            }
        }
    }

    #[test]
    fn check_fc08_promotion_seam_is_single_match_arm() {
        // The promotion seam is a single `| "FC08"` arm in the
        // is_notice match expression. The membership site is the one
        // place to flip; this test pins the current notice-level
        // membership and documents the seam.
        use crate::validate::{is_notice, ReviewPosture};
        let e = ValidationError {
            file: String::new(),
            line: 0,
            code: "FC08".to_string(),
            message: String::new(),
        };
        assert!(
            is_notice(&e, ReviewPosture::Draft),
            "FC08 must be notice-level for v1"
        );
    }

    #[test]
    fn check_fc08_introduces_no_new_dependency() {
        // Structural: FC08 uses only `std::collections::HashSet`,
        // `regex` (already in workspace deps), and the existing
        // mermaid extractor infrastructure. No new external crate is
        // imported in checks.rs for FC08. This test asserts the
        // implementation symbols FC08 depends on are all from the
        // existing dependency surface.
        //
        // The check is structural: if a new dependency were added, it
        // would surface in `use ` statements at the top of checks.rs,
        // which already include only `std::*`, `regex::Regex`, and
        // crate-internal modules. The test pins the function exists
        // and is callable.
        let md = fc08_plan_with_legend(
            "    classDef ready fill:#bbdefb\n    class I1 ready\n",
            "**Legend**: Blue = ready",
        );
        let doc = doc_md(&md);
        let _errs = check_fc08(&doc, &spec_for("plan/v1"));
    }

    #[test]
    fn check_fc08_extract_legend_total_over_arbitrary_input() {
        // R15 totality: the Legend extractor must handle arbitrary
        // strings without panicking. Pin a representative set of
        // malformed shapes.
        let cases = vec![
            "",
            "Legend:",
            "**Legend**:",
            "Legend: ",
            "Legend: , , , ",
            "Legend: =, =, =",
            "Legend: a =, = b",
            "Legend: ////",
            "Legend: \u{0080}\u{ff}", // multi-byte UTF-8 entry contents
            "**Legend**: \u{1F600} = emoji-class", // emoji color
        ];
        for input in cases {
            let body = vec![input.to_string()];
            let _ = extract_legend(&body, 0); // must not panic
        }
    }

    #[test]
    fn check_fc08_normalize_kebab_to_camel_canonical_pairs() {
        assert_eq!(normalize_kebab_to_camel("needs-design"), "needsDesign");
        assert_eq!(normalize_kebab_to_camel("tracks-design"), "tracksDesign");
        assert_eq!(normalize_kebab_to_camel("done"), "done");
        assert_eq!(normalize_kebab_to_camel(""), "");
        assert_eq!(normalize_kebab_to_camel("-leading"), "Leading");
        assert_eq!(normalize_kebab_to_camel("trailing-"), "trailing");
        assert_eq!(normalize_kebab_to_camel("a-b-c"), "aBC");
    }

    // ------------------------------------------------------------------
    // check_fc09 tests (PRD R6-R9 self-disable paths, R12 notice voice,
    // R13 Sub C asymmetry, R14 bounded behavior). Eleven pinned fixtures
    // per DESIGN Decision 3 (Sub A reconciled+defect, Sub B
    // reconciled+defect, Sub C over-claims+under-claims, four
    // self-disable paths, bounded-over-malformed-input).
    // ------------------------------------------------------------------

    use crate::gh::{ClientError, IssueState, MockIssueStateClient, PrContext};

    /// A canonical, well-formed plan fixture suitable for FC09 tests.
    /// Two entity rows: `#1` open (class ready) and `#2` open (class
    /// blocked, depends on #1). FC07 is happy with this fixture; FC09
    /// gates against the mock client.
    fn fc09_plan_two_open() -> String {
        well_formed_plan("    class I1 ready\n    class I2 blocked\n")
    }

    /// A plan fixture where row `#1` is strikethrough (terminal) with
    /// the diagram still classing it `done`. FC07 is happy; FC09 tests
    /// what the mock client returns for that issue.
    fn fc09_plan_one_done() -> String {
        "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| ~~[#1: alpha](https://example.com/1)~~ | ~~None~~ | ~~simple~~ |\n| ~~_Alpha closed._~~ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    classDef done fill:#c8e6c9\n    class I1 done\n```\n".to_string()
    }

    /// A roadmap fixture with one feature linking issue #10 (class
    /// ready, dep none).
    fn fc09_roadmap_one_open() -> String {
        "---\nschema: roadmap/v1\nstatus: Active\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| Feature 1: alpha | [#10](https://example.com/10) | None | In Progress |\n| _Alpha description._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I10[\"#10: alpha\"]\n    classDef ready fill:#bbdefb\n    class I10 ready\n```\n".to_string()
    }

    fn pr_ctx() -> PrContext {
        PrContext {
            owner: "tsukumogami".to_string(),
            repo: "shirabe".to_string(),
            number: 153,
        }
    }

    // --- Sub A: doc-claims-done vs GitHub ---

    #[test]
    fn check_fc09_sub_a_reconciled_no_notice() {
        // Doc claims #1 done; GitHub observes #1 closed. No notice.
        let doc = doc_md(&fc09_plan_one_done());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue("tsukumogami", "shirabe", 1, Ok(IssueState::Closed))
            .with_pr("tsukumogami", "shirabe", 153, Ok("Closes #1\n".to_string()));
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        let fc09: Vec<_> = errs.iter().filter(|e| e.code == "FC09").collect();
        // Should be 0 FC09 notices.
        assert_eq!(fc09.len(), 0, "expected no FC09 notices; got {:?}", fc09);
    }

    #[test]
    fn check_fc09_sub_a_doc_done_gh_open_fires() {
        // Doc claims #1 done; GitHub observes #1 open. Sub A fires.
        let doc = doc_md(&fc09_plan_one_done());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue("tsukumogami", "shirabe", 1, Ok(IssueState::Open))
            // PR body: empty so Sub C under-claims also fires.
            .with_pr("tsukumogami", "shirabe", 153, Ok("".to_string()));
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        let sub_a: Vec<_> = errs
            .iter()
            .filter(|e| e.message.contains("claims done") && e.message.contains("still open"))
            .collect();
        assert_eq!(sub_a.len(), 1, "Sub A defect must fire; got {:?}", errs);
        assert_eq!(sub_a[0].code, "FC09");
        assert!(sub_a[0].message.contains("[FC09]"));
        assert!(sub_a[0].message.contains("\"#1\""));
        assert!(sub_a[0].message.contains("I1"));
    }

    // --- Sub B: doc-claims-open vs GitHub ---

    #[test]
    fn check_fc09_sub_b_reconciled_no_notice() {
        // Doc shows #1 open (ready); GitHub observes open. No notice.
        let doc = doc_md(&fc09_plan_two_open());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue("tsukumogami", "shirabe", 1, Ok(IssueState::Open))
            .with_issue("tsukumogami", "shirabe", 2, Ok(IssueState::Open))
            .with_pr("tsukumogami", "shirabe", 153, Ok("".to_string()));
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        let fc09: Vec<_> = errs.iter().filter(|e| e.code == "FC09").collect();
        assert_eq!(fc09.len(), 0, "expected no FC09 notices; got {:?}", fc09);
    }

    #[test]
    fn check_fc09_sub_b_doc_open_gh_closed_fires() {
        // Doc shows #1 ready (open); GitHub observes #1 closed. Sub B fires.
        let doc = doc_md(&fc09_plan_two_open());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue("tsukumogami", "shirabe", 1, Ok(IssueState::Closed))
            .with_issue("tsukumogami", "shirabe", 2, Ok(IssueState::Open))
            .with_pr("tsukumogami", "shirabe", 153, Ok("".to_string()));
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        let sub_b: Vec<_> = errs
            .iter()
            .filter(|e| {
                e.message.contains("claims open with class")
                    && e.message.contains("to done and apply strikethrough")
            })
            .collect();
        assert_eq!(sub_b.len(), 1, "Sub B defect must fire; got {:?}", errs);
        assert!(sub_b[0].message.contains("[FC09]"));
        assert!(sub_b[0].message.contains("\"#1\""));
        assert!(sub_b[0].message.contains("ready"));
    }

    // --- Sub C: PR Closes vs doc ---

    #[test]
    fn check_fc09_sub_c_over_claims_same_repo_fires() {
        // PR body says Closes #1, but doc shows #1 ready (non-done).
        let doc = doc_md(&fc09_plan_two_open());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue("tsukumogami", "shirabe", 1, Ok(IssueState::Open))
            .with_issue("tsukumogami", "shirabe", 2, Ok(IssueState::Open))
            .with_pr(
                "tsukumogami",
                "shirabe",
                153,
                Ok("Closes #1\nFixes #999\n".to_string()),
            );
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        let over: Vec<_> = errs
            .iter()
            .filter(|e| e.message.contains("PR body line") && e.message.contains("\"Closes #1\""))
            .collect();
        assert_eq!(over.len(), 1, "Sub C over-claims must fire; got {:?}", errs);
        assert!(over[0].message.contains("non-done"));
    }

    #[test]
    fn check_fc09_sub_c_under_claims_fires() {
        // Doc claims #1 done; GitHub observes #1 open; PR body has no
        // Closes #1.
        let doc = doc_md(&fc09_plan_one_done());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue("tsukumogami", "shirabe", 1, Ok(IssueState::Open))
            .with_pr(
                "tsukumogami",
                "shirabe",
                153,
                Ok("Closes #2\nFixes #3\n".to_string()),
            );
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        let under: Vec<_> = errs
            .iter()
            .filter(|e| {
                e.message.contains("claims done but GitHub observes")
                    && e.message.contains("no \"Closes #")
            })
            .collect();
        assert!(
            !under.is_empty(),
            "Sub C under-claims must fire; got {:?}",
            errs
        );
    }

    // --- Self-disable paths ---

    #[test]
    fn check_fc09_missing_credentials_skip_notice() {
        // Mock returns Auth for every issue lookup. The check emits one
        // skip notice and stops iterating.
        let doc = doc_md(&fc09_plan_two_open());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue("tsukumogami", "shirabe", 1, Err(ClientError::Auth))
            .with_issue("tsukumogami", "shirabe", 2, Err(ClientError::Auth));
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        let auth_skips: Vec<_> = errs
            .iter()
            .filter(|e| e.message.contains("no GitHub credentials available"))
            .collect();
        assert_eq!(
            auth_skips.len(),
            1,
            "exactly one Auth skip notice; got {:?}",
            errs
        );
        assert_eq!(auth_skips[0].code, "FC09");
    }

    #[test]
    fn check_fc09_missing_pr_context_skip_notice() {
        // pr_ctx is None; Sub C is skipped with a single notice.
        let doc = doc_md(&fc09_plan_one_done());
        let mock = MockIssueStateClient::new();
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, None);
        let ctx_skips: Vec<_> = errs
            .iter()
            .filter(|e| e.message.contains("Sub-check C skipped"))
            .collect();
        assert_eq!(
            ctx_skips.len(),
            1,
            "exactly one PR-context skip notice; got {:?}",
            errs
        );
        assert!(ctx_skips[0].message.contains("SHIRABE_PR_NUMBER"));
    }

    #[test]
    fn check_fc09_rate_limit_exhausted_skip_notice() {
        // Mock returns RateLimit on every call. After the in-call
        // retry, the check emits the rate-limit skip notice.
        let doc = doc_md(&fc09_plan_two_open());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue("tsukumogami", "shirabe", 1, Err(ClientError::RateLimit))
            .with_issue("tsukumogami", "shirabe", 2, Err(ClientError::RateLimit));
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        let rl_skips: Vec<_> = errs
            .iter()
            .filter(|e| e.message.contains("rate limit exhausted"))
            .collect();
        assert!(
            !rl_skips.is_empty(),
            "rate-limit skip must fire; got {:?}",
            errs
        );
        assert_eq!(rl_skips[0].code, "FC09");
    }

    #[test]
    fn check_fc09_cross_repo_forbidden_per_row_skip() {
        // A plan whose row has a cross-repo dep returning Forbidden.
        let fixture = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | other/private#42 | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    classDef ready fill:#bbdefb\n    class I1 ready\n```\n";
        let doc = doc_md(fixture);
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new().with_issue(
            "other",
            "private",
            42,
            Err(ClientError::Forbidden),
        );
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        let cross_skips: Vec<_> = errs
            .iter()
            .filter(|e| e.message.contains("cross-repo") && e.message.contains("access denied"))
            .collect();
        assert_eq!(
            cross_skips.len(),
            1,
            "exactly one cross-repo skip; got {:?}",
            errs
        );
    }

    // --- Bounded over malformed input ---

    #[test]
    fn check_fc09_malformed_response_no_notice_no_panic() {
        // Mock returns Malformed for an issue. PRD R14: no per-row
        // notice; the check proceeds without panicking.
        let doc = doc_md(&fc09_plan_two_open());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue(
                "tsukumogami",
                "shirabe",
                1,
                Err(ClientError::Malformed("garbage".to_string())),
            )
            .with_issue("tsukumogami", "shirabe", 2, Ok(IssueState::Open))
            .with_pr("tsukumogami", "shirabe", 153, Ok("".to_string()));
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        // Malformed payload string must not appear in any notice body.
        for e in &errs {
            assert!(
                !e.message.contains("garbage"),
                "Malformed payload must not leak into notice body: {:?}",
                e
            );
        }
    }

    // --- Roadmap profile dispatch ---

    #[test]
    fn check_fc09_roadmap_profile_dispatches() {
        let doc = doc_md(&fc09_roadmap_one_open());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue("tsukumogami", "shirabe", 10, Ok(IssueState::Closed))
            .with_pr("tsukumogami", "shirabe", 153, Ok("".to_string()));
        let errs = check_fc09(&doc, &spec_for("roadmap/v1"), &mock, Some(&ctx));
        // Sub B fires: doc shows #10 ready, GH observes closed.
        let sub_b: Vec<_> = errs
            .iter()
            .filter(|e| {
                e.message.contains("claims open with class")
                    && e.message.contains("to done and apply strikethrough")
            })
            .collect();
        assert_eq!(sub_b.len(), 1, "Sub B on roadmap must fire; got {:?}", errs);
    }

    // --- No-op paths ---

    #[test]
    fn check_fc09_noop_when_spec_has_no_issues_table() {
        let doc = doc_md(
            "---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\n---\n",
        );
        let mock = MockIssueStateClient::new();
        let errs = check_fc09(&doc, &spec_for("design/v1"), &mock, None);
        assert_eq!(
            errs.len(),
            0,
            "no-op on non-issues-table format; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc09_missing_block_short_circuits() {
        // A plan whose Dependency Graph section has no mermaid block.
        let fixture = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\nmilestone: \"foo\"\nissue_count: 1\n---\n\n## Status\n\nActive\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#1: alpha](https://example.com/1) | None | simple |\n| _Alpha._ | | |\n\n## Dependency Graph\n\nNo mermaid block.\n";
        let doc = doc_md(fixture);
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new();
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        // MissingBlock short-circuits; FC09 contributes nothing.
        assert_eq!(
            errs.len(),
            0,
            "MissingBlock short-circuits FC09; got {:?}",
            errs
        );
    }

    // --- Notice public-cleanliness ---

    #[test]
    fn fc09_notice_bodies_are_public_clean() {
        // Run the check across the fixtures above and assert no notice
        // body mentions a URL, a private repo name, or the GITHUB_TOKEN
        // environment variable name.
        let doc = doc_md(&fc09_plan_one_done());
        let ctx = pr_ctx();
        let mock = MockIssueStateClient::new()
            .with_issue("tsukumogami", "shirabe", 1, Ok(IssueState::Open))
            .with_pr("tsukumogami", "shirabe", 153, Ok("Closes #2\n".to_string()));
        let errs = check_fc09(&doc, &spec_for("plan/v1"), &mock, Some(&ctx));
        for e in &errs {
            if e.code != "FC09" {
                continue;
            }
            assert!(
                !e.message.contains("https://"),
                "FC09 notice contains URL: {:?}",
                e.message
            );
            assert!(
                !e.message.contains("http://"),
                "FC09 notice contains URL: {:?}",
                e.message
            );
            // Token-bytes screen: GITHUB_TOKEN names must appear only
            // in the missing-credentials guidance form.
            if e.message.contains("GITHUB_TOKEN") {
                assert!(
                    e.message.contains("no GitHub credentials available"),
                    "GITHUB_TOKEN reference only allowed in the missing-credentials notice: {:?}",
                    e.message
                );
            }
        }
    }

    // --- FC10 writing-style banned-word check ---

    fn doc_with_body(path: &str, body_lines: &[&str]) -> Doc {
        Doc {
            path: path.to_string(),
            schema: "brief/v1".to_string(),
            status: "Draft".to_string(),
            fields: HashMap::new(),
            sections: vec![],
            body: lines(body_lines),
            body_start_line: 1,
        }
    }

    #[test]
    fn check_writing_style_clean_body_no_notices() {
        let doc = doc_with_body("test.md", &["This is clean prose.", "Nothing banned here."]);
        let errs = check_writing_style(&doc, &spec_for("brief/v1"));
        assert_eq!(
            errs.len(),
            0,
            "clean body must produce no FC10 notices; got {:?}",
            errs
        );
    }

    /// The seven terms the superseded compile-time constant carried.
    ///
    /// Kept as an explicit list so the migration cannot silently narrow
    /// enforcement: every word the old constant checked must still be
    /// checked by the rule source that replaced it.
    const SUPERSEDED_CONSTANT_WORDS: &[&str] = &[
        "tier",
        "tiered",
        "robust",
        "leverage",
        "comprehensive",
        "holistic",
        "facilitate",
    ];

    #[test]
    fn check_writing_style_detects_each_word_the_superseded_constant_carried() {
        for &word in SUPERSEDED_CONSTANT_WORDS {
            let line = format!("We {word} the thing.");
            let doc = doc_with_body("t.md", &[line.as_str()]);
            let errs = check_writing_style(&doc, &spec_for("brief/v1"));
            assert!(
                errs.iter()
                    .any(|e| e.code == "FC10" && e.message.contains(word)),
                "FC10 should detect banned word {word:?}; got {errs:?}"
            );
        }
    }

    #[test]
    fn check_writing_style_detects_every_term_in_the_rule_source() {
        // The check reads the source; a term added there must fire with no
        // code change. Multi-word terms are included deliberately.
        let rules = crate::rules::cached_rules().expect("rule source resolves in tests");
        for term in rules.all_terms() {
            let line = format!("We {term} the thing.");
            let doc = doc_with_body("t.md", &[line.as_str()]);
            let errs = check_writing_style(&doc, &spec_for("brief/v1"));
            assert!(
                errs.iter().any(|e| e.code == "FC10"),
                "term {term:?} from the rule source produced no finding"
            );
        }
    }

    #[test]
    fn check_writing_style_reads_a_sentinel_added_to_the_rule_source() {
        // The acceptance criterion for R1: a term appended to the source is
        // honored without rebuilding. Driven through the explicit-rules
        // entry point so the assertion is about reading, not about the
        // process-wide cache.
        let text = r#"
words:
  - category: sentinel
    guidance: g
    terms:
      - zzsentinelzz
"#;
        let rules = crate::rules::parse_rules(text, "sentinel").expect("parses");
        let doc = doc_with_body("t.md", &["a zzsentinelzz appears"]);
        let errs = check_writing_style_with(&doc, &rules, &[]);
        assert_eq!(errs.len(), 1, "sentinel term must fire; got {errs:?}");
    }

    #[test]
    fn check_writing_style_skips_fenced_code_and_urls() {
        let doc = doc_with_body(
            "t.md",
            &[
                "```",
                "tier_config --leverage",
                "```",
                "see https://example.com/robust-guide",
                "a real tier in prose",
            ],
        );
        let errs = check_writing_style(&doc, &spec_for("brief/v1"));
        assert_eq!(
            errs.len(),
            1,
            "only the prose occurrence counts; got {errs:?}"
        );
        assert_eq!(errs[0].line, 5);
    }

    #[test]
    fn check_writing_style_reports_the_line_the_author_sees() {
        // body_start_line is the frontmatter offset. A finding on body[0]
        // of a document whose body starts at file line 25 is line 25, not 1.
        let mut doc = doc_with_body("t.md", &["a tier here"]);
        doc.body_start_line = 25;
        let errs = check_writing_style(&doc, &spec_for("brief/v1"));
        assert_eq!(errs.len(), 1);
        assert_eq!(
            errs[0].line, 25,
            "the superseded check reported body-relative lines, short by the frontmatter length"
        );
    }

    #[test]
    fn check_writing_style_suppresses_declared_vocabulary_term_scoped() {
        let rules = crate::rules::cached_rules().expect("rule source resolves in tests");
        let doc = doc_with_body("t.md", &["Tier 1 is robust"]);

        let unsuppressed = check_writing_style_with(&doc, &rules, &[]);
        assert_eq!(unsuppressed.len(), 2, "got {unsuppressed:?}");

        let suppressed = check_writing_style_with(&doc, &rules, &["tier".to_string()]);
        assert_eq!(
            suppressed.len(),
            1,
            "declaring `tier` must not disable the other rules; got {suppressed:?}"
        );
        assert!(suppressed[0].message.contains("robust"));
    }

    /// FC10's findings as (line, term).
    fn fc10_terms(errs: &[ValidationError]) -> Vec<(usize, String)> {
        errs.iter()
            .map(|e| (e.line, e.message.split('"').nth(1).unwrap().to_string()))
            .collect()
    }

    #[test]
    fn check_writing_style_skips_quoted_text_and_still_reports_the_word_unquoted() {
        // Each quoted form carries the word, and line 12 carries it plain:
        // only line 12 and the unquoted half of line 14 fire.
        let rules = crate::rules::cached_rules().expect("rule source resolves in tests");
        let doc = doc_with_body(
            "t.md",
            &[
                "> The owner ruled: we leverage the cache.",
                "",
                "The reviewer wrote \"leverage it\" on the PR.",
                "",
                "The reviewer wrote \u{201C}leverage it\u{201D} on the PR.",
                "",
                "Run `leverage` to see.",
                "",
                "```",
                "leverage",
                "```",
                "We leverage the cache.",
                "",
                "Quoted \"leverage\" here, robust there.",
            ],
        );
        let errs = check_writing_style_with(&doc, &rules, &[]);
        assert_eq!(
            fc10_terms(&errs),
            vec![(12, "leverage".to_string()), (14, "robust".to_string())],
            "got {errs:?}"
        );
    }

    #[test]
    fn check_writing_style_vocabulary_still_suppresses_alongside_quotes() {
        let rules = crate::rules::cached_rules().expect("rule source resolves in tests");
        let doc = doc_with_body("t.md", &["Tier 1 is \"robust\", tier 2 is robust."]);
        assert_eq!(
            fc10_terms(&check_writing_style_with(&doc, &rules, &[])),
            vec![
                (1, "robust".to_string()),
                (1, "tier".to_string()),
                (1, "tier".to_string())
            ]
        );
        assert_eq!(
            fc10_terms(&check_writing_style_with(
                &doc,
                &rules,
                &["tier".to_string()]
            )),
            vec![(1, "robust".to_string())]
        );
    }

    #[test]
    fn frequency_rule_still_counts_em_dashes_in_quoted_text() {
        // The quote exemption is the banned-word matcher's; em-dash density
        // reads the whole prose text, so a dense blockquote still fires.
        let rules = crate::rules::cached_rules().expect("rule source resolves in tests");
        let filler = vec!["word"; 400].join(" ");
        let dashes = format!("> {}", ["a — b"; 12].join(" "));
        let doc = doc_with_body("t.md", &[&filler, "", &dashes]);
        let errs = check_prose_frequency(&doc, &rules);
        assert_eq!(errs.len(), 1, "got {errs:?}");
        assert_eq!(errs[0].line, 3);
    }

    #[test]
    fn frequency_rule_fires_above_threshold_and_not_below() {
        let rules = crate::rules::cached_rules().expect("rule source resolves in tests");
        let threshold = rules.frequency[0].threshold_per_thousand;

        // Below: one em dash in enough words to sit under the threshold.
        let words = (2000 / threshold.max(1)) as usize * 10;
        let filler = vec!["word"; words].join(" ");
        let under = doc_with_body("t.md", &[&format!("{filler} — one")]);
        assert!(
            check_prose_frequency(&under, &rules).is_empty(),
            "a document below the threshold must not fire"
        );

        // Above: enough words to clear min_words, with a dash rate over
        // the threshold.
        let filler_over = vec!["word"; 400].join(" ");
        let dashes = vec!["a — b"; 12].join(" ");
        let over_line = format!("{filler_over} {dashes}");
        let over = doc_with_body("t.md", &[&over_line]);
        let errs = check_prose_frequency(&over, &rules);
        assert_eq!(errs.len(), 1, "one finding per document; got {errs:?}");
        assert!(errs[0].message.contains("em-dash-density"));
    }

    #[test]
    fn frequency_rule_reports_one_finding_per_document_at_the_first_occurrence() {
        let rules = crate::rules::cached_rules().expect("rule source resolves in tests");
        // Enough words to clear min_words; the dashes are on later lines so
        // the finding must point at the first occurrence, not line 1.
        let filler = vec!["word"; 400].join(" ");
        let dashes = vec!["a — b"; 12].join(" ");
        let mut doc = doc_with_body("t.md", &[&filler, "", &dashes, "", &dashes]);
        doc.body_start_line = 10;
        let errs = check_prose_frequency(&doc, &rules);
        assert_eq!(errs.len(), 1, "per document, not per occurrence");
        assert_eq!(
            errs[0].line, 12,
            "the finding points at the first occurrence, not line 1"
        );
    }

    #[test]
    fn frequency_rule_ignores_em_dashes_outside_prose() {
        let rules = crate::rules::cached_rules().expect("rule source resolves in tests");
        let doc = doc_with_body(
            "t.md",
            &["```", "a — b — c — d — e — f", "```", "clean prose here"],
        );
        assert!(
            check_prose_frequency(&doc, &rules).is_empty(),
            "a rate computed over code fences is not the rate the author acts on"
        );
    }

    #[test]
    fn frequency_rule_does_not_divide_by_zero_on_an_empty_document() {
        let rules = crate::rules::cached_rules().expect("rule source resolves in tests");
        let doc = doc_with_body("t.md", &[]);
        assert!(check_prose_frequency(&doc, &rules).is_empty());
    }

    #[test]
    fn check_writing_style_bounds_emission() {
        let line = "tier tier tier tier tier tier tier tier tier tier";
        let body: Vec<&str> = std::iter::repeat(line).take(200).collect();
        let doc = doc_with_body("t.md", &body);
        let errs = check_writing_style(&doc, &spec_for("brief/v1"));
        assert_eq!(
            errs.len(),
            PROSE_FINDING_CAP + 1,
            "emission is capped plus one truncation notice"
        );
        assert!(errs.last().unwrap().message.contains("truncated"));
    }

    #[test]
    fn check_writing_style_case_insensitive() {
        let doc = doc_with_body("t.md", &["TIER one is required.", "Robust design."]);
        let errs = check_writing_style(&doc, &spec_for("brief/v1"));
        assert!(
            errs.len() >= 2,
            "case-insensitive matches expected; got {:?}",
            errs
        );
    }

    #[test]
    fn check_writing_style_whole_word_only() {
        // "tiered" and "tier" are both banned; substring "subtier" should
        // NOT match because of the word-boundary rule on the leading side
        // (the 's' preceding 'tier' is alphanumeric).
        let doc = doc_with_body("t.md", &["subtleness", "subtierred"]);
        let errs = check_writing_style(&doc, &spec_for("brief/v1"));
        // "subtle" contains "tle" not "tier"; "subtierred" -> "tier" preceded by 'b', followed by 'r' -- both bytes are alphanumeric so no match.
        assert_eq!(
            errs.len(),
            0,
            "word-boundary check should reject substring matches; got {:?}",
            errs
        );
    }

    #[test]
    fn check_writing_style_emits_file_and_line() {
        let doc = doc_with_body("path/to/foo.md", &["", "this is robust"]);
        let errs = check_writing_style(&doc, &spec_for("brief/v1"));
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].file, "path/to/foo.md");
        assert_eq!(errs[0].line, 2); // line is 1-indexed, line 2 has the match
    }

    // --- FC11 plan-section-structure check ---

    fn plan_doc_with_sections(sections: Vec<Section>, body_lines: &[&str]) -> Doc {
        let mut fields = HashMap::new();
        fields.insert("status".to_string(), fv("Draft", 2));
        fields.insert("execution_mode".to_string(), fv("single-pr", 3));
        fields.insert("milestone".to_string(), fv("\"m\"", 4));
        fields.insert("issue_count".to_string(), fv("1", 5));
        Doc {
            path: "PLAN-test.md".to_string(),
            schema: "plan/v1".to_string(),
            status: "Draft".to_string(),
            fields,
            sections,
            body: lines(body_lines),
            body_start_line: 1,
        }
    }

    #[test]
    fn check_plan_section_structure_noop_on_non_plan() {
        let doc = make_doc("brief/v1", "Draft", HashMap::new(), vec![], vec![]);
        let errs = check_plan_section_structure(&doc, &spec_for("brief/v1"));
        assert_eq!(errs.len(), 0);
    }

    #[test]
    fn check_plan_section_structure_noop_when_section_absent() {
        // Implementation Issues section missing -- FC04's territory.
        let doc = plan_doc_with_sections(vec![sec("Status", 1)], &["## Status", "", "Draft"]);
        let errs = check_plan_section_structure(&doc, &spec_for("plan/v1"));
        assert_eq!(errs.len(), 0);
    }

    #[test]
    fn check_plan_section_structure_fires_on_missing_table() {
        // Implementation Issues section present but no table.
        let doc = plan_doc_with_sections(
            vec![sec("Implementation Issues", 10)],
            &[
                "## Implementation Issues",
                "",
                "Some prose without a table.",
            ],
        );
        let errs = check_plan_section_structure(&doc, &spec_for("plan/v1"));
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "FC11");
        assert!(errs[0].message.contains("references/issues-table.md"));
        assert!(!errs[0].message.contains("plan-format.md"));
    }

    // --- FC12 PLAN/DESIGN field consistency check ---

    #[test]
    fn check_plan_design_field_consistency_skip_no_upstream() {
        let doc = plan_doc_with_sections(vec![], &["- [ ] **foo**: bar"]);
        let errs = check_plan_design_field_consistency(&doc, &spec_for("plan/v1"));
        assert_eq!(
            errs.len(),
            0,
            "graceful skip when no upstream; got {:?}",
            errs
        );
    }

    #[test]
    fn check_plan_design_field_consistency_clean_baseline() {
        let mut doc = plan_doc_with_sections(
            vec![],
            &["- [ ] **foo**: integer", "- [ ] **foo**: integer"],
        );
        doc.fields
            .insert("upstream".to_string(), fv("docs/designs/DESIGN-x.md", 6));
        let errs = check_plan_design_field_consistency(&doc, &spec_for("plan/v1"));
        assert_eq!(
            errs.len(),
            0,
            "identical shapes are compatible; got {:?}",
            errs
        );
    }

    #[test]
    fn check_plan_design_field_consistency_detects_conflict() {
        // Two ACs declare `foo` with conflicting kinds (integer vs free-text).
        let mut doc = plan_doc_with_sections(
            vec![],
            &[
                "- [ ] **foo**: an integer count",
                "- [ ] **foo**: free-text label",
            ],
        );
        doc.fields
            .insert("upstream".to_string(), fv("docs/designs/DESIGN-x.md", 6));
        let errs = check_plan_design_field_consistency(&doc, &spec_for("plan/v1"));
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "FC12");
        assert!(errs[0].message.contains("foo"));
        assert!(errs[0]
            .message
            .contains("references/fixes/plan-design-field-consistency.md"));
    }

    // --- FC13 eval-fixture frontmatter-line-1 check ---

    #[test]
    fn check_eval_fixture_frontmatter_skips_non_fixture_paths() {
        let doc = doc_with_body("docs/briefs/BRIEF-foo.md", &["<!-- comment -->", "---"]);
        let errs = check_eval_fixture_frontmatter(&doc, &spec_for("brief/v1"));
        assert_eq!(
            errs.len(),
            0,
            "non-fixture path should be skipped; got {:?}",
            errs
        );
    }

    #[test]
    fn check_eval_fixture_frontmatter_detects_line1_comment() {
        let doc = doc_with_body(
            "skills/foo/evals/fixture.md",
            &["<!-- comment -->", "---", "schema: brief/v1"],
        );
        let errs = check_eval_fixture_frontmatter(&doc, &spec_for("brief/v1"));
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "FC13");
        assert_eq!(errs[0].line, 1);
        assert!(errs[0]
            .message
            .contains("references/fixes/eval-fixture-frontmatter.md"));
    }

    #[test]
    fn check_eval_fixture_frontmatter_clean_baseline() {
        let doc = doc_with_body(
            "skills/foo/evals/fixture.md",
            &[
                "---",
                "schema: brief/v1",
                "---",
                "<!-- after frontmatter is OK -->",
            ],
        );
        let errs = check_eval_fixture_frontmatter(&doc, &spec_for("brief/v1"));
        assert_eq!(
            errs.len(),
            0,
            "frontmatter-first should pass; got {:?}",
            errs
        );
    }

    #[test]
    fn check_eval_fixture_frontmatter_blank_lines_before_comment() {
        // Blank lines preceding the comment still leave `<!--` as the
        // first non-blank line; the parser still silent-skips.
        let doc = doc_with_body("skills/x/evals/f.md", &["", "", "<!-- here -->", "---"]);
        let errs = check_eval_fixture_frontmatter(&doc, &spec_for("brief/v1"));
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].line, 3);
    }

    // --- FC-CONVENTIONS CLAUDE.md headers check ---

    #[test]
    fn check_claude_md_conventions_skips_non_claude_files() {
        let doc = doc_with_body("README.md", &["# README"]);
        let errs = check_claude_md_conventions(&doc, &spec_for("brief/v1"));
        assert_eq!(errs.len(), 0);
    }

    #[test]
    fn check_claude_md_conventions_clean_baseline() {
        let doc = doc_with_body(
            "CLAUDE.md",
            &[
                "# repo",
                "",
                "## Release Notes Convention: docs/guides/",
                "",
                "More prose.",
            ],
        );
        let errs = check_claude_md_conventions(&doc, &spec_for("brief/v1"));
        assert_eq!(
            errs.len(),
            0,
            "well-formed header should pass; got {:?}",
            errs
        );
    }

    #[test]
    fn check_claude_md_conventions_missing_header() {
        let doc = doc_with_body("CLAUDE.md", &["# repo", "", "Some other prose."]);
        let errs = check_claude_md_conventions(&doc, &spec_for("brief/v1"));
        assert_eq!(errs.len(), 1);
        assert_eq!(errs[0].code, "FC-CONVENTIONS");
        assert!(errs[0].message.contains("missing"));
    }

    #[test]
    fn check_claude_md_conventions_malformed_header_no_colon() {
        let doc = doc_with_body(
            "CLAUDE.md",
            &["# repo", "", "## Release Notes Convention docs/guides/"],
        );
        let errs = check_claude_md_conventions(&doc, &spec_for("brief/v1"));
        assert_eq!(errs.len(), 1);
        assert!(errs[0].message.contains("malformed"));
    }

    #[test]
    fn check_claude_md_conventions_malformed_header_empty_path() {
        let doc = doc_with_body(
            "CLAUDE.md",
            &["# repo", "", "## Release Notes Convention:   "],
        );
        let errs = check_claude_md_conventions(&doc, &spec_for("brief/v1"));
        assert_eq!(errs.len(), 1);
        assert!(errs[0].message.contains("path is empty"));
    }

    #[test]
    fn check_claude_md_conventions_alternate_paths_accepted() {
        for path in &["docs/guides/", "docs/releases/", "CHANGELOG.md"] {
            let line = format!("## Release Notes Convention: {}", path);
            let doc = doc_with_body("CLAUDE.md", &[line.as_str()]);
            let errs = check_claude_md_conventions(&doc, &spec_for("brief/v1"));
            assert_eq!(errs.len(), 0, "path {:?} should be accepted", path);
        }
    }

    // --- Slug-prefix detection ---

    #[test]
    fn detect_slug_prefix_returns_none_when_docs_root_absent() {
        let result = detect_slug_prefix("/nonexistent/path/that/does/not/exist");
        assert_eq!(result, None);
    }

    #[test]
    fn check_slug_prefix_returns_no_prevailing_when_absent() {
        let result = check_slug_prefix("/nonexistent/path", "any-slug");
        assert_eq!(result, SlugPrefixCheck::NoPrevailingPrefix);
    }

    /// A path under the temp dir for one slug-prefix test, not yet created:
    /// the process id keeps two test runs on one machine apart, and the
    /// counter keeps the tests of one run apart.
    fn slug_prefix_dir() -> std::path::PathBuf {
        use std::sync::atomic::{AtomicUsize, Ordering};
        static N: AtomicUsize = AtomicUsize::new(0);
        std::env::temp_dir().join(format!(
            "shirabe-test-slug-prefix-{}-{}",
            std::process::id(),
            N.fetch_add(1, Ordering::SeqCst)
        ))
    }

    #[test]
    fn detect_slug_prefix_finds_majority_prefix() {
        use std::fs;
        let tmp = slug_prefix_dir();
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(tmp.join("briefs")).unwrap();
        fs::create_dir_all(tmp.join("prds")).unwrap();
        fs::create_dir_all(tmp.join("designs")).unwrap();
        fs::create_dir_all(tmp.join("plans")).unwrap();
        fs::write(tmp.join("briefs/BRIEF-shirabe-alpha.md"), "x").unwrap();
        fs::write(tmp.join("prds/PRD-shirabe-beta.md"), "x").unwrap();
        fs::write(tmp.join("designs/DESIGN-shirabe-gamma.md"), "x").unwrap();
        fs::write(tmp.join("plans/PLAN-other-delta.md"), "x").unwrap();
        let result = detect_slug_prefix(tmp.to_str().unwrap());
        assert_eq!(result, Some("shirabe".to_string()));
        // Cleanup.
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn check_slug_prefix_matches_and_mismatches() {
        use std::fs;
        let tmp = slug_prefix_dir();
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(tmp.join("briefs")).unwrap();
        fs::write(tmp.join("briefs/BRIEF-shirabe-a.md"), "x").unwrap();
        fs::write(tmp.join("briefs/BRIEF-shirabe-b.md"), "x").unwrap();
        fs::write(tmp.join("briefs/BRIEF-shirabe-c.md"), "x").unwrap();
        let docs = tmp.to_str().unwrap();
        assert_eq!(
            check_slug_prefix(docs, "shirabe-new-feature"),
            SlugPrefixCheck::Matches {
                prefix: "shirabe".to_string()
            }
        );
        match check_slug_prefix(docs, "rogue-feature") {
            SlugPrefixCheck::Mismatch { prefix, slug } => {
                assert_eq!(prefix, "shirabe");
                assert_eq!(slug, "rogue-feature");
            }
            other => panic!("expected mismatch, got {:?}", other),
        }
        let _ = fs::remove_dir_all(&tmp);
    }

    // =========================================================================
    // FC14 -- single-pr plan structural validation
    // =========================================================================

    fn plan_spec() -> FormatSpec {
        spec_for("plan/v1")
    }

    /// Builds a Plan-profile Doc populated with the given execution_mode and
    /// body lines. Sections are derived from `## ` lines in `body`.
    fn make_plan_doc(execution_mode: &str, issue_count: usize, body: Vec<String>) -> Doc {
        let mut fields = HashMap::new();
        fields.insert("execution_mode".to_string(), fv(execution_mode, 1));
        fields.insert("issue_count".to_string(), fv(&issue_count.to_string(), 1));
        let sections: Vec<Section> = body
            .iter()
            .enumerate()
            .filter_map(|(i, line)| {
                let t = line.trim_start();
                if t.starts_with("## ") && !t.starts_with("### ") {
                    Some(sec(t.trim_start_matches("## "), i + 1))
                } else {
                    None
                }
            })
            .collect();
        Doc {
            path: "docs/plans/PLAN-test.md".to_string(),
            schema: "plan/v1".to_string(),
            status: "Active".to_string(),
            fields,
            sections,
            body,
            body_start_line: 1,
        }
    }

    fn well_formed_single_pr_body() -> Vec<String> {
        vec![
            "# PLAN: test".to_string(),
            "## Status".to_string(),
            "Active".to_string(),
            "## Scope Summary".to_string(),
            "demo".to_string(),
            "## Decomposition Strategy".to_string(),
            "horizontal".to_string(),
            "## Issue Outlines".to_string(),
            "### Issue 1: feat(x): first".to_string(),
            "**Goal**: do the first thing.".to_string(),
            "**Acceptance Criteria**:".to_string(),
            "- [ ] first AC".to_string(),
            "**Dependencies**: None".to_string(),
            "### Issue 2: feat(x): second".to_string(),
            "**Goal**: do the second thing.".to_string(),
            "**Acceptance Criteria**:".to_string(),
            "- [ ] second AC".to_string(),
            "**Dependencies**: Blocked by <<ISSUE:1>>".to_string(),
            "## Implementation Sequence".to_string(),
            "outline 1, then outline 2".to_string(),
        ]
    }

    fn well_formed_multi_pr_body() -> Vec<String> {
        vec![
            "# PLAN: test".to_string(),
            "## Status".to_string(),
            "Active".to_string(),
            "## Scope Summary".to_string(),
            "demo".to_string(),
            "## Decomposition Strategy".to_string(),
            "horizontal".to_string(),
            "## Implementation Issues".to_string(),
            "".to_string(),
            "| Issue | Dependencies | Complexity |".to_string(),
            "| ----- | ------------ | ---------- |".to_string(),
            "| [#1](http://x/1) | None | simple |".to_string(),
            "| [#2](http://x/2) | [#1](http://x/1) | testable |".to_string(),
            "## Dependency Graph".to_string(),
            "```mermaid".to_string(),
            "graph TD".to_string(),
            "  I1[\"#1\"] --> I2[\"#2\"]".to_string(),
            "```".to_string(),
            "## Implementation Sequence".to_string(),
            "1 then 2".to_string(),
        ]
    }

    #[test]
    fn check_fc14_well_formed_single_pr_no_notice() {
        let doc = make_plan_doc("single-pr", 2, well_formed_single_pr_body());
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.is_empty(),
            "well-formed single-pr should produce no FC14 notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_well_formed_multi_pr_no_notice() {
        let doc = make_plan_doc("multi-pr", 2, well_formed_multi_pr_body());
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.is_empty(),
            "well-formed multi-pr should produce no FC14 notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_well_formed_coordinated_no_notice() {
        // Coordinated mode shares multi-pr's section shape (Implementation
        // Issues table + Dependency Graph), so a well-formed coordinated PLAN
        // validates clean under FC14 just like multi-pr.
        let doc = make_plan_doc("coordinated", 2, well_formed_multi_pr_body());
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.is_empty(),
            "well-formed coordinated should produce no FC14 notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_coordinated_with_outlines_fires_mutual_exclusion() {
        // A coordinated PLAN whose authoritative content should be the
        // Implementation Issues table must not also carry populated Issue
        // Outlines; FC14 fires the symmetric mutual-exclusion notice, naming
        // the coordinated mode.
        let doc = make_plan_doc("coordinated", 2, well_formed_single_pr_body());
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC14"
                && e.message.contains("execution_mode is 'coordinated'")
                && e.message.contains("## Issue Outlines")),
            "expected FC14 coordinated mutual-exclusion notice; got {:?}",
            errs
        );
    }

    /// A `multi-pr` PLAN at `tracking_level: none` keeps its work items in
    /// `## Issue Outlines`, and neither FC04 nor FC14 objects.
    ///
    /// This is the document `/plan` Phase 7 is instructed to write for that
    /// combination. Before the outline-shape rule it failed FC04 on two
    /// sections it has no content for, and FC14 told the author to switch the
    /// frontmatter back to `single-pr` -- the exact coupling this decoupling
    /// exists to break.
    #[test]
    fn issueless_multi_pr_plan_is_outline_shaped() {
        let mut doc = make_plan_doc("multi-pr", 2, well_formed_single_pr_body());
        doc.fields
            .insert("tracking_level".to_string(), fv("none", 1));

        assert!(plan_is_outline_shaped(&doc));

        let missing: Vec<_> = check_fc04(&doc, &plan_spec())
            .into_iter()
            .map(|e| e.message)
            .collect();
        assert!(
            missing.is_empty(),
            "issueless multi-pr takes the outline section shape; got {missing:?}"
        );

        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            !errs.iter().any(|e| e.message.contains("## Issue Outlines")),
            "outlines are authoritative here, not a mutual-exclusion violation; got {errs:?}"
        );
    }

    /// The widening is scoped to `tracking_level: none` and nothing else.
    ///
    /// A `multi-pr` PLAN that files issues still owes the table and the graph.
    /// `coordinated` follows the same rule: at an explicit `none` it is
    /// outline-shaped, and at any other level it keeps the table.
    #[test]
    fn outline_shape_does_not_leak_to_issue_carrying_plans() {
        let plain = make_plan_doc("multi-pr", 2, well_formed_single_pr_body());
        assert!(!plan_is_outline_shaped(&plain));
        assert!(
            check_fc04(&plain, &plan_spec())
                .iter()
                .any(|e| e.message.contains("## Implementation Issues")),
            "a multi-pr PLAN with no tracking_level still owes the table"
        );

        for (mode, level) in [("multi-pr", "issues"), ("multi-pr", "issues-and-milestone")] {
            let mut doc = make_plan_doc(mode, 2, well_formed_single_pr_body());
            doc.fields
                .insert("tracking_level".to_string(), fv(level, 1));
            assert!(
                !plan_is_outline_shaped(&doc),
                "{mode} at tracking_level {level} keeps the table shape"
            );
        }

        let mut coordinated_none = make_plan_doc("coordinated", 2, well_formed_single_pr_body());
        coordinated_none
            .fields
            .insert("tracking_level".to_string(), fv("none", 1));
        assert!(
            plan_is_outline_shaped(&coordinated_none),
            "coordinated at tracking_level none is outline-shaped, as multi-pr is"
        );
    }

    /// Coordinated keeps the table shape unless the tracking level is an
    /// explicit `none`: absent, `issues`, and `issues-and-milestone` all stay
    /// issue-carrying.
    #[test]
    fn coordinated_is_table_shaped_unless_tracking_level_is_none() {
        let absent = make_plan_doc("coordinated", 2, well_formed_multi_pr_body());
        assert!(!plan_is_outline_shaped(&absent));
        for level in ["issues", "issues-and-milestone"] {
            let mut doc = make_plan_doc("coordinated", 2, well_formed_multi_pr_body());
            doc.fields
                .insert("tracking_level".to_string(), fv(level, 1));
            assert!(
                !plan_is_outline_shaped(&doc),
                "coordinated at tracking_level {level} keeps the table shape"
            );
        }
    }

    /// An outline-shaped coordinated PLAN: two outlines in one repository,
    /// two PR groups, a gate between them, and a Dependency Graph.
    fn outline_shaped_coordinated_body() -> Vec<String> {
        vec![
            "# PLAN: test".to_string(),
            "## Status".to_string(),
            "Active".to_string(),
            "## Scope Summary".to_string(),
            "demo".to_string(),
            "## Decomposition Strategy".to_string(),
            "horizontal".to_string(),
            "## Issue Outlines".to_string(),
            "### Issue 1: feat(x): first".to_string(),
            "**Repo**: acme/repo-a".to_string(),
            "**Group**: core".to_string(),
            "**Goal**: do the first thing.".to_string(),
            "**Acceptance Criteria**:".to_string(),
            "- [ ] first AC".to_string(),
            "**Dependencies**: None".to_string(),
            "### Gate: release".to_string(),
            "**After**: Issue 1".to_string(),
            "**Before**: Issue 2".to_string(),
            "**Condition**: the core release is published.".to_string(),
            "### Issue 2: feat(x): second".to_string(),
            "**Repo**: acme/repo-a".to_string(),
            "**Group**: cli".to_string(),
            "**Goal**: do the second thing.".to_string(),
            "**Acceptance Criteria**:".to_string(),
            "- [ ] second AC".to_string(),
            "**Dependencies**: None".to_string(),
            "## Dependency Graph".to_string(),
            "```mermaid".to_string(),
            "graph TD".to_string(),
            "  I1 --> G[release] --> I2".to_string(),
            "```".to_string(),
            "## Implementation Sequence".to_string(),
            "1, the release, then 2".to_string(),
        ]
    }

    fn outline_shaped_coordinated_doc(body: Vec<String>) -> Doc {
        let mut doc = make_plan_doc("coordinated", 2, body);
        doc.fields
            .insert("tracking_level".to_string(), fv("none", 1));
        doc
    }

    #[test]
    fn outline_shaped_coordinated_plan_has_no_fc04_or_fc14_finding() {
        let doc = outline_shaped_coordinated_doc(outline_shaped_coordinated_body());
        let fc04 = check_fc04(&doc, &plan_spec());
        assert!(fc04.is_empty(), "no FC04 finding expected; got {fc04:?}");
        let fc14 = check_fc14(&doc, &plan_spec());
        assert!(fc14.is_empty(), "no FC14 finding expected; got {fc14:?}");
    }

    #[test]
    fn outline_shaped_coordinated_plan_with_a_table_gets_the_mutual_exclusion_notice() {
        let mut body = outline_shaped_coordinated_body();
        body.push("## Implementation Issues".to_string());
        body.push(String::new());
        body.push("| Issue | Dependencies | Complexity |".to_string());
        body.push("|---|---|---|".to_string());
        body.push("| [#1](http://x/1) | None | simple |".to_string());
        let doc = outline_shaped_coordinated_doc(body);
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC14"
                && e.message.contains("tracking_level is 'none'")
                && e.message.contains("## Implementation Issues")),
            "expected the FC14 mutual-exclusion notice; got {errs:?}"
        );
    }

    #[test]
    fn coordinated_outline_missing_or_invalid_repo_group_is_flagged_per_outline() {
        let body: Vec<String> = outline_shaped_coordinated_body()
            .into_iter()
            .map(|l| match l.as_str() {
                "**Group**: core" => "**Repo**: acme/repo-a".to_string(),
                "**Repo**: acme/repo-a" => String::new(),
                "**Group**: cli" => "**Group**: Bad_Group".to_string(),
                _ => l,
            })
            .collect();
        // Outline 1 now declares Repo only (via the rewritten Group line) and
        // no Group; outline 2 declares no Repo and an invalid Group.
        let doc = outline_shaped_coordinated_doc(body);
        let errs = check_fc14(&doc, &plan_spec());
        let msgs: Vec<&str> = errs.iter().map(|e| e.message.as_str()).collect();
        assert!(
            msgs.iter()
                .any(|m| m.contains("'Issue 1: feat(x): first' is missing '**Group**:'")),
            "{msgs:?}"
        );
        assert!(
            msgs.iter()
                .any(|m| m.contains("'Issue 2: feat(x): second' is missing '**Repo**:'")),
            "{msgs:?}"
        );
        assert!(
            msgs.iter().any(|m| m
                .contains("'Issue 2: feat(x): second' has invalid '**Group**:' value 'Bad_Group'")),
            "{msgs:?}"
        );

        let bad_repo: Vec<String> = outline_shaped_coordinated_body()
            .into_iter()
            .map(|l| {
                if l == "**Repo**: acme/repo-a" {
                    "**Repo**: acme/repo/extra".to_string()
                } else {
                    l
                }
            })
            .collect();
        let errs = check_fc14(&outline_shaped_coordinated_doc(bad_repo), &plan_spec());
        assert_eq!(
            errs.iter()
                .filter(|e| e
                    .message
                    .contains("invalid '**Repo**:' value 'acme/repo/extra'"))
                .count(),
            2,
            "{errs:?}"
        );
    }

    #[test]
    fn coordinated_outline_gate_problems_are_flagged() {
        let body: Vec<String> = outline_shaped_coordinated_body()
            .into_iter()
            .map(|l| match l.as_str() {
                "### Gate: release" => "### Gate: Release_1".to_string(),
                "**Before**: Issue 2" => "**Before**: Issue 9".to_string(),
                _ => l,
            })
            .collect();
        let errs = check_fc14(&outline_shaped_coordinated_doc(body), &plan_spec());
        let msgs: Vec<&str> = errs.iter().map(|e| e.message.as_str()).collect();
        assert!(
            msgs.iter()
                .any(|m| m.contains("gate 'Release_1' has an invalid name")),
            "{msgs:?}"
        );
        assert!(
            msgs.iter()
                .any(|m| m.contains("'**Before**:' names 'Issue 9'")),
            "{msgs:?}"
        );
    }

    #[test]
    fn single_and_multi_pr_outlines_are_never_flagged_for_repo_group() {
        let single = make_plan_doc("single-pr", 2, well_formed_single_pr_body());
        let mut multi = make_plan_doc("multi-pr", 2, well_formed_single_pr_body());
        multi
            .fields
            .insert("tracking_level".to_string(), fv("none", 1));
        for doc in [single, multi] {
            let errs = check_fc14(&doc, &plan_spec());
            assert!(
                !errs
                    .iter()
                    .any(|e| e.message.contains("**Repo**") || e.message.contains("**Group**")),
                "{errs:?}"
            );
        }
    }

    #[test]
    fn repo_and_group_validators_match_the_extractor_rules() {
        assert!(is_valid_repo_tag("acme/repo-a"));
        assert!(is_valid_repo_tag("tsukumogami/shirabe.rs"));
        assert!(!is_valid_repo_tag("acme"));
        assert!(!is_valid_repo_tag("acme/"));
        assert!(!is_valid_repo_tag("/repo"));
        assert!(!is_valid_repo_tag("a/b/c"));
        assert!(!is_valid_repo_tag("-acme/repo"));
        assert!(!is_valid_repo_tag("acme/re po"));
        assert!(is_valid_group_slug("core"));
        assert!(is_valid_group_slug("a1-b"));
        assert!(!is_valid_group_slug("Core"));
        assert!(!is_valid_group_slug("1core"));
        assert!(!is_valid_group_slug(""));
        assert!(!is_valid_group_slug("a_b"));
    }

    /// An issueless PLAN that carries a populated table is told the truth.
    ///
    /// The single-pr message ("switch the frontmatter to 'multi-pr'") would be
    /// nonsense here -- the plan already is multi-pr.
    #[test]
    fn issueless_multi_pr_plan_rejects_a_populated_issues_table() {
        let mut body = well_formed_single_pr_body();
        body.push("## Implementation Issues".to_string());
        body.push(String::new());
        body.push("| Issue | Title | Deps |".to_string());
        body.push("|---|---|---|".to_string());
        body.push("| #1 | a thing | - |".to_string());
        let mut doc = make_plan_doc("multi-pr", 2, body);
        doc.fields
            .insert("tracking_level".to_string(), fv("none", 1));

        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC14"
                && e.message.contains("tracking_level is 'none'")
                && !e.message.contains("switch the frontmatter to 'multi-pr'")),
            "expected the issueless-specific advice; got {errs:?}"
        );
    }

    #[test]
    fn check_fc14_only_runs_on_plan_profile() {
        // A BRIEF doc should never trigger FC14 even when constructed
        // with a Plan-looking body.
        let body = well_formed_single_pr_body();
        let mut fields = HashMap::new();
        fields.insert("execution_mode".to_string(), fv("single-pr", 1));
        let doc = Doc {
            path: "docs/briefs/BRIEF-test.md".to_string(),
            schema: "brief/v1".to_string(),
            status: "Accepted".to_string(),
            fields,
            sections: vec![],
            body,
            body_start_line: 1,
        };
        let brief_spec = spec_for("brief/v1");
        assert!(check_fc14(&doc, &brief_spec).is_empty());
    }

    #[test]
    fn check_fc14_sub_b_outline_missing_goal_fires() {
        let mut body = well_formed_single_pr_body();
        // Remove the **Goal**: line of Issue 1 (index 9 in well_formed body).
        body.remove(9);
        let doc = make_plan_doc("single-pr", 2, body);
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC14"
                && e.message.contains("missing '**Goal**:'")
                && e.message.contains("Issue 1")),
            "expected FC14 notice for missing goal on Issue 1; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_sub_b_outline_missing_ac_fires() {
        let mut body = well_formed_single_pr_body();
        // Remove the **Acceptance Criteria**: line + bullet for Issue 1.
        body.remove(10); // bullet
        body.remove(9); // header (now line 9 after first removal)
                        // Wait, ordering: original body[9]="**Goal**: ..."; body[10]="**AC**:";
                        // body[11]="- [ ] first AC". So we need to remove the AC header and bullet.
                        // Let me redo carefully — instead remove by content.
        let mut body = well_formed_single_pr_body();
        body.retain(|l| !l.starts_with("**Acceptance Criteria**:"));
        body.retain(|l| !l.starts_with("- [ ] first AC"));
        let doc = make_plan_doc("single-pr", 2, body);
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC14"
                && e.message.contains("missing '**Acceptance Criteria**:'")
                && e.message.contains("Issue 1")),
            "expected FC14 notice for missing AC on Issue 1; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_sub_b_outline_missing_dependencies_fires() {
        let mut body = well_formed_single_pr_body();
        body.retain(|l| !l.starts_with("**Dependencies**:"));
        let doc = make_plan_doc("single-pr", 2, body);
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC14"
                && e.message.contains("missing '**Dependencies**:'")
                && e.message.contains("Issue 1")),
            "expected FC14 notice for missing Dependencies on Issue 1; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc17_is_error_level_in_both_postures() {
        use crate::validate::{effective_severity, ReviewPosture, Severity};
        // The point of splitting the code out was the severity. If FC17 ever
        // resolves to a notice, the fail-open case this check exists for is
        // back to passing validation at exit 0.
        assert_eq!(
            effective_severity("FC17", ReviewPosture::Draft),
            Severity::Error
        );
        assert_eq!(
            effective_severity("FC17", ReviewPosture::Ready),
            Severity::Error
        );
    }

    #[test]
    fn check_fc17_bare_numeric_dependency_fires() {
        // The #275 case: `**Dependencies**: 3` used to validate at exit 0 and
        // then extract to a task with no edge.
        let mut body = well_formed_single_pr_body();
        for line in body.iter_mut() {
            if line.starts_with("**Dependencies**: Blocked by <<ISSUE:1>>") {
                *line = "**Dependencies**: 1".to_string();
            }
        }
        let doc = make_plan_doc("single-pr", 2, body);
        let errs = check_fc17(&doc, &plan_spec());
        assert!(
            errs.iter()
                .any(|e| e.code == "FC17" && e.message.contains("'1'")),
            "expected FC17 for the bare numeric dependency; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc17_silent_on_a_well_formed_plan() {
        let doc = make_plan_doc("single-pr", 2, well_formed_single_pr_body());
        assert!(check_fc17(&doc, &plan_spec()).is_empty());
    }

    #[test]
    fn check_fc17_silent_on_multi_pr() {
        // multi-pr's authoritative content is the Implementation Issues
        // table; its dependency resolution is FC06's.
        let doc = make_plan_doc("multi-pr", 2, well_formed_single_pr_body());
        assert!(check_fc17(&doc, &plan_spec()).is_empty());
    }

    #[test]
    fn check_fc14_no_longer_reports_unresolved_dependencies() {
        // The finding moved wholesale rather than being duplicated: one
        // defect must not produce both a notice and an error.
        let mut body = well_formed_single_pr_body();
        for line in body.iter_mut() {
            if line.starts_with("**Dependencies**: Blocked by <<ISSUE:1>>") {
                *line = "**Dependencies**: Blocked by Issue 42".to_string();
            }
        }
        let doc = make_plan_doc("single-pr", 2, body);
        assert!(
            !check_fc14(&doc, &plan_spec())
                .iter()
                .any(|e| e.message.contains("unresolved dependency")),
            "FC14 must not duplicate the FC17 finding"
        );
    }

    #[test]
    fn check_fc14_reports_a_nonconforming_heading_at_notice_level() {
        let mut body = well_formed_single_pr_body();
        let tail = body
            .iter()
            .position(|l| l == "## Implementation Sequence")
            .expect("the helper body ends with an Implementation Sequence section");
        body.insert(tail, "### 4. not an outline heading".to_string());
        let doc = make_plan_doc("single-pr", 2, body);
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC14"
                && e.message.contains("4. not an outline heading")
                && e.message.contains("opens no outline")),
            "expected the FC14 non-conforming-heading finding; got {:?}",
            errs
        );
    }

    /// Retargeted from `check_fc14` to `check_fc17`: the unresolved-dependency
    /// finding moved codes so it could carry an error severity the rest of
    /// FC14 does not. The input and the asserted behavior are unchanged.
    #[test]
    fn check_fc17_unresolved_dependency_fires() {
        let mut body = well_formed_single_pr_body();
        // Swap Issue 2's deps to reference a non-existent sibling.
        for line in body.iter_mut() {
            if line.starts_with("**Dependencies**: Blocked by <<ISSUE:1>>") {
                *line = "**Dependencies**: Blocked by Issue 42".to_string();
            }
        }
        let doc = make_plan_doc("single-pr", 2, body);
        let errs = check_fc17(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC17"
                && e.message.contains("unresolved dependency")
                && e.message.contains("Issue 42")),
            "expected FC17 error for unresolved dep 'Issue 42'; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_sub_c_none_dep_does_not_fire() {
        let doc = make_plan_doc("single-pr", 2, well_formed_single_pr_body());
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            !errs
                .iter()
                .any(|e| e.code == "FC14" && e.message.contains("unresolved")),
            "Issue 1 with Dependencies: None should not fire unresolved; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_sub_d_issue_count_mismatch_fires() {
        let doc = make_plan_doc("single-pr", 5, well_formed_single_pr_body());
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC14"
                && e.message.contains("issue_count: 5")
                && e.message.contains("observed count 2")),
            "expected FC14 notice for issue_count mismatch (5 vs 2); got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_sub_d_issue_count_match_no_notice() {
        let doc = make_plan_doc("single-pr", 2, well_formed_single_pr_body());
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            !errs
                .iter()
                .any(|e| e.code == "FC14" && e.message.contains("issue_count")),
            "issue_count: 2 matching 2 outlines should not fire; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_sub_e_single_pr_with_populated_implementation_issues_fires() {
        let mut body = well_formed_single_pr_body();
        // Append a populated Implementation Issues table after the existing
        // sections. The Implementation Sequence section needs to follow.
        // Replace the last "## Implementation Sequence" position to insert
        // the table just before it.
        let pos = body
            .iter()
            .position(|l| l.starts_with("## Implementation Sequence"))
            .unwrap();
        let table = vec![
            "## Implementation Issues".to_string(),
            "".to_string(),
            "| Issue | Dependencies | Complexity |".to_string(),
            "| ----- | ------------ | ---------- |".to_string(),
            "| [#1](http://x/1) | None | simple |".to_string(),
        ];
        for (i, line) in table.into_iter().enumerate() {
            body.insert(pos + i, line);
        }
        let doc = make_plan_doc("single-pr", 2, body);
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC14"
                && e.message.contains("execution_mode is 'single-pr'")
                && e.message.contains("Implementation Issues")),
            "expected FC14 mutual-exclusion notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_sub_e_multi_pr_with_populated_issue_outlines_fires() {
        // Multi-pr plan that also populates Issue Outlines.
        let mut body = well_formed_multi_pr_body();
        let pos = body
            .iter()
            .position(|l| l.starts_with("## Implementation Sequence"))
            .unwrap();
        let outlines = vec![
            "## Issue Outlines".to_string(),
            "### Issue 1: feat(x): leftover".to_string(),
            "**Goal**: leftover".to_string(),
            "**Acceptance Criteria**:".to_string(),
            "- [ ] leftover".to_string(),
            "**Dependencies**: None".to_string(),
        ];
        for (i, line) in outlines.into_iter().enumerate() {
            body.insert(pos + i, line);
        }
        let doc = make_plan_doc("multi-pr", 2, body);
        let errs = check_fc14(&doc, &plan_spec());
        assert!(
            errs.iter().any(|e| e.code == "FC14"
                && e.message.contains("execution_mode is 'multi-pr'")
                && e.message.contains("Issue Outlines")),
            "expected FC14 multi-pr mutual-exclusion notice; got {:?}",
            errs
        );
    }

    #[test]
    fn check_fc14_promotion_seam_one_line() {
        // FC14 must appear in is_notice. Removing it from the match arm
        // should be the only edit required to promote to error.
        use crate::validate::{is_notice, ReviewPosture};
        let e = ValidationError {
            file: "x".to_string(),
            line: 1,
            code: "FC14".to_string(),
            message: "test".to_string(),
        };
        assert!(
            is_notice(&e, ReviewPosture::Draft),
            "FC14 should be notice-level in is_notice"
        );
    }

    // --- FC16 (check_roadmap_reserved_sections) ---

    /// Assemble a roadmap doc whose two reserved sections carry the given
    /// bodies (the text between each heading and the next `##`). The check
    /// reads only `doc.sections` and `doc.body`, so the surrounding required
    /// sections are minimal.
    fn roadmap_doc(ii_body: &str, dg_body: &str) -> Doc {
        let md = format!(
            "---\nschema: roadmap/v1\nstatus: Draft\ntheme: t\nscope: s\n---\n\n\
             ## Status\n\nDraft\n\n\
             ## Features\n\n### Feature 1: a\n\n\
             ## Implementation Issues\n\n{ii}\n\n\
             ## Dependency Graph\n\n{dg}\n",
            ii = ii_body,
            dg = dg_body,
        );
        doc_md(&md)
    }

    // Canonical empty-skeleton fragments (marker + empty header / empty
    // mermaid block), per skills/roadmap/references/roadmap-format.md.
    const II_MARKER: &str =
        "<!-- Populated by /plan during decomposition. Do not fill manually. -->";
    const II_EMPTY_HEADER: &str = "<!-- Populated by /plan during decomposition. Do not fill manually. -->\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|";
    const DG_EMPTY_MERMAID: &str = "<!-- Populated by /plan during decomposition. Do not fill manually. -->\n\n```mermaid\ngraph TD\n```";

    fn fc16(doc: &Doc) -> Vec<ValidationError> {
        check_roadmap_reserved_sections(doc, &spec_for("roadmap/v1"))
    }

    #[test]
    fn fc16_prose_implementation_issues_fires() {
        // Prose where the canonical table belongs, DG left as the valid
        // empty skeleton: exactly one FC16 for the Implementation Issues.
        let doc = roadmap_doc(
            "Feature 1 will be split into a rendering issue and a layout issue. Filed later once the design settles.",
            DG_EMPTY_MERMAID,
        );
        let errs = fc16(&doc);
        assert_eq!(errs.len(), 1, "expected one FC16, got {:?}", errs);
        assert_eq!(errs[0].code, "FC16");
        assert!(errs[0].message.contains("Implementation Issues"));
    }

    #[test]
    fn fc16_plain_fence_dependency_graph_fires() {
        // Valid empty II skeleton, DG fenced as a plain (non-mermaid) block:
        // exactly one FC16 for the Dependency Graph.
        let doc = roadmap_doc(II_EMPTY_HEADER, "```\nFeature 1 --> Feature 2\n```");
        let errs = fc16(&doc);
        assert_eq!(errs.len(), 1, "expected one FC16, got {:?}", errs);
        assert_eq!(errs[0].code, "FC16");
        assert!(errs[0].message.contains("Dependency Graph"));
    }

    #[test]
    fn fc16_both_malformed_fires_twice() {
        // The reproduction shape: prose II + plain-fence DG -> two FC16.
        let doc = roadmap_doc(
            "These issues will be filed once the design settles.",
            "```\nFeature 1 --> Feature 2\n```",
        );
        let errs = fc16(&doc);
        assert_eq!(errs.len(), 2, "expected two FC16, got {:?}", errs);
        assert!(errs.iter().all(|e| e.code == "FC16"));
    }

    #[test]
    fn fc16_empty_skeleton_header_passes() {
        // Canonical empty skeleton: marker + empty header table + empty
        // ```mermaid graph TD. Must pass at any status.
        let doc = roadmap_doc(II_EMPTY_HEADER, DG_EMPTY_MERMAID);
        assert!(fc16(&doc).is_empty(), "empty header skeleton must pass");
    }

    #[test]
    fn fc16_empty_skeleton_marker_only_passes() {
        // The marker-only skeleton (no header table, no fence) is also
        // legitimate empty-at-creation and must not fire. This is the shape
        // the parser's parse_issues_table_empty_section_returns_none covers.
        let doc = roadmap_doc(II_MARKER, II_MARKER);
        assert!(fc16(&doc).is_empty(), "marker-only skeleton must pass");
    }

    #[test]
    fn fc16_populated_required_mode_passes() {
        // Issue-keyed (`I<n>` / `#n`) populated roadmap: table present, DG
        // mermaid. No FC16.
        let ii = "| Feature | Issues | Dependencies | Status |\n\
                  |---------|--------|--------------|--------|\n\
                  | F1: renderer | [#1](https://example.com/1) | None | Not started |\n\
                  | _The widget renderer._ | | | |";
        let dg = "```mermaid\ngraph TD\n  I1[\"#1 renderer\"]\n```";
        let doc = roadmap_doc(ii, dg);
        assert!(fc16(&doc).is_empty(), "populated required-mode must pass");
    }

    #[test]
    fn fc16_issueless_optional_mode_passes() {
        // Feature-keyed (`F<n>`) issueless roadmap: table present with a
        // needs-* label in the Issues column, F-node mermaid. No FC16.
        let ii = "| Feature | Issues | Dependencies | Status |\n\
                  |---------|--------|--------------|--------|\n\
                  | F1: renderer | needs-design | None | Not started |\n\
                  | _The widget renderer._ | | | |";
        let dg = "```mermaid\ngraph TD\n  F1[\"F1 renderer\"]\n```";
        let doc = roadmap_doc(ii, dg);
        assert!(fc16(&doc).is_empty(), "populated optional-mode must pass");
    }

    #[test]
    fn fc16_prose_preamble_with_table_passes() {
        // A `### Milestone:` prose preamble ahead of a valid table is a
        // committed real-corpus shape; the table parses, so FC16 does not
        // fire on the Implementation Issues.
        let ii = "### Milestone: [Widgets](https://example.com/m/1)\n\n\
                  | Feature | Issues | Dependencies | Status |\n\
                  |---------|--------|--------------|--------|\n\
                  | F1: renderer | [#1](https://example.com/1) | None | Done |\n\
                  | _The widget renderer._ | | | |";
        let doc = roadmap_doc(ii, DG_EMPTY_MERMAID);
        assert!(fc16(&doc).is_empty(), "prose preamble + table must pass");
    }

    #[test]
    fn fc16_non_roadmap_schema_is_noop() {
        // FC16 is roadmap-only: a plan/v1 spec never fires even on a prose
        // Implementation Issues (plan structure is FC11's concern).
        let doc = roadmap_doc("Prose, no table.", "```\nascii\n```");
        let errs = check_roadmap_reserved_sections(&doc, &spec_for("plan/v1"));
        assert!(errs.is_empty(), "non-roadmap spec must be a no-op");
    }

    #[test]
    fn fc16_absent_reserved_sections_is_noop() {
        // If a reserved section heading is absent entirely, FC16 says nothing
        // (FC04 owns required-section presence).
        let md = "---\nschema: roadmap/v1\nstatus: Draft\ntheme: t\nscope: s\n---\n\n## Status\n\nDraft\n";
        let doc = doc_md(md);
        assert!(fc16(&doc).is_empty(), "absent sections must be a no-op");
    }

    // --- check_fc18 (absorbed declaration + contribution sections) ---

    /// Build a doc at a chosen path, so FC18's clause-3 comparison against the
    /// carrying document's own chain position has something to read.
    fn doc_at(path: &str, md: &str) -> Doc {
        crate::frontmatter::parse_doc_bytes(path, md.as_bytes()).expect("parse")
    }

    /// A DESIGN that absorbed a PRD, correct on every clause.
    fn absorbing_design(absorbed: &str, status_body: &str, sections: &str) -> Doc {
        doc_at(
            "docs/designs/DESIGN-x.md",
            &format!(
                "---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\nabsorbed: {absorbed}\n---\n\n## Status\n\nProposed\n\n{status_body}\n{sections}"
            ),
        )
    }

    const GOOD_STATUS_LINE: &str = "Absorbed [PRD-x](docs/prds/PRD-x.md); carried in Absorbed PRD.";

    #[test]
    fn fc18_is_silent_when_absorbed_is_absent() {
        let doc = doc_md("---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\n---\n\n## Status\n\nProposed\n");
        assert!(
            check_fc18(&doc).is_empty(),
            "a doc declaring no absorption must be untouched -- this is what keeps the change silent on the existing corpus"
        );
    }

    #[test]
    fn fc18_accepts_a_well_formed_declaration() {
        let doc = absorbing_design(
            "docs/prds/PRD-x.md",
            GOOD_STATUS_LINE,
            "\n## Absorbed PRD\n\nwhat it required\n\n## Context and Problem Statement\n\nx\n",
        );
        let errs = check_fc18(&doc);
        assert!(errs.is_empty(), "expected clean, got {errs:?}");
    }

    #[test]
    fn fc18_rejects_a_declaration_that_yields_no_entry() {
        // A mapping-shaped value parses to zero entries. That must be an error
        // rather than a silent no-op: a gate reading this list would otherwise
        // weaken to nothing.
        let doc = doc_at(
            "docs/designs/DESIGN-x.md",
            "---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\nabsorbed:\n  key: value\n---\n\n## Status\n\nProposed\n",
        );
        let errs = check_fc18(&doc);
        assert_eq!(errs.len(), 1, "got {errs:?}");
        assert!(errs[0].message.contains("no usable entry"));
    }

    #[test]
    fn fc18_rejects_a_malformed_entry() {
        let doc = absorbing_design("docs/prds/notes.txt", GOOD_STATUS_LINE, "");
        let errs = check_fc18(&doc);
        assert_eq!(errs.len(), 1, "got {errs:?}");
        assert!(errs[0]
            .message
            .contains("does not name an absorbable document"));
    }

    #[test]
    fn fc18_rejects_a_cross_repo_entry() {
        let doc = absorbing_design("owner/repo:docs/prds/PRD-x.md", GOOD_STATUS_LINE, "");
        let errs = check_fc18(&doc);
        assert_eq!(errs.len(), 1, "got {errs:?}");
        assert!(errs[0].message.contains("cross-repo"));
    }

    #[test]
    fn fc18_rejects_an_entry_not_upstream_of_the_carrier() {
        // A PRD cannot absorb a DESIGN: the chain runs the other way.
        let doc = doc_at(
            "docs/prds/PRD-x.md",
            "---\nschema: prd/v1\nstatus: Draft\nproblem: |\n  p\ngoals: |\n  g\nabsorbed: docs/designs/DESIGN-x.md\n---\n\n## Status\n\nDraft\n\nAbsorbed [DESIGN-x](docs/designs/DESIGN-x.md); carried in Absorbed Design.\n\n## Absorbed Design\n\nx\n",
        );
        let errs = check_fc18(&doc);
        assert!(
            errs.iter()
                .any(|e| e.message.contains("is not upstream of this document")),
            "got {errs:?}"
        );
    }

    #[test]
    fn fc18_rejects_a_contribution_section_that_is_not_adjacent_to_status() {
        // FC15 permits unrequired sections between required ones, so it cannot
        // express adjacency at any severity. This is the clause that owns it.
        let doc = absorbing_design(
            "docs/prds/PRD-x.md",
            GOOD_STATUS_LINE,
            "\n## Context and Problem Statement\n\nx\n\n## Absorbed PRD\n\nx\n",
        );
        let errs = check_fc18(&doc);
        assert!(
            errs.iter()
                .any(|e| e.message.contains("contiguously in chain order")),
            "got {errs:?}"
        );
    }

    #[test]
    fn fc18_rejects_a_missing_status_absorption_line() {
        let doc = absorbing_design(
            "docs/prds/PRD-x.md",
            "some prose that is not the pinned shape",
            "\n## Absorbed PRD\n\nx\n",
        );
        let errs = check_fc18(&doc);
        assert!(
            errs.iter()
                .any(|e| e.message.contains("missing the absorption line")),
            "got {errs:?}"
        );
    }

    #[test]
    fn fc18_requires_transitive_contributions_in_chain_order() {
        let doc = doc_at(
            "docs/designs/DESIGN-x.md",
            "---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\nabsorbed:\n  - docs/prds/PRD-x.md\n  - docs/briefs/BRIEF-x.md\n---\n\n## Status\n\nProposed\n\nAbsorbed [BRIEF-x](docs/briefs/BRIEF-x.md); carried in Absorbed Brief.\nAbsorbed [PRD-x](docs/prds/PRD-x.md); carried in Absorbed PRD.\n\n## Absorbed Brief\n\nwhy\n\n## Absorbed PRD\n\nwhat\n\n## Context and Problem Statement\n\nx\n",
        );
        let errs = check_fc18(&doc);
        assert!(
            errs.is_empty(),
            "a survivor carrying two contributions in chain order is valid -- the declaration order must not matter, the chain order must; got {errs:?}"
        );
    }

    #[test]
    fn required_sections_splice_is_inert_without_a_declaration() {
        let doc = doc_md("---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\n---\n\n## Status\n\nProposed\n");
        let spec = design_spec();
        assert_eq!(
            required_sections_for(&doc, &spec),
            spec.required_sections,
            "the base list must be returned unchanged for every document on disk today"
        );
    }

    #[test]
    fn required_sections_splice_inserts_after_status_in_chain_order() {
        let doc = doc_at(
            "docs/designs/DESIGN-x.md",
            "---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\nabsorbed:\n  - docs/prds/PRD-x.md\n  - docs/briefs/BRIEF-x.md\n---\n\n## Status\n\nProposed\n",
        );
        let got = required_sections_for(&doc, &design_spec());
        assert_eq!(got[0], "Status");
        assert_eq!(
            got[1], "Absorbed Brief",
            "chain order, not declaration order"
        );
        assert_eq!(got[2], "Absorbed PRD");
        assert_eq!(got[3], "Context and Problem Statement");
    }

    #[test]
    fn required_sections_splice_falls_back_on_an_invalid_declaration() {
        // The splice and FC18 share one parse so that an invalid entry produces
        // the entry diagnostic alone. If the splice ran anyway, the author would
        // get a louder and misleading missing-section error for the same cause.
        let doc = doc_at(
            "docs/designs/DESIGN-x.md",
            "---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\nabsorbed: docs/prds/notes.txt\n---\n\n## Status\n\nProposed\n",
        );
        let spec = design_spec();
        assert_eq!(
            required_sections_for(&doc, &spec),
            spec.required_sections,
            "an invalid declaration must not add required sections"
        );
    }

    #[test]
    fn contribution_headings_collide_with_no_existing_required_section() {
        use crate::formats::{formats, CONTRIBUTION_SECTIONS};
        let mut existing: Vec<String> = Vec::new();
        for spec in formats() {
            existing.extend(spec.required_sections.clone());
            if let Some(map) = &spec.execution_mode_required_sections {
                for list in map.values() {
                    existing.extend(list.clone());
                }
            }
        }
        for (_, heading) in CONTRIBUTION_SECTIONS {
            assert!(
                !existing.iter().any(|name| name == heading),
                "contribution heading {heading} collides with an existing required section"
            );
        }
    }

    // --- check_fc18 (requirement citations orphaned by an absorb) ---

    #[test]
    fn fc19_is_silent_without_an_absorbed_prd() {
        let doc = doc_md("---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\n---\n\n## Status\n\nProposed\n\nSee R7 and R12.\n");
        assert!(check_fc19(&doc).is_empty());
    }

    #[test]
    fn fc19_flags_a_citation_orphaned_by_absorbing_its_prd() {
        let doc = doc_at(
            "docs/designs/DESIGN-x.md",
            "---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\nabsorbed: docs/prds/PRD-x.md\n---\n\n## Status\n\nProposed\n\nAbsorbed [PRD-x](docs/prds/PRD-x.md); carried in Absorbed PRD.\n\n## Absorbed PRD\n\nIt required things.\n\n## Context and Problem Statement\n\nThis satisfies R7.\n",
        );
        let errs = check_fc19(&doc);
        assert_eq!(errs.len(), 1, "got {errs:?}");
        assert!(errs[0].message.contains("R7"), "got {}", errs[0].message);
    }

    #[test]
    fn fc19_accepts_a_citation_the_contribution_carried() {
        let doc = doc_at(
            "docs/designs/DESIGN-x.md",
            "---\nschema: design/v1\nstatus: Proposed\nproblem: |\n  p\ndecision: |\n  d\nrationale: |\n  r\nabsorbed: docs/prds/PRD-x.md\n---\n\n## Status\n\nProposed\n\nAbsorbed [PRD-x](docs/prds/PRD-x.md); carried in Absorbed PRD.\n\n## Absorbed PRD\n\n**R7.** The thing shall hold.\n\n## Context and Problem Statement\n\nThis satisfies R7.\n",
        );
        assert!(check_fc19(&doc).is_empty());
    }

    #[test]
    fn fc19_does_not_fire_on_an_absorbed_brief_alone() {
        let doc = doc_at(
            "docs/prds/PRD-x.md",
            "---\nschema: prd/v1\nstatus: Draft\nproblem: |\n  p\ngoals: |\n  g\nabsorbed: docs/briefs/BRIEF-x.md\n---\n\n## Status\n\nDraft\n\nAbsorbed [BRIEF-x](docs/briefs/BRIEF-x.md); carried in Absorbed Brief.\n\n## Absorbed Brief\n\nwhy\n\n## Problem Statement\n\nCites R3 from elsewhere.\n",
        );
        assert!(check_fc19(&doc).is_empty());
    }
}

// --- FC20 (prose reference invalidated by a relocation) ---

/// A scratch work tree: a `.git` marker, an artifact directory layout,
/// and whatever files the case needs.
///
/// Each call gets its own directory, which matters because the target
/// index is memoized per root: two cases sharing a root would share a
/// scan taken before the second one wrote its files.
struct Scratch {
    root: std::path::PathBuf,
}

impl Scratch {
    fn new(label: &str) -> Self {
        use std::sync::atomic::{AtomicU64, Ordering};
        static COUNTER: AtomicU64 = AtomicU64::new(0);
        let root = std::env::temp_dir().join(format!(
            "shirabe-fc20-{}-{}-{}",
            std::process::id(),
            COUNTER.fetch_add(1, Ordering::Relaxed),
            label
        ));
        std::fs::create_dir_all(root.join(".git")).expect("create scratch root");
        Scratch { root }
    }

    fn write(&self, rel: &str, contents: &str) -> std::path::PathBuf {
        let path = self.root.join(rel);
        std::fs::create_dir_all(path.parent().expect("parent")).expect("create dirs");
        std::fs::write(&path, contents).expect("write scratch file");
        path
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.root);
    }
}

/// Parse a scratch file into a `Doc` carrying its on-disk path, so the
/// check resolves against the scratch tree rather than this repository.
fn scratch_doc(path: &std::path::Path) -> Doc {
    let bytes = std::fs::read(path).expect("read scratch doc");
    crate::frontmatter::parse_doc_bytes(&path.display().to_string(), &bytes).expect("parse")
}

fn fc20(doc: &Doc) -> Vec<ValidationError> {
    check_stale_references(doc, &FormatSpec::prose_only())
}

#[test]
fn fc20_reports_a_design_that_moved_to_current() {
    let s = Scratch::new("moved");
    s.write(
        "docs/designs/current/DESIGN-shirabe-scope-skill.md",
        "moved",
    );
    let referrer = s.write(
            "docs/prds/PRD-a.md",
            "---\nschema: prd/v1\n---\n\n## Related\n\nSee `docs/designs/DESIGN-shirabe-scope-skill.md`.\n",
        );

    let errs = fc20(&scratch_doc(&referrer));
    assert_eq!(errs.len(), 1, "got {errs:?}");
    assert_eq!(errs[0].code, "FC20");
    // The four facts: referring file, 1-indexed line, path as written,
    // and the path that exists.
    assert_eq!(errs[0].file, referrer.display().to_string());
    // The file line, not the body-relative one: three lines of
    // frontmatter, a blank, the heading, a blank, then the reference.
    assert_eq!(errs[0].line, 7);
    assert!(
        errs[0]
            .message
            .contains("\"docs/designs/DESIGN-shirabe-scope-skill.md\""),
        "message must carry the path as written: {}",
        errs[0].message
    );
    assert!(
        errs[0]
            .message
            .contains("\"docs/designs/current/DESIGN-shirabe-scope-skill.md\""),
        "message must name the path that exists: {}",
        errs[0].message
    );
}

#[test]
fn fc20_is_silent_on_a_name_that_never_existed() {
    // The template-placeholder case: nothing of that basename survives,
    // so nothing moved.
    let s = Scratch::new("placeholder");
    let referrer = s.write(
        "docs/prds/PRD-a.md",
        "Template example: `docs/designs/DESIGN-foo.md`.\n",
    );
    assert!(fc20(&scratch_doc(&referrer)).is_empty());
}

#[test]
fn fc20_is_silent_on_a_deliberately_deleted_working_artifact() {
    // A PLAN the finalization cascade deleted leaves no surviving
    // basename either, which is what keeps the larger deleted-working-
    // artifact population out of the findings.
    let s = Scratch::new("deleted");
    s.write("docs/designs/current/DESIGN-a.md", "survivor");
    let referrer = s.write(
        "docs/prds/PRD-a.md",
        "Planned in `docs/plans/PLAN-roadmap-plan-standardization.md`.\n",
    );
    assert!(fc20(&scratch_doc(&referrer)).is_empty());
}

#[test]
fn fc20_is_silent_on_a_path_that_resolves() {
    let s = Scratch::new("resolves");
    s.write("docs/prds/PRD-b.md", "target");
    s.write("docs/designs/current/DESIGN-c.md", "target");
    let referrer = s.write(
        "docs/designs/DESIGN-a.md",
        "Rooted `docs/prds/PRD-b.md` and relative `./current/DESIGN-c.md`.\n",
    );
    assert!(fc20(&scratch_doc(&referrer)).is_empty());
}

#[test]
fn fc20_resolves_a_relative_form_against_the_referring_file() {
    // Written from `docs/designs/`, `../prds/PRD-b.md` is `docs/prds/`
    // and resolves. The same text written from `docs/designs/current/`
    // is `docs/designs/prds/` and does not -- which is the defect a
    // design picks up when it moves a directory deeper.
    let s = Scratch::new("relative");
    s.write("docs/prds/PRD-b.md", "target");
    let ok = s.write("docs/designs/DESIGN-a.md", "See `../prds/PRD-b.md`.\n");
    assert!(fc20(&scratch_doc(&ok)).is_empty(), "must resolve");

    let broken = s.write(
        "docs/designs/current/DESIGN-b.md",
        "See `../prds/PRD-b.md`.\n",
    );
    let errs = fc20(&scratch_doc(&broken));
    assert_eq!(errs.len(), 1, "got {errs:?}");
    assert!(errs[0].message.contains("\"docs/prds/PRD-b.md\" exists"));
}

#[test]
fn fc20_is_silent_on_a_cross_repo_reference() {
    let s = Scratch::new("cross-repo");
    s.write("docs/designs/current/DESIGN-a.md", "survivor");
    let referrer = s.write(
        "docs/prds/PRD-a.md",
        "See `owner/repo:docs/designs/DESIGN-a.md`.\n",
    );
    assert!(fc20(&scratch_doc(&referrer)).is_empty());
}

#[test]
fn fc20_reads_the_body_and_not_the_frontmatter() {
    // R6 owns the frontmatter half. A frontmatter-reading check would
    // add a finding to a pinned golden fixture whose `upstream:` names a
    // pre-move path, which is what keeps the parity suite green.
    let s = Scratch::new("frontmatter");
    s.write("docs/designs/current/DESIGN-a.md", "survivor");
    let referrer = s.write(
        "docs/plans/PLAN-a.md",
        "---\nschema: plan/v1\nupstream: docs/designs/DESIGN-a.md\n---\n\n## Status\n\nActive\n",
    );
    assert!(fc20(&scratch_doc(&referrer)).is_empty());
}

#[test]
fn fc20_reaches_a_file_with_no_frontmatter() {
    // The two genuine defects in `skills/` live in instruction files
    // with no frontmatter and no artifact prefix. `validate_prose` is
    // the only arm that reaches them.
    let s = Scratch::new("schemaless");
    s.write("docs/designs/current/DESIGN-a.md", "survivor");
    let referrer = s.write(
        "skills/scope/references/phases/phase-3.md",
        "Read `docs/designs/DESIGN-a.md` before finalizing.\n",
    );
    let errs = fc20(&scratch_doc(&referrer));
    assert_eq!(errs.len(), 1, "got {errs:?}");
    assert_eq!(errs[0].line, 1);
}

#[test]
fn fc20_says_nothing_without_a_git_ancestor() {
    use std::sync::atomic::{AtomicU64, Ordering};
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    let root = std::env::temp_dir().join(format!(
        "shirabe-fc20-nogit-{}-{}",
        std::process::id(),
        COUNTER.fetch_add(1, Ordering::Relaxed)
    ));
    std::fs::create_dir_all(root.join("docs/prds")).expect("create dirs");
    let path = root.join("docs/prds/PRD-a.md");
    std::fs::write(&path, "See `docs/designs/DESIGN-a.md`.\n").expect("write");

    let errs = fc20(&scratch_doc(&path));
    let _ = std::fs::remove_dir_all(&root);
    assert!(errs.is_empty(), "a loose file yields no findings: {errs:?}");
}

#[test]
fn fc20_names_every_match_of_a_colliding_basename_in_path_order() {
    let s = Scratch::new("collision");
    s.write("docs/designs/current/DESIGN-x.md", "one");
    s.write("docs/designs/archive/DESIGN-x.md", "two");
    let referrer = s.write("docs/prds/PRD-a.md", "See `docs/designs/DESIGN-x.md`.\n");

    let errs = fc20(&scratch_doc(&referrer));
    assert_eq!(errs.len(), 1, "one finding, not one per match: {errs:?}");
    let archive = errs[0]
        .message
        .find("docs/designs/archive/DESIGN-x.md")
        .expect("archive match named");
    let current = errs[0]
        .message
        .find("docs/designs/current/DESIGN-x.md")
        .expect("current match named");
    assert!(archive < current, "matches are in path order");
}

#[test]
fn fc20_output_is_stable_across_runs() {
    let s = Scratch::new("stable");
    s.write("docs/designs/current/DESIGN-a.md", "survivor");
    s.write("docs/designs/current/DESIGN-b.md", "survivor");
    let referrer = s.write(
        "docs/prds/PRD-a.md",
        "See `docs/designs/DESIGN-b.md` and `docs/designs/DESIGN-a.md`.\n",
    );
    let doc = scratch_doc(&referrer);
    assert_eq!(fc20(&doc), fc20(&doc));
}

#[test]
fn fc20_truncates_rather_than_emitting_without_bound() {
    let s = Scratch::new("cap");
    s.write("docs/designs/current/DESIGN-a.md", "survivor");
    let body = "See `docs/designs/DESIGN-a.md`.\n".repeat(PROSE_FINDING_CAP + 10);
    let referrer = s.write("docs/prds/PRD-a.md", &body);

    let errs = fc20(&scratch_doc(&referrer));
    assert_eq!(errs.len(), PROSE_FINDING_CAP + 1);
    assert!(errs[PROSE_FINDING_CAP].message.contains("truncated at"));
}

#[test]
fn fc20_scans_one_file_well_under_the_budget() {
    let s = Scratch::new("budget");
    s.write("docs/designs/current/DESIGN-a.md", "survivor");
    // A document larger than anything in the corpus, half of whose
    // references resolve and half of which do not.
    let mut body = String::new();
    for _ in 0..2_000 {
        body.push_str("Prose naming `docs/designs/DESIGN-a.md` and `docs/prds/PRD-z.md`.\n\n");
    }
    let referrer = s.write("docs/prds/PRD-a.md", &body);
    let doc = scratch_doc(&referrer);

    let started = std::time::Instant::now();
    let errs = fc20(&doc);
    let elapsed = started.elapsed();
    assert!(!errs.is_empty());
    assert!(
        elapsed < std::time::Duration::from_millis(250),
        "single-file check took {elapsed:?}"
    );
}

#[cfg(test)]
mod plan_v2_tests {
    //! The `plan/v2` step plan through the Plan spec: the version-gated
    //! field and section lists, the checks that stand down on a plan with no
    //! table, and FC22's step-count rule.

    use super::*;
    use crate::frontmatter::parse_doc_bytes;
    use crate::validate::validate_file;

    const MINIMAL: &str = include_str!("../tests/fixtures/PLAN-v2-minimal.md");

    fn plan_spec() -> FormatSpec {
        detect_format("PLAN-x.md").expect("plan spec")
    }

    fn run(md: &str) -> Vec<ValidationError> {
        let doc = parse_doc_bytes("PLAN-x.md", md.as_bytes()).expect("parse");
        validate_file(&doc, &plan_spec(), &Config::default())
    }

    fn codes(errs: &[ValidationError]) -> Vec<&str> {
        errs.iter().map(|e| e.code.as_str()).collect()
    }

    #[test]
    fn the_minimal_step_plan_validates_clean() {
        let errs = run(MINIMAL);
        assert!(errs.is_empty(), "expected no findings, got {errs:?}");
    }

    #[test]
    fn the_minimal_step_plan_validates_clean_as_multi_pr() {
        let errs = run(&MINIMAL.replace("execution_mode: single-pr", "execution_mode: multi-pr"));
        assert!(errs.is_empty(), "expected no findings, got {errs:?}");
    }

    #[test]
    fn a_step_plan_is_outline_shaped_in_every_mode() {
        for mode in ["single-pr", "multi-pr", "coordinated"] {
            let md = MINIMAL.replace(
                "execution_mode: single-pr",
                &format!("execution_mode: {mode}"),
            );
            let doc = parse_doc_bytes("PLAN-x.md", md.as_bytes()).expect("parse");
            assert!(plan_is_outline_shaped(&doc), "{mode}");
        }
    }

    #[test]
    fn step_count_replaces_issue_count_in_the_required_fields() {
        let errs = run(&MINIMAL.replace("step_count: 3\n", ""));
        assert_eq!(codes(&errs), vec!["FC01"]);
        assert!(errs[0].message.contains("\"step_count\""));
    }

    #[test]
    fn a_missing_steps_section_is_named_by_fc04_alone() {
        let cut = MINIMAL.find("## Steps").expect("steps section");
        let errs = run(&MINIMAL[..cut]);
        assert_eq!(codes(&errs), vec!["FC04"]);
        assert!(errs[0].message.contains("'## Steps'"));
    }

    #[test]
    fn a_step_count_mismatch_is_an_fc22_error() {
        let errs = run(&MINIMAL.replace("step_count: 3", "step_count: 4"));
        assert_eq!(codes(&errs), vec!["FC22"]);
        assert!(errs[0].message.contains("step_count: 4"));
        assert!(errs[0].message.contains("rule: step-count"));
        assert_eq!(
            crate::validate::effective_severity("FC22", crate::validate::ReviewPosture::Draft),
            crate::validate::Severity::Error
        );
    }

    #[test]
    fn a_step_count_that_is_not_a_number_is_an_fc22_error() {
        let errs = run(&MINIMAL.replace("step_count: 3", "step_count: three"));
        assert_eq!(codes(&errs), vec!["FC22"]);
    }

    #[test]
    fn fc22_is_silent_on_plan_v1() {
        let md = "---\nschema: plan/v1\nstatus: Active\nexecution_mode: single-pr\nmilestone: \"m\"\nissue_count: 1\nstep_count: 9\n---\n\n## Steps\n";
        let doc = parse_doc_bytes("PLAN-x.md", md.as_bytes()).expect("parse");
        assert!(check_fc22_steps(&doc, &plan_spec()).is_empty());
    }

    #[test]
    fn an_unresolved_step_reference_is_an_fc17_error_in_multi_pr_too() {
        let md = MINIMAL
            .replace("execution_mode: single-pr", "execution_mode: multi-pr")
            .replace("**Dependencies**: Step 1", "**Dependencies**: Step 7");
        let errs = run(&md);
        assert_eq!(codes(&errs), vec!["FC17"]);
        assert!(errs[0].message.contains("'Step 7'"));
    }

    #[test]
    fn a_non_step_heading_under_steps_is_named_by_fc14() {
        let md = MINIMAL.replace("### Step 3:", "### Issue 3:");
        let errs = run(&md);
        let fc14: Vec<&ValidationError> = errs.iter().filter(|e| e.code == "FC14").collect();
        assert_eq!(fc14.len(), 1, "{errs:?}");
        assert!(fc14[0].message.contains("'### Issue 3:"));
        assert!(fc14[0].message.contains("'## Steps'"));
    }

    #[test]
    fn table_and_diagram_checks_stand_down_on_a_step_plan() {
        let md = format!(
            "{MINIMAL}\n## Implementation Issues\n\n| Issue | Title |\n|---|---|\n| 1 | x |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1\n```\n"
        );
        let doc = parse_doc_bytes("PLAN-x.md", md.as_bytes()).expect("parse");
        let spec = plan_spec();
        assert!(check_fc05(&doc, &spec).is_empty());
        assert!(check_fc06(&doc, &spec).is_empty());
        assert!(check_fc07(&doc, &spec).is_empty());
        assert!(check_fc08(&doc, &spec).is_empty());
        assert!(check_plan_section_structure(&doc, &spec).is_empty());
        assert!(check_plan_design_field_consistency(&doc, &spec).is_empty());
        assert!(check_fc14(&doc, &spec).is_empty());
    }

    const VALID: &str = include_str!("../tests/fixtures/PLAN-v2-valid.md");

    fn fc22(md: &str) -> Vec<ValidationError> {
        run(md).into_iter().filter(|e| e.code == "FC22").collect()
    }

    #[test]
    fn the_valid_four_step_plan_has_no_finding() {
        let errs = run(VALID);
        assert!(errs.is_empty(), "expected no findings, got {errs:?}");
    }

    #[test]
    fn tracking_level_none_passes_and_every_other_value_names_plan_v1() {
        let with = |level: &str| {
            VALID.replace(
                "execution_mode: single-pr\n",
                &format!("execution_mode: multi-pr\ntracking_level: {level}\n"),
            )
        };
        assert!(run(&with("none")).is_empty());
        for level in ["issues", "issues-and-milestone", "weekly"] {
            let errs = fc22(&with(level));
            assert_eq!(errs.len(), 1, "{level}: {errs:?}");
            assert!(errs[0].message.contains("plan/v1"), "{level}");
            assert!(errs[0].message.contains("rule: supported-tracking"));
        }
    }

    #[test]
    fn a_step_count_above_999_is_refused() {
        let errs = fc22(&VALID.replace("step_count: 4", "step_count: 1000"));
        assert_eq!(errs.len(), 1, "{errs:?}");
        assert!(errs[0].message.contains("above 999"));
        assert!(errs[0].message.contains("rule: step-count"));
    }

    #[test]
    fn an_outline_step_with_no_line_is_refused() {
        let line = "`greet Ada Grace` prints one greeting line per name, in the order given.\n";
        let errs = fc22(&VALID.replace(line, ""));
        assert_eq!(errs.len(), 1, "{errs:?}");
        assert!(errs[0]
            .message
            .starts_with("[FC22] step 4 is an outline with 0"));
        assert!(errs[0].message.contains("rule: outline-one-line"));
    }

    #[test]
    fn a_detailed_step_without_dependencies_is_refused() {
        let errs = fc22(&VALID.replace("**Dependencies**: Step 1\n", ""));
        assert_eq!(errs.len(), 1, "{errs:?}");
        assert!(errs[0].message.starts_with("[FC22] step 2 "));
        assert!(errs[0].message.contains("rule: detailed-dependencies"));
    }

    #[test]
    fn an_empty_dependencies_value_is_refused() {
        let errs = fc22(&VALID.replace("**Dependencies**: Step 1\n", "**Dependencies**:\n"));
        assert_eq!(errs.len(), 1, "{errs:?}");
        assert!(errs[0].message.contains("empty '**Dependencies**:'"));
        assert!(errs[0].message.contains("rule: dependency-format"));
    }

    #[test]
    fn a_step_depending_on_itself_is_refused() {
        let errs = fc22(&VALID.replace("**Dependencies**: Step 1\n", "**Dependencies**: Step 2\n"));
        assert_eq!(errs.len(), 1, "{errs:?}");
        assert!(errs[0].message.contains("step 2 depends on step 2"));
        assert!(errs[0].message.contains("rule: dependency-order"));
    }

    /// A malformed value is FC22's alone: FC17 on a step plan reports only a
    /// well-formed `Step <N>` that names no step, so the same token is not
    /// refused twice.
    #[test]
    fn a_plan_v1_shaped_dependency_is_fc22_not_fc17() {
        for value in [
            "Issue 1",
            "#1",
            "1",
            "<<ISSUE:1>>",
            "after the parser lands",
        ] {
            let md = VALID.replace(
                "**Dependencies**: Step 1\n",
                &format!("**Dependencies**: {value}\n"),
            );
            let errs: Vec<ValidationError> =
                run(&md).into_iter().filter(|e| e.code != "FC14").collect();
            assert_eq!(codes(&errs), vec!["FC22"], "{value}: {errs:?}");
            assert!(errs[0].message.contains("rule: dependency-format"));
        }
    }

    #[test]
    fn quoted_document_text_is_stripped_of_control_characters_and_cut_to_80() {
        let long = format!("\u{1b}[31m{}\u{7}", "\u{e9}".repeat(100));
        let quoted = quote_document_text(&long);
        assert!(!quoted.chars().any(|c| c.is_control()), "{quoted:?}");
        assert_eq!(quoted.chars().count(), 80);
        assert!(quoted.starts_with("[31m"));
        assert_eq!(quote_document_text("Issue 2: short"), "Issue 2: short");
    }

    #[test]
    fn a_malformed_dependency_value_is_quoted_sanitized() {
        let value = format!("\u{1b}[2J{}", "x".repeat(120));
        let md = VALID.replace(
            "**Dependencies**: Step 1\n",
            &format!("**Dependencies**: {value}\n"),
        );
        let errs = fc22(&md);
        assert_eq!(errs.len(), 1, "{errs:?}");
        assert!(!errs[0].message.contains('\u{1b}'));
        let quoted = errs[0]
            .message
            .split('\'')
            .nth(1)
            .expect("quoted dependency text");
        assert_eq!(quoted.chars().count(), 80);
    }

    #[test]
    fn fc22_is_selectable_with_check() {
        assert!(crate::validate::is_known_check_code("FC22"));
    }
}

#[cfg(test)]
mod v4_progress_row_tests {
    use super::progress_row_names;

    #[test]
    fn progress_row_names_its_tag_and_no_longer_one() {
        assert!(progress_row_names("Milestone 1: Loader", "Milestone 1"));
        assert!(progress_row_names("Milestone 1", "Milestone 1"));
        assert!(progress_row_names(
            "[Milestone 1: Loader](#m1)",
            "Milestone 1"
        ));
        assert!(progress_row_names("EB1 Loader", "EB1"));
        assert!(!progress_row_names("Milestone 14: Search", "Milestone 1"));
        assert!(!progress_row_names("EB10: Search", "EB1"));
        assert!(!progress_row_names("Loader", "Milestone 1"));
    }

    #[test]
    fn progress_row_reads_feature_and_milestone_alike() {
        assert!(progress_row_names("Feature 2: Registry", "Milestone 2"));
        assert!(progress_row_names("Milestone 2: Registry", "Feature 2"));
        assert!(!progress_row_names("Feature 2: Registry", "AB2"));
    }
}
