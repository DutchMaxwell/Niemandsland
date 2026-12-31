extends GdUnitTestSuite
## A player's drag past other units (PENDING_EPOCH_WAY_PAST_UNITS): the way the core gives the figure is the way the table books,
## pays, takes back and sends to the other table. Real scene, real drags; below 264 the same drag goes straight through.

const EPOCH := 264
const INCH := SkirmishTable.INCH

var _t: SkirmishTable
var _walker: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## One figure of player 1 at the middle, activated; an enemy unit of `foes` figures in a row 2.5" before it, the first one `from_in`
## inches to its side.
func _table(epoch: int, foes: int, from_in: float, seat := "H") -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(epoch)
	_walker = _t.unit("gf", 1, "Walker", 1, 3, 0.0, 0.0)
	_t.unit("gf", 2, "Rank", foes, 3, 2.5, from_in)
	assert_bool(await _t.start(_walker)).override_failure_message(_said()).is_true()


func _said() -> String:
	return "\n".join(_t.lines) + "\ntoast: " + _t.toast_text()


func _at() -> Vector2:
	var p := _walker.models[0].node.global_position as Vector3
	return Vector2(p.x, p.z) / INCH


## The ways the table has booked for the walker, one per drag.
func _booked() -> Array:
	return _t.main.move_trails.ledger.entries_for_unit(_walker.unit_id).map(func(e: Dictionary) -> PackedVector2Array: return e["points"])


func _inches(way: PackedVector2Array) -> float:
	return MoveLedger.length_inches(way)


func _lines(needle: String) -> Array:
	return _t.lines.filter(func(l: String) -> bool: return needle in l)


## 5" ahead, behind the end of an enemy rank: the figure stands there, the way round is booked and named with the book.
func test_the_way_round_a_rank_is_booked_and_named(epoch: int, round: bool, test_parameters := [[EPOCH, true], [EPOCH - 1, false]]) -> void:
	await _table(epoch, 3, 1.0)
	await _t.walk(_walker, 5.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_at().distance_to(Vector2(5.0, 0.0))).override_failure_message(_said()).is_less(0.05)
	assert_int(_booked().size()).is_equal(1)
	var way: PackedVector2Array = _booked()[0]
	assert_bool(way.size() > 2 and _inches(way) > 5.2).override_failure_message("%s %.2f" % [way, _inches(way)]).is_equal(round)
	assert_float(_inches(way)).is_less(6.02)
	assert_int(_lines("Walker goes round Rank: %.1f\" walked instead of " % _inches(way)).size()).override_failure_message(_said()).is_equal(1 if round else 0)
	assert_array(_lines("{cite}")).is_empty()


## The second drag starts where the first one ended: what the first one walked stays booked as it was, the activation
## holds both ways, and the End takes the move.
func test_a_second_drag_goes_round_from_where_it_starts() -> void:
	await _table(EPOCH, 1, 0.0)
	await _t.walk(_walker, 0.0, 3.0, CoreActivation.CAP_RUSH)
	await _t.walk(_walker, 5.0, -3.0, CoreActivation.CAP_RUSH)
	assert_int(_booked().size()).override_failure_message(_said()).is_equal(2)
	var second: PackedVector2Array = _booked()[1]
	assert_float(_inches(_booked()[0])).is_equal_approx(3.0, 0.05)
	assert_float((second[0] / INCH).distance_to(Vector2(0.0, 3.0))).is_less(0.05)
	assert_float(_inches(second)).is_greater(5.9)
	# The activation the core will resolve holds the same two ways, one behind the other.
	var held: Array = CoreActivation._sessions[_walker.unit_id]["transcript"].filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed")
	assert_float(_inches(held[0]["trails"][0])).is_equal_approx(_inches(_booked()[0]) + _inches(second), 0.02)
	# A third one with nobody in its way is its own again.
	await _t.walk(_walker, 1.0, 0.0, CoreActivation.CAP_RUSH)
	assert_int(_booked().size()).override_failure_message(_said()).is_equal(3)
	assert_float(_inches(_booked()[2])).is_equal_approx(1.0, 0.07)
	await _t.end(_walker)
	assert_bool(_walker.is_activated).override_failure_message(_said()).is_true()
	assert_float(_at().distance_to(Vector2(6.0, 0.0))).is_less(0.1)


## A closed rank: the figure goes back, the unit in the way is named, nothing is booked and all inches are there for another drag.
func test_no_way_round_puts_the_figure_back() -> void:
	await _table(EPOCH, 14, -8.0)
	await _t.walk(_walker, 5.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_at().length()).override_failure_message(_said()).is_less(0.05)
	assert_int(_lines("Walker: Rank is in the way.").size()).override_failure_message(_said()).is_equal(1)
	assert_array(_booked()).is_empty()
	await _t.walk(_walker, -5.9, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_at().distance_to(Vector2(-5.9, 0.0))).override_failure_message(_said()).is_less(0.05)


