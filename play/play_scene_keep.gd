class_name PlaySceneKeep
extends RefCounted
## wave 12 (KEY scene, N4): "Keep in this scene". Play changes are RUNTIME by default (state.json: "Reset scene" throws
## them away, duplicating a scene does not copy them). This explicit Play action moves them into the scene's OVERLAY
## (map_overlay.json — the scene's own prepared version of its map file, MapOverlay / SceneMapOps), so they survive
## "Reset scene" and are copied with the scene. The map file is never written. One Play undo step (⌘Z writes the
## overlay back and returns the changes to the play state).
##
## Scene editor (states-only rule, SceneRules): the map under a scene is fixed — Keep writes the scene's START SETUP
## and only what a scene may hold: its own items and the states of map items. Everything else stays play state.
## What moves (summary()):
##   * pictures placed during play (Play.items.list) → the scene's own objects of their level (Maps / Props: a fitting
##     sub-layer; Mounts / Characters / Attachments / Notes: object.frame); a picture on a fixed layer hidden from the
##     players in this scene stays hidden from them (gm_only)
##   * tokens made from pictures (scene_item) → the scene's own tokens of their level (as they stand now)
##   * D2 overrides (items.map_over: layer, lock, visibility, replaced picture, alignment) of the SCENE's own items
##   * (integrate) squads and attachment links of the scene's own tokens formed in play (group menu "Form a squad", …)
## What stays play state: token positions / HP / conditions, doors, lights, explored fog, initiative, fixed layers
## hidden from the players (items.frames_gm), and — states-only rule — the D2 overrides of MAP items, map sub-layers
## shown / hidden for the players (items.layer_gm), fixed-layer locks (items.frames_locked), the grid switches
## (items.grid_over) and squads / links of tokens of the map file (summary().stays).
## A PICTURE scene first gets ONE map file (N5 + N7: CampaignOps.map_for_asset, the scene switches with its play state).
##
##   PlaySceneKeep.summary() -> {items, tokens, overrides, links, total, stays: {overrides, layers, locks, grid, links},
##                               stays_total, frames_gm, picture, refused}
##   PlaySceneKeep.keep() -> bool            # do it now (no question; the UI asks first)
##   PlaySceneKeep.confirm(owner) -> Control # the question (content returned for screenshots / tests)
##   PlaySceneKeep.prepared(doc, runtime) -> doc   # pure: the scene's prepared document with the runtime parts applied

const FLAG_KEYS: Array[String] = ["scene_item", "play_added"]
## integrate (wave 12): squads (D14) and attachment links (D13) of the MAP tokens formed in play (group menu "Form a
## squad", attach / ride) are part of the scene's setup too — the token's position / HP stay play state.
const TOKEN_LINK_KEYS: Array[String] = ["squad", "attached_to", "attach_kind", "attach_offset", "attach_rotation",
	"attach_inherit", "attach_ref"]


