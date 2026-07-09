# Printer Model / Feature Capability Matrix

`pybambu` targets a fixed set of Bambu Lab printer models and gates a large number of behaviors — which fields it expects on MQTT, which commands it's willing to send, which Home Assistant entities it creates — behind a per-model capability check. This page documents the full model list, the URL-scheme split for local file transfer, the complete `Features` flag set, and (unlike a simple enum dump) the **actual per-model capability matrix** derived directly from the library's `Device.supports_feature()` method — the real decision logic, not just parallel lists of enum names.

## Printer models (`Printers` StrEnum)

| Enum value | String | Notes |
|---|---|---|
| `A1` | `"A1"` | |
| `A1MINI` | `"A1MINI"` | |
| `A2L` | `"A2L"` | |
| `P1P` | `"P1P"` | |
| `P1S` | `"P1S"` | |
| `P2S` | `"P2S"` | |
| `H2C` | `"H2C"` | |
| `H2D` | `"H2D"` | |
| `H2DPRO` | `"H2DPRO"` | "H2D Pro" |
| `H2S` | `"H2S"` | |
| `X2D` | `"X2D"` | |
| `X1E` | `"X1E"` | Firmware versioning is tracked independently of X1/X1C (see notes below). |
| `X1C` | `"X1C"` | |
| `X1` | `"X1"` | |

14 models total, as of the pinned submodule tag `v2.2.23-beta3`.

## Local file-transfer URL scheme (`LEGACY_SDCARD_PRINTERS`)

Printers are split into two groups for how print jobs are pushed to local storage:

| Group | Models | URL scheme |
|---|---|---|
| Legacy (`LEGACY_SDCARD_PRINTERS`) | `X1`, `X1C`, `X1E`, `P1P`, `P1S`, `A1`, `A1MINI` | `file:///sdcard/...` |
| Everything else | `A2L`, `P2S`, `H2C`, `H2D`, `H2DPRO`, `H2S`, `X2D` | `ftp:///...` |

Every model in `Printers` except the seven listed in `LEGACY_SDCARD_PRINTERS` defaults to the newer `ftp:///` scheme — i.e. all models introduced after the original X1/P1/A1 generation (A2L, P2S, and the whole H2/X2D family) use FTP-style paths.

## `Features` flag set

`Features` is an `IntEnum` (values 1–28) used as an opaque capability token passed to `Device.supports_feature(feature)`. It is **not** a bitmask despite the name resembling one elsewhere in Bambu's protocol (e.g. `Home_Flag_Values`) — each `Features` member is checked individually via equality, not OR'd/tested with bitwise `&`.

| Value | Flag | Meaning |
|---|---|---|
| 1 | `AUX_FAN` | Printer has an auxiliary part-cooling fan. |
| 2 | `CHAMBER_FAN` | Printer has a chamber (exhaust) fan. |
| 3 | `CHAMBER_TEMPERATURE` | Printer reports a chamber temperature sensor reading. |
| 4 | `K_VALUE` | Printer/slicer exposes a per-filament flow "K value" setting. |
| 5 | `AMS` | An AMS or AMS Lite unit is currently attached (runtime-dependent, see notes). |
| 6 | `AMS_DRYING` | AMS unit supports active filament drying. |
| 7 | `AMS_FILAMENT_REMAINING` | AMS reports estimated filament remaining per spool. |
| 8 | `AMS_HUMIDITY` | AMS reports internal humidity sensor readings. |
| 9 | `AMS_READ_RFID_COMMAND` | Printer accepts an explicit "read AMS spool RFID" command. |
| 10 | `AMS_SWITCH_COMMAND` | Printer accepts an explicit "switch AMS filament/tray" command. |
| 11 | `AMS_TEMPERATURE` | AMS reports internal temperature sensor readings. |
| 12 | `CAMERA_RTSP` | Printer exposes a live camera feed as an RTSP(S) stream. |
| 13 | `CAMERA_IMAGE` | Printer exposes a live camera feed as periodic binary JPEG frames (no RTSP). |
| 14 | `DOOR_SENSOR` | Printer has a door/cover-open sensor. |
| 15 | `PROMPT_SOUND` | Printer supports toggling the audible chime/prompt sound (also depends on runtime "dev mode" state — see notes). |
| 16 | `CHAMBER_LIGHT_2` | Printer has a second, independently controllable chamber light. |
| 17 | `DUAL_NOZZLES` | Printer has two independently controllable nozzles/hotends. |
| 18 | `EXTRUDER_TOOL` | Printer exposes an "extruder tool" (toolhead accessory/status) entity. |
| 19 | `FIRE_ALARM_BUZZER` | Printer has a dedicated fire/smoke alarm buzzer. |
| 20 | `HEATBED_LIGHT` | Printer has a dedicated heatbed-area light, separate from the chamber light. |
| 21 | `HYBRID_MODE_BLOCKS_CONTROL` | Printer's "hybrid mode" (P1-family cooling behavior) blocks certain remote control actions while active. |
| 22 | `MQTT_ENCRYPTION_FIRMWARE` | Printer firmware requires/uses MQTT payload encryption. |
| 23 | `AIRDUCT_MODE` | Printer supports switchable airduct modes (cooling / heating / laser filtration). |
| 24 | `SUPPORTS_EARLY_FTP_DOWNLOAD` | Printer allows downloading a gcode/3MF file over FTP before the print job fully starts. |
| 25 | `SECONDARY_AUX_FAN` | Printer has a second, independent auxiliary fan. |
| 26 | `HOTEND_RACK` | Printer has a multi-hotend storage rack (runtime-dependent, see notes). |
| 27 | `ACTIVE_CHAMBER_HEATER` | Printer has an active (heated, not just passively enclosed) chamber heater. |
| 28 | `AMS_DRYING_SETTINGS` | Printer exposes configurable AMS drying parameters (temperature/duration), beyond a simple on/off. |

