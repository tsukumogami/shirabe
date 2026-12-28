//! Which run will ask about a line noted in another.

use std::collections::HashMap;
use std::fs;
use std::path::Path;

use shirabe::fault_report::asks::{asking, Runs, Starters};

mod fault_report_support;
use fault_report_support::TempDir;

/// Runs as koto would describe them. Those not in `ended` are alive.
#[derive(Default)]
struct Known {
    starters: HashMap<&'static str, Starters>,
    ended: Vec<&'static str>,
    missing: Vec<&'static str>,
    other_branch: Vec<&'static str>,
}

impl Runs for Known {
    fn starters(&self, run: &str) -> Starters {
        self.starters.get(run).cloned().unwrap_or_default()
    }
    fn alive(&self, run: &str) -> bool {
        !self.ended.contains(&run) && !self.missing.contains(&run)
    }
    fn one_branch(&self, a: &str, b: &str) -> bool {
        self.other_branch.contains(&a) == self.other_branch.contains(&b)
    }
}

const SKILLS: [&str; 11] = [
    "comp",
    "coordinate",
    "decision",
    "deliver",
    "execute",
    "explore",
    "plan",
    "prd",
    "review-plan",
    "scope",
    "work-on",
];
const OWN_TEMPLATE: [&str; 5] = ["coordinate", "deliver", "execute", "scope", "work-on"];

/// A plugin folder whose own templates (`own`) and whose shared one (`shared`)
/// ask the question, or don't.
fn plugin(own: bool, shared: bool) -> TempDir {
    let dir = TempDir::new();
    let write = |path: &str, text: &str| {
        let path = dir.path().join(path);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, text).unwrap();
    };
    for skill in SKILLS {
        write(&format!("skills/{skill}/SKILL.md"), "fault_ask:\n");
        if OWN_TEMPLATE.contains(&skill) {
            let state = if own { "  fault_ask:\n" } else { "  entry:\n" };
            let folder = format!("skills/{skill}/koto-templates");
            write(&format!("{folder}/{skill}.md"), state);
            write(&format!("{folder}/{skill}.mermaid.md"), "graph\n");
        }
    }
    let takes = if shared {
        "  --faults) ;;\n"
    } else {
        "  --reason) ;;\n"
    };
    write("scripts/skill-session.sh", takes);
    dir
}

fn some(name: &str) -> Option<String> {
    Some(name.to_string())
}

fn by(run: &'static str, starters: Starters) -> Known {
    Known {
        starters: HashMap::from([(run, starters)]),
        ..Known::default()
    }
}

fn ask(run: &str, plugin: &TempDir, runs: &Known) -> String {
    asking(run, plugin.path(), runs)
}

#[test]
fn the_starter_is_looked_for_in_order() {
    let p = plugin(true, true);
    let all = Starters {
        parent: some("execute-a"),
        chain: some("scope-b"),
        requester: some("deliver-c"),
        dispatcher: some("execute-d"),
    };
    let mut s = all.clone();
    assert_eq!(ask("plan-x", &p, &by("plan-x", s.clone())), "execute-a");
    s.parent = None;
    assert_eq!(ask("plan-x", &p, &by("plan-x", s.clone())), "scope-b");
    s.chain = None;
    assert_eq!(ask("plan-x", &p, &by("plan-x", s.clone())), "deliver-c");
    s.requester = None;
    assert_eq!(ask("plan-x", &p, &by("plan-x", s.clone())), "execute-d");
    s.dispatcher = None;
    assert_eq!(ask("plan-x", &p, &by("plan-x", s)), "review-plan-x");

    // The first that is named decides, also when it has ended.
    let mut ended = by("plan-x", all);
    ended.ended.push("execute-a");
    assert_eq!(ask("plan-x", &p, &ended), "plan-x");
}

#[test]
fn only_some_owners_and_dispatchers_count() {
    let p = plugin(true, true);
    for owner in ["deliver-c", "scope-c", "charter-c"] {
        let runs = by(
            "release-x",
            Starters {
                requester: some(owner),
                ..Starters::default()
            },
        );
        // /charter isn't in this plugin folder, so it has no question there.
        let want = if owner == "charter-c" {
            "release-x"
        } else {
            owner
        };
        assert_eq!(ask("release-x", &p, &runs), want);
    }
    let runs = by(
        "release-x",
        Starters {
            requester: some("explore-c"),
            dispatcher: some("scope-c"),
            ..Starters::default()
        },
    );
    assert_eq!(ask("release-x", &p, &runs), "release-x");
}

#[test]
fn a_topic_on_one_branch_pairs_two_runs() {
    let p = plugin(true, true);
    for (run, starter) in [
        ("decision-x", "explore-x"),
        ("comp-x", "explore-x"),
        ("plan-x", "review-plan-x"),
    ] {
        assert_eq!(ask(run, &p, &Known::default()), starter);
        for change in 0..3 {
            let mut runs = Known::default();
            match change {
                0 => runs.missing.push(starter),
                1 => runs.ended.push(starter),
                _ => runs.other_branch.push(starter),
            }
            assert_eq!(ask(run, &p, &runs), run);
        }
    }
    assert_eq!(ask("review-plan-x", &p, &Known::default()), "review-plan-x");
}

#[test]
fn the_plugin_in_use_says_who_has_the_question() {
    let parent = |name: &str| Starters {
        parent: some(name),
        ..Starters::default()
    };
    // Its own template counts for one, the shared script for the other.
    for (own, shared) in [(false, false), (false, true), (true, false), (true, true)] {
        let p = plugin(own, shared);
        for (starter, asks) in [
            ("scope-y", own),
            ("execute-y", own),
            ("acme_tool_issue_7", own),
            ("task_tidy", own),
            ("explore-y", shared),
            ("prd-y", shared),
            // /coordinate has it under neither, whatever its files say.
            ("coordinate-y", false),
            ("something-else", false),
        ] {
            let want = if asks { starter } else { "decision-x" };
            let mut runs = by("decision-x", parent(starter));
            runs.missing.push("explore-x");
            assert_eq!(ask("decision-x", &p, &runs), want, "{own} {shared}");
        }
    }
    // One template of two that doesn't ask could be the run's.
    let p = plugin(true, true);
    let other = p.path().join("skills/execute/koto-templates/other.md");
    fs::write(other, "  entry:\n").unwrap();
    assert_eq!(ask("prd-x", &p, &by("prd-x", parent("execute-y"))), "prd-x");
    // Nothing can be read: the run asks itself.
    let none = Path::new("/nonexistent/plugin");
    assert_eq!(
        asking("prd-x", none, &by("prd-x", parent("scope-y"))),
        "prd-x"
    );
}

#[test]
fn a_starter_that_is_passed_by_hands_on_too() {
    let p = plugin(true, true);
    let parent = |name: &str| Starters {
        parent: some(name),
        ..Starters::default()
    };
    let mut runs = by("prd-x", parent("scope-x"));
    runs.starters.insert("scope-x", parent("deliver-x"));
    assert_eq!(ask("prd-x", &p, &runs), "deliver-x");
    runs.ended.push("deliver-x");
    assert_eq!(ask("prd-x", &p, &runs), "scope-x");
    // Two that name each other come to an end.
    let mut ring = by("prd-x", parent("scope-x"));
    ring.starters.insert("scope-x", parent("prd-x"));
    assert_eq!(ask("prd-x", &p, &ring), "scope-x");
}
