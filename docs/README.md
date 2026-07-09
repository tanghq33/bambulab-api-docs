# Documentation

This folder holds documentation of Bambu Lab's printer API, extracted from the reverse-engineering reference projects vendored under [`../references/`](../references/).

## Layout: one folder per reference repo

Each reference repo gets its own folder here (e.g. `docs/ha-bambulab/`), mirroring its name under `references/`. Within a repo's folder, docs are organized by API topic (local MQTT, camera/FTP, printer models, etc.) using a consistent set of topic paths across repos — for example every repo's docs will have a `local-mqtt/commands.md` if that repo documents MQTT commands.

**This is intentionally a pre-comparison stage.** We are not merging information across repos yet. Each repo's folder is a faithful, standalone documentation of what that specific reference project's source code reveals about the printer API — including any quirks, gaps, or model-specific differences it happens to cover. A future stage will diff and compare the per-repo doc sets against each other and produce a single unified/final documentation set (which will likely supersede these per-repo folders — e.g. into a `docs/unified/` folder or the eventual Docusaurus content root).

## Source annotation

Every doc page ends with a "Source" section citing the exact file path(s) (and relevant function/class names) under `references/<repo>/...` it was derived from, so any claim here can be traced back and re-verified against the actual source. Where a reference repo includes captured real-world payloads (e.g. `pybambu/tests/*.json`), pages cross-check documented schemas against those samples.

## Licensing approach

Some reference repos (e.g. `ha-bambulab`) have no LICENSE file, meaning all-rights-reserved by default. Docs in this repo describe *observed protocol behavior* in our own words — tables, schemas, prose explanations — rather than reproducing source code verbatim. Short illustrative snippets (a single JSON command payload, an MQTT topic string) may be quoted directly since they represent the protocol/wire format itself (a fact, not the reference project's original expression), but multi-function source code is never copied wholesale.
