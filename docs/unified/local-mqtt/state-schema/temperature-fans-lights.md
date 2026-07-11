# Temperature, Fans, Lights, Hotend Rack & Speed Profile

This page documents the pybambu state dataclasses that track temperature sensors, fan speeds, chamber/work lights, the Vortek hotend rack (tool changer), and the print speed profile, as parsed from local MQTT `push_status`/`push_all` reports. All classes live in `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py` and are updated by a `print_update(data)` method that mutates state in place from the raw MQTT JSON payload and returns `True` if anything changed.

Field tables below list the **public/documented state fields** as declared or set in `__init__`. Some classes (`Fans`) store state in underscore-prefixed attributes that are still plain instance attributes (not enforced-private) and are the only way to read raw/percentage values other than the `get_fan_speed()` helper method.

Supplementary getter-method details from `bambulabs_api`'s `PrinterMQTTClient` (`docs/bambulabs_api/local-mqtt/state-getters.md`) are folded in as minor notes throughout, since that client independently reads much of this same state via its own getter methods.

---

## Lights

Class: `Lights` (`models.py:322-425`). Tracks chamber and work-area lighting. All fields are free-form strings mirroring the raw `mode` value reported by the printer (no enum/whitelist is enforced by pybambu itself).

| Field | Type | JSON source | Meaning | Example / notes |
|---|---|---|---|---|
| `chamber_light` | `str` | `lights_report[].mode` where `node == "chamber_light"` | Current chamber light state | `"on"`, `"off"`, `"flashing"`; initial value `"unknown"` before first report |
| `chamber_light2` | `str` | `lights_report[].mode` where `node == "chamber_light2"` | Second chamber light (present on printers with `Features.CHAMBER_LIGHT_2`, e.g. H2D) | `"on"` / `"off"`; `"unknown"` initially |
| `chamber_light_override` | `str` | *(not from MQTT — local optimistic-UI state)* | Holds the value just commanded by `TurnChamberLightOn/Off()` until the printer's own report confirms/matches it, so the UI doesn't flicker back to the old state while the command is in flight | `""` when no override pending, else `"on"`/`"off"` |
| `chamber_light2_override` | `str` | *(local only)* | Same override mechanism as above, but for `chamber_light2` | `""` or `"on"`/`"off"` |
| `heatbed_light` | `str` | `system->command == "ledctrl"` response (`led_node == "heatbed_light"` → `led_mode`), via `observe_system_command()`, **not** `print_update()` | Heated-bed light state. The code comments note firmware does not reliably report this via `lights_report`, so it stays `"unknown"` until a `ledctrl` command echo is observed | `"unknown"` initially; `"on"`/`"off"` once observed |
| `work_light` | `str` | `lights_report[].mode` where `node == "work_light"` (X1-series only per code comment) | Work/logo light state | `"flashing"`, `"on"`, `"off"` |

Derived (computed, not stored) properties:

| Property | Type | Logic | Notes |
|---|---|---|---|
| `is_chamber_light_on` | `bool` | `chamber_light == "on" or chamber_light2 == "on"` | True if either chamber light is on |
| `is_heatbed_light_on` | `bool \| None` | `None` if `heatbed_light == "unknown"`, else `heatbed_light == "on"` | Returns `None` (unknown) rather than `False` when never observed |

Example from `H2D.json` (`push_all.lights_report`):
```json
[
  { "node": "chamber_light", "mode": "on" },
  { "node": "work_light", "mode": "flashing" },
  { "node": "chamber_light2", "mode": "on" }
]
```
Example from `P1P.json` (single chamber light, no `chamber_light2`/`work_light` entries):
```json
[ { "node": "chamber_light", "mode": "off" } ]
```

`bambulabs_api`'s equivalent getter, `get_light_state()`, reads the same `print.lights_report` list but only ever consults its **first** entry (`light_report[0].get("mode", "unknown")`), returning `"unknown"` if the list is empty — i.e. it does not distinguish `chamber_light`/`chamber_light2`/`work_light` by `node` name the way pybambu's `Lights` class does. On multi-light printers (H2D-style, three entries) this getter would only ever report the state of whichever light happens to be first in the array.

