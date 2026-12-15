class_name RemoteQrView
extends MarginContainer
## Pairing codes (dialog content of RemotePanel.open_qr_dialog): the GM remote code (hidden until the GM reveals
## it — players at the table may see the laptop), the party code and one code per character. Each code is a
## QR image (RemoteQr) of a link http://<this Mac>:<port>/#k=<token>, with "Copy link".
## Character codes are listed for ONE campaign only (remote-fix): the running one, or — while nothing runs — the
## campaign chosen in the picker (to pair phones before the session).

const GM_PX := 210
const PARTY_PX := 210
const CHAR_PX := 140

var _chars_box: VBoxContainer
var _campaign_pick: OptionButton


func _ready() -> void:
	var root := UI.hbox([], 14)
	add_child(root)
	if not Remote.is_running():
		root.add_child(UI.empty_state("link", tr("The remote is off"), tr("Switch on “Tablet remote & player phones” in the TV tab first.")))
		return
	# remotegap: phones are about to scan these codes (maybe all at once) — the accept thread polls fast while the
	# dialog is open and for RemoteServer.HOT_MS afterwards
	Remote.server.keep_hot()
	var hot := Timer.new()
	hot.wait_time = RemoteServer.HOT_MS / 3000.0
	hot.autostart = true
	hot.timeout.connect(func() -> void:
		if Remote.is_running():
			Remote.server.keep_hot())
	add_child(hot)
	# GM | party | characters side by side (fits the 600 px high dialog with the GM code revealed)
	var gm_qr := _qr_rect(Remote.gm_link(), GM_PX)
	var gm_fold := UI.collapsible(UI.vbox([gm_qr, _copy_button(Remote.gm_link())], 6), false)
	var reveal := UI.button(tr("Show GM code"), "eye", Callable(), "", tr("Only for your own tablet – it gives full control"))
	reveal.pressed.connect(func() -> void:
		gm_fold.expanded = not gm_fold.is_expanded()
		reveal.text = tr("Hide GM code") if gm_fold.is_expanded() else tr("Show GM code")
		reveal.icon = UI.icon("eye-off" if gm_fold.is_expanded() else "eye"))
	root.add_child(_column(UI.panel(UI.vbox([
		UI.h3(tr("GM remote")),
		UI.muted(tr("Full control of this session: initiative, fog, TV view, sound, scenes, dice and the session log. Keep this code to yourself."), true),
		reveal, gm_fold], 6))))
	var party := UI.vbox([
		UI.h3(tr("Party")),
		UI.muted(tr("Players scan this code and pick their character."), true),
		_qr_rect(Remote.party_link(), PARTY_PX), _copy_button(Remote.party_link())], 6)
	if not Play.is_running():
		party.add_child(UI.muted(tr("No scene is running: the phones can pick a character once a scene of the campaign runs."), true))
	root.add_child(_column(UI.panel(party)))
	# ---- characters
	var right := UI.vbox([], 8)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_child(UI.h3(tr("One code per character")))
	right.add_child(UI.muted(tr("Opens this character directly. Players see their character, handouts on the TV, the turn order the TV shows and can roll dice."), true))
	var running := RemoteApi.running_campaign_id()
	if running.is_empty():
		var items: Array = []
		var first := ""
		for c in Campaigns.list_campaigns():
			items.append([str(c.get("name", "")), str(c["id"])])
			if first.is_empty() and str(c.get("status", "active")) == "active":
				first = str(c["id"])
		if not items.is_empty():
			_campaign_pick = UI.option(items, first if not first.is_empty() else items[0][1], func(_v: Variant) -> void: _fill_characters())
			_campaign_pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			right.add_child(UI.form_row(tr("Campaign"), _campaign_pick, 90))
	else:
		var cname := UI.muted(tr("Campaign: %s") % str(Play.active_campaign().get("name", "")))
		cname.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		right.add_child(cname)
	_chars_box = UI.vbox([], 0)
	_chars_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(_chars_box)
	_fill_characters()
	root.add_child(right)


## The chosen campaign's character codes (running campaign, else the picker's campaign).
func _fill_characters() -> void:
	UI.clear(_chars_box)
	var cid := RemoteApi.running_campaign_id()
	if cid.is_empty() and _campaign_pick != null:
		cid = str(UI.option_value(_campaign_pick))
	var chars := RemoteApi.active_characters(cid)
	if chars.is_empty():
		_chars_box.add_child(UI.empty_state("users", tr("No characters"), tr("Add characters to the campaign under Players & characters.")))
		return
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", UI.s(10))
	flow.add_theme_constant_override("v_separation", UI.s(10))
	for ch in chars:
		var name := UI.label(str(ch.get("name", "")))
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		name.clip_text = true
		name.custom_minimum_size.x = UI.s(CHAR_PX)
		name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var link := Remote.character_link(str(ch["id"]))
		flow.add_child(UI.panel(UI.vbox([name, _qr_rect(link, CHAR_PX), _copy_button(link)], 4)))
	var sc := UI.scroll(flow)
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_chars_box.add_child(sc)


func _column(c: Control) -> Control:
	var v := UI.vbox([c], 0)
	v.custom_minimum_size.x = UI.s(270)
	return v


func _qr_rect(text: String, px: int) -> Control:
	var qr := RemoteQr.encode(text)
	var tr_ := TextureRect.new()
	tr_.texture = RemoteQr.texture(qr, 4, 3)
	tr_.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tr_.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr_.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr_.custom_minimum_size = UI.sv(px, px)
	tr_.tooltip_text = tr("Scan with the camera of the tablet or phone")
	return tr_


func _copy_button(link: String) -> Button:
	var b := UI.button(tr("Copy link"), "copy", func() -> void:
		DisplayServer.clipboard_set(link)
		App.toast(tr("Link copied."), "info"), "", tr("For devices without a camera: send the link (it contains the code)"))
	return b
