//! Status-transition engine for shirabe doc types.
//!
//! Consolidates the seven per-skill `transition-status.sh` scripts behind one
//! declarative spec table interpreted by a single engine, per
//! `DESIGN-transition-script-consolidation.md`.
//!
//! ## Scope of this module (Issue 1)
//!
//! The [`TransitionSpec`] table is shaped for the full design — it carries the
//! status set, the transition [`Rule`], and stub fields for the later concerns
//! ([`Precondition`], [`Moves`], [`ExtraInput`], [`BodyTemplate`],
//! [`ResultFields`]) so the table is the one place each type's rules live.
//! Issue 1 only wires the engine to enforce **status membership** plus the
//! base frontmatter/body rewrite for the membership-only / no-move /
//! no-precondition path (prd, roadmap, brief base behavior). Graph evaluation,
//! preconditions, moves, extra inputs, and the idempotent short-circuit's
//! interaction with the extra-input gate land in Issues 2 and 3.
//!
//! ## Read vs. write
//!
//! The read path reuses the existing read-only frontmatter parser
//! ([`crate::frontmatter::parse_doc`]) and [`crate::detect_format`]. The write
//! path is a targeted line replacement (mirroring the scripts' `sed`/`awk`),
//! **not** a YAML re-serialization, so untouched bytes are preserved exactly.

use std::fmt;
use std::fs;
use std::io;
use std::path::Path;

use crate::detect_format;
use crate::frontmatter::{self, ParseError};

// ---------------------------------------------------------------------------
// Spec table
// ---------------------------------------------------------------------------

/// The transition rule for a type.
///
/// `MembershipOnly` types (prd) accept any valid status as a target with no
/// ordering constraint. `Graph` types (vision, strategy, roadmap, brief)
/// restrict transitions to an explicit edge list. `EntryGuard` types (design)
/// accept any valid status as a target except one guarded status, which may
/// only be entered from a named set of current statuses; every move out of the
/// guarded status stays open.
///
/// The `Graph` variant also carries the script-faithful rejection surface so
/// the engine reproduces each script's `validate_transition` byte-for-byte: a
/// terminal status (whose presence as the *current* status blocks every
/// transition), the terminal-status error message, and the per-edge rejection
/// messages for the named illegal pairs the scripts enumerate. Any illegal
/// `(from, to)` not in `rejections` falls back to the generic
/// `"Invalid transition: <from> -> <to>"` message the scripts' `*)` arm emits.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Rule {
    /// Any valid status is a legal target.
    MembershipOnly,
    /// An ordered transition graph with the scripts' rejection messages.
    Graph(Graph),
    /// Any valid status is a legal target, except that one status may only be
    /// entered from the statuses the guard names.
    EntryGuard(EntryGuard),
}

/// The entry-guard rule's data: the guarded status, the current statuses it
/// may be entered from, and the explanation appended to the rejection.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EntryGuard {
    /// The guarded target status.
    pub status: String,
    /// The current statuses from which a move into `status` is legal.
    pub only_from: Vec<String>,
    /// The explanation appended to the `Invalid transition` message when a
    /// move into `status` is refused.
    pub message: String,
}

impl EntryGuard {
    /// Evaluate `current -> target` against the guard. A move whose target is
    /// not the guarded status is always `Ok(())`, so moves out of the guarded
    /// status are never restricted. A move into the guarded status from a
    /// status outside `only_from` is an exit-2 [`TransitionError`].
    fn evaluate(&self, current: &str, target: &str) -> Result<(), TransitionError> {
        if target != self.status || self.only_from.iter().any(|from| from == current) {
            return Ok(());
        }
        Err(TransitionError::new(
            2,
            format!(
                "Invalid transition: {} -> {}. {}",
                current, target, self.message
            ),
        ))
    }
}

/// The graph rule's data: legal edges plus the script-faithful rejection
/// messages and terminal-status handling.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Graph {
    /// The legal `(from, to)` edges.
    pub edges: Vec<(String, String)>,
    /// The terminal status: when it is the *current* status, every transition
    /// is rejected with `terminal_message` (the scripts' first guard).
    pub terminal: String,
    /// The error message emitted when the current status is `terminal`.
    pub terminal_message: String,
    /// Per-edge rejection messages for the named illegal `(from, to)` pairs the
    /// scripts enumerate before their generic `*)` fallback.
    pub rejections: Vec<(String, String, String)>,
}

impl Graph {
    /// Evaluate `current -> target` against the graph, reproducing the scripts'
    /// `validate_transition`: terminal guard first, then legal edges, then the
    /// named rejections, then the generic fallback. Returns `Ok(())` for a
    /// legal edge or an exit-2 [`TransitionError`] with the script's message.
    fn evaluate(&self, current: &str, target: &str) -> Result<(), TransitionError> {
        if current == self.terminal {
            return Err(TransitionError::new(2, self.terminal_message.clone()));
        }
        if self
            .edges
            .iter()
            .any(|(from, to)| from == current && to == target)
        {
            return Ok(());
        }
        if let Some((_, _, message)) = self
            .rejections
            .iter()
            .find(|(from, to, _)| from == current && to == target)
        {
            return Err(TransitionError::new(2, message.clone()));
        }
        Err(TransitionError::new(
            2,
            format!("Invalid transition: {} -> {}", current, target),
        ))
    }
}

/// Deterministic, document-local precondition gates.
///
/// Stub for Issue 2. The design limits preconditions to checks that need no
/// network or other documents (the existing Open-Questions-resolved and
/// non-empty-features gates).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Precondition {
    /// No precondition.
    None,
    /// Open Questions must be resolved (vision/strategy Draft -> Accepted).
    OpenQuestionsResolved,
    /// At least N feature headings -- classic `### Feature N:` or the
    /// strategy-derived `### <PREFIX><N>:` form (roadmap Draft -> Active,
    /// N = 1); on `roadmap/v3`, milestone headings inside `## Milestones`
    /// only (see `validate_features_count`). A roadmap is a strategy's progress ledger, so one feature is
    /// a coherent roadmap; the gate only rejects a roadmap with no features
    /// at all, which has nothing to track.
    MinFeatures(usize),
}

/// Directory moves keyed by the status that triggers them.
///
/// Stub for Issue 3. Each entry maps a status to the repo-relative target
/// directory the document is `git mv`'d into when it reaches that status.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Moves {
    /// `(status, target_directory)` pairs. Empty for types that never move
    /// (prd, roadmap, brief).
    pub entries: Vec<(String, String)>,
}

/// Per-type extra-input requirement.
///
/// Stub for Issue 3. The `missing_code` records the per-type exit code for a
/// missing required input: 1 for design's `--superseded-by` (treated as an
/// invalid-arguments error), 2 for strategy's `--reason`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ExtraInput {
    /// No extra input.
    None,
    /// `--superseded-by <path>`: required for design Superseded, optional for
    /// vision Sunset.
    SupersededBy {
        required: bool,
        target_status: String,
        missing_code: i32,
    },
    /// `--reason <text>`: required and sanitized for strategy Sunset.
    Reason {
        required: bool,
        sanitized: bool,
        target_status: String,
        missing_code: i32,
    },
}

/// The body `## Status` rewrite template for a type.
///
/// Most types write the bare status word; prd rewrites the full status line
/// (so multi-word `In Progress` round-trips). The non-bare move templates land
/// in Issue 3.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BodyTemplate {
    /// Write the bare target status word (roadmap, brief, vision/strategy/
    /// design pre-move).
    BareStatus,
    /// Rewrite the entire matched status line, not just the first word (prd).
    FullStatusLine,
    /// `Superseded by [name](path)` (design Superseded). Stub for Issue 3.
    SupersededBy,
    /// `Sunset: superseded by [name](path)` (vision Sunset). Stub for Issue 3.
    SunsetSupersededBy,
    /// `Sunset: <reason>` (strategy Sunset). Stub for Issue 3.
    SunsetReason,
}

/// The JSON result-field shape for a type.
///
/// The per-type result shapes stay divergent (the PRD chose preserve-over-
/// unify). prd and brief emit the four base fields; comp adds a bare `moved`
/// (always false, COMP docs never move) without a `new_path`; roadmap adds
/// `new_path` and `moved`; the move types append `superseded_by` / `reason`
/// after `moved` when the corresponding extra input was supplied (matching the
/// scripts' `json_success`, which only emits the trailing field when non-empty).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ResultFields {
    /// `{success, doc_path, old_status, new_status}` (prd, brief).
    Base,
    /// Base plus a bare `moved` (always false) but no `new_path` (comp). The
    /// comp script's `json_success` emits `moved: false` because COMP docs
    /// never change directory, yet it never reports a `new_path`.
    WithMoved,
    /// Base plus `new_path` and `moved` (roadmap, design, vision, strategy).
    WithPath,
}

/// An optional trailing JSON field on a `WithPath` result, mirroring the
/// scripts' `json_success` sixth argument: design/vision emit `superseded_by`,
/// strategy emits `reason`, and only when the value is present and non-empty.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ExtraField {
    /// No trailing field (roadmap, or a move type called without its flag).
    None,
    /// `"superseded_by": <path>` (design Superseded, vision Sunset).
    SupersededBy(String),
    /// `"reason": <text>` (strategy Sunset).
    Reason(String),
}

/// A declarative descriptor for one doc type's transition behavior.
///
/// The seven specs live in one table ([`transition_spec`]); the engine
/// interprets them. This is the single place a transition rule changes.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TransitionSpec {
    /// The format name from `FormatSpec.name` (e.g. "PRD", "Roadmap").
    pub format_name: String,
    /// The valid status set for the type, in canonical order.
    pub statuses: Vec<String>,
    /// The transition rule (membership-only, an ordered graph, or an entry
    /// guard).
    pub rule: Rule,
    /// Deterministic, document-local precondition gate. Stub for Issue 2.
    pub precondition: Precondition,
    /// Directory moves keyed by triggering status. Stub for Issue 3.
    pub moves: Moves,
    /// Per-type extra-input requirement. Stub for Issue 3.
    pub extra_input: ExtraInput,
    /// The body `## Status` rewrite template.
    pub body_template: BodyTemplate,
    /// The JSON result-field shape.
    pub result_fields: ResultFields,
}

fn s(values: &[&str]) -> Vec<String> {
    values.iter().map(|v| (*v).to_string()).collect()
}

fn edges(pairs: &[(&str, &str)]) -> Vec<(String, String)> {
    pairs
        .iter()
        .map(|(a, b)| (a.to_string(), b.to_string()))
        .collect()
}

fn rejections(triples: &[(&str, &str, &str)]) -> Vec<(String, String, String)> {
    triples
        .iter()
        .map(|(a, b, c)| (a.to_string(), b.to_string(), c.to_string()))
        .collect()
}

/// Return the [`TransitionSpec`] for a format name (`FormatSpec.name`), or
/// `None` if the format has no transition behavior.
///
/// The PLAN type is included under the unified PLAN lifecycle
/// (Draft -> Active -> Done -> DELETED): the subcommand accepts the
/// in-tree transitions (Draft -> Active and Active -> Done) without
/// any GitHub-side effects. The Draft -> Active gate is purely a
/// frontmatter edit here; the gate difference (auto when no issues
/// are created, human approval when they are) is enforced out-of-
/// band by the calling skill, not by this subcommand. Deletion at
/// Done is performed by the cascade (`git rm`), not by `transition`.
pub fn transition_spec(format_name: &str) -> Option<TransitionSpec> {
    transition_table()
        .into_iter()
        .find(|spec| spec.format_name == format_name)
}

