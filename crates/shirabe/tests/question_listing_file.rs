//! The file of a full listing: `question first` names it, `question pending
//! --listing-file` writes it, `question first --listing` reads it.

mod question_support;

use std::fs;
use std::os::unix::fs::{symlink, PermissionsExt};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

use question_support::*;
use serde_json::{json, Value};

const HOUR: u64 = 3600;

/// A store with one question for the owner.
fn store() -> Standin {
    let s = Standin::new();
    s.fleet_koto();
    let id = s.serve("worker", "000000000001", &stored_of(&good()), "");
    s.fleet(None, &[item(&id, "worker", "studio", "person:owner")], &[]);
    s
}

fn first(s: &Standin, args: &[&str]) -> Value {
    let mut all = vec!["first", "--in", "boss"];
    all.extend(args);
    let out = s.cmd(&all).output().unwrap();
    assert!(out.status.success(), "{out:?}");
    json(&out.stdout)
}

/// The place a quick read names for the listing.
fn place(s: &Standin) -> PathBuf {
    PathBuf::from(first(s, &[])["listing_file"].as_str().unwrap())
}

fn dir(s: &Standin) -> PathBuf {
    s.root.join("state/shirabe/listings")
}

/// `pending` told to write to `file`: what it printed, and its stderr.
fn pending(s: &Standin, file: &Path) -> (Value, String) {
    let file = file.to_str().unwrap();
    let out = s
        .cmd(&["pending", "--in", "boss", "--listing-file", file])
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    let v = json(&out.stdout);
    assert_eq!(v["listing"], json!("complete"), "{v}");
    assert_eq!(v["questions"].as_array().unwrap().len(), 1, "{v}");
    (v, String::from_utf8(out.stderr).unwrap())
}

/// The listing is printed, and one line on stderr says it wasn't written.
fn only_printed(s: &Standin, file: &Path) {
    let (_, err) = pending(s, file);
    assert_eq!(err.lines().count(), 1, "{err}");
    assert!(err.contains("only printed, not written"), "{err}");
}

fn mode(p: &Path) -> u32 {
    fs::symlink_metadata(p).unwrap().permissions().mode() & 0o7777
}

fn names(d: &Path) -> Vec<String> {
    let mut all: Vec<String> = fs::read_dir(d)
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    all.sort();
    all
}

fn make_dir(s: &Standin, mode: u32) {
    fs::create_dir_all(dir(s)).unwrap();
    fs::set_permissions(dir(s), fs::Permissions::from_mode(mode)).unwrap();
}

#[test]
fn each_quick_read_names_a_new_file_and_makes_nothing() {
    let s = store();
    let (a, b) = (place(&s), place(&s));
    assert_ne!(a, b);
    for p in [&a, &b] {
        assert_eq!(p.parent().unwrap(), dir(&s));
        let hex = p.file_stem().unwrap().to_str().unwrap();
        assert!(hex.len() == 32 && hex.bytes().all(|c| c.is_ascii_hexdigit()));
    }
    assert!(!s.root.join("state").exists());
    // One that couldn't read the store names a file too. One that comes after
    // the listing has none to name.
    let out = s.cmd_without_koto(&["first"]).output().unwrap();
    assert!(json(&out.stdout)["listing_file"].is_string());
    let v = first(&s, &["--listing", "/no/such/file"]);
    assert!(v.get("listing_file").is_none(), "{v}");
}

/// A session puts the path between single quotes in a shell line.
#[test]
fn a_place_that_cant_be_quoted_isnt_named() {
    let s = store();
    let out = s
        .cmd(&["first", "--in", "boss"])
        .env("XDG_STATE_HOME", s.root.join("dana's state"))
        .output()
        .unwrap();
    assert!(json(&out.stdout)["listing_file"].is_null());
}

#[test]
fn the_file_holds_the_printed_listing_and_only_the_user_reads_it() {
    let s = store();
    let file = place(&s);
    let (printed, err) = pending(&s, &file);
    assert_eq!(err, "");
    let text = fs::read_to_string(&file).unwrap();
    assert_eq!(serde_json::from_str::<Value>(&text).unwrap(), printed);
    assert_eq!((mode(&dir(&s)), mode(&file)), (0o700, 0o600));
    // Nothing is left of the writing.
    assert_eq!(names(&dir(&s)).len(), 1);
    let v = first(&s, &["--listing", file.to_str().unwrap()]);
    assert_eq!(v["not_listed"], json!(0), "{v}");
    assert!(!v["say"].to_string().contains("couldn't be read"), "{v}");
    // Cut off, it isn't read.
    fs::write(&file, &text[..text.len() - 2]).unwrap();
    let v = first(&s, &["--listing", file.to_str().unwrap()]);
    assert!(v["say"][0].as_str().unwrap().starts_with("The full list"));
}

