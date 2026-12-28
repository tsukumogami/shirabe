//! `shirabe fault-report`: note a fault in shirabe while working, and find,
//! read, edit or delete the note later. Sessions reach it through
//! `scripts/fault-report.sh`.
//!
//! The rules live in `shirabe::fault_report`; this file reads the arguments,
//! finds out who asks, and prints. A text comes from standard input and goes
//! to standard output, never into an argument, a message or koto, which is
//! only read here. Exit codes are [`Fault::exit`]'s: 0 done, 1 refused by a
//! rule, 2 usage, 3 busy, 5 a fault in reporting itself.

use std::cell::RefCell;
use std::collections::HashMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::time::Instant;

use clap::Subcommand;
use serde_json::Value;

use shirabe::dashboard::time::Timestamp;
use shirabe::fault_report::asks::{self, Runs, Starters};
use shirabe::fault_report::record::{
    id_ok, missing, root_from, Certainty, Held, Origin, Place, Private, Record, Store,
};
use shirabe::fault_report::settings::{self, session_name_ok, Delegate, Named, Person, Repo, Task};
use shirabe::fault_report::sums::{self, Sums};
use shirabe::fault_report::text::{Text, MAX_BYTES};
use shirabe::fault_report::Fault;

use crate::question::{koto, run_mode, session, RunMode};

/// What `scripts/fault-report.sh` and this program agree on: the verbs, their
/// arguments and the exit codes. Raised when one is added, so that a script
/// never talks to a program that is too old for it. A script also accepts a
/// higher number: what an older one uses is never changed or taken away.
const CONTRACT: u32 = 1;

const HELP: &str = "\
shirabe fault-report: note a fault in shirabe, and look after what was noted.
A text is read from standard input. Nothing is sent anywhere.

  note [--private] --run <run> --task <never|ask|always|none>
                       keep one line; --task is what the written task says.
                       In a terminal of your own --run can be left out
  lines --run <run>    print the lines noted for a run
  drop <id>            remove a line that is dealt with
  list                 list what is kept, without its text
  show <id>            print a text
  edit <id>            replace a text
  delete <id>          delete an entry
  not-private <id>     put an unsure private finding among the ordinary ones,
                       in a terminal of your own
  contract             print the number the calling script checks
  help                 print this

list, show, edit and delete say for whom they act: nothing in a terminal of
your own; in a session --as person, or --as delegate --session <name>.
Exits 0 done, 1 refused by a rule, 2 usage, 3 busy, 5 a fault in reporting.
";

#[derive(clap::Args)]
#[command(disable_help_subcommand = true, override_help = HELP)]
pub struct Args {
    /// The folder of the plugin in use.
    #[arg(long, global = true, value_name = "DIR")]
    plugin: Option<PathBuf>,
    #[command(subcommand)]
    verb: Verb,
}

#[derive(Subcommand)]
enum Verb {
    #[command(override_help = HELP)]
    Note {
        #[arg(long)]
        private: bool,
        #[arg(long)]
        run: Option<String>,
        #[arg(long)]
        task: Option<std::ffi::OsString>,
    },
    #[command(override_help = HELP)]
    Lines {
        #[arg(long)]
        run: String,
    },
    #[command(override_help = HELP)]
    Drop { id: String },
    #[command(override_help = HELP)]
    List {
        #[command(flatten)]
        acting: Acting,
    },
    #[command(override_help = HELP)]
    Show {
        id: String,
        #[command(flatten)]
        acting: Acting,
    },
    #[command(override_help = HELP)]
    Edit {
        id: String,
        #[command(flatten)]
        acting: Acting,
    },
    #[command(override_help = HELP)]
    Delete {
        id: String,
        #[command(flatten)]
        acting: Acting,
    },
    #[command(override_help = HELP)]
    NotPrivate { id: String },
    #[command(override_help = HELP)]
    Contract,
    #[command(override_help = HELP)]
    Help,
}

/// For whom a command acts.
#[derive(clap::Args)]
struct Acting {
    #[arg(long = "as")]
    role: Option<String>,
    #[arg(long)]
    session: Option<String>,
}

