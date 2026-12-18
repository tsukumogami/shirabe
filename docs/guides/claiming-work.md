# Claiming Work

A session working an issue has to know that nobody else is working it, and
everyone else has to be able to see that it is. shirabe uses the one signal
every GitHub repository already has for that: the issue's assignment. This
guide explains how that works, what changes in a repository that doesn't use
shirabe, and how a roadmap's milestone gets its issue in such a repository.

## The claim is the assignment

An issue assigned to your GitHub login is yours, and a session started under
that login works it. An issue assigned to someone else is theirs: a session
leaves it alone and names the holder, whoever they are and whatever tools they
use. An issue assigned to you and someone else is contested, and a session
stops on it until a person sorts it out. An unassigned, open issue is free,
and taking it means assigning it to yourself.

One login is one holder. Every session you start, and every session those
sessions start, runs under your login, so they all hold the same issues. They
tell each other apart by messaging, not by anything written on GitHub. If two
groups of sessions share your login and can't message each other, the
optional held pull request setting lets each recognize its own work; see
[Held Pull Requests](held-pull-request.md). Most setups never need it.

## A roadmap's milestones

A milestone's issue with no assignee is held by whoever holds the roadmap's
own issue, so a roadmap assigned to you keeps its milestones yours without
assigning each one. That inheritance holds only inside the roadmap's
repository. A milestone's issue in another repository is read the way that
repository reads it: by its own assignment, and nothing else.

## Repositories where you can't assign

Assigning an issue takes triage access or more. In a repository where you
have it, a session that takes a free issue assigns it to you, as you would by
hand.

In a repository where you don't, which is the usual case when you contribute
to someone else's project, get the issue assigned to you first, the way that
project does it: ask in the issue, or follow its contributing guide. Then
start your session. It sees the issue assigned to you and works it as yours,
without trying to assign anything.

If you start a session on a free issue there, it stops before writing
anything and says the issue is free but can't be assigned under your login,
and what to do next. A coordinator lists such an issue as waiting to be
assigned to you and hands it to no session until it is.

## Working in a repository that doesn't use shirabe

A session adds nothing to the repository's process. It doesn't add
comments or markers to its issues, keeps tool names out of the fixed text it
writes into a pull request, and doesn't open or close issues there on a
roadmap's behalf. The one exception is a `publish` you confirm, below;
`bind` writes nothing there. The pull requests it opens follow the repository's own
templates and checks, the same as yours would. When a roadmap closes, a milestone issue outside the
roadmap's repository is left as it is, and `roadmap-issues.sh sync` prints a
`left` line for it, so you can close it there the way that project closes
issues, if at all.

## Giving a milestone its issue in another repository

A milestone's issue starts in the roadmap's repository. When the work happens
in another repository, the issue belongs there, written for that project's
readers. You hold the roadmap, so you move it, with one of two subcommands of
`skills/roadmap/scripts/roadmap-issues.sh`:

- `publish <roadmap> <TAG> --repo <owner/repo> --title-file <file>
  --body-file <file>` creates the issue there with exactly your title and
  body. The text can't name the roadmap's repository or a `.md` file, since
  that project's readers can't follow either.
- `bind <roadmap> <TAG> --issue <owner/repo#n>` names an issue that already
  exists there, such as one the project's maintainers opened. It writes
  nothing in that repository.

Run either without `--confirm` first. It checks that you alone hold the
roadmap, that the milestone isn't taken or done, that the repository exists
and accepts issues, and the text, then prints what it would do and writes
nothing. Run it again with `--confirm` to do it: the original issue gets a
`Tracked in <issue>.` comment and is closed as not planned, and the roadmap
records the new issue. If a step fails, the message names what already ran,
and running the same command again finishes the job. The exception is a
failed comment: the re-run then refuses because the new issue already
exists, and the message says to add the comment by hand or close the new
issue before running it again.

A published issue starts unassigned, so if you can't assign there, get it
assigned to you before a session takes it, as above.
