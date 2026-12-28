//! `fault-report check <file>`, with the plugin's own files, an invented
//! repository and invented names around it. Nothing here reaches a server: the
//! stand-in for `gh` records every call, and there must be none.

mod fault_report_support;

use std::collections::BTreeSet;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};

use fault_report_support::{run, Said, Who, World};
use shirabe::fault_report::check::{
    list_entries, KeySource, BEFORE_MISBEHAVIOR, KEYS, SECRET_WORDS,
};
use shirabe::fault_report::names::Names;
use shirabe::fault_report::places::Places;

const OPENING: &str = include_str!("../../../scripts/fault-report/opening-line.txt");
const SESSION: &str = "5e55e55e-1111-4222-8333-444455556666";

fn plugin() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .canonicalize()
        .unwrap()
}

/// The text of a clean report. `extra` is a line under "What happened".
fn report(title: &str, extra: &str) -> String {
    format!(
        "{title}\n\n{}\n\n\
         ## Versions\n\nshirabe 1.2.3, koto 0.60.0, Linux\n\n\
         ## Where\n\n\
         - Skill: plan\n\
         - State: `analysis`\n\
         - Gate: `code_route`\n\
         - Script: skills/plan/scripts/create-issue.sh\n\
         - Hook: question-guard\n\
         - Reference file: skills/plan/references/plan-format.md\n\
         - Command: `shirabe roadmap populate`\n\n\
         ## What happened\n\nThe step printed no message and the run stopped.\n{extra}\n\n\
         ## What was expected\n\nThe step goes on, as skills/plan/SKILL.md says.\n\n\
         ## How to see it\n\n1. Make the folder /tmp/demo+notes.\n2. Run the step there.\n",
        OPENING.trim_end()
    )
}

/// The text of a clean comment with `extra` in it.
fn comment(extra: &str) -> String {
    format!(
        "{}\n\n## Versions\n\nshirabe 1.2.3, koto 0.60.0, macOS\n\n\
         ## What happened\n\nThe step stopped here too.\n{extra}\n",
        OPENING.trim_end()
    )
}

struct Checked {
    w: World,
}

impl Checked {
    /// A repository `orchard` of the owner `quillfeather`, whose names no list
    /// has, and a session with a record and a name of its own.
    fn new() -> Checked {
        let w = World::new();
        fs::remove_dir_all(w.at("repo")).unwrap();
        fs::create_dir_all(w.at("orchard/tools")).unwrap();
        w.write("bin/gh", "#!/bin/sh\necho \"$*\" >>\"$GH_CALLS\"\nexit 1\n");
        fs::set_permissions(w.at("bin/gh"), fs::Permissions::from_mode(0o755)).unwrap();
        fs::create_dir_all(w.at("koto-home/sessions")).unwrap();
        w.write(
            &format!("account/.claude/projects/p/{SESSION}.jsonl"),
            "{\"type\":\"custom-title\",\"customTitle\":\"velvet-harbor\"}\n",
        );
        let c = Checked { w };
        c.worked_in(&["orchard"]);
        c.git(&["init", "-q", "-b", "main"]);
        c.git(&["config", "user.name", "Pernilla Vossberg"]);
        c.git(&["config", "user.email", "pvoss@lumenforge.test"]);
        c.git(&["commit", "-q", "--allow-empty", "-m", "first"]);
        c.git(&[
            "remote",
            "add",
            "origin",
            "https://git.kestrelworks.test/quillfeather/tangerine.git",
        ]);
        c
    }

    fn git(&self, args: &[&str]) {
        let done = Command::new("git")
            .args(args)
            .current_dir(self.w.at("orchard"))
            .env("GIT_CONFIG_GLOBAL", "/dev/null")
            .env("GIT_CONFIG_SYSTEM", "/dev/null")
            .output()
            .unwrap();
        assert!(done.status.success(), "git {args:?}");
    }

    /// Let the session's record say that it worked in these folders too.
    fn worked_in(&self, folders: &[&str]) {
        let path = format!("account/.claude/projects/p/{SESSION}.jsonl");
        let mut record = fs::read_to_string(self.w.at(&path)).unwrap();
        for folder in folders {
            let cwd = self.w.at(folder);
            record.push_str(&format!(
                "{}\n",
                serde_json::json!({"type": "user", "cwd": cwd})
            ));
        }
        self.w.write(&path, &record);
    }

    fn command(&self, text: &str) -> Command {
        self.command_of(&plugin(), text)
    }

    /// The same with the plugin in `plugin`.
    fn command_of(&self, plugin: &Path, text: &str) -> Command {
        self.w.write("draft/text.md", text);
        let file = self.w.at("draft/text.md");
        let mut c = self
            .w
            .command(Who::Alone(SESSION), &["check", file.to_str().unwrap()]);
        // The last --plugin given would be the World's own.
        let args: Vec<_> = c.get_args().map(|a| a.to_owned()).collect();
        let envs: Vec<_> = c
            .get_envs()
            .filter_map(|(k, v)| Some((k.to_owned(), v?.to_owned())))
            .collect();
        c = Command::new(env!("CARGO_BIN_EXE_shirabe"));
        c.args(&args[..args.len() - 1])
            .arg(plugin)
            .env_clear()
            .envs(envs)
            .env("KOTO_TEST_ACCOUNT_HOME", self.w.at("account"))
            .env("KOTO_HOME", self.w.at("koto-home"))
            .env("GIT_CONFIG_SYSTEM", "/dev/null")
            .env("GH_CALLS", self.w.at("gh-calls"))
            .current_dir(self.w.at("orchard"));
        c
    }

