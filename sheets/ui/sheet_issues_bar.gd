class_name SheetIssuesBar
extends PanelContainer
## The collapsible issues bar of the sheet host (design 5.6, 1.6 "UI of the result"). It lists, in this order:
##   * the migration report of a legacy character (sheet.mapped while pending): what was mapped automatically, fuzzy
##     suggestions ("Did you mean …? Yes / Leave free"), why the helper stayed off, "Map now" once a missing rules package
##     is installed, "Restore the original state" (the per-character backup) and "Done";
##   * the rules state: package missing → hint + install (SheetRulesOffer; created at once when the package index was
##     already read in this run, else behind the button "Install the rules package …", so opening a sheet never goes online
##     by itself); package updated → info;
##   * a blank new character: "Choose the first level" (level-up assistant) / "Build with the assistant";
##   * open choices ("2 open choices: Fighting Style, Skills" – each opens a picker) and, collapsed, the optional choices
##     "from before the sheet existed";
##   * errors and warnings with their fix buttons;
##   * deviations (own values that differ from the rule value) with "Use the rule value" / "Turn the rules helper off", the
##     bulk group "Values never entered" and, in free mode, own values whose rule value moved ("Keep own value");
##   * pins released by the rules (shown once, "OK").
## The bar hides itself when there is nothing to show. entries() is the data the rows are built from (tests).

## The character file was restored from its backup: the host opens it again (it is migrated anew).
signal reopen_requested

const H := preload("res://sheets/stats/stat_kit.gd")
## Issue codes shown in their own groups (not in the error list).
const OWN_GROUPS: Array[String] = ["rules_missing", "rules_updated", "choice_missing", "choice_legacy", "deviation", "pin_released"]
## Choice kinds -> the rules kind that names their options.
const OPTION_KIND := {"skill": "skill", "expertise": "skill", "skills": "skill", "language": "language", "languages": "language",
	"tool": "tool", "tools": "tool", "lineage": "lineage", "subclass": "subclass", "cantrip": "spell", "spell": "spell", "feat": "feat",
	"fighting_style": "feat"}

var session: SheetSession
var collapsed := false
## The rules package offer (null until shown).
var offer: SheetRulesOffer
## Last picker dialog (tests).
var last_dialog: AcceptDialog

var _head: Button
var _body: VBoxContainer
var _offer_requested := false
var _dismissed := {}             # issue signature -> true (released pins shown once)


## Texts here are translated where they are made (I18n.t); Godot's automatic translation stays off below this node, so
## names (rules data, user text) and the English fallback of a "Key##context" are never translated a second time (with an
## outdated language package "Save##short" fell back to "Save" and showed the Save button's translation).
func _notification(what: int) -> void:
	if what == NOTIFICATION_ENTER_TREE and auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED:
		auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED


func setup(p_session: SheetSession) -> SheetIssuesBar:
	session = p_session
	name = "SheetIssuesBar"
	theme_type_variation = "Card"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_head = Button.new()
	_head.name = "Head"
	_head.theme_type_variation = "Flat"
	_head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_head.focus_mode = Control.FOCUS_NONE
	_head.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_head.pressed.connect(func() -> void:
		collapsed = not collapsed
		refresh())
	_body = UI.vbox([], 8)
	_body.name = "Body"
	add_child(UI.vbox([_head, _body], 6))
	if session != null and not session.issues_changed.is_connected(refresh):
		session.issues_changed.connect(refresh)
	refresh()
	return self


## Rebuilds the rows from the session.
func refresh() -> void:
	if _body == null or not is_instance_valid(_body):
		return
	if session == null or session.is_closed():
		visible = false
		return
	var groups := entries()
	var count := 0
	var serious := false
	for g: Dictionary in groups:
		count += (g["rows"] as Array).size()
		serious = serious or bool(g.get("serious", false))
	visible = count > 0
	if not visible:
		return
	if offer != null and is_instance_valid(offer) and offer.get_parent() != null:
		offer.get_parent().remove_child(offer)
	UI.clear(_body)
	_head.text = I18n.t("Notes on this sheet (%d)") % count
	_head.icon = UI.icon("chevron-right" if collapsed else "chevron-down", 16, AppTheme.WARNING if serious else AppTheme.MUTED)
	_body.visible = not collapsed
	for g: Dictionary in groups:
		_body.add_child(_group(g))
	if offer != null and is_instance_valid(offer) and offer.get_parent() == null:
		offer.queue_free()           # no longer needed (package installed)
		offer = null