/// The full seven-entry transition spec table.
///
/// Status sets and the membership/graph rule are filled for all six types;
/// the precondition / moves / extra-input / move-template fields are shaped
/// per the design and populated by later issues.
pub fn transition_table() -> Vec<TransitionSpec> {
    vec![
        TransitionSpec {
            format_name: "VISION".to_string(),
            statuses: s(&["Draft", "Accepted", "Active", "Sunset"]),
            rule: Rule::Graph(Graph {
                edges: edges(&[
                    ("Draft", "Accepted"),
                    ("Accepted", "Active"),
                    ("Active", "Sunset"),
                ]),
                terminal: "Sunset".to_string(),
                terminal_message: "Sunset is a terminal status; no further transitions allowed"
                    .to_string(),
                rejections: rejections(&[
                    (
                        "Draft",
                        "Active",
                        "Draft cannot transition directly to Active; must be Accepted first",
                    ),
                    (
                        "Draft",
                        "Sunset",
                        "Draft cannot transition to Sunset; delete the document instead",
                    ),
                    ("Active", "Accepted", "Active cannot regress to Accepted"),
                    ("Active", "Draft", "Active cannot regress to Draft"),
                    ("Accepted", "Draft", "Accepted cannot regress to Draft"),
                ]),
            }),
            precondition: Precondition::OpenQuestionsResolved,
            moves: Moves {
                entries: vec![("Sunset".to_string(), "docs/visions/sunset".to_string())],
            },
            extra_input: ExtraInput::SupersededBy {
                required: false,
                target_status: "Sunset".to_string(),
                missing_code: 1,
            },
            body_template: BodyTemplate::SunsetSupersededBy,
            result_fields: ResultFields::WithPath,
        },
        TransitionSpec {
            format_name: "Strategy".to_string(),
            statuses: s(&["Draft", "Accepted", "Active", "Sunset"]),
            // Strategy's graph includes Accepted -> Sunset, which vision lacks.
            rule: Rule::Graph(Graph {
                edges: edges(&[
                    ("Draft", "Accepted"),
                    ("Accepted", "Active"),
                    ("Accepted", "Sunset"),
                    ("Active", "Sunset"),
                ]),
                terminal: "Sunset".to_string(),
                terminal_message: "Sunset is a terminal status; no further transitions allowed"
                    .to_string(),
                rejections: rejections(&[
                    (
                        "Draft",
                        "Active",
                        "Draft cannot transition directly to Active; must be Accepted first",
                    ),
                    (
                        "Draft",
                        "Sunset",
                        "Draft cannot transition to Sunset; delete the document instead",
                    ),
                    ("Active", "Accepted", "Active cannot regress to Accepted"),
                    ("Active", "Draft", "Active cannot regress to Draft"),
                    ("Accepted", "Draft", "Accepted cannot regress to Draft"),
                ]),
            }),
            precondition: Precondition::OpenQuestionsResolved,
            moves: Moves {
                entries: vec![("Sunset".to_string(), "docs/strategies/sunset".to_string())],
            },
            extra_input: ExtraInput::Reason {
                required: true,
                sanitized: true,
                target_status: "Sunset".to_string(),
                missing_code: 2,
            },
            body_template: BodyTemplate::SunsetReason,
            result_fields: ResultFields::WithPath,
        },
        TransitionSpec {
            format_name: "Roadmap".to_string(),
            statuses: s(&["Draft", "Active", "Done"]),
            rule: Rule::Graph(Graph {
                edges: edges(&[("Draft", "Active"), ("Active", "Done")]),
                terminal: "Done".to_string(),
                terminal_message:
                    "Done is a terminal status; roadmaps are permanent records once completed"
                        .to_string(),
                rejections: rejections(&[
                    (
                        "Draft",
                        "Done",
                        "Draft cannot transition directly to Done; must go through Active first",
                    ),
                    ("Active", "Draft", "Active cannot regress to Draft"),
                ]),
            }),
            precondition: Precondition::MinFeatures(1),
            moves: Moves::default(),
            extra_input: ExtraInput::None,
            body_template: BodyTemplate::BareStatus,
            result_fields: ResultFields::WithPath,
        },
        TransitionSpec {
            format_name: "Brief".to_string(),
            statuses: s(&["Draft", "Accepted", "Done"]),
            rule: Rule::Graph(Graph {
                edges: edges(&[("Draft", "Accepted"), ("Accepted", "Done")]),
                terminal: "Done".to_string(),
                terminal_message: "Done is a terminal status; no further transitions allowed"
                    .to_string(),
                rejections: rejections(&[
                    (
                        "Draft",
                        "Done",
                        "Draft cannot transition directly to Done; must be Accepted first",
                    ),
                    ("Accepted", "Draft", "Accepted cannot regress to Draft"),
                ]),
            }),
            precondition: Precondition::None,
            moves: Moves::default(),
            extra_input: ExtraInput::None,
            body_template: BodyTemplate::BareStatus,
            result_fields: ResultFields::Base,
        },
        TransitionSpec {
            format_name: "Comp".to_string(),
            statuses: s(&["Draft", "Accepted", "Done"]),
            // comp's graph mirrors brief's Draft/Accepted/Done lifecycle but
            // adds the Draft -> Done shortcut (a Draft analysis may close
            // directly). Done is terminal; COMP docs never move.
            rule: Rule::Graph(Graph {
                edges: edges(&[
                    ("Draft", "Accepted"),
                    ("Accepted", "Done"),
                    ("Draft", "Done"),
                ]),
                terminal: "Done".to_string(),
                terminal_message: "Done is a terminal status; no further transitions allowed"
                    .to_string(),
                rejections: rejections(&[("Accepted", "Draft", "Accepted cannot regress to Draft")]),
            }),
            precondition: Precondition::None,
            moves: Moves::default(),
            extra_input: ExtraInput::None,
            body_template: BodyTemplate::BareStatus,
            // comp emits a bare `moved: false` (no `new_path`); see WithMoved.
            result_fields: ResultFields::WithMoved,
        },
        TransitionSpec {
            format_name: "PRD".to_string(),
            statuses: s(&["Draft", "Accepted", "In Progress", "Done"]),
            rule: Rule::MembershipOnly,
            precondition: Precondition::None,
            moves: Moves::default(),
            extra_input: ExtraInput::None,
            // prd rewrites the full status line so multi-word values
            // ("In Progress") round-trip.
            body_template: BodyTemplate::FullStatusLine,
            result_fields: ResultFields::Base,
        },
        TransitionSpec {
            format_name: "Design".to_string(),
            statuses: s(&[
                "Draft",
                "Proposed",
                "Accepted",
                "Planned",
                "Current",
                "Superseded",
            ]),
            // A design is drafted at Draft and proposed from there. Once it
            // moves past Proposed it can't go back to Draft; every move out of
            // Draft stays open, since finalize-chain sends Draft designs
            // straight to Current.
            rule: Rule::EntryGuard(EntryGuard {
                status: "Draft".to_string(),
                only_from: s(&["Proposed"]),
                message: "A design moves into Draft only from Proposed.".to_string(),
            }),
            precondition: Precondition::None,
            moves: Moves {
                entries: vec![
                    ("Current".to_string(), "docs/designs/current".to_string()),
                    ("Superseded".to_string(), "docs/designs/archive".to_string()),
                ],
            },
            extra_input: ExtraInput::SupersededBy {
                required: true,
                target_status: "Superseded".to_string(),
                missing_code: 1,
            },
            body_template: BodyTemplate::SupersededBy,
            result_fields: ResultFields::WithPath,
        },
        TransitionSpec {
            format_name: "Plan".to_string(),
            statuses: s(&["Draft", "Active", "Done"]),
            // Unified PLAN lifecycle: Draft -> Active -> Done. The
            // gate difference between a no-issues activation (auto-
            // transition on /shirabe:plan completion) and an issue-
            // creating one (approval gate, then the issues) is
            // enforced by the calling skill out-of-band; this
            // subcommand only edits the on-disk status. Done is the
            // ephemeral marker that bridges to deletion (`git rm` is
            // performed by the cascade, not by `transition`).
            rule: Rule::Graph(Graph {
                edges: edges(&[("Draft", "Active"), ("Active", "Done")]),
                terminal: "Done".to_string(),
                terminal_message:
                    "Done is a terminal status; the PLAN file is deleted from the tree at this point"
                        .to_string(),
                rejections: rejections(&[
                    (
                        "Draft",
                        "Done",
                        "Draft cannot transition directly to Done; must go through Active first",
                    ),
                    ("Active", "Draft", "Active cannot regress to Draft"),
                ]),
            }),
            precondition: Precondition::None,
            moves: Moves::default(),
            extra_input: ExtraInput::None,
            body_template: BodyTemplate::BareStatus,
            result_fields: ResultFields::Base,
        },
    ]
}

// ---------------------------------------------------------------------------
// Engine
// ---------------------------------------------------------------------------

/// A successful transition outcome, ready for JSON rendering.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Outcome {
    /// The document path (unchanged in Issue 1; types never move yet).
    pub doc_path: String,
    /// The status the document held before the transition.
    pub old_status: String,
    /// The status the document holds after the transition.
    pub new_status: String,
    /// The path after a move; equals `doc_path` for non-moving types.
    pub new_path: String,
    /// Whether the file moved.
    pub moved: bool,
    /// The result-field shape, controlling which fields render to JSON.
    pub result_fields: ResultFields,
    /// The optional trailing extra field (`superseded_by` / `reason`), emitted
    /// after `moved` on a `WithPath` result when present.
    pub extra_field: ExtraField,
    /// The files whose inbound references the move repointed, in
    /// `git ls-files` order. Empty for a non-moving transition, and empty on
    /// a second run over a tree that already names the new path.
    ///
    /// Deliberately absent from [`Outcome::to_json`]. That envelope is
    /// pinned byte-for-byte against the shell scripts it replaced, and its
    /// consumers parse `success` / `code` / `new_path`; the repoint report
    /// is operator-facing and goes to stderr.
    pub repointed: Vec<crate::repoint::FileRewrite>,
}

impl Outcome {
    /// Render the per-type JSON result exactly as the scripts' `json_success`
    /// helper does: a 2-space-indented object with a trailing newline, key
    /// order preserved.
    pub fn to_json(&self) -> String {
        let mut out = String::from("{\n");
        out.push_str("  \"success\": true,\n");
        out.push_str(&format!(
            "  \"doc_path\": {},\n",
            json_string(&self.doc_path)
        ));
        out.push_str(&format!(
            "  \"old_status\": {},\n",
            json_string(&self.old_status)
        ));
        match self.result_fields {
            ResultFields::Base => {
                out.push_str(&format!(
                    "  \"new_status\": {}\n",
                    json_string(&self.new_status)
                ));
            }
            ResultFields::WithMoved => {
                // comp: `new_status` then a bare `moved` (always false), no
                // `new_path` and no trailing extra field.
                out.push_str(&format!(
                    "  \"new_status\": {},\n",
                    json_string(&self.new_status)
                ));
                out.push_str(&format!("  \"moved\": {}\n", self.moved));
            }
            ResultFields::WithPath => {
                out.push_str(&format!(
                    "  \"new_status\": {},\n",
                    json_string(&self.new_status)
                ));
                out.push_str(&format!(
                    "  \"new_path\": {},\n",
                    json_string(&self.new_path)
                ));
                // The trailing extra field, when present, follows `moved` (so
                // `moved` gains a comma); matching the scripts' `json_success`
                // which only emits the sixth field when non-empty.
                match &self.extra_field {
                    ExtraField::None => {
                        out.push_str(&format!("  \"moved\": {}\n", self.moved));
                    }
                    ExtraField::SupersededBy(value) => {
                        out.push_str(&format!("  \"moved\": {},\n", self.moved));
                        out.push_str(&format!("  \"superseded_by\": {}\n", json_string(value)));
                    }
                    ExtraField::Reason(value) => {
                        out.push_str(&format!("  \"moved\": {},\n", self.moved));
                        out.push_str(&format!("  \"reason\": {}\n", json_string(value)));
                    }
                }
            }
        }
        out.push_str("}\n");
        out
    }
}

/// A transition failure carrying the script-faithful exit code and message.
///
/// The `code` is the 1/2/3 exit code; `message` is the human-readable reason.
/// Rendered to stderr by [`TransitionError::to_json`] with a matching `code`
/// field, exactly as the scripts' `json_error` helper does.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TransitionError {
    pub code: i32,
    pub message: String,
}

impl TransitionError {
    fn new(code: i32, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    /// Render the error JSON exactly as the scripts' `json_error` helper:
    /// `{success: false, error: <message>, code: <code>}`, 2-space indented,
    /// trailing newline.
    pub fn to_json(&self) -> String {
        format!(
            "{{\n  \"success\": false,\n  \"error\": {},\n  \"code\": {}\n}}\n",
            json_string(&self.message),
            self.code
        )
    }
}

impl fmt::Display for TransitionError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{} (code {})", self.message, self.code)
    }
}

impl std::error::Error for TransitionError {}

/// Per-type extra inputs supplied on the command line.
///
/// Stub for Issue 3 (the engine does not yet consult these). Wired now so the
/// engine signature is stable across issues.
#[derive(Debug, Clone, Default)]
pub struct Flags {
    /// `--superseded-by <path>`.
    pub superseded_by: Option<String>,
    /// `--reason <text>`.
    pub reason: Option<String>,
}

