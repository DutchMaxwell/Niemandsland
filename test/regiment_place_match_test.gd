extends GdUnitTestSuite
## The whole-game place compare matches equal blocks by nearest free place, not by sorted order.

const PlaceMatch := preload("res://test/support/regiment_place_match.gd")
const TOL := 0.001


func _grid() -> Array:
	var out: Array = []
	for rank in 4:
		for file in 5:
			out.append(Vector2((file - 2) * 0.025, (1.5 - rank) * 0.025))
	return out


func _tilted(points: Array, yaw: float) -> Array:
	var out: Array = []
	var s := sin(yaw)
	var c := cos(yaw)
	for p in points:
		var v: Vector2 = p
		out.append(Vector2(v.x * c + v.y * s, v.y * c - v.x * s))
	return out


func _old_sorted_compare(table: Array, core: Array, tol_m: float) -> bool:
	var tp := table.duplicate()
	var cp := core.duplicate()
	var less := func(a: Vector2, b: Vector2) -> bool:
		if not is_equal_approx(a.x, b.x):
			return a.x < b.x
		return a.y < b.y
	tp.sort_custom(less)
	cp.sort_custom(less)
	for i in tp.size():
		if (tp[i] as Vector2).distance_to(cp[i]) > tol_m:
			return false
	return true


func test_tilted_grid_of_twenty_with_sub_millimetre_difference_is_equal() -> void:
	var table := _grid()
	var core := _tilted(table, -0.0068)
	var result := PlaceMatch.compare(table, core, TOL)
	assert_bool(result["ok"]).is_true()
	assert_float(float(result["worst"]["distance"])).is_less(TOL)
	assert_float(float(result["worst"]["distance"])).is_greater(0.0004)
	assert_bool(_old_sorted_compare(table, core, TOL)).is_false()


func test_one_model_1_2_mm_off_is_a_fault_and_is_named() -> void:
	var table := _grid()
	var core := _grid()
	var shifted: Vector2 = table[7] + Vector2(0.0012, 0.0)
	table[7] = shifted
	var result := PlaceMatch.compare(table, core, TOL)
	assert_bool(result["ok"]).is_false()
	var worst: Dictionary = result["worst"]
	assert_float(float(worst["distance"])).is_equal_approx(0.0012, 1e-6)
	assert_vector(worst["table"]).is_equal_approx(shifted, Vector2.ONE * 1e-6)
	assert_vector(worst["core"]).is_equal_approx(core[7], Vector2.ONE * 1e-6)


func test_two_models_at_the_same_table_place_against_two_core_places_is_a_fault() -> void:
	var core := [Vector2(0.0, 0.0), Vector2(0.025, 0.0)]
	var table := [Vector2(0.0, 0.0), Vector2(0.0, 0.0)]
	var result := PlaceMatch.compare(table, core, TOL)
	assert_bool(result["ok"]).is_false()
	var worst: Dictionary = result["worst"]
	assert_float(float(worst["distance"])).is_greater(TOL)
	assert_vector(worst["table"]).is_equal_approx(Vector2.ZERO, Vector2.ONE * 1e-6)
	assert_vector(worst["core"]).is_equal_approx(Vector2(0.025, 0.0), Vector2.ONE * 1e-6)


func test_nearest_free_matching_takes_smallest_pairs_first() -> void:
	var core := [Vector2(0.0, 0.0), Vector2(0.0013, 0.0)]
	var table := [Vector2(0.0005, 0.0), Vector2(0.0001, 0.0)]
	var result := PlaceMatch.compare(table, core, TOL)
	assert_bool(result["ok"]).is_true()
	assert_float(float(result["worst"]["distance"])).is_equal_approx(0.0008, 1e-6)
