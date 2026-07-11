# AMS (Automatic Material System) Fields in MQTT State

This page documents the wire schema for the printer's AMS state — everything reported under the
`print.ams` block (plus the sibling `vt_tray`/`vir_slot` block used for non-AMS "external spool"
holders) — and the state objects built from them: the AMS list, one entry per physical unit, each
owning a set of tray/slot entries, plus the external-spool slots. It covers multi-AMS-unit
addressing, per-tray filament/RFID fields, AMS-unit humidity/drying fields (including the AMS 2 Pro
/ AMS HT drying variants), and the external-spool (non-AMS single-spool) fields.

> **Layering note.** This page is the *wire-schema* layer: the literal JSON fields the printer
> sends and how they parse. Two adjacent, higher-level concerns are documented elsewhere and only
> cross-referenced here:
> - The **built-in filament/material catalog** (the code → name lookup table used to resolve
>   `tray_info_idx` to a human-readable filament name, plus the richer retail catalog with
>   per-color variants/pricing) is documented in
>   [`../../filament-and-ams/material-catalog.md`](../../filament-and-ams/material-catalog.md).
> - A **higher-level, ergonomic AMS convenience object model** built on top of the same wire fields
>   described below is also documented in
>   [`../../filament-and-ams/material-catalog.md`](../../filament-and-ams/material-catalog.md).
>
> See also [`overview.md`](overview.md) for how this block fits into the overall `push_status`
> payload, and [`device-and-system.md`](device-and-system.md) /
> [`print-job.md`](print-job.md) for sibling state sections.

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
- Non-AMS "external spool" filament (fed directly into the extruder rather than through an AMS unit) is reported separately, under `vt_tray` (single-nozzle printers, legacy shape) or `vir_slot` (dual-nozzle H2-series printers, a list of up to two slots) — **not** inside the `ams` block at all. These use the identical per-tray field shape as an AMS `tray` entry.
- Firmware/module identity for each AMS unit (serial number, hardware/software version, and which physical model it is) arrives on a separate channel — the `module` list inside `info`/`get_version` responses — not the `print.ams` payload. Version info and live `print.ams` values are parsed independently and merged into the same unit record.

The `module` entries that identify an AMS unit look like `{"name": "ams/0", "hw_ver": "AMS08", "sn": "<SERIAL>", "sw_ver": "00.00.05.96", ...}`. The `name` prefix determines both the unit's `model` string and its index:

| `name` prefix | Resulting `model` | Index parsed from |
|---|---|---|
| `ams/{n}` | `"AMS"` | text after `ams/` |
| `ams_f1/{n}` | `"AMS Lite"` | text after `ams_f1/` |
| `n3f/{n}` | `"AMS 2 Pro"` | text after `n3f/` |
| `n3s/{n}` | `"AMS HT"` | text after `n3s/` |

A printer with two standard AMS units, one AMS 2 Pro, and one AMS HT reports modules named
`ams/0`, `ams/1`, `n3f/2`, `n3s/128` — i.e. AMS HT units are numbered starting at index **128**
(`0x80`), while standard AMS/AMS Lite/AMS 2 Pro units are numbered sequentially from 0. A unit
index `>= 128` indicates a single-tray unit (AMS HT); anything else is a 4-tray unit.

At the `print.ams` container level itself (sibling of `ams.ams[]`, `tray_now`), several additional
bitfield/status fields are visible on the wire but are largely opaque pass-through fields:
`ams_exist_bits` (which unit slots are physically present), `tray_exist_bits` (which tray slots
have a spool present), `tray_is_bbl_bits` (which trays hold genuine Bambu Lab RFID-identified
filament vs. third-party spools), `tray_read_done_bits` / `tray_reading_bits` (RFID-read
completion/in-progress bitmasks), `tray_pre` / `tray_tar` (previous / in-progress-transition tray,
encoded identically to `tray_now`), `version` (schema version for the `ams` object), `insert_flag`
/ `power_on_flag` (insertion-event / power-on-complete flags). See "Fields observed on the wire but
not captured by any dataclass" below for the full list of these unparsed pass-through fields.

