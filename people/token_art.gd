class_name TokenArt
extends RefCounted
## The picture a placed token shows, resolved from its SOURCE (package A3 "token art"). Static, headless-safe.
##
## Sources and their keys:
##   character (Model.character)            token_asset, portrait_asset, token_crop
##   NPC (NpcStore doc, file key OWN)       token_asset, portrait_asset, token_crop; else the stat block's enemy type
##   enemy (EnemyDB record, lib or cmp)     token_asset, portrait_asset, token_crop (library doc / compendium overlay)
## Rule: token picture = token_asset if set; else portrait_asset shown as a round crop (art_crop = the source's
## token_crop, else DEFAULT_CROP); else "" (the initials disc as before).
##
## Token keys (all optional, never written with a default value):
##   asset_id   the picture (library id; for a crop the PORTRAIT id, so packages and dangling checks work unchanged)
##   art_crop   {x, y, zoom}: present = draw a round crop of asset_id (centre in 0..1 image coordinates, zoom >= 1
##              relative to a circle whose diameter is the shorter image side)
##   art_own    true = the picture was chosen by hand for this figure: apply() / resolve_token() leave it alone
##   art_src    the asset_id apply() set (written only with a picture): a picture that differs from it was not given by
##              TokenArt (picked by hand on a path without art_own, remapped by a package import, ...)
##
## Every token factory calls apply(t, of_*()). Tokens without art_own follow their source again when it changes
## (hub().source_changed, live in Play and the scene editor) and when a scene is loaded / opened (refresh_tokens()).
## No data loss (review fix D): re-resolving replaces a picture only when it is empty or the one apply() set
## (asset_id == art_src). Any other picture is the figure's own (is_own_picture): resolve_token() then sets art_own and
## leaves it. Tokens made before art_src existed follow only when their picture is one of their source's pictures now
## (token / portrait, an NPC's stat block type's too); a hand-picked old picture is never replaced or blanked.
##
##   of_character(ch) / of_npc(npc) / of_enemy(rec) / of_ref(ref) -> {asset_id, art_crop?}
##   apply(t, art)            no-op when t.art_own; sets asset_id (+ art_src), sets / erases art_crop
##   set_own(t, asset_id)     a hand-picked picture (art_own when the token has a source or can get one; no crop)
##   is_own_picture(t) -> bool   art_own, or a picture TokenArt did not give it (see above)
##   claim_own(t) -> bool     is_own_picture without art_own: art_own is set (true when it was)
##   use_source(t) -> bool    "Use the type's picture": art_own off, resolved again
##   source_of(t) -> {kind: "character" | "npc" | "enemy" | "", id}
##   resolve_token(t) -> bool re-applies from its source; true when the token changed (incl. art_own set by claim_own)
##   refresh_tokens(list) -> Array   ids of the tokens that changed
##   follows(t, kind, id) -> bool    does the token take its picture from that source (NPC: also its stat block type)?
##   crop_of(doc) / normalize_crop(c) / crop_uv_rect(size, crop)   crop helpers (pure math, also for renderers)
##   hub().source_changed(kind, id)  kind "character" | "npc" | "enemy" (id = EnemyDB ref); id "" = many / unknown

const DEFAULT_CROP := CropDialog.DEFAULT_CROP
const ZOOM_MAX := CropDialog.ZOOM_MAX


## The signal hub: NpcStore, EnemyDB and the characters (Campaigns) report source changes here.
class Hub extends RefCounted:
	signal source_changed(kind: String, id: String)

	func _npc(id: String) -> void:
		source_changed.emit("npc", id)

	func _campaigns(kind: String, id: String) -> void:
		if kind == "character":
			source_changed.emit("character", id)

	func _library_item(id: String) -> void:
		var it: Dictionary = Library.get_item(id)
		if not it.is_empty() and str(it.get("kind", "")) == "creature":
			source_changed.emit("enemy", "lib:" + id)


static var _hub: Hub


static func hub() -> Hub:
	if _hub == null:
		_hub = Hub.new()
		NpcStore.bus().changed.connect(_hub._npc)
	# the autoloads are connected as soon as they exist (a first call before them must not lose the forwarding)
	var loop := Engine.get_main_loop() as SceneTree
	if loop != null and loop.root != null:
		if loop.root.has_node("Campaigns") and not Campaigns.changed.is_connected(_hub._campaigns):
			Campaigns.changed.connect(_hub._campaigns)
		if loop.root.has_node("Library") and not Library.item_changed.is_connected(_hub._library_item):
			Library.item_changed.connect(_hub._library_item)
	return _hub


## A source's art changed (EnemyDB calls it; NpcStore and Campaigns are forwarded by the hub itself).
static func notify(kind: String, id: String) -> void:
	hub().source_changed.emit(kind, id)

# ================================================================ resolving a source

