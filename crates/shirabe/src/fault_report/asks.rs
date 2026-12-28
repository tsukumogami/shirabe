//! Which run will ask its session about faults, for a line that is noted in
//! another.
//!
//! A run whose starter is alive and asks the question itself is passed by, so
//! its lines belong to the starter, and so on upwards. Whatever can't be found
//! out leaves the question with the run at hand: it is then asked once too
//! often, never not at all. For that the question has to count the lines of
//! the runs its run started too, by `Origin::started_by`.

use std::path::Path;

use super::settings::text_of;

/// How far up the starters are followed.
const DEPTH: usize = 16;

/// Who may have started a run, by the four ways koto knows of.
#[derive(Debug, Clone, Default)]
pub struct Starters {
    /// koto's own parent.
    pub parent: Option<String>,
    /// The run its key `chain/parent` names.
    pub chain: Option<String>,
    /// The run that made the request whose leg this one answers.
    pub requester: Option<String>,
    /// The session that dispatched it.
    pub dispatcher: Option<String>,
}

/// What has to be known about runs. The program asks koto; a test doesn't.
pub trait Runs {
    fn starters(&self, run: &str) -> Starters;
    /// Whether the run is there and hasn't ended.
    fn alive(&self, run: &str) -> bool;
    /// Whether both runs are known to belong to one branch. An unknown branch
    /// gives no.
    fn one_branch(&self, a: &str, b: &str) -> bool;
}

/// The run that will ask about what is noted in `run`, by the skills in the
/// folder `plugin`.
pub fn asking(run: &str, plugin: &Path, runs: &impl Runs) -> String {
    let mut seen = vec![run.to_string()];
    while seen.len() < DEPTH {
        let current = &seen[seen.len() - 1];
        let Some(up) = starter(current, runs) else {
            break;
        };
        if seen.contains(&up) || !runs.alive(&up) || !has_question(&up, plugin) {
            break;
        }
        seen.push(up);
    }
    seen.pop().unwrap_or_default()
}

/// The run that started `run`: the first of the ways that names one. Of those
/// that made a request or dispatched it, only the runs that do so for a part of
/// their own work count. A run that anything else started, a coordinator's
/// among them, has a session of its own, and that session is asked.
pub fn starter(run: &str, runs: &impl Runs) -> Option<String> {
    let named = |name: Option<String>, of: &[&str]| {
        name.filter(|n| of.iter().any(|skill| topic(n, skill).is_some()))
    };
    let s = runs.starters(run);
    s.parent
        .or(s.chain)
        .or_else(|| named(s.requester, &["deliver", "scope", "charter"]))
        .or_else(|| named(s.dispatcher, &["execute"]))
        .or_else(|| {
            [
                ("decision", "explore"),
                ("comp", "explore"),
                ("plan", "review-plan"),
            ]
            .iter()
            .find_map(|(of, by)| topic(run, of).map(|t| format!("{by}-{t}")))
            .filter(|up| runs.alive(up) && runs.one_branch(run, up))
        })
}

/// The topic in the name `<skill>-<topic>`.
fn topic<'a>(run: &'a str, skill: &str) -> Option<&'a str> {
    run.strip_prefix(skill)?
        .strip_prefix('-')
        .filter(|t| !t.is_empty())
}

/// Whether the skill that `run` belongs to asks the question, by the plugin in
/// use. A skill with a template of its own does when its templates have the
/// state `fault_ask`; any other does when the shared script that closes it
/// takes `--faults`. /coordinate uses both and doesn't ask yet.
fn has_question(run: &str, plugin: &Path) -> bool {
    let Some(skill) = skill_of(run, plugin) else {
        return false;
    };
    if skill == "coordinate" {
        return false;
    }
    let own = plugin.join("skills").join(&skill).join("koto-templates");
    if own.symlink_metadata().is_ok() {
        return own_templates_ask(&own);
    }
    text_of(&plugin.join("scripts/skill-session.sh")).is_some_and(|s| s.contains("--faults"))
}

/// Every template in `dir` has the state. One that hasn't could be the run's.
fn own_templates_ask(dir: &Path) -> bool {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return false;
    };
    let mut any = false;
    for entry in entries {
        let Ok(path) = entry.map(|e| e.path()) else {
            return false;
        };
        let name = path.file_name().unwrap_or_default().to_string_lossy();
        if !name.ends_with(".md") || name.ends_with(".mermaid.md") {
            continue;
        }
        any = true;
        let asks = text_of(&path).is_some_and(|t| t.lines().any(|l| l.trim() == "fault_ask:"));
        if !asks {
            return false;
        }
    }
    any
}

/// The skill whose run has this name: the longest one that fits. /work-on
/// names its runs after an issue or a task.
fn skill_of(run: &str, plugin: &Path) -> Option<String> {
    let named = std::fs::read_dir(plugin.join("skills"))
        .ok()?
        .filter_map(|e| e.ok()?.file_name().into_string().ok())
        .filter(|skill| topic(run, skill).is_some())
        .max_by_key(String::len);
    named.or_else(|| {
        let issue = run
            .rsplit_once("issue_")
            .is_some_and(|(_, n)| n.starts_with(|c: char| c.is_ascii_digit()));
        (issue || run.starts_with("task_")).then(|| "work-on".to_string())
    })
}
