class_name LibExplorer
extends RefCounted


static func matches(rule_data: Dictionary) -> Array:
	if rule_data.has("recent"):
		return Library.organizer.recent()
	var f: Dictionary = rule_data.get("filter", {}).duplicate()
	var biome: String = rule_data.get("biome", "")
	if not biome.is_empty():
		var ids := []
		for b: Dictionary in LibBiomes.list_all():
			if b.id == biome:
				ids = LibBiomes.subset(b).ids
				ids.append_array(b.get("members", []))
		f.ids = ids
	return Array(Library.query_ids(f))


static func rule(host: Control, rail: Array, current: String, existing: Dictionary) -> void:
	var d := existing.duplicate(true) if not existing.is_empty() else {"id": Store.new_id(), "name": "", "key": current, "filter": {}}
	var title := UI.line_edit(I18n.t("Folder name"), d.name)
	var categories := []
	for r: Dictionary in rail:
		categories.append([I18n.t(r.label), r.key])
	var category := UI.option(categories, d.key)
	var collections := [[I18n.t("All collections"), ""]]
	for c in Library.collections():
		collections.append([c.name, c.id])
	var collection := UI.option(collections, d.filter.get("collection", ""))
	var choices := [[I18n.t("All biomes"), ""]]
	for b: Dictionary in LibBiomes.list_all():
		choices.append([b.name, b.id])
	var biome := UI.option(choices, d.get("biome", ""))
	var tag := UI.line_edit(I18n.t("Tag"), str(d.filter.get("tags", "")))
	var fav := UI.check(I18n.t("Show favorites only"), d.filter.get("favorite", false))
	var count := UI.muted("")
	var read := func() -> void:
		d.key = UI.option_value(category)
		d.name = title.text.strip_edges()
		d.biome = UI.option_value(biome)
		d.filter = {}
		for r: Dictionary in rail:
			if d.key == r.key:
				d.filter = r.filter.duplicate()
		if fav.button_pressed:
			d.filter.favorite = true
		if not tag.text.strip_edges().is_empty():
			d.filter.tags = tag.text.strip_edges()
		if UI.option_value(collection) != "":
			d.filter.collection = UI.option_value(collection)
	var box := UI.vbox([title, category, collection, biome, tag, fav, count])
	var win := UI.dialog(host, I18n.t("Smart folder"), box, func() -> void:
		read.call()
		Library.organizer.put("rules", d.id, d), I18n.t("Save"))
	App.workspace_leaving.connect(win.queue_free)
	var update := func(_v: Variant = null) -> void:
		read.call()
		count.text = I18n.t("Matches: %d") % matches(d).size()
		win.get_ok_button().disabled = d.name.is_empty()
	for option: OptionButton in [category, collection, biome]:
		option.item_selected.connect(update)
	title.text_changed.connect(update)
	tag.text_changed.connect(update)
	fav.toggled.connect(update)
	update.call()


static func assign(host: Node, ids: Array) -> void:
	var box := UI.vbox()
	var biomes := LibBiomes.list_all()
	if biomes.is_empty():
		LibBiomeEditor.edit(host, {"id": Store.new_id(), "name": "", "style": 0, "sources": {}, "variants": ids.filter(func(id: String) -> bool: return Library.folders.cat_of(id) == "surface"), "members": ids})
		return
	var actions := {}
	for b: Dictionary in biomes:
		var members: Array = b.get("members", []).duplicate()
		b.variants = b.get("variants", [])
		var assigned := ids.filter(func(id: String) -> bool: return members.has(id) or b.get("variants", []).has(id)).size()
		var cb := UI.check(b.name, assigned == ids.size())
		if assigned > 0 and assigned < ids.size():
			cb.text += " · %d/%d" % [assigned, ids.size()]
		cb.toggled.connect(func(on: bool) -> void:
			cb.text = b.name
			actions[b.id] = func() -> void:
				for id: String in ids:
					if Library.folders.cat_of(id) == "surface":
						if on and not b.variants.has(id):
							b.variants.append(id)
						elif not on:
							b.variants.erase(id)
					if on and not members.has(id):
						members.append(id)
					elif not on:
						members.erase(id)
				b.members = members
				if not LibBiomes.save(b):
					App.toast(I18n.t("Could not save biomes.")))
		box.add_child(cb)
	var win := UI.dialog(host, I18n.t("Assign biome"), UI.scroll(box), func() -> void:
		for action: Callable in actions.values():
			action.call(), I18n.t("Save"), 420, 290)
	App.workspace_leaving.connect(win.queue_free)


