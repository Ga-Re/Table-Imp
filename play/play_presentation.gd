class_name PlayPresentation
extends RefCounted
## What the players see: only a scene the GM presented. From then on they see it live. When another scene is loaded or
## prepared, they keep the last picture until that one is presented, too. With LIVE switched off they keep the picture
## in the same scene as well, until the GM updates it.
## Owned by Play, independent of the lifetime of either window. `picture` holds only player pixels and the public HUD,
## never a texture pointing at the live viewport.
signal changed

const LIVE := "present_live"               # setting, on unless switched off

var enabled := false
var _on_air := false                       # the presented scene runs without the picture over it
var picture: Dictionary = {}
var pending := false
var edited := false
var outlives := false                      # the running scene ends unseen: the picture of another one stays (Play.stop)
var _ticket := 0
var _sounds := {}


func action_sound(id: String, aid: String) -> void:
	if aid.is_empty():
		_sounds.erase(id)
	elif not enabled or is_live():
		Play.audio.play_sfx(aid)
	else:
		# Only the latest transition for each object reaches the player table.
		_sounds[id] = aid


func enable() -> void:
	if not enabled:
		enabled = true
		attach(Play.window)


func attach(w: PlayWindow) -> void:
	if not enabled or w == null:
		return
	if is_live():
		w.hide_publication()
	else:
		w.show_publication(picture)


static func wants_live() -> bool:
	return bool(App.get_setting(LIVE, true))


## The players see the running scene itself, not a picture of it.
func is_live() -> bool:
	return _on_air and Play.is_running() and picture.get("id") == Play.active_scene().get("id")


func set_live(on: bool) -> void:
	App.set_setting(LIVE, on)
	if not on:
		hold()
	elif not pending and not picture.is_empty() and picture.id == Play.active_scene().get("id"):
		if Play.is_tv_frozen():               # nothing hidden may appear: the freeze keeps the picture anyway
			App.toast(I18n.t("End the freeze before presenting."), "warning")
		else:
			publish()
	changed.emit()


## The players keep what they see at this moment. Called before anything of another scene is loaded.
func hold() -> void:
	if not is_live():
		return
	_on_air = false
	var w := Play.window
	if is_instance_valid(w):
		var next := w.public_hud()
		next.id = picture.id
		next.title = picture.title
		if Play.has_map():
			var img := w.player_viewport().get_texture().get_image()
			if img != null and not img.is_empty():
				next.texture = ImageTexture.create_from_image(img)
			elif picture.has("texture"):
				next.texture = picture.texture
		picture = next
		w.show_publication(picture)
	changed.emit()


func clear() -> void:
	_sounds.clear()
	_ticket += 1
	pending = false
	App.set_continuous("publication", false)
	picture = {}
	_on_air = false
	edited = false
	attach(Play.window)
	changed.emit()


func mark_edit() -> void:
	if wants_live() and (pending or is_live()):
		return                                # the players see it anyway
	if pending:
		_cancel()
		App.toast(I18n.t("The display was not updated. Please try again."), "warning")
	if not edited and not picture.is_empty() and picture.id == Play.active_scene().get("id"):
		edited = true
		changed.emit()


func _cancel() -> void:
	_ticket += 1
	pending = false
	App.set_continuous("publication", false)
	changed.emit()


func scene_changed() -> void:
	_sounds.clear()
	if pending:
		_cancel()
	if not Play.is_running() and not outlives:
		clear()


func publish() -> void:
	if pending or not Play.is_running():
		return
	enable()
	if Play.window == null:
		Play.open_player_window()
	var w := Play.window
	if w == null:
		return
	if Play.is_tv_frozen():
		App.toast(I18n.t("End the freeze before presenting."), "warning")
		return
	_ticket += 1
	var ticket := _ticket
	# Loading a scene queues a vision update that itself marks the fog dirty.
	# Flush it before arming cancellation for subsequent edits.
	if Play.has_map():
		w.view.flush_updates()
	var sc := Play.active_scene()
	var next := w.public_hud()
	next.id = sc.id
	next.title = str(sc.title)
	pending = true
	App.set_continuous("publication", true)
	changed.emit()
	if Play.has_map():
		# The previous picture covers the render throughout. Let fog, vision,
		# map textures and the new display's camera settle before copying.
		var deadline := Time.get_ticks_msec() + 5000
		var settled := 0
		while settled < 2:
			if ticket != _ticket:
				return
			var late := Time.get_ticks_msec() > deadline
			if not is_instance_valid(w) or w != Play.window or Play.is_tv_frozen() or (late and (not wants_live() or w.view.fog.is_pending() or w.view.vision.busy())):
				_cancel()
				App.toast(I18n.t("The display was not updated. Please try again."), "warning")
				return
			if late:
				break                         # a picture keeps loading: live they see it as soon as it is there
			w.render_publication()
			await RenderingServer.frame_post_draw
			if ticket != _ticket:
				return
			if not is_instance_valid(w) or w != Play.window or w.view == null:
				_cancel()
				return
			if w.view.fog.is_pending() or w.view.vision.busy() or MapTextures.is_pending() or Library.loading_textures():
				settled = 0
			else:
				settled += 1
		var img := w.player_viewport().get_texture().get_image()
		if img == null or img.is_empty():
			_cancel()
			return
		next.texture = ImageTexture.create_from_image(img)
	picture = next
	_on_air = wants_live()
	pending = false
	App.set_continuous("publication", false)
	edited = false
	attach(w)
	for aid: String in _sounds.values():
		Play.audio.play_sfx(aid)
	_sounds.clear()
	changed.emit()
