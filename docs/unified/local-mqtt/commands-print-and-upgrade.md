# Local MQTT Commands: Firmware Upgrade and Print Control

This page documents every `upgrade.*` (firmware update) and `print.*` (print job, AMS, and
calibration control) command sent by a client over the printer's local MQTT `request` topic
(`device/{serial}/request`, QoS 0 unless noted otherwise — see [`connection.md`](connection.md)).

The companion page, [`commands-ams-system-camera.md`](commands-ams-system-camera.md), covers the
AMS-mapping concept, `print.skip_objects`, `print.print_option`, `system.*`, `camera.*`, `xcam.*`,
and the temperature/fan/light convenience commands. Command sequencing/status values referenced
below (e.g. `gcode_state`) are documented in [`print-stages.md`](print-stages.md).

## Preamble: shared envelope conventions

Every command is a JSON object with a single top-level key naming the subsystem (`upgrade` or
`print`), whose value is an object containing at minimum:

- **`sequence_id`** (string) — request correlation ID. The printer echoes it back verbatim in the
  matching `report` payload. Increment it by 1 per command as good practice for correlating reports
  to requests; the printer does not require unique or incrementing values to process a command (see
  [`connection.md`](connection.md#7-sequence_id-handling)). This applies uniformly to every command
  documented below and is not repeated per-command.
- **`command`** (string) — the sub-command name the firmware dispatches on.

Reports mirror the request's `sequence_id` and `command`, and add a `result` field (`"success"` or
an error string, treated case-insensitively) plus an optional `reason` field not guaranteed to be
present for every command. Below, "generic report envelope" refers to this pattern; several
commands are documented only as returning that generic shape with no command-specific extra fields.
Where a report shape has not been established at all, that is called out explicitly rather than
guessed at.

---

## Firmware Upgrade (`upgrade.*`)

### upgrade.upgrade_confirm

Confirms/triggers a step of the firmware upgrade sequence.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"upgrade_confirm"`. |
| `src_id` | int | Identifies the requesting client, e.g. `1` for the slicer or `2` for an app/cloud-initiated request. |
| `module` | string | Always `"ota"`. |
| `reason` | string | Always `""` (unset). |
| `result` | string | Always `"success"` (template default, never conditionally set). |
| `upgrade_type` | int | Enumerates the OTA trigger type, e.g. `4`. |
| `url` | string | The signed-manifest URL for the firmware package, e.g. `.../upgrade/device/{model}/{version}/product/{hash}/{stamp}.json.sig`, typically built by substituting model/version/hash/timestamp into a template derived from Bambu's public firmware update-check page. |
| `version` | string | The firmware version string being confirmed. |

Fuller example:

```json
{
  "upgrade": {
    "command": "upgrade_confirm",
    "module": "ota",
    "reason": "",
    "result": "success",
    "sequence_id": "0",
    "src_id": 2,
    "upgrade_type": 4,
    "url": "https://public-cdn.bblmw.com/upgrade/device/{model}/{version}/product/{hash}/{stamp}.json.sig",
    "version": "{version}"
  }
}
```

Minimal shape (only the required fields):

```json
{"upgrade": {"command": "upgrade_confirm", "src_id": 2}}
```

**Report**

Not established.

**Version-gate pitfall.** Before publishing this command, a client typically reads the available
new firmware version (from `print.upgrade_state.new_ver_list`'s `"ota"` entry) and should refuse to
proceed with the upgrade above a safety threshold (e.g. `"1.08"`) unless the caller explicitly
overrides that check. Implementing that comparison as a **plain string comparison** rather than a
semantic-version comparison is a known trap: it happens to agree with numeric order for
zero-padded, same-length version strings, but is fragile for version strings with a different
number of digits/format.

### upgrade.consistency_confirm

Another acknowledgement step of the firmware upgrade sequence, structurally identical to
`upgrade_confirm`.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"consistency_confirm"`. |
| `src_id` | int | Identifies the requesting client. `1` when sent by the slicer. |

**Report**

Not established.

### upgrade.start

Kicks off installation of a firmware package.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"start"`. |
| `src_id` | int | Identifies the requesting client. `1` when sent by the slicer. |
| `url` | string | Download URL for the firmware package/signature file to install. |
| `module` | string | Which module the firmware targets: `"ota"` (main printer firmware) or `"ams"` (AMS unit firmware). |
| `version` | string | Target firmware version string. |

**Report**

Not established.

### upgrade.get_history

Retrieves the printer's firmware upgrade history, including currently-installed and available
firmware versions for the printer itself and any attached AMS units.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"get_history"`. |

Minimal request, no extra fields: `{"upgrade": {"command": "get_history"}}`.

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

The local cache of this report (`upgrade.firmware_optional`) is what a downgrade flow reads back
out — see `upgrade.upgrade_history` below.

### upgrade.upgrade_history (a.k.a. "Trigger downgrade")

Triggers installation of a specific historical firmware entry (a downgrade), sourced from a prior
`get_history` report.

1. Requires a locally-cached firmware history (populated by a prior `get_history` report); if none
   is available, this should fail client-side without publishing anything.
2. Requires finding, within that cached history, an entry whose `firmware.version` equals the
   requested target version; if not found, fail client-side without publishing.
3. Otherwise publish:

```json
{
  "upgrade": {
    "command": "upgrade_history",
    "src_id": 2,
    "firmware_optional": {"firmware": { "...": "the matched firmware object from get_history" }}
  }
}
```

| Field | Type | Meaning |
|---|---|---|
| `command` | string | `"upgrade_history"` — note this reuses the *report*-side naming from `get_history` rather than a `downgrade`-named command, likely reflecting that the firmware's downgrade trigger works as "apply this specific historical firmware entry." |
| `src_id` | int | Always `2`. |
| `firmware_optional.firmware` | object | The full matched firmware-history entry (as returned by `get_history`) for the version being downgraded to. |

**Report**

Not established.

### info.get_version

Not an `upgrade.*` or `print.*` command (its top-level key is `info`), but grouped here because it
is used as part of the firmware/version-check workflow that gates `upgrade.upgrade_confirm` /
`upgrade.upgrade_history` above.

**Request**

```json
{"info": {"sequence_id": "0", "command": "get_version"}}
```

No additional fields. Issued automatically on every (re)connect (see [`connection.md`](connection.md)
for the connect-time handshake), and can also be requested standalone at any time.

**Report**

Arrives as an `info` payload with `info.command == "get_version"`, containing firmware/hardware/
module version info. Full report field breakdown is out of scope for this page — see the unified
state-schema documentation.

---

## Print Control (`print.*`)

### print.stop / print.pause / print.resume

Aborts/pauses/resumes the currently running print. All three take no payload beyond the generic
envelope.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | `"stop"`, `"pause"`, or `"resume"`. |
| `param` | string | Always empty (`""`) when present; unused by these commands. |

```json
{"print": {"sequence_id": "0", "command": "pause"}}
```

**Report**

See generic report envelope.

**Gating.** `pause` is only meaningful while `gcode_state == "RUNNING"`; `resume` only while
`gcode_state == "PAUSE"`; `stop` while `gcode_state` is `"RUNNING"` or `"PAUSE"`. See
[`print-stages.md`](print-stages.md) for the full `gcode_state` state machine.

These three commands are recommended to be published at MQTT QoS 1 for priority delivery, rather
than the QoS 0 used elsewhere on the request topic; QoS 0 has also been observed to work reliably
here.

**Idempotency.** A well-behaved client checks the printer's current `gcode_state` before publishing
`pause`/`resume`: if already in the target state, treat the call as a no-op success and skip
publishing, rather than sending a redundant command. `stop` does not need this guard.

### print.ams_change_filament

Instructs the printer to switch the active filament using the AMS (tool/filament change to a
specific tray), or to load/unload an external spool.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_change_filament"`. |
| `target` | int | ID of the destination filament tray, encoded as `ams_id*4 + slot_id` when loading from an AMS tray; `254` when loading from an external spool; `255` for **unload** (used for both `slot_id` and `target` on unload). |
| `curr_temp` | number | Current/old nozzle print temperature (°C), before the change. |
| `tar_temp` | number | Target/new nozzle print temperature (°C) required for the incoming filament. |
| `ams_id` | int | AMS unit index (0-based), or `255` for an external spool, or `255 - i` for a second external spool slot (H2-series dual external spool). |
| `slot_id` | int | Tray index within the AMS (0-based), or `0`/`255` for external-spool/unload cases. |

```json
{
  "print": {
    "command": "ams_change_filament",
    "sequence_id": "0",
    "ams_id": 0,
    "slot_id": 1,
    "target": 1,
    "curr_temp": 0,
    "tar_temp": 220
  }
}
```

**Report**

Not established.

**Firmware/model gating.** Requires AMS tray-switch support. Printers without it must fall back to
an older per-tray G-code mechanism.

| Model family | Tray-switch command supported when |
|---|---|
| P1 (P1P/P1S) | firmware ≥ `01.02.99.10` |
| X1E | never (unknown support) |
| X1/X1C | firmware ≥ `01.05.06.01` |
| A1/A1mini, A2L, H2-series, P2S, X2D | always supported |

**External-spool convenience shape.** Loading/unloading the external spool targets `255` (load) or
`254` (unload) with a fixed nozzle temperature rather than the temperature of the filament actually
being swapped:

```json
{"print": {"command": "ams_change_filament", "target": 255, "curr_temp": 215, "tar_temp": 215}}
```
```json
{"print": {"command": "ams_change_filament", "target": 254, "curr_temp": 215, "tar_temp": 215}}
```

Hardcoding `curr_temp`/`tar_temp` to a fixed value (e.g. `215`°C) regardless of the filament
actually being loaded/unloaded is a simplification worth avoiding in a new client — the field is
meant to carry the actual target temperature for the incoming filament, which matters for low-temp
materials like TPU or high-temp engineering filaments.

### print.ams_get_rfid

Requests that the printer read the RFID tag embedded in a filament spool loaded in a given AMS
tray.

**Caveat:** the request/report correlation field for this specific command has been observed using
the camelCase key `sequenceId` rather than the usual snake_case `sequence_id`; treat this as
unresolved without a packet capture, and be prepared to accept either. See
[Caveats](../caveats.md).

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequenceId` | string | Request correlation ID (camelCase). |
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

**Firmware/model gating and fallback.** Where dedicated RFID-read support isn't available, fall
back to raw G-code `M620 R{global_tray_index}\n` (sent via `print.gcode_line`, see below), where
`global_tray_index = ams_id*4 + slot_id`.

| Model family | Dedicated RFID-read command supported when |
|---|---|
| A1/A1mini | firmware ≥ `01.06.00.00` |
| P1 | firmware ≥ `01.08.01.00` |
| X1E | never (unknown) |
| X1/X1C | firmware ≥ `01.09.00.00` |
| others (A2L, H2-series, P2S, X2D) | always supported |

### print.ams_user_setting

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

Not established.

### print.ams_filament_setting

Changes the stored filament profile/settings for one specific tray in one specific AMS unit (or the
external spool).

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_filament_setting"`. |
| `ams_id` | int | Index of the AMS unit, or `255` for the external spool. |
| `tray_id` | int | Index of the tray within that AMS unit (0-based), or `254` for the external spool. |
| `tray_info_idx` | string | Identifier of the filament profile/preset being applied to the tray. Defaults to `""` when not otherwise supplied. |
| `tray_color` | string | Filament color, hex-encoded as `RRGGBBAA` (alpha channel always forced to `FF`). Accept input with or without a leading `#`, and uppercase before sending. |
| `nozzle_temp_min` | int | Minimum nozzle temperature (°C) recommended for this filament. Common default: `200`. |
| `nozzle_temp_max` | int | Maximum nozzle temperature (°C) recommended for this filament. Common default: `240`. |
| `tray_type` | string | Filament material type, e.g. `"PLA"`, `"ABS"`. |

```json
{
  "print": {
    "sequence_id": "0",
    "command": "ams_filament_setting",
    "ams_id": 0,
    "tray_id": 0,
    "tray_info_idx": "",
    "tray_color": "000000FF",
    "nozzle_temp_min": 0,
    "nozzle_temp_max": 0,
    "tray_type": "PLA"
  }
}
```

**Report**

Not established.

**Requires** either a non-empty AMS tray or the external spool (refuse to run against an empty AMS
tray), and AMS support when not targeting the external spool.

**Convenience defaults.** A common wrapper shape targets the external spool by default
(`ams_id=255`, `tray_id=254`), validates the color string is exactly 6 hex characters before
appending the forced `FF` alpha, and pulls `tray_info_idx`/`nozzle_temp_min`/`nozzle_temp_max`/
`tray_type` from a filament-preset table keyed by material (e.g. `"GFA00", 190, 230, "PLA"` for a
basic PLA preset).

### print.ams_control

Sends a basic AMS-wide control action.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_control"`. |
| `param` | string | Action to perform: `"resume"`, `"reset"`, `"pause"`, or `"done"` (used to signal an AMS filament-load/change wizard step is complete). |

```json
{"print": {"sequence_id": "0", "command": "ams_control", "param": "resume"}}
```

**Report**

Not established.

`param: "resume"` resumes/retries an AMS filament-load operation waiting on user action (e.g. after
clearing a jam); `param: "done"` signals completion of a filament-load wizard step.

### print.ams_filament_drying

AMS 2 Pro / AMS HT dryer control.

**Request**

| Field | Type | Required/Range | Meaning |
|---|---|---|---|
| `sequence_id` | string | — | Request correlation ID. |
| `command` | string | — | Always `"ams_filament_drying"`. |
| `ams_id` | int | required | AMS unit index. |
| `temp` | int | start only; `45`–`85` (`≤ 65` unless the unit is specifically an "AMS HT" model) | Drying target temperature in °C. |
| `cooling_temp` | int | start only; typically `45` | Must be at least 45 or the command is ignored. |
| `duration` | int | start only; `1`–`24` | Drying duration in hours. |
| `humidity` | int | typically `0` | Present in the payload but not commonly set to anything else. |
| `mode` | int | `1` = start drying, `0` = stop drying | |
| `rotate_tray` | bool | start only; default `false` | Whether to periodically rotate/index the tray during drying. |

```json
{
  "print": {
    "sequence_id": "0",
    "command": "ams_filament_drying",
    "ams_id": 0,
    "temp": 55,
    "cooling_temp": 45,
    "duration": 4,
    "humidity": 0,
    "mode": 1,
    "rotate_tray": false
  }
}
```

**Report**

Not established.

Only valid for AMS models such as "AMS 2 Pro" or "AMS HT". Model/firmware gating:

| Model family | Drying-settings command supported when |
|---|---|
| P2S | firmware ≥ `01.01.50.40` |
| H2C | firmware ≥ `01.01.50.00` |
| all others | not supported |

(Separately, AMS drying data/capability in general, as opposed to this settings command
specifically, is available on all models except A1 below fw `01.06.10.33` and P1 below fw
`01.07.50.18`, and unsupported on X1E.)

### print.print_speed

Selects one of the printer's four fixed print-speed presets.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"print_speed"`. |
| `param` | string | Speed preset level, sent as a string digit: `"1"` = silent, `"2"` = standard, `"3"` = sport, `"4"` = ludicrous. |

**Report**

See generic report envelope.

No model/firmware gating found — assumed universal.

**Range.** The printer expects one of `"1"`–`"4"`; a client should validate the level client-side
before publishing, since an out-of-range value would otherwise be sent to the printer as-is.

### print.gcode_file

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

**Caveats.** On some printer models/firmware, two other operations documented elsewhere on this
page must be triggered via this command pointed at a fixed on-printer script, rather than via their
own dedicated commands:
- Calibration: `/usr/etc/print/auto_cali_for_user.gcode` (see `print.calibration` below).
- Filament unload: `/usr/etc/print/filament_unload.gcode` (see `print.unload_filament` below).

### print.gcode_line

Sends one or more raw G-code lines for the printer to execute immediately (not a print job start).
This is the generic raw-G-code channel — several higher-level operations are implemented purely by
formatting a G-code string and sending it through this same command.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"gcode_line"`. |
| `param` | string | Raw G-code to execute. Multiple commands can be sent in one payload by separating lines with `\n`. |
| `user_id` | string | Optional caller-supplied identifier. |

```json
{"print": {"sequence_id": "0", "command": "gcode_line", "param": "G28\n"}}
```

**Report**

See generic report envelope.

**G-code operations built on this channel:**

- **Free-form G-code**: `param = f"{command}\n"`.
- **Axis jog / homing**:
  - `"G28\n"` for a full home.
  - Otherwise, for a relative jog:
    ```
    M211 S
    M211 X1 Y1 Z1
    M1002 push_ref_mode
    G91
    G1 {axis}{distance}.0 F{speed}
    M1002 pop_ref_mode
    M211 R
    ```
    with `axis` ∈ `{X, Y, Z}`, `distance` (integer, `abs(distance) <= 100`, sign flipped for Y/Z on
    non-CoreXY printers), and `speed` = `900` for Z, `3000` otherwise. Reject an invalid axis or
    `|distance| > 100` client-side before publishing.
- **Extrude/retract**: `"M83 \nG0 E{distance}.0 F900\n"`, `distance = +10` for extrude / `-10` for
  retract. Block client-side if the active nozzle temperature is below 170°C unless explicitly
  overridden.
- **AMS RFID read fallback** (only where dedicated RFID-read support is unavailable — see
  `print.ams_get_rfid` above): `"M620 R{global_tray_index}\n"`, where `global_tray_index =
  ams_id*4 + slot_id`.

**Further G-code-based convenience commands.** Temperature-setting, fan speed, light on/off,
bed-height jog, and homing are all also implemented as raw G-code sent through this same
`gcode_line` channel — documented in
[`commands-ams-system-camera.md`](commands-ams-system-camera.md) alongside the rest of the
temperature/fan/light command surface.

**Validation.** When sending raw G-code, validate each line before publishing:
1. Strip everything from the first `;` onward (comment removal), then strip whitespace.
2. If the remaining line is empty, or does not match `^[GM]\d+` (must start with `G` or `M`
   immediately followed by one or more digits, e.g. `G28`, `M104`), reject the line.
3. Every whitespace-separated parameter token after the command must match `^[A-Z]-?\d+(\.\d+)?$`
   (a single uppercase letter, optional `-`, one or more digits, optional decimal fraction, e.g.
   `S200`, `Z-1.5`) or reject the line.

A failed validation should raise/error rather than silently drop the line.

**Pitfall to avoid.** A `set_auto_step_recovery` style toggle is sometimes implemented by publishing
`{"print": {"command": "gcode_line", "auto_recovery": true}}` — i.e. using the `gcode_line` command
name but supplying an `auto_recovery` boolean field instead of a `param` G-code string. This does
not match either `gcode_line`'s documented shape or `print.print_option`'s (which is the command
that actually owns the `auto_recovery` toggle, documented in
[`commands-ams-system-camera.md`](commands-ams-system-camera.md)) — publish `auto_recovery` through
`print.print_option` instead.

### print.calibration

Starts the printer's calibration routine(s), selected via a bitmask.

**Caveats:**
- On some printer models/firmware, calibration must instead be triggered via `print.gcode_file`
  pointing at `/usr/etc/print/auto_cali_for_user.gcode` (see above).
- The `option` field is a bitmask: bit 0 (value `1`) = lidar calibration, bit 1 (value `2`) = bed
  levelling, bit 2 (value `4`) = vibration compensation, bit 3 (value `8`) = motor noise
  cancellation. Bits are OR'd together to request multiple steps in one call.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"calibration"`. |
| `option` | int | Bitmask of calibration steps to run: bit 0 = lidar calibration, bit 1 = bed levelling, bit 2 = vibration compensation, bit 3 = motor noise cancellation. |

**Report**

Not established.

**Convenience defaults.** A common wrapper exposes named toggles for bed levelling, vibration
compensation, and motor noise cancellation (each `True` by default, combining to `option = 2 | 4 | 8
= 14`), but omits a toggle for lidar calibration (bit 0) — requesting lidar calibration requires a
raw `print.calibration` call with `option` including `1`.

### print.unload_filament

Unloads the currently loaded filament from the extruder/nozzle. This is distinct from unloading via
`print.ams_change_filament` with `target: 254`/`255` (see above) — that command targets AMS/
external-spool tray selection, whereas this dedicated command takes no target parameter at all.

**Caveat:** on some printer models/firmware, this must instead be triggered via `print.gcode_file`
pointing at `/usr/etc/print/filament_unload.gcode` (see above).

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"unload_filament"`. |

**Report**

Not established.

### print.project_file

Starts printing a "project" — a plate baked out of a sliced `.3mf` project file — as opposed to a
bare G-code file. This is the command used to kick off ordinary prints sliced with Bambu Studio.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"project_file"`. |
| `param` | string | Path within the project archive to the sliced plate G-code, e.g. `"Metadata/plate_X.gcode"` where `X` is the plate index (defaulting to `1`). |
| `project_id` | string | Cloud project identifier. Always `"0"` for local (non-cloud-tracked) prints. |
| `profile_id` | string | Cloud slicing-profile identifier. Always `"0"` for local prints. |
| `task_id` | string | Cloud task identifier. Always `"0"` for local prints. |
| `subtask_id` | string | Cloud subtask identifier. Always `"0"` for local prints. |
| `subtask_name` | string | Display name for the print job/subtask, typically the file's base name. |
| `file` | string | Filename to print. Not strictly needed when `url` already specifies a full filepath, but harmless to always include. |
| `url` | string | Location of the `.3mf` project file, as a URL whose root/protocol varies by storage location: `"file:///mnt/sdcard"` for the printer's own storage, `"ftp:///myfile.3mf"` or `"ftp:///cache/myotherfile.3mf"` for a file on an SD card via the printer's local FTP server. `ftp:///{filepath}` is used for H2C/H2S/H2D; `file:///sdcard/{filepath}` for legacy-SD-card families (X1/X1C/X1E/P1P/P1S/A1/A1mini). |
| `md5` | string | MD5 checksum of the project file, used by the printer to verify file integrity before printing. |
| `timelapse` | bool | Whether to record a timelapse of this print. |
| `bed_type` | string | Build plate type. `"auto"` lets the printer auto-detect what's physically installed; a fixed plate type (e.g. `"textured_plate"`) can be sent instead but should reflect what's actually installed to avoid mismatched calibration. |
| `bed_leveling` | bool | Whether to run bed levelling calibration before printing. The wire field is spelled with a single L (`bed_leveling`); a double-L `bed_levelling` spelling has also been documented — see [Caveats](../caveats.md). |
| `flow_cali` | bool | Whether to run flow-rate calibration before printing. |
| `vibration_cali` | bool | Whether to run vibration compensation calibration before printing. |
| `layer_inspect` | bool | Whether to enable first-layer inspection during the print. |
| `ams_mapping` | array of int | Maps the project's sliced filament slots to physical AMS trays. Full encoding documented in [`commands-ams-system-camera.md`](commands-ams-system-camera.md#ams-mapping-configuration-ams_mapping). |
| `use_ams` | bool | Whether to source filament from the AMS for this print (vs. the external/manual spool holder). |
| `skip_objects` | array of int or null | Embeds a skip-list directly in the `project_file` payload (see `print.skip_objects` in `commands-ams-system-camera.md` for the equivalent standalone command). Send `null`/omit rather than an empty array when there's nothing to skip. |

```json
{
  "print": {
    "sequence_id": 0,
    "command": "project_file",
    "param": "Metadata/plate_1.gcode",
    "url": "ftp:///my_model.3mf",
    "bed_type": "auto",
    "timelapse": false,
    "bed_leveling": true,
    "flow_cali": true,
    "vibration_cali": true,
    "layer_inspect": true,
    "use_ams": false,
    "ams_mapping": [0],
    "subtask_name": "my_model.3mf",
    "profile_id": "0",
    "project_id": "0",
    "subtask_id": "0",
    "task_id": "0"
  }
}
```

**Report**

See generic report envelope.
