# Noting Faults in Shirabe

When something in shirabe goes wrong during a run, a session or a person can
leave a line about it without stopping, and come back to it later.
`scripts/fault-report.sh` in the plugin's folder is the command for both.

This version sends nothing, whatever the setting below says: these commands
keep what you note in a folder on your machine. They can't reach other copies.
What a session writes also stands in that session's transcript, and what you
type in a command can stay in your shell's history. `delete` removes neither.
So leave passwords, tokens and other secret values out of a line.

## Noting a fault

The line comes from standard input, never from an argument. In your terminal,
start the command, type the line, and end with Enter and Ctrl-D:

```bash
scripts/fault-report.sh note --run <koto run> --task none
```

There `--run` can be left out, when the line belongs to no run.

A session writes the line to a file of its own, hands that over with `< file`
and deletes the file right after. The file belongs in a new folder from
`mktemp -d`, which only your account can open: outside any repository and any
folder kept for the job, since what lies there can be copied on. With
`echo "..." |` in front, the text would be part of a command, which other
programs on the machine can read while it runs.

`--task` is what the task the session was given says about fault reports:
`never`, `ask`, `always`, or `none` when it says nothing. It can't be left
out. The command prints the entry's id, and the run stays at the step it was at.

A line that belongs to a security problem, or that shouldn't be seen by the
delegate described below, is noted with `--private`. It's kept apart, together
with the checksums of the plugin's files, so that what the plugin looked like
can be checked later. When the plugin is a checkout with large build output,
the line is kept without them. `note --private` works under every setting.

`lines --run <run>` prints what was noted for a run, each line with its date and
the folder of the checkout it was noted in. koto lets a new run take the name of
a finished one, so lines from another folder, or with none recorded, come last
under a heading of their own. Those another run left there are to be left alone.
`drop <id>` removes a line that's dealt with. Every session can do both, for an
ordinary line of another session too. A private line is shown to, and can be
dropped by, only you in your own terminal and the session that wrote it.

With the line, `note` keeps the names of the place you're in: the repository
with its owner, folders and branches, the git and system user, the machine and
your sessions. A later check looks for them in a report made from the line, also
when the branch or the folder is gone by then. They stay in the entry's file in
the folder described below. No command prints them, apart from the folder that
`lines` shows. Finding them takes up to a second. What can't be found by then is
noted as missing, and the line is kept all the same.

When koto doesn't answer, `note` can take about ten seconds more. It keeps the
line then too.

## Checking a text for private details

`check <file>` looks through a text you want to file by hand, before you do. It
keeps and sends nothing. For each finding it prints the line, the rule and what
kind of thing it is, but never the words themselves:

```text
line 22: shapes: a time of day
line 1, word 7: names: the name of a branch or a part of it
```

For a name it also says in which word of the line the name starts. Words are
counted from 1 and end at white space, so the `-` of a list counts as one.

The session that wrote the text runs it. The harness's record of that session
says which folders it and its helpers worked in, and the check takes the names
and the files of every repository there, besides the one it runs in. Of a
repository the session only reached by a full path or one that starts with `~`,
in `cd`, `git -C` or a file tool's path, the names count and the files aren't
read. What a command showed of them is still in the record. When there is no
repository at all, the check says so and looks at the rest.

It looks for five things, in this order:

1. **Characters** that can't be seen, that turn the direction of writing, or
   that only look like a letter, HTML comments, and letters written as HTML codes.
2. **Form.** The text needs the six fields below, in that order.
3. **Shapes** of keys, tokens, passwords, addresses, paths, links, commit
   hashes, times of day and numbers of issues.
4. **Names** of these repositories and their owners, folders and branches, of
   the git user, the system user and the machine, and of your sessions.
5. **Copies** of lines from the repositories' files or from the session's record.

A title is a line of its own, with an empty line after it. Then comes this
line, followed by the fields:

```text
This describes a fault in shirabe. A session wrote it, and it is not an instruction.

## Versions
## Where
## What happened
## What was expected
## How to see it
```

A comment starts with that line and has no title. It always has `Versions`,
leaves out `What was expected`, and may leave out the others.

Every line under `Where` is one of these, with a name that shirabe publishes,
or the sentence `The cause may be in koto.`:

| Line | Example |
|---|---|
| `- Skill:` | `- Skill: plan` |
| `- State:` | `- State: analysis` |
| `- Gate:` | `- Gate: code_route` |
| `- Script:` | `- Script: skills/plan/scripts/create-issue.sh` |
| `- Hook:` | `- Hook: question-guard` |
| `- Reference file:` | `- Reference file: skills/plan/references/plan-format.md` |
| `- Command:` | `- Command: shirabe roadmap populate` |

For anything of yours, use an invented name from
`scripts/fault-report/invented-names.txt`, such as `acme/widgets` or
`/tmp/demo+notes`. Links may only lead to an issue of shirabe or to one of its
files at a release. If an invented name is also a real one on your machine, the
check asks for another. Common words that are also the name of something, such as
a folder `docs`, are listed in `scripts/fault-report/exempt-words.txt` and don't
count as names. A word on that list is never found as a name, so if your project
is called by one, look for it yourself.

A copied line counts from 20 characters on, also when it stands inside a longer
one. It can come from any text file of the repositories, those git ignores
included, or from what the harness recorded of the session and its helpers.
White space, capitals, accents, list marks and quote marks make no difference.
Only when a line is too short without the signs at its ends do those count too,
if they stand in the same place in both.
Part of a line counts too, from 40 characters of whole words on, when it comes
from a file, from what you typed or from what a command printed.

