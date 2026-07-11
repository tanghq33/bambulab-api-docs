# Filament Catalog and AMS Convenience Model

This page documents the filament/material catalog and the Automated
Material System (AMS) convenience data model implemented by the
`bambulabs_api` Python client library (PyPI package `bambulabs_api`,
submodule pinned at tag `2.6.6`, commit `5bd1e84a`). These types model the
filament presets Bambu Studio / Bambu Handy ship with, and the raw
per-spool state reported by an AMS unit over the local MQTT connection.

This content is entirely unique to `bambulabs_api` — neither `ha-bambulab`
nor `OpenBambuAPI`'s documentation set has a comparable static material
database or these convenience wrapper classes — so it is carried forward
essentially unchanged (re-homed and re-linked) rather than merged with
anything.

**Division of labor with the raw AMS wire-schema page**: for the raw AMS
wire schema as it appears in MQTT payloads (`AMSList`/`AMSInstance`/
`AMSTray` and their fields), see
[`../local-mqtt/state-schema/ams.md`](../local-mqtt/state-schema/ams.md).
That page documents the raw wire schema; *this* page is the adjacent
static-material-database-plus-convenience-wrapper layer built on top of it
by `bambulabs_api`. The two are complementary, not overlapping — this page
does not restate that wire schema, and that page does not restate this
static catalog.

## `AMSFilamentSettings`

A frozen (immutable) dataclass that captures the four values needed to
identify and drive a filament preset. It is the value-tuple used to build
every `Filament` enum member, and is also reconstructed at runtime from a
live `FilamentTray` to look up which preset a physically-loaded spool
matches.

| Field | Type | Meaning |
|---|---|---|
| `tray_info_idx` | `str` | Bambu's internal material code for the preset, e.g. `"GFL00"`. Encodes brand/material family and a variant number (see below). |
| `nozzle_temp_min` | `int` | Minimum recommended nozzle temperature (°C) for this filament. |
| `nozzle_temp_max` | `int` | Maximum recommended nozzle temperature (°C) for this filament. |
| `tray_type` | `str` | Short material-family label used by the printer/AMS UI, e.g. `"PLA"`, `"PETG"`, `"Support"`. |

Being `frozen=True`, instances are hashable and immutable — required for
`Filament` to combine it with `Enum` (enum member values must be hashable
for lookup via `Filament(value)`).

## `Filament` enum

`Filament` is declared as `class Filament(AMSFilamentSettings, Enum)` — a
combined dataclass+Enum. Each member's value is a 4-tuple matching the
`AMSFilamentSettings` field order (`tray_info_idx, nozzle_temp_min,
nozzle_temp_max, tray_type`), so `Filament.BAMBU_PLA_Basic.tray_info_idx`,
`.nozzle_temp_min`, etc. are accessible directly on the member.

This is effectively Bambu's material database as known to this library:
50 members, covering first-party "BAMBU_*" presets (including AMS-specific
and Bambu-branded filaments), a few third-party Polymaker presets
(`POLYLITE_PLA`, `POLYTERRA_PLA`), support materials, and 10 generic
catch-all presets (plain `ABS`, `ASA`, `PA`, `PA_CF`, `PC`, `PETG`, `PLA`,
`PLA_CF`, `PVA`, `TPU`) used when a slicer/AMS reports a material that
doesn't match a known Bambu SKU.

Full member table, in source declaration order:

