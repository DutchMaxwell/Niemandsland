extends GdUnitTestSuite
## The LOS seam at the door (`EPOCH_119_RULE_SIGHT`): a rule gate that names line of sight asks the core's per-model sight on
## the live board. Before, the core read only a `los_pairs` matrix that no door capture sends, so the gate was open in the
## game: a vs-target Mark landed through a wall. (Surprise Attack's case, U-2, is in `core_surprise_door_test.gd`.)
## Real: the main scene, NmlCore, the door (`CoreActivation.capture` + `drive`), the board's sight volumes. Constructed: gf
## units in columns, a container wall placed as a free terrain piece (`sandbox_shapes_provider`, read by the overlay and the
## core's board alike).
## RED on main: behind the wall the Mark lands.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const INCH := 0.0254
const SIDE := {"quality": 3, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf", "rules": []}
const MORTAR := {"name": "Mortar", "range_in": 30, "attacks": 1, "count": 3, "rules": ["Indirect"]}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	_wall_off()
	SoloHarness.instant(_main)
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A container wall (a free terrain piece) centred at `c_in`, half extents `he_in`, in inches on the table's x / z.
func _wall(c_in: Vector2, he_in: Vector2) -> void:
	var o = _main.terrain_overlay
	var box := {"type": int(o.TerrainType.CONTAINER), "c": c_in * INCH, "he": he_in * INCH, "yaw": 0.0}
	o.sandbox_shapes_provider = func() -> Array: return [box]
	o._sight_dirty = true


func _wall_off() -> void:
	if _main == null or _main.terrain_overlay == null:
		return
	_main.terrain_overlay.sandbox_shapes_provider = Callable()
	_main.terrain_overlay._sight_dirty = true


func _unit(player: int, unit_name: String, x_in: float, models: int, rules: Array, faction: String, weapon: Dictionary) -> GameUnit:
	return ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": unit_name, "models": models, "x_in": x_in,
		"faction_folder": faction, "rules": rules}, true), weapon)


## (i) A player's Indirect volley at a foe 12" away, the shooter carrying the Furious Mark ("pick one enemy unit within 18" in
## line of sight"). Behind a wall the volley is still legal (Indirect), but the Mark has no target in sight.
func _mark_count(wall: bool, seed_n: int) -> int:
	if wall:
		_wall(Vector2(6.0, 1.2), Vector2(0.5, 5.0))
	var att := _unit(1, "Spotters", 0.0, 3, ["Furious Mark"], "rebel_guerrillas", MORTAR)
	var foe := _unit(2, "Foe", 12.0, 3, [], "rebel_guerrillas", {})
	_main.seed_tray_rng(seed_n)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
	var lines: Array = []
	var tap := Harness._line_tap(lines)
	_main.battle_log.entry_added.connect(tap)
	var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att, t, false)
	_main.battle_log.entry_added.disconnect(tap)
	# Count placements on this foe even if the volley spends the Mark in the same activation.
	var marks := lines.filter(func(line: String) -> bool: return line.contains("Furious Mark on Foe is ACTIVE"))
	assert_str(str(r.get("step", ""))).override_failure_message("seed %d wall %s: %s" % [seed_n, wall, r]).is_equal("done")
	Harness._free_units(_main, [att, foe])
	CoreActivation.reset_all(_main)
	_wall_off()
	await _main.get_tree().process_frame
	return marks.size()


@warning_ignore('unused_parameter')
func test_a_players_indirect_volley_marks_no_foe_it_cannot_see(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	for s in 3:
		assert_int(await _mark_count(false, s)).override_failure_message("seed %d: in the open the Mark lands" % s).is_equal(1)
		assert_int(await _mark_count(true, s)).override_failure_message("seed %d: behind the wall the Mark must not land" % s).is_equal(0)


func _drive_cover_volley(att_name: String, att_models: int, weapon: Dictionary, foe_models: int,
		wall_c_in: Vector2, wall_he_in: Vector2, seed_n: int) -> Array:
	_wall(wall_c_in, wall_he_in)
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": att_name, "models": att_models,
		"x_in": 0.0, "quality": 2, "faction_folder": "battle_brothers", "rules": []}, true), weapon)
	var foe := _unit(2, "Foe", 12.0, foe_models, [], "battle_brothers", {})
	_main.seed_tray_rng(seed_n)
	var before: int = (_main.battle_log.entries() as Array).size()
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
	var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att, t, false)
	assert_str(str(r.get("step", ""))).override_failure_message("%s: %s" % [att_name, r]).is_equal("done")
	var lines: Array = []
	for e in (_main.battle_log.entries() as Array).slice(before):
		lines.append(str((e as Dictionary).get("text", "")))
	Harness._free_units(_main, [att, foe])
	CoreActivation.reset_all(_main)
	_wall_off()
	await _main.get_tree().process_frame
	return lines


