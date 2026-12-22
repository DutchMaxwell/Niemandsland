extends GdUnitTestSuite
## The Bounding family's worst-case activation move is the core's pick (`NmlCore.bounding_place`, `unit::bounding_place_pick`,
## read by `CoreActivation.bounding_worst_reach_in`): 3" per die plus the member's flat inches. The human's move rings and
## strict cap (`MovementRangeController._with_human_move_rules`) read it; the table's own walk (`SoloController.bounding_worst_reach_in`)
## is deleted.
## Witness: `_frozen_table_worst` is that deleted table function, verbatim. The sweep builds one unit per Bounding-family rule
## of every faction of the five mechanics maps, plus one unit per faction carrying the whole family at once, and asks both.
## The control leg plants one difference (an alias member's flat inches +1) and must find mismatches, so the sweep can fail.
## The deleted function is the rule below epoch 198 (`EPOCH_198_GRANT_SCOPE`); from 198 Dash moves at the end of the activation
## and leaves this pick, every other member stays.
## RED on main: `NmlCore.bounding_place` and `CoreActivation.bounding_worst_reach_in` do not exist.

const SYSTEMS := ["gf", "gff", "aof", "aofs", "aofr"]
const DASH_AT_THE_END_EPOCH := 198

var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before


func _unit(system: String, faction: String, rules: Array) -> GameUnit:
	var gu := GameUnit.new()
	gu.unit_properties = {"special_rules": rules, "player_id": 1, "name": "B", "quality": 4, "defense": 4,
		"game_system": system, "faction_folder": faction}
	return gu


## The deleted table function (solo_controller.gd on main 9af770c83), verbatim but for its name and the planted switch.
static func _frozen_table_worst(unit: GameUnit, planted := false) -> float:
	if unit == null:
		return 0.0
	if RulesRegistry.unit_rule_active(unit, "Bounding"):
		return float(CoreActivation.bounding_dice(RulesRegistry.lookup(RulesRegistry.system_of_unit(unit),
			RulesRegistry.faction_of_unit(unit), "Bounding").get("params", {}))) * 3.0 \
			+ float(RulesRegistry.unit_param(unit, "Bounding", "place_d3_plus", 1))
	var best := 0.0
	for e in RulesRegistry.unit_rules_of_primitive(unit, "Bounding"):
		var sp: Dictionary = (e as Dictionary).get("params", {})
		best = maxf(best, float(CoreActivation.bounding_dice(sp)) * 3.0 + float(sp.get("place_d3_plus", 0))
			+ (1.0 if planted else 0.0))
	return best


## Every (system, faction, rules) case of the sweep: each Bounding-primitive rule alone, and the faction's whole family.
func _cases() -> Array:
	var out: Array = []
	for system in SYSTEMS:
		var factions: Dictionary = RulesRegistry.map_for(system).get("factions", {})
		for faction in factions:
			var family: Array = []
			var rules: Dictionary = factions[faction]
			for rule_name in rules:
				var e: Variant = rules[rule_name]
				if e is Dictionary and str((e as Dictionary).get("primitive", "")) == "Bounding":
					family.append(str(rule_name))
			for rule_name in family:
				out.append([system, str(faction), [rule_name]])
			if family.size() > 1:
				out.append([system, str(faction), family])
	return out


func test_the_core_pick_gives_the_table_worst_reach_for_every_bounding_rule_below_198() -> void:
	AiActRecorder.rules_epoch = DASH_AT_THE_END_EPOCH - 1
	var cases := _cases()
	var same := 0
	var diffs: Array = []
	var planted_diffs := 0
	for c in cases:
		var gu := _unit(c[0], c[1], c[2])
		var door := CoreActivation.bounding_worst_reach_in(gu)
		var table := _frozen_table_worst(gu)
		if is_equal_approx(door, table):
			same += 1
		else:
			diffs.append("%s/%s %s: core %.1f table %.1f" % [c[0], c[1], str(c[2]), door, table])
		if not is_equal_approx(door, _frozen_table_worst(gu, true)):
			planted_diffs += 1
	print("BONUS-SWEEP bounding cases=%d same=%d diffs=%d planted_diffs=%d" % [cases.size(), same, diffs.size(), planted_diffs])
	assert_int(cases.size()).override_failure_message("the sweep found too few Bounding rules").is_greater(50)
	assert_array(diffs).override_failure_message("core vs table worst reach: %s" % str(diffs)).is_empty()
	assert_int(same).is_equal(cases.size())
	# Control: an alias member's flat +1 must show, so a silent sweep is not a broken one.
	assert_int(planted_diffs).override_failure_message("the planted difference did not show").is_greater(0)


func test_from_198_only_dash_leaves_the_pick() -> void:
	AiActRecorder.rules_epoch = DASH_AT_THE_END_EPOCH
	var moved: Array = []
	for c in _cases():
		var gu := _unit(c[0], c[1], c[2])
		var door := CoreActivation.bounding_worst_reach_in(gu)
		if not is_equal_approx(door, _frozen_table_worst(gu)):
			assert_float(door).is_equal(0.0)
			moved.append([c[0], c[1], c[2]])
	assert_array(moved).contains_exactly_in_any_order([["gf", "custodian_brothers", ["Dash"]], ["gff", "custodian_brothers", ["Dash"]]])


func test_named_bounding_is_d3_plus_one_and_an_alias_is_its_dice_only() -> void:
	assert_float(CoreActivation.bounding_worst_reach_in(_unit("gf", "jackals", ["Bounding"]))).is_equal(4.0)
	assert_float(CoreActivation.bounding_worst_reach_in(_unit("gf", "wolf_brothers", ["Wolfborn"]))).is_equal(3.0)
	assert_float(CoreActivation.bounding_worst_reach_in(
		_unit("gf", "wolf_brothers", ["Wolfborn", "Enhanced Wolfborn"]))).is_equal(6.0)
	assert_float(CoreActivation.bounding_worst_reach_in(_unit("gf", "jackals", []))).is_equal(0.0)
	assert_float(CoreActivation.bounding_worst_reach_in(null)).is_equal(0.0)
	var d: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("bounding_place",
		CoreActivation._rules_profile(_unit("gf", "wolf_brothers", ["Wolfborn", "Enhanced Wolfborn"])), AiActRecorder.rules_epoch)
	assert_str(str(d.get("rule", ""))).is_equal("Enhanced Wolfborn")
	assert_int(int(d.get("dice", 0))).is_equal(2)


func test_the_human_rings_read_the_core_pick() -> void:
	var gu := _unit("gf", "wolf_brothers", ["Wolfborn"])
	var bands := MovementRangeController._with_human_move_rules({"advance": 6, "rush": 12, "charge": 12}, gu)
	assert_int(int(bands["advance"])).is_equal(9)
	assert_int(int(bands["rush"])).is_equal(15)
