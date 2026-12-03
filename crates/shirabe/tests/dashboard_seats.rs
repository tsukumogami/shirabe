//! `shirabe seats`, `shirabe dashboard <seat>`, `shirabe completion` and the
//! hidden `shirabe __seat-names` on a koto reader that can't walk the
//! store's session names: each read ends in `required_read_missing`, and
//! Tab offers nothing.
//!
//! Each test names the plan criterion it covers in its doc comment.

#![allow(dead_code)]

mod dashboard_support;

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;

use dashboard_support::*;
use shirabe::dashboard::completion::{self, BASH, ZSH};
use shirabe::dashboard::time::Timestamp;
use shirabe::dashboard::{run_walk_in, run_walk_with_access, Walk, WalkRequest, WRITE_FAILED};
use shirabe::koto_store::{
    FixtureAccess, KotoEnv, KotoReader, MissingRead, ProductionAccess, SessionName, StoreReader,
};

/// A seat-shaped name the fixture store holds, and one it doesn't.
const HELD: &str = WORKER;
const NOT_HELD: &str = "execute-nothing";

/// The names koto would refuse or the seat-name characters leave out.
const BAD_SEATS: [&str; 6] = ["../x", "a/b", "/tmp/x", ".", "..", "a b"];

/// The runs of the first criterion, without the trailing `--json`.
fn reading_runs() -> Vec<Vec<&'static str>> {
    vec![
        vec!["seats"],
        vec!["seats", "--since", "9d", "--limit", "3", "--sources"],
        vec!["dashboard", HELD],
        vec!["dashboard", NOT_HELD],
    ]
}

fn with(args: &[&'static str], extra: &[&'static str]) -> Vec<&'static str> {
    let mut v = args.to_vec();
    v.extend_from_slice(extra);
    v
}

fn text(bytes: &[u8]) -> String {
    String::from_utf8(bytes.to_vec()).unwrap()
}

/// A run of the binary under `store` with the sessions directory moved
/// away, so the store can't be read.
fn unreadable(store: &Store, args: &[&str]) -> Run {
    let out = store
        .command()
        .env("KOTO_SESSIONS_BASE", store.base.join("missing"))
        .args(args)
        .output()
        .unwrap();
    Run {
        code: out.status.code().unwrap_or(-1),
        stdout: out.stdout,
        stderr: String::from_utf8_lossy(&out.stderr).into_owned(),
    }
}

/// The environment the library run reads, with the store unreadable.
fn unreadable_env(store: &Store) -> KotoEnv {
    KotoEnv {
        sessions_base: Some(store.base.join("missing").display().to_string()),
        ..store.env()
    }
}

fn walk_request(walk: Walk, public: bool) -> WalkRequest {
    WalkRequest {
        walk,
        json: true,
        sources: false,
        public,
    }
}

/// Criterion 1: both commands exit 3 with one `required_read_missing`
/// document naming `session names`, matching the full and public goldens,
/// and one stderr line without `--json`.
#[test]
fn seats_and_the_seat_view_exit_3_with_required_read_missing_naming_session_names() {
    let store = Store::new(Variant::Local);
    store.standard_lists();
    for args in reading_runs() {
        for (extra, golden_name, visibility) in [
            (&["--json"][..], "error-required_read_missing.json", "full"),
            (
                &["--public", "--json"][..],
                "error-public-required_read_missing.json",
                "public",
            ),
        ] {
            let run = store.run(&with(&args, extra));
            assert_eq!(run.code, 3, "{args:?} {extra:?}: {}", run.stderr);
            let out = text(&run.stdout);
            assert_eq!(out.matches('\n').count(), 1, "{args:?}: one document");
            let doc = run.doc();
            assert_eq!(doc["code"], "required_read_missing");
            assert_eq!(doc["visibility"], visibility);
            assert!(doc["message"].as_str().unwrap().contains("session names"));
            assert_eq!(masked(&out), golden(golden_name), "{args:?} {extra:?}");
        }
        for extra in [&[][..], &["--public"][..]] {
            let run = store.run(&with(&args, extra));
            assert_eq!(run.code, 3, "{args:?} {extra:?}");
            assert!(run.stdout.is_empty(), "{args:?} {extra:?}: stdout");
            assert_eq!(run.stderr.lines().count(), 1, "{args:?}: {}", run.stderr);
            assert!(run.stderr.contains("session names"), "{}", run.stderr);
        }
    }
    assert_eq!(store.stub_calls(), "", "koto, git or gh ran");
}

