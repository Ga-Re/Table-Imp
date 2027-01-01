class_name ArtPacks
extends RefCounted
## Picture styles: packages (.timp, area "art") with pictures in one drawing style for the places where the app would show none.
## What the user assigned always comes first; then the picture of the chosen style; where that has none, its placeholder.
##
## A style is a folder <settings>/art/<id>/ (checks and tests: <workspace>/art), the built-in "basic" lies in assets/art/basic:
##   style.json                       {"dmc_art": 1, "name": {en, de}, "description": {en, de}, "author", "version", "themes": {stem: {en, de}},
##                                    "breaks": {stem: {en, de, group, air, sound}}, "references": {stem: {en, de}}}
##   STYLE.md                         how pictures in this style are described to a picture AI (STYLE.de.md in German)
##   preview.webp
##   references/<name>.webp           finished pictures that show the style: for picture AIs, and what the marketplace shows
##   placeholder/<kind>.webp          KINDS
##   themes/<name>.webp               wide title pictures
##   breaks/<name>.webp               wide pictures for the pause screen; group, air and sound: PausePics
##   compendium/<type>/<English name>.webp   a monster's token: "<name> token.webp"
##   wiki/<entry type>.webp           npc, location, faction …
##   tokens/<creature type>.webp      token of enemies without a picture (in "basic" a symbol for lists: symbol_of()); tokens/paper.webp: the paper of handouts
##   app/<place>.webp                 world, start, empty
##
## A picture is named by an id like one of the Library: "art:<style>/<area>/<file>". Library.get_item() knows them (item()), so
## everything that shows a Library picture shows them, too. They are not in the Library's lists. An id whose style is gone or has
## lost the picture gives the same picture of the style in use, if there is one.
##
## Which style: setting "art_style" {"*": id, "<area>": id}, a world can differ (world.settings.art_style, same shape). An empty
## value = not chosen there. world arguments: "" = the world that is open (Conditions.active_world), "-" = none, else a world id.

const PREFIX := "art:"
const BASIC := "basic"
const SYMBOLS := PREFIX + BASIC + "/tokens/"
const SETTING := "art_style"
const ALL := "*"
## [key, English label, icon, English hint]
const AREAS := [["themes", "Theme pictures", "mountain", "The wide title pictures of campaigns"],
	["compendium", "Compendium", "book-open", "Creatures, classes, species, spells, items and conditions"],
	["wiki", "Wiki##art", "notebook-pen", "Entries without a picture of their own"],
	["tokens", "Tokens & handouts", "circle-user", "Tokens of enemies without a picture, the paper of handouts"],
	["breaks", "Pause pictures", "hourglass", "What the players see while you pause"],
	["app", "App pictures", "layout-dashboard", "The start screen and empty pages"]]
const KINDS := ["creature", "person", "spell", "item", "place", "lore", "emblem", "condition"]
## A token picture may be square: everything of it that fits into the round of a token.
const WHOLE := {"x": 0.5, "y": 0.5, "zoom": 1.0}
## Compendium type / wiki entry type -> kind of the placeholder
const KIND_OF := {"monster": "creature", "encounter": "creature", "enemy": "creature",
	"class": "person", "subclass": "person", "species": "person", "background": "person", "npc": "person", "pc": "person", "party": "person", "culture": "person",
	"spell": "spell", "item": "item", "magic_item": "item", "weapon": "item", "armour": "item", "consumable": "item", "wondrous": "item", "valuable": "item", "vehicle": "item",
	"location": "place", "region": "place", "shop": "place", "route": "place", "hazard": "place",
	"faction": "emblem", "deity": "emblem", "house": "emblem", "condition": "condition"}
const KEEP := ["json", "webp", "png", "jpg", "jpeg", "md", "txt"]
const PICTURES := ["webp", "png", "jpg", "jpeg"]

## The list of the styles on offer, in the repository of the extensions (made by its tools/art.py): {"art_index": 1, "styles": [{id, version, name, description,
## size, sha256, download, image, pictures, previews: [{file, name: {en, de}}]}]}, file names in the same folder.
const BASE := "https://raw.githubusercontent.com/Ga-Re/Table-Imp-Extensions/main/art/"
const INDEX_VERSION := 1
const MAX_REFERENCES := 12
const MAX_DOWNLOAD := 400 * 1024 * 1024


