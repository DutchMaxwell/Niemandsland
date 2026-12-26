extends GdUnitTestSuite
## Self-play has no table: its list import asks the core for a unit's move bands (`NmlCore.captured_move_bands`, from
## EPOCH_199_MARK_GRANTS). They must be the bands the table captures for the same unit (`SoloController.sim_move_bands`), for
## every rule row of every book. A second copy of this fold once drifted from the table in 82 rows.
## Real: the mechanics maps, the import's aura pass, the table's fold, the rules core. Constructed: one unit for each row.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const EPOCH := 199   # EPOCH_199_MARK_GRANTS (core/nml-core/src/acts.rs)

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = EPOCH


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests


## The table's bands and the core's for a unit of `faction` with `rules`, as the import leaves it.
func _both(system: String, faction: String, rules: Array, made: int) -> Array[Array]:
	var u: GameUnit = E2EBoot.make_unit(self, 1, "Unit %d" % made, [Vector3.ZERO])
	u.unit_properties.merge({"game_system": system, "faction_folder": faction, "special_rules": rules}, true)
	OPRArmyManager.expand_auras_of([u], {u: u})
	var table: Dictionary = SoloController.sim_move_bands(u)
	var core: PackedFloat64Array = CoreActivation.rules_core().captured_move_bands(system, faction, PackedStringArray(u.get_special_rules()), EPOCH)
	u.models[0].node.free()
	return [[float(table["advance"]), float(table["rush"]), float(table["charge"])], Array(core)]


func test_every_rule_row_has_the_tables_bands() -> void:
	var rows := 0
	var changed := 0
	var wrong: Array[String] = []
	for system: String in ["gf", "gff", "aof", "aofs", "aofr"]:
		var map: Dictionary = RulesRegistry.map_for(system)
		var books: Dictionary = (map["factions"] as Dictionary).merged({"common": map["common"]})
		for faction: String in books:
			for rule: String in books[faction]:
				# "X Aura", and in a skirmish book the grant a picked unit carries.
				for carried: String in ([rule, rule.trim_suffix(" Aura") + AuraPicks.MARK] if rule.ends_with(" Aura") else [rule]):
					rows += 1
					var both := _both(system, faction, [carried], rows)
					changed += int(both[0] != [6.0, 12.0, 12.0])
					if both[0] != both[1]:
						wrong.append("%s %s %s: table %s, core %s" % [system, faction, carried, both[0], both[1]])
	assert_array(wrong).override_failure_message("%d of %d rows:\n%s" % [wrong.size(), rows, "\n".join(wrong.slice(0, 20))]).is_empty()
	assert_int(changed).override_failure_message("the walk met no rule that moves a band").is_greater(200)


func test_rules_beside_each_other_have_the_tables_bands() -> void:
	var sets := [["Fast", "Slow"], ["Swift", "Slow"], ["Fast", "Fast Aura"], ["Musician", "Fast"], ["Rapid Rush", "Rapid Charge"], ["Quick", "Rapid Advance", "Musician"], ["Slow", "Slow", "Slow Aura"], ["Ethereal", "Fast"], []]
	for i: int in sets.size():
		var both := _both("gf", "alien_hives", sets[i], 10000 + i)
		assert_array(both[1]).override_failure_message("%s: table %s, core %s" % [sets[i], both[0], both[1]]).is_equal(both[0])
