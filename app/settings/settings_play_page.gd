class_name SettingsPlayPage
extends SettingsPage
## Running the game: habits that hold for every session. What the GM changes during a game (dice in sight, snapping, traces,
## walls, the section on the TV) stays in Play.


func build() -> void:
	add_child(SettingsKit.section(tr("Fight and travel"), [
		setting_toggle(tr("Take defeated enemies off the map"), tr("When a fight ends."), "play_clean_dead", true),
		setting_toggle(tr("Show the journey to the players"), tr("On the world map, while the party travels."), "atlas_walk_tv", true),
	]))
	add_child(SettingsKit.section(tr("Music and sounds"), [
		live_seconds(tr("Crossfade of the music"), tr("From one track to the next."), func() -> float: return Play.audio.crossfade, func(v: float) -> void: Play.audio.set_crossfade(v)),
		live_seconds(tr("Fade of the sounds"), tr("When background sounds start and stop."), func() -> float: return Play.audio.layer_fade, func(v: float) -> void: Play.audio.set_layer_fade(v)),
	]))
	var again := UI.button(tr("Show again"), "rotate-ccw", func() -> void: App.set_setting("play_hints_off", []))
	again.name = "HintsAgain"
	var fill := func() -> void: again.disabled = (App.get_setting("play_hints_off", []) as Array).is_empty()
	fill.call()
	_live.append(fill)
	add_child(SettingsKit.section(tr("Help"), [
		SettingsKit.buttons(tr("Hints of the tools"), tr("The short explanations you closed for good."), [again]),
	]))
