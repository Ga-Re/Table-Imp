class_name SheetSettingsCard
extends VBoxContainer
## Settings → Content → "Character sheets" (design 5.4): which view each place uses, printing, defaults for new
## characters, the rules packages (official offers: Install / Update / Remove, or from a file) and the sheet templates
## (origin, version, "Rules package missing", install from a file, more in the marketplace, export, remove).
## All values are app-wide device settings (App.get_setting); the sheet views follow App.setting_changed.

## [setting key, English label, [[value, English label]], default]
const PLACES := [
	["sheet_view_edit", "Edit & view", [["tabs", "Tabs"], ["paper", "Paper sheet"], ["table", "Game table"], ["sidebar", "Sidebar##sheet"]], "tabs"],
	["sheet_view_play", "In play", [["tabs", "Tabs"], ["paper", "Paper sheet"], ["table", "Game table"], ["sidebar", "Sidebar##sheet"]], "table"],
	["sheet_view_print", "Print / PDF", [["paper", "Official page layout"], ["full", "All sections in one flow"], ["compact", "Short sheet"]], "paper"],
	["sheet_view_remote", "Player phones", [["compact", "Compact"], ["full", "All sections expanded"]], "compact"],
]
const HP_MODES := [["ask", "Ask each time"], ["avg", "Average"], ["roll", "Roll"], ["max", "Maximum (house rule)"]]
const PAPERS := [["a4", "A4##paper"], ["letter", "Letter##paper"]]
const DEFAULTS := {"sheet_view_edit": "tabs", "sheet_view_play": "table", "sheet_view_print": "paper", "sheet_view_remote": "compact",
	"sheet_print_auto": true, "sheet_default_rules": "dnd5e-2024", "sheet_helper_default": true, "sheet_hp_mode": "ask"}

var offers: Array[Dictionary] = []
var offers_state := ""                   # "" | loading | ok | offline
var busy := false
var _rules_box: VBoxContainer
var _tmpl_box: VBoxContainer
var _status: Label
var _dirty := false


## The card for the Content tab.
static func build() -> Control:
	var body := SheetSettingsCard.new()
	var card := UI.card(I18n.t("Character sheets"), body, [], "file-text")
	card.name = "SheetSettingsCard"
	return card


## A sheet setting with its default (paper: A4, Letter where the app speaks English and the system is set to the US).
static func setting(key: String) -> Variant:
	if key == "sheet_paper":
		return App.get_setting(key, default_paper())
	if key.begins_with(SheetTemplates.SETTING_PREFIX):
		return App.get_setting(key, "")
	return App.get_setting(key, DEFAULTS.get(key))


## Default paper: A4 for German, else Letter (design 5.4).
static func default_paper() -> String:
	return "a4" if I18n.language == "de" or OS.get_locale_language() == "de" else "letter"


func _init() -> void:
	name = "SheetSettings"
	add_theme_constant_override("separation", UI.s(10))
	_build_settings()
	_rules_box = UI.vbox([], 8)
	_rules_box.name = "RulesPackages"
	_tmpl_box = UI.vbox([], 8)
	_tmpl_box.name = "SheetTemplates"
	_status = UI.muted("", true)
	_status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_status.visible = false
	add_child(_heading(I18n.t("Rules packages"), "book-open"))
	add_child(UI.muted(I18n.t("The rules helper works with an installed rules package (SRD content under CC BY 4.0). Without one, sheets are filled in by hand."), true))
	add_child(_rules_box)
	add_child(_heading(I18n.t("Templates"), "file-text"))
	add_child(_tmpl_box)
	add_child(_status)
	_fill_rules()
	_fill_templates()


func _enter_tree() -> void:
	for sig: Signal in [RuleSets.bus().changed, SheetTemplates.bus().changed, Packages.bus().changed]:
		if not sig.is_connected(_mark_dirty):
			sig.connect(_mark_dirty)
	if offers_state.is_empty():
		load_offers()
	else:
		_mark_dirty()                     # something may have changed while the card was away


func _exit_tree() -> void:
	for sig: Signal in [RuleSets.bus().changed, SheetTemplates.bus().changed, Packages.bus().changed]:
		if sig.is_connected(_mark_dirty):
			sig.disconnect(_mark_dirty)

# ================================================================ settings

