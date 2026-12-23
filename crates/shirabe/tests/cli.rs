//! CLI integration tests exercising the built `shirabe` binary end to
//! end with `assert_cmd`. These lock the user-facing contract the Go
//! `cmd/shirabe/main.go` established: the `--version` line, the
//! `--custom-statuses` size cap message, and the no-args / unrecognized
//! -format exit behavior.

mod gh_support;

use assert_cmd::Command;
use predicates::prelude::PredicateBooleanExt;
use predicates::str::contains;

/// Resolve the binary under test. The `[[bin]]` target is named
///
fn shirabe() -> Command {
    Command::cargo_bin("shirabe").expect("binary `shirabe` builds")
}

#[test]
fn version_prints_shirabe_space_version_newline() {
    // The Go binary's version template is `"shirabe {{.Version}}\n"`. The
    // embedded version is whatever build.rs injected (SHIRABE_VERSION
    // override, else CARGO_PKG_VERSION), so assert against that exact value
    // rather than a hardcoded string -- the format is the contract.
    let expected = format!("shirabe {}\n", env!("CARGO_PKG_VERSION"));
    shirabe()
        .arg("--version")
        .assert()
        .success()
        .stdout(expected);
}

#[test]
fn lowercase_v_prints_version() {
    // cobra binds `-v` (lowercase) to version; clap's default is `-V`. We
    // bind both, so `-v` must print the same `shirabe <version>` line and
    // exit 0, matching the Go binary's `shirabe -v`.
    let expected = format!("shirabe {}\n", env!("CARGO_PKG_VERSION"));
    shirabe().arg("-v").assert().success().stdout(expected);
}

#[test]
fn uppercase_v_is_rejected() {
    // Strict cobra parity: Go binds `-v` to version and REJECTS `-V`
    // ("unknown shorthand flag"). We mirror that — `-V` is unbound, so it
    // must error (non-zero exit), NOT print the version. The exact error
    // text differs from cobra (different framework); the contract is that
    // `-V` is not a version alias.
    shirabe().arg("-V").assert().failure();
}

#[test]
fn bare_invocation_prints_help_to_stdout_and_exits_zero() {
    // cobra's bare `shirabe` (no subcommand) prints help to STDOUT and
    // exits 0. clap would default to a usage error on stderr with exit 2;
    // we override that. The help TEXT differs between frameworks, so assert
    // only the contract that matters: exit 0, output on stdout (non-empty),
    // and nothing on stderr.
    shirabe()
        .assert()
        .success()
        .stdout(contains("Workflow skills for AI coding agents"))
        .stderr("");
}

#[test]
fn custom_statuses_over_cap_is_rejected() {
    // A value larger than 64 KiB must be rejected with the Go-matching
    // message and a non-zero exit, before any file is read.
    let oversize = "x".repeat(64 * 1024 + 1);
    shirabe()
        .arg("validate")
        .arg("--custom-statuses")
        .arg(oversize)
        .arg("DESIGN-anything.md")
        .assert()
        .failure()
        .stderr(contains(
            "--custom-statuses value exceeds maximum allowed size (64 KiB)",
        ));
}

#[test]
fn custom_statuses_at_cap_is_accepted() {
    // Exactly 64 KiB is allowed (the guard is strictly greater-than). The
    // value is valid YAML (one mapping entry padded with a comment) so the
    // cap check passes and parsing succeeds; with no files the run then
    // reports that it checked nothing (exit 4), not a rejected value (exit 1).
    let mut value = String::from("design/v1: [Drafting]\n");
    value.push_str(&"#".repeat(64 * 1024 - value.len()));
    assert_eq!(value.len(), 64 * 1024);
    shirabe()
        .arg("validate")
        .arg("--custom-statuses")
        .arg(value)
        .assert()
        .code(4)
        .stdout("")
        .stderr("no files given: nothing was checked\n");
}

#[test]
fn no_files_exits_four_and_says_nothing_was_checked() {
    // This used to exit 0 with no output: a run given nothing to check
    // reported success.
    shirabe()
        .arg("validate")
        .assert()
        .code(4)
        .stdout("")
        .stderr("no files given: nothing was checked\n");
    shirabe()
        .arg("validate")
        .arg("--format")
        .arg("human")
        .assert()
        .code(4)
        .stdout(contains("All checks passed.").not())
        .stderr("no files given: nothing was checked\n");
    let (code, envelope) = validate_json(&[]);
    assert_eq!(code, 4);
    assert_eq!(envelope["summary"]["outcome"], "incomplete");
    assert_eq!(envelope["message"], "no files given: nothing was checked");
    assert_eq!(envelope["inputs"]["given"], 0);
}

#[test]
fn unrecognized_format_gets_prose_checks_not_structural_ones() {
    // A path whose basename matches no artifact prefix used to be silently
    // skipped: `shirabe validate README.md` printed nothing and exited 0,
    // and this test asserted that as the contract. It was the defect, not
    // the design — the instruction files that shape every agent run were
    // the ones nothing checked.
    //
    // The file now gets the prose family. It does not get the structural
    // checks: a README has no frontmatter, no schema, and no required
    // sections, so FC01/FC04/FC15 firing on it would be a worse regression
    // than the gap. That invariant is a signature property now, since the
    // prose entry point takes no FormatSpec.
    let dir = std::env::temp_dir().join("shirabe-cli-unrecognized-format");
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    let readme = dir.join("README.md");
    std::fs::write(&readme, "A robust and comprehensive introduction.\n").unwrap();

    let out = shirabe()
        .arg("validate")
        .arg(readme.to_str().unwrap())
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    let text = String::from_utf8_lossy(&out);

    assert!(
        text.contains("FC10"),
        "the prose family must reach a non-artifact file; got: {text}"
    );

    for structural in ["FC01", "FC02", "FC03", "FC04", "FC15", "SCHEMA"] {
        assert!(
            !text.contains(structural),
            "structural check {structural} must not fire on a non-artifact file; got: {text}"
        );
    }
}

#[test]
fn lifecycle_chain_and_lifecycle_are_mutually_exclusive() {
    // The two lifecycle modes target different scopes; passing both
    // surfaces a clear error and exits non-zero before any work runs.
    shirabe()
        .arg("validate")
        .arg("--lifecycle")
        .arg(".")
        .arg("--lifecycle-chain")
        .arg("docs/plans/PLAN-foo.md")
        .assert()
        .failure()
        .stderr(contains(
            "--lifecycle and --lifecycle-chain are mutually exclusive",
        ));
}

