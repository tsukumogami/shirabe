---
schema: prd/v1
status: In Progress
problem: |
  shirabe users contribute to repositories whose own contributors don't run
  shirabe, such as open-source projects. There, shirabe has to fit the
  repository's existing process: the repository's issue assignment has to be
  the only claim, and nothing a session writes there may name the toolkit or
  ask anything of the people who work there. Today a session tries to assign
  itself even where its account can't assign issues, a roadmap's holder
  leaks into issues in other repositories, the roadmap sync can close or
  reopen an issue in someone else's repository, and a milestone can't be put
  in a work repository at all, either as a new issue or onto one that
  already exists.
goals: |
  In a repository that doesn't use shirabe, a session reads the repository's
  own assignment as the only claim, assigns itself only where its account can
  assign issues and otherwise expects the person running it to have the issue
  assigned already, and leaves nothing that names the toolkit or asks a
  contributor to act. A roadmap's holder can publish one free milestone to a
  work repository, or bind it to an issue that already exists there, with no
  trace of the private roadmap in that repository. shirabe's own
  documentation tells its users how claiming works in such repositories.
absorbed:
  - docs/briefs/BRIEF-convention-page.md
---

# PRD: Work Repository Fit

## Status

In Progress

Absorbed [BRIEF-convention-page](docs/briefs/BRIEF-convention-page.md); carried in Absorbed Brief.

## Absorbed Brief

The brief this document absorbed framed the feature as a public page that
would teach people without the toolkit how to see, take and release work the
way the skills read it. That framing was dropped before any of it was built.
A page like that asks the contributors of a repository that never chose
shirabe to learn a shirabe convention, which is exactly the conflict with
their process that working through plain GitHub objects exists to avoid. If a
contributor has to read something to work beside a shirabe session, the
session has added process.

What survives from the brief is its second half and its boundary. A
roadmap's holder can put one milestone in the repository where its work
lands, with nothing private reaching that repository and the original no
longer reading as free; this document adds the other half, binding a
milestone to an issue that already exists there. The brief kept GitHub Apps,
per-fleet identities, labels and markers out, along with review between
fleets, taking over silent claims, handing milestones to people, changing the
claim rules for everyone, publishing more than one milestone, and syncing text
after publishing. Those lines stand, in Out of Scope below.

## Problem Statement

shirabe keeps two parties off the same unit of work with plain GitHub
objects. Each roadmap has an issue and each of its milestones has an issue
beneath it, a sub-issue in the same repository. Whoever is assigned a unit's
issue holds it, whoever holds a roadmap holds every milestone under it that
carries no claim of its own, and a closed issue is done.

A shirabe user often works in a repository whose other contributors have
never heard of shirabe: an open-source project, a client's repository, a
team that runs its own process. Those contributors shouldn't have to learn
anything to work beside a shirabe session. Issue assignment already exists in
every repository and asks nothing new of anyone, so it has to be the whole
claim there, and the session has to fit around the repository rather than
the other way round. Four things get in the way today.

First, permission. Many repositories let only people with triage access or
higher assign issues. An outside contributor asks a maintainer to assign
them. A shirabe session in such a repository still tries to assign its login,
GitHub quietly drops the write, and the session reports a failed take and
asks for collaborator access the person was never going to get. Getting
assigned there is the person's job, done the repository's way, before they
involve shirabe.

Second, inheritance. A milestone with no claim of its own reads as held by
whoever holds its roadmap. That's right inside the roadmap's repository, but
when a milestone's issue lives in another repository, the roadmap holder's
sessions would read it as theirs and start it with nobody assigned there,
which is invisible to that repository's contributors.

Third, the roadmap sync. It holds each recorded milestone issue to the state
the roadmap gives the milestone, closing and reopening issues to match. Applied
to an issue in someone else's repository, that's a session closing or
reopening their issue because of a document they can't see.

Fourth, there's no way to put a milestone in a work repository. A milestone's
issue is created in the repository that holds its roadmap. When that
repository is private, a contributor who can see only the public repository
where the work lands has nothing to look at and nothing to take. And when the
work repository already has an issue for the work, filed by its own
contributors, nothing ties the milestone to it, so the two are tracked twice
and the milestone's own issue still reads as free.

## Goals

- In any repository, a session reads the repository's own assignment as the
  claim and adds no label, comment convention or step of its own.
