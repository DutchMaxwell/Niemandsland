extends GdUnitTestSuite
## AoF: Regiments (task 1.2): the table's slot layout is the rules core's
## (`NmlCore.regiment_slot_offsets`, `nml_core::regiment::slot_offsets`).
## RG-01c: a short last rank stands in the files of the full ranks, centred on the
## frontage and half a file toward the unit's own left when that centre falls
## between two files. RG-28: the table keeps the starting slot grid so back-row
## casualties never move the front rank.

const CELL := 0.025

var _core: Object


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


func _uniform(n: int) -> Array:
	var fps: Array = []
	for i in range(n):
		fps.append(Vector2(CELL, CELL))
	return fps


func _has_door() -> bool:
	return _core != null and _core.has_method("regiment_slot_offsets")


func test_the_door_is_present() -> void:
	(
		assert_bool(_has_door())
		. override_failure_message("NmlCore has no regiment_slot_offsets")
		. is_true()
	)


func test_empty_footprints_returns_empty() -> void:
	assert_bool(_has_door()).is_true()
	if not _has_door():
		return
	var got: PackedVector2Array = _core.call("regiment_slot_offsets", PackedVector2Array(), 5)
	assert_int(got.size()).is_equal(0)


func test_seven_models_at_five_stand_in_files_two_and_three() -> void:
	assert_bool(_has_door()).is_true()
	if not _has_door():
		return
	var got: PackedVector2Array = _core.call(
		"regiment_slot_offsets", PackedVector2Array(_uniform(7)), 5
	)
	assert_int(got.size()).is_equal(7)
	assert_float(got[5].x).is_equal_approx(0.0, 0.0001)
	assert_float(got[6].x).is_equal_approx(CELL, 0.0001)


func test_eight_models_at_five_stand_in_files_two_to_four() -> void:
	assert_bool(_has_door()).is_true()
	if not _has_door():
		return
	var got: PackedVector2Array = _core.call(
		"regiment_slot_offsets", PackedVector2Array(_uniform(8)), 5
	)
	assert_int(got.size()).is_equal(8)
	assert_float(got[5].x).is_equal_approx(-CELL, 0.0001)
	assert_float(got[6].x).is_equal_approx(0.0, 0.0001)
	assert_float(got[7].x).is_equal_approx(CELL, 0.0001)


func test_table_layout_equals_the_door_for_every_unit_size() -> void:
	assert_bool(_has_door()).is_true()
	if not _has_door():
		return
	for n in [1, 3, 5, 6, 7, 8, 10, 20]:
		var fps: Array = []
		for i in range(n):
			fps.append(Vector2(0.025, 0.032) if i == 1 else Vector2(CELL, CELL))
		var frontage := RegimentFormation.default_frontage(n)
		var door: PackedVector2Array = _core.call(
			"regiment_slot_offsets", PackedVector2Array(fps), frontage
		)
		var table := RegimentFormation.local_offsets(fps, frontage)
		assert_int(table.size()).is_equal(n)
		assert_int(door.size()).is_equal(n)
		for i in range(n):
			(
				assert_bool(
					(table[i] as Vector3).x == door[i].x and (table[i] as Vector3).z == door[i].y
				)
				. override_failure_message("n = %d slot %d differs from the core door" % [n, i])
				. is_true()
			)


func test_start_models_keeps_the_front_rank_fixed() -> void:
	var full := RegimentFormation.local_offsets(_uniform(10), 5)
	var five := RegimentFormation.local_offsets(_uniform(5), 5, 10)
	assert_int(five.size()).is_equal(5)
	for i in range(5):
		assert_vector(five[i]).is_equal(full[i])
	assert_float(five[0].z).is_equal_approx(CELL / 2.0, 0.0001)
