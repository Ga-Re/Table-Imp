extends Node
## Reviewer (seven): German tour of all views; logs every visible-control text that is not a German
## catalog value. Run headless through tools/test.gd with DMC_WORKSPACE/settings.json = {"language":"de"}.
## Output lines: "I18N <class>\t<view>\t<owner script>\t<text>"   class = KEY (catalog key shown untranslated) | NOCAT
var failures := 0
var keys := {}
var values := {}
var seen := {}
var user_words := []

func _f(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _owner_script(n: Node) -> String:
	var p := n
	while p != null:
		var s: Script = p.get_script()
		if s != null and not s.resource_path.is_empty():
			return s.resource_path.trim_prefix("res://")
		p = p.get_parent()
	return "?"

func _check(text: String, view: String, n: Node, what: String) -> void:
	var t := text.strip_edges()
	if t.length() < 3 or seen.has(t):
		return
	var rx := RegEx.create_from_string("[A-Za-z]{3,}")
	if rx.search(t) == null:
		return
	seen[t] = true
	if values.has(t) and not (keys.has(t) and str(keys[t]) != t):
		return
	for w: String in user_words:
		if t.contains(w):
			return
	var cls := "NOCAT"
	if keys.has(t) and str(keys[t]) != t:
		cls = "KEY"
	print("I18N %s\t%s\t%s\t%s\t%s" % [cls, view, what, _owner_script(n), t.replace("\n", "\\n").left(160)])

func _scan(root: Node, view: String) -> void:
	for n: Node in RvSeven.all_nodes(root):
		if n is Control:
			_check((n as Control).tooltip_text, view, n, "tooltip")
		if n is Label:
			_check((n as Label).text, view, n, "Label")
		elif n is RichTextLabel:
			pass
		elif n is OptionButton:
			var ob := n as OptionButton
			for i in ob.item_count:
				_check(ob.get_item_text(i), view, n, "OptionItem")
				_check(ob.get_item_tooltip(i), view, n, "OptionTip")
		elif n is MenuButton:
			_check((n as MenuButton).text, view, n, "Button")
		elif n is Button:
			_check((n as Button).text, view, n, "Button")
		elif n is LineEdit:
			_check((n as LineEdit).placeholder_text, view, n, "placeholder")
		elif n is TextEdit:
			_check((n as TextEdit).placeholder_text, view, n, "placeholder")
		elif n is TabContainer:
			for i in (n as TabContainer).get_tab_count():
				_check((n as TabContainer).get_tab_title(i), view, n, "Tab")
		elif n is TabBar:
			for i in (n as TabBar).tab_count:
				_check((n as TabBar).get_tab_title(i), view, n, "Tab")
		elif n is ItemList:
			for i in (n as ItemList).item_count:
				_check((n as ItemList).get_item_text(i), view, n, "ItemList")
				_check((n as ItemList).get_item_tooltip(i), view, n, "ItemTip")
		elif n is PopupMenu:
			for i in (n as PopupMenu).item_count:
				_check((n as PopupMenu).get_item_text(i), view, n, "MenuItem")
				_check((n as PopupMenu).get_item_tooltip(i), view, n, "MenuTip")
		elif n is Tree:
			var it := (n as Tree).get_root()
			var stack := [it]
			while not stack.is_empty():
				var x: TreeItem = stack.pop_back()
				if x == null:
					continue
				for c in (n as Tree).columns:
					_check(x.get_text(c), view, n, "Tree")
					_check(x.get_tooltip_text(c), view, n, "TreeTip")
				for ch in x.get_children():
					stack.append(ch)
		if n is Window and n != get_tree().root:
			_check((n as Window).title, view, n, "WindowTitle")
		if n is AcceptDialog:
			_check((n as AcceptDialog).dialog_text, view, n, "DialogText")
			_check((n as AcceptDialog).ok_button_text, view, n, "DialogOK")

func run() -> void:
	print("RV language=", I18n.language)
	for m: String in I18n.MODULES:
		var path := "res://%s/i18n_de.gd" % m
		if not ResourceLoader.exists(path):
			continue
		var data: Dictionary = (load(path) as GDScript).get_script_constant_map().get("DATA")
		for k: Variant in data:
			keys[str(k)] = str(data[k])
			values[str(data[k])] = true
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _f(10)
	await Library.wait_idle()
	var seed_script: GDScript = load("res://tests/campaign_shot_seed.gd")
	var d: Dictionary = seed_script.call("seed_all")
	var n: Dictionary = Notes.create_note(str(d["campaign"]["id"]), "Zzuser Note", {"folder": "Zzuser/Dorf", "body": "# Zzuser\n\n- eins\n"})
	user_words = ["Zzuser"]
	# user data names from the seed + library: collect all names so they are not reported
	for it: Dictionary in Library.all_items():
		user_words.append(str(it.get("name", "@@@")))
	await _f(5)
	var sc: Dictionary = d["scenes"]["entrance"]
	var tour := [
		["dashboard", {}], ["campaigns", {"campaign_id": d["campaign"]["id"], "session_id": d["sessions"][1]["id"], "scene_id": sc["id"]}],
		["play", {"scene_id": sc["id"]}], ["map_editor", {"map_id": d["map_id"]}], ["asset_editor", {"new": true}],
		["library", {}], ["people", {"character_id": d["characters"][1]["id"]}], ["notes", {"note_id": n["id"]}],
		["compendium", {}], ["market", {}], ["market", {"tab": "downloads"}], ["settings", {}],
	]
	for step: Array in tour:
		App.navigate(step[0], step[1])
		await _f(30)
		_scan(get_tree().root, step[0])
	# map editor: every tool's option bar + inspector
	App.navigate("map_editor", {"map_id": d["map_id"]})
	await _f(10)
	var ed: Node = get_tree().root.find_child("MapEditor", true, false)
	if ed != null and ed.has_method("set_tool"):
		var tools: Variant = ed.get("TOOLS")
		var ids := []
		if tools is Array:
			for t: Variant in tools:
				if t is Dictionary and t.has("id"):
					ids.append(str(t["id"]))
		print("RV editor tools: ", ids)
		for tid: String in ids:
			ed.call("set_tool", tid)
			await _f(6)
			_scan(ed, "map_editor/tool:" + tid)
		ed.call("select_all")
		await _f(6)
		_scan(ed, "map_editor/select_all")
	print("RV done, texts=", seen.size())