Commands (`TurnChamberLightOn/Off`, `TurnHeatbedLightOn/Off`) publish MQTT gcode/system commands (`CHAMBER_LIGHT_ON/OFF`, `CHAMBER_LIGHT_2_ON/OFF`, `HEATBED_LIGHT_ON/OFF`) and are out of scope for this state-schema page (see the commands doc for those).

---

## Temperature

Class: `Temperature` (`models.py:468-593`). All temperature values are in **degrees Celsius**. Bed and chamber temperature parsing has **two firmware formats**: a legacy flat-field format and a newer packed-integer format nested under `device`.

| Field | Type | JSON source (legacy) | JSON source (new firmware) | Meaning | Example |
|---|---|---|---|---|---|
| `bed_temp` | `int` | `bed_temper` (rounded) | `device.bed.info.temp`, low 16 bits (`value & 0xFFFF`) | Current bed temperature, °C | `19.84375` → `20` (P1P.json, legacy path) |
| `target_bed_temp` | `int` | `bed_target_temper` (floored, to match Bambu Studio behavior) | `device.bed.info.temp`, high 16 bits (`value >> 16 & 0xFFFF`) | Target bed temperature, °C | `100` (H2D.json) |
| `chamber_temp` | `int` | `chamber_temper` (rounded) | `device.ctc.info.temp`, low 16 bits | Current chamber temperature, °C | `49` (H2D.json), `5` (P1P.json) |
| `target_chamber_temp` | *(int, set but not declared in the dataclass field list)* | not available in legacy payloads | `device.ctc.info.temp`, high 16 bits | Target chamber temperature, °C (new-firmware only; e.g. active chamber heater target) | derived from packed value |
| `nozzle_temps` | `dict[int, int]` | `nozzle_temper` (rounded) → key `0` | `device.extruder.info[].temp` for `id` 0/1, low 16 bits, keyed by `id` | Per-nozzle current temperature, °C. Initialized to `{0: 0, 1: 0, 15: 0}` (dual-nozzle + a "15" slot placeholder) | `254.0`→`254` (nozzle 0, MOCK-P2S.json) |
| `target_nozzle_temps` | `dict[int, int]` | `nozzle_target_temper` (rounded) → key `0` | `device.extruder.info[].temp` for `id` 0/1, high 16 bits, keyed by `id` | Per-nozzle target temperature, °C | `245.0`→`245` (MOCK-H2D.json, both nozzles) |

**Packed-value decoding (new firmware):** several fields (`device.bed.info.temp`, `device.ctc.info.temp`, `device.extruder.info[].temp`) pack two 16-bit values into one integer: `current = value & 0xFFFF`, `target = (value >> 16) & 0xFFFF`. Example from `H2D.json`: `device.bed.info.temp = 6553700` → `6553700 & 0xFFFF = 100` (current bed temp) and `6553700 >> 16 = 100` (target bed temp, since `100 << 16 = 6553600`, `+100 = 6553700`). Similarly `device.ctc.info.temp = 3932208` → current `= 3932208 & 0xFFFF = 48`, target `= 3932208 >> 16 = 60`.

**Legacy fallback:** if `device.bed`/`device.ctc`/`device.extruder` are absent from the payload, pybambu falls back to the flat `bed_temper`/`bed_target_temper`/`chamber_temper`/`nozzle_temper`/`nozzle_target_temper` fields (used by older firmware / P1P / A1 style payloads, confirmed in `P1P.json` and `MOCK-A1.json`, which have no `device` block with these sub-keys). Legacy `bed_temper`/`nozzle_temper`/`chamber_temper` values are rounded with Python's `round()`; `bed_target_temper` is floored with `math.floor()` to match Bambu Studio's slicer/UI rounding behavior; `nozzle_target_temper` is rounded with `round()`.

> **Corroboration from `bambulabs_api`:** its `get_chamber_temperature()` getter implements the identical two-path fallback independently — read `print.chamber_temper` first, and if that's missing/non-numeric, fall back to `print.device.ctc.info.temp` (returning the raw packed value as a float, uninterpreted, rather than unpacking current/target the way pybambu does). This is useful independent confirmation that both the flat `chamber_temper` key and the nested `device.ctc.info.temp` path are real, both-seen-in-the-wild shapes for chamber temperature — not a client-specific quirk of pybambu alone. Its other temperature getters (`get_bed_temperature`, `get_bed_temperature_target`, `get_nozzle_temperature`, `get_nozzle_temperature_target`) read only the legacy flat keys (`bed_temper`, `bed_target_temper`, `nozzle_temper`, `nozzle_target_temper`) with no new-firmware packed-value fallback, unlike pybambu's dual-path `Temperature` class.

