class_name NotionProvider
extends SyncProvider
## Notion via the official Markdown endpoints (docs/research/notes-sync.md):
##   list   POST  /v1/data_sources/{id}/query            (paginated, 100 per page)
##   read   GET   /v1/pages/{id}/markdown?markdown_version=v2
##   create POST  /v1/pages   {parent, markdown, markdown_version}
##   update PATCH /v1/pages/{id}/markdown  {type: "replace_content", …}  (+ PATCH /v1/pages/{id} for the title)
##   delete PATCH /v1/pages/{id}  {in_trash: true}
##
## config: {token, data_source_id (id or link of the data source; a database id/link is resolved by check()), notion_version?}
## Remote form: "# <Seitentitel>\n\n<Markdown>". Notion's v2 output (<b>, <br />, <span color> …) is converted to
## plain Markdown on read and our Markdown to Notion input on write (sync/notion_md.gd); container tags such as
## <toggle> / <callout> pass through. Pages Notion delivers truncated are skipped (never overwritten).
## TITLE: the page title (title property) is the note title. New pages get it as `properties.title` (never
## through an extra "# Title" line); an empty Notion title stays empty (the note keeps its local title) and a
## first heading of an untitled page becomes its title.
## Request building and response parsing are static + pure so they can be unit-tested with fixtures.
##
## NOTE FOLDERS: a Notion database is flat, so the folder path of a note ("NPCs/Villains") is kept in
## a database property named "Folder" (text or select). If the database has none, a text property
## "Folder" is added; when Notion refuses that, folders are not synced (a warning says so).
## Changing the property in Notion moves the note locally. Empty folders cannot be represented.
##
## PERSON MENTIONS (wave 8): Notion writes a person mention without its name (<mention url="user://…"/>). The
## name is looked up once per user with GET /v1/users/{id} (needs the integration capability "Read user
## information without email addresses") and cached per target in <state dir>/notion_users.json. Without the
## capability Notion answers 403: the mention stays "@user" and the target status says so (run_notices()); one
## probe per run notices when the capability was added later, and the affected pages are read again once.
## (notesgap-fix) Any answer of the probe other than 403 proves the capability (a removed user answers 404). A lookup
## that failed for a moment (network, 5xx, 429 after the retries) is retried in the next runs; once it resolves, the
## pages showing "@user" are read again. Unresolved mentions stay lossless locally ([@user](notion-user:<id>)).

const API := "https://api.notion.com/v1"
const VERSION := "2026-12-01"
const MAX_PAYLOAD := 480_000            # documented limit: 500 KB per request
const MIN_INTERVAL_MS := 350            # stay below 3 requests/s
const MAX_RETRIES := 3

const FOLDER_PROPERTY := "Folder"
const FOLDER_PROPERTY_NAMES := ["folder", "ordner"]

var _titles: Dictionary = {}            # page id -> title as last listed (to skip redundant title updates)
var _folder_prop: Dictionary = {}       # {name, type} of the database property that holds the note folder
var _folders: Dictionary = {}           # page id -> folder as last listed / written
var _state_dir := ""                    # per-target state folder (SyncEngine hook set_state_dir)
var _ucache: Dictionary = {}            # see _load_users(): {users: {key: {name, at}}, denied, pending, retry, epoch}
var _ucache_dirty := false
var _notices: Array[String] = []

const USERS_FILE := "notion_users.json"

# ---- pictures (wave 9, syncimg)
const FILE_PREFIX := "notion-file:"     # remote form of a picture Notion hosts: notion-file:<file id>/<name> (stable)
const UPLOAD_PREFIX := "notion-upload:" # a file upload sent in this run, attached by write()
const MARK := "dmc-image: "             # code-span stand-in for a picture Notion does not have (yet), lossless
const SINGLE_PART_MAX := 20 * 1024 * 1024
const PART_SIZE := 10 * 1024 * 1024     # multi-part uploads: parts of 5–20 MB (except the last)
var _signed: Dictionary = {}            # file key -> pre-signed download URL from the newest read of this run
var _limit := -1                        # workspace upload limit per file in bytes (-1 = not asked yet, 0 = unknown)
## syncimg-fix: "Upload once, attach many times" (developers.notion.com, uploading small files): a file_upload that was
## attached once stays valid and can be attached again to any block or page. Kept per picture content (SHA-256).
const UPLOADS_FILE := "notion_uploads.json"
var _uploads: Dictionary = {}           # SHA-256 -> file_upload id attached before (persisted in the target's state)
var _uploads_loaded := false
var _upload_hash: Dictionary = {}       # file_upload id used in this run -> SHA-256
var _att_stats := {"sent": 0, "bytes": 0, "names": []}   # pictures sent by the provider itself (replacements)
## Bumped when unresolved mentions are read differently: pages whose base copy shows the old form are read once more.
## 2 (notesgap-fix): lossless [@user](notion-user:<id>) instead of the plain "@user" that lost the person.
## 3 (notesgap-fix round 2): the link form also next to other mentions / letters / dates, inside link labels.
const REREAD_FORM := 3
const USER_TTL := 30 * 86400            # cached names are refreshed after 30 days

# ================================================================ static: requests

static func normalize_id(text: String) -> String:
	var s := text.strip_edges()
	# accept pasted URLs: the id is the last 32 hex chars before an optional query string
	var q := s.find("?")
	if s.begins_with("http") and q >= 0:
		s = s.substr(0, q)
	var hex := ""
	for ch in s.to_lower():
		if (ch >= "0" and ch <= "9") or (ch >= "a" and ch <= "f"):
			hex += ch
		elif ch != "-":
			hex = ""
	if hex.length() >= 32:
		hex = hex.right(32)
		return "%s-%s-%s-%s-%s" % [hex.substr(0, 8), hex.substr(8, 4), hex.substr(12, 4), hex.substr(16, 4), hex.substr(20, 12)]
	return s


static func headers(token: String, version: String = VERSION) -> Array:
	return ["Authorization: Bearer " + token.strip_edges(), "Notion-Version: " + version, "Content-Type: application/json", "Accept: application/json"]


static func req_check(data_source_id: String) -> Dictionary:
	return {"url": "%s/data_sources/%s" % [API, normalize_id(data_source_id)], "method": HTTPClient.METHOD_GET, "body": ""}


## A pasted database link carries the database id, not the data source id (API ≥ 2025-09-03):
## the database object lists its data sources.
static func req_database(database_id: String) -> Dictionary:
	return {"url": "%s/databases/%s" % [API, normalize_id(database_id)], "method": HTTPClient.METHOD_GET, "body": ""}


## Database object -> id of its first data source ("" if the response has none).
static func parse_database_source(data: Variant) -> String:
	if not (data is Dictionary) or not ((data as Dictionary).get("data_sources") is Array):
		return ""
	for ds in data["data_sources"]:
		if ds is Dictionary and not str(ds.get("id", "")).is_empty():
			return str(ds["id"])
	return ""


static func req_query(data_source_id: String, cursor: String = "") -> Dictionary:
	var body := {"page_size": 100}
	if not cursor.is_empty():
		body["start_cursor"] = cursor
	return {"url": "%s/data_sources/%s/query" % [API, normalize_id(data_source_id)], "method": HTTPClient.METHOD_POST, "body": JSON.stringify(body)}


static func req_read(page_id: String) -> Dictionary:
	return {"url": "%s/pages/%s/markdown?markdown_version=v2" % [API, page_id], "method": HTTPClient.METHOD_GET, "body": ""}


## Create a page: `markdown` is the page content (Notion input), `title` goes into the title property.
## Without `title` the first "# h1" of `markdown` becomes the title (legacy form, used as fallback).
static func req_create(data_source_id: String, markdown: String, title: String = "") -> Dictionary:
	var body := {"parent": {"type": "data_source_id", "data_source_id": normalize_id(data_source_id)}, "markdown": markdown, "markdown_version": "v2"}
	if not title.is_empty():
		body["properties"] = {"title": {"title": [{"type": "text", "text": {"content": title.substr(0, 2000)}}]}}
	return {"url": API + "/pages", "method": HTTPClient.METHOD_POST, "body": JSON.stringify(body)}


