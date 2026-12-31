//! The koto calls behind `shirabe question`.
//!
//! koto is found on `PATH` and held to shirabe's koto minimum before any other
//! call. A koto refusal is passed through with its code, field and the check
//! it names, never reworded into success. Every call is bounded by
//! [`call_timeout`], ten seconds unless `SHIRABE_KOTO_CALL_TIMEOUT` says
//! otherwise: one that runs past it is stopped and reported with
//! `TIMEOUT_CODE`, and the message says whether anything was written and what
//! to do next. The combined read alone has a cap of its own.

use std::cell::Cell;
use std::io::{ErrorKind, Read};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use serde_json::Value;

use super::Failure;

/// shirabe's koto minimum, as the binary holds it. Its one definition is
/// `FLOOR` in scripts/assert-koto-floor.sh; scripts/koto-minimum-consistency_test.sh
/// fails when this copy disagrees.
pub const KOTO_MINIMUM: &str = "0.65.0";

/// A version's MAJOR.MINOR.PATCH, and whether a pre-release suffix
/// (`-rc1`) follows it.
fn parse_version(s: &str) -> Option<([u64; 3], bool)> {
    let s = s.trim_start_matches('v');
    let (core, pre) = match s.find(['-', '+']) {
        Some(i) => (&s[..i], s.as_bytes()[i] == b'-'),
        None => (s, false),
    };
    let mut out = [0u64; 3];
    let mut parts = core.split('.');
    for slot in out.iter_mut() {
        let p = parts.next()?;
        if p.is_empty() || !p.bytes().all(|c| c.is_ascii_digit()) {
            return None;
        }
        *slot = p.parse().ok()?;
    }
    if parts.next().is_some() {
        return None;
    }
    Some((out, pre))
}

/// Whether `have` meets `need`. A pre-release of a version comes before the
/// version itself, so `0.42.0-rc1` does not meet a minimum of `0.42.0`.
fn meets(have: ([u64; 3], bool), need: [u64; 3]) -> bool {
    have.0 > need || (have.0 == need && !have.1)
}

/// Run `koto version` and refuse a missing koto or one below the minimum.
pub fn check_version() -> Result<(), Failure> {
    let out = match exec(&["version"], None) {
        Ok(o) => o,
        Err(ExecError::NotFound) => {
            return Err(Failure::koto_missing(format!(
                "koto is missing: no `koto` on PATH; shirabe needs koto {KOTO_MINIMUM} or later"
            )))
        }
        Err(ExecError::TimedOut(bound)) => {
            return Err(Failure::koto(&timed_out(&["version"], bound)))
        }
        Err(ExecError::NoTime) => return Err(Failure::koto(&no_time(&["version"]))),
        Err(ExecError::Spawn(e)) => {
            return Err(Failure::koto_missing(format!(
                "koto could not be run ({e}); shirabe needs koto {KOTO_MINIMUM} or later"
            )))
        }
    };
    let text = String::from_utf8_lossy(&out.stdout);
    let installed = text.split_whitespace().nth(1).unwrap_or("").to_string();
    let need = parse_version(KOTO_MINIMUM)
        .expect("KOTO_MINIMUM is MAJOR.MINOR.PATCH")
        .0;
    match parse_version(&installed) {
        Some(have) if out.ok && meets(have, need) => {
            let _ = INSTALLED.set(have);
            Ok(())
        }
        Some(_) => Err(Failure::koto_missing(format!(
            "koto {installed} is installed; shirabe question needs koto {KOTO_MINIMUM} or later"
        ))),
        None => Err(Failure::koto_missing(format!(
            "koto's version is unreadable ({:?}); shirabe question needs koto {KOTO_MINIMUM} or later",
            text.trim()
        ))),
    }
}

/// The koto version `check_version` read, once it met the minimum.
static INSTALLED: OnceLock<([u64; 3], bool)> = OnceLock::new();

/// Refuse a koto that can't record a person's typed reply
/// (`decisions answer --typed`): one whose `decisions answer --help` doesn't
/// list the flag. Every release at [`KOTO_MINIMUM`] or later offers it, so no
/// version is refused here by number; the help is still read, since a build
/// from koto's main branch can report a release's number without the flag.
/// Runs after [`check_version`], whose reading it uses.
pub fn check_typed_answer() -> Result<(), Failure> {
    let need = || {
        "shirabe question answer --typed needs a koto whose `decisions answer` supports --typed (koto#980); nothing was recorded".to_string()
    };
    let Some(&(have, pre)) = INSTALLED.get() else {
        return Err(Failure::koto_missing(format!(
            "koto's version was not read; {}",
            need()
        )));
    };
    let shown = format!(
        "{}.{}.{}{}",
        have[0],
        have[1],
        have[2],
        if pre { " (a pre-release)" } else { "" }
    );
    let ask = ["decisions", "answer", "--help"];
    let offered = match exec(&ask, None) {
        Ok(o) => {
            let flag = |b: &[u8]| String::from_utf8_lossy(b).contains("--typed");
            flag(&o.stdout) || flag(&o.stderr)
        }
        // Stopped on time, it said nothing about the flag: the answer is
        // owed, with a retry, as after any other read.
        Err(e @ (ExecError::TimedOut(_) | ExecError::NoTime)) => {
            return Err(Failure::koto(&not_run(&ask, e)))
        }
        Err(_) => false,
    };
    if !offered {
        return Err(Failure::koto_missing(format!(
            "koto {shown} is installed and its `decisions answer` doesn't list --typed; {}",
            need()
        )));
    }
    Ok(())
}

/// How long the combined read may run by default. koto bounds the read
/// itself at 20 seconds and names whatever it didn't reach in `unread`,
/// exiting 0, so shirabe waits past koto's own bound rather than cutting it
/// short at [`call_timeout`]. On a large store koto can still wait well past
/// it, so [`FLEET_READ_TIMEOUT_VAR`] widens it. A read still running after
/// the cap is stopped, and the listing marks the tree unread.
pub const FLEET_READ_TIMEOUT: Duration = Duration::from_secs(25);

/// koto's combined read, `decisions open --person <person> --at <position>
/// --format v1`: the open questions in the position's tree across machines,
/// with every part it couldn't read. Held to `cap` (from
/// [`fleet_read_timeout`]) rather than [`call_timeout`]. A listing leaves the
/// read-deadline flag off and takes koto's own deadlines; `answer`, which
/// can't go on without the read, passes it through [`fleet_read_within`].
pub fn fleet_read(person: &str, position: &str, cap: Duration) -> Result<Value, Refused> {
    let person_arg = format!("--person={person}");
    let at_arg = format!("--at={position}");
    let args = [
        "decisions",
        "open",
        person_arg.as_str(),
        at_arg.as_str(),
        "--format=v1",
    ];
    let started = Instant::now();
    let out = exec_for(&args, cap, None).map_err(|e| match e {
        ExecError::TimedOut(_) => fleet_timed_out(&args, started.elapsed(), cap),
        e => not_run(&args, e),
    })?;
    fleet_json(&args, &out)
}

/// The combined read as `answer` makes it: [`fleet_read`] that also asks
/// koto itself for as long as `cap`, with [`DEADLINE_FLAG`] when the
/// installed koto offers it. koto stops the command at 120 seconds when it
/// isn't asked for longer. Its walk of the tree keeps limits of its own that
/// the flag doesn't reach today (tsukumogami/koto#1038), so a read can still
/// come back early naming what it left `unread`.
pub fn fleet_read_within(person: &str, position: &str, cap: Duration) -> Result<Value, Refused> {
    if !deadline_offered() {
        return fleet_read(person, position, cap);
    }
    let person_arg = format!("--person={person}");
    let at_arg = format!("--at={position}");
    let secs = cap.as_secs().to_string();
    let args = [
        "decisions",
        "open",
        person_arg.as_str(),
        at_arg.as_str(),
        "--format=v1",
        DEADLINE_FLAG,
        secs.as_str(),
    ];
    let started = Instant::now();
    let stopped = |wall| fleet_timed_out(&args, wall, cap);
    let out = exec_for(&args, cap + DEADLINE_BACKSTOP, None).map_err(|e| match e {
        ExecError::TimedOut(_) => stopped(started.elapsed()),
        e => not_run(&args, e),
    })?;
    if !out.ok && refusal(&args, &out).code == DEADLINE_CODE {
        return Err(stopped(started.elapsed()));
    }
    fleet_json(&args, &out)
}

/// The combined read's JSON, checked for its two lists.
fn fleet_json(args: &[&str], out: &Output) -> Result<Value, Refused> {
    if !out.ok {
        return Err(refusal(args, out));
    }
    let v: Value = serde_json::from_slice(&out.stdout).map_err(|_| Refused {
        code: "koto_output".into(),
        field: None,
        check: None,
        reason: None,
        session: None,
        machine: None,
        fields: Vec::new(),
        stopped: None,
        error: format!("{} printed something that is not JSON", command_line(args)),
    })?;
    if !v.get("items").is_some_and(Value::is_array) || !v.get("unread").is_some_and(Value::is_array)
    {
        return Err(Refused {
            code: "koto_output".into(),
            field: None,
            check: None,
            reason: None,
            session: None,
            machine: None,
            fields: Vec::new(),
            stopped: None,
            error: format!(
                "{} printed no `items` and `unread` lists; this koto doesn't give the combined read",
                command_line(args)
            ),
        });
    }
    Ok(v)
}

/// The variable that sets the combined read's cap, in whole seconds.
pub const FLEET_READ_TIMEOUT_VAR: &str = "SHIRABE_KOTO_READ_TIMEOUT";

/// The most [`FLEET_READ_TIMEOUT_VAR`] or [`CALL_TIMEOUT_VAR`] may set, in
/// seconds: an hour.
/// It keeps a deadline computed from the cap well inside what `Instant` can
/// hold, so no value can make the read's own bound overflow.
pub const FLEET_READ_TIMEOUT_MAX_SECS: u64 = 3600;

