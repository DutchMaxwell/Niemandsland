extends GdUnitTestSuite
## Sort Table is the state of the import: whatever was open when it came is over, as after a load, and nothing from before it can touch the sorted
## table any more: no step back, no landing ring, no placement, no message, no glide, no promise and no answer that was given already.
## Real: main.tscn, the list import, the sort, the card's Activate and End, the rings and ghosts, and the frames of another player as they arrive.

const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const SORTED := "Sort Table: every unit is as imported"
const INCH := 0.0254
const CASTER_GROUP_EPOCH := 246   # from it on the points are counted anew at every refill
const GUN := {"name": "Gun", "range_in": 24, "attacks": 1, "count": 1, "rules": []}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main):
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


func _row(id: String, called: String, size: int, rules: Array) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "name": called, "size": size, "cost": 100, "quality": 2, "defense": 5, "rules": rules,
		"items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w",
		"name": "Rifle", "range": 24, "attacks": 1, "count": size, "specialRules": []}]}


## Mine, `size` figures of player 1 with `rules`, is imported and stands 6 inches from home; round 1 is played. `seat`: "S", "H" or "O".
func _table(seat: String, rules: Array = [], size := 5, system := "gf") -> void:
	_t = await SkirmishTable.boot(self, seat)
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": system, "specialRules": [], "units": [_row("a", "Mine", size, rules)]}, 1)
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": system, "specialRules": [], "units": [_row("b", "Foe", 1, [])]}, 2, seat == "S")
	if seat == "O":
		_t.main.object_manager._network_manager = _t.net
		_t.seat_guest(5.0)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	await _t.runner.simulate_frames(5)
	for i in size:
		_node(i).global_position = _homes()[i] + Vector3(0.0, 0.0, 6.0 * INCH)


func _mine() -> GameUnit:
	return _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.get_name() == "Mine")[0]


func _node(i: int) -> Node3D:
	return (_mine().models[i] as ModelInstance).node


func _homes() -> Array:
	return _mine().models.map(func(m: ModelInstance) -> Vector3: return Vector3(m.import_position.x, 0.0, m.import_position.z).snappedf(0.001))


func _places() -> Array:
	return range(_mine().models.size()).map(func(i: int) -> Vector3: return _node(i).global_position.snappedf(0.001))


func _said(words: String) -> int:
	return _t.main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e.text).contains(words)).size()


func _log() -> String:
	return "\n".join(_t.main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e.text)))


## The sort and the whole glide home.
func _sort() -> void:
	_t.main.object_manager.sort_table(false)
	await get_tree().create_timer(1.8).timeout   # the clock of the glide itself


func _at_home(why: String) -> void:
	assert_array(_places()).override_failure_message("%s:\n%s" % [why, _log()]).is_equal(_homes())


## Ctrl+Z after the sort takes back no drag and no turn of a figure from before it, and one line says so.
func test_no_step_from_before_a_sort_can_be_taken_back(step: String, test_parameters := [["drag"], ["turn"]]) -> void:
	await _table("H")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var om: Node = _t.main.object_manager
	if step == "drag":
		await _t.walk(_mine(), 2.0, 2.0, CoreActivation.CAP_ADVANCE)
	else:
		om._add_to_selection(_node(0))
		for down: bool in [true, false]:
			var key := InputEventKey.new()
			key.keycode = KEY_R
			key.shift_pressed = down
			key.pressed = down
			_t.main.get_viewport().push_input(key)
			await _t.runner.simulate_frames(6)
	assert_bool(_t.main.undo_manager.can_undo()).override_failure_message("fixture: nothing to take back").is_true()
	await _sort()
	var faces := _node(0).rotation.y
	assert_str(_t.main.undo_manager.undo()).override_failure_message("Ctrl+Z takes back a %s" % step).is_empty()
	_at_home("after Ctrl+Z")
	assert_float(_node(0).rotation.y).is_equal_approx(faces, 0.001)
	assert_int(_said(SORTED)).override_failure_message(_log()).is_equal(1)


