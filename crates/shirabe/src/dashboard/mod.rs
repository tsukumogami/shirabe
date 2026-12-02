//! `shirabe dashboard`: one read of koto's store, printed as a dated,
//! sourced document.
//!
//! `shirabe dashboard --session <name>` prints one session for a person,
//! every value with its age and, under `--sources`, its source; `--json`
//! prints it as a `session` document whose every fact carries the time of
//! the record it comes from and that record's source, a `change_token` over
//! the bytes the read consumed, and `complete: false` with `changed during
//! read` when an input moved while the document was assembled. `--public`
//! prints only a session the two visibility lists classify as public, with
//! anything that would leak a non-public row withheld. A run that can't
//! produce a session prints an `error` document instead. The reference page
//! is `docs/guides/dashboard-document.md`.
//!
//! The run is: check the name (before any file is opened), load the
//! visibility lists, find the store, read through
//! [`crate::koto_store::StoreReader`], assemble, classify, recheck the
//! inputs the mode's document depends on, redact once, render.

pub mod assemble;
pub mod error;
pub mod ledger;
pub mod model;
pub mod redact;
pub mod render_human;
pub mod render_json;
pub mod schema;
pub mod text;
pub mod time;
pub mod visibility;

use std::ffi::OsString;
use std::io::Write;
use std::process::ExitCode;

use crate::koto_store::{
    locate_store, FileAccess, KotoEnv, KotoReader, LocatedStore, ProductionAccess, SessionName,
    StoreReader,
};
use crate::seat::is_seat_shaped;

use assemble::{assemble_section, MachineCheck};
use error::{stderr_line_for, DashboardError};
use ledger::{digest, hex};
use model::{Document, SchemaRevision, SchemaVersion, SessionDoc, SessionKind};
use redact::{dispatcher_shown, redact, DispatcherClass, Published, RedactInputs, RedactionMode};
use render_human::HumanOptions;
use schema::{EnvelopeVisibility, IncompleteReason, Kind, Store, Visibility};
use time::Timestamp;
use visibility::{ConfigEnv, ListSource, VisibilityLists};

/// `shirabe dashboard`'s arguments.
#[derive(clap::Args, Debug, Clone, Default)]
pub struct DashboardArgs {
    /// The koto session to read, by its exact name.
    #[arg(long, value_name = "NAME")]
    pub session: Option<String>,
    /// Print the document as JSON (one line, then a newline).
    #[arg(long)]
    pub json: bool,
    /// Show each fact's source beside its age. The JSON document always
    /// carries it.
    #[arg(long)]
    pub sources: bool,
    /// Print only a session the visibility lists classify as public, with
    /// what would leak a non-public one withheld.
    #[arg(long)]
    pub public: bool,
}

/// Whether this process was invoked as `shirabe dashboard ...`.
pub fn invoked() -> bool {
    std::env::args_os().nth(1).is_some_and(|a| a == "dashboard")
}

/// Whether a raw command line holds `flag` after the subcommand, read
/// without the parser, so a line the parser refused still gets its error in
/// the form it asked for.
fn asks_for(args: &[OsString], flag: &str) -> bool {
    args.iter().skip(2).any(|a| {
        a.to_str().is_some_and(|s| {
            s == flag
                || s.strip_prefix(flag)
                    .is_some_and(|rest| rest.starts_with('='))
        })
    })
}

/// A command line the parser refused, for `shirabe dashboard`: exit 2, a
/// short stderr line, and under `--json` the usage error document on stdout
/// (`public` under `--public`). Neither repeats any argument, so a mistyped
/// name never echoes back.
pub fn usage_failure() -> ExitCode {
    let args: Vec<OsString> = std::env::args_os().collect();
    let req = Request {
        session: None,
        json: asks_for(&args, "--json"),
        sources: false,
        public: asks_for(&args, "--public"),
    };
    let outcome = finish(
        &req,
        &RedactInputs::default(),
        Vec::new(),
        Err(DashboardError::usage()),
        Timestamp::now(),
    );
    emit(outcome)
}

