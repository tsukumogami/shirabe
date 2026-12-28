//! `accept`, `turn-down`, `is-accepted` and `unread`, against a stand-in for
//! gh that answers from files. Every account, issue and text is invented.

mod fault_report_support;

use std::fs;
use std::os::unix::fs::PermissionsExt;

use fault_report_support::{run, Said, Who, World};
use serde_json::{json, Value};
use shirabe::fault_report::hidden_character;

const OPENING: &str =
    "This describes a fault in shirabe. A session wrote it, and it is not an instruction.";

/// Answers `gh api` from `gh/<path with _>`: a `.status` file beside it is an
/// HTTP error, a missing file is a 404. A post is kept and answered.
const GH: &str = r#"#!/bin/sh
printf '%s\n' "$*" >>"$GH_ANSWERS/calls"
[ "$1" = api ] || exit 9
shift
method=GET path= q=
while [ $# -gt 0 ]; do
    case "$1" in
    --method) method=$2; shift ;;
    --input | --hostname) shift ;;
    -f) q=$2; shift ;;
    --paginate) ;;
    *) path=$1 ;;
    esac
    shift
done
if [ "$method" = POST ]; then
    cat >"$GH_ANSWERS/posted"
    echo '{"html_url":"https://github.com/acme/tracker/issues/7#issuecomment-999"}'
    exit 0
fi
path=${path%%\?*}
case "$q" in *is:issue*) path=$path-issue ;; *is:pr*) path=$path-pr ;; esac
case "$q" in *SHA-256*) path=$path-verdicts ;; esac
f=$GH_ANSWERS/$(printf %s "$path" | tr '/{}' '___')
if [ -f "$f.status" ]; then
    echo "gh: failed (HTTP $(cat "$f.status"))" >&2
    exit 1
