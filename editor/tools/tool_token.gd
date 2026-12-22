extends EdTool
## Token (T): start tokens of the map. Sources: player characters (Campaigns), the party marker
## (a pure vision source for groups playing with physical minis), creatures from the library, or
## blank NPCs / monsters. Dragging a token moves it with live vision + fog, so walls, doors and
## lights can be tested right in the editor.

const SIZE_CELLS := {"Tiny": 0.5, "Small": 1.0, "Medium": 1.0, "Large": 2.0, "Huge": 3.0, "Gargantuan": 4.0}

var template: Dictionary = {}
## The pressed token while a drag runs. linking-fix: a drag goes through the editor's shared move (ed.begin_move /
## update_move / end_move) like the select and object tools — squads move along (D14), the drop rule rides / attaches /
## detaches (D15), a child locked by its parent stays (D13), ⌥drag duplicates (D11); one undo step.
var _drag_id := ""
var _press := Vector2.ZERO
var _cur := Vector2.ZERO
var _form: EdForm
var _head: Label
var _src: Label
var _rot: EdTokenRotate
var _tsize: EdTokenSize           # interact-fix (D4): corner handles = size + flip, as in the select tool and Play


func _init_tool() -> void:
	template = blank_template("npc")
	_rot = EdTokenRotate.new(ed)
	_tsize = EdTokenSize.new(ed)


## Template for a blank token of a kind (pc | marker | npc | monster).
static func blank_template(kind: String) -> Dictionary:
	var t := Model.token(I18n.t(str({"pc": "Hero", "marker": "Party", "npc": "NPC", "monster": "Enemy"}.get(kind, "Token"))))
	t.erase("id")
	t.erase("pos")
	t["kind"] = kind
	match kind:
		"marker":
			t["color"] = "#5b9dff"
		"npc":
			t["color"] = "#9aa1b0"
			t["disposition"] = "neutral"
			t["vision"]["enabled"] = false
		"monster":
			t["color"] = "#e5484d"
			t["disposition"] = "hostile"
			t["vision"]["enabled"] = false
	return t


## Template from a Campaigns character document.
static func character_template(c: Dictionary) -> Dictionary:
	var t := blank_template("pc")
	t["name"] = str(c.get("name", I18n.t("Hero")))
	t["character_id"] = str(c.get("id", ""))
	TokenArt.apply(t, TokenArt.of_character(c))   # token art (A3): token picture, else the portrait's round crop
	t["size"] = maxf(0.25, Store.f(c.get("token_size", 1.0), 1.0))
	t["vision"] = {"enabled": true, "range": Store.f(c.get("vision_range", 0.0)), "darkvision": Store.f(c.get("darkvision", 0.0))}
	var l: Variant = c.get("light", {})
	t["light"] = (l as Dictionary).duplicate(true) if l is Dictionary else {}
	t["hp"] = Store.i(c.get("hp", 0))
	t["hp_max"] = Store.i(c.get("hp_max", 0))
	t["ac"] = Store.i(c.get("ac", 0))
	var player: Dictionary = Campaigns.get_player(str(c.get("player_id", "")))
	if not player.is_empty():
		t["color"] = str(player.get("color", t["color"]))
	return t


## Template from a library creature item + its document.
static func creature_template(item: Dictionary, cdoc: Dictionary) -> Dictionary:
	var t := blank_template("monster")
	t["name"] = str(item.get("name", cdoc.get("name", I18n.t("Enemy"))))
	t["creature_id"] = str(item.get("id", ""))
	TokenArt.apply(t, TokenArt.of_doc(cdoc))   # token art (A3): the creature's token, else its portrait's round crop
	var sz := Store.f(cdoc.get("token_size", 0.0))
	t["size"] = sz if sz > 0.0 else float(SIZE_CELLS.get(str(cdoc.get("size", "Medium")), 1.0))
	t["hp"] = Store.i(cdoc.get("hp", 0))
	t["hp_max"] = Store.i(cdoc.get("hp", 0))
	t["ac"] = Store.i(cdoc.get("ac", 0))
	t["vision"] = {"enabled": false, "range": 0.0, "darkvision": Store.f(cdoc.get("darkvision", 0.0))}
	return t


