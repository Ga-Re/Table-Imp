extends Node
## Own compendium entries (Compendium.own_save / own_delete, CompOwnEditor, the view's "Own entries" filter).
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/comp_own_test.gd

const Render := preload("res://compendium/compendium_render.gd")

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	await Library.wait_idle()
	eq(Compendium.own_save({"type": "spell", "name": " "}), "", "an entry without a name is refused")
	eq(Compendium.own_save({"type": "monster", "name": "X"}), "", "own monsters are the bestiary's")
	var data := CompOwnEditor.collect("spell", {"level": 3, "school": "Evocation", "casting_time": "", "concentration": true, "ritual": false, "classes": "Wizard, Sorcerer"})
	eq(data, {"level": 3, "school": "Evocation", "concentration": true, "classes": "Wizard, Sorcerer"}, "collect leaves out empty facts")
	var id := Compendium.own_save({"type": "spell", "name": "Star Lance", "system": "dnd5e-2024", "summary": "A lance of starlight", "data": data, "body_md": "Hurls **light**."})
	check(Compendium.is_own(id) and id.begins_with("own:spell:"), "id of an own entry")
	var row := Compendium.get_row(id)
	check(bool(row.get("own", false)) and str(row["source"]) == Compendium.OWN and float(row["num"]) == 3.0, "index row: own, level as number")
	check((row["tags"] as Array).has("level:3") and (row["tags"] as Array).has("school:evocation") and (row["tags"] as Array).has("class:wizard") and (row["tags"] as Array).has("concentration"), "facet tags")
	eq(Compendium.search("star lance").size(), 1, "found by search")
	eq(Compendium.search("", [], 0, {"source": Compendium.OWN}).size(), 1, "source filter Own entries")
	eq(Compendium.search("", ["spell"], 0, {"tags": ["level:3"]}).size(), 1, "quick filters see it")
	var e := Compendium.get_entry(id)
	check(bool(e.get("own", false)) and str(e["body_md"]) == "Hurls **light**.", "the entry")
	var md := Render.markdown(e, Compendium.get_source(Compendium.OWN))
	check(md.contains("Hurls **light**.") and md.contains("Wizard"), "renders like any entry")
	eq(Compendium.own_save({"id": id, "type": "spell", "name": "Star Spear", "data": data}), id, "a change keeps the id")
	eq(str(Compendium.get_row(id)["name"]), "Star Spear", "renamed")
	Compendium.reload()
	eq(str(Compendium.get_row(id).get("name", "")), "Star Spear", "survives a reload")
	var item := Compendium.own_save({"type": "magic_item", "name": "Moon Ring", "data": CompOwnEditor.collect("magic_item", {"rarity": "rare", "attunement": true})})
	check((Compendium.get_row(item)["tags"] as Array).has("rarity:rare") and (Compendium.get_row(item)["tags"] as Array).has("attunement"), "magic item tags")
	# ---- view
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.size = Vector2(1044, 680)
	add_child(view)
	await frames(3)
	check((view.get("_browse") as Control).visible and not (view.get("_first_run") as Control).visible, "own entries alone open the browser")
	view.call("open", {"entry_id": id})
	await frames(3)
	check((view.get("_subtitle") as Label).text.contains("Own entry"), "the entry is marked as own")
	var names: Array = []
	for b in (view.get("_actions") as Node).get_children():
		names.append((b as Button).text)
	check(names.has("Edit") and names.has("Delete"), "Edit and Delete are offered (%s)" % str(names))
	check((view.get("_art_bar") as CompArtBar).visible, "an own entry can get a picture")
	check((view.get("_own_btn") as Button).visible, "+ Own entry for spells")
	view.set("_source", Compendium.OWN)
	view.set("_type", "")
	view.call("_refresh_list")
	var tree := view.get("_tree") as Tree
	eq(tree.get_root().get_child_count(), 2, "Own entries: the spell and the ring (no own conditions here)")
	check(tree.get_root().get_child(0).get_text(1).begins_with("Own"), "rows read Own")
	# editor dialog
	var d := CompOwnEditor.open(self, "feat", {}, "", func(new_id: String) -> void: names.append(new_id))
	await frames(2)
	check(d.get_ok_button().disabled, "Save waits for a name")
	(d.find_child("Name", true, false) as LineEdit).text = "Iron Will"
	(d.find_child("Name", true, false) as LineEdit).text_changed.emit("Iron Will")
	(d.find_child("F_prerequisite", true, false) as LineEdit).text = "Level 4"
	check(not d.get_ok_button().disabled, "Save is ready")
	d.confirmed.emit()
	d.hide()
	await frames(2)
	var feat := str(names[-1])
	check(Compendium.is_own(feat) and str(Compendium.get_entry(feat)["data"].get("prerequisite", "")) == "Level 4", "the dialog saved the feat")
	Compendium.own_delete(item)
	check(Compendium.get_row(item).is_empty(), "deleted")
	view.queue_free()
	await frames(2)
	print("comp_own_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])
