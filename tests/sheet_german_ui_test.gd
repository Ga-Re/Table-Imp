extends Node
## German UI sweep of the character sheets: with the UI in German it walks the creation assistant (2024 and 2014, every
## page, a warlock with invocations and a sorcerer with metamagic), the level-up assistant, the sheet views (tabs with every
## tab, paper, table, sidebar), the issues bar (migration report, free sheet without its rules package, missing rules
## package), the toolbar, the rest dialogs, the settings card, the first-start rules step, the print HTML and the phone
## sheet snapshot. Every visible text (Label, Button, RichTextLabel, LineEdit placeholder, OptionButton / ItemList items,
## tooltips, tab titles) is collected; the test fails on a text that is an English catalog key with another German text
## (not translated at the call site) or that still reads as English (typical English words), names and numbers allowed.
## Also: the language package refresh after an app update is not held back by the once-a-day check.
## Run: DMC_WORKSPACE=<fresh folder> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_german_ui_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const PKG14 := "res://official-packages/rules-dnd5e-2014.json"
const HOST := "res://people/character_sheet.gd"
const STD := {"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12}

## Words that do not occur in German UI texts (whole words, case-sensitive). Short ambiguous ones (in, an, so, man, will,
## war, die …) are left out on purpose.
const ENGLISH := ["the", "The", "and", "of", "your", "Your", "you", "You", "with", "from", "this", "This", "is", "are", "not",
	"Choose", "Chosen", "choose", "Save", "Saving", "throw", "throws", "Check", "rest", "Short", "Long", "Spell", "Spells",
	"spell", "spells", "Attack", "attack", "Feat", "Feats", "Background", "Species", "Race", "Class", "class", "Speed", "Hit", "Points",
	"points", "Proficiency", "Proficient", "Experience", "Rules", "rules", "package", "Notes", "Sheet", "sheet", "Restore",
	"Automatically", "mapped", "deviations", "Level", "level", "Prepared", "Known", "Concentration", "Damage", "damage",
	"Skills", "Ability", "Abilities", "Equipment", "Features", "Traits", "Languages", "Tools", "Weapons", "Armor", "Shield",
	"Next", "Back", "Finish", "Cancel", "Apply", "Install", "Remove", "Add", "Edit", "Delete",
	"Undo", "Redo", "None", "Free", "Own", "value", "values", "Use", "use", "Keep", "Show", "Hide", "Done", "Close", "Open",
	"Pick", "pick", "Replace", "replace", "Options", "options", "Invocations", "Invocation", "Cantrips",
	"Cantrip", "Slots", "slots", "Roll", "roll", "Total", "Bonus", "bonus", "Modifier", "Score", "Temporary",
	"Current", "Successes", "Failures", "Advantage", "Disadvantage", "Healing", "Heal", "Spend", "Regain", "Wealth", "Coins", "Weight",
	"Quantity", "Item", "Items", "Attunement", "Personality", "Ideals", "Bonds", "Flaws", "Backstory", "Appearance", "Allies",
	"Prerequisite", "missing", "taken", "Already", "needs", "helper", "unavailable", "installed", "Print", "Paper", "View", "Views",
	"Template", "Templates", "Settings", "Character", "character", "characters", "Player", "Campaign", "Summary", "Details", "Name"]
## Texts that are fine in German too (names, abbreviations, shared words).
const ALLOWED := ["Name", "Initiative", "Champion", "OK", "Status", "Details", "Token", "Portrait", "Bonus", "Level", "Total",
	"Item", "Items", "Template", "Templates", "GM", "SM", "EM", "KM", "PM", "Option", "Ritual", "Maximum", "Inspiration", "Rest"]
## Proper names and the license statement of the rules content (kept as published) are not looked at.
const NAMES := ["Wizards of the Coast", "System Reference Document", "This work includes material from", "Creative Commons", "CC BY"]

var failures := 0
var rs24: RuleSet
var rs14: RuleSet
var keys := {}                      # English key -> German text (only those that differ)
var found := {}                     # bad text -> where (first place it was seen)
var seen := 0
var all_texts := {}                 # every text looked at -> where (written to $DMC_I18N_DUMP when set, for a review by eye)


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func _offline(_url: String, _opts: Dictionary) -> Dictionary:
	return {"ok": false, "code": 0, "body": PackedByteArray()}


func run() -> void:
	OfficialPacks.fetch_override = _offline
	OfficialPacks.reset()
	await test_language_refresh()
	App.set_setting("language", "de")
	I18n.setup("de")
	check(I18n.language == "de", "German is active")
	var cat := I18n.catalog("de")
	# English keys whose German text differs; a "Key##context" only when the plain key has no entry of its own
	# ("Sound" stays "Sound" even though "Sound##acoustics" is "Schall")
	for pass_ctx: bool in [false, true]:
		for k: Variant in cat:
			var en := str(k)
			if en.contains("##") != pass_ctx:
				continue
			var base := en.substr(0, en.find("##")) if pass_ctx else en
			if pass_ctx and cat.has(base):
				continue
			if str(cat[k]) != base and not base in ALLOWED and base.length() > 1:
				keys[base] = str(cat[k])
	check(keys.size() > 1000, "German catalogs loaded (%d keys)" % keys.size())
	check(I18n.t("Save##short") != "Speichern" and I18n.t("Save##short") != "Save", "the save caption is not the Save button: %s" % I18n.t("Save##short"))
	await test_no_package()
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	check(bool(RuleSets.install_file(PKG14, "official")["ok"]), "the real 2014 rules package installs")
	rs24 = RuleSets.get_set("dnd5e-2024")
	rs14 = RuleSets.get_set("dnd5e-2014")
	if rs24 == null or rs14 == null:
		failures += 1
		print("TEST FAIL: rule sets missing")
		return
	await test_wizard_2024()
	await test_wizard_options()
	await test_wizard_2014()
	await test_wizard_dialogs()
	await test_level_up()
	await test_sheets()
	await test_migration()
	await test_rest_print_snapshot()
	await test_settings_first_rules()
	test_phone_strings()
	test_widget_titles()
	check(seen > 500, "texts looked at: %d" % seen)
	print("texts looked at: %d (%d different)" % [seen, all_texts.size()])
	var dump := OS.get_environment("DMC_I18N_DUMP")
	if not dump.is_empty():
		var f := FileAccess.open(dump, FileAccess.WRITE)
		for t: String in all_texts:
			f.store_line("%s\t%s" % [all_texts[t], t])
		f.close()
	for t: String in found:
		failures += 1
		print("TEST FAIL: English in the German UI (%s): \"%s\"" % [found[t], t.replace("\n", " ⏎ ").left(160)])
	App.set_setting("language", "en")
	I18n.setup("en")
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	print("sheet_german_ui_test: %d failure(s)" % failures)

# ================================================================ collecting

## Every user-visible text below `n` (only visible nodes), with its kind.
func texts_of(n: Node, out: Array = []) -> Array:
	if n is CanvasItem and not (n as CanvasItem).visible:
		return out
	if n is Label:
		out.append((n as Label).text)
	elif n is RichTextLabel:
		out.append((n as RichTextLabel).get_parsed_text())
	elif n is LineEdit:
		out.append((n as LineEdit).placeholder_text)
	elif n is TextEdit:
		out.append((n as TextEdit).placeholder_text)
	elif n is OptionButton:
		var ob := n as OptionButton
		for i in ob.item_count:
			out.append(ob.get_item_text(i))
		out.append(ob.text)
	elif n is Button:
		out.append((n as Button).text)
	elif n is ItemList:
		for i in (n as ItemList).item_count:
			out.append((n as ItemList).get_item_text(i))
	elif n is TabBar:
		for i in (n as TabBar).tab_count:
			out.append((n as TabBar).get_tab_title(i))
	elif n is TabContainer:
		for i in (n as TabContainer).get_tab_count():
			out.append((n as TabContainer).get_tab_title(i))
	if n is Control and not (n as Control).tooltip_text.is_empty():
		out.append((n as Control).tooltip_text)
	if n is PopupMenu:
		for i in (n as PopupMenu).item_count:
			out.append((n as PopupMenu).get_item_text(i))
	if n is MenuButton:
		texts_of((n as MenuButton).get_popup(), out)
	if n is Window and (n as Window).title != "":
		out.append((n as Window).title)
	for c in n.get_children(true):
		texts_of(c, out)
	return out


## Looks at the texts of a node tree.
func look(n: Node, where: String) -> void:
	for t: Variant in texts_of(n):
		look_text(str(t), where)


## One text (lines are looked at one by one).
func look_text(text: String, where: String) -> void:
	for line in text.split("\n"):
		var t := line.strip_edges()
		if t.length() < 2 or t.is_valid_float() or not RegEx.create_from_string("[A-Za-z]{2}").search(t):
			continue
		seen += 1
		if not all_texts.has(t):
			all_texts[t] = where
		var why := english(t)
		if not why.is_empty() and not found.has(t):
			found[t] = "%s, %s" % [where, why]


## "" or why the text reads as English.
func english(t: String) -> String:
	for nm: String in NAMES:
		if t.contains(nm) and nm.begins_with("This work"):
			return ""                   # the SRD attribution statement, verbatim
		t = t.replace(nm, "")
	var bare := t.trim_suffix(":").trim_suffix("…").strip_edges()
	if keys.has(t) or keys.has(bare):
		return "English key"
	var words := RegEx.create_from_string("[A-Za-zÄÖÜäöüß']+").search_all(t).map(func(m: RegExMatch) -> String: return m.get_string())
	for w: String in words:
		if w in ENGLISH and not w in ALLOWED:
			return "word '%s'" % w
	return ""

# ================================================================ language package

func test_language_refresh() -> void:
	# an official package made for an older app version: the refresh is due even when the daily check already ran today
	var err := LanguagePacks.install_data({"lang": "xx", "name": "Testisch", "version": "0.0.1", "app_version": "0.0.1", "build": "old",
		"modules": {"app": {"Settings": "S-xx"}}}, "official")
	check(err.is_empty(), "old official package installed")
	App.set_setting(LanguagePacks.CHECK_SETTING, Time.get_date_string_from_system())
	check(LanguagePacks.refresh_due(), "made for another app version: due despite today's check")
	var err2 := LanguagePacks.install_data({"lang": "xx", "name": "Testisch", "version": App.VERSION, "app_version": App.VERSION, "build": "new",
		"modules": {"app": {"Settings": "S-xx"}}}, "official")
	check(err2.is_empty(), "current official package installed")
	check(not LanguagePacks.refresh_due(), "current package and checked today: not due")
	App.set_setting(LanguagePacks.CHECK_SETTING, "2000-01-01")
	check(LanguagePacks.refresh_due(), "not checked today: due")
	LanguagePacks.install_data({"lang": "xx", "name": "Testisch", "version": "0.0.1", "app_version": "0.0.1", "build": "old",
		"modules": {"app": {"Settings": "S-xx"}}}, "file")
	App.set_setting(LanguagePacks.CHECK_SETTING, Time.get_date_string_from_system())
	check(not LanguagePacks.refresh_due(), "a package from a file is never refreshed")
	# offline: the refresh does not mark the day as checked, so it is tried again at the next start
	LanguagePacks.install_data({"lang": "xx", "name": "Testisch", "version": "0.0.1", "app_version": "0.0.1", "build": "old",
		"modules": {"app": {"Settings": "S-xx"}}}, "official")
	App.set_setting(LanguagePacks.CHECK_SETTING, "")
	check((await LanguagePacks.refresh_outdated()).is_empty(), "offline: nothing refreshed")
	eq(str(App.get_setting(LanguagePacks.CHECK_SETTING, "")), "", "offline: the day is not marked as checked")
	# the repository offers the package of this app version: the outdated one is replaced
	var pkg := OS.get_environment("DMC_WORKSPACE").path_join("xx.timp")
	var data := {"lang": "xx", "name": "Testisch", "version": App.VERSION, "app_version": App.VERSION, "build": "fresh",
		"modules": {"app": {"Settings": "S2-xx"}}}
	check(LanguagePacks.write_package(data, pkg).is_empty(), "test package written")
	var bytes := FileAccess.get_file_as_bytes(pkg)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	var sha := ctx.finish().hex_encode()
	var index := {"dmc_source": 1, "name": "test", "entries": [{"title": "Testisch", "type": "language", "lang": "xx", "version": App.VERSION,
		"app_version": App.VERSION, "build": "fresh", "download": "https://example.invalid/xx.timp", "size": bytes.size(), "sha256": sha}]}
	OfficialPacks.fetch_override = func(url: String, _opts: Dictionary) -> Dictionary:
		if url.ends_with("xx.timp"):
			return {"ok": true, "code": 200, "body": bytes}
		return {"ok": true, "code": 200, "body": JSON.stringify(index).to_utf8_buffer()}
	OfficialPacks.reset()
	App.set_setting(LanguagePacks.CHECK_SETTING, Time.get_date_string_from_system())
	var done: Array = await LanguagePacks.refresh_outdated()
	eq(done, ["xx"], "after an app update the language package is refreshed on the same day")
	eq(str(LanguagePacks.messages("xx").get("Settings", "")), "S2-xx", "the new translations are installed")
	check(LanguagePacks.installed().any(func(l: Dictionary) -> bool: return l["lang"] == "xx" and l["app_version"] == App.VERSION and l["origin"] == "official"),
		"the installed package is the one of this app version")
	LanguagePacks.remove("xx")
	DirAccess.remove_absolute(pkg)
	OfficialPacks.fetch_override = _offline
	OfficialPacks.reset()

# ================================================================ assistants

func goto(w: WizardSteps, step_id: String) -> bool:
	var guard := 0
	while w.current() != step_id and guard < 40:
		guard += 1
		if not w.next():
			print("TEST FAIL: cannot leave '%s' towards '%s': %s" % [w.current(), step_id, w.step_errors()])
			failures += 1
			return false
	return w.current() == step_id


func fill(w: WizardSteps, step_id: String, f: Callable) -> void:
	var i := w.index_of(step_id)
	for cp: Dictionary in StepChoices.relevant(w, w.doc_before(i), w.doc_after(i), w.step(step_id).values, f):
		var have := RuleEffects.chosen(CharCalc.sheet_of(w.doc_after(i)), str(cp["id"]))
		for x: Variant in cp.get("from", []):
			if have.size() < int(cp["n"]) and not have.has(x):
				have.append(x)
		w.set_step_value(step_id, "choice:" + str(cp["id"]), have)


## Builds and looks at every page up to the current one, the errors of each page too.
func look_pages(w: WizardSteps, where: String) -> void:
	var here := w.current()
	for sid: String in w.step_ids():
		if w.index_of(sid) > w.index_of(here):
			break
		w.cur = w.index_of(sid)
		w.rebuild_now()
		await frames(1)
		if not is_instance_valid(w):
			print("TEST FAIL: %s: the assistant was freed on page %s" % [where, sid])
			failures += 1
			return
		look(w, "%s page %s" % [where, sid])
		for e: Variant in w.step_errors(sid):
			look_text(str(e), "%s errors %s" % [where, sid])
	w.cur = w.index_of(here)
	w.rebuild_now()
	look_text(w.wizard_title(), where + " title")


func test_no_package() -> void:
	var w := WizardCreate.make({})
	add_child(w)
	w.rebuild_now()
	await frames()
	look(w, "creation without package")
	for sid: String in w.step_ids():
		w.cur = w.index_of(sid)
		w.rebuild_now()
		await frames(1)
		look(w, "creation without package, page " + sid)
	w.queue_free()
	# a legacy character taken over as a free sheet (its rules package is not installed) and its issues bar
	var id := legacy("legacy_brom")
	var h := host()
	await frames(1)
	h.call("edit", id)
	await frames()
	look(h, "free sheet without rules package")
	var bar := h.call("issues_bar") as SheetIssuesBar
	check(bar != null, "issues bar")
	if bar != null:
		for g: Dictionary in bar.entries():
			look_text(str(g.get("title", "")), "issues bar group")
			for r: Dictionary in g.get("rows", []):
				look_text(str(r.get("text", "")), "issues bar row " + str(g.get("id", "")))
				for a: Variant in r.get("actions", []):
					if a is Array and not (a as Array).is_empty():
						look_text(str(a[0]), "issues bar action")
		var offer := bar.show_offer()
		await frames()
		if offer != null:
			look(offer, "rules offer")
	await done(h)


func test_wizard_2024() -> void:
	var w := WizardCreate.make({})
	add_child(w)
	w.set_step_value("rules", "name", "Brom")
	w.set_step_value("rules", "rules", "dnd5e-2024")
	w.set_step_value("rules", "helper", true)
	w.set_step_value("rules", "level", 3)
	goto(w, "class")
	w.set_step_value("class", "class", "fighter")
	goto(w, "background")
	w.set_step_value("background", "ref", "soldier")
	w.set_step_value("background", "asi", {"str": 2, "con": 1})
	w.set_step_value("background", "choice:background:soldier:tool", ["gaming-set-dice"])
	fill(w, "background", (w.step("background") as StepBackground).mine)
	goto(w, "species")
	w.set_step_value("species", "ref", "dwarf")
	goto(w, "abilities")
	w.set_step_value("abilities", "base", (w.step("abilities") as StepAbilities).recommended("fighter"))
	goto(w, "options")
	w.set_step_value("options", "choice:fighter:skills", ["athletics", "perception"])
	w.set_step_value("options", "choice:fighter:fighting-style", ["great-weapon-fighting"])
	w.set_step_value("options", "choice:fighter:mastery", ["greatsword", "flail", "javelin"])
	await look_pages(w, "2024 fighter")
	# every remaining page with its first allowed values
	var guard := 0
	while w.current() != "summary" and guard < 30:
		guard += 1
		var sid := w.current()
		var st: Variant = w.step(sid)
		if st != null and st.has_method("choice_filter"):
			fill(w, sid, st.call("choice_filter"))
		elif st is StepBackground:
			fill(w, sid, (st as StepBackground).mine)
		if sid == "equipment":
			w.set_step_value("equipment", "class", {"option": "A"})
			w.set_step_value("equipment", "background", {"option": "A"})
		w.rebuild_now()
		await frames(1)
		look(w, "2024 fighter page " + sid)
		if not w.next():
			look(w, "2024 fighter page " + sid)
			for e: Variant in w.step_errors():
				look_text(str(e), "2024 fighter errors " + sid)
			break
	await look_pages(w, "2024 fighter")
	w.queue_free()


## The pages with Eldritch Invocations and Metamagic (2024 warlock level 2, 2024 sorcerer level 2, 2014 warlock level 3).
func test_wizard_options() -> void:
	for spec: Array in [["dnd5e-2024", "warlock", "sage", {"cha": 2, "con": 1}, "human", 2], ["dnd5e-2024", "sorcerer", "sage", {"cha": 2, "con": 1}, "human", 2],
			["dnd5e-2014", "warlock", "acolyte", {}, "human", 3], ["dnd5e-2014", "sorcerer", "acolyte", {}, "human", 3]]:
		var w := WizardCreate.make({})
		add_child(w)
		w.set_step_value("rules", "name", "Morgana")
		w.set_step_value("rules", "rules", str(spec[0]))
		w.set_step_value("rules", "helper", true)
		w.set_step_value("rules", "level", int(spec[5]))
		var where := "%s %s" % [spec[0], spec[1]]
		var guard := 0
		while w.current() != "summary" and guard < 30:
			guard += 1
			var sid := w.current()
			match sid:
				"class":
					w.set_step_value("class", "class", str(spec[1]))
				"background":
					w.set_step_value("background", "ref", str(spec[2]))
					if not (spec[3] as Dictionary).is_empty():
						w.set_step_value("background", "asi", spec[3])
					fill(w, sid, (w.step(sid) as StepBackground).mine)
				"species":
					w.set_step_value("species", "ref", str(spec[4]))
				"abilities":
					w.set_step_value("abilities", "base", (w.step("abilities") as StepAbilities).recommended(str(spec[1])))
				"equipment":
					w.set_step_value("equipment", "class", {"option": "A"})
					w.set_step_value("equipment", "background", {"option": "A"})
			var st: Variant = w.step(sid)
			if st != null and st.has_method("choice_filter"):
				fill(w, sid, st.call("choice_filter"))
			w.rebuild_now()
			await frames(1)
			look(w, where + " page " + sid)
			if not w.next():
				for e: Variant in w.step_errors():
					look_text(str(e), where + " errors " + sid)
				break
		look(w, where + " page " + w.current())
		w.queue_free()


## The assistant windows themselves (title, Back / Next / Finish / Cancel).
func test_wizard_dialogs() -> void:
	var host := Node.new()
	add_child(host)
	var w := WizardCreate.open(host, {})
	await frames()
	if w != null and w.dialog() != null:
		look(w.dialog(), "creation assistant window")
		look_text(w.dialog().title, "creation assistant title")
		w.dialog().hide()
		w.cancel()
		await frames(1)
	var id := character(rs24, "warlock", 1, "Fenja")
	var s := SheetSession.open(id)
	var wl := WizardLevel.open(host, s)
	await frames()
	if wl != null and wl.dialog() != null:
		look(wl.dialog(), "level-up assistant window")
		look_text(wl.dialog().title, "level-up assistant title")
		wl.dialog().hide()
		wl.cancel()
		await frames(1)
	for long: bool in [false, true]:
		var rd := RestDialog.open(host, s, long)
		await frames()
		if rd != null and rd.dialog != null:
			look(rd.dialog, "rest window " + ("long" if long else "short"))
			look_text(rd.dialog.title, "rest window title")
			rd.dialog.hide()
			rd.dialog.queue_free()
			await frames(1)
	await frames()
	s.close()
	host.queue_free()
	await frames()


func test_wizard_2014() -> void:
	var w := WizardCreate.make({})
	add_child(w)
	w.set_step_value("rules", "name", "Oldrin")
	w.set_step_value("rules", "rules", "dnd5e-2014")
	w.set_step_value("rules", "helper", true)
	w.set_step_value("rules", "level", 1)
	var guard := 0
	while w.current() != "summary" and guard < 30:
		guard += 1
		var sid := w.current()
		match sid:
			"class":
				w.set_step_value("class", "class", "cleric")
			"species":
				w.set_step_value("species", "ref", "dwarf")
			"background":
				w.set_step_value("background", "ref", "acolyte")
				fill(w, sid, (w.step(sid) as StepBackground).mine)
			"abilities":
				w.set_step_value("abilities", "base", (w.step("abilities") as StepAbilities).recommended("cleric"))
			"equipment":
				w.set_step_value("equipment", "class", {"option": "A"})
				w.set_step_value("equipment", "background", {"option": "A"})
		var st: Variant = w.step(sid)
		if st != null and st.has_method("choice_filter"):
			fill(w, sid, st.call("choice_filter"))
		w.rebuild_now()
		await frames(1)
		look(w, "2014 cleric page " + sid)
		if not w.next():
			for e: Variant in w.step_errors():
				look_text(str(e), "2014 cleric errors " + sid)
			break
	look(w, "2014 cleric page " + w.current())
	w.queue_free()


func test_level_up() -> void:
	for spec: Array in [[rs24, "warlock", 1], [rs24, "sorcerer", 1], [rs24, "fighter", 3], [rs14, "warlock", 2], [rs14, "wizard", 3]]:
		var id := character(spec[0], str(spec[1]), int(spec[2]), "Stufe")
		var s := SheetSession.open(id)
		var w := WizardLevel.make(s)
		add_child(w)
		w.set_step_value("hp", "hp_how", "avg")
		for sid: String in w.step_ids():
			w.cur = w.index_of(sid)
			w.rebuild_now()
			await frames(1)
			look(w, "level-up %s %s page %s" % [(spec[0] as RuleSet).id, spec[1], sid])
			for e: Variant in w.step_errors(sid):
				look_text(str(e), "level-up errors " + sid)
		look_text(w.wizard_title(), "level-up title")
		w.queue_free()
		s.close()

# ================================================================ sheets

func character(rs: RuleSet, cls: String, level: int, char_name: String) -> String:
	var doc := CharBuild.new_doc(char_name, rs.id, rs.id, true)
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": STD}), "set_abilities")
	if rs.id == "dnd5e-2024":
		doc = _ok(CharBuild.set_species(doc, rs, {"ref": "dwarf"}), "species")
		doc = _ok(CharBuild.set_background(doc, rs, {"ref": "sage", "asi": {"int": 2, "con": 1}}), "background")
	for i in level:
		doc = _ok(CharBuild.add_level(doc, rs, {"class": cls, "hp_how": "avg"}), "add_level %s %d" % [cls, i + 1])
	Campaigns.save_character(doc)
	return str(doc["id"])


func legacy(file: String) -> String:
	var d: Variant = Store.read_json("res://tests/fixtures/sheets/%s.json" % file)
	check(d is Dictionary, "fixture %s" % file)
	var doc: Dictionary = Model.fill((d as Dictionary).duplicate(true), Model.character())
	doc.erase("sheet")
	Campaigns.save_character(doc)
	return str(doc["id"])


func _ok(r: Dictionary, what: String) -> Dictionary:
	if not bool(r.get("ok", false)):
		failures += 1
		print("TEST FAIL: %s refused: %s" % [what, str(r.get("error", ""))])
		return r.get("doc", {}) if r.get("doc") is Dictionary and not (r["doc"] as Dictionary).is_empty() else {}
	return r["doc"]


func host() -> ScrollContainer:
	var h: ScrollContainer = (load(HOST) as GDScript).new()
	h.size = Vector2(1180, 760)
	add_child(h)
	return h


func done(h: Node) -> void:
	if is_instance_valid(h):
		h.call("flush")
		h.queue_free()
	await frames(2)


func test_sheets() -> void:
	var ids := {"2024 warlock": character(rs24, "warlock", 5, "Morgana"), "2024 fighter": character(rs24, "fighter", 3, "Brom"),
		"2014 sorcerer": character(rs14, "sorcerer", 3, "Oldrin"), "2024 wizard": character(rs24, "wizard", 3, "Elara")}
	# invocations / metamagic chosen, so the features show "Chosen: …"
	var free := CharBuild.new_doc("Freya", "", "free", false)
	Campaigns.save_character(free)
	ids["free"] = str(free["id"])
	for label: String in ids:
		for kind: String in ["tabs", "paper"]:
			App.set_setting("sheet_view_edit", kind)
			var h := host()
			await frames(1)
			h.call("edit", str(ids[label]))
			await frames()
			var v: SheetView = h.call("view")
			# no second, automatic translation inside the sheet: the save caption stays what I18n.t made of it
			var cap := v.find_child("SaveCaption", true, false) as Label if v != null else null
			if cap != null:
				check(not cap.can_auto_translate(), "%s: no automatic translation inside the sheet" % label)
				check(cap.text in ["RW", "Rettungswurf"], "%s: the saving throw caption reads %s" % [label, cap.text])   # i18n-ok
			if v is SheetViewTabs:
				for k: String in (v as SheetViewTabs).tab_keys():
					(v as SheetViewTabs).select_tab(k)
					await frames(2)
					look(h, "%s tabs/%s" % [label, k])
					look_text((v as SheetViewTabs).tab_title(k), "tab title")
			else:
				look(h, "%s %s" % [label, kind])
			var tb := h.call("toolbar") as SheetToolbar
			if tb != null:
				look(tb, label + " toolbar")
			var bar := h.call("issues_bar") as SheetIssuesBar
			if bar != null and kind == "tabs":
				# the pickers of the open choices (invocations, metamagic, fighting style, skills …)
				for o: Variant in H_arr((h.call("session") as SheetSession).derived.get("choices_open")):
					if str((o as Dictionary).get("kind", "")) in ["asi_or_feat", "boon", "background_asi"]:
						continue                 # these open the level-up assistant (looked at on its own)
					var dlg := bar.open_choice(o)
					if dlg != null:
						await frames(1)
						look(dlg, "%s choice picker %s" % [label, (o as Dictionary).get("id", "")])
						dlg.hide()
						dlg.queue_free()
						await frames(1)
			await done(h)
		var win_host := Node.new()
		add_child(win_host)
		var win := SheetWindow.open(win_host, str(ids[label]), "play")
		await frames()
		if win != null:
			look(win, label + " play window")
		SheetWindow.close_all()
		win_host.queue_free()
		await frames(1)
		var s := SheetSession.open(str(ids[label]))
		for kind: String in ["table", "sidebar"]:
			var holder := Control.new()
			holder.size = Vector2(1400, 900)
			add_child(holder)
			var v2 := SheetViews.make(kind, s, "play")
			holder.add_child(v2)
			v2.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			await frames()
			look(v2, "%s play %s" % [label, kind])
			holder.queue_free()
		s.close()
	App.set_setting("sheet_view_edit", "tabs")


func test_migration() -> void:
	for f: String in ["legacy_brom", "legacy_defaults", "legacy_mismatch", "legacy_fuzzy"]:
		var id := legacy(f)
		var h := host()
		await frames(1)
		h.call("edit", id)
		await frames()
		look(h, "migrated " + f)
		var bar := h.call("issues_bar") as SheetIssuesBar
		if bar != null:
			for g: Dictionary in bar.entries():
				look_text(str(g.get("title", "")), "issues bar group " + f)
				for r: Dictionary in g.get("rows", []):
					look_text(str(r.get("text", "")), "issues bar row %s/%s" % [f, g.get("id", "")])
					for a: Variant in r.get("actions", []):
						if a is Array and not (a as Array).is_empty():
							look_text(str(a[0]), "issues bar action " + f)
		await done(h)


func test_rest_print_snapshot() -> void:
	var id := character(rs24, "warlock", 3, "Rasta")
	var s := SheetSession.open(id)
	for long: bool in [false, true]:
		var rd := RestDialog.make(s, long)
		add_child(rd)
		await frames()
		look(rd, "rest dialog " + ("long" if long else "short"))
		rd.queue_free()
	var html := SheetPrint.document(id)
	var plain := RegEx.create_from_string("(?s)<style.*?</style>|<script.*?</script>").sub(html, "", true)
	plain = RegEx.create_from_string("<[^>]+>").sub(plain, "\n", true)
	for line in plain.split("\n"):
		look_text(line.replace("&nbsp;", " ").replace("&amp;", "&"), "print HTML")
	for kind: String in ["compact", "full"]:
		var snap := SheetSnapshot.build(id, kind)
		_look_snap(snap, "phone sheet " + kind)
	s.close()


## Texts of a snapshot meant for display ("label", "title", "text", "name", "value" strings).
func _look_snap(v: Variant, where: String) -> void:
	if v is Dictionary:
		for k: Variant in v:
			var x: Variant = v[k]
			if x is String and str(k) in ["label", "title", "text", "caption", "hint", "head", "note", "summary"]:
				look_text(str(x), "%s .%s" % [where, k])
			else:
				_look_snap(x, where)
	elif v is Array:
		for x: Variant in v:
			_look_snap(x, where)


## The texts the phone sheet gets from the app (RemoteStrings: the web app asks for them in the app language).
func test_phone_strings() -> void:
	var tbl := RemoteStrings.table()
	for k: Variant in tbl:
		var en := str(k)
		var base := en.substr(0, en.find("##")) if en.contains("##") else en
		if str(tbl[k]) == base and keys.has(base):
			found[base] = "phone strings, not translated"
		look_text(str(tbl[k]), "phone strings")


## Section names of bare widgets (folded sections of the table view).
func test_widget_titles() -> void:
	for w: String in SheetWidgets.TITLES:
		var t := SheetWidgets.title_of(w)
		check(not t.is_empty(), "widget title of %s" % w)
		look_text(t, "widget title " + w)


func H_arr(v: Variant) -> Array:
	return v if v is Array else []


func test_settings_first_rules() -> void:
	var card := SheetSettingsCard.build()
	add_child(card)
	await frames()
	look(card, "settings card")
	card.queue_free()
	var sec := FirstRules.section()
	add_child(sec)
	await frames()
	look(sec, "first start rules step")
	sec.queue_free()
	for c: String in FirstRules.CHOICES:
		look_text(FirstRules.choice_label(c), "first start choice")
		look_text(FirstRules.attribution_text(c), "first start attribution")
	look_text(FirstRules.later_hint(), "first start hint")