## What "Keep in this scene" would move now (total) and what stays play state because a scene only changes STATES of
## the map's items (stays). refused = the reason it cannot run ("" = it can).
static func summary() -> Dictionary:
	var out := {"items": 0, "tokens": 0, "overrides": 0, "links": 0, "total": 0,
		"stays": {"overrides": 0, "layers": 0, "locks": 0, "grid": 0, "links": 0}, "stays_total": 0,
		"frames_gm": 0, "picture": false, "refused": ""}
	if not Play.has_map():
		out["refused"] = I18n.t("No scene with a map is running.")
		return out
	var it := Library.get_item(str(Play.active_scene().get("map_id", "")))
	var kind := str(it.get("kind", ""))
	out["picture"] = kind in ["image", "video"]
	if kind != "map" and not bool(out["picture"]):
		out["refused"] = I18n.t("The scene's map was not found in the library.")
		return out
	var pi: PlayItems = Play.items
	var linked := token_links(Play._lib_doc)
	# the scene's file is read only when there is something to compare with it (the map's menu asks at every opening)
	var ask := not Play.overlay_dir.is_empty() and not (pi.map_over.is_empty() and linked.is_empty())
	var own := scene_item_ids(MapOverlay.load_file(Play.overlay_dir)) if ask else {}
	var stays: Dictionary = out["stays"]
	out["items"] = pi.list.size()
	out["tokens"] = _scene_tokens().size()
	for id: String in pi.map_over:
		if _is_own(own, str((pi.map_over[id] as Dictionary).get("kind", "")), id):
			out["overrides"] = int(out["overrides"]) + 1
		else:
			stays["overrides"] = int(stays["overrides"]) + 1
	for lid: String in pi.layer_gm:
		stays["layers"] = int(stays["layers"]) + (pi.layer_gm[lid] as Dictionary).size()
	stays["locks"] = pi.frames_locked.size()
	stays["grid"] = pi.grid_over.size()
	for l: Dictionary in linked:
		if _is_own(own, "token", str(l["id"])):
			out["links"] = int(out["links"]) + 1
		else:
			stays["links"] = int(stays["links"]) + 1
	for f: String in pi.frames_gm:
		if bool(pi.frames_gm[f]):
			out["frames_gm"] = int(out["frames_gm"]) + 1
	out["total"] = int(out["items"]) + int(out["tokens"]) + int(out["overrides"]) + int(out["links"])
	for k: String in stays:
		out["stays_total"] = int(out["stays_total"]) + int(stays[k])
	if not pi.fit_base.is_empty():
		out["refused"] = I18n.t("Finish “Align map …” first.")
	elif Play.is_interaction_busy():
		out["refused"] = I18n.t("Finish the current drag first.")
	elif int(out["total"]) == 0:
		out["refused"] = I18n.t("Nothing to keep – this scene has no play changes that could become part of it.") if int(out["stays_total"]) == 0 \
			else I18n.t("Nothing to keep – a scene only changes the states of the map's items; these play changes stay play state.")
	return out


## The ids of the scene's OWN items in an overlay (its `add` on every level): {array key: {id: true}}.
static func scene_item_ids(ov: Dictionary) -> Dictionary:
	var out := {}
	var lv_all: Dictionary = ov.get("levels", {}) if ov.get("levels") is Dictionary else {}
	for lid: String in lv_all:
		var add: Variant = (lv_all[lid] as Dictionary).get("add") if lv_all[lid] is Dictionary else null
		if not (add is Dictionary):
			continue
		for key: String in add:
			for it: Variant in (add[key] if add[key] is Array else []):
				if it is Dictionary:
					(out.get_or_add(key, {}) as Dictionary)[str((it as Dictionary).get("id", ""))] = true
	return out


static func _is_own(own: Dictionary, kind: String, id: String) -> bool:
	var key := str(MapView.ALL_ARRAYS.get(kind, ""))
	return not key.is_empty() and own.get(key) is Dictionary and (own[key] as Dictionary).has(id)


## The runtime parts that may become part of the scene (states-only rule) and those that stay play state:
## {keep: runtime parts for prepared(), stays: {map_over, layer_gm, frames_locked, grid_over}}. own = scene_item_ids().
static func split_runtime(rt: Dictionary, own: Dictionary) -> Dictionary:
	var keep := rt.duplicate(true)
	var stays := {"map_over": {}, "layer_gm": (rt.get("layer_gm", {}) as Dictionary).duplicate(true),
		"frames_locked": (rt.get("frames_locked", {}) as Dictionary).duplicate(),
		"grid_over": (rt.get("grid_over", {}) as Dictionary).duplicate()}
	var mo := {}
	var src: Dictionary = rt.get("map_over", {})
	for id: String in src:
		if _is_own(own, str((src[id] as Dictionary).get("kind", "")), id):
			mo[id] = (src[id] as Dictionary).duplicate(true)
		else:
			(stays["map_over"] as Dictionary)[id] = (src[id] as Dictionary).duplicate(true)
	keep["map_over"] = mo
	keep["layer_gm"] = {}
	# sub-layers hidden from the players in play: a kept picture avoids them when another sub-layer can hold it
	var avoid := {}
	var lg: Dictionary = rt.get("layer_gm", {})
	for lid: String in lg:
		for layer_id: Variant in (lg[lid] as Dictionary if lg[lid] is Dictionary else {}):
			if bool((lg[lid] as Dictionary)[layer_id]):
				(avoid.get_or_add(lid, {}) as Dictionary)[str(layer_id)] = true
	keep["avoid_layers"] = avoid
	keep["frames_locked"] = {}
	keep["grid_over"] = {}
	keep["token_links"] = (rt.get("token_links", []) as Array).filter(func(l: Variant) -> bool:
		return l is Dictionary and _is_own(own, "token", str((l as Dictionary).get("id", ""))))
	return {"keep": keep, "stays": stays}


