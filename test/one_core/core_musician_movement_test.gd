extends GdUnitTestSuite
## Live book entries, including the missing-map fallback and the skirmish pick scope.
const FACTION := "musician_fixture"


func _unit(system: String, rules: Array) -> GameUnit:
	var unit := GameUnit.new()
	unit.unit_properties = {"game_system": system, "special_rules": rules, "faction_folder": FACTION}
	return unit


func _bonus(unit: GameUnit) -> float:
	return SoloController.musician_move_bonus_in(unit)


func test_live_roster_string_arrays_reach_the_bearer_query() -> void:
	var rules: Array[String] = ["Hero", "Musician"]
	assert_float(_bonus(_unit("aof", rules))).is_equal(1.0)
	rules.erase("Musician")
	assert_float(_bonus(_unit("aof", rules))).is_equal(0.0)


func test_the_same_name_needs_a_live_primitive_in_that_system() -> void:
	var factions: Dictionary = RulesRegistry.map_for("gf").factions
	factions[FACTION] = {"Musician": {"primitive": null, "params": {"move_bonus_in": 9}}}
	var denied := _bonus(_unit("gf", ["Musician"]))
	factions.erase(FACTION)
	assert_float(denied).is_equal(0.0)
	assert_float(_bonus(_unit("aof", ["Musician"]))).is_equal(1.0)
	assert_float(_bonus(null)).is_equal(0.0)


func test_explicit_zero_fraction_and_missing_amount_are_distinct() -> void:
	var factions: Dictionary = RulesRegistry.map_for("aof").factions
	var unit := _unit("aof", [{"name": "Musician"}])
	var bonuses := []
	for params in [{"move_bonus_in": 0}, {"move_bonus_in": 1.25}, {}]:
		factions[FACTION] = {"Musician": {"primitive": "Musician", "params": params}}
		bonuses.append(_bonus(unit))
	factions.erase(FACTION)
	assert_array(bonuses).is_equal([0.0, 1.25, 1.0])


func test_unavailable_book_keeps_the_named_rule_fallback() -> void:
	var book := RulesRegistry.map_for("gff")
	var saved := book.duplicate()
	book.clear()
	var bonuses := [_bonus(_unit("gff", ["Musician"])), _bonus(_unit("gff", []))]
	book.merge(saved)
	assert_array(bonuses).is_equal([1.0, 0.0])


func test_skirmish_bearer_only_and_no_double_bonus_from_grants() -> void:
	for system in ["gff", "aofs"]:
		var bearer := _unit(system, ["Musician", "Musician (spell)", "Great Musician"])
		var picked := _unit(system, ["Great Musician", "Musician Aura"])
		picked.unit_id = "picked"
		bearer.unit_properties["command_picks"] = [picked.unit_id]
		picked.unit_properties["item_grants"] = {"item": ["Musician"]}
		assert_float(_bonus(picked)).is_equal(0.0)
		picked.unit_properties.special_rules.append("Musician (spell)")
		assert_float(_bonus(picked)).is_equal(1.0)
		assert_float(_bonus(bearer)).is_equal(1.0)
		var bands := SoloController.sim_move_bands(bearer)
		assert_array([bands.advance, bands.rush, bands.charge]).is_equal([7.0, 13.0, 13.0])
