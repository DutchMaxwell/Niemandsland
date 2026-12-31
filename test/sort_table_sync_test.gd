extends GdUnitTestSuite
## Sort Table now mirrors to remote peers (0.3.4.5). Previously object_manager.sort_table() reset
## every unit to its import state LOCALLY and broadcast nothing, so the other client never saw it.
## The fix broadcasts the command; the sync_sort_table RPC must emit remote_sort_table_received,
## which main.gd handles by re-running sort_table(broadcast=false) on the receiving peer.

const NetworkManagerScript = preload("res://scripts/network_manager.gd")
const ObjectManagerScript = preload("res://scripts/object_manager.gd")


func test_sync_sort_table_emits_remote_signal() -> void:
	var nm: Node = auto_free(NetworkManagerScript.new())
	var hits := [0]
	nm.remote_sort_table_received.connect(func() -> void: hits[0] += 1)
	nm.sync_sort_table()
	assert_int(hits[0]).is_equal(1)


## A guest that is still building the host's table is sorted after that, and counts the sort then.
func test_the_sort_waits_for_the_table_that_is_being_built() -> void:
	var nm: Node = auto_free(NetworkManagerScript.new())
	var building := [true]
	nm.table_rebuilding = func() -> bool: return building[0]
	nm.table_number.take_over(["a room", 1])
	var hits := [0]
	nm.remote_sort_table_received.connect(func() -> void: hits[0] += 1)
	var word := {"m": "sync_sort_table", "a": []}
	nm._on_raw_command(1, MPCommand.encode("rpc", 1, word, ["a room", 1]))
	assert_array([hits[0], nm.table_number.sorts]).is_equal([0, 0])
	building[0] = false
	nm._hand_out_held()
	assert_array([hits[0], nm.table_number.sorts]).is_equal([1, 1])


func test_glide_tween_dies_with_the_figure_it_moves() -> void:
	var om: Node3D = auto_free(ObjectManagerScript.new())
	add_child(om)
	var unit := GameUnit.new()
	var model := ModelInstance.new()
	var node := Node3D.new()
	add_child(node)
	model.node = node
	model.import_position = Vector3(0.1, 0.0, 0.1)
	unit.models.append(model)
	var before: int = get_tree().get_processed_tweens().size()
	om._animate_unit_to_import(unit)
	assert_int(get_tree().get_processed_tweens().size()).is_equal(before + 1)
	node.free()
	await get_tree().process_frame
	assert_int(get_tree().get_processed_tweens().size()).is_equal(before)
