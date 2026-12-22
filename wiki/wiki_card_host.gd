class_name WikiCardHost
extends Control
## The layer over the battle map in Play that holds floating wiki cards (WikiCard). Several cards can be open; a page that
## is open already comes to the front. At most MAX cards: the oldest goes.

const GROUP := "wiki_card_host"
const MAX := 6
const STEP := 28.0

var _next := 0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_to_group(GROUP)


func cards() -> Array:
	return get_children().filter(func(c: Node) -> bool: return c is WikiCard and not c.is_queued_for_deletion())


func open_page(pid: String) -> WikiCard:
	for c: WikiCard in cards():
		if c.page_id == pid:
			move_child(c, -1)
			_flash(c)
			return c
	var card := _new_card()
	card.show_wiki(pid)
	return card


func open_link(link: String) -> WikiCard:
	for c: WikiCard in cards():
		if c.href == link:
			move_child(c, -1)
			_flash(c)
			return c
	var card := _new_card()
	card.show_href(link)
	return card


## A smart folder (WikiSmart) as a card: its entries for the running campaign; an entry opens as a card of its own.
func open_folder(wid: String, folder_id: String) -> WikiCard:
	for c: WikiCard in cards():
		if c.folder_id == folder_id:
			move_child(c, -1)
			_flash(c)
			return c
	var card := _new_card()
	card.show_folder(wid, folder_id)
	return card


## Wiki stage 5: the graph around a page as a card.
func open_graph(pid: String) -> WikiCard:
	for c: WikiCard in cards():
		if c.graph_of == pid:
			move_child(c, -1)
			_flash(c)
			return c
	var card := _new_card()
	card.show_graph(pid)
	return card


func close_all() -> void:
	for c: WikiCard in cards():
		c.close()


func _new_card() -> WikiCard:
	var open := cards()
	if open.size() >= MAX:
		(open[0] as WikiCard).close()
	if open.is_empty():
		_next = 0
	var card := WikiCard.new()
	add_child(card)
	var x := size.x - UI.s(WikiCard.W) - UI.s(16) - UI.s(STEP) * (_next % 5)
	card.position = Vector2(maxf(UI.s(8), x), UI.s(14) + UI.s(STEP) * (_next % 5))
	_next += 1
	return card


func _flash(c: Control) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var t := c.create_tween()
	c.modulate = Color(1.25, 1.25, 1.25)
	t.tween_property(c, "modulate", Color.WHITE, 0.3)
