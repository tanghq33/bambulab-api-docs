# AMS, System, Camera, and XCam Commands

This page covers the `print.ams_mapping` configuration concept plus the `print`, `system`,
`camera`, and `xcam` commands that configure device behavior rather than driving the print
job directly: object skipping, print options, LED control, access-code retrieval, nozzle
accessory reporting, IP-camera recording/timelapse toggles, and XCam AI-detection modules.

All requests are published to the printer's local MQTT request topic as a single top-level
key (`print`, `system`, `camera`, or `xcam`) containing a `sequence_id` and `command` field,
matching the general request/report envelope used across the local MQTT command set.

## AMS Mapping Configuration (`ams_mapping`)

`ams_mapping` is not a standalone command — it's a parameter embedded inside print-start
commands (e.g. `print.project_file`) that tells the printer which physical AMS slot to pull
each filament color from for a multi-color/multi-material job.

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

- Each **position** in the array corresponds to a color slot in the sliced print file, but
  filled from the **end of the array backwards** rather than from the start.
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
- Unused leading positions must be padded with `-1`; only the trailing N positions (N = number
  of colors actually used by the sliced file) carry real slot numbers.
- AMS slot numbers are zero-indexed (`0`-`3`).
- Color indices from the slicer/print file are also zero-indexed, but they are mapped onto the
  array from the right, not the left.
- If the mapping doesn't correctly reflect what's loaded, the printer does not reject the job
  outright — it starts, then pauses when it reaches a color it can't resolve correctly, so the
  mapping must be validated against what's physically loaded in the AMS before sending.
- `use_ams` must be set to `true` in the same print command whenever `ams_mapping` is supplied,
  or the mapping is ignored.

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

**Report**

No dedicated report envelope — the change surfaces as an update to the general status push
(`pushing.pushall`, documented in `state-schema/push-status.md`), specifically its `s_obj` field:

| Field | Type | Meaning |
|---|---|---|
| `s_obj` | array of int | Object IDs that have been skipped/canceled so far |

```json
{ "s_obj": [206] }
```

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

**Report**

No dedicated report payload — follows the printer's standard/basic acknowledgment structure
(a `result` field indicating success, no additional fields specific to this command).

## system.ledctrl

Controls the printer's chamber light or work (nozzle-area) light.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"ledctrl"` |
| `led_node` | string | yes | `"chamber_light"` or `"work_light"` |
| `led_mode` | string | yes | `"on"`, `"off"`, or `"flashing"` |
| `led_on_time` | int (ms) | yes | LED on-duration; only meaningful in `"flashing"` mode but must always be present |
| `led_off_time` | int (ms) | yes | LED off-duration; only meaningful in `"flashing"` mode but must always be present |
| `loop_times` | int | yes | Number of times to repeat the flash loop; only meaningful in `"flashing"` mode but must always be present |
| `interval_time` | int (ms) | yes | Interval between flash loops; only meaningful in `"flashing"` mode but must always be present |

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

## system.get_access_code

Retrieves the printer's LAN access code (the credential used to authenticate the local MQTT
connection).

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"get_access_code"` |

```json
{
  "system": {
    "sequence_id": "0",
    "command": "get_access_code"
  }
}
```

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

## system.set_accessories.nozzle

Reports/updates the nozzle type and diameter currently installed, as an accessory update under
the `set_accessories` command family.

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

No report structure is documented in the source for this command.

## camera.ipcam_record_set

Enables or disables local recording of the print via the printer's built-in camera.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"ipcam_record_set"` |
| `control` | string | yes | `"enable"` or `"disable"` |

```json
{
  "camera": {
    "sequence_id": "0",
    "command": "ipcam_record_set",
    "control": "enable"
  }
}
```

**Report**

No dedicated report payload — follows the printer's standard/basic acknowledgment structure.

## camera.ipcam_timelapse

Enables or disables timelapse capture of the print via the printer's built-in camera.

**Request**

| Field | Type | Required | Meaning |
|---|---|---|---|
| `sequence_id` | string | yes | Request sequence ID |
| `command` | string | yes | `"ipcam_timelapse"` |
| `control` | string | yes | `"enable"` or `"disable"` |

```json
{
  "camera": {
    "sequence_id": "0",
    "command": "ipcam_timelapse",
    "control": "enable"
  }
}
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

## Source

`references/OpenBambuAPI/mqtt.md` lines 859-1145.