    fn check(&self, text: &str) -> Said {
        let said = run(&mut self.command(text), "");
        assert!(!self.w.at("gh-calls").exists(), "gh was called");
        said
    }

    #[track_caller]
    fn accepts(&self, text: &str) {
        let said = self.check(text);
        assert_eq!(said.code, 0, "{}", said.all());
    }

    /// `text` is refused for `rule` in the line that holds `word`, and `word`
    /// isn't printed.
    #[track_caller]
    fn refuses(&self, text: &str, rule: &str, word: &str) {
        self.found(&self.check(text), text, rule, word);
    }

    #[track_caller]
    fn found(&self, said: &Said, text: &str, rule: &str, word: &str) {
        assert_eq!(said.code, 1, "{word}: {}", said.all());
        let of_word =
            |l: &str| l.contains(&format!("Then {word} came.")) || l.ends_with(&format!(" {word}"));
        let line = 1 + text
            .lines()
            .position(of_word)
            .or_else(|| text.lines().position(|l| l.contains(word)))
            .expect("the word is in the text");
        // The word is said for a name alone, counted as a person would.
        let first = word.split_whitespace().next().unwrap();
        let mut words = text.lines().nth(line - 1).unwrap().split_whitespace();
        let place = match rule {
            "names" => format!(
                ", word {}",
                1 + words.position(|w| w.contains(first)).unwrap()
            ),
            _ => String::new(),
        };
        assert!(
            said.out.contains(&format!("line {line}{place}: {rule}: ")),
            "{word} should be found by {rule} in line {line}: {}",
            said.all()
        );
        assert!(!said.all().contains(word), "{word} is printed");
    }

    /// Each of `samples` in a title of its own, and all of them, a line each,
    /// in a body and in a comment. Every one is refused in its line.
    #[track_caller]
    fn refuses_everywhere<S: AsRef<str>>(&self, samples: &[S], rule: &str) {
        let samples: Vec<&str> = samples.iter().map(AsRef::as_ref).collect();
        for sample in &samples {
            self.refuses(&report(&format!("A step stops {sample}"), ""), rule, sample);
        }
        let lines: Vec<String> = samples.iter().map(|s| format!("Then {s} came.")).collect();
        let lines = lines.join("\n\n");
        for text in [report("A step stops", &lines), comment(&lines)] {
            let said = self.check(&text);
            for sample in &samples {
                self.found(&said, &text, rule, sample);
            }
        }
    }
}

#[test]
fn a_clean_report_and_a_clean_comment_are_accepted() {
    let c = Checked::new();
    c.accepts(&report("The plan step stops without a message", ""));
    c.accepts(&comment(""));
    for allowed in [
        "See https://github.com/tsukumogami/shirabe/issues/123 for the first one.",
        "See https://github.com/tsukumogami/shirabe/issues/123#issuecomment-456789.",
        "See https://github.com/tsukumogami/shirabe/blob/v0.81.0/skills/plan/SKILL.md for it.",
        "See https://github.com/tsukumogami/shirabe/blob/v0.81.0/skills/plan/SKILL.md#L10-L12.",
        "It ran in acme/widgets for alice@example.com, see https://example.com.",
        "/shirabe:plan was started, and skills/plan/SKILL.md:12 says so.",
        "The branch main and the folder tools were there.",
    ] {
        c.accepts(&report("The plan step stops", allowed));
    }
}

#[test]
fn hidden_and_foreign_characters_are_refused() {
    let c = Checked::new();
    c.refuses_everywhere(
        &[
            "qx\u{200b}q",
            "qx\u{202e}q",
            "qx\u{7}q",
            "qx\tq",
            "qx\u{a0}q",
            "qx\u{430}q",
            "qx\u{ff41}q",
            "qx\u{1d5ba}q",
            "<!-- qxq -->",
            "qx&#8203;q",
            "qx&period;q",
        ],
        "characters",
    );
}

#[test]
fn the_six_fields_stand_in_their_order_with_their_names() {
    let c = Checked::new();
    let good = report("A step stops", "");
    let without_versions = good.replace("## Versions\n\nshirabe 1.2.3, koto 0.60.0, Linux\n\n", "");
    let swapped = good
        .replace("## What was expected", "## X")
        .replace("## How to see it", "## What was expected")
        .replace("## X", "## How to see it");
    let bad = [
        good.replace(OPENING.trim_end(), "A session found this."),
        good.replace(
            OPENING.trim_end(),
            &format!("{} Really.", OPENING.trim_end()),
        ),
        without_versions,
        swapped,
        good.split("## How to see it").next().unwrap().to_string(),
        good.replace("## What was expected", "## What was Expected"),
        good.replace("## What was expected", "### What was expected"),
        good.replace("## Where", "Some more.\n\n## Extra\n\nwords\n\n## Where"),
        good.replace("## Versions", "words\n\n## Versions"),
        good.replace("The step goes on, as skills/plan/SKILL.md says.", ""),
        good.replace("The step goes on", "Extra\n=====\nThe step goes on"),
        good.replace("The step goes on", "<h2>Extra</h2>\nThe step goes on"),
        good.replace("- Skill: plan", "- Skill: planning"),
        good.replace("`analysis`", "`analysis_of_nothing`"),
        good.replace("`code_route`", "`no_such_gate`"),
        good.replace("scripts/create-issue.sh", "scripts/create-nothing.sh"),
        good.replace("- Hook: question-guard", "- Hook: answer-guard"),
        good.replace("plan-format.md", "plan-forms.md"),
        good.replace("roadmap populate", "roadmap depopulate"),
        good.replace("- Skill: plan", "The skill for plans"),
        comment("").replace("## Versions\n\nshirabe 1.2.3, koto 0.60.0, macOS\n\n", ""),
        comment("\n## What was expected\n\nIt goes on."),
    ];
    for (i, text) in bad.iter().enumerate() {
        assert!(text != &good, "case {i} changes nothing");
        let said = c.check(text);
        assert_eq!(said.code, 1, "case {i}: {}", said.all());
        assert!(said.out.contains(": form: "), "case {i}: {}", said.all());
    }
    c.accepts(&good.replace("- Skill: plan\n", ""));
    c.accepts(&good.replace("populate`\n", "populate`\n\nThe cause may be in koto.\n"));
    c.accepts(&good.replace("no message and", "this:\n```\n# no heading\n```\nand"));
    // The command list is that of the help, whose hidden commands don't count.
    c.refuses(
        &good.replace("roadmap populate", "seat-names"),
        "form",
        "seat-names",
    );
}

