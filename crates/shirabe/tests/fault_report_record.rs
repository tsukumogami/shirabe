//! The folder fault reports are kept in: its locks, its record written whole,
//! the digest an approval names, the 90 days, and what an error may say.
//!
//! Every test has a folder of its own. None reads the person's HOME.

use std::cell::Cell;
use std::fs;
use std::os::unix::fs::{symlink, MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};

use shirabe::fault_report::record::{
    root_from, Approval, Certainty, Origin, Place, Private, Record, Store, FORMAT, KEEP_SECONDS,
};
use shirabe::fault_report::text::{Text, MAX_BYTES};
use shirabe::fault_report::Fault;

#[path = "fault_report_support/mod.rs"]
mod support;
use support::TempDir;

const MARKER: &str = "zanzibar-quokka-marker";
const DAY: i64 = 24 * 60 * 60;
const NOW: i64 = 1_800_000_000;

/// The folder `state` would be, with the store below it.
struct Scratch(TempDir);

impl Scratch {
    fn new() -> Scratch {
        Scratch(TempDir::new())
    }

    fn root(&self) -> PathBuf {
        self.0.path().join("shirabe/reports")
    }

    fn store(&self) -> Store {
        Store::new(self.root()).with_clock(|| NOW)
    }
}

fn text(title: &str, body: &str) -> Text {
    Text::new(title, body).unwrap_or_else(|f| panic!("{f}"))
}

fn origin() -> Origin {
    Origin {
        run: "work-on-example".into(),
        ..Origin::default()
    }
}

fn unsure() -> Private {
    Private {
        certainty: Certainty::Unsure,
        cause_outside: false,
    }
}

/// Store `title` as an ordinary line, a private finding or a held report.
fn add(store: &Store, place: Place, title: &str) -> String {
    let mut record = Record::new(origin(), text(title, ""), NOW);
    record.private = (place == Place::Private).then(unsure);
    record.line = place == Place::Noted;
    store
        .open_or_create()
        .and_then(|held| held.add(place, record, &[]))
        .unwrap_or_else(|f| panic!("add: {f}"))
}

fn title(store: &Store, id: &str) -> Option<String> {
    let held = store.open().unwrap_or_else(|f| panic!("open: {f}"))?;
    held.get(id)
        .unwrap_or_else(|f| panic!("get: {f}"))
        .map(|(_, r)| r.text.title().to_string())
}

/// Every file below `dir`, with its content.
fn files(dir: &Path) -> Vec<(PathBuf, Vec<u8>)> {
    let mut out = Vec::new();
    let Ok(entries) = fs::read_dir(dir) else {
        return out;
    };
    for e in entries {
        let p = e.unwrap().path();
        if p.symlink_metadata().unwrap().is_dir() {
            out.extend(files(&p));
        } else {
            out.push((p.clone(), fs::read(&p).unwrap_or_default()));
        }
    }
    out
}

// ---------------------------------------------------------------------------
// The folder

#[test]
fn folder_and_files_are_the_owners_alone() {
    let s = Scratch::new();
    let store = s.store();
    add(&store, Place::Noted, "one");
    add(&store, Place::Open, "two");
    add(&store, Place::Private, "three");
    let mode = |p: &Path| fs::symlink_metadata(p).unwrap().mode() & 0o7777;
    assert_eq!(mode(&s.root()), 0o700);
    for sub in ["noted", "open", "private"] {
        assert_eq!(mode(&s.root().join(sub)), 0o700, "{sub}");
    }
    let all = files(&s.root());
    assert_eq!(all.len(), 4, "three records and the lock");
    for (p, _) in all {
        assert_eq!(mode(&p), 0o600, "{}", p.display());
        let parent = p.parent().unwrap();
        assert_eq!(mode(parent), 0o700, "{}", parent.display());
    }
}

#[test]
fn folder_follows_an_absolute_state_home_only() {
    let root = |xdg: Option<&str>, home: Option<&str>| {
        root_from(xdg.map(AsRef::as_ref), home.map(AsRef::as_ref))
    };
    let usual = PathBuf::from("/h/.local/state/shirabe/reports");
    assert_eq!(root(None, Some("/h")).ok(), Some(usual.clone()));
    assert_eq!(root(Some(""), Some("/h")).ok(), Some(usual.clone()));
    assert_eq!(root(Some("rel/state"), Some("/h")).ok(), Some(usual));
    assert_eq!(
        root(Some("/s"), Some("/h")).ok(),
        Some(PathBuf::from("/s/shirabe/reports"))
    );
    for up in ["/a/missing/../repo", "/a/.."] {
        assert!(matches!(root(Some(up), Some("/h")), Err(Fault::Refused(_))));
        assert!(matches!(root(None, Some(up)), Err(Fault::Refused(_))));
    }
    assert!(matches!(root(None, None), Err(Fault::Refused(_))));
    assert!(matches!(root(None, Some("rel")), Err(Fault::Refused(_))));
}

