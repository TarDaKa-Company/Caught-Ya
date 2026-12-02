"""Secure (https) server for testing Caught Ya! on a phone over Wi-Fi.

Phone browsers only allow the camera on https pages, and an https page can
only talk to an https backend. This serves the phone build of the app and
passes Supabase requests (/auth, /rest, /storage, /realtime, /functions)
through to local Supabase, all on one https address.

    python3 tool/phone_server.py [port] [web_dir]

Defaults: port 8443, web_dir build/web_phone. Needs .phone/cert.pem and
.phone/key.pem (see README, "Test on your phone").
"""

import asyncio
import mimetypes
import os
import ssl
import sys
from urllib.parse import unquote, urlsplit

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8443
WEB = os.path.realpath(
    os.path.join(ROOT, sys.argv[2] if len(sys.argv) > 2 else "build/web_phone")
)
SUPABASE = ("127.0.0.1", 54321)
API = ("/auth/", "/rest/", "/storage/", "/realtime/", "/functions/")


async def read_head(reader):
    head = await reader.readuntil(b"\r\n\r\n")
    lines = head.decode("latin-1").split("\r\n")
    method, target, version = lines[0].split(" ", 2)
    headers = []
    for line in lines[1:]:
        if line:
            name, _, value = line.partition(":")
            headers.append((name.strip(), value.strip()))
    return method, target, version, headers


def header(headers, name):
    for k, v in headers:
        if k.lower() == name:
            return v
    return None


async def pipe(reader, writer):
    try:
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
    except (ConnectionError, asyncio.IncompleteReadError):
        pass
    finally:
        try:
            writer.close()
        except Exception:
            pass


async def to_supabase(method, target, version, headers, reader, writer):
    """One request per connection; websockets stay open as a raw pipe."""
    upgrade = (header(headers, "upgrade") or "").lower() == "websocket"
    up_reader, up_writer = await asyncio.open_connection(*SUPABASE)
    kept = [
        (k, v)
        for k, v in headers
        if k.lower() not in ("connection", "keep-alive", "proxy-connection")
    ]
    kept.append(("Connection", "Upgrade" if upgrade else "close"))
    kept.append(("X-Forwarded-Proto", "https"))
    head = f"{method} {target} {version}\r\n" + "".join(
        f"{k}: {v}\r\n" for k, v in kept
    )
    up_writer.write(head.encode("latin-1") + b"\r\n")

    if upgrade:
        await asyncio.gather(pipe(reader, up_writer), pipe(up_reader, writer))
        return

    length = int(header(headers, "content-length") or 0)
    if length:
        up_writer.write(await reader.readexactly(length))
    elif (header(headers, "transfer-encoding") or "").lower() == "chunked":
        while True:
            size_line = await reader.readuntil(b"\r\n")
            up_writer.write(size_line)
            size = int(size_line.split(b";")[0], 16)
            up_writer.write(await reader.readexactly(size + 2))
            if size == 0:
                break
    await up_writer.drain()
    await pipe(up_reader, writer)
    up_writer.close()


async def static(target, writer):
    path = unquote(urlsplit(target).path)
    file = os.path.realpath(os.path.join(WEB, path.lstrip("/")))
    if os.path.isdir(file):
        file = os.path.join(file, "index.html")
    if not file.startswith(WEB + os.sep) or not os.path.isfile(file):
        body, status, kind = b"Not found", "404 Not Found", "text/plain"
    else:
        with open(file, "rb") as f:
            body = f.read()
        status = "200 OK"
        kind = mimetypes.guess_type(file)[0] or "application/octet-stream"
        if file.endswith(".mjs"):
            kind = "text/javascript"
    writer.write(
        (
            f"HTTP/1.1 {status}\r\nContent-Type: {kind}\r\n"
            f"Content-Length: {len(body)}\r\nCache-Control: no-cache\r\n"
            "Connection: close\r\n\r\n"
        ).encode()
        + body
    )
    await writer.drain()
    writer.close()


async def handle(reader, writer):
    try:
        method, target, version, headers = await read_head(reader)
        if urlsplit(target).path.startswith(API):
            await to_supabase(method, target, version, headers, reader, writer)
        else:
            await static(target, writer)
    except (ConnectionError, asyncio.IncompleteReadError, ValueError, ssl.SSLError):
        writer.close()


async def main():
    if not os.path.isdir(WEB):
        sys.exit(f"No app build at {WEB}. Build it first (see README).")
    tls = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
    tls.load_cert_chain(
        os.path.join(ROOT, ".phone/cert.pem"), os.path.join(ROOT, ".phone/key.pem")
    )
    server = await asyncio.start_server(handle, "0.0.0.0", PORT, ssl=tls)
    print(f"Serving {WEB} on https://0.0.0.0:{PORT}", flush=True)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())
