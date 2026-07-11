# Device & System Identity Fields

Field-by-field documentation for the top-level device state object plus the device-identity/system
sub-objects it owns: `Info`, `Upgrade`, `HomeFlag`, `ExtruderTool`, and `Extruder` — plus the
`online` object, a system-level connectivity block reported as a sibling of `print` in the report
envelope. See [`overview.md`](./overview.md) for how these fit into the whole schema and how MQTT
payloads are dispatched.

## Device state (top level)

The top-level device state is built once per connection and mutated in place as MQTT messages
arrive. It has no single JSON key of its own; each field below is itself a sub-object parsed from
part of `report.print` / `report.info`.

| Field | Type | Populated from | Meaning |
|---|---|---|---|
| `temperature` | object | `report.print` (see [temperature-fans-lights.md](./temperature-fans-lights.md)) | Bed/chamber/nozzle temperatures. |
| `lights` | object | `report.print.lights_report` | Chamber/heatbed/work light state. |
| `info` | object | `report.print` + `report.info` | Device identity, network, firmware version, nozzle config. See below. |
| `upgrade` | object | `report.print.upgrade_state` | Firmware OTA progress/availability. See below. |
| `print_job` | object | `report.print` | Current print job state. See [print-job.md](./print-job.md). |
| `fans` | object | `report.print` | Fan speeds. See [temperature-fans-lights.md](./temperature-fans-lights.md). |
| `speed` | object | `report.print.spd_lvl`/`spd_mag` | Active speed profile. |
| `stage` | object | `report.print.stg_cur`/`print_type` | Human-readable current print stage. |
| `ams` | object | `report.print.ams` | AMS units/trays. See [ams.md](./ams.md). |
| `external_spool` | array (length 2, indices 0 and 1) | `report.print.vt_tray` | Non-AMS spool holder(s). |
| `hms` | object | `report.print.hms` | Active HMS error/warning codes. See [hms-and-errors.md](./hms-and-errors.md). |
| `print_error` | object | `report.print.print_error` | Current blocking print error code. |
| `camera` | object | `report.print.ipcam` | RTSP/recording/timelapse camera settings. |
| `home_flag` | object | `report.print.home_flag` | Bit-flag decode (axes homed, SD card, door, 220V, etc). See below. |
| `extruder` | object | `report.print.device.extruder.state` | Active nozzle index (dual-nozzle printers). See below. |
| `extruder_tool` | object | `report.print.device.ext_tool` | Mounted tool head (laser/cutter/none). See below. |
| `hotend_rack` | object | `report.print` | Vortek tool-changer hotend rack state (H2C). |
| `chamber_image` | binary buffer | local TCP JPEG stream (not MQTT) | Latest camera frame for image-only camera models. |
| `cover_image` | binary buffer | cloud API / FTP (not MQTT) | Print job cover/preview thumbnail. |
| `pick_image` | binary buffer | FTP (not MQTT) | AI "object pick" exception image. |
| `print_fun` | object | `report.print.fun` | Decoded `fun` hex bitfield; used to detect an MQTT command-signing requirement. |

### Full-state tracking

State is considered fully initialized once both a full `push_status` print report (`command ==
"push_status"` and `msg == 0`) and a full `get_version` response have been received at least once
since connecting.

Every printer other than the A1, A1 Mini, and A2L uses a CoreXY kinematic layout; those three
models use a different (bed-slinger-style) layout, which is worth accounting for in any client
logic that assumes CoreXY motion behavior.

## `Info` — device identity, connectivity, firmware

Device identity, connectivity, firmware, and a few miscellaneous system-level sensors (door, air
duct). Populated from two separate sources: the `report.info` block (only present on a
`get_version` response) and the `report.print` block (present on every print report).

