# Device & System Identity Fields

Field-by-field documentation for the top-level `Device` object plus the device-identity/system sub-models it owns: `Info`, `Upgrade`, `HomeFlag`, `ExtruderTool`, and `Extruder` — plus the `online` object, a system-level connectivity block that OpenBambuAPI's independent field enumeration surfaces but pybambu's dataclass breakdown does not model separately. See [`overview.md`](./overview.md) for how these fit into the whole schema and how MQTT payloads are dispatched.

All "example" values below were read directly out of `pybambu/tests/P1P.json` and `pybambu/tests/H2D.json` (fixture keys `push_all` = the `report.print` payload body, `get_version` = the `report.info` payload body), unless noted otherwise.

## `Device`

`Device` is a plain class (not a `@dataclass`) constructed once per `BambuClient` and never replaced — all fields below are set in `__init__` and then mutated in place as MQTT messages arrive. It has no single JSON key of its own; each field is itself a sub-model that parses part of `report.print` / `report.info`.

| Field | Python type | Populated from | Meaning |
|---|---|---|---|
| `_client` | `BambuClient` | constructor arg | Back-reference to the owning client, used by sub-models to publish commands / fire callbacks. Private. |
| `temperature` | `Temperature` | `report.print` (see [temperature-fans-lights.md](./temperature-fans-lights.md)) | Bed/chamber/nozzle temperatures. |
| `lights` | `Lights` | `report.print.lights_report` | Chamber/heatbed/work light state. |
| `info` | `Info` | `report.print` + `report.info` | Device identity, network, firmware version, nozzle config. See below. |
| `upgrade` | `Upgrade` | `report.print.upgrade_state` | Firmware OTA progress/availability. See below. |
| `print_job` | `PrintJob` | `report.print` | Current print job state. See [print-job.md](./print-job.md). |
| `fans` | `Fans` | `report.print` | Fan speeds. See [temperature-fans-lights.md](./temperature-fans-lights.md). |
| `speed` | `Speed` | `report.print.spd_lvl`/`spd_mag` | Active speed profile. |
| `stage` | `StageAction` | `report.print.stg_cur`/`print_type` | Human-readable current print stage. |
| `ams` | `AMSList` | `report.print.ams` | AMS units/trays. See [ams.md](./ams.md). |
| `external_spool` | `list[ExternalSpool]` (length 2, indices 0 and 1) | `report.print.vt_tray` | Non-AMS spool holder(s). |
| `hms` | `HMSList` | `report.print.hms` | Active HMS error/warning codes. See [hms-and-errors.md](./hms-and-errors.md). |
| `print_error` | `PrintError` | `report.print.print_error` | Current blocking print error code. |
| `camera` | `Camera` | `report.print.ipcam` | RTSP/recording/timelapse camera settings. |
| `home_flag` | `HomeFlag` | `report.print.home_flag` | Bit-flag decode (axes homed, SD card, door, 220V, etc). See below. |
| `extruder` | `Extruder` | `report.print.device.extruder.state` | Active nozzle index (dual-nozzle printers). See below. |
| `extruder_tool` | `ExtruderTool` | `report.print.device.ext_tool` | Mounted tool head (laser/cutter/none). See below. |
| `hotend_rack` | `HotendRack` | `report.print` | Vortek tool-changer hotend rack state (H2C). |
| `push_all_data` | `dict \| None` | last full `report.print` message where `command == "push_status"` and `msg == 0` | Raw copy of the last full push; also doubles as a "seen first full push" sentinel (starts `None`). |
| `get_version_data` | `dict \| None` | last `report.info` message where `command == "get_version"` | Raw copy of the last version dump; also doubles as a "seen first version response" sentinel (starts `None`). |
| `chamber_image` | `ChamberImage` | local TCP JPEG stream (not MQTT) | Latest camera frame for image-only camera models. |
| `cover_image` | `CoverImage` | Bambu Cloud API / FTP (not MQTT) | Print job cover/preview thumbnail. |
| `pick_image` | `PickImage` | FTP (not MQTT) | AI "object pick" exception image. |
| `print_fun` | `PrintFun` | `report.print.fun` | Decoded `fun` hex bitfield; currently used only to detect MQTT command-signing requirement. |

