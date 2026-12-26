extends GdUnitTestSuite
## E2E — Ambush Re-Deployment with two humans at the table, on the REAL main.tscn. The rule: once per game, when a unit where
## all models have it ends its activation, it may be removed and comes back from Ambush at the start of the next round.
## Against the computer the player was already asked; two humans (no AI seat) were not. The table's engine asks only when it
## runs (Automatic), and asks before the turn moves on: the activation may be the round's last one.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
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
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.current_round = 2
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


func _unit(pid: int, unit_name: String, at: Vector3, rules: Array = []) -> GameUnit:
	var u: GameUnit = E2EBoot.make_unit(_main, pid, unit_name, [at])
	u.unit_properties["special_rules"] = rules
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The radial menu's Activate and then End, as the player presses them (the End is not awaited: the round may end inside
## it and ask for arrivals).
func _press_activate(u: GameUnit) -> void:
	_main.radial_menu_controller.card_toggle_activation(u)
	await _runner.simulate_frames(6)
	if not u.is_activated:
		_main.radial_menu_controller.card_toggle_activation(u)


## A carrier of player `pid` whose activation is the round's last one: it leaves, and stands again at the next round's start.
## No controller is built: a table that never attacked has none yet.
func _withdraws_and_returns(pid: int) -> void:
	var jesters := _unit(pid, "Jesters", Vector3.ZERO, ["Ambush Re-Deployment"])
	var other := _unit(3 - pid, "Hunters", Vector3(3.0 * INCH, 0, 0))
	if pid == 2:
		await _press_activate(other)   # player 1 opens the round
	else:
		other.activate(2)
	await _press_activate(jesters)
	await _runner.simulate_frames(10)
	assert_int(_asked).override_failure_message("the owner was not asked").is_equal(1)
	assert_int(_main.opr_army_manager.current_round).is_equal(3)
	assert_str(Reserve.prompt_text(_main)).override_failure_message("the next round asks for its return").contains("round 3") \
		.contains("Jesters")
	E2EBoot.place_unit_at(jesters, Vector3(-0.3, 0, 0))
	Reserve.confirm_placed(_main)
	await _runner.simulate_frames(6)
	assert_bool(SoloController.unit_in_reserve(jesters)).override_failure_message("the unit stands again").is_false()
	assert_bool(jesters.unit_properties.has("ambush_return_round")).is_false()
	await E2EBoot.settle(get_tree())


func test_player_one_leaves_with_the_rounds_last_activation_and_returns(timeout := 120000) -> void:
	await _withdraws_and_returns(1)


func test_player_two_leaves_with_the_rounds_last_activation_and_returns(timeout := 120000) -> void:
	await _withdraws_and_returns(2)


func test_a_manual_table_shows_no_card_and_keeps_the_unit(timeout := 120000) -> void:
	var jesters := _unit(1, "Jesters", Vector3.ZERO, ["Ambush Re-Deployment"])
	_unit(2, "Hunters", Vector3(3.0 * INCH, 0, 0))
	SoloHarness.controller(_main)   # a controller may already stand there from an earlier Automatic look at the table
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	await _press_activate(jesters)
	await _runner.simulate_frames(8)
	assert_int(_asked).is_equal(0)
	assert_bool(SoloController.unit_in_reserve(jesters)).is_false()
	await E2EBoot.settle(get_tree())