## #1937 played-path proof at the live table door: a container hides 3 of 5 models -> +1 Defense cover, lifted by held
## 3.6 Indirect; a Takedown pick behind a container gets +1 Defense, and held 3.6 Indirect lifts it from epoch 141.
@warning_ignore('unused_parameter')
func test_cover_from_container_indirect_lift_and_takedown_at_the_door(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var epoch_was := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 141
	var rifle := {"name": "Rifle", "range_in": 24, "attacks": 4, "count": 3, "rules": []}
	var plain := await _drive_cover_volley("Gunners", 3, rifle, 5, Vector2(10.5, 1.2), Vector2(0.4, 1.5), 11)
	assert_bool(plain.any(func(l: String) -> bool: return l.contains("Cover: Foe is behind a sight blocker from Gunners (3 of 5 models) - +1 Defense"))).override_failure_message("container screen line: %s" % [plain]).is_true()
	assert_bool(plain.any(func(l: String) -> bool: return l.contains("Foe is in cover: +1 Defense (saves on 3+)"))).override_failure_message("container +1 Defense: %s" % [plain]).is_true()

	var mortar := {"name": "Mortar", "range_in": 24, "attacks": 4, "count": 3, "rules": ["Indirect"]}
	var ind := await _drive_cover_volley("Mortars", 3, mortar, 5, Vector2(10.5, 1.2), Vector2(0.4, 1.5), 11)
	assert_bool(ind.any(func(l: String) -> bool: return l.contains("Indirect: Mortar ignores Foe's cover from sight blockers"))).override_failure_message("Indirect lift line: %s" % [ind]).is_true()
	assert_bool(ind.any(func(l: String) -> bool: return l.contains("Foe is in cover: +1 Defense"))).override_failure_message("container cover must be lifted: %s" % [ind]).is_false()

	var sniper := {"name": "Sniper", "range_in": 24, "attacks": 6, "count": 1, "rules": ["Takedown"]}
	var td_plain := await _drive_cover_volley("Snipers", 1, sniper, 3, Vector2(10.5, 1.05), Vector2(0.4, 0.4), 11)
	assert_bool(td_plain.any(func(l: String) -> bool: return l.contains("Takedown (Sniper)") and l.contains("in cover: +1 Defense") and l.contains("saves on 3+"))).override_failure_message("plain Takedown behind container gets 3+: %s" % [td_plain]).is_true()

	var ind_sniper := {"name": "Indirect Sniper", "range_in": 24, "attacks": 6, "count": 1, "rules": ["Takedown", "Indirect"]}
	var td_ind := await _drive_cover_volley("IndSnipers", 1, ind_sniper, 3, Vector2(10.5, 1.05), Vector2(0.4, 0.4), 11)
	assert_bool(td_ind.any(func(l: String) -> bool: return l.contains("Indirect: Indirect Sniper ignores Foe's cover from sight blockers"))).override_failure_message("Takedown Indirect lift line: %s" % [td_ind]).is_true()
	assert_bool(td_ind.any(func(l: String) -> bool: return l.contains("Takedown (Indirect Sniper)") and l.contains("no cover of its own") and l.contains("saves on 4+"))).override_failure_message("Takedown Indirect lifts container cover -> 4+: %s" % [td_ind]).is_true()

	AiActRecorder.rules_epoch = 140
	var td_old := await _drive_cover_volley("IndSnipers", 1, ind_sniper, 3, Vector2(10.5, 1.05), Vector2(0.4, 0.4), 11)
	assert_bool(td_old.any(func(l: String) -> bool: return l.contains("Takedown (Indirect Sniper)") and l.contains("in cover: +1 Defense") and l.contains("saves on 3+"))).override_failure_message("pre-141 keeps legacy Takedown cover -> 3+: %s" % [td_old]).is_true()
	AiActRecorder.rules_epoch = epoch_was
