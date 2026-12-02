//! The two visibility lists, and the classification they give a row.
//!
//! The lists are two line files beside shirabe's other config:
//! `${XDG_CONFIG_HOME:-$HOME/.config}/shirabe/public-repos` and
//! `.../private-repos`. Each line holds one `owner/repo`; text from `#` on is
//! a comment, surrounding whitespace is trimmed and blank lines are skipped.
//! An owner matches `[A-Za-z0-9][A-Za-z0-9-]{0,38}` and a repository
//! `[A-Za-z0-9._-]{1,100}` other than `.` and `..`. There are no globs, no
//! URLs and no further path segments, and matching ignores ASCII case, as
//! GitHub does. A relative `XDG_CONFIG_HOME` is ignored, as the XDG rules
//! say, so the default directory is used.
//!
//! Each file fails closed on its own. A missing file is an empty list. A
//! file that is a symlink or not a regular file, isn't owned by the
//! operator, is writable by group or others, can't be read, is larger than
//! 1 MiB, isn't UTF-8, or holds a malformed line is defective. A defective
//! public list counts as empty. A defective private list leaves no row
//! public, and where its lines were still read (a malformed line, another
//! owner, a group- or world-writable file) every repository it parses
//! cleanly still marks a row private. Each defect gives one [`Diagnostic`]
//! naming the file's base name, and the line number for a line defect,
//! never the file's path or its content. The loader returns them; the
//! caller decides where they print.
//!
//! A row is classified from the repositories it names: any private one
//! makes it `private`, every one public (and at least one named) makes it
//! `public`, and anything else is `unknown`. A field that names a
//! repository but can't be parsed, or links to a host other than
//! `github.com`, counts as naming a repository on neither list. A link
//! parses only when the whole value is one link: a pull request link that
//! goes on, to a second line, trailing text, a `..` segment, a query or a
//! fragment, doesn't parse, so it can't make its row public by its first
//! repository.

use std::collections::BTreeSet;
use std::ffi::OsString;
use std::io::{self, Read};
use std::path::{Path, PathBuf};

use super::schema::Visibility;

/// The most a list file may hold.
pub const LIST_CAP: u64 = 1024 * 1024;

/// The longest owner GitHub allows.
const OWNER_MAX: usize = 39;
/// The longest repository name GitHub allows.
const REPO_MAX: usize = 100;

/// One of the two list files.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum ListName {
    Public,
    Private,
}

impl ListName {
    /// Both lists, public first.
    pub const ALL: [ListName; 2] = [ListName::Public, ListName::Private];

    /// The file's base name, the only part of its location a diagnostic
    /// names.
    pub const fn file_name(self) -> &'static str {
        match self {
            ListName::Public => "public-repos",
            ListName::Private => "private-repos",
        }
    }
}

/// What makes a list file defective.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Defect {
    /// The file is a symlink, whatever it points at.
    Symlink,
    /// The file is a directory, a FIFO, a socket or a device.
    NotRegular,
    /// Someone other than the operator owns the file.
    NotOwned,
    /// Group or others can write the file.
    Writable,
    /// The file couldn't be opened or read.
    Unreadable,
    /// The file is larger than [`LIST_CAP`].
    TooLarge,
    /// The file's bytes aren't UTF-8.
    NotUtf8,
    /// A line isn't an `owner/repo` entry: its 1-based number, and how many
    /// further malformed lines follow it.
    MalformedLine { line: usize, more: usize },
}

impl Defect {
    /// Whether the file's lines are still read with this defect, so a
    /// private list's clean lines still mark rows private.
    pub const fn lines_read(self) -> bool {
        matches!(
            self,
            Defect::NotOwned | Defect::Writable | Defect::MalformedLine { .. }
        )
    }

    fn phrase(self) -> String {
        match self {
            Defect::Symlink => "is a symlink".to_string(),
            Defect::NotRegular => "isn't a regular file".to_string(),
            Defect::NotOwned => "isn't owned by the operator".to_string(),
            Defect::Writable => "is writable by group or others".to_string(),
            Defect::Unreadable => "can't be read".to_string(),
            Defect::TooLarge => "is larger than 1 MiB".to_string(),
            Defect::NotUtf8 => "isn't UTF-8".to_string(),
            Defect::MalformedLine { line, more: 0 } => {
                format!("has a malformed line at line {line}")
            }
            Defect::MalformedLine { line, more: 1 } => {
                format!("has a malformed line at line {line}, and 1 more after it")
            }
            Defect::MalformedLine { line, more } => {
                format!("has a malformed line at line {line}, and {more} more after it")
            }
        }
    }
}

/// One defect in one list file.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Diagnostic {
    pub list: ListName,
    pub defect: Defect,
}

impl Diagnostic {
    /// The one stderr line for this defect. It names the file's base name,
    /// and the line number for a line defect, and nothing else from the
    /// file: no path, no content.
    pub fn stderr_line(&self) -> String {
        let effect = match self.list {
            ListName::Public => "it counts as empty",
            ListName::Private if self.defect.lines_read() => {
                "no session can be public, and the repositories it lists still read private"
            }
            ListName::Private => "no session can be public",
        };
        format!(
            "shirabe dashboard: the visibility list {} {}, so {effect}",
            self.list.file_name(),
            self.defect.phrase()
        )
    }
}

/// An `owner/repo` that passed the lists' shape rules, held in lower case
/// so two spellings that differ only in ASCII case are one repository.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct RepoRef(String);

