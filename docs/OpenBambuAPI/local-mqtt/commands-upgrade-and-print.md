# Local MQTT Commands: Firmware Upgrade and Print Control

This page documents the `upgrade.*` (firmware update) and `print.*` (print job, AMS, and
calibration control) commands sent over the printer's local MQTT `request` topic, and the
corresponding `report` payloads the printer publishes in reply.

All commands share the generic envelope described in the protocol overview: a single top-level
key naming the subsystem (`upgrade` or `print`), containing at minimum `sequence_id` (string,
incremented per request) and `command` (the sub-command name). Reports mirror the request's
`sequence_id` and `command`, and add a `result` field (`"success"` or an error string, treated
case-insensitively) plus an optional `reason` field that is not guaranteed to be present for
every command. Below, "generic report envelope" refers to this pattern; several commands in this
source are documented only as returning that generic shape with no command-specific extra fields
recorded, and are noted as "See generic report envelope."

Where the source itself only says `TODO` for a report (i.e. the report shape was never
reverse-engineered), this is called out explicitly rather than guessed at.

## upgrade.upgrade_confirm

Confirms/acknowledges a step of the firmware upgrade sequence.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"upgrade_confirm"`. |
| `src_id` | int | Identifies the requesting client. Always `1` when sent by Bambu Studio (the slicer). |

**Report**

Not documented by the source (marked `TODO`).

## upgrade.consistency_confirm

Another acknowledgement step of the firmware upgrade sequence, structurally identical to
`upgrade_confirm`.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"consistency_confirm"`. |
| `src_id` | int | Identifies the requesting client. Always `1` when sent by Bambu Studio (the slicer). |

**Report**

Not documented by the source (marked `TODO`).

## upgrade.start

Kicks off installation of a firmware package.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"start"`. |
| `src_id` | int | Identifies the requesting client. Always `1` when sent by Bambu Studio (the slicer). |
| `url` | string | Download URL for the firmware package/signature file to install. |
| `module` | string | Which module the firmware targets: `"ota"` (main printer firmware) or `"ams"` (AMS unit firmware). |
| `version` | string | Target firmware version string. |

**Report**

Not documented by the source (marked `TODO`).

## upgrade.get_history

Retrieves the printer's firmware upgrade history, including currently-installed and available
firmware versions for the printer itself and any attached AMS units.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"get_history"`. |

**Report**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `command` | string | Always `"get_history"`. |
| `sequence_id` | string | Echoes the request's `sequence_id`. |
| `result` | string | `"success"` on success. |
| `reason` | string | Error detail; empty on success. |
| `firmware_optional` | array of objects | One entry per printer/device covered by this history response. See sub-table below. |

`firmware_optional[]` entry fields:

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `firmware` | object | The main device's firmware info: `description` (string), `force_update` (bool), `url` (string, download link for the signed firmware package), `version` (string). |
| `ams` | array of objects | One entry per attached AMS unit. See sub-table below. |

`firmware_optional[].ams[]` entry fields:

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `address` | int | AMS unit index/address. |
| `dev_model_name` | string | AMS hardware model identifier, e.g. `"BL-A001"`. |
| `device_id` | string | Device identifier of the AMS unit. |
| `firmware` | array of objects | Available firmware version(s) for this AMS unit, each with `description` (string), `force_update` (bool), `url` (string), `version` (string). |
| `firmware_current` | string or null | Currently-installed firmware version, or `null` if unknown/not reported. |

## Trigger downgrade

The source only has a heading for this operation with no documented request/report structure
(marked `TODO`); no further detail is available to transcribe.

## print.stop

Aborts/cancels the currently running print. Sent with an MQTT QoS of **1** rather than the usual
0, so it is prioritized/guaranteed delivery ahead of other traffic.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"stop"`. |
| `param` | string | Always empty (`""`); unused by this command. |

**Report**

See generic report envelope.

## print.pause

Pauses the currently running print. Sent with an MQTT QoS of **1** for priority delivery.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"pause"`. |
| `param` | string | Always empty (`""`); unused by this command. |

