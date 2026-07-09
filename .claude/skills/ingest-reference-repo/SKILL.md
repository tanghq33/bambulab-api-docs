---
name: ingest-reference-repo
description: Applies within the bambulab-api-docs repository. Use this whenever the user wants to add/vendor a new reference project into this repo and document the Bambu Lab printer API knowledge it contains — e.g. "let's ingest <repo>", "add <repo> as a reference", "vendor this project", "do the ha-bambulab thing but for <repo>", "check this one too" with a GitHub URL, or any request to pull a new reverse-engineering project (MQTT client, cloud API client, firmware analysis tool, HA/Home Assistant integration, MCP server, proxy, etc.) into the docs. Drives the full pipeline: add the repo as a git submodule under references/<repo>, explore it for printer-API surface area, plan a topic-based doc structure, dispatch parallel subagents to write full field-by-field documentation under docs/<repo>/, verify the output, and commit. Always reach for this skill for that workflow instead of improvising ad hoc steps, even if the user's phrasing doesn't mention "documentation" or "skill" explicitly.
---

# Ingest Reference Repo

This project (`bambulab-api-docs`) is building the most complete structured documentation of Bambu Lab's printer API by studying reverse-engineering projects one at a time. Each one gets vendored as a git submodule and mined for a full field-by-field documentation pass, kept in its own folder — **not merged with other repos' docs yet**. A later, separate stage will compare the per-repo doc sets against each other and produce a unified final reference. This skill is the repeatable pipeline for the "vendor + document one repo" half of that plan; do not attempt cross-repo merging as part of it.

Read `docs/README.md` and `references/README.md` first if you haven't already this session — they describe the layout and licensing conventions this skill maintains. Skim one existing per-repo folder (e.g. `docs/ha-bambulab/`) as a concrete style reference: H1-titled pages, Markdown tables, a `## Source` section at the end of every page, and a per-repo `README.md` index linking everything.

## Why this is a multi-agent pipeline, not a single pass

The source repos are large (the first one, `ha-bambulab`, had a single 3,700-line file defining the entire MQTT state schema). Reading and writing full field-by-field documentation for that much source in one pass would blow past a useful context budget and produce shallower coverage. Splitting the work into focused, independently-dispatched subagents — one per topic or dataclass cluster — let each agent read its slice in full and cross-check it against real captured payloads, which is what surfaced genuine bugs in the reference project last time (dead constants, stale fields from a JSON-key mismatch, a mis-assigned field). Keep that pattern: narrow, well-scoped, parallel agents beat one agent skimming everything.

## The pipeline

### 1. Confirm scope and check repo state

Run `git status` — if the working tree isn't clean, stop and ask (don't vendor a submodule on top of uncommitted work without checking what it is). Confirm the target folder name: default to the repo's own name (matching the `references/ha-bambulab` precedent), unless it collides with an existing folder or the user specifies otherwise.

### 2. Vendor the submodule

```
git submodule add <git-url> references/<repo-name>
```

Don't touch `references/README.md` yet — you'll fill in the table row with the real pinned commit/tag after the submodule is cloned (`git submodule status` gives the commit; `git -C references/<repo-name> describe --tags` gives a human tag if one exists).

### 3. Explore before planning

Launch an Explore agent (or explore directly for a small repo) to build an inventory before deciding anything: primary language, directory tree, LICENSE file (or its absence), and — most importantly — where the actual printer-API logic lives versus integration/glue/UI code. Look specifically for:
- Connection/auth handshake code (MQTT, HTTP, or otherwise)
- Command/payload definitions sent to the printer
- State/status schema parsing (incoming reports)
- Constants/enums (models, features, error codes, stage IDs)
- Camera and file-transfer (FTP or equivalent) handling
- Any captured real-world payload fixtures (test data) — these are gold for cross-checking documented fields against real values, exactly like `pybambu/tests/*.json` was for ha-bambulab
- A cloud/remote API layer, if separate from the local protocol