#[test]
fn folder_inside_a_repository_is_refused_and_not_made() {
    let s = Scratch::new();
    fs::create_dir(s.0.path().join(".git")).unwrap();
    let got = s.store().open_or_create();
    assert!(matches!(got, Err(Fault::Refused(_))));
    assert!(!s.0.path().join("shirabe").exists());

    // Through a link too: what counts is where the folder really is.
    let t = Scratch::new();
    symlink(s.0.path(), t.0.path().join("state")).unwrap();
    let got = Store::new(t.0.path().join("state/shirabe/reports")).open_or_create();
    assert!(matches!(got, Err(Fault::Refused(_))));
    assert!(!s.0.path().join("shirabe").exists());
}

#[test]
fn reading_creates_nothing() {
    let s = Scratch::new();
    assert!(s.store().open().ok().unwrap().is_none());
    assert!(!s.0.path().join("shirabe").exists());
}

#[test]
fn a_link_is_refused_wherever_it_stands() {
    // The reports folder itself, and the one above it.
    for at in ["shirabe/reports", "shirabe"] {
        let s = Scratch::new();
        let elsewhere = Scratch::new();
        fs::create_dir_all(s.0.path().join(at).parent().unwrap()).unwrap();
        symlink(elsewhere.0.path(), s.0.path().join(at)).unwrap();
        assert!(
            matches!(s.store().open_or_create(), Err(Fault::Refused(_))),
            "{at}"
        );
        assert!(files(elsewhere.0.path()).is_empty(), "{at}");
    }
    // A folder inside, the lock, a report's folder and its record.
    for at in ["open", "files.lock", "open/ID", "open/ID/report.json"] {
        let s = Scratch::new();
        let store = s.store();
        let id = add(&store, Place::Open, "kept");
        let path = s.root().join(at.replace("ID", &id));
        let moved = s.0.path().join("moved");
        fs::rename(&path, &moved).unwrap();
        symlink(&moved, &path).unwrap();
        let got = store.open().and_then(|h| h.unwrap().get(&id).map(|_| ()));
        assert!(matches!(got, Err(Fault::Refused(_))), "{at}");
    }
}

#[test]
fn another_owners_folder_or_file_is_refused() {
    let s = Scratch::new();
    let id = add(&s.store(), Place::Open, "kept");
    for name in [
        "shirabe",
        "reports",
        "files.lock",
        "open",
        &id,
        "report.json",
    ] {
        let store = s.store().with_foreign(name);
        let got = store.open().and_then(|h| h.unwrap().get(&id).map(|_| ()));
        match got {
            // `open` isn't named, since `private` can't be.
            Err(Fault::Refused(m)) => {
                assert!(m.contains(name) != (name == "open"), "{m}");
                assert!(m.contains("belongs to another account"), "{m}");
            }
            _ => panic!("{name} was not refused"),
        }
        assert!(store.open_or_create().and_then(|h| h.remove(&id)).is_err());
    }
    assert_eq!(title(&s.store(), &id).as_deref(), Some("kept"));
}

#[test]
fn a_folder_or_file_open_to_others_is_refused() {
    let s = Scratch::new();
    let store = s.store();
    let id = add(&store, Place::Open, "kept");
    let record = s.root().join("open").join(&id).join("report.json");
    fs::set_permissions(&record, fs::Permissions::from_mode(0o644)).unwrap();
    let got = store.open().ok().unwrap().unwrap().get(&id).map(|_| ());
    assert!(matches!(got, Err(Fault::Refused(_))));
    fs::set_permissions(s.root(), fs::Permissions::from_mode(0o755)).unwrap();
    assert!(matches!(store.open(), Err(Fault::Refused(_))));
}

#[test]
fn the_folder_above_may_be_open_to_a_group_but_not_to_all() {
    let s = Scratch::new();
    let store = s.store();
    add(&store, Place::Open, "kept");
    let above = s.0.path().join("shirabe");
    fs::set_permissions(&above, fs::Permissions::from_mode(0o775)).unwrap();
    assert!(store.open().is_ok());
    fs::set_permissions(&above, fs::Permissions::from_mode(0o757)).unwrap();
    assert!(matches!(store.open(), Err(Fault::Refused(_))));
}

