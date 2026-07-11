# Local MQTT Command Catalog

Full inventory of outbound commands sent by `bambulabs_api.PrinterMQTTClient`. Every command in
this document is published as JSON to `self.command_topic` (`device/{printer_serial}/request`, see
`connection.md`) via one of two private helpers:

- **`__publish_command(payload: dict)`** — publishes a structured command dict directly. Returns
  `False` immediately (without publishing) if `self._client.is_connected()` is `False`; otherwise
  publishes, calls `command.wait_for_publish()`, and returns `command.is_published()`.
- **`__send_gcode_line(gcode_command: str)`** — wraps a raw G-code string in a `print.gcode_line`
  command and calls `__publish_command`:

  ```json
  {"print": {"sequence_id": "0", "command": "gcode_line", "param": "<gcode text>"}}
  ```

Neither helper is gated by the `__ready` decorator (unlike the state getters in
`state-getters.md`) — commands can be sent as soon as the MQTT client is connected, even if no
`report` has been received yet, except where a method's own logic reads current state first (e.g.
`pause_print`/`resume_print`/`upgrade_firmware`/`downgrade_firmware`, documented below).

Source for everything in this file: `references/bambulabs_api/bambulabs_api/mqtt_client.py`
(read in full).

---

## Lighting

### `turn_light_off()` / `turn_light_on()`

| Method | Payload |
|---|---|
| `turn_light_off()` | `{"system": {"led_mode": "off"}}` |
| `turn_light_on()` | `{"system": {"led_mode": "on"}}` |

No parameters, no client-side validation. Return value is `__publish_command`'s bool
publish-success result.

---

## Printing lifecycle

### `start_print_3mf(filename, plate_number, use_ams=True, ams_mapping=[0], skip_objects=None, flow_calibration=True)`

Publishes a `print.project_file` command:

```json
{
  "print": {
    "command": "project_file",
    "param": "Metadata/plate_1.gcode",
    "file": "<filename>",
    "bed_leveling": true,
    "bed_type": "textured_plate",
    "flow_cali": true,
    "vibration_cali": true,
    "url": "ftp:///<filename>",
    "layer_inspect": false,
    "sequence_id": "10000000",
    "use_ams": true,
    "ams_mapping": [0],
    "skip_objects": null
  }
}
```

| Field | Source | Notes |
|---|---|---|
| `command` | fixed | `"project_file"`. |
| `param` | `plate_number` (int-vs-str handling) | If `plate_number` is an `int`, `param` is built as `f"Metadata/plate_{int(plate_number)}.gcode"`. If `plate_number` is anything else (i.e. already a `str`), it is passed through **verbatim** as `param` with no templating. |
| `file` | `filename` | Passed through as-is. |
| `bed_leveling` | fixed | Always `True` — not configurable via this method. |
| `bed_type` | fixed | Always `"textured_plate"` — not configurable. |
| `flow_cali` | `flow_calibration` | `bool(flow_calibration)`, default `True`. |
| `vibration_cali` | fixed | Always `True`. |
| `url` | `filename` | `f"ftp:///{filename}"` — a bare `ftp://` URL with an empty host, i.e. the filename is expected to already be present via FTP upload; three slashes because host is empty. |
| `layer_inspect` | fixed | Always `False`. |
| `sequence_id` | fixed | Always the literal string `"10000000"`. |
| `use_ams` | `use_ams` | `bool(use_ams)`, default `True`. |
| `ams_mapping` | `ams_mapping` | `list(ams_mapping)`, default `[0]`. |
| `skip_objects` | `skip_objects` | Passed through as `None` if the caller passed `None`, **or** if the caller passed an empty list (`[]` is falsy) — the method explicitly rewrites `skip_objects = None` when `skip_objects is not None and not skip_objects` (i.e. an empty-but-non-None list is normalized to `None` before being placed in the payload). A non-empty list is passed through unchanged. |

### `set_onboard_printer_timelapse(enable=True)`

```json
{"camera": {"command": "ipcam_record_set", "control": "enable"}}
```

`control` is `"disable"` if `enable=False`, else `"enable"`.

### `skip_objects(obj_list: list[int])`

```json
{"print": {"command": "skip_objects", "obj_list": [1, 2, 3]}}
```

No validation of `obj_list` contents.

### `stop_print()`

```json
{"print": {"command": "stop"}}
```

No guard — always publishes.

### `pause_print()`

Guard: if `self.get_printer_state() == GcodeState.PAUSE` (i.e. already paused), returns `True`
immediately **without publishing anything**. Otherwise publishes:

```json
{"print": {"command": "pause"}}
```

### `resume_print()`