## Multi-AMS-unit addressing (which tray is "active")

Because a printer can have several AMS units, each with several trays, plus up to two
external-spool slots, the state schema needs a way to say "this is the tray currently feeding the
nozzle." This is computed from two possible wire encodings, per (dual-)nozzle:

**New encoding** (`print.device.extruder.info[].snow`, used by dual-nozzle H2-series machines) — one entry per nozzle (`id` 0 or 1):
- `ams_index = snow >> 8`
- `tray_index = snow & 0x3`

**Legacy encoding** (`print.ams.tray_now`, a single flat integer, always nozzle 0):
- `255` → nothing active (`ams_index = 255`, `tray_index = 255`)
- `254` → external spool active (`ams_index = 255`, `tray_index = 0`)
- `>= 80` → an AMS HT is active; `ams_index = tray_now` directly (AMS HT unit indices are already absolute, 128–135), `tray_index = 0`
- otherwise → a standard AMS/AMS Lite/AMS 2 Pro unit; `ams_index = tray_now >> 2`, `tray_index = tray_now & 0x3` (i.e. `tray_now` packs 4 trays per unit: unit 0 = values 0–3, unit 1 = values 4–7, …)

These per-nozzle indices are keyed `{0, 1, 15}` — `15` covers tool-changer/hybrid configurations
with no dedicated AMS-feeding nozzle — and looked up by the currently active nozzle.

The resolved active tray then dereferences to an actual tray object:

| `active_ams_index` | Resolves to |
|---|---|
| `255` | External spool 0 (or nothing, if `active_tray_index == 255`, i.e. truly nothing loaded) |
| `254` | External spool 1 (second nozzle's external spool, dual-nozzle printers) |
| any other value present in the AMS unit list | that unit's `tray[active_tray_index]` |
| any other value not yet known | nothing resolved |

After every update, every unit's and tray's `active` flag is (re-)computed by comparing its own
index against the resolved active indices above — the `active` boolean surfaced on every unit and
tray is derived, not read directly off the wire.

## AMS unit

Represents one physical AMS/AMS Lite/AMS 2 Pro/AMS HT unit, created lazily the first time either
version info or print data for that index arrives.

| Field / property | Type | JSON key(s) | Meaning | Example |
|---|---|---|---|---|
| `model` | string | derived from `info.module[].name` prefix | `"AMS"`, `"AMS Lite"`, `"AMS 2 Pro"`, `"AMS HT"`, or `"Unknown"` if only print data (not version info) has been seen yet. | `"AMS 2 Pro"` |
| `tray` | array of tray objects | `ams.ams[].tray[]` | The unit's tray/slot objects — 4 entries (`AMS`/`AMS Lite`/`AMS 2 Pro`) or 1 entry (`AMS HT`, since `index >= 128`). | 4-element list |
| `active` | boolean | derived | `true` when this unit's index equals the currently active AMS index for the currently active nozzle — i.e. this is the unit currently feeding filament. | `true` |
| `serial` | string | `info.module[].sn` | AMS unit's own serial number (distinct from the printer's serial). | `"AC1234567890"` |
| `sw_version` | string | `info.module[].sw_ver` | AMS firmware version. | `"00.00.05.96"` |
| `hw_version` | string | `info.module[].hw_ver` | AMS hardware revision string. | `"AMS08"` |
| `index` | integer | `info.module[].name` (suffix) / `ams.ams[].id` | The unit's index — 0-based sequential for AMS/AMS Lite/AMS 2 Pro, 128+ for AMS HT. | `0`, `128` |
| `humidity_index` | integer | `ams.ams[].humidity` | Coarse humidity level, **1 (wettest) – 5 (driest)** as sent by the printer. Values outside 1–5 should be rejected as bogus (can happen while the AMS is powering on) and the previous value kept. Note some display layers invert this (`6 - humidity_index`) to match a 1=dry/5=wet convention — the raw field here is the printer's native 1=wet/5=dry scale. | `5` |
| `humidity` | integer | `ams.ams[].humidity_raw` | Fine-grained relative humidity, **percent**. Values outside 1–100 should be rejected as bogus. | `8` (%) |
| `temperature` | number | `ams.ams[].temp` | Current internal temperature of the AMS unit, °C (parsed as a float — fractional values such as `26.2` are possible). Values outside 0–100 should be rejected as bogus. | `26.2` |
| `remaining_drying_time` | integer | `ams.ams[].dry_time` | Minutes remaining in an active drying cycle; `0` when not drying. Only meaningful on `AMS 2 Pro` / `AMS HT` models. | `583` |
| `drying_temperature` | integer | `ams.ams[].dry_setting.dry_temperature` | Target drying temperature, °C, for an active/configured drying cycle. Negative sentinel values (e.g. `-1`, meaning "not set") should be clamped to `0`. Only present on `AMS 2 Pro`/`AMS HT`-capable payloads (`dry_setting` object). | `55` |
| `drying_duration` | integer | `ams.ams[].dry_setting.dry_duration` | Configured/target drying duration, hours. Negative sentinels clamped to `0`. | `8` |
| `drying_filament` | string | `ams.ams[].dry_setting.dry_filament` | Filament type string the drying profile was set up for. | `"PLA"` |