## The rows of the bar: [{id, title, serious, folded, rows: [{text, sev, actions: [[label, Callable]], control?}]}].
func entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if session == null or session.is_closed():
		return out
	var sh := SheetDoc.sheet(session.doc)
	var mapped: Dictionary = sh.get("mapped", {}) if sh.get("mapped") is Dictionary else {}
	if bool(mapped.get("pending", false)):
		out.append({"id": "migration", "title": I18n.t("Automatically mapped"), "serious": false, "rows": _migration_rows(mapped)})
	var rules := _rules_rows(sh)
	if not rules.is_empty():
		out.append({"id": "rules", "title": I18n.t("Rules package"), "serious": not session.helper_available() and session.strict(), "rows": rules})
	if _blank(sh, mapped):
		out.append({"id": "blank", "title": I18n.t("New character"), "rows": [{"text": I18n.t("This character has no class level yet."), "sev": "info",
			"actions": [[I18n.t("Choose the first level"), func() -> void: SheetToolbar.open_level_wizard(self, session),
				SheetToolbar.wizard(SheetToolbar.WIZARD_LEVEL) != null and session.helper_available()],
				[I18n.t("Build with the assistant"), func() -> void: SheetToolbar.open_create_wizard(self, _create_opts()),
				SheetToolbar.wizard(SheetToolbar.WIZARD_CREATE) != null]]}]})
	var choices := _choice_rows(false)
	if not choices.is_empty():
		out.append({"id": "choices", "title": I18n.t("%d open choices") % choices.size(), "serious": true, "rows": choices})
	var errs := _error_rows()
	if not errs.is_empty():
		out.append({"id": "errors", "title": I18n.t("Rules"), "serious": true, "rows": errs})
	var dev := _deviation_rows(false)
	if not dev.is_empty():
		out.append({"id": "deviations", "title": I18n.t("Deviations from the rules"), "rows": dev})
	var defaults := _deviation_rows(true)
	if not defaults.is_empty():
		out.append({"id": "defaults", "title": I18n.t("Values never entered (defaults of the old sheet)"), "rows": defaults,
			"actions": [[I18n.t("Use all rule values"), func() -> void: use_default_rules()]]})
	var rel := _released_rows()
	if not rel.is_empty():
		out.append({"id": "released", "title": I18n.t("Follows the rules now"), "rows": rel})
	var legacy := _choice_rows(true)
	if not legacy.is_empty():
		out.append({"id": "legacy", "title": I18n.t("From before the sheet existed (optional)"), "folded": true, "rows": legacy})
	return out

# ================================================================ actions (also for tests)

## "Use the rule value" of one override key.
func use_rule(key: String) -> Dictionary:
	return _report(session.act("set_override", {"key": key, "value": null}))


## "Keep own value" (free mode): the recorded rule value becomes the current one, the marker goes away.
func keep_own(key: String) -> Dictionary:
	var s := session
	return _report(s.batch(I18n.t("Keep own value"), func() -> Dictionary:
		var ov: Variant = SheetDoc.sheet(s.doc).get("overrides")
		if ov is Dictionary and (ov as Dictionary).get(key) is Dictionary:
			(ov[key] as Dictionary)["rule"] = SheetDoc.computed(s.derived, key)
		return {"ok": true, "changed": ["sheet.overrides"]}))


