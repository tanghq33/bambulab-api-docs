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
| [`OpenBambuAPI`](./OpenBambuAPI) | [Doridian/OpenBambuAPI](https://github.com/Doridian/OpenBambuAPI) | no tags; commit `5fc53ba6` | A community-maintained documentation repo (not client code) covering ground `ha-bambulab` doesn't: the cloud HTTP API (login, MakerWorld/design-services, undocumented microservices), the post-Jan-2025 X.509 certificate MQTT-signing requirement, cloud video relay (TUTK/Kalay), a second LAN file-transfer channel (port 6000), and custom G-code macros/M-commands, plus its own pass at local MQTT connection/commands. Licensed GFDL-1.3 (copyleft for documents) — see licensing note in `../docs/OpenBambuAPI/README.md`. `local-printer-api.md` (a third-party community REST layer, not Bambu's own protocol) was deliberately excluded. Documented in [`../docs/OpenBambuAPI/`](../docs/OpenBambuAPI/). |
