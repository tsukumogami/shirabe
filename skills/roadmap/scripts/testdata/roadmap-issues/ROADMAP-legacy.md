---
schema: roadmap/v4
status: Active
theme: |
  A plugin index that keeps itself current.
scope: |
  The index and what rebuilds it.
---

# ROADMAP: plugin index

## Status

Active

## Theme

A plugin index that keeps itself current.

## Milestones

### M1: A maintainer finds a plugin by name

**Outcome:** A maintainer runs one search and sees each installed plugin by
name.

**Evidence:**
- A reviewer runs the search and sees the three sample plugins.

**Left open:** None

**Dependencies:** None
**Status:** Not started

### M2: The index rebuilds itself

**Outcome:** Installing a plugin rebuilds the index without a command.

**Evidence:**
- A reviewer installs a plugin and sees the next search name it.

**Left open:** None

**Dependencies:** M1
**Status:** Not started

### M3: The old cache

**Outcome:** The cache the index replaced is gone.

**Evidence:**
- A reviewer finds no cache file after an install.

**Left open:** None

**Dependencies:** None
**Status:** Dropped

## Sequencing Rationale

The rebuild needs the index it rebuilds.

## Progress

Nothing is finished yet.

## Implementation Issues

<!-- Populated by `shirabe roadmap populate`. Do not fill manually. -->

| Milestone | Issues | Dependencies | Status |
|-----------|--------|--------------|--------|
| M1: A maintainer finds a plugin by name | [#12](https://github.com/acme/widgets/issues/12) | None | Not Started |
| _A maintainer runs one search and sees each plugin by name._ | | | |
| M2: The index rebuilds itself | [#3](https://github.com/other/widgets/issues/3) | M1: A maintainer finds a plugin by name | Not Started |
| _Installing a plugin rebuilds the index._ | | | |
| ~~M3: The old cache~~ | ~~[#14](https://github.com/acme/widgets/issues/14)~~ | ~~None~~ | ~~Dropped~~ |
| ~~_The cache the index replaced is gone._~~ | | | |

## Dependency Graph

<!-- Populated by `shirabe roadmap populate`. Do not fill manually. -->

```mermaid
graph TD
    I12["#12: A maintainer finds a plugin by name"]
    I3["#3: The index rebuilds itself"]
    I14["#14: The old cache"]
    I12 --> I3
```
