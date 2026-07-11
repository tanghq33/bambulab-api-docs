# State Schema Overview

This page is an index into the local-MQTT inbound state schema — the printer's `report`-topic
telemetry, the single largest and most detail-dense part of the local MQTT protocol. Nearly every
other page in this folder (temperatures, fans, lights, AMS, print job progress, HMS errors, camera
state, etc.) is really describing one slice of this same payload. Field-by-field tables for each
sub-object live in the sibling pages linked at the bottom.

## How MQTT payloads become printer state

The printer publishes to the local MQTT topic `device/<serial>/report`. Every message on that
topic is JSON and is interpreted based on which top-level key is present:

| Top-level JSON key | Contains | Purpose |
|---|---|---|
| `print` | The recurring printer/print-job state report | This is the bulk of the schema. |
| `info` (with `info.command == "get_version"`) | Firmware/module version info | Sent in response to a `get_version` request. |
| `system` (with a `system.command`) | Echoes of system-level commands a client issued | Used, for example, to observe heatbed-light state via `ledctrl` command echoes. |
| `event` | Bambu Cloud MQTT bridge connectivity events (`client.connected` / `client.disconnected`) | Connectivity bookkeeping only; not device state. |

Relative to the raw MQTT message, the JSON is nested as `<message>.print.*`, `<message>.info.*`,
`<message>.system.*`. `report.print.device.*` is a further-nested block (`device.nozzle`,
`device.extruder`, `device.airduct`, `device.bed`, `device.ctc`, `device.ext_tool`, ...) used by
newer firmware (H2-series/X2-series/dual-nozzle machines) to report values that older
single-nozzle firmware reports as flat keys directly under `print` (e.g. `nozzle_diameter`,
`bed_temper`, `chamber_temper`). Where a field exists in both locations, read the nested
`device.*` value first and fall back to the flat key if it's absent.

## The report envelope

Besides the fields owned by each sub-object documented on the sibling pages, every `print` report
also carries two generic envelope fields, matching the generic request/report shape used
throughout the local MQTT protocol:

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `command` | string | `"push_status"` | Identifies this report as a full/partial state push (as opposed to a reply to some other command family). |
| `sequence_id` | string | `"2021"` | Report sequence counter — the printer's own internal push counter, not an echo of a client-supplied value, since periodic pushes aren't 1:1 request/response exchanges. |

## Requesting a full dump: `pushing.pushall`

A client requests a complete state dump by publishing a `pushing` command with `command:
"pushall"`:

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| Outer key | — | `"pushing"` | Command family for push-status control commands. |
| `sequence_id` | string | `"0"` | Request correlation ID, per the generic envelope. |
| `command` | string | `"pushall"` | Asks the printer to emit one complete state object, not just an incremental delta. |
| `version` | integer | `1` | Protocol/schema version number for the `pushall` request itself. |
| `push_target` | integer | `1` | Selects which internal push channel/target should be (re)triggered. |

```json
{
    "pushing": {
        "sequence_id": "0",
        "command": "pushall",
        "version": 1,
        "push_target": 1
    }
}
```

### X1 vs. P1 behavior, and rate limiting

The X1 series always transmits its **entire** state object on every periodic push, so issuing
`pushall` against an X1 printer is redundant — a client already has full state from ordinary
telemetry. The P1 series, by contrast, normally sends only the fields that changed since its last
push (a delta), so `pushall` is the only way to guarantee a P1-family printer reports every field
at least once (e.g. right after a client connects and has no prior state to merge deltas into).

Because the P1P's control hardware is comparatively limited, repeatedly forcing a full dump can
introduce noticeable lag. As a rule of thumb, do not send `pushall` to a P1P more often than once
every 5 minutes.

On (re)connect, issue both a `get_version` request and a `pushall` request to obtain a complete
initial state snapshot.

## Full dump ("pushall") vs incremental delta updates

The printer sends the **same message shape** (`report.print`) for both a full state dump and a
partial/incremental update — there is no explicit "full" vs "delta" envelope field to key off of,
aside from the combination of `command == "push_status"` and `msg == 0`, which identifies the
response to an initial `pushall` request specifically.

Every field in a `print` report should be merged with "keep old value if key absent" semantics: a
key missing from a given message means that field is unchanged, not reset. This is what makes
incremental merging safe — client-side state should be treated as a running accumulator, not
something rebuilt from scratch on every message.