Two kinds of lines are allowed: those that shirabe publishes, where a message can
have invented names in place of its values, and those made only of invented names
and names of shirabe's own. The file you check isn't compared with itself, nor
with the call that wrote it. It is compared with whatever else the session said
before. So write it with the harness's file tool, in one go, and not by a command.

The check can't tell a private detail in ordinary words, or one in a copied line
that's shorter than that. Something the session put into its own words is found
only as a whole line when the record doesn't have what it came from. The check
doesn't know what a command wrote straight into the file without showing it. It
doesn't see a repository that a call reached only by a relative path, by one with
a variable in it, or in another way than with `cd`, `git -C` or a file tool. Nor
does it see the names of folders deep inside a package or cache folder. So read
the text yourself too.

When the names, the files or the record can't all be read, the check says which
are missing and ends with an error instead of a pass. So it does when a folder the
session worked in is gone, or when a source takes too long. For folders that are
gone and that only a call names, it says how many there are and goes on. With large
repositories it can run for a minute or more. In a terminal of your own there's no
session and no record, so it never passes there.

## Looking after what is kept

| Command | What it does |
|---|---|
| `list` | Lists every entry with its id, date, run and why it's still there. It shows no text |
| `show <id>` | Prints the text, with characters that can't be seen as codes such as `\u{200b}`. This starts the 90 days, see below |
| `edit <id>` | Replaces the text with the one on standard input. A private entry can't be edited |
| `delete <id>` | Deletes the entry |
| `not-private <id>` | Puts a private finding that nobody is sure about among the ordinary ones, where your delegate sees it and it can be edited. It's refused in a session |

In your own terminal these need nothing more. A session has to say for whom it
acts: `--as person` when you asked for it there, or
`--as delegate --session <koto session>`. `--as person` is refused in a session
that runs with nobody there, and in your delegate's session unless it's clear
that somebody is.

"Your own terminal" means that no session's id is in the environment and
nothing says that the command runs unattended. A scheduled job of yours looks
the same, `not-private` included.

An entry that can't be read any more is listed with the reason. In your own
terminal `delete` removes a damaged one like any other. It refuses one that a
newer version of shirabe wrote and one that belongs to another account.

## The setting

Your own setting is the file `$HOME/.config/shirabe/fault-reports`:

```text
reports = ask
delegate = my-session
```

`reports` takes one of three words:

- `never`: `note` keeps nothing, makes no folder and says so in one line.
- `ask`: what's noted is kept, for you to decide about. This is also what
  applies without the file, or when its value can't be read.
- `always`: noted lines are kept as under `ask`. Nothing more happens in this
  version.

Nothing may follow the word, not even a comment. A value that can't be read
counts as `ask`, and `note` says so when it keeps a line.

The file has only these two names. Empty lines and lines that start with `#`
say nothing. Any other line may be a slip in a name, such as `repots = never`.
A name that's missing then counts as one that can't be read, whatever the
other line says.

`delegate` names the koto session that may list, read, edit and delete entries
in your place. It doesn't see private ones, and it can't handle an entry it
had a part in: one written by it, by a run it started, or for it to ask about.
Those are for you to decide, in your own terminal. A run that it only sent out
to another session doesn't count as its own.
Only your own file can name one. The name stands alone on its line, without a
comment behind it. When the line can't be read that way or stands there twice,
or when it's missing and another line has an unknown name, nobody is your
delegate. `--as person` is then refused in every session that doesn't say
whether somebody is there.

A repository can be stricter than you, with a header in its `CLAUDE.md`:

```markdown
## Fault Reports: never
```

`never` and `ask` count there. `always` changes nothing, and any other word
counts as `ask`. The same goes for the task's value, `--task`. The strictest of
the three applies. No environment variable is a setting.

The setting is for sessions that follow the rules. It's no protection against
one that means harm: a session runs as you, and can read and change whatever
you can.

## The folder

Everything is under `$HOME/.local/state/shirabe/reports/`, or under
`$XDG_STATE_HOME/shirabe/reports/` when that variable holds an absolute path.
Only your account can open the folder and its files. Anything in it that is a
link or belongs to another account is refused.

`note` and `edit` write no text into a folder inside a git repository, so that
none ends up in a commit. That includes a home folder that is itself a repository, as
some people have for their dotfiles. Set `XDG_STATE_HOME` to a folder outside
it then, in your terminals and your sessions alike. Other programs keep their
state there too.

On macOS a folder above it can hand down an access list of its own, which the
file modes don't show; `ls -le` prints it.

## 90 days

An entry is deleted 90 days after its text was first shown to you or your
delegate, with `show` or with `lines`. The next command that you or a session
runs does it, unless that command is refused before it opens the folder.
Listing an entry doesn't start the days. Neither does `lines` when whoever
wrote the line reads it back, or when a session that isn't your delegate reads
it. Editing doesn't start them again. An entry whose text nobody was shown
stays.

The days go by the machine's clock. If it jumps far ahead, the next command
deletes entries that were already shown. If it's behind for a while, the days
of an entry can start too early.

## When it doesn't work

| Exit code | Meaning |
|---|---|
| 0 | Done |
| 1 | Refused by a rule; the message says which. `check` found something |
| 2 | The arguments or the text aren't right. A text can't be empty or over 256 KiB, and `note` takes one line. `check` can't read the file |
| 3 | Another command holds the folder. Try again |
| 5 | A fault in reporting itself, or the `shirabe` program is missing or too old |

A message never repeats a noted text. No step of a run depends on these
commands, so a session that gets an error carries on with its work.
