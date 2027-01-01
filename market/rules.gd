class_name MarketRules
extends RefCounted
## What a package IS, in the marketplace's own terms: categories (left rail), kinds, biomes, and the `defaults` /
## `rules` of a source file that add what a website does not say. Pure data + functions.

## Content types of a package -> words people may write in a source file (lower case, English and German).
const TYPE_WORDS := {
	"map": ["map", "maps", "battlemap", "battlemaps", "karte", "karten"],
	"texture": ["texture", "textures", "terrain", "terrains", "textur", "texturen", "gelände"],  # i18n-ok
	"tileset": ["tileset", "tilesets", "tiles"],
	"object": ["object", "objects", "asset", "assets", "prop", "props", "objekt", "objekte"],
	"token": ["token", "tokens", "character", "characters", "charakter", "charaktere", "creature", "creatures"],
	"handout": ["handout", "handouts", "paper", "papier"],
	"frame": ["frame", "frames", "icon", "icons", "symbol", "symbols", "rahmen", "symbole", "marker"],
	"prefab": ["prefab", "prefabs", "room", "rooms", "building", "buildings", "raum", "räume", "gebäude"],  # i18n-ok
	"theme": ["theme", "themes", "look", "looks", "aussehen", "design"],
	"sound": ["sound", "sounds", "sfx", "ambience", "ambiente", "effect", "effects"],
	"music": ["music", "musik"],
	"light": ["light", "lights", "licht"],
	"pack": ["pack", "packs", "bundle", "paket"],
	"timp": ["timp", "table imp", "table-imp", "table imp package", "table imp packages"],
	# character sheet templates (.timp packages with the area "sheets"); not "bogen" (also "bow") and not "character" (tokens)
	"sheet": ["sheet template", "sheet templates", "character sheet", "character sheets", "charakterbogen", "charakterbögen"],  # i18n-ok
}
## Content type -> label in details and the source dialog (translated at display).
const TYPE_LABELS := {"map": "Maps", "texture": "Textures & terrain", "tileset": "Tilesets", "object": "Assets", "token": "Characters & tokens",
	"handout": "Handouts & paper", "frame": "Token frames & icons", "prefab": "Rooms & buildings", "theme": "App looks", "sound": "Sounds", "music": "Music", "light": "Lights", "pack": "Packs", "timp": "Table Imp packages",
	"sheet": "Character sheets"}