static func tile(host: Node, id: String) -> void:
	var canvas := Control.new()
	canvas.custom_minimum_size = UI.sv(380, 380)
	var state := {"n": 4, "texture": null}
	var grid := UI.check(I18n.t("Grid"), true, func(_v: bool) -> void: canvas.queue_redraw())
	var label := UI.label("4 × 4")
	var slider := UI.slider(1, 12, 1, 4, func(v: float) -> void:
		state.n = int(v)
		label.text = "%d × %d" % [v, v]
		canvas.queue_redraw())
	canvas.draw.connect(func() -> void:
		if state.texture == null:
			return
		var cell: float = minf(canvas.size.x, canvas.size.y) / state.n
		for i in state.n:
			for j in state.n:
				var rect := Rect2(Vector2(i, j) * cell, Vector2.ONE * cell)
				canvas.draw_texture_rect(state.texture, rect, false)
				if grid.button_pressed:
					canvas.draw_rect(rect, Color(0, 0, 0, 0.5), false))
	var box := UI.vbox([canvas, UI.hbox([label, UI.expand(slider, true, false), grid])])
	var win := UI.dialog(host, I18n.t("Tile preview"), box, Callable(), I18n.t("Close"), 430)
	App.workspace_leaving.connect(win.queue_free)
	var ref: WeakRef = weakref(canvas)           # the window may be closed before the picture arrives
	Library.request_texture(id, func(tex: Texture2D) -> void:
		var c := ref.get_ref() as Control
		if c != null:
			state.texture = tex
			c.queue_redraw(), 1024)


## Search saved references on demand, off the UI thread, without loading maps into the editor.
static func _references(paths: Dictionary, id: String) -> Array:
	var hits := []
	var needle := JSON.stringify(id)
	for path: String in paths:
		if FileAccess.file_exists(path) and FileAccess.get_file_as_string(path).contains(needle):
			hits.append(paths[path])
	return hits


static func usage(host: Node, id: String) -> void:
	var list := UI.vbox()
	var info := UI.muted(I18n.t("Checking saved references …"))
	var win := UI.dialog(host, I18n.t("Where used"), UI.vbox([info, UI.scroll(list)]), Callable(), I18n.t("Close"), 510, 350)
	App.workspace_leaving.connect(win.queue_free)
	var paths := {}
	for mid in Library.query_ids({"kind": "map"}):
		paths[Library.doc_path(mid)] = mid
	var scenes := []
	for c in Campaigns.list_campaigns():
		for s in Campaigns.list_sessions(c.id):
			if Library.organizer.tray(s.id).has({"id": id}):
				list.add_child(UI.button(c.name + " · " + s.title, "list", func() -> void:
					win.queue_free()
					App.navigate("library", {"tray_session": s.id, "tray_campaign": c.id}), "Flat"))
			for sc in Campaigns.list_scenes(c.id, s.id):
				scenes.append(sc)
				for file: String in ["state.json", "scene.json"]:
					paths[Campaigns.scene_dir(sc).path_join(file)] = sc.id
	for d: Dictionary in Library.organizer.records("sets").values():
		if d.items.any(func(m: Dictionary) -> bool: return m.id == id):
			list.add_child(UI.label(I18n.t("Encounter sets") + " · " + d.name))
	for b: Dictionary in LibBiomes.list_all():
		if b.get("members", []).has(id) or LibBiomes.subset(b).ids.has(id):
			list.add_child(UI.label(I18n.t("Texture biomes") + " · " + b.name))
	var hits: Array = await Store.run_async(_references.bind(paths, id))
	if not is_instance_valid(list):
		return
	for mid: String in hits:
		if Library.get_item(mid).get("kind") == "map":
			list.add_child(UI.button(Library.get_item(mid).name, "map", func() -> void:
				win.queue_free()
				App.navigate("map_editor", {"map_id": mid}), "Flat"))
	for sc: Dictionary in scenes:
		if sc.map_id == id or hits.has(sc.map_id) or hits.has(sc.id):
			list.add_child(UI.button(sc.title, "circle-play", func() -> void:
				win.queue_free()
				App.navigate("play", {"private_scene": sc.id}), "Flat"))
	info.text = I18n.t("Matches: %d") % list.get_child_count()
