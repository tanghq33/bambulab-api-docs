# HMS and Print-Error Fields in MQTT State

This page documents the fields extracted from the MQTT state payload's `hms` and `print_error`
keys, and the derived objects one reference client (`pybambu`) builds from them (`HMSList`,
`PrintError`, `HMSNotification`). This is the *in-state* representation — the raw numeric codes as
they appear on the live MQTT topic, decoded into structured fields (code, severity, module).

> **Layering note.** This page covers only the wire-format state side: which codes/attrs are
> active, how they decompose into severity/module bits, and how a client aggregates them into a
> per-poll dict. It does **not** contain the human-readable message text for any given code. The
> full code → human-message **text database** (the gzipped, per-language, per-model lookup tables,
> including a sample of actual code/text pairs) is a separate, large generated file set, documented
> in [`../../printer-models/hms-error-codes.md`](../../printer-models/hms-error-codes.md). Use this
> page to understand *what fields the printer sends*; use that page to *look up what a given code
> means*.
>
> See also [`overview.md`](overview.md) for how `hms`/`print_error` fit into the overall
> `push_status` payload, and [`camera-images.md`](camera-images.md) for the `xcam` module (module
> code `0x0C` below) that these HMS notifications can reference.

## Wire format

The printer reports active HMS (Health Management System) faults as a list under the `hms` key of the state payload, and the current fatal print error (if any) as a single integer under `print_error`:

```json
{
  "hms": [
    { "attr": 50331904, "code": 65543 }
  ],
  "print_error": 117473286
}
```

- `hms` is a **list** — zero or more simultaneously active HMS notifications, each a `{attr, code}` pair of integers.
- `print_error` is a **single integer** — there is only ever one "current" fatal print error at a time (0 means none).

For reference, the same `push_status` payload also carries `mc_print_error_code` (a print-engine
error code as a numeric string, e.g. `"0"`) and `fail_reason` (a numeric-string failure-reason code
for the current/last print, also `"0"` when none) as separate top-level scalars alongside `hms` and
`print_error` — these are documented as part of the general top-level scalar-field table in
[`overview.md`](overview.md); they are distinct fields from `print_error` and are not further
decoded/cross-referenced by the client models on this page.

## How an HMS code is decomposed