## Removes an imported proficiency difference (profs_extra entry of origin import / profs_removed save).
func use_rule_prof(key: String, kind: String) -> Dictionary:
	var s := session
	var what := key.get_slice(".", 0)
	var k := key.get_slice(".", 1)
	return _report(s.batch(I18n.t("Use the rule value"), func() -> Dictionary:
		var sh := SheetDoc.sheet(s.doc)
		if kind == "prof_removed":
			var rem: Dictionary = sh.get("profs_removed", {}) if sh.get("profs_removed") is Dictionary else {}
			rem["saves"] = H.arr(rem.get("saves")).filter(func(e: Variant) -> bool: return _entry_key(e) != k)
		else:
			var extra: Dictionary = sh.get("profs_extra", {}) if sh.get("profs_extra") is Dictionary else {}
			for list_key: Variant in extra:
				if str(list_key).trim_suffix("s") != what:
					continue
				var v: Variant = extra[list_key]
				if v is Array:
					extra[list_key] = (v as Array).filter(func(e: Variant) -> bool: return _entry_key(e) != k)
				elif v is Dictionary and (v as Dictionary).has(k):
					(v as Dictionary).erase(k)
		return {"ok": true, "changed": ["sheet.profs_extra", "sheet.profs_removed"]}))


## "Use all rule values" of the group "Values never entered".
func use_default_rules() -> Dictionary:
	var s := session
	return _report(s.batch(I18n.t("Use the rule values"), func() -> Dictionary:
		var ov: Variant = SheetDoc.sheet(s.doc).get("overrides")
		if ov is Dictionary:
			for k: Variant in (ov as Dictionary).keys():
				if ov[k] is Dictionary and bool((ov[k] as Dictionary).get("default", false)):
					(ov as Dictionary).erase(k)
		return {"ok": true, "changed": ["sheet.overrides"]}))


## "Turn the rules helper off": every imported value becomes an own value (nothing visible changes).
func helper_off() -> Dictionary:
	return _report(session.act("set_helper", {"on": false}))


## "Done": the migration report is closed (comes back only as deviations).
func done() -> Dictionary:
	var s := session
	return _report(s.batch(I18n.t("Done"), func() -> Dictionary:
		var m: Variant = SheetDoc.sheet(s.doc).get("mapped")
		if m is Dictionary:
			(m as Dictionary)["pending"] = false
		return {"ok": true, "changed": ["sheet.mapped"]}))


## "Map now" / an answer to a suggestion: maps the old texts again (SheetMigrate.remap) with the confirmed answers.
## kind/text/ref: the answer (ref "" = leave free); empty kind = map without a new answer.
func remap_names(kind: String = "", text: String = "", ref: String = "") -> Dictionary:
	var s := session
	if s.rs == null:
		return {"ok": false, "error": I18n.t("The rules package is not installed.")}
	var confirm := _confirmed()
	if not kind.is_empty():
		if not (confirm.get(kind) is Dictionary):
			confirm[kind] = {}
		(confirm[kind] as Dictionary)[SheetMapper.norm(text)] = ref
	return _report(s.batch(I18n.t("Map now"), func() -> Dictionary:
		var rep := SheetMigrate.remap(s.doc, s.rs, confirm)
		return {"ok": bool(rep.get("ok", false)), "error": str(rep.get("error", "")), "changed": ["sheet"]}))


## "Restore the original state": closes the session, writes the backup back and asks the host to open the character
## again (it is migrated anew from the original). -> true when restored.
func restore_original() -> bool:
	var id := session.id
	if not SheetMigrate.has_backup(id):
		return false
	session.close()
	var ok := SheetMigrate.restore(id)
	if ok:
		App.toast(I18n.t("The original state of the character was restored."), "info")
	reopen_requested.emit()
	return ok


## Shows the rules package offer (SheetRulesOffer) instead of the install button.
func show_offer() -> SheetRulesOffer:
	_offer_requested = true
	refresh()
	return offer


