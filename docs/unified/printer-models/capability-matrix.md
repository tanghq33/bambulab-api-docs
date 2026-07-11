# Printer Model / Feature Capability Matrix

Bambu Lab's printer lineup spans 14 distinct models across the A1, P1, P2,
H2, X1, and X2 families, each supporting a different subset of hardware
features (fans, chamber sensors, AMS behaviors, cameras, lights, etc.), often
gated further by firmware version. This page is the unified reference for
that model list and its full capability matrix, merged from two independent
reverse-engineering efforts:

- **`pybambu`** (behind the `ha-bambulab` Home Assistant integration) targets
  the full 14-model lineup and derives capabilities from a per-model,
  per-firmware-version decision method (`Device.supports_feature()`) — this
  is the base/primary source for the matrix below, since it is both the
  broadest in model coverage and the most mechanically precise (every cell
  traces to a specific code branch).
- **`bambulabs_api`** (the `bambulabs_api` PyPI client) targets a narrower
  6-model subset (P1S/P1P/A1/A1_MINI/X1C/X1E) but independently models two
  things `pybambu` does not: a nozzle **material/hardness** type (`NozzleType`)
  and a fixed set of valid **nozzle diameters**, plus its own (narrower,
  differently-scoped) firmware gate for choosing which gcode temperature-set
  command variant to use. Those unique contributions are folded in below as
  additional columns/sections rather than a second parallel matrix.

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

14 models total, as of the pinned `ha-bambulab` submodule tag `v2.2.23-beta3`.

`bambulabs_api` (submodule pinned at tag `2.6.6`) independently defines its
own `PrinterType(str, Enum)` covering only 6 of these 14 — `P1S`, `P1P`,
`A1`, `A1_MINI`, `X1C`, `X1E` — with no member at all for the original `X1`,
or for `A2L`/`P2S`/`H2C`/`H2D`/`H2DPRO`/`H2S`/`X2D`. Because it subclasses
`str`, `bambulabs_api`'s `PrinterType` instances compare/serialize as their
string value directly (e.g. `PrinterType.P1S == "P1S"` is `True`), and it
defines an explicit `__str__` returning `self.value` (redundant with the
`str` base, but makes the intent explicit). Its narrower model list has no
further effect on the matrix below beyond what's noted in the
[firmware-gated temperature command selection](#firmware-gated-temperature-command-selection-bambulabs_api)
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

## Where the per-model mapping lives

There is **no static lookup dict/table** mapping `Printers` → set of
`Features` in `pybambu`. Instead, `Device.supports_feature(self, feature)` in
`pybambu/models.py` (lines 157–308) is a single method containing an
`if/elif` chain over every `Features` value, each branch testing
`self.info.device_type` (the live-detected printer model) against hand-built
model-group sets (`a1_printers`, `a2_printers`, `h2_printers`, `p1_printers`,
`p2_printers`, `x1_printer`, `x1e_printer`, `x2_printers`,
`dual_nozzle_printers`), and in several cases additionally gating on the
printer's reported firmware version via `self.supports_sw_version(version_string)`.
The matrix below is a direct transcription of that logic — every cell is
traceable to a specific branch in that method.

**Version-gated cells**: a printer version threshold shown in a cell (e.g.
`≥01.06.10.33`) means the feature is only reported as supported once
`Device.supports_sw_version()` returns true for that threshold against the
printer's current firmware — i.e. capability can change (typically upgrade
only) as the user updates firmware, it isn't fixed for the model's lifetime.
One special case: if a printer reports a firmware version of `99.0.0.0` or
higher (an alternate/newer versioning scheme seen on some units),
`supports_sw_version()` substitutes `01.08.02.00` as the effective version
for comparison purposes.