impl RepoRef {
    /// Parse exactly `owner/repo`: no surrounding whitespace, no comment,
    /// no further segment.
    pub fn parse(text: &str) -> Option<RepoRef> {
        let (owner, repo) = text.split_once('/')?;
        RepoRef::from_parts(owner, repo)
    }

    /// Build from an owner and a repository name, each checked.
    pub fn from_parts(owner: &str, repo: &str) -> Option<RepoRef> {
        if !owner_ok(owner) || !repo_ok(repo) {
            return None;
        }
        Some(RepoRef(format!(
            "{}/{}",
            owner.to_ascii_lowercase(),
            repo.to_ascii_lowercase()
        )))
    }

    /// The repository as `owner/repo`, in lower case.
    pub fn as_str(&self) -> &str {
        &self.0
    }

    /// The repository's bare name, the part after the `/`.
    pub fn name(&self) -> &str {
        self.0.split_once('/').map_or("", |(_, r)| r)
    }
}

impl std::fmt::Display for RepoRef {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

fn owner_ok(owner: &str) -> bool {
    let b = owner.as_bytes();
    !b.is_empty()
        && b.len() <= OWNER_MAX
        && b[0].is_ascii_alphanumeric()
        && b.iter().all(|c| c.is_ascii_alphanumeric() || *c == b'-')
}

fn repo_ok(repo: &str) -> bool {
    let b = repo.as_bytes();
    !b.is_empty()
        && b.len() <= REPO_MAX
        && repo != "."
        && repo != ".."
        && b.iter()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'.' | b'_' | b'-'))
}

/// What a field that names a repository names.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum RepoMention {
    /// A repository, parsed.
    Repo(RepoRef),
    /// A value that should name a repository but can't be parsed as one, or
    /// a link to a host other than `github.com`. It is on neither list.
    Unparseable,
}

/// A repository's standing on the lists, as written.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RepoClass {
    /// On the private list (whether or not it is also on the public one).
    Private,
    /// On the public list only.
    Public,
    /// On neither list.
    Neither,
}

/// Trim the whitespace the lists and the link fields ignore: ASCII
/// whitespace only. Assembly reads a produced link key through this too,
/// so the classification and the section trim a link the same way, and a
/// value with other surrounding whitespace is no link in either.
pub fn trim_space(text: &str) -> &str {
    text.trim_matches(|c: char| c.is_ascii_whitespace())
}

/// `owner/repo#n` with a decimal `n`.
fn short_ref(text: &str) -> Option<RepoRef> {
    let (repo, n) = text.split_once('#')?;
    if n.is_empty() || !n.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    RepoRef::parse(repo)
}

/// Strip an ASCII-case-insensitive prefix.
fn strip_prefix_ci<'a>(text: &'a str, prefix: &str) -> Option<&'a str> {
    let head = text.get(..prefix.len())?;
    head.eq_ignore_ascii_case(prefix)
        .then(|| &text[prefix.len()..])
}

/// The path of a link whose scheme is `http` or `https` and whose host is
/// exactly `github.com` (no port, no user part, no other subdomain), in
/// any ASCII case: everything after the host's `/`.
fn github_path(text: &str) -> Option<&str> {
    let rest = strip_prefix_ci(text, "https://").or_else(|| strip_prefix_ci(text, "http://"))?;
    let (host, path) = rest.split_once('/')?;
    host.eq_ignore_ascii_case("github.com").then_some(path)
}

/// The path without the one trailing `/` a link may end with.
fn without_trailing_slash(path: &str) -> &str {
    path.strip_suffix('/').unwrap_or(path)
}

/// The `owner/repo` of a value that is, whole, one pull request link:
/// `http(s)://github.com/<owner>/<repo>/pull/<n>` with a decimal `n` and at
/// most one trailing `/`. A query, a fragment, a further segment, an empty,
/// `.` or `..` segment, whitespace or a control character anywhere makes it
/// no link: the owner and repository rules admit none of them, `pull` must
/// be exactly that, and `n` must be only digits.
fn github_pull_link(text: &str) -> Option<RepoRef> {
    let path = without_trailing_slash(github_path(text)?);
    let mut segments = path.split('/');
    let owner = segments.next()?;
    let repo = segments.next()?;
    let pull = segments.next()?;
    let n = segments.next()?;
    let digits = !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit());
    if segments.next().is_some() || pull != "pull" || !digits {
        return None;
    }
    RepoRef::from_parts(owner, repo)
}

/// The `owner/repo` of a value that is, whole, one repository link:
/// `http(s)://github.com/<owner>/<repo>` with at most one trailing `/`.
fn github_repo_link(text: &str) -> Option<RepoRef> {
    RepoRef::parse(without_trailing_slash(github_path(text)?))
}

/// What a pull request link names: a `pr_url` or `home_pr` value, or the
/// URL of a holding's pull request. A value names a repository only when,
/// apart from surrounding whitespace, the whole of it is one pull request
/// link (`http(s)://github.com/<owner>/<repo>/pull/<n>`) or one
/// `owner/repo#n`. The value is published whole, so a link that says more
/// than that, on a second line, in trailing text, through a `..` segment,
/// in a query or a fragment, is [`RepoMention::Unparseable`], never its
/// first repository; so is any other non-empty value. An empty value names
/// nothing.
pub fn mention_of_link(value: &str) -> Option<RepoMention> {
    let value = trim_space(value);
    if value.is_empty() {
        return None;
    }
    let found = github_pull_link(value).or_else(|| short_ref(value));
    Some(found.map_or(RepoMention::Unparseable, RepoMention::Repo))
}

