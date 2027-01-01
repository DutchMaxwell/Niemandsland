extends GdUnitTestSuite
## The link breaks while a guest's unit is in its step after a shot. Nothing of the step is rolled before its End, so it goes back to where it
## began, with its marks: who comes back has the whole step again, for one who stays away there was none. (GF army book v3.6.1, Hit & Run.)
## Real: the main scene, the list import, the mouse drags, the shot through the core, the full state sent and received.
## Constructed: both tables are one (each move and mark reached the host), the other player's answers.

const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const StrafeFacade := preload("res://test/support/strafe_facade.gd")
const Boot := preload("res://test/e2e/e2e_boot.gd")
const HandWoundsFacade := preload("res://test/support/hand_wounds_facade.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const RollLog := preload("res://test/support/roll_log_facade.gd")
const INCH := 0.0254
const BOOK := {"gf": "ewbra8nv3nq3k27p", "aof": "qtuyeoRfXKlNflK0", "aofr": "qtuyeoRfXKlNflK0"}   # Custodian Brothers, Wood Elves
const AGAIN := "Mine: the activation restarts from its start."
const BACK := "Mine: the step after its shot was cut off and goes back to where it began."

var _t: SkirmishTable
var _tray: ModelInstance
var _from: Array   # where Mine stood at its Start
var _front: Vector3   # and the middle of its front edge, as a block
var _limit: bool = GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _limit
	_tray = null
	if _t != null:
		_t.teardown()
	_t = null


func _row(sys: String, id: String, called: String, size: int, rules: Array, more := {}) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "armyId": BOOK[sys], "name": called, "size": size, "cost": 100, "quality": 3, "defense": 3,
		"rules": rules.map(func(r: String) -> Dictionary: return {"name": r, "label": r}), "items": [], "upgrades": [], "selectedUpgrades": [],
		"weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w", "name": "Rifle", "range": 24, "attacks": 2, "count": size, "specialRules": []}]}.merged(more, true)


## This table is the guest: Mine (with a Captain or as a block) has walked 2" (or `stood`) and shot at Foe. Its step is open.
## `only_walk`: it has not shot yet.
func _step_open(sys: String, joined := false, rules: Array = ["Hit & Run"], stood := false, only_walk := false, size := 5) -> void:
	GraphicsSettings.enforce_movement_limit = true
	_t = await SkirmishTable.boot(self, "O")
	_t.need_epoch(249)
	var mine := [_row(sys, "a", "Mine", size, rules)]
	if joined:
		mine.append(_row(sys, "h", "Captain", 1, ["Hero"] + rules, {"joinToUnit": "as"}))
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": sys, "specialRules": [], "units": mine}, 1)
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": sys, "specialRules": [], "units": [_row(sys, "b", "Foe", 10, [])]}, 2)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_put("Mine", 0.0, 12.0)
	_put("Foe", 0.0, -4.0)
	if joined:
		_put("Captain", 3.0, 13.6)
	if sys == "aofr":
		_tray = ModelInstance.new()
		_tray.node = _t.main.opr_army_manager.form_regiment(_unit("Mine")).tray
		_tray.node.set_meta("network_id", 7001)
		if (_tray.node as RegimentTray).facing_dir().z > 0.0:
			_tray.node.rotation.y += PI   # its front to Foe
	_t.seat_guest(30.0)
	_t.net.is_host = false
	await _t.runner.simulate_frames(5)
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(_log()).is_true()
	_from = _places()
	_front = _front_edge()
	if not stood:
		await _drag(-2.0)
	if only_walk:
		return
	await _shoot()
	assert_int(int(_unit("Mine").unit_properties.get("shot_round", -1))).override_failure_message("fixture: no shot\n" + _log()).is_equal(1)
	assert_int(_offers()).override_failure_message("fixture: no step\n" + _log()).is_equal(1)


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


## Where all of them stand, a block's facing too.
func _places() -> Array:
	var tray: Array = RegimentTray.trays_of(_unit("Mine").get_alive_models()).map(func(t: RegimentTray) -> float: return snappedf(t.rotation.y, 0.001))
	return _unit("Mine").get_alive_models_with_attached().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z).snapped(Vector2(0.0001, 0.0001))) + tray


## The middle of the block's front edge.
func _front_edge() -> Vector3:
	return (_tray.node as RegimentTray).core_pose()["anchor"] if _tray != null else Vector3.INF


## [walked, walked in its own activation, stepped] of Mine and its Captain.
func _marks() -> Array:
	return ([_unit("Mine")] + _unit("Mine").get_attached_heroes()).map(func(u: GameUnit) -> Array:
		return ["moved_round", "act_moved_round", "hit_and_run_round"].map(func(key: String) -> int: return int(u.unit_properties.get(key, -1))))


func _drag(dz_in: float, who := "Mine") -> void:
	var picked: Array = [_tray] if _tray != null else _unit(who).get_alive_models_with_attached() if dz_in < 0.0 else _unit(who).get_alive_models()
	await _t.walk(_unit("Mine"), 0.0, dz_in, CoreActivation.CAP_ADVANCE, picked)


func _log() -> String:
	return "\n".join(_t.lines)


func _said(words: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(words)).size()


func _offers() -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(" may step ") and l.contains("then press End")).size()


## The volley; the other player blocks all of it.
func _shoot() -> void:
	var asked := 0
	var ended: Array = []
	(func() -> void:
		await StrafeFacade.human_attack(_t.main, _unit("Mine"), _unit("Foe"), false)
		ended.append(true)).call()
	var until := Time.get_ticks_msec() + 20000
	while ended.is_empty() and Time.get_ticks_msec() < until:
		var open: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")
		if asked < open.size():
			var p: Dictionary = open[asked]["p"]
			asked += 1
			_t.answer_owner(int(p["req"]), range(int(p["count"])).map(func(_i: int) -> int: return 6))
		await get_tree().process_frame
	await _t.runner.simulate_frames(5)


