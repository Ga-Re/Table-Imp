class_name AppUpdate
extends RefCounted
## App updates from the GitHub releases of the project: look for a newer version (at start at most once a day, or on demand
## in Settings → About), show what changed (the release notes of every version in between), download the .dmg, check it
## against the digest GitHub publishes, copy the app out of it next to the running one, and swap the two after the app quit
## (a small shell script waits for the process to end, swaps, and starts the new version).
## Stable releases only; pre-releases with the setting "update_prerelease".

const RELEASES_API := "https://api.github.com/repos/Ga-Re/Table-Imp/releases?per_page=30"
const RELEASES_PAGE := "https://github.com/Ga-Re/Table-Imp/releases"
const BUNDLE_ID := "io.github.ga-re.tableimp"
const SETTING_AUTO := "update_check"          # look at start (default on)
const SETTING_PRE := "update_prerelease"      # include test versions (default off)
const SETTING_LAST := "update_last_check"     # date of the last look at start
const SETTING_SKIP := "update_skip"           # a version the user skipped
const SETTING_DONE := "update_done"           # the version an update installed (a toast on the next start)

## The newest update found in this app run ({} = none / not looked yet).
static var found: Dictionary = {}

# ================================================================ versions

## "v0.2.0" → "0.2.0"
static func version_of(tag: String) -> String:
	var t := tag.strip_edges()
	return t.substr(1) if t.begins_with("v") or t.begins_with("V") else t


## Compare two versions ("1.2.3", "1.2.3-beta.2"): -1, 0, 1. A pre-release is lower than its release.
static func compare(a: String, b: String) -> int:
	var pa := _split(a)
	var pb := _split(b)
	for i in 3:
		if pa[0][i] != pb[0][i]:
			return -1 if pa[0][i] < pb[0][i] else 1
	var ra: Array = pa[1]
	var rb: Array = pb[1]
	if ra.is_empty() or rb.is_empty():
		return 0 if ra.size() == rb.size() else (1 if ra.is_empty() else -1)
	for i in mini(ra.size(), rb.size()):
		var x: String = ra[i]
		var y: String = rb[i]
		if x == y:
			continue
		if x.is_valid_int() and y.is_valid_int():
			return -1 if int(x) < int(y) else 1
		if x.is_valid_int() != y.is_valid_int():
			return -1 if x.is_valid_int() else 1
		return -1 if x < y else 1
	return 0 if ra.size() == rb.size() else (-1 if ra.size() < rb.size() else 1)


static func _split(v: String) -> Array:
	var s := version_of(v).get_slice("+", 0)
	var pre := ""
	var i := s.find("-")
	if i >= 0:
		pre = s.substr(i + 1)
		s = s.left(i)
	var nums: Array = [0, 0, 0]
	var parts := s.split(".")
	for n in mini(3, parts.size()):
		nums[n] = int(parts[n]) if parts[n].is_valid_int() else 0
	return [nums, Array(pre.split(".", false)) if not pre.is_empty() else []]


## From the GitHub releases (API list): the newest version above `current` with a .dmg, or {}.
## -> {version, title, notes (Markdown of every newer version, newest first), page, prerelease, asset {name, url, size, sha256}}
static func pick(releases: Array, current: String, prerelease: bool) -> Dictionary:
	var newer: Array = []
	for r: Variant in releases:
		if not (r is Dictionary) or bool(r.get("draft", false)):
			continue
		if bool(r.get("prerelease", false)) and not prerelease:
			continue
		var v := version_of(str(r.get("tag_name", "")))
		if v.is_empty() or compare(v, current) <= 0:
			continue
		newer.append(r)
	newer.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return compare(version_of(str(x["tag_name"])), version_of(str(y["tag_name"]))) > 0)
	for r: Dictionary in newer:
		var asset := _dmg(r)
		if asset.is_empty():
			continue
		var v := version_of(str(r["tag_name"]))
		var notes := PackedStringArray()
		for o: Dictionary in newer:
			var ov := version_of(str(o["tag_name"]))
			if compare(ov, v) <= 0:
				notes.append("## %s\n\n%s" % [str(o.get("name", "")) if not str(o.get("name", "")).is_empty() else ov, str(o.get("body", "")).strip_edges()])
		return {"version": v, "title": str(r.get("name", v)), "notes": "\n\n".join(notes), "page": str(r.get("html_url", RELEASES_PAGE)),
			"prerelease": bool(r.get("prerelease", false)), "asset": asset}
	return {}


