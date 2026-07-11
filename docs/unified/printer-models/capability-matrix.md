# Printer Model / Feature Capability Matrix

Bambu Lab's printer lineup spans 14 distinct models across the A1, P1, P2,
H2, X1, and X2 families, each supporting a different subset of hardware
features (fans, chamber sensors, AMS behaviors, cameras, lights, etc.), often
gated further by firmware version. This page is the reference for that model
list and its full capability matrix, along with two supplementary axes that
vary independently of it: nozzle material/hardness and diameter, and a
firmware-gated switch controlling which temperature-set G-code variant is
used.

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

14 models total.

For firmware/temperature-command gating (see below), printer models are also
exposed through a narrower `PrinterType(str, Enum)` covering 6 of these 14 —
`P1S`, `P1P`, `A1`, `A1_MINI`, `X1C`, `X1E` — with no member for the original
`X1`, or for `A2L`/`P2S`/`H2C`/`H2D`/`H2DPRO`/`H2S`/`X2D`. `PrinterType`
values compare and serialize as their plain string value (e.g.
`PrinterType.P1S == "P1S"`). This narrower list has no effect on the
capability matrix below beyond what's noted in the
[firmware-gated temperature command selection](#firmware-gated-temperature-command-selection)
section.

## Local file-transfer URL scheme (`LEGACY_SDCARD_PRINTERS`)

Printers are split into two groups for how print jobs are pushed to local
storage:

| Group | Models | URL scheme |
|---|---|---|
| Legacy (`LEGACY_SDCARD_PRINTERS`) | `X1`, `X1C`, `X1E`, `P1P`, `P1S`, `A1`, `A1MINI` | `file:///sdcard/...` |
| Everything else | `A2L`, `P2S`, `H2C`, `H2D`, `H2DPRO`, `H2S`, `X2D` | `ftp:///...` |

Every model in `Printers` except the seven listed in `LEGACY_SDCARD_PRINTERS`
defaults to the newer `ftp:///` scheme — i.e. all models introduced after the
original X1/P1/A1 generation (A2L, P2S, and the whole H2/X2D family) use
FTP-style paths.

## `Features` flag set

`Features` is an `IntEnum` (values 1–28) used as an opaque capability token
passed to `Device.supports_feature(feature)`. It is **not** a bitmask despite
the name resembling one elsewhere in Bambu's protocol (e.g.
`Home_Flag_Values`) — each `Features` member is checked individually via
equality, not OR'd/tested with bitwise `&`.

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

## How capability support is determined

Capability support for a given feature is determined per printer model, and
in several cases additionally gated on the printer's reported firmware
version. Feature checks group models into families (A1, A2, H2, P1, P2, X1,
X1E, X2, and a separate dual-nozzle grouping) and evaluate a per-feature rule
against the live-detected model and, where applicable, its firmware version.
The matrix below reflects that logic directly.

**Version-gated cells**: a printer version threshold shown in a cell (e.g.
`≥01.06.10.33`) means the feature is only reported as supported once the
printer's firmware version is greater than or equal to that threshold — i.e.
capability can change (typically upgrade only) as the user updates firmware,
it isn't fixed for the model's lifetime. One special case: if a printer
reports a firmware version of `99.0.0.0` or higher (an alternate/newer
versioning scheme seen on some units), `01.08.02.00` is substituted as the
effective version for comparison purposes.

