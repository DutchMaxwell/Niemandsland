extends GdUnitTestSuite
## AoF: Regiments (task 1.3): the Godot binding carries a regiment's facing,
## front-edge anchor, frontage and starting models through `capture_plain` ->
## `plain_of`, and a plain state without them keeps the keys absent.

const PROFILE := {
	"unit_id": "a", "name": "A", "quality": 4, "defense": 4, "tough": 1,
	"wounds_max": [1], "model_count": 1, "caster_value": 0, "base_radius": 0.016,
	"game_system": "aofr", "faction_folder": "x", "special_rules": [],
	"item_grants": [], "attached_hero_rules": [],
	"move_bands": {"advance": 6.0, "rush": 12.0}, "weapons": []}


func _unit(posed: bool) -> Dictionary:
	var u := {"player": 1, "alive": 1, "wounds": [1], "radii": [0.016],
		"positions": [[0.0, 0.0, 0.0]], "profile": PROFILE}
	if posed:
		u["facing"] = 0.5
		u["anchor"] = [1.0, 0.0, 2.0]
		u["frontage"] = 5
		u["start_models"] = 10
	return u


func _round_trip(posed: bool) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var plain := {"round": 1, "rounds_total": 4, "scoring": "end", "units": {"a": _unit(posed)}}
	var h: int = int(core.capture_plain(plain))
	assert_int(h).override_failure_message("capture_plain: " + str(core.last_error())).is_not_equal(0)
	var out: Dictionary = core.plain_of(h)
	core.release(h)
	return (out.get("units", {}) as Dictionary).get("a", {}) as Dictionary


func test_a_regiment_pose_round_trips_through_the_godot_binding() -> void:
	var unit := _round_trip(true)
	assert_float(float(unit.get("facing", -9.0))).is_equal(0.5)
	assert_float(float(unit.get("frontage", -9.0))).is_equal(5.0)
	assert_int(int(unit.get("start_models", -9))).is_equal(10)
	assert_array(unit.get("anchor", []) as Array).is_equal([1.0, 0.0, 2.0])


func test_absent_regiment_keys_stay_absent() -> void:
	var unit := _round_trip(false)
	for k in ["facing", "anchor", "frontage", "start_models"]:
		assert_bool(unit.has(k)).override_failure_message("absent key %s must stay absent" % k).is_false()


func test_placed_block_keeps_the_front_of_both_ranks_on_advance() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var unit := _unit(false)
	unit.profile = PROFILE.duplicate(true)
	unit.profile.model_count = 10
	unit.profile.wounds_max = []
	unit.merge({"alive": 10, "wounds": [], "radii": [], "positions": [], "facing": 0.0,
		"anchor": [0.0, 0.0, 0.032], "frontage": 5, "start_models": 10}, true)
	for i in 10:
		unit.profile.wounds_max.append(1)
		unit.wounds.append(1)
		unit.radii.append(0.016)
		unit.positions.append([(i % 5 - 2) * 0.032, 0.0, 0.016 if i < 5 else -0.016])
	var terrain := {"cells": [], "sandbox": [], "walls": [],
		"cell_params": {"table_size_feet": [4.0, 4.0], "grid_rotation_degrees": 0.0,
			"grid_size_inches": 3.0, "inches_to_meters": 0.0254}}
	assert_bool(core.set_game_header({"profiles": {"a": unit.profile}, "terrain": terrain,
		"knobs": {"rules_epoch": 221}})).is_true()
	var h: int = core.capture_plain({"round": 1, "rounds_total": 4, "scoring": "end", "units": {"a": unit}})
	assert_int(h).override_failure_message(str(core.last_error())).is_greater(0)
	var start: Dictionary = core.plain_of(h).units.a
	# Same two ranks and centre as the Python step_activation fixture.
	var dest := Vector3(0.08, 0.0, 0.08)
	var move: Dictionary = core.unit_move(h, "a", 1, dest, "", 6.0, false, 0, 221, false)
	core.release(h)
	assert_array(start.anchor).is_equal(unit.anchor)
	assert_float(float(start.facing)).is_equal(0.0)
	assert_bool(move.ok).override_failure_message(str(move)).is_true()
	if not move.ok:
		return
	assert_float(move.pose.facing).is_equal_approx(PI / 4, 0.000001)
	var anchor: Vector3 = move.pose.anchor
	assert_float(anchor.distance_to(dest + dest.normalized() * 0.032)).is_less(0.000001)
	assert_array(move.units.a).has_size(10)
	for i in 10:
		var p: Array = start.positions[i]
		var expected := dest + Vector3(p[0], p[1], p[2]).rotated(Vector3.UP, PI / 4)
		assert_float(move.units.a[i].distance_to(expected)).is_less(0.000001)