### Methods and derived properties

| Member | Kind | Behavior |
|---|---|---|
| `print_update(data)` | method | Entry point for every `report.print` message. Calls `print_update(data=data)` on every sub-model above (in a fixed order — `extruder` is deliberately updated before `ams`/`external_spool`/`temperature` since those read `extruder.active_nozzle_index`), then updates `push_all_data` if the message is a full push (`command == "push_status"` and `msg == 0`), then unconditionally fires the `event_printer_data_update` callback. |
| `info_update(data)` | method | Entry point for every `report.info` message with `command == "get_version"`. Calls `info_update(data=data)` on `info`, `home_flag`, and `ams`, then latches `get_version_data`. |
| `observe_system_command(data)` | method | Entry point for `report.system` messages; currently only forwards `ledctrl`/`heatbed_light` echoes to `lights.observe_system_command`. |
| `has_full_printer_data` | `@property bool` | `True` once both `push_all_data` and `get_version_data` are non-`None` — i.e. both a full print-state push and a full version dump have been received at least once since connecting. |
| `is_core_xy` | `@property bool` | `True` unless `info.device_type` is A1, A1 Mini, or A2L (those printers use a bed-slinger/different kinematic layout rather than CoreXY). |
| `supports_feature(feature)` | method | Capability matrix, keyed by `info.device_type` (and sometimes `info.sw_ver` via `supports_sw_version`), covering ~25 `Features` enum values (camera type, AMS presence, chamber fan/temperature presence, dual nozzles, door sensor, etc). Not printer state itself, but the mechanism the rest of the integration uses to interpret model-specific fields correctly. |
| `supports_sw_version(version)` | method | Compares `info.sw_ver` against a target version string; treats any X1-family "99.x.x.x"-style version as equivalent to `01.08.02.00` for comparison purposes. |

## `Info`

Device identity, connectivity, firmware, and a few miscellaneous system-level sensors (door, air duct). Populated by two separate handlers: `info_update(data)` (fed the `report.info` block, only on a `get_version` response) and `print_update(data)` (fed the `report.print` block, on every print report).

