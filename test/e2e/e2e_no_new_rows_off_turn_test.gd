extends GdUnitTestSuite
## A unit moves only in its own activation: the formation keys (rows, the arrow, a closer or wider gap) are refused off turn on an
## Automatic table as a drag is, before a model moves and before anything is told to the other table. Real: main.tscn, ObjectManager.

var _t: SkirmishTable
var _alpha: GameUnit
var _bravo: GameUnit


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main) and _t.net != null:
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


## Five models each of player 1 and 2, in a line. Online this table is the host's, player 1.
func _table(seat: String, on_turn: int) -> void:
	_t = await SkirmishTable.boot(self, seat)
	if seat == "O":
		_t.seat_guest(20.0)
		_t.main.object_manager._network_manager = _t.net
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.current_round = 2
	_alpha = _t.unit("gf", 1, "Alpha", 5, 1, 0.0, 0.0)
	_bravo = _t.unit("gf", 2, "Bravo", 5, 1, 0.0, 20.0)
	for unit: GameUnit in [_alpha, _bravo]:
		for m: ModelInstance in unit.models:
			m.node.reparent(_t.main.object_manager)
	_t.main.call("_apply_turn_token", on_turn)
	await _t.runner.simulate_frames(3)
	assert_int(_t.main._hotseat_side_on_turn()).override_failure_message("fixture: the side on turn").is_equal(on_turn)


func _select(units: Array) -> void:
	_t.main.object_manager._deselect_all()
	for unit: GameUnit in units:
		for m: ModelInstance in unit.models:
			_t.main.object_manager._add_to_selection(m.node)


func _spots(units: Array) -> Array:
	var out: Array = []
	for unit: GameUnit in units:
		out.append_array(unit.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position))
	return out


func _level(level: int) -> void:
	_t.main.opr_army_manager.rules_automation = level


## The press as main's key door makes it. A gap has rows before it: they are set on a Manual table.
func _press(verb: String) -> void:
	var om: Node3D = _t.main.object_manager
	match verb:
		"rows": om.arrange_selected_in_rows(2)
		"arrow": om.arrange_selected_arrow()
		"wider": om.adjust_row_spacing(1)
	await _t.runner.simulate_frames(3)


func _rows_before(verb: String) -> void:
	if verb != "wider":
		return
	var was: int = _t.main.opr_army_manager.rules_automation
	_level(RulesAutomation.Level.MANUAL)
	await _press("rows")
	_level(was)


func _refusals() -> int:
	return _t.count("Alpha is not on turn") + _t.count("Bravo is not on turn")


func test_a_unit_off_turn_keeps_its_places(seat: String, verb: String, test_parameters := [
	["H", "rows"], ["H", "arrow"], ["H", "wider"], ["O", "rows"], ["O", "arrow"], ["O", "wider"]]) -> void:
	await _table(seat, 1 if seat == "H" else 2)
	var mine := _bravo if seat == "H" else _alpha
	_select([mine])
	await _rows_before(verb)
	var before := _spots([mine])
	if _t.net != null:
		_t.net.wire.clear()
	await _press(verb)
	assert_array(_spots([mine])).override_failure_message("%s moved the unit off turn" % verb).is_equal(before)
	assert_int(_refusals()).override_failure_message("one line names the unit: %s" % [_t.lines]).is_equal(1)
	assert_bool(mine.is_activated).is_false()
	if _t.net != null:
		assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return str(f).contains("move_objects_batch_networked"))) \
			.override_failure_message("the other table heard of a move").is_empty()


## As with a drag, nobody of a mixed selection moves when one of them is not on turn.
func test_a_mixed_selection_stays_whole() -> void:
	await _table("H", 1)
	assert_bool(await _t.start(_alpha)).override_failure_message("fixture: Alpha did not start: %s" % [_t.lines]).is_true()
	_select([_alpha, _bravo])
	var before := _spots([_alpha, _bravo])
	await _press("rows")
	assert_array(_spots([_alpha, _bravo])).is_equal(before)
	assert_int(_refusals()).is_equal(1)


## The unit on turn, a Manual table and the deployment set their rows as before.
func test_who_may_still_sets_the_rows(kind: String, test_parameters := [["on turn"], ["manual"], ["deployment"]]) -> void:
	await _table("H", 1)
	var unit := _alpha if kind == "on turn" else _bravo
	match kind:
		"on turn": assert_bool(await _t.start(unit)).override_failure_message("fixture: %s" % [_t.lines]).is_true()
		"manual": _level(RulesAutomation.Level.MANUAL)
		"deployment": _t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_select([unit])
	var before := _spots([unit])
	await _press("rows")
	assert_array(_spots([unit])).override_failure_message("the rows were refused: %s" % [_t.lines]).is_not_equal(before)
	assert_int(_refusals()).is_equal(0)
