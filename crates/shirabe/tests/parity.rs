//! Golden-output parity tests (DESIGN Decision 3, Layer 1).
//!
//! For each file under `tests/fixtures/golden/corpus/`, run the Rust
//! `shirabe` binary with the corpus directory as the working directory
//! (passing the corpus-relative path), and assert its stdout, stderr, and
//! exit code byte-match the captured Go baseline under
//! `tests/fixtures/golden/expected/<path>.{stdout,stderr,exit}`.
//!
//! The baseline is captured by `tests/fixtures/capture_go_baseline.sh` from
//! the Go binary built at the pinned baseline commit. These tests are the
//! preservation contract: any byte divergence between the Rust port and the
//! frozen Go reference fails here with a side-by-side diff.
//!
//! There is one `#[test]` per corpus file (the design's "one #[test] per
//! corpus file" requirement) so a failure names the exact diverging file.

mod gh_support;

use std::path::{Path, PathBuf};
use std::process::Command;

/// Absolute path to `tests/fixtures/golden`.
fn golden_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/golden")
}

/// Run the Rust binary against one corpus file and assert byte-for-byte
/// parity with the captured Go baseline on stdout, stderr, and exit code.
///
/// `rel` is the corpus-relative path (e.g. `synthetic/PLAN-r6-broken-upstream.md`).
/// The binary is invoked with the corpus directory as its working directory
/// and `rel` as the argument, mirroring exactly how the baseline was
/// captured, so the `file=<path>` annotation is the relative path and the
/// bytes are host-independent.
fn assert_parity(rel: &str) {
    let golden = golden_dir();
    let corpus_dir = golden.join("corpus");
    let expected_base = golden.join("expected").join(rel);

    let bin = env!("CARGO_BIN_EXE_shirabe");
    let output = Command::new(bin)
        .current_dir(&corpus_dir)
        .env("PATH", gh_support::stand_in_path())
        // Clear FC09's env-var surface so the parity baselines remain
        // deterministic regardless of whether the test runs locally or
        // in GitHub Actions. With these unset, FC09 emits exactly the
        // Sub-check C skip notice on plan/roadmap fixtures and nothing
        // on schema-mismatching docs (DESIGN Decision 7).
        .env_remove("SHIRABE_PR_NUMBER")
        .env_remove("GITHUB_REF")
        .env_remove("GITHUB_REPOSITORY")
        .env_remove("GITHUB_TOKEN")
        .arg("validate")
        .arg(rel)
        .output()
        .expect("failed to run shirabe");

    let expected_stdout = read_expected(&expected_base, "stdout");
    let expected_stderr = read_expected(&expected_base, "stderr");
    let expected_exit: i32 = read_expected(&expected_base, "exit")
        .trim()
        .parse()
        .expect("expected exit file holds an integer");

    let actual_stdout = String::from_utf8_lossy(&output.stdout);
    let actual_stderr = String::from_utf8_lossy(&output.stderr);
    let actual_exit = output.status.code().unwrap_or(-1);

    assert_eq!(
        actual_stdout, expected_stdout,
        "STDOUT divergence for {rel}\n--- expected (Go) ---\n{expected_stdout}\n--- actual (Rust) ---\n{actual_stdout}\n"
    );
    assert_eq!(
        actual_stderr, expected_stderr,
        "STDERR divergence for {rel}\n--- expected (Go) ---\n{expected_stderr}\n--- actual (Rust) ---\n{actual_stderr}\n"
    );
    assert_eq!(
        actual_exit, expected_exit,
        "EXIT divergence for {rel}: expected {expected_exit} (Go), got {actual_exit} (Rust)"
    );
}

/// Read one captured baseline file (`<corpus-path>.<ext>`, e.g.
/// `synthetic/PLAN-r6-broken-upstream.md.stdout`). A missing file is
/// treated as empty output, matching how the capture writes empty
/// stdout/stderr.
fn read_expected(base: &Path, ext: &str) -> String {
    let path = base.with_file_name(format!(
        "{}.{ext}",
        base.file_name().unwrap().to_string_lossy()
    ));
    std::fs::read_to_string(&path).unwrap_or_default()
}

macro_rules! parity_tests {
    ($($name:ident => $rel:literal,)*) => {
        $(
            #[test]
            fn $name() {
                assert_parity($rel);
            }
        )*
    };
}

