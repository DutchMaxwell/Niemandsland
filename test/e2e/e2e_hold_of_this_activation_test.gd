extends GdUnitTestSuite
## Hold is judged by the open activation. A unit that Second Wind gives one more activation holds in it when it does not move
## in it, wherever it walked in the first one: its Indirect gun fires at a hidden enemy, and its Artillery bonus counts. A
## unit its player had to place after a push has not moved either. A move of the open activation, or the exit from a
## transport before its Start, still ends the Hold.
## Real: the main scene, the mouse drags, the card's Activate and End activation, Second Wind, the volley through the core.

const Transport := preload("res://test/support/transport_facade.gd")
const INCH := 0.0254
const SAVE := "user://hold_of_this_activation.nml"
const HELD := "Artillery +1 (Held"
const GUN := {"name": "Mortar", "range_in": 36, "attacks": 6, "count": 1, "rules": ["Indirect"]}

var _t: SkirmishTable
var _gun: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## Seat "G": this table is the online guest. The gun at x = -11 in, an enemy at x = 11 in, a container wall between them; the enemies have had their turns.
func _table(seat: String, system := "gff") -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_t.main.child_entered_tree.connect(func(n: Node) -> void: if n is PromptCard: n.call_deferred("resolve", true))
	_gun = _t.unit(system, 1, "Gun", 1, 3, -11.0, 0.0, GUN, ["Inquisitorial Agent", "Artillery"])
	_gun.unit_properties.merge({"faction_folder": "human_inquisition", "quality": 2}, true)
	_t.unit(system, 1, "Friend", 1, 3, -11.0, -10.0)
	_foe = _t.unit(system, 2, "Hidden", 1, 18, 11.0, 0.0)
	_foe.is_activated = true
	var overlay: Node3D = _t.main.terrain_overlay
	for z in range(-6, 7):
		overlay.grid_cells[overlay.world_to_cell(Vector3(0.0, 0.0, z * INCH))] = overlay.TerrainType.CONTAINER


func _log() -> String:
	return "\n".join(_t.lines)


func _until(done: Callable, seconds := 20) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < seconds * 1000:
		await get_tree().process_frame


## The first activation walks `first_in` inches and ends, and the gun stands open again. A guest is told so by the host.
func _bought(seat: String, first_in: float) -> void:
	await _table(seat)
	assert_bool(await _t.start(_gun)).is_true()
	if first_in > 0.0:
		await _t.walk(_gun, 0.0, first_in, CoreActivation.CAP_ADVANCE)
		assert_int(int(_gun.unit_properties.get("act_moved_round", -1))).override_failure_message("the first walk left no stamp").is_equal(1)
	await _end_and_buy(seat)


func _end_and_buy(seat: String) -> void:
	await _t.end(_gun)
	await _until(func() -> bool: return _gun.is_activated)
	await _t.runner.simulate_frames(60)
	if seat == "G":
		RoundHarness.network_command(_t.main, "second_wind_spent", {"unit_id": _gun.unit_id, "uses": {"1:1": 1}}, 1)
	else:
		_t.main.solo_begin_second_wind(_gun)
	await _until(func() -> bool: return not _gun.is_activated)
	assert_bool(_gun.is_activated).override_failure_message("no second activation:\n" + _log()).is_false()
	await _t.runner.simulate_frames(20)


func _second_activation(seat: String, first_in: float) -> void:
	await _bought(seat, first_in)
	assert_bool(await _t.start(_gun)).is_true()
	assert_bool(CoreActivation.session_open(_gun.unit_id)).override_failure_message("the second activation is not open:\n" + _log()).is_true()
	_t.lines.clear()


## The player clicks the hidden enemy with no move declared. True when the mortar was rolled: the log names the weapon then.
func _fires() -> bool:
	var before := _log().count("Mortar")
	_t.main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	_gun.unit_properties.erase("shot_round")
	await _t.aim(_gun, _foe)
	await _t.runner.simulate_frames(20)
	return _log().count("Mortar") > before


func test_a_gun_that_walked_before_holds_in_its_second_activation(seat: String, first_in: float, test_parameters := [
		["H", 3.0], ["S", 3.0], ["O", 3.0], ["G", 3.0], ["H", 0.0]]) -> void:
	await _second_activation(seat, first_in)
	assert_bool(await _fires()).override_failure_message("no shot at the hidden enemy:\n" + _log()).is_true()
	assert_str(_log()).contains(HELD).not_contains("did not Hold")
	if first_in > 0.0:   # the round's stamp stays for the rules that ask whether the unit moved this round
		assert_int(int(_gun.unit_properties.get("act_moved_round", -1))).is_equal(1)