#[test]
fn each_kind_of_shape_is_refused_in_a_title_a_body_and_a_comment() {
    let c = Checked::new();
    let long = "Zq8".repeat(14);
    let samples = [
        // Keys, tokens and passwords. Each is put together here, so that no
        // scan of this file takes one for real.
        format!("gh{}_{long}", "p"),
        format!("github_{}_{long}", "pat"),
        format!("gl{}-{long}", "pat"),
        format!("xo{}-{long}", "xb"),
        format!("AK{}ABCDEFGHIJKLMNOP", "IA"),
        format!("s{}-{long}", "k"),
        format!("s{}-ant-{long}", "k"),
        format!("s{}-proj-{long}", "k"),
        format!("-----BEGIN {} KEY-----", "PRIVATE"),
        "password: hunter-two".to_string(),
        "the token is qwe81rt".to_string(),
        "secret hunter2".to_string(),
        "hunter2 was the password".to_string(),
        "PIN 4711".to_string(),
        "DEMO_API_KEY=qwertz".to_string(),
        "signing_key=qwertz".to_string(),
        "encryption_key=qwertz".to_string(),
        "db_credential=qwertz".to_string(),
        "registry_auth=qwertz".to_string(),
        "pw=qwertz".to_string(),
        "zq8".repeat(12),
        format!("s{}_test_{long}", "k"),
        format!("h{}_{long}", "f"),
        // Addresses.
        "someone@corp.test".to_string(),
        "@somebody".to_string(),
        "@acme".to_string(),
        "@acme/widgets".to_string(),
        "192.168.7.20".to_string(),
        "fe80::1ff:fe23:4567".to_string(),
        "build7.corp.test".to_string(),
        "buildbox:8080".to_string(),
        "ledgerbox:80".to_string(),
        "ip-10-0-3-17".to_string(),
        "10-0-3-17".to_string(),
        // Paths and repositories.
        "/srv/ledger".to_string(),
        "~/ledger".to_string(),
        "./ledger/books".to_string(),
        "C:\\ledger".to_string(),
        "../ledger".to_string(),
        "someone/ledger".to_string(),
        "https://corp.test/x".to_string(),
        "https://github.com/someone/ledger".to_string(),
        "www.corp.test".to_string(),
        "ledger.xlsx".to_string(),
        // Numbers and times.
        "9b4bb59916cb".to_string(),
        "cca5eab".to_string(),
        "at 14:32".to_string(),
        "at 3 pm".to_string(),
        "at 14.30".to_string(),
        "20261224T063402Z".to_string(),
        "#4711".to_string(),
        "PR 4711".to_string(),
        "issue number 4711".to_string(),
        "run 18273645".to_string(),
        "run 123".to_string(),
        "build 812".to_string(),
        "job 812".to_string(),
        "pipeline 48213".to_string(),
        "issue (12)".to_string(),
        "the 482nd issue".to_string(),
        "MR !482".to_string(),
        "!482".to_string(),
        "bug 1234".to_string(),
        "LEDG-4711".to_string(),
        "deadbeef".to_string(),
        "+1 202 555 0172".to_string(),
        "4111-1111-1111-1111".to_string(),
    ];
    c.refuses_everywhere(&samples, "shapes");
}

#[test]
fn shapes_are_found_as_github_shows_them_too() {
    let c = Checked::new();
    c.refuses_everywhere(
        &[
            "some**one**@corp.test",
            "[here](https://corp.test/x)",
            "[text](/srv/ledger)",
            "`/srv/ledger`",
            "192.168\\.7.20",
            "<a href=\"https://corp.test\">",
            "someone\u{2215}ledger",
            "#<b>4711</b>",
        ],
        "shapes",
    );
    // A key broken over two lines.
    let half = "Zq8".repeat(5);
    let text = report("A step stops", &format!("gh{}_{half}\n{half}", "p"));
    c.refuses(&text, "shapes", &format!("p_{half}"));
}

#[test]
fn only_two_kinds_of_links_into_shirabe_are_allowed() {
    let c = Checked::new();
    let own = "https://github.com/tsukumogami/shirabe";
    c.refuses_everywhere(
        &[
            own.to_string(),
            format!("{own}/pull/12"),
            format!("{own}/issues"),
            format!("{own}/issues/12?q=x"),
            format!("{own}/issues/12/x"),
            format!("{own}/issues/12#ledger"),
            format!("{own}/blob/main/skills/plan/SKILL.md"),
            format!("{own}/blob/v0.81.0/skills/plan/LEDGER.md"),
            format!("{own}/blob/v0.81.0/skills/plan/SKILL.md?plain=1"),
            format!("{own}/tree/v0.81.0/skills"),
            format!("{own}.evil.test/issues/12"),
            "http://github.com/tsukumogami/shirabe/issues/12".to_string(),
            "https://someone@github.com/tsukumogami/shirabe/issues/12".to_string(),
            "https://github.com/tsukumogami/koto/issues/12".to_string(),
        ],
        "shapes",
    );
}