## Two figures, each with a base and the same wood before it: no way is found for the pair, the message says so and what to do. The same
## places are reached in three straight drags for each figure, and every one stands as it was drawn.
func test_a_way_that_is_not_found_is_drawn_by_hand() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var wood: Node = _t.main.terrain_overlay
	wood.grid_cells[wood.world_to_cell(Vector3(1.5, 0.0, -1.5) * INCH)] = wood.TerrainType.FOREST
	_walker = _t.unit("gf", 1, "Walker", 2, 3, 0.0, 0.0)
	var rank := _t.unit("gf", 2, "Rank", 2, 3, 2.5, 0.0)
	for i in 2:
		_walker.models[i].node.global_position = Vector3(-1.4, 0.0, 0.5 - 2.0 * i) * INCH
		rank.models[i].node.global_position = Vector3(1.5, 0.0, 0.5 - 2.0 * i) * INCH
	assert_bool(await _t.start(_walker)).override_failure_message(_said()).is_true()
	await _t.walk(_walker, 5.8, 0.0, CoreActivation.CAP_RUSH)
	assert_float(_at().distance_to(Vector2(-1.4, 0.5))).override_failure_message(_said()).is_less(0.05)
	assert_int(_lines("Walker: Rank is in the way. No way round was found - if you see one, draw it by hand.").size()
	).override_failure_message(_said()).is_equal(1)
	for i in 2:
		var side: float = [2.5, -2.5][i]
		for leg: Vector2 in [Vector2(0.0, side), Vector2(5.8, 0.0), Vector2(0.0, -side)]:
			await _t.walk(_walker, leg.x, leg.y, CoreActivation.CAP_RUSH, [_walker.models[i]])
	var ways := _booked()
	assert_array(ways.map(func(w: PackedVector2Array) -> int: return w.size())).override_failure_message(_said()).is_equal([2, 2, 2, 2, 2, 2])
	assert_float(_at().distance_to(Vector2(4.4, 0.5))).override_failure_message(_said()).is_less(0.15)


