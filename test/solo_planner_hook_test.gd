extends GdUnitTestSuite
## Phase-1 step 6: the PLANNER_V0 controller hook. Only the planner preset
## routes _act through AiPlanner; null-AI and NACHTMAHR never enter the hook
## (byte-identical paths), and an adopted plan drives action, destination and
## the "planner" explainability record end to end.

const IN2M := 0.0254


## set_difficulty("planner_v0") stamps the aifix_all statics (SoloController._apply_aifix); without this reset they
## stay on for every later suite in the same gdUnit process (the shard order made that visible as a red Fearless
## test in mor_01_test when a batch shifted the shard layout).
func after_test() -> void:
	OS.unset_environment("NML_AIFIX")
	OS.unset_environment("NML_EVAL_VARIANT")
	AiPlanner.opener_by_finish = false
	AiPlanner.no_end_threat = false
	BattleSim.morale_by_probability = false
	BattleSim.reply_v2 = false
	BattleSim.reply_skip_activated = false
	BattleSim.reply_hold_gate = false


func _unit(pid: int, positions: Array, uid: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4,
		"special_rules": []}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		m.wounds_current = 1
		m.unit = u
		var n := Node3D.new()
		add_child(n)
		n.global_position = p
		m.node = n
		u.models.append(m)
	var opr := OPRApiClient.OPRUnit.new()
	var ow := OPRApiClient.OPRWeapon.new()
	ow.name = "CCW"
	ow.range_value = 0
	ow.attacks = 4
	ow.count = 1
	opr.weapons.append(ow)
	u.source_type = "opr"
	u.source_data = opr
	return u


## AI Taker (P2) 6" from a neutral marker, enemy 30" off: the mission pick is
## the rush; the tree without a marker in Advance+3 reach would close on the
## enemy instead — so tree and planner disagree and the test discriminates.
func _controller() -> SoloController:
	var taker := _unit(2, [Vector3(6.0 * IN2M, 0, 0)], "Taker")
	var enemy := _unit(1, [Vector3(36.0 * IN2M, 0, 0)], "Enemy")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"Taker": taker, "Enemy": enemy}
	army.current_round = 1
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(army, null, null, 1, 2)
	sc.game_rounds = 4
	sc.objectives_provider = func() -> Array: return [Vector3(0, 0, 12.0 * IN2M)]
	sc.objective_owner_of = func(_i: int) -> int: return 0
	return sc


func _kinds(sc: SoloController) -> Array:
	return sc.decision_log.map(func(r: Dictionary) -> String: return str(r.get("kind", "")))


func test_gate_only_opens_for_the_planner_preset() -> void:
	var sc := _controller()
	assert_bool(sc._planner_active()).is_false()   # null-AI
	sc.set_difficulty(2, SoloDifficulty.for_grade("nachtmahr"))
	assert_bool(sc._planner_active()).is_false()   # sharp tree stays the tree
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	assert_bool(sc._planner_active()).is_true()


## Unit pick: with the planner on, the marker-taker beats a far idler for the
## next activation regardless of pool order — no seeded draw, one "planner"
## record. Off-preset (NACHTMAHR) the pick must NOT come from the planner.
func test_planner_picks_which_unit_activates() -> void:
	var sc := _controller()
	var idler := _unit(2, [Vector3(60.0 * IN2M, 0, 60.0 * IN2M)], "Idler")
	sc.army_manager.game_units["Idler"] = idler
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	assert_object(sc._select_ai_unit([idler, taker])).is_same(taker)
	assert_that(_kinds(sc)).contains(["planner"])
	var sc2 := _controller()
	var idler2 := _unit(2, [Vector3(60.0 * IN2M, 0, 60.0 * IN2M)], "Idler")
	sc2.army_manager.game_units["Idler"] = idler2
	sc2.set_difficulty(2, SoloDifficulty.for_grade("nachtmahr"))
	sc2._select_ai_unit([idler2, sc2.army_manager.game_units["Taker"]])
	assert_that(_kinds(sc2)).not_contains(["planner"])


