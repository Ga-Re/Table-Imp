class_name SyncHttp
extends RefCounted
## Binary HTTP for the sync providers' pictures (wave 9, syncimg). The foundation's Http.fetch sends text bodies only;
## picture uploads (Joplin resources, Notion file uploads) need raw bytes and multipart/form-data. Same honest
## identification as everywhere (Http.USER_AGENT), no cookies, no forged headers. Main thread only (coroutine).

const USER_AGENT: String = preload("res://core/http.gd").USER_AGENT


## -> {ok, code, headers (lower-case keys), body: PackedByteArray, error}
static func fetch_raw(url: String, method: int = HTTPClient.METHOD_GET, headers: Array = [], body: PackedByteArray = PackedByteArray(), timeout: float = 120.0) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return {"ok": false, "code": 0, "headers": {}, "body": PackedByteArray(), "error": "no scene tree"}
	var req := HTTPRequest.new()
	req.timeout = timeout
	req.use_threads = true
	req.max_redirects = 4
	tree.root.add_child(req)
	var hdrs := PackedStringArray(["User-Agent: " + USER_AGENT])
	for h in headers:
		hdrs.append(str(h))
	var err := req.request_raw(url, hdrs, method, body)
	if err != OK:
		req.queue_free()
		return {"ok": false, "code": 0, "headers": {}, "body": PackedByteArray(), "error": error_string(err)}
	var r: Array = await req.request_completed
	req.queue_free()
	var out_h := {}
	for line: String in r[2]:
		var i := line.find(":")
		if i > 0:
			out_h[line.substr(0, i).strip_edges().to_lower()] = line.substr(i + 1).strip_edges()
	var code: int = r[1]
	var ok: bool = r[0] == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300
	var error := ""
	if r[0] != HTTPRequest.RESULT_SUCCESS:
		error = I18n.t("Network error (%d)") % r[0]
	elif not ok:
		error = "HTTP %d" % code
	return {"ok": ok, "code": code, "headers": out_h, "body": r[3], "error": error}


## multipart/form-data body. parts: [{name, text?} | {name, filename, content_type, bytes}] in this order.
## -> {content_type, body}
static func multipart(parts: Array) -> Dictionary:
	var boundary := "----TableImp%08x%08x" % [randi(), randi()]
	var body := PackedByteArray()
	for p: Dictionary in parts:
		var head := "--%s\r\nContent-Disposition: form-data; name=\"%s\"" % [boundary, str(p["name"])]
		if p.has("filename"):
			head += "; filename=\"%s\"" % _quote(str(p["filename"]))
			head += "\r\nContent-Type: %s" % str(p.get("content_type", "application/octet-stream"))
		head += "\r\n\r\n"
		body.append_array(head.to_utf8_buffer())
		if p.has("bytes"):
			body.append_array(p["bytes"])
		else:
			body.append_array(str(p.get("text", "")).to_utf8_buffer())
		body.append_array("\r\n".to_utf8_buffer())
	body.append_array(("--%s--\r\n" % boundary).to_utf8_buffer())
	return {"content_type": "multipart/form-data; boundary=" + boundary, "body": body, "boundary": boundary}


## File names in a Content-Disposition header: no quotes / line breaks; non-ASCII stays UTF-8 (RFC 7578 §4.2).
static func _quote(name: String) -> String:
	return name.replace("\"", "'").replace("\r", " ").replace("\n", " ").replace("\\", "_")


## Parsed JSON of a raw answer (null when it is none).
static func json(res: Dictionary) -> Variant:
	var t := (res.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
	if t.is_empty():
		return null
	var j := JSON.new()
	return j.data if j.parse(t) == OK else null