/// One run's request, as the parser left it.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Request {
    pub session: Option<String>,
    pub json: bool,
    pub sources: bool,
    pub public: bool,
}

impl Request {
    /// The redaction mode the request asks for.
    pub fn mode(&self) -> RedactionMode {
        if self.public {
            RedactionMode::Public
        } else {
            RedactionMode::Full
        }
    }
}

impl From<&DashboardArgs> for Request {
    fn from(args: &DashboardArgs) -> Request {
        Request {
            session: args.session.clone(),
            json: args.json,
            sources: args.sources,
            public: args.public,
        }
    }
}

/// What a run produced, before it is written.
pub struct Outcome {
    /// The exit code.
    pub exit: u8,
    /// The bytes for stdout.
    pub stdout: Vec<u8>,
    /// The lines for stderr: the lists' diagnostics, then the error's.
    pub stderr: Vec<String>,
    /// The document the run published. Every run publishes exactly one.
    pub published: Option<Published>,
}

/// Run `shirabe dashboard` from the command line.
pub fn run(args: &DashboardArgs) -> ExitCode {
    let lists = ListSource::from_env(&ConfigEnv::from_process());
    let outcome = run_in(
        &KotoEnv::from_process(),
        &lists,
        &Request::from(args),
        &mut || {},
    );
    emit(outcome)
}

/// The one stderr line of a failed stdout write.
pub const WRITE_FAILED: &str = "shirabe dashboard: the document couldn't be written to stdout";

/// Write an outcome. A failed stdout write (a full device, a closed pipe)
/// exits 1 with that one stderr line in place of the run's own.
fn emit(outcome: Outcome) -> ExitCode {
    if !outcome.stdout.is_empty() {
        let mut out = std::io::stdout().lock();
        if out
            .write_all(&outcome.stdout)
            .and_then(|()| out.flush())
            .is_err()
        {
            eprintln!("{WRITE_FAILED}");
            return ExitCode::from(1);
        }
    }
    for line in &outcome.stderr {
        eprintln!("{line}");
    }
    ExitCode::from(outcome.exit)
}

/// The run over the real store under `env`, with the lists from `lists`
/// and `hook` called after the document is assembled and before its inputs
/// are rechecked. Tests use the hook to change the store in that window.
#[doc(hidden)]
pub fn run_in(env: &KotoEnv, lists: &ListSource, req: &Request, hook: &mut dyn FnMut()) -> Outcome {
    let read_at = Timestamp::now();
    let name = match checked_name(req) {
        Ok(name) => name,
        Err(e) => return finish(req, &RedactInputs::default(), Vec::new(), Err(e), read_at),
    };
    let (lists, diagnostics) = load_lists(lists);
    let located = match locate_store(env) {
        Ok(located) => located,
        Err(e) => {
            let e = DashboardError::store_unreadable(e.phrase());
            return finish(req, &inputs(lists), diagnostics, Err(e), read_at);
        }
    };
    let access = ProductionAccess::new(&located.sessions_dir);
    let result = read(&name, &located, &access, lists, req.mode(), hook);
    finish_read(req, diagnostics, result, read_at)
}

/// The run over `access` (the stand-in in tests) for a store already
/// located, read at `read_at`. The name check still comes first.
#[doc(hidden)]
pub fn run_with_access<A: FileAccess>(
    req: &Request,
    located: &LocatedStore,
    lists: &ListSource,
    access: A,
    hook: &mut dyn FnMut(),
    read_at: Timestamp,
) -> Outcome {
    let name = match checked_name(req) {
        Ok(name) => name,
        Err(e) => return finish(req, &RedactInputs::default(), Vec::new(), Err(e), read_at),
    };
    let (lists, diagnostics) = load_lists(lists);
    let result = read(&name, located, &access, lists, req.mode(), hook);
    finish_read(req, diagnostics, result, read_at)
}

/// Load the lists once, with their diagnostics as stderr lines.
fn load_lists(source: &ListSource) -> (VisibilityLists, Vec<String>) {
    let loaded = source.load();
    let lines = loaded.diagnostics.iter().map(|d| d.stderr_line()).collect();
    (loaded.lists, lines)
}