## Replace the page content. Never allows Notion to drop content it could not express as Markdown.
static func req_replace(page_id: String, body_md: String) -> Dictionary:
	var body := {"type": "replace_content", "replace_content": {"new_str": body_md, "allow_deleting_content": false}}
	return {"url": "%s/pages/%s/markdown" % [API, page_id], "method": HTTPClient.METHOD_PATCH, "body": JSON.stringify(body)}


static func req_title(page_id: String, title: String) -> Dictionary:
	var body := {"properties": {"title": {"title": [{"type": "text", "text": {"content": title.substr(0, 2000)}}]}}}
	return {"url": "%s/pages/%s" % [API, page_id], "method": HTTPClient.METHOD_PATCH, "body": JSON.stringify(body)}


## A workspace user (person or bot) by id. Needs the capability "Read user information without email addresses".
static func req_user(user_id: String) -> Dictionary:
	return {"url": "%s/users/%s" % [API, normalize_id(user_id)], "method": HTTPClient.METHOD_GET, "body": ""}


## User object -> display name ("" when the answer has none).
static func parse_user(data: Variant) -> String:
	if not (data is Dictionary) or str((data as Dictionary).get("object", "")) != "user":
		return ""
	var v: Variant = data.get("name")
	return str(v).strip_edges() if v != null else ""


static func req_trash(page_id: String) -> Dictionary:
	return {"url": "%s/pages/%s" % [API, page_id], "method": HTTPClient.METHOD_PATCH, "body": JSON.stringify({"in_trash": true})}

## Add the text property that stores the note folder to the data source.
static func req_add_folder_property(data_source_id: String) -> Dictionary:
	return {"url": "%s/data_sources/%s" % [API, normalize_id(data_source_id)], "method": HTTPClient.METHOD_PATCH,
		"body": JSON.stringify({"properties": {FOLDER_PROPERTY: {"rich_text": {}}}})}


## Set the folder property of a page. prop: {name, type: "rich_text"|"select"}.
static func req_folder(page_id: String, prop: Dictionary, folder: String) -> Dictionary:
	var value: Variant
	if str(prop.get("type", "")) == "select":
		value = {"select": {"name": folder.replace(",", " ").substr(0, 100)} if not folder.is_empty() else null}
	else:
		value = {"rich_text": [{"type": "text", "text": {"content": folder.substr(0, 2000)}}] if not folder.is_empty() else []}
	return {"url": "%s/pages/%s" % [API, page_id], "method": HTTPClient.METHOD_PATCH, "body": JSON.stringify({"properties": {str(prop.get("name", FOLDER_PROPERTY)): value}})}

# ================================================================ static: responses

## Data source object -> {name, type} of its folder property ({} if it has none we can use).
static func folder_property(data_source: Variant) -> Dictionary:
	if not (data_source is Dictionary) or not ((data_source as Dictionary).get("properties") is Dictionary):
		return {}
	var props: Dictionary = data_source["properties"]
	for key in props:
		var p: Variant = props[key]
		if p is Dictionary and FOLDER_PROPERTY_NAMES.has(str(key).to_lower()) and str(p.get("type", "")) in ["rich_text", "select"]:
			return {"name": str(key), "type": str(p["type"])}
	return {}


## Folder path stored in the folder property of a page ("" if unset).
static func page_folder(page: Dictionary, prop: Dictionary) -> String:
	var props: Variant = page.get("properties", {})
	if prop.is_empty() or not (props is Dictionary) or not (props.get(str(prop.get("name", ""))) is Dictionary):
		return ""
	var p: Dictionary = props[str(prop["name"])]
	var out := ""
	if p.get("rich_text") is Array:
		for part in p["rich_text"]:
			if part is Dictionary:
				out += str(part.get("plain_text", part.get("text", {}).get("content", "") if part.get("text") is Dictionary else ""))
	elif p.get("select") is Dictionary:
		out = str(p["select"].get("name", ""))
	return SyncLayout.clean_folder(out)


## "2026-12-07T10:15:00.000Z" -> unix seconds (0 if unparsable).
static func parse_time(iso: String) -> int:
	if iso.length() < 19:
		return 0
	return int(Time.get_unix_time_from_datetime_string(iso.substr(0, 19)))


static func page_title(page: Dictionary) -> String:
	var props: Variant = page.get("properties", {})
	if not (props is Dictionary):
		return ""
	for key in props:
		var p: Variant = props[key]
		if p is Dictionary and str(p.get("type", "")) == "title" and p.get("title") is Array:
			var out := ""
			for part in p["title"]:
				if not (part is Dictionary):
					continue
				if part.has("plain_text"):
					out += str(part["plain_text"])
				elif part.get("text") is Dictionary:
					out += str(part["text"].get("content", ""))
			return out.strip_edges()
	return ""


## Query response -> {ok, error, entries, has_more, next_cursor}. Trashed/archived pages are left out.
## With `folder_prop` ({name, type}) the entry path is "<folder>/<Titel>.md".
static func parse_query(data: Variant, folder_prop: Dictionary = {}) -> Dictionary:
	if not (data is Dictionary) or not ((data as Dictionary).get("results") is Array):
		return {"ok": false, "error": I18n.t("Unexpected response from Notion (no result list)."), "entries": [], "has_more": false, "next_cursor": ""}
	var entries: Array[Dictionary] = []
	for page in data["results"]:
		if not (page is Dictionary) or str(page.get("object", "page")) != "page":
			continue
		if page.get("in_trash", false) or page.get("archived", false):
			continue
		# an untitled page keeps "" (never a translated placeholder that would become a real title)
		var title := page_title(page)
		var folder := page_folder(page, folder_prop)
		var file := SyncLayout.clean(title) + ".md"
		entries.append({"remote_id": str(page.get("id", "")), "path": file if folder.is_empty() else folder + "/" + file, "title": title, "folder": folder,
			"mtime": parse_time(str(page.get("last_edited_time", ""))), "url": str(page.get("url", ""))})
	var cursor: Variant = data.get("next_cursor")
	return {"ok": true, "error": "", "entries": entries, "has_more": bool(data.get("has_more", false)), "next_cursor": str(cursor) if cursor != null else ""}


## page_markdown response -> {ok, error, markdown, skip?}. Truncated pages are refused (skip).
static func parse_markdown(data: Variant) -> Dictionary:
	if not (data is Dictionary) or str((data as Dictionary).get("object", "")) != "page_markdown":
		return {"ok": false, "error": I18n.t("Unexpected response from Notion (no Markdown).")}
	var unknown: Variant = data.get("unknown_block_ids", [])
	if data.get("truncated", false) or (unknown is Array and not (unknown as Array).is_empty()):
		return {"ok": false, "skip": true, "error": I18n.t("Notion only delivers this page incompletely as Markdown (too large or unsupported blocks). It is not synced so that nothing gets lost.")}
	return {"ok": true, "error": "", "markdown": str(data.get("markdown", "")).replace("\r\n", "\n")}


## Honest, user-readable German message for a failed call.
static func error_message(code: int, data: Variant, net_error: String = "") -> String:
	var detail := ""
	var api_code := ""
	if data is Dictionary:
		detail = str(data.get("message", ""))
		api_code = str(data.get("code", ""))
	match code:
		0:
			return I18n.t("Notion is not reachable (%s). Are you connected to the internet?") % (net_error if not net_error.is_empty() else I18n.t("network error"))
		400:
			return I18n.t("Notion rejected the request (400 %s): %s") % [api_code, detail]
		401:
			return I18n.t("Notion token invalid or expired (401). Check the integration token.")
		403:
			return I18n.t("The integration has no permission (403). Share the database with the integration in Notion (··· → Connections).")
		404:
			return I18n.t("Not found (404). Is the data source ID correct and is the database shared with the integration?")
		409:
			return I18n.t("Notion reports an edit conflict (409). It is retried in the next run.")
		429, 529:
			return I18n.t("Notion is rate-limiting requests (%d). Try again later.") % code
	if code >= 500:
		return I18n.t("Notion server error (%d). Try again later.") % code
	return I18n.t("Notion error %d %s %s") % [code, api_code, detail]