## Controls: a move of the second activation ends its Hold, and so does a move of the only one.
func test_a_gun_that_walks_in_the_open_activation_does_not_hold(seat: String, second: bool, test_parameters := [
		["H", true], ["S", true], ["H", false]]) -> void:
	if second:
		await _second_activation(seat, 3.0)
	else:
		await _table(seat)
		assert_bool(await _t.start(_gun)).is_true()
	await _t.walk(_gun, 0.0, 2.0, CoreActivation.CAP_ADVANCE)
	_t.main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	assert_bool(await _fires()).override_failure_message("a gun that walked fired at a hidden enemy:\n" + _log()).is_false()
	assert_str(_log()).contains("Indirect needs a declared Hold")


## A file saved between the two activations: the loaded table has the round's stamp and an empty move ledger.
func test_the_second_activation_holds_after_a_load(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _bought(seat, 3.0)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # as spawned models stand: only these are saved
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(10)
	_gun = _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == "Gun")[0]
	assert_int(int(_gun.unit_properties.get("act_moved_round", -1))).override_failure_message("the file lost the stamp").is_equal(1)
	assert_bool(await _t.start(_gun)).override_failure_message("the loaded gun cannot start:\n" + _log()).is_true()
	_t.main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	assert_int(CoreActivation.human_shot_mode(_t.main, _gun)).is_equal(AiDecision.Action.HOLD)


## An activation that got lost after its move (a rejoin) and starts again is still the same one: its move counts.
## Constructed: the rejoined table has the synced marks, but no open activation and no move ledger.
func test_an_activation_started_again_keeps_its_move(seat: String, second: bool, test_parameters := [
		["H", false], ["S", false], ["O", false], ["G", false], ["H", true], ["G", true]]) -> void:
	if second:
		await _second_activation(seat, 3.0)
	else:
		await _table(seat)
		assert_bool(await _t.start(_gun)).is_true()
	await _t.walk(_gun, 0.0, 3.0 if not second else -2.0, CoreActivation.CAP_ADVANCE)
	assert_bool(CoreActivation.has_moved(_t.main, _gun)).override_failure_message("the walk was refused:\n" + _log()).is_true()
	CoreActivation.close_session(_t.main, _gun.unit_id)
	_t.main.move_trails.ledger.entries.clear()
	assert_bool(await _t.start(_gun)).override_failure_message("no new start:\n" + _log()).is_true()
	_t.main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	assert_int(CoreActivation.human_shot_mode(_t.main, _gun)).is_equal(AiDecision.Action.ADVANCE)
	assert_bool(await _fires()).override_failure_message("a gun that walked fired at a hidden enemy:\n" + _log()).is_false()
	assert_str(_log()).contains("Indirect needs a declared Hold")


## A pushed unit's player places its models before the unit acts: at both tables that belongs to no round.
## Constructed: the open place question; the drag is real.
func test_a_unit_placed_after_a_push_has_not_moved(seat: String, test_parameters := [["H"], ["S"], ["O"], ["G"]]) -> void:
	await _table(seat)
	CoreActivation.replace_pick = {"unit": _gun, "out": []}
	await _t.walk(_gun, 0.0, 0.8, CoreActivation.CAP_ADVANCE)
	CoreActivation.replace_pick = {}
	var ledger: MoveLedger = _t.main.move_trails.ledger
	assert_int(ledger.entries_for_unit(_gun.unit_id).size()).override_failure_message("the drag was not taken:\n" + _log()).is_equal(1)
	assert_bool(_gun.unit_properties.has("act_moved_round")).is_false()
	assert_str(_t.ring(_gun.models[0])).override_failure_message("the placing takes from its reach").contains("Advance 6\"")
	if seat in ["O", "G"]:
		var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_move_trails")
		assert_int(sent.size()).is_equal(1)
		assert_int(int(sent[0]["p"]["a"][3])).override_failure_message("the other table books a move").is_equal(MoveLedger.NO_ROUND)
	assert_bool(await _t.start(_gun)).is_true()
	assert_bool(CoreActivation.has_moved(_t.main, _gun)).override_failure_message("the placing counts as its move").is_false()
	assert_bool(await _fires()).override_failure_message("no shot at the hidden enemy:\n" + _log()).is_true()
	assert_str(_log()).contains(HELD)