## The guest is back in time: the host's full state, and the agreed level right behind it.
func _rejoin() -> void:
	_t.net.is_host = true
	ArmyImportFlow.send_state(_t.main, 2)
	_t.net.is_host = false
	var state: Dictionary = {}
	for f: Dictionary in _t.net.wire:
		if str(f["t"]) == "sync_game_state":
			state = bytes_to_var(var_to_bytes(f["p"]["state"]))
	_t.net.wire.clear()
	_t.net.command_received.emit.call_deferred("restore_rules_automation", {}, 1)
	await ArmyImportFlow.join(_t.main, state)
	await _t.runner.simulate_frames(10)
	if _tray != null:
		_tray.node = (_t.main.opr_army_manager.regiments[_unit("Mine").unit_id] as Regiment).tray


## The host's full state, as it arrives at the player of Mine.
func _state_for_the_guest() -> Dictionary:
	ArmyImportFlow.send_state(_t.main, 1)
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state")
	_t.net.wire.clear()
	return bytes_to_var(var_to_bytes(sent.back()["p"]["state"]))


## The guest's game was closed and is opened again: that state, and the agreed level right behind it.
func _opens_again(state: Dictionary) -> void:
	_t.net.is_host = false
	CoreActivation.reset_all(_t.main)
	_t.net.command_received.emit.call_deferred("restore_rules_automation", {}, 1)
	await ArmyImportFlow.join(_t.main, state)
	await _t.runner.simulate_frames(10)


## What the guest has told the host of its activation.
func _told() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "activation_start").duplicate(true)


## The activation is gone here, and this table knows of it what the host was told (`told`: what reached it).
func _forgotten(told: Array) -> void:
	for id: String in CoreActivation._sessions.keys():
		CoreActivation.close_session(_t.main, id, false)
	_t.net.is_host = true
	for f: Dictionary in told:
		CoreActivation.on_start_told(_t.main, bytes_to_var(var_to_bytes(f["p"])), 1)
	assert_dict(CoreActivation.told_start(1)).override_failure_message("fixture: the host knows of no start").is_not_empty()


## The guest stays away: this table is the host now.
func _host_ends_it(told := _told()) -> void:
	_forgotten(told)
	_t.net.peer_to_slot = {2: 2}
	await CoreActivation.settle_cut(_t.main, 1, true)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()


func _mines() -> void:
	var o: Node3D = _t.main.terrain_overlay
	for x in range(-9, 10):
		for z in range(8, 20):
			o.grid_cells[o.world_to_cell(Vector3(x * INCH, 0.0, z * INCH))] = TerrainRules.TerrainType.DANGEROUS


func _dangerous() -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.to_lower().contains("dangerous")).size()


## `who` takes the first inch of the step (null: a turn of the block). `away`: the guest does not come back.
func test_a_cut_step_goes_back_to_where_it_began(sys: String, joined: bool, who: String, away: bool, test_parameters := [
		["gf", false, "Mine", false], ["gf", false, "Mine", true], ["gf", true, "Mine", false], ["gf", true, "Captain", false],
		["gf", true, "Captain", true], ["aof", false, "Mine", false], ["aofr", false, "Mine", false], ["aofr", false, "Mine", true]]) -> void:
	await _step_open(sys, joined)
	var began := _places()
	var marks := _marks()
	var away_in := -1.0 if sys == "aofr" else 1.0   # a block goes forward
	await _drag(away_in, who)
	assert_array(_places()).override_failure_message("fixture: nobody stepped\n" + _log()).is_not_equal(began)
	assert_int(_marks().filter(func(m: Array) -> bool: return m[2] == 1).size()).override_failure_message("fixture: the drop marks no use\n" + _log()).is_equal(1)
	if away:
		await _host_ends_it()
	else:
		await _rejoin()
	assert_array(_places()).override_failure_message("not where the step began:\n" + _log()).is_equal(began)
	assert_array(_marks()).override_failure_message(_log()).is_equal(marks)
	assert_int(_said(BACK)).override_failure_message(_log()).is_equal(1)
	if away:
		return
	assert_int(int(_unit("Mine").unit_properties.get("shot_round", -1))).override_failure_message("the shot stands").is_equal(1)
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(_log()).is_true()
	var offered := _offers()
	await _t.end(_unit("Mine"))
	assert_int(_offers() - offered).override_failure_message("the step is not offered again:\n" + _log()).is_equal(1)
	await _drag(2.5 * away_in, who)
	assert_array(_places()).override_failure_message("the whole step is refused:\n" + _log()).is_not_equal(began)
	await _t.end(_unit("Mine"))
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()
	assert_int(_said("steps up to 2.")).override_failure_message(_log()).is_equal(1)