Guard: if `self.get_printer_state() == GcodeState.RUNNING` (i.e. already running), returns `True`
immediately **without publishing anything**. Otherwise publishes:

```json
{"print": {"command": "resume"}}
```

---

## Raw G-code

### `send_gcode(gcode_command: str | list[str], gcode_check: bool = True)`

- If `gcode_command` is a `str`: when `gcode_check` is `True`, validates it with `is_valid_gcode()`
  (raises `ValueError("Invalid G-code command")` if invalid), then calls
  `__send_gcode_line(gcode_command)`.
- If `gcode_command` is a `list[str]`: when `gcode_check` is `True`, validates **every** element
  with `is_valid_gcode()` (raises the same `ValueError` if any element fails), then joins the list
  with `"\n"` and sends it as a **single** `gcode_line` command:
  `__send_gcode_line("\n".join(gcode_command))`.

### `is_valid_gcode(line: str) -> bool` (module-level function)

Validation logic, applied per line:

1. Strips everything from the first `;` onward (comment removal), then strips whitespace.
2. If the remaining line is empty, or does not match `^[GM]\d+` (must start with `G` or `M`
   followed immediately by one or more digits — e.g. `G28`, `M104`), returns `False`.
3. Splits the line on whitespace; for every token **after** the first (i.e. the parameters),
   checks it matches `^[A-Z]-?\d+(\.\d+)?$` — a single uppercase letter, followed by an optional
   `-` sign, one or more digits, and an optional decimal fraction (e.g. `S200`, `Z-1.5`, `X10`). If
   any parameter token fails this, returns `False`.
4. Otherwise returns `True`.

Note: parameter regex requires digits after the optional sign — a bare letter with no numeric
value (e.g. a flag-only token) is rejected.

---

## Temperature control

### `set_bed_temperature(temperature: int, override: bool = False)`

Firmware-gated via `set_temperature_support(self.printer_info)` (module-level function):

```python
def set_temperature_support(printer_info: PrinterFirmwareInfo):
    printer_type = printer_info.printer_type
    if printer_type in (PrinterType.P1P, PrinterType.P1S, PrinterType.X1E, PrinterType.X1C):
        return printer_info.firmware_version < "01.06"
    elif printer_type in (PrinterType.A1, PrinterType.A1_MINI):
        return printer_info.firmware_version <= "01.04"
```

(Note: comparisons are plain **string** comparisons on the `PrinterFirmwareInfo.firmware_version`
field, not semantic-version comparisons — this is exactly what the source does.)

| Condition (`set_temperature_support(...)` truthy) | G-code sent |
|---|---|
| P1P/P1S/X1E/X1C with firmware `< "01.06"`, or A1/A1_MINI with firmware `<= "01.04"` | `M140 S{temperature}\n` (fire-and-forget "set bed temp") |
| Otherwise (newer firmware, or any other printer type — falls through to the `else` branch since the function returns `None` for unmatched types, which is falsy) | Guard: if `temperature < 40` and `override` is `False`, logs a warning ("Attempting to set low bed temperature not recommended...") and returns `False` **without publishing**. Otherwise sends `M190 S{temperature}\n` ("set and wait" for bed temp). |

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

## Fan speed

### `set_part_fan_speed(speed)` / `set_aux_fan_speed(speed)` / `set_chamber_fan_speed(speed)`

Each is a thin wrapper over `_set_fan_speed(speed, fan_num)`:

| Method | `fan_num` |
|---|---|
| `set_part_fan_speed` | `1` |
| `set_aux_fan_speed` | `2` |
| `set_chamber_fan_speed` | `3` |

### `_set_fan_speed(speed: int | float, fan_num: int)`

Sends G-code `M106 P{fan_num} S{speed}\n`. Input handling (documented exactly as coded — see
warning below):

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

**Read this carefully — reported exactly as coded, not "fixed":** for the `float` branch the code
computes `speed = round(255 / speed)` (255 divided by speed), not `255 * speed`. Concretely:
- `speed=1.0` → `round(255/1.0)` = `255` (full speed — happens to be correct).
- `speed=0.5` → `round(255/0.5)` = `510`, sent as `M106 P{n} S510` (out of the nominal 0–255
  G-code range, and the *opposite* of the intended ~50% duty the caller likely meant).
- `speed=0.0` → `round(255/0.0)` raises `ZeroDivisionError` (not caught — propagates to the
  caller; `0.0` is within the stated `0–1` valid range per the preceding bounds check, yet crashes
  when passed here since the divide-by-zero check happens **after** the range check but the range
  check does not exclude `0.0`).