Notes:
- The `dry_setting` sub-object (`dry_temperature`/`dry_duration`/`dry_filament`) is only present on AMS 2 Pro / AMS HT-capable devices; standard AMS/AMS Lite units either omit it or send an empty object, in which case these three fields keep their previous values.
- `humidity_index` and `humidity` are two independently-reported humidity readings — a coarse 1–5 "dot" level (native printer scale) and a fine percentage — both relevant for AMS units with humidity sensing.

## AMS unit list

The top-level container for all AMS units. Not itself keyed to a single JSON path — it aggregates
both the `info.module[]` (identity) and `print.ams` (live values) payloads described above.

| Field / property | Type | JSON source | Meaning | Example |
|---|---|---|---|---|
| `data` | mapping (unit index → AMS unit) | aggregated | All known AMS units, keyed by unit index (`0`, `1`, …, or `128`+ for AMS HT). Entries are created lazily — either the first time a `module` version-info entry or a `print.ams.ams[]` entry for that index is seen. | `{0: <unit>, 1: <unit>}` |
| `active_ams_index` | integer | derived, see addressing section above | Index of the AMS unit (or `255`/`254` sentinel for external spool, or `255` for "none") currently feeding the *active* nozzle. | `0` |
| `active_tray_index` | integer | derived | Tray slot index (0–3, or 0 for external spool / AMS HT, or `255` for "none") within the active unit. | `2` |
| `active_tray` | tray object or nothing | derived | The resolved tray object currently feeding filament, per the table in the addressing section above. Empty if nothing is loaded/active. | — |

Behavioral notes:
- Identity data (`module[]`) creates/updates each unit's `model`/`serial`/`sw_version`/`hw_version`. Module entries with an empty serial number should be skipped.
- Live data (`print.ams`) updates per-unit humidity/temperature/drying/tray values, plus the `tray_now` / `extruder.info[].snow` active-tray addressing described above. A placeholder unit (model `"Unknown"`) is created if print data for an unrecognized unit index arrives before its identity info does.
- After processing, every unit's and tray's `active` flag is re-derived (see addressing section).

## AMS tray

Represents one physical filament slot — either inside an AMS unit (4 per standard unit, 1 per AMS
HT unit) or, for the external-spool variant below, a non-AMS spool holder. Fields default to an
"empty slot" state and are populated/reset on each update from the tray's `ams.ams[].tray[]` entry.

