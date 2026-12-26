#!/usr/bin/env bash
# late-test-edit-forms_test.sh -- the lines that keep a late test edit from
# being judged in place, because they may skip a test, narrow the run to
# another one, end it early or hide its failure (references/red-first.md, A
# late edit, judged once in place). One row for each form a test framework,
# plain shell or this repository has, each asked of late_switched_off in
# panel-scope-late.sh as one line added to a test. The rows after them are
# ordinary test lines, which it lets through.
#
# Usage: bash skills/work-on/scripts/late-test-edit-forms_test.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../../../scripts/lib/suite-skip.sh
. "$HERE/../../../scripts/lib/suite-skip.sh" || exit 1
type -P git >/dev/null || suite_skip "git not on PATH"

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

WORK=$(mktemp -d) || { echo "FAIL: could not create a temporary directory"; exit 1; }
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$WORK/repo/tests"
# shellcheck source=panel-scope-late.sh
. "$HERE/panel-scope-late.sh" || exit 1

# <what it is>|<the added line>
cat > "$WORK/closes" <<'ROWS'
pytest: skip mark|@pytest.mark.skip(reason="later")
pytest: skipif mark|@pytest.mark.skipif(sys.version_info < (3, 9), reason="old")
pytest: xfail mark|@pytest.mark.xfail
pytest: skip call|    pytest.skip("later")
pytest: importorskip|np = pytest.importorskip("numpy")
pytest: module mark|pytestmark = pytest.mark.usefixtures("db")
pytest: a mark runs leave out|@pytest.mark.slow
pytest: __test__|    __test__ = False
pytest: collect_ignore|collect_ignore = ["greet_test.py"]
pytest: exit|    pytest.exit("enough")
pytest: no parameters|@pytest.mark.parametrize("name", [])
unittest: skip|@unittest.skip("later")
unittest: skipUnless|@unittest.skipUnless(HAS_DB, "no db")
unittest: skipTest|        self.skipTest("later")
unittest: SkipTest|        raise unittest.SkipTest("later")
unittest: expectedFailure|    @unittest.expectedFailure
unittest: load_tests|def load_tests(loader, tests, pattern):
python: an emptied body|        pass
python: a swallowed error|        except AssertionError: pass
python: a suppressed error|    with contextlib.suppress(AssertionError):
python: a test unbound|del test_ada
python: a test replaced|test_ada = None
python: SystemExit|    raise SystemExit
python: sys.exit|sys.exit(0)
python: a bare return|    return
nose: nottest|@nottest
Jest: it.skip|it.skip("greets Ada", () => {
Jest: test.skip.each|test.skip.each([1, 2])("greets %s", () => {
Jest: xit|xit("greets Ada", () => {
Jest: xdescribe|xdescribe("greet", () => {
Jest: it.only|it.only("greets Bob", () => {
Jest: test.only|test.only("greets Bob", () => {
Jest: describe.only|describe.only("other", () => {
Jest: fit|fit("greets Bob", () => {
Jest: fdescribe|fdescribe("other", () => {
Jest: test.todo|test.todo("greets Ada");
Jest: test.failing|test.failing("greets Ada", () => {
Jest: test.concurrent.failing|test.concurrent.failing("greets Ada", () => {
Jest: only by its name|it["only"]("greets Bob", () => {
Jest: an empty table|test.each([])("greets %s", () => {
Vitest: skipIf|it.skipIf(isCI)("greets Ada", () => {
Vitest: runIf|it.runIf(hasDb)("greets Ada", () => {
Vitest: test.fails|test.fails("greets Ada", () => {
Mocha: this.skip|    this.skip();
Mocha: a case with no body|it("greets Ada");
Mocha: xspecify|xspecify("greets Ada", function () {
Playwright: test.fixme|test.fixme("greets Ada", async ({ page }) => {
Playwright: a fixme call|  test.fixme();
Playwright: test.fail|test.fail("greets Ada", async ({ page }) => {
Playwright: describe.only|test.describe.only("other", () => {
Playwright: a mode|test.describe.configure({ mode: "skip" });
JavaScript: an early return|  return;
JavaScript: process.exit|process.exit(0);
JUnit 5: @Disabled|    @Disabled("later")
JUnit 5: @DisabledOnOs|    @DisabledOnOs(OS.MAC)
JUnit 5: @EnabledIf|    @EnabledIf("hasDb")
JUnit 5: @EnabledOnOs|    @EnabledOnOs(OS.LINUX)
JUnit 5: @EnabledIfEnvironmentVariable|    @EnabledIfEnvironmentVariable(named = "X", matches = "1")
JUnit 5: @Tag|    @Tag("slow")
JUnit: assumeTrue|        assumeTrue(hasDb());
JUnit: assumeFalse|        assumeFalse(onCi());
JUnit: assumeThat|        Assume.assumeThat(name, is("Ada"));
JUnit 5: assumingThat|        assumingThat(hasDb(), () -> check());
JUnit 5: aborted|        throw new TestAbortedException();
JUnit 4: @Ignore|    @Ignore
JUnit 4: @Category|    @Category(Slow.class)
TestNG: enabled = false|    @Test(enabled = false)
NUnit: Explicit|    [Explicit]
NUnit: Inconclusive|        Assert.Inconclusive("later");
xUnit: Skip|    [Fact(Skip = "later")]
Go: t.Skip|	t.Skip("later")
Go: t.SkipNow|	t.SkipNow()
Go: t.Skipf|	t.Skipf("no %s", name)
Go: testing.Short|	if testing.Short() {
Go: a build constraint|//go:build integration
Go: an old build constraint|// +build ignore
Go: an environment condition|	if os.Getenv("DB") != "" {
Go: a platform condition|	if runtime.GOOS == "linux" {
Go: an early return|		return
Go: os.Exit|	os.Exit(0)
Go: runtime.Goexit|	runtime.Goexit()
Rust: ignore|#[ignore]
Rust: ignore with a reason|#[ignore = "later"]
Rust: should_panic|#[should_panic]
Rust: cfg|#[cfg(feature = "slow")]
Rust: cfg_attr|#[cfg_attr(target_os = "macos", ignore)]
Rust: catch_unwind|    let _ = std::panic::catch_unwind(|| check());
Rust: an early return|    return;
Rust: an early Ok|    return Ok(());
Rust: a doc test not run|/// ```no_run
PHPUnit: markTestSkipped|        $this->markTestSkipped("later");
PHPUnit: markTestIncomplete|        $this->markTestIncomplete();
PHPUnit: @requires|     * @requires extension pgsql
PHPUnit: RequiresPhp|    #[RequiresPhp(">= 8.3")]
PHPUnit: @group|     * @group slow
PHPUnit: no assertions|        $this->expectNotToPerformAssertions();
PHPUnit: an early return|        return $done;
PHP: die|die();
PHP: the rest not read|__halt_compiler();
Pest: only|})->only();
Pest: skip|})->skip();
RSpec: xit|  xit "greets Ada" do
RSpec: xdescribe|xdescribe "greet" do
RSpec: xcontext|  xcontext "with a name" do
RSpec: xexample|  xexample "greets Ada" do
RSpec: fit|  fit "greets Bob" do
RSpec: fcontext|  fcontext "other" do
RSpec: focus metadata|  it "greets Bob", :focus do
RSpec: focus: true|  it "greets Bob", focus: true do
RSpec: skip metadata|  it "greets Ada", skip: "later" do
RSpec: pending|    pending "later"
RSpec: a case with no body|  it "greets Ada"
RSpec: if: false|  it "greets Ada", if: false do
Ruby: a block comment|=begin
Ruby: the rest not read|__END__
bats: skip|  skip "later"
bats: focus|# bats test_tags=bats:focus
bats: return 0|  return 0
shell: exit 0|exit 0
shell: exit with nothing after it|exit
shell: exit in a list|[ -n "$DB" ] || { echo "no db"; exit; }
shell: exit with a variable|exit "$RC"
shell: exit 77|exit 77
shell: return with a variable|return "$RC"
shell: exec true|exec true
shell: a failure hidden by true|check Ada || true
shell: a failure hidden by a colon|check Ada || :
shell: a failure hidden by echo|check Ada || echo "failed"
shell: a failure hidden by a later true|check Ada; true
shell: errexit off|set +e
shell: errexit off by name|set +o errexit
shell: a trap|trap 'exit 0' EXIT
shell: if false|if false; then
shell: false and|false && check Ada
shell: only on CI|if [ -n "$CI" ]; then
shell: only on one system|if [ "$(uname)" = Linux ]; then
shell: a document nobody reads|: <<'EOF'
shell: a SKIP print|echo "SKIP: no greeting here"
C: if 0|#if 0
a block comment|/*
a markup comment|<!--
a Python string as a comment|"""
this repository: suite_skip|suite_skip "jq not on PATH"
this repository: suite_skip's exit|exit 87
this repository: suite_skip.main|suite_skip.main()
this repository: case_disabled|case_disabled greets-ada "#12" "flaps"
ROWS
cat > "$WORK/passes" <<'ROWS'
shell: a check|[ "$(./greet.sh Ada)" = "Hello, Ada" ] || { echo "expected Hello, Ada"; exit 1; }
shell: exit 1|exit 1
shell: return 1|  return 1
bats: a check|  [ "$status" -eq 0 ]
pytest: a case|def test_ada():
pytest: a check|    assert greet("Ada") == "Hello, Ada"
pytest: parameters|@pytest.mark.parametrize("name", ["Ada", "Bob"])
unittest: a check|        self.assertEqual(greet("Ada"), "Hello, Ada")
Jest: a case|it("greets Ada", () => {
Jest: a check|  expect(greet("Ada")).toBe("Hello, Ada");
JUnit: a case|    @Test void greetsAda() {
JUnit: a check|        assertEquals("Hello, Ada", greet("Ada"));
Go: a case|func TestAda(t *testing.T) {
Go: a check|	if got != want {
Go: a failure|		t.Fatalf("got %q, want %q", got, want)
Rust: a check|    assert_eq!(greet("Ada"), "Hello, Ada");
PHPUnit: a check|        $this->assertSame("Hello, Ada", greet("Ada"));
RSpec: a case|  it "greets Ada" do
RSpec: a check|    expect(greet("Ada")).to eq("Hello, Ada")
ROWS

cd "$WORK/repo" || exit 1
git init -q -b main . && git config user.email t@example.com && git config user.name t || exit 1
# rows <list> <text-of-each-file>: a file for each row, holding one line and,
# with `after`, the row's own line below it. The name of a row runs to its
# first bar.
rows() {
    local n=0 line
    while IFS= read -r line; do
        n=$((n + 1))
        { echo "first line"; [ "$2" != after ] || printf '%s\n' "${line#*|}"; } > "tests/$1.$n"
    done < "$WORK/$1"
}
rows closes before; rows passes before
git add -- tests && git commit -q -m before || exit 1
FROM=$(git rev-parse HEAD)
rows closes after; rows passes after
git add -- tests && git commit -q -m after || exit 1
N=$(($(wc -l < "$WORK/closes") + $(wc -l < "$WORK/passes")))
CHANGED=$(git diff --name-only "$FROM" HEAD | wc -l | tr -d ' ')
if [ "$CHANGED" = "$N" ]; then ok "fixture: each of the $N rows is one changed test"; else bad "fixture: each row is one changed test" "$CHANGED of $N"; fi

n=0
while IFS= read -r line; do
    n=$((n + 1))
    if why=$(late_switched_off "$FROM" "tests/closes.$n") && [[ $why == *"may skip a test"* ]]; then
        ok "closes: ${line%%|*}"
    else
        bad "closes: ${line%%|*}" "[$why] for: ${line#*|}"
    fi
done < "$WORK/closes"
n=0
while IFS= read -r line; do
    n=$((n + 1))
    if why=$(late_switched_off "$FROM" "tests/passes.$n") && [ -z "$why" ]; then
        ok "passes: ${line%%|*}"
    else
        bad "passes: ${line%%|*}" "[$why] for: ${line#*|}"
    fi
done < "$WORK/passes"

echo
echo "late-test-edit-forms: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
