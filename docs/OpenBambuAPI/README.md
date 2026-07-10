# OpenBambuAPI

Documentation extracted from [Doridian/OpenBambuAPI](https://github.com/Doridian/OpenBambuAPI), vendored at [`references/OpenBambuAPI`](../../references/OpenBambuAPI) (no upstream tags; pinned at commit `5fc53ba61c7eebbe5f78ebdf83dac840f2761cf5`). Unlike `ha-bambulab` (reverse-engineered *client code*), this reference is itself a community-maintained **documentation repository** describing Bambu Lab's cloud and local printer protocols directly.

See [`../README.md`](../README.md) for the overall documentation conventions (per-repo layout, source annotation, licensing approach).

## Licensing note

The upstream repo is licensed under **GFDL-1.3** (GNU Free Documentation License), a copyleft license for documents — stronger than the all-rights-reserved default applied to `ha-bambulab`. To avoid inheriting GFDL obligations (license/history-section propagation) into this repo's docs, every page here was written by rephrasing the source's explanations in original words. Only wire-format facts — JSON key names, URLs, byte offsets, command/error strings — are reproduced directly, since those represent the protocol itself rather than the source authors' literary expression.

## Scope of this pass

This pass covers everything in the upstream repo **except**:
- `local-printer-api.md` — deliberately excluded. It documents a *different, third-party* community project's REST API (`bambu-printer-manager` by Synman) layered on top of MQTT, not a protocol Bambu Lab's printers or cloud services expose themselves. Revisit only if that community layer becomes independently relevant.

Everything else — local MQTT (connection + full command/state reference), the cloud HTTP API, MakerWorld, TLS/X.509 auth, camera/video, FTP/file-tunnel, and G-code macros — is documented below.

## Local MQTT

- [`local-mqtt/connection.md`](./local-mqtt/connection.md) — cloud & local broker connection details, topics, request/report envelope, `info.get_version`.
- [`local-mqtt/state-schema/push-status.md`](./local-mqtt/state-schema/push-status.md) — full field reference for `pushing.pushall` / the `print.push_status` state payload (AMS, trays, upgrade state, xcam, etc.).
- [`local-mqtt/commands-upgrade-and-print.md`](./local-mqtt/commands-upgrade-and-print.md) — firmware upgrade commands and all `print.*` commands (stop/pause/resume, AMS filament ops, gcode/project file start, calibration).
- [`local-mqtt/commands-ams-system-camera.md`](./local-mqtt/commands-ams-system-camera.md) — AMS mapping concept, `print.skip_objects`/`print.print_option`, `system.*`, `camera.*`, `xcam.*` commands.
- [`local-mqtt/unsolicited-reports.md`](./local-mqtt/unsolicited-reports.md) — reports pushed without a matching request: `print.push_status` cadence and `mc_print.push_info` message variants.

## Cloud HTTP API

- [`cloud-http/auth-and-account.md`](./cloud-http/auth-and-account.md) — base URL/auth, login (password & verification-code flows), messages, tasks, tickets, token refresh.
- [`cloud-http/device-and-slicer-config.md`](./cloud-http/device-and-slicer-config.md) — user preference (source of the cloud MQTT user ID), slicer resource/settings, device bind/info/version, notifications, print status.
- [`cloud-http/project-and-tasks.md`](./cloud-http/project-and-tasks.md) — profile, project list/detail, task detail, the `ttcode` camera-credential endpoint.
- [`cloud-http/undocumented-endpoints.md`](./cloud-http/undocumented-endpoints.md) — reverse-engineered microservice stubs (15 services) recovered from the Bambu Handy APK.
- [`cloud-http/infrastructure.md`](./cloud-http/infrastructure.md) — API environments, MQTT broker addresses, internal portals, support/store domains, feature flags.
- [`cloud-http/makerworld-api.md`](./cloud-http/makerworld-api.md) — MakerWorld/design-services API across all its microservices, plus the print-from-MakerWorld workflow.

## Security & Auth

- [`security/tls.md`](./security/tls.md) — certificate validation for cloud vs. local (printer) connections.
- [`security/x509-certificate-auth.md`](./security/x509-certificate-auth.md) — the post-January-2025 firmware requirement to sign local MQTT commands with a per-device X.509 certificate: cert exchange flow, envelope/signing construction, per-command-class auth requirements, the `gcode_line` `param_enc` transform, and the filament ID table.
- [`security/client-plugin-internals.md`](./security/client-plugin-internals.md) — static constants baked into the BambuStudio network plugin (debug-log encryption, signed-studio verification gate).

## Camera & Video

- [`camera-and-video/rtsp-video.md`](./camera-and-video/rtsp-video.md) — X1/P2S RTSPS, H2-series behavior, and the A1/P1 direct-JPEG-over-TCP protocol.
- [`camera-and-video/cloud-relay-video.md`](./camera-and-video/cloud-relay-video.md) — the `bambu:///` URL-scheme dispatch table for off-LAN video, including the TUTK/Kalay P2P call sequence.
- [`camera-and-video/ftp-and-file-tunnel.md`](./camera-and-video/ftp-and-file-tunnel.md) — FTPS (port 990) and the distinct TCP-6000 LAN file-tunnel protocol.

## G-code

- [`gcode-macros.md`](./gcode-macros.md) — print-file header blocks, named macros (AMS load/unload, axis moves), and custom G/M/T-codes the firmware understands.
