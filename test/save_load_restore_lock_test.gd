extends GdUnitTestSuite
## A file load holds the restore lock, so the periodic autosave never snapshots a half-rebuilt table. load_game
## used to clear the table and rebuild it over several frames (it yields after every restored object) without the
## lock the other restore paths take, and the autosave gate only reads that lock: a timer tick mid-load wrote the
## partial table into a recovery slot. Through the real load_game and the real AutosaveController timer path.

const ObjectManagerScript = preload("res://scripts/object_manager.gd")
const SAVE_PATH := "user://save_load_restore_lock_test.nml"
const MODELS := 4
const IMPORTED := "user://tts_cache/models/restore_lock_piece.obj"   # where the model of an old import lies in the cache

var _om: Node3D
var _sm: SaveManager
var _autosave: AutosaveController
var _autosaved: Array = []
var _load_results: Array = []
var _scratch: Array = []


func before_test() -> void:
	_autosaved = []
	_load_results = []
	_scratch = [SAVE_PATH]
	_om = auto_free(ObjectManagerScript.new())
	add_child(_om)
	_sm = auto_free(SaveManager.new())
	add_child(_sm)
	_sm.object_manager = _om
	for i in MODELS:
		_om.spawn_miniature(Vector3(0.1 * i, 0.0, 0.2), false, 10 + i)
	assert_int(_sm.save_game(SAVE_PATH)).is_equal(OK)
	_autosave = auto_free(AutosaveController.new())
	add_child(_autosave)
	_autosave.setup(_sm, null, _om, null)
	_autosave.test_slot_dir = "user://"
	_autosave.autosaved.connect(func(path: String) -> void: _autosaved.append(path))


func after_test() -> void:
	for path: String in _scratch + _autosaved:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path) if path.begins_with("user://") else path)


## Start load_game without awaiting it; its result lands in _load_results when it returns.
func _start_load(path: String, prepare := Callable()) -> void:
	var run := func() -> void: _load_results.append(await _sm.load_game(path, prepare))
	run.call()


func _await_load(max_frames: int = 120) -> void:
	for _i in max_frames:
		if not _load_results.is_empty():
			return
		await get_tree().process_frame


func _selectables() -> int:
	return _om.get_children().filter(func(c: Node) -> bool:
		return c.is_in_group("selectable") and not c.is_queued_for_deletion()).size()


func test_an_autosave_tick_mid_load_does_not_snapshot_the_partial_table() -> void:
	var lock_at_completed: Array = []
	_sm.load_completed.connect(func(_count: int) -> void: lock_at_completed.append(_sm.is_restore_in_flight()))
	_start_load(SAVE_PATH)
	await get_tree().process_frame   # the old table is freed; the load is between two restored objects
	var restored := _selectables()
	assert_bool(_load_results.is_empty()).override_failure_message("the load finished before the tick").is_true()
	assert_bool(restored > 0 and restored < MODELS) \
		.override_failure_message("not mid-load: %d of %d models on the table" % [restored, MODELS]).is_true()
	_autosave._on_timer_tick()
	assert_array(_autosaved).override_failure_message(
		"the timer autosaved a half-restored table (%d of %d models) into %s" % [restored, MODELS, _autosaved]) \
		.is_empty()
	await _await_load()
	assert_array(_load_results).is_equal([OK])
	assert_bool(_sm.is_restore_in_flight()).override_failure_message("the load kept the restore lock").is_false()
	assert_array(lock_at_completed).override_failure_message("load_completed fired under the lock").is_equal([false])
	# Saving resumes once the load is done, and the snapshot is the whole table.
	_autosave._on_timer_tick()
	assert_int(_autosaved.size()).override_failure_message("autosave did not resume after the load").is_equal(1)
	if _autosaved.size() == 1:
		var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_autosaved[0]))
		assert_int((saved["objects"] as Array).size()).is_equal(MODELS)