## "Stay" on the card of the step: every drag of it goes back, a joined Hero's and a block's too, with the marks. The other table is told of each.
func test_to_stay_takes_every_drag_back(sys: String, joined: bool, key: bool, test_parameters := [["gf", false, false], ["gf", true, true],
		["aof", true, false], ["aofr", false, false], ["aofr", false, true]]) -> void:
	await _step_open(sys, joined)
	var began := _places()
	var marks := _marks()
	for who: String in ["Mine", "Captain" if joined else "Mine"]:
		var before := _places()
		await _drag(-1.0 if sys == "aofr" else 1.0, who)
		assert_array(_places()).override_failure_message("fixture: %s has not stepped\n%s" % [who, _log()]).is_not_equal(before)
	var radial: Node = _t.main.radial_menu_controller
	var finished: Callable = radial.match_finished
	radial.match_finished = func() -> bool: return true   # the first End is refused: the step is back all the same, and nobody has used his
	for refused in [true, false]:
		if key:
			_t.runner.simulate_key_pressed(KEY_ESCAPE)
		else:
			assert_bool(_t.press_button("Stay")).override_failure_message("no card").is_true()
		await _t.runner.simulate_frames(10)
		assert_array(_places()).override_failure_message("not where the step began (refused %s):\n%s" % [refused, _log()]).is_equal(began)
		assert_array(_marks()).override_failure_message("refused %s:\n%s" % [refused, _log()]).is_equal(marks)
		radial.match_finished = finished
	assert_int(_t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_move_trails_undo").size()).is_equal(2)
	assert_bool(_unit("Mine").is_activated).override_failure_message("the activation is still open:\n" + _log()).is_true()
	assert_int(_said("steps up to")).override_failure_message(_log()).is_equal(0)


## A figure is dragged and then turned while the step is open, and the player stays: it faces as before, and Ctrl+Z does not turn it again. A figure of another unit
## that is selected with it does not turn at all.
func test_to_stay_leaves_no_turn_to_undo() -> void:
	await _step_open("gf")
	var om: Node3D = _t.main.object_manager
	var figure: Node3D = _unit("Mine").models[0].node
	var faced := figure.rotation.y
	var other: Node3D = _t.unit("gf", 1, "Beside", 1, 1, 10.0, -6.0).models[0].node
	other.reparent(om)
	var stood := other.rotation.y
	await _drag(1.0)
	var dragged := figure.rotation.y
	assert_float(absf(angle_difference(faced, dragged))).override_failure_message("fixture: the drag has not turned it").is_greater(0.05)
	om._deselect_all()
	om._add_to_selection(figure)
	om._add_to_selection(other)
	om.begin_rotation_capture()
	assert_array(om.rotation_objects()).override_failure_message("who turns").contains_exactly([figure])
	for node: Node3D in om.rotation_objects():
		node.rotation.y += 0.5
	om.commit_rotation_capture()
	assert_float(other.rotation.y).is_equal_approx(stood, 0.001)
	assert_bool(_t.main.undo_manager.can_undo_for(_t.net.get_my_peer_id())).override_failure_message("fixture: no turn to undo").is_true()
	assert_bool(_t.press_button("Stay")).override_failure_message("no card").is_true()
	await _t.runner.simulate_frames(10)
	assert_float(angle_difference(faced, figure.rotation.y)).override_failure_message("the turn stays:\n" + _log()).is_equal_approx(0.0, 0.001)
	_t.runner.simulate_key_pressed(KEY_Z, false, true)
	await _t.runner.simulate_frames(5)
	assert_float(angle_difference(faced, figure.rotation.y)).override_failure_message("Ctrl+Z turns it again:\n" + _log()).is_equal_approx(0.0, 0.001)


## How often remote call `m` has left this table.
func _sent(m: String) -> int:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == m).size()


## Every figure of Mine, the fallen too: its number -> [place, facing].
func _figures() -> Dictionary:
	var out := {}
	for m: ModelInstance in _unit("Mine").models:
		out[int(m.node.get_meta("network_id"))] = [m.node.global_position, m.node.rotation.y]
	return out


## The same as the other table has them, which had them as in `seen` before what has left this one since.
func _peer(seen: Dictionary) -> Dictionary:
	var has := seen.duplicate(true)
	for f: Dictionary in _t.net.wire:
		var kind := str(f["p"].get("m")) if f["p"] is Dictionary else ""
		var moves := kind in ["move_object_networked", "move_objects_batch_networked"]
		if not moves and not kind in ["rotate_object_networked", "rotate_objects_batch_networked"]:
			continue
		var rows: Array = f["p"]["a"][0] if f["p"]["a"][0] is Array else f["p"]["a"]
		for i in range(0, rows.size(), 4 if moves else 2):
			if has.has(int(rows[i])):
				has[int(rows[i])][0 if moves else 1] = Vector3(rows[i + 1], rows[i + 2], rows[i + 3]) if moves else rows[i + 1]
	return has


## Both tables have every figure of Mine as in `right`.
func _both_have(right: Dictionary, seen: Dictionary, why: String) -> void:
	var tables := {"here": _figures(), "at the other table": _peer(seen)}
	for table: String in tables:
		for id: int in right:
			var is_at: Array = tables[table][id]
			assert_float(Vector2(is_at[0].x - right[id][0].x, is_at[0].z - right[id][0].z).length() / INCH).override_failure_message(
				"%s, %s: %d stands %s, not %s\n%s" % [why, table, id, is_at[0], right[id][0], _log()]).is_equal_approx(0.0, 0.02)
			assert_float(angle_difference(is_at[1], right[id][1])).override_failure_message(
				"%s, %s: %d faces %.3f, not %.3f\n%s" % [why, table, id, is_at[1], right[id][1], _log()]).is_equal_approx(0.0, 0.002)


## The host is away while a guest's step is open, one drag made. Its table stands still: the card is gone, a key does nothing, and neither does an
## answer that was pressed just before. The step is not lost: with the host's table it can be made again, and the card asks for it.
func test_a_table_that_stands_still_takes_no_answer(how: String, test_parameters := [["Enter"], ["Esc"], ["Confirm place"], ["Stay"]]) -> void:
	await _step_open("gf")
	var began := _places()
	await _drag(1.0)
	var stands := _places()
	_t.net.wire.clear()
	if how in ["Confirm place", "Stay"]:
		assert_bool(_t.press_button(how)).is_true()
	_t.main.internet_lobby.host_paused.emit()
	assert_str(_t.main.only_to_look_at()).override_failure_message("fixture: the table may be changed").is_not_empty()
	await _t.runner.simulate_frames(3)
	if how in ["Enter", "Esc"]:
		_t.runner.simulate_key_pressed(KEY_ENTER if how == "Enter" else KEY_ESCAPE)
	await _t.runner.simulate_frames(10)
	assert_bool(_t.press_button("Stay") or _t.press_button("Confirm place")).override_failure_message("the card still stands").is_false()
	assert_bool(CoreActivation.place_is_asked()).override_failure_message("a key still answers").is_false()
	assert_array(_places()).override_failure_message(_log()).is_equal(stands)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_false()
	assert_array([_sent("sync_unit_activation"), _sent("sync_move_trails_undo"), _said("steps up to"), _said("takes back its move")]) \
		.override_failure_message("the answer was taken:\n" + _log()).is_equal([0, 0, 0, 0])
	await _rejoin()
	assert_array(_places()).override_failure_message("the cut step goes back:\n" + _log()).is_equal(began)
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(_log()).is_true()
	await _t.end(_unit("Mine"))
	assert_bool(_t.press_button("Stay")).override_failure_message("the card has not come back:\n" + _log()).is_true()
	await _t.runner.simulate_frames(10)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()


