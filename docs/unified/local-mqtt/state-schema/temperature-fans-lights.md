# Temperature, Fans, Lights, Hotend Rack & Speed Profile

This page documents the state objects that track temperature sensors, fan speeds, chamber/work
lights, the Vortek hotend rack (tool changer), and the print speed profile, as parsed from local
MQTT `push_status`/`push_all` reports. Each object is updated from the raw MQTT JSON payload
whenever a new report arrives.

---

## Lights

Tracks chamber and work-area lighting. All fields are free-form strings mirroring the raw `mode`
value reported by the printer (no fixed enum is enforced).

| Field | Type | JSON source | Meaning | Example / notes |
|---|---|---|---|---|
| `chamber_light` | string | `lights_report[].mode` where `node == "chamber_light"` | Current chamber light state | `"on"`, `"off"`, `"flashing"`; `"unknown"` before first report |
| `chamber_light2` | string | `lights_report[].mode` where `node == "chamber_light2"` | Second chamber light (present on printers with a second chamber light, e.g. H2D) | `"on"` / `"off"`; `"unknown"` initially |
| `heatbed_light` | string | `system->command == "ledctrl"` response (`led_node == "heatbed_light"` → `led_mode`), not the ordinary `print` report | Heated-bed light state. Not reliably reported via `lights_report`, so this stays `"unknown"` until a `ledctrl` command echo is observed. | `"unknown"` initially; `"on"`/`"off"` once observed |
| `work_light` | string | `lights_report[].mode` where `node == "work_light"` (X1-series only) | Work/logo light state | `"flashing"`, `"on"`, `"off"` |

Derived values:

| Value | Logic | Notes |
|---|---|---|
| `is_chamber_light_on` | `chamber_light == "on"` or `chamber_light2 == "on"` | True if either chamber light is on |
| `is_heatbed_light_on` | `null` if `heatbed_light == "unknown"`, else `heatbed_light == "on"` | Returns unknown rather than false when never observed |

Example (`lights_report`, multi-light printer):
```json
[
  { "node": "chamber_light", "mode": "on" },
  { "node": "work_light", "mode": "flashing" },
  { "node": "chamber_light2", "mode": "on" }
]
```
Example (single chamber light, no `chamber_light2`/`work_light` entries):
```json
[ { "node": "chamber_light", "mode": "off" } ]
```

---

## Temperature

All temperature values are in **degrees Celsius**. Bed and chamber temperature parsing supports
**two firmware formats**: a legacy flat-field format and a newer packed-integer format nested
under `device`. Both are valid, both are seen in the wild depending on firmware — read the nested
`device.*` location first and fall back to the legacy flat key if it's absent.

| Field | Type | JSON source (legacy) | JSON source (new firmware) | Meaning | Example |
|---|---|---|---|---|---|
| `bed_temp` | integer | `bed_temper` (rounded) | `device.bed.info.temp`, low 16 bits (`value & 0xFFFF`) | Current bed temperature, °C | `19.84375` → `20` |
| `target_bed_temp` | integer | `bed_target_temper` (floored) | `device.bed.info.temp`, high 16 bits (`value >> 16 & 0xFFFF`) | Target bed temperature, °C | `100` |
| `chamber_temp` | integer | `chamber_temper` (rounded) | `device.ctc.info.temp`, low 16 bits | Current chamber temperature, °C | `49`, `5` |
| `target_chamber_temp` | integer | not available in legacy payloads | `device.ctc.info.temp`, high 16 bits | Target chamber temperature, °C (new-firmware only; e.g. active chamber heater target) | derived from packed value |
| `nozzle_temps` | mapping keyed `{0, 1}` | `nozzle_temper` (rounded) → key `0` | `device.extruder.info[].temp` for `id` 0/1, low 16 bits, keyed by `id` | Per-nozzle current temperature, °C | `254.0` → `254` (nozzle 0) |
| `target_nozzle_temps` | mapping keyed `{0, 1}` | `nozzle_target_temper` (rounded) → key `0` | `device.extruder.info[].temp` for `id` 0/1, high 16 bits, keyed by `id` | Per-nozzle target temperature, °C | `245.0` → `245` (both nozzles) |

