extends GdUnitTestSuite
## Binding contract for a captured start. The block centre starts at the origin.

const INCH := 0.0254
const DEPTH := 0.016
var core: Object
var h: int


func _pose(z: float, yaw: float = 0.0, x: float = 0.0) -> Dictionary:
	return {
		"anchor": Vector3(x * INCH + sin(yaw) * DEPTH, 0, z * INCH + cos(yaw) * DEPTH),
		"facing": yaw
	}


func _unit(id: String, side: int, z: float, yaw: float) -> Dictionary:
	var profile := {
		"unit_id": id,
		"name": id,
		"quality": 4,
		"defense": 4,
		"tough": 1,
		"wounds_max": [1],
		"model_count": 1,
		"caster_value": 0,
		"base_radius": DEPTH,
		"game_system": "aofr",
		"faction_folder": "x",
		"special_rules": [],
		"item_grants": [],
		"attached_hero_rules": [],
		"move_bands": {"advance": 6.0, "rush": 12.0},
		"weapons": []
	}
	var a: Vector3 = _pose(z, yaw).anchor
	return {
		"player": side,
		"alive": 1,
		"wounds": [1],
		"radii": [DEPTH],
		"positions": [[0.0, 0.0, z * INCH]],
		"profile": profile,
		"facing": yaw,
		"anchor": [a.x, a.y, a.z],
		"frontage": 1,
		"start_models": 1
	}


func before_test() -> void:
	core = ClassDB.instantiate("NmlCore")
	var units := {"a": _unit("a", 1, 0, 0), "b": _unit("b", 2, 10, PI)}
	(
		assert_bool(
			core.set_game_header(
				{
					"profiles": {"a": units.a.profile, "b": units.b.profile},
					"terrain": {"cell_params": {"table_size_feet": [6, 4]}},
					"knobs": {"rules_epoch": 221}
				}
			)
		)
		. is_true()
	)
	h = core.capture_plain({"round": 1, "rounds_total": 4, "scoring": "end", "units": units})
	assert_int(h).override_failure_message(str(core.last_error())).is_greater(0)


func after_test() -> void:
	if h > 0:
		core.release(h)


func _spec(trace: Array) -> Dictionary:
	return {"unit": "a", "mode": "advance", "trace": trace, "half_m": Vector2(1, 1)}


func _path(trace: Array) -> Dictionary:
	return core.block_path(h, _spec(trace))


func test_the_unit_and_mode_set_the_allowance_even_for_an_older_table() -> void:
	var spec := _spec([])
	spec.mode = "rush"
	spec.band_in = 0.1
	assert_float(core.block_path(h, spec).left_in).is_equal_approx(12.0, 0.0001)
	spec.mode = "advance"
	spec.band_in = 99.0
	spec.trace = [_pose(6.015)]
	assert_bool(core.block_path(h, spec).ok).is_false()
	var slack := _path([_pose(6.005)])
	assert_bool(slack.ok).is_true()
	assert_float(slack.left_in).is_equal(0.0)


func test_preview_and_drop_share_the_inches_rolled_at_start() -> void:
	var end := _pose(7.0)
	for rolled in [0.0, 2.0]:
		var spec := _spec([end])
		spec.bounding_in = rolled
		var drop := {"mode": 1, "pose": end, "bounding_in": rolled}
		var actual: Dictionary = core.check_move(h, "a", drop, true)
		var preview: Dictionary = core.block_path(h, spec)
		assert_bool(actual.ok).override_failure_message(str(actual)).is_equal(rolled > 0.0)
		assert_bool(preview.ok).override_failure_message(str(preview)).is_equal(actual.ok)
		if actual.ok:
			assert_float(preview.left_in).is_equal_approx(1.0, 0.0001)


func test_same_end_does_not_erase_a_previous_pivot() -> void:
	var turn := _pose(2, PI / 3)
	var straight := _pose(2)
	assert_bool(_path([straight]).ok).is_true()
	assert_bool(_path([turn]).ok).is_true()
	var back := _path([turn, straight])
	(
		assert_bool(back.ok)
		. override_failure_message("Returning to the original yaw needs a second pivot")
		. is_false()
	)
	assert_str(back.reason).is_not_empty()
	assert_array(back.accepted).has_size(1)
	assert_that(back.pose).is_equal(back.accepted[0])
	assert_float(back.spent_in).is_equal_approx(2.0, 0.0001)
	assert_float(back.left_in).is_equal_approx(4.0, 0.0001)
	assert_float(back.spent_rad).is_equal_approx(PI / 3, 0.0001)
	assert_float(back.left_rad).is_equal_approx(0.0, 0.0001)