/// Whether this process was invoked as `shirabe fault-report ...`.
pub fn invoked() -> bool {
    std::env::args_os()
        .nth(1)
        .is_some_and(|a| a == "fault-report")
}

/// The answer to arguments clap refused. What it says about them would repeat
/// them, and somebody may have put a report's text there.
pub fn usage_failure() -> ExitCode {
    fail(&Fault::usage(
        "the arguments aren't right; `shirabe fault-report help` lists them",
    ))
}

pub fn run(args: Args) -> ExitCode {
    // A panic's own message can quote what the program was working on.
    std::panic::set_hook(Box::new(|_| {
        say("a fault in shirabe itself stopped this command");
        std::process::exit(5);
    }));
    #[cfg(debug_assertions)]
    if let Ok(message) = std::env::var("SHIRABE_FAULT_REPORT_TEST_PANIC") {
        panic!("{message}");
    }
    let plugin = args.plugin.as_deref();
    let done = match args.verb {
        Verb::Contract => print(&format!("{CONTRACT}\n")),
        Verb::Help => print(HELP),
        Verb::Note { private, run, task } => note(plugin, private, run, task),
        Verb::Lines { run } => lines(&run),
        Verb::Drop { id } => drop_line(&id),
        Verb::List { acting } => list(&acting),
        Verb::Show { id, acting } => show(&id, &acting),
        Verb::Edit { id, acting } => edit(&id, &acting),
        Verb::Delete { id, acting } => delete(&id, &acting),
        Verb::NotPrivate { id } => not_private(plugin, &id),
    };
    match done {
        Ok(()) => ExitCode::SUCCESS,
        Err(fault) => fail(&fault),
    }
}

fn fail(fault: &Fault) -> ExitCode {
    say(&fault.to_string());
    ExitCode::from(fault.exit())
}

/// One line on standard error. A closed one is no reason to stop.
fn say(line: &str) {
    let _ = writeln!(std::io::stderr(), "shirabe fault-report: {line}");
}

fn print(text: &str) -> Result<(), Fault> {
    let mut out = std::io::stdout().lock();
    match out.write_all(text.as_bytes()).and_then(|()| out.flush()) {
        Err(e) if e.kind() != std::io::ErrorKind::BrokenPipe => {
            Err(Fault::broken("the answer couldn't be printed"))
        }
        _ => Ok(()),
    }
}

/// Whether `c` leaves nothing to see or turns the reading order around: the
/// characters Unicode ignores by default when it shows a text, and with them
/// the line and paragraph separators, the blank Braille pattern and the marks
/// around annotations.
fn hidden_character(c: char) -> bool {
    matches!(
        c,
        '\u{ad}'
            | '\u{34f}'
            | '\u{61c}'
            | '\u{115f}'..='\u{1160}'
            | '\u{17b4}'..='\u{17b5}'
            | '\u{180b}'..='\u{180f}'
            | '\u{200b}'..='\u{200f}'
            | '\u{2028}'..='\u{202e}'
            | '\u{2060}'..='\u{206f}'
            | '\u{2800}'
            | '\u{3164}'
            | '\u{fe00}'..='\u{fe0f}'
            | '\u{feff}'
            | '\u{ffa0}'
            | '\u{fff0}'..='\u{fffb}'
            | '\u{1bca0}'..='\u{1bca3}'
            | '\u{1d173}'..='\u{1d17a}'
            | '\u{e0000}'..='\u{e0fff}'
    )
}

/// A text for a terminal: what would steer one, and every
/// [`hidden_character`], is shown as its code.
fn shown(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        let steers = c.is_control() && c != '\n' && c != '\t';
        if steers || hidden_character(c) {
            out.extend(c.escape_unicode());
        } else {
            out.push(c);
        }
    }
    out
}

/// [`shown`] for a value that belongs in one line.
fn field(text: &str) -> String {
    shown(text).replace(['\n', '\t'], " ")
}

fn read_text() -> Result<Text, Fault> {
    let mut bytes = Vec::new();
    std::io::stdin()
        .lock()
        .take(MAX_BYTES as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| Fault::broken("the text couldn't be read from standard input"))?;
    Text::parse(&bytes)
}