**Packed-value decoding (new firmware):** several fields (`device.bed.info.temp`,
`device.ctc.info.temp`, `device.extruder.info[].temp`) pack two 16-bit values into one integer:
`current = value & 0xFFFF`, `target = (value >> 16) & 0xFFFF`. Example: `device.bed.info.temp =
6553700` → `6553700 & 0xFFFF = 100` (current bed temp) and `6553700 >> 16 = 100` (target bed temp,
since `100 << 16 = 6553600`, `+ 100 = 6553700`). Similarly `device.ctc.info.temp = 3932208` →
current `= 3932208 & 0xFFFF = 48`, target `= 3932208 >> 16 = 60`.

**Legacy fallback:** if `device.bed`/`device.ctc`/`device.extruder` are absent from the payload,
fall back to the flat `bed_temper`/`bed_target_temper`/`chamber_temper`/`nozzle_temper`/
`nozzle_target_temper` fields (used by older firmware / P1P / A1-style payloads, which have no
`device` block with these sub-keys). Legacy `bed_temper`/`nozzle_temper`/`chamber_temper` should be
rounded; `bed_target_temper` should be floored (to match slicer/UI rounding behavior);
`nozzle_target_temper` should be rounded.

**Extruder `id` mapping:** in `device.extruder.info[]`, only entries for `id` 0 or 1 are meaningful
(dual-nozzle printers such as H2D). `id 0` = right nozzle, `id 1` = left nozzle. `device.extruder.
state`'s low 4 bits are the extruder count and the next 4 bits identify the currently active
extruder (see [device-and-system.md](./device-and-system.md)).

Derived values — read from `nozzle_temps`/`target_nozzle_temps` using the currently active nozzle
index or fixed indices:

| Value | Reads | Meaning |
|---|---|---|
| `active_nozzle_temperature` | `nozzle_temps[active_nozzle]` | Current temp of the currently active/selected nozzle |
| `active_nozzle_target_temperature` | `target_nozzle_temps[active_nozzle]` | Target temp of the currently active nozzle |
| `left_nozzle_temperature` | `nozzle_temps[1]` | Current temp of the left nozzle (id 1) |
| `left_nozzle_target_temperature` | `target_nozzle_temps[1]` | Target temp of the left nozzle |
| `right_nozzle_temperature` | `nozzle_temps[0]` | Current temp of the right nozzle (id 0) |
| `right_nozzle_target_temperature` | `target_nozzle_temps[0]` | Target temp of the right nozzle |

Setting a target temperature is done via gcode (`M104`/`M140`/`M141`+`M145` for nozzle/bed/chamber
respectively) published as a command; local state is not updated optimistically — the next MQTT
report reflects the change.

Nozzle diameter/type identity (`nozzle_diameters`/`nozzle_types`, documented in
[device-and-system.md](./device-and-system.md)) is read from the same `nozzle_diameter`/
`nozzle_type` flat keys (or their `device.nozzle.info[]` nested equivalents).

---

## Fans

Fan identifiers:

```
PART_COOLING        = 1
AUXILIARY            = 2
CHAMBER              = 3
HEATBREAK            = 4
SECONDARY_AUXILIARY  = 5
```

**Raw-to-percentage scaling.** Fan speeds (`big_fan1_speed`, `big_fan2_speed`, `cooling_fan_speed`,
`heatbreak_fan_speed`) are reported by the printer as a raw **0–15 PWM-step integer**, converted to
a **0–100 percentage in 10% buckets**:

```
percentage = ceil((raw / 15) * 100 / 10) * 10
```