Each `hms` list entry carries two 32-bit integers, `attr` and `code`, which together encode a 4-group, 16-hex-digit HMS identifier of the form `AAAA_BBBB_CCCC_DDDD` (as used on Bambu's public wiki, e.g. `HMS_0300_0100_0001_0007`):

- `AAAA_BBBB` (the high/low 16 bits of `attr`) — the "attribute", identifying which subsystem/module and sub-component raised the fault.
- `CCCC_DDDD` (the high/low 16 bits of `code`) — the "code", identifying the specific fault condition and its severity class.

`HMSNotification.hms_code` builds the string as:

```
f'{attr >> 16:04X}_{attr & 0xFFFF:04X}_{code >> 16:04X}_{code & 0xFFFF:04X}'
```

Worked example from the source comment: `attr = 50331904` (hex `0300_0100`), `code = 65543` (hex `0001_0007`) → HMS code `0300_0100_0001_0007`, i.e. `HMS_0300_0100_0001_0007` — "The heatbed temperature is abnormal; the sensor may have an open circuit," per Bambu's wiki page for that code. If either `attr` or `code` is `0`, `hms_code` returns an empty string (treated as no valid code).

Two further pieces of information are decoded directly from the raw integers, independent of the text-lookup database:

- **Severity** (`get_HMS_severity(code)`): takes the top 16 bits of `code` (`code >> 16` — i.e. the `CCCC` group) and looks it up in a small fixed table:

  | Value (`CCCC`) | Severity |
  |---|---|
  | `1` | `fatal` |
  | `2` | `serious` |
  | `3` | `common` |
  | `4` | `info` |
  | *(anything else, or `code <= 0`)* | `unknown` |

- **Module** (`get_HMS_module(attr)`): takes bits 24–31 of `attr` (`(attr >> 24) & 0xFF` — the top byte of the `AAAA` group) and looks it up in a small fixed table:

  | Value | Module |
  |---|---|
  | `0x03` | `mc` (motion controller / mainboard firmware) |
  | `0x05` | `mainboard` |
  | `0x07` | `ams` |
  | `0x08` | `toolhead` |
  | `0x0C` | `xcam` (camera/vision subsystem — see [`camera-images.md`](camera-images.md) for the `xcam` feature-flag object whose misbehavior this module code would report on) |
  | *(anything else, or `attr <= 0`)* | `unknown` |

The full human-readable error text and the associated wiki URL are **not** decoded from the integers themselves — they require looking the assembled `AAAABBBBCCCCDDDD` (underscores stripped) string up in the gzipped per-language HMS text database. See
[`../../printer-models/hms-error-codes.md`](../../printer-models/hms-error-codes.md) for that
database's format. The `module` field, while computed, is deliberately **not** surfaced in the final `HMSList.errors` dict (see below) — the code has it commented out "to avoid bloat with current structure."

## `HMSNotification`

A per-entry wrapper built for each `{attr, code}` pair in the `hms` list, given the printer's device type and the user's preferred language.

| Field / property | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `attr` | `int` | `hms[i].attr` | Raw attribute integer as received. | `50331904` |
| `code` | `int` | `hms[i].code` | Raw code integer as received. | `65543` |
| `severity` (property) | `str` | derived from `code` | One of `fatal` / `serious` / `common` / `info` / `unknown`, per the table above. | `"serious"` |
| `module` (property) | `str` | derived from `attr` | One of `mc` / `mainboard` / `ams` / `toolhead` / `xcam` / `unknown`. Computed but not exposed in the final state dict. | `"mainboard"` |
| `hms_code` (property) | `str` | derived from `attr` + `code` | The assembled `AAAA_BBBB_CCCC_DDDD` code string, or `""` if `attr`/`code` is `0`. | `"0300_0100_0001_0007"` |
| `hms_error` (property) | `str` | looked up via `get_HMS_error_text(hms_code, device_type, user_language)` | Human-readable error text, best match for the printer model and preferred language, falling back to English, falling back to `"unknown"`. See [`../../printer-models/hms-error-codes.md`](../../printer-models/hms-error-codes.md) for the lookup mechanism. | `"The heatbed temperature is abnormal; the sensor may have an open circuit."` |
| `wiki_url` (property) | `str` | looked up via `get_wiki_url_for_hms_error(hms_code, device_type)` | Bambu wiki troubleshooting URL for this code (model-specific if available, else `https://wiki.bambulab.com/en/hms/home` as a generic fallback), or `""` if `attr`/`code` is `0`. | `"https://wiki.bambulab.com/en/x1/troubleshooting/hmscode/0300_0100_0001_0007"` |

## `HMSList`

Aggregates all currently-active `HMSNotification`s from the `hms` array into a single flattened dict, re-parsed on every `push_status`/`push_all` message.

Processing behavior:
- Skipped entirely if the payload has no `hms` key.
- Short-circuits (no re-parse) if the raw `hms` list, user language, and device type are all unchanged since the last update.
- Each raw `{attr, code}` entry is wrapped in an `HMSNotification`; entries whose `hms_error` resolves to falsy/empty (i.e., no text found — `hms_notif.hms_error` is falsy) are **skipped** and do not get an index in the output. Note this differs slightly from the text-lookup layer, which returns the literal string `"unknown"` rather than an empty string for unmatched codes — in practice entries are excluded here only when `hms_code` itself is empty (`attr`/`code` of `0`), since `get_HMS_error_text` always returns at least `"unknown"` (a truthy string) otherwise.
- Surviving entries are numbered starting at `1` and flattened into `self._errors` as a dict of scalar keys (not a list of objects) — see table below.
- Fires the `event_printer_error` callback whenever the computed `errors` dict differs from the previous one.

| Field | Type | JSON key pattern | Meaning | Example |
|---|---|---|---|---|
| `errors["Count"]` | `int` | *(derived)* | Number of currently active HMS notifications with resolvable text. | `1` |
| `errors["{n}-Code"]` | `str` | *(derived)* | The `n`-th active error's HMS code, prefixed with `HMS_`. `n` starts at 1. | `"HMS_0300_0100_0001_0007"` |
| `errors["{n}-Error"]` | `str` | *(derived)* | The `n`-th active error's human-readable text (language/model-resolved). | `"The heatbed temperature is abnormal; the sensor may have an open circuit."` |
| `errors["{n}-Wiki"]` | `str` | *(derived)* | The `n`-th active error's wiki troubleshooting URL. | `"https://wiki.bambulab.com/en/x1/troubleshooting/hmscode/0300_0100_0001_0007"` |
| `errors["{n}-Severity"]` | `str` | *(derived)* | The `n`-th active error's severity (`fatal`/`serious`/`common`/`info`/`unknown`). | `"serious"` |

`errors["{n}-Module"]` is computed by `HMSNotification.module` but intentionally commented out of the emitted dict in the current code, per an inline comment noting it would "bloat" the structure.

Additional exposed properties:
- `HMSList.errors` → the full flattened dict described above.
- `HMSList.error_count` → shortcut for `errors["Count"]`.

## `PrintError`

Tracks the single current fatal print error reported under the top-level `print_error` integer field. Distinct from HMS: HMS notifications are a *list* of concurrently-active health/maintenance conditions (which may include non-fatal/informational ones), while `print_error` is a singular fatal-stop error code tied to the active print job.

Code decomposition is simpler than HMS — `print_error` is a single integer representing an 8-hex-digit code (`AAAABBBB`), split into two 4-digit groups with an underscore:

```
code = f'{print_error:x}'  # zero-padded to 8 hex digits
code = code[0:4] + "_" + code[4:8]
code = code.upper()
```

Worked example from the source comment: `print_error = 117473286` → hex `07008006` → formatted code `0700_8006` — "Unable to feed filament into the extruder..." per Bambu's error lookup (`https://e.bambulab.com/query.php?lang=en`).

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `error["code"]` | `str` | derived from `print_error` | The `AAAA_BBBB` formatted, upper-cased error code. Only populated when `print_error != 0`. | `"0700_8006"` |
| `error["error"]` | `str` | looked up via `get_print_error_text(code, device_type, user_language)` | Human-readable text for the error, same model/language resolution logic as HMS text. If the lookup returns the literal string `"unknown"`, the whole `error` dict is discarded (set to `None`) — i.e. unresolvable print errors are suppressed rather than surfaced as "unknown". | `"Unable to feed filament into the extruder. This could be due to entangled filament or a stuck spool. If not, please check if the AMS PTFE tube is connected."` |
| `on` (property) | `bool` | *(derived)* | `True` when `self._error is not None`, i.e. there is a current, resolvable print error. | `true` |

Behavior notes:
- If `print_error` is present but equal to `0`, `code` stays `None` and no error object is built — this represents "no error."
- The `print_error` event is fired directly via `self._client.callback("event_print_error")` rather than through the normal `print_update` change-detection return value; `PrintError.print_update()` always returns `False` to the generic per-field dirty-tracking (the comment notes "We send the error event directly so always return False for the general data event").
- Uses the same underlying text database and `_get_error_text()` resolution function as HMS errors, just against the `device_error` section instead of `device_hms` — see
  [`../../printer-models/hms-error-codes.md`](../../printer-models/hms-error-codes.md).

## Relationship to the error-text lookup database

Both `HMSNotification.hms_error` (via `get_HMS_error_text`) and `PrintError` (via
`get_print_error_text`) resolve their numeric codes against the same gzipped, per-language JSON
files under `pybambu/hms_error_text/`. The two code families (`device_hms` for HMS codes,
`device_error` for print-stop codes) are stored as separate top-level keys within each language
file. Resolution logic (best-effort language match → English fallback → model-specific message
variant → default message → `"unknown"`) is identical for both. Full documentation of that
database's format, size, and a sample of codes — including how `attr`/`code` pairs (from this page)
map to the assembled lookup key — is in
[`../../printer-models/hms-error-codes.md`](../../printer-models/hms-error-codes.md).

## Source

- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - `HMSList` class: lines 3226–3309
  - `PrintError` class: lines 3310–3356
  - `HMSNotification` class: lines 3358–3394
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/utils.py`
  - `get_HMS_error_text()`: lines 130–146
  - `get_print_error_text()`: lines 148–164
  - `_get_error_text()`: lines 166–197
  - `_load_compressed_json()` / `_load_error_data()`: lines 199–209
  - `get_HMS_severity()`: lines 211–215
  - `get_HMS_module()`: lines 218–222
  - `get_wiki_url_for_hms_error()`: lines 449–466
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`
  - `HMS_SEVERITY_LEVELS`: lines 240–246
  - `HMS_MODULES`: lines 248–255
- `references/OpenBambuAPI/mqtt.md` lines 137-394 (`print.push_status` full payload) — source for
  the `hms` array shape confirmation and the sibling top-level scalars `mc_print_error_code` /
  `fail_reason` noted above (see [`overview.md`](overview.md) for the full top-level scalar table).