## Left rail: [key, label, icon, content types]. "galleries" (sources), "art" (ArtMarket, picture styles), "lists" (ListMarket) and
## "extensions" (ExtMarket, code for this computer) are special: no packages.
const CATEGORIES: Array = [
	["maps", "Maps", "map", ["map"]],
	["textures", "Textures & terrain", "grid-3x3", ["texture", "tileset"]],
	["assets", "Assets", "package", ["object", "light"]],
	["characters", "Characters & tokens", "users", ["token"]],
	["designs", "Designs", "palette", ["handout", "frame", "prefab", "theme"]],
	["audio", "Sounds & music", "music", ["sound", "music"]],
	["sheets", "Character sheets", "file-text", ["sheet"]],
	["packages", "Table Imp packages", "package", ["timp"]],
	["galleries", "Galleries", "image", []],
	["art", "Picture styles", "image", []],
	["lists", "Generator lists", "wand-sparkles", []],
	["extensions", "Extensions", "puzzle", []],
]
## Biome -> [label, words that point to it (title / tags, whole words, English and German)].
const BIOMES := {
	"forest": ["Forest", ["forest", "forests", "woods", "woodland", "jungle", "grove", "wald", "wälder", "dschungel", "hain"]],  # i18n-ok
	"plains": ["Plains & fields", ["plains", "grassland", "meadow", "field", "fields", "farm", "wiese", "felder", "bauernhof", "steppe"]],
	"mountain": ["Mountains", ["mountain", "mountains", "cliff", "cliffs", "peak", "canyon", "berg", "berge", "gebirge", "klippe", "schlucht"]],
	"desert": ["Desert", ["desert", "dune", "dunes", "oasis", "wüste", "oase"]],  # i18n-ok
	"snow": ["Snow & ice", ["snow", "snowy", "ice", "icy", "winter", "arctic", "frozen", "glacier", "schnee", "eis", "gletscher"]],
	"swamp": ["Swamp", ["swamp", "marsh", "bog", "sumpf", "moor"]],
	"water": ["Coast & sea", ["coast", "beach", "sea", "ocean", "harbor", "harbour", "ship", "ships", "island", "river", "lake", "dock", "docks", "underwater", "küste", "strand", "meer", "hafen", "schiff", "insel", "fluss", "see"]],  # i18n-ok
	"cave": ["Caves", ["cave", "caves", "cavern", "caverns", "underdark", "mine", "mines", "höhle", "höhlen", "grotte", "stollen"]],  # i18n-ok
	"dungeon": ["Dungeon & crypt", ["dungeon", "dungeons", "crypt", "tomb", "sewer", "sewers", "prison", "catacombs", "verlies", "krypta", "gruft", "kanalisation", "gefängnis"]],  # i18n-ok
	"city": ["City & village", ["city", "town", "village", "street", "streets", "market", "stadt", "dorf", "straße", "gasse", "marktplatz"]],  # i18n-ok
	"interior": ["Indoors", ["tavern", "inn", "house", "mansion", "library", "shop", "temple", "church", "taverne", "gasthaus", "haus", "villa", "bibliothek", "tempel", "kirche"]],
	"castle": ["Castle & ruins", ["castle", "fortress", "fort", "ruin", "ruins", "tower", "burg", "schloss", "festung", "ruine", "ruinen", "turm"]],
	"volcano": ["Volcano & lava", ["volcano", "lava", "vulkan", "hell", "infernal", "hölle"]],  # i18n-ok
	"planar": ["Other worlds & space", ["space", "astral", "feywild", "planar", "scifi", "sci-fi", "weltraum", "feenwildnis"]],
}


## Content type for a word of a source file ("" = unknown).
static func type_of(word: String) -> String:
	var w := word.strip_edges().to_lower()
	for t: String in TYPE_WORDS:
		if w == t or (TYPE_WORDS[t] as Array).has(w):
			return t
	return ""


## "map" | ["map", "token"] | "maps, tokens" -> known content types.
static func types_of(v: Variant) -> Array:
	var out: Array = []
	for x: Variant in (v if v is Array else str(v).split(",", false) if v != null else []):
		var t := type_of(str(x))
		if not t.is_empty() and not out.has(t):
			out.append(t)
	return out


static func biome_of(word: String) -> String:
	var w := word.strip_edges().to_lower()
	if BIOMES.has(w):
		return w
	for b: String in BIOMES:
		if (BIOMES[b][1] as Array).has(w) or str(BIOMES[b][0]).to_lower() == w or I18n.t(str(BIOMES[b][0])).to_lower() == w:
			return b
	return ""


static func biomes_of(v: Variant) -> Array:
	var out: Array = []
	for x: Variant in (v if v is Array else str(v).split(",", false) if v != null else []):
		var b := biome_of(str(x))
		if not b.is_empty() and not out.has(b):
			out.append(b)
	return out


## Biomes named in title or tags (whole words).
static func guess_biomes(pkg: Dictionary) -> Array:
	var text := (str(pkg.get("title", "")) + " " + " ".join(PackedStringArray((pkg.get("tags", []) as Array).map(func(t: Variant) -> String: return str(t))))).to_lower()
	for sep: String in ["_", "-", "/", ",", ".", "(", ")", ":", "|", "–", "&", "'", "’", "\"", "“", "”", "!"]:
		text = text.replace(sep, " ")
	var words := {}
	for w in text.split(" ", false):
		words[w] = true
	var out: Array = []
	for b: String in BIOMES:
		for w: String in BIOMES[b][1]:
			if words.has(w):
				out.append(b)
				break
	return out


