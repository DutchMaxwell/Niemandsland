extends GdUnitTestSuite
## Versatile Reach, the range half (army books 3.6.1: "either get +4" range when shooting, or move +2" when charging"), on both
## sides of the table: the shot of the computer and the shot of a player, with a 24" Rifle. RED before rules epoch 199 carried
## it: at 26" nobody fired, although the computer planned its moves with 28". The computer's plan counts the 4" once.
## Real: the main scene, NmlCore, the AI's and the player's own shot. Constructed: plain units.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []}
const EDGE_IN := 1.26   # two 32 mm bases: centre distance minus gap
const BOOKS := [["gff", "battle_brothers"], ["aofs", "sky_city_dwarves"]]

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _lines: Array = []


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
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


func _pair(shooter: int, book: Array, rules: Array, gap_in: float) -> Array:
	var side := {"models": 1, "z_step_in": 1.3, "quality": 2, "game_system": book[0], "faction_folder": book[1]}
	return [ParityTable._make_unit(_main, side.merged({"player": shooter, "name": "Att", "x_in": 0.0, "defense": 4, "tough": 1, "rules": rules}), RIFLE),
		ParityTable._make_unit(_main, side.merged({"player": 3 - shooter, "name": "Def", "x_in": gap_in + EDGE_IN, "defense": 6, "tough": 9, "rules": []}), RIFLE)]


## "Att" of player `shooter` Holds and fires at "Def": [did the Rifle fire, how often the rule was named].
func _shot(shooter: int, book: Array, rules: Array, gap_in: float) -> Array:
	var pair := _pair(shooter, book, rules, gap_in)
	_lines.clear()
	_main.seed_tray_rng(3)
	if shooter == 2:
		var h := CoreActivation.capture(_main)
		await CoreActivation.run_ai(_main, pair[0], {"action": AiDecision.Action.HOLD}, pair[1], h)
		_main.solo_controller._core_node_ready().release(h)
	else:
		assert_bool(await _main.core_activation_start(pair[0])).is_true()
		await CoreActivation.human_shoot(_main, pair[0], pair[1])
	CoreActivation.reset_all(_main)
	for u in pair:
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		(u as GameUnit).models[0].node.free()
	return [_lines.any(func(l: String) -> bool: return l.contains("Att fires Rifle at Def")),
		_lines.filter(func(l: String) -> bool: return l == "Versatile Reach: Att gains +4\" reach on Def").size()]


func test_the_computers_shot_reaches_four_inches_farther() -> void:
	SoloHarness.start(_main, [1, 2], 1)   # a person's target would be asked for its saves
	await _check(2)


func test_a_players_shot_reaches_four_inches_farther() -> void:
	await _check(1)


func _check(shooter: int) -> void:
	for book in BOOKS:
		assert_array(await _shot(shooter, book, ["Versatile Reach"], 26.0)).override_failure_message("%s 26 in: %s" % [book, _lines]).is_equal([true, 1])
		assert_array(await _shot(shooter, book, ["Versatile Reach"], 23.0)).override_failure_message("%s 23 in: %s" % [book, _lines]).is_equal([true, 0])
		assert_array(await _shot(shooter, book, ["Versatile Reach"], 28.5)).override_failure_message("%s 28.5 in: %s" % [book, _lines]).is_equal([false, 0])
		assert_array(await _shot(shooter, book, [], 26.0)).override_failure_message("%s without the rule: %s" % [book, _lines]).is_equal([false, 0])


## The reach the target check, the lit targets and the computer's plan ask for: 28", not 24" and not 32".
func test_the_reach_counts_the_four_inches_once() -> void:
	var pair := _pair(2, BOOKS[0], ["Versatile Reach"], 40.0)
	assert_int(CoreActivation.joined_reach_in(_main.solo_controller, pair[0])).is_equal(28)
	_main.solo_controller.drain_decisions()
	_main.solo_controller._act(pair[0])
	var planned: Array = _main.solo_controller.drain_decisions().filter(func(d: Dictionary) -> bool:
		return str(d.get("rule", "")).begins_with("Versatile Reach: pick one")).map(func(d: Dictionary) -> int: return int(d["data"]["shoot_range_in"]))
	assert_array(planned).is_equal([28])
