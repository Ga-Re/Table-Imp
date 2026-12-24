extends Node
## Builds the design and icon packages of the repository (needs a window: the design pictures are drawn by the app):
##   python3 tools/build_designs.py && python3 tools/fetch_phosphor.py      (sources)
##   C1_OUT=/tmp/x tools/shot.sh dashboard /tmp/x/end.png 5 '{}' res://tools/build_app_packs.gd
## Writes official-packages/design-<id>.timp + .png and icons-<id>.timp + .png and their entries in index.json
## (types "look" and "icons"; the language entries stay). DMC_PACKS_OUT=<folder> writes there instead (to compare first).

const RAW := "https://raw.githubusercontent.com/Ga-Re/Table-Imp/main/official-packages/"
const DESIGNS := ["dwarf", "elf", "arcane", "gnome", "parchment", "scifi", "grove", "infernal", "nautical", "celestial", "crypt", "minimal", "cyberpunk"]
const ICON_SETS := ["phosphor-regular", "phosphor-thin", "phosphor-light", "phosphor-bold", "phosphor-fill", "phosphor-duotone"]
const SAMPLE := ["house", "map", "users", "dices", "swords", "sparkles", "settings", "search", "trash-2", "music", "book-open", "flame", "castle", "skull"]
const DESCRIPTIONS := {
	"dwarf": {"en": "Stone plates in bronze frames, braided bands.", "de": "Steinplatten in Bronzerahmen, geflochtene Bänder."},
	"elf": {"en": "Silver branches, leaves and star crystals.", "de": "Silberne Zweige, Blätter und Sternkristalle."},
	"arcane": {"en": "Runes and violet light of a mage's tower.", "de": "Runen und violettes Licht eines Magierturms."},
	"gnome": {"en": "Cogs, rivets and brass of a gnome workshop.", "de": "Zahnräder, Nieten und Messing einer Gnomenwerkstatt."},
	"parchment": {"en": "A light design: brown ink on parchment, flourishes, red sealing wax.", "de": "Ein helles Design: braune Tinte auf Pergament, Schnörkel, rotes Siegelwachs."},
	"scifi": {"en": "A starship console: chamfered panels, cyan glow, brackets and status lights.", "de": "Eine Raumschiff-Konsole: abgeschrägte Paneele, cyanes Leuchten, Klammern und Statuslichter."},
	"grove": {"en": "Oak and moss: wooden frames, oak leaves, acorns and carved spirals.", "de": "Eiche und Moos: Holzrahmen, Eichenblätter, Eicheln und geschnitzte Spiralen."},
	"infernal": {"en": "Black iron and embers: spiked frames, horns, flames.", "de": "Schwarzes Eisen und Glut: Rahmen mit Dornen, Hörner, Flammen."},
	"nautical": {"en": "A ship's cabin: brass and rope on deep blue, portholes, a compass rose.", "de": "Eine Schiffskajüte: Messing und Tau auf tiefem Blau, Bullaugen, eine Windrose."},
	"celestial": {"en": "The night sky: gold lines on indigo, rays, stars and a crescent moon.", "de": "Der Nachthimmel: Goldlinien auf Indigo, Strahlen, Sterne und eine Mondsichel."},
	"crypt": {"en": "Cold stone and old bone: stone blocks, cobwebs, small skulls, a ghostly green.", "de": "Kalter Stein und alte Knochen: Steinquader, Spinnweben, kleine Schädel, geisterhaftes Grün."},
	"minimal": {"en": "Nothing but what is needed: soft grey, one thin line, no ornaments. Follows your accent colour.", "de": "Nur das Nötige: sanftes Grau, eine dünne Linie, keine Verzierungen. Folgt deiner Akzentfarbe."},
	"cyberpunk": {"en": "Neon in the dark: lopsided cuts, glitching cyan and magenta lines, hazard stripes.", "de": "Neon im Dunkeln: schiefe Schnitte, flackernde Cyan- und Magenta-Linien, Warnstreifen."},
}

var failures := 0


func run() -> void:
	var official := ProjectSettings.globalize_path("res://official-packages")
	var out_dir := OS.get_environment("DMC_PACKS_OUT") if not OS.get_environment("DMC_PACKS_OUT").is_empty() else official
	Store.ensure_dir(out_dir)
	var index_path := out_dir.path_join("index.json")
	var index: Variant = Store.read_json(index_path if FileAccess.file_exists(index_path) else official.path_join("index.json"), {})
	var entries: Array = ((index as Dictionary).get("entries", []) as Array).filter(func(e: Variant) -> bool:
		return not (e is Dictionary and str(e.get("type", "")) in ["look", "icons"]))
	for id: String in DESIGNS:
		var e: Dictionary = await _design(id, out_dir)
		if not e.is_empty():
			entries.append(e)
	for id: String in ICON_SETS:
		var e2 := _icons(id, out_dir)
		if not e2.is_empty():
			entries.append(e2)
	index["entries"] = entries
	Store.write_json(index_path, index)
	print("PACKS index: %d entries" % entries.size())


