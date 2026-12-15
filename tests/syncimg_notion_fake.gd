extends NotionProvider
## Wave 9 (syncimg): Notion API in memory WITH pictures — data source query, page Markdown (v2 style: blocks separated
## by blank lines, hosted pictures as ![caption](pre-signed S3 link whose signature changes on EVERY read)), blocks
## API (children listing, append after_block, delete), File Upload API (create, multipart send, multi-part complete),
## GET /users/me with the workspace's per-file limit, optional 429 answers. Share one `api` dictionary between runs
## (`FakeNotionPics.new(api)`), like NotesSync creates a fresh provider per run.
##
## api: {pages: {id: {title, edited, blocks: [{id, kind "text"|"image", text, file, ext, caption}]}}, files: {file id:
##       {name, bytes}}, uploads: {id: {status, name, bytes, parts}}, clock, sig, limit, recognise (bool: Notion keeps
##       its own signed links as its files), throttle (next N calls answer 429), counters …}

var api: Dictionary


func _init(shared: Dictionary = {}) -> void:
	super({"token": "secret", "data_source_id": "1a2b3c4d00004000800000000000abcd"})
	api = shared
	for k in ["pages", "files", "uploads"]:
		if not api.has(k):
			api[k] = {}
	for k in ["clock", "sig", "seq", "downloads", "upload_posts", "sends", "appends", "deletes", "reads", "throttled", "throttle"]:
		if not api.has(k):
			api[k] = 0
	if not api.has("limit"):
		api["limit"] = 5 * 1024 * 1024
	if not api.has("recognise"):
		api["recognise"] = true


func next_id(prefix: String) -> String:
	api["seq"] = int(api["seq"]) + 1
	var hex := ("%s%d" % [prefix, int(api["seq"])]).md5_text()
	return "%s-%s-%s-%s-%s" % [hex.substr(0, 8), hex.substr(8, 4), hex.substr(12, 4), hex.substr(16, 4), hex.substr(20, 12)]


func signed_url(file_id: String) -> String:
	api["sig"] = int(api["sig"]) + 1
	var f: Dictionary = api["files"][file_id]
	return "https://prod-files-secure.s3.us-west-2.amazonaws.com/9f3e1a2b-0000-4000-8000-00000000space/%s/%s?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Date=2026121%dT000000Z&X-Amz-Signature=%s" % [
		file_id, str(f["name"]).uri_encode(), int(api["sig"]) % 10, ("sig%d" % int(api["sig"])).sha256_text().left(32)]


func touch(pid: String) -> void:
	api["clock"] = int(api["clock"]) + 1
	api["pages"][pid]["edited"] = int(api["clock"])


## A picture uploaded "by the phone": a hosted file block at the end of the page.
func add_hosted(pid: String, name: String, bytes: PackedByteArray, caption: String = "") -> String:
	var fid := next_id("file")
	api["files"][fid] = {"name": name, "bytes": bytes}
	(api["pages"][pid]["blocks"] as Array).append({"id": next_id("blk"), "kind": "image", "file": fid, "caption": caption})
	touch(pid)
	return fid


func add_page(title: String, md: String) -> String:
	var pid := next_id("page")
	api["pages"][pid] = {"title": title, "edited": 0, "blocks": parse_blocks(md)}
	touch(pid)
	return pid


func page_markdown(pid: String) -> String:
	var parts := PackedStringArray()
	for b: Dictionary in api["pages"][pid]["blocks"]:
		match str(b["kind"]):
			"image":
				var url := signed_url(str(b["file"])) if not str(b.get("file", "")).is_empty() else str(b.get("ext", ""))
				parts.append("![%s](%s)" % [str(b.get("caption", "")), url])
			_:
				parts.append(str(b["text"]))
	return "\n\n".join(parts)