#[test]
fn an_entry_of_the_invented_list_counts_only_as_a_whole() {
    let c = Checked::new();
    c.accepts(&report(
        "A step stops",
        "It ran in /tmp/demo+notes and example.com.",
    ));
    c.refuses_everywhere(
        &[
            "acme.example.com",
            "example.com.corp",
            "example.com/ledger",
            "https://example.com?q=ledger",
            "/tmp/demo+notes2",
            "/tmp/demo-ledger",
            "x/tmp/demo",
            "bobby@example.com",
        ],
        "shapes",
    );
}

#[test]
fn a_key_on_the_invented_list_is_still_refused() {
    let c = Checked::new();
    let key = format!("gh{}_{}", "p", "Zq8".repeat(14));
    let copy = c.w.at("listed");
    for dir in ["skills", "koto-templates", "scripts/fault-report"] {
        fs::create_dir_all(copy.join(dir)).unwrap();
    }
    fs::create_dir_all(copy.join("skills/plan")).unwrap();
    fs::write(copy.join("skills/plan/SKILL.md"), "x\n").unwrap();
    let list = copy.join("scripts/fault-report/invented-names.txt");
    fs::write(list, format!("{key}\n")).unwrap();
    fs::copy(
        plugin().join("scripts/fault-report/exempt-words.txt"),
        copy.join("scripts/fault-report/exempt-words.txt"),
    )
    .unwrap();
    let said = run(&mut c.command_of(&copy, &comment(&key)), "");
    assert_eq!(said.code, 1, "{}", said.all());
    assert!(said.out.contains(": shapes: a key"), "{}", said.all());
}

#[test]
fn every_source_of_names_is_looked_at() {
    let c = Checked::new();
    c.git(&["branch", "marigold/saffron-lantern"]);
    for dir in [
        "src/thistledown",
        "node_modules/juniper-press",
        "node_modules/@fernhollow/x",
        ".venv/site-packages/moonquill",
        "cache/brindleford/hazelmere",
    ] {
        fs::create_dir_all(c.w.at(&format!("orchard/{dir}"))).unwrap();
    }
    // A folder a tool keeps for itself: what's directly in it counts.
    c.w.write("orchard/cache/CACHEDIR.TAG", "");
    c.accepts(&report("The step stops at hazelmere", ""));
    let user = String::from_utf8(Command::new("id").arg("-un").output().unwrap().stdout).unwrap();
    let host = String::from_utf8(Command::new("uname").arg("-n").output().unwrap().stdout).unwrap();
    c.refuses_everywhere(
        &[
            "orchard",
            "tangerine",
            "quillfeather",
            "kestrelworks",
            "thistledown",
            "juniper-press",
            "fernhollow",
            "moonquill",
            "brindleford",
            "marigold",
            "lantern",
            "saffron-lantern",
            "Pernilla",
            "vossberg",
            "pvoss",
            "lumenforge",
            "velvet-harbor",
            "5e55e55e",
        ],
        "names",
    );
    // The names in the environment.
    let text = report("A step stops juniperwick", "Then hollowfen came");
    let mut command = c.command(&text);
    let said = run(
        command
            .env("USER", "juniperwick")
            .env("HOSTNAME", "hollowfen"),
        "",
    );
    c.found(&said, &text, "names", "juniperwick");
    c.found(&said, &text, "names", "hollowfen");
    // Whoever runs the tests may have an ordinary word for a name.
    let exempt =
        fs::read_to_string(plugin().join("scripts/fault-report/exempt-words.txt")).unwrap();
    for name in [user.trim(), host.trim()] {
        let plain = |w: &str| w.to_lowercase().replace(['-', '_', '.'], "");
        if name.len() > 1 && !exempt.lines().any(|w| plain(w) == plain(name)) {
            let said = c.check(&report(
                &format!("A step stops {name}"),
                &format!("Then {name}"),
            ));
            assert_eq!(said.code, 1);
            for line in ["line 1, word 4: names: ", "line 22, word 2: names: "] {
                assert!(said.out.contains(line), "{}", said.all());
            }
        }
    }
}

#[test]
fn a_name_is_found_however_it_is_written_and_only_as_a_whole_word() {
    let c = Checked::new();
    for dir in [
        "billing",
        "acme-billing",
        "maintenance",
        "tools",
        "café-noir",
    ] {
        fs::create_dir_all(c.w.at(&format!("orchard/{dir}"))).unwrap();
    }
    c.refuses_everywhere(
        &[
            "billing-api",
            "BILLING",
            "AcmeBilling",
            "acme_billing",
            "Acme Billing",
            "acmebilling",
            "maintenance",
            "bil**l**ing",
            "b\\illing",
            "caf\u{e9}-noir",
            "cafe\u{301}-noir",
            "cafe-noir",
            "getBillingNow",
            "bill ing",
            "b i l l i n g",
            "b1ll1ng",
            "bi1ling",
            "biIling",
            "rnaintenance",
            "billing2",
            "2billing",
        ],
        "names",
    );
    // Over the end of a line.
    c.refuses(
        &report("A step stops", "Then acme-\nbilling stopped."),
        "names",
        "acme-",
    );
    // In a link's target, which isn't shown.
    c.refuses(
        &report("A step stops", "[the step](https://example.com/billing)"),
        "names",
        "example.com/billing",
    );
    c.accepts(&report(
        "A step stops",
        "The main tools were there, billings too.",
    ));
    // A name of two ordinary words, and two such words that make one of it.
    fs::create_dir_all(c.w.at("orchard/checkout-now")).unwrap();
    fs::create_dir_all(c.w.at("orchard/inform")).unwrap();
    let text = report("A step stops", "Then checkout now.");
    c.refuses(&text, "names", "checkout now");
    c.accepts(&report("A step stops", "It was in form."));
}

