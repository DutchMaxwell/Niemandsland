extends GdUnitTestSuite
## The other player holds a figure while this one presses Activate. The place the table shows of it then is a preview, no accepted
## move: the core's board has the figure where it rests, and off turn the release puts it back there. Real: main.tscn, NetworkManager
## with its transport swapped for WireNet, the frames of a held drag and of the release.

const INCH := 0.0254
const GUEST := 2
const RemotePreviewHold := preload("res://test/support/remote_preview_hold.gd")

var _t: SkirmishTable
var _mine: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main):
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


## This table is the host's, player 1, on turn. The guest's unit rests `rest` inches away: two figures, or a block of two abreast.
## `mine`: [faction, rule] of this player's unit, `gun` its weapon.
func _table(sys: String, rest: float, mine := ["battle_brothers", ""], gun := {}) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.seat_guest(20.0)
	SoloHarness.instant(_t.main)
	_t.main.opr_army_manager.current_round = 2
	_t.main.object_manager._network_manager = _t.net
	_mine = _t.unit(sys, 1, "Mine", 1, 3, 0.0, 0.0, gun, [mine[1]] if mine[1] != "" else [])
	_mine.unit_properties["faction_folder"] = mine[0]
	_foe = _t.unit(sys, 2, "Foe", 2, 3, rest, 0.0)
	for u: GameUnit in [_mine, _foe]:
		for m: ModelInstance in u.models:
			m.node.reparent(_t.main.object_manager)
	if sys == "aofr":
		_foe.unit_properties["regiment_mode"] = true
		_foe.unit_properties.merge({"base_width_mm": 25, "base_depth_mm": 25}, true)
		assert_object(_t.main.opr_army_manager.form_regiment(_foe)).is_not_null()
	await _t.runner.simulate_frames(3)


## What the guest's hand moves: the figures, or the block's tray.
func _pieces() -> Array:
	var tray: Array = RegimentTray.trays_of(_foe.get_alive_models())
	return tray if not tray.is_empty() else _foe.models.map(func(m: ModelInstance) -> Node3D: return m.node)


func _guest_sends(places: Array, preview: bool, pieces := _pieces()) -> void:
	var batch: Array = []
	for i in pieces.size():
		batch.append_array([int(pieces[i].get_meta("network_id")), places[i].x, places[i].y, places[i].z])
	var frame := MPCommand.encode("rpc", 1, {"m": "move_objects_batch_networked", "a": [batch, preview]}, _t.net.table_number.wire())
	_t.net._on_raw_command(GUEST, frame)


func _places(nodes: Array) -> Array:
	return nodes.map(func(n: Node3D) -> Vector3: return n.global_position)


## What the core's board `h` holds of the guest's unit.
func _on_board(h: int) -> Dictionary:
	var row: Dictionary = (_t.main.solo_controller as SoloController)._core_node_ready().plain_of(h)["units"][_foe.unit_id]
	var kept := {}
	for key: String in ["positions", "base_turns", "facing", "anchor"]:
		kept[key] = var_to_str(row.get(key))
	return kept


func _read_now() -> Dictionary:
	var sc: SoloController = _t.main.solo_controller
	var h := CoreActivation.capture_sc(sc)
	var row := _on_board(h)
	sc._core_node_ready().release(h)
	return row


