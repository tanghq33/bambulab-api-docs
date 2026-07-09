# AMS (Automatic Material System) Fields in MQTT State

This page documents the fields `pybambu` extracts from the MQTT state payload's `ams` block (and the sibling `vt_tray`/`vir_slot` block used for non-AMS "external spool" holders), and the model classes it builds from them: `AMSList`, `AMSInstance`, `AMSTray`, `ExternalSpool`, and the standalone `FilamentInfo` helper used to resolve custom filament names. It covers multi-AMS-unit addressing, per-tray filament/RFID fields, AMS-unit humidity/drying fields (including the AMS 2 Pro / AMS HT drying variants), and the external-spool (non-AMS single-spool) fields.

## Wire format overview

An AMS-equipped printer reports AMS state under the `ams` key of the `print` payload:

```json
"ams": {
  "ams": [
    {
      "id": "0",
      "humidity": "5",
      "humidity_raw": "8",
      "temp": "26.2",
      "dry_time": 0,
      "tray": [ { "id": "0", "state": 11, "tray_type": "PLA", "tray_color": "000000FF", "...": "..." }, "... up to 4 entries ..." ]
    }
  ],
  "tray_now": "255"
}
```

- `ams.ams` is a **list** of AMS *unit* objects (one per physically connected AMS/AMS Lite/AMS 2 Pro/AMS HT device), each keyed by a small integer `id`.
- Each unit's `tray` is a list of **tray/slot** objects, keyed by `id` — 4 entries for a standard AMS/AMS Lite/AMS 2 Pro unit, 1 entry for an AMS HT unit (which is a single, larger, humidity-controlled slot).
- Non-AMS "external spool" filament (fed directly into the extruder rather than through an AMS unit) is reported separately, under `vt_tray` (single-nozzle printers, legacy shape) or `vir_slot` (dual-nozzle H2-series printers, a list of up to two slots) — **not** inside the `ams` block at all. These use the identical per-tray field shape as an AMS `tray` entry, so `ExternalSpool` subclasses `AMSTray` and reuses its parser.
- Firmware/module identity for each AMS unit (serial number, hardware/software version, and which physical model it is) arrives on a separate channel — the `module` list inside `info`/`get_version` responses — not the `print.ams` payload. `AMSList.info_update()` parses that list; `AMSList.print_update()` parses the live `print.ams` values.

The `module` entries that identify an AMS unit look like `{"name": "ams/0", "hw_ver": "AMS08", "sn": "<SERIAL>", "sw_ver": "00.00.05.96", ...}`. The `name` prefix determines both the unit's `model` string and its index:

| `name` prefix | Resulting `model` | Index parsed from |
|---|---|---|
| `ams/{n}` | `"AMS"` | text after `ams/` |
| `ams_f1/{n}` | `"AMS Lite"` | text after `ams_f1/` |
| `n3f/{n}` | `"AMS 2 Pro"` | text after `n3f/` |
| `n3s/{n}` | `"AMS HT"` | text after `n3s/` |

Observed in test fixtures: a printer with two standard AMS units, one AMS 2 Pro, and one AMS HT reports modules named `ams/0`, `ams/1`, `n3f/2`, `n3s/128` — i.e. AMS HT units are numbered starting at index **128** (`0x80`), while standard AMS/AMS Lite/AMS 2 Pro units are numbered sequentially from 0. `AMSInstance.__init__` uses this boundary directly: `index >= 128` builds a single-tray unit (AMS HT), anything else builds a 4-tray unit.

## Multi-AMS-unit addressing (which tray is "active")

Because a printer can have several AMS units, each with several trays, plus up to two external-spool slots, the state schema needs a way to say "this is the tray currently feeding the nozzle." `AMSList` computes this from two possible wire encodings, per (dual-)nozzle:

**New encoding** (`print.device.extruder.info[].snow`, used by dual-nozzle H2-series machines) — one entry per nozzle (`id` 0 or 1):
- `ams_index = snow >> 8`
- `tray_index = snow & 0x3`

**Legacy encoding** (`print.ams.tray_now`, a single flat integer, always nozzle 0):
- `255` → nothing active (`ams_index = 255`, `tray_index = 255`)
- `254` → external spool active (`ams_index = 255`, `tray_index = 0`)
- `>= 80` → an AMS HT is active; `ams_index = tray_now` directly (AMS HT unit indices are already absolute, 128–135), `tray_index = 0`
- otherwise → a standard AMS/AMS Lite/AMS 2 Pro unit; `ams_index = tray_now >> 2`, `tray_index = tray_now & 0x3` (i.e. `tray_now` packs 4 trays per unit: unit 0 = values 0–3, unit 1 = values 4–7, …)