## Tokens made from pictures in play (scene_item) on every level: [{level, token (the live dictionary)}].
static func _scene_tokens() -> Array:
	var out: Array = []
	for e: Dictionary in MapLevels.all_tokens(Play.active_map()):
		if bool((e["token"] as Dictionary).get("scene_item", false)):
			out.append(e)
	return out


## integrate (wave 12): the MAP tokens whose squad / attachment fields differ from `prep` (the scene's prepared document):
## [{level, id, fields: {key: value | null}}]. A missing key counts as its default (old maps have none).
static func token_links(prep: Dictionary) -> Array:
	var out: Array = []
	if prep.is_empty() or not Play.has_map():
		return out
	for e: Dictionary in MapLevels.all_tokens(Play.active_map()):
		var t: Dictionary = e["token"]
		if bool(t.get("scene_item", false)) or bool(t.get("play_added", false)):
			continue
		var tid := str(t.get("id", ""))
		var base := _find(prep, "tokens", tid, str(e["level"]))
		if base.is_empty():
			continue
		var f := {}
		for k: String in TOKEN_LINK_KEYS:
			var def: Variant = PlayItems.ATTACH_DEFAULTS.get(k)
			var lv: Variant = t.get(k, def)
			if not MapOverlay.same(lv, base.get(k, def)):
				f[k] = (lv as Array).duplicate(true) if lv is Array else ((lv as Dictionary).duplicate(true) if lv is Dictionary else lv)
		if not f.is_empty():
			out.append({"level": str(e["level"]), "id": tid, "fields": f})
	return out


## The runtime parts of the running scene (deep copies): {items, tokens, map_over, layer_gm, frames_locked, grid_over,
## frames_gm, level (the shown level), token_links (integrate: squads / attachments of map tokens)}.
static func runtime_parts() -> Dictionary:
	var pi: PlayItems = Play.items
	var toks: Array = []
	for e: Dictionary in _scene_tokens():
		toks.append({"level": str(e["level"]), "token": (e["token"] as Dictionary).duplicate(true)})
	return {"items": (pi.export_state().get("list", []) as Array).duplicate(true), "tokens": toks,
		"map_over": pi.map_over.duplicate(true), "layer_gm": pi.layer_gm.duplicate(true),
		"frames_locked": pi.frames_locked.duplicate(), "grid_over": pi.grid_over.duplicate(),
		"frames_gm": pi.frames_gm.duplicate(), "level": MapLevels.active_id(Play.active_map()),
		"token_links": token_links(Play._lib_doc)}


