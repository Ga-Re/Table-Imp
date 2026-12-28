class_name FirstRules
extends RefCounted
## First start: which rules package the character sheets get (the rules helper needs one; nothing is built in).
## The welcome page shows the choice (section()); "Get started" remembers it (remember()); after the window is built
## in the new workspace StartChecks installs it once (install_pending()), with a toast per package.
##
## Choices: "2024" (preselected), "2014", "both", "none" ("Not now"). The rules packages are the official index entries
## of type rules_data (RuleSets.offers / install_official, the same way as Settings → Character sheets).
## The rules for new characters (setting RuleSets.DEFAULT_SETTING) follow the choice: 2014 → dnd5e-2014,
## 2024 and both → dnd5e-2024; "Not now" leaves the setting alone. The compendium is chosen on its own page.
##
## Rules content: System Reference Document 5.2.1 / 5.1 by Wizards of the Coast LLC, CC BY 4.0.

const CHOICES := ["2024", "2014", "both", "none"]
## Device setting: the choice made on the welcome page that still has to be installed ("" = nothing pending).
const PENDING_SETTING := "first_run_rules"
## Short attribution per rules id, shown under the choice.
const ATTRIBUTION := {
	"dnd5e-2024": "Material from the System Reference Document 5.2.1 by Wizards of the Coast LLC, licensed under CC BY 4.0.",
	"dnd5e-2014": "Material from the System Reference Document 5.1 by Wizards of the Coast LLC, licensed under CC BY 4.0.",
}

## The choice on the welcome page; static, so it survives the rebuild of the page for another language or design.
static var chosen := "2024"
## State of the index on the welcome page: "" (not asked yet) | "loading" | "ok" | "offline". Offline, the download is
## skipped (nothing is remembered to install); the rules for new characters are still set.
static var index_state := ""


## Rules ids of a choice, in install order.
static func ids_for(choice: String) -> Array[String]:
	match choice:
		"2024":
			return ["dnd5e-2024"]
		"2014":
			return ["dnd5e-2014"]
		"both":
			return ["dnd5e-2024", "dnd5e-2014"]
	return []


## The rules id new characters get after this choice ("" = leave the setting as it is).
static func default_rules_for(choice: String) -> String:
	match choice:
		"2014":
			return "dnd5e-2014"
		"2024", "both":
			return "dnd5e-2024"
	return ""


## "Get started": set the rules for new characters and remember what to install after the start (not when the index
## could not be read on the welcome page: offline the download is skipped).
static func remember(choice: String) -> void:
	if not choice in CHOICES:
		choice = "none"
	var def := default_rules_for(choice)
	if not def.is_empty():
		App.set_setting(RuleSets.DEFAULT_SETTING, def)
	App.set_setting(PENDING_SETTING, "" if choice == "none" or index_state == "offline" else choice)


## Install the rules packages remembered on the welcome page (await), once: the pending choice is cleared afterwards,
## also when the download fails (the toast points to Settings → Character sheets). Packages already in the workspace are skipped.
## -> [{id, ok, error}] (one per package that was to be installed; [] when nothing was pending)
static func install_pending() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var choice := str(App.get_setting(PENDING_SETTING, ""))
	if choice.is_empty():
		return out
	var want: Array[String] = []
	for id: String in ids_for(choice):
		if not RuleSets.is_installed(id):
			want.append(id)
	if want.is_empty():
		App.set_setting(PENDING_SETTING, "")
		return out
	var offers: Array[Dictionary] = await RuleSets.offers()
	for id: String in want:
		var offer: Dictionary = {}
		for o: Dictionary in offers:
			if str(o.get("id", "")) == id:
				offer = o
		var title := RuleSets.known_title(id)
		if offer.is_empty():
			var why := I18n.t("The rules package “%s” could not be downloaded: there is no internet connection or it is not offered.") % title
			App.toast(why + " " + later_hint(), "warning")
			out.append({"id": id, "ok": false, "error": why})
			continue
		App.toast(I18n.t("Downloading “%s” …") % title, "info")
		var r: Dictionary = await RuleSets.install_official(offer)
		if bool(r.get("ok", false)):
			App.toast(I18n.t("The rules package “%s” is installed.") % title, "success")
		else:
			App.toast(str(r.get("error", "")) + " " + later_hint(), "error")
		out.append({"id": id, "ok": bool(r.get("ok", false)), "error": str(r.get("error", ""))})
	App.set_setting(PENDING_SETTING, "")
	return out