## Apply the `defaults` and `rules` of the source to one parsed package. Order: what the package says itself, then every
## matching rule (type / biome / tags / unpack are set by the first one that names them), then the defaults.
##   rule: {"if": "words|or|regex", "in": "title" | "tags" | "all", "type": …, "biome": …, "tags": […], "unpack": […], "hide": true}
## Returns false when a rule hides the package.
static func apply(source: Dictionary, pkg: Dictionary) -> bool:
	var own_type := bool(pkg.get("types_given", false))
	var biomes := biomes_of(pkg.get("biome", []))
	var types: Array = []
	var unpack: Variant = pkg.get("unpack")
	for r: Variant in (source.get("rules", []) if source.get("rules") is Array else []):
		if not (r is Dictionary) or not matches(r, pkg):
			continue
		if bool((r as Dictionary).get("hide", false)):
			return false
		if types.is_empty():
			types = types_of((r as Dictionary).get("type"))
		if biomes.is_empty():
			biomes = biomes_of((r as Dictionary).get("biome"))
		if not (unpack is Array) or (unpack as Array).is_empty():
			unpack = (r as Dictionary).get("unpack")
		for t: Variant in ((r as Dictionary).get("tags", []) if (r as Dictionary).get("tags") is Array else []):
			if not (pkg["tags"] as Array).has(str(t)):
				(pkg["tags"] as Array).append(str(t))
	if not types.is_empty() and not own_type:
		pkg["content_types"] = types
	var d: Dictionary = source.get("defaults", {}) if source.get("defaults") is Dictionary else {}
	if biomes.is_empty():
		biomes = guess_biomes(pkg)
	if biomes.is_empty():
		biomes = biomes_of(d.get("biome"))
	for t: Variant in (d.get("tags", []) if d.get("tags") is Array else []) + (source.get("tags", []) if source.get("tags") is Array else []):
		if not (pkg["tags"] as Array).has(str(t)):
			(pkg["tags"] as Array).append(str(t))
	if not (unpack is Array) or (unpack as Array).is_empty():
		unpack = source.get("unpack")
	pkg["biome"] = biomes
	pkg["unpack"] = unpack if unpack is Array else []
	return true


static func matches(rule: Dictionary, pkg: Dictionary) -> bool:
	var pattern := str(rule.get("if", "")).strip_edges()
	if pattern.is_empty():
		return true
	var hay := ""
	var where := str(rule.get("in", "all"))
	if where != "tags":
		hay += str(pkg.get("title", "")) + "\n"
	if where != "title":
		hay += "\n".join(PackedStringArray((pkg.get("tags", []) as Array).map(func(t: Variant) -> String: return str(t)))) + "\n"
	if where == "all":
		hay += str(pkg.get("description", "")).left(4000)
	var re := _regex(pattern)
	return re != null and re.search(hay) != null


static var _re_cache: Dictionary = {}

static func _regex(pattern: String) -> RegEx:
	if not _re_cache.has(pattern):
		if _re_cache.size() > 500:
			_re_cache.clear()
		var re := RegEx.new()
		_re_cache[pattern] = re if pattern.length() <= 300 and re.compile("(?i)" + pattern, false) == OK else null
	return _re_cache[pattern]

# ================================================================ categories

static func is_gallery(source: Dictionary) -> bool:
	return str(source.get("type", "")) == "piwigo" or bool(source.get("gallery", false))


static func category(key: String) -> Array:
	for c: Array in CATEGORIES:
		if c[0] == key:
			return c
	return []


## Categories of a package; a pack of unknown content counts as assets.
static func categories_of(pkg: Dictionary) -> Array:
	var out: Array = []
	var types: Array = MarketPkg.content_types_of(pkg)
	for c: Array in CATEGORIES:
		for t: String in c[3]:
			if types.has(t) and not out.has(c[0]):
				out.append(c[0])
	return out if not out.is_empty() else ["assets"]


## "Forest, Caves" for the detail pane.
static func biome_text(biomes: Array) -> String:
	var out := PackedStringArray()
	for b: Variant in biomes:
		if BIOMES.has(str(b)):
			out.append(I18n.t(str(BIOMES[str(b)][0])))
	return ", ".join(out)
