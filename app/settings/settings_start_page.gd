class_name SettingsStartPage
extends SettingsPage
## Start screen (app/views/dashboard_view.gd): where its tiles sit, how they look (StartViews), and what is shown behind
## a campaign without a world map.

signal place_changed


func build() -> void:
	var places := live_pictures([
		["half", tr("Lower half"), SettingsArt.start_place("half")],
		["strip", tr("One strip"), SettingsArt.start_place("strip")],
		["side", tr("Column at the right"), SettingsArt.start_place("side")],
	], StartViews.place, func(v: Variant) -> void:
		App.set_setting("start_place", str(v))
		place_changed.emit(), 190, 108)
	places.name = "StartPlaces"
	for p: String in places.get_meta("tiles"):
		(places.get_meta("tiles")[p] as Control).name = "Place_" + p
	add_child(SettingsKit.section(tr("Tiles and lists"), [
		SettingsKit.wide(tr("Position on the start screen"), "", places, "\n".join([
			"%s: %s" % [tr("Lower half"), tr("Small tiles and lists take the lower half, the title area gets smaller.")],
			"%s: %s" % [tr("One strip"), tr("The title area stays large; small tiles and lists scroll in a strip as high as one row of large tiles.")],
			"%s: %s" % [tr("Column at the right"), tr("The title area stays at the left, all views stand in a high column at the right. A narrow window uses the lower half.")]])),
		_view_row(tr("Campaigns"), "c"),
		_view_row(tr("Worlds"), "w"),
		_view_row(tr("Players"), "p"),
		live_toggle(tr("Group campaigns by world"), "", StartViews.grouped, func(on: bool) -> void: App.set_setting("start_group", on)),
		setting_toggle(tr("Tiles tilt towards the pointer"), "", "start_tilt", true),
	]))
	_background()


func _view_row(title: String, tab: String) -> Control:
	return live_option(title, "", StartViews.VIEWS.map(func(v: Array) -> Array: return [I18n.t(str(v[1])), v[0]]),
		func() -> Variant: return StartViews.view_of(tab), func(v: Variant) -> void: StartViews.set_view(tab, str(v)))


func _background() -> void:
	var pick := UI.button(tr("Choose picture …"), "image")
	var pic_row := SettingsKit.buttons(tr("Own picture"), "", [pick])
	var show_name := func() -> void:
		var it := Library.get_item(str(App.get_setting("start_image", "")))
		SettingsKit.set_hint(pic_row, str(it.get("name", "")) if not it.is_empty() else tr("No picture chosen yet"))
	var chosen := func(item: Dictionary) -> void:
		App.set_setting("start_image", str(item["id"]))
		if is_instance_valid(pic_row):
			show_name.call()
	pick.pressed.connect(func() -> void: AssetPicker.pick(self, {"kind": "image"}, chosen, tr("Picture for the start screen")))
	AssetPicker.drop_on(pick, {"kind": "image"}, chosen)
	pic_row.visible = str(App.get_setting("start_fallback", "cover")) == "image"
	show_name.call()
	add_child(SettingsKit.section(I18n.t("Background##start"), [
		setting_toggle(tr("Moving background"), tr("The view wanders over the world map."), "start_motion", true),
		live_option(tr("Without a world map"), "", [[tr("Cover picture of the campaign, blurred"), "cover"], [tr("Background of the design"), "design"],
			[tr("Own picture, blurred"), "image"]], func() -> Variant: return str(App.get_setting("start_fallback", "cover")), func(v: Variant) -> void:
				App.set_setting("start_fallback", str(v))
				pic_row.visible = str(v) == "image",
			tr("Behind a campaign the start screen shows its world map and wanders from place to place over it. A campaign whose world has no world map with a picture shows what you choose here.")),
		pic_row,
	]))
