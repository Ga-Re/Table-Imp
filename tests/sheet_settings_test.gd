extends Node
## Settings → Content → "Character sheets" (design 5.4, P7): the card is in the Content tab and writes every sheet
## setting; the official rules package offer (a test index with the computed sha256) installs; Settings → About names the
## installed rules package; removing a template lists the characters that use it; SheetRulesOffer installs in place.
##   DMC_WORKSPACE=<fresh folder> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_settings_test.gd

const RULES_FILE := "res://official-packages/rules-dnd5e-2024.json"
const INDEX := "https://raw.githubusercontent.com/Ga-Re/Table-Imp/main/official-packages/index.json"
const DL := "https://example.invalid/official-packages/rules-dnd5e-2024.json"

var failures := 0
var _online := true
var _bytes := PackedByteArray()
var _index := PackedByteArray()


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	RuleSets.refresh()
	SheetTemplates.refresh()
	_prepare_net()
	OfficialPacks.fetch_override = _fake_net
	OfficialPacks.reset()
	await _test_offer_control()
	await _test_card()
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	print("sheet_settings_test: %d failures" % failures)

# ================================================================ fake network

func _prepare_net() -> void:
	_bytes = FileAccess.get_file_as_bytes(RULES_FILE)
	check(_bytes.size() > 1000, "the 2024 rules package file is there")
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(_bytes)
	var sha := ctx.finish().hex_encode()
	var index := {"entries": [
		{"title": "5E 2024 rules (SRD 5.2.1)", "type": "rules_data", "id": "dnd5e-2024", "system": "dnd5e-2024", "edition": "2024", "version": "1.0.0",
			"download": DL, "size": _bytes.size(), "sha256": sha, "license": "CC-BY-4.0"},
		{"title": "German language", "type": "language", "id": "de", "download": "https://example.invalid/language-de.timp"}]}
	_index = JSON.stringify(index).to_utf8_buffer()


func _fake_net(url: String, _opts: Dictionary) -> Dictionary:
	if not _online:
		return {"ok": false, "code": 0, "body": PackedByteArray()}
	if url == INDEX:
		return {"ok": true, "code": 200, "body": _index}
	if url == DL:
		return {"ok": true, "code": 200, "body": _bytes}
	return {"ok": false, "code": 404, "body": PackedByteArray()}

# ================================================================ SheetRulesOffer

func _test_offer_control() -> void:
	# offline: the offer says so and offers a file
	_online = false
	OfficialPacks.reset()
	var off := SheetRulesOffer.make("dnd5e-2024")
	add_child(off)
	await off.refresh()
	eq(off.state, "offline", "offline state")
	check(_texts(off).has(I18n.t("Install from file …")), "offline: Install from file …")
	off.queue_free()
	# online: Install installs in place
	_online = true
	OfficialPacks.reset()
	var o := SheetRulesOffer.make("dnd5e-2024")
	add_child(o)
	await o.refresh()
	eq(o.state, "ready", "the offer is ready")
	check(_texts(o).has(I18n.t("Install")), "Install button")
	check(str((o.get_child(0).find_children("*", "Label", true, false)[0] as Label).text).contains("5E 2024 (SRD 5.2.1)"), "names the rules package")
	var got: Array = []
	o.installed.connect(func(id: String) -> void: got.append(id))
	var r: Dictionary = await o.install()
	check(bool(r.get("ok", false)), "install ok (%s)" % str(r.get("error", "")))
	check(RuleSets.is_installed("dnd5e-2024"), "SheetRulesOffer installed the package")
	eq(got, ["dnd5e-2024"], "installed signal")
	eq(o.state, "installed", "installed state")
	# an id the index does not offer
	var none := SheetRulesOffer.make("homebrew-x")
	add_child(none)
	await none.refresh()
	eq(none.state, "none", "not offered → install from file")
	none.queue_free()
	o.queue_free()
	check(RuleSets.remove("dnd5e-2024"), "removed again for the card test")