// ---------------------------------------------------------------------------
// The machine around it

fn home() -> Result<PathBuf, Fault> {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .filter(|h| h.is_absolute())
        .ok_or_else(|| Fault::refused("HOME names no folder, so your setting can't be read"))
}

fn store() -> Result<Store, Fault> {
    let state = std::env::var_os("XDG_STATE_HOME");
    let home = std::env::var_os("HOME");
    root_from(state.as_deref(), home.as_deref()).map(Store::new)
}

fn now() -> i64 {
    Timestamp::now().unix_seconds()
}

/// Whether a harness session runs this, by the variable that names it.
fn in_session() -> bool {
    std::env::var_os("CLAUDE_CODE_SESSION_ID").is_some_and(|v| !v.is_empty())
}

/// Whether the person themself runs this, in a terminal of their own.
fn own_terminal() -> bool {
    !in_session() && run_mode() != RunMode::Unattended
}

/// How long all that is asked of koto for one line may take, but for the call
/// that is then running. A koto that hangs must not cost the line.
const KOTO_READS: koto::Shared = koto::Shared::secs(5);

/// What koto says about runs. Whatever it doesn't answer is unknown, which
/// leaves the question with the run at hand.
struct Koto {
    asked: RefCell<HashMap<String, Starters>>,
    since: Instant,
}

impl Koto {
    fn new() -> Koto {
        Koto {
            asked: RefCell::default(),
            since: Instant::now(),
        }
    }

    /// koto's answer, or `None` for a refusal or when the time is up.
    fn ask<T>(&self, call: impl FnOnce() -> Option<T>) -> Option<T> {
        if self.since.elapsed() >= KOTO_READS.now() {
            return None;
        }
        call()
    }

    fn version(&self) -> Option<String> {
        let out = self.ask(|| koto::run_raw(&["version"]).ok())?;
        let text = String::from_utf8_lossy(&out);
        text.split_whitespace().nth(1).map(str::to_string)
    }

    fn read_starters(&self, run: &str) -> Starters {
        let text = |v: &Value, key: &str| {
            v.get(key)
                .and_then(Value::as_str)
                .filter(|s| session_name_ok(s))
                .map(str::to_string)
        };
        let mut out = Starters::default();
        let tree = self.ask(|| koto::run(&["session", "hierarchy", "--json", "--", run]).ok());
        if let Some(tree) = tree {
            let members = tree.get("members").and_then(Value::as_array);
            let links = members
                .into_iter()
                .flatten()
                .filter_map(|m| m.get("joined_by")?.as_array())
                .flatten()
                .filter(|l| l.get("holder").and_then(Value::as_str) == Some(run));
            for link in links {
                let place = match link.get("via").and_then(Value::as_str) {
                    Some("parent_workflow") => &mut out.parent,
                    Some("chain/parent") => &mut out.chain,
                    Some("dispatched-by link") => &mut out.dispatcher,
                    _ => continue,
                };
                if place.is_none() {
                    *place = text(link, "target");
                }
            }
        }
        // Only asked for when neither of the two that come first is known.
        if out.parent.is_none() && out.chain.is_none() {
            out.requester = self
                .ask(|| koto::run(&["status", "--", run]).ok())
                .and_then(|s| text(s.get("leg")?, "request_id"))
                .and_then(|id| self.ask(|| koto::run(&["request", "get", "--", &id]).ok()))
                .and_then(|r| {
                    text(&r, "requested_by").or_else(|| text(&r, "coordinator_of_record"))
                });
        }
        out
    }
}

impl Runs for Koto {
    fn starters(&self, run: &str) -> Starters {
        if let Some(known) = self.asked.borrow().get(run) {
            return known.clone();
        }
        let read = self.read_starters(run);
        self.asked.borrow_mut().insert(run.into(), read.clone());
        read
    }

    fn alive(&self, run: &str) -> bool {
        self.ask(|| koto::run(&["status", "--", run]).ok())
            .is_some_and(|s| s.get("is_terminal").and_then(Value::as_bool) == Some(false))
            // The status of a cancelled run isn't terminal.
            && self.ask(|| koto::cancelled_if_shown(run).ok().flatten()) == Some(false)
    }