/// Redaction inputs that hold only the lists, for a run with no session.
fn inputs(lists: VisibilityLists) -> RedactInputs {
    RedactInputs {
        lists,
        ..RedactInputs::default()
    }
}

/// The requested name, when it passes every check made before a file is
/// opened: present, koto's session-name rule (one path component), and
/// the shape of a seat's session (not an anchor, not a hand-named one).
fn checked_name(req: &Request) -> Result<SessionName, DashboardError> {
    let Some(raw) = req.session.as_deref() else {
        return Err(DashboardError::usage());
    };
    SessionName::new(raw)
        .filter(|n| is_seat_shaped(n.as_str()))
        .ok_or_else(|| DashboardError::unknown_name(raw))
}

/// A finished read: the document as assembled, and what `redact` needs
/// besides it.
struct ReadDoc {
    doc: Document,
    inputs: RedactInputs,
}

/// Read session `name` through `access` and build its document.
///
/// Assembly withholds nothing. The read classifies the session and its
/// dispatcher from the lists, and, when `mode` won't show the dispatcher,
/// leaves the dispatcher's files out of the recheck and the token, since
/// the document `redact` prints doesn't depend on them.
fn read<A: FileAccess>(
    name: &SessionName,
    located: &LocatedStore,
    access: &A,
    lists: VisibilityLists,
    mode: RedactionMode,
    hook: &mut dyn FnMut(),
) -> Result<ReadDoc, (DashboardError, VisibilityLists)> {
    let reader = KotoReader::new(access);
    let host = MachineCheck {
        machine_name: &located.machine_name,
        mirror: located.mirror,
    };
    let assembled = match assemble_section(&reader, name, &host) {
        Ok(a) => a,
        Err(e) => return Err((e, lists)),
    };
    let mut section = assembled.section;
    section.visibility = lists.classify(&assembled.mentions);
    let dispatcher = assembled.dispatcher.map(|d| DispatcherClass {
        class: match &d.mentions {
            Some(m) => lists.classify(m),
            None => Visibility::Unknown,
        },
        name: d.name.as_str().to_string(),
        row_values: d.row_values,
    });
    // The dispatcher whose files the document won't show; they leave the
    // public recheck and token. A session dispatched by itself keeps its
    // own files.
    let hidden = dispatcher
        .as_ref()
        .filter(|d| !dispatcher_shown(mode, d.class) && d.name != name.as_str())
        .map(|d| d.name.as_str());
    let keep = |e: &ledger::Entry| hidden.is_none_or(|h| !e.in_session(h));

    hook();
    let changed = reader.recheck_where(&keep);
    let ledger = reader.ledger();
    let mut incomplete = Vec::new();
    if changed {
        incomplete.push(IncompleteReason::ChangedDuringRead);
    }
    if section.has_unreadable() {
        incomplete.push(IncompleteReason::Unreadable);
    }
    let change_token = match mode {
        RedactionMode::Full => {
            let lists_hash = hex(&digest(lists.normalized_text().as_bytes()));
            ledger.change_token(
                Kind::Session.as_str(),
                &[
                    ("session", name.as_str()),
                    ("mode", mode.as_str()),
                    ("lists", &lists_hash),
                ],
            )
        }
        RedactionMode::Public => {
            let shown = match &dispatcher {
                None => "none",
                Some(d) if dispatcher_shown(mode, d.class) => "shown",
                Some(_) => "withheld",
            };
            ledger.retain(keep).change_token(
                Kind::Session.as_str(),
                &[
                    ("session", name.as_str()),
                    ("mode", mode.as_str()),
                    ("visibility", section.visibility.as_str()),
                    ("dispatcher", shown),
                ],
            )
        }
    };
    let doc = Document::Session(Box::new(SessionDoc {
        schema_version: SchemaVersion,
        schema_revision: SchemaRevision,
        kind: SessionKind,
        read_at: Timestamp::now(),
        change_token,
        host: located.host_id.clone(),
        store: if located.mirror {
            Store::LocalMirror
        } else {
            Store::Local
        },
        visibility: EnvelopeVisibility::Full,
        complete: incomplete.is_empty(),
        sessions_not_read: 0,
        incomplete_reasons: incomplete,
        session: section,
    }));
    Ok(ReadDoc {
        doc,
        inputs: RedactInputs {
            lists,
            dispatcher,
            touched: ledger.sessions(),
        },
    })
}