# ================================================================ the card

func _test_card() -> void:
	var host := Control.new()
	host.size = Vector2(1400, 900)
	add_child(host)
	var sv: Control = (load("res://app/views/settings_view.gd") as GDScript).new()
	sv.custom_minimum_size = Vector2(1400, 800)
	host.add_child(sv)
	await frames(3)
	var bodies: Dictionary = sv.get("_bodies")
	var card := sv.find_child("SheetSettings", true, false) as SheetSettingsCard
	check(card != null, "the sheet card is in the settings")
	if card == null:
		return
	check((bodies["content"] as Node).is_ancestor_of(card), "… in the Content tab")
	check(not (bodies["appearance"] as Node).is_ancestor_of(card), "… not in Appearance")
	# every setting key
	var want := {"sheet_view_edit": "paper", "sheet_view_play": "sidebar", "sheet_view_print": "compact", "sheet_view_remote": "full",
		"sheet_paper": "letter", "sheet_default_rules": "dnd5e-2014", "sheet_hp_mode": "max"}
	for key: String in want:
		var o := card.find_child(key, true, false) as OptionButton
		check(o != null, "option %s" % key)
		if o == null:
			continue
		var vals: Array = o.get_meta("values", [])
		var i := vals.find(want[key])
		check(i >= 0, "%s offers %s" % [key, want[key]])
		o.select(i)
		o.item_selected.emit(i)
		eq(App.get_setting(key), want[key], "%s written" % key)
	var print_vals: Array = (card.find_child("sheet_view_print", true, false) as OptionButton).get_meta("values")
	eq(print_vals, ["paper", "full", "compact"], "print view: paper / full / compact")
	eq((card.find_child("sheet_view_edit", true, false) as OptionButton).get_meta("values"), ["tabs", "paper", "table", "sidebar"], "edit: the four views")
	eq((card.find_child("sheet_view_remote", true, false) as OptionButton).get_meta("values"), ["compact", "full"], "phones: compact / full")
	eq((card.find_child("sheet_hp_mode", true, false) as OptionButton).get_meta("values"), ["ask", "avg", "roll", "max"], "HP mode: ask / avg / roll / max")
	for key: String in ["sheet_print_auto", "sheet_helper_default"]:
		var t := card.find_child(key, true, false) as CheckButton
		check(t != null and t.button_pressed, "%s on by default" % key)
		if t != null:
			t.button_pressed = false
			eq(App.get_setting(key), false, "%s written" % key)
	eq(SheetSettingsCard.setting("sheet_view_edit"), "paper", "setting() reads the value")
	App.settings.erase("sheet_hp_mode")
	eq(SheetSettingsCard.setting("sheet_hp_mode"), "ask", "setting() default")
	# rules packages: the official offer from the (test) index, Install
	if card.offers_state != "ok":
		await card.load_offers()
	eq(card.offers_state, "ok", "offers loaded")
	var o2024 := card.offer_of("dnd5e-2024")
	check(not o2024.is_empty() and str(o2024.get("installed", "x")) == "", "official offer, not installed")
	var row := card.find_child("Rules_dnd5e-2024", true, false)
	check(row != null and _texts(row).has(I18n.t("Install")), "the row offers Install")
	check(card.find_child("Rules_de", true, false) == null, "other index types are not rules packages")
	var btn: Button = null
	if row != null:
		for b: Node in row.find_children("*", "Button", true, false):
			if (b as Button).text == I18n.t("Install"):
				btn = b
	if btn != null:
		btn.pressed.emit()
		for i in 600:
			if RuleSets.is_installed("dnd5e-2024") and not card.busy:
				break
			await frames(1)
	check(RuleSets.is_installed("dnd5e-2024"), "Install from the card installs the rules package")
	await frames(2)
	row = card.find_child("Rules_dnd5e-2024", true, false)
	check(row != null and _texts(row).has(I18n.t("Remove")) and not _texts(row).has(I18n.t("Install")), "installed: Remove instead of Install")
	# About: the attribution of the installed rules package
	var lic: String = sv.call("_licenses")
	var attr := RuleSets.attribution("dnd5e-2024")
	check(not attr.is_empty() and lic.contains(attr.left(60).replace("\n", " ")), "About has the rules attribution")
	check(lic.contains("5E 2024 (SRD 5.2.1)"), "About names the rules package")
	# templates: a second 2024 template → "for new characters" choice; remove lists the characters
	var t := SheetTemplates.builtin_data("dnd5e-2024")
	t["id"] = "my-2024"
	t["title"] = {"en": "My 2024 sheet", "de": "Mein 2024-Bogen"}
	check(bool(SheetPacks.install_data(t)["ok"]), "own template installed")
	await frames(2)
	var pick := card.find_child("sheet_template_dnd5e-2024", true, false) as OptionButton
	check(pick != null, "template choice for new 2024 characters")
	if pick != null:
		var i: int = (pick.get_meta("values") as Array).find("my-2024")
		pick.select(i)
		pick.item_selected.emit(i)
		eq(App.get_setting("sheet_template_dnd5e-2024"), "my-2024", "sheet_template_dnd5e-2024 written")
		eq(SheetTemplates.for_rules("dnd5e-2024"), "my-2024", "new characters get it")
	var trow := card.find_child("Template_my-2024", true, false)
	check(trow != null and _texts(trow).has(I18n.t("Export as package …")) and _texts(trow).has(I18n.t("Remove")), "installed template: export + remove")
	var brow := card.find_child("Template_dnd5e-2024", true, false)
	check(brow != null and _texts(brow).has(I18n.t("Edit a copy")) and not _texts(brow).has(I18n.t("Remove")), "built-in: only a copy")
	# a template whose rules package is missing gets the badge
	var g2014 := card.find_child("Group_dnd5e-2014", true, false)
	check(g2014 != null and _texts(g2014, true).has(I18n.t("Rules package missing")), "2014 group: rules package missing")
	var g2024 := card.find_child("Group_dnd5e-2024", true, false)
	check(g2024 != null and not _texts(g2024, true).has(I18n.t("Rules package missing")), "2024 group: installed, no badge")
	for nm: String in ["Brom", "Ada", "Cyra"]:
		var c := Model.character(nm)
		c["sheet"] = SheetDoc.empty("dnd5e-2024", "my-2024" if nm != "Cyra" else "dnd5e-2024", true)
		Campaigns.save_character(c)
	var q := SheetSettingsCard.remove_question("my-2024")
	check(q.contains("Brom") and q.contains("Ada") and not q.contains("Cyra"), "the remove question lists the characters (%s)" % q)
	card.ask_remove_template("my-2024")
	await frames(1)
	var dlg: ConfirmationDialog = null
	for n: Node in get_tree().root.find_children("*", "ConfirmationDialog", true, false):
		if (n as ConfirmationDialog).dialog_text == q:
			dlg = n
	check(dlg != null, "the confirmation shows that text")
	if dlg != null:
		dlg.confirmed.emit()
	check(SheetTemplates.get_template("my-2024") == null, "removed after the confirmation")
	eq(SheetTemplates.fallback_for({"sheet": {"rules": "dnd5e-2024", "template": "my-2024"}}), "dnd5e-2024", "its characters fall back to the built-in")
	sv.queue_free()
	host.queue_free()
	await frames(2)


## Texts of the buttons (and with labels = true, labels too) under a node.
func _texts(n: Node, labels: bool = false) -> Array:
	var out: Array = []
	for b: Node in n.find_children("*", "Button", true, false):
		out.append((b as Button).text)
	if labels:
		for l: Node in n.find_children("*", "Label", true, false):
			out.append((l as Label).text)
	return out