This strongly looks like a bug (intended formula is almost certainly `round(255 * speed)` to map a
0.0–1.0 fraction onto the 0–255 G-code fan-speed range), but the library as vendored (tag `2.6.6`,
commit `5bd1e84a`) implements division. Passing an `int` avoids this branch entirely.

---

## Motion / calibration

### `set_bed_height(height: int)`

```
G90
G0 Z{height}
```
Sent as a single `gcode_line` param `f"G90\nG0 Z{height}\n"`. Docstring: "0 is the bed at the
nozzle tip and 256 is the bed at the bottom of the printer." `G90` sets absolute positioning mode
before the `G0 Z{height}` move.

### `auto_home()`

Sends `G28\n` (home all axes).

### `calibration(bed_levelling=True, motor_noise_cancellation=True, vibration_compensation=True)`

Builds a bitmask and publishes:

```json
{"print": {"command": "calibration", "option": <bitmask>}}
```

| Flag | Bit | Contribution |
|---|---|---|
| `bed_levelling` | bit 1 (`1 << 1` = 2) | Added to bitmask if `True`. |
| `vibration_compensation` | bit 2 (`1 << 2` = 4) | Added to bitmask if `True`. |
| `motor_noise_cancellation` | bit 3 (`1 << 3` = 8) | Added to bitmask if `True`. |

With all three defaults `True`, `option = 2 | 4 | 8 = 14`. Note the parameter-name-to-bit
assignment order in source: `bed_levelling` → bit 1, `vibration_compensation` → bit 2,
`motor_noise_cancellation` → bit 3 (i.e. the bit assigned to `vibration_compensation` and
`motor_noise_cancellation` is in the reverse order of the function's own parameter list, which
lists `motor_noise_cancellation` before `vibration_compensation`).

### `set_auto_step_recovery(auto_step_recovery: bool = True)`

```json
{"print": {"command": "gcode_line", "auto_recovery": true}}
```

Note: unlike the actual G-code commands, this uses `command: "gcode_line"` but with an
`auto_recovery` field instead of a `param` G-code string — sent via `__publish_command`, not
`__send_gcode_line`.

### `set_print_speed_lvl(speed_lvl: int = 1)`

```json
{"print": {"command": "print_speed", "param": "1"}}
```

`param` is the speed level coerced to a string (`f"{speed_lvl}"`). No validation of range.

---

## Access code / firmware / system

### `request_access_code()`

```json
{"system": {"command": "get_access_code"}}
```

### `get_access_code() -> str`