/// The combined read's cap: [`FLEET_READ_TIMEOUT_VAR`] when it is set, else
/// [`FLEET_READ_TIMEOUT`]. A value that isn't a whole number of seconds from
/// 1 to [`FLEET_READ_TIMEOUT_MAX_SECS`], or isn't valid UTF-8, is refused
/// rather than replaced by the default, so a typo never leaves a host on a
/// cap it didn't ask for.
pub fn fleet_read_timeout() -> Result<Duration, Failure> {
    Ok(fleet_read_timeout_set()?.unwrap_or(FLEET_READ_TIMEOUT))
}

/// The cap [`FLEET_READ_TIMEOUT_VAR`] sets, `None` when it isn't set, with
/// the same refusal of a value it can't take.
pub fn fleet_read_timeout_set() -> Result<Option<Duration>, Failure> {
    match std::env::var(FLEET_READ_TIMEOUT_VAR) {
        Ok(v) => cap_from(&v).map(Some),
        Err(std::env::VarError::NotPresent) => Ok(None),
        Err(std::env::VarError::NotUnicode(v)) => Err(bad_cap(&format!("{v:?}"))),
    }
}

fn bad_cap(shown: &str) -> Failure {
    bad_secs(FLEET_READ_TIMEOUT_VAR, shown)
}

/// The refusal of a value `var` can't take, naming it.
fn bad_secs(var: &str, shown: &str) -> Failure {
    Failure::usage(format!(
        "{var} is {shown}; it takes a whole number of seconds above zero and at most {FLEET_READ_TIMEOUT_MAX_SECS}, or unset it for the default"
    ))
}

fn cap_from(v: &str) -> Result<Duration, Failure> {
    secs_from(FLEET_READ_TIMEOUT_VAR, v)
}

/// The one check on a value either variable is given.
fn secs_from(var: &str, v: &str) -> Result<Duration, Failure> {
    match v.trim().parse::<u64>() {
        Ok(secs) if (1..=FLEET_READ_TIMEOUT_MAX_SECS).contains(&secs) => {
            Ok(Duration::from_secs(secs))
        }
        _ => Err(bad_secs(var, &format!("{v:?}"))),
    }
}

/// The combined read stopped at its cap: the wall time it ran against the
/// cap, and how to widen the cap. What that means for the owner is the
/// caller's to say, since it may have read something else.
/// The command is printed whole, since the message asks the reader to run
/// it by hand.
fn fleet_timed_out(args: &[&str], wall: Duration, cap: Duration) -> Refused {
    Refused {
        code: TIMEOUT_CODE.into(),
        field: None,
        check: None,
        reason: None,
        session: None,
        machine: None,
        fields: Vec::new(),
        stopped: None,
        error: format!(
            "`koto {}` was stopped after {:.1} seconds of wall time, at its {}-second cap: koto didn't finish reading the store in that time, and shirabe can't tell why. Running it by hand shows how long koto takes and anything it prints. To give koto longer, set {FLEET_READ_TIMEOUT_VAR} to a whole number of seconds above {}",
            args.join(" "),
            wall.as_secs_f64(),
            cap.as_secs(),
            cap.as_secs()
        ),
    }
}

/// The longest any one koto call may take when [`CALL_TIMEOUT_VAR`] isn't
/// set. koto's calls here are local reads and small writes, so a call still
/// running after this has taken longer than shirabe waits, and is stopped
/// rather than waited on. [`call_timeout`] is the limit in force.
pub const CALL_TIMEOUT: Duration = Duration::from_secs(10);

/// The variable that sets how long one koto call may take, in whole seconds,
/// and with it every limit several reads share ([`Shared`]). It is apart from
/// [`FLEET_READ_TIMEOUT_VAR`] because that one is set for a single slow read:
/// a host with 90 there would otherwise let each of `pending`'s many calls
/// run 90 seconds, and its shared limit 180.
pub const CALL_TIMEOUT_VAR: &str = "SHIRABE_KOTO_CALL_TIMEOUT";

/// The limit [`set_call_timeout`] read, for the life of the process.
static CALL_LIMIT: OnceLock<Duration> = OnceLock::new();

/// Take the limit from `flag`, the seconds `--call-timeout` gave, else from
/// [`CALL_TIMEOUT_VAR`], before the command's first koto call. A value the
/// variable can't take is refused, never replaced by the default or the flag.
pub fn set_call_timeout(flag: Option<u64>) -> Result<(), Failure> {
    let limit = match std::env::var(CALL_TIMEOUT_VAR) {
        Ok(v) => secs_from(CALL_TIMEOUT_VAR, &v)?,
        Err(std::env::VarError::NotPresent) => CALL_TIMEOUT,
        Err(std::env::VarError::NotUnicode(v)) => {
            return Err(bad_secs(CALL_TIMEOUT_VAR, &format!("{v:?}")))
        }
    };
    CALL_LIMIT.get_or_init(|| flag.map_or(limit, Duration::from_secs));
    Ok(())
}

/// How long any one koto call may take in this process.
pub fn call_timeout() -> Duration {
    CALL_LIMIT.get().copied().unwrap_or(CALL_TIMEOUT)
}

/// A limit several koto reads share, written as what it is when one call may
/// take [`CALL_TIMEOUT`]. Raising the limit of one call alone would leave the
/// shared one to end the command at the same place, so the number is private
/// and only comes out in proportion to a call's limit. Declare every limit
/// koto reads share as this type: [`by`] takes any deadline, so it can't tell
/// one written as a plain `Duration`.
pub struct Shared(Duration);

impl Shared {
    pub const fn secs(at_the_default: u64) -> Self {
        Shared(Duration::from_secs(at_the_default))
    }

    /// The limit in force.
    pub fn now(&self) -> Duration {
        self.at(call_timeout())
    }

    /// The limit when one call may take `call`.
    pub fn at(&self, call: Duration) -> Duration {
        // At most an hour of seconds over ten, so neither step can overflow.
        self.0 * call.as_secs() as u32 / CALL_TIMEOUT.as_secs() as u32
    }
}

// koto's own per-call read deadline (tsukumogami/koto#855). koto takes it as
// a flag on `decisions list`, `show`, `open` and `content read`. A read it
// stops at the deadline exits 4 and prints one JSON line on stdout with the
// code `read_deadline`, and nothing on stderr. Exit 4 is also koto's refusal
// exit, so only the code tells the stop from a refusal. These constants and
// `deadline_offered` are the whole switch.

/// The flag, given the bound in whole seconds.
pub const DEADLINE_FLAG: &str = "--deadline-secs";
/// The `code` koto prints for a read it stopped at its deadline.
pub const DEADLINE_CODE: &str = "read_deadline";
/// The newest koto known not to offer the flag: the latest koto release
/// while koto#846 was still open, so no release up to it has the flag. A
/// koto at or below it is never asked, so a koto without the flag costs no
/// extra call.
const DEADLINE_UNOFFERED_THROUGH: [u64; 3] = [0, 44, 1];
/// How long past koto's own deadline the process is still let run, so
/// koto's exit arrives before shirabe's stop.
pub const DEADLINE_BACKSTOP: Duration = Duration::from_secs(2);

static OFFERED: OnceLock<bool> = OnceLock::new();

/// Whether the installed koto takes [`DEADLINE_FLAG`] on the decisions
/// reads: asked once per process, from `koto decisions show --help`, and
/// only of a koto newer than [`DEADLINE_UNOFFERED_THROUGH`]. The ask is
/// held to the same bound as any other call (`bound_now`), so under [`by`]
/// it spends the shared budget rather than adding to it, as long as a caller
/// about to run a combined read [`outside`] that budget asks first. A koto
/// whose version was not read, or whose help can't be read in time, is taken
/// not to.
pub fn deadline_offered() -> bool {
    *OFFERED.get_or_init(|| {
        let Some(&(have, _)) = INSTALLED.get() else {
            return false;
        };
        if have <= DEADLINE_UNOFFERED_THROUGH {
            return false;
        }
        let Some(bound) = bound_now() else {
            return false;
        };
        match exec_for(&["decisions", "show", "--help"], bound, None) {
            Ok(o) => {
                let flag = |b: &[u8]| String::from_utf8_lossy(b).contains(DEADLINE_FLAG);
                flag(&o.stdout) || flag(&o.stderr)
            }
            Err(_) => false,
        }
    })
}

/// How many command words open `args` when it is one of the reads koto's
/// deadline flag applies to: the flag goes right after them.
fn takes_deadline(args: &[&str]) -> Option<usize> {
    if args.contains(&"--help") {
        return None;
    }
    match args {
        ["decisions", "list" | "show" | "open", ..] => Some(2),
        ["decisions", "content", "read", ..] => Some(3),
        _ => None,
    }
}

/// koto's stdout and stderr past this are not read; no koto output these
/// commands use comes near it.
const MAX_OUTPUT: u64 = 8 * 1024 * 1024;

thread_local! {
    /// The deadline every koto call on this thread is held to, as well as
    /// [`call_timeout`], while [`by`] runs.
    static DEADLINE: Cell<Option<Instant>> = const { Cell::new(None) };
}

/// Restores the thread's earlier deadline when [`by`] returns or unwinds.
struct Restore(Option<Instant>);

impl Drop for Restore {
    fn drop(&mut self) {
        DEADLINE.with(|d| d.set(self.0));
    }
}

/// Run `f` with every koto call it makes on this thread held to `deadline`:
/// each call is bounded by the lesser of [`call_timeout`] and the time left,
/// and one that would start with no time left is not started. A call stopped
/// or not started for time carries `TIMEOUT_CODE`. Threads `f` spawns are
/// not held to it; each sets its own.
pub fn by<T>(deadline: Instant, f: impl FnOnce() -> T) -> T {
    let _restore = Restore(DEADLINE.with(|d| d.replace(Some(deadline))));
    f()
}

/// The variable koto takes its store from ahead of its configuration, and the
/// value that names this machine's own.
const STORE: (&str, &str) = ("KOTO_SESSION_BACKEND", "local");

thread_local! {
    /// Whether every koto this thread starts reads this machine's store
    /// alone, while [`by_local`] runs.
    static LOCAL: Cell<bool> = const { Cell::new(false) };
}