**Report**

See generic report envelope.

## print.resume

Resumes a paused print. Sent with an MQTT QoS of **1** for priority delivery.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"resume"`. |
| `param` | string | Always empty (`""`); unused by this command. |

**Report**

See generic report envelope.

## print.ams_change_filament

Instructs the printer to switch the active filament using the AMS (i.e. perform a tool/filament
change to a specific tray).

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_change_filament"`. |
| `target` | int | ID of the destination filament tray to switch to. |
| `curr_temp` | number | Current/old nozzle print temperature (°C), before the change. |
| `tar_temp` | number | Target/new nozzle print temperature (°C) required for the incoming filament. |

**Report**

Not documented by the source (marked `TODO`).

## print.ams_get_rfid

Requests that the printer read the RFID tag embedded in a filament spool loaded in a given AMS
tray.

**Caveat:** unlike most other commands in this source, both the request and report use the
camelCase key `sequenceId` rather than the usual snake_case `sequence_id`.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequenceId` | string | Request correlation ID (camelCase, not `sequence_id`). |
| `command` | string | Always `"ams_get_rfid"`. |
| `ams_id` | int | Index of the AMS unit to read from. |
| `slot_id` | int | Index of the tray within that AMS unit to read from. |

**Report**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequenceId` | string | Echoes the request's `sequenceId`. |
| `command` | string | Always `"ams_get_rfid"`. |
| `result` | string | `"success"` on success. |
| `reason` | string | Error detail; `"success"` in the documented success example. |
| `ams_id` | int | Echoes the request's `ams_id`. |
| `slot_id` | int | Echoes the request's `slot_id`. |

## print.ams_user_setting

Changes AMS-unit-wide behavior settings (as opposed to per-filament settings).

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_user_setting"`. |
| `ams_id` | int | Index of the AMS unit being configured. |
| `startup_read_option` | bool | Whether the AMS should read tray RFID tags automatically on printer startup. |
| `tray_read_option` | bool | Whether the AMS should read a tray's RFID tag automatically when a spool is inserted. |

**Report**

Not documented by the source (marked `TODO`).

## print.ams_filament_setting

Changes the stored filament profile/settings for one specific tray in one specific AMS unit.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_filament_setting"`. |
| `ams_id` | int | Index of the AMS unit. |
| `tray_id` | int | Index of the tray within that AMS unit. |
| `tray_info_idx` | string | Identifier of the filament profile/preset being applied to the tray (source notes this is "probably" the setting ID of the filament profile — not fully confirmed). |
| `tray_color` | string | Filament color, hex-encoded as `RRGGBBAA` (alpha channel is always `FF`). |
| `nozzle_temp_min` | int | Minimum nozzle temperature (°C) recommended for this filament. |
| `nozzle_temp_max` | int | Maximum nozzle temperature (°C) recommended for this filament. |
| `tray_type` | string | Filament material type, e.g. `"PLA"`, `"ABS"`. |

**Report**

Not documented by the source (marked `TODO`).

## print.ams_control

Sends a basic AMS-wide control action.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_control"`. |
| `param` | string | Action to perform: `"resume"`, `"reset"`, or `"pause"`. |

**Report**

Not documented by the source (marked `TODO`).

## print.print_speed

Selects one of the printer's four fixed print-speed presets.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"print_speed"`. |
| `param` | string | Speed preset level, sent as a string digit: `"1"` = silent, `"2"` = standard, `"3"` = sport, `"4"` = ludicrous. |

**Report**

See generic report envelope.

## print.gcode_file