    fn one_branch(&self, a: &str, b: &str) -> bool {
        let branch =
            |run: &str| self.ask(|| koto::context_text(run, "session/branch").ok().flatten());
        match (branch(a), branch(b)) {
            (Some(a), Some(b)) => a == b,
            // A run's branch is written when it is opened. Where it's missing,
            // koto couldn't be read or the opening was cut short, and the
            // question stays with the run at hand.
            _ => false,
        }
    }
}

// ---------------------------------------------------------------------------
// Who asks

enum Actor {
    Person,
    /// The session the person's own settings name, by that name.
    Delegate(String),
}

impl Acting {
    fn actor(&self) -> Result<Actor, Fault> {
        match (self.role.as_deref(), self.session.as_deref()) {
            (None, None) if own_terminal() => Ok(Actor::Person),
            (None, None) if !in_session() => Err(nobody_there()),
            (Some("person"), None) => {
                // Where nothing says whether anybody is there, the session of
                // the person's delegate isn't taken for the person.
                let mode = run_mode();
                if mode == RunMode::Unattended {
                    return Err(nobody_there());
                }
                if in_session() {
                    if session::no_person_turn().is_some() {
                        return Err(nobody_there());
                    }
                    if mode != RunMode::Attended && may_be_the_delegate()? {
                        return Err(Fault::refused(
                            "nothing says that somebody is there, and this session may be the \
                             delegate; the `delegate` line of the person's settings has to name \
                             another session clearly, or use a terminal of your own",
                        ));
                    }
                }
                Ok(Actor::Person)
            }
            (Some("delegate"), Some(name)) => {
                // One answer for every way of not being it.
                let named = Person::read(&home()?).delegate == Delegate::Named(name.into());
                if named && matches!(session::caller_holds(name), Ok(Some(true))) {
                    Ok(Actor::Delegate(name.to_string()))
                } else {
                    Err(Fault::refused(
                        "the person's settings don't name this session as their delegate",
                    ))
                }
            }
            _ if own_terminal() => Err(Fault::usage(
                "in a terminal of your own leave out --as and --session",
            )),
            _ => Err(Fault::usage(
                "in a session say for whom: --as person, or --as delegate --session <name>",
            )),
        }
    }
}

fn nobody_there() -> Fault {
    Fault::refused("nobody is there in this session to act as the person")
}

/// Whether the delegate `name` had a part in what comes from `origin`: wrote
/// it, started the run it was written in, or is to be asked about it.
fn had_a_part(name: &str, origin: &Origin) -> bool {
    let session = session::harness_id();
    (session.is_some() && origin.session == session)
        || origin.run == name
        || origin.asks == name
        || origin.started_by.as_deref() == Some(name)
}

/// The entry `id`, if `actor` may handle it. To a delegate a private one,
/// a damaged one too, is no entry at all.
fn allowed(held: &Held, id: &str, actor: &Actor) -> Result<Place, Fault> {
    let place = held.place_of(id)?.ok_or_else(missing)?;
    let Actor::Delegate(name) = actor else {
        return Ok(place);
    };
    if place == Place::Private {
        return Err(missing());
    }
    let (_, record) = held.get(id)?.ok_or_else(missing)?;
    if had_a_part(name, &record.origin) {
        return Err(Fault::refused(
            "this session had a part in writing it, so it's not for it to handle",
        ));
    }
    Ok(place)
}

/// Whether the caller is the person's delegate or can't be told from it.
/// Private lines are kept from such a caller, but for its own, and so they are
/// from what runs unattended outside a session, which nobody can place.
fn may_be_the_delegate() -> Result<bool, Fault> {
    if !in_session() {
        return Ok(run_mode() == RunMode::Unattended);
    }
    Ok(match Person::read(&home()?).delegate {
        Delegate::Nobody => false,
        Delegate::Named(name) => !matches!(session::caller_holds(&name), Ok(Some(false))),
        Delegate::Unclear => true,
    })
}

