class_name EnemyArt
extends RefCounted
## How an enemy type looks in lists: its round face, its picture on a tile, the colour of its creature type.
##   face(rec)       {asset_id, art_crop?}      as its token on the map (TokenArt), else the symbol of its creature type, "" = initials
##   portrait(rec)   {asset_id, round: bool}    the large picture; round: only a token picture exists
## rec is a record of EnemyDB. What was found is kept until the list is read again (EnemyDB.all()).

const COLORS := {"aberration": "#9b6fd0", "beast": "#8a9a4f", "celestial": "#d9b95c", "construct": "#8f9aa8", "dragon": "#d0603f",
	"elemental": "#4fa3c7", "fey": "#4fb38a", "fiend": "#c0405a", "giant": "#a98060", "humanoid": "#b5705f", "monstrosity": "#a06a9a",
	"ooze": "#7fb04a", "plant": "#5f9a55", "undead": "#7f8fb0"}

static var _faces := {}
static var _portraits := {}


static func forget() -> void:
	_faces.clear()
	_portraits.clear()


static func color(type: String) -> Color:
	return Color(str(COLORS.get(type, "#9a8f86")))


static func letters(name: String) -> String:
	return FigureFace._letters(name)


static func face(rec: Dictionary) -> Dictionary:
	var ref := str(rec["ref"])
	if not _faces.has(ref):
		var f := TokenArt.of_enemy(rec)
		_faces[ref] = f if not str(f["asset_id"]).is_empty() else ArtPacks.symbol_of(str(rec.get("type", "")))
	return _faces[ref]


## Its own picture first, then the one of the picture style, then its token.
static func portrait(rec: Dictionary) -> Dictionary:
	var ref := str(rec["ref"])
	if not _portraits.has(ref):
		var out := {"asset_id": str(rec["portrait_asset"]), "round": false}
		if str(out["asset_id"]).is_empty() and str(rec["token_asset"]).is_empty():
			out["asset_id"] = ArtPacks.of_row({"type": "monster", "name_en": str(rec.get("name_en", rec["name"]))}, "", true)
		if str(out["asset_id"]).is_empty():
			var f := face(rec)
			out = {"asset_id": str(f["asset_id"]), "round": not str(f["asset_id"]).is_empty()}
		_portraits[ref] = out
	return _portraits[ref]
