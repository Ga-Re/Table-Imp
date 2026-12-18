class_name RemoteHttp
extends RefCounted
## Minimal, strict HTTP/1.1 request parser + response builder for the LAN remote server (RemoteServer).
## Never trusts the peer: bounded header / body sizes, only printable ASCII in the head, no chunked bodies,
## no obs-fold, no path traversal. parse() is incremental: call it with everything received so far.
##
## parse(buf) -> {status: "more" | "ok" | "error", code (error: HTTP status), reason, consumed (bytes of this
##   request), method, target, path (percent-decoded), query (Dictionary), headers (lower-case name -> value),
##   body (PackedByteArray), version}

const MAX_HEAD := 8192
const MAX_BODY := 65536
const MAX_HEADERS := 64
const MAX_TARGET := 2048
const METHODS := ["GET", "HEAD", "POST", "OPTIONS", "PUT", "DELETE", "PATCH"]
const REASONS := {
	101: "Switching Protocols", 200: "OK", 204: "No Content", 304: "Not Modified", 400: "Bad Request", 401: "Unauthorized",
	403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 408: "Request Timeout", 409: "Conflict",
	413: "Payload Too Large", 414: "URI Too Long", 426: "Upgrade Required", 429: "Too Many Requests",
	431: "Request Header Fields Too Large", 500: "Internal Server Error", 501: "Not Implemented",
	503: "Service Unavailable", 505: "HTTP Version Not Supported",
}
const _TOKEN_CHARS := "!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"


static func _err(code: int, reason: String) -> Dictionary:
	return {"status": "error", "code": code, "reason": reason, "consumed": 0}


## Index of "\r\n\r\n" in buf (search limited to `limit` bytes), -1 if absent.
static func _find_head_end(buf: PackedByteArray, limit: int) -> int:
	var n := mini(buf.size(), limit)
	var i := 3
	while i < n:
		if buf[i] == 10 and buf[i - 1] == 13 and buf[i - 2] == 10 and buf[i - 3] == 13:
			return i - 3
		i += 1
	return -1


static func _is_token(s: String) -> bool:
	if s.is_empty():
		return false
	for c in s:
		if not _TOKEN_CHARS.contains(c):
			return false
	return true