Get line counts (`wc -l`) and a class/function map (`grep -n "^class \|^def \|^func \|^export "` or the language's equivalent) for the largest files — you'll need this to size the parallel work units in step 5.

### 4. Checkpoint: confirm depth and topic scope with the user

Established defaults from prior runs (don't silently deviate without asking): **full field-by-field depth** (every field/enum/command with type, meaning, and example value — not a structural summary), and **docs organized by topic within this repo's own folder**, not merged with any other reference's docs.

Still ask the user, via `AskUserQuestion`, which topics from what you found in step 3 to cover in this pass — present the actual topic areas you discovered (they may not match `local-mqtt`/`camera-and-ftp`/`printer-models` from ha-bambulab at all if this repo is shaped differently, e.g. a cloud-only client, or a proxy with no state-schema parsing of its own). Reuse the ha-bambulab topic folder names only where the repo genuinely has the same kind of surface (e.g. another MQTT-based local client should probably still get a `local-mqtt/` folder) — invent new topic names where it doesn't fit, rather than forcing structure that isn't there.

### 5. Plan the doc structure and size the work units

Lay out the target file tree under `docs/<repo-name>/` before dispatching anything — topic folders/pages, mirroring the confirmed scope from step 4. See `docs/ha-bambulab/` for the shape this tends to take (a `state-schema/` subfolder when there's a large nested state object, flat topic files otherwise).

Group source material into work units of roughly 500-1500 lines each (a single ~3000+ line file, like `models.py` was, needs splitting across 2-4 agents by logical cluster — e.g. by dataclass groups that are thematically related). Err toward more, smaller, well-scoped agents over fewer sprawling ones; each agent's prompt should point at exact file paths and line ranges, not "the whole repo."

### 6. Dispatch parallel documentation-writing agents

Use `general-purpose` subagents (they need Read/Write/Grep/Bash), launched together in one message so they run in parallel. Each is a cold start with no memory of this conversation — the prompt must be fully self-contained. Read `.claude/skills/ingest-reference-repo/references/subagent-prompt-template.md` for the exact template and a worked example (the ha-bambulab prompts from the first ingestion); it covers:
- Project/repo context the agent needs (it won't have this conversation's history)
- Exact source paths + line ranges to read in full (not guess from names)
- Exact output doc path(s)
- The full-field-by-field depth requirement and table format
- Cross-checking example values against real captured fixtures, if any exist
- The `## Source` section requirement (exact file paths + line ranges/function names used)
- The licensing constraint for this specific repo (see below — don't reuse the ha-bambulab wording verbatim, check this repo's actual license)

**Licensing note per repo:** check the new repo's `LICENSE` file before writing agent prompts. If there is none, treat it as all-rights-reserved (describe behavior in original words, no verbatim multi-function code blocks — short illustrative snippets like one payload/one function signature are fine). If there's a permissive license (MIT/Apache/BSD), the same "describe, don't dump" practice still applies for the resulting docs to read as a clean reference rather than a code mirror — but note the actual license name/terms in the per-repo `README.md` you write in step 8, since it affects what downstream users of the *documentation* can assume. If there's a copyleft license (GPL etc.), be explicit that this is even more reason not to reproduce large code blocks.

### 7. Verify

Run `.claude/skills/ingest-reference-repo/scripts/verify_docs.sh docs/<repo-name>` (from the repo root) — it checks every generated page has a `## Source` section (index `README.md` files are exempt) and that all relative Markdown links between pages resolve to real files. Fix anything it flags before moving on (in the first ingestion, an overview page cross-linked a section to the wrong sibling file — this is exactly the kind of mistake that slips through when pages are written by different agents unaware of each other's final structure).

Beyond the mechanical check, spot-check 3-5 documented facts by grepping the raw source directly (port numbers, topic strings, auth patterns, a specific field parse) — the goal is catching an agent that misread or guessed rather than actually verifying against source.

### 8. Write the index and update references/README.md

Write `docs/<repo-name>/README.md` linking every page (see `docs/ha-bambulab/README.md` for the format), noting what's covered and, per the topic-scope checkpoint, what was explicitly left out of this pass. Add or update the row for this repo in `references/README.md`'s table with the pinned commit/tag and a one-line description of what it contributes.

### 9. Checkpoint: commit

Don't commit automatically. Show the user `git status` (staged file list) and ask whether to commit, and on which branch — the project's convention so far has been a `develop` branch rather than committing straight to `main` (see project memory / prior session), but confirm rather than assuming it still holds.

## After ingesting a second (or later) repo

Once more than one repo's docs exist, resist the urge to start merging them — that's explicitly a separate future stage per the project's stated plan. If the user asks for the comparison/unification step, that's a different task, not an extension of this skill.
