# FTP File Access (Implicit FTPS, port 990)

`bambulabs_api` exposes the printer's onboard FTP file server through `PrinterFTPClient`
(`bambulabs_api/ftp_client.py`), built on Python's stdlib `ftplib.FTP_TLS` plus a small subclass,
`ImplicitFTP_TLS`, that adapts stdlib's *explicit*-FTPS-only client to the printer's *implicit*
FTPS server. This document covers both classes in full.

## 1. `ImplicitFTP_TLS` — implicit FTPS support

### 1.1 Implicit vs. explicit FTPS

Python's stdlib `ftplib.FTP_TLS` implements *explicit* FTPS: it opens a plain-text control
connection first, then the caller issues `AUTH TLS` to upgrade it. Bambu printers instead speak
*implicit* FTPS: the TCP connection is TLS-encrypted from the very first byte, with no plaintext
negotiation step, conventionally on port 990. `ImplicitFTP_TLS` bridges this gap without
reimplementing `ftplib` — it does so purely by intercepting the socket assignment and the data
connection setup.

### 1.2 `sock` property override

```python
@property
def sock(self):
    return self._sock

@sock.setter
def sock(self, value):
    if value is not None and not isinstance(value, ssl.SSLSocket):
        value = self.context.wrap_socket(value)
    self._sock = value
```

`ftplib.FTP.connect()` internally does `self.sock = socket.create_connection(...)`, assigning a
plain `socket.socket`. By overriding the `sock` property, `ImplicitFTP_TLS` intercepts that
assignment: any value that isn't already an `ssl.SSLSocket` is transparently wrapped via
`self.context.wrap_socket(value)` before being stored. This means the *first* socket ever assigned
(the control connection, created by plain `connect()`) is TLS-wrapped immediately, achieving
implicit FTPS without overriding `connect()` itself. `self._sock` starts as `None`
(set in `__init__`), and an `unwrap: bool = False` constructor-only flag is stored on the instance
(used later by the custom `storbinary`, §1.4).

### 1.3 `ntransfercmd` override — TLS on the data channel

```python
def ntransfercmd(self, cmd, rest=None):
    conn, size = ftplib.FTP.ntransfercmd(self, cmd, rest)
    if self._prot_p:
        conn = self.context.wrap_socket(conn, server_hostname=self.host,
                                        session=self.sock.session)
    return conn, size
```

FTP uses a *second* TCP connection (the "data connection") for actual file transfers and
directory listings, separate from the control connection. `ntransfercmd` calls the base
`ftplib.FTP.ntransfercmd` (bypassing `FTP_TLS`'s own version) to open that plain data socket, then
— **only if `self._prot_p` is set** (i.e. only after the caller has issued `PROT P` via
`prot_p()`) — wraps it in TLS too, reusing the control connection's already-established SSL
`session` (`self.sock.session`) so the printer can resume the session rather than perform a full
handshake per transfer. If `PROT P` was never issued, the data connection is returned unencrypted.
`server_hostname` is passed as `self.host`, the FTP server address used to `connect()`.

### 1.4 Custom `storbinary`

```python
def storbinary(self, cmd, fp, blocksize=8192, callback=None, rest=None):
```

Overrides `ftplib.FTP`'s `storbinary` (upload) with FTPS-specific handling:

1. Sends `TYPE I` (binary/image mode) via `voidcmd`.
2. Opens the data connection with `transfercmd(cmd, rest)` — which, since `ImplicitFTP_TLS`
   overrides `ntransfercmd` (§1.3), returns a TLS-wrapped socket when `PROT P` is active.
3. Reads from the local file object `fp` in `blocksize`-sized chunks (default `8192`, but every
   caller in `PrinterFTPClient` explicitly passes `32768` — see §2.3) and `sendall`s each chunk,
   invoking `callback(buf)` after each chunk if one was supplied.
4. After the loop, **conditionally** calls `conn.unwrap()` on the data socket: only if the socket
   is an `ssl.SSLSocket` *and* `self.unwrap` is `True`. The source comment marks this as "Fix for
   `storbinary` waiting indefinitely for response message from server" — i.e. some printers hang
   after upload unless the TLS layer on the data connection is explicitly torn down before reading
   the final FTP response.
5. `finally: conn.close()` always closes the data connection.
6. Returns `self.voidresp()` (reads the final `226`-style status response on the control
   connection).

**Notable quirk:** the `unwrap` constructor flag defaults to `False`, and `PrinterFTPClient`
constructs `ImplicitFTP_TLS()` with no arguments (§2.1) — so this "unwrap to avoid a hang" fix is
present in the code but **not enabled** by default in `bambulabs_api`'s own usage. Whether uploads
hang on the affected printers in practice is not something this client's default configuration
guards against.

## 2. `PrinterFTPClient`

### 2.1 Construction and connection parameters

| Parameter | Default | Meaning |
|---|---|---|
| `server_ip` | *(required)* | Printer's LAN IP |
| `access_code` | *(required)* | Printer's LAN access code, used as the FTP password |
| `user` | `'bblp'` | FTP username (fixed Bambu Lab account, same as MQTT/camera) |
| `port` | `990` | Implicit-FTPS port |

`__init__` creates one `self.ftps = ImplicitFTP_TLS()` instance (default `SSLContext`, `unwrap`
left at its `False` default) and stores the connection parameters; it does not connect
immediately.

### 2.2 `connect_and_run` decorator

Every public data-access method (`upload_file`, `list_directory`, `download_file`, `delete_file`)
is wrapped in the static decorator `connect_and_run`, which performs the full connect/login/close
lifecycle around the wrapped method body:

```python
def wrapper(self, *args, **kwargs):
    self.ftps.connect(host=self.server_ip, port=self.port)
    self.ftps.login(self.user, self.access_code)
    self.ftps.prot_p()
    try:
        return func(self, *args, **kwargs)
    except Exception as e:
        logger.error(f"Failed to execute function: {e}")
    finally:
        self.ftps.close()
```

Sequence per call: `connect(host, port)` → `login(user, access_code)` → `prot_p()` (enables `PROT
P`, i.e. TLS protection on the *data* channel — required for `ntransfercmd`'s TLS wrap in §1.3 to
actually engage) → run the wrapped method → **always** `close()` the connection in a `finally`,
regardless of success or failure.

**Behavior worth flagging explicitly:** the `try/except` around `func(...)` catches *any*
`Exception` raised by the wrapped method and only **logs** it (`logger.error(...)`) — it does not
re-raise. Combined with there being no `else`/return-value contract for the error path, this means
`wrapper` returns `None` on failure rather than propagating the original exception. A caller of
e.g. `upload_file()` or `delete_file()` that doesn't check the return value (or that expects
FTP errors like a permission failure or a missing file to surface as a Python exception) will
silently get `None` back instead — the failure is only visible in logs, not in the call's
exception flow. Every `connect_and_run`-wrapped method inherits this behavior.

