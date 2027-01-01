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
## 5) A joined unit: only the members that have the rule are set down, marked and recorded, and a refused spot costs neither the
##    activation nor the walk.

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


const DUMP := "user://joined_landing_acts"

## The computer's whole activation of a joined unit: two models of the Squad at -10 in (z 0 and 1.2), the Captain at z -1.2, `rules` by
## member. `plan` = the planner's landing (inches), Vector2.INF = no plan: the unit walks and cover lies between -1 and 2 in.
## Returns {"at": {member: [end of each model, inches]}, "marks": {member: end noted for him, inches}, "rows": who is on record as placed, ...}.
func _run_joined(rules: Dictionary, plan: Vector2, opts := {}) -> Dictionary:
	var epoch := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = opts.get("epoch", AiActRecorder.EPOCH_JOINED_EXTRA_MOVES)
	var gun := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
	var side := {"quality": 4, "defense": 4, "tough": 3, "z_step_in": 1.2, "game_system": "aof", "faction_folder": opts.get("faction", "ghostly_undead")}
	var made := {}
	for row: Array in [["Squad", 2, 2, -10.0, 0.0], ["Captain", 2, 1, -10.0, -1.2], ["Def", 1, 1, opts.get("foe", 12.0), 0.0]]:
		var u := ParityTable._make_unit(_main, side.merged({"player": row[1], "name": row[0], "models": row[2], "x_in": row[3],
			"rules": Array(str(rules.get(row[0], "")).split(", ", false))}, true), gun)
		for i in u.models.size():
			u.models[i].node.global_position = Vector3(row[3], 0.0, row[4] + 1.2 * i) * IN2M
		made[row[0]] = u
	var squad: GameUnit = made.Squad
	EquipmentDistributor.attach_hero_to_unit(made.Captain, squad)
	if opts.get("fallen", false):   # then the Captain acts himself
		for m: ModelInstance in squad.models:
			m.wounds_current = 0
			m.is_alive = false
		squad = made.Captain
	if not rules.is_empty():   # a mark from his last activation: it does not count in this one
		made.Captain.unit_properties["teleport_used_this_activation"] = true
	var sc: SoloController = _main.solo_controller
	sc._core_header_done = false   # the core hears the epoch with the header
	var terrain: Callable = sc.terrain_type_at
	sc._peeked_unit = squad
	if plan != Vector2.INF:
		sc.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
		sc._planner_intent = {"unit": squad, "round": sc._current_round(), "target": null, "expectation": {"before": 0.43, "after": 0.44}, "why": "hold",
			"action": {"kind": CORE_REPOSITION_KIND, "unit": squad.unit_id, "dest": Vector3(plan.x, 0.0, plan.y) * IN2M}}
	else:
		sc.terrain_type_at = func(p: Vector3) -> int:
			return TerrainRules.TerrainType.RUINS if p.x >= -1.0 * IN2M and p.x <= 2.0 * IN2M else TerrainRules.TerrainType.NONE
	if opts.has("ground"):   # func(place in inches) -> type
		sc.terrain_type_at = func(p: Vector3) -> int: return opts.ground.call(Vector2(p.x, p.z) / IN2M)
	if opts.get("hurt", false):   # the last one of the Squad has one wound left
		made.Squad.models[1].wounds_current = 1
	var dump := ProjectSettings.globalize_path(DUMP)
	DirAccess.make_dir_recursive_absolute(dump)
	AiActRecorder.close()
	OS.set_environment("NML_ACT_DUMP", dump)
	AiActRecorder._checked = false
	assert_bool(AiActRecorder.active()).is_true()
	AiActRecorder._header_written = true   # the plan is given, so no search opens the file
	_main.seed_tray_rng(0)
	var before := [CoreActivation.ai_runs, CoreActivation.ai_refusals, _held_beats()]
	var lines: Array = []
	var tap: Callable = Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	AiActRecorder.close()
	OS.set_environment("NML_ACT_DUMP", "")
	var out := {"at": {}, "marks": {}, "rows": [], "lines": lines, "runs": [CoreActivation.ai_runs - before[0], CoreActivation.ai_refusals - before[1],
		_held_beats() - before[2]]}
	for title: String in ["Squad", "Captain"]:
		var u: GameUnit = made[title]
		out.at[title] = u.models.filter(func(m: ModelInstance) -> bool: return m.is_alive).map(func(m: ModelInstance) -> Vector2: return Vector2(m.node.global_position.x, m.node.global_position.z) / IN2M)
		if u.unit_properties.get("teleport_used_this_activation", false):
			out.marks[title] = u.unit_properties.get("teleport_to", Vector2.INF) / IN2M
	for line in FileAccess.get_file_as_string(DUMP.path_join("acts.jsonl")).split("\n", false):
		var row: Dictionary = JSON.parse_string(line)
		if row.get("tag") == "placed":
			assert_int(int(row.act)).is_equal(sc.move_act_seq())
			out.rows.append("Squad" if row.unit == made.Squad.unit_id else "Captain" if row.unit == made.Captain.unit_id else "?")
	DirAccess.remove_absolute(dump.path_join("acts.jsonl"))
	sc.terrain_type_at = terrain
	sc._peeked_unit = null
	sc._planner_intent = {}
	AiActRecorder.rules_epoch = epoch
	Harness._free_units(_main, made.values())
	await _main.get_tree().process_frame
	return out