## Seconds to wait before a retry, from the Retry-After header (default 2, capped at 30).
static func retry_after(headers_lc: Dictionary) -> float:
	var v := str(headers_lc.get("retry-after", ""))
	return clampf(v.to_float(), 1.0, 30.0) if v.is_valid_float() else 2.0

# ================================================================ provider

## Version of the remote form produced by read() (SyncEngine re-baselines tracked notes once when it changes).
func form_version() -> int:
	return NotionMd.VERSION


## Repair a remote-form text written by an older version (base copies): Notion tags -> Markdown, title.
func repair_form(form: String) -> String:
	var sp := split_title(form)
	var body := str(sp["body"])
	# only real Notion markup is converted: a clean base (e.g. a typed literal \<sup>) keeps its meaning
	var r := NotionMd.repair_title(str(sp["title"]), NotionMd.from_notion(body) if NotionMd.has_notion_markup(body) else body)
	return join_title(str(r["title"]), str(r["body"]))


## Repair a local note that came through an older version. -> {title, body, changed}
## Only real damage is repaired: the body is converted only when it shows Notion markup (tags, <br />, entities …),
## clean Markdown (hard breaks, trailing backslashes, loose lists) is never rewritten.
func repair_note(title: String, body: String) -> Dictionary:
	var plain := SyncProvider._trim_newlines(body.replace("\r\n", "\n"))
	var clean := NotionMd.from_notion(body) if NotionMd.has_notion_markup(body) else plain
	var r := NotionMd.repair_title(title, clean)
	r["changed"] = str(r["title"]) != title or str(r["body"]) != plain
	return r


func capabilities() -> Dictionary:
	# folders need the "Folder" property, which is only known after list_remote()
	var nf := not _folder_prop.is_empty()
	return {"frontmatter": false, "folders": false, "note_folders": nf, "delete": true, "rename": nf, "two_way": true, "lossy": true, "threaded": false, "mtime_granularity": 60}


# ---------------------------------------------------------------- person mention names

## SyncEngine hook: the per-target state folder (the user-name cache lives there).
func set_state_dir(dir: String) -> void:
	_state_dir = dir
	_load_users()


func _users_path() -> String:
	return "" if _state_dir.is_empty() else _state_dir.path_join(USERS_FILE)


func _load_users() -> void:
	_ucache = {"users": {}, "denied": false, "pending": [], "retry": [], "epoch": 0}
	var p := _users_path()
	if p.is_empty():
		return
	var data: Variant = Store.read_json(p, {})
	if data is Dictionary:
		if data.get("users") is Dictionary:
			_ucache["users"] = data["users"]
		_ucache["denied"] = bool(data.get("denied", false))
		if data.get("pending") is Array:
			_ucache["pending"] = data["pending"]
		if data.get("retry") is Array:
			_ucache["retry"] = data["retry"]
		_ucache["epoch"] = int(data.get("epoch", 0))


func _save_users() -> void:
	var p := _users_path()
	if _ucache_dirty and not p.is_empty():
		Store.write_json(p, {"version": 1, "users": _ucache["users"], "denied": _ucache["denied"], "pending": _ucache["pending"], "retry": _ucache["retry"], "epoch": _ucache["epoch"]})
	_ucache_dirty = false


## {user key: name} of all known users (for NotionMd.from_notion / to_notion).
func user_names() -> Dictionary:
	var out := {}
	var users: Dictionary = _ucache.get("users", {})
	for k in users:
		var e: Variant = users[k]
		var name := str(e.get("name", "")) if e is Dictionary else ""
		if not name.is_empty():
			out[str(k)] = name
	return out


## True while the integration may not read user information (persisted).
func users_denied() -> bool:
	return bool(_ucache.get("denied", false))


## SyncEngine hook: pages read under another token are read again when their base copy says so (reread_base).
## The token changes when the "Read user information" capability is granted later.
func reread_token() -> String:
	return ("denied" if users_denied() else "users-%d" % int(_ucache.get("epoch", 0))) + "-f%d" % REREAD_FORM


## SyncEngine hook: true when a page with this base copy should be read again (it shows unresolved mentions).
## While denied only the old plain "@user" form counts (reading again brings back the person's id).
## `old_token`: the token the page was read under. When the mention form changed since (REREAD_FORM), every page
## whose base shows an "@" is read once more (round 2: "@Anna@Bob", "Hallo@Anna", "… [https://…](…) @Anna" lost the
## mention in the older form; the re-read brings it back, a local edit is merged, see SyncEngine._rebase_push).
func reread_base(base_text: String, old_token: String = "-f%d" % REREAD_FORM) -> bool:
	# "" = read before tokens existed (wave 7): the same older form
	if not old_token.ends_with("-f%d" % REREAD_FORM) and base_text.contains("@"):
		return true
	if not base_text.contains("@user"):
		return false
	if not users_denied():
		return true
	return RegEx.create_from_string("(?<!\\[)@user\\b").search(base_text) != null


## SyncEngine hook: notices for the target status (said once per run, not per note).
func run_notices() -> Array[String]:
	return _notices


## Look up the names of the person mentions in `notion_md` that are not cached yet (or are stale).
func _resolve_users(notion_md: String) -> void:
	if _ucache.is_empty():
		_load_users()
	var keys := NotionMd.user_mentions(notion_md)
	if keys.is_empty():
		return
	var users: Dictionary = _ucache["users"]
	var now := int(Time.get_unix_time_from_system())
	for k in keys:
		var e: Variant = users.get(k)
		if e is Dictionary and now - int(e.get("at", 0)) < USER_TTL:
			continue
		if users_denied():
			_mark_pending(k)
			continue
		var r := await _call(req_user(k))
		if r["ok"]:
			users[k] = {"name": parse_user(r["data"]), "at": now}
			_ucache_dirty = true
		elif int(r["code"]) == 403:
			_set_denied(true)
			_mark_pending(k)
		elif int(r["code"]) in [400, 404]:
			users[k] = {"name": "", "at": now}        # not (any more) a member of the workspace: stays "@user"
			_ucache_dirty = true
		else:
			_mark_list("retry", k)                    # network / server error: retried in the next runs (_retry_users)
	_save_users()


func _mark_pending(k: String) -> void:
	_mark_list("pending", k)


func _mark_list(list: String, k: String) -> void:
	if not (_ucache.get(list) is Array):
		_ucache[list] = []
	var keys: Array = _ucache[list]
	if not keys.has(k):
		keys.append(k)
		if keys.size() > 50:
			keys.pop_front()
		_ucache_dirty = true


## Once per run: user lookups that failed for a moment are tried again. When one resolves, the epoch (and with it
## reread_token()) changes, so the pages still showing "@user" are read once more.
func _retry_users() -> void:
	var retry: Array = _ucache.get("retry", [])
	if users_denied() or retry.is_empty():
		return
	var now := int(Time.get_unix_time_from_system())
	var resolved := 0
	for k in retry.duplicate().slice(0, 10):
		var r := await _call(req_user(str(k)))
		var code := int(r["code"])
		if r["ok"] or code in [400, 404]:
			(_ucache["users"] as Dictionary)[str(k)] = {"name": parse_user(r["data"]) if r["ok"] else "", "at": now}
			retry.erase(k)
			resolved += 1
		elif code == 403:
			retry.erase(k)
			_set_denied(true)
			_mark_pending(str(k))
			_ucache_dirty = true
			break
		else:
			break                                     # still failing: the next run tries again
	if resolved > 0:
		_ucache["epoch"] = int(_ucache.get("epoch", 0)) + 1
		_ucache_dirty = true
	_save_users()


func _set_denied(on: bool) -> void:
	if bool(_ucache.get("denied", false)) == on:
		return
	_ucache["denied"] = on
	if not on:
		_ucache["epoch"] = int(_ucache.get("epoch", 0)) + 1
	_ucache_dirty = true


## Once per run while denied: one probe whether the capability was added meanwhile. Every answer except 403 proves
## it (a user who left the workspace answers 404, a malformed id 400); network / server errors say nothing (next run).
## The probed id rotates to the end, so one odd id cannot block the probe.
func _probe_users() -> void:
	var pending: Array = _ucache["pending"]
	if not users_denied() or pending.is_empty():
		return
	var k := str(pending[0])
	var r := await _call(req_user(k))
	var code := int(r["code"])
	if r["ok"] or code in [400, 404]:
		_set_denied(false)
		(_ucache["users"] as Dictionary)[k] = {"name": parse_user(r["data"]) if r["ok"] else "", "at": int(Time.get_unix_time_from_system())}
		pending.clear()                       # the other ids are looked up when their pages are read again
	elif code != 403 and pending.size() > 1:
		pending.push_back(pending.pop_front())
	_ucache_dirty = true
	_save_users()


