# Local MQTT Commands: AMS Mapping, System, Camera, XCam, and Temperature/Fan/Light Control

This page covers the `ams_mapping` concept, `print.skip_objects`, `print.print_option`,
`system.*`, `camera.*`, `xcam.*` commands, and the temperature/fan/light/airflow control surface,
merged from all three vendored reference clients. It is the unified counterpart to
[`docs/OpenBambuAPI/local-mqtt/commands-ams-system-camera.md`](../../OpenBambuAPI/local-mqtt/commands-ams-system-camera.md),
[`docs/ha-bambulab/local-mqtt/commands.md`](../../ha-bambulab/local-mqtt/commands.md), and
[`docs/bambulabs_api/local-mqtt/commands.md`](../../bambulabs_api/local-mqtt/commands.md).

The companion page, [`commands-print-and-upgrade.md`](commands-print-and-upgrade.md), covers
firmware upgrade commands and the core `print.*` job-control/AMS-filament commands (stop, pause,
resume, gcode/project file start, calibration, `ams_change_filament`, `ams_filament_setting`,
etc.). **Note on the topic split:** `print.skip_objects` and `print.print_option` are documented
here rather than on the companion page, matching OpenBambuAPI's own file split (its
`commands-upgrade-and-print.md` ends at `print.project_file`; `skip_objects` and `print_option`
are documented in its second file alongside AMS mapping, system, and camera commands) — this
project mirrors that split for consistency across sources. See
[`commands-print-and-upgrade.md`](commands-print-and-upgrade.md) for the shared envelope
conventions (including the `sequence_id` hardcoding discrepancy, which applies equally to every
command on this page) and for [`print-stages.md`](print-stages.md) cross-references.

All requests are published to the printer's local MQTT request topic as a single top-level key
(`print`, `system`, `camera`, or `xcam`) containing a `sequence_id` and `command` field, matching
the general request/report envelope used across the local MQTT command set. See
[`connection.md`](connection.md) for topic/QoS/session details.

## AMS Mapping Configuration (`ams_mapping`)

`ams_mapping` is not a standalone command — it's a parameter embedded inside print-start commands
(specifically `print.project_file`, documented on the companion page) that tells the printer which
physical AMS slot to pull each filament color from for a multi-color/multi-material job.

### Structure (OpenBambuAPI)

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

### Rules and caveats (OpenBambuAPI)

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

### Cross-source note: a simpler variable-length form also appears in the wild

ha-bambulab's client does **not** build this fixed 5-element right-aligned array. Its
`PRINT_PROJECT_FILE_TEMPLATE` instead parses `ams_mapping` from a comma-separated string of slot
indices into a plain `list[int]`, defaulting to `[0]`, and only includes it at all when
`use_ams=True`. bambulabs_api's `start_print_3mf()` wrapper likewise just passes through whatever
list the caller supplies (default `[0]`) with no length-5/right-alignment logic. Neither of these
clients contradicts OpenBambuAPI's right-aligned encoding outright — it's possible the simple
`list[int]` these two clients send happens to work for the single/sequential-color cases they're
built for (e.g. `[0]` for one color from slot 0), while OpenBambuAPI's fixed 5-slot encoding is
the fuller form required for arbitrary multi-color jobs with gaps. This has not been reconciled
against a firmware source or packet capture — treat OpenBambuAPI's 5-element right-aligned form as
the more complete/defensive encoding to send from a new client, and the shorter forms as
"observed to work for the simple cases their client authors needed."

## print.skip_objects