#[test]
fn a_leftover_inside_an_entry_is_deleted_or_counted() {
    let s = Scratch::new();
    let store = s.store();
    let id = add(&store, Place::Open, "kept");
    let dir = s.root().join("open").join(&id);
    let leftover = dir.join(".tmp-0123456789abcdef");
    let loosened = || fs::set_permissions(&dir, fs::Permissions::from_mode(0o755)).unwrap();
    fs::write(&leftover, MARKER).unwrap();
    loosened();
    assert_eq!(
        store.open().ok().unwrap().unwrap().leftovers().ok(),
        Some(0)
    );
    assert!(!leftover.exists());
    fs::write(&leftover, MARKER).unwrap();
    fs::set_permissions(&dir, fs::Permissions::from_mode(0o500)).unwrap();
    let left = store.open().ok().unwrap().unwrap().leftovers().ok();
    let still = usize::from(leftover.exists());
    loosened();
    assert_eq!(left, Some(still));
}

#[test]
fn a_changed_entry_of_an_older_format_has_the_present_one() {
    let s = Scratch::new();
    let store = s.store();
    let id = add(&store, Place::Open, "kept");
    let path = s.root().join("open").join(&id).join("report.json");
    let read =
        || -> serde_json::Value { serde_json::from_slice(&fs::read(&path).unwrap()).unwrap() };
    let mut v = read();
    v["format"] = (FORMAT - 1).into();
    fs::write(&path, serde_json::to_vec(&v).unwrap()).unwrap();
    let held = store.open().ok().unwrap().unwrap();
    held.change(&id, |r| {
        r.text = text("other", "");
        Ok(())
    })
    .ok()
    .unwrap();
    assert_eq!(read()["format"], FORMAT);
}

#[test]
fn a_refused_change_writes_nothing() {
    let s = Scratch::new();
    let store = s.store();
    let id = add(&store, Place::Open, "shown");
    let held = store.open().ok().unwrap().unwrap();
    let seen = text("shown", "").digest();
    let got = held.change(&id, |r| {
        r.text = text("changed", "");
        r.set_yes(Approval::new("yes", seen))
    });
    assert!(matches!(got, Err(Fault::Refused(_))));
    drop(held);
    assert_eq!(title(&store, &id).as_deref(), Some("shown"));
}

#[test]
fn a_newer_format_is_refused_and_left_alone() {
    let s = Scratch::new();
    let store = s.store();
    let id = add(&store, Place::Open, "kept");
    let path = s.root().join("open").join(&id).join("report.json");
    let mut v: serde_json::Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
    v["format"] = (FORMAT + 1).into();
    v["something_new"] = true.into();
    let newer = serde_json::to_vec(&v).unwrap();
    fs::write(&path, &newer).unwrap();

    let held = store.open().ok().unwrap().unwrap();
    match held.get(&id).map(|_| ()) {
        Err(Fault::Refused(m)) => assert!(m.contains("newer"), "{m}"),
        _ => panic!("a newer record was not refused"),
    }
    assert!(matches!(
        held.change(&id, |r| {
            r.text = text("other", "");
            Ok(())
        }),
        Err(Fault::Refused(_))
    ));
    assert!(matches!(held.remove(&id), Err(Fault::Refused(_))));
    drop(held);
    assert_eq!(fs::read(&path).unwrap(), newer);
}

#[test]
fn a_damaged_record_is_listed_and_can_be_removed() {
    let s = Scratch::new();
    let store = s.store();
    let id = add(&store, Place::Open, "kept");
    let other = add(&store, Place::Open, "whole");
    let path = s.root().join("open").join(&id).join("report.json");
    fs::write(&path, format!("{{\"format\":1,\"text\":\"{MARKER}")).unwrap();
    let held = store.open().ok().unwrap().unwrap();
    let list = held.list().ok().unwrap();
    assert_eq!(list.len(), 2);
    for e in &list {
        assert_eq!(e.record.is_ok(), e.id == other);
    }
    held.remove(&id).ok().unwrap();
    assert_eq!(held.list().ok().unwrap().len(), 1);
}

