//! Who may see or handle an entry.
//!
//! What a rule has to know about the process that runs a command comes in
//! through [`Caller`], so that this module asks koto nothing and reads no
//! variable itself.

use super::record::{missing, Held, Origin, Place, Record};
use super::settings::Delegate;
use super::Fault;

/// The process that runs a command.
pub trait Caller {
    /// Whether a harness session runs this, by the variable that names it.
    fn in_session(&self) -> bool;
    /// The harness session's id, when it is one koto takes.
    fn session(&self) -> Option<String>;
    /// Whether something says that somebody is there.
    fn attended(&self) -> bool;
    /// Whether something says that nobody is there.
    fn unattended(&self) -> bool;
    /// Whether a person can answer in this session's latest turn.
    fn person_can_answer(&self) -> bool;
    /// Whether this session holds the koto session `name`; `None` when that
    /// can't be told.
    fn holds(&self, name: &str) -> Option<bool>;
    /// Whom the person's own settings name as their delegate.
    fn delegate(&self) -> Result<Delegate, Fault>;
}

/// Whether the person themself runs this, in a terminal of their own.
pub fn own_terminal(caller: &dyn Caller) -> bool {
    !caller.in_session() && !caller.unattended()
}

/// For whom a command acts.
pub enum Actor {
    Person,
    /// The session the person's own settings name, by that name.
    Delegate(String),
}

impl Actor {
    /// Who acts, from the values of `--as` and `--session`.
    pub fn of(
        role: Option<&str>,
        session: Option<&str>,
        caller: &dyn Caller,
    ) -> Result<Actor, Fault> {
        match (role, session) {
            (None, None) if own_terminal(caller) => Ok(Actor::Person),
            (None, None) if !caller.in_session() => Err(nobody_there()),
            (Some("person"), None) => {
                // Where nothing says whether anybody is there, the session of
                // the person's delegate isn't taken for the person.
                if caller.unattended() {
                    return Err(nobody_there());
                }
                if caller.in_session() {
                    if !caller.person_can_answer() {
                        return Err(nobody_there());
                    }
                    if !caller.attended() && may_be_the_delegate(caller)? {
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
                let named = caller.delegate()? == Delegate::Named(name.into());
                if named && caller.holds(name) == Some(true) {
                    Ok(Actor::Delegate(name.to_string()))
                } else {
                    Err(Fault::refused(
                        "the person's settings don't name this session as their delegate",
                    ))
                }
            }
            _ if own_terminal(caller) => Err(Fault::usage(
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
pub fn had_a_part(name: &str, origin: &Origin, caller: &dyn Caller) -> bool {
    let session = caller.session();
    (session.is_some() && origin.session == session)
        || origin.run == name
        || origin.asks == name
        || origin.started_by.as_deref() == Some(name)
}

/// The entry `id`, if `actor` may handle it. To a delegate a private one,
/// a damaged one too, is no entry at all.
pub fn allowed(held: &Held, id: &str, actor: &Actor, caller: &dyn Caller) -> Result<Place, Fault> {
    let place = held.place_of(id)?.ok_or_else(missing)?;
    let Actor::Delegate(name) = actor else {
        return Ok(place);
    };
    if place == Place::Private {
        return Err(missing());
    }
    let (_, record) = held.get(id)?.ok_or_else(missing)?;
    if had_a_part(name, &record.origin, caller) {
        return Err(Fault::refused(
            "this session had a part in writing it, so it's not for it to handle",
        ));
    }
    Ok(place)
}

/// Whether the caller is the person's delegate or can't be told from it.
/// Private lines are kept from such a caller, but for its own, and so they are
/// from what runs unattended outside a session, which nobody can place.
pub fn may_be_the_delegate(caller: &dyn Caller) -> Result<bool, Fault> {
    if !caller.in_session() {
        return Ok(caller.unattended());
    }
    Ok(match caller.delegate()? {
        Delegate::Nobody => false,
        Delegate::Named(name) => caller.holds(&name) != Some(false),
        Delegate::Unclear => true,
    })
}

/// The delegate's name, when this session is known to be the delegate.
pub fn delegate_here(caller: &dyn Caller) -> Result<Option<String>, Fault> {
    if !caller.in_session() {
        return Ok(None);
    }
    Ok(match caller.delegate()? {
        Delegate::Named(name) if caller.holds(&name) == Some(true) => Some(name),
        _ => None,
    })
}

/// Whether a line is kept from the caller, where `hide` says that private
/// lines are.
pub fn hidden(record: &Record, hide: bool, caller: &dyn Caller) -> bool {
    let session = caller.session();
    let own = session.is_some() && record.origin.session == session;
    record.private.is_some() && hide && !own
}