## What Notion makes of Markdown input: blank-line separated blocks; a block that is only a picture becomes an image
## block (a link to one of its own files: kept as that file when `recognise`, else an EXTERNAL picture).
func parse_blocks(md: String) -> Array:
	var out: Array = []
	for chunk in md.replace("\r\n", "\n").split("\n\n", false):
		var c := chunk.strip_edges()
		if c.is_empty():
			continue
		var m := RegEx.create_from_string("^!\\[([^\\]]*)\\]\\(([^)\\s]+)\\)$").search(c)
		if m != null:
			var url := m.get_string(2)
			var fid := ""
			if url.contains("prod-files-secure"):
				var segs := url.get_slice("?", 0).split("/")
				if segs.size() >= 2 and api["files"].has(segs[segs.size() - 2]) and api["recognise"]:
					fid = segs[segs.size() - 2]
			out.append({"id": next_id("blk"), "kind": "image", "file": fid, "ext": url if fid.is_empty() else "", "caption": m.get_string(1)})
		else:
			out.append({"id": next_id("blk"), "kind": "text", "text": c})
	return out


## Plain text of a text block as Notion reports it (code-span / emphasis markers are formatting, not text).
static func plain(text: String) -> String:
	if text.begins_with("`") and text.ends_with("`") and text.length() > 1:
		return text.substr(1, text.length() - 2)
	return text


func block_json(b: Dictionary) -> Dictionary:
	if str(b["kind"]) == "image":
		var img := {"caption": [{"plain_text": str(b.get("caption", ""))}] if not str(b.get("caption", "")).is_empty() else []}
		if not str(b.get("file", "")).is_empty():
			img["type"] = "file"
			img["file"] = {"url": signed_url(str(b["file"])), "expiry_time": "2026-12-12T01:00:00.000Z"}
		else:
			img["type"] = "external"
			img["external"] = {"url": str(b.get("ext", ""))}
		return {"object": "block", "id": b["id"], "type": "image", "has_children": false, "image": img}
	return {"object": "block", "id": b["id"], "type": "paragraph", "has_children": false, "paragraph": {"rich_text": [{"plain_text": plain(str(b["text"]))}]}}


func page_obj(id: String) -> Dictionary:
	var p: Dictionary = api["pages"][id]
	return {"object": "page", "id": id, "last_edited_time": Time.get_datetime_string_from_unix_time(1767225600 + int(p["edited"]) * 120) + ".000Z",
		"properties": {"Name": {"type": "title", "title": [{"plain_text": p["title"]}]}, "Folder": {"type": "rich_text", "rich_text": []}}}


func _ok(data: Variant) -> Dictionary:
	return {"ok": true, "code": 200, "data": data, "error": ""}


func _err(code: int, api_code: String, message: String) -> Dictionary:
	var data := {"object": "error", "code": api_code, "message": message}
	return {"ok": false, "code": code, "data": data, "error": NotionProvider.error_message(code, data)}


func _throttled() -> bool:
	if int(api["throttle"]) > 0:
		api["throttle"] = int(api["throttle"]) - 1
		api["throttled"] = int(api["throttled"]) + 1
		return true
	return false


## JSON calls (with the same 429 retry loop the real _call has).
func _call(req: Dictionary) -> Dictionary:
	for attempt in MAX_RETRIES + 1:
		if _throttled():
			if attempt < MAX_RETRIES:
				continue
			return _err(429, "rate_limited", "Rate limited")
		return _answer(req)
	return _err(429, "rate_limited", "Rate limited")


