# Local MQTT State-Reading Surface

Full inventory of the inbound/state-reading API of `bambulabs_api.PrinterMQTTClient`. All getters
read from `self._data`, the dict accumulated by `manual_update()` from `report`-topic MQTT
messages (see `connection.md`). Almost all of them go through one of two private, `__ready`-gated
helpers:

- **`__get_print(key, default=None)`** — returns `self._data.get("print", {}).get(key, default)`.
  Also calls `self._update()` first, which triggers an internal `pushall()` refresh if more than
  `pushall_timeout` seconds have elapsed since the last one (rate-limited auto-refresh).
- **`__get_info(key, default=None)`** — returns `self._data.get("info", {}).get(key, default)`. Does
  **not** call `_update()`.

Both are decorated with the private `__ready` decorator described in `connection.md` §11: if
`self._data` is still empty, an error is logged (and, if `strict=True`, an exception is raised)
before falling through to the `.get(..., default)` lookup.

Source for everything in this file: `references/bambulabs_api/bambulabs_api/mqtt_client.py`
(read in full) and `references/bambulabs_api/bambulabs_api/states_info.py` (read in full, for the
two enums).

---

## Print progress / job identity

| Method | Key(s) read | Type / coercion | Notes / example |
|---|---|---|---|
| `get_last_print_percentage()` | `print.mc_percent` | `int \| str \| None`, no coercion — returned as-is | Default `None`. Exact key confirmed as `"mc_percent"` in source. |
| `get_remaining_time()` | `print.mc_remaining_time` | `int \| str \| None`, no coercion | Default `None`. Minutes remaining, per Bambu convention (not converted by this library). |
| `get_sequence_id()` | `print.sequence_id` | `int(...)` | Default `0` before coercion. |
| `get_printer_state()` | `print.gcode_state` | `GcodeState(...)` enum | Default raw value `-1` fed into `GcodeState(-1)`, which resolves via `_missing_` to `GcodeState.UNKNOWN` (see enum table below). Test fixture example: `gcode_state: "FINISH"` → `GcodeState.FINISH`. |
| `get_file_name()` | `print.gcode_file` | `str` | Default `""`. |
| `get_print_speed()` | `print.spd_mag` | `int(...)` | Default `100` (i.e. reads as 100% print speed if the key is absent). |
| `get_sequence_id()` also appears embedded in outbound `gcode_line` commands as a separate literal `"0"`/`"10000000"` — unrelated to this getter (see `commands.md`). | | | |

## Fan speeds

`fan_gear` is a single packed integer combining three fan speeds; `get_fan_gear()` returns it raw
(`print.fan_gear`, default `0`), and the three specific getters unpack it via bit shifting/masking:

| Method | Formula | Byte extracted |
|---|---|---|
| `get_fan_gear()` | `self.__get_print("fan_gear", 0)` | raw packed value |
| `get_part_fan_speed()` | `get_fan_gear() % 256` | low byte (bits 0–7) |
| `get_aux_fan_speed()` | `(get_fan_gear() >> 8) % 256` | second byte (bits 8–15) |
| `get_chamber_fan_speed()` | `get_fan_gear() >> 16` | remaining high bits (bits 16+, no further masking) |

Each returned value is nominally a `0–255` fan-speed byte (paired conceptually with the `M106
P{1,2,3}` fan numbers used by the corresponding setters in `commands.md`).

## Temperatures

| Method | Key | Type |
|---|---|---|
| `get_bed_temperature()` | `print.bed_temper` | `float(...)`, default `0.0` |
| `get_bed_temperature_target()` | `print.bed_target_temper` | `float(...)`, default `0.0` |
| `get_nozzle_temperature()` | `print.nozzle_temper` | `float(...)`, default `0.0` |
| `get_nozzle_temperature_target()` | `print.nozzle_target_temper` | `float(...)`, default `0.0` |
| `get_chamber_temperature()` | `print.chamber_temper`, with fallback | `float`, see below |

### `get_chamber_temperature()` fallback path

1. Reads `primary = self.__get_print("chamber_temper", None)` and attempts `float(primary)`.
   If that succeeds, returns it immediately.
