extends Node
## Reviewer (xmod): which malformed SVGs crash Image.load_svg_from_buffer (LibImport.load_image)? XMOD_SVG=<index>
var failures := 0
const GOOD := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\"><path d=\"M12 2v20\"/><circle cx=\"12\" cy=\"12\" r=\"10\"/></svg>"

func run() -> void:
	var variants := [
		GOOD,                                   # 0 valid
		GOOD.substr(0, GOOD.length() / 2),      # 1 truncated download (cut inside the path element)
		GOOD.substr(0, GOOD.find("<circle")),   # 2 truncated between elements (root never closed)
		"<svg></svg>",                          # 3 no size
		"<svg><not closed",                     # 4
		"",                                     # 5 empty file
		"<html><body>404 Not Found</body></html>",   # 6 an error page saved as .svg
	]
	var i := int(OS.get_environment("XMOD_SVG"))
	var p := App.cache_dir("xmod-svg").path_join("v%d.svg" % i)
	var fa := FileAccess.open(p, FileAccess.WRITE)
	fa.store_string(variants[i])
	fa.close()
	print("XMOD: svg variant %d: %s" % [i, str(variants[i]).left(60)])
	var img := LibImport.load_image(p)
	print("XMOD: svg variant %d survived, image=%s" % [i, "null" if img == null else str(img.get_size())])
