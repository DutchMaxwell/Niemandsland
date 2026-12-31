extends GdUnitTestSuite
## E2E: a player walks an Ethereal unit and is then asked for its landing, although another unit walked before it. The check
## of the walked route has to start where this unit stood, not read the way the computer (or an Auto button) walked last.
##
## Real: main.tscn, the computer's own activation, the drag (grab, move, release), the card's Activate and End, the landing
## ring, the rules core. Constructed: the units.
const ETHEREAL := {"faction_folder": "shadow_stalkers", "special_rules": ["Ethereal"]}
const INCH := 0.0254

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _ethereal_unit(models: int) -> GameUnit:
	var u := _t.unit("aof", 1, "Phantoms", models, 1, -20.0, 0.0)
	u.unit_properties.merge(ETHEREAL.duplicate(true), true)
	return u


## Start, "Later" for the landing before the move, a drag of 5 in under `cap`, then End. Answers the ring after the walk by a
## landing 3 in further on, where the unit then stands. True when that ring came up.
func _walk_and_end(u: GameUnit, cap: int) -> bool:
	var from: float = u.models[0].node.global_position.x / INCH
	SoloHarness.press_deploy_ui_button.call_deferred(_t.main, "Later")
	assert_bool(await _t.start(u)).override_failure_message("\n".join(_t.lines)).is_true()
	await _t.runner.simulate_frames(2)
	await _t.walk(u, 5.0, 0.0, cap)
	assert_float(u.models[0].node.global_position.x / INCH).override_failure_message("the drag").is_equal_approx(from + 5.0, 0.1)
	var asked := [false]
	_land.call_deferred(asked)
	await _t.end(u)
	await _t.runner.simulate_frames(2)
	if asked[0]:
		assert_float(u.models[0].node.global_position.x / INCH).override_failure_message("the landing:\n" + "\n".join(_t.lines)).is_equal_approx(from + 8.0, 0.1)
	return asked[0]


## Answers the ring whenever it comes up within the next 600 frames (the Auto button walks first).
func _land_when_asked(asked: Array) -> void:
	for i in 600:
		await get_tree().process_frame
		if _t == null or asked[0]:
			return
		_land(asked)


func _land(asked: Array) -> void:
	var ghost := _t.main.get_node_or_null("TeleportLanding") as PlacementGhost
	if ghost == null:
		return
	asked[0] = true
	ghost._cursor = ghost._cursor + Vector3(3.0 * INCH, 0.0, 0.0)
	ghost._finish(ghost.is_valid_now())


## The computer's unit really walks (to the one objective), so its way is the last one the table knows.
func _computer_walks() -> void:
	_t.main.solo_controller.objectives_provider = func() -> Array: return [Vector3(8.0 * INCH, 0.0, 0.0)]
	_t.main.solo_controller.objective_owner_of = func(_i: int) -> int: return 0
	var foe := _t.unit("aof", 2, "Corsairs", 3, 1, 20.0, 0.0, {"name": "Blade", "range_in": 0, "attacks": 1, "count": 3, "rules": []})
	var at: Vector3 = foe.models[0].node.global_position
	assert_object(await SoloHarness.activate_one_ai(_t.main)).is_same(foe)
	assert_float(foe.models[0].node.global_position.distance_to(at) / INCH).override_failure_message("the computer's unit walks:\n" + "\n".join(_t.lines)).is_greater(1.0)


