extends GdUnitTestSuite

const ActRecheck := preload("res://tools/act_recheck.gd")   ## NML-1073 M3-0b
const NodeRecheck := preload("res://tools/plain_state_replay.gd")   ## NML-1073 M3-0c
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
## NML-1073 M2-0a: AiActRecorder (scripts/solo/act_recorder.gd) captures every
## planner ACTIVATION — the full input the search read (state, charge-illegal
## matrix, statics) plus the pick it returned — as one JSON line, preceded by
## a one-time header line (per-unit profiles, terrain, search knobs). Same
## contract shape as the existing per-node dump (ai_planner.gd NML_NODE_DUMP),
## just per-activation instead of per-node. NML_ACT_DUMP unset never touches
## disk (begin() returns {} on the cached env check) — not re-asserted here,
## the existing NML_NODE_DUMP recorder already covers that pattern.

const IN2M := 0.0254
const _DUMP_DIR := "user://act_recorder_test_tmp"

var _epoch0: int


func _armed(pid: int, positions: Array, uid: String) -> GameUnit:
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


func _state() -> Dictionary:
	var a := _armed(1, [Vector3.ZERO], "A")
	var b := _armed(2, [Vector3(6.0 * IN2M, 0, 0)], "B")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"A": a, "B": b}
	var state := BattleSim.capture(army, func() -> Array: return [],
		func(_i: int) -> int: return 0, 1, 3)
	state["charge_illegal"] = func(_at: GameUnit, _vt: GameUnit, _gap: float,
		_ca: Vector3, _cb: Vector3) -> bool: return false
	return state


func before_test() -> void:
	DirAccess.make_dir_recursive_absolute(_DUMP_DIR)
	OS.set_environment("NML_ACT_DUMP", ProjectSettings.globalize_path(_DUMP_DIR))
	# AiActRecorder's env check + open stream are cached STATIC state (by
	# design — the real game opens the file once per process) — reset it per
	# test so two test_ functions in this suite do not share one header/stream.
	AiActRecorder._checked = false
	AiActRecorder._stream = null
	AiActRecorder._header_written = false
	AiActRecorder._count = 0
	AiActRecorder.spawn_profile_resolver = Callable()
	_epoch0 = AiActRecorder.rules_epoch   # statics leak across gdUnit tests — restored in after_test
	AiActRecorder.rules_epoch = AiActRecorder.SPAWN_PROFILES_EPOCH
	AiPlanner.trace = {}
	# F12: a test that failed mid-way must not leave a redirected registry path
	# or a poisoned map cache behind for the next test in this suite.
	RulesRegistry.map_path_override.clear()
	RulesRegistry.reset_cache()


func after_test() -> void:
	# NML-1073 M2-0b: close the stream AND the planner's statics now. The
	# fixture's state carries a charge_illegal LAMBDA bound to this suite;
	# plan_with_rollout parks the winning leaf (that same state) in
	# AiPlanner._last_leaf_state, and a lambda still sitting in a script static
	# when the process tears down is freed after its script instance is gone —
	# the measured "corrupted size vs. prev_size in fastbins" (exit 134) that
	# turned CI red AFTER a fully green suite.
	AiActRecorder.close()
	AiActRecorder.rules_epoch = _epoch0
	OS.set_environment("NML_ACT_DUMP", "")
	var d := DirAccess.open(_DUMP_DIR)
	if d != null:
		for f in d.get_files():
			d.remove(f)
	DirAccess.remove_absolute(_DUMP_DIR)


## NML-1073 M5: auto() writes ONE minimal line for an activation the planner never picked, and
## it carries the activation ordinal so the dice tap's "act" field resolves to a real line.
func test_auto_writes_a_minimal_line_for_an_unpicked_activation() -> void:
	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	var pending := AiActRecorder.begin(state, 1, pool, Callable())
	AiActRecorder.finish(pending, {"used": true, "unit_key": "A",
		"action": {"unit": "A", "kind": AiDecision.Action.HOLD}})
	AiActRecorder.auto(2, 1, 2, "B", AiDecision.Action.RUSH)

	var lines := _dump_lines()
	assert_int(lines.size()).is_equal(3)   # header + act + auto
	var auto_line: Dictionary = JSON.parse_string(lines[2])
	assert_str(str(auto_line["kind"])).is_equal("auto")
	assert_int(int(auto_line["act"])).is_equal(2)
	assert_int(int(auto_line["round"])).is_equal(1)
	assert_int(int(auto_line["player"])).is_equal(2)
	assert_str(str(auto_line["unit"])).is_equal("B")
	assert_int(int(auto_line["action"])).is_equal(AiDecision.Action.RUSH)
	# MINIMAL means minimal: no state, no trace — that is the whole point of the line.
	assert_bool(auto_line.has("state")).is_false()
	assert_bool(auto_line.has("trace")).is_false()


## Line 1 must stay the header, so an auto line before any planner pick is dropped rather than
## written as the first line of the file.
func test_auto_no_ops_before_the_header_exists() -> void:
	AiActRecorder.auto(1, 1, 1, "A", AiDecision.Action.HOLD)
	assert_int(_dump_lines().size()).is_equal(0)


## NML-1152 B14 step 1 (Bounding): the traced d3 roll fires INSIDE _act(), after the pick's
## own act line already flushed — so it lands as its OWN "traced" line, joined onto that act
## by ordinal, never rewriting the line finish() already wrote.
func test_traced_writes_a_joined_bounding_line_after_the_act_line() -> void:
	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	var pending := AiActRecorder.begin(state, 1, pool, Callable())
	AiActRecorder.finish(pending, {"used": true, "unit_key": "A",
		"action": {"unit": "A", "kind": AiDecision.Action.ADVANCE}})
	AiActRecorder.traced(1, "bounding_d3", [2], 1, 3.0)

	var lines := _dump_lines()
	assert_int(lines.size()).is_equal(3)   # header + act + traced
	var traced_line: Dictionary = JSON.parse_string(lines[2])
	assert_str(str(traced_line["kind"])).is_equal("traced")
	assert_int(int(traced_line["act"])).is_equal(1)
	assert_str(str(traced_line["tag"])).is_equal("bounding_d3")
	assert_array(traced_line["faces"]).is_equal([2.0])   # JSON.parse_string reads every number as float
	assert_int(int(traced_line["plus"])).is_equal(1)
	assert_float(float(traced_line["bonus_in"])).is_equal_approx(3.0, 0.001)


## The members' start rolls of one activation go in all or not at all: one bearer alone on record would replay the other without his.
func test_the_bearers_start_rolls_are_recorded_all_or_not_at_all(room: int, rows: int, test_parameters := [[2, 2], [1, 0]]) -> void:
	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	var pending := AiActRecorder.begin(state, 1, pool, Callable())
	AiActRecorder.finish(pending, {"used": true, "unit_key": "A",
		"action": {"unit": "A", "kind": AiDecision.Action.ADVANCE}})
	var limit := AiActRecorder._max
	AiActRecorder._max = AiActRecorder._count + room
	AiActRecorder.traced_rolls(1, {"A": 2, "H": 1})
	AiActRecorder._max = limit
	assert_int(_dump_lines().size()).is_equal(2 + rows)   # header + act + the rolls


## The members set down by Teleport or Ethereal go in all or not at all, for the same reason.
func test_the_placed_members_are_recorded_all_or_not_at_all(room: int, keys: Array, test_parameters := [[2, ["A", "H"]], [1, []]]) -> void:
	AiActRecorder.active()
	AiActRecorder._header_written = true
	var limit := AiActRecorder._max
	AiActRecorder._max = AiActRecorder._count + room
	AiActRecorder.placed_members(7, ["A", "H"])
	AiActRecorder._max = limit
	var rows := _dump_lines().map(func(l: String) -> Dictionary: return JSON.parse_string(l))
	assert_array(rows.map(func(r: Dictionary) -> String: return r.unit)).is_equal(keys)
	for r: Dictionary in rows:
		assert_array([r.kind, int(r.act), r.tag]).is_equal(["traced", 7, "placed"])


## No-op under the same guards as auto(): unset seam, cap hit, or no header yet.
func test_traced_no_ops_before_the_header_exists() -> void:
	AiActRecorder.traced(1, "bounding_d3", [2], 1, 3.0)
	assert_int(_dump_lines().size()).is_equal(0)


