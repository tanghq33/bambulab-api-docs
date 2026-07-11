# State Schema Overview

This page is an index into the local-MQTT inbound state schema — the printer's `report`-topic
telemetry, the single largest and most detail-dense part of the local MQTT protocol. Nearly every
other page in this folder (temperatures, fans, lights, AMS, print job progress, HMS errors, camera
state, etc.) is really describing one slice of this same payload. Field-by-field tables for each
sub-model live in the sibling pages linked at the bottom.

Two independent reverse-engineering efforts back this page: `ha-bambulab`'s bundled MQTT client,
**pybambu**, models the payload as an in-memory `Device` object built from ~20 typed sub-models
(the deeper, dataclass-level breakdown this folder is primarily organized around); OpenBambuAPI's
`push-status.md` documents the same payload as a flatter field-by-field enumeration of the raw wire
JSON, including a few top-level objects (`upload`, `online`, and the `pushing.pushall` request
shape itself) that pybambu's model does not surface as first-class fields. Both descriptions are
merged below.

## How MQTT payloads become a `Device`

The printer publishes to the local MQTT topic `device/<serial>/report`. `BambuClient.on_message` (`references/ha-bambulab/custom_components/bambu_lab/pybambu/bambu_client.py`, lines 585-634) receives every message on that topic, JSON-decodes it, and dispatches based on which top-level key is present:

| Top-level JSON key | Dispatched to | Purpose |
|---|---|---|
| `print` | `Device.print_update(data=json_data["print"])` | The recurring printer/print-job state report. This is the bulk of the schema. |
| `info` (with `info.command == "get_version"`) | `Device.info_update(data=json_data["info"])` | Firmware/module version info, returned in response to a `get_version` request. |
| `system` (with a `system.command`) | `Device.observe_system_command(data=json_data["system"])` | Echoes of system-level commands the client itself issued (currently only used to infer heatbed-light state from `ledctrl` echoes). |
| `event` | Not forwarded to `Device` at all | Bambu Cloud MQTT bridge connectivity events (`client.connected` / `client.disconnected`), used only to trigger client-side reconnect bookkeeping. |

So, relative to the raw MQTT message, the JSON is nested as `<message>.print.*`, `<message>.info.*`, `<message>.system.*` — every sub-model's `print_update(data)` receives the **contents of `print`** directly (not the outer envelope), i.e. calls like `data.get("gcode_state")`, `data.get("ams")`, `data.get("device")` inside the sub-models are reading `report.print.gcode_state`, `report.print.ams`, `report.print.device`, etc. `report.print.device.*` is itself a further-nested block (`device.nozzle`, `device.extruder`, `device.airduct`, `device.bed`, `device.ctc`, `device.ext_tool`, ...) used by newer firmware (H2-series/X2-series/dual-nozzle machines) to report values that older single-nozzle firmware reports as flat keys directly under `print` (e.g. `nozzle_diameter`, `bed_temper`, `chamber_temper`). Most sub-models therefore check the new nested `device.*` location first and fall back to the old flat key if it's absent — see `Temperature.print_update` and `Info.print_update` for examples of this dual-path parsing.

The captured test fixtures in `pybambu/tests/*.json` store the payload bodies keyed by scenario name — e.g. `P1P.json` has top-level keys `push_all` and `get_version`, where `push_all` is exactly the object that would appear at `report.print` in a live MQTT message, and `get_version` is exactly the object that would appear at `report.info`.

## The report envelope

Besides the fields owned by each sub-model documented on the sibling pages, every `print` report
also carries two generic envelope fields, matching the generic request/report shape used
throughout the local MQTT protocol:

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `command` | string | `"push_status"` | Identifies this report as a full/partial state push (as opposed to a reply to some other command family). |
| `sequence_id` | string | `"2021"` | Report sequence counter. Unlike a direct command reply, this is the printer's own internal push counter rather than an echo of a client-supplied value, since `pushall`/periodic pushes aren't 1:1 request/response exchanges. |

## Requesting a full dump: `pushing.pushall`

