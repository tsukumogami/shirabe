---
schema: roadmap/v4
status: Active
theme: |
  Plugins a maintainer can find by name, from one search that reads
  every installed plugin.
scope: |
  The search index and the command that reads it.
---

# ROADMAP: plugin search, kept private

## Status

Active

## Theme

Plugins a maintainer can find by name, from one search that reads every
installed plugin.

## Milestones

### M1: A maintainer finds a plugin by name

**Outcome:** A maintainer who installed three plugins runs one search and
sees each one by name, with the version it loaded.

**Evidence:**
- A reviewer, from a clean install with the three sample plugins, runs the
  search and sees exactly those three names and versions.

**Left open:** the index's storage format.

**Dependencies:** None
**Status:** Not started

### M2: The public search command

**Outcome:** The internal index from docs/index.md answers the public
command, as planned in the private roadmap.

**Evidence:**
- A reviewer runs the command and sees the answer.

**Left open:** None

**Issue:** acme/pub
**Public title:** Search installed plugins by name
**Public text:** Add a command that lists the installed plugins matching a name.
**Dependencies:** M1
**Status:** Not started

### M3: The build helper learns the index

**Outcome:** The build helper reads the search index.

**Evidence:**
- A reviewer builds once and sees the helper read the index.

**Left open:** None

**Issue:** acme/build-kit#5
**Dependencies:** M1
**Status:** Not started

## Sequencing Rationale

The public command needs the search it exposes.

## Progress

Nothing is finished yet.

## Implementation Issues

<!-- Populated by `shirabe roadmap populate`. Do not fill manually. -->

| Milestone | Issues | Dependencies | Status |
|-----------|--------|--------------|--------|

## Dependency Graph

<!-- Populated by `shirabe roadmap populate`. Do not fill manually. -->

```mermaid
graph TD
```
