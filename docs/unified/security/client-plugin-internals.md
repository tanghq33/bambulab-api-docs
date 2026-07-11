# BambuStudio Network Plugin Internals

BambuStudio ships with a separate "network plugin" binary (the network agent process) that handles
its cloud/MQTT connectivity. That binary embeds a handful of compile-time constants — encryption
keys, IVs, version strings, and a code-signing check — that are identical across every installation
of a given plugin build. None of these are user-specific secrets: anyone can re-extract the same
values from their own local BambuStudio install (e.g. by inspecting the plugin binary or its
runtime behavior). They're documented here purely as static facts useful for inspecting your own
slicer's behavior — for example, decrypting your own local debug logs — not as a way to bypass any
per-user or per-printer protection.

## Debug log encryption

The network plugin writes its internal log stream to files named:

```
~/.config/BambuStudio/log/debug_network_<timestamp>.log.enc
```

(the equivalent per-user BambuStudio data directory on macOS/Windows follows the same naming
pattern)

| Property | Value |
|---|---|
| Underlying format | spdlog binary log stream |
| Encryption | AES-128-ECB |
| Key | `yyuBcftO2jkZeucy` (16-byte ASCII string, embedded in the plugin binary) |

Because the key is a fixed, embedded constant rather than anything derived from the user or
machine, any local install's `.log.enc` files can be decrypted with straightforward AES-128-ECB
decryption (no padding) using that key, then read with `strings` or a small spdlog-aware parser —
the decrypted stream interleaves spdlog's binary format-ID prefixes with the human-readable message
text, and each record starts with a timestamp/level/thread-ID prefix like `[2025-…] [I] [T <tid>]:`
followed by the actual message. This is useful for troubleshooting a slicer's own MQTT/HTTPS
behavior without attaching a debugger.

## Analytics upload encryption

The plugin periodically bundles and uploads `*_track_*.zip.enc` and `*_cache_*.zip.enc` files for
analytics/crash-reporting purposes. These bundles use a different scheme:

| Property | Value |
|---|---|
| Cipher | AES-256-CBC |
| Key (32 bytes) | `IXdE2DUTsO7b6k58rwZn1b0bWHZysj8d` |
| IV candidate 1 (16 bytes) | `p6nTAFdtBS4G4PiE` |
| IV candidate 2 (16 bytes) | `hCUSRUX6huMKP7I9` |

The two 16-byte values appear adjacent to the AES-256 key in the binary and are believed to be the
IVs for the two upload categories (`_track_` bundles vs. `_cache_` bundles), but which constant
pairs with which category hasn't been independently confirmed against a decrypted bundle — treat the
pairing as a working hypothesis to verify against your own captured upload. These constants are
documented mainly for completeness, for anyone who wants to inspect what their own slicer install
is sending before it leaves the machine.

## Plugin self-version string

Internally, the plugin reports its own version independently of the slicer's user-facing version,
e.g.:

```
bambu_network_agent/02.07.00.50
```

A slicer build labeled, say, `02.07.00.55` can ship with a plugin whose internal version string is
`02.07.00.50` — the two version numbers are not kept in lockstep. When correlating bug reports or
log output that concerns the network layer specifically, the plugin's own version string is the
relevant one to look at, not the slicer's displayed version.

## Studio binary verification ("signed studio" gate)

Before the plugin will attach a signature to any outbound `print.*` control command (the signed
`header` envelope documented in
[`x509-certificate-auth.md`](x509-certificate-auth.md)), it first checks that its own host process
is a genuine, Bambu-signed BambuStudio build. This check is what separates read-only behavior from
control behavior post-2025: status/read traffic flows regardless of this check, but an unsigned host
produces control publishes that get silently dropped by the firmware — surfaced to the slicer
internally as `BAMBU_NETWORK_SIGNED_ERROR` (`-26`).

This was observed on Windows, plugin build `02.07.00.x`. The plugin performs an Authenticode check
(via `WinVerifyTrust`) against two separate modules:

| # | Module checked | How it's resolved |
|---|---|---|
| 1 | Host executable (`bambu-studio.exe`) | `GetModuleFileName(NULL)` |
| 2 | `BambuStudio.dll` (the slicer's network-agent code that loads the plugin) | `GetModuleFileName(hDllBase)` |

For each module, the plugin extracts the Authenticode signer's certificate and compares it against
a pinned publisher identity:

| Field | Pinned value |
|---|---|
| Subject | `Shanghai Lunkuo Technology Co., Ltd` (older plugin builds instead pinned `Shenzhen Tuozhu Technology Co., Ltd.`, whose signing cert expired 2026-02-10) |
| Issuer | `GlobalSign GCC R45 EV CodeSigning CA 2020` |

Critically, the comparison is against the certificate's full identity (its public key / SPKI), not
merely a string match on the subject name — a self-signed certificate that copies the same subject,
serial, and issuer text does not pass this check. If either module turns out unsigned or signed by a
different publisher, the plugin logs `process_network_msg, unsigned_studio` (and `add sign info
failed`), and the outgoing command ships unsigned, which the printer firmware then rejects.

There is also a second, independent check performed by the open-source slicer itself before it will
even load the plugin: a same-publisher comparison (`SummarizeSelf()` / `IsSamePublisher()`, in
`src/slic3r/Utils/CertificateVerify.cpp` and `NetworkAgent.cpp`) between the host binary's signer
SPKI and the plugin DLL's signer SPKI. If the host and the plugin were signed by different
publishers, the slicer refuses to load the plugin with `module is from another publisher` and falls
into a plugin-redownload loop instead.

### Implications for custom/forked builds

Because this gate checks against genuine, publicly-known signed binaries rather than anything
secret, a locally-built (unsigned) BambuStudio fork can still read printer status normally, but
cannot get its own control commands signed — unless it arranges to satisfy both checks using
official, already-installed binaries:

- **Check #1 (host executable):** launch using a genuine, version-matched official
  `bambu-studio.exe`. That executable is a thin launcher — it `LoadLibrary`s `BambuStudio.dll` and
  invokes the exported `bambustu_main(int argc, char** argv)` entry point. Since a fork's DLL exports
  the same entry point, the genuine launcher will run it without complaint, satisfying this check.
  Version alignment matters here: mismatching the launcher's version against the plugin's (e.g. a
  `02.06` launcher against a `02.07` plugin) faults inside the signing path once it activates, so the
  exe, `BambuStudio.dll`, and plugin all need to be the same `02.07.00.x` build.
- **Check #2 (`BambuStudio.dll`):** point the plugin's verification of the DLL at the genuine
  official `BambuStudio.dll` rather than the fork's — for example, by installing an in-process
  inline hook on `GetModuleFileNameW/A` (and `CryptQueryObject`) before the plugin loads, so that
  when the plugin resolves the fork's DLL path, the hook instead returns the official DLL's path.

With both checks satisfied this way, the plugin proceeds to self-decrypt its embedded app key and
signs `print.*` commands normally, which the printer then accepts.

This "signed studio" gate is what enforces the X.509 signing requirement described in
[`x509-certificate-auth.md`](x509-certificate-auth.md) at the client-plugin level — the certificate
exchange, envelope construction, and per-command-class auth requirements documented there all
presuppose that this gate has already passed; if it hasn't, the plugin never attempts to attach a
signature in the first place.

## Source

- `docs/OpenBambuAPI/security/client-plugin-internals.md` (full, 132 lines)
- `references/OpenBambuAPI/client-plugin-internals.md` (full, 149 lines)
