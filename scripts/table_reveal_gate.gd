class_name TableRevealGate
extends Node
## The hand-over from the menu to the table without the intro: watches the table's own signals until the table
## can be shown - Table, Battlemap, Terrain, Miniatures - and names the stage on the menu's loading picture.
## `revealed` fires once: when every stage is done, or after CAP_S (by_cap). A fresh table has no pieces and
## no models, so its Terrain and Miniatures are done at once; a join first waits for the host's state.

signal stage_changed(stage: String, ratio: float)
signal revealed(by_cap: bool)

const STAGES: Array[String] = ["Table", "Battlemap", "Terrain", "Miniatures"]
## Upper bound from the cold-cache capture series (the battlemap arrived ~18-20 s into Main); after it the table
## shows with its bundled surface and the battlemap swaps in when it arrives.
const CAP_S := 20.0
const WAITING_FOR_HOST := "Waiting for the host"
## A join whose host has not answered by the cap: the table opens anyway, with this one line.
const HOST_LATE := "The host has not sent the table yet. It arrives as soon as the host answers."

var done: Array[String] = []
var _table: Node = null
var _caching := false
var _revealed := false
var _main: Node = null
var _mode := ""
var _cap := 0


## Count the scene load once alongside the table steps. Both producers feed the same bar.
static func loading_progress(scene_fraction: float, completed: int = 0) -> float:
	return (clampf(scene_fraction, 0.0, 1.0) + completed) / (1 + STAGES.size())


## Starts the gate under `main` for `mode`: "new" (a table from the setup), "load" or "join".
static func start(main: Node, mode: String) -> TableRevealGate:
	var gate := TableRevealGate.new()
	gate.name = "TableRevealGate"
	main.add_child(gate)
	gate._watch(main, mode)
	return gate


func _watch(main: Node, mode: String) -> void:
	_main = main
	_mode = mode
	for overlay: Node in get_tree().get_nodes_in_group("transition_overlay"):
		if overlay.has_method("set_stages"):
			overlay.set_stages(PackedStringArray(STAGES))
			overlay.set_progress(loading_progress(1.0))
	_table = main.get("table")
	if mode != "new":  # a new table counts from its size (the direct chooser may stand open for long)
		_start_cap()
	_table.battlemap_settled.connect(
		func(biome: String, _applied: bool) -> void:
			if biome == _table.biome:
				_look()
	)
	_look()
	var models: Object = (
		main.opr_army_manager.model_library if main.get("opr_army_manager") != null else null
	)
	if models != null:
		models.caching_started.connect(func(_total: int) -> void: _caching = true)
		models.caching_finished.connect(
			func() -> void:
				_caching = false
				if done.has("Table"):
					tick("Miniatures")
		)
	var save_manager: Node = main.get("save_manager")
	match mode:
		"load":
			PendingOpponent.store({})
			save_manager.load_completed.connect(
				func(_count: int) -> void: _arrived(), CONNECT_ONE_SHOT
			)
			save_manager.load_failed.connect(_on_load_refused, CONNECT_ONE_SHOT)
		"join":  # the host's state is applied inside a restore; its unlock is the first moment it stands
			PendingOpponent.store({})
			save_manager.connect("_restore_unlocked", _arrived, CONNECT_ONE_SHOT)
			_show(WAITING_FOR_HOST)
		_:  # a new table: it stands once the setup's size is applied (deferred from main's _ready)
			_watch_new_table()


func _watch_new_table() -> void:
	_table.table_resized.connect(
		func(_feet: Vector2) -> void:
			_start_cap()
			if PendingLayout.has_pending():
				_lay_out()
			else:
				PendingOpponent.apply(_main)
				_arrived.call_deferred(),  # the ground is chosen right after the size, in the same call
		CONNECT_ONE_SHOT
	)


## A file can change after the menu checks it. Wait for a new table size even if the
## original load timer expires while the player is choosing.
func _on_load_refused(_error: String) -> void:
	_mode = "new"
	_cap += 1
	_watch_new_table()
	_main._prompt_table_size()


## Cancel returns to the menu without a reveal. Its loading overlay lives under the
## scene root and would otherwise keep intercepting clicks after the scene change.
func _exit_tree() -> void:
	if not _revealed:
		_main._dismiss_transition_overlay()


## The setup's layout (step 04), one frame after the resize has cleared the editor; then the table stands.
func _lay_out() -> void:
	await get_tree().process_frame
	PendingLayout.apply(_main)
	PendingOpponent.apply(_main)
	_arrived()


func _start_cap() -> void:
	_cap += 1
	get_tree().create_timer(CAP_S).timeout.connect(_on_cap.bind(_cap))


func _on_cap(cap: int) -> void:
	if cap == _cap:
		_reveal(true)


## The table stands (built, loaded or synced): its pieces came with it; models are done unless they still cache.
func _arrived() -> void:
	tick("Table")
	tick("Terrain")
	if not _caching:
		tick("Miniatures")


## Marks `stage` done and looks what is left.
func tick(stage: String) -> void:
	if not done.has(stage):
		done.append(stage)
	_look()


## The overlay names the next stage; nothing left reveals the table.
func _look() -> void:
	if _revealed:
		return
	var left := _left()
	_show(str(left[0]) if not left.is_empty() else "")
	if left.is_empty():
		_reveal(false)


## The stages still open. The ground is never collected, the table is asked each time: it may have settled before
## the gate stood, and the save or the host may choose another one after that.
func _left() -> Array[String]:
	return STAGES.filter(
		func(s: String) -> bool:
			return not (_table.ground_settled() if s == "Battlemap" else done.has(s))
	)


func _show(stage: String) -> void:
	var ready := STAGES.size() - _left().size()
	stage_changed.emit(stage, float(ready) / float(STAGES.size()))
	for overlay: Node in get_tree().get_nodes_in_group("transition_overlay"):
		if overlay.has_method("set_stage"):
			overlay.set_stage(stage)
			overlay.set_progress(loading_progress(1.0, ready))


func _reveal(by_cap: bool) -> void:
	if _revealed:
		return
	_revealed = true
	if by_cap and _mode == "join" and not done.has("Table") and _main.has_method("_show_toast"):
		_main._show_toast(HOST_LATE)
	revealed.emit(by_cap)
	TableArrival.start(_main, _mode)
	queue_free.call_deferred()