#[test]
fn lifecycle_chain_with_positional_files_is_rejected() {
    // The chain-targeted mode takes its doc-path via the flag value;
    // additional positional files would be ambiguous.
    shirabe()
        .arg("validate")
        .arg("--lifecycle-chain")
        .arg("docs/plans/PLAN-foo.md")
        .arg("docs/briefs/BRIEF-foo.md")
        .assert()
        .failure()
        .stderr(contains(
            "--lifecycle-chain is mutually exclusive with positional file arguments",
        ));
}

#[test]
fn lifecycle_chain_missing_path_emits_l05() {
    // A path that does not resolve to a file produces a single L05
    // error naming the expected location set.
    shirabe()
        .arg("validate")
        .arg("--lifecycle-chain")
        .arg("/tmp/shirabe-cli-nonexistent-doc.md")
        .assert()
        .failure()
        .stdout(contains("[L05]"))
        .stdout(contains("not found or not resolvable"));
}

#[test]
fn lifecycle_chain_format_json_emits_envelope_with_l_codes() {
    // `--lifecycle-chain --format json` must render the versioned
    // `shirabe-validate/v1` envelope (not the annotation lines), carrying
    // the L-family finding for a path that does not resolve. The exit code
    // stays 2 (violations) -- the format flag changes only the rendering,
    // not the outcome contract.
    shirabe()
        .arg("validate")
        .arg("--lifecycle-chain")
        .arg("/tmp/shirabe-cli-nonexistent-doc.md")
        .arg("--format")
        .arg("json")
        .assert()
        .failure()
        // A well-formed v1 envelope: the schema tag, a violations summary
        // with one error and no notices, and the L05 finding rendered as an
        // error-level entry (L-codes are never notices).
        .stdout(contains("\"schema_version\": \"shirabe-validate/v1\""))
        .stdout(contains("\"outcome\": \"violations\""))
        .stdout(contains("\"errors\": 1"))
        .stdout(contains("\"notices\": 0"))
        .stdout(contains("\"code\": \"L05\""))
        .stdout(contains("\"severity\": \"error\""))
        // The annotation workflow-command syntax must NOT leak into JSON mode.
        .stdout(contains("::error").not());
}

#[test]
fn lifecycle_chain_annotation_default_is_unchanged() {
    // Annotation mode is the default and its bytes are frozen for CI
    // parity. The refactor that added --format must leave the default
    // annotation output byte-identical: a single L05 workflow-command line
    // with no JSON/human framing.
    let expected = "::error file=/tmp/shirabe-cli-nonexistent-doc.md,line=1::[L05] doc path not found or not resolvable: /tmp/shirabe-cli-nonexistent-doc.md (expected a doc under docs/{briefs,prds,designs,designs/current,plans,roadmaps}/)\n";
    shirabe()
        .arg("validate")
        .arg("--lifecycle-chain")
        .arg("/tmp/shirabe-cli-nonexistent-doc.md")
        .assert()
        .failure()
        .stdout(expected);
}

#[test]
fn allow_untracked_acs_flag_is_accepted() {
    // The CLI must accept --allow-untracked-acs as a boolean flag without
    // it being mutually exclusive with any other flag. The flag exists on
    // the validate subcommand; passing it with an unresolvable
    // --lifecycle-chain doc still emits L05 (the lifecycle layer's
    // canonical missing-doc error). The contract here is that the flag
    // parses cleanly and does not suppress unrelated errors.
    shirabe()
        .arg("validate")
        .arg("--lifecycle-chain")
        .arg("/tmp/shirabe-cli-nonexistent-doc.md")
        .arg("--allow-untracked-acs")
        .assert()
        .failure()
        .stdout(contains("[L05]"));
}

/// A minimal STRATEGY doc that carries the R8-gated `Competitive
/// Considerations` section. The `--check R8` runs filter every other finding,
/// so only R8's presence/absence is observed.
const STRATEGY_WITH_COMPETITIVE: &str = "---\nschema: strategy/v1\nbet: A bet.\nscope: A scope.\nstatus: Active\n---\n\n# STRATEGY: visibility autodetect\n\n## Competitive Considerations\n\nPrivate-only section.\n";

/// Create an isolated repo directory under the temp dir with the given
/// CLAUDE.md body and a STRATEGY doc, returning the doc path. The directory
/// name is derived from `tag` (cleaned first) so parallel test runs stay
/// isolated without a randomness source.
fn make_repo_with_doc(tag: &str, claude_md: &str) -> std::path::PathBuf {
    let repo = std::env::temp_dir().join(format!("shirabe-cli-visibility-{tag}"));
    let _ = std::fs::remove_dir_all(&repo);
    std::fs::create_dir_all(&repo).unwrap();
    std::fs::write(repo.join("CLAUDE.md"), claude_md).unwrap();
    let doc = repo.join("STRATEGY-visibility.md");
    std::fs::write(&doc, STRATEGY_WITH_COMPETITIVE).unwrap();
    doc
}

#[test]
fn visibility_autodetected_private_repo_strategy_passes_r8_without_flag() {
    // The R8 false-positive fix: with no `--visibility` flag, a STRATEGY that
    // lives in a repo whose CLAUDE.md declares `## Repo Visibility: Private`
    // must NOT trip R8 for its Competitive Considerations section. Visibility
    // is auto-detected from the owning repo's CLAUDE.md header.
    let doc = make_repo_with_doc("private-passes", "# repo\n\n## Repo Visibility: Private\n");
    shirabe()
        .arg("validate")
        .arg("--check")
        .arg("R8")
        .arg(&doc)
        .assert()
        .success()
        .stdout("");
}

#[test]
fn visibility_autodetected_public_repo_strategy_still_fails_r8() {
    // The fix must not neuter R8 for genuinely public repos: with no
    // `--visibility` flag, a STRATEGY in a repo whose CLAUDE.md declares
    // `## Repo Visibility: Public` must still trip R8 on its Competitive
    // Considerations section.
    let doc = make_repo_with_doc("public-fails", "# repo\n\n## Repo Visibility: Public\n");
    shirabe()
        .arg("validate")
        .arg("--check")
        .arg("R8")
        .arg(&doc)
        .assert()
        .failure()
        .stdout(contains("[R8]"))
        .stdout(contains("Competitive Considerations"));
}