#[test]
fn an_id_says_nothing_and_a_wrong_one_opens_nothing() {
    let s = Scratch::new();
    let store = s.store();
    for place in [Place::Noted, Place::Open, Place::Private] {
        let id = add(&store, place, "x");
        assert_eq!(id.len(), 16);
        assert!(id.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f')));
    }
    let held = store.open().ok().unwrap().unwrap();
    for bad in ["", "..", "../open", "0123456789ABCDEF", "0123456789abcde/"] {
        assert!(matches!(held.get(bad), Err(Fault::Usage(_))), "{bad:?}");
    }
    assert!(held.get("0123456789abcdef").ok().unwrap().is_none());
}

// ---------------------------------------------------------------------------
// The lock

#[test]
fn two_commands_at_once_lose_nothing() {
    let s = Scratch::new();
    let id = add(&s.store(), Place::Open, "0");
    std::thread::scope(|scope| {
        for _ in 0..8 {
            scope.spawn(|| {
                for _ in 0..5 {
                    let held = s.store().open().ok().unwrap().unwrap();
                    held.change(&id, |r| {
                        let n: u32 = r.text.title().parse().unwrap();
                        r.text = text(&(n + 1).to_string(), "");
                        Ok(())
                    })
                    .ok()
                    .unwrap();
                }
            });
        }
    });
    assert_eq!(title(&s.store(), &id).as_deref(), Some("40"));
}

#[test]
fn a_taken_lock_is_given_up_on_after_the_set_time() {
    let s = Scratch::new();
    add(&s.store(), Place::Open, "kept");
    let holder = s.store().open().ok().unwrap().unwrap();
    let start = Instant::now();
    let got = s.store().with_wait(Duration::from_millis(300)).open();
    assert!(matches!(got, Err(Fault::Busy)));
    assert!(start.elapsed() >= Duration::from_millis(300));
    assert!(start.elapsed() < Duration::from_secs(5));
    drop(holder);
    assert!(s.store().open().is_ok());
}

// ---------------------------------------------------------------------------
// A stop at any point

/// What the stopped program was doing.
const ACTIONS: [&str; 6] = ["add", "add-line", "change", "remove", "move", "show"];

fn act(store: &Store, action: &str, id: &str) -> Result<(), Fault> {
    let held = store.open_or_create()?;
    match action {
        "add" | "add-line" => {
            let place = if action == "add" {
                Place::Private
            } else {
                Place::Noted
            };
            let mut r = Record::new(origin(), text("added", "whole"), NOW);
            r.private = (place == Place::Private).then(unsure);
            r.line = true;
            let beside: &[(&str, &[u8])] = if action == "add" {
                &[("sums", b"{}")]
            } else {
                &[]
            };
            held.add(place, r, beside).map(|_| ())
        }
        "change" => held
            .change(id, |r| {
                r.text = text("new", "new body");
                Ok(())
            })
            .map(|_| ()),
        "remove" => held.remove(id),
        "move" => held.not_private(id),
        "show" => held.mark_shown(id).map(|_| ()),
        _ => unreachable!(),
    }
}

/// The program the test below stops. By itself it does nothing.
#[test]
fn stopped_program() {
    let Ok(spec) = std::env::var("FAULT_REPORT_TEST_STOP") else {
        return;
    };
    let mut parts = spec.splitn(4, '|');
    let mut next = || parts.next().unwrap().to_string();
    let (action, at, id, root) = (next(), next().parse::<u32>().unwrap(), next(), next());
    let seen = Cell::new(0);
    let store = Store::new(PathBuf::from(root))
        .with_clock(|| NOW)
        .with_probe(move |_| {
            seen.set(seen.get() + 1);
            if seen.get() == at {
                // SAFETY: raise takes a signal number and touches no memory.
                // It ends the process here, before any destructor.
                unsafe { libc::raise(libc::SIGKILL) };
            }
        });
    act(&store, &action, &id).unwrap_or_else(|f| panic!("{f}"));
}

#[test]
fn after_a_stop_the_next_command_finds_old_or_new_whole() {
    std::thread::scope(|scope| {
        for action in ACTIONS {
            scope.spawn(move || stop_at_every_step(action));
        }
    });
}

fn stop_at_every_step(action: &str) {
    let mut stops = 0;
    let (mut old_seen, mut new_seen) = (false, false);
    for at in 1.. {
        assert!(at < 100, "{action} never ran to its end");
        let s = Scratch::new();
        let store = s.store();
        let place = if action == "move" {
            Place::Private
        } else {
            Place::Open
        };
        let id = add(&store, place, "old");
        store
            .open()
            .ok()
            .unwrap()
            .unwrap()
            .change(&id, |r| {
                let answers = Approval::new("no, no", r.text.digest());
                r.set_reading(answers)
            })
            .ok()
            .unwrap();
        let out = Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "stopped_program"])
            .env(
                "FAULT_REPORT_TEST_STOP",
                format!("{action}|{at}|{id}|{}", s.root().display()),
            )
            .output()
            .unwrap();
        let finished = out.status.success();
        stops += u32::from(!finished);

        let held = store
            .open()
            .unwrap_or_else(|f| panic!("{action} {at}: {f}"))
            .unwrap();
        let list = held.list().unwrap_or_else(|f| panic!("{action} {at}: {f}"));
        assert!(list.iter().all(|e| e.record.is_ok()), "{action} {at}");
        let found = held
            .get(&id)
            .unwrap_or_else(|f| panic!("{action} {at}: {f}"));
        let is_new = match action {
            "add" | "add-line" => {
                assert!(found.is_some());
                for e in list.iter().filter(|e| e.id != id) {
                    let r = e.record.as_ref().ok().unwrap();
                    assert_eq!((r.text.title(), r.text.body()), ("added", "whole"));
                    assert_eq!(e.place == Place::Private, r.private.is_some());
                }
                list.len() == 2
            }
            "remove" => found.is_none(),
            "change" => {
                let (_, r) = found.unwrap();
                let new = r.text.title() == "new";
                assert_eq!(r.text.body(), if new { "new body" } else { "" });
                // The approval of the old text counts for the old text only.
                assert_eq!(r.reading().is_some(), !new, "{action} {at}");
                new
            }
            "move" => {
                assert_eq!(list.len(), 1, "one of the two places");
                let (place, r) = found.unwrap();
                assert_eq!(r.text.title(), "old");
                assert_eq!(place == Place::Private, r.private.is_some());
                if place == Place::Open {
                    assert!(r.reading().is_none(), "no approvals after the move");
                }
                place == Place::Open
            }
            "show" => {
                let (_, r) = found.unwrap();
                assert!(r.reading().is_some());
                r.first_shown == Some(NOW)
            }
            _ => unreachable!(),
        };
        drop(held);
        old_seen |= !is_new;
        new_seen |= is_new;
        // Nothing half-written is left lying about.
        for (p, _) in files(&s.root()) {
            let below = p
                .strip_prefix(s.root())
                .unwrap()
                .to_string_lossy()
                .into_owned();
            let hidden = below.split('/').any(|n| n.starts_with('.'));
            assert!(!hidden, "{action} {at}: {below}");
        }
        if finished {
            assert!(is_new, "{action} ran to its end");
            break;
        }
    }
    assert!(stops >= 3, "{action} was stopped {stops} times");
    assert!(
        old_seen && new_seen,
        "{action}: a stop before and after the change"
    );
}