A client can be considered to have a complete picture of printer state once it has received both a
full `print` state push and a full `get_version` response at least once since connecting. If no
message has been received from the printer for 60 seconds, treat the connection as stale/offline
and re-issue a push request to prompt the printer to resume sending its normal delta stream.

## State object composition — field index

The overall printer state (built from the merged `print`/`info`/`system` reports) is organized
into the following sub-objects:

| Sub-object | One-line purpose | Documented in |
|---|---|---|
| `temperature` | Bed/chamber/nozzle current & target temperatures. | [temperature-fans-lights.md](./temperature-fans-lights.md) |
| `lights` | Chamber light(s), heatbed light, work light on/off/flashing state. | [temperature-fans-lights.md](./temperature-fans-lights.md) |
| `info` | Device identity (serial, model, firmware/hw versions), network, nozzle config, online status, door sensor, air-duct mode. | [device-and-system.md](./device-and-system.md) |
| `upgrade` | Firmware upgrade/OTA progress and available-version state. | [device-and-system.md](./device-and-system.md) |
| `print_job` | Current print job: gcode state, progress %, remaining time, file/task identifiers, layer counts, thumbnails. | [print-job.md](./print-job.md) |
| `fans` | Aux/chamber/cooling/heatbreak/secondary-aux fan speeds (raw + percentage), with user-override tracking. | [temperature-fans-lights.md](./temperature-fans-lights.md) |
| `speed` | Active print speed profile (Silent/Standard/Sport/Ludicrous) and its modifier %. | [print-job.md](./print-job.md) |
| `stage` | Human-readable "what stage of printing is happening right now" derived from `stg_cur`/`print_type`. | [print-job.md](./print-job.md) |
| `ams` | All connected AMS units, their trays/filaments, humidity, temperature. | [ams.md](./ams.md) |
| `external_spool` | The non-AMS "vt_tray" external spool slot(s) (index 0 and 1, dual-nozzle printers have two). | [ams.md](./ams.md) |
| `hms` | Active HMS (Health Management System) error/warning codes. | [hms-and-errors.md](./hms-and-errors.md) |
| `print_error` | Current print-blocking error code, if any. | [hms-and-errors.md](./hms-and-errors.md) |
| `camera` | RTSP/timelapse/recording camera settings reported by the printer (`ipcam` block). | [camera-images.md](./camera-images.md) |
| `home_flag` | Bit-flag decode of the `home_flag` integer: axis-homed state, SD card status, 220V, door-open (X1 family), etc. | [device-and-system.md](./device-and-system.md) |
| `extruder` | Which nozzle (of a dual-nozzle printer) is currently active. | [device-and-system.md](./device-and-system.md) |
| `extruder_tool` | Which tool head (laser/cutter/none) is mounted, for tool-changer-capable printers. | [device-and-system.md](./device-and-system.md) |
| `hotend_rack` | State of the Vortek tool-changer hotend rack (H2C). | [temperature-fans-lights.md](./temperature-fans-lights.md) |
| `chamber_image` | Latest JPEG frame from the local chamber-camera TCP feed (A1/A2/P1 image-only cameras). | [camera-images.md](./camera-images.md) |
| `cover_image` | Print job cover/preview image, fetched via cloud API or FTP. | [camera-images.md](./camera-images.md) |
| `pick_image` | Object "pick" image (AI pick/exception UI) fetched via FTP. | [camera-images.md](./camera-images.md) |
| `print_fun` | Decodes the `print.fun` hex bitfield; used to detect whether MQTT command signing/encryption is required. | [device-and-system.md](./device-and-system.md) |

Also part of the top-level `print` report, but documented separately since they aren't
per-component sub-objects: `online` (auxiliary-subsystem connectivity — see
[device-and-system.md](./device-and-system.md)) and `upload` (file upload progress — see
[print-job.md](./print-job.md)). `xcam` (camera-assisted monitoring/vision-subsystem
configuration) is documented in [camera-images.md](./camera-images.md).

## See also

- [`device-and-system.md`](./device-and-system.md) — device identity, firmware/upgrade state, home-flag bits, extruder/tool-head state, plus the `online` object.
- [`print-job.md`](./print-job.md) — print job progress, print stage, speed profile, plus the `upload` object.
- [`temperature-fans-lights.md`](./temperature-fans-lights.md) — temperatures, fans, lights, hotend rack.
- [`ams.md`](./ams.md) — AMS units, trays, external spools.
- [`camera-images.md`](./camera-images.md) — camera configuration, vision-feature flags, image buffers.
- [`hms-and-errors.md`](./hms-and-errors.md) — HMS notifications and print-error codes.
