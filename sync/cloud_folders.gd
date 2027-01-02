class_name CloudFolders
extends RefCounted
## Auto-detection of synced cloud folders on this computer (macOS, Windows, Linux), offered as presets for a folder sync target, each with a
## one-line hint how to edit the notes ON THE GO with the matching mobile app.
##
##   detect(home = "") -> Array[Dictionary] {kind, label, root, path, hint}
##     kind  : "obsidian" | "icloud" | "dropbox" | "gdrive" | "onedrive" | "box" | "syncthing" | "nextcloud"
##     label : display name (brand name + account / vault; not translated)
##     root  : the detected cloud folder
##     path  : suggested notes folder inside it (a "Table Imp" sub-folder, created on first save / test)
##     hint  : ENGLISH source text — translate where it is shown (I18n.t(HINTS[kind]))
## Pure file-system checks (a few directory listings), cheap enough for building the target dialog.

const SUBFOLDER := "Table Imp"
const MY_DRIVE := ["My Drive", "Meine Ablage", "Mi unidad", "Mon Drive", "Il mio Drive"]
const ICONS := {"obsidian": "book-open", "icloud": "cloud", "dropbox": "box", "gdrive": "hard-drive", "onedrive": "cloud",
	"box": "package", "syncthing": "refresh-cw", "nextcloud": "cloud"}
## English source texts (translated at display).
const HINTS := {
	"obsidian": "On iPhone / iPad: open this vault in the Obsidian app – the notes are in its “Table Imp” folder.",
	"icloud": "On iPhone / iPad: Files app → iCloud Drive; edit with Obsidian, 1Writer or any Markdown app.",
	"dropbox": "On the go: Dropbox app, or a Markdown editor with Dropbox access (1Writer, Markor on Android).",
	"gdrive": "On the go: Google Drive app or a Markdown editor via Files. In Drive for desktop, make the folder “Available offline”.",
	"onedrive": "On the go: OneDrive app or a Markdown editor via Files. Set the folder to “Always keep on this device”.",
	"box": "On the go: Box app. In Box Drive, make the folder available offline so that all files can be read.",
	"syncthing": "Shared with your phone through Syncthing: on Android edit with Markor or Obsidian, on iOS use Möbius Sync.",
	"nextcloud": "On the go: Nextcloud app or Nextcloud Notes. Without the desktop client, use the WebDAV target instead.",
}


static func hint(kind: String) -> String:
	return I18n.t(str(HINTS[kind])) if HINTS.has(kind) else ""


static func icon(kind: String) -> String:
	return str(ICONS.get(kind, "folder"))


