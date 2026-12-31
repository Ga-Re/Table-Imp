class_name PlayRecentFigures
extends RefCounted
## Creatures and NPCs that were put on a map last, for the panel "Tokens" (31 Dec 2026): a row of faces to drag onto the
## map or to click (hidden, in the middle of the GM view, like "Place"). Kept per workspace.

const KEY := "play_recent_figures"
const MOST := 12
const FACE := 34.0


static func list() -> Array:
	var out: Array = []
	for e: Variant in App.get_setting(KEY, []):
		if e is Dictionary and _there(e):
			out.append(e)
	return out


## What was deleted meanwhile is no longer offered.
static func _there(e: Dictionary) -> bool:
	if str(e.get("npc", "")) != "":
		return not NpcStore.get_npc(str(e["npc"])).is_empty()
	return str(e.get("creature_id", "")).is_empty() or Library.has_item(str(e["creature_id"]))


static func _key(e: Dictionary) -> String:
	for k: String in ["npc", "creature_id", "compendium_id", "name"]:
		if not str(e.get(k, "")).is_empty():
			return k + ":" + str(e[k])
	return ""


static func note_entry(entry: Dictionary) -> void:
	var e := entry.duplicate(true)
	e.erase("id")
	e.erase("group_id")
	e["count"] = 1
	_note(e)


static func note_npc(npc: Dictionary) -> void:
	_note({"npc": str(npc["id"]), "name": str(npc["name"])})


static func _note(e: Dictionary) -> void:
	var was: Array = App.get_setting(KEY, [])
	if not was.is_empty() and was[0] == e:
		return
	var key := _key(e)
	var all: Array = was.filter(func(x: Variant) -> bool: return x is Dictionary and _key(x) != key)
	all.push_front(e)
	App.set_setting(KEY, all.slice(0, MOST))


static func drag_data(e: Dictionary) -> Dictionary:
	return {"type": "dmc_npc", "id": str(e["npc"]), "name": str(e["name"])} if e.has("npc") else DragData.entry(e.duplicate(true))


## The row of faces, null = nothing was placed yet.
static func row() -> Control:
	var all := list()
	if all.is_empty():
		return null
	var faces := UI.flow([], 4)
	for e: Dictionary in all:
		faces.add_child(_face(e))
	var title := UI.muted(I18n.t("Recently placed"))
	title.theme_type_variation = "Small"
	var box := UI.vbox([title, faces], 4)
	box.name = "RecentFigures"
	return box


static func _face(e: Dictionary) -> Control:
	var src := {"name": str(e["name"]), "disposition": "hostile", "kind": "monster"}
	if e.has("npc"):
		src = WikiDrop.npc_token(NpcStore.get_npc(str(e["npc"])))
	else:
		TokenArt.apply(src, TokenArt.of_ref(CombatStart.creature_ref(e)))
	var b := FigureFace.of(src, FACE)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = "%s\n%s" % [e["name"], I18n.t("Drag onto the map · click: hidden in the middle")]
	b.set_drag_forwarding(func(_at: Vector2) -> Variant:
		b.set_meta("dragged", true)
		DragCard.put(b, str(e["name"]), "user" if e.has("npc") else "skull")
		return drag_data(e), Callable(), Callable())
	b.gui_input.connect(func(ev: InputEvent) -> void:
		var mb := ev as InputEventMouseButton
		if mb == null or mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			b.set_meta("dragged", false)
		elif not bool(b.get_meta("dragged", false)) and Rect2(Vector2.ZERO, b.size).has_point(mb.position):
			place(e))
	return b


static func place(e: Dictionary) -> void:
	if not Play.has_map():
		return
	var at := Play.get_view().get_center()
	if e.has("npc"):
		WikiDrop.play_drop(drag_data(e), at)
	else:
		Play.spawn_entry(e, true, false, at, true)
	App.toast(I18n.t("%s placed hidden at the center of the map.") % str(e["name"]), "success")
