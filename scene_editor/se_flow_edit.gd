class_name SeFlowEdit
extends RefCounted
## The flow operations of the scene editor (package P5): every change of a trigger ("when → then" card, SceneFlow) is ONE
## undoable step of the editor's history (SceneEditorView.edit_record) on the scene record's working copy
## (record.triggers, record.handouts). Text typed into the panel uses quiet edits (the panel keeps its focus) and merges
## rapid keystrokes into one step.
##
##   ops.add_trigger(when_type, opts{area_id, name}) -> id       a new card ("+ Trigger" quick chips)
##   ops.remove_trigger(id) / duplicate_trigger(id) -> id / move_trigger(id, dir)
##   ops.set_trigger(id, key, value, quiet := false)             name / mode / once / enabled
##   ops.add_condition(id, type, opts := {}) -> index / set_condition_type(id, i, type) / set_condition(id, i, key, v)
##   ops.remove_condition(id, i)
##   ops.add_effect(id, type, opts := {}) -> index / set_effect_type(id, i, type) / set_effect(id, i, key, v, quiet)
##   ops.remove_effect(id, i) / move_effect(id, i, dir)
##   ops.add_text_handout(title, body := "") -> handout id       a text handout of the scene (note of the campaign)
##   ops.names() -> SceneFlow.names_from(scene + record, composed map)

var ed: SceneEditorView


func _init(p_ed: SceneEditorView) -> void:
	ed = p_ed


func triggers() -> Array:
	var t: Variant = ed.record().get("triggers")
	return t if t is Array else []


func trigger(id: String) -> Dictionary:
	return SceneFlow.find(triggers(), id)


func index_of(id: String) -> int:
	var list := triggers()
	for i in list.size():
		if list[i] is Dictionary and str((list[i] as Dictionary).get("id", "")) == id:
			return i
	return -1


## The scene record merged over the scene document (handouts, playlist … as the editor shows them).
func scene_view() -> Dictionary:
	var sc: Dictionary = ed.scene.scene.duplicate() if ed.scene != null and ed.scene.active() else {}
	sc.merge(ed.record(), true)
	return sc


## Names for the descriptions and pickers (areas of every level, groups, lights, doors, map sound sources, handouts,
## library sounds the scene uses).
func names() -> Dictionary:
	return SceneFlow.names_from(scene_view(), ed.doc)


func handouts() -> Array:
	var h: Variant = scene_view().get("handouts")
	return h if h is Array else []

# ================================================================ triggers

## A sensible name for a new trigger: the area's name for "area entered", "Round 3", "Night begins" …
func default_name(when_type: String, opts: Dictionary = {}) -> String:
	match when_type:
		"enter_area":
			var aid := str(opts.get("area_id", ""))
			var an := str((names().get("areas", {}) as Dictionary).get(aid, ""))
			return I18n.tf("Enter “%s”", [an]) if not an.is_empty() else I18n.t("Area entered")
		"round":
			return I18n.tf("Round %d", [int(opts.get("round", 3))])
		"time":
			return I18n.t(str(SceneFlow.PHASE_BEGINS.get(str(opts.get("phase", "night")), "Time of day")))
		"manual":
			return I18n.t("New trigger")
	return I18n.t(str(SceneFlow.WHEN_LABELS.get(when_type, "New trigger")))


## A new trigger with one condition of `when_type` (opts: area_id, round, phase, name). Returns its id.
func add_trigger(when_type: String, opts: Dictionary = {}) -> String:
	var t := SceneFlow.new_trigger(str(opts.get("name", "")) if not str(opts.get("name", "")).is_empty() else default_name(when_type, opts), when_type)
	if not (t["when"] as Array).is_empty():
		var c: Dictionary = (t["when"] as Array)[0]
		for k: String in ["area_id", "round", "phase", "who"]:
			if opts.has(k) and c.has(k):
				c[k] = opts[k]
	ed.edit_record(I18n.t("New trigger"), func(r: Dictionary) -> void:
		if not (r.get("triggers") is Array):
			r["triggers"] = []
		(r["triggers"] as Array).append(t))
	return str(t["id"])


