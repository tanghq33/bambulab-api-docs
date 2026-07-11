# AMS (Automatic Material System) Fields in MQTT State

This page documents the raw wire schema for the printer's AMS state — everything reported under
the `print.ams` block (plus the sibling `vt_tray`/`vir_slot` block used for non-AMS "external
spool" holders) — and the model classes one reference implementation (`pybambu`, vendored as
`ha-bambulab`) builds from them: `AMSList`, `AMSInstance`, `AMSTray`, `ExternalSpool`, and the
standalone `FilamentInfo` helper used to resolve custom filament names. It covers multi-AMS-unit
addressing, per-tray filament/RFID fields, AMS-unit humidity/drying fields (including the AMS 2 Pro
/ AMS HT drying variants), and the external-spool (non-AMS single-spool) fields.

> **Layering note.** This page is the *wire-schema* layer: the literal JSON fields the printer
> sends and the field-by-field parsing logic one client applies to them. Two adjacent, higher-level
> concerns are documented elsewhere and only cross-referenced here:
> - The **50-preset built-in filament/material catalog** (`filaments.json`'s `GFxxxx` → name
>   table, the richer `extended_filaments.json` retail catalog, and the `Filament` /
>   `AMSFilamentSettings` enum used to identify a preset from `tray_info_idx`/temperature/type) is
>   documented in [`../../filament-and-ams/material-catalog.md`](../../filament-and-ams/material-catalog.md).
> - The **higher-level, ergonomic AMS convenience wrapper** (`AMSHub`, `AMS`, `FilamentTray` from
>   `bambulabs_api`) — a friendlier object model built on top of the same wire fields described
>   below — is also documented in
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

At the `print.ams` container level itself (sibling of `ams.ams[]`, `tray_now`), several additional bitfield/status fields are visible on the wire but are largely opaque pass-through in the client models documented below: `ams_exist_bits` (which unit slots are physically present), `tray_exist_bits` (which tray slots have a spool present), `tray_is_bbl_bits` (which trays hold genuine Bambu Lab RFID-identified filament vs. third-party spools), `tray_read_done_bits` / `tray_reading_bits` (RFID-read completion/in-progress bitmasks), `tray_pre` / `tray_tar` (previous / in-progress-transition tray, encoded identically to `tray_now`), `version` (schema version for the `ams` object), `insert_flag` / `power_on_flag` (insertion-event / power-on-complete flags). See the "Fields observed on the wire but not captured by any dataclass" section below for how one client (`pybambu`) treats these.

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
- `temperature` is declared as `int` in the dataclass but is actually assigned a Python `float` (`float(ams['temp'])`) at runtime — this client's dataclass type hints are not strictly enforced; the field can hold a fractional value (e.g. `26.2`) in practice even though its annotation says `int`.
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
| `idx` | `str` | `tray.tray_info_idx` | Bambu filament-profile ID ("filament code"), used to look up a human-readable name/color/temperature preset in `filaments.json` / a custom-filament dict — see the [material catalog](../../filament-and-ams/material-catalog.md) for the full code table. `""` when unknown/empty. | `"GFA01"` (Bambu PLA Matte) |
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
| `ctype` | `int` | `tray.ctype` | Integer color-type flag reported alongside `cols`; not further decoded beyond passing it through as-is. In observed fixtures it is `0` for ordinary single/solid-color spools. | `0` |
| `dry_temp` | `int` | `tray.tray_temp` | Per-tray drying temperature, °C. **Note:** only populated from the `tray_temp` JSON key, which is present on P1/A1-family AMS payloads; newer AMS/AMS 2 Pro/H2-series payloads instead label this field `drying_temp` in the raw JSON (confirmed present on the wire — see the `ams.ams[].tray[]` and `vt_tray` field tables in [`overview.md`](overview.md)/[`push_status`](overview.md)), which this client's `AMSTray.print_update` does **not** read — on those devices this dataclass field stays at its default (`0`) even though the wire payload carries a non-zero `drying_temp`. (The AMS-*unit*-level `dry_setting.dry_temperature`, on `AMSInstance`, is a separate, correctly-parsed field — see above.) | `0` (typically stale/unset on newer firmware) |
| `dry_time` | `int` | `tray.tray_time` | Per-tray drying time. Same caveat as `dry_temp` above — sourced from the legacy `tray_time` key only, not the newer `drying_time` key. | `0` |
| `bed_temp` | `int` | `tray.bed_temp` | Recommended bed temperature for this filament, °C. | `0` |
| `unknown` (property) | `bool` | *(derived)* | `True` when a spool is physically loaded but its vendor/material/color could not be identified (i.e. `name == "?"`). | `false` |