## Where the rules packages can be installed later (translated).
static func later_hint() -> String:
	return I18n.t("You can install rules packages later in Settings → Character sheets.")


## Download size of a choice from the index entries ([] while unknown) in bytes; 0 = unknown.
static func size_of(choice: String, entries: Array) -> int:
	var total := 0
	for id: String in ids_for(choice):
		var found := false
		for e: Variant in entries:
			if e is Dictionary and str((e as Dictionary).get("id", "")) == id:
				total += int((e as Dictionary).get("size", 0))
				found = true
		if not found:
			return 0
	return total


## The label of a choice, with its download size when known (translated).
static func choice_label(choice: String, entries: Array = []) -> String:
	var text := ""
	match choice:
		"2024":
			text = str(RuleSets.OFFICIAL_TITLES["dnd5e-2024"])
		"2014":
			text = str(RuleSets.OFFICIAL_TITLES["dnd5e-2014"])
		"both":
			text = I18n.t("Both##rules")
		_:
			return I18n.t("Not now")
	var size := size_of(choice, entries)
	return text + (" · " + String.humanize_size(size) if size > 0 else "")


## The attribution lines of a choice (translated), one per SRD; "" for "Not now".
static func attribution_text(choice: String) -> String:
	var lines := PackedStringArray()
	for id: String in ids_for(choice):
		lines.append(I18n.t(str(ATTRIBUTION[id])))
	return "\n".join(lines)


## The rules section of the welcome page: the four choices (radio buttons), sizes and attribution. The index is read
## in the background; offline the section says that the packages can be installed later.
static func section() -> Control:
	var box := UI.vbox([], 8)
	box.name = "FirstRules"
	box.add_child(UI.h3(I18n.t("Rules for character sheets")))
	box.add_child(UI.muted(I18n.t("The rules helper of the character sheets (choices, values, level-up) works with a rules package. Which one should be downloaded after the start? New characters use it."), true))
	var group := ButtonGroup.new()
	var row := UI.flow([], 16)
	row.name = "Choices"
	var buttons := {}
	var attribution := UI.label("", "Small")
	attribution.name = "Attribution"
	attribution.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	attribution.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	attribution.add_theme_color_override("font_color", AppTheme.FAINT)
	var status := UI.muted("", true)
	status.name = "Status"
	status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	for c: String in CHOICES:
		var b := CheckBox.new()
		b.name = "Choice_" + c
		b.button_group = group
		b.toggle_mode = true
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.text = choice_label(c)
		b.button_pressed = c == chosen
		b.toggled.connect(func(on: bool) -> void:
			if on:
				chosen = c
				attribution.text = attribution_text(c)
				attribution.visible = not attribution.text.is_empty())
		buttons[c] = b
		row.add_child(b)
	box.add_child(row)
	attribution.text = attribution_text(chosen)
	attribution.visible = not attribution.text.is_empty()
	box.add_child(attribution)
	box.add_child(status)
	var note := UI.label(I18n.t("The compendium (spells, monsters, rules texts) is set up separately on the Compendium page."), "Small")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(note)
	_load_sizes(box, buttons, status)
	return box


static func _load_sizes(box: Control, buttons: Dictionary, status: Label) -> void:
	# headless runs (tests, tools) never go online by themselves; tests that want the index set the fetch seam
	if App.is_headless() and not OfficialPacks.fetch_override.is_valid():
		status.visible = false
		return
	status.text = I18n.t("Looking for rules packages …")
	index_state = "loading"
	var entries: Array = await OfficialPacks.entries(RuleSets.INDEX_TYPE)
	index_state = "ok" if not entries.is_empty() else "offline"
	if not is_instance_valid(box):
		return
	if entries.is_empty():
		status.text = I18n.t("The rules packages could not be found (no internet connection?). They are skipped now.") + " " + later_hint()
		return
	status.text = ""
	status.visible = false
	for c: String in buttons:
		(buttons[c] as CheckBox).text = choice_label(c, entries)
