class_name SePropsBase
extends VBoxContainer
## Base of a properties panel of the scene editor's Select tool (scene_editor/props/, built by SeProps.build). Holds the
## item it shows ({kind, id}), the forms to refresh when the document changes, and helpers shared by the panels:
##
##   item() -> Dictionary                  the shown item (live document entry; {} when it is gone)
##   form() -> EdForm                      a form bound to the item: every edit is ONE undoable step (merged while
##                                         typing); virtual paths: "__visible" (= not hidden), "__attitude" (scene
##                                         attitude + disposition), "__player_name", "__art" (the figure's own picture:
##                                         asset_id + art_own, TokenArt.set_own)
##   picture_rows(f, use_text)             "Picture" (own picture) + "Use the type's picture" (shown while art_own)
##   fold(f, title, tag)                   a foldable section of the form, header in small capitals + a muted tag
##   ro_row(box, label, value)             a read-only value with a lock (map items, wiki values)
##   actions(box, [Button])                the footer buttons
##   refresh()                             re-read every form / custom row (called on document changes)

var ed: SceneEditorView
var kind := ""
var id := ""
var _forms: Array[EdForm] = []
var _refreshers: Array[Callable] = []


func setup(p_ed: SceneEditorView, p_kind: String, p_id: String) -> SePropsBase:
	ed = p_ed
	kind = p_kind
	id = p_id
	add_theme_constant_override("separation", UI.s(10))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	build()
	SeTool.fit_narrow(self)   # long choices ("As in the wiki (Friendly)", group names) never widen the panel
	return self


## Subclasses build their content here.
func build() -> void:
	pass


func item() -> Dictionary:
	return ed.find(kind, id) if not id.is_empty() else {}


func refresh() -> void:
	for f in _forms:
		if is_instance_valid(f):
			f.refresh()
	for r in _refreshers:
		r.call()


## Attitude keys → disposition of the token ("" = as in the wiki).
static func disposition_of(attitude: String) -> String:
	match attitude:
		"friendly":
			return "friendly"
		"hostile":
			return "hostile"
	return "neutral"


## A form bound to the item (undoable edits; rapid edits of one field merge into one step).
func form() -> EdForm:
	var f := EdForm.new()
	f.label_width = 96.0   # (P8: fits the smallest window's panel)
	var k := kind
	var iid := id
	f.getter = func(path: String) -> Variant:
		var it := ed.find(k, iid)
		match path:
			"__visible":
				return not bool(it.get("hidden", false))
			"__attitude":
				return str(it.get("attitude", ""))
			"__art":
				return str(it.get("asset_id", ""))
		return EdForm.get_value(it, path)
	f.setter = func(path: String, value: Variant) -> void:
		if path == "group_id" and k == "token" and ed.figures != null:
			ed.figures.set_group([iid], str(value))   # package P4: the encounter follows (one step)
			return
		var apply := func(d: Dictionary) -> void: apply_path(d, path, value)
		ed.edit(I18n.tf("Change %s", [EdOps.kind_inline(k)]), [{"kind": k, "id": iid}], apply, "se:%s:%s:%s" % [k, iid, path])
	_forms.append(f)
	return f


## Write `value` at `path` of a token / item (the virtual paths of form()).
static func apply_path(d: Dictionary, path: String, value: Variant) -> void:
	match path:
		"__visible":
			d["hidden"] = not bool(value)
		"__attitude":
			d["attitude"] = str(value)
			var wiki := ""
			if not str(d.get("npc_id", "")).is_empty():
				wiki = str(NpcStore.get_npc(str(d["npc_id"])).get("attitude", ""))
			d["disposition"] = disposition_of(str(value) if not str(value).is_empty() else wiki)
		"__art":
			TokenArt.set_own(d, str(value))   # token art (A3): chosen for this figure — its source's art no longer replaces it
		_:
			EdForm.set_value(d, path, value.duplicate(true) if (value is Array or value is Dictionary) else value)


## Token art (A3): the figure's "Picture" row — a picture chosen here belongs to this figure (art_own: "Set type" and art
## changes of its type / NPC / character leave it alone) — and a button that gives the figure its source's picture again
## (shown while the figure has its own picture). use_text: "Use the type's picture" / "… the NPC's …" / "… the character's …".
func picture_rows(f: EdForm, use_text: String) -> void:
	f.asset(I18n.t("Picture"), "__art", {"kind": "image", "category": ["token", "portrait"]}, I18n.t("Choose a token image"))
	var b := UI.button(use_text, "rotate-ccw", func() -> void: use_source_picture(use_text), "Flat")
	b.name = "UseSourcePicture"
	b.tooltip_text = I18n.t("The figure shows the picture of its source again and follows its changes.")
	var sync := func() -> void:
		if is_instance_valid(b):
			b.visible = own_picture()
	custom(f, "", b, sync)
	sync.call()


## Does the figure have a picture of its own (art_own) and a source to go back to? (A "?" figure keeps its own
## picture until it gets a type; the button would do nothing visible before that.)
func own_picture() -> bool:
	var it := item()
	return bool(it.get("art_own", false)) and not str(TokenArt.source_of(it)["kind"]).is_empty()


## The figure takes its source's picture again (one undo step).
func use_source_picture(action: String = "") -> void:
	if not own_picture():
		return
	ed.edit(action if not action.is_empty() else I18n.t("Use the type's picture"), [{"kind": kind, "id": id}], func(d: Dictionary) -> void:
		TokenArt.use_source(d))