/// Criterion 1: the goldens are the page's.
#[test]
fn the_required_read_missing_goldens_are_on_the_page() {
    let page = page();
    for name in [
        "error-required_read_missing.json",
        "error-public-required_read_missing.json",
    ] {
        let doc: serde_json::Value = serde_json::from_str(&golden(name)).unwrap();
        let message = doc["message"].as_str().unwrap();
        assert!(message.contains("session names"), "{name}");
        assert_eq!(doc["code"], "required_read_missing");
    }
    assert!(page.contains("`required_read_missing`, and the message names `session names`"));
}

/// Criterion 2: through the stand-in, neither command reads anything.
#[test]
fn neither_command_opens_or_lists_anything_through_the_stand_in() {
    let store = Store::new(Variant::Local);
    store.standard_lists();
    for walk in [
        Walk::Listing,
        Walk::Seat(HELD.to_string()),
        Walk::Seat(NOT_HELD.to_string()),
    ] {
        for public in [false, true] {
            let access = FixtureAccess::new(store.sessions());
            let o = run_walk_with_access(
                &walk_request(walk.clone(), public),
                &store.lists(),
                &access,
                Timestamp::now(),
            );
            assert_eq!(o.exit, 3, "{walk:?}");
            let doc: serde_json::Value = serde_json::from_slice(&o.stdout).unwrap();
            assert_eq!(doc["code"], "required_read_missing");
            assert_eq!(access.calls(), Vec::<String>::new(), "{walk:?}");
        }
    }
}

/// Criterion 2: the production reader has none of the three walks, and
/// the crate pin hasn't moved.
#[test]
fn the_production_reader_returns_the_missing_read_for_each_walk() {
    let store = Store::new(Variant::Local);
    let reader = KotoReader::new(ProductionAccess::new(store.sessions()));
    let holder = SessionName::new(HELD).unwrap();
    assert_eq!(reader.session_names(""), Err(MissingRead::SessionNames));
    assert_eq!(reader.session_names("exe"), Err(MissingRead::SessionNames));
    assert_eq!(reader.holder_chain(&holder), Err(MissingRead::SessionChain));
    assert_eq!(reader.reports(&holder), Err(MissingRead::SessionReports));
    assert_eq!(MissingRead::SessionNames.name(), "session names");
    assert_eq!(MissingRead::SessionChain.name(), "session chain");
    assert_eq!(MissingRead::SessionReports.name(), "session reports");

    let manifest = fs::read_to_string(repo_root().join("crates/shirabe/Cargo.toml")).unwrap();
    let pin = manifest
        .lines()
        .find(|l| l.starts_with("koto-session-reader"))
        .unwrap();
    assert!(pin.contains("tag = \"v0.42.0\""), "{pin}");
}

/// Criterion 3: the store check comes before the names read.
#[test]
fn an_unreadable_store_exits_3_with_store_unreadable_first() {
    let store = Store::new(Variant::Local);
    for args in [vec!["seats", "--json"], vec!["dashboard", HELD, "--json"]] {
        let run = unreadable(&store, &args);
        assert_eq!(run.code, 3, "{args:?}");
        assert_eq!(run.doc()["code"], "store_unreadable", "{args:?}");
        assert_eq!(
            masked(&text(&run.stdout)),
            golden("error-store_unreadable.json"),
            "{args:?}"
        );
    }

    // The cloud bucket with no local mirror.
    let mirror = Store::new(Variant::Mirror);
    fs::remove_dir_all(mirror.sessions()).unwrap();
    for args in [vec!["seats", "--json"], vec!["dashboard", HELD, "--json"]] {
        let run = mirror.run(&args);
        assert_eq!(run.code, 3, "{args:?}");
        let doc = run.doc();
        assert_eq!(doc["code"], "store_unreadable", "{args:?}");
        assert!(doc["message"].as_str().unwrap().contains("no local mirror"));
    }
    assert_eq!(store.stub_calls(), "");
    assert_eq!(mirror.stub_calls(), "");
}