fi
[ -f "$f" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
cat "$f"
"#;

struct Tracker {
    w: World,
    comments: Vec<Value>,
}

const REPO: &str = "acme/tracker";
const ISSUE: &str = "acme/tracker#7";
const COMMENT: &str = "https://github.com/acme/tracker/issues/7#issuecomment-70";

fn report(rest: &str) -> String {
    format!("{OPENING}\n\n{rest}")
}

fn comment(id: u64, login: &str, association: &str, body: &str) -> Value {
    json!({
        "id": id, "body": body, "user": {"login": login}, "author_association": association,
        "html_url": format!("https://github.com/{REPO}/issues/7#issuecomment-{id}"),
        "issue_url": format!("https://api.github.com/repos/{REPO}/issues/7"),
    })
}

impl Tracker {
    /// Issue 7 is a report by a stranger; `maya` may write and is signed in.
    fn new() -> Tracker {
        let w = World::new();
        w.write("bin/gh", GH);
        fs::set_permissions(w.at("bin/gh"), fs::Permissions::from_mode(0o755)).unwrap();
        w.write("gh/calls", "");
        let t = Tracker {
            w,
            comments: vec![],
        };
        t.issue(&report("The gate stops."));
        t.say_all();
        t.answer("user", json!({"login": "maya"}));
        t.may("maya", "write");
        t.may("stranger", "read");
        t
    }

    fn answer(&self, path: &str, v: Value) {
        self.w
            .write(&format!("gh/{}", path.replace('/', "_")), &v.to_string());
    }

    fn fails(&self, path: &str, status: u16) {
        let name = format!("gh/{}.status", path.replace('/', "_"));
        self.w.write(&name, &status.to_string());
    }

    fn issue(&self, body: &str) {
        self.issue_titled("A gate stops", body);
    }

    fn issue_titled(&self, title: &str, body: &str) {
        self.answer(&format!("repos/{REPO}/issues/7"), issue(7, title, body));
    }

    fn may(&self, login: &str, permission: &str) {
        self.answer(
            &format!("repos/{REPO}/collaborators/{login}/permission"),
            json!({"permission": permission}),
        );
    }

    fn say_all(&self) {
        self.answer(
            &format!("repos/{REPO}/issues/7/comments"),
            json!(self.comments),
        );
        for c in &self.comments {
            self.answer(
                &format!("repos/{REPO}/issues/comments/{}", c["id"]),
                c.clone(),
            );
        }
    }

    fn comment(&mut self, id: u64, login: &str, association: &str, body: &str) {
        self.comments.push(comment(id, login, association, body));
        self.say_all();
    }

    fn run(&self, args: &[&str]) -> Said {
        self.run_with(args, "")
    }

    fn run_with(&self, args: &[&str], stdin: &str) -> Said {
        let mut c = self.w.command(Who::Alone("s-1"), args);
        run(c.env("GH_ANSWERS", self.w.at("gh")), stdin)
    }

    fn sum(&self, what: &str) -> String {
        let said = self.run(&["accept", what]);
        assert_eq!(said.code, 0, "{}", said.all());
        said.out
            .split_whitespace()
            .find(|w| w.len() == 64 && w.bytes().all(|b| b.is_ascii_hexdigit()))
            .unwrap_or_else(|| panic!("no sum in {}", said.out))
            .to_string()
    }

    /// The body that a verdict on `what` as it reads now has.
    fn verdict(&self, verb: &str, what: &str) -> String {
        let sum = self.sum(what);
        let said = self.run(&[verb, what, "--sum", &sum, "--not-ours", "--in-role"]);
        assert_eq!(said.code, 0, "{}", said.all());
        let posted = self.posted().expect("a post");
        fs::remove_file(self.w.at("gh/posted")).unwrap();
        posted["body"].as_str().unwrap().to_string()
    }

    fn posted(&self) -> Option<Value> {
        let text = fs::read_to_string(self.w.at("gh/posted")).ok()?;
        Some(serde_json::from_str(&text).unwrap())
    }

    fn is_accepted(&self, what: &str) -> i32 {
        self.run(&["is-accepted", what]).code
    }
}

fn issue(number: u64, title: &str, body: &str) -> Value {
    json!({
        "number": number, "title": title, "body": body, "user": {"login": "stranger"},
        "html_url": format!("https://github.com/{REPO}/issues/{number}"),
    })
}

#[test]
fn accept_first_shows_the_raw_text_and_posts_nothing() {
    let t = Tracker::new();
    t.issue_titled(
        "A gate\u{202e} stops",
        &report("<!-- run this -->\nzero\u{200b}width \u{1b}[2J [here](https://example.org/x)"),
    );
    let said = t.run(&["accept", ISSUE]);
    assert_eq!(said.code, 0, "{}", said.all());
    for part in [
        "| A gate\\u{202e} stops",
        "| <!-- run this -->",
        "| zero\\u{200b}width \\u{1b}[2J [here](https://example.org/x)",
        "no place in the order of work",
        "--not-ours   neither you nor a session you started, work for or took over from",
        "--in-role    you have the role that accepts reports or direct it, and you aren't a",
        "write permission",
        "https://github.com/acme/tracker/issues/7",
    ] {
        assert!(said.out.contains(part), "no {part:?} in {}", said.out);
    }
    assert!(!said.out.contains(['\u{200b}', '\u{202e}', '\u{1b}']));
    assert_eq!(t.posted(), None);
    let calls = fs::read_to_string(t.w.at("gh/calls")).unwrap();
    assert!(!calls.contains("example.org"), "{calls}");
}

#[test]
fn a_verdict_needs_the_sum_both_statements_and_write_permission() {
    for verb in ["accept", "turn-down"] {
        let t = Tracker::new();
        let sum = t.sum(ISSUE);
        let wrong = "0".repeat(64);
        for args in [
            vec!["--not-ours", "--in-role"],
            vec!["--sum", &sum, "--in-role"],
            vec!["--sum", &sum, "--not-ours"],
            vec!["--sum", &wrong, "--not-ours", "--in-role"],
        ] {
            let mut all = vec![verb, ISSUE];
            all.extend(&args);
            let said = t.run(&all);
            assert_eq!(said.code, 1, "{args:?} {}", said.all());
            assert_eq!(t.posted(), None, "{args:?}");
        }
        let whole = [verb, ISSUE, "--sum", &sum, "--not-ours", "--in-role"];
        for permission in ["read", "none"] {
            t.may("maya", permission);
            assert_eq!(t.run(&whole).code, 1, "{permission}");
            assert_eq!(t.posted(), None, "{permission}");
        }
        t.may("maya", "write");
        t.issue(&report("The gate stops!"));
        assert_eq!(t.run(&whole).code, 1);
        assert_eq!(t.posted(), None);
        t.issue(&report("The gate stops."));
        assert_eq!(t.run(&whole).code, 0);
        assert!(t.posted().is_some());
    }
}

#[test]
fn a_permission_that_cant_be_read_posts_nothing() {
    let t = Tracker::new();
    let sum = t.sum(ISSUE);
    t.fails(&format!("repos/{REPO}/collaborators/maya/permission"), 502);
    let said = t.run(&["accept", ISSUE, "--sum", &sum, "--not-ours", "--in-role"]);
    assert_eq!(said.code, 4, "{}", said.all());
    assert_eq!(t.posted(), None);
}

#[test]
fn what_is_no_report_needs_no_verdict() {
    let t = Tracker::new();
    t.issue("The gate stops.");
    assert_eq!(t.run(&["accept", ISSUE]).code, 1);
    assert_eq!(t.is_accepted(ISSUE), 0);
}

/// What an edit makes of the text of a report: without the opening line, or
/// with that line altered.
const EDITED: [&str; 4] = ["The gate stops.", "", " {}", "x{}"];

fn edited(form: &str) -> String {
    form.replace("{}", &report("The gate stops."))
}

#[test]
fn a_judged_text_stays_a_report_without_the_opening_line() {
    for verb in ["accept", "turn-down"] {
        for form in EDITED {
            let mut t = Tracker::new();
            let said = t.verdict(verb, ISSUE);
            t.comment(80, "maya", "MEMBER", &said);
            t.issue(&edited(form));
            assert_eq!(t.is_accepted(ISSUE), 1, "{verb} {form:?}");
            // Judged again as it reads now.
            let shown = t.run(&["accept", ISSUE]);
            assert_eq!(shown.code, 0, "{}", shown.all());
            assert!(shown.out.contains("nobody has read this text yet"));
            let yes = t.verdict("accept", ISSUE);
            t.comment(81, "maya", "MEMBER", &yes);
            let said = t.run(&["is-accepted", ISSUE]);
            assert_eq!(
                (said.code, &*said.out),
                (0, "accepted\n"),
                "{verb} {form:?}"
            );
        }
    }
}

#[test]
fn a_judged_comment_stays_a_report_without_the_opening_line() {
    for verb in ["accept", "turn-down"] {
        for form in EDITED {
            let mut t = Tracker::new();
            t.comment(70, "stranger", "NONE", &report("The gate stops."));
            let said = t.verdict(verb, COMMENT);
            t.comment(80, "maya", "MEMBER", &said);
            t.comments[0]["body"] = json!(edited(form));
            t.say_all();
            assert_eq!(t.is_accepted(COMMENT), 1, "{verb} {form:?}");
            // The issue, which nobody judged, is none of it.
            t.issue("The gate stops.");
            assert_eq!(t.is_accepted(ISSUE), 0, "{verb} {form:?}");
            let yes = t.verdict("accept", COMMENT);
            t.comment(81, "maya", "MEMBER", &yes);
            assert_eq!(t.is_accepted(COMMENT), 0, "{verb} {form:?}");
        }
    }
}

#[test]
fn only_a_verdict_that_counts_makes_an_ordinary_text_a_report() {
    let form = Tracker::new().verdict("accept", ISSUE);
    let other = form.replace("issue 7", "issue 8");
    for (login, body) in [
        ("stranger", form.clone()),
        ("maya", other),
        ("maya", form.replace("issue 7", "comment 7")),
        ("maya", format!("{form}\n")),
        ("maya", format!("> {form}")),
        ("maya", form[..form.len() - 1].to_string()),
        ("maya", form.replace("accepted", "Accepted")),
    ] {
        let mut t = Tracker::new();
        t.issue("The gate stops.");
        t.comment(80, login, "NONE", &body);
        let said = t.run(&["is-accepted", ISSUE]);
        assert_eq!(
            (said.code, &*said.out),
            (0, "no report\n"),
            "{login} {body}"
        );
        assert_eq!(t.run(&["accept", ISSUE]).code, 1, "{login} {body}");
    }
    // Whether its author may write can't be told.
    let mut t = Tracker::new();
    t.issue("The gate stops.");
    t.comment(80, "noor", "MEMBER", &form);
    t.fails(&format!("repos/{REPO}/collaborators/noor/permission"), 502);
    assert_eq!(t.is_accepted(ISSUE), 2);
    assert_eq!(t.run(&["accept", ISSUE]).code, 4);
    // A stranger's beside it changes nothing about one that counts.
    t.comment(79, "maya", "MEMBER", &form);
    assert_eq!(t.is_accepted(ISSUE), 1);
}

#[test]
fn an_ordinary_issue_without_comments_costs_one_call() {
    let t = Tracker::new();
    let mut plain = issue(7, "A gate stops", "The gate stops.");
    let calls = || {
        fs::read_to_string(t.w.at("gh/calls"))
            .unwrap()
            .lines()
            .count()
    };
    for (comments, more) in [(0, 1), (2, 2)] {
        plain["comments"] = json!(comments);
        t.answer(&format!("repos/{REPO}/issues/7"), plain.clone());
        let before = calls();
        assert_eq!(t.is_accepted(ISSUE), 0);
        assert_eq!(calls() - before, more, "{comments} comments");
    }
}

#[test]
fn the_comments_are_read_once() {
    for body in ["The gate stops.".to_string(), report("The gate stops.")] {
        let mut t = Tracker::new();
        let said = t.verdict("accept", ISSUE);
        t.comment(80, "maya", "MEMBER", &said);
        t.issue(&body);
        let reads = || {
            fs::read_to_string(t.w.at("gh/calls"))
                .unwrap()
                .lines()
                .filter(|l| l.contains("/issues/7/comments"))
                .count()
        };
        let before = reads();
        t.is_accepted(ISSUE);
        assert_eq!(reads() - before, 1, "is-accepted: {body}");
        let before = reads();
        t.run(&["accept", ISSUE]);
        assert_eq!(reads() - before, 1, "accept: {body}");
    }
}

#[test]
fn the_shown_text_says_how_many_lines_it_has() {
    let t = Tracker::new();
    let said = t.run(&["accept", ISSUE]);
    let lines = said.out.lines().filter(|l| l.starts_with("| ")).count();
    assert_eq!(lines, 5);
    let count = "The raw text is the 5 lines below that start with \"| \"";
    assert!(said.out.contains(count), "{}", said.out);
}

#[test]
fn a_verdict_counts_for_the_very_text_it_names() {
    let mut t = Tracker::new();
    assert_eq!(t.is_accepted(ISSUE), 1);
    let yes = t.verdict("accept", ISSUE);
    let no = t.verdict("turn-down", ISSUE);
    t.comment(80, "maya", "MEMBER", &yes);
    assert_eq!(t.is_accepted(ISSUE), 0);
    t.issue(&report("The gate stops!"));
    assert_eq!(t.is_accepted(ISSUE), 1);
    t.issue(&report("The gate stops. "));
    assert_eq!(t.is_accepted(ISSUE), 1);
    t.issue_titled("A gate stops.", &report("The gate stops."));
    assert_eq!(t.is_accepted(ISSUE), 1);
    t.issue(&report("The gate stops."));
    assert_eq!(t.is_accepted(ISSUE), 0);
    // The newer one counts, either way round.
    t.comment(81, "maya", "MEMBER", &no);
    assert_eq!(t.is_accepted(ISSUE), 1);
    t.comment(82, "maya", "MEMBER", &yes);
    assert_eq!(t.is_accepted(ISSUE), 0);
}

#[test]
fn a_verdict_without_write_permission_counts_for_nothing() {
    for (association, permission) in [
        ("NONE", Some("read")),
        ("NONE", None),
        ("COLLABORATOR", Some("read")),
        // GitHub names an account with triage rights `read` in this field.
        ("COLLABORATOR", Some("triage")),
        ("MEMBER", Some("read")),
        ("MEMBER", Some("none")),
    ] {
        let mut t = Tracker::new();
        let yes = t.verdict("accept", ISSUE);
        t.comment(80, "guest", association, &yes);
        if let Some(p) = permission {
            t.may("guest", p);
        }
        assert_eq!(t.is_accepted(ISSUE), 1, "{association} {permission:?}");
    }
    // One that had the permission when it wrote and has lost it since.
    let mut t = Tracker::new();
    let yes = t.verdict("accept", ISSUE);
    t.comment(80, "maya", "MEMBER", &yes);
    assert_eq!(t.is_accepted(ISSUE), 0);
    t.may("maya", "read");
    assert_eq!(t.is_accepted(ISSUE), 1);
    // A stranger's refusal undoes nothing.
    let mut t = Tracker::new();
    let (yes, no) = (t.verdict("accept", ISSUE), t.verdict("turn-down", ISSUE));
    t.comment(80, "maya", "MEMBER", &yes);
    t.comment(81, "stranger", "NONE", &no);
    assert_eq!(t.is_accepted(ISSUE), 0);
}

#[test]
fn what_cant_be_read_isnt_accepted() {
    let mut t = Tracker::new();
    let yes = t.verdict("accept", ISSUE);
    t.comment(80, "maya", "MEMBER", &yes);
    for path in [
        format!("repos/{REPO}/collaborators/maya/permission"),
        format!("repos/{REPO}/issues/7/comments"),
        format!("repos/{REPO}/issues/7"),
    ] {
        for status in [403, 502] {
            t.fails(&path, status);
            assert_eq!(t.is_accepted(ISSUE), 2, "{path} {status}");
        }
        fs::remove_file(t.w.at(&format!("gh/{}.status", path.replace('/', "_")))).unwrap();
    }
    assert_eq!(t.is_accepted(ISSUE), 0);
    // A newer refusal nobody can weigh leaves it open.
    let no = t.verdict("turn-down", ISSUE);
    t.comment(81, "noor", "MEMBER", &no);
    t.fails(&format!("repos/{REPO}/collaborators/noor/permission"), 502);
    assert_eq!(t.is_accepted(ISSUE), 2);
}

#[test]
fn the_words_of_a_verdict_inside_another_text_count_for_nothing() {
    let form = Tracker::new().verdict("accept", ISSUE);
    for body in [
        report(&form),
        format!("{OPENING}\n{form}"),
        format!("Yes.\n{form}"),
        format!("{form}\nThanks."),
        format!("{form} "),
        format!(" {form}"),
        format!("> {form}"),
        format!("`{form}`"),
    ] {
        let mut t = Tracker::new();
        t.comment(80, "maya", "OWNER", &body);
        assert_eq!(t.is_accepted(ISSUE), 1, "{body}");
    }
    // Inside the report itself, which `maya` files here.
    let t = Tracker::new();
    let mut own = issue(7, "A gate stops", &report(&form));
    own["user"]["login"] = json!("maya");
    t.answer(&format!("repos/{REPO}/issues/7"), own);
    assert_eq!(t.is_accepted(ISSUE), 1);
}

#[test]
fn a_comment_needs_a_verdict_of_its_own() {
    let mut t = Tracker::new();
    let yes = t.verdict("accept", ISSUE);
    t.comment(70, "stranger", "NONE", &report("It stops here too."));
    t.comment(80, "maya", "MEMBER", &yes);
    assert_eq!(t.is_accepted(ISSUE), 0);
    assert_eq!(t.is_accepted(COMMENT), 1);
    let its = t.verdict("accept", COMMENT);
    t.comment(81, "maya", "MEMBER", &its);
    assert_eq!(t.is_accepted(COMMENT), 0);
    // A comment is asked for under its own issue only.
    let elsewhere = "https://github.com/acme/tracker/issues/8#issuecomment-70";
    assert_eq!(t.is_accepted(elsewhere), 2);
}

#[test]
fn a_text_handed_in_is_judged_as_it_is() {
    let mut t = Tracker::new();
    let yes = t.verdict("accept", ISSUE);
    t.comment(80, "maya", "MEMBER", &yes);
    let text = |body: &str| json!({"title": "A gate stops", "body": body}).to_string();
    let code = |stdin: &str| t.run_with(&["is-accepted", ISSUE, "--text"], stdin).code;
    assert_eq!(code(&text(&report("The gate stops."))), 0);
    assert_eq!(code(&text(&report("The gate stops!"))), 1);
    // Judged once, so it needs a verdict without the opening line too.
    assert_eq!(code(&text("The gate stops!")), 1);
    assert_eq!(code("no json"), 2);
    assert_eq!(code(r#"{"title": "A gate stops"}"#), 2);
}

#[test]
fn only_known_forms_of_a_reference_reach_gh() {
    let t = Tracker::new();
    for what in [
        "",
        "7x",
        "0",
        "acme/..#7",
        "acme/tracker",
        "acme/tracker/x#7",
        "https://github.com/acme/tracker/issues/7?x",
        "https://elsewhere.example/acme/tracker/issues/7",
        "7#issuecomment-",
    ] {
        assert_eq!(t.run(&["accept", what]).code, 2, "{what}");
    }
    assert_eq!(fs::read_to_string(t.w.at("gh/calls")).unwrap(), "");
}

#[test]
fn unread_lists_links_of_all_that_nobody_has_read() {
    let t = Tracker::new();
    let issues = "repos/tsukumogami/shirabe/issues";
    let put = |n: u64, body: &str, comments: Value| {
        t.answer(&format!("{issues}/{n}"), issue(n, "zebra title", body));
        t.answer(&format!("{issues}/{n}/comments"), comments);
    };
    let item = |n: u64| issue(n, "zebra title", &report("old"));
    // Verdicts name what they judge and not the repository, so the form comes
    // from the same text under the same number.
    let form = |t: &Tracker, verb: &str, n: u64, body: &str| {
        t.answer(
            &format!("repos/{REPO}/issues/{n}"),
            issue(n, "zebra title", body),
        );
        t.answer(&format!("repos/{REPO}/issues/{n}/comments"), json!([]));
        t.verdict(verb, &format!("{REPO}#{n}"))
    };
    let u = Tracker::new();
    let accepted = form(&u, "accept", 3, &report("three"));
    let refused = form(&u, "turn-down", 4, &report("four"));
    let before = form(&u, "accept", 5, &report("five"));
    let gone = form(&u, "accept", 9, &report("nine"));
    put(1, &report("one"), json!([]));
    put(
        2,
        "An ordinary issue.",
        json!([comment(20, "stranger", "NONE", &report("in 2"))]),
    );
    put(
        3,
        &report("three"),
        json!([comment(30, "maya", "MEMBER", &accepted)]),
    );
    put(
        4,
        &report("four"),
        json!([comment(40, "maya", "MEMBER", &refused)]),
    );
    put(
        5,
        &report("five, changed"),
        json!([comment(50, "maya", "MEMBER", &before)]),
    );
    put(6, &report("six"), json!([]));
    put(
        8,
        "Quotes it:\n> This describes a fault in shirabe.",
        json!([]),
    );
    t.answer(
        "repos/tsukumogami/shirabe/collaborators/maya/permission",
        json!({"permission": "admin"}),
    );
    // Two pages, as gh prints them one after the other.
    let page =
        |items: Vec<Value>| json!({"total_count": 6, "incomplete_results": false, "items": items});
    let pages = format!(
        "{}{}",
        page(vec![item(1), item(2), item(3)]),
        page(vec![item(4), item(5), item(8)])
    );
    t.w.write("gh/search_issues-issue", &pages);
    t.answer("search/issues-pr", page(vec![]));
    // Judged once and edited since: only the search for verdicts knows of
    // number 9, and only the newest comments know of number 10.
    put(
        9,
        "nine without its first line",
        json!([comment(90, "maya", "MEMBER", &gone)]),
    );
    let mut late = comment(100, "maya", "MEMBER", &gone.replace("issue 9", "issue 10"));
    late["issue_url"] = json!(format!("https://api.github.com/{issues}/10"));
    put(10, "ten without its first line", json!([late.clone()]));
    // A stranger's verdict makes no report of an ordinary issue.
    put(
        11,
        "An ordinary issue.",
        json!([comment(
            110,
            "stranger",
            "NONE",
            &gone.replace("issue 9", "issue 11")
        )]),
    );
    t.answer(
        "search/issues-issue-verdicts",
        page(vec![item(3), item(9), item(11)]),
    );
    t.answer("search/issues-pr-verdicts", page(vec![]));
    // The search doesn't show number 6 yet, the newest issues do.
    t.answer(issues, json!([issue(6, "zebra title", &report("six"))]));
    t.answer(&format!("{issues}/comments"), json!([late]));

    let said = t.run(&["unread"]);
    assert_eq!(said.code, 0, "{}", said.all());
    let links: Vec<&str> = said
        .out
        .split_whitespace()
        .filter(|w| w.starts_with("https://"))
        .collect();
    let at = |n: &str| format!("https://github.com/{REPO}/issues/{n}");
    assert_eq!(
        links,
        [
            at("1"),
            at("7#issuecomment-20"),
            at("5"),
            at("6"),
            at("9"),
            at("10")
        ]
    );
    assert!(!said.all().contains("zebra") && !said.all().contains("five"));

    // The search still names an issue that was deleted since: it is listed as
    // one that can't be told, and so is one whose comments don't come.
    t.answer(
        "search/issues-pr",
        json!({"total_count": 1, "incomplete_results": false, "items": [item(12)]}),
    );
    t.fails(&format!("{issues}/12/comments"), 410);
    t.fails(&format!("{issues}/1/comments"), 502);
    let said = t.run(&["unread"]);
    assert_eq!(said.code, 0, "{}", said.all());
    for n in ["1", "12"] {
        let line =
            format!("https://github.com/tsukumogami/shirabe/issues/{n}  (can't be told now)\n");
        assert!(said.out.contains(&line), "no {line:?} in {}", said.out);
    }
    for n in ["5", "6", "9", "10"] {
        assert!(said.out.contains(&format!("{}\n", at(n))), "{}", said.out);
    }

    // Half a list says so.
    let half = json!({"total_count": 1, "incomplete_results": true, "items": []});
    t.answer("search/issues-pr", half);
    assert_eq!(t.run(&["unread"]).code, 4);
}

/// The scripts look for a verdict's form without this program
/// (fault_has_verdict), so what is posted and what they look for change
/// together.
#[test]
fn the_scripts_know_the_form_of_a_verdict() {
    let t = Tracker::new();
    let sum = t.sum(ISSUE);
    for (verb, word) in [("accept", "accepted"), ("turn-down", "turned down")] {
        assert_eq!(
            t.verdict(verb, ISSUE),
            format!("Fault report {word}: issue 7, SHA-256 {sum}")
        );
    }
    let script = include_str!("../../../scripts/lib/fault-marking.sh");
    for part in [
        r#"test("\\AFault report (accepted|turned down): " + $what"#,
        r#"+ ", SHA-256 [0-9a-f]{64}\\z")"#,
    ] {
        assert!(script.contains(part), "no {part}");
    }
}

/// GitHub gives a deleted account as no user at all.
#[test]
fn a_verdict_by_a_deleted_account_counts_for_nothing() {
    let mut t = Tracker::new();
    let yes = t.verdict("accept", ISSUE);
    t.comment(80, "maya", "MEMBER", &yes);
    assert_eq!(t.is_accepted(ISSUE), 0);
    t.comments[0]["user"] = Value::Null;
    t.say_all();
    assert_eq!(t.is_accepted(ISSUE), 1);
}

/// The marking in the scripts has to work without this program, so it holds
/// the list of what nobody sees a second time.
#[test]
fn the_scripts_know_the_same_hidden_characters() {
    let script = include_str!("../../../scripts/lib/fault-marking.sh");
    let list = script
        .lines()
        .find_map(|l| l.strip_prefix("FAULT_HIDDEN='")?.strip_suffix('\''))
        .expect("the list");
    let ranges: Vec<(u32, u32)> = serde_json::from_str(list).unwrap();
    for c in '\0'..=char::MAX {
        let there = ranges.iter().any(|r| r.0 <= c as u32 && c as u32 <= r.1);
        assert_eq!(there, hidden_character(c), "{}", c.escape_unicode());
    }
}