- A session assigns itself only where its account can assign issues. Where it
  can't, an issue already assigned to its login is its own, and a free issue
  is left alone with a reason that says the person gets it assigned first.
- A milestone's issue in another repository never inherits its roadmap's
  holder, and the roadmap sync never changes the state of an issue outside the
  roadmap's repository.
- A roadmap's holder can publish one free milestone to a work repository, or
  bind it to an issue that already exists there, and afterwards the
  milestone's original issue no longer reads as free and the work repository
  shows no link to or mention of the private roadmap.
- shirabe's documentation, written for shirabe users, explains how claiming
  works, what to do in a repository where their account can't assign, and how
  publishing and binding work, and points to the existing guide for the
  optional one-login setting.

## User Stories

- As a contributor to an open-source project who has never used shirabe, I
  assign myself an issue the usual way, and a shirabe session working the same
  repository leaves it alone and names me as the holder.
- As a shirabe user contributing to a project where I can't assign issues, I
  ask a maintainer to assign me, then start my session, and it works the issue
  as mine without trying to assign anything.
- As a shirabe user who started a session on an unassigned issue in such a
  project, I want the session to stop before writing anything and tell me to
  get the issue assigned, instead of reporting a failed take and asking for
  access I won't get.
- As a maintainer reading my project's issues and pull requests, I find
  nothing that names a tool I don't use or asks me to do anything my project's
  process doesn't already ask.
- As the holder of a private roadmap, I want to publish one free milestone to
  the public repository where its work lands, so that an outside contributor
  can see and take it without seeing anything private.
- As the holder of a roadmap, I want to bind a milestone to an issue the work
  repository's own contributors already filed, so the work is tracked once,
  in their issue, without my writing anything on it.
- As the holder of a roadmap, I want publishing and binding to refuse a
  milestone someone already holds and tell me who, so that I don't hand out
  work that is taken.

## Requirements

### Fitting the repository's process

**R1.** In every repository, the claim a session reads and writes is the
issue's assignment, under the rules every reader shares: an assignee holds
it, an open closing pull request from a collaborator holds an unassigned
issue, a closed issue is done. This feature adds no label, comment,
marker or step to any repository and relaxes none of those rules.

**R2.** Before a session writes an assignment on an issue, it reads whether
its account can assign issues in that issue's repository. GitHub allows that
at triage permission or higher (triage, write, maintain, admin). The read
travels in the same GitHub request that reads the claim, and its answer is
printed with the claim.

**R3.** Where the account can assign issues, taking is unchanged: a free
issue is assigned to the session's login and read back.

**R4.** Where the account can't assign issues:

- an issue assigned to the session's login alone reads as its own, and the
  session works it with no write;
- an issue that would otherwise be taken by assigning (free, or a milestone
  held only through its roadmap) is not taken. The session writes nothing
  and reports a reason naming the repository and the login, saying that a
  person gets the issue assigned to that login the repository's usual way and
  then re-runs;
- held, contested and done issues read as they do today.

This holds for the /work-on take, the coordinate manager's milestone and
roadmap takes, and the manager's pick, which doesn't offer such an issue as
takeable and names the reason.

**R5.** When the permission can't be read (GitHub returns no permission for
the account), the session treats the account as able to assign, so taking
behaves as it does today and the read-back after the write still catches a
dropped assignment.

**R6.** A milestone's issue inherits its roadmap's holder only when it is in
the same repository as the roadmap's issue, comparing GitHub's canonical
repository names case-insensitively. An issue in another repository reads by
its own assignees and closing pull requests alone. When either repository's
name isn't returned, the issue is treated as being in the same repository.

**R7.** The roadmap sync changes the state of no issue outside the roadmap's
repository: it doesn't close, reopen or change the close reason of one, and
prints that it left the issue alone. The roadmap check still reads such an
issue and reports disagreement, and an issue there closed by a merged pull
request in its own repository reads as awaiting the milestone's verdict.

**R8.** Nothing a session writes into an issue or pull request in a work
repository names shirabe or any of its components, a fleet, a session, a run
or a coordinator, and nothing asks the repository's contributors to read or do
anything. This covers the fixed text of every pull request and comment the
take, work and hand-back paths can write there without the repository having
opted in to toolkit records in its own configuration. Each piece of text that
does today is reworded, and a test holds each to it.

### Publishing and binding a milestone

**R9.** A publish step takes a roadmap document, one milestone in it, a work
repository, and a title and body for the new issue. It publishes that one
milestone and changes no other milestone's issue or record.