## F-HOLD-ADV (rules 3.6, EPOCH_73_V36, lead ruling D7): the act line carries the planner's PICK, flushed before the
## activation runs; the table's own gates may turn it into another verb (aof_1000_net_001 act 33: a planned Hold became
## an Advance to walk into range). The EXECUTED verb is a `kind:"verb"` line of its own, joined by `act`.
## LIVE PATH: a real SoloController runs _act on a real Cumbersome unit whose adopted plan is a Rush; the table cuts a
## Cumbersome unit's move to Hold (rules 3.6, SHO-16), so the verb that ran (HOLD) is not the verb that was picked (RUSH).
func _verb_lines() -> Array:
	return _dump_lines().map(func(l: Variant) -> Variant: return JSON.parse_string(str(l))) \
		.filter(func(d: Variant) -> bool: return d is Dictionary and str((d as Dictionary).get("kind", "")) == "verb")


func _volley_lines() -> Array:
	return _dump_lines().map(func(l: Variant) -> Variant: return JSON.parse_string(str(l))) \
		.filter(func(d: Variant) -> bool: return d is Dictionary and str((d as Dictionary).get("kind", "")) == "volley")


## `_solve_planner` stamps the planner's per-preset STATICS (SoloController._apply_aifix and friends) and they outlive the
## test: a later suite in the same process (battle_sim_resolve_test in CI shard 8) then reads the aifix morale and reply
## laws. The values are saved before the activation and put back after it.
func _planner_statics() -> Array:
	return [AiPlanner.opener_by_finish, AiPlanner.no_end_threat, AiPlanner.brain_knobs, AiPlanner.leaf_opener,
		AiPlanner.brain_breadth, AiPlanner.points_strength, AiPlanner.table_fidelity, AiPlanner.playout_search,
		BattleSim.morale_by_probability, BattleSim.reply_v2, BattleSim.reply_skip_activated, BattleSim.reply_hold_gate,
		BattleSim.hero_fold]


func _restore_planner_statics(v: Array) -> void:
	AiPlanner.opener_by_finish = v[0]
	AiPlanner.no_end_threat = v[1]
	AiPlanner.brain_knobs = v[2]
	AiPlanner.leaf_opener = v[3]
	AiPlanner.brain_breadth = v[4]
	AiPlanner.points_strength = v[5]
	AiPlanner.table_fidelity = v[6]
	AiPlanner.playout_search = v[7]
	BattleSim.morale_by_probability = v[8]
	BattleSim.reply_v2 = v[9]
	BattleSim.reply_skip_activated = v[10]
	BattleSim.reply_hold_gate = v[11]
	BattleSim.hero_fold = v[12]


## The act line for unit B (player 2, Cumbersome) planned as `planned_kind`, then B's real activation (_act).
func _activate_planned(planned_kind: int, epoch: int, shot_range: int = 0) -> int:
	AiActRecorder.rules_epoch = epoch
	RulesRegistry.reset_cache()
	var a := _armed(1, [Vector3.ZERO], "A")
	var b := _armed(2, [Vector3(14.0 * IN2M, 0, 0)], "B")
	if shot_range > 0:
		((b.source_data as OPRApiClient.OPRUnit).weapons[0] as OPRApiClient.OPRWeapon).range_value = shot_range
	b.unit_properties.merge({"special_rules": ["Cumbersome"], "game_system": "gf", "faction_folder": "some_book"}, true)
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"A": a, "B": b}
	army.current_round = 1
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 3)
	var pick := {"used": true, "unit_key": "B", "action": {"unit": "B", "kind": planned_kind}}
	AiActRecorder.finish(AiActRecorder.begin(state, 2, [b], Callable()), pick)
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	solo.difficulty_by_slot[2] = SoloDifficulty.for_grade("planner_v0_herofold")
	solo._planner_intent = {"unit": b, "round": solo._current_round(), "action": pick["action"], "target": a, "why": "test pick",
		"expectation": {"before": 0.5, "after": 0.5}}
	var saved := _planner_statics()
	solo._act(b)
	_restore_planner_statics(saved)
	return solo.move_act_seq()


func test_a_planned_rush_the_table_cuts_to_hold_writes_the_executed_verb() -> void:
	var act := _activate_planned(AiDecision.Action.RUSH, AiActRecorder.EPOCH_73_V36)
	var lines := _verb_lines()
	assert_int(lines.size()).override_failure_message("one verb line: %s" % str(_dump_lines())).is_equal(1)
	if lines.is_empty():
		return
	var v := lines[0] as Dictionary
	assert_int(int(v["act"])).is_equal(act)
	assert_int(int(v["verb"])).is_equal(AiDecision.Action.HOLD)
	assert_int(int(v["planned"])).is_equal(AiDecision.Action.RUSH)
	assert_bool(v.has("shoot")).is_false()   # no ranged weapon: the Hold shot nothing, so no target is named


func test_executed_volley_records_every_target_the_volley_fired_at() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	AiActRecorder.finish(AiActRecorder.begin(state, 1, pool, Callable()),
		{"used": true, "unit_key": "A", "action": {"unit": "A", "kind": AiDecision.Action.HOLD}})
	AiActRecorder.executed_volley(4, ["A", "B", "A"])
	var lines := _volley_lines()
	assert_int(lines.size()).override_failure_message("one volley line: %s" % str(_dump_lines())).is_equal(1)
	if lines.is_empty():
		return
	var v := lines[0] as Dictionary
	assert_int(int(v["act"])).is_equal(4)
	assert_array(v["targets"]).is_equal(["A", "B"])   # all aimed groups, each once


## A retargeted Rush: the planner picks Far (out of range) and the table turns the Rush into a Hold, which retargets
## the volley to Near. The `volley` line must name Near, not the planner's Far (red on the old writer).
func test_a_retargeted_rush_records_the_unit_the_volley_really_shot() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	E2EBoot.arm_harness_mode()
	var root_before := E2EBoot.root_children(get_tree())
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = runner.scene()
	await runner.simulate_frames(4)
	SoloHarness.start(main, [1, 2], 1)
	main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	main.opr_army_manager.current_round = 1
	SoloHarness.instant(main)
	var sc: SoloController = main.solo_controller
	sc.difficulty_by_slot[2] = SoloDifficulty.for_grade("planner_v0_herofold")
	var far := ParityTable._make_unit(main, SIDE.merged({"player": 1, "name": "Far", "models": 1, "x_in": 60.0}, true), RIFLE)
	var near := ParityTable._make_unit(main, SIDE.merged({"player": 1, "name": "Near", "models": 1, "x_in": 8.0}, true), RIFLE)
	var b := ParityTable._make_unit(main, SIDE.merged({"player": 2, "name": "B", "models": 1, "x_in": 0.0,
		"rules": ["Cumbersome"]}, true), RIFLE)
	var state := BattleSim.capture(main.opr_army_manager, func() -> Array: return [],
		func(_i: int) -> int: return 2, 1, 3)
	var pick := {"used": true, "unit_key": "B", "action": {"unit": "B", "kind": AiDecision.Action.RUSH}}
	AiActRecorder.finish(AiActRecorder.begin(state, 2, [b], Callable()), pick)
	sc._planner_intent = {"unit": b, "round": sc._current_round(), "action": pick["action"], "target": far,
		"why": "test pick", "expectation": {"before": 0.5, "after": 0.5}}
	var saved := _planner_statics()
	var report: Dictionary = sc._act(b)
	_restore_planner_statics(saved)
	assert_int(int(report.get("action", -1))).override_failure_message("not a Hold: %s" % str(report)).is_equal(AiDecision.Action.HOLD)
	assert_bool(bool(report.get("can_shoot", false))).is_true()
	main.seed_tray_rng(3)
	main._solo_core_ai_h = CoreActivation.capture(main)
	await main._run_ai_shooting(report)
	CoreActivation.reset_all(main)
	var lines := _volley_lines()
	assert_int(lines.size()).override_failure_message("one volley line: %s" % str(_dump_lines())).is_equal(1)
	if not lines.is_empty():
		assert_array((lines[0] as Dictionary)["targets"]).is_equal([near.unit_id])
	E2EBoot.free_stray_root_nodes(get_tree(), root_before)