func _answer(req: Dictionary) -> Dictionary:
	var url := str(req["url"]).trim_prefix(API)
	var method := int(req["method"])
	var body: Variant = JSON.parse_string(str(req.get("body", ""))) if not str(req.get("body", "")).is_empty() else null
	var pages: Dictionary = api["pages"]
	if url == "/users/me":
		return _ok({"object": "user", "type": "bot", "bot": {"workspace_limits": {"max_file_upload_size_in_bytes": int(api["limit"])}}})
	if url.ends_with("/query"):
		var res: Array = []
		for id in pages:
			res.append(page_obj(id))
		return _ok({"object": "list", "results": res, "has_more": false, "next_cursor": null})
	if url.begins_with("/data_sources/"):
		return _ok({"object": "data_source", "title": [], "properties": {"Name": {"type": "title"}, "Folder": {"type": "rich_text"}}})
	if url == "/file_uploads" and method == HTTPClient.METHOD_POST:
		api["upload_posts"] = int(api["upload_posts"]) + 1
		var uid := next_id("upl")
		api["uploads"][uid] = {"status": "pending", "name": str(body.get("filename", "")), "bytes": PackedByteArray(), "parts": int(body.get("number_of_parts", 1)), "got": 0}
		return _ok({"object": "file_upload", "id": uid, "status": "pending"})
	var mc := RegEx.create_from_string("^/file_uploads/([^/]+)/complete$").search(url)
	if mc != null:
		var up: Dictionary = api["uploads"].get(mc.get_string(1), {})
		if up.is_empty() or int(up["got"]) != int(up["parts"]):
			return _err(400, "validation_error", "parts missing")
		up["status"] = "uploaded"
		return _ok({"object": "file_upload", "id": mc.get_string(1), "status": "uploaded"})
	if url == "/pages" and method == HTTPClient.METHOD_POST:
		var pid := next_id("page")
		var title := ""
		if body.get("properties") is Dictionary:
			title = str(body["properties"]["title"]["title"][0]["text"]["content"])
		pages[pid] = {"title": title, "edited": 0, "blocks": parse_blocks(str(body.get("markdown", "")))}
		touch(pid)
		return _ok(page_obj(pid))
	var mb := RegEx.create_from_string("^/blocks/([^/?]+)(/children)?").search(url)
	if mb != null:
		return _blocks(mb.get_string(1), mb.get_string(2) == "/children", method, body)
	var m := RegEx.create_from_string("^/pages/([^/?]+)(/markdown)?").search(url)
	if m == null or not pages.has(m.get_string(1)):
		return _err(404, "object_not_found", "not found")
	var pid2 := m.get_string(1)
	if m.get_string(2) == "/markdown":
		if method == HTTPClient.METHOD_GET:
			api["reads"] = int(api["reads"]) + 1
			return _ok({"object": "page_markdown", "id": pid2, "markdown": page_markdown(pid2), "truncated": false, "unknown_block_ids": []})
		pages[pid2]["blocks"] = parse_blocks(str(body["replace_content"]["new_str"]))
		touch(pid2)
		return _ok({"object": "page_markdown"})
	if body is Dictionary and body.get("properties") is Dictionary and (body["properties"] as Dictionary).has("title"):
		pages[pid2]["title"] = str(body["properties"]["title"]["title"][0]["text"]["content"])
		touch(pid2)
	return _ok(page_obj(pid2))


func _find_block(block_id: String) -> Dictionary:
	for pid in api["pages"]:
		var blocks: Array = api["pages"][pid]["blocks"]
		for i in blocks.size():
			if str(blocks[i]["id"]) == block_id:
				return {"page": pid, "index": i}
	return {}


func _blocks(id: String, children: bool, method: int, body: Variant) -> Dictionary:
	var pages: Dictionary = api["pages"]
	if children and method == HTTPClient.METHOD_GET:
		if not pages.has(id):
			return _ok({"object": "list", "results": [], "has_more": false, "next_cursor": null})
		var res: Array = []
		for b: Dictionary in pages[id]["blocks"]:
			res.append(block_json(b))
		return _ok({"object": "list", "results": res, "has_more": false, "next_cursor": null})
	if children and method == HTTPClient.METHOD_PATCH:
		if not pages.has(id):
			return _err(404, "object_not_found", "parent not found")
		var after := str(body.get("position", {}).get("after_block", {}).get("id", ""))
		var at := (pages[id]["blocks"] as Array).size()
		var where := _find_block(after)
		if not where.is_empty():
			at = int(where["index"]) + 1
		var out: Array = []
		for c: Dictionary in body["children"]:
			var img: Dictionary = c["image"]
			var uid := str(img["file_upload"]["id"])
			var up: Dictionary = api["uploads"].get(uid, {})
			if up.is_empty() or str(up["status"]) != "uploaded":
				return _err(400, "validation_error", "file upload is not uploaded")
			var fid := next_id("file")
			api["files"][fid] = {"name": up["name"], "bytes": up["bytes"]}
			# docs: "Upload once, attach many times" — after the first attachment the upload stays `uploaded`, is
			# persistent (expiry_time null) and can be attached again to any block or page (syncimg-fix)
			up["attached"] = int(up.get("attached", 0)) + 1
			var cap: Array = img.get("caption", [])
			var nb := {"id": next_id("blk"), "kind": "image", "file": fid, "caption": str(cap[0]["text"]["content"]) if not cap.is_empty() else ""}
			(pages[id]["blocks"] as Array).insert(at, nb)
			at += 1
			out.append(block_json(nb))
		api["appends"] = int(api["appends"]) + 1
		touch(id)
		return _ok({"object": "list", "results": out})
	if not children and method == HTTPClient.METHOD_DELETE:
		var w := _find_block(id)
		if w.is_empty():
			return _err(404, "object_not_found", "block")
		(pages[w["page"]]["blocks"] as Array).remove_at(int(w["index"]))
		api["deletes"] = int(api["deletes"]) + 1
		touch(str(w["page"]))
		return _ok({"object": "block", "id": id, "in_trash": true})
	return _err(400, "invalid_request", "unsupported block call")