## A refused file never takes the lock: it is refused at once even while another restore holds the lock (it does
## not queue behind it), and it leaves nothing to release.
func test_a_refused_file_never_takes_the_lock() -> void:
	var state: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	state["table"] = []
	var damaged := "user://save_load_restore_lock_damaged.nml"
	var f := FileAccess.open(damaged, FileAccess.WRITE)
	f.store_string(JSON.stringify(state))
	f.close()
	_scratch.append(damaged)
	var gen: int = await _sm.begin_restore()   # an army arriving from a peer holds the lock
	_start_load(damaged)
	await get_tree().process_frame
	assert_array(_load_results).override_failure_message("the damaged file waited for the lock").is_equal(
		[ERR_INVALID_DATA])
	_sm.end_restore(gen)
	assert_bool(_sm.is_restore_in_flight()).override_failure_message("the refused load kept the lock").is_false()
	_load_results = []
	_start_load(SAVE_PATH)
	await _await_load()
	assert_array(_load_results).override_failure_message("the next load never finished").is_equal([OK])
	assert_bool(_sm.is_restore_in_flight()).is_false()


## A load waits for a restore that is already running (an army arriving from a peer) instead of clearing under it.
func test_a_load_waits_for_a_running_restore() -> void:
	var gen: int = await _sm.begin_restore()
	_start_load(SAVE_PATH)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_array(_load_results).override_failure_message("the load ran through a held restore lock").is_empty()
	assert_int(_selectables()).override_failure_message("the load cleared the table under a running restore") \
		.is_equal(MODELS)
	_sm.end_restore(gen)
	await _await_load()
	assert_array(_load_results).is_equal([OK])
	assert_bool(_sm.is_restore_in_flight()).is_false()


## Loads can meet: a file that is refused while another one is built ends nothing, and one more load waits for its turn. That no file is
## loading any more is said once, when the last one is over.
func test_the_end_is_said_once_after_the_last_load() -> void:
	var ended: Array = []
	_sm.load_ended.connect(func() -> void: ended.append(_load_results.size()))
	_start_load(SAVE_PATH)
	await get_tree().process_frame
	_start_load("user://save_load_restore_lock_no_such_file.nml")
	assert_int(_load_results.size()).override_failure_message("the missing file waited for the lock").is_equal(1)
	_start_load(SAVE_PATH)
	assert_int(_sm.loads).is_equal(2)
	for _i in 240:
		if _load_results.size() == 3:
			break
		await get_tree().process_frame
	assert_array(_load_results.slice(1)).is_equal([OK, OK])
	assert_array(ended).is_equal([2])   # said by the last one just before it returns
	assert_int(_sm.loads).is_equal(0)


## The table of a host who may lose the role.
class Role extends Node:
	var guest := false
	var goes := true
	func follows_a_host() -> bool:
		return guest
	func is_multiplayer_active() -> bool:
		return false


func _await_loads(count: int) -> void:
	for _i in 240:
		if _load_results.size() == count:
			break
		await get_tree().process_frame
	await get_tree().process_frame


## The handlers of load_completed put back what their file brought: they find this file's table, and the next load starts after them.
func test_a_waiting_load_starts_after_the_first_one_was_heard() -> void:
	var heard: Array = []
	_sm.load_completed.connect(func(_count: int) -> void: heard.append(_selectables()))
	_start_load(SAVE_PATH)
	await get_tree().process_frame
	_start_load(SAVE_PATH)
	await _await_loads(2)
	assert_array(_load_results).is_equal([OK, OK])
	assert_array(heard).override_failure_message("models on the table at each load_completed: %s" % [heard]).is_equal([MODELS, MODELS])


## The host's link drops while the first file is being built, or while its miniatures are still fetched: nothing of that load
## stops, so the second file still waits for it. A build that does hang on the link is given up as before.
func test_a_lost_link_keeps_two_files_apart(fetching: bool, test_parameters := [[false], [true]]) -> void:
	var heard: Array = []
	_sm.load_completed.connect(_count_models.bind(heard))
	_start_load(SAVE_PATH, _some_frames if fetching else Callable())
	await get_tree().process_frame
	_start_load(SAVE_PATH)
	assert_bool(_selectables() < MODELS).override_failure_message("fixture: %d models when the link drops" % _selectables()).is_equal(not fetching)
	_sm.reset_restore_lock()
	assert_bool(_sm.is_restore_in_flight()).override_failure_message("half a table counts as whole").is_true()
	await _await_loads(2)
	assert_array(_load_results).is_equal([OK, OK])
	assert_array(heard).override_failure_message("models on the table at each load_completed: %s" % [heard]).is_equal([MODELS, MODELS])
	assert_int(_selectables()).override_failure_message("both files stand on one table").is_equal(MODELS)
	assert_bool(_sm.is_restore_in_flight()).is_false()
	await _sm.begin_restore()
	_sm.reset_restore_lock()
	assert_bool(_sm.is_restore_in_flight()).override_failure_message("a build that hangs on the link blocks the table").is_false()


