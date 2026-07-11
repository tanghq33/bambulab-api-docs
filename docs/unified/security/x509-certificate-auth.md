# X.509 Certificate Authentication for Local MQTT Commands

Starting with firmware pushed in January 2025, Bambu printers require an additional
certificate-based signature on control commands sent over the *local* MQTT broker. Before this
change, presenting the LAN access-code password (see [`../local-mqtt/connection.md`](../local-mqtt/connection.md))
was sufficient to issue any command; afterwards, a class of commands is rejected unless the JSON
envelope also carries an RSA signature tied to a per-printer client certificate that the calling
app/slicer had to obtain from Bambu's cloud first. This page documents that
certificate-exchange-then-sign flow as captured from the Bambu Handy app (v3.x) talking to a P1S
printer, plus adjacent material (an inner `gcode_line` payload transform, one additional MQTT
command, a TUTK note, and the observed filament ID table) that lives in the same source file. See
also the community writeup at
[Hackaday: X.509 Certificate and Private Key Extracted](https://hackaday.com/2025/01/19/bambu-connects-authentication-x-509-certificate-and-private-key-extracted/).

This signing requirement gates the local MQTT commands documented in
[`../local-mqtt/commands-print-and-upgrade.md`](../local-mqtt/commands-print-and-upgrade.md) and
[`../local-mqtt/commands-ams-system-camera.md`](../local-mqtt/commands-ams-system-camera.md) — see
"Auth requirements per command class" below for exactly which command families are affected.

## Certificate exchange flow

A client goes through three steps before it can issue signed commands: obtain a per-printer
certificate and private key from the cloud, optionally confirm which certificates the printer
currently considers active, then attach a signature to each command it sends.

### 1. Request device certificate

```
GET /v1/iot-service/api/user/applications/{appToken}/cert?aes256={encrypted}&ver=1
```

| Parameter | Location | Type | Description |
|---|---|---|---|
| `appToken` | path | string | Base64url-encoded application token, generated client-side. Observed as a long string (100+ characters). |
| `aes256` | query | string | AES-256 encrypted payload containing the device identity being requested; similarly long/base64-encoded. |
| `ver` | query | string | Endpoint version selector. Only observed value is `1`. Recent slicer builds always send `&ver=1`; the endpoint appears to require its presence. |

**Response:** an X.509 certificate and private key scoped to the specific target printer.

There is no documented request body — all inputs are encoded into the path/query as shown above.

### 2. List active certificates

Rather than another HTTP call, this step is a normal MQTT request/report round trip against the
printer's `security` command family.

**Request** (published to `device/{DEVICE_ID}/request`):

| Field | Value |
|---|---|
| `sequence_id` | client-assigned, e.g. `"2040"` |
| `command` | `"app_cert_list"` |
| `timestamp` | epoch milliseconds, e.g. `1772675132281` |
| `type` | `"app"` |

```json
{
  "security": {
    "sequence_id": "2040",
    "command": "app_cert_list",
    "timestamp": 1772675132281,
    "type": "app"
  }
}
```

**Report** (on `device/{DEVICE_ID}/report`) echoes the same fields and adds:

| Field | Value |
|---|---|
| `cert_ids` | array of strings — every certificate ID (see format below) the printer currently considers active |

```json
{
  "security": {
    "sequence_id": "2040",
    "command": "app_cert_list",
    "timestamp": 1772675132281,
    "type": "app",
    "cert_ids": [
      "9bed8c27b4bf69582d58f11abaaad99fCN=GLOF3813734089.bambulab.com",
      "77bcfb6303214f046175eb6681a46d83CN=GLOF3813734089.bambulab.com"
    ]
  }
}
```

Multiple certificates can be simultaneously active for the same printer (e.g. one per app/slicer
install that has ever bound to it).

### 3. Sign MQTT commands

Once a certificate is in hand, every outgoing command that requires it (see the auth-requirements
table below) carries an extra top-level `header` object alongside the normal command payload:

```json
{
  "user_id": "3469901296",
  "print": {
    "ams_id": 0,
    "command": "extrusion_cali_sel",
    "filament_id": "GFL99",
    "nozzle_diameter": "0.4",
    "nozzle_volume_type": "normal",
    "sequence_id": "2039",
    "timestamp": 1772675132270,
    "tray_id": 3
  },
  "header": {
    "sign_ver": "v1.0",
    "sign_alg": "RSA_SHA256",
    "sign_string": "iq3gpC6U2UijAp+v+YDJduXkPIDO5UaUjq1k72Xw6Ps...",
    "cert_id": "77bcfb6303214f046175eb6681a46d83CN=GLOF3813734089.bambulab.com",
    "payload_len": 225
  }
}
```

## Certificate ID format

```
{hex_fingerprint}CN={serialNumber}.bambulab.com
```

| Component | Description |
|---|---|
| `hex_fingerprint` | 32-character lowercase hex string. Across captured envelopes this matches the leaf certificate's `tbsCertificate.serialNumber`, not an MD5 digest of the certificate as the naming might suggest. Verify with `openssl x509 -in leaf.pem -serial -noout` and compare against the prefix before `CN=`. |
| `serialNumber` | The printer's serial number, e.g. `GLOF3813734089`. |

## Signing details

| Field | Value |
|---|---|
| `sign_ver` | `v1.0` (only observed value) |
| `sign_alg` | `RSA_SHA256` |
| `sign_string` | Base64-encoded RSA-SHA256 signature over the payload |
| `cert_id` | Certificate identifier, format above |
| `payload_len` | Byte length of the signed payload |

At a high level, `sign_string` is produced by serializing the command payload (everything in the
envelope except `header`) as JSON, signing that serialization with RSA-SHA256 using the private key
obtained in the certificate exchange, then base64-encoding the result. The precise, byte-exact
construction (which matters for anyone re-implementing a client rather than just reading captures)
is spelled out in the next section.

## Envelope construction

This section documents the exact recipe needed to build a `header` that firmware will accept —
important because JSON re-serialization is not byte-stable in general (key order, whitespace), and
signatures fail if the bytes signed don't exactly match the bytes the firmware reconstructs on its
end. The shape below was deterministic across multiple captured envelopes from different slicer
sessions.

### Header field semantics

| Field | Value type | Derivation |
|---|---|---|
| `sign_ver` | string | Fixed `"v1.0"` (only value observed) |
| `sign_alg` | string | Fixed `"RSA_SHA256"` — RSA PKCS#1 v1.5 padding over a SHA-256 digest |
| `cert_id` | string | Leaf certificate's `tbsCertificate.serialNumber`, rendered as a lowercase 32-character hex string, optionally suffixed with `CN=<leaf-host>` (see Certificate ID Format) |
| `payload_len` | integer | Byte length of the canonical bytes-to-sign (see below) |
| `sign_string` | string | Base64 of the RSA-SHA256 signature computed over the canonical bytes-to-sign |

### Canonical bytes-to-sign

The exact bytes that get signed (and whose length becomes `payload_len`) are reconstructed from the
envelope's single top-level command-family key — in every captured case so far, only the `print`
family has been observed requiring a signature (see the auth-requirements table below) — combined
with a canonical JSON serialization of that family's inner object:

```
bytes_to_sign = '{"<top-key>":' + canonical_json(envelope[<top-key>]) + '}'
```

`canonical_json()` means: object keys sorted alphabetically, recursively, at every nesting depth; no
whitespace anywhere; and `,` / `:` as the only separators between elements. This is exactly what
Python's `json.dumps(payload, sort_keys=True, separators=(",", ":"))` produces.

`payload_len` is simply the byte length of the resulting string — no encoding surprises are expected
since the canonical form contains no non-ASCII bytes in any observed envelope.

### Verification recipe

Given a captured envelope and the leaf certificate matching its `cert_id` prefix, the signature can
be independently verified:

1. Parse the envelope JSON and load the leaf certificate (the one whose serial number matches the
   `cert_id` prefix) to obtain its public key.
2. Re-serialize the envelope's `print` object (or whichever top-level command-family key is present)
   using the canonical JSON rule above (sorted keys, no whitespace, `,`/`:` separators).
3. Prepend `{"print":` and append `}` (substituting the actual top-level key) to reconstruct
   `bytes_to_sign`.
4. Confirm `len(bytes_to_sign)` equals the envelope's `header.payload_len`.
5. Base64-decode `header.sign_string` to get the raw signature bytes.
6. Verify the signature against `bytes_to_sign` using the leaf certificate's public key, RSA PKCS#1
   v1.5 padding, and SHA-256 — this succeeds only if the envelope truly matches what the private key
   signed.

The source's reference implementation of this exact check uses Python's `cryptography` library
(`x509.load_pem_x509_certificate`, `padding.PKCS1v15()`, `hashes.SHA256()`, `pubkey.verify(...)`)
against a saved `envelope.json` and `leaf.pem`. Corrections are welcome if the canonicalization turns
out to differ for other command families or firmware tracks not yet captured.

## Per-printer client certificates

The certificate obtained from the `/cert` endpoint is not a generic app credential — it's a
certificate scoped to one specific printer. Observed properties:

- Leaf certificate carries `CN=<printer serial>` and chains up to the BBL CA (the same CA bundle
  referenced in [`tls.md`](tls.md) / `examples/ca_cert.pem`).
- Validity windows on observed leaves run roughly 10 years — effectively long-lived.
- The firmware's acceptance criterion appears to be simply: any client certificate that chains to
  BBL CA and whose CN matches the printer's own serial number. No additional binding/pinning beyond
  that has been identified.

A slicer install therefore accumulates one cert+key pair per printer it has ever bound to.

### Where it's used

The cert+key pair is presented during the TLS handshake when connecting to the printer's local MQTT
broker (`mqtts://<printer-ip>:8883`). This is a separate authentication layer from the `bblp` /
LAN-access-code username+password, which is only checked after the TLS handshake has already
completed — so a client needs both: a trusted client certificate for the printer, and the correct
MQTT credentials.

### Auth requirements per command class

Two independent layers can gate a local MQTT operation: the TLS client certificate (checked at
handshake time) and the signed `header` envelope described above (checked per-message, only for some
command families). Based on captured slicer traffic:

| Top-level JSON key | TLS client cert+key | Signed envelope (`header`) | Firmware response if envelope missing/bad |
|---|---|---|---|
| `pushing.*` / `info.*` | Required to subscribe to `/report`; publish accepted with cert+key alone | Not required | n/a |
| `system.*` / `camera.*` / `xcam.*` | Required (broker rejects the TLS handshake otherwise) | Not required | n/a |
| `print.*` (publish to `/request`) | Required | Required | `result:"failed"`, `reason:"mqtt message verify failed"`, `err_code:0x05024007` if no envelope at all; `err_code:0x05024009` if an envelope is present but malformed |
| `print.*` (subscribe via `/report`) | Required | n/a (subscriptions aren't signed) | n/a |

These two `err_code` values are firmware-defined and easy to mistake for a credential or topic-ACL
problem if you don't already know they specifically mean "signature missing/bad," so it's worth
checking for them explicitly when a `print.*` publish otherwise looks correctly formed. The `print.*`
commands this row governs are the ones catalogued in
[`../local-mqtt/commands-print-and-upgrade.md`](../local-mqtt/commands-print-and-upgrade.md); the
`system.*` / `camera.*` / `xcam.*` families (TLS-client-cert-gated but not signature-gated) are
catalogued in
[`../local-mqtt/commands-ams-system-camera.md`](../local-mqtt/commands-ams-system-camera.md).

### Obtaining the cert+key for testing

If you control both the slicer install and the target printer, the bound cert+key pair can be
recovered without patching the slicer or its network plugin: once the slicer has connected to the
printer at least once, the leaf certificate and private key sit in the network plugin process's heap
in plain PEM form, and can be located by scanning anonymous-memory regions of `/proc/<pid>/mem` for
the `-----BEGIN CERTIFICATE-----` / `-----BEGIN PRIVATE KEY-----` markers. Simple `ptrace`-based
memory access is sufficient — no binary patching required. This is the only user-facing extraction
method currently known.

## Inner `param_enc` transform (`gcode_line` only)

`print.command = "gcode_line"` gets an extra transformation applied *before* the outer envelope
above is built and signed: the network plugin drops the plaintext `param` field and replaces it with
`param_enc`, whose value is the original gcode string RSA-encrypted under the **printer's** RSA
public key — a different keypair from the per-slicer client certificate used for the outer
signature. The resulting JSON (with `param_enc` in place of `param`) is what actually gets run
through the canonical-bytes-to-sign computation and signed.

**Application-level payload (never sent as-is):**

```jsonc
{
  "print": {
    "command": "gcode_line",
    "param": "M1002 set_gcode_claim_speed_level: 5\n",
    "sequence_id": "1234"
  }
}
```

**What is actually published to MQTT:**

```jsonc
{
  "print": {
    "command": "gcode_line",
    "param_enc": "<base64 of RSA-encrypted bytes of the param string>",
    "sequence_id": "1234"
  },
  "header": { /* sign_string covers the param_enc form, not param */ }
}
```

Observed properties (from P1S / H2S captures; not exhaustively checked on every model):

| Property | Detail |
|---|---|
| Non-determinism | The same plaintext `param` produces a different `param_enc` value on every publish — consistent with PKCS#1 v1.5's randomized padding. |
| Scope | Only `gcode_line` gets this treatment. Other `print.*` commands (`gcode_file`, `pause`, `resume`, `stop`, `print_speed`, etc.) keep their fields as-is and rely solely on the outer signature. |
| Key used | The printer's own RSA public key — not the slicer's client-certificate keypair used for the outer `sign_string`. |
| How the key is obtained | Via a `cert_report` reply the printer publishes after the MQTT subscription is established — the same round trip that `install_device_cert` triggers. |

A client re-implementing this signing path therefore needs to, in order:

1. Subscribe to the printer's report topic and capture its `cert_report` reply, extracting the
   printer's RSA public key from it.
2. For `gcode_line` requests only, RSA-encrypt the `param` string under that public key and
   base64-encode the result into `param_enc` (replacing `param` entirely).
3. Run the canonical-bytes-to-sign computation from "Signing Details" above over the resulting JSON
   (the version containing `param_enc`, never the version containing plaintext `param`).

Skipping this transform causes the firmware to report `result:"failed"` on `/report`, with the gcode
line silently dropped rather than executed. The `gcode_line` command itself, and the macro/G-code
content typically carried in its `param` string, is documented in
[`../gcode/gcode-macros.md`](../gcode/gcode-macros.md).

## Additional MQTT commands observed

### `extrusion_cali_sel`

Selects a filament for extrusion calibration. Not present in the original (pre-X.509) OpenBambuAPI
command documentation.

**Request:**

| Field | Value |
|---|---|
| Outer key | `print` |
| `command` | `"extrusion_cali_sel"` |
| `ams_id` | AMS unit index, e.g. `0` |
| `cali_idx` | Calibration profile index; `-1` observed (meaning unspecified/default) |
| `filament_id` | Filament ID string, e.g. `"GFL99"` (see Filament IDs table below) |
| `nozzle_diameter` | Nozzle diameter as a string, e.g. `"0.4"` |
| `nozzle_volume_type` | Nozzle volume/flow class, e.g. `"normal"` |
| `sequence_id` | Client-assigned request identifier |
| `tray_id` | AMS tray index, e.g. `3` |

```json
{
  "print": {
    "ams_id": 0,
    "cali_idx": -1,
    "command": "extrusion_cali_sel",
    "filament_id": "GFL99",
    "nozzle_diameter": "0.4",
    "nozzle_volume_type": "normal",
    "sequence_id": "2039",
    "timestamp": 1772675132270,
    "tray_id": 3
  }
}
```

This is a `print.*` command, so per the auth-requirements table above it requires both the TLS
client certificate and a signed `header` envelope to be accepted. It is additional to the commands
catalogued in
[`../local-mqtt/commands-print-and-upgrade.md`](../local-mqtt/commands-print-and-upgrade.md).

## TUTK (ThroughTek) P2P protocol

Alongside MQTT, the Bambu Handy app uses ThroughTek's Kalay SDK for peer-to-peer camera streaming.
The transport-level details of that protocol (session negotiation, stream framing, SDK library
names, region configuration) are documented separately in
[`../../OpenBambuAPI/camera-and-video/cloud-relay-video.md`](../../OpenBambuAPI/camera-and-video/cloud-relay-video.md)
— this page only covers what's specific to the certificate/auth flow.

What this source file adds on top of that: a sample of the notification envelope the app receives
over the TUTK channel —

```json
{
  "json": {
    "cmdtype": 256,
    "sequence": 2376,
    "notify": {
      "topic": "device/01P00C5A1002021/report",
      "size": 243
    }
  },
  "data_length": 243
}
```

— and that TUTK connection codes (the credentials needed to open a Kalay P2P session with a given
printer) are obtained via a plain HTTPS call:

```
POST /v1/iot-service/api/user/ttcode
```

This endpoint is independent of the X.509 certificate exchange described above — it's a
separately-authenticated cloud API call (already documented in
[`../cloud-http/infrastructure.md`](../cloud-http/infrastructure.md)) that hands back a TUTK-specific
session code, rather than anything derived from the per-printer client certificate.

## Filament IDs

Filament ID strings observed in `print.*` payloads (e.g. `extrusion_cali_sel`'s `filament_id` field):

| ID | Material |
|---|---|
| `GFL99` | Bambu PLA Basic |
| `GFL98` | Bambu PLA Matte |
| `GFL00` | Bambu PLA Basic (Red) |
| `GFA00` | Bambu PLA Basic (Black) |
| `GFA05` | Bambu PLA Basic (White) |
| `GFB99` | Bambu PETG Basic |
| `GFN99` | Bambu PA6-CF |
| `GFS99` | Bambu Support W |
| `GFU99` | Bambu TPU 95A |

## Source

- `docs/OpenBambuAPI/security/x509-certificate-auth.md` (full, 397 lines)
- `references/OpenBambuAPI/cloud-x509-auth.md` (full, 361 lines)