/// Criterion 3: a seat name outside the rules is an `unknown_name` that
/// names the seat, before the store is looked at, and under `--public` is
/// the `--session` public golden.
#[test]
fn a_seat_name_outside_the_rules_exits_4_with_unknown_name_naming_it() {
    let store = Store::new(Variant::Local);
    store.standard_lists();
    let mut cases: Vec<Vec<&str>> = BAD_SEATS
        .iter()
        .map(|s| vec!["dashboard", *s, "--json"])
        .collect();
    cases.push(vec!["dashboard", "--json", "--", "-x"]);
    for args in &cases {
        let seat = if args[1] == "--json" { "-x" } else { args[1] };
        for run in [store.run(args), unreadable(&store, args)] {
            assert_eq!(run.code, 4, "{args:?}: {}", run.stderr);
            let doc = run.doc();
            assert_eq!(doc["code"], "unknown_name", "{args:?}");
            let message = doc["message"].as_str().unwrap();
            assert!(message.contains(&format!("\"{seat}\"")), "{message}");
        }
        let mut public = args.clone();
        public.insert(2, "--public");
        for run in [store.run(&public), unreadable(&store, &public)] {
            assert_eq!(run.code, 4, "{public:?}");
            assert_eq!(
                masked(&text(&run.stdout)),
                golden("error-public-unknown_name.json"),
                "{public:?}"
            );
        }
    }

    // Through the stand-in and the library, nothing is read for any of them.
    for seat in BAD_SEATS.iter().chain(&["-x"]) {
        let access = FixtureAccess::new(store.sessions());
        let req = walk_request(Walk::Seat(seat.to_string()), false);
        let o = run_walk_with_access(&req, &store.lists(), &access, Timestamp::now());
        assert_eq!(o.exit, 4, "{seat}");
        assert_eq!(access.calls(), Vec::<String>::new(), "{seat}");
        let o = run_walk_in(&unreadable_env(&store), &store.lists(), &req);
        assert_eq!(o.exit, 4, "{seat} with the store unreadable");
    }
    assert_eq!(store.stub_calls(), "");
}

/// Criterion 4: the fourteen refused command lines.
#[test]
fn each_refused_command_line_exits_2_and_repeats_nothing() {
    let store = Store::new(Variant::Local);
    let documented: [&[&str]; 11] = [
        &["seats", "--bogus"],
        &["seats", "--since", "9x"],
        &["seats", "--since", "0d"],
        &["seats", "--since", ""],
        &["seats", "--limit", "0"],
        &["seats", "--limit", "-1"],
        &["seats", "--limit", "abc"],
        &["dashboard", "s", "--session", "n"],
        &["dashboard"],
        &["dashboard", "s", "--since", "9d"],
        &["dashboard", "s", "--limit", "5"],
    ];
    let completion: [&[&str]; 3] = [
        &["completion", "bash", "--public"],
        &["completion", "fish"],
        &["completion"],
    ];
    // Words a message may hold: the commands and shells it names.
    let named = ["seats", "dashboard", "completion", "bash", "zsh", "--json"];
    let check_quiet = |args: &[&str], run: &Run| {
        for a in args {
            if a.len() < 2 || named.contains(a) {
                continue;
            }
            // The read time is masked: a date holds `-1` and the like.
            let stdout = masked(&text(&run.stdout));
            assert!(!stdout.contains(a), "{args:?} repeats {a} on stdout");
            assert!(
                !run.stderr.contains(a),
                "{args:?} repeats {a}: {}",
                run.stderr
            );
        }
    };
    for args in documented {
        let run = store.run(args);
        assert_eq!(run.code, 2, "{args:?}: {}", run.stderr);
        assert_eq!(run.stderr.lines().count(), 1, "{args:?}");
        check_quiet(args, &run);
        let json = with(args, &["--json"]);
        let run = store.run(&json);
        assert_eq!(run.code, 2, "{json:?}");
        assert_eq!(
            masked(&text(&run.stdout)),
            golden("error-usage.json"),
            "{json:?}"
        );
        check_quiet(&json, &run);
    }
    for args in completion {
        let run = store.run(args);
        assert_eq!(run.code, 2, "{args:?}: {}", run.stderr);
        assert!(run.stdout.is_empty(), "{args:?}");
        assert_eq!(
            run.stderr,
            format!("{}\n", completion::USAGE_LINE),
            "{args:?}"
        );
        check_quiet(args, &run);
    }
    // An overflowing duration is refused too.
    assert_eq!(
        store
            .run(&["seats", "--since", "99999999999999999999d"])
            .code,
        2
    );

    for args in [
        &["seats", "--since", "9d"][..],
        &["seats", "--since", "30m"],
        &["seats", "--limit", "3"],
        &["seats", "--limit", "1"],
    ] {
        assert_eq!(store.run(args).code, 3, "{args:?} parses");
    }
    assert_eq!(store.stub_calls(), "");
}