#[test]
fn visibility_explicit_flag_overrides_autodetection() {
    // An explicit `--visibility public` overrides the Private header, so R8
    // fires even though the owning repo's CLAUDE.md says Private. This locks
    // the precedence: flag beats detection.
    let doc = make_repo_with_doc("flag-override", "## Repo Visibility: Private\n");
    shirabe()
        .arg("validate")
        .arg("--visibility")
        .arg("public")
        .arg("--check")
        .arg("R8")
        .arg(&doc)
        .assert()
        .failure()
        .stdout(contains("[R8]"));
}

/// A minimal BRIEF whose `upstream:` names a DESIGN -- a direction violation
/// (a brief heads its own lineage) with no lifetime component, so `--check
/// R10` observes R10 alone.
const BRIEF_NAMING_A_DESIGN: &str = "---\nschema: brief/v1\nstatus: Draft\nproblem: A problem.\noutcome: An outcome.\nupstream: docs/designs/DESIGN-x.md\n---\n\n# BRIEF: legality\n\n## Status\n\nDraft\n\n## Problem Statement\n\nA problem.\n\n## User Outcome\n\nAn outcome.\n\n## User Journeys\n\n### One\n\nA journey.\n\n## Scope Boundary\n\nIN: a thing. OUT: another.\n";

/// The same BRIEF naming a ROADMAP -- a working target, so the lifetime
/// finding fires and the direction finding is suppressed.
const BRIEF_NAMING_A_ROADMAP: &str = "---\nschema: brief/v1\nstatus: Draft\nproblem: A problem.\noutcome: An outcome.\nupstream: docs/roadmaps/ROADMAP-x.md\n---\n\n# BRIEF: legality\n\n## Status\n\nDraft\n\n## Problem Statement\n\nA problem.\n\n## User Outcome\n\nAn outcome.\n\n## User Journeys\n\n### One\n\nA journey.\n\n## Scope Boundary\n\nIN: a thing. OUT: another.\n";

fn make_brief(tag: &str, body: &str) -> std::path::PathBuf {
    let repo = std::env::temp_dir().join(format!("shirabe-cli-legality-{tag}"));
    let _ = std::fs::remove_dir_all(&repo);
    std::fs::create_dir_all(&repo).unwrap();
    let doc = repo.join("BRIEF-legality.md");
    std::fs::write(&doc, body).unwrap();
    doc
}

#[test]
fn check_r10_selects_the_direction_finding() {
    let doc = make_brief("r10", BRIEF_NAMING_A_DESIGN);
    shirabe()
        .arg("validate")
        .arg("--check")
        .arg("R10")
        .arg(&doc)
        .assert()
        .failure()
        .stdout(contains("[R10]"))
        .stdout(contains("BRIEF may not name DESIGN"));
}

#[test]
fn check_r11_selects_the_lifetime_finding() {
    let doc = make_brief("r11", BRIEF_NAMING_A_ROADMAP);
    shirabe()
        .arg("validate")
        .arg("--check")
        .arg("R11")
        .arg(&doc)
        .assert()
        .failure()
        .stdout(contains("[R11]"))
        .stdout(contains("scheduled to dangle"));
}

/// The precedence rule at the CLI: a brief naming a roadmap violates both
/// properties, and `--check R10` observes nothing because the lifetime finding
/// is the only one emitted.
#[test]
fn check_r10_is_silent_when_the_lifetime_finding_suppressed_it() {
    let doc = make_brief("precedence", BRIEF_NAMING_A_ROADMAP);
    shirabe()
        .arg("validate")
        .arg("--check")
        .arg("R10")
        .arg(&doc)
        .assert()
        .success()
        .stdout("");
}

/// The valid-codes diagnostic names the new codes, so an author who mistypes
/// one is told the range they fall in.
#[test]
fn unknown_check_code_message_names_the_legality_range() {
    let doc = make_brief("unknown-code", BRIEF_NAMING_A_DESIGN);
    shirabe()
        .arg("validate")
        .arg("--check")
        .arg("R12")
        .arg(&doc)
        .assert()
        .failure()
        .stderr(contains("R6-R11"))
        .stderr(contains("lifecycle codes L01-L12"));
}

/// L12 is a lifecycle code, so naming it to `--check` is refused like any
/// other L-code, and the message gives the lifecycle range it falls in.
#[test]
fn check_l12_is_refused_as_a_lifecycle_code() {
    let doc = make_brief("check-l12", BRIEF_NAMING_A_DESIGN);
    shirabe()
        .arg("validate")
        .arg("--check")
        .arg("L12")
        .arg(&doc)
        .assert()
        .code(1)
        .stderr(contains("L01-L12"));
}

/// The stdout marker of a `--format json` run: the versioned envelope tag. A
/// programmatic consumer tests for this BEFORE it reads the exit code, so the
/// tests below assert its presence or absence alongside the code rather than
/// the code alone. See `docs/guides/multi-consumer-cli-contract.md`.
const ENVELOPE_TAG: &str = "\"schema_version\": \"shirabe-validate/v1\"";

/// A usage error is a CLI-surface failure, not a verdict on a document, so it
/// takes the tool-error code `1` -- never `2`, which means "the run completed
/// and found violations". clap's default is exit `2` for every parse error;
/// `main` overrides it via `try_parse`. Without the override an unrecognized
/// flag and a genuinely failing document are indistinguishable to a consumer
/// reading the exit code, and the author is sent to fix content that is not
/// broken.
#[test]
fn unrecognized_flag_exits_one_with_no_envelope() {
    shirabe()
        .arg("validate")
        .arg("--not-a-real-flag")
        .arg("--format")
        .arg("json")
        .assert()
        .code(1)
        // The diagnostic goes to stderr and stdout carries no envelope: the
        // validator never ran, so there is no verdict to report.
        .stdout(contains(ENVELOPE_TAG).not())
        .stderr(contains("unexpected argument"));
}

/// The same contract for the other clap-intercepted usage error.
#[test]
fn unrecognized_subcommand_exits_one_with_no_envelope() {
    shirabe()
        .arg("frobnicate")
        .assert()
        .code(1)
        .stdout(contains(ENVELOPE_TAG).not())
        .stderr(contains("unrecognized subcommand"));
}

/// `--help` keeps clap's stdout / exit-0 routing: it is not a failure, and the
/// remap must not sweep it up.
#[test]
fn help_exits_zero_on_stdout() {
    shirabe()
        .arg("--help")
        .assert()
        .code(0)
        .stdout(contains("Workflow skills for AI coding agents"))
        .stderr("");
}