## Where the per-model mapping lives

There is **no static lookup dict/table** mapping `Printers` → set of `Features` in this codebase. Instead, `Device.supports_feature(self, feature)` in `pybambu/models.py` (lines 157–308) is a single method containing an `if/elif` chain over every `Features` value, each branch testing `self.info.device_type` (the live-detected printer model) against hand-built model-group sets (`a1_printers`, `a2_printers`, `h2_printers`, `p1_printers`, `p2_printers`, `x1_printer`, `x1e_printer`, `x2_printers`, `dual_nozzle_printers`), and in several cases additionally gating on the printer's reported firmware version via `self.supports_sw_version(version_string)`. The matrix below is a direct transcription of that logic — every cell is traceable to a specific branch in that method.

**Version-gated cells**: a printer version threshold shown in a cell (e.g. `≥01.06.10.33`) means the feature is only reported as supported once `Device.supports_sw_version()` returns true for that threshold against the printer's current firmware — i.e. capability can change (typically upgrade only) as the user updates firmware, it isn't fixed for the model's lifetime. One special case: if a printer reports a firmware version of `99.0.0.0` or higher (an alternate/newer versioning scheme seen on some units), `supports_sw_version()` substitutes `01.08.02.00` as the effective version for comparison purposes.

**Dynamic (`Dyn`) cells**: some "features" aren't determined by model at all, but by live runtime state — `AMS` depends on whether an AMS unit is actually reporting data at that moment (`len(self.ams.data) != 0`), `PROMPT_SOUND` (for models where it's otherwise available) depends on whether the printer's currently-reported "dev mode" flag (`print_fun.mqtt_signature_required`) is active, and `HOTEND_RACK` depends on whether the rack is currently reporting any hotend slots (`len(self.hotend_rack.hotends) > 0`), on top of requiring model `H2C`. These are marked `Dyn` rather than Y/N since the answer isn't fixed per model.

## Full matrix

`Y` = supported, `N` = not supported, `Dyn` = supported subject to runtime state (see notes above), a version string = supported once firmware ≥ that version.

