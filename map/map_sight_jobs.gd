class_name MapSightJobs
extends RefCounted
## Performance package 4: the job queue behind MapVision — sight worked out on WorkerThreadPool instead of the frame.
## It knows nothing about sight: a job is a Callable that returns a Dictionary, filed under a slot (one sight source).
##
## RULE per slot: at most ONE job in flight plus the NEWEST waiting request. A newer request replaces the waiting one
## (never the one in flight); when the job in flight is done, poll() hands it out and starts the waiting request. So the
## results of a slot come in the order they were asked for, and however fast requests come in, a slot never has more
## than one job on the pool.
##
##     var jobs := MapSightJobs.new()
##     jobs.ask("pc1", key, MapVision.job_work.bind(...), "ahead", {"epoch": 3})
##     for job in jobs.poll():          # main thread, once per frame while jobs.busy()
##         use(job.slot, job.key, job.out)
##     jobs.drop("pc1")                 # its result is never handed out; nothing waits
##
## The work must only touch what it was given (copies, or lists nobody changes any more) and what it returns.
##
## WHO RUNS A JOB: whoever takes it first, exactly once (Job.run). Normally a pool thread. The main thread may take it
## too — finish() — and then never waits for a job that no thread has begun: with every pool thread busy (imports,
## thumbnails) it does the work itself, and otherwise it waits for at most the rest of one job. clear() uses the same
## rule, so closing a map never hangs behind a queue.
##
## HOW MANY AT ONCE: of the requests filed with in_turn = true (what is asked for again and again: the look ahead of a
## drag) at most `at_once` are on the pool at the same time; the others wait for their turn in the order they were
## asked for (a slot that just got a result goes to the back), and poll() hands the next ones to the pool. Six sources
## asked in every frame of a drag used to keep six pool threads busy all the time: on a machine with four fast cores
## they took the main and the render thread's cores, and as soon as a job lasted longer than a frame (a warm or busy
## machine, darkness with many lights) the drag itself stuttered. A request that still waits for its turn is simply
## replaced by a newer one for its slot. Not limited: requests without in_turn (a door: once, and its result should
## come soon), and finish_all() (there the main thread waits for the results and every core may help). A dropped job a
## thread has already begun runs to its end beside the limit: drop() never waits.
##
## TESTS: hold = true hands nothing to the pool. A job stays "in flight" until release(slot) runs it on the calling
## thread; the next poll() hands it out. Results can so be held back and let go in any order.

## One piece of work. `out` belongs to whoever runs it until it is done; the main thread reads it only after that.
class Job extends RefCounted:
	var slot := ""
	var key := ""
	## What the owner asked it for, and what it wants to know when the result comes back (main thread only).
	var tag := ""
	var meta: Dictionary = {}
	var work: Callable
	var out: Dictionary = {}
	var task := -1               # WorkerThreadPool task, -1 = not on the pool
	var in_turn := false         # asked for with in_turn: it takes its turn on the pool (MapSightJobs.at_once)
	var pooled := false          # … and its queue counts it among the jobs it has there
	var done := false            # main thread: `out` is complete
	var _lock := Mutex.new()
	var _taken := false

	## Do the work unless somebody already took it. -> true: this call did it. Any thread.
	func run() -> bool:
		_lock.lock()
		var mine := not _taken
		_taken = true
		_lock.unlock()
		if mine:
			out = work.call()
		return mine

	## Nobody may begin it any more. -> false: somebody already has. Main thread.
	func take_away() -> bool:
		_lock.lock()
		var mine := not _taken
		_taken = true
		_lock.unlock()
		return mine


## Tests: nothing goes to the pool (see TESTS above).
var hold := false
## Jobs asked for with in_turn that are on the pool at the same time (see HOW MANY AT ONCE); 0 = no limit.
var at_once := default_at_once()
## Counters (tests, a later performance display): jobs begun, results handed out by poll(), waiting requests replaced
## by a newer one, jobs and requests dropped.
var started := 0
var delivered := 0
var replaced := 0
var dropped := 0

