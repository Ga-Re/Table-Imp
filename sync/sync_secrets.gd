class_name SyncSecrets
extends RefCounted
## Secret values of sync targets (Notion / Joplin / GitHub tokens, WebDAV passwords) live OUTSIDE the workspace, because the
## workspace is often a cloud folder (iCloud / Dropbox) and is shared between computers.
##
## Backends, tried in this order:
##   "keychain" – macOS login keychain through the system `security` tool (generic passwords,
##                service SERVICE, account "<target id>:<key>"). Used on macOS in normal runs.
##   "login"    – Windows: the app settings file, each value encrypted for the Windows account (DPAPI: only the same person on
##                the same computer can read it). PowerShell does it, a quarter of a second each time: every value is read once in the
##                background (warm_up) and kept in memory, a new one is encrypted in the background and written when that is done.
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

## Test hook: force a backend ("keychain" / "login" / "settings"); "" = automatic.
static var forced_backend := ""

const SEALED := "win:"
static var _open: Dictionary = {}           # Windows: account -> value, everything that stands encrypted in the settings
static var _opener: Thread                  # reads them once
static var _opened := false
static var _wanted: Dictionary = {}         # account -> number of the newest value on its way to the settings
static var _done: Dictionary = {}           # account -> [number, encrypted | ""] from the workers, see settle()
static var _done_lock := Mutex.new()
static var _count := 0


static func uses_secrets(provider_id: String) -> bool:
	return PROVIDERS.has(provider_id)


## Backend used for new values: "keychain", "login" or "settings".
static func backend() -> String:
	if not forced_backend.is_empty():
		return forced_backend
	if _keychain_available():
		return "keychain"
	if _login_available():
		return "login"
	return "settings"


## Values are kept encrypted by the system.
static func is_safe() -> bool:
	return backend() != "settings"


static func _login_available() -> bool:
	return OS.get_name() == "Windows" and (OS.get_environment("DMC_TEST_KEYCHAIN") == "1" or OS.get_environment("DMC_WORKSPACE").is_empty())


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
	if backend() == "login":
		return I18n.t("The token or password is stored encrypted for your Windows account on this computer, not in the workspace. On another computer, enter it again.")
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
	elif backend() == "login":
		_seal_later(_account(target_id, key), value)
		return "login"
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
	var acc := _account(target_id, key)
	if _open.has(acc):
		return str(_open[acc])
	var all: Variant = App.get_setting(SETTING, {})
	var v := str((all as Dictionary).get(acc, "")) if all is Dictionary else ""
	if not v.begins_with(SEALED):
		if not v.is_empty() and backend() == "login":
			_seal_later(acc, v)                    # from a run that could not encrypt
		return v
	warm_up()
	_take_opened()
	return str(_open.get(acc, ""))


## Delete a value from every backend.
static func remove(target_id: String, key: String) -> void:
	_take_opened()
	_open.erase(_account(target_id, key))
	_wanted.erase(_account(target_id, key))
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

# ================================================================ Windows: encrypted for the account

## Reads every encrypted value in the background, once. Called at the start, so nobody waits for the first one.
static func warm_up() -> void:
	if _opened or backend() != "login":
		return
	_opened = true
	var all: Variant = App.get_setting(SETTING, {})
	var accounts: Array = []
	var sealed := PackedStringArray()
	if all is Dictionary:
		for acc: Variant in all:
			if str(all[acc]).begins_with(SEALED):
				accounts.append(str(acc))
				sealed.append(str(all[acc]).trim_prefix(SEALED))
	if accounts.is_empty():
		return
	App.tree_exiting.connect(_take_opened)
	_opener = Thread.new()
	_opener.start(func() -> Dictionary:
		var plain := seal(sealed, false)
		var found := {}
		for i in accounts.size():
			if i < plain.size() and not plain[i].is_empty():
				found[accounts[i]] = Marshalls.base64_to_utf8(plain[i])
		_take_opened.call_deferred()
		return found)


## Main thread: the values the thread has read, waiting for it if it still runs.
static func _take_opened() -> void:
	if _opener == null:
		return
	var found: Dictionary = _opener.wait_to_finish()
	_opener = null
	_open.merge(found)                         # what was put in the meantime is newer and stays


## THREAD-SAFE, BLOCKING. Encrypts (or opens) values in base64 for the Windows account. -> the results in base64, "" = refused
static func seal(values: PackedStringArray, encrypt: bool) -> PackedStringArray:
	var r := Platform.powershell("""
Load-Part 'System.Security'
while ($null -ne ($line = Next)) {
	try { '+' + [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::%s([Convert]::FromBase64String($line), $null, 'CurrentUser')) }
	catch { '-' }
}""" % ("Protect" if encrypt else "Unprotect"), values)
	var out := PackedStringArray()
	for l: String in r["lines"]:
		if l.begins_with("+") or l == "-":
			out.append(l.substr(1))
	return out


static func _seal_later(acc: String, value: String) -> void:
	_open[acc] = value
	_count += 1
	var n := _count
	_wanted[acc] = n
	if not App.tree_exiting.is_connected(settle):
		App.tree_exiting.connect(settle)           # the app has waited for its workers by then
	Store.spawn(func() -> void:
		var r := seal(PackedStringArray([Marshalls.utf8_to_base64(value)]), true)
		_done_lock.lock()
		if n > int((_done.get(acc, [0]) as Array)[0]):
			_done[acc] = [n, r[0] if r.size() == 1 else ""]
		_done_lock.unlock()
		settle.call_deferred(), "encrypt a token")


## Writes what the workers have encrypted. A value Windows refused stands there as it is, like on a system without encryption.
static func settle() -> void:
	_done_lock.lock()
	var done := _done
	_done = {}
	_done_lock.unlock()
	if done.is_empty():
		return
	var all: Variant = App.get_setting(SETTING, {})
	var d: Dictionary = (all as Dictionary).duplicate() if all is Dictionary else {}
	for acc: String in done:
		if int(_wanted.get(acc, 0)) != int(done[acc][0]):
			continue                               # removed or changed again in the meantime
		_wanted.erase(acc)
		if str(done[acc][1]).is_empty():
			push_warning("SyncSecrets: Windows could not encrypt a token, it stands open in the app settings.")
		d[acc] = SEALED + str(done[acc][1]) if not str(done[acc][1]).is_empty() else str(_open.get(acc, ""))
	App.set_setting(SETTING, d)
