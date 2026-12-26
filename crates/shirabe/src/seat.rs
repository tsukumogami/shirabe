//! The seat rules, as far as the dashboard's `--session` read needs them.
//!
//! Today this holds the seat-name shape test, whether a koto session name
//! has the shape of a session shirabe opens from its shipped templates, and
//! the seat-name character set.
//! The seat reader's other rules (role, parent, holder, unit, entry-point
//! skill and holder count) join this module when `shirabe seat read` lands.

/// The skills whose sessions are named `<skill>-<rest>`.
const SKILL_PREFIXES: [&str; 18] = [
    "brief",
    "charter",
    "comp",
    "decision",
    "deliver",
    "design",
    "execute",
    "explore",
    "inflight",
    "pending",
    "plan",
    "prd",
    "release",
    "review-plan",
    "roadmap",
    "scope",
    "strategy",
    "vision",
];

/// Whether `name` is seat-shaped: `coordinate-<rest>`, `<skill>-<rest>` for
/// one of shirabe's skills, or one of work-on's `<owner>_<repo>_issue_<digits>`
/// and `task_<slug>` names. Work-on's runs from before names carried the
/// repository are `issue_<digits>`, and some `<repo>_issue_<digits>`. An
/// anchor session's name (`anchor-...`) never is seat-shaped. Any other name
/// that ends in `_issue_<digits>` is, whoever gave it.
///
/// The test looks at the name's shape only: it opens nothing. A name that
/// passes still has to pass koto's session-name check before any path is
/// built from it.
pub fn is_seat_shaped(name: &str) -> bool {
    if name.starts_with("anchor-") {
        return false;
    }
    let all_digits = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
    if let Some((repo, number)) = name.rsplit_once("_issue_") {
        if !repo.is_empty() && all_digits(number) {
            return true;
        }
    }
    if let Some(digits) = name.strip_prefix("issue_") {
        return all_digits(digits);
    }
    if let Some(slug) = name.strip_prefix("task_") {
        return !slug.is_empty();
    }
    if let Some(rest) = name.strip_prefix("coordinate-") {
        return !rest.is_empty();
    }
    SKILL_PREFIXES.iter().any(|skill| {
        name.strip_prefix(skill)
            .and_then(|r| r.strip_prefix('-'))
            .is_some_and(|rest| !rest.is_empty())
    })
}

/// Whether `name` is in the seat-name character set: ASCII letters, digits,
/// `.`, `_` and `-`, not starting with `-`, and not `.` or `..`. A name
/// outside it can't be a seat's, and completion never offers one, so no
/// name agents wrote can carry shell syntax onto a command line.
pub fn in_seat_name_charset(name: &str) -> bool {
    !name.is_empty()
        && !name.starts_with('-')
        && name != "."
        && name != ".."
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_seat_name_charset_takes_letters_digits_dot_underscore_and_dash() {
        for name in ["coordinate-roadmap-x", "issue_42", "a.b", "A9"] {
            assert!(in_seat_name_charset(name), "{name}");
        }
        for name in [
            "", "-x", ".", "..", "a b", "a/b", "../x", "/tmp/x", "a~b", "a$b", "*", "é",
        ] {
            assert!(!in_seat_name_charset(name), "{name:?}");
        }
    }

    #[test]
    fn coordinator_and_skill_sessions_are_seat_shaped() {
        for name in [
            "coordinate-roadmap-demo-20261101T000000Z",
            "coordinate-x",
            "execute-demo",
            "brief-topic",
            "review-plan-topic",
            "plan-x",
            "vision-y",
            "release-v1",
        ] {
            assert!(is_seat_shaped(name), "{name}");
        }
    }

    #[test]
    fn work_on_names_are_seat_shaped() {
        assert!(is_seat_shaped("issue_42"));
        assert!(is_seat_shaped("task_demo-worker"));
        for name in [
            "acme_tools_issue_7",
            "acme_my_urepo_dgo_issue_7",
            "tools_issue_7",
            "my.repo_issue_7",
            "issue_tracker_issue_7",
            "task_issue_7",
        ] {
            assert!(is_seat_shaped(name), "{name}");
        }
        for name in [
            "_issue_7",
            "acme_tools_issue_",
            "acme_tools_issue_7x",
            "acme_tools_issues_7",
            "anchor-x_issue_7",
        ] {
            assert!(!is_seat_shaped(name), "{name}");
        }
        assert!(!is_seat_shaped("issue_"));
        assert!(!is_seat_shaped("issue_4x"));
        assert!(!is_seat_shaped("task_"));
    }

    #[test]
    fn anchors_stock_names_and_bare_prefixes_are_not() {
        for name in [
            "anchor-0b7e5a1c-4d2f-4c3e-9a77-1f2e3d4c5b6a",
            "anchor-coordinate-x",
            "my-stock-session",
            "coordinate-",
            "coordinate",
            "execute",
            "execute-",
            "executes-x",
            "review-x",
            "work-on-x",
            "",
        ] {
            assert!(!is_seat_shaped(name), "{name}");
        }
    }
}