#[test]
fn what_is_at_the_place_already_stays() {
    let s = store();
    make_dir(&s, 0o700);
    let file = place(&s);
    fs::write(&file, "mine").unwrap();
    only_printed(&s, &file);
    assert_eq!(fs::read_to_string(&file).unwrap(), "mine");

    let target = s.root.join("target");
    for present in [false, true] {
        if present {
            fs::write(&target, "mine").unwrap();
        }
        let link = place(&s);
        symlink(&target, &link).unwrap();
        only_printed(&s, &link);
        assert_eq!(fs::read_link(&link).unwrap(), target);
        assert_eq!(target.exists(), present);
    }
    assert_eq!(fs::read_to_string(&target).unwrap(), "mine");
}

#[test]
fn a_directory_others_can_enter_or_that_is_a_link_gets_nothing() {
    for wide in [0o750, 0o755, 0o701] {
        let s = store();
        make_dir(&s, wide);
        only_printed(&s, &place(&s));
        assert_eq!((mode(&dir(&s)), names(&dir(&s)).len()), (wide, 0));
    }
    let s = store();
    let target = s.root.join("private");
    fs::create_dir_all(&target).unwrap();
    fs::set_permissions(&target, fs::Permissions::from_mode(0o700)).unwrap();
    fs::create_dir_all(dir(&s).parent().unwrap()).unwrap();
    symlink(&target, dir(&s)).unwrap();
    only_printed(&s, &place(&s));
    assert!(names(&target).is_empty());
}

#[test]
fn a_directory_that_cant_be_made_or_written_still_gives_the_listing() {
    let s = store();
    make_dir(&s, 0o500);
    only_printed(&s, &place(&s));
    assert!(names(&dir(&s)).is_empty());
    let s = store();
    // A file stands where the directory above it would be.
    fs::create_dir_all(s.root.join("state")).unwrap();
    fs::write(s.root.join("state/shirabe"), "").unwrap();
    only_printed(&s, &place(&s));
}

#[test]
fn a_place_the_quick_read_didnt_name_is_not_written() {
    let s = store();
    make_dir(&s, 0o700);
    let name = place(&s).file_name().unwrap().to_owned();
    let elsewhere = s.root.join(name);
    let named = dir(&s).join("notes.json");
    for p in [&elsewhere, &named] {
        only_printed(&s, p);
        assert!(!p.exists());
    }
}

/// A refusal is no listing, so there is no file, and the exit is the refusal's.
#[test]
fn a_refused_listing_leaves_no_file() {
    let s = store();
    let file = place(&s);
    let out = s
        .cmd(&["pending", "--in", "no name", "--listing-file"])
        .arg(&file)
        .output()
        .unwrap();
    let plain = s.cmd(&["pending", "--in", "no name"]).output().unwrap();
    assert_eq!(out.status.code(), plain.status.code());
    assert_eq!(out.stdout, plain.stdout);
    assert!(!out.status.success() && !file.exists());
}

#[test]
fn writing_a_listing_removes_old_ones_and_nothing_else() {
    let s = store();
    make_dir(&s, 0o700);
    let d = dir(&s);
    let hex = |c: char| c.to_string().repeat(32);
    let aged = |name: String, hours: u64| {
        let p = d.join(&name);
        fs::write(&p, "x").unwrap();
        let when = SystemTime::now() - Duration::from_secs(hours * HOUR);
        fs::File::options()
            .write(true)
            .open(&p)
            .unwrap()
            .set_modified(when)
            .unwrap();
        name
    };
    aged(format!("{}.json", hex('a')), 25);
    aged(format!("{}.json.part", hex('b')), 25);
    let mut stay = vec![
        aged(format!("{}.json", hex('c')), 23),
        aged("notes.json".into(), 48),
        aged(format!("{}.json.bak", hex('d')), 48),
        aged(format!("{}.json", &hex('e')[1..]), 48),
    ];
    // A link to an old file, and a directory, with a listing's name.
    let link = format!("{}.json", hex('f'));
    symlink(d.join("notes.json"), d.join(&link)).unwrap();
    let folder = format!("{}.json", hex('0'));
    fs::create_dir(d.join(&folder)).unwrap();
    stay.extend([link, folder]);

    let file = place(&s);
    let (_, err) = pending(&s, &file);
    assert_eq!(err, "");
    stay.push(file.file_name().unwrap().to_str().unwrap().to_string());
    stay.sort();
    assert_eq!(names(&d), stay);
}
