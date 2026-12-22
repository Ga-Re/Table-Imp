class_name SeBestiary
extends VBoxContainer
## The bestiary in the scene editor (package P4, preview SeGegner "1 Type from the bestiary"): search, filter chips
## (challenge up to the party's level, creature type, environment), source (all | compendium | mine), the hits sorted by
## challenge rating; the chosen one shows a mini stat line and "View stat block". Rows can be dragged onto the map
## (dmc_enemy). Used by the Enemies tool and by "Set type …" of a "?" figure (pick_dialog()).
##
##   var b := SeBestiary.new(); b.setup({text, cr_max, type, env, source, ref}); b.picked.connect(func(ref): …)
##   b.state() -> {text, cr_on, type, env, source, ref}   (what to keep when the panel is rebuilt)
##   SeBestiary.records() -> Array[Dictionary]            EnemyDB.records() cached (refreshed on library / compendium changes)
## Node names: BestiarySearch, BestiaryCr, BestiaryType, BestiaryEnv, BestiarySource, BestiaryHits, BestiaryList,
## Beast_<ref>, BestiaryStats, ViewStatBlock.

signal picked(ref: String)

const SHOW_MAX := 40

static var _cache: Array[Dictionary] = []
static var _cache_ok := false
static var _hooked := false

var text := ""
var cr_on := false
var cr_max := 2.0
var type := ""
var env := ""
var source := "all"
var ref := ""
var _list: VBoxContainer
var _hits: Label
var _search: LineEdit


## EnemyDB.records() once (it scans every library creature and compendium monster); dropped when the library or the
## compendium changes.
static func records() -> Array[Dictionary]:
	if not _hooked:
		_hooked = true
		Library.changed.connect(invalidate)
		Library.item_changed.connect(func(_id: String) -> void: invalidate())
		Compendium.changed.connect(invalidate)
	if not _cache_ok:
		_cache = EnemyDB.records()
		_cache_ok = true
	return _cache


static func invalidate() -> void:
	_cache_ok = false


## opts: text, cr_on, cr_max, type, env, source, ref (all optional).
func setup(opts: Dictionary = {}) -> SeBestiary:
	text = str(opts.get("text", ""))
	cr_on = bool(opts.get("cr_on", false))
	cr_max = float(opts.get("cr_max", 2.0))
	type = str(opts.get("type", ""))
	env = str(opts.get("env", ""))
	source = str(opts.get("source", "all"))
	ref = str(opts.get("ref", ""))
	add_theme_constant_override("separation", UI.s(6))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_build()
	return self


func state() -> Dictionary:
	return {"text": text, "cr_on": cr_on, "cr_max": cr_max, "type": type, "env": env, "source": source, "ref": ref}


func _build() -> void:
	_search = UI.search_box(I18n.t("Search the bestiary …"), func(t: String) -> void:
		text = t
		fill())
	_search.name = "BestiarySearch"
	_search.text = text
	add_child(_search)
	var cr_chip := UI.chip(I18n.tf("CR 0–%s", [EncounterMath.normalize_cr(cr_max)]), cr_on, func(on: bool) -> void:
		cr_on = on
		fill())
	cr_chip.name = "BestiaryCr"
	cr_chip.tooltip_text = I18n.t("Only enemies up to this challenge rating (from the party's level)")
	var types: Array = [[I18n.t("All types"), ""]]
	for t: Array in EnemyDB.TYPES:
		types.append([I18n.t(str(t[1])), str(t[0])])
	var to := UI.option(types, type, func(v: Variant) -> void:
		type = str(v)
		fill())
	to.name = "BestiaryType"
	to.fit_to_longest_item = false
	to.custom_minimum_size.x = UI.s(110)
	to.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var envs: Array = [[I18n.t("Any environment"), ""]]
	for e: Array in EnemyDB.ENVIRONMENTS:
		envs.append([I18n.tf("Environment: %s", [I18n.t(str(e[1]))]), str(e[0])])
	var eo := UI.option(envs, env, func(v: Variant) -> void:
		env = str(v)
		fill())
	eo.name = "BestiaryEnv"
	eo.fit_to_longest_item = false
	eo.custom_minimum_size.x = UI.s(130)
	eo.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	eo.tooltip_text = I18n.t("Environments from the bestiary – compendium monsters have them only where you added them")
	add_child(UI.flow([cr_chip, to, eo], 6))
	var src_l := UI.label(I18n.t("Source"), "Small")
	src_l.add_theme_color_override("font_color", AppTheme.MUTED)
	var group := ButtonGroup.new()
	var seg := UI.hbox([], 2)
	for it: Array in [[I18n.t("All##source"), "all"], [I18n.t("Compendium"), "compendium"], [I18n.t("Mine##source"), "mine"]]:
		var b := Button.new()
		b.theme_type_variation = "Nav"
		b.text = str(it[0])
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = str(it[1]) == source
		b.focus_mode = Control.FOCUS_NONE
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.name = "Source_" + str(it[1])
		var v := str(it[1])
		b.pressed.connect(func() -> void:
			source = v
			fill())
		seg.add_child(b)
	var seg_p := UI.panel(UI.margin(seg, 0, 3, 3), "Inset")
	seg_p.name = "BestiarySource"
	_hits = UI.label("", "Small")
	_hits.name = "BestiaryHits"
	_hits.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hits.add_theme_color_override("font_color", AppTheme.FAINT)
	_hits.tooltip_text = I18n.t("sorted by challenge rating")
	src_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_hits.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(UI.flow([src_l, seg_p, _hits], 8))   # (wraps in a narrow panel: the smallest window)
	_list = UI.vbox([], 4)
	_list.name = "BestiaryList"
	add_child(_list)
	fill()


