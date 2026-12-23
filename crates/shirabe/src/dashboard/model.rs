//! The typed documents.
//!
//! Each document kind is a struct whose fields serialize in the order the
//! reference page lists them, with `schema_version` and `schema_revision`
//! first. Those two, and each document's `kind`, are zero-sized types that
//! write their constants, so no document can carry a wrong value or put them
//! in the wrong place. A [`Fact`] has private fields and three constructors,
//! so it always writes R34's eight keys with exactly one of `value`,
//! `absent` and `unreadable` set. No field is ever skipped.

use serde::{Serialize, Serializer};

use super::schema::{
    AbsentReason, DocumentKind, EnvelopeVisibility, ErrorCode, IncompleteReason, Kind, ProducedKey,
    Relation, Source, Store, UnreadableReason, Visibility, SCHEMA_REVISION, SCHEMA_VERSION,
};
use super::time::Timestamp;

/// Writes [`SCHEMA_VERSION`].
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct SchemaVersion;

impl Serialize for SchemaVersion {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(SCHEMA_VERSION)
    }
}

/// Writes [`SCHEMA_REVISION`].
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct SchemaRevision;

impl Serialize for SchemaRevision {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_u32(SCHEMA_REVISION)
    }
}

/// Writes the `session` kind.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct SessionKind;

impl Serialize for SessionKind {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        Kind::Session.serialize(serializer)
    }
}

/// Writes the `error` kind.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct ErrorKind;

impl Serialize for ErrorKind {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        Kind::Error.serialize(serializer)
    }
}

/// One fact: a value with the time it was recorded and its source, or a
/// null value with the reason it's null.
///
/// Built only through [`Fact::value`], [`Fact::absent`] and
/// [`Fact::unreadable`], so exactly one of `value`, `absent` and
/// `unreadable` is non-null and `recorded_at` is null exactly when `value`
/// is.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Fact<T> {
    value: Option<T>,
    recorded_at: Option<Timestamp>,
    list_time: bool,
    source: Source,
    absent: Option<AbsentReason>,
    unreadable: Option<UnreadableReason>,
    koto_state: Option<String>,
    mark: Option<String>,
}

impl<T> Fact<T> {
    /// A fact holding `value`, recorded at `recorded_at`, read from `source`.
    pub fn value(value: T, recorded_at: Timestamp, source: Source) -> Fact<T> {
        Fact {
            value: Some(value),
            recorded_at: Some(recorded_at),
            list_time: false,
            source,
            absent: None,
            unreadable: None,
            koto_state: None,
            mark: None,
        }
    }

    /// A null fact koto holds no answer for, with the source that was read.
    pub fn absent(reason: AbsentReason, source: Source) -> Fact<T> {
        Fact {
            value: None,
            recorded_at: None,
            list_time: false,
            source,
            absent: Some(reason),
            unreadable: None,
            koto_state: None,
            mark: None,
        }
    }

    /// A null fact that couldn't be read, with the source that was tried.
    pub fn unreadable(reason: UnreadableReason, source: Source) -> Fact<T> {
        Fact {
            value: None,
            recorded_at: None,
            list_time: false,
            source,
            absent: None,
            unreadable: Some(reason),
            koto_state: None,
            mark: None,
        }
    }

    /// The value, when the fact holds one.
    pub fn get(&self) -> Option<&T> {
        self.value.as_ref()
    }

    /// When the value was recorded.
    pub fn recorded_at(&self) -> Option<&Timestamp> {
        self.recorded_at.as_ref()
    }

    /// What the fact was read from.
    pub fn source(&self) -> Source {
        self.source
    }

    /// Why the fact is null, when koto holds no answer.
    pub fn absent_reason(&self) -> Option<AbsentReason> {
        self.absent
    }

    /// Why the fact is null, when it couldn't be read.
    pub fn unreadable_reason(&self) -> Option<UnreadableReason> {
        self.unreadable
    }
}

/// The document `shirabe dashboard --session <name>` prints.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct SessionDoc {
    pub schema_version: SchemaVersion,
    pub schema_revision: SchemaRevision,
    pub kind: SessionKind,
    pub read_at: Timestamp,
    pub change_token: String,
    pub host: String,
    pub store: Store,
    pub visibility: EnvelopeVisibility,
    pub complete: bool,
    pub sessions_not_read: u64,
    pub incomplete_reasons: Vec<IncompleteReason>,
    pub session: SessionSection,
}

/// One koto session's section.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct SessionSection {
    pub name: String,
    pub visibility: Visibility,
    pub template: Fact<String>,
    pub state: Fact<String>,
    pub last_write: Fact<Timestamp>,
    pub dispatcher: Fact<String>,
    pub assistant_session_id: Fact<String>,
    pub documents: Fact<Vec<DocumentEntry>>,
    pub pull_requests: Fact<Vec<PrEntry>>,
}