2. If `float(primary)` raises `TypeError` or `ValueError` (e.g. `chamber_temper` is missing/`None`
   or not numeric-looking), falls back to reading a nested path: `print.device.ctc.info.temp`.
   - Reads `device = self.__get_print("device", {})`; if it's a `dict`, reads `ctc =
     device.get("ctc", {})`; if that's a `dict`, reads `info = ctc.get("info", {})`; if that's a
     `dict`, attempts `float(info.get("temp", 0.0))` and returns it if successful.
   - At each level, a non-dict value short-circuits the fallback (falls through to the final
     default).
3. If both the primary key and the entire fallback chain fail, returns `0.0`.

This fallback exists because chamber temperature sensor location/reporting differs by printer
model — some report it directly under `print.chamber_temper`, others nest it under a
`device.ctc.info.temp` (chamber temperature controller) structure instead.

## Layer / job-file progress

| Method | Key | Type |
|---|---|---|
| `current_layer_num()` | `print.layer_num` | `int(...)`, default `0` |
| `total_layer_num()` | `print.total_layer_num` | `int(...)`, default `0` |
| `gcode_file_prepare_percentage()` | `print.gcode_file_prepare_percent` | `int(...)`, default `0` |
| `subtask_name()` | `print.subtask_name` | `str` (no explicit default arg — `__get_print`'s own default `None` applies) |
| `gcode_file()` | `print.gcode_file` | `str` (same key as `get_file_name()`; no explicit default) |
| `print_error_code()` | `print.print_error` | `int(...)`, default `0` — `0` means "normal"/no error |
| `print_type()` | `print.print_type` | `str` (no explicit default) — e.g. distinguishes cloud vs. local print jobs |
| `wifi_signal()` | `print.wifi_signal` | `str`, default `""` — signal strength in dBm, reported as a string (e.g. `"-45dBm"`-style; format itself is printer-supplied, not parsed by this library) |
| `get_skipped_objects()` | `print.s_obj` | `list[int]`, default `[]` | Test fixture example: `s_obj: [1, 2, 3]` → `get_skipped_objects() == [1, 2, 3]`. |

## Nozzle info

| Method | Key | Type / example |
|---|---|---|
| `nozzle_diameter()` | `print.nozzle_diameter` | `float(...)`, default `0`. Test fixture: `nozzle_diameter: "0.4"` (string in the wire payload) → `nozzle_diameter() == 0.4`. |
| `nozzle_type()` | `print.nozzle_type` | `NozzleType(...)` enum, default raw value `"stainless_steel"`. Test fixture: `nozzle_type: "hardened_steel"` → `NozzleType.HARDENED_STEEL`; `str(...)` renders back to `"hardened_steel"`. |

`NozzleType` (from `bambulabs_api/printer_info.py`, a `str, Enum`):

| Member | Value |
|---|---|
| `STAINLESS_STEEL` | `"stainless_steel"` |
| `HARDENED_STEEL` | `"hardened_steel"` |

(No `_missing_` handler — an unrecognized raw value raises `ValueError` rather than falling back.)

## Light state

`get_light_state() -> str`: reads `print.lights_report` (a list, default `[]`). If the list is
empty/falsy, returns the literal string `"unknown"`. Otherwise returns
`light_report[0].get("mode", "unknown")` — i.e. only the **first** entry of the list is consulted,
and its `"mode"` field is returned (or `"unknown"` if that entry lacks a `mode` key).

## Current stage / `PrintStatus`

`get_current_state() -> PrintStatus`: reads `print.stg_cur` (default raw `-1`, which is not a
defined member and resolves via `_missing_` to `PrintStatus.UNKNOWN`).

### `PrintStatus` enum (`bambulabs_api/states_info.py`)

Maps the numeric `stg_cur` MQTT field. Full membership:

| Value | Name |
|---|---|
| 0 | `PRINTING` |
| 1 | `AUTO_BED_LEVELING` |
| 2 | `HEATBED_PREHEATING` |
| 3 | `SWEEPING_XY_MECH_MODE` |
| 4 | `CHANGING_FILAMENT` |
| 5 | `M400_PAUSE` |
| 6 | `PAUSED_FILAMENT_RUNOUT` |
| 7 | `HEATING_HOTEND` |
| 8 | `CALIBRATING_EXTRUSION` |
| 9 | `SCANNING_BED_SURFACE` |
| 10 | `INSPECTING_FIRST_LAYER` |
| 11 | `IDENTIFYING_BUILD_PLATE_TYPE` |
| 12 | `CALIBRATING_MICRO_LIDAR` (source comment: `# Check this`) |
| 13 | `HOMING_TOOLHEAD` |
| 14 | `CLEANING_NOZZLE_TIP` |
| 15 | `CHECKING_EXTRUDER_TEMPERATURE` |
| 16 | `PAUSED_USER` |
| 17 | `PAUSED_FRONT_COVER_FALLING` |
| 18 | `CALIBRATING_LIDAR` (source comment: `# Check this`) |
| 19 | `CALIBRATING_EXTRUSION_FLOW` |
| 20 | `PAUSED_NOZZLE_TEMPERATURE_MALFUNCTION` |
| 21 | `PAUSED_HEAT_BED_TEMPERATURE_MALFUNCTION` |
| 22 | `FILAMENT_UNLOADING` |
| 23 | `PAUSED_SKIPPED_STEP` |
| 24 | `FILAMENT_LOADING` |
| 25 | `CALIBRATING_MOTOR_NOISE` |
| 26 | `PAUSED_AMS_LOST` |
| 27 | `PAUSED_LOW_FAN_SPEED_HEAT_BREAK` |
| 28 | `PAUSED_CHAMBER_TEMPERATURE_CONTROL_ERROR` |
| 29 | `COOLING_CHAMBER` |
| 30 | `PAUSED_USER_GCODE` |
| 31 | `MOTOR_NOISE_SHOWOFF` |
| 32 | `PAUSED_NOZZLE_FILAMENT_COVERED_DETECTED` |
| 33 | `PAUSED_CUTTER_ERROR` |
| 34 | `PAUSED_FIRST_LAYER_ERROR` |
| 35 | `PAUSED_NOZZLE_CLOG` |
| `None` | `UNKNOWN` |
| 255 | `IDLE` |

