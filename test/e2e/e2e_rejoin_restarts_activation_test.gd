extends GdUnitTestSuite
## The link drops while a guest's unit acts, and the host sends the same table again. As after a load the activation begins
## again at its start: the walk is taken back at both tables, so nobody gets a second full move.
## Real: the main scene, the list import, the mouse drags, the shot through the core, the full state sent and received.
## Constructed: both tables are one (each move and mark reached the host), the other player's answers.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const StrafeFacade := preload("res://test/support/strafe_facade.gd")
const INCH := 0.0254
const AGAIN := ": the activation restarts from its start."
const HERO := {"id": "h", "selectionId": "hs", "joinToUnit": "as", "name": "Captain", "size": 1, "cost": 50, "quality": 3, "defense": 3,
	"rules": [{"name": "Hero", "label": "Hero"}], "items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": []}

var _t: SkirmishTable
var _asked := 0


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _row(id: String, called: String, size: int) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "name": called, "size": size, "cost": 100, "quality": 2, "defense": 5, "rules": [],
		"items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w",
		"name": "Rifle", "range": 24, "attacks": 2, "count": size, "specialRules": []}]}


## This table is the guest. Its unit Mine stands at z = 12 in with Other beside it, the host's ten Foes at `foe_z`.
func _table(system := "gf", hero := false) -> void:
	_t = await SkirmishTable.boot(self, "O")
	var units := [_row("a", "Mine", 5), _row("c", "Other", 5)]
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": system, "specialRules": [], "units": units + ([HERO] if hero else [])}, 1)
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": system, "specialRules": [], "units": [_row("b", "Foe", 10)]}, 2)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_put("Mine", 0.0, 12.0)
	_put("Other", 14.0, 12.0)
	_put("Foe", 0.0, -8.0)
	if hero:
		_put("Captain", 0.0, 13.6)
	_t.seat_guest(30.0)
	_t.net.is_host = false
	_asked = 0
	await _t.runner.simulate_frames(5)


func _unit(called: String) -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == called:
			return u
	return null


func _put(called: String, x_in: float, z_in: float) -> void:
	var u := _unit(called)
	for i in u.models.size():
		var n: Node3D = (u.models[i] as ModelInstance).node
		n.global_position = Vector3((x_in + (i % 5) * 1.5 - 3.0) * INCH, n.global_position.y, (z_in - int(i / 5.0) * 1.5) * INCH)


func _at(called: String) -> Array:
	return _unit(called).get_alive_models().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z).snapped(Vector2(0.0001, 0.0001)))


func _z(called: String) -> float:
	return snappedf((_unit(called).models[0] as ModelInstance).node.global_position.z / INCH, 0.01)


func _walk(dz_in: float, cap := CoreActivation.CAP_ADVANCE) -> void:
	await _t.walk(_unit("Mine"), 0.0, dz_in, cap, _unit("Mine").get_alive_models_with_attached())


func _state(replaced := false) -> Dictionary:
	_t.net.is_host = true
	ArmyImportFlow.send_state(_t.main, 2)
	_t.net.is_host = false
	var state: Dictionary = {}
	for f: Dictionary in _t.net.wire:
		if str(f["t"]) == "sync_game_state":
			state = bytes_to_var(var_to_bytes(f["p"]["state"]))
	if replaced:
		state["table_replaced"] = true
	return state


## The guest is back: the host's full state, and the agreed level right behind it, while the table is still being built.
func _rejoin(state := _state()) -> void:
	_t.net.wire.clear()
	_asked = 0
	_t.net.command_received.emit.call_deferred("restore_rules_automation", {}, 1)
	await ArmyImportFlow.join(_t.main, state)
	await _t.runner.simulate_frames(10)
	assert_int(_t.main.opr_army_manager.rules_automation).override_failure_message("the room is not Automatic").is_equal(RulesAutomation.Level.AUTOMATIC)


func _log() -> String:
	return "\n".join(_t.lines)


func _said(words: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(words)).size()


func _frames(method: String) -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == method)


## Mine shoots at Foe: seven to nine of its ten dice hit. The other player's dice are all 1; its first
## question of the kind `open_at` stays open.
func _shoot(open_at := "") -> void:
	assert_bool(SkirmishTable.next_dice(_t.main, [0, 0, 0, 0, 0, 0, 0, 1])).is_true()
	var ended: Array = []
	(func() -> void:
		await StrafeFacade.human_attack(_t.main, _unit("Mine"), _unit("Foe"))
		ended.append(true)).call()
	var until := Time.get_ticks_msec() + 20000
	while ended.is_empty() and Time.get_ticks_msec() < until:
		var open: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")
		if _asked < open.size():
			var p: Dictionary = open[_asked]["p"]
			if str(p["kind"]) == open_at:
				return
			_asked += 1
			_t.answer_owner(int(p["req"]), range(int(p["count"])).map(func(_i: int) -> int: return 1))
		await get_tree().process_frame