## The guest lifts the unit, 10" on, this player presses Activate, the guest lets go: `order` says when. Off turn the release puts
## everything back.
func _start_while_held(order: String) -> void:
	var rest := _places(_pieces())
	var held: Array = rest.map(func(p: Vector3) -> Vector3: return p + Vector3(10.0 * INCH, 0.0, 0.0))
	var before := _read_now()
	_guest_sends(held, true)
	assert_float(_pieces()[0].global_position.distance_to(held[0])).override_failure_message("fixture: no preview").is_less(0.001)
	var hold := RemotePreviewHold.start(_t.main.object_manager, _pieces(), GUEST)
	var let_go := func() -> void:
		hold.stop()
		_guest_sends(rest, false)
	if order == "let go before":
		let_go.call()
	var tray: DiceTray = _t.main.dice_roller_control
	var throws := [0]
	tray.roll_started.connect(func() -> void: throws[0] += 1)
	if order == "let go while the Start runs":
		_mine.models[0].wounds_current = 1   # it rolls to have its wounds back
		SoloHarness.instant(_t.main, false)
	var opened: Array = []
	var press := func() -> void: opened.append(await _t.start(_mine))
	press.call()
	if order == "let go while the Start runs":
		await _until("fixture: the Start rolls nothing", func() -> bool: return throws[0] == 1)
		assert_array(opened).override_failure_message("fixture: the Start does not wait for its die").is_empty()
		let_go.call()
	await _until("fixture: the activation did not open", func() -> bool: return not opened.is_empty())
	SoloHarness.instant(_t.main)
	assert_array(opened).override_failure_message("fixture: the activation did not open: %s" % [_t.lines]).is_equal([true])
	if order == "let go after":
		assert_float(_pieces()[0].global_position.distance_to(held[0])) \
			.override_failure_message("reading the board moved the figure out of the hand").is_less(0.001)
		let_go.call()
	await _t.runner.simulate_frames(3)
	assert_dict(_on_board(int(CoreActivation._sessions[_mine.unit_id]["handle"]))).override_failure_message("%s: the board has the unit elsewhere" % order).is_equal(before)
	assert_dict(_read_now()).override_failure_message("the unit is not back").is_equal(before)
	for e: Dictionary in CoreActivation._sessions[_mine.unit_id]["start_models"].filter(func(e: Dictionary) -> bool: return e["model"].unit == _foe):
		assert_float(e["at"].distance_to(e["model"].node.global_position)).override_failure_message("noted elsewhere at the Start").is_less(0.001)