Not a publish — a pure local read: compares `self._data["system"]["command"]` (the value most
recently reported by the printer under `system.command`) against the constructor-supplied
`self._access`. If no such key is present, returns `self._access`. If present and it **differs**
from `self._access`, logs an `ERROR` ("Unexpected state: our access code is {self._access};
reported is {code}") and returns the *reported* code (not the stored one). If it matches, returns
it.

### `info_get_version()`

```json
{"info": {"command": "get_version"}}
```

### `request_firmware_history()`

```json
{"upgrade": {"command": "get_history"}}
```

### `pushall()`

```json
{"pushing": {"command": "pushall"}}
```

(These three are also sent together as the initial handshake — see `connection.md` §6. They can
also be invoked individually at any time.)

### `upgrade_firmware(override: bool = False)`

1. Reads `new_firmware = self.new_printer_firmware()` (parses `print.upgrade_state.new_ver_list`
   for the entry named `"ota"`'s `new_ver` field — see `state-getters.md`).
2. If `new_firmware is None`: returns `False` (nothing to upgrade to; no publish).
3. Else, if `new_firmware >= "1.08"` (string comparison) and `override` is `False`: logs a warning
   ("You are about to upgrade to {new_firmware}. Firmware above 1.08 may result in api
   incompatibility") and returns `False` **without publishing**.
4. Otherwise publishes:

   ```json
   {"upgrade": {"command": "upgrade_confirm", "src_id": 2}}
   ```

### `downgrade_firmware(firmware_version: str)`

1. Reads `firmware_history = self.get_firmware_history()` (list from
   `self._data["upgrade"]["firmware_optional"]`, populated by a prior `get_history` response).
2. If empty: logs a warning ("Firmware history not up to date") and returns `False`.
3. Searches the history for an entry whose `firmware.version` equals `firmware_version`. If none
   found: logs a warning ("Firmware {firmware_version} not found in listed firmware") and returns
   `False`.
4. Otherwise publishes:

   ```json
   {
     "upgrade": {
       "command": "upgrade_history",
       "src_id": 2,
       "firmware_optional": {"firmware": { "...": "the matched firmware object" }}
     }
   }
   ```

### `set_nozzle_info(nozzle_type: NozzleType, nozzle_diameter: float = 0.4)`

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

`nozzle_type` field is `nozzle_type.value` (the `NozzleType` enum's string value — `"stainless_steel"`
or `"hardened_steel"`; see `state-getters.md` for the full enum).

### `reboot()`

```json
{"system": {"command": "reboot"}}
```

Logs a `WARNING` ("Sending reboot command!") before publishing. Docstring warns this reboots the
printer and may require manual reconnection.

---

## Filament / AMS

### `set_printer_filament(filament_material: AMSFilamentSettings, colour: str, ams_id: int = 255, tray_id: int = 254)`

Precondition: `assert len(colour) == 6` ("Colour must be a 6 character hex string") — raises
`AssertionError` if not exactly 6 characters (not validated as actual hex digits, just length).

```json
{
  "print": {
    "command": "ams_filament_setting",
    "ams_id": 255,
    "tray_id": 254,
    "tray_info_idx": "<filament_material.tray_info_idx>",
    "tray_color": "<COLOUR_UPPERCASE>FF",
    "nozzle_temp_min": "<filament_material.nozzle_temp_min>",
    "nozzle_temp_max": "<filament_material.nozzle_temp_max>",
    "tray_type": "<filament_material.tray_type>"
  }
}
```

| Field | Source | Notes |
|---|---|---|
| `ams_id` | `ams_id` param | Default `255` — the documented "external filament spool" AMS id. |
| `tray_id` | `tray_id` param | Default `254` — the documented "external filament spool" tray id. |
| `tray_info_idx` / `nozzle_temp_min` / `nozzle_temp_max` / `tray_type` | Pulled directly from the `AMSFilamentSettings` dataclass fields of `filament_material` (e.g. one of the `Filament` enum members in `bambulabs_api/filament_info.py`, such as `Filament.BAMBU_PLA_BASIC = ("GFA00", 190, 230, "PLA")`). |
| `tray_color` | `colour` | `colour.upper()` with a literal `"FF"` alpha-channel suffix appended — i.e. the caller supplies a 6-hex-digit RGB string (no `#`), and the wire payload becomes an 8-hex-digit RGBA string with alpha forced to fully opaque (`FF`). |

### `load_filament_spool()`

```json
{"print": {"command": "ams_change_filament", "target": 255, "curr_temp": 215, "tar_temp": 215}}
```

`target: 255` is the external-spool id; `curr_temp`/`tar_temp` are both hardcoded to `215`
(degrees C) regardless of the actual filament being loaded.

### `unload_filament_spool()`

```json
{"print": {"command": "ams_change_filament", "target": 254, "curr_temp": 215, "tar_temp": 215}}
```

Same shape as `load_filament_spool` but `target: 254` (the "unload"/no-tray-selected sentinel);
`curr_temp`/`tar_temp` hardcoded to `215` here too.

### `resume_filament_action()`

```json
{"print": {"command": "ams_control", "param": "resume"}}
```

## Source

- `references/bambulabs_api/bambulabs_api/mqtt_client.py`
  - `set_temperature_support` (module-level) — lines 25–31
  - `is_valid_gcode` (module-level) — lines 34–57
  - `__publish_command` — lines 424–438
  - `turn_light_off` / `turn_light_on` — lines 440–450
  - `start_print_3mf` — lines 467–514
  - `set_onboard_printer_timelapse` — lines 516–533
  - `skip_objects` — lines 535–552
  - `stop_print` / `pause_print` / `resume_print` — lines 574–603
  - `__send_gcode_line` / `send_gcode` — lines 605–638
  - `set_bed_temperature` — lines 640–668
  - `set_part_fan_speed` / `set_aux_fan_speed` / `set_chamber_fan_speed` / `_set_fan_speed` — lines 706–764
  - `set_bed_height` / `auto_home` — lines 766–786
  - `request_access_code` / `get_access_code` — lines 788–817
  - `set_auto_step_recovery` — lines 819–832
  - `set_print_speed_lvl` — lines 834–846
  - `set_nozzle_temperature` — lines 848–878
  - `set_printer_filament` — lines 880–914
  - `load_filament_spool` / `unload_filament_spool` / `resume_filament_action` — lines 916–966
  - `calibration` — lines 968–995
  - `set_nozzle_info` — lines 1105–1129
  - `info_get_version` / `request_firmware_history` / `pushall` — lines 311–368
  - `new_printer_firmware` / `upgrade_firmware` / `downgrade_firmware` — lines 1131–1214
  - `reboot` — lines 1303–1318
- `references/bambulabs_api/bambulabs_api/filament_info.py` — `AMSFilamentSettings`, `Filament` enum
