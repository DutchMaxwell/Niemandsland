extends GdUnitTestSuite
## E2E - one-core-move B2:
## (1) OD-M1 (a): a player's Auto Advance across Dangerous ground goes through `NmlCore.unit_move(..., player = true)`
##     without a danger detour re-aim, and `preview_intent` lands identically to `execute_intent`.
## (2) MV-8: when the rules core search declines in a shipped grade (`planner_v0`), the unit holds with one battle-log
##     line naming the core's reason and the GDScript search does not run; research presets still reach GDScript search.
##
## Real: scenes/main.tscn, its overlay, SoloController, CoreActivation, BattleLog. Constructed: units + core wrappers.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const IN := 0.0254


## Real core wrapper that records every `unit_move` call (including the `player` flag) and optionally declines search.
class SpyCore extends RefCounted:
	var real: Object = ClassDB.instantiate("NmlCore")
	var move_calls := 0
	var last_player := false
	var last_units: Dictionary = {}
	var decline_search := ""
	func set_repo_root(p: String) -> void: real.set_repo_root(p)
	func set_seams(a: bool, b: bool) -> void: real.set_seams(a, b)
	func set_game_header(h: Dictionary) -> bool: return real.set_game_header(h)
	func set_terrain(t: Dictionary) -> bool: return real.set_terrain(t)
	func set_human_seats(seats: Array) -> void: real.set_human_seats(seats)
	func statics_builds() -> int: return real.statics_builds()
	func header_missing(k: PackedStringArray) -> PackedStringArray: return real.header_missing(k)
	func add_header_profiles(p: Dictionary) -> int: return real.add_header_profiles(p)
	func capture_plain(p: Dictionary) -> int: return real.capture_plain(p)
	func release(h: int) -> void: real.release(h)
	func activation_bands(h: int, unit: String, target: String, bounding_in: float, feat_adv: float, feat_rush: float, vr_in: float,
			epoch: int) -> Dictionary:
		return real.activation_bands(h, unit, target, bounding_in, feat_adv, feat_rush, vr_in, epoch)
	func roll_start_inches(h: int, unit: String, state: int, epoch: int) -> Dictionary:
		return real.roll_start_inches(h, unit, state, epoch)
	func reach_board_adopt(h: int) -> bool: return real.reach_board_adopt(h)
	func shoot_reach_board(s: String, t: String, r: float, b: bool, e: int) -> Dictionary:
		return real.shoot_reach_board(s, t, r, b, e)
	func charge_vs_board(u: String, t: String, band: float, e: int) -> Dictionary:
		return real.charge_vs_board(u, t, band, e)
	func last_error() -> String: return real.last_error()
	func plan_unit_step(c: Dictionary, fast: bool, guard: int) -> Dictionary: return real.plan_unit_step(c, fast, guard)
	func step_activation(h: int, unit: String, transcript: Array, supplied: Array) -> Dictionary:
		return real.step_activation(h, unit, transcript, supplied)
	func charge_reach(h: int, unit: String, target: String, band: float, epoch: int) -> Dictionary:
		return real.charge_reach(h, unit, target, band, epoch)
	func charge_needs_probe(h: int, unit: String, target: String) -> bool:
		return real.charge_needs_probe(h, unit, target)
	func charge_gate(h: int, unit: String, target: String, band: float, gap: float, from: Vector3, to: Vector3, probe: bool,
			epoch: int) -> Dictionary:
		return real.charge_gate(h, unit, target, band, gap, from, to, probe, epoch)
	func reach_capped(h: int, unit: String, dist_in: float, from: Vector3, to: Vector3) -> Dictionary:
		return real.reach_capped(h, unit, dist_in, from, to)
	func move_difficult(h: int, unit: String, drop: Dictionary) -> Dictionary:
		return real.move_difficult(h, unit, drop)
	func instinctive_check(h: int, unit: String, kind: int, targets: PackedStringArray) -> Dictionary:
		return real.instinctive_check(h, unit, kind, targets)
	func unit_move(h: int, unit: String, kind: int, dest: Vector3, target: String, band: float, fast: bool, guard: int,
			epoch: int, player := false) -> Dictionary:
		move_calls += 1
		last_player = player
		var r: Dictionary = real.call("unit_move", h, unit, kind, dest, target, band, fast, guard, epoch, player)
		last_units = (r.get("units", {}) as Dictionary).duplicate(true)
		return r
	func plan_with_rollout(plain: Dictionary, me: int, statics: Dictionary, sig: int) -> Dictionary:
		if not decline_search.is_empty():
			return {"used": false, "unsupported": decline_search}
		return real.plan_with_rollout(plain, me, statics, sig)


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _spy: SpyCore