func _until(what: String, over: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not over.call() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	assert_bool(over.call()).override_failure_message("%s: %s" % [what, _t.lines]).is_true()


func test_the_board_has_the_unit_where_it_rests(sys: String, order: String, test_parameters := [
	["gf", "let go before"], ["gf", "let go while the Start runs"], ["gf", "let go after"],
	["aofr", "let go before"], ["aofr", "let go while the Start runs"], ["aofr", "let go after"]]) -> void:
	await _table(sys, 20.0, ["robot_legions" if sys == "gf" else "vampiric_undead", "Reanimation"])
	await _start_while_held(order)


## 20" away with a 24" rifle, held at 30" while the activation starts: the shot at the unit back in its place hits it.
func test_the_unit_that_was_held_can_be_shot(order: String, test_parameters := [["let go before"], ["let go after"]]) -> void:
	await _table("gf", 20.0)
	_foe.models[0].wounds_current = 2
	await _start_while_held(order)
	assert_bool(SkirmishTable.next_dice(_t.main, [6])).is_true()
	SoloHarness.fire(_t.main, _mine, _foe)
	var answered := {}
	await _until("the shot did not land", func() -> bool:
		for f: Dictionary in _t.net.wire.duplicate():   # the guest fails the save and gives the wound to the wounded figure
			if f.t != "request_roll" or answered.has(f.p.req):
				continue
			answered[f.p.req] = true
			var choice: Dictionary = f.p.get("ask", {}).get("choice", {})
			_t.answer_owner(int(f.p.req), [1] if choice.is_empty() else [choice.options[0]])
		return _mine.is_activated)
	assert_int(_foe.models[0].wounds_current).override_failure_message("%s" % [_t.lines]).is_equal(1)


## A block in the hand and one of its figures, picked up in either order: both are read where they rest and shown again as they were.
## Then the guest's connection goes, and every one of them is back in its place.
func test_a_block_and_a_figure_of_it(figure_first: bool, test_parameters := [[true], [false]]) -> void:
	await _table("aofr", 20.0)
	var before := _read_now()
	var figures: Array = _foe.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	var all: Array = figures.duplicate()
	all.append_array(_pieces())
	var rest := _places(all)
	var hands: Array = [[figures[1]], _pieces()]
	if not figure_first:
		hands.reverse()
	for pieces: Array in hands:
		_guest_sends(_places(pieces).map(func(p: Vector3) -> Vector3: return p + Vector3(4.0 * INCH, 0.0, 0.0)), true, pieces)
	var shown := _places(all)
	assert_float(shown[0].distance_to(rest[0])).override_failure_message("fixture: no preview").is_greater(0.1)
	assert_dict(_read_now()).is_equal(before)
	_assert_places(all, shown, "the hand lost a piece")
	_t.net._on_peer_disconnected(GUEST)
	_assert_places(all, rest, "not back in its place")


func _assert_places(pieces: Array, at: Array, what: String) -> void:
	var now := _places(pieces)
	for i in at.size():
		assert_float(now[i].distance_to(at[i])).override_failure_message("%s: %d of %d" % [what, i, at.size()]).is_less(0.0001)


## This player turns a group with Shift+R while the hand holds it: its places go out as a preview, also when the keys are let go, and
## count with the drop. RED: they went out as accepted, and the other table took the hand's place for the resting one.
func test_a_group_turned_in_the_hand_is_a_preview_until_the_drop() -> void:
	await _table("gf", 20.0)
	var pair := _t.unit("gf", 1, "Pair", 2, 3, -10.0, 0.0)
	var om: ObjectManager = _t.main.object_manager
	for m: ModelInstance in pair.models:
		m.node.reparent(om)
	assert_bool(await _t.start(pair)).override_failure_message("fixture: the activation did not open").is_true()
	var nodes: Array[Node3D] = [pair.models[0].node, pair.models[1].node]
	om.select_objects(nodes)
	var on_screen := func(at: Vector3) -> Vector2: return om.get_viewport().get_camera_3d().unproject_position(Vector3(at.x, 0.0, at.z))
	om._start_dragging(on_screen.call(nodes[0].global_position))
	om._update_drag(on_screen.call(nodes[0].global_position + Vector3(3.0 * INCH, 0.0, 0.0)))
	assert_bool(om._is_dragging).override_failure_message("fixture: nothing was lifted").is_true()
	_t.net.wire.clear()
	var key := InputEventKey.new()
	key.keycode = KEY_R
	key.shift_pressed = true
	for down: bool in [true, false]:
		key.pressed = down
		_t.main._unhandled_key_input(key)
		if down:
			var was := nodes[1].global_position
			_t.main._process(0.2)
			assert_float(nodes[1].global_position.distance_to(was)).override_failure_message("fixture: nothing was turned").is_greater(0.001)
	var sent := _moves_sent()
	assert_array(sent).override_failure_message("fixture: no place went out").is_not_empty()
	assert_array(sent.filter(func(a: Array) -> bool: return a.size() < 2 or a[1] != true)).override_failure_message("accepted out of the hand").is_empty()
	om._stop_dragging()
	var last: Array = _moves_sent()[-1]
	assert_bool(last.size() < 2 or last[1] != true).override_failure_message("the drop is no preview").is_true()
	assert_int(last[0].size()).override_failure_message("the drop names both").is_equal(8)


func _moves_sent() -> Array:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "move_objects_batch_networked") \
		.map(func(f: Dictionary) -> Array: return f.p.a)


## The core keeps one board for the questions how far a unit reaches. It is read while the unit is held 10" on; then the guest's drop is
## accepted at just that place, and the next question has to be asked of the new one. Versatile Reach: 17" and 2" more reach 18.7", not 28.7".
func test_a_reach_asked_after_the_drop_is_asked_of_the_new_place() -> void:
	await _table("gf", 20.0, ["battle_brothers", "Versatile Reach"], {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []})
	var sc: SoloController = _t.main.solo_controller
	var held: Array = _places(_pieces()).map(func(p: Vector3) -> Vector3: return p + Vector3(10.0 * INCH, 0.0, 0.0))
	_guest_sends(held, true)
	_read_now()
	var vs := CoreActivation.charge_band_vs(sc, _mine, _foe, 17.0)
	assert_float(float(vs["versatile_in"])).override_failure_message("held: %s" % vs).is_equal_approx(2.0, 0.01)
	assert_str(sc.charge_illegal_why(_mine, _foe, 19.0)).override_failure_message("held").is_empty()
	_guest_sends(held, false)
	vs = CoreActivation.charge_band_vs(sc, _mine, _foe, 17.0)
	assert_float(float(vs["versatile_in"])).override_failure_message("the kept board is the old one: %s" % vs).is_equal_approx(0.0, 0.01)
	assert_str(sc.charge_illegal_why(_mine, _foe, 19.0)).contains("out of charge band")


