class_name AtlasPlacePicker
extends RefCounted
## Dialog "Where does this scene happen?": click a place on the map, or the empty map for a new one.


static func open(owner: Node, scene: Dictionary, done: Callable) -> AcceptDialog:
	var cid := str(scene["campaign_id"])
	var maps := Atlas.maps(cid)
	if maps.is_empty():
		AssetPicker.pick_map(owner, func(it: Dictionary) -> void:
			if not it.is_empty():
				Atlas.add_map(cid, str(it["id"]))
				if is_instance_valid(owner):
					open(owner, scene, done), I18n.t("Choose world map"))
		return null
	var canvas := AtlasCanvas.new()
	canvas.custom_minimum_size = UI.sv(760, 460)
	canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var text := UI.label("")
	text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	text.clip_text = true
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cur := Atlas.get_place(cid, str(scene.get("place_id", "")))
	var opt := UI.option(maps.map(func(m: Dictionary) -> Array: return [str(m["name"]), str(m["id"])]), str(cur.get("map_id", maps[0]["id"])))
	opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var sync := func(_id: String = "") -> void:
		var where := Atlas.place_path(cid, canvas.selected)
		text.text = where if not where.is_empty() else I18n.t("Click a place, or double-click the map for a new one.")
	opt.item_selected.connect(func(_i: int) -> void:
		canvas.show_map(cid, str(UI.option_value(opt)))
		sync.call())
	canvas.place_clicked.connect(sync)
	canvas.place_moved.connect(func(id: String, pos: Vector2) -> void: Atlas.move_place(cid, id, pos))
	canvas.party_moved.connect(func(pos: Vector2) -> void: Atlas.move_party(cid, canvas.map_id, pos))
	canvas.place_activated.connect(func(id: String) -> void:
		var sub := str(Atlas.get_place(cid, id)["submap_id"])
		if not sub.is_empty():
			UI.option_select(opt, sub)
			canvas.show_map(cid, sub)
			sync.call())
	canvas.empty_activated.connect(func(pos: Vector2) -> void:
		UI.prompt(canvas, I18n.t("New place"), I18n.t("Name"), str(scene.get("title", "")), func(t: String) -> void:
			canvas.selected = str(Atlas.add_place(cid, canvas.map_id, pos, t)["id"])
			sync.call()))
	canvas.show_map(cid, str(UI.option_value(opt)))
	canvas.selected = str(cur.get("id", ""))
	sync.call()
	return UI.dialog(owner, I18n.t("Where does “%s” happen?") % str(scene.get("title", "")), UI.vbox([UI.hbox([opt, text], 10), canvas], 8), func() -> void:
		Atlas.set_scene_place(scene, canvas.selected)
		done.call(), I18n.t("Choose"), 800, 560)