## The line of such a placing goes as every line does: with the player's next drag, or with a take-back.
func test_the_line_of_a_placing_still_goes(take_back: bool, test_parameters := [[true], [false]]) -> void:
	await _table("H")
	_t.main.move_trails.set_deployment_active(false)   # lines are drawn from the first round on
	var node: Node3D = (_gun.models[0] as ModelInstance).node
	var from := node.global_position
	CoreActivation.replace_pick = {"unit": _gun, "out": []}
	await _t.walk(_gun, 0.0, 0.8, CoreActivation.CAP_ADVANCE)
	CoreActivation.replace_pick = {}
	assert_int(_stamps()).override_failure_message("no line was drawn:\n" + _log()).is_equal(1)
	if take_back:
		assert_str(_t.main.undo_manager.undo_for(_t.main.network_manager.get_my_peer_id())).contains("Take back")
		assert_float(node.global_position.distance_to(from)).is_less(0.001)
		assert_array(_t.main.move_trails.ledger.entries_for_unit(_gun.unit_id)).is_empty()
	else:
		var friend: GameUnit = _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == "Friend")[0]
		assert_bool(await _t.start(friend)).is_true()
		await _t.walk(friend, 0.0, -2.0, CoreActivation.CAP_ADVANCE)
		assert_int(_t.main.move_trails.ledger.entries_for_unit(friend.unit_id).size()).is_equal(1)
		assert_int(_t.main.move_trails.ledger.entries_for_unit(_gun.unit_id).size()).override_failure_message("the proof is gone").is_equal(1)
	await _until(func() -> bool: return _stamps() == (0 if take_back else 1), 8)
	assert_int(_stamps()).is_equal(0 if take_back else 1)


## The inch stamps the table shows beside drawn lines.
func _stamps() -> int:
	return _t.main.move_trails.find_children("*", "Label3D", true, false).filter(func(l: Label3D) -> bool: return l.visible).size()


## The exit from a transport before the Start is a move of the activation that follows it.
func test_the_exit_before_the_start_ends_the_hold() -> void:
	await _table("H")
	for key in ["exit_move_round", "act_moved_round", "moved_round"]:
		_gun.unit_properties[key] = 1
	assert_bool(await _t.start(_gun)).is_true()
	_t.main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	assert_int(CoreActivation.human_shot_mode(_t.main, _gun)).is_equal(AiDecision.Action.ADVANCE)


## A joined Hero gets out with its unit. The exit counted for the first activation of both, so the second one can Hold.
## GF only: no AoF book has Second Wind, and in Firefight a Hero joins no unit. Every member has to carry the rule.
func test_a_joined_heros_exit_ends_with_the_first_activation(seat: String, test_parameters := [["H"], ["S"], ["O"], ["G"]]) -> void:
	await _table(seat, "gf")
	var hero := _t.unit("gf", 1, "Captain", 1, 3, -11.0, -2.0, {}, ["Hero", "Inquisitorial Agent"])
	hero.unit_properties["faction_folder"] = "human_inquisition"
	EquipmentDistributor.attach_hero_to_unit(hero, _gun)
	var truck := _t.unit("gf", 1, "Truck", 1, 6, -14.0, 0.0, {}, ["Transport(11)"])
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(_gun, truck, true)).is_true()
	Transport.disembark(_t.main, _gun)
	await _t.runner.simulate_frames(20)
	assert_int(int(hero.unit_properties.get("exit_move_round", -1))).override_failure_message("the hero did not get out:\n" + _log()).is_equal(1)
	assert_bool(await _t.start(_gun)).is_true()
	await _end_and_buy(seat)
	assert_bool(await _t.start(_gun)).is_true()
	_t.lines.clear()
	assert_bool(await _fires()).override_failure_message("no shot at the hidden enemy:\n" + _log()).is_true()
	assert_str(_log()).contains(HELD).not_contains("did not Hold")


## The other table hears that the activation ended and forgets the exit too: a rejoin takes its marks from there.
func test_the_other_table_ends_the_exit_of_every_member() -> void:
	await _table("O", "gf")
	var hero := _t.unit("gf", 1, "Captain", 1, 3, -11.0, -2.0, {}, ["Hero"])
	EquipmentDistributor.attach_hero_to_unit(hero, _gun)
	for member: GameUnit in [_gun, hero]:
		member.unit_properties["exit_move_round"] = 1
	_gun.take_activation(false, 1)
	assert_int(int(hero.unit_properties.get("exit_move_round", -1))).override_failure_message("an open unit keeps it").is_equal(1)
	_gun.take_activation(true, 1)
	for member: GameUnit in [_gun, hero]:
		assert_bool(member.unit_properties.has("exit_move_round")).override_failure_message(member.get_name()).is_false()