`_missing_(cls, value)` returns `cls.UNKNOWN` for any value not matching a defined member (e.g. the
default `-1` used by `get_current_state()`, or any other unrecognized numeric code) — so lookups
never raise `ValueError`, they degrade to `UNKNOWN`. `__str__` returns `self.name`.

## `GcodeState` enum (`bambulabs_api/states_info.py`)

Maps the string `print.gcode_state` MQTT field. `GcodeState` is a `str, Enum`:

| Value | Name |
|---|---|
| `"IDLE"` | `IDLE` |
| `"PREPARE"` | `PREPARE` |
| `"RUNNING"` | `RUNNING` |
| `"PAUSE"` | `PAUSE` |
| `"FINISH"` | `FINISH` |
| `"FAILED"` | `FAILED` |
| `"UNKNOWN"` | `UNKNOWN` |

`_missing_(cls, value)` returns `cls.UNKNOWN` for any unrecognized string. `__str__` returns
`self.value`. Because it subclasses `str`, equality/comparison against plain strings works
directly (confirmed by tests: `mqtt.get_printer_state() == "FAILED"` is `True` for
`GcodeState.FAILED`).

Used by `pause_print()`/`resume_print()` (in `commands.md`) to short-circuit already-in-target-state
calls, comparing against `GcodeState.PAUSE`/`GcodeState.RUNNING` respectively.

## Firmware / version info

| Method | Source | Notes |
|---|---|---|
| `firmware_version()` | `info.module` list | Searches `self.__get_info("module", [])` for the entry with `name == "ota"`, returns that entry's `sw_ver` field, else `None`. Test fixture: `module: [{"name": "ota", "sw_ver": "01.07.00.00"}]` → `firmware_version() == "01.07.00.00"`. Also called internally by `manual_update()` after every merge to refresh `self.printer_info.firmware_version`. |
| `new_printer_firmware()` | `print.upgrade_state.new_ver_list` | Searches the list (default `[]`) for the entry with `name == "ota"`, returns its `new_ver` field, else `None`. Used by `upgrade_firmware()` (see `commands.md`). |
| `get_firmware_history()` | `upgrade.firmware_optional` | Returns the raw list (default `[]`) as reported by a prior `upgrade.get_history` response. Used by `downgrade_firmware()`. |
| `info_get_version()` | — | Not a getter — publishes `{"info": {"command": "get_version"}}` (see `commands.md`); included here only for cross-reference since it triggers the data that `firmware_version()` reads. |
| `request_firmware_history()` | — | Not a getter — publishes `{"upgrade": {"command": "get_history"}}` (see `commands.md`); triggers the data `get_firmware_history()` reads. |

## Access code verification

`get_access_code() -> str`: compares the printer-reported `self._data["system"]["command"]` value
against the client-stored `self._access` (the access code passed to the constructor). If the
reported value is `None` (key absent), returns the stored `self._access`. If it's present and
**differs**, logs an `ERROR`-level mismatch warning (`"Unexpected state: our access code is
{self._access}; reported is {code}"`) and returns the **reported** value. If it matches, returns
it. Not `__ready`-gated (reads `self._data` directly, not via `__get_print`/`__get_info`).

## AMS (Automated Material System)

### `process_ams()`

Not itself a simple getter — parses `print.ams` into `self.ams_hub` (an `AMSHub` instance,
re-created fresh on each call — i.e. `self.ams_hub = AMSHub()` at the top, discarding any prior
state before rebuilding).