## The dice window's Quick Roll, pressed here or by the other player.
func _quick_roll(here: bool) -> void:
	var dice: DiceTray = _t.main.dice_roller_control
	var done := [0]
	var count := func(_total: int) -> void: done[0] += 1
	dice.roll_finnished.connect(count)
	if here:
		_t.main.quick_roll_button.pressed.emit()
	else:
		_t.real_net().remote_dice_rolled.emit(1, [3, 4], {}, [])
	await _t.runner.simulate_frames(3)
	dice.roll_finnished.disconnect(count)
	assert_int(done[0]).override_failure_message("fixture: no dice fell").is_equal(1)


## Somebody rolls dice beside the open step. Its drags stay its own: Ctrl+Z takes the last one back, and to stay takes all of them, at both tables, also
## when the End is refused. With the End they are over: the next activation starts with nothing to take back.
func test_a_roll_beside_the_step_leaves_its_drags(sys: String, here: bool, answer: String, turn: String, test_parameters := [["gf", true, "Stay", ""],
		["gf", false, "Stay", "made"], ["aofr", true, "Stay", ""], ["aofr", false, "Stay", ""], ["gf", false, "Confirm place", "made"],
		["gf", true, "Confirm place", "taken back"]]) -> void:
	await _step_open(sys)
	var undo: UndoManager = _t.main.undo_manager
	assert_array(undo._undo_stack).override_failure_message("the move before the shot can be taken back").is_empty()
	var way := -0.8 if sys == "aofr" else 0.8
	var began := _places()
	var marks := _marks()
	var before := _figures()
	_t.net.wire.clear()
	await _drag(way)
	var once := _places()
	await _drag(way)
	await _quick_roll(here)
	_t.runner.simulate_key_pressed(KEY_Z, false, true)
	await _t.runner.simulate_frames(5)
	assert_array(_places()).override_failure_message("Ctrl+Z after the roll:\n" + _log()).is_equal(once)
	await _drag(way)
	await _quick_roll(here)
	var radial: Node = _t.main.radial_menu_controller
	var finished: Callable = radial.match_finished
	radial.match_finished = func() -> bool: return true
	assert_bool(_t.press_button("Stay")).override_failure_message("no card").is_true()
	await _t.runner.simulate_frames(10)
	assert_array(_places()).override_failure_message("after a refused End:\n" + _log()).is_equal(began)
	assert_array(_marks()).override_failure_message("after a refused End:\n" + _log()).is_equal(marks)
	if sys == "gf":
		_both_have(before, before, "after a refused End")
	radial.match_finished = finished
	await _drag(way)
	var figure: Node3D = _unit("Mine").models[0].node
	var faced := figure.rotation.y
	if turn != "":
		_turn(figure, 0.5)   # one figure alone, a step of its own in the history
		assert_float(angle_difference(faced, figure.rotation.y)).override_failure_message("fixture: not turned").is_equal_approx(0.5, 0.01)
	await _quick_roll(here)
	if turn == "taken back":
		_t.runner.simulate_key_pressed(KEY_Z, false, true)
		await _t.runner.simulate_frames(5)
		assert_float(angle_difference(faced, figure.rotation.y)).override_failure_message("fixture: Ctrl+Z has not turned it back").is_equal_approx(0.0, 0.001)
	assert_bool(_t.press_button(answer)).override_failure_message("a refused End takes the card away").is_true()
	await _t.runner.simulate_frames(10)
	var stays := answer == "Stay"
	assert_array(_places()).override_failure_message(_log()).is_equal(began if stays else once)
	assert_int(_said("steps up to")).override_failure_message(_log()).is_equal(int(not stays))
	if stays and sys == "gf":
		_both_have(before, before, "after the End")
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()
	assert_array(undo._undo_stack + undo._redo_stack).override_failure_message("left for the next activation").is_empty()
	var ended := _figures()
	_t.net.wire.clear()
	for key: Key in [KEY_Z, KEY_Y]:
		_t.runner.simulate_key_pressed(key, false, true)
		await _t.runner.simulate_frames(5)
		_both_have(ended, ended, "after the End and %s" % OS.get_keycode_string(key))


## R is still held when the player stays, nothing has been dragged. The other table has seen the figure turn: it faces as before there too, also
## when the End is refused, and the key that comes up later turns nothing.
func test_to_stay_ends_a_held_turn_at_both_tables(refused: bool, test_parameters := [[false], [true]]) -> void:
	await _step_open("gf")
	var om: Node3D = _t.main.object_manager
	om._network_manager = _t.net   # the turn's own messages
	var before := _figures()
	_t.net.wire.clear()
	var radial: Node = _t.main.radial_menu_controller
	var finished: Callable = radial.match_finished
	if refused:
		radial.match_finished = func() -> bool: return true
	om._deselect_all()
	om._add_to_selection(_unit("Mine").models[0].node)
	_t.runner.simulate_key_press(KEY_R)
	await _t.runner.simulate_frames(3)
	Boot.motion_canvas(_t.main.get_viewport(), Vector2(900, 300))
	await get_tree().create_timer(0.4).timeout
	var id := int(_unit("Mine").models[0].node.get_meta("network_id"))
	assert_float(absf(angle_difference(_peer(before)[id][1], before[id][1]))).override_failure_message("fixture: the other table saw no turn").is_greater(0.05)
	_t.runner.simulate_key_pressed(KEY_ESCAPE)
	await _t.runner.simulate_frames(10)
	_both_have(before, before, "after Esc")
	_t.runner.simulate_key_release(KEY_R)
	await _t.runner.simulate_frames(5)
	_both_have(before, before, "after the key came up")
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(not refused)
	radial.match_finished = finished
	if refused:
		assert_bool(_t.press_button("Stay")).override_failure_message("a refused End takes the card away").is_true()
		await _t.runner.simulate_frames(10)
		_both_have(before, before, "after the second answer")
		assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()


## Turns `node` alone, as the key R does.
func _turn(node: Node3D, by: float) -> void:
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	om._add_to_selection(node)
	om.begin_rotation_capture()
	node.rotation.y += by
	om.commit_rotation_capture()


