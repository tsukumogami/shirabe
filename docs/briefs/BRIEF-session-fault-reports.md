---
schema: brief/v1
status: Draft
problem: |
  A session that meets a fault in shirabe can only work around it or start
  repairing it, and neither is what the person asked for. Passing the fault on
  is risky, because shirabe's tracker is public and the easiest report to write
  is a paste of the person's own work.
outcome: |
  A fault in shirabe reaches its maintainers as a report they can act on, only
  as far as the person's own setting allows. The report says nothing about the
  person's work, anything doubtful stays on their machine, and the session
  carries on with what it was asked to do.
---

# BRIEF: Reporting a fault in shirabe from the session that met it

## Status

Draft

## Problem Statement

Someone runs a shirabe workflow in their own repository and a step goes wrong.
A check refuses correct input, a skill's text contradicts the script it calls,
or a step offers no way out. The session can often tell that nothing in the
person's repository caused it. It has nobody to tell.

So one of two things happens. The session works around the fault, finishes, and
the knowledge ends with it, until the next person meets the same fault. Or it
starts repairing shirabe on that person's time, which nobody asked for.

Telling the maintainers has its own risk. shirabe's issue tracker is public, and
a session knows a great deal about the person it works for: what their
repository is called, what they're building and for whom, sometimes a key or a
password. The quickest report to write is a paste of what happened, with all of
that in it. A person who can't be sure what a report would say is right to
want none sent.

## User Outcome

A person decides once whether their sessions may report faults in shirabe, and
doesn't have to decide it again. If they want to read every report, they see the
exact text before it goes. If their machines work unattended, safe reports leave
without them and doubtful ones wait with a reason. If they want none of it, no
report is written, kept or sent. Under every choice they're still told when a
session met something that could be misused, and that never goes to a public
place.

Whatever they chose, reporting never holds up their work. The session goes on
from the step it was on.

A maintainer who opens a report can follow it without asking anything back, and
learns nothing about who sent it beyond the account it was filed under, or about
the work it came from.

## User Journeys

### A developer who reads every report first

A developer's session hits a step that refuses correct input. When the run next
stops for them, they're shown the title, the full text and where it would go.
They read it, see nothing of theirs in it, and say yes. The report is filed as
they read it, and the run goes on.

### The owner of machines that work unattended

Someone runs sessions overnight and has allowed reports to go out without them.
One session meets a clear fault and files it. Another isn't sure its text is
free of a customer's name, so that one is held. In the morning the owner sees
how many are waiting and why, reads the held one, corrects it and sends it, or
throws it away.

### Someone whose fault is already known

A developer on a newer version of shirabe hits a fault that has an open issue
already. They read every report first, so they're shown a short comment that
says only what differs in their case, and which issue it would go to. They say
yes. Their case is on record in the place the maintainers already look, as
better evidence in one issue.

### A new user who never chose

Someone installed shirabe last week and has never heard of fault reports. Their
session meets a fault. Nothing is sent on a default they never saw: they're
asked, with the text in front of them, and their answer can also settle the
question for good.

### Whoever looks after shirabe

A report arrives, written by a session nobody here knows. Whoever is responsible
for shirabe's skills reads it before any session acts on it, decides whether it
describes a real fault, and only then lets work start. A text that tries to give
instructions gets nowhere, because no session follows it.

## Scope Boundary

**In scope**

- What a report contains, and what it may never contain.
- The checks a text passes before anyone is asked about it or it leaves the
  machine.
- The person's setting, what each choice allows, and what applies to someone who
  never chose.
- Deciding whether a fault is shirabe's or comes from somewhere else.
- Keeping reports of the same fault together.
- What happens to a finding that would help someone misuse shirabe.
- Reports that can't be sent, or that nobody is there to decide on.
- When a session looks back at the faults it met, and what it does afterwards.
- How a report is read and accepted before any session works on it.

**Out of scope**

- Repairing the reported fault. That's a maintainer's own, separate work.
- Faults in other tools a workflow runs. They have their own trackers.
- Recording what a session itself did wrong. That exists already and stays as it
  is.
- Sorting, answering and closing reports after they were accepted. shirabe's
  tracker already has its ways for issues.
- Usage statistics, or any collection beyond one described fault.
- A service that files reports so the person's account stays hidden. It would
  have to be run, paid for and trusted with the text.