A client requests a complete state dump by publishing a `pushing` command with `command: "pushall"`:

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| Outer key | — | `"pushing"` | Command family for push-status control commands. |
| `sequence_id` | string | `"0"` | Request correlation ID, per the generic envelope. |
| `command` | string | `"pushall"` | Asks the printer to emit one complete state object, not just an incremental delta. |
| `version` | integer | `1` | A protocol/schema version number for the `pushall` request itself. |
| `push_target` | integer | `1` | Unspecified further in the source beyond appearing alongside `version`; presumably selects which internal push channel/target should be (re)triggered. |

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

The X1 series always transmits its **entire** state object on every periodic push, so issuing `pushall` against an X1 printer is redundant — a client already has full state from ordinary telemetry. The P1 series, by contrast, normally sends only the fields that changed since its last push (a delta), so `pushall` is the only way to guarantee a P1-family printer reports every field at least once (e.g. right after a client connects and has no prior state to merge deltas into).

Because the P1P's control hardware is comparatively limited, repeatedly forcing a full dump can introduce noticeable lag. As a rule of thumb, a client should not send `pushall` to a P1P more often than once every 5 minutes.

This request shape (`pushing.pushall`) is the same one ha-bambulab's `BambuClient.subscribe_and_request_info()` issues on every (re)connect — see below — though pybambu's own request builder does not populate `version`/`push_target` with anything beyond constants; they aren't documented as tunable by that client.

## Full dump ("pushall") vs incremental delta updates

The printer's local MQTT firmware sends the **same message shape** (`report.print`) for both a full state dump and a partial/incremental update — pybambu does not distinguish them structurally. Instead:

- On connect, `BambuClient.subscribe_and_request_info()` (`bambu_client.py` lines 489-492) publishes two commands: `GET_VERSION` (asks for the `info`/module-version block) and `PUSH_ALL` (asks the printer to publish a **complete** `print` state report, as opposed to only the deltas it normally emits as state changes occur).
- Every subsequent `print` message — whether a subsequent full push or, far more commonly, a small incremental update containing only the keys that changed — is fed through the identical `Device.print_update(data)` path. Every sub-model's `print_update` uses `data.get(key, self.current_value)` (default-to-current-value) patterns throughout, so keys absent from a given message simply leave that field unchanged rather than resetting it. This is what makes incremental merging safe: the `Device` object is a running accumulator, not something rebuilt from scratch per message.
- `Device.print_update` (lines 102-133) specifically watches for `data.get("command") == "push_status"` combined with `data.get("msg", 0) == 0` to recognize a **full push** response, and latches it into `self.push_all_data`. Combined with `self.get_version_data` (latched the same way in `info_update` when `data.get("command") == "get_version"`), the property `Device.has_full_printer_data` (line 135-137) reports whether both a full print-state push and a full version dump have been seen at least once — this is used as the "printer/integration is fully initialized" gate elsewhere in the Home Assistant integration. Once both have landed, `BambuClient` fires the `event_printer_ready` callback (see lines 126-131 and 144-150).
- After each `Device.print_update` and `Device.info_update` call, every sub-model's own `print_update`/`info_update` method returns a `bool` indicating whether *its own* fields actually changed value; `Device.print_update` ORs all of these together (though the return value is currently discarded — the code always fires the generic `event_printer_data_update` callback regardless. See lines 102-133).
- A `WatchdogThread` (`bambu_client.py` lines 37-73) tracks how long it has been since any message was received; if 60s pass with nothing, it marks the device offline and re-issues a `START_PUSH` command to prompt the printer to resume sending its normal delta stream.

In short: **there is one message shape, no explicit "full" vs "delta" envelope field to key off of (aside from the `push_status`/`msg==0` combination used only to detect the response to the initial `PUSH_ALL` request)**; the client's resilience to missed/reordered/partial messages comes entirely from every field being merged with "keep old value if key absent" semantics.

## `Device` composition — field index

