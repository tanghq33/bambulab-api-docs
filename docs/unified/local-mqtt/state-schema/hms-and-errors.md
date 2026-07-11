# HMS and Print-Error Fields in MQTT State

This page documents the fields extracted from the MQTT state payload's `hms` and `print_error`
keys, and the objects built from them (an HMS notification list, a current print-error object, and
per-entry HMS notification wrappers). This is the *in-state* representation — the raw numeric codes
as they appear on the live MQTT topic, decoded into structured fields (code, severity, module).

> **Layering note.** This page covers only the wire-format state side: which codes/attrs are
> active, how they decompose into severity/module bits, and how to aggregate them into a per-poll
> structure. It does **not** contain the human-readable message text for any given code. The full
> code → human-message **text database** (the gzipped, per-language, per-model lookup tables,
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

The same `push_status` payload also carries `mc_print_error_code` (a print-engine error code as a
numeric string, e.g. `"0"`) and `fail_reason` (a numeric-string failure-reason code for the
current/last print, also `"0"` when none) as separate top-level scalars alongside `hms` and
`print_error` — these are distinct fields from `print_error` and are not further
decoded/cross-referenced against the HMS/error text database.

## How an HMS code is decomposed

Each `hms` list entry carries two 32-bit integers, `attr` and `code`, which together encode a
4-group, 16-hex-digit HMS identifier of the form `AAAA_BBBB_CCCC_DDDD` (as used on the public HMS
error wiki, e.g. `HMS_0300_0100_0001_0007`):

- `AAAA_BBBB` (the high/low 16 bits of `attr`) — the "attribute", identifying which subsystem/module and sub-component raised the fault.
- `CCCC_DDDD` (the high/low 16 bits of `code`) — the "code", identifying the specific fault condition and its severity class.

The HMS code string is built as:

```
f'{attr >> 16:04X}_{attr & 0xFFFF:04X}_{code >> 16:04X}_{code & 0xFFFF:04X}'
```

Worked example: `attr = 50331904` (hex `0300_0100`), `code = 65543` (hex `0001_0007`) → HMS code
`0300_0100_0001_0007`, i.e. `HMS_0300_0100_0001_0007` — "The heatbed temperature is abnormal; the
sensor may have an open circuit," per the published error text for that code. If either `attr` or
`code` is `0`, the assembled code is empty (treated as no valid code).

Two further pieces of information are decoded directly from the raw integers, independent of the text-lookup database:

- **Severity**: takes the top 16 bits of `code` (`code >> 16` — i.e. the `CCCC` group) and looks it up in a small fixed table:

  | Value (`CCCC`) | Severity |
  |---|---|
  | `1` | `fatal` |
  | `2` | `serious` |
  | `3` | `common` |
  | `4` | `info` |
  | *(anything else, or `code <= 0`)* | `unknown` |

- **Module**: takes bits 24–31 of `attr` (`(attr >> 24) & 0xFF` — the top byte of the `AAAA` group) and looks it up in a small fixed table:

  | Value | Module |
  |---|---|
  | `0x03` | `mc` (motion controller / mainboard firmware) |
  | `0x05` | `mainboard` |
  | `0x07` | `ams` |
  | `0x08` | `toolhead` |
  | `0x0C` | `xcam` (camera/vision subsystem — see [`camera-images.md`](camera-images.md) for the `xcam` feature-flag object whose misbehavior this module code would report on) |
  | *(anything else, or `attr <= 0`)* | `unknown` |

The full human-readable error text and the associated wiki URL are **not** decoded from the
integers themselves — they require looking the assembled `AAAABBBBCCCCDDDD` (underscores stripped)
string up in the gzipped per-language HMS text database. See
[`../../printer-models/hms-error-codes.md`](../../printer-models/hms-error-codes.md) for that
database's format. The decoded module value, while computable, is not always worth surfacing in a
final flattened error structure — it can be omitted from a simplified public API to avoid clutter.

## HMS notification (per entry)

A per-entry wrapper built for each `{attr, code}` pair in the `hms` list, given the printer's device type and the user's preferred language.

| Field / property | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `attr` | integer | `hms[i].attr` | Raw attribute integer as received. | `50331904` |
| `code` | integer | `hms[i].code` | Raw code integer as received. | `65543` |
| `severity` | string | derived from `code` | One of `fatal` / `serious` / `common` / `info` / `unknown`, per the table above. | `"serious"` |
| `module` | string | derived from `attr` | One of `mc` / `mainboard` / `ams` / `toolhead` / `xcam` / `unknown`. | `"mainboard"` |
| `hms_code` | string | derived from `attr` + `code` | The assembled `AAAA_BBBB_CCCC_DDDD` code string, or empty if `attr`/`code` is `0`. | `"0300_0100_0001_0007"` |
| `hms_error` | string | looked up against the text database using `hms_code`, device type, and preferred language | Human-readable error text, best match for the printer model and preferred language, falling back to English, falling back to `"unknown"`. See [`../../printer-models/hms-error-codes.md`](../../printer-models/hms-error-codes.md) for the lookup mechanism. | `"The heatbed temperature is abnormal; the sensor may have an open circuit."` |
| `wiki_url` | string | looked up using `hms_code` and device type | Troubleshooting URL for this code (model-specific if available, else a generic fallback), or empty if `attr`/`code` is `0`. | `"https://wiki.bambulab.com/en/x1/troubleshooting/hmscode/0300_0100_0001_0007"` |

## HMS notification list

Aggregates all currently-active HMS notifications from the `hms` array into a single flattened
structure, re-parsed on every `push_status`/`push_all` message.

Processing behavior:
- Skipped entirely if the payload has no `hms` key.
- No re-parse is needed if the raw `hms` list, user language, and device type are all unchanged since the last update.
- Each raw `{attr, code}` entry is wrapped in an HMS notification; entries whose `hms_code` is empty (`attr`/`code` of `0`) are excluded from the output, since text lookup otherwise always returns at least `"unknown"` (a valid, non-empty result) for any assembled code.
- Surviving entries are numbered starting at `1` and flattened into a dict of scalar keys (not a list of objects) — see table below.

| Field | Type | JSON key pattern | Meaning | Example |
|---|---|---|---|---|
| `errors["Count"]` | integer | derived | Number of currently active HMS notifications with resolvable text. | `1` |
| `errors["{n}-Code"]` | string | derived | The `n`-th active error's HMS code, prefixed with `HMS_`. `n` starts at 1. | `"HMS_0300_0100_0001_0007"` |
| `errors["{n}-Error"]` | string | derived | The `n`-th active error's human-readable text (language/model-resolved). | `"The heatbed temperature is abnormal; the sensor may have an open circuit."` |
| `errors["{n}-Wiki"]` | string | derived | The `n`-th active error's wiki troubleshooting URL. | `"https://wiki.bambulab.com/en/x1/troubleshooting/hmscode/0300_0100_0001_0007"` |
| `errors["{n}-Severity"]` | string | derived | The `n`-th active error's severity (`fatal`/`serious`/`common`/`info`/`unknown`). | `"serious"` |

A per-entry module field is computable but commonly left out of a flattened public error structure
to keep it compact.

## Current print error

Tracks the single current fatal print error reported under the top-level `print_error` integer
field. Distinct from HMS: HMS notifications are a *list* of concurrently-active health/maintenance
conditions (which may include non-fatal/informational ones), while `print_error` is a singular
fatal-stop error code tied to the active print job.

Code decomposition is simpler than HMS — `print_error` is a single integer representing an
8-hex-digit code (`AAAABBBB`), split into two 4-digit groups with an underscore:

```
code = f'{print_error:x}'  # zero-padded to 8 hex digits
code = code[0:4] + "_" + code[4:8]
code = code.upper()
```

Worked example: `print_error = 117473286` → hex `07008006` → formatted code `0700_8006` —
"Unable to feed filament into the extruder..." per the published error lookup.

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `error.code` | string | derived from `print_error` | The `AAAA_BBBB` formatted, upper-cased error code. Only populated when `print_error != 0`. | `"0700_8006"` |
| `error.error` | string | looked up using `code`, device type, and preferred language | Human-readable text for the error, same model/language resolution logic as HMS text. If the lookup returns `"unknown"`, the error should be treated as unresolvable and suppressed rather than surfaced. | `"Unable to feed filament into the extruder. This could be due to entangled filament or a stuck spool. If not, please check if the AMS PTFE tube is connected."` |
| `on` | boolean | derived | `true` when there is a current, resolvable print error. | `true` |

Behavior notes:
- If `print_error` is present but equal to `0`, `code` stays unset and no error object is built — this represents "no error."
- Both HMS notifications and the current print error resolve their numeric codes against the same gzipped, per-language text files, under separate top-level keys per code family (`device_hms` for HMS codes, `device_error` for print-stop codes). Resolution logic (best-effort language match → English fallback → model-specific message variant → default message → `"unknown"`) is identical for both. Full documentation of that database's format, size, and a sample of codes — including how `attr`/`code` pairs (from this page) map to the assembled lookup key — is in [`../../printer-models/hms-error-codes.md`](../../printer-models/hms-error-codes.md).