func set_template(t: Dictionary) -> void:
	template = t
	ed.clear_selection()
	if ed.tool == self:
		ed.rebuild_options.call_deferred()
	ed.refresh_hint()


func hint() -> String:
	if _rot.is_active():
		return I18n.t("Turn the token – snaps in 15° steps (⇧: free) · ESC cancels")
	if _tsize.is_active():
		return I18n.t("Resize the token – half-cell steps (⇧: free) · drag past the centre to flip · ESC cancels")
	if not _drag_id.is_empty():
		var lp := ed.links.plan_text()
		return lp if not lp.is_empty() else I18n.t("Drag the token – vision and fog are computed live · ⇧ without snapping · ESC cancels")
	return I18n.t("Click to place “%s” · drag tokens to test vision and fog · ⌥drag duplicates · Del deletes · choose a template in the options") % str(template.get("name", I18n.t("Token")))


func accept_asset(item: Dictionary) -> bool:
	match str(item.get("kind", "")):
		"creature":
			set_template(creature_template(item, Library.load_doc(str(item.get("id", "")))))
			return true
		"image":
			var cur := ed.single("token")
			if not cur.is_empty():
				ed.edit(I18n.t("Change token image"), [{"kind": "token", "id": str(cur["id"])}], func(d: Dictionary) -> void: TokenArt.set_own(d, str(item.get("id", ""))))
			else:
				TokenArt.set_own(template, str(item.get("id", "")))   # token art (A3): a picture chosen by hand stays
				if _form != null and is_instance_valid(_form):
					_form.refresh()
			return true
	return false