func _stands(got: Array, want: Array, why: String) -> void:
	assert_int(got.size()).is_equal(want.size())
	for i in mini(got.size(), want.size()):
		assert_float((got[i] as Vector2).distance_to(want[i])).override_failure_message("%s: model %d at %s, not %s" % [why, i, got[i], want[i]]).is_less(0.01)


func test_a_joined_unit_sets_down_marks_and_records_who_has_the_rule() -> void:
	var old := AiActRecorder.EPOCH_JOINED_EXTRA_MOVES - 1
	# rules, the planner's end for the middle of the first who goes, options, ends of the Squad, end of the Captain, marks, rows
	for row: Array in [
			[{"Captain": "Ethereal"}, Vector2(-8.5, 0.6), {}, [Vector2(-10, 0), Vector2(-10, 1.2)], Vector2(-8.5, 0.6), {"Captain": Vector2(-8.5, 0.6)}, ["Captain"]],
			[{"Squad": "Ethereal"}, Vector2(-8.5, 0.0), {}, [Vector2(-8.5, -0.6), Vector2(-8.5, 0.6)], Vector2(-10, -1.2), {"Squad": Vector2(-8.5, 0.0)}, ["Squad"]],
			[{"Squad": "Ethereal", "Captain": "Ethereal"}, Vector2(-5, 0.6), {}, [Vector2(-5, 0), Vector2(-5, 1.2)], Vector2(-5, -1.2),
				{"Squad": Vector2(-5, 0.6), "Captain": Vector2(-5, -1.2)}, ["Squad", "Captain"]],
			[{"Squad": "Ethereal"}, Vector2(-5, 0.6), {"epoch": old}, [Vector2(-5, 0), Vector2(-5, 1.2)], Vector2(-5, -1.2), {"Squad": Vector2(-5, 0.6)}, []]]:
		var got := await _run_joined(row[0], row[1], row[2])
		var tag := "%s %s %s" % [row[0], row[2], got.lines]
		assert_array(got.runs).override_failure_message(tag).is_equal([1, 0, 0])
		_stands(got.at.Squad, row[3], tag)
		_stands(got.at.Captain, [row[4]], tag)
		assert_array(got.marks.keys()).override_failure_message(tag).is_equal(row[5].keys())
		_stands(got.marks.values(), row[5].values(), "marks " + tag)
		assert_array(got.rows).override_failure_message(tag).is_equal(row[6])


## The Squad loses a model to Dangerous ground before it is set down: the middle of who is left goes to the planned spot, and the Captain's mark
## names the place where he really stands.
func test_a_loss_before_the_landing_moves_the_captains_mark_too() -> void:
	var ground := func(p: Vector2) -> int: return TerrainRules.TerrainType.DANGEROUS if p.y > 0.9 and p.x < -9.0 else TerrainRules.TerrainType.NONE
	var got := await _run_joined({"Squad": "Ethereal", "Captain": "Ethereal"}, Vector2(-8, 0.6), {"hurt": true, "ground": ground})
	assert_array(got.runs).override_failure_message(str(got.lines)).is_equal([1, 0, 0])
	assert_array(got.at.Squad).override_failure_message("one of the Squad fell: %s" % [got.lines]).has_size(1)
	_stands(got.at.Squad, [Vector2(-8, 0.6)], str(got.lines))
	_stands(got.at.Captain, [Vector2(-8, -0.6)], str(got.lines))
	assert_array(got.marks.keys()).is_equal(["Squad", "Captain"])
	_stands(got.marks.values(), [Vector2(-8, 0.6), Vector2(-8, -0.6)], "marks")