## NML-1073 M5: the act ordinal counts ACTIVATIONS, not planner picks. It used to be bumped inside
## _planner_pick_unit, so the one-unit shortcut (:978, ~20% of table activations) never advanced it
## and every dice/move record of those activations was filed under the PREVIOUS pick's number.
func test_act_ordinal_counts_activations_not_planner_picks() -> void:
	for preset in ["", "nachtmahr", "planner_v0"]:
		var sc := _controller()
		if preset != "":
			sc.set_difficulty(2, SoloDifficulty.for_grade(preset))
		var taker: GameUnit = sc.army_manager.game_units["Taker"]
		assert_int(sc.move_act_seq()).is_equal(0)
		# A ONE-unit pool: returns above the planner block on every preset.
		sc._select_ai_unit([taker])
		assert_int(sc.move_act_seq()) \
			.override_failure_message("one-unit activation did not advance the act ordinal (preset '%s')" % preset) \
			.is_equal(1)


## The ordinal advances ONCE per activation, not once per _select_ai_unit call: peek_next_ai_unit
## caches its draw and activate_next_ai_unit consumes it.
func test_peek_then_activate_bumps_the_ordinal_once() -> void:
	var sc := _controller()
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	assert_object(sc.peek_next_ai_unit()).is_not_null()
	assert_int(sc.move_act_seq()).is_equal(1)
	assert_object(sc.activate_next_ai_unit()).is_not_null()
	assert_int(sc.move_act_seq()) \
		.override_failure_message("peek + activate bumped the act ordinal twice for one activation") \
		.is_equal(1)


## The guard: a planner-PICKED activation is marked as already having its full act line, so it can
## never also get the minimal auto line. A one-unit activation is not marked, so it gets one.
func test_only_unpicked_activations_are_left_for_the_auto_line() -> void:
	var sc := _controller()
	var idler := _unit(2, [Vector3(60.0 * IN2M, 0, 60.0 * IN2M)], "Idler")
	sc.army_manager.game_units["Idler"] = idler
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	# NML_ACT_DUMP is unset in the suite, so begin() returns {} and nothing is marked — that is the
	# byte-identical path. What must hold either way is that the shortcut never claims a line.
	sc._select_ai_unit([taker])
	assert_int(sc._act_line_seq) \
		.override_failure_message("the one-unit shortcut claimed an act line it never wrote") \
		.is_not_equal(sc.move_act_seq())


## NML-1073 M5 (experiment knob). The field default is OFF, but since the maintainer's M5
## promotion (27.08.) the planner_v0 PRESET itself carries the knob on — so this proves the
## shipped shortcut still exists by forcing the bit off explicitly, on top of the preset: a
## one-unit pool then returns above the planner block exactly as the shipped AI does — no
## planner record, no cached intent.
func test_pool1_rollout_is_off_when_explicitly_disabled() -> void:
	var sc := _controller()
	var diff := SoloDifficulty.for_grade("planner_v0")
	diff.pool1_rollout = false
	sc.set_difficulty(2, diff)
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	assert_bool(sc._pool1_rollout_active()).is_false()
	assert_object(sc._select_ai_unit([taker])).is_same(taker)
	assert_that(_kinds(sc)).not_contains(["planner"])
	assert_bool(sc._planner_intent.is_empty()).is_true()


## Knob ON (env seam): the same one-unit pool goes through the rollout pick — planner record written
## and the intent cached, so _solve_planner executes it.
func test_pool1_rollout_routes_the_last_unit_through_the_planner_when_on() -> void:
	OS.set_environment("NML_POOL1_ROLLOUT", "1")
	var sc := _controller()
	OS.set_environment("NML_POOL1_ROLLOUT", "")
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	assert_bool(sc._pool1_rollout_active()).is_true()
	assert_object(sc._select_ai_unit([taker])).is_same(taker)
	assert_that(_kinds(sc)).contains(["planner"])
	assert_bool(sc._planner_intent.is_empty()).is_false()
	assert_object(sc._planner_intent.get("unit", null)).is_same(taker)


## The knob also rides on the difficulty preset, not only on the env seam.
func test_pool1_rollout_can_come_from_the_difficulty_preset() -> void:
	var sc := _controller()
	var diff := SoloDifficulty.for_grade("planner_v0")
	diff.pool1_rollout = true
	sc.set_difficulty(2, diff)
	assert_bool(sc._pool1_rollout_active()).is_true()
	assert_object(sc._select_ai_unit([sc.army_manager.game_units["Taker"]])) \
		.is_same(sc.army_manager.game_units["Taker"])
	assert_that(_kinds(sc)).contains(["planner"])


