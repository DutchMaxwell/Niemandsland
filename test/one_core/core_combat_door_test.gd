extends GdUnitTestSuite
## Code Red d1: the AI estimate's save-side numbers (success chance, save target, Shielded / Cover / Guarded / Armor
## defence, Fortified AP, half strength), the volley's attack scaling, its to-hit numbers (modified target, shooting and
## melee modifiers, Thrust, Pierce) and its Shrouding reach, and the dice cards' save count, come from the rules core
## through the `NmlCore.combat_*` doors (`CoreActivation.rules_core()`), not from AiCombatMath twins.
## The parity tables hold the answers the deleted GDScript twins gave on origin/main, one row per branch; every door must
## give the same number. The estimate values are snapshot pins (ADR 0005): AiEv / AiSpell answers recorded on origin/main
## before the switch, so an estimate that reads a door wrongly moves them.

var core: Object


func before_test() -> void:
	core = CoreActivation.rules_core()


func after_test() -> void:
	AiEv.core = core


## [target, AiCombatMath.success_chance(target)] - a 6 always succeeds, a 1 always fails.
const SUCCESS_ROWS := [[-1, 5.0 / 6.0], [1, 5.0 / 6.0], [2, 5.0 / 6.0], [3, 4.0 / 6.0], [4, 3.0 / 6.0],
	[5, 2.0 / 6.0], [6, 1.0 / 6.0], [7, 1.0 / 6.0], [9, 1.0 / 6.0]]

## [defense, ap, AiCombatMath.save_target(defense, ap)] - the twin clamped to 2..6; the core's door returns the raw sum,
## and every caller reads it through one clamp (the success chance, or the shown target).
const SAVE_ROWS := [[4, 1, 5], [4, 0, 4], [4, -2, 4], [1, 0, 2], [6, 2, 6], [2, 1, 3], [3, 3, 6], [5, 1, 6]]

## [faces, target, AiCombatMath.count_blocks(faces, target, 0)] - the only shape the dice cards asked.
const FACE_ROWS := [[[1, 2, 3, 4, 5, 6], 1, 5], [[1, 2, 3, 4, 5, 6], 2, 5], [[1, 2, 3, 4, 5, 6], 3, 4],
	[[1, 2, 3, 4, 5, 6], 4, 3], [[1, 2, 3, 4, 5, 6], 5, 2], [[1, 2, 3, 4, 5, 6], 6, 1], [[1, 2, 3, 4, 5, 6], 7, 1],
	[[6, 6, 1], 9, 2], [[], 4, 0]]

## [door, args, the twin's answer]: shielded_defense, covered_defense, guarded_defense, armored_defense,
## fortified_ap, at_or_below_half.
const FOLD_ROWS := [
	["combat_shielded_defense", [4, true], 3], ["combat_shielded_defense", [4, false], 4],
	["combat_shielded_defense", [2, true], 1], ["combat_shielded_defense", [6, true], 5],
	["combat_covered_defense", [4, true], 3], ["combat_covered_defense", [4, false], 4],
	["combat_covered_defense", [2, true], 1],
	["combat_guarded_defense", [4, true], 3], ["combat_guarded_defense", [2, true], 1],
	["combat_guarded_defense", [4, false], 4],
	["combat_armored_defense", [5, 4], 4], ["combat_armored_defense", [3, 4], 3], ["combat_armored_defense", [5, 2], 2],
	["combat_armored_defense", [5, 0], 5], ["combat_armored_defense", [5, 1], 5],
	["combat_fortified_ap", [2, true], 1], ["combat_fortified_ap", [1, true], 0], ["combat_fortified_ap", [0, true], 0],
	["combat_fortified_ap", [3, false], 3],
	["combat_at_or_below_half", [5, 10], true], ["combat_at_or_below_half", [6, 10], false],
	["combat_at_or_below_half", [0, 0], true], ["combat_at_or_below_half", [1, 1], false],
	["combat_at_or_below_half", [0, 1], true], ["combat_at_or_below_half", [1, 2], true]]