## Opens the picker of an open choice. -> the dialog (null when the kind has no picker here).
func open_choice(choice: Dictionary) -> AcceptDialog:
	var kind := str(choice.get("kind", ""))
	if kind in ["asi_or_feat", "boon", "background_asi"]:
		SheetToolbar.open_level_wizard(self, session)
		return null
	var from: Array = H.arr(choice.get("from"))
	if kind in ["language", "languages"]:
		from = WorldPrefs.language_choices(session.campaign_id(), from, [])
	if from.is_empty():
		return null
	var n := maxi(1, Store.i(choice.get("n", 1), 1))
	var chosen := _chosen(choice)
	if chosen.is_empty() and kind in ["language", "languages"]:
		chosen = StepChoices.of_species(session.campaign_id(), session.doc, session.derived, from, n)
	var name_kind := str(OPTION_KIND.get(kind, kind))
	var box := UI.vbox([], 4)
	var checks: Array[BaseButton] = []
	var group := ButtonGroup.new() if n == 1 else null
	for opt: Variant in from:
		var value := str(opt)
		var c := UI.check(_option_name(name_kind, value, choice), value in chosen)
		c.set_meta("value", value)
		if group != null:
			c.button_group = group
		checks.append(c)
		box.add_child(c)
	var hint := UI.muted(I18n.t("Choose %d.") % n if n > 1 else I18n.t("Choose one."))
	var content := UI.vbox([hint, UI.min_size(UI.scroll(box), 360, 280)], 8)
	var cid := str(choice.get("id", ""))
	var on_ok := func() -> void:
		var vals: Array = []
		for c: BaseButton in checks:
			if c.button_pressed:
				vals.append(c.get_meta("value"))
		apply_choice(choice, vals)
	last_dialog = UI.dialog(self, str(choice.get("label", cid)), content, on_ok, I18n.t("Apply"), 420.0)
	last_dialog.name = "ChoicePicker"
	return last_dialog


## Applies a choice: effect choices through set_choice, lineage / size through set_species, the subclass through
## set_subclass. -> the action's result.
func apply_choice(choice: Dictionary, values: Array) -> Dictionary:
	var kind := str(choice.get("kind", ""))
	var cid := str(choice.get("id", ""))
	var first := str(values[0]) if not values.is_empty() else ""
	match kind:
		"lineage":
			return _report(session.act("set_species", {"lineage": first}))
		"size":
			return _report(session.act("set_species", {"size": first}))
		"subclass":
			return _report(session.act("set_subclass", {"class": cid.get_slice(":", 0), "ref": first}))
	return _report(session.act("set_choice", {"id": cid, "values": values}))

# ================================================================ rows