static func detect(home: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var real := home.is_empty()
	if real:
		home = Platform.home()
	if home.is_empty():
		return out
	if OS.get_name() == "Windows":
		_windows(out, home, [Platform.env_dir("OneDriveConsumer"), Platform.env_dir("OneDriveCommercial"), Platform.env_dir("OneDrive")],
			Platform.env_dir("APPDATA"), Platform.env_dir("LOCALAPPDATA"), _drives() if real else PackedStringArray())
	var mobile := home.path_join("Library/Mobile Documents")
	# Obsidian vaults in iCloud
	var obsidian := mobile.path_join("iCloud~md~obsidian/Documents")
	for vault in _dirs(obsidian):
		_add(out, "obsidian", "Obsidian: %s" % vault, obsidian.path_join(vault))
	# iCloud Drive
	var icloud := mobile.path_join("com~apple~CloudDocs")
	if DirAccess.dir_exists_absolute(icloud):
		_add(out, "icloud", "iCloud Drive", icloud)
	# File Provider mounts (macOS 12.3+)
	var cloud := home.path_join("Library/CloudStorage")
	var has_dropbox := false
	for d in _dirs(cloud):
		var base := cloud.path_join(d)
		if d.begins_with("Dropbox"):
			has_dropbox = true
			_add(out, "dropbox", _account_label("Dropbox", d, "Dropbox"), base)
		elif d.begins_with("GoogleDrive"):
			for sub in MY_DRIVE:
				if DirAccess.dir_exists_absolute(base.path_join(sub)):
					base = base.path_join(sub)
					break
			_add(out, "gdrive", _account_label("Google Drive", d, "GoogleDrive"), base)
		elif d.begins_with("OneDrive"):
			_add(out, "onedrive", _account_label("OneDrive", d, "OneDrive"), base)
		elif d.begins_with("Box"):
			_add(out, "box", "Box", base)
	if not has_dropbox and DirAccess.dir_exists_absolute(home.path_join("Dropbox")):
		_add(out, "dropbox", "Dropbox", home.path_join("Dropbox"))
	# Nextcloud / ownCloud desktop clients (default folders)
	for nc in ["Nextcloud", "ownCloud"]:
		if DirAccess.dir_exists_absolute(home.path_join(nc)):
			_add(out, "nextcloud", nc, home.path_join(nc))
	# Syncthing: the shared folders from its configuration
	for f in syncthing_folders(home):
		_add(out, "syncthing", "Syncthing: %s" % str(f["label"]), str(f["path"]))
	return out


## The places Windows programs use. one_drive: the folders OneDrive names itself; drives: "G:/", Google Drive has a letter of its own.
static func _windows(out: Array[Dictionary], home: String, one_drive: Array, roaming: String, local: String, drives: PackedStringArray) -> void:
	for base: String in ["iCloudDrive/iCloud~md~obsidian", "iCloudDrive/iCloud~md~obsidian/Documents"]:
		for vault in _dirs(home.path_join(base)):
			if vault != "Documents":
				_add(out, "obsidian", "Obsidian: %s" % vault, home.path_join(base).path_join(vault))
	if DirAccess.dir_exists_absolute(home.path_join("iCloudDrive")):
		_add(out, "icloud", "iCloud Drive", home.path_join("iCloudDrive"))
	for f: String in one_drive:
		if not f.is_empty() and DirAccess.dir_exists_absolute(f):
			_add(out, "onedrive", _account_label("OneDrive", f.get_file().replace(" - ", "-"), "OneDrive"), f)
	for d in _dirs(home):
		if d.begins_with("OneDrive"):
			_add(out, "onedrive", _account_label("OneDrive", d.replace(" - ", "-"), "OneDrive"), home.path_join(d))
	# Dropbox writes down where its folders are, one for a private and one for a business account
	for base: String in [local, roaming]:
		var info: Variant = Store.read_json(base.path_join("Dropbox/info.json"), {}) if not base.is_empty() else {}
		for account: Variant in (info as Dictionary if info is Dictionary else {}):
			var p := str((info[account] as Dictionary).get("path", "")).replace("\\", "/").trim_suffix("/") if info[account] is Dictionary else ""
			if not p.is_empty() and DirAccess.dir_exists_absolute(p):
				_add(out, "dropbox", _account_label("Dropbox", p.get_file().replace(" (", "-").trim_suffix(")"), "Dropbox"), p)
	for drive in drives:
		for sub: String in MY_DRIVE:
			if DirAccess.dir_exists_absolute(drive.path_join(sub)):
				_add(out, "gdrive", "Google Drive", drive.path_join(sub))
				break
	if DirAccess.dir_exists_absolute(home.path_join("Google Drive")):
		_add(out, "gdrive", "Google Drive", home.path_join("Google Drive"))
	if DirAccess.dir_exists_absolute(home.path_join("Box")):
		_add(out, "box", "Box", home.path_join("Box"))


## "C:/", "G:/" … (the ready ones).
static func _drives() -> PackedStringArray:
	var out := PackedStringArray()
	for i in DirAccess.get_drive_count():
		var d := DirAccess.get_drive_name(i)
		if d.length() == 2 and d[1] == ":" and d.to_upper() != "A:" and d.to_upper() != "B:":
			out.append(d + "/")
	return out


static func _add(out: Array[Dictionary], kind: String, label: String, root: String) -> void:
	for e in out:
		if str(e["root"]) == root:
			return
	out.append({"kind": kind, "label": label, "root": root, "path": root.path_join(SUBFOLDER), "hint": str(HINTS.get(kind, ""))})


## "OneDrive-Persönlich" -> "OneDrive (Persönlich)", "GoogleDrive-me@x.de" -> "Google Drive (me@x.de)"
static func _account_label(brand: String, dir_name: String, prefix: String) -> String:
	var rest := dir_name.trim_prefix(prefix).trim_prefix("-").strip_edges()
	return brand if rest.is_empty() else "%s (%s)" % [brand, rest]


static func _dirs(path: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not DirAccess.dir_exists_absolute(path):
		return out
	for d in DirAccess.get_directories_at(path):
		if not d.begins_with("."):
			out.append(d)
	return out


## Folders of the local Syncthing configuration: [{label, path}] (only those that exist).
static func syncthing_folders(home: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for cfg in [home.path_join("Library/Application Support/Syncthing/config.xml"), home.path_join(".local/state/syncthing/config.xml"), home.path_join(".config/syncthing/config.xml"), home.path_join("AppData/Local/Syncthing/config.xml")]:
		if not FileAccess.file_exists(cfg):
			continue
		for f in parse_syncthing_config(FileAccess.get_file_as_bytes(cfg), home):
			if DirAccess.dir_exists_absolute(str(f["path"])):
				out.append(f)
		break
	return out


## <folder id=".." label=".." path="~/Sync"> entries of a Syncthing config.xml -> [{label, path}]
static func parse_syncthing_config(xml: PackedByteArray, home: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var xp := XMLParser.new()
	if xml.is_empty() or xp.open_buffer(xml) != OK:
		return out
	while xp.read() == OK:
		if xp.get_node_type() != XMLParser.NODE_ELEMENT or xp.get_node_name() != "folder":
			continue
		var path := xp.get_named_attribute_value_safe("path")
		if path.is_empty():
			continue
		if path.begins_with("~"):
			path = home + path.substr(1)
		if OS.get_name() == "Windows":
			path = path.replace("\\", "/")
		var label := xp.get_named_attribute_value_safe("label")
		if label.is_empty():
			label = path.trim_suffix("/").get_file()
		out.append({"label": label, "path": path.trim_suffix("/")})
	return out