static func users_notice() -> String:
	return I18n.t("Person mentions are shown as “@user” (in Notion they stay mentions): the Notion integration may not read user information. Turn on “Read user information without email addresses” under Capabilities of the integration (notion.so/profile/integrations).")


func _token() -> String:
	return str(config.get("token", "")).strip_edges()


func _source() -> String:
	return str(config.get("data_source_id", "")).strip_edges()


## -> {ok, code, data, error}
func _call(req: Dictionary) -> Dictionary:
	if _token().is_empty():
		return {"ok": false, "code": 0, "data": null, "error": I18n.t("No Notion token set.")}
	if str(req.get("body", "")).to_utf8_buffer().size() > MAX_PAYLOAD:
		return {"ok": false, "code": 0, "data": null, "error": I18n.t("The note is larger than 500 KB and cannot be sent to Notion.")}
	var tree := Engine.get_main_loop() as SceneTree
	var http: Node = tree.root.get_node("Http")
	var res := {}
	for attempt in MAX_RETRIES + 1:
		res = await http.fetch(str(req["url"]), {"method": req["method"], "body": req.get("body", ""),
			"headers": headers(_token(), str(config.get("notion_version", VERSION))), "min_interval_ms": MIN_INTERVAL_MS, "timeout": 40})
		var code := int(res.get("code", 0))
		if (code == 429 or code == 529) and attempt < MAX_RETRIES:
			await tree.create_timer(retry_after(res.get("headers", {}))).timeout
			continue
		break
	var data: Variant = http.json(res)
	var code2 := int(res.get("code", 0))
	if not res.get("ok", false) or code2 >= 400:
		return {"ok": false, "code": code2, "data": data, "error": error_message(code2, data, str(res.get("error", "")))}
	return {"ok": true, "code": code2, "data": data, "error": ""}


func check() -> Dictionary:
	if _token().is_empty():
		return fail(I18n.t("Please enter the integration token."))
	if _source().is_empty():
		return fail(I18n.t("Please enter the data source ID (or the database link)."))
	var r := await _call(req_check(_source()))
	var resolved := ""
	if not r["ok"] and int(r["code"]) in [400, 404]:
		# maybe the id/link of the database itself was entered: look up its data source
		var db := await _call(req_database(_source()))
		var ds := parse_database_source(db["data"]) if db["ok"] else ""
		if not ds.is_empty():
			resolved = ds
			config["data_source_id"] = ds
			r = await _call(req_check(ds))
	if not r["ok"]:
		return fail(r["error"])
	var name := ""
	if r["data"] is Dictionary and r["data"].get("title") is Array:
		for part in r["data"]["title"]:
			if part is Dictionary:
				name += str(part.get("plain_text", ""))
	var q := await _call(req_query(_source()))
	if not q["ok"]:
		return fail(q["error"])
	var parsed := parse_query(q["data"])
	if not parsed["ok"]:
		return fail(parsed["error"])
	var count := (parsed["entries"] as Array).size()
	var out := {"ok": true, "error": "", "info": ""}
	var pages := "%d%s" % [count, "+" if parsed["has_more"] else ""]
	out["info"] = I18n.t("Connected – %s page(s).") % pages if name.is_empty() else I18n.t("Connected to “%s” – %s page(s).") % [name, pages]
	if not resolved.is_empty():
		out["resolved"] = {"data_source_id": resolved}          # the caller should store the real id
	return out


func list_remote() -> Dictionary:
	var entries: Array[Dictionary] = []
	var cursor := ""
	var warnings: Array[String] = []
	_titles.clear()
	_folders.clear()
	_folder_prop = {}
	_notices.clear()
	await _probe_users()
	await _retry_users()
	if users_denied() and not (_ucache["pending"] as Array).is_empty():
		_notices.append(users_notice())          # the status keeps saying it while the capability is missing
	while true:
		var r := await _call(req_query(_source(), cursor))
		if not r["ok"] and cursor.is_empty() and int(r["code"]) in [400, 404]:
			var db := await _call(req_database(_source()))
			var ds := parse_database_source(db["data"]) if db["ok"] else ""
			if not ds.is_empty():
				config["data_source_id"] = ds
				r = await _call(req_query(ds, cursor))
		if not r["ok"]:
			return {"ok": false, "error": r["error"], "entries": [], "warnings": []}
		if cursor.is_empty():
			var w: String = await _find_folder_property()
			if not w.is_empty():
				warnings.append(w)
		var parsed := parse_query(r["data"], _folder_prop)
		if not parsed["ok"]:
			return {"ok": false, "error": parsed["error"], "entries": [], "warnings": []}
		for e: Dictionary in parsed["entries"]:
			_titles[e["remote_id"]] = e["title"]
			_folders[e["remote_id"]] = e["folder"]
			entries.append(e)
		cursor = parsed["next_cursor"]
		if not parsed["has_more"] or cursor.is_empty():
			break
	return {"ok": true, "error": "", "entries": entries, "warnings": warnings}


## Look up (or add) the database property that stores note folders. Returns a warning text when
## folders cannot be synced with this database ("" when everything is fine).
func _find_folder_property() -> String:
	var ds := await _call(req_check(_source()))
	if ds["ok"]:
		_folder_prop = folder_property(ds["data"])
		if not _folder_prop.is_empty():
			return ""
		var add := await _call(req_add_folder_property(_source()))
		if add["ok"]:
			_folder_prop = folder_property(add["data"])
			if _folder_prop.is_empty():
				_folder_prop = {"name": FOLDER_PROPERTY, "type": "rich_text"}
			return ""
	return I18n.t("Note folders are not synced with this Notion database: add a text property named “Folder” to it (the integration could not add it).")


## Write the folder of a page into the folder property (no request when it is already set).
func _set_folder(page_id: String, folder: String) -> Dictionary:
	if _folder_prop.is_empty() or str(_folders.get(page_id, "")) == folder:
		return {"ok": true, "error": ""}
	var r := await _call(req_folder(page_id, _folder_prop, folder))
	if r["ok"]:
		_folders[page_id] = folder
	return r


func read(remote_id: String) -> Dictionary:
	var r := await _call(req_read(remote_id))
	if not r["ok"]:
		return fail(r["error"])
	var parsed := parse_markdown(r["data"])
	if not parsed["ok"]:
		return parsed
	var md := normalize_images(str(parsed["markdown"]))
	await _resolve_users(md)
	if users_denied() and not NotionMd.user_mentions(md).is_empty():
		var note := users_notice()
		if not _notices.has(note):
			_notices.append(note)
	return {"ok": true, "error": "", "markdown": remote_to_form(str(_titles.get(remote_id, "")), md, user_names()), "mtime": 0}


## Page title + Notion page Markdown -> our remote form "# Title\n\n<clean Markdown>".
## A first heading that repeats the title is dropped; on an untitled page it becomes the title.
## users: {NotionMd.user_key(id): name} for person mentions.
static func remote_to_form(title: String, notion_md: String, users: Dictionary = {}) -> String:
	var r := NotionMd.repair_title(title, NotionMd.from_notion(notion_md, users))
	var t := str(r["title"])
	if NotionMd.is_placeholder_title(t) and NotionMd.is_placeholder_title(title):
		t = title                     # keep "" for untitled pages (the note keeps its own title)
	return join_title(t, str(r["body"]))


## Our remote form -> {title, markdown (Notion input without the title heading)}.
static func form_to_page(form: String, fallback_title: String, users: Dictionary = {}) -> Dictionary:
	var sp := split_title(form)
	var title := str(sp["title"]) if not str(sp["title"]).strip_edges().is_empty() else fallback_title
	var r := NotionMd.repair_title(title, str(sp["body"]))
	return {"title": str(r["title"]), "markdown": NotionMd.to_notion(str(r["body"]), users)}