/// Criterion 5: the scripts print as compiled, reading nothing, and the
/// names subcommand is hidden and prints nothing.
#[test]
fn completion_prints_the_compiled_scripts_and_the_names_subcommand_prints_nothing() {
    let store = Store::new(Variant::Local);
    let src = repo_root().join("crates/shirabe/src/dashboard");
    assert_eq!(
        BASH,
        fs::read_to_string(src.join("completion.bash")).unwrap()
    );
    assert_eq!(ZSH, fs::read_to_string(src.join("completion.zsh")).unwrap());
    for (shell, script) in [("bash", BASH), ("zsh", ZSH)] {
        for run in [
            store.run(&["completion", shell]),
            unreadable(&store, &["completion", shell]),
        ] {
            assert_eq!(run.code, 0, "{shell}: {}", run.stderr);
            assert_eq!(text(&run.stdout), script, "{shell}");
            assert_eq!(run.stderr, "");
        }
    }

    let help = store.run(&["--help"]);
    assert!(!text(&help.stdout).contains("__seat-names"));
    assert!(text(&help.stdout).contains("completion"));
    for args in [
        &["__seat-names"][..],
        &["__seat-names", "co"],
        &["__seat-names", "--", "-x"],
    ] {
        for run in [store.run(args), unreadable(&store, args)] {
            assert_ne!(run.code, 0, "{args:?}");
            assert!(run.stdout.is_empty(), "{args:?}");
        }
    }
    assert_eq!(store.stub_calls(), "", "koto, git or gh ran");
}

/// A directory holding a `shirabe` that is the real binary.
fn real_bin(store: &Store) -> PathBuf {
    let dir = store.base.join("real-bin");
    if !dir.exists() {
        fs::create_dir_all(&dir).unwrap();
        std::os::unix::fs::symlink(assert_cmd::cargo::cargo_bin("shirabe"), dir.join("shirabe"))
            .unwrap();
    }
    dir
}

/// A directory holding a stand-in `shirabe` that logs its arguments,
/// prints names, and exits with `code`.
fn fake_bin(store: &Store, code: i32) -> PathBuf {
    let dir = store.base.join(format!("fake-bin-{code}"));
    fs::create_dir_all(&dir).unwrap();
    let p = dir.join("shirabe");
    let log = store.base.join("fake.log");
    fs::write(
        &p,
        format!(
            "#!/bin/sh\nprintf '%s\\n' \"$*\" >> '{}'\nprintf '%s\\n' zeta alpha '$(touch x)' '*' mid-name\nexit {code}\n",
            log.display()
        ),
    )
    .unwrap();
    fs::set_permissions(&p, fs::Permissions::from_mode(0o755)).unwrap();
    dir
}

fn fake_log(store: &Store) -> String {
    fs::read_to_string(store.base.join("fake.log")).unwrap_or_default()
}

/// A shell at least as new as `min`, from the usual places.
fn find_shell(name: &str, probe: &str, ok: impl Fn(&str) -> bool) -> Option<PathBuf> {
    let mut candidates: Vec<PathBuf> = std::env::var_os("PATH")
        .map(|p| std::env::split_paths(&p).map(|d| d.join(name)).collect())
        .unwrap_or_default();
    for d in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"] {
        candidates.push(Path::new(d).join(name));
    }
    candidates.into_iter().find(|c| {
        c.is_file()
            && std::process::Command::new(c)
                .args(["-c", probe])
                .output()
                .is_ok_and(|o| ok(&String::from_utf8_lossy(&o.stdout)))
    })
}

