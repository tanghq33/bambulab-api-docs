# Known Discrepancies Between Sources

The three vendored references reached these docs by independently reverse-engineering the same
printers, not by reading a shared specification. In a handful of places their conclusions genuinely
disagree, or reflect different client-implementation choices for the same underlying protocol
reality. Rather than silently picking a winner when merging `docs/unified/`, each is recorded here
as an open question, with every source's claim cited back to the per-repo doc it came from. Treat
anything below as **unresolved without a live packet capture or firmware source** against a real
printer.

## 1. Fan-speed field units (`big_fan1_speed`, `big_fan2_speed`, `cooling_fan_speed`, `heatbreak_fan_speed`)

- **ha-bambulab** ([`local-mqtt/state-schema/temperature-fans-lights.md`](../ha-bambulab/local-mqtt/state-schema/temperature-fans-lights.md)): these are raw **0–15 PWM-step integers**, converted to a 0–100% value in 10% buckets by `fan_percentage()`. This is cross-checked against a captured real payload: `MOCK-P2S.json` has `cooling_fan_speed = 10`, which the client displays as **70%** (`heatbreak_fan_speed = 15` → 100%). One field (`airduct.parts[]` id `160`, the secondary auxiliary fan on X2D-class printers) is explicitly called out as an *exception* — that one field already arrives as a 0–100 percentage and must **not** be passed through `fan_percentage()`.
- **OpenBambuAPI** ([`local-mqtt/state-schema/push-status.md`](../OpenBambuAPI/local-mqtt/state-schema/push-status.md)): types all four fields as `string (0-100 as text)`, i.e. already a percentage, with no scaling step mentioned.
- **bambulabs_api**: does not independently assert a unit for these fields (its `state-getters.md` exposes them as raw getters without documenting a scale).

**Assessment:** ha-bambulab's claim is the better-supported one — it's grounded in a real captured fixture where the raw value (10) only makes sense as a 0–15 step count once converted (70%), not as a directly-readable percentage (which would imply 10%). It's possible OpenBambuAPI's claim is correct for a different message path, a newer firmware revision, or the exception case (the already-percentage aux-fan field) got generalized to all fan fields by mistake. Prefer ha-bambulab's raw-PWM-step model when implementing against these four fields, but flag it as unconfirmed for firmware/models neither source's fixtures cover.

## 2. TLS certificate validation strategy for the local (LAN) broker

This is less a factual contradiction than three different client engineering choices for handling the same certificate reality (the printer presents a private-CA cert whose CN is the device serial, not a DNS name):

- **ha-bambulab** ([`local-mqtt/connection.md`](../ha-bambulab/local-mqtt/connection.md) §4): validates against a bundle of model-specific certs shipped in `pybambu/certs/*.cert`, with `verify_flags &= ~ssl.VERIFY_X509_STRICT` relaxing strict X.509 checks.
- **bambulabs_api** ([`local-mqtt/connection.md`](../bambulabs_api/local-mqtt/connection.md) §3): disables certificate validation entirely (`cert_reqs=ssl.CERT_NONE`, `tls_insecure_set(True)`) — encrypted but **not authenticated**, accepting any TLS server on port 8883 including a MITM.
- **OpenBambuAPI** ([`security/tls.md`](../OpenBambuAPI/security/tls.md)): recommends the "correct" approach — trust Bambu's private CA bundle (`examples/ca_cert.pem`) and set **SNI to the printer's serial/device ID** (not its IP) so hostname/CN validation succeeds, since the cert's CN is the serial number rather than a DNS name.