func test_reuse_the_accepted_path_from_start_without_double_charging() -> void:
	var start: Dictionary = core.plain_of(h)
	var first := _path([_pose(2), _pose(2, PI / 2)])
	assert_bool(first.ok).override_failure_message(str(first)).is_true()
	var next := _path(first.accepted + [_pose(2, PI / 2, 4)])
	assert_bool(next.ok).override_failure_message(str(next)).is_true()
	assert_float(next.left_in).is_equal_approx(0.0, 0.0001)
	assert_float(next.left_rad).is_equal_approx(0.0, 0.0001)
	assert_array(next.accepted).has_size(3)
	var far := _path(next.accepted + [_pose(2, PI / 2, 5)])
	assert_bool(far.ok).is_false()
	assert_that(far.pose).is_equal(next.pose)
	assert_that(core.plain_of(h)).is_equal(start)


func test_illegal_first_leg_returns_start_even_when_the_end_is_legal() -> void:
	var bad := _path([_pose(1, 0, 1), _pose(2)])
	assert_bool(bad.ok).is_false()
	assert_array(bad.accepted).is_empty()
	assert_that(bad.pose).is_equal(_pose(0).merged({"ranks": 1}))   # the start, read with the one rank it has there
	assert_float(bad.left_in).is_equal(6.0)
	var edge := _spec([_pose(2)])
	edge.half_m = Vector2(1, 0.06)
	assert_bool(core.block_path(h, edge).ok).is_false()


func test_charge_stops_at_contact_without_changing_either_unit() -> void:
	var start: Dictionary = core.plain_of(h)
	var charge := _spec([_pose(2)])
	charge.merge({"mode": "charge", "target": "b"}, true)
	var hit: Dictionary = core.block_path(h, charge)
	assert_bool(hit.ok).override_failure_message(str(hit)).is_true()
	assert_float(hit.pose.anchor.z).is_equal_approx(10 * INCH - DEPTH, 0.0001)
	assert_float(hit.spent_in).is_equal_approx(10 - 2 * DEPTH / INCH, 0.001)
	assert_that(hit.target_pose).is_null()
	charge.trace = [_pose(0, PI / 2)]
	assert_bool(core.block_path(h, charge).ok).is_false()
	assert_that(core.plain_of(h)).is_equal(start)


func test_bad_inputs_and_released_handle_are_refused() -> void:
	for bad in [
		{"unit": "unknown"},
		{"unit": 12},
		{"trace": [{}]},
		{"mode": "march"},
		{"mode": "charge", "target": "unknown"},
		{"half_m": Vector2.ZERO}
	]:
		var spec := _spec([])
		spec.merge(bad, true)
		var refusal: Dictionary = core.block_path(h, spec)
		assert_bool(refusal.ok).override_failure_message(str(bad)).is_false()
		assert_str(refusal.reason).is_not_empty()
	core.release(h)
	assert_bool(core.block_path(h, _spec([])).ok).is_false()
	h = 0


func test_a_turn_checks_the_corner_between_headings_in_both_directions() -> void:
	for angle in [-PI / 2, PI / 2, PI]:
		var spec := _spec([_pose(0, angle)])
		spec.mode = "hold"
		spec.half_m = Vector2(0.02, 1)
		var stop: Dictionary = core.block_path(h, spec)
		assert_bool(stop.ok).is_false()
		assert_float(stop.left_rad).is_equal_approx(PI, 0.0001)
		spec.half_m.x = 0.023
		assert_bool(core.block_path(h, spec).ok).is_true()


func _enemy(gap: float, x: float = 0.0, id: String = "b") -> Dictionary:
	var unit := _unit(id, 2, gap + 2 * DEPTH / INCH, PI)
	unit.positions[0][0] = x
	unit.anchor[0] = x
	return unit


func _charge(units: Dictionary, forest: Array, target: String = "b", rolled := 0.0) -> Dictionary:
	core.release(h)
	var profiles := {}
	for id in units:
		profiles[id] = units[id].profile
	var terrain := {"cell_params": {"table_size_feet": [6, 4]}, "sandbox": forest}
	var knobs := {"rules_epoch": 222, "hero_attach": true}
	var header := {"profiles": profiles, "terrain": terrain, "knobs": knobs}
	assert_bool(core.set_game_header(header)).is_true()
	h = core.capture_plain({"round": 1, "rounds_total": 4, "scoring": "end", "units": units})
	assert_int(h).override_failure_message(str(core.last_error())).is_greater(0)
	var spec := _spec([])
	spec.merge({"mode": "charge", "target": target, "bounding_in": rolled}, true)
	return core.block_path(h, spec)