| Field / property | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `empty` | boolean | derived from `state` | `true` when no spool is loaded in this slot (or metadata hasn't been read yet). | `false` |
| `state` | integer | `tray.state` | Raw tray state bitfield (or legacy 0–3 scalar). See "Tray state decoding" below. Defaults to `8` (`STEADY`, no spool) before any data arrives. | `11` |
| `idx` | string | `tray.tray_info_idx` | Bambu filament-profile ID ("filament code"), used to look up a human-readable name/color/temperature preset — see the [material catalog](../../filament-and-ams/material-catalog.md) for the full code table. `""` when unknown/empty. | `"GFA01"` (Bambu PLA Matte) |
| `name` | string | derived | Human-readable filament name, resolved from `idx` via the filament database (falling back to `type`, or to a `"?"` sentinel if a spool is loaded but unidentifiable, or `"Empty"` if the slot is empty). | `"Bambu PLA Matte"` |
| `type` | string | `tray.tray_type` | Filament material family string as reported by the printer/RFID. | `"PLA"` |
| `sub_brands` | string | `tray.tray_sub_brands` | Sub-brand/variant string (e.g. distinguishing "PLA Matte" from plain "PLA" within the same base material). | `"PLA Matte"` |
| `color` | string | `tray.tray_color` | Primary filament color, **`RRGGBBAA` hex** (8 hex chars, alpha last). Defaults to `"00000000"` when empty. | `"000000FF"` (opaque black) |
| `nozzle_temp_min` | integer | `tray.nozzle_temp_min` | Manufacturer-recommended minimum nozzle temperature for this filament, °C. | `190` |
| `nozzle_temp_max` | integer | `tray.nozzle_temp_max` | Manufacturer-recommended maximum nozzle temperature for this filament, °C. | `230` |
| `remain` | integer | `tray.remain` | Estimated remaining filament, **percent** (0–100), or `-1` if unknown/unsupported (see `remain_enabled` below). | `93` |
| `remain_enabled` | boolean | derived | `true` only when the printer supports filament-remaining measurement **and** the AMS has been through a filament-remaining calibration (see the home-flag object in [device-and-system.md](./device-and-system.md)). When `false`, `remain` should be treated as not meaningful even if it holds a raw wire value. | `true` |
| `k` | float | `tray.k` | Pressure-advance / flow-dynamics "K" calibration coefficient read off the spool's RFID tag. Observed only on P1-family AMS payloads (X1-family payloads omit `k`/`n` from the tray object entirely, presumably resolving calibration via the separate `cali_idx` mechanism instead). | `0.02` |
| `tag_uid` | string | `tray.tag_uid` | RFID tag UID of the spool, hex string. All-zero (`"0000000000000000"`) when no RFID tag has been read (non-Bambu spool, or generic/non-RFID filament). | `"DE6CF07300000100"` |
| `tray_uuid` | string | `tray.tray_uuid` | Per-spool unique ID encoded on the RFID tag (distinct from `tag_uid`, which identifies the physical tag chip). All-zero when unread. | `"5F3D8925633343C29FB9A97FA9125971"` |
| `tray_weight` | integer | `tray.tray_weight` (as string) | Nominal spool weight in grams, as printed on the spool's RFID data (e.g. `1000` for a 1 kg spool). `"0"`/`0` when unknown. | `1000` |
| `active` | boolean | derived | `true` when this is the tray currently feeding the active nozzle — see the addressing section above. | `true` |
| `cols` | array of strings | `tray.cols` | List of `RRGGBBAA` hex color strings — more than one entry for multi-color/gradient filament spools (e.g. dual-tone spools); `color` holds the primary/first color. Empty list when the slot is empty. | `["76D9F4FF"]` |
| `ctype` | integer | `tray.ctype` | Integer color-type flag reported alongside `cols`; `0` for ordinary single/solid-color spools. | `0` |
| `dry_temp` | integer | `tray.tray_temp` | Per-tray drying temperature, °C. **Note:** on P1/A1-family AMS payloads this arrives as `tray_temp`; on newer AMS/AMS 2 Pro/H2-series payloads the wire field is instead named `drying_temp` — clients that only read `tray_temp` will see this field stay at its default (`0`) on newer firmware even though the payload carries a non-zero `drying_temp`. (The AMS-*unit*-level `dry_setting.dry_temperature` is a separate, unrelated field — see above.) | `0` (stale/unset if only the legacy key is read) |
| `dry_time` | integer | `tray.tray_time` | Per-tray drying time. Same legacy-vs-newer key-name caveat as `dry_temp` above (`tray_time` vs `drying_time`). | `0` |
| `bed_temp` | integer | `tray.bed_temp` | Recommended bed temperature for this filament, °C. | `0` |
| `unknown` | boolean | derived | `true` when a spool is physically loaded but its vendor/material/color could not be identified (i.e. `name == "?"`). | `false` |

### Tray state decoding

The `state` field is either a small legacy scalar (`0`–`3`) or, on newer firmware, a bitfield. The
low-order bits are named:

| Flag | Value | Meaning |
|---|---|---|
| `SPOOL` | `0x01` | A spool is physically present in the slot. |
| `METADATA` | `0x02` | Filament metadata (type/color/etc.) has been read/assigned. |
| `MOTION` | `0x04` | The tray/feeder is actively in motion (loading/unloading filament). |
| `STEADY` | `0x08` | The tray has settled into a steady, non-transitional state. |
| `RFID` | `0x10` | An RFID read of the spool tag is in progress or has completed. |

Whether a slot is "loaded" is determined as follows:
- If the `SPOOL` bit isn't set at all, the slot is empty regardless of anything else.
- If `state <= 3` (the older, non-bitfield protocol), the slot is loaded only when `state == 3` exactly.
- Otherwise (bitfield protocol), the slot is loaded when both `SPOOL` and `STEADY` are set — i.e. a spool is present *and* the tray has finished any in-progress motion/read, so `state == 11` (`SPOOL | METADATA | STEADY` = `0x01|0x02|0x08`) is the common "idle, loaded, ready" value. A tray mid-load (spool present but still in motion, e.g. `state == 7` = `SPOOL|METADATA|MOTION`) is *not* yet considered loaded.

Real captured `state` values include `0, 1, 2, 3, 4, 6, 7, 8, 10, 11, 27, 30, 70, 80, 90, 100, 274,
33042` — several of these (e.g. `274` = `0x112`, `33042` = `0x8112`) set high-order bits (`0x100`,
`0x8000`) that are not named above; only the `SPOOL`/`STEADY` bits are needed to determine loaded
state, and `state` should otherwise be treated as an opaque integer.

### Tray reconstruction behavior

- If `tray_type` is empty/`"Empty"`, the resolved name is `"?"` outright (nothing loaded/identified). Otherwise, if `idx` is non-empty, look it up in the filament database; if that lookup fails, fall back to the raw `tray_type` string.
- When a slot transitions to an unloaded state, every filament-identity field (`idx`, `name→"Empty"`, `type→"Empty"`, `sub_brands`, `color→"00000000"`, temps, `remain→-1`, RFID fields, `k`, `tray_weight`, `cols`, `ctype`, drying temps, `bed_temp`) should be reset to its empty-slot default.
- A tray update payload that only carries `{"id": ..., "state": ...}` (no other keys) is a **metadata-only** delta — only `state` changes and the loaded/empty determination is re-run against the previous filament fields, without clobbering them.

## External spool

Represents a spool fed directly into the extruder, bypassing any AMS unit (the printer's "virtual
tray" / `vt_tray` / `vir_slot`). There are two external-spool slots — index `0` is the (only)
external slot on single-nozzle printers, or the left/first nozzle's slot on dual-nozzle (H2-series)
printers; index `1` exists only for the second nozzle on dual-nozzle printers.

It shares essentially all of the AMS tray's field *storage* (`idx`, `type`, `color`, temps,
`tag_uid`, `tray_uuid`, `k`, `tray_weight`, `cols`, `ctype`, drying/bed temps), with a few
differences:

| Field / property | Behavior | Notes |
|---|---|---|
| `empty` | `true` if physically empty (no spool ever detected loaded), **or** if this slot simply isn't the currently-active one. I.e. an external spool can hold filament identity data while still reporting `empty=true` if it isn't the slot currently in use. | |
| `active` | On AMS-equipped printers: `true` only when `active_ams_index == (255 - index)` and `active_tray_index == 0` (i.e. index `0` ⟺ `active_ams_index==255`, index `1` ⟺ `active_ams_index==254`). On printers with no AMS at all: always `true` (there's nothing else it could be). | |
| `remain` | Always `-1` | External spools have no filament-remaining sensor. |
| `remain_enabled` | Always `false` | Same reasoning as `remain`. |
| Data source | Looks for its own tray's data under **`vir_slot`** (a list; matches the entry whose `id == 255 - index`) first, falling back to **`vt_tray`** (a single object, legacy single-nozzle shape) if `vir_slot` isn't present. Once the right sub-object is found, it's parsed using the same field logic as an AMS tray — the JSON shape of a `vt_tray`/`vir_slot` entry is identical to an AMS `tray` entry. | This is the concrete link between the "external spool" wire block and all the AMS-tray fields documented above. |
| Loaded-state resolution | Unlike an AMS tray, an external spool does not gate loaded-state on the `SPOOL`/`STEADY` bits — any full (non-metadata-only) payload is treated as "there is a spool here." | |

Example `vt_tray` payload (single-nozzle, legacy shape):

```json
"vt_tray": {
  "id": "255", "tray_info_idx": "GFU00", "tray_type": "PLA-Support",
  "tray_color": "9B9EA0FF", "cols": ["9B9EA0FF"],
  "nozzle_temp_min": "200", "nozzle_temp_max": "250", "remain": 0
}
```

Example `vir_slot` payload (dual-nozzle H2-series — a list, one entry per nozzle's external slot,
`id` `"254"`/`"255"`):

```json
"vir_slot": [
  { "id": "254", "tray_info_idx": "GFA01", "tray_type": "PLA",
    "tray_color": "76D9F4FF", "cols": ["76D9F4FF"],
    "nozzle_temp_min": "190", "nozzle_temp_max": "240", "remain": 0 }
]
```

**Note on the `vt_tray` sentinel ID:** the `254` value used for `tray_now`/`tray_pre`/`tray_tar`
is the canonical "external spool active" sentinel, but `vt_tray.id` itself has been observed as
either `"254"` or `"255"` across firmware/printer variants — treat either as meaning "this is the
external spool," not a specific numbered tray.

## Custom filament presets used for tray-name resolution

A small structure holds **custom/user filament profiles** pulled from a cloud "slicer settings"
API, keyed by `filament_id` — this is *not* parsed from the MQTT `ams`/`vt_tray` payload itself. It
lets tray-name resolution handle a `tray_info_idx` that isn't one of the built-in profile codes
(see the [material catalog](../../filament-and-ams/material-catalog.md)), for spools loaded with a
filament the user has defined/customized in slicer software (e.g. a third-party filament with a
saved custom profile).

| Field | Type | Source | Meaning | Example |
|---|---|---|---|---|
| `name` | string | Cloud API `filament.name`, truncated at `" @"` if present (strips the trailing "@Printer Nozzle" suffix profile names can carry) | Human-readable filament name. | `"ELEGOO PLA Black"` (from `"ELEGOO PLA Black @Bambu Lab X1 Carbon 0.6 nozzle"`) |
| `filament_vendor` | string | Cloud API `filament.filament_vendor` | Vendor/brand name. | `"ELEGOO"` |
| `filament_type` | string | Cloud API `filament.filament_type` | Material family. | `"PLA"` |
| `nozzle_temperature_range_high` | integer | Cloud API `filament.nozzle_temperature[1]` | Max recommended nozzle temp, °C. | `240` |
| `nozzle_temperature_range_low` | integer | Cloud API `filament.nozzle_temperature[0]` | Min recommended nozzle temp, °C. | `190` |

`filament_id`/`setting_id` values look like `"P9816594"` (a cloud-issued custom-profile ID) —
distinct from the built-in `GFxxxx`-style codes used as `tray_info_idx` (see the material catalog
page); custom-profile resolution is only attempted after a lookup against the built-in table
misses.

## Filament color/profile database — see the material catalog

`idx` → human name/preset resolution (the built-in flat code-to-name table, the richer retail
catalog with per-color variants/pricing, and enum-based preset re-derivation from
`tray_info_idx`/temperature/type) is documented in full in
[`../../filament-and-ams/material-catalog.md`](../../filament-and-ams/material-catalog.md). This
page documents only the *shape* the tray/external-spool wire parser relies on — the `idx` field
above and its role as a lookup key.

## Fields observed on the wire but not captured by any dataclass

For completeness, several keys present in real `tray`/`vt_tray`/`vir_slot` payload objects are not
typically parsed into a dedicated field — they pass through the printer's MQTT stream but are not
retained by the object model documented above:

| JSON key | Observed example | Notes |
|---|---|---|
| `tray_id_name` | `"A01-K1"` | An internal spool/batch identifier distinct from `tray_uuid`. |
| `tray_diameter` | `"1.75"` | Filament diameter, mm. |
| `bed_temp_type` | `"0"` | Enum distinguishing which bed-temp field/preset applies; not decoded. |
| `xcam_info` | `"A4388813E803E803CDCC4C3F"` | Opaque hex blob, presumably calibration/vision-system data for the AMS's built-in camera; not decoded here. See [`camera-images.md`](camera-images.md) for the sibling `xcam` *feature-flag* object (a different, top-level concept — this `xcam_info` is a per-tray opaque blob, not the same thing as the boolean `xcam` toggles). |
| `cali_idx` | `-1` | Index into a separate flow/PA calibration profile store (X1-family alternative to the P1-family inline `k`/`n` fields); not resolved further. |
| `total_len` | `330000` | Total filament length on a full spool, mm. |
| `n` | `1.4` | P1-family-only flow-dynamics exponent, paired with `k`. |
| `drying_temp` / `drying_time` (tray-level) | `"55"` / `"8"` | See the `dry_temp`/`dry_time` caveat under AMS tray above — the newer key names, as opposed to the legacy `tray_temp`/`tray_time` names. |
| `dry_sf_reason` | `[]` | AMS-unit-level (sibling of `dry_setting`), reason code(s) for a drying-cycle stop/failure; not further decoded. |
| `info` (AMS-unit-level) | `"1001"` | An opaque status/version string on each `ams.ams[]` unit entry; not further decoded. |
| `ams_exist_bits`, `tray_exist_bits`, `tray_is_bbl_bits`, `tray_read_done_bits`, `tray_reading_bits`, `tray_tar`, `version`, `insert_flag`, `power_on_flag` | e.g. `"1"`, `"f"` | Top-level siblings of `ams.ams[]`/`ams.tray_now` in the `ams` object; only `tray_now` (and, on newer firmware, `device.extruder.info[].snow`) is needed for active-tray addressing. `ams_exist_bits` is also useful as a cheap short-circuit: `"0"` means no AMS is present at all. |

## See also

[`overview.md`](overview.md), [`device-and-system.md`](device-and-system.md),
[`print-job.md`](print-job.md), [`camera-images.md`](camera-images.md),
[`../../filament-and-ams/material-catalog.md`](../../filament-and-ams/material-catalog.md) for the
filament database and the higher-level AMS convenience object model.