**Assessment:** these aren't contradictory protocol facts; they're a spectrum from "insecure but simple" (bambulabs_api) to "fully correct" (OpenBambuAPI's recipe). ha-bambulab's per-model bundled certs are one workable middle ground but don't do the SNI override OpenBambuAPI says is necessary — worth testing whether ha-bambulab's approach silently works because paho doesn't enforce hostname/CN matching by default in local mode, or whether it's only "working" because the connection never triggers strict verification. Anyone implementing a new client should follow OpenBambuAPI's CA-bundle + SNI-override recipe as the security-correct baseline.

## 3. MQTT QoS level for commands

- **ha-bambulab** ([`local-mqtt/connection.md`](../ha-bambulab/local-mqtt/connection.md) §7, [`local-mqtt/commands.md`](../ha-bambulab/local-mqtt/commands.md)): all commands are published at paho's default **QoS 0** ("fire and forget") — no command in its client ever passes an explicit `qos` argument.
- **OpenBambuAPI** ([`local-mqtt/commands-upgrade-and-print.md`](../OpenBambuAPI/local-mqtt/commands-upgrade-and-print.md)): states `print.stop`, `print.pause`, and `print.resume` specifically are sent at **QoS 1** "for priority delivery," implying the firmware/protocol expects or benefits from at-least-once delivery for these three commands.

**Assessment:** a direct disagreement if both describe the same wire-level expectation. Since ha-bambulab's client demonstrably works using QoS 0 for stop/pause/resume too, either QoS is a *client's choice* the printer doesn't actually require (the printer likely doesn't inspect or care about the MQTT QoS an incoming command was sent with — the broker/protocol layer doesn't expose that to a subscriber), or OpenBambuAPI is describing a recommended-but-optional client best-practice rather than an observed firmware requirement. Treat QoS 1 for these three commands as a "helps robustness, not verified as required" recommendation.

## 4. `sequence_id` handling

- **ha-bambulab** ([`local-mqtt/connection.md`](../ha-bambulab/local-mqtt/connection.md), [`commands.md`](../ha-bambulab/local-mqtt/commands.md)): hardcodes the literal string `"0"` for every command, never incrementing.
- **bambulabs_api** ([`local-mqtt/commands.md`](../bambulabs_api/local-mqtt/commands.md)): hardcodes a different fixed literal, `"10000000"`, for every command.
- **OpenBambuAPI** ([`local-mqtt/connection.md`](../OpenBambuAPI/local-mqtt/connection.md)): documents `sequence_id` as "a client-assigned request identifier. The client is expected to increment it by 1 for each command it sends," used to correlate a report with the request that produced it, since the printer echoes the same value back.

**Assessment:** both working, shipped clients hardcode a constant value and function correctly, which strongly suggests the printer does **not** actually require unique/incrementing `sequence_id`s to process commands — it simply echoes back whatever it was given. OpenBambuAPI's incrementing recommendation is best understood as good client-side practice for *correlating* concurrent requests to their reports when a client has multiple in-flight commands (which neither ha-bambulab nor bambulabs_api's simpler command patterns need), not a firmware-enforced requirement. Implementers issuing multiple concurrent commands should increment it for correlation; simple sequential-command clients can safely hardcode it as both existing libraries do.

## 5. Connect-time full-refresh handshake shape

- **ha-bambulab** ([`local-mqtt/connection.md`](../ha-bambulab/local-mqtt/connection.md) §9): publishes **two separate** messages on every (re)connect — `GET_VERSION` (`{"info": {"sequence_id": "0", "command": "get_version"}}`) followed by `PUSH_ALL` (`{"pushing": {"sequence_id": "0", "command": "pushall"}}`).
- **bambulabs_api** ([`local-mqtt/connection.md`](../bambulabs_api/local-mqtt/connection.md) §6): publishes **one combined** message bundling all three keys together: `{"pushing": {"command": "pushall"}, "info": {"command": "get_version"}, "upgrade": {"command": "get_history"}}`.
- **OpenBambuAPI** ([`local-mqtt/connection.md`](../OpenBambuAPI/local-mqtt/connection.md)): documents the request/report envelope as one-key-per-message (`{"{TYPE}": {...}}`) in its general schema, matching ha-bambulab's shape rather than bambulabs_api's, but doesn't explicitly describe the connect-time handshake sequence.

**Assessment:** the printer's MQTT broker/topic model doesn't inherently forbid multiple top-level keys in one JSON payload — this looks like it comes down to whether the firmware's message parser accepts a combined multi-key payload at all, which neither client's docs confirm was tested against the other's approach. Since both are shipped, working clients, the likely truth is the firmware accepts both forms (it probably parses each top-level key independently regardless of how many arrive in one message). Treat single-key-per-message as the safer/more universally-compatible form when writing a new client, since it matches the general envelope OpenBambuAPI documents.

## Source

See the per-repo doc citations inlined above for each conflict; the underlying reference source files are:
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/` (client.py, utils.py, and `tests/*.json` fixtures)
- `references/bambulabs_api/bambulabs_api/` (mqtt_client.py and related)
- `references/OpenBambuAPI/mqtt.md`, `references/OpenBambuAPI/tls.md`