## An End waits for the landing of a Teleport when the table is sorted: the ring goes, nothing lands, and the unit has not acted.
func test_a_sort_closes_the_landing_ring_of_an_end() -> void:
	await _table("H", [{"name": "Teleport"}], 1, "gff")
	_mine().unit_properties["faction_folder"] = "wormhole_daemons_of_change"
	assert_bool(await _t.start(_mine())).is_true()
	_t.main.object_manager.set_movement_cap(CoreActivation.CAP_ADVANCE)
	var ended := []
	(func() -> void:
		await _t.end(_mine())
		ended.append(true)).call()
	await _t.runner.simulate_frames(3)
	assert_bool(_t.main.has_node("TeleportLanding")).override_failure_message("fixture: no ring:\n" + _log()).is_true()
	await _sort()
	assert_bool(_t.main.has_node("TeleportLanding")).override_failure_message("the ring stands").is_false()
	assert_array([_mine().is_activated, CoreActivation.session_open(_mine().unit_id)]).override_failure_message(_log()).is_equal([false, false])
	_at_home("the landing counts")


## The passengers of a wreck are being placed by hand when the table is sorted: the placement goes without a word.
func test_a_sort_closes_the_placement_beside_a_wreck() -> void:
	await _table("H", [], 3)
	var truck := _t.unit("gf", 1, "Truck", 1, 6, 0.0, 0.0, GUN, ["Transport(6)"])
	_t.main.radial_menu_controller._offer_spill_ghost(truck, _mine())
	await _t.runner.simulate_frames(2)
	var ghosts := func() -> int: return _t.main.radial_menu_controller.get_children().filter(func(c: Node) -> bool: return c is PlacementGhost).size()
	assert_int(ghosts.call()).override_failure_message("fixture: no placement is open").is_equal(1)
	await _sort()
	assert_int(ghosts.call()).override_failure_message("the placement stands").is_equal(0)
	assert_int(_said("beside the wreck")).override_failure_message(_log()).is_equal(0)
	_at_home("placed")


## A player places a copy the other table has asked for, and the link is lost and comes back: that table still waits, so the placement stands. Cut off
## here, it would count as a no, and the copy would be lost.
func test_a_rejoin_leaves_a_placement_open() -> void:
	await _table("H", [], 1)
	var ends := []
	var place := func() -> void:
		await _t.main._solo_rule_unit_ghost([{"r": 0.0125, "off": Vector2.ZERO}], PlacementGhost.circle_zone(Vector3.ZERO, 0.3), [], Rect2(-1, -1, 2, 2))
		ends.append(true)
	place.call()
	await _t.runner.simulate_frames(2)
	_t.main._end_play_on_replaced_table(false, false)
	await _t.runner.simulate_frames(3)
	assert_array(ends).override_failure_message("the placement is cut off").is_empty()
	get_tree().call_group(&"placement", "cancel")
	await _t.runner.simulate_frames(3)
	assert_array(ends).is_equal([true])


## No disc of a status, a wound or a marker of the players stays on the table behind a sort.
func test_a_sort_takes_every_disc_off(disc: String, test_parameters := [["ShakenMarker"], ["FatiguedMarker"], ["ActivatedMarker"], ["WoundMarker"], ["own"]]) -> void:
	await _table("H", [{"name": "Tough", "rating": 3}], 3)
	var menu: Node = _t.main.radial_menu_controller
	match disc:
		"ShakenMarker": _mine().is_shaken = true
		"FatiguedMarker": _mine().is_fatigued = true
		"ActivatedMarker": _mine().is_activated = true
		"WoundMarker": _mine().models[1].wounds_current = 1
		"own":
			_mine().models[1].add_marker("Poisoned")
			menu._on_marker_dialog_marker_added(_mine().models[1], UnitMarker.create_custom("Poisoned", Color.GREEN))
	menu.initialize_status_markers_for_unit(_mine())
	menu.initialize_wound_markers_for_unit(_mine())
	var discs := func() -> Array:
		var nodes: Array = [menu._get_unit_token_node(_mine())] + _mine().models.map(func(m: ModelInstance) -> Node3D: return m.node)
		return nodes.map(func(n: Node3D) -> Array: return menu._get_active_tokens(n)).filter(func(on: Array) -> bool: return not on.is_empty())
	assert_array(discs.call()).override_failure_message("fixture: no disc").is_not_empty()
	await _sort()
	assert_array(discs.call()).override_failure_message("still shown: %s" % [discs.call()]).is_empty()