func test_a_pick_the_table_plays_as_planned_writes_no_verb_line() -> void:
	_activate_planned(AiDecision.Action.HOLD, AiActRecorder.EPOCH_73_V36)
	assert_array(_verb_lines()).is_empty()


func test_the_executed_verb_line_is_written_from_epoch_73_only() -> void:
	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	AiActRecorder.finish(AiActRecorder.begin(state, 1, pool, Callable()),
		{"used": true, "unit_key": "A", "action": {"unit": "A", "kind": AiDecision.Action.HOLD}})
	var rec: GDScript = AiActRecorder
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	if rec.has_method("executed_verb"):
		rec.call("executed_verb", 1, AiDecision.Action.ADVANCE, AiDecision.Action.HOLD)
	assert_array(_verb_lines()).is_empty()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	if rec.has_method("executed_verb"):   # RED: the writer does not exist yet, so nothing is written
		rec.call("executed_verb", 1, AiDecision.Action.ADVANCE, AiDecision.Action.HOLD)
	assert_int(_verb_lines().size()).is_equal(1)
	# The target is additive: no target argument (older call shape) writes no shoot key.
	AiActRecorder.executed_verb(2, AiDecision.Action.ADVANCE, AiDecision.Action.HOLD)
	var old: Dictionary = _verb_lines()[1] as Dictionary
	assert_bool(old.has("shoot")).is_false()


## NML-1073 M5 D5-4b: the header profile carries the base SHAPE, not only the
## circumscribing radius. `base_radius` is `BaseShape.bounding_radius()`, while
## the table's own contact measure walks the exact SUPPORT EXTENT of an oval
## (SeparationChecker._edge_distance_meters separation_checker.gd:290) — so a
## reader with the radius alone mis-measures every vehicle, cavalry and monster
## base, and no consumer can fix that without the axes being recorded.
func test_unit_profile_records_the_base_shape_and_its_axes() -> void:
	var round_unit := _armed(1, [Vector3.ZERO], "R")
	var p_round := BattleSim._unit_profile(round_unit)
	assert_bool(p_round.has("base_shape")).is_true()
	assert_str(str(p_round.get("base_shape", ""))).is_equal("round")
	# No base keys on the unit at all: shape_for_model's own fallback, 32 mm.
	assert_int(int(p_round.get("base_w_mm", 0))).is_equal(SeparationChecker.DEFAULT_BASE_MM)
	assert_int(int(p_round.get("base_d_mm", 0))).is_equal(SeparationChecker.DEFAULT_BASE_MM)

	# A Battle Tank's 92 x 120 oval — the class the pessimism was measured on.
	var tank := _armed(2, [Vector3.ZERO], "T")
	tank.unit_properties["base_is_oval"] = true
	tank.unit_properties["base_width_mm"] = 92
	tank.unit_properties["base_depth_mm"] = 120
	var p_oval := BattleSim._unit_profile(tank)
	assert_str(str(p_oval.get("base_shape", ""))).is_equal("oval")
	assert_int(int(p_oval.get("base_w_mm", 0))).is_equal(92)
	assert_int(int(p_oval.get("base_d_mm", 0))).is_equal(120)
	# The two axes are what the radius cannot say: the SHORT one is 0.046 m and
	# the recorded radius is the circumscribed 0.0756 m, 64 % larger.
	assert_float(float(p_oval["base_radius"])).is_greater(0.046)

	# A square base is recorded ROUND on purpose: shape_for_model (:267-278) has
	# no RECT branch, so the table itself measures it off base_size_round.
	var block := _armed(1, [Vector3.ZERO], "S")
	block.unit_properties["base_is_square"] = true
	block.unit_properties["base_size_round"] = 40
	var p_sq := BattleSim._unit_profile(block)
	assert_str(str(p_sq.get("base_shape", ""))).is_equal("round")
	assert_int(int(p_sq.get("base_w_mm", 0))).is_equal(40)


func _dump_lines() -> Array:
	var f := FileAccess.open(_DUMP_DIR.path_join("acts.jsonl"), FileAccess.READ)
	if f == null:
		return []
	var out: Array = []
	while not f.eof_reached():
		var line := f.get_line()
		if line != "":
			out.append(line)
	f.close()
	return out


## begin() before the pick, finish() after — one header line + one act line,
## every key from the M2-0a spec present and parsable.
func test_begin_and_finish_write_header_and_act_line() -> void:
	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	var pending := AiActRecorder.begin(state, 1, pool, Callable())
	assert_bool(pending.is_empty()).is_false()
	# NML-1073 M2-0b: a Vector3 "dest" in the picked action — the 0a finding
	# was that this reached JSON as JSON.stringify's native "(x, y, z)"
	# STRING, unparsable back into numbers, unlike every other Vector3 this
	# recorder writes via BattleSim._plain_vec3.
	var pick := {"used": true, "unit_key": "A", "action": {"unit": "A",
		"kind": AiDecision.Action.RUSH, "dest": Vector3(1.0, 2.0, 3.0)}}
	AiActRecorder.finish(pending, pick)

	var f := FileAccess.open(_DUMP_DIR.path_join("acts.jsonl"), FileAccess.READ)
	assert_object(f).is_not_null()
	var lines: Array = []
	while not f.eof_reached():
		var line := f.get_line()
		if line != "":
			lines.append(line)
	f.close()
	assert_int(lines.size()).is_equal(2)

	var header := JSON.parse_string(lines[0]) as Dictionary
	assert_str(str(header.get("kind", ""))).is_equal("header")
	assert_bool(header.has("profiles")).is_true()
	assert_bool((header["profiles"] as Dictionary).has("A")).is_true()
	var a_profile := (header["profiles"] as Dictionary)["A"] as Dictionary
	# NML-1073 M2-5b: the header is STATIC-only. The two SoloController bonuses
	# used to be stamped on here; both are live reads (shooting_range_bonus sums
	# unit_properties["spell_range_mod"] verbatim, and both walk special_rules),
	# so they moved into the per-ACTIVATION block asserted below.
	assert_bool(a_profile.has("shooting_range_bonus")).is_false()
	assert_bool(a_profile.has("max_activation_advance_bonus_in")).is_false()
	# NML-1073 M5 D5-4b: the base SHAPE reaches the written header, not only
	# `BattleSim._unit_profile`'s return value.
	for k in ["base_radius", "base_shape", "base_w_mm", "base_d_mm"]:
		assert_bool(a_profile.has(k)).is_true()
	assert_bool(header.has("knobs")).is_true()
	for knob in ["top_k", "playout_margin", "playout_rich", "seam_cast", "seam_spacing", "dice"]:
		assert_bool((header["knobs"] as Dictionary).has(knob)).is_true()
	# The scripted tail's knobs are not core knobs any more, so the header does not carry them.
	for gone in ["horizon", "tail_cap_p1", "tail_cap_p2", "imagined_round_end", "depth_discount", "seat_mode",
			"opener_by_finish", "leaf_opener_only"]:
		assert_bool((header["knobs"] as Dictionary).has(gone)).override_failure_message("%s is still stamped" % gone).is_false()
	# NML-1073 M5 D1-B7: which RESOLVER produced the row. The table has exactly one —
	# every combat die goes through main._solo_tray_roll — so a header written HERE is
	# always "table"; the fast trainer stamps the same key from its own `dice` knob, whose
	# default is still "expected" (selfplay.py DICE_MODES). Without this a reader cannot
	# tell an expected-value corpus from a real-dice one.
	assert_str(str((header["knobs"] as Dictionary).get("dice", ""))).is_equal("table")
	# The shipped menu (the W1 leg on since 22.09., confirmation +4.70 [+2.77, +6.83]) is the core's own
	# menu now; no menu switch is a core knob any more, so none is stamped.
	assert_bool(AiPlanner.menu_wide_on()).is_true()
	for gone in ["menu_wide", "menu_holders", "menu_advance_k", "playout_rush_k", "route_root",
			"menu_all_targets", "menu_advance_obj_shoot", "charge_needs_path"]:
		assert_bool((header["knobs"] as Dictionary).has(gone)).override_failure_message("%s is still stamped" % gone).is_false()
	assert_object(header.get("terrain")).is_null()   # no terrain_type_at seam in this fixture

	var act := JSON.parse_string(lines[1]) as Dictionary
	assert_str(str(act.get("kind", ""))).is_equal("act")
	for key in ["round", "player", "statics", "state", "charge_illegal", "pool", "pick"]:
		assert_bool(act.has(key)).is_true()
	assert_int(int(act["round"])).is_equal(1)
	assert_int(int(act["player"])).is_equal(1)
	assert_array(act["pool"] as Array).contains(["A"])
	assert_bool(bool((act["pick"] as Dictionary).get("used", false))).is_true()
	var pick_dest = ((act["pick"] as Dictionary)["action"] as Dictionary)["dest"]
	assert_bool(pick_dest is Array).is_true()
	assert_array(pick_dest as Array).is_equal([1.0, 2.0, 3.0])
	# NML-1073 M2-5b: every unit of every act carries the DYNAMIC half of its
	# profile — the fields a live game rewrites between two activations.
	var a_dyn := (((act["state"] as Dictionary)["units"] as Dictionary)["A"]
		as Dictionary)["prof"] as Dictionary
	for k in ["special_rules", "tough", "caster_value", "item_grants",
			"attached_hero_rules", "shooting_range_bonus"]:
		assert_bool(a_dyn.has(k)).is_true()
	# The worst-case advance bonus left the act line: no core function and no tool consumer read it.
	assert_bool(a_dyn.has("max_activation_advance_bonus_in")).is_false()
	# ordered pair, both directions, opposite sides only — A|B and B|A, never A|A/B|B
	var ci := act["charge_illegal"] as Dictionary
	assert_bool(ci.has("A|B")).is_true()
	assert_bool(ci.has("B|A")).is_true()
	assert_int(ci.size()).is_equal(2)
	# NML-1073 M2-0d: the same pairs over the GAP GRID (the oracle the pure gate is
	# diffed against), plus the per-unit gate reads inside the plain state.
	var grid := act["charge_illegal_grid"] as Dictionary
	assert_int(grid.size()).is_equal(2)
	assert_int((grid["A|B"] as Array).size()).is_equal(AiActRecorder.GATE_GRID_STEPS)
	var a_state := ((act["state"] as Dictionary)["units"] as Dictionary)["A"] as Dictionary
	assert_bool(a_state.has("charge_probe_r")).is_true()
	assert_bool(a_state.has("charge_no_difficult")).is_true()
	assert_bool(a_state.has("bands")).is_true()