## The records the filters let through, sorted by challenge rating.
func filtered() -> Array[Dictionary]:
	var f := {"text": text, "source": source}
	if cr_on:
		f["cr_max"] = cr_max
	if not type.is_empty():
		f["types"] = [type]
	if not env.is_empty():
		f["envs"] = [env]
	var out := EnemyDB.filter(records(), f)
	EnemyDB.sort(out, "cr")
	return out


func fill() -> void:
	if _list == null:
		return
	UI.clear(_list)
	var recs := filtered()
	_hits.text = I18n.tf("%d hits", [recs.size()])
	if recs.is_empty():
		var n := UI.muted(I18n.t("No hits – loosen the filters.") if not records().is_empty() else I18n.t("Nothing to choose yet: enable a compendium source or make your own enemies in the compendium (Monsters)."), true)
		n.theme_type_variation = "Small"
		_list.add_child(n)
		return
	var shown := 0
	for r: Dictionary in recs:
		if shown >= SHOW_MAX and str(r["ref"]) != ref:
			continue
		_row(r)
		shown += 1
	if recs.size() > shown:
		var more := UI.muted(I18n.tf("%d more – search or filter to narrow them down.", [recs.size() - shown]), true)
		more.theme_type_variation = "Small"
		_list.add_child(more)