| Field | Type | JSON key (source block) | Meaning | Example |
|---|---|---|---|---|
| `device_type` | string | `report.info.module[]` (inspecting the `project_name` of the `ota`/`esp32` modules) | Printer model identifier. | `"P1P"`, `"X1C"`, `"H2D"` |
| `wifi_signal` | integer | `report.print.wifi_signal` (string like `"-53dBm"`, suffix stripped and cast to integer) | WiFi signal strength in dBm. Because raw signal strength updates are noisy, clients typically throttle propagating changes on this field to at most once every 60 seconds. | `-53` (from `"-53dBm"`) |
| `hw_ver` | string | `report.info.module[]` | Hardware version string of the primary module. | `"OTA"` |
| `sw_ver` | string | `report.info.module[]` | Firmware version string of the primary module, e.g. `"01.07.00.00"`. Not known until the first `get_version` response is received. | `"01.07.00.00"` |
| `new_version_state` | integer | `report.print.upgrade_state.new_version_state` | Firmware-update-available indicator: `1` = upgrade available, `2` = no upgrade available. | `2` |
| `nozzle_diameters` | object keyed `{0, 1}` | New: `report.print.device.nozzle.info[]` (`{id, diameter, type}` entries, id `0`/`1`). Old: `report.print.nozzle_diameter` (single flat float, applies to id `0`). | Per-nozzle diameter in mm. Index `0` = right nozzle, `1` = left nozzle (dual-nozzle printers). | `{0: 0.4, 1: null}` |
| `nozzle_types` | object keyed `{0, 1}` | Same source as `nozzle_diameters`; new-style raw `type` codes (e.g. `"HS01"`) decode into names like `hardened_steel` / `high_flow_hardened_steel` / `tpu_high_flow`. Old-style flat `report.print.nozzle_type` is already a name string. | Per-nozzle type name. | `{0: "hardened_steel", 1: null}` |
| `extruder_filament_state` | boolean | `report.print.hw_switch_state` | Whether the extruder's filament presence switch is triggered. | `true` |
| `door_open` | boolean | X1 family: `report.print.home_flag` bit `DOOR_OPEN` (`0x00800000`). Non-X1: `report.print.stat` (hex string) bit `DOOR_OPEN` (`0x00800000`). | Chamber door open/closed sensor, where present. | `home_flag=-1066934785` → `false` (closed); `home_flag=-1058546177` → `true` (open). Newer-style: `stat="46258008"` → `false`; `stat="46A58008"` → `true`. |
| `airduct_mode` | integer | `report.print.device.airduct.modeCur` | Currently active air-duct mode id (Filtration/Heating+Cooling, on printers that support it). | `1` |
| `airduct_modes_available` | array of strings | `report.print.device.airduct.modeList[]`, mapped through a mode-name lookup | Human-readable names of the air-duct modes this printer supports. | derived per-model |
| `ip_address` | string | `report.print.net.info[]` (first non-zero `ip` value, decoded from its packed integer form) | Printer's local IP address. | decoded from the packed integer |

### Nozzle type code decoding

The raw `type` code from `device.nozzle.info[].type` (e.g. `"HS01"`) decodes as: 2nd character `U`
→ `tpu_high_flow`; 2nd character `H` or `E` → `high_flow_` prefix, else no prefix; last two digits
map `00`→`stainless_steel`, `01`→`hardened_steel`, `05`→`tungsten_carbide` (else `unknown`).
Example: `"HS01"` → `hardened_steel`; `"HS00"` → `stainless_steel`; `"HX05"` (`X` prefix — not
`H`/`E`/`U`, so no flow prefix) → `tungsten_carbide`.

## `Upgrade` — firmware OTA/upgrade progress

Populated entirely from `report.print.upgrade_state`. The upgrade-state payload shape differs
across firmware families: a "P1-style" shape (`new_ver_list`, a structured array of `{name,
cur_ver, new_ver}` per module) and an "X1-style" shape (flat `*_new_version_number` string fields,
no `new_ver_list`). Both shapes are firmware/protocol-version characteristics rather than strictly
tied to physical printer family — treat both as valid and handle whichever is present.

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `upgrade_progress` | integer | `report.print.upgrade_state.progress` (string, cast to integer; empty/invalid string → `0`) | OTA progress percentage (0-100). | `0` |
| `new_version_state` | integer | `report.print.upgrade_state.new_version_state` | `1` = new firmware available, `2` = no update available. | `2` |
| `new_ver_list` | array of objects | `report.print.upgrade_state.new_ver_list` | P1-style structured list of `{name, cur_ver, new_ver, cur_release_type, new_release_type}` per upgradable module (`ota`, `ams/0`, etc). Empty on X1-style payloads. | `[]` |
| `cur_version` | string | defaults to `sw_ver`; when `new_version_state == 1` and an `ota` entry exists in `new_ver_list`, that entry's `cur_ver` | Current firmware version as understood by the upgrade flow. | mirrors `sw_ver` |
| `new_version` | string | defaults to `sw_ver`; when `new_version_state == 1`, taken from the `ota` entry's `new_ver` (P1-style) or from `upgrade_state.ota_new_version_number` (X1-style, when `new_ver_list` is empty) | Available/target firmware version. | mirrors `sw_ver` when no upgrade pending |