func test_the_cut_activation_begins_again_at_its_start(system: String, hero: bool, test_parameters := [["gf", false], ["gf", true], ["aof", true]]) -> void:
	await _table(system, hero)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := [_at("Mine"), _at("Captain") if hero else []]
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message("the first walk:\n" + _log()).is_equal(7.0)
	await _rejoin()
	assert_array([_at("Mine"), _at("Captain") if hero else []]).override_failure_message("not back at the start:\n" + _log()).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)
	for key in ["moved_round", "act_moved_round"]:
		assert_bool(_unit("Mine").unit_properties.has(key)).override_failure_message(key + " stands").is_false()
	assert_int(_frames("move_object_networked").size()).override_failure_message("the other table was not told").is_equal(6 if hero else 5)
	assert_array(_frames("sync_move_trails_undo")).is_not_empty()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message("the walk of the new start:\n" + _log()).is_equal(7.0)
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message("more than its Advance:\n" + _log()).is_equal(6.0)


## Another unit may act first: the cut one stands at its start before anybody can take that place.
func test_another_unit_acts_first() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	await _walk(-5.0)
	await _rejoin()
	assert_bool(await _t.start(_unit("Other"))).override_failure_message(_log()).is_true()
	await _t.walk(_unit("Other"), -5.0, 0.0, CoreActivation.CAP_ADVANCE)
	await _t.end(_unit("Other"))
	assert_array(_at("Mine")).is_equal(from)
	SoloHarness.turn_to(_t.main, 1)
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(_log()).is_true()
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message(_log()).is_equal(7.0)


func test_a_unit_that_did_not_move_stays() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	await _rejoin()
	assert_array(_at("Mine")).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)
	assert_array(_frames("move_object_networked")).is_empty()


## A second drop during the rebuild: the newer state is the one that counts, and the walk is still taken back, once.
func test_a_state_that_overtakes_the_rebuild_takes_the_walk_back_too() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	await _walk(-5.0)
	var state := _state()
	ArmyImportFlow.join(_t.main, state.duplicate(true))
	_t.main.save_manager.reset_restore_lock()
	await _rejoin(state)
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)


## Two states right after each other, both from before the way back: the second one waits for the first rebuild and then clears
## its table.
func test_a_state_that_waits_for_the_rebuild_keeps_the_way_back() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	await _walk(-5.0)
	var state := _state()
	ArmyImportFlow.join(_t.main, state.duplicate(true))
	await _rejoin(state)
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)
	assert_array(_frames("move_object_networked").map(func(f: Dictionary) -> Vector2:
		return Vector2(f["p"]["a"][1], f["p"]["a"][3]).snapped(Vector2(0.0001, 0.0001)))) \
		.override_failure_message("the host hears of the start, once").is_equal(from)


## The walk was lost with the link: the host's table still has the unit at its start.
func test_a_walk_the_host_never_saw() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	var state := _state()
	await _walk(-5.0)
	await _rejoin(state)
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(from)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message("more or less than its Advance:\n" + _log()).is_equal(6.0)


## The host's table: it has the walk and hears of the way back only through the frames the guest sent.
func test_the_hosts_table_takes_the_walk_back() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var from := _at("Mine")
	await _walk(-5.0)
	var state := _state()
	await _rejoin(state)
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].has("m"))
	state["table_replaced"] = true
	await _rejoin(state)
	_t.lines.clear()
	assert_float(_z("Mine")).override_failure_message("the host's table has no walk").is_equal(7.0)
	assert_int(int(_unit("Mine").unit_properties.get("moved_round", -1))).is_equal(1)
	for f: Dictionary in sent:
		_t.main.get_node("NetworkManager").callv(f["p"]["m"], f["p"]["a"])
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(from)
	for key in ["moved_round", "act_moved_round"]:
		assert_bool(_unit("Mine").unit_properties.has(key)).override_failure_message(key + " stands").is_false()
	assert_int(_said("Mine" + AGAIN)).is_equal(1)


## It walked to its transport and got in: it stays aboard, its models do not come back onto the table.
func test_a_unit_that_got_in_stays_aboard() -> void:
	await _table()
	var truck := _t.unit("gf", 1, "Truck", 1, 6, 0.0, 4.0, {}, ["Transport(11)"])
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(_unit("Mine"), truck, true)).is_true()
	await _t.runner.simulate_frames(20)
	var aboard := _at("Mine")
	await _rejoin()
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(aboard)
	assert_bool(_unit("Mine").unit_properties.has("embarked_in")).is_true()


## The control: a table the host loaded is another one. Nothing is taken back on it, also when the unit has the same id.
func test_a_loaded_table_keeps_its_places() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _rejoin(_state(true))
	assert_float(_z("Mine")).is_equal(7.0)
	assert_int(_said(AGAIN)).is_equal(0)


