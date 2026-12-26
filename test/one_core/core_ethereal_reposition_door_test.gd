extends GdUnitTestSuite
## Red-first door proof for planner REPOSITION (core `sim::REPOSITION == 5`, emitted for standalone Ethereal):
## 1) AoFS (`shadow_stalkers`) and AoF (`ghostly_undead`): a cached rollout intent with `kind == 5` and a legal
##    `dest` maps to `HOLD` + `teleport_to` + `teleport_space`, runs through the core AI door (`ai_runs == 1`,
##    `held_beats == 0`), moves the unit to `dest` within 0.01", stamps the teleport ledger, and logs the
##    Ethereal reposition line with no `"?"` action verb.
## 2) Blocked landing: when the planned `dest` falls inside an enemy unit's 1" spacing disc, the core's
##    `teleport_space` check keeps the unit in place and logs one named decline line (`held_beats == 0`).
## 3) Armed Ethereal unit: because `REPOSITION` maps to `HOLD` ("before attacking"), a placed Ethereal unit with
##    a ranged weapon and a target in range still fires its volley after the placement.
## 4) Moved-state semantics: an Ethereal placement on `HOLD` is not a move action — `moved_round` and
##    `act_moved_round` remain unstamped, and an `Indirect` gun fires as held without the moved `-1` penalty.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const DICE := "user://ethereal_reposition_door_dice"
const IN2M := 0.0254
const CORE_REPOSITION_KIND := 5

const CASES := [
	["aofs", "shadow_stalkers", "Phantom Champion"],
	["aof", "ghostly_undead", "Spectre"],
]

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	CoreActivation.legacy.clear()
	CoreActivation.legacy_sets.clear()
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	RosterSweep.arm(_main, ProjectSettings.globalize_path(DICE))
	CoreActivation.ai_runs = 0
	CoreActivation.ai_refusals = 0


func after_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	CoreActivation.legacy.clear()
	CoreActivation.legacy_sets.clear()
	RosterSweep.disarm(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _held_beats() -> int:
	return int((CoreActivation.legacy.get("held_beats", {}) as Dictionary).get("_all", 0))


const MELEE_WEAPON := {"name": "Master Great Weapon", "range_in": 0, "attacks": 3, "count": 1, "rules": []}

func _run_reposition(sys: String, faction: String, unit_name: String, dest_x_in: float, foe_x_in: float,
		weapon: Dictionary = MELEE_WEAPON) -> Dictionary:
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": sys, "faction_folder": faction}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": unit_name, "models": 1, "x_in": -10.0, "rules": ["Ethereal"]}, true), weapon)
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 1, "x_in": foe_x_in, "rules": []}, true), {})
	var sc: SoloController = _main.solo_controller
	sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	sc._peeked_unit = att
	var dest := Vector3(dest_x_in * IN2M, 0.0, 0.0)
	sc._planner_intent = {
		"unit": att,
		"round": sc._current_round(),
		"target": null,
		"action": {"kind": CORE_REPOSITION_KIND, "unit": att.unit_id, "dest": dest},
		"expectation": {"before": 0.43, "after": 0.44},
		"why": "%s: hold" % unit_name,
	}
	_main.seed_tray_rng(0)
	var runs_before := CoreActivation.ai_runs
	var refusals_before := CoreActivation.ai_refusals
	var held_before := _held_beats()
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	var pos: Vector3 = (att.models[0] as ModelInstance).node.global_position
	var out := {
		"ran": CoreActivation.ai_runs - runs_before,
		"refusals": CoreActivation.ai_refusals - refusals_before,
		"held_beats": _held_beats() - held_before,
		"pos": pos,
		"used": bool(att.unit_properties.get("teleport_used_this_activation", false)),
		"to": att.unit_properties.get("teleport_to", Vector2.INF),
		"moved_round": int(att.unit_properties.get("moved_round", -1)),
		"act_moved_round": int(att.unit_properties.get("act_moved_round", -1)),
		"current_round": int(_main.opr_army_manager.current_round),
		"lines": lines,
	}
	Harness._free_units(_main, [att, foe])
	sc._peeked_unit = null
	sc._planner_intent = {}
	await _main.get_tree().process_frame
	return out


func test_planner_reposition_maps_to_core_ethereal_hold_in_aofs_and_aof() -> void:
	for row in CASES:
		var sys := str(row[0])
		var faction := str(row[1])
		var unit_name := str(row[2])
		var res := await _run_reposition(sys, faction, unit_name, -5.0, 12.0)
		var tag := "%s/%s" % [sys, unit_name]
		var lines: Array = res["lines"]
		assert_int(int(res["ran"])).override_failure_message("%s: core did not run (lines=%s)" % [tag, lines]).is_equal(1)
		assert_int(int(res["refusals"])).override_failure_message("%s: core refused" % tag).is_equal(0)
		assert_int(int(res["held_beats"])).override_failure_message("%s: Ethereal must not be held (lines=%s)" % [tag, lines]).is_equal(0)
		assert_bool(lines.any(func(l: String) -> bool: return l.contains(" ? ("))).override_failure_message("%s: unknown '?' action verb logged" % tag).is_false()
		assert_bool(lines.any(func(l: String) -> bool: return l.contains("Ethereal is held"))).override_failure_message("%s: Ethereal held line logged" % tag).is_false()
		assert_bool(lines.any(func(l: String) -> bool: return l.contains("Ethereal repositions within 6\""))).override_failure_message("%s: expected Ethereal reposition line (lines=%s)" % [tag, lines]).is_true()
		assert_bool(bool(res["used"])).override_failure_message("%s: teleport_used_this_activation not stamped" % tag).is_true()
		var pos: Vector3 = res["pos"]
		var gap_in: float = Vector2(pos.x, pos.z).distance_to(Vector2(-5.0 * IN2M, 0.0)) / IN2M
		assert_float(gap_in).override_failure_message("%s: model did not land at dest (gap=%.3f in)" % [tag, gap_in]).is_less_equal(0.01)