1. Reads `ams_info = self.__get_print("ams")` (the whole `print.ams` sub-object).
2. **Short-circuit**: if `ams_info` is falsy, or `ams_info.get("ams_exist_bits", "0") == "0"`
   (string comparison against the literal `"0"`), returns immediately, leaving `self.ams_hub` as
   the freshly-constructed empty `AMSHub()`.
3. Otherwise reads `ams_units = ams_info.get("ams", [])` — the list of individual AMS unit
   objects — and for each unit (enumerated with index `k`):
   - `humidity = int(v.get("humidity", 0))`
   - `temp = float(v.get("temp", 0.0))`
   - `id = int(v.get("id", k))` — falls back to the enumeration index if the unit has no `id`
     field.
   - Constructs `ams = AMS(humidity=humidity, temperature=temp)`.
   - Reads `trays = v.get("tray", [])`; for each tray (enumerated with index `tray_id`):
     - `tray_id = int(tray.get("id", tray_id))` — falls back to enumeration index.
     - `tray_n = tray.get("n", None)`. **Only if `tray_n` is truthy** does it call
       `ams.set_filament_tray(tray_index=tray_id, filament_tray=FilamentTray.from_dict(tray))` —
       i.e. empty tray slots (no `"n"` field, or a falsy one) are simply skipped and not added to
       `ams.filament_trays`.
   - Stores `self.ams_hub[id] = ams`.

`FilamentTray.from_dict(d)` (from `bambulabs_api/filament_info.py`) filters the incoming dict down
to only the keys matching `FilamentTray`'s dataclass fields before constructing it: `k`, `n`,
`tag_uid`, `tray_id_name`, `tray_info_idx`, `tray_type`, `tray_sub_brands`, `tray_color`,
`tray_weight`, `tray_diameter`, `tray_temp`, `tray_time`, `bed_temp_type`, `bed_temp`,
`nozzle_temp_max`, `nozzle_temp_min`, `xcam_info`, `tray_uuid`, `cols` (optional, defaults `None`).
Its `.filament` cached property re-derives a `Filament` enum member by constructing an
`AMSFilamentSettings(tray_info_idx, nozzle_temp_min, nozzle_temp_max, tray_type)` and looking it up
against the `Filament` enum's values.

### `vt_tray() -> FilamentTray`

Reads `print.vt_tray` (the **external** spool slot, "vt" = virtual tray) and builds a
`FilamentTray.from_dict(tray)` from it directly (no existence/empty-tray guard, unlike the AMS
tray loop in `process_ams()` — if the key is absent, `__get_print` returns `None`, and
`FilamentTray.from_dict(None)` will raise since `None.items()` is invalid).

---

## Source

- `references/bambulabs_api/bambulabs_api/mqtt_client.py`
  - `__get_print` / `__get_info` / `_update` — lines 295–309
  - `get_last_print_percentage` / `get_remaining_time` / `get_sequence_id` / `get_printer_state` / `get_file_name` / `get_print_speed` — lines 370–422
  - `get_light_state` — lines 452–465
  - `get_skipped_objects` — lines 554–563
  - `get_current_state` — lines 565–572
  - `get_fan_gear` / `get_part_fan_speed` / `get_aux_fan_speed` / `get_chamber_fan_speed` — lines 670–704
  - `get_access_code` — lines 801–817
  - `get_bed_temperature` / `get_bed_temperature_target` / `get_nozzle_temperature` / `get_nozzle_temperature_target` / `get_chamber_temperature` — lines 997–1057
  - `current_layer_num` / `total_layer_num` / `gcode_file_prepare_percentage` / `nozzle_diameter` / `nozzle_type` — lines 1059–1103
  - `new_printer_firmware` — lines 1131–1145
  - `process_ams` — lines 1216–1246
  - `vt_tray` / `subtask_name` / `gcode_file` / `print_error_code` / `print_type` / `wifi_signal` — lines 1248–1301
  - `firmware_version` — lines 344–357
  - `get_firmware_history` — lines 335–342
- `references/bambulabs_api/bambulabs_api/states_info.py` — `PrintStatus` (lines 6–98), `GcodeState` (lines 101–131)
- `references/bambulabs_api/bambulabs_api/printer_info.py` — `NozzleType` (lines 62–75)
- `references/bambulabs_api/bambulabs_api/filament_info.py` — `FilamentTray`, `Filament`, `AMSFilamentSettings`
- `references/bambulabs_api/bambulabs_api/ams.py` — `AMS`, `AMSHub`
- `references/bambulabs_api/tests/test_mqtt_client.py` — example wire values (`s_obj`, `nozzle_diameter`, `gcode_state`, `nozzle_type`, firmware `module`)