func remove_trigger(id: String) -> void:
	var i := index_of(id)
	if i < 0:
		return
	ed.edit_record(I18n.t("Delete trigger"), func(r: Dictionary) -> void: (r["triggers"] as Array).remove_at(i))


## A copy right after the original ("<name> (copy)"). Returns the new id.
func duplicate_trigger(id: String) -> String:
	var i := index_of(id)
	if i < 0:
		return ""
	var t: Dictionary = (triggers()[i] as Dictionary).duplicate(true)
	t["id"] = Store.new_id()
	t["name"] = I18n.tf("%s (copy)", [str(t.get("name", ""))])
	ed.edit_record(I18n.t("Duplicate trigger"), func(r: Dictionary) -> void: (r["triggers"] as Array).insert(i + 1, t))
	return str(t["id"])


## Move a trigger up (dir -1) or down (+1) in the list (= its number).
func move_trigger(id: String, dir: int) -> void:
	var i := index_of(id)
	var j := i + dir
	if i < 0 or j < 0 or j >= triggers().size():
		return
	ed.edit_record(I18n.t("Move trigger"), func(r: Dictionary) -> void:
		var list: Array = r["triggers"]
		var t: Variant = list[i]
		list.remove_at(i)
		list.insert(j, t))


## One field of a trigger: name, mode (auto | confirm | manual), once, enabled. quiet = typed in the panel (rapid
## keystrokes merge into one step; other changes are steps of their own).
func set_trigger(id: String, key: String, value: Variant, quiet: bool = false) -> void:
	_edit_trigger(id, I18n.t("Change trigger"), func(t: Dictionary) -> void: t[key] = value, "trig:%s:%s" % [id, key] if quiet else "", quiet)


func _edit_trigger(id: String, action: String, fn: Callable, merge_key: String = "", quiet: bool = false) -> void:
	var i := index_of(id)
	if i < 0:
		return
	var apply := func(r: Dictionary) -> void:
		var t: Variant = (r["triggers"] as Array)[i]
		if t is Dictionary:
			fn.call(t)
	if quiet:
		ed.edit_record_quiet(action, apply, merge_key)
	else:
		ed.edit_record(action, apply, merge_key)

# ================================================================ conditions ("when")

## Add a condition (an alternative: any one fires the trigger). Returns its index.
func add_condition(id: String, type: String, opts: Dictionary = {}) -> int:
	var t := trigger(id)
	if t.is_empty():
		return -1
	var c := SceneFlow.new_condition(type)
	for k: String in opts:
		c[k] = opts[k]
	var n := (t.get("when", []) as Array).size()
	_edit_trigger(id, I18n.t("Add condition"), func(d: Dictionary) -> void:
		if not (d.get("when") is Array):
			d["when"] = []
		(d["when"] as Array).append(c))
	return n


## Another kind of condition at index i (its settings start fresh; an area stays when both use one).
func set_condition_type(id: String, i: int, type: String) -> void:
	_edit_trigger(id, I18n.t("Change condition"), func(d: Dictionary) -> void:
		var list: Array = d.get("when", [])
		if i < 0 or i >= list.size():
			return
		var old: Dictionary = list[i] if list[i] is Dictionary else {}
		var c := SceneFlow.new_condition(type)
		if c.has("area_id") and old.has("area_id"):
			c["area_id"] = old["area_id"]
		list[i] = c)


func set_condition(id: String, i: int, key: String, value: Variant, quiet: bool = false) -> void:
	_edit_trigger(id, I18n.t("Change condition"), func(d: Dictionary) -> void:
		var list: Array = d.get("when", [])
		if i >= 0 and i < list.size() and list[i] is Dictionary:
			(list[i] as Dictionary)[key] = value, "cond:%s:%d:%s" % [id, i, key] if quiet else "", quiet)


func remove_condition(id: String, i: int) -> void:
	_edit_trigger(id, I18n.t("Remove condition"), func(d: Dictionary) -> void:
		var list: Array = d.get("when", [])
		if i >= 0 and i < list.size():
			list.remove_at(i))