#[test]
fn the_word_in_which_a_name_starts_is_said_for_every_hit() {
    let c = Checked::new();
    let marks = "- a `/shirabe:plan` b, **quill**-feather or<br title=\"x y\">chard";
    let lines = [
        "The orchard stood by the tangerine and the orchard again.",
        "Then skills/plan/SKILL.md, orchard: a \u{2014} quill-feather and",
        "vossberg.",
        marks,
    ];
    let text = report("A step stops at orchard", &lines.join("\n"));
    let files = |c: &Checked| {
        let all = Command::new("find")
            .arg(c.w.at(""))
            .args(["-type", "f", "-exec", "cksum", "{}", "+"])
            .output();
        String::from_utf8(all.unwrap().stdout).unwrap()
    };
    let mut command = c.command(&text);
    let before = files(&c);
    let said = run(&mut command, "");
    let after = files(&c);
    let places: Vec<_> = said
        .out
        .lines()
        .map(|l| l.split_once(": names: the ").map_or(l, |(place, _)| place))
        .collect();
    let expected = [
        "line 1, word 5",
        "line 22, word 2",
        "line 22, word 6",
        "line 22, word 9",
        "line 23, word 3",
        "line 23, word 6",
        "line 24, word 1",
        "line 25, word 5",
        "line 25, word 6",
    ];
    assert_eq!(places, expected, "{}", said.all());
    // Neither the names nor the repository that has them, and nothing is kept.
    for private in [
        "orchard",
        "quill",
        "feather",
        "tangerine",
        "vossberg",
        "Vossberg",
    ] {
        assert!(!said.all().contains(private), "{private}");
    }
    assert_eq!(before, after);
}

#[test]
fn an_exempt_word_is_free_as_a_name_and_not_in_a_copied_line() {
    let c = Checked::new();
    for folder in ["secret", "batch-notices", "billing", "ledger"] {
        fs::create_dir_all(c.w.at("orchard").join(folder)).unwrap();
    }
    // In two parts, or it would stand in a file that shirabe publishes.
    let said = [
        "we watch the batch lifecycle",
        "and prune the secret notices",
    ]
    .join(" ");
    let text = report("A step stops", &format!("Then {said}"));
    c.accepts(&text);
    // A trade is no ordinary word.
    c.refuses(&report("A step stops billing", ""), "names", "billing");
    c.refuses(&report("A step stops the ledger", ""), "names", "ledger");
    let path = format!("account/.claude/projects/p/{SESSION}.jsonl");
    let mut record = fs::read_to_string(c.w.at(&path)).unwrap();
    let entry = serde_json::json!({
        "type": "user", "cwd": c.w.at("orchard"),
        "message": {"role": "user", "content": said},
    });
    record.push_str(&format!("{entry}\n"));
    c.w.write(&path, &record);
    c.refuses(&text, "copies", &said);
}

#[test]
fn an_invented_name_the_machine_has_too_is_refused() {
    let c = Checked::new();
    c.accepts(&report("A step stops", "It ran in acme/widgets."));
    fs::create_dir_all(c.w.at("orchard/widgets")).unwrap();
    let said = c.check(&report("A step stops", "It ran in acme/widgets."));
    assert_eq!(said.code, 1);
    assert!(said.out.contains("pick another one"), "{}", said.all());
}

#[test]
fn findings_come_by_rule_and_then_by_line() {
    let c = Checked::new();
    let private = ["harvest ledger", "wants seven baskets"].join(" ");
    c.w.write("orchard/a.txt", &private);
    let extra = format!("Then #4711 came &amp; went.\n{private}\nThen orchard and #4712.");
    let text =
        report("A step stops in orchard", &extra).replace("- Skill: plan", "- Skill: planning");
    let said = c.check(&text);
    let rules: Vec<&str> = said
        .out
        .lines()
        .map(|l| l.split(": ").nth(1).unwrap())
        .collect();
    assert_eq!(
        rules,
        [
            "characters",
            "form",
            "shapes",
            "shapes",
            "names",
            "names",
            "copies"
        ],
        "{}",
        said.all()
    );
    let line = |l: &str| -> usize {
        let l = l.strip_prefix("line ").unwrap();
        l.split([':', ',']).next().unwrap().parse().unwrap()
    };
    let lines: Vec<usize> = said.out.lines().map(line).collect();
    assert!(lines[2] < lines[3] && lines[4] < lines[5], "{lines:?}");

    // The lines are counted the same with the ends Windows writes.
    let ends = c.check(&text.replace('\n', "\r\n"));
    let of = |out: &str, rule: &str| -> Vec<String> {
        let all = out.lines().filter(|l| l.contains(rule));
        all.map(str::to_string).collect()
    };
    for rule in [": shapes: ", ": names: ", ": copies: "] {
        assert_eq!(of(&ends.out, rule), of(&said.out, rule), "{}", ends.all());
    }
}

