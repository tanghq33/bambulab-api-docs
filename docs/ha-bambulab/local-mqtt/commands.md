# Local LAN MQTT Command Reference

All commands are JSON objects published (QoS 0, see `connection.md` §5) by the client to the topic
`device/{serial}/request`. Every payload is a single top-level key (`print`, `system`, `info`,
`upgrade`, or `pushing`) whose value is a command object, normally including `"sequence_id"` (a
string, always `"0"` in this client — it is not incremented/tracked for correlation) and
`"command"` (the sub-command name the printer's firmware dispatches on).

Source of the raw templates: `references/ha-bambulab/custom_components/bambu_lab/pybambu/commands.py`
(172 lines, read in full). Call sites that fill in the blanks were cross-referenced in
`coordinator.py`, `pybambu/models.py`, `pybambu/utils.py`, and `button.py` to determine real-world
parameter values, ranges, and defaults. Model/feature gating is cross-referenced against the
`Features` `IntEnum` and `BambuLabDevice.supports_feature()` in
`references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py` and
`references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`.

> **Command gating note**: the integration blocks *all* write/control commands (everything except
> the read-only `get_filament_data` service) whenever `BambuLabDevice.print_fun.mqtt_signature_required`
> is `True` — i.e. when the printer's firmware has "MQTT signature/encryption" enabled
> (`Features.MQTT_ENCRYPTION_FIRMWARE`, decoded from the `print.fun` bitfield, `Print_Fun_Values.MQTT_SIGNATURE_REQUIRED
> = 0x20000000`). This is a client-side guard (`coordinator.py::_handle_service_call_event`), not a
> protocol-level distinction — the JSON shapes below are unaffected, they simply won't be sent.

---

## 1. Print Control

### `PAUSE`
```json
{"print": {"sequence_id": "0", "command": "pause"}}
```
Pauses the active print. No parameters. Exposed as the "Pause" button, enabled only while
`gcode_state == "RUNNING"`.

### `RESUME`
```json
{"print": {"sequence_id": "0", "command": "resume"}}
```
Resumes a paused print. No parameters. Enabled only while `gcode_state == "PAUSE"`.

### `STOP`
```json
{"print": {"sequence_id": "0", "command": "stop"}}
```
Aborts/cancels the active print. No parameters. Enabled while `gcode_state` is `"RUNNING"` or
`"PAUSE"`.

### `SKIP_OBJECTS_TEMPLATE` — skip object(s) (AMS/multi-object print)
```json
{"print": {"sequence_id": "0", "command": "skip_objects", "obj_list": [3, 7]}}
```
| Field | Type | Required | Meaning |
|---|---|---|---|
| `obj_list` | array of int | yes | Object IDs (as sliced/labeled by the print job) to skip for the remainder of the print. |

The `objects` service-call input accepts an int, a comma-separated string (optionally bracketed,
e.g. `"[3,7]"`), or a list/tuple; it's normalized to a `list[int]` before publishing. Invalid input
(non-digit parts) aborts the call without publishing.

### `PRINT_PROJECT_FILE_TEMPLATE` — start a print from an on-printer/FTP file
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
| Field | Type | Required/Default | Meaning |
|---|---|---|---|
| `param` | string | required | Always built as `Metadata/plate_{plate}.gcode` where `plate` defaults to `1` (the plate index within the sliced 3mf project). |
| `url` | string | required | If the caller passes a URL already containing `//`, used verbatim. Otherwise built as `ftp:///{filepath}` for `Printers.H2C`/`H2S`/`H2D`, or `file:///sdcard/{filepath}` for the legacy-SD-card printer families (`LEGACY_SDCARD_PRINTERS`: X1/X1C/X1E/P1P/P1S/A1/A1MINI — see `const.py`). |
| `bed_type` | string | `"auto"` (template default, not overridden by the service call) | Bed plate type; left as `"auto"` in this client. |
| `timelapse` | bool | default `False` | Enable timelapse recording for this print. |
| `bed_leveling` | bool | default `False` | Run bed leveling calibration before printing. |
| `flow_cali` | bool | default `False` | Run flow-rate calibration before printing. |
| `vibration_cali` | bool | default `False` | Run vibration/resonance calibration before printing. |
| `layer_inspect` | bool | default `False` | Enable first-layer inspection (AI camera). |
| `use_ams` | bool | default `False` | Whether to use the AMS for filament during this print. |
| `ams_mapping` | array of int | only set when `use_ams=True` | Parsed from a comma-separated string of slot indices, mapping sliced filament groups to physical AMS trays. Template default `[0]`. |
| `subtask_name` | string | derived | `os.path.basename(filepath)`. |
| `profile_id`, `project_id`, `subtask_id`, `task_id` | string | `"0"` | Left at template defaults; not populated by this client (these appear to be cloud/task-tracking identifiers not needed for a local print). |

Note: `filepath` and `plate` are read from the HA service-call `data` dict (`filepath`, `plate`,
`timelapse`, `bed_leveling`, `flow_cali`, `vibration_cali`, `layer_inspect`, `use_ams`,
`ams_mapping`).

---

## 2. G-code Injection

### `SEND_GCODE_TEMPLATE`
```json
{"print": {"sequence_id": "0", "command": "gcode_line", "param": "G28\n"}}
```
| Field | Type | Meaning |
|---|---|---|
| `param` | string | Raw G-code, one or more lines separated by `\n`. |

This is the generic raw-G-code channel; several higher-level operations are implemented purely by
formatting a G-code string and sending it through this same command:

- **Free-form G-code** (`send_command` service): `param = f"{data.get('command')}\n"`.
- **Axis jog / homing** (`move_axis` service): 
  - `HOME_GCODE = "G28\n"` when `axis == 'HOME'`.
  - Otherwise `MOVE_AXIS_GCODE`:
    ```
    M211 S
    M211 X1 Y1 Z1
    M1002 push_ref_mode
    G91
    G1 {axis}{distance}.0 F{speed}
    M1002 pop_ref_mode
    M211 R
    ```
    formatted with `axis` ∈ `{X, Y, Z}`, `distance` (integer, `abs(distance) <= 100`, sign flipped
    for Y/Z on non-CoreXY printers per `is_core_xy`), and `speed` = `900` for the Z axis, `3000`
    otherwise. Requests with an invalid axis or `|distance| > 100` are rejected client-side before
    publishing.
- **Extrude/retract** (`extrude_retract` service): `EXTRUDER_GCODE = "M83 \nG0 E{distance}.0 F900\n"`,
  `distance = +10` for `EXTRUDE` / `-10` for `RETRACT`. Blocked client-side if the active nozzle
  temperature is below 170°C unless `force: true` is passed.
- **AMS RFID read fallback** (`read_rfid` service, only when `Features.AMS_READ_RFID_COMMAND` is
  unsupported by firmware — see §3): `AMS_READ_RFID_GCODE = "M620 R{global_tray_index}\n"`, where
  `global_tray_index = ams_id*4 + slot_id`.

---

## 3. AMS Control

### `SWITCH_AMS_TEMPLATE` — load/unload/change active filament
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
| Field | Type | Meaning |
|---|---|---|
| `ams_id` | int | AMS unit index (0-based), or `255` for an external spool, or `255 - i` for a second external spool slot (H2-series dual external spool). |
| `slot_id` | int | Tray index within the AMS (0-based), or `0`/`255` for external-spool/unload cases. |
| `target` | int | Legacy target-tray encoding: `ams_index*4 + tray` when loading from an AMS tray; `254` when loading from an external spool; `255` for **unload** (used for both `slot_id` and `target` on unload). |
| `curr_temp` | int | Always `0` in this client (template default, never overridden). |
| `tar_temp` | int | Target nozzle temperature for the load. Defaults to the midpoint of the filament's `nozzle_temp_min`/`nozzle_temp_max` unless the service call supplies an explicit `temperature`. |

Used for both the `load_filament` and `unload_filament` HA services (unload publishes
`slot_id=255, target=255`, no temperature field set beyond the template's `tar_temp: 0`). Gated by
`Features.AMS_SWITCH_COMMAND` — printers without this feature must use the older per-tray G-code
mechanism instead (not exposed as a separate command constant here; the integration simply refuses
the service call with "Loading filament is not available for this printer's firmware version").
Feature availability by model (from `models.py::supports_feature`):

| Model family | `AMS_SWITCH_COMMAND` supported when |
|---|---|
| P1 (P1P/P1S) | firmware ≥ `01.02.99.10` |
| X1E | never (unknown support) |
| X1/X1C | firmware ≥ `01.05.06.01` |
| A1/A1mini, A2L, H2-series, P2S, X2D | always `True` |

### `AMS_FILAMENT_SETTING_TEMPLATE` — set filament profile/color/temps for a tray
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
| Field | Type | Meaning |
|---|---|---|
| `ams_id` | int | AMS unit index, or `255` for the external spool. |
| `tray_id` | int | Tray index within the AMS (0-based). |
| `tray_info_idx` | string | Filament profile/setting ID (e.g. Bambu's internal filament catalog ID); from service-call `tray_info_idx`, default `""`. |
| `tray_color` | string | Hex `RRGGBBAA` (alpha channel always forced to `FF`); accepts input with or without a leading `#`, uppercased before sending. |
| `tray_type` | string | Filament type string, e.g. `"PLA"`, `"ABS"`; from service-call `tray_type`, default `""` (note: field name in the live call is populated from `data.get('tray_type', '')`, overriding the template's `"PLA"` default). |
| `nozzle_temp_min` | int | From service-call `nozzle_temp_min`, default `'200'` (string default, coerced by the printer). |
| `nozzle_temp_max` | int | From service-call `nozzle_temp_max`, default `'240'`. |

Requires either a non-empty AMS tray or the external spool; refuses to run against an empty AMS
tray. Requires `Features.AMS` when not targeting the external spool.

### `AMS_READ_RFID_TEMPLATE`
```json
{"print": {"sequence_id": "0", "command": "ams_get_rfid", "ams_id": 0, "slot_id": 0}}
```
| Field | Type | Meaning |
|---|---|---|
| `ams_id` | int | AMS unit index. |
| `slot_id` | int | Tray index within the AMS. |

Requests the printer re-read the RFID tag in the given tray (used to refresh filament identity after
a spool swap). Only used when `Features.AMS_READ_RFID_COMMAND` is supported; otherwise the client
falls back to the raw `M620 R{global_tray_index}` G-code via `SEND_GCODE_TEMPLATE` (§2). Feature
availability:

| Model family | `AMS_READ_RFID_COMMAND` supported when |
|---|---|
| A1/A1mini | firmware ≥ `01.06.00.00` |
| P1 | firmware ≥ `01.08.01.00` |
| X1E | never (unknown) |
| X1/X1C | firmware ≥ `01.09.00.00` |
| others (A2L, H2-series, P2S, X2D) | always `True` |

### `AMS_FILAMENT_DRYING_TEMPLATE` — AMS 2 Pro / AMS HT dryer control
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
| Field | Type | Required/Range | Meaning |
|---|---|---|---|
| `ams_id` | int | required | AMS unit index (resolved from the target HA device). |
| `temp` | int | start only; `45`–`85` (`<= 65` if the unit is not specifically an "AMS HT" model) | Drying target temperature in °C. |
| `cooling_temp` | int | start only; hardcoded `45` | "Must be at least 45 or the command is ignored" (comment in source). |
| `duration` | int | start only; `1`–`24` | Drying duration in hours. |
| `humidity` | int | always `0` in this client | Present in the payload but never set by any code path (template default `0`). |
| `mode` | int | `1` = start drying, `0` = stop drying | Drive value for start vs. stop service calls (`start_filament_drying` vs `stop_filament_drying`). |
| `rotate_tray` | bool | start only; from service-call `rotate_tray`, default `False` | Whether to periodically rotate/index the tray during drying. |

Only valid for AMS models whose HA `model` string is in `AMS_DRYING_MODELS = ["AMS 2 Pro", "AMS HT"]`
(`const.py`). Feature gate `Features.AMS_DRYING_SETTINGS` further restricts availability:

| Model family | `AMS_DRYING_SETTINGS` supported when |
|---|---|
| P2S | firmware ≥ `01.01.50.40` |
| H2C | firmware ≥ `01.01.50.00` |
| all others | `False` |

(Separately, `Features.AMS_DRYING` — presence of AMS drying data/capability at all, as opposed to
this settings command specifically — is available on all models except A1 below fw `01.06.10.33` and
P1 below fw `01.07.50.18`, and unsupported on X1E.)

### `RETRY_LOAD_FILAMENT_TEMPLATE`
```json
{"print": {"sequence_id": "0", "command": "ams_control", "param": "resume"}}
```
Resumes/retries an AMS filament-load operation that's waiting on user action (e.g. after clearing a
jam). No other parameters.

### `DONE_LOAD_FILAMENT_TEMPLATE`
```json
{"print": {"sequence_id": "0", "command": "ams_control", "param": "done"}}
```
Signals the AMS filament-load/change wizard step is complete. No other parameters.

---

## 4. LED / Light Control

All light commands share the `system.ledctrl` shape:

```json
{
  "system": {
    "sequence_id": "0",
    "command": "ledctrl",
    "led_node": "chamber_light",
    "led_mode": "on",
    "led_on_time": 500,
    "led_off_time": 500,
    "loop_times": 0,
    "interval_time": 0
  }
}
```

| Field | Type | Meaning |
|---|---|---|
| `led_node` | string | Which light: `"chamber_light"`, `"chamber_light2"`, or `"heatbed_light"`. |
| `led_mode` | string | `"on"` or `"off"`. |
| `led_on_time` / `led_off_time` | int (ms) | Blink on/off durations; `500`/`500` for chamber lights (though mode is a steady on/off, not blinking, in practice), `0`/`0` for the heatbed light. |
| `loop_times` | int | Number of blink loops; always `0` (no blinking requested) in this client. |
| `interval_time` | int | always `0`. |

| Constant | `led_node` | `led_mode` |
|---|---|---|
| `CHAMBER_LIGHT_ON` | `chamber_light` | `on` |
| `CHAMBER_LIGHT_OFF` | `chamber_light` | `off` |
| `CHAMBER_LIGHT_2_ON` | `chamber_light2` | `on` |
| `CHAMBER_LIGHT_2_OFF` | `chamber_light2` | `off` |
| `HEATBED_LIGHT_ON` | `heatbed_light` | `on` |
| `HEATBED_LIGHT_OFF` | `heatbed_light` | `off` |

Calling code (`Lights.TurnChamberLightOn`/`Off` in `models.py`) always publishes the primary
`CHAMBER_LIGHT_*` command, and **additionally** publishes the corresponding `CHAMBER_LIGHT_2_*`
command when the printer supports `Features.CHAMBER_LIGHT_2` — i.e. dual-chamber-light printers (H2
series and X2D, per `supports_feature`) get both lights driven together as one logical "chamber
light" entity in HA. `HEATBED_LIGHT_*` is only exposed when `Features.HEATBED_LIGHT` is supported —
H2-series printers only.

---

## 5. Speed / Fan / Airflow Control

### `SPEED_PROFILE_TEMPLATE` — print speed profile
```json
{"print": {"sequence_id": "0", "command": "print_speed", "param": "2"}}
```
| Field | Type | Meaning |
|---|---|---|
| `param` | string of int | Speed profile ID, stringified. Valid values come from `const.py`'s `SPEED_PROFILE` map: `1` = `silent`, `2` = `standard`, `3` = `sport`, `4` = `ludicrous`. |

No explicit model gating in the code — assumed universal.

### `AIRDUCT_SET_MODE_TEMPLATE` — air duct / filtration mode
```json
{"print": {"sequence_id": "0", "command": "set_airduct", "modeId": 1, "submode": -1}}
```
| Field | Type | Meaning |
|---|---|---|
| `modeId` | int | Air duct mode. From `const.py`'s `AIRDUCT_MODES`: `0` = `cooling`, `1` = `heating`, `2` = `laser`. Resolved from the HA `select` entity's chosen option string back to its integer key (default `0` if not found). |
| `submode` | int | Always `-1` in this client (template default, never overridden) — meaning/valid range beyond "unset" is not established by this codebase. |

Gated by `Features.AIRDUCT_MODE`, supported only on H2-series, P2S, and X2D printers ("Airduct mode
(Filter/Heating and Cooling) is present on P2S and H2 series" — source comment).

---

## 6. Prompt Sound / Buzzer Control

### `PROMPT_SOUND_ENABLE` / `PROMPT_SOUND_DISABLE`
```json
{"print": {"sequence_id": "0", "command": "print_option", "sound_enable": true}}
```
```json
{"print": {"sequence_id": "0", "command": "print_option", "sound_enable": false}}
```
No other parameters. Comment in `commands.py` marks this "A1 and H2D only", but the actual runtime
gate (`Features.PROMPT_SOUND` in `models.py`) is broader — it covers A1/A1mini, A2L, H2-series, P2S,
and X2D — gated additionally on the printer *not* currently requiring MQTT signing
(`not self.print_fun.mqtt_signature_required`). Controls whether the printer beeps on
prompts/notifications during a print.

### `BUZZER_SET_SILENT` / `BUZZER_SET_ALARM` / `BUZZER_SET_BEEPING`
```json
{"print": {"sequence_id": "0", "command": "buzzer_ctrl", "mode": 0, "reason": ""}}
```
| Field | Type | Meaning |
|---|---|---|
| `mode` | int | `0` = silent, `1` = alarm (fire alarm), `2` = beeping (attention beep). |
| `reason` | string | Always empty string `""` in this client. |

| Constant | `mode` |
|---|---|
| `BUZZER_SET_SILENT` | `0` |
| `BUZZER_SET_ALARM` | `1` |
| `BUZZER_SET_BEEPING` | `2` |

Comment marks this "H2D only"; the actual runtime feature gate is `Features.FIRE_ALARM_BUZZER`,
which `supports_feature()` restricts to the whole H2-series family (H2C/H2D/H2DPRO/H2S), not H2D
alone. Two buttons are exposed: "silence" (`BUZZER_SET_SILENT` alone) and "fire alarm"
(`BUZZER_SET_ALARM` alone); a third internal helper, "attention beep", first publishes
`BUZZER_SET_SILENT` then `BUZZER_SET_BEEPING` back-to-back ("need to reset first for it to work
properly" — source comment) but does not appear wired to its own button in `button.py` as read.

---

## 7. Firmware / System

### `GET_VERSION`
```json
{"info": {"sequence_id": "0", "command": "get_version"}}
```
Requests firmware/hardware/module version info; response arrives as an `info` payload with
`info.command == "get_version"` on the report topic (handled by `BambuClient.on_message` →
`_device.info_update`). See `connection.md` §9 for when this is (re-)issued automatically.

### `UPGRADE_CONFIRM_TEMPLATE` — confirm/trigger an OTA firmware upgrade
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
| Field | Type | Meaning |
|---|---|---|
| `module` | string | Always `"ota"`. |
| `reason` | string | Always `""` (unset). |
| `result` | string | Always `"success"` (template default; not conditionally set elsewhere in this client). |
| `src_id` | int | Always `2` (unexplained fixed constant — likely an internal source/channel ID meaning "app/cloud-initiated"). |
| `upgrade_type` | int | Always `4` (unexplained fixed constant — likely enumerates OTA trigger type). |
| `url` | string | Built by `pybambu/utils.py::upgrade_template()` by regex-parsing an "offline package" URL of the form `.../offline/{model}/{version}/{hash}/offline-{...}.zip` scraped from Bambu's firmware update-check page, then substituting `{model}`, `{version}`, `{hash}` (all extracted from that URL) and `{stamp}` (also from that URL's filename) into the template's signed-manifest URL pattern. |
| `version` | string | The firmware version string extracted from the same source URL. |

Called from `pybambu/models.py` (around the firmware-update-check code path, line ~767) as part of
triggering an available OTA update via MQTT after the client has independently determined (by
scraping Bambu's public update site) that a newer firmware package exists.

### `GET_ACCESSORIES`
```json
{"system": {"sequence_id": "0", "command": "get_accessories", "accessory_type": "none"}}
```
| Field | Type | Meaning |
|---|---|---|
| `accessory_type` | string | Always `"none"` in this client — likely a filter value the firmware supports for narrowing the accessory query, unused here. |

Comment marks this "X1 only currently". **Not currently invoked anywhere else in the codebase** (no
call sites found outside its own definition) — defined but effectively dead code as of this pinned
version, presumably scaffolding for a not-yet-implemented accessories feature (e.g. AMS/hub
peripheral enumeration).

---

## 8. Push / State-Sync Commands

See `connection.md` §9 for full behavioral detail; summarized here for completeness since they are
commands like any other:

### `PUSH_ALL`
```json
{"pushing": {"sequence_id": "0", "command": "pushall"}}
```
Requests one complete state dump (all telemetry fields) rather than the printer's normal incremental
push behavior. Published on every (re)connect and on manual "Force Refresh".

### `START_PUSH`
```json
{"pushing": {"sequence_id": "0", "command": "start"}}
```
Asks the printer to (re)start its periodic status-push loop. Published automatically when the
60-second data watchdog fires (see `connection.md` §8), as a lighter-weight nudge than `pushall`.

---

## Source

- `references/ha-bambulab/custom_components/bambu_lab/pybambu/commands.py` — all command templates
  (full file, lines 1-172)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`:
  - `Features` `IntEnum` (lines 40-68)
  - `SPEED_PROFILE` dict (lines 192-197)
  - `AIRDUCT_MODES` dict (lines 199-203)
  - `AMS_DRYING_MODELS` / `AMS_MODELS` (lines 213-223)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`:
  - `BambuLabDevice.supports_feature` (~lines 157-308) — per-model/per-firmware-version feature
    gating for `AIRDUCT_MODE`, `AMS_READ_RFID_COMMAND`, `AMS_SWITCH_COMMAND`, `AMS_DRYING_SETTINGS`,
    `CHAMBER_LIGHT_2`, `FIRE_ALARM_BUZZER`, `HEATBED_LIGHT`, `PROMPT_SOUND`,
    `MQTT_ENCRYPTION_FIRMWARE`
  - `Lights.TurnChamberLightOn/Off`, `TurnHeatbedLightOn/Off` (~lines 399-423)
  - `Info.set_prompt_sound`, `set_airduct_mode`, `buzzer_silence`, `buzzer_fire_alarm`,
    `buzzer_attention_beep` (~lines 2384-2405)
  - `SpeedProfile.SetSpeed` (~lines 3185-3193)
  - `mqtt_signature_required` property (~lines 3582-3584)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/utils.py` — `upgrade_template` (~lines
  414-431)
- `references/ha-bambulab/custom_components/bambu_lab/coordinator.py` — `_handle_service_call_event`
  and per-service handlers `_service_call_*` (~lines 244-718)
- `references/ha-bambulab/custom_components/bambu_lab/button.py` — `PAUSE`/`RESUME`/`STOP`/buzzer
  button wiring and feature gating (full file)
