class_name SeFigureCanvas
extends RefCounted
## The figures of a scene on the editor's map (package P4): drops (enemies from the bestiary / library creatures,
## NPCs, encounter figures that are not placed yet) and the start points (★n) drawn on the map — with the party
## preview (which character stands on which star) while the Start points or Line-up tool is active.
##
##   SeFigureCanvas.accepts(ed, data) -> bool          payloads: dmc_enemy {ref | creature_id | compendium_id,
##                                                     entry_id?}, dmc_npc {id}, library_item of kind creature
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


static func accepts(ed: SceneEditorView, data: Variant) -> bool:
	if ed.doc.is_empty() or not ed.scene.active() or not (data is Dictionary) or ed.view.is_player_preview():
		return false
	var d: Dictionary = data
	match str(d.get("type", "")):
		"dmc_npc":
			return not str(d.get("id", "")).is_empty()
		"dmc_enemy":
			return not str(d.get("entry_id", "")).is_empty() or not enemy_ref(d).is_empty()
		"library_item":
			return not enemy_ref(d).is_empty()
	return false


static func drop(ed: SceneEditorView, p: Vector2, data: Dictionary) -> void:
	match str(data.get("type", "")):
		"dmc_npc":
			var npc_tool: Variant = ed.tools.get("npc")
			if npc_tool != null and (npc_tool as Object).has_method("drop_npc"):
				npc_tool.call("drop_npc", str(data["id"]), p)
			else:
				ed.figures.place_npc(str(data["id"]), p)
		_:
			var eid := str(data.get("entry_id", ""))
			if not eid.is_empty() and not SceneFigures.find_entry(ed.record(), eid).is_empty():
				ed.figures.place_entry(eid, _snapped(ed, p, 1.0))
				return
			var ref := enemy_ref(data)
			var enemy_tool: Variant = ed.tools.get("enemy")
			if enemy_tool != null and (enemy_tool as Object).has_method("drop_enemy"):
				enemy_tool.call("drop_enemy", ref, p)
			else:
				ed.figures.place_enemies(ref, [_snapped(ed, p, 1.0)])


static func _snapped(ed: SceneEditorView, p: Vector2, size: float) -> Vector2:
	return ed.view.snap_center(p, size) if ed.snap_on else p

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
