class_name TermHover
extends Node
## Hover controller that TermLinker.attach() puts into a RichTextLabel: the card of a compendium link appears SHOW_DELAY
## after the pointer came onto the link, near the pointer, and goes HIDE_DELAY after the pointer left both the link and
## the card. One hover card at a time for the whole app. "Pin" hands the card to TermPins, "Open" opens the entry.

const SHOW_DELAY := 0.3
const HIDE_DELAY := 0.3

static var _card: TermCard = null
static var _over_link := false
static var _hide_timer: Timer = null

var _rt: RichTextLabel = null
var _meta := ""
var _show_timer: Timer = null


func _ready() -> void:
	_rt = get_parent() as RichTextLabel
	if _rt == null:
		return
	_show_timer = Timer.new()
	_show_timer.one_shot = true
	_show_timer.wait_time = SHOW_DELAY
	_show_timer.timeout.connect(_on_show_timeout)
	add_child(_show_timer)
	_rt.meta_hover_started.connect(_on_hover_started)
	_rt.meta_hover_ended.connect(_on_hover_ended)


func _exit_tree() -> void:
	# the label goes (view change): the card goes too unless the pointer is on it
	if _over_link and not _meta.is_empty():
		_over_link = false
		TermHover.schedule_hide()


func _on_hover_started(meta: Variant) -> void:
	var m := str(meta)
	if not TermLinker.is_term_meta(m):
		return
	_meta = m
	_over_link = true
	if TermHover.card_meta() == m:
		TermHover._stop_hide()
		return
	_show_timer.start()


func _on_hover_ended(_meta_v: Variant) -> void:
	_over_link = false
	_show_timer.stop()
	TermHover.schedule_hide()


func _on_show_timeout() -> void:
	if not _over_link or _meta.is_empty() or _rt == null or not _rt.is_inside_tree():
		return
	TermHover.show_card(_meta, _rt.get_global_mouse_position(), _rt.get_window())

# ================================================================ the hover card (one for the app)

## Show the hover card of a link near a point of the window. Returns the card (null when there is no window tree).
## win: the window of the label (a dialog shows the card in itself; null = the main window).
static func show_card(meta: String, at: Vector2, win: Window = null) -> TermCard:
	close_card()
	var host := TermPins.host_for(win)
	if host == null:
		return null
	_card = TermCard.build(meta, "hover")
	_card.name = "HoverCard"
	_card.top_level = false
	_card.pin_pressed.connect(func(m: String) -> void:
		TermPins.pin(m)
		TermHover.close_card())
	_card.open_pressed.connect(func(_m: String) -> void: TermHover.close_card())
	_card.mouse_entered.connect(TermHover._stop_hide)
	_card.mouse_exited.connect(TermHover.schedule_hide)
	host.add_child(_card)
	_place(_card, at)
	# the card hugs its content (TermCard._shrink): placed again whenever its size changes
	var c := _card
	_card.resized.connect(func() -> void: TermHover._place(c, at))
	return _card


## Keep the card inside the window: left of the pointer near the right edge, above it near the bottom, and never past
## an edge.
static func _place(c: TermCard, at: Vector2) -> void:
	if not is_instance_valid(c) or not c.is_inside_tree():
		return
	var sz := c.get_combined_minimum_size()
	if c.size != sz:
		c.size = sz
	var vp := c.get_viewport_rect().size
	var m := float(UI.s(8))
	var p := at + Vector2(UI.s(12), UI.s(18))
	if p.x + sz.x > vp.x - m:
		p.x = at.x - sz.x - UI.s(12)
	if p.y + sz.y > vp.y - m:
		p.y = at.y - sz.y - m
	p.x = clampf(p.x, m, maxf(m, vp.x - sz.x - m))
	p.y = clampf(p.y, m, maxf(m, vp.y - sz.y - m))
	c.position = p


static func card() -> TermCard:
	return _card if is_instance_valid(_card) and not _card.is_queued_for_deletion() else null


static func card_meta() -> String:
	var c := card()
	return c.meta if c != null else ""


static func close_card() -> void:
	if is_instance_valid(_card):
		if _card.get_parent() != null:
			_card.get_parent().remove_child(_card)
		_card.queue_free()
	_card = null
	_stop_hide()


## Hide the card after HIDE_DELAY unless the pointer is back on a link or on the card by then.
static func schedule_hide() -> void:
	if card() == null:
		return
	var host := TermPins.host()
	if host == null:
		return
	if not is_instance_valid(_hide_timer):
		_hide_timer = Timer.new()
		_hide_timer.name = "HideTimer"
		_hide_timer.one_shot = true
		_hide_timer.wait_time = HIDE_DELAY
		_hide_timer.timeout.connect(TermHover._hide_if_left)
		host.add_child(_hide_timer)
	if _hide_timer.is_inside_tree():
		_hide_timer.start()
	else:
		_hide_timer.ready.connect(_hide_timer.start, CONNECT_ONE_SHOT)


static func _stop_hide() -> void:
	if is_instance_valid(_hide_timer) and _hide_timer.is_inside_tree():
		_hide_timer.stop()


static func _hide_if_left() -> void:
	var c := card()
	if c == null or _over_link:
		return
	if c.is_inside_tree() and c.get_global_rect().has_point(c.get_global_mouse_position()):
		return
	close_card()