# --- Whoever keeps a place for later keeps the one where the figure rests ---------------------------------------------------------------

## The guest holds `pieces` 10" on and this table shows them there. Where they rest is the answer.
func _held(pieces: Array) -> Array:
	var rest := _places(pieces)
	_guest_sends(rest.map(func(p: Vector3) -> Vector3: return p + Vector3(10.0 * INCH, 0.0, 0.0)), true, pieces)
	assert_float(pieces[0].global_position.distance_to(rest[0])).override_failure_message("fixture: no preview").is_greater(0.2)
	return rest


func _of(units: Array, unit: GameUnit) -> Dictionary:
	return units.filter(func(u: Dictionary) -> bool: return str(u["unit_id"]) == unit.unit_id)[0]


func _assert_row(row: Dictionary, rest: Array, what: String) -> void:
	for i in rest.size():
		var at: Array = row["model_positions"][i]["position"]
		assert_float(Vector2(at[0], at[2]).distance_to(Vector2(rest[i].x, rest[i].z)) / INCH).override_failure_message("%s: figure %d" % [what, i]).is_less(0.05)


## The host activates while the guest holds the enemy 10" on, and saves before anything else. The game that is loaded has the enemy where
## it rests, let go or not.
func test_a_loaded_game_has_the_unit_where_it_rests(let_go: bool, test_parameters := [[true], [false]]) -> void:
	await _table("gf", 20.0)
	for node: Node3D in _pieces():   # only figures that stand as spawned ones are saved
		node.add_to_group("selectable")
		node.add_to_group("opr_unit")
	var rest := _held(_pieces())
	var hold := RemotePreviewHold.start(_t.main.object_manager, _pieces(), GUEST)
	assert_bool(await _t.start(_mine)).override_failure_message("fixture: the activation did not open: %s" % [_t.lines]).is_true()
	if let_go:
		hold.stop()
		_guest_sends(rest, false)
	var path := "user://e2e_resting_place.nml"
	assert_int(_t.main.save_manager.save_game(path)).is_equal(OK)
	hold.stop()
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	_assert_row(_of(saved["game_units"], _foe), rest, "saved")
	var id := _foe.unit_id
	assert_int(await _t.main.save_manager.load_game(path)).is_equal(OK)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var loaded: GameUnit = _t.main.opr_army_manager.get_game_unit_by_id(id)
	assert_object(loaded).override_failure_message("fixture: the enemy was not loaded").is_not_null()
	if loaded == null:
		return
	_assert_places(loaded.models.map(func(m: ModelInstance) -> Node3D: return m.node), rest, "loaded")


## A third table joins while the guest holds the unit, and then the guest's connection goes: the newcomer was given the same places that
## the host has afterwards. The host still shows the unit in the hand meanwhile.
func test_a_newcomer_gets_the_place_where_it_rests(sys: String, test_parameters := [["gf"], ["aofr"]]) -> void:
	await _table(sys, 20.0)
	var figures: Array = _foe.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	var rest := _places(figures)
	var pieces := _pieces()
	var block_rest := _held(pieces)
	var hold := RemotePreviewHold.start(_t.main.object_manager, pieces, GUEST)
	var shown := _places(figures)
	_t.net.wire.clear()
	await _t.main._sync_state_to_peer(3)
	var state: Dictionary = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state")[0]["p"]["state"]
	var row := _of(state["game_units"], _foe)
	_assert_row(row, rest, "sent")
	if sys == "aofr":
		var at: Array = row["regiment"]["tray_pos"]
		assert_float(Vector3(at[0], at[1], at[2]).distance_to(block_rest[0]) / INCH).override_failure_message("the tray").is_less(0.05)
	_assert_places(figures, shown, "the hand lost a figure")
	hold.stop()
	_t.net._on_peer_disconnected(GUEST)
	_assert_places(figures, rest, "not back in its place")