**R10.** A bind step takes a roadmap document, one milestone in it, and an
existing issue in a work repository. It binds that one milestone to that
issue and changes no other milestone's issue or record.

**R11.** Publishing and binding are allowed only to the login assigned to the
roadmap's issue, whatever the one-login setting says. When the roadmap's
issue is unassigned, the step refuses and says nobody holds the roadmap; when
any other account is assigned, alone or beside the caller, it refuses and
names the other accounts.

**R12.** Both steps read the milestone's own issue with the same claim reader
the skills use to pick work, with the one-login setting playing no part, and
allow exactly two readings: free, and held only through the caller's own hold
on the roadmap. They refuse done, contested, and every hold that comes from
the milestone's own assignee or its own open closing pull request, the
caller's included, and the refusal names the holder and whether the hold is
an assignment or a pull request, with its number.

**R13.** Both steps refuse, changing nothing on GitHub, when the claim can't be
read, when the milestone's or roadmap's issue doesn't exist, when the work
repository doesn't exist, is archived or has issues turned off, or when the
work repository is the roadmap's own repository. Publishing also refuses when
the caller can't open issues in the work repository and when the work
repository is private under a public roadmap repository.

**R14.** Binding refuses a target that isn't an open issue (a pull request, a
closed issue, or a number GitHub doesn't return), and a target another
milestone of the same roadmap already records. It doesn't read or require any
claim on the target: whoever the work repository's own assignment names holds
it, as R1 says.

**R15.** Publishing refuses a title or body that contains the roadmap
repository's `owner/name`, its name as a whole word, a URL into it, an issue
or pull request reference written as `owner/name#n` that names it, or any
word ending in `.md`. Names match without regard to case; a whole word is
bounded by the start or end of the text or by a character that is not a
letter, digit, `-`, `_` or `.`. The refusal quotes the part it refused.

**R16.** The published issue's title and body are exactly the caller's text.
Publishing adds no labels, no hidden text and nothing of its own to that
issue. Binding writes nothing at all in the work repository: no comment,
label, assignment, edit or link on the target issue.

**R17.** After the published issue exists, or once the bind target is checked,
the step comments once on the milestone's original issue with exactly
`Tracked in <owner>/<name>#<number>.`, naming the work repository's issue,
and then closes the original as not planned. The comment names no tool,
session or run. The original then reads as done to the claim reader under
either setting.

**R18.** The step then changes the roadmap document's record of the
milestone's issue to the work repository's issue, so the roadmap's check
follows that issue and leaves the closed original alone.

**R19.** A published or bound issue doesn't inherit the roadmap's holder (R6).
It reads by its own assignment and pull requests, and is taken and released
there like any issue in that repository.

**R20.** Each step runs its writes in this order: for publish, create the
issue; then for both, comment on the original, close the original, change the
record. Before writing anything it reads, in this order, and takes the first
that applies:

1. The record already names an issue outside the roadmap's repository:
   refuse, naming that issue.
2. The original carries the caller's `Tracked in` comment naming an issue in
   the work repository: finish whichever of the close and the record change
   haven't happened, for that issue, creating nothing.
3. Publishing only: the work repository has an open issue by the caller whose
   title equals the supplied title (compared exactly, after trimming leading
   and trailing whitespace): refuse, naming that issue, because the comment
   step never ran for it and a person decides whether it is the published one.

When a write fails, the step stops and reports which writes ran and which
didn't, naming the work repository's issue.

**R21.** Without a confirming flag, each step prints a preview of what it would
do (the work repository's canonical name and visibility, and for publish the
title and body; for bind the target's number and title) and writes nothing.

### Documentation for shirabe users

**R22.** A guide in shirabe's documentation, written for shirabe users,
explains: that a session's claim is the issue's assignment; that a milestone
inherits its roadmap's holder only in the roadmap's repository; that in a
repository where the user's account can't assign issues, they get the issue
assigned to them before involving shirabe; that a session adds nothing to a
work repository's process; and how and when to publish or bind a milestone.
It links the existing guide to the one-login setting rather than repeating
it, and the README links the new guide.

### Non-functional

**R23.** Publishing writes only one new issue in the work repository, one
comment and one close on the original, and the roadmap document edit. Binding
writes only the comment, the close and the edit. Neither uses a GitHub App,
label or marker as a signal.

## Acceptance Criteria

### Fitting the repository's process

- [ ] An issue assigned to another account in a work repository reads held,
  names that account, and is not taken by the /work-on take or the manager's
  milestone take; the manager's pick lists it as held by that account.
- [ ] Where the claim read reports the account can assign, a free issue is
  assigned and read back as today.
- [ ] Where the claim read reports the account can't assign (read
  permission), a free issue makes the /work-on take, the manager's milestone
  take and the roadmap take stop with no write, and the reason names the
  repository and the login and says to get the issue assigned and re-run.
