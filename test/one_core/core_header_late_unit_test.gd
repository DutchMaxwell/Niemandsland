extends GdUnitTestSuite
## A unit that joins a game AFTER the core's game header was sent (a Spawn or Split unit, a Reinforcement copy, a Last Stand
## recycle copy) has no profile in that header. The AI search used to refuse every later activation of the game with
## "no profile for unit key <k> - stale game header", and the GDScript planner decided the rest of the game.
## Real: the main scene, NmlCore, the AI body. Constructed: an AI shooter and a human target, then a second AI unit added
## after the first AI activation (the header is sent by then).
## RED on main: the second activation is declined (`plan_decline` counts "core:no profile for unit key ... stale game header").

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "dark_elf_raiders", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []}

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
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	_main._autosave_controller.set_lesson_paused(true)
	CoreActivation.legacy.clear()


func after_test() -> void:
	CoreActivation.legacy.clear()
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _stale() -> int:
	var n := 0
	var d: Dictionary = CoreActivation.legacy.get("plan_decline", {})
	for k in d:
		if str(k).contains("stale game header"):
			n += int(d[k])
	return n


@warning_ignore('unused_parameter')
func test_a_unit_that_joins_after_the_header_is_planned_by_the_core(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "First", "models": 5, "x_in": -10.0}, true), RIFLE)
	ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Humans", "models": 5, "x_in": 8.0}, true), RIFLE)
	_main.opr_army_manager.current_round = 1
	_main.seed_tray_rng(1)
	await _main._solo_activate_one_ai()
	assert_bool(_main.solo_controller._core_header_done).override_failure_message("the first activation sends the header").is_true()
	var used_before := int((CoreActivation.legacy.get("plan_decline", {}) as Dictionary).get("core:used", 0))
	# Joins the game now - its key is not in the header.
	ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Joined", "models": 5, "x_in": -14.0, "rules": ["Harassing"]}, true), RIFLE)
	await _main._solo_activate_one_ai()
	var d: Dictionary = CoreActivation.legacy.get("plan_decline", {})
	assert_int(_stale()).override_failure_message("no activation is refused for a stale header (counts %s)" % [d]).is_equal(0)
	assert_int(int(d.get("core:used", 0))).override_failure_message("the core plans the activation after the join (counts %s)" % [d]) \
		.is_greater(used_before)
