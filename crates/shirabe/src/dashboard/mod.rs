//! `shirabe dashboard`: one read of koto's store, printed as a dated,
//! sourced document.
//!
//! Step 1 reads one session: `shirabe dashboard --session <name> --json`
//! prints a `session` document whose every fact carries the time of the
//! record it comes from and that record's source, a `change_token` over
//! the bytes the read consumed, and `complete: false` with `changed during
//! read` when an input moved while the document was assembled. A run that
//! can't produce one prints an `error` document instead. The reference page
//! is `docs/guides/dashboard-document.md`.
//!
//! The run is: check the name (before any file is opened), find the store,
//! read through [`crate::koto_store::StoreReader`], assemble, recheck every
//! input, redact (always `full` in Step 1), render.

pub mod assemble;
pub mod error;
pub mod ledger;
pub mod model;
pub mod redact;
pub mod render_json;
pub mod schema;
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
use error::DashboardError;
use model::{Document, SchemaRevision, SchemaVersion, SessionDoc, SessionKind};
use redact::{redact, Published, RedactionMode};
use schema::{EnvelopeVisibility, IncompleteReason, Kind, Store};
use time::Timestamp;

/// `shirabe dashboard`'s arguments.
#[derive(clap::Args, Debug, Clone, Default)]
pub struct DashboardArgs {
    /// The koto session to read, by its exact name.
    #[arg(long, value_name = "NAME")]
    pub session: Option<String>,
    /// Print the document as JSON (one line, then a newline).
    #[arg(long)]
    pub json: bool,
}

/// Whether this process was invoked as `shirabe dashboard ...`.
pub fn invoked() -> bool {
    std::env::args_os().nth(1).is_some_and(|a| a == "dashboard")
}

/// Whether a raw command line asks for JSON, read without the parser, so a
/// line the parser refused still gets its error as a document.
fn asks_for_json(args: &[OsString]) -> bool {
    args.iter().skip(2).any(|a| {
        a.to_str()
            .is_some_and(|s| s == "--json" || s.starts_with("--json="))
    })
}

/// A command line the parser refused, for `shirabe dashboard`: exit 2, a
/// short stderr line, and under `--json` the usage error document on stdout.
/// Neither repeats any argument, so a mistyped name never echoes back.
pub fn usage_failure() -> ExitCode {
    let args: Vec<OsString> = std::env::args_os().collect();
    let req = Request {
        session: None,
        json: asks_for_json(&args),
    };
    let outcome = finish(&req, Err(DashboardError::usage()), Timestamp::now());
    emit(outcome)
}

/// One run's request, as the parser left it.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Request {
    pub session: Option<String>,
    pub json: bool,
}

impl From<&DashboardArgs> for Request {
    fn from(args: &DashboardArgs) -> Request {
        Request {
            session: args.session.clone(),
            json: args.json,
        }
    }
}

/// What a run produced, before it is written.
pub struct Outcome {
    /// The exit code.
    pub exit: u8,
    /// The bytes for stdout.
    pub stdout: Vec<u8>,
    /// The lines for stderr.
    pub stderr: Vec<String>,
    /// The document that was published, when one was.
    pub published: Option<Published>,
}

/// Run `shirabe dashboard` from the command line.
pub fn run(args: &DashboardArgs) -> ExitCode {
    let outcome = run_in(&KotoEnv::from_process(), &Request::from(args), &mut || {});
    emit(outcome)
}

/// Write an outcome. A failed stdout write exits 1 with a stderr line.
fn emit(outcome: Outcome) -> ExitCode {
    if !outcome.stdout.is_empty() {
        let mut out = std::io::stdout().lock();
        if out
            .write_all(&outcome.stdout)
            .and_then(|()| out.flush())
            .is_err()
        {
            eprintln!("shirabe dashboard: the document couldn't be written to stdout");
            return ExitCode::from(1);
        }
    }
    for line in &outcome.stderr {
        eprintln!("{line}");
    }
    ExitCode::from(outcome.exit)
}

/// The run over the real store under `env`, with `hook` called after the
/// document is assembled and before every input is rechecked. Tests use
/// the hook to change the store in that window.
#[doc(hidden)]
pub fn run_in(env: &KotoEnv, req: &Request, hook: &mut dyn FnMut()) -> Outcome {
    let read_at = Timestamp::now();
    let name = match checked_name(req) {
        Ok(name) => name,
        Err(e) => return finish(req, Err(e), read_at),
    };
    let located = match locate_store(env) {
        Ok(located) => located,
        Err(e) => {
            return finish(
                req,
                Err(DashboardError::store_unreadable(e.phrase())),
                read_at,
            )
        }
    };
    let access = ProductionAccess::new(&located.sessions_dir);
    finish(req, read(&name, &located, &access, hook), read_at)
}

