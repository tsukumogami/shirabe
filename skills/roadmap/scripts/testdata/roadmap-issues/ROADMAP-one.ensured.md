---
schema: roadmap/v4
status: Active
issue: acme/widgets#1
theme: |
  Plugins a maintainer can find by name, from one search that reads
  every installed plugin.
scope: |
  The search index and the command that reads it.
---

# ROADMAP: plugin search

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
**Issue:** acme/widgets#2

## Sequencing Rationale

One milestone; nothing to order.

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
