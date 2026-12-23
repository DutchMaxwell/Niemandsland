extends GdUnitTestSuite
## When the game hands a shot back to the players, they can wound the computer unit it lands on by hand, one-wound models
## too; without that request the computer's units stay protected.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Hand := preload("res://test/support/hand_wounds_facade.gd")

var _main: Node
var _root_before: Array


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_main = scene_runner(Boot.MAIN_SCENE).scene()
	await Boot.settle(get_tree(), 4)


func after_test() -> void:
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null


func _unit(pid: int, unit_name: String, models: int, at: Vector3) -> GameUnit:
	var spots: Array = []
	for i in models:
		spots.append(at + Vector3(0.04 * i, 0, 0))
	var u := Boot.make_unit(self, pid, unit_name, spots)
	_main.opr_army_manager.game_units[u.unit_id] = u
	for m in u.models:   # the meta a real spawn sets; the wheel offers Remove only for a model it can name
		(m as ModelInstance).node.set_meta("model_instance", m)
	var rifle := OPRApiClient.OPRWeapon.new()   # an army-book profile: without one the core does not take the unit
	rifle.name = "Rifle"
	rifle.range_value = 24
	rifle.attacks = 1
	rifle.count = models
	var src := OPRApiClient.OPRUnit.new()
	src.weapons.assign([rifle])
	u.source_type = "opr"
	u.source_data = src
	return u


func _lines(needle: String) -> int:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(needle)).size()


func test_a_shot_handed_back_lets_the_players_wound_the_computer_unit() -> void:
	_main.solo_ai_slots[2] = true
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var own := _unit(1, "Riders", 2, Vector3(0, 0, 0.3))
	var foe := _unit(2, "Grunts", 3, Vector3(0, 0, -0.1))
	var node: Node3D = foe.models[0].node

	var remove: Variant = Hand.wheel(_main, node).get("delete_model")
	assert_object(remove).is_not_null()
	assert_bool(remove.enabled).override_failure_message("no request: the computer's unit is protected").is_false()

	Hand.hand_roll(_main, own, foe)
	assert_bool(Hand.wheel(_main, node).get("delete_model").enabled) \
		.override_failure_message("the game asked for wounds by hand: Remove is open").is_true()

	for i in 2:
		Hand.wheel(_main, foe.models[i].node)
		Hand.remove(_main, foe.models[i])
	assert_int(foe.get_alive_count()).is_equal(1)
	assert_int(_lines("removed by hand")).is_equal(2)

	var runs := CoreActivation.wound_morale_core_runs
	assert_bool(await _main.core_activation_start(own)).is_true()
	assert_int(CoreActivation.wound_morale_core_runs).override_failure_message("the morale test those wounds owe is resolved") \
		.is_equal(runs + 1)
	assert_bool(Hand.wheel(_main, foe.models[2].node).get("delete_model").enabled) \
		.override_failure_message("after the next activation the protection is back").is_false()
