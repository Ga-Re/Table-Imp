#!/usr/bin/env python3
"""Screenshot of a page in headless Microsoft Edge through the DevTools protocol (stdlib only), in REAL time —
the remote web app boots over its WebSocket, which Edge's --virtual-time-budget does not wait for.
Usage: remotegap_cdp_shot.py <url> <out.png> <width> <height> <wait_seconds> [JavaScript run before the picture, its result goes to <out.png>.txt]
Loopback only; temporary profile; Edge is closed afterwards. Used by tests/remotegap_shot.gd."""
import base64, json, os, shutil, socket, struct, subprocess, sys, tempfile, time, urllib.request

EDGE = "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
url, out, w, h, wait = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), float(sys.argv[5])

s = socket.socket()
s.bind(("127.0.0.1", 0))
port = s.getsockname()[1]
s.close()
prof = tempfile.mkdtemp(prefix="dmc-edge-cdp-")
proc = subprocess.Popen([EDGE, "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
                         "--disable-sync", "--disable-background-networking", "--disable-component-update",
                         "--disable-extensions", "--hide-scrollbars", "--user-data-dir=" + prof,
                         "--remote-debugging-address=127.0.0.1", "--remote-debugging-port=%d" % port, "about:blank"],
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


class Ws:
    def __init__(self, ws_url):
        rest = ws_url.split("://", 1)[1]
        hostport, path = rest.split("/", 1)
        host, p = hostport.split(":")
        self.s = socket.create_connection((host, int(p)), timeout=20)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall(("GET /%s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                        "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n" % (path, hostport, key)).encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            buf += self.s.recv(4096)
        self.buf = buf.split(b"\r\n\r\n", 1)[1]
        self.seq = 0

    def send(self, method, params=None):
        self.seq += 1
        p = json.dumps({"id": self.seq, "method": method, "params": params or {}}).encode()
        mask = os.urandom(4)
        n = len(p)
        head = bytes([0x81]) + (bytes([0x80 | n]) if n < 126 else bytes([0x80 | 126]) + struct.pack(">H", n))
        self.s.sendall(head + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(p)))
        want = self.seq
        while True:
            m = self.recv()
            if m.get("id") == want:
                return m

    def recv(self):
        data = b""
        while True:
            while len(self.buf) < 2:
                self.buf += self.s.recv(65536)
            fin = self.buf[0] & 0x80
            n = self.buf[1] & 0x7F
            pos = 2
            if n == 126:
                while len(self.buf) < 4:
                    self.buf += self.s.recv(65536)
                n = struct.unpack(">H", self.buf[2:4])[0]
                pos = 4
            elif n == 127:
                while len(self.buf) < 10:
                    self.buf += self.s.recv(65536)
                n = struct.unpack(">Q", self.buf[2:10])[0]
                pos = 10
            while len(self.buf) < pos + n:
                self.buf += self.s.recv(1 << 20)
            data += self.buf[pos:pos + n]
            self.buf = self.buf[pos + n:]
            if fin:
                return json.loads(data.decode())


try:
    target = None
    for i in range(100):
        try:
            for t in json.loads(urllib.request.urlopen("http://127.0.0.1:%d/json/list" % port, timeout=2).read()):
                if t.get("type") == "page":
                    target = t
                    break
        except Exception:
            pass
        if target:
            break
        time.sleep(0.1)
    ws = Ws(target["webSocketDebuggerUrl"])
    ws.send("Emulation.setDeviceMetricsOverride", {"width": w, "height": h, "deviceScaleFactor": 2, "mobile": w < 700})
    ws.send("Page.enable")
    ws.send("Page.navigate", {"url": url})
    time.sleep(wait)
    if len(sys.argv) > 6:
        r = ws.send("Runtime.evaluate", {"expression": sys.argv[6], "awaitPromise": True, "returnByValue": True})
        with open(out + ".txt", "w") as f:
            f.write(json.dumps(r.get("result", {})))
        time.sleep(0.4)
    shot = ws.send("Page.captureScreenshot", {"format": "png"})
    with open(out + ".tmp", "wb") as f:
        f.write(base64.b64decode(shot["result"]["data"]))
    os.replace(out + ".tmp", out)
finally:
    proc.terminate()
    try:
        proc.wait(5)
    except Exception:
        proc.kill()
    shutil.rmtree(prof, ignore_errors=True)
