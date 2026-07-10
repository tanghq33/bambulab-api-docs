# Full State Report: `pushing.pushall` / `print.push_status`

This page documents the printer's complete telemetry snapshot — the single largest and most
detail-dense payload in the local MQTT protocol. A client requests it with the `pushing.pushall`
command; the printer answers on the report topic with a `print` object whose `command` field reads
`"push_status"`. Nearly every other page describing "printer state" (temperatures, AMS, print job
progress, HMS errors, etc.) is really describing a slice of this one payload.

## Requesting a full dump: `pushing.pushall`

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| Outer key | — | `"pushing"` | Command family for push-status control commands. |
| `sequence_id` | string | `"0"` | Request correlation ID, per the generic envelope (see `connection.md`). |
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

The X1 series always transmits its **entire** state object on every periodic push, so issuing
`pushall` against an X1 printer is redundant — a client already has full state from ordinary
telemetry. The P1 series, by contrast, normally sends only the fields that changed since its last
push (a delta), so `pushall` is the only way to guarantee a P1-family printer reports every field at
least once (e.g. right after a client connects and has no prior state to merge deltas into).

Because the P1P's control hardware is comparatively limited, repeatedly forcing a full dump can
introduce noticeable lag. As a rule of thumb, a client should not send `pushall` to a P1P more often
than once every 5 minutes.

## The report envelope

The report arrives as a top-level `print` object. Besides the fields described below, it carries
`command: "push_status"` and a `sequence_id`, matching the generic request/report shape.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `command` | string | `"push_status"` | Identifies this report as a full/partial state push (as opposed to a reply to some other command family). |
| `sequence_id` | string | `"2021"` | Report sequence counter. Unlike a direct command reply, this is the printer's own internal push counter rather than an echo of a client-supplied value, since `pushall`/periodic pushes aren't 1:1 request/response exchanges. |

The remaining fields of the `print` object are grouped below by topic.

