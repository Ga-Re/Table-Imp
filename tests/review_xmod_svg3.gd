extends Node
## Reviewer (xmod): a marketplace thumbnail that is a malformed SVG (HTTP body) crashes the app.
var failures := 0
func run() -> void:
	var body := "<?xml version=\"1.0\"?><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\"><path d=\"M12 2v20\"/><circle cx=".to_utf8_buffer()
	print("XMOD: decoding market thumbnail body")
	var s: GDScript = load("res://market/thumbs.gd")
	var img: Image = s.call("image_from_bytes", body)
	print("XMOD: survived, image=%s" % ("null" if img == null else str(img.get_size())))