#[test]
fn a_source_that_fails_is_no_pass() {
    let c = Checked::new();
    let clean = report("A step stops", "");
    fs::remove_dir_all(c.w.at("account/.claude/projects")).unwrap();
    let said = c.check(&clean);
    assert_eq!(said.code, 5, "{}", said.all());
    assert!(said.err.contains("the sessions"), "{}", said.all());

    // A branch git leaves out, a folder that's closed, a session's file that
    // is torn, a folder the session worked in that's gone.
    let c = Checked::new();
    c.w.write("orchard/.git/refs/heads/zephyrine", "torn\n");
    c.refuses(&report("A step stops zephyrine", ""), "names", "zephyrine");
    let c = Checked::new();
    let shut = c.w.at("orchard/tools");
    fs::set_permissions(&shut, fs::Permissions::from_mode(0o000)).unwrap();
    if fs::read_dir(&shut).is_err() {
        let said = c.check(&clean);
        assert_eq!(said.code, 5, "{}", said.all());
        assert!(said.err.contains("the folders"), "{}", said.all());
    }
    fs::set_permissions(&shut, fs::Permissions::from_mode(0o755)).unwrap();
    c.w.write("account/.claude/sessions/1.json", "{\"name\":\"velv");
    let said = c.check(&clean);
    assert_eq!(said.code, 5, "{}", said.all());
    assert!(said.err.contains("the sessions"), "{}", said.all());
    // A pipe nobody writes to, where a session's file or the record would be.
    let c = Checked::new();
    let projects = c.w.at("account/.claude/projects");
    let project = fs::read_dir(&projects).unwrap().next().unwrap().unwrap();
    let record = fs::read_dir(project.path()).unwrap();
    let record = record.map(|e| e.unwrap().path());
    let record = record.filter(|p| p.extension().is_some_and(|e| e == "jsonl"));
    let of_session = c.w.at("account/.claude/sessions/1.json");
    fs::create_dir_all(of_session.parent().unwrap()).unwrap();
    for file in record.chain([of_session]) {
        let kept = fs::read(&file).ok();
        let _ = fs::remove_file(&file);
        let made = Command::new("mkfifo").arg(&file).status();
        assert!(made.unwrap().success());
        let start = Instant::now();
        let said = c.check(&clean);
        assert_eq!(said.code, 5, "{}", said.all());
        assert!(said.err.contains("the sessions"), "{}", said.all());
        // At once, not when the time for the names is over.
        assert!(start.elapsed() < Duration::from_secs(19), "{file:?}");
        fs::remove_file(&file).unwrap();
        if let Some(kept) = kept {
            fs::write(&file, kept).unwrap();
        }
    }
    let c = Checked::new();
    c.worked_in(&["gone"]);
    let said = c.check(&clean);
    assert_eq!(said.code, 5, "{}", said.all());
    assert!(said.err.contains("a folder this session worked in"));

    // Halfway through, it still prints no word of the text.
    let c = Checked::new();
    c.w.write("orchard/.git/config", "[broken\n");
    let said = c.check(&report("A step stops", "Then orchard at /srv/ledger"));
    assert_eq!(said.code, 5, "{}", said.all());
    assert!(!said.all().contains("orchard") && !said.all().contains("ledger"));
}

#[test]
fn outside_a_repository_it_says_that_a_repositorys_names_are_left_out() {
    let c = Checked::new();
    let clean = report("A step stops", "");
    assert!(!c.check(&clean).err.contains("no repository"));
    let path = format!("account/.claude/projects/p/{SESSION}.jsonl");
    c.w.write(&path, "");
    c.worked_in(&["draft"]);
    let mut command = c.command(&clean);
    let said = run(command.current_dir(c.w.at("draft")), "");
    assert_eq!(said.code, 0, "{}", said.all());
    assert!(said.err.contains("no repository"), "{}", said.all());
}

#[test]
fn the_names_and_files_of_every_repository_the_session_worked_in_count() {
    let c = Checked::new();
    let private = ["seven baskets", "of ledgers"].join(" ");
    c.w.write("cinderpath/.git/HEAD", "ref: refs/heads/main\n");
    for dir in ["cinderpath/.git/objects", "cinderpath/.git/refs"] {
        fs::create_dir_all(c.w.at(dir)).unwrap();
    }
    c.w.write("cinderpath/src/a.txt", &private);
    let by_name = report("A step stops cinderpath", "");
    let by_line = report("A step stops", &format!("Then {private}"));
    for text in [&by_name, &by_line] {
        c.accepts(text);
    }
    c.worked_in(&["cinderpath/src"]);
    c.refuses(&by_name, "names", "cinderpath");
    c.refuses(&by_line, "copies", &private);
    // One whose settings can't be read in time.
    fs::remove_file(c.w.at("cinderpath/.git/config")).ok();
    let made = Command::new("mkfifo")
        .arg(c.w.at("cinderpath/.git/config"))
        .status();
    assert!(made.unwrap().success());
    let of = |folders: &[&str], seconds| {
        let places = Places {
            folders: folders.iter().map(|f| c.w.at(f)).collect(),
            ..Places::default()
        };
        Names::of_places(&places, Duration::from_secs(seconds)).missing
    };
    assert!(!of(&["orchard"], 60).contains(&"the repository"));
    assert!(of(&["orchard", "cinderpath"], 3).contains(&"the repository"));
    fs::remove_file(c.w.at("cinderpath/.git/config")).unwrap();
    // Also from a folder that's in none.
    let mut command = c.command(&by_name);
    let said = run(command.current_dir(c.w.at("draft")), "");
    c.found(&said, &by_name, "names", "cinderpath");
    assert!(!said.err.contains("no repository"), "{}", said.all());
}