**Extruder `id` mapping:** in `device.extruder.info[]`, entries only for `id` 0 or 1 are consumed (dual-nozzle printers such as H2D). `id 0` = right nozzle, `id 1` = left nozzle per the derived properties below. The comment in the source also notes `device.extruder.state`'s low 4 bits are the extruder count and the next 4 bits identify the currently active extruder (consumed elsewhere by the `Extruder` class, not `Temperature`).

Derived (computed) properties — all read from `nozzle_temps`/`target_nozzle_temps` using the currently active nozzle index (`self._client._device.extruder.active_nozzle_index`) or fixed indices:

| Property | Reads | Meaning |
|---|---|---|
| `active_nozzle_temperature` | `nozzle_temps[active_nozzle]` | Current temp of the currently active/selected nozzle |
| `active_nozzle_target_temperature` | `target_nozzle_temps[active_nozzle]` | Target temp of the currently active nozzle |
| `left_nozzle_temperature` | `nozzle_temps[1]` | Current temp of the left nozzle (id 1) |
| `left_nozzle_target_temperature` | `target_nozzle_temps[1]` | Target temp of the left nozzle |
| `right_nozzle_temperature` | `nozzle_temps[0]` | Current temp of the right nozzle (id 0) |
| `right_nozzle_target_temperature` | `target_nozzle_temps[0]` | Target temp of the right nozzle |

`set_target_temp(temp: TempEnum, temperature: int)` converts a `TempEnum` (`HEATBED`/`NOZZLE`/`CHAMBER`) + target °C into a gcode command (`M104`/`M140`/`M141`+`M145`) and publishes it; it does not itself update local state (the comment block for this is left commented out in source), relying instead on the next MQTT report to reflect the change.

