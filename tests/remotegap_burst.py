#!/usr/bin/env python3
"""remotegap (wave 8): N phones load the remote page AT THE SAME TIME, like a browser does it now:
   connection A: GET / (one bundled document, HTTP keep-alive) — later reused for one more request
   connection B: WebSocket upgrade (same-origin Origin) → auth → "hello" (boot data) + "state"
All phones start behind a barrier (one burst). Every reset / refused / timed-out connection counts as a failure.
Usage: remotegap_burst.py <port> <token> <phones> <runs> <out.json> [legacy]
"legacy" = the wave-7 page load shape for comparison: page, app.js, app.css, icon.svg and /api/boot on five
parallel connections (a browser opens up to six per host), then the WebSocket.
Started by tests/remotegap_test.gd against the app on 127.0.0.1 (loopback only, no external network)."""
import base64, json, os, socket, struct, sys, threading, time

PORT, TOKEN, PHONES, RUNS, OUT = int(sys.argv[1]), sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
LEGACY = "legacy" in sys.argv[6:]
# remoteburst: "spread=<ms>" — phone i starts i × <ms> after the barrier (0 = all at once)
SPREAD_MS = next((float(a[7:]) for a in sys.argv[6:] if a.startswith("spread=")), 0.0)
HOST = "127.0.0.1:%d" % PORT
UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) remotegap-burst-test"


def read_http(s):
    buf = b""
    while b"\r\n\r\n" not in buf:
        d = s.recv(65536)
        if not d:
            raise ConnectionError("closed before the head")
        buf += d
    head, rest = buf.split(b"\r\n\r\n", 1)
    lines = head.decode("latin-1").split("\r\n")
    status = int(lines[0].split(" ")[1])
    hdr = {}
    for ln in lines[1:]:
        k, _, v = ln.partition(":")
        hdr[k.strip().lower()] = v.strip()
    n = int(hdr.get("content-length", "0"))
    while len(rest) < n:
        d = s.recv(65536)
        if not d:
            raise ConnectionError("closed in the body")
        rest += d
    return status, hdr, rest[:n], rest[n:]


def ws_frame(text):
    p = text.encode()
    mask = os.urandom(4)
    head = bytes([0x81])
    n = len(p)
    if n < 126:
        head += bytes([0x80 | n])
    else:
        head += bytes([0x80 | 126]) + struct.pack(">H", n)
    return head + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(p))


def ws_read(s, buf):
    """-> (opcode, payload, rest)"""
    while True:
        if len(buf) >= 2:
            op = buf[0] & 0x0F
            n = buf[1] & 0x7F
            pos = 2
            if n == 126 and len(buf) >= 4:
                n = struct.unpack(">H", buf[2:4])[0]
                pos = 4
            elif n == 127 and len(buf) >= 10:
                n = struct.unpack(">Q", buf[2:10])[0]
                pos = 10
            if n < 126 or pos > 2:
                if len(buf) >= pos + n:
                    return op, buf[pos:pos + n], buf[pos + n:]
        d = s.recv(65536)
        if not d:
            raise ConnectionError("websocket closed")
        buf += d


def phone(i, start, done, res):
    a = b = None
    t0 = 0.0
    stage = "page"
    try:
        start.wait()
        if SPREAD_MS > 0:
            time.sleep(i * SPREAD_MS / 1000.0)
        t0 = time.time()
        if LEGACY:
            extra = []
            for path in ("/app.js", "/app.css", "/icon.svg", "/api/boot"):
                c = socket.create_connection(("127.0.0.1", PORT), timeout=10)
                c.sendall(("GET %s HTTP/1.1\r\nHost: %s\r\nAuthorization: Bearer %s\r\nConnection: close\r\n\r\n" % (path, HOST, TOKEN)).encode())
                extra.append(c)
        a = socket.create_connection(("127.0.0.1", PORT), timeout=10)
        a.sendall(("GET / HTTP/1.1\r\nHost: %s\r\nUser-Agent: %s\r\nAccept: text/html\r\nConnection: keep-alive\r\n\r\n" % (HOST, UA)).encode())
        st, hdr, body, _ = read_http(a)
        if st != 200 or (not LEGACY and (b"<script>" not in body or b'src="app.js"' in body)):
            raise RuntimeError("page %d" % st)
        if LEGACY:
            for c in extra:
                if read_http(c)[0] != 200:
                    raise RuntimeError("legacy file")
                c.close()
        stage = "websocket"
        b = socket.create_connection(("127.0.0.1", PORT), timeout=10)
        key = base64.b64encode(os.urandom(16)).decode()
        b.sendall(("GET /ws HTTP/1.1\r\nHost: %s\r\nUser-Agent: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                   "Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: %s\r\nOrigin: http://%s\r\n\r\n" % (HOST, UA, key, HOST)).encode())
        st, hdr, _, rest = read_http(b)
        if st != 101:
            raise RuntimeError("upgrade %d" % st)
        b.sendall(ws_frame(json.dumps({"type": "auth", "token": TOKEN, "character": ""})))
        seen = set()
        while not {"hello", "state"} <= seen:
            op, payload, rest = ws_read(b, rest)
            if op == 1:
                m = json.loads(payload.decode())
                seen.add(m.get("type"))
                if m.get("type") == "hello" and not m.get("strings"):
                    raise RuntimeError("hello without strings")
        # the page connection is kept alive and reused (e.g. the browser's next request)
        stage = "keep-alive"
        a.sendall(("GET /api/ping HTTP/1.1\r\nHost: %s\r\nConnection: keep-alive\r\n\r\n" % HOST).encode())
        st, _, _, _ = read_http(a)
        if st != 200:
            raise RuntimeError("keep-alive %d" % st)
        res[i] = ["ok", round(time.time() - t0, 3)]
    except Exception as e:  # reset, refused, timeout, protocol error
        res[i] = ["%s (%s): %s" % (type(e).__name__, stage, e), round(time.time() - t0, 3)]
    try:
        done.wait(timeout=20)
    except Exception:
        pass
    for s in (a, b):
        if s is not None:
            try:
                s.close()
            except Exception:
                pass


runs = []
for r in range(RUNS):
    res = [None] * PHONES
    start = threading.Barrier(PHONES)
    done = threading.Barrier(PHONES)
    ts = [threading.Thread(target=phone, args=(i, start, done, res)) for i in range(PHONES)]
    for t in ts:
        t.start()
    for t in ts:
        t.join(30)
    ok = sum(1 for x in res if x and x[0] == "ok")
    errors = sorted(set(x[0] for x in res if x and x[0] != "ok"))
    runs.append({"ok": ok, "phones": PHONES, "max_s": max((x[1] for x in res if x), default=0), "errors": errors})
    time.sleep(1.2)   # the app notices the closed sockets before the next burst
with open(OUT + ".tmp", "w") as f:
    json.dump({"runs": runs}, f)
os.replace(OUT + ".tmp", OUT)