## AoF core rules 3.6.1, Ethereal: placed within 6 in, 6 in less movement. Rush 12 in, so a walk of 5 in leaves room.
func test_the_landing_is_offered_after_the_computer_has_walked(models: int, test_parameters := [[1], [5]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var u := _ethereal_unit(models)
	await _computer_walks()
	assert_bool(await _walk_and_end(u, CoreActivation.CAP_RUSH)).override_failure_message("\n".join(_t.lines)).is_true()
	assert_int(_t.count("Ethereal: trail")).is_equal(0)


## The same with a Hero in the unit: every model of both starts where it stood.
func test_the_landing_is_offered_to_a_unit_with_a_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var u := _ethereal_unit(3)
	var hero := _t.unit("aof", 1, "Champion", 1, 3, -21.5, 0.0)
	hero.unit_properties.merge(ETHEREAL.duplicate(true), true)
	EquipmentDistributor.attach_hero_to_unit(hero, u)
	await _computer_walks()
	assert_bool(await _walk_and_end(u, CoreActivation.CAP_RUSH)).override_failure_message("\n".join(_t.lines)).is_true()


## An Instinctive unit is read with the table's sight from its start, so the models named as its start stand there while the
## board is read. Only its own: a unit of the other side is moved while the activation is open, after the computer's walk
## or with no walk before (then the start comes from the open activation alone).
func test_the_start_board_of_an_instinctive_unit_moves_nobody_else(walked: bool, test_parameters := [[true], [false]]) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var u := _t.unit("aof", 1, "Goblins", 2, 1, -20.0, 0.0)
	u.unit_properties.merge({"faction_folder": "goblins", "special_rules": ["Instinctive"]}, true)
	assert_bool(CoreActivation.has_instinctive(u)).is_true()
	if walked:
		await _computer_walks()
	else:
		_t.unit("aof", 2, "Corsairs", 3, 1, 20.0, 0.0)
	var began: Array = u.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	assert_bool(await _t.start(u)).override_failure_message("\n".join(_t.lines)).is_true()
	await _t.walk(u, 5.0, 0.0, CoreActivation.CAP_RUSH)
	var foe: GameUnit = _t.main.opr_army_manager.game_units.values().filter(func(g: GameUnit) -> bool: return g.get_name() == "Corsairs")[0]
	for m in foe.models:
		m.node.global_position += Vector3(0.0, 0.0, 2.0 * INCH)
	var core: Object = DangerousHarness.core_node(_t.main)
	var h := CoreActivation.capture(_t.main, false, u)
	var units: Dictionary = core.plain_of(h)["units"]
	core.release(h)
	for i in 2:
		assert_vector(_at(units[u.unit_id]["positions"][i])).is_equal_approx(began[i], Vector3.ONE * 0.001)
	for i in 3:
		assert_vector(_at(units[foe.unit_id]["positions"][i])).is_equal_approx(foe.models[i].node.global_position, Vector3.ONE * 0.001)


func _at(p: Variant) -> Vector3:
	return p if p is Vector3 else Vector3(p[0], p[1], p[2])


## Two players at one table and in an online room: the last way is the one an Auto button walked, here the unit's own of the round before.
func test_the_landing_is_offered_after_an_auto_button_has_walked(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	var u := _ethereal_unit(1)
	var foe := _t.unit("aof", 2, "Corsairs", 3, 1, 20.0, 0.0)
	SoloHarness.press_deploy_ui_button.call_deferred(_t.main, "Later")
	assert_bool(await _t.start(u)).is_true()
	await _t.runner.simulate_frames(2)
	await SoloHarness.auto_verb(_t.main, u, AiDecision.Action.RUSH, foe)
	await _t.runner.simulate_frames(2)
	assert_array(_t.main.solo_controller.last_move_paths).override_failure_message("the Auto button walks:\n" + "\n".join(_t.lines)).is_not_empty()
	u.models[0].node.global_position = Vector3(-14.0 * INCH, 0.0, 0.0)   # not where that way began
	foe.is_activated = true   # the other side's one activation closes the round, and this side opens the next
	await _t.main.hotseat_record_activation(2)
	await _t.runner.simulate_frames(2)
	assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	assert_bool(await _walk_and_end(u, CoreActivation.CAP_RUSH)).override_failure_message("\n".join(_t.lines)).is_true()


## The unit's own Auto button in this activation: that walk is the one the landing is checked against.
func test_the_landing_is_offered_after_the_units_own_auto_rush() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var u := _ethereal_unit(1)
	await _computer_walks()
	var near := _t.unit("aof", 2, "Executioners", 3, 1, -12.5, 0.0)
	SoloHarness.press_deploy_ui_button.call_deferred(_t.main, "Later")
	assert_bool(await _t.start(u)).is_true()
	await _t.runner.simulate_frames(2)
	var asked := [false]
	_land_when_asked(asked)
	await SoloHarness.auto_verb(_t.main, u, AiDecision.Action.RUSH, near)
	await _t.runner.simulate_frames(2)
	assert_float(u.models[0].node.global_position.x / INCH).override_failure_message("the Auto button walks:\n" + "\n".join(_t.lines)).is_greater(-19.0)
	assert_bool(asked[0]).override_failure_message("\n".join(_t.lines)).is_true()


## The control: the same walk before the computer has moved anything.
func test_the_landing_is_offered_before_anybody_has_walked() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var u := _ethereal_unit(1)
	_t.unit("aof", 2, "Corsairs", 3, 1, 20.0, 0.0)
	assert_bool(await _walk_and_end(u, CoreActivation.CAP_RUSH)).override_failure_message("\n".join(_t.lines)).is_true()


## An Advance of 5 in is too long with the 6 in taken off: the log gives that reason.
func test_a_walk_that_is_too_long_is_refused_for_its_length() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var u := _ethereal_unit(1)
	await _computer_walks()
	assert_bool(await _walk_and_end(u, CoreActivation.CAP_ADVANCE)).is_false()
	var said := _t.lines.filter(func(l: String) -> bool: return l.begins_with("Ethereal: "))
	assert_array(said).has_size(1)
	assert_str(said[0]).contains("the Advance allowance is 0.0")


## A player is lost while the start asks for its landing: nobody can answer any more, so that start ends. It holds no autosave
## back, no activation is open, and the unit starts again and is asked again.
func test_a_start_ends_when_its_landing_is_cut_short() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var u := _ethereal_unit(1)
	var over: Array = []
	var press := func() -> void: over.append(await _t.main.core_activation_start(u))
	press.call()
	await _t.runner.simulate_frames(3)
	assert_bool(_t.main.has_node("TeleportLanding")).override_failure_message("\n".join(_t.lines)).is_true()
	assert_bool(CoreActivation.work_is_open()).is_true()
	_t.main.network_manager.player_disconnected.emit(9)
	await _t.runner.simulate_frames(3)
	assert_array(over).override_failure_message("the start waits for ever").is_equal([true])
	assert_bool(CoreActivation.work_is_open()).override_failure_message("it holds the autosave back").is_false()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	SoloHarness.press_deploy_ui_button.call_deferred(_t.main, "Later")
	assert_bool(await _t.start(u)).is_true()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_true()


## Saves this table, opens the file and answers the unit called Phantoms in it.
func _saved_and_opened() -> GameUnit:
	var path := "user://a_landing_at_the_start.nml"
	assert_int(_t.main.save_manager.save_game(path)).is_equal(OK)
	assert_int(await _t.main.save_manager.load_game(path)).is_equal(OK)
	DirAccess.remove_absolute(path)
	await _t.runner.simulate_frames(5)
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == "Phantoms":
			return u
	return null


## Phantoms of an imported list, 20 in left of the middle of the table, and a foe far away, in the seat "S" the computer's.
func _imported_phantoms(seat: String) -> GameUnit:
	_t = await SkirmishTable.boot(self, seat)
	for row: Array in [[1, "Phantoms", -20.0], [2, "Corsairs", 20.0]]:
		await _t.import_data({"id": "l%d" % row[0], "name": row[1], "gameSystem": "aof", "specialRules": [], "units": [{"id": "u%d" % row[0],
			"selectionId": "s%d" % row[0], "name": row[1], "size": 1, "cost": 50, "quality": 4, "defense": 4, "rules": [], "items": [], "upgrades": [],
			"selectedUpgrades": [], "weapons": [], "loadout": []}]}, row[0], seat == "S" and row[0] == 2)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var mine: GameUnit
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		var left: bool = u.get_name() == "Phantoms"
		var node: Node3D = u.models[0].node
		node.global_position = Vector3((-20.0 if left else 20.0) * INCH, node.global_position.y, 0.0)
		if left:
			mine = u
	mine.unit_properties.merge(ETHEREAL.duplicate(true), true)
	await _t.runner.simulate_frames(3)
	return mine


## The unit has landed `dx_in` further on: it is not asked again, it still pays with its movement, and the log says so once.
func _assert_landed_once(u: GameUnit, dx_in: float) -> void:
	assert_bool(await _t.start_and_land(u, 3.0)).override_failure_message("a second landing:\n" + "\n".join(_t.lines)).is_false()
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("\n".join(_t.lines)).is_true()
	assert_float(u.models[0].node.global_position.x / INCH).is_equal_approx(-20.0 + dx_in, 0.01)
	assert_dict(CoreActivation.bands(_t.main, u)).is_equal({"advance": 0.0, "rush": 6.0, "charge": 6.0})
	assert_int(_t.count("Ethereal: Phantoms has landed in this activation already")).is_equal(1)


## AoF core rules 3.6.1, Ethereal: once per activation. A unit lands as its activation begins and the game is saved: the file holds it where it
## landed. Whoever opens that file goes on with this activation, in a game that has counted other activations meanwhile. In the next
## round it is asked again. A landing of 0.05 in is one too.
func test_a_landing_at_the_start_counts_after_a_load(seat: String, dx_in: float, test_parameters := [["S", 3.0], ["H", 3.0], ["H", 0.05]]) -> void:
	var u := await _imported_phantoms(seat)
	assert_bool(await _t.start_and_land(u, dx_in)).override_failure_message("fixture: no ring:\n" + "\n".join(_t.lines)).is_true()
	var counted: int = AiActRecorder.activation_serial
	AiActRecorder.activation_serial += 5
	u = await _saved_and_opened()
	await _assert_landed_once(u, dx_in)
	CoreActivation.close_session(_t.main, u.unit_id)
	_t.main.opr_army_manager.current_round += 1
	assert_bool(await _t.start_and_land(u, 3.0)).override_failure_message("not asked in the next round:\n" + "\n".join(_t.lines)).is_true()
	AiActRecorder.activation_serial = counted


## Sort Table puts the unit back as imported: its next start in this round is asked for a landing again, and nothing is paid for the first.
func test_a_sort_forgets_the_landing() -> void:
	var u := await _imported_phantoms("H")
	assert_bool(await _t.start_and_land(u, 3.0)).override_failure_message("fixture: no ring:\n" + "\n".join(_t.lines)).is_true()
	assert_dict(CoreActivation.bands(_t.main, u)).is_equal({"advance": 0.0, "rush": 6.0, "charge": 6.0})
	_t.main.object_manager.sort_table(false)
	await get_tree().create_timer(2.0).timeout
	for mark: String in ["start_landing", "teleport_used_this_activation", "teleport_activation", "teleport_to"]:
		assert_bool(u.unit_properties.has(mark)).override_failure_message(mark + " stands").is_false()
	u.models[0].node.global_position = Vector3(-20.0 * INCH, u.models[0].node.global_position.y, 0.0)
	SoloHarness.press_deploy_ui_button.call_deferred(_t.main, "Later")
	assert_bool(await _t.start(u)).override_failure_message("\n".join(_t.lines)).is_true()
	assert_dict(CoreActivation.bands(_t.main, u)).override_failure_message("\n".join(_t.lines)).is_equal({"advance": 6.0, "rush": 12.0, "charge": 12.0})


## A guest's unit lands as its activation begins. The host knows it from the guest's messages alone, and saves: the same. The guest's link
## may break after any of them. The mark goes out before the place. With the mark alone the unit stands where it was and is asked again;
## with both it has landed, also when the host has not heard of the start yet. The same for a landing of 0.05 in.
@warning_ignore('unused_parameter')
func test_the_hosts_file_knows_a_guests_landing(last: String, dx_in: float,
		test_parameters := [["start", 3.0], ["place", 3.0], ["mark", 3.0], ["place", 0.05], ["mark", 0.05]]) -> void:
	var u := await _imported_phantoms("O")
	_t.net.is_host = false
	assert_bool(await _t.start_and_land(u, dx_in)).override_failure_message("fixture: no ring:\n" + "\n".join(_t.lines)).is_true()
	_t.main.save_manager.note_activation_end()   # this table is the host's from here on: it has no activation of its own
	for key: String in ["teleport_used_this_activation", "teleport_activation", "teleport_to"]:
		u.unit_properties.erase(key)
	var sent: Array = bytes_to_var(var_to_bytes(_t.net.wire))
	var order := []
	for f: Dictionary in sent:
		if f["p"] is Dictionary and (f["p"].get("m") == "move_objects_batch_networked" or f["p"].get("m") == "sync_unit_property" \
				and f["p"]["a"][1] == "start_landing"):
			order.append(f["p"]["m"])
	assert_array(order).is_equal(["sync_unit_property", "move_objects_batch_networked"])
	_t.net.replay_on_host(u, ["start_landing", "activation_started_round"])
	if last == "start":
		for f: Dictionary in sent:
			if str(f["t"]) == "activation_start":
				CoreActivation.on_start_told(_t.main, f["p"], 1)
		assert_dict(CoreActivation.told_start(1)).override_failure_message("fixture: the host knows of no start").is_not_empty()
	elif last == "mark":
		u.models[0].node.global_position.x = -20.0 * INCH
	u = await _saved_and_opened()
	if last == "mark":
		assert_bool(await _t.start_and_land(u, 3.0)).override_failure_message("not asked again:\n" + "\n".join(_t.lines)).is_true()
		assert_dict(CoreActivation.bands(_t.main, u)).is_equal({"advance": 0.0, "rush": 6.0, "charge": 6.0})
	else:
		await _assert_landed_once(u, dx_in)