func _migration_rows(mapped: Dictionary) -> Array:
	var rows: Array = []
	var from: Dictionary = mapped.get("from", {}) if mapped.get("from") is Dictionary else {}
	var res: Dictionary = mapped.get("result", {}) if mapped.get("result") is Dictionary else {}
	var rid := str(SheetDoc.sheet(session.doc).get("rules", ""))
	var parts := PackedStringArray()
	var fuzzy: Array = []
	for kind: String in ["species", "background", "subclass"]:
		var m: Dictionary = res.get(kind, {}) if res.get(kind) is Dictionary else {}
		var text := str(m.get("text", from.get(kind, ""))).strip_edges()
		if text.is_empty():
			continue
		var conf := str(m.get("conf", "none"))
		if conf in ["exact", "alias"]:
			parts.append("%s → %s" % [text, _mapped_name(kind, m)])
		elif conf == "fuzzy":
			fuzzy.append({"kind": kind, "text": text, "m": m})
		else:
			parts.append(I18n.t("%s: free text") % text)
	for c: Variant in H.arr(res.get("classes")):
		if not (c is Dictionary):
			continue
		var cd: Dictionary = c
		var text := "%s %d" % [str(cd.get("name", "")), Store.i(cd.get("level"), 1)]
		var conf := str(cd.get("conf", "none"))
		if conf in ["exact", "alias"]:
			parts.append("%s → %s %d" % [text, session.name_of("class", str(cd.get("ref", ""))), Store.i(cd.get("level"), 1)])
		elif conf == "fuzzy":
			fuzzy.append({"kind": "class", "text": str(cd.get("name", "")), "m": cd})
		else:
			parts.append(I18n.t("%s: free text") % text)
	var devs := CharValidate.deviations(session.doc, session.derived).size()
	var head := ""
	if bool(mapped.get("pending_rules", false)) and session.rs == null:
		head = I18n.t("Taken over as a free sheet: the rules package “%s” is not installed, the names stay free text.") % RuleSets.known_title(rid)
	else:
		head = I18n.t("Automatically mapped to %s: %s") % [RuleSets.known_title(rid), ", ".join(parts) if not parts.is_empty() else "—"]
	if devs > 0:
		head += " · " + (I18n.t("1 deviation") if devs == 1 else I18n.t("%d deviations") % devs)
	var actions: Array = []
	if bool(mapped.get("pending_rules", false)) and session.rs != null:
		actions.append([I18n.t("Map now"), func() -> void: remap_names()])
	if SheetMigrate.has_backup(session.id):
		actions.append([I18n.t("Restore the original state"), func() -> void: _confirm_restore()])
	actions.append([I18n.t("Done"), func() -> void: done()])
	rows.append({"text": head, "sev": "info", "actions": actions})
	for f: Dictionary in fuzzy:
		var m: Dictionary = f["m"]
		var kind := str(f["kind"])
		var text := str(f["text"])
		var cands: Array = H.arr(m.get("candidates"))
		var top: Dictionary = cands[0] if not cands.is_empty() and cands[0] is Dictionary else {"ref": m.get("ref", ""), "lineage": m.get("lineage", "")}
		var ref := _cand_ref(kind, top)
		var shown := str(top.get("name", "")) if not str(top.get("name", "")).is_empty() else session.name_of(kind, str(top.get("ref", "")))
		var acts: Array = [[I18n.t("Yes"), func() -> void: remap_names(kind, text, ref)]]
		if cands.size() > 1:
			acts.append([I18n.t("Choose another …"), func() -> void: _other_candidates(kind, text, cands)])
		acts.append([I18n.t("Leave free"), func() -> void: remap_names(kind, text, "")])
		rows.append({"text": I18n.t("“%s”: did you mean %s?") % [text, shown], "sev": "warn", "actions": acts})
	var off: Dictionary = mapped.get("helper_off", {}) if mapped.get("helper_off") is Dictionary else {}
	if str(off.get("why", "")) == "errors":
		var texts := PackedStringArray()
		for i: Variant in H.arr(off.get("issues")):
			if i is Dictionary:
				texts.append(CharValidate.text(i))
		rows.append({"text": I18n.t("Rules helper off: %s") % "; ".join(texts), "sev": "info", "actions": []})
	elif str(off.get("why", "")) == "no_class":
		rows.append({"text": I18n.t("Rules helper off: the class is not in the rules package."), "sev": "info", "actions": []})
	for i: Variant in H.arr(mapped.get("issues")):
		if i is Dictionary:
			rows.append({"text": CharValidate.text(i), "sev": "info", "actions": []})
	return rows


func _rules_rows(sh: Dictionary) -> Array:
	var rows: Array = []
	var rid := str(sh.get("rules", ""))
	if not rid.is_empty() and not session.helper_available():
		var row := {"text": I18n.t("The rules package “%s” is not installed – the rules helper is unavailable. The values stay as they are; free sheets work without it.") % RuleSets.known_title(rid),
			"sev": "warn", "actions": []}
		if _offer_requested or OfficialPacks.is_loaded():
			if offer == null or not is_instance_valid(offer) or offer.rules_id != rid:
				offer = SheetRulesOffer.make(rid)
				offer.installed.connect(func(_id: String) -> void: refresh.call_deferred())
			row["control"] = offer
		else:
			row["actions"] = [[I18n.t("Install the rules package …"), func() -> void: show_offer()]]
		rows.append(row)
	for i: Dictionary in _issues("rules_updated"):
		rows.append({"text": CharValidate.text(i), "sev": "info", "actions": []})
	return rows


func _choice_rows(legacy: bool) -> Array:
	var rows: Array = []
	for o: Variant in H.arr(session.derived.get("choices_open")):
		if not (o is Dictionary) or bool((o as Dictionary).get("legacy", false)) != legacy:
			continue
		var c: Dictionary = o
		var label := _choice_label(c)
		var kind := str(c.get("kind", ""))
		var acts: Array = []
		if kind in ["asi_or_feat", "boon", "background_asi"]:
			acts.append([I18n.t("Choose …"), func() -> void: open_choice(c), SheetToolbar.wizard(SheetToolbar.WIZARD_LEVEL) != null])
		elif not H.arr(c.get("from")).is_empty():
			acts.append([I18n.t("Choose …"), func() -> void: open_choice(c)])
		rows.append({"text": label, "sev": "info" if legacy else "warn", "actions": acts, "choice": c})
	return rows