Every attribute below is set in `Device.__init__` (lines 76-100). Types shown are the sub-model classes pybambu constructs; see [`device-and-system.md`](./device-and-system.md) for full field-by-field detail on `Device` itself plus `Info`, `Upgrade`, `HomeFlag`, `ExtruderTool`, and `Extruder`.

| `Device` field | Sub-model type | One-line purpose | Documented in |
|---|---|---|---|
| `temperature` | `Temperature` | Bed/chamber/nozzle current & target temperatures. | [temperature-fans-lights.md](./temperature-fans-lights.md) |
| `lights` | `Lights` | Chamber light(s), heatbed light, work light on/off/flashing state. | [temperature-fans-lights.md](./temperature-fans-lights.md) |
| `info` | `Info` | Device identity (serial, model, firmware/hw versions), network, nozzle config, online status, door sensor, air-duct mode. | [device-and-system.md](./device-and-system.md) |
| `upgrade` | `Upgrade` | Firmware upgrade/OTA progress and available-version state. | [device-and-system.md](./device-and-system.md) |
| `print_job` | `PrintJob` | Current print job: gcode state, progress %, remaining time, file/task identifiers, layer counts, thumbnails. | [print-job.md](./print-job.md) |
| `fans` | `Fans` | Aux/chamber/cooling/heatbreak/secondary-aux fan speeds (raw + percentage), with user-override tracking. | [temperature-fans-lights.md](./temperature-fans-lights.md) |
| `speed` | `Speed` | Active print speed profile (Silent/Standard/Sport/Ludicrous) and its modifier %. | [print-job.md](./print-job.md) |
| `stage` | `StageAction` | Human-readable "what stage of printing is happening right now" derived from `stg_cur`/`print_type`. | [print-job.md](./print-job.md) |
| `ams` | `AMSList` | All connected AMS units, their trays/filaments, humidity, temperature. | [ams.md](./ams.md) |
| `external_spool` | `list[ExternalSpool]` (2 entries) | The non-AMS "vt_tray" external spool slot(s) (index 0 and 1, dual-nozzle printers have two). | [ams.md](./ams.md) |
| `hms` | `HMSList` | Active HMS (Health Management System) error/warning codes. | [hms-and-errors.md](./hms-and-errors.md) |
| `print_error` | `PrintError` | Current print-blocking error code, if any. | [hms-and-errors.md](./hms-and-errors.md) |
| `camera` | `Camera` | RTSP/timelapse/recording camera settings reported by the printer (`ipcam` block). | [camera-images.md](./camera-images.md) |
| `home_flag` | `HomeFlag` | Bit-flag decode of the `home_flag` integer: axis-homed state, SD card status, 220V, door-open (X1 family), etc. | [device-and-system.md](./device-and-system.md) |
| `extruder` | `Extruder` | Which nozzle (of a dual-nozzle printer) is currently active. | [device-and-system.md](./device-and-system.md) |
| `extruder_tool` | `ExtruderTool` | Which tool head (laser/cutter/none) is mounted, for tool-changer-capable printers. | [device-and-system.md](./device-and-system.md) |
| `hotend_rack` | `HotendRack` | State of the Vortek tool-changer hotend rack (H2C). | [temperature-fans-lights.md](./temperature-fans-lights.md) |
| `push_all_data` | raw `dict` \| `None` | Last full ("pushall") `print` payload received; also used as an "have we seen a full dump yet" sentinel. | (this page, see "Full dump vs delta" above) |
| `get_version_data` | raw `dict` \| `None` | Last full `info`/`get_version` payload received; also used as a readiness sentinel. | (this page, see "Full dump vs delta" above) |
| `chamber_image` | `ChamberImage` | Latest JPEG frame from the local chamber-camera TCP feed (A1/A2/P1 image-only cameras). | [camera-images.md](./camera-images.md) |
| `cover_image` | `CoverImage` | Print job cover/preview image, fetched via Bambu Cloud API or FTP. | [camera-images.md](./camera-images.md) |
| `pick_image` | `PickImage` | Object "pick" image (AI pick/exception UI) fetched via FTP. | [camera-images.md](./camera-images.md) |
| `print_fun` | `PrintFun` | Decodes the `print.fun` hex bitfield; currently only used to detect whether MQTT command signing/encryption is required. | [device-and-system.md](./device-and-system.md) |