Cancels one or more objects (by object ID, as assigned in the sliced file's `slice_info.config`)
for the remainder of the current print, without stopping the whole job.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"skip_objects"` |
| `timestamp` | number (unix time) | no | OpenBambuAPI: appears optional in practice |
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

ha-bambulab's `SKIP_OBJECTS_TEMPLATE` omits `timestamp` entirely:

```json
{"print": {"sequence_id": "0", "command": "skip_objects", "obj_list": [3, 7]}}
```

bambulabs_api's `skip_objects(obj_list: list[int])` likewise omits `timestamp`:

```json
{"print": {"command": "skip_objects", "obj_list": [1, 2, 3]}}
```

**Input normalization differs across clients.** ha-bambulab's HA `objects` service-call input
accepts an int, a comma-separated string (optionally bracketed, e.g. `"[3,7]"`), or a list/tuple,
normalizing it to a `list[int]` before publishing — invalid input (non-digit parts) aborts the
call without publishing anything. bambulabs_api's `skip_objects()` does **no validation** of
`obj_list` contents at all; whatever is passed in is sent through as-is.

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
| *(option name)* | bool | yes | One of: `auto_recovery`, `air_print_detect`, `filament_tangle_detect`, `nozzle_blob_detect`, `sound_enable` (per OpenBambuAPI) — the key present is the setting being changed, and its value is the desired on/off state |

```json
{
  "print": {
    "sequence_id": "0",
    "command": "print_option",
    "auto_recovery": true
  }
}
```

ha-bambulab's client only ever drives the `sound_enable` option, via `PROMPT_SOUND_ENABLE`/
`PROMPT_SOUND_DISABLE`:

```json
{"print": {"sequence_id": "0", "command": "print_option", "sound_enable": true}}
```

**Model/firmware gating (ha-bambulab).** Source comment marks this "A1 and H2D only", but the
actual runtime gate (`Features.PROMPT_SOUND`) is broader — A1/A1mini, A2L, H2-series, P2S, and
X2D — additionally gated on the printer *not* currently requiring MQTT signing (see the
`mqtt_signature_required` note under "Command gating" in the companion page's source client). This
controls whether the printer beeps on prompts/notifications during a print.

**Report**

No dedicated report payload — follows the printer's standard/basic acknowledgment structure (a
`result` field indicating success, no additional fields specific to this command).

**Known client pitfall (bambulabs_api).** `set_auto_step_recovery(auto_step_recovery=True)`
appears to intend to toggle this command's `auto_recovery` option, but as documented under
`print.gcode_line` in the companion page, it actually publishes
`{"print": {"command": "gcode_line", "auto_recovery": true}}` — the wrong `command` value
(`gcode_line` instead of `print_option`) paired with the right field name. As coded, this does not
match either command's documented shape, and is unlikely to have the caller's intended effect on
a real printer. Flagged here as an *observed client implementation issue*, not a protocol fact.

## Prompt Sound / Buzzer Control (`print.buzzer_ctrl`)

Documented only by ha-bambulab; neither OpenBambuAPI nor bambulabs_api's client covers this
command. Despite controlling audible alerts (thematically adjacent to `print_option`'s
`sound_enable` above), it is a distinct command sent under the `print` top-level key.

**Request**

| Field | Type | Meaning |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"buzzer_ctrl"`. |
| `mode` | int | `0` = silent, `1` = alarm (fire alarm), `2` = beeping (attention beep). |
| `reason` | string | Always empty string `""` in this client. |

```json
{"print": {"sequence_id": "0", "command": "buzzer_ctrl", "mode": 0, "reason": ""}}
```

Source comment marks this "H2D only"; the actual runtime feature gate (`Features.FIRE_ALARM_BUZZER`)
restricts it to the whole H2-series family (H2C/H2D/H2DPRO/H2S), not H2D alone. Two buttons are
exposed in this client: "silence" (`mode: 0` alone) and "fire alarm" (`mode: 1` alone); a third
internal helper, "attention beep", first publishes `mode: 0` then `mode: 2` back-to-back ("need to
reset first for it to work properly" — source comment) but does not appear wired to its own UI
button in this client.

**Report**

Not documented.

## Air Duct / Filtration Mode (`print.set_airduct`)

Documented only by ha-bambulab; neither OpenBambuAPI nor bambulabs_api's client covers this
command.

**Request**

| Field | Type | Meaning |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"set_airduct"`. |
| `modeId` | int | Air duct mode: `0` = cooling, `1` = heating, `2` = laser. |
| `submode` | int | Always `-1` in this client (template default, never overridden) — meaning/valid range beyond "unset" is not established by this codebase. |

```json
{"print": {"sequence_id": "0", "command": "set_airduct", "modeId": 1, "submode": -1}}
```

**Gating.** `Features.AIRDUCT_MODE`, supported only on H2-series, P2S, and X2D printers ("Airduct
mode (Filter/Heating and Cooling) is present on P2S and H2 series" — source comment).

**Report**

Not documented.

## system.ledctrl (chamber/work/heatbed light control)

Controls the printer's chamber light, work (nozzle-area) light, or heatbed light, depending on
model.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"ledctrl"` |
| `led_node` | string | yes | OpenBambuAPI: `"chamber_light"` or `"work_light"`. ha-bambulab additionally uses `"chamber_light2"` (second chamber light, dual-light H2-series/X2D printers) and `"heatbed_light"` (H2-series only) — neither of which OpenBambuAPI documents, and ha-bambulab's client never sends `"work_light"`. These may simply be different names for an overlapping physical light across sources/models rather than a true conflict; unresolved without a packet capture across all model families. |
| `led_mode` | string | yes | `"on"`, `"off"`, or (OpenBambuAPI only) `"flashing"`. |
| `led_on_time` | int (ms) | yes | LED on-duration; only meaningful in `"flashing"` mode per OpenBambuAPI, but must always be present. ha-bambulab sends `500` for chamber lights (steady on/off in practice, not blinking) and `0` for the heatbed light. |
| `led_off_time` | int (ms) | yes | LED off-duration; same notes as `led_on_time`. |
| `loop_times` | int | yes | Number of times to repeat the flash loop; only meaningful in `"flashing"` mode. ha-bambulab always sends `0` (no blinking requested). |
| `interval_time` | int (ms) | yes | Interval between flash loops. ha-bambulab always sends `0`. |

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

**Model gating and multi-light behavior (ha-bambulab).**

| Constant | `led_node` | `led_mode` |
|---|---|---|
| `CHAMBER_LIGHT_ON` | `chamber_light` | `on` |
| `CHAMBER_LIGHT_OFF` | `chamber_light` | `off` |
| `CHAMBER_LIGHT_2_ON` | `chamber_light2` | `on` |
| `CHAMBER_LIGHT_2_OFF` | `chamber_light2` | `off` |
| `HEATBED_LIGHT_ON` | `heatbed_light` | `on` |
| `HEATBED_LIGHT_OFF` | `heatbed_light` | `off` |

Calling code always publishes the primary `CHAMBER_LIGHT_*` command, and **additionally** publishes
the corresponding `CHAMBER_LIGHT_2_*` command when the printer supports `Features.CHAMBER_LIGHT_2`
(H2-series and X2D) — i.e. dual-chamber-light printers get both lights driven together as one
logical "chamber light" entity in this client. `HEATBED_LIGHT_*` is only exposed when
`Features.HEATBED_LIGHT` is supported (H2-series only).

**Client convenience wrapper (bambulabs_api).** `turn_light_on()`/`turn_light_off()` publish a
minimal payload with only `led_mode` set, omitting `led_node`, `led_on_time`, `led_off_time`,
`loop_times`, and `interval_time` entirely:

```json
{"system": {"led_mode": "off"}}
```
```json
{"system": {"led_mode": "on"}}
```

**Known client pitfall (bambulabs_api).** Both OpenBambuAPI and ha-bambulab document every other
field (`led_node` in particular) as required (`yes`) on every `ledctrl` request. bambulabs_api's
wrapper sends neither `led_node` nor the four timing fields, nor even `command`/`sequence_id`
explicitly at the call site (they may be added elsewhere in its publish path, but are not visible
in this method). Whether the printer silently defaults the missing `led_node` to a specific light,
ignores the command, or errors is unconfirmed — flagged as an *observed client implementation
issue* since it deviates from both other sources' documented required-field set.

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

bambulabs_api's `request_access_code()` publishes the same shape with no extra fields:
`{"system": {"command": "get_access_code"}}`.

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

**Client-side companion (bambulabs_api).** `get_access_code() -> str` is a pure local read, not a
publish: it compares `self._data["system"]["command"]` (the value most recently reported by the
printer under `system.command`) against the constructor-supplied access code. If no such key is
present, returns the stored code. If present and it **differs** from the stored code, logs an
`ERROR` ("Unexpected state: our access code is {self._access}; reported is {code}") and returns
the *reported* code (not the stored one). If it matches, returns it.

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

No report structure documented in any source for this command.

**Client convenience wrapper (bambulabs_api).** `set_nozzle_info(nozzle_type: NozzleType,
nozzle_diameter: float = 0.4)` publishes the equivalent shape (field order differs, not
significant for JSON):

```json
{
  "system": {
    "accessory_type": "nozzle",
    "command": "set_accessories",
    "nozzle_diameter": 0.4,
    "nozzle_type": "hardened_steel"
  }
}
```

`nozzle_type` is `nozzle_type.value` (the `NozzleType` enum's string value — `"stainless_steel"`
or `"hardened_steel"`).

## system.get_accessories

Read-only counterpart to `set_accessories`, documented only by ha-bambulab.

**Request**

```json
{"system": {"sequence_id": "0", "command": "get_accessories", "accessory_type": "none"}}
```

| Field | Type | Meaning |
|---|---|---|
| `accessory_type` | string | Always `"none"` in this client — likely a filter value the firmware supports for narrowing the accessory query, unused here. |

Source comment marks this "X1 only currently". **Dead code as of the pinned ha-bambulab version**
— no call sites reference it outside its own definition, presumably scaffolding for a
not-yet-implemented accessories/AMS-hub enumeration feature.

**Report**

Not documented.

## system.reboot

Reboots the printer. Documented only by bambulabs_api.

```json
{"system": {"command": "reboot"}}
```

The client logs a `WARNING` ("Sending reboot command!") before publishing. Its docstring warns
this reboots the printer and may require manual reconnection of the MQTT client afterward.

**Report**

Not documented.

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

**Client convenience wrapper (bambulabs_api) — naming caveat.** `set_onboard_printer_timelapse(enable=True)`
publishes:

```json
{"camera": {"command": "ipcam_record_set", "control": "enable"}}
```

with `control` set to `"disable"` if `enable=False`. **This method's name references "timelapse"
but the command it actually sends is `ipcam_record_set` — the local-recording toggle, not
`ipcam_timelapse` (below), which is the actual timelapse-specific command documented by
OpenBambuAPI.** This looks like a naming mismatch in the client library: a caller invoking
`set_onboard_printer_timelapse()` expecting to control timelapse capture is, per this source,
actually toggling on-printer video recording instead. Flagged as an *observed client
implementation issue*, not a protocol fact — the underlying `ipcam_record_set` command itself
behaves as documented above.

## camera.ipcam_timelapse

Enables or disables timelapse capture of the print via the printer's built-in camera. Documented
only by OpenBambuAPI — no call site in either other vendored client sends this command (see the
naming caveat above for a related but distinct command that a bambulabs_api method's name
suggests, but does not actually invoke).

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
whether a detected issue should pause the print automatically. Documented only by OpenBambuAPI —
neither ha-bambulab nor bambulabs_api documents any `xcam.*` command.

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

Documented only by bambulabs_api — neither OpenBambuAPI nor ha-bambulab documents a dedicated
temperature-setting command; both instead only *read* temperature from status push payloads. All
of the following are implemented as raw G-code sent through `print.gcode_line` (see the companion
page), not as their own dedicated commands.

### `set_bed_temperature(temperature: int, override: bool = False)`

Firmware-gated by a module-level `set_temperature_support(printer_info)` helper:

```python
def set_temperature_support(printer_info: PrinterFirmwareInfo):
    printer_type = printer_info.printer_type
    if printer_type in (PrinterType.P1P, PrinterType.P1S, PrinterType.X1E, PrinterType.X1C):
        return printer_info.firmware_version < "01.06"
    elif printer_type in (PrinterType.A1, PrinterType.A1_MINI):
        return printer_info.firmware_version <= "01.04"
```

**Known client pitfall — string comparison, not semver.** The comparisons above (`< "01.06"`,
`<= "01.04"`) are plain **string** comparisons on `PrinterFirmwareInfo.firmware_version`, not
semantic-version-aware comparisons. This is reported exactly as coded, not as a hypothetical: for
zero-padded, same-length version strings like these (`"01.06"`, `"01.04"`), lexicographic string
order happens to agree with numeric order, so it likely works correctly for the specific version
strings this function currently compares against — but the pattern is fragile if a future firmware
version string has a different number of digits/format (the same category of issue as
`upgrade_firmware`'s `new_firmware >= "1.08"` check documented on the companion page).

| Condition (`set_temperature_support(...)` truthy) | G-code sent |
|---|---|
| P1P/P1S/X1E/X1C with firmware `< "01.06"`, or A1/A1_MINI with firmware `<= "01.04"` | `M140 S{temperature}\n` (fire-and-forget "set bed temp") |
| Otherwise (newer firmware, or any other printer type) | Guard: if `temperature < 40` and `override` is `False`, logs a warning and returns `False` **without publishing**. Otherwise sends `M190 S{temperature}\n` ("set and wait" for bed temp). |

### `set_nozzle_temperature(temperature: int, override: bool = False)`

Same firmware gate (`set_temperature_support`):

| Condition | G-code sent |
|---|---|
| Old-firmware branch (same thresholds as above) | `M104 S{temperature}\n` (fire-and-forget "set nozzle temp") |
| New-firmware branch | Guard: if `temperature < 60` and `override` is `False`, logs a warning and returns `False` without publishing. Otherwise sends `M109 S{temperature}\n` ("set and wait" for nozzle temp). |

Both guards exist "to prevent long wait times" from the blocking `M190`/`M109` wait-for-temperature
G-codes at low target temperatures; `override=True` bypasses the guard and sends the command
regardless of temperature.

---

## Fan Speed Control

Documented only by bambulabs_api, also implemented via raw G-code through `print.gcode_line`.

### `set_part_fan_speed(speed)` / `set_aux_fan_speed(speed)` / `set_chamber_fan_speed(speed)`

Each is a thin wrapper over `_set_fan_speed(speed, fan_num)`:

| Method | `fan_num` |
|---|---|
| `set_part_fan_speed` | `1` |
| `set_aux_fan_speed` | `2` |
| `set_chamber_fan_speed` | `3` |

### `_set_fan_speed(speed: int | float, fan_num: int)`

Sends G-code `M106 P{fan_num} S{speed}\n`:

```python
if isinstance(speed, int):
    if speed > 255 or speed < 0:
        raise ValueError(f"Fan Speed {speed} is not between 0 and 255")
    return self.__send_gcode_line(f"M106 P{fan_num} S{speed}\n")
elif isinstance(speed, float):
    if speed < 0 or speed > 1:
        raise ValueError(f"Fan Speed {speed} is not between 0 and 1")
    speed = round(255 / speed)
    return self.__send_gcode_line(f"M106 P{fan_num} S{speed}\n")
raise ValueError("Fan Speed is not float or int")
```

| `speed` type | Accepted range | Value actually sent in `S{speed}` |
|---|---|---|
| `int` | `0`–`255` inclusive | Sent verbatim: `S{speed}`. |
| `float` | `0.0`–`1.0` inclusive | Sent as `round(255 / speed)`, **not** `round(255 * speed)`. |
| anything else | — | Raises `ValueError("Fan Speed is not float or int")`. |

**Known client pitfall — inverted/wrong formula, reported exactly as coded, not "fixed":** for the
`float` branch the code computes `speed = round(255 / speed)` (255 divided by speed), not
`255 * speed`. Concretely:
- `speed=1.0` → `round(255/1.0)` = `255` (full speed — happens to be correct by coincidence).
- `speed=0.5` → `round(255/0.5)` = `510`, sent as `M106 P{n} S510` — out of the nominal 0–255
  G-code range, and the *opposite* of the intended ~50% duty the caller likely meant.
- `speed=0.0` → `round(255/0.0)` raises `ZeroDivisionError` (not caught — propagates to the
  caller), even though `0.0` is within the stated `0.0`–`1.0` valid range per the preceding bounds
  check (the divide-by-zero check happens **after** the range check, and the range check does not
  exclude `0.0`).

This strongly looks like a bug — the intended formula is almost certainly `round(255 * speed)` to
map a 0.0–1.0 fraction onto the 0–255 G-code fan-speed range — but the library as vendored (tag
`2.6.6`, commit `5bd1e84a`) implements division. Passing an `int` avoids this code path entirely.
This is an *observed client implementation issue*, not a protocol fact — the underlying `M106`
G-code and its `S` parameter range (0–255) are standard Marlin-family G-code, not something the
three sources disagree about.

---

## Motion Convenience Commands

Documented only by bambulabs_api, implemented via raw G-code through `print.gcode_line`.

### `set_bed_height(height: int)`

```
G90
G0 Z{height}
```

Sent as a single `gcode_line` param `f"G90\nG0 Z{height}\n"`. Docstring: "0 is the bed at the
nozzle tip and 256 is the bed at the bottom of the printer." `G90` sets absolute positioning mode
before the `G0 Z{height}` move.

### `auto_home()`

Sends `G28\n` (home all axes) — the same underlying G-code as ha-bambulab's `move_axis` "HOME"
case documented under `print.gcode_line` on the companion page, just exposed as a dedicated method
here rather than a parameterized axis-jog service.

---

## Source

- `docs/OpenBambuAPI/local-mqtt/commands-ams-system-camera.md` (merged as the base for this page),
  citing `references/OpenBambuAPI/mqtt.md` lines 859-1145.
- `docs/ha-bambulab/local-mqtt/commands.md` (system/AMS-mapping/light/buzzer/airduct sections and
  per-model/firmware gating folded in throughout), citing:
  - `references/ha-bambulab/custom_components/bambu_lab/pybambu/commands.py` (full file, lines 1-172)
  - `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`: `Features` `IntEnum`
    (lines 40-68), `AIRDUCT_MODES` dict (lines 199-203), `AMS_DRYING_MODELS`/`AMS_MODELS` (lines
    213-223)
  - `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`:
    `BambuLabDevice.supports_feature` (~lines 157-308) — gating for `AIRDUCT_MODE`,
    `CHAMBER_LIGHT_2`, `FIRE_ALARM_BUZZER`, `HEATBED_LIGHT`, `PROMPT_SOUND`; `Lights.TurnChamberLightOn/Off`,
    `TurnHeatbedLightOn/Off` (~lines 399-423); `Info.set_prompt_sound`, `set_airduct_mode`,
    `buzzer_silence`, `buzzer_fire_alarm`, `buzzer_attention_beep` (~lines 2384-2405)
  - `references/ha-bambulab/custom_components/bambu_lab/coordinator.py` —
    `_handle_service_call_event` and per-service handlers (~lines 244-718)
- `docs/bambulabs_api/local-mqtt/commands.md` (temperature/fan/light/camera convenience-wrapper
  and known-pitfall callouts folded in throughout), citing
  `references/bambulabs_api/bambulabs_api/mqtt_client.py`:
  - `set_temperature_support` (lines 25-31)
  - `turn_light_off`/`turn_light_on` (lines 440-450)
  - `set_onboard_printer_timelapse` (lines 516-533)
  - `set_bed_temperature` (lines 640-668)
  - `set_part_fan_speed`/`set_aux_fan_speed`/`set_chamber_fan_speed`/`_set_fan_speed` (lines 706-764)
  - `set_bed_height`/`auto_home` (lines 766-786)
  - `request_access_code`/`get_access_code` (lines 788-817)
  - `set_nozzle_temperature` (lines 848-878)
  - `set_nozzle_info` (lines 1105-1129)
  - `reboot` (lines 1303-1318)
