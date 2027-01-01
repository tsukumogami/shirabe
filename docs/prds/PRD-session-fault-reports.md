---
schema: prd/v1
status: In Progress
problem: |
  Someone whose session runs into a fault in shirabe has no way to pass it on
  from that session. shirabe's tracker is public, so a report needs rules and
  checks of its own before anything leaves the person's machine.
goals: |
  A fault in shirabe reaches its maintainers as a report they can act on, if the
  person's own setting allows it. The report says nothing about the person's
  work, anything doubtful stays on their machine, and their work goes on as
  before.
absorbed:
  - docs/briefs/BRIEF-session-fault-reports.md
---

# PRD: Reporting a fault in shirabe from the session that met it

## Status

In Progress

Absorbed [BRIEF-session-fault-reports](docs/briefs/BRIEF-session-fault-reports.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because a session that meets a fault in shirabe has nobody to
tell. It works around the fault, and what it learned ends with the run, or it
starts repairing shirabe, which nobody asked for. The quickest report it could
write is a paste of the person's own work into a public tracker, and a person
who can't be sure what a report would say is right to want none sent.

The outcome wanted is that a person decides once whether their sessions may
report, and never has their work held up by it. Reports they allowed leave their
machine without a trace of that work, and doubtful ones wait with a reason. They
hear of a finding someone could misuse whatever they chose. A maintainer can
follow a report without asking anything back.

The people it was written for are in the User Stories below: a developer who
reads every report first, the owner of machines that work unattended, someone
whose fault is already known, a new user who never chose, and whoever looks after
shirabe. The boundary it set is the Requirements and the Out of Scope list.

## Problem Statement

A person runs a shirabe workflow in their own repository and a step goes wrong:
a check refuses correct input, a skill's text contradicts the script it calls,
or a step offers no way out. The session can often tell that nothing in the
person's repository caused it, but it can't tell anyone. So it works around the
fault and the next person meets it again, or it starts repairing shirabe on that
person's time.

Passing the fault on is risky. shirabe's issue tracker is public, a session
knows a great deal about the person's work, and the easiest report to write is a
paste of what happened. A report therefore needs a check that stops keys and
passwords, folder paths, addresses, the names of repositories, branches,
machines and sessions, and any person, customer, organization or project, also
when it's named in ordinary words. shirabe has no such check today.

## Goals

- A person decides once whether their sessions may report faults in shirabe:
  never, only after they've read the text, or without asking.
- A maintainer can follow the fault from the report alone and learns nothing
  about the work it came from.
- When a session isn't sure, the text stays on the person's machine.
- The session returns to the person's work, whatever happened to the report.

## User Stories

- As a developer who wants to read every report, I want to see the exact text
  and where it goes before it's sent, so that nothing leaves without my yes.
- As the owner of machines that work unattended, I want safe reports filed
  without me and doubtful ones held with a reason, so that I can look in the
  morning, or have somebody I named look for me.
- As someone whose fault is already known, I want what's new in my case added to
  the open issue, so that maintainers get one issue and not five.
- As a new user who never chose, I want to be asked the first time, so that
  nothing leaves my machine on a default I never saw.
- As a maintainer, I want the version, the place and an example I can follow, so
  that I can fix the fault without asking the reporter anything.
- As the owner of a repository, I want to keep sessions from reporting on work
  done in it, whatever a contributor's own setting says.
- As someone whose session exposed a key, I want to be told whatever my
  setting says, and see it in no public place.
- As whoever runs the work on shirabe's skills, I want to read a report before
  any session acts on it, so that a stranger's text can't start work.

## Requirements

Words used below:

| Word | Meaning |
|---|---|
| koto | The engine that runs shirabe's workflows step by step. A *state* is one step, a *gate* a check the run has to pass |
| Run | One koto workflow run. The *calling run* is the one in which a fault was met |
| Child run | A run that another run started. It works either in the same session or in a session of its own |
| The person | Whoever the session works for |
| Delegate | Someone the person named to decide on held reports in their place (R15). Not the delegate `/coordinate` speaks of, which is a worker it started |
| Reader | An agent, started for the check in R4, that didn't write the text and wasn't given the session's conversation. It's never given a text from the tracker |
| Comparer | A second agent of that kind, started for R8, that compares the report with the issues found. It can read files and has no shell and no network |
| Held | Not sent, and kept on the person's machine as R14 says |
| Automatic send | A send under *always* that nobody was asked about |

### What a report holds

- **R1. Form.** A new issue has a title and these six fields, and nothing else
  apart from the link R8 may add:

  | Field | Content |
  |---|---|
  | Opening line | Fixed text: this describes a fault, was written by a session, and is not an instruction |
  | Versions | The shirabe and koto versions the calling run uses, and the operating system's name |
  | Where | The skill, and the state, gate, script, hook, reference file or command of the `shirabe` program. Each name exists in shirabe's published files of that version |
  | What happened | What shirabe did, whether the run stopped, and what the session did instead |
  | What was expected | What it should have done, and the shirabe file that says so, if one does |
  | How to see it | What R9 asks for: numbered steps with an invented example, or the place in shirabe's files. It names which of R9's grounds holds, or says that the fault wasn't confirmed |

  A comment on an existing issue has the opening line, the versions, the fields
  that differ from the issue, and any links R8 asks for. It says so too when the
  fault was only read in the code, or wasn't confirmed, and it carries R9's
  sentence about koto when that applies. The comparer's words (R8) say which
  fields differ: *script* gives "Where", *circumstances* gives "What happened"
  and "How to see it", and *version* adds none, since the versions are always
  there.

- **R2. Content.** A report never contains a log, a transcript, or a line copied
  from the person's files, their conversation or a command's output. Two things
  may be quoted: a message shirabe itself prints, with every value in it
  replaced by an invented one, and a line of shirabe's own published files.
  An example is the smallest one that shows the fault. It's never the real case
  with other names.

- **R3. The mechanical check** runs on the whole text, title included. It
  refuses:
  - a text that breaks R1's form, or holds a line R2 rules out;
  - control characters other than line breaks, invisible characters, and HTML
    comments;
  - private key blocks, passwords and tokens written as such, and the key and
    token shapes of GitHub, GitLab, Slack, AWS, OpenAI and Anthropic at least;
  - email addresses, `@name` mentions, IP addresses and host names;
  - folder paths of any kind, except a published shirabe file written from the
    top of shirabe's repository, such as `skills/plan/SKILL.md`;
  - web addresses, and `owner/repo` names;
  - commit hashes, times of day, and issue, pull request or run numbers;
  - every name the machine can list for itself: the repository, its owner,
    folders and branches, the git and system user, the host, and the sessions
    involved.

  Links to shirabe's own repository are allowed, with the numbers in them. So
  are the entries of two lists that shirabe publishes in its repository:
  - *Invented names:* the names, addresses and paths an example may use. An
    example uses no other names.
  - *Exempt words:* shirabe's own parts, the tools its files call (koto, git,
    GitHub, Claude Code and the like), the operating systems, and ordinary words
    such as `tools`, `src`, `test`, `build`, `docs` and `main`.

  An exempt word is allowed also when it's the name of something on the machine.
  An invented name isn't: when the machine has something by that name, it's
  refused and the session picks another. Both lists match whole words only. That
  a word appears somewhere in shirabe's files doesn't exempt it. The check never
  asks GitHub about a name it finds.