func _error_rows() -> Array:
	var rows: Array = []
	for i: Variant in session.issues:
		if not (i is Dictionary):
			continue
		var iss: Dictionary = i
		var sev := str(iss.get("sev", ""))
		if not (sev in ["error", "warn"]) or str(iss.get("code", "")) in OWN_GROUPS:
			continue
		var acts: Array = []
		var fix: Dictionary = iss.get("fix", {}) if iss.get("fix") is Dictionary else {}
		if not str(fix.get("action", "")).is_empty():
			var action := str(fix["action"])
			var args: Dictionary = fix.get("args", {}) if fix.get("args") is Dictionary else {}
			acts.append([_fix_label(action, args), func() -> void: _report(session.act(action, args))])
		rows.append({"text": CharValidate.text(iss), "sev": sev, "actions": acts})
	return rows


## Deviations: defaults = only the imported old factory values ("never entered"), else every other one.
func _deviation_rows(defaults: bool) -> Array:
	var rows: Array = []
	var strict := session.helper_on()
	for dv: Dictionary in CharValidate.deviations(session.doc, session.derived):
		var key := str(dv.get("key", ""))
		var kind := str(dv.get("kind", "override"))
		if kind != "override":
			if defaults:
				continue
			var what := I18n.t("proficient") if kind == "prof_extra" else I18n.t("not proficient")
			rows.append({"text": I18n.t("%s: %s (taken over from the old sheet)") % [_label(key), what], "sev": "info",
				"actions": [[I18n.t("Use the rule value"), func() -> void: use_rule_prof(key, kind)]]})
			continue
		var origin := str(dv.get("origin", "manual"))
		if bool(dv.get("default", false)) != defaults:
			continue
		var rule: Variant = dv.get("rule")
		var value: Variant = dv.get("value")
		var acts: Array = []
		if origin == "manual":
			# free mode: own values are wanted – listed only when their rule value moved since they were typed
			var o: Dictionary = (SheetDoc.sheet(session.doc).get("overrides", {}) as Dictionary).get(key, {})
			var recorded: Variant = o.get("rule")
			if rule == null or recorded == null or SheetDoc.same(recorded, rule):
				continue
			acts.append([I18n.t("Use the rule value"), func() -> void: use_rule(key)])
			acts.append([I18n.t("Keep own value"), func() -> void: keep_own(key)])
			rows.append({"text": "%s: %s" % [_label(key), I18n.t("Rule value changed: %s → %s") % [H.fmt(recorded), H.fmt(rule)]], "sev": "info",
				"actions": acts, "key": key})
			continue
		if rule == null or SheetDoc.same(rule, value):
			continue
		acts.append([I18n.t("Use the rule value"), func() -> void: use_rule(key)])
		if strict and not defaults:
			acts.append([I18n.t("Turn the rules helper off"), func() -> void: helper_off()])
		rows.append({"text": "%s: %s" % [_label(key), I18n.t("Rule value %s · Own value %s") % [H.fmt(rule), H.fmt(value)]], "sev": "info",
			"actions": acts, "key": key})
	return rows


func _released_rows() -> Array:
	var rows: Array = []
	for i: Dictionary in _issues("pin_released"):
		var sig := var_to_str(i.get("args", []))
		if _dismissed.has(sig):
			continue
		rows.append({"text": CharValidate.text(i), "sev": "info", "actions": [[I18n.t("OK"), func() -> void:
			_dismissed[sig] = true
			session.released.clear()
			refresh()]]})
	return rows

# ================================================================ building