- [ ] Where the account can't assign, an issue assigned to the login alone is
  taken as its own with no write, by the /work-on take and by the manager's
  milestone take.
- [ ] The manager's pick doesn't offer a free unit whose repository the login
  can't assign in, and gives the reason.
- [ ] When GitHub returns no permission, the take behaves as it does when the
  account can assign.
- [ ] A milestone whose issue is in another repository than its roadmap's
  issue, with no assignee and no closing pull request, reads free to the
  roadmap's holder and to any other login, in the claim read and in the pick;
  a same-repository milestone written in different case still inherits; a
  milestone whose repository name wasn't returned still inherits.
- [ ] The roadmap sync, given a recorded milestone issue outside the
  roadmap's repository whose state disagrees with the milestone, writes
  nothing to it and prints that it left it alone; the check still reports the
  disagreement.
- [ ] The check reads a milestone issue in another repository closed by a
  merged pull request in that repository as awaiting the verdict.
- [ ] Every fixed text the take, work and hand-back paths can write into an
  issue or pull request in a work repository, without the repository opting
  in to toolkit records, contains none of the words shirabe, koto, niwa,
  fleet, session, agent, coordinator, manager or skill, nor the phrase "this
  run", and asks the reader for nothing, and a test fails when one is added.

### Publishing

- [ ] A caller assigned to a private roadmap's issue publishes a free
  milestone to a public repository; the new issue's title and body equal the
  supplied text, it has no labels, and its raw body holds no hidden text.
- [ ] After that publish, the original is closed as not planned with one
  comment, exactly `Tracked in <owner>/<name>#<number>.`, and the claim reader
  reads it as done with the one-login setting off and on.
- [ ] After that publish, the roadmap document's record of that milestone
  names the published issue, no other milestone's record changed, and the
  roadmap check reports no disagreement for it.
- [ ] After that publish, the claim reader reads the published issue as free
  for the roadmap's holder and for any other login.
- [ ] A successful publish makes exactly these GitHub writes, in this order:
  create one issue in the work repository, add one comment to the original,
  close the original as not planned, change the roadmap document.
- [ ] Publishing a milestone assigned to another account, or to the caller,
  refuses, names the account and says the hold is an assignment; one with an
  open closing pull request refuses and names the author and number; a closed
  one refuses as done; a contested one as contested.
- [ ] Publishing from a roadmap whose issue another account holds, is
  unassigned, or is assigned to the caller and another account refuses and
  names the holder or says nobody holds it.
- [ ] Publishing to a repository that doesn't exist, is archived, has issues
  off, is the roadmap's own repository in any case, or is private under a
  public roadmap refuses.
- [ ] Text containing the roadmap repository's `owner/name`, its bare name in
  any case, a URL into it, an `owner/name#n` reference to it, or a word ending
  in `.md` refuses and quotes the part refused; text with the name only inside
  a longer word, or a path not ending in `.md`, is accepted.
- [ ] Without the confirming flag, publishing prints the preview and makes no
  write.
- [ ] Each refusal leaves GitHub unchanged.
- [ ] A re-run for a milestone whose record names the published issue refuses
  and names it; a re-run when an open issue by the caller with the same title
  exists refuses and names it.
- [ ] When closing the original fails after the issue and comment exist, the
  step reports which writes ran and names the issue, and a re-run closes the
  original and changes the record without creating a second issue; the same
  holds when the record change is the step that fails.

### Binding

- [ ] A caller assigned to a private roadmap's issue binds a free milestone to
  an open issue in a public repository; the call log shows no write of any
  kind to the work repository, the original is closed as not planned with the
  one `Tracked in` comment naming the target, and the record names the target.
- [ ] After that bind, the target's claim reads by its own assignment: free
  when unassigned, held by its assignee when assigned.
- [ ] Binding refuses a target that is a pull request, a closed issue, an
  issue that doesn't exist, an issue in the roadmap's own repository, or an
  issue another milestone of the roadmap records, each with no write.
