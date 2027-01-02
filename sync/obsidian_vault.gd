class_name ObsidianVault
extends RefCounted
## What Table Imp sets up inside an Obsidian vault: the CSS snippet for its pages, a template per page kind and the
## switches in the vault's settings (.obsidian) that turn both on. Every settings file is copied to
## .obsidian/table-imp-backup/<time>/ before it is changed.
##
## setup: {vault, path (the notes folder), snippet: bool, templates: bool, templates_dir: String (vault-relative, set by apply)}

const SNIPPET := "table-imp"
const BACKUP_DIR := "table-imp-backup"
const TEMPLATES := "Templates"
## the core plugins Obsidian has switched on in a new vault – written (plus "templates") when a vault has no list yet
const CORE_DEFAULT := ["file-explorer", "global-search", "switcher", "graph", "backlink", "canvas", "outgoing-link", "tag-pane", "properties",
	"page-preview", "daily-notes", "templates", "note-composer", "command-palette", "editor-status", "bookmarks", "outline", "word-count", "file-recovery"]

# ================================================================ finding vaults

## Vaults on this computer: [{name, path}] – those Obsidian knows (its own list) and those in its iCloud folder.
static func vaults(home: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if home.is_empty():
		home = Platform.home()
	if home.is_empty():
		return out
	var seen := {}
	var known := home.path_join("Library/Application Support/obsidian/obsidian.json")
	for other: String in ["AppData/Roaming/obsidian/obsidian.json", ".config/obsidian/obsidian.json"]:      # Windows, Linux
		if not FileAccess.file_exists(known) and FileAccess.file_exists(home.path_join(other)):
			known = home.path_join(other)
	var list: Variant = Store.read_json(known, {})
	if list is Dictionary and (list as Dictionary).get("vaults") is Dictionary:
		for v: Variant in ((list as Dictionary)["vaults"] as Dictionary).values():
			var p := str((v as Dictionary).get("path", "")).trim_suffix("/") if v is Dictionary else ""
			if Platform.is_drive(p):
				p = p.replace("\\", "/").trim_suffix("/")
			if not p.is_empty() and DirAccess.dir_exists_absolute(p) and not seen.has(p):
				seen[p] = true
				out.append({"name": p.get_file(), "path": p})
	var icloud := home.path_join("Library/Mobile Documents/iCloud~md~obsidian/Documents")
	if not DirAccess.dir_exists_absolute(icloud):
		icloud = home.path_join("iCloudDrive/iCloud~md~obsidian")         # Windows
	if DirAccess.dir_exists_absolute(icloud):
		for d in DirAccess.get_directories_at(icloud):
			var p := icloud.path_join(d)
			if not d.begins_with(".") and not seen.has(p):
				seen[p] = true
				out.append({"name": "%s (iCloud)" % d, "path": p})
	return out


## The vault a folder lies in ("" none): the nearest parent with a ".obsidian" folder.
static func vault_of(path: String) -> String:
	var d := path.trim_suffix("/")
	for _n in 24:
		if d.is_empty() or d == "/":
			return ""
		if DirAccess.dir_exists_absolute(d.path_join(".obsidian")):
			return d
		d = d.get_base_dir()
	return ""


static func is_running() -> bool:
	if OS.get_name() == "Windows":
		return Platform.task_runs("Obsidian.exe")
	if OS.get_name() != "macOS":
		return false
	var out: Array = []
	return OS.execute("pgrep", ["-x", "Obsidian"], out) == 0

# ================================================================ plan and apply

## Where the templates go: the folder the vault already uses for templates gets a "Table Imp" sub-folder; a vault
## without one gets ours. -> vault-relative path
static func templates_dir(setup: Dictionary) -> String:
	var vault := str(setup.get("vault", "")).trim_suffix("/")
	var have: Variant = Store.read_json(vault.path_join(".obsidian/templates.json"), {})
	var folder := str((have as Dictionary).get("folder", "")).strip_edges().trim_suffix("/") if have is Dictionary else ""
	var ours := _rel(vault, str(setup.get("path", "")).trim_suffix("/").path_join(ObsidianProvider.SYS_DIR).path_join(TEMPLATES))
	if folder.is_empty() or folder == ours or folder == str(setup.get("templates_dir", "")):
		return ours
	if folder.get_file() == "Table Imp":
		return folder
	return folder.path_join("Table Imp")


static func _rel(vault: String, abs: String) -> String:
	return abs.substr(vault.length() + 1) if abs.begins_with(vault + "/") else abs.get_file()


## What apply() would do, to show before it happens: [{file (vault-relative), text}]
static func plan(setup: Dictionary, was: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var vault := str(setup.get("vault", "")).trim_suffix("/")
	if vault.is_empty():
		return out
	if not DirAccess.dir_exists_absolute(vault.path_join(".obsidian")):
		out.append({"file": ".obsidian/", "text": I18n.t("New vault: the settings folder is created.")})
	if bool(setup.get("snippet", true)):
		out.append({"file": ".obsidian/snippets/%s.css" % SNIPPET, "text": I18n.t("The look of the Table Imp pages (new file).")})
		out.append({"file": ".obsidian/appearance.json", "text": I18n.t("The snippet “%s” is switched on.") % SNIPPET})
	elif bool(was.get("snippet", false)):
		out.append({"file": ".obsidian/snippets/%s.css" % SNIPPET, "text": I18n.t("The snippet is removed and switched off.")})
	if bool(setup.get("templates", true)):
		var dir := templates_dir(setup)
		out.append({"file": dir + "/", "text": I18n.t("One template per page kind (place, NPC, quest …).")})
		out.append({"file": ".obsidian/core-plugins.json", "text": I18n.t("Obsidian's own “Templates” plugin is switched on.")})
		var have: Variant = Store.read_json(vault.path_join(".obsidian/templates.json"), {})
		if not (have is Dictionary) or str((have as Dictionary).get("folder", "")).strip_edges().is_empty():
			out.append({"file": ".obsidian/templates.json", "text": I18n.t("The template folder is set to “%s”.") % dir})
	elif bool(was.get("templates", false)) and not str(was.get("templates_dir", "")).is_empty():
		out.append({"file": str(was["templates_dir"]) + "/", "text": I18n.t("The templates are removed.")})
	return out


## Sets the vault up as `setup` says (and takes away what `was` had and `setup` no longer wants).
## worlds: [{id, name, kinds: Wiki.kinds(id)}] for the templates. -> {ok, error, setup (with templates_dir), backup}
static func apply(setup: Dictionary, was: Dictionary, worlds: Array) -> Dictionary:
	var vault := str(setup.get("vault", "")).trim_suffix("/")
	if vault.is_empty() or not DirAccess.dir_exists_absolute(vault.get_base_dir()):
		return {"ok": false, "error": I18n.t("The vault folder is not reachable.")}
	var cfg := vault.path_join(".obsidian")
	Store.ensure_dir(cfg)
	if not DirAccess.dir_exists_absolute(cfg):
		return {"ok": false, "error": I18n.t("The vault's settings folder could not be created.")}
	var out := setup.duplicate(true)
	var backup := cfg.path_join(BACKUP_DIR).path_join(Time.get_datetime_string_from_system().replace(":", "-"))
	# ---- snippet
	var css := cfg.path_join("snippets").path_join(SNIPPET + ".css")
	if bool(setup.get("snippet", true)):
		Store.ensure_dir(css.get_base_dir())
		if not FolderProvider.atomic_write(css, snippet_css(labels())):
			return {"ok": false, "error": I18n.t("Writing failed: %s") % css}
		_edit_json(cfg.path_join("appearance.json"), backup, func(d: Variant) -> Variant:
			var a: Dictionary = d if d is Dictionary else {}
			var list: Array = a.get("enabledCssSnippets", []) if a.get("enabledCssSnippets") is Array else []
			if not list.has(SNIPPET):
				list.append(SNIPPET)
			a["enabledCssSnippets"] = list
			return a)
	elif bool(was.get("snippet", false)):
		if FileAccess.file_exists(css):
			DirAccess.remove_absolute(css)
		_edit_json(cfg.path_join("appearance.json"), backup, func(d: Variant) -> Variant:
			if d is Dictionary and (d as Dictionary).get("enabledCssSnippets") is Array:
				((d as Dictionary)["enabledCssSnippets"] as Array).erase(SNIPPET)
			return d)
	# ---- templates
	var old_dir := str(was.get("templates_dir", ""))
	if bool(setup.get("templates", true)):
		var dir := templates_dir(setup)
		out["templates_dir"] = dir
		if not old_dir.is_empty() and old_dir != dir:
			_remove_templates(vault.path_join(old_dir))
		Store.ensure_dir(vault.path_join(dir))
		write_templates(vault.path_join(dir), worlds)
		_edit_json(cfg.path_join("core-plugins.json"), backup, func(d: Variant) -> Variant:
			if d is Dictionary:
				(d as Dictionary)["templates"] = true
				return d
			var list: Array = d if d is Array else CORE_DEFAULT.duplicate()
			if not list.has("templates"):
				list.append("templates")
			return list)
		_edit_json(cfg.path_join("templates.json"), backup, func(d: Variant) -> Variant:
			var t: Dictionary = d if d is Dictionary else {}
			if str(t.get("folder", "")).strip_edges().is_empty() or str(t.get("folder", "")) == old_dir:
				t["folder"] = dir
			return t)
	else:
		out["templates_dir"] = ""
		if not old_dir.is_empty():
			_remove_templates(vault.path_join(old_dir))
			_edit_json(cfg.path_join("templates.json"), backup, func(d: Variant) -> Variant:
				if d is Dictionary and str((d as Dictionary).get("folder", "")) == old_dir:
					(d as Dictionary).erase("folder")
				return d)
	return {"ok": true, "error": "", "setup": out, "backup": backup if DirAccess.dir_exists_absolute(backup) else ""}


## Reads a JSON settings file, lets `change` edit it and writes it back when it differs (the old file is copied to
## `backup` first). A file that is not valid JSON is left alone.
static func _edit_json(path: String, backup: String, change: Callable) -> void:
	var exists := FileAccess.file_exists(path)
	var before := FileAccess.get_file_as_string(path) if exists else ""
	var data: Variant = null
	if exists and not before.strip_edges().is_empty():
		data = JSON.parse_string(before)
		if data == null:
			return
	var after: Variant = change.call(data)
	if after == null:
		return
	var text := JSON.stringify(_whole(after), "  ")
	if exists and JSON.stringify(JSON.parse_string(before)) == JSON.stringify(after):
		return
	if exists:
		Store.ensure_dir(backup)
		DirAccess.copy_absolute(path, backup.path_join(path.get_file()))
	FolderProvider.atomic_write(path, text)

## Godot reads every JSON number as a float: whole ones are written back as they were ("16", not "16.0").
static func _whole(v: Variant) -> Variant:
	if v is float and is_finite(v) and v == floorf(v) and absf(v) < 9.0e15:
		return int(v)
	if v is Array:
		return (v as Array).map(func(x: Variant) -> Variant: return _whole(x))
	if v is Dictionary:
		var d := {}
		for k: Variant in v:
			d[k] = _whole(v[k])
		return d
	return v

# ================================================================ templates

## One template per page kind; with several worlds each world has its folder. Only files that differ are written and
## Table Imp templates that are no longer wanted are removed (the user may keep own templates next to ours).
static func write_templates(dir: String, worlds: Array) -> int:
	var want := {}
	for w: Dictionary in worlds:
		var base := dir if worlds.size() == 1 else dir.path_join(SyncLayout.clean(str(w["name"])))
		for k: Array in w["kinds"]:
			var own := k.size() > 6
			var label := str(k[1]) if own else I18n.t(str(k[1]))
			want[base.path_join(SyncLayout.clean(label) + ".md")] = template_md(str(w["id"]), k)
	_remove_templates(dir, want)
	for p: String in want:
		if not FileAccess.file_exists(p) or FileAccess.get_file_as_string(p) != str(want[p]):
			Store.ensure_dir(p.get_base_dir())
			FolderProvider.atomic_write(p, str(want[p]))
	return want.size()


## Removes the Table Imp templates below `dir` (those in `keep` stay). Only files that are clearly ours.
static func _remove_templates(dir: String, keep: Dictionary = {}) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for p in Store.walk(dir, PackedStringArray(["md"])):
		if keep.has(p):
			continue
		var text := FileAccess.get_file_as_string(p)
		if text.contains("dmc_kind:") and text.contains("{{title}}") and not text.contains("dmc_id:"):
			DirAccess.remove_absolute(p)
	if keep.is_empty():
		FolderProvider.remove_empty_tree(dir)


## The system folder was called "_Table Imp" at first: rename it, and what points into it (the stored template
## folder, Obsidian's template setting). -> the changed config, {} when nothing had to change
static func migrate(setup: Dictionary) -> Dictionary:
	var root := str(setup.get("path", "")).trim_suffix("/")
	var vault := str(setup.get("vault", "")).trim_suffix("/")
	var old_name := ObsidianProvider.OLD_SYS_DIR
	var tdir := str(setup.get("templates_dir", ""))
	var stale_dir := tdir.contains(old_name + "/")
	if root.is_empty() or (not DirAccess.dir_exists_absolute(root.path_join(old_name)) and not stale_dir):
		return {}
	var a := root.path_join(old_name)
	var b := root.path_join(ObsidianProvider.SYS_DIR)
	if DirAccess.dir_exists_absolute(a) and not DirAccess.dir_exists_absolute(b):
		if Store.move(a, b) != OK:
			return {}
	var out := setup.duplicate(true)
	if stale_dir:
		var new_dir := tdir.replace(old_name + "/", ObsidianProvider.SYS_DIR + "/")
		if new_dir.get_file() != TEMPLATES and new_dir.get_base_dir().get_file() == ObsidianProvider.SYS_DIR:
			# the template folder had a translated name: it gets the English one
			var from := vault.path_join(new_dir)
			var to := from.get_base_dir().path_join(TEMPLATES)
			if DirAccess.dir_exists_absolute(from) and not DirAccess.dir_exists_absolute(to):
				Store.move(from, to)
			new_dir = new_dir.get_base_dir().path_join(TEMPLATES)
		out["templates_dir"] = new_dir
		if not vault.is_empty():
			var backup := vault.path_join(".obsidian").path_join(BACKUP_DIR).path_join(Time.get_datetime_string_from_system().replace(":", "-"))
			_edit_json(vault.path_join(".obsidian/templates.json"), backup, func(d: Variant) -> Variant:
				if d is Dictionary and str((d as Dictionary).get("folder", "")) == tdir:
					(d as Dictionary)["folder"] = new_dir
				return d)
	return out


## With every sync: the templates follow the app (a new kind, a renamed world, a newer look), and so does the snippet.
## Returns the job that writes the snippet, for a worker thread (an empty Callable: nothing to do): it makes the small copies
## of the pictures, which takes long the first time. pages: the snapshot of the pages (ObsidianPages.snapshot).
static func refresh(setup: Dictionary, worlds: Array, pages: Dictionary = {}) -> Callable:
	var vault := str(setup.get("vault", "")).trim_suffix("/")
	if vault.is_empty() or not DirAccess.dir_exists_absolute(vault.path_join(".obsidian")):
		return Callable()
	var job := Callable()
	if bool(setup.get("snippet", false)):
		job = _write_snippet.bind(vault.path_join(".obsidian/snippets").path_join(SNIPPET + ".css"), labels(), pages, _thumb_dir())
	if bool(setup.get("templates", false)) and not str(setup.get("templates_dir", "")).is_empty():
		write_templates(vault.path_join(str(setup["templates_dir"])), worlds)
	return job


## Worker. Quitting leaves the old snippet: the pictures would be missing in a half made one.
static func _write_snippet(css: String, names: Dictionary, pages: Dictionary, thumbs: String) -> void:
	var want := snippet_css(names) + pictures_css(pages, thumbs)
	if Store.quitting() or FileAccess.get_file_as_string(css) == want:
		return
	Store.ensure_dir(css.get_base_dir())
	FolderProvider.atomic_write(css, want)


static func _thumb_dir() -> String:
	return App.cache_dir("sync").path_join("obsidian-thumbs")


## The worlds a target shows, for its templates: [{id, name, kinds}]
static func worlds_for(campaign_id: String) -> Array:
	var out: Array = []
	if not campaign_id.is_empty():
		var w := Wiki.world_of(campaign_id)
		if not w.is_empty():
			out.append({"id": str(w["id"]), "name": str(w["name"]), "kinds": Wiki.kinds(str(w["id"]))})
		return out
	for w: Dictionary in Wiki.worlds():
		out.append({"id": str(w["id"]), "name": str(w["name"]), "kinds": Wiki.kinds(str(w["id"]))})
	return out


## The template of a kind: the frontmatter that makes the new note a wiki page of that kind (with every field of the
## kind, empty), and the headings a new page starts with in Table Imp. No dmc_id – the sync gives the note its own.
static func template_md(wid: String, k: Array) -> String:
	var kind_key := str(k[0])
	var head := PackedStringArray(["---", "title: \"{{title}}\"", "dmc_type: %s" % str(k[3]), "dmc_world: %s" % wid, "dmc_kind: %s" % kind_key])
	for f: Array in k[5]:
		var def := ""
		if str(f[2]) == "choice" and not (f[3] as Array).is_empty() and kind_key == "quest":
			def = str(f[3][0][0])
		head.append(("%s: %s" % [str(f[0]), def]).strip_edges(false, true))
	if kind_key == "npc":
		head.append("statblock:")
		head.append("portrait:")
	head.append("cssclasses: [%s, ti-%s]" % [ObsidianMd.CLASS_MARK, ObsidianPages._css_name(kind_key)])
	head.append("---")
	var body := ""
	if kind_key == "npc":
		for s: Array in WikiNpc.SECTIONS:
			body += "## %s\n\n" % I18n.t(str(s[1]))
	else:
		body = Wiki.template(wid, kind_key)
		if WikiTpl.exists(wid, kind_key) and str(WikiTpl.get_tpl(wid, kind_key).get("start", "")).is_empty():
			body = template_sections(WikiTpl.get_tpl(wid, kind_key))
	return "\n".join(head) + "\n" + body.strip_edges() + "\n"


## Wiki merge: the text sections of a template in the order of its tabs, as the headings a page reads back
## (WikiSections): long texts as "## Label", checklists with a first task, wares lists with their table head, the
## GM-only part as a callout. Computed and embedded sections are left out (Table Imp shows them).
static func template_sections(t: Dictionary) -> String:
	var out := PackedStringArray()
	for tab: Array in WikiTpl.visible_tabs(t):
		for skey: String in WikiTpl.sections_in(t, str(tab[0])):
			if skey == "secret":
				out.append("> %s %s\n> " % [Wiki.GM_MARK, I18n.t(WikiTpl.section_label(t, "secret"))])
			elif skey.begins_with("f:"):
				var f := WikiTpl.find_field(t, skey.substr(2))
				var label := WikiSections.heading_for(skey, t)
				match str(f.get("type", "")):
					"longtext":
						out.append("## %s\n" % label)
					"checklist":
						out.append("## %s\n\n- [ ] " % label)
					"wares":
						out.append("## %s\n\n%s" % [label, WikiSections.wares_md([])])
	return "\n\n".join(out)

# ================================================================ the snippet

## The names the properties show while editing: {common: {key: label}, kinds: {css name: {title, fields: {key: label}}}}
## – the fields of every kind (own kinds of every world too), the relations, and the keys every page has.
static func labels() -> Dictionary:
	var common := {"tags": I18n.t("Tags"), "image": I18n.t("Picture"), "portrait": I18n.t("Portrait"), "statblock": I18n.t("Stat block##obsidian")}
	for r: Array in Wiki.RELATIONS:
		common[str(r[0])] = I18n.t(str(r[1]))
	var kinds := {}
	var all: Array = Wiki.KINDS.duplicate()
	for w: Dictionary in Wiki.worlds():
		for k: Array in Wiki.kinds(str(w["id"])):
			if k.size() > 6:
				all.append(k)
	for k: Array in all:
		var own := k.size() > 6
		var fields := {}
		for f: Array in k[5]:
			fields[str(f[0])] = str(f[1]) if own else I18n.t(str(f[1]))
		kinds[ObsidianPages._css_name(str(k[0]))] = {"title": str(k[1]) if own else I18n.t(str(k[1])), "fields": fields}
	return {"common": common, "kinds": kinds}


## The pictures in the heads of the pages: per page a rule with a small copy of its picture (and an NPC's round token)
## inside the CSS itself, so it works in every Obsidian, also on the phone, without a plugin. thumbs: _thumb_dir(), needed on
## a worker thread.
static func pictures_css(pages: Dictionary, thumbs: String = "") -> String:
	if thumbs.is_empty():
		thumbs = _thumb_dir()
	var out := PackedStringArray()
	var ids: Array = pages.keys()
	ids.sort()
	for id: String in ids:
		if Store.quitting():
			break
		var head: Variant = (pages[id] as Dictionary).get("head")
		if not (head is Dictionary):
			continue
		var cls := str(head["class"])
		var pic := thumb(str(head.get("picture", "")), {}, 300, false, thumbs)
		if not pic.is_empty():
			out.append(".ti-page.%s .metadata-container::before { background-image: url(\"data:image/jpeg;base64,%s\"); }" % [cls, pic])
		var tok := thumb(str(head.get("token", "")), head.get("crop", {}), 144, true, thumbs)
		if not tok.is_empty():
			out.append(".ti-page.%s .metadata-container::after { background-image: url(\"data:image/jpeg;base64,%s\"); }" % [cls, tok])
	if out.is_empty():
		return ""
	return "\n/* pictures in the heads of the pages (small copies, made at every sync) */\n" + "\n".join(out) + "\n"


## A small JPEG of a picture as base64 ("" when it cannot be read), kept in the cache until the picture changes.
## square: the token crop (TokenArt) as a square of `px`; else the picture `px` high at most.
static func thumb(path: String, crop: Dictionary, px: int, square: bool, thumbs: String) -> String:
	if path.is_empty() or not FileAccess.file_exists(path):
		return ""
	var key := ("%s|%d|%d|%s|%s" % [path, FileAccess.get_modified_time(path), px, square, JSON.stringify(crop)]).md5_text()
	var file := thumbs.path_join(key + ".b64")
	if FileAccess.file_exists(file):
		return FileAccess.get_file_as_string(file)
	var img := Image.new()
	if img.load(path) != OK or img.is_empty():
		return ""
	if img.is_compressed():
		img.decompress()
	if square:
		var uv := TokenArt.crop_uv_rect(Vector2(img.get_size()), TokenArt.normalize_crop(crop))
		var r := Rect2i(Vector2i(uv.position * Vector2(img.get_size())), Vector2i(uv.size * Vector2(img.get_size()))).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
		if r.size.x > 0 and r.size.y > 0:
			img = img.get_region(r)
		img.resize(px, px, Image.INTERPOLATE_LANCZOS)
	elif img.get_height() > px:
		img.resize(maxi(1, roundi(img.get_width() * float(px) / img.get_height())), px, Image.INTERPOLATE_LANCZOS)
	if img.detect_alpha() != Image.ALPHA_NONE:
		# JPEG has no transparency: put the picture on the card's dark grey
		var bg := Image.create(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8)
		bg.fill(Color("#2a2a2a"))
		img.convert(Image.FORMAT_RGBA8)
		bg.blend_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i.ZERO)
		img = bg
	img.convert(Image.FORMAT_RGB8)
	var b64 := Marshalls.raw_to_base64(img.save_jpg_to_buffer(0.8))
	Store.ensure_dir(file.get_base_dir())
	var fa := FileAccess.open(file, FileAccess.WRITE)
	if fa != null:
		fa.store_string(b64)
		fa.close()
	return b64


## CSS that shows a name instead of the key of a property (the key itself stays in the file).
static func _label_css(names: Dictionary) -> String:
	var out := PackedStringArray()
	var rule := func(scope: String, key: String, label: String) -> void:
		var sel := "%s .metadata-property[data-property-key=\"%s\"] .metadata-property-key" % [scope, _css_str(key)]
		out.append("%s-input { display: none; }" % sel)
		out.append("%s::after { content: \"%s\"; }" % [sel, _css_str(label)])
	for key: String in (names.get("common", {}) as Dictionary):
		rule.call(".ti-page", key, str(names["common"][key]))
	for kind: String in (names.get("kinds", {}) as Dictionary):
		var k: Dictionary = names["kinds"][kind]
		out.append(".ti-page.ti-%s .metadata-properties::before { content: \"%s\"; }" % [kind, _css_str(str(k["title"]))])
		for key: String in (k["fields"] as Dictionary):
			rule.call(".ti-page.ti-%s" % kind, key, str(k["fields"][key]))
	if out.is_empty():
		return ""
	return "/* names of the properties (made from the kinds of your worlds) */\n" + "\n".join(out) + "\n\n"


static func _css_str(s: String) -> String:
	return s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", " ")


## One plain look for every Table Imp page: Obsidian's own colours and fonts (light and dark, the accent colour),
## plus the info box on the right, the gold box for the GM and the stat block.
static func snippet_css(names: Dictionary = {}) -> String:
	return _label_css(names) + """/* Table Imp – the look of its pages in Obsidian. Written by Table Imp; changes here are overwritten. */

.ti-page {
  --ti-gm: #d4a44c;
  --ti-line: var(--background-modifier-border);
  --ti-card: var(--background-secondary);
}

/* the generated parts are marked with comments: no gaps where they stand */
.ti-page .markdown-preview-section > div:empty { display: none; }

/* ---- the properties on top. Reading: hidden, the info box shows them. Editing: a card of the fields to change,
        with the names of the wiki (see the end of this file), the technical ones hidden */
.ti-page .metadata-property[data-property-key^="dmc_"],
.ti-page .metadata-property[data-property-key="title"],
.ti-page .metadata-property[data-property-key="cssclasses"] { display: none; }
.markdown-preview-view.ti-page .metadata-container { display: none; }
.ti-page .metadata-container {
  position: relative;
  margin: 0 0 1em 0;
  padding: 12px 14px;
  background: var(--ti-card);
  border: 1px solid var(--ti-line);
  border-radius: 8px;
  font-size: var(--font-ui-small);
}
/* the picture on the left (and an NPC's round token below it); the pictures themselves: end of this file */
.ti-page.ti-has-pic .metadata-container { padding-left: 146px; min-height: 176px; }
.ti-page.ti-has-pic.ti-has-token .metadata-container { min-height: 262px; }
.ti-page.ti-has-pic .metadata-container::before {
  content: "";
  position: absolute;
  left: 14px;
  top: 12px;
  width: 116px;
  height: 150px;
  border-radius: 6px;
  background-color: var(--background-primary);
  background-position: center top;
  background-size: cover;
  background-repeat: no-repeat;
}
.ti-page.ti-has-pic.ti-has-token .metadata-container::after {
  content: "";
  position: absolute;
  left: 40px;
  top: 176px;
  width: 64px;
  height: 64px;
  border: 2px solid var(--ti-gm);
  border-radius: 50%;
  background-color: var(--background-primary);
  background-position: center;
  background-size: cover;
  background-repeat: no-repeat;
}
.ti-page .metadata-container .metadata-properties-heading { display: none; }
/* the fields: name above value, side by side like the form in Table Imp */
.ti-page .metadata-container .metadata-properties {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
  gap: 8px 12px;
}
.ti-page .metadata-container .metadata-properties::before {
  grid-column: 1 / -1;
  color: var(--text-muted);
  font-weight: 600;
  letter-spacing: 0.06em;
  text-transform: uppercase;
}
.ti-page .metadata-container .metadata-property {
  flex-direction: column;
  align-items: stretch;
  gap: 2px;
  min-height: 0;
  border: 0;
}
.ti-page .metadata-container .metadata-property[data-property-key="tags"] { grid-column: 1 / -1; }
.ti-page .metadata-container .metadata-property-icon { display: none; }
.ti-page .metadata-container .metadata-property-key {
  flex: 0 0 auto;
  width: auto;
  min-width: 0;
  min-height: 0;
  color: var(--text-muted);
  font-size: 0.9em;
}
.ti-page .metadata-container .metadata-property-value {
  min-height: 28px;
  background: var(--background-primary);
  border: 1px solid var(--ti-line);
  border-radius: 6px;
}
.ti-page .metadata-container .metadata-add-button { margin-top: 6px; opacity: 0.5; }

/* ---- while editing: the marks of the generated parts are quiet, the info box is not floating and leaves the
        fields to the properties above */
.markdown-source-view.ti-page .cm-comment { font-size: 0.75em; opacity: 0.35; }
.markdown-source-view.ti-page .callout[data-callout="ti-infobox"] {
  float: none;
  width: auto;
  max-width: none;
  margin: 0;
}
.markdown-source-view.ti-page .callout[data-callout="ti-infobox"] table { display: none; }
.markdown-source-view.ti-page .callout[data-callout="ti-infobox"] img { width: auto; max-width: 240px; max-height: 240px; }
/* the picture is in the head already; an info box with nothing else to show is left out */
.markdown-source-view.ti-page.ti-has-pic .callout[data-callout="ti-infobox"] .internal-embed,
.markdown-source-view.ti-page.ti-has-pic .callout[data-callout="ti-infobox"] img { display: none; }
.markdown-source-view.ti-page.ti-has-pic .callout[data-callout="ti-infobox"]:not(:has(strong)) { display: none; }

/* ---- info box: a card on the right, like in the wiki */
.ti-page .callout[data-callout="ti-infobox"] {
  float: right;
  clear: right;
  width: 270px;
  max-width: 45%;
  margin: 0 0 1em 1.5em;
  padding: 12px;
  background: var(--ti-card);
  border: 1px solid var(--ti-line);
  border-radius: 8px;
  mix-blend-mode: normal;
}
.ti-page .callout[data-callout="ti-infobox"] .callout-icon { display: none; }
.ti-page .callout[data-callout="ti-infobox"] .callout-title {
  padding: 0 0 6px 0;
  color: var(--text-muted);
  font-size: var(--font-ui-small);
  font-weight: 600;
  letter-spacing: 0.06em;
  text-transform: uppercase;
}
.ti-page .callout[data-callout="ti-infobox"] .callout-content { padding: 0; }
.ti-page .callout[data-callout="ti-infobox"] img {
  display: block;
  width: 100%;
  border-radius: 6px;
  margin: 0 0 8px 0;
}
.ti-page .callout[data-callout="ti-infobox"] table {
  width: 100%;
  margin: 0;
  border: 0;
  font-size: var(--font-ui-small);
}
.ti-page .callout[data-callout="ti-infobox"] thead { display: none; }
.ti-page .callout[data-callout="ti-infobox"] td {
  border: 0;
  padding: 3px 0;
  vertical-align: top;
  background: none;
}
.ti-page .callout[data-callout="ti-infobox"] td:first-child {
  width: 42%;
  padding-right: 10px;
  color: var(--text-muted);
}
.ti-page .callout[data-callout="ti-infobox"] tr { background: none !important; }
.ti-page .callout[data-callout="ti-infobox"] p { margin: 8px 0 0 0; font-size: var(--font-ui-small); }
.ti-page .callout[data-callout="ti-infobox"] p > strong:first-child {
  display: block;
  color: var(--text-muted);
  font-weight: 400;
}

/* ---- only for the GM */
.ti-page .callout[data-callout="gm"] {
  background: color-mix(in srgb, var(--ti-gm) 10%, var(--ti-card));
  border: 0;
  border-left: 3px solid var(--ti-gm);
  border-radius: 6px;
  mix-blend-mode: normal;
}
.ti-page .callout[data-callout="gm"] .callout-title { color: var(--ti-gm); }
.ti-page .callout[data-callout="gm"] .callout-icon svg { display: none; }
.ti-page .callout[data-callout="gm"] .callout-icon::before { content: "🔒"; font-size: 0.85em; }

/* ---- stat block */
.ti-page .callout[data-callout="ti-statblock"] {
  clear: both;
  padding: 14px 16px;
  background: var(--ti-card);
  border: 1px solid var(--ti-line);
  border-top: 3px solid var(--interactive-accent);
  border-radius: 8px;
  mix-blend-mode: normal;
}
.ti-page .callout[data-callout="ti-statblock"] .callout-icon { display: none; }
.ti-page .callout[data-callout="ti-statblock"] .callout-title {
  padding: 0;
  color: var(--text-normal);
  font-size: 1.35em;
  font-weight: 700;
}
.ti-page .callout[data-callout="ti-statblock"] .callout-content { padding: 0; }
.ti-page .callout[data-callout="ti-statblock"] table {
  width: 100%;
  margin: 8px 0;
  text-align: center;
}
.ti-page .callout[data-callout="ti-statblock"] th,
.ti-page .callout[data-callout="ti-statblock"] td {
  border: 0;
  border-top: 1px solid var(--ti-line);
  border-bottom: 1px solid var(--ti-line);
  padding: 4px 6px;
  text-align: center;
  background: none;
}
.ti-page .callout[data-callout="ti-statblock"] th { color: var(--text-muted); font-size: var(--font-ui-small); }
.ti-page .callout[data-callout="ti-statblock"] h5 {
  margin: 14px 0 6px 0;
  padding-bottom: 3px;
  border-bottom: 1px solid var(--interactive-accent);
  color: var(--interactive-accent);
  font-size: var(--font-ui-small);
  letter-spacing: 0.06em;
  text-transform: uppercase;
}
.ti-page .callout[data-callout="ti-statblock"] p { margin: 0 0 6px 0; }

/* ---- small screens: the info box above the text */
@media (max-width: 600px) {
  .ti-page .callout[data-callout="ti-infobox"] {
    float: none;
    width: auto;
    max-width: none;
    margin: 0 0 1em 0;
  }
}
"""