func write(remote_id: String, path: String, markdown: String, meta: Dictionary = {}) -> Dictionary:
	if _ucache.is_empty():
		_load_users()
	var page := form_to_page(markdown, str(meta.get("title", "")), user_names())
	var title := str(page["title"])
	var content := str(page["markdown"])
	var att: Dictionary = meta.get("att", {})
	var plan: Dictionary = await _plan_images(content, remote_id, att)
	content = str(plan["content"])
	if remote_id.is_empty():
		var r := await _call(req_create(_source(), content, title))
		if not r["ok"] and int(r["code"]) == 400 and not title.is_empty():
			# a workspace that refuses the title property next to markdown: the legacy form (first h1 = title)
			r = await _call(req_create(_source(), join_title(title, content)))
		if not r["ok"]:
			return fail(r["error"])
		var id := str(r["data"].get("id", "")) if r["data"] is Dictionary else ""
		if id.is_empty():
			return fail(I18n.t("Notion did not return a page ID."))
		if meta.has("on_id"):
			(meta["on_id"] as Callable).call(id)
		if not title.is_empty() and page_title(r["data"]) != title:
			# make sure the page is not left untitled (the bug behind "Unbenannt" notes)
			await _call(req_title(id, title))
		_titles[id] = title
		_folders[id] = ""
		# if this fails the page still exists; its folder follows with the next sync
		await _set_folder(id, SyncLayout.clean_folder(path.get_base_dir()))
		var out := {"ok": true, "error": "", "remote_id": id, "path": _path_of(id, title), "mtime": 0, "att_inline": plan["inline"]}
		if plan["active"]:
			var ai: Dictionary = await _attach_images(id, plan, att)
			out["att_remap"] = ai["remap"]
			out["att_failed"] = ai["failed"]
		return out
	var rr := await _call(req_replace(remote_id, content))
	if not rr["ok"]:
		return fail(rr["error"])
	if str(_titles.get(remote_id, "")) != title:
		var tr := await _call(req_title(remote_id, title))
		if not tr["ok"]:
			return fail(I18n.t("Content updated, but not the title: %s") % str(tr["error"]))
		_titles[remote_id] = title
	var res := {"ok": true, "error": "", "remote_id": remote_id, "path": _path_of(remote_id, title), "mtime": 0, "att_inline": plan["inline"]}
	if plan["active"]:
		var ai: Dictionary = await _attach_images(remote_id, plan, att)
		res["att_remap"] = ai["remap"]
		res["att_failed"] = ai["failed"]
	return res


func _path_of(page_id: String, title: String) -> String:
	var folder := str(_folders.get(page_id, ""))
	var file := SyncLayout.clean(title) + ".md"
	return file if folder.is_empty() else folder + "/" + file


## "Moves" a page by writing the directory of `new_path` into its folder property.
func move(remote_id: String, new_path: String) -> Dictionary:
	if _folder_prop.is_empty():
		return fail(I18n.t("This Notion database has no “Folder” property."))
	var r: Dictionary = await _set_folder(remote_id, SyncLayout.clean_folder(new_path.get_base_dir()))
	if not r["ok"]:
		return fail(str(r["error"]))
	return {"ok": true, "error": "", "remote_id": remote_id, "path": new_path}


func delete(remote_id: String) -> Dictionary:
	var r := await _call(req_trash(remote_id))
	if not r["ok"] and int(r["code"]) != 404:
		return fail(r["error"])
	return {"ok": true, "error": ""}


# ================================================================ pictures (wave 9, syncimg)
## Official API only (developers.notion.com):
##  * READ: GET /pages/{id}/markdown returns picture blocks as ![caption](url) (or <image source="url">caption</image>);
##    for pictures Notion hosts the url is a PRE-SIGNED link that expires after a short time and changes on every read.
##    normalize_images() replaces it by the stable notion-file:<file id>/<name> (the file id is part of the hosted file's
##    path), so changing links never cause diffs or conflicts; the signed link is kept for this run only, to download the
##    picture once (get_attachment). External pictures (type external) stay plain web links.
##  * WRITE: the Markdown endpoints document no way to reference an uploaded file, so a new picture is uploaded with
##    the File Upload API (POST /file_uploads, POST /file_uploads/{id}/send as multipart/form-data; multi-part with
##    /complete above 20 MB), the page Markdown is written with a placeholder paragraph at the picture's place, and the
##    picture is then inserted with the BLOCKS API right after that placeholder (PATCH /blocks/{parent}/children with an
##    image block {type: file_upload} and position after_block); the placeholder is removed (DELETE /blocks/{id}).
##    Pictures Notion already hosts are written back with their current signed link; afterwards the blocks are checked:
##    if Notion stored one as an EXTERNAL picture instead of keeping its own file, it is uploaded again from the local
##    file and the block replaced, so nothing ever points at an expiring link.
##  * LIMITS: the per-file upload limit of the workspace (GET /users/me → bot.workspace_limits.
##    max_file_upload_size_in_bytes; 5 MiB on free plans) is checked before sending; a picture above it is reported
##    (target status) and stays in the page as the lossless stand-in `dmc-image: ![…](…)` — the text is synced anyway.
##    429 answers are retried after Retry-After.

func attachment_caps() -> Dictionary:
	return {"kind": "notion", "shared": false, "ephemeral": UPLOAD_PREFIX}


## SyncAttach hook: a picture in a table row, list item, quote or heading cannot become an image block there without
## breaking that block, so it stays as written (a lossless stand-in in the page).
func attachment_placeable(form: String, start: int, end: int) -> bool:
	return placeable(form, start, end)


## SyncAttach hook: the stable ref of a link to one of Notion's own files (a pre-signed link a version before wave 9
## copied into a local note) — "" for any other web picture.
func attachment_link_ref(target: String) -> String:
	return FILE_PREFIX + file_key(target) if is_hosted(target) else ""


## SyncAttach hook: the workspace's per-file limit now (re-checks "too large" problems after a plan change).
func attachment_limit() -> int:
	return await _upload_limit()


## SyncEngine hook: pictures this provider uploaded by itself in this run (replacing an external copy of its own file).
func attachment_stats() -> Dictionary:
	return _att_stats


## True when the picture at [start, end) of a Markdown text can become an image block of its own: it is not part of a
## table row, list item, quote, heading or an indented (nested) line, and not the lazy continuation of one.
static func placeable(text: String, start: int, end: int) -> bool:
	var ls := text.rfind("\n", start - 1) + 1 if start > 0 else 0
	var le := text.find("\n", end)
	if le < 0:
		le = text.length()
	var line := text.substr(ls, le - ls)
	if _container_line(line) or line.strip_edges(true, false).begins_with("#"):
		return false
	if (text.substr(ls, start - ls) + text.substr(end, le - end)).contains("|"):
		return false                                     # a table row written without outer pipes
	if ls > 1:
		var ps := text.rfind("\n", ls - 2) + 1
		var prev := text.substr(ps, ls - 1 - ps)
		if not prev.strip_edges().is_empty() and _container_line(prev):
			return false                                 # lazy continuation of the list item / quote / table above
	return true


static func _container_line(line: String) -> bool:
	if line.strip_edges().is_empty():
		return false
	if line.begins_with(" ") or line.begins_with("\t"):
		return true                                      # indented: nested in a list item
	var t := line.strip_edges(true, false)
	if t.begins_with("|") or t.begins_with(">"):
		return true
	return RegEx.create_from_string("^([-*+]|\\d{1,9}[.)])(\\s|$)").search(t) != null


## True for a link to a file Notion hosts (pre-signed S3 / file.notion.so links).
static func is_hosted(url: String) -> bool:
	var u := _unescape_url(url)
	if not u.begins_with("https://"):
		return false
	var host := u.substr(8).get_slice("/", 0).to_lower()
	return u.contains("X-Amz-") or host == "file.notion.so" or host.begins_with("prod-files-secure")


