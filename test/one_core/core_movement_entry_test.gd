extends GdUnitTestSuite
## Exercise the registry pass on raw properties, before any profile stamp.
const Movement := preload("res://scripts/movement_range_controller.gd")
const FACTION := "band_entry_fixture"


class Probe:
	extends RefCounted
	var calls := 0

	func movement_entry(_a, _r, _c, _has_c, _only, _terrain, _adv_done, _rush_done) -> Dictionary:
		calls += 1
		return {"advance": 3, "rush": 5, "charge": 7, "charge_extra": 2, "widened": false}


func before_test() -> void:
	var factions: Dictionary = RulesRegistry.map_for("aof")["factions"]
	factions[FACTION] = {
		"Stride": _entry({"advance_mod": 1, "rush_mod": 4}),
		"Stride Aura": _entry({"rush_mod": 9}),
		"Leap": _entry({"charge_only": true, "rush_mod": 3}),
		"Brake": _entry({"advance_mod": -2, "rush_mod": -1, "charge_mod": 0}),
		"Brake Aura": _entry({"rush_mod": 8}),
		"Trail": _entry({"terrain_within_in": 1, "rush_mod": 6}),
		"Trail Aura": _entry({"rush_mod": 7}),
	}


func after_test() -> void:
	RulesRegistry.map_for("aof")["factions"].erase(FACTION)


func _entry(params: Dictionary) -> Dictionary:
	return {"primitive": "Quick", "params": params}


func _bands(rules: Array, names: Array) -> Dictionary:
	return Movement.move_bands_for_props({"game_system": "aof", "faction_folder": FACTION, "special_rules": rules}, names)


func test_caller_consumes_one_answer_even_when_it_does_not_widen() -> void:
	var script: Script = Movement
	var old = script.get("_band_core")
	var probe := Probe.new()
	script.set("_band_core", probe)
	var names: Array = []
	var bands := _bands(["Stride", "Stride Aura"], names)
	script.set("_band_core", old)
	assert_int(probe.calls).is_equal(1)
	assert_dict(bands).is_equal({"advance": 9, "rush": 17, "charge": 19})
	assert_array(names).is_empty()


func test_missing_charge_follows_rush_and_explicit_zero_survives() -> void:
	var names: Array = []
	var bands := _bands(["Brake", "Brake Aura", "Trail", "Trail Aura", "Leap", "Stride", "Stride Aura"], names)
	assert_dict(bands).is_equal({"advance": 5, "rush": 15, "charge": 19})
	assert_array(names).contains_exactly(["Leap", "Stride"])
