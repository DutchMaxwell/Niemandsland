extends GdUnitTestSuite
## Frozen decision tree of AiDecision.decide_solo (scripts/solo/ai_decision.gd) as it behaves today,
## before the tree moves into the rules core. The literal table below is the record; the test never
## computes an expected value with decide_solo.
## Row: [arch, objective, in_way, obj_in_advance, obj_in_rush, enemy_in_charge, shoot_after_advance,
##       action, toward, shoot]
const TABLE := [
	["MELEE", 0, 0, 0, 0, 0, 0, "RUSH", "ENEMY", false],
	["MELEE", 1, 0, 0, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 0, 0, 0, 0, "RUSH", "ENEMY", false],
	["MELEE", 1, 1, 0, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 0, 1, 0, 0, 0, "RUSH", "ENEMY", false],
	["MELEE", 1, 0, 1, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 1, 0, 0, 0, "RUSH", "ENEMY", false],
	["MELEE", 1, 1, 1, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 0, 0, 1, 0, 0, "RUSH", "ENEMY", false],
	["MELEE", 1, 0, 0, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 0, 1, 0, 0, "RUSH", "ENEMY", false],
	["MELEE", 1, 1, 0, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 0, 1, 1, 0, 0, "RUSH", "ENEMY", false],
	["MELEE", 1, 0, 1, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 1, 1, 0, 0, "RUSH", "ENEMY", false],
	["MELEE", 1, 1, 1, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 0, 0, 0, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 1, 0, 0, 0, 1, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 0, 0, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 1, 1, 0, 0, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 0, 0, 1, 0, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 1, 0, 1, 0, 1, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 1, 0, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 1, 1, 1, 0, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 0, 0, 0, 1, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 1, 0, 0, 1, 1, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 0, 1, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 1, 1, 0, 1, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 0, 0, 1, 1, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 1, 0, 1, 1, 1, 0, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 1, 1, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 1, 1, 1, 1, 1, 0, "CHARGE", "ENEMY", false],
	["MELEE", 0, 0, 0, 0, 0, 1, "RUSH", "ENEMY", false],
	["MELEE", 1, 0, 0, 0, 0, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 0, 0, 0, 1, "RUSH", "ENEMY", false],
	["MELEE", 1, 1, 0, 0, 0, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 0, 1, 0, 0, 1, "RUSH", "ENEMY", false],
	["MELEE", 1, 0, 1, 0, 0, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 1, 0, 0, 1, "RUSH", "ENEMY", false],
	["MELEE", 1, 1, 1, 0, 0, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 0, 0, 1, 0, 1, "RUSH", "ENEMY", false],
	["MELEE", 1, 0, 0, 1, 0, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 0, 1, 0, 1, "RUSH", "ENEMY", false],
	["MELEE", 1, 1, 0, 1, 0, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 0, 1, 1, 0, 1, "RUSH", "ENEMY", false],
	["MELEE", 1, 0, 1, 1, 0, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 1, 1, 0, 1, "RUSH", "ENEMY", false],
	["MELEE", 1, 1, 1, 1, 0, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 0, 0, 0, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 1, 0, 0, 0, 1, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 0, 0, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 1, 1, 0, 0, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 0, 0, 1, 0, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 1, 0, 1, 0, 1, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 1, 0, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 1, 1, 1, 0, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 0, 0, 0, 1, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 1, 0, 0, 1, 1, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 0, 1, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 1, 1, 0, 1, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 0, 0, 1, 1, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 1, 0, 1, 1, 1, 1, "RUSH", "OBJECTIVE", false],
	["MELEE", 0, 1, 1, 1, 1, 1, "CHARGE", "ENEMY", false],
	["MELEE", 1, 1, 1, 1, 1, 1, "CHARGE", "ENEMY", false],
	["SHOOTING", 0, 0, 0, 0, 0, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 0, 0, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 1, 0, 0, 0, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 1, 0, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 0, 1, 0, 0, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 0, 1, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 1, 1, 0, 0, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 1, 1, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 0, 0, 1, 0, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 0, 0, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 1, 0, 1, 0, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 1, 0, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 0, 1, 1, 0, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 0, 1, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 1, 1, 1, 0, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 1, 1, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 0, 0, 0, 1, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 0, 0, 0, 1, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 1, 0, 0, 1, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 1, 0, 0, 1, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 0, 1, 0, 1, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 0, 1, 0, 1, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 1, 1, 0, 1, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 1, 1, 0, 1, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 0, 0, 1, 1, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 0, 0, 1, 1, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 1, 0, 1, 1, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 1, 0, 1, 1, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 0, 1, 1, 1, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 0, 1, 1, 1, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 1, 1, 1, 1, 0, "RUSH", "ENEMY", false],
	["SHOOTING", 1, 1, 1, 1, 1, 0, "RUSH", "OBJECTIVE", false],
	["SHOOTING", 0, 0, 0, 0, 0, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 0, 0, 0, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 1, 0, 0, 0, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 1, 0, 0, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 0, 1, 0, 0, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 0, 1, 0, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 1, 1, 0, 0, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 1, 1, 0, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 0, 0, 1, 0, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 0, 0, 1, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 1, 0, 1, 0, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 1, 0, 1, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 0, 1, 1, 0, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 0, 1, 1, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 1, 1, 1, 0, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 1, 1, 1, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 0, 0, 0, 1, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 0, 0, 0, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 1, 0, 0, 1, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 1, 0, 0, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 0, 1, 0, 1, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 0, 1, 0, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 1, 1, 0, 1, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 1, 1, 0, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 0, 0, 1, 1, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 0, 0, 1, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 1, 0, 1, 1, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 1, 0, 1, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 0, 1, 1, 1, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 0, 1, 1, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["SHOOTING", 0, 1, 1, 1, 1, 1, "ADVANCE", "ENEMY", true],
	["SHOOTING", 1, 1, 1, 1, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 0, 0, 0, 0, 0, "RUSH", "ENEMY", false],
	["HYBRID", 1, 0, 0, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 1, 0, 0, 0, 0, "RUSH", "ENEMY", false],
	["HYBRID", 1, 1, 0, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 0, 1, 0, 0, 0, "RUSH", "ENEMY", false],
	["HYBRID", 1, 0, 1, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 1, 1, 0, 0, 0, "RUSH", "ENEMY", false],
	["HYBRID", 1, 1, 1, 0, 0, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 0, 0, 1, 0, 0, "RUSH", "ENEMY", false],
	["HYBRID", 1, 0, 0, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 1, 0, 1, 0, 0, "RUSH", "ENEMY", false],
	["HYBRID", 1, 1, 0, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 0, 1, 1, 0, 0, "RUSH", "ENEMY", false],
	["HYBRID", 1, 0, 1, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 1, 1, 1, 0, 0, "RUSH", "ENEMY", false],
	["HYBRID", 1, 1, 1, 1, 0, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 0, 0, 0, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 0, 0, 0, 1, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 1, 0, 0, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 1, 0, 0, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 0, 0, 1, 0, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 0, 1, 0, 1, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 1, 1, 0, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 1, 1, 0, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 0, 0, 0, 1, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 0, 0, 1, 1, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 1, 0, 1, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 1, 0, 1, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 0, 0, 1, 1, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 0, 1, 1, 1, 0, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 1, 1, 1, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 1, 1, 1, 1, 0, "CHARGE", "ENEMY", false],
	["HYBRID", 0, 0, 0, 0, 0, 1, "ADVANCE", "ENEMY", true],
	["HYBRID", 1, 0, 0, 0, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 1, 0, 0, 0, 1, "ADVANCE", "ENEMY", true],
	["HYBRID", 1, 1, 0, 0, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 0, 1, 0, 0, 1, "ADVANCE", "ENEMY", true],
	["HYBRID", 1, 0, 1, 0, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 1, 1, 0, 0, 1, "ADVANCE", "ENEMY", true],
	["HYBRID", 1, 1, 1, 0, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 0, 0, 1, 0, 1, "ADVANCE", "ENEMY", true],
	["HYBRID", 1, 0, 0, 1, 0, 1, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 1, 0, 1, 0, 1, "ADVANCE", "ENEMY", true],
	["HYBRID", 1, 1, 0, 1, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 0, 1, 1, 0, 1, "ADVANCE", "ENEMY", true],
	["HYBRID", 1, 0, 1, 1, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 1, 1, 1, 0, 1, "ADVANCE", "ENEMY", true],
	["HYBRID", 1, 1, 1, 1, 0, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 0, 0, 0, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 0, 0, 0, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 1, 0, 0, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 1, 0, 0, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 0, 0, 1, 0, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 0, 1, 0, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 1, 1, 0, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 1, 1, 0, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 0, 0, 0, 1, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 0, 0, 1, 1, 1, "RUSH", "OBJECTIVE", false],
	["HYBRID", 0, 1, 0, 1, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 1, 0, 1, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 0, 0, 1, 1, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 0, 1, 1, 1, 1, "ADVANCE", "OBJECTIVE", true],
	["HYBRID", 0, 1, 1, 1, 1, 1, "CHARGE", "ENEMY", false],
	["HYBRID", 1, 1, 1, 1, 1, 1, "CHARGE", "ENEMY", false],
]


func _flags(row: Array) -> Dictionary:
	return {
		"objective": bool(row[1]),
		"in_way": bool(row[2]),
		"obj_in_advance": bool(row[3]),
		"obj_in_rush": bool(row[4]),
		"enemy_in_charge": bool(row[5]),
		"shoot_after_advance": bool(row[6]),
	}


func _expected(row: Array) -> Dictionary:
	return {
		"action": AiDecision.Action[str(row[7])],
		"toward": AiDecision.Toward[str(row[8])],
		"shoot": bool(row[9]),
	}


func _assert_row(ctx: Dictionary, row: Array, label: String) -> void:
	var actual := AiDecision.decide_solo(ctx)
	(
		assert_dict(actual)
		. override_failure_message("%s expected %s, got %s" % [label, _expected(row), actual])
		. is_equal(_expected(row))
	)


func _row(arch_name: String, flags: Dictionary) -> Array:
	for row: Array in TABLE:
		if str(row[0]) == arch_name and _flags(row) == flags:
			return row
	push_error("no frozen row for %s %s" % [arch_name, flags])
	return []


func test_all_192_tree_cases_match_the_frozen_table() -> void:
	assert_int(TABLE.size()).is_equal(192)
	var seen := {}
	var failures: Array[String] = []
	for row: Array in TABLE:
		var arch: int = AiArchetype.Type[str(row[0])]
		var flags := _flags(row)
		var key := (
			"%d:%d%d%d%d%d%d"
			% [
				arch,
				int(flags["objective"]),
				int(flags["in_way"]),
				int(flags["obj_in_advance"]),
				int(flags["obj_in_rush"]),
				int(flags["enemy_in_charge"]),
				int(flags["shoot_after_advance"])
			]
		)
		assert_bool(seen.has(key)).override_failure_message("duplicate row %s" % key).is_false()
		seen[key] = true
		var ctx := flags.duplicate()
		ctx["arch"] = arch
		var actual := AiDecision.decide_solo(ctx)
		var expected := _expected(row)
		if actual != expected:
			failures.append("%s %s expected %s, got %s" % [row[0], flags, expected, actual])
	assert_int(seen.size()).is_equal(192)
	(
		assert_array(failures)
		. override_failure_message(
			"%d frozen row(s) changed:\n%s" % [failures.size(), "\n".join(failures)]
		)
		. is_empty()
	)


func test_default_keys_use_melee_and_false_flags() -> void:
	var all_false := {
		"objective": false,
		"in_way": false,
		"obj_in_advance": false,
		"obj_in_rush": false,
		"enemy_in_charge": false,
		"shoot_after_advance": false,
	}
	var melee_row := _row("MELEE", all_false)
	assert_bool(melee_row.is_empty()).is_false()
	_assert_row({}, melee_row, "empty ctx")
	_assert_row({"arch": AiArchetype.Type.MELEE}, melee_row, "arch only MELEE")
	for arch_name: String in ["MELEE", "SHOOTING", "HYBRID"]:
		var row := _row(arch_name, all_false)
		_assert_row({"arch": AiArchetype.Type[arch_name]}, row, "arch only " + arch_name)
	for row: Array in TABLE:
		if str(row[0]) == "MELEE":
			var ctx := _flags(row)
			_assert_row(ctx, row, "missing arch %s" % ctx)


func test_invalid_archetypes_fall_to_the_hybrid_branch() -> void:
	for invalid: int in [-1, 3, 99]:
		for row: Array in TABLE:
			if str(row[0]) != "HYBRID":
				continue
			var ctx := _flags(row)
			ctx["arch"] = invalid
			_assert_row(ctx, row, "invalid arch %d %s" % [invalid, ctx])


func test_production_call_sites_corridor_probe_then_real_decision() -> void:
	# Both production call sites in solo_controller.gd: the full seven-key ctx for the real
	# decision, and the unblocked_ctx probe with enemy_in_charge recomputed when a blocked charge
	# corridor may have replaced a charge.
	var actual := {
		"arch": AiArchetype.Type.HYBRID,
		"objective": true,
		"in_way": true,
		"obj_in_advance": false,
		"obj_in_rush": true,
		"enemy_in_charge": false,
		"shoot_after_advance": true,
	}
	var probe := actual.duplicate()
	probe["enemy_in_charge"] = true
	assert_dict(AiDecision.decide_solo(probe)).is_equal(
		{"action": AiDecision.Action.CHARGE, "toward": AiDecision.Toward.ENEMY, "shoot": false}
	)
	assert_dict(AiDecision.decide_solo(actual)).is_equal(
		{"action": AiDecision.Action.ADVANCE, "toward": AiDecision.Toward.OBJECTIVE, "shoot": true}
	)