### Tray state decoding

The `state` field is either a small legacy scalar (`0`–`3`) or, on newer firmware, a bitfield. `AMSTrayStateFlags` (an `IntEnum`) names the low-order bits:

| Flag | Value | Meaning |
|---|---|---|
| `SPOOL` | `0x01` | A spool is physically present in the slot. |
| `METADATA` | `0x02` | Filament metadata (type/color/etc.) has been read/assigned. |
| `MOTION` | `0x04` | The tray/feeder is actively in motion (loading/unloading filament). |
| `STEADY` | `0x08` | The tray has settled into a steady, non-transitional state. |
| `RFID` | `0x10` | An RFID read of the spool tag is in progress or has completed. |

`ams_tray_spool_loaded(state)` is the single source of truth used to decide `empty`:
- If the `SPOOL` bit isn't set at all, the slot is treated as empty regardless of anything else.
- If `state <= AMS_TRAY_STATE_LEGACY_MAX` (`3`) — the older, non-bitfield protocol — the slot is loaded only when `state == 3` exactly.
- Otherwise (bitfield protocol), the slot is loaded when both `SPOOL` and `STEADY` are set — i.e. a spool is present *and* the tray has finished any in-progress motion/read, so `state == 11` (`SPOOL | METADATA | STEADY` = `0x01|0x02|0x08`) is the common "idle, loaded, ready" value seen throughout the vendored test fixtures. A tray mid-load (spool present but still in motion, e.g. `state == 7` = `SPOOL|METADATA|MOTION`) is *not* yet considered loaded.

Real captured `state` values across the vendored test fixtures include `0, 1, 2, 3, 4, 6, 7, 8, 10, 11, 27, 30, 70, 80, 90, 100, 274, 33042` — several of these (e.g. `274` = `0x112`, `33042` = `0x8112`) set high-order bits (`0x100`, `0x8000`) that are **not** named by `AMSTrayStateFlags` in this version of the codebase; only the `SPOOL`/`STEADY` bits are inspected via `ams_tray_spool_loaded()` and otherwise `state` is stored as an opaque integer.

**Cross-repo note (`bambulabs_api`):** a second client library takes a different, simpler shortcut for deciding whether an AMS tray slot is occupied: rather than decoding the `state` bitfield at all, `process_ams()` treats a tray as populated **only if its `n` field is present and truthy** (`tray_n = tray.get("n", None)`; `if tray_n:` guards whether a `FilamentTray` is constructed for that slot). Trays with no `n` key (or a falsy one) are simply omitted from the resulting `AMSHub`/`AMS` model rather than being represented as an explicit "empty" object. This library also short-circuits its entire AMS parse if `ams_exist_bits == "0"` (string-compared), leaving an empty `AMSHub()`. See [`../../filament-and-ams/material-catalog.md`](../../filament-and-ams/material-catalog.md) for the `AMSHub`/`AMS`/`FilamentTray` convenience-class field mapping (`FilamentTray.from_dict()` filters the same wire keys documented in the table above down to its own dataclass fields: `k`, `n`, `tag_uid`, `tray_id_name`, `tray_info_idx`, `tray_type`, `tray_sub_brands`, `tray_color`, `tray_weight`, `tray_diameter`, `tray_temp`, `tray_time`, `bed_temp_type`, `bed_temp`, `nozzle_temp_max`, `nozzle_temp_min`, `xcam_info`, `tray_uuid`, `cols`).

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
| `print_update(data)` | Looks for its own tray's data under **`vir_slot`** (a list; matches the entry whose `id == 255 - _index`) first, falling back to **`vt_tray`** (a single object, legacy single-nozzle shape) if `vir_slot` isn't present. Either way, once the right sub-object is found it is handed off to `AMSTray.print_update()` (via `super()`) to actually parse the fields — the JSON shape of a `vt_tray`/`vir_slot` entry is identical to an AMS `tray` entry. | This is the concrete link between the "external spool" wire block and all the `AMSTray` fields documented above. |