func _row(r: Dictionary) -> void:
	var on := str(r["ref"]) == ref
	var b := Button.new()
	b.name = "Beast_" + str(r["ref"]).replace(":", "_")
	b.theme_type_variation = "Nav"
	b.toggle_mode = true
	b.button_pressed = on
	b.focus_mode = Control.FOCUS_NONE
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.clip_text = true
	b.text = "%s%s" % [str(r["name"]), ("  · " + I18n.t("own##enemy")) if str(r["src"]) == "mine" else ""]
	b.tooltip_text = _sub(r)
	var rr := r
	b.pressed.connect(func() -> void: choose(str(rr["ref"])))
	b.set_drag_forwarding(func(_at: Vector2) -> Variant:
		var lbl := UI.label(str(rr["name"]), "")
		b.set_drag_preview(UI.panel(UI.margin(lbl, 0, 8, 4), "Overlay"))
		return EnemyDB.drag_data(rr), Callable(), Callable())
	var sub := UI.label(_sub(r), "Small")
	sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	sub.add_theme_color_override("font_color", AppTheme.MUTED)
	sub.clip_text = true
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tagc := SeTool.tag(SceneFigures.initials(str(r["name"])), SeTool.COL_ENEMY)
	var col := UI.vbox([b, sub], 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([tagc, col], 8)
	var box := UI.vbox([row], 4)
	if on:
		_details(box, r)
		var p := UI.panel(UI.margin(box, 0, 8, 6), "Inset")
		_list.add_child(p)
	else:
		_list.add_child(box)


func _sub(r: Dictionary) -> String:
	var parts := PackedStringArray()
	if not str(r.get("cr", "")).is_empty():
		parts.append(I18n.tf("CR %s", [str(r["cr"])]))
	if int(r.get("xp", 0)) > 0:
		parts.append(I18n.tf("%d XP", [int(r["xp"])]))
	var tt := EnemyDB.type_label(str(r["type"])) if not str(r.get("type", "")).is_empty() else str(r.get("type_text", ""))
	if not tt.is_empty():
		parts.append(tt)
	if not str(r.get("size", "")).is_empty() and str(r["size"]) != "Medium":
		parts.append(EnemyDB.size_label(str(r["size"])))
	return " · ".join(parts)


## The chosen record's mini stat line (AC · HP (dice) · speed), size · source and "View stat block".
func _details(box: VBoxContainer, r: Dictionary) -> void:
	var cdoc := EnemyDB.creature_doc(str(r["ref"]))
	var parts := PackedStringArray()
	parts.append(I18n.tf("AC %d", [Store.i(cdoc.get("ac", r.get("ac", 10)), 10)]))
	var hp := I18n.tf("HP %d", [Store.i(cdoc.get("hp", r.get("hp", 0)))])
	if not str(cdoc.get("hit_dice", "")).is_empty():
		hp += " (%s)" % str(cdoc["hit_dice"])
	parts.append(hp)
	if not str(cdoc.get("speed", "")).is_empty():
		parts.append(I18n.tf("Speed %s", [str(cdoc["speed"])]))
	var st := UI.label(" · ".join(parts), "")
	st.name = "BestiaryStats"
	st.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	st.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(st)
	# the preview's short lines: the creature's actions (names) and its environments
	var acts := PackedStringArray()
	for a: Variant in cdoc.get("actions", []) if cdoc.get("actions") is Array else []:
		if a is Dictionary and str((a as Dictionary).get("kind", "action")) == "action" and not str((a as Dictionary).get("name", "")).is_empty():
			acts.append(str((a as Dictionary)["name"]))
	if not acts.is_empty():
		_detail_line(box, I18n.tf("Attacks: %s", [", ".join(acts)]), "BestiaryAttacks")
	var envs := PackedStringArray()
	for e: Variant in r.get("envs", []) if r.get("envs") is Array else []:
		envs.append(EnemyDB.env_label(str(e)))
	if not envs.is_empty():
		_detail_line(box, I18n.tf("Environments: %s", [", ".join(envs)]), "BestiaryEnvs")
	var meta := PackedStringArray()
	if not str(r.get("size", "")).is_empty():
		meta.append(EnemyDB.size_label(str(r["size"])))
	meta.append(str(r.get("source_name", "")))
	var ml := UI.label(" · ".join(meta), "Small")
	ml.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	ml.add_theme_color_override("font_color", AppTheme.MUTED)
	box.add_child(ml)
	var nm := str(r["name"])
	var rf := str(r["ref"])
	var vb := UI.button(I18n.t("View stat block"), "scroll", func() -> void: SePropsBase.show_stat_block(self, nm, rf), "Flat")
	vb.name = "ViewStatBlock"
	vb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(vb)


func _detail_line(box: VBoxContainer, text: String, node_name: String) -> void:
	var l := UI.label(text, "Small")
	l.name = node_name
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", AppTheme.MUTED)
	box.add_child(l)


## Choose a type (the row opens with its stat line) and tell the owner.
func choose(r: String) -> void:
	ref = r
	fill()
	picked.emit(r)


## A dialog with the bestiary: on_pick(ref) when a type is chosen and confirmed ("Set type …" of a "?" figure).
static func pick_dialog(owner: Node, title: String, on_pick: Callable, opts: Dictionary = {}) -> AcceptDialog:
	var b := SeBestiary.new()
	b.setup(opts)
	b.custom_minimum_size = UI.sv(440, 420)
	var sc := UI.scroll(b)
	sc.custom_minimum_size = UI.sv(460, 440)
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var dlg := UI.dialog(owner, title, sc, func() -> void:
		if not b.ref.is_empty():
			on_pick.call(b.ref), I18n.t("Choose"), 500, 0)
	dlg.get_ok_button().disabled = b.ref.is_empty()
	b.picked.connect(func(_r: String) -> void: dlg.get_ok_button().disabled = false)
	return dlg
