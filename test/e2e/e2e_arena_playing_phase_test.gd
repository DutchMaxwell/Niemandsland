extends GdUnitTestSuite
## E2E — an AI ARENA match enters the PLAYING phase, so start-of-activation rules fire.
##
## WHY THIS SUITE EXISTS. `tools/arena_match.gd` drives `main._solo_run_both_ai_game()` for every
## both-AI soak and smoke. That driver never performed the battle-start transition, so the table
## stayed in DEPLOYMENT: `begin_activation()` / the core activation start early-return on the parse
## phase gate, and every start-of-activation rule — here Reanimation (Robot Legions 3.5.2) — was
## silently skipped, undercounting the rule in every arena recording. A match must open play the way
## the Start-Game door does (the real `OPRArmyManager.start_game()`), so the rule fires and logs its
## pool roll.
##
## WHAT IS REAL vs CONSTRUCTED. Real: `scenes/main.tscn` with its real `_ready()`, the real
## OPRArmyManager and its phase machine, the real both-AI driver, the real core activation start and
## battle log. Constructed: the GameUnits and their model nodes (importing a real Army Forge list
## needs the network) — placed at genuine table coordinates.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

## Well inside the real 6x4 ft table rect (±0.914 x ±0.610 m).
const P1_LINE := Vector3(-0.30, 0.0, 0.20)
const P2_LINE := Vector3(0.30, 0.0, -0.20)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 2)   # BOTH sides on the AI — the arena/ladder configuration
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)            # no dialogs, no per-frame yield in a headless sweep


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


# === fixture helpers ==========================================================================

func _register(pid: int, unit_name: String, at: Vector3, models: int = 2) -> GameUnit:
	var positions: Array = []
	for i in range(models):
		positions.append(at + Vector3(0.03 * i, 0.0, 0.0))
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## A Reanimation carrier with `count` models, the trailing `dead` of them fallen — the shortfall the
## activation start rolls for. `faction_folder` must be set: the mapped-faction gate keys on it.
func _reanimating(unit_name: String, at: Vector3, count: int = 4, dead: int = 2) -> GameUnit:
	var u := _register(1, unit_name, at, count)
	u.unit_properties["special_rules"] = ["Reanimation"]
	u.unit_properties["faction_folder"] = "robot_legions"
	for i in count:
		var m := u.models[i] as ModelInstance
		m.model_index = i
		m.wounds_max = 1
		m.wounds_current = 1
		if i >= count - dead:
			m.wounds_current = 0
			m.is_alive = false
	return u


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


# === the arena match opens play and the rule fires ============================================

## The core claim. A both-AI match with one Reanimation carrier must enter PLAYING at battle start
## and log the pool roll of the carrier's activation. Both halves are the bug: while the phase stayed
## DEPLOYMENT the activation start returned before the core ever rolled, so the log had no pool line.
func test_an_arena_match_enters_playing_and_rolls_reanimation(timeout := 180000) -> void:
	_reanimating("Bots", P1_LINE)
	_register(2, "Grenzer", P2_LINE)

	await SoloHarness.both_ai_game(_main, 1)

	assert_int(_main.opr_army_manager.game_phase) \
		.override_failure_message("the arena match left the table in DEPLOYMENT — the battle start never ran") \
		.is_equal(OPRArmyManager.GamePhase.PLAYING)
	assert_str(_log_text()) \
		.override_failure_message("the arena match never rolled a Reanimation pool:\n%s" % _log_text()) \
		.contains("Reanimation: Bots rolls ")
	await E2EBoot.settle(get_tree())