## [base target, roll modifier, AiCombatMath.modified_hit_target] - and roll modifier 0 is the old shown_target clamp.
const HIT_TARGET_ROWS := [[4, 1, 3], [4, -1, 5], [4, 0, 4], [2, 3, 2], [5, -2, 6], [1, 0, 2], [8, 0, 6], [-3, 0, 2], [6, 0, 6]]

## [args in the core's order, AiCombatMath.shooting_hit_modifier] - the twin's seven arguments, the core's four extra
## legs (shot bonus, shot bonus over 9", Stealth alias, alias gate) at 0, as every AI caller passes them.
const SHOOT_MOD_ROWS := [
	[[12.0, false, true, false, false, 0, 0, 0, 0.0, 1, 2], -1], [[9.0, false, true, false, false, 0, 0, 0, 0.0, 1, 2], 0],
	[[12.0, false, false, true, false, 0, 0, 0, 0.0, 1, 2], -2], [[6.0, false, false, true, false, 0, 0, 0, 0.0, 1, 2], 0],
	[[12.0, true, false, false, false, 0, 0, 0, 0.0, 1, 2], 1], [[8.0, true, false, false, false, 0, 0, 0, 0.0, 1, 2], 0],
	[[3.0, false, false, false, true, 0, 0, 0, 0.0, 1, 2], -1], [[20.0, false, false, false, true, 0, 0, 0, 0.0, 1, 2], -1],
	[[12.0, true, true, false, true, 0, 0, 0, 0.0, 1, 2], -1], [[12.0, false, false, false, false, 0, 0, 0, 0.0, 1, 2], 0],
	[[12.0, true, false, true, false, 0, 0, 0, 0.0, 2, 3], -1], [[12.0, true, false, true, false, 0, 0, 0, 0.0, 0, 1], -1]]

## [Evasive, Melee Evasion, AiCombatMath.melee_hit_modifier] - the core's Stealth-alias charge leg off, as the AI asks.
const MELEE_MOD_ROWS := [[true, false, -1], [false, true, -1], [true, true, -1], [false, false, 0]]

## [quality, charging, AiCombatMath.thrust_to_hit] - unclamped (D21: one sum, clamped once).
const THRUST_ROWS := [[4, true, 3], [4, false, 4], [2, true, 1], [6, true, 5]]

## [reach, penalty, floor, AiCombatMath.shrouded_reach]
const SHROUD_ROWS := [[24.0, 6.0, 6.0, 18.0], [9.0, 6.0, 6.0, 6.0], [6.0, 6.0, 6.0, 6.0], [4.0, 6.0, 6.0, 4.0],
	[12.0, 3.0, 6.0, 9.0], [8.0, 3.0, 6.0, 6.0]]

## [base, alive, max, the table's ratio answer]: the volley's attack scaling — a zero or negative maximum keeps
## the base, a wiped unit fires nothing, half rounds away from zero (a floor would differ on 1.5 and 0.8), and
## counts above or below the maximum are not clamped away from the ratio.
const EFFECTIVE_ATTACKS_ROWS := [
	[6, 5, 5, 6], [6, 2, 5, 2], [3, 1, 2, 2], [1, 4, 5, 1], [6, 0, 5, 0],
	[6, 5, 0, 6], [6, 5, -3, 6], [4, 6, 4, 6], [4, -1, 4, 0]]


func test_the_success_chance_door_gives_the_twins_answer() -> void:
	for r: Array in SUCCESS_ROWS:
		assert_float(core.combat_success_chance(r[0])).override_failure_message("target %d" % r[0]).is_equal(r[1])


func test_the_save_target_door_gives_the_twins_answer_through_its_one_clamp() -> void:
	for r: Array in SAVE_ROWS:
		var raw: int = core.combat_save_target(r[0], r[1])
		assert_int(clampi(raw, 2, 6)).override_failure_message("Def %d AP %d" % [r[0], r[1]]).is_equal(r[2])
		assert_float(core.combat_success_chance(raw)).is_equal(core.combat_success_chance(r[2]))


