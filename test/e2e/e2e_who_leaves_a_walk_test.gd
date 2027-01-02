extends GdUnitTestSuite
## A unit's move is made and sent first, then the table shows its walk from the start. A figure is on one walk at a time, the newest. One that
## falls, boards, is taken in hand or is placed by another table leaves it: nothing pulls it back, it is written down where it stands, and the
## others walk on. Real: main.tscn with both army trays, NetworkManager with its transport swapped for WireNet, the glide itself.

const ShotFacade := preload("res://test/support/shot_facade.gd")
const INCH := 0.0254
const GUEST := 2
const LAST := 4   # the figure that walks last: it stands at its start while the others go

var _t: SkirmishTable
var _limit: bool = GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _limit
	if _t != null:
		_t.teardown()
	_t = null


func _row(called: String, size: int, rules := [], gun := 0) -> Dictionary:
	return {"id": called, "selectionId": called + "s", "name": called, "size": size, "cost": 100, "quality": 2, "defense": 5, "rules": rules,
		"items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": called + "b",
		"name": "Rifle" if gun > 0 else "Blade", "range": gun, "attacks": 1, "count": size, "specialRules": []}]}


func _unit(called: String) -> GameUnit:
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u.get_name() == called:
			return u
	return null


func _figures(called: String) -> Array:
	return _unit(called).models.map(func(m: ModelInstance) -> Node3D: return m.node)


func _put(called: String, x_in: float, z_in: float) -> void:
	var figures := _figures(called)
	for i in figures.size():
		figures[i].global_position = Vector3((x_in + i * 1.5 - 3.0) * INCH, figures[i].global_position.y, z_in * INCH)


## Mine and Truck are this player's, Foe is the other player's. This table is the host's, in round 2.
func _table(gun := 0, rules := []) -> void:
	_t = await SkirmishTable.boot(self, "O")
	GraphicsSettings.enforce_movement_limit = false
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": "gf", "specialRules": [], "units": [_row("Mine", 5, rules, gun),
		_row("Truck", 1, [{"name": "Transport", "rating": 11, "label": "Transport(11)"}])]}, 1)
	await _t.import_data({"id": "l2", "name": "Two", "gameSystem": "gf", "specialRules": [], "units": [_row("Foe", 5)]}, 2)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_t.main.opr_army_manager.current_round = 2
	_t.seat_guest(20.0)
	_put("Mine", 0.0, 8.0)
	_put("Foe", 0.0, -8.0)
	_put("Truck", 9.0, 11.0)
	await _t.runner.simulate_frames(3)


func _places(nodes: Array) -> Array:
	return nodes.map(func(n: Node3D) -> Vector3: return n.global_position)


func _assert_places(now: Array, at: Array, what: String) -> void:
	for i in at.size():
		assert_float(Vector2(now[i].x - at[i].x, now[i].z - at[i].z).length() / INCH).override_failure_message(
			"%s: figure %d of %d is at %s, not at %s" % [what, i, at.size(), now[i] / INCH, at[i] / INCH]).is_less(0.01)


## Where whoever writes the table down finds the figures.
func _written(figures: Array) -> Array:
	return _t.main.save_manager.with_standing_block(func() -> Array: return _places(figures))


## The move of `called` by `inches` away from the other side, and its walk. Returns [the legs, where they end, "over" once it is].
func _walk(called: String, inches: float) -> Array:
	var sc: SoloController = _t.main.solo_controller
	sc._move_away(_unit(called), Vector3(0.0, 0.0, signf(_figures(called)[0].global_position.z) * -30.0 * INCH), inches)
	var walk := [sc.last_move_paths, _places(_figures(called))]
	(func() -> void:
		await SoloHarness.glide(_t.main, walk[0])
		walk.append("over")).call()
	return walk