## THE REGRESSION GUARD. With the knob ON, a planner DECLINE on a one-unit pool must land exactly
## where the shortcut landed — return the unit, no D6 section roll. Falling through would draw
## "deploy_side" and "section_pick" off the seeded _rng, two numbers the shipped path never takes,
## and every later roll in the game would shift.
func test_a_declined_one_unit_pick_takes_no_rng_draw() -> void:
	OS.set_environment("NML_POOL1_ROLLOUT", "1")
	var sc := _controller()
	OS.set_environment("NML_POOL1_ROLLOUT", "")
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	# A unit with no living models has no candidates, so plan_with_rollout returns used=false and
	# _planner_pick_unit hands back null — the decline this guard is about.
	var gone := _unit(2, [Vector3(9.0 * IN2M, 0, 0)], "Gone")
	for m in gone.models:
		(m as ModelInstance).is_alive = false
		(m as ModelInstance).wounds_current = 0
	sc.army_manager.game_units["Gone"] = gone
	assert_object(sc._select_ai_unit([gone])).is_same(gone)
	var tags: Array = sc.decision_log \
		.filter(func(r: Dictionary) -> bool: return str(r.get("kind", "")) == "rng") \
		.map(func(r: Dictionary) -> String: return str(r.get("tag", "")))
	assert_int(tags.size()) \
		.override_failure_message("a declined one-unit pick drew off the seeded stream: %s" % str(tags)) \
		.is_equal(0)
	# Neither of the two selection paths below the planner block may run: the D6 section roll writes a
	# "pick" record, the ALBTRAUM lookahead a "lookahead" one, and its noisy_pick is its own seeded draw.
	assert_that(_kinds(sc)).not_contains(["pick"])
	assert_that(_kinds(sc)) \
		.override_failure_message("a declined one-unit pick fell through into the ALBTRAUM lookahead") \
		.not_contains(["lookahead"])


func test_solve_planner_maps_pick_to_adoption_shape() -> void:
	var sc := _controller()
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	assert_object(sc._select_ai_unit([taker])).is_same(taker)   # the unit pick caches the rollout intent (planner_v0: pool1 rollout)
	var sol := sc._solve_planner(taker)
	assert_bool(sol.get("used", false)).is_true()
	assert_int(int(sol["action"])).is_equal(AiDecision.Action.RUSH)
	assert_int(int(sol["toward"])).is_equal(AiDecision.Toward.OBJECTIVE)
	assert_that(sol["goal"]).is_equal(Vector3(0, 0, 12.0 * IN2M))
	assert_that(_kinds(sc)).contains(["planner"])
	assert_str(sc.plain_reason_for(taker)).contains("rush objective 1")


## P4.D-93 (G3 decision 3): with no cached rollout intent for the unit there is nothing to execute and `_solve_planner` answers {}
## (the decision tree plays the activation); the GDScript 1-ply AiPlanner.plan that used to answer here is gone.
func test_without_a_cached_intent_solve_planner_leaves_the_activation_to_the_tree() -> void:
	var sc := _controller()
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	assert_dict(sc._solve_planner(taker)).is_empty()
	assert_that(_kinds(sc)).not_contains(["planner"])


func test_act_executes_the_planned_rush() -> void:
	var sc := _controller()
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	assert_object(sc._select_ai_unit([taker])).is_same(taker)   # the unit pick caches the rollout intent _act executes
	var report := sc._act(taker)
	assert_int(int(report["action"])).is_equal(AiDecision.Action.RUSH)
	var pos: Vector3 = (taker.models[0] as ModelInstance).node.global_position
	assert_float(pos.distance_to(Vector3(0, 0, 12.0 * IN2M)) / IN2M).is_less(3.5)


## The planner intent is an AI decision record (shown only with the reasoning toggle);
## it leaked into report rule notes, so main printed it as a battle-log line with the toggle OFF.
func test_planner_intent_stays_in_decision_records_not_rule_notes() -> void:
	var sc := _controller()
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	assert_object(sc._select_ai_unit([taker])).is_same(taker)
	var report := sc._act(taker)
	var notes := ""
	for n in report.get("rule_notes", []):
		notes += str((n as Dictionary).get("text", n)) + "\n"
	assert_bool(notes.contains("win ") or notes.contains("round played out")) \
		.override_failure_message("planner decision line leaked into rule notes: %s" % notes) \
		.is_false()
	assert_that(_kinds(sc)).contains(["planner"])


func test_tree_paths_stay_planner_free() -> void:
	for preset in ["", "nachtmahr"]:
		var sc := _controller()
		if preset != "":
			sc.set_difficulty(2, SoloDifficulty.for_grade(preset))
		sc._act(sc.army_manager.game_units["Taker"])
		assert_that(_kinds(sc)).not_contains(["planner"])


