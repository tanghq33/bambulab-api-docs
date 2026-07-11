# Local MQTT Commands: AMS Mapping, System, Camera, XCam, and Temperature/Fan/Light Control

This page covers the `ams_mapping` concept, `print.skip_objects`, `print.print_option`,
`system.*`, `camera.*`, `xcam.*` commands, and the temperature/fan/light/airflow control surface.

The companion page, [`commands-print-and-upgrade.md`](commands-print-and-upgrade.md), covers
firmware upgrade commands and the core `print.*` job-control/AMS-filament commands (stop, pause,
resume, gcode/project file start, calibration, `ams_change_filament`, `ams_filament_setting`,
etc.). See that page for the shared envelope conventions (including `sequence_id` handling, which
applies equally to every command on this page) and for [`print-stages.md`](print-stages.md)
cross-references.

All requests are published to the printer's local MQTT request topic as a single top-level key
(`print`, `system`, `camera`, or `xcam`) containing a `sequence_id` and `command` field, matching
the general request/report envelope used across the local MQTT command set. See
[`connection.md`](connection.md) for topic/QoS/session details.

## AMS Mapping Configuration (`ams_mapping`)

`ams_mapping` is not a standalone command — it's a parameter embedded inside print-start commands
(specifically `print.project_file`, documented on the companion page) that tells the printer which
physical AMS slot to pull each filament color from for a multi-color/multi-material job.

### Structure

```json
{
  "print": {
    "ams_mapping": [-1, -1, -1, 1, 0]
    // ... rest of print command
  }
}
```

### How it works

The array is fixed-length (5 elements, supporting up to 4 filament colors) and uses a
**right-aligned / reverse-indexed** layout:

- Each **position** in the array corresponds to a color slot in the sliced print file, but filled
  from the **end of the array backwards** rather than from the start.
- Each **value** at a position is the physical AMS slot number (0-3 for a standard 4-slot AMS)
  that should supply that color.
- A value of **`-1`** marks a position as unused/padding.

| Colors used | Array pattern | Meaning |
|---|---|---|
| 1 color | `[-1, -1, -1, -1, X]` | The single color is fed from AMS slot `X` |
| 2 colors | `[-1, -1, -1, X, Y]` | Colors map to AMS slots `X` and `Y` respectively |
| 3 colors | `[-1, -1, X, Y, Z]` | Colors map to AMS slots `X`, `Y`, and `Z` respectively |
| 4 colors | `[-1, W, X, Y, Z]` | Colors map to AMS slots `W`, `X`, `Y`, and `Z` respectively |

### Rules and caveats

- The array must always be sent with all 5 elements — never truncated to just the colors in use.
- Unused leading positions must be padded with `-1`; only the trailing N positions (N = number of
  colors actually used by the sliced file) carry real slot numbers.
- AMS slot numbers are zero-indexed (`0`-`3`).
- Color indices from the slicer/print file are also zero-indexed, but they are mapped onto the
  array from the right, not the left.
- If the mapping doesn't correctly reflect what's loaded, the printer does not reject the job
  outright — it starts, then pauses when it reaches a color it can't resolve correctly, so the
  mapping must be validated against what's physically loaded in the AMS before sending.
- `use_ams` must be set to `true` in the same print command whenever `ams_mapping` is supplied, or
  the mapping is ignored.

Use the full 5-element right-aligned encoding described above as the defensive default when
building `ams_mapping`. A simpler variable-length `list[int]` (e.g. just `[0]` for a single color
fed from slot 0) has also been observed working for single/sequential-color jobs, but is not
confirmed to generalize to arbitrary multi-color jobs with gaps; see [Caveats](../caveats.md).

## print.skip_objects