- [ ] Binding refuses the same taken milestones and roadmap holders that
  publishing refuses.
- [ ] Without the confirming flag, binding prints the preview and makes no
  write; a re-run after a failed close or record change finishes them.

### Documentation

- [ ] The guide covers assignment as the claim, same-repository inheritance,
  getting assigned where the account can't assign, that a session adds
  nothing to a work repository's process, and publishing and binding, and it
  links the one-login setting's guide.
- [ ] The README links the guide.

## Out of Scope

- A page, section or pinned issue in any work repository that explains
  claiming, the one-login setting or the toolkit to people who don't run it,
  and any check holding such a page in step with the claim rules.
- Asking to be assigned. Getting assigned where one's account lacks the
  permission is the person's job, done the repository's way.
- GitHub Apps, per-session or per-fleet identities, labels, and hidden markers
  used as a protocol.
- Review between separate fleets, taking over a claim that has gone silent,
  and a manager handing milestones to named people.
- Changing the claim rules beyond where inheritance stops and when a session
  writes an assignment.
- How the one-login setting behaves in a repository where the account can't
  push branches. Its existing guide covers the setting.
- Publishing or binding a whole roadmap, more than one milestone at a time, or
  a roadmap itself; syncing text between a work repository's issue and its
  original.
- Un-publishing and un-binding. Moving a milestone back is done by hand.
- Release, deployment, merge ordering, and freezes.

## Decisions and Trade-offs

**Assignment is the only claim in a repository that doesn't use the
toolkit.** Every repository already has it, and it asks nothing new of
anyone. A page teaching a convention was the alternative this document's
first version carried, and it was dropped because it would put a shirabe
document in front of people who never chose shirabe. A page reduced to
"assign yourself" tells contributors what their repository already does.

**A session doesn't try to assign where it can't.** The other option was to
keep writing the assignment and report the dropped write, as today. That
fails after the fact, asks for access the person won't get, and makes the
session look like it tried to take something. Reading the permission in the
same request costs nothing, and the reason it gives is the one the person
needs: get assigned the usual way, then re-run.

**An unreadable permission counts as able to assign.** Refusing would stop
work in every repository whose permission read fails for unrelated reasons.
The read-back after the write still catches a dropped assignment, so the
fallback is today's behaviour, not a silent claim.

**The accountable person is whoever holds the roadmap's issue.** Nothing
records a roadmap's owner today, and adding a field for it would be a new
marker. Holding the roadmap's issue already holds its unclaimed milestones, so
publishing or binding one of them is that holder's call.

**The original is closed as not planned with a fixed comment, and the record
moves.** This is how the private original is marked. Assigning the original
to the caller reads as the caller's own claim; a sub-issue link between the
two puts a private parent on a public issue or pulls the original out from
under its roadmap; a label is a marker. Closing reads as done to every reader
under both settings, and the comment tells a person with access where the
work went. The same comment text serves both steps, so a re-run finds an
earlier run's progress the same way for either. The comment lives in the
roadmap's repository; GitHub shows the cross-reference on the work
repository's issue only to people who can already see the roadmap's
repository.

**The sync leaves issues outside the roadmap's repository alone.** Holding
someone else's issue open or closing it because a private document changed is
a session changing a repository's process. Those issues close the way their
repository closes them, usually by a merged pull request, and the check
reports any disagreement for the holder to read.

**Binding writes nothing on the target.** The target belongs to the work
repository's contributors. Any comment or link there would name the private
roadmap or ask them to notice something, so the whole bind is recorded on the
private side.

**The caller writes a published issue's text.** The milestone's own text and
the roadmap document are written for readers who can see the roadmap, so
neither is copied. The text check catches references a reader could follow;
the preview is the control for the rest.

## Known Limitations

- The text check on published issues catches references, not descriptions. A
  caller who describes a private document in their own words isn't stopped.
- A work repository's issue closes when the pull request that does its work
  merges, before the roadmap records the milestone done; until then the
  roadmap's check reports it as awaiting the verdict.
- A milestone recorded against an issue in another repository before this
  change, and taken only through its roadmap, stops inheriting and reads free
  until someone is assigned to it there.
- With the one-login setting on, a session also holds an issue by a draft pull
  request in the issue's repository. That's visible to the repository's
  contributors as an ordinary draft pull request; its text follows R8.