## R3: the rollout intent decided at the unit pick is EXECUTED, not re-derived.
## Last-round gunline fixture (the R2 discriminator through the controller):
## the pick opens with the bait and keeps the striker back; _solve_planner
## consumes exactly that intent (the "kept back" suffix only exists on rollout
## intents). A mismatched unit has no intent to execute and falls to the tree ({}).
func test_rollout_intent_is_executed_not_rederived() -> void:
	var gunner := _unit(1, [Vector3.ZERO, Vector3(1.0 * IN2M, 0, 0), Vector3(2.0 * IN2M, 0, 0)], "Gunner")
	(gunner.source_data as OPRApiClient.OPRUnit).weapons[0].range_value = 36
	(gunner.source_data as OPRApiClient.OPRUnit).weapons[0].attacks = 12
	var striker := _unit(2, [Vector3(42.0 * IN2M, 0, 0), Vector3(43.0 * IN2M, 0, 0),
		Vector3(44.0 * IN2M, 0, 0), Vector3(45.0 * IN2M, 0, 0)], "Striker")
	var screamer := _unit(2, [Vector3(60.0 * IN2M, 0, 30.0 * IN2M)], "Screamer")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"Gunner": gunner, "Striker": striker, "Screamer": screamer}
	army.current_round = 4
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(army, null, null, 1, 2)
	sc.game_rounds = 4
	sc.round_provider = func() -> int: return 4   # last round — R6's horizon must clamp here
	sc.objectives_provider = func() -> Array: return [Vector3(30.0 * IN2M, 0, 0)]
	sc.objective_owner_of = func(_i: int) -> int: return 0
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var picked := sc._select_ai_unit([striker, screamer])
	var expected_why := str(sc._planner_intent.get("why", ""))
	assert_str(expected_why).is_not_empty()
	var sol := sc._solve_planner(picked)
	assert_bool(sol.get("used", false)).is_true()
	assert_str(str(sol["why"])).is_equal(expected_why)
	# cache consumed: a second solve for another unit has no intent to execute and falls to the tree ({}, P4.D-93)
	var other: GameUnit = striker if picked == screamer else screamer
	assert_dict(sc._solve_planner(other)).is_empty()


## The core search seam runs directly and deduplicates decline warnings to once per reason per game.
func test_core_search_runs_and_warns_once_per_decline_reason() -> void:
	var sc := _controller()
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	assert_object(sc._select_ai_unit([taker])).is_same(taker)
	assert_int(sc._core_calls).is_equal(1)
	sc._core_warn_once("NetPlayout")
	sc._core_warn_once("NetPlayout")
	sc._core_warn_once("FittedEval")
	assert_int(sc._core_declines.size()).is_equal(2)


## The core search answer carries every key `_solve_planner` and the decision log consume.
func test_planner_pick_keeps_its_dictionary_shape() -> void:
	var sc := _controller()
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var state := BattleSim.capture(sc.army_manager, sc.objectives_provider,
		sc.objective_owner_of, 1, 4)
	var pick := sc._core_plan(state, 2)
	for k in ["used", "unit_key", "action", "intent", "expectation", "runner_up",
			"waits", "rolled_units"]:
		assert_bool(pick.has(k)).override_failure_message("pick is missing " + k).is_true()
	assert_str(str(pick["intent"])).contains("round played out")


## G4-T7: the adoption re-gate measures an adopted CHARGE against the unit's CHARGE band. A Royal Legion
## unit has charge 14" but rush 12"; the planner adopted a charge from a 12-14" gap and the re-gate, which
## was handed the rush band, threw it out ("out of charge band") and rushed instead.
func _regate_scene(epoch: int) -> Dictionary:
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var sc := _controller()
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	var enemy: GameUnit = sc.army_manager.game_units["Enemy"]
	taker.unit_properties["game_system"] = "aof"
	taker.unit_properties["faction_folder"] = "mummified_undead"
	taker.unit_properties["special_rules"] = ["Royal Legion"]
	(taker.models[0] as ModelInstance).node.global_position = Vector3.ZERO
	(enemy.models[0] as ModelInstance).node.global_position = Vector3(15.0 * IN2M, 0, 0)
	sc._planner_intent = {"unit": taker, "round": sc._current_round(), "target": enemy,   # a VALID cached intent (it used to be
		"action": {"kind": AiDecision.Action.CHARGE}, "expectation": {"before": 0.4, "after": 0.5},   # ignored: round 1 != 0)
		"why": "adopted charge"}
	var bands: Dictionary = SoloController.move_bands_for_unit(taker, null)
	var gap: float = CoreActivation.melee_gap_in(taker, enemy)
	var report := sc._act(taker)
	AiActRecorder.rules_epoch = epoch0
	return {"report": report, "bands": bands, "gap": gap}