## PURE: `doc` (the scene's prepared document — map file + overlay, normalized; changed IN PLACE and returned) with the
## runtime parts (runtime_parts()) applied as map content. new_layers = false (states-only rule: a scene adds no
## sub-layers): a kept picture goes onto an existing sub-layer of its frame even when none is plain.
static func prepared(doc: Dictionary, rt: Dictionary, new_layers: bool = true) -> Dictionary:
	var shown := str(rt.get("level", MapLevels.active_id(doc)))
	if not MapLevels.has(doc, shown):
		shown = MapLevels.active_id(doc)
	var frames_gm: Dictionary = rt.get("frames_gm", {})
	# map sub-layers shown / hidden for the players (first: a kept picture must not land on a sub-layer the players
	# do not see now)
	var lg: Dictionary = rt.get("layer_gm", {})
	for lid2: String in lg:
		if not MapLevels.has(doc, lid2):
			continue
		for l: Variant in MapLevels.data_of(doc, lid2).get("layers", []):
			if l is Dictionary and (lg[lid2] as Dictionary).has(str((l as Dictionary).get("id", ""))):
				(l as Dictionary)["gm_only"] = bool(lg[lid2][str((l as Dictionary)["id"])])
	# fixed-layer locks
	var fl: Dictionary = rt.get("frames_locked", {})
	for fr: String in fl:
		MapLayers.set_frame_setting(doc, fr, "locked", bool(fl[fr]))
	# pictures placed during play → map objects of their level
	for raw: Variant in rt.get("items", []):
		if not (raw is Dictionary):
			continue
		var o: Dictionary = (raw as Dictionary).duplicate(true)
		var lid := str(o.get("level", ""))
		if lid.is_empty() or not MapLevels.has(doc, lid):
			lid = shown
		o.erase("level")
		var f := str(o.get("frame", "prop"))
		var data := MapLevels.data_of(doc, lid)
		var avoid: Dictionary = (rt.get("avoid_layers", {}) as Dictionary).get(lid, {})
		if MapLayers.OBJECT_FRAMES.has(f):
			o["frame"] = f
			o["layer"] = _layer_for(data, "prop", new_layers, avoid)
		else:
			o["frame"] = ""
			o["layer"] = _layer_for(data, "map" if f == "map" else "prop", new_layers, avoid)
		if bool(frames_gm.get(f, false)):
			o["gm_only"] = true   # its fixed layer is hidden from the players in this scene: stays hidden after a reset
		Model.fill(o, Model.map_object(str(o.get("asset_id", ""))))
		_put(data, "objects", o)
	# tokens made from pictures → map tokens (as they stand now)
	for e: Variant in rt.get("tokens", []):
		if not (e is Dictionary):
			continue
		var t: Dictionary = ((e as Dictionary).get("token", {}) as Dictionary).duplicate(true)
		for k: String in FLAG_KEYS:
			t.erase(k)
		if bool(frames_gm.get(MapLayers.item_frame("token", t, []), false)):
			t["hidden"] = true
		var tl := str((e as Dictionary).get("level", shown))
		_put(MapLevels.data_of(doc, tl if MapLevels.has(doc, tl) else shown), "tokens", t)
	# D2 overrides → the map items' own fields (null = the key removed)
	var mo: Dictionary = rt.get("map_over", {})
	for id: String in mo:
		var o2: Dictionary = mo[id]
		var key := str(MapView.ALL_ARRAYS.get(str(o2.get("kind", "")), ""))
		var lv := str(o2.get("level", ""))
		var target := _find(doc, key, id, lv)
		if target.is_empty():
			continue
		for k: String in o2:
			if k in ["kind", "level"]:
				continue
			var v: Variant = o2[k]
			if v == null:
				target.erase(k)
			else:
				target[k] = v.duplicate(true) if (v is Array or v is Dictionary) else v
	# integrate (wave 12): squads / attachment links of map tokens (null = the key removed)
	for tl2: Variant in rt.get("token_links", []):
		if not (tl2 is Dictionary):
			continue
		var tt := _find(doc, "tokens", str((tl2 as Dictionary).get("id", "")), str((tl2 as Dictionary).get("level", "")))
		if tt.is_empty():
			continue
		var tf: Dictionary = (tl2 as Dictionary).get("fields", {})
		for k3: String in tf:
			var v3: Variant = tf[k3]
			if v3 == null:
				tt.erase(k3)
			else:
				tt[k3] = (v3 as Array).duplicate(true) if v3 is Array else ((v3 as Dictionary).duplicate(true) if v3 is Dictionary else v3)
	# grid switches (scene-wide) → every level's grid
	var go: Dictionary = rt.get("grid_over", {})
	if not go.is_empty():
		for lid3 in MapLevels.ids(doc):
			var g: Variant = MapLevels.data_of(doc, lid3).get("grid")
			if g is Dictionary:
				for k2: String in go:
					(g as Dictionary)[k2] = bool(go[k2])
	return doc