/// [`by`], with every koto call `f` makes on this thread reading this
/// machine's store alone, whatever store koto is configured with. A bucket
/// costs each call seconds. The setting goes to the koto started and never
/// into this process's environment. As with the deadline, a thread `f` spawns
/// sets its own; [`pooled`] hands both on.
pub fn by_local<T>(deadline: Instant, f: impl FnOnce() -> T) -> T {
    struct Restore(bool);
    impl Drop for Restore {
        fn drop(&mut self) {
            LOCAL.with(|l| l.set(self.0));
        }
    }
    let _restore = Restore(LOCAL.with(|l| l.replace(true)));
    by(deadline, f)
}

/// Run `f`, a read with a cap of its own ([`fleet_read`]), without charging
/// its time to the deadline [`by`] set: that deadline moves out by as long as
/// `f` took, so the calls after it have the time they had before it. The
/// deadline still holds them. With no deadline set this only runs `f`.
pub fn outside<T>(f: impl FnOnce() -> T) -> T {
    let started = Instant::now();
    let r = f();
    let took = started.elapsed();
    DEADLINE.with(|d| d.set(d.get().map(|at| at + took)));
    r
}

/// How many koto reads [`pooled`] runs at once. koto's reads take a shared
/// lock, so they don't wait on each other; the bound keeps a listing on a
/// large store from starting hundreds of processes at once.
pub const READ_POOL: usize = 8;

/// Run `f` over `items`, at most `limit` at a time, and return the results
/// in the items' order. Each worker thread is held to the deadline [`by`]
/// set on the calling thread, when there is one, so the pool spends the same
/// shared budget a serial loop would, just not one call after another, and
/// reads the store the calling thread reads ([`by_local`]). One item or fewer
/// runs on the calling thread.
pub fn pooled<T: Sync, R: Send>(items: &[T], limit: usize, f: impl Fn(&T) -> R + Sync) -> Vec<R> {
    use std::sync::atomic::{AtomicUsize, Ordering};
    let n = items.len();
    if n <= 1 || limit <= 1 {
        return items.iter().map(&f).collect();
    }
    let deadline = DEADLINE.with(Cell::get);
    let local = LOCAL.with(Cell::get);
    let next = AtomicUsize::new(0);
    let slots: Vec<Mutex<Option<R>>> = (0..n).map(|_| Mutex::new(None)).collect();
    std::thread::scope(|s| {
        for _ in 0..limit.min(n) {
            s.spawn(|| {
                DEADLINE.with(|d| d.set(deadline));
                LOCAL.with(|l| l.set(local));
                loop {
                    let i = next.fetch_add(1, Ordering::Relaxed);
                    if i >= n {
                        break;
                    }
                    let r = f(&items[i]);
                    *slots[i].lock().unwrap_or_else(|e| e.into_inner()) = Some(r);
                }
            });
        }
    });
    slots
        .into_iter()
        .map(|m| {
            m.into_inner()
                .unwrap_or_else(|e| e.into_inner())
                .expect("every item ran")
        })
        .collect()
}

thread_local! {
    /// Set when [`write`] starts a write on this thread; read and cleared by
    /// [`take_write_started`].
    static WRITE_STARTED: Cell<bool> = const { Cell::new(false) };
}

/// Run the write `f` free of any deadline [`by`] set, so a budget for the
/// reads before a write never cuts the write short: each call in it keeps
/// [`call_timeout`]. Marks the write as started, so a caller can tell a
/// timeout before the write (nothing written) from one in it (unknown).
pub fn write<T>(f: impl FnOnce() -> T) -> T {
    WRITE_STARTED.with(|w| w.set(true));
    let _restore = Restore(DEADLINE.with(|d| d.replace(None)));
    f()
}

/// Whether [`write`] ran on this thread since the last call, clearing it.
pub fn take_write_started() -> bool {
    WRITE_STARTED.with(|w| w.replace(false))
}

/// Why a koto call produced no output.
enum ExecError {
    NotFound,
    Spawn(std::io::Error),
    /// Stopped after running for the bound it was given.
    TimedOut(Duration),
    /// Not started: the deadline set by [`by`] had passed.
    NoTime,
}

/// The bound for a call starting now: [`call_timeout`], or less when a
/// deadline set by [`by`] is nearer; `None` when that deadline has passed.
fn bound_now() -> Option<Duration> {
    match DEADLINE.with(Cell::get) {
        None => Some(call_timeout()),
        Some(d) => {
            let left = d.saturating_duration_since(Instant::now());
            if left.is_zero() {
                None
            } else {
                Some(left.min(call_timeout()))
            }
        }
    }
}

struct Output {
    ok: bool,
    code: Option<i32>,
    stdout: Vec<u8>,
    stderr: Vec<u8>,
}

fn drain<R: Read + Send + 'static>(r: R) -> mpsc::Receiver<Vec<u8>> {
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let mut buf = Vec::new();
        let _ = r.take(MAX_OUTPUT).read_to_end(&mut buf);
        let _ = tx.send(buf);
    });
    rx
}

/// Run koto with `args`, stopping it at its bound (`bound_now`). A read
/// koto's deadline flag applies to carries the flag when the installed koto
/// offers it: koto then stops itself at the bound, shirabe's own stop waits
/// [`DEADLINE_BACKSTOP`] longer, and koto's stop at its deadline (a failed
/// call whose stdout carries [`DEADLINE_CODE`], whatever the exit) reads as
/// a timeout. shirabe's own stop is a kill at the bound, never an exit.
fn exec(args: &[&str], input: Option<&[u8]>) -> Result<Output, ExecError> {
    let r = exec_bounded(args, input);
    // A write koto refused changed nothing; one that was stopped may have.
    if kind_of(args) == Kind::Write
        && matches!(
            &r,
            Ok(Output { ok: true, .. }) | Err(ExecError::TimedOut(_))
        )
    {
        WROTE.store(true, Ordering::SeqCst);
    }
    r
}

fn exec_bounded(args: &[&str], input: Option<&[u8]>) -> Result<Output, ExecError> {
    bound_now().ok_or(ExecError::NoTime)?;
    let words = takes_deadline(args).filter(|_| deadline_offered());
    // Taken after the ask, which may have spent some of the budget.
    let bound = bound_now().ok_or(ExecError::NoTime)?;
    let Some(words) = words else {
        return exec_for(args, bound, input);
    };
    let secs = bound.as_secs().max(1).to_string();
    let mut with: Vec<&str> = args[..words].to_vec();
    with.extend([DEADLINE_FLAG, secs.as_str()]);
    with.extend_from_slice(&args[words..]);
    let out = exec_for(&with, bound + DEADLINE_BACKSTOP, input).map_err(|e| match e {
        ExecError::TimedOut(_) => ExecError::TimedOut(bound),
        e => e,
    })?;
    if !out.ok && refusal(args, &out).code == DEADLINE_CODE {
        return Err(ExecError::TimedOut(bound));
    }
    Ok(out)
}

/// Held while a process with pipes is started, so no two starts overlap.
///
/// macOS can't open a pipe already marked close-on-exec: Rust's standard
/// library opens it, then marks it. A process another thread starts between
/// the two inherits the pipe, and if it hangs, the read that owns the pipe
/// never reaches its end and is reported as timed out, though its koto
/// answered. [`pooled`] and the listing's side-by-side reads start koto from
/// several threads, so every start goes through [`start`].
///
/// Any code that starts a process while these reads may be running, with pipes
/// of its own or without, has to hold this too: a start that doesn't take it
/// can still inherit a pipe, or leave one of its own to a koto started here.
/// It is private because nothing outside this file does that today.
static START: Mutex<()> = Mutex::new(());

/// Start `cmd` with [`START`] held for the start alone. It is released on
/// return, whether or not the process started, so the reads still overlap.
fn start(cmd: &mut Command) -> std::io::Result<Child> {
    let _alone = START.lock().unwrap_or_else(|e| e.into_inner());
    cmd.spawn()
}

/// Run koto with `args`, as [`run_bounded`] does.
fn exec_for(args: &[&str], bound: Duration, input: Option<&[u8]>) -> Result<Output, ExecError> {
    run_bounded("koto", args, bound, input)
}

/// Run `program` with `args`, stopping it after `bound`. The output is read
/// on threads, so a koto that fills a pipe never stalls the wait, and the
/// threads are never joined: a child koto left holding a pipe cannot keep the
/// call past its deadline.
fn run_bounded(
    program: &str,
    args: &[&str],
    bound: Duration,
    input: Option<&[u8]>,
) -> Result<Output, ExecError> {
    let mut cmd = Command::new(program);
    cmd.args(args)
        .stdin(if input.is_some() {
            Stdio::piped()
        } else {
            Stdio::null()
        })
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    if LOCAL.with(Cell::get) {
        cmd.env(STORE.0, STORE.1);
    }
    let mut child = start(&mut cmd).map_err(|e| match e.kind() {
        ErrorKind::NotFound => ExecError::NotFound,
        _ => ExecError::Spawn(e),
    })?;
    if let (Some(bytes), Some(mut pipe)) = (input, child.stdin.take()) {
        // Written on a thread and closed, so a koto that reads late never
        // stalls the wait.
        let bytes = bytes.to_vec();
        std::thread::spawn(move || {
            use std::io::Write;
            let _ = pipe.write_all(&bytes);
        });
    }
    let out = drain(child.stdout.take().expect("stdout is piped"));
    let err = drain(child.stderr.take().expect("stderr is piped"));
    let deadline = Instant::now() + bound;
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) if Instant::now() < deadline => {
                std::thread::sleep(Duration::from_millis(5));
            }
            Ok(None) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(ExecError::TimedOut(bound));
            }
            Err(e) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(ExecError::Spawn(e));
            }
        }
    };
    let left = deadline.saturating_duration_since(Instant::now());
    let stdout = out
        .recv_timeout(left)
        .map_err(|_| ExecError::TimedOut(bound))?;
    let left = deadline.saturating_duration_since(Instant::now());
    let stderr = err
        .recv_timeout(left)
        .map_err(|_| ExecError::TimedOut(bound))?;
    Ok(Output {
        ok: status.success(),
        code: status.code(),
        stdout,
        stderr,
    })
}