Cancels one or more objects (by object ID, as assigned in the sliced file's `slice_info.config`)
for the remainder of the current print, without stopping the whole job.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"skip_objects"` |
| `timestamp` | number (unix time) | no | Appears optional in practice |
| `obj_list` | array of int | yes | Object IDs to cancel/skip |

```json
{
  "print": {
    "sequence_id": "0",
    "command": "skip_objects",
    "timestamp": "{unix_timestamp}",
    "obj_list": [206]
  }
}
```

`timestamp` can be omitted entirely; a minimal request also works:

```json
{"print": {"sequence_id": "0", "command": "skip_objects", "obj_list": [3, 7]}}
```

**Input validation.** Validate `obj_list` client-side before publishing: accept an int, a
comma-separated string (optionally bracketed, e.g. `"[3,7]"`), or a list/tuple, and normalize to a
`list[int]`; reject non-digit input rather than publishing garbage.

**Report**

No dedicated report envelope — the change surfaces as an update to the general status push
(`pushing.pushall`), specifically its `s_obj` field:

| Field | Type | Meaning |
|---|---|---|
| `s_obj` | array of int | Object IDs that have been skipped/canceled so far |

```json
{ "s_obj": [206] }
```

See [`print-stages.md`](print-stages.md) for how this fits into the overall print-status push
schema.

## print.print_option

Toggles one of several boolean printer-behavior settings.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"print_option"` |
| *(option name)* | bool | yes | One of: `auto_recovery`, `air_print_detect`, `filament_tangle_detect`, `nozzle_blob_detect`, `sound_enable` — the key present is the setting being changed, and its value is the desired on/off state |

```json
{
  "print": {
    "sequence_id": "0",
    "command": "print_option",
    "auto_recovery": true
  }
}
```

`sound_enable` toggles whether the printer beeps on prompts/notifications during a print:

```json
{"print": {"sequence_id": "0", "command": "print_option", "sound_enable": true}}
```

**Model/firmware gating.** Prompt-sound support is generally available on A1/A1mini, A2L,
H2-series, P2S, and X2D printers, additionally gated on the printer not currently requiring MQTT
command signing.

**Report**

No dedicated report payload — follows the printer's standard/basic acknowledgment structure (a
`result` field indicating success, no additional fields specific to this command).

**Command name pitfall.** A toggle intended for `auto_recovery` is sometimes mistakenly sent via
`print.gcode_line` (`{"print": {"command": "gcode_line", "auto_recovery": true}}`) instead of
`print.print_option` — the wrong `command` value paired with the right field name, which does not
match either command's documented shape. Use `print.print_option` for this field.

## Prompt Sound / Buzzer Control (`print.buzzer_ctrl`)

Despite controlling audible alerts (thematically adjacent to `print_option`'s `sound_enable`
above), this is a distinct command sent under the `print` top-level key.

**Request**

| Field | Type | Meaning |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"buzzer_ctrl"`. |
| `mode` | int | `0` = silent, `1` = alarm (fire alarm), `2` = beeping (attention beep). |
| `reason` | string | Always empty string `""`. |

```json
{"print": {"sequence_id": "0", "command": "buzzer_ctrl", "mode": 0, "reason": ""}}
```

Supported on the H2-series family (H2C/H2D/H2DPRO/H2S). Two direct actions: "silence" (`mode: 0`
alone) and "fire alarm" (`mode: 1` alone). An "attention beep" needs a reset first: publish `mode:
0` then `mode: 2` back-to-back for it to work properly.

**Report**

Not established.

## Air Duct / Filtration Mode (`print.set_airduct`)

**Request**

| Field | Type | Meaning |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"set_airduct"`. |
| `modeId` | int | Air duct mode: `0` = cooling, `1` = heating, `2` = laser. |
| `submode` | int | Typically `-1` (unset); meaning/valid range beyond "unset" is not established. |

```json
{"print": {"sequence_id": "0", "command": "set_airduct", "modeId": 1, "submode": -1}}
```

**Gating.** Airduct mode (filter/heating/cooling) is present on H2-series, P2S, and X2D printers.

**Report**

Not established.

## system.ledctrl (chamber/work/heatbed light control)

Controls the printer's chamber light, work (nozzle-area) light, or heatbed light, depending on
model.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"ledctrl"` |
| `led_node` | string | yes | `"chamber_light"` or `"work_light"`, and on some models `"chamber_light2"` (second chamber light, dual-light H2-series/X2D printers) or `"heatbed_light"` (H2-series only). |
| `led_mode` | string | yes | `"on"`, `"off"`, or `"flashing"`. |
| `led_on_time` | int (ms) | yes | LED on-duration; only meaningful in `"flashing"` mode, but must always be present (e.g. `500` for a steady chamber light, `0` for a heatbed light). |
| `led_off_time` | int (ms) | yes | LED off-duration; same notes as `led_on_time`. |
| `loop_times` | int | yes | Number of times to repeat the flash loop; only meaningful in `"flashing"` mode (`0` when not blinking). |
| `interval_time` | int (ms) | yes | Interval between flash loops (`0` when not blinking). |

```json
{
  "system": {
    "sequence_id": "0",
    "command": "ledctrl",
    "led_node": "chamber_light",
    "led_mode": "on",
    "led_on_time": 500,
    "led_off_time": 500,
    "loop_times": 1,
    "interval_time": 1000
  }
}
```

**Report**

No dedicated report payload — follows the printer's standard/basic acknowledgment structure.

**Model gating and multi-light behavior.**

| Constant | `led_node` | `led_mode` |
|---|---|---|
| Chamber light on | `chamber_light` | `on` |
| Chamber light off | `chamber_light` | `off` |
| Chamber light 2 on | `chamber_light2` | `on` |
| Chamber light 2 off | `chamber_light2` | `off` |
| Heatbed light on | `heatbed_light` | `on` |
| Heatbed light off | `heatbed_light` | `off` |

On dual-chamber-light printers (H2-series and X2D), drive both the primary `chamber_light` command
and the corresponding `chamber_light2` command together as one logical "chamber light" control.
`heatbed_light` is only available on H2-series printers.

**Minimal request.** `led_mode` is the only field strictly required to change a light's state;
`led_node` and the four timing fields can be omitted for a simple on/off toggle, though omitting
`led_node` means relying on the printer's default light target rather than addressing a specific
one — send it explicitly when controlling a specific light on a multi-light printer:

```json
{"system": {"led_mode": "off"}}
```
```json
{"system": {"led_mode": "on"}}
```

## system.get_access_code

Retrieves the printer's LAN access code (the credential used to authenticate the local MQTT
connection).

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"get_access_code"` |

