# TLS Certificate Validation

Both the cloud MQTT/HTTPS endpoints and the printer's own local MQTT/FTP broker are TLS-protected,
but the two situations require different validation care from a client. Sloppy certificate handling
(disabling verification entirely) opens the door to a man-in-the-middle between a client and either
endpoint, so the two checks below — issuer trust and hostname/identity match — should always be
performed rather than bypassed.

## Certificate issuer

### Cloud endpoints

Bambu's cloud MQTT broker and HTTPS APIs use certificates issued by a public commercial CA
(`DigiCert, Inc.`). Because DigiCert is already a trusted root in every standard OS/library trust
store, cloud connections validate automatically through normal TLS library defaults — no special
trust configuration is needed.

### Printer (local) endpoints

The printer's local MQTT broker (and FTP-over-TLS service) present a certificate issued by Bambu
Lab's own private CA, not a public CA. This CA is not present in standard OS/browser trust stores,
so a client must explicitly load and trust Bambu's CA bundle before it will validate. The reference
project ships this bundle at `references/OpenBambuAPI/examples/ca_cert.pem` — a small file (109
lines) containing the BBL CA chain used purely as example/trust material for the bundled example
connection scripts (`examples/mqtt.py`, `examples/mqtt.js`, etc.); it is not itself a secret and
exists so those examples (and any client following this documentation) have a ready-made trust
anchor to point their TLS library at instead of disabling verification.

| Endpoint | Certificate issuer |
|---|---|
| Cloud (MQTT broker, HTTPS API) | `DigiCert, Inc.` (public CA, trusted by default) |
| Printer (local MQTT, local FTP) | Bambu Lab (private CA — must be explicitly trusted; see `examples/ca_cert.pem`) |

## Certificate subject / hostname match

Trusting the right CA only proves the certificate chain is legitimate — a client also needs to
confirm the certificate was issued for the specific host it's talking to, not just *some*
Bambu-issued host, otherwise a MITM presenting a different but still chain-valid cert would pass.
This is done via the certificate's Common Name (CN).

### Cloud endpoints

Cloud certificates carry a wildcard CN scoped to Bambu's MQTT domain (e.g. `CN=*.mqtt.bambulab.com`)
and are matched against the hostname a client actually connects to (e.g. `us.mqtt.bambulab.com`).
Standard TLS libraries perform this hostname check automatically since the client is connecting by
DNS name already.

### Printer (local) endpoints

Here the CN is not a DNS name at all — the printer's certificate carries `CN=<printer's serial
number>`, while a client typically connects by raw LAN IP address (e.g. `192.168.0.5`). Because the
connection target (an IP) and the cert's identity (a serial number string) don't naturally line up,
a client must supply **Server Name Indication (SNI)** during the TLS handshake, setting the SNI
value to the printer's serial/device ID rather than its IP, so the printer's TLS stack presents (and
the client validates against) the matching certificate.

Not every TLS library exposes an SNI override cleanly. Where a library doesn't support it, the
fallback is to manually inspect the presented certificate's CN after the fact, or disable automatic
hostname validation while still checking the CN yourself — outright disabling all certificate
validation is not an acceptable substitute.

> **Note — client implementations diverge here.** The recipe above (trust the BBL CA bundle, then
> override SNI to the printer's serial) is the security-correct baseline, but it is not what either
> of the other two vendored clients actually does: one validates against a bundle of model-specific
> certs without an SNI override, and the other disables certificate validation entirely. See
> [`../known-discrepancies.md`](../known-discrepancies.md), conflict #2 ("TLS certificate validation
> strategy for the local (LAN) broker"), for the full comparison and an assessment of the tradeoffs —
> this page only documents the recommended approach, not the divergence itself.

| Endpoint | CN content | What you connect to | Validation approach |
|---|---|---|---|
| Cloud | `*.mqtt.bambulab.com` (wildcard) | DNS hostname, e.g. `us.mqtt.bambulab.com` | Automatic hostname match by TLS library |
| Printer | Printer's serial number | LAN IP address, e.g. `192.168.0.5` | Manual SNI override to the serial/device ID (or manual CN check if SNI isn't supported) |

## Common errors and fixes

| Error | Cause | Fix |
|---|---|---|
| `[SSL: CERTIFICATE_VERIFY_FAILED] certificate verify failed: self-signed certificate in certificate chain` | Connecting to a printer without trusting the Bambu Lab CA | Load/trust the BBL CA bundle (`examples/ca_cert.pem`) — see "Certificate issuer" above |
| `[ERR_TLS_CERT_ALTNAME_INVALID]: Hostname/IP does not match certificate's altnames` / `IP address mismatch, certificate is not valid for '<ip>'` | Connecting to a printer without configuring SNI | Set SNI to the printer's serial/device ID — see "Certificate subject / hostname match" above |
| `[SSL: CERTIFICATE_VERIFY_FAILED] certificate verify failed: CA cert does not include key usage extension` | Python 3.13+'s stricter default TLS context (`VERIFY_X509_STRICT`) rejecting the BBL CA cert | Workaround via Python's `ssl` module `VERIFY_X509_STRICT` flag documentation |

None of these should be worked around by disabling certificate validation outright; each has a
targeted fix that preserves MITM protection.

## Source

- `docs/OpenBambuAPI/security/tls.md` (full, 82 lines)
- `references/OpenBambuAPI/tls.md` (full, 73 lines)
- `references/OpenBambuAPI/examples/ca_cert.pem` (referenced for existence/purpose only, contents not
  reproduced)