## D21 (GF p.5 MODIFIERS, EPOCH_68_MODIFIER_SUM): Defense, cover, Shielded and AP are ONE sum clamped once.
func test_the_defence_folds_are_one_sum_clamped_once() -> void:
	# Def 2+ in cover vs AP(1): 2 - 1 + 1 = 2+ (the old per-step floor saved on 3+).
	assert_int(clampi(core.combat_save_target(core.combat_covered_defense(2, true), 1), 2, 6)).is_equal(2)
	# Def 3+ Shielded in cover vs AP(2): 3 - 1 - 1 + 2 = 3+ (the old ladder said 4+).
	var d: int = core.combat_covered_defense(core.combat_shielded_defense(3, true), true)
	assert_int(clampi(core.combat_save_target(d, 2), 2, 6)).is_equal(3)


func test_the_save_count_door_gives_the_twins_answer() -> void:
	for r: Array in FACE_ROWS:
		assert_int(core.combat_faces_to_hits(PackedInt64Array(r[0]), r[1])) \
			.override_failure_message("%s at %d+" % [str(r[0]), r[1]]).is_equal(r[2])


func test_the_defence_fold_doors_give_the_twins_answer() -> void:
	for r: Array in FOLD_ROWS:
		assert_that(core.callv(r[0], r[1])).override_failure_message("%s%s" % [r[0], str(r[1])]).is_equal(r[2])


func test_the_effective_attacks_door_gives_the_tables_ratio_answer() -> void:
	for r: Array in EFFECTIVE_ATTACKS_ROWS:
		assert_int(core.combat_effective_attacks(r[0], r[1], r[2])) \
			.override_failure_message("base %d alive %d max %d" % [r[0], r[1], r[2]]).is_equal(r[3])


func test_the_to_hit_doors_give_the_twins_answer() -> void:
	for r: Array in HIT_TARGET_ROWS:
		assert_int(core.combat_modified_hit_target(r[0], r[1])).override_failure_message(str(r)).is_equal(r[2])
	for r: Array in SHOOT_MOD_ROWS:
		assert_int(core.callv("combat_shooting_hit_modifier", r[0])).override_failure_message(str(r[0])).is_equal(r[1])
	for r: Array in MELEE_MOD_ROWS:
		assert_int(core.combat_melee_hit_modifier(r[0], r[1], 0, 0.0, false, 0.0)).override_failure_message(str(r)) \
			.is_equal(r[2])
	for r: Array in THRUST_ROWS:
		assert_int(core.combat_thrust_to_hit(r[0], r[1])).override_failure_message(str(r)).is_equal(r[2])
	# Q2 Thrust charge vs Evasive: 2 - 1 + 1 = 2+ (D21: one sum, clamped once; the old per-step floor said 3+).
	assert_int(core.combat_modified_hit_target(core.combat_thrust_to_hit(2, true),
		core.combat_melee_hit_modifier(true, false, 0, 0.0, false, 0.0))).is_equal(2)


## Pierce (rules 3.6, SHO-14): from EPOCH_73_V36 a weapon carrying the rule ignores the target's positive Defense
## modifiers; below it, and without the rule, nothing changes.
func test_the_pierce_door_gives_the_twins_answer() -> void:
	var gate := AiActRecorder.EPOCH_73_V36
	assert_bool(core.combat_pierce_ignores(PackedStringArray(["Pierce"]), gate)).is_true()
	assert_bool(core.combat_pierce_ignores(PackedStringArray(["Blast(3)", "Pierce"]), gate + 40)).is_true()
	assert_bool(core.combat_pierce_ignores(PackedStringArray(["Pierce"]), gate - 1)).is_false()
	assert_bool(core.combat_pierce_ignores(PackedStringArray(["Piercing Assault"]), gate)).is_false()
	assert_bool(core.combat_pierce_ignores(PackedStringArray(), gate)).is_false()


func test_the_shrouded_reach_door_gives_the_twins_answer() -> void:
	for r: Array in SHROUD_ROWS:
		assert_float(core.combat_shrouded_reach(r[0], r[1], r[2])).override_failure_message(str(r)).is_equal(r[3])


