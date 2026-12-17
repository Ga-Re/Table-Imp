extends SheetWidget
## Widget "rests" (design 4.4, 5.12): the "Short rest" / "Long rest" buttons of the table view. Each opens the rest dialog
## (RestDialog), which runs the rest through the session and only advances the campaign calendar when its check box is
## ticked. Previews show the buttons disabled.

## The dialog the buttons opened last (tests; null before).
var last_dialog: RestDialog
var _short: Button
var _long: Button


func _build() -> void:
	_short = UI.button(I18n.t("Short rest"), "hourglass", func() -> void: open_rest(false), "", "")
	_short.name = "ShortRest"
	_long = UI.button(I18n.t("Long rest"), "tent", func() -> void: open_rest(true), "", "")
	_long.name = "LongRest"
	for b: Button in [_short, _long]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.hbox([_short, _long], 6))


func refresh() -> void:
	var cid := session.campaign_id() if session != null else ""
	var on := editable()
	_short.disabled = not on
	_long.disabled = not on
	_short.tooltip_text = CampaignRules.rest_label(cid, false) + "…"
	_long.tooltip_text = CampaignRules.rest_label(cid, true) + "…"


func wants(_keys: Array) -> bool:
	return false     # nothing here follows the sheet's values


func hook(hook_name: String) -> Object:
	match hook_name:
		"_rest_short":
			return _short
		"_rest_long":
			return _long
		"_rest_dialog":
			return last_dialog if is_instance_valid(last_dialog) else null
	return null


## Opens the rest dialog for a short (long = false) or long rest. -> the dialog content (null when not editable)
func open_rest(long: bool) -> RestDialog:
	if not editable():
		return null
	last_dialog = RestDialog.open(self, session, long)
	return last_dialog