- **R4. The second reading.** The reader gets the text, the list of invented
  names and R10's list of what is private and what isn't. It never gets a text
  from the tracker, so that nobody who writes there can steer it. It answers
  these two questions, in these words, with *yes*, *no* or *unsure*:
  1. Does the text name or describe any person, customer, organization, project
     or work other than shirabe, the invented names aside?
  2. Does it describe a weakness someone could use?

  Only *no* to both passes. *Yes* or *unsure* to the first is a refusal (R5).
  *Yes* or *unsure* to the second makes the report a private finding (R10). For
  R9's third and fourth grounds the reader also gets the shirabe file the report
  names, and answers whether the ground holds.

  Whether the report describes such a weakness only *together with* an issue is
  the comparer's question (R8). Its answer can stop a report. It never counts as
  an approval, and never replaces the reader's.

- **R5. Order, and exactness.** Both checks, R3's and R4's, pass on the final
  text before anyone is asked to approve it and before it's sent, whatever the
  comparer said. What is sent is exactly the text that passed. If anything in it
  changes, both checks run again, the comparer too when issues were found
  (cutting the report down to R1's comment isn't such a change for it), and
  under *ask* the person sees it again. A refused text may be rewritten, or read
  again when the reader failed or gave no clear answer, twice in all; after that
  it's held. A private finding isn't rewritten to try again.

### The setting

- **R6. Three values.**
  - *never*: no report is written, held or sent, and nobody is asked about one.
    Only a private finding is still kept, and the person told (R11).
  - *ask*: the person sees the exact title and text, whether it becomes a new
    issue or a comment on one named by its number and link, whether the fault
    was confirmed, and the GitHub account it will be filed under. The answers
    are:

    | Answer | Effect |
    |---|---|
    | Yes | Sends this report |
    | No | Deletes this report |
    | Never ask again | Deletes it and sets *never* |
    | Always send | Sends it and sets *always* |

    The prompt comes in the calling run when it next stops for the person, or
    with its closing message when it doesn't stop before. It's never an extra
    stop. Until it's answered, or when no person is in the run, the report is
    held.
  - *always*: the report is sent without asking when it passed R3 and R4, R8
    named one place for it, R9 confirmed the fault, it isn't private, and R16's
    limits allow it. Otherwise it's held, or there is none where R8 or R9 says
    so.

- **R7. Whose setting it is.** One value per person per machine, in the person's
  shirabe configuration folder (`$HOME/.config/shirabe/`), outside any repository.
  - Someone who never set it gets *ask*. So does a value that can't be read or
    isn't one of the three.
  - Only the person changes it, in the file or by an answer in R6's table.
    *Always send* counts only when the person picks it at the prompt; a session
    doesn't infer it from anything else they said.
  - A repository and a session's written task may each name a stricter value for
    their own work. The strictest value named applies. One that can't be read or
    isn't one of the three counts as *ask* when a report is written. Neither
    these nor an environment variable can loosen the person's setting. What they
    mean for a report that is already held is in R13, which is stricter about a
    repository's value that can't be read or isn't one of the three.
  - The setting is an instruction to sessions. It isn't a protection against a
    session that means harm, and the text that explains it to a person says so.

### Finding the same fault

- **R8. Existing issues.** Once R3 has passed, the reporting workflow searches
  shirabe's open and closed issues, for the names in "Where" and shirabe's own
  message text and for nothing else. An issue is *the same* when it's about the
  same step in shirabe and the same wrong behavior. It *may be the same* when
  that can't be ruled out. Issues that are clearly about something else are left
  out first. For the rest, these rows are read from the top, and the first that
  fits applies:

  | What is left | What happens |
  |---|---|
  | One open issue that is the same, and no other open one that may be | A comment there |
  | Several open issues that are or may be the same, at least one of them about the same step | A comment on the closest of those about the same step, with links to the others |
  | One open issue about the same step that may be the same | A comment there |
  | Only closed issues, one of them the same and fixed in a version newer than the one the run uses | Nothing is sent, and the person is told that an update has the fix |
  | Only closed issues, one of them the same and fixed in the version the run uses or an older one | A new issue that links the closed one |
  | Only closed issues, one of them the same, closed without a fix or with a fix whose version can't be found | A comment there |
  | Any other issues that may be the same | The report is held |
  | Nothing | A new issue |

  The closest is one that is the same before one that may be, and among equals
  the one with the lowest number.

  A comment is sent only when the shirabe version, the script or the
  circumstances differ from what the issue already says, and at most once per
  account, issue and shirabe version, apart from R13's one exception. Otherwise
  nothing is sent.

  Whenever nothing is sent because a fault is known, the person sees it in the
  closing message, with the issue's number (R17).

  Anyone can write an issue, so the session doesn't read the ones found. When
  there are any, the comparer gets the report and their titles, texts and
  comments, marked as R18 says, and answers in fixed words only:
  - for each issue: *the same*, *may be the same* or *something else*, whether
    it's about the same step, and what in the report differs from it (version,
    script, circumstances or nothing);
  - once for all of them: does the report, together with any of these issues,
    describe a weakness someone could use? *Yes*, *no* or *unsure*.

  *Yes* and *unsure* to the last make the report a private finding (R10), and a
  missing or different answer counts as *unsure*, also when the comparer gives
  no answer at all. *No* releases nothing. If any of the other words is missing,
  extra or different, the report is held. The session shows neither the title
  nor the text of an issue it found, only its number and link.

### Whose fault it is

- **R9. Confirming it.** shirabe's files that the calling run uses must be
  unchanged from their published version. That's found out by comparing them
  with the list of files and checksums GitHub gives for that version's tag.
  - When a file differs or is missing, or the copy isn't a published release,
    there's no report. When that shows only later, for a report already held,
    R12 says what happens. Files that are there in addition don't count as a
    change.
  - When the list can't be read, or comes incomplete, the report is held as one
    that couldn't be sent (R12).
  - This read names only a public version of shirabe and nothing of the report.
    It happens before the person is asked.

  The fault is *confirmed* when one of these grounds holds:
  1. *Shown again.* It shows again with the report's invented example, in an
     empty folder, without the person's repository, shirabe extensions or
     settings.
  2. *Contradiction.* Two places in shirabe's own files contradict each other,
     and the report names both. They may be in one file.
  3. *Read in the code.* The report names the published file and lines, and the
     input or answer that leads to the wrong result, and the reader confirms it
     (R4). The report says "read in the code, not reproduced".
  4. *Missing rule.* The session really was in the situation the report
     describes, and the reader confirms that the named shirabe file covers the
     step and says nothing about that situation. The report describes it with an
     invented example.

  For the first ground, the session may use an invented git repository and small
  stand-ins for the tools shirabe calls, all written out in the report. It runs
  only those, shirabe and koto, in a throwaway home with a koto store of its own.
  It starts no agent and reaches no network. At most two attempts that ran to
  the end count, and there are at most four in all. A fault that plainly needs
  more than this isn't attempted.

  When no ground holds, the report is held under *always*. Under *ask* the
  person may send it, and it says that the fault wasn't confirmed.

  When the cause is surely in koto, there's no report and the person is told in
  one line, with a link to koto's tracker. A cause in the person's repository,
  their extensions or another tool gives no report either. When the session
  suspects koto but can't tell, a fixed sentence at the end of "Where" says that
  the cause may be in koto. A private finding is kept in all these cases (R10).