Additional computed members on `Device` itself (not populated from JSON, but derived):

| Member | Kind | Meaning |
|---|---|---|
| `has_full_printer_data` | `@property bool` | `True` once both `push_all_data` and `get_version_data` are non-`None`. |
| `is_core_xy` | `@property bool` | `True` unless the device is an A1, A1 Mini, or A2L (those use a different, non-CoreXY, kinematic layout). |
| `supports_feature(feature)` | method | Central capability matrix (camera type, AMS presence, per-model/per-firmware-version feature gating) keyed off `Info.device_type` and `Info.sw_ver`. Not itself printer state, but consulted throughout the integration to interpret state correctly per printer model. |
| `supports_sw_version(version)` | method | Firmware-version comparison helper used by `supports_feature`. |

## Objects OpenBambuAPI surfaces that pybambu's model does not break out

pybambu's `Device` composition table above is a fairly complete map of the payload, but two
top-level objects documented in OpenBambuAPI's flatter `push-status.md` enumeration are **not**
represented as their own pybambu sub-model/field at all — they're either ignored by pybambu or
folded into existing fields without a dedicated dataclass:

| Object | What it reports | Documented in this unified set at |
|---|---|---|
| `online` | Connectivity state of auxiliary printer subsystems: whether the AHB (auxiliary hardware board, e.g. a second-nozzle control board) and the RFID reader are currently online, plus a schema version number. | [device-and-system.md](./device-and-system.md) § `online` — system/device-level connectivity state. |
| `upload` | Progress of an in-progress or idle file upload (e.g. timelapse video / log upload to cloud object storage): status, percent complete, byte counts, transfer speed, destination URL, task/trouble identifiers. | [print-job.md](./print-job.md) § `upload` — print-job-adjacent state (timelapse/log uploads are triggered by print lifecycle events). |

Also note: `xcam` (camera-assisted monitoring/vision-subsystem configuration — `allow_skip_parts`, `spaghetti_detector`, `first_layer_inspector`, etc.) is a third such object surfaced only by OpenBambuAPI's enumeration; it is documented in [camera-images.md](./camera-images.md) alongside the rest of this schema's camera/vision state, not on this page.

## Sub-model index (all dataclasses/classes in `models.py`)

For completeness, every class defined in `models.py`, in file order, with the line it starts at:

| Class | Line | Owned by `Device` as | Notes |
|---|---|---|---|
| `Device` | 75 | — (this is the top-level object) | Plain class, not a `@dataclass`. |
| `Lights` | 322 | `lights` | |
| `Camera` | 426 | `camera` | |
| `Temperature` | 468 | `temperature` | |
| `Fans` | 594 | `fans` | |
| `Upgrade` | 723 | `upgrade` | |
| `PrintJob` | 880 | `print_job` | Large class; also owns 3MF metadata extraction and print-history file cache management. |
| `Info` | 2079 | `info` | |
| `Hotend` | 2433 | (nested inside `HotendRack.hotends`) | Not a `@dataclass`; represents one physical hotend slot in the rack. |
| `HotendRack` | 2484 | `hotend_rack` | Documented in [temperature-fans-lights.md](./temperature-fans-lights.md). |
| `AMSInstance` | 2565 | (nested inside `AMSList`) | One physical AMS unit. |
| `AMSList` | 2602 | `ams` | |
| `AMSTray` | 2865 | (nested inside `AMSInstance`) | One filament tray/slot within an AMS unit. |
| `ExternalSpool(AMSTray)` | 3010 | `external_spool[0]`, `external_spool[1]` | Subclasses `AMSTray` to represent the non-AMS "virtual tray" spool holder(s). |
| `Speed` | 3164 | `speed` | |
| `StageAction` | 3197 | `stage` | |
| `HMSList` | 3227 | `hms` | |
| `PrintError` | 3311 | `print_error` | |
| `HMSNotification` | 3358 | (nested inside `HMSList`) | One decoded HMS error entry. |
| `ChamberImage` | 3396 | `chamber_image` | |
| `CoverImage` | 3417 | `cover_image` | |
| `PickImage` | 3439 | `pick_image` | |
| `HomeFlag` | 3460 | `home_flag` | |
| `PrintFun` | 3556 | `print_fun` | |
| `FilamentInfo` | 3588 | (used by `AMSTray`/filament lookups) | Not directly a `Device` attribute. |
| `SlicerSettings` | 3616 | *(attached to `BambuClient`, not `Device`)* | `BambuClient.slicer_settings`, populated once per connection from a Bambu Cloud API call — out of scope for the MQTT `report` schema. |
| `ExtruderTool` | 3661 | `extruder_tool` | |
| `Extruder` | 3691 | `extruder` | Last class in the file (ends at EOF, line 3709). |

