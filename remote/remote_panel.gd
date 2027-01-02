class_name RemotePanel
extends VBoxContainer
## "Remote & player devices" section (Play view → panel “Display”): switch the LAN remote on / off, status + address,
## QR codes (RemoteQrView in a dialog), connected devices, player permissions, port, lock-out buttons and
## the firewall note. Everything below the switch folds in / out (animated) with the running state.

var _switch: CheckButton
var _status: Label
var _body: Collapsible
var _devices: VBoxContainer
var _hp: CheckButton
var _dice: CheckButton
var _no_tv: CheckButton
var _tv_hint: Label
var _port: SpinBox


func _ready() -> void:
	add_theme_constant_override("separation", UI.s(6))
	add_child(UI.label(tr("REMOTE & PLAYER DEVICES"), "Small"))
	_switch = UI.toggle(tr("Tablet remote & player phones"), Remote.is_running(), func(on: bool) -> void:
		if not Remote.set_enabled(on):
			App.toast(Remote.last_error, "warning")
		_sync())
	_switch.tooltip_text = tr("Control Table Imp from an iPad or phone in the same Wi-Fi, and show the players their characters, handouts and the turn order on their phones")
	add_child(_switch)
	_status = UI.muted("", true)
	_status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(_status)
	var inner := UI.vbox([], 6)
	inner.add_child(UI.button(tr("QR codes for devices …"), "link", func() -> void: open_qr_dialog(self), "Primary", tr("Scan with the camera of the tablet or phone")))
	_devices = UI.vbox([], 2)
	inner.add_child(_devices)
	_hp = UI.toggle(tr("Players may track their own HP"), bool(Remote.allow()["hp"]), func(on: bool) -> void: Remote.set_allow("hp", on))
	# remotegap-fix: the phone also sets temporary HP and tracks death saves at 0 HP (same permission)
	_hp.tooltip_text = tr("Players change the HP and temporary HP of their own character and roll its death saves at 0 HP")
	inner.add_child(_hp)
	_dice = UI.toggle(tr("Players may show dice rolls on the TV"), bool(Remote.allow()["dice"]), func(on: bool) -> void: Remote.set_allow("dice", on))
	inner.add_child(_dice)
	# character sheets (design 6.2, Q2): ticking on the phones is a per-campaign permission, not a device setting
	var sheet_hint := UI.muted(tr("Ticking off spell slots, class resources, hit dice and inspiration on the phones is allowed per campaign: campaign → house rules → “Player phones”."), true)
	sheet_hint.name = "SheetPermissionHint"
	inner.add_child(sheet_hint)
	# remotegap (wave 8): phones may get the TV content while the player display is closed
	_no_tv = UI.toggle(tr("Phones also without the player display"), Remote.phones_without_tv(), func(on: bool) -> void:
		Remote.set_phones_without_tv(on))
	_no_tv.tooltip_text = tr("Phones get the handout and the turn order as the TV would show them, even while the player display is closed. A blackout, the Ready screen and the calibration screen still hide everything.")
	inner.add_child(_no_tv)
	_tv_hint = UI.muted(_tv_hint_text(), true)
	inner.add_child(_tv_hint)
	_port = UI.spin(1024, 65535, 1, Remote.get_port())
	_port.value_changed.connect(func(v: float) -> void:
		if int(v) != Remote.get_port():
			Remote.set_port(int(v)))
	inner.add_child(UI.form_row(tr("Port"), _port, 110))
	inner.add_child(UI.flow([
		UI.button(tr("Lock out GM remotes"), "shield", func() -> void:
			UI.confirm(self, tr("Lock out GM remotes"), tr("Paired GM remotes lose access and have to scan the new GM code."), func() -> void: Remote.revoke_gm()), "", tr("New GM code: every paired GM remote is disconnected")),
		UI.button(tr("Lock out player devices"), "users", func() -> void:
			UI.confirm(self, tr("Lock out player devices"), tr("Every player phone loses access; the party and character codes change."), func() -> void: Remote.revoke_players()), "", tr("New party and character codes")),
	], 6))
	var fw := UI.muted(tr("Windows asks once whether “Table Imp” may use the network – allow it for private networks. If devices cannot connect: set your Wi-Fi to “Private network” in the Windows settings, or allow the app in Windows Security → Firewall & network protection. Only devices in the same network can connect, and only with a code.") if Platform.windows() else tr("macOS may ask whether “Table Imp” may accept incoming network connections – choose “Allow”. If devices cannot connect: System Settings → Network → Firewall → Options. Only devices in the same network can connect, and only with a code."), true)
	inner.add_child(fw)
	# remotegap-fix: honest note on encryption (see docs/reports/wave8-remotegap-fix.md "HTTP only")
	var enc := UI.muted(tr("Not encrypted: browsers trust no certificate for an address in your home network, so the remote uses plain HTTP. The codes themselves never travel over the network – devices prove them with a one-time challenge. Use it only in a network you trust."), true)
	inner.add_child(enc)
	_body = UI.collapsible(inner, Remote.is_running())
	add_child(_body)
	Remote.status_changed.connect(_sync)
	Remote.clients_changed.connect(_sync_devices)
	_sync()