var _flying: Dictionary = {}     # slot -> Job in flight
var _waiting: Dictionary = {}    # slot -> Job, the newest request behind it
var _line: Array[String] = []    # slots whose job in flight waits for its turn on the pool (at_once), oldest first
var _on_pool := 0                # jobs in flight that were handed to the pool


## A quarter of the processors, between 1 and 4: on four fast cores plus slow ones (10 processors) two jobs at once
## leave the main and the render thread their cores, and two fast cores do more sight per frame than six mixed ones.
static func default_at_once() -> int:
	return clampi(OS.get_processor_count() / 4, 1, 4)
# pool tasks nobody needs any more (dropped, or done by the main thread first): kept until the pool is through with
# them, because a task must be waited for once and its Callable needs its job alive. reap() lets go of those that are
# through; poll(), finish_all() and clear() call it, and MapVision at every compute().
static var _orphans: Array[Job] = []


## File a request. A slot whose job in flight or whose waiting request already has this key keeps it.
## in_turn: it takes its turn on the pool (see HOW MANY AT ONCE).
func ask(slot: String, key: String, work: Callable, tag: String = "", meta: Dictionary = {}, in_turn: bool = false) -> void:
	var f: Job = _flying.get(slot)
	if f != null and f.key == key:
		if _waiting.has(slot):       # back at what is being worked out: the request behind it is of no use
			_waiting.erase(slot)
			replaced += 1
		return
	var w: Job = _waiting.get(slot)
	if w != null and w.key == key:
		return
	var job := make(slot, key, work, tag, meta)
	job.in_turn = in_turn
	if f == null:
		_start(job)
	elif not hold and f.task < 0 and not f.done and _line.has(slot):
		_flying[slot] = job          # still waiting for its turn: the newer request takes its place in the line
		replaced += 1
		if not in_turn:
			_line.erase(slot)
			to_pool(job)
	else:
		if w != null:
			replaced += 1
		_waiting[slot] = job


## A job that is in no slot (MapVision works several sources out at once with them and finishes them itself).
static func make(slot: String, key: String, work: Callable, tag: String = "", meta: Dictionary = {}) -> Job:
	var job := Job.new()
	job.slot = slot
	job.key = key
	job.work = work
	job.tag = tag
	job.meta = meta
	return job


## Hand a job to the pool (high priority: somebody waits for it, before imports and thumbnails).
static func to_pool(job: Job) -> void:
	if job.task < 0:
		job.task = WorkerThreadPool.add_task(job.run, true, "Map sight")


## Main thread: have the result of `job` now. Runs it here when no thread has begun it, waits for it otherwise.
static func finish(job: Job) -> void:
	if job.done:
		return
	if job.run():
		if job.task >= 0:
			_orphans.append(job)     # its pool task will find nothing to do
	elif job.task >= 0:
		WorkerThreadPool.wait_for_task_completion(job.task)
		job.task = -1
	job.done = true


## Main thread: have the results of all these jobs now. The first one is done here; then, from the back (the pool
## takes them from the front), every job no thread has begun; only then the rest is waited for.
## Lets go of older pool tasks nobody needed first (reap): figures that are only moved never poll(), and on a machine
## with few free pool threads the main thread takes a job or two of every batch — they would pile up until a door.
static func finish_all(batch: Array[Job]) -> void:
	reap()
	if batch.is_empty():
		return
	finish(batch[0])
	for k in range(batch.size() - 1, 0, -1):
		var job := batch[k]
		if not job.done and job.run():
			job.done = true
			if job.task >= 0:
				_orphans.append(job)
	for job in batch:
		finish(job)


## Main thread: the result of a finished job was read — it lets go of its inputs and its result. (When the main
## thread did the work, the job waits in the list of pool tasks nobody needed until the pool gets to it; with every
## pool thread busy for long that list grows, and so it holds empty jobs only.)
static func spent(job: Job) -> void:
	if job.done:
		job.work = Callable()
		job.out = {}


func _start(job: Job) -> void:
	_flying[job.slot] = job
	started += 1
	if hold:
		return
	if job.in_turn:
		_line.append(job.slot)
		_pump()
	else:
		to_pool(job)


