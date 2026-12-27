extends GdUnitTestSuite
## M5: the Godot binding carries each model's base turn (radians, Godot's
## `rotation.y`) through `capture_plain` -> `plain_of`, and a plain state
## without the key keeps the key absent.

const PROFILE := {
	"unit_id": "a", "name": "A", "quality": 4, "defense": 4, "tough": 1,
	"wounds_max": [1, 1], "model_count": 2, "caster_value": 0, "base_radius": 0.016,
	"base_shape": "oval", "base_w_mm": 70.0, "base_d_mm": 105.0,
	"game_system": "gf", "faction_folder": "x", "special_rules": [],
	"item_grants": [], "attached_hero_rules": [],
	"move_bands": {"advance": 6.0, "rush": 12.0}, "weapons": []}


func _unit(turned: bool) -> Dictionary:
	var u := {"player": 1, "alive": 2, "wounds": [1, 1], "radii": [0.016, 0.016],
		"positions": [[0.0, 0.0, 0.0], [0.05, 0.0, 0.0]], "profile": PROFILE}
	if turned:
		u["base_turns"] = [0.25, -0.75]
	return u


func _round_trip(turned: bool) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var plain := {"round": 1, "rounds_total": 4, "scoring": "end", "units": {"a": _unit(turned)}}
	var h: int = int(core.capture_plain(plain))
	assert_int(h).override_failure_message("capture_plain: " + str(core.last_error())).is_not_equal(0)
	var out: Dictionary = core.plain_of(h)
	core.release(h)
	return (out.get("units", {}) as Dictionary).get("a", {}) as Dictionary


func test_base_turns_round_trip_through_the_godot_binding() -> void:
	var unit := _round_trip(true)
	assert_array(unit.get("base_turns", []) as Array).is_equal([0.25, -0.75])


func test_absent_base_turns_stay_absent() -> void:
	var unit := _round_trip(false)
	assert_bool(unit.has("base_turns")).override_failure_message("absent key base_turns must stay absent").is_false()
