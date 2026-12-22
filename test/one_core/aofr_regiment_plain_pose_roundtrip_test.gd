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