## Snapshot pins (ADR 0005): the AI estimate's answers recorded on origin/main, before the switch.
const PIN_SHOT_DC := 0.5555555555555555
const PIN_SHOT_PLAIN := 5.555555555555555
const PIN_FIGHT_DC := 2.138888888888889
const PIN_FIGHT_PLAIN := 1.9444444444444444
const PIN_BLOCK_4_1 := 0.3333333333333333
const PIN_BLOCK_2_0_BANE := 0.8055555555555556
const PIN_BLOCK_6_2 := 0.16666666666666666
const PIN_FROM_4_0_5 := 0.33333333333333337
const PIN_FROM_3_1_4 := 0.25
const PIN_RAVAGE := 0.6666666666666667
const PIN_IMPACT := 3.2407407407407414
const PIN_CAST_0_0 := 0.5
const PIN_CAST_2_0 := 0.8333333333333334
const PIN_CAST_0_3 := 0.16666666666666666


func test_the_ai_estimate_reads_the_same_numbers_as_before() -> void:
	var dc := {"defense": 4, "tough": 1, "models": 5, "shielded": true, "in_cover": true, "guarded": true,
		"fortified": true, "regeneration": true, "regen_target": 5}
	var plain := {"defense": 5, "tough": 2, "models": 3}
	var shot := {"attacks": 10, "range": 24, "ap": 1}
	var fight := {"attacks": 6, "range": 0, "ap": 2, "bane": true, "rending": true}
	assert_float(AiEv.profile_ev(shot, {"quality": 4}, dc, 12.0, false)).is_equal_approx(PIN_SHOT_DC, 1e-12)
	assert_float(AiEv.profile_ev(shot, {"quality": 3}, plain, 6.0, false)).is_equal_approx(PIN_SHOT_PLAIN, 1e-12)
	assert_float(AiEv.profile_ev(fight, {"quality": 4}, dc, 0.0, false)).is_equal_approx(PIN_FIGHT_DC, 1e-12)
	assert_float(AiEv.profile_ev(fight, {"quality": 5}, plain, 0.0, false)).is_equal_approx(PIN_FIGHT_PLAIN, 1e-12)
	assert_float(AiEv.block_chance(4, 1, false)).is_equal_approx(PIN_BLOCK_4_1, 1e-12)
	assert_float(AiEv.block_chance(2, 0, true)).is_equal_approx(PIN_BLOCK_2_0_BANE, 1e-12)
	assert_float(AiEv.block_chance(6, 2, false)).is_equal_approx(PIN_BLOCK_6_2, 1e-12)
	assert_float(AiEv.block_chance_from(4, 0, true, 5)).is_equal_approx(PIN_FROM_4_0_5, 1e-12)
	assert_float(AiEv.block_chance_from(3, 1, true, 4)).is_equal_approx(PIN_FROM_3_1_4, 1e-12)
	assert_dict(AiEv.versatile_best_mode(4, 4, 0, false)).is_equal({"hit_mod": 0, "ap": 1})
	assert_dict(AiEv.versatile_best_mode(2, 6, 1, true)).is_equal({"hit_mod": 0, "ap": 1})
	assert_dict(AiEv.versatile_best_mode(4, 6, 0, false)).is_equal({"hit_mod": 1, "ap": 0})
	assert_float(AiEv.ravage_ev({"ravage": 2, "models": 3}, dc)).is_equal_approx(PIN_RAVAGE, 1e-12)
	assert_float(AiEv.impact_ev({"models": 5, "impact": 2, "heavy_impact": 1}, dc)).is_equal_approx(PIN_IMPACT, 1e-12)
	assert_float(AiSpell.cast_success_chance(0, 0)).is_equal_approx(PIN_CAST_0_0, 1e-12)
	assert_float(AiSpell.cast_success_chance(2, 0)).is_equal_approx(PIN_CAST_2_0, 1e-12)
	assert_float(AiSpell.cast_success_chance(0, 3)).is_equal_approx(PIN_CAST_0_3, 1e-12)


