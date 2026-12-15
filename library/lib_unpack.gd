class_name LibUnpack
extends RefCounted
## Rules that say what the files of an archive are (Library.import_paths opts.unpack, marketplace source files):
##   [{"files": "maps/*.jpg" | "*_token*" | "Textures/", "as": "map", "grid_px": 140, "tags": ["night"]}]
## The first rule that matches a file wins; files without a rule are guessed as usual. "files" without "/" is compared
## with the file name, with "/" with the path inside the archive (with or without its single top folder); * crosses folders.

## as -> [image category ("" = guess), sound category, tag (English, translated), label]
const TARGETS := {
	"map": ["map_image", "", "", "Map pictures"],
	"texture": ["texture", "", "", "Textures"],
	"terrain": ["terrain", "", "", "Terrain"],
	"pattern": ["pattern", "", "", "Patterns & floors"],
	"path": ["path", "", "", "Paths & walls"],
	"roof": ["roof", "", "", "Roofs"],
	"object": ["object", "", "", "Assets"],
	"token": ["token", "", "", "Characters & tokens"],
	"portrait": ["portrait", "", "", "Portraits"],
	"handout": ["handout", "", "", "Handouts"],
	"frame": ["object", "", "Token frame", "Token frames & icons"],
	"prefab": ["object", "", "Room", "Rooms & buildings"],
	"music": ["", "music", "", "Music"],
	"ambience": ["", "ambience", "", "Ambience"],
	"sfx": ["", "sfx", "", "Sound effects"],
	"auto": ["", "", "", "Let the app decide"],
	"skip": ["", "", "", "Do not import"],
}
const ALIASES := {"asset": "object", "assets": "object", "objects": "object", "maps": "map", "textures": "texture", "character": "token", "characters": "token",
	"tokens": "token", "handouts": "handout", "room": "prefab", "building": "prefab", "icon": "frame", "icons": "frame", "sound": "sfx", "sounds": "sfx", "ignore": "skip", "none": "skip"}
const MAX_SAMPLE := 8 * 1024 * 1024


static func target(v: Variant) -> String:
	var t := str(v).strip_edges().to_lower()
	t = str(ALIASES.get(t, t))
	return t if TARGETS.has(t) else ""


static func matches(pattern: String, rel: String) -> bool:
	var p := pattern.strip_edges()
	if p.is_empty():
		return false
	if p.ends_with("/"):
		p += "*"
	if not p.contains("/"):
		return rel.get_file().matchn(p)
	return rel.matchn(p.trim_prefix("/")) or rel.matchn("*/" + p.trim_prefix("/"))


## The rule for a file ({} = none).
static func rule_for(rules: Array, rel: String) -> Dictionary:
	for r: Variant in rules:
		if r is Dictionary and not target((r as Dictionary).get("as", "")).is_empty() and matches(str((r as Dictionary).get("files", "")), rel):
			return r
	return {}


## What the importer should do with a file: {} = guess, {skip: true}, or {category, tags, meta} for LibImport.ingest.
static func over_for(rules: Array, rel: String) -> Dictionary:
	var r := rule_for(rules, rel)
	if r.is_empty():
		return {}
	var as_key := target(r["as"])
	if as_key == "skip":
		return {"skip": true}
	var out := {}
	var t: Array = TARGETS[as_key]
	var sound := LibImport.kind_for_ext(rel.get_extension().to_lower()) == "sound"
	var category := str(t[1 if sound else 0])
	if not category.is_empty():
		out["category"] = category
	var tags: Array = []
	if not str(t[2]).is_empty() and not sound:
		tags.append(LibImport.T(str(t[2])))
	for x: Variant in (r.get("tags", []) if r.get("tags") is Array else []):
		tags.append(str(x))
	if not tags.is_empty():
		out["tags"] = tags
	var px := Store.f(r.get("grid_px", 0.0))
	if px >= 8.0 and px <= 1000.0 and not sound:
		out["meta"] = {"grid_px": px, "grid_source": "file"} if category == "map_image" else {"ppc": px}
	return out

# ================================================================ analysis