Example `vt_tray` payload (single-nozzle, legacy shape — `id` is always `"255"` in this client's model, though the raw wire value for the external slot is `254` per the `push_status` schema — see the discrepancy note below):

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

**Cross-repo note on the `vt_tray` sentinel ID:** the full `push_status` wire schema (see
[`overview.md`](overview.md)) documents `vt_tray.id` as the fixed value `"254"` — matching the
`254` = "external spool active" sentinel used in `tray_now`/`tray_pre`/`tray_tar`. The example
above (from the vendored `ha-bambulab` test fixtures) instead shows `"255"`; both values have been
observed for this field across firmware/printer variants, and either should be treated as "this is
the external spool," not a specific numbered tray.

## `FilamentInfo`

A small dataclass used only to hold **custom/user filament profiles** pulled from the Bambu Cloud "slicer settings" API (`BambuClient.slicer_settings.custom_filaments`, a `dict[str, FilamentInfo]` keyed by `filament_id`) — this is *not* parsed from the MQTT `ams`/`vt_tray` payload itself. It exists to let `get_filament_name(idx, custom_filaments)` resolve a `tray_info_idx` that isn't one of Bambu's built-in profile codes (see the [material catalog](../../filament-and-ams/material-catalog.md)) to a human name, for spools loaded with a filament the user has defined/customized in Bambu Studio (e.g. a third-party filament with a saved custom profile).

| Field | Type | Source | Meaning | Example |
|---|---|---|---|---|
| `name` | `str` | Cloud API `filament.name`, truncated at `" @"` if present (strips the trailing "@Printer Nozzle" suffix Bambu Studio appends to profile names) | Human-readable filament name. | `"ELEGOO PLA Black"` (from `"ELEGOO PLA Black @Bambu Lab X1 Carbon 0.6 nozzle"`) |
| `filament_vendor` | `str` | Cloud API `filament.filament_vendor` | Vendor/brand name. | `"ELEGOO"` |
| `filament_type` | `str` | Cloud API `filament.filament_type` | Material family. | `"PLA"` |
| `filament_density` | `float` | *(hardcoded to `0`)* | Declared in the dataclass but always constructed with the literal value `0` in current code — the Cloud API response's density value (if any) is not actually read into this field. | `0` |
| `nozzle_temperature` | `int` | *(hardcoded to `0`)* | Same as `filament_density` — declared but always `0` in practice; superseded by the two range fields below, which *are* populated. | `0` |
| `nozzle_temperature_range_high` | `int` | Cloud API `filament.nozzle_temperature[1]` | Max recommended nozzle temp, °C. | `240` |
| `nozzle_temperature_range_low` | `int` | Cloud API `filament.nozzle_temperature[0]` | Min recommended nozzle temp, °C. | `190` |

`filament_id`/`setting_id` values look like `"P9816594"` (a Bambu Cloud-issued custom-profile ID) — distinct from Bambu's built-in `GFxxxx`-style codes used as `tray_info_idx` (see the material catalog page), which is why `get_filament_name` tries the built-in `filaments.json` table first and only falls back to this custom-profile dict on a miss.

## Filament color/profile database — see the material catalog

`idx` → human name/preset resolution (`filaments.json`'s flat `{"GFxxxx": "name"}` table, the richer
`extended_filaments.json` retail catalog with per-color variants/pricing, and the `Filament`/
`AMSFilamentSettings` enum from `bambulabs_api` that re-derives a preset match from
`tray_info_idx`/temperature/type) is documented in full in
[`../../filament-and-ams/material-catalog.md`](../../filament-and-ams/material-catalog.md). This
page documents only the *shape* the `AMSTray`/`ExternalSpool` wire parser relies on — the `idx`
field above and its role as a lookup key.

## Fields observed on the wire but not captured by any dataclass

For completeness, several keys present in real `tray`/`vt_tray`/`vir_slot` payload objects (per the vendored test fixtures, and confirmed present in the full `push_status` schema — see [`overview.md`](overview.md)) are **not** read into any `AMSTray`/`ExternalSpool` field by the `pybambu` client — they pass through the printer's MQTT stream but are not retained:

| JSON key | Observed example | Notes |
|---|---|---|
| `tray_id_name` | `"A01-K1"` | An internal Bambu spool/batch identifier distinct from `tray_uuid`. |
| `tray_diameter` | `"1.75"` | Filament diameter, mm. |
| `bed_temp_type` | `"0"` | Enum distinguishing which bed-temp field/preset applies; not decoded. |
| `xcam_info` | `"A4388813E803E803CDCC4C3F"` | Opaque hex blob, presumably calibration/vision-system data for the AMS's built-in camera; not decoded here. See [`camera-images.md`](camera-images.md) for the sibling `xcam` *feature-flag* object (a different, top-level concept — this `xcam_info` is a per-tray opaque blob, not the same thing as the boolean `xcam` toggles). |
| `cali_idx` | `-1` | Index into a separate flow/PA calibration profile store (X1-family alternative to the P1-family inline `k`/`n` fields); not resolved further. |
| `total_len` | `330000` | Total filament length on a full spool, mm. |
| `n` | `1.4` | P1-family-only flow-dynamics exponent, paired with `k`; not stored by `pybambu` (only `k` is) — though note `bambulabs_api`'s `FilamentTray` *does* capture `n` (see the cross-repo note under "Tray state decoding" above, where its truthiness is actually used as the tray-occupied signal). |
| `drying_temp` / `drying_time` (tray-level) | `"55"` / `"8"` | See the `dry_temp`/`dry_time` caveat under `AMSTray` above — only the legacy `tray_temp`/`tray_time` key names are actually read by `pybambu`. |
| `dry_sf_reason` | `[]` | AMS-unit-level (sibling of `dry_setting`), reason code(s) for a drying-cycle stop/failure; not parsed into `AMSInstance`. |
| `info` (AMS-unit-level) | `"1001"` | An opaque status/version string on each `ams.ams[]` unit entry; not parsed. |
| `ams_exist_bits`, `tray_exist_bits`, `tray_is_bbl_bits`, `tray_read_done_bits`, `tray_reading_bits`, `tray_tar`, `version`, `insert_flag`, `power_on_flag` | e.g. `"1"`, `"f"` | Top-level siblings of `ams.ams[]`/`ams.tray_now` in the `ams` object; only `tray_now` (and, on newer firmware, `device.extruder.info[].snow`) is actually consumed by `pybambu`, for active-tray addressing. `bambulabs_api`, by contrast, *does* read `ams_exist_bits` (as a string-compared short-circuit gate — see the cross-repo note above). The rest are visible in raw payloads but not surfaced by any model field in either client. |

## `bambulabs_api`'s getter-level view of AMS state

A second reference client (`bambulabs_api`) exposes AMS state through a `process_ams()` method and a
`vt_tray()` getter rather than the always-live dataclasses described above. Its parsing logic is
lighter-weight than `pybambu`'s and is summarized here only where it adds information beyond what's
already captured; the full getter inventory (temperatures, fan speeds, print progress, etc.) lives
outside the scope of this page.

- `process_ams()` rebuilds `self.ams_hub` (an `AMSHub`) from scratch on every call (`self.ams_hub =
  AMSHub()` first), short-circuiting to an empty hub if `print.ams.ams_exist_bits == "0"`.
  Otherwise, for each unit it constructs an `AMS(humidity=int(...), temperature=float(...))` keyed
  by `id` (or the enumeration index as a fallback), and for each tray with a truthy `n` field, calls
  `ams.set_filament_tray(tray_index, FilamentTray.from_dict(tray))` — trays without `n` are skipped
  entirely (see "Tray state decoding" above for how this compares to `pybambu`'s `SPOOL`/`STEADY`
  bitfield check).
- `vt_tray()` reads `print.vt_tray` directly into a `FilamentTray.from_dict(...)` with **no**
  existence/empty guard — if `vt_tray` is absent, the getter's underlying `None` value will raise
  when handed to `FilamentTray.from_dict()`, unlike the AMS-tray loop's defensive `if tray_n:` check.
- See [`../../filament-and-ams/material-catalog.md`](../../filament-and-ams/material-catalog.md) for
  the full `AMSHub`/`AMS`/`FilamentTray`/`Filament` field-level documentation this getter layer
  populates.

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
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/filaments.json`, `extended_filaments.json` — referenced for structure only, not enumerated (see the material catalog page).
- `references/ha-bambulab/custom_components/bambu_lab/definitions.py`
  - lines ~741–804 (`AMS_SENSORS`): confirms the `humidity_index` display inversion (`6 - humidity_index`) and the `Features.AMS_DRYING`/`AMS_DRYING_SETTINGS` gating for `remaining_drying_time`/`drying_temperature`/`drying_duration` on AMS 2 Pro / AMS HT only.
- `references/bambulabs_api/bambulabs_api/mqtt_client.py` — `process_ams` (lines 1216–1246), `vt_tray` (lines 1248–1301)
- `references/bambulabs_api/bambulabs_api/filament_info.py` — `FilamentTray`, `Filament`, `AMSFilamentSettings` (see material catalog page for full field documentation)
- `references/bambulabs_api/bambulabs_api/ams.py` — `AMS`, `AMSHub` (see material catalog page for full field documentation)
- `references/OpenBambuAPI/mqtt.md` lines 137-394 — full `print.push_status` payload, source for the `ams`/`ams.ams[]`/`ams.ams[].tray[]`/`vt_tray` wire-field tables cross-checked above (see [`overview.md`](overview.md) for the complete payload breakdown)

Example/cross-check values pulled from test fixtures under `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/`:
- `MOCK-X1CMULTIAMS.json` — multi-tray AMS unit payload shape, `state: 11` loaded-tray values, `tray_color`/`tag_uid`/`tray_uuid` examples, confirms `drying_temp`/`drying_time` (not `tray_temp`/`tray_time`) key naming on this firmware generation.
- `2AMS1-1AMS2-1AMSHT.json` — confirms multi-unit indexing (`ams/0`, `ams/1`, `n3f/2` = AMS 2 Pro, `n3s/128` = AMS HT), the AMS HT's single-tray unit shape, and an in-progress drying cycle (`dry_time: 583` on the AMS 2 Pro unit).
- `test_ams_ams2_amsht.json` — additional AMS 2 Pro / AMS HT payload cross-check.
- `MOCK-H2DEXTSPOOLACTIVE.json` — `vir_slot` (dual-nozzle) and `vt_tray` (legacy) external-spool payload shapes and field values.
- `MOCK-A1.json`, `P1P.json` — confirm the legacy `tray_temp`/`tray_time`/`k`/`n`/`cali_idx` key naming used on P1/A1-family AMS payloads.
- `MOCK-X2D.json` — confirms the `dry_setting` (`dry_temperature`/`dry_duration`/`dry_filament`) and `dry_sf_reason` AMS-unit-level fields.