## NML-1073 M2-0b: the search TRACE (root menus, the sorted 1-ply list, the rollout pool, every pool candidate's rolled score, the
## winner/runner-up) rides on AiActRecorder.finish()'s act line, gated by AiActRecorder.active() (env NML_ACT_DUMP set, true here),
## and is read once: finish() resets AiPlanner.trace so the next activation never carries it. The trace is filled by hand here (P4.D-103):
## the writers are the Rust search's _core_pick_of and the GDScript search, and the recorder only transports the dictionary.
func test_trace_rides_on_the_act_line_and_is_read_once() -> void:
	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	var pending := AiActRecorder.begin(state, 1, pool, Callable())
	AiPlanner.trace = {"menus": {"A": [{"kind": AiDecision.Action.HOLD}]}, "scored": [{"unit_key": "A", "idx": 0, "score": 0.5}],
		"pool_idx": [0], "rs": [0.5], "best_idx": 0, "runner_idx": -1, "arbitration": null}
	AiActRecorder.finish(pending, {"used": true, "unit_key": "A", "action": {"kind": AiDecision.Action.HOLD}})
	assert_dict(AiPlanner.trace).is_empty()
	var f := FileAccess.open(_DUMP_DIR.path_join("acts.jsonl"), FileAccess.READ)
	var lines: Array = []
	while not f.eof_reached():
		var line := f.get_line()
		if line != "":
			lines.append(line)
	f.close()
	var act := JSON.parse_string(lines[1]) as Dictionary
	assert_bool(act.has("trace")).is_true()
	var trace := act["trace"] as Dictionary
	for key in ["menus", "scored", "pool_idx", "rs", "best_idx", "runner_idx", "arbitration"]:
		assert_bool(trace.has(key)).is_true()
	assert_int(int(trace["best_idx"])).is_equal(0)
	assert_int(int(trace["runner_idx"])).is_equal(-1)
	assert_object(trace["arbitration"]).is_null()


## NML-1073 M2-5b: a hero that FALLS stops lending its rules to the unit it
## joined. the core's `ev_rule_on_all` (unit.rs table_on_all) only asks the ALIVE
## attached heroes, so the host GAINS every unit-wide rule the dead hero lacked
## — and the recorder has to say so on the very next activation, not at the next
## game. The header's copy is taken once and cannot.
func test_a_dead_attached_hero_drops_out_of_the_per_act_profile() -> void:
	var host := _armed(1, [Vector3.ZERO], "H")
	host.unit_properties["special_rules"] = ["Shielded"]
	var hero := _armed(1, [Vector3(0.02, 0, 0)], "X")
	hero.unit_properties["special_rules"] = ["Hero", "Tough(3)"]   # no Shielded
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host

	var alive := BattleSim.unit_profile_dyn(host)
	assert_array(alive["attached_hero_rules"] as Array).is_equal([["Hero", "Tough(3)"]])
	assert_bool(CoreActivation.rules_core().ev_rule_on_all(AiEv.rules_view(host), "Shielded")).is_false()

	for m in hero.models:
		(m as ModelInstance).is_alive = false
	var fallen := BattleSim.unit_profile_dyn(host)
	assert_array(fallen["attached_hero_rules"] as Array).is_empty()
	assert_bool(CoreActivation.rules_core().ev_rule_on_all(AiEv.rules_view(host), "Shielded")).is_true()
	# and the STATIC half is untouched by the death — it is the same unit
	assert_array(fallen["special_rules"] as Array).is_equal(["Shielded"])


## NML-1073 M3-0b: state_to_plain must carry a DORMANT (Ambush-reserve) unit's
## snapshot verbatim — capture() already writes "dormant"/"dormant_models"/
## "dormant_wounds"/"earliest_arrival_round" on it (battle_sim.gd:1346-1351)
## and _UNIT_DYNAMIC already lists all four; this pins the contract so a
## future edit to either list can't silently drop a reserve unit from a
## core_selfplay act (arena corpora never carry one to catch the regression).
func test_state_to_plain_keeps_a_dormant_reserve_unit() -> void:
	var a := _armed(1, [Vector3.ZERO], "A")
	var r := _armed(2, [Vector3(6.0 * IN2M, 0, 0)], "R")
	r.unit_properties["ambush_reserve"] = true
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"A": a, "R": r}
	var state := BattleSim.capture(army, func() -> Array: return [],
		func(_i: int) -> int: return 0, 1, 3)
	var plain := BattleSim.state_to_plain(state, false)
	assert_bool((plain["units"] as Dictionary).has("R")).is_true()
	var pr := (plain["units"] as Dictionary)["R"] as Dictionary
	assert_bool(bool(pr.get("dormant", false))).is_true()
	assert_int(int(pr.get("alive", -1))).is_equal(0)
	assert_int(int(pr.get("dormant_models", -1))).is_equal(1)
	assert_array(pr.get("dormant_wounds", []) as Array).is_equal([1])
	assert_int(int(pr.get("earliest_arrival_round", -1))).is_equal(2)


## NML-1073 M3-0b: los_pairs must be ordered by a STABLE KEY (unit id, sorted),
## never by Dictionary insertion order — a live Dictionary preserves insertion
## order, but the recorded corpus round-trips through JSON.stringify's
## sort_keys, which comes back key-sorted; a writer that iterates raw
## insertion order and a reader that assumes key-sorted order silently swap
## rows/cols past ~10 units (the M1-6 trap: "U10" sorts before "U2"). Three
## units inserted OUT of key-sorted order (U9, U10, U2) pin the writer
## against a hand-computed grid over the SORTED key order (U10, U2, U9).
func test_los_pairs_is_ordered_by_sorted_unit_key() -> void:
	var u9 := _armed(1, [Vector3(9.0 * IN2M, 0, 0)], "U9")
	var u10 := _armed(1, [Vector3(10.0 * IN2M, 0, 0)], "U10")
	var u2 := _armed(2, [Vector3(2.0 * IN2M, 0, 0)], "U2")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"U9": u9, "U10": u10, "U2": u2}
	var state := BattleSim.capture(army, func() -> Array: return [],
		func(_i: int) -> int: return 0, 1, 3)
	state["los_blocked"] = func(from: Vector3, to: Vector3) -> bool: return from.x > to.x
	var plain := BattleSim.state_to_plain(state, false)
	assert_array(plain["los_pairs"] as Array).is_equal(["100", "111", "101"])