/// What a holding's `repo` field names when the whole value, apart from
/// surrounding whitespace, is one `owner/repo`, one `owner/repo#n`, one
/// repository link or one pull request link on `github.com`. Any other
/// non-empty value is [`RepoMention::Unparseable`]. An empty value names
/// nothing.
pub fn mention_of_repo_field(value: &str) -> Option<RepoMention> {
    let value = trim_space(value);
    if value.is_empty() {
        return None;
    }
    let found = RepoRef::parse(value)
        .or_else(|| short_ref(value))
        .or_else(|| github_repo_link(value))
        .or_else(|| github_pull_link(value));
    Some(found.map_or(RepoMention::Unparseable, RepoMention::Repo))
}

/// Whether `c` may sit in a path segment after `owner/repo` of a link the
/// free-text check reads: unreserved URL characters and `%`.
fn is_path_char(c: char) -> bool {
    c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '~' | '%' | '-')
}

/// The punctuation prose puts right after a link.
const TRAILING_PUNCTUATION: [char; 6] = ['.', ',', ';', ':', '!', '?'];

/// Whether a path segment is `.` or `..`, counting a percent-encoded dot,
/// which a browser resolves the same way.
fn is_dot_segment(segment: &str) -> bool {
    let plain = segment.to_ascii_lowercase().replace("%2e", ".");
    plain == "." || plain == ".."
}

/// The repository a `github.com` link found inside free text points into,
/// or [`RepoMention::Unparseable`] when the link can't be read as exactly
/// one repository.
///
/// The free-text check calls this on a link that runs to the next space,
/// quote, bracket or backtick, so prose punctuation is still attached. One
/// trailing run of `.,;:!?` at the end of the path is that punctuation and
/// is set aside, so `example/tools,` and `example/tools.` read as
/// `example/tools`. The rest of the path must be `owner/repo`, each whole
/// by the lists' shape rules, followed by nothing or by segments of
/// `[A-Za-z0-9._~%-]` only, none of them `.` or `..`; the query and the
/// fragment must hold no `/` or `\`. Anything else (a second name joined
/// on with a comma, a second `://` link, a dot segment, a backslash) could
/// lead past the repository to another one, so it is
/// [`RepoMention::Unparseable`] and the check withholds the cell. An issue,
/// a tree or a pull request link reads by its repository, which is the
/// cautious reading for a cell withheld whole on a repository that isn't
/// public.
///
/// Never use this for a value that is published as a link: it names a
/// repository for a link that goes on past it. [`mention_of_link`] reads
/// those, and names a repository only for the whole value.
pub(super) fn mention_of_link_in_text(link: &str) -> RepoMention {
    let found = github_path(trim_space(link)).and_then(|path| {
        let (path, query) = path.split_at(path.find(['?', '#']).unwrap_or(path.len()));
        // Dot segments are looked for before the trailing run is set
        // aside, so `tools/..` can't pass as `tools/`.
        if query.contains(['/', '\\']) || path.split('/').any(is_dot_segment) {
            return None;
        }
        let mut segments = path.trim_end_matches(TRAILING_PUNCTUATION).split('/');
        let owner = segments.next()?;
        let repo = segments.next()?;
        if !segments.all(|s| !is_dot_segment(s) && s.chars().all(is_path_char)) {
            return None;
        }
        RepoRef::from_parts(owner, repo)
    });
    found.map_or(RepoMention::Unparseable, RepoMention::Repo)
}

/// The URL inside a holdings row's `[#n](URL)`. Assembly reads a row's
/// link through it too, so the classification and the section agree on
/// what a row links to.
pub fn holding_link(cell: &str) -> Option<String> {
    let rest = cell.strip_prefix("[#")?;
    let (n, rest) = rest.split_once("](")?;
    if n.is_empty() || !n.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let url = rest.strip_suffix(')')?;
    (!url.is_empty()).then(|| url.to_string())
}

/// Every repository a coordinator's `record/holdings` value names: each
/// holding's `repo` and the `owner/repo` of its pull request link
/// (`[#n](URL)`). `None` when the value isn't a JSON array, so the caller
/// treats the read as failed. A row that isn't an object, or a field that
/// names a repository with a value that isn't a string or doesn't parse,
/// adds [`RepoMention::Unparseable`].
pub fn mentions_of_holdings(bytes: &[u8]) -> Option<Vec<RepoMention>> {
    let v: serde_json::Value = serde_json::from_slice(bytes).ok()?;
    let rows = v.as_array()?;
    let mut out = Vec::new();
    for row in rows {
        let Some(row) = row.as_object() else {
            out.push(RepoMention::Unparseable);
            continue;
        };
        match row.get("repo") {
            None | Some(serde_json::Value::Null) => {}
            Some(serde_json::Value::String(s)) => out.extend(mention_of_repo_field(s)),
            Some(_) => out.push(RepoMention::Unparseable),
        }
        match row.get("pull_request") {
            None | Some(serde_json::Value::Null) => {}
            Some(serde_json::Value::String(s)) if trim_space(s).is_empty() => {}
            Some(serde_json::Value::String(s)) => {
                out.push(match holding_link(trim_space(s)) {
                    Some(url) => mention_of_link(&url).unwrap_or(RepoMention::Unparseable),
                    None => RepoMention::Unparseable,
                });
            }
            Some(_) => out.push(RepoMention::Unparseable),
        }
    }
    Some(out)
}

/// The environment the lists' directory comes from.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ConfigEnv {
    pub xdg_config_home: Option<OsString>,
    pub home: Option<OsString>,
}

impl ConfigEnv {
    /// This process's environment.
    pub fn from_process() -> ConfigEnv {
        ConfigEnv {
            xdg_config_home: std::env::var_os("XDG_CONFIG_HOME"),
            home: std::env::var_os("HOME"),
        }
    }

