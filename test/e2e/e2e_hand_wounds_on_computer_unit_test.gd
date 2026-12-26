extends GdUnitTestSuite
## When the game hands a shot back to the players, they can wound the computer unit it lands on by hand, one-wound models
## too; without that request the computer's units stay protected.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Hand := preload("res://test/support/hand_wounds_facade.gd")

var _main: Node
var _root_before: Array


## An online room seen from one table: what goes out is kept, to be delivered to the other side by the real receiver.
class Wire extends "res://test/support/presence_stub_net.gd":
	var sent: Array = []
	var is_host := true
	var peer_to_slot := {}
	var player_names := {}
	func is_multiplayer_active() -> bool:
		return true
	func slot_has_human_peer(_slot: int) -> bool:
		return false
	func get_my_player_slot() -> int:
		return 1
	func broadcast_unit_property(gu: GameUnit, key: String, value: Variant) -> void:
		sent.append([gu.unit_id, key, value])
	func broadcast_move(_id: Variant, _pos: Vector3) -> void:
		pass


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


## The last round has no next activation: the round end asks for the morale test itself, before the objectives are counted.
func test_the_morale_owed_in_the_last_activation_is_tested_before_the_round_is_scored() -> void:
	_main.solo_ai_slots[2] = true
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var own := _unit(1, "Riders", 2, Vector3(0, 0, 0.3))
	var foe := _unit(2, "Grunts", 3, Vector3(0, 0, -0.1))
	Hand.hand_roll(_main, own, foe)
	for i in 2:
		Hand.remove(_main, foe.models[i])
	_main.opr_army_manager.current_round = 4

	var runs := CoreActivation.wound_morale_core_runs
	await Hand.end_round(_main)
	assert_bool(Hand.game_over(_main)).is_true()
	var texts: Array = _main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"]))
	var tested := texts.find_custom(func(t: String) -> bool: return t.begins_with("AI (Grunts):"))
	var over := texts.find_custom(func(t: String) -> bool: return t.contains("GAME OVER"))
	assert_bool(tested >= 0 and tested < over).override_failure_message("the morale test is rolled before the result: %s" % [texts]).is_true()
	assert_int(CoreActivation.wound_morale_core_runs).override_failure_message("the owed morale test is resolved") \
		.is_equal(runs + 1)


## Two humans against the computer: the mark travels, so the guest can take the model off, and the morale those wounds
## owe is tested once, by the table that closes; the other one hears the mark is gone.
func test_online_the_guest_removes_the_model_and_the_host_closes_once() -> void:
	_main.solo_ai_slots[2] = true
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var own := _unit(1, "Riders", 2, Vector3(0, 0, 0.3))
	var foe := _unit(2, "Grunts", 3, Vector3(0, 0, -0.1))
	var receiver: Node = _main.network_manager
	var wire: Wire = auto_free(Wire.new())
	_main.network_manager = wire
	Hand.hand_roll(_main, own, foe)                       # the host's shot is handed back
	var opened: Array = wire.sent.duplicate()
	foe.unit_properties.erase("hand_wounds")              # the guest's copy before anything arrived
	for m in opened:
		receiver.sync_unit_property(m[0], m[1], m[2])
	assert_bool(Hand.wheel(_main, foe.models[0].node).get("delete_model").enabled) \
		.override_failure_message("the guest can take the model off: %s" % [opened]).is_true()
	for i in 2:
		Hand.remove(_main, foe.models[i])
	var guests_copy: Variant = foe.unit_properties.get("hand_wounds")

	wire.sent.clear()
	var runs := CoreActivation.wound_morale_core_runs
	await HandWounds.close(_main)                         # the host closes
	assert_int(CoreActivation.wound_morale_core_runs).is_equal(runs + 1)
	foe.unit_properties["hand_wounds"] = guests_copy      # the guest's copy again, then what the host sent
	for m in wire.sent:
		receiver.sync_unit_property(m[0], m[1], m[2])
	await HandWounds.close(_main)                         # the guest reaches its own round end
	assert_int(CoreActivation.wound_morale_core_runs).override_failure_message("tested once, not on both tables: %s" % [wire.sent]) \
		.is_equal(runs + 1)
	_main.network_manager = receiver