## One figure is taken off by hand while the step is open, after a drag, a turn or neither. The player stays: it lies as it was put, dead, at both
## tables, and the others stand where the step began.
func test_to_stay_leaves_a_removed_figure_where_it_lies(first: String, test_parameters := [["dragged"], ["turned"], ["neither"]]) -> void:
	await _step_open("gf")
	var right := _figures()
	var gone: ModelInstance = _unit("Mine").models[0]
	if first == "dragged":
		await _drag(1.0)
	elif first == "turned":
		_turn(gone.node, 0.5)
	HandWoundsFacade.remove(_t.main, gone)
	await _t.runner.simulate_frames(5)
	var id := int(gone.node.get_meta("network_id"))
	assert_float(gone.node.global_position.distance_to(right[id][0]) / INCH).override_failure_message("fixture: it was not put aside").is_greater(3.0)
	var seen := _figures()   # the other table puts it on the same place of its own
	if first == "turned":
		assert_float(absf(angle_difference(seen[id][1], right[id][1]))).override_failure_message("fixture: it lies as it stood").is_greater(0.4)
	right[id] = seen[id]
	_t.net.wire.clear()
	assert_bool(_t.press_button("Stay")).is_true()
	await _t.runner.simulate_frames(10)
	_both_have(right, seen, "a removed figure, %s first" % first)
	assert_bool(gone.is_alive).is_false()
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()


## The card goes with its last move, and nothing waits for Enter any more: an End that still rolls for the ground is not pressed twice, the last
## figure is removed by hand, or the table is replaced. The other player's step is not asked here: this table only knows where it began.
func test_the_card_goes_with_its_last_move(how: String, test_parameters := [["twice"], ["removed"], ["deleted"], ["replaced"],
		["the other player's"]]) -> void:
	await _step_open("gf")
	var mine := _unit("Mine")
	assert_bool(CoreActivation.place_is_asked()).override_failure_message("fixture: no card").is_true()
	match how:
		"twice":
			_mines()
			await _drag(1.0)
			var dice: DiceTray = _t.main.dice_roller_control
			dice.set_physics_process(false)   # they do not come to rest
			SoloHarness.instant(_t.main, false)
			assert_bool(_t.press_button("Confirm place")).is_true()
			assert_bool(_t.press_button("Confirm place")).is_true()
			await _t.runner.simulate_frames(5)
			assert_bool(dice._rolling).override_failure_message("fixture: no dice are out\n" + _log()).is_true()
			assert_bool(_t.press_button("Confirm place")).override_failure_message("the card stands while the dice roll").is_false()
			_t.runner.simulate_key_pressed(KEY_ENTER)
			_t.main.radial_menu_controller.card_end_activation(mine)   # the End button of the unit card
			await _t.runner.simulate_frames(5)
			assert_bool(mine.is_activated).override_failure_message("ended before its dice lie:\n" + _log()).is_false()
			dice.set_physics_process(true)
			RollLog.lay(_t.main, range(dice.dice_count).map(func(_i: int) -> int: return 6))   # no wound, no morale test
			SoloHarness.instant(_t.main)
		"removed":
			for model: ModelInstance in mine.models:
				HandWoundsFacade.remove(_t.main, model)
		"deleted":
			_t.main.object_manager._deselect_all()
			for model: ModelInstance in mine.models:
				_t.main.object_manager._add_to_selection(model.node)
			_t.runner.simulate_key_pressed(KEY_DELETE)
			await _t.runner.simulate_frames(3)
			assert_int(mine.get_alive_count()).override_failure_message("fixture: not deleted").is_equal(0)
		"replaced":
			ReplacedTable.replace_table(_t.main)
		_:
			_forgotten(_told())
	var until := Time.get_ticks_msec() + 20000
	while CoreActivation.session_open(mine.unit_id) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _t.runner.simulate_frames(5)
	assert_bool(CoreActivation.place_is_asked()).override_failure_message("a place is still asked:\n" + _log()).is_false()
	assert_bool(_t.press_button("Confirm place")).override_failure_message("the card still stands:\n" + _log()).is_false()
	if how in ["twice", "removed", "deleted"]:
		assert_bool(mine.is_activated).override_failure_message("the activation is still open:\n" + _log()).is_true()
		assert_int(_sent("sync_unit_activation")).override_failure_message("Ends told:\n" + _log()).is_equal(1)
	if how == "twice":
		assert_int(_said("takes one Dangerous terrain test")).override_failure_message(_log()).is_equal(1)


## The last figure of a unit that has not started is taken off by hand while the step of another is open: nothing ends, here or at the other table.
func test_a_removed_unit_that_has_not_started_ends_nothing() -> void:
	await _step_open("gf")
	var beside := _t.unit("gf", 1, "Beside", 1, 1, 10.0, -6.0)
	await _drag(1.0)
	var stands := _places()
	_t.net.wire.clear()
	HandWoundsFacade.remove(_t.main, beside.models[0])
	await _t.runner.simulate_frames(20)
	assert_int(beside.get_alive_count()).override_failure_message("fixture: not removed").is_equal(0)
	assert_array([beside.is_activated, _unit("Mine").is_activated, _sent("sync_unit_activation")]).override_failure_message(_log()).is_equal([false, false, 0])
	assert_array(_places()).override_failure_message(_log()).is_equal(stands)
	assert_bool(_t.press_button("Confirm place")).override_failure_message("the card of the open step is gone:\n" + _log()).is_true()
	await _t.runner.simulate_frames(10)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_true()


## The ground under the cut inch is tested for the step that ends, once, and never for the one that was cut.
func test_the_ground_is_tested_once(away: bool, test_parameters := [[false], [true]]) -> void:
	await _step_open("gf")
	_mines()
	await _drag(1.0)
	assert_int(_dangerous()).override_failure_message("fixture: tested before End\n" + _log()).is_equal(0)
	var rolls := _said("P1 (One): ")
	if away:
		await _host_ends_it()
		assert_int(_dangerous()).override_failure_message(_log()).is_equal(0)
		return
	await _rejoin()
	assert_int(_dangerous()).override_failure_message(_log()).is_equal(0)
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	await _t.end(_unit("Mine"))
	_mines()
	await _drag(1.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [0, 0, 0, 0, 0])).is_true()   # no 1: three wounds would owe a morale test, one roll more
	await _t.end(_unit("Mine"))
	assert_array([_said("takes one Dangerous terrain test"), _said("P1 (One): ") - rolls]).override_failure_message("one test, one roll for the step that ended:\n" + _log()).is_equal([1, 1])


