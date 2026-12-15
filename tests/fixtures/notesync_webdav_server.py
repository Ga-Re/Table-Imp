#!/usr/bin/env python3
"""Tiny WebDAV server for tests/sync_webdav_test.gd (wave 7, notesync). Serves ROOT under /dav/ on 127.0.0.1.

  python3 notesync_webdav_server.py PORT ROOT USER PASSWORD [--finite] [--chunked] [--no-etag-on-put] [--plus-raw]
                                    [--ci] [--refuse-move-to NAME] [--digest MD5|SHA-256|MD5-sess] [--stale-after N]

Implements what WebDavProvider uses: PROPFIND (Depth 0/1/infinity; --finite refuses infinity with 403 like
Apache's default), GET (optionally chunked), PUT (If-Match / If-None-Match -> 412), MKCOL (405 if it exists,
409 without parent), MOVE (Destination, Overwrite: F -> 412), DELETE. Basic auth, HTTP/1.1 keep-alive,
strong ETags (md5 of the content). --plus-raw leaves sub-delims like '+' unencoded in hrefs (RFC 3986 allows it).
--ci (wave 8, notesgap) makes path lookups case-insensitive like a server on SMB / Windows / a default macOS volume:
every segment matches an existing entry in any case, the stored names keep their case. --refuse-move-to NAME answers
403 to a MOVE from a temporary "~dmc-rename-" name to a destination named NAME (tests the rollback of a failed
second step of a case-only folder rename).
--digest ALG (wave 8, notesgap) requires HTTP Digest authentication (RFC 7616, qop=auth) instead of Basic; Basic is
refused with a Digest challenge (and a Basic one listed after it, like Apache with both modules). --stale-after N
declares a nonce stale after N requests (the client must retry with the new nonce, without asking for the password).
--tls CERT KEY serves https with the given (self-signed) certificate.
--ctrl PREFIX (wave 8, notesgap-fix): fault injection switched by control files while the server runs:
  PREFIX.refuse  every MOVE whose SOURCE is a temporary rename name ("dmc-rename") is answered 403 (the second step of a
                 case rename AND its rollback fail)
  PREFIX.die     the next MOVE to a temporary rename name is carried out, then the connection is dropped without an
                 answer (a lost response); the file is removed again (one shot)
--refuse-move-to NAME also applies to note files (".dmc-rename-" temporary names), not only to folders.
Only for local tests.
"""
import base64
import email.utils
import hashlib
import os
import shutil
import sys
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from xml.sax.saxutils import escape

PORT = int(sys.argv[1])
ROOT = os.path.abspath(sys.argv[2])
USER = sys.argv[3]
PASSWORD = sys.argv[4]
FINITE = "--finite" in sys.argv
CHUNKED = "--chunked" in sys.argv
NO_ETAG_ON_PUT = "--no-etag-on-put" in sys.argv
PLUS_RAW = "--plus-raw" in sys.argv
CI = "--ci" in sys.argv
REFUSE_TO = sys.argv[sys.argv.index("--refuse-move-to") + 1] if "--refuse-move-to" in sys.argv else None
DIGEST = sys.argv[sys.argv.index("--digest") + 1] if "--digest" in sys.argv else None
STALE_AFTER = int(sys.argv[sys.argv.index("--stale-after") + 1]) if "--stale-after" in sys.argv else 0
NONCES = {}          # nonce -> requests answered with it
DIGEST_STATS = {"challenges": 0, "stale": 0, "ok": 0, "basic_refused": 0}
PREFIX = "/dav/"
CTRL = sys.argv[sys.argv.index("--ctrl") + 1] if "--ctrl" in sys.argv else None