func _group(g: Dictionary) -> Control:
	var rows := UI.vbox([], 6)
	for r: Variant in g["rows"]:
		rows.add_child(_row(r))
	var acts: Array = g.get("actions", []) if g.get("actions") is Array else []
	if not acts.is_empty():
		rows.add_child(_buttons(acts))
	var title := "%s (%d)" % [str(g.get("title", "")), (g["rows"] as Array).size()] if bool(g.get("folded", false)) else str(g.get("title", ""))
	var v := UI.fold(title, rows, not bool(g.get("folded", false)))
	v.name = "Group_" + str(g.get("id", ""))
	return v


func _row(r: Dictionary) -> Control:
	var sev := str(r.get("sev", "info"))
	var ic := {"error": "circle-alert", "warn": "triangle-alert"}.get(sev, "info") as String
	var col := {"error": AppTheme.DANGER, "warn": AppTheme.WARNING}.get(sev, AppTheme.MUTED) as Color
	var text := UI.label(str(r.get("text", "")))
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.custom_minimum_size.x = UI.s(160)
	text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var top := UI.hbox([UI.icon_rect(ic, 16, col), text], 8)
	var box := UI.vbox([top], 4)
	var acts: Array = r.get("actions", []) if r.get("actions") is Array else []
	if not acts.is_empty():
		box.add_child(_buttons(acts))
	if r.get("control") is Control:
		box.add_child(r["control"])
	return box


func _buttons(acts: Array) -> Control:
	var flow := UI.flow([], 6)
	for a: Variant in acts:
		var arr: Array = a
		var b := UI.button(str(arr[0]), "", arr[1] if arr[1] is Callable else Callable(), "Flat")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		if arr.size() > 2 and not bool(arr[2]):
			b.disabled = true
			b.tooltip_text = I18n.t("The assistant is not available.")
		flow.add_child(b)
	return flow

# ================================================================ helpers