## Undo takes the whole way back: the figure stands at its start and has its 6" again.
func test_undo_takes_the_way_round_back() -> void:
	await _table(EPOCH, 3, 1.0)
	await _t.walk(_walker, 5.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_int(_booked().size()).is_equal(1)
	_t.main.undo_manager.undo()
	await _t.runner.simulate_frames(3)
	assert_float(_at().length()).override_failure_message(_said()).is_less(0.05)
	assert_array(_booked()).is_empty()
	await _t.walk(_walker, -5.9, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_at().distance_to(Vector2(-5.9, 0.0))).override_failure_message(_said()).is_less(0.05)


## Online the other table is sent the way that was booked, point for point.
func test_the_other_table_is_sent_the_way_round() -> void:
	await _table(EPOCH, 3, 1.0, "O")
	await _t.walk(_walker, 5.0, 0.0, CoreActivation.CAP_ADVANCE)
	var way: PackedVector2Array = _booked()[0]
	assert_int(way.size()).override_failure_message(_said()).is_greater(2)
	var sent: Array = _t.net.wire.filter(func(m: Dictionary) -> bool: return m["t"] == "rpc" and m["p"]["m"] == "sync_move_trails")
	assert_int(sent.size()).is_equal(1)
	var batch: Array = sent[0]["p"]["a"][5]
	assert_int(int(batch[2])).is_equal(way.size())
	for i in way.size():
		assert_float(Vector2(batch[3 + 2 * i], batch[4 + 2 * i]).distance_to(way[i])).is_less(0.0001)


## A way given while no figure is in the hand (an Auto move) is not booked by the next drag.
func test_a_way_without_a_drag_is_forgotten() -> void:
	await _table(EPOCH, 1, 12.0)
	var id := int(_walker.models[0].node.get_meta("network_id", 0))
	_t.main.object_manager.take_ways({id: PackedVector2Array([Vector2.ZERO, Vector2(0.0, 5.0) * INCH, Vector2(5.0, 0.0) * INCH])})
	await _t.walk(_walker, 5.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_int(_booked().size()).override_failure_message(_said()).is_equal(1)
	assert_float(_inches(_booked()[0])).is_equal_approx(5.0, 0.05)


## Two figures side by side, a base before the first one: each is booked with the way from its own place to its own end.
func test_every_figure_of_the_drag_has_its_own_way() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	_walker = _t.unit("gf", 1, "Walker", 2, 3, 0.0, 0.0)
	_t.unit("gf", 2, "Rank", 1, 3, 2.5, 0.0)
	assert_bool(await _t.start(_walker)).override_failure_message(_said()).is_true()
	var starts: Array = _walker.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	await _t.walk(_walker, 5.0, 0.0, CoreActivation.CAP_RUSH)
	assert_int(_booked().size()).override_failure_message(_said()).is_equal(2)
	for i in 2:
		var stood := Vector2(starts[i].x, starts[i].z)
		var stands: Vector3 = _walker.models[i].node.global_position
		assert_int(_booked().filter(func(w: PackedVector2Array) -> bool:
			return w[0].distance_to(stood) < 0.0001 and w[w.size() - 1].distance_to(Vector2(stands.x, stands.z)) < 0.0001).size()
		).override_failure_message("%s\n%s" % [_booked(), _said()]).is_equal(1)
	assert_array(_booked().filter(func(w: PackedVector2Array) -> bool: return w.size() > 2)).is_not_empty()


## A tap of the group turn moves the second figure by less than a drop is booked from (0.1"). The step is walked, before a drag and
## between two drags: each way starts where the figure stood, the activation holds all of them and the step, and so does the next pickup.
func test_a_small_turn_does_not_tear_the_way(first_z: float, _test_parameters := [[1.0], [0.0]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	_walker = _t.unit("gf", 1, "Walker", 2, 3, 0.0, 0.0)
	var foe: Vector3 = _t.unit("gf", 2, "Rank", 1, 3, 4.0, first_z).models[0].node.global_position
	assert_bool(await _t.start(_walker)).override_failure_message(_said()).is_true()
	var figure: Node3D = _walker.models[1].node
	var began := _place(figure)
	if first_z > 0.0:
		await _t.walk(_walker, 0.0, first_z, CoreActivation.CAP_RUSH)
	var stood := _place(figure)
	await _tap()
	var turned := _place(figure)
	var step := stood.distance_to(turned) / INCH
	assert_float(step).override_failure_message("fixture: the tap moves the figure").is_between(0.02, 0.09)
	await _t.walk(_walker, (foe.x - turned.x) / INCH + 2.5, (foe.z - turned.y) / INCH, CoreActivation.CAP_RUSH)
	var ways := _ways_of(figure)
	assert_int(ways.size()).override_failure_message(_said()).is_equal(2 if first_z > 0.0 else 1)
	var round: PackedVector2Array = ways[-1]
	assert_int(round.size()).override_failure_message("fixture: no way round\n" + _said()).is_greater(2)
	assert_float(round[0].distance_to(turned) / INCH).override_failure_message("the way starts elsewhere: %s" % round).is_less(0.005)
	var sum := step + _inches(round) + (_inches(ways[0]) if first_z > 0.0 else 0.0)
	var placed: Array = CoreActivation._sessions[_walker.unit_id]["transcript"].filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed")
	var held: PackedVector2Array = placed[0]["trails"][1]
	assert_float(_inches(held)).override_failure_message("the activation holds %s" % held).is_equal_approx(sum, 0.01)
	assert_float(held[0].distance_to(began) / INCH).is_less(0.005)
	stood = _place(figure)
	await _tap()
	sum += stood.distance_to(_place(figure)) / INCH
	assert_float(_inches(CoreActivation.pickup_paths(_t.main, _walker)[figure])).override_failure_message("the next pickup").is_equal_approx(sum, 0.01)


## Up to 0.1" between two ways, before the first or behind the last is a step; more is a gap, and the trail is no trail, as before.
func test_only_a_step_joins_two_ways(before: float, between: float, after: float, inches: float, _test_parameters := [
		[0.0, 0.0, 0.0, 4.0], [0.09, 0.0, 0.0, 4.09], [0.0, 0.09, 0.0, 4.09], [0.0, 0.0, 0.09, 4.09], [0.005, 0.005, 0.005, 4.0],
		[0.12, 0.0, 0.0, 0.0], [0.0, 0.12, 0.0, 0.0], [0.0, 0.0, 0.12, 0.0]]) -> void:
	var from := func(x: float) -> PackedVector2Array: return PackedVector2Array([Vector2(x, 0.0) * INCH, Vector2(x + 2.0, 0.0) * INCH])
	var trail := CoreActivation._unbroken([from.call(before), from.call(before + 2.0 + between)], Vector2.ZERO, Vector2(before + between + after + 4.0, 0.0) * INCH)
	assert_float(_inches(trail)).is_equal_approx(inches, 0.012)


func _place(node: Node3D) -> Vector2:
	return Vector2(node.global_position.x, node.global_position.z)


func _ways_of(node: Node3D) -> Array:
	var id := int(node.get_meta("network_id", 0))
	return _t.main.move_trails.ledger.entries_for_unit(_walker.unit_id).filter(func(e: Dictionary) -> bool:
		return int(e["model"]) == id).map(func(e: Dictionary) -> PackedVector2Array: return e["points"])


## Shift+R, pressed for a moment: both figures are in the hand, the first one is the pivot.
func _tap() -> void:
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	for m: ModelInstance in _walker.models:
		om._add_to_selection(m.node)
	om.begin_rotation_capture()
	om.rotate_selected_group(1.5)
	om.commit_rotation_capture()
	await _t.runner.simulate_frames(3)