**Dynamic (`Dyn`) cells**: some "features" aren't determined by model at
all, but by live runtime state — `AMS` depends on whether an AMS unit is
actually reporting data at that moment (`len(self.ams.data) != 0`),
`PROMPT_SOUND` (for models where it's otherwise available) depends on
whether the printer's currently-reported "dev mode" flag
(`print_fun.mqtt_signature_required`) is active, and `HOTEND_RACK` depends
on whether the rack is currently reporting any hotend slots
(`len(self.hotend_rack.hotends) > 0`), on top of requiring model `H2C`.
These are marked `Dyn` rather than Y/N since the answer isn't fixed per
model.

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
  same `h2_printers` group as `H2C`/`H2D`/`H2DPRO` for most other checks
  (camera, chamber temp, airduct, chamber light 2, extruder tool, fire
  alarm, heatbed light, active chamber heater) — H2S is a single-nozzle
  model in the H2 family.
- **`FIRE_ALARM_BUZZER` / `HEATBED_LIGHT` exclude `X2D`** despite `X2D`
  sharing the dual-nozzle and most other H2-family capabilities — these two
  are `h2_printers`-only checks, and `X2D` is a separate group
  (`x2_printers`) even though it overlaps with `h2_printers` in many other
  feature checks.
- **`X1E` is treated distinctly from `X1`/`X1C`** throughout — it has its
  own (often more conservative / "unknown, assume unsupported") branch for
  `AMS_DRYING`, `AMS_HUMIDITY`, `AMS_READ_RFID_COMMAND`,
  `AMS_SWITCH_COMMAND`, and `MQTT_ENCRYPTION_FIRMWARE`, per inline comments
  noting the maintainers simply don't know X1E's behavior for those and
  default to `False`.
- **`AMS_DRYING_SETTINGS`** is the most narrowly-scoped feature in the whole
  matrix — only `P2S` (firmware-gated) and specifically `H2C` (not the rest
  of the H2 family, firmware-gated) support it; every other model is
  unconditionally `N`.
- **`CAMERA_RTSP` and `CAMERA_IMAGE` are perfect complements** across all 14
  models in this codebase (every model has exactly one or the other, never
  both, never neither) — reflecting the hardware split between printers
  with a dedicated RTSP-capable camera SoC (X1/X1E/H2/P2S/X2D) versus those
  that stream still frames over the existing MQTT/local connection
  (A1/A1mini/A2L/P1P/P1S).

## Nozzle type and diameter (`bambulabs_api`)

`pybambu` has no equivalent model of nozzle material/hardness or diameter,
so this section is carried in unmodified from `bambulabs_api` as a
supplementary axis alongside the model/feature matrix above — it varies
per physical nozzle installed on a printer, not per printer model.

### `NozzleType`

`class NozzleType(str, Enum)` — a string-valued enum for the nozzle
material/hardness type (with an explicit `__str__` returning `self.value`).

| Member | Value | Meaning |
|---|---|---|
| `STAINLESS_STEEL` | `"stainless_steel"` | Standard stainless-steel nozzle. |
| `HARDENED_STEEL` | `"hardened_steel"` | Hardened-steel nozzle, typically used for abrasive filaments (CF/GF-filled materials). |

### `NOZZLE_DIAMETER`

```python
NOZZLE_DIAMETER = {0.8, 0.6, 0.4, 0.2}
```

A module-level `set[float]` of the nozzle diameters (mm) the library
recognizes as valid. Not attached to any class — presumably used elsewhere
in the codebase (outside the files read for this page) to validate a
configured/reported nozzle diameter.

## Firmware-gated temperature command selection (`bambulabs_api`)

`pybambu`'s matrix above (`MQTT_ENCRYPTION_FIRMWARE`, `AMS_DRYING`, etc.)
gates a broad set of *capabilities* by firmware version. `bambulabs_api`
separately and much more narrowly gates a single behavior — which gcode
strategy to use for setting temperatures — via its own firmware-version
comparison, scoped to its 6-model `PrinterType` list. This is a
supplementary gating note, not part of the main matrix, since it governs
command construction rather than a reportable capability flag.

`PrinterFirmwareInfo` is a plain (non-frozen) dataclass pairing a
`PrinterType` with a `firmware_version: str` — the unit of "what am I
talking to" identity passed into `mqtt_client.set_temperature_support()`:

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
enough that the library considers "raw" temperature-set gcode
(`M104`/`M140` — set without waiting) supported/appropriate. `False` means
the firmware is new enough that the library instead falls back to the "set
and wait" gcode variants (`M109`/`M190`) when setting temperatures. This
return value directly gates which gcode variant the `set_bed_temperature` /
`set_nozzle_temperature` methods in `mqtt_client.py` choose when
constructing the command to send.

**Important quirk — this is a lexicographic string comparison, not a
semver-aware one.** `firmware_version` is compared to the literal string
`"01.06"` (or `"01.04"`) using Python's default `str` ordering operators
(`<`, `<=`), *not* parsed into integer version components. Because all
values in practice are zero-padded, same-width dotted strings (e.g.
`"01.05.02.00"`, `"01.06.00.00"`), lexicographic comparison happens to agree
with numeric/semver comparison for the version strings actually in use
(`bambulabs_api`'s `P1FirmwareVersion` tracks 9 such constants, from
`01.04.00.00` up to `01.07.00.00`), and presumably what real printers
report. However this is fragile: it silently relies on every compared
version string being the same zero-padded width and dot-count as
`"01.06"` / `"01.04"` — a firmware string with a different format (extra
segment, non-padded numbers, or a totally different scheme in a future
firmware release) could sort incorrectly under plain string comparison even
though it would compare correctly under true semantic-version comparison.
There is no use of `packaging.version`, `semver`, or any other
version-parsing library here — it's a bare string comparison against a
hardcoded literal.

Note the scope mismatch with the main matrix above: this gate applies to
only 6 of the 14 models (no A2L/P2S/H2-family/X2D/X1 coverage), and is a
single boolean command-selection switch rather than a general capability
flag — it does not attempt to model `pybambu`'s richer per-feature,
per-firmware-threshold gating (e.g. `AMS_DRYING ≥01.06.10.33`) for these
same models. Where both sources' firmware thresholds nominally overlap
(P1P/P1S/X1C temperature-related behavior), they are gating *different*
things (a gcode command variant vs. a reportable feature) and should not be
conflated.

For the full gcode command reference (including exactly how
`set_bed_temperature`/`set_nozzle_temperature` build and dispatch the
`M104`/`M140` vs. `M109`/`M190` commands based on this flag), see
[`../local-mqtt/commands-ams-system-camera.md`](../local-mqtt/commands-ams-system-camera.md)
(temperature/fan/light convenience-wrapper commands, including this firmware gate).

## Source

- `docs/ha-bambulab/printer-models/capability-matrix.md` — merged in as the
  base for the model list, `Features` enum, URL-scheme split, and full
  per-model/per-firmware capability matrix.
- `docs/bambulabs_api/printer-models.md` — merged in for `NozzleType`,
  `NOZZLE_DIAMETER`, and the `set_temperature_support` firmware gate.
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`
  - `Printers` StrEnum: lines 12–26
  - `LEGACY_SDCARD_PRINTERS`: lines 28–38
  - `Features` IntEnum: lines 40–68
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - `Device.supports_feature()` (full per-model/per-firmware-version
    capability logic): lines 157–308
  - `Device.supports_sw_version()` (firmware-version comparison, including
    the `99.0.0.0` special case): lines 310–314
- `references/bambulabs_api/bambulabs_api/printer_info.py` (full file, 75
  lines) — `NOZZLE_DIAMETER` (lines 9–14), `PrinterType` (lines 17–38),
  `PrinterFirmwareInfo` (lines 41–44), `P1FirmwareVersion` (lines 47–59),
  `NozzleType` (lines 62–75).
- `references/bambulabs_api/bambulabs_api/mqtt_client.py`, lines 1–32 —
  module imports (lines 1–22) and `set_temperature_support` (lines 25–31).
