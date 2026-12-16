---
schema: roadmap/v4
status: Active
theme: |
  Plugins a maintainer can find by name, from one search that reads
  every installed plugin.
scope: |
  The search index and the command that reads it.
---

# ROADMAP: plugin search and its cache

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
- The same reviewer removes one plugin and sees the search name the plugin
  it skipped.

**Left open:** the index's storage format.

**Dependencies:** None
**Status:** Not started

### M2: The search cache answers a repeat search

**Outcome:** A maintainer who searches twice sees the second answer without
the index being read again.

**Evidence:**
- A reviewer runs the same search twice and sees the second one report the
  cached answer.

**Left open:** None

**Issue:** acme/secret
**Dependencies:** M1
**Status:** Not started

## Sequencing Rationale

The cache needs the search it caches.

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