| Member | `tray_info_idx` | `nozzle_temp_min` | `nozzle_temp_max` | `tray_type` |
|---|---|---|---|---|
| `POLYLITE_PLA` | `GFL00` | 190 | 250 | `PLA` |
| `POLYTERRA_PLA` | `GFL01` | 190 | 250 | `PLA` |
| `BAMBU_ABS` | `GFB00` | 240 | 270 | `ABS` |
| `BAMBU_PA_CF` | `GFN03` | 270 | 300 | `PA-CF` |
| `BAMBU_PC` | `GFC00` | 260 | 280 | `PC` |
| `BAMBU_PLA_Basic` | `GFA00` | 190 | 250 | `PLA` |
| `BAMBU_PLA_Matte` | `GFA01` | 190 | 250 | `PLA` |
| `SUPPORT_G` | `GFS01` | 190 | 250 | `PA-S` |
| `SUPPORT_W` | `GFS00` | 190 | 250 | `PLA-S` |
| `BAMBU_TPU_95A` | `GFU01` | 200 | 250 | `TPU` |
| `BAMBU_ASA_AERO` | `GFB02` | 240 | 280 | `ASA` |
| `BAMBU_PLA_METAL` | `GFA02` | 190 | 230 | `PLA` |
| `BAMBU_PETG_TRANSLUCENT` | `GFG01` | 230 | 260 | `PETG` |
| `BAMBU_PLA_MARBLE` | `GFA07` | 190 | 230 | `PLA` |
| `BAMBU_PLA_WOOD` | `GFA16` | 190 | 240 | `PLA` |
| `BAMBU_PLA_SILK_PLUS` | `GFA06` | 210 | 240 | `PLA` |
| `BAMBU_PETG_HF` | `GFG02` | 230 | 260 | `PETG` |
| `BAMBU_TPU_FOR_AMS` | `GFU02` | 230 | 230 | `TPU` |
| `BAMBU_SUPPORT_FOR_ABS` | `GFS06` | 190 | 220 | `Support` |
| `BAMBU_PC_FR` | `GFC01` | 260 | 280 | `PC` |
| `BAMBU_PLA_GALAXY` | `GFA15` | 190 | 230 | `PLA` |
| `BAMBU_PA6_GF` | `GFN08` | 260 | 290 | `PA6` |
| `BAMBU_PLA_AERO` | `GFA11` | 220 | 260 | `PLA` |
| `BAMBU_ASA_CF` | `GFB51` | 250 | 280 | `ASA` |
| `BAMBU_PETG_CF` | `GFG50` | 240 | 270 | `PETG` |
| `BAMBU_SUPPORT_FOR_PA_PET` | `GFS03` | 280 | 300 | `Support` |
| `BAMBU_PLA_SPARKLE` | `GFA08` | 190 | 230 | `PLA` |
| `BAMBU_ABS_GF` | `GFB50` | 240 | 270 | `ABS` |
| `BAMBU_PAHT_CF` | `GFN04` | 260 | 290 | `PAHT` |
| `BAMBU_PLA_BASIC` | `GFA00` | 190 | 230 | `PLA` |
| `BAMBU_PLA_MATTE` | `GFA01` | 190 | 230 | `PLA` |
| `BAMBU_PA6_CF` | `GFN05` | 260 | 290 | `PA6` |
| `BAMBU_PLA_SILK` | `GFA05` | 210 | 230 | `PLA` |
| `BAMBU_PVA` | `GFS04` | 220 | 250 | `PVA` |
| `BAMBU_PLA_CF` | `GFA50` | 210 | 240 | `PLA` |
| `BAMBU_SUPPORT_FOR_PLA_PETG` | `GFS05` | 190 | 220 | `Support` |
| `BAMBU_TPU_95A_HF` | `GFU00` | 230 | 230 | `TPU` |
| `BAMBU_PPA_CF` | `GFN06` | 280 | 310 | `PPA` |
| `BAMBU_ASA` | `GFB01` | 240 | 270 | `ASA` |
| `BAMBU_PLA_GLOW` | `GFA12` | 190 | 230 | `PLA` |
| `ABS` | `GFB99` | 240 | 270 | `ABS` |
| `ASA` | `GFB98` | 240 | 270 | `ASA` |
| `PA` | `GFN99` | 270 | 300 | `PA` |
| `PA_CF` | `GFN98` | 270 | 300 | `PA` |
| `PC` | `GFC99` | 260 | 280 | `PC` |
| `PETG` | `GFG99` | 220 | 260 | `PETG` |
| `PLA` | `GFL99` | 190 | 250 | `PLA` |
| `PLA_CF` | `GFL98` | 190 | 250 | `PLA` |
| `PVA` | `GFS99` | 190 | 250 | `PVA` |
| `TPU` | `GFU99` | 200 | 250 | `TPU` |

Notes on the table:

- Several members share the same `tray_info_idx` (e.g. `BAMBU_PLA_Basic`
  and `BAMBU_PLA_BASIC` both use `GFA00`; `BAMBU_PLA_Matte` /
  `BAMBU_PLA_MATTE` both use `GFA01`). They remain **distinct** enum
  members (not aliases of one another) because Python enum aliasing is
  keyed on the full value — and these pairs differ in `nozzle_temp_max`
  (250 vs. 230). This looks like the upstream Bambu preset data evolved
  over time (the same material code re-issued with a tightened temperature
  range) and the library kept both historical variants under
  differently-cased names.
- The 10 generic members (`ABS`, `ASA`, `PA`, `PA_CF`, `PC`, `PETG`, `PLA`,
  `PLA_CF`, `PVA`, `TPU`) all use `tray_info_idx` values ending in `98`/`99`
  — a convention distinguishing them from the numbered first-party Bambu
  codes.
- `nozzle_temp_min == nozzle_temp_max` for the two TPU-for-AMS variants
  (`BAMBU_TPU_FOR_AMS`, `BAMBU_TPU_95A_HF`, both 230/230), i.e. those
  presets specify a single fixed print temperature rather than a range.