## Snapshot pins of the to-hit side and the Shrouding reach (origin/main, before the switch).
func test_the_ai_estimate_reads_the_same_to_hit_numbers_as_before() -> void:
	var shot := {"attacks": 10, "range": 24, "ap": 1}
	assert_float(AiEv.profile_ev(shot, {"quality": 4, "artillery": true},
		{"defense": 4, "stealth": true, "evasive": true, "artillery": true}, 12.0, false)).is_equal_approx(1.1111111111111112, 1e-12)
	assert_float(AiEv.profile_ev(shot, {"quality": 3}, {"defense": 5, "evasive": true}, 6.0, false)) \
		.is_equal_approx(4.166666666666667, 1e-12)
	assert_float(AiEv.profile_ev({"attacks": 4, "range": 0, "thrust": true}, {"quality": 4},
		{"defense": 5, "melee_evasion": true}, 3.0, true)).is_equal_approx(1.3333333333333335, 1e-12)
	assert_float(AiEv.profile_ev({"attacks": 4, "range": 0, "thrust": true}, {"quality": 2},
		{"defense": 5, "evasive": true}, 3.0, true)).is_equal_approx(2.2222222222222228, 1e-12)
	var pierce := {"attacks": 6, "range": 24, "ap": 1, "rules": ["Pierce"]}
	var cover := {"defense": 4, "shielded": true, "in_cover": true}
	var epoch := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var at_gate := AiEv.profile_ev(pierce, {"quality": 4}, cover, 12.0, false)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36 - 1
	var below := AiEv.profile_ev(pierce, {"quality": 4}, cover, 12.0, false)
	AiActRecorder.rules_epoch = epoch   # restore before asserting: a failed assert stops the case
	assert_float(at_gate).is_equal_approx(2.0, 1e-12)
	assert_float(below).is_equal_approx(1.0, 1e-12)
	var sh := [{"attacks": 3, "range": 12}]
	assert_float(AiEv.shoot_ev(sh, {"quality": 4}, {"defense": 4, "ranged_shrouding": true}, 8.0)).is_equal(0.0)
	assert_float(AiEv.shoot_ev(sh, {"quality": 4}, {"defense": 4, "ranged_shrouding": true}, 5.0)) \
		.is_equal_approx(0.75, 1e-12)
	assert_float(AiEv.shoot_ev(sh, {"quality": 4}, {"defense": 4}, 8.0)).is_equal_approx(0.75, 1e-12)


## A stand-in core with planted answers: every switched estimate passes the core's number on (red while it still
## computes its own).
class PlantedCore extends RefCounted:
	func combat_success_chance(_target: int) -> float:
		return 0.25

	func ai_block_chance(_defense: int, _ap: int, _bane: bool) -> float:
		return 0.25

	func spell_cast_success_chance(_boost: int, _interference: int, _base_target: Variant) -> float:
		return 0.25

	func combat_save_target(defense: int, ap: int) -> int:
		return defense + ap

	func combat_shielded_defense(defense: int, _shielded: bool) -> int:
		return defense

	func combat_shrouded_reach(_reach_in: float, _penalty_in: float, _floor_in: float) -> float:
		return 0.0

	func combat_ravage_wound_target() -> int:
		return 6

	func combat_shroud_range_penalty_in() -> float:
		return 6.0

	func combat_shroud_floor_in() -> float:
		return 6.0

	func ai_ravage_ev(_att: Dictionary, _def_ctx: Dictionary, _rules_epoch: int) -> float:
		return 1.5

	func ai_shoot_ev(_profiles: Array, _att: Dictionary, _def_ctx: Dictionary, _dist_in: float, _rules_epoch: int) -> float:
		return 0.0


func test_the_estimate_asks_the_rules_core() -> void:
	assert_str(core.get_class()).is_equal("NmlCore")
	AiEv.core = PlantedCore.new()
	assert_float(AiEv.block_chance(4, 0, false)).is_equal(0.25)
	assert_float(AiSpell.cast_success_chance(0, 0)).is_equal(0.25)
	assert_float(AiEv.ravage_ev({"ravage": 1, "models": 6}, {})).is_equal(1.5)
	# A shrouded target the stand-in says no weapon reaches: the estimate counts nothing.
	assert_float(AiEv.shoot_ev([{"attacks": 3, "range": 24}], {"quality": 4}, {"ranged_shrouding": true}, 3.0)).is_equal(0.0)