## A Maps / Props sub-layer of the level for a kept picture that looks like it did in play: shown, unlocked, not GM
## only, not overhead. None → a new sub-layer "Kept from play" (named in the language active now; found by its id) —
## or, without new_layers, the first sub-layer of the frame that can hold it (a new one only when the frame has none).
## avoid = {sub-layer id: true} hidden from the players in play (play state, not in `data`): used only when no other fits.
static func _layer_for(data: Dictionary, frame: String, new_layers: bool = true, avoid: Dictionary = {}) -> String:
	if not (data.get("layers") is Array):
		data["layers"] = []
	var layers: Array = data["layers"]
	for l: Dictionary in MapLayers.sublayers(layers, frame):
		if MapLayers.can_hold(l, "object") and MapLayers.is_plain(l) and not bool(l.get("overhead", false)) \
				and not avoid.has(str(l.get("id", ""))):
			return str(l.get("id", ""))
	if not new_layers:
		for pass_n in 2:
			for l: Dictionary in MapLayers.sublayers(layers, frame):
				if MapLayers.can_hold(l, "object") and not bool(l.get("overhead", false)) \
						and (pass_n == 1 or (not avoid.has(str(l.get("id", ""))) and bool(l.get("visible", true)) and not bool(l.get("gm_only", false)))):
					return str(l.get("id", ""))
	return str(MapLayers.add_sublayer(layers, frame, I18n.t("Kept from play")).get("id", ""))


static func _put(data: Dictionary, key: String, it: Dictionary) -> void:
	if not (data.get(key) is Array):
		data[key] = []
	var a: Array = data[key]
	var id := str(it.get("id", ""))
	for i in a.size():
		if a[i] is Dictionary and str((a[i] as Dictionary).get("id", "")) == id:
			a[i] = it
			return
	a.append(it)


static func _find(doc: Dictionary, key: String, id: String, level: String) -> Dictionary:
	if key.is_empty():
		return {}
	var lids: Array = [level] if MapLevels.has(doc, level) else MapLevels.ids(doc)
	for lid: String in lids:
		for it: Variant in MapLevels.data_of(doc, lid).get(key, []):
			if it is Dictionary and str((it as Dictionary).get("id", "")) == id:
				return it
	return {}

# ================================================================ keep / undo / redo