func _until(what: String, over: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not over.call() and Time.get_ticks_msec() - t0 < 30000:
		await get_tree().process_frame
	assert_bool(over.call()).override_failure_message("%s: %s" % [what, _t.lines]).is_true()


## RED: the walk went on to move the figure and to answer for it. A fallen one came back from its tray, a passenger out of the transport.
func test_a_figure_that_leaves_the_walk_stays_where_it_is(how: String, on_its_way: bool, test_parameters := [["falls", false], ["falls", true],
		["boards", false], ["boards", true], ["is dragged", false], ["is dragged", true], ["is turned", false], ["is turned", true], ["is placed by the other table", false],
		["is placed by the other table", true]]) -> void:
	await _table()
	var figures := _figures("Mine")
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var walk := _walk("Mine", 4.0)
	var who := LAST
	if on_its_way:   # one that is between its start and its end
		await _until("nobody walks", func() -> bool: return figures.any(_walks_now.bind(figures, walk)))
		who = range(figures.size()).filter(func(i: int) -> bool: return _walks_now(figures[i], figures, walk))[0]
	else:
		await _t.runner.simulate_frames(5)
	var end: Vector3 = walk[1][who]
	var node: Node3D = figures[who]
	assert_float(node.global_position.distance_to(end) / INCH).override_failure_message("fixture: it is there already").is_greater(0.2)
	var om: Node3D = _t.main.object_manager
	var model: ModelInstance = _unit("Mine").models[who]
	match how:
		"falls":
			model.is_alive = false
			_t.main.opr_army_manager.set_loose_model_dead(node, 1, true, _unit("Mine").unit_id)
			_assert_places([node.get_meta("revive_transform").origin], [end], "it comes back")
		"boards":
			assert_bool(_t.main.opr_army_manager.set_unit_embarked(_unit("Mine"), _unit("Truck"), true)).override_failure_message("fixture: it may not board").is_true()
			_assert_places(_unit("Mine").unit_properties["embark_return_spots"].map(func(s: Array) -> Vector3: return Vector3(s[0], s[1], s[2])), walk[1], "they come back")
		"is dragged":
			await _t.walk(_unit("Mine"), 0.0, 1.5, CoreActivation.CAP_RUSH, [model])
			_assert_places([node.global_position], [end + Vector3(0.0, 0.0, 1.5 * INCH)], "dragged from elsewhere than its end")
		"is turned":
			om.select_objects([node])
			om.begin_rotation_capture()
			await _t.runner.simulate_frames(3)   # the hand rests before it turns
			node.rotation.y += 1.0
			om.commit_rotation_capture()
			_assert_places([node.global_position], [end], "turned elsewhere than at its end")
		_:
			var at := end + Vector3(0.0, 0.0, 3.0 * INCH)
			_t.net._on_raw_command(GUEST, MPCommand.encode("rpc", 1, {"m": "move_objects_batch_networked",
				"a": [[int(node.get_meta("network_id")), at.x, at.y, at.z], false]}, _t.net.table_number.wire()))
			_assert_places([node.global_position], [at], "fixture: not placed")
	var facing := node.rotation.y
	var rest: Array = _places(figures) if how == "boards" else walk[1].duplicate()
	rest[who] = node.global_position
	_assert_places(_written(figures), rest, "written")
	await _until("the walk ends", func() -> bool: return walk.size() == 3)
	_assert_places(_places(figures), rest, "after the walk")
	_assert_places(_written(figures), rest, "written after the walk")
	assert_float(node.rotation.y).override_failure_message("something turned it").is_equal_approx(facing, 0.001)


func _walks_now(node: Node3D, figures: Array, walk: Array) -> bool:
	var i := figures.find(node)
	var from: Vector3 = walk[0].filter(func(leg: Dictionary) -> bool: return leg["model"].node == node)[0]["path"][0]
	return Vector2(node.global_position.x - from.x, node.global_position.z - from.z).length() > 0.5 * INCH and node.global_position.distance_to(walk[1][i]) > 0.5 * INCH


## A figure that has arrived is turned by hand while the others still walk. RED: at the end of the walk it turned back.
func test_a_figure_turned_after_its_own_way_keeps_its_facing() -> void:
	await _table()
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var walk := _walk("Mine", 4.0)
	var node: Node3D = walk[0][0]["model"].node
	var end: Vector3 = walk[1][_figures("Mine").find(node)]
	await _until("nobody arrives", func() -> bool: return node.global_position.distance_to(end) < 0.01 * INCH)
	_t.main.object_manager.select_objects([node])
	_t.main.object_manager.begin_rotation_capture()
	node.rotation.y += 1.0
	_t.main.object_manager.commit_rotation_capture()
	var facing := node.rotation.y
	assert_int(walk.size()).override_failure_message("fixture: the walk is over").is_equal(2)
	await _until("the walk ends", func() -> bool: return walk.size() == 3)
	assert_float(node.rotation.y).is_equal_approx(facing, 0.001)


## A walk leaves the height to whoever seats the figure, and a new height does not end it.
func test_a_walk_leaves_the_height_alone() -> void:
	await _table()
	var walk := _walk("Foe", 4.0)
	await _t.runner.simulate_frames(5)
	var figures := _figures("Foe")
	for node: Node3D in figures:
		node.global_position.y += 0.05
	var heights: Array = figures.map(func(n: Node3D) -> float: return n.global_position.y)
	await _until("the walk ends", func() -> bool: return walk.size() == 3)
	_assert_places(_places(figures), walk[1], "after the walk")
	assert_array(figures.map(func(n: Node3D) -> float: return n.global_position.y)).override_failure_message("another height than %s" % [heights]).is_equal(heights)


## A click on a walking figure looks at it and does not hurry it.
func test_a_click_on_a_walking_figure_lets_it_walk() -> void:
	await _table()
	var walk := _walk("Foe", 4.0)
	await _t.runner.simulate_frames(5)
	var node: Node3D = _figures("Foe")[LAST]
	var shown := node.global_position
	_t.main.object_manager.select_objects([node])
	_assert_places([node.global_position], [shown], "the click moved it")
	await _until("the walk ends", func() -> bool: return walk.size() == 3)
	_assert_places(_places(_figures("Foe")), walk[1], "after the walk")


## An Auto order of Mine, as far as the beat before its walk: the move is made, and the figures are shown where they started. A table in a test
## has no beat, so it gets this one. `over` is filled once the order is done. Returns where the figures end.
func _order_in_its_beat(over: Array) -> Array:
	var mine := _unit("Mine")
	assert_bool(await _t.start(mine)).is_true()
	var figures := _figures("Mine")
	var from := _places(figures)
	SoloHarness.instant(_t.main, false)
	(func() -> void:
		await ShotFacade.auto_point(_t.main, mine, AiDecision.Action.ADVANCE, Vector3(0.0, 0.0, 14.0 * INCH))
		over.append(true)).call()
	await _until("no order", func() -> bool: return not _t.main.solo_controller.last_move_paths.is_empty())
	SoloHarness.instant(_t.main)
	_assert_places(_places(figures), from, "fixture: the beat is over")
	var ends := {}
	for leg: Dictionary in _t.main.solo_controller.last_move_paths:
		ends[leg["model"].node] = leg["end"]
	assert_float(ends[figures[0]].distance_to(from[0]) / INCH).override_failure_message("fixture: no move").is_greater(2.0)
	return figures.map(func(n: Node3D) -> Vector3: return ends[n])


## A figure falls in the beat between an Auto order and the walk. RED: it went along all the same.
func test_a_figure_that_falls_before_the_walk_does_not_walk() -> void:
	await _table()
	var mine := _unit("Mine")
	var node: Node3D = mine.models[LAST].node
	var over: Array = []
	await _order_in_its_beat(over)
	mine.models[LAST].is_alive = false
	_t.main.opr_army_manager.set_loose_model_dead(node, 1, true, mine.unit_id)
	var tray := node.global_position
	var furthest := [0.0]
	await _until("the order hangs", func() -> bool:
		furthest[0] = maxf(furthest[0], node.global_position.distance_to(tray))
		return not over.is_empty())
	assert_float(furthest[0] / INCH).override_failure_message("it left its tray").is_less(0.01)


## A Cancel or a reset takes the move back in the beat before its walk or in the walk. RED: the walk went on and its trail was booked, so the
## unit had moved.
func test_a_move_taken_back_in_its_walk_stays_taken_back(cancel: bool, on_its_way: bool, test_parameters := [[true, false], [true, true],
		[false, false], [false, true]]) -> void:
	await _table()
	var mine := _unit("Mine")
	var figures := _figures("Mine")
	var from := _places(figures)
	var over: Array = []
	await _order_in_its_beat(over)
	if on_its_way:
		await _until("nobody walks", func() -> bool: return figures.any(func(n: Node3D) -> bool:
			return n.global_position.distance_to(from[figures.find(n)]) > 1.0 * INCH))
	assert_array(over).override_failure_message("fixture: the order is done").is_empty()
	if cancel:
		_t.main.core_activation_cancel(mine)
		assert_bool(CoreActivation.session_open(mine.unit_id)).override_failure_message("fixture: not cancelled").is_false()
	else:
		CoreActivation.reset_to_start(_t.main, mine, "")
	_assert_places(_places(figures), from, "taken back")
	await _until("the order hangs", func() -> bool: return not over.is_empty())
	_assert_places(_places(figures), from, "after the order")
	_assert_places(_written(figures), from, "written")
	assert_array(_t.main.move_trails.ledger.entries_for_unit(mine.unit_id)).override_failure_message("its way is booked").is_empty()
	assert_int(int(mine.unit_properties.get("moved_round", -1))).override_failure_message("it has moved this round").is_not_equal(2)
	assert_bool(mine.is_activated or ShotFacade.picking(_t.main)).override_failure_message("the order went on and spent the activation").is_false()
	assert_array(_t.main.object_manager.walks._legs).override_failure_message("its walk is never over").is_empty()


## The keys 1 to 9 and Shift+A form a unit up around its centre. RED: that was the centre of what was shown, so the unit stood short of its end.
func test_a_unit_formed_up_in_its_walk_stands_at_its_end(how: String, on_its_way: bool, test_parameters := [["rows", false], ["rows", true],
		["arrow", false], ["arrow", true]]) -> void:
	await _table()
	var figures := _figures("Mine")
	assert_bool(await _t.start(_unit("Mine"))).is_true()
	var walk := _walk("Mine", 4.0)
	if on_its_way:
		await _until("nobody walks", func() -> bool: return figures.any(_walks_now.bind(figures, walk)))
	else:
		await _t.runner.simulate_frames(5)
	assert_float(absf(_middle(_places(figures)).z - _middle(walk[1]).z)).override_failure_message("fixture: it is there already").is_greater(2.0)
	var om: Node3D = _t.main.object_manager
	om.select_objects(figures)
	if how == "rows":
		om.arrange_selected_in_rows(2)
	else:
		om.arrange_selected_arrow()
	var formed := _places(figures)
	assert_float(formed[0].distance_to(formed[LAST]) / INCH).override_failure_message("fixture: the key did nothing").is_less(5.0)
	# No figure may come nearer to the enemy by it, so the centre may go further away from them, never back.
	assert_float(_middle(formed).z).override_failure_message("formed up around %s, short of %s" % [_middle(formed), _middle(walk[1])]).is_greater(
		_middle(walk[1]).z - 0.5)
	await _until("the walk ends", func() -> bool: return walk.size() == 3)
	_assert_places(_places(figures), formed, "after the walk")
	_assert_places(_written(figures), formed, "written")


## The centre of these places, in inches.
func _middle(at: Array) -> Vector3:
	return at.reduce(func(a: Vector3, b: Vector3) -> Vector3: return a + b, Vector3.ZERO) / at.size() / INCH


## The move is shown a second time (a Surprise Attack counts from its start). A figure that somebody has placed since then is not part of it.
func test_a_figure_placed_since_the_walk_is_not_shown_at_its_start(how: String, test_parameters := [["falls in the walk"], ["falls after it"],
		["is moved after it"]]) -> void:
	await _table()
	var walk := _walk("Foe", 4.0)
	var figures := _figures("Foe")
	if how == "falls in the walk":
		await _t.runner.simulate_frames(5)
	else:
		await _until("the walk ends", func() -> bool: return walk.size() == 3)
	if how == "is moved after it":
		figures[LAST].global_position.x += 3.0 * INCH
	else:
		_unit("Foe").models[LAST].is_alive = false
		_t.main.opr_army_manager.set_loose_model_dead(figures[LAST], 2, true, _unit("Foe").unit_id)
	await _until("the walk ends", func() -> bool: return walk.size() == 3)
	var rest := _places(figures)
	ShotFacade.show_start(_t.main, walk[0])
	var shown := rest.duplicate()
	for leg: Dictionary in walk[0]:
		if leg["model"].node != figures[LAST]:
			shown[figures.find(leg["model"].node)] = leg["path"][0]
	_assert_places(_places(figures), shown, "shown")
	_assert_places(_written(figures), rest, "written")


## Figures are deleted while their unit walks: the others go on, and the next one who writes the table down finds no freed figure.
func test_a_figure_deleted_in_its_walk_leaves_nothing_behind(all: bool, batch: bool, test_parameters := [[false, true], [true, true],
		[false, false]]) -> void:
	await _table()
	SoloHarness.instant(_t.main, batch)   # a table in a test turns its figures back at once, a real one takes its time for it
	var walk := _walk("Foe", 4.0)
	var figures := _figures("Foe")
	await _until("nobody walks", func() -> bool: return figures.any(_walks_now.bind(figures, walk)))
	var gone: Array = range(figures.size()).filter(func(i: int) -> bool: return all or _walks_now(figures[i], figures, walk))
	var stay: Array = range(figures.size()).filter(func(i: int) -> bool: return not gone.has(i))
	for i: int in gone:
		_t.main.object_manager.deselect_object(figures[i])
		figures[i].queue_free()
	await _t.runner.simulate_frames(2)
	_t.main.object_manager.end_glide(_figures("Mine")[0])   # somebody takes another one in hand meanwhile
	await _until("the walk ends", func() -> bool: return walk.size() == 3)
	var others: Array = stay.map(func(i: int) -> Node3D: return figures[i])
	var ends: Array = stay.map(func(i: int) -> Vector3: return walk[1][i])
	_assert_places(_places(others), ends, "the others")
	_assert_places(_written(others), ends, "written")


## The lines of Mine's Auto orders that say `what`.
func _orders(what: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.begins_with("Auto: Mine") and l.contains(what)).size()


## Every question of the table from now on, answered with `yes`.
func _questions(yes: bool) -> Array:
	var asked: Array = []
	_t.main.child_entered_tree.connect(func(n: Node) -> void:
		if n is PromptCard:
			asked.append(n.title)
			n.resolve(yes))
	return asked


## A second order in the beat before the walk. RED: the unit still stood at its start, so it was taken for one that has not moved and got both.
func test_a_second_order_in_the_beat_is_refused() -> void:
	await _table()
	var mine := _unit("Mine")
	var figures := _figures("Mine")
	var over: Array = []
	var ends: Array = await _order_in_its_beat(over)
	assert_bool(SoloController.auto_move_spent(_t.main, mine)).override_failure_message("the wheel offers it a second move").is_true()
	(func() -> void:
		await ShotFacade.auto_point(_t.main, mine, AiDecision.Action.ADVANCE, Vector3(0.0, 0.0, 2.0 * INCH))
		over.append(true)).call()
	await _until("the orders hang", func() -> bool: return over.size() == 2)
	_assert_places(_places(figures), ends, "not where the first order put it")
	assert_int(_orders("advances")).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(_orders("already moved this activation")).override_failure_message("%s" % [_t.lines]).is_equal(1)


## A reset in the beat after the walk, before the shot. With `again` the player gives the next order at once, while the first still hangs in its
## beat. RED: the first order went on to its shot from the start.
func test_a_reset_after_the_walk_ends_the_order(again: bool, test_parameters := [[false], [true]]) -> void:
	await _table(24)
	var mine := _unit("Mine")
	var figures := _figures("Mine")
	var from := _places(figures)
	var over: Array = []
	var ends: Array = await _order_in_its_beat(over)
	SoloHarness.instant(_t.main, false)
	await _until("no walk", func() -> bool: return _t.main.move_trails.ledger.entries_for_unit(mine.unit_id).size() > 0)
	_assert_places(_places(figures), ends, "fixture: it has not arrived")
	assert_array(over).override_failure_message("fixture: the order is done").is_empty()
	CoreActivation.reset_to_start(_t.main, mine, "")
	_assert_places(_places(figures), from, "taken back")
	if not again:
		await _until("the order hangs", func() -> bool: return not over.is_empty())
		_assert_places(_places(figures), from, "after the order")
		_assert_free("after the order")
	(func() -> void:
		await ShotFacade.auto_point(_t.main, mine, AiDecision.Action.ADVANCE, Vector3(0.0, 0.0, 14.0 * INCH))
		over.append(true)).call()
	await _until("the first order hangs", func() -> bool: return not over.is_empty())
	assert_bool(again and ShotFacade.picking(_t.main)).override_failure_message("the first order picks the shot of the second").is_false()
	await _until("the next order hangs", func() -> bool: return over.size() == 2)
	_assert_places(_places(figures), ends, "the next order")
	assert_int(_orders("advances")).override_failure_message("%s" % [_t.lines]).is_equal(2)
	assert_bool(ShotFacade.picking(_t.main)).override_failure_message("the next order has no shot").is_true()


## Its move is taken back and its activation is still its own: no pick is open, nothing is spent.
func _assert_free(what: String) -> void:
	var mine := _unit("Mine")
	assert_bool(ShotFacade.picking(_t.main)).override_failure_message("%s: the order goes on to its shot" % what).is_false()
	assert_bool(mine.is_activated).override_failure_message("%s: its activation is spent" % what).is_false()
	assert_bool(CoreActivation.session_open(mine.unit_id)).override_failure_message("%s: its activation is closed" % what).is_true()


## Another movement mode in the beat before the walk, when the unit has its order and still stands at its start. RED: taken without a question, so
## the order was an Advance and the mode a Rush.
func test_another_mode_in_the_beat_asks_first(yes: bool, test_parameters := [[true], [false]]) -> void:
	await _table(24)
	var figures := _figures("Mine")
	var from := _places(figures)
	var over: Array = []
	var ends: Array = await _order_in_its_beat(over)
	_t.main.object_manager.select_objects([figures[0]])
	var asked := _questions(yes)
	await SoloHarness.movement_cap(_t.main, ObjectManager.MovementCap.RUSH)
	assert_array(asked).is_equal(["Change movement mode?"])
	assert_int(_t.main.object_manager._movement_cap).is_equal(ObjectManager.MovementCap.RUSH if yes else ObjectManager.MovementCap.ADVANCE)
	await _until("the order hangs", func() -> bool: return not over.is_empty())
	_assert_places(_places(figures), from if yes else ends, "after the order")
	if yes:
		_assert_free("after the order")
	else:
		assert_bool(ShotFacade.picking(_t.main)).override_failure_message("the order has lost its shot").is_true()


## Another mode while the order's shot is picked. RED: the unit went back and the pick stayed, and the Esc that closed it ended the activation.
func test_another_mode_closes_the_pick_of_the_order() -> void:
	await _table(24)
	var figures := _figures("Mine")
	var from := _places(figures)
	var over: Array = []
	await _order_in_its_beat(over)
	await _until("the order hangs", func() -> bool: return not over.is_empty())
	assert_bool(ShotFacade.picking(_t.main)).override_failure_message("fixture: nothing to pick: %s" % [_t.lines]).is_true()
	_t.main.object_manager.select_objects([figures[0]])
	assert_array(_questions(true)).is_empty()
	await SoloHarness.movement_cap(_t.main, ObjectManager.MovementCap.RUSH)
	_assert_places(_places(figures), from, "taken back")
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	await SoloHarness.targeting_input(_t.main, esc)
	await _t.runner.simulate_frames(3)
	_assert_free("after Esc")


## Another mode is asked for in the beat, and the order goes on under the question. RED: a yes that came late took the move back in the middle of
## the shot, in the Dangerous test of the End or under the Dash, and after the End it still changed the mode. Unanswered the card stood on.
func test_a_late_answer_changes_nothing(late: String, test_parameters := [["in its shot"], ["in its test"], ["in its Dash"], ["when it is over"],
		["never"], ["after another answer"], ["with another unit in hand"], ["while a cut attack is settled"]]) -> void:
	await _table(24 if late == "in its shot" else 0, [{"name": "Dash", "label": "Dash"}] if late == "in its Dash" else [])
	var mine := _unit("Mine")
	mine.unit_properties["faction_folder"] = "custodian_brothers"   # the book of the Dash
	var figures := _figures("Mine")
	var ground: Node3D = _t.main.terrain_overlay
	for cell in 64 if late == "in its test" else 0:
		ground.grid_cells[ground.world_to_cell(Vector3((cell % 8 * 3.0 - 10.5) * INCH, 0.0, (cell / 8 * 1.5 + 11.0) * INCH))] = TerrainRules.TerrainType.DANGEROUS
	var selector: Node = _t.main.object_manager
	assert_bool(await _t.start(mine)).is_true()
	selector.select_objects([figures[0]])
	var from := _places(figures)
	SoloHarness.instant(_t.main, false)
	if late == "in its shot":
		ShotFacade.auto_at(_t.main, mine, AiDecision.Action.ADVANCE, _unit("Foe"))
	else:
		ShotFacade.auto_point(_t.main, mine, AiDecision.Action.RUSH, Vector3(0.0, 0.0, 18.0 * INCH))
	await _until("no order", func() -> bool: return _orders("(→") == 1)
	_assert_places(_places(figures), from, "fixture: the beat is over")
	var cards: Array = []
	_t.main.child_entered_tree.connect(func(n: Node) -> void:
		if n is PromptCard and n.title == "Change movement mode?":
			cards.append(n))
	var over: Array = []
	for mode: int in [ObjectManager.MovementCap.CHARGE] + ([ObjectManager.MovementCap.ADVANCE] if late == "after another answer" else []):
		(func() -> void:
			await SoloHarness.movement_cap(_t.main, mode)
			over.append(mode)).call()
	assert_array(cards).has_size(2 if late == "after another answer" else 1)
	if late == "after another answer":
		cards[1].resolve(true)
		await _until("the second question stands on", func() -> bool: return over.has(ObjectManager.MovementCap.ADVANCE))
	elif late == "with another unit in hand":
		selector.select_objects([_figures("Truck")[0]])
		await _t.runner.simulate_frames(2)
	elif late == "while a cut attack is settled":   # the other player's: the button itself refuses then
		CoreActivation.settling[GUEST] = CoreActivation.THERE
		await _t.runner.simulate_frames(2)
	else:
		await _until("not the time to answer", func() -> bool:
			match late:
				"in its shot":
					return CoreActivation.attack_pending(_t.main)
				"in its test":
					return CoreActivation.session_of(mine).get("dice", false)
				"in its Dash":
					return CoreActivation.last_move_open(mine)
			return not CoreActivation.session_open(mine.unit_id))
	var then := _places(figures)
	var mode_then: int = selector._movement_cap
	if late != "never" and is_instance_valid(cards[0]):
		cards[0].resolve(true)
	await _until("the question stands on", func() -> bool: return over.has(ObjectManager.MovementCap.CHARGE))
	_assert_places(_places(figures), then, "after the answer")
	assert_int(selector._movement_cap).is_equal(mode_then).is_not_equal(ObjectManager.MovementCap.CHARGE)
	assert_bool(then[0].distance_to(from[0]) > 2.0 * INCH).override_failure_message("fixture: moved").is_equal(
		late not in ["after another answer", "with another unit in hand", "while a cut attack is settled"])
	assert_bool(CoreActivation.last_move_open(mine)).override_failure_message("the Dash").is_equal(late == "in its Dash")
	CoreActivation.settling.erase(GUEST)


## Two units walk at the same time, as when a player ends the activation during the walk and the next unit moves. RED: the end of one walk
## was the end of both for whoever wrote the table down.
func test_two_walks_end_each_for_itself(first: float, second: float, test_parameters := [[1.5, 5.0], [5.0, 1.5]]) -> void:
	await _table()
	var walks := [_walk("Mine", first), _walk("Foe", second)]
	var names := ["Mine", "Foe"]
	await _until("no walk ends", func() -> bool: return walks.any(func(w: Array) -> bool: return w.size() == 3))
	var on := 1 if walks[0].size() == 3 else 0
	assert_int(walks[on].size()).override_failure_message("fixture: both are over").is_equal(2)
	assert_float(_places(_figures(names[on])).back().distance_to(walks[on][1].back()) / INCH).override_failure_message("fixture: they stand at their ends").is_greater(0.2)
	for i in 2:
		_assert_places(_written(_figures(names[i])), walks[i][1], "%s written" % names[i])
	await _until("the other walk ends", func() -> bool: return walks.all(func(w: Array) -> bool: return w.size() == 3))
	for i in 2:
		_assert_places(_places(_figures(names[i])), walks[i][1], names[i])


## The player ends the activation in the beat between an Auto order and its walk, and the next unit moves. RED: the order read the way of that
## unit after the beat, and its own figures stood at their start for good.
func test_an_order_walks_its_own_way_when_another_unit_moves_in_the_beat() -> void:
	await _table()
	var over: Array = []
	var ends: Array = await _order_in_its_beat(over)
	assert_array(over).override_failure_message("fixture: the order is done").is_empty()
	var other := _walk("Foe", 3.0)
	await _until("a walk hangs", func() -> bool: return not over.is_empty() and other.size() == 3)
	_assert_places(_places(_figures("Mine")), ends, "Mine")
	_assert_places(_places(_figures("Foe")), other[1], "Foe")


## The same figures move again before their first walk is over: the newest walk has them, and they are shown on that one only.
func test_the_newest_walk_has_the_figures() -> void:
	await _table()
	var figures := _figures("Mine")
	var from := _places(figures)
	var first := _walk("Mine", 5.0)
	_assert_places(_places(figures), from, "fixture: the beat is over")
	var second := _walk("Mine", 2.0)
	assert_float(second[1][LAST].distance_to(from[LAST]) / INCH).override_failure_message("fixture: no second move").is_greater(1.0)
	_assert_places(_written(figures), second[1], "written")
	await _until("the first walk hangs", func() -> bool: return first.size() == 3)
	_assert_places(_written(figures), second[1], "written after the first walk")
	assert_int(second.size()).override_failure_message("fixture: both are over").is_equal(2)
	var furthest := [0.0]
	await _until("the second walk hangs", func() -> bool:
		furthest[0] = maxf(furthest[0], figures[0].global_position.z / INCH)
		return second.size() == 3)
	_assert_places(_places(figures), second[1], "after both")
	assert_float(furthest[0]).override_failure_message("it went the first way").is_less(second[1][0].z / INCH + 0.01)