Two special-case zeroing rules apply: if `progress` reads `100` but the status `message` is exactly
`"0%, 0B/s"` (P1-style) or `"RK1126 start write flash success"` (X1-style), treat
`upgrade_progress` as `0` — these are observed printer-reported artifacts of a just-completed/reset
upgrade cycle rather than an in-progress one.

The raw `upgrade_state` object also carries several fields worth being aware of even where a
client doesn't need to parse them into a dedicated field: `sequence_id` (this subsystem's own
internal correlation counter, distinct from the string `sequence_id` used at the envelope/top
level), `status` (string, e.g. `"IDLE"`), `message`, `module` (literal string `"null"` used as the
"nothing in progress" sentinel rather than a JSON `null`), `dis_state` (display/notification banner
state code), `err_code`, `force_upgrade` (mandatory-upgrade flag, distinct from — but analogous to
— the top-level `print.force_upgrade` field), `consistency_request`, and the individual
`ota_new_version_number`/`ams_new_version_number`/`ahb_new_version_number` string fields (the
X1-style shape `new_version`/`cur_version` above already read from).

## `HomeFlag` — axis/hardware bit flags

Bit-flag decode of the single integer `report.print.home_flag` value. The raw value is a signed
32-bit integer on the wire (e.g. `-1066934785`); performing a bitwise AND against the (positive)
flag masks below behaves identically to an unsigned 32-bit AND when using arbitrary-precision
arithmetic, so no explicit unsigning step is required.

### Bit flags