## NML-1073 M3-0b: a core_selfplay-shaped state — NO "charge_illegal" wired, exactly
## like tools/core_selfplay.gd (SoloController wires SoloController.charge_candidate_illegal
## at solo_controller.gd:3002/:3358/:3475/:3704; core_selfplay never does) — must record
## charge_gate=false, and act_recheck.gd's own decision (_stamps_charge_gate) must read that
## false back and skip stamping the pure gate, replaying the live search (which never gated
## charges) instead of manufacturing a veto it never applied. The M3-0b root-cause fix's
## round trip, recorder to recheck, in one test.
func test_a_gateless_activation_records_and_replays_without_the_charge_gate() -> void:
	var state := _state()
	state.erase("charge_illegal")   # core_selfplay never wires one
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	var pending := AiActRecorder.begin(state, 1, pool, Callable())
	var pick := {"used": true, "unit_key": "A", "action": {"unit": "A",
		"kind": AiDecision.Action.RUSH, "dest": Vector3.ZERO}}
	AiActRecorder.finish(pending, pick)

	var f := FileAccess.open(_DUMP_DIR.path_join("acts.jsonl"), FileAccess.READ)
	var lines: Array = []
	while not f.eof_reached():
		var line := f.get_line()
		if line != "":
			lines.append(line)
	f.close()
	var act := JSON.parse_string(lines[1]) as Dictionary
	assert_bool(bool(act.get("charge_gate", true))).is_false()
	assert_bool(ActRecheck._stamps_charge_gate(act)).is_false()
	# a pre-M3-0b corpus (no "charge_gate" key at all) must default to true — unchanged
	assert_bool(ActRecheck._stamps_charge_gate({})).is_true()


## NML-1073 M3-0c: a state whose insertion order differs from SORTED key order
## must round-trip through state_to_plain() + NodeRecheck._rebuild_state() with
## the SAME (non-sorted) keys() order it had live — the root cause this fixes:
## the recorded "units" JSON round-trips key-sorted (JSON.stringify's
## sort_keys), and ai_planner.gd's root search walks `for key in
## state["units"]`, so a rebuild that leans on plain_units' own (sorted) order
## hands the search a DIFFERENT unit than the one the recorded pick chose. Three
## units inserted OUT of key-sorted order (U9, U10, U2) pin both halves of the
## fix: state_to_plain's "unit_order" and _rebuild_state's reinsertion. The
## JSON round-trip (JSON.stringify(sort_keys=true) -> JSON.parse_string, the
## EXACT act_recorder.gd/act_recheck.gd pipeline) is load-bearing here — a live
## GDScript Dictionary never loses insertion order on its own, so skipping the
## round-trip would pass even with the bug (caught once by hand against a
## temporary "ignore unit_order" edit: this test still passed without it).
func test_unit_order_round_trips_through_plain_form_and_rebuild() -> void:
	var u9 := _armed(1, [Vector3(9.0 * IN2M, 0, 0)], "U9")
	var u10 := _armed(1, [Vector3(10.0 * IN2M, 0, 0)], "U10")
	var u2 := _armed(2, [Vector3(2.0 * IN2M, 0, 0)], "U2")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"U9": u9, "U10": u10, "U2": u2}
	var state := BattleSim.capture(army, func() -> Array: return [],
		func(_i: int) -> int: return 0, 1, 3)
	var plain := BattleSim.state_to_plain(state, false)
	assert_array(plain.get("unit_order", []) as Array).is_equal(["U9", "U10", "U2"])
	# the same JSON round trip act_recorder.gd writes (JSON.stringify(..., "",
	# true, true) = sort_keys) and act_recheck.gd reads back — this is what
	# actually reorders "units" to U10/U2/U9; a bare in-memory Dictionary never
	# forgets its insertion order on its own.
	var round_tripped: Dictionary = JSON.parse_string(JSON.stringify(plain, "", true, true))

	var profiles := {}
	for uid in (state["units"] as Dictionary):
		profiles[uid] = BattleSim._unit_profile((state["units"][uid] as Dictionary)["unit"])
	var rebuilt := NodeRecheck._rebuild_state(round_tripped, profiles)
	assert_array((rebuilt["units"] as Dictionary).keys()).is_equal(["U9", "U10", "U2"])


## NML-1073 M3-0d: the corpus records the los_blocked seam's answers only for the
## ROOT centre pairs ("los_pairs"), but the search scores every RUSH/ADVANCE
## candidate on a state whose mover has LEFT its root centre — battle_sim.gd:792
## `_los_clear` then asks the seam about a point no root grid can answer. The old
## rebuild snapped such a point to the nearest recorded centre and handed back the
## mover's OLD line of fire; the fix rebuilds the seam from the recorded TERRAIN,
## which is static for the whole game and therefore complete.
## Board: one RUINS cell at x in [-3", 0"), A at -6", B at +12" — the root pair is
## blocked THROUGH the ruin, and A rushed to +2" (still nearest to its own root
## centre, so the snap keeps reading A's row) has a clear line.
func test_los_blocked_rebuilds_from_terrain_and_answers_a_moved_point() -> void:
	var world := {"cells": {Vector2i(14, 15): TerrainRules.TerrainType.RUINS}, "n": 30}
	var a := _armed(1, [Vector3(-6.0 * IN2M, 0, 0)], "A")
	var b := _armed(2, [Vector3(12.0 * IN2M, 0, 0)], "B")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"A": a, "B": b}
	var state := BattleSim.capture(army, func() -> Array: return [],
		func(_i: int) -> int: return 0, 1, 3)
	state["los_blocked"] = func(p: Vector3, q: Vector3) -> bool:
		return SchoolTerrain.los_blocked(world, p, q)
	var pending := AiActRecorder.begin(state, 1, [a], Callable(), world)
	AiActRecorder.finish(pending, {"used": true, "unit_key": "A",
		"action": {"unit": "A", "kind": AiDecision.Action.RUSH, "dest": Vector3.ZERO}})

	var f := FileAccess.open(_DUMP_DIR.path_join("acts.jsonl"), FileAccess.READ)
	var lines: Array = []
	while not f.eof_reached():
		var line := f.get_line()
		if line != "":
			lines.append(line)
	f.close()
	var header := JSON.parse_string(lines[0]) as Dictionary
	var act := JSON.parse_string(lines[1]) as Dictionary
	var plain_state := act["state"] as Dictionary
	# the LIVE grid the recorder wrote: A->B and B->A blocked, self-pairs clear
	assert_array(plain_state["los_pairs"] as Array).is_equal(["10", "01"])

	var ca := Vector3(-6.0 * IN2M, 0, 0)
	var cb := Vector3(12.0 * IN2M, 0, 0)
	var moved := Vector3(2.0 * IN2M, 0, 0)   # A after an 8" rush, past the ruin
	var lb: Callable = NodeRecheck.los_blocked_from_plain(header["terrain"] as Dictionary)
	# 1) it reproduces the recorded LIVE grid exactly (act_recheck's LOS_GRID diff)
	assert_bool(lb.call(ca, cb)).is_true()
	assert_bool(lb.call(cb, ca)).is_true()
	assert_bool(lb.call(ca, ca)).is_false()
	# 2) and it answers the MOVED point the root grid cannot testify about
	assert_bool(lb.call(moved, cb)).is_false()

	# RED pin: the old nearest-centre rebuild snaps `moved` back onto A's row and
	# reports the ruin still in the way — the divergence this ticket root-caused.
	var rebuilt := NodeRecheck._rebuild_state(plain_state, header["profiles"] as Dictionary)
	var snap: Callable = ActRecheck._los_blocked_from_recorded(rebuilt, plain_state)
	assert_bool(snap.call(ca, cb)).is_true()
	assert_bool(snap.call(moved, cb)).is_true()