## Stable key of a hosted file: "<file id>/<file name>" from the link's path (the query = signature is dropped).
static func file_key(url: String) -> String:
	var u := _unescape_url(url)
	var path := u.get_slice("?", 0).get_slice("#", 0)
	var segs := path.substr(8).split("/", false)
	if segs.size() < 2:
		return path.md5_text().left(16) + "/file"
	segs.remove_at(0)                                    # host
	var name := segs[segs.size() - 1]
	var uuid := RegEx.create_from_string("^[0-9a-fA-F]{8}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{12}$")
	var ids: Array[String] = []
	for i in segs.size() - 1:
		if uuid.search(segs[i]) != null:
			ids.append(segs[i].to_lower())
	var id := ids[ids.size() - 1] if not ids.is_empty() else path.md5_text()
	return "%s/%s" % [id, name]


static func _unescape_url(url: String) -> String:
	return url.strip_edges().replace("&amp;", "&")


## Notion page Markdown -> the same Markdown with stable picture references (fills the signed-link cache).
func normalize_images(md: String) -> String:
	if not md.contains("![") and not md.contains("<image") and not md.contains(MARK):
		return md
	var out := md
	# <image source="url" …>caption</image>  ->  ![caption](url)
	if out.contains("<image"):
		var rx := RegEx.create_from_string("<image\\s+[^>]*?(?:source|src)=\"([^\"]*)\"[^>]*?(?:/>|>([^<]*)</image>)")
		var ms := rx.search_all(out)
		for k in range(ms.size() - 1, -1, -1):
			var m: RegExMatch = ms[k]
			out = out.substr(0, m.get_start()) + "![%s](%s)" % [m.get_string(2).strip_edges(), m.get_string(1)] + out.substr(m.get_end())
	var refs := SyncAttach.NotesScript.parse_image_refs(out)
	for k in range(refs.size() - 1, -1, -1):
		var ref: Dictionary = refs[k]
		var t := _unescape_url(str(ref["target"]))
		if str(ref["kind"]) != "md" or not is_hosted(t):
			continue
		var key := file_key(t)
		_signed[key] = t
		out = out.substr(0, int(ref["target_start"])) + FILE_PREFIX + key + out.substr(int(ref["target_end"]))
	# stand-ins of pictures Notion does not have: back to the picture link they carry
	if out.contains(MARK):
		var mrx := RegEx.create_from_string("`" + MARK + "(!\\[[^`\\n]*\\]\\([^`\\n]*\\))`")
		var mm := mrx.search_all(out)
		for k in range(mm.size() - 1, -1, -1):
			var m2: RegExMatch = mm[k]
			out = out.substr(0, m2.get_start()) + m2.get_string(1) + out.substr(m2.get_end())
	return out


## Picture stand-in for a page (a code span: Notion keeps it verbatim, normalize_images() turns it back).
static func stand_in(md_ref: String) -> String:
	return "`" + MARK + md_ref.replace("`", "'") + "`"


## Rewrites the pictures of the Notion input before the Markdown write. -> {content, uploads: [{uid, marker, alt, ref}],
## inline: [upload refs written as stand-ins], active (bool: the blocks are checked afterwards)}
## A picture alone in its paragraph becomes a placeholder paragraph (replaced by the image block afterwards); one inside a
## plain paragraph splits it; one in a table row / list item / quote / heading is NEVER split out of that block
## (syncimg-fix): it is written as the lossless stand-in, so the user's table or list stays intact in Notion and locally.
func _plan_images(content: String, page_id: String, att: Dictionary) -> Dictionary:
	var plan := {"content": content, "uploads": [], "inline": [], "active": false}
	if not content.contains("!["):
		return plan
	var refs := SyncAttach.NotesScript.parse_image_refs(content)
	if refs.is_empty():
		return plan
	var need_links := false
	for ref in refs:
		var t0 := _plan_target(ref)
		if t0.begins_with(FILE_PREFIX) and not _signed.has(t0.substr(FILE_PREFIX.length())):
			need_links = true
	if need_links and not page_id.is_empty():
		var r := await _call(req_read(page_id))          # fresh signed links of the pictures the page has
		if r["ok"]:
			var parsed := parse_markdown(r["data"])
			if parsed["ok"]:
				normalize_images(str(parsed["markdown"]))
	var out := content
	for k in range(refs.size() - 1, -1, -1):
		var ref: Dictionary = refs[k]
		var t := _plan_target(ref)
		if bool(ref["remote"]) and not t.begins_with(FILE_PREFIX) and not t.begins_with(UPLOAD_PREFIX):
			continue                                        # web picture: stays an external picture
		var info: Dictionary = att.get(t, att.get(str(ref["target"]), {}))
		var local_target := str(info.get("target", ref["target"]))
		var raw := str(ref["raw"])
		var local_raw := raw.replace("(" + str(ref["target"]), "(" + local_target)
		var s0 := int(ref["start"])
		var e0 := int(ref["end"])
		if not placeable(out, s0, e0):
			out = out.substr(0, s0) + stand_in(local_raw) + out.substr(e0)
			if t.begins_with(UPLOAD_PREFIX):
				(plan["inline"] as Array).append(t)
			continue
		var uid := ""
		if t.begins_with(FILE_PREFIX):
			var url := str(_signed.get(t.substr(FILE_PREFIX.length()), ""))
			if not url.is_empty():
				out = out.substr(0, int(ref["target_start"])) + url + out.substr(int(ref["target_end"]))
				plan["active"] = true
				continue
			# a file of another page / not readable any more: send it again from the local file (or reuse its upload)
			var up: Dictionary = await _upload_path(str(info.get("path", "")))
			uid = str(up.get("id", ""))
		elif t.begins_with(UPLOAD_PREFIX):
			uid = t.substr(UPLOAD_PREFIX.length())
		if uid.is_empty():
			out = out.substr(0, s0) + stand_in(local_raw) + out.substr(e0)
			continue
		var marker := MARK + local_raw.replace("`", "'")
		var line_start := out.rfind("\n", s0 - 1) + 1 if s0 > 0 else 0
		var line_end := out.find("\n", e0)
		if line_end < 0:
			line_end = out.length()
		var alone := (out.substr(line_start, s0 - line_start) + out.substr(e0, line_end - e0)).strip_edges().is_empty()
		if alone:
			# the line before / after must be blank too, else the picture line belongs to a longer paragraph
			var before := out.substr(0, line_start).trim_suffix("\n")
			var prev := before.substr(before.rfind("\n") + 1) if line_start > 0 else ""
			var after := out.substr(line_end + 1) if line_end < out.length() else ""
			var nxt := after.get_slice("\n", 0)
			alone = prev.strip_edges().is_empty() and nxt.strip_edges().is_empty()
		var piece := "`" + marker + "`" if alone else "\n\n`" + marker + "`\n\n"
		out = out.substr(0, s0) + piece + out.substr(e0)
		(plan["uploads"] as Array).push_front({"uid": uid, "marker": marker, "alt": str(ref["alt"]), "ref": t,
			"path": str(info.get("path", ""))})
		plan["active"] = true
	plan["content"] = out
	return plan


## The ref a picture of the Notion input stands for: a pre-signed link to one of Notion's own files (copied into a
## note by a version before wave 9) counts as that file, never as an external web picture.
static func _plan_target(ref: Dictionary) -> String:
	var t := str(ref["target"])
	if bool(ref["remote"]) and is_hosted(t):
		return FILE_PREFIX + file_key(t)
	return t