/// The command line a message names: `koto` and its arguments, with any
/// argument past the first few left out, since a subject can be long.
fn command_line(args: &[&str]) -> String {
    let shown: Vec<&str> = args.iter().take(4).copied().collect();
    let more = if args.len() > 4 { " ..." } else { "" };
    format!("koto {}{more}", shown.join(" "))
}

/// Set once this process ran a koto write that landed or may have: a read
/// stopped after it can't say that nothing was written.
static WROTE: AtomicBool = AtomicBool::new(false);

/// What repeating a stopped koto call can do.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Kind {
    /// Changes nothing.
    Read,
    /// Records something, but a second one is the first again.
    Repeatable,
    /// May have landed, and a second one may record the same thing twice.
    Write,
}

/// Every read these commands make is listed; anything else is taken as a
/// write, so a call added later is never called safe to repeat by default.
fn kind_of(args: &[&str]) -> Kind {
    if args.contains(&"--help") {
        return Kind::Read;
    }
    match args {
        ["version" | "status", ..]
        | ["owner", "trust", ..]
        | ["context", "get" | "list", ..]
        | ["session", "list" | "origin" | "chain" | "hierarchy" | "workflows" | "reports", ..]
        | ["decisions", "content", "read", ..]
        | ["decisions", "list" | "show" | "open" | "attempts" | "history" | "precedent" | "chain", ..] => {
            Kind::Read
        }
        ["session", "anchor", "open", ..] | ["session", "link" | "cleanup", ..] => Kind::Repeatable,
        _ => Kind::Write,
    }
}

/// How to give koto longer: a value to set, not only the variable's name.
pub fn give_longer() -> String {
    longer_than(call_timeout().as_secs())
}

fn longer_than(now: u64) -> String {
    let Some(next) = longer_value(now) else {
        return format!("{CALL_TIMEOUT_VAR} is already {now}, the most it takes");
    };
    format!(
        "To give koto longer, set {CALL_TIMEOUT_VAR}={next} (it is {now} seconds now, and the limits several reads share grow with it)"
    )
}

/// The seconds a message says to set when `now` was too short, `None` when
/// `now` is the most the variable takes.
fn longer_value(now: u64) -> Option<u64> {
    (now < FLEET_READ_TIMEOUT_MAX_SECS).then(|| (now * 3).min(FLEET_READ_TIMEOUT_MAX_SECS))
}

/// The limit [`give_longer`] says to set, for a retry that carries it.
pub fn longer_call_timeout() -> Option<Duration> {
    longer_value(call_timeout().as_secs()).map(Duration::from_secs)
}

/// What to do after `args`, a call of `kind`, was stopped. `wrote` says an earlier call of this
/// command wrote, or may have. A stopped write is never answered with the
/// longer limit alone: the record is read first.
fn next_step(kind: Kind, args: &[&str], wrote: bool) -> String {
    match kind {
        Kind::Read if wrote => format!(
            "This read wrote nothing, but the command had already written to koto: read the question's history (`koto decisions history <identity>`) before running it again. {}",
            give_longer()
        ),
        Kind::Read => format!(
            "It was a read and nothing was written, so running the command again is safe. {}",
            give_longer()
        ),
        Kind::Repeatable => format!(
            "Whether it landed isn't known, but koto takes the same call again without recording anything twice, so running the command again is safe. {}",
            give_longer()
        ),
        Kind::Write => format!(
            "It was a write, and whether it landed isn't known: read {} first, and run the command again only if the record isn't there. {}{}",
            where_it_shows(args),
            if_it_landed(args),
            give_longer()
        ),
    }
}

/// Where a write shows once it landed. `decisions record` prints the id it
/// gives, so a stopped one has none to look up: the session's list has it.
fn where_it_shows(args: &[&str]) -> String {
    match args {
        // The content is stored by a later call, so the question alone is no
        // use to anyone, and raising beside it would leave two.
        ["decisions", "record", "--kind=escalate", .., session] => {
            format!("the session's questions (`koto decisions list --format v1 --kind escalate {session}`)")
        }
        ["decisions", "record", .., session] => {
            format!("the session's decisions (`koto decisions list --format v1 {session}`) and the question's history (`koto decisions history <identity>`), if it has one,")
        }
        _ => "the question's history (`koto decisions history <identity>`)".into(),
    }
}

/// What to do with a record that did land, when leaving it there is wrong:
/// a question whose raise stopped here has no content and can't be put to
/// anyone, so it is withdrawn before it is raised again.
fn if_it_landed(args: &[&str]) -> String {
    match args {
        ["decisions", "record", "--kind=escalate", .., session] => format!(
            "If the question is there, it has no content and can't be put to anyone: withdraw it (`shirabe question withdraw <session id>/<decision id> --in {session} --reason <why>`), then raise it again. "
        ),
        _ => String::new(),
    }
}

fn timed_out(args: &[&str], bound: Duration) -> Refused {
    let what = if bound >= call_timeout() {
        format!(
            "`{}` did not finish within {} seconds and was stopped (koto took longer than shirabe waits)",
            command_line(args),
            bound.as_secs()
        )
    } else {
        format!(
            "`{}` did not finish within {:.1} seconds, the time left before the deadline these reads share, and was stopped (koto's read of the store was slow)",
            command_line(args),
            bound.as_secs_f64()
        )
    };
    let next = next_step(kind_of(args), args, WROTE.load(Ordering::SeqCst));
    stopped(what, &next)
}

fn no_time(args: &[&str]) -> Refused {
    // Never started, so it wrote nothing whatever it was.
    let next = next_step(Kind::Read, args, WROTE.load(Ordering::SeqCst));
    stopped(
        format!(
            "`{}` was not started: the deadline these reads share had passed",
            command_line(args)
        ),
        &next,
    )
}

fn stopped(what: String, next: &str) -> Refused {
    Refused {
        code: TIMEOUT_CODE.into(),
        field: None,
        check: None,
        reason: None,
        session: None,
        machine: None,
        error: format!("{what}. {next}"),
        fields: Vec::new(),
        stopped: Some(what),
    }
}

/// The code a refusal carries when koto exited non-zero without printing a
/// `code` of its own (or couldn't be run at all).
pub const NO_CODE: &str = "koto_failed";

/// The code a call carries when koto exited 0 and printed nothing but white
/// space where its answer should be ([`no_answer`]).
const NO_ANSWER_CODE: &str = "koto_no_answer";

/// The code a koto call that ran past its limit carries.
pub const TIMEOUT_CODE: &str = "koto_timeout";

fn not_run(args: &[&str], e: ExecError) -> Refused {
    match e {
        ExecError::TimedOut(bound) => timed_out(args, bound),
        ExecError::NoTime => no_time(args),
        ExecError::NotFound => Refused {
            code: "koto_failed".into(),
            field: None,
            check: None,
            reason: None,
            session: None,
            machine: None,
            fields: Vec::new(),
            stopped: None,
            error: "koto could not be run: no `koto` on PATH".into(),
        },
        ExecError::Spawn(e) => Refused {
            code: "koto_failed".into(),
            field: None,
            check: None,
            reason: None,
            session: None,
            machine: None,
            fields: Vec::new(),
            stopped: None,
            error: format!("koto could not be run: {e}"),
        },
    }
}

/// A koto refusal, as koto printed it.
#[derive(Debug, Clone)]
pub struct Refused {
    pub code: String,
    pub field: Option<String>,
    pub check: Option<String>,
    /// koto's own word for why, when it gives one beside the code.
    pub reason: Option<String>,
    /// The session the refusal is about and the machine it runs on, when koto
    /// names them (`session_elsewhere`, `session_place_unread`).
    pub session: Option<String>,
    pub machine: Option<String>,
    /// For a call stopped at a limit, what stopped, without the advice
    /// `error` adds: a caller that already undid the write gives its own.
    pub stopped: Option<String>,
    pub error: String,
    /// The names of the fields koto printed the refusal with, at its top
    /// level. Empty when koto printed none, or didn't answer.
    pub fields: Vec<String>,
}

/// The fields koto 0.65.0 prints its refusal of an answer in the asker's own
/// session with, all of them.
const ASKED_HERE_FIELDS: [&str; 4] = ["code", "command", "error", "field"];

impl Refused {
    /// koto's refusal to record an answer in the session that asked, exactly
    /// as koto up to 0.65.0 prints it: the code, the field, and no field
    /// more or less. It is the one refusal that lets `answer` close a
    /// question, so it is told by its whole shape and never by its sentence.
    /// If koto ever adds a field to it, picks stay kept, and close nothing,
    /// until shirabe knows what that field means.
    pub fn asked_here(&self) -> bool {
        self.names_the_asker()
            && self.fields.len() == ASKED_HERE_FIELDS.len()
            && ASKED_HERE_FIELDS
                .iter()
                .all(|k| self.fields.iter().any(|f| f == k))
    }

    /// The code and field of [`Refused::asked_here`], whatever else koto
    /// printed beside them.
    pub fn names_the_asker(&self) -> bool {
        self.code == "invalid_decision" && self.field.as_deref() == Some("in")
    }

    pub fn timed_out(&self) -> bool {
        self.code == TIMEOUT_CODE
    }

    /// koto exited 0 with nothing but white space printed ([`no_answer`]).
    pub fn no_answer(&self) -> bool {
        self.code == NO_ANSWER_CODE
    }

    /// koto's refusal to print a question's stored content because it is
    /// incomplete (tsukumogami/koto#1304), read from the `code` and `reason`
    /// koto printed and never from its message. The caller treats it as it
    /// treats content whose hash it checked itself.
    pub fn content_mismatch(&self) -> bool {
        self.code == "invalid_decision" && self.reason.as_deref() == Some("content_mismatch")
    }

    /// koto's own answer that the thing asked for is not there, read from
    /// the `code` koto printed: `decision_not_found` for a question or its
    /// content, `session_not_found` for a session. Any other code, a timeout
    /// or `session_lookup_failed` included, is koto not answering, and the
    /// command stops on it, whatever its message says. The message is read
    /// only when koto printed no code ([`NO_CODE`]): koto 0.51.0 and older
    /// answer a missing session with `session '<name>' does not exist` alone.
    pub fn not_found(&self) -> bool {
        match self.code.as_str() {
            "decision_not_found" | "session_not_found" => true,
            NO_CODE => {
                self.error.starts_with("session '") && self.error.ends_with("' does not exist")
            }
            _ => false,
        }
    }
}

