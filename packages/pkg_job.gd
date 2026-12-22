class_name PkgJob
extends RefCounted
## An import or update of a package as small steps on the main thread: run() does them at once, PkgProgress.run() spreads
## them over frames. `closing` steps (links between the entries, the record of what was made) also run when it is stopped
## early, so what was made until then is complete and known as part of the package.

## Main-thread time per frame while a progress window is open.
const SLICE_MS := 80

var steps: Array[Callable] = []
var closing: Array[Callable] = []
var result: Dictionary = {}
var files: DmcPack.Files = null        # of the package (files.failed: what could not be read)
var finished := false

var _next := 0


## Everything at once. -> result
func run() -> Dictionary:
	while step():
		pass
	return result


## The next step. -> false when it was the last one.
func step() -> bool:
	if finished:
		return false
	var c := steps[_next] if _next < steps.size() else (closing[_next - steps.size()] if _next < steps.size() + closing.size() else Callable())
	_next += 1
	if c.is_valid():
		c.call()
	finished = _next >= steps.size() + closing.size()
	if finished:                          # the steps hold the package and the importer
		steps.clear()
		closing.clear()
	return not finished


## The app quits: no further entries, but what was made is finished and recorded.
func stop() -> void:
	if finished:
		return
	_next = maxi(_next, steps.size())
	run()


func fraction() -> float:
	return 1.0 if finished else float(_next) / maxf(1.0, steps.size() + closing.size())
