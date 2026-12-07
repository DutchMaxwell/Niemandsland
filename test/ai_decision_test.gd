extends GdUnitTestSuite
## Official Solo & Co-Op decision trees (GF/AoF Advanced Rules v3.5.1, p.57).

func _dec(arch, obj, in_way, enemy_charge, shoot_adv, extra={}) -> Dictionary:
	var ctx = {"arch": arch, "objective": obj, "in_way": in_way, "enemy_in_charge": enemy_charge, "shoot_after_advance": shoot_adv}
	for k in extra: ctx[k] = extra[k]
	return AiDecision.decide_solo(ctx)


func test_shooting_tree_official() -> void:
	# No objective, advancing brings enemy in range → Advance toward ENEMY + shoot (NEVER kite).
	var d = _dec(AiArchetype.Type.SHOOTING, false, false, false, true)
	assert_int(int(d["action"])).is_equal(AiDecision.Action.ADVANCE)
	assert_int(int(d["toward"])).is_equal(AiDecision.Toward.ENEMY)
	assert_bool(bool(d["shoot"])).is_true()
	# No objective, out of range even after advance → Rush toward enemy.
	assert_int(int(_dec(AiArchetype.Type.SHOOTING, false, false, false, false)["action"])).is_equal(AiDecision.Action.RUSH)
	# Uncontrolled objective + advance keeps enemy in range → Advance toward OBJECTIVE + shoot.
	var o = _dec(AiArchetype.Type.SHOOTING, true, false, false, true)
	assert_int(int(o["toward"])).is_equal(AiDecision.Toward.OBJECTIVE)
	assert_int(int(o["action"])).is_equal(AiDecision.Action.ADVANCE)
	# Objective + no shooting after advance → Rush toward objective.
	assert_int(int(_dec(AiArchetype.Type.SHOOTING, true, false, false, false)["toward"])).is_equal(AiDecision.Toward.OBJECTIVE)


func test_melee_tree_official() -> void:
	# No objective, enemy in charge range → Charge.
	assert_int(int(_dec(AiArchetype.Type.MELEE, false, false, true, false)["action"])).is_equal(AiDecision.Action.CHARGE)
	# No objective, not in charge → Rush toward enemy.
	var d = _dec(AiArchetype.Type.MELEE, false, false, false, false)
	assert_int(int(d["action"])).is_equal(AiDecision.Action.RUSH)
	assert_int(int(d["toward"])).is_equal(AiDecision.Toward.ENEMY)
	# Objective, enemy in the way AND chargeable → Charge; else Rush toward objective.
	assert_int(int(_dec(AiArchetype.Type.MELEE, true, true, true, false)["action"])).is_equal(AiDecision.Action.CHARGE)
	assert_int(int(_dec(AiArchetype.Type.MELEE, true, false, true, false)["toward"])).is_equal(AiDecision.Toward.OBJECTIVE)


func test_hybrid_tree_official() -> void:
	# No objective, enemy in charge → Charge.
	assert_int(int(_dec(AiArchetype.Type.HYBRID, false, false, true, false)["action"])).is_equal(AiDecision.Action.CHARGE)
	# No objective, not chargeable, advance→shoot → Advance toward enemy + shoot.
	var d = _dec(AiArchetype.Type.HYBRID, false, false, false, true)
	assert_int(int(d["action"])).is_equal(AiDecision.Action.ADVANCE)
	assert_int(int(d["toward"])).is_equal(AiDecision.Toward.ENEMY)
	# Objective, not in the way, obj in rush but not advance range → Rush toward objective.
	var r = _dec(AiArchetype.Type.HYBRID, true, false, false, false, {"obj_in_rush": true, "obj_in_advance": false})
	assert_int(int(r["action"])).is_equal(AiDecision.Action.RUSH)
	assert_int(int(r["toward"])).is_equal(AiDecision.Toward.OBJECTIVE)


func test_no_kite_action_exists_in_official_output() -> void:
	# Sweep the whole context space — the official trees must never output a retreat/kite.
	for arch in [AiArchetype.Type.MELEE, AiArchetype.Type.SHOOTING, AiArchetype.Type.HYBRID]:
		for obj in [true, false]:
			for iw in [true, false]:
				for ec in [true, false]:
					for sa in [true, false]:
						var a = int(_dec(arch, obj, iw, ec, sa)["action"])
						assert_bool(a in [AiDecision.Action.HOLD, AiDecision.Action.ADVANCE, AiDecision.Action.RUSH, AiDecision.Action.CHARGE]).is_true()
