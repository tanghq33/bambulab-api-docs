# HMS / Print-Error Text Database

`pybambu` (the library behind the `ha-bambulab` Home Assistant integration)
ships a large, generated, multi-language database that maps numeric HMS and
print-error codes reported over local MQTT to human-readable text. This page
documents that database's file format and origin, and gives a representative
sample. It does **not** attempt to reproduce the ~5,000+ HMS codes or ~950
print-error codes it contains — see
[Source / where to look](#where-to-look-for-the-full-data) below for that.

This content is entirely unique to `ha-bambulab` / `pybambu` — neither
`bambulabs_api` nor `OpenBambuAPI` has a comparable text database, so this
page is carried forward unchanged (re-homed and re-linked) rather than
merged with anything.

**Division of labor with the wire-format state page**: for how the *numeric*
HMS code (`attr`/`code` integers on the wire) is decomposed into the
16-hex-digit string used to key into this database — i.e. the bit-level
layout of the codes and severity as they actually appear in MQTT state
payloads — see
[`../local-mqtt/state-schema/hms-and-errors.md`](../local-mqtt/state-schema/hms-and-errors.md).
That page covers the wire-format state fields (codes, severity, module
bits); *this* page covers looking up what a given code's human-readable
message actually says.

## File layout

```
custom_components/bambu_lab/pybambu/hms_error_text/
  hms_<lang>.json.gz     (one per supported language, gzip-compressed JSON)
  wiki_links.json.gz     (HMS code -> Bambu wiki troubleshooting URL, per model)
```

A second, human-readable copy of the same data (pre-gzip, pretty-printed,
used for code review of PRs that refresh the database) lives in the sibling
`scripts/hms_error_text/` directory in the repo root, as plain
(uncompressed) `.json` files with the same names and structure — e.g.
`scripts/hms_error_text/hms_en.json` is the uncompressed source of
`custom_components/bambu_lab/pybambu/hms_error_text/hms_en.json.gz`.

### Supported languages

24 language files are present (by filename, `hms_<code>.json.gz`):

`ca`, `cs`, `da`, `de`, `el`, `en`, `es`, `fr`, `hu`, `it`, `ja`, `ko`, `nl`,
`pl`, `pt`, `pt-br`, `ru`, `sk`, `sv`, `th`, `tr`, `uk`, `zh-Hans`, `zh_cn`.

Of these, **16 are actually populated** with data (compressed size ranging
~61 KB to ~114 KB): `de`, `en`, `es`, `fr`, `hu`, `it`, `ja`, `ko`, `nl`,
`pl`, `pt`, `pt-br`, `ru`, `sv`, `zh-Hans`, `zh_cn`.

**8 are present but empty stubs** (each exactly 65 bytes compressed,
decompressing to `{"device_error":{},"device_hms":{}}`): `ca`, `cs`, `da`,
`el`, `sk`, `th`, `tr`, `uk`. These languages are tracked (likely because
Home Assistant / Bambu Studio support them as UI locales) but Bambu's own
cloud API apparently returns no translated error text for them at
generation time, so lookups for these languages always fall through to the
English fallback (see [Resolution logic](#resolution-logic) below).

`zh-Hans` and `zh_cn` are two separate files with **identical content**
(both 61,227–61,229 bytes) — Simplified Chinese under two different
locale-tag spellings, generated from the same upstream `zh-cn` query.

## JSON structure

Each `hms_<lang>.json.gz` decompresses to a single JSON object with two
top-level keys:

```json
{
  "device_hms": { "<16-hex-digit code>": { "<message text>": [<model>, ...], ... }, ... },
  "device_error": { "<8-hex-digit code>": { "<message text>": [<model>, ...], ... }, ... }
}
```

- `device_hms` — keyed by the 16-hex-digit HMS code (four concatenated
  4-digit groups, **no separators**, e.g. `"0300010000010001"` for
  wiki-style `HMS_0300_0100_0001_0001`). This is what
  `HMSNotification.hms_error` (see
  [`../local-mqtt/state-schema/hms-and-errors.md`](../local-mqtt/state-schema/hms-and-errors.md))
  looks up.
- `device_error` — keyed by the 8-hex-digit print-stop error code (two
  concatenated 4-digit groups, no separators, e.g. `"07008006"` for
  wiki-style `0700_8006`). This is what `PrintError` looks up.

**Value shape ("packed message map"):** rather than one string per code,
each code maps to a dict from *message text* to a *list of printer model
names* that message applies to. Exactly one entry in that dict — the most
common message across all printer models for that code — has an **empty
list** `[]`, meaning "the default text, used unless a model-specific
override exists below." Any other entries are model-specific text variants,
with the list naming which `Printers` enum values (e.g. `"H2D"`, `"P2S"`)
use that variant instead of the default.

Example (illustrative, matching real structure) for a code where one
printer model has distinct wording:

```json
"0300020000010001": {
  "The nozzle temperature is abnormal; the heater may have a short circuit.": [],
  "The right nozzle temperature is abnormal; the heater may have a short circuit.": ["H2D"]
}
```

This packing exists purely to save space in the generated file — most codes
have identical text across every printer model, so only the (rare)
per-model deviations need to be spelled out; everything else shares the
single default-text entry.

### `wiki_links.json.gz`

Same packed-map shape, but keyed by the 16-hex-digit HMS code and mapping
*wiki URL path* → list of models:

```json
"0300010000010007": {
  "/en/h2/troubleshooting/hmscode/0300_0100_0001_0007": ["H2C","H2D","H2DPRO","H2S"],
  "/en/p2s/troubleshooting/hmscode/0300_0100_0001_0007": ["P2S"],
  "/en/x1/troubleshooting/hmscode/0300_0100_0001_0007": [],
  "/en/x2d/troubleshooting/hmscode/0300_0100_0001_0007": ["X2D"]
}
```

Here there can be *multiple* different wiki pages for the same code
(different printer families have separate troubleshooting articles), each
tagged with the models it covers; the entry with an empty list is the
fallback used when the requesting printer's model isn't explicitly listed.
`get_wiki_url_for_hms_error()` prefixes the matched path with
`https://wiki.bambulab.com` and falls back to the generic hub page
`https://wiki.bambulab.com/en/hms/home` if the code isn't found at all.

## Resolution logic

Both `get_HMS_error_text()` and `get_print_error_text()` (in
`pybambu/utils.py`) resolve a `(code, device_type, preferred_language)`
triple to a single string via `_get_error_text()`:

1. Build a candidate locale list, in priority order: the exact
   `preferred_language` (lower-cased), then its 2-letter prefix (e.g.
   `"pt-BR"` → `"pt"`) if longer than 2 chars, then `"en"` as a final
   fallback (unless the preferred language already *is* English).
2. For each candidate locale in order, load that locale's JSON (via
   `_load_compressed_json`, itself `functools.lru_cache`d) and look up the
   code in the relevant section (`device_hms` or `device_error`).
3. If the code exists for that locale, scan its packed message map: return
   the model-specific message if `str(device_type)` appears in a message's
   model list; otherwise fall through and return the default message (the
   one with an empty model list).
4. If no locale in the candidate list has an entry for the code at all,
   return the literal string `"unknown"`.

Net effect: a printer's exact model gets model-tailored wording when
available, a non-English user gets translated text when available, and
everyone gets *some* text (English) rather than a blank field as long as
the code exists in the English database — `"unknown"` is reserved for codes
genuinely absent from the database (e.g. a brand-new firmware fault not yet
captured).

## Where this data comes from

The database is **generated**, not hand-written, by
`scripts/update_error_text.py` (a maintenance script, not part of the
runtime integration). At a high level it:

1. Determines which languages to fetch: the union of locale directory names
   under `bbl/i18n` in the `bambulab/BambuStudio` GitHub repo (fetched live
   via the GitHub API) and whatever language files already exist locally.
2. For each language and each known printer model, queries Bambu's own
   cloud error-lookup endpoint:
   `https://e.bambulab.com/query.php?lang={language}&d={serial_prefix}`,
   where `serial_prefix` is a 3-character model-identifying prefix baked
   into the script (e.g. `X1`→`00M`, `X1E`→`03W`, `A1`→`039`,
   `A1MINI`→`030`, `P1P`→`01S`, `P1S`→`01P`, `P2S`→`22E`, `H2S`→`093`,
   `H2D`→`094`). This is the same endpoint referenced directly in a
   `models.py` code comment (`# https://e.bambulab.com/query.php?lang=en`)
   as the source for print-error text.
3. Merges the per-model responses for each language into the
   packed-message-map form described above, keeping the most common text as
   the default and demoting deviating text to explicit per-model overrides
   (`pack_msg_map` / `merge_device_errors` functions).
4. Separately scrapes `https://wiki.bambulab.com/en/hms/home` (an HTML page
   listing HMS codes, synonyms, and per-model troubleshooting links inside
   `<blockquote>` blocks) with a small custom `HTMLParser` (`HmsWikiParser`)
   to build `wiki_links.json`.
5. Writes both a pretty-printed, human-readable `.json` copy (for PR
   review, under `scripts/hms_error_text/`) and a minified,
   gzip-compressed `.json.gz` copy (for runtime, under
   `custom_components/bambu_lab/pybambu/hms_error_text/`) for every
   language.

So ultimately this text originates from **Bambu Lab's own cloud
services** — the same lookup Bambu's mobile/desktop apps and its public
wiki use — periodically re-scraped and vendored into the integration so it
works fully offline against local MQTT without a live cloud connection.

## Representative sample (English, `device_hms`)

Pulled directly from the decompressed `hms_en.json.gz`, showing the default
(model-generic) text for each code. Severity is decoded per the scheme in
[`../local-mqtt/state-schema/hms-and-errors.md`](../local-mqtt/state-schema/hms-and-errors.md)
(third hex group of the code). Module is the subsystem implied by the
code's first hex group's top byte.

| HMS code | Module | Severity | English text |
|---|---|---|---|
| `0300_0100_0001_0001` | mc | fatal | The heatbed temperature is abnormal; the heater may have a short circuit. |
| `0300_0100_0001_0002` | mc | fatal | The heatbed temperature is abnormal; the heater may have an open circuit, or the thermal switch may be open. |
| `0300_0100_0001_0003` | mc | fatal | The heatbed temperature is abnormal; the heater is over temperature. |
| `0300_0100_0001_0005` | mc | fatal | A heatbed temperature control issue has been detected and the heating module may be damaged. Please power off the device immediately and follow the Wiki to replace the AC board. |
| `0300_0200_0001_0001` | mc | fatal | The nozzle temperature is abnormal; the heater may have a short circuit. (H2D: "The right nozzle temperature is abnormal...") |
| `0300_0200_0001_0007` | mc | fatal | The nozzle temperature is abnormal; the sensor may have an open circuit. |
| `0500_0100_0002_0001` | mainboard | serious | The media pipeline is malfunctioning. Please restart the printer. If multiple attempts fail, please contact customer support. |
| `0500_0100_0002_0002` | mainboard | serious | Live View camera is not connected. Please check the hardware and cable connections. |
| `0500_0100_0003_0004` | mainboard | common | Not enough space on MicroSD Card. Video recording and timelapse recording cannot be performed. Please clear some space. |
| `0500_0100_0003_0005` | mainboard | common | The Micro SD card is in Read-Only mode. Video recording and Timelapse recording cannot be performed. Please refer to the Wiki for assistance. |
| `0700_0100_0001_0001` | ams | fatal | The AMS A assist motor has slipped. The extrusion wheel may be worn down, or the filament may be too thin. |
| `0700_0100_0001_0003` | ams | fatal | The AMS A assist motor torque control is malfunctioning. The current sensor may be faulty. |
| `0700_0100_0001_0004` | ams | fatal | The AMS A assist motor speed control is malfunctioning. The speed sensor may be faulty. |
| `0501_0400_0001_0044` | mainboard | fatal | The firmware of AMS B does not match the printer. Please upgrade it on the 'Firmware' page. |
| `0C00_0100_0001_0001` | xcam | fatal | Micro Lidar is offline. Please check the hardware connection. |
| `0C00_0100_0001_0003` | xcam | fatal | Synchronization between the Micro Lidar and MC is abnormal. Please restart your printer. |
| `0C00_0100_0001_0004` | xcam | fatal | Micro Lidar lens seems to be dirty. Please clean the lens. |
| `0C00_0100_0001_0005` | xcam | fatal | Micro Lidar parameter is abnormal. Please contact customer support. |

The `0501`/`0502`.../`0510`/`0580`-`0587` family (not all shown) repeats the
"firmware does not match" message once per distinct AMS unit slot (AMS A–H
for standard AMS units, AMS-HT A–H for the AMS HT variant, AMS Lite for the
Lite unit) — i.e. the HMS attribute's second hex group distinguishes *which
physical AMS unit* (of up to 4 chained units, each potentially multi-lane)
raised the fault, not just "AMS in general."

## Where to look for the full data

This file intentionally reproduces only a small sample. To inspect the
complete set:

```bash
# Full English HMS text (pretty, human-readable source copy):
cat references/ha-bambulab/scripts/hms_error_text/hms_en.json | less

# Or decompress the runtime copy directly:
zcat references/ha-bambulab/custom_components/bambu_lab/pybambu/hms_error_text/hms_en.json.gz | python3 -m json.tool | less

# Print-stop error codes instead of HMS:
zcat references/ha-bambulab/custom_components/bambu_lab/pybambu/hms_error_text/hms_en.json.gz \
  | python3 -c "import json,sys; print(len(json.load(sys.stdin)['device_error']))"
```

As of this repo's pinned submodule commit (`v2.2.23-beta3`), the English
file contains **4,998 `device_hms` codes** and **946 `device_error` codes**.

## Source

- `docs/ha-bambulab/printer-models/hms-error-codes.md` — carried forward
  in full (no merge needed; unique to `ha-bambulab`/`pybambu`).
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/hms_error_text/`
  — runtime gzip-compressed database (24 `hms_<lang>.json.gz` files +
  `wiki_links.json.gz`), inspected directly with `zcat`/`gunzip` for the
  source document.
- `references/ha-bambulab/scripts/hms_error_text/` — human-readable,
  uncompressed mirror of the same data (`hms_<lang>.json`,
  `wiki_links.json`), used for PR review of database refreshes.
- `references/ha-bambulab/scripts/update_error_text.py` — the generator
  script: `_DEVICE_TYPES` serial-prefix table (lines 20–31),
  `get_bambu_languages()`/`get_local_languages()`/`get_languages()` (lines
  41–61), `get_error_text()` (lines 64–77, queries
  `https://e.bambulab.com/query.php?lang={lang}&d={serial_prefix}`),
  `HmsWikiParser` (lines 79–164, scrapes
  `https://wiki.bambulab.com/en/hms/home`), `process_json()` (lines
  183–209), `pack_msg_map()`/`merge_device_errors()` (lines 218–262),
  `write_json()` (lines 275–287), `main()` (lines 289–309).
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/utils.py` —
  consumer/lookup side: `get_HMS_error_text()` (lines 130–146),
  `get_print_error_text()` (lines 148–164), `_get_error_text()` (lines
  166–197), `_load_compressed_json()`/`_load_error_data()` (lines
  199–209), `get_wiki_url_for_hms_error()` (lines 449–466).