```json
{"system": {"sequence_id": "0", "command": "get_access_code"}}
```

Minimal request, no extra fields: `{"system": {"command": "get_access_code"}}`.

**Report**

| Field | Type | Meaning |
|---|---|---|
| `sequence_id` | string | Echoed request sequence ID |
| `command` | string | `"get_access_code"` |
| `access_code` | string | The printer's LAN access code |
| `result` | string | `"success"` on success |

```json
{
  "system": {
    "sequence_id": "0",
    "command": "get_access_code",
    "access_code": "{ACCESS_CODE}",
    "result": "success"
  }
}
```

**Local reconciliation.** A client that already holds the access code it connected with can compare
it against the most recently reported `system.command` value: if no such report exists, fall back
to the stored code; if the reported code differs from the stored one, treat this as an inconsistent
state worth surfacing (log an error) and prefer the freshly-reported code over the stored one.

## system.set_accessories (nozzle)

Reports/updates the nozzle type and diameter currently installed, as an accessory update under the
`set_accessories` command family.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `accessory_type` | string | yes | `"nozzle"` — identifies which accessory this update targets |
| `command` | string | yes | `"set_accessories"` |
| `nozzle_diameter` | number (mm) | yes | Installed nozzle diameter, e.g. `0.4` |
| `nozzle_type` | string | yes | `"stainless_steel"` or `"hardened_steel"` |

```json
{
  "system": {
    "sequence_id": "0",
    "accessory_type": "nozzle",
    "command": "set_accessories",
    "nozzle_diameter": 0.4,
    "nozzle_type": "stainless_steel"
  }
}
```

No report structure established for this command.

## system.get_accessories

Read-only counterpart to `set_accessories`.

**Request**

```json
{"system": {"sequence_id": "0", "command": "get_accessories", "accessory_type": "none"}}
```

| Field | Type | Meaning |
|---|---|---|
| `accessory_type` | string | `"none"` is used as a wildcard/unfiltered query value. |

Currently only known to be relevant on X1-family printers.

**Report**

Not established.

## system.reboot

Reboots the printer.

```json
{"system": {"command": "reboot"}}
```

Sending this reboots the printer and may require the MQTT client to manually reconnect afterward,
since the printer's network stack (and therefore the broker connection) goes down along with the
reboot.

**Report**

Not established.

## camera.ipcam_record_set

Enables or disables local recording of the print via the printer's built-in camera.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"ipcam_record_set"` |
| `control` | string | yes | `"enable"` or `"disable"` |

```json
{"camera": {"sequence_id": "0", "command": "ipcam_record_set", "control": "enable"}}
```

**Report**

No dedicated report payload — follows the printer's standard/basic acknowledgment structure.

**Naming note.** This command toggles on-printer video *recording*, not timelapse capture — do not
confuse it with `camera.ipcam_timelapse` below, which is the dedicated timelapse-specific command.
A convenience method named around "timelapse" that actually calls `ipcam_record_set` is a naming
mismatch to watch for when building or consuming a client around this command.

## camera.ipcam_timelapse

