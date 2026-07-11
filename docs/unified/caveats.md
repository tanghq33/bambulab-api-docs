# Caveats and Uncertain Behavior

This page collects behaviors that are not fully confirmed against a live printer. Some are
protocol details where the available evidence is incomplete or ambiguous; others are
implementation choices (e.g. TLS handling) where multiple approaches are plausible and no single
one has been definitively validated. They may also vary by firmware version or printer model.
Treat anything below as **worth verifying in your own testing** — ideally with a packet capture or
firmware source against a real device — before depending on it in production.

## 1. Fan-speed field units (`big_fan1_speed`, `big_fan2_speed`, `cooling_fan_speed`, `heatbreak_fan_speed`)

It's unconfirmed whether these four fields are raw **0–15 PWM-step integers** (to be converted to a
0–100% value in 10% buckets) or are already delivered as a **0–100 percentage** string.

An observed payload showed `cooling_fan_speed = 10` displayed as **70%** (and `heatbreak_fan_speed
= 15` displayed as 100%), which only makes sense if the raw value is a 0–15 step count converted to
percentage — reading `10` directly as `10%` would be inconsistent with that same fixture. This
capture is the only concrete data point available, so the raw-PWM-step interpretation should be
treated as the best-supported reading, but it's possible a different message path or a newer
firmware revision delivers these fields as an already-computed percentage instead.

Separately, one field — the secondary auxiliary fan on X2D-class printers (`airduct.parts[]` id
`160`) — is known to be an *exception*: it already arrives as a 0–100 percentage and must **not**
be passed through the same 0–15-to-percentage conversion as the other four fields.

**Recommendation:** implement against the raw 0–15 PWM-step model for the four fields above, but
flag it as unconfirmed for firmware/printer models not covered by the captured fixture.

## 2. TLS certificate validation strategy for the local (LAN) broker

The printer presents a private-CA certificate on the local MQTT broker whose CN is the device
serial number, not a DNS name, which complicates standard hostname/CN validation. It's unclear
which validation strategy is actually necessary or sufficient in practice:

- Validating against a bundle of model-specific certs, with strict X.509 checks relaxed
  (`VERIFY_X509_STRICT` disabled).
- Disabling certificate validation entirely (`cert_reqs=ssl.CERT_NONE`, `tls_insecure_set(True)`)
  — encrypted but **not authenticated**, which would accept any TLS server on port 8883 including a
  MITM.
- Trusting a private CA bundle and setting **SNI to the printer's serial/device ID** (rather than
  its IP) so that hostname/CN validation succeeds against the serial-based CN.

**Recommendation:** these aren't necessarily contradictory protocol facts so much as a spectrum
from "insecure but simple" to "fully correct." The CA-bundle + SNI-override approach is the
security-correct baseline and should be preferred for new implementations. It's worth testing
whether a per-model bundled-cert approach without the SNI override silently works because the
underlying MQTT client library doesn't enforce hostname/CN matching by default in local mode, or
whether it only appears to work because the connection never triggers strict verification.

## 3. MQTT QoS level for commands

It's unconfirmed whether the printer's firmware requires or benefits from a specific MQTT QoS
level for commands. One plausible model has all commands published at QoS 0 ("fire and forget");
another holds that `print.stop`, `print.pause`, and `print.resume` specifically should be sent at
QoS 1 "for priority delivery," implying the protocol expects or benefits from at-least-once
delivery for these three commands.

**Recommendation:** since QoS 0 has been observed to work in practice even for stop/pause/resume,
either QoS is a *client's choice* the printer doesn't actually require — the printer likely doesn't
inspect or care about the MQTT QoS an incoming command was sent with, since the broker/protocol
layer doesn't expose that to a subscriber — or QoS 1 for these three commands is a
recommended-but-optional client best-practice rather than an observed firmware requirement. Treat
QoS 1 for these three commands as "helps robustness, not verified as required."

## 4. `sequence_id` handling

It's unconfirmed whether the printer's firmware requires `sequence_id` values to be unique or
incrementing to process commands correctly. Observed behavior includes clients that hardcode a
constant literal for every command — `"0"` in one case, `"10000000"` in another — and both function
correctly in practice. An alternative model documents `sequence_id` as a client-assigned request
identifier that should be incremented by 1 for each command sent, used to correlate a report with
the request that produced it, since the printer echoes the same value back in its response.

**Recommendation:** working clients hardcoding a constant value strongly suggests the printer does
**not** actually require unique/incrementing `sequence_id`s to process commands — it simply echoes
back whatever it was given. The incrementing approach is best understood as good client-side
practice for *correlating* concurrent requests to their reports when a client has multiple
in-flight commands, not a firmware-enforced requirement. Implementers issuing multiple concurrent
commands should increment it for correlation; simple sequential-command clients can safely hardcode
it.

## 5. Connect-time full-refresh handshake shape

On (re)connect, a client needs to request a full state refresh from the printer, but it's
unconfirmed whether the firmware requires this as multiple separate messages or accepts (or even
requires) a single combined message. Observed approaches include:

- Publishing **two separate** messages: `GET_VERSION` (`{"info": {"sequence_id": "0", "command":
  "get_version"}}`) followed by `PUSH_ALL` (`{"pushing": {"sequence_id": "0", "command":
  "pushall"}}`).
- Publishing **one combined** message bundling all three keys together: `{"pushing": {"command":
  "pushall"}, "info": {"command": "get_version"}, "upgrade": {"command": "get_history"}}`.

The general request/report envelope for this protocol is otherwise documented as one-key-per-message
(`{"{TYPE}": {...}}`), which matches the two-separate-messages shape rather than the combined one,
though no documentation explicitly confirms the connect-time handshake sequence one way or the
other.

**Recommendation:** the printer's MQTT broker/topic model doesn't inherently forbid multiple
top-level keys in one JSON payload — this looks like it comes down to whether the firmware's
message parser accepts a combined multi-key payload at all, which isn't confirmed either way. Since
both forms have reportedly worked in shipped clients, the likely truth is the firmware accepts
both (it probably parses each top-level key independently regardless of how many arrive in one
message). Treat single-key-per-message as the safer/more universally-compatible form when writing a
new client, since it matches the general envelope documented for this protocol.