/// The check name in a `prompt_unverified` message: `fails the '<check>' check`.
fn check_of(error: &str) -> Option<String> {
    let start = error.find("fails the '")? + "fails the '".len();
    let rest = &error[start..];
    let end = rest.find('\'')?;
    Some(rest[..end].to_string())
}

/// koto's refusal from a call that exited non-zero. koto prints
/// `{"code", "error", "field"}`, and from the combined read
/// `{"error": {"code", "message"}, "v": 1}`.
fn refusal(args: &[&str], out: &Output) -> Refused {
    let parsed: Option<Value> = serde_json::from_slice(&out.stdout).ok();
    let nested = parsed
        .as_ref()
        .and_then(|v| v.get("error"))
        .filter(|e| e.is_object());
    let get = |k: &str| {
        nested
            .or(parsed.as_ref())
            .and_then(|v| v.get(k))
            .and_then(Value::as_str)
            .map(str::to_string)
    };
    let message = if nested.is_some() { "message" } else { "error" };
    let error = get(message).unwrap_or_else(|| {
        let e = String::from_utf8_lossy(&out.stderr).trim().to_string();
        if e.is_empty() {
            format!("{} exited {}", command_line(args), out.code.unwrap_or(-1))
        } else {
            e
        }
    });
    Refused {
        code: get("code").unwrap_or_else(|| NO_CODE.into()),
        field: get("field"),
        check: check_of(&error),
        reason: get("reason"),
        session: get("session"),
        machine: get("machine"),
        stopped: None,
        error,
        fields: parsed
            .as_ref()
            .and_then(Value::as_object)
            .map(|o| o.keys().cloned().collect())
            .unwrap_or_default(),
    }
}

/// Run koto with `args` and parse its stdout as JSON.
pub fn run(args: &[&str]) -> Result<Value, Refused> {
    run_input(args, None)
}

/// [`run`], with `input` written to koto's standard input, for a value that
/// must stay out of the process list.
pub fn run_input(args: &[&str], input: Option<&[u8]>) -> Result<Value, Refused> {
    let out = exec(args, input).map_err(|e| not_run(args, e))?;
    if !out.ok {
        return Err(refusal(args, &out));
    }
    serde_json::from_slice(&out.stdout).map_err(|_| Refused {
        code: "koto_output".into(),
        field: None,
        check: None,
        reason: None,
        session: None,
        machine: None,
        fields: Vec::new(),
        stopped: None,
        error: format!("{} printed something that is not JSON", command_line(args)),
    })
}

/// The error for a call that exited 0 and printed nothing but white space, if
/// that, where its answer should be.
pub fn no_answer(args: &[&str]) -> Refused {
    Refused {
        code: NO_ANSWER_CODE.into(),
        field: None,
        check: None,
        reason: None,
        session: None,
        machine: None,
        fields: Vec::new(),
        stopped: None,
        error: format!("{} printed no answer", command_line(args)),
    }
}

/// Run koto and return its stdout unchanged (for `content read`).
pub fn run_raw(args: &[&str]) -> Result<Vec<u8>, Refused> {
    run_raw_input(args, None)
}

/// [`run_raw`], with `input` written to koto's standard input.
pub fn run_raw_input(args: &[&str], input: Option<&[u8]>) -> Result<Vec<u8>, Refused> {
    let out = exec(args, input).map_err(|e| not_run(args, e))?;
    if out.ok {
        Ok(out.stdout)
    } else {
        Err(refusal(args, &out))
    }
}

/// Run a koto read and return its stdout unchanged, stopped right at the
/// limit [`by`] set. [`run_raw`] asks koto whether it takes a deadline flag
/// first, and lets a call that carries the flag run [`DEADLINE_BACKSTOP`]
/// past its limit: a call and a wait the first prompt has no time for.
pub fn read_raw(args: &[&str]) -> Result<Vec<u8>, Refused> {
    let out = read_out(args).map_err(|e| not_run(args, e))?;
    if out.ok {
        Ok(out.stdout)
    } else {
        Err(refusal(args, &out))
    }
}

/// What koto answered the read `args`, a refusal included.
fn read_out(args: &[&str]) -> Result<Output, ExecError> {
    exec_for(args, bound_now().ok_or(ExecError::NoTime)?, None)
}

/// [`read_raw`], with koto's JSON parsed.
pub fn read(args: &[&str]) -> Result<Value, Refused> {
    serde_json::from_slice(&read_raw(args)?).map_err(|_| Refused {
        code: "koto_output".into(),
        field: None,
        check: None,
        reason: None,
        session: None,
        machine: None,
        fields: Vec::new(),
        stopped: None,
        error: format!("{} printed something that is not JSON", command_line(args)),
    })
}

/// Whether koto says that it holds no session or anchor named `name`. koto's
/// refusal of a list at that name doesn't tell this apart from other faults
/// by its code, and `session origin` gives none. `session reports` lists the
/// sessions it doesn't know in a field of its own, `unknown`, on standard
/// error, so no sentence is read here. Any other failure is no answer, so
/// false.
pub fn holds_none(name: &str) -> bool {
    let Ok(out) = read_out(&["session", "reports", "--json", "--", name]) else {
        return false;
    };
    let said: Value = serde_json::from_slice(&out.stderr).unwrap_or_default();
    let unknown = said.get("unknown").and_then(Value::as_array);
    !out.ok && unknown.is_some_and(|u| u.iter().any(|n| n == name))
}

/// The error for a listing that printed JSON with no `questions` list.
pub fn not_a_list(args: &[&str]) -> Refused {
    Refused {
        code: "koto_output".into(),
        field: None,
        check: None,
        reason: None,
        session: None,
        machine: None,
        fields: Vec::new(),
        stopped: None,
        error: format!("{} printed no `questions` list", command_line(args)),
    }
}

/// The name and session id of every session `koto session list` prints one
/// for. A session held only on another machine is listed with no id, so it
/// is left out.
pub fn session_ids() -> Result<Vec<(String, String)>, Refused> {
    let list = ["session", "list"];
    let rows = run(&list)?;
    let Some(rows) = rows.as_array() else {
        return Err(Refused {
            code: "koto_output".into(),
            field: None,
            check: None,
            reason: None,
            session: None,
            machine: None,
            fields: Vec::new(),
            stopped: None,
            error: format!(
                "{} printed something that is not a list",
                command_line(&list)
            ),
        });
    };
    let of = |row: &Value, key: &str| row.get(key).and_then(Value::as_str).map(str::to_string);
    Ok(rows
        .iter()
        .filter_map(|row| Some((of(row, "id")?, of(row, "session_id")?)))
        .collect())
}

/// The runs before and after `session` in its succession chain (`koto
/// session chain --json`), nearest last in the first list and nearest first
/// in the second. `Ok(None)` only when this koto has no `session chain`
/// command: the caller lists as if the session had no predecessor or
/// successor. Every other failure (a timeout, a koto error, a chain that
/// doesn't name the session) is `Err` with the reason, so the caller can say
/// the chain went unread rather than drop what was carried in. The read is
/// local and touches only the chain's members.
pub fn succession(session: &str) -> Result<Option<(Vec<String>, Vec<String>)>, String> {
    let v = match run(&["session", "chain", "--json", "--", session]) {
        Ok(v) => v,
        Err(r) if r.error.contains("unrecognized subcommand") => return Ok(None),
        Err(r) => return Err(r.error),
    };
    let names: Vec<String> = v
        .get("stretches")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[])
        .iter()
        .filter_map(|s| s.get("members").and_then(Value::as_array))
        .flatten()
        .filter_map(|m| m.get("name").and_then(Value::as_str).map(str::to_string))
        .collect();
    let at = names
        .iter()
        .position(|n| n == session)
        .ok_or_else(|| format!("koto session chain printed no chain naming {session}"))?;
    Ok(Some((names[..at].to_vec(), names[at + 1..].to_vec())))
}

/// Where `session` stands in its succession chain (`koto session chain
/// --json`): the run it superseded, the runs that superseded it in turn
/// (nearest first, so the last is the newest), and every member of its
/// stretch. koto lists a member only once it has verified the hop to it (a
/// hop it can't verify ends the stretch), so a `supersede` join between two
/// listed members is a confirmed supersede. A `continues` join without the
/// fence is no supersede. `complete` is koto's own word that nothing cut the
/// stretch short; without it a successor may be missing, so the last member
/// isn't known to be the newest. A koto with no `session chain` command, or a
/// chain that doesn't name the session, gives an empty value.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Succession {
    pub superseded: Option<String>,
    pub successors: Vec<String>,
    pub members: Vec<String>,
    pub complete: bool,
}

pub fn supersedes(session: &str) -> Result<Succession, Refused> {
    let v = match run(&["session", "chain", "--json", "--", session]) {
        Ok(v) => v,
        Err(r) if r.error.contains("unrecognized subcommand") => return Ok(Succession::default()),
        Err(r) => return Err(r),
    };
    Ok(succession_of(&v, session))
}

fn succession_of(v: &Value, session: &str) -> Succession {
    let stretches = v
        .get("stretches")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[]);
    for s in stretches {
        let members = s
            .get("members")
            .and_then(Value::as_array)
            .map(Vec::as_slice)
            .unwrap_or(&[]);
        let name = |m: &Value| m.get("name").and_then(Value::as_str).map(str::to_string);
        let by_supersede =
            |m: &Value| m.get("joined_by").and_then(Value::as_str) == Some("supersede");
        let Some(at) = members
            .iter()
            .position(|m| name(m).as_deref() == Some(session))
        else {
            continue;
        };
        let superseded = if at > 0 && by_supersede(&members[at]) {
            name(&members[at - 1])
        } else {
            None
        };
        let successors = members[at + 1..]
            .iter()
            .take_while(|m| by_supersede(m))
            .filter_map(name)
            .collect();
        return Succession {
            superseded,
            successors,
            members: members.iter().filter_map(name).collect(),
            complete: s.get("complete").and_then(Value::as_bool) == Some(true),
        };
    }
    Succession::default()
}