## The step has ended and the dice for the ground under it are still out: it is booked, a lost link leaves it. The guest comes back, comes back
## with the game started anew (then the host's word counts), or stays away.
func test_a_step_whose_ground_is_tested_stays(how: String, test_parameters := [["back"], ["anew"], ["away"]]) -> void:
	await _step_open("gf")
	_mines()
	await _drag(1.0)
	var stood := _places()
	var dice: DiceTray = _t.main.dice_roller_control
	dice.set_physics_process(false)   # they do not come to rest
	SoloHarness.instant(_t.main, false)
	var ended: Array = []
	(func() -> void:
		await _t.end(_unit("Mine"))
		ended.append(true)).call()
	await _t.runner.simulate_frames(5)
	assert_int(_said("steps up to 1")).override_failure_message("fixture: the step is not booked\n" + _log()).is_equal(1)
	assert_bool(dice._rolling and ended.is_empty()).override_failure_message("fixture: no dice are out\n" + _log()).is_true()
	var marks := _marks()
	if how == "away":
		await _host_ends_it()
	else:
		if how == "anew":
			_forgotten(_told())
			_t.net.peer_to_slot = {2: 1}   # whose start the state to peer 2 carries
		await _rejoin()
	assert_array(_places()).override_failure_message(_log()).is_equal(stood)
	assert_array(_marks()).override_failure_message(_log()).is_equal(marks)
	assert_int(_said(BACK)).override_failure_message(_log()).is_equal(0)
	dice.set_physics_process(true)
	RollLog.lay(_t.main, range(dice.dice_count).map(func(_i: int) -> int: return 6))
	await _t.runner.simulate_frames(30)


## The host knows where the step began before anything of it can reach it: a figure the guest holds shows there without a drop, and the use of a
## first drop goes out ahead of the word that follows it.
func test_the_host_knows_the_step_from_its_opening(held: bool, test_parameters := [[true], [false]]) -> void:
	await _step_open("gf")
	var began := _places()
	var marks := _marks()
	var told := _told()
	if held:
		for m: ModelInstance in _unit("Mine").get_alive_models():
			m.node.global_position.z += INCH   # as the host shows it
	else:
		await _drag(1.0)
	await _host_ends_it(told)
	assert_array(_places()).override_failure_message("not where the step began:\n" + _log()).is_equal(began)
	assert_array(_marks()).override_failure_message(_log()).is_equal(marks)
	assert_int(_said(BACK)).override_failure_message(_log()).is_equal(1)


## Only the Captain stepped. He fell afterwards, or he walked back to where he stood: his drops and the marks go, as if he had not.
func test_the_captains_own_step_is_taken_back(fell: bool, test_parameters := [[true], [false]]) -> void:
	await _step_open("gf", true, ["Hit & Run"], true)
	var captain := _unit("Captain")
	var began := _places()
	var marks := _marks()
	var stood: Transform3D = captain.models[0].node.global_transform
	await _drag(1.0, "Captain")
	assert_array(_marks()).override_failure_message("fixture: he has not stepped\n" + _log()).is_not_equal(marks)
	if fell:
		var m: ModelInstance = captain.models[0]
		m.is_alive = false
		m.wounds_current = 0
		_t.main.opr_army_manager.set_loose_model_dead(m.node, 1, true, captain.unit_id)
		began.pop_back()
	else:
		await _t.walk(_unit("Mine"), 0.0, -1.0, CoreActivation.CAP_ADVANCE, captain.get_alive_models())   # he alone
		assert_array(_t.main.move_trails.ledger.entries_for_unit(_unit("Mine").unit_id)).override_failure_message("fixture: the squad walked").is_empty()
		captain.models[0].node.global_transform = stood   # the very same pose: only his drops tell that he walked
	await _host_ends_it()
	assert_array(_places()).override_failure_message(_log()).is_equal(began)
	assert_array(_marks()).override_failure_message("a mark stays:\n" + _log()).is_equal(marks)
	assert_array(_t.main.move_trails.ledger.entries_for_unit(captain.unit_id)).override_failure_message("a trail stays").is_empty()
	assert_int(_said(BACK)).override_failure_message(_log()).is_equal(1)


## The host goes on to the next round while the player is away: the step is settled first.
func test_the_round_goes_on_without_the_player() -> void:
	await _step_open("gf")
	var began := _places()
	await _drag(1.0)
	_forgotten(_told())
	_t.net.peer_to_slot = {2: 2}
	_t.main.solo_ai_slots = {3: true}   # a room with the computer, which has nothing to do
	assert_bool(await _t.confirm_next_round()).override_failure_message("fixture: no Next Round").is_true()
	await _t.runner.simulate_frames(10)
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message(_log()).is_equal(2)
	assert_array(_places()).override_failure_message("half a step stays:\n" + _log()).is_equal(began)
	assert_int(_said(BACK)).override_failure_message(_log()).is_equal(1)


## The table is replaced while Next Round still settles the old one: that press does not end the round of the new one.
func test_the_press_ends_no_round_of_a_replaced_table() -> void:
	await _step_open("gf")
	_forgotten(_told())
	_t.net.peer_to_slot = {2: 2}
	_t.main.solo_ai_slots = {3: true}
	_t.main._is_reconnecting = true   # what the settling has to say waits for the host's link
	assert_bool(await _t.confirm_next_round()).override_failure_message("fixture: no Next Round").is_true()
	assert_bool(CoreActivation.settling.has(1)).override_failure_message("fixture: nothing waits\n" + _log()).is_true()
	assert_int(_t.main.opr_army_manager.current_round).is_equal(1)
	ReplacedTable.replace_table(_t.main)
	_t.main._is_reconnecting = false
	await get_tree().create_timer(0.6).timeout
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("the new table's round has ended:\n" + _log()).is_equal(1)