## A guest gave its next activation to another unit and had not seen the sort: the host has sorted, so its bearer is not activated by it and nobody
## is held back for the other unit.
func test_a_hand_off_from_before_the_sort_does_not_count(late: bool, test_parameters := [[false], [true]]) -> void:
	await _table("O")
	SoloHarness.turn_token(_t.main, 2)
	var units := ["Leader", "Scout"].map(func(called: String) -> GameUnit:
		var x := 10.0 if called == "Leader" else 14.0
		return _t.unit("gff", 2, called, 1, 1, x, 8.0, GUN, ["Coordinate"] if called == "Leader" else []))
	units[0].unit_properties["faction_folder"] = "human_defense_force"
	var before: Array = _t.net.table_number.wire()
	if late:
		await _sort()
		_t.net.table_number.sorts += 1
	_t.net._on_raw_command(2, MPCommand.encode("coordinate_activation", 1, {"unit": units[0].unit_id, "receiver": units[1].unit_id, "round": 1}, before))
	await _t.runner.simulate_frames(3)
	assert_array([units[0].is_activated, units[1].was_activated_via_coordinate(), SoloHarness.coordinate_hold(_t.main) != 0]) \
		.override_failure_message(_log()).is_equal([not late, not late, not late])


## A unit that starts while it glides home starts at home: its move is measured from there, and it stands there at once.
func test_a_start_during_the_glide_is_a_start_at_home() -> void:
	await _table("H")
	_t.main.object_manager.sort_table(false)
	await _t.runner.simulate_frames(4)
	assert_array(_places()).override_failure_message("fixture: it is home already").is_not_equal(_homes())
	assert_bool(await _t.start(_mine())).is_true()
	_at_home("it starts on its way")


## The points of a Caster Group are those of the import again, whatever its losses had made of its income: with a refill that had counted fewer figures, and
## for a table that was rebuilt while one of them was gone, as a guest's is after a break in its line.
func test_a_sort_fills_up_the_points_of_a_group_with_losses(between: String, test_parameters := [["nothing"], ["a round"], ["a rebuilt table"]]) -> void:
	await _table("H", [{"name": "Caster Group"}])
	_t.need_epoch(CASTER_GROUP_EPOCH)
	_mine().initialize_caster_points()
	var full: int = _mine().casts_current
	assert_int(full).override_failure_message("fixture: no points").is_greater(0)
	for i in [3, 4]:
		var m: ModelInstance = _mine().models[i]
		m.wounds_current = 0
		m.is_alive = false
		_t.main.opr_army_manager.set_loose_model_dead(m.node, 1, true)
	if between == "a round":
		_mine().add_round_caster_points()
	elif between == "a rebuilt table":
		var again := GameUnit.from_dict(_mine().to_dict())
		_mine().casts_per_round = again.casts_per_round
	if between != "nothing":
		assert_int(_mine().casts_per_round).override_failure_message("fixture: the losses cost no income").is_less(full)
	_mine().casts_current = 0
	await _sort()
	assert_array([_mine().casts_current, _mine().casts_per_round]) \
		.override_failure_message("points and income, %d living" % _mine().get_alive_models().size()).is_equal([full, full])


## A unit was taken off the table for a fresh copy of it and the sort puts it back: it stands here itself, so no copy comes at the round start.
func test_a_sort_takes_back_the_promise_of_a_copy() -> void:
	await _table("H", [{"name": "Reinforcement"}])
	_mine().is_shaken = true
	await _t.main.solo_begin_reinforcement(_mine())
	assert_int(SoloController.reinforcement_due_round(_mine())).override_failure_message("fixture: nothing is promised:\n" + _log()).is_equal(2)
	await _sort()
	var units: int = _t.main.opr_army_manager.get_all_game_units().size()
	await ArrivalFacade.reinforcement_round_start(_t.main, 2)
	assert_int(_t.main.opr_army_manager.get_all_game_units().size()).override_failure_message("a copy stands beside it:\n" + _log()).is_equal(units)
	assert_int(_said("so no copy of it arrives")).override_failure_message(_log()).is_equal(1)
	_at_home("back")