| Field | Python type | JSON key (source block) | Meaning | Example |
|---|---|---|---|---|
| `serial` | `str` | not from MQTT — copied from `client._serial` (the integration's configured device serial) at construction | Printer serial number. | (from HA config, not MQTT) |
| `device_type` | `str` | `report.info.module[]` (via `get_printer_type()`, which inspects the `project_name` of the `ota`/`esp32` modules) | Printer model identifier (e.g. `P1P`, `X1C`, `H2D`). | `"P1P"` (constructor default from config; refined once modules are parsed) |
| `wifi_signal` | `int` | `report.print.wifi_signal` (string like `"-53dBm"`, suffix stripped and cast to `int`) | WiFi signal strength in dBm. Updates are throttled: a changed value only triggers a "changed" result if ≥60s have passed since the last time a wifi-signal-driven change was sent, to avoid noisy per-message churn on A1/P1 printers. | `-53` (from `"-53dBm"` in `P1P.json`) |
| `wifi_sent` | `datetime` | not from MQTT — internal bookkeeping timestamp | Last time a wifi-signal-triggered change was allowed through the 60s throttle. | n/a |
| `hw_ver` | `str` | `report.info.module[]` (via `get_hw_version()`) | Hardware version string of the primary module. | `"OTA"` (P1P `ota` module `hw_ver`) |
| `sw_ver` | `str` | `report.info.module[]` (via `get_sw_version()`) | Firmware version string of the primary module, e.g. `"01.07.00.00"`; starts as `"unknown"` until the first `get_version` response. | `"01.07.00.00"` (P1P `ota` module) |
| `online` | `bool` | not from `report.*` — set by `Info.set_online()`, called from `BambuClient.on_message`/`_on_disconnect` | Whether the client currently considers the printer reachable (message received vs. MQTT disconnect/watchdog timeout). Not to be confused with the wire-level `online` object documented below — this is pybambu's own client-connectivity flag, not a parsed field from that object. | `True` while connected |
| `new_version_state` | `int` | `report.print.upgrade_state.new_version_state` | Firmware-update-available indicator: observed values `1` = upgrade available, `2` = no upgrade available. | `0` (P1P fixture — no `upgrade_state.new_version_state` sent) |
| `mqtt_mode` | `str` | not from MQTT — derived from `client._local_mqtt` at construction | `"local"` if talking to the printer directly, else `"bambu_cloud"`. | `"local"` |
| `nozzle_diameters` | `dict[int, float\|None]` keyed `{0, 1, 15}` | New: `report.print.device.nozzle.info[]` (`{id, diameter, type}` entries, id `0`/`1`). Old: `report.print.nozzle_diameter` (single flat float, always written to key `0`). | Per-nozzle diameter in mm. Index `0` = right nozzle, `1` = left nozzle (dual-nozzle printers), `15` reserved/unused by current parsing. | `{0: 0.4, 1: None, 15: None}` (P1P, old-style flat key) |
| `nozzle_types` | `dict[int, str\|None]` keyed `{0, 1, 15}` | Same source as `nozzle_diameters`; new-style raw `type` codes (e.g. `"HS01"`) are decoded via `Info._nozzle_type_name()` into names like `hardened_steel` / `high_flow_hardened_steel` / `tpu_high_flow`. Old-style flat `report.print.nozzle_type` is used as-is (already a name string). | `{0: "hardened_steel", 1: None, 15: None}` (P1P) |
| `usage_hours` | `float` | not from MQTT — copied from `client._usage_hours` (HA config) at construction | Cumulative printer usage hours as tracked by the HA integration config, not printer-reported. | n/a |
| `extruder_filament_state` | `bool` | `report.print.hw_switch_state` | Whether the extruder's filament presence switch is triggered. | `True` (`hw_switch_state: 1` in both P1P and H2D fixtures) |
| `door_open` | `bool` | X1 family: `report.print.home_flag` bit `DOOR_OPEN` (`0x00800000`). Non-X1: `report.print.stat` (hex string) bit `DOOR_OPEN` (`0x00800000`, via `Stat_Flag_Values`). | Chamber door open/closed sensor, where present. | H2D fixture `push_old_door_closed`: `home_flag=-1066934785` → `False`; `push_old_door_opened`: `home_flag=-1058546177` → `True`. Newer-style: `push_door_closed`: `stat="46258008"` → `False`; `push_door_opened`: `stat="46A58008"` → `True`. |
| `airduct_mode` | `int` | `report.print.device.airduct.modeCur` | Currently active air-duct mode id (Filtration/Heating+Cooling, on printers that support it). | `1` (H2D fixture) |
| `_ip_address` | `str` | `report.print.net.info[]` (first non-zero `ip` integer, decoded via `get_ip_address_from_int()`) | Printer's local IP address; only updated if the integration is not configured with a forced/static IP (`_force_ip`). Private; exposed via the `ip_address` property. | decoded from `1359612426` (P1P) / `2064885952` (H2D) |
| `_force_ip` | `bool` | not from MQTT — HA config (`force_ip`) | If `True`, skip updating `_ip_address` from MQTT `net` data. Private. | n/a |
| `airduct_modes_available` *(not in dataclass annotation block, but set in `__init__`/`print_update`)* | `list[str]` | `report.print.device.airduct.modeList[]`, filtered/mapped through the `AIRDUCT_MODES` lookup table | Human-readable names of the air-duct modes this printer supports. | derived from H2D's `modeList` (3 modes: ids 0/1/2) |

### `Info` derived properties (not raw fields, listed for completeness)

`is_hybrid_mode_blocking`, `active_nozzle_diameter`/`active_nozzle_type` (indexed by `Device.extruder.active_nozzle_index`), `left_nozzle_diameter`/`left_nozzle_type` (index 1), `right_nozzle_diameter`/`right_nozzle_type` (index 0), `is_local_mqtt`, `has_bambu_cloud_connection`, `ip_address`. Command methods: `set_prompt_sound`, `set_airduct_mode`, `buzzer_silence`, `buzzer_fire_alarm`, `buzzer_attention_beep`.

### Nozzle type code decoding (`Info._nozzle_type_name`)

The raw `type` code from `device.nozzle.info[].type` (e.g. `"HS01"`) is decoded as: 2nd character `U` → `tpu_high_flow`; 2nd character `H` or `E` → `high_flow_` prefix, else no prefix; last two digits map `00`→`stainless_steel`, `01`→`hardened_steel`, `05`→`tungsten_carbide` (else `unknown`). Example: `"HS01"` → `hardened_steel`; H2D's `push_alt_nozzle_info` fixture shows `"HS00"` (stainless_steel) and `"HX05"` (`X` prefix → not `H`/`E`/`U`, so no flow prefix → `tungsten_carbide`).

## `Upgrade`

Firmware OTA/upgrade progress. Populated entirely from `report.print.upgrade_state`. The upgrade-state payload shape differs across firmware families — pybambu handles both a "P1-style" shape (`new_ver_list`, a structured array of `{name, cur_ver, new_ver}` per module) and an "X1-style" shape (flat `*_new_version_number` string fields, no `new_ver_list`). In the fixtures examined, the P1P sample uses the P1-style shape while the H2D sample actually uses the X1-style shape (`ahb_new_version_number`, `ota_new_version_number`, `idx`/`idx1`/`idx2`, `sn`) — so this shape is a firmware/protocol-version characteristic rather than strictly tied to physical printer family.

| Field | Python type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `printer_name` | `str \| None` | not from MQTT — derived from `info.device_type` via a hardcoded mapping (`release_url()`) | Short model slug used to build the firmware-download URL (e.g. `"p1"`, `"a1-mini"`, `"x1"`). | `None` until `release_url()` is called |
| `upgrade_progress` | `int` | `report.print.upgrade_state.progress` (string, cast to `int`; empty/invalid string → `0`) | OTA progress percentage (0-100). | `0` (P1P fixture: `progress: ""`, a `ValueError` on `int("")` is caught and treated as `0`) |
| `new_version_state` | `int` | `report.print.upgrade_state.new_version_state` | `1` = new firmware available, `2` = no update available (also mirrored onto `Info.new_version_state`). | `0` (P1P fixture) / `2` (H2D fixture) |
| `new_ver_list` | `list[dict]` | `report.print.upgrade_state.new_ver_list` | P1-style structured list of `{name, cur_ver, new_ver, cur_release_type, new_release_type}` per upgradable module (`ota`, `ams/0`, etc). Empty on X1-style payloads. | `[]` in both sampled fixtures |
| `cur_version` | `str \| None` | Defaults to `info.sw_ver`; if `new_version_state == 1` and an `ota` entry exists in `new_ver_list`, overwritten with that entry's `cur_ver` | Current firmware version as understood by the upgrade flow. | mirrors `info.sw_ver` |
| `new_version` | `str \| None` | Defaults to `info.sw_ver`; if `new_version_state == 1`: overwritten from the `ota` entry's `new_ver` (P1-style) or from `upgrade_state.ota_new_version_number` (X1-style, if `new_ver_list` is empty) | Available/target firmware version. | mirrors `info.sw_ver` when no upgrade pending |

Two special-case zeroing rules: if progress reads `100` but the status `message` is exactly `"0%, 0B/s"` (P1-style) or `"RK1126 start write flash success"` (X1-style), `upgrade_progress` is reset to `0` — these are observed as printer-reported artifacts of a just-completed/reset upgrade cycle rather than an in-progress one.

Methods: `release_url()` builds `https://bambulab.com/en/support/firmware-download/<printer_name>`; `install()` publishes an upgrade-trigger MQTT command built from that URL.

The raw `upgrade_state` object also carries several fields pybambu's `Upgrade` dataclass does not
parse into a field of its own but which appear in the wire payload (per OpenBambuAPI's
enumeration): `sequence_id` (integer — the upgrade subsystem's own internal correlation counter,
distinct from the string `sequence_id` used at the envelope/top level), `status` (string, e.g.
`"IDLE"`), `message`, `module` (literal string `"null"` used as the "nothing in progress" sentinel
rather than a JSON `null`), `dis_state` (display/notification banner state code), `err_code`,
`force_upgrade` (mandatory-upgrade flag, distinct from — but analogous to — the top-level
`print.force_upgrade` field), `consistency_request`, and the individual
`ota_new_version_number`/`ams_new_version_number`/`ahb_new_version_number` string fields (the
X1-style shape pybambu's `new_version`/`cur_version` properties already read from, as described
above).

## `HomeFlag`

Bit-flag decode of the single integer `report.print.home_flag` value. The raw value is a signed 32-bit integer in the JSON (e.g. `-1066934785`); Python's arbitrary-precision integers make bitwise `&` against the (positive) flag masks below behave identically to an unsigned 32-bit AND, so no explicit unsigning is performed in the code.

| Field | Python type | JSON key | Meaning |
|---|---|---|---|
| `_value` | `int` | `report.print.home_flag` (cast via `int()`) | Raw bitmask. Private; all consumers go through the properties below. |
| `_sw_ver` | `str` | `report.info.module[]` (via `info_update`) | Cached firmware version, currently unused by any property (present for potential future version-gated flag interpretation). |
| `_device_type` | `str` | `report.info.module[]` (via `info_update`) | Cached device type, currently unused by any property for the same reason. |
| `_fired_missing_sdcard_event` | `bool` | not from MQTT — internal edge-trigger latch | Ensures the `event_printer_missing_sdcard` callback fires only once per transition into the "missing" SD card state. |

### Bit flags (from `Home_Flag_Values` IntEnum, `pybambu/const.py` around line 257)

| Bit (hex) | Enum name | Exposed via `HomeFlag` property | Meaning |
|---|---|---|---|
| `0x00000001` | `X_AXIS` | `x_axis_homed` | X axis has completed homing. |
| `0x00000002` | `Y_AXIS` | `y_axis_homed` | Y axis has completed homing. |
| `0x00000004` | `Z_AXIS` | `z_axis_homed` | Z axis has completed homing. |
| `0x00000008` | `VOLTAGE220` | `is_220V` | Printer is configured/detected for 220V mains (vs 110V). |
| `0x00000010` | `XCAM_AUTO_RECOVERY_STEP_LOSS` | `xcam_autorecovery_steploss` | XCam "auto-recover from step loss" feature is enabled. |
| `0x00000020` | `CAMERA_RECORDING` | `camera_recording` | Internal/chamber camera is currently recording. |
| *(gap: `0x00000040` unnamed)* | — | — | No enum member defined; not interpreted. |
| `0x00000080` | `AMS_CALIBRATE_REMAINING` | `ams_calibrate_remaining` | AMS filament-remaining calibration is in a pending/active state. |
| `0x00000100` | `SD_CARD_PRESENT` | (via `sdcard_status`) | SD card detected. |
| `0x00000200` | `SD_CARD_ABNORMAL` | (via `sdcard_status`) | SD card detected but reporting an abnormal/error state. |
| `0x00000400` | `AMS_AUTO_SWITCH` | `ams_auto_switch_filament` | AMS automatic filament-switch-on-runout feature is enabled. |
| *(gap: `0x00000800`–`0x00010000` unnamed)* | — | — | No enum members defined; not interpreted. |
| `0x00020000` | `XCAM_ALLOW_PROMPT_SOUND` | `xcam_prompt_sound` | XCam is allowed to emit prompt/alert sounds. |
| `0x00040000` | `WIRED_NETWORK` | `wired_network_connection` | Printer is connected via wired Ethernet rather than WiFi. |
| `0x00080000` | `FILAMENT_TANGLE_DETECT_SUPPORTED` | *(none — not read by any `HomeFlag` property)* | Printer hardware supports filament-tangle detection. |
| `0x00100000` | `FILAMENT_TANGLE_DETECTED` | *(none — not read by any `HomeFlag` property)* | A filament tangle is currently detected. |
| `0x00200000` | `SUPPORTS_MOTOR_CALIBRATION` | `supports_motor_noise_calibration` | Printer supports motor noise calibration. |
| *(gap: `0x00400000` unnamed)* | — | — | No enum member defined; not interpreted. |
| `0x00800000` | `DOOR_OPEN` | *(consumed directly by `Info.door_open`, X1 family only — not exposed as a `HomeFlag` property itself)* | Chamber door is open. |
| *(gap: `0x01000000`, `0x02000000` unnamed)* | — | — | No enum members defined; not interpreted. |
| `0x04000000` | `INSTALLED_PLUS` | `p1s_upgrade_installed` | The P1→P1S ("Plus") hardware upgrade kit is installed. |
| `0x08000000` | `SUPPORTED_PLUS` | `p1s_upgrade_supported` | The printer supports the P1→P1S upgrade kit (regardless of whether it's installed). |
| *(gap: `0x10000000`–`0x80000000` unnamed)* | — | — | No enum members defined; not interpreted. |

Derived properties not tied to a single bit: `sdcard_status` (`"abnormal"` if `SD_CARD_ABNORMAL` set, else `"normal"` if `SD_CARD_PRESENT` set, else `"missing"`); `homed` (`True` only if all of `x_axis_homed`, `y_axis_homed`, `z_axis_homed` are `True`).

Example decodes (from `H2D.json` fixtures): `home_flag = -1066934785` (`push_old_door_closed`) decodes to all axes homed, 220V, SD card present/normal, wired network, door closed, P1S-upgrade bits unset. `home_flag = -1058546177` (`push_old_door_opened`) is identical except `DOOR_OPEN` is set. `home_flag = 224478464` (from `P1P.json`'s `push_all`) decodes to no axes homed, not 220V, SD card present, wired network unset, door closed, and both `INSTALLED_PLUS`/`SUPPORTED_PLUS` set (this is a P1-family fixture, consistent with a P1S-class board).

## `ExtruderTool`

Represents which physical tool head is mounted on tool-changer-capable printers (H2-series/X2-series with the Vortek/tool-changer accessory). Populated entirely from `report.print.device.ext_tool`.

| Field | Python type | JSON key | Meaning |
|---|---|---|---|
| `state` | `str \| None` | Derived from `report.print.device.ext_tool.mount` and `report.print.device.ext_tool.type` | The mounted tool, decoded as: `mount == 0` → `"none"`; `mount == 1` and `type == "LB00"` → `"laser10"`; `mount == 1` and `type == "LB01"` → `"laser40"`; `mount == 1` and `type == "CP00"` → `"cutter"`; `mount == 1` with any other non-empty `type` → `None` (unrecognized tool type). |

Example (H2D fixture, default `push_all` state): `device.ext_tool = {"calib": 2, "low_prec": true, "mount": 0, "th_temp": 0, "type": ""}` → `state = "none"`.

## `Extruder`

Tracks which nozzle is the "active" one on dual-nozzle printers, so other sub-models (`Info`, `Temperature`) know which entry of their per-nozzle dicts to expose as the primary value. Populated entirely from `report.print.device.extruder.state`.

| Field | Python type | JSON key | Meaning |
|---|---|---|---|
| `_active_nozzle_index` | `int` | `report.print.device.extruder.state` (bits 4-7: `(state >> 4) & 0xF`) | Index of the currently active nozzle: `0` = right, `1` = left (per the dual-nozzle convention used elsewhere in `Info`/`Temperature`). Exposed via the `active_nozzle_index` property. The low 4 bits of `state` (not parsed by this class) are documented elsewhere in the source as an extruder count. |

Example: H2D `push_left_extruder` fixture sets `device.extruder.state = 274` (binary `100010010`); `(274 >> 4) & 0xF = 1`, so `active_nozzle_index = 1` (left nozzle active) — consistent with the fixture's name. The default `push_all` fixture has `device.extruder.state = 2`, giving `active_nozzle_index = 0` (right nozzle, the default/single-nozzle case).

## `online` — subsystem connectivity (report-level object)

Unlike everything else on this page, `online` is not modeled by any pybambu dataclass at all — it
is a top-level sibling of `print` in the report envelope, documented here (rather than skipped)
because it's system/device-level connectivity state exactly like `Info.online`/`Info.door_open`
above, just for different subsystems. It reports the connectivity state of auxiliary printer
components:

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `ahb` | boolean | `false` | Whether the AHB (an auxiliary hardware board — e.g. an extended/second-nozzle control board on multi-tool printers) is currently online. |
| `rfid` | boolean | `false` | Whether the RFID reader subsystem is currently online/responsive. |
| `version` | integer | `9` | Schema/protocol version number for this `online` object's shape. |

Note the top-level scalar fields `ams_rfid_status` (integer status code for the AMS's RFID
subsystem as a whole) and `ams_status` (overall AMS system status code) are related-but-distinct
AMS-specific status codes documented in [ams.md](./ams.md), not part of this `online` object.

## Source

- `docs/ha-bambulab/local-mqtt/state-schema/device-and-system.md` — base structure and field tables for `Device`, `Info`, `Upgrade`, `HomeFlag`, `ExtruderTool`, `Extruder`.
- `docs/OpenBambuAPI/local-mqtt/state-schema/push-status.md` — the `online` object, and the additional raw `upgrade_state` fields (`sequence_id`, `status`, `message`, `module`, `dis_state`, `err_code`, `force_upgrade`, `consistency_request`) not individually surfaced by pybambu's `Upgrade` dataclass.
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - lines 75-321 — class `Device` (all fields listed in `__init__`, plus `print_update`, `info_update`, `observe_system_command`, `has_full_printer_data`, `is_core_xy`, `supports_feature`, `supports_sw_version`).
  - lines 723-879 — class `Upgrade`.
  - lines 2079-2432 — class `Info`.
  - lines 3459-3554 — class `HomeFlag`.
  - lines 3661-3690 — class `ExtruderTool`.
  - lines 3691-3709 (end of file) — class `Extruder`.
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`
  - lines 257-281 — `Home_Flag_Values` IntEnum (bit definitions cross-referenced above).
  - lines 287-290 — `Stat_Flag_Values` IntEnum (`DOOR_OPEN` bit used by `Info.door_open` for non-X1 printers via the `stat` hex field).
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/bambu_client.py`
  - lines 585-634 — `on_message` (top-level JSON dispatch to `Device.print_update`/`info_update`/`observe_system_command`).
- `references/OpenBambuAPI/mqtt.md` lines 137-394 (`push.status` report payload, `online` and `upgrade_state` sections).
- Test fixtures used for example values: `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/P1P.json` (`push_all`, `get_version` keys) and `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/H2D.json` (`push_all`, `push_old_door_closed`, `push_old_door_opened`, `push_door_closed`, `push_door_opened`, `push_left_extruder`, `push_alt_nozzle_info`, `get_version` keys). Bit-flag decode examples were computed directly from the `home_flag`/`stat` integer values found in those fixtures against the masks in `const.py`.

See also [`overview.md`](./overview.md) for the full `Device` composition map, [`print-job.md`](./print-job.md) for `PrintJob`/`Speed`/`StageAction` plus the `upload` object, [`temperature-fans-lights.md`](./temperature-fans-lights.md), [`ams.md`](./ams.md), [`camera-images.md`](./camera-images.md), and [`hms-and-errors.md`](./hms-and-errors.md).
