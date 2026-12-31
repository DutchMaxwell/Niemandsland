extends GdUnitTestSuite
## Sort Table counts for the whole room, and the host gives its place: a guest's word is a wish that
## only the host hears, and the host's own word sorts every other table. On the real table:
## test/e2e/e2e_sort_table_order_test.gd.

const NetworkManagerScript = preload("res://scripts/network_manager.gd")
const ObjectManagerScript = preload("res://scripts/object_manager.gd")


## A guest counts the host's word, and only when the host has sorted; the host counts in its answer.
func test_only_the_host_hears_a_guests_wish() -> void:
	# host here, from, whether that table has sorted, heard, counted
	for row: Array in [
		[true, 3, true, 1, 0],
		[false, 3, true, 0, 0],
		[false, 1, true, 1, 1],
		[false, 1, false, 1, 0]
	]:
		var nm: Node = auto_free(NetworkManagerScript.new())
		nm.is_host = row[0]
		var hits := [0]
		var hear := func(_by: int, _sorted: bool, _nr: int) -> void: hits[0] += 1
		nm.remote_sort_table_received.connect(hear)
		var word := {"m": "sync_sort_table", "a": [0, row[2], 0]}
		var frame := MPCommand.encode("rpc", 1, word, nm.table_number.wire())
		nm._on_raw_command(row[1], frame)
		assert_array([hits[0], nm.table_number.sorts]).override_failure_message(str(row)).is_equal(
			row.slice(3)
		)


## What a player wrote before they saw the sort is dropped, a word that nobody has listed too. Only
## the listed ones pass, and each of them is a word that is really sent.
func test_only_a_listed_word_from_before_the_sort_counts() -> void:
	var nm: Node = auto_free(NetworkManagerScript.new())
	nm.is_host = true
	nm.table_number.take_over(["a room", 1])
	nm.table_number.sorts = 1
	for word: String in ["a_word_of_tomorrow", "sync_unit_marker", "coordinate_activation"]:
		var late: Dictionary = {"t": word, "p": {}, "n": ["a room", 1]}
		assert_bool(nm._hold(2, word, late)).override_failure_message(word + " passes").is_true()
		var told: Dictionary = {"t": word, "p": {}, "n": ["a room", 1, 1]}
		assert_bool(nm._hold(2, word, told)).override_failure_message(word + " is lost").is_false()
	# The rules level names no table, so a wish that crosses the sort still counts.
	var sender: Node = auto_free(NetworkManagerScript.new())
	sender.table_number.take_over(["a room", 1])
	for word: String in ["rules_wish", "rules_state"]:
		var crossing: Dictionary = {"t": word, "p": {}, "n": sender.number_for(word, {})}
		assert_bool(nm._hold(2, word, crossing)).override_failure_message(word).is_false()
	var code := ""
	for file: String in ["network_manager", "main", "board_vote", "deployment_roll_off"]:
		code += FileAccess.get_file_as_string("res://scripts/%s.gd" % file)
	for word: String in TableNumber.PASSES_A_SORT:
		var late: Dictionary = {"t": word, "p": {}, "n": ["a room", 1]}
		assert_bool(nm._hold(2, word, late)).override_failure_message(word + " is lost").is_false()
		var known: bool = nm.has_method(word) or code.contains('"%s"' % word)
		assert_bool(known).override_failure_message(word + " is never sent").is_true()


## A guest that is still building the host's table is sorted after that, and counts the sort then.
func test_the_sort_waits_for_the_table_that_is_being_built() -> void:
	var nm: Node = auto_free(NetworkManagerScript.new())
	var building := [true]
	nm.table_rebuilding = func() -> bool: return building[0]
	nm.table_number.take_over(["a room", 1])
	var hits := [0]
	var hear := func(_by: int, _sorted: bool, _nr: int) -> void: hits[0] += 1
	nm.remote_sort_table_received.connect(hear)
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