func before_test() -> void:
	CoreActivation.legacy.erase("plan_decline")
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	CoreActivation.legacy.erase("plan_decline")
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_spy = null
	_main = null
	_runner = null


func _armed_line(pid: int, unit_name: String, z_in: float, n: int, range_in := 12) -> GameUnit:
	var pos: Array = []
	for i in n:
		pos.append(Vector3((float(i % 5) - float(mini(n, 5) - 1) * 0.5) * 1.5 * IN, 0.0,
			(z_in - floorf(float(i) / 5.0) * 1.5) * IN))
	var u := E2EBoot.make_unit(_main.object_manager, pid, unit_name, pos)
	var opr := OPRApiClient.OPRUnit.new()
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rifle"
	w.range_value = range_in
	w.attacks = 2
	w.count = n
	opr.weapons = [w]
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _at(u: GameUnit) -> Array:
	return u.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)


func test_player_auto_advance_across_dangerous_ground_lands_on_door_without_reaim_and_matches_preview(timeout := 120000) -> void:
	var sc := SoloHarness.start(_main, [2])
	_spy = SpyCore.new()
	sc._core_node = _spy
	SoloController.fast_planner = false
	var o: Node = _main.terrain_overlay
	o.grid_cells.clear()
	# 3" Dangerous cell directly ahead of the unit's right flank (x = 3", z = 4.5"): AI sidesteps it; player does not.
	o.grid_cells[o.world_to_cell(Vector3(3.0 * IN, 0.0, 4.5 * IN))] = o.TerrainType.DANGEROUS
	var unit := _armed_line(1, "Vanguard", 0.0, 5, 12)
	var foe := _armed_line(2, "Target", 22.0, 1, 12)
	var start := _at(unit)

	# Control: an AI Advance (player = false) on the exact same geometry triggers the #3090 sidestep detour.
	sc.board_clamp_notes = []
	var ai_dang := sc._move_toward(unit, Vector3(0.0, 0.0, 14.0 * IN), 6.0, false)
	assert_int(_spy.move_calls).is_equal(1)
	assert_bool(_spy.last_player).is_false()
	var ai_notes := "\n".join(sc.board_clamp_notes)
	assert_str(ai_notes).override_failure_message("AI control did not sidestep Dangerous ground (dang=%d, notes=%s)" % [
		ai_dang, ai_notes]).contains("sidesteps Dangerous ground")
	sc._apply_model_positions(unit.get_alive_models(), start)
	sc.board_clamp_notes = []

	# Player Auto Advance (OD-M1 (a)): routes through the door with player = true, skips danger detour, and matches preview.
	_spy.move_calls = 0
	var intent := sc.player_intent(unit, AiDecision.Action.ADVANCE, foe)
	assert_bool(intent.has("refused")).override_failure_message("player intent refused: %s" % str(intent)).is_false()
	var preview := sc.preview_intent(intent)
	assert_int(_spy.move_calls).override_failure_message("preview_intent never asked the move door").is_equal(1)
	assert_bool(_spy.last_player).override_failure_message("preview_intent did not set player = true").is_true()
	var preview_landing: Array = (preview["landing"] as Array).map(func(e: Dictionary) -> Vector3: return e["pos"])
	assert_int(preview_landing.size()).is_equal(5)
	# Preview restored the board cleanly.
	for i in start.size():
		assert_float(((_at(unit)[i] as Vector3) - (start[i] as Vector3)).length()).is_less(1e-6)

	var report := sc.execute_intent(intent, ActIntent.blank_report(unit))
	assert_int(_spy.move_calls).override_failure_message("execute_intent never asked the move door").is_equal(2)
	assert_bool(_spy.last_player).override_failure_message("execute_intent did not set player = true").is_true()
	assert_int(int(report.get("dangerous_models", 0))) \
		.override_failure_message("player Auto Advance detoured instead of crossing Dangerous ground as ordered").is_greater(0)
	assert_str("\n".join(sc.board_clamp_notes)).not_contains("sidesteps Dangerous ground").not_contains("stops before")
	var exec_landing := _at(unit)
	var door_landing: Array = _spy.last_units.get(unit.unit_id, [])
	assert_int(door_landing.size()).is_equal(5)
	for i in exec_landing.size():
		var off_door: float = ((exec_landing[i] as Vector3) - (door_landing[i] as Vector3)).length() / IN
		assert_float(off_door).override_failure_message("model %d differs from door landing by %.4f\"" % [i, off_door]).is_less(0.001)
		var off_prev: float = ((exec_landing[i] as Vector3) - (preview_landing[i] as Vector3)).length() / IN
		assert_float(off_prev).override_failure_message("model %d preview != execute by %.4f\"" % [i, off_prev]).is_less(0.001)