    /// shirabe's config directory: `$XDG_CONFIG_HOME/shirabe` when that is
    /// set to an absolute path, else `$HOME/.config/shirabe` when `HOME` is
    /// absolute. A relative or empty `XDG_CONFIG_HOME` is ignored. With
    /// neither, there is no directory and both lists are missing.
    pub fn config_dir(&self) -> Option<PathBuf> {
        let absolute =
            |v: &Option<OsString>| v.as_ref().map(PathBuf::from).filter(|p| p.is_absolute());
        let base = absolute(&self.xdg_config_home)
            .or_else(|| absolute(&self.home).map(|h| h.join(".config")))?;
        Some(base.join("shirabe"))
    }
}

/// The uid list files must be owned by: this process's effective uid.
pub fn operator_uid() -> u32 {
    // SAFETY: geteuid takes no arguments, can't fail and touches no memory.
    unsafe { libc::geteuid() }
}

/// One list as loaded.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
struct List {
    /// The repositories parsed cleanly.
    repos: BTreeSet<RepoRef>,
    /// Whether any defect was found.
    defective: bool,
}

/// What reading one file found.
enum FileRead {
    Missing,
    Refused(Defect),
    /// The text, and the owner and mode defects found on the way, which
    /// still let the lines be read.
    Text(String, Vec<Defect>),
}

/// Read one list file, refusing everything Decision 4's rules refuse, in
/// the order: kind (symlink, not regular), open, owner, mode, size, bytes.
fn read_file(path: &Path, operator: u32) -> FileRead {
    use rustix::fs::{Mode, OFlags};
    use std::os::unix::fs::MetadataExt;

    match std::fs::symlink_metadata(path) {
        Ok(m) if m.file_type().is_symlink() => return FileRead::Refused(Defect::Symlink),
        Ok(m) if !m.file_type().is_file() => return FileRead::Refused(Defect::NotRegular),
        Ok(_) => {}
        Err(e) if e.kind() == io::ErrorKind::NotFound => return FileRead::Missing,
        Err(e) if e.raw_os_error() == Some(libc::ENOTDIR) => return FileRead::Missing,
        Err(_) => return FileRead::Refused(Defect::Unreadable),
    }
    let fd = match rustix::fs::open(
        path,
        OFlags::RDONLY | OFlags::NONBLOCK | OFlags::NOFOLLOW | OFlags::NOCTTY | OFlags::CLOEXEC,
        Mode::empty(),
    ) {
        Ok(fd) => fd,
        Err(rustix::io::Errno::NOENT) => return FileRead::Missing,
        Err(rustix::io::Errno::LOOP) => return FileRead::Refused(Defect::Symlink),
        Err(_) => return FileRead::Refused(Defect::Unreadable),
    };
    let file = std::fs::File::from(fd);
    let Ok(meta) = file.metadata() else {
        return FileRead::Refused(Defect::Unreadable);
    };
    if !meta.file_type().is_file() {
        return FileRead::Refused(Defect::NotRegular);
    }
    let mut kept = Vec::new();
    if meta.uid() != operator {
        kept.push(Defect::NotOwned);
    }
    if meta.mode() & 0o022 != 0 {
        kept.push(Defect::Writable);
    }
    if meta.len() > LIST_CAP {
        return FileRead::Refused(Defect::TooLarge);
    }
    let mut bytes = Vec::new();
    if file.take(LIST_CAP + 1).read_to_end(&mut bytes).is_err() {
        return FileRead::Refused(Defect::Unreadable);
    }
    if bytes.len() as u64 > LIST_CAP {
        return FileRead::Refused(Defect::TooLarge);
    }
    match String::from_utf8(bytes) {
        Ok(text) => FileRead::Text(text, kept),
        Err(_) => FileRead::Refused(Defect::NotUtf8),
    }
}

/// Parse a list's text: the repositories on its clean lines, and the
/// first malformed line with the count of those after it.
fn parse_text(text: &str) -> (BTreeSet<RepoRef>, Option<Defect>) {
    let mut repos = BTreeSet::new();
    let mut first_bad: Option<usize> = None;
    let mut more = 0;
    for (i, line) in text.split('\n').enumerate() {
        let entry = trim_space(line.split('#').next().unwrap_or(""));
        if entry.is_empty() {
            continue;
        }
        match RepoRef::parse(entry) {
            Some(r) => {
                repos.insert(r);
            }
            None if first_bad.is_none() => first_bad = Some(i + 1),
            None => more += 1,
        }
    }
    let defect = first_bad.map(|line| Defect::MalformedLine { line, more });
    (repos, defect)
}

/// Load one list from `path`, adding its diagnostics to `diags`.
fn load_list(
    name: ListName,
    path: Option<&Path>,
    operator: u32,
    diags: &mut Vec<Diagnostic>,
) -> List {
    let Some(path) = path else {
        return List::default();
    };
    let mut report = |defect| diags.push(Diagnostic { list: name, defect });
    match read_file(path, operator) {
        FileRead::Missing => List::default(),
        FileRead::Refused(defect) => {
            report(defect);
            List {
                repos: BTreeSet::new(),
                defective: true,
            }
        }
        FileRead::Text(text, kept) => {
            let (repos, bad) = parse_text(&text);
            let defective = !kept.is_empty() || bad.is_some();
            for defect in kept.into_iter().chain(bad) {
                report(defect);
            }
            List { repos, defective }
        }
    }
}

/// Both lists, loaded once per document.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct VisibilityLists {
    public: List,
    private: List,
}