## Top-level scalar fields

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `ams_rfid_status` | integer | `6` | Status code for the AMS's RFID subsystem as a whole (distinct from any single tray's RFID read state). Not further enumerated in the source. |
| `ams_status` | integer | `0` | Overall AMS system status code. Not further enumerated in the source. |
| `aux_part_fan` | boolean | `true` | Whether an auxiliary part-cooling fan is physically installed on this printer (a hardware-capability flag, not a live speed reading). |
| `bed_target_temper` | number (°C) | `25.0` | Heatbed's target/setpoint temperature. |
| `bed_temper` | number (°C) | `25.0` | Heatbed's current measured temperature. |
| `big_fan1_speed` | string (0-100 as text) | `"0"` | Auxiliary fan's current speed. |
| `big_fan2_speed` | string (0-100 as text) | `"0"` | Chamber fan's current speed. |
| `chamber_temper` | number (°C) | `24.0` | Current chamber temperature reading. |
| `cooling_fan_speed` | string (0-100 as text) | `"0"` | Part-cooling fan's current speed. |
| `fail_reason` | string (numeric code as text) | `"0"` | Failure reason code for the current/last print, `"0"` meaning no failure. |
| `fan_gear` | integer | `0` | A combined/simplified fan-speed "gear" indicator distinct from the individual fan-speed percentages above. |
| `filam_bak` | array | `[]` | Filament backup/backtrace list; empty in the sample payload and not further described in the source. |
| `force_upgrade` | boolean | `false` | Whether a firmware upgrade is being forced/required before further operation. |
| `gcode_file` | string | `""` | Filename of the G-code currently loaded/printing; empty when idle. |
| `gcode_file_prepare_percent` | string (0-100 as text) | `"0"` | Progress percentage of G-code file preparation (e.g. slicing/streaming to the printer) prior to actual printing. |
| `gcode_start_time` | string (unix timestamp as text) | `"0"` | Timestamp the current print's G-code execution started. |
| `gcode_state` | string | `"IDLE"` | Current high-level print-engine state machine value, e.g. idle vs actively running/paused/finished. |
| `heatbreak_fan_speed` | string (0-100 as text) | `"0"` | Hotend heatbreak cooling fan's current speed. |
| `hms` | array | `[]` | Active HMS (Health Management System) error/warning entries; empty when the printer has no active faults. |
| `home_flag` | integer | `0` | Bitfield/flag describing homing state and other coarse device-capability/status bits. |
| `hw_switch_state` | integer | `1` | Hardware (physical) switch state, e.g. a door/cover sensor or similar physical interlock. |
| `layer_num` | integer | `0` | Current layer number being printed. |
| `lifecycle` | string | `"product"` | Firmware lifecycle/build-channel indicator, e.g. distinguishing a production build from engineering/beta builds. |
| `maintain` | integer | `3` | Maintenance-related status/flag code. |
| `mc_percent` | integer (0-100) | `0` | Overall print progress percentage as tracked by the main control firmware. |
| `mc_print_error_code` | string (numeric code as text) | `"0"` | Print-engine-level error code, `"0"` meaning none. |
| `mc_print_stage` | string (numeric code as text) | `"1"` | Current coarse print stage code (see the print-stage reference for the enumeration). |
| `mc_print_sub_stage` | integer | `0` | Finer-grained sub-stage within `mc_print_stage`. |
| `mc_remaining_time` | integer (minutes) | `0` | Estimated remaining print time. |
| `mess_production_state` | string | `"active"` | Production-state flag for the message/telemetry channel itself, e.g. whether push messaging is actively running. |
| `nozzle_diameter` | string (mm as text) | `"0.4"` | Diameter of the nozzle currently installed/configured. |
| `nozzle_target_temper` | number (°C) | `25.0` | Nozzle's target/setpoint temperature. |
| `nozzle_temper` | number (°C) | `25.0` | Nozzle's current measured temperature. |
| `print_error` | integer | `0` | General print error code, `0` meaning none. |
| `print_gcode_action` | integer | `0` | Code identifying the G-code-driven action currently executing (distinct from `print_real_action`). |
| `print_real_action` | integer | `0` | Code identifying the actual real-world action currently executing. |
| `print_type` | string | `""` | Identifies the origin/category of the current print job (e.g. local vs cloud-submitted); empty when idle. |
| `profile_id` | string | `""` | Identifier of the slicer profile associated with the current print/job, if any. |
| `project_id` | string | `""` | Identifier of the cloud project associated with the current print, if any. |
| `queue_number` | integer | `0` | Position/number in a print queue, where applicable. |
| `sdcard` | boolean | `true` | Whether an SD card is currently inserted in the printer. |
| `spd_lvl` | integer | `2` | Current print-speed level/profile selection (e.g. silent/standard/sport/ludicrous tiers). |
| `spd_mag` | integer (percent) | `100` | Print-speed magnitude, as a percentage multiplier tied to `spd_lvl`. |
| `stg` | array | `[]` | List of currently active stage codes (plural form of `mc_print_stage`/related staging); empty when none active. |
| `stg_cur` | integer | `-1` | Currently active single stage code, `-1` meaning none. |
| `subtask_id` | string | `""` | Identifier of the current print subtask, if any. |
| `subtask_name` | string | `""` | Name of the current print subtask, if any. |
| `task_id` | string | `""` | Identifier of the current overall print task, if any. |
| `total_layer_num` | integer | `0` | Total number of layers in the currently loaded print job. |
| `wifi_signal` | string | `"-45dBm"` | Current Wi-Fi signal strength, reported as a string including the `dBm` unit suffix. |
| `xcam_status` | string (numeric code as text) | `"0"` | Overall status code for the xcam (camera-assisted monitoring/vision) subsystem. |

## `ams` — AMS container object