## A player joins, or comes back, while a unit's move is shown: they were not there for the move itself, so the table they are given has the
## unit where the move ends, and facing as it does there. Here it walks on. RED: it was sent as it stood on the screen in that moment.
func test_a_newcomer_gets_the_place_a_walking_unit_goes_to(sys: String, turns: bool, test_parameters := [["gf", false], ["aofr", false], ["aofr", true]]) -> void:
	await _table(sys, 20.0)
	var sc: SoloController = _t.main.solo_controller
	var figures: Array = _foe.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	var from := _places(figures)
	if turns:   # the block pivots on the spot: every base goes round its middle, here by a detour (a way under an inch is not walked, it jumps)
		var tray: RegimentTray = _pieces()[0]
		tray.rotation.y += PI / 2.0
		sc.last_move_paths = range(figures.size()).map(func(i: int) -> Dictionary: return {"model": _foe.models[i],
			"path": [from[i], from[i] + Vector3(0.0, 0.0, 2.0 * INCH), figures[i].global_position], "radius_m": 0.0125, "end": figures[i].global_position})
	else:
		sc._move_away(_foe, sc.unit_centre(_mine), 6.0)
	var ends := _places(figures)
	var facing: Array = figures.map(func(n: Node3D) -> float: return n.rotation.y)
	assert_float(from[0].distance_to(ends[0]) / INCH).override_failure_message("fixture: it did not move").is_greater(0.5)
	var over: Array = []
	(func() -> void:
		await SoloHarness.glide(_t.main, sc.last_move_paths)
		over.append(true)).call()
	await _t.runner.simulate_frames(5)
	var shown := _places(figures)
	assert_float(shown.back().distance_to(ends.back()) / INCH).override_failure_message("fixture: it stands at its end").is_greater(0.4)
	var row := await _sent_to_a_newcomer()
	_assert_places(figures, shown, "the walk jumped")
	_assert_row(row, ends, "sent")
	for i in figures.size():
		assert_float(absf(angle_difference(deg_to_rad(row["model_positions"][i]["rotation"][1]), facing[i]))).override_failure_message("sent turned: figure %d" % i).is_less(0.01)
	await _until("the walk ends", func() -> bool: return not over.is_empty())
	_assert_places(figures, ends, "the walk ended elsewhere")
	assert_array(_t.main.object_manager.walks.get("_legs")).override_failure_message("the walk is never over").is_empty()
	# The walk is over: whoever moves the unit by hand afterwards is not taken back to its end.
	for piece: Node3D in _pieces():
		piece.global_position.z += 5.0 * INCH
	_assert_row(await _sent_to_a_newcomer(), _places(figures), "sent after the walk")


func _sent_to_a_newcomer() -> Dictionary:
	_t.net.wire.clear()
	await _t.main._sync_state_to_peer(3)
	return _of(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "sync_game_state")[0]["p"]["state"]["game_units"], _foe)