static func _dmg(r: Dictionary) -> Dictionary:
	for a: Variant in r.get("assets", []):
		if a is Dictionary and str(a.get("name", "")).to_lower().ends_with(".dmg"):
			var digest := str(a.get("digest", ""))
			return {"name": str(a["name"]), "url": str(a.get("browser_download_url", "")), "size": int(a.get("size", 0)),
				"sha256": digest.substr(7).to_lower() if digest.begins_with("sha256:") else ""}
	return {}

# ================================================================ looking

## Look for an update now (await). with_account: through the GitHub connection (only after the user said yes; it lifts
## GitHub's limit of 60 requests an hour). -> {ok, update ({} = none), error (English), limited (GitHub's limit reached)}
static func check(with_account: bool = false) -> Dictionary:
	var http := (Engine.get_main_loop() as SceneTree).root.get_node_or_null("/root/Http")
	if http == null:
		return {"ok": false, "update": {}, "error": "GitHub could not be reached. Check the internet connection.", "limited": false}
	var headers := ["Accept: application/vnd.github+json", "X-GitHub-Api-Version: 2022-11-28"]
	if with_account and GitHubAccount.connected():
		headers = GitHubAccount.headers()
	var res: Dictionary = await http.fetch(RELEASES_API, {"timeout": 20, "headers": headers})
	if not bool(res.get("ok", false)):
		var limited := int(res.get("code", 0)) in [403, 429]
		return {"ok": false, "update": {}, "limited": limited,
			"error": "GitHub allows no more requests right now. Please try again in an hour." if limited else "GitHub could not be reached. Check the internet connection."}
	var list: Variant = http.json(res)
	if not (list is Array):
		return {"ok": false, "update": {}, "error": "GitHub could not be reached. Check the internet connection.", "limited": false}
	found = pick(list, App.VERSION, bool(App.get_setting(SETTING_PRE, false)))
	return {"ok": true, "update": found, "error": "", "limited": false}


## At start: look at most once a day when the setting is on; a skipped version is not offered again. -> update or {} (await)
static func check_at_start() -> Dictionary:
	if not bool(App.get_setting(SETTING_AUTO, true)):
		return {}
	var today := Time.get_date_string_from_system()
	if str(App.get_setting(SETTING_LAST, "")) == today:
		return {}
	var r: Dictionary = await check()
	if bool(r["ok"]) or bool(r.get("limited", false)):
		App.set_setting(SETTING_LAST, today)      # offline: look again at the next start
	var u: Dictionary = r["update"]
	if u.is_empty() or str(App.get_setting(SETTING_SKIP, "")) == str(u["version"]):
		return {}
	return u

# ================================================================ installing

## The running app bundle (".../Table Imp.app"), "" when this is no app bundle.
static func bundle_path() -> String:
	var p := OS.get_executable_path().get_base_dir().get_base_dir().get_base_dir()
	return p if p.to_lower().ends_with(".app") else ""


## Can the update be installed here? -> "" or an English reason (then the download page is offered instead).
static func can_install() -> String:
	return install_blocker(OS.get_name(), OS.has_feature("template"), bundle_path())


static func install_blocker(os_name: String, exported: bool, bundle: String) -> String:
	if os_name != "macOS":
		return "Automatic installation is available on macOS only. Download the new version from the project page."
	if not exported or bundle.is_empty():
		return "This copy runs from the source project; updates install only in the app."
	if bundle.begins_with("/Volumes/") or bundle.contains("/AppTranslocation/"):
		return "The app runs from the disk image or a temporary place. Move it into the Applications folder first, then start it from there."
	var probe := bundle.get_base_dir().path_join(".table-imp-write-test")
	var f := FileAccess.open(probe, FileAccess.WRITE)
	if f == null:
		return "The folder of the app is not writable. Download the new version from the project page."
	f.close()
	DirAccess.remove_absolute(probe)
	return ""


## On this computer only: never in the workspace (often a synced cloud folder: a 100 MB download there would be uploaded,
## and a script others can change would be run). Tests use their workspace.
static func _work_dir() -> String:
	var iso := OS.get_environment("DMC_WORKSPACE")
	var d := iso.path_join("update") if not iso.is_empty() else OS.get_user_data_dir().path_join("update")
	Store.ensure_dir(d)
	return d