func test_an_adopted_charge_inside_the_charge_band_but_beyond_rush_is_not_regated_at_epoch_73() -> void:
	var r := _regate_scene(AiActRecorder.EPOCH_73_V36)
	assert_float(float(r["bands"]["charge"])).is_equal(14.0)   # the live bands: charge 14 > rush 12
	assert_float(float(r["bands"]["rush"])).is_equal(12.0)
	assert_float(float(r["gap"])).is_greater(12.0)
	assert_float(float(r["gap"])).is_less(14.0)
	assert_int(int((r["report"] as Dictionary)["action"])).is_equal(AiDecision.Action.CHARGE)


## Below 73 the re-gate keeps the rush band, so the same adopted charge is still thrown out (byte-identical).
func test_an_adopted_charge_beyond_rush_is_still_regated_below_epoch_73() -> void:
	var r := _regate_scene(AiActRecorder.EPOCH_73_V36 - 1)
	assert_int(int((r["report"] as Dictionary)["action"])).is_equal(AiDecision.Action.RUSH)


## The nearer enemy has acted. The official key passes it for Enemy, but a cached plan can
## still pick that nearer unit or a different fresh one. Neither inherits Enemy's explanation.
func _planned_move(target_id: String, verb: int) -> Dictionary:
	var sc := _controller()
	sc.round_provider = func() -> int: return 1
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	var near := _unit(1, [Vector3(22.0 * IN2M, 0, 0)], "Near")
	near.is_activated = true
	sc.army_manager.game_units["Near"] = near
	sc.army_manager.game_units["Other"] = _unit(1, [Vector3(44.0 * IN2M, 0, 0)], "Other")
	assert_object(sc.nearest_human_unit(taker)).is_same(sc.army_manager.game_units["Enemy"])
	assert_bool(sc.last_target_passed_activated).is_true()
	var target: GameUnit = sc.army_manager.game_units[target_id]
	assert_object(sc.peek_next_ai_unit()).is_same(taker)
	sc._planner_intent = {"unit": taker, "round": sc.army_manager.current_round, "target": target,
		"action": {"kind": verb}, "expectation": {"before": 0.4, "after": 0.5}, "why": "cached move"}
	assert_object(sc.activate_next_ai_unit()).is_same(taker)
	var report := sc.last_report
	assert_object(report["target"]).is_same(target)
	assert_int(int(report["action"])).is_equal(verb)
	return report


func test_planner_retarget_drops_the_first_targets_turn_reason() -> void:
	for id in ["Near", "Other"]:
		var report := _planned_move(id, AiDecision.Action.ADVANCE)
		assert_bool(report["target_acts_soon"]).override_failure_message(id).is_false()


func test_only_a_move_toward_the_ranked_fresh_enemy_keeps_its_turn_reason() -> void:
	var enemy := _planned_move("Enemy", AiDecision.Action.ADVANCE)
	assert_bool(enemy["target_acts_soon"]).is_true()
	var marker := _planned_move("Enemy", AiDecision.Action.RUSH)
	assert_bool(marker["to_objective"]).is_true()
	assert_bool(marker["target_acts_soon"]).is_false()


## The table drops a marker it cannot reach in the last round, and the search may walk there all the same:
## the move line names that marker, not the enemy.
func test_the_move_line_names_the_marker_the_plan_walks_to() -> void:
	var sc := _controller()
	sc.army_manager.current_round = 4
	sc.round_provider = func() -> int: return 4
	sc.objectives_provider = func() -> Array: return [Vector3(0, 0, 30.0 * IN2M), Vector3(0, 0, -40.0 * IN2M)]
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var taker: GameUnit = sc.army_manager.game_units["Taker"]
	sc._planner_intent = {"unit": taker, "round": sc._current_round(), "target": sc.army_manager.game_units["Enemy"],
		"action": {"kind": AiDecision.Action.RUSH, "dest": Vector3(0, 0, -40.0 * IN2M)},
		"expectation": {"before": 0.4, "after": 0.5}, "why": "cached move"}
	var report := sc._act(taker)
	assert_int(int(report["action"])).is_equal(AiDecision.Action.RUSH)
	assert_bool(report["to_objective"]).is_false()
	assert_str(ActIntent.goal_label(report, "Enemy")).is_equal("objective 2")
