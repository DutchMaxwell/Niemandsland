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


func _row(called: String, size: int, rules := []) -> Dictionary:
	return {"id": called, "selectionId": called + "s", "name": called, "size": size, "cost": 100, "quality": 2, "defense": 5, "rules": rules,
		"items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": called + "b",
		"name": "Blade", "range": 0, "attacks": 1, "count": size, "specialRules": []}]}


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
func _table() -> void:
	_t = await SkirmishTable.boot(self, "O")
	GraphicsSettings.enforce_movement_limit = false
	await _t.import_data({"id": "l1", "name": "One", "gameSystem": "gf", "specialRules": [], "units": [_row("Mine", 5),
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