/// The delegate's name, when this session is known to be the delegate.
fn delegate_here() -> Result<Option<String>, Fault> {
    if !in_session() {
        return Ok(None);
    }
    Ok(match Person::read(&home()?).delegate {
        Delegate::Named(name) if matches!(session::caller_holds(&name), Ok(Some(true))) => {
            Some(name)
        }
        _ => None,
    })
}

fn hidden(record: &Record, hide: bool) -> bool {
    let session = session::harness_id();
    let own = session.is_some() && record.origin.session == session;
    record.private.is_some() && hide && !own
}

/// The open folder. `None` when nothing was ever kept; no command but `note`
/// makes one.
fn held() -> Result<Option<Held>, Fault> {
    store()?.open()
}

// ---------------------------------------------------------------------------
// The commands

fn run_name(run: &str) -> Result<(), Fault> {
    if session_name_ok(run) {
        Ok(())
    } else {
        Err(Fault::usage("--run takes the name of a koto run"))
    }
}

fn note(
    plugin: Option<&Path>,
    private: bool,
    run: Option<String>,
    task: Option<std::ffi::OsString>,
) -> Result<(), Fault> {
    let task = task.ok_or_else(|| {
        Fault::usage("--task is missing: what the written task says, never, ask, always or none")
    })?;
    let task = Task::parse(&task);
    match &run {
        Some(run) => run_name(run)?,
        None if own_terminal() => {}
        None => return Err(Fault::usage("--run is missing: the run this session is in")),
    }
    let text = read_text()?;
    if !text.body().is_empty() {
        return Err(Fault::usage("a noted fault is one line"));
    }

    let person = Person::read(&home()?);
    let (repo_path, repo) = match std::env::current_dir() {
        Ok(dir) => match Repo::root_of(&dir) {
            Some(root) => {
                let says = Repo::read(&root);
                (Some(root), says)
            }
            None => (None, Repo::NoFile),
        },
        Err(_) => (None, Repo::Gone),
    };
    let value = settings::when_writing(&person, repo, task);
    let store = store()?;
    if value == settings::Value::Never && !private {
        // Every command deletes what is over its time, this one too.
        store.open()?;
        let whose = if person.value() == settings::Value::Never {
            "your own setting"
        } else if repo.when_writing() == Some(settings::Value::Never) {
            "this repository's CLAUDE.md"
        } else {
            "the written task"
        };
        return Err(Fault::refused(format!(
            "{whose} says never, so nothing was kept"
        )));
    }

    let unclear = [
        (
            matches!(person.reports, Named::Misspelled | Named::Unreadable),
            "your own setting",
        ),
        (
            matches!(repo, Repo::Misspelled | Repo::Unreadable),
            "this repository's CLAUDE.md",
        ),
        (task == Task::Misspelled, "the written task"),
    ];
    for (_, whose) in unclear.iter().filter(|(is, _)| *is) {
        say(&format!(
            "{whose} doesn't clearly say never, ask or always for fault reports, so it counts as ask"
        ));
    }
    if repo == Repo::Gone {
        say("the folder this runs in is gone, so what its repository says can't be read and counts as ask");
    }
    let runs = Koto::new();
    let run = run.unwrap_or_default();
    let (mut started_by, mut asks) = (None, run.clone());
    if let (false, Some(plugin)) = (run.is_empty(), plugin) {
        started_by = asks::starter(&run, &runs);
        asks = asks::asking(&run, plugin, &runs);
    }
    let path = |p: &Path| p.to_string_lossy().into_owned();
    let origin = Origin {
        run,
        started_by,
        asks,
        session: session::harness_id(),
        always: value == settings::Value::Always,
        repo: repo_path.as_deref().map(path),
        names: None,
        plugin: plugin.map(path),
        // The program's own version can be another one than the plugin's.
        shirabe: plugin.and_then(sums::version),
        koto: runs.version(),
        os: Some(std::env::consts::OS.to_string()),
    };
    let mut record = Record::new(origin, text, now());
    record.line = true;
    let mut beside = None;
    if private {
        // Nobody has looked into it, so nobody knows yet.
        record.private = Some(Private {
            certainty: Certainty::Unsure,
            cause_outside: false,
        });
        beside = plugin.and_then(|p| Sums::of(p).and_then(|s| s.to_bytes()).ok());
        if beside.is_none() {
            say("the plugin's files can't be read, so the line is kept without their checksums");
        }
    }
    let place = if private {
        Place::Private
    } else {
        Place::Noted
    };
    let beside: Vec<(&str, &[u8])> = beside.iter().map(|b| ("sums", b.as_slice())).collect();
    let id = store.open_or_create()?.add(place, record, &beside)?;
    print(&format!("{id}\n")).map_err(|_| {
        Fault::broken("the line was kept, but its id couldn't be printed; lines and list show it")
    })
}