## NML-1073 M5 D5-2a: the header's terrain block now carries "walls" — the overlay's
## get_wall_segments_world() output, flattened the same way MoveRecorder._flatten
## flattens move_recorder.gd's own "walls" key. Two stand-ins, same minimal-overlay
## pattern as ai_deployment_blocked_tests_test.gd's StubOverlay: one WITH the method
## (real segments), one WITHOUT it (an overlay predating this feature, or a fixture).
class _StubOverlayWithWalls extends Node3D:
	var grid_cells: Dictionary = {}
	var table_size_feet := Vector2(6, 4)
	var grid_rotation_degrees := 0.0
	const GRID_SIZE_INCHES := 3.0
	const INCHES_TO_METERS := 0.0254
	var walls_out: Array = []
	func _sandbox_shapes() -> Array:
		return []
	func get_wall_segments_world() -> Array:
		return walls_out


class _StubOverlayNoWallsMethod extends Node3D:
	var grid_cells: Dictionary = {}
	var table_size_feet := Vector2(6, 4)
	var grid_rotation_degrees := 0.0
	const GRID_SIZE_INCHES := 3.0
	const INCHES_TO_METERS := 0.0254
	func _sandbox_shapes() -> Array:
		return []


## Binds a Callable whose get_object() is a real object carrying a `terrain_overlay`
## property — the exact shape _terrain_line's ov branch reads (main.gd binds the live
## terrain_type_at lambda the same way; a bare closure over a local var would bind to
## THIS suite instead, which has no such property).
class _FakeTerrainHost extends Node:
	var terrain_overlay: Node3D = null
	func terrain_type_at(_p: Vector3) -> int:
		return 0


func test_header_terrain_line_carries_the_overlays_wall_segments() -> void:
	var overlay: _StubOverlayWithWalls = auto_free(_StubOverlayWithWalls.new())
	overlay.walls_out = [[Vector2(1.0, 2.0), Vector2(3.0, 4.0)],
		[Vector2(5.0, 6.0), Vector2(7.0, 8.0)]]
	var host: _FakeTerrainHost = auto_free(_FakeTerrainHost.new())
	host.terrain_overlay = overlay
	var line := AiActRecorder._terrain_line(Callable(host, "terrain_type_at")) as Dictionary
	assert_array(line["walls"] as Array).is_equal([
		[[1.0, 2.0], [3.0, 4.0]], [[5.0, 6.0], [7.0, 8.0]]])
	# the pre-existing fields stay exactly as they were — this feature is additive only
	assert_array(line["cells"] as Array).is_equal([])
	assert_array(line["sandbox"] as Array).is_equal([])
	assert_dict(line["cell_params"] as Dictionary).is_equal({"table_size_feet": [6.0, 4.0],
		"grid_rotation_degrees": 0.0, "grid_size_inches": 3.0, "inches_to_meters": 0.0254})


func test_header_terrain_line_walls_is_empty_without_the_overlay_method() -> void:
	var overlay: _StubOverlayNoWallsMethod = auto_free(_StubOverlayNoWallsMethod.new())
	var host: _FakeTerrainHost = auto_free(_FakeTerrainHost.new())
	host.terrain_overlay = overlay
	var line := AiActRecorder._terrain_line(Callable(host, "terrain_type_at")) as Dictionary
	assert_array(line["walls"] as Array).is_equal([])


## F-CONT (rules 3.6, EPOCH_73_V36, lead ruling D5): the table's sight keeps a placed container's exact 6x3 box and
## drops the painted cells under it, so the header's terrain block carries the boxes `{c, he, yaw}` next to `cells`
## and the core builds its sight volumes from them. LIVE PATH: a REAL TerrainOverlay places a real container (the way
## the game does) and the recorder reads the overlay's own box list; nothing here sets a flag by hand.
func _overlay_with_container(angle_deg: float) -> Node3D:
	var overlay: Node3D = auto_free(preload("res://scripts/terrain_overlay.gd").new())
	overlay.table_size_feet = Vector2(6, 4)
	overlay.update_placed_objects([{"object_type": "container", "cell": Vector2i(15, 15),
		"offset": Vector2(0.5, 0.5), "angle_deg": angle_deg}], Vector2(6, 4), 0.0)
	return overlay


func _terrain_line_of(overlay: Node3D) -> Dictionary:
	var host: _FakeTerrainHost = auto_free(_FakeTerrainHost.new())
	host.terrain_overlay = overlay
	return AiActRecorder._terrain_line(Callable(host, "terrain_type_at")) as Dictionary


func test_header_terrain_line_carries_the_placed_containers_boxes_from_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var overlay := _overlay_with_container(30.0)
	var line := _terrain_line_of(overlay)
	var boxes := line.get("containers", []) as Array
	assert_int(boxes.size()).is_equal(1)
	var want := (overlay._blocker_obbs as Array)[0] as Dictionary
	var got := boxes[0] as Dictionary
	assert_array(got.keys()).contains_exactly_in_any_order(["c", "he", "yaw"])
	assert_array(got["c"] as Array).is_equal([(want["c"] as Vector2).x, (want["c"] as Vector2).y])
	assert_array(got["he"] as Array).is_equal([(want["he"] as Vector2).x, (want["he"] as Vector2).y])
	assert_float(float(got["yaw"])).is_equal(float(want["yaw"]))
	assert_float((got["he"] as Array)[0]).is_equal_approx(3.0 * IN2M, 1e-9)   # the 6x3 box: half length 3"
	assert_float((got["he"] as Array)[1]).is_equal_approx(1.5 * IN2M, 1e-9)   # half depth 1.5"


func test_header_terrain_line_has_no_containers_key_below_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_bool(_terrain_line_of(_overlay_with_container(0.0)).has("containers")).is_false()


func test_header_terrain_line_containers_is_empty_without_the_overlay_list() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var overlay: _StubOverlayNoWallsMethod = auto_free(_StubOverlayNoWallsMethod.new())
	assert_array(_terrain_line_of(overlay).get("containers", null) as Array).is_equal([])


func test_the_written_header_carries_the_container_boxes_as_json_numbers() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var host: _FakeTerrainHost = auto_free(_FakeTerrainHost.new())
	host.terrain_overlay = _overlay_with_container(0.0)
	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	AiActRecorder.finish(AiActRecorder.begin(state, 1, pool, Callable(host, "terrain_type_at")),
		{"used": true, "unit_key": "A", "action": {"unit": "A", "kind": AiDecision.Action.HOLD}})
	var header := JSON.parse_string(_dump_lines()[0]) as Dictionary
	var boxes := (header["terrain"] as Dictionary).get("containers", []) as Array
	assert_int(boxes.size()).is_equal(1)
	assert_bool(((boxes[0] as Dictionary)["c"] as Array)[0] is float).is_true()   # a number, not a "(x, y)" string


## NML-1126: the header carries the rule-TEXT provenance of the game that wrote it.
## `OPRArmy.rule_descriptions` is fetched live from the army-forge API at import and feeds
## the description-driven move modifiers; when that fetch failed the game used to play on
## with different movement bands and record NOTHING about it (NML-1114 root cause — a fleet
## box banked exactly such a game). A reader must be able to separate those rows from the
## corpus off the artefact alone, which means the header has to say so.
func test_header_stamps_the_rule_text_provenance() -> void:
	OPRApiClient.reset_rule_text_stamp()
	OPRApiClient.rule_text_ok = false        # as a failed _fetch_common_rules leaves the process
	OPRApiClient.rule_text_source = "none"

	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	AiActRecorder.finish(AiActRecorder.begin(state, 1, pool, Callable()),
		{"used": true, "unit_key": "A", "action": {"unit": "A", "kind": AiDecision.Action.HOLD}})

	var header := JSON.parse_string(_dump_lines()[0]) as Dictionary
	assert_bool(header.has("rule_text_ok")).is_true()
	assert_bool(bool(header.get("rule_text_ok", true))).is_false()
	assert_str(str(header.get("rule_text_source", ""))).is_equal("none")
	OPRApiClient.reset_rule_text_stamp()


## The other reading of the same stamp: a game whose text DID arrive says so, so the key is a
## real discriminator and not a constant.
func test_header_stamps_a_healthy_import_as_ok_from_the_api() -> void:
	OPRApiClient.reset_rule_text_stamp()
	OPRApiClient.rule_text_source = "api"    # as a successful merge leaves the process

	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	AiActRecorder.finish(AiActRecorder.begin(state, 1, pool, Callable()),
		{"used": true, "unit_key": "A", "action": {"unit": "A", "kind": AiDecision.Action.HOLD}})

	var header := JSON.parse_string(_dump_lines()[0]) as Dictionary
	assert_bool(bool(header.get("rule_text_ok", false))).is_true()
	assert_str(str(header.get("rule_text_source", ""))).is_equal("api")
	OPRApiClient.reset_rule_text_stamp()