func _sync() -> void:
	if not is_inside_tree():
		return
	var on := Remote.is_running()
	_switch.set_pressed_no_signal(on or Remote.is_starting())
	if on:
		_status.text = _running_text()
	elif Remote.is_starting():
		_status.text = tr("Starting … (looking up this computer’s network name)")
	elif not Remote.last_error.is_empty() and Remote.is_enabled():
		_status.text = Remote.last_error
	else:
		_status.text = tr("Off. Nothing listens on the network.")
	_body.expanded = on
	_hp.set_pressed_no_signal(bool(Remote.allow()["hp"]))
	_dice.set_pressed_no_signal(bool(Remote.allow()["dice"]))
	_no_tv.set_pressed_no_signal(Remote.phones_without_tv())
	_tv_hint.text = _tv_hint_text()
	_port.set_value_no_signal(Remote.get_port())
	_sync_devices()


func _sync_devices() -> void:
	if not is_inside_tree() or _devices == null:
		return
	UI.clear(_devices)
	var list := Remote.clients()
	for d in list:
		var who := tr("GM remote") if str(d["role"]) == "gm" else (str(d["character"]) if not str(d["character"]).is_empty() else tr("Player (choosing)"))
		var l := UI.label("%s · %s" % [str(d["device"]), who])
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.clip_text = true
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var id := int(d["id"])
		_devices.add_child(UI.hbox([UI.icon_rect("monitor", 16, AppTheme.MUTED), l,
			UI.icon_button("x", tr("Disconnect (the device can reconnect with its code)"), func() -> void: Remote.kick(id), 16)], 6))
	if Remote.is_running():
		_status.text = _running_text()


func _tv_hint_text() -> String:
	if Remote.phones_without_tv():
		return tr("Phones get handouts and the turn order even while the player display is closed – but not while it is blacked out or shows the Ready or calibration screen.")
	return tr("Handouts and the turn order reach the phones only while the player display is open and shows the scene (no blackout, Ready or calibration screen).")


func _running_text() -> String:
	var n := Remote.clients().size()
	var t := tr("Running at %s") % Remote.base_url().trim_suffix("/") + " · " + (tr("%d devices connected") % n if n != 1 else tr("1 device connected"))
	if not Remote.local_name().is_empty() and not Remote.server.bind_address.begins_with("127."):
		t += "\n" + tr("Also reachable as %s") % ("http://%s.local:%d" % [Remote.local_name(), Remote.server.port])
	if not Remote.web_files_ok():
		t += "\n" + tr("The web app files are missing in this build – devices cannot open the remote.")
	return t


static func open_qr_dialog(owner: Node) -> AcceptDialog:
	var view := RemoteQrView.new()
	return UI.dialog(owner, I18n.t("Pair devices"), view, Callable(), I18n.t("Close"), 940, 600)