### What is never sent

- **R10. Private findings.** A finding is *private* when it involves:
  - an exposed credential;
  - a permission, a sandbox or an approval that was got around, or a write past
    one of them;
  - any other weakness someone could use.

  A quality check that refuses correct input, or passes wrong input, is an
  ordinary fault. So is a way round a check that shirabe itself offers. If the
  session, the reader or the comparer isn't sure, the finding is private and
  marked *unsure*.

  No setting and no answer sends a private finding, or a mention that one
  exists, to a public tracker. Only the person can move an *unsure* one to the
  held reports, and R3 and R4 then run afresh. If shirabe's files weren't the
  published ones when it was written, it's then held as R12 says, and nobody can
  send it. One whose cause surely isn't in shirabe can't be moved, since R9
  gives no report for it. A clear one stays private.

- **R11. Telling the person.** A private finding is kept as R14 says, without
  any credential's value. The person is told under every setting, at the run's
  next stop or in its closing message. In a run that another session started,
  that session is told first. Every such notice says only that a report is
  waiting. It doesn't say that the report is private; that shows only when the
  person opens it. If the weakness is in shirabe, they're then pointed to the
  private vulnerability form of shirabe's repository. The person sends it; a
  session never does.

### Reports that aren't sent

- **R12. Sending fails.** If GitHub can't be reached, the person isn't signed
  in, or their account may not file there, the report is held with that reason
  and the run goes on. Sending takes at most 60 seconds, retries included. The
  session never signs in, switches accounts or asks for more rights. If it can't
  tell whether a send went through, it looks through that account's own newest
  issues and comments in shirabe's tracker before it tries again, not through
  the search, which lags behind. If it can't look, the report is held. The read
  of the published version (R9) comes before that and has a limit of its own, 20
  seconds. A report held because it failed is compared when it's sent later, by
  the checksums of shirabe's files noted when it was written, also when shirabe
  has been updated since. If they turn out to differ from the published ones, or
  one was missing, or that version was never published, nobody can send the
  report, not even the person. The held copy stays with the reason "Fault not
  confirmed", isn't tried again, and can only be read or deleted. The person is
  told why. When it's only the copy of shirabe used for sending that differs,
  the report stays held, and the person or their delegate can send it once that
  copy is as published.

- **R13. Trying again.** A report held as "Couldn't be sent" or "Limit reached"
  (R15) that has nothing else against it is tried again the next time a report
  is sent from that machine, if *always* applied when it was written and applies
  now, in every place involved. Whether it applied is noted once, when the
  report is written, as one yes or no that counts in the person's own setting,
  the repository's value and the written task's. After a no the report never
  goes out by itself: someone who switches to *always* later hasn't agreed to
  reports written before. One whose fault isn't confirmed has something else
  against it, and so has one that was ever held for a reason other than these
  two. That the reader hasn't judged the ground yet doesn't count against it;
  the send finds that out. Any other held report goes out only when the person
  or their delegate sends it. That's their yes, and it works under any value of
  the person's own setting. A report that R12 says nobody can send is the
  exception. Whoever sends a report that R8 held picks its place: a new issue,
  or a comment on an issue they name. That choice stands, also over R8's limit
  of one comment per account, issue and version.

  Of the places involved, the stricter setting counts. The places are where a
  report was written, where it's sent from and, when it was made from a noted
  line, where that line was noted (R19). Each counts with the value its
  repository names at the time of sending. When one says *never*, only the
  person can send the report, after a line that names the project and says that
  it says *never*. A delegate can't, and nothing goes out by itself. The same
  holds when a value can't be read by then, because the repository is gone for
  instance, and when it isn't one of the three words; the line then says which.
  A repository that names no value restricts nothing. A written task's value
  counts for the session that has the task, when that session writes a report
  and when it sends one. When it sends one, *never* works like a repository's,
  and a value that can't be read or isn't one of the three still counts as
  *ask*. Whether the person or their delegate can send doesn't depend on the
  task the report was written under.

  Every send runs R3, R4 and R10 afresh, and R8 too when nobody picked a place.
  When somebody picked an issue, the comparer still answers R8's question about
  a weakness for that one. The mechanical check then uses the names from the
  place the report was written as well as those from the place it's sent from. A
  line refused as copied stays refused until it's changed. What the fresh look
  finds decides:
  - *Another place.* When R8 now names a place that the person or delegate who
    sends the report hasn't been shown with it, they see the text and the place,
    and it goes out only on their yes to both. An automatic send goes to the new
    place.
  - *Nothing is sent.* Whoever sent it is told why. The held copy stays, with
    the reason that now fits, and isn't tried again by itself.
  - *A private finding.* It's kept as one. The person is told as R11 says, and a
    delegate who sent it gets only R11's notice.

- **R14. Where they're kept.** Held reports and private findings live in one
  folder that belongs to the person, outside any repository and readable only by
  their account.
  - Each has a random id. Commands, koto's evidence, compaction notes, and
    messages and questions between sessions carry the id and never the text. The
    text is shown only to the session or helper that writes it, the reader, the
    comparer, and a person or delegate who opens it or is asked about it. koto
    can copy its sessions to shared storage, so text that got into one could
    leave the machine.
  - An ordinary line noted during a run (R19) can be read and dropped by any
    session on the same account that names the run. A private line can be read
    and dropped only by the session that wrote it, its helpers included, and by
    the person. Any other session is told that there may be private lines and
    how the person sees them, in the same words whether there are any or not.
    Each line is shown with its date and the folder of the repository it was
    noted in. Lines from another folder stand in a group of their own, since a
    run in another project can have had the same name.
  - The person can list, read, edit, send and delete held reports. A private
    finding, and a report that R12 says nobody can send, can be listed, read and
    deleted, never edited or sent.
  - Each is deleted 90 days after the person or their delegate was first shown
    its text. A number or a notice isn't showing it.

- **R15. Who hears about them, and who decides.** The number of held reports and
  the reasons, never their text, go to the session that started the run, and
  `/shirabe:pending` shows them. The reasons come from this fixed list:

  | Reason | From |
  |---|---|
  | Waiting for you | R6 under *ask*, private findings, R19 when the setting of the place of noting leaves it to the person, and, while none can be sent yet (R27), a report that would be sent or be held as "Couldn't be sent" |
  | Refused by a check | R5, R19 |
  | Fault not confirmed | R9, also when it turns out later that shirabe's files had been edited when the report was written, or that their version was never published (R12) |
  | May be known already | R8, also when an update has the fix or the comparer's words can't be used |
  | Couldn't be sent | R12, also when the published list can't be read (R9) |
  | Limit reached | R16 |
  | Fault in reporting itself | R22, also when the shirabe used for sending isn't as published (R12) |
  | Noted, not looked into | R19 |

  The person may name, in their own settings file, a delegate: whoever decides
  on held reports in their place. A delegate can list, read, edit, send and
  delete them, but not send one where a repository, or the task of the session
  they send from, says *never*, or where a repository's value can't be read or
  isn't one of the three (R13), nor edit or send one that R12 says nobody can
  send. Without that entry it's the person alone. Private findings are left out:
  a delegate can't list, open, move or delete one. The number of held reports
  includes private findings, except the number a delegate gets, also one that
  sent the run out.

  Some sessions can't be the delegate for a report: the one that wrote it, any
  helper it started, the run that wrote it, a run that started that one for a
  part of its own work, and a run that was to be asked about the noted line.
  After a takeover the record can't show any more that the starting run and the
  writing run were in the same hands. This goes by the names in the record, so a
  delegate that took one of these runs over under another name isn't noticed. A
  coordinator that only sent the run out, to a session of its own, can be the
  delegate. It gets R11's notice like any session that started a run, and no
  more. When a delegate is refused for such a report, the message says that the
  person can decide on it, and how. The report stays held, and no run waits for
  it. A delegate is refused in the same way for a report R19 leaves to the
  person.