## What is in an archive, folder by folder, with a suggestion (7z / RAR: BLOCKING unless LibArchive.is_ready): {groups: [{folder, files, images, sounds, samples: [names], as}],
## known: true (made for this app or contains only packs the importer understands), error}.
static func analyze(path: String) -> Dictionary:
	var out := {"groups": [], "known": false, "error": ""}
	var zr := LibArchive.open(path, App.cache_dir("import_tmp"))
	if not zr.error.is_empty():
		out["error"] = zr.error
		return out
	var sizes := zr.sizes()
	var names: Array = []
	var tops := {}
	var packs := 0
	for n in zr.get_files():
		if n.ends_with("/") or n.begins_with("__MACOSX/") or n.contains("/__MACOSX/") or n.get_file().begins_with("."):
			continue
		if n.get_file() == "dmc_package.json":
			out["known"] = true
		var ext := n.get_extension().to_lower()
		if LibArchive.EXTS.has(ext) or ext == "dungeondraft_pack" or LibImport.UVTT_EXTS.has(ext):
			packs += 1
			tops[n.get_slice("/", 0) if n.contains("/") else ""] = true
		elif not LibImport.kind_for_ext(ext).is_empty():
			names.append(n)
			tops[n.get_slice("/", 0) if n.contains("/") else ""] = true
	var strip := str(tops.keys()[0]) + "/" if tops.size() == 1 and not tops.has("") else ""
	var depth := 99
	while true:
		var seen := {}
		for n: String in names:
			seen[_folder(n, strip, depth)] = true
		if seen.size() <= 14 or depth <= 1:
			break
		depth = mini(depth, 4) - 1
	var by := {}
	for n: String in names:
		(by.get_or_add(_folder(n, strip, depth), []) as Array).append(n)
	var folders: Array = by.keys()
	folders.sort()
	for f: String in folders:
		var list: Array = by[f]
		var g := {"folder": f, "files": list.size(), "images": 0, "sounds": 0, "samples": [], "as": "auto"}
		var small := ""
		for n: String in list:
			var kind := LibImport.kind_for_ext(n.get_extension().to_lower())
			if kind == "sound":
				g["sounds"] += 1
			else:
				g["images"] += 1
				if kind == "image" and int(sizes.get(n, MAX_SAMPLE)) < MAX_SAMPLE and (small.is_empty() or int(sizes.get(n, 0)) < int(sizes.get(small, 0))):
					small = n
			if (g["samples"] as Array).size() < 3:
				(g["samples"] as Array).append(n.get_file())
		g["as"] = _suggest(zr, f, list, small, int(g["sounds"]) > int(g["images"]))
		(out["groups"] as Array).append(g)
	if names.is_empty() and packs > 0:
		out["known"] = true
	zr.close()
	return out


static func _folder(n: String, strip: String, depth: int) -> String:
	var d := n.trim_prefix(strip).get_base_dir()
	var parts := d.split("/", false)
	return "/".join(parts.slice(0, depth))


static func _suggest(zr: LibArchive, folder: String, list: Array, small: String, sound: bool) -> String:
	var tags: Array = Array(folder.split("/", false))
	if sound:
		var cat := LibImport.guess_sound(str(list[0]).get_file(), tags, 30.0)
		return cat if TARGETS.has(cat) else "sfx"
	if small.is_empty():
		return "map"                         # only animated maps or very big pictures
	var bytes := zr.read_file(small)
	var size := LibImport.image_size_from_header(bytes, small.get_extension().to_lower())
	if size.x <= 0:
		return "auto"
	var g := LibImport.guess_image(small.get_file(), tags, size.x, size.y)
	if bool(g.get("handout", false)):
		return "handout"
	for k: String in TARGETS:
		if str(TARGETS[k][0]) == str(g["category"]) and not k in ["frame", "prefab"]:
			return k
	return "auto"


## Do the rules say something about this archive? (One matching file is enough: a source's rules are written for it.)
static func covers(rules: Array, analysis: Dictionary) -> bool:
	for g: Dictionary in analysis["groups"]:
		for s: String in g["samples"]:
			if not rule_for(rules, str(g["folder"]).path_join(s)).is_empty():
				return true
	return false
