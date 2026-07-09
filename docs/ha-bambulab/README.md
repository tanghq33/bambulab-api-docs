# ha-bambulab

Documentation extracted from [greghesp/ha-bambulab](https://github.com/greghesp/ha-bambulab), vendored at [`references/ha-bambulab`](../../references/ha-bambulab) (pinned at tag `v2.2.23-beta3`, commit `f7e52909949822b76bcd9b7c95cd55c421510aa8`). This is a Home Assistant integration whose bundled `pybambu` package is a self-contained, reverse-engineered client for Bambu Lab's local LAN printer protocol.

See [`../README.md`](../README.md) for the overall documentation conventions (per-repo layout, source annotation, licensing approach). This pass covers local MQTT, camera/FTP, and printer model/HMS topics; the cloud REST API (login/2FA, cloud endpoints in `bambu_cloud.py`) is out of scope here.

## Local MQTT

- [`local-mqtt/connection.md`](./local-mqtt/connection.md) — connection/auth handshake, topics, TLS certs, watchdog/reconnect.
- [`local-mqtt/commands.md`](./local-mqtt/commands.md) — full MQTT command/payload reference.
- [`local-mqtt/print-stages.md`](./local-mqtt/print-stages.md) — numeric print-stage ID table.
- [`local-mqtt/state-schema/overview.md`](./local-mqtt/state-schema/overview.md) — how MQTT payloads become printer state; start here for the schema.
  - [`device-and-system.md`](./local-mqtt/state-schema/device-and-system.md) — `Device`, `Info`, `Upgrade`, `HomeFlag`, `ExtruderTool`, `Extruder`.
  - [`print-job.md`](./local-mqtt/state-schema/print-job.md) — `PrintJob`, `Speed`, `StageAction`.
  - [`temperature-fans-lights.md`](./local-mqtt/state-schema/temperature-fans-lights.md) — `Temperature`, `Fans`, `Lights`, `Hotend`/`HotendRack`.
  - [`ams.md`](./local-mqtt/state-schema/ams.md) — `AMSList`, `AMSInstance`, `AMSTray`, `ExternalSpool`.
  - [`camera-images.md`](./local-mqtt/state-schema/camera-images.md) — `Camera`, `ChamberImage`, `CoverImage`, `PickImage`.
  - [`hms-and-errors.md`](./local-mqtt/state-schema/hms-and-errors.md) — `HMSList`, `HMSNotification`, `PrintError`.

## Camera & FTP

- [`camera-and-ftp/camera-protocol.md`](./camera-and-ftp/camera-protocol.md) — binary chamber-image protocol (port 6000) and RTSPS (port 322).
- [`camera-and-ftp/ftp-access.md`](./camera-and-ftp/ftp-access.md) — implicit FTPS file access (port 990).

## Printer Models & HMS

- [`printer-models/capability-matrix.md`](./printer-models/capability-matrix.md) — supported printer models × feature-flag matrix.
- [`printer-models/hms-error-codes.md`](./printer-models/hms-error-codes.md) — HMS error-code text database format and sample codes.
