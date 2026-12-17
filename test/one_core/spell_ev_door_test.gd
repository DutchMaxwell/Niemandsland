extends GdUnitTestSuite
## Door tests for `nml_core::spell_ev` (`NmlCore.spell_ev_*`).

const EPS := 1e-12


func _core() -> Object:
	return ClassDB.instantiate("NmlCore")


func test_grant_facet_and_pick_order_doors() -> void:
	var core := _core()
	for r: Array in [
		["Furious", "furious"], ["Relentless", "relentless"], ["Rending", "rending"],
		["Surge", "surge"], ["Indirect", "indirect"], ["Shred", "shred"], ["Bane", "bane"],
		["  Bane  ", "bane"], ["Bane in Melee", "bane"], ["Indirect when Shooting", "indirect"],
		["Primal Boost", ""], ["Bane Aura", ""], ["Unstoppable", ""], ["Unknown Rule", ""],
		["", ""],
	]:
		assert_str(str(core.spell_ev_grant_facet(r[0]))).is_equal(r[1])
		assert_str(AiSpell.grant_facet(r[0])).is_equal(r[1])
	for r: Array in [
		[0, 2, 1, []], [-3, 2, 1, []], [6, 1, 2, [2, 3, 4, 5, 0, 1]],
		[6, 3, 3, [5, 0, 1, 2, 3, 4]], [4, 3, 3, [1, 2, 3, 0]], [5, 0, 1, [1, 2, 3, 4, 0]],
		[5, 9, 1, [3, 4, 0, 1, 2]], [5, 2, -2, [1, 2, 3, 4, 0]],
	]:
		assert_array(core.spell_ev_official_pick_order(r[0], r[1], r[2])).is_equal(r[3])
		assert_array(AiSpell.official_pick_order(r[0], r[1], r[2])).is_equal(r[3])


func test_plan_boost_and_boost_value_doors() -> void:
	var core := _core()
	var e := AiSpell.TOKEN_VALUE_EPS
	for r: Array in [
		[0.0, 5, 0, 4, e, 0], [0.01, 5, 0, 4, e, 1], [0.29999, 5, 0, 4, e, 1],
		[0.3, 5, 0, 4, e, 2], [0.01, 5, 0, 3, e, 0], [0.3, 5, 0, 3, e, 1],
		[0.01, 5, 1, 4, e, 2], [0.3, 5, 1, 4, e, 3], [0.01, 5, 0, 3, 0.0, 1],
		[0.2, 4, 1, null, e, 2], [3.0, 4, 0, 2, e, 0], [3.0, 4, 0, null, e, 2],
		[0.5, 4, 0, 3, 0.2, 0], [1.5, 4, 0, 3, 0.2, 1],
	]:
		assert_int(int(core.spell_ev_plan_boost(r[0], r[1], r[2], r[3], r[4]))).is_equal(r[5])
		assert_int(AiSpell.plan_boost(r[0], r[1], r[2], r[3], r[4])).is_equal(r[5])
	for p: Array in [[0.0, 0.01], [-1.0, 0.01], [1e-12, 1e-12], [0.05, 0.05], [3.5, 3.5]]:
		assert_float(float(core.spell_ev_boost_value_of(p[0]))).is_equal_approx(p[1], EPS)
		assert_float(AiSpell.boost_value_of(p[0])).is_equal_approx(p[1], EPS)


func test_spell_damage_ev_door() -> void:
	var core := _core()
	var saved := AiActRecorder.rules_epoch
	var reg := {"defense": 4, "regeneration": true, "regen_target": 5}
	var twin := {"defense": 4, "regeneration": true, "regen_target": 5, "regen_target_spell": 2}
	var sh := {"defense": 4, "shaken_or_fatigued": true}
	var ob := {"defense": 5, "tough": 3, "regeneration": true, "regen_target": 5}
	for row: Array in [
		[71, 6, reg, ["Lacerate"], 3.4999999999999996], [72, 6, reg, ["Lacerate"], 2.3333333333333335],
		[71, 6, reg, ["Deadly(3)"], 2.0], [72, 6, reg, ["Deadly(3)"], 2.8888888888888884],
		[72, 6, twin, [], 0.5], [72, 6, {"defense": 4, "regeneration": true}, [], 2.0],
		[73, 6, sh, ["Purge"], 5.0], [73, 6, sh, ["Reap"], 4.0],
		[73, 6, {"defense": 5}, ["Fragment"], 5.333333333333334],
		[73, 6, ob, ["Obliterate"], 5.333333333333334],
		[73, 2, {"defense": 4, "models": 0}, ["Blast(3)"], 1.0],
		[73, 4, {"defense": 4, "models": 5, "shielded": true, "in_cover": true}, [], 2.0],
		[73, 6, {}, [], 3.0],
	]:
		var ep := int(row[0])
		AiActRecorder.rules_epoch = ep
		var fac := AiSpell.spell_facets(row[3], ep)
		assert_float(float(core.spell_ev_damage(row[1], row[2], fac, ep))).is_equal_approx(row[4], EPS)
		assert_float(AiSpell.spell_damage_ev(row[1], row[2], fac)).is_equal_approx(row[4], EPS)
	AiActRecorder.rules_epoch = saved