## NML-1115: `rule_text_source` says whether the text came off the network; `books` says
## WHICH pinned set answered. Without it two corpora recorded a week apart against the live
## API look identical on this line while playing different movement bands — the books drift
## weekly. Both values stay "" for an API game, which is itself the reading.
func test_header_pins_the_army_book_snapshot_that_answered() -> void:
	OPRApiClient.reset_rule_text_stamp()
	OPRApiClient.rule_text_source = "snapshot"
	OPRApiClient.snapshot_sha256 = "cafef00d"
	OPRApiClient.snapshot_generated = "2026-08-28T16:14:42Z"

	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	AiActRecorder.finish(AiActRecorder.begin(state, 1, pool, Callable()),
		{"used": true, "unit_key": "A", "action": {"unit": "A", "kind": AiDecision.Action.HOLD}})

	var header := JSON.parse_string(_dump_lines()[0]) as Dictionary
	var books := header.get("books", {}) as Dictionary
	assert_str(str(books.get("source", ""))).is_equal("snapshot")
	assert_str(str(books.get("sha256", ""))).is_equal("cafef00d")
	assert_str(str(books.get("generated", ""))).is_equal("2026-08-28T16:14:42Z")
	OPRApiClient.reset_rule_text_stamp()


## The other reading: an unpinned game names no snapshot, so a reader can tell the two apart
## off the artefact alone.
func test_header_books_is_empty_for_an_unpinned_api_game() -> void:
	OPRApiClient.reset_rule_text_stamp()
	OPRApiClient.rule_text_source = "api"

	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	AiActRecorder.finish(AiActRecorder.begin(state, 1, pool, Callable()),
		{"used": true, "unit_key": "A", "action": {"unit": "A", "kind": AiDecision.Action.HOLD}})

	var books := (JSON.parse_string(_dump_lines()[0]) as Dictionary).get("books", {}) as Dictionary
	assert_str(str(books.get("source", ""))).is_equal("api")
	assert_str(str(books.get("sha256", "MISSING"))).is_equal("")
	assert_str(str(books.get("generated", "MISSING"))).is_equal("")
	OPRApiClient.reset_rule_text_stamp()


## #638: the header stamps the RULES EPOCH the game played under, under the exact key the
## core reads (`knobs.rules_epoch`, core/nml-core/src/acts.rs `read_act_header`). Without it
## a replay reads `0` and takes the pre-epoch branch of every `rule_on` gate, which is why
## the reference bundles replayed 200/200 through the LEGACY rules. The value must track the
## recorder's own `rules_epoch` var (the GDScript mirror of `CURRENT_RULES_EPOCH`), not a
## literal — a bump that forgets this key is exactly the defect.
func test_header_stamps_the_rules_epoch_the_core_reads() -> void:
	var state := _state()
	var pool: Array = [(state["units"]["A"] as Dictionary)["unit"]]
	AiActRecorder.finish(AiActRecorder.begin(state, 1, pool, Callable()),
		{"used": true, "unit_key": "A", "action": {"unit": "A", "kind": AiDecision.Action.HOLD}})

	var knobs := (JSON.parse_string(_dump_lines()[0]) as Dictionary).get("knobs", {}) as Dictionary
	assert_bool(knobs.has("rules_epoch")) \
		.override_failure_message("the header must stamp knobs.rules_epoch (#638)").is_true()
	assert_int(int(knobs.get("rules_epoch", -1))).is_equal(AiActRecorder.rules_epoch)
	assert_int(int(knobs.get("rules_epoch", -1))).is_greater(0)


## NML-1152 step 10: state_before now carries a per-unit LEDGER — the table-side
## records (buffs, once-per-round flags, growth markers) `dice_gate.py` used to
## replay from a fresh, empty Rust `State` no matter what the table had already
## banked. A carries one of each; B carries nothing and still gets `{}`, not a
## missing key (append-only: an old reader that never heard of "ledger" ignores it).
func test_ledger_carries_a_units_buffs_and_growth_markers_the_other_stays_empty() -> void:
	var state := _state()
	var a: GameUnit = (state["units"]["A"] as Dictionary)["unit"]
	a.unit_properties["game_system"] = "gf"
	a.unit_properties["faction_folder"] = "alien_hives"   # the registry's Piercing Growth carrier
	a.unit_properties["special_rules"] = ["Piercing Growth"]   # primitive: Growth Markers
	a.unit_properties["growth_piercing_growth"] = 2
	a.unit_properties["hit_and_run_round"] = 1
	a.unit_properties["vs_mark_round"] = 1
	a.unit_properties["spell_records"] = [{"spell": "Test Buff", "hit_mod": 1, "def_mod": 0,
		"casting_mod": 0, "morale_mod": 0, "range_in": 0, "advance_in": 0, "rush_in": 0,
		"grants_rule": "", "scope": "melee", "beneficiary": "", "duration": "once"}]

	var pool: Array = [a]
	var pending := AiActRecorder.begin(state, 1, pool, Callable())
	var units := (pending["state"] as Dictionary)["units"] as Dictionary

	var a_ledger := (units["A"] as Dictionary)["ledger"] as Dictionary
	assert_int((a_ledger["buffs"] as Array).size()).is_equal(1)
	assert_int(int((a_ledger["buffs"] as Array)[0]["hit_mod"])).is_equal(1)
	assert_int(int(a_ledger["hit_and_run_round"])).is_equal(1)
	assert_int(int(a_ledger["vs_mark_round"])).is_equal(1)
	assert_int(int(a_ledger["growth"])).is_equal(2)

	assert_bool((units["B"] as Dictionary).has("ledger")).is_true()
	assert_bool(((units["B"] as Dictionary)["ledger"] as Dictionary).is_empty()).is_true()

## ===== Spawn PR 1/2 (docs/archive/plans/SPAWN_DESIGN_2026-09-08.md §3.1) =====
## The header ships the NAMED copy's profile under `spawn_profiles`: one entry
## per (state unit key, Spawn rule string) a living carrier (unit or attached
## hero — main._solo_try_spawn's member walk) carries, keyed
## `spawn:<carrier_key>:<rule_string>`, valued by the SAME serializer call the
## `profiles` map uses. Absent entirely when no Spawn carrier exists or the
## record sits below the epoch — byte-identical headers either way. The
## resolution itself is the recorder's export-time job (a record must stay
## self-contained; NO fallback to the carrier's profile — that is exactly the
## #823 fidelity break).

const _SPAWN_RULE := "Spawn(Rat Swarm [10])"


## A carrier the way main.gd's beat sees one: per-MODEL rule strings (the beat
## reads model.properties, not the unit), one alive model each.
func _spawn_carrier(pid: int, uid: String) -> GameUnit:
	var u := _armed(pid, [Vector3.ZERO], uid)
	u.unit_properties["game_system"] = "gf"
	u.unit_properties["faction_folder"] = "rat_kingdoms"
	for m in u.models:
		(m as ModelInstance).properties["special_rules"] = [_SPAWN_RULE]
	return u


## The profile `named_unit_profile` would hand back for the rule's name/count
## pair: a fresh OPRUnit with size = the bracketed model count.
func _rat_swarm_profile() -> OPRApiClient.OPRUnit:   # as named_unit_profile_sync hands one back
	var opr := OPRApiClient.OPRUnit.new()
	opr.name = "Rat Swarm"
	opr.size = 10
	opr.quality = 4
	opr.defense = 3
	opr.special_rules = ["Tough(2)"]
	opr.base_size_round = 25
	return opr


## The resolver double mirrors main.gd's export-time contract: (carrier, raw) ->
## the NAMED unit's profile stamped through BattleSim._unit_profile, over a
## throwaway template GameUnit (placeholder nodes for the shape probe, freed).
func _resolver(profile: OPRApiClient.OPRUnit) -> Callable:
	return func(_carrier: GameUnit, _raw: String) -> Dictionary:
		return _stamp_of(profile)


