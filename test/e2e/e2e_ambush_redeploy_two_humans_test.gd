extends GdUnitTestSuite
## E2E — Ambush Re-Deployment with two humans at the table, on the REAL main.tscn. The rule: once per game, when a unit where
## all models have it ends its activation, it may be removed and comes back from Ambush at the start of the next round.
## Against the computer the player was already asked; two humans (no AI seat) were not.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _asked := 0


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	_main.child_entered_tree.connect(_answer_prompt)
	_asked = 0


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The owner says Withdraw.
func _answer_prompt(node: Node) -> void:
	if node is PromptCard:
		_asked += 1
		node.call_deferred("resolve", true)


func _human_jesters() -> GameUnit:
	var jesters: GameUnit = E2EBoot.make_unit(_main, 1, "Jesters", [Vector3.ZERO])
	jesters.unit_properties["special_rules"] = ["Ambush Re-Deployment"]
	_main.opr_army_manager.game_units[jesters.unit_id] = jesters
	var enemy: GameUnit = E2EBoot.make_unit(_main, 2, "Hunters", [Vector3(3.0 * INCH, 0, 0)])
	_main.opr_army_manager.game_units[enemy.unit_id] = enemy
	_main.opr_army_manager.current_round = 2
	jesters.activate(2)
	return jesters


func test_two_humans_are_offered_the_withdrawal_when_the_activation_ends() -> void:
	var jesters := _human_jesters()
	_main.solo_ai_slots = {}   # two humans: no seat is played by the computer
	_main._solo_batch = false
	await _main._on_solo_human_activated(jesters)
	assert_int(_asked).override_failure_message("the owner was not asked").is_equal(1)
	assert_bool(SoloController.unit_in_reserve(jesters)).is_true()
	assert_int(int(jesters.unit_properties.get("ambush_return_round", 0))).is_equal(3)