func test_core_search_decline_in_shipped_grade_holds_unit_with_one_line_and_no_gd_search(timeout := 120000) -> void:
	var sc := SoloHarness.start(_main, [2])
	_spy = SpyCore.new()
	_spy.decline_search = "stub core decline"
	sc._core_node = _spy
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var raiders := _armed_line(2, "Raiders", 0.0, 2, 24)
	_armed_line(1, "Guards", 16.0, 2, 12)
	sc.objectives_provider = func() -> Array: return [Vector3(0.0, 0.0, 8.0 * IN)]
	sc.objective_owner_of = func(_i: int) -> int: return 0
	var start := _at(raiders)
	var log_before: int = _main.battle_log.entries().size()
	CoreActivation.legacy.erase("plan_decline")

	var acted := await SoloHarness.activate_one_ai(_main)
	assert_object(acted).is_same(raiders)
	assert_int(int(sc.last_report.get("action", -1))) \
		.override_failure_message("declined shipped grade did not Hold: %s" % str(sc.last_report)).is_equal(AiDecision.Action.HOLD)
	assert_bool(bool(sc.last_report.get("moved", true))).is_false()
	assert_bool(bool(sc.last_report.get("can_shoot", true))).is_false()
	var now := _at(raiders)
	for i in start.size():
		assert_float(((now[i] as Vector3) - (start[i] as Vector3)).length()).is_less(1e-6)
	var plan_counts: Dictionary = CoreActivation.legacy.get("plan_decline", {})
	assert_int(int(plan_counts.get("rollout:used", 0))) \
		.override_failure_message("GDScript search ran on a shipped grade decline: %s" % str(plan_counts)).is_equal(0)
	var decline_lines: Array = _main.battle_log.entries().slice(log_before).filter(func(e: Dictionary) -> bool:
		var t := str(e["text"])
		return t.contains("Raiders holds") and t.contains("stub core decline"))
	assert_int(decline_lines.size()) \
		.override_failure_message("expected one battle-log line naming the decline reason, got %s" % str(_main.battle_log.entries().slice(log_before))) \
		.is_equal(1)

	# Control: after MV-12, a research preset (`planner_v1`) also holds on core decline without GDScript search.
	raiders.is_activated = false
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v1"))
	CoreActivation.legacy.erase("plan_decline")
	var picked := sc._planner_pick_unit([raiders])
	assert_object(picked).is_same(raiders)
	assert_int(int((CoreActivation.legacy.get("plan_decline", {}) as Dictionary).get("rollout:used", 0))).is_equal(0)
	assert_str(str(sc._planner_intent.get("declined", ""))).is_equal("stub core decline")
