extends GdUnitTestSuite
## Dead-parameter fold — TABLE half (the GDScript twin of core PR #1006). The
## registry params the core already reads must reach the table folds: Counter
## (strikes_first, impact_reduction_per_model), Artillery
## (shooter_hit_bonus, target_hit_penalty), Indirect (ignores_los,
## hold_and_shoot). Every fold's fallback equals the old hard-coded constant
## and every shipped book entry prints exactly that constant — a real-book
## replay is byte-identical; only a deviating fixture entry moves the fold
## (the RED/GREEN pairs below).

const IN2M := 0.0254


func _unit_with(rules: Array, system: String, faction: String, id: String = "T", n: int = 3,
		pid: int = 2) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = id
	u.unit_properties = {"player_id": pid, "name": id, "quality": 4, "defense": 4,
		"special_rules": rules, "game_system": system, "faction_folder": faction}
	var od := OPRApiClient.OPRUnit.new()
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Cannon"
	w.range_value = 24
	w.attacks = 2
	od.weapons = [w] as Array[OPRApiClient.OPRWeapon]
	u.source_type = "opr"
	u.source_data = od
	for i in range(n):
		var m: ModelInstance = ModelInstance.new()
		m.unit = u
		m.is_alive = true
		m.node = auto_free(Node3D.new())
		add_child(m.node)
		m.node.global_position = Vector3(float(i) * IN2M, 0, 0)
		u.models.append(m)
	return u


func _weapon(rng: int, rules: Array) -> OPRApiClient.OPRWeapon:
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "W%d" % rng
	w.range_value = rng
	w.attacks = 2
	w.count = 1
	for r in rules:
		w.special_rules.append(str(r))
	return w


func _inject(system: String, name: String, primitive: String, params: Dictionary) -> void:
	# The rules_registry_test fixture shape: a cache override, reset before
	# and after (statics leak across gdUnit tests).
	RulesRegistry.reset_cache()
	RulesRegistry._cache[system] = {"factions": {"testfac": {name: {
		"primitive": primitive, "rated": false, "book_version": "3.5.3",
		"params": params}}}, "common": {}}


func test_counter_impact_reduction_param_scales_the_counter_models() -> void:
	# GF/AoF v3.5.1 p.13: "-1 total Impact rolls per model with Counter" — the
	# per-model magnitude is the entry's param. A fixture saying 2 must scale 3
	# alive Counter models to 6; on main the constant 1 wins (3) — RED.
	_inject("gf", "Counter", "Counter", {"strikes_first": true, "impact_reduction_per_model": 2})
	var u := _unit_with(["Counter"], "gf", "testfac")
	assert_int(SoloController.counter_models_of(u)) \
		.override_failure_message("3 alive Counter models at per-model 2 must scale to 6") \
		.is_equal(6)
	RulesRegistry.reset_cache()


func test_counter_models_replay_the_old_count_without_a_param() -> void:
	# No entry (or the shipped 1): the recorded count replays byte-identically.
	RulesRegistry.reset_cache()
	var u := _unit_with(["Counter"], "gf", "testfac")
	assert_int(SoloController.counter_models_of(u)).is_equal(3)
	RulesRegistry.reset_cache()


func test_counter_strikes_first_param_gates_the_strike_first_slot() -> void:
	# The strike-first gate reads the entry (core twin: strikes_first.unwrap_or(true)):
	# the default true keeps the recorded order, a false opts the unit out.
	# Rules 3.5 leg: below EPOCH_73_V36 the entry param alone gates the slot; from 73 the
	# strike-back policy joins it (test/v36/mel_05e_test.gd).
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	RulesRegistry.reset_cache()
	var on := _unit_with(["Counter"], "gf", "testfac")
	var on_first: bool = SoloController.counter_strikes_first(on)
	_inject("gf", "Counter", "Counter", {"strikes_first": false, "impact_reduction_per_model": 1})
	var off := _unit_with(["Counter"], "gf", "testfac")
	var off_first: bool = SoloController.counter_strikes_first(off)
	RulesRegistry.reset_cache()
	AiActRecorder.rules_epoch = epoch0   # restore before asserting: a failed assert stops the case
	assert_bool(on_first) \
		.override_failure_message("no param: the recorded strike-first order stands").is_true()
	assert_bool(off_first) \
		.override_failure_message("the entry opted Counter out of the strike-first slot").is_false()


