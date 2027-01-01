class_name SeFigureCanvas
extends RefCounted
## The figures of a scene on the editor's map (package P4): drops (enemies from the bestiary / library creatures,
## NPCs, encounter figures that are not placed yet) and the start points (★n) drawn on the map — with the party
## preview (which character stands on which star) while the Start points or Line-up tool is active.
##
##   SeFigureCanvas.accepts(ed, data) -> bool          payloads: dmc_enemy {ref | creature_id | compendium_id, count?,
##                                                     entry_id?}, dmc_enemies {members, name}, dmc_npc {id}, library_item
##                                                     of kind creature
##   SeFigureCanvas.plan(ed, map_pos, data, one, free) what a drop there does, with the figures to show (SeMapDrop)
##   SeFigureCanvas.drop(ed, map_pos, data)            places it (the Enemies / NPC tools' settings: group, hidden …)
##   SeFigureCanvas.draw_start_points(ed, ci)          the stars of the shown level

const STAR_R := 0.36   # star radius in cells


## The EnemyDB ref of a dmc_enemy / library creature payload ("" = none).
static func enemy_ref(data: Dictionary) -> String:
	match str(data.get("type", "")):
		"dmc_enemy":
			if not str(data.get("ref", "")).is_empty():
				return str(data["ref"])
			if not str(data.get("creature_id", "")).is_empty():
				return "lib:" + str(data["creature_id"])
			if not str(data.get("compendium_id", "")).is_empty():
				return "cmp:" + str(data["compendium_id"])
		"library_item":
			var ids: Array = data.get("ids", []) if data.get("ids") is Array else []
			var id := str(data.get("id", ""))
			if ids.size() == 1:
				id = str(ids[0])
			elif ids.size() > 1:
				id = ""
			if not id.is_empty() and str(Library.get_item(id).get("kind", "")) == "creature":
				return "lib:" + id
	return ""


## May this be dropped at all (what it does there: plan())?
static func accepts(ed: SceneEditorView, data: Variant) -> bool:
	return not plan(ed, Vector2.ZERO, data).is_empty()


## What a drop at `p` (map px) does: {ok, text (for the card at the pointer), figures: [{pos, cells, face}], ghost, of, run};
## {} = nothing for this map. one (⇧): a single figure, free (⌥): not on the grid.
static func plan(ed: SceneEditorView, p: Vector2, data: Variant, one := false, free := false) -> Dictionary:
	if ed.doc.is_empty() or not ed.scene.active() or not (data is Dictionary) or ed.view.is_player_preview():
		return {}
	var d: Dictionary = data
	var tool := ed.tools.get("enemy") as Object
	var list: Array[Dictionary] = []
	var of := 1
	var hidden := false
	var into := ""
	var run := Callable()
	match str(d.get("type", "")):
		"dmc_npc":
			var npc := NpcStore.get_npc(str(d.get("id", "")))
			if npc.is_empty():
				return {}
			var t := SceneFigures.npc_token(npc)
			list.append({"cells": Store.f(t.get("size", 1.0), 1.0), "face": t})
			run = func(f: Array) -> void: ed.tools["npc"].call("drop_npc", str(npc["id"]), f[0]["pos"])
		"dmc_enemies":
			list = EnemyPick.figures(d["members"], one)
			of = EnemyPick.figures(d["members"]).size()
			hidden = bool(tool.get("pick").hidden)
			into = I18n.t("new group “%s”") % str(d["name"])
			run = func(f: Array) -> void: tool.call("drop_group", f, str(d["name"]))
		_:
			var eid := str(d.get("entry_id", ""))
			var entry := SceneFigures.find_entry(ed.record(), eid) if not eid.is_empty() else {}
			if not entry.is_empty():
				var r := SceneFigures.entry_ref(entry)
				list = EnemyPick.figures([{"ref": r, "count": 1}]) if not r.is_empty() else list
				if list.is_empty():
					list.append({"cells": 1.0, "face": {"name": str(entry.get("name", "?")), "disposition": "hostile"}})
				run = func(f: Array) -> void: ed.figures.place_entry(eid, f[0]["pos"])
			else:
				var ref := enemy_ref(d)
				if ref.is_empty() or EnemyDB.record(ref).is_empty():
					return {}
				of = maxi(1, int(d.get("count", 1)))
				list = EnemyPick.figures([{"ref": ref, "count": 1 if one else of}])
				hidden = bool(tool.get("pick").hidden)
				into = tool.call("target_text", ref)
				run = func(f: Array) -> void: tool.call("drop_enemies", ref, f)
	var spots := spots_at(ed, p, list, free)
	if spots.is_empty():
		return {"ok": false, "text": I18n.t("No room here"), "figures": [], "of": of, "run": Callable()}
	for i in spots.size():
		list[i]["pos"] = spots[i]
	var text := I18n.t("Placed here, hidden") if hidden else I18n.t("Placed here")
	if not into.is_empty():
		text += " · " + into
	return {"ok": true, "text": text, "figures": list, "ghost": hidden, "of": of, "run": func() -> void: run.call(list)}


