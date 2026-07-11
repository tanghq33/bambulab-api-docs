# Unified Bambu Lab Printer API Reference

This is the complete, merged documentation of Bambu Lab's printer and cloud API, combining
everything learned from the three vendored reverse-engineering references:

- [`ha-bambulab`](../ha-bambulab/) (a Home Assistant integration's `pybambu` client) — deepest on local-MQTT connection handling and state schema, plus the printer capability matrix and HMS/print-error text database.
- [`bambulabs_api`](../bambulabs_api/) (a standalone Python client library) — the filament/material catalog, nozzle-type/diameter enums, and real client-implementation gotchas.
- [`OpenBambuAPI`](../OpenBambuAPI/) (a community documentation repo) — the only source covering the cloud HTTP API, the X.509 command-signing security model, cloud video relay, G-code macros, and the broadest local-MQTT command catalog.

**This is the primary reference going forward.** The three per-repo folders linked above remain in place as a provenance/traceability layer — every page here cites back to the specific per-repo doc(s) (and, transitively, the exact `references/<repo>/...` source file) it was merged or carried forward from, in its `## Source` section.

## Known discrepancies

Read [`known-discrepancies.md`](./known-discrepancies.md) first if you're implementing a client. The three references reverse-engineered the same printers independently and disagree on a handful of specifics — fan-speed field units, local TLS validation strategy, MQTT QoS for stop/pause/resume, `sequence_id` handling, and the connect-time handshake shape. Each is recorded as an open question with every source's claim cited, not silently resolved.

## Local MQTT

- [`local-mqtt/connection.md`](./local-mqtt/connection.md) — connection/auth handshake (LAN and cloud broker), topics, TLS, reconnect/watchdog behavior.
- [`local-mqtt/commands-print-and-upgrade.md`](./local-mqtt/commands-print-and-upgrade.md) — firmware upgrade commands and all `print.*` commands (stop/pause/resume, AMS filament ops, gcode/project file start, calibration).
- [`local-mqtt/commands-ams-system-camera.md`](./local-mqtt/commands-ams-system-camera.md) — AMS mapping, `skip_objects`/`print_option`, `system.*`, `camera.*`, `xcam.*`, temperature/fan/light commands.
- [`local-mqtt/print-stages.md`](./local-mqtt/print-stages.md) — the numeric `stg_cur` print-stage ID table.
- [`local-mqtt/unsolicited-reports.md`](./local-mqtt/unsolicited-reports.md) — reports pushed without a matching request: `push_status` cadence and `mc_print.push_info` variants.
- `local-mqtt/state-schema/` — the full inbound state/status payload, by object:
  - [`overview.md`](./local-mqtt/state-schema/overview.md) — start here; how the payload is assembled and requested.
  - [`device-and-system.md`](./local-mqtt/state-schema/device-and-system.md) — `Device`, `Info`, `Upgrade`, `HomeFlag`, `ExtruderTool`, `Extruder`, `online`.
  - [`print-job.md`](./local-mqtt/state-schema/print-job.md) — `PrintJob`, `Speed`, `StageAction`, `upload`.
  - [`temperature-fans-lights.md`](./local-mqtt/state-schema/temperature-fans-lights.md) — `Temperature`, `Fans` (⚠ unit discrepancy), `Lights`, `Hotend`/`HotendRack`.
  - [`ams.md`](./local-mqtt/state-schema/ams.md) — `AMSList`, `AMSInstance`, `AMSTray`, `ExternalSpool`.
  - [`camera-images.md`](./local-mqtt/state-schema/camera-images.md) — `Camera`, `ChamberImage`, `CoverImage`, `PickImage`, `xcam` AI feature flags.
  - [`hms-and-errors.md`](./local-mqtt/state-schema/hms-and-errors.md) — `HMSList`, `HMSNotification`, `PrintError` wire fields.

## Cloud HTTP API

- [`cloud-http/auth-and-account.md`](./cloud-http/auth-and-account.md) — base URL/auth, login flows, messages, tasks, tickets, token refresh.
- [`cloud-http/device-and-slicer-config.md`](./cloud-http/device-and-slicer-config.md) — account preference (source of the cloud MQTT user ID), slicer resource/settings, device bind/info/version, notifications, print status.
- [`cloud-http/project-and-tasks.md`](./cloud-http/project-and-tasks.md) — profile, project list/detail, task detail, the `ttcode` camera-credential endpoint.
- [`cloud-http/undocumented-endpoints.md`](./cloud-http/undocumented-endpoints.md) — reverse-engineered microservice stubs (15 services) from the Bambu Handy APK.
- [`cloud-http/infrastructure.md`](./cloud-http/infrastructure.md) — API environments, MQTT broker addresses, internal portals, support/store domains, feature flags.
- [`cloud-http/makerworld-api.md`](./cloud-http/makerworld-api.md) — MakerWorld/design-services API, plus the print-from-MakerWorld workflow.

## Security & Auth

- [`security/tls.md`](./security/tls.md) — certificate validation for cloud vs. local (printer) connections.
- [`security/x509-certificate-auth.md`](./security/x509-certificate-auth.md) — the post-January-2025 requirement to sign local MQTT commands with a per-device X.509 certificate.
- [`security/client-plugin-internals.md`](./security/client-plugin-internals.md) — static constants in the BambuStudio network plugin (debug-log encryption, signed-studio gate).

## Camera & Video

- [`camera-and-video/camera-protocol.md`](./camera-and-video/camera-protocol.md) — the port-6000 binary JPEG chamber-image stream (A1/P1-class printers).
- [`camera-and-video/rtsp-video.md`](./camera-and-video/rtsp-video.md) — X1/P2S/H2-series RTSPS video.
- [`camera-and-video/cloud-relay-video.md`](./camera-and-video/cloud-relay-video.md) — off-LAN video via the `bambu:///` scheme and TUTK/Kalay P2P.
- [`camera-and-video/file-tunnel.md`](./camera-and-video/file-tunnel.md) — the distinct JSON-framed file-transfer protocol some models run on port 6000 instead of the JPEG stream.
- [`camera-and-video/ftp-access.md`](./camera-and-video/ftp-access.md) — implicit FTPS (port 990) file access.

## G-code

- [`gcode/gcode-macros.md`](./gcode/gcode-macros.md) — print-file header blocks, named macros, and custom G/M/T-codes the firmware understands.

## Printer Models & HMS

- [`printer-models/capability-matrix.md`](./printer-models/capability-matrix.md) — supported models × feature-flag matrix, nozzle types/diameters, firmware-version gating.
- [`printer-models/hms-error-codes.md`](./printer-models/hms-error-codes.md) — the HMS/print-error human-readable text database.

## Filament & AMS

- [`filament-and-ams/material-catalog.md`](./filament-and-ams/material-catalog.md) — the 50-preset filament/material catalog and the `AMSHub`/`FilamentTray` convenience layer above the raw AMS wire schema.

## Scope note

`bambulabs_api`'s `python-client/printer-api.md` (its high-level `Printer` facade class — method names like `start_print()`) is deliberately **not** carried into this unified reference: it documents one specific third-party library's API surface, not the printer's own protocol. See [`../bambulabs_api/python-client/printer-api.md`](../bambulabs_api/python-client/printer-api.md) if you want that SDK-level view.