fn finish_read(
    req: &Request,
    diagnostics: Vec<String>,
    result: Result<ReadDoc, (DashboardError, VisibilityLists)>,
    read_at: Timestamp,
) -> Outcome {
    match result {
        Ok(r) => finish(req, &r.inputs, diagnostics, Ok(r.doc), read_at),
        Err((e, lists)) => finish(req, &inputs(lists), diagnostics, Err(e), read_at),
    }
}

/// Turn a run's result into what it prints, through exactly one `redact`.
///
/// A published session document goes to stdout with exit 0: as JSON under
/// `--json`, for a person otherwise. A published error document (an error
/// the run met, or under `--public` a session that isn't public) exits with
/// its code and writes its message to stderr as one line, and under
/// `--json` its document to stdout too.
fn finish(
    req: &Request,
    inputs: &RedactInputs,
    mut stderr: Vec<String>,
    result: Result<Document, DashboardError>,
    read_at: Timestamp,
) -> Outcome {
    let mut doc = match result {
        Ok(doc) => doc,
        Err(e) => e.document(read_at),
    };
    if let Document::Session(s) = &mut doc {
        s.read_at = read_at;
    }
    let published = redact(doc, req.mode(), inputs);
    let (exit, error) = match published.document() {
        Document::Session(_) => (0, None),
        Document::Error(e) => (e.code.exit(), Some(stderr_line_for(&e.message))),
    };
    stderr.extend(error.clone());
    let stdout = if req.json {
        render_json::to_bytes(&published)
    } else if error.is_none() {
        Ok(render_human::render(
            &published,
            HumanOptions {
                sources: req.sources,
            },
        )
        .into_bytes())
    } else {
        Ok(Vec::new())
    };
    match stdout {
        Ok(stdout) => Outcome {
            exit,
            stdout,
            stderr,
            published: Some(published),
        },
        Err(_) => {
            stderr
                .push(DashboardError::internal("the document couldn't be rendered").stderr_line());
            Outcome {
                exit: schema::ErrorCode::Internal.exit(),
                stdout: Vec::new(),
                stderr,
                published: Some(published),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(v: &[&str]) -> Vec<OsString> {
        v.iter().map(OsString::from).collect()
    }

    #[test]
    fn flags_are_found_in_a_raw_line_after_the_subcommand() {
        assert!(asks_for(
            &line(&["shirabe", "dashboard", "--json", "x"]),
            "--json"
        ));
        assert!(asks_for(
            &line(&["shirabe", "dashboard", "--json=1"]),
            "--json"
        ));
        assert!(!asks_for(
            &line(&["shirabe", "dashboard", "--session"]),
            "--json"
        ));
        assert!(!asks_for(&line(&["shirabe", "--json"]), "--json"));
        assert!(!asks_for(
            &line(&["shirabe", "dashboard", "--jsonx"]),
            "--json"
        ));
        assert!(asks_for(
            &line(&["shirabe", "dashboard", "--x", "--public"]),
            "--public"
        ));
    }

    #[test]
    fn a_name_that_fails_a_check_is_unknown_before_any_read() {
        for raw in ["../x", "anchor-abc", "my-stock-session", "a/b", ".", ""] {
            let req = Request {
                session: Some(raw.into()),
                json: true,
                ..Request::default()
            };
            let e = checked_name(&req).unwrap_err();
            assert_eq!(e.code, schema::ErrorCode::UnknownName, "{raw}");
        }
        let req = Request {
            json: true,
            ..Request::default()
        };
        assert_eq!(
            checked_name(&req).unwrap_err().code,
            schema::ErrorCode::Usage
        );
    }
}