func _build_settings() -> void:
	add_child(_heading(I18n.t("View per place"), "layout-dashboard"))
	add_child(UI.muted(I18n.t("Every place can show the sheet its own way; all of them show the same character."), true))
	for p: Array in PLACES:
		var items: Array = (p[2] as Array).map(func(x: Array) -> Array: return [I18n.t(str(x[1])), str(x[0])])
		add_child(_row(I18n.t(str(p[1])), _option(str(p[0]), items)))
	add_child(_heading(I18n.t("Printing"), "file"))
	add_child(_row(I18n.t("Paper"), _option("sheet_paper", PAPERS.map(func(x: Array) -> Array: return [I18n.t(str(x[1])), str(x[0])]))))
	add_child(_toggle("sheet_print_auto", I18n.t("Open the print dialog of the browser automatically")))
	add_child(_heading(I18n.t("New characters"), "user-plus"))
	var rules_items: Array = RuleSets.OFFICIAL.map(func(id: String) -> Array: return [RuleSets.known_title(id), id])
	add_child(_row(I18n.t("Rules##sheet"), _option("sheet_default_rules", rules_items)))
	add_child(_toggle("sheet_helper_default", I18n.t("Rules helper on for new characters")))
	add_child(_row(I18n.t("Hit points on level-up"), _option("sheet_hp_mode", HP_MODES.map(func(x: Array) -> Array: return [I18n.t(str(x[1])), str(x[0])]))))
	add_child(UI.muted(I18n.t("“Maximum” is only offered while the campaign's house rule “Maximum hit points on level-up” is on; otherwise the assistant asks."), true))


func _option(key: String, items: Array) -> OptionButton:
	var o := UI.option(items, setting(key), func(v: Variant) -> void: App.set_setting(key, v))
	o.name = key
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return o


func _toggle(key: String, text: String) -> CheckButton:
	var t := UI.toggle(text, bool(setting(key)), func(on: bool) -> void: App.set_setting(key, on))
	t.name = key
	t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return t