/// Run a transition on `file` to the canonical status `target_status`.
///
/// The step order matches the scripts so parity holds.
///
/// 1. `detect_format(basename)` -> type, or exit 1 ("cannot determine artifact
///    type"). A missing file is exit 1, and a file outside the repo work tree
///    is refused.
/// 2. Parse the current status from frontmatter (preferred) or the body
///    `## Status` line; an unparseable status is exit 1.
/// 3. The target must be a known status for the type, else exit 2.
/// 4. Extra-input gate: the per-`(type, target)` input (`--superseded-by`,
///    `--reason`) is validated, even when the move turns out to be a no-op.
/// 5. Idempotent short-circuit: target == current -> success no-op, before
///    the transition rule runs.
/// 6. Transition rule: a `Graph` type's edge must be legal, and an
///    `EntryGuard` type may enter its guarded status only from the statuses
///    the guard names; a refused move is exit 2 and leaves the file unchanged.
/// 7. Precondition: a failed document-local gate is exit 2.
/// 8. Apply edits: targeted `status:` frontmatter line replacement, the body
///    `## Status` rewrite per the type's template, and the extra frontmatter
///    field when supplied.
/// 9. Move the file when the target status has a directory, then repoint the
///    documents that named its old path.
/// 10. Return the [`Outcome`] for JSON rendering.
pub fn run_transition(
    file: &str,
    target_status: &str,
    flags: &Flags,
) -> Result<Outcome, TransitionError> {
    // Step 1: detect type.
    let spec = detect_format(basename(file))
        .and_then(|fmt| transition_spec(&fmt.name))
        .ok_or_else(|| {
            TransitionError::new(1, format!("cannot determine artifact type for: {}", file))
        })?;

    if !Path::new(file).is_file() {
        return Err(TransitionError::new(1, format!("doc not found: {}", file)));
    }

    // Path hardening (additive, per the design's Security section): the input
    // `<file>` must resolve inside the repo work tree. The scripts do not do
    // this; it is a deliberate, conscious break justified because every real
    // caller passes a repo-relative path. The doc's work-tree root, resolved
    // once here, also anchors the `--superseded-by` pointer check below.
    reject_outside_repo(file)?;
    let doc_root = repo_root_for(parent_dir(&absolute_path(file)));

    // Step 2: parse current status.
    let doc = frontmatter::parse_doc(file).map_err(parse_error_to_transition)?;
    let current_status = current_status(&doc, &spec)
        .ok_or_else(|| TransitionError::new(1, "could not extract status from doc".to_string()))?;

    // Step 3: target must be a known status for the type.
    if !spec.statuses.iter().any(|s| s == target_status) {
        return Err(TransitionError::new(
            2,
            format!(
                "Invalid status: {}. Must be one of: {}",
                target_status,
                spec.statuses.join(" ")
            ),
        ));
    }

    // Step 4: extra-input gate. This runs BEFORE the idempotent short-circuit
    // (per the design's step-4-before-5 ordering), so a re-run at the current
    // status still validates required inputs (design Superseded with no
    // `--superseded-by` is still exit 1; strategy Sunset with no/unsafe
    // `--reason` is still exit 2). Returns the trailing extra field to record
    // on the result when an optional/required input is present.
    let extra_field = extra_input_gate(&spec, target_status, flags, &doc_root)?;

    // Step 5: idempotent short-circuit.
    //
    // A no-op returns success directly without running the transition rule,
    // preconditions, edits, or the move (the design's step 5). The path is
    // unchanged and `moved` is false; the extra field (if any) is still
    // recorded, matching the scripts' idempotent `json_success` call which
    // passes the sixth argument through.
    if current_status == target_status {
        return Ok(success(
            &spec,
            file,
            &current_status,
            target_status,
            file,
            false,
            extra_field,
            Vec::new(),
        ));
    }

    // Step 6: transition rule. `Graph` types check the edge is legal (reusing
    // the scripts' terminal guard + per-edge rejection messages); illegal
    // edges are exit 2. `EntryGuard` types refuse a move into the guarded
    // status from any status the guard doesn't name (exit 2); it runs after
    // the no-op short-circuit, so staying at the guarded status succeeds.
    // `MembershipOnly` types are already covered by the step-3 membership
    // check above.
    match &spec.rule {
        Rule::Graph(graph) => graph.evaluate(&current_status, target_status)?,
        Rule::EntryGuard(guard) => guard.evaluate(&current_status, target_status)?,
        Rule::MembershipOnly => {}
    }

    // Step 7: precondition. A failed deterministic, document-local gate is
    // exit 2.
    check_precondition(&spec, &doc, &current_status, target_status)?;

    // Step 8: apply edits (read the file, rewrite, write back). The rewrite
    // covers the `status:` frontmatter line, the body `## Status` line (per the
    // type's template), and the extra frontmatter field (`superseded_by` /
    // `sunset_reason`) when supplied.
    let original = fs::read_to_string(file)
        .map_err(|e| TransitionError::new(3, format!("Failed to read file: {}", io_text(&e))))?;
    let updated = rewrite(&original, &doc, &spec, target_status, flags);
    fs::write(file, updated)
        .map_err(|e| TransitionError::new(3, format!("Failed to write file: {}", io_text(&e))))?;

    // Step 9: move. If the spec moves on this target status and the doc is not
    // already in the target directory, `git mv` (or `mv` outside a repo) into
    // it; a file-operation failure (e.g. target exists) is exit 3.
    let old_rel = normalized_path(file);
    let (new_path, moved) = maybe_move(&spec, file, target_status)?;

    // Step 9a: repoint. A move that relocated the file leaves every document
    // naming the old path wrong, and the command holds both paths, so the
    // rewrite is determined rather than inferred. This is the half that stops
    // the defect recurring; FC20 only ever sees moves that predate it.
    //
    // A repoint failure is the transition's failure: it exits non-zero and the
    // move is not reported as successful, because a move whose inbound
    // references were only partly repaired is not a state to report as done.
    let repointed = if moved {
        crate::repoint::repoint_references(&doc_root, &old_rel, &new_path)
            .map_err(|e| TransitionError::new(3, e.message()))?
    } else {
        Vec::new()
    };

    // Step 10: assemble the result.
    Ok(success(
        &spec,
        file,
        &current_status,
        target_status,
        &new_path,
        moved,
        extra_field,
        repointed,
    ))
}

/// The extra-input gate: validate the per-`(type, target)` extra input and
/// return the trailing [`ExtraField`] to record on the result.
///
/// Reproduces the scripts' argument handling:
/// - design Superseded: `--superseded-by` required; missing is exit 1 (the
///   scripts treat it as an invalid-arguments error). Records `superseded_by`.
/// - vision Sunset: `--superseded-by` optional; recorded when present.
/// - strategy Sunset: `--reason` required and sanitized; missing/unsafe is
///   exit 2. Records `reason`.
///
/// The gate only fires when `target_status` matches the spec's `target_status`;
/// for any other target the extra input is ignored (mirroring the scripts,
/// which only consult the third argument on the moving status).
fn extra_input_gate(
    spec: &TransitionSpec,
    target_status: &str,
    flags: &Flags,
    doc_root: &Path,
) -> Result<ExtraField, TransitionError> {
    match &spec.extra_input {
        ExtraInput::None => Ok(ExtraField::None),
        ExtraInput::SupersededBy {
            required,
            target_status: gate_status,
            missing_code,
        } => {
            if target_status != gate_status {
                return Ok(ExtraField::None);
            }
            match flags.superseded_by.as_deref() {
                Some(path) if !path.is_empty() => {
                    // Additive hardening: the supersession pointer must resolve
                    // inside the *doc's* work tree (not its own), like `<file>`.
                    reject_outside_root(path, doc_root)?;
                    Ok(ExtraField::SupersededBy(path.to_string()))
                }
                _ => {
                    if *required {
                        Err(TransitionError::new(
                            *missing_code,
                            format!(
                                "{} status requires path to superseding document \
                                 (--superseded-by)",
                                gate_status
                            ),
                        ))
                    } else {
                        Ok(ExtraField::None)
                    }
                }
            }
        }
        ExtraInput::Reason {
            required,
            sanitized,
            target_status: gate_status,
            missing_code,
        } => {
            if target_status != gate_status {
                return Ok(ExtraField::None);
            }
            match flags.reason.as_deref() {
                Some(reason) if !reason.is_empty() => {
                    if *sanitized {
                        sanitize_reason(reason)?;
                    }
                    Ok(ExtraField::Reason(reason.to_string()))
                }
                _ => {
                    if *required {
                        // Port of `sanitize_reason`'s empty-reason guard, which
                        // the scripts hit because Sunset always sanitizes.
                        Err(TransitionError::new(
                            *missing_code,
                            "Sunset requires a non-empty reason argument".to_string(),
                        ))
                    } else {
                        Ok(ExtraField::None)
                    }
                }
            }
        }
    }
}

/// Port of strategy's `sanitize_reason`: a Sunset reason is spliced into the
/// body via a substitution, so reject inputs that would break it or escape the
/// section. Each rejection is exit 2 with the script's exact message.
fn sanitize_reason(reason: &str) -> Result<(), TransitionError> {
    if reason.is_empty() {
        return Err(TransitionError::new(
            2,
            "Sunset requires a non-empty reason argument".to_string(),
        ));
    }
    if reason.contains('\n') {
        return Err(TransitionError::new(
            2,
            "Sunset reason must be a single line (no newlines)".to_string(),
        ));
    }
    // sed's s/// replacement syntax uses backslash, forward slash, and
    // ampersand.
    if reason.contains('\\') || reason.contains('/') || reason.contains('&') {
        return Err(TransitionError::new(
            2,
            "Sunset reason contains forbidden character (\\, /, or &); use plain prose".to_string(),
        ));
    }
    if reason.contains("---") {
        return Err(TransitionError::new(
            2,
            "Sunset reason must not contain the frontmatter delimiter '---'".to_string(),
        ));
    }
    Ok(())
}

/// Run the type's content precondition, reproducing the scripts' per-edge gate.
///
/// The scripts only run their precondition on a specific edge: vision/strategy
/// check Open Questions on `Draft -> Accepted`, roadmap checks the feature count
/// on `Draft -> Active`. A failed gate is exit 2 with the script's message.
fn check_precondition(
    spec: &TransitionSpec,
    doc: &crate::Doc,
    current_status: &str,
    target_status: &str,
) -> Result<(), TransitionError> {
    match spec.precondition {
        Precondition::None => Ok(()),
        Precondition::OpenQuestionsResolved => {
            if current_status == "Draft" && target_status == "Accepted" {
                validate_open_questions_resolved(doc)
            } else {
                Ok(())
            }
        }
        Precondition::MinFeatures(min) => {
            if current_status == "Draft" && target_status == "Active" {
                validate_features_count(doc, min)
            } else {
                Ok(())
            }
        }
    }
}

/// Port of the scripts' `validate_open_questions_resolved`: if a
/// `## Open Questions` section exists, its content (between the heading and the
/// next `## ` heading or EOF) must be empty after stripping blank lines. Any
/// non-blank content is exit 2.
fn validate_open_questions_resolved(doc: &crate::Doc) -> Result<(), TransitionError> {
    let Some(start) = doc.body.iter().position(|l| l == "## Open Questions") else {
        // Section doesn't exist, that's fine.
        return Ok(());
    };

    // Content runs from the line after the heading to the next `## ` heading
    // (or EOF), with the closing heading excluded — matching the scripts'
    // `sed -n '/^## Open Questions$/,/^## /{ /^## /d; p; }'`.
    let mut has_content = false;
    for line in &doc.body[start + 1..] {
        if line.starts_with("## ") {
            break;
        }
        // `sed '/^[[:space:]]*$/d'`: drop whitespace-only lines.
        if !line.trim().is_empty() {
            has_content = true;
            break;
        }
    }

    if has_content {
        return Err(TransitionError::new(
            2,
            "Draft -> Accepted requires Open Questions section to be empty or removed. \
             Found unresolved content."
                .to_string(),
        ));
    }
    Ok(())
}

/// Count feature headings; fewer than `min` is exit 2 with a `Found <count>.`
/// message.
///
/// The roadmap gate is `min == 1`: it rejects only a roadmap with no features
/// at all. A roadmap is the progress ledger for a strategy's execution and the
/// only bridge from the strategic chain into the tactical one, so a
/// single-feature roadmap is legitimate -- but a roadmap with zero features has
/// nothing to sequence, nothing to track, and nothing to hand downstream.
///
/// A heading counts when it is either the classic `### Feature` form (matched
/// leniently, as the original shell script did) or the strategy-derived
/// `### <PREFIX><N>:` prefix form (e.g. `### ED1:`, `### SE2:`). The prefix
/// form is recognized with the same grammar the feature parser uses
/// ([`crate::features::is_feature_heading`]) so a roadmap that activates is
/// also one `roadmap populate` can parse.
///
/// A `roadmap/v3` roadmap is counted the way the parser reads it instead:
/// only the milestone headings inside its `## Milestones` section, with the
/// parser's grammar and no lenient match. v3 has no older script whose
/// leniency the gate has to keep, and counting `### Feature` lines, or any
/// heading under a `## Features` section, would activate a roadmap whose
/// items no reader sees. v1 and v2 keep the count and the message they had.
fn validate_features_count(doc: &crate::Doc, min: usize) -> Result<(), TransitionError> {
    use crate::features::{is_feature_heading, RoadmapVersion};
    let version = RoadmapVersion::of(&doc.schema);

    if version.uses_milestone_words() {
        let section = format!("## {}", version.items_section());
        let count = doc
            .body
            .iter()
            .skip_while(|l| l.trim_end_matches([' ', '\t']) != section)
            .skip(1)
            .take_while(|l| !l.starts_with("## "))
            .filter(|l| is_feature_heading(l, version))
            .count();
        if count < min {
            let noun = if min == 1 { "heading" } else { "headings" };
            return Err(TransitionError::new(
                2,
                format!(
                    "Draft -> Active requires at least {} ### Milestone {} in the Milestones \
                     section. Found {}.",
                    min, noun, count
                ),
            ));
        }
        return Ok(());
    }

    let count = doc
        .body
        .iter()
        .filter(|l| l.starts_with("### Feature") || is_feature_heading(l, version))
        .count();

    if count < min {
        let noun = if min == 1 { "heading" } else { "headings" };
        return Err(TransitionError::new(
            2,
            format!(
                "Draft -> Active requires at least {} ### Feature {} in the Features \
                 section. Found {}.",
                min, noun, count
            ),
        ));
    }
    Ok(())
}