## Nobody has moved for the step yet: there is nothing to take back and nothing to say.
func test_a_step_nobody_took_says_nothing(away: bool, test_parameters := [[false], [true]]) -> void:
	await _step_open("gf")
	var began := _places()
	var marks := _marks()
	if away:
		await _host_ends_it()
	else:
		await _rejoin()
	assert_array(_places()).is_equal(began)
	assert_array(_marks()).is_equal(marks)
	assert_int(_said(BACK)).override_failure_message(_log()).is_equal(0)


## The host gives figures back that had fallen when their player's table took the step back: nobody was left there ("all"), or the
## others were ("one"), or it happens only while the host still waits ("late"). They take the step back too, the End is their player's.
func test_a_figure_given_back_takes_the_step_back_too(who: String, test_parameters := [["all"], ["one"], ["late"], ["nobody"]]) -> void:
	await _step_open("gf")
	var began := _places()
	await _drag(1.0)
	assert_array(_places()).override_failure_message("fixture: nobody stepped\n" + _log()).is_not_equal(began)
	var told := _told()
	var fell: Array = [1] if who == "one" or who == "nobody" else range(5)
	for i: int in fell:
		(_unit("Mine").models[i] as ModelInstance).apply_damage(1)
	await _rejoin()
	_forgotten(told)
	var said := _said(BACK)
	assert_int(said).override_failure_message("fixture: at the player's table\n" + _log()).is_equal(1 if fell.size() == 1 else 0)
	var card: WoundsDialog = _t.main.radial_menu_controller.wounds_dialog
	card.open(_unit("Mine").models[fell[0]])
	if who != "late" and who != "nobody":
		card.plus_button.pressed.emit()
	if who != "late":
		card.close()
	var over: Array = []
	(func() -> void:
		await CoreActivation.settle_cut(_t.main, 1, false)
		over.append(true)).call()
	if who == "late":
		await get_tree().create_timer(0.4).timeout
		assert_array(over).override_failure_message("decided under the open card").is_empty()
		card.plus_button.pressed.emit()
		card.close()
	await _t.runner.simulate_frames(30)
	assert_array(over).override_failure_message("it still waits\n" + _log()).is_equal([true])
	var stand: Array = range(5).filter(func(i: int) -> bool: return (_unit("Mine").models[i] as ModelInstance).is_alive)
	assert_array(stand).is_equal({"all": [0], "one": [0, 1, 2, 3, 4], "late": [0], "nobody": [0, 2, 3, 4]}[who])
	assert_array(_places()).override_failure_message(_log()).is_equal(stand.map(func(i: int) -> Vector2: return began[i]))
	assert_int(_said(BACK) - said).override_failure_message(_log()).is_equal(0 if who == "nobody" else 1)
	assert_bool(_unit("Mine").is_activated).is_false()
	assert_dict(CoreActivation.told_start(1)).override_failure_message("the End is its player's").is_not_empty()


## The step has ended and a Dash follows: the step is booked, a lost link leaves it.
func test_a_step_that_has_ended_stays(away: bool, test_parameters := [[false], [true]]) -> void:
	await _step_open("gf", false, ["Hit & Run", "Dash"])
	await _drag(1.0)
	var stood := _places()
	await _t.end(_unit("Mine"))
	assert_int(_said("Dash: Mine rolled")).override_failure_message("fixture: no Dash\n" + _log()).is_equal(1)
	var marks := _marks()
	assert_int(marks[0][2]).override_failure_message("fixture: the step is not booked").is_equal(1)
	if away:
		await _host_ends_it()
	else:
		await _rejoin()
	assert_array(_places()).override_failure_message(_log()).is_equal(stood)
	assert_array(_marks()).override_failure_message(_log()).is_equal(marks)
	assert_int(_said(BACK)).override_failure_message(_log()).is_equal(0)


## The host has put the step (or the walk) back itself, before the guest's table stands: its table takes longer than the host waits, or the guest
## comes back `late`. It hears so and does not do it again. `anew`: its game was opened again, and it knows of the step what the host told it.
func test_a_step_the_host_has_settled_goes_back_once(walk: bool, anew: bool, late: bool, test_parameters := [
		[false, false, false], [false, true, false], [true, false, false], [true, true, false], [true, false, true]]) -> void:
	await _step_open("gf", false, ["Hit & Run"], false, walk)
	var began := _from if walk else _places()
	if not walk:
		await _drag(1.0)
	var mine := CoreActivation._sessions.duplicate()
	_forgotten(_told())
	_t.net.wire.clear()
	_t.net.peer_to_slot = {2: 2} if late else {1: 1, 2: 2}
	if late:
		await CoreActivation.settle_cut(_t.main, 1, true)
		_t.net.wire.clear()
		_t.net.peer_to_slot = {1: 1, 2: 2}
	var state := _state_for_the_guest()
	if not late:
		await ArmyImportFlow.time_passes(get_tree(), 65.0)   # nobody reports
	assert_array(_places()).override_failure_message("fixture: the host did not put it back\n" + _log()).is_equal(began)
	var sent := _t.net.wire.duplicate(true)
	_t.net.wire.clear()
	_t.lines.clear()
	_t.net.is_host = false
	_t.net.army_manager = _t.main.opr_army_manager
	_t.net.table_rebuilding = _t.real_net().table_rebuilding
	CoreActivation.reset_all(_t.main)
	CoreActivation._sessions = {} if anew else mine
	var stands: Array = []
	(func() -> void:
		await ArmyImportFlow.join(_t.main, state)
		stands.append(true)).call()
	for f: Dictionary in sent:   # what the host has said meanwhile
		if int(f["to"]) in [0, 1]:
			_t.net._on_raw_command(1, MPCommand.encode(f["t"], 1, f["p"], f["n"]))
	while stands.is_empty():
		await get_tree().process_frame
	_t.net.hand_out_held()
	await _t.runner.simulate_frames(10)
	assert_array(_places()).override_failure_message(_log()).is_equal(began)
	assert_bool(_unit("Mine").is_activated).override_failure_message(_log()).is_equal(not walk)
	var again: Array = _t.net.wire.filter(func(f: Dictionary) -> bool:   # cursor, camera and the like name no table
		return str(f["t"]) == "rpc" and not _t.net.WITHOUT_A_TABLE.has(f["p"]["m"])).map(func(f: Dictionary) -> Array: return [f["p"]["m"], f["p"]["a"]])
	assert_array(again).override_failure_message("told the others again: %s\n%s" % [again, _log()]).is_empty()
	assert_int(_said(AGAIN if walk else BACK)).override_failure_message(_log()).is_equal(0)   # the host's own line comes over the wire