## The unit walks, is set down together and shoots; then the Captain alone steps away (Hit & Run Shooter) from Dangerous ground that asks for a
## test, and the core tells where both stand once more. The marks name the jump, as its two log lines do, not the step.
func test_a_later_step_of_the_captain_leaves_the_marks_of_the_jump_alone() -> void:
	var ground := func(p: Vector2) -> int:
		if p.y < -0.8 and p.x > -5.0: return TerrainRules.TerrainType.DANGEROUS
		return TerrainRules.TerrainType.RUINS if p.x >= -2.0 and p.x <= 2.0 else TerrainRules.TerrainType.NONE
	var got := await _run_joined({"Squad": "Teleport", "Captain": "Teleport, Hit & Run Shooter"}, Vector2.INF,
		{"foe": 16.0, "faction": "wood_elves", "ground": ground})
	assert_array(got.runs).override_failure_message(str(got.lines)).is_equal([1, 0, 0])
	assert_array(got.marks.keys()).override_failure_message(str(got.lines)).is_equal(["Squad", "Captain"])
	var spot := RegEx.create_from_string("landing centroid \\((-?[0-9.]+), (-?[0-9.]+)\\) m")   # the log rounds to a centimetre
	for title: String in got.marks:
		var said := spot.search("".join(got.lines.filter(func(l: String) -> bool: return l.contains("%s: Teleport repositions" % title))))
		assert_object(said).override_failure_message("%s was not set down: %s" % [title, got.lines]).is_not_null()
		var landed := Vector2(float(said.get_string(1)), float(said.get_string(2))) / IN2M if said != null else Vector2.INF
		assert_float(got.marks[title].distance_to(landed)).override_failure_message("%s: mark %s, landing %s" % [title, got.marks[title], landed]).is_less(0.3)
		if title == "Captain":
			assert_float(got.at.Captain[0].distance_to(landed)).override_failure_message("he steps away: %s" % [got.lines]).is_greater(0.8)


## The Squad has fallen: the Captain acts as a unit of his own, with his own mark. A record names members only where somebody could stay.
func test_the_captain_of_a_fallen_squad_lands_as_a_unit_of_his_own() -> void:
	var got := await _run_joined({"Captain": "Ethereal"}, Vector2(-5, -1.2), {"fallen": true})
	assert_array(got.runs).override_failure_message(str(got.lines)).is_equal([1, 0, 0])
	_stands(got.at.Captain, [Vector2(-5, -1.2)], str(got.lines))
	assert_array(got.rows).is_empty()
	assert_array(got.marks.keys()).is_equal(["Captain"])
	_stands(got.marks.values(), [Vector2(-5, -1.2)], "mark")


## The planned spot is taken: nobody lands, no mark, no row, one line says why, and the unit still shoots.
func test_a_refused_spot_costs_a_joined_unit_neither_its_activation_nor_a_mark() -> void:
	var got := await _run_joined({"Captain": "Ethereal"}, Vector2(-8.5, 0.6), {"foe": -7.5})
	assert_array(got.runs).override_failure_message(str(got.lines)).is_equal([1, 0, 0])
	_stands(got.at.Captain, [Vector2(-10, -1.2)], str(got.lines))
	assert_dict(got.marks).is_empty()
	assert_array(got.rows).is_empty()
	assert_int(got.lines.filter(func(l: String) -> bool: return l.contains("keeps its position")).size()).override_failure_message(str(got.lines)).is_equal(1)
	assert_bool(got.lines.any(func(l: String) -> bool: return l.contains("Rifle at Def"))).override_failure_message(str(got.lines)).is_true()


## No spot leaves the unit together and better off: it walks where it walks without the rule.
func test_without_a_spot_the_joined_unit_walks_as_without_the_rule() -> void:
	var plain := await _run_joined({}, Vector2.INF, {"foe": 16.0})
	var got := await _run_joined({"Captain": "Ethereal"}, Vector2.INF, {"foe": 16.0})
	assert_array(got.runs).override_failure_message(str(got.lines)).is_equal([1, 0, 0])
	assert_bool(got.at.Squad[0].x > -9.0).override_failure_message("fixture: the unit did not walk: %s" % [got.at]).is_true()
	assert_bool(got.lines.any(func(l: String) -> bool: return l.contains("Ethereal"))).override_failure_message("the rule was not asked: %s" % [got.lines]).is_true()
	assert_dict(got.at).is_equal(plain.at)
	assert_dict(got.marks).is_empty()
	assert_array(got.rows).is_empty()