## A block that is changed in the middle of its walk: it closes its ranks over a fallen figure, or the other table sets it down elsewhere. RED:
## its figures went on to where the old ranks would have ended.
func test_a_block_changed_in_its_walk_stays_as_it_is(how: String, test_parameters := [["a figure falls"], ["the other table places it"],
		["its width is changed"], ["the change is taken back"], ["the other table changes its width"]]) -> void:
	await _table("aofr", 20.0)
	var sc: SoloController = _t.main.solo_controller
	var regiment: Regiment = _t.main.opr_army_manager.regiments[_foe.unit_id]
	var width: int = regiment.tray.frontage
	if how == "the change is taken back":
		assert_int(_t.main.opr_army_manager.cycle_selected_regiment_frontage([regiment.tray])).is_equal(1)
	sc._move_away(_foe, sc.unit_centre(_mine), 6.0)
	var over: Array = []
	(func() -> void:
		await SoloHarness.glide(_t.main, sc.last_move_paths)
		over.append(true)).call()
	await _t.runner.simulate_frames(5)
	if how == "a figure falls":
		_t.main.opr_army_manager.apply_regiment_wounds(regiment, 3, null, false)
		assert_int(_foe.get_alive_count()).override_failure_message("fixture: nobody fell").is_equal(1)
	elif how == "its width is changed":
		assert_int(_t.main.opr_army_manager.cycle_selected_regiment_frontage([regiment.tray])).is_equal(1)
	elif how == "the change is taken back":
		_t.main.undo_manager.undo()
		assert_int(regiment.tray.frontage).override_failure_message("fixture: not taken back").is_equal(width)
	elif how == "the other table changes its width":
		_t.net._on_raw_command(GUEST, MPCommand.encode("rpc", 1, {"m": "sync_regiment_frontage", "a": [_foe.unit_id, 1]}, _t.net.table_number.wire()))
		assert_int(regiment.tray.frontage).override_failure_message("fixture: not changed").is_equal(1)
	else:
		var members: Array = []
		for m: ModelInstance in _foe.models:
			members.append_array([int(m.node.get_meta("network_id")), m.node.position.x, m.node.position.z + 4.0 * INCH])
		_t.net._on_raw_command(GUEST, MPCommand.encode("rpc", 1, {"m": "sync_regiment_pose", "a": [_foe.unit_id,
			regiment.tray.global_position + Vector3(0.0, 0.0, 5.0 * INCH), 0.5, members]}, _t.net.table_number.wire()))
		assert_float(regiment.tray.rotation.y).override_failure_message("fixture: not placed").is_equal_approx(0.5, 0.001)
		for i in _foe.models.size():
			var at: Vector3 = _foe.models[i].node.position
			assert_vector(Vector3(at.x, 0.0, at.z)).override_failure_message("figure %d is not where the message puts it" % i).is_equal_approx(
				Vector3(members[3 * i + 1], 0.0, members[3 * i + 2]), Vector3.ONE * 0.0005)
	var figures: Array = _foe.get_alive_models().map(func(m: ModelInstance) -> Node3D: return m.node)
	var stand := _places(figures)
	_assert_places(_t.main.save_manager.with_standing_block(func() -> Array: return figures.map(func(n: Node3D) -> Node3D:
		var copy: Node3D = auto_free(Node3D.new())
		add_child(copy)
		copy.global_position = n.global_position
		return copy)), stand, "written")
	await _until("the walk ends", func() -> bool: return not over.is_empty())
	_assert_places(figures, stand, "after the walk")
	if how != "the other table places it":
		regiment.tray.reform_from_unit(_foe)
		_assert_places(figures, stand, "the ranks of this width")