parity_tests! {
    // Real committed artifacts (frozen snapshots).
    real_brief_strategy_skill   => "real/BRIEF-shirabe-strategy-skill.md",
    real_design_gha_validation  => "real/DESIGN-gha-doc-validation.md",
    real_plan_roadmap_plan_std  => "real/PLAN-roadmap-plan-standardization.md",
    real_prd_roadmap_skill      => "real/PRD-roadmap-skill.md",
    real_roadmap_strategic      => "real/ROADMAP-strategic-pipeline.md",

    // Synthetic edge cases (one per validation path).
    fc01_missing_fields         => "synthetic/DESIGN-fc01-missing-fields.md",
    fc02_wrong_status           => "synthetic/DESIGN-fc02-wrong-status.md",
    fc03_status_mismatch        => "synthetic/DESIGN-fc03-status-mismatch.md",
    fc04_missing_sections       => "synthetic/DESIGN-fc04-missing-sections.md",
    missing_frontmatter         => "synthetic/DESIGN-missing-frontmatter.md",
    sanitize_newline_injection  => "synthetic/DESIGN-sanitize-newline-injection.md",
    stress_anchor_cycle         => "synthetic/DESIGN-stress-anchor-cycle.md",
    stress_deep_nesting         => "synthetic/DESIGN-stress-deep-nesting.md",
    typed_scalar_status         => "synthetic/DESIGN-typed-scalar-status.md",
    typed_scalar_hex_status     => "synthetic/DESIGN-typed-scalar-hex-status.md",
    typed_scalar_null_status    => "synthetic/DESIGN-typed-scalar-null-status.md",
    typed_scalar_roundtrip_bool => "synthetic/DESIGN-typed-scalar-roundtrip-bool.md",
    typed_scalar_roundtrip_int  => "synthetic/DESIGN-typed-scalar-roundtrip-underscore-int.md",
    plan_clean_typed_scalars    => "synthetic/PLAN-clean-typed-scalars.md",
    fc05_legacy_table           => "synthetic/PLAN-fc05-legacy-table.md",
    fc05_missing_description    => "synthetic/PLAN-fc05-missing-description.md",
    fc06_dangling_dependency    => "synthetic/PLAN-fc06-dangling-dependency.md",
    r6_broken_upstream          => "synthetic/PLAN-r6-broken-upstream.md",
    unrecognized_format         => "synthetic/README-unrecognized-format.md",
    fc05_divergent_header       => "synthetic/ROADMAP-fc05-divergent-header.md",
    strategy_clean              => "synthetic/STRATEGY-clean.md",
    r8_prohibited_section       => "synthetic/STRATEGY-r8-prohibited-section.md",
    r7_prohibited_sections      => "synthetic/VISION-r7-prohibited-sections.md",
}

/// Documented, accepted out-of-contract divergence on malformed UTF-8 in
/// frontmatter (DESIGN Decision 3; pm's DESIGN known-divergences list).
///
/// Go's `parseDocBytes` runs `yaml.Unmarshal` on raw bytes, so an invalid
/// UTF-8 octet errors and main.go emits a single `could not read file:
/// parse frontmatter ... yaml: invalid leading UTF-8 octet` annotation.
/// Rust's `parse_doc_bytes` decodes via `String::from_utf8_lossy`, which
/// replaces the bad byte with U+FFFD, so parsing proceeds lossily and
/// validation runs (FC04 etc.).
///
/// This is NOT a pending fix: invalid UTF-8 cannot be a real committed
/// markdown artifact, so the divergence is fundamentally out of the
/// preservation contract and is accepted as documented (same class as the
/// control-char nit). The fixture stays because Decision 3 mandates a
/// malformed-UTF-8 stress input; the test is intentionally `#[ignore]`d
/// because the divergence is accepted, not because a fix is owed.
#[test]
#[ignore = "documented out-of-contract divergence (DESIGN Decision 3): Go yaml.v3 errors on invalid UTF-8, saphyr lossy-decodes; design-mandated stress fixture kept, ignored because accepted not pending"]
fn stress_malformed_utf8() {
    assert_parity("synthetic/DESIGN-stress-malformed-utf8.md");
}