func test_spell_modifier_delta_and_side_ev_doors() -> void:
	var core := _core()
	var saved := AiActRecorder.rules_epoch
	var ml := [{"attacks": 6, "range": 0, "ap": 0}]
	var rg := [{"attacks": 4, "range": 18, "ap": 0}]
	var att := {"quality": 4}
	var def := {"defense": 4}
	var reg := {"defense": 4, "regeneration": true, "regen_target": 5}
	var cov := {"defense": 4, "in_cover": true}
	var shr := {"defense": 4, "ranged_shrouding": true}
	var nb := [{"attacks": 6, "range": 0, "ap": 0, "bypass_regen": false}]
	var d3 := [{"attacks": 6, "range": 0, "ap": 0, "deadly": 3}]
	var hm := {"modifier": {"hit_mod": 1}}
	var dm := {"modifier": {"def_mod": -1}}
	var combo := {"modifier": {"hit_mod": 1, "def_mod": -1}, "grants_rule": "Indirect"}
	var fat := {"quality": 4, "fatigued": true}
	var imp := {"quality": 4, "models": 3, "impact": 2}
	var r14 := [{"attacks": 6, "range": 14}]
	var hm_m := {"scope": "melee", "modifier": {"hit_mod": 1}}
	var hm_c := {"scope": "charging", "modifier": {"hit_mod": 1}}
	var ft := {"defense": 4, "fortified_over_in": 9.0}
	var r18 := [{"attacks": 6, "range": 18, "ap": 2}]
	for r: Array in [
		[148, [], att, def, hm, true, 12.0, false, 0.0, 0.0],
		[148, rg, att, def, hm_m, true, 12.0, false, 0.0, 1.0],
		[148, ml, att, def, hm_c, false, 0.0, false, 0.0, 1.5],
		[148, ml, att, def, hm_c, false, 0.0, true, 0.5, 1.5],
		[148, ml, {"quality": 4, "spell_hit_mod": 1}, def, hm, false, 0.0, false, 0.5, 2.0],
		[148, ml, imp, def, dm, false, 0.0, true, 4.0 / 3.0, 4.0],
		[148, ml, att, reg, {"grants_rule": "Bane"}, false, 0.0, false, 0.75, 1.0],
		[148, nb, att, reg, {"grants_rule": "Bane"}, false, 0.0, false, 1.0 / 6.0, 1.0],
		[148, ml, att, def, {"grants_rule": "Shred"}, false, 0.0, false, 0.5, 1.5],
		[148, ml, att, def, {"grants_rule": "Furious"}, false, 0.0, true, 0.5, 1.5],
		[148, ml, att, def, {"grants_rule": "Furious"}, false, 0.0, false, 0.0, 1.5],
		[148, rg, att, def, {"grants_rule": "Relentless"}, true, 12.0, false, 1.0 / 3.0, 1.0],
		[148, rg, att, def, {"grants_rule": "Relentless"}, true, 9.0, false, 0.0, 1.0],
		[72, ml, fat, def, {"grants_rule": "Surge"}, false, 0.0, false, 0.5, 0.5],
		[73, ml, fat, def, {"grants_rule": "Surge"}, false, 0.0, false, 0.0, 0.5],
		[148, ml, att, reg, {"grants_rule": "Rending"}, false, 0.0, false, 5.0 / 6.0, 1.0],
		[148, rg, att, cov, {"grants_rule": "Indirect"}, true, 12.0, false, 1.0 / 3.0, 2.0 / 3.0],
		[148, ml, att, def, {"grants_rule": "Primal Boost"}, false, 0.0, true, 0.0, 1.5],
		[148, rg, att, cov, combo, true, 12.0, false, 10.0 / 9.0, 2.0 / 3.0],
		[148, r14, att, shr, hm, true, 8.0, false, 0.5, 1.5],
		[148, r14, att, shr, hm, true, 8.1, false, 0.0, 0.0],
		[148, r18, att, ft, hm, true, 12.0, false, 2.0 / 3.0, 2.0],
		[148, ml, att, {"defense": 4, "parry_dice": 2}, hm, false, 0.0, false, 0.5, 4.0 / 3.0],
		[71, d3, att, reg, hm, false, 0.0, false, 1.0 / 3.0, 1.0],
		[72, d3, att, reg, hm, false, 0.0, false, 13.0 / 27.0, 13.0 / 9.0],
	]:
		var ep := int(r[0])
		AiActRecorder.rules_epoch = ep
		var d0 := float(core.spell_ev_modifier_delta(r[1], r[2], r[3], r[4], r[5], r[6], r[7], ep))
		assert_float(d0).is_equal_approx(r[8], EPS)
		var d1 := AiSpell.spell_modifier_delta(r[1], r[2], r[3], r[4], r[5], r[6], r[7])
		assert_float(d1).is_equal_approx(r[8], EPS)
		var s0 := float(core.spell_ev_side(r[1], r[2], r[3], r[5], r[6], r[7], ep))
		assert_float(s0).is_equal_approx(r[9], EPS)
		var s1 := AiSpell._side_ev(r[1], r[2], r[3], r[5], r[6], r[7])
		assert_float(s1).is_equal_approx(r[9], EPS)
	AiActRecorder.rules_epoch = saved
