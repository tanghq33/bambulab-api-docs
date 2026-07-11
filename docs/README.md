# Documentation

This folder holds documentation of Bambu Lab's printer API, extracted from the reverse-engineering reference projects vendored under [`../references/`](../references/).

## Start here: [`docs/unified/`](./unified/)

[`docs/unified/`](./unified/) is the complete, merged API reference and the primary entry point — it combines everything learned across all three per-repo doc sets below into one non-duplicated set of pages organized by topic (local MQTT, cloud HTTP, security, camera/video, G-code, printer models, filament/AMS), with genuine cross-source conflicts called out explicitly in [`docs/unified/known-discrepancies.md`](./unified/known-discrepancies.md) rather than silently resolved.

## Layout: one folder per reference repo (provenance layer)

Each reference repo also keeps its own folder here (e.g. `docs/ha-bambulab/`), mirroring its name under `references/`. Within a repo's folder, docs are organized by API topic (local MQTT, camera/FTP, printer models, etc.) using a consistent set of topic paths across repos — for example every repo's docs will have a `local-mqtt/commands.md` if that repo documents MQTT commands.

These per-repo folders are a **faithful, standalone documentation of what that specific reference project's source code reveals** about the printer API — including any quirks, gaps, or model-specific differences it happens to cover — kept in place as a traceability layer now that `docs/unified/` exists. Every page in `docs/unified/` cites back to the specific per-repo doc(s) it was merged or carried forward from in its `## Source` section, so any claim in the unified docs can be traced to a single source's reading of the code, and from there to the exact `references/<repo>/...` file.

## Source annotation

Every doc page ends with a "Source" section citing the exact file path(s) (and relevant function/class names) under `references/<repo>/...` it was derived from, so any claim here can be traced back and re-verified against the actual source. Where a reference repo includes captured real-world payloads (e.g. `pybambu/tests/*.json`), pages cross-check documented schemas against those samples.

## Licensing approach

Some reference repos (e.g. `ha-bambulab`) have no LICENSE file, meaning all-rights-reserved by default. Docs in this repo describe *observed protocol behavior* in our own words — tables, schemas, prose explanations — rather than reproducing source code verbatim. Short illustrative snippets (a single JSON command payload, an MQTT topic string) may be quoted directly since they represent the protocol/wire format itself (a fact, not the reference project's original expression), but multi-function source code is never copied wholesale.