| Bit (hex) | Name | Meaning |
|---|---|---|
| `0x00000001` | `X_AXIS` | X axis has completed homing. |
| `0x00000002` | `Y_AXIS` | Y axis has completed homing. |
| `0x00000004` | `Z_AXIS` | Z axis has completed homing. |
| `0x00000008` | `VOLTAGE220` | Printer is configured/detected for 220V mains (vs 110V). |
| `0x00000010` | `XCAM_AUTO_RECOVERY_STEP_LOSS` | XCam "auto-recover from step loss" feature is enabled. |
| `0x00000020` | `CAMERA_RECORDING` | Internal/chamber camera is currently recording. |
| *(gap: `0x00000040`)* | — | Not defined. |
| `0x00000080` | `AMS_CALIBRATE_REMAINING` | AMS filament-remaining calibration is in a pending/active state. |
| `0x00000100` | `SD_CARD_PRESENT` | SD card detected. |
| `0x00000200` | `SD_CARD_ABNORMAL` | SD card detected but reporting an abnormal/error state. |
| `0x00000400` | `AMS_AUTO_SWITCH` | AMS automatic filament-switch-on-runout feature is enabled. |
| *(gap: `0x00000800`–`0x00010000`)* | — | Not defined. |
| `0x00020000` | `XCAM_ALLOW_PROMPT_SOUND` | XCam is allowed to emit prompt/alert sounds. |
| `0x00040000` | `WIRED_NETWORK` | Printer is connected via wired Ethernet rather than WiFi. |
| `0x00080000` | `FILAMENT_TANGLE_DETECT_SUPPORTED` | Printer hardware supports filament-tangle detection. |
| `0x00100000` | `FILAMENT_TANGLE_DETECTED` | A filament tangle is currently detected. |
| `0x00200000` | `SUPPORTS_MOTOR_CALIBRATION` | Printer supports motor noise calibration. |
| *(gap: `0x00400000`)* | — | Not defined. |
| `0x00800000` | `DOOR_OPEN` | Chamber door is open (X1 family; see `Info.door_open` above). |
| *(gap: `0x01000000`, `0x02000000`)* | — | Not defined. |
| `0x04000000` | `INSTALLED_PLUS` | The P1→P1S ("Plus") hardware upgrade kit is installed. |
| `0x08000000` | `SUPPORTED_PLUS` | The printer supports the P1→P1S upgrade kit (regardless of whether it's installed). |
| *(gap: `0x10000000`–`0x80000000`)* | — | Not defined. |

Derived values: `sdcard_status` is `"abnormal"` if `SD_CARD_ABNORMAL` is set, else `"normal"` if
`SD_CARD_PRESENT` is set, else `"missing"`. `homed` is `true` only if all of the X/Y/Z axis-homed
bits are set.

Example decodes: `home_flag = -1066934785` decodes to all axes homed, 220V, SD card
present/normal, wired network, door closed, P1S-upgrade bits unset. `home_flag = -1058546177` is
identical except `DOOR_OPEN` is set. `home_flag = 224478464` decodes to no axes homed, not 220V, SD
card present, wired network unset, door closed, and both `INSTALLED_PLUS`/`SUPPORTED_PLUS` set
(consistent with a P1S-class board).

## `ExtruderTool` — mounted tool head

Represents which physical tool head is mounted on tool-changer-capable printers (H2-series/X2-series
with the Vortek/tool-changer accessory). Populated entirely from `report.print.device.ext_tool`.

| Field | Type | JSON key | Meaning |
|---|---|---|---|
| `state` | string | Derived from `report.print.device.ext_tool.mount` and `.type` | The mounted tool: `mount == 0` → `"none"`; `mount == 1` and `type == "LB00"` → `"laser10"`; `mount == 1` and `type == "LB01"` → `"laser40"`; `mount == 1` and `type == "CP00"` → `"cutter"`; `mount == 1` with any other non-empty `type` → unrecognized. |

Example: `device.ext_tool = {"calib": 2, "low_prec": true, "mount": 0, "th_temp": 0, "type": ""}` →
`state = "none"`.

## `Extruder` — active nozzle index

Tracks which nozzle is the "active" one on dual-nozzle printers, determining which entry of other
sub-objects' (`Info`, `Temperature`) per-nozzle values should be treated as primary. Populated
entirely from `report.print.device.extruder.state`.

| Field | Type | JSON key | Meaning |
|---|---|---|---|
| `active_nozzle_index` | integer | `report.print.device.extruder.state`, bits 4-7 (`(state >> 4) & 0xF`) | Index of the currently active nozzle: `0` = right, `1` = left. The low 4 bits of `state` are an extruder count. |

Example: `device.extruder.state = 274` (binary `100010010`) → `(274 >> 4) & 0xF = 1` → left nozzle
active. `device.extruder.state = 2` → `active_nozzle_index = 0` (right nozzle, the default/
single-nozzle case).

## `online` — subsystem connectivity (report-level object)

`online` is a top-level sibling of `print` in the report envelope. It reports the connectivity
state of auxiliary printer components:

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `ahb` | boolean | `false` | Whether the AHB (an auxiliary hardware board — e.g. an extended/second-nozzle control board on multi-tool printers) is currently online. |
| `rfid` | boolean | `false` | Whether the RFID reader subsystem is currently online/responsive. |
| `version` | integer | `9` | Schema/protocol version number for this `online` object's shape. |

The top-level scalar fields `ams_rfid_status` (integer status code for the AMS's RFID subsystem as
a whole) and `ams_status` (overall AMS system status code) are related-but-distinct AMS-specific
status codes documented in [ams.md](./ams.md), not part of this `online` object.

## See also

[`overview.md`](./overview.md) for the full state composition map, [`print-job.md`](./print-job.md)
for print job/speed/stage plus the `upload` object, [`temperature-fans-lights.md`](./temperature-fans-lights.md),
[`ams.md`](./ams.md), [`camera-images.md`](./camera-images.md), and [`hms-and-errors.md`](./hms-and-errors.md).