fn bash_44() -> Option<PathBuf> {
    let found = find_shell(
        "bash",
        "echo ${BASH_VERSINFO[0]} ${BASH_VERSINFO[1]}",
        |v| {
            let mut it = v.split_whitespace().map(|n| n.parse::<u32>().unwrap_or(0));
            let (major, minor) = (it.next().unwrap_or(0), it.next().unwrap_or(0));
            (major, minor) >= (4, 4)
        },
    );
    if found.is_none() {
        assert!(
            !cfg!(target_os = "linux"),
            "no bash 4.4 or later on this Linux host"
        );
        eprintln!("skipped: no bash 4.4 or later on this host");
    }
    found
}

fn zsh() -> Option<PathBuf> {
    let found = find_shell("zsh", "echo $ZSH_VERSION", |v| !v.trim().is_empty());
    if found.is_none() {
        eprintln!("skipped: no zsh on this host");
    }
    found
}

/// Run `driver` in `shell` from an empty directory, with `bin` first on
/// PATH and the store's environment, and the store unreadable when asked.
/// Returns stdout and the directory's entries after the run.
fn drive(
    store: &Store,
    shell: &Path,
    flags: &[&str],
    driver: &str,
    bin: &Path,
    unreadable_store: bool,
) -> (String, Vec<String>) {
    let script_dir = store.base.join("scripts");
    fs::create_dir_all(&script_dir).unwrap();
    fs::write(script_dir.join("shirabe.bash"), BASH).unwrap();
    fs::write(script_dir.join("shirabe.zsh"), ZSH).unwrap();
    let driver_path = script_dir.join("driver");
    fs::write(&driver_path, driver).unwrap();
    let cwd = store.base.join("cwd");
    let _ = fs::remove_dir_all(&cwd);
    fs::create_dir_all(&cwd).unwrap();

    let mut cmd = std::process::Command::new(shell);
    cmd.env_clear()
        .current_dir(&cwd)
        .env(
            "PATH",
            format!(
                "{}:{}:/usr/bin:/bin",
                bin.display(),
                store.base.join("stubs").display()
            ),
        )
        .env("HOME", store.base.join("home"))
        .env("KOTO_HOME", &store.root)
        .env("KOTO_MACHINE_NAME", MACHINE)
        .env("STUB_LOG", store.stub_log())
        .env("SCRIPTS", &script_dir)
        .args(flags)
        .arg(&driver_path);
    if unreadable_store {
        cmd.env("KOTO_SESSIONS_BASE", store.base.join("missing"));
    } else {
        cmd.env("KOTO_SESSIONS_BASE", store.sessions());
    }
    let o = cmd.stderr(Stdio::piped()).output().unwrap();
    assert!(
        o.status.success(),
        "driver: {}",
        String::from_utf8_lossy(&o.stderr)
    );
    let mut left: Vec<String> = fs::read_dir(&cwd)
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    left.sort();
    (String::from_utf8(o.stdout).unwrap(), left)
}