### 2.3 Method reference

| Method | FTP command(s) | Signature | Behavior |
|---|---|---|---|
| `upload_file` | `STOR` | `(file: BinaryIO, file_path: str) -> str` | Calls `self.ftps.storbinary(f'STOR {file_path}', file, blocksize=32768, callback=...)`; the callback just logs bytes uploaded at debug level. Uses the custom `storbinary` from §1.4 (`TYPE I`, 32768-byte chunks — larger than the class default of 8192) |
| `list_directory` | `LIST` | `(path: str \| None = None) -> tuple[str, list[str]]` | Runs `retrlines(f'LIST {path or ""}', lines.append)`; returns `(ftp_result_string, list_of_raw_LIST_lines)`. With `path=None`, lists the FTP root |
| `list_images_dir` | `LIST image` | `() -> tuple[str, list[str]]` | `list_directory("image")` — the printer's still-image/preview directory |
| `list_cache_dir` | `LIST cache` | `() -> tuple[str, list[str]]` | `list_directory("cache")` — cloud/MakerWorld-originated project-file cache |
| `list_timelapse_dir` | `LIST timelapse` | `() -> tuple[str, list[str]]` | `list_directory("timelapse")` — timelapse video files |
| `list_logger_dir` | `LIST logger` | `() -> tuple[str, list[str]]` | `list_directory("logger")` — printer log files |
| `last_image_print` | `LIST image` + `RETR` | `() -> ImageFile \| None` | Lists `image/`, takes the **last** entry in the returned line list (`img_dir[-1]`), extracts the filename by `.split(" ")[-1]` on that raw `LIST` line (i.e. takes the last whitespace-separated token — standard Unix `LIST` output ends each line with the filename, but this is fragile against filenames containing spaces), downloads `image/{filename}` via `download_file`, and opens the resulting bytes with `PIL.Image.open`. Returns `None` if the image directory listing is empty |
| `download_file` | `RETR` | `(file_path: str, blocksize: int = 524288) -> BytesIO` | Calls `self.ftps.retrbinary(f'RETR {file_path}', b.write, blocksize=blocksize)` into a fresh `BytesIO`, then returns it (caller is responsible for seeking back to 0 before reading, since the buffer's position is left at the end after writes). Default block size (524288 = 512 KiB) is far larger than the upload block size (32768) |
| `delete_file` | `DELE` | `(file_path: str) -> str` | Calls `self.ftps.delete(file_path)`; logs the deletion at info level first |
| `close` | `QUIT` | `() -> None` | Calls `self.ftps.quit()` directly — **not** wrapped by `connect_and_run`, so this is meant for closing a connection the caller opened by some means outside the decorator's own connect/close lifecycle. In normal usage every other method already closes its own connection in `connect_and_run`'s `finally`, making explicit calls to `close()` largely redundant unless the shared `self.ftps` object was used directly (e.g. via `self.ftps` attribute access bypassing the wrapper methods) |

All four known top-level printer directories exposed by the convenience listing methods are:
`image`, `cache`, `timelapse`, `logger`.

### 2.4 Connection lifecycle per call

Because `connect_and_run` opens a brand-new connection (`connect` → `login` → `prot_p`) and closes
it (`close`) around **every single call** to a decorated method, `PrinterFTPClient` performs no
connection pooling or reuse across calls — each `upload_file()`, `list_directory()`,
`download_file()`, or `delete_file()` invocation is its own independent FTP session from the
printer's perspective. `last_image_print()` itself calls two decorated methods
(`list_images_dir()` then `download_file()`), so a single `last_image_print()` call opens and
closes **two** separate FTP connections in sequence, not one.

## Source

- `references/bambulabs_api/bambulabs_api/ftp_client.py`
  - `ImplicitFTP_TLS` class — `__init__`, `ntransfercmd`, `sock` property, `storbinary` (lines 16-62)
  - `PrinterFTPClient.__init__` (lines 66-76)
  - `PrinterFTPClient.connect_and_run` decorator (lines 78-101)
  - `PrinterFTPClient.upload_file` (lines 103-106)
  - `PrinterFTPClient.list_directory` / `list_images_dir` / `list_cache_dir` /
    `list_timelapse_dir` / `list_logger_dir` (lines 108-163)
  - `PrinterFTPClient.last_image_print` (lines 165-180)
  - `PrinterFTPClient.download_file` (lines 182-200)
  - `PrinterFTPClient.delete_file` (lines 202-205)
  - `PrinterFTPClient.close` (lines 207-208)