## Move the runtime changes into the scene's overlay NOW (the UI asks first: confirm()). Returns true when the overlay
## was written. One Play undo step.
static func keep() -> bool:
	var s := summary()
	if not str(s["refused"]).is_empty():
		App.toast(str(s["refused"]), "info")
		return false
	if bool(s["picture"]):
		return false   # a picture scene gets its map file first (confirm() → _keep_picture_scene)
	var sc := Play.active_scene()
	var mid := str(sc.get("map_id", ""))
	var sdir := Campaigns.scene_dir(sc)
	# scene-fix: a scene editor that has this scene open saves first (its changes are part of the overlay we build on)
	# and shows the result afterwards — else its next save would rewrite the overlay from its stale document
	var fl := SceneMapOps.editor_flush(str(sc.get("id", "")))
	if not str(fl["refused"]).is_empty():
		App.toast(str(fl["refused"]), "info")
		return false
	MapOverlay.park(sdir, mid)   # another map's overlay in the scene folder goes aside (overlay-fix rule)
	var raw := Library.load_doc(mid)
	if raw.is_empty():
		App.toast(I18n.t("The map file could not be read."), "error")
		return false
	var c := MapOverlay.compose(raw, sdir, mid)
	var before: Dictionary = c["overlay"]
	var rt := runtime_parts()
	rt["token_links"] = token_links(c["doc"])   # against the version on disk (= Play._lib_doc unless edited meanwhile)
	# states-only rule: only the scene's own items take play changes; the rest stays play state
	var split := split_runtime(rt, scene_item_ids(before))
	var doc := prepared((c["doc"] as Dictionary).duplicate(true), split["keep"], false)
	var after := MapOverlay.diff(c["base"], doc, {"scene_dir": sdir, "base_id": mid,
		"base_sig": MapOverlay.file_sig(Library.doc_path(mid)), "prep_fog": str(before.get("prep_fog", ""))})
	# SceneRules on the written overlay; an overlay from before the scene editor that SceneMigration has not cleaned yet
	# (never after the start migration) is not cleaned here — Keep adds play changes, it does not throw scene work away
	if SceneRules.is_clean(before):
		after = SceneRules.filter_overlay(after)["overlay"]
	# the start migration's marker stays with the overlay (SceneMigration.SETUP_KEY), as in SeSceneState.current()
	var mark := SceneMigration.setup_mark(MapOverlay.load_file(sdir), mid)
	if not mark.is_empty():
		after[SceneMigration.SETUP_KEY] = mark
	var flags := {}
	for e: Dictionary in _scene_tokens():
		var t: Dictionary = e["token"]
		var f := {}
		for k: String in FLAG_KEYS:
			if t.has(k):
				f[k] = t[k]
		flags[str(t.get("id", ""))] = f
	var entry := {"keep": true, "dir": sdir, "map_id": mid, "before": before, "after": after,
		"snap": Play.items.snapshot(), "flags": flags, "stays": split["stays"]}
	if not _forward(entry):
		App.toast(I18n.t("The scene's changes could not be saved."), "error")
		return false
	SceneMapOps.editor_reopen(fl["ed"], str(sc.get("id", "")))
	Play.items.push_keep_step(entry)
	App.toast(I18n.t("Kept in this scene – “Reset scene” and copies of the scene keep it now. The map file is unchanged."), "success")
	return true


## Write an overlay. False = nothing was changed: a failed write is not tried again later either, because the play state
## still holds the same items.
static func _write_overlay(dir: String, ov: Dictionary) -> bool:
	if MapOverlay.save_file(dir, ov):
		return true
	Store.forget_pending(MapOverlay.path(dir))
	return false


## Write the overlay of `entry` and clear what it moved from the play state (keep / redo) – only after a real success.
static func _forward(entry: Dictionary) -> bool:
	if not _write_overlay(str(entry["dir"]), entry["after"]):
		return false
	var pi: PlayItems = Play.items
	# the live tokens made from pictures are map tokens now
	var flags: Dictionary = entry.get("flags", {})
	for e: Dictionary in MapLevels.all_tokens(Play.active_map()):
		var t: Dictionary = e["token"]
		if flags.has(str(t.get("id", ""))):
			for k: String in FLAG_KEYS:
				t.erase(k)
	pi.clear_kept()
	# states-only rule: what a scene cannot hold stays play state (re-applied by the reload)
	var stays: Dictionary = entry.get("stays", {})
	pi.map_over = (stays.get("map_over", {}) as Dictionary).duplicate(true)
	pi.layer_gm = (stays.get("layer_gm", {}) as Dictionary).duplicate(true)
	pi.frames_locked = (stays.get("frames_locked", {}) as Dictionary).duplicate()
	pi.grid_over = (stays.get("grid_over", {}) as Dictionary).duplicate()
	Play.reload_kept()
	return true