### `_missing_` fallback lookup

`Filament` overrides `Enum._missing_`, which Python calls automatically
when `Filament(value)` is invoked with a value that doesn't match any
member's value tuple. Behavior:

- If `value` is a `str`, it iterates all members and returns the first one
  whose **member name** (not value) equals `value`. This lets callers do
  `Filament("BAMBU_PLA_Basic")` (by enum name) as an alternative to
  constructing the full 4-tuple.
- If no match is found (or `value` isn't a `str`), it raises
  `ValueError(f"Filament {value} not found")`.

This is a pure name-based fallback — it does not fuzzy-match on
`tray_info_idx` or `tray_type` alone; an unrecognized `tray_info_idx` value
(e.g. a brand-new Bambu SKU not yet in this table) will fail lookup unless
the full tuple matches an existing member exactly, or the string passed
happens to equal an existing member's name.

## `FilamentTray`

A (non-frozen) dataclass modeling the raw per-spool/per-slot state as
reported by an AMS unit (or the printer's external-spool slot) over MQTT.
This is the live, mutable counterpart to the static `Filament` presets —
its fields come directly off the wire and may include values that don't
correspond to any known `Filament` member (e.g. user-calibrated custom
filament).

| Field | Type | Meaning |
|---|---|---|
| `k` | `float` | K-factor (pressure advance / flow) value calibrated for this filament. |
| `n` | `int` | The "n" value; per the tray schema this is a companion parameter to `k` (flow dynamics calibration), not otherwise elaborated in-source. |
| `tag_uid` | `str` | UID of the RFID tag on the spool (for genuine Bambu spools read by the AMS's RFID reader), or a placeholder for non-tagged spools. |
| `tray_id_name` | `str` | Human/internal name identifying the tray slot. |
| `tray_info_idx` | `str` | Material code, same domain as `AMSFilamentSettings.tray_info_idx` (e.g. `"GFA00"`). |
| `tray_type` | `str` | Material-family label, e.g. `"PLA"`. |
| `tray_sub_brands` | `str` | Sub-brand/variant label of the filament. |
| `tray_color` | `str` | Filament color, typically an 8-hex-digit RGBA string as reported by AMS/MQTT. |
| `tray_weight` | `str` | Spool weight (grams), reported as a string. |
| `tray_diameter` | `str` | Filament diameter (mm), reported as a string. |
| `tray_temp` | `str` | Tray/filament print temperature, reported as a string. |
| `tray_time` | `str` | Tray-related time value (e.g. drying/production time), reported as a string. |
| `bed_temp_type` | `str` | Identifier for which bed-temperature profile/type applies. |
| `bed_temp` | `str` | Recommended bed temperature, reported as a string. |
| `nozzle_temp_max` | `int` | Maximum nozzle temperature for this specific tray's filament. |
| `nozzle_temp_min` | `int` | Minimum nozzle temperature for this specific tray's filament. |
| `xcam_info` | `str` | Opaque XCam-related metadata string reported by the printer/AMS. |
| `tray_uuid` | `str` | UUID uniquely identifying this tray/spool instance. |
| `cols` | `list[str] \| None` | Optional list of color strings (default `None`) — used for multi-color spools where a single `tray_color` isn't sufficient. |

Notice that several fields that are numeric in `AMSFilamentSettings`
(`nozzle_temp_min`/`nozzle_temp_max`) stay typed as `int` here too, but most
of the rest of the tray's physical/temperature attributes (`tray_weight`,
`tray_diameter`, `tray_temp`, `tray_time`, `bed_temp`, etc.) are kept as raw
`str` — i.e. no numeric coercion/validation is performed by this dataclass;
values are stored exactly as received off MQTT.

### `keys()`

A cached (`@cache`) static method returning the `set[str]` of all
`FilamentTray` dataclass field names, computed via
`dataclasses.fields(FilamentTray)`. Used internally by `from_dict` as an
allow-list.

### `from_dict(d)`

Static factory method: filters the incoming dict `d` down to only the keys
that are valid `FilamentTray` field names (via `keys()`), then constructs
`FilamentTray(**d)` from the filtered dict.

**Extra/unknown keys in the input dict are silently dropped** — no error,
no warning. This makes the constructor tolerant of MQTT payloads that carry
additional vendor/firmware-specific fields not modeled by this dataclass;
those fields are simply discarded rather than causing a `TypeError` from an
unexpected keyword argument. Conversely, if the input dict is missing a
required field, `FilamentTray(**d)` will raise a `TypeError` for the
missing positional/keyword argument (dataclass fields have no defaults
except `cols`).

### `filament` (cached property)

A `functools.cached_property` that resolves the tray's live filament values
back into a static `Filament` preset:

1. Builds an `AMSFilamentSettings(self.tray_info_idx, self.nozzle_temp_min, self.nozzle_temp_max, self.tray_type)` from the tray's own current field values.
2. Passes that into `Filament(...)`, which either matches an existing
   member's value tuple exactly, or falls through to `_missing_` (string
   fallback — which won't apply here since the value passed is an
   `AMSFilamentSettings` instance, not a `str` — so a tray whose exact
   4-tuple doesn't match any catalog member raises `ValueError`).
3. Being a `cached_property`, the lookup is performed once per
   `FilamentTray` instance and memoized; if the tray's underlying fields
   are mutated after first access, `.filament` will **not** be recomputed
   (stale cache) unless the cache is manually invalidated (e.g.
   `del tray.filament`).

## `AMSHub`

A thin dict-like container aggregating multiple `AMS` units by integer AMS
id (a printer with multiple AMS units connected via AMS-HUB/AMS Multi-Color
hardware reports several independent AMS unit states).

| Member | Behavior |
|---|---|
| `ams_hub` | `dict[int, AMS]`, initialized empty. |
| `parse_list(ams_dict)` | Takes a `list[dict]` (as decoded from the MQTT `ams` payload's list of AMS units). For each entry, reads `id`; if truthy, converts to `int` and constructs `AMS(**entry)`, storing it at `ams_hub[id]`. Entries with a falsy/missing `id` (e.g. `0`, `None`, or absent) are silently skipped — note `id=0` would also be skipped since it's falsy in the `if id:` check, a possible edge-case quirk. |
| `__getitem__(ind)` | Returns `ams_hub[ind]`; raises `KeyError` if not present. |
| `__setitem__(ind, item)` | Sets `ams_hub[ind] = item`. |

## `AMS`

Represents a single physical AMS (Automated Material System) unit and its 4
filament tray slots.

**Constructor**: `AMS(humidity: int, temperature: float, **kwargs)`

- `humidity` and `temperature` are required positional/keyword args, stored
  directly as `self.humidity` / `self.temperature` (ambient humidity and
  temperature reported by the AMS's onboard sensor).
- `self.filament_trays: dict[int, FilamentTray]` initialized empty.
- `**kwargs` absorbs any other fields present in the source MQTT dict (e.g.
  `id`, which `AMSHub.parse_list` includes when it does `AMS(**a)`, since
  `AMS.__init__` doesn't declare an explicit `id` parameter but accepts it
  via `**kwargs`).
- If `"tray"` is present in `kwargs`, it's passed to
  `self.process_trays(...)` to populate `filament_trays` immediately at
  construction time.

| Method | Behavior |
|---|---|
| `process_trays(trays)` | Iterates a `list[dict]` (the AMS's 4 tray slot payloads). For each, reads `id` and `n`; if `id` is truthy **and** `n` is not `None`, converts `id` to `int` and stores `filament_trays[id] = FilamentTray.from_dict(t)`. Trays missing/falsy `id` or missing `n` are skipped — this is how the library detects an **empty tray slot** (no spool loaded reports no usable `id`/`n`), leaving that slot absent from `filament_trays` rather than storing an empty/placeholder `FilamentTray`. |
| `set_filament_tray(filament_tray, tray_index)` | Directly sets/overwrites `filament_trays[tray_index] = filament_tray`. |
| `get_filament_tray(tray_index)` | Returns `filament_trays.get(tray_index)` — `None` if the slot has no tray (rather than raising `KeyError`). |
| `__getitem__(index)` | Returns `filament_trays[index]`; raises `KeyError` if absent (contrast with `get_filament_tray`, which returns `None`). |
| `__setitem__(index, filament_tray)` | Sets `filament_trays[index] = filament_tray`. |

## Source

- `docs/bambulabs_api/filament-and-ams.md` — carried forward in full (no
  merge needed; unique to `bambulabs_api`).
- `references/bambulabs_api/bambulabs_api/filament_info.py` (full file, 243
  lines) — `AMSFilamentSettings` (lines 9–27), `Filament` (lines 30–150,
  including `_missing_` classmethod at lines 143–150), `FilamentTray`
  (lines 153–243, including `keys()` at 200–209, `from_dict()` at 211–226,
  `filament` cached property at 228–243).
- `references/bambulabs_api/bambulabs_api/ams.py` (full file, 81 lines) —
  `AMSHub` (lines 7–22), `AMS` (lines 25–81, including `process_trays` at
  41–47, `set_filament_tray`/`get_filament_tray` at 49–75,
  `__getitem__`/`__setitem__` at 77–81).