static func parse(buf: PackedByteArray) -> Dictionary:
	if buf.is_empty():
		return {"status": "more", "consumed": 0}
	# tolerate (RFC 9112 §2.2) empty lines before the request line
	var start := 0
	while start + 1 < buf.size() and buf[start] == 13 and buf[start + 1] == 10:
		start += 2
	var end := _find_head_end(buf.slice(start), MAX_HEAD + 4)
	if end < 0:
		if buf.size() - start > MAX_HEAD:
			return _err(431, "head too large")
		return {"status": "more", "consumed": 0}
	if end > MAX_HEAD:
		return _err(431, "head too large")
	var head_bytes := buf.slice(start, start + end)
	# only printable ASCII + HTAB; CR and LF only as the CRLF line break (remote-fix: a bare LF inside a header
	# line used to survive the CRLF split and could be reflected into a response header)
	var hn := head_bytes.size()
	for i in hn:
		var b := head_bytes[i]
		if b == 13:
			if i + 1 >= hn or head_bytes[i + 1] != 10:
				return _err(400, "bare CR in head")
		elif b == 10:
			if i == 0 or head_bytes[i - 1] != 13:
				return _err(400, "bare LF in head")
		elif (b < 32 and b != 9) or b >= 127:
			return _err(400, "invalid byte in head")
	var lines := head_bytes.get_string_from_ascii().split("\r\n")
	var req_line := lines[0].split(" ")
	if req_line.size() != 3:
		return _err(400, "bad request line")
	var method := req_line[0]
	var target := req_line[1]
	var version := req_line[2]
	if not _is_token(method):
		return _err(400, "bad method")
	if not METHODS.has(method):
		return _err(501, "method not implemented")
	if version != "HTTP/1.1" and version != "HTTP/1.0":
		return _err(505, "version")
	if target.length() > MAX_TARGET:
		return _err(414, "target too long")
	if not target.begins_with("/"):
		return _err(400, "target must be origin-form")
	var headers: Dictionary = {}
	if lines.size() - 1 > MAX_HEADERS:
		return _err(431, "too many headers")
	for i in range(1, lines.size()):
		var line := lines[i]
		if line.is_empty():
			return _err(400, "empty header line")
		if line.begins_with(" ") or line.begins_with("\t"):
			return _err(400, "obsolete line folding")
		var colon := line.find(":")
		if colon <= 0:
			return _err(400, "bad header")
		var name := line.substr(0, colon)
		if not _is_token(name):
			return _err(400, "bad header name")
		name = name.to_lower()
		var value := line.substr(colon + 1).strip_edges()
		if headers.has(name):
			if name == "content-length" or name == "host":
				if str(headers[name]) != value:
					return _err(400, "conflicting " + name)
				continue
			headers[name] = str(headers[name]) + ", " + value
		else:
			headers[name] = value
	if version == "HTTP/1.1" and not headers.has("host"):
		return _err(400, "missing host")
	if headers.has("transfer-encoding"):
		return _err(501, "transfer-encoding not supported")
	var body_len := 0
	if headers.has("content-length"):
		var cl := str(headers["content-length"])
		if cl.is_empty() or cl.length() > 9 or not cl.is_valid_int() or cl.begins_with("-") or cl.begins_with("+"):
			return _err(400, "bad content-length")
		body_len = cl.to_int()
		if body_len > MAX_BODY:
			return _err(413, "body too large")
	var body_start := start + end + 4
	if buf.size() < body_start + body_len:
		return {"status": "more", "consumed": 0}
	var raw_path := target
	var raw_query := ""
	var q := target.find("?")
	if q >= 0:
		raw_path = target.substr(0, q)
		raw_query = target.substr(q + 1)
	var hash_i := raw_query.find("#")
	if hash_i >= 0:
		raw_query = raw_query.substr(0, hash_i)
	var decoded: Variant = url_decode(raw_path)
	if decoded == null:
		return _err(400, "bad path")
	var path: String = decoded
	if path.is_empty() or not path.begins_with("/") or _has_control(path):
		return _err(400, "bad path")
	for seg in path.split("/"):
		if seg == ".." or seg.contains("\\"):
			return _err(400, "path traversal")
	var query := parse_query(raw_query)
	if query.has("__invalid"):
		return _err(400, "bad query")
	return {
		"status": "ok", "code": 200, "consumed": body_start + body_len, "method": method, "target": target,
		"path": path, "query": query, "headers": headers, "version": version,
		"body": buf.slice(body_start, body_start + body_len),
	}


static func _has_control(s: String) -> bool:
	for i in s.length():
		if s.unicode_at(i) < 32 or s.unicode_at(i) == 127:
			return true
	return false


## Percent-decoding ("+" stays "+" unless plus_space: the query decoder maps it to a space).
## null on malformed escapes or invalid UTF-8.
static func url_decode(s: String, plus_space: bool = false) -> Variant:
	if not s.contains("%") and not (plus_space and s.contains("+")):
		return s
	var bytes := PackedByteArray()
	var raw := s.to_utf8_buffer()
	var i := 0
	while i < raw.size():
		var c := raw[i]
		if c == 37:   # %
			if i + 2 >= raw.size():
				return null
			var hx := raw.slice(i + 1, i + 3).get_string_from_ascii()
			if not hx.is_valid_hex_number(false):
				return null
			var v := hx.hex_to_int()
			if v < 32 or v == 127:
				return null              # no encoded control characters (NUL, CR, LF …)
			bytes.append(v)
			i += 3
			continue
		bytes.append(32 if (plus_space and c == 43) else c)
		i += 1
	if not valid_utf8(bytes):
		return null
	return bytes.get_string_from_utf8()