func _compare(
	hit: Dictionary, target: String, pose: Dictionary, legal: bool, rolled := 0.0
) -> void:
	var drop := {"mode": 3, "target": target, "pose": pose, "bounding_in": rolled}
	var actual: Dictionary = core.check_move(h, "a", drop, true)
	var why := "preview %s, drop %s" % [hit, actual]
	assert_bool(actual.ok).override_failure_message(why).is_equal(legal)
	assert_bool(hit.ok).override_failure_message(why).is_equal(actual.ok)


func test_naming_a_joined_hero_uses_the_living_host_in_reach() -> void:
	var units := {"a": _unit("a", 1, 0, 0), "b": _enemy(11.99), "hero": _enemy(11.99, 0.09, "hero")}
	units.hero.profile.special_rules = ["Hero"]
	units.hero.attached_to = "b"
	units.b.attached = ["hero"]
	var hit := _charge(units, [], "hero")
	_compare(hit, "hero", _pose(11.99), true)
	if hit.ok:
		assert_float(hit.pose.anchor.z).is_equal_approx(11.99 * INCH + DEPTH, 0.0001)


func test_difficult_approach_uses_the_same_six_inch_limit() -> void:
	var forest := [{"c": [0, 0.08], "he": [0.2, 0.02], "type": 2}]
	for gap in [6.0, 6.005]:
		var hit := _charge({"a": _unit("a", 1, 0, 0), "b": _enemy(gap)}, forest)
		# A slight turn can make contact even if a straight walk would exceed six inches.
		_compare(hit, "b", hit.pose, true)
		assert_float(hit.spent_in).override_failure_message(str(hit)).is_less_equal(6.001)


func test_named_charge_counts_the_roll_once_and_refuses_cumbersome_in_preview() -> void:
	var a := _unit("a", 1, 0, 0)
	for gap in [13.0, 15.0]:
		var hit := _charge({"a": a, "b": _enemy(gap)}, [], "b", 2.0)
		_compare(hit, "b", _pose(gap), gap == 13.0, 2.0)
	# the named drop refuses what the preview refuses: neither rule lets the unit Charge at all
	for rule: String in ["Cumbersome", "Immobile"]:
		a.profile.special_rules = [rule]
		var hit := _charge({"a": a, "b": _enemy(4)}, [])
		assert_bool(hit.ok).override_failure_message(rule).is_false()
		_compare(hit, "b", _pose(4), false)


func test_strider_crosses_difficult_only_on_the_closing_slide() -> void:
	var a := _unit("a", 1, 0, 0)
	a.merge(
		{"alive": 2, "wounds": [1, 1], "radii": [DEPTH, DEPTH], "frontage": 2, "start_models": 2},
		true
	)
	a.positions = [[-DEPTH, 0, 0], [DEPTH, 0, 0]]
	a.profile.merge({"model_count": 2, "wounds_max": [1, 1]}, true)
	var forest := [{"c": [0.055, 8 * INCH], "he": [0.015, 0.012], "type": 2}]
	for strides in [false, true]:
		a.profile.special_rules = ["Strider"] if strides else []
		var hit := _charge({"a": a, "b": _enemy(8, 0.035)}, forest)
		assert_bool(hit.ok).override_failure_message(str(hit)).is_true()
		if hit.ok:
			_compare(hit, "b", hit.pose, true)
			# Strider slides across the patch. Otherwise the enemy must close the gap.
			assert_float(hit.accepted.back().anchor.x).is_equal_approx(0.0, 0.0001)
			assert_bool(hit.target_pose == null).override_failure_message(str(hit)).is_equal(
				strides
			)
			assert_bool(hit.pose.anchor.x > 0.015).override_failure_message(str(hit)).is_equal(
				strides
			)


func test_charge_preview_and_drop_share_the_player_tolerance() -> void:
	for rolled in [0.0, 1.0]:
		for extra in [0.04, 0.005]:
			var gap: float = 12.0 + rolled + extra
			var units := {"a": _unit("a", 1, 0, 0), "b": _enemy(gap)}
			var hit := _charge(units, [], "b", rolled)
			_compare(hit, "b", hit.pose if hit.ok else _pose(gap), extra < 0.01, rolled)