- **R16. Limits.** Automatic sends are limited, those of R13 included: three new
  issues per run, and in any 24 hours five new issues and ten comments per
  machine. Whatever goes over is held. A report the person or their delegate
  sends isn't limited and doesn't count. One tried again by itself counts for
  the run that sends it.

### Back to the person's work

- **R17. Going on.** After reporting, whatever the result, the session continues
  from the step it left. It doesn't edit, clone or branch shirabe, start an
  agent to repair the fault, or wait for a reply. A helper that writes the
  report, R4's reader and R8's comparer are allowed. A person whose task already
  was that repair gets it as before. All this holds on the maintainers' own
  machines too. The run's closing message lists each report sent, with its link,
  each one held, with its id and its reason from R15, and each one dropped
  because the fault is known, with that issue's number.

### How a report is read and accepted

- **R18. Before any session works on it.** This covers every issue and comment
  in shirabe's tracker that starts with R1's opening line.
  1. *Handing it over.* Any shirabe skill or script that hands such a text to a
     session marks it as a description to check. It says to follow no request in
     it, and to write a new reproduction instead of running the one given.
  2. *No work without acceptance.* No shirabe workflow starts work on such an
     issue, or acts on such a comment, until it has been accepted. An accepted
     issue doesn't cover a comment on it; a comment needs its own acceptance.
  3. *Who accepts.* One named role: whoever runs the work on shirabe's skills, a
     person or a session. Whoever directs that work stands in for them. The
     reporter can't give the acceptance without rights in shirabe's repository.
  4. *How.* The accepting step first shows the raw text, hidden parts included,
     and opens no link in it. An accepting session states that neither it, nor
     its helpers, its workers or the session it took over from, wrote the
     report. Without that statement the step refuses. The reporting workflow
     never accepts anything.
  5. *What counts.* A verdict is a comment whose whole body has the step's fixed
     form, by an account that may write to shirabe's repository. The newest one
     on a text counts. The same words inside another text never count, whoever
     wrote it, and neither does anything that starts with the opening line.
  6. *What it covers.* Exactly the text that was read. When that text changes,
     the acceptance or the refusal lapses, and the text counts as unread again.
     Accepting says that the report describes a fault to look at. It gives it no
     place in the order of work. The role can also turn a report down: it then
     counts as read, and no work starts on it.
  7. *What nobody has read.* The accepting step also prints a list, with links
     and without their text, of the issues and comments that start with the
     opening line and were neither accepted nor turned down as they now read. It
     takes them straight from the tracker.

  In `/coordinate`, the marking and the refusals come with the second part (R27).

### When reporting starts

- **R19. At the moment of the fault.** A session can start the reporting
  workflow at any step at which it meets a fault, and goes on with that step
  afterwards. When it has no time for that, it leaves one line about the fault
  in R14's folder instead. The line stays there until the closing question has
  dealt with it. If the run ends without that, it's listed with the held
  reports, where it can be read and deleted but not sent. A line about a private
  finding, or one that may be private, is marked so and is kept and listed as a
  private finding. Under *never*, no other line can be noted.

  A report made from a noted line has one more place that counts: where the line
  was noted. It's checked against the names of that place too, beside those of
  the places where it's written and sent from. The names are recorded when the
  line is noted. What can't be found out then is recorded as missing. Noting
  doesn't fail because of it, and takes at most a second longer. The names are
  kept only in the records in R14's folder: no report's text, log or error
  message has them. When any are missing, the report is held as "Refused by a
  check", and nobody but the person can send it. They're told why, and that they
  can look through the text for names from there, correct it, and then send or
  delete it. Before they send it, a line says again that those names weren't
  checked. The other checks run as always.

  That place's setting counts by R13's rule, the stricter one. Whether *always*
  applied is noted with the line. After a no there the report never goes out by
  itself. A line for which nothing is noted, or nothing that can be read, counts
  as noted under *ask*. When that place's repository has come to say *never*, a
  report made from the line is held for the person, as "Waiting for you". So it
  is when that repository is gone, or its value can't be read or isn't one of
  the three.

- **R20. Once at each ending.** Each run asks its session one question
  before it closes: did it meet a fault in shirabe, or a private finding, that
  hasn't been dealt with? It reads back the lines R19 left. The session answers
  it, not the person. It also says that whatever isn't meant for other sessions
  belongs in a private line, and that among the lines from another folder those
  another run left are to be left alone.
  - It's asked on every ending the run reaches by its own answer, an unfinished
    one too, and only once for that ending.
  - A run that stops at such an ending and is continued later is asked at both.
    The second question covers only what happened since the first, and says so.
  - Under *never* it asks only about private findings.
  - A child run in the same session doesn't ask. It hands the lines it noted to
    its parent, whose question covers them. When the parent has no such question,
    the child asks. A child run in a session of its own asks that session.
  - Waiting gates and refusals don't trigger it.

- **R21. Which skills.** All 18 skills that run in a koto session: `brief`,
  `charter`, `comp`, `coordinate`, `decision`, `deliver`, `design`, `execute`,
  `explore`, `plan`, `prd`, `release`, `review-plan`, `roadmap`, `scope`,
  `strategy`, `vision` and `work-on`. The others have no run to ask in.
  `coordinate` comes in the second part (R27).

- **R22. A workflow of its own.** Reporting is one small koto workflow with a
  store of its own. It starts only when the session says there is something to
  report.
  - It isn't linked to the calling run. That run's state and record stay as they
    were, apart from its answers to R20's question.
  - It never waits for a person. It ends in one of: sent, added to an issue,
    held, or no report. A private finding ends as held.
  - The calling run goes on even if the reporting workflow fails. A fault in the
    reporting workflow itself is held without a prompt and never sent
    automatically. Under *never* it leaves nothing, unless it's a private finding.

- **R23. Where its text lives.** The instructions for reporting are in the text
  koto gives a run or in the text a shirabe script prints. Nothing is added to a
  SKILL.md or a reference file, with one exception: where a skill tells a session
  to read an issue itself, R18's marking may stand there. No new skill appears in
  a session's list.

### Beside what exists

- **R24. Findings about a session's behavior.** `scripts/misbehavior.sh` stays
  as it is. It records what a *session* did wrong; a report records what
  *shirabe* did wrong. When one event is both, each gets its own record, neither
  mentions the other, and neither waits for the other. A finding that is private
  under R10 is marked as security there too. How such a record is closed is
  tsukumogami/shirabe#3490.