func _design(id: String, out_dir: String) -> Dictionary:
	var src := "res://assets/designs/" + id
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(src.path_join("design.json")))
	if not (doc is Dictionary):
		print("PACKS FAIL design %s: no design.json" % id)
		failures += 1
		return {}
	var tex: Array = [null]
	DesignPreview.request(self, id, func(t: Texture2D) -> void: tex[0] = t if t != null else Texture2D.new())
	while tex[0] == null:
		await get_tree().process_frame
	var tmp := App.cache_dir("app_packs").path_join(id)
	Store.remove_recursive(tmp)
	Store.ensure_dir(tmp)
	for f in DirAccess.get_files_at(src):
		if f.get_extension().to_lower() in LookPacks.KEEP:
			Store.write_bytes(tmp.path_join(f), FileAccess.get_file_as_bytes(src.path_join(f)))
	var pic := out_dir.path_join("design-%s.png" % id)
	if tex[0] is Texture2D and (tex[0] as Texture2D).get_image() != null:
		var img := (tex[0] as Texture2D).get_image()
		img.save_png(pic)
		img.save_png(tmp.path_join("preview.png"))
	var names: Variant = (doc as Dictionary).get("name", id)
	var title := str((names as Dictionary).get("en", id)) if names is Dictionary else str(names)
	var font := str(((doc as Dictionary).get("heading", {}) as Dictionary).get("file", ""))
	var version := str((doc as Dictionary).get("version", "1.0"))
	var path := out_dir.path_join("design-%s.timp" % id)
	var err := LookPacks.write_package(tmp, path, {"id": id, "title": title, "version": version, "author": "Table Imp", "license": "GPL-3.0-or-later",
		"description": str(DESCRIPTIONS.get(id, {}).get("en", "")), "attribution": ("Heading font %s: SIL Open Font License (see the OFL text in the package)." % font) if not font.is_empty() else ""})
	if not err.is_empty():
		print("PACKS FAIL design %s: %s" % [id, err])
		failures += 1
		return {}
	var bytes := FileAccess.get_file_as_bytes(path)
	print("PACKS design %s: %d bytes" % [id, bytes.size()])
	return {"title": title, "names": names, "type": "look", "id": id, "version": version, "download": RAW + path.get_file(), "size": bytes.size(),
		"sha256": _sha(bytes), "image": RAW + pic.get_file(), "descriptions": DESCRIPTIONS.get(id, {})}


func _icons(id: String, out_dir: String) -> Dictionary:
	var data: Variant = Store.read_json(ProjectSettings.globalize_path("res://tools/icons/%s.json" % id), null)
	if not (data is Dictionary):
		print("PACKS FAIL icons %s: run tools/fetch_phosphor.py" % id)
		failures += 1
		return {}
	var path := out_dir.path_join("icons-%s.timp" % id)
	var err := IconPacks.write_package(data, path)
	if not err.is_empty():
		print("PACKS FAIL icons %s: %s" % [id, err])
		failures += 1
		return {}
	# picture: a row of sample icons, light on dark
	var w := 64 * SAMPLE.size() / 2 + 32
	var img := Image.create(w, 160, false, Image.FORMAT_RGBA8)
	img.fill(Color("#1c2731"))
	var i := 0
	for n: String in SAMPLE:
		var svg := str((data["icons"] as Dictionary).get(n, ""))
		if svg.is_empty():
			continue
		var ic := Image.new()
		if ic.load_svg_from_string(svg.replace("#ffffff", "#e3e7e9"), 40.0 / 24.0) == OK:
			ic.convert(Image.FORMAT_RGBA8)
			img.blend_rect(ic, Rect2i(Vector2i.ZERO, ic.get_size()), Vector2i(28 + (i % 7) * 64, 20 + (i / 7) * 70))
			i += 1
	var pic := out_dir.path_join("icons-%s.png" % id)
	img.save_png(pic)
	var bytes := FileAccess.get_file_as_bytes(path)
	print("PACKS icons %s: %d icons, %d bytes" % [id, (data["icons"] as Dictionary).size(), bytes.size()])
	var names: Variant = data.get("name", id)
	return {"title": str((names as Dictionary).get("en", id)) if names is Dictionary else str(names), "names": names, "type": "icons", "id": id,
		"version": str(data.get("version", "")), "download": RAW + path.get_file(), "size": bytes.size(), "sha256": _sha(bytes), "image": RAW + pic.get_file(),
		"descriptions": {"en": "%d icons, MIT licence (phosphoricons.com)." % (data["icons"] as Dictionary).size(), "de": "%d Icons, MIT-Lizenz (phosphoricons.com)." % (data["icons"] as Dictionary).size()}}


func _sha(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()