#[test]
fn the_names_of_a_repository_a_call_reached_by_a_full_path_count() {
    let text = report("A step stops cinderpath", "");
    let made = |c: &Checked| {
        let done = Command::new("git")
            .args(["init", "-q", "cinderpath"])
            .current_dir(c.w.at(""))
            .status();
        assert!(done.unwrap().success());
        c.w.write("cinderpath/src/a b/a.txt", "x\n");
        c.w.at("cinderpath").display().to_string()
    };
    let calls = |c: &Checked, file: &str, input: serde_json::Value| {
        let path = format!("account/.claude/projects/p/{file}");
        let mut record = fs::read_to_string(c.w.at(&path)).unwrap_or_default();
        let call = serde_json::json!({"type": "tool_use", "id": "t", "name": "x", "input": input});
        let entry = serde_json::json!({
            "type": "assistant", "cwd": c.w.at("orchard"),
            "message": {"role": "assistant", "content": [call]},
        });
        record.push_str(&format!("{entry}\n"));
        c.w.write(&path, &record);
    };
    let own = format!("{SESSION}.jsonl");
    let helper = format!("{SESSION}/subagents/agent-a.jsonl");
    let shell = |command: String| serde_json::json!({ "command": command });
    type Input = fn(&str) -> serde_json::Value;
    let inputs: [Input; 5] = [
        |p| serde_json::json!({"file_path": format!("{p}/src/a b/a.txt")}),
        |p| serde_json::json!({"file_path": format!("{p}/src/gone/a.txt")}),
        |p| serde_json::json!({"notebook_path": format!("{p}/n.ipynb")}),
        // A path that goes on after a file.
        |p| serde_json::json!({"file_path": format!("{p}/src/a b/a.txt/x/y.txt")}),
        |p| serde_json::json!({"pattern": "x", "path": format!("{p}/src")}),
    ];
    for file in [&own, &helper] {
        for input in inputs {
            let c = Checked::new();
            let p = made(&c);
            c.accepts(&text);
            calls(&c, file, input(&p));
            c.refuses(&text, "names", "cinderpath");
        }
    }
    let c = Checked::new();
    let p = made(&c);
    let before = fs::read_to_string(c.w.at(&format!("account/.claude/projects/p/{own}"))).unwrap();
    for command in [
        format!("cd {p} && make"),
        format!("make; (cd -- '{p}/src/a b' && make)"),
        format!("cd {p}/src/a\\ b"),
        format!("cd \"{p}/src\"/../src"),
        format!("x=$(git -C {p} status)"),
        format!("git -c a.b=c --no-pager -C \"{p}\" log"),
        // The home here is a folder beside the repository.
        "cd ~/../cinderpath/src".to_string(),
    ] {
        c.w.write(&format!("account/.claude/projects/p/{own}"), &before);
        calls(&c, &own, shell(command.clone()));
        let said = c.check(&text);
        assert_eq!(said.code, 1, "{command}: {}", said.all());
        assert!(!said.err.contains("are gone"), "{command}: {}", said.all());
    }
    // Or the home itself is one.
    let of_home = Checked::new();
    of_home
        .w
        .write("account/.git/HEAD", "ref: refs/heads/cinderpath\n");
    for dir in ["account/.git/objects", "account/.git/refs/heads"] {
        fs::create_dir_all(of_home.w.at(dir)).unwrap();
    }
    of_home.accepts(&text);
    calls(&of_home, &own, shell("cd ~".to_string()));
    of_home.refuses(&text, "names", "cinderpath");
    // By a link that leads into it.
    std::os::unix::fs::symlink(format!("{p}/src"), c.w.at("saffron")).unwrap();
    c.w.write(&format!("account/.claude/projects/p/{own}"), &before);
    calls(
        &c,
        &own,
        shell(format!("cd {}", c.w.at("saffron").display())),
    );
    c.refuses(&text, "names", "cinderpath");
    c.w.write(&format!("account/.claude/projects/p/{own}"), &before);
    calls(&c, &own, shell(format!("cd {p}")));

    // Only its names: what was shown of its files is in the record.
    let private = ["seven baskets", "of ledgers"].join(" ");
    c.w.write("cinderpath/src/a.txt", &private);
    c.accepts(&report("A step stops", &format!("Then {private}")));

    // One that's gone is said by number, and isn't an error.
    c.w.write(&format!("account/.claude/projects/p/{own}"), &before);
    for name in ["marigold", "marigold", "thistledown"] {
        calls(&c, &own, shell(format!("cd {}", c.w.at(name).display())));
    }
    calls(
        &c,
        &own,
        shell("cd $HOME/x; cd ../y; cd \"$p\"".to_string()),
    );
    let said = c.check(&report("A step stops", ""));
    assert_eq!(said.code, 0, "{}", said.all());
    assert!(said.err.contains("are gone: 2;"), "{}", said.all());
    assert!(!said.all().contains("marigold"), "{}", said.all());

    // One that's there and can't be read is.
    calls(&c, &own, shell(format!("cd {p}")));
    let closed = c.w.at("cinderpath");
    fs::set_permissions(&closed, fs::Permissions::from_mode(0o000)).unwrap();
    if fs::read_dir(&closed).is_err() {
        let said = c.check(&report("A step stops", ""));
        assert_eq!(said.code, 5, "{}", said.all());
    }
    fs::set_permissions(&closed, fs::Permissions::from_mode(0o755)).unwrap();
}