## A block is taken in hand in its walk, and the hand rests before it moves or turns. RED: its figures walked on under it, and the block was
## carried away with broken ranks.
func test_a_walking_block_taken_in_hand_has_its_ranks(turned: bool, test_parameters := [[false], [true]]) -> void:
	await _table("aofr", 20.0)
	var block := _t.unit("aofr", 1, "Block", 4, 1, 0.0, -12.0, {})
	block.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	var tray: RegimentTray = _t.main.opr_army_manager.form_regiment(block).tray
	await _t.runner.simulate_frames(3)
	assert_bool(await _t.start(block)).override_failure_message("fixture: the activation did not open").is_true()
	var sc: SoloController = _t.main.solo_controller
	sc._move_away(block, sc.unit_centre(_foe), 6.0)
	var figures: Array = block.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	var ranks: Array = figures.map(func(n: Node3D) -> Vector3: return n.position)
	var kept := func(when: String) -> void:
		for i in figures.size():
			assert_float(figures[i].position.distance_to(ranks[i])).override_failure_message("%s: figure %d has left its rank" % [when, i]).is_less(0.0005)
	var over: Array = []
	(func() -> void:
		await SoloHarness.glide(_t.main, sc.last_move_paths)
		over.append(true)).call()
	await _t.runner.simulate_frames(5)
	assert_float(figures.back().position.distance_to(ranks.back())).override_failure_message("fixture: it does not walk").is_greater(0.02)
	var om: Node3D = _t.main.object_manager
	om.select_objects([tray])
	if turned:
		om.begin_rotation_capture()
	else:
		om._start_dragging(_t.main.get_viewport().get_camera_3d().unproject_position(Vector3(tray.global_position.x, 0.0, tray.global_position.z)))
		assert_bool(om._is_dragging).override_failure_message("fixture: the block was not lifted").is_true()
	await _t.runner.simulate_frames(5)
	kept.call("the hand rests")
	if turned:
		tray.rotation.y += 0.5
	else:
		tray.global_position.x += 2.0 * INCH
	await _until("the walk ends", func() -> bool: return not over.is_empty())
	kept.call("after the walk")
	if turned:
		om.commit_rotation_capture()
	else:
		om._cancel_drag()


## A click on a walking block looks at it and does not hurry it.
func test_a_click_on_a_walking_block_lets_it_walk() -> void:
	await _table("aofr", 20.0)
	var sc: SoloController = _t.main.solo_controller
	sc._move_away(_foe, sc.unit_centre(_mine), 6.0)
	var figures: Array = _foe.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	var ends := _places(figures)
	var over: Array = []
	(func() -> void:
		await SoloHarness.glide(_t.main, sc.last_move_paths)
		over.append(true)).call()
	await _t.runner.simulate_frames(5)
	var shown := _places(figures)
	assert_float(shown[1].distance_to(ends[1])).override_failure_message("fixture: it does not walk").is_greater(0.02)
	_t.main.object_manager.select_objects([_t.main.opr_army_manager.regiments[_foe.unit_id].tray])
	_assert_places(figures, shown, "the click moved it")
	await _until("the walk ends", func() -> bool: return not over.is_empty())
	_assert_places(figures, ends, "after the walk")


## Sort Table in the middle of the walk ends it, and everybody glides home: that is what a newcomer gets then.
func test_a_sort_in_the_middle_of_a_walk_sends_the_unit_home() -> void:
	await _table("gf", 20.0)
	var sc: SoloController = _t.main.solo_controller
	for u: GameUnit in [_mine, _foe]:
		for m: ModelInstance in u.models:
			m.import_position = m.node.global_position
	var figures: Array = _foe.models.map(func(m: ModelInstance) -> Node3D: return m.node)
	var home := _places(figures)
	sc._move_away(_foe, sc.unit_centre(_mine), 6.0)
	SoloHarness.glide(_t.main, sc.last_move_paths)
	await _t.runner.simulate_frames(5)
	_t.main.object_manager.sort_table(false)
	_assert_row(await _sent_to_a_newcomer(), home, "sent")


## The guest holds the very unit that this player activates, lets go, and this player cancels before any die: it stands where it rested,
## here and at the other table.
func test_a_cancelled_start_leaves_the_unit_where_it_rested(sys: String, test_parameters := [["gf"], ["aofr"]]) -> void:
	await _table(sys, 20.0)
	var own: Array = [_mine.models[0].node]
	if sys == "aofr":
		_mine.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
		own = [_t.main.opr_army_manager.form_regiment(_mine).tray]
		await _t.runner.simulate_frames(3)
	var rest := _held(own)
	var hold := RemotePreviewHold.start(_t.main.object_manager, own, GUEST)
	assert_bool(await _t.start(_mine)).override_failure_message("fixture: the activation did not open: %s" % [_t.lines]).is_true()
	hold.stop()
	_guest_sends(rest, false, own)
	_assert_places(own, rest, "fixture: let go")
	_t.net.wire.clear()
	assert_bool(await _t.press(_mine, "Cancel")).override_failure_message("fixture: no Cancel").is_true()
	await _t.runner.simulate_frames(3)
	assert_bool(CoreActivation.session_open(_mine.unit_id)).override_failure_message("fixture: not cancelled").is_false()
	_assert_places(own, rest, "moved by the Cancel")
	for args: Array in _moves_sent():
		for i in range(0, args[0].size(), 4):
			if int(args[0][i]) == int(own[0].get_meta("network_id")):
				assert_float(Vector2(args[0][i + 1], args[0][i + 3]).distance_to(Vector2(rest[0].x, rest[0].z))).override_failure_message("sent elsewhere").is_less(0.001)