func test_planner_reposition_blocked_landing_stays_and_logs_decline() -> void:
	# Enemy stands at -4.5" (0.5" from the planned -5.0" landing -> blocked by 1" enemy spacing disc).
	var res := await _run_reposition("aofs", "shadow_stalkers", "Phantom Champion", -5.0, -4.5)
	var lines: Array = res["lines"]
	assert_int(int(res["ran"])).override_failure_message("core did not run (lines=%s)" % [lines]).is_equal(1)
	assert_int(int(res["refusals"])).override_failure_message("core refused").is_equal(0)
	assert_int(int(res["held_beats"])).override_failure_message("blocked reposition must decline cleanly, not hold (lines=%s)" % [lines]).is_equal(0)
	assert_bool(bool(res["used"])).override_failure_message("blocked landing must not stamp teleport_used").is_false()
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("keeps its position - the landing is blocked or out of range"))).override_failure_message(
		"expected core blocked-landing decline line (lines=%s)" % [lines]).is_true()
	var pos: Vector3 = res["pos"]
	var drift_in: float = Vector2(pos.x, pos.z).distance_to(Vector2(-10.0 * IN2M, 0.0)) / IN2M
	assert_float(drift_in).override_failure_message("blocked unit must stay at origin (drift=%.3f in)" % drift_in).is_less_equal(0.01)


func test_planner_reposition_with_gun_in_range_still_shoots() -> void:
	# Ethereal places "before attacking": on HOLD a unit with a 12" gun and Def 10" away (5" after placement) still fires.
	var gun := {"name": "Umbral Wand", "range_in": 12, "attacks": 2, "count": 1, "rules": []}
	var res := await _run_reposition("aofs", "shadow_stalkers", "Spectre", -5.0, 0.0, gun)
	var lines: Array = res["lines"]
	assert_int(int(res["ran"])).override_failure_message("core did not run (lines=%s)" % [lines]).is_equal(1)
	assert_int(int(res["refusals"])).override_failure_message("core refused").is_equal(0)
	assert_int(int(res["held_beats"])).override_failure_message("Ethereal must not be held (lines=%s)" % [lines]).is_equal(0)
	assert_bool(bool(res["used"])).override_failure_message("Ethereal did not reposition").is_true()
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("Ethereal repositions within 6\""))).override_failure_message(
		"expected Ethereal reposition line (lines=%s)" % [lines]).is_true()
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("fires Umbral Wand at Def"))).override_failure_message(
		"expected armed Ethereal unit to fire after Hold placement (lines=%s)" % [lines]).is_true()


func test_planner_reposition_does_not_count_as_moved() -> void:
	# Ethereal placement on HOLD is not a move action: moved_round / act_moved_round stay unstamped, and an Indirect
	# weapon fires at plain Quality 4+ (no -1 to hit from moving).
	var gun := {"name": "Ghost Mortar", "range_in": 18, "attacks": 2, "count": 1, "rules": ["Indirect"]}
	var res := await _run_reposition("aofs", "shadow_stalkers", "Spectre", -5.0, 2.0, gun)
	var lines: Array = res["lines"]
	assert_int(int(res["ran"])).override_failure_message("core did not run (lines=%s)" % [lines]).is_equal(1)
	assert_int(int(res["refusals"])).override_failure_message("core refused").is_equal(0)
	assert_int(int(res["held_beats"])).override_failure_message("Ethereal must not be held (lines=%s)" % [lines]).is_equal(0)
	assert_bool(bool(res["used"])).override_failure_message("Ethereal did not reposition").is_true()
	assert_int(int(res["moved_round"])).override_failure_message("Ethereal Hold placement must not stamp moved_round").is_not_equal(int(res["current_round"]))
	assert_int(int(res["act_moved_round"])).override_failure_message("Ethereal Hold placement must not stamp act_moved_round").is_not_equal(int(res["current_round"]))
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("fires Ghost Mortar at Def"))).override_failure_message(
		"expected Indirect weapon to fire (lines=%s)" % [lines]).is_true()
	assert_bool(lines.any(func(l: String) -> bool: return l.contains("hits (4+)"))).override_failure_message(
		"expected Indirect gun to roll on 4+ without moved -1 penalty (lines=%s)" % [lines]).is_true()