/// Whether koto records `session` as cancelled: its own member in `koto
/// session hierarchy --json` carries `close_kind` `cancelled`. `koto status`
/// doesn't say; a cancelled run reads as not terminal there.
pub fn cancelled(session: &str) -> Result<bool, Refused> {
    let h = run(&["session", "hierarchy", "--json", "--", session])?;
    Ok(member(&h, session)
        .and_then(|m| m.get("close_kind"))
        .and_then(Value::as_str)
        == Some("cancelled"))
}

/// [`cancelled`], or `None` when the listing leaves it open: `session` isn't
/// among its members, carries no `close_kind` there, or may be among those
/// koto couldn't read.
pub fn cancelled_if_shown(session: &str) -> Result<Option<bool>, Refused> {
    let h = run(&["session", "hierarchy", "--json", "--", session])?;
    let Some(m) = member(&h, session) else {
        return Ok(None);
    };
    let read = h
        .get("unreadable")
        .and_then(Value::as_array)
        .is_some_and(|us| {
            !us.iter()
                .any(|u| u.get("name").and_then(Value::as_str) == Some(session))
        });
    Ok(m.get("close_kind")
        .filter(|_| read)
        .map(|k| k.as_str() == Some("cancelled")))
}

/// `session`'s own member in what `koto session hierarchy --json` printed.
fn member<'a>(hierarchy: &'a Value, session: &str) -> Option<&'a Value> {
    hierarchy
        .get("members")?
        .as_array()?
        .iter()
        .find(|m| m.get("name").and_then(Value::as_str) == Some(session))
}

/// Whether koto shows `session` still running: listed `alive`, with a `null`
/// `close_kind`, and not among the listing's `unreadable`. A `null` alone
/// doesn't show it, since koto also prints one, with `alive` true, for a
/// session whose log it can't read, and one for a session it doesn't hold.
fn running(session: &str) -> Result<bool, Refused> {
    let h = run(&["session", "hierarchy", "--json", "--", session])?;
    let read = h
        .get("unreadable")
        .and_then(Value::as_array)
        .is_some_and(|us| {
            !us.iter()
                .any(|u| u.get("name").and_then(Value::as_str) == Some(session))
        });
    Ok(read
        && member(&h, session).is_some_and(|m| {
            m.get("alive").and_then(Value::as_bool) == Some(true)
                && m.get("close_kind").is_some_and(Value::is_null)
        }))
}

/// Whether koto shows `session` still in its own place: its chain is complete
/// and no run continues or supersedes it, it is still running, and no carry
/// names a run that took it over. A finished run isn't in its place: one that
/// ended may have handed its work to a run koto has no link to. `false` when
/// koto's answers don't show it; an error when one of them can't be read. A
/// caller that lets something through on this takes both as no.
pub fn in_place(session: &str) -> Result<bool, Refused> {
    let chain = supersedes(session)?;
    if !chain.complete || chain.members.last().map(String::as_str) != Some(session) {
        return Ok(false);
    }
    if !running(session)? {
        return Ok(false);
    }
    // Not `carried_by`, which reads a failed get as no carry.
    let keys = run(&["context", "list", "--", session])?;
    Ok(keys
        .as_array()
        .is_some_and(|ks| !ks.iter().any(|k| k.as_str() == Some(CARRIED_BY))))
}

/// The context key a `/coordinate` carry writes in the run it carried, naming
/// the new run that now holds its record. The carry joins the new run to the
/// old one only from the new run's side (`chain/parent`), and isn't a koto
/// supersede, so `koto session chain` never reports it; this key is the one
/// forward pointer.
pub const CARRIED_BY: &str = "coord/carried-by";

/// The run that carried `session`, from its [`CARRIED_BY`] key. `None` when
/// the key is absent, empty, or the read fails: the caller then takes
/// `session` as carried by nothing.
pub fn carried_by(session: &str) -> Option<String> {
    let raw = run_raw(&["context", "get", "--", session, CARRIED_BY]).ok()?;
    let name = String::from_utf8(raw).ok()?;
    let name = name.trim();
    (!name.is_empty()).then(|| name.to_string())
}

/// The run `session`'s `coord/predecessor` key names. `None` when the key
/// is absent, empty, names `session` itself, or the read fails.
fn predecessor(session: &str) -> Option<String> {
    let raw = run_raw(&["context", "get", "--", session, "coord/predecessor"]).ok()?;
    let pred = String::from_utf8(raw).ok()?;
    let pred = pred.trim();
    (!pred.is_empty() && pred != session).then(|| pred.to_string())
}

/// The run `session` was carried into: the run its [`CARRIED_BY`] key
/// names, counted only when that run's `coord/predecessor` names `session`
/// back. A key left behind by a carry that didn't hold (or written by hand)
/// then names no successor, and the raise and the pending listing, which
/// reads the same pair from the other end ([`carried_from`]), agree on
/// every carry. `None` when either key is absent or a read fails.
pub fn carried_to(session: &str) -> Option<String> {
    let to = carried_by(session)?;
    (predecessor(&to).as_deref() == Some(session)).then_some(to)
}

/// [`carried_to`], with a read that fails an error rather than no carry. A
/// key naming a run koto answers it doesn't hold still names no successor.
pub fn carried_to_read(session: &str) -> Result<Option<String>, Refused> {
    let Some(to) = context_text(session, CARRIED_BY)? else {
        return Ok(None);
    };
    let back = match context_text(&to, "coord/predecessor") {
        Err(r) if r.not_found() => None,
        read => read?,
    };
    Ok((back.as_deref() == Some(session)).then_some(to))
}

/// The text `session`'s context key `key` holds, trimmed; `None` when koto
/// lists no such key, or it is empty.
pub fn context_text(session: &str, key: &str) -> Result<Option<String>, Refused> {
    context_text_in(&context_keys(session)?, session, key)
}

/// The names of `session`'s context keys. koto answers a name it holds no
/// session for with an empty list too.
pub fn context_keys(session: &str) -> Result<Vec<String>, Refused> {
    let list = ["context", "list", "--", session];
    let keys = run(&list)?;
    let names = |a: &Vec<Value>| {
        a.iter()
            .map(|k| k.as_str().map(str::to_string))
            .collect::<Option<Vec<_>>>()
    };
    keys.as_array().and_then(names).ok_or_else(|| Refused {
        code: "koto_output".into(),
        field: None,
        check: None,
        reason: None,
        session: None,
        machine: None,
        fields: Vec::new(),
        stopped: None,
        error: format!("{} printed no list of keys", command_line(&list)),
    })
}

/// [`context_text`], with `session`'s keys already listed.
fn context_text_in(keys: &[String], session: &str, key: &str) -> Result<Option<String>, Refused> {
    if !keys.iter().any(|k| k == key) {
        return Ok(None);
    }
    let raw = run_raw(&["context", "get", "--", session, key])?;
    let text = String::from_utf8_lossy(&raw).trim().to_string();
    Ok((!text.is_empty()).then_some(text))
}

/// The run `session` was carried from: the run its `coord/predecessor` key
/// names, counted only when that run's [`CARRIED_BY`] names `session` back.
/// `coord/predecessor` also names a run a takeover fenced or a brief started
/// from, which never point forward, so the pair is what marks a carry. `None`
/// when either key is absent or a read fails.
pub fn carried_from(session: &str) -> Option<String> {
    let pred = predecessor(session)?;
    (carried_by(&pred).as_deref() == Some(session)).then_some(pred)
}

/// [`carried_from`], with a read that fails an error rather than no carry.
/// The keys are listed before one is read, so a run without them leaves no
/// trace of the look: koto notes each read of a key in the run's own folder.
/// `keys` are `session`'s, when the caller has listed them.
pub fn carried_from_read(
    session: &str,
    keys: Option<&[String]>,
) -> Result<Option<String>, Refused> {
    const PREDECESSOR: &str = "coord/predecessor";
    let pred = match keys {
        Some(keys) => context_text_in(keys, session, PREDECESSOR)?,
        None => context_text(session, PREDECESSOR)?,
    };
    let Some(pred) = pred else {
        return Ok(None);
    };
    if pred == session {
        return Ok(None);
    }
    let forward = match context_text(&pred, CARRIED_BY) {
        Err(r) if r.not_found() => None,
        read => read?,
    };
    Ok((forward.as_deref() == Some(session)).then_some(pred))
}

pub struct History {
    pub raw: Value,
}

impl History {
    pub fn read(identity: &str) -> Result<History, Refused> {
        run(&["decisions", "history", "--", identity]).map(|raw| History { raw })
    }
    fn q(&self, key: &str) -> Option<&Value> {
        self.raw.get("question").and_then(|q| q.get(key))
    }
    pub fn raiser(&self) -> String {
        self.raw
            .pointer("/raiser/name")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string()
    }
    pub fn id(&self) -> String {
        self.q("id")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string()
    }
    pub fn packet(&self) -> Option<String> {
        self.q("packet").and_then(Value::as_str).map(str::to_string)
    }
    pub fn open(&self) -> bool {
        self.raw
            .get("open")
            .and_then(Value::as_bool)
            .unwrap_or(false)
    }
    pub fn answer(&self) -> Option<&Value> {
        self.raw.get("answer").filter(|a| !a.is_null())
    }
    /// The entry in effect that closed the question: an answer, or a close
    /// koto keeps apart from answers (settled on the owner's quoted words, or
    /// no longer needed).
    pub fn closing(&self) -> Option<&Value> {
        self.answer()
            .or_else(|| self.raw.get("closed_by").filter(|c| !c.is_null()))
    }
    pub fn entries(&self) -> &[Value] {
        self.listed().unwrap_or(&[])
    }
    /// As [`History::entries`], with `None` where koto printed no list, for a
    /// caller an empty list would mislead.
    pub fn listed(&self) -> Option<&[Value]> {
        self.raw
            .get("entries")
            .and_then(Value::as_array)
            .map(Vec::as_slice)
    }
    /// The identity of the question this one was handed on from, when a
    /// session inherited it.
    pub fn adopted_from(&self) -> Option<&str> {
        self.q("adopted_from").and_then(Value::as_str)
    }
    /// Whether the question was raised with options of its own. koto takes no
    /// later pick on one that has an answer.
    pub fn has_options(&self) -> bool {
        self.q("options").is_some_and(Value::is_array)
    }