## Every other place that is kept: read while the guest holds this player's figure, by the door that keeps it.
func test_what_is_kept_for_later_is_the_resting_place(what: String, test_parameters := [["the check of an activation"], ["the end of the round"],
		["the spot of a revival"], ["a question answered by a drag"], ["the first ring of a question"], ["an own drag"], ["an own turn"],
		["the move after a shot"]]) -> void:
	await _table("gf", 20.0)
	var om: ObjectManager = _t.main.object_manager
	var node: Node3D = _mine.models[0].node
	if what in ["an own drag", "an own turn", "the move after a shot"]:
		assert_bool(await _t.start(_mine)).override_failure_message("fixture: the activation did not open").is_true()
	var rest: Vector3 = _held([node])[0]
	var one: Array[Node3D] = [node]
	var kept: Variant = null
	var of_row := func(rows: Array) -> Vector3: return Vector3(rows[0][3][0][3][0], 0.0, rows[0][3][0][3][1]) / 1000.0
	match what:
		"the check of an activation":
			_t.net.wire.clear()
			CoreActivation.announce(_t.main, _mine)
			var told: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "activation_check")
			assert_array(told).override_failure_message("fixture: no check went out").is_not_empty()
			kept = of_row.call(told[0].p.rows)
			assert_str(str(told[0].p.digest)).override_failure_message("the hash is of other rows").is_equal(JSON.stringify(told[0].p.rows).sha256_text())
		"the end of the round":
			CoreActivation.note_round_end(_t.main.opr_army_manager)
			kept = of_row.call([CoreActivation._ended_rows[_mine.unit_id]])
		"the spot of a revival":
			_t.main.opr_army_manager.set_loose_model_dead(node, 1, true, _mine.unit_id)
			kept = node.get_meta("revive_transform").origin
		"a question answered by a drag":
			kept = om.loose_places(_mine)[node][0]
		"the first ring of a question":
			CoreActivation.replace_pick = {"band": 6.0, "unit": _mine}
			kept = om.movement_origin(node)
			CoreActivation.replace_pick = {}
		"an own drag":
			om.select_objects(one)
			om._start_dragging(om.get_viewport().get_camera_3d().unproject_position(node.global_position))
			assert_bool(om._is_dragging).override_failure_message("fixture: nothing was lifted").is_true()
			om.put_down(true)
			kept = node.global_position
		"an own turn":
			om.select_objects(one)
			om.begin_rotation_capture()
			om.put_down(true)
			kept = node.global_position
		"the move after a shot":
			CoreActivation._begin_last_move(_t.main, _mine, 3.0, "Rule", "Mine may move", true)
			var last: Dictionary = CoreActivation._sessions[_mine.unit_id]["last_move"]
			var id := int(node.get_meta("network_id"))
			kept = Vector3(last["from"][id].x, 0.0, last["from"][id].y)
			assert_vector(last["back"]["rows"][id][0]).is_equal_approx(rest, Vector3.ONE * 0.001)
	assert_float(Vector2(kept.x, kept.z).distance_to(Vector2(rest.x, rest.z)) / INCH).override_failure_message("%s keeps %s, it rests at %s" % [what, kept, rest]).is_less(0.05)