## Binary sends answer like the network would (raw body bytes); the provider's own _raw() does the 429 retries.
func _send_raw(full_url: String, content_type: String, body: PackedByteArray) -> Dictionary:
	if int(api.get("throttle_send", 0)) > 0:
		api["throttle_send"] = int(api["throttle_send"]) - 1
		api["throttled"] = int(api["throttled"]) + 1
		return {"ok": false, "code": 429, "headers": {"retry-after": "1"}, "body": JSON.stringify({"object": "error", "code": "rate_limited", "message": "slow down"}).to_utf8_buffer(), "error": "HTTP 429"}
	var r := _send_answer(full_url, content_type, body)
	return {"ok": r["ok"], "code": r["code"], "headers": {}, "body": JSON.stringify(r["data"]).to_utf8_buffer(), "error": "" if r["ok"] else "HTTP %d" % r["code"]}


func _send_answer(full_url: String, content_type: String, body: PackedByteArray) -> Dictionary:
	var m := RegEx.create_from_string("/file_uploads/([^/]+)/send$").search(full_url)
	if m == null or not api["uploads"].has(m.get_string(1)):
		return _err(404, "object_not_found", "upload")
	var up: Dictionary = api["uploads"][m.get_string(1)]
	var parts := parse_multipart(body, content_type.get_slice("boundary=", 1))
	var data: PackedByteArray = parts.get("file", PackedByteArray())
	api["sends"] = int(api["sends"]) + 1
	if (up["bytes"] as PackedByteArray).size() + data.size() > int(api["limit"]):
		return _err(400, "validation_error", "The file size exceeds the limit of this workspace.")
	var b: PackedByteArray = up["bytes"]
	b.append_array(data)
	up["bytes"] = b
	up["got"] = int(up["got"]) + 1
	if int(up["parts"]) <= 1:
		up["status"] = "uploaded"
	return _ok({"object": "file_upload", "id": m.get_string(1), "status": up["status"]})


func _download(url: String) -> Dictionary:
	api["downloads"] = int(api["downloads"]) + 1
	var segs := url.get_slice("?", 0).split("/")
	var fid := segs[segs.size() - 2] if segs.size() >= 2 else ""
	if not api["files"].has(fid):
		return {"ok": false, "code": 403, "body": PackedByteArray(), "headers": {}, "error": "HTTP 403"}
	return {"ok": true, "code": 200, "body": api["files"][fid]["bytes"], "headers": {}, "error": ""}


static func parse_multipart(body: PackedByteArray, boundary: String) -> Dictionary:
	var out := {}
	var delim := ("--" + boundary).to_utf8_buffer()
	var starts: Array[int] = []
	var i := 0
	while i <= body.size() - delim.size():
		if body[i] == delim[0] and body.slice(i, i + delim.size()) == delim:
			starts.append(i)
			i += delim.size()
		else:
			i += 1
	for k in starts.size() - 1:
		var seg := body.slice(starts[k] + delim.size() + 2, starts[k + 1] - 2)
		var j := 0
		while j < seg.size() - 3 and not (seg[j] == 13 and seg[j + 1] == 10 and seg[j + 2] == 13 and seg[j + 3] == 10):
			j += 1
		var head := seg.slice(0, j).get_string_from_utf8()
		out[head.get_slice("name=\"", 1).get_slice("\"", 0)] = seg.slice(j + 4)
	return out