Starts printing a bare (non-project) G-code file already present on the printer's own filesystem,
addressed by an absolute path.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"gcode_file"`. |
| `param` | string | Absolute filename/path on the printer's filesystem of the `.gcode` file to print. |

**Report**

See generic report envelope.

## print.gcode_line

Sends one or more raw G-code lines for the printer to execute immediately (not a print job start).

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"gcode_line"`. |
| `param` | string | Raw G-code to execute. Multiple commands can be sent in one payload by separating lines with `\n`. |
| `user_id` | string | Optional. Caller-supplied identifier. |

**Report**

See generic report envelope.

## print.calibration

Starts the printer's calibration routine(s), selected via a bitmask.

**Caveats:**
- On some printer models/firmware, calibration must instead be triggered via `print.gcode_file`
  pointing at the on-printer script `/usr/etc/print/auto_cali_for_user.gcode`, rather than this
  dedicated command.
- The `option` field is a bitmask combining the calibration steps to run: bit 0 (value `1`) for
  lidar calibration, bit 1 (value `2`) for bed levelling, bit 2 (value `4`) for vibration
  compensation, and bit 3 (value `8`) for motor noise cancellation calibration. Bits are OR'd
  together to request multiple steps in one call.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"calibration"`. |
| `option` | int | Bitmask of calibration steps to run (see caveats above): bit 0 = lidar calibration, bit 1 = bed levelling, bit 2 = vibration compensation, bit 3 = motor noise cancellation. |

**Report**

Not documented by the source (marked `TODO`).

## print.unload_filament

Unloads the currently loaded filament from the extruder/nozzle.

**Caveat:** on some printer models/firmware, this must instead be triggered via
`print.gcode_file` pointing at the on-printer script `/usr/etc/print/filament_unload.gcode`,
rather than this dedicated command.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"unload_filament"`. |

**Report**

Not documented by the source (report body is marked `// TODO` in the example payload).

## print.project_file

Starts printing a "project" — a plate baked out of a sliced `.3mf` project file — as opposed to a
bare G-code file. This is the command used to kick off ordinary prints sliced with Bambu Studio.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"project_file"`. |
| `param` | string | Path within the project archive to the sliced plate G-code, e.g. `"Metadata/plate_X.gcode"`, where `X` is the plate index being printed. |
| `project_id` | string | Cloud project identifier. Always `"0"` for local (non-cloud-tracked) prints. |
| `profile_id` | string | Cloud slicing-profile identifier. Always `"0"` for local prints. |
| `task_id` | string | Cloud task identifier. Always `"0"` for local prints. |
| `subtask_id` | string | Cloud subtask identifier. Always `"0"` for local prints. |
| `subtask_name` | string | Display name for the print job/subtask. |
| `file` | string | Filename to print. Not needed when `url` already specifies a full filepath. |
| `url` | string | Location of the `.3mf` project file to print, given as a URL whose root/protocol can vary by storage location — e.g. `"file:///mnt/sdcard"` for a path on the printer's own storage, `"ftp:///myfile.3mf"` or `"ftp:///cache/myotherfile.3mf"` for a file on an SD card accessed over the printer's local FTP server. |
| `md5` | string | MD5 checksum of the project file, used by the printer to verify file integrity before printing. |
| `timelapse` | bool | Whether to record a timelapse of this print. |
| `bed_type` | string | Build plate type. Always `"auto"` for local prints (auto-detected rather than explicitly chosen). |
| `bed_levelling` | bool | Whether to run bed levelling calibration before printing. |
| `flow_cali` | bool | Whether to run flow-rate calibration before printing. |
| `vibration_cali` | bool | Whether to run vibration compensation calibration before printing. |
| `layer_inspect` | bool | Whether to enable first-layer inspection during the print. |
| `ams_mapping` | string | Maps the project's sliced filament slots to physical AMS trays. Its detailed encoding is documented separately (see the AMS Mapping Configuration section of this source, immediately following this line range, which was out of scope for this page). |
| `use_ams` | bool | Whether to source filament from the AMS for this print (as opposed to the external/manual spool holder). |

**Report**

See generic report envelope.

## Source

`references/OpenBambuAPI/mqtt.md` lines 396-859.