## ⌘Z of a keep step: the overlay as it was, the play state as it was (the tokens made from pictures as they stand
## now). False (nothing changed) when the scene's changes were edited since (scene editor) — a toast says why; the
## caller drops the step AND the older steps (scene-fix: their play state still holds what now lives in the overlay).
## scene-fix: an open scene editor of the scene saves first and shows the result after; while an edit runs there the
## step is refused for now (`entry.retry` = true: the caller keeps it).
static func undo_step(entry: Dictionary) -> bool:
	entry.erase("retry")
	var fl := _flush_for(entry)
	if not str(fl["refused"]).is_empty():
		App.toast(str(fl["refused"]), "info")
		entry["retry"] = true
		return false
	if not _same_scene(entry) or not MapOverlay.same(MapOverlay.load_file(str(entry["dir"])), entry["after"]):
		App.toast(I18n.t("This scene's changes were edited since – undo them in the scene editor (“Set up scene”). Earlier play steps can no longer be undone."), "info")
		return false
	# the tokens made from pictures come back as they stand now (with their scene flags)
	var snap: Dictionary = (entry["snap"] as Dictionary).duplicate(true)
	var flags: Dictionary = entry.get("flags", {})
	var placed: Array = []
	for e: Dictionary in MapLevels.all_tokens(Play.active_map()):
		var t: Dictionary = e["token"]
		var tid := str(t.get("id", ""))
		if flags.has(tid):
			var cp := t.duplicate(true)
			cp.merge(flags[tid], true)
			placed.append({"level": str(e["level"]), "token": cp})
	for p: Variant in snap.get("placed", []):
		var pid := str(((p as Dictionary).get("token", {}) as Dictionary).get("id", ""))
		if not flags.has(pid):
			placed.append(p)
	snap["placed"] = placed
	if not _write_overlay(str(entry["dir"]), entry["before"]):
		App.toast(I18n.t("The scene's changes could not be saved."), "error")
		entry["retry"] = true   # nothing changed: the step stays
		return false
	Play.reload_kept()
	Play.items.restore(snap)
	SceneMapOps.editor_reopen(fl["ed"], _scene_id())
	return true


## ⇧⌘Z of a keep step: the same move again (same rules as undo_step).
static func redo_step(entry: Dictionary) -> bool:
	entry.erase("retry")
	var fl := _flush_for(entry)
	if not str(fl["refused"]).is_empty():
		App.toast(str(fl["refused"]), "info")
		entry["retry"] = true
		return false
	if not _same_scene(entry) or not MapOverlay.same(MapOverlay.load_file(str(entry["dir"])), entry["before"]):
		App.toast(I18n.t("This scene's changes were edited since – undo them in the scene editor (“Set up scene”)."), "info")
		return false
	var ok := _forward(entry)
	if ok:
		SceneMapOps.editor_reopen(fl["ed"], _scene_id())
	else:
		App.toast(I18n.t("The scene's changes could not be saved."), "error")
		entry["retry"] = true
	return ok


## The running scene's id ("" = none).
static func _scene_id() -> String:
	return str(Play.active_scene().get("id", "")) if Play.has_map() else ""


## editor_flush for the running scene of `entry` (another scene / no scene: nothing to flush — _same_scene refuses).
static func _flush_for(entry: Dictionary) -> Dictionary:
	if not _same_scene(entry):
		return {"ed": null, "refused": ""}
	return SceneMapOps.editor_flush(_scene_id())


static func _same_scene(entry: Dictionary) -> bool:
	return Play.has_map() and str(Play.active_scene().get("map_id", "")) == str(entry.get("map_id", "")) \
		and Campaigns.scene_dir(Play.active_scene()) == str(entry.get("dir", ""))

# ================================================================ the question

## "Keep in this scene …": the question (one confirm explaining the effect), then keep(). Returns the dialog content
## (null when refused with a toast).
static func confirm(owner: Node) -> Control:
	var s := summary()
	if not str(s["refused"]).is_empty():
		App.toast(str(s["refused"]), "info")
		return null
	var content := confirm_content(s)
	UI.dialog(owner, I18n.t("Keep in this scene?"), content, func() -> void:
		if bool(s["picture"]):
			_keep_picture_scene(owner)
		else:
			keep(), I18n.t("Keep in this scene"), 520)
	return content