Also relevant to nozzle identity: pybambu's `Info.nozzle_diameters`/`nozzle_types` (documented in [device-and-system.md](./device-and-system.md)) read the same `nozzle_diameter`/`nozzle_type` flat keys `bambulabs_api`'s `nozzle_diameter()`/`nozzle_type()` getters read (confirmed via that client's test fixture: `nozzle_diameter: "0.4"` → `0.4`; `nozzle_type: "hardened_steel"` → its own `NozzleType.HARDENED_STEEL` enum member). `bambulabs_api`'s `NozzleType` enum only defines two members (`STAINLESS_STEEL`, `HARDENED_STEEL`) and has **no** `_missing_` fallback — an unrecognized raw value (e.g. `"tungsten_carbide"`, which pybambu's `Info._nozzle_type_name()` does decode) would raise `ValueError` in that client rather than degrading gracefully.

---

## Fans

Class: `Fans` (`models.py:594-722`). Cross-reference: `FansEnum` (`const.py:71-77`).

```
FansEnum.PART_COOLING        = 1
FansEnum.AUXILIARY           = 2
FansEnum.CHAMBER             = 3
FansEnum.HEATBREAK           = 4
FansEnum.SECONDARY_AUXILIARY = 5
```

**Raw-to-percentage scaling.** Most fan speeds are reported by the printer as a raw **0–15 PWM-step integer**, converted to a **0–100 percentage in 10% buckets** by `fan_percentage()` (`pybambu/utils.py:41-55`):

```
percentage = ceil((raw / 15) * 100 / 10) * 10
```

`math.ceil` rounds up to the next 10% bucket (documented in the source as intentional, to stop the reported percentage from flickering between two adjacent buckets, e.g. raw values 2 and 3 both nominally serve ~20% duty and are both reported as 20%). Examples: raw `0` → `0%`, `1` → `10%`, `2` → `20%`, `3` → `20%`, `4` → `30%`, `10` → `70%`, `15` (max) → `100%`.

The **secondary auxiliary fan** (added for printers with an `airduct` sub-system, e.g. X2D) is a special case: its value in `device.airduct.parts[]` (the entry with `id == 160`) is **already a 0–100 percentage**, not a raw 0–15 value, so it is copied directly into the percentage field without calling `fan_percentage()` — calling `fan_percentage()` on it would incorrectly re-scale an already-percentage value.

> **⚠ Known discrepancy — fan-speed field units.** OpenBambuAPI's independent field enumeration
> (`docs/OpenBambuAPI/local-mqtt/state-schema/push-status.md`) types `big_fan1_speed`,
> `big_fan2_speed`, `cooling_fan_speed`, and `heatbreak_fan_speed` all as **`string (0-100 as
> text)`** — i.e. it claims these wire fields already arrive as a directly-readable percentage,
> with no PWM-step scaling required. This directly contradicts the raw-0–15-needs-`fan_percentage()`
> model documented above and used throughout this section.
>
> This page documents ha-bambulab's raw-PWM-step model as the primary/authoritative behavior for
> these four fields, because it is the better-evidenced claim: it is cross-checked against a real
> captured fixture (`MOCK-P2S.json`: `cooling_fan_speed = 10` → displayed as **70%**, which only
> makes sense as a 0–15 step count run through `fan_percentage()`; read directly as a percentage,
> raw `10` would imply an implausible 10% duty misreading of what the client actually shows as
> 70%). But treat OpenBambuAPI's claim as unresolved, not disproven — it's possible it describes a
> different message path, a newer/different firmware revision, or that the known already-a-percentage
> exception (the secondary-aux-fan `airduct.parts[]` field, above) was generalized to all four fan
> fields by mistake. See [`../../known-discrepancies.md`](../../known-discrepancies.md) conflict #1
> for the full writeup and citations.

| Field | Type | JSON source | Meaning | Example |
|---|---|---|---|---|
| `_aux_fan_speed` | `int` | `big_fan1_speed` | Raw (0-15) auxiliary fan speed as last reported by the printer | `0` (P1P.json) |
| `_aux_fan_speed_percentage` | `int` | derived: `fan_percentage(_aux_fan_speed)` | Auxiliary fan speed, 0-100% in 10% steps | `0` |
| `_aux_fan_speed_override` | `int` | local only (set by `set_fan_speed`) | Percentage just commanded by the user, held until the printer's own report catches up or 5s pass | `0` initially |
| `_aux_fan_speed_override_time` | `datetime \| None` | local only | Timestamp of the last `set_fan_speed` call for this fan; override is cleared after >5 seconds elapsed | `None` when no override active |
| `_chamber_fan_speed` | `int` | `big_fan2_speed` | Raw (0-15) chamber fan speed | `0` (P1P.json), `4` (MOCK-H2D.json) |
| `_chamber_fan_speed_percentage` | `int` | derived: `fan_percentage(_chamber_fan_speed)` | Chamber fan speed, 0-100% | `0`, `30%` (for raw 4) |
| `_chamber_fan_speed_override` | `int` | local only | See `_aux_fan_speed_override` | — |
| `_chamber_fan_speed_override_time` | `datetime \| None` | local only | See `_aux_fan_speed_override_time` | — |
| `_cooling_fan_speed` | `int` | `cooling_fan_speed` | Raw (0-15) part-cooling fan speed | `10` (MOCK-P2S.json) |
| `_cooling_fan_speed_percentage` | `int` | derived: `fan_percentage(_cooling_fan_speed)` | Part-cooling fan speed, 0-100% | `70%` (for raw 10) |
| `_cooling_fan_speed_override` | `int` | local only | See above | — |
| `_cooling_fan_speed_override_time` | `datetime \| None` | local only | See above | — |
| `_heatbreak_fan_speed` | `int` | `heatbreak_fan_speed` | Raw (0-15) heatbreak fan speed | `15` (H2D.json, MOCK-P2S.json) |
| `_heatbreak_fan_speed_percentage` | `int` | derived: `fan_percentage(_heatbreak_fan_speed)` | Heatbreak fan speed, 0-100% | `100%` (for raw 15) |
| `_secondary_aux_fan_speed_percentage` | `int` | `device.airduct.parts[]` entry with `id == 160`, field `state` | Secondary auxiliary fan speed — **already a 0-100 percentage**, copied as-is | `10` (MOCK-X2D.json) |
| `_secondary_aux_fan_speed` | `int` | *(declared but not populated by `print_update`)* | Would hold a raw value analogous to the other fans; unused in current source | always `0` |
| `_secondary_aux_fan_speed_override` | `int` | local only | See above | — |
| `_secondary_aux_fan_speed_override_time` | `datetime \| None` | local only | See above; also has its own >5s staleness check even though nothing currently sets it from MQTT for this fan besides the override path | — |

Note: the heatbreak fan has no `_heatbreak_fan_speed_override`/`_override_time` pair — `set_fan_speed()`/`get_fan_speed()` do not support commanding it (it is typically not user-controllable; it runs based on nozzle temperature).

**`get_fan_speed(fan: FansEnum) -> int`** — public read accessor. Returns the *override* percentage if an override is currently active (within the 5s window) for that fan, otherwise the last-reported percentage:

| `FansEnum` | Returns |
|---|---|
| `PART_COOLING` | `_cooling_fan_speed_override` if override active, else `_cooling_fan_speed_percentage` |
| `AUXILIARY` | `_aux_fan_speed_override` if override active, else `_aux_fan_speed_percentage` |
| `CHAMBER` | `_chamber_fan_speed_override` if override active, else `_chamber_fan_speed_percentage` |
| `HEATBREAK` | always `_heatbreak_fan_speed_percentage` (no override supported) |
| `SECONDARY_AUXILIARY` | `_secondary_aux_fan_speed_override` if override active, else `_secondary_aux_fan_speed_percentage` |

**`set_fan_speed(fan: FansEnum, percentage: int)`** — rounds `percentage` to the nearest 10 (`round(percentage/10)*10`), builds a gcode `M106 P<n> S<speed>` command via `fan_percentage_to_gcode()` (raw PWM `speed = ceil(255 * percentage / 100)`, 0-255 range for gcode, distinct from the 0-15 range used in MQTT status reports), publishes it, and sets the corresponding override + override-time fields so the UI reflects the commanded value immediately. Fan-to-gcode-parameter mapping: `PART_COOLING`→`P1`, `AUXILIARY`→`P2`, `CHAMBER`→`P3`, `SECONDARY_AUXILIARY`→`P10` (`CHAMBER`/`HEATBREAK` have no gcode mapping entry for `HEATBREAK`, consistent with it not being settable).

### A third, independent fan-speed representation: `fan_gear` (`bambulabs_api`)

Separately from `big_fan1_speed`/`big_fan2_speed`/`cooling_fan_speed`/`heatbreak_fan_speed`
(covered by the fan-speed conflict above) and unrelated to pybambu's `Fans` class entirely, the
wire payload also carries a single packed integer field, `fan_gear` (also listed as a top-level
scalar in OpenBambuAPI's enumeration, described there only as "a combined/simplified fan-speed
gear indicator distinct from the individual fan-speed percentages"). `bambulabs_api` is the only
one of the three vendored clients that actually decodes it, via bit-shifting/masking:

| Method | Formula | Byte extracted |
|---|---|---|
| `get_fan_gear()` | `self.__get_print("fan_gear", 0)` | raw packed value |
| `get_part_fan_speed()` | `get_fan_gear() % 256` | low byte (bits 0–7) |
| `get_aux_fan_speed()` | `(get_fan_gear() >> 8) % 256` | second byte (bits 8–15) |
| `get_chamber_fan_speed()` | `get_fan_gear() >> 16` | remaining high bits (bits 16+, no further masking) |

Each returned value is nominally a `0–255` fan-speed byte (paired conceptually with the `M106
P{1,2,3}` gcode fan-parameter numbers pybambu's `set_fan_speed()` above also uses) — i.e. this is a
**third distinct fan-speed encoding** on top of (a) the raw-0–15-vs-percentage-string conflict
above and (b) the 0-255 gcode PWM value used only in outbound `M106` commands. Neither ha-bambulab
nor OpenBambuAPI document `fan_gear`'s per-byte layout; only `bambulabs_api`'s source does.

---

## Hotend & HotendRack (Vortek tool changer)

Classes: `Hotend` (`models.py:2433-2483`), `HotendRack` (`models.py:2484-2563`). This models the "Vortek" hotend-rack tool-changer system, seen on printers such as H2C, where multiple physical hotends (nozzles) live in storage slots and one is swapped into the active toolhead position. Populated from `device.nozzle` and `device.holder` in the MQTT payload. If the payload does not look like a Vortek system (see detection logic below), `HotendRack.print_update()` returns `False` without touching state — i.e. non-rack printers (X1C, P1P, A1, etc.) never populate this structure.

### Hotend (one rack slot's stored hotend)

| Field | Type | JSON key (within `device.nozzle.info[]` entry) | Meaning | Example |
|---|---|---|---|---|
| `id` | `int` | entry's `id` (constructor arg `hotend_id`) | Rack slot ID; rack slots are IDs 16-21 (`HotendRack.RACK_SLOT_IDS = range(16, 22)`) | `16`, `17`, `18`, `19`, `21` (MOCK-H2C.json) |
| `diameter` | `float` | `diameter` | Nozzle bore diameter, mm | `0.2`, `0.4`, `0.6` (MOCK-H2C.json) |
| `type_code` | `str` | `type` | Raw nozzle type code from firmware | `"HS00"`, `"HS01"` (MOCK-H2C.json) |
| `type_name` | `str` | derived from `type_code` via `Info._nozzle_type_name()` | Human-readable nozzle type: 2nd char `U`→`"tpu_high_flow"`; 2nd char `H`/`E`→`"high_flow_"` + material; else material only (no prefix). Material from chars [2:4]: `"00"`→`stainless_steel`, `"01"`→`hardened_steel`, `"05"`→`tungsten_carbide`, else `"unknown"` | `"HS00"` → `stainless_steel`; `"HS01"` → `hardened_steel` |
| `serial` | `str` | `sn` | Hotend serial number | redacted in test fixtures (`"**REDACTED**"`) |
| `tm` | `int` | `tm` | Firmware-reported usage/wear metric (raw, meaning not decoded by pybambu — likely total print time or extrusion-time counter in some unit) | `350` (MOCK-H2C.json), `0` (unused slot) |
| `wear` | `int` (default `0`) | `wear` | Wear indicator, raw value copied as-is from the payload (test fixtures report it as a float, e.g. `0.0`, though the field is declared `int`) | `0.0` |
| `stat` | `int` | `stat` | Status bitfield; bits 1-2 (`(stat >> 1) & 0x3`) decode via `status_name` | `0` (normal, in all sampled fixtures) |
| `color_m` | `str` | `color_m` | Loaded filament's color as hex string (as reported for that hotend/slot) | `"00000000"` (none loaded), `"00AE42FF"` (green, MOCK-H2C.json slot 17) |
| `fila_id` | `str` | `fila_id` | Loaded filament ID/SKU code for that hotend, if any | `""` (none), `"GFG02"` (MOCK-H2C.json slot 17) |
| `_active` / `active` | `bool` | not set from `print_update` in the shown code path; exposed via `active` property/setter | Whether this hotend is the one currently mounted/active in the toolhead | managed externally |

Derived properties:

| Property | Logic | Meaning |
|---|---|---|
| `flow_type` | `"High Flow"` if `type_code[1] == "H"`, else `"Standard"` (returns `"Unknown"` if `type_code` is empty/short) | Coarser high-flow/standard label than `type_name` — note it does not special-case `E` or `U` the way `type_name`'s material decoder does |
| `status_name` | `{0: "normal", 1: "abnormal", 2: "unknown"}` keyed by `(stat >> 1) & 0x3`, default `"unknown"` | Human-readable hotend status |

### HotendRack (the overall rack/tool-changer state)

| Field | Type | JSON source | Meaning | Example |
|---|---|---|---|---|
| `hotends` | `dict[int, Hotend]` | built from `device.nozzle.info[]` | Map of rack slot ID (16-21) → `Hotend` instance. All 6 slots (16-21) are pre-created as soon as any Vortek data is seen, even if a slot is physically empty | keys `16..21` |
| `exist_bitmask` | `int` | `device.nozzle.exist` | Bitmask of which rack slots (by bit position = slot ID) physically contain a hotend; checked via `is_slot_occupied(slot_id)` = `bool(exist_bitmask & (1 << slot_id))` | `3080195` (MOCK-H2C.json) → bits set at positions 0,1,16,17,18,19,21 (bits 0-1 = active extruder positions, bits 16-21 = rack slots; slot 20 unoccupied) |
| `state` | `int` | `device.nozzle.state` | Raw rack/tool-change state code (not decoded to a name in pybambu) | firmware-specific integer |
| `src_id` | `int` | `device.nozzle.src_id` | Source hotend/slot ID for an in-progress tool change | integer slot ID |
| `tar_id` | `int` | `device.nozzle.tar_id` | Target hotend/slot ID for an in-progress tool change (and used to resolve which stored `Hotend` the currently-mounted extruder nozzle data (`id < 16`) belongs to) | integer slot ID |
| `holder_pos` | `int` | `device.holder.pos` | Raw physical position of the tool-holder mechanism | `3` (MOCK-H2C.json) |
| `holder_stat` | `int` | `device.holder.stat` | Raw status code of the tool-holder mechanism | `0` (MOCK-H2C.json) |

**Vortek-system detection** (`_is_vortek_system`): the payload is only treated as a rack system if `device.nozzle.exist >= 2^16` (i.e. any bit ≥16 set) **or** any entry in `device.nozzle.info[]` has `id >= 16`. This is how pybambu distinguishes rack-equipped printers (H2C) from ordinary dual/single-nozzle printers (H2D, X1C, etc.) using the same `device.nozzle` JSON shape.

**Populating slot data from `device.nozzle.info[]`:** for each entry:
- if `entry.id` is one of the pre-created rack slot IDs (16-21), it updates that `Hotend` directly (`Hotend.print_update(entry)`).
- if `entry.id < 16` (i.e. it's an active extruder/toolhead position, not a rack slot) **and** the entry has a `type` and a real serial (`sn != "N/A"`) **and** `tar_id` currently points at a known slot, the data is instead applied to `hotends[tar_id]` — i.e. live temperature/telemetry from the mounted extruder position is attributed back to whichever rack slot it currently represents.

`holder_data` (`device.holder`) updates `holder_pos`/`holder_stat` only when present and changed.

Example real payload excerpt (`MOCK-H2C.json`, `device.nozzle`, redacted):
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
and `device.holder = { "info": 1, "job": 0, "pos": 3, "stat": 0, "step": [0] }` (`pos`/`stat` are the two fields pybambu consumes; `info`/`job`/`step` are present in the raw payload but not read by `HotendRack`).

---

## Speed (print speed profile)

Class: `Speed` (`models.py:3164-3195`). Cross-reference: `SPEED_PROFILE` dict (`const.py:192-197`).

```
SPEED_PROFILE = {
  1: "silent",
  2: "standard",
  3: "sport",
  4: "ludicrous",
}
```

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `_id` | `int` | `spd_lvl` | Speed profile ID, 1-4 (see `SPEED_PROFILE` above). Default `2` (`standard`) before any report | `2` (all sampled fixtures: P1P.json, H2D.json, MOCK-A1.json, MOCK-P2S.json, MOCK-H2D.json) |
| `name` | `str` | derived: `get_speed_name(_id)` → `SPEED_PROFILE.get(id, "standard")` | Human-readable speed profile name; falls back to `"standard"` for unrecognized IDs | `"standard"` |
| `modifier` | `int` | `spd_mag` | Speed magnitude/multiplier as a percentage of the profile's baseline speed | `100` (all sampled fixtures — i.e. 100% of the selected profile's speed, no extra scaling applied) |

`SetSpeed(option: str)` — looks up the numeric ID for a given profile name string (e.g. `"sport"`) in `SPEED_PROFILE`, updates `_id`/`name` locally, builds a command from `SPEED_PROFILE_TEMPLATE` with `param` set to the numeric ID as a string, publishes it, and fires the `event_speed_update` callback. Unlike some other setters, this one does **not** set an override/override-time — it optimistically writes `_id`/`name` directly and relies on those being overwritten again by the next MQTT report if the printer accepted a different value than requested. This page's [`print-job.md`](./print-job.md) documents this class in full detail as it's more closely tied to print-job progress; it's cross-referenced here since it lives in the same `models.py` region as `Fans`/`Temperature`.

---

## Source

- `docs/ha-bambulab/local-mqtt/state-schema/temperature-fans-lights.md` — base structure and field tables for `Lights`, `Temperature`, `Fans`, `Hotend`/`HotendRack`, `Speed`.
- `docs/OpenBambuAPI/local-mqtt/state-schema/push-status.md` — the contradicting fan-speed-unit claim (all four fan fields typed `string (0-100 as text)`) flagged in the callout above, and the `fan_gear` top-level scalar field description.
- `docs/bambulabs_api/local-mqtt/state-getters.md` — supplementary getter-method details folded in above: `get_light_state()` (first-entry-only light reading), `get_chamber_temperature()` fallback-path corroboration, `get_bed_temperature`/`get_bed_temperature_target`/`get_nozzle_temperature`/`get_nozzle_temperature_target` (legacy-flat-key-only, no packed-value fallback), `nozzle_diameter()`/`nozzle_type()`/`NozzleType` enum (no `_missing_` fallback), and the `fan_gear`/`get_part_fan_speed`/`get_aux_fan_speed`/`get_chamber_fan_speed` packed-integer decode (a third, independent fan-speed representation).
- [`../../known-discrepancies.md`](../../known-discrepancies.md) — conflict #1, full writeup of the fan-speed-unit disagreement between ha-bambulab and OpenBambuAPI.
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - `Lights` class: lines 322-425
  - `Temperature` class: lines 468-593
  - `Fans` class: lines 594-722
  - `Hotend` class: lines 2433-2483
  - `HotendRack` class: lines 2484-2563
  - `Speed` class: lines 3164-3195
  - `Info._nozzle_type_name` static method: lines 2407-2430 (used by `Hotend.type_name`)
  - `Extruder.active_nozzle_index`, `Extruder.active_nozzle_diameter`/`active_nozzle_type` properties: lines ~2348-2363 (referenced for context on active-nozzle resolution, not documented in full here — out of scope for this page)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`
  - `FansEnum` IntEnum: lines 71-77
  - `TempEnum` IntEnum: lines 79-82
  - `SPEED_PROFILE` dict: lines 192-197
  - `Features` IntEnum (referenced for `CHAMBER_LIGHT_2`, `HEATBED_LIGHT`, `SECONDARY_AUX_FAN`, `HOTEND_RACK`, `ACTIVE_CHAMBER_HEATER` flags): lines 40-68
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/utils.py`
  - `fan_percentage()`: lines 41-55
  - `fan_percentage_to_gcode()`: lines 58-73
  - `set_temperature_to_gcode()`: lines 76-95
  - `get_speed_name()`: lines 121-123
- `references/OpenBambuAPI/mqtt.md` lines 137-394 (top-level scalar field enumeration, including the four fan-speed fields and `fan_gear`).
- `references/bambulabs_api/bambulabs_api/mqtt_client.py` lines 670-704 (`get_fan_gear`/`get_part_fan_speed`/`get_aux_fan_speed`/`get_chamber_fan_speed`), lines 452-465 (`get_light_state`), lines 997-1057 (temperature getters), lines 1059-1103 (`nozzle_diameter`/`nozzle_type`).
- `references/bambulabs_api/bambulabs_api/printer_info.py` lines 62-75 (`NozzleType` enum).

Test/mock JSON payloads used to verify and illustrate example values:
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/P1P.json` (legacy flat temperature fields, single chamber light, `spd_lvl`/`spd_mag`)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/H2D.json` (new-firmware packed `device.bed`/`device.ctc`/`device.extruder` temperature fields, dual light nodes incl. `chamber_light2`/`work_light`, `device.airduct.parts`)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/MOCK-A1.json` (legacy temperature fields, single chamber light)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/MOCK-P2S.json` (fan raw-value → percentage example: `cooling_fan_speed = 10` → 70%, `heatbreak_fan_speed = 15` → 100% — the fixture this page's fan-speed-conflict callout cites as primary evidence)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/MOCK-H2D.json` (packed temperature fields, dual nozzle targets, `big_fan2_speed` example)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/MOCK-X2D.json` (`device.airduct.parts[]` entry with `id == 160`, i.e. secondary auxiliary fan already reported as a 0-100 percentage in `state`)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/MOCK-H2C.json` (Vortek hotend rack: `device.nozzle.exist`/`info[]` with slot IDs ≥16, `device.holder.pos`/`stat`, per-slot filament color/ID)

See also [`overview.md`](./overview.md) for the full `Device` composition map, [`device-and-system.md`](./device-and-system.md), [`print-job.md`](./print-job.md), [`ams.md`](./ams.md), [`camera-images.md`](./camera-images.md), and [`hms-and-errors.md`](./hms-and-errors.md).