/// The lists and what was wrong with them.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Loaded {
    pub lists: VisibilityLists,
    /// One per defect, public list first; the caller prints them.
    pub diagnostics: Vec<Diagnostic>,
}

/// Load both lists from the directory `env` names, owned by this process's
/// effective uid.
pub fn load(env: &ConfigEnv) -> Loaded {
    load_in(env.config_dir().as_deref(), operator_uid())
}

/// Where a run loads its lists from: a directory, and the uid the files
/// must be owned by. Tests point it at their own directory, and pass
/// another uid to stand for a file the operator doesn't own.
#[doc(hidden)]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ListSource {
    pub dir: Option<PathBuf>,
    pub operator: u32,
}

impl ListSource {
    /// The directory `env` names, for this process's effective uid.
    pub fn from_env(env: &ConfigEnv) -> ListSource {
        ListSource {
            dir: env.config_dir(),
            operator: operator_uid(),
        }
    }

    /// Load both lists, once.
    pub fn load(&self) -> Loaded {
        load_in(self.dir.as_deref(), self.operator)
    }
}

/// Load both lists from `dir`, requiring files owned by `operator`. Tests
/// pass another uid to stand for a file the operator doesn't own.
#[doc(hidden)]
pub fn load_in(dir: Option<&Path>, operator: u32) -> Loaded {
    let mut diagnostics = Vec::new();
    let path = |name: ListName| dir.map(|d| d.join(name.file_name()));
    let public = load_list(
        ListName::Public,
        path(ListName::Public).as_deref(),
        operator,
        &mut diagnostics,
    );
    let private = load_list(
        ListName::Private,
        path(ListName::Private).as_deref(),
        operator,
        &mut diagnostics,
    );
    Loaded {
        lists: VisibilityLists { public, private },
        diagnostics,
    }
}

impl VisibilityLists {
    /// Both lists missing: every row is `unknown`.
    pub fn empty() -> VisibilityLists {
        VisibilityLists::default()
    }

    /// Both lists from their texts, as clean files would give them. For
    /// tests; a malformed line makes that list defective as in a file.
    #[doc(hidden)]
    pub fn from_texts(public: &str, private: &str) -> VisibilityLists {
        let list = |text: &str| {
            let (repos, bad) = parse_text(text);
            List {
                repos,
                defective: bad.is_some(),
            }
        };
        VisibilityLists {
            public: list(public),
            private: list(private),
        }
    }

    /// Whether the public list was defective, so it counts as empty.
    pub fn public_defective(&self) -> bool {
        self.public.defective
    }

    /// Whether the private list was defective, so no row can be public.
    pub fn private_defective(&self) -> bool {
        self.private.defective
    }

    /// Whether any row can be public at all.
    pub fn can_be_public(&self) -> bool {
        !self.private.defective
    }

    /// The public list's repositories, in order; none when it is defective.
    pub fn public_repos(&self) -> impl Iterator<Item = &RepoRef> {
        let take = !self.public.defective;
        self.public.repos.iter().filter(move |_| take)
    }

    /// The private list's repositories, in order: every one parsed cleanly,
    /// a defective file's included.
    pub fn private_repos(&self) -> impl Iterator<Item = &RepoRef> {
        self.private.repos.iter()
    }

    /// Where one repository stands. The private list wins over the public
    /// one, and a defective public list counts as empty.
    pub fn repo_class(&self, repo: &RepoRef) -> RepoClass {
        if self.private.repos.contains(repo) {
            RepoClass::Private
        } else if !self.public.defective && self.public.repos.contains(repo) {
            RepoClass::Public
        } else {
            RepoClass::Neither
        }
    }

    /// Classify a row from the repositories it names: any private one makes
    /// it `private`; every one public, at least one named and the private
    /// list sound makes it `public`; anything else is `unknown`.
    pub fn classify<'a, I>(&self, mentions: I) -> Visibility
    where
        I: IntoIterator<Item = &'a RepoMention>,
    {
        let mut named = false;
        let mut all_public = true;
        for mention in mentions {
            named = true;
            match mention {
                RepoMention::Repo(r) => match self.repo_class(r) {
                    RepoClass::Private => return Visibility::Private,
                    RepoClass::Public => {}
                    RepoClass::Neither => all_public = false,
                },
                RepoMention::Unparseable => all_public = false,
            }
        }
        if named && all_public && self.can_be_public() {
            Visibility::Public
        } else {
            Visibility::Unknown
        }
    }

