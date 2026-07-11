# bambulabs_api

Documentation extracted from [BambuTools/bambulabs_api](https://github.com/BambuTools/bambulabs_api), vendored at [`references/bambulabs_api`](../../references/bambulabs_api) (pinned at tag `2.6.6`, commit `5bd1e84a9b0c21ab7cdfdccac9dab43994319b0d`). This is a standalone, MIT-licensed Python client library (published to PyPI as `bambulabs_api`) for controlling Bambu Lab printers over the local LAN — not a Home Assistant integration or a docs-only repo like the other two references.

See [`../README.md`](../README.md) for the overall documentation conventions (per-repo layout, source annotation, licensing approach). This pass covers the full local MQTT client (connection, commands, state), the filament/AMS material catalog, printer-model/firmware info, the camera and FTP protocols, and the high-level `Printer` facade class. There is no cloud API surface in this repo (it's LAN-only), no HMS error-code text database, and no captured real-world JSON fixture files (only small inline test payloads) — unlike `ha-bambulab`.

## Local MQTT

- [`local-mqtt/connection.md`](./local-mqtt/connection.md) — connection setup, TLS (no certificate validation), topics, connect handshake, `manual_update` state-merge logic.
- [`local-mqtt/commands.md`](./local-mqtt/commands.md) — full outbound command/payload reference (print control, temperatures, fans, filament/AMS, calibration, firmware, gcode).
- [`local-mqtt/state-getters.md`](./local-mqtt/state-getters.md) — full inbound state-reading surface, plus the `PrintStatus` (`stg_cur`) and `GcodeState` (`gcode_state`) enums.

## Filament, AMS & Printer Models

- [`filament-and-ams.md`](./filament-and-ams.md) — `AMSFilamentSettings`/`Filament` material catalog (50 presets), `FilamentTray`, `AMS`/`AMSHub`.
- [`printer-models.md`](./printer-models.md) — `PrinterType`, `NozzleType`, `P1FirmwareVersion`, and the firmware-version-gated temperature-command behavior.

## Camera & FTP

- [`camera-and-ftp/camera-protocol.md`](./camera-and-ftp/camera-protocol.md) — custom binary camera-frame protocol (port 6000), distinct from `ha-bambulab`'s chamber-image protocol.
- [`camera-and-ftp/ftp-access.md`](./camera-and-ftp/ftp-access.md) — implicit FTPS file access (port 990).

## Python Client

- [`python-client/printer-api.md`](./python-client/printer-api.md) — the `Printer` facade class: a full method-mapping table from its public API to the underlying MQTT/FTP/camera calls, plus the handful of methods with client-side logic beyond pure delegation.