#[test]
fn a_bare_repository_is_one() {
    let c = Checked::new();
    let done = Command::new("git")
        .args(["clone", "-q", "--bare", "orchard", "cinderpath.git"])
        .current_dir(c.w.at(""))
        .output()
        .unwrap();
    assert!(done.status.success());
    let text = report("A step stops cinderpath", "");
    let mut command = c.command(&text);
    let said = run(command.current_dir(c.w.at("cinderpath.git")), "");
    c.found(&said, &text, "names", "cinderpath");
    assert!(!said.err.contains("no repository"), "{}", said.all());
}

#[test]
fn a_folder_in_a_torn_line_of_the_record_counts() {
    let c = Checked::new();
    let made = Command::new("git")
        .args(["init", "-q", "cinderpath"])
        .current_dir(c.w.at(""))
        .status();
    assert!(made.unwrap().success());
    let path = format!("account/.claude/projects/p/{SESSION}.jsonl");
    let whole = fs::read_to_string(c.w.at(&path)).unwrap();
    let cwd = c.w.at("cinderpath");
    let torn = format!("{{\"type\":\"user\",\"cwd\":{:?},\"mess\n", cwd);
    c.w.write(&path, &format!("{torn}{whole}"));
    let text = report("A step stops cinderpath", "");
    c.found(&c.check(&text), &text, "names", "cinderpath");
    c.w.write(&path, &format!("{{\"cwd\":\"/x/cin\n{whole}"));
    assert_eq!(c.check(&report("A step stops", "")).code, 5);
}

#[test]
fn a_record_that_tells_of_no_folder_is_no_pass() {
    let c = Checked::new();
    let path = format!("account/.claude/projects/p/{SESSION}.jsonl");
    c.w.write(&path, "{\"type\": \"user\", \"folder\": \"/x\"}\n");
    let said = c.check(&report("A step stops", ""));
    assert_eq!(said.code, 5, "{}", said.all());
    assert!(said.err.contains("a folder this session worked in"));
}

#[test]
fn a_file_that_cannot_be_checked_is_no_pass() {
    let c = Checked::new();
    // A pipe nobody writes to doesn't hold the check.
    let mut pipe = c.command("x");
    fs::remove_file(c.w.at("draft/text.md")).unwrap();
    let made = Command::new("mkfifo").arg(c.w.at("draft/text.md")).status();
    assert!(made.unwrap().success());
    assert_eq!(run(&mut pipe, "").code, 2);
    fs::remove_file(c.w.at("draft/text.md")).unwrap();
    assert_eq!(c.check("").code, 2);
    let mut gone = c.command("x");
    fs::remove_file(c.w.at("draft/text.md")).unwrap();
    let said = run(&mut gone, "");
    assert_eq!(said.code, 2);
    assert!(!said.err.contains("draft"), "{}", said.err);
}

// ---------------------------------------------------------------------------
// The lists and the shapes as they are published

#[test]
fn both_lists_hold_one_literal_text_a_line() {
    for list in ["invented-names.txt", "exempt-words.txt"] {
        let text = fs::read_to_string(plugin().join("scripts/fault-report").join(list)).unwrap();
        assert_eq!(
            list_entries(&text).map(|_| ()),
            Ok(()),
            "{list}: the line named"
        );
    }
    for bad in [
        "",
        "a\n\nb",
        " a",
        "a ",
        "a  b",
        "a\tb",
        "a*",
        "a|b",
        "[ab]",
        "(a)",
        "a?",
        "a\\b",
        "^a",
        "a$",
        "# note",
        "...",
        "a\r",
        "\u{e9}t\u{e9}",
        "a\na",
    ] {
        assert!(list_entries(bad).is_err(), "{bad:?}");
    }
}

/// A shape as this program's `regex` writes it.
fn here(from: KeySource) -> BTreeSet<String> {
    KEYS.iter()
        .filter(|(f, _)| *f == from)
        .map(|(_, s)| s.to_string())
        .collect()
}

#[test]
fn the_shapes_of_keys_are_those_of_the_two_scripts() {
    // scripts/misbehavior.sh runs this file's `tok`.
    let jq = fs::read_to_string(plugin().join("scripts/lib/misbehavior.jq")).unwrap();
    let tok = jq
        .lines()
        .find_map(|l| l.trim().strip_prefix("def tok: test(\""))
        .and_then(|l| l.strip_suffix("\");"))
        .expect("the shapes in misbehavior.jq");
    let shapes = tok
        .strip_prefix(BEFORE_MISBEHAVIOR)
        .and_then(|s| s.strip_prefix('('))
        .and_then(|s| s.strip_suffix(')'))
        .expect("the group of shapes");
    let theirs: BTreeSet<String> = shapes.split('|').map(str::to_string).collect();
    assert_eq!(theirs, here(KeySource::Misbehavior));

    let sh = fs::read_to_string(plugin().join("scripts/handoff-brief.sh")).unwrap();
    let calls = sh
        .lines()
        .filter(|l| l.trim_start().starts_with("scan_hit '"));
    let theirs: BTreeSet<String> = calls
        .map(|l| l.split('\'').nth(3).expect("a shape").to_string())
        .collect();
    assert_eq!(theirs, here(KeySource::HandoffBrief));
    // Its rule on a run of settings.
    assert!(sh.contains(&format!("if (k ~ /{SECRET_WORDS}/)")));
}