`AMSList` keeps a small dict of these per-nozzle indices (`_nozzle_ams_index`, `_nozzle_tray_index`, keyed `{0, 1, 15}` — `15` covers tool-changer/hybrid configurations with no dedicated AMS-feeding nozzle) and exposes them via the `active_ams_index`/`active_tray_index` properties, which look the current value up by `Device.extruder.active_nozzle_index`.

The resolved `active_tray` property then dereferences to an actual tray object:

| `active_ams_index` | Resolves to |
|---|---|
| `255` | `Device.external_spool[0]` (or `None` if `active_tray_index == 255`, i.e. truly nothing loaded) |
| `254` | `Device.external_spool[1]` (second nozzle's external spool, dual-nozzle printers) |
| any other value present in `AMSList.data` | `AMSList.data[active_ams_index].tray[active_tray_index]` |
| any other value not yet known | `None` |

After every `print_update`, `AMSList` walks all known units/trays and sets each `AMSInstance._active` / `AMSTray._active` flag by comparing its own index against the resolved active indices above — this is how the `active` boolean surfaced on every unit and tray is derived; it is not read directly off the wire.

## `AMSInstance`

Represents one physical AMS/AMS Lite/AMS 2 Pro/AMS HT unit. Built by `AMSList` (one instance per unit `id` seen, created lazily the first time either version info or print data for that index arrives).

| Field / property | Type | JSON key(s) | Meaning | Example |
|---|---|---|---|---|
| `model` | `str` | derived from `info.module[].name` prefix | `"AMS"`, `"AMS Lite"`, `"AMS 2 Pro"`, `"AMS HT"`, or `"Unknown"` if only print data (not version info) has been seen yet. | `"AMS 2 Pro"` |
| `tray` | `list[AMSTray]` | `ams.ams[].tray[]` | The unit's tray/slot objects — 4 entries (`AMS`/`AMS Lite`/`AMS 2 Pro`) or 1 entry (`AMS HT`, since `index >= 128`), sized at construction time. | 4-element list |
| `_active` / `active` (property) | `bool` | *(derived)* | `True` when this unit's index equals `AMSList.active_ams_index` for the currently active nozzle — i.e. this is the unit currently feeding filament. | `true` |
| `serial` | `str` | `info.module[].sn` | AMS unit's own serial number (distinct from the printer's serial). | `"AC1234567890"` |
| `sw_version` | `str` | `info.module[].sw_ver` | AMS firmware version. | `"00.00.05.96"` |
| `hw_version` | `str` | `info.module[].hw_ver` | AMS hardware revision string. | `"AMS08"` |
| `index` | `int` | `info.module[].name` (suffix) / `ams.ams[].id` | The unit's index — 0-based sequential for AMS/AMS Lite/AMS 2 Pro, 128+ for AMS HT. Used as the key into `AMSList.data`. | `0`, `128` |
| `humidity_index` | `int` | `ams.ams[].humidity` | Coarse humidity level, **1 (wettest) – 5 (driest)** as sent by the printer. Values outside 1–5 are rejected as bogus (can happen while the AMS is powering on) and the previous value is kept. Note: Home Assistant's own sensor definitions invert this (`6 - humidity_index`) to match the Bambu Handy/Studio convention of 1=dry/5=wet — the *raw* field stored here is still the printer's native 1=wet/5=dry scale. | `5` |
| `humidity` | `int` | `ams.ams[].humidity_raw` | Fine-grained relative humidity, **percent**. Values outside 1–100 are rejected as bogus. | `8` (%) |
| `temperature` | `int` | `ams.ams[].temp` | Current internal temperature of the AMS unit, °C (parsed as float, stored truncated to the dataclass's declared `int` type — see note below). Values outside 0–100 are rejected as bogus. | `26` (from `"26.2"`) |
| `remaining_drying_time` | `int` | `ams.ams[].dry_time` | Minutes remaining in an active drying cycle; `0` when not drying. Only meaningful/surfaced for `AMS 2 Pro` / `AMS HT` models (gated by `Features.AMS_DRYING`). | `583` |
| `drying_temperature` | `int` | `ams.ams[].dry_setting.dry_temperature` | Target drying temperature, °C, for an active/configured drying cycle. Negative sentinel values (e.g. `-1`, meaning "not set") are clamped to `0`. Only present on `AMS 2 Pro`/`AMS HT`-capable payloads (`dry_setting` object). | `55` |
| `drying_duration` | `int` | `ams.ams[].dry_setting.dry_duration` | Configured/target drying duration, hours. Negative sentinels clamped to `0`. | `8` |
| `drying_filament` | `str` | `ams.ams[].dry_setting.dry_filament` | Filament type string the drying profile was set up for. | `"PLA"` |

Notes:
- `temperature` is declared as `int` in the dataclass but is actually assigned a Python `float` (`float(ams['temp'])`) at runtime — `pybambu`'s dataclass type hints are not strictly enforced; the field can hold a fractional value (e.g. `26.2`) in practice even though its annotation says `int`.
- The `dry_setting` sub-object (`dry_temperature`/`dry_duration`/`dry_filament`) was only observed, in the vendored test fixtures, on AMS 2 Pro / AMS HT-capable devices (e.g. `MOCK-X2D.json`); standard AMS/AMS Lite units either omit it or send an empty object, in which case these three fields keep their previous values.
- `humidity_index` and `humidity` are two independently-reported humidity readings — a coarse 1–5 "dot" level (`humidity`, native printer scale) and a fine percentage (`humidity_raw`) — both gated behind `Features.AMS_HUMIDITY` for display purposes.

## `AMSList`

The top-level container for all AMS units, owned by `Device.ams`. Not itself keyed to a single JSON path — it aggregates both the `info.module[]` (identity) and `print.ams` (live values) payloads described above.

| Field / property | Type | JSON source | Meaning | Example |
|---|---|---|---|---|
| `data` | `dict[int, AMSInstance]` | *(aggregated)* | All known AMS units, keyed by unit index (`0`, `1`, …, or `128`+ for AMS HT). Entries are created lazily — either the first time a `module` version-info entry or a `print.ams.ams[]` entry for that index is seen. | `{0: <AMSInstance>, 1: <AMSInstance>}` |
| `active_ams_index` (property) | `int` | derived, see addressing section above | Index of the AMS unit (or `255`/`254` sentinel for external spool, or `255` for "none") currently feeding the *active* nozzle. | `0` |
| `active_tray_index` (property) | `int` | derived | Tray slot index (0–3, or 0 for external spool / AMS HT, or `255` for "none") within the active unit. | `2` |
| `active_tray` (property) | `AMSTray \| ExternalSpool \| None` | derived | The resolved tray object currently feeding filament, per the table in the addressing section above. `None` if nothing is loaded/active. | `<AMSTray>` |
| `_nozzle_tray_index` / `_nozzle_ams_index` | `dict` | derived from `tray_now` or `device.extruder.info[].snow` | Internal per-nozzle-id (`0`, `1`, `15`) lookup tables backing the two properties above. Not surfaced directly. | `{0: 0, 1: 0, 15: 0}` |
| `_first_initialization_done` | `bool` | *(internal)* | Tracks whether the module list has been processed at least once, purely to force a "data changed" signal on first load even if the module list happens to be empty. | `false` |

Behavioral notes:
- `info_update(data)` processes `data.get("module", [])` — the AMS identity list described above — creating/updating `AMSInstance` entries' `model`/`serial`/`sw_version`/`hw_version`. Module entries with an empty serial number (`sn == ""`) are skipped, since Home Assistant device identity requires a non-empty serial.
- `print_update(data)` processes `data.get("ams", {})` — the live per-unit humidity/temperature/drying/tray values — plus the `tray_now` / `extruder.info[].snow` active-tray addressing described above. It creates a placeholder `AMSInstance(client, "Unknown", index)` if print data for an unrecognized unit index arrives before its identity info does.
- After processing, it re-derives every unit's and tray's `active` flag (see addressing section).

## `AMSTray`

Represents one physical filament slot — either inside an AMS unit (4 per standard unit, 1 per AMS HT unit) or, via the `ExternalSpool` subclass below, a non-AMS spool holder. Constructed with all fields defaulted to an "empty slot" state; populated/reset on each `print_update(data)` call with the tray's `ams.ams[].tray[]` entry.

| Field / property | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `empty` | `bool` | *(derived from `state`)* | `True` when no spool is loaded in this slot (or metadata hasn't been read yet). Reset to `True`/tray fields cleared whenever the tray transitions to an unloaded state. | `false` |
| `state` | `int` | `tray.state` | Raw tray state bitfield (or legacy 0–3 scalar). See "Tray state decoding" below. Defaults to `8` (`STEADY`, no spool) before any data arrives. | `11` |
| `idx` | `str` | `tray.tray_info_idx` | Bambu filament-profile ID ("filament code"), used to look up a human-readable name/color/temperature preset in `filaments.json` / a custom-filament dict. `""` when unknown/empty. | `"GFA01"` (Bambu PLA Matte) |
| `name` | `str` | *(derived)* | Human-readable filament name, resolved from `idx` via the filament database (falling back to `type`, or to the literal `"?"` sentinel — `UNKNOWN_TRAY_LABEL` — if a spool is loaded but unidentifiable, or `"Empty"` if the slot is empty). | `"Bambu PLA Matte"` |
| `type` | `str` | `tray.tray_type` | Filament material family string as reported by the printer/RFID. | `"PLA"` |
| `sub_brands` | `str` | `tray.tray_sub_brands` | Sub-brand/variant string (e.g. distinguishing "PLA Matte" from plain "PLA" within the same base material). | `"PLA Matte"` |
| `color` | `str` | `tray.tray_color` | Primary filament color, **`RRGGBBAA` hex** (8 hex chars, alpha last). Defaults to `"00000000"` when empty. | `"000000FF"` (opaque black) |
| `nozzle_temp_min` | `int` | `tray.nozzle_temp_min` | Manufacturer-recommended minimum nozzle temperature for this filament, °C. | `190` |
| `nozzle_temp_max` | `int` | `tray.nozzle_temp_max` | Manufacturer-recommended maximum nozzle temperature for this filament, °C. | `230` |
| `_remain` / `remain` (property) | `int` | `tray.remain` | Estimated remaining filament, **percent** (0–100), or `-1` if unknown/unsupported (see `remain_enabled` below). | `93` |
| `remain_enabled` (property) | `bool` | *(derived)* | `True` only when the printer supports `Features.AMS_FILAMENT_REMAINING` **and** `HomeFlag.ams_calibrate_remaining` is set — i.e. the AMS has been through a filament-remaining calibration. When `False`, `remain` should be treated as not meaningful even if it holds a raw wire value. | `true` |
| `k` | `float` | `tray.k` | Pressure-advance / flow-dynamics "K" calibration coefficient read off the spool's RFID tag. Observed only on P1-family AMS payloads in the vendored fixtures (X1-family payloads omit `k`/`n` from the tray object entirely, presumably resolving calibration via the separate `cali_idx` mechanism instead). | `0.02` |
| `tag_uid` | `str` | `tray.tag_uid` | RFID tag UID of the spool, hex string. All-zero (`"0000000000000000"`) when no RFID tag has been read (non-Bambu spool, or generic/non-RFID filament). | `"DE6CF07300000100"` |
| `tray_uuid` | `str` | `tray.tray_uuid` | Per-spool unique ID encoded on the RFID tag (distinct from `tag_uid`, which identifies the physical tag chip). All-zero when unread. | `"5F3D8925633343C29FB9A97FA9125971"` |
| `tray_weight` | `int` | `tray.tray_weight` (as string) | Nominal spool weight in grams, as printed on the spool's RFID data (e.g. `1000` for a 1 kg spool). `"0"`/`0` when unknown. | `1000` |
| `_active` / `active` (property, settable) | `bool` | *(derived)* | `True` when this is the tray currently feeding the active nozzle — see the addressing section above. Set externally by `AMSList.print_update()`, not read directly off this tray's own JSON. | `true` |
| `cols` | `list[str]` | `tray.cols` | List of `RRGGBBAA` hex color strings — more than one entry for multi-color/gradient filament spools (e.g. "Bambu PLA Galaxy"/dual-tone spools); `color` holds the primary/first color. Empty list when the slot is empty. | `["76D9F4FF"]` |
| `ctype` | `int` | `tray.ctype` | Integer color-type flag reported alongside `cols`; not further decoded by `pybambu` beyond passing it through as-is. In observed fixtures it is `0` for ordinary single/solid-color spools. | `0` |
| `dry_temp` | `int` | `tray.tray_temp` | Per-tray drying temperature, °C. **Note:** only populated from the `tray_temp` JSON key, which is present on P1/A1-family AMS payloads; newer AMS/AMS 2 Pro/H2-series payloads instead label this field `drying_temp` in the raw JSON, which `AMSTray.print_update` does **not** read — on those devices this dataclass field stays at its default (`0`) even though the wire payload carries a non-zero `drying_temp`. (The AMS-*unit*-level `dry_setting.dry_temperature`, on `AMSInstance`, is a separate, correctly-parsed field — see above.) | `0` (typically stale/unset on newer firmware) |
| `dry_time` | `int` | `tray.tray_time` | Per-tray drying time. Same caveat as `dry_temp` above — sourced from the legacy `tray_time` key only, not the newer `drying_time` key. | `0` |
| `bed_temp` | `int` | `tray.bed_temp` | Recommended bed temperature for this filament, °C. | `0` |
| `unknown` (property) | `bool` | *(derived)* | `True` when a spool is physically loaded but its vendor/material/color could not be identified (i.e. `name == "?"`). | `false` |

### Tray state decoding

The `state` field is either a small legacy scalar (`0`–`3`) or, on newer firmware, a bitfield. `AMSTrayStateFlags` (an `IntEnum` in `const.py`) names the low-order bits:

| Flag | Value | Meaning |
|---|---|---|
| `SPOOL` | `0x01` | A spool is physically present in the slot. |
| `METADATA` | `0x02` | Filament metadata (type/color/etc.) has been read/assigned. |
| `MOTION` | `0x04` | The tray/feeder is actively in motion (loading/unloading filament). |
| `STEADY` | `0x08` | The tray has settled into a steady, non-transitional state. |
| `RFID` | `0x10` | An RFID read of the spool tag is in progress or has completed. |

`ams_tray_spool_loaded(state)` (in `utils.py`) is the single source of truth `AMSTray.print_update` uses to decide `empty`:
- If the `SPOOL` bit isn't set at all, the slot is treated as empty regardless of anything else.
- If `state <= AMS_TRAY_STATE_LEGACY_MAX` (`3`) — the older, non-bitfield protocol — the slot is loaded only when `state == 3` exactly.
- Otherwise (bitfield protocol), the slot is loaded when both `SPOOL` and `STEADY` are set — i.e. a spool is present *and* the tray has finished any in-progress motion/read, so `state == 11` (`SPOOL | METADATA | STEADY` = `0x01|0x02|0x08`) is the common "idle, loaded, ready" value seen throughout the vendored test fixtures. A tray mid-load (spool present but still in motion, e.g. `state == 7` = `SPOOL|METADATA|MOTION`) is *not* yet considered loaded.

Real captured `state` values across the vendored test fixtures include `0, 1, 2, 3, 4, 6, 7, 8, 10, 11, 27, 30, 70, 80, 90, 100, 274, 33042` — several of these (e.g. `274` = `0x112`, `33042` = `0x8112`) set high-order bits (`0x100`, `0x8000`) that are **not** named by `AMSTrayStateFlags` in this version of the codebase; `pybambu` only inspects the `SPOOL`/`STEADY` bits via `ams_tray_spool_loaded()` and otherwise stores `state` as an opaque integer.

### Tray reconstruction: `_resolve_tray_name` / `_reset_empty_slot`

Two internal helpers drive the field population above and are worth calling out because they explain *why* `name`/`type`/`sub_brands` sometimes read `"?"` (`UNKNOWN_TRAY_LABEL`):
- `_resolve_tray_name(idx, tray_type)`: if `tray_type` is empty/`"Empty"`, returns `"?"` outright (nothing loaded/identified). Otherwise, if `idx` is non-empty, looks it up via `get_filament_name(idx, custom_filaments)` (see `FilamentInfo`/`filaments.json` below); if that lookup fails (`"unknown"`/`"Empty"`), falls back to the raw `tray_type` string.
- `_reset_empty_slot()`: clears every filament-identity field (`idx`, `name→"Empty"`, `type→"Empty"`, `sub_brands`, `color→"00000000"`, temps, `_remain→-1`, RFID fields, `k`, `tray_weight`, `cols`, `ctype`, drying temps, `bed_temp`) back to their empty-slot defaults. Called whenever `ams_tray_spool_loaded(state)` is `False`.
- A `print_update(data)` payload that only carries `{"id": ..., "state": ...}` (no other keys) is treated as a **metadata-only** delta — only `state` is updated and the loaded/empty determination is re-run against the previous filament fields, without clobbering them.

## `ExternalSpool` (extends `AMSTray`)

`class ExternalSpool(AMSTray)` — represents a spool fed directly into the extruder, bypassing any AMS unit (the printer's "virtual tray" / `vt_tray` / `vir_slot`). `Device.external_spool` is a fixed 2-element list, `[ExternalSpool(client, index=0), ExternalSpool(client, index=1)]` — index `0` is the (only) external slot on single-nozzle printers, or the left/first nozzle's slot on dual-nozzle (H2-series) printers; index `1` exists only for the second nozzle on dual-nozzle printers.

It reuses essentially all of `AMSTray`'s field *storage* (`idx`, `type`, `color`, temps, `tag_uid`, `tray_uuid`, `k`, `tray_weight`, `cols`, `ctype`, drying/bed temps) but **overrides** the following behavior:

| Field / property | Overridden behavior | Notes |
|---|---|---|
| `_index` | New field (`int`), not present on `AMSTray` | Which external-spool slot this is (`0` or `1`), set at construction. |
| `empty` (property, was a plain attribute on `AMSTray`) | `True` if `_physically_empty` (no spool ever detected loaded), **or** if this slot simply isn't the currently-active one. I.e. an external spool can hold filament identity data while still reporting `empty=True` if it isn't the slot currently in use. | Backed by a new `_physically_empty` bool, settable via the `empty` setter. |
| `active` (property) | On AMS-equipped printers: `True` only when `AMSList.active_ams_index == (255 - _index)` and `active_tray_index == 0` (i.e. `_index=0` ⟺ `active_ams_index==255`, `_index=1` ⟺ `active_ams_index==254` — matching the sentinel values described in the addressing section). On printers with no AMS at all: always `True` (there's nothing else it could be). | On `AMSTray` this is a plain settable flag pushed in from outside; here it's fully computed. |
| `remain` (property) | Always `-1` | External spools have no filament-remaining sensor; `AMSTray`'s underlying `_remain` storage is bypassed entirely. |
| `remain_enabled` (property) | Always `False` | Same reasoning as `remain`. |
| `_reset_empty_slot()` | Same field-clearing behavior as `AMSTray`, plus sets `_physically_empty = True`. | |
| `_resolve_loaded_state(metadata_only)` | On a metadata-only delta, immediately resets to the empty slot. On a full update, marks `_physically_empty = False` and resolves the display name the same way `AMSTray` does — **note**: unlike `AMSTray`, `ExternalSpool` does not gate this on `ams_tray_spool_loaded(state)`/the `SPOOL`/`STEADY` bits at all; any full (non-metadata-only) payload is treated as "there is a spool here." | |
| `print_update(data)` | Looks for its own tray's data under **`vir_slot`** (a list; matches the entry whose `id == 255 - _index`) first, falling back to **`vt_tray`** (a single object, legacy single-nozzle shape) if `vir_slot` isn't present. Either way, once the right sub-object is found it is hand off to `AMSTray.print_update()` (via `super()`) to actually parse the fields — the JSON shape of a `vt_tray`/`vir_slot` entry is identical to an AMS `tray` entry. | This is the concrete link between the "external spool" wire block and all the `AMSTray` fields documented above. |

Example `vt_tray` payload (single-nozzle, legacy shape — `id` is always `"255"`):

```json
"vt_tray": {
  "id": "255", "tray_info_idx": "GFU00", "tray_type": "PLA-Support",
  "tray_color": "9B9EA0FF", "cols": ["9B9EA0FF"],
  "nozzle_temp_min": "200", "nozzle_temp_max": "250", "remain": 0
}
```

Example `vir_slot` payload (dual-nozzle H2-series — a list, one entry per nozzle's external slot, `id` `"254"`/`"255"`):

```json
"vir_slot": [
  { "id": "254", "tray_info_idx": "GFA01", "tray_type": "PLA",
    "tray_color": "76D9F4FF", "cols": ["76D9F4FF"],
    "nozzle_temp_min": "190", "nozzle_temp_max": "240", "remain": 0 }
]
```

## `FilamentInfo`

A small dataclass used only to hold **custom/user filament profiles** pulled from the Bambu Cloud "slicer settings" API (`BambuClient.slicer_settings.custom_filaments`, a `dict[str, FilamentInfo]` keyed by `filament_id`) — this is *not* parsed from the MQTT `ams`/`vt_tray` payload itself. It exists to let `get_filament_name(idx, custom_filaments)` resolve a `tray_info_idx` that isn't one of Bambu's built-in profile codes (see `filaments.json` below) to a human name, for spools loaded with a filament the user has defined/customized in Bambu Studio (e.g. a third-party filament with a saved custom profile).

| Field | Type | Source | Meaning | Example |
|---|---|---|---|---|
| `name` | `str` | Cloud API `filament.name`, truncated at `" @"` if present (strips the trailing "@Printer Nozzle" suffix Bambu Studio appends to profile names) | Human-readable filament name. | `"ELEGOO PLA Black"` (from `"ELEGOO PLA Black @Bambu Lab X1 Carbon 0.6 nozzle"`) |
| `filament_vendor` | `str` | Cloud API `filament.filament_vendor` | Vendor/brand name. | `"ELEGOO"` |
| `filament_type` | `str` | Cloud API `filament.filament_type` | Material family. | `"PLA"` |
| `filament_density` | `float` | *(hardcoded to `0`)* | Declared in the dataclass but always constructed with the literal value `0` in current `pybambu` code — the Cloud API response's density value (if any) is not actually read into this field. | `0` |
| `nozzle_temperature` | `int` | *(hardcoded to `0`)* | Same as `filament_density` — declared but always `0` in practice; superseded by the two range fields below, which *are* populated. | `0` |
| `nozzle_temperature_range_high` | `int` | Cloud API `filament.nozzle_temperature[1]` | Max recommended nozzle temp, °C. | `240` |
| `nozzle_temperature_range_low` | `int` | Cloud API `filament.nozzle_temperature[0]` | Min recommended nozzle temp, °C. | `190` |

`filament_id`/`setting_id` values look like `"P9816594"` (a Bambu Cloud-issued custom-profile ID) — distinct from Bambu's built-in `GFxxxx`-style codes used as `tray_info_idx` (see below), which is why `get_filament_name` tries the built-in `filaments.json` table first and only falls back to this custom-profile dict on a miss.

## Filament color/profile database (`filaments.json` / `extended_filaments.json`)

Two static JSON files, bundled alongside `models.py`, back the `idx` → human name/preset resolution used throughout `AMSTray`/`ExternalSpool`:

- **`filaments.json`** — a flat `{ "GFxxxx": "Human-readable name", ... }` dictionary (loaded once into `FILAMENT_NAMES` at import time) mapping Bambu's built-in filament profile codes — the same codes reported on the wire as `tray_info_idx` (e.g. `"GFA01"` → `"Bambu PLA Matte"`, `"GFB99"` → `"Generic ABS"`) — to their display names. This is the primary lookup `get_filament_name()` uses; it is what actually turns an RFID-read `tray_info_idx` into the `name` field documented under `AMSTray` above.
- **`extended_filaments.json`** — a richer catalog (`{"success": true, "data": [...]}`) of Bambu's retail filament products, each entry carrying `manufacturer_id` (matches the `GFxxxx` code), `material`/`sub_material`, temperature/bed-temperature ranges, density, and per-color `variants` (with `color_name`/`color_hex`/price). This is a superset reference database, not directly wired into the live `AMSTray` parsing path documented above — it exists for richer UI presentation (e.g. matching a `tray_color` hex value back to an official color name) elsewhere in the integration.

Neither file's contents are enumerated field-by-field here — see the files directly for the full profile/color list; this page documents only the *shape* consumers rely on.

## Fields observed on the wire but not captured by any dataclass

For completeness, several keys present in real `tray`/`vt_tray`/`vir_slot` payload objects (per the vendored test fixtures) are **not** read into any `AMSTray`/`ExternalSpool` field by the current code — they pass through the printer's MQTT stream but `pybambu` does not retain them:

| JSON key | Observed example | Notes |
|---|---|---|
| `tray_id_name` | `"A01-K1"` | An internal Bambu spool/batch identifier distinct from `tray_uuid`. |
| `tray_diameter` | `"1.75"` | Filament diameter, mm. |
| `bed_temp_type` | `"0"` | Enum distinguishing which bed-temp field/preset applies; not decoded. |
| `xcam_info` | `"A4388813E803E803CDCC4C3F"` | Opaque hex blob, presumably calibration/vision-system data for the AMS's built-in camera; not decoded. |
| `cali_idx` | `-1` | Index into a separate flow/PA calibration profile store (X1-family alternative to the P1-family inline `k`/`n` fields); not resolved further. |
| `total_len` | `330000` | Total filament length on a full spool, mm. |
| `n` | `1.4` | P1-family-only flow-dynamics exponent, paired with `k`; not stored (only `k` is). |
| `drying_temp` / `drying_time` (tray-level) | `"55"` / `"8"` | See the `dry_temp`/`dry_time` caveat under `AMSTray` above — only the legacy `tray_temp`/`tray_time` key names are actually read. |
| `dry_sf_reason` | `[]` | AMS-unit-level (sibling of `dry_setting`), reason code(s) for a drying-cycle stop/failure; not parsed into `AMSInstance`. |
| `info` (AMS-unit-level) | `"1001"` | An opaque status/version string on each `ams.ams[]` unit entry; not parsed. |
| `ams_exist_bits`, `tray_exist_bits`, `tray_is_bbl_bits`, `tray_read_done_bits`, `tray_reading_bits`, `tray_tar`, `version`, `insert_flag`, `power_on_flag` | e.g. `"1"`, `"f"` | Top-level siblings of `ams.ams[]`/`ams.tray_now` in the `ams` object; only `tray_now` (and, on newer firmware, `device.extruder.info[].snow`) is actually consumed, for active-tray addressing. The rest are visible in raw payloads but not surfaced by any model field. |

## Source

- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - `AMSInstance`: lines 2564–2600
  - `AMSList`: lines 2601–2863 (`info_update`: 2643–2714; `print_update`: 2716–2862)
  - `AMSTray`: lines 2864–3008
  - `ExternalSpool(AMSTray)`: lines 3009–3162
  - `FilamentInfo`: lines 3587–3615
  - `SlicerSettings._load_custom_filaments`: lines 3627–3648 (construction of `FilamentInfo` instances)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`
  - `AMSTrayStateFlags` (`IntEnum`): lines 321–326 (end of file)
  - `AMS_TRAY_STATE_LEGACY_MAX`, `UNKNOWN_TRAY_LABEL`: lines 316–319
  - `AMS_MODELS`, `AMS_MODELS_AND_EXTERNAL_SPOOL`, `AMS_DRYING_MODELS`: lines 213–229
  - `FILAMENT_NAMES` load: line 238
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/utils.py`
  - `get_filament_name()`: lines 104–113
  - `ams_tray_spool_loaded()`: lines 469–475
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/filaments.json`, `extended_filaments.json` — referenced for structure only, not enumerated.
- `references/ha-bambulab/custom_components/bambu_lab/definitions.py`
  - lines ~741–804 (`AMS_SENSORS`): confirms the `humidity_index` display inversion (`6 - humidity_index`) and the `Features.AMS_DRYING`/`AMS_DRYING_SETTINGS` gating for `remaining_drying_time`/`drying_temperature`/`drying_duration` on AMS 2 Pro / AMS HT only.

Example/cross-check values pulled from test fixtures under `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/`:
- `MOCK-X1CMULTIAMS.json` — multi-tray AMS unit payload shape, `state: 11` loaded-tray values, `tray_color`/`tag_uid`/`tray_uuid` examples, confirms `drying_temp`/`drying_time` (not `tray_temp`/`tray_time`) key naming on this firmware generation.
- `2AMS1-1AMS2-1AMSHT.json` — confirms multi-unit indexing (`ams/0`, `ams/1`, `n3f/2` = AMS 2 Pro, `n3s/128` = AMS HT), the AMS HT's single-tray unit shape, and an in-progress drying cycle (`dry_time: 583` on the AMS 2 Pro unit).
- `test_ams_ams2_amsht.json` — additional AMS 2 Pro / AMS HT payload cross-check.
- `MOCK-H2DEXTSPOOLACTIVE.json` — `vir_slot` (dual-nozzle) and `vt_tray` (legacy) external-spool payload shapes and field values.
- `MOCK-A1.json`, `P1P.json` — confirm the legacy `tray_temp`/`tray_time`/`k`/`n`/`cali_idx` key naming used on P1/A1-family AMS payloads.
- `MOCK-X2D.json` — confirms the `dry_setting` (`dry_temperature`/`dry_duration`/`dry_filament`) and `dry_sf_reason` AMS-unit-level fields.
