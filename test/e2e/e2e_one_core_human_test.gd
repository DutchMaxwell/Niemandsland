extends GdUnitTestSuite
## One-core P4.0-7 (D5): a human activation saved mid-way restores from its Start. (The step-39 gate that compared the core's
## human volley with the table's own left with the table's player volley.)
## Real: the main scene, NmlCore, the save manager. Constructed: plain units.

const INCH := 0.0254
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 10, "rules": []}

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
	SoloHarness.instant(_main)   # tray faces from the seeded tray RNG, no physics settle
	SoloHarness.auto_saves(_main)
	SoloHarness.fast(_main)
	_main._autosave_controller.set_lesson_paused(true)   # a long run's periodic autosave would add its own log line


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## P4.0-7 (D5): a save taken mid-activation (a model moved, a casualty marked) stores the board from the activation's
## Start, and the load names the restart in ONE line. A save outside an activation carries neither (probe), and the AI
## body marks its start through the same save-manager seam (it opens no session).
func test_mid_activation_save_restores_the_activation_start(timeout := 120000) -> void:
	var att: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Saver", "models": 2, "x_in": 0.0}), RIFLE)
	var foe: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Foe", "models": 2, "x_in": 12.0}), RIFLE)
	for u in [att, foe]:
		_main.opr_army_manager.game_units[(u as GameUnit).unit_id] = u
	assert_bool(await _main.core_activation_start(att)).override_failure_message("fixture: no Start").is_true()
	var start: Vector3 = (att.models[0] as ModelInstance).node.global_position
	var path := "user://e2e_p407_mid_activation.nml"
	(att.models[0] as ModelInstance).node.global_position.x += 4.0 * INCH   # mid-step: the move
	(foe.models[0] as ModelInstance).node.set_meta("deleted", true)          # mid-volley: the casualty
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var row: Dictionary = (saved["game_units"] as Array).filter(func(u: Dictionary) -> bool: return str(u["unit_id"]) == att.unit_id)[0]
	assert_float(float((row["model_positions"][0] as Dictionary)["position"][0])) \
		.override_failure_message("the save stored the moved model, not the activation start").is_equal_approx(start.x, 0.0001)
	var foe_row: Dictionary = (saved["game_units"] as Array).filter(func(u: Dictionary) -> bool: return str(u["unit_id"]) == foe.unit_id)[0]
	assert_bool((foe_row["model_positions"][0] as Dictionary).has("deleted")) \
		.override_failure_message("the save stored the mid-volley casualty").is_false()
	assert_str(str((saved["game_state"] as Dictionary).get("core_activation_restart", ""))).is_equal("Saver")
	CoreActivation.close_session(_main, att.unit_id)   # the activation ended: later saves are ordinary (probe)
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	var plain: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_bool((plain["game_state"] as Dictionary).has("core_activation_restart")) \
		.override_failure_message("a save outside an activation carried the restart marker").is_false()
	assert_that(plain["game_units"]).is_equal(JSON.parse_string(JSON.stringify(_main.save_manager._serialize_game_units())))
	_main.battle_log.on_round_advanced(2)
	_main.save_manager._deserialize_game_state(saved["game_state"])
	_main._on_load_completed(0)
	var restart_lines: int = _main.battle_log.entries().filter(func(e: Dictionary) -> bool:
		return str(e["text"]) == "Saver: the activation restarts from its start.").size()
	assert_int(restart_lines).override_failure_message("the load wrote no (or not exactly one) restart line").is_equal(1)
	assert_bool(_main.battle_log.entries().any(func(e: Dictionary) -> bool:
		return "the activation restarts" in str(e["text"]) and e["round"] == 1)).is_true()
	_main.battle_log.on_unit_activated("Saver", "You")
	assert_int(_main.battle_log.entries()[-1]["round"]).is_equal(1)
	assert_bool(_main.battle_log.entries().any(func(e: Dictionary) -> bool:
		return "Round 2" in str(e["text"]) and e["round"] == 2)).is_true()
	assert_bool(CoreActivation.session_open(att.unit_id)).override_failure_message("the loaded activation is still open").is_false()
	_main.save_manager.note_activation_start("AiUnit")   # the AI body's start (no session)
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	var ai: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_main.save_manager.note_activation_end()
	assert_str(str((ai["game_state"] as Dictionary).get("core_activation_restart", ""))).is_equal("AiUnit")


## Use the autosave's signal and writer with a private path so the test cannot overwrite a player's slots.
func test_solo_next_round_closes_the_unit_before_the_round_save(timeout := 120000) -> void:
	var warriors := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Warriors", "models": 2, "x_in": 0.0}), RIFLE)
	var bots := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Bots", "models": 2, "x_in": -8.0}), RIFLE)
	ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Foe", "models": 2, "x_in": 12.0}), RIFLE)
	RoundHarness.set_ai_took_last(_main, true)
	await _main.core_activation_start(warriors)
	assert_bool(CoreActivation.session_open(warriors.unit_id)).is_true()
	var model := (warriors.models[0] as ModelInstance).node
	model.global_position.x += INCH
	var path := "user://solo_round_%d.nml" % Time.get_ticks_usec()
	_main.opr_army_manager.round_advanced.connect(func(_n: int) -> void:
		assert_int(_main.save_manager.save_game(path)).is_equal(OK), CONNECT_ONE_SHOT)

	await ArrivalFacade.next_round(_main)
	assert_int(_main.opr_army_manager.current_round).is_equal(2)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	assert_int(int(saved.game_state.current_round)).is_equal(2)
	assert_bool(saved.game_state.has("core_activation_restart")).is_false()
	var row: Dictionary = saved.game_units.filter(func(u: Dictionary) -> bool: return u.unit_id == warriors.unit_id)[0]
	assert_float(float(row.model_positions[0].position[0])).is_equal_approx(INCH, 0.0001)
	assert_bool(CoreActivation.session_open(warriors.unit_id)).is_false()
	await _main.core_activation_start(bots)
	assert_bool(CoreActivation.session_open(bots.unit_id)).is_true()


