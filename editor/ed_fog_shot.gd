class_name EdFogShot
extends RefCounted
## A fog mask kept for undo: the picture as it was read back, replaced by its PNG when a worker (MapTasks) has encoded it.
## image() works at any time, also before the PNG is ready, so undo never waits.

var _img: Image
var _png := PackedByteArray()
var _weight := 0
var _lock := Mutex.new()


## Keep `img` (it must not be changed any more). null when there is no picture.
static func take(img: Image) -> EdFogShot:
	if img == null or img.is_empty():
		return null
	var s := EdFogShot.new()
	s._img = img
	s._weight = maxi(4096, img.get_width() * img.get_height() / 50)
	MapTasks.spawn(_encode.bind(s, img), "fog undo")
	return s


static func _encode(s: EdFogShot, img: Image) -> void:
	var c := img.duplicate() as Image
	c.convert(Image.FORMAT_RGB8)
	var png := c.save_png_to_buffer()
	if png.is_empty():
		return   # the picture itself is kept
	s._lock.lock()
	s._png = png
	s._img = null
	s._lock.unlock()


## The mask (read only; null if it cannot be decoded).
func image() -> Image:
	_lock.lock()
	var img := _img
	var png := _png
	_lock.unlock()
	if img != null:
		img = img.duplicate()
		img.convert(Image.FORMAT_RGB8)
		return img
	img = Image.new()
	return img if img.load_png_from_buffer(png) == OK else null


func is_encoded() -> bool:
	_lock.lock()
	var ok := not _png.is_empty()
	_lock.unlock()
	return ok


## Rough bytes for the history's memory limit (masks are mostly plain: the PNG is far smaller than the picture).
func weight() -> int:
	return _weight
