//! `shirabe completion bash|zsh` and the hidden `shirabe __seat-names`.
//!
//! The two scripts are written by hand and compiled in as they are, from
//! `completion.bash` and `completion.zsh` beside this file. Printing one
//! reads nothing. At Tab, a sourced script runs `shirabe __seat-names --
//! <prefix>` for the seat names after `shirabe dashboard `, and offers what
//! it prints only when it exits 0. The names come from the same walk as the
//! listing, the crate's session names read, which the crate at shirabe's pin
//! doesn't have: the subcommand exits 3 with nothing on stdout, so Tab
//! offers nothing and leaves the command line as typed.

use std::io::Write;
use std::process::ExitCode;

use crate::koto_store::{locate_store, KotoEnv, KotoReader, ProductionAccess, StoreReader};

/// The bash script `shirabe completion bash` prints.
pub const BASH: &str = include_str!("completion.bash");

/// The zsh script `shirabe completion zsh` prints.
pub const ZSH: &str = include_str!("completion.zsh");

/// The hidden subcommand the scripts run for seat names.
pub const SEAT_NAMES: &str = "__seat-names";

/// The shells `shirabe completion` writes a script for.
#[derive(clap::ValueEnum, Debug, Clone, Copy, PartialEq, Eq)]
pub enum Shell {
    Bash,
    Zsh,
}

impl Shell {
    /// The shell's script.
    pub fn script(self) -> &'static str {
        match self {
            Shell::Bash => BASH,
            Shell::Zsh => ZSH,
        }
    }
}

/// `shirabe completion`'s arguments.
#[derive(clap::Args, Debug, Clone)]
pub struct CompletionArgs {
    /// The shell to write the script for.
    #[arg(value_enum)]
    pub shell: Shell,
}

/// `shirabe __seat-names`'s arguments.
#[derive(clap::Args, Debug, Clone, Default)]
pub struct SeatNamesArgs {
    /// Offer only names that start with this.
    #[arg(allow_hyphen_values = true)]
    pub prefix: Option<String>,
}

/// The stderr line of a failed write of the script.
pub const WRITE_FAILED: &str = "shirabe completion: the script couldn't be written to stdout";

/// The stderr line of a refused command line. It repeats no argument.
pub const USAGE_LINE: &str =
    "shirabe completion: usage error: give one shell, bash or zsh, and nothing else";

/// Print the shell's script. Exits 0, or 1 with one stderr line when stdout
/// can't take it.
pub fn run(args: &CompletionArgs) -> ExitCode {
    let mut out = std::io::stdout().lock();
    match out
        .write_all(args.shell.script().as_bytes())
        .and_then(|()| out.flush())
    {
        Ok(()) => ExitCode::SUCCESS,
        Err(_) => {
            eprintln!("{WRITE_FAILED}");
            ExitCode::from(1)
        }
    }
}

/// Print this host's seat names starting with the prefix, one per line,
/// and exit 0; or print nothing and exit 3 when the store can't be read or
/// the names read is missing, as it is at shirabe's pin.
pub fn run_seat_names(args: &SeatNamesArgs) -> ExitCode {
    let (code, line) = seat_names_in(&KotoEnv::from_process(), args.prefix.as_deref());
    eprintln!("shirabe {SEAT_NAMES}: {line}");
    ExitCode::from(code)
}

/// The names read under `env`: the exit code and the stderr line. Nothing
/// reaches stdout until the walk exists.
#[doc(hidden)]
pub fn seat_names_in(env: &KotoEnv, prefix: Option<&str>) -> (u8, String) {
    let located = match locate_store(env) {
        Ok(located) => located,
        Err(e) => return (3, format!("the koto store can't be read: {}", e.phrase())),
    };
    let reader = KotoReader::new(ProductionAccess::new(&located.sessions_dir));
    match reader.session_names(prefix.unwrap_or("")) {
        Err(missing) => (3, format!("required read missing: {}", missing.name())),
        Ok(_) => (1, "this build lists no seat names".to_string()),
    }
}

/// A command line the parser refused, for `shirabe completion` or the
/// hidden names subcommand: exit 2 with one stderr line and nothing on
/// stdout. `None` for any other command.
pub fn parse_failure(command: &str) -> Option<ExitCode> {
    match command {
        "completion" => eprintln!("{USAGE_LINE}"),
        SEAT_NAMES => eprintln!("shirabe {SEAT_NAMES}: usage error: give at most one prefix"),
        _ => return None,
    }
    Some(ExitCode::from(2))
}