func _reply_unit(slot: int, title: String, x: float) -> GameUnit:
	var u := OPRApiClient.OPRUnit.new()
	u.name = title
	u.size = 1
	u.quality = 4
	u.defense = 4
	u.base_size_round = 32
	u.base_width_mm = 32
	u.base_depth_mm = 32
	u.game_system = "gf"
	return _main.opr_army_manager.create_runtime_unit({"opr_unit": u, "faction_folder": "ratmen_clans"},
		slot, [Vector3(x * INCH, 0, 0)], "spawn")


## A periodic save caught the computer after it spent the reply, before resolving the attack.
## The original save format named the unit but carried no remaining debt for that activation.
func test_loading_an_interrupted_reply_plays_the_named_unit_exactly_once(timeout := 120000) -> void:
	await _reload_reply(false)


func test_loading_the_saved_id_distinguishes_matching_army_names(timeout := 120000) -> void:
	await _reload_reply(true)


func _reload_reply(same_name: bool) -> void:
	var mgr = _main.opr_army_manager
	var acted := _reply_unit(1, "Scout", -12.0)
	var next := _reply_unit(1, "Tank" if same_name else "Walker", -6.0)
	var other := _reply_unit(2, "Guard", 6.0)
	var tank := _reply_unit(2, "Tank", 14.0)
	await _runner.simulate_frames(2)
	acted.activate(1)
	RoundHarness.set_ai_took_last(_main, false)
	mgr.rule_state["replied_ids"] = {acted.unit_id: 1}
	if same_name:
		_main.save_manager.note_activation_start(tank.get_name(), tank.unit_id)
	else:
		_main.save_manager.note_activation_start(tank.get_name())
	var path := "user://interrupted_reply_%d.nml" % Time.get_ticks_usec()
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	_main.save_manager.note_activation_end()
	RoundHarness.clear_controller(_main)
	SoloHarness.instant(_main, false)   # keep the first frame of the reply open for a click
	assert_int(await _main.save_manager.load_game(path)).is_equal(OK)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var waiting: GameUnit = mgr.get_game_unit_by_id(next.unit_id)
	assert_bool(await E2EBoot.start_activation(_main, waiting)).is_false()
	SoloHarness.instant(_main)
	var turns = preload("res://test/support/roll_off_facade.gd").new(_main)
	for i in 120:
		if not turns.ai_busy():
			break
		await get_tree().process_frame
	assert_bool(mgr.get_game_unit_by_id(tank.unit_id).is_activated).is_true()
	assert_bool(mgr.rule_state.ai_took_last_activation).is_true()
	assert_int(int(mgr.rule_state.get("pending_replies", 0))).is_zero()
	_main.save_manager.load_completed.emit(0)
	assert_bool(mgr.get_game_unit_by_id(other.unit_id).is_activated).is_false()
	assert_bool(mgr.get_game_unit_by_id(acted.unit_id).is_activated).is_true()
	assert_bool(mgr.get_game_unit_by_id(next.unit_id).is_activated).is_false()
	assert_bool(await E2EBoot.start_activation(_main, waiting)).is_true()


func test_restarting_a_saved_charge_forgets_the_discarded_move(timeout := 90000) -> void:
	const Flow := preload("res://test/e2e/school_flow.gd")
	assert_int(await _main.save_manager.load_game("res://assets/tutorial/scenarios/s06_melee.nml")).is_equal(OK)
	var army: OPRArmyManager = _main.opr_army_manager
	var unit := army.get_game_units_for_player(1)[0]
	var start: Vector3 = unit.models[0].node.global_position
	Flow.select(_main, unit)
	assert_bool(await _main.core_activation_start(unit)).is_true()
	Flow.set_mode(_main, ObjectManager.MovementCap.CHARGE)
	await Flow.drag(_main, get_tree(), unit, 0.0, -3.0)
	var path := "user://saved_charge_%d.nml" % Time.get_ticks_usec()
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	_main.move_trails.clear_all()   # Hiding the chalk alone must keep the live movement guard.
	assert_array(_main.move_trails.ledger.entries_for_unit(unit.unit_id)).is_not_empty()
	assert_bool(CoreActivation.has_moved(_main, unit)).is_true()

	assert_int(await _main.save_manager.load_game(path)).is_equal(OK)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var restored := army.get_game_unit_by_id(unit.unit_id)
	assert_object(restored).is_not_null()
	Flow.select(_main, restored)
	assert_bool(await _main.core_activation_start(restored)).is_true()
	assert_vector(restored.models[0].node.global_position).is_equal_approx(start, Vector3.ONE * 0.0001)
	assert_bool(CoreActivation.has_moved(_main, restored)).override_failure_message(
		"Charge asks to reset a move already undone by loading the activation start").is_false()
	await Flow.drag(_main, get_tree(), restored, 0.0, -2.0)
	assert_array(_main.move_trails.ledger.entries_for_unit(restored.unit_id)).is_not_empty()
	assert_bool(CoreActivation.has_moved(_main, restored)).is_true()