// ---------------------------------------------------------------------------
// The digest and approvals

#[test]
fn any_changed_character_changes_the_digest() {
    let (t, b) = ("A title, one line", "First line\n\n  indented\nlast");
    let base = text(t, b).digest();
    for (whole, is_title) in [(t, true), (b, false)] {
        for (i, c) in whole.char_indices() {
            let end = i + c.len_utf8();
            for with in ["", "~", "é", "~~"] {
                let changed = format!("{}{}{}", &whole[..i], with, &whole[end..]);
                let got = if is_title {
                    text(&changed, b)
                } else {
                    text(t, &changed)
                };
                assert_ne!(got.digest(), base, "{changed:?}");
            }
        }
    }
    // Nor can a character move from one part to the other.
    assert_ne!(text("ab", "c").digest(), text("a", "bc").digest());
    assert_ne!(text("a", "\nb").digest(), text("a", "b").digest());
    assert_ne!(text(" a", "b").digest(), text("a", "b").digest());
}

#[test]
fn line_ends_and_trailing_white_space_leave_the_digest_alone() {
    let base = text("A title", "one\ntwo\n\nthree").digest();
    for (t, b) in [
        ("A title  ", "one\ntwo\n\nthree"),
        ("A title\r\n", "one\r\ntwo\r\n\r\nthree\r\n"),
        ("A title", "one\rtwo\r\rthree"),
        ("A title\t", "one  \ntwo\t\n   \nthree \n\n\n"),
        ("A title", "one\u{a0}\ntwo\n\nthree"),
    ] {
        assert_eq!(text(t, b).digest(), base, "{b:?}");
    }
}

#[test]
fn an_approval_counts_only_for_the_text_it_names() {
    let mut r = Record::new(origin(), text("t", "b"), NOW);
    let shown = r.text.digest();
    let answer = |a: &str| Approval::new(a, shown.clone());
    r.set_reading(answer("no")).ok().unwrap();
    r.set_yes(answer("yes")).ok().unwrap();
    assert!(r.reading().is_some() && r.yes().is_some());
    r.text = text("t", "b!");
    assert!(r.reading().is_none() && r.yes().is_none());
    // An answer to a text that was changed meanwhile isn't kept.
    assert!(matches!(
        r.set_reading(answer("no")),
        Err(Fault::Refused(_))
    ));
    assert!(matches!(r.set_yes(answer("yes")), Err(Fault::Refused(_))));
    r.text = text("t", "b\n");
    assert!(r.reading().is_some() && r.yes().is_some());
}