static func parse_query(q: String) -> Dictionary:
	var out: Dictionary = {}
	if q.is_empty():
		return out
	var pairs := q.split("&")
	if pairs.size() > 32:
		out["__invalid"] = true
		return out
	for p in pairs:
		if p.is_empty():
			continue
		var eq := p.find("=")
		var k: Variant = url_decode(p.substr(0, eq) if eq >= 0 else p, true)
		var v: Variant = url_decode(p.substr(eq + 1), true) if eq >= 0 else ""
		if k == null or v == null:
			out["__invalid"] = true
			return out
		out[str(k)] = str(v)
	return out


## Strict UTF-8 validation (no overlongs, no surrogates, max U+10FFFF) — avoids engine error spam on bad input.
static func valid_utf8(b: PackedByteArray) -> bool:
	var i := 0
	var n := b.size()
	while i < n:
		var c := b[i]
		if c < 0x80:
			i += 1
			continue
		var need := 0
		var minv := 0
		var v := 0
		if c >= 0xC2 and c <= 0xDF:
			need = 1
			minv = 0x80
			v = c & 0x1F
		elif c >= 0xE0 and c <= 0xEF:
			need = 2
			minv = 0x800
			v = c & 0x0F
		elif c >= 0xF0 and c <= 0xF4:
			need = 3
			minv = 0x10000
			v = c & 0x07
		else:
			return false
		if i + need >= n:
			return false
		for k in range(1, need + 1):
			var cc := b[i + k]
			if (cc & 0xC0) != 0x80:
				return false
			v = (v << 6) | (cc & 0x3F)
		if v < minv or v > 0x10FFFF or (v >= 0xD800 and v <= 0xDFFF):
			return false
		i += need + 1
	return true


static func reason(code: int) -> String:
	return str(REASONS.get(code, "Status"))


## Full response bytes. headers: extra "Name: value" lines.
static func response(code: int, content_type: String = "", body: PackedByteArray = PackedByteArray(), headers: PackedStringArray = PackedStringArray(), keep_alive: bool = true, head_only: bool = false) -> PackedByteArray:
	var lines := PackedStringArray()
	lines.append("HTTP/1.1 %d %s" % [code, reason(code)])
	lines.append("Server: " + Http.USER_AGENT)
	if not content_type.is_empty():
		lines.append("Content-Type: " + content_type)
	if code != 101 and code != 204 and code != 304:
		lines.append("Content-Length: %d" % body.size())
	lines.append("Cache-Control: no-store")
	lines.append("X-Content-Type-Options: nosniff")
	lines.append("Referrer-Policy: no-referrer")
	lines.append("X-Frame-Options: DENY")
	if code != 101:
		lines.append("Connection: " + ("keep-alive" if keep_alive else "close"))
	for h in headers:
		lines.append(h)
	var out := ("\r\n".join(lines) + "\r\n\r\n").to_ascii_buffer()
	if not head_only:
		out.append_array(body)
	return out


static func text_response(code: int, text: String, keep_alive: bool = true) -> PackedByteArray:
	return response(code, "text/plain; charset=utf-8", text.to_utf8_buffer(), PackedStringArray(), keep_alive)


static func json_response(code: int, data: Variant, keep_alive: bool = true) -> PackedByteArray:
	return response(code, "application/json; charset=utf-8", JSON.stringify(data).to_utf8_buffer(), PackedStringArray(), keep_alive)


static func mime_for(path: String) -> String:
	match path.get_extension().to_lower():
		"html": return "text/html; charset=utf-8"
		"css": return "text/css; charset=utf-8"
		"js": return "text/javascript; charset=utf-8"
		"json": return "application/json; charset=utf-8"
		"svg": return "image/svg+xml"
		"png": return "image/png"
		"jpg", "jpeg": return "image/jpeg"
		"webp": return "image/webp"
		"gif": return "image/gif"
		"apng": return "image/apng"
	return "application/octet-stream"