/// The other half of the discriminator: a document that genuinely fails a
/// check exits `2` AND emits an envelope, so a consumer that found the
/// envelope can trust `2` to mean violations.
#[test]
fn violating_document_exits_two_with_an_envelope() {
    let doc = make_brief("json-violations", BRIEF_NAMING_A_DESIGN);
    shirabe()
        .arg("validate")
        .arg("--check")
        .arg("R10")
        .arg("--format")
        .arg("json")
        .arg(&doc)
        .assert()
        .code(2)
        .stdout(contains(ENVELOPE_TAG))
        .stdout(contains("\"outcome\": \"violations\""))
        .stdout(contains("\"code\": \"R10\""));
}

/// A clean run exits `0` and still emits the envelope -- envelope presence
/// tracks "the validator reached a verdict", not "the verdict was bad".
#[test]
fn clean_document_exits_zero_with_an_envelope() {
    let doc = make_repo_with_doc("json-clean", "# repo\n\n## Repo Visibility: Private\n");
    shirabe()
        .arg("validate")
        .arg("--check")
        .arg("R8")
        .arg("--format")
        .arg("json")
        .arg(&doc)
        .assert()
        .code(0)
        .stdout(contains(ENVELOPE_TAG))
        .stdout(contains("\"outcome\": \"clean\""));
}

// --- `--pr-body --writing-style` (PB5) ---

/// The rule source shipped in this repository.
fn shipped_rules() -> std::path::PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../skills/writing-style/rules.yaml")
        .canonicalize()
        .expect("the shipped rule source exists")
}

/// A scratch repository (a `.git` directory and, when given, a CLAUDE.md or
/// CLAUDE.local.md) holding a pull request body, returned as (repo, body).
fn pr_scratch(
    tag: &str,
    claude_file: Option<(&str, &str)>,
    body: &str,
) -> (std::path::PathBuf, std::path::PathBuf) {
    let repo = std::env::temp_dir().join(format!("shirabe-cli-pb5-{tag}"));
    let _ = std::fs::remove_dir_all(&repo);
    std::fs::create_dir_all(repo.join(".git")).unwrap();
    if let Some((name, contents)) = claude_file {
        std::fs::write(repo.join(name), contents).unwrap();
    }
    let body_path = repo.join("body.md");
    std::fs::write(&body_path, body).unwrap();
    (repo, body_path)
}

// Split across source lines so no line restates the rule list.
const PB5_BODY: &str = concat!(
    "We tier the work and ",
    "leverage the cache.\n\n---\n\nA ",
    "tiered note.\n"
);

#[test]
fn writing_style_without_pr_body_exits_one() {
    shirabe()
        .arg("validate")
        .arg("--writing-style")
        .arg(shipped_rules())
        .assert()
        .code(1);
}

#[test]
fn writing_style_reports_pb5_findings_and_exits_two() {
    let (repo, body) = pr_scratch("findings", None, PB5_BODY);
    shirabe()
        .current_dir(&repo)
        .arg("validate")
        .arg("--pr-body")
        .arg(&body)
        .arg("--pr-title")
        .arg("feat: a seamless change")
        .arg("--writing-style")
        .arg(shipped_rules())
        .arg("--format")
        .arg("json")
        .assert()
        .code(2)
        .stdout(contains("\"schema\":\"shirabe-pr-body/v1\""))
        .stdout(contains(
            "[PB5] writing-style banned word \\\"seamless\\\" in the title",
        ))
        .stdout(contains(
            "[PB5] writing-style banned word \\\"leverage\\\" on line 1",
        ))
        .stdout(contains(
            "[PB5] writing-style banned word \\\"tier\\\" on line 1",
        ))
        .stdout(contains(
            "[PB5] writing-style banned word \\\"tiered\\\" on line 5",
        ));
}

#[test]
fn writing_style_honors_the_working_directorys_declared_vocabulary() {
    for (tag, file) in [
        ("vocab-md", "CLAUDE.md"),
        ("vocab-local", "CLAUDE.local.md"),
    ] {
        let (repo, body) = pr_scratch(
            tag,
            Some((file, "# repo\n\n## Prose Vocabulary: tier\n")),
            PB5_BODY,
        );
        shirabe()
            .current_dir(&repo)
            .arg("validate")
            .arg("--pr-body")
            .arg(&body)
            .arg("--writing-style")
            .arg(shipped_rules())
            .arg("--format")
            .arg("json")
            .assert()
            .code(2)
            .stdout(contains("banned word \\\"tier\\\"").not())
            .stdout(contains("banned word \\\"tiered\\\" on line 5"))
            .stderr(contains("declared prose vocabulary suppressed: tier"));
    }
}

#[test]
fn writing_style_rules_that_cannot_be_used_are_a_tool_error() {
    let (repo, body) = pr_scratch("bad-rules", None, PB5_BODY);
    let invalid = repo.join("invalid.yaml");
    std::fs::write(&invalid, "words: [unclosed\n").unwrap();
    let empty = repo.join("empty.yaml");
    std::fs::write(&empty, "words: []\n").unwrap();
    let missing = repo.join("missing.yaml");
    for rules in [&invalid, &empty, &missing] {
        shirabe()
            .current_dir(&repo)
            .arg("validate")
            .arg("--pr-body")
            .arg(&body)
            .arg("--writing-style")
            .arg(rules)
            .arg("--format")
            .arg("json")
            .assert()
            .code(1)
            .stdout(contains("shirabe-pr-body/v1").not())
            .stderr(contains("--writing-style:"));
    }
}

#[test]
fn pr_body_without_writing_style_ignores_banned_words() {
    let (repo, body) = pr_scratch("default", None, PB5_BODY);
    shirabe()
        .current_dir(&repo)
        .arg("validate")
        .arg("--pr-body")
        .arg(&body)
        .arg("--pr-title")
        .arg("feat: a seamless change")
        .arg("--format")
        .arg("json")
        .assert()
        .code(0)
        .stdout("{\"schema\":\"shirabe-pr-body/v1\",\"outcome\":\"clean\",\"findings\":[]}\n")
        .stderr("");
    shirabe()
        .current_dir(&repo)
        .arg("validate")
        .arg("--pr-body")
        .arg(&body)
        .arg("--pr-title")
        .arg("feat: a seamless change")
        .arg("--format")
        .arg("annotation")
        .assert()
        .code(0)
        .stdout("")
        .stderr("");
    shirabe()
        .current_dir(&repo)
        .arg("validate")
        .arg("--pr-body")
        .arg(&body)
        .arg("--pr-title")
        .arg("feat: a seamless change")
        .arg("--format")
        .arg("human")
        .assert()
        .code(0)
        .stdout(contains("pr-body: clean"))
        .stderr("");
}

// --- Unreadable inputs (exit 3) ---