func _stamp_of(profile: OPRApiClient.OPRUnit) -> Dictionary:
	var nodes: Array[Node3D] = []
	for i in profile.size:
		var n := Node3D.new()
		add_child(n)
		nodes.append(n)
	var template := EquipmentDistributor.create_from_opr_unit(profile, nodes, 1, {})
	var stamp := BattleSim._unit_profile(template)
	for n in nodes:
		(n as Node3D).queue_free()
	return stamp


func _spawn_state() -> Dictionary:
	var state := _state()
	(state["units"]["B"] as Dictionary)["unit"] = _spawn_carrier(2, "B")
	return state


func _begin_hold(state: Dictionary) -> void:
	AiActRecorder.finish(AiActRecorder.begin(state, 1,
		[(state["units"]["A"] as Dictionary)["unit"]], Callable()),
		{"used": true, "unit_key": "A", "action": {"unit": "A", "kind": AiDecision.Action.HOLD}})


func test_a_spawn_carrier_stamps_the_named_profile_into_the_header() -> void:
	var profile := _rat_swarm_profile()
	AiActRecorder.spawn_profile_resolver = _resolver(profile)
	var state := _spawn_state()
	_begin_hold(state)

	var header := JSON.parse_string(_dump_lines()[0]) as Dictionary
	assert_bool(header.has("spawn_profiles")).is_true()
	var sp := header["spawn_profiles"] as Dictionary
	assert_int(sp.size()).is_equal(1)
	var key := "spawn:B:%s" % _SPAWN_RULE
	assert_bool(sp.has(key)).is_true()
	# the value is the profiles-map shape of the NAMED unit — a DIFFERENT profile
	# from the carrier's (the #823 fidelity point), same serializer call.
	var stamp := _stamp_of(profile)
	stamp.erase("unit_id")   # the template's id is per-resolution
	# the recorded value round-tripped through JSON.stringify/parse (the recorder's
	# exact pipeline: ints read back as floats, typed arrays untyped) — compare
	# over the SAME pipeline, not in-memory types.
	var expected: Dictionary = JSON.parse_string(JSON.stringify(stamp, "", true, true))
	var recorded: Dictionary = (sp[key] as Dictionary).duplicate()
	recorded.erase("unit_id")
	assert_dict(recorded).is_equal(expected)
	assert_str(str(recorded["name"])).is_equal("Rat Swarm")
	assert_int(int(recorded["model_count"])).is_equal(10)
	assert_int(int(recorded["tough"])).is_equal(2)
	# carrier A carries no Spawn and the copy is NOT the carrier's profile
	assert_bool(sp.has("spawn:A:%s" % _SPAWN_RULE)).is_false()
	var a_name := str(((header["profiles"] as Dictionary)["A"] as Dictionary)["name"])
	assert_str(str(recorded["name"])).is_not_equal(a_name)


func test_a_game_without_spawn_carriers_writes_no_spawn_profiles_key() -> void:
	AiActRecorder.spawn_profile_resolver = _resolver(_rat_swarm_profile())
	var state := _state()   # A and B carry no Spawn rule anywhere
	_begin_hold(state)

	var line: String = _dump_lines()[0]
	var header := JSON.parse_string(line) as Dictionary
	assert_bool(header.has("spawn_profiles")).is_false()
	# byte-identity: the substring cannot hide anywhere in the serialized header
	assert_str(line).not_contains("spawn_profiles")


func test_an_epoch7_record_writes_no_spawn_profiles_key() -> void:
	AiActRecorder.rules_epoch = 7
	AiActRecorder.spawn_profile_resolver = _resolver(_rat_swarm_profile())
	var state := _spawn_state()
	_begin_hold(state)

	var header := JSON.parse_string(_dump_lines()[0]) as Dictionary
	assert_bool(header.has("spawn_profiles")).is_false()


## ===== SPLIT step 1: the Split family rides the SAME template seam =====
## The collector must pick a `Split(<name> [<n>])` string exactly like a
## `Spawn(<name> [<n>])` string, so `_solo_spawn_profile_stamp` resolves the
## named copy's profile into the header under `spawn:<carrier>:<Split string>`
## — without it the core can never know X and a silent name-match fallback is
## the #823 fidelity break. RED while the filter matches only "Spawn".

func test_the_collector_picks_a_split_rule_string() -> void:
	var u := _armed(2, [Vector3.ZERO], "B")
	for m in u.models:
		(m as ModelInstance).properties["special_rules"] = ["Split(Hatchlings [3])"]
	assert_array(AiActRecorder._spawn_rule_strings(u)).contains_exactly(["Split(Hatchlings [3])"])


func test_a_split_carrier_stamps_the_named_profile_into_the_header() -> void:
	AiActRecorder.spawn_profile_resolver = _resolver(_rat_swarm_profile())
	var state := _spawn_state()
	for m in ((state["units"]["B"] as Dictionary)["unit"] as GameUnit).models:
		(m as ModelInstance).properties["special_rules"] = ["Split(Hatchlings [3])"]
	_begin_hold(state)

	var header := JSON.parse_string(_dump_lines()[0]) as Dictionary
	assert_bool(header.has("spawn_profiles")).is_true()
	var sp := header["spawn_profiles"] as Dictionary
	assert_int(sp.size()).is_equal(1)
	assert_bool(sp.has("spawn:B:Split(Hatchlings [3])")).is_true()

## ===== F12 (analysis/SILENT_FAILURES_2026-09-13.md): WHICH rulebook answered =====
## An unreadable or unparseable rules_mechanics_<system>.json makes every lookup
## answer the fallback for the whole run IN SILENCE (rules.rs:335-338 -> :230-232;
## only unit.rs:1369/1587 branch on `.empty`, neither refuses). The header records
## books.sha256 and rule_text_source but NOTHING about the mechanics registry, so
## no recorded corpus can be asked whether this ever happened. RED today: the
## header writes none of the registry keys, whatever the registry did.

func test_header_records_which_registry_answered() -> void:
	RulesRegistry.reset_cache()
	var state := _state()
	_begin_hold(state)

	var header := JSON.parse_string(_dump_lines()[0]) as Dictionary
	assert_bool(header.has("registry_sha")).is_true()
	assert_bool(header.has("registry_empty")).is_true()
	assert_bool(header.has("registry_system")).is_true()
	# the committed gf map IS readable, so a healthy game stamps loaded + a digest
	assert_bool(bool(header.get("registry_empty", true))).is_false()
	assert_str(str(header.get("registry_sha", ""))).is_not_equal("")
	assert_str(str(header.get("registry_system", ""))).is_equal("gf")
	RulesRegistry.reset_cache()


func test_header_records_a_missing_registry_as_empty() -> void:
	RulesRegistry.reset_cache()
	RulesRegistry.map_path_override["gf"] = "res://assets/solo/rules_mechanics_missing.json"
	var probed := RulesRegistry.registry_state("gf")
	assert_bool(bool(probed.get("empty", false))).is_true()
	assert_str(str(probed.get("sha256", "x"))).is_equal("")

	var state := _state()
	_begin_hold(state)

	var header := JSON.parse_string(_dump_lines()[0]) as Dictionary
	assert_bool(bool(header.get("registry_empty", false))).is_true()
	assert_str(str(header.get("registry_sha", "x"))).is_equal("")
	assert_str(str(header.get("registry_system", "x"))).is_equal("gf")
	RulesRegistry.map_path_override.clear()
	RulesRegistry.reset_cache()


func test_header_records_an_unparseable_registry_as_empty() -> void:
	RulesRegistry.reset_cache()
	var broken := FileAccess.open("user://rules_mechanics_broken.json", FileAccess.WRITE)
	broken.store_string("{\"common\": {")
	broken.close()
	RulesRegistry.map_path_override["gf"] = "user://rules_mechanics_broken.json"
	var probed := RulesRegistry.registry_state("gf")
	assert_bool(bool(probed.get("empty", false))).is_true()
	assert_str(str(probed.get("sha256", "x"))).is_equal("")

	var state := _state()
	_begin_hold(state)

	var header := JSON.parse_string(_dump_lines()[0]) as Dictionary
	assert_bool(bool(header.get("registry_empty", false))).is_true()
	assert_str(str(header.get("registry_sha", "x"))).is_equal("")
	RulesRegistry.map_path_override.clear()
	RulesRegistry.reset_cache()