## The guest's game was opened again and has no record of its drops: the host names them, so their trail goes at every table. The trail of the
## walk before the shot stays.
func test_a_game_opened_again_takes_the_trail_back(walk: bool, test_parameters := [[false], [true]]) -> void:
	await _step_open("gf", true, ["Hit & Run"], false, walk)
	var ledger: MoveLedger = _t.main.move_trails.ledger
	var drops := func() -> Array:
		var out := {}
		for u: GameUnit in [_unit("Mine"), _unit("Captain")]:
			for e: Dictionary in ledger.entries_for_unit(u.unit_id):
				out[[u.unit_id, int(e["drop_id"])]] = true
		return out.keys()
	var older: Array = [] if walk else drops.call()
	if not walk:
		await _drag(-1.0)   # the Captain too
	var own: Array = drops.call().filter(func(d: Array) -> bool: return not d in older)
	assert_int(own.size()).override_failure_message("fixture: %s\n%s" % [own, _log()]).is_equal(2)
	_forgotten(_told())
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.wire.clear()
	var state := _state_for_the_guest()
	_t.net.is_host = false
	CoreActivation.reset_all(_t.main)
	ledger.entries.clear()
	await ArmyImportFlow.join(_t.main, state)
	await _t.runner.simulate_frames(10)
	var gone: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "rpc" and f["p"]["m"] == "sync_move_trails_undo").map(
		func(f: Dictionary) -> Array: return [str(f["p"]["a"][1]), int(f["p"]["a"][2])])
	assert_array(gone).override_failure_message("%s, not %s\n%s" % [gone, own, _log()]).contains_exactly_in_any_order(own)
	assert_int(_said(AGAIN if walk else BACK)).override_failure_message(_log()).is_equal(1)


## The second rank of the block falls while its step (or its walk) is open, taken off by hand: the front edge goes back to where it was, and
## who is left stays in the rank laid out for them.
func test_a_block_that_lost_a_rank_goes_back_to_its_front(walk: bool, away: bool, test_parameters := [[false, false], [false, true], [true, false]]) -> void:
	await _step_open("aofr", false, ["Hit & Run"], false, walk, 10)
	var front := _front if walk else _front_edge()
	if not walk:
		await _drag(-1.0)
	assert_float(_front_edge().distance_to(front)).override_failure_message("fixture: nobody moved\n" + _log()).is_greater(0.5 * INCH)
	var stands := _front_edge()
	for i in 5:
		_t.main.opr_army_manager.regiment_take_casualty(_tray.node)
	assert_int(_unit("Mine").get_alive_count()).override_failure_message("fixture").is_equal(5)
	assert_float(_front_edge().distance_to(stands)).override_failure_message("fixture: the front edge moved with the loss").is_less(0.001)
	var ranks: Array = (_tray.node as RegimentTray).member_offsets()
	if away:
		await _host_ends_it()
	else:
		await _rejoin()
	assert_float(_front_edge().distance_to(front)).override_failure_message("the front edge is %.2f inches from where it was\n%s" % [
		_front_edge().distance_to(front) / INCH, _log()]).is_less(0.001)
	var now: Array = (_tray.node as RegimentTray).member_offsets()
	assert_array(now.map(func(v: float) -> float: return snappedf(v, 0.0001))).override_failure_message("the rank is broken up").is_equal(
		ranks.map(func(v: float) -> float: return snappedf(v, 0.0001)))
	assert_int(_said(AGAIN if walk else BACK)).override_failure_message(_log()).is_equal(1)


## The host's word that it has settled a walk comes too late: the guest's game, opened again, has put the unit back itself. The next walk of the
## same unit is again the first of that game. It is cut too and goes back once. `building`: an army is being built there as the word comes.
func test_a_late_word_of_the_host_holds_back_no_later_walk(building: bool, test_parameters := [[false], [true]]) -> void:
	await _step_open("gf", false, ["Hit & Run"], false, true)
	var began := _from
	_forgotten(_told())
	var first := CoreActivation.told_start(1).duplicate(true)
	_t.net.peer_to_slot = {1: 1, 2: 2}
	_t.net.wire.clear()
	await _opens_again(_state_for_the_guest())
	assert_int(_said(AGAIN)).override_failure_message("fixture: the first walk did not go back\n" + _log()).is_equal(1)
	if building:
		await _t.main.save_manager.begin_restore(_t.main.save_manager.Restore.IMPORT)
	var heard: Array = []
	_t.net.command_received.connect(func(type: String, what: Variant, _from_peer: int) -> void: heard.append([type, what]))
	var word := {"settled": first["unit"], "nr": first["nr"], "table": first["table"]}
	_t.net._on_raw_command(1, MPCommand.encode("activation_start", 1, word, _t.net.table_number.wire()))
	assert_array(heard).override_failure_message("fixture: the word does not arrive").contains([["activation_start", word]])
	if building:
		_t.main.save_manager.end_restore()
	CoreActivation._begun = int(first["nr"]) - 1   # that game counts from the beginning
	_t.net.wire.clear()
	assert_bool(await _t.start(_unit("Mine"))).override_failure_message(_log()).is_true()
	await _drag(-2.0)
	assert_array(_places()).override_failure_message("fixture: nobody walked\n" + _log()).is_not_equal(began)
	assert_int(int(_told()[-1]["p"]["nr"])).override_failure_message("fixture: another number").is_equal(int(first["nr"]))
	_t.lines.clear()
	_forgotten(_told())
	_t.net.wire.clear()
	await _opens_again(_state_for_the_guest())
	assert_array(_places()).override_failure_message("the second walk stays:\n" + _log()).is_equal(began)
	assert_int(_said(AGAIN)).override_failure_message(_log()).is_equal(1)
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "rpc" and f["p"]["m"] == "sync_move_trails_undo")
		).override_failure_message("its trail stays at the others").is_not_empty()