/// Build the success [`Outcome`] for a type. `doc_path` is always the original
/// input path; `new_path`/`moved` reflect the move (equal to the input path /
/// `false` for non-moving types or a no-op). `extra_field` carries the trailing
/// `superseded_by` / `reason` when present.
#[allow(clippy::too_many_arguments)]
fn success(
    spec: &TransitionSpec,
    file: &str,
    old: &str,
    new: &str,
    new_path: &str,
    moved: bool,
    extra_field: ExtraField,
    repointed: Vec<crate::repoint::FileRewrite>,
) -> Outcome {
    Outcome {
        doc_path: file.to_string(),
        old_status: old.to_string(),
        new_status: new.to_string(),
        new_path: new_path.to_string(),
        moved,
        result_fields: spec.result_fields.clone(),
        extra_field,
        repointed,
    }
}

/// Perform the directory move if the spec moves on `target_status` and the doc
/// is not already in the target directory. Returns `(new_path, moved)`.
///
/// Port of the scripts' move step: compare the doc's directory (normalized
/// relative to the repo work tree) against the target directory; if they
/// differ, `mkdir -p` the target and `git mv` (or `mv` outside a repo) the
/// file in, leaving it staged-not-committed. A file-operation failure (e.g.
/// the target already exists) is exit 3.
fn maybe_move(
    spec: &TransitionSpec,
    file: &str,
    target_status: &str,
) -> Result<(String, bool), TransitionError> {
    let Some((_, target_dir)) = spec
        .moves
        .entries
        .iter()
        .find(|(status, _)| status == target_status)
    else {
        // No move for this status.
        return Ok((file.to_string(), false));
    };

    let current_dir = normalized_dir(file);
    if current_dir == *target_dir {
        // Already in the target directory.
        return Ok((file.to_string(), false));
    }

    // Resolve the move against the doc's own work tree (the scripts run from
    // the repo root with repo-relative paths; the engine reproduces that by
    // anchoring the target to the doc's repo root). `target_dir` is
    // repo-relative; the returned `new_path` keeps that repo-relative shape so
    // callers (run-cascade.sh) see the same `new_path` they do today.
    let abs_file = absolute_path(file);
    let root = repo_root_for(parent_dir(&abs_file));
    let abs_target_dir = root.join(target_dir);
    let filename = basename(file);
    let abs_target_path = abs_target_dir.join(filename);
    let new_path = format!("{}/{}", target_dir, filename);

    fs::create_dir_all(&abs_target_dir).map_err(|e| {
        TransitionError::new(
            3,
            format!("Failed to create target directory: {}", io_text(&e)),
        )
    })?;

    if in_git_repo(&root) {
        git_mv(&root, &abs_file, &abs_target_path)?;
    } else {
        fs::rename(&abs_file, &abs_target_path)
            .map_err(|_| TransitionError::new(3, "mv failed".to_string()))?;
    }

    Ok((new_path, true))
}

/// Run `git -C <root> mv <src> <dst>` with an argument vector (never an
/// interpolated shell string, per the design's no-shell-injection note),
/// anchored to the doc's work tree. A non-zero exit is exit 3 with the scripts'
/// `git mv failed` message.
fn git_mv(root: &Path, src: &Path, dst: &Path) -> Result<(), TransitionError> {
    let status = std::process::Command::new("git")
        .arg("-C")
        .arg(root)
        .arg("mv")
        .arg(src)
        .arg(dst)
        .status()
        .map_err(|e| TransitionError::new(3, format!("git mv failed: {}", io_text(&e))))?;
    if status.success() {
        Ok(())
    } else {
        Err(TransitionError::new(3, "git mv failed".to_string()))
    }
}

