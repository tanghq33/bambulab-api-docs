# Cloud Infrastructure: Environments, Brokers, and Portals

Bambu Lab runs several parallel deployments of its cloud stack — production plus a chain of
pre-production/QA/dev/stress environments used internally before a release reaches the public API.
The list below was recovered from a runtime memory dump of the Bambu Handy Android APK (i.e. these
hostnames were sitting in the app's process memory at runtime, not published anywhere), so treat the
internal-only entries as unofficial and possibly unstable across app releases.

## API environments

Each environment exposes the same `v1` REST surface (`design-service`, `user-service`,
`iot-service`, etc.) documented in
[`auth-and-account.md`](./auth-and-account.md),
[`device-and-slicer-config.md`](./device-and-slicer-config.md), and
[`project-and-tasks.md`](./project-and-tasks.md), just rooted at a different host.

| Environment | Base URL |
|---|---|
| Production | `https://api.bambulab.com/v1/` |
| Pre-production (US) | `https://api-pre-us.bambulab.net/v1/` |
| Pre-production | `https://api-pre.bambulab.net/v1/` |
| QA | `https://api-qa.bambulab.net/v1/` |
| Dev | `https://api-dev.bambulab.net/v1/` |
| Stress testing | `https://api-stress.bambulab.net/v1/` |

## MQTT brokers

These are the cloud MQTT broker hostnames the app can be pointed at, split by region/environment.
Connection mechanics (auth, topics, envelope) — including how the `u_{USER_ID}` cloud MQTT username
is derived from the `design-user-service/my/preference` account endpoint documented in
[`device-and-slicer-config.md`](./device-and-slicer-config.md) — are documented in the cloud-broker
section of [`../local-mqtt/connection.md`](../local-mqtt/connection.md); this page only inventories
the broker addresses.

| Broker hostname | Notes |
|---|---|
| `cn.mqtt.bambulab.com` | China region |
| `us.mqtt.bambulab.com` | US region |
| `mqtt.bambu-lab.com` | Legacy / global |
| `stress-us.mqtt.bambu-lab.com` | Stress testing |

### MQTT log topics

Separate from the per-device `device/{DEVICE_ID}/report` / `device/{DEVICE_ID}/request` command
topics, the broker also carries a set of logging-oriented topics keyed by device ID:

| Topic pattern | Purpose |
|---|---|
| `/logs/mqtt/{deviceId}` | Log stream for a specific device |
| `/logs/mqtt/device_ids` | Enumeration of device IDs with log activity |
| `/logs/mqtt/status/{deviceId}` | Status channel for a specific device's log stream |

## Internal portals

Web portals used by Bambu Lab staff/partners against the non-production environments above, plus
MakerWorld's internal "hub" management portals.

| Host | Purpose |
|---|---|
| `portal-dev.bambulab.net` | Developer portal |
| `portal-pre.bambulab.net` | Pre-production portal |
| `portal-qa.bambulab.net` | QA portal |
| `makerhub-dev.bambulab.net` | MakerWorld hub, dev environment |
| `makerhub-pre.bambulab.net` | MakerWorld hub, pre-production |
| `makerhub-pre-us.bambulab.net` | MakerWorld hub, pre-production (US) |
| `makerhub-qa.bambulab.net` | MakerWorld hub, QA |

## Support domains

| Domain | Notes |
|---|---|
| `support.bambulab.com` | Production (global) |
| `support.bambulab.cn` | Production (China) |
| `pre-support.bambulab.net` | Pre-production |
| `pre-support-us.bambulab.net` | Pre-production (US) |
| `test-support.bambulab.net` | Test environment |

## Store domains

Regional storefronts, one hostname per market:

| Domain | Region |
|---|---|
| `us.store.bambulab.com` | United States |
| `eu.store.bambulab.com` | Europe |
| `uk.store.bambulab.com` | United Kingdom |
| `ca.store.bambulab.com` | Canada |
| `au.store.bambulab.com` | Australia |
| `jp.store.bambulab.com` | Japan |
| `asia.store.bambulab.com` | Asia |
| `test2.store.bambulab.com` | Test / staging |

## Feature flags and telemetry

Two paths on the API host handle client-side feature gating and generic event tracking:

| Path | Description |
|---|---|
| `/api/client-sdk/toggles` | Feature flag toggles; wire format is compatible with the Unleash feature-flag system |
| `/api/events` | Generic client event tracking endpoint |

This is distinct from the MakerWorld-specific analytics endpoints (`event.bblmw.com/app2/*`)
documented in [`makerworld-api.md`](./makerworld-api.md).

## TUTK camera protocol (pointer)

The Bambu Handy app also embeds ThroughTek Kalay (TUTK) for peer-to-peer camera streaming directly
to/from the printer, separate from the cloud API/MQTT surface. The source section only inventories
the SDK components observed, without full protocol detail:

| Component | Notes |
|---|---|
| SDK libraries | `libIOTCAPIs`, `libAVAPIs`, `libTUTKGlobalAPIs` |
| Connection functions | `IOTC_Connect_ByUID_Parallel`, `IOTC_Connect_ByUIDEx` |
| Auth modes | `AV_AUTH_PASSWORD`, `AV_AUTH_TOKEN`, `AV_SECURITY_DTLS` |
| Data modes | `IOTC_DATA_TRANSMIT_INTEGRITY_MODE`, `IOTC_DATA_TRANSMIT_COMPATIBILITY_MODE`, `IOTC_DATA_TRANSMIT_ADAPTATION_MODE` |
| Region config | `TUTK_SDK_Set_Region` |

Full TUTK/P2P video protocol detail (session negotiation, stream framing, etc.) is out of scope for
this page — see [`../camera-and-video/cloud-relay-video.md`](../camera-and-video/cloud-relay-video.md),
which also covers how the `ttcode`/`passwd`/`authkey` credentials minted by the
`POST /v1/iot-service/api/user/ttcode` endpoint (documented in
[`project-and-tasks.md`](./project-and-tasks.md)) are used to establish this P2P session.

## Source

- `docs/OpenBambuAPI/cloud-http/infrastructure.md` (full file).
- `references/OpenBambuAPI/cloud-http.md` lines 1035-1119 (Infrastructure: API Environments, MQTT
  Brokers, MQTT Log Topics, Internal Portals, Support Domains, Store Domains, Feature Flags and
  Telemetry, TUTK Camera Protocol)