/// A fresh scratch directory under the temp dir, named from `tag` so
/// parallel tests stay apart.
fn scratch_dir(tag: &str) -> std::path::PathBuf {
    let dir = std::env::temp_dir().join(format!("shirabe-cli-unreadable-{tag}"));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

/// Runs `shirabe validate --format json` on `args` and returns the exit code
/// and the parsed envelope.
fn validate_json(args: &[&std::ffi::OsStr]) -> (i32, serde_json::Value) {
    let output = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .env("PATH", gh_support::stand_in_path())
        .arg("validate")
        .arg("--format")
        .arg("json")
        .args(args)
        .output()
        .expect("shirabe runs");
    let envelope: serde_json::Value =
        serde_json::from_slice(&output.stdout).expect("stdout is a JSON envelope");
    (output.status.code().expect("exit code"), envelope)
}

/// The `IO` findings of an envelope, as (file, message) pairs.
fn io_findings(envelope: &serde_json::Value) -> Vec<(String, String)> {
    envelope["findings"]
        .as_array()
        .expect("findings array")
        .iter()
        .filter(|f| f["code"] == "IO")
        .map(|f| {
            assert_eq!(f["severity"], "error", "an IO finding is error level: {f}");
            (
                f["file"].as_str().unwrap().to_string(),
                f["message"].as_str().unwrap().to_string(),
            )
        })
        .collect()
}

#[test]
fn missing_markdown_path_exits_three_with_an_io_finding() {
    shirabe()
        .arg("validate")
        .arg("docs/does-not-exist.md")
        .assert()
        .code(3)
        .stdout(
            "::error file=docs/does-not-exist.md,line=1::docs/does-not-exist.md: no such file or directory\n",
        );
    let (code, envelope) = validate_json(&["docs/does-not-exist.md".as_ref()]);
    assert_eq!(code, 3);
    assert_eq!(envelope["summary"]["outcome"], "io");
    assert_eq!(
        io_findings(&envelope),
        vec![(
            "docs/does-not-exist.md".to_string(),
            "docs/does-not-exist.md: no such file or directory".to_string()
        )]
    );
}

#[test]
fn missing_non_markdown_path_exits_three_instead_of_being_skipped() {
    // This used to exit 0: the path had no artifact prefix and no `.md`
    // extension, so the run skipped it without looking.
    let (code, envelope) = validate_json(&["notes/does-not-exist.txt".as_ref()]);
    assert_eq!(code, 3);
    let io = io_findings(&envelope);
    assert_eq!(io.len(), 1);
    assert_eq!(io[0].0, "notes/does-not-exist.txt");
    assert!(io[0].1.contains("no such file or directory"), "{io:?}");
}

#[test]
fn directory_argument_exits_three_and_reads_nothing_inside() {
    let dir = scratch_dir("directory");
    // A document inside the directory that would report findings if read.
    std::fs::write(
        dir.join("DESIGN-inside.md"),
        "---\nstatus: Proposed\n---\n# x\n",
    )
    .unwrap();
    let (code, envelope) = validate_json(&[dir.as_os_str()]);
    assert_eq!(code, 3);
    let findings = envelope["findings"].as_array().unwrap();
    assert_eq!(
        findings.len(),
        1,
        "only the directory's own finding: {findings:?}"
    );
    let io = io_findings(&envelope);
    assert_eq!(io[0].0, dir.to_str().unwrap());
    assert!(io[0].1.contains("is a directory"), "{io:?}");
}

#[cfg(unix)]
#[test]
fn fifo_argument_exits_three_without_blocking() {
    use std::os::unix::ffi::OsStrExt;
    let dir = scratch_dir("fifo");
    let fifo = dir.join("DESIGN-fifo.md");
    let c_path = std::ffi::CString::new(fifo.as_os_str().as_bytes()).unwrap();
    // SAFETY: c_path is a valid NUL-terminated path.
    assert_eq!(unsafe { libc::mkfifo(c_path.as_ptr(), 0o644) }, 0, "mkfifo");

    // Nothing ever writes to the FIFO, so a run that opened it for reading
    // would block forever. Bound the wait instead of hanging the suite.
    let mut child = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .arg("validate")
        .arg("--format")
        .arg("json")
        .arg(&fifo)
        .stdout(std::process::Stdio::piped())
        .spawn()
        .expect("shirabe runs");
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(20);
    let status = loop {
        if let Some(status) = child.try_wait().unwrap() {
            break status;
        }
        if std::time::Instant::now() > deadline {
            let _ = child.kill();
            panic!("shirabe validate blocked on a FIFO");
        }
        std::thread::sleep(std::time::Duration::from_millis(50));
    };
    let output = child.wait_with_output().unwrap();
    assert_eq!(status.code(), Some(3));
    let envelope: serde_json::Value = serde_json::from_slice(&output.stdout).unwrap();
    let io = io_findings(&envelope);
    assert_eq!(io.len(), 1);
    assert!(io[0].1.contains("not a regular file"), "{io:?}");
}

#[cfg(unix)]
#[test]
fn unreadable_regular_file_exits_three_with_the_os_error() {
    use std::os::unix::fs::PermissionsExt;
    // SAFETY: geteuid has no preconditions.
    if unsafe { libc::geteuid() } == 0 {
        eprintln!("skipped: root reads a file whatever its mode");
        return;
    }
    let dir = scratch_dir("no-read");
    let doc = dir.join("DESIGN-locked.md");
    std::fs::write(&doc, "---\nschema: design/v1\nstatus: Proposed\n---\n# x\n").unwrap();
    std::fs::set_permissions(&doc, std::fs::Permissions::from_mode(0o000)).unwrap();
    let (code, envelope) = validate_json(&[doc.as_os_str()]);
    std::fs::set_permissions(&doc, std::fs::Permissions::from_mode(0o644)).unwrap();
    assert_eq!(code, 3);
    let io = io_findings(&envelope);
    assert_eq!(io.len(), 1);
    assert!(io[0].1.contains("Permission denied"), "{io:?}");
}

#[test]
fn missing_path_beside_a_violating_document_exits_three_and_keeps_its_findings() {
    let doc = make_brief("missing-beside-violation", BRIEF_NAMING_A_DESIGN);
    let (code, envelope) = validate_json(&["docs/does-not-exist.md".as_ref(), doc.as_os_str()]);
    assert_eq!(code, 3, "unreadable outranks violations");
    let codes: Vec<&str> = envelope["findings"]
        .as_array()
        .unwrap()
        .iter()
        .map(|f| f["code"].as_str().unwrap())
        .collect();
    assert!(codes.contains(&"IO"), "{codes:?}");
    assert!(
        codes.contains(&"R10"),
        "the other document's findings still print: {codes:?}"
    );
}

#[test]
fn io_finding_survives_a_check_selection() {
    shirabe()
        .arg("validate")
        .arg("--check")
        .arg("FC01")
        .arg("docs/does-not-exist.md")
        .assert()
        .code(3)
        .stdout(contains(
            "docs/does-not-exist.md: no such file or directory",
        ));
}

#[test]
fn unreadable_path_with_a_newline_prints_one_annotation_line() {
    let output = shirabe()
        .arg("validate")
        .arg("docs/evil\n::warning::forged.md")
        .output()
        .unwrap();
    assert_eq!(output.status.code(), Some(3));
    let stdout = String::from_utf8(output.stdout).unwrap();
    let lines: Vec<&str> = stdout.lines().collect();
    assert_eq!(lines.len(), 1, "one workflow command only: {stdout:?}");
    assert!(lines[0].starts_with("::error "), "{stdout:?}");
}

#[test]
fn valid_document_output_is_unchanged() {
    // The golden baseline the parity suite holds, for a clean document: no
    // output and exit 0.
    let golden = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/golden");
    let expected =
        std::fs::read(golden.join("expected/synthetic/STRATEGY-clean.md.stdout")).unwrap();
    let output = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .current_dir(golden.join("corpus"))
        .env_remove("SHIRABE_PR_NUMBER")
        .env_remove("GITHUB_REF")
        .env_remove("GITHUB_REPOSITORY")
        .env_remove("GITHUB_TOKEN")
        .arg("validate")
        .arg("synthetic/STRATEGY-clean.md")
        .output()
        .unwrap();
    assert_eq!(output.status.code(), Some(0));
    assert_eq!(output.stdout, expected);
}

// --- Inputs that weren't checked (exit 4) and the input tally ---

/// A DESIGN with no `schema:` line: routed to the design format, then not
/// checked against it.
const DESIGN_WITHOUT_SCHEMA: &str = "---\nstatus: Proposed\n---\n# x\n";

/// Writes `body` to `name` in a fresh scratch directory and returns the path.
fn scratch_file(tag: &str, name: &str, body: &str) -> std::path::PathBuf {
    let path = scratch_dir(tag).join(name);
    std::fs::write(&path, body).unwrap();
    path
}

/// The golden corpus's clean STRATEGY, copied into a fresh scratch directory.
fn clean_document(tag: &str) -> std::path::PathBuf {
    let golden = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/golden/corpus/synthetic/STRATEGY-clean.md");
    let path = scratch_dir(tag).join("STRATEGY-clean.md");
    std::fs::copy(golden, &path).unwrap();
    path
}

#[test]
fn subset_run_keeps_a_schema_less_document_in_skipped_and_exits_four() {
    // `--check FC01` used to drop the SCHEMA finding, and the run exited 0
    // having checked nothing in the file.
    let doc = scratch_file("subset-json", "DESIGN-no-schema.md", DESIGN_WITHOUT_SCHEMA);
    let (code, envelope) = validate_json(&["--check".as_ref(), "FC01".as_ref(), doc.as_os_str()]);
    assert_eq!(code, 4);
    assert_eq!(envelope["summary"]["outcome"], "incomplete");
    let skipped: Vec<&str> = envelope["skipped"]
        .as_array()
        .expect("skipped array")
        .iter()
        .map(|s| s["file"].as_str().unwrap())
        .collect();
    assert_eq!(skipped, vec![doc.to_str().unwrap()]);
    assert_eq!(envelope["inputs"]["not_checked"], 1);
}

#[test]
fn subset_run_prints_the_schema_finding_in_human_format() {
    let doc = scratch_file("subset-human", "DESIGN-no-schema.md", DESIGN_WITHOUT_SCHEMA);
    shirabe()
        .args(["validate", "--check", "FC01", "--format", "human"])
        .arg(&doc)
        .assert()
        .code(4)
        .stdout(contains("schema field missing, skipping"));
}

#[test]
fn subset_run_still_reports_a_missing_path() {
    let (code, envelope) = validate_json(&[
        "--check".as_ref(),
        "FC01".as_ref(),
        "docs/does-not-exist.md".as_ref(),
    ]);
    assert_eq!(code, 3);
    assert_eq!(io_findings(&envelope).len(), 1);
}

/// One valid document, one non-Markdown file with no artifact prefix, one
/// schema-less DESIGN and one missing path, all in one scratch directory.
fn four_kinds_of_input(tag: &str) -> Vec<std::ffi::OsString> {
    let clean = clean_document(tag);
    let dir = clean.parent().unwrap().to_path_buf();
    let notes = dir.join("notes.txt");
    std::fs::write(&notes, "plain text\n").unwrap();
    let design = dir.join("DESIGN-no-schema.md");
    std::fs::write(&design, DESIGN_WITHOUT_SCHEMA).unwrap();
    vec![
        clean.into_os_string(),
        notes.into_os_string(),
        design.into_os_string(),
        dir.join("missing.md").into_os_string(),
    ]
}

#[test]
fn json_tally_counts_each_input_once() {
    let inputs = four_kinds_of_input("tally-json");
    let args: Vec<&std::ffi::OsStr> = inputs.iter().map(|s| s.as_os_str()).collect();
    let (code, envelope) = validate_json(&args);
    assert_eq!(code, 3);
    assert_eq!(
        envelope["inputs"],
        serde_json::json!({
            "given": 4,
            "validated": 1,
            "not_applicable": 1,
            "not_checked": 1,
            "unreadable": 1
        })
    );
    assert!(envelope.get("message").is_none());
}

#[test]
fn json_keeps_its_existing_keys_in_order_with_the_new_ones_last() {
    // serde_json's map is ordered by key, so read the order off the raw text.
    let inputs = four_kinds_of_input("key-order");
    let output = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .args(["validate", "--format", "json"])
        .args(&inputs)
        .output()
        .unwrap();
    let text = String::from_utf8(output.stdout).unwrap();
    let top: Vec<&str> = text
        .lines()
        .filter_map(|l| l.strip_prefix("  \""))
        .filter_map(|l| l.split('"').next())
        .collect();
    assert_eq!(
        top,
        vec![
            "schema_version",
            "summary",
            "findings",
            "skipped",
            "advisory",
            "inputs"
        ]
    );
    let empty = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .args(["validate", "--format", "json"])
        .output()
        .unwrap();
    let text = String::from_utf8(empty.stdout).unwrap();
    let top: Vec<&str> = text
        .lines()
        .filter_map(|l| l.strip_prefix("  \""))
        .filter_map(|l| l.split('"').next())
        .collect();
    assert_eq!(
        top,
        vec![
            "schema_version",
            "summary",
            "findings",
            "advisory",
            "inputs",
            "message"
        ]
    );
}

#[test]
fn human_output_ends_with_the_tally_and_annotations_have_none() {
    let inputs = four_kinds_of_input("tally-human");
    let human = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .args(["validate", "--format", "human"])
        .args(&inputs)
        .output()
        .unwrap();
    assert_eq!(human.status.code(), Some(3));
    let stdout = String::from_utf8(human.stdout).unwrap();
    assert_eq!(
        stdout.lines().last(),
        Some("Inputs: 4 given, 1 validated, 1 not applicable, 1 not checked, 1 unreadable"),
        "{stdout}"
    );

    let annotations = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .arg("validate")
        .args(&inputs)
        .output()
        .unwrap();
    assert_eq!(annotations.status.code(), Some(3));
    let stdout = String::from_utf8(annotations.stdout).unwrap();
    assert!(!stdout.contains("Inputs:"), "{stdout}");
    let lines: Vec<&str> = stdout.lines().collect();
    assert_eq!(
        lines.len(),
        2,
        "the SCHEMA notice and the IO error: {stdout}"
    );
    assert!(lines[0].starts_with("::notice file="), "{stdout}");
    assert!(
        lines[0].ends_with("::schema field missing, skipping"),
        "{stdout}"
    );
    assert!(lines[1].starts_with("::error file="), "{stdout}");
}

#[test]
fn unparseable_frontmatter_counts_as_not_checked_and_exits_one() {
    let doc = scratch_file(
        "unclosed",
        "DESIGN-unclosed.md",
        "---\nschema: design/v1\nstatus: Proposed\n",
    );
    let (code, envelope) = validate_json(&[doc.as_os_str()]);
    assert_eq!(code, 1);
    assert_eq!(envelope["inputs"]["given"], 1);
    assert_eq!(envelope["inputs"]["not_checked"], 1);
}

#[test]
fn mixed_inputs_resolve_by_precedence() {
    let design = scratch_file("precedence", "DESIGN-no-schema.md", DESIGN_WITHOUT_SCHEMA);
    let violating = make_brief("precedence", BRIEF_NAMING_A_DESIGN);
    let clean = clean_document("precedence-clean");
    let code = |args: &[&std::ffi::OsStr]| validate_json(args).0;

    assert_eq!(
        code(&[
            "docs/does-not-exist.md".as_ref(),
            violating.as_os_str(),
            design.as_os_str()
        ]),
        3,
        "unreadable outranks violations and a skip"
    );
    assert_eq!(
        code(&[violating.as_os_str(), design.as_os_str()]),
        2,
        "violations outrank a skip"
    );
    assert_eq!(
        code(&[design.as_os_str(), clean.as_os_str()]),
        4,
        "a skip outranks clean"
    );
    assert_eq!(code(&[clean.as_os_str()]), 0, "clean alone");
}

// --- Checks a subset run left out ---

/// A golden-corpus DESIGN that validates clean, copied into a fresh scratch
/// directory.
fn valid_design(tag: &str) -> std::path::PathBuf {
    let golden = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/golden/corpus/synthetic/DESIGN-stress-deep-nesting.md");
    let path = scratch_dir(tag).join("DESIGN-valid.md");
    std::fs::copy(golden, &path).unwrap();
    path
}

/// The top-level keys of a JSON envelope in the order printed.
fn top_level_keys(text: &str) -> Vec<String> {
    text.lines()
        .filter_map(|l| l.strip_prefix("  \""))
        .filter_map(|l| l.split('"').next())
        .map(str::to_string)
        .collect()
}

#[test]
fn subset_run_names_the_design_checks_it_left_out() {
    let doc = valid_design("not-run-json");
    let output = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .args(["validate", "--check", "FC01", "--format", "json"])
        .arg(&doc)
        .output()
        .unwrap();
    assert_eq!(output.status.code(), Some(0));
    let text = String::from_utf8(output.stdout).unwrap();
    let envelope: serde_json::Value = serde_json::from_str(&text).unwrap();
    let codes: Vec<&str> = envelope["checks_not_run"]
        .as_array()
        .expect("checks_not_run array")
        .iter()
        .map(|c| c.as_str().unwrap())
        .collect();
    let mut sorted = codes.clone();
    sorted.sort_unstable();
    assert_eq!(codes, sorted, "sorted");
    assert!(codes.contains(&"FC03"), "{codes:?}");
    assert!(!codes.contains(&"FC01"), "{codes:?}");
    for not_design in [
        "FC05", "FC11", "FC14", "FC16", "FC21", "FC22", "R7", "R8", "R9",
    ] {
        assert!(!codes.contains(&not_design), "{not_design} in {codes:?}");
    }
    assert_eq!(
        top_level_keys(&text),
        vec![
            "schema_version",
            "summary",
            "findings",
            "advisory",
            "checks_not_run",
            "inputs"
        ]
    );
}

#[test]
fn subset_run_prints_not_run_above_the_tally_in_human_format_only() {
    let doc = valid_design("not-run-human");
    let json = validate_json(&["--check".as_ref(), "FC01".as_ref(), doc.as_os_str()]).1;
    let expected: Vec<&str> = json["checks_not_run"]
        .as_array()
        .unwrap()
        .iter()
        .map(|c| c.as_str().unwrap())
        .collect();

    let human = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .args(["validate", "--check", "FC01", "--format", "human"])
        .arg(&doc)
        .output()
        .unwrap();
    assert_eq!(human.status.code(), Some(0));
    let stdout = String::from_utf8(human.stdout).unwrap();
    let lines: Vec<&str> = stdout.lines().collect();
    let n = lines.len();
    assert!(lines[n - 1].starts_with("Inputs:"), "{stdout}");
    assert_eq!(
        lines[n - 2],
        format!("Not run (not selected): {}", expected.join(", ")),
        "{stdout}"
    );

    let annotate = |check: bool| {
        let mut cmd = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"));
        cmd.arg("validate");
        if check {
            cmd.args(["--check", "FC01"]);
        }
        let out = cmd.arg(&doc).output().unwrap();
        String::from_utf8(out.stdout).unwrap()
    };
    let subset = annotate(true);
    assert!(!subset.contains("Not run"), "{subset}");
    // The selected check found nothing, so the subset prints no finding
    // line; every line it does print is one the full run prints too.
    let full = annotate(false);
    for line in subset.lines() {
        assert!(full.lines().any(|l| l == line), "{line}");
    }
}

#[test]
fn run_without_check_has_no_not_run_output() {
    let doc = valid_design("not-run-absent");
    let (code, envelope) = validate_json(&[doc.as_os_str()]);
    assert_eq!(code, 0);
    assert!(envelope.get("checks_not_run").is_none());
    shirabe()
        .args(["validate", "--format", "human"])
        .arg(&doc)
        .assert()
        .code(0)
        .stdout(contains("Not run").not());
}

#[test]
fn subset_run_that_validated_nothing_has_an_empty_not_run_list() {
    let dir = scratch_dir("not-run-empty");
    let notes = dir.join("notes.txt");
    std::fs::write(&notes, "plain text\n").unwrap();
    let missing = dir.join("missing.md");
    let (code, envelope) = validate_json(&[
        "--check".as_ref(),
        "FC01".as_ref(),
        notes.as_os_str(),
        missing.as_os_str(),
    ]);
    assert_eq!(code, 3);
    assert_eq!(envelope["checks_not_run"], serde_json::json!([]));

    // With a schema-less document in `skipped` and the no-files message the
    // envelope still parses and keeps its order.
    let design = scratch_file(
        "not-run-skipped",
        "DESIGN-no-schema.md",
        DESIGN_WITHOUT_SCHEMA,
    );
    let out = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .args(["validate", "--check", "FC01", "--format", "json"])
        .arg(&design)
        .output()
        .unwrap();
    let text = String::from_utf8(out.stdout).unwrap();
    serde_json::from_str::<serde_json::Value>(&text).unwrap();
    assert_eq!(
        top_level_keys(&text),
        vec![
            "schema_version",
            "summary",
            "findings",
            "skipped",
            "advisory",
            "checks_not_run",
            "inputs"
        ]
    );
    let out = std::process::Command::new(env!("CARGO_BIN_EXE_shirabe"))
        .args(["validate", "--check", "FC01", "--format", "json"])
        .output()
        .unwrap();
    let text = String::from_utf8(out.stdout).unwrap();
    let v: serde_json::Value = serde_json::from_str(&text).unwrap();
    assert_eq!(v["checks_not_run"], serde_json::json!([]));
    assert_eq!(
        top_level_keys(&text),
        vec![
            "schema_version",
            "summary",
            "findings",
            "advisory",
            "checks_not_run",
            "inputs",
            "message"
        ]
    );
}

// --- FC07 says when it examined nothing ---

/// A roadmap whose diagram puts status classes on feature-keyed nodes only,
/// with `{classes}` standing for the class lines.
fn feature_keyed_roadmap(classes: &str) -> String {
    format!(
        "---\nschema: roadmap/v1\nstatus: Active\n---\n\n# ROADMAP: features\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| F1 | needs-design | None | Not started |\n| _Alpha._ | | | |\n| F2 | needs-spike | F1 | Not started |\n| _Beta._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    F1[\"alpha\"]\n    F2[\"beta\"]\n    F1 --> F2\n{classes}```\n"
    )
}

/// The FC07 findings of an envelope that say the pass examined nothing.
fn fc07_skipped(envelope: &serde_json::Value) -> Vec<serde_json::Value> {
    envelope["findings"]
        .as_array()
        .expect("findings array")
        .iter()
        .filter(|f| {
            f["code"] == "FC07"
                && f["message"]
                    .as_str()
                    .unwrap_or("")
                    .contains("examined 0 of")
        })
        .cloned()
        .collect()
}

#[test]
fn fc07_feature_keyed_status_classes_get_a_skipped_notice() {
    let dir = scratch_dir("fc07-feature-keyed");
    let classed = dir.join("ROADMAP-classed.md");
    std::fs::write(
        &classed,
        feature_keyed_roadmap(
            "    classDef ready fill:#bbdefb\n    classDef blocked fill:#fff9c4\n    class F1 ready\n    class F2 blocked\n",
        ),
    )
    .unwrap();
    let plain = dir.join("ROADMAP-plain.md");
    std::fs::write(&plain, feature_keyed_roadmap("")).unwrap();

    let (code, envelope) = validate_json(&[classed.as_os_str()]);
    let skipped = fc07_skipped(&envelope);
    assert_eq!(skipped.len(), 1, "one skipped notice: {envelope}");
    assert_eq!(skipped[0]["severity"], "notice");
    let message = skipped[0]["message"].as_str().unwrap();
    assert!(message.contains("examined 0 of 2"), "{message}");
    assert!(message.contains("issue-keyed"), "{message}");
    // The notice doesn't change the exit: the same roadmap without the
    // class lines (and so without the notice) exits the same way.
    let (plain_code, plain_envelope) = validate_json(&[plain.as_os_str()]);
    assert!(fc07_skipped(&plain_envelope).is_empty(), "{plain_envelope}");
    assert_eq!(code, plain_code, "{envelope}\n{plain_envelope}");

    let check = std::ffi::OsStr::new("--check");
    let fc07 = std::ffi::OsStr::new("FC07");
    let (code, envelope) = validate_json(&[check, fc07, classed.as_os_str()]);
    let skipped = fc07_skipped(&envelope);
    assert_eq!(skipped.len(), 1, "survives --check FC07: {envelope}");
    assert_eq!(skipped[0]["severity"], "notice");
    assert_eq!(code, 0, "a notice alone exits 0: {envelope}");
}

#[test]
fn fc07_issue_keyed_node_gets_no_skipped_notice() {
    let dir = scratch_dir("fc07-issue-keyed");
    let doc = dir.join("ROADMAP-issue.md");
    std::fs::write(
        &doc,
        "---\nschema: roadmap/v1\nstatus: Active\n---\n\n# ROADMAP: issues\n\n## Implementation Issues\n\n| Feature | Issues | Dependencies | Status |\n|---------|--------|--------------|--------|\n| F1 | [#1](https://example.com/1) | None | Not started |\n| _Alpha._ | | | |\n\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1[\"#1: alpha\"]\n    classDef ready fill:#bbdefb\n    class I1 ready\n```\n",
    )
    .unwrap();
    let check = std::ffi::OsStr::new("--check");
    let fc07 = std::ffi::OsStr::new("FC07");
    let (_, envelope) = validate_json(&[check, fc07, doc.as_os_str()]);
    assert!(fc07_skipped(&envelope).is_empty(), "{envelope}");
}