    /// The lists as the classification reads them, for the full-mode ledger:
    /// each list's base name, whether it is defective, and its repositories
    /// in order, one per line. Comments, blank lines, whitespace, case and
    /// line order don't change it; adding or removing a repository does.
    pub fn normalized_text(&self) -> String {
        let mut out = String::new();
        for (name, list) in [
            (ListName::Public, &self.public),
            (ListName::Private, &self.private),
        ] {
            out.push_str(name.file_name());
            out.push_str(if list.defective {
                " defective\n"
            } else {
                " sound\n"
            });
            let keep = name == ListName::Private || !list.defective;
            for repo in list.repos.iter().filter(|_| keep) {
                out.push_str(repo.as_str());
                out.push('\n');
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn repo(s: &str) -> RepoRef {
        RepoRef::parse(s).unwrap()
    }

    #[test]
    fn owners_and_repositories_follow_the_shape_rules() {
        assert!(RepoRef::parse("example/tools").is_some());
        assert!(RepoRef::parse("a/b").is_some());
        assert!(RepoRef::parse("a-b/c.d_e-f").is_some());
        assert!(RepoRef::parse(&format!("{}/r", "a".repeat(39))).is_some());
        assert!(RepoRef::parse(&format!("{}/r", "a".repeat(40))).is_none());
        assert!(RepoRef::parse(&format!("o/{}", "r".repeat(100))).is_some());
        assert!(RepoRef::parse(&format!("o/{}", "r".repeat(101))).is_none());
        for bad in [
            "-a/b", "a_b/c", "a/", "/b", "a", "a/b/c", "a/.", "a/..", "a/b*", "a/b c", "a /b",
            "*/b", "a/ü", "",
        ] {
            assert!(RepoRef::parse(bad).is_none(), "{bad:?}");
        }
        assert!(RepoRef::parse("a/...").is_some());
    }

    #[test]
    fn case_folds_to_one_repository() {
        assert_eq!(repo("Example/Tools"), repo("example/tools"));
        assert_eq!(repo("Example/Tools").as_str(), "example/tools");
        assert_eq!(repo("Example/Tools").name(), "tools");
    }

    #[test]
    fn links_name_a_repository_only_on_github() {
        let r = |s: &str| mention_of_link(s);
        let tools = Some(RepoMention::Repo(repo("example/tools")));
        assert_eq!(r("https://github.com/example/tools/pull/12"), tools);
        assert_eq!(r("  https://GitHub.com/Example/Tools/pull/12\n"), tools);
        assert_eq!(r("http://github.com/example/tools/pull/12"), tools);
        assert_eq!(r("example/tools#12"), tools);
        assert_eq!(r(""), None);
        assert_eq!(r("  \n"), None);
        for other in [
            // A pull request link names a repository; a repository link,
            // or one with a query, isn't one.
            "http://github.com/example/tools",
            "https://github.com/example/tools?x=1",
            "https://gitlab.com/example/tools/pull/1",
            "https://www.github.com/example/tools/pull/1",
            "https://github.com.evil.example/example/tools/pull/1",
            "https://github.com:443/example/tools/pull/1",
            "https://user@github.com/example/tools/pull/1",
            "https://github.com/example",
            "https://github.com/example/../pull/1",
            "example/tools",
            "example/tools#",
            "example/tools#x",
            "not a link",
            "ftp://github.com/example/tools",
        ] {
            assert_eq!(r(other), Some(RepoMention::Unparseable), "{other}");
        }
    }

    #[test]
    fn a_link_names_a_repository_only_when_the_whole_value_is_one_pull_request_link() {
        let r = |s: &str| mention_of_link(s);
        let tools = Some(RepoMention::Repo(repo("example/tools")));
        for good in [
            "https://github.com/example/tools/pull/12",
            "https://github.com/example/tools/pull/12/",
            "HTTPS://GITHUB.COM/example/tools/pull/12",
            "http://github.com/example/tools/pull/12",
            "\thttps://github.com/example/tools/pull/12\n",
            "example/tools#12",
            " Example/Tools#12 ",
        ] {
            assert_eq!(r(good), tools, "{good:?}");
        }
        for bad in [
            "https://github.com/example/tools/pull/12\nhttps://github.com/example/internal/pull/2",
            "https://github.com/example/tools/pull/12\rhttps://github.com/example/internal/pull/2",
            "https://github.com/example/tools/pull/12 and example/internal#2",
            "https://github.com/example/tools/pull/12\tsee example/internal",
            "https://github.com/example/tools/pull/12/../../../../example/internal/pull/2",
            "https://github.com/example/tools/../internal/pull/2",
            "https://github.com/example/./tools/pull/2",
            "https://github.com/example/tools/pull/12?from=example/internal",
            "https://github.com/example/tools/pull/12?",
            "https://github.com/example/tools/pull/12#example/internal",
            "https://github.com/example/tools/pull/12#",
            "https://github.com/example/tools/pull/12//",
            "https://github.com/example/tools/pull/12/files",
            "https://github.com/example/tools/PULL/12",
            "https://github.com/example/tools/pull/",
            "https://github.com/example/tools/pull/x",
            "https://github.com/example/tools/pull/1\u{0}",
            "https://github.com/example/tools/pull/1\u{1b}[0m",
            "https://github.com/example/tools/pull/1\u{200b}",
            "https://github.com//example/tools/pull/1",
            "https://github.com/example/tools/issues/1",
            "https://github.com/example/tools",
            "https://github.com/example/tools/",
            "example/tools#12 example/internal#2",
            "example/tools#12\nexample/internal#2",
            "example/tools#12#2",
            "example/tools/x#12",
        ] {
            assert_eq!(r(bad), Some(RepoMention::Unparseable), "{bad:?}");
        }
    }

    #[test]
    fn a_repo_field_names_a_repository_only_when_the_whole_value_is_one_reference() {
        let f = |s: &str| mention_of_repo_field(s);
        let tools = Some(RepoMention::Repo(repo("example/tools")));
        for good in [
            "example/tools",
            "example/tools#3",
            "https://github.com/example/tools",
            "https://github.com/example/tools/",
            "https://github.com/example/tools/pull/3",
        ] {
            assert_eq!(f(good), tools, "{good:?}");
        }
        for bad in [
            "example/tools\nexample/internal",
            "example/tools example/internal",
            "https://github.com/example/tools\nhttps://github.com/example/internal",
            "https://github.com/example/tools/../internal",
            "https://github.com/example/tools?x=example/internal",
            "https://github.com/example/tools#example/internal",
            "https://github.com/example/tools/tree/main",
        ] {
            assert_eq!(f(bad), Some(RepoMention::Unparseable), "{bad:?}");
        }
    }

    #[test]
    fn a_holding_whose_link_says_more_than_one_pull_request_is_unparseable() {
        let got = mentions_of_holdings(
            br##"[{"repo":"example/tools","pull_request":"[#1](https://github.com/example/tools/pull/1?x=example/internal)"},
                 {"repo":"example/tools","pull_request":"[#1](https://github.com/example/tools/pull/1\nhttps://github.com/example/internal/pull/2)"}]"##,
        )
        .unwrap();
        assert_eq!(
            got,
            [
                RepoMention::Repo(repo("example/tools")),
                RepoMention::Unparseable,
                RepoMention::Repo(repo("example/tools")),
                RepoMention::Unparseable,
            ]
        );
    }

    #[test]
    fn a_repo_field_accepts_the_bare_form() {
        let tools = Some(RepoMention::Repo(repo("example/tools")));
        assert_eq!(mention_of_repo_field("example/tools"), tools);
        assert_eq!(mention_of_repo_field("Example/Tools#3"), tools);
        assert_eq!(
            mention_of_repo_field("https://github.com/example/tools"),
            tools
        );
        assert_eq!(mention_of_repo_field(""), None);
        assert_eq!(
            mention_of_repo_field("tools"),
            Some(RepoMention::Unparseable)
        );
        assert_eq!(
            mention_of_repo_field("https://gitlab.com/example/tools"),
            Some(RepoMention::Unparseable)
        );
    }

    #[test]
    fn a_link_in_text_reads_its_repository_past_trailing_punctuation() {
        let tools = RepoMention::Repo(repo("example/tools"));
        for link in [
            "https://github.com/example/tools",
            "https://github.com/example/tools,",
            "https://github.com/example/tools;",
            "https://github.com/example/tools:",
            "https://github.com/example/tools!",
            "https://github.com/example/tools?",
            "https://github.com/example/tools.",
            "https://github.com/example/tools...",
            "https://github.com/example/tools/",
            "https://github.com/example/tools/tree/main",
            "https://github.com/example/tools/issues/3,",
            "https://github.com/example/tools/pull/1#issuecomment-9",
            "https://github.com/example/tools/issues?q=is%3Aopen",
        ] {
            assert_eq!(mention_of_link_in_text(link), tools, "{link:?}");
        }
        assert_eq!(
            mention_of_link_in_text("https://github.com/example/tools.js"),
            RepoMention::Repo(repo("example/tools.js"))
        );
    }

    #[test]
    fn a_link_in_text_that_could_lead_elsewhere_is_unparseable() {
        for link in [
            "https://github.com/",
            "https://github.com/example",
            "https://github.com/example,",
            "https://github.com/exa,mple/tools",
            "https://github.com/example/,tools",
            "https://github.com/example/tools,https://github.com/example/hidden",
            "https://github.com/example/tools,example/hidden",
            "https://github.com/example/tools/issues/3,https://github.com/example/hidden",
            "https://github.com/example/tools/../../example/hidden/x",
            "https://github.com/example/tools/./x",
            "https://github.com/example/tools.js/../tools",
            "https://github.com/example/tools/%2e%2E/%2e./example/hidden",
            "https://github.com/example/tools\\..\\..\\example\\hidden",
            "https://github.com/example/tools/x\\..\\..\\..\\example\\hidden",
            "https://github.com/example/tools/pull/1?r=example/hidden",
            "https://github.com/example/tools/pull/1#example/hidden",
            "https://github.com/example/tools/pull/1?r=example\\hidden",
            "https://gitlab.com/example/tools",
        ] {
            assert_eq!(
                mention_of_link_in_text(link),
                RepoMention::Unparseable,
                "{link:?}"
            );
        }
    }

    #[test]
    fn a_holdings_cell_gives_its_url() {
        assert_eq!(
            holding_link("[#12](https://github.com/example/tools/pull/12)").as_deref(),
            Some("https://github.com/example/tools/pull/12")
        );
        assert_eq!(holding_link(""), None);
        assert_eq!(holding_link("[#x](u)"), None);
        assert_eq!(holding_link("https://github.com/a/b/pull/1"), None);
    }

    #[test]
    fn holdings_name_each_repo_and_pull_request() {
        let got = mentions_of_holdings(
            br##"[{"repo":"example/tools","pull_request":"[#1](https://github.com/example/both/pull/1)"},
                 {"repo":"","pull_request":""},
                 {"repo":7,"pull_request":"#1"},
                 {"pull_request":"[#2](https://gitlab.com/x/y/pull/2)"},
                 3]"##,
        )
        .unwrap();
        assert_eq!(
            got,
            [
                RepoMention::Repo(repo("example/tools")),
                RepoMention::Repo(repo("example/both")),
                RepoMention::Unparseable,
                RepoMention::Unparseable,
                RepoMention::Unparseable,
                RepoMention::Unparseable,
            ]
        );
        assert_eq!(mentions_of_holdings(b"[]").unwrap(), []);
        assert_eq!(mentions_of_holdings(b"{}"), None);
        assert_eq!(mentions_of_holdings(b"not json"), None);
    }

    #[test]
    fn a_list_parses_comments_blanks_and_whitespace() {
        let (repos, bad) = parse_text(
            "# public repositories\n\n  example/tools  # the tools\n\tExample/Both\r\n   \n#x/y\n",
        );
        assert_eq!(bad, None);
        assert_eq!(
            repos.into_iter().collect::<Vec<_>>(),
            [repo("example/both"), repo("example/tools")]
        );
    }

    #[test]
    fn the_first_malformed_line_is_named_with_the_count_after_it() {
        let (repos, bad) = parse_text("example/tools\nexample/tools/x\na/b\n*/c\nhttps://x/y\n");
        assert_eq!(bad, Some(Defect::MalformedLine { line: 2, more: 2 }));
        assert_eq!(
            repos.into_iter().collect::<Vec<_>>(),
            [repo("a/b"), repo("example/tools")]
        );
    }

    #[test]
    fn classification_follows_the_rule() {
        let lists = VisibilityLists::from_texts(
            "example/tools\nexample/both\n",
            "example/internal\nexample/both\n",
        );
        let m = |s: &str| mention_of_link(s).unwrap();
        let class = |v: &[&str]| lists.classify(v.iter().map(|s| m(s)).collect::<Vec<_>>().iter());
        assert_eq!(class(&["example/tools#1"]), Visibility::Public);
        assert_eq!(
            class(&["Example/Tools#1", "https://github.com/example/tools/pull/2"]),
            Visibility::Public
        );
        assert_eq!(
            class(&["example/tools#1", "example/internal#2"]),
            Visibility::Private
        );
        assert_eq!(class(&["example/both#1"]), Visibility::Private);
        assert_eq!(class(&["example/other#1"]), Visibility::Unknown);
        assert_eq!(class(&[]), Visibility::Unknown);
        assert_eq!(class(&["nonsense"]), Visibility::Unknown);
        assert_eq!(
            class(&["https://gitlab.com/example/tools/pull/1"]),
            Visibility::Unknown
        );
        assert_eq!(class(&["example/tools#1", "nonsense"]), Visibility::Unknown);
        assert_eq!(
            class(&["nonsense", "example/internal#1"]),
            Visibility::Private
        );
    }

    #[test]
    fn empty_lists_make_everything_unknown() {
        let lists = VisibilityLists::empty();
        let tools = RepoMention::Repo(repo("example/tools"));
        assert_eq!(lists.classify([&tools]), Visibility::Unknown);
        assert_eq!(
            lists.normalized_text(),
            VisibilityLists::from_texts("", "").normalized_text()
        );
    }

    #[test]
    fn defective_lists_fail_closed() {
        let tools = RepoMention::Repo(repo("example/tools"));
        let internal = RepoMention::Repo(repo("example/internal"));
        let bad_public = VisibilityLists::from_texts("example/tools\nx/y/z\n", "");
        assert!(bad_public.public_defective());
        assert_eq!(bad_public.classify([&tools]), Visibility::Unknown);
        assert_eq!(bad_public.public_repos().count(), 0);
        let bad_private =
            VisibilityLists::from_texts("example/tools\n", "example/internal\nexample/..\n");
        assert_eq!(bad_private.classify([&tools]), Visibility::Unknown);
        assert_eq!(bad_private.classify([&internal]), Visibility::Private);
    }

    #[test]
    fn the_normalized_text_moves_with_repositories_only() {
        let base = VisibilityLists::from_texts("example/tools\n", "example/internal\n");
        let commented = VisibilityLists::from_texts(
            "# a comment\n\n  Example/Tools \n",
            "\nexample/internal # private\n",
        );
        assert_eq!(base.normalized_text(), commented.normalized_text());
        let added =
            VisibilityLists::from_texts("example/tools\nexample/new\n", "example/internal\n");
        assert_ne!(base.normalized_text(), added.normalized_text());
        let added_private =
            VisibilityLists::from_texts("example/tools\n", "example/internal\nexample/new\n");
        assert_ne!(base.normalized_text(), added_private.normalized_text());
        let moved = VisibilityLists::from_texts("example/tools\nexample/internal\n", "");
        assert_ne!(base.normalized_text(), moved.normalized_text());
    }

    #[test]
    fn the_config_dir_ignores_a_relative_xdg_config_home() {
        let env = |xdg: Option<&str>, home: Option<&str>| ConfigEnv {
            xdg_config_home: xdg.map(OsString::from),
            home: home.map(OsString::from),
        };
        assert_eq!(
            env(Some("/x/cfg"), Some("/h")).config_dir(),
            Some(PathBuf::from("/x/cfg/shirabe"))
        );
        assert_eq!(
            env(Some("rel/cfg"), Some("/h")).config_dir(),
            Some(PathBuf::from("/h/.config/shirabe"))
        );
        assert_eq!(
            env(Some(""), Some("/h")).config_dir(),
            Some(PathBuf::from("/h/.config/shirabe"))
        );
        assert_eq!(
            env(None, Some("/h")).config_dir(),
            Some(PathBuf::from("/h/.config/shirabe"))
        );
        assert_eq!(env(Some("rel"), Some("rel-home")).config_dir(), None);
        assert_eq!(env(None, None).config_dir(), None);
    }

    #[test]
    fn diagnostics_name_the_base_name_and_line_only() {
        let d = Diagnostic {
            list: ListName::Private,
            defect: Defect::MalformedLine { line: 3, more: 0 },
        };
        let line = d.stderr_line();
        assert!(line.contains("private-repos"), "{line}");
        assert!(line.contains("line 3"), "{line}");
        assert!(line.contains("still read private"), "{line}");
        assert!(!line.contains('\n'));
        let d = Diagnostic {
            list: ListName::Public,
            defect: Defect::Symlink,
        };
        assert!(d.stderr_line().contains("public-repos"));
        assert!(d.stderr_line().ends_with("counts as empty"));
        let d = Diagnostic {
            list: ListName::Private,
            defect: Defect::TooLarge,
        };
        assert!(d.stderr_line().ends_with("no session can be public"));
    }
}
