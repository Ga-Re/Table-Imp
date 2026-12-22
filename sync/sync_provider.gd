class_name SyncProvider
extends RefCounted
## Interface every sync provider implements. Methods may be coroutines (network providers) —
## callers always `await` them. All methods return Dictionaries with `ok` and a translated `error`.
##
## A provider exchanges notes in its "remote form":
##   * capabilities().frontmatter == true : the complete .md text incl. dmc_* frontmatter
##   * otherwise                          : "# <Titel>\n\n<body>" (identity lives in the sync state)

var config: Dictionary = {}


func _init(cfg: Dictionary = {}) -> void:
	config = cfg


## {frontmatter, folders, delete, rename, two_way, lossy, threaded}
##   lossy    : the remote may reformat what we write (re-read after writing to learn its version)
##   threaded : all calls are blocking and must run on a worker thread (never on the main thread)
func capabilities() -> Dictionary:
	return {"frontmatter": false, "folders": false, "delete": false, "rename": false, "two_way": false, "lossy": false, "threaded": false}


## Connection test for the settings UI. -> {ok, error, info}
func check() -> Dictionary:
	return {"ok": true, "error": "", "info": ""}


## -> {ok, error, entries: Array[Dictionary], warnings: Array[String]}
## entry: {remote_id, path, mtime (unix sec, 0 = unknown), title?, placeholder?: bool}
func list_remote() -> Dictionary:
	return {"ok": false, "error": I18n.t("Not supported."), "entries": [], "warnings": []}


## -> {ok, error, markdown, mtime, skip?: bool}   (skip: note must be left alone, error explains why)
func read(_remote_id: String) -> Dictionary:
	return fail(I18n.t("Not supported."))


## remote_id "" = create at `path`. meta: {id, title, on_id?: Callable(remote id)}: a provider that sends more requests after
## creating the note calls on_id as soon as it knows the id. -> {ok, error, remote_id, path, mtime}
func write(_remote_id: String, _path: String, _markdown: String, _meta: Dictionary = {}) -> Dictionary:
	return fail(I18n.t("Not supported."))


## Soft delete (trash) on the remote side. -> {ok, error}
func delete(_remote_id: String) -> Dictionary:
	return fail(I18n.t("Not supported."))


## -> {ok, error, remote_id, path}
func move(_remote_id: String, _new_path: String) -> Dictionary:
	return fail(I18n.t("Not supported."))


static func fail(message: String, extra: Dictionary = {}) -> Dictionary:
	var d := {"ok": false, "error": message}
	d.merge(extra)
	return d


## "# Titel\n\nbody" -> {title, body}. A missing heading yields title "".
static func split_title(form: String) -> Dictionary:
	var t := form.replace("\r\n", "\n")
	var lines := t.split("\n")
	var i := 0
	while i < lines.size() and lines[i].strip_edges().is_empty():
		i += 1
	if i < lines.size() and lines[i].begins_with("# "):
		var title := lines[i].substr(2).strip_edges()
		var rest := "\n".join(lines.slice(i + 1))
		return {"title": title, "body": _trim_newlines(rest)}
	return {"title": "", "body": _trim_newlines(t)}


static func join_title(title: String, body: String) -> String:
	var b := _trim_newlines(body.replace("\r\n", "\n"))
	return "# %s\n\n%s" % [title.replace("\n", " ").strip_edges(), b] if not b.is_empty() else "# %s\n" % title.replace("\n", " ").strip_edges()


static func _trim_newlines(s: String) -> String:
	var a := 0
	while a < s.length() and s[a] == "\n":
		a += 1
	var b := s.length()
	while b > a and (s[b - 1] == "\n" or s[b - 1] == " " or s[b - 1] == "\t"):
		b -= 1
	return s.substr(a, b - a)