#[test]
fn a_text_that_is_no_text_is_refused_without_quoting_it() {
    let bad = [MARKER.as_bytes(), &[0xff]].concat();
    let two_lines = Text::new(&format!("{MARKER}\nmore"), "").map(|_| ());
    for got in [
        Text::parse(&bad).map(|_| ()),
        Text::parse(b" \n\n").map(|_| ()),
        two_lines,
    ] {
        match got {
            Err(f) => assert!(!f.to_string().contains(MARKER)),
            Ok(()) => panic!("taken as a text"),
        }
    }
}

#[test]
fn a_shown_text_reads_back_as_itself() {
    for (t, b) in [("only a title", ""), ("t", "b\n\nc"), ("t", "\n\n  b")] {
        let whole = text(t, b);
        let back = Text::parse(whole.to_message().as_bytes()).ok().unwrap();
        assert_eq!((back.title(), back.body()), (whole.title(), whole.body()));
    }
}

// ---------------------------------------------------------------------------
// The 90 days

#[test]
fn ninety_days_after_it_was_first_shown_an_entry_goes() {
    assert_eq!(KEEP_SECONDS, 90 * DAY);
    let s = Scratch::new();
    let store = s.store();
    let mut shown = Vec::new();
    let mut counted = Vec::new();
    for place in [Place::Noted, Place::Open, Place::Private] {
        shown.push(add(&store, place, "shown"));
        counted.push(add(&store, place, "only counted"));
    }
    for id in &shown {
        let held = store.open().ok().unwrap().unwrap();
        held.mark_shown(id).ok().unwrap();
    }
    assert_eq!(
        store
            .open()
            .ok()
            .unwrap()
            .unwrap()
            .list()
            .ok()
            .unwrap()
            .len(),
        6
    );

    // A second look, and an edit, 50 days later don't move the mark.
    let later = |days: i64| Store::new(s.root()).with_clock(move || NOW + days * DAY);
    for id in &shown {
        let held = later(50).open().ok().unwrap().unwrap();
        held.mark_shown(id).ok().unwrap();
        held.change(id, |r| {
            r.text = text("edited", "");
            Ok(())
        })
        .ok()
        .unwrap();
    }
    let left = |days: i64| {
        let held = later(days).open().ok().unwrap().unwrap();
        let mut ids: Vec<String> = held
            .list()
            .ok()
            .unwrap()
            .into_iter()
            .map(|e| e.id)
            .collect();
        ids.sort();
        ids
    };
    assert_eq!(left(90).len(), 6);
    counted.sort();
    // The next command, whatever it is: opening the folder is enough.
    drop(later(91).open().ok().unwrap());
    assert!(files(&s.root())
        .iter()
        .all(|(_, c)| !String::from_utf8_lossy(c).contains("edited")));
    assert_eq!(left(91), counted);
    assert_eq!(left(4000), counted, "never shown, so it stays");
}

#[test]
fn a_mark_from_a_clock_that_ran_ahead_starts_its_days_now() {
    let s = Scratch::new();
    let id = add(&s.store(), Place::Private, "finding");
    let at = |days: i64| {
        let store = Store::new(s.root()).with_clock(move || NOW + days * DAY);
        store.open().ok().unwrap().unwrap()
    };
    at(4000).mark_shown(&id).ok().unwrap();
    // The clock is right again.
    assert!(at(0).get(&id).ok().unwrap().is_some());
    assert!(at(90).get(&id).ok().unwrap().is_some());
    assert!(at(91).get(&id).ok().unwrap().is_none());
}

#[test]
fn a_clock_that_is_far_behind_for_a_while_deletes_nothing() {
    let s = Scratch::new();
    let id = add(&s.store(), Place::Open, "report");
    let at = |now: i64| {
        let store = Store::new(s.root()).with_clock(move || now);
        store.open().ok().unwrap().unwrap()
    };
    at(NOW).mark_shown(&id).ok().unwrap();
    assert!(at(0).get(&id).ok().unwrap().is_some());
    // Right again ten days on: the days still count from the first showing.
    assert!(at(NOW + 10 * DAY).get(&id).ok().unwrap().is_some());
    assert!(at(NOW + 91 * DAY).get(&id).ok().unwrap().is_none());

    // First shown while the clock was behind: the days start when it's right.
    let id = add(&s.store(), Place::Open, "report");
    at(0).mark_shown(&id).ok().unwrap();
    assert!(at(NOW).get(&id).ok().unwrap().is_some());
    assert!(at(NOW + 90 * DAY).get(&id).ok().unwrap().is_some());
    assert!(at(NOW + 91 * DAY).get(&id).ok().unwrap().is_none());
}

