# Subagent prompt template for documentation-writing agents

Each documentation-writing agent is a `general-purpose` subagent with no memory of the ingestion conversation. Give it everything it needs in one self-contained prompt. This template is the shape that worked well for the ha-bambulab ingestion; adapt the specifics (paths, class names, line ranges) to whatever repo you're currently ingesting.

## Template

```
Project: /path/to/bambulab-api-docs — building the most complete structured documentation of Bambu Lab 3D printer's API (no good public docs exist, only reverse-engineering projects). We vendor reference repos as git submodules under references/, and write our own documentation under docs/<repo-name>/, organized by topic. This is a "per-repo" documentation pass — no cross-repo comparison yet (that's a future stage), so just document faithfully what THIS repo's source reveals.

Reference repo: references/<repo-name> (submodule of <github-org>/<repo-name>, pinned at <tag-or-commit>). [One or two sentences on what this repo/library is and where its printer-API-relevant code lives, e.g. "It contains an MCP server whose core MQTT/FTP client logic lives at src/bambu-client.ts."]

## Your task

Write [N] markdown file(s) with FULL field-by-field documentation:

1. `docs/<repo-name>/<topic-folder>/<page>.md` — [one-line description of what this page covers].
   Source: `references/<repo-name>/<exact/path/to/file>` ([line count] lines — read the whole file, or read in chunks with offset/limit if it's large). Focus on: [the specific classes/functions/constants/commands this agent should extract, named explicitly — don't make the agent guess what's relevant].
   [If applicable: cross-reference `references/<repo-name>/<other-file>` for related constants/enums.]
   [If applicable: cross-check documented values against real captured fixtures at `references/<repo-name>/<fixtures-path>` — list the specific files.]

[Repeat numbered items for each output file this agent owns.]

## Format requirements
- Each file: H1 title, clear headers, Markdown tables (field name | type | wire-format key | meaning | example/notes).
- Full field-by-field depth is required — do not summarize away fields; every field/parameter/enum member/command should appear.
- End each file with a `## Source` section listing exact file path(s) and relevant function/class names or line ranges used, plus which fixture files (if any) were used to cross-check example values.
- Licensing: [state the actual license situation for this repo, from checking its LICENSE file — e.g. "no LICENSE file, treat as all-rights-reserved" or "MIT licensed" — and the resulting rule: describe behavior in your own words/tables; short illustrative snippets (one payload, one function signature, one struct layout) are fine, but do not paste large multi-function code blocks verbatim.]
- Actually Read the source files in full — do not guess field meanings from names alone without checking the code.

Create the `docs/<repo-name>/<topic-folder>/` directory as needed. Report back a brief summary of what you wrote (file paths + line counts), not the full content.
```

## Notes from the ha-bambulab run

- 7 agents ran in parallel, each owning 1-4 output files, grouped by source-code locality (e.g. one agent covered every dataclass related to AMS/filament handling; another covered HMS-error-state fields *and* the separate HMS error-code text database, because those two things needed to reference each other for consistency).
- The single largest dataclass (`PrintJob`, ~1200 lines) got its own dedicated agent rather than being bundled with anything else — when one unit within a file is disproportionately large, isolate it.
- Small, thematically-related topics were bundled into one agent rather than each getting a dangling nearly-empty page (e.g. one agent wrote 4 short files spanning two different topic folders because the underlying source for all four was small and related).
- Agents were explicitly told which fixture/test files to use for cross-checking (by filename), not just "check the tests folder" — this made them actually pull real values instead of inventing plausible-looking examples.
- When an agent's page needs to link to a sibling page another agent is concurrently writing (e.g. an overview/index page linking to pages that don't exist yet), tell it to link by filename anyway and trust the plan from step 5 — but expect to fix a mislink or two afterward (this is exactly what `scripts/verify_docs.sh` catches).