## After the Markdown write: insert the uploaded pictures at their placeholders and replace pictures Notion stored as
## external links to its own files. -> {remap: {old ref: notion-file:<key>}, failed: [{ref, path, name, error}]}
## A failed replacement is reported (the engine shows it and sends the note again next run), never silently left as
## an external picture whose link expires.
func _attach_images(page_id: String, plan: Dictionary, att: Dictionary) -> Dictionary:
	var remap := {}
	var failed: Array = []
	var blocks: Array = await _list_blocks(page_id)
	var queue := {}
	for up: Dictionary in plan["uploads"]:
		if not queue.has(up["marker"]):
			queue[up["marker"]] = []
		(queue[up["marker"]] as Array).append(up)
	var pending_urls := {}
	for b: Dictionary in blocks:
		var text := str(b.get("text", ""))
		if str(b["type"]) != "image" and queue.has(text) and not (queue[text] as Array).is_empty():
			var up: Dictionary = (queue[text] as Array).pop_front()
			var r: Dictionary = await _append_upload(b, str(up["uid"]), _caption_of(str(up["alt"])), str(up.get("path", "")))
			if not r["ok"]:
				failed.append({"ref": str(up["ref"]), "path": str(up.get("path", "")), "error": str(r["error"])})
				continue                                    # the stand-in stays in the page (lossless)
			var nb := _first_result(r["data"])
			await _call(req_delete_block(str(b["id"])))
			var url := _image_url(nb)
			if url.is_empty():
				pending_urls[str(nb.get("id", ""))] = str(up["ref"])
			else:
				_signed[file_key(url)] = url
				remap[str(up["ref"])] = FILE_PREFIX + file_key(url)
		elif str(b["type"]) == "image" and str(b.get("image_type", "")) == "external" and is_hosted(str(b.get("url", ""))):
			var ref := FILE_PREFIX + file_key(str(b["url"]))
			var path := str((att.get(ref, {}) as Dictionary).get("path", ""))
			if path.is_empty():
				continue                                    # not one of ours (no local file to send)
			var upr: Dictionary = await _upload_path(path)
			if str(upr.get("id", "")).is_empty():
				failed.append({"ref": ref, "path": path, "error": str(upr.get("error", ""))})
				continue
			var r2: Dictionary = await _append_upload(b, str(upr["id"]), str(b.get("caption", "")), path)
			if not r2["ok"]:
				failed.append({"ref": ref, "path": path, "error": str(r2["error"])})
				continue
			await _call(req_delete_block(str(b["id"])))
			var nb2 := _first_result(r2["data"])
			var url2 := _image_url(nb2)
			if url2.is_empty():
				pending_urls[str(nb2.get("id", ""))] = ref
			else:
				_signed[file_key(url2)] = url2
				remap[ref] = FILE_PREFIX + file_key(url2)
	for marker: String in queue:
		for up: Dictionary in queue[marker]:
			failed.append({"ref": str(up["ref"]), "path": str(up.get("path", "")), "error": I18n.t("The picture could not be placed in the Notion page.")})
	if not pending_urls.is_empty():
		var again: Array = await _list_blocks(page_id)
		for b2: Dictionary in again:
			if pending_urls.has(str(b2["id"])) and not str(b2.get("url", "")).is_empty():
				_signed[file_key(str(b2["url"]))] = str(b2["url"])
				remap[pending_urls[str(b2["id"])]] = FILE_PREFIX + file_key(str(b2["url"]))
	return {"remap": remap, "failed": failed}


## Append the file upload `uid` as an image block after block `b`. A REUSED upload Notion no longer accepts (expired
## before its first attachment, or unknown) is forgotten and the picture uploaded once more from `path`.
## -> {ok, data, error}
func _append_upload(b: Dictionary, uid: String, caption: String, path: String) -> Dictionary:
	var r := await _call(req_append_image(str(b["parent"]), str(b["id"]), uid, caption))
	if not r["ok"] and int(r["code"]) in [400, 404] and _is_cached_upload(uid) and not path.is_empty():
		_forget_upload(uid)
		var up: Dictionary = await _upload_path(path)
		if str(up.get("id", "")).is_empty():
			return {"ok": false, "data": null, "error": str(up.get("error", r["error"]))}
		uid = str(up["id"])
		r = await _call(req_append_image(str(b["parent"]), str(b["id"]), uid, caption))
	if not r["ok"]:
		return {"ok": false, "data": r["data"], "error": str(r["error"])}
	_remember_upload(uid)
	return {"ok": true, "data": r["data"], "error": ""}


func _load_uploads() -> void:
	if _uploads_loaded:
		return
	_uploads_loaded = true
	if _state_dir.is_empty():
		return
	var d: Variant = Store.read_json(_state_dir.path_join(UPLOADS_FILE), {})
	if d is Dictionary and (d as Dictionary).get("uploads") is Dictionary:
		_uploads = d["uploads"]


func _save_uploads() -> void:
	if not _state_dir.is_empty():
		Store.write_json(_state_dir.path_join(UPLOADS_FILE), {"version": 1, "uploads": _uploads})


func _is_cached_upload(uid: String) -> bool:
	_load_uploads()
	return _uploads.values().has(uid)


## An upload was attached: from now on it can be attached again (docs) — remember it for its content.
func _remember_upload(uid: String) -> void:
	_load_uploads()
	var h := str(_upload_hash.get(uid, ""))
	if not h.is_empty() and str(_uploads.get(h, "")) != uid:
		_uploads[h] = uid
		_save_uploads()


func _forget_upload(uid: String) -> void:
	_load_uploads()
	for h: String in _uploads.keys():
		if str(_uploads[h]) == uid:
			_uploads.erase(h)
	_save_uploads()


## Caption for Notion: the alt text without an Obsidian size ("Karte|300" -> "Karte"; Notion has no picture width).
static func _caption_of(alt: String) -> String:
	var parts := alt.split("|")
	if parts.size() > 1 and RegEx.create_from_string("^\\s*\\d{1,5}(x\\d{1,5})?\\s*$").search(parts[parts.size() - 1]) != null:
		parts.remove_at(parts.size() - 1)
	return "|".join(parts).replace("\\]", "]")


static func _first_result(data: Variant) -> Dictionary:
	if data is Dictionary and (data as Dictionary).get("results") is Array and not (data["results"] as Array).is_empty() and data["results"][0] is Dictionary:
		return data["results"][0]
	return {}


static func _image_url(block: Dictionary) -> String:
	var img: Variant = block.get("image")
	if not (img is Dictionary):
		return ""
	var t := str(img.get("type", ""))
	if img.get(t) is Dictionary:
		return str(img[t].get("url", ""))
	return ""


static func req_children(block_id: String, cursor: String = "") -> Dictionary:
	var u := "%s/blocks/%s/children?page_size=100" % [API, block_id]
	if not cursor.is_empty():
		u += "&start_cursor=" + cursor.uri_encode()
	return {"url": u, "method": HTTPClient.METHOD_GET, "body": ""}


static func req_append_image(parent_id: String, after_id: String, upload_id: String, caption: String) -> Dictionary:
	var cap: Array = [{"type": "text", "text": {"content": caption.substr(0, 2000)}}] if not caption.is_empty() else []
	var body := {"children": [{"object": "block", "type": "image", "image": {"type": "file_upload", "file_upload": {"id": upload_id}, "caption": cap}}],
		"position": {"type": "after_block", "after_block": {"id": after_id}}}
	return {"url": "%s/blocks/%s/children" % [API, parent_id], "method": HTTPClient.METHOD_PATCH, "body": JSON.stringify(body)}


static func req_delete_block(block_id: String) -> Dictionary:
	return {"url": "%s/blocks/%s" % [API, block_id], "method": HTTPClient.METHOD_DELETE, "body": ""}


static func req_me() -> Dictionary:
	return {"url": API + "/users/me", "method": HTTPClient.METHOD_GET, "body": ""}


static func req_create_upload(name: String, mime: String, parts: int = 1) -> Dictionary:
	var body := {"filename": name, "content_type": mime}
	if parts > 1:
		body["mode"] = "multi_part"
		body["number_of_parts"] = parts
	return {"url": API + "/file_uploads", "method": HTTPClient.METHOD_POST, "body": JSON.stringify(body)}


## All blocks of a page in document order: [{id, parent, type, text, image_type, url, caption}] (nested blocks up to 3
## levels deep, never into child pages / databases).
func _list_blocks(page_id: String) -> Array:
	var out: Array = []
	await _collect_blocks(page_id, out, 0)
	return out


func _collect_blocks(parent: String, out: Array, depth: int) -> void:
	var cursor := ""
	while true:
		var r := await _call(req_children(parent, cursor))
		if not r["ok"] or not (r["data"] is Dictionary):
			return
		var data: Dictionary = r["data"]
		for b in data.get("results", []):
			if not (b is Dictionary):
				continue
			var type := str(b.get("type", ""))
			var e := {"id": str(b.get("id", "")), "parent": parent, "type": type, "text": "", "image_type": "", "url": "", "caption": ""}
			var inner: Variant = b.get(type)
			if inner is Dictionary:
				if (inner as Dictionary).get("rich_text") is Array:
					e["text"] = _plain(inner["rich_text"])
				if type == "image":
					e["image_type"] = str(inner.get("type", ""))
					e["url"] = _image_url(b)
					if inner.get("caption") is Array:
						e["caption"] = _plain(inner["caption"])
			out.append(e)
			if bool(b.get("has_children", false)) and depth < 3 and not (type in ["child_page", "child_database"]):
				await _collect_blocks(str(e["id"]), out, depth + 1)
		var next: Variant = data.get("next_cursor")
		if not bool(data.get("has_more", false)) or next == null:
			return
		cursor = str(next)