func _make(p: Vector2) -> Dictionary:
	var t := Model.token(str(template.get("name", I18n.t("Token"))))
	for k: String in template:
		var v: Variant = template[k]
		t[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	t["pos"] = Store.arr(p)
	# wave 10 (assets): a token from a library picture gets the picture's defaults (hidden, locked, rotation, custom name)
	var aid := str(t.get("asset_id", ""))
	if str(t.get("character_id", "")).is_empty() and str(t.get("creature_id", "")).is_empty() and Library.has_item(aid):
		var item := Library.get_item(aid)
		var keep_hidden := bool(t.get("hidden", false))
		LibDefaults.apply_to(t, item, "token")
		t["hidden"] = bool(t["hidden"]) or keep_hidden
	# number repeated NPCs / monsters ("Goblin 2")
	if str(t["kind"]) in ["npc", "monster"]:
		var base := str(t["name"])
		var n := 0
		for o: Variant in ed.arr("token"):
			if o is Dictionary and (str(o.get("name", "")) == base or str(o.get("name", "")).begins_with(base + " ")):
				n += 1
		if n > 0:
			t["name"] = "%s %d" % [base, n + 1]
	return t


## Place a token from the template at a map position (snapped to the cell footprint by the
## caller). Returns its id.
func place_at(p: Vector2) -> String:
	if not str(template.get("character_id", "")).is_empty():
		for o: Variant in ed.arr("token"):
			if o is Dictionary and str(o.get("character_id", "")) == str(template["character_id"]):
				App.toast(I18n.t("%s is already on the map – token moved.") % str(o.get("name", I18n.t("The character"))))
				ed.edit(I18n.t("Move token"), [{"kind": "token", "id": str(o["id"])}], func(d: Dictionary) -> void: d["pos"] = Store.arr(p))
				ed.select([{"kind": "token", "id": str(o["id"])}])
				return str(o["id"])
	var t := _make(p)
	ed.add_items(I18n.t("Place token"), [{"kind": "token", "item": t}])
	return str(t["id"])


func _snap(p: Vector2, m: Dictionary, size: float) -> Vector2:
	if not ed.snap_on or mod(m, "shift"):
		return p
	return view.snap_center(p, size)


func on_press(p: Vector2, m: Dictionary) -> void:
	_press = p
	if _rot.press(p) or _tsize.press(p):
		ed.refresh_hint()
		return
	var id := view.token_at(p)
	if not id.is_empty():
		var t := ed.find("token", id)
		if mod(m, "shift"):
			ed.select([{"kind": "token", "id": id}], true)
			return
		if not ed.is_selected("token", id):
			ed.select([{"kind": "token", "id": id}])
		if mod(m, "double"):
			ed.focus_inspector()
			return
		if ed.is_locked("token", t):   # own lock, a parent that passes its lock on (D13), a locked layer
			return
		if ed.begin_move(p, mod(m, "alt")):   # ⌥drag = duplicate (D11)
			_drag_id = id
		return
	place_at(_snap(p, m, Store.f(template.get("size", 1.0), 1.0)))


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = p
	if _rot.is_active():
		_rot.drag(p, m)
		return
	if _tsize.is_active():
		_tsize.drag(p, m)
		return
	if _drag_id.is_empty():
		redraw()
		return
	var was := ed.move_started()
	ed.update_move(p, m)   # doc + node + vision + fog (MapView), squad members + the link feedback
	if ed.move_started() and not was:
		ed.fog_vision_touched = true
		ed.refresh_hint()
	redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _rot.is_active():
		_rot.release()
		ed.refresh_hint()
		return
	if _tsize.is_active():
		_tsize.release()
		ed.refresh_hint()
		return
	if _drag_id.is_empty():
		return
	_drag_id = ""
	ed.end_move(true)   # + D15 drop rule in the same undo step
	ed.refresh_hint()


func cancel() -> bool:
	if _rot.cancel() or _tsize.cancel():
		ed.refresh_hint()
		return true
	if not _drag_id.is_empty():
		_drag_id = ""
		ed.end_move(false)   # an ⌥drag copy goes again
		ed.refresh_hint()
		return true
	return false


## R / ⇧R turns the selected tokens by 90°.
func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if e.keycode == KEY_R and not mod(m, "cmd") and not e.echo:
		var toks := ed.selected_tokens()
		if not toks.is_empty():
			ed.rotate_tokens(toks, -90.0 if mod(m, "shift") else 90.0)
			return true
	return false


## ⇧ + wheel turns the selected tokens by 15°.
func on_wheel(dir: int, m: Dictionary) -> bool:
	var toks := ed.selected_tokens()
	if toks.is_empty() or not mod(m, "shift"):
		return false
	ed.rotate_tokens(toks, 15.0 * dir, true, "wheel-rotate")
	return true


func draw(ci: MapDrawNode) -> void:
	if _drag_id.is_empty():
		_rot.draw(ci)
		if not _rot.is_active():
			_tsize.draw(ci)
	if not _drag_id.is_empty() or view.is_player_preview():
		return
	if view.token_at(_cur).is_empty():
		var size := Store.f(template.get("size", 1.0), 1.0)
		var c := view.snap_center(_cur, size) if ed.snap_on else _cur
		ci.draw_arc(c, size * cell() * 0.5, 0.0, TAU, 48, Color(Store.color(template.get("color", "#e0a84a")), 0.8), 1.6 * px(), true)

# ---------------------------------------------------------------- options

func on_selection_changed() -> void:
	_refresh()


func on_doc_changed() -> void:
	_refresh()


func _refresh() -> void:
	if _form != null and is_instance_valid(_form):
		_form.refresh()
		_head.text = (I18n.t("Selected token") if not ed.single("token").is_empty() else I18n.t("New token")).to_upper()
	if _src != null and is_instance_valid(_src):
		_src.text = I18n.t("Template: %s") % str(template.get("name", I18n.t("Token")))


func build_options(box: VBoxContainer) -> void:
	opt_title(box, I18n.t("Template"))
	box.add_child(UI.flow([
		UI.button(I18n.t("Party marker"), "users", func() -> void: set_template(blank_template("marker")), "Chip", I18n.t("One vision source for the whole party – ideal when playing with real miniatures")),
		UI.button(I18n.t("NPC"), "user", func() -> void: set_template(blank_template("npc")), "Chip"),
		UI.button(I18n.t("Enemy"), "skull", func() -> void: set_template(blank_template("monster")), "Chip"),
		UI.button(I18n.t("Creature from library …"), "library", func() -> void:
			AssetPicker.pick(ed, {"kind": "creature"}, func(item: Dictionary) -> void:
				if not item.is_empty():
					accept_asset(item), I18n.t("Choose a creature")), "Chip"),
	], 4))
	var chars := Campaigns.list_characters()
	if chars.is_empty():
		opt_note(box, I18n.t("No player characters yet (add them on the campaign's Party tab). Until then a party marker reveals the fog."))
	else:
		var flow := UI.flow([], 4)
		for c in chars:
			if str(c.get("status", "active")) != "active":
				continue
			var cd: Dictionary = c
			var b := UI.button(str(c.get("name", I18n.t("Hero"))), "", func() -> void: set_template(character_template(cd)), "Chip", I18n.t("Player character as a start token"))
			b.icon = UI.disc_texture(UI.s(12), Store.color(Campaigns.get_player(str(c.get("player_id", ""))).get("color", "#e0a84a")))
			flow.add_child(b)
		if chars.size() > 1:
			flow.add_child(UI.button(I18n.t("Place all"), "users", place_party, "Chip", I18n.t("Place all active characters side by side in the centre of the view")))
		box.add_child(flow)
	_src = UI.label("", "Small")
	box.add_child(_src)
	_form = bound_form("token", template, I18n.t("Change token"))
	own_picture_setter(_form)
	_head = _form.title(I18n.t("New token"))
	EdForms.token(_form, false)
	EdForms.token_light(_form)
	box.add_child(_form)
	opt_note(box, I18n.t("Drag tokens: the vision of the player characters and the fog are computed live. Areas explored this way are not saved – only what is revealed manually (fog tool) is part of the initial state."))
	_refresh()


## Token art (A3 gate): the form's "Image" is a picture chosen by hand (TokenArt.set_own: art_own on a token with a
## source) — on the selected token and on the template — so re-resolving on load / live does not replace it.
func own_picture_setter(f: EdForm) -> void:
	var base: Callable = f.setter
	f.setter = func(path: String, value: Variant) -> void:
		if path != "asset_id":
			base.call(path, value)
			return
		var aid := str(value)
		var it := ed.single("token")
		if not it.is_empty():
			ed.edit(I18n.t("Change token"), [{"kind": "token", "id": str(it["id"])}], func(d: Dictionary) -> void:
				TokenArt.set_own(d, aid), "token:asset_id")
		TokenArt.set_own(template, aid)
		redraw()


## Place all active characters in a row around the view center.
func place_party() -> void:
	var chars: Array = Campaigns.list_characters().filter(func(c: Dictionary) -> bool: return str(c.get("status", "active")) == "active")
	if chars.is_empty():
		return
	var start := view.get_center() - Vector2((chars.size() - 1) * 0.5 * cell(), 0)
	var keep := template
	ed.hist.begin(I18n.t("Place party"))
	var placed: Array = []
	for i in chars.size():
		template = character_template(chars[i])
		var exists := false
		for o: Variant in ed.arr("token"):
			if o is Dictionary and str(o.get("character_id", "")) == str(template["character_id"]):
				exists = true
		if exists:
			continue
		var t := _make(view.snap_center(start + Vector2(i * cell(), 0), Store.f(template.get("size", 1.0), 1.0)))
		ed.add_items(I18n.t("Place party"), [{"kind": "token", "item": t}], false)
		placed.append({"kind": "token", "id": str(t["id"])})
	ed.hist.commit()
	template = keep
	if placed.is_empty():
		App.toast(I18n.t("All characters are already on the map."))
	else:
		ed.select(placed)
