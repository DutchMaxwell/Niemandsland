extends GdUnitTestSuite
## Native plain capture and return for the Caster Group caster keys: a live
## bearer slot, an explicit clear (-1) and the first-cast lock, with absent
## keys staying absent.

const PROFILE := {
	"unit_id": "a", "name": "A", "quality": 4, "defense": 4, "tough": 1,
	"wounds_max": [1, 1, 1], "model_count": 3, "caster_value": 0, "base_radius": 0.016,
	"base_shape": "round", "base_w_mm": 25.0, "base_d_mm": 25.0,
	"game_system": "gf", "faction_folder": "battle_brothers", "special_rules": ["Caster Group"],
	"item_grants": [], "attached_hero_rules": [],
	"move_bands": {"advance": 6.0, "rush": 12.0}, "weapons": []}


func _unit(keys: Dictionary) -> Dictionary:
	var u := {
		"player": 1, "alive": 3, "wounds": [1, 1, 1], "radii": [0.016, 0.016, 0.016],
		"positions": [[0.0, 0.0, 0.0], [0.05, 0.0, 0.0], [0.1, 0.0, 0.0]], "profile": PROFILE,
	}
	u.merge(keys, true)
	return u


func _round_trip(keys: Dictionary) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var plain := {"round": 1, "rounds_total": 4, "scoring": "end", "units": {"a": _unit(keys)}}
	var h: int = int(core.capture_plain(plain))
	assert_int(h).override_failure_message("capture_plain: " + str(core.last_error())).is_not_equal(0)
	var out: Dictionary = core.plain_of(h)
	core.release(h)
	return (out.get("units", {}) as Dictionary).get("a", {}) as Dictionary


func test_the_caster_bearer_and_lock_round_trip() -> void:
	var unit := _round_trip({"caster_bearer": 2, "caster_committed": true})
	assert_int(int(unit.get("caster_bearer", -9))).is_equal(2)
	assert_bool(bool(unit.get("caster_committed", false))).is_true()


func test_an_explicit_clear_round_trips_as_minus_one() -> void:
	var unit := _round_trip({"caster_bearer": -1, "caster_committed": false})
	assert_int(int(unit.get("caster_bearer", -9))).is_equal(-1)
	assert_bool(unit.has("caster_committed")).is_false()


func test_absent_caster_keys_stay_absent() -> void:
	var unit := _round_trip({})
	assert_bool(unit.has("caster_bearer")).is_false()
	assert_bool(unit.has("caster_committed")).is_false()
	assert_bool(unit.has("model_numbers")).is_false()


func test_model_numbers_round_trip() -> void:
	var unit := _round_trip({"model_numbers": [1, 3, 5]})
	assert_array(unit.get("model_numbers", []) as Array).is_equal([1, 3, 5])


func test_a_crooked_number_list_comes_back_absent() -> void:
	var unit := _round_trip({"model_numbers": [1, 3]})
	assert_bool(unit.has("model_numbers")).is_false()


func test_a_dictionary_special_rule_counts_as_caster_group() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var view := {"game_system": "gf", "special_rules": [{"name": "Caster Group"}], "alive": 3}
	assert_bool(core.caster_group_eligible(view, 246)).override_failure_message("caster_group_eligible: " + str(core.last_error())).is_true()