Enables or disables timelapse capture of the print via the printer's built-in camera. See the
naming caveat above for a related but distinct command.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"ipcam_timelapse"` |
| `control` | string | yes | `"enable"` or `"disable"` |

```json
{"camera": {"sequence_id": "0", "command": "ipcam_timelapse", "control": "enable"}}
```

**Report**

No dedicated report payload — follows the printer's standard/basic acknowledgment structure.

## xcam.xcam_control_set

Enables/disables and configures one of the XCam AI vision/LIDAR detection modules, and controls
whether a detected issue should pause the print automatically.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"xcam_control_set"` |
| `module_name` | string | yes | One of: `first_layer_inspector`, `buildplate_marker_detector`, `printing_monitor`, `pileup_detector`, `airprint_detector`, `clump_detector`, `spaghetti_detector` |
| `control` | bool | yes | Enables/disables the named module |
| `print_halt` | bool | yes | If `true`, the module halts the print automatically when it detects an error |

```json
{
  "xcam": {
    "sequence_id": "0",
    "command": "xcam_control_set",
    "module_name": "first_layer_inspector",
    "control": true,
    "print_halt": false
  }
}
```

**Report**

No dedicated report payload — follows the printer's standard/basic acknowledgment structure.

---

## Temperature Control

There is no dedicated MQTT command for setting temperatures directly — status pushes report
current temperatures, but changing a target temperature is done via raw G-code sent through
`print.gcode_line` (see the companion page).

### Set bed temperature

Firmware-gated by printer type and version — older firmware/printer combinations use a
fire-and-forget G-code, newer ones use a blocking "set and wait" G-code:

| Condition | G-code sent |
|---|---|
| P1P/P1S/X1E/X1C with firmware `< "01.06"`, or A1/A1_MINI with firmware `<= "01.04"` | `M140 S{temperature}\n` (fire-and-forget "set bed temp") |
| Otherwise (newer firmware, or any other printer type) | `M190 S{temperature}\n` ("set and wait" for bed temp) |

Guard the "set and wait" path: if the target is below roughly 40°C, treat it as likely accidental
and require an explicit override before sending, to avoid a long blocking wait at a temperature
that provides little benefit.

**Version-comparison pitfall.** Comparing firmware version strings (`< "01.06"`, `<= "01.04"`) as
plain **string** comparisons rather than semantic-version-aware comparisons happens to work for
these specific zero-padded, same-length version strings, but is fragile in general — the same
category of issue as the firmware-upgrade version gate documented on the companion page.

### Set nozzle temperature

Same firmware gate as bed temperature:

| Condition | G-code sent |
|---|---|
| Old-firmware branch (same thresholds as above) | `M104 S{temperature}\n` (fire-and-forget "set nozzle temp") |
| New-firmware branch | `M109 S{temperature}\n` ("set and wait" for nozzle temp) |

Guard the "set and wait" path similarly: if the target is below roughly 60°C, require an explicit
override before sending. Both guards exist to prevent long wait times from the blocking `M190`/
`M109` wait-for-temperature G-codes at low target temperatures.

---

## Fan Speed Control

Also implemented via raw G-code through `print.gcode_line`. Three independent fans are addressed by
number:

| Fan | `fan_num` |
|---|---|
| Part-cooling fan | `1` |
| Auxiliary fan | `2` |
| Chamber fan | `3` |

G-code sent: `M106 P{fan_num} S{speed}\n`.

| `speed` type | Accepted range | Value to send in `S{speed}` |
|---|---|---|
| integer | `0`–`255` inclusive | Send verbatim: `S{speed}`. |
| fraction | `0.0`–`1.0` inclusive | Convert to the 0-255 range with `round(255 * speed)`. |
| anything else | — | Reject client-side rather than publishing. |

**Formula pitfall to avoid.** Converting a 0.0–1.0 fan-speed fraction to the 0–255 G-code range
must multiply (`255 * speed`), not divide (`255 / speed`) — a divide-based implementation
coincidentally returns the correct value at `speed=1.0` (`255`), but produces an out-of-range value
at `speed=0.5` (`510` instead of ~128), and raises a divide-by-zero error at `speed=0.0` even though
zero is a valid, in-range input. The underlying `M106` G-code and its `S` parameter range (0–255)
are standard Marlin-family G-code.

---

## Motion Convenience Commands

Also implemented via raw G-code through `print.gcode_line`.

### Set bed height

```
G90
G0 Z{height}
```

Sent as a single `gcode_line` param `f"G90\nG0 Z{height}\n"`. `0` is the bed at the nozzle tip and
`256` is the bed at the bottom of the printer. `G90` sets absolute positioning mode before the
`G0 Z{height}` move.

### Auto home

Sends `G28\n` (home all axes) — the same underlying G-code as the "HOME" case of the axis-jog
command documented under `print.gcode_line` on the companion page, just exposed as a dedicated
convenience command here rather than a parameterized axis-jog call.