impl SessionSection {
    /// Whether any fact of the section, or of an entry in its lists, is
    /// unreadable.
    pub fn has_unreadable(&self) -> bool {
        let top = self.template.unreadable.is_some()
            || self.state.unreadable.is_some()
            || self.last_write.unreadable.is_some()
            || self.dispatcher.unreadable.is_some()
            || self.assistant_session_id.unreadable.is_some()
            || self.documents.unreadable.is_some()
            || self.pull_requests.unreadable.is_some();
        let docs = self.documents.get().is_some_and(|d| {
            d.iter().any(|e| {
                e.path.unreadable.is_some()
                    || e.kind.unreadable.is_some()
                    || e.status.unreadable.is_some()
            })
        });
        let prs = self.pull_requests.get().is_some_and(|p| {
            p.iter().any(|e| {
                e.link.unreadable.is_some()
                    || e.verified_head.unreadable.is_some()
                    || e.merged.unreadable.is_some()
            })
        });
        top || docs || prs
    }
}

/// A document a session's produced keys name.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct DocumentEntry {
    pub path: Fact<String>,
    pub kind: Fact<DocumentKind>,
    pub status: Fact<String>,
    pub path_reduced: bool,
    pub source_key: ProducedKey,
    pub relation: Relation,
}

/// A pull request a session's produced keys name.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct PrEntry {
    pub link: Fact<String>,
    pub verified_head: Fact<String>,
    pub merged: Fact<bool>,
    pub source_key: ProducedKey,
}

/// The document every non-zero exit prints under `--json`.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct ErrorDoc {
    pub schema_version: SchemaVersion,
    pub schema_revision: SchemaRevision,
    pub kind: ErrorKind,
    pub read_at: Timestamp,
    pub visibility: EnvelopeVisibility,
    pub code: ErrorCode,
    pub message: String,
}

/// Any document the dashboard prints, before redaction.
#[derive(Debug, Clone, PartialEq)]
pub enum Document {
    Session(Box<SessionDoc>),
    Error(ErrorDoc),
}

impl Serialize for Document {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        match self {
            Document::Session(doc) => doc.serialize(serializer),
            Document::Error(doc) => doc.serialize(serializer),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ts() -> Timestamp {
        Timestamp::parse("2026-11-01T09:00:00.000Z").unwrap()
    }

    fn keys(v: &serde_json::Value) -> Vec<String> {
        v.as_object().unwrap().keys().cloned().collect()
    }

    #[test]
    fn a_fact_writes_its_eight_keys_in_order_whatever_it_holds() {
        let facts = [
            serde_json::to_string(&Fact::value("x".to_string(), ts(), Source::SessionLog)).unwrap(),
            serde_json::to_string(&Fact::<String>::absent(
                AbsentReason::NotRecorded,
                Source::SessionLog,
            ))
            .unwrap(),
            serde_json::to_string(&Fact::<String>::unreadable(
                UnreadableReason::LogMissing,
                Source::SessionLog,
            ))
            .unwrap(),
        ];
        assert_eq!(
            facts[0],
            r#"{"value":"x","recorded_at":"2026-11-01T09:00:00Z","list_time":false,"source":"the session's own log","absent":null,"unreadable":null,"koto_state":null,"mark":null}"#
        );
        assert_eq!(
            facts[1],
            r#"{"value":null,"recorded_at":null,"list_time":false,"source":"the session's own log","absent":"not recorded","unreadable":null,"koto_state":null,"mark":null}"#
        );
        assert_eq!(
            facts[2],
            r#"{"value":null,"recorded_at":null,"list_time":false,"source":"the session's own log","absent":null,"unreadable":"log missing","koto_state":null,"mark":null}"#
        );
    }

    #[test]
    fn the_error_document_writes_its_seven_keys_in_order() {
        let doc = ErrorDoc {
            schema_version: SchemaVersion,
            schema_revision: SchemaRevision,
            kind: ErrorKind,
            read_at: ts(),
            visibility: EnvelopeVisibility::Full,
            code: ErrorCode::Usage,
            message: "m".into(),
        };
        let v = serde_json::to_value(&doc).unwrap();
        // serde_json's map sorts keys, so read the order from the text.
        let text = serde_json::to_string(&doc).unwrap();
        assert!(text.starts_with(
            r#"{"schema_version":"shirabe-dashboard/v1","schema_revision":1,"kind":"error","read_at":"#
        ));
        let mut want = vec![
            "schema_version",
            "schema_revision",
            "kind",
            "read_at",
            "visibility",
            "code",
            "message",
        ];
        want.sort();
        assert_eq!(keys(&v), want);
    }
}