#[test]
fn the_longest_text_can_be_read_again_as_shown() {
    let most = "x".repeat(MAX_BYTES - 4);
    let longest = Text::new("t", &most).ok().unwrap();
    assert!(Text::parse(longest.to_message().as_bytes()).is_ok());
    assert!(Text::new("t", &format!("{most}x")).is_err());
}

#[test]
fn a_loosened_mode_keeps_no_text_beyond_its_time() {
    for place in [Place::Noted, Place::Open, Place::Private] {
        let s = Scratch::new();
        let ids = [add(&s.store(), place, "old"), add(&s.store(), place, "new")];
        for id in &ids {
            let held = s.store().open().ok().unwrap().unwrap();
            held.mark_shown(id).ok().unwrap();
        }
        for (path, _) in files(&s.root()) {
            if !path.ends_with("files.lock") {
                fs::set_permissions(&path, fs::Permissions::from_mode(0o644)).unwrap();
            }
        }
        // It isn't read any more, but it can be deleted, and it expires.
        let held = s.store().open().ok().unwrap().unwrap();
        assert!(matches!(held.get(&ids[0]), Err(Fault::Refused(_))));
        held.remove(&ids[0]).unwrap_or_else(|f| panic!("{f}"));
        drop(held);
        let later = Store::new(s.root()).with_clock(|| NOW + 91 * DAY);
        let held = later.open().ok().unwrap().unwrap();
        assert!(held.list().ok().unwrap().is_empty());
    }
}

#[test]
fn what_cant_be_deleted_blocks_no_command() {
    let s = Scratch::new();
    let id = add(&s.store(), Place::Open, "kept");
    let open = s.root().join("open");
    let mode = |p: &Path, m| fs::set_permissions(p, fs::Permissions::from_mode(m)).unwrap();
    // The mode of a folder of our own is no obstacle.
    let loose = open.join(".gone-1/inner");
    fs::create_dir_all(&loose).unwrap();
    fs::write(loose.join("draft"), "x").unwrap();
    mode(&loose, 0o500);
    mode(&open.join(".gone-1"), 0o755);
    // Another account's folder is.
    fs::create_dir_all(open.join(".gone-2/theirs/x")).unwrap();
    let held = s.store().with_foreign("theirs").open();
    let held = held.unwrap_or_else(|f| panic!("{f}")).unwrap();
    assert!(!open.join(".gone-1").exists());
    assert!(open.join(".gone-2/theirs/x").exists());
    assert_eq!(held.list().ok().unwrap().len(), 1);
    assert!(held.remove(&id).is_ok());
}

// ---------------------------------------------------------------------------
// The move

#[test]
fn only_an_unsure_finding_from_shirabe_can_be_moved() {
    let s = Scratch::new();
    let store = s.store();
    let cases = [
        (Certainty::Unsure, false, true),
        (Certainty::Unsure, true, false),
        (Certainty::Clear, false, false),
        (Certainty::Clear, true, false),
    ];
    for (certainty, cause_outside, moves) in cases {
        let id = add(&store, Place::Private, "finding");
        let held = store.open().ok().unwrap().unwrap();
        held.change(&id, |r| {
            r.private = Some(Private {
                certainty,
                cause_outside,
            });
            r.set_yes(Approval::new("yes", r.text.digest()))
        })
        .ok()
        .unwrap();
        assert_eq!(held.not_private(&id).is_ok(), moves);
        let (place, r) = held.get(&id).ok().unwrap().unwrap();
        assert_eq!(place == Place::Open, moves);
        assert_eq!(r.private.is_none(), moves);
        assert_eq!(r.yes().is_none(), moves, "a moved finding has no approvals");
    }
    // Nothing said about the cause counts as no.
    let id = add(&store, Place::Private, "finding");
    let path = s.root().join("private").join(&id).join("report.json");
    let mut v: serde_json::Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
    v["private"]
        .as_object_mut()
        .unwrap()
        .remove("cause_outside");
    fs::write(&path, serde_json::to_vec(&v).unwrap()).unwrap();
    assert!(store.open().ok().unwrap().unwrap().not_private(&id).is_ok());
    // Nothing said about how sure it is keeps it where it is.
    let id = add(&store, Place::Private, "finding");
    let path = s.root().join("private").join(&id).join("report.json");
    let mut v: serde_json::Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
    v.as_object_mut().unwrap().remove("private");
    fs::write(&path, serde_json::to_vec(&v).unwrap()).unwrap();
    assert!(store
        .open()
        .ok()
        .unwrap()
        .unwrap()
        .not_private(&id)
        .is_err());
}