## An army from the other player waits for the table, the link drops, and a file that is refused wakes everybody: the army is
## given up, and the table stays with the one who builds it.
func test_an_army_that_is_given_up_frees_no_table(builds: String, test_parameters := [["a file"], ["a list"]]) -> void:
	var heard: Array = []
	_sm.load_completed.connect(_count_models.bind(heard))
	var list := -1
	if builds == "a file":
		_start_load(SAVE_PATH)
	else:
		list = await _sm.begin_restore(SaveManager.Restore.IMPORT)
	await get_tree().process_frame
	var given_up: Array = []
	_receive_an_army(given_up)
	_start_load(SAVE_PATH)
	_sm.reset_restore_lock()
	_start_load("user://save_load_restore_lock_no_such_file.nml")
	assert_array(given_up).override_failure_message("the army of the old link still counts").is_equal([true])
	assert_bool(_sm.is_restore_in_flight()).is_true()
	await get_tree().process_frame
	assert_array(heard).override_failure_message("the next file was let in").is_empty()
	if list >= 0:
		assert_bool(_sm.building_army()).override_failure_message("the next file was let in").is_true()
		_sm.end_restore(list)
	await _await_loads(3 if list < 0 else 2)
	assert_array(heard).override_failure_message("models on the table at each load_completed: %s" % [heard]).is_equal(
		[MODELS, MODELS] if list < 0 else [MODELS])
	assert_bool(_sm.is_restore_in_flight()).is_false()


func _receive_an_army(given_up: Array) -> void:
	var generation: int = await _sm.begin_restore(SaveManager.Restore.RECEIVE)
	given_up.append(_sm.restore_superseded(generation))
	_sm.end_restore(generation)


## An older file can hold an object of the former Tabletop Simulator import. Nothing fetches its model any more: without it in the
## cache, or with a broken file there, its bare base stands. The load comes to its end, every table holds and saves the same
## pieces, and where the model is, it is shown again from such a save.
func test_an_object_stands_with_and_without_its_model() -> void:
	var older := _file_with_an_import([99], true)
	var tables: Array = []
	for model: String in ["v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n", "", "<html>Not Found</html>"]:
		_write(IMPORTED, model)
		if model.is_empty():
			DirAccess.remove_absolute(IMPORTED)
		await _load_alone(older)
		var stands: Node3D = _om.find_by_network_id(99)
		assert_object(stands).override_failure_message("model '%s': the piece is missing" % model.left(6)).is_not_null()
		if stands == null:
			return
		assert_bool(_shows_a_model(stands)).override_failure_message("fixture: model '%s'" % model.left(6)).is_equal(model.begins_with("v"))
		var objects: Array = _sm.serialize_game_state()["objects"]
		for object: Dictionary in objects:
			object.erase("name")   # of the node; the table before may still hold it
		tables.append(str([_om._object_counter, objects]))
	assert_str(tables[1]).override_failure_message("without the model the table is another one").is_equal(tables[0])
	assert_str(tables[2]).override_failure_message("with a broken model the table is another one").is_equal(tables[0])
	assert_int(_sm.save_game(older)).is_equal(OK)
	_write(IMPORTED, "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n")
	await _load_alone(older)
	assert_bool(_shows_a_model(_om.find_by_network_id(99))).override_failure_message("the save without the model lost where it is from").is_true()


## A file that does not say how far its numbers went, and perhaps not where the model is from either: the piece stands and is
## counted, and the next new piece gets a free number.
func test_the_next_piece_after_a_bare_base_has_its_own_number(with_address: bool, test_parameters := [[true], [false]]) -> void:
	var older := _file_with_an_import([30001, 40002], false, "https://models.invalid/ugc/1/restore_lock_piece/" if with_address else "")
	await _load_alone(older)
	assert_object(_om.find_by_network_id(30001)).override_failure_message("the piece is missing").is_not_null()
	var next: Node3D = _om.spawn_sandbox_terrain("blocker_6x3", ObjectManagerScript.SandboxPropKind.BLOCKER, Vector3(0.5, 0.0, 0.5), false)
	assert_int(int(next.get_meta("network_id"))).override_failure_message("two pieces have the number 40002").is_equal(40003)