## {asset_id, art_crop?} of any source document with token_asset / portrait_asset / token_crop.
static func of_doc(doc: Dictionary) -> Dictionary:
	var tok := str(doc.get("token_asset", ""))
	if not tok.is_empty():
		return {"asset_id": tok}
	var por := str(doc.get("portrait_asset", ""))
	if not por.is_empty():
		return {"asset_id": por, "art_crop": crop_of(doc)}
	return {"asset_id": ""}


static func of_character(ch: Dictionary) -> Dictionary:
	return of_doc(ch)


## An NPC: its own token, else its portrait (cropped), else the art of its stat block's enemy type, else "".
static func of_npc(npc: Dictionary) -> Dictionary:
	var own := of_doc(npc)
	if not str(own["asset_id"]).is_empty():
		return own
	var sb: Variant = npc.get("statblock", {})
	var ref := str((sb as Dictionary).get("ref", "")) if sb is Dictionary else ""
	if not ref.is_empty():
		return of_ref(ref)
	return own


## An EnemyDB record (library creature or compendium monster with its overlay).
## Without a picture: the one of the chosen picture style, if it has a real one (ArtPacks.token_of).
static func of_enemy(rec: Dictionary) -> Dictionary:
	var own := of_doc(rec)
	return own if rec.is_empty() or not str(own["asset_id"]).is_empty() else ArtPacks.token_of(rec)


static func of_ref(ref: String) -> Dictionary:
	return of_enemy(EnemyDB.record(ref)) if not ref.is_empty() else {"asset_id": ""}


## The crop a source asks for: its token_crop, else DEFAULT_CROP (normalized, a new dictionary).
static func crop_of(doc: Dictionary) -> Dictionary:
	var c: Variant = doc.get("token_crop", {})
	return normalize_crop(c if c is Dictionary else {})


## {x, y, zoom} with defaults filled in and clamped (x, y 0..1; zoom 1..ZOOM_MAX). (CropDialog.normalize)
static func normalize_crop(c: Dictionary) -> Dictionary:
	return CropDialog.normalize(c)


## The square (in 0..1 UV coordinates of a picture of `size` px) whose inscribed circle is the crop. Its side is the
## shorter picture side / zoom; the centre is moved inside so the square never leaves the picture. (CropDialog.uv_rect)
static func crop_uv_rect(size: Vector2, crop: Dictionary) -> Rect2:
	return CropDialog.uv_rect(size, crop)

# ================================================================ tokens

## Give a token the art `art` ({asset_id, art_crop?}). Leaves a hand-picked picture (art_own) alone.
static func apply(t: Dictionary, art: Dictionary) -> void:
	if bool(t.get("art_own", false)):
		return
	t["asset_id"] = str(art.get("asset_id", ""))
	if str(t["asset_id"]).is_empty():
		t.erase("art_src")
	else:
		t["art_src"] = t["asset_id"]   # this picture came from the source: re-resolving may replace it
	var crop: Variant = art.get("art_crop", {})
	if crop is Dictionary and not (crop as Dictionary).is_empty() and not str(t["asset_id"]).is_empty():
		t["art_crop"] = (crop as Dictionary).duplicate()
	else:
		t.erase("art_crop")


## A picture chosen by hand for this token (the whole picture, no crop). A token with a source keeps it from now on
## (art_own), and so does a figure that can get a type later (a "?" figure, any monster / NPC figure: "Set type …" must
## not replace the picture); any other token only gets the picture (no key written that would mean nothing).
static func set_own(t: Dictionary, asset_id: String) -> void:
	t["asset_id"] = asset_id
	t.erase("art_crop")
	t.erase("art_src")
	if not str(source_of(t)["kind"]).is_empty() or bool(t.get("unknown", false)) \
			or ["monster", "npc"].has(str(t.get("kind", ""))):
		t["art_own"] = true
	else:
		t.erase("art_own")


## "Use the type's picture": the token follows its source again (its art applied even over a picture of its own).
## True when it changed. A token whose source is gone keeps its picture (only art_own is cleared).
static func use_source(t: Dictionary) -> bool:
	var had := t.has("art_own")
	t.erase("art_own")
	var art := art_of_source(source_of(t))
	if art.is_empty():
		return had
	var before := [str(t.get("asset_id", "")), t.get("art_crop", {})]
	apply(t, art)
	return had or before[0] != str(t.get("asset_id", "")) or not _same_crop(before[1], t.get("art_crop", {}))


## Is the token's picture its own, i.e. one re-resolving must not replace? art_own; else a non-empty picture that is
## not the one apply() set (art_src). A token without art_src (made before it existed) counts as following only when
## its picture is one of its source's pictures now (_source_assets): a hand-picked old picture stays.
static func is_own_picture(t: Dictionary) -> bool:
	if bool(t.get("art_own", false)):
		return true
	var cur := str(t.get("asset_id", ""))
	if cur.is_empty():
		return false
	if ArtPacks.is_art(cur):
		return false
	if t.has("art_src"):
		return cur != str(t["art_src"])
	return not _source_assets(source_of(t)).has(cur)