    /// Whether any counted carry moved the question while it waited on
    /// `person`: the addressee in effect just before that carry, the raise's
    /// recipient as every counted pass-up and carry before it readdressed
    /// it, was that person. koto's carry readdresses the question to the
    /// session that holds it now, but a carry only moves where the question
    /// is listed: a question the owner was to answer stays the owner's.
    pub fn carried_from_person(&self, person: &str) -> bool {
        let counts = |e: &Value| e.get("counted").and_then(Value::as_bool) != Some(false);
        // Every counted carry is read, not only the first: a question passed
        // up to the person after one carry and carried again stays theirs.
        // koto names the addressee a carry moved the question away from as
        // `from`; where it doesn't, the addressee is followed through each
        // pass-up (`recipient`) and carry (`to`).
        let mut to = super::recipient_string(self.q("recipient").unwrap_or(&Value::Null));
        for e in self.entries() {
            if !counts(e) {
                continue;
            }
            match e.get("entry").and_then(Value::as_str) {
                Some("pass-up") => {
                    if let Some(t) = e.get("recipient").or_else(|| e.get("to")) {
                        to = super::recipient_string(t);
                    }
                }
                Some("carried") => {
                    let from = e
                        .get("from")
                        .map(super::recipient_string)
                        .unwrap_or_else(|| to.clone());
                    if from.as_str() == Some(person) {
                        return true;
                    }
                    if let Some(t) = e.get("to") {
                        to = super::recipient_string(t);
                    }
                }
                _ => {}
            }
        }
        false
    }
}

/// koto's `prompt_header` for a question, from `koto decisions show`.
pub fn prompt_header(raiser: &str, id: &str) -> Result<String, Refused> {
    let shown = run(&["decisions", "show", "--", raiser, id])?;
    shown
        .get("prompt_header")
        .and_then(Value::as_str)
        .map(str::to_string)
        .ok_or_else(|| Refused {
            code: "no_packet".into(),
            field: None,
            check: None,
            reason: None,
            session: None,
            machine: None,
            fields: Vec::new(),
            stopped: None,
            error: format!(
                "koto shows no prompt_header for {raiser}:{id}: the question carries no packet"
            ),
        })
}

/// The prompt header koto would print for the question `identity`, derived
/// here rather than read. It mirrors koto's `decisions::prompt::tag`: `#`
/// and the first 11 hex characters of the SHA-256 of the identity
/// (`<session id>/<decision id>`).
///
/// It exists only because `koto decisions show` can run for minutes on a
/// large store (tsukumogami/koto#841), and `render` uses it only when that
/// read timed out or was not started. koto checks an answer's prompt against
/// the question itself, so a header that drifted from koto's makes koto
/// refuse the answer, which stays owed; it never records a wrong one. Remove
/// it once koto#841's fast single-question read is released and backfilled.
pub fn derived_header(identity: &str) -> String {
    use sha2::{Digest, Sha256};
    let digest = Sha256::digest(identity.as_bytes());
    let hex: String = digest.iter().map(|b| format!("{b:02x}")).collect();
    format!("#{}", &hex[..11])
}

#[cfg(test)]
mod tests {
    use super::*;

    /// What koto refused with, printed as `out`.
    fn refused_with(out: &str) -> Refused {
        let out = Output {
            ok: false,
            code: Some(2),
            stdout: out.as_bytes().to_vec(),
            stderr: Vec::new(),
        };
        refusal(&["decisions", "answer"], &out)
    }

