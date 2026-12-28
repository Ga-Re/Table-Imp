class_name PlayPresentation
extends RefCounted
## Owned by Play, independent of the lifetime of either window. Only player pixels
## and the public HUD are retained, never a texture pointing at the live viewport.
signal changed

var enabled := false
var picture: Dictionary = {}
var pending := false
var edited := false
var _ticket := 0


func enable() -> void:
	if not enabled:
		enabled = true
		attach(Play.window)


func attach(w: PlayWindow) -> void:
	if enabled and w != null:
		w.show_publication(picture)


func clear() -> void:
	_ticket += 1
	pending = false
	App.set_continuous("publication", false)
	picture = {}
	edited = false
	attach(Play.window)
	changed.emit()


func mark_edit() -> void:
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
	if pending:
		_cancel()
	if not Play.is_running():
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
			if not is_instance_valid(w) or w != Play.window or Play.is_tv_frozen() or Time.get_ticks_msec() > deadline:
				_cancel()
				App.toast(I18n.t("The display was not updated. Please try again."), "warning")
				return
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
	pending = false
	App.set_continuous("publication", false)
	edited = false
	attach(w)
	changed.emit()
