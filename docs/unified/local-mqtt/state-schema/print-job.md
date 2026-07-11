# Print Job State Schema

This page documents the print-job state object and its closely related sub-objects (print stage,
`PrintFun`, `SlicerSettings`), plus the `upload` object — a report-level file-upload-progress block
reported as a sibling of `print` in the report envelope. The print-job object is the authoritative
model for "what is the printer doing with a print right now" — progress percentage, gcode state,
current/total layer, timing estimates, which file is printing, filament/AMS usage for the active
job, skipped objects, and the local caching/download machinery used to fetch the `.3mf`/gcode/
cover-image/timelapse files associated with a job.

The print-job state is populated from the MQTT `print` object of `pushall`/`push_status` payloads
(topic `device/<serial>/report`), plus — when cloud credentials and/or LAN FTP access are available
— supplemental data pulled out-of-band from the cloud task-history API and from the `.3mf` archive
itself via FTP. Several fields are therefore **not** populated directly from the live MQTT stream;
this is called out per-field below.

## Table of contents

- [Print Status & Progress](#print-status--progress)
- [Print Stage](#print-stage)
- [Timing](#timing)
- [File / Task Info](#file--task-info)
- [Print Weight, Length & AMS Mapping During Print](#print-weight-length--ams-mapping-during-print)
- [Skipped & Printable Objects](#skipped--printable-objects)
- [Model File Download & Local Cache (FTP)](#model-file-download--local-cache-ftp)
- [`upload` — file upload progress (report-level object)](#upload--file-upload-progress-report-level-object)
- [Speed Profile](#speed-profile)
- [Lifecycle transitions](#lifecycle-transitions)
- [`PrintFun` — encryption/dev-mode flag bitmask](#printfun--encryptiondev-mode-flag-bitmask)
- [Custom filament presets](#custom-filament-presets)

---

## Print Status & Progress

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `gcode_state` | string | `print.gcode_state` | The print job's high-level state machine value, as reported by the printer firmware. Stored upper-case exactly as received. Validated against the enumerated values below (case-insensitively); an unrecognized value should be treated as `"unknown"`. | `"RUNNING"`, `"IDLE"`, `"FINISH"`, `"FAILED"` |
| `print_percentage` | integer | `print.mc_percent` | Overall print completion percentage, 0–100. | `100` |
| `print_error` | integer | `print.print_error` | Raw decimal error code for the current print. `0` means no error. The value `50348044` (hex `0300400C`) is a special sentinel the firmware sends for ~2 seconds when the *user* cancels a print (before it resets back to `0`) — this transient value distinguishes "user canceled" from "print failed." Human-readable decoding of arbitrary error codes is handled by the separate print-error object documented in [hms-and-errors.md](./hms-and-errors.md), which reads the same `print.print_error` key independently. | `0`, `50348044` |
| `print_type` | string | `print.print_type` | Where the print job originated. Validated against the enumerated values below; unrecognized values should be treated as `"unknown"`. | `"cloud"`, `"local"`, `"idle"`, `"system"` |
| `current_layer` | integer | `print.layer_num` | The layer currently being printed (1-based once printing starts; `0` when idle). | `480` |
| `total_layers` | integer | `print.total_layer_num` | Total layer count for the loaded plate. | `480` |

### `gcode_state` values

| Value | Meaning |
|---|---|
| `IDLE` | No print active; printer is idle. |
| `INIT` | Printer/print subsystem initializing (e.g. shortly after boot). |
| `PREPARE` | Print has been requested and the printer is receiving/preparing the gcode file (`gcode_file_prepare_percent` climbs from 0→100 during this state). |
| `SLICING` | Printer-side slicing is in progress (cloud "print with slicing on printer" style jobs). |
| `RUNNING` | Actively printing. |
| `PAUSE` | Print is paused (user-initiated or an automatic pause condition — see the print-stage table for *why*). |
| `FINISH` | Print completed successfully. |
| `FAILED` | Print ended in failure, or was canceled (see the `print_error` sentinel note above for how to tell these apart). |
| `OFFLINE` | Printer/print subsystem reporting offline. |
| `unknown` | Client-side fallback for an unrecognized raw value (never sent by the printer itself). |

`RUNNING` and `PAUSE` should be treated as "is printing"; `IDLE`/`FAILED`/`FINISH` as the "idle"
family, for edge-detecting print start/stop transitions.

### `print_type` values

| Value | Meaning |
|---|---|
| `cloud` | Job was sent to the printer via cloud (app/MakerWorld/cloud slice-and-print). |
| `local` | Job was sent directly over LAN (LAN-mode print, no cloud involvement). |
| `idle` | No job in progress. |
| `system` | Printer-internal/system job (e.g. calibration routines) rather than a user print. |
| `unknown` | Fallback for an unrecognized value. |

---

## Print Stage

Print stage is the sub-stage/state detail that accompanies `gcode_state` (e.g. distinguishing
*why* the job is `PAUSE`d, or what phase of `PREPARE`/`RUNNING` is active), reported alongside the
print-status fields above but modeled as its own object since it's independently useful.

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `stage_id` | integer | `print.stg_cur` (primary form) or `print.stage._id` (a newer nested form) | Numeric stage/sub-stage ID. `255` is the "unknown"/idle sentinel. When `print_type == "idle"` and the raw ID is `0`, treat it as `255` instead — the firmware can incorrectly report `stg_cur == 0` rather than `255` on boot. | `14` (mid-print — resolves to `"cleaning_nozzle_tip"`) |
| `description` | string | derived | Human-readable stage name, looked up from `stage_id`. | `"cleaning_nozzle_tip"` |

The full stage-ID lookup table (~85 entries covering printing, calibration, and every documented
pause reason) is documented in full in [`../print-stages.md`](../print-stages.md).

There is also a raw `print.stg` array on the wire (an ordered list/queue of upcoming or historical
stage IDs, e.g. `[13, 4, 8, 14, 49, 1, 3, 39]`) alongside `stg_cur`; it is present but not typically
decoded into a dedicated field beyond the current stage ID.

Also present on the wire but not further decoded beyond `stg_cur`/`stg`: `print.mc_print_stage`
and `print.mc_print_sub_stage`, a coarse/fine print-stage code pair analogous to `stg_cur`.

---

## Timing

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `remaining_time` | integer | `print.mc_remaining_time` | Estimated minutes remaining in the print. | `115` (minutes) |
| `end_time` | datetime (UTC, minute-rounded) | derived | Estimated completion timestamp, computed as now + `remaining_time` minutes, recomputed only when `remaining_time` changes value (to avoid the ETA jittering by a minute back and forth). May also be sourced from cloud task history (`endTime`) when available. | `null` before a print starts |
| `start_time` | datetime (UTC, minute-rounded) | derived, not a direct MQTT field | Print start timestamp, set to the current time the moment `gcode_state` transitions from an idle-family state (`IDLE`/`FAILED`/`FINISH`) to a non-idle state — there is no `start_time`-equivalent key in the live MQTT payload. May be overwritten by a cloud task's `startTime` field when available. Reset to `null` when a new print starts. | e.g. `2024-03-30T11:54:00+00:00` |

When a job transitions from a non-idle state back to idle (print ends, whether via finish, failure,
or cancel), the elapsed duration (`now − start_time`) should be treated as usage-hours accrued for
that print — this value is not itself reported by the printer.

---

## File / Task Info

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `gcode_file` | string | `print.gcode_file` | The gcode file path/name as reported live by the printer over MQTT. Format varies by printer model and print origin (LAN vs cloud) — see the filename table below. | `"/data/Metadata/plate_1.gcode"` (cloud print) |
| `subtask_name` | string | `print.subtask_name` | The human-friendly print/task name, usually the project name chosen at slice time. Absent/empty when unset. | `"Number 10 House Numbers_plate_1"` |
| `gcode_file_downloaded` | string | derived, not from MQTT | Local filename of the `.gcode` file extracted from the downloaded `.3mf` archive (see [FTP section](#model-file-download--local-cache-ftp)), or an error sentinel if extraction failed. Empty until a model file has been fetched. | `"36mm.gcode"` |
| `print_bed_type` | string | derived, not from MQTT | Build-plate type string for the active plate. Populated either from the `.3mf`'s per-plate metadata `bed_type` key (FTP path), or from a cloud task's `bedType` field (cloud path). No enum is validated against; the source string is stored verbatim. Defaults to `"unknown"`. | `"textured_plate"` |

### Filename conventions across printer/print-origin combinations

The `gcode_file`/`subtask_name` MQTT values and the actual cached filename on disk differ per
platform and print origin — a client attempting to fetch the model file over FTP should try several
filename candidates (raw `subtask_name` + `.3mf`, `+ .gcode.3mf`, then the same for `gcode_file`):

| Printer | Print origin | `gcode_file` (MQTT) | `subtask_name` (MQTT) | Actual cached file |
|---|---|---|---|---|
| X1 | LAN, sliced 3mf print | `/data/Metadata/plate_1.gcode` | `Clamshell Parts Box` | `/Clamshell Parts Box.gcode.3mf` |
| P1 | LAN, sliced 3mf print | `36mm.gcode.3mf` | `36mm` | `/36mm.gcode.3mf` |
| X1C | Cloud, unsaved workspace | `data/metadata/plate_1.gcode` (RAM disk, not FTP-accessible) | *(project filename)* | `/cache/<FILENAME>.3mf` |
| P1 | Cloud, unsaved workspace | `Cube + Cube....3mf` | `Cube + Cube...` | `/cache/Cube + Cube....3mf` |
| X1 | Cloud, MakerWorld print | `/data/metadata/plate_3.gcode` | `Lovers Valentine Day Shadowbox` | `/cache/Lovers Valentine Day Shadowbox.3mf` |
| P1 | Cloud, MakerWorld print | `Lovers Valentine Day Shadowbox.3mf` | `Lovers Valentine Day Shadowbox` | `/cache/Lovers Valentine Day Shadowbox.3mf` |

`Metadata/` paths are on the printer's RAM disk and are **not** reachable over FTP — a client
should detect this (`'Metadata' in file_path`) and search `/cache/` and `/` directly instead.

### Fields present on the wire but not decoded into structured print-job state

`project_id`, `profile_id`, `task_id`, `subtask_id`, `queue_number`, `queue_total`, `queue_est`,
`queue_sts` are sent as strings (empty when idle). They are cloud/queueing-related identifiers with
no further decoded meaning beyond being opaque cloud-side identifiers.

---

## Print Weight, Length & AMS Mapping During Print

These fields describe filament consumption for the *current* job and how slicer filament slots map
onto physical AMS trays. Only `ams_mapping` comes from the live MQTT `print` object — the rest are
populated out-of-band from the downloaded `.3mf` archive (FTP path) or from cloud task history
(cloud path), whichever is available.

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `ams_mapping` | array of integers | `print.ams_mapping` | Maps each 0-indexed slicer filament slot to a physical AMS tray index (`0`–`15` across up to 4 AMS units of 4 trays each; special/out-of-range values such as `254`/`255` indicate "no AMS"/external-spool or an unmapped slot). Sent only once, at print start, over the live MQTT stream (not part of a `pushall`/full-state resend) — a client must be connected when the print begins to capture it. | `[0]` (single filament mapped to AMS tray 1) |
| `print_weight` | float | derived, not from MQTT | Total filament weight (grams) used by the job. From the `.3mf`'s slice-info `weight` attribute (FTP path) or a cloud task's `weight` field (cloud path). | `34.62` |
| `print_length` | float | derived, not from MQTT | Total filament length (meters) used, summed across all filament entries in the slice-info metadata (FTP path), or the cloud task's reported length, unit-converted (cloud path). | `1161` |
| Per-tray weight/length breakdown | array, one entry per possible AMS tray | derived, not from MQTT | Per-AMS-tray breakdown of weight/length used for this job, indexed by physical tray (`ams_index = (ams_unit * 4) + tray`). Populated by walking the `.3mf`'s filament elements and using `ams_mapping` to resolve each slicer filament to a physical tray (FTP path), or from a cloud task's per-tray mapping (cloud path). | — |
| Human-labeled weight/length view | mapping | derived | Human-labeled view of the per-tray breakdown, e.g. `{"AMS 1 Tray 2": 17.32}`. If an external spool is active instead, returns a single `"External Spool"`/`"External Spool 2"` entry using `print_weight`. | `{"AMS 1 Tray 1": 20.91}` |

---

## Skipped & Printable Objects

Slicers support "skip objects" (canceling individual objects on a multi-object plate mid-print
without aborting the whole job, using per-object build-plate outlines detected from a "pick
image").

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `skipped_objects` | array | `print.s_obj` | List of object `identify_id`s the user has chosen to skip (sent by the printer once skipped, and settable via a `skip_objects` MQTT command). Empty list when nothing has been skipped. | `[]`, `[1, 2, 3]` |
| `printable_objects` | mapping `identify_id → object name` | derived, not from MQTT | Every non-hidden object on the plate that is also visually present in the pick image (see below). Built from the `.3mf`'s per-object metadata, filtered against object IDs detected in the plate's pick image. | `{"123": "ModelObjectOne.stl"}` |

### How `identify_id`s are derived from the pick image

The `.3mf` archive contains a `pick_<plate>.png` image where each printable object is flat-shaded a
unique solid RGB color. Scanning every pixel and, for each new non-transparent color encountered,
reconstructing the object's `identify_id` as an integer built from the color channels in
blue-green-red byte order (`identify_id = 0x{B:02X}{G:02X}{R:02X}`) recovers the object identity.
The resulting set of IDs, intersected with the object entries from the slice-info metadata, gives
the set of printable objects — filtering out objects that were hidden/deleted at slice time (which
still appear in the raw config but not in the pick image).

---

## Model File Download & Local Cache (FTP)

This section tracks the (optional, FTP-based) background download of the actual `.3mf`/gcode/cover/
timelapse files associated with a print, used to populate cover images, pick-image object data, and
local print-history caching. None of it is required for basic state tracking — a deployment without
FTP access will simply never populate these.

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `gcode_file_prepare_percent` | integer | `print.gcode_file_prepare_percent` (string in the payload, cast to integer) | Percentage (0–100) of the gcode file's transfer *to the printer itself*, reported during the `PREPARE` `gcode_state`. This is the printer receiving the file from the app/cloud/LAN sender — distinct both from a client's own FTP pull of the model file and from the `upload` object's own transfer progress (documented next); three separate "transfer percentage" concepts appear on this one payload. Some P1 firmware only ever reaches `99%` and never `100%` — treat `>= 99%` as "download to printer complete" when deciding to trigger a follow-up FTP fetch. | `"100"` → `100` |
| `model_download_percentage` | integer | internal state, not from MQTT | 0–100 progress of a client's own FTP download of the model file (distinct from `gcode_file_prepare_percent` above). Idle/no active download is represented as `100`. | `100` |

### Download triggers

A client that maintains a local model-file cache typically re-fetches the print's `.3mf`/gcode
metadata:
- On the first non-idle `gcode_state` payload after connecting (initial state sync).
- Immediately when `gcode_state` transitions out of the idle family (`IDLE`/`FAILED`/`FINISH`) into
  an active state — i.e. a new print has started.
- On printers that support it, as soon as `gcode_file_prepare_percent` first reaches ≥99% while
  still in `PREPARE` (an early download once the printer itself finished receiving the file).
- As a fallback, if the model hasn't been downloaded yet and `gcode_state` reaches `RUNNING`
  directly from an idle state or from `PREPARE` (covers LAN-mode prints pushed before the print
  started, and cases where the prepare-percentage never visibly reached 100%).

FTP downloads of the model file should be retried for a period after `RUNNING` begins on printers
that don't support early download — the X1 family in particular exhibits a window where the
downloaded file doesn't exist yet or is still mid-write for several seconds into `RUNNING`.

A completed timelapse video (plus its thumbnail) can also be opportunistically downloaded via FTP
on print start, print cancel, print fail, and print finish; downloaded files are typically pruned
to a configurable retention count after each download. This FTP-based timelapse download is a
separate transport/mechanism from the `upload` object documented next — one pulls a *finished*
timelapse file down to the client over FTP, while `upload` reports the printer's own progress
*pushing* a timelapse or log file up to cloud object storage.

---

## `upload` — file upload progress (report-level object)

`upload` is a top-level sibling of `print` in the report envelope. It reports the printer's own
upload-to-cloud progress for artifacts such as timelapse videos and logs — print-job-adjacent
state, since these uploads are triggered by the same print lifecycle events (start/cancel/fail/
finish) described above.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `sequence_id` | string (integer as text) | `"0903"` | Correlation ID for this upload subsystem's own messaging. |
| `status` | string (enum) | `"idle"` | Current upload state, e.g. idle vs actively uploading. |
| `progress` | integer (percent) | `0` | Upload progress percentage. |
| `message` | string | `"Good"` | Human-readable status message; `"Good"` is a default/healthy-state placeholder rather than an error string. |
| `oss_url` | string | `""` | Destination URL (object storage) the upload targets, once one is in progress. |
| `file_size` | integer (bytes) | `0` | Total size of the file being uploaded. |
| `finish_size` | integer (bytes) | `0` | Bytes uploaded so far. |
| `speed` | integer | `0` | Current upload transfer speed. |
| `task_id` | string | `""` | Identifier of the upload task, if any. |
| `time_remaining` | integer | `0` | Estimated time remaining for the upload to complete. |
| `trouble_id` | string | `""` | Identifier referencing a specific upload failure/trouble case, if any. |

---

## Speed Profile

Speed profile is a sibling object to the print-job state, populated from the same MQTT `print`
object:

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `speed_id` | integer | `print.spd_lvl` | Numeric speed profile ID: `1`=silent, `2`=standard, `3`=sport, `4`=ludicrous. Defaults to `2` (standard). | `2` |
| `name` | string | derived | Human-readable name for `speed_id`. | `"standard"` |
| `modifier` | integer | `print.spd_mag` | Speed percentage modifier/magnitude applied on top of the base profile. | `100` |

**Calibration:** the print-job object itself holds no calibration-specific fields. Calibration
*flags* (`bed_leveling`, `flow_cali`, `vibration_cali`, `layer_inspect`) are outbound parameters
sent when *starting* a print, not inbound state. Calibration-related *state* (e.g.
`ams_calibrate_remaining`, motor-noise-calibration support) lives on the home-flag object,
documented in [device-and-system.md](./device-and-system.md).

---

## Lifecycle transitions

The following state transitions are meaningful for downstream consumers (buttons, event sensors,
notifications) tracking print job lifecycle:

| Transition | Detected when |
|---|---|
| Print started | `gcode_state` transitions from the idle family (`IDLE`/`FAILED`/`FINISH`) to a non-idle state. |
| Print canceled | `print_error` briefly equals the `50348044` cancellation sentinel. |
| Print failed | `gcode_state` transitions to `FAILED` from a known prior state, and it wasn't a user cancellation. |
| Print finished | `gcode_state` transitions to `FINISH` from a known prior state. |
| Print-job data updated | After a `.3mf` model file is successfully parsed (cover image, pick image, weights/lengths updated), and periodically during FTP download progress. |

---

## `PrintFun` — encryption/dev-mode flag bitmask

Decodes the `print.fun` bitmask field, which — among other things — signals whether the printer
requires MQTT command payloads to be cryptographically signed.

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `fun_raw` | string | `print.fun` | Raw hex string as received. | `"41AFFF9CFF"` |
| `mqtt_signature_required` | boolean | derived | `true` when bit `0x20000000` is set in the integer value of `fun_raw`. Firmware "developer mode" toggles this bit — e.g. `fun: "3EC1AFFF9CFF"` = signature not required (dev mode disabled) vs `fun: "3EC18FFF9CFF"` = signature required (dev mode enabled). | `false` |

---

## Custom filament presets

Custom/private filament presets are **not** populated from the live MQTT stream at all — they're
fetched on demand from a "slicer settings" cloud API, and hold the user's custom/private filament
presets defined in slicer software's cloud-synced profile library, keyed by filament ID.

| Field | Type | Meaning | Example |
|---|---|---|---|
| `custom_filaments` | mapping `filament_id → filament preset` | Every custom/private filament profile in the user's cloud slicer settings that has a non-empty `filament_id`. Requires a valid cloud auth token; if the token is missing, this remains empty. | — |

Each filament preset entry, built from one cloud filament preset:

| Field | Type | Source (cloud API field) | Meaning | Example |
|---|---|---|---|---|
| `name` | string | `name`, with any trailing `" @<printer/nozzle>"` suffix stripped | Filament display name. | `"ELEGOO PLA Black"` (from `"ELEGOO PLA Black @Bambu Lab X1 Carbon 0.6 nozzle"`) |
| `filament_vendor` | string | `filament_vendor` | Vendor name. | `"ELEGOO"` |
| `filament_type` | string | `filament_type` | Material family. | `"PLA"` |
| `nozzle_temperature_range_low` | integer | `nozzle_temperature[0]` | Minimum recommended nozzle temperature (°C). | `190` |
| `nozzle_temperature_range_high` | integer | `nozzle_temperature[1]` | Maximum recommended nozzle temperature (°C). | `240` |

## See also

[`overview.md`](./overview.md) for the full state composition map,
[`device-and-system.md`](./device-and-system.md), [`temperature-fans-lights.md`](./temperature-fans-lights.md),
[`ams.md`](./ams.md), [`camera-images.md`](./camera-images.md), and [`hms-and-errors.md`](./hms-and-errors.md).
