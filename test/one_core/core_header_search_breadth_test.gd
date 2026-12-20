extends GdUnitTestSuite
## The game header is sent once per game and carries the planner's search knobs (`_apply_aifix`: the brain's
## breadth as `top_k`, table fidelity, hero fold). When the move door (`CoreActivation.capture_sc`) sends it first -
## a human or the other AI acts before the planner's first pick - that header is built BEFORE `_apply_aifix`, and the
## core used to search the whole game at the default `top_k` 10 instead of the preset's breadth (128).
## Real: the main scene, NmlCore, the AI body. Constructed: one AI unit and one human unit; the breadth is forced
## through `NML_BRAIN_BREADTH` so the case does not depend on the packed brain being present.
## RED on main: `test_a_header_the_move_door_sent_first_carries_the_planner_breadth` reads top_k 10 after the
## planner's first pick.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "dark_elf_raiders", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []}
const BREADTH := 128

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	OS.set_environment("NML_BRAIN_BREADTH", str(BREADTH))
	AiPlanner.brain_breadth = 0   # no planner pick yet: the state a game starts in
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	SoloHarness.pin_grade(_main, 2, "planner_v0")
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	CoreActivation.legacy.clear()


func after_test() -> void:
	OS.unset_environment("NML_BRAIN_BREADTH")
	# `_apply_aifix` stamps planner and BattleSim statics; pin them back for the suites after this one.
	AiPlanner.brain_breadth = 0
	AiPlanner.brain_knobs = false
	AiPlanner.leaf_opener = false
	AiPlanner.points_strength = false
	AiPlanner.table_fidelity = false
	AiPlanner.opener_by_finish = false
	AiPlanner.no_end_threat = false
	BattleSim.hero_fold = false
	BattleSim.morale_by_probability = false
	BattleSim.reply_v2 = false
	BattleSim.reply_skip_activated = false
	BattleSim.reply_hold_gate = false
	CoreActivation.legacy.clear()
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _units() -> void:
	ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Planner", "models": 5, "x_in": -10.0}, true), RIFLE)
	ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Humans", "models": 5, "x_in": 8.0}, true), RIFLE)
	_main.opr_army_manager.current_round = 1
	_main.seed_tray_rng(1)


func _core_top_k() -> int:
	return int((_main.solo_controller as SoloController)._core_node_ready().header_digest().get("top_k", -1))


@warning_ignore('unused_parameter')
func test_a_header_the_move_door_sent_first_carries_the_planner_breadth(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	_units()
	var sc: SoloController = _main.solo_controller
	# The human opens: the move door captures the board before any planner pick and sends the header.
	var h := CoreActivation.capture_sc(sc)
	assert_int(h).override_failure_message("the move door's capture sends the header").is_not_equal(0)
	sc._core_node_ready().release(h)
	var before := _core_top_k()
	assert_int(before).override_failure_message("the move door's header predates the planner's breadth (core top_k %d)" % before) \
		.is_equal(AiPlanner.top_k_default())
	await SoloHarness.activate_one_ai(_main)
	var after := _core_top_k()
	assert_int(after).override_failure_message("after the planner's first pick the core searches at the preset's breadth %d (core top_k %d)" % [BREADTH, after]) \
		.is_equal(BREADTH)


@warning_ignore('unused_parameter')
func test_a_header_the_planner_sent_first_is_unchanged(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	_units()
	var sc: SoloController = _main.solo_controller
	await SoloHarness.activate_one_ai(_main)
	assert_int(_core_top_k()).override_failure_message("the planner's own header carries its breadth").is_equal(BREADTH)
	# A later move-door capture reuses that header and leaves the breadth alone.
	var h := CoreActivation.capture_sc(sc)
	sc._core_node_ready().release(h)
	assert_int(_core_top_k()).override_failure_message("a later move-door capture keeps the planner's header") \
		.is_equal(BREADTH)
	await SoloHarness.activate_one_ai(_main)
	assert_int(_core_top_k()).is_equal(BREADTH)


## What a second header sends: the core's `set_game_header` replaces the header (profiles, board, knobs), the derived
## statics cache and the loaded brain - nothing else. A capture made before it (a live handle) reads the same board
## after it, and the table's own state (units, battle log, dice stream, rules epoch) is not the core's to reset.
## Both sides are read around the one core call the planner makes when it re-sends.
@warning_ignore('unused_parameter')
func test_a_second_header_changes_only_the_search_knobs(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	_units()
	var sc: SoloController = _main.solo_controller
	var core: Object = sc._core_node_ready()
	var h := CoreActivation.capture_sc(sc)   # the move door's header, before the planner's knobs
	var state := BattleSim.capture(_main.opr_army_manager, sc.objectives_provider, sc.objective_owner_of, 1, 4,
		CoreActivation.unit_in_cover.bind(sc), sc._has_los, sc.terrain_type_at, int(sc.ai_slot))
	var before := _snapshot(core, h, state)
	sc._apply_aifix(sc.active_difficulty())   # what the planner's first pick stamps before it sends its header
	assert_bool(bool(core.set_game_header(AiActRecorder._header_line(state, sc.terrain_type_at)))).is_true()
	var after := _snapshot(core, h, state)
	core.release(h)
	assert_int(int(before["digest"]["top_k"])).is_equal(AiPlanner.top_k_default())
	assert_int(int(after["digest"]["top_k"])).is_equal(BREADTH)
	(before["digest"] as Dictionary).erase("top_k")
	(after["digest"] as Dictionary).erase("top_k")
	for k in before:
		assert_that(after[k]).override_failure_message("a second header changed '%s': %s -> %s" % [k, before[k], after[k]]) \
			.is_equal(before[k])


func _snapshot(core: Object, h: int, state: Dictionary) -> Dictionary:
	return {
		"digest": core.header_digest(),                       # profiles, board pieces, rules, weapons, bands, top_k
		"live_handles": int(core.live_handles()),             # captures made before the header
		"handle_board": core.plain_of(h),                     # what such a capture reads
		"units": BattleSim.state_to_plain(state, false),      # the table's units as the core is handed them
		"battle_log": _main.battle_log.size() if _main.battle_log != null else -1,
		"dice_stream": _main._tray_rng.state,                 # the table's dice
		"rules_epoch": AiActRecorder.rules_epoch,             # the recording's epoch stamp
	}