static func _plain(rich: Array) -> String:
	var s := ""
	for part in rich:
		if part is Dictionary:
			if part.has("plain_text"):
				s += str(part["plain_text"])
			elif part.get("text") is Dictionary:
				s += str(part["text"].get("content", ""))
	return s


## The workspace's upload limit per file (bytes; 0 = unknown). Asked once per run, only when a picture is sent.
func _upload_limit() -> int:
	if _limit >= 0:
		return _limit
	_limit = 0
	var r := await _call(req_me())
	if r["ok"] and r["data"] is Dictionary:
		var bot: Variant = r["data"].get("bot")
		if bot is Dictionary and bot.get("workspace_limits") is Dictionary:
			_limit = int(bot["workspace_limits"].get("max_file_upload_size_in_bytes", 0))
	return _limit


## Binary call to the Notion API (file upload send) with the 429 / Retry-After handling. -> {ok, code, data, error}
func _raw(full_url: String, content_type: String, body: PackedByteArray) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	var res := {}
	for attempt in MAX_RETRIES + 1:
		res = await _send_raw(full_url, content_type, body)
		var code := int(res.get("code", 0))
		if (code == 429 or code == 529) and attempt < MAX_RETRIES:
			await tree.create_timer(retry_after(res.get("headers", {}))).timeout
			continue
		break
	var data: Variant = SyncHttp.json(res)
	var c := int(res.get("code", 0))
	if not res.get("ok", false):
		return {"ok": false, "code": c, "data": data, "error": error_message(c, data, str(res.get("error", "")))}
	return {"ok": true, "code": c, "data": data, "error": ""}


## One binary POST (polite interval first). -> SyncHttp.fetch_raw result. Overridden by tests.
func _send_raw(full_url: String, content_type: String, body: PackedByteArray) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	await tree.create_timer(MIN_INTERVAL_MS / 1000.0).timeout
	var hdrs := ["Authorization: Bearer " + _token(), "Notion-Version: " + str(config.get("notion_version", VERSION)), "Content-Type: " + content_type]
	return await SyncHttp.fetch_raw(full_url, HTTPClient.METHOD_POST, hdrs, body, 300.0)


## Download of a pre-signed link from the API's answer (no Authorization header: the link itself is the permission;
## the official way to read a hosted file). Overridden by tests.
func _download(url: String) -> Dictionary:
	return await SyncHttp.fetch_raw(url, HTTPClient.METHOD_GET, [], PackedByteArray(), 300.0)


static func _too_large(data: Variant) -> bool:
	var msg := str((data as Dictionary).get("message", "")).to_lower() if data is Dictionary else ""
	return msg.contains("size") or msg.contains("too large") or msg.contains("limit")


## Upload (or reuse the earlier upload of) a local picture file. -> {id, error}. Counted in attachment_stats().
func _upload_path(path: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {"id": "", "error": I18n.t("The picture file is missing locally.")}
	var rd: Dictionary = await SyncAttach.off_main(func() -> Dictionary: return SyncAttach.read_hashed(path))
	var bytes: PackedByteArray = rd["bytes"]
	if bytes.is_empty():
		return {"id": "", "error": I18n.t("The picture file could not be read.")}
	var r: Dictionary = await put_attachment("", bytes, path.get_file(), {"mime": SyncAttach.MIME.get(path.get_extension().to_lower(), "application/octet-stream"), "hash": str(rd["hash"])})
	if not r.get("ok", false):
		return {"id": "", "error": str(r.get("error", ""))}
	if not bool(r.get("reused", false)):
		_att_stats["sent"] = int(_att_stats["sent"]) + 1
		_att_stats["bytes"] = int(_att_stats["bytes"]) + bytes.size()
		(_att_stats["names"] as Array).append(path.get_file())
	return {"id": str(r.get("ref", "")).trim_prefix(UPLOAD_PREFIX), "error": ""}


## opts: {mime, hash (SHA-256 of bytes; computed when missing)}. A picture whose upload was attached before is not sent
## again: its file_upload id is reused ({reused: true}). Too large -> {skip: true, limit: <bytes>} (lasting problem).
func put_attachment(_want: String, bytes: PackedByteArray, name: String, opts: Dictionary = {}) -> Dictionary:
	_load_uploads()
	var hash := str(opts.get("hash", ""))
	if hash.is_empty():
		hash = await SyncAttach.off_main(func() -> String: return SyncAttach.NotesScript.attachment_hash(bytes))
	if _uploads.has(hash):
		var cid := str(_uploads[hash])
		_upload_hash[cid] = hash
		return {"ok": true, "error": "", "ref": UPLOAD_PREFIX + cid, "rev": "", "reused": true}
	var limit: int = await _upload_limit()
	if limit > 0 and bytes.size() > limit:
		return fail(I18n.t("The picture (%s) is larger than this Notion workspace allows per file (%s).") % [Store.human_size(bytes.size()), Store.human_size(limit)], {"skip": true, "limit": limit})
	var mime := str(opts.get("mime", SyncAttach.MIME.get(name.get_extension().to_lower(), "application/octet-stream")))
	var parts := 1 if bytes.size() <= SINGLE_PART_MAX else ceili(float(bytes.size()) / PART_SIZE)
	var c := await _call(req_create_upload(name, mime, parts))
	if not c["ok"] or not (c["data"] is Dictionary) or str(c["data"].get("id", "")).is_empty():
		return fail(str(c["error"]) if not c["ok"] else I18n.t("Unexpected response from Notion (no file upload)."), {"skip": int(c["code"]) == 400 and _too_large(c["data"]), "limit": limit})
	var uid := str(c["data"]["id"])
	for i in parts:
		var chunk := bytes if parts == 1 else bytes.slice(i * PART_SIZE, mini((i + 1) * PART_SIZE, bytes.size()))
		var fields: Array = []
		if parts > 1:
			fields.append({"name": "part_number", "text": str(i + 1)})
		fields.append({"name": "file", "filename": name, "content_type": mime, "bytes": chunk})
		var mp: Dictionary = await SyncAttach.off_main(func() -> Dictionary: return SyncHttp.multipart(fields))   # copies the bytes
		var sres: Dictionary = await _raw("%s/file_uploads/%s/send" % [API, uid], str(mp["content_type"]), mp["body"])
		if not sres["ok"]:
			if int(sres["code"]) == 400 and _too_large(sres["data"]):
				return fail(I18n.t("The picture (%s) is larger than this Notion workspace allows per file.") % Store.human_size(bytes.size()), {"skip": true, "limit": limit})
			return fail(str(sres["error"]))
	if parts > 1:
		var done := await _call({"url": "%s/file_uploads/%s/complete" % [API, uid], "method": HTTPClient.METHOD_POST, "body": "{}"})
		if not done["ok"]:
			return fail(str(done["error"]))
	_upload_hash[uid] = hash
	return {"ok": true, "error": "", "ref": UPLOAD_PREFIX + uid, "rev": ""}


func get_attachment(ref: String) -> Dictionary:
	if not ref.begins_with(FILE_PREFIX):
		return fail(I18n.t("Not found in Notion."), {"missing": true})
	var key := ref.substr(FILE_PREFIX.length())
	var url := str(_signed.get(key, ""))
	if url.is_empty():
		return fail(I18n.t("The picture link from Notion has expired – the picture is fetched in the next run."))
	var r: Dictionary = await _download(url)
	if not r.get("ok", false):
		return fail(I18n.t("The picture could not be downloaded from Notion (%s) – it is fetched in the next run.") % str(r.get("error", "")))
	return {"ok": true, "error": "", "bytes": r["body"], "name": key.get_slice("/", 1).uri_decode(), "rev": ""}
