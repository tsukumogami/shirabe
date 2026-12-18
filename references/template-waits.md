# Template waits

koto lets a template state carry a `wait:` list. Each time a `koto next` ends
in that state, koto records the list as the session's declared wait, so a
reader of the session can see what the run is stopped on: a pull request's
checks, a session, a raised question, an event described in words, or a
person's next reply.

`references/template-waits.tsv` classifies every state of shirabe's templates
as `marked`, `listed` or `not-waiting`, and `scripts/check-template-waits.sh`
holds each compiled template to it. A `listed` state waits on something but
can't carry a marker: koto refuses a `wait:` on a terminal state, and a state
nobody ticks while it waits never records one. Each listed terminal state says
so in its template with the comment
`# no wait: terminal (references/template-waits.md)`.