fn lines(run: &str) -> Result<(), Fault> {
    run_name(run)?;
    let hide = may_be_the_delegate()?;
    let deciding = delegate_here()?;
    let mut out = String::new();
    let mut first_seen = Vec::new();
    if let Some(held) = held()? {
        for entry in held.list()? {
            let Ok(record) = &entry.record else { continue };
            let of_run = record.origin.asks == run || record.origin.run == run;
            if !record.line || !of_run || hidden(record, hide) {
                continue;
            }
            // The person or their delegate sees somebody else's text. A line
            // that names no session counts as the person's own.
            let anothers = match &deciding {
                Some(name) => !had_a_part(name, &record.origin),
                None => own_terminal() && record.origin.session.is_some(),
            };
            if anothers && record.first_shown.is_none() {
                first_seen.push(entry.id.clone());
            }
            let mark = if record.private.is_some() {
                " (private)"
            } else {
                ""
            };
            // Edited, it can have several lines. They're indented, so none
            // looks like another entry.
            let text = shown(record.text.to_message().trim_end()).replace('\n', "\n    ");
            out.push_str(&format!("{}{mark}  {text}\n", entry.id));
        }
    }
    if hide {
        // Said whether there are any or not.
        say("private lines of other sessions, if there are any, aren't shown here");
    }
    print(&out)?;
    start_days(&first_seen)
}

/// Start the 90 days of `ids`, whose texts were printed. Only then, since a
/// text that couldn't be printed wasn't shown.
fn start_days(ids: &[String]) -> Result<(), Fault> {
    if ids.is_empty() {
        return Ok(());
    }
    let start = || -> Result<(), Fault> {
        if let Some(held) = held()? {
            for id in ids {
                // Another command may have deleted it in between.
                if held.get(id)?.is_some() {
                    held.mark_shown(id)?;
                }
            }
        }
        Ok(())
    };
    start().map_err(|_| {
        Fault::broken(
            "the text was printed, but its 90 days couldn't be started; \
             the next lines or show does it",
        )
    })
}

fn drop_line(id: &str) -> Result<(), Fault> {
    let hide = may_be_the_delegate()?;
    let held = held()?;
    let Some(held) = held else {
        return Err(no_line(id));
    };
    match held.get(id) {
        Ok(Some((_, record))) if record.line && !hidden(&record, hide) => held.remove(id),
        Err(Fault::Usage(m)) => Err(Fault::Usage(m)),
        _ => Err(no_line(id)),
    }
}

fn no_line(id: &str) -> Fault {
    if id_ok(id) {
        Fault::refused("there is no noted line with this id")
    } else {
        Fault::usage("this is no entry's id")
    }
}

/// Why an entry still lies here.
fn reason(place: Place, record: Result<&Record, &Fault>) -> String {
    let mut out = match record {
        Ok(r) if r.line => "Noted, not looked into".to_string(),
        Ok(_) => "Waiting for you".to_string(),
        Err(why) => format!("Can't be read: {why}"),
    };
    if place == Place::Private {
        let private = record.ok().and_then(|r| r.private);
        out.push_str(match private.map(|p| p.certainty) {
            Some(Certainty::Unsure) => " (private, unsure)",
            _ => " (private)",
        });
    }
    out
}

