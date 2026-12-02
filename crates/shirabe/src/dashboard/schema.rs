//! The document's version and its closed lists.
//!
//! Every closed list is an enum with an `ALL` array and an `as_str`, and
//! serializes as the string the reference page
//! (`docs/guides/dashboard-document.md`) lists for it. The page tests hold
//! each enum equal to its page table in both directions, so a value added
//! here without a page row, or a page row with no value here, fails.

use serde::{Serialize, Serializer};

/// The document's name and major version, its first key's value.
pub const SCHEMA_VERSION: &str = "shirabe-dashboard/v1";

/// The revision within the major: raised by every additive change.
pub const SCHEMA_REVISION: u32 = 1;

/// Declare a closed list: the enum, its `ALL` array, `as_str`, and a
/// serializer that writes the string.
macro_rules! closed_list {
    ($(#[$meta:meta])* $name:ident { $($(#[$vmeta:meta])* $variant:ident => $text:literal,)+ }) => {
        $(#[$meta])*
        #[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
        pub enum $name {
            $($(#[$vmeta])* $variant,)+
        }

        impl $name {
            /// Every value of the list, in the page's order.
            pub const ALL: &'static [$name] = &[$($name::$variant,)+];

            /// The string the document carries for this value.
            pub const fn as_str(self) -> &'static str {
                match self {
                    $($name::$variant => $text,)+
                }
            }
        }

        impl Serialize for $name {
            fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
                serializer.serialize_str(self.as_str())
            }
        }

        impl std::fmt::Display for $name {
            fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str(self.as_str())
            }
        }
    };
}

closed_list! {
    /// The document kinds. Step 1 prints `session` and `error`; the listing
    /// and the seat view print the other two.
    Kind {
        SeatList => "seat-list",
        SeatView => "seat-view",
        Session => "session",
        Error => "error",
    }
}

closed_list! {
    /// What a fact was read from (R15).
    Source {
        CoordinatorRecord => "the coordinator's record",
        CoordinatorSnapshot => "the coordinator's working snapshot",
        SealedCheck => "a sealed check in the coordinator's log",
        SessionLog => "the session's own log",
        ContextKey => "a session context key with its koto writer",
        SeatReader => "the seat reader",
        Composed => "composed by shirabe",
    }
}

closed_list! {
    /// Why a fact koto holds no answer for is null (R21).
    AbsentReason {
        NotRecorded => "not recorded",
        PredatesRecord => "predates the record",
        NotApplicable => "not applicable",
        WaitsOnLaterWork => "waits on later work",
    }
}

closed_list! {
    /// Why a fact couldn't be read (R14).
    UnreadableReason {
        LogMissing => "log missing",
        LogMalformed => "log malformed",
        RecordPending => "record pending",
        KeyFailsSchema => "key fails its schema",
    }
}

closed_list! {
    /// Why a document isn't complete (R19).
    IncompleteReason {
        Window => "window",
        Limit => "limit",
        ChangedDuringRead => "changed during read",
        Unreadable => "unreadable",
    }
}

closed_list! {
    /// The keys whose values say what a session produced (R23).
    ProducedKey {
        PrUrl => "pr_url",
        HomePr => "home_pr",
        PlanDoc => "PLAN_DOC",
    }
}

closed_list! {
    /// The kinds of document a produced key names.
    DocumentKind {
        Plan => "plan",
    }
}

closed_list! {
    /// How a session stands to a document it names.
    Relation {
        Produced => "produced",
        WorkedFrom => "worked_from",
    }
}

closed_list! {
    /// A row's or section's visibility class (R24).
    Visibility {
        Public => "public",
        Private => "private",
        Unknown => "unknown",
    }
}

closed_list! {
    /// The document's own visibility: the redaction it went through.
    EnvelopeVisibility {
        Full => "full",
        Public => "public",
    }
}

closed_list! {
    /// Where the read came from.
    Store {
        Local => "local",
        LocalMirror => "local mirror",
    }
}

closed_list! {
    /// The error codes (R35).
    ErrorCode {
        Usage => "usage",
        StoreUnreadable => "store_unreadable",
        RequiredReadMissing => "required_read_missing",
        UnknownName => "unknown_name",
        AmbiguousName => "ambiguous_name",
        Internal => "internal",
    }
}

impl ErrorCode {
    /// The exit status the code goes with.
    pub const fn exit(self) -> u8 {
        match self {
            ErrorCode::Usage => 2,
            ErrorCode::StoreUnreadable | ErrorCode::RequiredReadMissing => 3,
            ErrorCode::UnknownName => 4,
            ErrorCode::AmbiguousName | ErrorCode::Internal => 1,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn closed_lists_serialize_as_their_strings() {
        assert_eq!(
            serde_json::to_string(&Source::ContextKey).unwrap(),
            "\"a session context key with its koto writer\""
        );
        assert_eq!(
            serde_json::to_string(&Store::LocalMirror).unwrap(),
            "\"local mirror\""
        );
        assert_eq!(
            serde_json::to_string(&ProducedKey::PlanDoc).unwrap(),
            "\"PLAN_DOC\""
        );
    }

    #[test]
    fn closed_lists_have_the_sizes_the_prd_closes_them_at() {
        assert_eq!(Kind::ALL.len(), 4);
        assert_eq!(Source::ALL.len(), 7);
        assert_eq!(AbsentReason::ALL.len(), 4);
        assert_eq!(UnreadableReason::ALL.len(), 4);
        assert_eq!(IncompleteReason::ALL.len(), 4);
        assert_eq!(ProducedKey::ALL.len(), 3);
        assert_eq!(DocumentKind::ALL.len(), 1);
        assert_eq!(ErrorCode::ALL.len(), 6);
    }

    #[test]
    fn error_codes_exit_as_r35_says() {
        let exits: Vec<(&str, u8)> = ErrorCode::ALL
            .iter()
            .map(|c| (c.as_str(), c.exit()))
            .collect();
        assert_eq!(
            exits,
            [
                ("usage", 2),
                ("store_unreadable", 3),
                ("required_read_missing", 3),
                ("unknown_name", 4),
                ("ambiguous_name", 1),
                ("internal", 1),
            ]
        );
    }
}
