class_name SheetRulesOffer
extends VBoxContainer
## The shared "install the rules package" control (design 3.1, 3.6, 5.6): wherever the rules helper is needed but its
## package is missing (issues bar, toolbar, creation assistant, level-up), it says "The rules helper needs the rules
## package “5E 2024 (SRD 5.2.1)”." and installs the official package in place (RuleSets.offers + install_official).
## States: loading (asking the index), ready (Install), installing, installed, offline (index not reachable: Try again,
## Install from file …), none (the id is not an official package: Install from file …), failed (error + Try again).
## Emits `installed(rules_id)` once the package is installed.

signal installed(rules_id: String)

var rules_id := ""
var state := ""
var offer: Dictionary = {}
var last_error := ""
var _text: Label
var _status: Label
var _buttons: HFlowContainer


## The control for a rules id; it asks the index by itself once it is shown (await-free for the caller).
static func make(id: String) -> SheetRulesOffer:
	var o := SheetRulesOffer.new()
	o.rules_id = id
	o._build()
	return o


func _ready() -> void:
	if state.is_empty():
		refresh()


func _build() -> void:
	add_theme_constant_override("separation", UI.s(6))
	name = "SheetRulesOffer"
	_text = UI.muted(I18n.t("The rules helper needs the rules package “%s”.") % RuleSets.known_title(rules_id), true)
	_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_status = UI.muted("", true)
	_status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_status.visible = false
	_buttons = UI.flow([], 8)
	add_child(UI.hbox([UI.icon_rect("book-open", 18, AppTheme.WARNING), UI.expand(_text, true, false)], 8))
	add_child(_status)
	add_child(_buttons)


## Ask the index again (await) and show the matching state.
func refresh() -> void:
	if RuleSets.is_installed(rules_id):
		_set_state("installed")
		return
	_set_state("loading")
	var offers: Array[Dictionary] = await RuleSets.offers()
	if not is_instance_valid(self):
		return
	if RuleSets.is_installed(rules_id):
		_set_state("installed")
		return
	offer = {}
	for o: Dictionary in offers:
		if str(o.get("id", "")) == rules_id:
			offer = o
	if offer.is_empty():
		_set_state("offline" if not OfficialPacks.is_loaded() else "none")
	else:
		_set_state("ready")


## Install the offered package (await). -> RuleSets.install_official result ({ok:false} without an offer)
func install() -> Dictionary:
	if offer.is_empty():
		return {"ok": false, "id": "", "version": "", "error": I18n.t("The rules package is not offered.")}
	_set_state("installing")
	var r: Dictionary = await RuleSets.install_official(offer)
	if not is_instance_valid(self):
		return r
	if bool(r.get("ok", false)):
		_set_state("installed")
		installed.emit(rules_id)
	else:
		last_error = str(r.get("error", ""))
		_set_state("failed")
	return r


## Install a rules package file the user picked (also for ids the index does not offer).
func install_file(path: String) -> Dictionary:
	var r := RuleSets.install_file(path, "file")
	if bool(r.get("ok", false)) and RuleSets.is_installed(rules_id):
		_set_state("installed")
		installed.emit(rules_id)
	elif not bool(r.get("ok", false)):
		last_error = str(r.get("error", ""))
		_set_state("failed")
	else:
		last_error = I18n.t("The file holds the rules package “%s”, not “%s”.") % [str(r.get("id", "")), RuleSets.known_title(rules_id)]
		_set_state("failed")
	return r


func _set_state(s: String) -> void:
	state = s
	UI.clear(_buttons)
	_status.visible = true
	_text.visible = s != "installed"
	match s:
		"loading":
			_status.text = I18n.t("Looking for the rules package …")
		"ready":
			var bytes := int(offer.get("size", 0))
			_status.text = (I18n.t("Size: %s") % String.humanize_size(bytes)) if bytes > 0 else ""
			_status.visible = bytes > 0
			_buttons.add_child(UI.primary(I18n.t("Install"), "download", func() -> void: install()))
		"installing":
			_status.text = I18n.t("Installing the rules package …")
		"installed":
			_status.text = I18n.t("The rules package “%s” is installed.") % RuleSets.known_title(rules_id)
		"offline":
			_status.text = I18n.t("The list of rules packages could not be loaded. Check the internet connection; you can still install a package file.")
			_buttons.add_child(UI.button(I18n.t("Try again"), "refresh-cw", func() -> void: refresh(), "Flat"))
			_buttons.add_child(_file_button())
		"none":
			_status.text = I18n.t("This rules package is not offered for download. Install it from a file.")
			_buttons.add_child(_file_button())
		"failed":
			_status.text = last_error
			_buttons.add_child(UI.button(I18n.t("Try again"), "refresh-cw", func() -> void: refresh(), "Flat"))
			_buttons.add_child(_file_button())


func _file_button() -> Button:
	return UI.button(I18n.t("Install from file …"), "folder-open", func() -> void:
		UI.pick_file(self, func(p: String) -> void: install_file(p), "open", ["*.json;" + I18n.t("Rules packages")], I18n.t("Install rules package")), "Flat")