func _shows_a_model(piece: Node3D) -> bool:
	return piece.find_children("*", "MeshInstance3D", true, false).size() > 1


## A file with the import at the first id; a second id is a blocker behind it. `with_the_rest`: also what SAVE_PATH holds.
func _file_with_an_import(ids: Array, with_the_rest: bool, address := "https://models.invalid/ugc/1/restore_lock_piece/") -> String:
	var state: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	var import := {"type": "tts_import", "network_id": ids[0], "position": [0.3, 0.0, -0.1], "rotation": [0.0, 0.0, 0.0],
		"tts_mesh_url": address, "tts_diffuse_url": ""}
	if with_the_rest:
		(state["objects"] as Array).insert(1, import)
	else:
		state["objects"] = [import, {"type": "sandbox_terrain", "network_id": ids[1], "prop_id": "blocker_6x3",
			"prop_kind": ObjectManagerScript.SandboxPropKind.BLOCKER, "position": [0.0, 0.0, 0.0], "rotation": [0.0, 0.0, 0.0]}]
		state.erase("object_counter")
	var older := "user://save_load_restore_lock_older.nml"
	_scratch.append_array([older, IMPORTED])
	DirAccess.make_dir_recursive_absolute(IMPORTED.get_base_dir())
	_write(older, JSON.stringify(state))
	return older


func _load_alone(path: String) -> void:
	_load_results = []
	_start_load(path)
	await _await_loads(1)
	assert_array(_load_results).override_failure_message("the load waits for a download nobody starts").is_equal([OK])
	assert_bool(_sm.is_restore_in_flight()).is_false()


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _count_models(_count: int, heard: Array) -> void:
	heard.append(_selectables())


func _some_frames(_state: Dictionary) -> void:
	for i in 5:
		await get_tree().process_frame


func _takes_the_table(_count: int, got: Array) -> void:
	var generation: int = await _sm.begin_restore()
	got.append(_sm.is_restore_in_flight())
	_sm.end_restore(generation)


## A handler of load_completed that itself waits for the table gets it, also while another file waits.
func test_a_handler_that_waits_for_the_table_gets_it(files: int, test_parameters := [[1], [2]]) -> void:
	var got: Array = []
	_sm.load_completed.connect(_takes_the_table.bind(got))
	for file in files:
		_start_load(SAVE_PATH)
	await _await_loads(files)
	assert_int(_load_results.size()).override_failure_message("a load never finished").is_equal(files)
	assert_int(got.size()).override_failure_message("a handler still waits").is_equal(files)
	assert_bool(_sm.is_restore_in_flight()).is_false()


func _sets(_heard: Variant, role: Role, guest: bool) -> void:
	role.guest = guest


func _the_role_goes_once(role: Role) -> void:
	if role.goes:
		role.goes = false
		await get_tree().process_frame
		role.guest = true


## A load that breaks off, the first one or the one that waited, leaves nothing locked for those behind it.
func test_a_load_that_breaks_off_lets_the_next_one_in(first: bool, test_parameters := [[true], [false]]) -> void:
	var role: Role = auto_free(Role.new())
	_sm.network_manager = role
	if first:   # it stops while it holds the lock
		_sm.load_failed.connect(_sets.bind(role, false))
		_sm.before_table_replaced = _the_role_goes_once.bind(role)
	else:   # the role is lost when the first one is done
		_sm.load_completed.connect(_sets.bind(role, true))
	_start_load(SAVE_PATH)
	_start_load(SAVE_PATH)
	assert_int(_sm.loads).is_equal(2)
	await _await_loads(2)
	assert_array(_load_results).contains_exactly_in_any_order([OK, ERR_UNAUTHORIZED])   # the first one returns after it has let the next one in
	assert_bool(_sm.is_restore_in_flight()).is_false()
	role.guest = false
	_start_load(SAVE_PATH)
	await _await_loads(3)
	assert_int(_load_results.size()).override_failure_message("the next load never got the table").is_equal(3)
	assert_int(_load_results[2]).is_equal(OK)