func test_indirect_hold_and_shoot_param_gates_the_overlay() -> void:
	# The hold-and-shoot overlay's Indirect trigger reads the entry (core twin:
	# hold_and_shoot.unwrap_or(true)): the default fires, a false leaves the unit
	# free to manoeuvre (Relentless keeps its own name-driven trigger).
	_inject("gf", "Indirect", "Indirect", {"ignores_los": true, "hold_and_shoot": false, "moved_hit_penalty": 1})
	var u := _unit_with(["Indirect"], "gf", "testfac")
	var weapons := [_weapon(24, ["Indirect"])]
	var choice := AiDecision.Action.ADVANCE
	assert_str(CoreActivation.solo_hold_instruction(u, weapons, 24, 18, choice, false).rule) \
		.override_failure_message("hold_and_shoot = false must not force the overlay").is_equal("")
	# No unit read (the pre-wave-5 contract): the recorded overlay fires.
	assert_str(CoreActivation.solo_hold_instruction(null, weapons, 24, 18, choice, false).rule) \
		.override_failure_message("no param: the recorded Indirect overlay").is_equal("Indirect")
	RulesRegistry.reset_cache()


## Feed the same Advance into the live Solo instruction each time. Stop at intent dispatch
## so that repeated comparisons keep the same board. A later plan may still replace Hold.
class HoldProbe extends SoloController:
	var plan := false

	func _ai_mission_overlay(_unit: GameUnit, _target: GameUnit, _dec: Dictionary, _ctx: Dictionary,
			_action: int, _shoot: bool, _why: String, _has_obj: bool, _pos: Vector3, _dist: float,
			_advance: float, _rush: float, _reach: float, _enemy: float, _centre: Vector3,
			_diff: SoloDifficulty, _worth: bool) -> Dictionary:
		return {"action": AiDecision.Action.ADVANCE, "shoot": false, "why": "mission"}

	func _planner_active() -> bool:
		return plan

	func _solve_planner(_unit: GameUnit) -> Dictionary:
		return {"used": true, "action": AiDecision.Action.ADVANCE, "shoot": false,
			"toward": AiDecision.Toward.ENEMY, "why": "replacement"}

	func execute_intent(intent: Dictionary, _report: Dictionary) -> Dictionary:
		return intent


func test_solo_hold_instruction_matches_the_action_before_the_planner() -> void:
	var unit := _unit_with([], "gf", "testfac", "Shooter", 1)
	var enemy := _unit_with([], "gf", "testfac", "Target", 1, 1)
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {unit.unit_id: unit, enemy.unit_id: enemy}
	army.current_round = 1
	var sc: HoldProbe = auto_free(HoldProbe.new())
	add_child(sc)
	sc.setup(army, null, null, 1, 2)
	var core := CoreActivation.rules_core()
	# Weapons in source order, distance in inches, Indirect parameter, first trigger.
	var indirect := _weapon(24, ["Indirect"])
	var relentless := _weapon(24, ["Relentless"])
	for row in [
		[[indirect], 18, true, "Indirect"],
		[[indirect], 25, true, ""],
		[[_weapon(0, ["Relentless"])], 18, true, ""],
		[[indirect, relentless], 18, true, "Indirect"],
		[[relentless, indirect], 18, true, "Relentless"],
		[[_weapon(24, ["Indirect", "Relentless"])], 18, false, "Relentless"],
		[[indirect], 18, false, ""],
		[[_weapon(24, ["Relentless Mark"])], 18, true, ""],
		[[_weapon(24, ["Relentless (spell)", "Indirect"])], 18, true, "Relentless"],
		[[_weapon(24, ["Indirect", "Relentless"])], 18, true, "Indirect"],
		[[_weapon(24, ["Indirect Mark", "Relentless Aura"])], 18, true, ""],
		# The live instruction checks unit reach, even when only the other weapon can reach.
		[[_weapon(30, []), relentless], 26, true, "Relentless"],
		[[_weapon(30, []), indirect], 26, true, "Indirect"],
	]:
		_inject("gf", "Indirect", "Indirect", {"hold_and_shoot": row[2]})
		unit.source_data.weapons.assign(row[0])
		enemy.models[0].node.global_position.x = row[1] * IN2M
		var live := sc._act(unit)
		var rule: String = row[3]
		var expected := AiDecision.Action.ADVANCE if rule.is_empty() else AiDecision.Action.HOLD
		assert_int(live.action).is_equal(expected)
		assert_bool(live.shoot).is_equal(not rule.is_empty())
		assert_str(live.why).is_equal("mission" if rule.is_empty() else rule + " hold-and-shoot overlay")
		var enabled := bool(RulesRegistry.unit_param(unit, "Indirect", "hold_and_shoot", true))
		var answer: Dictionary = core.solo_hold_instruction(unit.source_data.weapons,
			int(live.shoot_range_in), live.enemy_dist_in, enabled, AiDecision.Action.ADVANCE, false)
		assert_str(answer.rule).is_equal(rule)
		assert_int(answer.action).is_equal(live.action)
		assert_bool(answer.shoot).is_equal(live.shoot)
	sc.plan = true
	var replaced := sc._act(unit)
	RulesRegistry.reset_cache()
	assert_int(replaced.action).is_equal(AiDecision.Action.ADVANCE)
	assert_bool(replaced.shoot).is_false()
	assert_str(replaced.why).is_equal("replacement")