class Hub extends RefCounted:
	signal changed


static var _hub: Hub
static var _files: Dictionary = {}       # style -> {normalised path without ending: file below the style's folder}
static var _folders: Dictionary = {}     # style -> its folder ("" = not installed)
static var _docs: Dictionary = {}        # style -> style.json
static var _items: Dictionary = {}       # id -> Library-like item
static var _offers: Array = []
static var _offers_read := false
## Test seam: replaces the network. fetch.call(url, opts) -> an Http.fetch result (may be async).
static var fetch_override: Callable = Callable()


static func hub() -> Hub:
	if _hub == null:
		_hub = Hub.new()
	return _hub


## Other pictures now: everything read so far is forgotten, everyone who shows some is told.
static func refresh() -> void:
	_files.clear()
	_folders.clear()
	_docs.clear()
	Library.forget_art()
	_items.clear()
	CompArt.notify_foreign()
	hub().changed.emit()

# ================================================================ the styles there are

static func dir() -> String:
	var iso := OS.get_environment("DMC_WORKSPACE")
	var d := iso.path_join("art") if not iso.is_empty() else OS.get_user_data_dir().path_join("art")
	Store.ensure_dir(d)
	return d


static func folder_of(id: String) -> String:
	if id == BASIC:
		return AppAssets.at("art").path_join(BASIC)
	var key := App.workspace + "|" + id
	if not _folders.has(key):
		var f := dir().path_join(id)
		_folders[key] = f if Store.slugify(id, 40) == id and not id.is_empty() and FileAccess.file_exists(f.path_join("style.json")) else ""
	return _folders[key]


static func is_installed(id: String) -> bool:
	return id != BASIC and not folder_of(id).is_empty()


static func doc(id: String) -> Dictionary:
	if not _docs.has(id):
		var f := folder_of(id)
		_docs[id] = AppAssets.data(f.path_join("style.json")) if not f.is_empty() else {}
	return _docs[id]


static func _text(v: Variant, fallback: String = "") -> String:
	if v is Dictionary:
		return str((v as Dictionary).get(I18n.language, (v as Dictionary).get("en", fallback)))
	return str(v) if v != null and not str(v).is_empty() else fallback


static func title(id: String) -> String:
	return _text(doc(id).get("name"), id.capitalize())


static func description(id: String) -> String:
	return _text(doc(id).get("description"))


static func version(id: String) -> String:
	return str(doc(id).get("version", ""))


## Ids of the installed styles, by name (without "basic").
static func installed() -> Array[String]:
	var out: Array[String] = []
	for d in DirAccess.get_directories_at(dir()):
		if is_installed(d):
			out.append(d)
	out.sort_custom(func(a: String, b: String) -> bool: return title(a).naturalnocasecmp_to(title(b)) < 0)
	return out


## The description for picture AIs in the app's language ("" = the style has none).
static func guide(id: String) -> String:
	var f := folder_of(id)
	for name: String in ["STYLE.%s.md" % I18n.language, "STYLE.md"]:
		if not f.is_empty() and FileAccess.file_exists(f.path_join(name)):
			return FileAccess.get_file_as_string(f.path_join(name))
	return ""


## How many real pictures an area of a style has.
static func count(id: String, area: String = "") -> int:
	var n := 0
	for k: String in _list(id):
		if not k.begins_with("placeholder/") and not k.begins_with("references/") and k.contains("/") and (area.is_empty() or k.begins_with(area + "/")):
			n += 1
	return n

# ================================================================ which style where

