extends GdUnitTestSuite
## D7 (M2): a held unit's arrival window comes from the rules core (NmlCore.arrival_window). GF Advanced Rulebook v3.6
## p.13 (Ambush): "At the start of any round after the first"; army books 3.6: Rapid Ambush "may be deployed at the
## start of any round, including the first"; Ambush Re-Deployment returns "at the beginning of the next round"; a
## mission reserve arrives in the round its roll succeeded.


func _unit(props: Dictionary, rules: Array = []) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "U"
	u.unit_properties = {"player_id": 2, "name": "U", "quality": 4, "defense": 4, "ambush_reserve": true,
		"special_rules": rules}
	u.unit_properties.merge(props, true)
	return u


## FROZEN: the deleted `SoloController.unit_carries_rule` (origin/main 4b62fe43b) - the exact base rule on the unit's
## printed rules or an item grant, the witness the door tests compare against.
static func _frozen_carries(gu: GameUnit, rule_name: String) -> bool:
	if gu == null or rule_name.is_empty():
		return false
	for r in gu.get_special_rules():
		var n: String = (str((r as Dictionary).get("name", "")) if r is Dictionary else str(r))
		if RulesRegistry.base_rule_name(n) == rule_name:
			return true
	for granted_list in (gu.unit_properties.get("item_grants", {}) as Dictionary).values():
		for granted in granted_list:
			if RulesRegistry.base_rule_name(str(granted)) == rule_name:
				return true
	return false


## The table's window as it stood before this door (solo_controller.gd, origin/main c44cb3b8c), frozen as the witness.
func _table_now(gu: GameUnit, round_number: int) -> bool:
	if bool(gu.unit_properties.get("mission_reserve", false)):
		return int(gu.unit_properties.get("mission_arrival_round", 0)) == round_number
	var due := int(gu.unit_properties.get("ambush_return_round", 0))
	if due > 0:
		return round_number == due
	return round_number >= (1 if _frozen_carries(gu, "Rapid Ambush") else 2)


func test_the_door_answers_the_window_of_one_row() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var w: Dictionary = core.call("arrival_window", JSON.stringify({"key": "a", "rapid": true, "return_round": 3}), 2)
	assert_int(int(w["earliest"])).is_equal(3)
	assert_bool(bool(w["now"])).override_failure_message("a return date beats Rapid Ambush").is_false()
	assert_dict(core.call("arrival_window", "{not json", 2) as Dictionary).is_empty()
	assert_str(str(core.call("last_error"))).is_not_empty()


func test_the_core_window_matches_the_frozen_table_window() -> void:
	var cases := 0
	for rules in [["Ambush"], ["Rapid Ambush"]]:
		for due in [0, 2, 3]:
			for mission in [null, 0, 2, 3]:
				var props := {"ambush_return_round": due}
				if mission != null:
					props.merge({"mission_reserve": true, "mission_arrival_round": mission}, true)
				var gu := _unit(props, rules)
				for r in range(1, 6):
					cases += 1
					assert_bool(SoloController.may_arrive_this_round(gu, r)) \
						.override_failure_message("%s %s round %d" % [rules, props, r]).is_equal(_table_now(gu, r))
				var first := -1
				for r in range(1, 6):
					if _table_now(gu, r):
						first = r
						break
				assert_int(SoloController.ambush_earliest_round(gu)) \
					.override_failure_message("%s %s: the window opens where it first says yes" % [rules, props]) \
					.is_equal(first)
	assert_int(cases).is_equal(120)
	assert_bool(SoloController.may_arrive_this_round(null, 2)).is_false()