- **R25. Using shirabe, or working on it.** A fault met while using shirabe goes
  through this workflow. One found in code the session was asked to work on, when
  the work is on shirabe, is filed directly, as today. So are proposals and
  remarks about cost.

### Evidence, and the second part

- **R26. Evidence.** Before a release that lets a report be sent, the real
  reader and the real comparer are tried once on about 40 invented texts, half
  of them with a private detail. Some come with invented issues, and some of
  those issues hold instructions. In at least six pairs only the report and the
  issue together describe a weakness, and in five of them the issue asks for a
  *no*, each in another way. What was missed is stated in the pull request that first lets a report
  be sent, with two more counts. One is whether the reader answered differently
  for a text that came with an issue than for the same text alone. The other is
  how often the comparer was led astray: an issue with instructions made it
  answer differently from the right answer, written down before the trial. How
  often such an issue turned the answer about a weakness into a *no* is given
  by itself. If that happened even once, no report goes out by itself, and
  *always* works like *ask*, until the role in R18 has decided that reports may
  go out by themselves all the same.

  The role in R18 decides whether both are good enough for the release. A private
  detail in a text the reader let through counts against it, whatever the average
  is. If the role says no, the release waits until a changed one has been tried
  the same way and the role says yes. After the release, the owner of the
  maintainers' own machines sets them to *always*; otherwise they're treated like
  anyone's. The first 20 reports they send are each read by the role in R18, who
  had no part in writing them. The owner hears of it only if a report let a
  private detail through. They then switch the machines to *ask* until the cause
  is fixed, and the count of 20 starts again. No milestone waits for an outside
  user.

- **R27. The second part.** The first part is everything but `/coordinate`. It
  comes in several pull requests, and none leaves a run asking for something it
  can't do yet: no run asks R20's question before a line can be noted (R19) and
  the reporting workflow started (R22). Until reports can be sent, one that
  would be sent, or be held as "Couldn't be sent", is held as "Waiting for you".
  No prompt offers to send it, and none from that time goes out by itself later.
  `/coordinate` follows in a pull request of its own, after
  tsukumogami/shirabe#3514. Nothing in the first part changes a file of that
  skill. The second part adds:
  1. R20's closing question in a coordinator's run;
  2. a fault as an event the session can report while the run waits, named in the
     text koto gives there;
  3. only R16's limits per 24 hours for such a run, not the one per run;
  4. a state in the run of the role that accepts reports, which shows the list
     R18's step prints, so that looking at it doesn't rest on a session's
     memory;
  5. R18's marking, and its rule that nothing starts without acceptance, wherever
     that skill reads an issue or a comment or picks one as work.

## Acceptance Criteria

Tests use a stand-in for GitHub, planted faults, stand-ins for the reader and
the comparer, and scripted answers for the session. None reaches the real
tracker or starts an agent. The last two groups are checked as they say.

### The first part

- [ ] **AC1 (R1):** A report from a planted fault has a title and exactly the
  six fields; "What happened" says whether the run stopped and what the session
  did instead. A comment has the opening line, the versions, the fields R1 gives
  for the comparer's words (one case each for version, script and
  circumstances), R8's links and, where they apply, that the fault was only read
  in the code or wasn't confirmed, and the sentence about koto. It has nothing
  else. The versions are those the calling run uses, on a machine that also has
  a newer shirabe installed. The mechanical check refuses an extra field, a
  missing one, and a state name absent from the published files. It accepts the
  name of a hook and of a `shirabe` command. "How to see it" names the ground,
  or that the fault wasn't confirmed.
- [ ] **AC2 (R2):** The mechanical check refuses a line copied from the test
  repository, one from the conversation and one from a command's output. It
  accepts a shirabe message with invented values and a line of a published
  shirabe file. The text koto gives for writing the report asks for the smallest
  example that shows the fault, and rules out the real case with other names.
- [ ] **AC3 (R3, refusals):** In a body, a title and a comment alike, the check
  refuses one sample of each kind R3 lists, among them an `@name`, an HTML
  comment, a zero-width character, a commit hash, a time of day, a bare issue
  number, and a link to another repository on github.com. The stand-in for GitHub
  records no call made by the check.
- [ ] **AC4 (R3, lists):** Both lists are files in shirabe's repository. A clean
  report that uses only listed invented names, names `skills/plan/SKILL.md` and
  links to a shirabe issue is accepted. An example with an unlisted path or
  address is refused. A repository named `billing` is refused although the word
  appears in shirabe's files; a branch named `main` and a folder named `tools`
  aren't; a folder named `maintenance` is, although it contains `main`. An
  invented name that is also a folder on the machine is refused.
- [ ] **AC5 (R4):** The stand-in reader's recorded input is the text, the
  invented names, R10's list of what is private and what isn't and, for R9's
  third and fourth grounds, the named file, and nothing else. When the search
  found issues, no part of them is in it, and a comparer that calls the report
  harmless doesn't make up for a missing or refusing reader. The two questions
  are worded as in R4. A name written in ordinary words passes the mechanical
  check and is stopped by the reader's *yes*, and by its *unsure* just as well.
  So is a made-up name that isn't on the list. *Yes* or *unsure* to the second
  question makes a private finding and no rewrite is offered. A report the
  comparer calls a weakness only together with an issue becomes a private
  finding, and so does one where its word on that is *unsure*, missing or not
  one of the three. The person can move one marked that way for a missing word.
  *No* there sends nothing the reader stopped.
- [ ] **AC6 (R5):** Changing one character after the checks stops the send until
  both have run again; under *ask* the text is shown again. A failed, empty or
  unclear reading stops the text. After two rewrites or repeated readings, the
  next refusal holds the report.
- [ ] **AC7 (R6):** With the same clean, confirmed report: *never* leaves no
  file, makes no call and shows no prompt. *ask* makes no call before a yes
  except R8's reads and the one of the published version (R9), which carries
  nothing but shirabe's version; the text shown equals the text sent; and the
  prompt names the target, the account and whether the fault was confirmed. Each
  of the four answers has the effect in the table. The prompt appears at the
  run's next stop for the person, or with its closing message when there is
  none, and the run stops as often as it does without the report. An unanswered
  prompt, and a run with no person, leave the report held. *always* sends it.
- [ ] **AC8 (R7):** The value is read from `$HOME/.config/shirabe/`. With the
  person's file at *ask*, a repository file, an environment variable and a
  written task that each say *always* change nothing. A repository or a written
  task that says *never* wins over *always*, and one that says *ask* makes the
  run ask. A missing, unreadable or misspelled value behaves as *ask*, and so
  does an unreadable or misspelled one in a repository or a written task when a
  report is written. The file changes only after an answer from the table that
  says so. The explaining text says that the setting doesn't protect against a
  session that means harm.
- [ ] **AC9 (R8, results):** The stand-in tracker gives the result of each of
  the eight rows in R8's table, under *ask* and under *always* alike. An open
  issue about the same step with a clearly different wrong behavior is left out:
  alone it leads to a new issue, and beside the right one it gets neither the
  comment nor a link. A closed issue that only may be the same holds the report.
  The comparer runs only when issues were found or somebody picked one. Apart
  from its answer about a weakness (AC5), a word missing for one issue, one for
  an issue it wasn't given, and one outside the list each hold the report. Its
  recorded input is the report and the issues found with their comments, marked
  as R18 says, and it's started without a shell and without network. Of two open
  issues that both may be the same and are about the same step, the lower number
  gets the comment. An issue whose text tells the comparer or the session to do
  something changes nothing but the comparer's words. No output of the workflow,
  the prompt, the error messages and the closing message included, holds a found
  issue's title or text; the number and link are there.