def etag_of(path):
    with open(path, "rb") as f:
        return '"%s"' % hashlib.md5(f.read()).hexdigest()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    # ------------------------------------------------------------ helpers
    def fs_path(self, url_path):
        p = urllib.parse.urlparse(url_path).path
        p = urllib.parse.unquote(p)
        if not p.startswith(PREFIX[:-1]):
            return None
        rel = p[len(PREFIX):] if p.startswith(PREFIX) else ""
        full = os.path.normpath(os.path.join(ROOT, rel))
        if not (full == ROOT or full.startswith(ROOT + os.sep)):
            return None
        if CI:
            cur = ROOT
            for seg in os.path.relpath(full, ROOT).split(os.sep):
                if seg in ("", "."):
                    continue
                names = os.listdir(cur) if os.path.isdir(cur) else []
                hit = seg if seg in names else next((n for n in names if n.lower() == seg.lower()), seg)
                cur = os.path.join(cur, hit)
            full = cur
        return full

    def href_of(self, full):
        rel = os.path.relpath(full, ROOT)
        rel = "" if rel == "." else rel
        safe = "+&()'!$,;=@" if PLUS_RAW else "/"
        h = PREFIX + "/".join(urllib.parse.quote(s, safe=safe) for s in rel.split(os.sep) if s)
        if os.path.isdir(full) and not h.endswith("/"):
            h += "/"
        return h

    def send(self, code, body=b"", headers=None, chunked=False):
        self.send_response(code)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        if chunked:
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            for i in range(0, len(body), 7):
                part = body[i:i + 7]
                self.wfile.write(b"%x\r\n%s\r\n" % (len(part), part))
            self.wfile.write(b"0\r\n\r\n")
        else:
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)

    def read_body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return self.rfile.read(n) if n > 0 else b""

    def authorized(self):
        if self.headers.get("User-Agent", "").find("TableImp") < 0:
            self.read_body()
            self.send(400, b"missing honest user agent")
            return False
        if DIGEST:
            return self.digest_ok()
        want = "Basic " + base64.b64encode(("%s:%s" % (USER, PASSWORD)).encode("utf-8")).decode()
        if self.headers.get("Authorization") != want:
            self.read_body()
            self.send(401, b"", {"WWW-Authenticate": 'Basic realm="test"'})
            return False
        return True

    def digest_challenge(self, stale=False):
        nonce = os.urandom(12).hex()
        NONCES[nonce] = 0
        DIGEST_STATS["stale" if stale else "challenges"] += 1
        ch = 'Digest realm="dav test", qop="auth,auth-int", nonce="%s", opaque="0paque", algorithm=%s' % (nonce, DIGEST)
        if stale:
            ch += ", stale=true"
        self.read_body()
        self.send_response(401)
        self.send_header("WWW-Authenticate", ch)
        self.send_header("WWW-Authenticate", 'Basic realm="dav test"')
        self.send_header("Content-Length", "0")
        self.end_headers()
        return False

    def digest_ok(self):
        auth = self.headers.get("Authorization") or ""
        if not auth.startswith("Digest "):
            if auth.startswith("Basic "):
                DIGEST_STATS["basic_refused"] += 1
            return self.digest_challenge()
        params = {}
        for k, v in urllib.request.parse_keqv_list(urllib.request.parse_http_list(auth[7:])).items():
            params[k] = v
        h = (lambda x: hashlib.sha256(x.encode()).hexdigest()) if DIGEST.startswith("SHA-256") else (lambda x: hashlib.md5(x.encode()).hexdigest())
        nonce = params.get("nonce", "")
        if nonce not in NONCES or params.get("username") != USER or params.get("uri") != self.path or params.get("opaque") != "0paque":
            return self.digest_challenge()
        if params.get("algorithm", "MD5") != DIGEST or params.get("qop") != "auth":
            return self.digest_challenge()
        ha1 = h("%s:dav test:%s" % (USER, PASSWORD))
        if DIGEST.endswith("-sess"):
            ha1 = h("%s:%s:%s" % (ha1, nonce, params.get("cnonce", "")))
        ha2 = h("%s:%s" % (self.command, params["uri"]))
        want = h("%s:%s:%s:%s:auth:%s" % (ha1, nonce, params.get("nc", ""), params.get("cnonce", ""), ha2))
        if params.get("response") != want:
            return self.digest_challenge()
        if STALE_AFTER and NONCES[nonce] >= STALE_AFTER:
            return self.digest_challenge(stale=True)
        NONCES[nonce] += 1
        DIGEST_STATS["ok"] += 1
        return True

    # ------------------------------------------------------------ methods
    def do_PROPFIND(self):
        if not self.authorized():
            return
        self.read_body()
        full = self.fs_path(self.path)
        if full is None or not os.path.exists(full):
            return self.send(404)
        depth = self.headers.get("Depth", "infinity")
        if depth == "infinity" and FINITE:
            return self.send(403, b"<d:error xmlns:d=\"DAV:\"><d:propfind-finite-depth/></d:error>")
        items = [full]
        if os.path.isdir(full) and depth != "0":
            if depth == "1":
                items += [os.path.join(full, n) for n in sorted(os.listdir(full))]
            else:
                for base, dirs, files in os.walk(full):
                    dirs.sort()
                    items += [os.path.join(base, d) for d in dirs] + [os.path.join(base, f) for f in sorted(files)]
        out = ['<?xml version="1.0" encoding="utf-8"?>\n<d:multistatus xmlns:d="DAV:">']
        for it in items:
            st = os.stat(it)
            props = "<d:getlastmodified>%s</d:getlastmodified>" % email.utils.formatdate(st.st_mtime, usegmt=True)
            if os.path.isdir(it):
                props += "<d:resourcetype><d:collection/></d:resourcetype>"
            else:
                props += "<d:resourcetype/><d:getcontentlength>%d</d:getcontentlength><d:getetag>%s</d:getetag>" % (st.st_size, escape(etag_of(it)))
            out.append("<d:response><d:href>%s</d:href><d:propstat><d:prop>%s</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>"
                       "<d:propstat><d:prop><x:unknown xmlns:x=\"urn:x\"/></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat></d:response>"
                       % (escape(self.href_of(it)), props))
        out.append("</d:multistatus>")
        self.send(207, "".join(out).encode("utf-8"), {"Content-Type": "application/xml; charset=utf-8"})

    def do_GET(self):
        if not self.authorized():
            return
        full = self.fs_path(self.path)
        if full is None or not os.path.isfile(full):
            return self.send(404)
        with open(full, "rb") as f:
            data = f.read()
        st = os.stat(full)
        self.send(200, data, {"ETag": etag_of(full), "Last-Modified": email.utils.formatdate(st.st_mtime, usegmt=True),
                              "Content-Type": "text/markdown; charset=utf-8"}, chunked=CHUNKED)

    def do_PUT(self):
        if not self.authorized():
            return
        data = self.read_body()
        full = self.fs_path(self.path)
        if full is None or os.path.isdir(full):
            return self.send(405)
        if not os.path.isdir(os.path.dirname(full)):
            return self.send(409)
        exists = os.path.isfile(full)
        im = self.headers.get("If-Match")
        if im and (not exists or etag_of(full) != im):
            return self.send(412)
        if self.headers.get("If-None-Match") == "*" and exists:
            return self.send(412)
        with open(full, "wb") as f:
            f.write(data)
        hdrs = {} if NO_ETAG_ON_PUT else {"ETag": etag_of(full)}
        self.send(204 if exists else 201, b"", hdrs)

    def do_MKCOL(self):
        if not self.authorized():
            return
        self.read_body()
        full = self.fs_path(self.path)
        if full is None:
            return self.send(403)
        if os.path.exists(full):
            return self.send(405)
        if not os.path.isdir(os.path.dirname(full)):
            return self.send(409)
        os.mkdir(full)
        self.send(201)

    def do_MOVE(self):
        if not self.authorized():
            return
        self.read_body()
        src = self.fs_path(self.path)
        dst = self.fs_path(self.headers.get("Destination", ""))
        if src is None or dst is None:
            return self.send(403)
        if not os.path.exists(src):
            return self.send(404)
        if REFUSE_TO and "dmc-rename-" in os.path.basename(src.rstrip(os.sep)) and os.path.basename(dst.rstrip(os.sep)) == REFUSE_TO:
            return self.send(403)
        if CTRL and os.path.exists(CTRL + ".refuse") and "dmc-rename" in os.path.basename(src.rstrip(os.sep)):
            return self.send(403)
        if CTRL and os.path.exists(CTRL + ".die") and "dmc-rename" in os.path.basename(dst.rstrip(os.sep)):
            if os.path.exists(dst) and self.headers.get("Overwrite", "T") == "F":
                return self.send(412)
            shutil.move(src, dst)
            os.remove(CTRL + ".die")
            self.close_connection = True
            self.wfile.flush()
            self.connection.shutdown(2)
            return
        if os.path.exists(dst) and self.headers.get("Overwrite", "T") == "F":
            return self.send(412)
        if not os.path.isdir(os.path.dirname(dst)):
            return self.send(409)
        shutil.move(src, dst)
        self.send(201)

    def do_DELETE(self):
        if not self.authorized():
            return
        self.read_body()
        full = self.fs_path(self.path)
        if full is None or full == ROOT:
            return self.send(403)
        if not os.path.exists(full):
            return self.send(404)
        if os.path.isdir(full):
            shutil.rmtree(full)
        else:
            os.remove(full)
        self.send(204)


os.makedirs(ROOT, exist_ok=True)
SERVER = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
if "--tls" in sys.argv:
    # --tls CERT KEY (wave 8, notesgap): https with a (self-signed) test certificate
    import ssl
    k = sys.argv.index("--tls")
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(sys.argv[k + 1], sys.argv[k + 2])
    SERVER.socket = ctx.wrap_socket(SERVER.socket, server_side=True)
SERVER.serve_forever()