static func _stored(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


static func global_choice() -> Dictionary:
	return _stored(App.get_setting(SETTING, {}))


static func world_choice(world: String) -> Dictionary:
	if world.is_empty() or world == "-":
		return {}
	var w := Wiki.get_world(world)
	return _stored((w["settings"] as Dictionary).get(SETTING)) if not w.is_empty() else {}


## The style of an area. One that is not installed counts as not chosen.
static func style_of(area: String, world := "") -> String:
	var wid := Conditions.active_world if world.is_empty() else world
	for c: Dictionary in [world_choice(wid), global_choice()]:
		for k: String in [area, ALL]:
			var id := str(c.get(k, ""))
			if id == BASIC or is_installed(id):
				return id
	return BASIC


## area ALL = every area that has no style of its own; id "" = as the global choice (world) or as ALL. world "" = global.
static func choose(area: String, id: String, world := "") -> void:
	var c := (world_choice(world) if not world.is_empty() else global_choice()).duplicate()
	if id.is_empty():
		c.erase(area)
	else:
		c[area] = id
	if world.is_empty():
		App.set_setting(SETTING, c)
	else:
		var w := Wiki.get_world(world)
		if w.is_empty():
			return
		if c.is_empty():
			(w["settings"] as Dictionary).erase(SETTING)
		else:
			w["settings"][SETTING] = c
		Wiki.save_world(w)
	CompArt.notify_foreign()
	hub().changed.emit()

# ================================================================ pictures

## "Magic Item/Potion of Healing (Greater).webp" -> "magic item/potion of healing greater"
static func norm(path: String) -> String:
	var parts := PackedStringArray()
	for p in path.split("/", false):
		parts.append(CompArtBulk.norm(p))
	return "/".join(parts)


static func _list(id: String) -> Dictionary:
	if not _files.has(id):
		var out := {}
		var root := folder_of(id)
		if not root.is_empty():
			_walk(root, "", out, 0)
		_files[id] = out
	return _files[id]


static func _walk(root: String, rel: String, out: Dictionary, depth: int) -> void:
	var folder := root.path_join(rel) if not rel.is_empty() else root
	for f in AppAssets.files(folder, PICTURES):
		var file := rel.path_join(f.get_file()) if not rel.is_empty() else f.get_file()
		var key := norm(file.get_basename())
		if not out.has(key):
			out[key] = file
	if depth < 3:
		for d in DirAccess.get_directories_at(folder):
			if not d.begins_with("."):
				_walk(root, rel.path_join(d) if not rel.is_empty() else d, out, depth + 1)


## The picture of a style ("" = it has none).
static func _in(id: String, key: String) -> String:
	var file := str(_list(id).get(norm(key), ""))
	return PREFIX + id + "/" + file if not file.is_empty() else ""


## The real picture for something ("" = the chosen style has none). key: "monster/goblin", "npc", "world" …
static func find(area: String, key: String, world := "") -> String:
	return _in(style_of(area, world), area + "/" + key)


## The picture of a compendium row (lists hand in the style once: style_of()). field "token_asset" = a monster's token picture.
## real: no placeholder ("" then).
static func of_row(row: Dictionary, field := "", real := false, style := "") -> String:
	if style.is_empty():
		style = style_of("compendium")
	var type := str(row.get("type", ""))
	if type == "rule" or type.is_empty():
		return ""
	var key := "compendium/%s/%s" % [type, str(row.get("name_en", row.get("name", "")))]
	var p := _in(style, key + (" token" if field == "token_asset" else ""))
	if not p.is_empty() or real or field == "token_asset":
		return p
	if type == "monster":                    # the picture of its creature type says more than the one for all monsters
		for t: Variant in row.get("tags", []):
			if str(t).begins_with("type:"):
				p = _in(style, "tokens/" + str(t).substr(5).to_lower())
				if not p.is_empty():
					return p
	p = _in(style, "placeholder/" + str(KIND_OF.get(type, "lore")))
	return p if not p.is_empty() else _in(BASIC, "placeholder/" + str(KIND_OF.get(type, "lore")))


## Token of an enemy type that has no picture: {asset_id, art_crop?} of the style – its token, a crop of its portrait, the token of
## its creature type; "" = the token shows its initials.
static func token_of(rec: Dictionary) -> Dictionary:
	var row := {"type": "monster", "name_en": str(rec.get("name_en", rec.get("name", "")))}
	var style := style_of("tokens")
	var tok := of_row(row, "token_asset", true, style)
	if not tok.is_empty():
		return {"asset_id": tok}
	var por := of_row(row, "", true, style)
	if not por.is_empty():
		return {"asset_id": por, "art_crop": TokenArt.crop_of({})}
	var kind := _in(style, "tokens/" + str(rec.get("type", ""))) if style != BASIC and not str(rec.get("type", "")).is_empty() else ""
	return {"asset_id": kind, "art_crop": WHOLE.duplicate()} if not kind.is_empty() else {"asset_id": ""}


## What lists show for an enemy type without any picture: the built-in symbol of its creature type, {"asset_id": ""} = there is none.
## Not for the map: its light makes the quiet greys black, initials on a coloured disc are read from afar.
static func symbol_of(type: String) -> Dictionary:
	var p := _in(BASIC, "tokens/" + type) if not type.is_empty() else ""
	return {"asset_id": p, "art_crop": WHOLE.duplicate()} if not p.is_empty() else {"asset_id": ""}


static func placeholder(area: String, kind: String, world := "") -> String:
	var p := _in(style_of(area, world), "placeholder/" + kind)
	return p if not p.is_empty() else _in(BASIC, "placeholder/" + kind)


## find(), else the placeholder of the thing's kind. type: compendium or wiki type.
static func show(area: String, key: String, type: String, world := "") -> String:
	var p := find(area, key, world)
	return p if not p.is_empty() else placeholder(area, str(KIND_OF.get(type, "lore")), world)


static func is_art(id: String) -> bool:
	return id.begins_with(PREFIX)


## A stand-in, no picture of the thing itself: placeholders and the built-in symbols of the creature types.
static func is_placeholder(id: String) -> bool:
	return is_art(id) and (id.get_slice("/", 1) == "placeholder" or id.begins_with(SYMBOLS))


## Every picture of an area of the style: ids, sorted by name.
static func all(area: String, world := "") -> PackedStringArray:
	return pictures_of(style_of(area, world), area)


## What a picture is called: style.json "themes" / "breaks" {stem: {en, de}}, else its file name.
static func picture_title(id: String) -> String:
	var stem := id.get_file().get_basename()
	var names: Variant = doc(id.trim_prefix(PREFIX).get_slice("/", 0)).get("breaks" if id.get_slice("/", 1) == "breaks" else "themes")
	return _text((names as Dictionary).get(stem), stem.capitalize()) if names is Dictionary else stem.capitalize()


## The pictures for the pause screen in the order of the style.
static func breaks(world := "") -> PackedStringArray:
	var list := all("breaks", world)
	var names: Variant = doc(style_of("breaks", world)).get("breaks")
	var order: Array = (names as Dictionary).keys() if names is Dictionary else []
	var out := Array(list)
	var rank := func(id: String) -> int:
		var at := order.find(id.get_file().get_basename())
		return at if at >= 0 else order.size() + list.find(id)
	out.sort_custom(func(a: String, b: String) -> bool: return int(rank.call(a)) < int(rank.call(b)))
	return PackedStringArray(out)


## What a style says about a picture for the pause screen: {en, de, group, air, sound}, {} = nothing.
static func break_info(id: String) -> Dictionary:
	if not is_art(id):
		return {}
	var names: Variant = doc(id.trim_prefix(PREFIX).get_slice("/", 0)).get("breaks")
	var v: Variant = (names as Dictionary).get(id.get_file().get_basename()) if names is Dictionary else null
	return v if v is Dictionary else {}


static func pictures_of(id: String, area: String) -> PackedStringArray:
	var out := PackedStringArray()
	for k: String in _list(id):
		if k.begins_with(area + "/"):
			out.append(PREFIX + id + "/" + str(_list(id)[k]))
	out.sort()
	return out


## The file behind an id ("" = gone). A style that is gone: the same picture of the one in use.
static func file_of(id: String) -> String:
	var path := id.trim_prefix(PREFIX)
	var style := path.get_slice("/", 0)
	var rel := path.trim_prefix(style + "/")
	var key := norm(rel.get_basename())
	var area := rel.get_slice("/", 0)
	for s: String in [style, style_of(area), BASIC]:
		var file := str(_list(s).get(key, ""))
		if not file.is_empty():
			return folder_of(s).path_join(file)
	return ""


## The item Library.get_item() gives for an id of a style; {} = there is no such picture.
static func item(id: String) -> Dictionary:
	if _items.has(id):
		return _items[id]
	var file := file_of(id)
	var it := {}
	var size := AppAssets.image_size(file) if not file.is_empty() else Vector2i.ZERO
	if size != Vector2i.ZERO:
		it = Model.library_item("image", file.get_file().get_basename().capitalize())
		it["id"] = id
		it["file"] = "art/" + file.get_file()
		it["abs"] = file                       # where it really lies: not below the Library
		it["collection"] = ""
		it["meta"] = {"w": size.x, "h": size.y, "ppc": Model.ASSET_PPC, "hash": ("%s#%s#%d" % [file, version(id.trim_prefix(PREFIX).get_slice("/", 0)), FileAccess.get_modified_time(file)]).md5_text()}
	_items[id] = it
	return it

# ================================================================ packages

static func is_package(path: String) -> bool:
	var m: Variant = Packages.inspect(path).get("manifest")
	return m is Dictionary and ((m as Dictionary).get("entries", []) as Array).any(func(e: Variant) -> bool: return e is Dictionary and str((e as Dictionary).get("area", "")) == "art")


## Installs a style package. origin: "official" | "file". -> {ok, id, name, error (English)}
static func install_file(path: String, origin := "file") -> Dictionary:
	var bad := func(text: String) -> Dictionary: return {"ok": false, "id": "", "name": "", "error": text}
	var r := DmcPack.read(path)
	if not bool(r.get("ok", false)):
		return bad.call(str(r.get("error", "")))
	var files: Dictionary = r["files"]
	var id := ""
	for e: Variant in (r["manifest"] as Dictionary).get("entries", []):
		if e is Dictionary and str(e.get("area", "")) == "art":
			id = Store.slugify(str(e.get("id", "")), 40)
	var raw: Variant = files.get("art/style.json")
	var d: Variant = JSON.parse_string((raw as PackedByteArray).get_string_from_utf8()) if raw is PackedByteArray else null
	if id.is_empty() or id == BASIC or not (d is Dictionary) or not (d as Dictionary).has("dmc_art"):
		return bad.call("This is not a picture style package.")
	d["version"] = str((r["manifest"] as Dictionary).get("version", d.get("version", "")))
	d["origin"] = origin
	# into a new folder first: a broken package never damages the style that is installed
	var tmp := dir().path_join("." + id + ".new")
	Store.remove_recursive(tmp)
	Store.ensure_dir(tmp)
	for rel: String in files:
		if not rel.begins_with("art/") or not KEEP.has(rel.get_extension().to_lower()):
			continue
		var out := tmp.path_join(rel.trim_prefix("art/"))
		Store.ensure_dir(out.get_base_dir())
		if not Store.write_bytes(out, JSON.stringify(d, " ").to_utf8_buffer() if rel == "art/style.json" else files[rel]):
			Store.remove_recursive(tmp)
			return bad.call("The file could not be written.")
	var target := dir().path_join(id)
	Store.remove_recursive(target)
	if DirAccess.rename_absolute(tmp, target) != OK:
		Store.remove_recursive(tmp)
		return bad.call("The file could not be written.")
	refresh()
	return {"ok": true, "id": id, "name": title(id), "error": ""}


static func remove(id: String) -> void:
	if is_installed(id):
		Store.remove_recursive(folder_of(id))
		refresh()


# ================================================================ the offer

static func _fetch(url: String, opts: Dictionary) -> Dictionary:
	if fetch_override.is_valid():
		return await fetch_override.call(url, opts)
	if App.is_headless():
		return {"ok": false}
	return await (Engine.get_main_loop() as SceneTree).root.get_node("/root/Http").fetch(url, opts)


## Can the list of styles be asked for at all (not in checks without a window)?
static func can_ask() -> bool:
	return fetch_override.is_valid() or not App.is_headless()


static func _is_file(name: String) -> bool:
	return RegEx.create_from_string("^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$").search(name) != null


## The styles on offer (await); [] = none or not reachable. Read once in a run unless `fresh`.
static func available(fresh := false) -> Array:
	if not _offers_read or fresh:
		var res: Dictionary = await _fetch(BASE + "index.json", {"timeout": 20, "max_bytes": 1024 * 1024})
		var j := JSON.new()
		if bool(res.get("ok", false)) and j.parse((res["body"] as PackedByteArray).get_string_from_utf8()) == OK and j.data is Dictionary \
				and (j.data as Dictionary).get("styles") is Array and Store.i((j.data as Dictionary).get("art_index", 1), 1) <= INDEX_VERSION:
			_offers = (j.data["styles"] as Array).filter(func(e: Variant) -> bool:
				return e is Dictionary and Store.slugify(str(e.get("id", "")), 40) == str(e.get("id", "")) and not str(e.get("id", "")).is_empty() and _is_file(str(e.get("download", ""))))
			_offers_read = true
	return _offers


## What available() read last.
static func known_offers() -> Array:
	return _offers


static func has_update(offer: Dictionary) -> bool:
	var id := str(offer.get("id", ""))
	return is_installed(id) and OfficialPacks.is_newer(str(offer.get("version", "")), version(id))


static func offer_text(offer: Dictionary, key: String) -> String:
	return _text(offer.get(key), str(offer.get("id", "")).capitalize() if key == "name" else "")


## Downloads and installs a style of the offer (await). -> as install_file()
static func download(offer: Dictionary) -> Dictionary:
	var res: Dictionary = await _fetch(BASE + str(offer.get("download", "")), {"timeout": 600, "max_bytes": MAX_DOWNLOAD})
	var bad := {"ok": false, "id": "", "name": "", "error": "The package could not be downloaded."}
	if not bool(res.get("ok", false)) or not (res.get("body") is PackedByteArray):
		return bad
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(res["body"])
	if ctx.finish().hex_encode() != str(offer.get("sha256", "")).to_lower():
		bad["error"] = "The downloaded package is damaged. Please try again."
		return bad
	var path := OfficialPacks.cache_dir().path_join("art-%s.timp" % str(offer["id"]))
	if not Store.write_bytes(path, res["body"]):
		bad["error"] = "The file could not be written."
		return bad
	var r := install_file(path, "official")
	DirAccess.remove_absolute(path)
	return r


## The preview of an offer or an installed style (await); null = none.
static func preview(id: String, offer: Dictionary = {}) -> Texture2D:
	var file := folder_of(id).path_join("preview.webp") if id == BASIC or is_installed(id) else ""
	if file.is_empty() or not FileAccess.file_exists(file):
		var name := str(offer.get("image", ""))
		if not _is_file(name):
			return null
		file = await _offered_picture(name, str(offer.get("version", "")))
		if file.is_empty():
			return null
	return _texture(file)


static func _texture(file: String) -> Texture2D:
	var img := AppAssets.image(file)
	if img != null:
		img.generate_mipmaps()             # they are shown small, too
	return ImageTexture.create_from_image(img) if img != null else null


## Finished pictures that show a style, in their order: [{title, file}] of the installed one, [{title, url_name}] of an offer.
static func references(id: String, offer: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var folder := references_dir(id)
	if not folder.is_empty():
		var names: Variant = doc(id).get("references")
		for f in AppAssets.files(folder, PICTURES):
			var stem := f.get_file().get_basename()
			var plain := RegEx.create_from_string("^[0-9]+[-_ ]*").sub(stem, "").capitalize()
			out.append({"title": _text((names as Dictionary).get(stem), plain) if names is Dictionary else plain, "file": f})
	elif offer.get("previews") is Array:
		for e: Variant in offer["previews"]:
			if e is Dictionary and _is_file(str(e.get("file", ""))) and out.size() < MAX_REFERENCES:
				out.append({"title": _text(e.get("name")), "url_name": str(e["file"]), "version": str(offer.get("version", ""))})
	return out


## The folder with them ("" = the style is not installed or has none).
static func references_dir(id: String) -> String:
	var f := folder_of(id).path_join("references") if is_installed(id) else ""
	return f if not f.is_empty() and DirAccess.dir_exists_absolute(f) else ""


## The picture of one of references() (await); null = not reachable.
static func reference_picture(ref: Dictionary) -> Texture2D:
	var file := str(ref.get("file", ""))
	if file.is_empty():
		file = await _offered_picture(str(ref["url_name"]), str(ref["version"]))
	return _texture(file) if not file.is_empty() else null


# a picture of the offer, kept in the cache ("" = not reachable)
static func _offered_picture(name: String, of_version: String) -> String:
	var file := OfficialPacks.cache_dir().path_join("art-%s-%s" % [Store.safe_filename(of_version), name])
	if not FileAccess.file_exists(file):
		var res: Dictionary = await _fetch(BASE + name, {"timeout": 30, "max_bytes": 8 * 1024 * 1024})
		if not bool(res.get("ok", false)):
			return ""
		Store.write_bytes(file, res["body"])
	return file
