class_name SettingsWeatherPage
extends SettingsPage
## Weather & sound: how this computer shows and plays the weather, and how steps sound. What the weather is (kind, wind,
## snow) belongs to the scene: Play → Weather.

## Grounds shown with a picture of their texture; all others are in the window behind "All grounds".
const GROUNDS := [["grass", "terrain/grass"], ["stone", "pattern/stone_tiles"], ["wood", "pattern/wood_planks"], ["sand", "terrain/sand"], ["snow", "terrain/snow"]]


func build() -> void:
	var w := Play.weather
	var flashes := live_pictures([[true, tr("Soft"), SettingsArt.flash(true)], [false, tr("Bright"), SettingsArt.flash(false)]],
		w.is_gentle, func(v: Variant) -> void: w.set_gentle(bool(v)))
	flashes.name = "Flashes"
	add_child(SettingsKit.section(tr("Weather"), [
		live_toggle(tr("Weather on the player display"), "", PlaySky.weather_tv_enabled, func(on: bool) -> void: Play.sky.set_weather_tv(on),
			tr("These switches belong to this computer. Kind, wind, snow and everything else of a scene are in the “Weather” tab in Play.")),
		live_percent(tr("Weather on my map"), tr("The players always see all of it."), w.gm_strength, w.set_gm_strength),
		SettingsKit.wide(tr("Lightning"), tr("Bright flashes can be unpleasant, for some people even dangerous."), flashes),
	]))
	var volume := live_percent(tr("Volume of the weather"), "", w.volume, w.set_volume)
	_live.append(func() -> void: (SettingsKit.control(volume) as HSlider).editable = w.has_sound())
	(SettingsKit.control(volume) as HSlider).editable = w.has_sound()
	add_child(SettingsKit.section(tr("Sounds"), [
		live_toggle(tr("Sound of the weather"), tr("Wind, rain, hail and thunder, quieter under a roof."), w.has_sound, func(on: bool) -> void:
			w.set_sound(on)
			sync_later()),
		volume,
		live_toggle(tr("Automatic weather sounds"), tr("Matching sounds of the library play by themselves."), PlaySky.auto_sounds, func(on: bool) -> void: Play.sky.set_auto_sounds(on),
			tr("Off: when the weather changes you are offered matching library sounds. On: they are added to the mixer (and old weather sounds faded out) by themselves.")),
		setting_toggle(tr("Play sounds in previews"), tr("Sound of videos in the library preview, not during a game."), "library_preview_sound", true),
	]))
	var pics := UI.flow([], 14)
	pics.name = "Grounds"
	for g: Array in GROUNDS:
		var t := SettingsKit.Tile.new()
		t.setup(str(GroundKinds.get_ground(str(g[0])).get("name", g[0])), SettingsArt.surface(str(g[1])), 112, 70)
		t.toggle_mode = false
		t.sync()
		t.pressed.connect(func() -> void: LibGroundsPanel.open_dialog(self, str(g[0])))
		pics.add_child(t)
	add_child(SettingsKit.section(tr("Steps"), [
		SettingsKit.wide(tr("How steps sound"), tr("Choose a ground to hear and change its steps."), pics,
			tr("Stone, grass, wood …: sounds, volume and own grounds. Player characters are heard when they walk with the walk tool in Play.")),
		SettingsKit.buttons(tr("All grounds"), tr("Also water, gravel, metal and your own ones."), [UI.button(I18n.t("Edit …##grounds"), "footprints", func() -> void: LibGroundsPanel.open_dialog(self))]),
	]))