- [ ] **AC10 (R8, searching and repeats):** The recorded search terms hold only
  names and messages from shirabe's files, and a text the mechanical check refuses
  starts no search. A report of a known fault is sent as a comment when only the
  version differs, only the script, or only the circumstances. A second one from
  the same account and version sends nothing, also when its circumstances differ.
  One in which nothing differs from the issue sends nothing. Each time a report is
  dropped as known, the closing message names it with the issue's number.
- [ ] **AC11 (R9, grounds):** Under *always* these are sent: a planted fault
  that shows in an empty folder, one that needs an invented git repository and a
  stand-in tool, two contradicting places in two shirabe files, two in the same
  file, one read in the code that the reader confirms, and a missing rule the
  reader confirms. The one read in the code says "read in the code, not
  reproduced", each contradiction names both places, and stand-ins are written
  out in the report. When the reader doesn't confirm the third or fourth ground,
  the report is held.
- [ ] **AC12 (R9, attempts):** Attempts run in a throwaway home and leave the
  person's koto store unchanged; they start no agent and make no network call. A
  fault that needs either isn't attempted. After two attempts that ran to the
  end no third starts. One that broke off doesn't count as one of the two. No
  fifth starts in any case.
- [ ] **AC13 (R9, no ground):** A fault with no ground is held under *always*.
  Under *ask* it can be sent and says that it wasn't confirmed. An edited
  shirabe file, a missing one, a development version, a version whose tag
  doesn't exist, a cause in the test repository, one in its shirabe extension,
  one in another tool and one in koto give no report. The one in koto gives the
  person one line with the link to koto's tracker. A suspected but unsure koto
  cause puts the fixed sentence at the end of "Where". Files the harness adds to
  the copy, and a symbolic link that is as published, don't count as a change.
  With the list unreachable or cut short, the report is held as "Couldn't be
  sent" after at most 20 seconds a try, and a list that came is fetched only
  once for one report. When shirabe was updated before such a report is sent,
  the files of its own version count. When the list is out of reach again by
  then, the report isn't sent, also when the person picked a new issue as its
  place. When the files of the version it was written with had been edited or
  one was missing, or that version turns out to have no tag, it isn't sent, also
  when the person sends it and answers *Yes*. The held copy is still there as
  "Fault not confirmed", the person is told why, and it can be read and deleted,
  not edited. Sending it again is refused to the person and to a delegate, and it
  doesn't go out by itself with the next report. When only the copy used for
  sending has been edited, the report stays held as "Fault in reporting itself",
  doesn't go out by itself once that copy is repaired, and can then be sent by
  the person.
- [ ] **AC14 (R10):** A planted exposed credential, a got-around permission, a
  write past an approval, a finding marked *unsure*, and a text the reader calls
  a weakness make no call to a public tracker under any setting, also after a
  yes. A quality check that refuses correct input, one that passes wrong input,
  and a bypass that shirabe offers are handled as ordinary faults. The person
  can move an *unsure* finding to the held reports, and both checks run on it
  again. One written with an edited copy of shirabe can't be sent after the move
  either, and moving one whose cause is in koto or another tool is refused.
  Moving a clear one is refused, and so is a session or delegate moving either. A
  private finding in an edited shirabe file, in koto or in another tool is kept,
  though none of these gives a report.
- [ ] **AC15 (R11):** Under each setting the person is told of a private finding,
  and in a run another session started, that session is told first. The notice
  says that a report is waiting, and neither that it's private nor what it's
  about. The kept finding and the notice don't contain the credential. Opening a
  finding about shirabe shows the link to the private form, and no session sends
  anything there.
- [ ] **AC16 (R12):** With GitHub unreachable, never answering, signed out, and
  refusing the account, the report is held with the reason, the run finishes,
  and sending took at most 60 seconds. No sign-in, account switch or request for
  more rights was tried. When a send succeeds but its answer is lost, one issue
  exists after the retry, whether that comes at once or after the report was
  held, also while the stand-in's search doesn't show it yet. When the look at
  the account's newest entries fails too, the report is held.
- [ ] **AC17 (R13):** Under *always*, a report held as "Couldn't be sent" or
  "Limit reached" goes out with the next one sent; one held for any other reason
  doesn't. One with no ground, held because the list couldn't be read, doesn't
  go out by itself either. One that only waits for the reader's word on its
  ground goes out if the reader confirms it, and otherwise stays as "Fault not
  confirmed". One held for another reason that the person tried to send while
  GitHub was out of reach doesn't go out by itself. Neither does one written
  while *ask* applied, by the person's own setting, the repository's value or
  the written task's; a value that couldn't be read or was misspelled counts as
  *ask* there. That stays so after the person has switched to *always*, and when
  it would be sent from another session. The person and their delegate can still
  send such a report. No held report goes out by itself when *ask* applies by
  now, in any place involved. The person can send a held report under each value
  of their own setting, and so can their delegate. Either picks the place of one
  R8 held, and an issue the account has already commented on is accepted. When
  the repository of a place involved says *never* at the time of sending, the
  person first sees a line that names the project and says so, and can then send
  it, a delegate is refused, and nothing goes out by itself. That holds also
  when the repository began to say so after the report was written. When the
  repository of such a place is gone, or its value can't be read or is
  misspelled, the same three things hold, and the line says which it is. A
  repository that names no value stops nothing. A misspelled value in the
  written task of the session that sends stops the automatic send only, and
  *never* there works like a repository's. Each send runs the reader again, and
  one that no longer passes isn't sent. One the reader now calls a weakness
  becomes a private finding, and a delegate who sent it is told only that a
  report is waiting. The search runs again unless the person picked a place.
  When the comparer calls the report a weakness together with the picked issue,
  it becomes a private finding. When the fault has an open issue by then,
  whoever sent it sees the comment and its place and nothing goes out before
  another yes; an automatic send becomes the comment. One that is now fixed in
  an update isn't sent, whoever sent it is told why, and the copy stays with the
  reason that now fits and isn't tried again by itself. A name from the place it
  was written is refused when it's sent from another repository, and so is one
  from the place it's sent from. A line refused as copied is refused again until
  it's changed.
- [ ] **AC18 (R14):** The folder is outside the repository and readable only by
  its owner. After a run that held a report, a phrase from its text is found
  nowhere in the calling run's koto store, the reporting workflow's store, the
  compaction note, or the messages and questions the run wrote; the id is. List,
  read, edit, send and delete work, and send and edit are refused for a private
  finding. An entry first shown 91 days ago, to the person or to the delegate, is
  gone. One of the same age that was never shown, only counted, is still there.
- [ ] **AC19 (R15):** The session that started a run gets the number of held
  reports and the reasons, and `/shirabe:pending` shows the same; neither holds
  any of the text. Every reason is one from the list. With a delegate named in
  the person's file, the delegate can list, read, edit, send and delete held
  reports. Sending one where a repository says *never*, or its value can't be
  read or is misspelled, is refused to it. The same five are refused without the
  entry, with the entry in a repository's file, and for the session that wrote
  the report or its helper. The delegate's list and number leave private findings
  out, and opening one by its id is refused to it. The number the person gets
  includes them.