## The computer has answered an activation, the table is sorted, and the unit acts again in the same round: that earns an answer again.
func test_the_computer_answers_again_after_a_sort() -> void:
	await _table("S")
	SoloHarness.hold_ai_reply(_t.main)
	await SoloHarness.human_activation(_t.main, _mine())
	assert_int(_t.main._solo_pending_replies).override_failure_message("fixture: no answer is owed:\n" + _log()).is_equal(1)
	await _sort()
	assert_int(_t.main._solo_pending_replies).override_failure_message("the answer from before the sort is still owed:\n" + _log()).is_zero()
	SoloHarness.hold_ai_reply(_t.main)
	await SoloHarness.human_activation(_t.main, _mine())
	assert_int(_t.main._solo_pending_replies).override_failure_message("the computer owes nothing:\n" + _log()).is_equal(1)
	_t.main._solo_pending_replies = 0


## Two players against the computer: the host has said yes to a guest's hand-off, and the computer's answer to it waits for the other unit. The sort
## takes the hand-off back and the answer with it, so the first activation afterwards is answered once, not twice.
func test_an_answer_that_waited_for_a_hand_off_goes_with_the_sort() -> void:
	await _table("O")
	SoloHarness.start(_t.main, [3], 1)
	SoloHarness.turn_token(_t.main, 2)
	var units := ["Leader", "Scout"].map(func(called: String) -> GameUnit:
		return _t.unit("gff", 2, called, 1, 1, 10.0 if called == "Leader" else 14.0, 8.0, GUN, ["Coordinate"] if called == "Leader" else []))
	units[0].unit_properties["faction_folder"] = "human_defense_force"
	for i in 2:
		_t.unit("gff", 3, "Computer %d" % i, 1, 1, 6.0 * i, -20.0)
	SoloHarness.hold_ai_reply(_t.main)
	_t.net._on_raw_command(2, MPCommand.encode("coordinate_activation", 1, {"unit": units[0].unit_id, "receiver": units[1].unit_id, "round": 1},
		_t.net.table_number.wire()))
	await _t.runner.simulate_frames(3)
	assert_array([SoloHarness.coordinate_hold(_t.main) != 0, _t.main._solo_pending_replies]) \
		.override_failure_message("fixture: no answer waits:\n" + _log()).is_equal([true, 1])
	await _sort()
	SoloHarness.hold_ai_reply(_t.main)
	await SoloHarness.human_activation(_t.main, _mine())
	assert_array([SoloHarness.coordinate_hold(_t.main) != 0, _t.main._solo_pending_replies]) \
		.override_failure_message("held, answers owed:\n" + _log()).is_equal([false, 1])
	SoloHarness.hold_ai_reply(_t.main, false)


## A round that begins or ends, or the roll-off for the deployment, is not cut in half: the press is refused with a sentence, and the host answers a
## guest's wish with a no.
func test_no_sort_while_something_is_opened(by: String, what: String, test_parameters := [["host", "round"], ["guest", "round"],
		["host", "roll-off"], ["guest", "roll-off"]]) -> void:
	await _table("O")
	var away := _places()
	var why := ActionReservation.ROUND_TURNS if what == "round" else "Wait for the roll-off."
	if what == "round":
		_t.main._solo_round_flow = 1
	else:
		_t.main._solo_deploy_fsm = {"phase": "rolling"}
	_t.net.wire.clear()
	if by == "host":
		_t.main._do_sort_table()
		assert_bool(_t.toast_shows(why)).is_true()
	else:
		_t.main._on_remote_sort_table(2, true, 7)
		assert_int(_said("Sort Table: not now. " + why)).override_failure_message(_log()).is_equal(1)
		var answers: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_sort_table")
		assert_array(answers.map(func(f: Dictionary) -> bool: return f.p.a[1])).is_equal([false])
	await _t.runner.simulate_frames(4)
	assert_array(_places()).override_failure_message("sorted").is_equal(away)
	_t.main._solo_round_flow = 0
	_t.main._solo_deploy_fsm = {}