Rounding up to the next 10% bucket avoids the reported percentage flickering between two adjacent
buckets — e.g. raw values 2 and 3 both nominally serve ~20% duty and are both reported as 20%.
Examples: raw `0` → `0%`, `1` → `10%`, `2` → `20%`, `3` → `20%`, `4` → `30%`, `10` → `70%`, `15`
(max) → `100%`.

The **secondary auxiliary fan** (present on printers with an `airduct` sub-system, e.g. X2D) is a
single exception: its value in `device.airduct.parts[]` (the entry with `id == 160`) is **already a
0–100 percentage**, not a raw 0–15 value, so it should be copied directly into the percentage field
without applying the scaling formula above — applying the formula to it would incorrectly re-scale
an already-percentage value.

> This raw-0–15-step model is well-supported by a captured real payload: a fixture with
> `cooling_fan_speed = 10` displays as **70%**, which only makes sense as a 0–15 step count run
> through the scaling formula above — read directly as a percentage, raw `10` would give an
> implausible 10% duty reading against the observed 70%. Treat this as confirmed for the four fan
> fields listed above; the units on some other firmware/model combinations have not been verified
> against real hardware, so if a specific printer/firmware reports fan speed that doesn't line up
> with this model, it's worth double-checking. See [`../../caveats.md`](../../caveats.md).

| Field | Type | JSON source | Meaning | Example |
|---|---|---|---|---|
| `aux_fan_speed` (raw) | integer | `big_fan1_speed` | Raw (0-15) auxiliary fan speed as last reported by the printer | `0` |
| `aux_fan_speed_percentage` | integer | derived from `aux_fan_speed` | Auxiliary fan speed, 0-100% in 10% steps | `0` |
| `chamber_fan_speed` (raw) | integer | `big_fan2_speed` | Raw (0-15) chamber fan speed | `0`, `4` |
| `chamber_fan_speed_percentage` | integer | derived from `chamber_fan_speed` | Chamber fan speed, 0-100% | `0%`, `30%` (for raw 4) |
| `cooling_fan_speed` (raw) | integer | `cooling_fan_speed` | Raw (0-15) part-cooling fan speed | `10` |
| `cooling_fan_speed_percentage` | integer | derived from `cooling_fan_speed` | Part-cooling fan speed, 0-100% | `70%` (for raw 10) |
| `heatbreak_fan_speed` (raw) | integer | `heatbreak_fan_speed` | Raw (0-15) heatbreak fan speed | `15` |
| `heatbreak_fan_speed_percentage` | integer | derived from `heatbreak_fan_speed` | Heatbreak fan speed, 0-100% | `100%` (for raw 15) |
| `secondary_aux_fan_speed_percentage` | integer | `device.airduct.parts[]` entry with `id == 160`, field `state` | Secondary auxiliary fan speed — **already a 0-100 percentage**, copied as-is | `10` |

The heatbreak fan is typically not user-controllable (it runs based on nozzle temperature) and has
no corresponding "set speed" command.

**Reading current fan speed:** when a fan speed has just been commanded, prefer the just-commanded
percentage for a short window (a few seconds) until the printer's own report catches up, to avoid
UI flicker; otherwise use the last-reported percentage described above. The heatbreak fan always
reflects the last-reported percentage since it isn't user-settable.

**Setting fan speed:** round the target percentage to the nearest 10, then publish a gcode `M106
P<n> S<speed>` command with the raw PWM value `speed = ceil(255 * percentage / 100)` (a 0-255
range used only in the outbound gcode command, distinct from the 0-15 range used in MQTT status
reports). Fan-to-gcode-parameter mapping: `PART_COOLING`→`P1`, `AUXILIARY`→`P2`, `CHAMBER`→`P3`,
`SECONDARY_AUXILIARY`→`P10` (`HEATBREAK` has no gcode mapping, consistent with it not being
settable).

### A third fan-speed representation: `fan_gear`