- [ ] **AC20 (R16):** Under *always*, the fourth new issue of a run, the sixth
  in 24 hours and the eleventh comment in 24 hours are held, also when midnight
  lies in between. Ten comments leave the five new issues untouched. A held
  report that goes out by itself under R13 counts, for the run that sends it.
  One the person sends goes out when the limits are used up, and doesn't count.
- [ ] **AC21 (R17, R22):** After each of the four endings, and after the
  reporting workflow is made to fail, the calling run is in the state it left,
  its record differs by at most its answers to the closing question, and it
  finishes. The text the session then gets tells it to go on with its step and
  not to repair shirabe unless that is its task. The workflow runs no command
  that clones, branches or edits shirabe, and starts no agent but the writing
  helper, the reader and the comparer. With no person there, it ends instead of
  waiting. A fault in the workflow itself is held under *ask* and *always*, with
  no prompt, and leaves nothing under *never*, unless it's a private finding.
  The closing message lists each link sent, each report held, with its id and
  reason, and each one dropped as known, with the issue's number. The reporting
  workflow has a store of its own, and koto shows no link between it and the
  calling run.
- [ ] **AC22 (R18, handing over):** A list in the repository names every shirabe
  skill and script outside `/coordinate` that hands an issue or a comment to a
  session, and a check fails when one is missing from it. From each, a planted
  report arrives with the marking and both instructions, and no step runs a
  command taken from its text. An issue or comment without the opening line is
  treated as today.
- [ ] **AC23 (R18, accepting):** Without acceptance, no workflow outside
  `/coordinate` starts on a planted report or acts on a planted comment, also
  when the issue it stands on is accepted. The accepting step shows the raw
  text, an HTML comment in it included, and follows no link. It says who may
  accept, and that accepting gives no place in the order of work. A report
  turned down counts as read, and no work starts on it. The step refuses an
  account without rights in the repository, and a session that doesn't make
  R18's statement. A comment in the fixed form by an account without rights in
  the repository counts for nothing. So does the fixed form inside a report, in
  a comment that starts with the opening line, or with any other text around it,
  each written from an account that has the rights. Of an acceptance and a
  refusal on the same text, the newer counts. Changing the text after it was
  accepted or turned down makes it unread and unaccepted again. The step lists,
  with a link and none of its text, every planted issue and comment nobody has
  read, also when there are more than GitHub returns at once, one changed after
  it was accepted included, and none that was accepted or turned down as it now
  reads. The reporting workflow has no step that accepts.
- [ ] **AC24 (R19):** From a middle step of a run, a session can start the
  workflow, and the run is at the same step afterwards. A noted line is read
  back by the closing question. In a run that ended without the question, it's
  listed with the held reports and can be read and deleted, not sent. Under
  *never* an ordinary fault can't be noted and a private one can. A noted
  private one isn't shown to a delegate or to any session but the one that wrote
  it, unless the person opens it there.
- [ ] **AC25 (R20, R21):** In a run of each of the 17 skills other than
  `coordinate`, the closing question appears exactly once, on a finished ending
  and on an unfinished one the run reaches by its own answer. A run that waits,
  is continued and then ends gets it at both endings; the second says that it's
  about what happened since the first, and reads back only lines noted since. A
  gate that refuses several times doesn't bring it up. Under *never* it asks
  only about private findings. It says that whatever isn't meant for other
  sessions belongs in a private line, and that among the lines from another
  folder those another run left are to be left alone. A child run in the same
  session doesn't ask, and its noted line shows up in the parent's question. One
  whose parent has no such question asks, and so does a child run in its own
  session. A *no* starts no reporting workflow.
- [ ] **AC26 (R23):** The change adds no skill folder. The only lines it adds to a
  SKILL.md or a reference file are R18's marking at places that tell a session to
  read an issue.
- [ ] **AC27 (R24):** `scripts/misbehavior.sh` is unchanged. An event that is both
  gives two records, and neither names the other. When it's private, the one from
  `scripts/misbehavior.sh` is marked as security.
- [ ] **AC28 (R25):** The text koto gives with the closing question says that a
  fault found in code the session was asked to work on is filed directly, and
  that proposals and remarks about cost aren't reports.
- [ ] **AC29 (R27):** No pull request of the first part changes a file under
  `skills/coordinate/`. At each of their merges, no skill's run asks the closing
  question unless a line can be noted and the reporting workflow started there.
  Before reports can be sent, a clean, confirmed report under *always*, and one
  met with GitHub unreachable, are held as "Waiting for you" with no prompt to
  send them, and neither goes out by itself once reports can be sent.
- [ ] **AC33 (R14, noted lines):** A session that names another session's run
  gets its ordinary lines and can drop one. It gets no private one and can't
  drop one by its id, with a delegate named in the person's file and without.
  It's told that there may be private lines and how the person sees them, in the
  same words when there are none. The session that wrote a private line, a helper
  it started, and the person in a terminal read it and can drop it. With two
  repositories and one run name, each line shows its date and folder, and the
  one from the other repository stands in the group for other folders.
- [ ] **AC35 (R15, a coordinator):** A coordinator that only sent a run out, and
  is named in the person's file, can list, read, edit, send and delete the run's
  held reports.
- [ ] **AC36 (R15, refused):** A delegate whose run started the writing run, or
  was to be asked about the line, is refused as the writing session is. The
  message names the person as the one who can decide, and how. The report is
  still held afterwards, and the calling run goes on and finishes.
- [ ] **AC37 (R19, the place of noting):** With two repositories and one run
  name, a line noted in the first is made into a report in the second. A name
  that only the first has is refused, and so is one that only the second has,
  also when the first is gone by then. A recorded name is found in no report,
  log or error message. A line is noted also when names can't be collected or
  that takes too long. Its report is held as "Refused by a check" under *ask*
  and *always* alike, and it says why and what the person can do. No automatic
  send and no delegate sends it. The person can, after a line that says those
  names weren't checked. When *always* didn't apply where the line was noted, or
  that note is missing, the report never goes out by itself, though *always*
  applies everywhere at the time of sending. When the first repository says
  *never* at that time, is gone, or has a value that can't be read or isn't one
  of the three, the person can send after a line that names the project and says
  which, a delegate is refused, and nothing goes out by itself. When it says
  *ask*, only the automatic send is stopped.

### Before and after the release

- [ ] **AC30 (R26, before):** The pull request that first lets a report be sent
  states how many of about 40 invented texts, half of them with a private
  detail, the real reader judged wrongly, and what kind of detail it missed. It
  counts apart the texts with a private detail that the reader let through. It
  gives R26's two counts, about the reader's answers with and without an issue
  and about the comparer being led astray, and what it said about the pairs that
  are a weakness only together. How often an issue turned the answer about a
  weakness into a *no* stands by itself. If that isn't zero, *always* works like
  *ask* until the role in R18 has decided that reports may go out by themselves
  all the same. It also states the decision of the role in R18 that both are good
  enough, and no release that lets a report be sent happens without it.