/// Whether `dir` is inside a git work tree (the scripts' `git rev-parse
/// --git-dir`, run from the doc's directory).
fn in_git_repo(dir: &Path) -> bool {
    std::process::Command::new("git")
        .arg("-C")
        .arg(dir)
        .arg("rev-parse")
        .arg("--git-dir")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

/// The repo work-tree root for the work tree containing `dir`
/// (`git -C <dir> rev-parse --show-toplevel`), falling back to `dir` itself
/// when it is not in a repo — matching the scripts' `get_repo_root` (the
/// scripts `cd` into the doc's directory before resolving the root, so the
/// relevant work tree is the *doc's*, not the process cwd's).
fn repo_root_for(dir: &Path) -> std::path::PathBuf {
    let output = std::process::Command::new("git")
        .arg("-C")
        .arg(dir)
        .arg("rev-parse")
        .arg("--show-toplevel")
        .output();
    if let Ok(out) = output {
        if out.status.success() {
            let root = String::from_utf8_lossy(&out.stdout).trim().to_string();
            if !root.is_empty() {
                return std::path::PathBuf::from(root);
            }
        }
    }
    dir.to_path_buf()
}

/// Resolve `path` to an absolute path the way the scripts' `normalize_path`
/// does: an absolute input is taken as-is; a relative input is joined to the
/// current directory (its parent is the cwd-relative dirname). Symlinks are not
/// resolved (parity with the scripts, which use `cd "$(dirname)" && pwd`).
fn absolute_path(path: &str) -> std::path::PathBuf {
    let p = Path::new(path);
    if p.is_absolute() {
        p.to_path_buf()
    } else {
        let cwd = std::env::current_dir().unwrap_or_else(|_| std::path::PathBuf::from("."));
        cwd.join(p)
    }
}

/// The doc's directory, normalized relative to the repo work tree, as the
/// scripts' `get_normalized_dir` computes it. Used to decide whether a move is
/// needed.
fn normalized_dir(path: &str) -> String {
    let abs = absolute_path(path);
    let root = repo_root_for(parent_dir(&abs));
    let rel = abs
        .strip_prefix(&root)
        .map(Path::to_path_buf)
        .unwrap_or_else(|_| abs.clone());
    rel.parent()
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_else(|| ".".to_string())
}

/// The doc's own path, normalized relative to the repo work tree.
///
/// The repoint's "before" path, in the same repo-relative shape `maybe_move`
/// returns for the "after" one, so both sides of the substitution are written
/// the way the corpus writes them.
fn normalized_path(path: &str) -> String {
    let dir = normalized_dir(path);
    let name = basename(path);
    if dir == "." || dir.is_empty() {
        name.to_string()
    } else {
        format!("{dir}/{name}")
    }
}

/// Additive path hardening (the design's Security section): reject a path that
/// resolves outside the repo work tree containing it. Exit 1, matching the
/// invalid-arguments family. The work tree is resolved from the path's own
/// directory (mirroring the scripts' `cd "$(dirname)"`), so a doc that lives in
/// its own repo is never spuriously rejected; only a path that escapes that
/// repo's root (e.g. via `..`) is. Outside any repo, `repo_root_for` falls back
/// to the path's directory, so the path is trivially inside.
fn reject_outside_repo(path: &str) -> Result<(), TransitionError> {
    let abs = absolute_path(path);
    // Anchor the work tree on the path's own directory (the doc exists, so its
    // parent does); resolve the repo root from there.
    let root = repo_root_for(parent_dir(&abs));
    reject_outside_root(path, &root)
}

/// Reject `path` if it resolves outside the given repo `root`. Used for the
/// `--superseded-by` pointer, which must live in the *same* work tree as the
/// doc (so the pointer is checked against the doc's root, not its own — a
/// pointer need not exist on disk yet). A relative pointer is resolved against
/// `root` (real callers run from the repo root, so a repo-relative pointer
/// resolves under it); an absolute pointer is taken as-is.
fn reject_outside_root(path: &str, root: &Path) -> Result<(), TransitionError> {
    let p = Path::new(path);
    let abs = if p.is_absolute() {
        p.to_path_buf()
    } else {
        root.join(p)
    };
    // Resolve `..`/`.` and symlinks on both sides so an escaping path is judged
    // by where it actually points, not its literal spelling: the root comes from
    // `git rev-parse --show-toplevel`, which reports the physical path, so a path
    // spelled through a symlink (macOS's `/var` is one) must be resolved too.
    let normalized = resolve_symlinks(&abs);
    let root_norm = resolve_symlinks(root);
    if normalized.starts_with(&root_norm) {
        Ok(())
    } else {
        Err(TransitionError::new(
            1,
            format!("path resolves outside the repository work tree: {}", path),
        ))
    }
}

/// The parent directory of an absolute path, or the path itself if it has none.
fn parent_dir(abs: &Path) -> &Path {
    abs.parent().unwrap_or(abs)
}

/// `abs` as the filesystem resolves it: its nearest existing ancestor
/// canonicalized (symlinks and `..` resolved, as an open of the path would),
/// then the components that don't exist yet appended and resolved lexically,
/// since there is nothing on disk to follow for them. A dangling symlink also
/// fails to canonicalize, so it is taken as a name the way a missing component
/// is, as the lexical check before this took it. Falls back to the lexical form
/// when no ancestor can be canonicalized. A pointer
/// such as `--superseded-by` need not exist yet, which is why the walk stops at
/// the nearest existing ancestor rather than requiring the whole path.
fn resolve_symlinks(abs: &Path) -> std::path::PathBuf {
    let mut existing = abs;
    let mut missing: Vec<&std::ffi::OsStr> = Vec::new();
    loop {
        if let Ok(real) = std::fs::canonicalize(existing) {
            let mut out = real;
            for c in missing.iter().rev() {
                out.push(c);
            }
            return lexical_normalize(&out);
        }
        match (existing.parent(), existing.components().next_back()) {
            (Some(parent), Some(last)) => {
                missing.push(last.as_os_str());
                existing = parent;
            }
            _ => return lexical_normalize(abs),
        }
    }
}

/// Lexically resolve `.` and `..` segments in an absolute path without touching
/// the filesystem, so `<repo>/docs/../../etc` collapses to `/etc` and trips the
/// out-of-repo check.
fn lexical_normalize(abs: &Path) -> std::path::PathBuf {
    let mut out: Vec<std::ffi::OsString> = Vec::new();
    for comp in abs.components() {
        use std::path::Component;
        match comp {
            Component::ParentDir => {
                out.pop();
            }
            Component::CurDir => {}
            Component::RootDir => out.push(std::ffi::OsString::from("/")),
            Component::Normal(c) => out.push(c.to_os_string()),
            Component::Prefix(p) => out.push(p.as_os_str().to_os_string()),
        }
    }
    let mut result = std::path::PathBuf::new();
    for c in out {
        result.push(c);
    }
    result
}

/// Extract the current status the way the scripts do: prefer the frontmatter
/// `status:` value, falling back to the body `## Status` line. For
/// [`BodyTemplate::FullStatusLine`] types (prd) the body status is the full
/// matched line; otherwise it is the first word.
fn current_status(doc: &crate::Doc, spec: &TransitionSpec) -> Option<String> {
    let fm = doc
        .fields
        .get("status")
        .map(|fv| fv.value.trim().to_string());
    if let Some(value) = fm {
        if !value.is_empty() {
            return Some(value);
        }
    }
    body_status(doc, spec)
}

/// Find the body status line per the scripts: scan from the `## Status`
/// heading across the next 3 lines for the first line that starts with one of
/// the type's valid statuses. Returns the full line (`FullStatusLine`) or the
/// first word (`BareStatus`-family), matching the per-type `get_body_status`.
fn body_status(doc: &crate::Doc, spec: &TransitionSpec) -> Option<String> {
    let line = body_status_line(doc, spec)?;
    match spec.body_template {
        BodyTemplate::FullStatusLine => Some(line),
        _ => line.split_whitespace().next().map(str::to_string),
    }
}

/// Return the raw body status line (trimmed of leading whitespace) the scripts
/// match via `grep -A 3 '^## Status' | grep -E '^(<status>)'`.
fn body_status_line(doc: &crate::Doc, spec: &TransitionSpec) -> Option<String> {
    let heading = doc.body.iter().position(|l| l == "## Status")?;
    // `grep -A 3` yields the matched line plus the 3 following lines.
    let window_end = (heading + 4).min(doc.body.len());
    for line in &doc.body[heading..window_end] {
        let trimmed = line.trim_start();
        if spec
            .statuses
            .iter()
            .any(|status| trimmed.starts_with(status.as_str()))
        {
            return Some(trimmed.to_string());
        }
    }
    None
}

/// The extra frontmatter field a move type adds beside `status:` for its
/// terminal status: `(key, value)` to insert-or-update after the `status:`
/// line, or `None`.
fn extra_frontmatter_field(
    spec: &TransitionSpec,
    target_status: &str,
    flags: &Flags,
) -> Option<(String, String)> {
    match &spec.extra_input {
        ExtraInput::SupersededBy {
            target_status: gate,
            ..
        } if target_status == gate => {
            let value = flags.superseded_by.as_deref().filter(|v| !v.is_empty())?;
            Some(("superseded_by".to_string(), value.to_string()))
        }
        ExtraInput::Reason {
            target_status: gate,
            ..
        } if target_status == gate => {
            let value = flags.reason.as_deref().filter(|v| !v.is_empty())?;
            Some(("sunset_reason".to_string(), value.to_string()))
        }
        _ => None,
    }
}

/// The replacement body `## Status` line for `target_status`, per the type's
/// template. Bare/full types write the target word. The splicing templates only
/// apply when the target is the type's special status *and* the input is
/// present — otherwise they fall back to the bare target word, matching the
/// scripts' `if [[ "$target_status" == "Superseded"/"Sunset" ]] && [[ -n ... ]]`
/// guard around `new_status_line`.
fn new_body_line(spec: &TransitionSpec, target_status: &str, flags: &Flags) -> String {
    let bare = target_status.to_string();
    match spec.body_template {
        BodyTemplate::BareStatus | BodyTemplate::FullStatusLine => bare,
        BodyTemplate::SupersededBy => match special_path(spec, target_status, flags) {
            Some(path) => format!("Superseded by [{}]({})", basename(&path), path),
            None => bare,
        },
        BodyTemplate::SunsetSupersededBy => match special_path(spec, target_status, flags) {
            Some(path) => format!("Sunset: superseded by [{}]({})", basename(&path), path),
            None => bare,
        },
        BodyTemplate::SunsetReason => match special_reason(spec, target_status, flags) {
            Some(reason) => format!("Sunset: {}", reason),
            None => bare,
        },
    }
}

/// The `--superseded-by` path, but only when the target matches the type's
/// special (move) status — so a stray flag on a non-special target is ignored,
/// matching the scripts.
fn special_path(spec: &TransitionSpec, target_status: &str, flags: &Flags) -> Option<String> {
    let gate = match &spec.extra_input {
        ExtraInput::SupersededBy { target_status, .. } => target_status.as_str(),
        _ => return None,
    };
    if target_status != gate {
        return None;
    }
    flags
        .superseded_by
        .as_deref()
        .filter(|v| !v.is_empty())
        .map(str::to_string)
}

/// The `--reason` text, but only when the target matches the type's special
/// (move) status.
fn special_reason(spec: &TransitionSpec, target_status: &str, flags: &Flags) -> Option<String> {
    let gate = match &spec.extra_input {
        ExtraInput::Reason { target_status, .. } => target_status.as_str(),
        _ => return None,
    };
    if target_status != gate {
        return None;
    }
    flags
        .reason
        .as_deref()
        .filter(|v| !v.is_empty())
        .map(str::to_string)
}

/// Rewrite the frontmatter `status:` line, the body `## Status` line, and (for
/// move types) the extra frontmatter field, in the raw file text. Targeted line
/// edits (mirroring the scripts' `sed`/`awk`), not a YAML re-serialization, so
/// untouched bytes are preserved.
fn rewrite(
    original: &str,
    doc: &crate::Doc,
    spec: &TransitionSpec,
    target_status: &str,
    flags: &Flags,
) -> String {
    let has_trailing_newline = original.ends_with('\n');
    let has_frontmatter = doc.fields.contains_key("status");
    let body_old = body_status_line(doc, spec);
    let body_new = new_body_line(spec, target_status, flags);
    let extra_field = extra_frontmatter_field(spec, target_status, flags);
    // Whether the extra field already exists in the frontmatter (update in
    // place) vs. needs inserting after the `status:` line.
    let extra_exists = extra_field
        .as_ref()
        .map(|(key, _)| doc.fields.contains_key(key))
        .unwrap_or(false);

    let mut out_lines: Vec<String> = Vec::new();
    let mut in_frontmatter = false;
    let mut seen_open = false;
    let mut frontmatter_done = false;
    let mut rewrote_body = false;

    for line in original.split('\n') {
        // Frontmatter delimiter tracking: the first `---` opens, the next
        // closes. Only rewrite the `status:` line inside the frontmatter.
        if line == "---" && !frontmatter_done {
            if !seen_open {
                seen_open = true;
                in_frontmatter = true;
            } else {
                in_frontmatter = false;
                frontmatter_done = true;
            }
            out_lines.push(line.to_string());
            continue;
        }

        if has_frontmatter && in_frontmatter && line.starts_with("status:") {
            // `s/^status:.*$/status: <target>/`
            out_lines.push(format!("status: {}", target_status));
            // Insert the extra field right after `status:` when it does not
            // already exist (the scripts' awk `/^status:/ { print; print sup }`).
            if let Some((key, value)) = &extra_field {
                if !extra_exists {
                    out_lines.push(format!("{}: {}", key, value));
                }
            }
            continue;
        }

        // Update an existing extra field in place (the scripts' grep-then-sed).
        if has_frontmatter && in_frontmatter && extra_exists {
            if let Some((key, value)) = &extra_field {
                if line.starts_with(&format!("{}:", key)) {
                    out_lines.push(format!("{}: {}", key, value));
                    continue;
                }
            }
        }

        // Body `## Status` rewrite: replace the exact matched old line with
        // the new line (per the type's template).
        if !rewrote_body {
            if let Some(old) = &body_old {
                if line.trim_start() == old.as_str() && line.trim_start() == line {
                    out_lines.push(body_new.clone());
                    rewrote_body = true;
                    continue;
                }
            }
        }

        out_lines.push(line.to_string());
    }

    let mut joined = out_lines.join("\n");
    // `original.split('\n')` on a trailing-newline file produces a final
    // empty element, which the join already reproduces; only re-add a newline
    // when the original had one and the join dropped it. The split/join pair
    // is byte-exact for the trailing-newline case, so guard the no-newline
    // case explicitly.
    if has_trailing_newline && !joined.ends_with('\n') {
        joined.push('\n');
    }
    joined
}

/// Map a [`ParseError`] from the read-only parser to the engine's exit-code
/// contract. Any parse failure on the read path is an unparseable-status
/// (exit 1) error, matching the scripts' `Could not extract status` path.
fn parse_error_to_transition(err: ParseError) -> TransitionError {
    TransitionError::new(1, format!("could not parse doc: {}", err))
}

/// Returns the final path component of `path`, matching `basename` semantics
/// for POSIX-style repo-relative paths.
fn basename(path: &str) -> &str {
    let trimmed = path.trim_end_matches('/');
    if trimmed.is_empty() {
        return "/";
    }
    match trimmed.rfind('/') {
        Some(idx) => &trimmed[idx + 1..],
        None => trimmed,
    }
}

/// Trim the `io::Error` wrapper text for an error message.
fn io_text(err: &io::Error) -> String {
    err.to_string()
}

/// JSON-encode a string with the minimal escaping `jq` applies to scalars:
/// `"`, `\`, and the control characters that must be escaped in JSON.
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

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::sync::atomic::{AtomicU64, Ordering};

    static COUNTER: AtomicU64 = AtomicU64::new(0);

    /// Write `content` to a uniquely-named temp file with the given basename
    /// prefix (so `detect_format` resolves the type) and return its path.
    fn write_doc(basename: &str, content: &str) -> String {
        let n = COUNTER.fetch_add(1, Ordering::SeqCst);
        let dir =
            std::env::temp_dir().join(format!("shirabe-transition-{}-{}", std::process::id(), n));
        fs::create_dir_all(&dir).expect("mkdir temp");
        let path = dir.join(basename);
        fs::write(&path, content).expect("write doc");
        path.to_string_lossy().into_owned()
    }

    /// Create a fresh temp git repo, write `content` to `rel_path` inside it,
    /// `git add` the doc so `git mv` can track it, and return
    /// `(repo_root, absolute_doc_path)`. Used by the move tests, which need the
    /// `git mv` path exercised inside a real work tree.
    fn write_doc_in_git_repo(rel_path: &str, content: &str) -> (std::path::PathBuf, String) {
        let n = COUNTER.fetch_add(1, Ordering::SeqCst);
        let root = std::env::temp_dir().join(format!("shirabe-trepo-{}-{}", std::process::id(), n));
        fs::create_dir_all(&root).expect("mkdir repo");
        run_git(&root, &["init", "-q"]);
        // Identity so `git mv`/commit work in CI's bare environment.
        run_git(&root, &["config", "user.email", "t@t"]);
        run_git(&root, &["config", "user.name", "t"]);

        let doc = root.join(rel_path);
        fs::create_dir_all(doc.parent().unwrap()).expect("mkdir doc dir");
        fs::write(&doc, content).expect("write doc");
        run_git(&root, &["add", rel_path]);
        (root.clone(), doc.to_string_lossy().into_owned())
    }

    fn run_git(root: &std::path::Path, args: &[&str]) {
        let status = std::process::Command::new("git")
            .arg("-C")
            .arg(root)
            .args(args)
            .status()
            .expect("run git");
        assert!(status.success(), "git {:?} failed", args);
    }

    // ---- prd ----

    #[test]
    fn prd_legal_change_rewrites_and_emits_base_result() {
        let doc = "---\nschema: prd/v1\nstatus: Draft\nproblem: x\ngoals: y\n---\n\n# Title\n\n## Status\n\nDraft\n";
        let path = write_doc("PRD-foo.md", doc);
        let outcome = run_transition(&path, "In Progress", &Flags::default()).expect("ok");

        assert_eq!(outcome.old_status, "Draft");
        assert_eq!(outcome.new_status, "In Progress");
        assert_eq!(outcome.result_fields, ResultFields::Base);

        let updated = fs::read_to_string(&path).unwrap();
        assert!(updated.contains("status: In Progress"));
        // Body line rewritten to the full multi-word status.
        assert!(updated.contains("\n## Status\n\nIn Progress\n"));

        let json = outcome.to_json();
        assert!(json.contains("\"success\": true"));
        assert!(json.contains("\"old_status\": \"Draft\""));
        assert!(json.contains("\"new_status\": \"In Progress\""));
        assert!(!json.contains("new_path"));
    }

    #[test]
    fn prd_in_progress_round_trips_out() {
        let doc = "---\nstatus: In Progress\n---\n\n## Status\n\nIn Progress\n";
        let path = write_doc("PRD-bar.md", doc);
        let outcome = run_transition(&path, "Done", &Flags::default()).expect("ok");
        assert_eq!(outcome.old_status, "In Progress");
        let updated = fs::read_to_string(&path).unwrap();
        assert!(updated.contains("status: Done"));
        assert!(updated.contains("\n## Status\n\nDone\n"));
    }

    #[test]
    fn prd_unknown_status_exits_2() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("PRD-baz.md", doc);
        let err = run_transition(&path, "Bogus", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
    }

    // ---- roadmap ----

    #[test]
    fn roadmap_legal_change_emits_with_path_result() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n### Feature A\n### Feature B\n";
        let path = write_doc("ROADMAP-foo.md", doc);
        let outcome = run_transition(&path, "Active", &Flags::default()).expect("ok");

        assert_eq!(outcome.old_status, "Draft");
        assert_eq!(outcome.new_status, "Active");
        assert_eq!(outcome.result_fields, ResultFields::WithPath);
        // Roadmaps never move: new_path == input, moved == false.
        assert_eq!(outcome.new_path, path);
        assert!(!outcome.moved);

        let updated = fs::read_to_string(&path).unwrap();
        assert!(updated.contains("status: Active"));
        assert!(updated.contains("\n## Status\n\nActive\n"));

        let json = outcome.to_json();
        assert!(json.contains("\"new_path\""));
        assert!(json.contains("\"moved\": false"));
    }

    #[test]
    fn roadmap_unknown_status_exits_2() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("ROADMAP-bar.md", doc);
        let err = run_transition(&path, "Shipped", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
    }

    // ---- brief ----

    #[test]
    fn brief_legal_change_rewrites_and_emits_base_result() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("BRIEF-foo.md", doc);
        let outcome = run_transition(&path, "Accepted", &Flags::default()).expect("ok");

        assert_eq!(outcome.old_status, "Draft");
        assert_eq!(outcome.new_status, "Accepted");
        assert_eq!(outcome.result_fields, ResultFields::Base);

        let updated = fs::read_to_string(&path).unwrap();
        assert!(updated.contains("status: Accepted"));
        assert!(updated.contains("\n## Status\n\nAccepted\n"));
    }

    #[test]
    fn brief_unknown_status_exits_2() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("BRIEF-bar.md", doc);
        let err = run_transition(&path, "Archived", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
    }

    // ---- type detection / idempotency ----

    #[test]
    fn unrecognized_filename_exits_1() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("README.md", doc);
        let err = run_transition(&path, "Done", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 1);
    }

    #[test]
    fn idempotent_noop_at_current_status() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("BRIEF-noop.md", doc);
        let before = fs::read_to_string(&path).unwrap();
        let outcome = run_transition(&path, "Draft", &Flags::default()).expect("ok");
        assert_eq!(outcome.old_status, "Draft");
        assert_eq!(outcome.new_status, "Draft");
        // No edits on a no-op.
        let after = fs::read_to_string(&path).unwrap();
        assert_eq!(before, after);
    }

    #[test]
    fn body_status_falls_back_when_no_frontmatter_status() {
        // No frontmatter status field; status comes from the body.
        let doc = "# Title\n\n## Status\n\nDraft\n\nbody\n";
        let path = write_doc("BRIEF-bodyonly.md", doc);
        let outcome = run_transition(&path, "Accepted", &Flags::default()).expect("ok");
        assert_eq!(outcome.old_status, "Draft");
        let updated = fs::read_to_string(&path).unwrap();
        assert!(updated.contains("\n## Status\n\nAccepted\n"));
    }

    // ---- JSON rendering parity ----

    #[test]
    fn base_json_matches_jq_shape() {
        let outcome = Outcome {
            doc_path: "docs/prds/PRD-foo.md".to_string(),
            old_status: "Draft".to_string(),
            new_status: "Done".to_string(),
            new_path: "docs/prds/PRD-foo.md".to_string(),
            moved: false,
            result_fields: ResultFields::Base,
            extra_field: ExtraField::None,
            repointed: Vec::new(),
        };
        let expected = "{\n  \"success\": true,\n  \"doc_path\": \"docs/prds/PRD-foo.md\",\n  \"old_status\": \"Draft\",\n  \"new_status\": \"Done\"\n}\n";
        assert_eq!(outcome.to_json(), expected);
    }

    #[test]
    fn with_path_json_matches_jq_shape() {
        let outcome = Outcome {
            doc_path: "x".to_string(),
            old_status: "Draft".to_string(),
            new_status: "Active".to_string(),
            new_path: "x".to_string(),
            moved: false,
            result_fields: ResultFields::WithPath,
            extra_field: ExtraField::None,
            repointed: Vec::new(),
        };
        let expected = "{\n  \"success\": true,\n  \"doc_path\": \"x\",\n  \"old_status\": \"Draft\",\n  \"new_status\": \"Active\",\n  \"new_path\": \"x\",\n  \"moved\": false\n}\n";
        assert_eq!(outcome.to_json(), expected);
    }

    #[test]
    fn error_json_matches_jq_shape() {
        let err = TransitionError::new(2, "Invalid status: Foo");
        let expected =
            "{\n  \"success\": false,\n  \"error\": \"Invalid status: Foo\",\n  \"code\": 2\n}\n";
        assert_eq!(err.to_json(), expected);
    }

    // ---- graph rule (Issue 2) ----

    #[test]
    fn roadmap_draft_to_done_skips_active_exits_2() {
        // Draft -> Done is a named rejection: must go through Active first.
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n### Feature A\n### Feature B\n";
        let path = write_doc("ROADMAP-skip.md", doc);
        let err = run_transition(&path, "Done", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(
            err.message,
            "Draft cannot transition directly to Done; must go through Active first"
        );
        // No edits on a rejected transition.
        assert_eq!(fs::read_to_string(&path).unwrap(), doc);
    }

    #[test]
    fn roadmap_active_to_done_succeeds() {
        let doc = "---\nstatus: Active\n---\n\n## Status\n\nActive\n";
        let path = write_doc("ROADMAP-active.md", doc);
        let outcome = run_transition(&path, "Done", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Done");
        assert!(fs::read_to_string(&path).unwrap().contains("status: Done"));
    }

    #[test]
    fn brief_draft_to_done_skips_accepted_exits_2() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("BRIEF-skip.md", doc);
        let err = run_transition(&path, "Done", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(
            err.message,
            "Draft cannot transition directly to Done; must be Accepted first"
        );
    }

    #[test]
    fn brief_regression_to_draft_exits_2() {
        let doc = "---\nstatus: Accepted\n---\n\n## Status\n\nAccepted\n";
        let path = write_doc("BRIEF-regress.md", doc);
        let err = run_transition(&path, "Draft", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(err.message, "Accepted cannot regress to Draft");
    }

    #[test]
    fn vision_draft_to_active_skips_accepted_exits_2() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("VISION-skip.md", doc);
        let err = run_transition(&path, "Active", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(
            err.message,
            "Draft cannot transition directly to Active; must be Accepted first"
        );
    }

    #[test]
    fn vision_accepted_to_sunset_is_invalid_but_strategy_allows_it() {
        // Vision lacks the Accepted -> Sunset edge; it is an unlisted illegal
        // transition (generic message). Strategy has the edge and succeeds.
        let vision = "---\nstatus: Accepted\n---\n\n## Status\n\nAccepted\n";
        let vpath = write_doc("VISION-as.md", vision);
        let verr = run_transition(&vpath, "Sunset", &Flags::default()).expect_err("err");
        assert_eq!(verr.code, 2);
        assert_eq!(verr.message, "Invalid transition: Accepted -> Sunset");

        // Strategy's Accepted -> Sunset is a legal graph edge. It requires a
        // sanitized `--reason`; supply one so the gate passes. (The move into
        // docs/strategies/sunset/ is exercised in the move-specific tests that
        // run inside a temp git repo.)
        let strategy = "---\nstatus: Accepted\n---\n\n## Status\n\nAccepted\n";
        let spath = write_doc("STRATEGY-as.md", strategy);
        let flags = Flags {
            reason: Some("bet invalidated".to_string()),
            ..Flags::default()
        };
        let outcome = run_transition(&spath, "Sunset", &flags).expect("ok");
        assert_eq!(outcome.new_status, "Sunset");
    }

    #[test]
    fn terminal_status_blocks_all_transitions() {
        // Roadmap Done is terminal: the terminal guard fires regardless of the
        // (otherwise unlisted) target.
        let doc = "---\nstatus: Done\n---\n\n## Status\n\nDone\n";
        let path = write_doc("ROADMAP-terminal.md", doc);
        let err = run_transition(&path, "Active", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(
            err.message,
            "Done is a terminal status; roadmaps are permanent records once completed"
        );
    }

    // ---- preconditions (Issue 2) ----

    #[test]
    fn vision_draft_to_accepted_blocked_by_open_questions() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Open Questions\n\n- Should we ship X?\n";
        let path = write_doc("VISION-oq.md", doc);
        let err = run_transition(&path, "Accepted", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(
            err.message,
            "Draft -> Accepted requires Open Questions section to be empty or removed. \
             Found unresolved content."
        );
    }

    #[test]
    fn strategy_draft_to_accepted_blocked_by_open_questions() {
        let doc =
            "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Open Questions\n\n- unresolved\n";
        let path = write_doc("STRATEGY-oq.md", doc);
        let err = run_transition(&path, "Accepted", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert!(err.message.contains("Found unresolved content."));
    }

    #[test]
    fn vision_draft_to_accepted_passes_with_empty_open_questions() {
        // Heading present but only blank content -> resolved.
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Open Questions\n\n\n## Next\n\nbody\n";
        let path = write_doc("VISION-oq-empty.md", doc);
        let outcome = run_transition(&path, "Accepted", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Accepted");
    }

    #[test]
    fn vision_draft_to_accepted_passes_with_no_open_questions_section() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("VISION-no-oq.md", doc);
        let outcome = run_transition(&path, "Accepted", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Accepted");
    }

    #[test]
    fn roadmap_draft_to_active_blocked_by_zero_features() {
        // Zero features is the only count the gate rejects: nothing to
        // sequence, nothing to track, nothing to hand downstream.
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Features\n\nTBD.\n";
        let path = write_doc("ROADMAP-nofeat.md", doc);
        let err = run_transition(&path, "Active", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(
            err.message,
            "Draft -> Active requires at least 1 ### Feature heading in the Features \
             section. Found 0."
        );
    }

    #[test]
    fn roadmap_draft_to_active_passes_with_one_feature() {
        // A roadmap is a strategy's progress ledger and its only bridge into
        // the tactical chain, so a single-feature roadmap activates.
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n### Feature A\n";
        let path = write_doc("ROADMAP-onefeat.md", doc);
        let outcome = run_transition(&path, "Active", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Active");
    }

    #[test]
    fn roadmap_draft_to_active_passes_with_two_features() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n### Feature A\n### Feature B\n";
        let path = write_doc("ROADMAP-twofeat.md", doc);
        let outcome = run_transition(&path, "Active", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Active");
    }

    #[test]
    fn roadmap_draft_to_active_passes_with_prefix_convention_features() {
        // Strategy-derived roadmaps name features `### ED1:`, `### ED2:`, ...
        // instead of `### Feature N:`. Draft -> Active must recognize them so
        // the count gate does not wrongly report "Found 0".
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Features\n\n### ED1: Dispatch event bus\n### ED2: Worker pool\n";
        let path = write_doc("ROADMAP-prefix.md", doc);
        let outcome = run_transition(&path, "Active", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Active");
    }

    #[test]
    fn roadmap_draft_to_active_passes_with_one_prefix_feature() {
        // A single prefixed feature activates just as the classic form does --
        // the prefix grammar must not turn a legal one-feature roadmap into a
        // "Found 0" rejection.
        let doc =
            "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Features\n\n### SE1: Only one\n";
        let path = write_doc("ROADMAP-oneprefix.md", doc);
        let outcome = run_transition(&path, "Active", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Active");
    }

    #[test]
    fn roadmap_v3_draft_to_active_counts_milestones_in_the_milestones_section() {
        // No milestone at all: refused, naming the Milestones section.
        let none = "---\nschema: roadmap/v3\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Milestones\n\nTBD.\n";
        let path = write_doc("ROADMAP-v3-none.md", none);
        let err = run_transition(&path, "Active", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(
            err.message,
            "Draft -> Active requires at least 1 ### Milestone heading in the Milestones \
             section. Found 0."
        );

        // Headings under `## Features`, and a v2-word heading, are no milestones.
        let wrong = "---\nschema: roadmap/v3\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Features\n\n### Milestone 1: Loader\n### AB2: Registry\n\n## Milestones\n\n### Feature 3: Old word\n";
        let path = write_doc("ROADMAP-v3-wrong.md", wrong);
        let err = run_transition(&path, "Active", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert!(
            err.message.contains("Milestones section. Found 0."),
            "{}",
            err.message
        );

        // One milestone activates.
        let one = "---\nschema: roadmap/v3\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Milestones\n\n### Milestone 1: Loader\n\n## Sequencing Rationale\n\nOnly one.\n";
        let path = write_doc("ROADMAP-v3-one.md", one);
        let outcome = run_transition(&path, "Active", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Active");

        let prefixed = "---\nschema: roadmap/v3\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Milestones\n\n### AB1: Loader\n";
        let path = write_doc("ROADMAP-v3-prefixed.md", prefixed);
        let outcome = run_transition(&path, "Active", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Active");
    }

    // ---- idempotent no-op skips graph + preconditions (Issue 2) ----

    #[test]
    fn idempotent_at_terminal_status_succeeds_moved_false() {
        // Re-requesting the current terminal status is a no-op success: the
        // terminal guard in the graph rule does NOT fire.
        let doc = "---\nstatus: Done\n---\n\n## Status\n\nDone\n";
        let path = write_doc("ROADMAP-done-noop.md", doc);
        let before = fs::read_to_string(&path).unwrap();
        let outcome = run_transition(&path, "Done", &Flags::default()).expect("ok");
        assert_eq!(outcome.old_status, "Done");
        assert_eq!(outcome.new_status, "Done");
        assert!(!outcome.moved);
        assert_eq!(outcome.new_path, path);
        // No edits on a no-op.
        assert_eq!(fs::read_to_string(&path).unwrap(), before);
    }

    #[test]
    fn idempotent_noop_skips_open_questions_precondition() {
        // Draft -> Draft is a no-op even with unresolved Open Questions: the
        // precondition must not run on an idempotent re-run.
        let doc =
            "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n\n## Open Questions\n\n- unresolved\n";
        let path = write_doc("VISION-noop-oq.md", doc);
        let outcome = run_transition(&path, "Draft", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Draft");
    }

    #[test]
    fn table_has_eight_types() {
        assert_eq!(transition_table().len(), 8);
        assert!(transition_spec("PRD").is_some());
        assert!(transition_spec("Comp").is_some());
        // Plan is now covered by the unified PLAN lifecycle
        // (Draft -> Active -> Done). The cascade performs the
        // deletion (`git rm`) separately from the Active -> Done
        // transition; this subcommand only edits frontmatter.
        assert!(transition_spec("Plan").is_some());
    }

    // ---- plan (graph, no move; mirrors the unified PLAN lifecycle) ----

    #[test]
    fn plan_draft_to_active_succeeds() {
        // The Draft -> Active gate: single-pr execution auto-fires
        // this when /shirabe:plan finishes authoring; an issue-
        // creating activation fires it under approval. The subcommand
        // performs the on-disk edit in both cases.
        let doc = "---\nschema: plan/v1\nstatus: Draft\nexecution_mode: single-pr\nmilestone: m\nissue_count: 1\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("PLAN-foo.md", doc);
        let outcome = run_transition(&path, "Active", &Flags::default()).expect("ok");
        assert_eq!(outcome.old_status, "Draft");
        assert_eq!(outcome.new_status, "Active");
        assert_eq!(outcome.result_fields, ResultFields::Base);
        let updated = fs::read_to_string(&path).unwrap();
        assert!(updated.contains("status: Active"));
        assert!(updated.contains("\n## Status\n\nActive\n"));
    }

    #[test]
    fn plan_active_to_done_succeeds() {
        // The Active -> Done ephemeral flip that bridges to
        // deletion; the cascade `git rm`s the PLAN immediately
        // after.
        let doc = "---\nstatus: Active\nexecution_mode: single-pr\nmilestone: m\nissue_count: 1\n---\n\n## Status\n\nActive\n";
        let path = write_doc("PLAN-bar.md", doc);
        let outcome = run_transition(&path, "Done", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Done");
        let updated = fs::read_to_string(&path).unwrap();
        assert!(updated.contains("status: Done"));
    }

    #[test]
    fn plan_draft_to_done_skips_active_exits_2() {
        let doc = "---\nstatus: Draft\nexecution_mode: single-pr\nmilestone: m\nissue_count: 1\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("PLAN-skip.md", doc);
        let err = run_transition(&path, "Done", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(
            err.message,
            "Draft cannot transition directly to Done; must go through Active first"
        );
    }

    #[test]
    fn plan_regression_to_draft_exits_2() {
        let doc = "---\nstatus: Active\nexecution_mode: multi-pr\nmilestone: m\nissue_count: 1\n---\n\n## Status\n\nActive\n";
        let path = write_doc("PLAN-regress.md", doc);
        let err = run_transition(&path, "Draft", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(err.message, "Active cannot regress to Draft");
    }

    #[test]
    fn plan_draft_to_active_for_multi_pr_succeeds_without_gh_side_effects() {
        // The transition subcommand accepts Draft -> Active for
        // every PLAN the same way regardless of mode: the subcommand
        // only edits frontmatter. The approval-plus-issue-creation
        // gate is enforced out-of-band by the
        // calling skill, not by this subcommand.
        let doc = "---\nschema: plan/v1\nstatus: Draft\nexecution_mode: multi-pr\nmilestone: m\nissue_count: 3\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("PLAN-multi.md", doc);
        let outcome = run_transition(&path, "Active", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Active");
        let updated = fs::read_to_string(&path).unwrap();
        assert!(updated.contains("status: Active"));
    }

    // ---- comp (graph, no move; brief-shaped plus the Draft -> Done shortcut) ----

    #[test]
    fn comp_legal_change_rewrites_and_emits_base_result() {
        let doc = "---\nschema: comp/v1\nstatus: Draft\n---\n\n# Title\n\n## Status\n\nDraft\n";
        let path = write_doc("COMP-foo.md", doc);
        let outcome = run_transition(&path, "Accepted", &Flags::default()).expect("ok");

        assert_eq!(outcome.old_status, "Draft");
        assert_eq!(outcome.new_status, "Accepted");
        assert_eq!(outcome.result_fields, ResultFields::WithMoved);
        // COMP docs never move.
        assert!(!outcome.moved);
        assert_eq!(outcome.new_path, path);

        let updated = fs::read_to_string(&path).unwrap();
        assert!(updated.contains("status: Accepted"));
        assert!(updated.contains("\n## Status\n\nAccepted\n"));

        // comp's JSON carries a bare `moved: false` after `new_status` but no
        // `new_path`.
        let json = outcome.to_json();
        assert!(json.contains("\"new_status\": \"Accepted\","));
        assert!(json.contains("\"moved\": false"));
        assert!(!json.contains("new_path"));
    }

    #[test]
    fn comp_with_moved_json_matches_jq_shape() {
        let outcome = Outcome {
            doc_path: "docs/competitive/COMP-x.md".to_string(),
            old_status: "Draft".to_string(),
            new_status: "Accepted".to_string(),
            new_path: "docs/competitive/COMP-x.md".to_string(),
            moved: false,
            result_fields: ResultFields::WithMoved,
            extra_field: ExtraField::None,
            repointed: Vec::new(),
        };
        let expected = "{\n  \"success\": true,\n  \"doc_path\": \"docs/competitive/COMP-x.md\",\n  \"old_status\": \"Draft\",\n  \"new_status\": \"Accepted\",\n  \"moved\": false\n}\n";
        assert_eq!(outcome.to_json(), expected);
    }

    #[test]
    fn comp_draft_to_done_shortcut_succeeds() {
        // comp permits the Draft -> Done shortcut (a Draft analysis may close
        // directly), unlike brief.
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("COMP-shortcut.md", doc);
        let outcome = run_transition(&path, "Done", &Flags::default()).expect("ok");
        assert_eq!(outcome.new_status, "Done");
        assert!(fs::read_to_string(&path).unwrap().contains("status: Done"));
    }

    #[test]
    fn comp_regression_to_draft_exits_2() {
        let doc = "---\nstatus: Accepted\n---\n\n## Status\n\nAccepted\n";
        let path = write_doc("COMP-regress.md", doc);
        let err = run_transition(&path, "Draft", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(err.message, "Accepted cannot regress to Draft");
    }

    #[test]
    fn comp_unknown_status_exits_2() {
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let path = write_doc("COMP-bad.md", doc);
        let err = run_transition(&path, "Archived", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
    }

    #[test]
    fn comp_idempotent_at_terminal_succeeds() {
        let doc = "---\nstatus: Done\n---\n\n## Status\n\nDone\n";
        let path = write_doc("COMP-done-noop.md", doc);
        let before = fs::read_to_string(&path).unwrap();
        let outcome = run_transition(&path, "Done", &Flags::default()).expect("ok");
        assert_eq!(outcome.old_status, "Done");
        assert_eq!(outcome.new_status, "Done");
        assert!(!outcome.moved);
        assert_eq!(fs::read_to_string(&path).unwrap(), before);
    }

    // ---- Issue 3: design supersede (extra input + body + frontmatter + move) ----

    #[test]
    fn design_supersede_records_field_writes_body_and_git_mvs_to_archive() {
        let doc =
            "---\nschema: design/v1\nstatus: Current\n---\n\n# Title\n\n## Status\n\nCurrent\n";
        let (root, path) = write_doc_in_git_repo("docs/designs/current/DESIGN-old.md", doc);
        let flags = Flags {
            superseded_by: Some("docs/designs/DESIGN-new.md".to_string()),
            ..Flags::default()
        };
        let outcome = run_transition(&path, "Superseded", &flags).expect("ok");

        assert_eq!(outcome.old_status, "Current");
        assert_eq!(outcome.new_status, "Superseded");
        assert!(outcome.moved);
        assert_eq!(outcome.new_path, "docs/designs/archive/DESIGN-old.md");
        assert_eq!(
            outcome.extra_field,
            ExtraField::SupersededBy("docs/designs/DESIGN-new.md".to_string())
        );

        // The file moved into the archive directory and the source is gone.
        let moved = root.join("docs/designs/archive/DESIGN-old.md");
        assert!(moved.is_file());
        assert!(!std::path::Path::new(&path).exists());

        let updated = fs::read_to_string(&moved).unwrap();
        assert!(updated.contains("status: Superseded"));
        assert!(updated.contains("superseded_by: docs/designs/DESIGN-new.md"));
        // Body line is the supersession template, not the bare word.
        assert!(updated
            .contains("## Status\n\nSuperseded by [DESIGN-new.md](docs/designs/DESIGN-new.md)\n"));

        // The move is staged but not committed (git mv leaves it in the index).
        let staged = std::process::Command::new("git")
            .arg("-C")
            .arg(&root)
            .args(["status", "--porcelain"])
            .output()
            .unwrap();
        let porcelain = String::from_utf8_lossy(&staged.stdout);
        assert!(porcelain.contains("docs/designs/archive/DESIGN-old.md"));

        // JSON carries superseded_by after moved.
        let json = outcome.to_json();
        assert!(json.contains("\"moved\": true,"));
        assert!(json.contains("\"superseded_by\": \"docs/designs/DESIGN-new.md\""));
    }

    #[test]
    fn design_superseded_without_flag_exits_1() {
        let doc = "---\nstatus: Current\n---\n\n## Status\n\nCurrent\n";
        let path = write_doc("DESIGN-nosup.md", doc);
        let err = run_transition(&path, "Superseded", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 1);
        // The doc is untouched (the gate fired before any edit).
        assert_eq!(fs::read_to_string(&path).unwrap(), doc);
    }

    #[test]
    fn design_idempotent_superseded_still_requires_flag_exits_1() {
        // Re-run at the current Superseded status: the extra-input gate runs
        // before the idempotent short-circuit, so a missing flag is still
        // exit 1 even though the status would otherwise be a no-op.
        let doc = "---\nstatus: Superseded\n---\n\n## Status\n\nSuperseded\n";
        let path = write_doc("DESIGN-idem-sup.md", doc);
        let err = run_transition(&path, "Superseded", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 1);
    }

    #[test]
    fn design_to_current_moves_without_supersede_field() {
        // Current is a move target with no extra input; the body stays bare.
        let doc = "---\nstatus: Accepted\n---\n\n## Status\n\nAccepted\n";
        let (root, path) = write_doc_in_git_repo("docs/designs/DESIGN-c.md", doc);
        let outcome = run_transition(&path, "Current", &Flags::default()).expect("ok");
        assert!(outcome.moved);
        assert_eq!(outcome.new_path, "docs/designs/current/DESIGN-c.md");
        assert_eq!(outcome.extra_field, ExtraField::None);
        let moved = root.join("docs/designs/current/DESIGN-c.md");
        let updated = fs::read_to_string(&moved).unwrap();
        assert!(updated.contains("status: Current"));
        assert!(!updated.contains("superseded_by:"));
        assert!(updated.contains("## Status\n\nCurrent\n"));
    }

    // ---- design Draft: status list and entry guard ----

    fn design_entry_guard() -> EntryGuard {
        match transition_spec("Design").expect("design spec").rule {
            Rule::EntryGuard(guard) => guard,
            other => panic!("design rule is not an entry guard: {:?}", other),
        }
    }

    #[test]
    fn design_transition_statuses_match_validate_statuses() {
        let validate_statuses = crate::formats::formats()
            .into_iter()
            .find(|f| f.name == "Design")
            .expect("design format")
            .valid_statuses;
        let transition_statuses = transition_spec("Design").expect("design spec").statuses;
        assert_eq!(transition_statuses, validate_statuses);
        assert_eq!(transition_statuses[0], "Draft");
    }

    #[test]
    fn entry_guard_allows_draft_from_proposed() {
        assert_eq!(design_entry_guard().evaluate("Proposed", "Draft"), Ok(()));
    }

    #[test]
    fn entry_guard_refuses_draft_from_later_statuses() {
        let guard = design_entry_guard();
        for current in ["Accepted", "Planned", "Current", "Superseded"] {
            let err = guard.evaluate(current, "Draft").expect_err("refused");
            assert_eq!(err.code, 2, "from {}", current);
            assert_eq!(
                err.message,
                format!(
                    "Invalid transition: {} -> Draft. A design moves into Draft only from Proposed.",
                    current
                )
            );
        }
    }

    #[test]
    fn entry_guard_allows_every_target_other_than_draft() {
        let guard = design_entry_guard();
        let statuses = transition_spec("Design").expect("design spec").statuses;
        for current in &statuses {
            for target in statuses.iter().filter(|t| t.as_str() != "Draft") {
                assert_eq!(
                    guard.evaluate(current, target),
                    Ok(()),
                    "{} -> {}",
                    current,
                    target
                );
            }
        }
    }

    #[test]
    fn design_refused_move_into_draft_leaves_file_unchanged() {
        for current in ["Accepted", "Planned", "Current", "Superseded"] {
            let doc = format!(
                "---\nschema: design/v1\nstatus: {}\n---\n\n# Title\n\n## Status\n\n{}\n",
                current, current
            );
            let path = write_doc(&format!("DESIGN-refuse-{}.md", current), &doc);
            let err = run_transition(&path, "Draft", &Flags::default()).expect_err("refused");
            assert_eq!(err.code, 2, "from {}", current);
            assert!(err
                .message
                .contains("A design moves into Draft only from Proposed."));
            assert_eq!(fs::read_to_string(&path).unwrap(), doc);
        }
    }

    #[test]
    fn design_proposed_to_draft_rewrites_both_lines() {
        let doc =
            "---\nschema: design/v1\nstatus: Proposed\n---\n\n# Title\n\n## Status\n\nProposed\n";
        let path = write_doc("DESIGN-back-to-draft.md", doc);
        let outcome = run_transition(&path, "Draft", &Flags::default()).expect("ok");
        assert_eq!(outcome.old_status, "Proposed");
        assert_eq!(outcome.new_status, "Draft");
        assert!(!outcome.moved);
        let updated = fs::read_to_string(&path).unwrap();
        assert!(updated.contains("status: Draft\n"));
        assert!(updated.contains("## Status\n\nDraft\n"));
    }

    #[test]
    fn design_draft_to_draft_is_a_noop() {
        let doc = "---\nschema: design/v1\nstatus: Draft\n---\n\n# Title\n\n## Status\n\nDraft\n";
        let path = write_doc("DESIGN-draft-noop.md", doc);
        let outcome = run_transition(&path, "Draft", &Flags::default()).expect("ok");
        assert_eq!(outcome.old_status, "Draft");
        assert_eq!(outcome.new_status, "Draft");
        assert!(!outcome.moved);
        assert_eq!(fs::read_to_string(&path).unwrap(), doc);
    }

    #[test]
    fn design_draft_to_current_moves_to_current_dir() {
        // Moves out of Draft stay open: finalize-chain sends a Draft design
        // straight to Current.
        let doc = "---\nschema: design/v1\nstatus: Draft\n---\n\n# Title\n\n## Status\n\nDraft\n";
        let (root, path) = write_doc_in_git_repo("docs/designs/DESIGN-draft-c.md", doc);
        let outcome = run_transition(&path, "Current", &Flags::default()).expect("ok");
        assert_eq!(outcome.old_status, "Draft");
        assert_eq!(outcome.new_status, "Current");
        assert!(outcome.moved);
        assert_eq!(outcome.new_path, "docs/designs/current/DESIGN-draft-c.md");
        let moved = root.join("docs/designs/current/DESIGN-draft-c.md");
        let updated = fs::read_to_string(&moved).unwrap();
        assert!(updated.contains("status: Current\n"));
        assert!(updated.contains("## Status\n\nCurrent\n"));
        assert!(!std::path::Path::new(&path).exists());
    }

    // ---- Issue 3: strategy sunset (reason + sanitization + move) ----

    #[test]
    fn strategy_sunset_requires_reason_exits_2() {
        let doc = "---\nstatus: Active\n---\n\n## Status\n\nActive\n";
        let path = write_doc("STRATEGY-noreason.md", doc);
        let err = run_transition(&path, "Sunset", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
        assert_eq!(err.message, "Sunset requires a non-empty reason argument");
        assert_eq!(fs::read_to_string(&path).unwrap(), doc);
    }

    #[test]
    fn strategy_sunset_unsafe_reason_exits_2() {
        let doc = "---\nstatus: Active\n---\n\n## Status\n\nActive\n";
        let path = write_doc("STRATEGY-unsafe.md", doc);
        for (reason, _why) in [
            ("a / b", "slash"),
            ("a & b", "ampersand"),
            ("a \\ b", "backslash"),
            ("front --- matter", "delimiter"),
            ("line1\nline2", "newline"),
        ] {
            let flags = Flags {
                reason: Some(reason.to_string()),
                ..Flags::default()
            };
            let err = run_transition(&path, "Sunset", &flags).expect_err("err");
            assert_eq!(err.code, 2, "reason {:?} should be rejected", reason);
        }
        // Still untouched after every rejection.
        assert_eq!(fs::read_to_string(&path).unwrap(), doc);
    }

    #[test]
    fn strategy_sunset_clean_reason_writes_field_body_and_moves() {
        let doc = "---\nstatus: Active\n---\n\n# Title\n\n## Status\n\nActive\n";
        let (root, path) = write_doc_in_git_repo("docs/strategies/STRATEGY-x.md", doc);
        let flags = Flags {
            reason: Some("upstream VISION pivoted".to_string()),
            ..Flags::default()
        };
        let outcome = run_transition(&path, "Sunset", &flags).expect("ok");

        assert_eq!(outcome.new_status, "Sunset");
        assert!(outcome.moved);
        assert_eq!(outcome.new_path, "docs/strategies/sunset/STRATEGY-x.md");
        assert_eq!(
            outcome.extra_field,
            ExtraField::Reason("upstream VISION pivoted".to_string())
        );

        let moved = root.join("docs/strategies/sunset/STRATEGY-x.md");
        let updated = fs::read_to_string(&moved).unwrap();
        assert!(updated.contains("status: Sunset"));
        assert!(updated.contains("sunset_reason: upstream VISION pivoted"));
        assert!(updated.contains("## Status\n\nSunset: upstream VISION pivoted\n"));

        let json = outcome.to_json();
        assert!(json.contains("\"moved\": true,"));
        assert!(json.contains("\"reason\": \"upstream VISION pivoted\""));
    }

    #[test]
    fn strategy_idempotent_sunset_still_requires_reason_exits_2() {
        let doc = "---\nstatus: Sunset\n---\n\n## Status\n\nSunset\n";
        let path = write_doc("STRATEGY-idem-sun.md", doc);
        let err = run_transition(&path, "Sunset", &Flags::default()).expect_err("err");
        assert_eq!(err.code, 2);
    }

    // ---- Issue 3: vision sunset (optional pointer + move) ----

    #[test]
    fn vision_sunset_with_pointer_records_field_and_moves() {
        let doc = "---\nstatus: Active\n---\n\n# Title\n\n## Status\n\nActive\n";
        let (root, path) = write_doc_in_git_repo("docs/visions/VISION-x.md", doc);
        let flags = Flags {
            superseded_by: Some("docs/visions/VISION-new.md".to_string()),
            ..Flags::default()
        };
        let outcome = run_transition(&path, "Sunset", &flags).expect("ok");

        assert!(outcome.moved);
        assert_eq!(outcome.new_path, "docs/visions/sunset/VISION-x.md");
        assert_eq!(
            outcome.extra_field,
            ExtraField::SupersededBy("docs/visions/VISION-new.md".to_string())
        );

        let moved = root.join("docs/visions/sunset/VISION-x.md");
        let updated = fs::read_to_string(&moved).unwrap();
        assert!(updated.contains("status: Sunset"));
        assert!(updated.contains("superseded_by: docs/visions/VISION-new.md"));
        assert!(updated.contains(
            "## Status\n\nSunset: superseded by [VISION-new.md](docs/visions/VISION-new.md)\n"
        ));
    }

    #[test]
    fn vision_sunset_without_pointer_is_optional_and_moves_bare() {
        // Vision's --superseded-by is optional: a Sunset with no pointer still
        // succeeds, moves, writes the bare body word, and emits no extra field.
        let doc = "---\nstatus: Active\n---\n\n## Status\n\nActive\n";
        let (root, path) = write_doc_in_git_repo("docs/visions/VISION-y.md", doc);
        let outcome = run_transition(&path, "Sunset", &Flags::default()).expect("ok");

        assert!(outcome.moved);
        assert_eq!(outcome.new_path, "docs/visions/sunset/VISION-y.md");
        assert_eq!(outcome.extra_field, ExtraField::None);

        let moved = root.join("docs/visions/sunset/VISION-y.md");
        let updated = fs::read_to_string(&moved).unwrap();
        assert!(updated.contains("status: Sunset"));
        assert!(!updated.contains("superseded_by:"));
        assert!(updated.contains("## Status\n\nSunset\n"));

        let json = outcome.to_json();
        assert!(!json.contains("superseded_by"));
    }

    // ---- Issue 3: move-failure + path hardening ----

    #[test]
    fn move_target_exists_exits_3() {
        let doc = "---\nstatus: Current\n---\n\n## Status\n\nCurrent\n";
        let (root, path) = write_doc_in_git_repo("docs/designs/current/DESIGN-clash.md", doc);
        // Pre-create the destination so `git mv` refuses to overwrite.
        let dest_dir = root.join("docs/designs/archive");
        fs::create_dir_all(&dest_dir).unwrap();
        fs::write(dest_dir.join("DESIGN-clash.md"), "existing\n").unwrap();

        let flags = Flags {
            superseded_by: Some("docs/designs/DESIGN-new.md".to_string()),
            ..Flags::default()
        };
        let err = run_transition(&path, "Superseded", &flags).expect_err("err");
        assert_eq!(err.code, 3);
    }

    #[test]
    fn file_outside_repo_work_tree_exits_1() {
        // A `..`-escaping path inside a repo resolves outside the work tree.
        let doc = "---\nstatus: Draft\n---\n\n## Status\n\nDraft\n";
        let (root, _path) = write_doc_in_git_repo("docs/briefs/BRIEF-z.md", doc);
        // Write a sibling target outside the repo and reference it via `..`.
        // Named after the repo directory, so no other test or run shares it.
        let name = format!(
            "BRIEF-outside-{}.md",
            root.file_name().unwrap().to_string_lossy()
        );
        let outside = root.parent().unwrap().join(&name);
        fs::write(&outside, doc).unwrap();
        let escaping = format!("{}/docs/briefs/../../{name}", root.to_string_lossy());
        let err = run_transition(&escaping, "Accepted", &Flags::default()).expect_err("err");
        let _ = fs::remove_file(&outside);
        assert_eq!(err.code, 1);
    }

    #[test]
    fn superseded_by_outside_repo_work_tree_exits_1() {
        let doc = "---\nstatus: Current\n---\n\n## Status\n\nCurrent\n";
        let (root, path) = write_doc_in_git_repo("docs/designs/current/DESIGN-esc.md", doc);
        // Climb above the repo root (one more `..` than the doc's depth) so the
        // pointer truly escapes the work tree.
        let escaping = format!(
            "{}/docs/designs/current/../../../../DESIGN-new.md",
            root.to_string_lossy()
        );
        let flags = Flags {
            superseded_by: Some(escaping),
            ..Flags::default()
        };
        let err = run_transition(&path, "Superseded", &flags).expect_err("err");
        assert_eq!(err.code, 1);
    }

    /// A repository reached through a symlinked directory (macOS's `/var` is
    /// one): `git rev-parse --show-toplevel` reports the physical root, so a doc
    /// and a `--superseded-by` pointer spelled through the link are inside the
    /// repo, the pointer even though it doesn't exist yet. A pointer to a file
    /// that really lives outside the repo is still refused.
    #[test]
    fn a_repo_behind_a_symlinked_directory_is_inside_and_an_outside_pointer_is_not() {
        let doc =
            "---\nschema: design/v1\nstatus: Current\n---\n\n# Title\n\n## Status\n\nCurrent\n";
        let (root, _) = write_doc_in_git_repo("docs/designs/current/DESIGN-old.md", doc);
        let name = root.file_name().unwrap().to_string_lossy().into_owned();
        let link = root.with_file_name(format!("{name}-link"));
        std::os::unix::fs::symlink(&root, &link).expect("symlink the repo directory");
        let via_link = link
            .join("docs/designs/current/DESIGN-old.md")
            .to_string_lossy()
            .into_owned();

        // A real file outside the repo, beside it.
        let outside_dir = root.with_file_name(format!("{name}-outside"));
        fs::create_dir_all(&outside_dir).expect("mkdir outside");
        let outside = outside_dir.join("DESIGN-new.md");
        fs::write(&outside, "outside").expect("write outside");
        let flags = Flags {
            superseded_by: Some(outside.to_string_lossy().into_owned()),
            ..Flags::default()
        };
        let err = run_transition(&via_link, "Superseded", &flags).expect_err("an outside pointer");
        assert_eq!(
            err.code, 1,
            "an outside pointer is refused: {}",
            err.message
        );
        assert!(
            err.message.contains("outside the repository work tree"),
            "by the confinement guard: {}",
            err.message
        );

        // The other direction: a pointer through a symlink inside the repo that
        // points outside it is lexically inside, but names a file outside.
        std::os::unix::fs::symlink(&outside_dir, root.join("docs/ext")).expect("symlink out");
        let flags = Flags {
            superseded_by: Some(
                root.join("docs/ext/DESIGN-new.md")
                    .to_string_lossy()
                    .into_owned(),
            ),
            ..Flags::default()
        };
        let err = run_transition(&via_link, "Superseded", &flags)
            .expect_err("a pointer through an in-repo symlink to outside");
        assert!(
            err.message.contains("outside the repository work tree"),
            "refused by the confinement guard: {}",
            err.message
        );

        let pointer = link
            .join("docs/designs/DESIGN-new.md")
            .to_string_lossy()
            .into_owned();
        let flags = Flags {
            superseded_by: Some(pointer.clone()),
            ..Flags::default()
        };
        let outcome = run_transition(&via_link, "Superseded", &flags)
            .expect("a doc and a not-yet-written pointer through the link are inside the repo");
        assert_eq!(outcome.new_status, "Superseded");
        assert_eq!(outcome.extra_field, ExtraField::SupersededBy(pointer));
        assert!(root.join("docs/designs/archive/DESIGN-old.md").is_file());
    }
}