# Hand the jobs that wait for their turn to the pool, as many as may be there at once.
func _pump() -> void:
	while not _line.is_empty() and (at_once <= 0 or _on_pool < at_once):
		var job: Job = _flying.get(_line.pop_front())
		if job != null and job.task < 0 and not job.done:
			to_pool(job)
			job.pooled = true
			_on_pool += 1


# A job leaves its slot (delivered, taken, dropped): its place on the pool or in the line is free.
func _left(slot: String, job: Job) -> void:
	if job.pooled:
		job.pooled = false
		_on_pool -= 1
	_line.erase(slot)


## The job in flight of a slot (null if none) and the key of its newest request ("" if none).
func flying(slot: String) -> Job:
	return _flying.get(slot)


func newest_key(slot: String) -> String:
	var w: Job = _waiting.get(slot)
	if w != null:
		return w.key
	var f: Job = _flying.get(slot)
	return f.key if f != null else ""


func has(slot: String) -> bool:
	return _flying.has(slot)


func busy() -> bool:
	return not _flying.is_empty()


func slots() -> PackedStringArray:
	return PackedStringArray(_flying.keys())


## Take the job in flight out of its slot if it has exactly this key — the caller finishes it itself (finish()).
## The waiting request behind it is dropped. null: no such job.
func take(slot: String, key: String) -> Job:
	var f: Job = _flying.get(slot)
	if f == null or f.key != key:
		return null
	_flying.erase(slot)
	_waiting.erase(slot)
	_left(slot, f)
	_pump()
	return f


## Finished jobs, each exactly once (main thread); their slots start the request that waited behind them.
func poll() -> Array[Job]:
	reap()
	var out: Array[Job] = []
	for slot: String in _flying.keys():
		var job: Job = _flying[slot]
		if not job.done:
			if job.task < 0 or not WorkerThreadPool.is_task_completed(job.task):
				continue
			WorkerThreadPool.wait_for_task_completion(job.task)
			job.task = -1
			job.done = true
		_flying.erase(slot)
		_left(slot, job)
		delivered += 1
		out.append(job)
		var w: Job = _waiting.get(slot)
		if w != null:
			_waiting.erase(slot)
			_start(w)
	if not hold:
		_pump()
	return out


## Forget what a slot works on and waits for ("" = every slot): the results are never handed out. Never waits.
func drop(slot: String = "") -> void:
	for s: String in (_flying.keys() if slot.is_empty() else [slot]):
		var f: Job = _flying.get(s)
		if f == null:
			continue
		_flying.erase(s)
		_left(s, f)
		dropped += 1
		if f.task >= 0 and not f.done:
			if f.take_away():        # a job no thread has begun does no work at all …
				f.work = Callable()  # … and needs its inputs no longer
			_orphans.append(f)
	if slot.is_empty():
		dropped += _waiting.size()
		_waiting.clear()
	elif _waiting.has(slot):
		_waiting.erase(slot)
		dropped += 1
	if not hold:
		_pump()


## Like drop(), and afterwards no thread works on a job of this queue any more (the map closes): waits for the jobs a
## thread has already begun — at most the rest of one job each — and for no other.
func clear() -> void:
	for s: String in _flying.keys():
		var f: Job = _flying[s]
		if f.task >= 0 and not f.done:
			if f.take_away():
				f.work = Callable()
				_orphans.append(f)
			else:
				WorkerThreadPool.wait_for_task_completion(f.task)
				f.task = -1
		dropped += 1
	_flying.clear()
	_line.clear()
	_on_pool = 0
	dropped += _waiting.size()
	_waiting.clear()
	reap()


## Tests (hold): run the job in flight of a slot on this thread. -> false: nothing in flight there, or already done.
func release(slot: String) -> bool:
	var f: Job = _flying.get(slot)
	if f == null or f.done:
		return false
	finish(f)
	return true


## Let go of the pool tasks nobody needed once the pool is through with them.
static func reap() -> void:
	if _orphans.is_empty():
		return
	var left: Array[Job] = []
	for job in _orphans:
		if job.task >= 0 and not WorkerThreadPool.is_task_completed(job.task):
			left.append(job)
		elif job.task >= 0:
			WorkerThreadPool.wait_for_task_completion(job.task)
			job.task = -1
	_orphans = left


static func orphan_count() -> int:
	return _orphans.size()
