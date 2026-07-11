# Printer Models and Firmware Capability Info

This page documents the printer-model/firmware type information used by
the `bambulabs_api` Python client library (PyPI package `bambulabs_api`,
submodule pinned at tag `2.6.6`, commit `5bd1e84a`) to identify which
Bambu Lab printer model and firmware a client is talking to, and how that
identity gates command-selection behavior elsewhere in the library.

## `NOZZLE_DIAMETER`

```python
NOZZLE_DIAMETER = {0.8, 0.6, 0.4, 0.2}
```

A module-level `set[float]` of the nozzle diameters (mm) the library
recognizes as valid. Not attached to any class — presumably used
elsewhere in the codebase (outside the files read for this page) to
validate a configured/reported nozzle diameter.

## `PrinterType`

`class PrinterType(str, Enum)` — a string-valued enum identifying the
printer model. Because it subclasses `str`, instances compare/serialize
as their string value directly (e.g. `PrinterType.P1S == "P1S"` is
`True`), and it defines an explicit `__str__` returning `self.value`
(redundant with the `str` base, but makes the intent explicit).

| Member | Value | Model |
|---|---|---|
| `P1S` | `"P1S"` | Bambu Lab P1S |
| `P1P` | `"P1P"` | Bambu Lab P1P |
| `A1` | `"A1"` | Bambu Lab A1 |
| `A1_MINI` | `"A1_MINI"` | Bambu Lab A1 mini |
| `X1C` | `"X1C"` | Bambu Lab X1 Carbon |
| `X1E` | `"X1E"` | Bambu Lab X1E |

This is a closed set — these are the **only six models** this library
represents/supports. Any other printer model (e.g. the original X1,
H2D, etc.) has no corresponding enum member in this version of the
library.

## `PrinterFirmwareInfo`

```python
@dataclass
class PrinterFirmwareInfo:
    printer_type: PrinterType
    firmware_version: str
```

A plain (non-frozen) dataclass pairing a `PrinterType` with a
`firmware_version` string. This is the unit of "what am I talking to"
identity passed around the client — notably into
`mqtt_client.set_temperature_support()` (see below) to decide which
gcode temperature-setting strategy to use. `firmware_version` is a raw
string (not validated against `P1FirmwareVersion` or any semver type).

## `P1FirmwareVersion`

`class P1FirmwareVersion(str, Enum)` — a string-valued enum of known
firmware version strings the library tracks explicitly (also defines an
explicit `__str__` returning `self.value`). Despite the "P1" in the name,
values are plain `MAJOR.MINOR.PATCH.BUILD`-style version strings not
inherently scoped to the P1 printer family in how they're used (see
`set_temperature_support` below, which applies version-string comparisons
against these same string shapes across P1P/P1S/X1E/X1C and separately
A1/A1_MINI).

| Member | Value |
|---|---|
| `V_01_07_00_00` | `"01.07.00.00"` |
| `V_01_06_01_02` | `"01.06.01.02"` |
| `V_01_06_01_00` | `"01.06.01.00"` |
| `V_01_06_00_00` | `"01.06.00.00"` |
| `V_01_05_02_00` | `"01.05.02.00"` |
| `V_01_05_01_00` | `"01.05.01.00"` |
| `V_01_04_02_00` | `"01.04.02.00"` |
| `V_01_04_01_00` | `"01.04.01.00"` |
| `V_01_04_00_00` | `"01.04.00.00"` |

That's 9 tracked firmware version constants, listed in the source in
descending order (newest first): `01.07.00.00` down to `01.04.00.00`.

## `NozzleType`

`class NozzleType(str, Enum)` — a string-valued enum for the nozzle
material/hardness type (also with explicit `__str__` returning
`self.value`).

| Member | Value | Meaning |
|---|---|---|
| `STAINLESS_STEEL` | `"stainless_steel"` | Standard stainless-steel nozzle. |
| `HARDENED_STEEL` | `"hardened_steel"` | Hardened-steel nozzle, typically used for abrasive filaments (CF/GF-filled materials). |

## Firmware-gated temperature command selection: `set_temperature_support`

`mqtt_client.py` defines a module-level function (not a class method)
that decides, purely from a printer's `PrinterFirmwareInfo`, which of two
different gcode strategies the client should use to set temperatures:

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
- For any other `printer_type` (i.e. none of the six `PrinterType`
  members matched — which, given `PrinterType` is a closed enum, would
  only happen if an unrecognized/uninitialized value slipped through):
  the function falls through both branches and implicitly returns
  `None`.

**Meaning of the return value**: `True` means the printer's firmware is
old enough that the library considers "raw" temperature-set gcode
(`M104`/`M140` — set without waiting) supported/appropriate. `False`
means the firmware is new enough that the library instead falls back to
the "set and wait" gcode variants (`M109`/`M190`) when setting
temperatures. This return value directly gates which gcode variant the
`set_bed_temperature` / `set_nozzle_temperature` methods in
`mqtt_client.py` choose when constructing the command to send.

**Important quirk — this is a lexicographic string comparison, not a
semver-aware one.** `firmware_version` is compared to the literal string
`"01.06"` (or `"01.04"`) using Python's default `str` ordering operators
(`<`, `<=`), *not* parsed into integer version components. Because all
values in practice are zero-padded, same-width dotted strings (e.g.
`"01.05.02.00"`, `"01.06.00.00"`), lexicographic comparison happens to
agree with numeric/semver comparison for the version strings actually in
use (`P1FirmwareVersion`'s 9 members, and presumably what real printers
report). However this is fragile: it silently relies on every compared
version string being the same zero-padded width and dot-count as
`"01.06"` / `"01.04"` — a firmware string with a different format (extra
segment, non-padded numbers, or a totally different scheme in a future
firmware release) could sort incorrectly under plain string comparison
even though it would compare correctly under true semantic-version
comparison. There is no use of `packaging.version`, `semver`, or any
other version-parsing library here — it's a bare string comparison
against a hardcoded literal.

For the full gcode command reference (including exactly how
`set_bed_temperature`/`set_nozzle_temperature` build and dispatch the
`M104`/`M140` vs. `M109`/`M190` commands based on this flag), see
[`local-mqtt/commands.md`](local-mqtt/commands.md).

## Source

- `references/bambulabs_api/bambulabs_api/printer_info.py` (full file, 75 lines) — `NOZZLE_DIAMETER` (lines 9–14), `PrinterType` (lines 17–38), `PrinterFirmwareInfo` (lines 41–44), `P1FirmwareVersion` (lines 47–59), `NozzleType` (lines 62–75).
- `references/bambulabs_api/bambulabs_api/mqtt_client.py`, lines 1–32 — module imports (lines 1–22) and `set_temperature_support` (lines 25–31).