## Download the .dmg of `update` (await). on_progress(done_bytes, total_bytes); cancel = {"stop": true} stops it.
## -> {ok, path, error (English)}
static func download(update: Dictionary, on_progress: Callable = Callable(), cancel: Dictionary = {}) -> Dictionary:
	var asset: Dictionary = update.get("asset", {})
	var url := str(asset.get("url", ""))
	if not url.begins_with("https://"):
		return {"ok": false, "path": "", "error": "The update could not be downloaded."}
	if str(asset.get("sha256", "")).is_empty():
		return {"ok": false, "path": "", "error": "This version has no checksum, so it cannot be installed automatically. Download it from the project page."}
	var path := _work_dir().path_join("Table-Imp-%s.dmg" % Store.safe_filename(str(update["version"])))
	DirAccess.remove_absolute(path)
	var tree := Engine.get_main_loop() as SceneTree
	var req := HTTPRequest.new()
	req.download_file = path
	req.use_threads = true
	req.max_redirects = 8
	req.timeout = 900.0
	tree.root.add_child(req)
	var state := {"done": false, "result": 0, "code": 0}
	req.request_completed.connect(func(result: int, code: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
		state["done"] = true
		state["result"] = result
		state["code"] = code)
	var err := req.request(url, PackedStringArray(["User-Agent: " + Http.USER_AGENT]))
	if err != OK:
		req.queue_free()
		return {"ok": false, "path": "", "error": "The update could not be downloaded."}
	while not bool(state["done"]):
		if bool(cancel.get("stop", false)):
			req.cancel_request()
			req.queue_free()
			DirAccess.remove_absolute(path)
			return {"ok": false, "path": "", "error": "cancelled"}
		if on_progress.is_valid():
			on_progress.call(req.get_downloaded_bytes(), maxi(req.get_body_size(), int(asset.get("size", 0))))
		await tree.process_frame
	req.queue_free()
	if int(state["result"]) != HTTPRequest.RESULT_SUCCESS or int(state["code"]) != 200:
		DirAccess.remove_absolute(path)
		return {"ok": false, "path": "", "error": "The update could not be downloaded."}
	var sum: String = await Store.run_async(sha256_of.bind(path), "Update checksum")
	if bool(cancel.get("stop", false)):
		DirAccess.remove_absolute(path)
		return {"ok": false, "path": "", "error": "cancelled"}
	if sum != str(asset["sha256"]):
		DirAccess.remove_absolute(path)
		return {"ok": false, "path": "", "error": "The downloaded update is damaged. Please try again."}
	return {"ok": true, "path": path, "error": ""}


static func sha256_of(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	while f.get_position() < f.get_length():
		ctx.update(f.get_buffer(1 << 20))
	f.close()
	return ctx.finish().hex_encode()


## Open the disk image and copy its app next to the running one (".Table Imp.update.app"), off the main thread (await).
## -> {ok, staged, error (English)}
static func stage(dmg: String, bundle: String) -> Dictionary:
	var mount := _work_dir().path_join("mount")
	await detach_image(mount)                     # left mounted by an interrupted try (nothing happens when there is none)
	Store.ensure_dir(mount)
	var dev := await attach_image(dmg, mount)
	if dev.is_empty():
		return {"ok": false, "staged": "", "error": "The disk image of the update could not be opened."}
	var app := ""
	for d in DirAccess.get_directories_at(mount):
		if d.to_lower().ends_with(".app"):
			app = mount.path_join(d)
			break
	var staged := bundle.get_base_dir().path_join(".Table Imp.update.app")
	var err := ""
	if app.is_empty():
		err = "The disk image holds no app."
	elif str(await Store.run_async(bundle_id_of.bind(app), "Update bundle id")) != BUNDLE_ID:
		err = "The disk image holds another app."
	else:
		await _run("/bin/rm", ["-rf", staged])
		if int((await _run("/usr/bin/ditto", [app, staged]))["code"]) != 0:
			err = "The new version could not be copied."
	await detach_image(dev)
	if not err.is_empty():
		await _run("/bin/rm", ["-rf", staged])
		return {"ok": false, "staged": "", "error": err}
	return {"ok": true, "staged": staged, "error": ""}


## Disk images: newer macOS versions open them with `diskutil image` (hdiutil's attach and detach are deprecated there);
## older systems have no `diskutil image` and keep using hdiutil.
const DISKUTIL := "/usr/sbin/diskutil"
const HDIUTIL := "/usr/bin/hdiutil"
static var _image_verb := -1                  # 1 = diskutil image exists, 0 = not, -1 = not looked yet


static func has_diskutil_image() -> bool:
	if _image_verb < 0:
		_image_verb = 1 if OS.execute(DISKUTIL, ["image", "attach", "--help"], [], true) == 0 else 0
	return _image_verb == 1


## Open `image` read-only and invisible in the Finder at `mount` (await). -> the device ("/dev/diskN"), "" = it failed.
static func attach_image(image: String, mount: String) -> String:
	var out: Dictionary
	if bool(await Store.run_async(has_diskutil_image, "Disk image tool")):
		out = await _run(DISKUTIL, ["image", "attach", "--readOnly", "--nobrowse", "--mountPoint", mount, image])
	else:
		out = await _run(HDIUTIL, ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount, image])
	if int(out.get("code", 1)) != 0:
		return ""
	var m := RegEx.create_from_string("/dev/disk[0-9]+").search(str(out.get("output", "")))
	return m.get_string() if m != null else mount


## Close an opened image (device or mount point) (await); forced when it is busy. Nothing happens when it is not open.
static func detach_image(what: String) -> void:
	if not what.begins_with("/dev/") and not bool(await Store.run_async(_is_mounted.bind(what), "Mounted images")):
		return
	if int((await _run(DISKUTIL, ["eject", what]))["code"]) != 0:
		await _run(DISKUTIL, ["eject", "force", what])


static func _is_mounted(path: String) -> bool:
	var out: Array = []
	OS.execute("/sbin/mount", [], out, true)
	var p := path.trim_suffix("/")
	return str(out[0] if not out.is_empty() else "").contains(" on %s (" % p) or str(out[0] if not out.is_empty() else "").contains(" on /private%s (" % p)


static func bundle_id_of(app: String) -> String:
	var out: Array = []
	OS.execute("/usr/bin/plutil", ["-extract", "CFBundleIdentifier", "raw", app.path_join("Contents/Info.plist")], out)
	return str(out[0]).strip_edges() if not out.is_empty() else ""


## The swap after the app quit: wait for the process, move the old app aside, move the new one in (or back on failure),
## start it. Arguments: pid, old app, staged app, relaunch (1/0), log file.
const SWAP_SCRIPT := """#!/bin/zsh
trap '' HUP
pid=$1; old=$2; new=$3; relaunch=$4; log=$5
for i in {1..900}; do kill -0 $pid 2>/dev/null || break; sleep 0.2; done
if kill -0 $pid 2>/dev/null; then echo "the app did not quit" >> "$log"; rm -rf "$new"; exit 1; fi
backup="${old:h}/.Table Imp.old.app"
rm -rf "$backup"
if ! mv "$old" "$backup"; then echo "could not move the old app" >> "$log"; rm -rf "$new"; [[ $relaunch == 1 ]] && open "$old"; exit 1; fi
if mv "$new" "$old"; then
  rm -rf "$backup"
  xattr -dr com.apple.quarantine "$old" 2>/dev/null
  echo "ok" >> "$log"
else
  mv "$backup" "$old"
  echo "could not move the new app in" >> "$log"
fi
[[ $relaunch == 1 ]] && open "$old"
exit 0
"""


static func write_swap_script() -> String:
	var p := _work_dir().path_join("swap.zsh")
	Store.write_text(p, SWAP_SCRIPT)
	return p


## Save everything, start the swap and quit. The new version starts by itself.
static func finish(staged: String, version: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var play := tree.root.get_node_or_null("/root/Play")
	if play != null and play.has_method("save_now"):
		play.save_now()
	App.set_setting(SETTING_DONE, version)
	WindowState.save(tree.root)                  # the new version opens the window where it was
	Store.set_quitting()
	Store.join_tasks()
	var log := _work_dir().path_join("swap.log")
	OS.create_process("/bin/zsh", [write_swap_script(), str(OS.get_process_id()), bundle_path(), staged, "1", log])
	tree.quit()


## After the swap, once: {version, ok}. ok = false: the app is still the old version (the swap failed; swap.log says why).
## {} = no update was installed.
static func just_updated() -> Dictionary:
	var v := str(App.get_setting(SETTING_DONE, ""))
	if v.is_empty():
		return {}
	App.set_setting(SETTING_DONE, "")
	var ok := compare(v, App.VERSION) == 0
	if not ok:
		App.set_setting(SETTING_LAST, "")         # offer it again at this start
	return {"version": v, "ok": ok}


## A copy of a new version left next to the app by an interrupted install is removed (await).
static func clean_leftovers() -> void:
	var b := bundle_path()
	if b.is_empty():
		return
	var staged := b.get_base_dir().path_join(".Table Imp.update.app")
	if DirAccess.dir_exists_absolute(staged):
		await _run("/bin/rm", ["-rf", staged])


## OS.execute on a thread (await). -> {code, output}
static func _run(cmd: String, args: Array) -> Dictionary:
	var t := Thread.new()
	var box := {}
	t.start(func() -> void:
		var out: Array = []
		box["code"] = OS.execute(cmd, PackedStringArray(args), out, true)
		box["output"] = "".join(PackedStringArray(out)))
	var tree := Engine.get_main_loop() as SceneTree
	while t.is_alive():
		await tree.process_frame
	t.wait_to_finish()
	return box