    /// koto 0.65.0's refusal of an answer in the asker's own session, and
    /// everything near it: only the first is the one that closes a question.
    #[test]
    fn only_the_old_refusal_as_koto_prints_it_says_that_this_session_asked() {
        let old = r#"{"code":"invalid_decision","command":"decisions answer","error":"an answer is recorded in the session it is given in, never in the asker's","field":"in"}"#;
        assert!(refused_with(old).asked_here());
        // koto's sentence decides nothing.
        assert!(refused_with(&old.replace("an answer is", "it's")).asked_here());
        for (from, to) in [
            (r#""field":"in"}"#, r#""field":"in","scope":"tree"}"#),
            (r#""field":"in"}"#, r#""field":"in","reason":null}"#),
            (r#""command":"decisions answer","#, ""),
            // Four fields, one of them another.
            (r#""command":"#, r#""scope":"#),
            (r#""field":"in""#, r#""field":"by""#),
            (r#""field":"in""#, r#""field":null"#),
            ("invalid_decision", "agent_session_unknown"),
        ] {
            let other = old.replace(from, to);
            assert_ne!(other, old);
            assert!(!refused_with(&other).asked_here(), "{other}");
        }
        let nested = r#"{"error":{"code":"invalid_decision","message":"m","field":"in"},"v":1}"#;
        assert!(!refused_with(nested).asked_here());
        assert!(!no_answer(&["decisions", "answer"]).asked_here());
    }

    #[test]
    fn the_derived_header_is_hash_and_eleven_hex_characters() {
        // `printf %s sid-a/1 | shasum -a 256` begins eb7685852ec. The
        // stand-in's `show` is pinned against it in tests/question_slow_reads.rs.
        assert_eq!(derived_header("sid-a/1"), "#eb7685852ec");
    }

    #[test]
    fn the_deadline_flag_goes_only_on_list_show_open_and_content_read() {
        let takes: [(&[&str], Option<usize>); 12] = [
            (&["decisions", "show", "--", "s", "1"], Some(2)),
            (&["decisions", "open", "--person=owner"], Some(2)),
            (&["decisions", "list", "--format", "v1"], Some(2)),
            (&["decisions", "content", "read", "--", "sid-a/1"], Some(3)),
            (&["decisions", "show", "--help"], None),
            (&["decisions", "content", "write", "--", "s"], None),
            (&["decisions", "history", "--", "x"], None),
            (&["decisions", "precedent", "--chain=s"], None),
            (&["decisions", "attempts", "--in=s"], None),
            (&["decisions", "chain", "--", "s"], None),
            (&["decisions", "answer", "--in", "s"], None),
            (&["session", "list"], None),
        ];
        for (args, words) in takes {
            assert_eq!(takes_deadline(args), words, "{args:?}");
        }
    }

    /// koto's refusal as `refusal` reads it from one JSON object on stdout.
    fn refused_from(obj: &str) -> Refused {
        let out = Output {
            ok: false,
            code: Some(2),
            stdout: obj.as_bytes().to_vec(),
            stderr: Vec::new(),
        };
        refusal(&["session", "origin", "--", "s"], &out)
    }

    #[test]
    fn the_combined_reads_nested_refusal_keeps_its_code_and_message() {
        let r = refused_from(
            r#"{"error":{"code":"no_anchor","message":"no anchor named 'a' in the local store"},"v":1}"#,
        );
        assert_eq!(r.code, "no_anchor");
        assert_eq!(r.error, "no anchor named 'a' in the local store");
    }

    #[test]
    fn not_found_follows_the_code_not_the_message() {
        // The code says not found: the message doesn't matter.
        for obj in [
            r#"{"error":"session 's' does not exist","code":"decision_not_found"}"#,
            r#"{"error":"the bucket could not be reached","code":"decision_not_found"}"#,
            r#"{"error":"anything at all","code":"session_not_found"}"#,
        ] {
            assert!(refused_from(obj).not_found(), "{obj}");
        }
        // The same messages with another code are koto not answering.
        for obj in [
            r#"{"error":"session 's' does not exist","code":"session_lookup_failed","reason":"unreachable"}"#,
            r#"{"error":"session 's' does not exist","code":"push_owed","owed":[{"object":"state_log"}]}"#,
            r#"{"error":"decision not found","code":"store_mismatch"}"#,
        ] {
            assert!(!refused_from(obj).not_found(), "{obj}");
        }
    }

    #[test]
    fn a_refusal_without_a_code_is_read_by_its_message() {
        // koto 0.51.0 and older print no code for a missing session.
        let r =
            refused_from(r#"{"command":"session origin","error":"session 's' does not exist"}"#);
        assert_eq!(r.code, NO_CODE);
        assert!(r.not_found());
        let r = refused_from(
            r#"{"command":"session origin","error":"the bucket could not be reached"}"#,
        );
        assert!(!r.not_found());
    }

    #[test]
    fn a_call_past_the_deadline_is_not_started() {
        // No process is spawned, so this holds with or without koto on PATH.
        let past = Instant::now() - Duration::from_secs(1);
        let r = by(past, || run(&["session", "list"])).unwrap_err();
        assert!(r.timed_out(), "{r:?}");
        assert!(r.error.contains("was not started"), "{}", r.error);
        assert!(r.error.contains("koto session list"), "{}", r.error);
    }

    #[test]
    fn the_bound_is_the_lesser_of_the_call_timeout_and_the_time_left() {
        assert_eq!(bound_now(), Some(CALL_TIMEOUT));
        let near = Instant::now() + Duration::from_secs(2);
        let b = by(near, bound_now).unwrap();
        assert!(b <= Duration::from_secs(2), "{b:?}");
        let far = Instant::now() + Duration::from_secs(60);
        assert_eq!(by(far, bound_now), Some(CALL_TIMEOUT));
        // The deadline ends with `by`, nested ones included.
        by(far, || {
            by(near, || ());
            assert_eq!(bound_now(), Some(CALL_TIMEOUT));
        });
        assert_eq!(bound_now(), Some(CALL_TIMEOUT));
    }

    #[test]
    fn pooled_keeps_order_bounds_concurrency_and_carries_the_deadline() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        let live = AtomicUsize::new(0);
        let peak = AtomicUsize::new(0);
        let items: Vec<usize> = (0..20).collect();
        let near = Instant::now() + Duration::from_secs(30);
        let out = by(near, || {
            pooled(&items, 4, |i| {
                let now = live.fetch_add(1, Ordering::SeqCst) + 1;
                peak.fetch_max(now, Ordering::SeqCst);
                std::thread::sleep(Duration::from_millis(20));
                live.fetch_sub(1, Ordering::SeqCst);
                // Each worker is held to the caller's deadline.
                assert!(bound_now().unwrap() <= Duration::from_secs(30));
                assert!(DEADLINE.with(Cell::get).is_some());
                i * 2
            })
        });
        assert_eq!(out, items.iter().map(|i| i * 2).collect::<Vec<_>>());
        let p = peak.load(Ordering::SeqCst);
        assert!((2..=4).contains(&p), "peak {p}");
    }

    /// Wait for `path` to exist, at most `within`.
    fn appears(path: &std::path::Path, within: Duration) -> bool {
        let until = Instant::now() + within;
        while !path.exists() {
            if Instant::now() >= until {
                return false;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        true
    }

    #[test]
    fn a_process_started_beside_an_opening_pipe_does_not_hold_it() {
        // macOS opens a pipe and marks it close-on-exec in two steps. This
        // test stands between them, holding START as a start does, while
        // another thread starts a process that hangs. If that start doesn't
        // wait, the process inherits the pipe and keeps it open while it
        // lives. Linux runs it too, since the pipe here is opened in two
        // steps on both.
        use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
        let dir = std::env::temp_dir().join(format!("shirabe-start-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let (started, release) = (dir.join("started"), dir.join("release"));
        let hang = r#": > "$1"; while [ ! -e "$2" ]; do sleep 0.05; done"#;

        let opening = START.lock().unwrap_or_else(|e| e.into_inner());
        let mut fds = [0; 2];
        assert_eq!(unsafe { libc::pipe(fds.as_mut_ptr()) }, 0);
        let (read, write) = unsafe { (OwnedFd::from_raw_fd(fds[0]), OwnedFd::from_raw_fd(fds[1])) };

        let hung = {
            let (started, release) = (started.clone(), release.clone());
            std::thread::spawn(move || {
                let args = [
                    "-c",
                    hang,
                    "sh",
                    started.to_str().unwrap(),
                    release.to_str().unwrap(),
                ];
                run_bounded("sh", &args, Duration::from_secs(30), None).map(|o| o.ok)
            })
        };
        // Long enough for a start that doesn't wait to have happened.
        let early = appears(&started, Duration::from_secs(1));
        for fd in [&read, &write] {
            let set = unsafe { libc::fcntl(fd.as_raw_fd(), libc::F_SETFD, libc::FD_CLOEXEC) };
            assert_eq!(set, 0);
        }
        drop(opening);
        let ran = appears(&started, Duration::from_secs(10));

        // The process is running and hung. With this end closed, nothing
        // holds the pipe open, so its reader reaches the end.
        drop(write);
        let end = drain(std::fs::File::from(read));
        let open = end.recv_timeout(Duration::from_secs(5)).is_err();
        std::fs::write(&release, "").unwrap();
        let finished = hung.join().unwrap();
        // Another test in this program can start a process in the gap too, and
        // that one doesn't take START. The hung process held the pipe only if
        // its own end is what closes it.
        let held = open && end.recv_timeout(Duration::from_secs(5)).is_ok();
        let _ = std::fs::remove_dir_all(&dir);
        assert!(ran, "the hung process never started");
        assert!(matches!(finished, Ok(true)), "the hung process was stopped");
        assert!(!held, "the hung process holds the other read's pipe");
        assert!(!early, "a process started while a pipe was being opened");
    }

    #[test]
    fn a_start_that_fails_leaves_the_next_one_free() {
        let (tx, rx) = mpsc::channel();
        std::thread::spawn(move || {
            let bound = Duration::from_secs(10);
            let missing = run_bounded("/nonexistent/koto", &[], bound, None);
            let next = run_bounded("sh", &["-c", "echo ran"], bound, None);
            let _ = tx.send((
                matches!(missing, Err(ExecError::NotFound)),
                next.ok().map(|o| o.stdout),
            ));
        });
        let (not_found, next) = rx
            .recv_timeout(Duration::from_secs(30))
            .expect("the start after a failed one never ran");
        assert!(not_found);
        assert_eq!(next.as_deref(), Some(&b"ran\n"[..]));
    }

    #[test]
    fn a_shortened_bound_is_named_in_the_timeout_message() {
        let r = timed_out(&["decisions", "list"], Duration::from_millis(2500));
        assert!(r.error.contains("within 2.5 seconds"), "{}", r.error);
        assert!(r.error.contains("deadline"), "{}", r.error);
        assert!(
            r.error.contains("read of the store was slow"),
            "{}",
            r.error
        );
        let r = timed_out(&["decisions", "list"], CALL_TIMEOUT);
        assert!(r.error.contains("within 10 seconds"), "{}", r.error);
        assert!(
            r.error.contains("koto took longer than shirabe waits"),
            "{}",
            r.error
        );
    }

    #[test]
    fn a_stopped_read_and_a_stopped_write_say_what_to_do_next() {
        let of = |args: &[&str], wrote| next_step(kind_of(args), args, wrote);
        let longer = "set SHIRABE_KOTO_CALL_TIMEOUT=30";

        let read = of(&["decisions", "list", "--", "s"], false);
        assert!(read.contains("nothing was written"), "{read}");
        assert!(read.contains("again is safe"), "{read}");
        assert!(read.contains(longer), "{read}");

        // A write: the record is read before the command is run again, and
        // before the longer limit is named.
        for (args, shown) in [
            (
                &["decisions", "record", "--kind=judgment", "--", "s"][..],
                "koto decisions list --format v1 s",
            ),
            (
                &["decisions", "answer", "--in=s", "--", "r", "1"][..],
                "koto decisions history <identity>",
            ),
        ] {
            let write = of(args, false);
            assert!(write.contains("whether it landed isn't known"), "{write}");
            assert!(write.contains(shown), "{write}");
            assert!(!write.contains("safe"), "{write}");
            assert!(
                write.find("first").unwrap() < write.find(longer).unwrap(),
                "{write}"
            );
        }

        // A read after this command's own write is no longer safe to repeat.
        let after = of(&["decisions", "show", "--", "s", "1"], true);
        assert!(after.contains("already written"), "{after}");
        assert!(after.contains("decisions history"), "{after}");
        assert!(!after.contains("safe"), "{after}");

        let link = of(&["session", "link", "--adopted-by=a", "b"], false);
        assert!(link.contains("again is safe"), "{link}");
        assert!(!link.contains("nothing was written"), "{link}");
    }

    #[test]
    fn a_call_not_known_to_be_a_read_is_taken_as_a_write() {
        for write in [
            &["decisions", "moot", "--", "s", "1"][..],
            &["decisions", "content", "write", "--file=f", "--", "s", "1"],
            &["decisions", "settle-on-intent"],
            &["decisions", "readdress"],
            &["decisions", "reverse"],
            &["something", "new"],
        ] {
            assert_eq!(kind_of(write), Kind::Write, "{write:?}");
        }
        for read in [
            &["version"][..],
            &["decisions", "answer", "--help"],
            &["decisions", "content", "read", "--", "s/1"],
            &["session", "workflows", "--harness-session", "h", "--json"],
            &["owner", "trust", "--list"],
        ] {
            assert_eq!(kind_of(read), Kind::Read, "{read:?}");
        }
    }

    #[test]
    fn the_longer_value_named_is_one_the_variable_takes() {
        assert!(longer_than(10).contains("CALL_TIMEOUT=30 (it is 10 seconds now"));
        assert!(longer_than(2000).contains("CALL_TIMEOUT=3600 "));
        let most = longer_than(3600);
        assert!(most.contains("already 3600, the most"), "{most}");
        assert!(!most.contains("set SHIRABE"), "{most}");
    }

    #[test]
    fn shared_limits_keep_their_proportion_to_one_calls() {
        let secs = Duration::from_secs;
        assert_eq!(Shared::secs(20).at(CALL_TIMEOUT), secs(20));
        assert_eq!(Shared::secs(20).at(secs(30)), secs(60));
        assert_eq!(Shared::secs(20).at(secs(3600)), secs(7200));
        assert_eq!(Shared::secs(8).at(secs(1)), Duration::from_millis(800));
        // Nothing in a test process sets the limit.
        assert_eq!(call_timeout(), CALL_TIMEOUT);
        assert_eq!(Shared::secs(20).now(), secs(20));
    }

    #[test]
    fn the_combined_read_cap_defaults_to_25_seconds() {
        assert_eq!(FLEET_READ_TIMEOUT, Duration::from_secs(25));
    }

    #[test]
    fn the_combined_read_cap_takes_whole_seconds_above_zero() {
        assert_eq!(cap_from("90").unwrap(), Duration::from_secs(90));
        assert_eq!(cap_from(" 3 ").unwrap(), Duration::from_secs(3));
        assert_eq!(cap_from("3600").unwrap(), Duration::from_secs(3600));
        for bad in [
            "0",
            "-5",
            "",
            "abc",
            "1.5",
            "30s",
            "3601",
            "18446744073709551615",
            "99999999999999999999999",
        ] {
            let f = cap_from(bad).unwrap_err();
            assert_eq!(f.code, "usage", "{bad}");
            assert!(f.message.contains(FLEET_READ_TIMEOUT_VAR), "{}", f.message);
            assert!(f.message.contains("above zero"), "{}", f.message);
            assert!(f.message.contains("at most 3600"), "{}", f.message);
        }
    }

    #[test]
    fn a_stopped_combined_read_names_wall_time_cap_and_the_variable() {
        let r = fleet_timed_out(
            &[
                "decisions",
                "open",
                "--person=owner",
                "--at=m",
                "--format=v1",
            ],
            Duration::from_millis(25_040),
            Duration::from_secs(25),
        );
        assert_eq!(r.code, TIMEOUT_CODE);
        assert!(
            r.error.contains("after 25.0 seconds of wall time"),
            "{}",
            r.error
        );
        assert!(r.error.contains("25-second cap"), "{}", r.error);
        // Whether answers must wait depends on what else the caller read.
        assert!(!r.error.contains("answers can't be taken"), "{}", r.error);
        assert!(r.error.contains(FLEET_READ_TIMEOUT_VAR), "{}", r.error);
    }
}