/// The run over `access` (the stand-in in tests) for a store already
/// located. The name check still comes first.
#[doc(hidden)]
pub fn run_with_access<A: FileAccess>(
    req: &Request,
    located: &LocatedStore,
    access: A,
    hook: &mut dyn FnMut(),
) -> Outcome {
    let read_at = Timestamp::now();
    let result = checked_name(req).and_then(|name| read(&name, located, &access, hook));
    finish(req, result, read_at)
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

/// Read session `name` through `access` and build its document.
fn read<A: FileAccess>(
    name: &SessionName,
    located: &LocatedStore,
    access: &A,
    hook: &mut dyn FnMut(),
) -> Result<Document, DashboardError> {
    let reader = KotoReader::new(access);
    let host = MachineCheck {
        machine_name: &located.machine_name,
        mirror: located.mirror,
    };
    let section = assemble_section(&reader, name, &host)?;
    hook();
    let changed = reader.recheck();
    let mut incomplete = Vec::new();
    if changed {
        incomplete.push(IncompleteReason::ChangedDuringRead);
    }
    if section.has_unreadable() {
        incomplete.push(IncompleteReason::Unreadable);
    }
    let change_token = reader.ledger().change_token(
        Kind::Session.as_str(),
        &[
            ("session", name.as_str()),
            ("mode", RedactionMode::Full.as_str()),
        ],
    );
    Ok(Document::Session(Box::new(SessionDoc {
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
    })))
}

/// Turn a run's result into what it prints. A session document goes to
/// stdout with exit 0. An error goes to stderr as one line, and under
/// `--json` to stdout as its document too.
///
/// Without `--json`, Step 1 prints the same JSON: the human view arrives
/// with Step 2, and until then the flag only changes how errors print.
fn finish(req: &Request, result: Result<Document, DashboardError>, read_at: Timestamp) -> Outcome {
    match result {
        Ok(mut doc) => {
            if let Document::Session(s) = &mut doc {
                s.read_at = read_at;
            }
            let published = redact(doc, RedactionMode::Full);
            match render_json::to_bytes(&published) {
                Ok(stdout) => Outcome {
                    exit: 0,
                    stdout,
                    stderr: Vec::new(),
                    published: Some(published),
                },
                Err(_) => finish(
                    req,
                    Err(DashboardError::internal(
                        "the document couldn't be rendered",
                    )),
                    read_at,
                ),
            }
        }
        Err(e) => {
            let stderr = vec![e.stderr_line()];
            let exit = e.code.exit();
            if !req.json {
                return Outcome {
                    exit,
                    stdout: Vec::new(),
                    stderr,
                    published: None,
                };
            }
            let published = redact(e.document(read_at), RedactionMode::Full);
            let stdout = render_json::to_bytes(&published).unwrap_or_default();
            Outcome {
                exit,
                stdout,
                stderr,
                published: Some(published),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn json_is_found_in_a_raw_line_after_the_subcommand() {
        let line = |v: &[&str]| v.iter().map(OsString::from).collect::<Vec<_>>();
        assert!(asks_for_json(&line(&[
            "shirabe",
            "dashboard",
            "--json",
            "x"
        ])));
        assert!(asks_for_json(&line(&["shirabe", "dashboard", "--json=1"])));
        assert!(!asks_for_json(&line(&[
            "shirabe",
            "dashboard",
            "--session"
        ])));
        assert!(!asks_for_json(&line(&["shirabe", "--json"])));
    }

    #[test]
    fn a_name_that_fails_a_check_is_unknown_before_any_read() {
        for raw in ["../x", "anchor-abc", "my-stock-session", "a/b", ".", ""] {
            let req = Request {
                session: Some(raw.into()),
                json: true,
            };
            let e = checked_name(&req).unwrap_err();
            assert_eq!(e.code, schema::ErrorCode::UnknownName, "{raw}");
        }
        let req = Request {
            session: None,
            json: true,
        };
        assert_eq!(
            checked_name(&req).unwrap_err().code,
            schema::ErrorCode::Usage
        );
    }
}
