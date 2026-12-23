// A stand-in `gh` for tests. Tests don't depend on GitHub or on the caller's
// sign-in, and `shirabe validate` runs `gh auth status` when a plan or roadmap
// needs a GitHub read, so a test that can get there puts this one first on PATH.
// A test program that reaches the real gh fails under `cargo test`
// (scripts/lib/cargo-test-runner.sh, which also says how a test that needs the
// real one gets it).
//
// Plain comments, not `//!`: populate.rs and shirabe-validate's
// summary_order_provenance.rs bring this file in with `include!`.

/// `PATH` with the stand-in `gh` first, for a program a test starts.
#[allow(dead_code)]
pub fn stand_in_path() -> String {
    let bin = concat!(env!("CARGO_MANIFEST_DIR"), "/../../scripts/lib/stand-in-gh");
    format!("{bin}:{}", std::env::var("PATH").unwrap_or_default())
}

/// For a test that calls the validator in its own process, where only the
/// process's own `PATH` decides which `gh` runs. Changing it there would hide
/// a later call from every other test of the program, so the test runs again
/// in a process of its own:
///
/// ```ignore
/// if gh_support::reran_with_stand_in("tests::the_test") {
///     return;
/// }
/// ```
///
/// `test` is the test's full name, as `--exact` takes it. Returns false in the
/// second process, where the test goes on.
#[allow(dead_code)]
pub fn reran_with_stand_in(test: &str) -> bool {
    const MARK: &str = "SHIRABE_TEST_STAND_IN_GH";
    if std::env::var_os(MARK).is_some() {
        return false;
    }
    let out = std::process::Command::new(std::env::current_exe().expect("the test program"))
        .args(["--exact", test])
        .env(MARK, "1")
        .env("PATH", stand_in_path())
        .output()
        .expect("run the test again");
    let text = String::from_utf8_lossy(&out.stdout);
    assert!(
        out.status.success() && text.contains("1 passed"),
        "{test}, run again with a stand-in gh:\n{text}{}",
        String::from_utf8_lossy(&out.stderr)
    );
    true
}
