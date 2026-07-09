# References

This folder vendors third-party reverse-engineering projects as git submodules — one folder per repo. These are read-only source material: we study them to write our own documentation in `../docs/`, we do not modify them.

Each submodule is pinned to a specific commit/tag at the time it was added. To update a reference to a newer upstream commit:

```
cd references/<repo>
git fetch
git checkout <new-commit-or-tag>
cd ../..
git add references/<repo>
git commit -m "chore: bump <repo> reference"
```

## Repos

| Folder | Upstream | Pinned at | Contributes |
|---|---|---|---|
| [`ha-bambulab`](./ha-bambulab) | [greghesp/ha-bambulab](https://github.com/greghesp/ha-bambulab) | `v2.2.23-beta3` (`f7e52909`) | Home Assistant integration with a self-contained reverse-engineered client (`pybambu`): local LAN MQTT protocol (connection, commands, full state schema), camera (binary chamber-image protocol + RTSP), FTP file access, printer model/feature capability matrix, HMS error code database. No LICENSE file in the upstream repo (all-rights-reserved by default) — see licensing note in `../docs/README.md`. Documented in [`../docs/ha-bambulab/`](../docs/ha-bambulab/). |