## A picture of its own without art_own (an old hand-picked picture, a remapped one): art_own is set now, so the figure
## properties offer "Use the type's picture" and nothing replaces it. True when art_own was set.
static func claim_own(t: Dictionary) -> bool:
	if bool(t.get("art_own", false)) or not is_own_picture(t):
		return false
	t["art_own"] = true
	return true


## Every picture a source gives or gave its tokens by the old rules (token / portrait; an NPC's stat block type's too).
static func _source_assets(src: Dictionary) -> Array:
	var docs: Array = []
	var id := str(src.get("id", ""))
	match str(src.get("kind", "")):
		"character":
			docs.append(Campaigns.get_character(id))
		"npc":
			var npc := NpcStore.get_npc(id)
			docs.append(npc)
			var sb: Variant = npc.get("statblock", {})
			var ref := str((sb as Dictionary).get("ref", "")) if sb is Dictionary else ""
			if not ref.is_empty():
				docs.append(EnemyDB.record(ref))
		"enemy":
			docs.append(EnemyDB.record(id))
	var out: Array = []
	for d: Dictionary in docs:
		for k: String in ["token_asset", "portrait_asset"]:
			var a := str(d.get(k, ""))
			if not a.is_empty() and not out.has(a):
				out.append(a)
	return out


## Where a token takes its picture from: a character, an NPC or an enemy type (EnemyDB ref); kind "" = none.
static func source_of(t: Dictionary) -> Dictionary:
	if not str(t.get("character_id", "")).is_empty():
		return {"kind": "character", "id": str(t["character_id"])}
	if not str(t.get("npc_id", "")).is_empty():
		return {"kind": "npc", "id": str(t["npc_id"])}
	if not str(t.get("creature_id", "")).is_empty():
		return {"kind": "enemy", "id": "lib:" + str(t["creature_id"])}
	if not str(t.get("compendium_id", "")).is_empty():
		return {"kind": "enemy", "id": "cmp:" + str(t["compendium_id"])}
	return {"kind": "", "id": ""}


## The art of a source ({} when the source is unknown or gone: the token then keeps what it has).
static func art_of_source(src: Dictionary) -> Dictionary:
	var id := str(src.get("id", ""))
	match str(src.get("kind", "")):
		"character":
			var ch: Dictionary = Campaigns.get_character(id)
			return of_character(ch) if not ch.is_empty() else {}
		"npc":
			var npc := NpcStore.get_npc(id)
			return of_npc(npc) if not npc.is_empty() else {}
		"enemy":
			var rec := EnemyDB.record(id)
			return of_enemy(rec) if not rec.is_empty() else {}
	return {}


## Re-apply the token's art from its source. True when asset_id / art_crop changed, or when a picture of its own got
## art_own (claim_own: the caller saves it). Tokens with art_own, without a source or whose source is gone are left as
## they are; a picture TokenArt did not give is never replaced (is_own_picture).
static func resolve_token(t: Dictionary) -> bool:
	if bool(t.get("art_own", false)):
		return false
	var art := art_of_source(source_of(t))
	if art.is_empty():
		return false
	if claim_own(t):
		return true
	var before := [str(t.get("asset_id", "")), t.get("art_crop", {})]
	apply(t, art)
	return before[0] != str(t.get("asset_id", "")) or not _same_crop(before[1], t.get("art_crop", {}))


## Re-resolve a list of token dictionaries (in place). Returns the ids of the changed ones.
static func refresh_tokens(tokens: Array) -> Array:
	var out: Array = []
	for t: Variant in tokens:
		if t is Dictionary and resolve_token(t):
			out.append(str((t as Dictionary).get("id", "")))
	return out


## Does the token take its picture from the source (kind, id)? id "" = every source of that kind. An NPC token also
## follows its stat block's enemy type (the NPC's fallback art).
static func follows(t: Dictionary, kind: String, id: String) -> bool:
	if bool(t.get("art_own", false)) or (t.has("art_src") and is_own_picture(t)):
		return false
	var src := source_of(t)
	if str(src["kind"]) == kind and (id.is_empty() or str(src["id"]) == id):
		return true
	if kind == "enemy" and str(src["kind"]) == "npc":
		var npc := NpcStore.get_npc(str(src["id"]))
		var sb: Variant = npc.get("statblock", {})
		var ref := str((sb as Dictionary).get("ref", "")) if sb is Dictionary else ""
		return not ref.is_empty() and (id.is_empty() or ref == id)
	return false


static func _same_crop(a: Variant, b: Variant) -> bool:
	var da: Dictionary = a if a is Dictionary else {}
	var db: Dictionary = b if b is Dictionary else {}
	if da.is_empty() or db.is_empty():
		return da.is_empty() == db.is_empty()
	for k: String in ["x", "y", "zoom"]:
		if not is_equal_approx(Store.f(da.get(k, 0.0)), Store.f(db.get(k, 0.0))):
			return false
	return true