**Dynamic (`Dyn`) cells**: some "features" aren't determined by model at
all, but by live runtime state — `AMS` depends on whether an AMS unit is
actually reporting data at that moment, `PROMPT_SOUND` (for models where
it's otherwise available) depends on whether the printer's currently-reported
"dev mode" flag is active, and `HOTEND_RACK` depends on whether the rack is
currently reporting any hotend slots, on top of requiring model `H2C`. These
are marked `Dyn` rather than Y/N since the answer isn't fixed per model.

## Full matrix

`Y` = supported, `N` = not supported, `Dyn` = supported subject to runtime
state (see notes above), a version string = supported once firmware ≥ that
version.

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

- **`DUAL_NOZZLES` excludes `H2S`** even though `H2S` is otherwise in the
  same family as `H2C`/`H2D`/`H2DPRO` for most other checks (camera, chamber
  temp, airduct, chamber light 2, extruder tool, fire alarm, heatbed light,
  active chamber heater) — H2S is a single-nozzle model in the H2 family.
- **`FIRE_ALARM_BUZZER` / `HEATBED_LIGHT` exclude `X2D`** despite `X2D`
  sharing the dual-nozzle and most other H2-family capabilities — these two
  checks apply only to the H2 family proper, and `X2D` is treated as a
  separate group even though it overlaps with the H2 family in many other
  feature checks.
- **`X1E` is treated distinctly from `X1`/`X1C`** throughout — it has its
  own (often more conservative / "unknown, assume unsupported") handling for
  `AMS_DRYING`, `AMS_HUMIDITY`, `AMS_READ_RFID_COMMAND`,
  `AMS_SWITCH_COMMAND`, and `MQTT_ENCRYPTION_FIRMWARE`, defaulting to
  unsupported for those where behavior isn't established.
- **`AMS_DRYING_SETTINGS`** is the most narrowly-scoped feature in the whole
  matrix — only `P2S` (firmware-gated) and specifically `H2C` (not the rest
  of the H2 family, firmware-gated) support it; every other model is
  unconditionally `N`.
- **`CAMERA_RTSP` and `CAMERA_IMAGE` are perfect complements** across all 14
  models (every model has exactly one or the other, never both, never
  neither) — reflecting the hardware split between printers with a
  dedicated RTSP-capable camera SoC (X1/X1E/H2/P2S/X2D) versus those that
  stream still frames over the existing MQTT/local connection
  (A1/A1mini/A2L/P1P/P1S).

## Nozzle type and diameter

Nozzles are also characterized by material/hardness type and diameter — this
varies per physical nozzle installed on a printer, not per printer model,
and is a supplementary axis alongside the model/feature matrix above.

### `NozzleType`

`class NozzleType(str, Enum)` — a string-valued enum for the nozzle
material/hardness type.

| Member | Value | Meaning |
|---|---|---|
| `STAINLESS_STEEL` | `"stainless_steel"` | Standard stainless-steel nozzle. |
| `HARDENED_STEEL` | `"hardened_steel"` | Hardened-steel nozzle, typically used for abrasive filaments (CF/GF-filled materials). |

### `NOZZLE_DIAMETER`

```python
NOZZLE_DIAMETER = {0.8, 0.6, 0.4, 0.2}
```

The set of nozzle diameters (mm) recognized as valid, used to validate a
configured/reported nozzle diameter.

## Firmware-gated temperature command selection

Separately from the capability matrix above (which gates broad
*capabilities* like `MQTT_ENCRYPTION_FIRMWARE` or `AMS_DRYING` by firmware
version), a narrower firmware-version check governs a single behavior: which
G-code strategy is used for setting temperatures, scoped to the 6-model
`PrinterType` list. This governs command construction rather than a
reportable capability flag.

`PrinterFirmwareInfo` is a plain (non-frozen) dataclass pairing a
`PrinterType` with a `firmware_version: str` — the identity used to decide
which command variant to send:

```python
def set_temperature_support(printer_info: PrinterFirmwareInfo):
    printer_type = printer_info.printer_type
    if printer_type in (PrinterType.P1P, PrinterType.P1S,
                        PrinterType.X1E, PrinterType.X1C, ):
        return printer_info.firmware_version < "01.06"
    elif printer_type in (PrinterType.A1, PrinterType.A1_MINI):
        return printer_info.firmware_version <= "01.04"
```

Behavior:

- For `P1P`, `P1S`, `X1E`, `X1C`: returns `True` if
  `firmware_version < "01.06"`.
- For `A1`, `A1_MINI`: returns `True` if `firmware_version <= "01.04"`.
- For any other `printer_type` (i.e. none of the six `PrinterType` members
  matched — which, given `PrinterType` is a closed enum, would only happen
  if an unrecognized/uninitialized value slipped through): the function
  falls through both branches and implicitly returns `None`.

**Meaning of the return value**: `True` means the printer's firmware is old
enough that "raw" temperature-set gcode (`M104`/`M140` — set without
waiting) is considered supported/appropriate. `False` means the firmware is
new enough that the "set and wait" gcode variants (`M109`/`M190`) are used
instead when setting temperatures. This return value directly gates which
gcode variant is chosen when constructing the temperature-set command.

**Important quirk — this is a lexicographic string comparison, not a
semver-aware one.** `firmware_version` is compared to the literal string
`"01.06"` (or `"01.04"`) using default string ordering (`<`, `<=`), *not*
parsed into integer version components. Because all values in practice are
zero-padded, same-width dotted strings (e.g. `"01.05.02.00"`,
`"01.06.00.00"`), lexicographic comparison happens to agree with
numeric/semver comparison for the version strings actually in use (9 such
constants are tracked, from `01.04.00.00` up to `01.07.00.00`), and
presumably what real printers report. However this is fragile: it silently
relies on every compared version string being the same zero-padded width and
dot-count as `"01.06"` / `"01.04"` — a firmware string with a different
format (extra segment, non-padded numbers, or a totally different scheme in
a future firmware release) could sort incorrectly under plain string
comparison even though it would compare correctly under true
semantic-version comparison. There is no use of `packaging.version`,
`semver`, or any other version-parsing library here — it's a bare string
comparison against a hardcoded literal.

This gate applies to only 6 of the 14 models (no A2L/P2S/H2-family/X2D/X1
coverage), and is a single boolean command-selection switch rather than a
general capability flag — distinct from the richer per-feature,
per-firmware-threshold gating (e.g. `AMS_DRYING ≥01.06.10.33`) in the
capability matrix above. Where the two firmware-threshold checks nominally
overlap (P1P/P1S/X1C temperature-related behavior), they gate *different*
things — a G-code command variant versus a reportable capability flag — and
should not be conflated.

For the full gcode command reference (including exactly how
`set_bed_temperature`/`set_nozzle_temperature` build and dispatch the
`M104`/`M140` vs. `M109`/`M190` commands based on this flag), see
[`../local-mqtt/commands-ams-system-camera.md`](../local-mqtt/commands-ams-system-camera.md)
(temperature/fan/light convenience-wrapper commands, including this firmware gate).