Separately from the four raw/percentage fan fields above, the wire payload also carries a single
packed integer field, `fan_gear` — a combined/simplified fan-speed gear indicator distinct from the
individual fan-speed percentages. It can be decoded by bit-shifting/masking:

| Value | Formula | Byte extracted |
|---|---|---|
| `fan_gear` (raw) | `print.fan_gear` | raw packed value |
| Part fan speed | `fan_gear % 256` | low byte (bits 0–7) |
| Aux fan speed | `(fan_gear >> 8) % 256` | second byte (bits 8–15) |
| Chamber fan speed | `fan_gear >> 16` | remaining high bits (bits 16+, no further masking) |

Each extracted value is nominally a `0–255` fan-speed byte (paired conceptually with the `M106
P{1,2,3}` gcode fan-parameter numbers above) — this is a distinct encoding from both the raw 0–15
MQTT status values and the 0-255 gcode PWM value used in outbound `M106` commands.

---

## Hotend & HotendRack (Vortek tool changer)

Models the "Vortek" hotend-rack tool-changer system, seen on printers such as H2C, where multiple
physical hotends (nozzles) live in storage slots and one is swapped into the active toolhead
position. Populated from `device.nozzle` and `device.holder` in the MQTT payload. On non-rack
printers (X1C, P1P, A1, etc.) this structure is never populated.

### Hotend (one rack slot's stored hotend)

| Field | Type | JSON key (within `device.nozzle.info[]` entry) | Meaning | Example |
|---|---|---|---|---|
| `id` | integer | entry's `id` | Rack slot ID; rack slots are IDs 16-21 | `16`, `17`, `18`, `19`, `21` |
| `diameter` | float | `diameter` | Nozzle bore diameter, mm | `0.2`, `0.4`, `0.6` |
| `type_code` | string | `type` | Raw nozzle type code from firmware | `"HS00"`, `"HS01"` |
| `type_name` | string | derived from `type_code` | Human-readable nozzle type: 2nd char `U`→`"tpu_high_flow"`; 2nd char `H`/`E`→`"high_flow_"` + material; else material only. Material from chars [2:4]: `"00"`→`stainless_steel`, `"01"`→`hardened_steel`, `"05"`→`tungsten_carbide`, else `"unknown"` | `"HS00"` → `stainless_steel`; `"HS01"` → `hardened_steel` |
| `serial` | string | `sn` | Hotend serial number | — |
| `tm` | integer | `tm` | Firmware-reported usage/wear metric (raw; likely total print time or extrusion-time counter in some unit) | `350`, `0` (unused slot) |
| `wear` | integer (default `0`) | `wear` | Wear indicator, raw value copied as-is (observed on the wire as a float, e.g. `0.0`) | `0.0` |
| `stat` | integer | `stat` | Status bitfield; bits 1-2 (`(stat >> 1) & 0x3`) decode to a status name | `0` (normal) |
| `color_m` | string | `color_m` | Loaded filament's color as hex string (as reported for that hotend/slot) | `"00000000"` (none loaded), `"00AE42FF"` (green) |
| `fila_id` | string | `fila_id` | Loaded filament ID/SKU code for that hotend, if any | `""` (none), `"GFG02"` |
| `active` | boolean | not carried directly in `print_update` payloads | Whether this hotend is the one currently mounted/active in the toolhead | managed externally |

Derived values:

| Value | Logic | Meaning |
|---|---|---|
| `flow_type` | `"High Flow"` if `type_code[1] == "H"`, else `"Standard"` (`"Unknown"` if `type_code` is empty/short) | Coarser high-flow/standard label than `type_name` — does not special-case `E`/`U` the way `type_name`'s material decoder does |
| `status_name` | `{0: "normal", 1: "abnormal", 2: "unknown"}` keyed by `(stat >> 1) & 0x3`, default `"unknown"` | Human-readable hotend status |

### HotendRack (the overall rack/tool-changer state)