## Places for figures ({cells}) around p that nobody of the shown level takes.
static func spots_at(ed: SceneEditorView, p: Vector2, list: Array, free := false) -> Array[Vector2]:
	var taken: Array = []
	for t: Variant in ed.doc.get("tokens", []):
		if t is Dictionary:
			taken.append([Store.v2((t as Dictionary).get("pos")), Store.f((t as Dictionary).get("size", 1.0), 1.0)])
	return FigureSpots.around(p, list.map(func(f: Dictionary) -> float: return float(f["cells"])), ed.view.get_grid(), taken, ed.view.get_map_rect(), ed.snap_on and not free)


static func drop(ed: SceneEditorView, p: Vector2, data: Dictionary, one := false, free := false) -> void:
	var what := plan(ed, p, data, one, free)
	if bool(what.get("ok", false)):
		(what["run"] as Callable).call()

# ================================================================ start points

static func draw_start_points(ed: SceneEditorView, ci: MapDrawNode) -> void:
	var sp: Array = ed.record().get("start_points", []) if ed.record().get("start_points") is Array else []
	if sp.is_empty():
		return
	var tid := ed.tool.id if ed.tool != null else ""
	var preview := tid in ["start", "lineup"]
	var skip := -1
	var hot := -1
	if ed.tool != null and ed.tool.has_method("dragged_start"):
		skip = int(ed.tool.call("dragged_start"))
	if ed.tool != null and ed.tool.has_method("hot_start"):
		hot = int(ed.tool.call("hot_start"))
	var level := MapLevels.active_id(ed.doc)
	var first := ed.figures.first_level()
	var cell := ed.view.get_cell_px()
	var k := ed.view.get_px_size() * UI.scale
	var party := SceneFigures.party(ed.figures.campaign_id(), ed.record().get("party_order", []) if ed.record().get("party_order") is Array else [])
	for i in sp.size():
		if i == skip or not (sp[i] is Dictionary) or not SceneFigures.on_level(sp[i], level, first):
			continue
		var p := Store.v2((sp[i] as Dictionary).get("pos", [0, 0]))
		var who := str((party[i] as Dictionary).get("name", "")) if preview and i < party.size() else ""
		draw_star(ci, p, cell, k, i + 1, i == hot, who)


## One star ★n (n inside); hot = hovered / grabbed; who = the character standing there (party preview).
static func draw_star(ci: CanvasItem, p: Vector2, cell: float, k: float, n: int, hot: bool = false, who: String = "") -> void:
	var r := maxf(cell * STAR_R, 9.0 * k)
	var pts := PackedVector2Array()
	for j in 10:
		var a := -PI / 2.0 + j * PI / 5.0
		pts.append(p + Vector2(cos(a), sin(a)) * (r if j % 2 == 0 else r * 0.48))
	var col := SeTool.COL_PC
	ci.draw_colored_polygon(pts, Color(col, 0.9 if hot else 0.75))
	var outline := pts.duplicate()
	outline.append(pts[0])
	ci.draw_polyline(outline, Color(0.05, 0.06, 0.07, 0.9), 1.6 * k, true)
	if hot:
		ci.draw_arc(p, r * 1.25, 0.0, TAU, 40, AppTheme.ACCENT, 2.0 * k, true)
	var font := ThemeDB.fallback_font
	var fs := UI.s(12)
	var txt := str(n)
	var ts := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	ci.draw_set_transform(p, 0.0, Vector2(k, k))
	ci.draw_string_outline(font, Vector2(-ts.x * 0.5, font.get_ascent(fs) - ts.y * 0.5), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UI.s(3), Color(0.05, 0.06, 0.07, 0.9))
	ci.draw_string(font, Vector2(-ts.x * 0.5, font.get_ascent(fs) - ts.y * 0.5), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	if not who.is_empty():
		var ws := font.get_string_size(who, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var at := Vector2(r / k + UI.s(4), -ws.y * 0.5)
		ci.draw_rect(Rect2(at - Vector2(UI.s(4), UI.s(1)), ws + Vector2(UI.s(8), UI.s(2))), Color(0.07, 0.075, 0.095, 0.85))
		ci.draw_string(font, at + Vector2(0, font.get_ascent(fs)), who, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(col, 1.0).lightened(0.3))
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
