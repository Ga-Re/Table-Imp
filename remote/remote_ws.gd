class_name RemoteWs
extends RefCounted
## WebSocket (RFC 6455) server side for RemoteServer: upgrade handshake + frame codec.
## The server parses the HTTP upgrade request itself (one port, routing + origin check before the upgrade),
## therefore framing is done here instead of WebSocketPeer.accept_stream(), which would consume the request.
## tests/remote_test.gd talks to it with Godot's own WebSocketPeer client (interop check).

const GUID := "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
const MAX_MESSAGE := 65536
const OP_CONT := 0
const OP_TEXT := 1
const OP_BINARY := 2
const OP_CLOSE := 8
const OP_PING := 9
const OP_PONG := 10


static func accept_key(key: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA1)
	ctx.update((key + GUID).to_ascii_buffer())
	return Marshalls.raw_to_base64(ctx.finish())


## Checks an upgrade request (RemoteHttp.parse result). Returns "" if valid, else the reason.
static func check_upgrade(req: Dictionary) -> String:
	var h: Dictionary = req.get("headers", {})
	if str(req.get("method", "")) != "GET":
		return "method"
	if not str(h.get("upgrade", "")).to_lower().contains("websocket"):
		return "upgrade"
	if not str(h.get("connection", "")).to_lower().contains("upgrade"):
		return "connection"
	if str(h.get("sec-websocket-version", "")) != "13":
		return "version"
	var key := str(h.get("sec-websocket-key", ""))
	if key.length() != 24 or Marshalls.base64_to_raw(key).size() != 16:
		return "key"
	return ""


static func is_upgrade(req: Dictionary) -> bool:
	return str((req.get("headers", {}) as Dictionary).get("upgrade", "")).to_lower().contains("websocket")


static func handshake_response(key: String) -> PackedByteArray:
	return RemoteHttp.response(101, "", PackedByteArray(), PackedStringArray([
		"Upgrade: websocket", "Connection: Upgrade", "Sec-WebSocket-Accept: " + accept_key(key)]))


## Parse one frame from buf starting at byte `from` (client frames must be masked unless `require_mask` is false).
## The server parses a whole read with a moving offset and slices its buffer once per poll (remote-fix: slicing
## per frame was O(n²) over a read full of tiny frames).
## -> {status: "more" | "ok" | "error", consumed (bytes of this frame, counted from `from`), fin, opcode,
##     payload (unmasked), code (close code on error)}
static func parse_frame(buf: PackedByteArray, require_mask: bool = true, from: int = 0) -> Dictionary:
	var n := buf.size() - from
	if n < 2:
		return {"status": "more"}
	var b0 := buf[from]
	var b1 := buf[from + 1]
	var fin := (b0 & 0x80) != 0
	if (b0 & 0x70) != 0:
		return {"status": "error", "code": 1002, "reason": "reserved bits"}
	var op := b0 & 0x0F
	if not op in [OP_CONT, OP_TEXT, OP_BINARY, OP_CLOSE, OP_PING, OP_PONG]:
		return {"status": "error", "code": 1002, "reason": "opcode"}
	var masked := (b1 & 0x80) != 0
	if require_mask and not masked:
		return {"status": "error", "code": 1002, "reason": "unmasked client frame"}
	var plen := b1 & 0x7F
	var pos := 2
	if plen == 126:
		if n < 4:
			return {"status": "more"}
		plen = (buf[from + 2] << 8) | buf[from + 3]
		pos = 4
	elif plen == 127:
		if n < 10:
			return {"status": "more"}
		if buf[from + 2] != 0 or buf[from + 3] != 0 or buf[from + 4] != 0 or buf[from + 5] != 0:
			return {"status": "error", "code": 1009, "reason": "too big"}
		plen = (buf[from + 6] << 24) | (buf[from + 7] << 16) | (buf[from + 8] << 8) | buf[from + 9]
		pos = 10
	if op >= 8 and (not fin or plen > 125):
		return {"status": "error", "code": 1002, "reason": "bad control frame"}
	if plen > MAX_MESSAGE:
		return {"status": "error", "code": 1009, "reason": "too big"}
	var mask := PackedByteArray()
	if masked:
		if n < pos + 4:
			return {"status": "more"}
		mask = buf.slice(from + pos, from + pos + 4)
		pos += 4
	if n < pos + plen:
		return {"status": "more"}
	var payload := buf.slice(from + pos, from + pos + plen)
	if masked and plen > 0:
		payload = unmask(payload, mask)
	return {"status": "ok", "consumed": pos + plen, "fin": fin, "opcode": op, "payload": payload}


## XOR with the 4-byte client mask, 32 bits at a time (4× fewer GDScript iterations than byte-wise).
static func unmask(payload: PackedByteArray, mask: PackedByteArray) -> PackedByteArray:
	var plen := payload.size()
	if plen < 16:
		var small := payload.duplicate()
		for i in plen:
			small[i] ^= mask[i & 3]
		return small
	var p := payload.duplicate()
	p.resize(plen + ((4 - plen % 4) % 4))
	var words := p.to_int32_array()
	var m := mask.decode_s32(0)
	for i in words.size():
		words[i] ^= m
	var out := words.to_byte_array()
	out.resize(plen)
	return out


## One unfragmented frame (server -> client: never masked; mask_key for tests acting as a client).
static func frame(opcode: int, payload: PackedByteArray, mask_key: PackedByteArray = PackedByteArray()) -> PackedByteArray:
	var out := PackedByteArray()
	out.append(0x80 | (opcode & 0x0F))
	var m := 0x80 if mask_key.size() == 4 else 0
	var n := payload.size()
	if n < 126:
		out.append(m | n)
	elif n < 65536:
		out.append(m | 126)
		out.append((n >> 8) & 0xFF)
		out.append(n & 0xFF)
	else:
		out.append(m | 127)
		for i in range(7, -1, -1):
			out.append((n >> (i * 8)) & 0xFF)
	if m != 0:
		out.append_array(mask_key)
		var p := payload.duplicate()
		for i in p.size():
			p[i] ^= mask_key[i & 3]
		out.append_array(p)
	else:
		out.append_array(payload)
	return out


static func text_frame(text: String) -> PackedByteArray:
	return frame(OP_TEXT, text.to_utf8_buffer())


static func close_frame(code: int = 1000, why: String = "") -> PackedByteArray:
	var p := PackedByteArray([(code >> 8) & 0xFF, code & 0xFF])
	p.append_array(why.to_utf8_buffer().slice(0, 120))
	return frame(OP_CLOSE, p)