func _row(text: String, c: Control) -> Control:
	var r := UI.form_row(text, c, 210)
	for l: Node in r.find_children("*", "Label", true, false):
		(l as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return r


func _heading(text: String, icon_name: String) -> Control:
	var l := UI.label(text, "Bold")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return UI.hbox([UI.icon_rect(icon_name, 16, AppTheme.ACCENT), l], 8)


func _badge(text: String, color: Color) -> Label:
	var l := UI.label(text, "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", color)
	return l


func _wrap(text: String, variation: String = "") -> Label:
	var l := UI.label(text, variation)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = UI.s(160)
	return l


func _mark_dirty() -> void:
	if _dirty:
		return
	_dirty = true
	_refill.call_deferred()


func _refill() -> void:
	_dirty = false
	if not is_inside_tree():
		return
	for o: Dictionary in offers:
		RuleSets.mark_offer(o)
	_fill_rules()
	_fill_templates()


func _say(text: String, warn: bool = false) -> void:
	_status.text = text
	_status.visible = not text.is_empty()
	_status.add_theme_color_override("font_color", AppTheme.WARNING if warn else AppTheme.SUCCESS)

# ================================================================ rules packages

## Ask the index for the official rules packages (await); fills the list.
func load_offers() -> void:
	offers_state = "loading"
	_fill_rules()
	offers = await RuleSets.offers()
	offers_state = "ok" if OfficialPacks.is_loaded() else "offline"
	if is_instance_valid(_rules_box):
		_fill_rules()


## The offer of a rules id ({} = none).
func offer_of(id: String) -> Dictionary:
	for o: Dictionary in offers:
		if str(o.get("id", "")) == id:
			return o
	return {}


## Install or update an official offer (await). -> RuleSets.install_official result
func install_offer(o: Dictionary) -> Dictionary:
	busy = true
	_fill_rules()
	var r: Dictionary = await RuleSets.install_official(o)
	busy = false
	RuleSets.mark_offer(o)
	if bool(r.get("ok", false)):
		_say(I18n.t("The rules package “%s” is installed.") % RuleSets.known_title(str(r["id"])))
	else:
		_say(str(r.get("error", "")), true)
	_fill_rules()
	_fill_templates()
	return r


func _fill_rules() -> void:
	if not is_instance_valid(_rules_box):
		return
	UI.clear(_rules_box)
	var ids: Array[String] = []
	for id: String in RuleSets.OFFICIAL:
		ids.append(id)
	for o: Dictionary in offers:
		if not ids.has(str(o["id"])):
			ids.append(str(o["id"]))
	for m: Dictionary in RuleSets.list():
		if not ids.has(str(m["id"])):
			ids.append(str(m["id"]))
	for id: String in ids:
		_rules_box.add_child(_rules_row(id))
	var msg := ""
	match offers_state:
		"loading":
			msg = I18n.t("Looking for rules packages …")
		"offline":
			msg = I18n.t("The list of rules packages could not be loaded. Check the internet connection; you can still install a package file.")
	var foot := UI.flow([], 8)
	if not msg.is_empty():
		_rules_box.add_child(_wrap(msg, "Small"))
	if offers_state == "offline":
		foot.add_child(UI.button(I18n.t("Try again"), "refresh-cw", func() -> void: load_offers(), "Flat"))
	foot.add_child(UI.button(I18n.t("Install from file …"), "folder-open", func() -> void:
		UI.pick_file(self, func(p: String) -> void: install_rules_file(p), "open", ["*.json;" + I18n.t("Rules packages")], I18n.t("Install rules package")), "Flat"))
	_rules_box.add_child(foot)


## One rules package: title, state (not installed / version / own file), Install / Update / Remove.
func _rules_row(id: String) -> Control:
	var o := offer_of(id)
	var meta: Dictionary = {}
	for m: Dictionary in RuleSets.list():
		if str(m["id"]) == id:
			meta = m
	var title := _wrap(RuleSets.known_title(id))
	var state := ""
	if meta.is_empty():
		state = I18n.t("Not installed")
	else:
		state = I18n.t("Version %s") % str(meta.get("version", "?"))
		if str(meta.get("origin", "")) != "official":
			state += " · " + (I18n.t("from a file") if str(meta.get("origin", "")) == "file" else I18n.t("from a package"))
	var info := UI.vbox([title, _badge(state, AppTheme.SUCCESS if not meta.is_empty() else AppTheme.WARNING)], 2)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([UI.icon_rect("book-open", 18, AppTheme.ACCENT), info], 10)
	row.name = "Rules_" + id
	if not o.is_empty():
		if meta.is_empty() or bool(o.get("own", false)):
			var b := UI.primary(I18n.t("Install"), "download", func() -> void: install_offer(o))
			b.disabled = busy
			row.add_child(b)
		elif bool(o.get("update", false)):
			var b := UI.primary(I18n.t("Update to %s") % str(o.get("version", "")), "download", func() -> void: install_offer(o))
			b.disabled = busy
			row.add_child(b)
	if not meta.is_empty():
		row.add_child(UI.button(I18n.t("Remove"), "trash-2", func() -> void:
			UI.confirm(self, I18n.t("Remove rules package?"), remove_rules_question(id), func() -> void: RuleSets.remove(id), I18n.t("Remove")), "Flat"))
	return row


## The confirmation text for removing a rules package (translated).
static func remove_rules_question(id: String) -> String:
	return I18n.t("Remove the rules package “%s”? Characters keep their rules and show their last values; the rules helper is unavailable until it is installed again.") % RuleSets.known_title(id)


## Install a rules package file the user picked.
func install_rules_file(path: String) -> Dictionary:
	var r := RuleSets.install_file(path, "file")
	if bool(r.get("ok", false)):
		_say(I18n.t("The rules package “%s” is installed.") % RuleSets.known_title(str(r["id"])))
	else:
		_say(str(r.get("error", "")), true)
	return r

# ================================================================ templates

func _fill_templates() -> void:
	if not is_instance_valid(_tmpl_box):
		return
	UI.clear(_tmpl_box)
	var groups: Array[String] = ["dnd5e-2024", "dnd5e-2014", ""]
	for t: Dictionary in SheetTemplates.list():
		if not groups.has(str(t["rules"])):
			groups.append(str(t["rules"]))
	for rules: String in groups:
		_tmpl_box.add_child(_group(rules))
	_tmpl_box.add_child(UI.flow([
		UI.button(I18n.t("Install template from file …"), "folder-open", func() -> void:
			UI.pick_file(self, func(p: String) -> void: install_template_file(p), "open",
				["*.timp,*.json;" + I18n.t("Sheet templates")], I18n.t("Install template from file …")), "Flat"),
		UI.button(I18n.t("More templates …"), "store", func() -> void: App.navigate("market", {"category": "sheets"}), "Flat"),
	], 8))


## The templates of one rule set: which one new characters get, and a row per template.
func _group(rules: String) -> Control:
	var list := SheetTemplates.list(rules)
	var head := UI.flow([_heading_small(RuleSets.known_title(rules) if not rules.is_empty() else I18n.t("Without rules (free sheet)"))], 8)
	if not rules.is_empty() and not RuleSets.is_installed(rules):
		head.add_child(_badge(I18n.t("Rules package missing"), AppTheme.WARNING))
	var box := UI.vbox([head], 6)
	box.name = "Group_" + (rules if not rules.is_empty() else "free")
	if list.size() > 1:
		var key := SheetTemplates.SETTING_PREFIX + (rules if not rules.is_empty() else "free")
		var items: Array = list.map(func(t: Dictionary) -> Array: return [str(t["title"]), str(t["id"])])
		var o := UI.option(items, SheetTemplates.for_rules(rules), func(v: Variant) -> void: App.set_setting(key, v))
		o.name = key
		o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(_row(I18n.t("For new characters"), o))
	for t: Dictionary in list:
		box.add_child(_template_row(t))
	return box


func _heading_small(text: String) -> Label:
	var l := UI.label(text, "Bold")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


func _template_row(t: Dictionary) -> Control:
	var id := str(t["id"])
	var origin := str(t["origin"])
	var from := I18n.t("Built in")
	if origin == "file":
		from = I18n.t("from a file")
	elif origin == "package":
		var p := Packages.installed_of(str(t["package_id"]))
		from = I18n.t("from %s##origin") % str(p.get("title", "")) if not str(p.get("title", "")).is_empty() else I18n.t("from a package")
	var info := UI.vbox([_wrap(str(t["title"])), _badge("%s · %s" % [I18n.t("Version %s") % str(t["version"]), from], AppTheme.INFO)], 2)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([info], 8)
	row.name = "Template_" + id
	if origin == "builtin":
		row.add_child(UI.button(I18n.t("Edit a copy"), "copy", func() -> void:
			var r := SheetPacks.duplicate_template(id)
			if bool(r["ok"]):
				_say(I18n.t("Copy saved as %s – edit the JSON file in the workspace folder “sheets”.") % str(r["id"]))
			else:
				_say(str(r["error"]), true), "Flat"))
	else:
		row.add_child(UI.button(I18n.t("Export as package …"), "package", func() -> void: PkgBuildDialog.open(self, [["sheets", id]]), "Flat"))
		row.add_child(UI.button(I18n.t("Remove"), "trash-2", func() -> void: ask_remove_template(id), "Flat"))
	return row


## The confirmation text for removing a template: it names every character that uses it (translated).
static func remove_question(id: String) -> String:
	var t := SheetTemplates.get_template(id)
	var title := t.title() if t != null else id
	var users := SheetPacks.users_of(id)
	if users.is_empty():
		return I18n.t("Remove the template “%s”? No character uses it.") % title
	var names := PackedStringArray(users.map(func(u: Dictionary) -> String: return str(u["name"])))
	return I18n.t("Remove the template “%s”? These characters use it and show the standard sheet of their rules until it is installed again: %s") % [title, ", ".join(names)]


## Ask, then remove an installed template.
func ask_remove_template(id: String) -> void:
	UI.confirm(self, I18n.t("Remove template?"), remove_question(id), func() -> void:
		if SheetPacks.remove(id):
			_say(I18n.t("The template was removed.")), I18n.t("Remove"))


## A template file the user picked: a .timp opens the package preview, a .json installs directly.
func install_template_file(path: String) -> Dictionary:
	if path.get_extension().to_lower() == DmcPack.EXT:
		PkgImportDialog.open(self, path)
		return {"ok": true, "id": "", "error": "", "rules_error": ""}
	var r := SheetPacks.install_json(path)
	if bool(r["ok"]):
		var msg := I18n.t("The template “%s” is installed.") % str(r["id"])
		if not str(r.get("rules_error", "")).is_empty():
			msg += " " + str(r["rules_error"])
		_say(msg, not str(r.get("rules_error", "")).is_empty())
	else:
		_say(str(r["error"]), true)
	return r