## N5: a picture scene first gets ONE map file (or the one that already shows the picture — N7 asks), the running scene
## switches to it with its play state, then keep().
static func _keep_picture_scene(owner: Node) -> void:
	var item := Library.get_item(str(Play.active_scene().get("map_id", "")))
	CampaignOps.map_for_asset(owner, item, func(map_item: Dictionary, created: bool) -> void:
		if map_item.is_empty():
			App.toast(I18n.t("Could not create a map from “%s”.") % str(item.get("name", "")), "error")
			return
		if not Play.is_running():
			return
		Play.adopt_map_file(str(map_item["id"]))
		App.toast((I18n.t("The scene now uses the new map file “%s”.") if created else I18n.t("The scene now uses the existing map file “%s”.")) % str(map_item.get("name", "")), "info")
		keep(), str(item.get("name", "")))


## The question's content (also for screenshots / tests): what moves, what stays play state, the effect.
static func confirm_content(s: Dictionary) -> Control:
	var box := UI.vbox([], 8)
	box.name = "KeepQuestion"
	var head := UI.label(I18n.t("Keep the play changes in this scene?"), "H3")
	head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(head)
	box.add_child(_text(I18n.t("They become part of this scene's start setup: “Reset scene” keeps them, and copies of the scene get them too. The map file and the other scenes that use it stay unchanged.")))
	var rows := UI.vbox([], 4)
	rows.name = "KeepRows"
	for def: Array in [
			["items", "image", "1 placed picture", "%d placed pictures"],
			["tokens", "user", "1 token made from a picture", "%d tokens made from pictures"],
			["overrides", "map", "1 item of the scene changed", "%d items of the scene changed"],
			["links", "users", "Squad / attachment of 1 token", "Squads / attachments of %d tokens"]]:
		var n := int(s.get(str(def[0]), 0))
		if n <= 0:
			continue
		var t := I18n.t(str(def[2])) if n == 1 else I18n.t(str(def[3])) % n
		var l := UI.label(t, "")
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		rows.add_child(UI.hbox([UI.icon_rect(str(def[1]), 16, AppTheme.ACCENT), l], 8))
	box.add_child(rows)
	if bool(s.get("picture", false)):
		box.add_child(_note(I18n.t("This scene shows a map picture: it first gets ONE map file (or uses the map file that already shows the picture). The scene switches to it with its play state."), AppTheme.INFO, "info"))
	box.add_child(_note(I18n.t("Stays play state: token positions and HP, doors, lights, the explored fog and the initiative."), AppTheme.MUTED, "history"))
	if int(s.get("stays_total", 0)) > 0:
		var st := _note(I18n.t("Changes of the map's own items (sub-layers, locks, grid, pictures of the map) stay play state too: a scene only changes the states of the map's items. Change the map itself in the map editor."), AppTheme.MUTED, "lock")
		st.name = "KeepStays"
		box.add_child(st)
	if int(s.get("frames_gm", 0)) > 0:
		box.add_child(_note(I18n.t("Fixed layers hidden from the players stay a play setting; the pictures on them stay hidden from the players."), AppTheme.MUTED, "eye-off"))
	box.add_child(_note(I18n.t("⌘Z undoes it. Later you can change it with “Set up scene” on the scene page."), AppTheme.MUTED, "undo-2"))
	return box


static func _text(t: String) -> Label:
	var l := UI.label(t, "")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = UI.s(460)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


static func _note(text: String, color: Color, icon: String) -> Control:
	var l := UI.label(text, "Small")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", color)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = UI.s(440)
	var ic := UI.icon_rect(icon, 14, color)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return UI.hbox([ic, l], 6)
