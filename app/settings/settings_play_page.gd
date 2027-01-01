class_name SettingsPlayPage
extends SettingsPage
## Running the game: habits that hold for every session. What the GM changes during a game (dice in sight, snapping, traces,
## walls, the section on the TV) stays in Play.


func build() -> void:
	add_child(SettingsKit.section(tr("Fight and travel"), [
		setting_toggle(tr("Ask who is here today"), tr("Once an evening, when a scene starts. Whoever is away is not on the map, not in fights and gets no loot."), PlayAttendance.ASK, true),
		setting_toggle(tr("Map follows the turn"), tr("When the next figure is not in sight, the map moves there."), PlayTurnFollow.FOLLOW, true),
		setting_toggle(tr("Reminder at the start of a turn"), tr("Conditions that end and death saves, at the bottom of the window."), PlayTurnFollow.NOTES, true),
		setting_toggle(tr("Take defeated enemies off the map"), tr("When a fight ends."), "play_clean_dead", true),
		setting_toggle(tr("Show the journey to the players"), tr("On the world map, while the party travels."), "atlas_walk_tv", true),
	]))
	var preview := SettingsLifePreview.new()
	preview.name = "LifePreview"
	add_child(SettingsKit.section(tr("Hits, healing and conditions"), [
		UI.margin(preview, 14),
		_life(tr("Hit point bars glide"), tr("On the figure, in the fight list, on the cards and character sheets."), HpMotion.GM_BAR),
		_life(tr("What was lost stays bright for a moment"), "", HpMotion.GM_TRAIL),
		_life(tr("The number rises from the figure"), tr("−7 or +5, only on your map."), HpMotion.GM_NUMBER),
		_life(tr("The figure flashes"), tr("Red when it is hit, green when it is healed."), HpMotion.GM_FLASH),
		_life(tr("Conditions pop up and vanish"), "", HpMotion.GM_CONDITIONS),
	], tr("The button “Animations” of the bar above the map stops all of this, too.")))
	add_child(SettingsKit.section(tr("The same on the players' display"), [
		_life(tr("Conditions pop up and vanish"), tr("Only those the players may see."), HpMotion.TV_CONDITIONS),
		_life(tr("Figures flash when they are hit or healed"), "", HpMotion.TV_FLASH),
		_life(tr("Numbers over the players' figures"), tr("Never over enemies or other figures."), HpMotion.TV_NUMBER),
		_life(tr("Hit point bars over the players' figures"), tr("Never over enemies or other figures."), HpMotion.TV_BARS),
	]))
	add_child(SettingsKit.section(tr("Music and sounds"), [
		live_seconds(tr("Crossfade of the music"), tr("From one track to the next."), func() -> float: return Play.audio.crossfade, func(v: float) -> void: Play.audio.set_crossfade(v)),
		live_seconds(tr("Fade of the sounds"), tr("When background sounds start and stop."), func() -> float: return Play.audio.layer_fade, func(v: float) -> void: Play.audio.set_layer_fade(v)),
	]))


func _life(title: String, hint: String, key: String) -> MarginContainer:
	return setting_toggle(title, hint, key, bool(HpMotion.STANDARD[key]))
