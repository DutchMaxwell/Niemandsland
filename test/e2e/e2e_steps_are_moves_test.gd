extends GdUnitTestSuite
## A step after the unit's own shot and a Dash at the end of its activation are moves (Hit & Run and Dash, GF army book v3.6.1; Harassing, AoF army
## book v3.6.1; Screened, Guarded and the like hold until the unit has moved in its activation): squad and Hero carry the same marks, whether
## a player drags them or the computer goes. Real: the main scene, the whole activation of either seat, what the other tables are told. The
## computer's plan is given here: it holds, with a shot or without.

const EPOCH := 258
const CAP := 6

var _t: SkirmishTable
var _squad: GameUnit
var _hero: GameUnit
var _foe: GameUnit


class Holder extends SoloController:
	var at: GameUnit

	func _act(unit: GameUnit, _start: Dictionary = {}) -> Dictionary:
		return ActIntent.blank_report(unit).merged({"target": at, "shoot": at != null, "can_shoot": at != null, "dist_in": 12.0}, true)


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## Squad and Hero of seat `slot` with this rule each, 12" from the enemy.
func _table(sys: String, rule: String, slot: int, epoch := EPOCH) -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(epoch)
	var gun := {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 1, "rules": []}
	var rules: Array = [rule] if rule != "" else []
	_squad = _t.unit(sys, slot, "Squad", 1, 9, 0.0, 0.0, gun, rules)
	_hero = _t.unit(sys, slot, "Captain", 1, 3, 0.0, 1.5, gun, rules)
	for u: GameUnit in [_squad, _hero]:
		u.unit_properties["faction_folder"] = "custodian_brothers" if sys == "gf" else "dark_elves"
	EquipmentDistributor.attach_hero_to_unit(_hero, _squad)
	_foe = _t.unit(sys, 3 - slot, "Foe", 1, 18, 12.0, 0.0)
	_t.main.seed_tray_rng(7)
	_t.main.solo_controller.objectives_provider = func() -> Array: return [Vector3(-10.0 * SkirmishTable.INCH, 0.0, 0.0)]


## The computer holds and fires (or not), with everything that follows in its activation. `online`: as in a room with this computer seat.
func _the_computer_acts(fires: bool, online := false) -> void:
	var main = _t.main
	if online:
		_t.net = auto_free(SkirmishTable.WireNet.new())
		_t.net.is_host = true
		_t.net.army_manager = main.opr_army_manager
		main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		main.network_manager = _t.net
		main.radial_menu_controller.network_manager = _t.net
	var provider: Callable = main.solo_controller.objectives_provider
	var sc := Holder.new()
	main.add_child(sc)
	sc.setup(main.opr_army_manager, main.network_manager, main.movement_range_controller)
	main.solo_controller.queue_free()
	main.solo_controller = sc
	SoloHarness.start(main, [2], 1)
	sc.round_provider = func() -> int: return main.opr_army_manager.current_round
	sc.objectives_provider = provider
	sc.at = _foe if fires else null
	assert_object(await main._solo_activate_one_ai()).is_same(_squad)


## The player holds, fires (or not), drags both for the step or the Dash and ends the activation.
func _the_player_acts(fires: bool, dash: bool) -> void:
	assert_bool(await _t.start(_squad)).override_failure_message(_said()).is_true()
	if fires:
		await _t.shoot(_squad, _foe)
	if dash:
		await _t.end(_squad)
		assert_int(_t.count("Dash: Squad rolled")).override_failure_message("fixture: no Dash\n" + _said()).is_equal(1)
		await _t.walk(_squad, -1.5, 0.0, CAP, _squad.get_alive_models_with_attached())
	else:
		await _t.walk(_squad, 0.0, -2.0, CAP)
		await _t.walk(_hero, 0.0, 2.0, CAP)
	await _t.end(_squad)
	assert_bool(_squad.is_activated).override_failure_message(_said()).is_true()


func _said() -> String:
	return "\n".join(_t.lines)


func _places() -> Array:
	return [_squad, _hero].map(func(u: GameUnit) -> Vector3: return u.models[0].node.global_position)


## Squad and Hero: the round of their last move, and of their last move in their own activation.
func _marks() -> Array:
	return [_squad, _hero].map(func(u: GameUnit) -> Array:
		return [int(u.unit_properties.get("moved_round", -1)), int(u.unit_properties.get("act_moved_round", -1))])


func test_a_player_and_the_computer_leave_the_same_marks(sys: String, rule: String, computer: bool, test_parameters := [
		["gf", "Hit & Run", false], ["gf", "Hit & Run", true], ["aof", "Harassing", false], ["aof", "Harassing", true],
		["gf", "Dash", false], ["gf", "Dash", true]]) -> void:
	await _table(sys, rule, 2 if computer else 1)
	var from := _places()
	if computer:
		await _the_computer_acts(rule != "Dash")
	else:
		await _the_player_acts(rule != "Dash", rule == "Dash")
	for i in 2:
		assert_float(_places()[i].distance_to(from[i]) / SkirmishTable.INCH).override_failure_message("fixture: nobody went\n" + _said()).is_between(0.5, 4.1)
	assert_array(_marks()).override_failure_message(_said()).is_equal([[1, 1], [1, 1]])


## In an older game the computer's step after a shot is no move of the activation. Without a step nobody has moved.
func test_who_only_holds_has_not_moved(rule: String, epoch: int, wanted: Array, test_parameters := [
		["", EPOCH, [[-1, -1], [-1, -1]]], ["Hit & Run", EPOCH - 1, [[1, -1], [1, -1]]], ["Dash", EPOCH - 1, [[1, -1], [-1, -1]]]]) -> void:
	await _table("gf", rule, 2, epoch)
	await _the_computer_acts(rule != "Dash")
	assert_array(_marks()).override_failure_message(_said()).is_equal(wanted)


## The other tables hear each mark of each member, and once.
func test_the_marks_go_over_the_wire_once(rule: String, test_parameters := [["Hit & Run"], ["Dash"]]) -> void:
	await _table("gf", rule, 2)
	await _the_computer_acts(rule != "Dash", true)
	var sent := []
	for frame: Dictionary in _t.net.wire:
		if frame["p"] is Dictionary and str(frame["p"].get("m", "")) == "sync_unit_property" and str(frame["p"]["a"][1]) in ["moved_round", "act_moved_round"]:
			sent.append("%s %s %s" % frame["p"]["a"])
	var wanted := []
	for u: GameUnit in [_squad, _hero]:
		wanted.append_array(["%s act_moved_round 1" % u.unit_id, "%s moved_round 1" % u.unit_id])
	sent.sort()
	wanted.sort()
	assert_array(sent).override_failure_message(_said()).is_equal(wanted)
