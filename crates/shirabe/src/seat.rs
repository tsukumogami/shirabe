//! The seat rules, as far as the dashboard's `--session` read needs them.
//!
//! Today this holds the seat-name shape test alone: whether a koto session
//! name has the shape of a session shirabe opens from its shipped templates.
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
/// one of shirabe's skills, or one of work-on's `issue_<digits>` and
/// `task_<slug>` names. An anchor session's name (`anchor-...`) never is,
/// and neither is a name a koto template that isn't shirabe's gives.
///
/// The test looks at the name's shape only: it opens nothing. A name that
/// passes still has to pass koto's session-name check before any path is
/// built from it.
pub fn is_seat_shaped(name: &str) -> bool {
    if name.starts_with("anchor-") {
        return false;
    }
    if let Some(digits) = name.strip_prefix("issue_") {
        return !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit());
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

#[cfg(test)]
mod tests {
    use super::*;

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