The `ams` object nests the array of physical AMS units under its own `ams` key, plus a set of
bitfield/status fields describing the AMS system as a whole.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `ams` | array of objects | (see AMS unit table below) | One entry per physically connected AMS unit. |
| `ams_exist_bits` | string (hex digit as text) | `"1"` | Bitmask of which AMS unit slots are physically present, one bit per unit index. |
| `insert_flag` | boolean | `true` | Whether a filament-insertion event is currently flagged (e.g. the AMS detected filament being inserted). |
| `power_on_flag` | boolean | `false` | Whether the AMS system has completed its power-on initialization sequence. |
| `tray_exist_bits` | string (hex digit as text) | `"e"` | Bitmask of which tray slots (across all units) currently have a spool present, one bit per slot. |
| `tray_is_bbl_bits` | string (hex digit as text) | `"e"` | Bitmask of which tray slots hold genuine Bambu Lab (RFID-identified) filament, as opposed to third-party/unidentified spools. |
| `tray_now` | string (integer as text) | `"255"` | The currently active tray, encoded as a single flat index: `254` means the external spool / `vt_tray` is active; otherwise the value is `(ams_id * 4) + tray_id` for the active unit/tray pair (e.g. AMS unit 2's tray 2 encodes as `(1*4)+1 = 5`); `255` means nothing is currently active/loaded. |
| `tray_pre` | string (integer as text) | `"255"` | The previously active tray, encoded the same way as `tray_now` — used to detect a tray-switch transition. |
| `tray_read_done_bits` | string (hex digit as text) | `"e"` | Bitmask of which tray slots have finished reading their spool's RFID/metadata. |
| `tray_reading_bits` | string (hex digit as text) | `"0"` | Bitmask of which tray slots currently have an RFID read in progress. |
| `tray_tar` | string (integer as text) | `"255"` | The target tray for an in-progress tray-switch operation, encoded the same way as `tray_now`. |
| `version` | integer | `4` | Schema/protocol version number for this `ams` object's shape. |

### `ams.ams[]` — per-unit fields

Each entry in the `ams` array describes one physical AMS unit.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `id` | string (integer as text) | `"0"` | This unit's index, used as the `ams_id` half of the `tray_now`/`tray_pre`/`tray_tar` encoding above. |
| `humidity` | string (integer as text) | `"4"` | Coarse humidity reading/level reported by this AMS unit. |
| `temp` | string (decimal as text) | `"22.7"` | Current internal temperature of this AMS unit, °C. |
| `tray` | array of objects | (see tray table below) | The unit's physical tray/slot objects — one entry per slot. |

### `ams.ams[].tray[]` — per-tray fields

A tray entry that currently holds no spool may be reported with **only** the `id` field present (as
shown for tray `"0"` in the sample payload) — all other fields are simply omitted rather than sent
with empty/zero values. A tray with a spool loaded (or a spool's slot metadata) reports the full set
below.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `id` | string (integer as text) | `"1"` | This tray's slot index within its AMS unit, used as the `tray_id` half of the `tray_now`/`tray_pre`/`tray_tar` encoding. |
| `tray_info_idx` | string | `"GFA00"` | Bambu's filament-profile code, resolvable to a human-readable filament name/preset elsewhere. Empty when no spool is identified. |
| `tray_type` | string | `"PLA"` | Filament material family, as read from the spool's RFID tag or otherwise reported. |
| `tray_sub_brands` | string | `""` | Sub-brand/variant string further qualifying `tray_type` (e.g. distinguishing a matte or silk variant of the same base material). |
| `tray_color` | string (hex, `RRGGBBAA`) | `"000000FF"` | Primary filament color, 8 hex characters with alpha last. |
| `cols` | array of strings (hex, `RRGGBBAA`) | `["000000FF"]` | List of colors for this spool; more than one entry indicates a multi-color/gradient spool, with the first entry matching `tray_color`. |
| `bed_temp` | string (°C as text) | `"0"` | Recommended bed temperature for this filament. |
| `bed_temp_type` | string (enum code as text) | `"0"` | Selects which bed-temperature preset/field applies. |
| `drying_temp` | string (°C as text) | `"0"` | Recommended drying temperature for this filament. |
| `drying_time` | string (hours as text) | `"0"` | Recommended drying duration for this filament. |
| `nozzle_temp_min` | string (°C as text) | `"190"` | Manufacturer-recommended minimum nozzle temperature for this filament. |
| `nozzle_temp_max` | string (°C as text) | `"240"` | Manufacturer-recommended maximum nozzle temperature for this filament. |
| `remain` | integer (percent, or `-1`) | `0` | Estimated remaining filament percentage; `-1` (elsewhere in the protocol) signals the reading is unavailable/unsupported for this spool. |
| `tag_uid` | string (hex) | `"0000000000000000"` | RFID tag UID of the spool. All-zero when no tag has been read (non-Bambu spool, or nothing loaded). |
| `tray_uuid` | string (hex) | `"00000000000000000000000000000000"` | Per-spool unique identifier encoded on the RFID tag, distinct from the tag's own UID. All-zero when unread. |
| `tray_id_name` | string | `""` | An internal Bambu spool/batch identifier string, distinct from `tray_uuid`. |
| `tray_diameter` | string (mm as text) | `"0.00"` | Filament diameter for this spool. |
| `tray_weight` | string (grams as text) | `"0"` | Nominal spool weight as encoded on the spool's RFID data. |
| `xcam_info` | string (hex blob) | `"000000000000000000000000"` | Opaque data associated with the AMS's built-in camera/vision system for this tray; not decoded further by any known consumer. |

## `vt_tray` — external spool

`vt_tray` is a sibling of `ams` at the top level of the `print` object, describing filament fed
directly into the extruder rather than through an AMS unit. It uses the identical field shape as an
`ams.ams[].tray[]` entry (documented above), always with `id: "254"` marking it as the external-spool
slot.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `id` | string (integer as text) | `"254"` | Fixed sentinel value identifying this as the external-spool slot (as opposed to an AMS-unit tray). Matches the `254` case in the `tray_now`/`tray_pre`/`tray_tar` encoding. |
| `tray_info_idx` | string | `""` | Same meaning as the AMS tray field of the same name; empty here since no spool is loaded in the sample payload. |
| `tray_type` | string | `""` | Same meaning as the AMS tray field of the same name. |
| `tray_sub_brands` | string | `""` | Same meaning as the AMS tray field of the same name. |
| `tray_color` | string (hex, `RRGGBBAA`) | `"00000000"` | Same meaning as the AMS tray field of the same name; fully transparent/zeroed when empty. |
| `cols` | array of strings | `["00000000"]` | Same meaning as the AMS tray field of the same name. |
| `bed_temp` | string | `"0"` | Same meaning as the AMS tray field of the same name. |
| `bed_temp_type` | string | `"0"` | Same meaning as the AMS tray field of the same name. |
| `drying_temp` | string | `"0"` | Same meaning as the AMS tray field of the same name. |
| `drying_time` | string | `"0"` | Same meaning as the AMS tray field of the same name. |
| `nozzle_temp_min` | string | `"0"` | Same meaning as the AMS tray field of the same name. |
| `nozzle_temp_max` | string | `"0"` | Same meaning as the AMS tray field of the same name. |
| `remain` | integer | `0` | Same meaning as the AMS tray field of the same name. |
| `tag_uid` | string (hex) | `"0000000000000000"` | Same meaning as the AMS tray field of the same name. |
| `tray_uuid` | string (hex) | `"00000000000000000000000000000000"` | Same meaning as the AMS tray field of the same name. |
| `tray_id_name` | string | `""` | Same meaning as the AMS tray field of the same name. |
| `tray_diameter` | string | `"0.00"` | Same meaning as the AMS tray field of the same name. |
| `tray_weight` | string | `"0"` | Same meaning as the AMS tray field of the same name. |
| `xcam_info` | string (hex blob) | `"000000000000000000000000"` | Same meaning as the AMS tray field of the same name. |

## `online`

Reports the connectivity state of auxiliary printer components.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `ahb` | boolean | `false` | Whether the AHB (an auxiliary hardware board — e.g. an extended/second-nozzle control board on multi-tool printers) is currently online. |
| `rfid` | boolean | `false` | Whether the RFID reader subsystem is currently online/responsive. |
| `version` | integer | `9` | Schema/protocol version number for this `online` object's shape. |

## `ipcam`

Reports the printer's built-in camera configuration.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `ipcam_dev` | string (numeric flag as text) | `"1"` | Whether an IP camera device is present/enabled. |
| `ipcam_record` | string (enum) | `"disable"` | Whether local video recording is currently enabled (`"enable"`/`"disable"`). |
| `resolution` | string | `"1080p"` | Configured camera stream resolution. |
| `timelapse` | string (enum) | `"disable"` | Whether timelapse capture is currently enabled (`"enable"`/`"disable"`). |

## `lights_report`

An array describing the state of the printer's controllable light fixtures — one entry per light.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `node` | string | `"chamber_light"` | Identifies which light fixture this entry describes, e.g. `"chamber_light"` (main enclosure light) or `"work_light"` (a secondary/task light near the toolhead). |
| `mode` | string (enum) | `"on"` | Current mode of this light: `"on"`, and (per the sample payload's second entry) `"flashing"` — a blinking/attention state distinct from a simple on/off. An `"off"` value is implied as the counterpart to `"on"` although not shown in this sample. |

## `upgrade_state`

Reports the state of the firmware upgrade subsystem.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `sequence_id` | integer | `0` | Correlation ID for the upgrade subsystem's own internal messaging; note this is a numeric field here, unlike the string `sequence_id` used at the envelope/top level. |
| `status` | string | `"IDLE"` | Current upgrade-process state, e.g. idle vs actively downloading/flashing. |
| `progress` | string (percent as text) | `"0"` | Upgrade progress percentage. |
| `message` | string | `""` | Human-readable status/error message for the upgrade process, if any. |
| `module` | string | `"null"` | Identifies which module is being upgraded; the literal string `"null"` is used as the "nothing in progress" sentinel rather than a JSON `null`. |
| `new_version_state` | integer | `2` | Code describing whether a new firmware version is available/pending (exact enumeration not given in the source). |
| `dis_state` | integer | `0` | Display/notification state code related to the upgrade (e.g. whether a "new version available" banner should show). |
| `err_code` | integer | `0` | Upgrade error code, `0` meaning no error. |
| `force_upgrade` | boolean | `false` | Whether this pending upgrade is mandatory. Distinct from — but analogous to — the top-level `force_upgrade` field. |
| `consistency_request` | boolean | `false` | Whether a consistency check/re-sync of upgrade state has been requested. |
| `ota_new_version_number` | string | `""` | Version number of an available OTA (main firmware) update, if any. |
| `ams_new_version_number` | string | `""` | Version number of an available AMS firmware update, if any. |
| `ahb_new_version_number` | string | `""` | Version number of an available AHB (auxiliary hardware board) firmware update, if any. |

## `upload`

Reports the state of an in-progress or idle file upload (e.g. a timelapse or log upload to cloud
storage).

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `sequence_id` | string (integer as text) | `"0903"` | Correlation ID for this upload subsystem's own messaging. |
| `status` | string (enum) | `"idle"` | Current upload state, e.g. idle vs actively uploading. |
| `progress` | integer (percent) | `0` | Upload progress percentage. |
| `message` | string | `"Good"` | Human-readable status message; `"Good"` appears to be a default/healthy-state placeholder rather than an error string. |
| `oss_url` | string | `""` | Destination URL (object storage) the upload targets, once one is in progress. |
| `file_size` | integer (bytes) | `0` | Total size of the file being uploaded. |
| `finish_size` | integer (bytes) | `0` | Bytes uploaded so far. |
| `speed` | integer | `0` | Current upload transfer speed. |
| `task_id` | string | `""` | Identifier of the upload task, if any. |
| `time_remaining` | integer | `0` | Estimated time remaining for the upload to complete. |
| `trouble_id` | string | `""` | Identifier referencing a specific upload failure/trouble case, if any. |

## `xcam`

Reports the configuration of the printer's camera-assisted monitoring and safety features
("xcam" = the vision/AI subsystem, distinct from `ipcam`'s raw video stream config).

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `allow_skip_parts` | boolean | `false` | Whether the printer is permitted to skip failed individual objects/parts in a multi-part plate rather than aborting the whole print. |
| `buildplate_marker_detector` | boolean | `false` | Whether detection of the build plate's alignment/reference marker is enabled. |
| `first_layer_inspector` | boolean | `true` | Whether AI first-layer inspection (checking first-layer adhesion/quality) is enabled. |
| `halt_print_sensitivity` | string (enum) | `"medium"` | Sensitivity level for the print-halting safety checks (e.g. low/medium/high). |
| `print_halt` | boolean | `true` | Whether the printer is permitted to automatically halt a print in response to a detected vision-based fault. |
| `printing_monitor` | boolean | `true` | Whether general AI print monitoring is enabled. |
| `spaghetti_detector` | boolean | `true` | Whether detection of "spaghetti" failures (print detachment resulting in tangled extrusion) is enabled. |

## Source

- `references/OpenBambuAPI/mqtt.md` lines 137-394 (`pushing.pushall` request through the full
  `print.push_status` report payload)