# ================================================================ effects ("then")

## Add an effect (they run in order). opts preset its fields (e.g. {group_id}). Returns its index.
func add_effect(id: String, type: String, opts: Dictionary = {}) -> int:
	var t := trigger(id)
	if t.is_empty():
		return -1
	var fx := SceneFlow.new_effect(type)
	for k: String in opts:
		fx[k] = opts[k]
	var n := (t.get("then", []) as Array).size()
	_edit_trigger(id, I18n.t("Add effect"), func(d: Dictionary) -> void:
		if not (d.get("then") is Array):
			d["then"] = []
		(d["then"] as Array).append(fx))
	return n


func set_effect_type(id: String, i: int, type: String) -> void:
	_edit_trigger(id, I18n.t("Change effect"), func(d: Dictionary) -> void:
		var list: Array = d.get("then", [])
		if i >= 0 and i < list.size():
			list[i] = SceneFlow.new_effect(type))


func set_effect(id: String, i: int, key: String, value: Variant, quiet: bool = false) -> void:
	_edit_trigger(id, I18n.t("Change effect"), func(d: Dictionary) -> void:
		var list: Array = d.get("then", [])
		if i >= 0 and i < list.size() and list[i] is Dictionary:
			(list[i] as Dictionary)[key] = value, "fx:%s:%d:%s" % [id, i, key] if quiet else "", quiet)


## Several fields of one effect at once (one step): e.g. a sound effect switching from a library sound to a map sound
## source.
func set_effect_fields(id: String, i: int, fields: Dictionary) -> void:
	_edit_trigger(id, I18n.t("Change effect"), func(d: Dictionary) -> void:
		var list: Array = d.get("then", [])
		if i >= 0 and i < list.size() and list[i] is Dictionary:
			for k: String in fields:
				(list[i] as Dictionary)[k] = fields[k])


func remove_effect(id: String, i: int) -> void:
	_edit_trigger(id, I18n.t("Remove effect"), func(d: Dictionary) -> void:
		var list: Array = d.get("then", [])
		if i >= 0 and i < list.size():
			list.remove_at(i))


func move_effect(id: String, i: int, dir: int) -> void:
	_edit_trigger(id, I18n.t("Move effect"), func(d: Dictionary) -> void:
		var list: Array = d.get("then", [])
		var j := i + dir
		if i < 0 or j < 0 or i >= list.size() or j >= list.size():
			return
		var fx: Variant = list[i]
		list.remove_at(i)
		list.insert(j, fx))

# ================================================================ handouts

## A text handout of this scene (the trigger editor's "+ Text handout"): a player-visible note of the campaign (type
## "handout", bound to the scene) + the scene's handout pointing to it (one undo step for the handout entry; the note
## itself stays in the notes when it is undone). Returns the handout id ("" = no scene).
func add_text_handout(title: String, body: String = "") -> String:
	if ed.scene == null or not ed.scene.active():
		return ""
	var sc := ed.scene.scene
	var t := title.strip_edges() if not title.strip_edges().is_empty() else I18n.t("Handout")
	var note := Notes.create_note(str(sc.get("campaign_id", "")), t, {
		"type": "handout", "session": str(sc.get("session_id", "")), "scene": str(sc.get("id", "")), "body": body,
		"player_visible": true,
	})
	var h := Model.handout(t)
	h["note_id"] = str(note.get("id", ""))
	ed.edit_record(I18n.t("New text handout"), func(r: Dictionary) -> void:
		if not (r.get("handouts") is Array):
			r["handouts"] = []
		(r["handouts"] as Array).append(h))
	return str(h["id"])


## The note (markdown text) of a text handout ({} = an image handout / missing).
func handout_note(handout_id: String) -> Dictionary:
	for h: Variant in handouts():
		if h is Dictionary and str((h as Dictionary).get("id", "")) == handout_id:
			var nid := str((h as Dictionary).get("note_id", ""))
			return Notes.get_note(nid) if not nid.is_empty() and Notes.has_note(nid) else {}
	return {}