| Field | Type | JSON source | Meaning | Example |
|---|---|---|---|---|
| `hotends` | mapping (rack slot ID → hotend) | built from `device.nozzle.info[]` | All 6 rack slots (16-21) are represented as soon as any Vortek data is seen, even if a slot is physically empty | keys `16..21` |
| `exist_bitmask` | integer | `device.nozzle.exist` | Bitmask of which rack slots (by bit position = slot ID) physically contain a hotend | `3080195` → bits set at positions 0,1,16,17,18,19,21 (bits 0-1 = active extruder positions, bits 16-21 = rack slots; slot 20 unoccupied) |
| `state` | integer | `device.nozzle.state` | Raw rack/tool-change state code | firmware-specific integer |
| `src_id` | integer | `device.nozzle.src_id` | Source hotend/slot ID for an in-progress tool change | integer slot ID |
| `tar_id` | integer | `device.nozzle.tar_id` | Target hotend/slot ID for an in-progress tool change (also used to resolve which stored hotend the currently-mounted extruder nozzle data belongs to) | integer slot ID |
| `holder_pos` | integer | `device.holder.pos` | Raw physical position of the tool-holder mechanism | `3` |
| `holder_stat` | integer | `device.holder.stat` | Raw status code of the tool-holder mechanism | `0` |

**Vortek-system detection:** treat the payload as a rack system only if `device.nozzle.exist >=
2^16` (i.e. any bit ≥16 set) **or** any entry in `device.nozzle.info[]` has `id >= 16`. This
distinguishes rack-equipped printers (H2C) from ordinary dual/single-nozzle printers (H2D, X1C,
etc.) using the same `device.nozzle` JSON shape.

**Populating slot data from `device.nozzle.info[]`:** for each entry:
- if `entry.id` is one of the rack slot IDs (16-21), it updates that hotend directly.
- if `entry.id < 16` (an active extruder/toolhead position, not a rack slot) **and** the entry has
  a `type` and a real serial **and** `tar_id` currently points at a known slot, the data instead
  applies to the rack slot at `tar_id` — i.e. live temperature/telemetry from the mounted extruder
  position is attributed back to whichever rack slot it currently represents.

Example rack payload excerpt (`device.nozzle`):
```json
{
  "exist": 3080195,
  "info": [
    { "id": 17, "type": "HS01", "diameter": 0.4, "color_m": "00AE42FF", "fila_id": "GFG02", "tm": 350, "wear": 0.0, "stat": 0 }
  ],
  "src_id": 0,
  "tar_id": 0,
  "state": 0
}
```
and `device.holder = { "info": 1, "job": 0, "pos": 3, "stat": 0, "step": [0] }` (`pos`/`stat` are
the two fields consumed here; `info`/`job`/`step` are present in the raw payload but not otherwise
decoded).

---

## Speed (print speed profile)

```
1: "silent"
2: "standard"
3: "sport"
4: "ludicrous"
```

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `speed_id` | integer | `spd_lvl` | Speed profile ID, 1-4 (see above). Default `2` (`standard`) before any report | `2` |
| `name` | string | derived from `speed_id` | Human-readable speed profile name; falls back to `"standard"` for unrecognized IDs | `"standard"` |
| `modifier` | integer | `spd_mag` | Speed magnitude/multiplier as a percentage of the profile's baseline speed | `100` (100% of the selected profile's speed, no extra scaling applied) |

Setting a profile publishes a command with the numeric profile ID; local state is updated
optimistically and reconciled against the next MQTT report if the printer settles on a different
value. This class is documented in more detail alongside print-job progress, since it's more
closely tied to that lifecycle — see [`print-job.md`](./print-job.md).

## See also

[`overview.md`](./overview.md) for the full state composition map, [`device-and-system.md`](./device-and-system.md),
[`print-job.md`](./print-job.md), [`ams.md`](./ams.md), [`camera-images.md`](./camera-images.md), and
[`hms-and-errors.md`](./hms-and-errors.md).