| Feature | A1 | A1MINI | A2L | P1P | P1S | P2S | H2C | H2D | H2DPRO | H2S | X2D | X1E | X1C | X1 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| AUX_FAN | N | N | N | Y | Y | Y | Y | Y | Y | Y | Y | Y | Y | Y |
| CHAMBER_FAN | N | N | N | Y | Y | Y | Y | Y | Y | Y | Y | Y | Y | Y |
| CHAMBER_TEMPERATURE | N | N | N | N | N | Y | Y | Y | Y | Y | Y | Y | Y | Y |
| K_VALUE | Y | Y | Y | Y | Y | N | N | N | N | N | N | N | N | N |
| AMS | Dyn | Dyn | Dyn | Dyn | Dyn | Dyn | Dyn | Dyn | Dyn | Dyn | Dyn | Dyn | Dyn | Dyn |
| AMS_DRYING | ≥01.06.10.33 | ≥01.06.10.33 | Y | ≥01.07.50.18 | ≥01.07.50.18 | Y | Y | Y | Y | Y | Y | N | ≥01.08.50.18 | ≥01.08.50.18 |
| AMS_FILAMENT_REMAINING | ≥01.06.10.33 | ≥01.06.10.33 | Y | Y | Y | Y | Y | Y | Y | Y | Y | Y | Y | Y |
| AMS_HUMIDITY | ≥01.06.10.33 | ≥01.06.10.33 | Y | ≥01.07.50.18 | ≥01.07.50.18 | Y | Y | Y | Y | Y | Y | N | ≥01.08.50.18 | ≥01.08.50.18 |
| AMS_READ_RFID_COMMAND | ≥01.06.00.00 | ≥01.06.00.00 | Y | ≥01.08.01.00 | ≥01.08.01.00 | Y | Y | Y | Y | Y | Y | N | ≥01.09.00.00 | ≥01.09.00.00 |
| AMS_SWITCH_COMMAND | Y | Y | Y | ≥01.02.99.10 | ≥01.02.99.10 | Y | Y | Y | Y | Y | Y | N | ≥01.05.06.01 | ≥01.05.06.01 |
| AMS_TEMPERATURE | ≥01.06.10.33 | ≥01.06.10.33 | Y | ≥01.07.50.18 | ≥01.07.50.18 | Y | Y | Y | Y | Y | Y | Y | Y | Y |
| CAMERA_RTSP | N | N | N | N | N | Y | Y | Y | Y | Y | Y | Y | Y | Y |
| CAMERA_IMAGE | Y | Y | Y | Y | Y | N | N | N | N | N | N | N | N | N |
| DOOR_SENSOR | N | N | N | N | N | Y | Y | Y | Y | Y | Y | ≥01.01.02.00 | ≥01.07.00.00 | ≥01.07.00.00 |
| PROMPT_SOUND | Dyn | Dyn | Dyn | N | N | Dyn | Dyn | Dyn | Dyn | Dyn | Dyn | N | N | N |
| CHAMBER_LIGHT_2 | N | N | N | N | N | N | Y | Y | Y | Y | Y | N | N | N |
| DUAL_NOZZLES | N | N | N | N | N | N | Y | Y | Y | N | Y | N | N | N |
| EXTRUDER_TOOL | N | N | N | N | N | N | Y | Y | Y | Y | Y | N | N | N |
| FIRE_ALARM_BUZZER | N | N | N | N | N | N | Y | Y | Y | Y | N | N | N | N |
| HEATBED_LIGHT | N | N | N | N | N | N | Y | Y | Y | Y | N | N | N | N |
| HYBRID_MODE_BLOCKS_CONTROL | N | N | N | ≥01.07.00.00 | ≥01.07.00.00 | N | N | N | N | N | N | N | N | N |
| MQTT_ENCRYPTION_FIRMWARE | ≥01.05.00.00 | ≥01.05.00.00 | Y | ≥01.08.02.00 | ≥01.08.02.00 | Y | Y | ≥01.01.00.00 | ≥01.01.00.00 | Y | Y | N | ≥01.08.50.32 | ≥01.08.50.32 |
| AIRDUCT_MODE | N | N | N | N | N | Y | Y | Y | Y | Y | Y | N | N | N |
| SUPPORTS_EARLY_FTP_DOWNLOAD | Y | Y | Y | Y | Y | N | N | N | N | N | N | N | N | N |
| SECONDARY_AUX_FAN | N | N | N | N | N | Y | N | N | N | N | Y | N | N | N |
| HOTEND_RACK | N | N | N | N | N | N | Dyn | N | N | N | N | N | N | N |
| ACTIVE_CHAMBER_HEATER | N | N | N | N | N | N | Y | Y | Y | Y | Y | Y | N | N |
| AMS_DRYING_SETTINGS | N | N | N | N | N | ≥01.01.50.40 | ≥01.01.50.00 | N | N | N | N | N | N | N |

### Notable non-obvious asymmetries visible in the matrix

- **`DUAL_NOZZLES` excludes `H2S`** even though `H2S` is otherwise in the same `h2_printers` group as `H2C`/`H2D`/`H2DPRO` for most other checks (camera, chamber temp, airduct, chamber light 2, extruder tool, fire alarm, heatbed light, active chamber heater) — H2S is a single-nozzle model in the H2 family.
- **`FIRE_ALARM_BUZZER` / `HEATBED_LIGHT` exclude `X2D`** despite `X2D` sharing the dual-nozzle and most other H2-family capabilities — these two are `h2_printers`-only checks, and `X2D` is a separate group (`x2_printers`) even though it overlaps with `h2_printers` in many other feature checks.
- **`X1E` is treated distinctly from `X1`/`X1C`** throughout — it has its own (often more conservative / "unknown, assume unsupported") branch for `AMS_DRYING`, `AMS_HUMIDITY`, `AMS_READ_RFID_COMMAND`, `AMS_SWITCH_COMMAND`, and `MQTT_ENCRYPTION_FIRMWARE`, per inline comments noting the maintainers simply don't know X1E's behavior for those and default to `False`.
- **`AMS_DRYING_SETTINGS`** is the most narrowly-scoped feature in the whole matrix — only `P2S` (firmware-gated) and specifically `H2C` (not the rest of the H2 family, firmware-gated) support it; every other model is unconditionally `N`.
- **`CAMERA_RTSP` and `CAMERA_IMAGE` are perfect complements** across all 14 models in this codebase (every model has exactly one or the other, never both, never neither) — reflecting the hardware split between printers with a dedicated RTSP-capable camera SoC (X1/X1E/H2/P2S/X2D) versus those that stream still frames over the existing MQTT/local connection (A1/A1mini/A2L/P1P/P1S).

## Source

- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`
  - `Printers` StrEnum: lines 12–26
  - `LEGACY_SDCARD_PRINTERS`: lines 28–38
  - `Features` IntEnum: lines 40–68
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - `Device.supports_feature()` (full per-model/per-firmware-version capability logic): lines 157–308
  - `Device.supports_sw_version()` (firmware-version comparison, including the `99.0.0.0` special case): lines 310–314
