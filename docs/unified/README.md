---
slug: /
---

# Bambu Lab Printer API Reference

Documentation of Bambu Lab's printer and cloud API: the local MQTT interface, the cloud HTTP API,
camera/video streaming, security/auth, G-code, printer models, and the filament/AMS system.

## Before you start

Read [Caveats and Uncertain Behavior](./caveats.md) if you're implementing a client — it lists the
handful of fields and behaviors that aren't fully confirmed and may vary by firmware or printer
model.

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
  - [`temperature-fans-lights.md`](./local-mqtt/state-schema/temperature-fans-lights.md) — `Temperature`, `Fans`, `Lights`, `Hotend`/`HotendRack`.
  - [`ams.md`](./local-mqtt/state-schema/ams.md) — `AMSList`, `AMSInstance`, `AMSTray`, `ExternalSpool`.
  - [`camera-images.md`](./local-mqtt/state-schema/camera-images.md) — `Camera`, `ChamberImage`, `CoverImage`, `PickImage`, `xcam` AI feature flags.
  - [`hms-and-errors.md`](./local-mqtt/state-schema/hms-and-errors.md) — `HMSList`, `HMSNotification`, `PrintError` wire fields.

## Cloud HTTP API

- [`cloud-http/auth-and-account.md`](./cloud-http/auth-and-account.md) — base URL/auth, login flows, messages, tasks, tickets, token refresh.
- [`cloud-http/device-and-slicer-config.md`](./cloud-http/device-and-slicer-config.md) — account preference (source of the cloud MQTT user ID), slicer resource/settings, device bind/info/version, notifications, print status.
- [`cloud-http/project-and-tasks.md`](./cloud-http/project-and-tasks.md) — profile, project list/detail, task detail, the `ttcode` camera-credential endpoint.
- [`cloud-http/undocumented-endpoints.md`](./cloud-http/undocumented-endpoints.md) — undocumented microservice stubs (15 services) used by the mobile app.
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