## See also

- [`device-and-system.md`](./device-and-system.md) — `Device`, `Info`, `Upgrade`, `HomeFlag`, `ExtruderTool`, `Extruder`, plus the `online` object, field-by-field.
- [`print-job.md`](./print-job.md) — `PrintJob`, `Speed`, `StageAction`, plus the `upload` object.
- [`temperature-fans-lights.md`](./temperature-fans-lights.md) — `Temperature`, `Fans`, `Lights`, `Hotend`/`HotendRack`.
- [`ams.md`](./ams.md) — `AMSList`, `AMSInstance`, `AMSTray`, `ExternalSpool`.
- [`camera-images.md`](./camera-images.md) — `Camera`, `ChamberImage`, `CoverImage`, `PickImage`, `xcam`.
- [`hms-and-errors.md`](./hms-and-errors.md) — `HMSList`, `HMSNotification`, `PrintError`.
- [`../../known-discrepancies.md`](../../known-discrepancies.md) — cross-source conflicts, including the fan-speed unit conflict (#1) discussed in [`temperature-fans-lights.md`](./temperature-fans-lights.md).

## Source

- `docs/ha-bambulab/local-mqtt/state-schema/overview.md` — base structure and `Device` composition/dispatch narrative.
- `docs/OpenBambuAPI/local-mqtt/state-schema/push-status.md` — `pushing.pushall` request field shape, report envelope, and the `online`/`upload`/`xcam` objects pybambu's model doesn't break out separately.
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - lines 1-58: module imports.
  - lines 75-321: class `Device` (`__init__`, `print_update`, `has_full_printer_data`, `info_update`, `observe_system_command`, `supports_feature`, `supports_sw_version`, `is_core_xy`).
  - lines 322-390: class `Lights` (referenced for the index table only).
  - lines 426-466: class `Camera` (referenced for the index table only).
  - lines 468-591: class `Temperature` (referenced for the index table only; shows the `device.*` nested vs flat-key fallback pattern used throughout).
  - lines 594-721: class `Fans` (referenced for the index table only).
  - lines 3556-3585: class `PrintFun`.
  - Full class listing (line numbers) captured via `grep -n "^class "` across the file, cross-checked against `wc -l` = 3709 total lines.
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/bambu_client.py`
  - lines 357-404: `BambuClient.__init__` (constructs `self._device = Device(self)`, `self.slicer_settings`).
  - lines 457-492: `connect`, `subscribe_and_request_info` (publishes `GET_VERSION` and `PUSH_ALL` on connect).
  - lines 585-634: `on_message` (top-level `print`/`info`/`system`/`event` JSON key dispatch).
  - lines 37-73: `WatchdogThread` (60s no-data timeout, re-triggers `START_PUSH`).
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/P1P.json` — used to confirm that `push_all` and `get_version` fixture keys correspond directly to `report.print` and `report.info` payload bodies.
- `references/OpenBambuAPI/mqtt.md` lines 137-394 (`pushing.pushall` request through the full `print.push_status` report payload).

Cross-checked field values in this page were pulled from `pybambu/tests/P1P.json` and `pybambu/tests/H2D.json`.