func _issues(code: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i: Variant in session.issues:
		if i is Dictionary and str((i as Dictionary).get("code", "")) == code:
			out.append(i)
	return out


## A blank new character: no class level, no free class, nothing mapped, rules known.
func _blank(sh: Dictionary, mapped: Dictionary) -> bool:
	if str(sh.get("rules", "")).is_empty() or bool(mapped.get("pending", false)):
		return false
	return H.arr(sh.get("levels")).is_empty() and H.arr(sh.get("classes_free")).is_empty()


func _create_opts() -> Dictionary:
	return {"campaign_id": session.campaign_id(), "player_id": str(session.doc.get("player_id", "")), "character_id": session.id}


func _confirm_restore() -> void:
	UI.confirm(self, I18n.t("Restore the original state"),
		I18n.t("Put the character back as it was before the sheet was created? Every change made on the new sheet is lost; the sheet is then created again from the original."),
		func() -> void: restore_original(), I18n.t("Restore"))


func _other_candidates(kind: String, text: String, cands: Array) -> void:
	var items: Array = []
	for c: Variant in cands:
		if c is Dictionary:
			var ref := _cand_ref(kind, c)
			var shown := str((c as Dictionary).get("name", ref))
			items.append([shown, "", func() -> void: remap_names(kind, text, ref)])
	UI.context_menu(self, items)


static func _cand_ref(kind: String, c: Dictionary) -> String:
	var ref := str(c.get("ref", ""))
	if kind == "species" and not str(c.get("lineage", "")).is_empty():
		ref += "/" + str(c["lineage"])
	return ref


## The confirm map of the answers given so far (from the current mapping result).
func _confirmed() -> Dictionary:
	var out := {}
	var res: Variant = (SheetDoc.sheet(session.doc).get("mapped", {}) as Dictionary).get("result") if SheetDoc.sheet(session.doc).get("mapped") is Dictionary else null
	if not (res is Dictionary):
		return out
	for kind: String in ["species", "background", "subclass"]:
		var m: Variant = (res as Dictionary).get(kind)
		if m is Dictionary and bool((m as Dictionary).get("confirmed", false)):
			if not out.has(kind):
				out[kind] = {}
			out[kind][SheetMapper.norm(str(m.get("text", "")))] = _cand_ref(kind, m)
	for c: Variant in H.arr((res as Dictionary).get("classes")):
		if c is Dictionary and bool((c as Dictionary).get("confirmed", false)):
			if not out.has("class"):
				out["class"] = {}
			out["class"][SheetMapper.norm(str(c.get("name", "")))] = str(c.get("ref", ""))
	return out


func _mapped_name(kind: String, m: Dictionary) -> String:
	var n := str(m.get("name", ""))
	if not n.is_empty():
		return n
	return session.name_of(kind, str(m.get("ref", "")))


func _choice_label(c: Dictionary) -> String:
	var who := str(c.get("label", ""))
	var what := _kind_label(str(c.get("kind", "")))
	var n := Store.i(c.get("n", 1), 1) - Store.i(c.get("have", 0))
	var text := "%s: %s" % [who, what] if not who.is_empty() and not what.is_empty() and who != what else (what if not what.is_empty() else who)
	if n > 1:
		text += " (%d)" % n
	return text


func _kind_label(kind: String) -> String:
	match kind:
		"skill", "skills":
			return I18n.t("Skills")
		"expertise":
			return I18n.t("Expertise")
		"language", "languages":
			return I18n.t("Languages")
		"tool", "tools":
			return I18n.t("Tools")
		"lineage":
			return I18n.t("Lineage")
		"size":
			return I18n.t("Size")
		"subclass":
			return I18n.t("Subclass")
		"background_asi":
			return I18n.t("Ability score increases")
		"asi_or_feat":
			return I18n.t("Ability score improvement or feat")
		"boon":
			return I18n.t("Epic boon")
		"cantrip":
			return I18n.t("Cantrips")
		"spell":
			return I18n.t("Spells")
		"fighting_style":
			return I18n.t("Fighting style")
		"feat":
			return I18n.t("Feat")
		"mastery":
			return I18n.t("Weapon mastery")
		"ability":
			return I18n.t("Ability")
		"damage":
			return I18n.t("Damage type")
		"feature":
			return I18n.t("Option")
	return ""                                   # an unknown kind: the label alone (never an English slug)


func _option_name(kind: String, value: String, choice: Dictionary) -> String:
	if kind == "lineage":
		var sp := str(choice.get("owner", "")).trim_prefix("species:")
		if session.rs != null:
			var ld := session.rs.lineage(value, sp)
			var nm: Variant = ld.get("name")
			if nm is Dictionary or nm is String:
				return SheetTemplate.text_of(nm, RuleSet.pretty(value))
		return RuleSet.pretty(value)
	if kind == "size":
		return H.size_name(session, value)
	match kind:
		"mastery":
			return session.name_of("weapon", value)
		"ability":
			return CharValidate.ability_label(value)
		"feature":
			# option lists (invocations, metamagic …): features, classes or feats of the rules package
			if session.rs != null and session.rs.feature(value).is_empty():
				if not session.rs.klass(value).is_empty():
					return session.name_of("class", value)
				if not session.rs.feat(value).is_empty():
					return session.name_of("feat", value)
	return session.name_of(kind, value)


func _chosen(choice: Dictionary) -> Array:
	var ch: Variant = SheetDoc.sheet(session.doc).get("choices")
	if ch is Dictionary:
		var v: Variant = (ch as Dictionary).get(str(choice.get("id", "")))
		if v is Array:
			return (v as Array).map(func(x: Variant) -> String: return str(x))
		if v != null:
			return [str(v)]
	return []


func _fix_label(action: String, args: Dictionary) -> String:
	match action:
		"set_helper":
			return I18n.t("Turn the rules helper off") if not bool(args.get("on", true)) else I18n.t("Turn the rules helper on")
		"set_override":
			return I18n.t("Use the rule value")
		"set_choice":
			return I18n.t("Reset the choice")
	return I18n.t("Fix")


func _label(key: String) -> String:
	return SheetDoc.label(key, func(s: String) -> String: return session.name_of("skill", s))


static func _entry_key(e: Variant) -> String:
	return str((e as Dictionary).get("key", "")) if e is Dictionary else str(e)


func _report(r: Dictionary) -> Dictionary:
	H.report(r)
	refresh()
	return r