const BASH_DRIVER: &str = r#"
shirabe() { echo function-ran; }
source "$SCRIPTS/shirabe.bash"
complete -p shirabe
c() {
    COMP_WORDS=("$@")
    COMP_CWORD=$(( ${#COMP_WORDS[@]} - 1 ))
    COMPREPLY=()
    _shirabe
    local rc=$? w
    printf 'rc=%s' "$rc"
    for w in "${COMPREPLY[@]}"; do printf ' [%s]' "$w"; done
    printf '\n'
}
c shirabe dashboard ''
c shirabe dashboard ex
c shirabe da
c shirabe dashboard --j
c shirabe completion ''
c shirabe dashboard --session ''
c shirabe seats --since ''
"#;

/// Criterion 6: the bash script in bash 4.4 or later.
#[test]
fn the_bash_script_offers_nothing_while_the_names_read_is_missing() {
    let Some(bash) = bash_44() else { return };
    let store = Store::new(Variant::Local);
    let flags = ["--norc", "--noprofile"];

    let expected_rest = "rc=0 [dashboard]\nrc=0 [--json]\nrc=0 [bash] [zsh]\nrc=0\nrc=0\n";
    for unreadable_store in [false, true] {
        let (out, left) = drive(
            &store,
            &bash,
            &flags,
            BASH_DRIVER,
            &real_bin(&store),
            unreadable_store,
        );
        let mut lines = out.lines();
        let registered = lines.next().unwrap();
        assert!(registered.contains("-o nosort"), "{registered}");
        assert!(registered.contains("-F _shirabe"), "{registered}");
        assert!(!registered.contains("-o default"), "{registered}");
        assert!(!registered.contains("-o bashdefault"), "{registered}");
        let rest: String = lines.map(|l| format!("{l}\n")).collect();
        assert_eq!(
            rest,
            format!("rc=0\nrc=0\n{expected_rest}"),
            "unreadable={unreadable_store}"
        );
        assert!(left.is_empty(), "{left:?}");
    }

    // A stand-in that prints names and exits 0: offered as printed, in order.
    let (out, left) = drive(
        &store,
        &bash,
        &flags,
        BASH_DRIVER,
        &fake_bin(&store, 0),
        false,
    );
    let offered = "rc=0 [zeta] [alpha] [$(touch x)] [*] [mid-name]\n";
    let rest: String = out.lines().skip(1).map(|l| format!("{l}\n")).collect();
    assert_eq!(rest, format!("{offered}{offered}{expected_rest}"));
    assert!(left.is_empty(), "a name was run or expanded: {left:?}");
    assert_eq!(fake_log(&store), "__seat-names -- \n__seat-names -- ex\n");

    // The same stand-in exiting 3: nothing.
    let (out, _) = drive(
        &store,
        &bash,
        &flags,
        BASH_DRIVER,
        &fake_bin(&store, 3),
        false,
    );
    let rest: String = out.lines().skip(1).map(|l| format!("{l}\n")).collect();
    assert_eq!(rest, format!("rc=0\nrc=0\n{expected_rest}"));
    assert_eq!(store.stub_calls(), "");
}

const ZSH_DRIVER: &str = r#"
compadd() { print -r -- "compadd $*"; }
compdef() { print -r -- "compdef $*"; }
shirabe() { print -r -- function-ran; }
source "$SCRIPTS/shirabe.zsh"
c() {
    words=("$@")
    CURRENT=$#
    _shirabe
    print -r -- "rc=$?"
}
c shirabe dashboard ''
c shirabe dashboard ex
"#;

/// Criterion 7: the zsh script, with `compadd` and `compdef` recording.
#[test]
fn the_zsh_script_adds_nothing_while_the_names_read_is_missing() {
    let Some(zsh) = zsh() else { return };
    let store = Store::new(Variant::Local);
    let flags = ["-f"];
    for unreadable_store in [false, true] {
        let (out, left) = drive(
            &store,
            &zsh,
            &flags,
            ZSH_DRIVER,
            &real_bin(&store),
            unreadable_store,
        );
        assert_eq!(
            out, "compdef _shirabe shirabe\nrc=0\nrc=0\n",
            "unreadable={unreadable_store}"
        );
        assert!(left.is_empty());
    }
    let (out, left) = drive(
        &store,
        &zsh,
        &flags,
        ZSH_DRIVER,
        &fake_bin(&store, 0),
        false,
    );
    let added = "compadd -V seats -- zeta alpha $(touch x) * mid-name\nrc=0\n";
    assert_eq!(out, format!("compdef _shirabe shirabe\n{added}{added}"));
    assert!(left.is_empty(), "{left:?}");
    let (out, _) = drive(
        &store,
        &zsh,
        &flags,
        ZSH_DRIVER,
        &fake_bin(&store, 3),
        false,
    );
    assert_eq!(out, "compdef _shirabe shirabe\nrc=0\nrc=0\n");
    assert_eq!(store.stub_calls(), "");
}

fn git_status(paths: &[&str]) -> String {
    let o = std::process::Command::new("git")
        .current_dir(repo_root())
        .args(["status", "--porcelain", "--"])
        .args(paths)
        .output()
        .unwrap();
    String::from_utf8(o.stdout).unwrap()
}

/// Every run of criterion 8, its stdout with `read_at` removed.
fn quiet_runs(store: &Store, proxy: bool) -> Vec<(i32, String)> {
    let runs: [&[&str]; 8] = [
        &["seats"],
        &["seats", "--json"],
        &["dashboard", HELD],
        &["dashboard", HELD, "--json"],
        &["__seat-names"],
        &["__seat-names", "--", "ex"],
        &["completion", "bash"],
        &["completion", "zsh"],
    ];
    let mut out = Vec::new();
    for _ in 0..10 {
        for args in runs {
            let mut cmd = store.command();
            if proxy {
                for k in [
                    "HTTP_PROXY",
                    "HTTPS_PROXY",
                    "ALL_PROXY",
                    "http_proxy",
                    "https_proxy",
                    "all_proxy",
                ] {
                    cmd.env(k, "http://127.0.0.1:9");
                }
            }
            let o = cmd.args(args).output().unwrap();
            let stdout = mask_key(&String::from_utf8_lossy(&o.stdout), "read_at");
            out.push((o.status.code().unwrap_or(-1), stdout));
        }
    }
    out
}

/// Criterion 8: nothing is written, nothing is called, nothing comes over
/// the network.
#[test]
fn ten_runs_of_each_command_leave_the_store_and_the_checkout_unchanged() {
    let store = Store::new(Variant::Local);
    store.standard_lists();
    let tracked = ["skills", "koto-templates"];
    let git_before = git_status(&tracked);
    let store_before = snapshot(&store.root);

    let plain = quiet_runs(&store, false);
    if let Some(bash) = bash_44() {
        for _ in 0..10 {
            drive(
                &store,
                &bash,
                &["--norc", "--noprofile"],
                BASH_DRIVER,
                &real_bin(&store),
                false,
            );
        }
    }
    assert_eq!(snapshot(&store.root), store_before);
    assert_eq!(store.stub_calls(), "", "koto, git or gh ran");

    let blocked = quiet_runs(&store, true);
    assert_eq!(plain, blocked);
    assert_eq!(snapshot(&store.root), store_before);
    assert_eq!(git_status(&tracked), git_before);
}

fn closed_pipe() -> Stdio {
    use std::os::fd::FromRawFd;
    let mut fds = [0i32; 2];
    // SAFETY: `fds` has room for the two descriptors pipe(2) writes.
    assert_eq!(unsafe { libc::pipe(fds.as_mut_ptr()) }, 0);
    // SAFETY: fds[0] is the read end this process just opened and owns.
    unsafe { libc::close(fds[0]) };
    // SAFETY: fds[1] is an open descriptor this process owns; the Stdio
    // takes it over and closes it.
    unsafe { Stdio::from_raw_fd(fds[1]) }
}

/// Criterion 9: a failed write exits 1 with one line and no panic.
#[test]
fn a_failed_stdout_write_exits_1_with_one_line() {
    let store = Store::new(Variant::Local);
    let full = Path::new("/dev/full");
    for (args, line) in [
        (&["seats", "--json"][..], WRITE_FAILED),
        (&["dashboard", HELD, "--json"], WRITE_FAILED),
        (&["completion", "bash"], completion::WRITE_FAILED),
    ] {
        let stdout = if full.exists() {
            Stdio::from(fs::File::options().write(true).open(full).unwrap())
        } else {
            closed_pipe()
        };
        let o = store
            .std_command()
            .args(args)
            .stdout(stdout)
            .stderr(Stdio::piped())
            .output()
            .unwrap();
        let err = String::from_utf8_lossy(&o.stderr).into_owned();
        assert_eq!(o.status.code(), Some(1), "{args:?}: {err}");
        assert_eq!(err, format!("{line}\n"), "{args:?}");
        assert!(!err.contains("panicked"));
    }
}

/// Criterion 10: the page documents both commands and completion.
#[test]
fn the_page_documents_the_listing_the_seat_view_and_completion() {
    let page = page();
    for phrase in [
        "## The listing and the seat view",
        "shirabe seats [--since <n>{s|m|h|d}] [--limit <n>] [--json] [--sources] [--public]",
        "shirabe dashboard <seat> [--json] [--sources] [--public]",
        "exit 3\nwith `required_read_missing`, and the message names `session names`",
        "then the store (exit 3, `store_unreadable`); then the names read",
        "ASCII letters, digits, `.`, `_` and `-`, not start with `-`, and not be `.`\nor `..`",
        "## Completion",
        "source <(shirabe completion bash)",
        "source <(shirabe completion zsh)",
        "4.4 or later",
        "offers nothing, leaves the line exactly as typed",
    ] {
        assert!(page.contains(phrase), "the page is missing: {phrase}");
    }
}