fn list(acting: &Acting) -> Result<(), Fault> {
    let actor = acting.actor()?;
    let mut out = String::new();
    if let Some(held) = held()? {
        if matches!(actor, Actor::Person) {
            let left = held.leftovers()?;
            if left > 0 {
                say(&format!(
                    "{left} deleted or unfinished texts couldn't be deleted from the folder; they're the files there whose names start with a dot"
                ));
            }
        }
        for entry in held.list()? {
            if let Actor::Delegate(name) = &actor {
                let own = matches!(&entry.record, Ok(r) if had_a_part(name, &r.origin));
                if own || entry.place == Place::Private {
                    continue;
                }
            }
            let (date, run) = match &entry.record {
                Ok(r) => (date(r.written), field(&r.origin.run)),
                Err(_) => ("-".into(), String::new()),
            };
            let run = if run.is_empty() { "-" } else { &run };
            out.push_str(&format!(
                "{}  {date}  {run}  {}\n",
                entry.id,
                reason(entry.place, entry.record.as_ref())
            ));
        }
    }
    if matches!(actor, Actor::Delegate(_)) {
        // Said whether there are any or not.
        say("private entries, and those this session had a part in, aren't listed here; the person sees them all with list in a terminal");
    } else if out.is_empty() {
        say("nothing is kept");
    }
    print(&out)
}

fn date(seconds: i64) -> String {
    let start = Timestamp::from_system(std::time::UNIX_EPOCH);
    let text = start.plus_seconds(seconds).to_rfc3339();
    text.split('T').next().unwrap_or("-").to_string()
}

fn show(id: &str, acting: &Acting) -> Result<(), Fault> {
    let actor = acting.actor()?;
    let held = held()?.ok_or_else(|| absent(id))?;
    allowed(&held, id, &actor)?;
    let (place, record) = held.get(id)?.ok_or_else(missing)?;
    drop(held);
    let origin = &record.origin;
    let mut about = vec![format!("written {}", date(record.written))];
    let mut add = |what: &str, value: Option<&str>| {
        if let Some(v) = value.filter(|v| !v.is_empty()) {
            about.push(format!("{what} {}", field(v)));
        }
    };
    add("in run", Some(&origin.run));
    add("started by", origin.started_by.as_deref());
    add("repository", origin.repo.as_deref());
    add("shirabe", origin.shirabe.as_deref());
    add("koto", origin.koto.as_deref());
    add("on", origin.os.as_deref());
    say(&format!(
        "{}; {}",
        reason(place, Ok(&record)),
        about.join(", ")
    ));
    print(&shown(&record.text.to_message()))?;
    if record.first_shown.is_some() {
        return Ok(());
    }
    start_days(&[id.to_string()])
}

/// The answer for an id when nothing was ever kept.
fn absent(id: &str) -> Fault {
    if id_ok(id) {
        missing()
    } else {
        Fault::usage("this is no entry's id")
    }
}

fn edit(id: &str, acting: &Acting) -> Result<(), Fault> {
    let actor = acting.actor()?;
    let text = read_text()?;
    let held = held()?.ok_or_else(|| absent(id))?;
    if allowed(&held, id, &actor)? == Place::Private {
        return Err(Fault::refused(
            "a private finding isn't edited; not-private moves an unsure one first",
        ));
    }
    store()?.outside_repositories()?;
    held.change(id, |record| {
        record.text = text;
        Ok(())
    })
}

fn delete(id: &str, acting: &Acting) -> Result<(), Fault> {
    let actor = acting.actor()?;
    let held = held()?.ok_or_else(|| absent(id))?;
    allowed(&held, id, &actor)?;
    held.remove(id)
}

/// `word` for a shell, quoted when it needs to be.
fn quoted(word: &str) -> String {
    let plain = |c: char| c.is_ascii_alphanumeric() || "/._-+@:,".contains(c);
    if word.chars().all(plain) {
        word.to_string()
    } else {
        format!("'{}'", word.replace('\'', r"'\''"))
    }
}

fn not_private(plugin: Option<&Path>, id: &str) -> Result<(), Fault> {
    if !id_ok(id) {
        return Err(absent(id));
    }
    if !own_terminal() {
        let script = plugin
            .unwrap_or(Path::new("."))
            .join("scripts/fault-report.sh");
        return Err(Fault::refused(format!(
            "only the person can do this, in a terminal of their own: {} not-private {id}",
            quoted(&field(&script.to_string_lossy()))
        )));
    }
    held()?.ok_or_else(missing)?.not_private(id)
}