## A foldable section (open state kept per title): header "TITLE · tag".
func fold(f: EdForm, title: String, tag: String = "", expanded: bool = true) -> void:
	var text := title.to_upper() + (("   ·  " + tag) if not tag.is_empty() else "")
	f.begin_fold(text, expanded, "se_props:" + title)


## A custom row inside a form with its own refresh.
func custom(f: EdForm, text: String, control: Control, on_refresh: Callable = Callable()) -> Control:
	var r: Control = f.row(text, control) if not text.is_empty() else f.add(control)
	if on_refresh.is_valid():
		_refreshers.append(on_refresh)
	return r


## Option row of the scene's groups (+ "No group") bound to token.group_id.
func group_row(f: EdForm) -> OptionButton:
	var items: Array = [[I18n.t("— no group —"), ""]]
	for g: Variant in ed.record().get("groups", []):
		if g is Dictionary:
			items.append([str((g as Dictionary).get("name", "")), str((g as Dictionary).get("id", ""))])
	var o := f.option(I18n.t("Group##noun"), "group_id", items)
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return o


## A read-only value with a lock icon.
static func ro_row(box: Control, label: String, value: String, label_w: float = 110.0) -> HBoxContainer:
	var v := UI.label(value, "")
	v.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	v.add_theme_color_override("font_color", AppTheme.MUTED)
	v.clip_text = true
	v.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lk := UI.icon_rect("lock", 12, AppTheme.FAINT)
	lk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var r := UI.form_row(label, UI.hbox([v, lk], 6), label_w)
	box.add_child(r)
	return r


## Footer buttons (wrap).
static func actions(box: Control, buttons: Array) -> HFlowContainer:
	var fl := UI.flow(buttons, 6)
	fl.name = "PropsActions"
	box.add_child(UI.sep())
	box.add_child(fl)
	return fl


## "Remove from the scene" (the scene's own items).
func remove_button() -> Button:
	var b := UI.button(I18n.t("Remove from the scene"), "trash-2", func() -> void: ed.remove_items(I18n.t("Remove from the scene"), [{"kind": kind, "id": id}]), "Danger")
	b.name = "RemoveFromScene"
	return b


func duplicate_button() -> Button:
	var b := UI.button(I18n.t("Duplicate"), "copy", func() -> void:
		ed.select([{"kind": kind, "id": id}])
		ed.duplicate_selection(), "", "⌘D")
	b.name = "DuplicateItem"
	return b


## "Cell 24 · 13" (+ level on multi-level maps) of the item's position.
func cell_text() -> String:
	var it := item()
	var p := Store.v2(it.get("pos", [0, 0]))
	var c := MapGeo.cell_of(p, ed.doc.get("grid", {}))
	var t := I18n.tf("Cell %d · %d", [c.x, c.y])
	if MapLevels.is_multi(ed.doc):
		t += " · " + MapLevels.level_name(ed.doc, MapLevels.active_id(ed.doc))
	return t


## A muted explanation line.
static func note(box: Control, text: String) -> Label:
	var l := UI.muted(KeyMap.fit("scene_editor", text), true)
	l.theme_type_variation = "Small"
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(l)
	return l


## The stat block window of an EnemyDB ref ("lib:<creature id>" | "cmp:<compendium id>"; PlayPanel.show_creature).
static func show_stat_block(owner: Node, title: String, ref: String) -> void:
	if ref.is_empty() or App.is_headless():
		return
	var cid := EnemyDB.ref_id(ref) if EnemyDB.ref_src(ref) == "mine" else ""
	var cmp := EnemyDB.ref_id(ref) if EnemyDB.ref_src(ref) == "compendium" else ""
	PlayPanel.show_creature(owner, title, cid, cmp, "")


## The EnemyDB ref of a token ("" = no type): creature_id → "lib:", compendium_id → "cmp:".
static func token_ref(t: Dictionary) -> String:
	if not str(t.get("creature_id", "")).is_empty():
		return "lib:" + str(t["creature_id"])
	if not str(t.get("compendium_id", "")).is_empty():
		return "cmp:" + str(t["compendium_id"])
	return ""


## Give a token (in place) the type `ref` from the bestiary: name (unless renamed), links, HP / AC, picture (TokenArt;
## kept when it was chosen for this figure: art_own), size; a "?" figure stops being unknown. Returns false when the ref
## is unknown.
static func apply_type(t: Dictionary, ref: String) -> bool:
	if ref.is_empty() or EnemyDB.record(ref).is_empty():
		return false
	# review fix D: a picture the old type / no type did not give (hand-picked before art_own existed) is the figure's own
	TokenArt.claim_own(t)
	var e := EnemyDB.encounter_entry(ref, 1)
	var doc := EnemyDB.creature_doc(ref)
	var old_unknown := bool(t.get("unknown", false))
	t["creature_id"] = str(e.get("creature_id", ""))
	t["compendium_id"] = str(e.get("compendium_id", ""))
	if old_unknown or str(t.get("name", "")).strip_edges().is_empty() or str(t.get("name", "")) == "?":
		t["name"] = str(e.get("name", ""))
	t["hp"] = Store.i(e.get("hp", 10))
	t["hp_max"] = Store.i(e.get("hp", 10))
	t["ac"] = Store.i(e.get("ac", 10))
	t["kind"] = "monster"
	if str(t.get("disposition", "")).is_empty() or old_unknown:
		t["disposition"] = "hostile"
	TokenArt.apply(t, TokenArt.of_ref(ref))   # token art (A3): a picture chosen for this figure (art_own) stays
	if not doc.is_empty():
		t["size"] = maxf(0.25, Store.f(doc.get("token_size", 1.0), 1.0))
	t.erase("unknown")
	return true
