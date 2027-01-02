extends GdUnitTestSuite
## A piece of the former Tabletop Simulator import in an older saved game. Nothing fetches its model any more, and a table that
## does not have it in its cache shows the bare base: the same piece, for both players, for every hand and for the next save.
## Real: the main scene, the saved game, the host's full table as a guest builds it.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const SAVE := "user://piece_without_its_model.nml"
const CACHED := "user://tts_cache/models/bare_base_piece.obj"
const ID := 30001
const PIECE := {"type": "tts_import", "network_id": ID, "position": [0.3, 0.0, -0.1], "rotation": [0.0, 30.0, 0.0],
	"tts_mesh_url": "https://models.invalid/ugc/1/bare_base_piece/", "tts_diffuse_url": ""}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	for path in [SAVE, CACHED]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## The saved game with the piece, opened on a table that has its model in the cache or not.
func _open_the_file(seat: String, with_model: bool) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_model_in_the_cache(with_model)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	var state: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
	state["objects"] = [PIECE]
	var file := FileAccess.open(SAVE, FileAccess.WRITE)
	file.store_string(JSON.stringify(state))
	file.close()
	assert_int(await _t.main.save_manager.load_game(SAVE)).is_equal(OK)
	await E2EBoot.settle(get_tree())


func _model_in_the_cache(there: bool) -> void:
	DirAccess.make_dir_recursive_absolute(CACHED.get_base_dir())
	if there:
		var file := FileAccess.open(CACHED, FileAccess.WRITE)
		file.store_string("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n")
		file.close()
	else:
		DirAccess.remove_absolute(CACHED)


func _piece(id := ID) -> Node3D:
	return _t.main.object_manager.find_by_network_id(id)


func _meshes() -> int:
	return _piece().find_children("*", "MeshInstance3D", true, false).size()


## What the table would save or send of its pieces, and the number the next piece counts on from. Without the node's name, which
## nobody reads: here the host's old piece still holds it.
func _pieces() -> String:
	var objects: Array = _t.main.save_manager.serialize_game_state()["objects"]
	for object: Dictionary in objects:
		object.erase("name")
	return JSON.stringify([objects, _t.main.object_manager._object_counter], " ", true)


func test_a_guest_without_the_model_holds_the_same_piece() -> void:
	await _open_the_file("O", true)
	assert_int(_meshes()).override_failure_message("fixture: the host's model is not shown").is_greater(1)
	_t.seat_guest(30.0)
	ReplacedTable.send_table(_t.main, true)
	var states: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state")
	var host := _pieces()
	_model_in_the_cache(false)
	_t.net.is_host = false
	_t.net.my_slot = 2
	await ReplacedTable.build_full_table(_t.main, (states.back()["p"]["state"] as Dictionary).duplicate(true))
	await E2EBoot.settle(get_tree())
	assert_object(_piece()).override_failure_message("the guest plays without the piece").is_not_null()
	if _piece() == null:
		return
	assert_int(_meshes()).override_failure_message("fixture: the guest shows a model as well").is_equal(1)
	assert_str(_pieces()).is_equal(host)
	var net: Node = _t.real_net()
	net.sync_object_lock(ID, true)
	assert_bool(_t.main.object_manager.is_object_locked(_piece())).override_failure_message("the host's lock finds no piece").is_true()
	net.sync_object_visibility(ID, false)
	assert_bool(_piece().visible).override_failure_message("the piece the host took away still stands").is_false()
	net.sync_object_visibility(ID, true)
	assert_bool(_piece().visible).is_true()


func test_a_bare_base_is_handled_like_every_piece() -> void:
	await _open_the_file("H", false)
	var om: ObjectManager = _t.main.object_manager
	assert_object(_piece()).is_not_null()
	if _piece() == null:
		return
	om.select_objects([_piece()])
	assert_array(om.get_selected_objects()).is_equal([_piece()])
	var base: MeshInstance3D = _piece().find_children("*", "MeshInstance3D", true, false)[0]
	assert_object(base.material_overlay).override_failure_message("a selected bare base does not glow").is_not_null()
	om.toggle_lock_selected()
	assert_bool(om.is_object_locked(_piece())).is_true()
	om.select_objects([_piece()])
	om.toggle_lock_selected()
	assert_bool(om.is_object_locked(_piece())).is_false()
	om.select_objects([_piece()])
	om.copy_to_clipboard()
	om.paste_from_clipboard(Vector3(0.1, 0.0, 0.1))
	var copy: Node3D = om.get_selected_objects()[0]
	assert_int(int(copy.get_meta("network_id"))).is_not_equal(ID)
	assert_str(str(copy.get_meta("tts_mesh_url"))).is_equal(PIECE["tts_mesh_url"])
	var deletion := UndoManager.DeleteAction.new([], [], [], [_piece()], null)
	deletion.redo()
	assert_bool(_piece().visible).is_false()
	deletion.undo()
	assert_bool(_piece().visible).is_true()