#[test]
fn a_moved_finding_keeps_its_sums() {
    let s = Scratch::new();
    let store = s.store();
    let mut r = Record::new(origin(), text("finding", ""), NOW);
    r.private = Some(unsure());
    let held = store.open_or_create().ok().unwrap();
    let id = held
        .add(Place::Private, r, &[("sums", b"{\"a\":1}")])
        .ok()
        .unwrap();
    held.not_private(&id).ok().unwrap();
    let sums = s.root().join("open").join(&id).join("sums");
    assert_eq!(fs::read(sums).unwrap(), b"{\"a\":1}");
    assert!(!s.root().join("private").join(&id).exists());
}

// ---------------------------------------------------------------------------
// What an error says

/// Every operation, made to fail: no message holds the text.
#[test]
fn no_error_holds_report_text() {
    let whole = format!("{{\"format\":1,\"id\":\"{MARKER}\",\"text\":\"{MARKER}\"}}");
    let typed = format!("{{\"format\":\"{MARKER}\"}}");
    let newer = format!("{{\"format\":99,\"text\":\"{MARKER}\"}}");
    let cut = format!("{{\"format\":1,\"text\":{{\"title\":\"{MARKER}");
    // What a parser quotes: a field it doesn't know, a value of the wrong kind.
    let field = format!("{{\"format\":1,\"{MARKER}\":1}}");
    let value = format!("{{\"format\":1,\"written\":\"{MARKER}\"}}");
    let mut said = Vec::new();
    for content in [&whole, &typed, &newer, &cut, &field, &value] {
        for place in [Place::Noted, Place::Open, Place::Private] {
            let s = Scratch::new();
            let store = s.store();
            let id = add(&store, place, MARKER);
            let path = match place {
                Place::Noted => s.root().join("noted").join(format!("{id}.json")),
                Place::Open => s.root().join("open").join(&id).join("report.json"),
                Place::Private => s.root().join("private").join(&id).join("report.json"),
            };
            fs::write(&path, content).unwrap();
            let held = store.open().ok().unwrap().unwrap();
            said.push(held.get(&id).map(|_| ()).err());
            said.push(held.change(&id, |_| Ok(())).map(|_| ()).err());
            said.push(held.mark_shown(&id).map(|_| ()).err());
            said.push(held.not_private(&id).err());
            for e in held.list().ok().unwrap() {
                said.push(e.record.err());
            }
            if content == &newer {
                let got = held.remove(&id);
                assert!(got.is_err());
                said.push(got.err());
            }
        }
    }
    // A folder that can't be written to.
    let s = Scratch::new();
    let store = s.store();
    let id = add(&store, Place::Open, MARKER);
    let held = store.open().ok().unwrap().unwrap();
    let dir = s.root().join("open").join(&id);
    fs::set_permissions(&dir, fs::Permissions::from_mode(0o500)).unwrap();
    let root = fs::metadata(s.0.path()).unwrap().uid() == 0;
    let got = held.change(&id, |r| {
        r.text = text(&format!("{MARKER}2"), MARKER);
        Ok(())
    });
    assert!(root || got.is_err());
    said.push(got.err());
    fs::set_permissions(&dir, fs::Permissions::from_mode(0o700)).unwrap();

    // One that isn't kept or deleted, and a folder that can't be opened.
    let line = || Record::new(origin(), text(MARKER, MARKER), NOW);
    let long = Text::new(MARKER, &MARKER.repeat(20_000)).map(|_| ());
    let misplaced = held.add(Place::Private, line(), &[]).map(|_| ());
    let open = s.root().join("open");
    fs::set_permissions(&open, fs::Permissions::from_mode(0o500)).unwrap();
    let unwritten = held.add(Place::Open, line(), &[]).map(|_| ());
    let undeleted = held.remove(&id);
    drop(held);
    fs::set_permissions(&open, fs::Permissions::from_mode(0o755)).unwrap();
    let unopened = store.open().map(|_| ());
    fs::remove_dir_all(s.root()).unwrap();
    fs::write(s.root(), MARKER).unwrap();
    let no_folder = store.open_or_create().map(|_| ());
    for (what, got) in [
        ("long", long),
        ("misplaced", misplaced),
        ("unopened", unopened),
        ("no folder", no_folder),
    ] {
        assert!(got.is_err(), "{what}");
        said.push(got.err());
    }
    for got in [unwritten, undeleted] {
        assert!(root || got.is_err());
        said.push(got.err());
    }

    let said: Vec<String> = said
        .into_iter()
        .flatten()
        .map(|f| format!("{f} {f:?}"))
        .collect();
    assert!(said.len() > 40, "{} failures", said.len());
    for m in said {
        assert!(!m.contains(MARKER), "{m}");
        assert!(!m.contains("zanzibar"), "{m}");
    }
}