## The control: no activation was open, so a rejoin moves nothing.
func test_an_ended_activation_stays_ended() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _t.end(_unit("Mine"))
	await _rejoin()
	assert_float(_z("Mine")).is_equal(7.0)
	assert_bool(_unit("Mine").is_activated).is_true()
	assert_int(_said(AGAIN)).is_equal(0)


## A regiment's block goes back to its start together with its tray, turned as it stood there: no second full move.
func test_a_regiment_goes_back_with_its_tray(dz_in: float, turn: float, test_parameters := [[-4.0, 0.3], [0.0, 0.02]]) -> void:
	await _table("aofr")
	var tray := ModelInstance.new()
	tray.node = _t.main.opr_army_manager.form_regiment(_unit("Mine")).tray
	tray.node.set_meta("network_id", 7001)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var start := [_at("Mine"), snappedf(tray.node.global_position.z, 0.0001), snappedf(tray.node.rotation.y, 0.001)]
	if dz_in != 0.0:
		await _t.walk(_unit("Mine"), 0.0, dz_in, CoreActivation.CAP_ADVANCE, [tray])
		assert_float(tray.node.global_position.z).override_failure_message("fixture: the block did not walk").is_not_equal(start[1])
	tray.node.rotation.y += turn   # a small one leaves every figure within the 0.1 in that count as no move
	await _rejoin()
	var again: Node3D = (_t.main.opr_army_manager.regiments[_unit("Mine").unit_id] as Regiment).tray
	assert_array([_at("Mine"), snappedf(again.global_position.z, 0.0001), snappedf(again.rotation.y, 0.001)]) \
		.override_failure_message(_log()).is_equal(start)
	assert_int(_said(AGAIN)).is_equal(1)
	assert_array(_frames("move_object_networked").map(func(f: Dictionary) -> int: return int(f["p"]["a"][0]))) \
		.override_failure_message("the other table was not told about the tray").contains([7001])


## It left its transport in this activation: it stays out, and goes back to where it got out, never to the tray.
func test_a_unit_that_got_out_goes_back_to_where_it_got_out() -> void:
	await _table()
	var truck := _t.unit("gf", 1, "Truck", 1, 6, 0.0, 15.0, {}, ["Transport(11)"])
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(_unit("Mine"), truck, true)).is_true()
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(_log()).is_true()
	_t.disembark(_unit("Mine"))
	await _t.runner.simulate_frames(20)
	var out := _at("Mine")
	await _rejoin()
	assert_array(_at("Mine")).override_failure_message(_log()).is_equal(out)
	assert_bool(_unit("Mine").unit_properties.get("embarked_in", "") in ["", null]).is_true()


## The link breaks at the save: nothing has landed, so the shot begins again with the activation.
func test_a_shot_that_waits_for_its_saves_begins_again() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("defense")
	assert_int(_unit("Foe").get_alive_count()).is_equal(10)
	await _rejoin()
	assert_float(_z("Mine")).override_failure_message(_log()).is_equal(12.0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _shoot()
	assert_int(_unit("Foe").get_alive_count()).override_failure_message("no new shot:\n" + _log()).is_less(10)
	assert_bool(_unit("Mine").is_activated).is_true()


## The link breaks at the morale test: the fallen stay, and the unit has one walk from its start, not a second one on top.
func test_a_shot_that_has_landed_leaves_one_walk() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot("morale")
	var left := _unit("Foe").get_alive_count()
	assert_int(left).override_failure_message(_log()).is_between(1, 3)
	await _rejoin()
	assert_int(_unit("Foe").get_alive_count()).is_equal(left)
	assert_float(_z("Mine")).override_failure_message(_log()).is_equal(12.0)
	assert_int(_said("Mine" + AGAIN)).is_equal(1)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _walk(-5.0)
	assert_float(_z("Mine")).override_failure_message("more than its Advance:\n" + _log()).is_equal(6.0)


## The shot is over and only the step after it is left: the unit stays where it shot from, and its End offers the step again.
func test_a_unit_that_has_shot_keeps_its_place_and_its_step() -> void:
	await _table()
	_unit("Mine").unit_properties.merge({"faction_folder": "custodian_brothers", "special_rules": ["Hit & Run Shooter"]}, true)
	for m: ModelInstance in _unit("Mine").models:
		m.properties["special_rules"] = ["Hit & Run Shooter"]
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _walk(-5.0)
	await _shoot()
	assert_bool(CoreActivation.last_move_open(_unit("Mine"))).override_failure_message("no step after the shot:\n" + _log()).is_true()
	var left := _unit("Foe").get_alive_count()
	await _rejoin()
	assert_float(_z("Mine")).override_failure_message(_log()).is_equal(7.0)
	assert_int(_said(AGAIN)).is_equal(0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _t.end(_unit("Mine"))
	assert_bool(CoreActivation.last_move_open(_unit("Mine"))).override_failure_message("the step is lost:\n" + _log()).is_true()
	assert_int(_unit("Foe").get_alive_count()).is_equal(left)
