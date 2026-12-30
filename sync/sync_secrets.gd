class_name SyncSecrets
extends RefCounted
## Secret values of sync targets (Notion / Joplin / GitHub tokens, WebDAV passwords) live OUTSIDE the workspace, because the
## workspace is often a cloud folder (iCloud / Dropbox) and is shared between computers.
##
## Backends, tried in this order:
##   "keychain" – macOS login keychain through the system `security` tool (generic passwords,
##                service SERVICE, account "<target id>:<key>"). Used on macOS in normal runs.
##   "settings" – the app settings file in the user data dir (App.set_setting("sync_secrets", …)),
##                not encrypted. Used on other systems, when the keychain refuses, and in isolated
##                runs (DMC_WORKSPACE set: tests must never touch the user's keychain, unless
##                DMC_TEST_KEYCHAIN=1 explicitly asks for it).
## All calls are synchronous but cheap (one short `security` process); callers cache the values.

## integrate (wave 8, remote request): neutral name — the store also keeps the remote tokens ("remote:tokens").
const SERVICE := "Table Imp"
const TEST_SERVICE := "Table Imp test"
const SETTING := "sync_secrets"
const SECURITY := "/usr/bin/security"
const B64 := "b64:"
const MAX_LINE := 3900
## Config keys of sync providers that hold secrets.
const KEYS: Array[String] = ["token"]

## Providers whose config holds secrets.
const PROVIDERS: Array[String] = ["notion", "joplin", "webdav", "github", "legendkeeper"]

## Test hook: force a backend ("keychain" / "settings"); "" = automatic.
static var forced_backend := ""


static func uses_secrets(provider_id: String) -> bool:
	return PROVIDERS.has(provider_id)


## Backend used for new values: "keychain" or "settings".
static func backend() -> String:
	if not forced_backend.is_empty():
		return forced_backend
	if _keychain_available():
		return "keychain"
	return "settings"


static func _keychain_available() -> bool:
	if OS.get_name() != "macOS" or not FileAccess.file_exists(SECURITY):
		return false
	if OS.get_environment("DMC_TEST_KEYCHAIN") == "1":
		return true
	return OS.get_environment("DMC_WORKSPACE").is_empty()


static func _service() -> String:
	return TEST_SERVICE if OS.get_environment("DMC_TEST_KEYCHAIN") == "1" else SERVICE


static func _account(target_id: String, key: String) -> String:
	return "%s:%s" % [target_id, key]


## Translated sentence for the target editor: where the token is kept.
static func storage_text() -> String:
	if backend() == "keychain":
		return I18n.t("The token or password is stored in the macOS keychain of this Mac, not in the workspace. On another computer, enter it again.")
	return I18n.t("The token or password is stored in the app settings of this computer (not encrypted), not in the workspace. On another computer, enter it again.")


## Store `value` (empty = delete). Returns the backend that holds it now ("" when deleted / failed).
static func put(target_id: String, key: String, value: String) -> String:
	if value.is_empty():
		remove(target_id, key)
		return ""
	if backend() == "keychain":
		var code := _add(PackedStringArray(["add-generic-password", "-U", "-s", _service(), "-a", _account(target_id, key),
			"-l", "%s (%s)" % [_service(), key], "-w", B64 + Marshalls.utf8_to_base64(value)]))
		if code == 0:
			_settings_put(target_id, key, "")          # never keep a second copy
			return "keychain"
		push_warning("SyncSecrets: keychain refused the token (code %d), using the app settings." % code)
	_settings_put(target_id, key, value)
	return "settings"


## Runs one command of the `security` tool through its input, so the value never stands in the list of running programs.
## The tool cuts a line after about 4000 characters: a longer one (the links of a few dozen phones) goes the open way. -> exit code
static func _add(args: PackedStringArray) -> int:
	var line := ""
	for a in args:
		line += "\"%s\" " % a.replace("\\", "\\\\").replace("\"", "\\\"")
	var p := OS.execute_with_pipe(SECURITY, ["-i"], false) if line.length() < MAX_LINE and not line.contains("\n") else {}
	if p.is_empty():
		return OS.execute(SECURITY, args, [], true)
	var io: FileAccess = p["stdio"]
	io.store_string(line + "\n")
	io.close()                                  # the end of its input: it runs the command and ends
	while OS.is_process_running(int(p["pid"])):
		OS.delay_msec(2)
	return OS.get_process_exit_code(int(p["pid"]))


## Stored value or "" (keychain first, then the app settings).
static func fetch(target_id: String, key: String) -> String:
	if backend() == "keychain":
		var out: Array = []
		var code := OS.execute(SECURITY, ["find-generic-password", "-s", _service(), "-a", _account(target_id, key), "-w"], out, true)
		if code == 0 and not out.is_empty():
			var v := str(out[0]).strip_edges(false, true)
			# stored base64-wrapped: `security -w` prints values with quotes / non-ASCII as hex
			if v.begins_with(B64):
				v = Marshalls.base64_to_utf8(v.substr(B64.length()))
			if not v.is_empty():
				return v
	var all: Variant = App.get_setting(SETTING, {})
	if all is Dictionary:
		return str((all as Dictionary).get(_account(target_id, key), ""))
	return ""


## Delete a value from every backend.
static func remove(target_id: String, key: String) -> void:
	if _keychain_available() and forced_backend != "settings":
		var out: Array = []
		OS.execute(SECURITY, ["delete-generic-password", "-s", _service(), "-a", _account(target_id, key)], out, true)
	_settings_put(target_id, key, "")


static func _settings_put(target_id: String, key: String, value: String) -> void:
	var all: Variant = App.get_setting(SETTING, {})
	var d: Dictionary = (all as Dictionary).duplicate() if all is Dictionary else {}
	var acc := _account(target_id, key)
	if value.is_empty():
		if not d.has(acc):
			return
		d.erase(acc)
	else:
		if str(d.get(acc, "")) == value:
			return
		d[acc] = value
	App.set_setting(SETTING, d)
