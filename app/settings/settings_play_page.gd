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
	add_child(SettingsKit.section(tr("Music and sounds"), [
		live_seconds(tr("Crossfade of the music"), tr("From one track to the next."), func() -> float: return Play.audio.crossfade, func(v: float) -> void: Play.audio.set_crossfade(v)),
		live_seconds(tr("Fade of the sounds"), tr("When background sounds start and stop."), func() -> float: return Play.audio.layer_fade, func(v: float) -> void: Play.audio.set_layer_fade(v)),
	]))
