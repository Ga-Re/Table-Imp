extends Node
## Reviewer (xmod): truncated SVG (partial download / iCloud partial file) -> crash? XMOD_CUT=<chars kept>, XMOD_SVG_THUMB=1 goes through Library.import_file
var failures := 0
const GOOD := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\"><path d=\"M12 2v20\"/><circle cx=\"12\" cy=\"12\" r=\"10\"/></svg>"

func run() -> void:
	var cut := int(OS.get_environment("XMOD_CUT"))
	var s := GOOD.substr(0, cut) + OS.get_environment("XMOD_SUFFIX")
	var xp := XMLParser.new()
	var xe := xp.open_buffer(s.to_utf8_buffer())
	var n := 0
	while xe == OK:
		xe = xp.read()
		n += 1
	print("XMOD: XMLParser pre-pass: nodes=%d end=%s" % [n, error_string(xe)])
	var p := App.cache_dir("xmod-svg").path_join("cut%d.svg" % cut)
	var fa := FileAccess.open(p, FileAccess.WRITE)
	fa.store_string(s)
	fa.close()
	print("XMOD: cut %d: ...%s" % [cut, s.right(30)])
	var img := LibImport.load_image(p)
	print("XMOD: cut %d survived, image=%s" % [cut, "null" if img == null else str(img.get_size())])
