extends GdUnitTestSuite
## nml-dm0u MuzzlePoint: the shot effect starts at the firing model's weapon (a share of its visible height, forward toward
## the target), never at the rules sight point above its head; the chalk line keeps the sight pairs, and a cue without
## muzzle points (an older peer) draws the sight pairs as before.

const SIGHT_H := 0.04   # the unit's sight height (m), above a 30 mm tall model


func _model(at: Vector3, height_m: float, unit: GameUnit) -> ModelInstance:
	var n := Node3D.new()
	add_child(n)
	auto_free(n)
	n.global_position = at
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.02, height_m, 0.02)
	mesh.mesh = box
	n.add_child(mesh)
	mesh.position = Vector3(0, height_m * 0.5, 0)
	var m := ModelInstance.new()
	m.is_alive = true
	m.wounds_current = 1
	m.unit = unit
	m.node = n
	unit.models.append(m)
	return m


func test_the_effect_starts_at_the_weapon_not_above_the_head() -> void:
	var u := auto_free(GameUnit.new()) as GameUnit
	_model(Vector3(0, 0, 0), 0.03, u)
	var at: Vector3 = MuzzlePoint.origins(u, [[Vector3.ZERO, Vector3(0.2, 0, 0)]], SIGHT_H)[0]
	assert_float(at.y).is_equal_approx(0.03 * MuzzlePoint.WEAPON_HEIGHT_SHARE, 0.0005)
	assert_bool(at.y < SIGHT_H).is_true()
	assert_float(at.x).is_equal_approx(0.01 * MuzzlePoint.FRONT_SHARE, 0.0005)   # forward toward the target, half the body
	assert_float(at.z).is_equal_approx(0.0, 0.0001)


func test_each_pair_takes_its_own_model_and_a_tall_model_stays_under_the_sight_point() -> void:
	var u := auto_free(GameUnit.new()) as GameUnit
	_model(Vector3(0, 0, 0), 0.03, u)
	_model(Vector3(0, 0, 0.05), 0.09, u)   # taller than the sight height: capped at it
	var got: Array = MuzzlePoint.origins(u, [[Vector3(0, 0, 0.05), Vector3(0.2, 0, 0.05)], [Vector3.ZERO, Vector3(0.2, 0, 0)]], SIGHT_H)
	assert_float((got[0] as Vector3).y).is_equal_approx(SIGHT_H * MuzzlePoint.WEAPON_HEIGHT_SHARE, 0.0005)
	assert_float((got[0] as Vector3).z).is_equal_approx(0.05, 0.0001)
	assert_float((got[1] as Vector3).y).is_equal_approx(0.03 * MuzzlePoint.WEAPON_HEIGHT_SHARE, 0.0005)


func test_the_show_draws_from_the_muzzle_and_an_old_cue_keeps_its_sight_pairs() -> void:
	var pairs := [[Vector3(0, 0.04, 0), Vector3(0.2, 0.04, 0)]]
	var shown: Array = MuzzlePoint.show_pairs(pairs, [Vector3(0.006, 0.019, 0)])
	assert_vector(shown[0][0]).is_equal(Vector3(0.006, 0.019, 0))
	assert_vector(shown[0][1]).is_equal(Vector3(0.2, 0.04, 0))   # the impact stays where the sight line arrives
	assert_array(MuzzlePoint.show_pairs(pairs, null)).is_equal(pairs)
	assert_array(MuzzlePoint.show_pairs(pairs, [Vector3(NAN, 0, 0)])).is_equal(pairs)
	assert_array(MuzzlePoint.show_pairs(pairs, [])).is_equal(pairs)