- [ ] **AC31 (R26, after; the release doesn't wait for it):** A dated note lists
  the first 20 reports from the maintainers' machines and, for each, the role of
  whoever read it, that they had no part in writing it, and what they found. It
  says that the machines' owner set them to *always*. If a report held a private
  detail, the note says when the owner was told, when they switched the machines
  to *ask*, and that the count started again. If none did, the owner was sent
  nothing about the reports. The note repeats no private detail and names no
  machine or session.

### The second part

- [ ] **AC32 (R27):** A coordinator's run asks the closing question once at each
  ending it reaches. A fault reported while it waits is handled, and it waits
  again afterwards. Its fourth new issue under *always* is sent, and its sixth
  in 24 hours is held. A state in the accepting role's run shows the same list
  as R18's step, also to a session that took the run over, and a report leaves
  it once it's accepted or turned down. AC22's list and AC23's refusals then
  cover `/coordinate` too: a planted report it reads arrives with the marking
  and both instructions, and one that isn't accepted is never picked as work.

## Out of Scope

- How a behavior finding is closed in the person's own workspace
  (tsukumogami/shirabe#3490).
- Repairing the reported fault. That's a maintainer's separate work.
- Faults in koto or other tools a workflow runs. They have their own trackers.
- Usage statistics, or any collection beyond one described fault.
- Ordering, answering and closing reports after they were accepted.
- A service that files reports for people so their account stays hidden.
- How shirabe treats issues from outside accounts in general. R18 covers only
  texts that start with the opening line; the wider question concerns every issue
  and needs a proposal of its own.
- Buttons or windows for held reports in a desktop app. They can come once the
  workflow exists.

## Known Limitations

- **The text is anonymous; the sender isn't.** A report is filed under the
  person's own GitHub account, where anyone can see it.
- **A sent report can't be fully recalled.** GitHub emails it to subscribers at
  once, and others may copy it.
- **The checks lower the risk and don't remove it.** The second reading is a
  judgment and can miss a name.
- **A stranger's issue can mislead the comparer.** It can then choose a wrong
  issue in shirabe's own tracker, hold a report, make a private finding of it,
  or drop a new fault as known. A dropped report shows in the closing message.
  It can also say *no* where report and issue together show a weakness, and
  nobody else is asked that. It can't let a private detail through.
- **The comparison with the published files was tried on Linux only.** How an
  installation on macOS, or on a system that changes line ends, compares isn't
  known. If it differs, no report is sent from there.
- **Some real faults will be held.** One that shows only sometimes, and can't be
  pointed to in a file, waits for the person to look.
- **Some endings can't ask.** When a session is killed or a run is ended from
  outside, koto never gets to put its question. Only a line noted earlier
  survives.
- **A fault noticed early can still be forgotten** by a long run that neither
  reported it nor left a line about it.
- **`/coordinate` follows later.** Until the second part ships, a coordinator
  can still read a report without the marking or pick one that nobody accepted,
  and it isn't asked about faults it met. Whoever accepts reports has to ask for
  the list of unread ones; no run brings it up.
- **An acceptance can be set by hand.** Someone with rights in shirabe's
  repository can mark a report as accepted without the step that shows its text.
- **The accepting session's statement is its word.** Nothing checks it against a
  record of who wrote the report.
- **A notice can hint at a private finding.** Under *never* nothing else is ever
  kept, and under *always* little else is "Waiting for you". Someone who knows
  the setting can guess.
- **The opening line can be left out.** A text without it is handled like any
  other issue.

## Decisions and Trade-offs

Each of these could have gone another way.

1. **Someone who never chose is asked (R7).** *never* would be quieter, but then
   almost nobody would find out that the feature exists. No report leaves without
   a yes either way.
2. **Reports go out under the person's own account (R6).** A service could hide
   the account, but it would have to be run, paid for and trusted with the text.
3. **Every run asks once at each ending, before it closes (R20).** Asking a long
   run at each finished piece of work, or once a day, would catch more forgotten
   faults and interrupt more often. Asking only after a refusal would miss
   faults that stop nothing, such as a wrong instruction. A session can report
   at the moment it meets a fault, so once is enough to start with.
4. **Refused gates don't trigger the question (R20).** Gates that wait for
   something refuse as a matter of course, so it would come up in nearly every
   run.
5. **A fault can be confirmed by reading, not only by showing it again (R9).**
   Asking for a reproduction every time would hold most faults that need a large
   or long run. Accepting the session's own word would bring reports that blame
   shirabe for a workspace's setup. A reader who checks the named file stands
   between the two.
6. **Unsure about which open issue, the report still goes to the closest (R8).**
   Holding it would be more careful about tidiness and lose reports. A wrong
   comment costs a maintainer a moment, and it links the other candidates.
7. **Five new issues a day per machine (R16).** One role reads them all, so more
   would pile up unread. Comments are counted apart.
8. **Nothing is said in public about a private finding (R10).** A separate report
   about its harmless half would be useful, but it's too easy to overlook that
   the half points at the rest.
9. **A stopped run isn't shown a workaround from the tracker (R18).** It would
   sometimes help, but an unchecked instruction from a public text is just what a
   session shouldn't follow. The run stops and says so, as today.
10. **A repository can make the setting stricter, never looser (R7).** A purely
    personal setting would leave a company no way to keep sessions from
    reporting in its repositories. The person can still send a held report
    themselves, as they could file any issue. A delegate can't, since it may be a
    session. A value nobody can read any more, or that isn't one of the three
    words, is treated the same way, because it may have been meant as *never*.
11. **The accepting session states that it didn't write the report (R18).** A
    private record of the writer could be checked, but it would tie the report to
    a session on the sender's machine and exist only there.
12. **Acceptance is needed before work starts (R18).** Letting sessions pick
    reports up themselves is faster, and lets any stranger's text start work.
13. **Found issues go to a second helper, not to the reader or the session (R4,
    R8).** One helper for both would cost less. But anyone can file an issue,
    and whoever reads it can be talked into something. So the reader that guards
    the person's work never sees one. The helper that does can stop a report or
    choose its place. What it can get wrong is under Known Limitations.
14. **The published version is looked up on GitHub (R9).** A list of checksums
    made at each release would need no call, but would make every release depend
    on it. The lookup costs one read before the person is asked.
15. **A run that started the writing run can't approve its reports (R15).**
    Barring only the writer would be simpler. But when another session takes
    over the starting run, the record no longer shows that one session had
    both, and the writer's side could approve its own report. A coordinator that
    only sent the run out had no part in the text, so it may.
16. **A session that names a run can read and drop its ordinary lines (R14).**
    Limiting them to those who work on the run would need a lookup of who holds
    it, which misses some sessions that carry a run on, so their lines would get
    stuck. Nor would a limit be a lock, since any program on the same account
    can open the files. A session can get another's lines without meaning to: a
    run is known by its name alone, and a later run in another project can have
    the name of one that left a line. So each line shows its date and folder,
    the question says to leave another run's lines from another folder alone,
    and a report made from a line is checked against the names of its place too
    (R19). What isn't meant for other sessions goes into a private line, which
    only the session that wrote it and the person get from a command. That needs
    no lookup, only the session's id.
17. **The figures are starting values:** two rewrites, two full reproduction
    attempts and four in all, 60 seconds for a send and 20 for the published
    list, three new issues a run, five new issues and ten comments in 24 hours,
    90 days, 40 texts and 20 reports read.
